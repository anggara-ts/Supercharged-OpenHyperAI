-- #15: bots/lib/systems/ward.lua plant retry points and the maintainer's game 063 spots.
local T = ...

local function ward()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/ward")
end

T.test("ward: plant retry tries 8 directions at 50, then at 100", function()
	local Ward = ward()
	local center = { x = -4365, y = -1012 }
	local points = Ward.RetryPoints(center)
	T.eq(#points, 16, "16 points")
	for i, point in ipairs(points) do
		local dist = math.sqrt((point[1] - center.x) ^ 2 + (point[2] - center.y) ^ 2)
		T.near(dist, i <= 8 and 50 or 100, 1e-6, "distance of point " .. i)
	end
	T.near(points[1][1], -4315, 1e-6, "first point east")
	T.near(points[3][2], -962, 1e-6, "third point north")
	T.near(points[9][1], -4265, 1e-6, "ninth point east at 100")
end)

-- #15, game 080, 23:40: a lane observer at the rim of our top T2's range. The rule: at least the tower's attack
-- range plus the observer's vision (1600) from every living tower of ours.
T.test("ward: own-tower gap is the tower range plus observer vision 1600", function()
	local Ward = ward()
	T.eq(Ward.OwnTowerGap(700), 2300, "700 range")
	T.eq(Ward.OwnTowerGap(nil), 2300, "no range: 700")
	local nearest, margin = Ward.OwnTowerClearance(0, 0, {
		{ x = 1000, y = 0, range = 700 },
		{ x = 0, y = 3000, range = 700 },
	})
	T.near(nearest, 1000, 1e-6, "nearest tower")
	T.near(margin, -1300, 1e-6, "smallest margin")
	nearest, margin = Ward.OwnTowerClearance(0, 0, {})
	T.eq(nearest, nil, "no towers: no distance")
	T.eq(margin, nil, "no towers: no margin")
end)

-- Points every 300 along y = 0 from x = 300, our tower at x = 0 (range 700).
local function lanePoints(n, enemyFrom, baseFrom)
	local points = {}
	for i = 1, n do
		points[i] = {
			x = 300 * i,
			y = 0,
			enemyNear = enemyFrom ~= nil and i >= enemyFrom,
			inBase = baseFrom ~= nil and i >= baseFrom,
		}
	end
	return points
end
local OWN = { { x = 0, y = 0, range = 700 } }

T.test("ward: lane spot keeps the 900-ahead point when it is clear of our towers", function()
	local Ward = ward()
	T.eq(Ward.PickLaneSpot(lanePoints(10), 3, {}, 250), 3, "no towers of ours")
	local far = { { x = -5000, y = 0, range = 700 } }
	T.eq(Ward.PickLaneSpot(lanePoints(10), 3, far, 250), 3, "tower far behind")
end)

T.test("ward: lane spot moves forward until it is range + 1600 (+ margin) from our tower", function()
	local Ward = ward()
	-- 2300 + 250 = 2550: x = 2700 is point 9.
	local idx = Ward.PickLaneSpot(lanePoints(20), 3, OWN, 250)
	T.eq(idx, 9, "first point at or past 2550")
	T.eq(Ward.PickLaneSpot(lanePoints(20), 3, OWN, 0), 8, "no margin: x = 2400")
end)

T.test("ward: no lane spot when an enemy tower or a base comes before the gap", function()
	local Ward = ward()
	local idx, why = Ward.PickLaneSpot(lanePoints(20, 6), 3, OWN, 250)
	T.eq(idx, nil, "enemy tower range at x = 1800")
	T.eq(why, "enemy-tower", "why")
	idx, why = Ward.PickLaneSpot(lanePoints(20, nil, 5), 3, OWN, 250)
	T.eq(idx, nil, "base at x = 1500")
	T.eq(why, "base", "why base")
	idx, why = Ward.PickLaneSpot(lanePoints(5), 3, OWN, 250)
	T.eq(idx, nil, "lane ends before the gap")
	T.eq(why, "own-tower", "why own-tower")
end)

T.test("ward: preferred point under an enemy tower pulls back only to a point clear of our towers", function()
	local Ward = ward()
	-- No tower of ours near: the old pull-back (600, then 300 ahead).
	T.eq(Ward.PickLaneSpot(lanePoints(10, 3), 3, {}, 250), 2, "pull back to 600 ahead")
	-- Our tower near: the points behind are inside the gap, so none.
	T.eq(Ward.PickLaneSpot(lanePoints(10, 3), 3, OWN, 250), nil, "no pull-back into the tower's area")
end)

-- #15, game 087: the sentry list offered our own eye cliff while every T1 of ours stood, and the ward think planted
-- an observer there (Zuus 7:01, Largo 12:37).
T.test("ward: sentry list holds our own eye cliff back until a T1 of ours falls", function()
	local Ward = ward()
	local want, why = Ward.SentryWant("uber", true, false, false, true)
	T.eq(want, false, "own cliff, all T1s up: not wanted")
	T.eq(why, "home-too-early", "skip reason")
	want, why = Ward.SentryWant("uber", true, false, false, false)
	T.eq(want, true, "own cliff after a T1 fell")
	T.eq(why, nil, "no skip reason")
	T.eq((Ward.SentryWant("uber", false, false, false, false)), true, "enemy cliff")
	T.eq((Ward.SentryWant("contest", true, false, false, false)), true, "contest spot")
	T.eq((Ward.SentryWant("hunt", true, false, false, false)), false, "hunt spot before defending or pushing")
end)

T.test("ward: sentry list while defending or pushing keeps one side, home check aside", function()
	local Ward = ward()
	T.eq((Ward.SentryWant("uber", true, true, false, true)), true, "defending: our cliff")
	T.eq((Ward.SentryWant("uber", false, true, false, false)), false, "defending: not theirs")
	T.eq((Ward.SentryWant("hunt", false, false, true, false)), true, "pushing: their side")
	T.eq((Ward.SentryWant("uber", true, false, true, false)), false, "pushing: not ours")
end)

-- Game 213, 30:30-30:33: Warlock and Riki both took the bot lane spot 6634,-2533 and each dropped it for the other.
-- Game 215, 31:41: Techies (2200 away) and Wisp (2097) both took -1700,2728: the ally only counted once its position in
-- 3 s was within the 1500 gap, so neither saw the other's claim.
T.test("ward: an ally's fresh goal claims the spot, and the closer of the two keeps it (games 213, 215)", function()
	local Ward = ward()
	local me = GetBot()
	local ally = T.stub.teams[me:GetTeam()][me == T.stub.teams[me:GetTeam()][5] and 4 or 5]
	local spot = Vector(-1700, 2728, 0)
	local mode = BOT_MODE_WARD
	ally.GetActiveMode = function()
		return mode
	end
	me._loc = Vector(-2116, 567, 0) -- Techies, 2200 away
	ally._loc = Vector(-3176, 1237, 0) -- Wisp, 2097 away
	ally._wardGoalLoc = spot
	ally._wardGoalAt = DotaTime()
	T.eq(Ward.AllyGoingTo(spot, 1500), true, "the ally is closer: this bot gives the spot up, both outside the gap")
	ally._loc = Vector(-3700, 1000, 0) -- 2643 away
	T.eq(Ward.AllyGoingTo(spot, 1500), false, "this bot is closer: it keeps the spot")
	-- Another spot within the gap of the ally's goal: the ally's distance to its own goal decides.
	ally._wardGoalLoc = Vector(-1000, 2200, 0) -- 877 from the spot
	ally._loc = Vector(-1000, 1000, 0) -- 1200 from its goal
	T.eq(Ward.AllyGoingTo(spot, 1500), true, "a spot near the ally's goal, the ally closer to its goal")
	ally._loc = Vector(-1000, -1000, 0) -- 3200 from its goal
	T.eq(Ward.AllyGoingTo(spot, 1500), false, "a spot near the ally's goal, this bot closer to the spot")
	-- An ally walking to a spot out of the gap does not block this one, however close it stands (game 215, 49:09).
	ally._wardGoalLoc = Vector(-4826, 624, 0)
	ally._loc = Vector(-1700, 2500, 0)
	T.eq(Ward.AllyGoingTo(spot, 1500), false, "the ally passes by on its way elsewhere")
	-- No fresh goal (the ally's ward Think stopped, or it never set one): by its position, as before.
	ally._wardGoalAt = DotaTime() - 3
	T.eq(Ward.AllyGoingTo(spot, 1500), true, "stale claim, the ally stands near the spot")
	ally._loc = Vector(-3176, 1237, 0)
	ally._wardGoalLoc = spot
	T.eq(Ward.AllyGoingTo(spot, 1500), false, "stale claim, the ally far away")
	ally._wardGoalLoc = nil
	ally._loc = Vector(-1700, 2500, 0)
	T.eq(Ward.AllyGoingTo(spot, 1500), true, "goal unknown, the ally near: as before")
	-- An ally out of the ward mode claims nothing.
	ally._wardGoalLoc = spot
	ally._wardGoalAt = DotaTime()
	mode = BOT_MODE_LANING
	T.eq(Ward.AllyGoingTo(spot, 1500), false, "not in the ward mode")
end)

-- #15, live note 2026-12-24 (~26:25): Io planted the bot lane observer at 1269,-6405, in the bottom river. Heights
-- from a full-map GetHeightLevel scan on 7.41f (dota2-env map.json; it counts down: 1 fountain, 2 high ground, 3 lane,
-- 4 river): every point 300 out is still river, 400 west is lane ground.
local RIVER_SPOT = { x = 1269, y = -6405 }
local FRONT = { x = 369, y = -6405 } -- our wave, 900 behind on the lane (Radiant's bot lane runs west to east)
-- The 16 ring points (index = ring * 8 + direction + 1: 1 = 300 east, 5 = 300 west, 9 = 400 east, 13 = 400 west), with
-- the given levels; the rest at other (default 4, the river).
local function ringCandidates(Ward, center, levels, other)
	local candidates = {}
	for i, point in ipairs(Ward.RetryPoints(center, { 300, 400 })) do
		candidates[i] = { x = point[1], y = point[2], level = levels[i] or other or 4, ok = true }
	end
	return candidates
end

T.test("ward: height levels read against the fountain and river anchors", function()
	local Ward = ward()
	T.eq(Ward.Elevation(4, 1, 4), 0, "river, counting down")
	T.eq(Ward.Elevation(3, 1, 4), 1, "lane ground")
	T.eq(Ward.Elevation(1, 1, 4), 3, "fountain platform")
	T.eq(Ward.Elevation(2, 5, 2), 0, "river, counting up")
	T.eq(Ward.Elevation(1, 5, 2), -1, "counting up: a smaller level is lower")
	T.eq(Ward.Elevation(3, 1, 1), nil, "same anchors (the stub): no scale")
	T.eq(Ward.Elevation(nil, 1, 4), nil, "no level")
	T.eq(Ward.Elevation(3, nil, 4), nil, "no fountain read")
end)

T.test("ward: high-ground rings are 8 directions at 300, then at 400", function()
	local Ward = ward()
	local points = Ward.RetryPoints(RIVER_SPOT, { 300, 400 })
	T.eq(#points, 16, "16 points")
	T.near(points[5][1], 969, 1e-6, "300 west")
	T.near(points[13][1], 869, 1e-6, "400 west")
end)

T.test("ward: a lane observer in the river moves to the lane ground 400 west (live 2026-12-24)", function()
	local Ward = ward()
	local candidates = ringCandidates(Ward, RIVER_SPOT, { [13] = 3 })
	local base = { x = RIVER_SPOT.x, y = RIVER_SPOT.y, level = 4 }
	local pick, why = Ward.PickHighGround(base, candidates, 1, 4, FRONT)
	T.ok(pick ~= nil, "moved")
	T.eq(why, nil, "no why on a move")
	T.near(pick.x, 869, 1e-6, "400 west")
	T.near(pick.y, -6405, 1e-6, "same y")
	T.eq(pick.level, 3, "lane ground, not the river")
	T.ok(Ward.Elevation(pick.level, 1, 4) > 0, "above the river")
end)

T.test("ward: high-ground pick keeps the point when nothing is higher, or the levels can't be read", function()
	local Ward = ward()
	local base = { x = RIVER_SPOT.x, y = RIVER_SPOT.y, level = 3 }
	local pick, why = Ward.PickHighGround(base, ringCandidates(Ward, RIVER_SPOT, {}), 1, 4, FRONT)
	T.eq(pick, nil, "all river around lane ground: keep")
	T.eq(why, "none", "why none")
	pick, why = Ward.PickHighGround(base, ringCandidates(Ward, RIVER_SPOT, { 3, 3, 3, 3, 3, 3, 3, 3 }), 1, 4, FRONT)
	T.eq(pick, nil, "same level is not higher")
	T.eq(why, "none", "why none, same level")
	-- The stub answers 1 everywhere: no scale, no move.
	pick, why = Ward.PickHighGround({ x = 0, y = 0, level = 1 }, ringCandidates(Ward, { x = 0, y = 0 }, {}), 1, 1)
	T.eq(pick, nil, "stub scale")
	T.eq(why, "no-scale", "why no-scale")
end)

T.test("ward: high-ground pick skips points that fail the lane checks or fall behind our wave", function()
	local Ward = ward()
	local base = { x = RIVER_SPOT.x, y = RIVER_SPOT.y, level = 4 }
	-- 400 west is the only higher point, but not usable (impassable, enemy tower, base or our towers' area).
	local candidates = ringCandidates(Ward, RIVER_SPOT, { [13] = 3 })
	candidates[13].ok = false
	T.eq(Ward.PickHighGround(base, candidates, 1, 4, FRONT), nil, "not ok: keep")
	-- With our wave 300 behind (the pull-back offset), 400 west is behind the front.
	candidates = ringCandidates(Ward, RIVER_SPOT, { [13] = 3 })
	T.eq(Ward.PickHighGround(base, candidates, 1, 4, { x = 969, y = -6405 }), nil, "behind our wave: keep")
	-- A point on the line through the front (square to the lane) is not ahead; east is.
	T.eq(Ward.AheadOfFront({ x = 369, y = -6005 }, base, FRONT), false, "on the front's line")
	T.eq(Ward.AheadOfFront({ x = 1669, y = -6405 }, base, FRONT), true, "east, ahead")
	T.eq(Ward.AheadOfFront({ x = 0, y = 0 }, base, nil), true, "no front")
end)

T.test("ward: high-ground pick takes the highest point, the nearest ring on a tie", function()
	local Ward = ward()
	local base = { x = RIVER_SPOT.x, y = RIVER_SPOT.y, level = 4 }
	-- Lane ground 300 east (1) and 400 east (9); high ground 400 north-east (10).
	local pick =
		Ward.PickHighGround(base, ringCandidates(Ward, RIVER_SPOT, { [1] = 3, [9] = 3, [10] = 2 }), 1, 4, FRONT)
	T.eq(pick.level, 2, "the highest")
	pick = Ward.PickHighGround(base, ringCandidates(Ward, RIVER_SPOT, { [1] = 3, [9] = 3 }), 1, 4, FRONT)
	T.near(pick.x, 1569, 1e-6, "tie: 300 east, the nearer ring")
	-- Counting up (fountain 5, river 2): the larger level is higher.
	local up = ringCandidates(Ward, RIVER_SPOT, { [1] = 3, [2] = 1 }, 2)
	pick = Ward.PickHighGround({ x = RIVER_SPOT.x, y = RIVER_SPOT.y, level = 2 }, up, 5, 2, FRONT)
	T.near(pick.x, 1569, 1e-6, "counting up: level 3 is the high one")
end)

-- The game path of the high-ground move (LaneSpots -> LaneHighGround), with a two-level map: the lane point 900 ahead
-- on the bot lane stands in a river 350 wide (level 4), lane ground (3) around it, the fountain platform 1.
T.test("ward: a lane spot in the river is set on the lane ground 400 out, and logged (live 2026-12-24)", function()
	T.stub.reset({ hero = "npc_dota_hero_wisp", time = 900 })
	local Ward = require(GetScriptDirectory() .. "/lib/systems/ward")
	local laneY = { [LANE_TOP] = 3000, [LANE_MID] = 0, [LANE_BOT] = -3000 }
	-- Our wave at x = 0; a lane point `offset` ahead of it at x = offset.
	GetLaneFrontLocation = function(_, lane, offset)
		return Vector(offset or 0, laneY[lane], 0)
	end
	GetHeightLevel = function(loc)
		local function near(x, y, r)
			return (loc.x - x) ^ 2 + (loc.y - y) ^ 2 < r * r
		end
		if near(-6619, -6336, 500) or near(-7000, -6500, 500) then
			return 1
		end
		if near(0, 0, 1) or near(900, -3000, 350) then
			return 4
		end
		return 3
	end
	local spots = Ward.LaneSpots()
	local bot = nil
	for _, spot in ipairs(spots) do
		if spot.lane == "bot" then
			bot = spot
		end
	end
	T.ok(bot ~= nil, "a bot lane spot")
	T.near(bot.location.x, 1300, 1e-6, "400 east, the first lane-ground point ahead of the wave")
	T.near(bot.location.y, -3000, 1e-6, "on the lane")
	T.near(bot.laneAt.x, 900, 1e-6, "the lane point is kept for the 900 move rule")
	local scale, moved, kept = false, false, false
	for _, line in ipairs(T.stub.printed) do
		if line == "[SHy-WARD] t=900 wisp height-scale fountain=1 river=4 counts=down" then
			scale = true
		end
		if string.find(line, "lane-spot lane=bot at=1300,-3000 ahead=900 ", 1, true) then
			moved = string.find(line, "height=3 moved=400 high=moved from=900,-3000 oldHeight=4", 1, true) ~= nil
		end
		if string.find(line, "lane-spot lane=mid at=900,0 ", 1, true) then
			kept = string.find(line, "height=3 moved=0 high=none", 1, true) ~= nil
		end
	end
	T.ok(scale, "height-scale line")
	T.ok(moved, "bot lane-spot line names the move")
	T.ok(kept, "mid lane point on lane ground stays")
	-- The next pick a few seconds later finds the same lane point: the spot (and its marks) stays.
	T.stub.time = 905
	local again = nil
	for _, spot in ipairs(Ward.LaneSpots()) do
		if spot.lane == "bot" then
			again = spot
		end
	end
	T.ok(again == bot, "same spot table")
end)
