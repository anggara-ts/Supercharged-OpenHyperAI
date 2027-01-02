-- bots/lib/systems/roshan_rules.lua: the step-out, chase-finish and lair rules (#12, #404). A second file next to
-- tests/test_roshan_rules.lua, which two PRs add with the same text (#87, #327), so they merge.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
end

T.test("one step-out at a time per team under 50% Roshan HP (game 135 t=1956-1987)", function()
	local R = rules()
	local out = { hero = "npc_dota_hero_techies", untilAt = 1959 }
	local ok, why = R.StepOutGate(out, "npc_dota_hero_visage", 1957, 0.6, 4.0)
	T.ok(ok and why == "roshan-high", "Roshan over half: no limit")
	ok, why = R.StepOutGate(nil, "npc_dota_hero_techies", 1956, 0.7 * 0.5, 4.0)
	T.ok(ok and why == "free", "first hurt hitter goes out")
	ok, why = R.StepOutGate(out, "npc_dota_hero_visage", 1957, 0.34, 4.0)
	T.ok(not ok and why == "one-out", "second hurt hitter waits while Techies is out")
	ok, why = R.StepOutGate(out, "npc_dota_hero_techies", 1957, 0.34, 4.0)
	T.ok(ok and why == "mine", "the one out stays out")
	ok, why = R.StepOutGate(out, "npc_dota_hero_visage", 1960, 0.34, 4.0)
	T.ok(ok and why == "free", "Techies is back: Visage may go")
	ok, why = R.StepOutGate(out, "npc_dota_hero_visage", 1957, 0.34, 1.2)
	T.ok(ok and why == "ttd", "second would die in under 1.5s: both out")
	ok = R.StepOutGate(out, "npc_dota_hero_visage", 1957, 0.34, 1.5)
	T.ok(not ok, "ttd 1.5 waits")
	ok = R.StepOutGate(out, "npc_dota_hero_visage", 1957, nil, 4.0)
	T.ok(ok, "Roshan HP unknown: no limit")
	T.eq(R.HP_SEEN_WINDOW, 15, "same memory as #416's last-seen window")
end)

T.test("a step-out holds while HP is under its margin (game 135 t=1987)", function()
	local R = rules()
	-- Shadow Demon: 401 HP, roshDmg3s 519 x 1.75 = 908; Roshan last seen at 11%.
	T.ok(R.StepOutHolds(401, 908, 1990, 1997, 0.11), "still under the margin")
	T.ok(not R.StepOutHolds(950, 908, 1990, 1997, 0.11), "healed past the margin")
	T.ok(not R.StepOutHolds(401, 908, 1998, 1997, 0.11), "cap passed")
	T.ok(not R.StepOutHolds(401, 908, 1990, 1997, 0.7), "Roshan over half")
	T.ok(not R.StepOutHolds(401, 908, 1990, 1997, nil), "Roshan HP unknown")
	T.ok(not R.StepOutHolds(401, nil, 1990, nil, 0.11), "no step-out made")
end)

T.test(
	"stepped-out hitters still count; a take well under way is not dropped weak-group (game 132 t=3954-3966)",
	function()
		local R = rules()
		-- Techies stepped out at t=3954 (3s), Shadow Demon at t=3963; Visage dropped few-hitters at t=3965.
		T.ok(R.SteppedOut(3966, nil, 3965), "Shadow Demon's step-out runs")
		T.ok(not R.SteppedOut(3957, nil, 3965), "Techies' ended")
		T.ok(R.SteppedOut(nil, 3962, 3965), "a rotation that ended 3s ago: walking back in")
		T.ok(not R.SteppedOut(nil, 3958, 3965), "a rotation that ended 7s ago")
		T.ok(not R.SteppedOut(nil, nil, 3965), "neither")
		-- The step-out keeps the take's desire (finishing 0.93) instead of 0; at least HIGH (0.525 in this engine).
		T.eq(R.StepOutDesire(0.93, 0.525), 0.93, "finishing kept")
		T.eq(R.StepOutDesire(0.3, 0.525), 0.525, "at least HIGH")
		T.eq(R.StepOutDesire(0, 0.525), 0, "no take: 0")
		-- t=3966: Visage's weak-group drop at roshHp 0.58, foes=0, coming=2 (Visage, Shadow Demon), Techies stepped out.
		local s = { roshRatio = 0.58, foesNear = 0, coming = 1, steppedOut = 1 }
		T.eq(table.concat({ tostring(R.WeakGroupKeeps(s)), select(2, R.WeakGroupKeeps(s)) }, "/"), "true/kept", "kept")
		s.foesNear = 1
		T.eq(select(2, R.WeakGroupKeeps(s)), "foes", "a Dire hero seen near the pit")
		s.foesNear, s.roshRatio = 0, 0.7
		T.eq(select(2, R.WeakGroupKeeps(s)), "roshan-high", "under 40% done")
		s.roshRatio, s.coming, s.steppedOut = 0.5, 1, 0
		T.eq(select(2, R.WeakGroupKeeps(s)), "alone", "one hero")
		T.eq(select(2, R.WeakGroupKeeps({ roshRatio = nil, coming = 3 })), "roshan-high", "HP unknown")
	end
)

T.test("step-out trigger: Roshan's target, or hit by a creep next to him (game 188 t=1510, Lion)", function()
	local R = rules()
	local step, via = R.StepOutTarget(true, 150, false, false)
	T.ok(step, "his attack target steps out")
	T.eq(via, "target", "via=target")
	step, via = R.StepOutTarget(false, 200, true, false)
	T.ok(step, "Lion next to a walking Roshan, a creep hit him, no enemy hero did")
	T.eq(via, "hit", "via=hit")
	T.ok(not R.StepOutTarget(false, 200, true, true), "an enemy hero hit him too: not Roshan's step-out")
	T.ok(not R.StepOutTarget(false, 900, true, false), "a creep hit him far from Roshan (a camp)")
	T.ok(not R.StepOutTarget(false, 200, false, false), "not hit at all")
	T.eq(R.STEP_OUT_HIT_RANGE, 400, "within 400 of Roshan")
end)

T.test("chase finish: a low Roshan walking out of vision keeps the take (game 188 t=1516-1519)", function()
	local R = rules()
	-- t=1519: last seen at 0.30 (t=1508), about 11s ago, no enemy hero near, four of ours walking together.
	local keep, why = R.ChaseFinishKeeps({ seen = false, roshRatio = 0.30, age = 11, foesNear = 0, alliesNear = 4 })
	T.ok(keep, "the finish keeps instead of finish-unsafe(pit=0 foes=0)")
	T.eq(why, "safe-finish", "why=safe-finish")
	T.eq(
		select(2, R.ChaseFinishKeeps({ seen = true, roshRatio = 0.30, age = 0, foesNear = 0, alliesNear = 4 })),
		"seen"
	)
	T.eq(
		select(2, R.ChaseFinishKeeps({ seen = false, roshRatio = 0.55, age = 5, foesNear = 0, alliesNear = 4 })),
		"roshan-high",
		"over SWITCH_FINISH_BELOW (0.4): the old checks decide"
	)
	T.eq(
		select(2, R.ChaseFinishKeeps({ seen = false, roshRatio = 0.30, age = 16, foesNear = 0, alliesNear = 4 })),
		"old",
		"last seen more than the 15s window ago"
	)
	T.eq(
		select(2, R.ChaseFinishKeeps({ seen = false, roshRatio = 0.30, age = 5, foesNear = 1, alliesNear = 4 })),
		"foes"
	)
	T.eq(
		select(2, R.ChaseFinishKeeps({ seen = false, roshRatio = 0.30, age = 5, foesNear = 0, alliesNear = 1 })),
		"alone"
	)
	T.eq(R.CHASE_FINISH_AGE, R.HP_SEEN_WINDOW, "the last-seen HP window")
end)

T.test("roshan rules: no commit while Roshan walks between the lairs (#404, game 189 t=1819)", function()
	local R = rules()
	local radiant, dire = { x = -2984, y = 2349 }, { x = 2980, y = -2816 }
	local lairs = { radiant, dire }
	-- Game 189: commit at t=1819, 19s after the 30:00 change, Roshan seen on his walk.
	T.eq(R.SinceLairChange(1819), 19, "19s after the 30:00 change")
	T.ok(R.LairMoveBlocks(1819, false), "blocked while he walks")
	T.ok(not R.LairMoveBlocks(1819, true), "seen standing at a lair: he arrived")
	T.ok(not R.LairMoveBlocks(1845, false), "45s after the change: no block")
	T.ok(not R.LairMoveBlocks(600, false), "before the first change at 15:00 nothing moves")
	T.eq(R.SinceLairChange(899), nil, "no change before 15:00")
	T.eq(R.SinceLairChange(900), 0, "the first change at 15:00")
	T.ok(R.AtLair({ x = -2800, y = 2500 }, lairs), "a spot inside the Radiant lair")
	T.ok(not R.AtLair({ x = -1000, y = 600 }, lairs), "game 189's hover spot is no lair")
end)

T.test("roshan rules: a commit spot that is no lair follows the clock pit (#404, game 189 t=1844-1875)", function()
	local R = rules()
	local radiant, dire = { x = -2984, y = 2349 }, { x = 2980, y = -2816 }
	local lairs = { radiant, dire }
	local hover = { x = -1000, y = 600 }
	local loc, src = R.TakeLocation(nil, nil, hover, dire, lairs)
	T.eq(src, "follow-lair", "the hover spot follows him")
	T.eq(loc, dire, "to the clock pit")
	loc, src = R.TakeLocation(nil, nil, radiant, dire, lairs)
	T.eq(src, "commit", "a commit at a lair keeps its pit (game 105 fix A.1)")
	T.eq(loc, radiant)
	loc, src = R.TakeLocation(hover, 1, hover, dire, lairs)
	T.eq(src, "seen", "Roshan seen: go to him")
	loc, src = R.TakeLocation(nil, nil, hover, dire, nil)
	T.eq(src, "commit", "no lairs given: the old answer")
end)

-- #87, headless 309 t=1447: Invoker, Roshan's target (via=target) at 486 of 855 HP, read `step-out-wait why=one-out
-- out=techies ttd=3.0 hp=486` (Roshan's 3 s estimate about 486) and died at t=1449. Headless 308 t=2161-2162: Techies,
-- Roshan's target with no enemy hero hitting him, 501 -> 128 HP in a second while the step-out line read roshDmg3s=222:
-- the estimate leaves Roshan's Slam out (7.42 roshan_slam: damage 70, damage_growth 10 per minute, magical).
T.test("Roshan's target steps out at 3 s even with another out; the Slam counts (headless 308, 309)", function()
	local R = rules()
	-- Game 309 t=1447 (24:07), Invoker 25% magic resistance, in melee reach.
	local slam = R.SlamDamage(1447 / 60, 0.25, 150)
	T.near(slam, (70 + 10 * 1447 / 60) * 0.75, 0.01, "Slam at 24:07 after 25% resistance")
	local hurt, need, ttd = R.StepOutRead(486, 486, slam)
	T.ok(hurt, "486 HP is under the margin")
	T.near(ttd, (486 - slam) / 162, 0.01, "ttd after one Slam")
	T.ok(ttd > R.STEP_OUT_TTD_FREE, "over 1.5 s: the old gate made him wait")
	local out = { hero = "npc_dota_hero_techies", untilAt = 1449 }
	local ok, why = R.StepOutGate(out, "npc_dota_hero_invoker", 1447, 0.33, ttd, true)
	T.eq(tostring(ok) .. "/" .. why, "true/target-ttd", "Roshan's target goes out while Techies is out")
	ok, why = R.StepOutGate(out, "npc_dota_hero_invoker", 1447, 0.33, 3.0, true)
	T.eq(tostring(ok) .. "/" .. why, "true/target-ttd", "the old read (ttd=3.0) goes out too")
	ok, why = R.StepOutGate(out, "npc_dota_hero_invoker", 1447, 0.33, 3.0, false)
	T.eq(tostring(ok) .. "/" .. why, "false/one-out", "not his target: waits as before")
	ok = R.StepOutGate(out, "npc_dota_hero_invoker", 1447, 0.33, 3.5, true)
	T.ok(not ok, "his target with 3.5 s left waits")
	-- Game 309 t=1440: Magnus ttd=1.6 and Wisp 2.4 waited while Sniper was out; not Roshan's target, they still wait.
	T.ok(not R.StepOutGate({ hero = "npc_dota_hero_sniper", untilAt = 1442 }, "npc_dota_hero_wisp", 1440, 0.43, 2.4))
	-- Game 308 t=2161 (36:01), Techies 501 HP, roshDmg3s=222, 25% magic resistance.
	slam = R.SlamDamage(2161 / 60, 0.25, 141)
	T.ok(slam > 320 and slam < 325, "Slam at 36:01: about 322 of the 373 lost")
	hurt, need = R.StepOutRead(501, 222, slam)
	T.ok(hurt, "501 HP: steps out a second before the 128 HP line")
	T.ok(need > 700 and need < 715, "margin 222 x 1.75 + Slam")
	T.ok(not R.StepOutRead(501, 222, 0), "without the Slam he stayed (the old read)")
	T.eq(R.SlamDamage(36, 0.25, 600), 0, "out of his reach: no Slam")
	T.near(R.SlamDamage(0, nil, nil), 70, 0.01, "at 0:00 the base 70, resistance not read")
end)

-- #87, the maintainer's decision of 2026-12-28 ("yes exclude bots with HP under 1.75x roshan 3s damage from power
-- calculation"). Headless 308 t=2158-2159: `call desire=0.92 why=finishing ... allies=4 enemies=2 roshHp=0.60` with
-- Techies at 479 HP, Wisp at 0.10-0.25, Magnus at 0.24 and Sniper at 781; Roshan's 3 s estimate on Techies read 222,
-- and Wisp and Techies died to him.
T.test("heroes under 1.75 x Roshan's 3 s damage are not the take's strength (headless 308 t=2158)", function()
	local R = rules()
	local slam = R.SlamDamage(2158 / 60, 0.25, 150)
	local low, need = R.TooHurtForTake(479, 222, slam)
	T.ok(low, "Techies 479 HP does not count")
	T.ok(need > 700 and need < 715, "margin 222 x 1.75 + one Slam, about 711")
	T.ok(R.TooHurtForTake(200, 222, slam), "Wisp does not count")
	T.ok(not R.TooHurtForTake(781, 222, slam), "Sniper 781 HP counts")
	T.ok(not R.TooHurtForTake(479, 222, 0), "out of the Slam's reach: 222 x 1.75 = 389, Techies counts")
	T.ok(R.TooHurtForTake(388, 222, 0), "under 389 he does not")
end)

-- #87, the maintainer's decision of 2026-12-29 (Q20: "count every hero's margin with the Slam in, wherever it stands").
-- Game 314 t=1939-1948: Radiant's take flipped between call and drop every second while the `low=` list changed with
-- each hero's distance to Roshan (Wisp low at 347-349, not at 542-674): the Slam counted only within 450 of him. Magnus
-- at t=1940: `step-out hp=1025 roshDmg3s=537 ... slam=269` (about 32% magic resistance).
T.test("the step-out margin counts the Slam wherever the hero stands (game 314 t=1940, Q20)", function()
	local R = rules()
	local minutes = 1940 / 60
	local slam = R.StepOutSlam(minutes, 0.316)
	T.near(slam, R.SlamDamage(minutes, 0.316, 150), 0.01, "the same Slam as in his reach")
	T.ok(slam > 265 and slam < 273, "about the 269 of the step-out line")
	local low, need = R.TooHurtForTake(1025, 537, slam)
	T.ok(low, "Magnus at 1025 HP is too hurt for the take")
	T.ok(need > 1200 and need < 1215, "537 x 1.75 + the Slam")
	-- The old read at 674 from Roshan: no Slam, so the same Magnus counted again a second later.
	T.ok(not R.TooHurtForTake(1025, 537, R.SlamDamage(minutes, 0.316, 674)), "the old read flipped at 674")
	-- His own step-out reads the same margin, so stepping out does not change the count.
	local hurt, stepNeed = R.StepOutRead(1025, 537, slam)
	T.ok(hurt, "he steps out")
	T.near(stepNeed, need, 0.01, "one margin for the step-out and the take's count")
	T.near(R.StepOutSlam(0, nil), 70, 0.01, "at 0:00 the base 70, resistance not read")
end)

-- The take's count on the stub API (bots/lib/systems/roshan_window.lua TakeStrengthCount): Magnus 674 from Roshan, the
-- game 314 t=1940 numbers. He is too hurt there too, and the low-slam-far line says the Slam out of his reach did it.
T.test("the take's too-hurt count reads the Slam at any distance and says so (game 314 t=1940, Q20)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_magnataur" })
	T.stub.time = 1940
	local W = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local roshan = T.stub.newUnit({
		name = "npc_dota_roshan",
		team = TEAM_NEUTRAL,
		loc = Vector(0, 0, 0),
		hero = false,
		maxHp = 9000,
	})
	roshan.GetEstimatedDamageToTarget = function()
		return 537
	end
	bot.GetMagicResist = function()
		return 0.316
	end
	bot._loc = Vector(674, 0, 0)
	bot._hp = 1025
	local function printed(text)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), text, 1, true) then
				return true
			end
		end
		return false
	end
	local n, low = W.TakeStrengthCount({ bot }, roshan)
	T.eq(n, 0, "674 from Roshan: too hurt, as at 347")
	T.eq(low, "magnataur", "named in low=")
	T.ok(printed("magnataur low-slam-far dist=674 hp=1025"), "the line")
	-- Within his reach the old rule counted the Slam too: no line.
	T.stub.printed = {}
	T.stub.time = 1946
	bot._loc = Vector(300, 0, 0)
	n = W.TakeStrengthCount({ bot }, roshan)
	T.eq(n, 0, "300 from Roshan: too hurt")
	T.ok(not printed("low-slam-far"), "no line in his reach")
	-- Healthy enough: counts at any distance.
	T.stub.time = 1948
	bot._hp = 1300
	bot._loc = Vector(674, 0, 0)
	n = W.TakeStrengthCount({ bot }, roshan)
	T.eq(n, 1, "1300 HP counts")
end)
