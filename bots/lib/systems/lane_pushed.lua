-- Laning: a core leaves a lane pushed into the enemy tower (#140, maintainer, live game 180: "lane pushed too far should
-- pull core out of lane, like support would pull a camp. being too far off side will make them vulnerable"). The rules
-- are in lane_pushed_rules.lua (tests/test_lane_pushed_rules.lua). Called from the laning Think (before its last hits,
-- harass and wait spot) and GetDesireRaw (the hold), both wrapped in mode_laning_generic.lua.
--   [SHy-LANE] t= <hero> pushed-out front-to-T1= act=camp|back camp=x,y type= why= camp-why=   once per change of act or
--   camp; camp-why: for act=back, why the nearest camp did not pass (<why>:<x,y>:<dist>; why: empty | claimed | far |
--   enemy | ally | level | armor | hp | lane-type | lane-far | lane-wave; "none": no camp known; "score": none scored)
--   [SHy-LANE] t= <hero> pushed-in why=front-back|creeps-out|wave-near|enemy-wave|phase|tower|core front-to-T1=
--   creeps= (enemy creeps outside their tower in reach) out= (within WAVE_NEAR of our front)
--   [SHy-LANE] t= <hero> pushed-rune rune= kind=up|spawn eta= dist=   (lane_pushed_rune.lua) once per rune
--   pushed-out why=under-tower|under-tower-mid (game 185: only with our front in their tower's range and nothing to hit
--   outside it; mid only while their tower hits our creeps)
--   #140 (no flip at an edge, lane_pushed_rules.lua): pushed-in carries outFor= (seconds out);
--   [SHy-LANE] t= <hero> pushed-skip why=enemy-wave|re-out-wait front-to-T1= enemyWave= inAgo=   an outing the old rule
--   would have started, at most every 5 s per bot;
--   [SHy-LANE] t= <hero> pushed-hold act=camp|back camp= why=<the held camp's reason> age=   the held act kept over this
--   think's pick, once per hold
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_pushed_rules")
local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local DangerRules = require(GetScriptDirectory() .. "/lib/systems/lane_danger_rules")
local PushedRune = require(GetScriptDirectory() .. "/lib/systems/lane_pushed_rune")

local X = {}

local T1_BY_LANE = { [LANE_TOP] = TOWER_TOP_1, [LANE_MID] = TOWER_MID_1, [LANE_BOT] = TOWER_BOT_1 }
-- A camp reached with no neutral in sight is skipped this long (cleared or not spawned).
local EMPTY_SKIP = 60
local ARRIVE = 500
local NEUTRAL_RADIUS = 800

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function Log(fmt, ...)
	pcall(print, string.format(fmt, ...))
end

local function XY(loc)
	return loc ~= nil and string.format("%.0f,%.0f", loc.x, loc.y) or "-"
end

local function LaneT1(team, lane)
	local id = T1_BY_LANE[lane]
	if id == nil then
		return nil
	end
	local tower = GetTower(team, id)
	if tower ~= nil and tower:IsAlive() then
		return tower
	end
	return nil
end

local function CampKey(camp)
	local loc = camp ~= nil and camp.cattr ~= nil and camp.cattr.location or nil
	return loc ~= nil and XY(loc) or "none"
end

-- The bot's own laning phase (#352: until a T1 of its lane falls, at most 15:00); the clock (to 10:00, 8:00 in turbo)
-- only when the bot has no flag yet, as before #352.
local function LanePhase(bot)
	local now = DotaTime()
	if now <= 0 then
		return false
	end
	if bot.isInLanePhase ~= nil then
		return bot.isInLanePhase == true
	end
	local laneEnd = Fu.IsModeTurbo() and FarmRules.LANE_PHASE_END_TURBO or FarmRules.LANE_PHASE_END
	return now < laneEnd
end

-- The nearest enemy lane creep to a location (nil: none).
local function NearestEnemyCreepTo(loc)
	local best = nil
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if Fu.IsValid(creep) and string.find(creep:GetUnitName() or "", "npc_dota_creep_", 1, true) then
			local d = Fu.GetLocationToLocationDistance(creep:GetLocation(), loc)
			if best == nil or d < best then
				best = d
			end
		end
	end
	return best
end

-- Enemy lane creeps on our side of their T1 and outside its range (Rules.CreepOutside): inReach within the bot's attack
-- range + Rules.REACH_PAD, near within Rules.WAVE_NEAR of our lane front.
-- out (#140): already out, so a creep must be clearly outside (Rules.CreepOutside / ReachPad / WaveNear).
local function CreepsOutside(bot, enemyT1, front, out)
	local base = Fu.GetTeamFountain()
	if enemyT1 == nil or base == nil then
		return 0, 0
	end
	local t1Loc = enemyT1:GetLocation()
	local t1ToBase = Fu.GetLocationToLocationDistance(t1Loc, base)
	local reach = bot:GetAttackRange() + Rules.ReachPad(out)
	local nearRadius = Rules.WaveNear(out)
	local inReach, near = 0, 0
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if
			Fu.IsValid(creep)
			and creep:IsAlive()
			and string.find(creep:GetUnitName() or "", "npc_dota_creep_", 1, true)
		then
			local loc = creep:GetLocation()
			if
				Rules.CreepOutside({
					toEnemyT1 = Fu.GetLocationToLocationDistance(loc, t1Loc),
					toOurBase = Fu.GetLocationToLocationDistance(loc, base),
					t1ToOurBase = t1ToBase,
				}, out)
			then
				if GetUnitToLocationDistance(bot, loc) <= reach then
					inReach = inReach + 1
				end
				if front ~= nil and Fu.GetLocationToLocationDistance(loc, front) <= nearRadius then
					near = near + 1
				end
			end
		end
	end
	return inReach, near
end

-- Their T1 is hitting one of our lane creeps.
local function TowerHittingOurCreep(enemyT1)
	if enemyT1 == nil then
		return false
	end
	local target = enemyT1:GetAttackTarget()
	return target ~= nil
		and Fu.IsValid(target)
		and target:GetTeam() == GetTeam()
		and not target:IsHero()
		and string.find(target:GetUnitName() or "", "creep", 1, true) ~= nil
end

-- A last hit the bot can take where it stands: an enemy lane creep in range + 100 that one hit kills, not by their tower.
-- Live game 188 (maintainer: "no waiting spot in dangerous area"): only a creep in reach without a walk (attack range +
-- SWING_PAD) and outside the tower's danger zone (its reach + PAD) pulls the bot off the back spot; before, any creep
-- 750 from the tower within range + 100 did, and the laning Think then walked him in (t=459, 213 from the Dire mid T1).
local function LastHitReady(bot, enemyT1)
	local damage = bot:GetAttackDamage()
	local safeDist = 750
	if enemyT1 ~= nil then
		safeDist = LaneTowerRules.Reach(nil, enemyT1:GetBoundingRadius(), bot:GetBoundingRadius()) + DangerRules.PAD
	end
	for _, creep in pairs(bot:GetNearbyLaneCreeps(bot:GetAttackRange() + DangerRules.SWING_PAD, true) or {}) do
		if
			Fu.IsValid(creep)
			and creep:GetHealth() <= damage
			and (enemyT1 == nil or GetUnitToUnitDistance(creep, enemyT1) > safeDist)
		then
			return true
		end
	end
	return false
end

local function EnemyHeroSeenNear(loc, radius)
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			if
				seen ~= nil
				and seen.location ~= nil
				and (seen.time_since_seen or 99) < 3
				and Fu.GetLocationToLocationDistance(seen.location, loc) <= radius
			then
				return true
			end
		end
	end
	return false
end

-- Every camp on the map once per team (GetNeutralSpawners), wrapped like the farm's camp table ({ idx, cattr }). The
-- outing does not read Fu.Role.availableCampTable: the farm mode fills it on a minute mark only once its own desire gets
-- that far, and fills it for the level of whichever bot refreshed it.
local allCamps = nil
local function AllCamps()
	if allCamps == nil or #allCamps == 0 then
		allCamps = {}
		for _, spawner in pairs(GetNeutralSpawners() or {}) do
			if spawner ~= nil and spawner.location ~= nil then
				local camp = { idx = spawner.idx, cattr = spawner }
				if not Fu.Site.IsCampBehindEnemyGates(camp) then
					allCamps[#allCamps + 1] = camp
				end
			end
		end
	end
	return allCamps
end

-- The camp for the outing: the best by FarmRules.CampScore among the camps that pass here (not reached empty a moment
-- ago, not pulled or stacked by an ally, near the bot or our T1's rim, not an enemy camp with an enemy hero by it, no
-- farming ally nearer) and FarmRules.CampAllowed's laning-phase limits read at that distance. Returns camp, info and,
-- when none passes, why for the nearest camp ("<why>:<x,y>:<dist>"; "none": no camp known), and why the camp held last
-- think (state.campKey) did not pass (nil: it passed, or none was held).
local function PickCamp(bot, state, backSpot)
	local now = DotaTime()
	local Pull = require(GetScriptDirectory() .. "/lib/systems/lane_pull")
	local camps, gateDist = {}, {}
	local nearestWhy, nearestDist = nil, math.huge
	local heldWhy = nil
	for _, camp in ipairs(AllCamps()) do
		local loc = camp.cattr.location
		local dist = Rules.CampDist(
			GetUnitToLocationDistance(bot, loc),
			backSpot ~= nil and Fu.GetLocationToLocationDistance(backSpot, loc) or nil
		)
		local why = nil
		if now - (state.empty[CampKey(camp)] or -999) < EMPTY_SKIP then
			why = "empty"
		elseif Pull.IsCampClaimed ~= nil and Pull.IsCampClaimed(loc, bot) then
			why = "claimed"
		else
			local enemySide = Fu.Site.IsEnemyCamp(camp)
			local ok, okWhy = Rules.CampOk({
				dist = dist,
				enemySide = enemySide,
				enemyNear = enemySide and EnemyHeroSeenNear(loc, Rules.ENEMY_CAMP_CLEAR),
			})
			if not ok then
				why = okWhy
			elseif not Fu.Site.IsTheClosestOne(bot, loc) then
				why = "ally"
			else
				local allowed, allowedWhy = Fu.Site.CampAllowed(bot, camp, 0, dist, Rules.CAMP_DIST)
				if not allowed then
					why = allowedWhy
				end
			end
		end
		if why ~= nil and state.campKey ~= nil and CampKey(camp) == state.campKey then
			heldWhy = why
		end
		if why == nil then
			camps[#camps + 1] = camp
			gateDist[camp] = dist
		elseif dist < nearestDist then
			nearestWhy, nearestDist = string.format("%s:%s:%d", why, XY(loc), math.floor(dist)), dist
		end
	end
	if #camps == 0 then
		return nil, nil, nearestWhy or "none", heldWhy
	end
	-- laneCreeps 0: our own pushed wave next to the bot is why it leaves, not a reason to stay.
	local camp, info = Fu.Site.GetBestNeutralCamp(bot, camps, CampKey, state.campKey, 0, function(c)
		return gateDist[c]
	end, Rules.CAMP_DIST)
	return camp, info, camp == nil and "score" or nil, heldWhy
end

local function LogOut(bot, state, frontToT1, info, campWhy)
	local key = state.act .. ":" .. tostring(state.campKey)
	if key == state.logKey then
		return
	end
	state.logKey = key
	Log(
		"[SHy-LANE] t=%.0f %s pushed-out front-to-T1=%d act=%s camp=%s type=%s why=%s camp-why=%s",
		DotaTime(),
		HeroName(bot),
		math.floor(frontToT1),
		state.act,
		tostring(state.campKey or "-"),
		info ~= nil and tostring(info.type) or "-",
		state.why or "pushed",
		campWhy or "-"
	)
end

-- The laning desire while out (GetDesireRaw wrapper).
function X.Desire(bot, desire)
	local state = bot._lanePushed
	if state == nil or DotaTime() - (state.seenAt or -999) > 2 then
		return desire
	end
	-- On the way to a rune (lane_pushed_rune.lua): no hold, so the rune mode or Valve's item mode can take it.
	if state.act == "rune" then
		return desire
	end
	return Rules.HoldDesire(true, desire)
end

-- Returns true when it gave the bot its order this think (the laning Think returns).
function X.Think(bot, lane)
	local now = DotaTime()
	local state = bot._lanePushed
	local enemyT1 = LaneT1(GetOpposingTeam(), lane)
	local ourT1 = LaneT1(GetTeam(), lane)
	local frontToT1 = nil
	local front = nil
	if enemyT1 ~= nil then
		local ok, loc = pcall(GetLaneFrontLocation, GetTeam(), lane, 0)
		if ok and loc ~= nil then
			front = loc
			frontToT1 = GetUnitToLocationDistance(enemyT1, loc)
		end
	end
	local mid = lane == LANE_MID
	local creepsInReach, creepsOut = 0, 0
	if frontToT1 ~= nil and frontToT1 <= Rules.RETURN_DIST then
		creepsInReach, creepsOut = CreepsOutside(bot, enemyT1, front, state ~= nil)
	end
	local inAgo = bot._lanePushedInAt ~= nil and now - bot._lanePushedInAt or nil
	local enemyWaveToOurT1 = ourT1 ~= nil and NearestEnemyCreepTo(ourT1:GetLocation()) or nil
	local act, why = Rules.Decide({
		core = Fu.GetPosition(bot) <= 3,
		lanePhase = LanePhase(bot),
		frontToT1 = frontToT1,
		out = state ~= nil,
		enemyWaveToOurT1 = enemyWaveToOurT1,
		lastHit = state == nil and LastHitReady(bot, enemyT1),
		creepsInReach = creepsInReach,
		creepsOut = creepsOut,
		mid = mid,
		towerHitting = mid and TowerHittingOurCreep(enemyT1),
		inAgo = inAgo,
	})
	if act ~= "out" then
		if act == "in" then
			Log(
				"[SHy-LANE] t=%.0f %s pushed-in why=%s front-to-T1=%s creeps=%d out=%d outFor=%.1f",
				now,
				HeroName(bot),
				why,
				frontToT1 ~= nil and tostring(math.floor(frontToT1)) or "-",
				creepsInReach,
				creepsOut,
				state ~= nil and now - (state.since or now) or 0
			)
			bot._lanePushed = nil
			bot._lanePushedInAt = now
		elseif (why == "enemy-wave" or why == "re-out-wait") and now >= (bot._lanePushedSkipLogAt or -999) then
			bot._lanePushedSkipLogAt = now + 5
			Log(
				"[SHy-LANE] t=%.0f %s pushed-skip why=%s front-to-T1=%s enemyWave=%s inAgo=%s",
				now,
				HeroName(bot),
				why,
				frontToT1 ~= nil and tostring(math.floor(frontToT1)) or "-",
				tostring(enemyWaveToOurT1 ~= nil and math.floor(enemyWaveToOurT1) or "-"),
				inAgo ~= nil and string.format("%.1f", inAgo) or "-"
			)
		end
		return false
	end
	if state == nil then
		state = { empty = {}, since = now }
		bot._lanePushed = state
	end
	state.seenAt = now
	-- A last hit next to the bot goes first (laning takes it); the outing stays.
	if LastHitReady(bot, enemyT1) then
		return false
	end
	-- The wait at our T1's rim (also where a camp's distance is read from, Rules.CampDist). Mid: our side of the meeting
	-- point, Rules.MID_BACK behind our lane front (game 185).
	local backSpot = ourT1 ~= nil
			and Fu.GetXUnitsTowardsLocation2(ourT1:GetLocation(), front or bot:GetLocation(), Rules.BACK_RIM)
		or nil
	if mid then
		local okMid, midSpot = pcall(GetLaneFrontLocation, GetTeam(), lane, -Rules.MID_BACK)
		if okMid and midSpot ~= nil then
			backSpot = midSpot
		end
	end
	-- Live game 188 (maintainer, 7:40: "he could have go back or take runes instead"): a rune up near, or a power rune
	-- spot that spawns soon, goes before a camp or the back spot. lane_pushed_rune.lua; [SHy-LANE] pushed-rune.
	local okRune, runeSpot = pcall(PushedRune.Think, bot, EnemyHeroSeenNear)
	if okRune and runeSpot then
		state.act, state.campKey, state.hold = "rune", nil, nil
		return true
	end
	local camp, info, campWhy, heldWhy = PickCamp(bot, state, backSpot)
	-- #140 (game 253 Life Stealer): the camp or the wait of the last think stays until this think's pick has disagreed for
	-- Rules.ACT_HOLD seconds in a row (Rules.ActStep).
	local pick = camp ~= nil and "camp" or "back"
	state.hold = state.hold or {}
	if state.hold.act == "camp" and state.camp == nil then
		state.hold.act = nil
	end
	local prevAct = state.hold.act
	local useAct, held = Rules.ActStep(state.hold, now, pick, heldWhy)
	if held then
		local holdKey = useAct .. ":" .. tostring(state.campKey) .. ":" .. tostring(heldWhy)
		if holdKey ~= state.holdLogKey then
			state.holdLogKey = holdKey
			Log(
				"[SHy-LANE] t=%.0f %s pushed-hold act=%s camp=%s why=%s age=%.1f",
				now,
				HeroName(bot),
				useAct,
				tostring(state.campKey or "-"),
				useAct == "camp" and tostring(heldWhy) or ("camp:" .. CampKey(camp)),
				now - (state.hold.disagreeAt or now)
			)
		end
		if useAct == "camp" then
			camp, info = state.camp, nil
		else
			camp = nil
		end
	elseif useAct ~= prevAct then
		-- The act changed: the next hold logs again (a flicker of the same hold logs once).
		state.holdLogKey = nil
	end
	if camp ~= nil then
		state.act, state.campKey, state.why, state.camp = "camp", CampKey(camp), why, camp
		LogOut(bot, state, frontToT1, info)
		local loc = camp.cattr.location
		if GetUnitToLocationDistance(bot, loc) <= ARRIVE then
			local target, targetHp = nil, math.huge
			for _, creep in pairs(bot:GetNearbyNeutralCreeps(NEUTRAL_RADIUS) or {}) do
				if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and creep:GetHealth() < targetHp then
					target, targetHp = creep, creep:GetHealth()
				end
			end
			if target == nil then
				-- Cleared or not spawned: skip it a while and pick again next think.
				state.empty[state.campKey] = now
				state.campKey, state.camp = nil, nil
				return true
			end
			if bot:GetAttackTarget() ~= target then
				bot:Action_AttackUnit(target, true)
			end
			return true
		end
		bot:Action_MoveToLocation(loc)
		return true
	end
	-- No camp passes: wait at our T1's rim on the lane until the wave comes back.
	state.act, state.campKey, state.why, state.camp = "back", nil, why, nil
	LogOut(bot, state, frontToT1, nil, campWhy)
	if backSpot == nil then
		return false
	end
	local spot = backSpot
	if GetUnitToLocationDistance(bot, spot) > 150 then
		bot:Action_MoveToLocation(spot)
	end
	return true
end

return X
