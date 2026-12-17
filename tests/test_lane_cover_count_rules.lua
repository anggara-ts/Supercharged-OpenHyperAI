-- bots/lib/systems/lane_cover_count_rules.lua and lane_cover_count.lua: which of our lane creeps cover a laning bot
-- (level with it or ahead of it toward the enemy, along the lane), and the step back when the bot stands ahead of our
-- whole wave (#71, maintainer after game 177: "he's the front most and vulnerable while ally creep is behind them").
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_mars" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_cover_count_rules")
end

T.test("lane cover: the lane direction points away from our fountain", function()
	local R = rules()
	local fountain = { x = -6600, y = -6300 }
	local dx, dy = R.Direction({ x = 4000, y = -6200 }, { x = 4500, y = -6200 }, fountain)
	T.near(dx, 1, 0.001, "bottom lane before the corner: +x")
	T.near(dy, 0, 0.001)
	-- The same points given in the other order still point away from our fountain.
	dx = R.Direction({ x = 4500, y = -6200 }, { x = 4000, y = -6200 }, fountain)
	T.near(dx, 1, 0.001, "order of the points does not matter")
	-- Past the bottom-lane corner the lane runs north: +y.
	dx, dy = R.Direction({ x = 6200, y = -4800 }, { x = 6200, y = -4300 }, fountain)
	T.near(dy, 1, 0.001, "past the corner: +y")
	T.near(dx, 0, 0.001)
	T.eq(R.Direction({ x = 1, y = 1 }, { x = 1, y = 1 }, fountain), nil, "same point: no direction")
end)

T.test("lane cover: creeps behind the bot do not cover it; level ones do", function()
	local R = rules()
	local bot = { x = 0, y = 0 }
	-- Four creeps 300-600 behind him: none covers, and he is ahead of the whole wave.
	local covering, ours, ahead =
		R.Count(1, 0, bot, { { x = -300, y = 0 }, { x = -400, y = 50 }, { x = -500, y = -50 }, { x = -600, y = 0 } })
	T.eq(covering, 0, "4 creeps behind: 0 covering")
	T.eq(ours, 4)
	T.eq(ahead, true, "the front-most of our side")
	-- A melee creep level with him (80 behind) covers, and he is not ahead.
	covering, ours, ahead = R.Count(1, 0, bot, { { x = -80, y = 0 }, { x = -400, y = 0 } })
	T.eq(covering, 1, "level creep covers")
	T.eq(ahead, false, "not past every creep by more than the pad")
	-- Creeps ahead of him all cover; the side offset (y) does not matter on a +x lane.
	covering, ours, ahead = R.Count(1, 0, bot, { { x = 200, y = 300 }, { x = 400, y = -300 } })
	T.eq(covering, 2)
	T.eq(ahead, false)
	-- None of ours: not "ahead" (the no-wave rules handle that).
	covering, ours, ahead = R.Count(1, 0, bot, {})
	T.eq(ours, 0)
	T.eq(ahead, false, "no creeps: not ahead")
end)

T.test("lane cover: the step back needs ahead and a threat, not during a swing or an engage", function()
	local R = rules()
	T.eq(R.StepBack({ ahead = true, enemyHeroDist = 600, enemyCreeps = 0 }), "hero")
	T.eq(R.StepBack({ ahead = true, enemyHeroDist = 1400, enemyCreeps = 2 }), "creeps")
	T.eq(R.StepBack({ ahead = true, enemyHeroDist = 1400, enemyCreeps = 1 }), nil, "no threat near")
	T.eq(R.StepBack({ ahead = false, enemyHeroDist = 300, enemyCreeps = 4 }), nil, "covered: stays")
	T.eq(R.StepBack({ ahead = true, enemyHeroDist = 300, swing = true }), nil, "a timed last hit goes on")
	T.eq(R.StepBack({ ahead = true, enemyHeroDist = 300, engage = true }), nil, "a wave-won engage goes on")
end)

-- The runtime module on the stub: mid lane runs along +x (stub GetLocationAlongLane), our fountain is Radiant's.
local function setup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_mars", time = 200 })
	local Cover = require(GetScriptDirectory() .. "/lib/systems/lane_cover_count")
	bot._loc = T.stub.Vector(1000, 0, 0)
	local function creep(x, y, team)
		return T.stub.newUnit({
			name = team == TEAM_RADIANT and "npc_dota_creep_goodguys_melee" or "npc_dota_creep_badguys_melee",
			team = team,
			loc = T.stub.Vector(x, y, 0),
			hero = false,
		})
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	return bot, Cover, creep, moves
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test("lane cover: Filter and Count keep only the creeps level with or ahead of the bot", function()
	local bot, Cover, creep = setup()
	local behind, level, ahead = creep(600, 0, TEAM_RADIANT), creep(950, 40, TEAM_RADIANT), creep(1300, 0, TEAM_RADIANT)
	local list = Cover.Filter(bot, { behind, level, ahead }, LANE_MID)
	T.eq(#list, 2, "the creep 400 behind is left out")
	local covering, ours, isAhead = Cover.Count(bot, { behind, level, ahead }, LANE_MID)
	T.eq(covering, 2)
	T.eq(ours, 3)
	T.eq(isAhead, false)
end)

T.test("lane cover: ahead of our wave with an enemy hero near, the bot steps back and logs it", function()
	local bot, Cover, creep, moves = setup()
	local ours = { creep(600, 0, TEAM_RADIANT), creep(700, 50, TEAM_RADIANT), creep(650, -50, TEAM_RADIANT) }
	local enemy = T.stub.teams[TEAM_DIRE][3]
	enemy._loc = T.stub.Vector(1600, 0, 0)
	local stepped = Cover.Think(bot, { lane = LANE_MID, allyCreeps = ours, enemyCreeps = {}, enemies = { enemy } })
	T.eq(stepped, true, "steps back")
	T.eq(#moves, 1, "one move order")
	local line = printed("ahead-of-wave why=hero")
	T.ok(line ~= nil and string.find(line, "ours=3 covering=0", 1, true) ~= nil, tostring(line))
	-- Back behind the wave: the step ends with a line.
	bot._loc = T.stub.Vector(400, 0, 0)
	T.stub.time = 201
	T.eq(Cover.Think(bot, { lane = LANE_MID, allyCreeps = ours, enemyCreeps = {}, enemies = { enemy } }), false)
	T.ok(printed("ahead-of-wave-end") ~= nil, "end line")
end)

T.test("lane cover: a timed last hit is not interrupted", function()
	local bot, Cover, creep, moves = setup()
	local ours = { creep(600, 0, TEAM_RADIANT) }
	local enemy = T.stub.teams[TEAM_DIRE][3]
	enemy._loc = T.stub.Vector(1500, 0, 0)
	local stepped =
		Cover.Think(bot, { lane = LANE_MID, allyCreeps = ours, enemyCreeps = {}, enemies = { enemy }, swing = true })
	T.eq(stepped, false)
	T.eq(#moves, 0, "no order")
	T.eq(printed("ahead-of-wave why="), nil, "no line")
end)
