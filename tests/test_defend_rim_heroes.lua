-- #294, game 122: one bot was sent alone to a high-ground rim the enemy five were walking to, behind their wave.
-- `rim.heroes` counts only heroes seen in the last 5s within 1600 of the rim, so the group read 0:
--   15:23-15:38 Keeper of the Light, bot rim (6241,3263), `base-assign ... heroes=0 need=1
--     assigned=keeper_of_the_light why=early` at t=923, dead at t=938 vs 3. The Radiant five had just taken the bot T2
--     (their own lines: Techies at 6000,-587, Death Prophet at 5869,-63 and 6349,-515 at t=912-915; T2 fell at t=922).
--   33:29 Huskar, top rim (3785,5685), `need=3 assigned=huskar why=pushed` at t=2009, dead t=2018; the aegis push
--     walked up the top lane (Dark Willow at 1286,5699 at t=2004-2007).
--   38:26 Templar Assassin, bot rim, `need=1 assigned=templar_assassin why=early` at t=2311, dead t=2322 alone vs 5.
-- Positions are read from the Radiant bots' own log lines (approximate: ward spots and push steps near the hero).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

local BOT_RIM = { x = 6241, y = 3263 }
local TOP_RIM = { x = 3785, y = 5685 }

T.test("rim heroes: the five behind their wave at the fallen bot T2 count for the bot rim (t=932)", function()
	local R = rules()
	-- nextEta=3 at t=932: the enemy front ~1000 below the rim.
	local front = { x = 6250, y = 2260 }
	local seen = {
		{ x = 6000, y = -587, age = 10 }, -- Techies at the T2 fall
		{ x = 5869, y = -63, age = 11 },
		{ x = 6349, y = -515, age = 10 },
		{ x = 6100, y = -300, age = 9 },
		{ x = -4000, y = 1000, age = 2 }, -- farming on the other side of the map
	}
	T.eq(R.RimHeroesOnWay(seen, front, BOT_RIM), 4, "four on the way, the farmer not")
	-- The old count: seen in the last 5s within 1600 of the rim.
	local old = 0
	for _, s in ipairs(seen) do
		if s.age < 5 and math.sqrt((s.x - BOT_RIM.x) ^ 2 + (s.y - BOT_RIM.y) ^ 2) <= 1600 then
			old = old + 1
		end
	end
	T.eq(old, 0, "rim.heroes read 0")
	-- A sighting too old says nothing about where they are now.
	T.eq(R.RimHeroesOnWay({ { x = 6000, y = -587, age = 40 } }, front, BOT_RIM), 0, "40s old")
	T.eq(R.RimHeroesOnWay(seen, nil, BOT_RIM), 0, "no front: only the rim itself")
end)

T.test("rim heroes: the aegis push walking up the top lane counts for the top rim (t=2009)", function()
	local R = rules()
	-- nextEta=5: the front ~1600 out from the rim.
	local front = { x = 2185, y = 5690 }
	local seen = {
		{ x = 1286, y = 5699, age = 2 }, -- Dark Willow
		{ x = 1000, y = 5600, age = 4 },
		{ x = 1500, y = 5800, age = 4 },
		{ x = 900, y = 5500, age = 6 },
	}
	T.eq(R.RimHeroesOnWay(seen, front, TOP_RIM), 4)
	T.eq(R.RimHeroesOnWay(seen, { x = 6250, y = 2260 }, BOT_RIM), 0, "not on the bot lane")
end)

T.test("rim heroes: 3+ on the way make the rim need everyone", function()
	local R = rules()
	T.eq(R.RimNeedWithHeroes("early", 1, 4), 5, "t=923: need=1 -> everyone")
	T.eq(R.RimNeedWithHeroes("pushed", 3, 4), 5, "t=2009: need=3 -> everyone")
	T.eq(R.RimNeedWithHeroes("early", 1, 2), 1, "two heroes: the creep count decides")
	T.eq(R.RimNeedWithHeroes(nil, 0, 5), 0, "no threat at the rim: nobody")
end)

local function bots(list)
	local out = {}
	for _, b in ipairs(list) do
		out[#out + 1] = { id = b[1], dist = { top = b[2], bot = b[3], base = b[4] } }
	end
	return out
end

T.test("rim heroes: everyone free goes together (t=923)", function()
	local R = rules()
	local five = bots({
		{ "keeper", 6000, 1800, 3000 },
		{ "huskar", 9000, 8000, 8600 },
		{ "lone_druid", 9000, 7500, 8000 },
		{ "templar", 7000, 6000, 5000 },
		{ "dazzle", 9500, 9000, 9000 },
	})
	local rims = {
		{ lane = "bot", why = "early", need = R.RimNeedWithHeroes("early", 1, 4), alive = true, heroesOnWay = 4 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, five, {})
	T.eq(count.bot, 5)
	local held = R.LoneRimHold(rims, assign, count)
	T.eq(next(held), nil, "five together: nobody held")
	T.eq(assign.keeper, "bot")
end)

T.test("rim heroes: the only free bot holds at the T4s instead of going alone (t=2311)", function()
	local R = rules()
	-- Huskar and Lone Druid kept on the top rim (its early wave), Templar Assassin the only free bot.
	local three = bots({
		{ "templar", 6000, 3694, 5000 },
		{ "huskar", 1000, 7000, 3000 },
		{ "lone_druid", 1200, 7000, 3000 },
	})
	local rims = {
		{ lane = "top", why = "early", need = 2, alive = true, heroesOnWay = 0 },
		{ lane = "bot", why = "early", need = R.RimNeedWithHeroes("early", 1, 5), alive = true, heroesOnWay = 5 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, three, { huskar = "top", lone_druid = "top" })
	T.eq(assign.templar, "bot", "before: sent alone")
	local held = R.LoneRimHold(rims, assign, count)
	T.eq(held.templar, "bot", "taken off the bot rim")
	T.eq(assign.templar, "base", "holds at the T4s")
	T.eq(count.bot, 0)
	T.eq(count.base, 1)
	T.eq(assign.huskar, "top", "the top rim keeps its two")
	-- Two together still go: the hold is for a lone bot only.
	rims[1].need = 0
	rims[1].alive = false
	assign, count = R.AssignRims(rims, three, {})
	T.eq(count.bot, 3)
	held = R.LoneRimHold(rims, assign, count)
	T.eq(next(held), nil)
end)

T.test("rim heroes: a lone bot on a rim with fewer than 3 on the way still goes", function()
	local R = rules()
	local one = bots({ { "keeper", 6000, 1800, 3000 } })
	local rims = {
		{ lane = "bot", why = "wave", need = 1, alive = true, heroesOnWay = 2 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, one, {})
	local held = R.LoneRimHold(rims, assign, count)
	T.eq(next(held), nil)
	T.eq(assign.keeper, "bot")
end)
