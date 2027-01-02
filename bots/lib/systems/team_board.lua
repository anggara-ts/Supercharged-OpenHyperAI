-- Team blackboard (#466). The game runs one Lua state per team (docs/BOT_API_RUNTIME.md), so a module table is a board
-- every bot of the team reads each frame; the team key keeps a test (both teams in one state) apart, as in
-- lotus_board.lua. Entries carry a writer, a kind, a key, a spot, a time and an expiry, are overwritten by their writer
-- and expire on their own. The pure rules are team_board_rules.lua (tests/test_team_board_rules.lua).
--
-- Kinds so far:
--   ready   a hero's fight readiness at a defend spot (key: its player id), written at most once a second by the hero
--           itself in the defend Think, or by the bot that refreshes the spot's call for an ally there that does not
--           run the defend Think (a human, or a bot in another mode): alive, HP, mana, distance to the spot,
--           fightReady, its opener spell, Blink / BKB / Force ready, caught, power.
-- Calls: one engage call per defend spot (a T1 / T2 with MIN_ENEMIES or more enemy heroes at it), hold / chip /
-- ready-check / go, refreshed at most every CALL_EVERY seconds by whichever defender thinks first, read by all
-- (LaneStep, from defend.lua's LaneDefendThink). The help requests and focus calls of #466 are later kinds on this
-- board.
--
-- Logs: [SHy-BOARD] engage (on a state change, and every LOG_EVERY s while the call is not hold; src= fog= forecast=
-- tier= say what made enemies=; may= deficit= r_raw= nw_lead= lvl_lead= blind= the power read's parts, game 216 fix;
-- disabled= the enemy heroes at the spot disabled now, night 12-23 fix; hold_out= ours on the far hold counted in
-- ready=R/P's P, game 245 fix; left_hurt= the enemies not counted because they left nearly dead, game 252 fix),
-- [SHy-BOARD] opener-cast-skip (a cast the call
-- did not follow; r= disabled= cast_ago= retreat_ago=, night 12-23 fix),
-- [SHy-DEFEND] opener-skip why=retreat (a ready bot not named the opener because it retreats: src=mode|leave|hold,
-- game 364 fix; once per hero and spot every LOG_EVERY s),
-- [SHy-BOARD] early-call (a call made the think a third enemy came, game 216 fix), [SHy-BOARD] hold-spot (hold_out=,
-- game 242; near=full r=, game 251), [SHy-BOARD] go-miss (GoHere: a go that did not hold for a bot near it, and why),
-- [SHy-BOARD] go-no-hero (GoStep: a bot not committed yet took the go's step with no enemy hero in sight, game 314
-- fix), [SHy-BOARD] go-away (WatchGo: a follower still out of the go 1.5 s after it, and which mode has it; PR #514),
-- the followers'
-- [SHy-DEFEND] lane-initiate why=board (once per go per bot; release=mode-fight: committed from another mode by
-- WatchGo, PR #514), and [SHy-DEFEND] hg-step why=board-over-forecast (once per
-- go per bot: the go took the think from the defend forecast's pre-defend hold, defend.lua).
local TeamBoard = {}

local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/team_board_rules")
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
TeamBoard.Rules = Rules

-- Where a bot waits on a hold / ready-check: this far behind the tower, toward our fountain; FAR_HOLD_BEHIND on a hold
-- for too few of us against 4+ (team_group_rules.lua HOLD_BEHIND / FAR_HOLD_BEHIND, #303).
TeamBoard.HOLD_BEHIND = 700
TeamBoard.FAR_HOLD_BEHIND = 1500
-- A chip stays out of every enemy hero's attack range plus this (units).
TeamBoard.CHIP_BUFFER = 100
-- A ranged hero (attack range at least this) walks to a chip spot; a melee one holds.
TeamBoard.CHIP_MIN_RANGE = 400

local boards = {}
-- The team lead read per team (TeamLead).
local leads = {}

local function Board(team)
	local board = boards[team]
	if board == nil then
		board = { entries = {}, calls = {}, defendAt = {} }
		boards[team] = board
	end
	return board
end
TeamBoard.Board = Board

-- Clears every team's board (tests).
function TeamBoard.Reset()
	boards = {}
	leads = {}
end

-- Writes an entry (a table of its own fields) under kind / key; ttl in seconds (DEFAULT_TTL). Returns the entry.
function TeamBoard.Write(team, kind, key, entry, ttl, now)
	now = now or DotaTime()
	local board = Board(team)
	local list = board.entries[kind]
	if list == nil then
		list = {}
		board.entries[kind] = list
	end
	entry.kind, entry.key, entry.at = kind, key, now
	entry.expires = now + (ttl or Rules.DEFAULT_TTL)
	list[key] = entry
	return entry
end

-- The live entry under kind / key, or nil (an expired one is dropped).
function TeamBoard.Read(team, kind, key, now)
	now = now or DotaTime()
	local list = Board(team).entries[kind]
	local entry = list ~= nil and list[key] or nil
	if entry ~= nil and not Rules.IsLive(entry, now) then
		list[key] = nil
		return nil
	end
	return entry
end

-- Every live entry of a kind (expired ones are dropped).
function TeamBoard.List(team, kind, now)
	now = now or DotaTime()
	local out = {}
	local list = Board(team).entries[kind]
	if list == nil then
		return out
	end
	for key, entry in pairs(list) do
		if Rules.IsLive(entry, now) then
			out[#out + 1] = entry
		else
			list[key] = nil
		end
	end
	return out
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- The spells of a hero for TeamBoardRules.Readiness (talents, passives and hidden slots left out).
local function ScanSpells(unit)
	local spells = {}
	for slot = 0, 15 do
		local ability = unit:GetAbilityInSlot(slot)
		if
			ability ~= nil
			and not ability:IsNull()
			and not ability:IsTalent()
			and ability:IsTrained()
			and not ability:IsPassive()
			and not ability:IsHidden()
		then
			local targetTeam = ability:GetTargetTeam()
			spells[#spells + 1] = {
				name = ability:GetName(),
				castable = ability:IsFullyCastable() and ability:IsActivated(),
				ult = ability:IsUltimate(),
				enemy = Rules.TargetsEnemy(targetTeam),
				-- A point or area spell with no target team (ABILITY_BEHAVIOR_POINT 16 | AOE 32, BOT_API_RUNTIME.md).
				area = targetTeam == 0 and bit.band(ability:GetBehavior() or 0, 48) ~= 0,
				handle = ability,
			}
		end
	end
	return spells
end

-- A hero's readiness entry at a spot (cached: rescanned at most every READY_EVERY s; the distance is fresh). writer is
-- the bot that writes it (the hero itself in its defend Think, or the bot refreshing the spot's call).
function TeamBoard.Readiness(unit, spotLoc, writer, now)
	now = now or DotaTime()
	local team, pid = unit:GetTeam(), unit:GetPlayerID()
	local entry = TeamBoard.Read(team, "ready", pid, now)
	if entry ~= nil and now - entry.at < Rules.READY_EVERY then
		entry.dist = GetUnitToLocationDistance(unit, spotLoc)
		entry.alive = unit:IsAlive()
		return entry
	end
	local alive = unit:IsAlive()
	local hp = Fu.GetHP(unit)
	local human = not IsPlayerBot(pid)
	local spells = alive and ScanSpells(unit) or {}
	local fightReady, opener, listed = Rules.Readiness(spells)
	local openerAbility = nil
	if opener ~= nil then
		for _, spell in ipairs(spells) do
			if spell.name == opener then
				openerAbility = spell.handle
				break
			end
		end
	end
	local items = {}
	for slot = 0, 5 do
		local item = unit:GetItemInSlot(slot)
		local kind = item ~= nil and Rules.KEY_ITEMS[item:GetName()] or nil
		if kind ~= nil and item:IsFullyCastable() then
			items[kind] = true
		end
	end
	local disabled = alive and (unit:IsStunned() or unit:IsRooted() or unit:IsHexed())
	entry = {
		writer = ShortName(writer or unit),
		name = ShortName(unit),
		pid = pid,
		unit = unit,
		human = human,
		alive = alive,
		hp = hp,
		mana = unit:GetMana(),
		dist = GetUnitToLocationDistance(unit, spotLoc),
		spot = spotLoc,
		fightReady = fightReady,
		-- A human does not open on our call: its readiness counts, its opener does not.
		opener = (not human) and opener or nil,
		listed = (not human) and listed or false,
		openerAbility = (not human) and openerAbility or nil,
		-- The opener spell's cast range (TeamBoardRules.OpenReach); 0 when it reports none.
		castRange = (not human and openerAbility ~= nil) and (tonumber(openerAbility:GetCastRange()) or 0) or 0,
		blink = items.blink == true,
		bkb = items.bkb == true,
		force = items.force == true,
		caught = disabled == true and unit:WasRecentlyDamagedByAnyHero(1.5),
		power = alive
				and Rules.HeroPower(unit:GetRawOffensivePower(), unit:GetAttackDamage(), unit:GetAttackSpeed(), hp)
			or 0,
	}
	return TeamBoard.Write(team, "ready", pid, entry, Rules.READY_TTL, now)
end

local function Dist2(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- Enemy heroes seen near the spot in the last FOG_SEEN seconds (in sight now included). Since the game 213 fix only a
-- floor under LaneCounts' fog count (which covers it while the danger map has a snapshot). The second count (game 216
-- fix) is every alive enemy hero that may be at the spot (TeamBoardRules.MayBeAt: in sight there, or last seen close
-- enough for the time since, or never seen), for the power read only. The third is the enemies left out of both because
-- they left nearly dead (TeamBoardRules.LeftHurt, game 252 fix; left_hurt= on the engage line). The last two are the summed
-- last known power of those of the second count who are not in sight, and how many of them have one
-- (TeamBoardRules.LastKnownPower; known= on the engage line).
local function FogCount(spotLoc)
	local count, may, leftHurt, knownPower, known = 0, 0, 0, 0, 0
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local last = info ~= nil and info[1] or nil
			local dist = last ~= nil and last.location ~= nil and Dist2(last.location, spotLoc) or nil
			local ago = last ~= nil and last.time_since_seen or nil
			local mayBe = Rules.MayBeAt(dist, ago)
			if mayBe and Rules.LeftHurt(DangerMap.LastHp(pid), ago) then
				leftHurt = leftHurt + 1
			elseif mayBe then
				may = may + 1
				if ago == nil or ago > 0 then
					local power = Rules.LastKnownPower(DangerMap.LastPower(pid), DangerMap.LastHp(pid), ago)
					if power ~= nil then
						knownPower, known = knownPower + power, known + 1
					end
				end
				if dist ~= nil and ago ~= nil and ago <= Rules.FOG_SEEN and dist <= Rules.PRESENT_RADIUS then
					count = count + 1
				end
			end
		end
	end
	return count, may, leftHurt, knownPower, known
end

-- The team's lead (nwPct, lvlLead) for the power read's deficit (TeamBoardRules.Deficit), read at most every LEAD_EVERY
-- s per team: the strength push's net worth reads (strength_push.lua ReadNetWorth: net worth, else items, an enemy read
-- up to its maxNwAge with maxStaleHeroes stale) and the average levels, the numbers its strength-skip line prints as
-- nwLead= / lvlLead=. nwPct nil when unknown.
TeamBoard.LEAD_EVERY = 2.5
local function AverageLevel(team)
	local total, count = 0, 0
	for _, pid in ipairs(GetTeamPlayers(team) or {}) do
		total = total + (GetHeroLevel(pid) or 0)
		count = count + 1
	end
	return count > 0 and total / count or nil
end
local function TeamLead(team, now)
	local lead = leads[team]
	if lead ~= nil and now - lead.at < TeamBoard.LEAD_EVERY then
		return lead.nwPct, lead.lvlLead
	end
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local SRules, state = StrengthPush.Rules, StrengthPush.State(team)
	local D = SRules.DEFAULTS
	local allyIds, enemyIds = GetTeamPlayers(team) or {}, GetTeamPlayers(GetOpposingTeam()) or {}
	local ours = SRules.TeamTotal(allyIds, state.allyNw, now, nil)
	local theirs = SRules.TeamTotal(enemyIds, state.enemyNw, now, D.maxNwAge, D.maxStaleHeroes)
	if ours == nil or theirs == nil then
		ours = SRules.TeamTotal(allyIds, state.allyItems, now, nil)
		theirs = SRules.TeamTotal(enemyIds, state.enemyItems, now, D.maxNwAge, D.maxStaleHeroes)
	end
	local nwPct = nil
	if ours ~= nil and theirs ~= nil and theirs > 0 then
		nwPct = (ours - theirs) / theirs
	end
	local ourLvl, theirLvl = AverageLevel(team), AverageLevel(GetOpposingTeam())
	local lvlLead = (ourLvl ~= nil and theirLvl ~= nil) and ourLvl - theirLvl or nil
	leads[team] = { at = now, nwPct = nwPct, lvlLead = lvlLead }
	return nwPct, lvlLead
end

-- Is an ally bot blind to the fight (game 216 fix: never the opener, TeamBoardRules.CanOpen)? No enemy hero in its own
-- 1600 sight, or its last strength read (Fu.WeAreStronger's per-bot read, #303, when that code is loaded) in the last
-- second counted none: Puck at t=2113 `power=blind enemyRaw=0 raw_enemies=0`.
local function Blind(member, now)
	local read = member._weAreStrongerRead
	if read ~= nil and read.at ~= nil and now - read.at <= 1 and (read.enemies or 0) == 0 then
		return true
	end
	local near = Fu.GetNearbyHeroes(member, 1600, true)
	return near == nil or #near == 0
end

-- The lane read's fog and forecast counts at the spot (#303's defend.lua LaneFogCount, the same danger map snapshot and
-- numbers): fog = the enemies seen in the last FOG_COUNT_SEEN s that could be within the danger map's RADIUS of the spot
-- in its HORIZON; forecast = TeamBoardRules.ForecastCount. Fu.TeamGroup's (#303) numbers and ForecastCount when it is
-- loaded, so both reads count alike. 0, 0 without a snapshot. An enemy who left nearly dead is in neither
-- (TeamBoardRules.StillFighting, game 252 fix).
local function LaneCounts(spotLoc)
	local snap = DangerMap.Snapshot()
	if snap == nil or snap.enemies == nil then
		return 0, 0
	end
	local TeamGroup = Fu.TeamGroup
	local maxUnseen = TeamGroup ~= nil and TeamGroup.FOG_COUNT_SEEN or Rules.FOG_COUNT_SEEN
	local DangerRules = DangerMap.Rules
	local enemies = Rules.StillFighting(snap.enemies)
	local fog = DangerRules.Danger(enemies, spotLoc.x, spotLoc.y, DangerRules.RADIUS, DangerRules.HORIZON, maxUnseen)
	local forecast
	if TeamGroup ~= nil and TeamGroup.ForecastCount ~= nil then
		forecast = TeamGroup.ForecastCount(enemies, spotLoc.x, spotLoc.y)
	else
		forecast = Rules.ForecastCount(enemies, spotLoc.x, spotLoc.y)
	end
	return fog, forecast
end

-- The listed opener (TeamBoardRules.OPENERS) a unit just cast (OpenerCastNow), its cast range (0 when it reports none)
-- and how long ago it was cast (TeamBoardRules.CastAgo; nil when that does not read), or nil. Read on allies only (our
-- own spells' cooldowns read, docs/BOT_API_RUNTIME.md).
local function OpenerCast(unit)
	for name in pairs(Rules.OPENERS) do
		local ok, cast, castRange, castAgo = pcall(function()
			local ability = unit:GetAbilityByName(name)
			if ability == nil or ability:IsNull() or ability:GetLevel() <= 0 then
				return false, 0, nil
			end
			local phase, cooldown, remaining =
				ability:IsInAbilityPhase(), ability:GetCooldown(), ability:GetCooldownTimeRemaining()
			local now = Rules.OpenerCastNow(phase, cooldown, remaining)
			if not now then
				return false, 0, nil
			end
			return true, tonumber(ability:GetCastRange()) or 0, Rules.CastAgo(phase, cooldown, remaining)
		end)
		if ok and cast then
			return name, castRange, castAgo
		end
	end
	return nil, 0, nil
end

-- The last time an ally retreated, or nil (night 12-23 fix, items 7 and 24: TeamBoardRules.EscapeCast): now while in
-- retreat mode, the last retreat desire of 0.9 or more (hero_state.lua bot._retreatHighAt, every frame from the retreat
-- mode's final desire, so a duel leave's lift to 0.96 counts), the end of the last retreat in the mode history
-- (ability_item_usage_generic.lua bot._modeHist, the last 20 s), and the start of #330's duel leave (bot._duelHeld, when
-- that code is in the build).
local function LastRetreatAt(unit, now)
	local last = nil
	local function Later(t)
		if type(t) == "number" and (last == nil or t > last) then
			last = t
		end
	end
	if unit:GetActiveMode() == BOT_MODE_RETREAT then
		Later(now)
	end
	Later(unit._retreatHighAt)
	local hist = unit._modeHist
	if type(hist) == "table" then
		for i = #hist, 1, -1 do
			local entry = hist[i]
			if type(entry) == "table" and entry.mode == BOT_MODE_RETREAT then
				local after = hist[i + 1]
				Later(type(after) == "table" and after.t or now)
				break
			end
		end
	end
	local duel = unit._duelHeld
	if type(duel) == "table" and duel.verdict == "leave" then
		Later(duel.since or duel.at)
	end
	return last
end

-- Was an ally's listed opener cast an escape (TeamBoardRules.EscapeCast)? Decided per cast and kept for it on the unit
-- (bot._boardCastRead: the spell and its cast time), so a later read of the same cast in its window never turns it back
-- into an opener. Returns escape, castAgo (nil: unknown, the cast counts as now) and retreatAgo (nil: no retreat seen).
TeamBoard.CAST_SAME = 1
local function CastEscape(unit, spell, castAgo, now)
	local castAt = now - (castAgo or 0)
	local retreatAt = LastRetreatAt(unit, now)
	local escape = Rules.EscapeCast(castAt, retreatAt)
	local read = unit._boardCastRead
	if
		type(read) == "table"
		and read.spell == spell
		and math.abs((read.castAt or -math.huge) - castAt) <= TeamBoard.CAST_SAME
	then
		escape = escape or read.escape == true
	end
	unit._boardCastRead = { spell = spell, castAt = castAt, escape = escape }
	return escape, castAgo, retreatAt ~= nil and now - retreatAt or nil
end

-- The distance from a unit to the nearest enemy hero seen at the spot (nil: none seen).
local function NearestEnemyDist(unit, enemies)
	local best = nil
	for _, enemy in ipairs(enemies or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local d = GetUnitToUnitDistance(unit, enemy)
			if best == nil or d < best then
				best = d
			end
		end
	end
	return best
end

local function TowerRange(building)
	local range = building.GetAttackRange ~= nil and building:GetAttackRange() or 0
	return math.max(700, range) + 50
end

local function Need(enemies)
	local TeamGroup = Fu.TeamGroup
	if TeamGroup ~= nil and TeamGroup.FollowersNeeded ~= nil then
		return TeamGroup.FollowersNeeded(enemies, false)
	end
	return Rules.FollowersNeeded(enemies)
end

-- A bot's own wait spot: behind the tower, spread a little by its player id.
local function HoldSpot(bot, spotLoc, behind)
	local base = Fu.AdjustLocationWithOffsetTowardsFountain(spotLoc, behind)
	local angle = (bot:GetPlayerID() % 5) * 2 * math.pi / 5
	return Vector(base.x + 150 * math.cos(angle), base.y + 150 * math.sin(angle), base.z or 0)
end

-- Our alive heroes within HOLD_NEAR of their own hold point (behind the tower at spotLoc) but outside the spot count
-- (TeamBoardRules.HoldOut, game 242), and their power (TeamBoardRules.HeroPower, as the spot read counts a hero).
-- ReadSpot counts those on the far hold in (game 245 fix).
local function HoldOutCount(spotLoc, behind)
	local members = {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and member:IsAlive() then
			members[#members + 1] = {
				unit = member,
				towerDist = GetUnitToLocationDistance(member, spotLoc),
				holdDist = GetUnitToLocationDistance(member, HoldSpot(member, spotLoc, behind)),
			}
		end
	end
	local count = Rules.HoldOut(members)
	local power = 0
	if count > 0 then
		for _, entry in ipairs(members) do
			if Rules.HoldOut({ entry }) > 0 then
				local unit = entry.unit
				power = power
					+ Rules.HeroPower(
						unit:GetRawOffensivePower(),
						unit:GetAttackDamage(),
						unit:GetAttackSpeed(),
						Fu.GetHP(unit)
					)
			end
		end
	end
	return count, power
end

-- The inputs of a spot's call (TeamBoardRules.Step's s), read once per CALL_EVERY. The enemy count is the lane read's
-- (TeamBoardRules.SpotCount: the most of in sight, fog and forecast; game 213 fix), so the MIN_ENEMIES gate, the head
-- count (need) and the power read's unseen part all use it. The power read (game 216 fix) also counts the enemies that
-- may be there (FogCount's second count, powerEnemies) and divides by the team's deficit (TeamLead, Rules.Deficit).
-- Our heroes on the far hold count as present, with their power (game 245 fix, item 31): that spot is 1350-1650 from the
-- tower, so some of them wait outside PRESENT_RADIUS. Game 245 t=832, top T1: `state=hold why=power-behind far=power
-- present=3 need=3 power=even hold_out=1`, and with the fourth counted the read was "for", a ready-check. Always measured
-- at the far spot, so a ready-check does not lose them while they walk in. They are not ready (READY_REACH) and cannot
-- open. inGo: the spot's call is a go; it is kept on the heroes at the fight only.
local function ReadSpot(bot, building, enemies, now, tier, inGo)
	local spotLoc = building:GetLocation()
	local towerRange = TowerRange(building)
	local seen, seenPower, inTower, disabled = 0, 0, 0, 0
	for _, enemy in ipairs(enemies or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			seen = seen + 1
			-- A disable that landed (TeamBoardRules.OpenerCastGate on a read against us; night 12-23 fix).
			if enemy:IsStunned() or enemy:IsRooted() or enemy:IsHexed() or enemy:IsNightmared() then
				disabled = disabled + 1
			end
			seenPower = seenPower
				+ Rules.HeroPower(
					enemy:GetRawOffensivePower(),
					enemy:GetAttackDamage(),
					enemy:GetAttackSpeed(),
					Fu.GetHP(enemy)
				)
			if GetUnitToUnitDistance(enemy, building) <= towerRange then
				inTower = inTower + 1
			end
		end
	end
	local fog, forecast = LaneCounts(spotLoc)
	local fogFloor, may, leftHurt, knownPower, known = FogCount(spotLoc)
	fog = math.max(fog, fogFloor)
	local counted, src = Rules.SpotCount(seen, fog, forecast)
	local powerEnemies = math.max(counted, may)
	local nwPct, lvlLead = TeamLead(bot:GetTeam(), now)
	local deficit = Rules.Deficit(nwPct, lvlLead)
	local blind = 0
	local openerCast = nil
	local entries, allyPower = {}, 0
	local defendAt = Board(bot:GetTeam()).defendAt
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:IsAlive()
			and GetUnitToLocationDistance(member, spotLoc) <= Rules.PRESENT_RADIUS
		then
			local entry = TeamBoard.Readiness(member, spotLoc, bot, now)
			-- Fresh each read: the opener must be near the enemies and in the defend Think (TeamBoardRules.CanOpen).
			entry.enemyDist = NearestEnemyDist(member, enemies)
			entry.inDefend = now - (defendAt[entry.pid] or -math.huge) <= Rules.DEFEND_FRESH
			-- A bot with an opener spell that sees no enemy hero itself does not open (TeamBoardRules.CanOpen).
			entry.blind = entry.opener ~= nil and Blind(member, now) or false
			if entry.blind then
				blind = blind + 1
			end
			-- A retreating bot does not open (TeamBoardRules.Retreating, game 364 fix): its mode, or the retreat mode's hard
			-- or outnumbered leave hold, which are on in the frame before the mode changes.
			if entry.opener ~= nil then
				entry.retreating, entry.retreatSrc = Rules.Retreating(
					member:GetActiveMode() == BOT_MODE_RETREAT,
					member._hardRetreatUntil,
					member._outnumberedLeaveUntil,
					now
				)
			else
				entry.retreating, entry.retreatSrc = false, nil
			end
			-- Someone at the spot just went in with a listed opener (any mode; live game 236 fix). The caster nearest the
			-- enemies is kept, with its reach (nil: no enemy hero seen), limit and whether it was retreating (an escape
			-- spell, not an opener: game 237 t=1182 Puck's Orb, t=1325 Techies' Blast Off; since the night 12-23 fix also
			-- a retreat from 2 s before the cast on, CastEscape: game 242 t=1259 and t=1698 cast in the cast override's
			-- mode a second after a duel leave); Rules.OpenerCastGate decides whether the call follows it (game 237 fix:
			-- the reach was not read, the line printed opener_reach=-1).
			local spell, castRange, castAgo = OpenerCast(member)
			if spell ~= nil then
				local reach = entry.enemyDist
				local escape, ago, retreatAgo = CastEscape(member, spell, castAgo, now)
				if openerCast == nil or (reach or math.huge) < (openerCast.reach or math.huge) then
					openerCast = {
						name = entry.name,
						pid = entry.pid,
						unit = member,
						spell = spell,
						reach = reach,
						limit = Rules.CastReach(castRange),
						retreating = member:GetActiveMode() == BOT_MODE_RETREAT or escape,
						castAgo = ago,
						retreatAgo = retreatAgo,
					}
				end
			end
			entries[#entries + 1] = entry
			allyPower = allyPower + (entry.power or 0)
		end
	end
	local holdOut, holdOutPower = 0, 0
	if not inGo then
		holdOut, holdOutPower = HoldOutCount(spotLoc, TeamBoard.FAR_HOLD_BEHIND)
		allyPower = allyPower + holdOutPower
	end
	-- Our tower counts as Fu.WeAreStronger counts it: sqrt(damage * attack speed * 5).
	allyPower = allyPower + math.sqrt(math.max(0, building:GetAttackDamage() * building:GetAttackSpeed() * 5))
	local enemyPower = Rules.EnemyPower(seenPower, seen, powerEnemies, knownPower, known)
	local power, ratio, rawRatio = Rules.PowerTag(allyPower, enemyPower, seen, deficit)
	local present, ready, opener, caught, skipped, retreatSkips = Rules.Count(entries)
	return {
		entries = entries,
		skipped = skipped,
		retreatSkips = retreatSkips,
		enemies = counted,
		seen = seen,
		src = src,
		fog = fog,
		forecast = forecast,
		tier = tier,
		need = Need(counted),
		present = present + holdOut,
		holdOut = holdOut,
		ready = ready,
		opener = opener,
		caught = caught,
		power = power,
		ratio = ratio,
		rawRatio = rawRatio,
		deficit = deficit,
		nwPct = nwPct,
		lvlLead = lvlLead,
		powerEnemies = powerEnemies,
		leftHurt = leftHurt,
		known = known,
		blind = blind,
		ally = allyPower,
		enemy = enemyPower,
		-- What the read was before the last known power (enemy_sight= on the engage line).
		enemySight = Rules.EnemyPower(seenPower, seen, powerEnemies),
		towerHp = Fu.GetHP(building),
		inTower = inTower,
		disabled = disabled,
		openerCast = openerCast,
	}
end

local function LogCall(bot, spot, call, s, now, changed)
	-- The named opener's distance to the enemies and its allowed reach (TeamBoardRules.OpenReach), as read now (-1: no
	-- opener, or the read names another than the go's). A go that follows a cast prints the caster's reach and limit at
	-- the go (Rules.OpenerCastGate; game 237 fix).
	local opener, openerReach, openerLimit = s.opener, -1, -1
	if call.openerCast then
		openerReach = math.floor(call.openerReach or -1)
		openerLimit = math.floor(call.openerLimit or -1)
	elseif opener ~= nil and (call.opener == nil or opener.name == call.opener) then
		openerReach = math.floor(opener.enemyDist or opener.dist or -1)
		openerLimit = math.floor(Rules.OpenReach(opener))
	end
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s engage spot=%s state=%s why=%s ready=%d/%d opener=%s opener_reach=%d opener_limit=%d opener_skip=%d power=%s r=%.2f ally=%d enemy=%d enemies=%d seen=%d need=%d tower_hp=%.2f in_tower=%d caught=%s change=%s src=%s fog=%d forecast=%d tier=%d may=%d deficit=%.2f r_raw=%.2f nw_lead=%s lvl_lead=%s blind=%d cast=%s disabled=%d hold_out=%d left_hurt=%d known=%d enemy_sight=%d",
			now,
			ShortName(bot),
			spot,
			call.state,
			tostring(call.why),
			s.ready or 0,
			s.present or 0,
			call.opener or (s.opener ~= nil and s.opener.name) or "-",
			openerReach,
			openerLimit,
			s.skipped or 0,
			tostring(s.power),
			s.ratio or 0,
			math.floor(s.ally or 0),
			math.floor(s.enemy or 0),
			s.enemies or 0,
			s.seen or 0,
			s.need or 0,
			s.towerHp or -1,
			s.inTower or 0,
			tostring(s.caught == true),
			tostring(changed),
			tostring(s.src or "seen"),
			s.fog or 0,
			s.forecast or 0,
			s.tier or 0,
			s.powerEnemies or s.enemies or 0,
			s.deficit or 0,
			s.rawRatio or 0,
			s.nwPct ~= nil and string.format("%.2f", s.nwPct) or "-",
			s.lvlLead ~= nil and string.format("%.1f", s.lvlLead) or "-",
			s.blind or 0,
			s.openerCast ~= nil and (tostring(s.openerCast.name) .. ":" .. tostring(s.openerCast.spell)) or "-",
			s.disabled or 0,
			s.holdOut or 0,
			s.leftHurt or 0,
			s.known or 0,
			math.floor(s.enemySight or 0)
		)
	)
end

-- The count of a cached read with no call, redone each think from the same numbers without engine calls (the heroes in
-- sight in the list, LaneCounts' fog and forecast): game 216 fix, t=2112 and t=2183. The call was nil on the cached
-- read (fewer than MIN_ENEMIES half a second earlier), so the lane rules (#303) initiated (`lane-initiate
-- why=stronger` / `why=allies-grouped` with enemies=3) a second before the board's first line, a go at t=2113 and a
-- hold at t=2183.
local function EarlyCount(building, enemies)
	local seen = 0
	for _, enemy in ipairs(enemies or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			seen = seen + 1
		end
	end
	local fog, forecast = LaneCounts(building:GetLocation())
	return (Rules.SpotCount(seen, fog, forecast))
end

-- The far hold of a spot's call (TeamBoardRules.FarHold, kept through a dip in the count by FarKeep: night 12-23 fix,
-- item 14), worked out once per read so every defender there waits at the same spot: rec.far, rec.farWhy, rec.farKept;
-- rec.fullAt: the last read that kept enough of us near our T2 (FullNear), ended by a far read.
local function UpdateFar(rec, now)
	local call, s = rec.call, rec.inputs or {}
	if call == nil then
		rec.far, rec.farWhy, rec.farKept, rec.fullAt = false, nil, nil, nil
		return
	end
	local far, farWhy = Rules.FarHold(call.state, call.why, s, rec.fullAt, now)
	rec.far, rec.farWhy, rec.farKept = Rules.FarKeep(far, farWhy, call.state, s, rec.farKept, now)
	if rec.far then
		rec.fullAt = nil
	elseif rec.farWhy == "full" and s.power ~= "blind" then
		rec.fullAt = now
	end
end

-- How long a go's named opener (a CanOpen opener; not a cast one) has neither committed (bot._boardGoAt, LaneStep or
-- CommitAtSpot) nor cast (casting, its spell in the cast point or used) since the go: TeamBoardRules.Step drops the go at
-- OPENER_HELD_MAX (night 12-23 fix, item 11). 0 when it is not held, dead or unknown.
local function OpenerHeld(call, now)
	local unit = call.openerUnit
	if call.openerCast or unit == nil or call.goAt == nil or unit:IsNull() or not unit:IsAlive() then
		return 0
	end
	if unit._boardGoAt == call.goAt or unit:IsCastingAbility() then
		return 0
	end
	local ability = call.openerAbility
	if ability ~= nil and not ability:IsNull() and (ability:IsInAbilityPhase() or not ability:IsFullyCastable()) then
		return 0
	end
	return now - call.goAt
end

-- The spot's call record { spot, call, inputs }, refreshed at most every CALL_EVERY s; nil call while fewer than
-- MIN_ENEMIES enemy heroes are at the spot. tier: the tower's tier (Step's override reads it). With no call the count is
-- redone each think (EarlyCount), and a count of MIN_ENEMIES refreshes the read at once, so the call comes before the
-- lane rules can initiate: `[SHy-BOARD] t= <hero> early-call spot= state= why= enemies= cached=` (once per call made
-- this way; cached= the count of the read it replaced).
function TeamBoard.EngageCall(bot, spot, building, enemies, now, tier)
	now = now or DotaTime()
	local board = Board(bot:GetTeam())
	local rec = board.calls[spot]
	if rec == nil then
		rec = { spot = spot }
		board.calls[spot] = rec
	end
	rec.loc = building:GetLocation()
	local early = nil
	if rec.inputs ~= nil and now < (rec.refreshAt or -999) then
		if
			rec.call ~= nil
			or (rec.inputs.enemies or 0) >= Rules.MIN_ENEMIES
			or EarlyCount(building, enemies) < Rules.MIN_ENEMIES
		then
			return rec
		end
		early = rec.inputs.enemies or 0
	end
	rec.refreshAt = now + Rules.CALL_EVERY
	-- A call nobody refreshed for two latches (the fight there ended, everyone left) starts over.
	if rec.call ~= nil and now - (rec.readAt or now) > 2 * Rules.LATCH_SECONDS then
		rec.call = nil
	end
	rec.readAt = now
	local s = ReadSpot(bot, building, enemies, now, tier, rec.call ~= nil and rec.call.state == "go")
	rec.inputs = s
	if s.enemies < Rules.MIN_ENEMIES then
		-- Fewer than MIN_ENEMIES: the old lane rules decide, once the call's latch is over (an enemy at the edge of the
		-- spot does not flip the team between the call and each bot's own read).
		if rec.call ~= nil and now < rec.call.latchUntil then
			UpdateFar(rec, now)
			return rec
		end
		if rec.call ~= nil then
			LogCall(bot, spot, { state = "off", why = "small" }, s, now, true)
		end
		rec.call = nil
		UpdateFar(rec, now)
		return rec
	end
	local prevState = rec.call ~= nil and rec.call.state or nil
	if prevState == "go" then
		s.openerHeld = OpenerHeld(rec.call, now)
	end
	local call, changed = Rules.Step(rec.call, s, now)
	if changed and call.state == "go" then
		if call.openerCast and s.openerCast ~= nil then
			-- The caster (night 12-23 fix): its spell is cast, so only its unit (alive, where it stands) is read.
			call.openerUnit, call.openerAbility = s.openerCast.unit, nil
		elseif s.opener ~= nil and call.opener ~= nil then
			call.openerUnit, call.openerAbility = s.opener.unit, s.opener.openerAbility
		end
		-- Who was in reach at the go: their commit is a follower's; anyone else joins later.
		call.goPids = {}
		for _, entry in ipairs(s.entries or {}) do
			if (entry.dist or math.huge) <= Rules.READY_REACH then
				call.goPids[entry.pid] = true
			end
		end
	end
	rec.call = call
	-- Until when a go of this team is watched in every mode (TeamBoard.WatchGo; a cheap early out while none is live).
	if call.state == "go" and call.goAt ~= nil then
		board.goUntil = math.max(board.goUntil or -math.huge, call.goAt + Rules.WATCH_GO_SECONDS)
	end
	UpdateFar(rec, now)
	-- A cast the call did not follow (Rules.OpenerCastGate, game 237 fix): once per caster, spell and reason, or every
	-- LOG_EVERY s while it repeats (a cast stays readable for OPENER_CAST_WINDOW s, several reads).
	if s.openerCast ~= nil and prevState ~= "go" and call.why ~= "opener-cast" then
		local _, skipWhy = Rules.OpenerCastGate(s)
		local cast = s.openerCast
		local key = tostring(cast.name) .. ":" .. tostring(cast.spell) .. ":" .. tostring(skipWhy)
		if key ~= rec.castSkipKey or now >= (rec.castSkipAt or -999) then
			rec.castSkipKey, rec.castSkipAt = key, now + Rules.LOG_EVERY
			pcall(
				print,
				string.format(
					"[SHy-BOARD] t=%.0f %s opener-cast-skip spot=%s caster=%s spell=%s why=%s state=%s ready=%d/%d need=%d power=%s reach=%d limit=%d r=%.2f disabled=%d cast_ago=%.1f retreat_ago=%.1f",
					now,
					ShortName(bot),
					tostring(spot),
					tostring(cast.name),
					tostring(cast.spell),
					tostring(skipWhy),
					tostring(call.state),
					s.ready or 0,
					s.present or 0,
					s.need or 0,
					tostring(s.power),
					math.floor(cast.reach or -1),
					math.floor(cast.limit or -1),
					s.ratio or 0,
					s.disabled or 0,
					cast.castAgo or -1,
					cast.retreatAgo or -1
				)
			)
		end
	end
	-- A ready bot the call did not name the opener only because it was retreating (game 364 fix): once per hero and spot
	-- every LOG_EVERY s while it repeats.
	if s.retreatSkips ~= nil then
		rec.retreatSkipAt = rec.retreatSkipAt or {}
		for _, entry in ipairs(s.retreatSkips) do
			local key = entry.pid or entry.name
			if now >= (rec.retreatSkipAt[key] or -999) then
				rec.retreatSkipAt[key] = now + Rules.LOG_EVERY
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s opener-skip why=retreat src=%s lane=%s spot=%s state=%s call_why=%s opener=%s ready=%d/%d need=%d enemy_dist=%d hp=%.2f",
						now,
						tostring(entry.name),
						tostring(entry.retreatSrc),
						(string.gsub(tostring(spot), "%d+$", "")),
						tostring(spot),
						tostring(call.state),
						tostring(call.why),
						call.opener or (s.opener ~= nil and s.opener.name) or "-",
						s.ready or 0,
						s.present or 0,
						s.need or 0,
						math.floor(entry.enemyDist or -1),
						entry.hp or -1
					)
				)
			end
		end
	end
	if early ~= nil then
		pcall(
			print,
			string.format(
				"[SHy-BOARD] t=%.0f %s early-call spot=%s state=%s why=%s enemies=%d cached=%d",
				now,
				ShortName(bot),
				tostring(spot),
				tostring(call.state),
				tostring(call.why),
				s.enemies or 0,
				early
			)
		)
	end
	-- A hold <-> chip change prints only with the throttle (an enemy stepping in and out of the tower's range).
	local rankChange = changed and Rules.Rank(prevState) ~= Rules.Rank(call.state)
	if rankChange or prevState == nil or ((changed or call.state ~= "hold") and now >= (rec.logAt or -999)) then
		rec.logAt = now + Rules.LOG_EVERY
		LogCall(bot, spot, call, s, now, changed)
	end
	return rec
end

-- Reads a call without refreshing it, for hero files (#515: Primal Beast's Onslaught will wait for the call). A call
-- counts while a defender refreshed it in the last FRESH_SECONDS. Returns a plain table { spot, state, why, opener
-- (hero short name or nil), openerPid, ready, present, need, power, goAt } or nil.
TeamBoard.FRESH_SECONDS = 2
local function CallView(rec, now)
	local call = rec ~= nil and rec.call or nil
	if call == nil or now - (rec.readAt or -999) > TeamBoard.FRESH_SECONDS then
		return nil
	end
	local s = rec.inputs or {}
	return {
		spot = rec.spot,
		state = call.state,
		why = call.why,
		opener = call.opener or (s.opener ~= nil and s.opener.name) or nil,
		openerPid = call.openerPid or (s.opener ~= nil and s.opener.pid) or nil,
		ready = s.ready or 0,
		present = s.present or 0,
		need = s.need or 0,
		power = s.power,
		goAt = call.goAt,
	}
end

-- The call at a spot key ("top2", "mid1", ...) of a team, or nil.
function TeamBoard.CallAt(team, spot, now)
	return CallView(Board(team).calls[spot], now or DotaTime())
end

-- The live call whose tower is nearest to the unit, within radius (PRESENT_RADIUS), or nil: what a hero file asks
-- ("is my team's engage call here go, and am I its opener?").
function TeamBoard.CallNear(unit, radius, now)
	now = now or DotaTime()
	radius = radius or Rules.PRESENT_RADIUS
	local best, bestDist = nil, math.huge
	for _, rec in pairs(Board(unit:GetTeam()).calls) do
		if rec.loc ~= nil then
			local d = GetUnitToLocationDistance(unit, rec.loc)
			if d <= radius and d < bestDist then
				local view = CallView(rec, now)
				if view ~= nil then
					best, bestDist = view, d
				end
			end
		end
	end
	return best
end

-- The state of a fresh ready-check or go call within PRESENT_RADIUS of the unit (TeamBoardRules.SnipeHeld), or nil:
-- team roam asks it before a creep snipe. The state and the refresh time are read first, so the distance is asked only
-- while such a call is live (a few spots per team, no unit scan).
function TeamBoard.SnipeHeld(unit, now)
	now = now or DotaTime()
	for _, rec in pairs(Board(unit:GetTeam()).calls) do
		local call = rec.call
		if
			call ~= nil
			and rec.loc ~= nil
			and (call.state == "go" or call.state == "ready-check")
			and now - (rec.readAt or -999) <= TeamBoard.FRESH_SECONDS
			and Rules.SnipeHeld(
				call.state,
				rec.readAt,
				now,
				GetUnitToLocationDistance(unit, rec.loc),
				TeamBoard.FRESH_SECONDS
			)
		then
			return call.state
		end
	end
	return nil
end

-- Does the team's go at a spot key ("top1", ...) hold for the bot (TeamBoardRules.GoHolds; for a bot that committed to
-- it, without a refresh, night 12-23 fix)? defend.lua asks it before the defend forecast's pre-defend hold (#388), so a
-- go's step wins. A read only (no refresh: the defend Think it leads to refreshes the call). Returns true or false.
-- When it does not hold on a go call, `[SHy-BOARD] t= <hero> go-miss spot= why=latch|stale|reach dist= committed=
-- go_age= read_age=` (TeamBoardRules.GoMiss), once per go and reason per bot, only for a bot that committed to that go
-- or is within GO_MISS_NEAR past GO_REACH (game 213 item 12: the forecast holds after a go).
TeamBoard.GO_MISS_NEAR = 1000
local function LogGoMiss(bot, spot, rec, miss, dist, now)
	local call = rec.call
	local committed = bot._boardGoAt ~= nil and bot._boardGoAt == call.goAt
	if not committed and dist > Rules.GO_REACH + TeamBoard.GO_MISS_NEAR then
		return
	end
	local key = tostring(spot) .. ":" .. tostring(call.goAt) .. ":" .. miss
	if bot._boardMissKey == key then
		return
	end
	bot._boardMissKey = key
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s go-miss spot=%s why=%s dist=%d committed=%s go_age=%.1f read_age=%.1f",
			now,
			ShortName(bot),
			tostring(spot),
			miss,
			math.floor(dist),
			tostring(committed),
			now - (call.goAt or now),
			now - (rec.readAt or now)
		)
	)
end

-- A go that holds for the bot only because it committed to it (TeamBoardRules.GoKept, night 12-23 fix, item 12):
-- `[SHy-BOARD] t= <hero> go-kept spot= why=stale|latch-end dist= go_age= read_age=`, once per go and reason per bot.
local function LogGoKept(bot, spot, rec, why, dist, now)
	local call = rec.call
	local key = tostring(spot) .. ":" .. tostring(call.goAt) .. ":" .. why
	if bot._boardKeptKey == key then
		return
	end
	bot._boardKeptKey = key
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s go-kept spot=%s why=%s dist=%d go_age=%.1f read_age=%.1f",
			now,
			ShortName(bot),
			tostring(spot),
			why,
			math.floor(dist),
			now - (call.goAt or now),
			now - (rec.readAt or now)
		)
	)
end

function TeamBoard.GoHere(bot, spot, now)
	now = now or DotaTime()
	local rec = Board(bot:GetTeam()).calls[spot]
	if rec == nil or rec.call == nil or rec.loc == nil then
		return false
	end
	local dist = GetUnitToLocationDistance(bot, rec.loc)
	-- A bot that committed to this go keeps it without a refresh (the others fight from other modes: game 242 t=718).
	local committed = rec.call.goAt ~= nil and bot._boardGoAt == rec.call.goAt
	if Rules.GoHolds(rec.call, rec.readAt, now, dist, TeamBoard.FRESH_SECONDS, committed) then
		local kept = committed and Rules.GoKept(rec.call, rec.readAt, now, dist, TeamBoard.FRESH_SECONDS) or nil
		if kept ~= nil then
			LogGoKept(bot, spot, rec, kept, dist, now)
		end
		return true
	end
	local miss = Rules.GoMiss(rec.call, rec.readAt, now, dist, TeamBoard.FRESH_SECONDS, committed)
	if miss ~= nil then
		LogGoMiss(bot, spot, rec, miss, dist, now)
	end
	return false
end

-- The nearest attackable enemy hero (to the bot) within PRESENT_RADIUS of the spot.
local function NearestHero(bot, spotLoc, enemies)
	local best, bestDist = nil, math.huge
	for _, enemy in ipairs(enemies or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanBeAttacked(enemy)
			and GetUnitToLocationDistance(enemy, spotLoc) <= Rules.PRESENT_RADIUS
		then
			local d = GetUnitToUnitDistance(bot, enemy)
			if d < bestDist then
				best, bestDist = enemy, d
			end
		end
	end
	return best, bestDist
end

-- Is loc inside an enemy hero's attack range plus CHIP_BUFFER?
local function InReach(loc, enemies)
	for _, enemy in ipairs(enemies or {}) do
		if
			Fu.IsValidHero(enemy)
			and GetUnitToLocationDistance(enemy, loc) <= enemy:GetAttackRange() + TeamBoard.CHIP_BUFFER
		then
			return true
		end
	end
	return false
end

-- Hit this unit from outside every enemy hero's reach: from where the bot stands, or (not standOnly, and with
-- CHIP_MIN_RANGE of attack range) after a walk to a spot at its range on our side of the unit. Returns order, target, or
-- nil when neither place is safe.
local function ChipAt(bot, unit, enemies, standOnly)
	local range = bot:GetAttackRange()
	if GetUnitToUnitDistance(bot, unit) <= range + 50 and not InReach(bot:GetLocation(), enemies) then
		return "attack", unit
	end
	if standOnly or range < TeamBoard.CHIP_MIN_RANGE then
		return nil
	end
	local spot = Fu.Utils.GetOffsetLocationTowardsTargetLocation(unit:GetLocation(), Fu.GetTeamFountain(), range - 50)
	if InReach(spot, enemies) then
		return nil
	end
	return "move", spot
end

-- The wave part of the chip (maintainer, 2026-12-25: "not chipping to defend"), on a near hold when no hero can be
-- chipped: the enemy lane creep of lowest HP inside our tower's range. With the wave dead a T2 gets its backdoor
-- protection back (npc_abilities.txt backdoor_protection: radius 900, activation_time 15, regen_rate 90).
local function WaveChip(bot, building, enemies)
	local towerRange = TowerRange(building)
	local best = nil
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and GetUnitToUnitDistance(creep, building) <= towerRange
			and (best == nil or creep:GetHealth() < best:GetHealth())
		then
			best = creep
		end
	end
	if best == nil then
		return nil
	end
	return ChipAt(bot, best, enemies, false)
end

-- The chip: hit an enemy hero inside our tower's range from outside every enemy hero's reach (a melee bot holds).
-- standOnly (a far hold): only the chip from where the bot stands, no walk to a chip spot. Returns order, target, or nil.
local function ChipOrder(bot, building, enemies, standOnly)
	local towerRange = TowerRange(building)
	local best, bestDist = nil, math.huge
	for _, enemy in ipairs(enemies or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanBeAttacked(enemy)
			and GetUnitToUnitDistance(enemy, building) <= towerRange
		then
			local d = GetUnitToUnitDistance(bot, enemy)
			if d < bestDist then
				best, bestDist = enemy, d
			end
		end
	end
	if best == nil then
		return nil
	end
	return ChipAt(bot, best, enemies, standOnly)
end

-- after= counts from the go's own start (call.goAt: set when the call changes into go, kept by a re-latch); waited= from
-- the first time this bot read the go (in the defend Think, bot._boardGoSeenAt, or at its commit when it never read it
-- there). after - waited is the time before it first read the go (in another mode, live game 5037a70 t=872-875: Largo and
-- Puck in attack mode); waited= itself includes any time the bot spent in another mode after that read.
local function LogInitiate(bot, laneName, info, call, s, role, release, now)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s lane-initiate lane=%s tier=%d why=board role=%s release=%s after=%.1f waited=%.1f opener=%s enemies=%d ready=%d/%d power=%s r=%.2f",
			now,
			ShortName(bot),
			tostring(laneName),
			info.tier or 0,
			role,
			release,
			now - (call.goAt or now),
			now - (bot._boardGoSeenAt or now),
			call.opener or "-",
			s.enemies or 0,
			s.ready or 0,
			s.present or 0,
			tostring(s.power),
			s.ratio or 0
		)
	)
end

-- Is an ally bot already fighting an enemy hero at the spot from another mode (night 12-23 fix, item 3)? Attack mode
-- with an enemy hero within PRESENT_RADIUS of the spot as its attack target (or its target), or #330's duel take on one
-- (bot._duelHeld, when that code is in the build). Game 242 t=1029-1036: Bloodseeker and Techies fought Windrunner from
-- attack mode under the go (duel-take t=1033, Windrunner dead t=1035) and printed `role=follower after=6.8-7.3` when
-- they came back to the defend Think. Team roam counts like attack mode (TeamBoardRules.FightMode, PR #514 item 3: its
-- help-core step took followers 0.5-1 s after the go, games 388 and 410), but only on the hero it hits now
-- (GetAttackTarget): team roam's engage target (bot:SetTarget in mode_team_roam_generic.lua) is not cleared when the
-- mode ends, so it can name a hero the bot walks away from.
local function FightingAt(unit, spotLoc)
	local target = nil
	local duel = unit._duelHeld
	if type(duel) == "table" and duel.verdict == "take" then
		target = duel.target
	end
	local mode = unit:GetActiveMode()
	if not Fu.IsValidHero(target) and Rules.FightMode(mode) then
		target = unit:GetAttackTarget()
		if not Fu.IsValidHero(target) and mode == BOT_MODE_ATTACK then
			target = unit:GetTarget()
		end
	end
	return Fu.IsValidHero(target)
		and target:GetTeam() ~= unit:GetTeam()
		and GetUnitToLocationDistance(target, spotLoc) <= Rules.PRESENT_RADIUS
end

-- On the read that refreshed a go (night 12-23 fix, items 3 and 11): an ally bot at the spot that is in the go already,
-- without the defend Think, commits to it, with its own lane-initiate line printed by the bot that read: the caster of
-- an opener-cast go (`role=opener release=cast`: its cast opened the fight; game 242 t=1172 Puck printed
-- `role=follower opener=puck`), and a bot fighting an enemy hero at the spot from another mode (`release=fight`,
-- FightingAt). A committed bot keeps the go without a refresh (GoHere) and prints no late line when it comes back.
local function CommitAtSpot(rec, laneName, info, now, spotLoc)
	local call, s = rec.call, rec.inputs or {}
	for _, entry in ipairs(s.entries or {}) do
		local unit = entry.unit
		if
			not entry.human
			and unit ~= nil
			and not unit:IsNull()
			and unit:IsAlive()
			and unit._boardGoAt ~= call.goAt
		then
			local isOpener = call.openerPid ~= nil and entry.pid == call.openerPid
			local release = nil
			if isOpener and call.openerCast then
				release = "cast"
			elseif FightingAt(unit, spotLoc) then
				release = "fight"
			end
			if release ~= nil then
				unit._boardGoAt = call.goAt
				if unit._boardGoSeen ~= call.goAt then
					unit._boardGoSeen, unit._boardGoSeenAt = call.goAt, now
				end
				local role = "joiner"
				if isOpener then
					role = "opener"
				elseif call.goPids ~= nil and call.goPids[entry.pid] then
					role = "follower"
				end
				LogInitiate(unit, laneName, info, call, s, role, release, now)
			end
		end
	end
end

-- A hold / chip step's spot, per bot when the spot or its distance behind the tower changes, else at most every LOG_EVERY
-- s (a hold <-> chip flip each read, or a far reason that alternates with far=kept, does not print each time):
-- `[SHy-BOARD] t= <hero> hold-spot spot= state= why= order=hold|attack|move hold_behind= far=short|power|power-losing|
-- power-blind|override|read-losing|read-blind|kept|no chip=hero|wave|-|none|stand-only enemies= present= need= power=
-- hold_out= out_call= near=full|- r= tier=` (hold_behind=0 on a chip order, chip= then what it hits; near=full: enough of
-- us kept near our T2, FullNear, r= the power ratio; far=kept: a far hold kept through a dip in the count, FarKeep;
-- read-losing / read-blind: a losing or blind read against 3; hold_out= our heroes on the far hold outside
-- PRESENT_RADIUS, counted in present= and power= since the game 245 fix; out_call=<state>:<why>:<far|near>:<power> the
-- call this read makes on its own, without the latch or far=kept, TeamBoardRules.FreshCall, or - when hold_out=0).
local function LogHold(bot, spot, call, s, farWhy, behind, order, now, chipOn)
	local isChip = order == "attack" or order == "move"
	local full = farWhy == "full"
	local key = tostring(spot) .. ":" .. tostring(behind)
	if bot._boardHoldKey == key and now < (bot._boardHoldLogAt or -999) then
		return
	end
	bot._boardHoldKey, bot._boardHoldLogAt = key, now + Rules.LOG_EVERY
	local holdOut, outCall = s.holdOut or 0, "-"
	if holdOut > 0 then
		local outState, outWhy, outFar = Rules.FreshCall(s, now)
		outCall =
			table.concat({ tostring(outState), tostring(outWhy), outFar and "far" or "near", tostring(s.power) }, ":")
	end
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s hold-spot spot=%s state=%s why=%s order=%s hold_behind=%d far=%s chip=%s enemies=%d present=%d need=%d power=%s hold_out=%d out_call=%s near=%s r=%.2f tier=%d",
			now,
			ShortName(bot),
			tostring(spot),
			tostring(call.state),
			tostring(call.why),
			isChip and order or "hold",
			isChip and 0 or behind,
			full and "no" or farWhy or "no",
			isChip and tostring(chipOn or "-") or tostring(order),
			s.enemies or 0,
			s.present or 0,
			s.need or 0,
			tostring(s.power),
			holdOut,
			outCall,
			full and "full" or "-",
			s.ratio or 0,
			s.tier or 0
		)
	)
end

-- A go step with no enemy hero in sight at the spot (GoStep, game 314 t=2994: Io's think between the go's read and its
-- release saw no hero there and took the lane rules' wave-hold; the go went stale before its release, `go-miss
-- why=stale committed=false`, and it committed 3 s late): `[SHy-BOARD] t= <hero> go-no-hero spot= state=commit|wait
-- role=opener|follower|joiner release= dist= go_age= read_age=`, once per go and state per bot.
local function LogNoHero(bot, rec, laneName, info, state, role, release, spotLoc, now)
	local call = rec.call
	local key = tostring(call.goAt) .. ":" .. state
	if bot._boardNoHeroKey == key then
		return
	end
	bot._boardNoHeroKey = key
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s go-no-hero spot=%s%d state=%s role=%s release=%s dist=%d go_age=%.1f read_age=%.1f",
			now,
			ShortName(bot),
			tostring(laneName),
			info.tier or 0,
			state,
			role,
			tostring(release),
			math.floor(GetUnitToLocationDistance(bot, spotLoc)),
			now - (call.goAt or now),
			now - (rec.readAt or now)
		)
	)
end

-- The go's own step for a bot at its spot (LaneStep, and GoStep with no enemy hero in sight: noHero): on the think that
-- read the call the caster and the bots already fighting there commit (CommitAtSpot); the bot commits when its release
-- comes (TeamBoardRules.Release: once per go, the lane-initiate line) and fights the nearest hero at the spot or walks to
-- it, else waits at the opener's back. Returns true (the step is made).
local function GoBranch(bot, lane, laneName, spotLoc, rec, enemies, info, stepFn, now, noHero)
	local call, s = rec.call, rec.inputs or {}
	if rec.readAt == now then
		-- This think read the call: the caster and the bots already fighting at the spot commit (CommitAtSpot). An
		-- error costs only the commits (the go's own steps below still run) and prints once per game.
		local ok, err = pcall(CommitAtSpot, rec, laneName, info, now, spotLoc)
		if not ok and not TeamBoard.commitErrorPrinted then
			TeamBoard.commitErrorPrinted = true
			pcall(print, string.format("[SHy-BOARD] t=%.0f %s commit-error err=%s", now, ShortName(bot), tostring(err)))
		end
	end
	if bot._boardGoSeen ~= call.goAt then
		bot._boardGoSeen, bot._boardGoSeenAt = call.goAt, now
	end
	-- The go took the think from the defend forecast's hold (defend.lua sets info.boardOver): its own line, once per
	-- go per bot (DefendStep throttles per step name, and the plain why=board step may have printed this second).
	local goWhy, waitWhy = "board", "board-wait"
	if noHero then
		goWhy, waitWhy = "board-no-hero", "board-no-hero-wait"
	end
	if info.boardOver == "forecast" then
		goWhy, waitWhy = "board-over-forecast", "board-over-forecast"
		if bot._boardOverGoAt ~= call.goAt then
			bot._boardOverGoAt = call.goAt
			info.forceLog = true
		end
	end
	local isOpener = call.openerPid ~= nil and call.openerPid == bot:GetPlayerID()
	local openerCast, openerAlive = false, true
	local opener = call.openerUnit
	if not isOpener and opener ~= nil then
		openerAlive = not opener:IsNull() and opener:IsAlive()
		local ability = call.openerAbility
		openerCast = openerAlive
			and (
				opener:IsCastingAbility()
				or (
					ability ~= nil
					and not ability:IsNull()
					and (ability:IsInAbilityPhase() or not ability:IsFullyCastable())
				)
			)
	end
	local ok, release =
		Rules.Release(call, now, { isOpener = isOpener, openerCast = openerCast, openerAlive = openerAlive })
	local role = "joiner"
	if isOpener then
		role = "opener"
	elseif call.goPids ~= nil and call.goPids[bot:GetPlayerID()] then
		role = "follower"
	end
	if ok then
		if bot._boardGoAt ~= call.goAt then
			bot._boardGoAt = call.goAt
			LogInitiate(bot, laneName, info, call, s, role, release, now)
		end
		if noHero then
			LogNoHero(bot, rec, laneName, info, "commit", role, release, spotLoc, now)
		end
		local target = NearestHero(bot, spotLoc, enemies)
		if target ~= nil then
			stepFn(bot, lane, "lane-fight", goWhy, "attack", target, info)
		else
			stepFn(bot, lane, "lane-defend", goWhy, "move", spotLoc, info)
		end
		return true
	end
	-- Wait for the opener at its back, so the commit lands within about a second of its cast.
	local waitAt = HoldSpot(bot, spotLoc, TeamBoard.HOLD_BEHIND)
	if opener ~= nil and openerAlive then
		waitAt = Fu.AdjustLocationWithOffsetTowardsFountain(opener:GetLocation(), 300)
	end
	if noHero then
		LogNoHero(bot, rec, laneName, info, "wait", role, release, spotLoc, now)
	end
	stepFn(bot, lane, "lane-hold", waitWhy, "move", waitAt, info)
	return true
end

-- The defend Think's step at a T1 / T2 with enemy heroes at it, by the team's engage call. stepFn is defend.lua's
-- DefendStep(bot, lane, step, why, order, target, info). Returns true when it gave the order; false when there is no
-- call (fewer than MIN_ENEMIES enemy heroes there, or a human's defend order is on), so the old lane rules decide.
function TeamBoard.LaneStep(bot, lane, laneName, building, enemies, info, stepFn)
	if bot._defendWhy == "order" or not Fu.IsValidBuilding(building) then
		return false
	end
	local now = DotaTime()
	local spotLoc = building:GetLocation()
	local spot = tostring(laneName) .. tostring(info.tier or 0)
	-- The defender writes its own readiness first (cached within the second) and stamps that it runs the defend Think.
	TeamBoard.Readiness(bot, spotLoc, bot, now)
	Board(bot:GetTeam()).defendAt[bot:GetPlayerID()] = now
	local rec = TeamBoard.EngageCall(bot, spot, building, enemies, now, info.tier)
	local call, s = rec.call, rec.inputs
	if call == nil then
		return false
	end
	local state = call.state
	if state == "go" then
		return GoBranch(bot, lane, laneName, spotLoc, rec, enemies, info, stepFn, now, false)
	end
	-- The far hold (TeamBoardRules.FarHold: 4+ enemies, too few of us or a hold for power; a losing or blind read against
	-- 3; kept through a dip in the count, FarKeep) keeps only a chip the bot can make where it stands; it does not walk
	-- in to chip (live game 213 t=1002: Huskar's chip walk, then Rupture). Worked out at the spot's read (UpdateFar). A
	-- near hold chips a hero in the tower's range, else the wave there.
	local far, farWhy = rec.far, rec.farWhy
	if far == nil then
		far, farWhy = Rules.FarHold(state, call.why, s)
	end
	local behind = far and TeamBoard.FAR_HOLD_BEHIND or TeamBoard.HOLD_BEHIND
	-- The team holds here instead of fighting, for hold_poke.lua (#380): a waiting hero may use its area spells then, also
	-- when as many of us as of them stand here.
	bot._boardHoldAt = (state == "hold" or state == "chip") and now or nil
	local chip = "-"
	if (s.inTower or 0) > 0 then
		local order, target = ChipOrder(bot, building, enemies, far)
		if order ~= nil then
			LogHold(bot, spot, call, s, farWhy, behind, order, now, "hero")
			stepFn(bot, lane, "lane-chip", "board-" .. state, order, target, info)
			return true
		end
		chip = far and "stand-only" or "none"
	end
	if not far then
		local order, target = WaveChip(bot, building, enemies)
		if order ~= nil then
			LogHold(bot, spot, call, s, farWhy, behind, order, now, "wave")
			stepFn(bot, lane, "lane-chip", "board-wave", order, target, info)
			return true
		end
	end
	LogHold(bot, spot, call, s, farWhy, behind, chip, now)
	-- A move, not an attack-move: an attack-move would walk the waiting bot into the first hero that passes.
	stepFn(bot, lane, "lane-hold", "board-" .. state, "move", HoldSpot(bot, spotLoc, behind), info)
	return true
end

-- The go's step for a defender not yet committed to it, with no enemy hero in sight at the spot (defend.lua
-- LaneDefendThink, before its no-hero lane rules): while the team's fresh go at this T1 / T2 holds for the bot (GoHere),
-- it takes the go's step (GoBranch: wait at the opener's back, commit on its release) instead of the wave-hold or the
-- creeps, so a ready follower commits on time and does not lose the go to the lane rules (game 314 t=2994-2997, item 3:
-- Io wave-hold, go-miss why=stale committed=false, committed 3 s late at release=cast waited=2.8). A committed bot is
-- left to the lane rules as before (no hero within 1600 of the tower: the creeps there, not a walk to it). A read only:
-- the call is not refreshed (no hero in sight to read). Returns true when it made the step. Per think: a string concat
-- and one table lookup; the building check and one distance only while the spot has a go the bot has not committed to.
function TeamBoard.GoStep(bot, lane, laneName, building, info, stepFn)
	if bot._defendWhy == "order" or (info.tier or 0) > 2 then
		return false
	end
	local spot = tostring(laneName) .. tostring(info.tier or 0)
	local rec = Board(bot:GetTeam()).calls[spot]
	if rec == nil or rec.call == nil or rec.call.state ~= "go" or bot._boardGoAt == rec.call.goAt then
		return false
	end
	if not Fu.IsValidBuilding(building) then
		return false
	end
	local now = DotaTime()
	if not TeamBoard.GoHere(bot, spot, now) then
		return false
	end
	return GoBranch(bot, lane, laneName, building:GetLocation(), rec, {}, info, stepFn, now, true)
end

-- A follower still out of the go GO_AWAY_AFTER s after it (WatchGo): where it is, once per go per bot.
-- `[SHy-BOARD] t= <hero> go-away spot= role=follower mode= go_age= seen= dist= disabled= duel= target= hp= read_age=`
-- (mode= its active mode, seen= whether it read the go in the defend Think, disabled= Fu.CanNotUseAction, duel= its
-- duel verdict or -, target= its attack target or -). PR #514 items 3 and 60: 388 t=1288-1291 Kunkka read the go, then
-- printed nothing until his late commit, and no line said which mode had him.
local function LogGoAway(bot, spot, rec, now)
	local call = rec.call
	local key = tostring(spot) .. ":" .. tostring(call.goAt)
	if bot._boardAwayKey == key then
		return
	end
	bot._boardAwayKey = key
	local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
	local duel = bot._duelHeld
	local target = bot:GetAttackTarget()
	pcall(
		print,
		string.format(
			"[SHy-BOARD] t=%.0f %s go-away spot=%s role=follower mode=%s go_age=%.1f seen=%s dist=%d disabled=%s duel=%s target=%s hp=%.2f read_age=%.1f",
			now,
			ShortName(bot),
			tostring(spot),
			RoamStats.ModeName(bot:GetActiveMode()),
			now - call.goAt,
			tostring(bot._boardGoSeen == call.goAt),
			math.floor(GetUnitToLocationDistance(bot, rec.loc)),
			tostring(Fu.CanNotUseAction(bot) == true),
			type(duel) == "table" and tostring(duel.verdict) or "-",
			target ~= nil and not target:IsNull() and ShortName(target) or "-",
			Fu.GetHP(bot),
			now - (rec.readAt or now)
		)
	)
end

-- Every tick, for every bot, in any mode (ability_item_usage_generic.lua ItemUsageThink, PR #514 items 3 and 60): a bot
-- that a live go counts on (TeamBoardRules.GoWatch: a follower, or one that read the go) and that fights an enemy hero
-- at the spot from another mode (FightingAt: attack or team roam on a hero there, a duel take) commits to the go at once,
-- with its lane-initiate line `release=mode-fight`. Before, only a read of the call committed it (CommitAtSpot,
-- `release=fight`), and only a bot in the defend Think with heroes at the tower reads it: in games 376-432 the
-- followers fought from attack mode or team roam 0.5-1 s after the go (casts, `help-core-keep`, `duel-take`) while
-- nobody read the call (`go-miss why=stale`), and their lines came 1.6-9.4 s after the go. A follower still out of it
-- GO_AWAY_AFTER s after the go prints go-away. Cost while no go of the team is live: a table read and a compare.
function TeamBoard.WatchGo(bot, now)
	local board = boards[bot:GetTeam()]
	if board == nil or board.goUntil == nil then
		return
	end
	now = now or DotaTime()
	if now > board.goUntil or not bot:IsAlive() then
		return
	end
	local pid = bot:GetPlayerID()
	for spot, rec in pairs(board.calls) do
		local call = rec.call
		if call ~= nil and call.state == "go" and rec.loc ~= nil then
			local follower = call.goPids ~= nil and call.goPids[pid] == true
			if Rules.GoWatch(call.goAt, bot._boardGoAt, follower, bot._boardGoSeen, now) then
				local isOpener = call.openerPid ~= nil and call.openerPid == pid
				if FightingAt(bot, rec.loc) then
					bot._boardGoAt = call.goAt
					if bot._boardGoSeen ~= call.goAt then
						bot._boardGoSeen, bot._boardGoSeenAt = call.goAt, now
					end
					local role = "joiner"
					if isOpener then
						role = "opener"
					elseif follower then
						role = "follower"
					end
					local s = rec.inputs or {}
					LogInitiate(bot, string.sub(spot, 1, -2), { tier = s.tier }, call, s, role, "mode-fight", now)
				elseif not isOpener and Rules.GoAway(call.goAt, now, follower) then
					LogGoAway(bot, spot, rec, now)
				end
			end
		end
	end
end

return TeamBoard
