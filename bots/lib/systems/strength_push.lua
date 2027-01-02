-- Shared bot system: the strength push (#12). When our team is clearly stronger (bots/lib/systems/strength_rules.lua)
-- and nothing needs defending, the cores (and the supports near) take one lane's push for a window of ~40s, so a
-- team that is simply ahead pushes instead of farming jungle camps (game 074, 45:30-47:00). It only raises the lane
-- push desire (the push Think in bots/lib/systems/push.lua walks the group to the lane front with the creeps and hits
-- the buildings); farm stays under it (mode_farm_generic.lua, StrengthPush.FarmCap).
--
-- What the bot API lets us read (docs/BOT_API_RUNTIME.md): GetHeroLevel(playerId) and IsHeroAlive(playerId) for every
-- player of both teams, humans included. Net worth has no per-player-ID call, and unit:GetNetWorth() on an enemy hero is
-- refused by the engine (it returns -1 and prints a "not a teammate" warning: game 105 `strength-nw-probe ... nw=-1`
-- for all ten heroes, #348). So the compare uses the item cost of the six slots + backpack (unit:GetItemInSlot,
-- GetItemCost) for both teams, the latest read per enemy (#533: not the highest), and levels only when an enemy has not been seen for 2
-- minutes. Enemy ultimates are not readable (no enemy cooldowns).
--
-- Late-even (#12, StrengthRules.LateEven): after 35:00 an even game with all five alive and 3+ ultimates ready also opens a
-- window (strength-push why=late-even), for the whole team; it ends on a lost fight and re-arms after 90s.
--
-- Logs: [SHy-PUSH] strength-push why=lead|late-even (start), strength-end why= kind=, strength-skip why= / strength-compare (the compare once
-- per 30s per team, always; why=window-end: the walk home after an advantage window, game 213 fix), strength-join (a bot
-- raised by a window), strength-floor-skip why=window-end (a bot on that walk keeps its push); [SHy-FARM]
-- yield-strength-push.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
-- Their dead back within StrengthRules ultsWaiveRespawnSoon (the ults waiver, #405).
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local Rules = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
local Barracks = Dota.Barracks
local Tower = Dota.Tower
-- Pure rules only (no bot API), for the wave watch's push yield (#333).
local WaveRules = require(GetScriptDirectory() .. "/lib/systems/wave_watch_rules")
local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
-- Up the high ground while four or five of theirs live: their towers and the net worth decide (#405).
local HgMany = require(GetScriptDirectory() .. "/lib/systems/hg_many")

local StrengthPush = {}
StrengthPush.Rules = Rules
-- The lane push desire of a bot in a window: above farm (0.6-0.77 in games 066/067, capped to FARM_CAP below during
-- a window), under retreat (capped under the bot's own retreat desire) and defend (a window ends when a lane needs
-- defending, StrengthRules.DEFAULTS.defendDesire).
StrengthPush.FLOOR = 0.78
StrengthPush.FARM_CAP = 0.7
local TICK_SECONDS = 2.5
local SKIP_LOG_SECONDS = 30
local MIN_HP = 0.45
local SUPPORT_RANGE = 4500
local FRONT_RADIUS = 1800
-- A lane front this close to a high-ground target is near it: the target's go clock starts at the first arrival at such
-- a front (state.hgNearAt, StrengthRules.EndWhy; #558, game 256: the arrival at t=4817 was at a bot lane front
-- 12000-13000 from Radiant's Ancient, about 10000 from the barracks). A choice: a front at the tier 3 tower or the
-- barracks stays inside it for every base target, so a team waiting there ends after hgGoSeconds as before.
local HG_FRONT_DISTANCE = 5000
local BASE_HERO_RADIUS = 2200
local ROSH_PIT_RADIUS = 1600
-- Roshan desire of a bot during a Roshan first, when the Roshan mode passed its safety checks but would not call the
-- take itself (StrengthRules.ROSH_BOOSTABLE): above farm, under retreat.
StrengthPush.ROSH_BOOST = 0.8

local LANES = { LANE_TOP or 1, LANE_MID or 2, LANE_BOT or 3 }
local states = {}
local function TeamState(team)
	local state = states[team]
	if state == nil then
		state = {
			active = false,
			lastTick = -999,
			cooldownUntil = -999,
			lastSkipLog = -999,
			allyItems = {},
			enemyItems = {},
		}
		states[team] = state
	end
	return state
end
local function TeamName(team)
	return team == TEAM_DIRE and "dire" or "radiant"
end
local function ShortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function ItemCost(hero)
	local total = 0
	for slot = 0, 8 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			total = total + (GetItemCost(item:GetName()) or 0)
		end
	end
	return total
end
local function RealHero(unit)
	return Fu.IsValidHero(unit)
		and not unit:IsIllusion()
		and not Fu.IsMeepoClone(unit)
		and not unit:HasModifier("modifier_arc_warden_tempest_double")
end

-- Reads every player's item cost into the team state, returns ourNw, theirNw, source ("items", "items-staleN" or
-- "unknown"), theirPeak, how many enemies in it were last seen over maxNwAge ago. Item cost on both sides, like with
-- like: an enemy's real net worth can't be read (header).
local function ReadNetWorth(state, team, now)
	local allyIds = GetTeamPlayers(team) or {}
	local enemyIds = GetTeamPlayers(GetOpposingTeam()) or {}
	for i = 1, #allyIds do
		local member = GetTeamMember(i)
		if member ~= nil and not member:IsNull() then
			local pid = member:GetPlayerID()
			state.allyItems[pid] = { value = ItemCost(member), at = now }
		end
	end
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if RealHero(enemy) then
			local pid = enemy:GetPlayerID()
			local items = ItemCost(enemy)
			local value, peak = Rules.EnemyItemsRead(items, state.enemyItems[pid])
			state.enemyItems[pid] = { value = value, peak = peak, at = now }
		end
	end
	local maxAge = Rules.DEFAULTS.maxNwAge
	local maxStale = Rules.DEFAULTS.maxStaleHeroes
	-- Like with like: our items against their items seen (an enemy unseen for a while counts with its last items).
	local ourItems = Rules.TeamTotal(allyIds, state.allyItems, now, nil)
	local theirItems, itemsStale = Rules.TeamTotal(enemyIds, state.enemyItems, now, maxAge, maxStale)
	if ourItems ~= nil and theirItems ~= nil then
		-- The old rule's total (the highest read of each enemy), for the log only (theirPeak=, #533).
		local theirPeak = 0
		for i = 1, #enemyIds do
			local read = state.enemyItems[enemyIds[i]]
			theirPeak = theirPeak + (read ~= nil and (read.peak or read.value) or 0)
		end
		return ourItems, theirItems, itemsStale > 0 and ("items-stale" .. itemsStale) or "items", theirPeak, itemsStale
	end
	return ourItems, nil, "unknown"
end
local function AverageLevel(team)
	local total, count = 0, 0
	for _, pid in ipairs(GetTeamPlayers(team) or {}) do
		total = total + (GetHeroLevel(pid) or 0)
		count = count + 1
	end
	return count > 0 and total / count or 0
end
local function HumanCount(team)
	local count = 0
	for _, pid in ipairs(GetTeamPlayers(team) or {}) do
		if not IsPlayerBot(pid) then
			count = count + 1
		end
	end
	return count
end
local function AliveCount(team)
	local count = 0
	for _, pid in ipairs(GetTeamPlayers(team) or {}) do
		if IsHeroAlive(pid) then
			count = count + 1
		end
	end
	return count
end
-- The enemy's dead back within `seconds`. kill_window's slots hold only enemies here; the open PRs that add our own
-- heroes to them (#87, #304, #327, #550: TickOwn) make RespawningWithin count both teams, and #87 adds
-- EnemiesBackWithin for the enemy alone, so that one is read when it is there.
local function RespawnSoon(seconds)
	local count = (KillWindow.EnemiesBackWithin or KillWindow.RespawningWithin)(seconds)
	return type(count) == "number" and count or 0
end
-- Our alive cores' ultimates: ready, learned; then the same over all our alive heroes (the late-even push, #12).
local function UltsReady(team)
	local ready, total, readyAll, totalAll = 0, 0, 0, 0
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local core = Fu.IsCore(member)
			for slot = 0, 5 do
				local ability = member:GetAbilityInSlot(slot)
				if ability ~= nil and ability:IsUltimate() and not ability:IsHidden() and ability:GetLevel() > 0 then
					local isReady = ability:IsPassive()
						or ability:GetCooldownTimeRemaining() <= 0 and member:GetMana() >= ability:GetManaCost()
					totalAll = totalAll + 1
					readyAll = readyAll + (isReady and 1 or 0)
					if core then
						total = total + 1
						ready = ready + (isReady and 1 or 0)
					end
					break
				end
			end
		end
	end
	return ready, total, readyAll, totalAll
end
-- The lane's next enemy building: tier 1-3 tower, else 4 (barracks, T4, Ancient).
local LANE_TOWERS = {
	[LANES[1]] = { Tower.Top1, Tower.Top2, Tower.Top3 },
	[LANES[2]] = { Tower.Mid1, Tower.Mid2, Tower.Mid3 },
	[LANES[3]] = { Tower.Bot1, Tower.Bot2, Tower.Bot3 },
}
local LANE_BARRACKS = {
	[LANES[1]] = { Barracks.TopRanged, Barracks.TopMelee },
	[LANES[2]] = { Barracks.MidRanged, Barracks.MidMelee },
	[LANES[3]] = { Barracks.BotRanged, Barracks.BotMelee },
}
local function Alive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end
-- A building's HP ratio, or nil while we don't see it: GetMaxHealth on an unseen unit is refused by the engine (a
-- "cannot be seen!" warning; the GetHealth wrapper in global_overrides.lua reads 666 then; #348).
local function SeenHpRatio(unit)
	if not unit:CanBeSeen() then
		return nil
	end
	return unit:GetHealth() / math.max(1, unit:GetMaxHealth())
end
local function LaneTarget(lane)
	local enemyTeam = GetOpposingTeam()
	for tier, towerId in ipairs(LANE_TOWERS[lane] or {}) do
		local tower = GetTower(enemyTeam, towerId)
		if Alive(tower) then
			return tower, tier
		end
	end
	for _, barracksId in ipairs(LANE_BARRACKS[lane] or {}) do
		local barracks = GetBarracks(enemyTeam, barracksId)
		if Alive(barracks) then
			return barracks, 4
		end
	end
	for _, towerId in ipairs({ Tower.Base1, Tower.Base2 }) do
		local tower = GetTower(enemyTeam, towerId)
		if Alive(tower) then
			return tower, 4
		end
	end
	local ancient = GetAncient(enemyTeam)
	if Alive(ancient) then
		return ancient, 4
	end
	return nil, 0
end
-- Their barracks down, of six (a destroyed one reads nil, as in LaneTarget), for the base close-out (#405 / #558).
local function TheirBarracksDown()
	local enemyTeam = GetOpposingTeam()
	local down = 0
	for _, lane in ipairs(LANES) do
		for _, barracksId in ipairs(LANE_BARRACKS[lane] or {}) do
			if not Alive(GetBarracks(enemyTeam, barracksId)) then
				down = down + 1
			end
		end
	end
	return down
end
-- Their tier 3 and tier 4 towers standing, of five: with none left, five of ours push on against four (#405).
local function TheirBaseTowersUp()
	local enemyTeam = GetOpposingTeam()
	local up = 0
	for _, towerId in ipairs({ Tower.Top3, Tower.Mid3, Tower.Bot3, Tower.Base1, Tower.Base2 }) do
		if Alive(GetTower(enemyTeam, towerId)) then
			up = up + 1
		end
	end
	return up
end
local function CoresAverageDistance(team, location)
	local total, count, allTotal, allCount = 0, 0, 0, 0
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local dist = GetUnitToLocationDistance(member, location)
			allTotal, allCount = allTotal + dist, allCount + 1
			if Fu.IsCore(member) then
				total, count = total + dist, count + 1
			end
		end
	end
	if count > 0 then
		return total / count
	end
	return allCount > 0 and allTotal / allCount or 0
end
local function LaneEntries(team)
	local entries = {}
	for _, lane in ipairs(LANES) do
		local target, tier = LaneTarget(lane)
		if target ~= nil then
			local hp = SeenHpRatio(target)
			entries[#entries + 1] = {
				lane = lane,
				tier = tier,
				-- Unseen: counted as full (StrengthRules.LaneCost's default). Game 105 picked badguys_tower3_mid twice
				-- with targetHp=666.00 (666 / a refused max HP); strength-push targetSeen= shows how often.
				hp = hp or 1,
				seen = hp ~= nil,
				allyDist = CoresAverageDistance(team, GetLaneFrontLocation(team, lane, 0)),
				target = target,
			}
		end
	end
	return entries
end
local function DefendPinged()
	local gameStates = Fu.Utils.GameStates
	return gameStates ~= nil
		and gameStates.defendPings ~= nil
		and GameTime() - (gameStates.defendPings.pingedTime or -999) <= 5
end
local function ReadInputs(state, team, bot, now)
	local ourNw, theirNw, nwSrc, theirPeak, nwStale = ReadNetWorth(state, team, now)
	-- #294 split defence (maintainer 2026-12-23: "creep only can be defended with 1 hero, the others keep pushing"): a
	-- lane threatened by creeps alone with a defender on it, and base creeps whose rims all have their bot, do not end
	-- or block the window (bots/lib/systems/defend_split.lua; [SHy-DEFEND] split-read). A hero push still does.
	-- Game 242 (#294 / #405 cause B): an open creep-only T1 / T2 lane neither: the split sends one bot to it
	-- ([SHy-DEFEND] split-open-send), and when nobody can go (split-open-none) the window goes on anyway.
	local defendDesire, baseCovered, rawDefend = DefendSplit.DefendDesire(Rules.DEFAULTS.defendDesire, team, true)
	local ourAncient = GetAncient(team)
	local baseHeroes = ourAncient ~= nil and Utils.CountEnemyHeroesNear(ourAncient:GetLocation(), BASE_HERO_RADIUS) or 0
	local ultsReady, ultsTotal, ultsReadyAll, ultsTotalAll = UltsReady(team)
	local aegis = Fu.DoesTeamHaveAegis() == true
	HgMany.Note(team, ourNw, theirNw, aegis, now)
	return {
		now = now,
		teamSize = #(GetTeamPlayers(team) or {}),
		-- The ults waiver's dead count (StrengthRules.DeadLong, #405): their team size and their dead back soon.
		theirSize = #(GetTeamPlayers(GetOpposingTeam()) or {}),
		respawnSoon = RespawnSoon(Rules.DEFAULTS.ultsWaiveRespawnSoon),
		ultsReadyAll = ultsReadyAll,
		ultsTotalAll = ultsTotalAll,
		laning = Fu.IsInLaningPhase(),
		-- Creeps alone don't end a running window while our Ancient is healthy (game 104 fix 5: `strength-end why=base`
		-- at 37:34 with our Ancient at 1.00; PushRules.BaseCreepsEnd).
		baseThreat = baseHeroes >= 1 or Utils.BaseUnderCreeps(bot) and PushRules.BaseCreepsEnd({
			running = state.active == true,
			ancientHp = ourAncient ~= nil and ourAncient:GetHealth() / math.max(1, ourAncient:GetMaxHealth()) or 0,
		}),
		defendPing = DefendPinged(),
		defendDesire = defendDesire,
		rawDefend = rawDefend,
		-- #294 split defence: creeps alone at our base with a bot on every threatened rim (StrengthRules: no base threat).
		baseCreepsCovered = baseHeroes == 0 and baseCovered == true,
		aliveUs = AliveCount(team),
		aliveThem = AliveCount(GetOpposingTeam()),
		ourNw = ourNw,
		theirNw = theirNw,
		theirPeak = theirPeak,
		nwSrc = nwSrc,
		nwStale = nwStale,
		ourLvl = AverageLevel(team),
		theirLvl = AverageLevel(GetOpposingTeam()),
		aegis = aegis,
		ultsReady = ultsReady,
		ultsTotal = ultsTotal,
		humansUs = HumanCount(team),
		humansThem = HumanCount(GetOpposingTeam()),
	}
end
local function Fields(i, nwPct, lvlLead)
	return string.format(
		"nw=%s/%s nwsrc=%s nwLead=%s lvl=%.1f/%.1f lvlLead=%.1f ults=%d/%d ultsAll=%d/%d alive=%d/%d humans=%d/%d aegis=%s defend=%.2f scale=%.2f late=%s defendRaw=%.2f baseCreeps=%s theirPeak=%s",
		i.ourNw ~= nil and string.format("%.0f", i.ourNw) or "-",
		i.theirNw ~= nil and string.format("%.0f", i.theirNw) or "-",
		tostring(i.nwSrc),
		nwPct ~= nil and string.format("%.2f", nwPct) or "-",
		i.ourLvl or 0,
		i.theirLvl or 0,
		lvlLead or 0,
		i.ultsReady or 0,
		i.ultsTotal or 0,
		i.ultsReadyAll or 0,
		i.ultsTotalAll or 0,
		i.aliveUs or 0,
		i.aliveThem or 0,
		i.humansUs or 0,
		i.humansThem or 0,
		tostring(i.aegis),
		i.defendDesire or 0,
		Rules.GetScale(),
		tostring(i.lateWhy or "-"),
		i.rawDefend or i.defendDesire or 0,
		(i.baseThreat and i.baseCreepsCovered) and "covered" or "-",
		i.theirPeak ~= nil and string.format("%.0f", i.theirPeak) or "-"
	)
end
local function TargetName(target)
	if target == nil or target:IsNull() then
		return "-"
	end
	return (string.gsub(target:GetUnitName(), "^npc_dota_", ""))
end
local function EndWindow(state, team, now, why, i)
	state.active = false
	-- A window ended for the Aegis keeps its lane and target for the Aegis window after it (StrengthPush.LaneHint).
	if why == "roshan-first" then
		state.roshanLane, state.roshanTarget, state.roshanEndAt = state.lane, state.target, now
	end
	state.cooldownUntil = now + Rules.Cooldown(why, state.kind)
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-end why=%s kind=%s lane=%s target=%s targetHp=%.2f held=%.0f gathered=%s front=%d/%d alive=%d/%d hgGo=%s hgNear=%s frontToTarget=%s",
			now,
			TeamName(team),
			why,
			tostring(state.kind or "lead"),
			tostring(state.lane),
			state.targetName or "-",
			state.lastTargetHp or 0,
			now - (state.startedAt or now),
			state.arrivedAt ~= nil and string.format("%.0f", now - state.arrivedAt) or "-",
			i.alliesAtFront or 0,
			i.enemiesAtFront or 0,
			i.aliveUs or 0,
			i.aliveThem or 0,
			state.hgGoAt ~= nil and string.format("%.0f", now - state.hgGoAt) or "-",
			state.hgNearAt ~= nil and string.format("%.0f", now - state.hgNearAt) or "-",
			i.frontToTarget ~= nil and string.format("%.0f", i.frontToTarget) or "-"
		)
	)
end

-- A running window on this lane ends now (push_dive.lua: the team gave up a dive into five unseen enemies, why=fog-dive;
-- #12, game 314 13:22). Its strength-end line and the cooldown are the usual ones (StrengthRules.Cooldown). Returns true
-- when a window ended.
function StrengthPush.EndFor(team, lane, why, now)
	local state = states[team or GetTeam()]
	if state == nil or not state.active or state.lane ~= lane then
		return false
	end
	EndWindow(state, team or GetTeam(), now or DotaTime(), why, {})
	return true
end

-- The compare, once per SKIP_LOG_SECONDS per team whatever happens (maintainer 2026-11-23: "need more data"):
-- strength-skip why= while no window runs (laning and cooldown included), strength-compare state=active in a window.
-- Roshan first (StrengthRules.RoshanFirst): our alive bots' Roshan reasons (mode_roshan_generic.lua bot._roshWhy),
-- the pit (2+ enemies seen there = contested), and the give-up clock. Returns on, why.
local function ReadRoshan(state, team, now, aegis)
	local whys, inRoshan, finishing = {}, 0, false
	for slot = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and member:IsAlive() and IsPlayerBot(member:GetPlayerID()) then
			local why = member._roshWhy
			if why ~= nil then
				whys[#whys + 1] = tostring(why)
			end
			if member:GetActiveMode() == BOT_MODE_ROSHAN then
				inRoshan = inRoshan + 1
			end
			if why == "finishing" then
				finishing = true
			end
		end
	end
	local pit = Fu.GetCurrentRoshanLocation()
	local contested = pit ~= nil and #(Fu.GetLastSeenEnemiesNearLoc(pit, ROSH_PIT_RADIUS) or {}) >= 2
	local on, why = Rules.RoshanFirst({
		aegis = aegis,
		roshAlive = Fu.IsRoshanAlive(),
		contested = contested,
		whys = whys,
		blockedUntil = state.roshBlockedUntil,
		now = now,
	})
	if on and state.roshanFirstAt ~= nil and Rules.RoshanGiveUp(state.roshanFirstAt, now, inRoshan, finishing) then
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s strength-roshan-giveup waited=%.0f inRoshan=%d",
				now,
				TeamName(team),
				now - state.roshanFirstAt,
				inRoshan
			)
		)
		state.roshBlockedUntil = now + Rules.DEFAULTS.roshBlockSeconds
		state.roshanFirstAt = nil
		on, why = false, "gave-up"
	end
	state.lastRoshWhy = why
	return on, why
end
-- The human Roshan call the team follows: "ping" or "order" while the order runs (Orders.TeamRoshCall), "take" while
-- our bots carry it out after that (StrengthRules.HumanRosh), else false. The orders module is loaded on first use.
local HumanOrders = nil
local function HumanRoshCall(state, team)
	if HumanOrders == nil then
		local ok, orders = pcall(require, GetScriptDirectory() .. "/lib/systems/human_orders")
		HumanOrders = ok and type(orders) == "table" and orders or false
	end
	if not HumanOrders or HumanOrders.TeamRoshCall == nil then
		return false
	end
	local ok, order = pcall(HumanOrders.TeamRoshCall)
	order = ok and order or false
	local atRoshan, maybeUp = 0, false
	if not order and state.roshCall ~= nil then
		maybeUp = HumanOrders.RoshanMaybeUp()
		for slot = 1, #(GetTeamPlayers(team) or {}) do
			local member = GetTeamMember(slot)
			if
				member ~= nil
				and member:IsAlive()
				and IsPlayerBot(member:GetPlayerID())
				and member:GetActiveMode() == BOT_MODE_ROSHAN
			then
				atRoshan = atRoshan + 1
			end
		end
	end
	local call
	call, state.roshCall = Rules.HumanRosh(state.roshCall, DotaTime(), order, atRoshan, maybeUp)
	return call
end
-- The base close-out (StrengthRules.RoshanKeep, #405 / #558): a window on a base building with one of their barracks
-- down, 3 or fewer of theirs alive or back within 10 s (4 with no tower of their base left), and more of ours alive, and
-- no human Roshan call. Returns keep, the read, why.
local function CloseOutRead(state, team, i, tier)
	local c = {
		tier = tier,
		raxDown = TheirBarracksDown(),
		ours = i.aliveUs or 0,
		theirs = (i.aliveThem or 0) + (i.respawnSoon or 0),
		towersUp = TheirBaseTowersUp(),
		humanRosh = HumanRoshCall(state, team),
	}
	local keep, why = Rules.RoshanKeep(c)
	return keep, c, why
end
-- Their base is open and we are more (StrengthRules.CloseOutHolds on a live read, kept half a second), whether or not a
-- strength window runs. A human's Roshan call goes before every push then, also the one after a wipe, which this module
-- does not own (HumanOrders.RoshBeatsPush).
function StrengthPush.BaseCloseOut(team)
	team = team or GetTeam()
	local state = TeamState(team)
	local now = DotaTime()
	if state.baseOpenAt == nil or now < state.baseOpenAt or now - state.baseOpenAt >= 0.5 then
		state.baseOpenAt = now
		state.baseOpen = Rules.CloseOutHolds({
			raxDown = TheirBarracksDown(),
			ours = AliveCount(team),
			theirs = AliveCount(GetOpposingTeam()) + RespawnSoon(Rules.DEFAULTS.ultsWaiveRespawnSoon),
			towersUp = TheirBaseTowersUp(),
		})
	end
	return state.baseOpen == true
end
-- When a keep ends, and why (game 246: the bots held at t=1562 were at Roshan at t=1566, and no line said whether the
-- keep still ran); also when a human's Roshan call is what stops one from starting. Line (one per keep, the second kind
-- once per 10 s): [SHy-PUSH] strength-keep-end why=human-rosh|their-alive|not-more|no-rax|not-base held= ours= theirs=
-- rax= soon= call= target=.
local function NoteKeep(state, team, now, keep, c, why, i)
	if keep then
		state.keepSince = state.keepSince or now
		return
	end
	local since = state.keepSince
	state.keepSince = nil
	if since == nil then
		if why ~= "human-rosh" or not Rules.CloseOutHolds(c) or now < (state.keepOffLogAt or -999) then
			return
		end
		state.keepOffLogAt = now + 10
	end
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-keep-end why=%s held=%.0f ours=%d theirs=%d rax=%d soon=%d call=%s target=%s",
			now,
			TeamName(team),
			tostring(why),
			since ~= nil and now - since or 0,
			c.ours,
			c.theirs,
			c.raxDown,
			i.respawnSoon or 0,
			tostring(c.humanRosh or "-"),
			state.targetName or "-"
		)
	)
end
-- A Roshan first skipped for the close-out. Line (once per 10 s per team): [SHy-PUSH] strength-keep why=close-out.
local function LogKeep(state, team, now, c, i, at, kind, targetName)
	if now < (state.closeOutKeepLogAt or -999) then
		return
	end
	state.closeOutKeepLogAt = now + 10
	-- roshCall=armed|off: the team's Roshan window call, held off while the close-out holds (roshan_window.lua
	-- LeadPushActive reads StrengthPush.CloseOutKeeps). The first line can still read armed: the call reads the
	-- close-out on its own next tick (1 s).
	local okWindow, roshWindow = pcall(require, GetScriptDirectory() .. "/lib/systems/roshan_window")
	local roshCall = okWindow and roshWindow.State(team).armed and "armed" or "off"
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-keep why=close-out ours=%d theirs=%d rax=%d alive=%d/%d soon=%d at=%s kind=%s target=%s tier=%d rosh=%s roshCall=%s",
			now,
			TeamName(team),
			c.ours,
			c.theirs,
			c.raxDown,
			i.aliveUs or 0,
			i.aliveThem or 0,
			i.respawnSoon or 0,
			at,
			tostring(kind),
			targetName or "-",
			c.tier or 0,
			tostring(state.lastRoshWhy or "-"),
			roshCall
		)
	)
end
-- A changed reason prints at once (at most every 5s), so a roshan-first shows when it starts.
local function LogCompare(state, team, now, why, i)
	local age = now - state.lastSkipLog
	if age < SKIP_LOG_SECONDS and (why == state.lastLogWhy or age < 5) then
		return
	end
	state.lastSkipLog = now
	state.lastLogWhy = why
	local _, _, _, nwPct, lvlLead = Rules.Lead(i)
	if state.active then
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s strength-compare state=active lane=%s target=%s %s",
				now,
				TeamName(team),
				tostring(state.lane),
				state.targetName or "-",
				Fields(i, nwPct, lvlLead)
			)
		)
	else
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s strength-skip why=%s %s rosh=%s deadLong=%d",
				now,
				TeamName(team),
				tostring(why),
				Fields(i, nwPct, lvlLead),
				tostring(state.lastRoshWhy or "-"),
				Rules.DeadLong(i)
			)
		)
	end
end
-- #388 (live game 131, second-opinion review): the defend forecast has a sent bot holding its defend lift under a
-- pre-defend trade (DefendForecast.TeamPreDefend): no new window (StrengthRules.Decide why=pre-defend). A forecast
-- whose sent bots are all refused, or a given-up tower, does not hold the team. A running window ended for it too
-- until the decision of 2026-12-25 (#405); now it goes on without the sent bots (SentOffNow, LogSentOff below).
local function PreDefendNow(team)
	local ok, on = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/defend_forecast").TeamPreDefend(team)
	end)
	return ok and on == true
end
-- #405 (decision of 2026-12-25: "Only the sent bot leaves"): a bot the defend forecast sent home is no pusher while the
-- forecast holds it off the push (DefendForecast.SentOff, the read that keeps the strength floor off that bot in
-- StrengthPush.LaneDesire). Returns how many of our alive bots that is, how many of them stand at the lane front,
-- their names and a set of their player IDs. A read that fails counts nobody out.
local function SentOffNow(front)
	local ok, sent = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/defend_forecast").SentOff()
	end)
	local atFront, names, ids = 0, {}, {}
	if ok and type(sent) == "table" then
		for _, member in ipairs(sent) do
			names[#names + 1] = ShortName(member)
			ids[member:GetPlayerID()] = true
			if front ~= nil and GetUnitToLocationDistance(member, front) <= FRONT_RADIUS then
				atFront = atFront + 1
			end
		end
	end
	table.sort(names)
	return #names, atFront, names, ids
end
-- Our heroes that take part in the running push, the bots sent home (sentIds) left out: at the lane front (a human has
-- no mode to read), in a push mode (any lane: at the enemy base the lanes meet, game 246 t=1517 read `push=bot
-- pushers=4` in a window on a T4), or raised by the window within JOIN_FRESH seconds (its mode has not switched yet).
-- Alive and not sent is not enough. Game 249: `t=985 radiant strength-goes-on sent=lion,silencer pushers=3 ...
-- front=0/0` counted a farming Life Stealer and the human elsewhere on the map; the forecast read one pusher.
local PUSH_MODES =
	{ [BOT_MODE_PUSH_TOWER_TOP] = true, [BOT_MODE_PUSH_TOWER_MID] = true, [BOT_MODE_PUSH_TOWER_BOT] = true }
local JOIN_FRESH = 3
local function PushingNow(team, now, front, sentIds)
	local count = 0
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		if member ~= nil and not member:IsNull() and member:IsAlive() and not sentIds[member:GetPlayerID()] then
			local pushing = front ~= nil and GetUnitToLocationDistance(member, front) <= FRONT_RADIUS
			if not pushing and IsPlayerBot(member:GetPlayerID()) then
				pushing = PUSH_MODES[member:GetActiveMode()] == true
					or now - (member._strengthPushAt or -999) <= JOIN_FRESH
			end
			if pushing then
				count = count + 1
			end
		end
	end
	return count
end
-- [SHy-PUSH] strength-goes-on: a running window kept while the team pre-defends, the spot where it ended for all five
-- until 2026-12-25 (strength-end why=pre-defend). sent= the bots the forecast sent home, pushers= our heroes that take
-- part in the push (PushingNow), left= our alive heroes without the sent bots, need= StrengthRules.DEFAULTS.minPushers.
-- Once per change of the sent bots or the pusher count, per window. [SHy-PUSH] strength-few-pushers: the same read when
-- it ends the window (StrengthRules.EndWhy "few-pushers"), right before its strength-end line. The sent bot's own leave
-- is the forecast's line ([SHy-DEFEND] forecast-act).
local function LogSentOff(state, team, now, i, names, why)
	local what = nil
	if why == "few-pushers" then
		what = "strength-few-pushers"
	elseif why == nil and i.preDefend then
		what = "strength-goes-on"
	end
	if what == nil then
		return
	end
	local sent = #names > 0 and table.concat(names, ",") or "-"
	local left = (i.aliveUs or 0) - (i.sentOff or 0)
	local pushers = i.pushing or left
	local key = string.format("%s|%s|%s|%d", what, tostring(state.startedAt), sent, pushers)
	if key == state.sentOffLogKey then
		return
	end
	state.sentOffLogKey = key
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s %s sent=%s pushers=%d left=%d need=%d alive=%d/%d front=%d/%d kind=%s lane=%s target=%s",
			now,
			TeamName(team),
			what,
			sent,
			pushers,
			left,
			Rules.DEFAULTS.minPushers,
			i.aliveUs or 0,
			i.aliveThem or 0,
			i.alliesAtFront or 0,
			i.enemiesAtFront or 0,
			tostring(state.kind or "lead"),
			tostring(state.lane),
			state.targetName or "-"
		)
	)
end
local function TickTeam(bot)
	local team = GetTeam()
	local state = TeamState(team)
	local now = DotaTime()
	-- The team's push lane switch, on every call (StrengthPush.FollowLaneSwitch, PR #327 item 23).
	StrengthPush.FollowLaneSwitch(state, team, now)
	if now - state.lastTick < TICK_SECONDS then
		return state
	end
	state.lastTick = now
	if now < 0 then
		return state
	end
	-- Read on every tick, so a human's Roshan call is known when a window opens after the order.
	HumanRoshCall(state, team)
	local i = ReadInputs(state, team, bot, now)
	-- The team's lead for other systems' logs (state.lead = { nwPct, lvlLead, at }; #303, game 120: the defend
	-- lane-initiate line prints it as nwLead= / lvlLead=). Read only, no decision uses it yet.
	local _, _, _, leadNwPct, leadLvl = Rules.Lead(i)
	state.lead = state.lead or {}
	state.lead.nwPct, state.lead.lvlLead, state.lead.at = leadNwPct, leadLvl, now
	if state.active then
		i.factor = Rules.DEFAULTS.endFactor
		i.targetAlive = Alive(state.target)
		local front = GetLaneFrontLocation(team, state.lane, 0)
		i.enemiesAtFront = #Fu.GetEnemiesNearLoc(front, FRONT_RADIUS)
		i.alliesAtFront = #Fu.GetAlliesNearLoc(front, FRONT_RADIUS)
		-- #405: the bots the defend forecast sent home are no pushers (SentOffNow): not in the front and gathered counts
		-- here, nor in the pushers of StrengthRules.EndWhy (i.sentOff, i.pushing). i.aliveUs stays our alive heroes.
		local sentAtFront, sentNames, sentIds
		i.sentOff, sentAtFront, sentNames, sentIds = SentOffNow(front)
		i.alliesAtFront = i.alliesAtFront - sentAtFront
		-- The hold clock starts when 2+ of ours reach the lane front (StrengthRules.EndWhy).
		if state.arrivedAt == nil and i.alliesAtFront >= 2 then
			state.arrivedAt = now
		end
		-- A high-ground target: the first arrival at a front near it starts the go clock (state.hgNearAt, HG_FRONT_DISTANCE;
		-- StrengthRules.EndWhy; one older than the arrival is from before a lane switch). frontToTarget: for the
		-- strength-end line. The target is read each tick (a lane switch may change it).
		local okLoc, targetLoc = false, nil
		if state.target ~= nil then
			okLoc, targetLoc = pcall(state.target.GetLocation, state.target)
		end
		if okLoc and targetLoc ~= nil then
			i.frontToTarget = Fu.GetLocationToLocationDistance(front, targetLoc)
			if
				state.highGround
				and state.arrivedAt ~= nil
				and (state.hgNearAt == nil or state.hgNearAt < state.arrivedAt)
				and i.alliesAtFront >= 2
				and i.frontToTarget < HG_FRONT_DISTANCE
			then
				state.hgNearAt = now
			end
		end
		if i.targetAlive then
			-- Unseen: not dropping, and the last seen HP stays.
			local hp = SeenHpRatio(state.target)
			i.targetDropping = hp ~= nil and state.lastTargetHp ~= nil and hp < state.lastTargetHp - 0.005
			state.lastTargetHp = hp or state.lastTargetHp
		else
			state.lastTargetHp = 0
		end
		-- The base close-out (#405 / #558), read every tick of a window (StrengthPush.CloseOutKeeps): while it holds, a
		-- Roshan first does not end the window.
		local keep, keepRead, keepWhy = false, nil, nil
		if i.targetAlive then
			keep, keepRead, keepWhy = CloseOutRead(state, team, i, state.tier)
			NoteKeep(state, team, now, keep, keepRead, keepWhy, i)
		end
		state.closeOutKeepAt = keep and now or nil
		-- The first tick the close-out holds: a walk that has not gathered gets a new gather clock (StrengthRules.EndWhy).
		if keep and state.keepFirstAt == nil then
			state.keepFirstAt = now
		end
		-- Roshan up and takeable: the Aegis first, unless the building is nearly down.
		if i.targetAlive and (state.lastTargetHp or 1) >= Rules.DEFAULTS.roshKeepTargetHp then
			local roshOn = ReadRoshan(state, team, now, i.aegis)
			if roshOn and keep then
				LogKeep(state, team, now, keepRead, i, "running", state.kind or "lead", state.targetName)
				roshOn = false
			end
			state.roshanFirstOn = roshOn
			if roshOn then
				state.roshanFirstAt = state.roshanFirstAt or now
				EndWindow(state, team, now, "roshan-first", i)
				return state
			end
		end
		i.preDefend = PreDefendNow(team)
		if i.preDefend then
			i.pushing = PushingNow(team, now, front, sentIds)
		end
		local why = Rules.EndWhy(state, now, i)
		LogSentOff(state, team, now, i, sentNames, why)
		if why ~= nil then
			EndWindow(state, team, now, why, i)
		else
			LogCompare(state, team, now, nil, i)
		end
		-- Not up yet: the question of the start again, their dead may be back by now (hg_many.lua, #405).
		if why == nil and state.highGround and state.hgGoAt == nil then
			if not HgMany.Allows(team, state.lane, "run", state.kind == "late-even") then
				EndWindow(state, team, now, "hg-many", i)
			end
		elseif why == nil and state.highGround and HgMany.FiveAliveRefuses(team, state.lane) then
			-- Past the go: five of theirs living again (their dead back, no Aegis) ends it too (Q24 of 2026-12-29;
			-- headless game 326 t=2400-2423: `strength-hg-go` at alive=5/3, then `hg-many why=five-alive` at t=2410 while
			-- the strength group walked up to their bottom T3). Its bots then meet push.lua's high-ground gate.
			EndWindow(state, team, now, "hg-many", i)
		end
		-- The close-out (StrengthRules.CloseOutRead, #405 / #87) while the window runs, at its end factor (the window's
		-- own keep-going read; the ults waiver's lead and dead counts are not scaled). StrengthPush.CloseOutGo gives it
		-- to push.lua's walk home (none once the window ended above).
		state.closeOut = Rules.CloseOutState(i, now)
		return state
	end
	i.preDefend = PreDefendNow(team)
	local ok, why, nwPct, lvlLead, lateWhy = Rules.Decide(i)
	i.lateWhy = lateWhy
	-- The close-out at factor 1 (StrengthRules.CloseOutRead, #405 / #87): the window-end hold below reads it.
	state.closeOut = Rules.CloseOutState(i, now)
	local closeGo, closeWhy = state.closeOut.go, state.closeOut.why
	-- The Aegis taken during a Roshan first: push at once (the Aegis thresholds already apply in Decide).
	local afterAegis = ok and i.aegis and state.roshanFirstAt ~= nil
	state.roshanFirstOn = false
	local startKeep = nil
	if ok and not afterAegis then
		local roshOn = ReadRoshan(state, team, now, i.aegis)
		-- The base close-out (#405 / #558): a window on a base building starts anyway (strength-keep at=start, printed
		-- below once the window has started).
		if roshOn then
			local keepPick = Rules.PickLane(LaneEntries(team), why)
			local keep, keepRead = CloseOutRead(state, team, i, keepPick ~= nil and keepPick.tier or 0)
			if keep then
				state.closeOutKeepAt = now
				startKeep = keepRead
				roshOn = false
			end
		end
		if roshOn then
			state.roshanFirstOn = true
			state.roshanFirstAt = state.roshanFirstAt or now
			ok, why = false, "roshan-first"
		end
	end
	if ok and now < state.cooldownUntil and not afterAegis then
		ok, why = false, "cooldown"
	end
	-- The walk home after an advantage window (StrengthRules.WindowEndHold, game 213 fix): strength-skip why=window-end.
	-- Not in a won game (the close-out above, #405 / #87). Line (once per window end): strength-hold-skip why=close-out.
	if ok and Rules.WindowEndHold(now, state.advEndAt, PushRules.WINDOW_END_WITHDRAW_SECONDS, afterAegis) then
		if not closeGo then
			ok, why = false, "window-end"
		elseif state.closeOutLoggedEnd ~= state.advEndAt then
			state.closeOutLoggedEnd = state.advEndAt
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s strength-hold-skip why=close-out close=%s since=%.0f alive=%d/%d",
					now,
					TeamName(team),
					tostring(closeWhy),
					now - state.advEndAt,
					i.aliveUs or 0,
					i.aliveThem or 0
				)
			)
		end
	end
	local pick, refused = nil, 0
	if ok then
		-- Without the lanes up their high ground while four or five of theirs live and we are not far enough ahead (#405).
		local open
		open, refused = HgMany.OpenLanes(team, LaneEntries(team), why == "late-even")
		pick = Rules.PickLane(open, why)
	end
	if ok and pick == nil then
		ok, why = false, refused > 0 and "hg-many" or "no-target"
	end
	if not ok then
		LogCompare(state, team, now, why, i)
		return state
	end
	state.active = true
	-- A late-even window (StrengthRules.LateEven, #12): no lead, everyone joins, no lead check at the end.
	state.kind = why == "late-even" and "late-even" or "lead"
	state.lane = pick.lane
	state.target = pick.target
	state.targetName = TargetName(pick.target)
	-- The target's tier, for the base close-out's Roshan first (StrengthRules.RoshanKeep: tier 4).
	state.tier = pick.tier
	state.startedAt = now
	state.aliveAtStart = i.aliveUs
	state.arrivedAt = nil
	-- A target at or inside their base (tier 3, or tier 4: barracks, T4, Ancient): the hold clock waits for the
	-- high-ground go (StrengthRules.EndWhy, StrengthPush.NoteHgGo; StrengthRules.HighGroundTier, game 105 fix A.3).
	state.highGround = Rules.HighGroundTier(pick.tier)
	state.hgGoAt = nil
	state.hgNearAt = nil
	state.keepFirstAt = startKeep ~= nil and now or nil
	state.lastTargetHp = pick.hp
	state.roshanFirstAt = nil
	state.keepSince = startKeep ~= nil and now or nil
	-- Ends with ultsWaived=yes|no waive=lead|dead|- deadLong=N (StrengthRules.UltsWaiveField, #405 game 242).
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-push why=%s lead=%s %s lane=%d target=%s tier=%d targetHp=%.2f allyDist=%.0f after=%s rosh=%s targetSeen=%s %s",
			now,
			TeamName(team),
			state.kind,
			tostring(why),
			Fields(i, nwPct, lvlLead),
			pick.lane,
			state.targetName,
			pick.tier,
			pick.hp,
			pick.allyDist,
			afterAegis and "aegis" or "-",
			tostring(state.lastRoshWhy or "-"),
			tostring(pick.seen),
			Rules.UltsWaiveField(i, nwPct, lvlLead, state.kind)
		)
	)
	if startKeep ~= nil then
		LogKeep(state, team, now, startKeep, i, "start", state.kind, state.targetName)
	end
	return state
end

-- Whether this bot joins the window: a core, or a support within SUPPORT_RANGE of the lane front (everyone in a
-- late-even window: the whole team groups); alive, level 6+, HP 45%+, not at Roshan or defending, not outnumbered where
-- it stands.
local function Joins(bot, lane, everyone, roshanOk)
	if not bot:IsAlive() or bot:IsIllusion() or bot:GetLevel() < 6 or Fu.GetHP(bot) < MIN_HP then
		return false
	end
	-- Under 60% HP, no window whose lane tower has all five enemies alive and 3+ unaccounted (#12, game 314 13:22: Sniper
	-- joined at hp=0.49 and died first; push_dive.lua PushDive.HurtSkip, its own dive-yield line).
	if require(GetScriptDirectory() .. "/lib/systems/push_dive").HurtSkip(bot, lane, StrengthPush.FLOOR) then
		return false
	end
	-- Push.GetPushDesire returns none for these; the floor must not override them: a bot at Roshan, or one that
	-- defends a lane (its defend mode active). A lane that needs defending ends the window (StrengthRules.EndWhy).
	-- roshanOk: the base close-out holds (StrengthPush.CloseOutKeeps, #405 / #558), and a bot at Roshan joins too.
	if Fu.IsDoingRoshan(bot) and not roshanOk then
		return false
	end
	local mode = bot:GetActiveMode()
	if
		(mode == BOT_MODE_DEFEND_TOWER_TOP or mode == BOT_MODE_DEFEND_TOWER_MID or mode == BOT_MODE_DEFEND_TOWER_BOT)
		and bot:GetActiveModeDesire() >= 0.2
	then
		return false
	end
	-- A human called the siege of their base off, or this bot to the Tormentor (Push.GetPushDesire marks the lane,
	-- #222).
	if bot._pushHeldAt ~= nil and DotaTime() - (bot._pushHeldAt[lane] or -999) <= 0.5 then
		return false
	end
	local location = bot:GetLocation()
	local enemiesNear = #Fu.GetEnemiesNearLoc(location, 1600)
	if enemiesNear >= 2 and enemiesNear > #Fu.GetAlliesNearLoc(location, 1600) then
		return false
	end
	return everyone
		or Fu.IsCore(bot)
		or GetUnitToLocationDistance(bot, GetLaneFrontLocation(GetTeam(), lane, 0)) <= SUPPORT_RANGE
end

-- The lane push desire with the strength push: baseDesire (Push.GetPushDesire) raised to FLOOR on the window's lane
-- for a bot that joins, kept under the bot's own retreat desire (mode_retreat_generic.lua bot._retreatFinalDesire).
local DefendForecast = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
function StrengthPush.LaneDesire(bot, lane, baseDesire)
	-- The team tick first, whichever bot asks: a bot held off the push below still keeps the window's clock. Game 249,
	-- t=2377-2411: Lion, Silencer and Slardar were sent home and returned before the tick, and Life Stealer's push modes
	-- were not asked, so nobody ticked and the window stood open for 34s with nobody pushing.
	local okTick, state = pcall(TickTeam, bot)
	if not okTick and not StrengthPush._errorLogged then
		StrengthPush._errorLogged = true
		print(string.format("[SHy-ERROR] t=%.0f strength-push tick: %s", DotaTime(), tostring(state)))
	end
	-- #388: a bot the defend forecast sends to a tower leaves the push (its desire capped, a kill push excepted), and
	-- the strength floor below does not pull it back (also when its desire was already under the cap).
	local forecastCap, heldOff = DefendForecast.PushDesire(bot, baseDesire)
	if heldOff then
		return forecastCap
	end
	local base = type(baseDesire) == "number" and baseDesire or 0
	-- A support the wave watch sent out of the push group for a creep wave at our tower (#333, game 101 t=773 / t=1755;
	-- mode_farm_generic.lua FarmMode.WaveClaimDesire stamps bot._pushSpareClaimAt every desire of that claim): its
	-- push desire stays under the claim's farm desire, on every lane, and it is no strength joiner meanwhile.
	if DotaTime() - (bot._pushSpareClaimAt or -999) <= 1.5 then
		local yield = math.min(base, WaveRules.PUSH_SPARE_YIELD)
		if base > yield and DotaTime() >= (bot._pushSpareYieldLogAt or -999) then
			bot._pushSpareYieldLogAt = DotaTime() + 5
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s push-yield why=wave-claim lane=%d desire=%.2f was=%.2f",
					DotaTime(),
					ShortName(bot),
					lane,
					yield,
					base
				)
			)
		end
		return yield
	end
	-- #294 split defence: a bot the base assignment gave a creep-only rim leaves the push for it (its push desire stays
	-- under its rim's defend desire, no strength floor); the rest of the window goes on. [SHy-PUSH] push-yield
	-- why=split-defend.
	local okSplit, splitDesire, _, splitDefender = pcall(DefendSplit.PushDesire, bot, base, lane)
	if okSplit and splitDefender then
		return splitDesire
	end
	if not okTick then
		return baseDesire
	end
	local closeOut = StrengthPush.CloseOutKeeps(GetTeam())
	if not state.active or state.lane ~= lane or not Joins(bot, lane, state.kind == "late-even", closeOut) then
		return baseDesire
	end
	local now = DotaTime()
	-- Read by the high-ground gate (push.lua Push.InStrengthPush): this bot gathers below it with the others.
	local strengthJoin = bot._strengthJoin or {}
	strengthJoin.lane, strengthJoin.at = lane, now
	bot._strengthJoin = strengthJoin
	local floor = StrengthPush.FLOOR
	local retreat = bot._retreatFinalDesire
	if retreat ~= nil and now - (retreat.t or -999) <= 1 and (retreat.d or 0) >= 0.2 then
		floor = math.min(floor, retreat.d - 0.02)
	end
	if floor <= base then
		return baseDesire
	end
	-- No floor on the window-end walk home (push.lua Push.WindowEndWithdrawTick stamps bot._windowEndWithdraw; game 213
	-- t=1713-1730: Huskar and Pudge got `window-end-withdraw` and `yield-group-push farm=0.70 push=0.78 why=strength` in
	-- the same second, the floor lifting push's 0.25 cap). No group-join mark either, so farm's walk is not yielded.
	-- Line (once per window end per bot): [SHy-PUSH] strength-floor-skip why=window-end.
	-- The no-return guard's lane after the walk (#87 D1 of 2026-12-30, walk.noReturnLane) gets no floor either: the
	-- floor would lift push's cap there.
	local walk = bot._windowEndWithdraw
	local walking = walk ~= nil and (walk.active == true or (walk.noReturnLane ~= nil and walk.noReturnLane == lane))
	if Rules.FloorSkip(walking, walk ~= nil and now - (walk.at or -999) or nil) then
		if bot._strengthFloorSkipEnd ~= walk.endAt and not Fu.IsMeepoClone(bot) then
			bot._strengthFloorSkipEnd = walk.endAt
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s strength-floor-skip why=window-end lane=%d floor=%.2f was=%.2f walk=%s hp=%.2f target=%s",
					now,
					ShortName(bot),
					lane,
					floor,
					base,
					tostring(walk.why),
					Fu.GetHP(bot),
					state.targetName or "-"
				)
			)
		end
		return baseDesire
	end
	-- No floor on a lane the high-ground gate refuses this bot (push.lua stamps bot._hgCap; PushRules.HgGather "cap":
	-- fewer of ours alive, the team gathers on another lane, or the gather gave up). Line (every 10 s per bot):
	-- [SHy-PUSH] strength-floor-skip why=hg-cap.
	if Rules.HgCapSkip(bot._hgCap, lane, now) then
		if now >= (bot._strengthHgCapLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._strengthHgCapLogAt = now + 10
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s strength-floor-skip why=hg-cap lane=%d floor=%.2f was=%.2f hp=%.2f target=%s",
					now,
					ShortName(bot),
					lane,
					floor,
					base,
					Fu.GetHP(bot),
					state.targetName or "-"
				)
			)
		end
		return baseDesire
	end
	-- #87's group-push mark (farm stays under it there) and our own one for StrengthPush.FarmCap.
	bot._groupPushJoin = { at = now, desire = floor, why = "strength" }
	bot._strengthPushAt = now
	if bot._strengthJoinedAt ~= state.startedAt and not Fu.IsMeepoClone(bot) then
		bot._strengthJoinedAt = state.startedAt
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s strength-join lane=%d kind=%s desire=%.2f was=%.2f hp=%.2f core=%s target=%s",
				now,
				ShortName(bot),
				lane,
				tostring(state.kind or "lead"),
				floor,
				base,
				Fu.GetHP(bot),
				tostring(Fu.IsCore(bot)),
				state.targetName or "-"
			)
		)
	end
	return floor
end

-- Farm desire during a window for a bot raised by it: at most FARM_CAP, so the bot walks to the lane.
function StrengthPush.FarmCap(bot, desire)
	if type(desire) ~= "number" or desire <= StrengthPush.FARM_CAP then
		return desire
	end
	local now = DotaTime()
	if now - (bot._strengthPushAt or -999) > 1 then
		return desire
	end
	if now >= (bot._farmYieldStrengthLogAt or -999) then
		bot._farmYieldStrengthLogAt = now + 8
		print(
			string.format(
				"[SHy-FARM] t=%.0f %s yield-strength-push farm=%.2f cap=%.2f",
				now,
				ShortName(bot),
				desire,
				StrengthPush.FARM_CAP
			)
		)
	end
	return StrengthPush.FARM_CAP
end

-- Whether the base close-out (StrengthRules.RoshanKeep, #405 / #558) holds for the team's running window, read within
-- the last two ticks. For the Roshan window call (bots/lib/systems/roshan_window.lua), which does not read it yet.
-- A human's Roshan call ends it at once, not on the next tick.
function StrengthPush.CloseOutKeeps(team)
	team = team or GetTeam()
	local state = states[team]
	return state ~= nil
		and state.active == true
		and state.closeOutKeepAt ~= nil
		and DotaTime() - state.closeOutKeepAt <= 2 * TICK_SECONDS + 1
		and not HumanRoshCall(state, team)
end
-- A bot's push floor in the window, as StrengthPush.LaneDesire sets it: FLOOR, under the bot's own retreat desire.
local function PushFloor(bot, now)
	local floor = StrengthPush.FLOOR
	local retreat = bot._retreatFinalDesire
	if retreat ~= nil and now - (retreat.t or -999) <= 1 and (retreat.d or 0) >= 0.2 then
		floor = math.min(floor, retreat.d - 0.02)
	end
	return floor
end
-- The base close-out's Roshan cap (StrengthRules.CloseOutRoshanCap, #405 / #558): while the close-out holds, a bot of
-- the window (Joins, also one already in Roshan mode) keeps its Roshan desire under its push floor. Returns the capped
-- desire, or nil. Line (once per 10 s per bot, every 2 s for one still in Roshan mode): [SHy-ROSH] strength-keep-cap,
-- with secs= (how long this bot is capped) and held= (the desire the engine holds for the mode it is in).
local function CloseOutRoshanDesire(bot, desire)
	local team = GetTeam()
	if type(desire) ~= "number" or not StrengthPush.CloseOutKeeps(team) then
		return nil
	end
	local state = states[team]
	if not Joins(bot, state.lane, state.kind == "late-even", true) then
		return nil
	end
	local now = DotaTime()
	local floor = PushFloor(bot, now)
	local value, capped = Rules.CloseOutRoshanCap(desire, floor, bot._roshWhy)
	if not capped then
		return nil
	end
	if bot._closeOutCapSince == nil or now - (bot._closeOutCapAt or -999) > 1.5 then
		bot._closeOutCapSince = now
	end
	bot._closeOutCapAt = now
	if now >= (bot._closeOutCapLogAt or -999) and not Fu.IsMeepoClone(bot) then
		local mode = bot:GetActiveMode()
		bot._closeOutCapLogAt = now + (mode == BOT_MODE_ROSHAN and 2 or 10)
		print(
			string.format(
				"[SHy-ROSH] t=%.0f %s strength-keep-cap desire=%.2f was=%.2f why=%s floor=%.2f mode=%s lane=%s target=%s secs=%.1f held=%.2f",
				now,
				ShortName(bot),
				value,
				desire,
				tostring(bot._roshWhy),
				floor,
				tostring(mode),
				tostring(state.lane),
				state.targetName or "-",
				now - bot._closeOutCapSince,
				bot:GetActiveModeDesire() or -1
			)
		)
	end
	return value
end

-- Roshan desire (wrapped at the end of mode_roshan_generic.lua): raised to ROSH_BOOST for a bot of a team in a Roshan
-- first, when its own Roshan reason is one the mode would not call (timer at a low desire, before 20 min without a
-- kill, the human invite). Already called takes (team-call, kill-window, ping, finishing) and refusals stay as they
-- are. Log [SHy-ROSH] strength-boost.
function StrengthPush.RoshanDesire(bot, desire)
	-- The base close-out's cap comes first: a team-call (0.96) is above the boost check below.
	local capped = CloseOutRoshanDesire(bot, desire)
	if capped ~= nil then
		return capped
	end
	if type(desire) ~= "number" or desire >= StrengthPush.ROSH_BOOST then
		return desire
	end
	local state = states[GetTeam()]
	local now = DotaTime()
	if state == nil or not state.roshanFirstOn or now - state.lastTick > 2 * TICK_SECONDS + 1 then
		return desire
	end
	if not Rules.ROSH_BOOSTABLE[Rules.RoshBase(bot._roshWhy)] then
		return desire
	end
	if not bot:IsAlive() or bot:IsIllusion() or bot:GetLevel() < 6 or Fu.GetHP(bot) < MIN_HP then
		return desire
	end
	-- #405 ("Only the sent bot leaves"): a bot the defend forecast holds off the push keeps defending, so the Roshan
	-- first does not raise it either (the read of StrengthPush.LaneDesire and DefendForecast.SentOff). A window kept
	-- through a forecast can still decide a Roshan first: TickTeam reads Roshan before the forecast.
	local _, heldOff = DefendForecast.PushDesire(bot, 0)
	if heldOff then
		if now >= (bot._strengthRoshSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._strengthRoshSkipLogAt = now + 10
			print(
				string.format(
					"[SHy-ROSH] t=%.0f %s boost-skip why=forecast desire=%.2f rosh=%s",
					now,
					ShortName(bot),
					desire,
					tostring(bot._roshWhy)
				)
			)
		end
		return desire
	end
	local boost = StrengthPush.ROSH_BOOST
	local retreat = bot._retreatFinalDesire
	if retreat ~= nil and now - (retreat.t or -999) <= 1 and (retreat.d or 0) >= 0.2 then
		boost = math.min(boost, retreat.d - 0.02)
	end
	if boost <= desire then
		return desire
	end
	bot._strengthPushAt = now
	if now >= (bot._strengthRoshLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._strengthRoshLogAt = now + 10
		print(
			string.format(
				"[SHy-ROSH] t=%.0f %s strength-boost desire=%.2f was=%.2f why=%s",
				now,
				ShortName(bot),
				boost,
				desire,
				tostring(bot._roshWhy)
			)
		)
	end
	return boost
end

-- The high-ground go on the window's lane (game 104 fix 6: from 29:45 to 30:31 the five waited at the lane front,
-- `lock-capped ... five=ahead`, hgMode=go came at 30:29 and `strength-end why=timeout` at 30:31, 46s after the
-- arrival). Called by bots/lib/systems/push.lua when a bot's push on a lane near their fountain may go up (hgMode go,
-- or no enemy alive). The first one after the start starts a high-ground target's hold clock (StrengthRules.EndWhy).
-- Line (once per window): [SHy-PUSH] strength-hg-go lane= target= after= arrivedAgo=.
function StrengthPush.NoteHgGo(team, lane, now)
	local state = states[team]
	if state == nil or not state.active or state.lane ~= lane or state.hgGoAt ~= nil then
		return
	end
	state.hgGoAt = now
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-hg-go lane=%s target=%s after=%.0f arrivedAgo=%s",
			now,
			TeamName(team),
			tostring(lane),
			state.targetName or "-",
			now - (state.startedAt or now),
			state.arrivedAt ~= nil and string.format("%.0f", now - state.arrivedAt) or "-"
		)
	)
end

-- An advantage window of this team ended (called by bots/lib/systems/push.lua, Push.NoteStrengthWindowEnd): no new
-- window starts while the walk home after it runs (StrengthRules.WindowEndHold, game 213 fix). A running window goes on.
-- now nil: a new advantage window started (the walk home is off, so is the hold).
function StrengthPush.NoteWindowEnd(team, now, why)
	local state = TeamState(team)
	state.advEndAt, state.advEndWhy = now, why
end

-- For tests: the team tick.
StrengthPush._Tick = TickTeam
-- For tests and other systems: the team's window (active, lane, targetName, startedAt).
function StrengthPush.State(team)
	return TeamState(team or GetTeam())
end
-- The close-out for push.lua's walk home after a push window (PushRules.WindowEndWithdraw closeOut, #405 / #87): go and
-- why ("lead" or "dead") while a strength window runs and the team's last read said go within
-- StrengthRules.CLOSE_OUT_FRESH seconds; else false. Without PR #558's StrengthRules.CloseOut it is always false.
function StrengthPush.CloseOutGo(team)
	local state = states[team or GetTeam()]
	if state == nil or not state.active or not Rules.CloseOutFresh(state.closeOut, DotaTime()) then
		return false, nil
	end
	return true, state.closeOut.why
end

-- The lane and target an advantage window should take from the strength push (#12, game 101 t=1633-1680: the strength
-- push on lane 2 / badguys_tower4 ended `why=roshan-first`; after the Aegis the strength push went back to lane 2, but
-- the Aegis window picked lane 1 / badguys_tower2_top from where the bots stood, and the team split). A running window:
-- its lane and target ("strength"). For an Aegis window (aegisWindow): the lane and target of a window that ended for
-- the Aegis less than ROSH_HINT_SECONDS ago, while that target stands ("aegis-strength"). Returns lane, target, why, or
-- nil.
StrengthPush.ROSH_HINT_SECONDS = 180
function StrengthPush.LaneHint(team, aegisWindow)
	local state = states[team or GetTeam()]
	if state == nil then
		return nil
	end
	if state.active and state.lane ~= nil and Alive(state.target) then
		return state.lane, state.target, "strength"
	end
	if
		aegisWindow
		and state.roshanLane ~= nil
		and DotaTime() - (state.roshanEndAt or -999) <= StrengthPush.ROSH_HINT_SECONDS
		and Alive(state.roshanTarget)
	then
		return state.roshanLane, state.roshanTarget, "aegis-strength"
	end
	return nil
end

-- The team's push lane switch (PR #327 item 23, maintainer 2026-12-24; bots/lib/systems/lane_switch_rules.lua): a
-- running window moves to the lane and T3 of the team's fresh switch record (push.lua Push.NoteLaneSwitch,
-- Utils.GameStates.pushLaneSwitch[team]), once per record and window, so it agrees with the advantage window. Game 216
-- t=2220-2221: the hold's `switch-lane lane=1` inside this window on lane 2 changed nothing here. The move starts the
-- window's clocks again (StrengthRules.EndWhy): the gather from now (startedAt, so strength-join prints again for the
-- new lane), the arrival, and the high-ground go (a T3 is a high-ground target). Line (per move):
-- [SHy-PUSH] strength-lane why=switch lane= was= target= wasTarget= from= (the bot that picked it) age= (the record's).
local LaneSwitchRules = require(GetScriptDirectory() .. "/lib/systems/lane_switch_rules")
function StrengthPush.FollowLaneSwitch(state, team, now)
	if state == nil or not state.active then
		return
	end
	local records = type(Utils.GameStates) == "table" and Utils.GameStates.pushLaneSwitch or nil
	local record = records ~= nil and records[team] or nil
	-- Most calls: no fresh switch (no table built for the rule then).
	if not LaneSwitchRules.Fresh(record, now) then
		return
	end
	local taken = state.laneSwitchTaken
	local lane, why = LaneSwitchRules.Follow({
		record = record,
		now = now,
		lane = state.lane,
		seen = taken ~= nil and taken.startedAt == state.startedAt and taken.at or nil,
		standing = Alive(record.target),
	})
	if lane == nil then
		-- A strength push on top or bot does not cross to the other one (#614 decision 2026-12-28: "only to the lane
		-- near to it"). Line (once per record): strength-lane-skip why=not-neighbour lane= (the record's) was= by=.
		if why ~= nil and state.laneSwitchRefusedAt ~= record.at then
			state.laneSwitchRefusedAt = record.at
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s strength-lane-skip why=%s lane=%s was=%s target=%s by=%s",
					now,
					TeamName(team),
					why,
					tostring(record.lane),
					tostring(state.lane),
					state.targetName or "-",
					tostring(record.by or "-")
				)
			)
		end
		return
	end
	local was, wasTarget = state.lane, state.targetName
	state.lane, state.target, state.targetName = lane, record.target, TargetName(record.target)
	state.startedAt, state.arrivedAt, state.hgGoAt = now, nil, nil
	state.highGround = Rules.HighGroundTier(3)
	-- Unseen (a T3 in fog): counted as full, as the window's own pick does (LaneEntries).
	state.lastTargetHp = SeenHpRatio(record.target) or 1
	state.laneSwitchTaken = { at = record.at, startedAt = now }
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s strength-lane why=switch lane=%d was=%s target=%s wasTarget=%s from=%s age=%.0f",
			now,
			TeamName(team),
			lane,
			tostring(was),
			state.targetName or "-",
			tostring(wasTarget or "-"),
			tostring(record.by or "-"),
			now - record.at
		)
	)
end

return StrengthPush
