-- Shared bot system: ward.
local Ward = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
-- Eye cliffs pinged in the current map. Ground point under the cliff, used after that lane's T1 falls.
local UBER_WALK = 7000
local OBS_GAP = 1500
local UberWardSpots = {
	{ location = Vector(1015, 3593, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "uber", side = "dire" },
	{ location = Vector(4612, 767, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "uber", side = "dire" },
	{ location = Vector(-1287, -4329, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "uber", side = "radiant" },
	{ location = Vector(-4348, -1008, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "uber", side = "radiant" },
}
local RoshSpots = {
	{ location = Vector(-3379, 743, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "contest", side = "radiant" },
	{
		location = Vector(1230, -3082, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "contest",
		side = "radiant",
	},
	{ location = Vector(-1700, 2728, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "contest", side = "dire" },
	{ location = Vector(2588, -1248, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "contest", side = "dire" },
}
local HuntSpots = {
	{ location = Vector(-1921, 4464, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "hunt", side = "dire" },
	{ location = Vector(3796, -622, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "hunt", side = "dire" },
	{ location = Vector(36, -3778, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "hunt", side = "radiant" },
	{ location = Vector(-4876, 624, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "hunt", side = "radiant" },
}
-- Lotus pools and twin gates. Same contest rules as Roshan: after 6:00, still blocked behind a living tier-1.
local GateSpots = {
	{
		location = Vector(-7421, 4238, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "contest",
		side = "radiant",
		deep = true,
	},
	{
		location = Vector(7309, -4419, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "contest",
		side = "dire",
		deep = true,
	},
	{
		location = Vector(-6244, 7147, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "contest",
		side = "radiant",
		deep = true,
	},
	{
		location = Vector(6206, -6958, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "contest",
		side = "dire",
		deep = true,
	},
}
local radiantEarlyWardSpots = {
	-- Radiant mid: the user's safe spots, pinged in game 022 (2026-11-16), on Radiant's side of the
	-- river so the support does not cross it. Replace the Dire bank of the top rune (-627, 850),
	-- where Mirana was killed walking back (game 020 and 021), and (-245, -996). safe = true lets
	-- them through the "early wards go on the enemy side" filter.
	[1] = {
		location = Vector(-1386, -171, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "radiant",
		safe = true,
	},
	[2] = {
		location = Vector(-303, -1001, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "radiant",
		safe = true,
	},
	[3] = {
		location = Vector(-882, -1000, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "radiant",
		safe = true,
	},
	[4] = {
		location = Vector(6113, -3427, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "dire",
	},
	[5] = {
		location = Vector(5308, -4362, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "radiant",
	},
}
local direEarlyWardSpots = {
	-- Dire mid: the user's safe spots, pinged in game 022 (2026-11-16): (-501, 696), (12, 257) and
	-- (632, -281), on Dire's side of the river. Replace the Radiant bank of the bottom rune
	-- (44, -1232; it planted, but across the river) and (-627, 850). safe = true lets them through
	-- the "early wards go on the enemy side" filter.
	[1] = {
		location = Vector(-501, 696, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "dire",
		safe = true,
	},
	[2] = {
		location = Vector(12, 257, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "dire",
		safe = true,
	},
	[3] = {
		location = Vector(632, -281, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "dire",
		safe = true,
	},
	[4] = {
		location = Vector(-5305, 4281, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "dire",
	},
	[5] = {
		location = Vector(-5862, 3476, 0),
		plant_time_obs = 0,
		plant_time_sentry = 0,
		role = "early",
		side = "radiant",
	},
}
function Ward.GetEarlyGameWardSpots()
	return GetTeam() == TEAM_RADIANT and radiantEarlyWardSpots or direEarlyWardSpots
end
function Ward.GetGameStartWardSpots()
	return Ward.GetEarlyGameWardSpots()
end
-- A spot next to an enemy T2/T3, or deeper than a living T1, gets the ward killed and the support ganked.
local function EnemyWardTooDeep(loc)
	local enemy = GetOpposingTeam()
	local gates = {
		{ TOWER_TOP_2, TOWER_TOP_1 },
		{ TOWER_MID_2, TOWER_MID_1 },
		{ TOWER_BOT_2, TOWER_BOT_1 },
		{ TOWER_TOP_3, TOWER_TOP_2 },
		{ TOWER_MID_3, TOWER_MID_2 },
		{ TOWER_BOT_3, TOWER_BOT_2 },
		{ TOWER_TOP_3, TOWER_TOP_1 },
		{ TOWER_MID_3, TOWER_MID_1 },
		{ TOWER_BOT_3, TOWER_BOT_1 },
	}
	for i = 1, #gates do
		local inner = GetTower(enemy, gates[i][1])
		local outer = GetTower(enemy, gates[i][2])
		if inner ~= nil and outer ~= nil and GetUnitToLocationDistance(inner, loc) <= 1600 then
			return true
		end
	end
	local ancient = GetAncient(enemy)
	if ancient == nil then
		return false
	end
	local fronts = { TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1 }
	local nearest = nil
	local nearestDist = 3200
	for i = 1, #fronts do
		local t1 = GetTower(enemy, fronts[i])
		if t1 ~= nil then
			local dist = GetUnitToLocationDistance(t1, loc)
			if dist < nearestDist then
				nearestDist = dist
				nearest = t1
			end
		end
	end
	if nearest == nil then
		return false
	end
	local spotDepth = GetUnitToLocationDistance(ancient, loc)
	local towerDepth = GetUnitToUnitDistance(ancient, nearest)
	return spotDepth + 500 < towerDepth
end
local function DropDeepEnemySpots(list)
	local kept = {}
	for i = 1, #list do
		local spot = list[i]
		if spot.role == "early" then
			kept[#kept + 1] = spot
		elseif spot.location ~= nil and not EnemyWardTooDeep(spot.location) then
			kept[#kept + 1] = spot
		end
	end
	return kept
end
-- Home/defend ground spots sit on our T3. Skip them until that lane's T1 is gone,
-- unless enemies are already on the high ground (handled by the caller).
local function HomeWardTooEarly(loc)
	local team = GetTeam()
	local lanes = {
		{ TOWER_TOP_1, TOWER_TOP_3 },
		{ TOWER_MID_1, TOWER_MID_3 },
		{ TOWER_BOT_1, TOWER_BOT_3 },
	}
	local sawTower = false
	local laneOpen = false
	for i = 1, #lanes do
		local t1 = GetTower(team, lanes[i][1])
		local t3 = GetTower(team, lanes[i][2])
		if t1 ~= nil or t3 ~= nil then
			sawTower = true
		end
		if t1 == nil and t3 ~= nil then
			laneOpen = true
		end
		if t1 ~= nil and t3 ~= nil and GetUnitToLocationDistance(t3, loc) <= 1800 then
			return true
		end
	end
	return not sawTower or not laneOpen
end
function Ward.WalkLimit(spot)
	if spot and spot.role == "uber" then
		return UBER_WALK
	end
	return 4000
end
local function ObsFree(spot)
	return spot ~= nil
		and spot.location ~= nil
		and not Ward.IsOtherWardClose(spot.location, "npc_dota_observer_wards", OBS_GAP, true, false)
		and not Ward.AllyGoingTo(spot.location, OBS_GAP)
		and not Ward.IsThereEnemySentry(spot.location, 1100)
		and (spot.plant_time_obs == 0 or DotaTime() > spot.plant_time_obs + 360)
end
local function SentryFree(spot)
	return spot ~= nil
		and spot.location ~= nil
		-- Sentry True Sight 1050 (game files): spots within 1200 of an allied sentry are skipped,
		-- more than the radius, so planted sentries never overlap. Towers: IsLocationHaveTrueSight.
		and not Ward.IsOtherWardClose(spot.location, "npc_dota_sentry_wards", 1200, true, false)
		and not Fu.Site.IsLocationHaveTrueSight(spot.location)
		and (spot.plant_time_sentry == 0 or DotaTime() > spot.plant_time_sentry + 360)
end
-- Towers have loaded and at least one enemy tier-1 is gone. All-nil is not "all down".
local function EnemyOuterDown()
	local enemy = GetOpposingTeam()
	local lanes = { TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1 }
	local alive = 0
	local loaded = GetTower(enemy, TOWER_TOP_2) ~= nil
		or GetTower(enemy, TOWER_MID_2) ~= nil
		or GetTower(enemy, TOWER_BOT_2) ~= nil
		or GetTower(enemy, TOWER_TOP_3) ~= nil
		or GetTower(enemy, TOWER_MID_3) ~= nil
		or GetTower(enemy, TOWER_BOT_3) ~= nil
	for i = 1, #lanes do
		if GetTower(enemy, lanes[i]) ~= nil then
			alive = alive + 1
			loaded = true
		end
	end
	return loaded and alive < #lanes
end
local function TeamSide()
	return GetTeam() == TEAM_RADIANT and "radiant" or "dire"
end
-- Cliffs, hunt spots and gates on the enemy side sit in their jungle. River banks do not. A lane
-- spot past the middle of the map is toward their towers.
local function NeedsCover(spot)
	return spot.role == "uber" or spot.role == "hunt" or spot.role == "lane" or spot.deep == true
end
-- Lane spots (user call: after towers fall, bots never warded along the lane paths, only the fixed
-- spots). For a lane where a tier-1 tower (either team's) is down, after 10:00: a point on the lane
-- path a little ahead of our wave, toward the enemy, so the vision follows the front both ways.
-- Positions come from the game's lane data (GetLaneFrontLocation with a forward offset, as push.lua
-- uses it backward with -500), so they are on walkable ground on the lane path. One spot table per
-- lane is kept and moved only when the front has moved 900+, so a planted or given-up mark stays.
local LANE_AHEAD = 900
local laneSpots = {}
-- Within 1200 of a living enemy tower (tower attack range 700, plus the walk in to plant).
local ENEMY_TOWER_GAP = 1200
local function NearEnemyTower(loc)
	local enemy = GetOpposingTeam()
	for _, id in ipairs({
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
	}) do
		local tower = GetTower(enemy, id)
		if tower ~= nil and GetUnitToLocationDistance(tower, loc) <= ENEMY_TOWER_GAP then
			return true
		end
	end
	return false
end
local function LaneTier1Down(lane)
	local t1 = lane == LANE_TOP and TOWER_TOP_1 or lane == LANE_MID and TOWER_MID_1 or TOWER_BOT_1
	return GetTower(TEAM_RADIANT, t1) == nil or GetTower(TEAM_DIRE, t1) == nil
end
local function LaneSpots()
	local out = {}
	if DotaTime() < 10 * 60 then
		return out
	end
	local fountain = Fu.GetTeamFountain and Fu.GetTeamFountain() or nil
	local enemyFountain = Fu.GetEnemyFountain and Fu.GetEnemyFountain() or nil
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		if LaneTier1Down(lane) then
			local loc = GetLaneFrontLocation(GetTeam(), lane, LANE_AHEAD)
			-- Not under an enemy tower (user question: a wave pushing their T2 put the spot in its
			-- range; the deep filter only covers towers that still have an outer tower in front).
			-- Pull back to 300 ahead of the wave, else no lane spot for now.
			if loc ~= nil and NearEnemyTower(loc) then
				loc = GetLaneFrontLocation(GetTeam(), lane, 300)
				if loc ~= nil and NearEnemyTower(loc) then
					loc = nil
				end
			end
			-- Not inside either base: a front pushed to a barracks is a siege, not a ward spot.
			local inBase = fountain ~= nil
				and enemyFountain ~= nil
				and loc ~= nil
				and (Fu.GetDistance(loc, fountain) < 4000 or Fu.GetDistance(loc, enemyFountain) < 4000)
			if loc ~= nil and not inBase then
				local cur = laneSpots[lane]
				if cur == nil or Fu.GetDistance(cur.location, loc) >= 900 then
					local ours = fountain ~= nil
						and enemyFountain ~= nil
						and Fu.GetDistance(loc, fountain) < Fu.GetDistance(loc, enemyFountain)
					local ourSide = TeamSide()
					local side = ours and ourSide or (ourSide == "radiant" and "dire" or "radiant")
					cur = { location = loc, plant_time_obs = 0, plant_time_sentry = 0, role = "lane", side = side }
					laneSpots[lane] = cur
				end
				out[#out + 1] = cur
			end
		end
	end
	return out
end
-- Walk into enemy jungle only behind our wave or with teammates, never into a visible bigger group.
local function EnemySideCovered(bot, loc)
	if bot == nil or loc == nil then
		return false
	end
	if bot:GetHealth() / math.max(1, bot:GetMaxHealth()) < 0.6 then
		return false
	end
	local allies = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= bot
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToLocationDistance(ally, loc) <= 1800
		then
			allies = allies + 1
		end
	end
	local enemies = 0
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if enemy:IsAlive() and not enemy:IsIllusion() and GetUnitToLocationDistance(enemy, loc) <= 2000 then
			enemies = enemies + 1
		end
	end
	if enemies > allies then
		return false
	end
	-- Several enemies out of sight can be waiting in that jungle.
	local missing = 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			if seen == nil or seen.time_since_seen > 5 then
				missing = missing + 1
			end
		end
	end
	if allies >= 2 then
		return true
	end
	if missing >= 3 then
		return false
	end
	local creeps = 0
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if creep:IsAlive() and GetUnitToLocationDistance(creep, loc) <= 2200 then
			creeps = creeps + 1
			if creeps >= 3 then
				return true
			end
		end
	end
	return false
end
local function DefendingHighGround()
	local ancient = GetAncient(GetTeam())
	local enemiesNearAncient = ancient ~= nil and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) or 0
	return enemiesNearAncient >= 1 or Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 1
end
function Ward.GetAvailabeObserverWardSpots(bot)
	local spots = {}
	if DotaTime() < 0 or Fu.IsEarlyGame() then
		local ourSide = TeamSide()
		for _, spot in pairs(Ward.GetEarlyGameWardSpots()) do
			-- Early observers go on the enemy side. Own-side cliffs look back into our jungle.
			if ObsFree(spot) and (spot.side ~= ourSide or spot.safe) then
				table.insert(spots, spot)
			end
		end
		if DotaTime() < 6 * 60 then
			return DropDeepEnemySpots(spots)
		end
	end
	local ourSide = TeamSide()
	local defending = DefendingHighGround()
	local pushing = not defending and EnemyOuterDown()
	local function consider(spot)
		if not ObsFree(spot) then
			return
		end
		local onOurs = spot.side == ourSide
		if not onOurs and NeedsCover(spot) and not EnemySideCovered(bot, spot.location) then
			return
		end
		if spot.role == "uber" then
			-- Own eye cliff looks back into our jungle. While pushing, ward the enemy cliff.
			if defending and not onOurs then
				return
			end
			if pushing and onOurs then
				return
			end
		elseif spot.role == "contest" then
			if defending and not onOurs then
				return
			end
		elseif spot.role == "hunt" then
			if onOurs then
				if not defending and HomeWardTooEarly(spot.location) then
					return
				end
			elseif defending or (Fu.IsEarlyGame() and not pushing) then
				return
			end
		elseif spot.role == "lane" then
			-- Defending our high ground: no lane ward on their half.
			if defending and not onOurs then
				return
			end
		else
			return
		end
		table.insert(spots, spot)
	end
	for _, spot in ipairs(LaneSpots()) do
		consider(spot)
	end
	for i = 1, #UberWardSpots do
		consider(UberWardSpots[i])
	end
	for i = 1, #RoshSpots do
		local spot = RoshSpots[i]
		local x, y = spot.location.x, spot.location.y
		local bottomRune = (x == 1230 and y == -3082) or (x == 2588 and y == -1248)
		-- Own bank of the bottom rune faces our jungle. Ward the enemy bank.
		if not (bottomRune and spot.side == ourSide) then
			consider(spot)
		end
	end
	for i = 1, #GateSpots do
		consider(GateSpots[i])
	end
	for i = 1, #HuntSpots do
		consider(HuntSpots[i])
	end
	return DropDeepEnemySpots(spots)
end
function Ward.GetClosestObserverWardSpot(bot, spots)
	local closestDistance = 100000
	local closestSpot = nil
	local uberBest = nil
	local uberDist = 100000
	local uberMax = UBER_WALK
	for _, spot in pairs(spots) do
		local distance = GetUnitToLocationDistance(bot, spot.location)
		if spot.role == "uber" and distance < uberDist and distance <= uberMax then
			uberDist = distance
			uberBest = spot
		end
		if distance < closestDistance then
			closestDistance = distance
			closestSpot = spot
		end
	end
	return uberBest or closestSpot
end
-- Objective ward (user call): when a teammate heads for Roshan, or for the enemy-side outpost, a
-- support with an observer wards the enemy-side spot nearest that objective first: the side the
-- enemies come from. For Radiant at the bottom pit that is the Dire contest spot by the river and
-- the Dire outpost (2588, -1248); for Dire at the top pit, the Radiant contest spot (-3379, 743).
-- Contest and hunt spots only, never an eye cliff (uber): those mean walking deep into enemy
-- territory. A spot already covered by one of our observers (any, also a human's) or with an ally
-- already walking to it is skipped (ObsFree). Game 035, 34:04: Leshrac died at the Dire outpost to
-- three heroes nobody could see.
local OBJECTIVE_OUTPOSTS = { Vector(-4096, -448, 128), Vector(3392, -448, 128) }
local OBJECTIVE_WARD_RANGE = 2600
local function ObjectiveTarget()
	local ourSide = TeamSide()
	local rosh = Fu.GetCurrentRoshanLocation and Fu.GetCurrentRoshanLocation() or nil
	-- The enemy-side outpost: the one farther from our fountain.
	local fountain = Fu.GetTeamFountain and Fu.GetTeamFountain() or nil
	local enemyOutpost = OBJECTIVE_OUTPOSTS[2]
	if
		fountain ~= nil
		and Fu.GetDistance(OBJECTIVE_OUTPOSTS[1], fountain) > Fu.GetDistance(OBJECTIVE_OUTPOSTS[2], fountain)
	then
		enemyOutpost = OBJECTIVE_OUTPOSTS[1]
	end
	for i = 1, 5 do
		local ally = GetTeamMember(i)
		if Fu.IsValidHero(ally) then
			local mode = ally:GetActiveMode()
			if mode == BOT_MODE_ROSHAN and rosh ~= nil then
				return rosh, "roshan"
			end
			if
				BOT_MODE_OUTPOST ~= nil
				and mode == BOT_MODE_OUTPOST
				and GetUnitToLocationDistance(ally, enemyOutpost) <= 4000
			then
				return enemyOutpost, "enemy-outpost"
			end
		end
	end
	return nil
end
function Ward.GetObjectiveWardSpot(bot)
	local target, kind = ObjectiveTarget()
	if target == nil then
		return nil
	end
	local ourSide = TeamSide()
	local best, bestDist = nil, OBJECTIVE_WARD_RANGE
	local function consider(spot)
		if spot.side == ourSide then
			return
		end
		local distance = Fu.GetDistance(spot.location, target)
		if distance < bestDist then
			best, bestDist = spot, distance
		end
	end
	for i = 1, #RoshSpots do
		consider(RoshSpots[i])
	end
	for i = 1, #HuntSpots do
		consider(HuntSpots[i])
	end
	if best == nil or not ObsFree(best) then
		return nil
	end
	return best, kind
end
function Ward.GetPossibleSentryWardSpots(bot)
	local spots = {}
	local ourSide = TeamSide()
	local defending = DefendingHighGround()
	local pushing = not defending and EnemyOuterDown()
	if DotaTime() < 0 or Fu.IsEarlyGame() then
		for _, spot in pairs(Ward.GetEarlyGameWardSpots()) do
			if (spot.side ~= ourSide or spot.safe) and SentryFree(spot) then
				table.insert(spots, spot)
			end
		end
		if DotaTime() < 6 * 60 then
			return DropDeepEnemySpots(spots)
		end
	end
	local function consider(spot)
		if not SentryFree(spot) then
			return
		end
		local onOurs = spot.side == ourSide
		if not onOurs and NeedsCover(spot) and not EnemySideCovered(bot, spot.location) then
			return
		end
		local want = false
		if defending then
			want = onOurs
		elseif pushing then
			want = not onOurs
		else
			want = spot.role == "contest" or spot.role == "uber"
		end
		if want then
			table.insert(spots, spot)
		end
	end
	for i = 1, #UberWardSpots do
		consider(UberWardSpots[i])
	end
	for i = 1, #RoshSpots do
		consider(RoshSpots[i])
	end
	for i = 1, #GateSpots do
		consider(GateSpots[i])
	end
	for i = 1, #HuntSpots do
		consider(HuntSpots[i])
	end
	return DropDeepEnemySpots(spots)
end
function Ward.GetClosestSentryWardSpot(bot, spots)
	local closestDistance = 100000
	local closestSpot = nil
	for _, spot in pairs(spots) do
		local distance = GetUnitToLocationDistance(bot, spot.location)
		if distance < closestDistance then
			closestDistance = distance
			closestSpot = spot
		end
	end
	return closestSpot
end
-- Another support already heading here would plant a second observer before the first exists.
function Ward.AllyGoingTo(loc, gap)
	local me = GetBot()
	for i = 1, 5 do
		local ally = GetTeamMember(i)
		if
			Fu.IsValidHero(ally)
			and ally ~= me
			and ally:GetActiveMode() == BOT_MODE_WARD
			and ally._stack == nil -- stacking a camp in the ward mode (#229), not walking to a ward spot
			and Fu.GetDistance(ally:GetExtrapolatedLocation(3), loc) <= gap
		then
			return true
		end
	end
	return false
end
function Ward.IsOtherWardClose(location, unitName, radius, isAllied, requireFreshWard)
	local wards = GetUnitList(UNIT_LIST_ALLIED_WARDS)
	if not isAllied then
		wards = GetUnitList(UNIT_LIST_ENEMY_WARDS)
	end
	for _, ward in pairs(wards) do
		if
			Fu.IsValid(ward)
			and string.find(ward:GetUnitName(), unitName)
			and GetUnitToLocationDistance(ward, location) <= radius
		then
			if requireFreshWard then
				if
					unitName == "npc_dota_observer_wards"
					and Fu.GetModifierTime(ward, "modifier_item_buff_ward") >= 360 / 2
				then
					return true
				end
			else
				return true
			end
		end
	end
	return false
end
function Ward.IsThereEnemySentry(location, radius)
	local enemyWards = GetUnitList(UNIT_LIST_ENEMY_WARDS)
	for _, ward in pairs(enemyWards) do
		if
			Fu.IsValid(ward)
			and ward:GetUnitName() == "npc_dota_sentry_wards"
			and GetUnitToLocationDistance(ward, location) <= radius
		then
			return true
		end
	end
	return false
end
-- #15 (game 101): no lane observer beyond our tower into an enemy push. A lane spot drops out of the list while an
-- enemy hero was seen within 1600 of it in the last 5 s (bots/lib/systems/lane_ward_rules.lua); ward mode asks again
-- every think, so a bot already walking there turns away. Kept as a wrapper at the end of the file.
local AvailableObserverSpots = Ward.GetAvailabeObserverWardSpots
local LaneWardRules = require(GetScriptDirectory() .. "/lib/systems/lane_ward_rules")
-- #528: the maintainer's recorded observer spots (game 215), bots/lib/systems/ward_recorded.lua (data and pure rules).
-- Each spot of our team that passes its phase / tower rules (WardRecorded.Check), stands clear of living towers (push
-- spots), is free (ObsFree), has cover on the enemy half (EnemySideCovered) and is not too deep (EnemyWardTooDeep) joins
-- the observer list; an old spot within REPLACE_DIST of one that joined, or of one skipped as "blocked", leaves it,
-- and the "danger" / "easy to deward"
-- banks wait for the other mid banks.
local WardRecorded = require(GetScriptDirectory() .. "/lib/systems/ward_recorded")
local function RecordedContext()
	local down = { radiant = {}, dire = {} }
	for name, team in pairs({ radiant = TEAM_RADIANT, dire = TEAM_DIRE }) do
		down[name].top = GetTower(team, TOWER_TOP_1) == nil
		down[name].mid = GetTower(team, TOWER_MID_1) == nil
		down[name].bot = GetTower(team, TOWER_BOT_1) == nil
	end
	return {
		team = TeamSide(),
		now = DotaTime(),
		scale = Fu.IsModeTurbo() and WardRecorded.TURBO_SCALE or 1,
		early = DotaTime() < 0 or Fu.IsEarlyGame(),
		defending = DefendingHighGround(),
		t1Down = down,
	}
end
local RECORDED_TOWERS = {
	TOWER_TOP_1,
	TOWER_TOP_2,
	TOWER_TOP_3,
	TOWER_MID_1,
	TOWER_MID_2,
	TOWER_MID_3,
	TOWER_BOT_1,
	TOWER_BOT_2,
	TOWER_BOT_3,
}
-- "enemy-tower" / "own-tower": a living tower of that team within WardRecorded.TOWER_GAP of the spot, else nil.
local function RecordedTowerNear(loc)
	for _, team in ipairs({ GetOpposingTeam(), GetTeam() }) do
		for _, id in ipairs(RECORDED_TOWERS) do
			local tower = GetTower(team, id)
			if tower ~= nil and GetUnitToLocationDistance(tower, loc) <= WardRecorded.TOWER_GAP then
				return team == GetTeam() and "own-tower" or "enemy-tower"
			end
		end
	end
	return nil
end
-- `[SHy-WARD] t= <hero> recorded offer=<labels> skip=<n:why,...> replaced=<old spots dropped>`, per bot when the
-- offer or a reason changes (at most every 30s) or every 120s. why: before (phase), late (a bank after the laning
-- phase), defending, t1-up / own-t1-up / enemy-tower / own-tower (push spots), blocked (a ward of ours near, an ally
-- going, an enemy sentry, or planted / given up in the last 6 min), no-cover, too-deep; dead-tower spots (deadT<tier>-<lane>,
-- or dead-<lane> before one is picked): not-pushing, ahead-of-front, enemy-near, no-ground.
local function RecordedLog(bot, offered, skipped, dropped)
	local now = DotaTime()
	local last = bot._wardRecordedLog
	if last ~= nil and now < last.at + 30 then
		return
	end
	local text, sig = WardRecorded.Summary(offered, skipped, dropped)
	if last ~= nil and sig == last.sig and now < last.at + 120 then
		return
	end
	bot._wardRecordedLog = { at = now, sig = sig }
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s recorded %s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			text
		)
	)
end
-- Dead enemy T1 / T2 as push spots (#528, maintainer: reuse a destroyed tower's old position while our team pushes
-- past it). Where each enemy tower stood is read from the tower itself while it stands (GetTower(...):GetLocation();
-- a destroyed tower's GetTower is nil, so its place is the one remembered from before). Offered while a bot of ours is
-- in that lane's push mode, the spot is behind our lane front (WardRecorded.DeadTowerPick, the deepest dead tower
-- first) and no enemy hero is seen within DEAD_TOWER_ENEMY_RADIUS; then the same checks as the recorded spots.
local DEAD_TOWER_LANES = {
	{ name = "top", lane = LANE_TOP, mode = BOT_MODE_PUSH_TOWER_TOP, ids = { TOWER_TOP_1, TOWER_TOP_2 } },
	{ name = "mid", lane = LANE_MID, mode = BOT_MODE_PUSH_TOWER_MID, ids = { TOWER_MID_1, TOWER_MID_2 } },
	{ name = "bot", lane = LANE_BOT, mode = BOT_MODE_PUSH_TOWER_BOT, ids = { TOWER_BOT_1, TOWER_BOT_2 } },
}
local enemyTowerSeen = {}
local deadTowerSpots = {}
local function DeadTowerPassable(x, y)
	return IsLocationPassable(Vector(x, y, 0))
end
local function DeadTowerCandidates(skipped)
	local out = {}
	local enemy = GetOpposingTeam()
	local home = Fu.GetTeamFountain and Fu.GetTeamFountain() or nil
	for _, info in ipairs(DEAD_TOWER_LANES) do
		local towers, anyDead = {}, false
		for tier, id in ipairs(info.ids) do
			local tower = GetTower(enemy, id)
			if tower ~= nil then
				local loc = tower:GetLocation()
				enemyTowerSeen[id] = { x = loc.x, y = loc.y }
			end
			local seen = enemyTowerSeen[id]
			anyDead = anyDead or (tower == nil and seen ~= nil)
			towers[#towers + 1] = { tier = tier, dead = tower == nil, x = seen and seen.x, y = seen and seen.y }
		end
		if anyDead then
			local pushing = false
			for i = 1, 5 do
				local ally = GetTeamMember(i)
				if Fu.IsValidHero(ally) and ally:GetActiveMode() == info.mode then
					pushing = true
					break
				end
			end
			local front = pushing and GetLaneFrontLocation(GetTeam(), info.lane, 0) or nil
			local pick, why = WardRecorded.DeadTowerPick(
				towers,
				front and { x = front.x, y = front.y },
				home and { x = home.x, y = home.y },
				pushing
			)
			local spot = nil
			if pick ~= nil then
				local key = info.name .. pick.tier
				spot = deadTowerSpots[key]
				if spot == nil then
					local point = WardRecorded.PassablePoint(pick.x, pick.y, DeadTowerPassable)
					if point ~= nil then
						spot = WardRecorded.DeadTowerSpot(info.name, pick.tier, point[1], point[2], TeamSide())
						deadTowerSpots[key] = spot
					end
				end
				why = spot == nil and "no-ground" or nil
			end
			if
				spot ~= nil
				and Fu.Utils.CountEnemyHeroesNear(spot.location, WardRecorded.DEAD_TOWER_ENEMY_RADIUS) >= 1
			then
				why = "enemy-near"
			end
			if why ~= nil then
				skipped[#skipped + 1] = { spot = spot or { label = "dead-" .. info.name }, why = why }
			else
				out[#out + 1] = spot
			end
		end
	end
	return out
end
local function AddRecordedSpots(bot, spots)
	if bot == nil or type(spots) ~= "table" then
		return spots
	end
	local ctx = RecordedContext()
	local offered, skipped = {}, {}
	local candidates = {}
	for _, spot in ipairs(WardRecorded.Spots) do
		candidates[#candidates + 1] = spot
	end
	if DotaTime() > 0 then
		for _, spot in ipairs(DeadTowerCandidates(skipped)) do
			candidates[#candidates + 1] = spot
		end
	end
	for _, spot in ipairs(candidates) do
		if spot.location ~= nil and WardRecorded.ForTeam(spot, ctx.team) then
			local why = WardRecorded.Check(spot, ctx)
			if why == nil and spot.group == "push" then
				why = RecordedTowerNear(spot.location)
			end
			if why == nil and not ObsFree(spot) then
				why = "blocked"
			end
			local enemyHalf = spot.group ~= "bank" and spot.half ~= ctx.team
			if why == nil and WardRecorded.NeedsCover(spot, ctx.team) and not EnemySideCovered(bot, spot.location) then
				why = "no-cover"
			end
			if why == nil and enemyHalf and EnemyWardTooDeep(spot.location) then
				why = "too-deep"
			end
			if why == nil then
				offered[#offered + 1] = spot
			else
				skipped[#skipped + 1] = { spot = spot, why = why }
			end
		end
	end
	local list = {}
	for _, spot in ipairs(spots) do
		list[#list + 1] = spot
	end
	for i = 1, #offered do
		list[#list + 1] = offered[i]
	end
	-- #529 (game 216): a recorded spot skipped as "blocked" (our ward there, an ally going, planted or given up in the
	-- last 6 min) still replaces the old spots next to it, so the old spot does not put a second ward on that point.
	local blocked = {}
	for _, skip in ipairs(skipped) do
		if skip.why == "blocked" then
			blocked[#blocked + 1] = skip.spot
		end
	end
	local kept, dropped = WardRecorded.DropReplaced(list, nil, blocked)
	RecordedLog(bot, offered, skipped, dropped)
	return WardRecorded.DropLowOrder(kept)
end
function Ward.GetAvailabeObserverWardSpots(bot)
	return LaneWardRules.DropPushedLaneSpots(bot, AddRecordedSpots(bot, AvailableObserverSpots(bot)))
end
-- #375 (maintainer, Q15): an enemy-side contest spot (NeedsCover exempts them) is skipped while no ally is within 1800
-- of it and 3+ enemies are unseen, or enemies were just seen at Roshan's pit (bots/lib/systems/ward_cover_rules.lua,
-- [SHy-WARD] contest-skip). Observer and sentry lists and the objective spot. Wrappers at the end, as above.
local WardCoverRules = require(GetScriptDirectory() .. "/lib/systems/ward_cover_rules")
local ObserverSpotsBeforeCover = Ward.GetAvailabeObserverWardSpots
function Ward.GetAvailabeObserverWardSpots(bot)
	return WardCoverRules.Drop(bot, ObserverSpotsBeforeCover(bot), "observer")
end
local SentrySpotsBeforeCover = Ward.GetPossibleSentryWardSpots
function Ward.GetPossibleSentryWardSpots(bot)
	return WardCoverRules.Drop(bot, SentrySpotsBeforeCover(bot), "sentry")
end
local ObjectiveSpotBeforeCover = Ward.GetObjectiveWardSpot
function Ward.GetObjectiveWardSpot(bot)
	local spot, kind = ObjectiveSpotBeforeCover(bot)
	return WardCoverRules.Keep(bot, spot, kind)
end
-- Every fixed spot of the tables above with a label (table name and index: uber2, radiantEarly4), for the
-- `near=` field of a recorded ward spot (#523, bots/lib/systems/ward_record.lua): { label =, x =, y = } each.
function Ward.KnownSpots()
	local list = {}
	local tables = {
		{ "uber", UberWardSpots },
		{ "rosh", RoshSpots },
		{ "hunt", HuntSpots },
		{ "gate", GateSpots },
		{ "radiantEarly", radiantEarlyWardSpots },
		{ "direEarly", direEarlyWardSpots },
	}
	for _, named in ipairs(tables) do
		for i, spot in ipairs(named[2]) do
			if spot.location ~= nil then
				list[#list + 1] = { label = named[1] .. i, x = spot.location.x, y = spot.location.y }
			end
		end
	end
	return list
end
return Ward
