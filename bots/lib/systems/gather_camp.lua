-- Shared Think-side camp clear while a wait holds (#229, game 108; same idea as push
-- GatherAct's camp step on the open team-decisions branch). Call Pick + Think from a waiting
-- mode without raising farm desire. Bot fields _gatherCampPick / _gatherCampEmpty are shared
-- so a later Push.GatherCamp can reuse the empty marks.
local GatherCamp = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")
local getLocationToLocationDistance = Utils.GetLocationToLocationDistance

GatherCamp.RADIUS = GatherCampRules.RADIUS

-- Nearest safe camp within GatherCampRules.RADIUS of spot. Ours or covered by our wave
-- (FarmRules.EnemyCampCovered), not ancient, no enemy hero seen within 1600 in the last 5s,
-- not found empty in EMPTY_TTL. Cached PICK_CACHE seconds per bot. Returns { key=, location= } or nil.
-- pit (optional, #404): a camp within RADIUS of the pit also counts, and none beyond GROUP_RING of it
-- (GatherCampRules.CampInReach), so the farmer stays in the Roshan group.
function GatherCamp.Pick(bot, spot, pit)
	local now = DotaTime()
	local pick = bot._gatherCampPick
	if pick ~= nil and now - pick.at < GatherCampRules.PICK_CACHE and now >= pick.at then
		return pick.camp
	end
	local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	local Lane = require(GetScriptDirectory() .. "/lib/dota/index").Lane
	local enemyAncient = GetAncient(GetOpposingTeam())
	bot._gatherCampEmpty = bot._gatherCampEmpty or {}
	local best, bestDist = nil, math.huge
	for _, spawner in pairs(spot ~= nil and GetNeutralSpawners() or {}) do
		local location = spawner ~= nil and spawner.location or nil
		local dist = location ~= nil and getLocationToLocationDistance(location, spot) or math.huge
		local key = location ~= nil and string.format("%.0f,%.0f", location.x, location.y) or ""
		local pitDist = (location ~= nil and pit ~= nil) and getLocationToLocationDistance(location, pit) or nil
		if
			location ~= nil
			and dist < bestDist
			and GatherCampRules.CampInReach(dist, pitDist)
			and now >= (bot._gatherCampEmpty[key] or -999)
			and not Fu.Site.IsAncientCamp(spawner)
			and #(Fu.GetLastSeenEnemiesNearLoc(location, 1600) or {}) == 0
		then
			local allowed = not Fu.Site.IsEnemyCamp(spawner)
			if not allowed and enemyAncient ~= nil then
				local campLane, laneDist = nil, math.huge
				for _, candidate in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
					local along = GetAmountAlongLane(candidate, location)
					if along ~= nil and along.distance < laneDist then
						campLane, laneDist = candidate, along.distance
					end
				end
				if campLane ~= nil then
					local ancientLocation = enemyAncient:GetLocation()
					allowed = FarmRules.EnemyCampCovered(
						getLocationToLocationDistance(GetLaneFrontLocation(GetTeam(), campLane, 0), ancientLocation),
						getLocationToLocationDistance(location, ancientLocation)
					)
				end
			end
			if allowed then
				best, bestDist = { key = key, location = location }, dist
			end
		end
	end
	bot._gatherCampPick = { at = now, camp = best }
	return best
end

-- Walk to the camp and hit its weakest neutral; false (and the camp marked empty for EMPTY_TTL)
-- when nothing is left there.
function GatherCamp.Think(bot, camp)
	local location = camp.location
	if GetUnitToLocationDistance(bot, location) > 600 then
		bot:Action_MoveToLocation(location)
		return true
	end
	local target = nil
	for _, creep in ipairs(bot:GetNearbyNeutralCreeps(1000) or {}) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and not Fu.IsRoshan(creep)
			and not Fu.IsTormentor(creep)
			and GetUnitToLocationDistance(creep, location) <= 800
			and (target == nil or creep:GetHealth() < target:GetHealth())
		then
			target = creep
		end
	end
	if target ~= nil then
		bot:Action_AttackUnit(target, true)
		return true
	end
	bot._gatherCampEmpty = bot._gatherCampEmpty or {}
	bot._gatherCampEmpty[camp.key] = DotaTime() + GatherCampRules.EMPTY_TTL
	bot._gatherCampPick = nil
	return false
end

-- True when this bot already has a camp pick in cache (so ShouldClear treats it as alreadyClearing). Only a recent
-- pick counts (#404): Pick runs every think while a camp is cleared, so an older one was left by an earlier wait
-- and must not divert a bot that is still walking to the group.
function GatherCamp.AlreadyClearing(bot)
	local pick = bot._gatherCampPick
	local now = DotaTime()
	return pick ~= nil and pick.camp ~= nil and now >= pick.at and now - pick.at <= GatherCampRules.PICK_CACHE + 1
end

return GatherCamp
