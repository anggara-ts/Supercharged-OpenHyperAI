-- bots/lib/systems/walk_hit_rules.lua and walk_hit.lua (#392): passing hits while a walk mode moves the bot. Which
-- walks may hit, the target in front of the walk, the hold until the attack point, and the trip deadlines.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	return require(GetScriptDirectory() .. "/lib/systems/walk_hit_rules")
end

T.test("walk-hit: skip reasons in order, walk modes only", function()
	local R = rules()
	local ok = { mode = "rune", moving = true, ready = true, now = 100 }
	T.eq(R.SkipWhy(ok), nil, "a rune walk with the attack ready")
	T.eq(R.SkipWhy({ mode = "retreat", moving = true, ready = true }), "mode", "retreat never")
	T.eq(R.SkipWhy({ mode = "laning", moving = true, ready = true }), "mode", "laning has its own rules")
	T.eq(R.SkipWhy({ mode = "attack", moving = true, ready = true }), "mode", "attack hits on its own")
	T.eq(R.SkipWhy({ mode = "wisdom_shrine", hold = true, moving = true, ready = true }), "hold", "another hold")
	T.eq(R.SkipWhy({ mode = "ward", busy = true, moving = true, ready = true }), "busy", "channel or cast")
	T.eq(R.SkipWhy({ mode = "farm", invisible = true, moving = true, ready = true }), "invisible", "invisible")
	T.eq(R.SkipWhy({ mode = "farm", moving = false, ready = true }), "still", "not walking")
	T.eq(R.SkipWhy({ mode = "farm", moving = true, ready = false }), "cooldown", "attack not ready")
	T.eq(
		R.SkipWhy({ mode = "defend_tower_bot", moving = true, ready = true, now = 10, cooldownUntil = 11 }),
		"retry",
		"retry cooldown after a hold without a hit"
	)
end)

T.test("walk-hit: attack ready from the release time", function()
	local R = rules()
	-- 1.7 s per attack, 0.3 s wind-up: the release at 10.0, the next wind-up may start at 11.4.
	T.eq(R.AttackReady(11.3, 10.0, 1.7, 0.3), false, "cooling down")
	T.eq(R.AttackReady(11.4, 10.0, 1.7, 0.3), true, "next wind-up can start")
	T.eq(R.AttackReady(11.4, nil, 1.7, 0.3), false, "no attack time")
	T.near(R.Windup(0.5, 1.25), 0.4, 1e-9, "attack point over attack speed")
end)

T.test("walk-hit: walk direction from location samples", function()
	local R = rules()
	local ux, uy, speed = R.WalkDir(0, 0, 10, 90, 0, 10.3)
	T.near(ux, 1, 1e-9, "east")
	T.near(uy, 0, 1e-9, "no y")
	T.near(speed, 300, 1e-6, "300 per second")
	T.eq(R.WalkDir(0, 0, 10, 20, 0, 10.3), nil, "too slow: standing")
	T.eq(R.WalkDir(0, 0, 10, 90, 0, 10), nil, "no time passed")
end)

T.test("walk-hit: target in front, kill first, then lowest HP", function()
	local R = rules()
	-- Walking east (1, 0), ranged (600).
	local candidates = {
		{ dx = 400, dy = 0, reach = 624, hp = 300, hit = 60 }, -- ahead, full HP
		{ dx = 300, dy = 200, reach = 624, hp = 100, hit = 60 }, -- 34 degrees, lower HP
		{ dx = -300, dy = 0, reach = 624, hp = 10, hit = 60 }, -- behind: never
		{ dx = 900, dy = 0, reach = 624, hp = 10, hit = 60 }, -- out of range: never
	}
	local index, turn, kill = R.Pick(1, 0, candidates, false)
	T.eq(index, 2, "lowest HP in front")
	T.ok(turn > 30 and turn < 40, "turn about 34 degrees")
	T.eq(kill, false, "100 HP is not a kill")
	candidates[5] = { dx = 500, dy = -100, reach = 624, hp = 55, hit = 60 }
	index, _, kill = R.Pick(1, 0, candidates, false)
	T.eq(index, 5, "a creep the hit kills goes first")
	T.eq(kill, true, "kill")
	candidates[5].tower = true
	T.eq((R.Pick(1, 0, candidates, false)), 2, "nothing within an enemy tower's range")
	-- 70 degrees off the walk: too much turn.
	T.eq((R.Pick(1, 0, { { dx = 100, dy = 275, reach = 624, hp = 10, hit = 60 } }, false)), nil, "turn too wide")
end)

T.test("walk-hit: melee target close to the walk line only", function()
	local R = rules()
	-- Melee reach 174: a creep 150 away at 45 degrees is 106 off the line.
	local off = { { dx = 106, dy = 106, reach = 174, hp = 50, hit = 60 } }
	T.eq((R.Pick(1, 0, off, true)), nil, "melee: 106 off the path")
	T.eq((R.Pick(1, 0, off, false)), 1, "the same creep is fine for a ranged hero")
	T.eq((R.Pick(1, 0, { { dx = 150, dy = 60, reach = 174, hp = 50, hit = 60 } }, true)), 1, "melee: 60 off")
end)

T.test("walk-hit: hold ends at the attack point", function()
	local R = rules()
	local o = { alive = true, modeOk = true, lastAttack = 5, ownAttack = 5, inRange = true, now = 10.2, since = 10 }
	o.cap = R.HoldCap(0.3)
	T.near(o.cap, 0.65, 1e-9, "wind-up + slack")
	T.eq(R.HoldWhy(o), nil, "winding up")
	o.lastAttack = 10.3
	T.eq(R.HoldWhy(o), "hit", "the release moved GetLastAttackTime")
	o.lastAttack = 5
	o.now = 10.7
	T.eq(R.HoldWhy(o), "cap", "no swing in time")
	o.now = 10.2
	o.inRange = false
	T.eq(R.HoldWhy(o), "chase", "target walked out of range")
	o.alive = false
	T.eq(R.HoldWhy(o), "dead", "target died")
	o.lastAttack = 10.2
	T.eq(R.HoldWhy(o), "hit", "a melee kill lands on the release frame: a hit, not dead")
	T.eq(R.Stale(0.6), false, "a normal hold")
	T.eq(R.Stale(30), true, "a hold left over through a death")
	T.eq(R.HoldCap(2.0), R.HOLD_MAX, "capped at HOLD_MAX")
	T.eq(R.NeedsCooldown("cap"), true, "cap: retry cooldown")
	T.eq(R.NeedsCooldown("hit"), false, "hit: none")
end)

T.test("walk-hit: trip deadlines", function()
	local R = rules()
	-- Wisdom shrine, 420 s interval, window closes 8 s after the mark. 12 s to the mark, 10 s of walk: 10 s spare.
	T.eq(R.MarkSkip(12, 420, 8, 10, 0.4), false, "plenty of time")
	-- 2 s to the mark, 9 s of walk: closes in 10, 1 s spare < 0.4 + 1.5.
	T.eq(R.MarkSkip(2, 420, 8, 9, 0.4), true, "the hit could miss the window")
	-- 2 s after the mark (toNext 418), 3 s of walk: closes in 6, 3 s spare.
	T.eq(R.MarkSkip(418, 420, 8, 3, 0.4), false, "after the mark with time left")
	T.eq(R.MarkSkip(413, 420, 8, 3, 0.4), true, "7 s after the mark: closes in 1")
	-- Runes on the 120 s grid: 20 s before a spawn to 10 s after.
	T.eq(R.RuneSkip(600 + 5), true, "just after a spawn")
	T.eq(R.RuneSkip(600 + 60), false, "mid-interval")
	T.eq(R.RuneSkip(600 + 105), true, "15 s before a spawn")
	T.eq(R.DefendSkip(3, true), true, "3 s from a tower under attack")
	T.eq(R.DefendSkip(8, true), false, "far")
	T.eq(R.DefendSkip(3, false), false, "tower not hit")
	T.eq(R.StatDue(100, nil, 1), true, "first stat line")
	T.eq(R.StatDue(130, 100, 1), false, "a minute apart")
	T.eq(R.StatDue(100, nil, 0), false, "no hits yet")
end)

-- The hook on the stub: a ward walk east past a creep, the hold until GetLastAttackTime moves.
local function walkSetup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 660 })
	local W = require(GetScriptDirectory() .. "/lib/systems/walk_hit")
	bot._loc = Vector(0, 0, 0)
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", hp = 40, loc = Vector(400, 0, 0) })
	function creep:GetActualIncomingDamage()
		return 50
	end
	local orders = {}
	local state = { lastAttack = 0 }
	function bot:Action_AttackUnit(unit, once)
		orders[#orders + 1] = { unit = unit, once = once }
	end
	function bot:GetActiveMode()
		return BOT_MODE_WARD
	end
	function bot:GetCurrentActionType()
		-- The stub fabricates BOT_ACTION_TYPE_* values; the game has MOVE_TO = 2.
		return BOT_ACTION_TYPE_MOVE_TO
	end
	function bot:GetAttackTarget()
		return nil
	end
	function bot:GetAttackRange()
		return 600
	end
	function bot:GetAttackPoint()
		return 0.3
	end
	function bot:GetAttackSpeed()
		return 1.0
	end
	function bot:GetLastAttackTime()
		return state.lastAttack
	end
	function bot:GetNearbyLaneCreeps()
		return { creep }
	end
	return bot, W, creep, orders, state
end

local function printed(what)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, what, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("walk-hit hook: hits a creep in front, holds until the attack point", function()
	local bot, W, creep, orders, state = walkSetup()
	T.eq(W.Think(bot, false), false, "first sample: no direction yet")
	T.stub.time = T.stub.time + 0.3
	bot._loc = Vector(100, 0, 0)
	T.eq(W.Think(bot, false), true, "walking east, creep 300 ahead")
	T.eq(#orders, 1, "one attack order")
	T.eq(orders[1].unit, creep, "on the creep")
	T.eq(W.HoldModeThink(bot), true, "mode Think held during the wind-up")
	T.stub.time = T.stub.time + 0.1
	T.eq(W.Think(bot, false), true, "re-orders the attack while held")
	state.lastAttack = GameTime()
	T.eq(W.HoldModeThink(bot), false, "released at the attack point")
	T.eq(bot._walkHit, nil, "hold cleared")
	T.eq(printed("walk-hit mode=ward"), 1, "walk-hit line")
	T.eq(printed("kill=yes"), 1, "40 HP, 50 per hit: a kill")
	T.eq(printed("why=hit"), 1, "released on the hit")
end)

T.test("walk-hit hook: no swing in time ends the hold and waits", function()
	local bot, W, _, orders = walkSetup()
	W.Think(bot, false)
	T.stub.time = T.stub.time + 0.3
	bot._loc = Vector(100, 0, 0)
	T.eq(W.Think(bot, false), true, "ordered")
	T.stub.time = T.stub.time + 0.7
	T.eq(W.HoldModeThink(bot), false, "cap after wind-up + slack")
	T.eq(printed("why=cap"), 1, "cap line")
	bot._loc = Vector(300, 0, 0)
	T.eq(W.Think(bot, false), false, "retry cooldown")
	T.eq(#orders, 1, "no second order")
end)

T.test("walk-hit hook: no hit with an enemy hero near, or when the overlay hit", function()
	local bot, W, _, orders = walkSetup()
	W.Think(bot, false)
	T.stub.time = T.stub.time + 0.3
	bot._loc = Vector(100, 0, 0)
	T.eq(W.Think(bot, true), false, "the last-hit overlay ordered this frame")
	local enemy = T.stub.teams[TEAM_DIRE][1]
	enemy._loc = Vector(900, 0, 0)
	T.stub.time = T.stub.time + 0.05
	T.eq(W.Think(bot, false), false, "enemy hero within 1200")
	T.eq(#orders, 0, "no order")
	T.eq(printed("walk-hit-skip why=hero"), 1, "skip line")
end)

T.test("walk-hit hook: #190's fresh path-fight owns the attack, a stale stamp does not", function()
	local bot, W, _, orders = walkSetup()
	W.Think(bot, false)
	T.stub.time = T.stub.time + 0.3
	bot._loc = Vector(100, 0, 0)
	bot._standFightTarget = {}
	bot._pathFightAt = DotaTime()
	T.eq(W.Think(bot, false), false, "path-fight stamped this frame")
	T.eq(#orders, 0, "no order")
	T.stub.time = T.stub.time + 0.2
	T.eq(W.Think(bot, false), true, "stale stamp, _standFightTarget alone is no signal")
end)

-- The defended tower's hit read from its HP drop (live game 2026-12-13: WasRecentlyDamagedByCreep on a tower is
-- refused by the engine, "isn't a bot!").
T.test("TowerHpHit: an HP drop counts as a hit for 2s, the first read knows nothing", function()
	local R = require(GetScriptDirectory() .. "/lib/systems/walk_hit_rules")
	local seen, hit = R.TowerHpHit(nil, 1800, 100)
	T.eq(hit, false, "first read")
	seen, hit = R.TowerHpHit(seen, 1800, 100.5)
	T.eq(hit, false, "same HP")
	seen, hit = R.TowerHpHit(seen, 1750, 101)
	T.eq(hit, true, "HP dropped")
	seen, hit = R.TowerHpHit(seen, 1750, 102.9)
	T.eq(hit, true, "within 2s of the drop")
	seen, hit = R.TowerHpHit(seen, 1760, 103.5)
	T.eq(hit, false, "2.5s after the drop, HP back up")
	T.eq(seen.hp, 1760, "stores the last HP")
end)
