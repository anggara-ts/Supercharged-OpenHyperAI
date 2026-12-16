-- Laning: keep the wait spots out of the enemy tower's reach (#71, live game 179). The rules and the evidence are in
-- lane_tower_clamp_rules.lua (tests/test_lane_tower_clamp_rules.lua). mode_laning_generic.lua passes its wait spot and
-- its short-range creep-wait spot through M.Clamp.
-- [SHy-LANE] t= <hero> tower-clamp spot=x,y from=x,y towerDist= why=range|recent-hit   at most every 3 s per bot.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_clamp_rules")

local M = {}

local LOG_GAP = 3

-- The spot to use instead of `spot` (a Vector), or `spot` itself.
function M.Clamp(bot, spot)
	if spot == nil then
		return spot
	end
	local towers = bot:GetNearbyTowers(1600, true) or {}
	local tower = towers[1]
	if not Fu.IsValidBuilding(tower) then
		return spot
	end
	local towerLoc = tower:GetLocation()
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
	local need, why = Rules.Need(dist, recentHit, holders, towerOnCreep)
	if need == nil then
		return spot
	end
	local x, y = Rules.PullBack(towerLoc, spot, need, Fu.GetTeamFountain())
	local clamped = Vector(x, y, spot.z or 0)
	local now = DotaTime()
	if (bot._towerClampLogAt or -100) + LOG_GAP <= now then
		bot._towerClampLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s tower-clamp spot=%d,%d from=%d,%d towerDist=%d why=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				math.floor(x),
				math.floor(y),
				math.floor(spot.x),
				math.floor(spot.y),
				math.floor(dist),
				why
			)
		)
	end
	return clamped
end

return M
