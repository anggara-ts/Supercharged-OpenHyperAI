-- Shared bot system: the defend forecast (#388). Reads which of our outer towers (T1 / T2) the enemy will hit next
-- and sends bots there before the first hit, or keeps our push when it wins the race (a base-race trade). The rules are
-- in bots/lib/systems/defend_forecast_rules.lua; this file reads the game for them once a second for the team.
--
-- Game 122: Radiant's five took Dire's bottom T1 at t=855 and stayed in that lane; Dire's bottom T2 was first hit at
-- ~t=865-870 while Dire's five finished the Radiant mid T1 (fell t=891). The defence started from ~7400 away when the
-- T2 was already being hit (`tower-undefended lane=bot tier=2 heroes=5`), and the T2 fell at t=922.
--
-- Hooks (small, so other work on the defend and push files stays apart):
--   DefendForecast.DefendDesire  bots/lib/systems/defend.lua, the Defend.GetDefendDesire wrapper: a sent bot reads
--                                Rules.SENT_DESIRE on the forecast lane (only over the cuts in Rules.LIFT).
--   DefendForecast.PushDesire    bots/lib/systems/strength_push.lua, StrengthPush.LaneDesire (every push mode's
--                                GetDesire goes through it): a sent bot's push is capped and the strength floor does
--                                not pull it back.
--   DefendForecast.SentOff       strength_push.lua, the team tick of a running window: the bots held off the push
--                                right now are not counted as its pushers (#405).
--   DefendForecast.SentGatePass  defend.lua's commit gate: Valve's lane pick does not zero a sent bot's forecast lane.
--   DefendForecast.HoldSpot      Defend.DefendThink for a T1 / T2: a sent bot waits behind the tower before the hits,
--                                and a hold-only bot (1-2 of ours against 3+) waits 1200+ back, out of the group's reach.
--   DefendForecast.BotValue      the defender value (bots/lib/data/defend_value_spells.lua), read live.
--   DefendForecast.LonePick      the bot that answers creeps alone at our high ground / Ancient.
-- The TP to a far tower is the defend mode's own TP rule (ability_item_usage_generic.lua), as for any defence; it asks
-- DefendForecast.SentTpSpot (src=forecast) and DefendForecast.LoneTpSpot (src=lone).
--
-- Logs ([SHy-DEFEND], once per change, each at most every few seconds):
--   forecast-lane lane= tier= enemies= seenAge= why=tower-fell|group-near|wave trade=keep-push|pre-defend ...
--   forecast-act act=pre-defend|split|keep-push|keep-farm late= drop=release|need (per bot, when it is sent or no
--                  longer sent; drop= why a sent bot was dropped)
--   forecast-absent why=channel|mode|tp-unused|tp-spent|walk sentFor= dist= mode= tp=<at send>/<now> (per bot, once per
--                  send: still over Rules.ABSENT_DIST from the tower Rules.ABSENT_AFTER seconds after it was sent)
--   forecast-keep why=margin|min-time|gap (team: the trade kept against the fresh read, Rules.TradeHeld)
--   forecast-keep why=min-time sentFor= (bot: kept sent for Rules.SENT_MIN although the plan would drop it)
--   forecast-check lane= tier= ours= enemies= sent= late= sentNear= nearestSent= (once per forecast, when its tower
--                  first loses HP: ours = our heroes there; the forecast worked when ours>=1; sent=0 when nobody could
--                  arrive in time; sentNear = sent bots within Rules.ABSENT_DIST, nearestSent = the nearest one's distance)
--   forecast-end tradeFlips= churn=, forecast-skip (a sent bot whose defend reason the forecast may not lift), lone-pick
--   forecast-end why=dead (game 251: a held forecast whose heroes died, Rules.PickLane; why=gone: they left)
--   lone-pick ... via=tp|walk, lone-tp-unused dist= walkEta= (game 212: a counted TP not cast, the walk counts then)
--   lone-pick ... pick=rim|none pool=rim|free|all assigned= sent= hurt= there= (game 242: the base assignment's rim
--                  bots answer, else only free bots), lone-keep lane= desire= mode= dist= (a free pick kept through the
--                  base assignment's cut)
--   lone-heroes act=keep|end why=even|creeps|outnumbered|wave-gone|no-desire|got-rim|sent|hurt|timeout|repicked
--                  lane= enemies= seen= ours= creeps= for= desire= read= src=read|fight|tower|- fight=seen/fog/ours
--                  then=retreat|- (game 257: a free pick whose wave enemy heroes came near, Rules.LoneHeroesHold;
--                  2026-12-27: then=retreat starts the retreat yield)
--   retreat-yield lane= from= desire= left= retreat= read= (2026-12-27: the defend desire of a pick that ended
--                  outnumbered is 0 on every lane for Rules.LONE_YIELD_SECONDS, on its start and every 3s)
--   forecast-hold-spot why=wait|hold-only back= groupEta= fromGroup= (game 212: a hold-only bot's spot, on change)
--   forecast-gate-pass lane= why=other-lane|committed-other (game 212: Valve's lane pick let through for a sent bot)
--   forecast-farm camp= dist= theirTake= back= hp= (a sent bot farms a camp near the hold spot instead of standing)
--   forecast-farm-end why=recall|enemy|ended|cleared|hp|stayer secs= back=
--   forecast-farm-skip why=recall|camp|stayer|hp|enemy camp= dist= theirTake= (a waiting bot that does not farm)
--   forecast-end why=given-up hp= (live game 131: the defend mode refuses the tower to everyone, Rules.GivenUp)
--   given-up-on / given-up-release why=creeps-only|glyph|hp, each with lane= tier= hp= heroes= heroAge= glyph= floor=
--                  (live game 137: the given-up latch of a lane tower, Rules.GivenUpHeld; once per change)
--   contest-on / contest-read (while on, when ours or theirs changes) / contest-off
--                  why=hp|alone|outnumbered|no-forecast|base-threat / contest-end result=held|fell dur=, each
--                  with lane= tier= hp= ours= theirs= (after game 131: a given-up tower defended when we are as many as
--                  they are, Rules.Contest); [SHy-GLYPH] glyph-skip why=given-up (a given-up T1 / T2 gets no save Glyph)
-- The team pre-defends (TeamPreDefend): [SHy-PUSH] strength-skip why=pre-defend (no new strength push); a running one
-- goes on without the sent bots (SentOff; [SHy-PUSH] strength-goes-on / strength-few-pushers, strength_push.lua).
local DefendForecast = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")
local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
local ValueSpells = require(GetScriptDirectory() .. "/lib/data/defend_value_spells")
local GatherCamp = require(GetScriptDirectory() .. "/lib/systems/gather_camp")
-- 2026-12-28 (Q18 / Q25): the objective hold (a creep wave does not pull bots off Roshan / the Tormentor when the
-- objective dies before the wave takes a building).
local ObjectiveHold = require(GetScriptDirectory() .. "/lib/systems/objective_hold")
local BotMode, Lane, Tower, Barracks = Dota.BotMode, Dota.Lane, Dota.Tower, Dota.Barracks

local LANES = { Lane.Top, Lane.Mid, Lane.Bot }
local LANE_NAMES = { [Lane.Top] = "top", [Lane.Mid] = "mid", [Lane.Bot] = "bot" }
local OUTER_TOWERS = {
	[Lane.Top] = { Tower.Top1, Tower.Top2 },
	[Lane.Mid] = { Tower.Mid1, Tower.Mid2 },
	[Lane.Bot] = { Tower.Bot1, Tower.Bot2 },
}
local LANE_TOWERS = {
	[Lane.Top] = { Tower.Top1, Tower.Top2, Tower.Top3 },
	[Lane.Mid] = { Tower.Mid1, Tower.Mid2, Tower.Mid3 },
	[Lane.Bot] = { Tower.Bot1, Tower.Bot2, Tower.Bot3 },
}
local LANE_BARRACKS = {
	[Lane.Top] = { Barracks.TopRanged, Barracks.TopMelee },
	[Lane.Mid] = { Barracks.MidRanged, Barracks.MidMelee },
	[Lane.Bot] = { Barracks.BotRanged, Barracks.BotMelee },
}
local PUSH_MODES = {
	[BotMode.PushTowerTop] = Lane.Top,
	[BotMode.PushTowerMid] = Lane.Mid,
	[BotMode.PushTowerBot] = Lane.Bot,
}
local DEFEND_MODES = {
	[BotMode.DefendTowerTop] = Lane.Top,
	[BotMode.DefendTowerMid] = Lane.Mid,
	[BotMode.DefendTowerBot] = Lane.Bot,
}
-- Modes a bot is not pulled out of: retreat, Roshan, a fight, saving an ally, dodging.
local BUSY_MODES = {
	[BotMode.Retreat] = true,
	[BotMode.Roshan] = true,
	[BotMode.Attack] = true,
	[BotMode.DefendAlly] = true,
	[BotMode.EvasiveManeuvers] = true,
}
-- Map-scale choices: enemy heroes this close to our Ancient (seen within 5s) are the base defence's job (no forecast);
-- an enemy hero this close to a bot (seen within 3s) keeps it where it is; a building under this HP ratio with our
-- pusher this close is about to fall (the pusher stays); the enemy group hits the tower from this far.
local BASE_RADIUS = 4000
local ENEMY_NEAR_BOT = 1200
local FINISH_HP = 0.25
local FINISH_DIST = 1200
local ENEMY_REACH = 700
local OUR_REACH = 600
-- No bot is pulled out of its lane before 10:00. Not the bots' own laning flag (bot.isInLanePhase, the laning mode): it
-- stays on until a T1 of the bot's lane falls, up to 15:00 (#352), and game 122's forecast case was at 14:15.
local LANING_END = 600
-- A sent bot whose defend reason the forecast may not lift (forecast-skip) is not free for this long, so its slot
-- goes to another bot and its push is not capped.
local SKIP_HOLD = 10
-- A sent bot leaves its job in these modes (Rules.Plan release), and in a fight (attack, saving an ally) farther than
-- RELEASE_NEAR from the forecast tower; a fight at the tower is the defence itself, and dodging (evasive maneuvers) or
-- its own TP channel never releases it.
local RELEASE_MODES = { [BotMode.Retreat] = true, [BotMode.Roshan] = true }
local FIGHT_MODES = { [BotMode.Attack] = true, [BotMode.DefendAlly] = true }
local RELEASE_NEAR = 1600
-- A released bot is not picked again for Rules.RELEASE_HOLD seconds (its mode often flickers: game 130, Visage's FLIP
-- line defend_tower_mid > attack > defend_tower_mid within 4s).
local RELEASE_HOLD = Rules.RELEASE_HOLD
-- A lone pick's team-objective modes (Rules.LoneObjectivePool): Roshan, and the Tormentor (mode_assemble_with_humans,
-- BOT_MODE_ASSEMBLE_WITH_HUMANS 15; game 276 t=1712 doing-tormentor in mode=assemble_with_humans).
local OBJECTIVE_MODES = { [BotMode.Roshan] = true, [BOT_MODE_ASSEMBLE_WITH_HUMANS or 15] = true }

local teams = {}
local function TeamState()
	local team = GetTeam()
	local st = teams[team]
	if st == nil then
		st = {
			at = -999,
			acts = {},
			spots = {},
			alive = {},
			fell = {},
			lone = {},
			actLog = {},
			creeps = {},
			changes = {},
			sentAt = {},
			tradeFlips = 0,
			-- The contest of a given-up tower (Rules.Contest), keyed lane * 10 + tier: { on, since, offAt, ours, theirs,
			-- hp, ids }; contestSamples: the enemy counts near it for Rules.Peak; givenUp: the towers given up now.
			contests = {},
			contestSamples = {},
			givenUp = {},
			-- givenUpLatch: towers given up (lane * 10 + tier = true) while a hero push holds them (Rules.GivenUpHeld);
			-- sentInfo: per sent bot, where it was sent from ({ at, dist, tp, eta, logged }) for forecast-absent.
			givenUpLatch = {},
			sentInfo = {},
			-- resendBlock: per bot, a forecast it was sent to from another lane that ended with no hit ({ lane, tier,
			-- at, enemies, hp }, Rules.ResendLeft); towerHp: the forecast tower's HP ratio at the last tick.
			resendBlock = {},
		}
		teams[team] = st
	end
	return st
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end
local function TeamName()
	return GetTeam() == TEAM_DIRE and "dire" or "radiant"
end
local function Dist(a, b)
	return Fu.GetLocationToLocationDistance(a, b)
end

-- Enemy heroes alive and seen within the last SEEN_AGE seconds: { loc, age }.
local function EnemySightings(enemyTeam)
	local list = {}
	for _, playerId in ipairs(GetTeamPlayers(enemyTeam)) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil and seen.time_since_seen <= Rules.SEEN_AGE then
				list[#list + 1] = { id = playerId, loc = seen.location, age = seen.time_since_seen }
			end
		end
	end
	return list
end
-- Sightings within radius of loc (and of loc2 when given), seen within maxAge: count, youngest age, nearest distance
-- to loc, that nearest one's spot, and the player IDs counted.
local function CountNear(sightings, loc, radius, maxAge, loc2)
	local count, minAge, minDist, nearestLoc, ids = 0, nil, math.huge, nil, {}
	for _, s in ipairs(sightings) do
		if s.age <= (maxAge or Rules.SEEN_AGE) then
			local d = Dist(s.loc, loc)
			if d <= radius or (loc2 ~= nil and Dist(s.loc, loc2) <= radius) then
				count = count + 1
				ids[count] = s.id
				minAge = minAge == nil and s.age or math.min(minAge, s.age)
				if d < minDist then
					minDist, nearestLoc = d, s.loc
				end
			end
		end
	end
	return count, minAge, minDist, nearestLoc, ids
end

local function IsUp(unit)
	return unit ~= nil and unit:IsAlive()
end
-- Our next standing outer tower of a lane and its tier (1 or 2), or nil.
local function NextOuterTower(team, lane)
	for tier, id in ipairs(OUTER_TOWERS[lane]) do
		local tower = GetTower(team, id)
		if IsUp(tower) then
			return tower, tier
		end
	end
	return nil, nil
end
-- The enemy's next building on a lane (towers, barracks, T4s, Ancient), or nil.
local function EnemyLaneTarget(enemyTeam, lane)
	for _, id in ipairs(LANE_TOWERS[lane]) do
		local tower = GetTower(enemyTeam, id)
		if IsUp(tower) then
			return tower
		end
	end
	for _, id in ipairs(LANE_BARRACKS[lane]) do
		local barracks = GetBarracks(enemyTeam, id)
		if IsUp(barracks) then
			return barracks
		end
	end
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local tower = GetTower(enemyTeam, id)
		if IsUp(tower) then
			return tower
		end
	end
	local ancient = GetAncient(enemyTeam)
	return IsUp(ancient) and ancient or nil
end

-- Where our outer towers stand and when they fell (a tower's spot is remembered while it stands).
local function UpdateTowers(st, team, now)
	for _, lane in ipairs(LANES) do
		for tier, id in ipairs(OUTER_TOWERS[lane]) do
			local key = lane * 10 + tier
			local tower = GetTower(team, id)
			if IsUp(tower) then
				st.alive[key] = true
				st.spots[key] = tower:GetLocation()
			elseif st.alive[key] then
				st.alive[key] = false
				st.fell[key] = now
			end
		end
	end
end

local function ReadLane(st, team, enemyTeam, lane, sightings, now)
	local tower, tier = NextOuterTower(team, lane)
	if tower == nil then
		return nil
	end
	local towerLoc = tower:GetLocation()
	local previousSpot = tier == 2 and st.spots[lane * 10 + 1] or nil
	local enemies, seenAge, enemyDist, enemyLoc, ids =
		CountNear(sightings, towerLoc, Rules.NEAR_RADIUS, nil, previousSpot)
	local fellAt = tier == 2 and st.fell[lane * 10 + 1] or nil
	local front = GetLaneFrontLocation(enemyTeam, lane, 0)
	local theirs = EnemyLaneTarget(enemyTeam, lane)
	local frontPast = front ~= nil and theirs ~= nil and Dist(front, towerLoc) < Dist(front, theirs:GetLocation())
	local frontHeroes, frontAge, frontIds = 0, nil, nil
	if front ~= nil then
		local _
		frontHeroes, frontAge, _, _, frontIds = CountNear(sightings, front, Rules.FRONT_RADIUS)
	end
	local why = Rules.LaneWhy({
		enemies = enemies,
		fellAgo = fellAt ~= nil and now - fellAt or nil,
		frontPast = frontPast,
		frontHeroes = frontHeroes,
	})
	if why == "wave" then
		if frontHeroes >= enemies then
			ids = frontIds
		end
		enemies, seenAge = math.max(enemies, frontHeroes), frontAge
		enemyDist = front ~= nil and Dist(front, towerLoc) or enemyDist
		enemyLoc = front or enemyLoc
	end
	return {
		lane = lane,
		tier = tier,
		why = why,
		enemies = enemies,
		ids = ids,
		seenAge = seenAge,
		enemyDist = enemyDist,
		enemyLoc = enemyLoc,
		tower = tower,
	}
end

-- Our push: the lane most of our bots push, its target, and the time to take it; nil when no bot pushes. A bot the
-- forecast sent (sentIds) is not a pusher: it leaves the push, and counting it while its mode switches made our take
-- time swing (game 130, radiant t=2313-2317: ourTake 30, 37, 28, 31 with pushers 2, 1, 3, 3).
local function ReadPush(team, enemyTeam, members, sentIds)
	local perLane = {}
	local pushing = {}
	for _, member in ipairs(members) do
		local lane = PUSH_MODES[member:GetActiveMode()]
		if sentIds[member:GetPlayerID()] then
			lane = nil
		end
		pushing[member] = lane
		if lane ~= nil then
			perLane[lane] = (perLane[lane] or 0) + 1
		end
	end
	local pushLane, best = nil, 0
	for _, lane in ipairs(LANES) do
		if (perLane[lane] or 0) > best then
			pushLane, best = lane, perLane[lane]
		end
	end
	if pushLane == nil then
		return nil
	end
	local target = EnemyLaneTarget(enemyTeam, pushLane)
	if target == nil then
		return nil
	end
	local push = { lane = pushLane, target = target, pushers = {}, finishing = {}, n = 0 }
	local distSum, speedSum = 0, 0
	local hpRatio = target:GetHealth() / math.max(1, target:GetMaxHealth())
	for _, member in ipairs(members) do
		if pushing[member] == pushLane then
			local d = GetUnitToUnitDistance(member, target)
			push.pushers[member:GetPlayerID()] = true
			push.finishing[member:GetPlayerID()] = hpRatio < FINISH_HP and d <= FINISH_DIST
			push.n = push.n + 1
			distSum = distSum + d
			speedSum = speedSum + member:GetCurrentMovementSpeed()
		end
	end
	push.take = Rules.TakeTime(target:GetHealth(), push.n, distSum / push.n - OUR_REACH, speedSum / push.n)
	return push
end

-- defend.lua's base assignment (basePushWindow.Skip): the objective hold keeps this Tormentor bot off every threatened
-- rim (ObjectiveHold.ForRims; base-assign-skip why=objective).
function DefendForecast.ObjectiveHoldRims(member, rims)
	return ObjectiveHold.ForRims(member, rims)
end
-- The defender value of a hero now: a wave-clear / area-disable spell it has learned, off cooldown, with the mana.
-- Cached a second per hero. Returns { clear, disable, clearSpell, disableSpell }.
function DefendForecast.BotValue(unit)
	if unit == nil then
		return nil
	end
	local now = DotaTime()
	local cached = unit._defendValue
	if cached ~= nil and now - cached.at < 1 then
		return cached
	end
	local value = { at = now, clear = false, disable = false }
	for _, spec in ipairs(ValueSpells[ShortName(unit)] or {}) do
		local ability = unit:GetAbilityByName(spec.name)
		if Fu.CanCastAbility(ability) and unit:GetMana() >= (ability:GetManaCost() or 0) then
			if spec.kind == "clear" or spec.kind == "both" then
				value.clear = true
				value.clearSpell = value.clearSpell or spec.name
			end
			if spec.kind == "disable" or spec.kind == "both" then
				value.disable = true
				value.disableSpell = value.disableSpell or spec.name
			end
		end
	end
	unit._defendValue = value
	return value
end

local function TpReady(unit)
	return Fu.CanCastAbility(Fu.Utils.GetItemFromFullInventory(unit, "item_tpscroll"))
end
-- defend.lua canReach (the T1 / T2 defence): a TP, Nature's Prophet's or Tinker's teleport ready, or a walk within
-- Rules.REACH_WALK seconds, or within the enemy's take time (Rules.WalkReach; defend.lua reads the same for a sent bot
-- through DefendForecast.SentWalkReach).
local function CanReach(unit, tpReady, dist, speed, theirTake)
	return tpReady
		or Fu.CanCastAbility(unit:GetAbilityByName("furion_teleportation"))
		or Fu.CanCastAbility(unit:GetAbilityByName("tinker_keen_teleport"))
		or Rules.WalkReach(dist / math.max(100, speed or 0), theirTake)
end

local function OurBots(team)
	local list = {}
	for i = 1, #GetTeamPlayers(team) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and not member:IsIllusion() and IsPlayerBot(member:GetPlayerID()) then
			list[#list + 1] = member
		end
	end
	return list
end

local function SentNames(acts, names)
	local list = {}
	for id, act in pairs(acts) do
		if act.act == "pre-defend" or act.act == "split" then
			list[#list + 1] = names[id] or tostring(id)
		end
	end
	table.sort(list)
	return #list > 0 and table.concat(list, ",") or "-"
end

-- Our heroes or theirs alive now (a death is a new situation for the trade).
local function AliveCount(team)
	local n = 0
	for _, playerId in ipairs(GetTeamPlayers(team)) do
		if IsHeroAlive(playerId) then
			n = n + 1
		end
	end
	return n
end

-- forecast-end: tradeFlips= the trade switches that were not a new situation (Rules.TradeHeld), tradeChurn= the most
-- of them within Rules.TRADE_CHURN_WINDOW seconds, resetFlips= switches on a new situation; churn= the most sent /
-- not-sent changes one bot made within Rules.CHURN_WINDOW seconds in this forecast (Rules.Churn).
local function EndForecast(st, previous, now, why, hp)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s forecast-end lane=%s tier=%s why=%s dur=%.0f hit=%s tradeFlips=%d tradeChurn=%d resetFlips=%d churn=%d hp=%s",
			now,
			TeamName(),
			tostring(LANE_NAMES[previous.lane]),
			tostring(previous.tier),
			why,
			now - (previous.since or now),
			tostring(st.checked == true),
			st.tradeFlips or 0,
			st.tradeChurn or 0,
			st.resetFlips or 0,
			st.churn or 0,
			hp ~= nil and string.format("%.2f", hp) or "-"
		)
	)
	-- The re-send hold (Rules.ResendLeft): the bots sent from another lane to a tower that was never hit.
	for id, info in pairs(st.sentInfo or {}) do
		if Rules.BlocksResend(why, st.checked == true, info.offLane) then
			st.resendBlock[id] = {
				lane = previous.lane,
				tier = previous.tier,
				at = now,
				enemies = previous.enemies or 0,
				hp = st.towerHp,
			}
		end
	end
	st.checked, st.checkHp, st.logKey, st.actLog = nil, nil, nil, {}
	st.towerHp, st.towerLoc = nil, nil
	st.tradeFlips, st.churn, st.changes, st.sentAt, st.sentInfo = 0, 0, {}, {}, {}
	st.tradeTimes, st.tradeChurn, st.resetFlips = {}, 0, 0
	st.keptWhy, st.pushTarget, st.pushAt, st.aliveKey, st.decisionAt = nil, nil, nil, nil, nil
end

-- forecast-check: once per forecast, when its tower first loses HP.
local function CheckFirstHit(st, forecast, tower, now, late, sentNear, nearestSent)
	local hp = tower:GetHealth()
	local sent = 0
	for _, act in pairs(st.acts) do
		if Rules.IsSent(act.act) then
			sent = sent + 1
		end
	end
	if st.checkHp ~= nil and hp < st.checkHp and not st.checked then
		st.checked = true
		local towerLoc = tower:GetLocation()
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-check lane=%s tier=%d ours=%d enemies=%d hp=%.2f since=%.0f trade=%s sent=%d late=%d sentNear=%d nearestSent=%s",
				now,
				TeamName(),
				tostring(LANE_NAMES[forecast.lane]),
				forecast.tier or 0,
				#Fu.GetAlliesNearLoc(towerLoc, 1600),
				#Fu.GetLastSeenEnemiesNearLoc(towerLoc, 1600),
				hp / math.max(1, tower:GetMaxHealth()),
				now - (forecast.since or now),
				tostring(st.decision),
				sent,
				late,
				sentNear or 0,
				(nearestSent ~= nil and nearestSent ~= math.huge) and string.format("%.0f", nearestSent) or "-"
			)
		)
	end
	st.checkHp = hp
end

-- Our bots once per tick (read before the given-up check, which the contest needs, and used again for the plan).
local function BotFacts(members, sightings)
	local list = {}
	for _, member in ipairs(members) do
		list[#list + 1] = {
			member = member,
			id = member:GetPlayerID(),
			mode = member:GetActiveMode(),
			speed = member:GetCurrentMovementSpeed(),
			tpReady = TpReady(member),
			hp = Fu.GetHP(member),
			level = member:GetLevel(),
			channeling = member:IsChanneling(),
			enemyNear = (CountNear(sightings, member:GetLocation(), ENEMY_NEAR_BOT, 3)),
		}
	end
	return list
end

-- A bot whose sent lift was refused (forecast-skip) within SKIP_HOLD seconds. A refusal for the tower's HP
-- (tower-low-or-no-tp) from before the tower's contest came on does not count: the contest lifted that cut.
-- contest: the forecast tower's contest when it is on, else nil.
local function Refused(bot, contest, now)
	local at = bot._forecastSkipAt
	if at == nil or now - at > SKIP_HOLD then
		return false
	end
	if contest ~= nil and at < contest.since and bot._forecastSkipWhy == "tower-low-or-no-tp" then
		return false
	end
	return true
end
-- The team's forecast tower's contest when it is on, else nil.
local function OnContest(st)
	local forecast = st ~= nil and st.forecast or nil
	local contest = forecast ~= nil and st.contests[forecast.lane * 10 + forecast.tier] or nil
	return (contest ~= nil and contest.on) and contest or nil
end

-- Our heroes for a contest at a tower (Rules.Contest ours): anyone within Rules.CONTEST_NEAR (bots in any mode, and
-- humans), anyone teleporting in, and bots free for it (Rules.Free; a bot finishing a building elsewhere is left in)
-- that arrive within Rules.CONTEST_ETA seconds. Returns the count and the ids.
local function ContestOurs(facts, towerLoc, lane, now)
	local ids, n = {}, 0
	for _, ally in ipairs(Fu.GetAlliesNearLoc(towerLoc, Rules.CONTEST_NEAR)) do
		local id = ally:GetPlayerID()
		if not ally:IsIllusion() and not ids[id] then
			ids[id], n = true, n + 1
		end
	end
	for _, id in ipairs(Fu.Utils.GetAllyIdsInTpToLocation(towerLoc, 2500)) do
		if not ids[id] then
			ids[id], n = true, n + 1
		end
	end
	for _, f in ipairs(facts) do
		local defendLane = DEFEND_MODES[f.mode]
		if
			not ids[f.id]
			and Rules.Free({
				alive = true,
				hp = f.hp,
				level = f.level,
				channeling = f.channeling,
				laning = now < LANING_END,
				busy = BUSY_MODES[f.mode] == true or (defendLane ~= nil and defendLane ~= lane),
				enemyNear = f.enemyNear,
			})
			and DefendLaneRules.DefenderEta(
					GetUnitToLocationDistance(f.member, towerLoc),
					f.speed,
					Rules.TpCounts(f.tpReady, GetUnitToLocationDistance(f.member, towerLoc)),
					0
				)
				<= Rules.CONTEST_ETA
		then
			ids[f.id], n = true, n + 1
		end
	end
	return n, ids
end

local function ContestLog(what, c, now, extra)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s %s lane=%s tier=%d hp=%.2f ours=%d theirs=%d%s",
			now,
			TeamName(),
			what,
			tostring(LANE_NAMES[c.lane]),
			c.tier or 0,
			c.hp or 0,
			c.ours or 0,
			c.theirs or 0,
			extra or ""
		)
	)
end

-- Our Glyph is ready, or was cast in the last 7s (Rules.GlyphCounts on GetGlyphCooldown()). Rules.GiveUpFloor: a hero
-- push gives a tower up only under CONTEST_MIN_HP then (maintainer, live game 137).
local function GlyphReady()
	return Rules.GlyphCounts(GetGlyphCooldown())
end

-- given-up-on / given-up-release lane= tier= hp= heroes= heroAge= glyph= floor= [why=creeps-only|glyph|hp], once per
-- change of a lane tower's given-up latch (Rules.GivenUpHeld; live game 137).
local function GivenUpLog(what, entry, hp, heroes, heroAge, glyphReady, why, now)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s %s lane=%s tier=%d hp=%.2f heroes=%d heroAge=%s glyph=%s floor=%.2f%s",
			now,
			TeamName(),
			what,
			tostring(LANE_NAMES[entry.lane]),
			entry.tier or 0,
			hp or 0,
			heroes or 0,
			heroAge ~= nil and string.format("%.0f", heroAge) or "-",
			tostring(glyphReady == true),
			Rules.GiveUpFloor(glyphReady),
			why ~= nil and (" why=" .. why) or ""
		)
	)
end

-- The contest read of a lane's low tower (Rules.Contest), before the given-up check: on a tower given up (Rules.GivenUp)
-- or one whose contest is on. Returns { on, why, ... } or nil (not read). Nothing is latched here: CommitContests keeps
-- it only for the forecast's tower.
local function ReadContest(st, entry, hp, givenUp, facts, sightings, now)
	local key = entry.lane * 10 + entry.tier
	local towerLoc = entry.tower:GetLocation()
	local samples = st.contestSamples[key] or {}
	st.contestSamples[key] = samples
	samples[#samples + 1] = { at = now, n = (CountNear(sightings, towerLoc, Rules.NEAR_RADIUS)) }
	local theirs = Rules.Peak(samples, now)
	local c = st.contests[key]
	local wasOn = c ~= nil and c.on == true
	if not givenUp and not wasOn then
		return nil
	end
	local ours, ids = ContestOurs(facts, towerLoc, entry.lane, now)
	local on, why = Rules.Contest({
		ours = ours,
		theirs = theirs,
		hp = hp,
		on = wasOn,
		onFor = wasOn and now - c.since or nil,
		offAgo = (c ~= nil and c.offAt ~= nil) and now - c.offAt or nil,
	})
	return {
		key = key,
		lane = entry.lane,
		tier = entry.tier,
		on = on,
		why = why,
		ours = ours,
		theirs = theirs,
		hp = hp,
		ids = ids,
	}
end

-- Latch the contest reads for the forecast's tower only (a lane with no forecast keeps the defend mode's cut), and log
-- each change: contest-on, contest-off why=, contest-end result=held (their heroes left with the tower standing) or
-- result=fell (the tower fell during the contest).
local function CommitContests(st, reads, forecast, now)
	for key, c in pairs(st.contests) do
		if c.on and st.alive[key] == false then
			c.hp = 0
			ContestLog("contest-end", c, now, string.format(" result=fell dur=%.0f", now - c.since))
			st.contests[key] = nil
		end
	end
	for key, c in pairs(st.contests) do
		local read = reads[key]
		local current = forecast ~= nil and forecast.lane * 10 + forecast.tier == key
		if c.on and (read == nil or not current) then
			-- Not read (an enemy hero near our Ancient: no lane is read) or no longer the forecast's tower.
			if read ~= nil then
				c.ours, c.theirs, c.hp = read.ours, read.theirs, read.hp
			end
			if read ~= nil and read.theirs == 0 then
				ContestLog("contest-end", c, now, string.format(" result=held dur=%.0f", now - c.since))
				st.contests[key] = nil
			else
				-- The read's own why when it dropped (a dropped contest also ends the forecast: given-up).
				local why = read == nil and "base-threat" or (not read.on and read.why) or "no-forecast"
				ContestLog("contest-off", c, now, string.format(" why=%s dur=%.0f", why, now - c.since))
				st.contests[key] = { on = false, offAt = now, lane = c.lane, tier = c.tier }
			end
		end
	end
	local key = forecast ~= nil and forecast.lane * 10 + forecast.tier or nil
	local read = key ~= nil and reads[key] or nil
	if read == nil then
		return
	end
	local c = st.contests[key]
	local wasOn = c ~= nil and c.on == true
	if wasOn and read.theirs == 0 then
		c.ours, c.theirs, c.hp = read.ours, read.theirs, read.hp
		ContestLog("contest-end", c, now, string.format(" result=held dur=%.0f", now - c.since))
		st.contests[key] = nil
	elseif read.on and not wasOn and read.theirs > 0 then
		c = { on = true, since = now, lane = read.lane, tier = read.tier }
		c.ours, c.theirs, c.hp, c.ids = read.ours, read.theirs, read.hp, read.ids
		st.contests[key] = c
		ContestLog("contest-on", c, now)
	elseif wasOn and not read.on then
		c.ours, c.theirs, c.hp = read.ours, read.theirs, read.hp
		ContestLog("contest-off", c, now, string.format(" why=%s dur=%.0f", read.why, now - c.since))
		st.contests[key] = { on = false, offAt = now, lane = c.lane, tier = c.tier }
	elseif wasOn then
		-- contest-read: the count read each second while it is on, printed when ours or theirs changes (game 132).
		local changed = read.ours ~= c.ours or read.theirs ~= c.theirs
		c.ours, c.theirs, c.hp, c.ids = read.ours, read.theirs, read.hp, read.ids
		if changed then
			ContestLog("contest-read", c, now, string.format(" dur=%.0f", now - c.since))
		end
	end
end

local function Tick()
	local st = TeamState()
	local now = DotaTime()
	if now - st.at < 1 then
		return st
	end
	st.at = now
	local team, enemyTeam = GetTeam(), GetOpposingTeam()
	UpdateTowers(st, team, now)
	local sightings = EnemySightings(enemyTeam)
	local ancient = GetAncient(team)
	local baseThreat = ancient ~= nil and CountNear(sightings, ancient:GetLocation(), BASE_RADIUS, 5) > 0
	local lanes, byLane = {}, {}
	if not baseThreat then
		for _, lane in ipairs(LANES) do
			local entry = ReadLane(st, team, enemyTeam, lane, sightings, now)
			if entry ~= nil then
				lanes[#lanes + 1] = entry
				byLane[lane] = entry
			end
		end
	end
	local previous = st.forecast
	-- Our bots, read once: the contest below counts them, the plan uses them.
	local members = OurBots(team)
	local facts = BotFacts(members, sightings)
	-- A given-up tower (Rules.GivenUp, live games 131 and 137): a hero push (an enemy hero at the tower) under
	-- GIVE_UP_HP, or under CONTEST_MIN_HP while our Glyph is ready; the defend mode refuses it to every bot
	-- (tower-low-or-no-tp), so it gets no forecast and its forecast ends at once. Creeps alone never give it up.
	-- Unless it is contested (Rules.Contest; maintainer after game 131: defend it when we are as many as they are): then
	-- it stays a forecast lane, and the defend mode lifts the HP cut for it (DefendForecast.Contested).
	local givenUp, contestReads = {}, {}
	local glyphReady = GlyphReady()
	for index = #lanes, 1, -1 do
		local entry = lanes[index]
		local hp = entry.tower:GetHealth() / math.max(1, entry.tower:GetMaxHealth())
		local latchKey = entry.lane * 10 + entry.tier
		local wasGivenUp = st.givenUpLatch[latchKey] == true
		local heroes, heroAge = 0, nil
		if hp < Rules.GIVE_UP_HP then
			heroes, heroAge = CountNear(sightings, entry.tower:GetLocation(), Rules.GIVE_UP_RADIUS, Rules.GIVE_UP_HOLD)
		end
		-- Latched (game 132): it stays given up while a hero was at it within GIVE_UP_HOLD seconds (in the fog, still
		-- hitting it); no hero at it for that long (creeps alone, live game 137) lets it go.
		local lowNow, releaseWhy = Rules.GivenUpHeld(hp, heroAge, wasGivenUp, glyphReady)
		st.givenUpLatch[latchKey] = lowNow or nil
		if lowNow ~= wasGivenUp then
			GivenUpLog(
				lowNow and "given-up-on" or "given-up-release",
				entry,
				hp,
				heroes,
				heroAge,
				glyphReady,
				releaseWhy,
				now
			)
		end
		local read = ReadContest(st, entry, hp, lowNow, facts, sightings, now)
		if read ~= nil then
			read.low, read.loc = lowNow, entry.tower:GetLocation()
			contestReads[read.key] = read
		end
		-- A contest counts only for the lane that has, or gets, the forecast: with no forecast now, any lane may get it.
		local mayContest = previous == nil or (previous.lane == entry.lane and previous.tier == entry.tier)
		-- Only a real contest keeps it: one with their heroes near (CommitContests turns on or keeps only those; with
		-- theirs=0 a latched tower read "even" and would have got a pre-defend with no contest-on).
		local contested = read ~= nil and read.on and read.theirs > 0 and mayContest
		if lowNow and not contested then
			givenUp[entry.lane] = { tier = entry.tier, hp = hp, loc = entry.tower:GetLocation() }
			table.remove(lanes, index)
			byLane[entry.lane] = nil
		end
	end
	st.givenUp, st.givenUpAt = givenUp, now
	local gaveUp = previous ~= nil and givenUp[previous.lane] or nil
	if gaveUp ~= nil and gaveUp.tier == previous.tier then
		EndForecast(st, previous, now, "given-up", gaveUp.hp)
		st.forecast, st.acts, st.decision, st.theirTake, st.stayer = nil, {}, nil, nil, nil
		previous = nil
	end
	local forecast, endWhy = nil, nil
	if not baseThreat then
		forecast, endWhy = Rules.PickLane(lanes, previous, now, IsHeroAlive)
	end
	local tower = nil
	if forecast ~= nil then
		local entry = byLane[forecast.lane]
		tower = entry ~= nil and entry.tower or nil
		local tier = entry ~= nil and entry.tier or nil
		if tower == nil then
			tower, tier = NextOuterTower(team, forecast.lane)
		end
		-- A held forecast ends when its tower fell (the next one is a new forecast).
		if tower == nil or tier ~= forecast.tier then
			forecast = nil
		elseif entry ~= nil and entry.why ~= nil then
			forecast.enemyDist, forecast.enemyLoc = entry.enemyDist, entry.enemyLoc
		elseif previous ~= nil then
			forecast.enemyDist, forecast.enemyLoc = previous.enemyDist, previous.enemyLoc
		end
	end
	CommitContests(st, contestReads, forecast, now)
	-- A low tower whose contest read on but that did not get the forecast stays given up (its contest is not latched).
	local contest = forecast ~= nil and st.contests[forecast.lane * 10 + forecast.tier] or nil
	contest = contest ~= nil and contest.on and contest or nil
	for key, read in pairs(contestReads) do
		if read.low and (contest == nil or forecast.lane * 10 + forecast.tier ~= key) then
			givenUp[read.lane] = { tier = read.tier, hp = read.hp, loc = read.loc }
		end
	end
	if forecast == nil then
		if previous ~= nil then
			EndForecast(st, previous, now, baseThreat and "base-threat" or endWhy or "gone")
		end
		st.forecast, st.acts, st.decision, st.theirTake, st.stayer = nil, {}, nil, nil, nil
		return st
	end
	-- A new situation reads the trade fresh (Rules.TradeHeld): the forecast lane or tier changed, our push target fell,
	-- or a hero died or respawned on either side.
	local resetWhy = nil
	if previous ~= nil and (previous.lane ~= forecast.lane or previous.tier ~= forecast.tier) then
		st.acts, st.checked, st.checkHp, st.actLog = {}, nil, nil, {}
		st.sentAt, st.changes, st.sentInfo = {}, {}, {}
		resetWhy = "lane"
	end
	local sentIds = {}
	for id, act in pairs(st.acts) do
		if Rules.IsSent(act.act) then
			sentIds[id] = true
		end
	end
	local push = ReadPush(team, enemyTeam, members, sentIds)
	local theirTake = Rules.TakeTime(tower:GetHealth(), forecast.enemies, (forecast.enemyDist or 0) - ENEMY_REACH)
	-- A kept handle: the building may be gone from the game (IsNull) by now.
	if st.pushTarget ~= nil and (st.pushTarget:IsNull() or not st.pushTarget:IsAlive()) then
		resetWhy = resetWhy or "target-fell"
		st.pushTarget = nil
	end
	if push ~= nil then
		st.pushTarget, st.pushAt = push.target, now
	end
	local oursAlive, theirsAlive = AliveCount(team), AliveCount(enemyTeam)
	if st.aliveKey ~= nil and (oursAlive < st.aliveKey.ours or theirsAlive < st.aliveKey.theirs) then
		resetWhy = resetWhy or "death"
	end
	st.aliveKey = { ours = oursAlive, theirs = theirsAlive }
	-- A push on the threatened lane meets that group (sameLane): no trade.
	local decision, keptWhy = Rules.TradeHeld({
		ourTake = push ~= nil and push.take or nil,
		theirTake = theirTake,
		sameLane = push ~= nil and push.lane == forecast.lane,
		last = st.decision,
		since = now - (st.decisionAt or -999),
		reset = resetWhy ~= nil,
		pushGap = (push == nil and st.pushAt ~= nil) and now - st.pushAt or nil,
	})
	if decision ~= st.decision and st.decision ~= nil then
		-- tradeFlips / tradeChurn: switches that were not a new situation; resetFlips: switches on a reset.
		if resetWhy == nil then
			st.tradeFlips = (st.tradeFlips or 0) + 1
			local times = st.tradeTimes or {}
			times[#times + 1] = now
			while now - times[1] > Rules.TRADE_CHURN_WINDOW do
				table.remove(times, 1)
			end
			st.tradeTimes = times
			st.tradeChurn = math.max(st.tradeChurn or 0, Rules.Churn(times, Rules.TRADE_CHURN_WINDOW))
		else
			st.resetFlips = (st.resetFlips or 0) + 1
		end
	end
	-- A new decision, or any reset, starts Rules.TRADE_MIN.
	if decision ~= st.decision or resetWhy ~= nil then
		st.decisionAt = now
	end
	-- forecast-keep (team): the trade kept against the fresh read; on a new reason, else at most every 10s.
	if
		keptWhy ~= nil
		and now - (st.keptLogAt or -999) >= 3
		and (keptWhy ~= st.keptLogWhy or now - (st.keptLogAt or -999) >= 10)
	then
		st.keptLogAt, st.keptLogWhy = now, keptWhy
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-keep why=%s trade=%s ourTake=%s theirTake=%.0f since=%.0f lane=%s tier=%d",
				now,
				TeamName(),
				keptWhy,
				decision,
				(push ~= nil and push.take ~= math.huge) and string.format("%.0f", push.take) or "-",
				theirTake ~= math.huge and theirTake or -1,
				now - (st.decisionAt or now),
				tostring(LANE_NAMES[forecast.lane]),
				forecast.tier or 0
			)
		)
	end
	st.keptWhy = keptWhy
	local towerLoc = tower:GetLocation()
	-- The defend mode refuses a given-up T1 / T2 (DefendForecast.TowerLow: a hero push under Rules.GiveUpFloor) to every
	-- bot (defend.lua, tower-low-or-no-tp): no new pick then. Not on a contested tower (the defend mode lifts that cut
	-- for it): new picks go, and Late() reads a fixed Rules.CONTEST_ETA take time instead of theirTake (2-3s in game
	-- 131), so the bots that can come are not dropped as late.
	local towerLow = contest == nil and DefendForecast.TowerLow(tower)
	-- The tower's HP for the re-send hold (Rules.ResendLeft, kept at forecast-end), and the forecast lane's own bots
	-- (Rules.LaneOwnFirst; live game on build 38657b6, 10:01-11:20).
	local towerHp = tower:GetHealth() / math.max(1, tower:GetMaxHealth())
	st.towerHp, st.towerLoc = towerHp, towerLoc
	local hit = st.checked == true
	local own, ownNames = {}, {}
	for _, f in ipairs(facts) do
		if f.member:GetAssignedLane() == forecast.lane then
			local ownDist = GetUnitToLocationDistance(f.member, towerLoc)
			own[#own + 1] = { dist = ownDist, eta = DefendLaneRules.DefenderEta(ownDist, f.speed, false, 0) }
			ownNames[#own] = ShortName(f.member)
		end
	end
	local bots, names, units, byId = {}, {}, {}, {}
	for _, f in ipairs(facts) do
		local member, id, mode, speed, tpReady, hp = f.member, f.id, f.mode, f.speed, f.tpReady, f.hp
		local defendLane = DEFEND_MODES[mode]
		local dist = GetUnitToLocationDistance(member, towerLoc)
		-- The TP counts only where the defend TP rule uses it (Rules.TpCounts, DefendForecast.SentTpSpot).
		local eta = DefendLaneRules.DefenderEta(dist, speed, Rules.TpCounts(tpReady, dist), 0)
		local refused = Refused(member, contest, now)
		-- Held back from a new send: the re-send hold after a forecast it walked to for nothing, or the lane's own bots
		-- first in the laning minutes. A bot already sent keeps its job (Rules.Plan).
		local holdWhy, holdExtra = nil, nil
		if not sentIds[id] then
			local resendLeft =
				Rules.ResendLeft(st.resendBlock[id], forecast.lane, forecast.tier, forecast.enemies, towerHp, hit, now)
			local offLane = member:GetAssignedLane() ~= forecast.lane
			local ownHeld, ownIndex = Rules.LaneOwnFirst({
				now = now,
				tier = forecast.tier,
				enemies = forecast.enemies,
				hit = hit,
				ownLane = not offLane,
				eta = eta,
				own = own,
			})
			if resendLeft ~= nil then
				local block = st.resendBlock[id]
				holdWhy = "resend-cooldown"
				holdExtra = string.format(
					"left=%.0f enemies=%d was=%d hp=%.2f wasHp=%.2f",
					resendLeft,
					forecast.enemies or 0,
					block.enemies or 0,
					towerHp,
					block.hp or -1
				)
			elseif ownHeld then
				holdWhy = "lane-own"
				holdExtra = string.format(
					"own=%s ownDist=%.0f eta=%.0f enemies=%d",
					tostring(ownNames[ownIndex]),
					own[ownIndex].dist,
					eta,
					forecast.enemies or 0
				)
			end
		end
		-- forecast-skip why=resend-cooldown|lane-own: once per reason and forecast, at most every 10s per bot.
		if
			holdWhy ~= nil
			and Rules.Free({
				alive = true,
				hp = hp,
				level = f.level,
				channeling = f.channeling,
				laning = now < LANING_END,
				busy = BUSY_MODES[mode] == true,
				enemyNear = f.enemyNear,
			})
		then
			local logKey = string.format("%s|%s|%s", holdWhy, forecast.lane, forecast.tier)
			if member._forecastHoldLogKey ~= logKey or now >= (member._forecastHoldLogAt or -999) then
				member._forecastHoldLogKey, member._forecastHoldLogAt = logKey, now + 10
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s forecast-skip why=%s lane=%s tier=%d %s",
						now,
						ShortName(member),
						holdWhy,
						tostring(LANE_NAMES[forecast.lane]),
						forecast.tier or 0,
						holdExtra
					)
				)
			end
		end
		-- releaseWhy: which term released it (forecast-act drop=release:<why>).
		local releaseWhy = (refused and "refused")
			or (RELEASE_MODES[mode] == true and tostring(BotMode[mode] or mode))
			or (FIGHT_MODES[mode] == true and dist > RELEASE_NEAR and "fight-far")
			or ((defendLane ~= nil and defendLane ~= forecast.lane) and "other-lane")
			or (hp < Rules.MIN_HP and "hp")
			or nil
		local release = releaseWhy ~= nil
		if release and sentIds[id] then
			member._forecastReleaseAt = now
		end
		local held = now - (member._forecastReleaseAt or -999) < RELEASE_HOLD
		local free = Rules.Free({
			alive = true,
			hp = hp,
			level = f.level,
			channeling = f.channeling,
			laning = now < LANING_END,
			busy = BUSY_MODES[mode] == true or (defendLane ~= nil and defendLane ~= forecast.lane),
			enemyNear = f.enemyNear,
			finishing = push ~= nil and push.finishing[id] == true,
		}) and not refused and not held and holdWhy == nil
		bots[#bots + 1] = {
			id = id,
			eta = eta,
			free = free,
			pusher = push ~= nil and push.pushers[id] == true,
			value = DefendForecast.BotValue(member),
			reach = CanReach(member, tpReady, dist, speed, contest ~= nil and Rules.CONTEST_ETA or theirTake),
			release = release,
			releaseWhy = releaseWhy,
			sentFor = st.sentAt[id] ~= nil and now - st.sentAt[id] or nil,
			-- Not read by the plan: forecast-absent and forecast-check.
			dist = dist,
			tpReady = tpReady,
			mode = mode,
			channeling = f.channeling,
		}
		names[id], units[id], byId[id] = ShortName(member), member, bots[#bots]
	end
	local previousActs = {}
	for id, act in pairs(st.acts) do
		previousActs[id] = act.act
	end
	local acts = Rules.Plan({
		enemies = forecast.enemies,
		decision = decision,
		theirTake = contest ~= nil and Rules.CONTEST_ETA or theirTake,
		towerLow = towerLow,
		contested = contest ~= nil,
		bots = bots,
		previous = previousActs,
	})
	local late = 0
	for id, act in pairs(acts) do
		act.lane = forecast.lane
		local sent = Rules.IsSent(act.act)
		if sent ~= Rules.IsSent(previousActs[id]) then
			-- churn: this bot's sent / not-sent changes within Rules.CHURN_WINDOW, its most kept for forecast-end.
			local times = st.changes[id] or {}
			times[#times + 1] = now
			while now - times[1] > Rules.CHURN_WINDOW do
				table.remove(times, 1)
			end
			st.changes[id] = times
			st.churn = math.max(st.churn or 0, Rules.Churn(times))
		end
		if act.late then
			late = late + 1
		end
	end
	-- When each bot was sent (rebuilt, so a bot that died while sent starts a new Rules.SENT_MIN on its next send).
	-- sentNear / nearestSent: the sent bots within Rules.ABSENT_DIST of the tower now, and the nearest one's distance
	-- (forecast-check; game 132 t=2343 read ours=0 while Bex's own lines put it ~500 from the tower).
	local sentAt, sentInfo = {}, {}
	local sentNear, nearestSent = 0, math.huge
	for id, act in pairs(acts) do
		local b = byId[id]
		if Rules.IsSent(act.act) and b ~= nil then
			sentAt[id] = st.sentAt[id] or now
			-- offLane: sent from another lane (Rules.BlocksResend at forecast-end).
			local info = st.sentInfo[id]
				or {
					at = now,
					dist = b.dist,
					tp = b.tpReady,
					eta = act.eta,
					offLane = units[id] ~= nil and units[id]:GetAssignedLane() ~= forecast.lane,
				}
			sentInfo[id] = info
			nearestSent = math.min(nearestSent, b.dist)
			if b.dist <= Rules.ABSENT_DIST then
				sentNear = sentNear + 1
			elseif not info.logged and now - info.at >= Rules.ABSENT_AFTER then
				-- forecast-absent: once per send, a sent bot still far from its tower after ABSENT_AFTER seconds.
				info.logged = true
				local unit = units[id]
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s forecast-absent why=%s lane=%s tier=%d sentFor=%.0f dist=%.0f sentDist=%.0f sentEta=%.0f mode=%s tp=%s/%s skip=%s",
						now,
						names[id] or tostring(id),
						Rules.AbsentWhy({
							channeling = b.channeling,
							defending = DEFEND_MODES[b.mode] == forecast.lane,
							tpAtSend = info.tp,
							tpNow = b.tpReady,
						}),
						tostring(LANE_NAMES[forecast.lane]),
						forecast.tier or 0,
						now - info.at,
						b.dist,
						info.dist or -1,
						info.eta or -1,
						tostring(BotMode[b.mode] or b.mode),
						tostring(info.tp == true),
						tostring(b.tpReady == true),
						-- skip=: the refusal that holds now (Refused, SKIP_HOLD), else "-". Game 212: the field was
						-- never cleared and showed a refusal from minutes before (t=2162 read t=1895's).
						tostring((unit ~= nil and Refused(unit, contest, now)) and unit._forecastSkipWhy or "-")
					)
				)
			end
		end
	end
	st.forecast, st.acts, st.decision, st.sentAt, st.sentInfo = forecast, acts, decision, sentAt, sentInfo
	-- The camp farm during the hold: theirTake (the recall), the stayer (3+ sent: one stays at the hold spot).
	local sentList = {}
	for id, act in pairs(acts) do
		if Rules.IsSent(act.act) and units[id] ~= nil then
			local okPosition, position = pcall(Fu.GetPosition, units[id])
			sentList[#sentList + 1] = {
				id = id,
				position = okPosition and position or 0,
				towerDist = GetUnitToLocationDistance(units[id], towerLoc),
			}
		end
	end
	table.sort(sentList, function(a, b)
		return a.id < b.id
	end)
	st.theirTake, st.stayer = theirTake, Rules.FarmStayer(sentList, st.stayer)
	local key = string.format("%s|%s|%s|%s", forecast.lane, forecast.tier, forecast.why, decision)
	if key ~= st.logKey or now >= (st.logAt or -999) then
		st.logKey, st.logAt = key, now + 10
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-lane lane=%s tier=%d enemies=%d seenAge=%.0f why=%s held=%s trade=%s ourTake=%s theirTake=%.0f push=%s pushers=%d sent=%s stay=%s kept=%s reset=%s late=%d low=%s",
				now,
				TeamName(),
				tostring(LANE_NAMES[forecast.lane]),
				forecast.tier or 0,
				forecast.enemies or 0,
				forecast.seenAge or -1,
				tostring(forecast.why),
				tostring(forecast.held == true),
				decision,
				(push ~= nil and push.take ~= math.huge) and string.format("%.0f", push.take) or "-",
				theirTake ~= math.huge and theirTake or -1,
				push ~= nil and tostring(LANE_NAMES[push.lane]) or "-",
				push ~= nil and push.n or 0,
				SentNames(acts, names),
				st.stayer ~= nil and tostring(names[st.stayer] or st.stayer) or "-",
				tostring(keptWhy or "-"),
				tostring(resetWhy or "-"),
				late,
				tostring(towerLow)
			)
		)
	end
	-- forecast-act on a change of job: sent (pre-defend / split), the lane, hold-only. keep-push and keep-farm are not
	-- a forecast decision (the bot's own mode), so a change between them is not printed.
	for id, act in pairs(acts) do
		local sent = Rules.IsSent(act.act)
		local actKey = string.format("%s|%s|%s", sent and act.act or "stay", forecast.lane, tostring(act.holdOnly))
		local last = st.actLog[id]
		if last == nil or last.key ~= actKey then
			local unit = units[id]
			local value = unit ~= nil and unit._defendValue or nil
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s forecast-act act=%s lane=%s tier=%d eta=%.0f pick=%s hold=%s value=%s trade=%s late=%s drop=%s",
					now,
					names[id] or tostring(id),
					act.act,
					tostring(LANE_NAMES[forecast.lane]),
					forecast.tier or 0,
					act.eta or -1,
					tostring(act.pick or "-"),
					act.holdOnly and "only" or "-",
					value ~= nil and tostring(value.disableSpell or value.clearSpell or "-") or "-",
					decision,
					tostring(act.late == true),
					act.drop == "release" and ("release:" .. tostring(byId[id] ~= nil and byId[id].releaseWhy or "?"))
						or tostring(act.drop or "-")
				)
			)
		end
		-- forecast-keep (bot): kept sent for Rules.SENT_MIN although the plan would have dropped it; once per keep.
		local minTime = act.pick == "min-time"
		if minTime and (last == nil or not last.minTime) then
			local b = byId[id] or {}
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s forecast-keep why=min-time act=%s lane=%s sentFor=%.0f free=%s pusher=%s channel=%s trade=%s",
					now,
					names[id] or tostring(id),
					act.act,
					tostring(LANE_NAMES[forecast.lane]),
					b.sentFor or 0,
					tostring(b.free == true),
					tostring(b.pusher == true),
					tostring(units[id] ~= nil and units[id]:IsChanneling()),
					decision
				)
			)
		end
		st.actLog[id] = { key = actKey, minTime = minTime }
	end
	CheckFirstHit(st, forecast, tower, now, late, sentNear, nearestSent)
	return st
end

local function SafeTick()
	local ok, result = pcall(Tick)
	if ok then
		return result
	end
	if not DefendForecast._errorLogged then
		DefendForecast._errorLogged = true
		print(string.format("[SHy-ERROR] t=%.0f defend-forecast tick: %s", DotaTime(), tostring(result)))
	end
	local st = TeamState()
	st.at, st.forecast, st.acts, st.theirTake, st.stayer = DotaTime(), nil, {}, nil, nil
	return st
end

-- The bot's act when the plan is current (read within 2s), else nil.
local function CurrentAct(bot)
	local st = teams[GetTeam()]
	if st == nil or st.forecast == nil or DotaTime() - st.at > 2 then
		return nil
	end
	return st.acts[bot:GetPlayerID()]
end

-- The defend TP rule's target (ability_item_usage_generic.lua) for a bot the forecast sent on this lane: the forecast
-- tower when the bot is more than Rules.TP_SENT_DIST from it (Rules.TpCounts counts the TP only past the farther
-- Rules.TP_COUNT_DIST, so a counted TP is always cast), else nil. That rule
-- TPs on its own only a bot far off the lane's path. Live game on build 38657b6: Bex, sent from mid at eta=3, walked
-- 7189, 5152 and ~6000 to Dire's bottom T1 (forecast-absent why=tp-unused tp=true/true; game 132 t=773 the same for
-- Bex, Keeper and Huskar). A read only, no tick.
function DefendForecast.SentTpSpot(bot, lane)
	local act = CurrentAct(bot)
	if act == nil or act.lane ~= lane or not Rules.IsSent(act.act) then
		return nil
	end
	local loc = teams[GetTeam()].towerLoc
	if loc == nil or GetUnitToLocationDistance(bot, loc) <= Rules.TP_SENT_DIST then
		return nil
	end
	return loc
end

-- The defend TP rule's target for the lone pick (game 212): the TP spot its arrival time counted (LonePick, read
-- within 2s), while the bot is more than Rules.TP_SENT_DIST from it, else nil. Not for a bot the forecast sent to a
-- T1 / T2 (its TP is SentTpSpot's, or it walks there). A read only.
function DefendForecast.LoneTpSpot(bot)
	local tp = bot._loneTp
	if tp == nil or DotaTime() - tp.at > 2 or GetUnitToLocationDistance(bot, tp.loc) <= Rules.TP_SENT_DIST then
		return nil
	end
	if DefendForecast.SentLane(bot) ~= nil then
		return nil
	end
	return tp.loc
end

-- defend.lua's commit gate (game 212, Rules.SentGatePass): true when Valve's lane pick would zero the forecast lane of
-- a bot sent there; the gate then lets it through, and the forecast lifts the lane's desire. Logs [SHy-DEFEND]
-- forecast-gate-pass once per reason, at most every 10s per bot. A read only.
function DefendForecast.SentGatePass(bot, lane, reason, assigned)
	local act = CurrentAct(bot)
	local sentLane = (act ~= nil and Rules.IsSent(act.act)) and act.lane or nil
	if not Rules.SentGatePass(sentLane, lane, reason, assigned) then
		return false
	end
	local now = DotaTime()
	if (bot._gatePassWhy ~= reason or now >= (bot._gatePassLogAt or -999)) and not Fu.IsMeepoClone(bot) then
		bot._gatePassWhy, bot._gatePassLogAt = reason, now + 10
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-gate-pass lane=%s why=%s act=%s mode=%s",
				now,
				ShortName(bot),
				tostring(LANE_NAMES[lane]),
				tostring(reason),
				act.act,
				tostring(BotMode[bot:GetActiveMode()] or bot:GetActiveMode())
			)
		)
	end
	return true
end

-- The forecast lane of a bot the current plan sends (pre-defend or split), else nil. A read only, no tick: the fountain
-- TP out (ability_item_usage_generic.lua, Rules.FountainTpLane) and the farm wave-claim TP read it.
function DefendForecast.SentLane(bot)
	local act = CurrentAct(bot)
	if act == nil or not Rules.IsSent(act.act) then
		return nil
	end
	return act.lane
end

-- defend.lua's T1 / T2 reach cut for a sent bot without a TP (live game 188): the walk counts when it is within the
-- enemy's take time (Rules.WalkReach), not only within Rules.REACH_WALK, so the forecast's pick is not refused by the
-- defend mode it was picked for (forecast-skip why=tower-low-or-no-tp). A read only.
function DefendForecast.SentWalkReach(bot, lane, walkSecs)
	local act = CurrentAct(bot)
	if act == nil or act.lane ~= lane or not Rules.IsSent(act.act) then
		return false
	end
	local st = teams[GetTeam()]
	return Rules.WalkReach(walkSecs, st ~= nil and st.theirTake or nil)
end

-- mode_roshan_generic.lua GetDesire hook (live game 188, t=2317): a sent bot's Roshan desire stays under the defend
-- lift (Rules.SentRoshDesire) unless it is committed to a take. Logs [SHy-DEFEND] forecast-rosh-hold (every 10s).
function DefendForecast.RoshanDesire(bot, desire)
	local act = CurrentAct(bot)
	local sent = act ~= nil and Rules.IsSent(act.act)
	if not sent then
		return desire
	end
	local now = DotaTime()
	local committed = bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil
	local result, capped = Rules.SentRoshDesire(sent, committed, desire)
	if capped and now >= (bot._forecastRoshLogAt or -999) and not Fu.IsMeepoClone(bot) then
		bot._forecastRoshLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-rosh-hold lane=%s was=%.2f desire=%.2f",
				now,
				ShortName(bot),
				tostring(LANE_NAMES[act.lane]),
				desire,
				result
			)
		)
	end
	return result
end

-- Defend.GetDefendDesire hook: a bot the forecast sends reads Rules.SENT_DESIRE on the forecast lane, over the cuts
-- in Rules.LIFT only. Sets bot._defendWhy = "pre-defend" when it lifts.
function DefendForecast.DefendDesire(bot, lane, desire, why)
	SafeTick()
	-- A camp farm whose Think stopped running (the bot left the defend mode, or the hold ended): log its end.
	local farm = bot._forecastFarm
	if farm ~= nil and DotaTime() - (farm.thinkAt or -999) > 1 then
		DefendForecast.FarmEnd(bot, "ended")
	end
	local act = CurrentAct(bot)
	if act == nil or act.lane ~= lane then
		return desire
	end
	local sent = act.act == "pre-defend" or act.act == "split"
	-- During its own TP channel the defend mode reads no TP ready and refuses the tower (tower-low-or-no-tp): a sent
	-- bot keeps the pre-defend desire for the channel, so its mode does not switch away mid-TP.
	local liftWhy = why
	if sent and (why == "tower-low-or-no-tp" or why == "contest-no-reach") and bot:IsChanneling() then
		liftWhy = "pre-defend"
	end
	local result, lifted = Rules.SentDesire(act, desire, liftWhy)
	if lifted then
		bot._defendWhy = "pre-defend"
	end
	-- A sent bot that holds its lift (or defends this lane anyway): the team pre-defends (TeamPreDefend).
	if sent and (lifted or (desire or 0) >= Rules.SENT_DESIRE) then
		local st = TeamState()
		st.liftAt, st.liftLane = DotaTime(), lane
	end
	-- A refused lift (forecast-skip) frees the slot for SKIP_HOLD seconds and keeps the bot's push; not during its own
	-- channel (a TP to the tower: defend.lua's canReach reads no TP ready then).
	if
		sent
		and not lifted
		and (desire or 0) < Rules.SENT_DESIRE
		and not Rules.LIFT[why or ""]
		and not bot:IsChanneling()
	then
		bot._forecastSkipAt, bot._forecastSkipWhy = DotaTime(), why
	end
	if
		sent
		and not lifted
		and not Rules.LIFT[why or ""]
		and (desire or 0) < Rules.SENT_DESIRE
		and DotaTime() >= (bot._forecastSkipLogAt or -999)
		and not Fu.IsMeepoClone(bot)
	then
		bot._forecastSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-skip lane=%s act=%s desire=%.2f why=%s",
				DotaTime(),
				ShortName(bot),
				tostring(LANE_NAMES[lane]),
				act.act,
				desire or 0,
				tostring(why)
			)
		)
	end
	return result
end

-- StrengthPush.LaneDesire hook: a sent bot's push desire is capped (Rules.PushCap) from the second it is sent; a sent
-- bot whose lift was refused (forecast-skip, SKIP_HOLD) keeps its push. Others unchanged. Returns the desire and
-- whether the bot is held off the push: the caller then does not raise it (the strength floor). Game 130: the cap
-- waited for the defend lift and returned a 0 base unchanged, so shadow_demon (t=3206) got pre-defend and a
-- strength-join at 0.78 in the same second.
function DefendForecast.PushDesire(bot, desire)
	if Refused(bot, OnContest(teams[GetTeam()]), DotaTime()) then
		return desire, false
	end
	return Rules.PushCap(CurrentAct(bot), desire)
end

-- The head counts of a running strength push (strength_push.lua TickTeam, #405): our alive bots that are held off the
-- push right now, by PushDesire's own read (a sent act, pre-defend or split, that is not refused). So the push counts
-- out exactly the bots its floor skips, and they are back in its counts the moment they are no longer sent. A read
-- only, no tick.
function DefendForecast.SentOff()
	local list = {}
	for _, member in ipairs(OurBots(GetTeam())) do
		local _, heldOff = DefendForecast.PushDesire(member, 0)
		if heldOff then
			list[#list + 1] = member
		end
	end
	return list
end

-- The team's forecast tower's contest (Rules.Contest) when it is on and read within 2s, and that tower is this lane's
-- (and this tier's, when given). tick: tick the forecast first (defend.lua's desire reads it before the forecast's own
-- desire hook ticks it).
local function FreshContest(lane, tier, tick)
	if tick then
		SafeTick()
	end
	local st = teams[GetTeam()]
	if st == nil or st.forecast == nil or DotaTime() - st.at > 2 or st.forecast.lane ~= lane then
		return nil
	end
	if tier ~= nil and st.forecast.tier ~= tier then
		return nil
	end
	return OnContest(st)
end
-- defend.lua's T1 / T2 cut (tower-low-or-no-tp): a contested tower lifts its HP half (the reach half stays per bot).
function DefendForecast.Contested(lane, tier)
	return FreshContest(lane, tier, true) ~= nil
end
-- defend.lua's lone-TP hold (DefendTpHold): a bot counted for the contest (ours) does not wait for two allies, so the
-- counted bots TP in together. A read only (the mode's desire ticked it this frame).
function DefendForecast.ContestCounted(bot, lane)
	local contest = FreshContest(lane, nil, false)
	return contest ~= nil and contest.ids ~= nil and contest.ids[bot:GetPlayerID()] == true
end
-- The Glyph's save (ability_item_usage_generic.lua, GlyphRules.ShouldSpendSave givenUp): our T1 / T2 at this spot is
-- given up now (Rules.GivenUp and not contested), read within 2s. A read only, no tick.
function DefendForecast.GivenUpTower(tower)
	local st = teams[GetTeam()]
	if st == nil or tower == nil or DotaTime() - (st.givenUpAt or -999) > 2 then
		return false
	end
	local loc = tower:GetLocation()
	for _, entry in pairs(st.givenUp or {}) do
		if entry.loc ~= nil and Dist(entry.loc, loc) < 100 then
			return true
		end
	end
	return false
end
-- defend.lua's T1 / T2 give-up (tower-low-or-no-tp), and the forecast's new-pick cut: a hero push (an enemy hero last
-- seen within Rules.GIVE_UP_RADIUS of the tower within Rules.GIVE_UP_SEEN seconds) under Rules.GiveUpFloor (25%, or
-- 10% while our Glyph is ready), or a tower the forecast's latch still holds given up (GivenUpTower: their heroes in
-- the fog within Rules.GIVE_UP_HOLD). Creeps alone never (maintainer, live game 137: "if only creep, defend it").
function DefendForecast.TowerLow(tower)
	if tower == nil or not tower:IsAlive() then
		return false
	end
	local hp = tower:GetHealth() / math.max(1, tower:GetMaxHealth())
	if hp >= Rules.GIVE_UP_HP then
		return false
	end
	local _, heroAge = CountNear(EnemySightings(GetOpposingTeam()), tower:GetLocation(), Rules.GIVE_UP_RADIUS)
	return Rules.GivenUp(hp, heroAge, GlyphReady()) or DefendForecast.GivenUpTower(tower)
end

-- The team's forecast of a hero group on one of our outer towers (Rules.LaneWhy with Rules.MIN_GROUP heroes:
-- tower-fell / group-near, not a "wave"), read within 2 s: { lane = "top" / "mid" / "bot", tier =, enemies = }, else
-- nil. A read of the team's last forecast, no tick (every bot's defend desire ticks it). human_orders.lua reads it: a
-- Roshan or Tormentor order is refused while it holds ("Defend mid first", #222; maintainer, 2026-12-30: "yes bot may
-- refuse to prioritize defending lane over roshan/tormentor").
function DefendForecast.HeroPush()
	local st = teams[GetTeam()]
	local forecast = st ~= nil and st.forecast or nil
	if forecast == nil or DotaTime() - (st.at or -999) > 2 or (forecast.enemies or 0) < Rules.MIN_GROUP then
		return nil
	end
	return { lane = LANE_NAMES[forecast.lane], tier = forecast.tier, enemies = forecast.enemies }
end

-- The team is pre-defending (Rules.TeamPreDefend, live game 131): a pre-defend trade and a sent bot whose defend lift
-- holds on the forecast lane (DefendDesire stamps it), both read within Rules.LIFT_FRESH seconds. A read of the team's
-- last forecast, no tick (every bot's defend desire ticks it). Returns on, the forecast lane, and the lift's age.
-- strength_push.lua reads it: no new window starts (StrengthRules.Decide why=pre-defend). A running window goes on
-- without the sent bots (#405, decision of 2026-12-25: SentOff above; [SHy-PUSH] strength-goes-on).
function DefendForecast.TeamPreDefend(team)
	local st = teams[team or GetTeam()]
	local forecast = st ~= nil and st.forecast or nil
	if forecast == nil then
		return false
	end
	local now = DotaTime()
	local liftAge = st.liftAt ~= nil and now - st.liftAt or nil
	local on = Rules.TeamPreDefend({
		lane = forecast.lane,
		decision = st.decision,
		age = now - (st.at or -999),
		liftLane = st.liftLane,
		liftAge = liftAge,
	})
	return on, forecast.lane, liftAge
end

-- Enemy creeps within DefendLaneRules.TOWER_RADIUS of a tower, counted twice a second per spot.
local function CreepsAt(st, loc)
	local key = math.floor(loc.x) .. ":" .. math.floor(loc.y)
	local now = DotaTime()
	local cached = st.creeps[key]
	if cached ~= nil and now - cached.at < 0.5 then
		return cached.n
	end
	local n = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if Fu.IsValid(unit) and GetUnitToLocationDistance(unit, loc) <= DefendLaneRules.TOWER_RADIUS then
			n = n + 1
		end
	end
	st.creeps[key] = { at = now, n = n }
	return n
end

-- The hold-only spots behind a tower (Rules.HoldOnlyWalk): along the lane path toward our base, one per
-- Rules.HOLD_ONLY_BEHIND distance, kept per tower for the game (towers do not move); the toward-fountain offset where
-- the lane gives none.
local holdOnlySpots = {}
local function HoldOnlySpots(lane, towerLoc)
	local key = lane .. ":" .. math.floor(towerLoc.x) .. ":" .. math.floor(towerLoc.y)
	local spots = holdOnlySpots[key]
	if spots ~= nil then
		return spots
	end
	spots = {}
	local along = GetAmountAlongLane(lane, towerLoc)
	local amount = along ~= nil and along.amount or nil
	if amount ~= nil then
		local fountain = Fu.GetTeamFountain()
		local back = GetLocationAlongLane(lane, math.max(0, amount - 0.05))
		local ahead = GetLocationAlongLane(lane, math.min(1, amount + 0.05))
		local towardBase = Dist(back, fountain) < Dist(ahead, fountain) and -1 or 1
		spots = Rules.HoldOnlyWalk(amount, towardBase, function(a)
			return GetLocationAlongLane(lane, a)
		end, function(p)
			return Dist(p, towerLoc)
		end, IsLocationPassable)
	end
	for i = #spots + 1, #Rules.HOLD_ONLY_BEHIND do
		spots[i] = Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, Rules.HOLD_ONLY_BEHIND[i])
	end
	holdOnlySpots[key] = spots
	return spots
end

-- Defend.DefendThink hook for a T1 / T2: where a sent bot waits, or nil (the lane-defence rules play it). Before the
-- hits (no enemy hero or creep at the tower) it waits Rules.HOLD_BEHIND behind the tower. A hold-only bot (1-2 of ours
-- against 3+) waits out of the group's reach (Rules.HoldKind, Rules.HoldOnlyPick: 1200+ back on the lane, 1400+ from
-- the group), from the send on, and does not walk to the tower for creeps once the group is within
-- Rules.HOLD_LEAVE_ETA seconds (game 212). Returns the spot and why ("wait" | "hold-only").
function DefendForecast.HoldSpot(bot, lane, building)
	local act = CurrentAct(bot)
	if act == nil or act.lane ~= lane or (act.act ~= "pre-defend" and act.act ~= "split") or building == nil then
		return nil
	end
	local st = teams[GetTeam()]
	local towerLoc = building:GetLocation()
	local heroes = #Fu.GetLastSeenEnemiesNearLoc(towerLoc, 1600)
	if heroes > 0 and not act.holdOnly then
		return nil
	end
	local forecast = st.forecast
	local why, far = Rules.HoldKind({
		holdOnly = act.holdOnly == true,
		heroes = heroes,
		creeps = (heroes == 0) and CreepsAt(st, towerLoc) or 0,
		groupDist = forecast ~= nil and forecast.enemyDist ~= math.huge and forecast.enemyDist or nil,
	})
	if why == nil then
		return nil
	end
	if far then
		local spot = Rules.HoldOnlyPick(HoldOnlySpots(lane, towerLoc), forecast ~= nil and forecast.enemyLoc or nil)
		-- hold-spot: once per change of spot / why, at most every 5s per bot.
		local logKey = string.format("%s|%.0f|%.0f", why, spot.x, spot.y)
		local now = DotaTime()
		if bot._holdSpotLogKey ~= logKey and now >= (bot._holdSpotLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._holdSpotLogKey, bot._holdSpotLogAt = logKey, now + 5
			local eta =
				Rules.GroupEta(forecast ~= nil and forecast.enemyDist ~= math.huge and forecast.enemyDist or nil)
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s forecast-hold-spot why=%s lane=%s back=%.0f groupEta=%s fromGroup=%s heroes=%d",
					now,
					ShortName(bot),
					why,
					tostring(LANE_NAMES[lane]),
					Dist(spot, towerLoc),
					eta ~= nil and string.format("%.0f", eta) or "-",
					(forecast ~= nil and forecast.enemyLoc ~= nil)
							and string.format("%.0f", Dist(spot, forecast.enemyLoc))
						or "-",
					heroes
				)
			)
		end
		return spot, why
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, Rules.HOLD_BEHIND), why
end

-- The end of a camp farm during a hold: forecast-farm-end (once per farm), and the time it ended for Rules.FARM_RETRY.
function DefendForecast.FarmEnd(bot, why, back)
	local farm = bot._forecastFarm
	if farm == nil then
		return
	end
	local now = DotaTime()
	bot._forecastFarm, bot._forecastFarmEnd = nil, { at = now, why = why }
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s forecast-farm-end why=%s secs=%.0f back=%s camp=%.0f,%.0f lane=%s",
			now,
			ShortName(bot),
			why,
			now - (farm.since or now),
			back ~= nil and string.format("%.1f", back) or "-",
			farm.camp.location.x,
			farm.camp.location.y,
			tostring(LANE_NAMES[farm.lane])
		)
	)
end

-- Defend.DefendThink hook for a T1 / T2, before the hold: a sent bot farms a camp near the hold spot during the
-- pre-defend wait instead of standing (Rules.Farm; the camp is GatherCamp.Pick's nearest safe one, kept only when it is
-- within Rules.FARM_RADIUS, on our side and not toward the enemy group). Returns true when it farmed this think (the
-- order is given). A farming bot is recalled (forecast-farm-end) when the rules say so.
local FarmRead
function DefendForecast.FarmThink(bot, lane, building, holdSpot, holdWhy)
	if bot._forecastFarm == nil and holdWhy ~= "wait" then
		return false
	end
	local ok, farmed = pcall(FarmRead, bot, lane, building, holdSpot, holdWhy)
	if ok then
		return farmed
	end
	if not DefendForecast._farmErrorLogged then
		DefendForecast._farmErrorLogged = true
		print(string.format("[SHy-ERROR] t=%.0f defend-forecast farm: %s", DotaTime(), tostring(farmed)))
	end
	bot._forecastFarm = nil
	return false
end
function FarmRead(bot, lane, building, holdSpot, holdWhy)
	local st = teams[GetTeam()] or TeamState()
	local now = DotaTime()
	local farm = bot._forecastFarm
	local spot = holdSpot or (farm ~= nil and farm.spot or nil)
	local speed = math.max(100, bot:GetCurrentMovementSpeed())
	local enemyNear = #Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), Rules.FARM_ENEMY_RADIUS)
	if building ~= nil then
		enemyNear = enemyNear + #Fu.GetLastSeenEnemiesNearLoc(building:GetLocation(), Rules.FARM_ENEMY_RADIUS)
	end
	local camp, campInfo = farm ~= nil and farm.camp or nil, nil
	if farm == nil and holdSpot ~= nil then
		camp = GatherCamp.Pick(bot, holdSpot)
		if camp ~= nil then
			local enemyLoc = st.forecast ~= nil and st.forecast.enemyLoc or nil
			campInfo = {
				dist = Dist(camp.location, holdSpot),
				ours = not Fu.Site.IsEnemyCamp(camp),
				towardEnemy = enemyLoc ~= nil
					and Rules.CampTowardEnemy(Dist(camp.location, enemyLoc), Dist(holdSpot, enemyLoc)),
			}
		end
	end
	local back = spot ~= nil and GetUnitToLocationDistance(bot, spot) / speed or 0
	local lastEnd = bot._forecastFarmEnd
	local farmOk, why = Rules.Farm({
		farming = farm ~= nil,
		wait = holdWhy == "wait" and (farm == nil or farm.lane == lane),
		enemyNear = enemyNear,
		stayer = st.stayer ~= nil and st.stayer == bot:GetPlayerID(),
		hp = Fu.GetHP(bot),
		theirTake = st.theirTake,
		back = back,
		campBack = campInfo ~= nil and campInfo.dist / speed or nil,
		camp = campInfo,
		atHold = spot ~= nil and GetUnitToLocationDistance(bot, spot) <= Rules.FARM_AT_HOLD,
		sinceEnd = (lastEnd ~= nil and lastEnd.why ~= "cleared") and now - lastEnd.at or nil,
	})
	if not farmOk then
		if farm ~= nil then
			DefendForecast.FarmEnd(bot, why, back)
		elseif holdWhy == "wait" and why ~= "walking" and why ~= "retry" then
			-- Why a waiting bot at the hold spot does not farm: on change, at most every 10s per bot (a game with no
			-- forecast-farm line tells no camp near / their camp / too little time apart).
			local skip = bot._forecastFarmSkip
			if (skip == nil or skip.why ~= why) and now >= (skip ~= nil and skip.at + 10 or -999) then
				bot._forecastFarmSkip = { why = why, at = now }
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s forecast-farm-skip why=%s camp=%s dist=%s theirTake=%s back=%s stayer=%s lane=%s",
						now,
						ShortName(bot),
						why,
						camp ~= nil and string.format("%.0f,%.0f", camp.location.x, camp.location.y) or "-",
						campInfo ~= nil and string.format("%.0f", campInfo.dist) or "-",
						(st.theirTake ~= nil and st.theirTake ~= math.huge) and string.format("%.0f", st.theirTake)
							or "-",
						campInfo ~= nil and string.format("%.1f", campInfo.dist / speed) or "-",
						tostring(st.stayer ~= nil and st.stayer == bot:GetPlayerID()),
						tostring(LANE_NAMES[lane])
					)
				)
			end
		end
		return false
	end
	if farm == nil then
		farm = { since = now, camp = camp, spot = holdSpot, lane = lane }
		bot._forecastFarm = farm
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s forecast-farm camp=%.0f,%.0f dist=%.0f theirTake=%.0f back=%.1f hp=%.2f lane=%s",
				now,
				ShortName(bot),
				camp.location.x,
				camp.location.y,
				campInfo.dist,
				st.theirTake ~= math.huge and st.theirTake or -1,
				campInfo.dist / speed,
				Fu.GetHP(bot),
				tostring(LANE_NAMES[lane])
			)
		)
	end
	farm.thinkAt = now
	if not GatherCamp.Think(bot, farm.camp) then
		DefendForecast.FarmEnd(bot, "cleared", back)
		return false
	end
	return true
end

-- Who answers creeps alone at our high ground or Ancient (bots/lib/systems/defend.lua hg-creeps / ancient creeps): the
-- nearest bot of the given positions by arrival time (walk, or TP when ready and faster), or a bot with wave clear that
-- arrives within Rules.VALUE_ETA_WINDOW seconds of it (Rules.ValuePick). Computed once a second per spot for the team.
-- Game 130 (radiant t=2377-2404): the pick changed eight times in 30s between bots 20-65s away that were fighting
-- (attack mode) on the far side, and none came. Now a bot in retreat, Roshan or a fight is picked only when every bot
-- is, and the last pick stays while it arrives within Rules.LONE_KEEP seconds of the new best (pick=kept).
-- Game 132 (radiant t=2832-2838, muerta > lina > muerta > lina in 6s): the last pick stays Rules.LONE_MIN seconds unless
-- it died or is in retreat / Roshan, also through a fight (pick=min-time); a pick read over Rules.LONE_STALE seconds ago
-- is no previous pick (Rules.LoneHold). Game 212: Roshan drops the pick only for a free bot (the new best not busy),
-- and the arrival time counts a TP only where it is cast (Rules.LoneTpCounts, LoneTpSpot, lone-tp-unused).
-- Game 242: the base assignment zeroed the pick's read whenever it held the bot on another rim or on none
-- (base-assigned-other / base-not-needed), and the pick also named bots the forecast had sent to a T1 / T2. assignment
-- (defend.lua BaseAssignment, optional) and rimKey (the spot's rim: its lane, or "base") limit it (Rules.LonePool): the
-- spot rim's own bots when it has any (pick=rim), else only bots with no rim, no forecast send elsewhere and no other
-- ally at the spot; a free pick keeps its desire through the assignment's cut (defend.lua why=hg-lone, LoneKeep).
-- Game 276: a bot in a live Roshan call is never named, one at Roshan / the Tormentor only when nobody else arrives
-- within 20 s (Rules.LoneObjectivePool, objective=), and a pick whose TP went unused is read again at once
-- (Rules.LoneRepick, repick=tp-unused); the lanes that share a spot print its line once (LoneLine).
-- 2026-12-28 (Q18): one at Roshan / the Tormentor is never named while the objective hold keeps it there (the objective
-- dies before the spot's wave takes a building: bots/lib/systems/objective_hold.lua, held=<objective> on the line).
-- Returns true when that is this bot, and the pool kind ("rim" | "free" | "all"). Log: [SHy-DEFEND] lone-pick on change
-- (pick=none when nobody may be named), with pool= assigned= sent= hurt= there= (the bots left out).
local LonePickRead
function DefendForecast.LonePick(bot, loc, positions, tag, assignment, rimKey)
	local ok, picked, pool = pcall(LonePickRead, bot, loc, positions, tag, assignment, rimKey)
	if ok then
		return picked, pool
	end
	if not DefendForecast._loneErrorLogged then
		DefendForecast._loneErrorLogged = true
		print(string.format("[SHy-ERROR] t=%.0f defend-forecast lone-pick: %s", DotaTime(), tostring(picked)))
	end
	return false, nil
end
-- defend.lua's hg-creeps read for a bot the lone pick named from the free bots (pool=free): the reason that keeps its
-- desire through the base assignment's cut (hg-lone, defend.lua BASE_ASSIGN_KEEP). Logs [SHy-DEFEND] lone-keep lane=
-- desire= mode= dist= at most every 5s per bot and lane (a bot can be the free pick of two lanes).
-- While the bot yields to its retreat (bot._loneYield, an outnumbered end) it is not picked again: returns nil and
-- defend.lua keeps the plain hg-creeps why (the yield zeroes the desire), so the pick does not churn each frame.
function DefendForecast.LoneKeep(bot, lane, desire, dist)
	local now = DotaTime()
	local yield = bot._loneYield
	if yield ~= nil and now < yield.untilAt then
		return nil
	end
	-- Game 257: the pick is remembered, so it still holds when enemy heroes come near its wave (LoneHeroesKeep).
	local held = bot._loneFree
	-- Game 276 t=2920: the three lanes down to one T4 each keep the same pick in one frame, so a lane read within the
	-- second of another's keeps its start (lone-heroes for= counted 0 each time).
	local keepStart = held ~= nil and (held.lane == lane or now - (held.at or -999) < 1)
	bot._loneFree = { lane = lane, at = now, pickedAt = keepStart and held.pickedAt or now }
	bot._loneKeepLogAt = bot._loneKeepLogAt or {}
	local laneKey = tostring(lane)
	-- One line per spot: another lane's line this second with the same desire and distance (the same spot) is enough.
	local lineKey = string.format("%.0f|%.2f|%.0f", now, desire or 0, dist or -1)
	if bot._loneKeepLine == lineKey then
		bot._loneKeepLogAt[laneKey] = now + 5
	end
	if now >= (bot._loneKeepLogAt[laneKey] or -999) and not Fu.IsMeepoClone(bot) then
		bot._loneKeepLogAt[laneKey] = now + 5
		bot._loneKeepLine = lineKey
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s lone-keep lane=%s desire=%.2f mode=%s dist=%.0f",
				now,
				ShortName(bot),
				tostring(LANE_NAMES[lane]),
				desire or 0,
				tostring(BotMode[bot:GetActiveMode()] or bot:GetActiveMode()),
				dist or -1
			)
		)
	end
	return "hg-lone"
end
-- [SHy-DEFEND] lone-heroes act=keep|end why= lane= enemies= seen= ours= creeps= for= desire= read= src= fight= then=
-- (game 257): on a change of act / why, else every 5s while it keeps.
local function LoneHeroesLog(bot, act, why, lane, info, desire)
	local now = DotaTime()
	local key = act .. "|" .. why
	if Fu.IsMeepoClone(bot) or key == bot._loneHeroesLogKey and now < (bot._loneHeroesLogAt or -999) then
		return
	end
	bot._loneHeroesLogKey, bot._loneHeroesLogAt = key, now + 5
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s lone-heroes act=%s why=%s lane=%s enemies=%d seen=%d ours=%d creeps=%d for=%.0f desire=%.2f read=%s src=%s fight=%s then=%s",
			now,
			ShortName(bot),
			act,
			why,
			tostring(LANE_NAMES[lane]),
			info.enemies or 0,
			info.seen or 0,
			info.ours or 0,
			info.creeps or 0,
			info.pickedFor or -1,
			desire or 0,
			tostring(info.read or "-"),
			tostring(info.src or "-"),
			tostring(info.fight or "-"),
			tostring(info.after or "-")
		)
	)
end
-- The pick's own fight read (Rules.LoneFightOutnumbered): enemy heroes in sight near the bot, those the danger map
-- last saw there, ours near it, and the duel read's fresh held leave when the build has one (bot._duelHeld, fix #325;
-- nil on a build without it). Returns outnumbered and the "seen/fog/ours" text for the log.
local function LoneFightRead(bot, snap, OutRules)
	local radius = Rules.LONE_FIGHT_RADIUS
	local seen = 0
	for _, enemy in ipairs(Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			seen = seen + 1
		end
	end
	local fog = 0
	if snap ~= nil and snap.enemies ~= nil then
		local loc = bot:GetLocation()
		fog = OutRules.Count(snap.enemies, loc.x, loc.y, radius, Rules.LONE_FIGHT_SEEN)
	end
	local nearIds = {}
	for _, ally in ipairs(Fu.GetNearbyHeroes(bot, radius, false, BOT_MODE_NONE) or {}) do
		if ally ~= nil and not ally:IsNull() and ally:IsAlive() and not ally:IsIllusion() then
			nearIds[#nearIds + 1] = ally:GetPlayerID()
		end
	end
	local ours = OutRules.Ours(nearIds, nil, bot:GetPlayerID())
	local held = bot._duelHeld
	local duelWhy = nil
	if type(held) == "table" and held.verdict == "leave" and DotaTime() - (held.at or -999) <= 2 then
		duelWhy = held.why
	end
	return Rules.LoneFightOutnumbered(seen, fog, ours, duelWhy), string.format("%d/%d/%d", seen, fog, ours)
end
-- defend.lua's creep-only read reached a bot that is not (or no longer) the free lone pick of this lane: the pick
-- ends (why=repicked: another bot was named, or an ally is at the spot).
function DefendForecast.LoneDrop(bot, lane)
	local held = bot._loneFree
	if held == nil or held.lane ~= lane then
		return
	end
	bot._loneFree = nil
	LoneHeroesLog(bot, "end", "repicked", lane, { pickedFor = DotaTime() - (held.pickedAt or DotaTime()) }, 0)
end
-- Game 257 (Rules.LoneHeroesHold): a free lone pick whose lane read left the creep-only path (enemy heroes came near
-- the tower) keeps its desire through the base assignment's cut while its wave stands and those heroes do not
-- outnumber ours; else the pick ends, with the why logged. Called from defend.lua's Defend.GetDefendDesire wrapper before
-- the assignment's cut, on the creep-only read too (why=hg-lone: only an end can come of it there, no keep line);
-- creeps, anchor: defend.lua LaneThreat(lane) (the lane's enemy creeps, its furthest building).
-- 2026-12-27: the bot's own fight read (LoneFightRead) ends it too, and an outnumbered end starts the retreat yield
-- (bot._loneYield, DefendForecast.LoneYieldDesire); a read at 0 desire is checked as well, so a pick whose wave is gone
-- ends there (wave-gone / no-desire) instead of at the next pick (headless games 260 / 261).
-- Returns "hg-lone" (the assignment keeps the desire) or nil.
local LONE_HEROES_RADIUS = 2600
function DefendForecast.LoneHeroesKeep(bot, lane, desire, why, assignment, creeps, anchor)
	local held = bot._loneFree
	if held == nil or held.lane ~= lane then
		return nil
	end
	local now = DotaTime()
	if not bot:IsAlive() then
		bot._loneFree = nil
		return nil
	end
	local creepOnly = why == "hg-lone"
	if (desire or 0) > 0 then
		held.zeroAt = nil
	else
		held.zeroAt = held.zeroAt or now
	end
	if anchor == nil then
		bot._loneFree = nil
		LoneHeroesLog(bot, "end", "wave-gone", lane, { pickedFor = now - (held.pickedAt or now), read = why }, desire)
		return nil
	end
	DefendForecast._dangerMap = DefendForecast._dangerMap or require(GetScriptDirectory() .. "/lib/systems/danger_map")
	DefendForecast._outnumberedRules = DefendForecast._outnumberedRules
		or require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered_rules")
	local OutRules = DefendForecast._outnumberedRules
	-- The rim verdict's count (defend_outnumbered.lua): heroes seen near the tower in the last FOG_SEEN seconds, or
	-- in sight now, whichever is more.
	local seen = #(Fu.GetLastSeenEnemiesNearLoc(anchor, LONE_HEROES_RADIUS) or {})
	local fog = 0
	local snap = DefendForecast._dangerMap.Snapshot()
	if snap ~= nil and snap.enemies ~= nil then
		fog = OutRules.Count(snap.enemies, anchor.x, anchor.y, OutRules.FOG_RADIUS, OutRules.FOG_SEEN)
	end
	local nearIds = {}
	for _, ally in ipairs(Fu.GetAlliesNearLoc(anchor, OutRules.RIM_ALLY_RADIUS) or {}) do
		if ally ~= nil and not ally:IsIllusion() then
			nearIds[#nearIds + 1] = ally:GetPlayerID()
		end
	end
	local ours =
		OutRules.Ours(nearIds, Fu.Utils.GetAllyIdsInTpToLocation(anchor, OutRules.TP_RADIUS), bot:GetPlayerID())
	local act = CurrentAct(bot)
	local fightOutnumbered, fightText = LoneFightRead(bot, snap, OutRules)
	local info = {
		creeps = creeps or 0,
		enemies = math.max(seen, fog),
		seen = seen,
		ours = ours,
		pickedFor = now - (held.pickedAt or now),
		read = why,
		fight = fightText,
	}
	local keep, keepWhy, src = Rules.LoneHeroesHold({
		creeps = info.creeps,
		enemies = info.enemies,
		ours = ours,
		rim = assignment ~= nil
			and assignment.active == true
			and assignment.assign ~= nil
			and assignment.assign[bot:GetPlayerID()] ~= nil,
		sent = act ~= nil and Rules.IsSent(act.act) and act.lane ~= lane,
		readOutnumbered = why == "outnumbered" or why == "hg-outnumbered",
		fightOutnumbered = fightOutnumbered,
		hp = Fu.GetHP(bot),
		since = creepOnly and 0 or now - (held.at or now),
		zeroFor = held.zeroAt ~= nil and now - held.zeroAt or nil,
	})
	if keep then
		-- The creep-only read keeps its own why (hg-lone, logged by lone-keep); a read at 0 has nothing to keep.
		if creepOnly or (desire or 0) <= 0 then
			return nil
		end
		LoneHeroesLog(bot, "keep", keepWhy, lane, info, desire)
		return "hg-lone"
	end
	bot._loneFree = nil
	info.src = src
	local yieldSeconds = Rules.LoneYieldSeconds(keepWhy)
	if yieldSeconds > 0 then
		-- An end inside a running yield extends it; the log throttle carries over.
		local last = bot._loneYield
		bot._loneYield = { lane = lane, untilAt = now + yieldSeconds, logAt = last ~= nil and last.logAt or -999 }
		info.after = "retreat"
	end
	LoneHeroesLog(bot, "end", keepWhy, lane, info, desire)
	return nil
end
-- 2026-12-27 (maintainer on #394: "PB should retreat when they see enemies outnumbering him"): after the pick ended as
-- outnumbered (bot._loneYield), the bot's defend desire is 0 for Rules.LONE_YIELD_SECONDS on every lane (a base rim can
-- read on another lane than the pick's: defend.lua BaseModeLane), so the retreat is not outranked by the lane read, the
-- base assignment's floor or the lane hold. A reason the base assignment keeps (defend.lua BASE_ASSIGN_KEEP but hg-lone:
-- a human's order or ping, a group-up, heroes at the Ancient) is not yielded, and the Ancient's last stand (applied
-- after this) still lifts it. Called last in defend.lua's base-assignment wrapper. Logs [SHy-DEFEND] retreat-yield lane= from= desire=a->0.00 left= retreat= read=
-- on its start and every 3s. Returns the desire to use.
function DefendForecast.LoneYieldDesire(bot, lane, desire, why)
	local yield = bot._loneYield
	if yield == nil then
		return desire
	end
	local now = DotaTime()
	if now >= yield.untilAt then
		bot._loneYield = nil
		return desire
	end
	if (desire or 0) <= 0 then
		return desire
	end
	if now >= (yield.logAt or -999) and not Fu.IsMeepoClone(bot) then
		yield.logAt = now + 3
		local retreat = now - (bot._retreatDesireAt or -999) <= 1.5 and bot._retreatDesireNow or -1
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s retreat-yield lane=%s from=%s desire=%.2f->0.00 left=%.1f retreat=%.2f read=%s",
				now,
				ShortName(bot),
				tostring(LANE_NAMES[lane]),
				tostring(LANE_NAMES[yield.lane]),
				desire,
				yield.untilAt - now,
				retreat or -1,
				tostring(why)
			)
		)
	end
	bot._defendWhy = "lone-yield"
	return 0
end
-- One lone-pick line per spot and second (game 276 t=2920 and t=2923: the three lanes down to one T4 each read that
-- spot's pick with their own rim and printed the same line three times). A line that differs (another rim's pool) still
-- prints.
local function LoneLine(st, spotKey, line)
	st.loneLine = st.loneLine or {}
	local second = math.floor(DotaTime())
	local seen = st.loneLine[spotKey]
	if seen == nil or seen.second ~= second then
		seen = { second = second, lines = {} }
		st.loneLine[spotKey] = seen
	end
	if seen.lines[line] then
		return
	end
	seen.lines[line] = true
	pcall(print, line)
end
function LonePickRead(bot, loc, positions, tag, assignment, rimKey)
	local st = TeamState()
	local now = DotaTime()
	-- Per rim too: two lanes down to the same T4 share a spot, but each lane's pick has its own pool.
	local key = tostring(tag)
		.. ":"
		.. tostring(rimKey)
		.. ":"
		.. math.floor(loc.x / 400)
		.. ":"
		.. math.floor(loc.y / 400)
	local spotKey = tostring(tag) .. ":" .. math.floor(loc.x / 400) .. ":" .. math.floor(loc.y / 400)
	local cached = st.lone[key]
	local active = assignment ~= nil and assignment.active == true and assignment.assign ~= nil and rimKey ~= nil
	if cached == nil or now - cached.at >= 1 then
		local inPositions = {}
		for _, position in ipairs(positions or {}) do
			inPositions[position] = true
		end
		local tpLoc = Fu.GetNearbyLocationToTp(loc)
		local tpWalk = tpLoc ~= nil and Dist(tpLoc, loc) or nil
		-- The allies at the spot (within 2500) and teleporting to it, as defend.lua counts a bot's `others`.
		local atSpot, atSpotCount = {}, 0
		local tpIn = 0
		if active then
			for _, ally in ipairs(Fu.GetAlliesNearLoc(loc, 2500) or {}) do
				atSpot[ally:GetPlayerID()] = true
				atSpotCount = atSpotCount + 1
			end
			tpIn = #(Fu.Utils.GetAllyIdsInTpToLocation(loc, 2500) or {})
		end
		local list = {}
		for _, member in ipairs(OurBots(GetTeam())) do
			local mode = member:GetActiveMode()
			local tpReady = TpReady(member)
			-- Game 212: the TP counts only where the defend TP rule casts it (Rules.LoneTpCounts).
			local unusedAt = member._loneTpUnusedAt
			local tpCounts = tpLoc ~= nil
				and Rules.LoneTpCounts(
					tpReady,
					GetUnitToLocationDistance(member, tpLoc),
					unusedAt ~= nil and now - unusedAt or nil
				)
			local eta, via = DefendLaneRules.DefenderEta(
				GetUnitToLocationDistance(member, loc),
				member:GetCurrentMovementSpeed(),
				tpCounts,
				tpWalk
			)
			local act = CurrentAct(member)
			list[#list + 1] = {
				id = member:GetPlayerID(),
				unit = member,
				eta = eta,
				via = via,
				tpReady = tpReady,
				value = DefendForecast.BotValue(member),
				name = ShortName(member),
				listed = inPositions[Fu.GetPosition(member)] == true,
				busy = RELEASE_MODES[mode] == true or FIGHT_MODES[mode] == true,
				retreat = mode == BotMode.Retreat,
				released = RELEASE_MODES[mode] == true,
				fight = FIGHT_MODES[mode] == true,
				rim = active and assignment.assign[member:GetPlayerID()] or nil,
				sentLane = (act ~= nil and Rules.IsSent(act.act)) and act.lane or nil,
				hp = active and Fu.GetHP(member) or nil,
				there = active and (tpIn + atSpotCount - (atSpot[member:GetPlayerID()] and 1 or 0)) or nil,
				-- Game 283: a bot in its retreat yield (an outnumbered end) gets no keep (LoneKeep): not named
				-- (Rules.LonePool, yield= on the line).
				yielding = member._loneYield ~= nil and now < member._loneYield.untilAt,
				-- Game 276: a live Roshan call (mode_roshan_generic.lua publishes the bot's desire each think, as
				-- push.lua reads it) or the Roshan / Tormentor mode (Rules.LoneObjectivePool).
				committed = now - (member._roshDesireAt or -999) <= 1
					and (member._roshDesireNow or 0) >= Rules.LONE_COMMIT_DESIRE,
				objective = OBJECTIVE_MODES[mode] == true,
				objectiveKind = mode == BotMode.Roshan and "roshan" or (OBJECTIVE_MODES[mode] and "tormentor" or nil),
			}
		end
		-- Game 242: the spot rim's own bots, else only the bots the base assignment and the forecast leave free
		-- (Rules.LonePool), before the last-pick lookup, so a pick since held elsewhere is not kept (LoneHold).
		local poolKind, skipped
		list, poolKind, skipped = Rules.LonePool(list, rimKey, active)
		-- Game 276: a bot in a live Roshan call is not named, one at Roshan / the Tormentor only when no other bot
		-- arrives within Rules.LONE_OBJECTIVE_ETA (objective= the bots left out). The rim's own bots are the
		-- assignment's (it keeps and TPs them), so a rim pick is not filtered.
		-- 2026-12-28 (Q18): the objective hold keeps the bots of an objective that dies before this spot's wave takes a
		-- building out of the pick, even when nobody else can come (ObjectiveHold.ForSpot; held= on the line).
		skipped.objective = 0
		local heldText = ""
		if poolKind ~= "rim" then
			local kinds, anyKind = {}, false
			for _, entry in ipairs(list) do
				if entry.objective and entry.objectiveKind ~= nil then
					kinds[entry.objectiveKind], anyKind = true, true
				end
			end
			local held = anyKind and ObjectiveHold.ForSpot(loc, tag, kinds) or nil
			if held ~= nil then
				local names = {}
				for kind in pairs(held) do
					names[#names + 1] = kind
				end
				table.sort(names)
				if #names > 0 then
					heldText = " held=" .. table.concat(names, ",")
				end
			end
			list, skipped.objective = Rules.LoneObjectivePool(list, held)
		end
		local poolText = string.format(
			" pool=%s assigned=%d sent=%d hurt=%d there=%d objective=%d yield=%d%s",
			poolKind,
			skipped.assigned,
			skipped.sent,
			skipped.hurt,
			skipped.there,
			skipped.objective,
			skipped.yield or 0,
			heldText
		)
		-- The spot rim's bots (pick=rim): the assignment keeps and TPs them; the pick only names the nearest, with no
		-- hold, value pick or TP of its own, and a rim pick is no previous pick for the hold.
		local rimPick = poolKind == "rim"
		local lastPool = cached ~= nil and cached.pool or nil
		-- The last pick, looked up before the busy filter (Rules.LoneHold keeps it through a fight for LONE_MIN).
		local previous = nil
		for _, entry in ipairs(list) do
			if not rimPick and lastPool ~= "rim" and cached ~= nil and cached.id ~= nil and entry.id == cached.id then
				previous = entry
			end
		end
		local busy = 0
		for _, entry in ipairs(list) do
			if entry.busy then
				busy = busy + 1
			end
		end
		if busy < #list then
			local pool = {}
			for _, entry in ipairs(list) do
				if not entry.busy then
					pool[#pool + 1] = entry
				end
			end
			list = pool
		end
		local readAgo = cached ~= nil and now - cached.at or nil
		-- The pick among list: the nearest by arrival time (the listed positions first), or a wave clearer within
		-- Rules.VALUE_ETA_WINDOW of it; the last pick stays through Rules.LoneHold unless it is noHoldId (game 276: the
		-- bot whose counted TP just went unused, read again at once with its walk). Returns chosen, nearest, pick.
		local function Choose(noHoldId)
			local nearestIndex = nil
			for _, listedOnly in ipairs({ true, false }) do
				if nearestIndex == nil then
					for i, entry in ipairs(list) do
						if
							(entry.listed or not listedOnly)
							and (nearestIndex == nil or entry.eta < list[nearestIndex].eta)
						then
							nearestIndex = i
						end
					end
				end
			end
			if nearestIndex == nil then
				return nil, nil, nil
			end
			local index, pick
			if rimPick then
				-- The last rim pick stays named while it is still this rim's bot (the name does not swap between the
				-- rim's bots as their arrival times change).
				index, pick = nearestIndex, "rim"
				for i, entry in ipairs(list) do
					if lastPool == "rim" and entry.id == cached.id then
						index = i
					end
				end
			else
				index, pick = Rules.ValuePick(list, nearestIndex, "clear")
			end
			local chosen, nearest = list[index], list[nearestIndex]
			if previous ~= nil and previous.id ~= chosen.id and previous.id ~= noHoldId then
				local keep, keepWhy = Rules.LoneHold({
					pickedFor = cached.pickedAt ~= nil and now - cached.pickedAt or nil,
					readAgo = readAgo,
					present = true,
					retreat = previous.retreat,
					released = previous.released,
					busy = previous.fight,
					bestBusy = chosen.busy,
					keptEta = previous.eta,
					bestEta = chosen.eta,
				})
				if keep then
					chosen, pick = previous, keepWhy
				end
			end
			return chosen, nearest, pick
		end
		local function SamePick(entry)
			return cached ~= nil
				and cached.id == entry.id
				and lastPool == poolKind
				and cached.pickedAt ~= nil
				and (readAgo or math.huge) <= Rules.LONE_STALE
		end
		local repickAt = cached ~= nil and cached.repickAt or nil
		local chosen, nearest, pick = Choose(nil)
		if chosen ~= nil then
			local samePick = SamePick(chosen)
			-- Game 212: the pick's counted TP is ordered (DefendForecast.LoneTpSpot); one still unused
			-- Rules.LONE_TP_GRACE seconds on is not counted again for Rules.LONE_TP_RETRY (lone-tp-unused).
			-- Game 276: the spot is then read again at once with that bot's walk (Rules.LoneRepick, repick=).
			local tpAt = nil
			local repicked = false
			if chosen.via == "tp" and not rimPick then
				tpAt = (samePick and cached.via == "tp" and cached.tpAt) or now
				local unit = chosen.unit
				if
					Rules.LoneTpUnused({
						via = chosen.via,
						pickedFor = now - tpAt,
						tpReady = chosen.tpReady,
						channeling = unit:IsChanneling(),
					})
				then
					unit._loneTpUnusedAt, unit._loneTp = now, nil
					chosen.via, tpAt = "walk", nil
					chosen.eta = DefendLaneRules.DefenderEta(
						GetUnitToLocationDistance(unit, loc),
						unit:GetCurrentMovementSpeed(),
						false,
						nil
					)
					repicked = Rules.LoneRepick(repickAt ~= nil and now - repickAt or nil)
					pcall(
						print,
						string.format(
							"[SHy-DEFEND] t=%.0f %s lone-tp-unused at=%s spot=%.0f,%.0f dist=%.0f walkEta=%.0f mode=%s repick=%s",
							now,
							chosen.name,
							tostring(tag),
							loc.x,
							loc.y,
							GetUnitToLocationDistance(unit, loc),
							chosen.eta,
							tostring(BotMode[unit:GetActiveMode()] or unit:GetActiveMode()),
							repicked and "yes" or "wait"
						)
					)
					if repicked then
						repickAt = now
						chosen, nearest, pick = Choose(chosen.id)
						samePick = SamePick(chosen)
						if chosen.via == "tp" then
							tpAt = (samePick and cached.via == "tp" and cached.tpAt) or now
							chosen.unit._loneTp = { at = now, loc = tpLoc }
						end
					end
				else
					unit._loneTp = { at = now, loc = tpLoc }
				end
			end
			local pickId = chosen.id
			local pickedAt = samePick and cached.pickedAt or now
			local logKey = tostring(pickId)
				.. ((pick == "kept" or pick == "min-time" or pick == "rim") and ("|" .. pick) or "")
				.. "|"
				.. tostring(chosen.via)
			if cached == nil or cached.logKey ~= logKey then
				LoneLine(
					st,
					spotKey,
					string.format(
						"[SHy-DEFEND] t=%.0f %s lone-pick at=%s spot=%.0f,%.0f pick=%s who=%s value=%s eta=%.0f via=%s nearest=%s nearestEta=%.0f busy=%d%s%s",
						now,
						TeamName(),
						tostring(tag),
						loc.x,
						loc.y,
						pick,
						chosen.name,
						tostring(chosen.value ~= nil and chosen.value.clearSpell or "-"),
						chosen.eta,
						tostring(chosen.via),
						nearest.name,
						nearest.eta,
						busy,
						poolText,
						repicked and " repick=tp-unused" or ""
					)
				)
			end
			cached = {
				at = now,
				id = pickId,
				logKey = logKey,
				pickedAt = pickedAt,
				via = chosen.via,
				tpAt = tpAt,
				pool = poolKind,
				repickAt = repickAt,
			}
		else
			-- Nobody may be named (game 242: every bot on another rim, sent by the forecast or hurt; game 276: every
			-- bot in a live Roshan call): once per change.
			local logKey = "none|"
				.. poolKind
				.. "|"
				.. skipped.assigned
				.. "|"
				.. skipped.sent
				.. "|"
				.. skipped.hurt
				.. "|"
				.. skipped.there
				.. "|"
				.. skipped.objective
				.. "|"
				.. (skipped.yield or 0)
			if cached == nil or cached.logKey ~= logKey then
				LoneLine(
					st,
					spotKey,
					string.format(
						"[SHy-DEFEND] t=%.0f %s lone-pick at=%s spot=%.0f,%.0f pick=none who=-%s",
						now,
						TeamName(),
						tostring(tag),
						loc.x,
						loc.y,
						poolText
					)
				)
			end
			cached = { at = now, id = nil, logKey = logKey, pool = poolKind, repickAt = repickAt }
		end
		st.lone[key] = cached
	end
	local mine = cached.id ~= nil and cached.id == bot:GetPlayerID()
	-- The assignment and the forecast read once a second as the pick does: a free pick taken by either since is not
	-- this bot's (its read would be zeroed by the assignment, or it leaves for its send).
	if mine and cached.pool == "free" then
		local act = CurrentAct(bot)
		if
			active and assignment.assign[bot:GetPlayerID()] ~= nil
			or act ~= nil and Rules.IsSent(act.act) and act.lane ~= rimKey
		then
			mine = false
		end
	end
	return mine, cached.pool
end

return DefendForecast
