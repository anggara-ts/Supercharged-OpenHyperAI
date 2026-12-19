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
