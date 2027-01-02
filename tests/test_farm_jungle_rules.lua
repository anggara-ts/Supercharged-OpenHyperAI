-- bots/lib/systems/farm_jungle_rules.lua (#12, decision D2 2026-12-30): after a window-end walk home, their camps open
-- for the farm pick when 3 or more enemies are seen at their base; otherwise our own half only (games 131 / 132).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_dazzle" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_jungle_rules")
end

-- Dire Ancient about 5500,5000; three Dire heroes standing at their mid T3 / fountain.
local function atBase(n, age)
	local list = {}
	for i = 1, n do
		list[#list + 1] = { age = age or 1, baseDist = 1500, x = 5200 + i * 100, y = 4700 }
	end
	return list
end

T.test("enemy jungle: 3 seen at their base lift the own-half rule", function()
	local R = rules()
	local spots = R.AtBase(atBase(3))
	T.eq(#spots, 3, "three counted")
	local lift, why = R.Lift({ atBase = #spots, fewerAlive = false })
	T.eq(lift, true)
	T.eq(why, "seen-base")
end)

T.test("enemy jungle: 2 seen at their base keep our half only", function()
	local R = rules()
	local spots = R.AtBase(atBase(2))
	local lift, why = R.Lift({ atBase = #spots, fewerAlive = false })
	T.eq(lift, false)
	T.eq(why, "unseen")
end)

T.test("enemy jungle: stale or away-from-base sightings do not count", function()
	local R = rules()
	local sightings = atBase(2)
	-- Seen 8 s ago at their base: may already walk to us.
	sightings[#sightings + 1] = { age = R.SEEN_SECONDS + 3, baseDist = 1500, x = 5000, y = 4500 }
	-- Seen just now in their jungle, past BASE_RADIUS from their Ancient.
	sightings[#sightings + 1] = { age = 0, baseDist = R.BASE_RADIUS + 500, x = 1500, y = 3000 }
	-- Never seen (no age).
	sightings[#sightings + 1] = { baseDist = 1000, x = 5500, y = 5000 }
	local spots, fresh = R.AtBase(sightings)
	T.eq(#spots, 2, "only the two fresh ones at their base")
	T.eq(#fresh, 3, "the fresh one in their jungle is still a fresh sighting")
	T.eq((R.Lift({ atBase = #spots })), false)
	-- The edges count: SEEN_SECONDS old, at BASE_RADIUS.
	local edge = R.AtBase({ { age = R.SEEN_SECONDS, baseDist = R.BASE_RADIUS, x = 0, y = 0 } })
	T.eq(#edge, 1, "edges inclusive")
end)

T.test("enemy jungle: not while the window end can start the walk home again", function()
	local R = rules()
	local lift, why = R.Lift({ atBase = 5, walkCanReturn = true })
	T.eq(lift, false)
	T.eq(why, "walk-window")
	-- #87 D1: a walk that ended out of danger does not start again for that window end (headless game 327 t=1755).
	lift, why = R.Lift({ atBase = 5, walkCanReturn = true, safeEnded = true })
	T.eq(lift, true, "the walk ended out of danger: no walk-window hold")
	T.eq(why, "seen-base")
	lift, why = R.Lift({ atBase = 2, walkCanReturn = true, safeEnded = true })
	T.eq(why, "unseen", "still 3 seen at their base")
end)

T.test("enemy jungle: fewer heroes alive keeps our half (the withdraw would walk the bot home)", function()
	local R = rules()
	local lift, why = R.Lift({ atBase = 5, fewerAlive = true })
	T.eq(lift, false)
	T.eq(why, "fewer-alive")
end)

T.test("enemy jungle: a camp opens far from the seen enemies and on the bot's side", function()
	local R = rules()
	local spots = R.AtBase(atBase(3))
	-- A Dire camp by the river (about 1000,3500 on a Radiant map view): ~4600 from the spots, bot 2500 from it.
	local open, nearest = R.CampOpen(1000, 3500, 2500, spots)
	T.eq(open, true, "river-side camp")
	T.ok(nearest >= R.CAMP_CLEAR, "nearest spot past CAMP_CLEAR")
	-- A camp by their high ground (~2600 from the spots): closed.
	T.eq((R.CampOpen(3500, 3000, 2000, spots)), false, "next to their base")
	-- Far enough from the spots but the bot is farther from it than they are: their side of the jungle.
	T.eq((R.CampOpen(1000, 3500, 6000, spots)), false, "their side")
	-- An enemy seen just now in their jungle next to the camp closes it, though not counted at their base.
	local _, fresh = R.AtBase({
		{ age = 1, baseDist = 1500, x = 5300, y = 4700 },
		{ age = 1, baseDist = 1500, x = 5400, y = 4700 },
		{ age = 1, baseDist = 1500, x = 5500, y = 4700 },
		{ age = 0, baseDist = 5000, x = 1500, y = 3800 },
	})
	T.eq((R.CampOpen(1000, 3500, 2500, fresh)), false, "fresh sighting by the camp")
	-- At CAMP_CLEAR exactly, with the bot as close as the spot: open.
	T.eq((R.CampOpen(0, 0, R.CAMP_CLEAR, { { x = R.CAMP_CLEAR, y = 0 } })), true, "edges inclusive")
end)
