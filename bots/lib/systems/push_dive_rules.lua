-- Pure rules (no bot API) for two push decisions of the maintainer (2026-12-29, game 314 live notes; #12, #333).
-- The bot API side is bots/lib/systems/push_dive.lua; tests: tests/test_push_dive_rules.lua.
--
-- 1. No dive into five unseen enemies (game 314 13:22-13:57). Radiant's strength push (`strength-push why=lead
--    alive=5/5 targetSeen=false`, t=802) and the group-join (`why=ahead+outer`, 0.75) took all five to Dire's mid T1
--    with 0-1 of their creeps at it. The Dire defenders had teleported in and stood 1300-1400 behind the tower in the
--    fog (`tp-land why=defend tower=t1` t=814-816; [SHy-STUCK] at=1743,1738 / 1885,1625 / 1780,1905 t=824-828). The
--    finish hold dropped only once they were seen (`finish-drop why=outdamaged enemies=3` t=830), and Sniper (joined at
--    hp=0.49), Magnus and Invoker died at t=834-837 for no kill. Decision: "a push gives up a dive into a team with all
--    five enemies alive and none in sight; a bot under about 60% HP skips such a dive". Refined (maintainer, 2026-12-29,
--    #665 issuecomment-8191885809): the give-up fires while 3 or more living enemies are unaccounted for; an enemy seen
--    elsewhere on the map counts as accounted for (this replaced "none seen within 2000 of the tower").
--    - FogFive: every enemy hero alive (alive == total, total 5 or more; kept from the first decision: 5/5-alive dives
--      died about twice as often), and FOG_MIN_UNACCOUNTED or more of them not seen anywhere in the last
--      FOG_ACCOUNTED_SECONDS (a hero never seen counts as unaccounted). FOG_ACCOUNTED_SECONDS (5) covers both log
--      buckets below, so a hero counted in seenNear= or away= is always accounted. The last-seen table is refreshed
--      once a second and a lane read is kept 0.5 s (push_dive.lua), so a sighting can be up to 1.5 s older than ago.
--    - seenNear (seen within FOG_NEAR_RADIUS of the tower in the last FOG_SEEN_SECONDS) and away (seen farther than
--      FOG_AWAY_RADIUS in the last FOG_AWAY_SECONDS, the "far" read of push.lua's HeroCoveredByTower responders) are
--      for the log lines only; a hero seen 2000-3000 from the tower is in neither bucket but is accounted.
--    - Dive: the bot within the tower's attack range + DIVE_MARGIN, with DIVE_MAX_CREEPS or fewer of our lane creeps
--      in the tower's range (no wave to take its shots; a push behind a creep wave is not a dive), and not in a finish
--      hold (push.lua FinishHoldDesire: a tower that falls in its window, with its own outdamaged exit).
--    - The give-up holds GIVE_UP_SECONDS for the whole team on that lane (push desire at most PUSH_CAP), and ends a
--      strength window on that lane (strength-end why=fog-dive).
--    - HurtSkip: a bot under HURT_HP whose push desire is a real push (JOIN_DESIRE or more: a strength floor, a
--      group-join) does not push a lane whose tower reads FogFive.
-- 2. A pushing bot chases a lone hurt enemy it kills first (game 314 37:26-37:40). Radiant had five alive against
--    three; Invoker's Cold Snap took 1516 HP off the maintainer's Life Stealer (`snap act=end ... hpLost=1516` t=2248)
--    within 700-930 of Invoker and nobody went after him: all five stayed in push_tower_bot at 0.99 and hit creeps
--    (push.lua's hero step comes after its creep steps). Decision: "a pushing bot breaks off to chase a lone hurt enemy
--    it would kill faster than he can kill it (reuse the existing kill estimates)".
--    - ChaseStart: the target visible within CHASE_RANGE, at CHASE_HURT_HP or less, no other enemy hero seen within
--      CHASE_LONE_RADIUS of him, not covered by an enemy tower (PushRules.CoveringTower), our HP CHASE_MIN_HP or more,
--      and toKill (our heroes within 1200: their 3 s estimates on him, spells counted once, then attacks,
--      DuelRules.ToKill, plus the walk into attack range) at most CHASE_START_MARGIN x toDie (his 3 s estimate on this
--      bot as a rate) and at most CHASE_MAX_KILL seconds.
--    - ChaseKeep: a looser read while it runs (CHASE_KEEP_MARGIN, CHASE_KEEP_MAX_KILL, CHASE_KEEP_RANGE), so a small
--      swing does not end it; it ends on the kill, our HP under CHASE_END_HP, backup, a tower, out of sight, or
--      CHASE_MAX_SECONDS. CHASE_COOLDOWN seconds pass before the next start.
--    - towerHit (an enemy tower hit this bot in the last second): no start, and a running chase ends (why=tower-hit).
--      The chase runs before PushThink's tower steps (aggro drop, step-out), so it must not hold a bot under a tower
--      that CoveringTower missed (it reads only the target's side of the tower).
--    - ChaseGate, the bait case (maintainer, 2026-12-29, #665 issuecomment-8193583012): no start, and a running chase
--      ends, while FOG_MIN_UNACCOUNTED or more living enemies are unaccounted for (the dive give-up's count: not seen
--      anywhere in the last FOG_ACCOUNTED_SECONDS; no all-five-alive gate here), or while the team's dive give-up runs
--      on the lane. "others" counts only heroes seen near the target in the last 3 s, so a hurt hero in front of a
--      tower with three hidden behind it read as lone before this gate.
-- Every number here is a choice, not game data, except the tower's attack range (GameValues.Tower[tier].AttackRange,
-- scripts/npc/npc_units.txt: 700 for every tier), which push_dive.lua reads.
local PushDiveRules = {}

PushDiveRules.FOG_SEEN_SECONDS = 3
PushDiveRules.FOG_NEAR_RADIUS = 2000
PushDiveRules.FOG_AWAY_SECONDS = 5
PushDiveRules.FOG_AWAY_RADIUS = 3000
PushDiveRules.FOG_ACCOUNTED_SECONDS = 5
PushDiveRules.FOG_MIN_UNACCOUNTED = 3
PushDiveRules.DIVE_MARGIN = 400
PushDiveRules.DIVE_MAX_CREEPS = 2
PushDiveRules.GIVE_UP_SECONDS = 15
PushDiveRules.PUSH_CAP = 0.25
PushDiveRules.HURT_HP = 0.6
PushDiveRules.JOIN_DESIRE = 0.5

PushDiveRules.CHASE_RANGE = 1400
PushDiveRules.CHASE_LONE_RADIUS = 1200
PushDiveRules.CHASE_HURT_HP = 0.6
PushDiveRules.CHASE_MIN_HP = 0.4
PushDiveRules.CHASE_START_MARGIN = 0.7
PushDiveRules.CHASE_MAX_KILL = 6
PushDiveRules.CHASE_KEEP_MARGIN = 1.0
PushDiveRules.CHASE_KEEP_MAX_KILL = 8
PushDiveRules.CHASE_KEEP_RANGE = 1800
PushDiveRules.CHASE_END_HP = 0.3
PushDiveRules.CHASE_MAX_SECONDS = 10
PushDiveRules.CHASE_COOLDOWN = 4

-- seen: { { ago =, dist = }, ... } for the alive enemy heroes (ago: seconds since seen, nil: never; dist: from the
-- tower to where he was last seen, nil: unknown). Returns seenNear, away, unaccounted (not seen anywhere in the last
-- FOG_ACCOUNTED_SECONDS, read on ago alone).
function PushDiveRules.FogCounts(seen)
	local near, away, unaccounted = 0, 0, 0
	for _, s in ipairs(seen or {}) do
		if s.ago == nil or s.ago > PushDiveRules.FOG_ACCOUNTED_SECONDS then
			unaccounted = unaccounted + 1
		end
		if s.ago ~= nil and s.dist ~= nil then
			if s.ago <= PushDiveRules.FOG_SEEN_SECONDS and s.dist <= PushDiveRules.FOG_NEAR_RADIUS then
				near = near + 1
			elseif s.ago <= PushDiveRules.FOG_AWAY_SECONDS and s.dist > PushDiveRules.FOG_AWAY_RADIUS then
				away = away + 1
			end
		end
	end
	return near, away, unaccounted
end

-- r = { alive =, total =, unaccounted = }. Returns fogFive, why ("fog-five" | "dead" | "seen": fewer than
-- FOG_MIN_UNACCOUNTED unaccounted).
function PushDiveRules.FogFive(r)
	local total = r.total or 0
	if total < 5 or (r.alive or 0) < total then
		return false, "dead"
	end
	if (r.unaccounted or 0) < PushDiveRules.FOG_MIN_UNACCOUNTED then
		return false, "seen"
	end
	return true, "fog-five"
end

-- d = { dist =, range =, creeps =, finishing = }: the bot's distance to the tower, the tower's attack range, our lane
-- creeps in its range, the bot in a finish hold. Returns dive, why ("dive" | "far" | "creeps" | "finishing").
function PushDiveRules.Dive(d)
	if d.finishing then
		return false, "finishing"
	end
	if (d.dist or math.huge) > (d.range or 700) + PushDiveRules.DIVE_MARGIN then
		return false, "far"
	end
	if (d.creeps or 0) > PushDiveRules.DIVE_MAX_CREEPS then
		return false, "creeps"
	end
	return true, "dive"
end

-- A bot skips a push of this lane: under HURT_HP, its desire a real push (JOIN_DESIRE or more), the lane's tower
-- FogFive.
function PushDiveRules.HurtSkip(hp, desire, fogFive)
	return fogFive == true and (hp or 1) < PushDiveRules.HURT_HP and (desire or 0) >= PushDiveRules.JOIN_DESIRE
end

-- The push desire under a give-up: at most PUSH_CAP.
function PushDiveRules.Cap(desire)
	if type(desire) ~= "number" then
		return desire
	end
	return math.min(desire, PushDiveRules.PUSH_CAP)
end

-- The walk into attack range, in seconds (speed at least 100).
function PushDiveRules.Travel(dist, attackRange, speed)
	return math.max(0, (dist or 0) - (attackRange or 0)) / math.max(100, speed or 0)
end

-- g = { unaccounted =, giveUp = }: living enemies not seen anywhere in the last FOG_ACCOUNTED_SECONDS (FogCounts), and
-- the team's dive give-up running on the lane. Returns open, why ("open" | "unaccounted" | "give-up"). unaccounted is
-- checked first, so a why=give-up answer always has fewer than FOG_MIN_UNACCOUNTED. Nil fields pass.
function PushDiveRules.ChaseGate(g)
	if (g.unaccounted or 0) >= PushDiveRules.FOG_MIN_UNACCOUNTED then
		return false, "unaccounted"
	end
	if g.giveUp then
		return false, "give-up"
	end
	return true, "open"
end

-- s = { hp =, targetHp =, others =, covered =, toKill =, toDie =, dist =, unaccounted =, giveUp = }. Returns start, why
-- ("go" | "low" | "tower-hit" | "healthy" | "far" | "unaccounted" | "give-up" | "others" | "tower" | "slow" | "loses").
function PushDiveRules.ChaseStart(s)
	if (s.hp or 0) < PushDiveRules.CHASE_MIN_HP then
		return false, "low"
	end
	if s.towerHit then
		return false, "tower-hit"
	end
	if (s.targetHp or 1) > PushDiveRules.CHASE_HURT_HP then
		return false, "healthy"
	end
	if (s.dist or math.huge) > PushDiveRules.CHASE_RANGE then
		return false, "far"
	end
	local open, gateWhy = PushDiveRules.ChaseGate(s)
	if not open then
		return false, gateWhy
	end
	if (s.others or 0) > 0 then
		return false, "others"
	end
	if s.covered then
		return false, "tower"
	end
	local toKill, toDie = s.toKill or math.huge, s.toDie or math.huge
	if toKill > PushDiveRules.CHASE_MAX_KILL then
		return false, "slow"
	end
	if toKill > toDie * PushDiveRules.CHASE_START_MARGIN then
		return false, "loses"
	end
	return true, "go"
end

-- The push mode of a lane (BOT_MODE_PUSH_TOWER_TOP / _MID / _BOT; nil for another lane value).
function PushDiveRules.PushModeOfLane(lane)
	if lane == (LANE_TOP or 1) then
		return BOT_MODE_PUSH_TOWER_TOP or 8
	elseif lane == (LANE_MID or 2) then
		return BOT_MODE_PUSH_TOWER_MID or 9
	elseif lane == (LANE_BOT or 3) then
		return BOT_MODE_PUSH_TOWER_BOT or 10
	end
	return nil
end

-- A running chase stays only while the push mode of its lane is the bot's active mode (#665 item 7, game 326 t=1045:
-- Dazzle's chase-start on Sniper, defend_tower_mid took him the same second, no cast for 7.7 s, then chase-end
-- result=kill by the others). Another mode, or the push of another lane: the chase ends why=mode.
function PushDiveRules.ChaseModeKept(activeMode, lane)
	local pushMode = PushDiveRules.PushModeOfLane(lane)
	return pushMode ~= nil and activeMode == pushMode
end

-- s = { alive =, seen =, hp =, others =, covered =, toKill =, toDie =, dist =, lasted =, unaccounted =, giveUp = }.
-- Returns keep, why ("keep" | "kill" | "unaccounted" | "give-up" | "unseen" | "low" | "tower-hit" | "others" | "tower"
-- | "far" | "time" | "slow" | "loses"). alive false: the target died (why=kill).
function PushDiveRules.ChaseKeep(s)
	if s.alive == false then
		return false, "kill"
	end
	local open, gateWhy = PushDiveRules.ChaseGate(s)
	if not open then
		return false, gateWhy
	end
	if s.seen == false then
		return false, "unseen"
	end
	if (s.hp or 0) < PushDiveRules.CHASE_END_HP then
		return false, "low"
	end
	if s.towerHit then
		return false, "tower-hit"
	end
	if (s.others or 0) > 0 then
		return false, "others"
	end
	if s.covered then
		return false, "tower"
	end
	if (s.dist or math.huge) > PushDiveRules.CHASE_KEEP_RANGE then
		return false, "far"
	end
	if (s.lasted or 0) > PushDiveRules.CHASE_MAX_SECONDS then
		return false, "time"
	end
	local toKill, toDie = s.toKill or math.huge, s.toDie or math.huge
	if toKill > PushDiveRules.CHASE_KEEP_MAX_KILL then
		return false, "slow"
	end
	if toKill > toDie * PushDiveRules.CHASE_KEEP_MARGIN then
		return false, "loses"
	end
	return true, "keep"
end

return PushDiveRules
