-- Keeping out of an enemy Bramble Maze (#310): the pure geometry, tested in tests/test_maze_avoid_rules.lua; the game
-- side is bots/lib/systems/maze_avoid.lua. A maze is the cast spot an enemy Dark Willow's Bramble Maze was reported at
-- (the cast callback, bramble_probe.lua) with the time of that report.
-- Datafeed 7.42 (herodata hero_id=119, dark_willow_bramble_maze, read 2026-12-05): placement_range 500,
-- placement_count 8, placement_duration 12, latch_range 90, initial_creation_delay 0.3, latch_creation_delay 0.1,
-- latch_creation_interval 0.075, immunity 4 (does not pierce debuff immunity). Where the 8 brambles stand inside the
-- 500 area is not in the game data, so the whole disk counts: game 110 logged roots up to castDist=590 (zuus t=1038.9).
local Rules = {}

-- placement_range 500 + latch_range 90.
Rules.RADIUS = 590
-- placement_duration.
Rules.DURATION = 12
-- placement_range: closer than this to the spot the bot already stands among the brambles. Where they stand is not in
-- the game data, so no way out is guessed there: only a bot at the maze's edge or outside is stopped.
Rules.INNER = 500
-- How far outside RADIUS a bot heading in is stopped: about half a second of walking (judgement value).
Rules.BAND = 150
-- Where the step out ends: this far outside RADIUS (judgement value).
Rules.MARGIN = 60
-- "Heading in": moving at least MIN_SPEED, within about 70 degrees of the cast spot (cos 70 = 0.34).
Rules.MIN_SPEED = 50
Rules.INWARD_COS = 0.34
-- Retreat slides around the maze: the step-out point is turned this many degrees toward the fountain side.
Rules.SLIDE_DEG = 50

-- The mazes that still stand: cast DURATION seconds ago or less. mazes: array of { at, x, y }.
function Rules.Fresh(mazes, now)
	local fresh = {}
	for _, maze in ipairs(mazes or {}) do
		local age = now - maze.at
		if age >= 0 and age <= Rules.DURATION then
			fresh[#fresh + 1] = maze
		end
	end
	return fresh
end

-- The fresh maze a bot at (px, py) moving with velocity (vx, vy) is walking into: between INNER and RADIUS + BAND from
-- its spot and heading at it. The nearest one when several; nil when none. Also returns the distance to its spot.
function Rules.Entering(mazes, now, px, py, vx, vy)
	local speed = math.sqrt((vx or 0) ^ 2 + (vy or 0) ^ 2)
	if speed < Rules.MIN_SPEED then
		return nil
	end
	local best, bestDist = nil, nil
	for _, maze in ipairs(Rules.Fresh(mazes, now)) do
		local dx, dy = maze.x - px, maze.y - py
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist >= Rules.INNER and dist <= Rules.RADIUS + Rules.BAND and (bestDist == nil or dist < bestDist) then
			if (dx * vx + dy * vy) / (dist * speed) >= Rules.INWARD_COS then
				best, bestDist = maze, dist
			end
		end
	end
	return best, bestDist
end

-- Where a bot at (px, py) steps to: MARGIN farther from the maze's spot than he is, and at least RADIUS + MARGIN.
-- kind "laning": straight out from the spot, back the way it came in.
-- kind "retreat": turned SLIDE_DEG toward the side the fountain (hx, hy) lies on, so retreat slides around the maze
-- instead of stopping at its edge.
-- At the spot itself the way out is toward the fountain (retreat) or against the velocity (laning).
function Rules.StepOut(maze, px, py, kind, hx, hy, vx, vy)
	local rx, ry = px - maze.x, py - maze.y
	local dist = math.sqrt(rx * rx + ry * ry)
	local angle
	if dist >= 1 then
		angle = math.atan2(ry, rx)
	elseif kind == "retreat" and hx ~= nil then
		angle = math.atan2(hy - maze.y, hx - maze.x)
	else
		angle = math.atan2(-(vy or 0), -(vx or 1))
	end
	if kind == "retreat" and hx ~= nil and dist >= 1 then
		-- Which side of the line from the spot through the bot the fountain lies on: + turns counter-clockwise.
		local cross = rx * (hy - py) - ry * (hx - px)
		local slide = math.rad(Rules.SLIDE_DEG)
		if cross > 0 then
			angle = angle + slide
		elseif cross < 0 then
			angle = angle - slide
		end
	end
	local reach = math.max(Rules.RADIUS, dist) + Rules.MARGIN
	return maze.x + math.cos(angle) * reach, maze.y + math.sin(angle) * reach
end

-- A root this long after the cast is a walk-in: by then all 8 brambles have grown (0.3 + 0.1 + 7 x 0.075 = 0.925s
-- after the cast, datafeed above), so a bot rooted later walked onto one. Earlier roots are the cast landing on it.
Rules.WALK_IN_AGE = 1.0
function Rules.RootPhase(age)
	if age ~= nil and age >= Rules.WALK_IN_AGE then
		return "walk-in"
	end
	return "cast"
end

return Rules
