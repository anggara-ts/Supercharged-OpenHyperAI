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

T.test("rim heroes: five assigned, one at the rim: all wait at the T4s, then go together (t=932)", function()
	local R = rules()
	-- `hg-step ... toSpot=` at t=932-934: Keeper 544, Templar Assassin 2888, Huskar 4576, Lone Druid 5128, Dazzle 5439.
	local five = bots({
		{ "keeper", 6000, 544, 3000 },
		{ "templar", 7000, 2888, 3000 },
		{ "huskar", 9000, 4576, 4500 },
		{ "lone_druid", 9000, 5128, 4600 },
		{ "dazzle", 9500, 5439, 5000 },
	})
	local rims = {
		{ lane = "bot", why = "heroes", need = 5, alive = true, heroes = 1, heroesOnWay = 4 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, five, {})
	T.eq(count.bot, 5, "before: all five assigned, Keeper there alone")
	local held = R.LoneRimHold(rims, assign, count, five)
	T.eq(held.keeper, "bot", "Keeper steps back")
	T.eq(held.dazzle, "bot")
	T.eq(assign.keeper, "base")
	T.eq(count.bot, 0)
	T.eq(count.base, 5)
	-- Keeper and Templar Assassin reach the T4 point (~1774 from the bottom rim): both within reach, they go.
	five[1].dist.bot, five[2].dist.bot = 1774, 1774
	assign, count = R.AssignRims(rims, five, {})
	held = R.LoneRimHold(rims, assign, count, five)
	T.eq(next(held), nil, "two together: nobody held")
	T.eq(assign.keeper, "bot")
	T.eq(count.bot, 5)
end)

T.test("rim heroes: the bots sent to a rim the five walk to wait until two are near (t=2311)", function()
	local R = rules()
	-- Huskar kept on the top rim (`need=1 assigned=huskar` t=2308); Templar Assassin 3694 from the bottom rim
	-- (t=2312), Keeper of the Light 7371 (t=2304); Dazzle and Lone Druid further (not logged, assumed).
	local four = bots({
		{ "templar", 6000, 3694, 5000 },
		{ "keeper", 9000, 7371, 7800 },
		{ "dazzle", 7000, 6000, 5500 },
		{ "lone_druid", 7500, 8000, 6000 },
		{ "huskar", 1000, 7000, 3000 },
	})
	local rims = {
		{ lane = "top", why = "early", need = 1, alive = true, heroesOnWay = 0 },
		{ lane = "bot", why = "early", need = R.RimNeedWithHeroes("early", 1, 5), alive = true, heroesOnWay = 5 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, four, { huskar = "top" })
	T.eq(assign.templar, "bot", "before: Templar Assassin walked in first, alone")
	local held = R.LoneRimHold(rims, assign, count, four)
	T.eq(held.templar, "bot", "holds at the T4s")
	T.eq(assign.templar, "base")
	T.eq(assign.keeper, "base")
	T.eq(count.bot, 0)
	T.eq(assign.huskar, "top", "the top rim keeps its bot")
	-- Two near the bottom rim: they go.
	four[1].dist.bot, four[3].dist.bot = 1000, 1500
	assign, count = R.AssignRims(rims, four, { huskar = "top" })
	held = R.LoneRimHold(rims, assign, count, four)
	T.eq(next(held), nil)
	T.eq(assign.templar, "bot")
end)

T.test("rim heroes: heroes at the rim pull everyone, but the one already there waits for them (t=2012)", function()
	local R = rules()
	-- `base-assign lane=top ... heroes=1 need=5 assigned=dazzle,huskar,lone_druid,templar_assassin why=heroes`;
	-- Huskar `hg-step ... toSpot=619`, the others coming from the bottom rim.
	local four = bots({
		{ "huskar", 619, 6000, 3000 },
		{ "dazzle", 5000, 1500, 3500 },
		{ "lone_druid", 5200, 1200, 3600 },
		{ "templar", 5100, 1400, 3500 },
	})
	local rims = {
		{ lane = "top", why = "heroes", need = 5, alive = true, heroes = 1, heroesOnWay = 4 },
		{ lane = "bot", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, four, {})
	T.eq(count.top, 4)
	local held = R.LoneRimHold(rims, assign, count, four)
	T.eq(held.huskar, "top", "Huskar steps back to the T4s")
	T.eq(count.top, 0)
end)

T.test("rim heroes: a lone bot on a rim with fewer than 3 on the way still goes", function()
	local R = rules()
	local one = bots({ { "keeper", 6000, 1800, 3000 } })
	local rims = {
		{ lane = "bot", why = "wave", need = 1, alive = true, heroesOnWay = 2 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local assign, count = R.AssignRims(rims, one, {})
	local held = R.LoneRimHold(rims, assign, count, one)
	T.eq(next(held), nil)
	T.eq(assign.keeper, "bot")
end)

-- 49:04-50:20: Lone Druid and Keeper of the Light waited for respawns at the siege group-up point, 900 behind the
-- Ancient (`hg-step step=group-up why=hold ... fountainDist=339-375`), while the T4s fell. The point is now at the
-- standing T4s. Dire T4s from the Radiant push lines (`target=badguys_tower4 ... to=4944,4776` / `to=5279,4432`), the
-- Dire Ancient from bots/lib/data/site.lua (5517,4981).
local T4_A = { x = 4944, y = 4776 }
local T4_B = { x = 5279, y = 4432 }
local ANCIENT = { x = 5517, y = 4981 }

T.test("hold point: at the standing T4s, just behind them", function()
	local R = rules()
	local x, y = R.T4HoldPoint({ T4_A, T4_B }, ANCIENT)
	-- Their middle (5111.5,4604) moved 200 toward the Ancient.
	T.near(x, 5258, 2, "x")
	T.near(y, 4740, 2, "y")
	x, y = R.T4HoldPoint({ T4_B }, ANCIENT)
	T.near(math.sqrt((x - T4_B.x) ^ 2 + (y - T4_B.y) ^ 2), 200, 1, "one T4: 200 behind it")
	T.eq(R.T4HoldPoint({}, ANCIENT), nil, "both down: the caller keeps the old point")
end)

T.test("hold point: a bot holding at the T4s is grouping, not at the siege", function()
	local R = rules()
	-- The siege at the mid barracks (4336,4183) is ~1080 from the T4 point: inside the 1800 siege reach.
	local toSiege = math.sqrt((5258 - 4336) ^ 2 + (4740 - 4183) ^ 2)
	T.ok(toSiege < 1800, "the T4 point is within the siege reach")
	T.eq(R.AtSiege(toSiege, 0), false, "at the point: group up")
	T.eq(R.AtSiege(toSiege, 1100), false, "stepped out to hit a hero in the group-up's reach")
	T.eq(R.AtSiege(900, 1500), true, "by the barracks, away from the point: at the siege")
	T.eq(R.AtSiege(2500, 3000), false, "far from both: walks to the point")
end)

T.test("hold point: the walk to the T4s goes round siege heroes before it, not past it", function()
	local R = rules()
	local point = { x = 5258, y = 4740 }
	-- Siege heroes at the mid barracks / T3, ~1060-1150 from the T4 point.
	local siege = { { x = 4336, y = 4183 }, { x = 4500, y = 4000 }, { x = 4200, y = 4300 } }
	local rims = { { x = 3785, y = 5685 }, { x = 6241, y = 3263 } }
	-- From the mid lane, through them: they block (before #294 game 122 the 1200 end skip let this walk go direct).
	local via, _, blockedBy = R.GroupUpRoute({ x = 2600, y = 2000 }, point, siege, rims, false)
	T.eq(blockedBy, 3)
	T.ok(via ~= "direct", "not straight through the siege: " .. tostring(via))
	-- From behind the Ancient (after a respawn): the siege is past the point, the walk is direct.
	T.eq((R.GroupUpRoute({ x = 6600, y = 6000 }, point, siege, rims, false)), "direct")
end)

-- #294, live game 213 39:31-40:05 (maintainer: "primal beast and techies waited too far, no t3 were down"): the siege
-- group-up waited at the T4s (`group-up lane=top siege=4 at=-6592,-3408 ... spot=t4`, `ancDist=341-371`) while the top
-- T3 at -6592,-3408 still stood. While the sieged lane's T3 stands the point is T3_HOLD_BEHIND behind it toward our
-- Ancient (bots/lib/data/site.lua: Radiant Ancient -5860,-5328).
T.test("hold point: behind the sieged lane's standing T3 (live game 213)", function()
	local R = rules()
	local t3 = { x = -6592, y = -3408 }
	local ancient = { x = -5860, y = -5328 }
	local x, y = R.T3HoldPoint(t3, ancient)
	T.near(math.sqrt((x - t3.x) ^ 2 + (y - t3.y) ^ 2), R.T3_HOLD_BEHIND, 1, "650 behind the T3")
	T.near(x, -6360, 3, "x")
	T.near(y, -4015, 3, "y")
	-- Toward the Ancient: ~1400 from it, not the T4s' ~350.
	T.near(math.sqrt((x - ancient.x) ^ 2 + (y - ancient.y) ^ 2), 2055 - 650, 5, "on the high ground, by the T3")
	T.eq(R.T3HoldPoint(nil, ancient), nil, "T3 down: the caller uses the T4 point")
	local cx, cy = R.T3HoldPoint({ x = -5900, y = -5300 }, ancient)
	T.near(cx, -5860, 1, "closer than 650: no step past the Ancient")
	T.near(cy, -5328, 1)
end)
