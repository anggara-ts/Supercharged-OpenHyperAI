-- bots/lib/systems/ground_aoe_rules.lua: step out of a lingering enemy ground area (PR #327, live game 5037a70 63:19:
-- Primal Beast and Bloodseeker stood in Sniper's Shrapnel).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

T.test("ground aoe: the lineup decides which modifiers are read", function()
	local R = rules()
	T.eq(#R.Sources({ "npc_dota_hero_lion", "npc_dota_hero_axe" }), 0, "no caster: nothing to read")
	local list = R.Sources({ "npc_dota_hero_sniper", "npc_dota_hero_lion" })
	T.eq(#list, 1, "Sniper: one")
	T.eq(list[1], "modifier_sniper_shrapnel_slow")
	T.eq(#R.Sources({ "npc_dota_hero_rubick" }), 3, "Rubick can steal any of them")
	T.eq(R.AREAS.modifier_sniper_shrapnel_slow.radius, 475, "Shrapnel radius 400-475 (game data 2026-12-11)")
end)

T.test("ground aoe: never steps while casting, fighting a hero, holding still or Ruptured", function()
	local R = rules()
	T.ok(R.MayStep({}), "standing in a push hold: step")
	T.eq(select(2, R.MayStep({ casting = true })), "casting")
	T.eq(select(2, R.MayStep({ channelling = true })), "channel")
	T.eq(select(2, R.MayStep({ holdStill = true })), "hold-still")
	T.eq(select(2, R.MayStep({ ruptured = true })), "rupture")
	T.eq(select(2, R.MayStep({ attackingHero = true })), "fight")
	T.eq(select(2, R.MayStep({ retreating = true })), "retreat")
	T.eq(select(2, R.MayStep({ magicImmune = true })), "immune")
	T.eq(select(2, R.MayStep({ sieging = true })), "siege", "hitting a tower in range: the push decides")
end)

T.test("ground aoe: step away from the caster by radius + 100 (live game 5037a70 t=3798)", function()
	local R = rules()
	-- Bloodseeker at (6230, 3411) in the Dire base, Sniper at the Ancient side (5400, 4800).
	local s =
		{ bot = { x = 6230, y = 3411 }, radius = 475, caster = { x = 5400, y = 4800 }, back = { x = -7000, y = -6500 } }
	local x, y, from = R.StepOutPoint(s)
	T.eq(from, "caster")
	T.near(dist(x, y, 6230, 3411), 575, 0.01, "radius + 100 from the bot")
	T.ok(dist(x, y, 5400, 4800) > dist(6230, 3411, 5400, 4800), "further from the caster")
end)

T.test("ground aoe: with the centre known, the nearest point outside it", function()
	local R = rules()
	local x, y, from = R.StepOutPoint({ bot = { x = 100, y = 0 }, radius = 810, centre = { x = 0, y = 0 } })
	T.eq(from, "zone")
	T.near(x, 910, 0.01, "radius + 100 from the centre, on the bot's side")
	local _, _, casterFrom = R.StepOutPoint({
		bot = { x = 100, y = 0 },
		radius = 810,
		centre = { x = 0, y = 0 },
		centreFrom = "caster-centre",
	})
	T.eq(casterFrom, "caster-centre", "Freezing Field: the centre is Crystal Maiden, not a listed zone")
	T.near(y, 0, 0.01)
end)

T.test("ground aoe: no caster seen: toward our fountain; a tower's reach turns the step", function()
	local R = rules()
	local x, y, from = R.StepOutPoint({ bot = { x = 0, y = 0 }, radius = 475, back = { x = -5000, y = 0 } })
	T.eq(from, "back")
	T.near(x, -575, 0.01)
	T.near(y, 0, 0.01)
	-- A tower right behind the bot's back point: the step turns 45 degrees.
	local tx, ty = R.StepOutPoint({
		bot = { x = 0, y = 0 },
		radius = 475,
		back = { x = -5000, y = 0 },
		towers = { { x = -575, y = 0, reach = 300 } },
	})
	T.ok(dist(tx, ty, -575, 0) > 300, "outside the tower's reach")
	T.near(dist(tx, ty, 0, 0), 575, 0.01, "still radius + 100 away")
	local none = R.StepOutPoint({
		bot = { x = 0, y = 0 },
		radius = 475,
		back = { x = -5000, y = 0 },
		passable = function()
			return false
		end,
	})
	T.eq(none, nil, "nowhere passable: no step")
end)

T.test("ground aoe: the step takes the walk plus a second, at most 3 s", function()
	local R = rules()
	T.near(R.StepSeconds(575, 300), 575 / 300 + 1, 0.001)
	T.eq(R.StepSeconds(5000, 300), 3)
end)

-- #87 triage: a Shrapnel step-out during a walk home went deeper into their base. Headless game 294 t=4174: Primal
-- Beast (Dire, window-end walk to 5528,5000) at -4776,-4116 stepped out of the Shrapnel at -4630,-3958 to -5038,-4397;
-- game 285 t=2911: Earthshaker (walk to 2991,2550) from -4102,-4524 out of -4090,-4655 to -4473,-5115, dead at t=2919.
T.test("ground aoe: a walk home steps out on the goal's side (headless games 285 and 294)", function()
	local R = rules()
	local bot, centre, goal = { x = -4776, y = -4116 }, { x = -4630, y = -3958 }, { x = 5528, y = 5000 }
	local x, y = R.StepOutPoint({ bot = bot, radius = 475, body = 24, centre = centre })
	T.near(x, -5038, 2, "no goal: the nearest edge, as in the game")
	T.near(y, -4397, 2)
	x, y = R.StepOutPoint({ bot = bot, radius = 475, body = 24, centre = centre, goal = goal })
	T.ok(x ~= nil, "a point on the goal's side")
	T.ok(dist(x, y, goal.x, goal.y) < dist(bot.x, bot.y, goal.x, goal.y), "nearer home than the bot")
	T.ok(dist(x, y, centre.x, centre.y) >= 475 + 24, "out of the area")
	-- Earthshaker's step lay behind him as seen from his goal: never with a goal.
	local esBot, esGoal = { x = -4102, y = -4524 }, { x = 2991, y = 2550 }
	local gx, gy = esGoal.x - esBot.x, esGoal.y - esBot.y
	T.ok((-4473 - esBot.x) * gx + (-5115 - esBot.y) * gy < 0, "the game's point was away from home")
	-- Every goal-side point toward an enemy hero: no step, the walk goes on through the area.
	local _, _, _, why = R.StepOutPoint({
		bot = esBot,
		radius = 475,
		body = 24,
		centre = { x = -4090, y = -4655 },
		goal = esGoal,
		-- An enemy hero 3000 ahead on his way home: every goal-side point is nearer to it.
		enemies = { { x = -1978, y = -2406 } },
	})
	T.eq(why, "cornered", "no point behind him")
	-- No centre: the fallback walks toward the goal, not the fountain.
	x, y = R.StepOutPoint({ bot = bot, radius = 475, body = 24, back = { x = -7000, y = -6500 }, goal = goal })
	T.ok(x ~= nil and dist(x, y, goal.x, goal.y) < dist(bot.x, bot.y, goal.x, goal.y), "toward the goal")
end)

-- PR #327 item 65, headless game 321 t=901: Beastmaster (Dire, goal=retreat to our fountain) at 826,503 in a Shrapnel
-- at 700,649 stepped to 295,1090, the 90-degree turn from the centre-to-goal line (0 and +-45 blocked in the game), a
-- 792 step that ended farther from the fountain. The old check (not behind the bot) let it through.
T.test("ground aoe: a walk home never takes a sideways step that gains nothing (headless game 321)", function()
	local R = rules()
	local bot, centre, goal = { x = 826, y = 503 }, { x = 700, y = 649 }, { x = 6928, y = 6372 }
	local gx, gy = goal.x - bot.x, goal.y - bot.y
	T.ok((295 - bot.x) * gx + (1090 - bot.y) * gy > 0, "the game's point was not behind him (the old check)")
	T.ok(dist(295, 1090, goal.x, goal.y) > dist(bot.x, bot.y, goal.x, goal.y), "the game's point was farther home")
	-- Blocked within 50 degrees of the centre-to-goal line, as the game's 0 and +-45 turns were.
	local goalAngle = math.atan2(goal.y - centre.y, goal.x - centre.x)
	local function passable(px, py)
		local turn = math.abs(math.atan2(py - centre.y, px - centre.x) - goalAngle)
		turn = math.min(turn, 2 * math.pi - turn)
		return turn > math.rad(50)
	end
	local s = { bot = bot, radius = 475, body = 24, centre = centre, goal = goal, passable = passable }
	local x, y, _, why = R.StepOutPoint(s)
	T.ok(x == nil or (math.abs(x - 295) > 5 or math.abs(y - 1090) > 5), "not the game's sideways point")
	if x ~= nil then
		local gain = dist(bot.x, bot.y, goal.x, goal.y) - dist(x, y, goal.x, goal.y)
		T.ok(gain >= R.GOAL_PROGRESS * dist(x, y, bot.x, bot.y), "nearer home by the share of the step")
		T.ok(dist(x, y, centre.x, centre.y) >= 475 + 24, "out of the area")
	else
		T.eq(why, "no-point", "no way home out of it: the walk goes on through the area")
	end
	-- Nothing blocked: the step goes out on the goal's side as before.
	s.passable = nil
	x, y = R.StepOutPoint(s)
	T.ok(x ~= nil, "a point")
	T.ok(
		dist(bot.x, bot.y, goal.x, goal.y) - dist(x, y, goal.x, goal.y) >= R.GOAL_PROGRESS * dist(x, y, bot.x, bot.y),
		"nearer home"
	)
end)
