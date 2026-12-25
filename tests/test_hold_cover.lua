-- bots/lib/systems/hold_cover_rules.lua and hold_cover.lua (#294): a bot that waits on a defend step attacks the enemy
-- hero who is on an ally near it. Maintainer, 2026-12-25: "bot should cover nearby ally even when waiting behind
-- tower/ancient".
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_primal_beast" })
	return require(GetScriptDirectory() .. "/lib/systems/hold_cover_rules")
end

T.test("hold cover: which defend steps are a wait", function()
	local R = rules()
	T.eq(R.Kind("lane-hold", "board-hold"), "lane")
	T.eq(R.Kind("forecast-hold", "wait"), "lane")
	T.eq(R.Kind("ancient-heroes", "lone-hold"), "base")
	T.eq(R.Kind("hg-spot", "base-assigned+wave-unsafe"), "base")
	T.eq(R.Kind("group-up", "hold"), "base")
	T.eq(R.Kind("wave-hit", "lane-defend/walk"), "lane", "a creep hit on the walk")
	T.eq(R.Kind("back-off", "hit-outnumbered"), nil, "a retreat")
	T.eq(R.Kind("last-stand", "hurt-fountain"), nil)
	T.eq(R.Kind("group-up", "outnumbered-fallback"), nil)
	T.eq(R.Kind("hg-fight", "leash-back"), nil)
	T.eq(R.Kind("lane-hold", "board-wait"), nil, "a go's wait ends within a second")
	T.eq(R.Kind("lane-fight", "heroes-at-building"), nil)
	T.eq(R.Kind(nil, nil), nil)
end)

T.test("hold cover: when a waiting bot goes, and when not", function()
	local R = rules()
	-- Game 242 t=758: Primal Beast on mid's forecast hold, Puck at 0.19 HP 300 from him, Death Prophet alone on him.
	local function read(changes)
		local s = { kind = "lane", hp = 0.8, allyHp = 0.19, foe = true, foeDist = 300, enemies = 1, allies = 2 }
		for key, value in pairs(changes or {}) do
			s[key] = value
		end
		return s
	end
	local function why(changes)
		return select(2, R.Decide(read(changes)))
	end
	T.eq((R.Decide(read())), true)
	T.eq(why({ hp = 0.35 }), "hp", "he is low himself")
	T.eq(why({ enemies = 3 }), "outnumbered", "three against two on a lane")
	T.eq(why({ enemies = 3, kind = "base" }), "cover", "one more of them in the base")
	T.eq(why({ enemies = 4, kind = "base" }), "outnumbered", "two more")
	T.eq((R.Decide(read({ foe = false }))), false)
	T.eq(why({ foe = false }), "far", "he stands past the leash")
	local s = read()
	s.foeDist = nil
	T.eq(select(2, R.Decide(s)), "unseen", "nobody in sight hits him")
	-- A shot from 900 at a healthy ally is a poke; the same shot at one who is stunned or fights is not.
	T.eq(why({ allyHp = 0.9, foeDist = 900 }), "poke")
	T.eq(why({ allyHp = 0.9, foeDist = 900, disabled = true }), "cover")
	T.eq(why({ allyHp = 0.9, foeDist = 900, fighting = true }), "cover")
	T.eq(why({ allyHp = 0.9, foeDist = 400 }), "cover", "he is on him")
end)

T.test("hold cover: what ends a running cover", function()
	local R = rules()
	local function why(changes)
		local s = { alive = true, seen = true, inLeash = true, hp = 0.5, left = 1 }
		for key, value in pairs(changes or {}) do
			s[key] = value
		end
		return R.EndWhy(s)
	end
	T.eq(why(), nil, "goes on")
	T.eq(why({ alive = false }), "dead")
	T.eq(why({ seen = false }), "lost")
	T.eq(why({ inLeash = false }), "far")
	T.eq(why({ hp = 0.2 }), "hp")
	T.eq(why({ hp = 0.3 }), nil, "0.3 does not start one, but ends none")
	T.eq(why({ left = 0 }), "quiet")
end)

local function lines(pattern)
	local count, last = 0, nil
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			count, last = count + 1, line
		end
	end
	return count, last
end

local function hitBy(ally, enemy)
	ally.WasRecentlyDamagedByAnyHero = function()
		return enemy ~= nil
	end
	ally.WasRecentlyDamagedByHero = function(_, unit)
		return enemy ~= nil and unit == enemy
	end
end

-- The bot waits at (0, 0); the first ally stands at allyLoc, the first enemy at foeLoc and hits him; the rest are far.
local function scene(allyLoc, foeLoc, time)
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = time or 758 })
	local Cover = require(GetScriptDirectory() .. "/lib/systems/hold_cover")
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		ours[i]._loc = Vector(-6000 + 100 * i, -9000, 0)
		theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
	end
	bot._loc = Vector(0, 0, 0)
	ours[2]._loc, theirs[1]._loc = allyLoc, foeLoc
	ours[2]._hp = 0.19 * ours[2]._maxHp
	hitBy(ours[2], theirs[1])
	return Cover, bot, ours, theirs
end
local WAIT = Vector(50, 0, 0)

T.test("hold cover: a holder goes for the hero on his ally, and back when it is over (game 242 t=758)", function()
	local Cover, bot, ours, theirs = scene(Vector(290, 0, 0), Vector(520, 180, 0))
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	T.eq(Fu.IsGoingOnSomeone(bot), false, "a waiting defender")
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", WAIT, 758), theirs[1])
	T.eq(Fu.IsGoingOnSomeone(bot), true, "spells and items as in the attack mode")
	local count, line = lines("hold%-cover step=")
	T.eq(count, 1)
	T.ok(string.find(line, "step=forecast-hold why=hold-only", 1, true) ~= nil, line)
	T.ok(string.find(line, "allyHp=0.19 allyDist=290", 1, true) ~= nil, line)
	T.ok(string.find(line, "src=hit", 1, true) ~= nil and string.find(line, "enemies=1 allies=2", 1, true) ~= nil, line)
	-- No hit for a moment: the cover runs 2 s past the last look that wanted it, then the wait again.
	hitBy(ours[2], nil)
	Stub.time = 759
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", WAIT, 759), theirs[1], "still on him")
	Stub.time = 759.9
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", WAIT, 759.9), theirs[1])
	Stub.time = 760.1
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", WAIT, 760.1), nil)
	T.eq(lines("hold%-cover%-end why=quiet"), 1)
	T.eq(Fu.IsGoingOnSomeone(bot), false)
	T.eq(lines("hold%-cover step="), 1, "one line per cover")
end)

T.test("hold cover: a dead enemy, a step that already fights and the leash end it", function()
	local Cover, bot, ours, theirs = scene(Vector(290, 0, 0), Vector(520, 180, 0))
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 758), theirs[1])
	theirs[1]._alive = false
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 758.1), nil)
	T.eq(lines("hold%-cover%-end why=dead"), 1)
	theirs[1]._alive = true
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 758.2), theirs[1], "looks again at once")
	T.eq(Cover.Target(bot, "lane-fight", "board", "attack", theirs[1], 758.3), nil, "the step attacks him itself")
	T.eq(lines("hold%-cover%-end why=step"), 1)
	-- He runs: past 1200 from the waiting spot the bot lets him go, and does not start again from where it stands.
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 758.4), theirs[1])
	theirs[1]._loc = Vector(1300, 0, 0)
	bot._loc, ours[2]._loc = Vector(900, 0, 0), Vector(1100, 0, 0)
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 758.5), nil)
	T.eq(lines("hold%-cover%-end why=far"), 1)
	T.eq(Cover.Target(bot, "lane-hold", "board-hold", "move", WAIT, 760), nil, "back to the wait first")
end)

T.test("hold cover: a bot by the Ancient goes to the rim, but not into two more of them", function()
	local ancient = Vector(-5920, -5352, 0)
	local ally, foe = Vector(-5000, -4300, 0), Vector(-4850, -4150, 0)
	local Cover, bot, _, theirs = scene(ally, foe, 3130)
	Stub.ancients[TEAM_RADIANT] = Stub.newUnit({
		name = "npc_dota_goodguys_fort",
		team = TEAM_RADIANT,
		loc = ancient,
		hero = false,
	})
	bot._loc = Vector(-6050, -5500, 0)
	T.eq(Cover.Target(bot, "ancient-heroes", "lone-hold", "attack-move", ancient, 3130), theirs[1], "1600 away")
	bot._holdCover, bot._holdCoverLookAt = nil, nil
	for i = 2, 4 do
		theirs[i]._loc = Vector(-4700, -4100 + 50 * i, 0)
	end
	T.eq(Cover.Target(bot, "ancient-heroes", "lone-hold", "attack-move", ancient, 3131), nil, "four on two")
	local count, line = lines("hold%-cover%-skip")
	T.eq(count, 1)
	T.ok(string.find(line, "why=outnumbered:lone-hold", 1, true) ~= nil, line)
	Cover.Target(bot, "ancient-heroes", "lone-hold", "attack-move", ancient, 3132)
	T.eq(lines("hold%-cover%-skip"), 1, "at most every 5 s")
end)

T.test("hold cover: the defend Think gives the order (a group-up next to an ally who is hit)", function()
	local _, bot, ours, theirs = scene(Vector(900, 0, 0), Vector(1100, 0, 0), 2500)
	Stub.ancients[TEAM_RADIANT] = Stub.newUnit({
		name = "npc_dota_goodguys_fort",
		team = TEAM_RADIANT,
		loc = Vector(-800, -800, 0),
		hero = false,
	})
	_G.GetBarracks = function()
		return nil
	end
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = { "move", loc }
	end
	bot.Action_AttackMove = function(_, loc)
		orders[#orders + 1] = { "attack-move", loc }
	end
	bot.Action_AttackUnit = function(_, unit)
		orders[#orders + 1] = { "attack", unit }
	end
	bot._defendGroupUpUntil, bot._defendGroupUpPoint = 2520, Vector(100, 0, 0)
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	Defend.DefendThink(bot, LANE_MID)
	T.eq(#orders, 1, "one order")
	T.eq(orders[1][1], "attack")
	T.eq(orders[1][2], theirs[1], "the hero on his ally")
	local _, line = lines("hg%-step step=cover")
	T.ok(line ~= nil and string.find(line, "why=group-up/hold", 1, true) ~= nil, tostring(line))
	T.eq(lines("hold%-cover%-error"), 0)
	-- Nobody hits him any more and the cover ran out: the wait again.
	hitBy(ours[2], nil)
	Stub.time = 2503
	Defend.DefendThink(bot, LANE_MID)
	T.eq(orders[2][1], "attack-move", "back to the group-up")
end)
