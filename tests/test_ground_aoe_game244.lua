-- bots/lib/systems/ground_aoe_rules.lua and ground_aoe.lua after game 244 (PR #327). Maintainer, 2026-12-24: "it might
-- be reasonable to get back into sharpnel, eg when the path is safer or bots are chasing back enemy core that almost
-- died. except when you can really tell the cases", and "escaping second sharpnel could corner the target hero between 2
-- sharpnels". The edge counts the body, a chase goes through, a long keep-out gives up, a step never goes into another
-- area or toward an enemy hero (cornered: no step).
local T = ...

local SHRAPNEL = "modifier_sniper_shrapnel_slow"

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	return require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- The first [SHy-AOE] line printed with this word in it.
local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "[SHy-AOE]", 1, true) and string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test("ground aoe 244: the edge counts the bot's body", function()
	local R = rules()
	T.eq(R.Body(nil), 24, "no body read: 24")
	T.eq(R.Body(0), 24, "0: 24")
	T.eq(R.Body(32), 32)
	T.ok(R.KeepOut({ dist = 410, radius = 400, body = 24 }), "410 from a 400 area with a 24 body: inside")
	T.ok(not R.KeepOut({ dist = 410, radius = 400 }), "no body given: 0, outside the radius")
	T.ok(R.KeepOut({ dist = 500, lastDist = 510, radius = 400, body = 24 }), "walking in within radius + body + 100")
	T.ok(not R.KeepOut({ dist = 530, lastDist = 540, radius = 400, body = 24 }), "past radius + body + 100: nothing")
	local x, y = R.StepOutPoint({ bot = { x = 100, y = 0 }, radius = 400, body = 24, centre = { x = 0, y = 0 } })
	T.near(x, 524, 0.01, "the step point is radius + body + 100")
	T.near(y, 0, 0.01)
end)

T.test("ground aoe 244: attack mode with a hero target goes through (chase)", function()
	local R = rules()
	T.eq(select(2, R.MayStep({ chasing = true })), "chase")
	T.eq(select(2, R.MayStep({ attackingHero = true, chasing = true })), "fight", "a hit already landing: fight")
	T.eq(select(2, R.MayStep({ casting = true, chasing = true })), "casting")
end)

T.test("ground aoe 244: a keep-out lets go after 2 s of turn-backs in a row", function()
	local R = rules()
	local since, release = R.KeepOutRow({ now = 100 })
	T.eq(since, 100, "the first turn-back starts a row")
	T.ok(not release)
	since, release = R.KeepOutRow({ now = 101.9, since = 100, lastAt = 101.6 })
	T.eq(since, 100)
	T.ok(not release, "1.9 s: still held")
	since, release = R.KeepOutRow({ now = 102, since = 100, lastAt = 101.9 })
	T.ok(release, "2 s in a row: let go")
	since, release = R.KeepOutRow({ now = 102, since = 100, lastAt = 101.4 })
	T.eq(since, 102, "a gap over 0.5 s starts a new row")
	T.ok(not release)
end)

T.test("ground aoe 244: a repeat of one area prints again= and edge=", function()
	local R = rules()
	local last = { modifier = SHRAPNEL, x = 0, y = 0, at = 100, untilAt = 110 }
	local again, edge = R.Repeat({
		last = last,
		now = 105,
		modifier = SHRAPNEL,
		centre = { x = 50, y = 0 },
		dist = 410,
		radius = 400,
		body = 24,
		match = 100,
	})
	T.near(again, 5, 0.001)
	T.near(edge, -14, 0.001, "410 - 400 - 24")
	T.eq(
		R.Repeat({ last = last, now = 105, modifier = SHRAPNEL, centre = { x = 300, y = 0 }, match = 100 }),
		nil,
		"another centre"
	)
	T.eq(
		R.Repeat({ last = last, now = 110, modifier = SHRAPNEL, centre = { x = 0, y = 0 }, match = 100 }),
		nil,
		"area over"
	)
	T.eq(
		R.Repeat({ last = last, now = 105, modifier = "modifier_disruptor_static_storm", centre = { x = 0, y = 0 } }),
		nil,
		"another kind of area"
	)
	T.eq(R.Repeat({ last = nil, now = 105, modifier = SHRAPNEL, centre = { x = 0, y = 0 } }), nil, "no step before")
end)

-- Two Shrapnels side by side: A at 0,0 (the bot's, at 250,0) and B at 700,0, both radius 400.
local AREA_B = { x = 700, y = 0, radius = 400 }

T.test("ground aoe 244: two areas side by side: the step goes to the open side, never into the second", function()
	local R = rules()
	local x, y, from = R.StepOutPoint({
		bot = { x = 250, y = 0 },
		radius = 400,
		body = 24,
		centre = { x = 0, y = 0 },
		areas = { AREA_B },
	})
	T.eq(from, "zone")
	T.ok(dist(x, y, AREA_B.x, AREA_B.y) > AREA_B.radius + 24 + 100, "outside B's radius + body + 100")
	T.near(dist(x, y, 0, 0), 524, 0.01, "still at A's edge")
	T.ok(x < 250, "not toward B")
end)

T.test("ground aoe 244: two areas and an enemy hero on the open side: cornered, no step", function()
	local R = rules()
	local x, _, _, why = R.StepOutPoint({
		bot = { x = 250, y = 0 },
		radius = 400,
		body = 24,
		centre = { x = 0, y = 0 },
		back = { x = -6619, y = -6336 },
		areas = { AREA_B },
		enemies = { { x = -600, y = 0 } },
	})
	T.eq(x, nil, "no step")
	T.eq(why, "cornered")
	local _, _, _, blocked = R.StepOutPoint({
		bot = { x = 0, y = 0 },
		radius = 475,
		passable = function()
			return false
		end,
		back = { x = -5000, y = 0 },
	})
	T.eq(blocked, "no-point", "only unwalkable ground: not cornered")
end)

-- The module on the stub: zones A and B listed, the bot in A with Shrapnel's slow.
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

local function stubGame(time)
	local bot = T.stub.reset({
		hero = "npc_dota_hero_earthshaker",
		enemies = {
			"npc_dota_hero_sniper",
			"npc_dota_hero_lion",
			"npc_dota_hero_axe",
			"npc_dota_hero_lina",
			"npc_dota_hero_zuus",
		},
		time = time,
	})
	local GroundAoe = require(GetScriptDirectory() .. "/lib/systems/ground_aoe")
	bot._loc = Vector(250, 0, 0)
	bot.HasModifier = function(_, name)
		return name == SHRAPNEL
	end
	GetAvoidanceZones = function()
		return { zone(0, 0), zone(700, 0) }
	end
	return bot, GroundAoe
end

local function clearStep(bot)
	bot._aoeStep, bot._aoeArea, bot._aoeAfter, bot._aoeSkipLogAt = nil, nil, nil, nil
end

T.test("ground aoe 244 on the stub: step-out away from B, a repeat, cornered by an enemy hero", function()
	local bot, GroundAoe = stubGame(100)
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "stepped out")
	T.ok(dist(bot._aoeStep.x, bot._aoeStep.y, 700, 0) > 524, "not into B")
	local line = printed("step-out")
	T.ok(line ~= nil, "a step-out line")
	T.ok(string.find(line, "body=24 again=-1 edge=- target=-", 1, true) ~= nil, "first step of A: " .. tostring(line))
	T.eq(#bot._aoeArea.others, 1, "B is the other area")
	-- The same area again 4 s later from the same spot.
	clearStep(bot)
	T.stub.printed = {}
	T.stub.time = 104
	GroundAoe.Tick(bot)
	line = printed("step-out")
	T.ok(line ~= nil and string.find(line, "again=4.0 edge=-174", 1, true) ~= nil, "a repeat: " .. tostring(line))
	-- An enemy hero west of A: every way out is into B or toward it.
	clearStep(bot)
	T.stub.printed = {}
	T.stub.time = 112
	T.stub.teams[TEAM_DIRE][2]._loc = Vector(-600, 0, 0)
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "cornered: no step, the bot walks on")
	line = printed("skip")
	T.ok(line ~= nil and string.find(line, "reason=cornered", 1, true) ~= nil, "cornered skip: " .. tostring(line))
end)

T.test("ground aoe 244 on the stub: a long keep-out is released, then no step-out from that area", function()
	local bot, GroundAoe = stubGame(808)
	bot._aoeArea = {
		modifier = SHRAPNEL,
		ability = "sniper_shrapnel",
		x = 0,
		y = 0,
		radius = 400,
		untilAt = 815,
		zone = false,
		src = "zone",
		checkAt = 0,
		turns = 0,
	}
	for _, now in ipairs({ 808, 808.4, 808.8, 809.2, 809.6 }) do
		T.ok(GroundAoe.KeepOutThink(bot, now), "turned back at " .. now)
	end
	T.ok(not GroundAoe.KeepOutThink(bot, 810), "2 s in a row: let go")
	T.ok(bot._aoeArea.accepted, "the area is accepted")
	local line = printed("keep-out-release")
	T.ok(line ~= nil and string.find(line, "held=2.0 turns=5", 1, true) ~= nil, "release line: " .. tostring(line))
	T.ok(not GroundAoe.KeepOutThink(bot, 810.2), "no keep-out after the release")
	-- Inside A with the slow: no step-out from the accepted area.
	bot._aoeArea.zone = true
	bot._aoeArea.checkAt = 811
	T.stub.time = 810.3
	GroundAoe.Tick(bot)
	T.eq(bot._aoeStep, nil, "no step-out from the accepted area")
	T.ok(printed("reason=accepted") ~= nil, "skip reason=accepted")
	-- In B (another centre): stepped out as before.
	bot._aoeAfter, bot._aoeSkipLogAt = nil, nil
	bot._loc = Vector(700, 100, 0)
	T.stub.time = 810.4
	GroundAoe.Tick(bot)
	T.ok(bot._aoeStep ~= nil, "another area: step-out")
end)

T.test("ground aoe 244 on the stub: attack mode with a hero target is not turned back (chase)", function()
	local bot, GroundAoe = stubGame(808)
	local sniper = T.stub.teams[TEAM_DIRE][1]
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetTarget = function()
		return sniper
	end
	bot._aoeArea = {
		modifier = SHRAPNEL,
		ability = "sniper_shrapnel",
		x = 0,
		y = 0,
		radius = 400,
		untilAt = 815,
		zone = false,
		src = "zone",
		checkAt = 0,
		turns = 0,
	}
	T.ok(not GroundAoe.KeepOutThink(bot, 808), "chasing Sniper: not turned back")
	local line = printed("skip")
	T.ok(line ~= nil and string.find(line, "reason=chase", 1, true) ~= nil, "skip reason=chase: " .. tostring(line))
	T.ok(string.find(line, "at=keep-out", 1, true) ~= nil)
end)
