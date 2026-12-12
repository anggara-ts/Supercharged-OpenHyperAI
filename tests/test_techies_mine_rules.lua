-- bots/lib/systems/techies_mine_rules.lua (#376): where Techies plants a Proximity Mine - the triangle's first vertex
-- faces him, the spots come nearest-first, and a lone charge is not walked ~1000 to a far spot. Distances are the
-- sparring game's `[SHy-TECHIES] mine-order` lines (t=943-997); cast range 450 (datafeed hero_id=105).
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/techies_mine_rules")
end

T.test("techies mines: the triangle's first vertex faces Techies", function()
	local R = load()
	T.near(R.StartAngle(0, 0, 0, -1000), -90, 1e-6, "Techies south of the tower: first vertex south, not north")
	T.near(R.StartAngle(0, 0, 1000, 0), 0, 1e-6, "east")
	T.near(R.StartAngle(0, 0, -500, 500), 135, 1e-6, "north-west")
	T.eq(R.StartAngle(10, 10, 10, 10), 90, "on the center: map north as before")
end)

T.test("techies mines: spots nearest-first", function()
	local R = load()
	-- t=943-945: the order went to the far spot (832,1138, dist 979) before the near ones (615,723 and 1048,723).
	local spots = { { x = 832, y = 1138 }, { x = 615.49, y = 723 }, { x = 1048.51, y = 723 } }
	local sorted = R.SortNearest(spots, 615.49, 669)
	T.eq(sorted[1], spots[2], "the spot 54 away first")
	T.eq(sorted[2], spots[3], "then the one ~440 away")
	T.eq(sorted[3], spots[1], "the far one last")
	T.eq(#spots, 3, "the input is not changed")
	T.eq(spots[1].x, 832, "the input order is kept")
end)

T.test("techies mines: a lone charge is not walked to a far spot", function()
	local R = load()
	local function pick(dists, charges)
		local index, why = R.PickTriangleSpot({ dists = dists, charges = charges, range = 450 })
		return tostring(index) .. " " .. why
	end
	-- t=958 / 972 / 997 at a push tower, charges=1: dist 974, 885, 1322.
	T.eq(pick({ 974, 1100, 1250 }, 1), "nil far", "t=958 one charge, 974 away")
	T.eq(pick({ 885, 1000, 1200 }, 1), "nil far", "t=972 one charge, 885 away")
	T.eq(pick({ 1322 }, 1), "nil far", "t=997 one charge, 1322 away")
	T.eq(pick({ 469 }, 1), "1 near", "t=945 one charge, 469 away: a short step")
	T.eq(pick({ 600, 700 }, 1), "1 near", "range + 150")
	T.eq(pick({ 54, 469, 979 }, 2), "1 near", "two charges for three spots: the near one")
	T.eq(pick({ 700, 800, 979 }, 2), "nil far", "two charges for three spots, all far")
	T.eq(pick({ 979, 1100, 1200 }, 3), "1 all", "every spot has a charge: the nearest, even far")
	T.eq(pick({}, 3), "nil none", "no spot")
	T.eq(R.LastChargeOk(974, 1, 450), false, "any branch: one charge, 974 away")
	T.eq(R.LastChargeOk(974, 2, 450), true, "two charges")
	T.eq(R.LastChargeOk(600, 1, 450), true, "one charge, 600 away")
	T.eq(R.EngageSpotOk(650, 450), true, "engage spot 650 away")
	T.eq(R.EngageSpotOk(651, 450), false, "engage spot past range + 200")
end)

T.test("techies mines: one order per spot", function()
	local R = load()
	T.eq(R.OrderStep({ sameSpot = false, age = nil, underWay = false }), "new", "first order")
	-- Sparring game t=2022-2025: the same spot (-3991,978, dist 328) every think.
	T.eq(R.OrderStep({ sameSpot = true, age = 0.1, underWay = true }), "hold", "the cast is running")
	T.eq(R.OrderStep({ sameSpot = true, age = 0.4, underWay = false }), "resend", "replaced: order again, no line")
	T.eq(R.OrderStep({ sameSpot = true, age = 1.2, underWay = true }), "new", "a second later it is a new order")
	T.eq(R.OrderStep({ sameSpot = false, age = 0.2, underWay = true }), "new", "another spot")
end)
