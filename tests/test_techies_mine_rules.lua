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

-- The 0.25 s between two mines (maintainer, 2026-12-13: "techies mine now has 0.25s cooldown. have we adjust to it?").
-- Game files local/game-data/2026-12-11/scripts/npc/heroes/npc_dota_hero_techies.txt, techies_land_mines:
-- AbilityCooldown 0.25, AbilityCastPoint 0.0, AbilityCharges 3, AbilityChargeRestoreTime 14/13/12.
T.test("techies mines: no order during the 0.25 s cooldown or with no charge", function()
	local R = load()
	T.eq(R.COOLDOWN, 0.25, "AbilityCooldown")
	T.eq(R.CHARGES, 3, "AbilityCharges")
	T.eq(table.concat(R.RESTORE, "/"), "14/13/12", "AbilityChargeRestoreTime")
	local function can(cd, charges)
		local ok, why = R.CanOrder(cd, charges)
		return tostring(ok) .. " " .. tostring(why)
	end
	T.eq(can(0, 3), "true nil", "ready, 3 charges")
	T.eq(can(0.25, 2), "false cd", "the first mine just went down")
	T.eq(can(0.01, 2), "false cd", "the last frame of the cooldown")
	T.eq(can(0, 0), "false charges", "no charge left (cd reads 0 then)")
	T.eq(can(0, 1), "true nil", "the last charge")
end)

T.test("techies mines: a mine plan steps one mine at a time", function()
	local R = load()
	local function step(o)
		local base = { i = 1, n = 3, now = 600, untilTime = 602, ordered = false, cdLeft = 0, charges = 3 }
		for k, v in pairs(o) do
			base[k] = v
		end
		local action, why = R.PlanStep(base)
		return action .. " " .. tostring(why)
	end
	T.eq(step({}), "plant nil", "first mine")
	T.eq(step({ ordered = true, orderAge = 0.03, tries = 1 }), "wait landing", "ordered, cast not seen yet")
	T.eq(step({ i = 2, cdLeft = 0.22, charges = 2 }), "wait cd", "second mine while the 0.25 s runs")
	T.eq(step({ i = 2, cdLeft = 0, charges = 2 }), "plant nil", "second mine once the cooldown is over")
	T.eq(step({ i = 3, cdLeft = 0, charges = 0 }), "end charges", "out of charges")
	T.eq(step({ i = 4 }), "end done", "all three down")
	T.eq(step({ i = 2, now = 602 }), "end timeout", "the plan's 2 s are over")
	T.eq(step({ ordered = true, orderAge = 0.5, tries = 1 }), "resend unseen", "no cast after 0.5 s: order again")
	T.eq(step({ ordered = true, orderAge = 0.5, tries = 2 }), "skip unseen", "refused twice: next spot")
	T.eq(step({ i = 2, cdLeft = 12, charges = 2 }), "end cd", "a long cooldown read is not the 0.25 s")
	T.eq(step({ i = 2, cdLeft = 0, charges = 2, sinceCast = 0.1 }), "wait cd", "cd reads 0 but the 0.25 s runs")
	T.eq(step({ i = 2, cdLeft = 0, charges = 2, sinceCast = 0.25 }), "plant nil", "0.25 s after the last mine")
end)

-- cdReads: whether GetCooldownTimeRemaining shows the 0.25 s (unverified for the mines); without it the ability only
-- reads not castable with cd 0 during it.
local function runTriangle(cdReads)
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local mines = bot:GetAbilityByName("techies_land_mines")
	local cdUntil = -1
	mines.IsTrained = function()
		return true
	end
	mines.GetManaCost = function()
		return 125
	end
	mines.GetCooldownTimeRemaining = function()
		return cdReads and math.max(0, cdUntil - T.stub.time) or 0
	end
	mines.IsFullyCastable = function()
		return T.stub.time >= cdUntil
	end
	local orders, queued = {}, 0
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		if ability == mines then
			T.ok(T.stub.time >= cdUntil, "no mine order while the cooldown runs")
			orders[#orders + 1] = { t = T.stub.time, loc = loc }
			-- Cast point 0: the mine goes down at once, the 0.25 s starts and the mana goes.
			cdUntil = T.stub.time + 0.25
			bot._mana = bot._mana - 125
		end
	end
	bot.ActionQueue_UseAbilityOnLocation = function(_, ability)
		if ability == mines then
			queued = queued + 1
		end
	end
	T.stub.time = 600
	local spots = { Vector(210, 0, 0), Vector(-105, 182, 0), Vector(-105, -182, 0) }
	X.StartMinePlan(spots, "post-blast", Vector(0, 0, 0))
	-- One think every 1/32 s (exact in binary, so 8 thinks are exactly 0.25 s).
	for k = 0, 40 do
		T.stub.time = 600 + k / 32
		X.StepMinePlan()
	end
	T.eq(queued, 0, "nothing queued")
	T.eq(#orders, 3, "three mines")
	T.eq(orders[1].t, 600, "first at once")
	T.eq(orders[2].t, 600.25, "second when the cooldown is over")
	T.eq(orders[3].t, 600.5, "third 0.25 s later")
	T.eq(orders[2].loc, spots[2], "next spot")
	T.eq(orders[3].loc, spots[3], "last spot")
	local planEnd = nil
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "mine-plan-end", 1, true) then
			planEnd = line
		end
	end
	T.ok(planEnd ~= nil and string.find(planEnd, "planted=3 of=3 why=done", 1, true) ~= nil, tostring(planEnd))
	T.eq(bot._minePlan, nil, "the plan is over")
end

T.test("techies mines: the post-blast triangle plants on three thinks 0.25 s apart, not in one queue", function()
	runTriangle(true)
end)

T.test("techies mines: the triangle keeps the 0.25 s when the cooldown reads 0", function()
	runTriangle(false)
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

T.test("techies mines: one target spot per plan until a charge is spent or 2 s pass", function()
	local R = load()
	T.eq(R.OrderPlan({ has = false }), "new", "no order out")
	-- Game 134 t=2606-2614: charges 3 on every order, spots 55-100 apart: the second order is kept, not re-aimed.
	T.eq(R.OrderPlan({ has = true, chargesThen = 3, charges = 3, age = 0.5 }), "keep", "t=2608, 2 s after 2606")
	T.eq(R.OrderPlan({ has = true, chargesThen = 3, charges = 3, age = 1.9 }), "keep", "still the same plan")
	T.eq(R.OrderPlan({ has = true, chargesThen = 3, charges = 3, age = 2.0 }), "drop", "2 s without a plant")
	-- Game 133 t=2290-2299: charges 3 -> 2: a mine went down, the next order is a new plan.
	T.eq(R.OrderPlan({ has = true, chargesThen = 3, charges = 2, age = 0.6 }), "new", "a charge was spent")
end)

T.test("techies mines: the fight spot is inside the cast range, not at the edge", function()
	local R = load()
	-- Game 134 t=2608: the spot was at dist 800 for range 450; now at most 400 from Techies, on the line to the enemy.
	local x, y = R.InsideSpot(0, 0, 800, 0, 450)
	T.near(x, 400, 0.01, "x")
	T.near(y, 0, 0.01, "y")
	local x2, y2 = R.InsideSpot(5599, 4614, 5813, 4816, 450)
	T.ok((x2 - 5599) ^ 2 + (y2 - 4614) ^ 2 <= 400 * 400 + 1, "inside range - 50")
	-- An enemy already inside: the spot is the enemy's.
	local x3, y3 = R.InsideSpot(0, 0, 300, 0, 450)
	T.eq(x3, 300, "near enemy x")
	T.eq(y3, 0, "near enemy y")
end)
