-- bots/lib/systems/maze_avoid_rules.lua and maze_avoid.lua (#310, game 110): laning and retreat stop walking into a
-- fresh enemy Bramble Maze; the probe hands movement only the other team's casts.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/maze_avoid_rules")
end

T.test("maze avoid rules: game data values", function()
	local R = rules()
	T.eq(R.RADIUS, 590, "placement_range 500 + latch_range 90 (datafeed 7.42)")
	T.eq(R.DURATION, 12, "placement_duration")
	T.eq(R.INNER, 500, "placement_range")
end)

T.test("maze avoid rules: only a fresh maze counts", function()
	local R = rules()
	local mazes = { { at = 100, x = 0, y = 0 }, { at = 90, x = 0, y = 0 } }
	T.eq(#R.Fresh(mazes, 101), 2, "cast 1s and 11s ago")
	T.eq(#R.Fresh(mazes, 103), 1, "cast 13s ago is gone")
	T.eq(#R.Fresh(mazes, 113), 0)
end)

T.test("maze avoid rules: walking at the maze from its edge is entering", function()
	local R = rules()
	local mazes = { { at = 100, x = 0, y = 0 } }
	-- 650 east of the spot, walking west at 300.
	local maze, dist = R.Entering(mazes, 103, 650, 0, -300, 0)
	T.ok(maze ~= nil, "heading in")
	T.near(dist, 650, 0.1)
	-- Same spot, walking north (past it, not in).
	T.eq(R.Entering(mazes, 103, 650, 0, 0, 300), nil, "walking along the edge")
	-- Walking away.
	T.eq(R.Entering(mazes, 103, 650, 0, 300, 0), nil, "walking away")
	-- Standing still.
	T.eq(R.Entering(mazes, 103, 650, 0, 10, 0), nil, "not moving")
	-- Far outside the band.
	T.eq(R.Entering(mazes, 103, 900, 0, -300, 0), nil, "too far to matter yet")
	-- Deep inside: the maze landed on him, no exit is guessed.
	T.eq(R.Entering(mazes, 103, 300, 0, -300, 0), nil, "inside the placement ring")
	-- An old maze.
	T.eq(R.Entering(mazes, 113, 650, 0, -300, 0), nil, "expired")
end)

T.test("maze avoid rules: the nearest of two mazes", function()
	local R = rules()
	local mazes = { { at = 100, x = 0, y = 0, id = "far" }, { at = 100, x = 1300, y = 0, id = "near" } }
	local maze = R.Entering(mazes, 101, 650, 0, 300, 0)
	T.eq(maze and maze.id, "near")
end)

T.test("maze avoid rules: laning steps straight out, retreat slides toward the fountain", function()
	local R = rules()
	local maze = { at = 100, x = 0, y = 0 }
	local x, y = R.StepOut(maze, 650, 0, "laning", nil, nil, -300, 0)
	T.near(x, 650 + R.MARGIN, 0.1, "MARGIN farther out than he stands")
	T.near(y, 0, 0.1)
	x = R.StepOut(maze, 520, 0, "laning", nil, nil, -300, 0)
	T.near(x, R.RADIUS + R.MARGIN, 0.1, "at least out of the maze")
	-- Fountain to the south-west: the slide turns clockwise (toward negative y) around the maze.
	x, y = R.StepOut(maze, 650, 0, "retreat", -7000, -6500, -300, 0)
	T.ok(y < 0, "slides to the fountain side")
	T.near(math.sqrt(x * x + y * y), 650 + R.MARGIN, 0.1)
	-- Fountain to the north-west: counter-clockwise.
	x, y = R.StepOut(maze, 650, 0, "retreat", -7000, 6500, -300, 0)
	T.ok(y > 0, "slides the other way")
	T.ok(x > 0, "still on his side of the maze")
end)

T.test("maze avoid rules: root phase", function()
	local R = rules()
	T.eq(R.RootPhase(0.7), "cast")
	T.eq(R.RootPhase(3.8), "walk-in")
	T.eq(R.RootPhase(nil), "cast")
end)

local function enemyCast(P, at, x, y, team)
	Stub.time = at
	P.OnCast({
		spell = "dark_willow_bramble_maze",
		heroName = "npc_dota_hero_dark_willow",
		team = team,
		location = Vector(x, y, 0),
	})
end

T.test("bramble probe: movement gets only the other team's fresh mazes", function()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	local P = require(GetScriptDirectory() .. "/lib/systems/bramble_probe")
	P.Reset()
	enemyCast(P, 100, 500, 0, GetOpposingTeam())
	enemyCast(P, 101, 900, 0, GetTeam())
	enemyCast(P, 102, 700, 0, nil)
	local mazes = P.EnemyMazes(GetTeam(), 103)
	T.eq(#mazes, 1, "our own and an unknown team's maze are left out")
	T.eq(mazes[1].x, 500)
	T.eq(mazes[1].caster, "dark_willow")
	T.eq(#P.EnemyMazes(GetTeam(), 113), 0, "gone after 12s")
end)

T.test("maze avoid: a laning bot walking into a maze steps out, once logged", function()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	local P = require(GetScriptDirectory() .. "/lib/systems/bramble_probe")
	P.Reset()
	local MazeAvoid = require(GetScriptDirectory() .. "/lib/systems/maze_avoid")
	local bot = GetBot()
	local spot = bot:GetLocation()
	enemyCast(P, 100, spot.x - 650, spot.y, GetOpposingTeam())
	local mode = BOT_MODE_LANING
	bot.GetActiveMode = function()
		return mode
	end
	bot.GetVelocity = function()
		return Vector(-300, 0, 0)
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, location)
		moves[#moves + 1] = location
	end
	local function avoidLines()
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "[SHy-BRAMBLE]", 1, true) and string.find(line, " step-out ", 1, true) then
				n = n + 1
			end
		end
		return n
	end
	Stub.time = 102
	T.eq(MazeAvoid.Step(bot), true, "laning: the rest of the item think waits")
	T.eq(#moves, 1)
	T.ok(moves[1].x > spot.x, "steps back east, away from the maze")
	Stub.time = 102.2
	T.eq(MazeAvoid.Step(bot), true, "held")
	-- step-out is in OHA_MUTED (#366, game 111); the move and hold prove it, not the console line.
	T.eq(avoidLines(), 0, "step-out muted after game 111")
	-- Retreat: the step is ordered, items still run.
	mode = BOT_MODE_RETREAT
	Stub.time = 103
	T.eq(MazeAvoid.Step(bot), false)
	T.eq(#moves, 3)
	-- Walking away: nothing.
	bot.GetVelocity = function()
		return Vector(300, 0, 0)
	end
	Stub.time = 104
	T.eq(MazeAvoid.Step(bot), false)
	T.eq(#moves, 3)
	-- Another mode: nothing.
	mode = BOT_MODE_NONE
	bot.GetVelocity = function()
		return Vector(-300, 0, 0)
	end
	Stub.time = 105
	T.eq(MazeAvoid.Step(bot), false)
	T.eq(#moves, 3)
end)
