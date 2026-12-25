-- bots/lib/systems/kite_rules.lua: the safe window between attacks, the step that keeps the target in range, and
-- the laning last-hit gate (#72).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	return require(GetScriptDirectory() .. "/lib/systems/kite_rules")
end

T.test("kite window: starts at the release, ends before the next wind-up", function()
	local R = rules()
	-- GetLastAttackTime() is the release (game 104 lat-probe). 1.7s per attack, attack point 0.5 at attack speed 1.0:
	-- window 0.1 .. 1.1.
	local from, to, point = R.Window(1.7, 0.5, 1.0)
	T.near(from, 0.1, 1e-9, "from = BUF: the attack is already out")
	T.near(to, 1.1, 1e-9, "to = spa - point - 0.1")
	T.near(point, 0.5, 1e-9, "the wind-up")
	T.eq(R.InWindow(0.05, from, to), false, "right at the release")
	T.eq(R.InWindow(0.3, from, to), true, "the backswing after the release (before game 104's fix: refused)")
	T.eq(R.InWindow(0.8, from, to), true, "between attacks")
	T.eq(R.InWindow(1.2, from, to), false, "next wind-up may have started")
	-- A tiny attack point still counts as 0.25s.
	local fromFast, toFast, pointFast = R.Window(1.0, 0.1, 2.0)
	T.near(fromFast, 0.1, 1e-9, "from = BUF")
	T.near(pointFast, 0.25, 1e-9, "point at least 0.25")
	T.near(toFast, 0.65, 1e-9, "to = 1.0 - 0.25 - 0.1")
end)

T.test("kite window: too fast to kite (Strafe, Mask of Madness)", function()
	local R = rules()
	-- Early game, 1.7s per attack, 300 speed: window 0.1 .. 1.1, a 1.0s gap, 300 units of room.
	local from, to = R.Window(1.7, 0.5, 1.0)
	T.eq((R.TooFast(from, to, 300)), false, "long gap kites")
	-- 0.6s per attack (wind-up counted as 0.25s): window 0.1 .. 0.25, a 0.15s gap.
	from, to = R.Window(0.6, 0.3, 2.0)
	local tooFast, gap = R.TooFast(from, to, 350)
	T.eq(tooFast, true, "fast attacks skip")
	T.ok(gap < 0.35, "gap below 0.35s")
	-- A 0.4s gap at 200 speed is only 80 units of room.
	T.eq((R.TooFast(0, 0.4, 200)), true, "slow hero, short room")
end)

T.test("kite step: attacker is the target keeps the old rule", function()
	local R = rules()
	-- Melee hero 150 away, our range 600: min(250, 600 - 150 - 30) = 250.
	local step, x, y = R.Step(0, 0, -150, 0, -150, 0, 600)
	T.near(step, 250, 1e-6, "full step")
	T.near(x, 250, 1e-6, "away from the attacker")
	T.near(y, 0, 1e-6, "straight away")
	-- 400 away with range 600: 600 - 400 - 30 = 170.
	step = R.Step(0, 0, -400, 0, -400, 0, 600)
	T.near(step, 170, 1e-6, "step shrinks to stay in range")
	-- 530 away: 40 left, below the 60 minimum.
	T.eq(R.Step(0, 0, -530, 0, -530, 0, 600), nil, "no room")
end)

T.test("kite step: lane creep hits us while we attack another creep", function()
	local R = rules()
	-- We attack a creep 500 to the east; a melee creep hits us from the west: stepping east only brings the target
	-- closer, so the full step.
	local step = R.Step(0, 0, -100, 0, 500, 0, 550)
	T.near(step, 250, 1e-6, "toward the target")
	-- Target to the west next to the attacker, range 550: like the hero case, 550 - 30 - 150 = 370 -> 250 cap.
	step = R.Step(0, 0, -100, 0, -150, 0, 550)
	T.near(step, 250, 1e-6, "away from both")
	-- Target 500 north, attacker west, range 550: the step east must keep |(s, -500)| <= 520 -> s <= 143.
	step = R.Step(0, 0, -100, 0, 0, 500, 550)
	T.near(step, math.sqrt(520 * 520 - 500 * 500), 1e-6, "sideways step limited by the target")
	-- Target already at the edge north: no room east.
	T.eq(R.Step(0, 0, -100, 0, 0, 518, 550), nil, "target at the edge")
	-- Attacker on top of us: no direction.
	T.eq(R.Step(0, 0, 0, 0, 100, 0, 550), nil, "no direction")
end)

T.test("kite: last hit due keeps the attack", function()
	local R = rules()
	T.eq(R.LastHitDue(60, 55, 0), false, "one hit short, nobody else hits it")
	T.eq(R.LastHitDue(60, 55, 10), true, "a creep hit lands first")
	T.eq(R.LastHitDue(50, 55, 0), true, "killable now")
	T.eq(R.LastHitDue(0, 55, 0), false, "dead creep")
	T.near(R.StepSeconds(250, 250), 1.0, 1e-9, "step time")
	T.near(R.StepSeconds(250, 0), 2.5, 1e-9, "a rooted or 0-speed read stays finite")
end)

-- The per-think hook with stub units: a ranged bot farming a camp, a melee neutral hitting it, between attacks.
-- awayOff: leave KiteRules.AWAY_STEP_ON as shipped (off).
local function kiteScene(attackerName, attackerTeam, heroName, awayOff)
	local bot = T.stub.reset({ hero = heroName or "npc_dota_hero_lina", time = 300 })
	local SpecialUnits = require(GetScriptDirectory() .. "/lib/hero/special_units")
	-- The step away is off in the game (2026-12-24 decision); these tests keep its code working.
	if not awayOff then
		require(GetScriptDirectory() .. "/lib/systems/kite_rules").AWAY_STEP_ON = true
	end
	local here = bot:GetLocation()
	local attacker = T.stub.newUnit({ name = attackerName, team = attackerTeam, loc = here + Vector(-100, 0, 0) })
	local target = T.stub.newUnit({ name = attackerName, team = attackerTeam, loc = here + Vector(300, 0, 0) })
	attacker.GetAttackTarget = function()
		return bot
	end
	local moves = {}
	bot.GetAttackRange = function()
		return 600
	end
	bot.GetAttackTarget = function()
		return target
	end
	bot.GetActiveMode = function()
		return BOT_MODE_FARM
	end
	bot.WasRecentlyDamagedByCreep = function()
		return true
	end
	bot.GetAttackPoint = function()
		return 0.5
	end
	bot.GetAttackSpeed = function()
		return 1.0
	end
	-- 0.6 after the release (window 0.1 .. 1.1): enough of the step's window left after FIT_MARGIN (0.3) for a
	-- MIN_STEP walk at 300 speed (left = 0.2). Tighter samples are used by tests that check the late-window cut.
	bot.GetLastAttackTime = function()
		return GameTime() - 0.6
	end
	bot.Action_MoveToLocation = function(_, location)
		moves[#moves + 1] = location
	end
	return bot, SpecialUnits, attacker, target, moves
end

local function printedWith(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test("kite hook: jungling steps back from the neutral and reports the result", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(#moves, 1, "one move order")
	T.ok(moves[1].x > bot:GetLocation().x, "away from the neutral")
	T.ok(printedWith("kind=jungle") ~= nil, "from line names the kind")
	-- The bot walks the step (a think before the check), then the mode walks it back: still counts as moved.
	local start = bot._loc
	bot._loc = moves[1]
	SpecialUnits.KiteResultTick(bot)
	bot._loc = start
	-- A minute later: the result line for the jungle kind.
	T.stub.time = T.stub.time + 61
	bot.GetLastAttackTime = function()
		return GameTime() - 5
	end
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=jungle")
	T.ok(result ~= nil and string.find(result, "steps=1", 1, true) ~= nil, "result line: " .. tostring(result))
	T.ok(string.find(result or "", "moved=1", 1, true) ~= nil, "moved counted: " .. tostring(result))
end)

T.test("kite hook: a step right after the release, inside the old window's wind-up, reads early=yes", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	local R = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
	-- spa 2.0 → window 0.1 .. 1.4: 0.3s after the release still fits MIN_STEP after FIT_MARGIN 0.3 / EARLY_WALK_DIV
	-- (default spa 1.7 leaves under MIN_STEP). Wind-up 0.5s: the window before game 104's fix refused this step.
	bot.GetSecondsPerAttack = function()
		return 2.0
	end
	bot.GetLastAttackTime = function()
		return GameTime() - 0.3
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(#moves, 1, "one move order")
	local line = printedWith("kind=jungle")
	T.ok(
		line ~= nil and string.find(line, "window=0.10-1.40", 1, true) ~= nil,
		"window from the release: " .. tostring(line)
	)
	T.ok(string.find(line or "", "early=yes", 1, true) ~= nil, "early=yes: " .. tostring(line))
	-- #72 game 105 / 111: 1.1s left to the window's end, no turn (the target is ahead), 300 speed: cut to
	-- (1.1 - FIT_MARGIN) / EARLY_WALK_DIV * 300
	T.near(
		moves[1].x - bot:GetLocation().x,
		(1.1 - R.FIT_MARGIN) / R.EARLY_WALK_DIV * 300,
		1e-6,
		"the early step cut to what fits"
	)
end)

T.test("kite hook: no early step when the walk and the turn do not fit (#72 game 105)", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	-- 0.3s per attack less: window 0.1 .. 0.8, 0.3s after the release 0.5s are left: 75 units, but a slowed bot at
	-- 200 speed walks 50 in 0.25s
	bot.GetSecondsPerAttack = function()
		return 1.4
	end
	bot.GetCurrentMovementSpeed = function()
		return 200
	end
	bot.GetLastAttackTime = function()
		return GameTime() - 0.3
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.eq(#moves, 0, "no move order")
end)

T.test("kite: the early step fits the walk EARLY_WALK_DIV times and the turn (#72 game 105 / 111)", function()
	local R = rules()
	local margin = R.FIT_MARGIN
	local div = R.EARLY_WALK_DIV
	-- 1.1s left, no turn, 300 speed: (1.1 - FIT_MARGIN) / EARLY_WALK_DIV * 300 (0.8 leaves under MIN_STEP at 0.3).
	T.near(R.FitEarlyStep(250, 300, 1.1, 0), (1.1 - margin) / div * 300, 1e-9, "cut to what fits")
	T.near(R.FitEarlyStep(50, 300, 1.1, 0), 50, 1e-9, "a short step stays")
	-- 1.2s left with a 0.15 turn: enough for MIN_STEP after /3 and FIT_MARGIN 0.3.
	T.near(R.FitEarlyStep(250, 300, 1.2, 0.15), (1.2 - 0.15 - margin) / div * 300, 1e-9, "the turn and margin count")
	T.eq(R.FitEarlyStep(250, 300, 0.55, 0.1), nil, "under MIN_STEP: no early step")
	-- A step east with the target west of its end: a 180 degree turn at the base rate 0.6, after 11.5 degrees.
	T.near(
		R.StepTurnSeconds(0, 0, 100, 0, -300, 0, "npc_dota_hero_lina"),
		0.03 * math.rad(180 - 11.5) / 0.6,
		1e-9,
		"turn back to the target"
	)
	T.eq(R.StepTurnSeconds(0, 0, 100, 0, 400, 0, "npc_dota_hero_lina"), 0, "target ahead: no turn")
end)

T.test("kite: the window-end attack and the late-due count (#72 game 105)", function()
	local R = rules()
	local plan = { at = 10, stepAt = 9 }
	T.eq(R.WindowAttackDue(9.9, plan, 8.5), false, "window not over")
	T.eq(R.WindowAttackDue(10.1, plan, 8.5), true, "over, no attack since the step")
	T.eq(R.WindowAttackDue(10.1, plan, 9.5), false, "an attack went out after the step")
	T.eq(R.WindowAttackDue(10.7, plan, 8.5), true, "still fresh inside WINDOW_ATTACK_STALE 0.8")
	T.eq(R.WindowAttackDue(10.9, plan, 8.5), false, "no think for 0.8s: stale")
	-- Due at 10 (the release before the step + seconds per attack), 0.25s slack.
	T.eq(R.LateDue(9, 10, 10.2), false, "on time")
	T.eq(R.LateDue(9, 10, 10.3), true, "0.3s late")
	T.eq(R.LateDue(9, 10, 8.5), true, "no attack since the step")
end)

T.test(
	"kite hook: one step per attack cycle, then the attack order at the window's end (#72 game 105 / 108)",
	function()
		local bot, SpecialUnits, attacker, target, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
		bot.GetNearbyNeutralCreeps = function()
			return { attacker }
		end
		local R = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
		-- Released 0.6s ago (window 0.1 .. 1.1): the step's window ends at the release + 1.1 - FIT_MARGIN.
		-- (0.7 leaves only 0.1 s after FIT_MARGIN 0.3, under MIN_STEP.)
		local release = GameTime() - 0.6
		bot.GetLastAttackTime = function()
			return release
		end
		T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
		local first = moves[1]
		local windowEnd = 1.1 - R.FIT_MARGIN
		T.stub.time = T.stub.time + 0.05
		T.eq(SpecialUnits.TryKiteInAttack(bot), true, "the same step goes on")
		T.eq(#moves, 2, "one more move order")
		T.near(moves[2].x, first.x, 1e-6, "to the same end point, not a new step from here")
		bot._loc = first
		T.stub.time = T.stub.time + 0.05
		T.eq(SpecialUnits.TryKiteInAttack(bot), false, "at the end: no second step in this cycle")
		T.eq(#moves, 2, "no new move order")
		local attacks = {}
		bot.Action_AttackUnit = function(_, unit)
			attacks[#attacks + 1] = unit
		end
		bot.GetAttackTarget = function()
			return nil
		end
		-- The window ends with no attack of ours released since the step: the attack order again, once.
		-- Already advanced 0.1 from the 0.6 release (since 0.7); jump to windowEnd (0.8 with FIT_MARGIN 0.3).
		T.stub.time = T.stub.time + (windowEnd - 0.7) + 0.01
		T.eq(SpecialUnits.TryKiteInAttack(bot), true, "the attack order")
		T.eq(attacks[1], target, "on the same target")
		T.ok(printedWith("window-attack kind=jungle") ~= nil, "the window-attack line")
		T.stub.time = T.stub.time + 1 / 30
		SpecialUnits.TryKiteInAttack(bot)
		T.eq(#attacks, 1, "once")
	end
)

T.test("kite hook: window-attack retries after a failed guard (#72 game 111)", function()
	local bot, SpecialUnits, attacker, target, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	local R = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
	local release = GameTime() - 0.6
	bot.GetLastAttackTime = function()
		return release
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	local windowEnd = 1.1 - R.FIT_MARGIN
	bot._loc = moves[1]
	local attacks = {}
	bot.Action_AttackUnit = function(_, unit)
		attacks[#attacks + 1] = unit
	end
	-- First think at the window's end: a last-hit overlay owns the bot (guard fails); the plan must stay.
	bot._lhOwn = true
	bot.GetAttackTarget = function()
		return nil
	end
	T.stub.time = T.stub.time + (windowEnd - 0.6) + 0.01
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "guard failed: no attack yet")
	T.eq(#attacks, 0, "no attack order")
	T.ok(bot._kiteWindowAttack ~= nil, "plan kept for a later think")
	-- Overlay gone: the next think still inside WINDOW_ATTACK_STALE issues the attack.
	bot._lhOwn = nil
	T.stub.time = T.stub.time + 1 / 30
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "retry attacks")
	T.eq(attacks[1], target, "on the same target")
	T.eq(bot._kiteWindowAttack, nil, "plan cleared after the order")
end)

T.test("kite hook: a step at the release itself waits for BUF", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	bot.GetLastAttackTime = function()
		return GameTime() - 0.05
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step yet")
	T.eq(#moves, 0, "no move order")
end)

T.test("kite hook: laning keeps the attack when a last hit is due, and counts it in the baseline", function()
	local bot, SpecialUnits, attacker, target, moves = kiteScene("npc_dota_creep_badguys_melee", TEAM_DIRE)
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	bot.GetAttackDamage = function()
		return 60
	end
	target._hp = 40
	target.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and { attacker, target } or {}
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.eq(#moves, 0, "no move order")
	-- The same creep at full HP: the step goes ahead.
	bot._kitePending = nil
	target._hp = 550
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped without a last hit")
	T.ok(printedWith("kind=lane") ~= nil, "from line names the kind")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=lane")
	T.ok(
		result ~= nil and string.find(result, "no-step=last-hit:1", 1, true) ~= nil,
		"result line: " .. tostring(result)
	)
end)

T.test("kite hook: no step in retreat, while invisible or under a hold", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "retreat")
	bot.GetActiveMode = function()
		return BOT_MODE_FARM
	end
	bot._castHoldUntil = DotaTime() + 1
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "cast hold")
	bot._castHoldUntil = nil
	bot.IsInvisible = function()
		return true
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "invisible")
	T.eq(#moves, 0, "no move order")
end)

T.test("kite hook: an error prints once as [SHy-ERROR] instead of vanishing in the call site's pcall", function()
	local bot, SpecialUnits = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetActiveMode = function()
		error("boom")
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step again")
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "[SHy-ERROR]", 1, true) and string.find(line, "kite: ", 1, true) then
			count = count + 1
		end
	end
	T.eq(count, 1, "printed once")
end)

T.test("chase step: toward a hero running out of range", function()
	local R = rules()
	-- Range 600; the hero is 590 away now and 700 away at our next attack: step 700 - 570 = 130 toward it.
	local step, x, y = R.ChaseStep(0, 0, 590, 0, 700, 0, 600)
	T.near(step, 130, 1e-6, "just enough")
	T.near(x, 130, 1e-6, "toward where it heads")
	T.near(y, 0, 1e-6, "straight")
	-- Running far: the step is capped at 250.
	T.near((R.ChaseStep(0, 0, 600, 0, 1000, 0, 600)), 250, 1e-6, "capped")
	-- Only a little out of range: at least the 60 minimum.
	T.near((R.ChaseStep(0, 0, 575, 0, 600, 0, 600)), 60, 1e-6, "minimum step")
	-- Running sideways at the same distance, or toward us: no chase.
	T.eq(select(4, R.ChaseStep(0, 0, 580, 0, 575, 100, 600)), "not-away", "sideways")
	T.eq(select(4, R.ChaseStep(0, 0, 580, 0, 300, 0, 600)), "not-away", "coming at us")
	-- In range now (game 064 t=2444: Zeus, range 380, stepped toward Death Prophet at 193): no step, even when the
	-- extrapolation says it runs off.
	T.eq(select(4, R.ChaseStep(0, 0, 193, 0, 680, 0, 380)), "in-range", "in range now")
	T.eq(select(4, R.ChaseStep(0, 0, 300, 0, 450, 0, 600)), "in-range", "stays in range")
	-- Already well past our range: the mode walks after it.
	T.eq(select(4, R.ChaseStep(0, 0, 900, 0, 1100, 0, 600)), "far", "too far")
end)

T.test("chase: next attack time and attack range between hulls", function()
	local R = rules()
	-- 1.7s per attack, 0.8s since the last release, wind-up 0.5s: the next release 0.9s from now.
	T.near(R.NextAttackIn(1.7, 0.8, 0.5), 0.9, 1e-9, "the rest of the cycle")
	T.near(R.NextAttackIn(1.7, 2.0, 0.5), 0.5, 1e-9, "attack overdue: a whole wind-up from now")
	T.eq(R.InAttackRange(640, 600, 24, 24), true, "hulls count")
	T.eq(R.InAttackRange(660, 600, 24, 24), false, "out of range")
end)

-- A ranged bot attacking an enemy hero that runs east.
-- heroName: the bot (default Lina); flagOff: leave KiteRules.CHASE_STEP_ON and AWAY_STEP_ON as shipped (off).
local function chaseScene(heroName, flagOff)
	local bot, SpecialUnits, _, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL, heroName, flagOff)
	-- The chase step is off in the game for heroes not on KiteRules.CHASE_STEP_HEROES; these tests keep its code
	-- working for every hero.
	if not flagOff then
		require(GetScriptDirectory() .. "/lib/systems/kite_rules").CHASE_STEP_ON = true
	end
	local here = bot:GetLocation()
	-- A real enemy hero of the stub game (a made-up one has no player and reads as an illusion).
	local runner = T.stub.teams[TEAM_DIRE][2]
	runner._loc = here + Vector(590, 0, 0)
	runner.GetExtrapolatedLocation = function()
		return here + Vector(700, 0, 0)
	end
	bot.GetAttackTarget = function()
		return runner
	end
	bot.WasRecentlyDamagedByCreep = function()
		return false
	end
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	return bot, SpecialUnits, runner, moves
end

T.test("chase hook: steps toward a running hero and reports inRangeNext", function()
	local bot, SpecialUnits, runner, moves = chaseScene()
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(#moves, 1, "one move order")
	T.ok(moves[1].x > bot:GetLocation().x, "toward the runner")
	T.ok(printedWith("kind=chase") ~= nil, "chase line")
	-- At the next attack the runner is 600 away: in range.
	runner._loc = bot:GetLocation() + Vector(600, 0, 0)
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=chase")
	T.ok(result ~= nil and string.find(result, "inRangeNext=1", 1, true) ~= nil, "result line: " .. tostring(result))
end)

T.test("chase hook: a melee unit hitting the bot wins, and no chase into a tower", function()
	local bot, SpecialUnits, runner, moves = chaseScene()
	-- spa 2.0 → window 0.1 .. 1.4: a later south step (turn back to the runner) still fits MIN_STEP after
	-- FIT_MARGIN 0.3 (default spa 1.7 / since 0.6 leaves under MIN_STEP once the turn is on).
	bot.GetSecondsPerAttack = function()
		return 2.0
	end
	bot.GetLastAttackTime = function()
		return GameTime() - 0.7
	end
	-- The runner still in range, so the step away from the creep keeps it there.
	local runnerAt = runner._loc
	runner._loc = bot:GetLocation() + Vector(550, 0, 0)
	-- He stays there (game 106 fix: a kite step that leaves a running target out of range is refused).
	local runnerAhead = runner.GetExtrapolatedLocation
	runner.GetExtrapolatedLocation = function()
		return runner._loc
	end
	-- A melee creep hits the bot from the north: the step goes south, away from it, not east after the runner.
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", loc = bot:GetLocation() + Vector(0, 100, 0) })
	creep.GetAttackTarget = function()
		return bot
	end
	bot.WasRecentlyDamagedByCreep = function()
		return true
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and { creep } or {}
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.ok(moves[1].y < bot:GetLocation().y, "away from the creep, not after the runner")
	T.ok(printedWith("kind=lane") ~= nil, "lane step")
	-- No creep, but an enemy tower covers the step end: no chase, counted in the baseline.
	bot._kitePending = nil
	runner._loc = runnerAt
	runner.GetExtrapolatedLocation = runnerAhead
	bot.GetNearbyLaneCreeps = function()
		return {}
	end
	bot.WasRecentlyDamagedByCreep = function()
		return false
	end
	local tower = T.stub.newUnit({ name = "npc_dota_badguys_tower1_mid", loc = runner:GetLocation(), hero = false })
	tower.IsBuilding = function()
		return true
	end
	tower.GetAttackRange = function()
		return 700
	end
	bot.GetNearbyTowers = function()
		return { tower }
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase under the tower")
	T.eq(#moves, 1, "no new move order")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=chase")
	T.ok(result ~= nil and string.find(result, "no-step=tower:1", 1, true) ~= nil, "result line: " .. tostring(result))
end)

T.test("chase: extrapolation horizon and outnumbered gate", function()
	local R = rules()
	T.eq(R.ChaseHorizon(4.83), 1.0, "game 064 t=2444: about 5s ahead capped at 1s")
	T.near(R.ChaseHorizon(0.4), 0.4, 1e-9, "the next attack comes first")
	T.eq(R.ChaseHorizon(-1), 0, "never negative")
	T.ok(R.ChaseOutnumbered(2, 1), "two enemies, alone")
	T.ok(R.ChaseOutnumbered(3, 2), "three against two")
	T.ok(not R.ChaseOutnumbered(2, 2), "allies match")
	T.ok(not R.ChaseOutnumbered(1, 1), "the target alone")
	T.ok(R.NOT_BASELINE.fast and not R.NOT_BASELINE.tower, "fast is not a baseline sample, a gate is")
	T.ok(R.NOT_BASELINE.outnumbered, "outnumbered runs outside the window: no baseline")
end)

T.test("chase hook: no step toward a group, counted as a no-step reason only", function()
	local bot, SpecialUnits, runner, moves = chaseScene()
	-- A second enemy hero next to the runner; the bot alone (the stub's allies stand 100 apart: move them away).
	for _, member in ipairs(T.stub.teams[bot:GetTeam()]) do
		if member ~= bot then
			member._loc = Vector(-7000, -7000, 0)
		end
	end
	local other = T.stub.teams[TEAM_DIRE][3]
	other._loc = runner:GetLocation() + Vector(100, 0, 0)
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase")
	T.eq(#moves, 0, "no move order")
	T.ok(printedWith("chase-skip why=outnumbered") ~= nil, "chase-skip line")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=chase")
	-- The gate runs before the window check now, so it is no like-for-like baseline (KiteRules.NOT_BASELINE).
	T.ok(result ~= nil and string.find(result, "base=0", 1, true) ~= nil, "not a baseline sample: " .. tostring(result))
	T.ok(string.find(result or "", "no-step=outnumbered:1", 1, true) ~= nil, "reason: " .. tostring(result))
end)

T.test("chase: the step ends before the next wind-up can start", function()
	local R = rules()
	-- Game 065 t=229 Dark Willow: window 0.35-0.73, since 0.37, a 250 step at about 300 speed takes 0.83s.
	T.near(R.FitChaseStep(250, 300, 0.73 - 0.37), 108, 1e-6, "cut to 0.36s of walking")
	T.eq(R.FitChaseStep(250, 300, 1.0), 250, "fits")
	T.eq(R.FitChaseStep(250, 300, 0.1), nil, "30 units: not worth an order")
	T.eq(R.FitChaseStep(250, 300, -0.2), nil, "window over")
end)

T.test("chase hook: the attack follows the step, at once when the target is back in range", function()
	local bot, SpecialUnits, runner, moves = chaseScene()
	local attacks, queued = {}, {}
	bot.Action_AttackUnit = function(_, unit)
		attacks[#attacks + 1] = unit
	end
	bot.ActionQueue_AttackUnit = function(_, unit)
		queued[#queued + 1] = unit
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(#moves, 1, "one move order")
	T.eq(queued[1], runner, "the attack is queued behind the step")
	-- Mid-step the runner is back in range and the bot is walking (no attack target): attack now.
	bot.GetAttackTarget = function()
		return nil
	end
	bot.GetTarget = function()
		return runner
	end
	runner._loc = bot:GetLocation() + Vector(560, 0, 0)
	T.stub.time = T.stub.time + 0.1
	SpecialUnits.KiteResultTick(bot)
	T.eq(attacks[1], runner, "re-attacked once in range")
	SpecialUnits.KiteResultTick(bot)
	T.eq(#attacks, 1, "once per step")
	-- The next frame through the whole hook: the runner still flees, no new step over the attack.
	runner.GetExtrapolatedLocation = function()
		return bot:GetLocation() + Vector(700, 0, 0)
	end
	T.stub.time = T.stub.time + 1 / 30
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step after the attack")
	T.eq(#moves, 1, "still the one move order")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local line = printedWith("chase-result")
	T.ok(line ~= nil and string.find(line, "result=attacked", 1, true) ~= nil, "result: " .. tostring(line))
	T.ok(string.find(line or "", "reattack=frame", 1, true) ~= nil, "which order: " .. tostring(line))
end)

T.test("chase hook: no re-attack on a target the mode left", function()
	local bot, SpecialUnits, runner = chaseScene()
	local attacks = {}
	bot.Action_AttackUnit = function(_, unit)
		attacks[#attacks + 1] = unit
	end
	bot.ActionQueue_AttackUnit = function() end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	local other = T.stub.teams[TEAM_DIRE][3]
	bot.GetAttackTarget = function()
		return nil
	end
	bot.GetTarget = function()
		return other
	end
	runner._loc = bot:GetLocation() + Vector(560, 0, 0)
	T.stub.time = T.stub.time + 0.1
	SpecialUnits.KiteResultTick(bot)
	T.eq(#attacks, 0, "the mode targets another hero")
end)

T.test("chase hook: too-fast attacks are a no-step reason, not a baseline sample", function()
	local bot, SpecialUnits, _, moves = chaseScene()
	bot.GetSecondsPerAttack = function()
		return 0.5
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase")
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase again, same attack cycle")
	T.eq(#moves, 0)
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=chase")
	T.ok(result ~= nil and string.find(result, "base=0", 1, true) ~= nil, "not in base=: " .. tostring(result))
	T.ok(string.find(result or "", "no-step=fast:1", 1, true) ~= nil, "counted once: " .. tostring(result))
end)

T.test("kite result: fromHit names a hit by the creep we stepped from", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	local attackerLast = -50
	attacker.GetLastAttackTime = function()
		return attackerLast
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(#moves, 1)
	-- The neutral releases an attack on the bot after the step.
	attackerLast = GameTime() + 0.1
	T.stub.time = T.stub.time + 0.2
	SpecialUnits.KiteResultTick(bot)
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=jungle")
	T.ok(result ~= nil and string.find(result, "fromHit=1", 1, true) ~= nil, "fromHit counted: " .. tostring(result))
end)

T.test("kite hook: no step while team roam's overlay owns a hit (#171 bot._lhOwn), one skip line", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	bot._lhOwn = { unit = attacker, t = GameTime() }
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no kite step")
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "still none")
	T.eq(#moves, 0, "no move order over the overlay's swing")
	local lines = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "kite-skip why=overlay-owns", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 1, "logged once per hold")
	bot._lhOwn = nil
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "kites again once the overlay let go")
end)

T.test("chase hook: no chase step while the overlay owns a hit", function()
	local bot, SpecialUnits, _, moves = chaseScene()
	bot._lhOwn = { t = GameTime() }
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase")
	T.eq(#moves, 0)
	T.ok(printedWith("kite-skip why=overlay-owns kind=chase") ~= nil, "skip line names the chase")
end)

T.test("chase step is off in the game: no chase step toward a running hero", function()
	local bot, SpecialUnits, _, moves = chaseScene()
	require(GetScriptDirectory() .. "/lib/systems/kite_rules").CHASE_STEP_ON = false
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no chase step")
	T.eq(#moves, 0, "no move order")
end)

-- #72 game 106 / 108 / 109 / 111: late-attack 12 of 88 then 12 of 41 then 15 of 38 then 10 of 38; Viper 9 of 26 with
-- only 3 early steps. The window ended when the next wind-up may start, but after a step the bot still has to turn
-- back to the target; FIT_MARGIN (0.3 since game 111) covers the turn ramp and move start/stop.
T.test(
	"kite: the step's window ends the turn back earlier, and no step leaves the target (#72 game 106 / 111)",
	function()
		local R = rules()
		T.near(
			R.StepWindowEnd(1.1, 0.15),
			0.95 - R.FIT_MARGIN,
			1e-9,
			"the turn and FIT_MARGIN come off the window's end"
		)
		T.near(R.StepWindowEnd(1.1, 0), 1.1 - R.FIT_MARGIN, 1e-9, "target ahead: FIT_MARGIN only")
		T.near(R.StepWindowEnd(1.1, nil), 1.1 - R.FIT_MARGIN, 1e-9, "no turn given: FIT_MARGIN only")
		-- Range 600, hulls 24 + 24: in range up to 648 between the centres.
		T.eq(R.TargetLeavesRange(0, 0, 640, 0, 600, 24, 24), false, "640 away: still in range")
		T.eq(R.TargetLeavesRange(0, 0, 0, 700, 600, 24, 24), true, "700 away: out of range")
		T.eq(R.NOT_BASELINE.turn, true, "a step too late for the turn is not a baseline sample")
	end
)

-- A melee neutral on us that is also our attack target: the step goes away from him, so the bot turns back 180.
local function turnScene()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	bot.GetAttackTarget = function()
		return attacker
	end
	-- Lina: the base turn rate 0.6 (last_hit_rules.lua), a 180 degree turn after the 11.5 degree tolerance.
	local turn = 0.03 * math.rad(180 - 11.5) / 0.6
	return bot, SpecialUnits, attacker, moves, turn
end

T.test("kite hook: no step past the window's end less the turn back (#72 game 106)", function()
	local bot, SpecialUnits, _, moves, turn = turnScene()
	-- Window 0.1 .. 1.1; less the turn (0.147) it ends at 0.953. 1.0 after the release: too late for a step.
	bot.GetLastAttackTime = function()
		return GameTime() - 1.0
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.eq(#moves, 0, "no move order")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=jungle")
	T.ok(result ~= nil and string.find(result, "turn:1", 1, true) ~= nil, "no-step=turn: " .. tostring(result))
	T.ok(string.find(result or "", "base=0", 1, true) ~= nil, "not a baseline sample: " .. tostring(result))
	T.ok(turn > 0.14 and turn < 0.15, "turn " .. turn)
end)

T.test(
	"kite hook: the attack order goes at the window's end less the turn, the step stops there (#72 game 106)",
	function()
		local bot, SpecialUnits, attacker, moves, turn = turnScene()
		local R = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
		-- spa 2.0 → window 0.1 .. 1.4: with FIT_MARGIN 0.3 and a 180 turn, a later step at 0.65 still fits MIN_STEP
		-- (default spa 1.7 / to 1.1 leaves under MIN_STEP once the margin is 0.3).
		bot.GetSecondsPerAttack = function()
			return 2.0
		end
		local to = 2.0 - 0.5 - R.BUF
		-- 0.65 after the release (not early: point 0.5 + BUF).
		local release = GameTime() - 0.65
		bot.GetLastAttackTime = function()
			return release
		end
		T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
		T.ok(moves[1].x > bot:GetLocation().x, "away from him")
		T.near(
			bot._kiteWindowAttack.at,
			release + to - turn - R.FIT_MARGIN,
			1e-6,
			"the attack order at the window's end less the turn and FIT_MARGIN"
		)
		local line = printedWith("kind=jungle")
		T.ok(line ~= nil and string.find(line, "turn=0.15", 1, true) ~= nil, "from line turn=: " .. tostring(line))
		-- Past that end, still short of the step's end point: no move order over the attack.
		local attacks = {}
		bot.Action_AttackUnit = function(_, unit)
			attacks[#attacks + 1] = unit
		end
		bot.GetAttackTarget = function()
			return nil
		end
		-- (GameTime() is the stub's time + 90)
		T.stub.time = T.stub.time + (to - turn - R.FIT_MARGIN - 0.65) + 0.01
		T.eq(SpecialUnits.TryKiteInAttack(bot), true, "the attack order")
		T.eq(attacks[1], attacker, "on him")
		T.stub.time = T.stub.time + 1 / 30
		bot.GetAttackTarget = function()
			return attacker
		end
		T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no move order after it")
		T.eq(#moves, 1, "only the first move")
	end
)

T.test("kite hook: no step when the target will be out of range after it (#72 game 106)", function()
	local bot, SpecialUnits, attacker, target, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	-- He runs east: 950 from the bot by the step's end (90 east, the step cut to its window), 860 from it, past range
	-- 600 + hulls 48.
	target.GetExtrapolatedLocation = function()
		return bot:GetLocation() + Vector(950, 0, 0)
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.eq(#moves, 0, "no move order")
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	local result = printedWith("result kind=jungle")
	T.ok(
		result ~= nil and string.find(result, "target-leaves:1", 1, true) ~= nil,
		"no-step=target-leaves: " .. tostring(result)
	)
end)

T.test("chase: on for the heroes of the allow list only (game 106 decision: Huskar)", function()
	local R = rules()
	T.eq(R.CHASE_STEP_ON, false, "off for every hero as shipped")
	T.eq(R.ChaseStepOn("npc_dota_hero_huskar"), true, "Huskar on the list")
	T.eq(R.ChaseStepOn("npc_dota_hero_lina"), false, "Lina not")
	T.eq(R.ChaseStepOn(nil), false, "no name")
	R.CHASE_STEP_ON = true
	T.eq(R.ChaseStepOn("npc_dota_hero_lina"), true, "the switch turns it on for every hero")
	R.CHASE_STEP_ON = false
end)

T.test("chase: what the step did to our next attack", function()
	local R = rules()
	-- Step at 10.0, our next attack due at 10.5 (release 9.2 + 1.3 per attack).
	T.eq(R.ChaseAttackOutcome(10.0, 10.5, 9.2), "lost", "no release since the step")
	T.eq(R.ChaseAttackOutcome(10.0, 10.5, 10.6), "kept", "within 0.25s of the due time")
	T.eq(R.ChaseAttackOutcome(10.0, 10.5, 10.9), "late", "0.4s past it")
end)

T.test("chase hook: with the switch off, Huskar steps and Lina does not", function()
	local bot, SpecialUnits, _, moves = chaseScene("npc_dota_hero_lina", true)
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "Lina: no chase step")
	T.eq(#moves, 0, "no move order")
	local huskar, SpecialUnitsHuskar, _, huskarMoves = chaseScene("npc_dota_hero_huskar", true)
	T.eq(huskar:GetUnitName(), "npc_dota_hero_huskar", "the stub bot is Huskar")
	-- 2026-12-24 decision: the chase step stays with the step away off.
	T.eq(require(GetScriptDirectory() .. "/lib/systems/kite_rules").AWAY_STEP_ON, false, "step away as shipped")
	T.eq(SpecialUnitsHuskar.TryKiteInAttack(huskar), true, "Huskar: chase step")
	T.eq(#huskarMoves, 1, "one move order")
	T.ok(printedWith("range=600") ~= nil, "chase line with the range")
end)

T.test("chase hook: one step per attack cycle, then the spells' turn; the result line says what it did", function()
	local bot, SpecialUnits, runner, moves = chaseScene("npc_dota_hero_huskar", true)
	-- spa 2.0 → window 0.1 .. 1.4: 0.7 after the release leaves 0.2 after FIT_MARGIN 0.3 (default spa under MIN_STEP).
	bot.GetSecondsPerAttack = function()
		return 2.0
	end
	local release = GameTime() - 0.7
	bot.GetLastAttackTime = function()
		return release
	end
	bot.ActionQueue_AttackUnit = function() end
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	-- The next think, same cycle, the runner still flees: no new move, the hook lets the spells run.
	T.stub.time = T.stub.time + 1 / 30
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no second step in the cycle")
	T.eq(#moves, 1, "still the one move order")
	-- Our next attack released on time (due 2.0s after the last one), the runner 600 away at the check.
	release = release + 2.0
	runner._loc = bot:GetLocation() + Vector(600, 0, 0)
	T.stub.time = T.stub.time + 2
	SpecialUnits.KiteResultTick(bot)
	local line = printedWith("chase-result")
	T.ok(line ~= nil and string.find(line, "attack=kept", 1, true) ~= nil, "attack kept: " .. tostring(line))
	T.ok(string.find(line or "", "distStep=590", 1, true) ~= nil, "distance at the step: " .. tostring(line))
	T.ok(string.find(line or "", "distAfter=600", 1, true) ~= nil, "distance at the check: " .. tostring(line))
	-- NextIn was 1.0 at since=0.7 (spa 2.0); ChaseHorizon caps at 1.0.
	T.ok(string.find(line or "", "horizon=1.00", 1, true) ~= nil, "horizon: " .. tostring(line))
end)

T.test("chase hook: an open baseline sample does not swallow the step's result", function()
	local bot, SpecialUnits = chaseScene("npc_dota_hero_huskar", true)
	bot.ActionQueue_AttackUnit = function() end
	-- A lane baseline sample from a think ago is still open.
	bot._kitePending = { kind = "lane", stepped = false, at = GameTime(), checkAt = GameTime() + 1, window = 1 }
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.eq(bot._kitePending.kind, "chase", "the chase step's sample")
	T.eq(bot._kitePending.stepped, true, "a step")
end)

-- #72 game 107 / 108 / 109 / 111: late-attack 11 of 60 then 12 of 41 then 15 of 38 then 10 of 38; Viper late-due 9 of
-- 11. Only the early step was cut to the time left; Viper's later steps were 250 at since=0.36-0.38 with the window
-- ending at 0.59-0.65 less a 0.15 turn. Game 108 / 109 / 111: StepWindowEnd also reserves FIT_MARGIN (0.3 since
-- game 111).
T.test("kite: every step fits the step's window (#72 game 107 / 111)", function()
	local R = rules()
	-- Viper-like: window end 0.62 less a 0.15 turn and FIT_MARGIN, 0.37 after the release: under MIN_STEP.
	T.eq(R.FitStep(250, 300, R.StepWindowEnd(0.62, 0.15) - 0.37), nil, "under MIN_STEP: no step")
	T.near(R.StepWindowEnd(0.62, 0.15), 0.62 - 0.15 - R.FIT_MARGIN, 1e-9, "window end less turn and FIT_MARGIN")
	T.near(R.FitStep(250, 300, 0.3), 90, 1e-9, "cut to 0.3 s of walking")
	T.eq(R.FitStep(80, 300, 0.5), 80, "a short step stays")
	T.eq(R.FitStep(250, 300, -0.1), nil, "window over")
	T.eq(R.FitChaseStep(250, 300, 0.3), R.FitStep(250, 300, 0.3), "the chase step fits the same way")
	T.eq(R.NOT_BASELINE.fit, true, "a step with no time left is not a baseline sample")
end)

T.test("kite hook: a later step is cut to its window; none when under MIN_STEP (#72 game 107 / 111)", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	local R = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
	-- 0.6 after the release (not early: point 0.5 + BUF; window 0.1 .. 1.1, target ahead: no turn):
	-- left = 0.5 - FIT_MARGIN at 300 speed. (0.65 leaves only 0.15 s after FIT_MARGIN 0.3, under MIN_STEP.)
	bot.GetLastAttackTime = function()
		return GameTime() - 0.6
	end
	local left = 0.5 - R.FIT_MARGIN
	T.eq(SpecialUnits.TryKiteInAttack(bot), true, "stepped")
	T.near(moves[1].x - bot:GetLocation().x, left * 300, 1e-6, "cut to what fits in left")
	local line = printedWith("kind=jungle")
	T.ok(
		string.find(line or "", string.format("full=250 left=%.2f", left), 1, true) ~= nil,
		"from line full= left=: " .. tostring(line)
	)
	-- The next cycle 0.75 after its release: left under MIN_STEP (FIT_MARGIN already took 0.3 off the window end),
	-- no-step=fit, no baseline sample. (0.85 after the release reads as turn: windowEnd is 0.8.)
	local bot2, SpecialUnits2, attacker2, _, moves2 = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL)
	bot2.GetNearbyNeutralCreeps = function()
		return { attacker2 }
	end
	bot2.GetLastAttackTime = function()
		return GameTime() - 0.75
	end
	T.eq(SpecialUnits2.TryKiteInAttack(bot2), false, "no step")
	T.eq(#moves2, 0, "no move order")
	T.stub.time = T.stub.time + 61
	SpecialUnits2.KiteResultTick(bot2)
	local result = printedWith("result kind=jungle")
	T.ok(result ~= nil and string.find(result, "fit:1", 1, true) ~= nil, "no-step=fit: " .. tostring(result))
	T.ok(string.find(result or "", "base=0", 1, true) ~= nil, "not a baseline sample: " .. tostring(result))
end)

-- 2026-12-24 decision (PR #347): over games 234-242, 30 of 88 steps away from a melee unit lost the next attack and 33
-- delayed it, for about 5% fewer hits taken (hit-after 0.83 against 0.88). The step away is off; the chase step stays.
T.test("kite: the step away is off as shipped, Huskar's chase step stays (2026-12-24 decision)", function()
	local R = rules()
	T.eq(R.AWAY_STEP_ON, false, "no step away as shipped")
	T.eq(R.ChaseStepOn("npc_dota_hero_huskar"), true, "Huskar still takes the chase step")
end)

T.test("kite hook: with the step away off, a melee neutral on the bot gets no step and one kite-off line", function()
	local bot, SpecialUnits, attacker, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL, nil, true)
	bot.GetNearbyNeutralCreeps = function()
		return { attacker }
	end
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step")
	T.stub.time = T.stub.time + 1 / 30
	T.eq(SpecialUnits.TryKiteInAttack(bot), false, "no step on the next think either")
	T.eq(#moves, 0, "no move order")
	T.eq(bot._kiteWindowAttack, nil, "no window-end attack planned")
	local offLines, stepLines = 0, 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "kite-off", 1, true) then
			offLines = offLines + 1
		end
		if string.find(line, "[SHy-KITE]", 1, true) and string.find(line, " from ", 1, true) then
			stepLines = stepLines + 1
		end
	end
	T.eq(offLines, 1, "one kite-off line for both thinks")
	T.eq(stepLines, 0, "no step line")
	T.ok(printedWith("kite-off kind=jungle attacker=neutral_kobold") ~= nil, "names the kind and the attacker")
	-- A minute later: no result line for the jungle kind (no step and no baseline sample).
	T.stub.time = T.stub.time + 61
	SpecialUnits.KiteResultTick(bot)
	T.eq(printedWith("result kind=jungle"), nil, "no jungle result line")
end)

T.test("attack mode: X.TryKite gives no step from a melee hero on the bot with the step away off", function()
	local bot, SpecialUnits, _, _, moves = kiteScene("npc_dota_neutral_kobold", TEAM_NEUTRAL, nil, true)
	-- A real enemy hero of the stub game (a made-up one has no player and reads as an illusion), melee and on us.
	local melee = T.stub.teams[TEAM_DIRE][2]
	melee.GetAttackRange = function()
		return 150
	end
	melee.GetAttackTarget = function()
		return bot
	end
	T.eq(SpecialUnits.TryKite(bot, melee), false, "no step")
	T.eq(#moves, 0, "no move order")
	T.ok(printedWith("kite-off kind=hero") ~= nil, "kite-off line for the hero kind")
end)
