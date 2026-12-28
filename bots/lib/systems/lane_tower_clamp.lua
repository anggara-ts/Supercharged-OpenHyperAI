-- Laning: keep the wait spots out of the enemy tower's reach and off their side of it (#71, live games 179 and 180).
-- The rules and the evidence are in lane_tower_clamp_rules.lua (tests/test_lane_tower_clamp_rules.lua).
-- mode_laning_generic.lua passes its lane-front wait spots through M.Clamp.
-- [SHy-LANE] t= <hero> tower-clamp spot=x,y from=x,y towerDist= why=range|recent-hit side=front|past   at most every
-- 3 s per bot.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_clamp_rules")

local M = {}

local LOG_GAP = 3

-- The lane's enemy towers, outermost first (built on first use: the constants are engine globals).
local laneTowers = nil
local function LaneTowerIds(lane)
	if laneTowers == nil then
		laneTowers = {
			[LANE_TOP] = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
			[LANE_MID] = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
			[LANE_BOT] = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
		}
	end
	return laneTowers[lane]
end

-- The lane nearest a location (within 1200), or nil.
local function NearestLane(loc)
	local best, bestDist = nil, 1200
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local ok, along = pcall(GetAmountAlongLane, lane, loc)
		if ok and along ~= nil and along.distance ~= nil and along.distance < bestDist then
			best, bestDist = lane, along.distance
		end
	end
	return best
end

-- The outermost alive enemy tower of the spot's lane; the bot's nearest enemy tower when the spot is on no lane.
local function EnemyTower(bot, spot)
	local lane = NearestLane(spot)
	local ids = lane ~= nil and LaneTowerIds(lane) or nil
	if ids ~= nil then
		for _, id in ipairs(ids) do
			local tower = GetTower(GetOpposingTeam(), id)
			if Fu.IsValidBuilding(tower) and tower:IsAlive() then
				return tower, lane
			end
		end
		return nil
	end
	local towers = bot:GetNearbyTowers(1600, true) or {}
	if Fu.IsValidBuilding(towers[1]) then
		return towers[1], nil
	end
	return nil
end

-- The clamped point per tower and distance (towers do not move; the table is shared by the team's bots).
local laneBackCache = {}

-- Our-side lane point `need` from the tower, or nil (no lane near the tower, or the lane ends first).
local function OurSidePoint(towerLoc, lane, need, fountain)
	lane = lane or NearestLane(towerLoc)
	if lane == nil then
		return nil
	end
	local key = string.format("%d,%d,%d,%d", math.floor(towerLoc.x), math.floor(towerLoc.y), lane, need)
	local cached = laneBackCache[key]
	if cached ~= nil then
		return cached.x, cached.y
	end
	local ok, along = pcall(GetAmountAlongLane, lane, towerLoc)
	if not ok or along == nil or along.amount == nil then
		return nil
	end
	local amount = along.amount
	local lower = GetLocationAlongLane(lane, math.max(0, amount - 0.05))
	local upper = GetLocationAlongLane(lane, math.min(1, amount + 0.05))
	local sign = Rules.OurSign(
		Fu.GetLocationToLocationDistance(lower, fountain),
		Fu.GetLocationToLocationDistance(upper, fountain)
	)
	local x, y = Rules.LaneBack(towerLoc, amount, sign, need, function(at)
		return GetLocationAlongLane(lane, at)
	end)
	if x == nil then
		return nil
	end
	laneBackCache[key] = { x = x, y = y }
	return x, y
end

-- The spot to use instead of `spot` (a Vector), or `spot` itself.
function M.Clamp(bot, spot)
	if spot == nil then
		return spot
	end
	local tower, lane = EnemyTower(bot, spot)
	if tower == nil then
		return spot
	end
	local towerLoc = tower:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local side = Rules.Side(
		Fu.GetLocationToLocationDistance(towerLoc, fountain),
		Fu.GetLocationToLocationDistance(spot, fountain)
	)
	local recentHit = bot:WasRecentlyDamagedByTower(Rules.RECENT_SECS)
	local target = tower:GetAttackTarget()
	local towerOnCreep = Fu.IsValid(target) and target:IsCreep()
	local holders = 0
	if towerOnCreep then
		for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
			if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= Rules.TOWER_RANGE then
				holders = holders + 1
			end
		end
	end
	local dist = Fu.GetLocationToLocationDistance(towerLoc, spot)
	local need, why = Rules.Need(dist, recentHit, holders, towerOnCreep, side)
	if need == nil then
		return spot
	end
	local x, y = OurSidePoint(towerLoc, lane, need, fountain)
	if x == nil then
		-- No lane point: out along the tower -> spot line for a spot in front, toward our fountain for one past it.
		x, y = Rules.PullBack(towerLoc, side == "past" and fountain or spot, need, fountain)
	end
	local clamped = Vector(x, y, spot.z or 0)
	local now = DotaTime()
	if (bot._towerClampLogAt or -100) + LOG_GAP <= now then
		bot._towerClampLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s tower-clamp spot=%d,%d from=%d,%d towerDist=%d why=%s side=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				math.floor(x),
				math.floor(y),
				math.floor(spot.x),
				math.floor(spot.y),
				math.floor(dist),
				why,
				side
			)
		)
	end
	return clamped
end

return M
