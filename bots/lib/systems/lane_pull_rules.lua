-- Shared bot system: pure rules for a laning support pulling a neutral camp into our next lane wave (#408). No bot
-- API calls, so they are tested with plain numbers (tests/test_lane_pull_rules.lua). The runtime part is
-- bots/lib/systems/lane_pull.lua.
--
-- Why: when our wave pushes into the enemy T1 (maintainer, test game on 9bc4e25, 3:00), the enemy laners are safe
-- under their tower and our supports fight there for nothing. A support hits a small or medium camp of ours by the
-- lane and walks to our next wave; the neutrals follow it, our creeps fight them off the lane, the wave does not
-- reach the front, and the lane comes back toward our tower ("ally supports should pull camps instead to pull creeps
-- towards camp and holding push", maintainer decision 2026-12-12).
--
-- The hit is timed from the live wave, not from a clock second: the bot hits when our wave's time to the lane point
-- next to the camp is about the neutrals' time to get there. The numbers marked UNVERIFIED are first guesses; the
-- [SHy-PULL] camp-candidate / start / hit / result lines log what is needed to tune them.
local LanePullRules = {}

local StackRules = require(GetScriptDirectory() .. "/lib/systems/stack_rules")
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- When a support may pull (game seconds). Neutral camps are empty before their first spawn; the camp check covers
-- that. After the laning phase the laning mode itself fades out (mode_laning_generic.lua, supports 0.45 while it lasts):
-- the bot's own phase (f.lanePhase, #352: until a T1 of its lane falls, at most 15:00); without it, END_TIME.
LanePullRules.START_TIME = 60
LanePullRules.END_TIME = 10 * 60
-- Lane creeps spawn every 30 s: at most one pull per wave per bot.
LanePullRules.WAVE_PERIOD = 30
LanePullRules.MIN_HP = 0.6
-- When our wave has pushed too far: our lane front within the enemy T1's attack range plus PAST_RANGE of that tower.
-- Maintainer decision (live game 177, 3:50): the pull is for "when our creep pushed past enemy t1 range + certain
-- range (eg +200)"; the lane should "keep the meeting point equilibrium ... make the creep meet near ally t1 attack
-- range rim". (Was: the front past 0.55 of the way from our T1 to the enemy T1.) Tower attack range 700:
-- scripts/npc/npc_units.txt, npc_dota_goodguys_tower1_* / npc_dota_badguys_tower1_* "AttackRange" "700" (7.42; same
-- value and source as charge_rules.lua / danger_map_rules.lua).
LanePullRules.TOWER_RANGE = 700
LanePullRules.PAST_RANGE = 200
LanePullRules.PUSHED_DIST = LanePullRules.TOWER_RANGE + LanePullRules.PAST_RANGE

-- A support's task for this wave (maintainer, live game 177: "either the support take lotus or pull/stack, depending
-- on the game time"). The pull yields:
--   lotus: from LOTUS_LEAD s before a lotus mark until LOTUS_AFTER s after it, when a pool is within the lotus mode's
--          walk for this bot (map_objectives.lua: any bot within WALK_WINDOW may go, there is no single taker);
--   stack: from STACK_YIELD_FROM s of a minute in which the stack system may start for this bot (from
--          StackRules.START_TIME, the lane-phase gap since its last stack passed) until the stack hit second. The stack
--          picks its camp when it leaves (:35-:45 for its :47-:50 arrival); a pull started after STACK_YIELD_FROM would
--          still run then.
LanePullRules.LOTUS_LEAD = 15
LanePullRules.LOTUS_AFTER = 10
LanePullRules.STACK_YIELD_FROM = 35

-- Lotus first (#32, maintainer, live game 183 7:20: "creep wave pushed far. CM/WK did not take lotus but CM correctly
-- coming to small creep camp to pull. they could take lotus first"). In the laning phase the lotus mode looked at a pool
-- only up to 45 s after its spawn (map_objectives.lua nearSpawn); its pass-by (any time) ran only after the laning
-- phase. So a lotus left in the pool after a contest was never walked for again: game 183 had no [SHy-LOTUS] line for
-- Crystal Maiden or Wraith King from the 6:06 give-up (why=outside, poolFoes=2) to 7:50, while our wave sat at the Dire
-- T1 and Crystal Maiden went to pull at 7:26. The lotus count cannot be read (MapObjectives.LotusCountOnUnit is nil), so
-- the trip is a look; a stand that ends (a take, or nothing to take: LotusPluckStalled) marks the pool checked for the
-- team (LotusCheckedThisMark) until the next spawn. While our wave is at their T1 (PUSHED_DIST) nothing is lost in
-- lane, so in the laning phase the lotus mode runs its pass-by for a hero whose lane is pushed (map_objectives.lua
-- "pushed-look"), with the walk safety checks (walk_safety.lua LotusBlock) the other walks have. Not while this hero
-- runs a pull (a pull already leading neutrals is not dropped).
-- f: { pushed, poolDist, poolFoes (enemy heroes within 1600 of the pool), checked, pulling }. Returns ok, why.
LanePullRules.PUSHED_LOOK_RANGE = 2500

function LanePullRules.PushedLook(f)
	if not f.pushed then
		return false, "not-pushed"
	end
	if f.pulling then
		return false, "pulling"
	end
	if f.poolDist == nil or f.poolDist > LanePullRules.PUSHED_LOOK_RANGE then
		return false, "far"
	end
	if (f.poolFoes or 0) > 0 then
		return false, "pool-foes"
	end
	if f.checked then
		return false, "checked"
	end
	return true, "ok"
end

-- Which task the support's wave is for: "lotus", "lotus-first", "stack" or "pull".
--   f.time            DotaTime()
--   f.lotusInterval   seconds between lotus marks (MapObjectives.LotusInterval)
--   f.toLotusMark     seconds to the next lotus mark
--   f.lotusInReach    a lotus pool is within the lotus mode's walk for this bot
--   f.lastStackAt     DotaTime() of this bot's last stack start (nil: none)
--   f.lotusFirst      the lotus mode is on a pushed-lane look for this bot (PushedLook): the pull waits for it
function LanePullRules.Schedule(f)
	local interval = f.lotusInterval or 180
	if f.lotusInReach and f.toLotusMark ~= nil then
		local sinceMark = interval - f.toLotusMark
		local afterFirst = f.time >= interval - 1
		if f.toLotusMark <= LanePullRules.LOTUS_LEAD or (afterFirst and sinceMark <= LanePullRules.LOTUS_AFTER) then
			return "lotus"
		end
	end
	if f.lotusFirst then
		return "lotus-first"
	end
	if f.time >= StackRules.START_TIME and f.time < StackRules.END_TIME then
		local gapOk = f.lastStackAt == nil
			or not LanePhaseRules.Or(f.lanePhase, f.time < StackRules.LANE_PHASE_END)
			or f.time - f.lastStackAt >= StackRules.LANING_GAP
		local sec = StackRules.Clock(f.time)
		if gapOk and sec >= LanePullRules.STACK_YIELD_FROM and sec < StackRules.LATEST_HIT then
			return "stack"
		end
	end
	return "pull"
end
-- Camps: the camp centre within PATH_DIST_MAX of our lane's creep path, sampled from BEHIND_T1 behind our T1 to the
-- point between the two T1s. UNVERIFIED: how far neutrals follow the hero before they reset (their leash) is not in the game data the
-- bots read; 1300 is a first guess, the camp-candidate line logs every camp's pathDist.
LanePullRules.PATH_DIST_MAX = 1300
-- The farthest camp (straight line from the bot) a pull starts for.
LanePullRules.MAX_DIST = 3200
-- After this many failed pulls (no aggro, neutrals reset, no meet) and no success, a camp is not tried again.
LanePullRules.CAMP_FAILS_MAX = 2
-- The bot waits this far from the camp centre toward the lane point (out of the camp, a guess).
LanePullRules.WAIT_DIST = 450
-- Hit when our wave reaches the lane point no later than the neutrals' trip there plus this margin (seconds).
-- UNVERIFIED: the hero needs time to swing and turn, the neutrals trail it; tune from the hit line's waveEta /
-- neutralEta and the result.
LanePullRules.HIT_MARGIN = 1.5
-- A wave creep more than this past the lane point (toward the enemy T1) has passed the camp: wait for the next wave.
LanePullRules.PASS_SLACK = 300
-- Phase limits (seconds): walking to the camp, waiting for a wave (one wave period and a bit), the hit landing, and
-- leading the neutrals to our creeps.
LanePullRules.WALK_MAX = 20
LanePullRules.WAIT_MAX = 35
LanePullRules.HIT_MAX = 2.5
LanePullRules.LEAD_MAX = 8
-- Neutrals that targeted the bot and stopped (none on it for this long, no meet): they went back to their camp.
LanePullRules.RESET_AFTER = 2
-- The result line waits this long after the hit (or the start, when there was no hit) to read the front again.
LanePullRules.RESULT_AFTER = 30
-- The laning desire while a pull runs (the laning mode's own is 0.45 for a support, scaled down by HP near enemies):
-- below the ward trips (0.6), the stack (0.55), retreat and fights.
LanePullRules.PULL_DESIRE = 0.5
-- The laning mode's own desire under which a running pull is dropped (its own reasons to stand down: enemies at our
-- ancient, a high-ground push, a hurt bot under fire).
LanePullRules.MIN_LANING_DESIRE = 0.2

-- The lane core this support leaves behind. Not the stack's PartnerThreat: its "two enemy heroes near him" holds in
-- every dual lane, and our wave at their T1 (the case the pull is for, the maintainer's 3:00 report) has both enemy
-- laners at their tower next to our core. A pull does not start while the core trades (hit by a hero in the last 3 s)
-- or is low, and a running pull ends when the core gets low (the support goes back to him).
LanePullRules.CORE_START_HP = 0.6
LanePullRules.CORE_ABORT_HP = 0.45
--   alive, hp (ratio), hit (a hero hit him in the last 3 s)
function LanePullRules.CoreThreat(alive, hp, hit)
	if not alive then
		return false
	end
	return hit == true or (hp or 1) < LanePullRules.CORE_START_HP
end
function LanePullRules.CoreAbort(alive, hp)
	return alive == true and (hp or 1) < LanePullRules.CORE_ABORT_HP
end

-- Second of the minute (0 <= s < 60).
function LanePullRules.Second(dotaTime)
	return dotaTime - math.floor(dotaTime / 60) * 60
end

-- The lane front as a share of the way from our T1 (0) to the enemy T1 (1), from the front's distance to each.
-- Direction-free: it does not depend on which end the engine counts lane amounts from.
function LanePullRules.FrontShare(distToOurT1, distToEnemyT1)
	local total = (distToOurT1 or 0) + (distToEnemyT1 or 0)
	if total <= 0 then
		return 0
	end
	return distToOurT1 / total
end

-- Lane amounts to sample for the creep path, from `fromAmount` to `toAmount`: `steps` + 1 of them, clamped to the lane.
function LanePullRules.PathSamples(fromAmount, toAmount, steps)
	local from = math.max(0, math.min(1, fromAmount))
	local to = math.max(0, math.min(1, toAmount))
	steps = steps or 24
	local list = {}
	for i = 0, steps do
		list[#list + 1] = from + (to - from) * i / steps
	end
	return list
end

-- How far behind our T1 (along the creep path, toward our base) the sampled path starts. The pull camps sit beside the
-- lane behind the tower: game 177, Radiant's bot-lane small camp at 3978,-5027 is ~1170 from the lane point next to it
-- (~3978,-6200), about 700 behind our T1. The old start (30 % of the T1-to-lane-middle span behind our T1) was ~40
-- units for a safelane, whose T1 sits near lane amount 0.5, so every camp read off-path (games 170-177: no pull).
LanePullRules.BEHIND_T1 = 1800
-- The amount step used to walk the lane (about 100 units on a 25000-unit lane).
LanePullRules.WALK_STEP = 0.004

local function PlainDist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- The sampled stretch of our lane's creep path: from BEHIND_T1 behind our T1 to the point between the two T1s (or the
-- lane middle, 0.5, when that is farther from our T1). Direction-free: "behind" is the way whose lane point is closer
-- to our fountain, so it holds whichever end the engine counts lane amounts from.
--   t1Amount       our T1's lane amount
--   enemyT1Amount  the enemy T1's lane amount (nil: that tower is down or unread)
--   locAt          function(amount) -> location ({x, y}) or nil
--   homeLoc        our fountain's location
-- Returns fromAmount, toAmount.
function LanePullRules.PathRange(t1Amount, enemyT1Amount, locAt, homeLoc)
	local step = LanePullRules.WALK_STEP
	local lower, upper = locAt(math.max(0, t1Amount - step)), locAt(math.min(1, t1Amount + step))
	local back = -1
	if lower ~= nil and upper ~= nil and homeLoc ~= nil and PlainDist(upper, homeLoc) < PlainDist(lower, homeLoc) then
		back = 1
	end
	local from, walked = t1Amount, 0
	local prev = locAt(t1Amount)
	for _ = 1, math.ceil(1 / step) do
		local nextAmount = from + back * step
		if nextAmount < 0 or nextAmount > 1 then
			break
		end
		local point = locAt(nextAmount)
		if point == nil or prev == nil then
			break
		end
		walked = walked + PlainDist(prev, point)
		from, prev = nextAmount, point
		if walked >= LanePullRules.BEHIND_T1 then
			break
		end
	end
	-- Forward (toward the enemy): the farther of the T1s' midpoint and the lane middle.
	local to = 0.5
	if enemyT1Amount ~= nil then
		local between = (t1Amount + enemyT1Amount) / 2
		if math.abs(between - t1Amount) > math.abs(to - t1Amount) then
			to = between
		end
	end
	-- The middle must lie ahead of our T1, not behind it (a T1 past 0.5): then the T1s' midpoint, else the T1 itself.
	if (to - t1Amount) * back > 0 then
		to = enemyT1Amount ~= nil and (t1Amount + enemyT1Amount) / 2 or t1Amount
	end
	return from, to
end

-- Whether a support may start a pull.
--   f.pos            position 1..5
--   f.time           DotaTime()
--   f.lastPullAt     DotaTime() of this bot's last pull start (nil: none)
--   f.hp             HP ratio
--   f.frontToEnemyT1 our lane front's distance to the enemy lane T1 (nil: unknown, a T1 is down)
--   f.task           Schedule's answer ("pull" when nil)
--   f.partnerThreat  the lane core trades or is low (CoreThreat)
--   f.botHit         a hero hit the bot in the last 3 s (enemies merely near it are normal at the front; the camp
--                    is checked for enemies when it is picked)
--   f.stacking       a camp stack runs or holds (stack.lua)
-- Returns ok, why.
function LanePullRules.CanStart(f)
	if f.pos ~= 4 and f.pos ~= 5 then
		return false, "not-support"
	end
	if f.time < LanePullRules.START_TIME then
		return false, "too-early"
	end
	if not LanePhaseRules.Or(f.lanePhase, f.time < LanePullRules.END_TIME) then
		return false, "too-late"
	end
	if f.lastPullAt ~= nil and f.time - f.lastPullAt < LanePullRules.WAVE_PERIOD then
		return false, "same-wave"
	end
	if f.frontToEnemyT1 == nil then
		return false, "no-t1"
	end
	if f.frontToEnemyT1 > LanePullRules.PUSHED_DIST then
		return false, "not-pushed"
	end
	if f.task ~= nil and f.task ~= "pull" then
		return false, f.task
	end
	if (f.hp or 0) < LanePullRules.MIN_HP then
		return false, "low-hp"
	end
	if f.stacking then
		return false, "stacking"
	end
	if f.partnerThreat then
		return false, "partner-threat"
	end
	if f.botHit then
		return false, "hit"
	end
	return true, "ok"
end

-- Whether a camp can be pulled into our lane.
--   c.ourSide     the camp is on our side by position
--   c.type        small / medium / large / ancient
--   c.pathDist    camp centre to the nearest sampled point of our creep path
--   c.dist        straight distance bot -> camp
--   c.fails, c.wins  failed / successful pulls of this camp this game
--   c.claimed     another bot of ours pulls or stacks it now
--   c.respawnAt   DotaTime() before which the camp is taken as empty (found empty, or pulled into our wave: the
--                 neutrals are dead or fighting; camps respawn on the minute); c.time: DotaTime()
-- Returns ok, why.
function LanePullRules.CampOk(c)
	if not c.ourSide then
		return false, "not-our-side"
	end
	-- Large camps too (maintainer, live game 177: "pulling large camp near offlane is fine, not only small camp near
	-- t1 safelane"); ancients stay out.
	if c.type ~= "small" and c.type ~= "medium" and c.type ~= "large" then
		return false, "type"
	end
	if (c.pathDist or math.huge) > LanePullRules.PATH_DIST_MAX then
		return false, "off-path"
	end
	if (c.dist or math.huge) > LanePullRules.MAX_DIST then
		return false, "far"
	end
	if (c.fails or 0) >= LanePullRules.CAMP_FAILS_MAX and (c.wins or 0) == 0 then
		return false, "camp-failed"
	end
	if c.claimed then
		return false, "claimed"
	end
	if c.respawnAt ~= nil and (c.time or 0) < c.respawnAt then
		return false, "respawn"
	end
	return true, "ok"
end

-- The nearest allowed camp. isUnsafe(c), if given, is asked only for allowed camps, nearest first (its checks cost
-- engine calls); it returns false or the reason ("enemy", "empty"; true reads as "enemy"). Each camp keeps its reason
-- in c.why. Returns the chosen table or nil.
function LanePullRules.PickCamp(camps, isUnsafe)
	local allowed = {}
	for _, c in ipairs(camps or {}) do
		local ok, why = LanePullRules.CampOk(c)
		c.why = why
		if ok then
			allowed[#allowed + 1] = c
		end
	end
	table.sort(allowed, function(a, b)
		return a.dist < b.dist
	end)
	for _, c in ipairs(allowed) do
		local unsafe = isUnsafe ~= nil and isUnsafe(c) or false
		if unsafe then
			c.why = type(unsafe) == "string" and unsafe or "enemy"
		else
			return c
		end
	end
	return nil
end

-- A wave creep's time (s) to the lane point next to the camp, nil when it has passed it.
--   distToPoint   creep -> lane point
--   ahead         how far the creep is past the lane point toward the enemy T1 (negative: still coming)
--   speed         the creep's move speed
function LanePullRules.WaveEta(distToPoint, ahead, speed)
	if (ahead or 0) > LanePullRules.PASS_SLACK then
		return nil
	end
	if (ahead or 0) > 0 then
		return 0
	end
	return (distToPoint or 0) / math.max(100, speed or 325)
end

-- The neutrals' time (s) from the camp to the lane point, at their move speed.
function LanePullRules.NeutralEta(campToPoint, neutralSpeed)
	return (campToPoint or 0) / math.max(100, neutralSpeed or 300)
end

-- Hit now: our wave reaches the lane point no later than the neutrals could, plus the margin.
function LanePullRules.HitNow(waveEta, neutralEta)
	if waveEta == nil or neutralEta == nil then
		return false
	end
	return waveEta <= neutralEta + LanePullRules.HIT_MARGIN
end

-- Where our lead wave creep will be after `seconds`: from (cx, cy) toward the lane point (px, py) at `speed`, not past
-- the point. Returns x, y.
function LanePullRules.WaveAt(cx, cy, px, py, speed, seconds)
	local dx, dy = px - cx, py - cy
	local len = math.sqrt(dx * dx + dy * dy)
	local step = math.max(0, (speed or 325) * (seconds or 0))
	if len < 1 or step >= len then
		return px, py
	end
	return cx + dx / len * step, cy + dy / len * step
end

-- The lead phase each think: what happened since the hit.
--   elapsed      seconds since the hit
--   met          one of our lane creeps attacks a camp neutral, or a camp neutral attacks one of our creeps
--   followed     a camp neutral targeted the bot at some point since the hit
--   followingAgo seconds since a camp neutral last targeted the bot (nil: never)
-- Returns "lead" (keep walking to our creeps) or the end: "met", "neutrals-reset", "no-aggro", "timeout".
function LanePullRules.LeadState(elapsed, met, followed, followingAgo)
	if met then
		return "met"
	end
	if followed and followingAgo ~= nil and followingAgo >= LanePullRules.RESET_AFTER then
		return "neutrals-reset"
	end
	if elapsed >= LanePullRules.LEAD_MAX then
		return followed and "timeout" or "no-aggro"
	end
	return "lead"
end

-- Until when a camp is taken as empty after a pull that ended with `why` at `time`: the next minute mark (camps
-- respawn on the minute) after "empty", "unseen" or "met"; nil otherwise.
function LanePullRules.RespawnAt(why, time)
	if why == "empty" or why == "unseen" or why == "met" then
		return (math.floor(time / 60) + 1) * 60
	end
	return nil
end

-- Whether an end counts against the camp (the pull was tried and the camp did not work): not an interruption by the
-- game (enemy, hit, another mode), not an empty camp or a wave that never came.
function LanePullRules.CountsAsFail(why)
	return why == "no-aggro" or why == "neutrals-reset" or why == "timeout"
end

-- The desire the laning mode returns while a pull runs. own: the laning mode's own desire. Returns the desire and
-- whether the pull must be dropped (the laning mode stands down for its own reasons).
function LanePullRules.Desire(own, pulling)
	if not pulling then
		return own, false
	end
	if (own or 0) < LanePullRules.MIN_LANING_DESIRE then
		return own, true
	end
	return math.max(own, LanePullRules.PULL_DESIRE), false
end

return LanePullRules
