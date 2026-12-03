-- Lane observer spots and enemy pushes (#15, game 101): Spirit Breaker planted a lane observer at the bottom lane front,
-- beyond our tower, into the enemy group pushing it (t=2033) and died two seconds later (t=2035). A lane spot beyond
-- our tower is skipped while an enemy hero was seen near it in the last few seconds; one behind our tower stays.
local LaneWardRules = {}

-- An enemy hero seen within this range of the spot, this recently, makes it a push (observer vision is 1600).
LaneWardRules.RADIUS = 1600
LaneWardRules.WINDOW = 5

local function Dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Pure. spot, base: { x, y } (base: our Ancient). towers: our living towers { x, y }. True when the spot is farther
-- from our base than the living tower nearest to it, that is, in front of it (no tower left: always).
function LaneWardRules.BeyondOurTower(spot, base, towers)
	local nearest, nearestDist = nil, math.huge
	for _, tower in ipairs(towers or {}) do
		local dist = Dist(spot, tower)
		if dist < nearestDist then
			nearest, nearestDist = tower, dist
		end
	end
	if nearest == nil then
		return true
	end
	return Dist(spot, base) > Dist(nearest, base)
end

-- Pure. sightings: { x, y, ago, name } of enemy heroes. Returns the nearest sighting within RADIUS of the spot in the
-- last WINDOW seconds and its distance, or nil.
function LaneWardRules.RecentEnemyNear(spot, sightings)
	local best, bestDist = nil, math.huge
	for _, seen in ipairs(sightings or {}) do
		if seen.ago <= LaneWardRules.WINDOW then
			local dist = Dist(spot, seen)
			if dist <= LaneWardRules.RADIUS and dist < bestDist then
				best, bestDist = seen, dist
			end
		end
	end
	return best, best ~= nil and bestDist or nil
end

-- Pure. True when a lane observer spot should be skipped: beyond our tower, with an enemy hero seen near it.
function LaneWardRules.SkipPushedSpot(spot, base, towers, sightings)
	if not LaneWardRules.BeyondOurTower(spot, base, towers) then
		return false
	end
	return LaneWardRules.RecentEnemyNear(spot, sightings) ~= nil
end

local TOWER_IDS = {
	TOWER_TOP_1,
	TOWER_TOP_2,
	TOWER_TOP_3,
	TOWER_MID_1,
	TOWER_MID_2,
	TOWER_MID_3,
	TOWER_BOT_1,
	TOWER_BOT_2,
	TOWER_BOT_3,
	TOWER_BASE_1,
	TOWER_BASE_2,
}

local function OurTowers()
	local towers = {}
	for _, id in ipairs(TOWER_IDS) do
		local tower = id ~= nil and GetTower(GetTeam(), id) or nil
		if tower ~= nil and tower:IsAlive() then
			local loc = tower:GetLocation()
			towers[#towers + 1] = { x = loc.x, y = loc.y }
		end
	end
	return towers
end

local function EnemySightings()
	local sightings = {}
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil and seen.time_since_seen ~= nil then
				sightings[#sightings + 1] = {
					x = seen.location.x,
					y = seen.location.y,
					ago = seen.time_since_seen,
					name = GetSelectedHeroName(pid),
				}
			end
		end
	end
	return sightings
end

-- Drops the lane spots an enemy push is standing on from an observer spot list. Other spots pass untouched.
-- [SHy-WARD] t= <hero> lane-obs skip-push at=x,y enemy= dist= ago= (once per spot per 5 s per bot)
function LaneWardRules.DropPushedLaneSpots(bot, spots)
	if bot == nil or type(spots) ~= "table" then
		return spots
	end
	local hasLane = false
	for _, spot in ipairs(spots) do
		hasLane = hasLane or (spot ~= nil and spot.role == "lane")
	end
	if not hasLane then
		return spots
	end
	local ancient = GetAncient(GetTeam())
	if ancient == nil then
		return spots
	end
	local baseLoc = ancient:GetLocation()
	local base = { x = baseLoc.x, y = baseLoc.y }
	local towers, sightings = OurTowers(), EnemySightings()
	local out = {}
	for _, spot in ipairs(spots) do
		local loc = spot ~= nil and spot.location or nil
		local at = loc ~= nil and { x = loc.x, y = loc.y } or nil
		if
			spot ~= nil
			and spot.role == "lane"
			and at ~= nil
			and LaneWardRules.SkipPushedSpot(at, base, towers, sightings)
		then
			bot._laneSkipLog = bot._laneSkipLog or {}
			if DotaTime() - (bot._laneSkipLog[spot] or -999) >= 5 then
				bot._laneSkipLog[spot] = DotaTime()
				local seen, dist = LaneWardRules.RecentEnemyNear(at, sightings)
				pcall(
					print,
					string.format(
						"[SHy-WARD] t=%.0f %s lane-obs skip-push at=%.0f,%.0f enemy=%s dist=%.0f ago=%.1f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						at.x,
						at.y,
						(string.gsub(tostring(seen and seen.name or "?"), "npc_dota_hero_", "")),
						dist or -1,
						seen and seen.ago or -1
					)
				)
			end
		else
			out[#out + 1] = spot
		end
	end
	return out
end

return LaneWardRules
