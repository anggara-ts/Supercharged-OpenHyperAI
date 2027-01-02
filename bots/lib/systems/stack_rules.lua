-- Shared bot system: pure rules for supports stacking a neutral camp on the minute (#229). No bot API calls, so
-- they are tested with plain numbers (tests/test_stack_rules.lua). The runtime part is bots/lib/systems/stack.lua.
--
-- How a stack works: neutral camps spawn new creeps at every full minute when nothing stands in the camp's spawn
-- box. A support hits a creep shortly before the minute and walks away; the creeps follow it out of the box, the
-- new creeps spawn at :00, and the old ones walk back: two sets in one camp.
-- Pull seconds: guides give :53 to :55 for most camps (bo3.gg "Mastering Dota 2 Stacking and Pulling Techniques
-- Guide", 2026; win.gg on 7.23b: small camps moved from :53 to :55). The game files have no stack timing and the
-- exact second per camp is UNVERIFIED for 7.42: the [SHy-STACK] pull / result lines log the order time, the hit
-- time and the distance so a game can tune PULL_SECOND.
local StackRules = {}
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- When the hit should land (second of the minute), by camp type. Unverified, see above.
StackRules.PULL_SECOND = { small = 55, medium = 54, large = 54, ancient = 53 }
StackRules.PULL_SECOND_DEFAULT = 54
-- No attack order before this second (a far melee hero would start walking in too early otherwise).
StackRules.EARLIEST_ORDER = 50
-- The hit must have landed by this second; later, the creeps are still in the box at :00. Leave anyway.
StackRules.LATEST_HIT = 57

-- When a support may start (game seconds): not in the first 3 minutes of the lane (maintainer brief: "laning
-- phase supports only after ~3:00"), and not past 20:00 (the team groups up by then).
StackRules.START_TIME = 3 * 60
StackRules.END_TIME = 20 * 60
-- In the lane phase a support stacks at most once per LANING_GAP seconds, so it does not leave its core every minute.
-- After it, it may stack every minute. A guess: tune it after a game. The phase is the bot's own (f.lanePhase /
-- c.lanePhase, #352: until a T1 of its lane falls, at most 15:00); without it, the clock as before: until
-- LANE_PHASE_END.
StackRules.LANE_PHASE_END = 10 * 60
StackRules.LANING_GAP = 120
-- The camp is picked between these seconds of the minute. The bot leaves so it arrives between ARRIVE_FROM and
-- WAIT_BY (not at :15 for a :54 pull: that is half a minute more out of lane). The walk time is the straight
-- distance at the bot's speed times PATH_FACTOR (paths through the jungle are longer than the straight line).
-- Game 132 9:40, the maintainer: "he left the core for too long can you make him arrive at camp around 9:50
-- instead?" The window was :39-:47 and the bot leaves at the first second its arrival falls in it, so it stood at
-- the camp from :39-:40 for a :53-:55 pull (games 129-131: 28 of 29 waits began between :35 and :45). It is
-- :47-:50 now: no later than EARLIEST_ORDER, because a late arrival can't be made up (the pull second is fixed by
-- the camp type). A bot already at the camp (no walk) must still be able to start, so the pick window runs to
-- WAIT_BY.
-- PATH_FACTOR 1.3 (was 1.5, a guess): games 108/109 (the last logs with a start line; it is muted since #357) have
-- six start -> wait walks of other heroes than earth_spirit, in whole seconds and with no speed. At the heroes' base
-- speed (game data 7.42: dark_willow 290, zuus 305, spirit_breaker 295) their path factors are 0.89, 0.90, 1.10,
-- 1.16, 1.17 and 1.60; boots add about 15%: median about 1.3. The [SHy-STACK] arrive line (walk= against est=,
-- speed=) measures it.
StackRules.PICK_FROM = 15
StackRules.ARRIVE_FROM = 47
StackRules.WAIT_BY = 50
StackRules.PICK_UNTIL = StackRules.WAIT_BY
StackRules.PATH_FACTOR = 1.3
-- Farthest camp considered (walking distance is longer than this straight line).
StackRules.MAX_DIST = 3500
-- The bot stops this far from the camp centre to wait (out of the spawn box: a guess; the spawners do have min
-- and max fields, game 087 spawner-keys, not used yet), and the exit point is where it was EXIT_DIST from the camp
-- on its way in.
StackRules.WAIT_DIST = 650
StackRules.EXIT_DIST = 1300
-- When the camp is out of sight (trees, high ground, night), the bot steps in toward the camp centre until it is in
-- sight, never closer than STEP_MIN. Game 087: every check from the exit point and one wait at 650 had visible=0,
-- so no stack could be confirmed and a camp out of sight was called empty.
StackRules.STEP_MIN = 250
-- No stack with a visible enemy hero this close to the camp or the bot.
StackRules.ENEMY_RADIUS = 1500
StackRules.MIN_HP = 0.6
-- After the spawn the bot waits at the exit point until CHECK_SECOND, then steps back in until the camp is in
-- sight. The count is the highest over CHECK_LOOK seconds in sight (the pulled set walks back late); the check
-- gives up at CHECK_UNTIL (all in seconds after the spawn).
StackRules.CHECK_SECOND = 5
StackRules.CHECK_LOOK = 2
StackRules.CHECK_UNTIL = 12

-- Second of the minute (0 <= s < 60) and the minute.
function StackRules.Clock(dotaTime)
	local minute = math.floor(dotaTime / 60)
	return dotaTime - minute * 60, minute
end

-- Whether a pos 4/5 bot may start a stack now.
--   f.pos            position 1..5
--   f.time           DotaTime()
--   f.lastStackAt    DotaTime() of this bot's last stack start (nil: none)
--   f.hp             HP ratio
--   f.partnerThreat  the lane core this support plays with is under threat (lane phase only)
--   f.lanePhase      the bot's laning phase (#352; nil: the clock, before LANE_PHASE_END)
--   f.laneBehind     our side is behind on the bot's lane (push.lua's enemy-half flag)
--   f.groupUp        the team must group (high defend desire or a team fight; see IsGroupUp)
--   f.enemyNear      a visible enemy hero within ENEMY_RADIUS of the bot
--   f.otherMode      a mode that must not be cut (retreat, fight, rune, ...)
--   f.wardWanted     the ward mode has a ward to plant
-- Returns ok, why.
function StackRules.CanStart(f)
	if f.pos ~= 4 and f.pos ~= 5 then
		return false, "not-support"
	end
	if f.time < StackRules.START_TIME then
		return false, "too-early"
	end
	if f.time >= StackRules.END_TIME then
		return false, "too-late"
	end
	local sec = StackRules.Clock(f.time)
	if sec < StackRules.PICK_FROM or sec >= StackRules.PICK_UNTIL then
		return false, "not-pick-window"
	end
	local lanePhase = LanePhaseRules.Or(f.lanePhase, f.time < StackRules.LANE_PHASE_END)
	if lanePhase and f.lastStackAt ~= nil and f.time - f.lastStackAt < StackRules.LANING_GAP then
		return false, "laning-gap"
	end
	if (f.hp or 0) < StackRules.MIN_HP then
		return false, "low-hp"
	end
	if f.otherMode then
		return false, "other-mode"
	end
	if f.wardWanted then
		return false, "ward"
	end
	if f.groupUp then
		return false, "group-up"
	end
	if f.enemyNear then
		return false, "enemy-near"
	end
	if lanePhase and f.partnerThreat then
		return false, "partner-threat"
	end
	if f.laneBehind then
		return false, "lane-behind"
	end
	return true, "ok"
end

-- Whether stacking must yield to a real group-up. Defend desire high or a team fight: yes. High push desire
-- alone is not: game 108 ~6:00 Dark Willow skipped with why=group-up while Radiant bot was pushed deep and she
-- was idle (a free deep push raised GetPushLaneDesire above 0.5). Push is left out on purpose; OtherMode still
-- covers Fu.IsDefending / going-on / retreat when the bot is already in those modes.
--   defendHigh   max GetDefendLaneDesire > 0.5
--   inTeamFight  Fu.IsInTeamFight near the bot
function StackRules.IsGroupUp(defendHigh, inTeamFight)
	return defendHigh == true or inTeamFight == true
end

-- The lane core a support plays with (by position, as the laning mode assigns lanes): 5 with 1, 4 with 3.
function StackRules.PartnerPosition(pos)
	if pos == 5 then
		return 1
	elseif pos == 4 then
		return 3
	end
	return nil
end

-- The lane core is under threat when he was hit by a hero in the last seconds, is low, or faces two or more
-- enemy heroes (the support leaving makes it a 1v2). Low is under ABORT_PARTNER_HP (0.6, was 0.5), the HP at which a
-- running stack aborts: a stack started at 0.50-0.59 would abort on its first check (game 103 fix).
--   hp, recentlyHit, enemiesNear (visible enemy heroes within 1600 of him), alive
StackRules.ABORT_PARTNER_HP = 0.6
StackRules.ABORT_ENEMIES = 2
function StackRules.PartnerThreat(alive, hp, recentlyHit, enemiesNear)
	if not alive then
		return false
	end
	return recentlyHit or (hp or 1) < StackRules.ABORT_PARTNER_HP or (enemiesNear or 0) >= StackRules.ABORT_ENEMIES
end

-- A running stack ends in the lane phase when the lane core is in real danger (#293, game 102 8:31-9:04: Huskar left
-- in a 1v2 while Spirit Breaker stacked 4400 away): under ABORT_PARTNER_HP, or ABORT_ENEMIES or more enemy heroes near
-- him. Not for a plain lane trade: game 103 6:08, Zeus aborted on Templar Assassin at 0.85 HP, one enemy, hit (the
-- start rule's PartnerThreat counts any hero hit), then walked 3685 away to ward instead of going back to her.
--   alive, hp (ratio), enemiesNear (visible enemy heroes within 1600 of him), lanePhase (the bot's laning phase, #352;
--   nil: the clock)
function StackRules.AbortForPartner(time, alive, hp, enemiesNear, lanePhase)
	if not LanePhaseRules.Or(lanePhase, time < StackRules.LANE_PHASE_END) or not alive then
		return false
	end
	return (hp or 1) < StackRules.ABORT_PARTNER_HP or (enemiesNear or 0) >= StackRules.ABORT_ENEMIES
end

-- After a partner abort the support stays in the laning mode for ABORT_HOLD s: no ward trip and no new stack (game 103:
-- Zeus's ward trip right after the abort). abortAt: DotaTime() of the abort (nil: none).
StackRules.ABORT_HOLD = 10
function StackRules.AbortHold(time, abortAt)
	return abortAt ~= nil and time >= abortAt and time - abortAt < StackRules.ABORT_HOLD
end

-- Estimated seconds from here to the wait spot WAIT_DIST from the camp: the straight distance at the bot's speed,
-- times PATH_FACTOR.
function StackRules.WalkEta(dist, speed)
	return math.max(0, (dist or 0) - StackRules.WAIT_DIST) / math.max(100, speed or 300) * StackRules.PATH_FACTOR
end

-- Whether a camp can be stacked by this bot this minute.
--   c.ourSide        the camp is on our side by position (Site.CampSide: by == "position", side == ours)
--   c.type           small / medium / large / ancient
--   c.time           DotaTime()
--   c.dist           straight distance bot -> camp
--   c.speed          bot move speed
--   c.enemyNear      a visible enemy hero within ENEMY_RADIUS of the camp
--   c.dangerous      Site.IsCampDangerous (an enemy hero seen near it in the last 5s)
--   c.claimed        another bot stacks it this minute
--   c.lanePhase      the bot's laning phase (#352; nil: the clock): no ancient camp in it
-- Returns ok, why. Sets c.eta (WalkEta) for a camp that is near enough to be timed.
function StackRules.CampOk(c)
	if not c.ourSide then
		return false, "not-our-side"
	end
	if c.type == "ancient" and LanePhaseRules.Or(c.lanePhase, c.time < StackRules.LANE_PHASE_END) then
		return false, "ancient-early"
	end
	if c.dist > StackRules.MAX_DIST then
		return false, "far"
	end
	local sec = StackRules.Clock(c.time)
	local eta = StackRules.WalkEta(c.dist, c.speed)
	c.eta = eta
	if sec + eta > StackRules.WAIT_BY then
		return false, "late"
	end
	if sec + eta < StackRules.ARRIVE_FROM then
		return false, "early"
	end
	if c.claimed then
		return false, "claimed"
	end
	if c.enemyNear or c.dangerous then
		return false, "enemy"
	end
	return true, "ok"
end

-- The best camp: the nearest allowed one. camps: list of tables for CampOk plus anything else. isUnsafe(c), if
-- given, is asked only for camps that pass CampOk, nearest first, until one is safe (the enemy checks cost engine
-- calls, so they run for a few camps, not all 28). Returns the chosen table (or nil); each camp keeps its reason
-- in camp.why ("enemy" for one isUnsafe turned down). Nil also while a nearer camp only waits for its departure
-- time ("early"): the bot takes that one a few seconds later instead of walking off to a farther one now.
function StackRules.PickCamp(camps, isUnsafe)
	local allowed = {}
	local nearestEarly = math.huge
	for _, c in ipairs(camps or {}) do
		local ok, why = StackRules.CampOk(c)
		c.why = why
		if ok then
			allowed[#allowed + 1] = c
		elseif why == "early" and c.dist < nearestEarly then
			nearestEarly = c.dist
		end
	end
	table.sort(allowed, function(a, b)
		return a.dist < b.dist
	end)
	for _, c in ipairs(allowed) do
		if c.dist > nearestEarly then
			return nil
		end
		if isUnsafe ~= nil and isUnsafe(c) then
			c.why = "enemy"
		else
			return c
		end
	end
	return nil
end

-- Whether any camp only waits for its departure time (picked again a second later, no skip line for it).
function StackRules.AnyEarly(camps)
	for _, c in ipairs(camps or {}) do
		if c.why == "early" then
			return true
		end
	end
	return false
end

-- Second of the minute to give the attack order: the hit should land at the camp's pull second, so a hero who
-- must first walk (distance beyond its attack range) starts earlier. Never before EARLIEST_ORDER.
function StackRules.OrderSecond(campType, distToCreep, attackRange, speed)
	local pull = StackRules.PULL_SECOND[campType or ""] or StackRules.PULL_SECOND_DEFAULT
	local walk = math.max(0, (distToCreep or 0) - (attackRange or 150)) / math.max(100, speed or 300)
	return math.max(StackRules.EARLIEST_ORDER, pull - walk)
end

-- A point `dist` from the camp toward (fromX, fromY): where to stand or walk off to when no walked point is
-- known (the bot started inside EXIT_DIST). Returns x, y.
function StackRules.PointFromCamp(campX, campY, fromX, fromY, dist)
	local dx, dy = fromX - campX, fromY - campY
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return campX + dist, campY
	end
	return campX + dx / len * dist, campY + dy / len * dist
end

-- Wait phase with no camp creep in sight: what to do. visible: IsLocationVisible(camp centre); dist: bot to camp
-- centre; sec: second of the minute; minutePassed: the stack's minute is over; waited: seconds since the bot reached
-- the wait spot (nil: not known). A camp out of sight is not empty: the bot steps in until it sees it.
-- The bot arrives at :47-:50 (game 132 fix), at or past the give-up second (:48), so a camp in sight is called empty
-- only after WAIT_GRACE seconds at the wait spot (a creep at the far edge may come into sight a moment later).
-- Returns "hold" (stay), "step" (walk toward the camp), "empty" (in sight and empty) or "unseen" (never in sight:
-- give up, stacked=unknown).
StackRules.WAIT_GRACE = 2
function StackRules.NoCreepAction(visible, dist, sec, minutePassed, waited)
	local giveUp = minutePassed
		or sec >= StackRules.EARLIEST_ORDER - 2 and (waited == nil or waited >= StackRules.WAIT_GRACE)
	if visible then
		return giveUp and "empty" or "hold"
	end
	if minutePassed or sec >= StackRules.LATEST_HIT then
		return "unseen"
	end
	if (dist or 0) > StackRules.STEP_MIN then
		return "step"
	end
	return giveUp and "unseen" or "hold"
end

-- Check phase after the spawn. elapsed: seconds since the spawn; visible: the camp centre is in sight now;
-- sightSince: elapsed when it first came in sight (nil: not yet); best: the highest count so far (nil: none);
-- before: the count at the pull; dist: bot to camp centre.
-- Returns "exit" (stay at the exit point), "step" (walk toward the camp), "hold" (stop there and keep counting)
-- or "done" (read the result).
function StackRules.CheckAction(elapsed, visible, sightSince, best, before, dist)
	if elapsed < StackRules.CHECK_SECOND then
		return "exit"
	end
	if best ~= nil and best > (before or 0) then
		return "done"
	end
	if elapsed >= StackRules.CHECK_UNTIL then
		return "done"
	end
	if sightSince ~= nil then
		return elapsed - sightSince >= StackRules.CHECK_LOOK and "done" or "hold"
	end
	if visible or (dist or 0) <= StackRules.STEP_MIN then
		return "hold"
	end
	return "step"
end

-- The result of a stack: creeps counted at the pull and after the spawn (within the camp area). More creeps than
-- before is a stack even when the camp centre was never in sight (every counted creep was seen). Otherwise the
-- count is only read when the camp was in sight at the check ("unknown" if not).
function StackRules.Result(before, after, visible)
	if after ~= nil and after > (before or 0) then
		return "yes"
	end
	if not visible or after == nil then
		return "unknown"
	end
	return "no"
end

return StackRules
