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
