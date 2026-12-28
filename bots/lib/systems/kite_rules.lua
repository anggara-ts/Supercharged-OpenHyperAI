-- Shared bot system: pure kiting rules (no bot API calls), so they can be tested with plain numbers (#72).
-- Used by bots/lib/hero/special_units.lua (X.TryKite, X.TryKiteAny).
local KiteRules = {}
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
-- LuaJIT (the game) has math.atan2; Lua 5.3 (the local test runner) has math.atan(y, x).
local atan2 = math.atan2 or math.atan

-- Seconds added on both sides of the safe window, see KiteRules.Window.
KiteRules.BUF = 0.1
-- A ranged bot kites; a melee attacker is what it kites from (Dota's melee heroes have 150-300 range).
KiteRules.MELEE_RANGE = 320
-- Longest and shortest step. Shorter than 60 is not worth an order; 250 is the step used since #43.
KiteRules.MAX_STEP = 250
KiteRules.MIN_STEP = 60
-- The step ends at least this far inside our attack range of the target, so the next attack needs no walk back.
KiteRules.RANGE_MARGIN = 30
-- The chase step (a step toward a hero running out of range) is off, except for CHASE_STEP_HEROES: in games 065 and 067 the target was in range at
-- the next attack after 5 of 23 and 4 of 19 steps, against 2 of 6 and 4 of 12 without a step, so stepping did not
-- help (#72 tracker item 8, decided in advance: "if it still does not beat no-step, drop the chase step"). The
-- outnumbered skip stays; the step away from melee units is AWAY_STEP_ON below. true turns it back on for every hero.
KiteRules.CHASE_STEP_ON = false
-- Heroes that take the chase step while CHASE_STEP_ON is off, by unit name (maintainer, 2026-12-03 after game 106:
-- "yes please debug huskar chase-step, we might apply to other heroes too"). Add a hero here to try it on him.
-- Huskar is a ranged hero: Valve datafeed hero_id 59 attack_capability 2 (ranged; Axe, melee, reads 1), attack_range
-- 400, attack_rate 1.6, projectile_speed 1400. The datafeed has no attack point; the game's GetAttackPoint() reads
-- 0.300 for him ([SHy-LH] probe lines). A melee hero on this list would get nothing: the kite hook and X.TryChase
-- (bots/lib/hero/special_units.lua) leave out every bot with attack range <= MELEE_RANGE.
KiteRules.CHASE_STEP_HEROES = { npc_dota_hero_huskar = true }
function KiteRules.ChaseStepOn(unitName)
	return KiteRules.CHASE_STEP_ON or KiteRules.CHASE_STEP_HEROES[unitName] == true
end
-- The step away from a melee hero, lane creep or neutral hitting the bot (kinds hero, lane and jungle; X.KiteStep in
-- bots/lib/hero/special_units.lua) is off (maintainer, 2026-12-24, PR #347: the default "turn the non-chase kite steps
-- off and keep the chase kite"). Over games 234-242 (the same code since 12-05), 30 of 88 such steps lost the next
-- attack (late-attack) and 33 delayed it (late-due), for about 5% fewer hits taken (hit-after 0.83 per step against
-- 0.88 without one); the fixes after games 105 to 111 did not bring it down. The chase step (CHASE_STEP_ON,
-- CHASE_STEP_HEROES) is not touched. true turns the step away back on; the tests keep its code working.
KiteRules.AWAY_STEP_ON = false

-- The safe window between two attacks, in seconds since the last attack. GetLastAttackTime() is the moment the
-- attack is released (game 104 lat-probe, #72: the value moved 1.02-1.12 wind-ups after the wind-up started, for 7
-- ranged heroes over 20-60 attacks each; docs/BOT_API_RUNTIME.md "Attack timing"), so:
--   from  BUF                  (the attack is already out; until game 104 this was point + BUF, a whole wind-up
--                               late, in case "last" was the start)
--   until spa - point - BUF    (the next wind-up starts at spa - point after the release)
-- point = attack point / attack speed (as combat.lua GetAttackProDelayTime), at least 0.25s. The third value is
-- point (the wind-up), for KiteRules.NextAttackIn.
function KiteRules.Window(secondsPerAttack, attackPoint, attackSpeed)
	local point = math.max(attackPoint / math.max(attackSpeed, 0.1), 0.25)
	return KiteRules.BUF, secondsPerAttack - point - KiteRules.BUF, point
end

-- Too fast to kite (maintainer, #96: with Strafe, Mask of Madness or Hurricane Pike stepping only costs attacks):
-- the gap must be at least 0.35s and long enough to walk 100+ units at the hero's speed.
function KiteRules.TooFast(from, to, moveSpeed)
	local gap = to - from
	return gap < 0.35 or gap * math.max(1, moveSpeed) < 100, gap
end

function KiteRules.InWindow(since, from, to)
	return since >= from and since <= to
end

-- How far to step from the bot (bx, by) straight away from the attacker (ax, ay) while the bot's attack target
-- (tx, ty) stays within range - RANGE_MARGIN. Returns the step length (MIN_STEP..MAX_STEP) and the end point, or
-- nil when no step of at least MIN_STEP keeps the target in range. When the attacker is the target this is the
-- old rule min(250, range - dist - 30).
-- Solves |B + s*u - T| <= R for the largest s, u the unit vector from the attacker to the bot:
--   s^2 + 2 s (P.u) + |P|^2 - R^2 <= 0,  P = B - T.
function KiteRules.Step(bx, by, ax, ay, tx, ty, range)
	local ux, uy = bx - ax, by - ay
	local len = math.sqrt(ux * ux + uy * uy)
	if len < 1 then
		return nil
	end
	ux, uy = ux / len, uy / len
	local reach = range - KiteRules.RANGE_MARGIN
	if reach <= 0 then
		return nil
	end
	local px, py = bx - tx, by - ty
	local pu = px * ux + py * uy
	local disc = pu * pu - (px * px + py * py) + reach * reach
	if disc < 0 then
		return nil
	end
	local root = math.sqrt(disc)
	local low, high = -pu - root, -pu + root
	local step = math.min(KiteRules.MAX_STEP, high)
	if step < KiteRules.MIN_STEP or step < low then
		return nil
	end
	return step, bx + ux * step, by + uy * step
end

-- Laning (#72): a last hit is due when the creep's HP, minus what others will deal to it by the time the step and
-- our next attack are over, is within one hit of ours. Then the bot keeps its attack order instead of stepping.
--   hp            the creep's HP now
--   ourHit        what our attack deals to it (after armour)
--   othersDamage  damage the creep takes from others within that time (Fu.GetTotalAttackWillRealDamage)
function KiteRules.LastHitDue(hp, ourHit, othersDamage)
	return hp > 0 and hp - othersDamage <= ourHit
end

-- Seconds the step takes at the bot's movement speed (at least 100, so a slowed bot gives a finite time).
function KiteRules.StepSeconds(step, moveSpeed)
	return step / math.max(100, moveSpeed)
end

-- Seconds to turn, at the end of a step from (bx, by) to (ex, ey), from the step's heading to face the target (tx, ty)
-- (bots/lib/systems/last_hit_rules.lua: Valve datafeed turn rates, 11.5 degree tolerance). unitName picks the rate.
function KiteRules.StepTurnSeconds(bx, by, ex, ey, tx, ty, unitName)
	local hx, hy = ex - bx, ey - by
	if hx == 0 and hy == 0 then
		return 0
	end
	local heading = math.deg(atan2(hy, hx))
	local angle = LastHitRules.TurnAngle(heading, tx - ex, ty - ey)
	return LastHitRules.TurnTime(angle, LastHitRules.TurnRate(unitName))
end

-- Extra seconds beyond the turn back (#72 game 108 / 109 / 111 fix). LastHitRules.TurnTime is a lower bound (the turn
-- ramps up; last_hit_rules.lua), and the move order's start/stop needs room. Game 108: late-attack 12 of 41 (~29%),
-- late-due 14 of 41; FIT_MARGIN 0.1. Game 109: still 15 of 38 late-attack (~39%), late-due 16 of 38; Zeus 9 of 14.
-- Game 111 (FIT_MARGIN 0.2 / EARLY_WALK_DIV 3): non-chase late-attack 10 of 38 (~26%), late-due 10 of 38; early steps
-- still step~60-80 with left~0.45-0.65 and several window-attack=0 misses. 0.3s leaves more for the ramp and refuses
-- the tight early/later steps that cost a full attack cycle. Used in StepWindowEnd (attack order / cycle end earlier)
-- and FitEarlyStep.
KiteRules.FIT_MARGIN = 0.3
-- Early-step walk divisor (#72 game 105 used 2; game 109: x2 + 0.1s margin still late on Zeus / Dark Willow). The
-- walk is counted EARLY_WALK_DIV times against the time left after turn + FIT_MARGIN (move start/stop + turn ramp).
KiteRules.EARLY_WALK_DIV = 3

-- The early step (#72 game 105): a step in the backswing right after the release (since < point + BUF, the part the
-- window before game 104's fix refused) doubled the steps (33 to 74) and raised the late attacks (2 to 14). It is
-- taken only when the walk, counted EARLY_WALK_DIV times, plus the turn back to the target and FIT_MARGIN ends
-- before the next wind-up may start: step seconds * EARLY_WALK_DIV + turn + FIT_MARGIN <= timeLeft (KiteRules.Step
-- ends inside range, so no walk back is needed: the extra walk counts are margin for the move order's start/stop and
-- the turn ramp). timeLeft: the window's end less the time since the release. Returns the step cut to what fits, or
-- nil when that is under MIN_STEP. A step later in the window (not early) fits its walk once in the step's window
-- (KiteRules.FitStep, game 107 / 111 fix).
function KiteRules.FitEarlyStep(step, moveSpeed, timeLeft, turnSeconds)
	local walk = (timeLeft - (turnSeconds or 0) - KiteRules.FIT_MARGIN) / KiteRules.EARLY_WALK_DIV
	local reach = math.max(0, walk) * math.max(100, moveSpeed)
	-- 1e-6: float noise on timeLeft - FIT_MARGIN (e.g. 0.4 - 0.3) can put a MIN_STEP walk a hair under.
	if reach + 1e-6 < KiteRules.MIN_STEP then
		return nil
	end
	return math.min(step, reach)
end

-- The window's end for one step (#72 game 106 fix): KiteRules.Window ends when the next wind-up may start, but after
-- a step the bot faces away and has to turn back to the target before that wind-up (game 106: late-attack 12 of 88
-- steps, late-due 28 of 88; Viper 9 of 26 with only 3 early steps, so the late ones were the later steps). The window
-- of a step ends turnSeconds (KiteRules.StepTurnSeconds) + FIT_MARGIN earlier (game 108 / 109 / 111: turn alone, then
-- 0.1s, then 0.2s, still left late-due high on game 111): no step starts after it, the cycle's step stops there and
-- the attack order goes there.
function KiteRules.StepWindowEnd(to, turnSeconds)
	return to - math.max(0, turnSeconds or 0) - KiteRules.FIT_MARGIN
end

-- Every step fits its window (#72 game 107 fix: late-attack 11 of 60 steps, late-due 21 of 60; Viper late-due 9 of 11).
-- Before, only the early step was cut to the time left (KiteRules.FitEarlyStep); a later step kept KiteRules.Step's
-- length, up to MAX_STEP: Viper's were 250 at since=0.36-0.38 with the window ending at 0.59-0.65 less a 0.15 turn, so
-- the walk alone (about 0.8 s at 300 speed) ran past the next wind-up. timeLeft: the step's window end
-- (KiteRules.StepWindowEnd, which already reserves the turn and FIT_MARGIN) less the time since the release. Returns
-- the step cut to what the bot walks in that time, or nil when that is under MIN_STEP (no-step=fit; the chase step's
-- no-step=no-time). The walk uses all of timeLeft (attack order at arrive; turn after the order, covered by
-- FIT_MARGIN + the turn already taken off StepWindowEnd). Game 109 tried reserving the turn from the walk too, but
-- that refused every later 180-degree step (attacker = target) once FIT_MARGIN was 0.2; game 111 raises FIT_MARGIN
-- instead.
function KiteRules.FitStep(step, moveSpeed, timeLeft)
	local reach = math.max(0, timeLeft) * math.max(100, moveSpeed)
	-- 1e-6: float noise on timeLeft - FIT_MARGIN (e.g. 0.4 - 0.3) can put a MIN_STEP walk a hair under.
	if reach + 1e-6 < KiteRules.MIN_STEP then
		return nil
	end
	return math.min(step, reach)
end

-- The target out of our attack range once the step and the turn back are over (#72 game 106 fix): then the next
-- attack needs a walk back too, so no step. (endX, endY) is the step's end, (futureX, futureY) the target at that
-- time (its extrapolated location); Dota measures attack range between the hulls (KiteRules.InAttackRange).
function KiteRules.TargetLeavesRange(endX, endY, futureX, futureY, range, botRadius, targetRadius)
	local dx, dy = futureX - endX, futureY - endY
	return not KiteRules.InAttackRange(math.sqrt(dx * dx + dy * dy), range, botRadius, targetRadius)
end

-- After a step the attack order is given again when the window ends (#72 game 105: 14 of 74 steps had no attack of
-- ours before the check): plan.at is the window's end (the release + the window's to), plan.stepAt the step. True
-- when the order is due now: the window ended no more than WINDOW_ATTACK_STALE ago (else no think came: stale), and
-- no attack of ours was released since the step. Game 111: 0.5s was tight when a think missed; 0.8s still drops a
-- plan that never got a think, without holding a dead plan across a whole attack cycle.
KiteRules.WINDOW_ATTACK_STALE = 0.8
function KiteRules.WindowAttackDue(now, plan, lastAttack)
	if plan == nil or now < plan.at or now > plan.at + KiteRules.WINDOW_ATTACK_STALE then
		return false
	end
	return lastAttack < plan.stepAt
end

-- A late attack against the same slack for every step (#72 game 105): late-attack= checks at the step + the slower
-- seconds per attack + 0.1, so a step right after the release gets about 0.2s of slack and one late in the window
-- 0.7s or more. late-due counts a step whose next attack was not released within LATE_DUE_SLACK of its due time (the
-- release before the step + seconds per attack). lastAttack: our last release read at the check (a check before the
-- due time + slack with no release yet counts as late).
KiteRules.LATE_DUE_SLACK = 0.25
function KiteRules.LateDue(stepAt, dueAt, lastAttack)
	return not (lastAttack >= stepAt and lastAttack <= dueAt + KiteRules.LATE_DUE_SLACK)
end

-- What a chase step did to our next attack (#72, game 106 decision: Huskar's chase step), for the chase-result line:
--   "lost"  no attack of ours released since the step (by the check, our next attack + 0.1s)
--   "late"  released, but more than LATE_DUE_SLACK past its due time (the release before the step + seconds per
--           attack; KiteRules.LateDue)
--   "kept"  released on time
function KiteRules.ChaseAttackOutcome(stepAt, dueAt, lastAttack)
	if lastAttack < stepAt then
		return "lost"
	end
	if KiteRules.LateDue(stepAt, dueAt, lastAttack) then
		return "late"
	end
	return "kept"
end

-- Chase (#72, maintainer 2026-11-21: "does kite also move forward to chase running enemy?" - "yes please"): the
-- attack target is an enemy hero getting farther away. Between attacks the bot steps toward where the hero will be
-- at our next attack, so the next attack needs no walk.
--   (bx, by)  the bot          (tx, ty)  the target now
--   (px, py)  the target at our next attack (its extrapolated location)
-- Returns the step (MIN_STEP..MAX_STEP) and its end point, or nil and why not:
--   "in-range"  it is within range - RANGE_MARGIN now (game 064 t=2444: Zeus stepped 250 toward Death Prophet at
--               193, already in range), or stays within it anyway
--   "not-away"  it does not get CHASE_AWAY_MIN farther by then (standing, coming at us, circling)
--   "far"       already CHASE_FAR past our range now: the mode walks after it, a step does not keep it in range
KiteRules.CHASE_AWAY_MIN = 20
KiteRules.CHASE_FAR = 200
function KiteRules.ChaseStep(bx, by, tx, ty, px, py, range)
	local nowX, nowY = tx - bx, ty - by
	local nextX, nextY = px - bx, py - by
	local distNow = math.sqrt(nowX * nowX + nowY * nowY)
	local distNext = math.sqrt(nextX * nextX + nextY * nextY)
	local reach = range - KiteRules.RANGE_MARGIN
	if distNow > range + KiteRules.CHASE_FAR then
		return nil, nil, nil, "far"
	end
	if distNow <= reach then
		return nil, nil, nil, "in-range"
	end
	if distNext < distNow + KiteRules.CHASE_AWAY_MIN then
		return nil, nil, nil, "not-away"
	end
	local need = distNext - reach
	if need <= 0 then
		return nil, nil, nil, "in-range"
	end
	local step = math.max(KiteRules.MIN_STEP, math.min(KiteRules.MAX_STEP, need))
	return step, bx + nextX / distNext * step, by + nextY / distNext * step
end

-- A chase step that ends before our next wind-up can start (#72, game 065: in 9 of 23 chase steps no attack of ours came
-- before the check; a 250 step takes about 0.8s at 300 movement speed, longer than the 0.3-0.5s left in Dark Willow's
-- and Clinkz's windows). timeLeft: seconds until the next wind-up may start (the window's end less the time since the
-- last attack). Returns the step cut to what the bot walks in that time, or nil when that is under MIN_STEP.
-- Since the game 107 fix the caller passes the step's window end (KiteRules.StepWindowEnd: the turn back comes off), as
-- for every kite step (KiteRules.FitStep).
function KiteRules.FitChaseStep(step, moveSpeed, timeLeft)
	return KiteRules.FitStep(step, moveSpeed, timeLeft)
end

-- Seconds from now until our next attack is released. since counts from the last release, so the next one comes
-- secondsPerAttack after it; once that is past (no attack started: out of range, a spell), a whole wind-up from now.
-- point is KiteRules.Window's third value.
function KiteRules.NextAttackIn(secondsPerAttack, since, point)
	if since <= secondsPerAttack then
		return secondsPerAttack - since
	end
	return point
end

-- How far ahead the target's position is extrapolated for a chase step: the time to our next attack, at most
-- CHASE_HORIZON. Game 064 t=2444: Zeus (seconds per attack 6.2 that moment, window 1.38-4.83) extrapolated Death
-- Prophet about 5s ahead (ahead=680) and stepped 250 toward her; GetExtrapolatedLocation assumes she keeps running
-- straight, which over seconds she does not.
KiteRules.CHASE_HORIZON = 1.0
function KiteRules.ChaseHorizon(nextIn)
	return math.max(0, math.min(nextIn, KiteRules.CHASE_HORIZON))
end

-- No chase step toward a group (game 064: all 3 Zeus deaths came 2-5s after a chase step toward 2-3 enemy heroes):
-- enemies = the most enemy heroes near the target or near us (the target counted), allies = our heroes near us (we
-- counted). Two or more enemies need at least as many allies. Enemies within 1000 of the target or of us, allies within
-- 1200 of us (a fight's reach, not a game value).
KiteRules.CHASE_GROUP_RADIUS = 1000
KiteRules.CHASE_ALLY_RADIUS = 1200
function KiteRules.ChaseOutnumbered(enemies, allies)
	return enemies >= 2 and allies < enemies
end

-- No-step reasons that are not a like-for-like baseline (#72, game 064: 135 of 152 chase base samples were "fast"):
-- a hero with attacks too fast to kite is in a different situation from one a gate (tower, last hit, blocked spot,
-- no room, outnumbered) stopped. They still count in no-step=, not in base=.
-- Outnumbered (#72, game 065 review): the gate now runs before the attack window is checked, so it comes up outside
-- the window too; it counts in no-step= only.
-- Turn (#72 game 106 fix): the turn back did not fit before the window's end, so the step came too late in the cycle;
-- like a step outside the window, not a gate that stopped a step in the same situation.
-- Fit (#72 game 107 fix): what is left of the step's window walks under MIN_STEP (KiteRules.FitStep): the same case as
-- turn, a step too late in the cycle.
KiteRules.NOT_BASELINE = { fast = true, outnumbered = true, turn = true, fit = true }

-- Within attack range at the next attack: Dota measures attack range between the two hulls.
function KiteRules.InAttackRange(dist, range, botRadius, targetRadius)
	return dist <= range + botRadius + targetRadius
end

return KiteRules
