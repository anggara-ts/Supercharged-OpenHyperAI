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

-- Game 138: 48 `mine-order-drop why=no-plant` lines, 35 with age >= 15 s (t=988 age=142.6 charges=3): a charge came
-- back before the next order and hid the plant.
T.test("techies mines: a plant seen on the way or an order past the refill is not no-plant", function()
	local R = load()
	local refill = R.RESTORE[1]
	T.eq(
		R.OrderPlan({ has = true, planted = true, chargesThen = 3, charges = 3, age = 142.6, refill = refill }),
		"new",
		"t=988: planted, then the charge came back"
	)
	T.eq(
		R.OrderPlan({ has = true, chargesThen = 3, charges = 3, age = 142.6, refill = refill }),
		"expire",
		"t=988 without a seen plant: too old to judge, no no-plant line"
	)
	T.eq(
		R.OrderPlan({ has = true, chargesThen = 1, charges = 1, age = 17.9, refill = R.RESTORE[3] }),
		"expire",
		"t=2333 Roshan pit: 17.9 s, past the 12 s refill"
	)
	T.eq(
		R.OrderPlan({ has = true, chargesThen = 1, charges = 1, age = 3.1, refill = R.RESTORE[3] }),
		"drop",
		"t=2315: 3.1 s with no charge spent is still a no-plant"
	)
	T.eq(
		R.OrderPlan({ has = true, chargesThen = 3, charges = 3, age = 0.5, refill = refill }),
		"keep",
		"a fresh order is kept as before"
	)
	T.eq(R.OrderPlanted({ chargesThen = 3, charges = 2, cdLeft = 0 }), true, "a charge spent")
	T.eq(R.OrderPlanted({ chargesThen = 3, charges = 3, cdLeft = 0.2 }), true, "the 0.25 s cooldown runs")
	T.eq(R.OrderPlanted({ chargesThen = 3, charges = 3, cdLeft = 0 }), false, "nothing yet")
end)

-- Game 138 t=2309-2335: Roshan-pit mines, then 400 mana at the blast and `tazer-skip mp=267 reserve=235 spare=-28`.
-- Datafeed hero_id=105: mines 125/175/225, Blast Off 100/125/150/175, Tazer 60.
T.test("techies mines: tower, Roshan and Tormentor mines keep Blast Off + Tazer mana", function()
	local R = load()
	local function gate(mana, mineCost, blastCost, tazerCost)
		local ok, spare, reserve = R.ObjectiveManaOk({
			mana = mana,
			mineCost = mineCost,
			blastCost = blastCost,
			tazerCost = tazerCost,
		})
		return tostring(ok) .. " " .. spare .. " " .. reserve
	end
	T.eq(gate(400, 225, 175, 60), "false -60 235", "t=2335 mana: a Roshan mine would eat the blast + Tazer")
	T.eq(gate(460, 225, 175, 60), "true 0 235", "exactly enough")
	T.eq(gate(300, 125, 0, 60), "true 115 60", "Blast Off not learned: only the Tazer kept")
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

-- The mid-air mine (#376). Maintainer, 2026-12-13: "techies can plant mine when he is mid air blast off. so for the
-- triangle let's try to start plant one in the direction where blast off start to plant early even before landing.
-- then plant the rest 2". Game files (techies_suicide): AbilityCastPoint 1.0, duration 0.75, cast range 1000;
-- techies_land_mines: AbilityCastRange 450, placement_radius 350.
T.test("techies mines: the mid-air vertex is on the start side and in cast range before landing", function()
	local R = load()
	-- Blast Off from 1000 west of the landing spot (0, 0): the first vertex faces where he flies in from.
	local angles = R.TriangleAngles(0, 0, -1000, 0, false)
	T.eq(#angles, 3, "three vertices")
	local vx, vy = math.cos(math.rad(angles[1])) * 210, math.sin(math.rad(angles[1])) * 210
	T.near(vx, -210, 1e-6, "start side x")
	T.near(vy, 0, 1e-6, "start side y")
	-- He flies 1000 in 0.75 s; one think every 1/32 s from the flight's start: the order goes once the vertex is in
	-- range (450 - 25), well before he lands.
	local orderedAt = nil
	for k = 0, 24 do
		local t = k / 32
		local x = -1000 + 1000 * t / 0.75
		local action = R.AirStep({
			now = 601 + t,
			castEnd = 601,
			land = 601.75,
			spotOk = true,
			enemyNear = true,
			dist = math.abs(x - vx),
			range = 450,
			cdLeft = 0,
			charges = 3,
		})
		if action == "order" then
			orderedAt = t
			T.ok(math.abs(x - vx) <= 425, "inside the cast range in the air")
			break
		end
	end
	T.ok(orderedAt ~= nil and orderedAt < 0.75, "ordered in the air: " .. tostring(orderedAt))
	T.ok(orderedAt >= 0.25, "not before the vertex is in range: " .. tostring(orderedAt))
	-- A short Blast Off (400): in range at once.
	T.eq(
		R.AirStep({
			now = 601,
			castEnd = 601,
			land = 601.75,
			spotOk = true,
			enemyNear = true,
			dist = 190,
			range = 450,
			cdLeft = 0,
			charges = 3,
		}),
		"order",
		"short blast"
	)
end)

T.test("techies mines: the mid-air mine waits or skips", function()
	local R = load()
	local function step(o)
		local base = {
			now = 601.3,
			castEnd = 601,
			land = 601.75,
			spotOk = true,
			enemyNear = true,
			dist = 300,
			range = 450,
			cdLeft = 0,
			charges = 3,
		}
		for k, v in pairs(o) do
			base[k] = v
		end
		local action, why = R.AirStep(base)
		return action .. " " .. tostring(why)
	end
	T.eq(step({}), "order nil", "in the air, in range")
	T.eq(R.AirStep({ now = 600.5, land = 601.75 }), "wait", "cast point: never an order (it would cancel Blast Off)")
	T.eq(step({ now = 601.75 }), "skip landed", "landed: the landing plan plants all three")
	T.eq(step({ off = true }), "skip off", "switched off after two failures")
	T.eq(step({ ordered = true }), "skip ordered", "one per Blast Off")
	T.eq(step({ disabled = true }), "wait disabled", "silenced in the air")
	T.eq(step({ spotOk = false }), "wait spot", "no vertex")
	T.eq(step({ enemyNear = false }), "wait no-hero", "nobody the blast can stun at the landing")
	T.eq(step({ sinceLast = 0.1 }), "wait cd", "0.25 s after his last mine")
	T.eq(step({ cdLeft = 0.2 }), "wait cd", "cooldown reads")
	T.eq(step({ charges = 0 }), "wait charges", "no charge")
	T.eq(step({ dist = 430 }), "wait far", "past 450 - 25")
end)

T.test("techies mines: the landing plan with the mid-air vertex done", function()
	local R = load()
	local angles = R.TriangleAngles(0, 0, -210, 0, true)
	T.eq(#angles, 2, "two vertices left")
	for i, angle in ipairs(angles) do
		local x, y = math.cos(math.rad(angle)) * 210, math.sin(math.rad(angle)) * 210
		local fromAir = math.sqrt((x + 210) ^ 2 + y ^ 2)
		T.ok(fromAir >= 350, "vertex " .. i .. " is 350+ from the mid-air mine: " .. fromAir)
		T.near(math.sqrt(x * x + y * y), 210, 1e-6, "vertex " .. i .. " around the landing")
	end
	-- In the hero script: two spots around the same center, none at the mid-air mine.
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	T.stub.bot._loc = Vector(30, 0, 0)
	local spots = X.MineTriangle(Vector(0, 0, 0), 210, Vector(-210, 0, 0))
	T.eq(#spots, 2, "two spots")
	for i, spot in ipairs(spots) do
		T.ok((spot.x + 210) ^ 2 + spot.y ^ 2 >= 350 * 350, "spot " .. i .. " away from the mid-air mine")
		T.ok(spot.x > 0, "spot " .. i .. " on the far side")
	end
	T.eq(#X.MineTriangle(Vector(0, 0, 0), 210), 3, "without one done: three as before")
end)

-- The flight in the hero script: Blast Off ordered at 600, cast point to 601, lands at 601.75; he flies from 1000
-- west of the landing spot, an enemy hero stands at it. placeMine: the order puts a mine down (else it is refused).
-- cut: the order stops the flight where he is. stopAtOrder: the thinks end with the mid-air order (he dies there).
-- still: a spot where he stays the whole time (Blast Off's cooldown runs, but he never flies).
local function runAirFlight(placeMine, blastAt, X, bot, cut, stopAtOrder, still)
	local blast = bot:GetAbilityByName("techies_suicide")
	local mines = bot:GetAbilityByName("techies_land_mines")
	local castEnd = blastAt + 1
	blast.GetCastPoint = function()
		return 1
	end
	blast.GetSpecialValueFloat = function()
		return 0.75
	end
	blast.GetSpecialValueInt = function()
		return 400
	end
	blast.GetCooldownTimeRemaining = function()
		return T.stub.time >= castEnd and 30 or 0
	end
	blast.IsInAbilityPhase = function()
		return T.stub.time < castEnd
	end
	mines.IsTrained = function()
		return true
	end
	mines.GetCastRange = function()
		return 450
	end
	mines.IsFullyCastable = function()
		return true
	end
	mines.GetManaCost = function()
		return 125
	end
	local orders = {}
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		if ability == mines then
			orders[#orders + 1] = { t = T.stub.time, loc = loc, from = bot._loc }
			if placeMine then
				local list = T.stub.teams[GetTeam()]
				list[#list + 1] = T.stub.newUnit({ name = "npc_dota_techies_land_mine", team = GetTeam(), loc = loc })
			end
		end
	end
	for _, enemy in ipairs(T.stub.teams[GetOpposingTeam()]) do
		enemy._loc = Vector(9000, 9000, 0)
	end
	T.stub.teams[GetOpposingTeam()][1]._loc = Vector(100, 0, 0)
	bot._blastAt = blastAt
	bot._blastLoc = Vector(0, 0, 0)
	bot._blastTazerQueued = false
	for k = 0, 80 do
		local t = blastAt + k / 32
		T.stub.time = t
		local f = math.min(1, math.max(0, (t - castEnd) / 0.75))
		if still ~= nil then
			bot._loc = still
		elseif not (cut and #orders > 0) then
			bot._loc = Vector(-1000 + 1000 * f, 0, 0)
		end
		X.ConsiderAirMine()
		if stopAtOrder and #orders > 0 then
			break
		end
	end
	return orders
end

local function printedWith(text)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("techies mines: one mine in the air, on the start side, then the result line", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local orders = runAirFlight(true, 600, X, bot)
	T.eq(#orders, 1, "one mid-air order")
	local order = orders[1]
	T.ok(order.t > 601 and order.t < 601.75, "in the flight: " .. order.t)
	T.ok(order.loc.x < 0, "start side: " .. order.loc.x)
	T.ok((order.from - order.loc):Length2D() <= 450, "in cast range of where he was")
	T.eq(#printedWith("mine-air order=yes"), 1, "one order line")
	local results = printedWith("mine-air-result")
	T.eq(#results, 1, "one result line")
	T.ok(string.find(results[1] or "", "placed=yes", 1, true) ~= nil, tostring(results[1]))
	T.ok(
		string.find(results[1] or "", "landed=yes toLand=0 ", 1, true) ~= nil,
		"at the landing: " .. tostring(results[1])
	)
	T.eq(#printedWith("mine-air-off"), 0, "still on")
	T.eq(bot._air.placed, true, "the landing plan sees it")
end)

T.test("techies mines: a refused mid-air mine twice switches it off", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	T.eq(#runAirFlight(false, 600, X, bot), 1, "first Blast Off: ordered")
	T.eq(#printedWith("placed=no"), 1, "not placed")
	T.eq(#printedWith("mine-air-off"), 0, "one failure: still on")
	T.eq(#runAirFlight(false, 640, X, bot), 1, "second Blast Off: ordered")
	T.eq(#printedWith("mine-air-off why=refused"), 1, "two failures: off")
	T.eq(#runAirFlight(false, 680, X, bot), 0, "third Blast Off: no mid-air order")
	T.eq(#printedWith("mine-air order=no why=off"), 1, "said once for that Blast Off")
end)

T.test("techies mines: a mid-air order that cuts the flight short switches it off at once", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	T.eq(#runAirFlight(true, 600, X, bot, true), 1, "ordered")
	local results = printedWith("mine-air-result")
	T.eq(#results, 1, "one result line")
	T.ok(string.find(results[1] or "", "placed=yes", 1, true) ~= nil, "the mine went down: " .. tostring(results[1]))
	T.eq(#printedWith("mine-air-off why=flight-cut"), 1, "flight cut: off at once")
	T.eq(bot._airOff, true, "switched off")
end)

-- Game 321 t=1917: `mine-air-result placed=no charges=3 chargesAt=4 cd=no landed=yes toLand=352 ... verdict=flight-cut
-- fails=0 mineDist=-1 orderDist=89 near=36 dis=no`, then `mine-air-off why=flight-cut fails=0 ... for=180`: he came
-- within 36 of the landing spot and was 352 off it at the read (Beastmaster was casting Primal Roar on him), and the
-- mid-air mine stayed off until t=2224 with no fail counted.
T.test("techies mines: moved off the landing spot after landing is no flight cut", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	T.eq(#runAirFlight(true, 600, X, bot, false, true), 1, "ordered in the air")
	-- He lands on the spot, then is pushed 352 off it before the result is read.
	bot._loc = Vector(-30, 0, 0)
	T.stub.time = 601.5
	X.ConsiderAirMine()
	T.eq(#printedWith("mine-air-result"), 0, "no result before the landing")
	bot._loc = Vector(352, 0, 0)
	T.stub.time = 601.95
	X.ConsiderAirMine()
	local results = printedWith("mine-air-result")
	T.eq(#results, 1, "one result line")
	T.ok(string.find(results[1] or "", "toLand=352 ", 1, true) ~= nil, "far at the read: " .. tostring(results[1]))
	T.ok(string.find(results[1] or "", "verdict=moved fails=0", 1, true) ~= nil, tostring(results[1]))
	T.ok(string.find(results[1] or "", " near=30 ", 1, true) ~= nil, "came near: " .. tostring(results[1]))
	T.eq(#printedWith("mine-air-off"), 0, "not switched off")
	T.eq(bot._airOff, nil, "still on")
end)

-- Game 212 t=2052: `mine-air-result placed=no charges=4 chargesAt=4 cd=no toLand=163` -> `mine-air-off
-- why=flight-cut`, and no mid-air mine for the last 40 minutes. A mine never cast cannot cut the flight.
T.test("techies mines: the mid-air verdict needs a cast for a flight cut", function()
	local R = load()
	local function verdict(o)
		local v, fails, offWhy = R.AirVerdict(o)
		return v .. " " .. fails .. " " .. tostring(offWhy)
	end
	T.eq(
		verdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 163, fails = 0 }),
		"fail 1 nil",
		"game 212: never cast, 163 off the spot: a fail, still on"
	)
	T.eq(
		verdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 900, fails = 0 }),
		"fail 1 nil",
		"never cast, however far: a fail"
	)
	T.eq(
		verdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 20, fails = 1 }),
		"fail 2 refused",
		"the second fail switches it off"
	)
	T.eq(verdict({ placed = true, toLand = 50, fails = 1 }), "ok 0 nil", "placed on a normal landing: one fail off")
	T.eq(verdict({ placed = true, toLand = 163, fails = 0 }), "ok 0 nil", "cast, 163 off: not well past the cut")
	T.eq(verdict({ placed = true, toLand = 635, fails = 0 }), "flight-cut 0 flight-cut", "cast and stopped short")
	T.eq(verdict({ placed = false, cdSeen = true, toLand = 635 }), "flight-cut 0 flight-cut", "cooldown seen: a cast")
	T.eq(
		verdict({ placed = false, chargeUsed = true, toLand = 635 }),
		"flight-cut 0 flight-cut",
		"charge spent: a cast"
	)
	-- Game 321 t=1917: `charges=3 chargesAt=4 cd=no toLand=352 orderDist=89 near=36`: he reached the spot and was moved
	-- off it after landing, read as a flight cut with fails=0 (off for 306 s).
	T.eq(
		verdict({ placed = false, chargeUsed = true, toLand = 352, nearLand = 36, fails = 0 }),
		"moved 0 nil",
		"game 321: came within 36, then 352 off: no cut, no fail"
	)
	T.eq(
		verdict({ placed = true, toLand = 635, nearLand = 635, fails = 1 }),
		"flight-cut 1 flight-cut",
		"never came near: still a cut"
	)
	T.eq(
		verdict({ placed = true, toLand = 635, nearLand = R.AIR_FLIGHT_CUT, fails = 1 }),
		"moved 1 nil",
		"at the normal landing distance: moved after"
	)
	T.eq(
		verdict({ placed = true, toLand = 635, nearLand = R.AIR_FLIGHT_CUT + 1 }),
		"flight-cut 0 flight-cut",
		"just past it: a cut"
	)
	-- Games 215-269: the real cuts were ordered 402-631 from the landing and read 367-894 off it (no near= then).
	T.eq(verdict({ placed = true, toLand = 367, nearLand = 367 }), "flight-cut 0 flight-cut", "game 240 t=2375")
	T.eq(
		verdict({ placed = false, chargeUsed = false, toLand = 352, nearLand = 36, fails = 1 }),
		"fail 2 refused",
		"never cast: a fail, near or not"
	)
	-- Game 251 t=1005 and t=3269: `placed=no charges=2 chargesAt=3 cd=seen`, a fail each until then.
	T.eq(verdict({ placed = false, cdSeen = true, toLand = 20 }), "ok 0 nil", "cast, the mine not found: no fail")
	T.eq(verdict({ placed = false, chargeUsed = true, toLand = 40, fails = 1 }), "ok 0 nil", "a charge spent: no fail")
	T.ok(R.AIR_MINE_NEAR < R.PLACEMENT, "a mine from before cannot stand that near the vertex")
	T.ok(R.AIR_FLIGHT_CUT_FAR > 163, "the game 212 reading stays under the cut")
end)

-- Game 284: one fail at t=1895 (`verdict=fail fails=1`), then six `verdict=ok fails=1` up to t=3323. One more fail would
-- have switched the mid-air mine off for 3 minutes, as if the two fails came in a row.
T.test("techies mines: a good mid-air mine takes a fail off the count", function()
	local R = load()
	local fails = 0
	local _, offWhy
	_, fails, offWhy = R.AirVerdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 758, fails = fails })
	T.eq(fails, 1, "game 284 t=1895: one fail")
	T.eq(offWhy, nil, "still on")
	for _ = 1, 6 do
		_, fails = R.AirVerdict({ placed = true, cdSeen = true, toLand = 20, fails = fails })
	end
	T.eq(fails, 0, "six good ones later: no fail left")
	_, fails, offWhy = R.AirVerdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 20, fails = fails })
	T.eq(fails, 1, "a later fail is the first again")
	T.eq(offWhy, nil, "not switched off")
	-- Two in a row still switch it off.
	_, fails, offWhy = R.AirVerdict({ placed = false, cdSeen = false, chargeUsed = false, toLand = 20, fails = fails })
	T.eq(offWhy, "refused", "two fails in a row: off")
	-- A flight cut leaves the count alone.
	local verdict, cutFails = R.AirVerdict({ placed = true, toLand = 635, fails = 1 })
	T.eq(verdict .. " " .. cutFails, "flight-cut 1", "a cut: the count stays")
end)

-- Blast Off's flight shows no modifier (game 284: `mod=no` on all 23 mid-air orders, 22 of them landed; the 75
-- `mine-air-mods` dumps of games 201-285 hold none), so the flight is read from his position.
T.test("techies mines: the flight is read from how far he came", function()
	local R = load()
	local function fly(o)
		if o.flight == nil then
			o.flight = 0.75
		end
		return R.AirFlying(o)
	end
	-- Game 284 t=1895: 986 from the landing at the Blast Off order, 629 at the mid-air order 0.2 s into the flight.
	T.eq(fly({ startDist = 900, dist = 629, elapsed = 0.2 }), "yes", "game 284 t=1895: flying at the order")
	-- Game 240 t=3430 shape: 527 from the landing on the flight's first think, and not closer 0.1 s later.
	T.eq(fly({ startDist = 527, dist = 527, elapsed = R.AIR_FLIGHT_CHECK }), "no", "not moving: no flight")
	T.eq(fly({ startDist = 527, dist = 527, elapsed = 0 }), "wait", "the flight's first think: too early to tell")
	T.eq(fly({ startDist = 1000, dist = 910, elapsed = 0.3 }), "no", "a walk's pace is no flight")
	T.eq(fly({ startDist = 629, dist = 700, elapsed = 0.3 }), "no", "walking away from the landing")
	T.eq(fly({ startDist = 1000, dist = 860, elapsed = R.AIR_FLIGHT_CHECK }), "yes", "a full blast's pace")
	-- Game 284 t=984: a 73-long Blast Off cannot be told from standing.
	T.eq(fly({ startDist = 136, dist = 136, elapsed = 0.15 }), "unknown", "a short blast")
	T.eq(fly({ startDist = 136, dist = 0, elapsed = 0.75 }), "yes", "a short blast that landed")

	local function step(flying)
		local action, why = R.AirStep({
			now = 601.3,
			castEnd = 601,
			land = 601.75,
			spotOk = true,
			enemyNear = true,
			dist = 300,
			range = 450,
			cdLeft = 0,
			charges = 3,
			flying = flying,
		})
		return action .. " " .. tostring(why)
	end
	T.eq(step("no"), "skip no-flight", "no flight: no mid-air order")
	T.eq(step("wait"), "wait flight-check", "too early: wait")
	T.eq(step("yes"), "order nil", "flying: order")
	T.eq(step("unknown"), "order nil", "a short blast: order as before")
	T.eq(step(nil), "order nil", "not checked: as before")
end)

T.test("techies mines: no mid-air mine when Blast Off's cooldown runs but he does not fly", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	-- He stays 300 west of the landing spot, with the start-side vertex well inside the mine's cast range.
	T.eq(#runAirFlight(true, 600, X, bot, false, false, Vector(-300, 0, 0)), 0, "no mid-air order")
	local ended = printedWith("mine-air order=no why=no-flight")
	T.eq(#ended, 1, "said once")
	T.ok(string.find(ended[1] or "", "flew=0 startDist=300", 1, true) ~= nil, tostring(ended[1]))
	T.eq(#printedWith("mine-air order=yes"), 0, "no order line")
	T.eq(#printedWith("mine-air-result"), 0, "no result line")
	-- A real flight afterwards still gets one, and its order line says it saw the flight.
	T.eq(#runAirFlight(true, 640, X, bot), 1, "the next Blast Off: ordered")
	local orders = printedWith("mine-air order=yes")
	T.ok(string.find(orders[1] or "", "flight=yes", 1, true) ~= nil, tostring(orders[1]))
end)

T.test("techies mines: the switched-off air mine comes back on time or the next level", function()
	local R = load()
	local base = { off = true, offAt = 2052, offLevel = 2, now = 2100, level = 2 }
	local function active(o)
		local merged = {}
		for k, v in pairs(base) do
			merged[k] = v
		end
		for k, v in pairs(o) do
			merged[k] = v
		end
		local off, why = R.AirOffActive(merged)
		return tostring(off) .. " " .. tostring(why)
	end
	T.eq(active({}), "true nil", "48 s later: still off")
	T.eq(active({ now = 2052 + R.AIR_OFF_SECONDS }), "false time", "back after AIR_OFF_SECONDS")
	T.eq(active({ level = 3 }), "false level", "back on the next level")
	T.eq(active({ off = false }), "false nil", "never off")
	T.ok(R.AIR_OFF_SECONDS >= 120 and R.AIR_OFF_SECONDS <= 300, "a few minutes")
end)

T.test("techies mines: a mid-air order never cast is a fail, not a flight cut", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	-- No mine goes down and he stops where he ordered it (toLand ~600), with no cooldown and no charge spent.
	T.eq(#runAirFlight(false, 600, X, bot, true), 1, "ordered")
	local results = printedWith("mine-air-result")
	T.eq(#results, 1, "one result line")
	T.ok(string.find(results[1] or "", "verdict=fail fails=1", 1, true) ~= nil, tostring(results[1]))
	T.eq(#printedWith("mine-air-off"), 0, "one fail: still on")
	T.eq(#runAirFlight(true, 640, X, bot), 1, "the next Blast Off still gets a mid-air mine")
end)

-- Game 245: he died at t=1643 in the blast (`[SHy-DEATH] t=1643 techies deaths=4 respawned=1678`), and the result was
-- read at the respawn: `mine-air-result placed=no charges=4 chargesAt=4 cd=seen ... toLand=3118 queued=0 age=34.37
-- verdict=flight-cut fails=1`, then `mine-air-off why=flight-cut fails=1 toLand=3118 for=180 level=1`.
T.test("techies mines: a mid-air result read after his death or long after the landing is dropped", function()
	local R = load()
	local function drop(o)
		return tostring(R.AirResultDrop(o))
	end
	T.eq(drop({ alive = true, deaths = 4, deathsAt = 3, sinceLand = 34.1 }), "died", "game 245 t=1678: at the respawn")
	T.eq(drop({ alive = true, deaths = 4, deathsAt = 3, sinceLand = 0.4 }), "died", "a buyback: back at once")
	T.eq(drop({ alive = false, deaths = 3, deathsAt = 3, sinceLand = 0 }), "died", "dead at the read")
	T.eq(drop({ alive = true, deaths = 3, deathsAt = 3, sinceLand = 34.1 }), "late", "no death counted, far too late")
	T.eq(drop({ alive = true, sinceLand = 5 }), "late", "no death count read: the time alone")
	T.eq(drop({ alive = true, deaths = 3, sinceLand = 0.03 }), "nil", "no count at the order: not read as a death")
	T.eq(drop({ alive = true, deaths = 3, deathsAt = 3, sinceLand = 0.03 }), "nil", "a normal read at the landing")
	T.eq(drop({ alive = true, deaths = 3, deathsAt = 3, sinceLand = R.AIR_RESULT_LATE }), "nil", "at the limit")
	T.ok(R.AIR_RESULT_LATE >= 0.5 and R.AIR_RESULT_LATE <= 2, "about a second: " .. R.AIR_RESULT_LATE)
end)

T.test("techies mines: his death in the blast does not switch the mid-air mine off", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	-- The mine goes down in the air, then he dies: no think until the respawn, 35 s later at the fountain.
	T.eq(#runAirFlight(true, 600, X, bot, false, true), 1, "ordered in the air")
	GetHeroDeaths = function()
		return 1
	end
	bot._loc = Vector(-7000, -7000, 0)
	T.stub.time = 636
	X.ConsiderAirMine()
	local drops = printedWith("mine-air-drop")
	T.eq(#drops, 1, "one drop line")
	T.ok(string.find(drops[1] or "", "why=died", 1, true) ~= nil, tostring(drops[1]))
	T.ok(string.find(drops[1] or "", "mine=yes", 1, true) ~= nil, "the mine stands: " .. tostring(drops[1]))
	T.ok(string.find(drops[1] or "", "deaths=1 deathsAt=0 fails=0", 1, true) ~= nil, tostring(drops[1]))
	T.eq(#printedWith("mine-air-result"), 0, "no verdict")
	T.eq(#printedWith("mine-air-off"), 0, "not switched off")
	T.eq(bot._airOff, nil, "still on")
	T.eq(bot._airFails, nil, "no fail counted")
	T.eq(bot._air.ended, true, "that flight is closed")
	X.ConsiderAirMine()
	T.eq(#printedWith("mine-air-drop"), 1, "said once")
	-- That mine is gone a minute later (its spot would be skipped as mined); the next flight is judged as usual.
	local units = T.stub.teams[GetTeam()]
	units[#units] = nil
	bot._loc = Vector(-1000, 0, 0)
	T.eq(#runAirFlight(true, 700, X, bot), 1, "the next Blast Off still gets a mid-air mine")
	local results = printedWith("mine-air-result")
	T.eq(#results, 1, "and its own result")
	T.ok(string.find(results[1] or "", "verdict=ok", 1, true) ~= nil, tostring(results[1]))
end)

T.test("techies mines: a mid-air result read long after the landing gives no verdict", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	-- No think for 5 s after the order (the item think held his spell think), and he walked 3000 away meanwhile.
	T.eq(#runAirFlight(true, 600, X, bot, false, true), 1, "ordered in the air")
	bot._loc = Vector(-3000, 0, 0)
	T.stub.time = 606.5
	X.ConsiderAirMine()
	local drops = printedWith("mine-air-drop")
	T.eq(#drops, 1, "one drop line")
	T.ok(string.find(drops[1] or "", "why=late", 1, true) ~= nil, tostring(drops[1]))
	T.eq(#printedWith("mine-air-result"), 0, "no verdict")
	T.eq(#printedWith("mine-air-off"), 0, "not switched off")
	T.eq(bot._air.placed, true, "the landing plan still sees the mine")
end)

T.test("techies mines: the air mine switched off comes back after AIR_OFF_SECONDS", function()
	local R = load()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	runAirFlight(false, 600, X, bot)
	runAirFlight(false, 640, X, bot)
	T.eq(#printedWith("mine-air-off why=refused"), 1, "two fails: off")
	T.eq(#runAirFlight(false, 700, X, bot), 0, "a minute later: still off")
	T.eq(#runAirFlight(true, 650 + R.AIR_OFF_SECONDS, X, bot), 1, "after AIR_OFF_SECONDS: a mid-air mine again")
	T.eq(#printedWith("mine-air-on why=time"), 1, "said once")
	T.eq(bot._airFails, 0, "the fail count starts over")
end)

-- Game 212 t=1561, 1756 and 2329: `mine-plan-end planted=1 of=1` with 3 charges. The old fallbacks moved a spot 40-80,
-- less than a tree's 120, and around a mid-air mine the shorter and turned-in ones sat under the 350 spacing from it.
T.test("techies mines: the corners around a mid-air mine still fit with their nominal spots blocked", function()
	local R = load()
	local r = R.AIR_REST_RADIUS
	local done = { x = -210, y = 0 }
	local angles = R.TriangleAngles(0, 0, done.x, done.y, true)
	-- Block the old nine spots of both corners (a tree, a building).
	local blocked = {}
	for _, angle in ipairs(angles) do
		for i, cand in ipairs(R.SpotCandidates(0, 0, angle, r)) do
			if i <= 9 then
				blocked[#blocked + 1] = cand
			end
		end
	end
	local function spotOk(x, y)
		for _, b in ipairs(blocked) do
			if math.abs(b.x - x) < 1e-6 and math.abs(b.y - y) < 1e-6 then
				return "tree"
			end
		end
		return nil
	end
	local spots, info = R.TriangleSpots({ cx = 0, cy = 0, angles = angles, radius = r, done = done, spotOk = spotOk })
	T.eq(#spots, 2, "both corners found")
	T.eq(info.missing, 0, "none missing")
	T.ok((info.rejects.tree or 0) > 0, "the blocked spots counted")
	local all = { done, spots[1], spots[2] }
	for i = 1, 3 do
		for j = i + 1, 3 do
			local d = math.sqrt((all[i].x - all[j].x) ^ 2 + (all[i].y - all[j].y) ^ 2)
			T.ok(d >= R.PLACEMENT, "mines " .. i .. " and " .. j .. " keep the 350 spacing: " .. d)
		end
	end
	for i, spot in ipairs(spots) do
		local fromCenter = math.sqrt(spot.x ^ 2 + spot.y ^ 2)
		T.ok(fromCenter <= r + 70 + 1e-6, "corner " .. i .. " stays in the mine's 500 of the middle: " .. fromCenter)
	end
end)

T.test("techies mines: the triangle spots keep the old order first and name what blocked them", function()
	local R = load()
	local cands = R.SpotCandidates(0, 0, 0, 210)
	T.ok(cands[1].first == true and math.abs(cands[1].x - 210) < 1e-6, "the nominal spot first")
	T.near(math.sqrt(cands[4].x ^ 2 + cands[4].y ^ 2), 160, 1e-6, "then 50 shorter, as before")
	T.near(math.sqrt(cands[7].x ^ 2 + cands[7].y ^ 2), 250, 1e-6, "then 40 longer, as before")
	T.ok(#cands > 9, "then the wider ones")
	-- Nothing free: every vertex missing, the reasons counted, first= from the nominal spot.
	local spots, info = R.TriangleSpots({
		cx = 0,
		cy = 0,
		angles = { 0, 120, 240 },
		radius = 210,
		spotOk = function()
			return "building"
		end,
	})
	T.eq(#spots, 0, "no spot")
	T.eq(info.missing, 3, "three missing")
	T.eq(info.first, "building", "first=")
	T.eq(R.RejectText(info.rejects), "building:" .. (#cands * 3), "rej=")
	T.eq(R.RejectText({}), "-", "none")
	T.eq(R.RejectText({ tree = 2, mine = 1 }), "mine:1,tree:2", "sorted")
	-- All free: the three nominal spots, as before.
	local free = R.TriangleSpots({ cx = 0, cy = 0, angles = { 0, 120, 240 }, radius = 210, spotOk = function() end })
	T.eq(#free, 3, "three")
	T.near(free[2].x, 210 * math.cos(math.rad(120)), 1e-6, "nominal second vertex")
end)

-- Games 191-192: around a mid-air mine at 210 the other corners at 210 sat 364 from it, 14 over the 350 placement
-- spacing, and often one or both did not fit (game 192 t=1122 `why=spots spots=0`). At AIR_REST_RADIUS they clear it.
T.test("techies mines: the corners around a mid-air mine keep a margin over the 350 spacing", function()
	local R = load()
	local r = R.AIR_REST_RADIUS
	T.ok(r > 210, "wider than the 210 triangle")
	local angles = R.TriangleAngles(0, 0, -210, 0, true)
	local pts = {}
	for i, angle in ipairs(angles) do
		local x, y = math.cos(math.rad(angle)) * r, math.sin(math.rad(angle)) * r
		pts[i] = { x, y }
		local fromAir = math.sqrt((x + 210) ^ 2 + y ^ 2)
		T.ok(fromAir >= 370, "corner " .. i .. " clears the mid-air mine by 20+: " .. fromAir)
		-- A mine 20 off its spot toward the corner still leaves 350.
		T.ok(fromAir - 20 >= 350, "corner " .. i .. " with the mine 20 off")
	end
	local between = math.sqrt((pts[1][1] - pts[2][1]) ^ 2 + (pts[1][2] - pts[2][2]) ^ 2)
	T.ok(between >= 350, "the two corners 350+ apart: " .. between)
	T.ok(r <= 300, "still close around him (mine radius 500)")
end)

-- In the hero script: the landing counts from the first think that sees the flight (game 192 t=1356: a walk-in, the
-- flight 2.8 s after the order), and nothing is decided while the cast may still be coming.
T.test("techies blast: the hero reads the landing from the flight it sees", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local blast = bot:GetAbilityByName("techies_suicide")
	local flightAt = 602.8
	blast.IsTrained = function()
		return true
	end
	blast.GetCastPoint = function()
		return 1
	end
	blast.GetSpecialValueFloat = function()
		return 0.75
	end
	blast.GetCooldownTimeRemaining = function()
		return T.stub.time >= flightAt and 30 or 0
	end
	blast.IsInAbilityPhase = function()
		return T.stub.time >= flightAt - 1 and T.stub.time < flightAt
	end
	bot._blastAt = 600
	bot._blastLoc = Vector(0, 0, 0)
	T.stub.time = 601.5
	X.TrackBlastFlight()
	T.eq(X.BlastLandedAt(), nil, "walking in: no landing yet")
	T.stub.time = 602.2
	X.TrackBlastFlight()
	T.eq(X.BlastLandedAt(), nil, "in the cast point: no landing yet")
	T.stub.time = 602.85
	X.TrackBlastFlight()
	T.near(X.BlastLandedAt(), 603.6, 1e-6, "from the flight seen at 602.85")
	T.stub.time = 603.2
	X.TrackBlastFlight()
	T.near(X.BlastLandedAt(), 603.6, 1e-6, "kept for this order")
end)

-- One Blast Off prints its air line and its post-blast line under a second apart: each from= has its own 3 s.
T.test("techies mines: the spot-reject line is throttled per source", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local info = { rejects = { tree = 3 }, missing = 1, first = "tree" }
	T.stub.time = 600
	X.LogSpotReject("air", 2, 3, 210, false, info)
	T.stub.time = 600.8
	X.LogSpotReject("post-blast", 1, 2, 230, true, info)
	T.stub.time = 601.5
	X.LogSpotReject("air", 2, 3, 210, false, info)
	X.LogSpotReject("post-blast", 2, 2, 230, true, { rejects = {}, missing = 0 })
	local lines = printedWith("mine-spot-reject")
	T.eq(#lines, 2, "one air line and one post-blast line")
	T.ok(string.find(lines[2] or "", "from=post-blast found=1 of=2", 1, true) ~= nil, tostring(lines[2]))
	T.ok(string.find(lines[2] or "", "first=tree rej=tree:3", 1, true) ~= nil, tostring(lines[2]))
end)
