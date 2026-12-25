-- bots/lib/systems/ground_aoe_rules.lua and ground_aoe.lua after game 246 (PR #327): just past the edge of a Shrapnel
-- it left, a bot with only the slow left on it does not step out a second time (7 of the game's 63 step-outs); and a
-- chase is kept for a second after its last think, so one unread target does not walk the bot out (t=308, t=1327).
local T = ...

local SHRAPNEL = "modifier_sniper_shrapnel_slow"
local FREEZING_FIELD = "modifier_crystal_maiden_freezing_field_slow"

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_windrunner" })
	return require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- The [SHy-AOE] lines printed with this text in them.
local function printed(text)
	local lines = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "[SHy-AOE]", 1, true) and string.find(line, text, 1, true) then
			lines[#lines + 1] = line
		end
	end
	return lines
end

local function has(line, text)
	T.ok(line ~= nil and string.find(line, text, 1, true) ~= nil, text .. " in: " .. tostring(line))
end

T.test("ground aoe 246: just past the edge of the area it left, only slowed: out already", function()
	local R = rules()
	T.eq(R.AREAS[SHRAPNEL].linger, 2, "Shrapnel slow_duration 2 (game data 2026-12-11)")
	-- Where the second step-outs began, and the Shrapnel the same bot had stepped out of before.
	for _, s in ipairs({
		{ "windrunner t=68", -6088, 4535, -6148, 4958, 400 },
		{ "windrunner t=70", -5945, 4582, -6148, 4958, 400 },
		{ "keeper_of_the_light t=75", -5967, 4574, -6148, 4958, 400 },
		{ "keeper_of_the_light t=165", -6277, 4407, -6094, 4018, 400 },
		{ "windrunner t=167", -6113, 4449, -6094, 4018, 400 },
		{ "windrunner t=1083", -6182, 2761, -6422, 2321, 475 },
		{ "death_prophet t=1655", 6249, 3291, 5836, 3005, 475 },
	}) do
		local edge = dist(s[2], s[3], s[4], s[5]) - s[6] - R.BODY
		T.ok(edge > 0 and edge < 8, s[1] .. ": just past the edge, " .. edge)
		T.ok(R.LeftArea({ edge = edge, linger = 2 }), s[1] .. ": no second step")
	end
	T.ok(R.LeftArea({ edge = 60, linger = 2 }), "up to 60 past the edge")
	T.ok(not R.LeftArea({ edge = 61, linger = 2 }), "further off: a step-out")
	T.ok(not R.LeftArea({ edge = 3, linger = 2, lingered = true }), "slowed longer than the linger: something else")
	T.ok(not R.LeftArea({ edge = 3, linger = 0 }), "no linger (Static Storm): the modifier means inside")
	T.ok(not R.LeftArea({ linger = 2 }), "no area it stepped out of")
end)

T.test("ground aoe 246: inside the edge by distance, one zone read is not trusted (game 244 t=-26)", function()
	local R = rules()
	local edge = dist(1244, -594, 1143, -322) - 400 - R.BODY
	T.near(edge, -134, 1, "Earthshaker, inside a Shrapnel listed at t=-29 and t=-24")
	T.ok(not R.LeftArea({ edge = edge, linger = 2 }), "he steps out")
	T.ok(not R.LeftArea({ edge = -1, linger = 2 }))
	T.ok(R.LeftArea({ edge = 0, linger = 2 }), "at the edge: out")
end)

-- The module on the stub: the bot at 250,0 with the slow of a Shrapnel at 0,0 (radius 400, body 24: the edge is 424).
local function zone(x, y)
	return {
		location = Vector(x, y, 0),
		radius = 400,
		ability = {
			GetName = function()
				return "sniper_shrapnel"
			end,
		},
	}
end

local function stubGame(time, modifier)
	local bot = T.stub.reset({
		hero = "npc_dota_hero_windrunner",
		enemies = {
			"npc_dota_hero_sniper",
			"npc_dota_hero_crystal_maiden",
			"npc_dota_hero_axe",
			"npc_dota_hero_lina",
			"npc_dota_hero_zuus",
		},
		time = time,
	})
	local GroundAoe = require(GetScriptDirectory() .. "/lib/systems/ground_aoe")
	local game = { zones = { zone(0, 0) }, mode = BOT_MODE_LANING }
	bot._loc = Vector(250, 0, 0)
	bot.HasModifier = function(_, name)
		return name == (modifier or SHRAPNEL)
	end
	bot.GetActiveMode = function()
		return game.mode
	end
	bot.GetTarget = function()
		return game.target
	end
	GetAvoidanceZones = function()
		return game.zones
	end
	return bot, GroundAoe, game
end

-- The first step-out, cut short after half a second by Valve's evasive maneuvers (game 246 t=66).
local function cutStep(bot, GroundAoe, game)
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "the first step-out")
	T.stub.time = T.stub.time + 0.5
	game.mode = BOT_MODE_EVASIVE_MANEUVERS
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "cut short")
	T.ok(bot._aoeArea ~= nil, "the area is still kept")
	game.mode = BOT_MODE_LANING
	T.stub.printed = {}
end

T.test("ground aoe 246 on the stub: no second step-out from just outside, and the line counts it", function()
	local bot, GroundAoe, game = stubGame(66)
	cutStep(bot, GroundAoe, game)
	bot._loc = Vector(427, 0, 0)
	T.stub.time = 68
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "3 past the edge, slowed, no listed zone on it: no step")
	T.eq(#printed("step-out"), 0)
	T.eq(#printed("reason=edge"), 1)
	has(printed("reason=edge")[1], "at=step again=2.0 edge=3")
	T.stub.time = 70
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "the slow is not read again while it lingers")
	T.eq(#printed("reason=edge"), 1)
	-- Walked in again, turned back, and past the edge once more: the same area, the same answer.
	bot._loc = Vector(420, 0, 0)
	T.stub.time = 70.6
	GroundAoe.Tick(bot)
	T.eq(bot._aoeArea.turns, 1, "inside: the keep-out turns it back")
	bot._loc = Vector(427, 0, 0)
	T.stub.time = 70.7
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "out again: no step")
	T.eq(#printed("reason=edge"), 2)
	has(printed("reason=edge")[2], "again=4.7 edge=3")
end)

T.test("ground aoe 246 on the stub: a slow that outlasts the linger is stepped out of", function()
	local bot, GroundAoe, game = stubGame(66)
	cutStep(bot, GroundAoe, game)
	bot._loc = Vector(427, 0, 0)
	T.stub.time = 68
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil)
	T.stub.time = 70.6
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "never inside again, still slowed 2.6 s later: a step-out")
	has(printed("step-out")[1], "centre=- body=24 again=4.6 edge=3")
end)

T.test("ground aoe 246 on the stub: a second Shrapnel at the edge of the first is stepped out of", function()
	local bot, GroundAoe, game = stubGame(66)
	cutStep(bot, GroundAoe, game)
	bot._loc = Vector(427, 0, 0)
	game.zones = { zone(0, 0), zone(500, 0) }
	T.stub.time = 68
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "a listed zone holds it")
	T.eq(bot._aoeArea.x, 500, "the second one")
	T.eq(#printed("reason=edge"), 0)
end)

T.test("ground aoe 246 on the stub: other steps with no listed zone go on, and print again= and edge=", function()
	-- The zone is missing from one read while the bot is well inside it (game 244 t=-26).
	local bot, GroundAoe, game = stubGame(66)
	cutStep(bot, GroundAoe, game)
	bot._loc = Vector(290, 0, 0)
	game.zones = {}
	T.stub.time = 67.5
	GroundAoe.Tick(bot)
	-- Game 251 t=1151: a live area missing from one read. The bot keeps it and walks out from its centre.
	T.eq(bot._aoeStep, nil, "one missed read: no new step")
	T.eq(bot._aoeArea.turns, 1, "the keep-out walks it out")
	T.stub.time = 68
	GroundAoe.Tick(bot)
	T.eq(bot._aoeArea.turns, 2, "two missed reads: still kept")
	-- The third drops it. Still slowed inside its edge: out from the centre it knows, not 599 toward the fountain.
	T.stub.time = 68.5
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "inside by distance: a step-out")
	has(printed("step-out")[1], "src=last")
	has(printed("step-out")[1], "centre=0,0 body=24 again=2.5 edge=-134")
	T.near(bot._aoeStep.x, 524, 60, "to the near side, 100 past the radius and body")
	T.near(bot._aoeStep.y, 0, 60)
	T.near(bot._aoeArea.untilAt, bot._aoeLast.untilAt, 0.01)
	T.ok(bot._aoeArea.untilAt < 68.5 + 10, "the missed reads do not make the area last longer")
	-- More than 60 past the edge.
	bot, GroundAoe, game = stubGame(66)
	cutStep(bot, GroundAoe, game)
	bot._loc = Vector(500, 0, 0)
	T.stub.time = 68
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "76 past the edge: a step-out")
	has(printed("step-out")[1], "centre=- body=24 again=2.0 edge=76")
end)

T.test("ground aoe 246 on the stub: Freezing Field with Crystal Maiden not seen is stepped out of", function()
	-- The engine lists no zone for it (0 of 49 step-outs in game 249), so no listed zone does not mean outside.
	local bot, GroundAoe = stubGame(100, FREEZING_FIELD)
	bot._loc = Vector(837, 0, 0)
	bot._aoeLast = { modifier = FREEZING_FIELD, x = 0, y = 0, radius = 810, body = 24, at = 98, untilAt = 108 }
	bot._aoeArea = {
		modifier = FREEZING_FIELD,
		ability = "crystal_maiden_freezing_field",
		x = 0,
		y = 0,
		radius = 810,
		body = 24,
		untilAt = 108,
		zone = false,
		src = "caster-centre",
		checkAt = 200,
		turns = 0,
	}
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "3 past where she was: a step-out")
	has(printed("step-out")[1], "again=2.0 edge=3")
end)

T.test("ground aoe 246: a chase is kept for 1 s after the last think it was true", function()
	local R = rules()
	T.ok(R.ChaseKept({ now = 1327.1, lastAt = 1327 }))
	T.ok(R.ChaseKept({ now = 1328, lastAt = 1327 }), "1 s")
	T.ok(not R.ChaseKept({ now = 1328.1, lastAt = 1327 }), "longer: over")
	T.ok(not R.ChaseKept({ now = 1327 }), "never chased")
	T.eq(select(2, R.MayStep({ chaseKept = true })), "chase-kept")
	T.eq(select(2, R.MayStep({ chasing = true, chaseKept = true })), "chase", "chasing now")
	T.eq(select(2, R.MayStep({ retreating = true, chaseKept = true })), "retreat", "any other reason is named first")
	T.ok(R.MayStep({ chaseKept = false }), "no chase in the last second: steps out")
end)

T.test("ground aoe 246 on the stub: one unread target does not walk a chasing bot out (t=1327)", function()
	local bot, GroundAoe, game = stubGame(1327)
	local sniper = T.stub.teams[TEAM_DIRE][1]
	game.mode, game.target = BOT_MODE_ATTACK, sniper
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "chasing Sniper through his Shrapnel")
	T.eq(#printed("reason=chase mode="), 1)
	game.target = nil
	T.stub.time = 1327.1
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "the target not read for one think: still a chase")
	has(printed("reason=chase-kept")[1], "at=step ago=0.1")
	game.target = sniper
	T.stub.time = 1327.5
	GroundAoe.Tick(bot)
	game.target = nil
	T.stub.time = 1328.4
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "0.9 s after the last think with a target")
	T.eq(#printed("reason=chase-kept"), 1, "one line in 5 s")
	T.stub.time = 1328.6
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "1.1 s: no chase any more, a step-out")
end)

T.test("ground aoe 246 on the stub: a mode flip ends the chase after 1 s, a dead target at once", function()
	-- Game 246 t=308: Keeper of the Light, from attack to another mode in the same second.
	local bot, GroundAoe, game = stubGame(308)
	game.mode, game.target = BOT_MODE_ATTACK, T.stub.teams[TEAM_DIRE][1]
	GroundAoe.Tick(bot)
	game.mode, game.target = BOT_MODE_PUSH_TOWER_MID, nil
	T.stub.time = 308.2
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "another mode for a moment")
	has(printed("reason=chase-kept")[1], "ago=0.2")
	T.stub.time = 309.2
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "still the other mode 1.2 s later: a step-out")
	-- Game 249 t=2106-2107: the chased hero died, so leaving the area was right.
	bot, GroundAoe, game = stubGame(2106)
	local sniper = T.stub.teams[TEAM_DIRE][1]
	game.mode, game.target = BOT_MODE_ATTACK, sniper
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "chasing")
	sniper._alive = false
	game.target = nil
	T.stub.time = 2106.1
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "the target is dead: a step-out")
	T.eq(#printed("reason=chase-kept"), 0)
end)

T.test("ground aoe 246 on the stub: a kept chase is not turned back at the edge either", function()
	local bot, GroundAoe, game = stubGame(1327)
	cutStep(bot, GroundAoe, game)
	game.mode, game.target = BOT_MODE_ATTACK, T.stub.teams[TEAM_DIRE][1]
	T.ok(not GroundAoe.KeepOutThink(bot, 1328), "chasing back in")
	game.target = nil
	T.ok(not GroundAoe.KeepOutThink(bot, 1328.5), "a moment without a target")
	has(printed("reason=chase-kept")[1], "at=keep-out ago=0.5")
	T.ok(GroundAoe.KeepOutThink(bot, 1329.1), "1.1 s: turned back")
end)
