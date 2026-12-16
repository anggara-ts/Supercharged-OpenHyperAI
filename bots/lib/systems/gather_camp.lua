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
-- (FarmRules.EnemyCampCovered), not ancient, no enemy hero seen within 1600 in the last 5s (GetLastSeenEnemiesNearLoc
-- is bounded to 5s), not found empty since the last neutral spawn (GatherCampRules.MarkedEmpty) unless an ally is
-- clearing it right now. Cached PICK_CACHE seconds per bot and spot. Returns { key=, location= } or nil, and, when
-- nil, why: { key=, campDist=, pitDist=, reject=, emptyLeft= } for the nearest camp in reach (else the nearest one).
-- pit (optional, #404): a camp within RADIUS of the pit also counts, and none beyond CAMP_PIT_MAX of it
-- (GatherCampRules.CampInReach), so the farmer stays in the Roshan group.
function GatherCamp.Pick(bot, spot, pit)
	local now = DotaTime()
	local pick = bot._gatherCampPick
	-- The cache is per spot: the pre-defend wait (DefendForecast) picks around another spot with the same fields.
	if
		pick ~= nil
		and now - pick.at < GatherCampRules.PICK_CACHE
		and now >= pick.at
		and (pick.pit == nil) == (pit == nil)
		and (pick.spot == nil or spot == nil or getLocationToLocationDistance(pick.spot, spot) < 300)
	then
		return pick.camp, pick.why
	end
	local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	local Lane = require(GetScriptDirectory() .. "/lib/dota/index").Lane
	local enemyAncient = GetAncient(GetOpposingTeam())
	bot._gatherCampEmpty = bot._gatherCampEmpty or {}
	-- Camps an ally is clearing now (its fresh pick, and it stands at the camp): they have creeps (#404, game 131 27:31:
	-- Huskar and Dazzle cleared camp 3392,-1408 while Templar Assassin, 800 from it, logged no-camp).
	local allyClearing = {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally ~= bot and ally:IsAlive() and GatherCamp.AlreadyClearing(ally) then
			local allyCamp = ally._gatherCampPick.camp
			if allyCamp.location ~= nil and GetUnitToLocationDistance(ally, allyCamp.location) <= 800 then
				allyClearing[allyCamp.key] = true
			end
		end
	end
	local function enemyCamp(spawner, location)
		if not Fu.Site.IsEnemyCamp(spawner) then
			return false
		end
		if enemyAncient == nil then
			return true
		end
		local campLane, laneDist = nil, math.huge
		for _, candidate in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
			local along = GetAmountAlongLane(candidate, location)
			if along ~= nil and along.distance < laneDist then
				campLane, laneDist = candidate, along.distance
			end
		end
		if campLane == nil then
			return true
		end
		local ancientLocation = enemyAncient:GetLocation()
		return not FarmRules.EnemyCampCovered(
			getLocationToLocationDistance(GetLaneFrontLocation(GetTeam(), campLane, 0), ancientLocation),
			getLocationToLocationDistance(location, ancientLocation)
		)
	end
	local best, bestDist = nil, math.huge
	local nearest, nearestInReach = nil, nil
	for _, spawner in pairs(spot ~= nil and GetNeutralSpawners() or {}) do
		local location = spawner ~= nil and spawner.location or nil
		if location ~= nil then
			local dist = getLocationToLocationDistance(location, spot)
			if dist < bestDist then
				local key = string.format("%.0f,%.0f", location.x, location.y)
				local pitDist = pit ~= nil and getLocationToLocationDistance(location, pit) or nil
				local reject, emptyLeft = GatherCampRules.CampReject({
					spotDist = dist,
					pitDist = pitDist,
					ancient = Fu.Site.IsAncientCamp(spawner),
					emptyMark = bot._gatherCampEmpty[key],
					now = now,
					allyClearing = allyClearing[key] == true,
					enemySeen = function()
						return #(Fu.GetLastSeenEnemiesNearLoc(location, 1600) or {}) > 0
					end,
					enemyCamp = function()
						return enemyCamp(spawner, location)
					end,
				})
				if reject == nil then
					best, bestDist = { key = key, location = location }, dist
				elseif best == nil then
					local why =
						{ key = key, campDist = dist, pitDist = pitDist, reject = reject, emptyLeft = emptyLeft }
					if nearest == nil or dist < nearest.campDist then
						nearest = why
					end
					if
						reject ~= "ring"
						and reject ~= "reach"
						and (nearestInReach == nil or dist < nearestInReach.campDist)
					then
						nearestInReach = why
					end
				end
			end
		end
	end
	local why = nil
	if best == nil then
		why = nearestInReach or nearest or { reject = "none" }
	end
	bot._gatherCampPick = { at = now, camp = best, why = why, spot = spot, pit = pit }
	return best, why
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
