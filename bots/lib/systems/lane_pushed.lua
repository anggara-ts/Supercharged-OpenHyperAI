-- Laning: a core leaves a lane pushed into the enemy tower (#140, maintainer, live game 180: "lane pushed too far should
-- pull core out of lane, like support would pull a camp. being too far off side will make them vulnerable"). The rules
-- are in lane_pushed_rules.lua (tests/test_lane_pushed_rules.lua). Called from the laning Think (before its last hits,
-- harass and wait spot) and GetDesireRaw (the hold), both wrapped in mode_laning_generic.lua.
--   [SHy-LANE] t= <hero> pushed-out front-to-T1= act=camp|back camp=x,y type= why=   once per change of act or camp
--   [SHy-LANE] t= <hero> pushed-in why=wave-back|enemy-wave|phase|tower|core front-to-T1=
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_pushed_rules")
local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")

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

local function LanePhase()
	local laneEnd = Fu.IsModeTurbo() and FarmRules.LANE_PHASE_END_TURBO or FarmRules.LANE_PHASE_END
	local now = DotaTime()
	return now > 0 and now < laneEnd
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

-- A last hit the bot can take where it stands: an enemy lane creep in range + 100 that one hit kills, not by their tower.
local function LastHitReady(bot, enemyT1)
	local damage = bot:GetAttackDamage()
	for _, creep in pairs(bot:GetNearbyLaneCreeps(bot:GetAttackRange() + 100, true) or {}) do
		if
			Fu.IsValid(creep)
			and creep:GetHealth() <= damage
			and (enemyT1 == nil or GetUnitToUnitDistance(creep, enemyT1) > 750)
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

-- The camp for the outing: the best by FarmRules.CampScore among the camps Rules.CampOk lets through (near, not an
-- enemy camp with an enemy hero by it), within FarmRules.CampAllowed's laning-phase limits; nil when none passes.
local function PickCamp(bot, state)
	local now = DotaTime()
	local camps = {}
	for _, camp in ipairs(Fu.Role and Fu.Role["availableCampTable"] or {}) do
		local loc = camp ~= nil and camp.cattr ~= nil and camp.cattr.location or nil
		if loc ~= nil and now - (state.empty[CampKey(camp)] or -999) >= EMPTY_SKIP then
			local enemySide = Fu.Site.IsEnemyCamp(camp)
			local ok = Rules.CampOk({
				dist = GetUnitToLocationDistance(bot, loc),
				enemySide = enemySide,
				enemyNear = enemySide and EnemyHeroSeenNear(loc, Rules.ENEMY_CAMP_CLEAR),
			})
			if ok then
				camps[#camps + 1] = camp
			end
		end
	end
	if #camps == 0 then
		return nil, nil
	end
	-- laneCreeps 0: our own pushed wave next to the bot is why it leaves, not a reason to stay.
	return Fu.Site.GetBestNeutralCamp(bot, camps, CampKey, state.campKey, 0)
end

local function LogOut(bot, state, frontToT1, info)
	local key = state.act .. ":" .. tostring(state.campKey)
	if key == state.logKey then
		return
	end
	state.logKey = key
	Log(
		"[SHy-LANE] t=%.0f %s pushed-out front-to-T1=%d act=%s camp=%s type=%s why=%s",
		DotaTime(),
		HeroName(bot),
		math.floor(frontToT1),
		state.act,
		tostring(state.campKey or "-"),
		info ~= nil and tostring(info.type) or "-",
		state.why or "pushed"
	)
end

-- The laning desire while out (GetDesireRaw wrapper).
function X.Desire(bot, desire)
	local state = bot._lanePushed
	if state == nil or DotaTime() - (state.seenAt or -999) > 2 then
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
	local act, why = Rules.Decide({
		core = Fu.GetPosition(bot) <= 3,
		lanePhase = LanePhase(),
		frontToT1 = frontToT1,
		out = state ~= nil,
		enemyWaveToOurT1 = ourT1 ~= nil and NearestEnemyCreepTo(ourT1:GetLocation()) or nil,
		lastHit = state == nil and LastHitReady(bot, enemyT1),
	})
	if act ~= "out" then
		if act == "in" then
			Log(
				"[SHy-LANE] t=%.0f %s pushed-in why=%s front-to-T1=%s",
				now,
				HeroName(bot),
				why,
				frontToT1 ~= nil and tostring(math.floor(frontToT1)) or "-"
			)
			bot._lanePushed = nil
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
	local camp, info = PickCamp(bot, state)
	if camp ~= nil then
		state.act, state.campKey, state.why = "camp", CampKey(camp), why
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
				state.campKey = nil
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
	state.act, state.campKey, state.why = "back", nil, why
	LogOut(bot, state, frontToT1, nil)
	if ourT1 == nil then
		return false
	end
	local spot = Fu.GetXUnitsTowardsLocation2(ourT1:GetLocation(), front or bot:GetLocation(), Rules.BACK_RIM)
	if GetUnitToLocationDistance(bot, spot) > 150 then
		bot:Action_MoveToLocation(spot)
	end
	return true
end

return X
