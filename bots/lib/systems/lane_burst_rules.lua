-- Pure rules for stepping out of a two-hero kill lane (#448). No API calls: the API side (lane_burst.lua) passes plain
-- numbers, so tests/test_lane_burst_rules.lua can check them.
-- Games 170-172 (Wraith King / Crystal Maiden in the safelane against MudBot's Mars + Lion): the laning HP gates leave
-- at a fixed share (desire-zero why=low-hp under 40%, LaneTowerRules.STANDOFF_HP 0.45), but two heroes with a stun take
-- a laner from about half HP to 0 in one chain. Game 172 t=503-525: Wraith King kept hitting creeps at 41-52% HP with
-- Mars and Lion near, then went 29% -> 5% in 3 s (`last-will-none why=disabled` on both lines) and died; t=303-312 the
-- same from 53%. Games 170 and 171 lost the safelane to the same pair (3 and 4 deaths before 10:00).
-- Now, with two or more visible enemy heroes near, the laner steps out when its HP is below their summed burst times
-- LEAVE_FACTOR, and comes back only above BACK_FACTOR times it (or when only one hero is left near), after HOLD_MIN.
local BurstRules = {}

-- Enemy heroes within this of the bot count (a stun's cast range plus a step: Earth Spike 850 game data, Frostbite 600).
BurstRules.RADIUS = 900
-- Seconds of damage summed per hero: a stun chain of two disables at lane levels (the engine's estimate over this time).
BurstRules.DURATION = 3.0
-- At least this many enemy heroes near: one hero is a 1v1 trade, which the other laning rules handle.
BurstRules.MIN_HEROES = 2
-- Step out when HP < burst * LEAVE_FACTOR; come back when HP >= burst * BACK_FACTOR (hysteresis against a flip-flop).
-- Game 173: the engine's estimate read about half the real damage. Wraith King at t=129-134 had burst=220 (Mars 98 +
-- Lion 122) at 568-586 HP, lost about 330 HP in the next 4 s and died at 2:24; Crystal Maiden started at t=574 with
-- hp=820 burst=800 and died 2 s later. 1.2 / 1.5 became 2.0 / 2.6. In game 173's burst-check samples (2+ heroes near,
-- no step out) HP was under 2.0x the burst in about a quarter of them, under 1.2x in 6 of 82.
BurstRules.LEAVE_FACTOR = 2.0
BurstRules.BACK_FACTOR = 2.6
-- While out, heroes are counted this far (the stand-off spot is STANDOFF_DIST from the nearest one): counted only within
-- RADIUS, the step out ended with why=heroes as soon as it got there and started again on the way back (game 173 t=570-584:
-- Wraith King 4 starts in 14 s).
BurstRules.KEEP_RADIUS = 1500
-- Stay out at least this long once out (the enemy heroes walk on; a stun's cooldown does not come back in 1 s).
BurstRules.HOLD_MIN = 3
-- A step out lasts at most this long; after it a new one may start at once if the numbers still say so.
BurstRules.HOLD_MAX = 15
-- After an end, a new start in this window needs HP below the burst itself (no margin): no start / end / start loop.
BurstRules.REARM = 6
-- While out, the step out ends for want of heroes only after fewer than MIN_HEROES were near for this long. Game 174:
-- 25 ends why=heroes, most with heroes=1 (one of the two had walked out of sight for a moment), and Wraith King started
-- again 4 times in 21 s (t=299-320) with REARM 3.
BurstRules.FEW_HEROES_SECS = 3
-- Below this HP share the bot walks to our lane tower instead of the stand-off spot.
BurstRules.TOWER_HP = 0.4
-- The stand-off spot: this far from the nearest of those heroes, back along our lane.
BurstRules.STANDOFF_DIST = 1200
-- The spot is stepped back along the lane path (live game 177, 2:40-2:50: the straight line toward our fountain from
-- MudBot's Mars and Lion, past the bottom lane's corner, put Wraith King's and Crystal Maiden's spot ~1200 into our
-- jungle, and they stood there 8-11 s away from the wave). Steps of LANE_STEP of the lane, at most LANE_STEPS of them.
BurstRules.LANE_STEP = 0.01
BurstRules.LANE_STEPS = 40
-- A hero farther than this from the lane path is not on it: the bot's own place on the lane is the start instead; a bot
-- itself this far off the lane keeps the old straight line toward the fountain.
BurstRules.OFF_LANE = 1500

local function dist2d(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Which way along the lane is our side: -1 or 1 (the neighbouring point nearer our fountain). locAt(amount) -> {x, y}.
function BurstRules.LaneSign(locAt, amount, fountain)
	local lower = locAt(math.max(0, amount - 0.05))
	local upper = locAt(math.min(1, amount + 0.05))
	return dist2d(lower, fountain) <= dist2d(upper, fountain) and -1 or 1
end

-- The stand-off spot on the lane: from amount (the threat's or the bot's place on the lane) step toward our side (sign)
-- until the point is at least standoff from the threat. limit: our lane tower's amount, or nil; stepping past it returns
-- nil, "tower" (the caller stands behind the tower). Returns the point and its amount, or nil, "far" when no step is far
-- enough (the caller keeps the straight line).
function BurstRules.LaneSpot(locAt, amount, sign, threatLoc, standoff, limit)
	for i = 0, BurstRules.LANE_STEPS do
		local at = amount + sign * i * BurstRules.LANE_STEP
		if at < 0 or at > 1 then
			return nil, "far"
		end
		if limit ~= nil and (at - limit) * sign > 0 then
			return nil, "tower"
		end
		local point = locAt(at)
		if dist2d(point, threatLoc) >= standoff then
			return point, at
		end
	end
	return nil, "far"
end

-- damages: the engine's estimate for each visible enemy hero near (any order). The summed burst, or 0 with fewer than
-- MIN_HEROES heroes.
function BurstRules.Burst(damages)
	local count, sum = 0, 0
	for _, damage in ipairs(damages or {}) do
		count = count + 1
		sum = sum + math.max(0, damage or 0)
	end
	if count < BurstRules.MIN_HEROES then
		return 0
	end
	return sum
end

-- s: { active (a step out runs), hp (the bot's HP), share (its HP share; nil: no harass check), attackers (enemy heroes
-- attacking it), disabled (stunned / rooted / hexed), burst (Burst above), heroes (enemy heroes near), since (seconds since
-- the step out started, when active), fewFor (seconds with fewer than MIN_HEROES near, while active), sinceEnd (seconds since the last one ended, nil: none yet) }. Returns act
-- ("start" | "keep" | "end" | nil) and why: for start "burst", "burst-rearm" or "lethal" (a burst of at least the bot's HP at a share the harass rule would skip), for no start at a harass "share", for end "heroes" (fewer than
-- MIN_HEROES near), "hp" (HP back above BACK_FACTOR * burst) or "cap" (HOLD_MAX).
function BurstRules.Decide(s)
	local hp = s.hp or 0
	local burst = s.burst or 0
	local heroes = s.heroes or 0
	if s.active then
		local since = s.since or 0
		if since >= BurstRules.HOLD_MAX then
			return "end", "cap"
		end
		if since < BurstRules.HOLD_MIN then
			return "keep"
		end
		if heroes < BurstRules.MIN_HEROES or burst <= 0 then
			if (s.fewFor or 0) >= BurstRules.FEW_HEROES_SECS then
				return "end", "heroes"
			end
			return "keep"
		end
		if hp >= burst * BurstRules.BACK_FACTOR then
			return "end", "hp"
		end
		return "keep"
	end
	if heroes < BurstRules.MIN_HEROES or burst <= 0 then
		return nil
	end
	-- A burst that could kill the bot outright always steps out, whatever its HP share (maintainer, live game 188: "that's
	-- a good idea to protect squishy heroes"). Game 187 t=552: Crystal Maiden hp=584 (77%) against Mars + Lion burst=800
	-- logged skip=share and died 3 s later. Below a lethal burst the SAFE_SHARE skip stays as it was; a start the share
	-- would have skipped logs why=lethal.
	local shareSafe = s.share ~= nil
		and s.share >= BurstRules.SAFE_SHARE
		and (s.attackers or 0) < BurstRules.DANGER_ATTACKERS
		and not s.disabled
	if shareSafe and hp > burst then
		return nil, "share"
	end
	if s.sinceEnd ~= nil and s.sinceEnd < BurstRules.REARM then
		if hp < burst then
			return "start", "burst-rearm"
		end
		return nil
	end
	if hp < burst * BurstRules.LEAVE_FACTOR then
		return "start", shareSafe and "lethal" or "burst"
	end
	return nil
end

-- A harass, not a kill lane (maintainer, live game 180: "hugging tower when there are 2 enemies is still too far from the laning last hit i think. also that mechanism that
-- when harassed/hit by enemy, even only 1 hit will pull the hero toward nearby tower. that will keep away our bot from
-- laning. just stand by outside visible enemy attack range + safe distance (eg 100), and keep as close to the dying creep
-- when last hitting"). Game 180 before 10:00: 26 of 35 burst-back starts came at
-- 60%+ HP (Lion at 83% after a trade: hp=545 burst=296, 545 < 2.0 x 296), and the bots stood 1200 from the nearest enemy
-- hero for 349 s in all, with no last hits. Now no step out starts at SAFE_SHARE of max HP or more unless 2+ enemy heroes
-- are attacking the bot or it is disabled: the lh-prep spot (attack range + 100 from every visible enemy hero,
-- lane_lh_prep_rules.lua) keeps it out of their reach at the dying creep.
BurstRules.SAFE_SHARE = 0.6
BurstRules.DANGER_ATTACKERS = 2

-- Where to: "tower" (our lane T1, when it stands) under TOWER_HP, else "standoff".
function BurstRules.To(hpShare, hasTower)
	if hasTower and (hpShare or 0) < BurstRules.TOWER_HP then
		return "tower"
	end
	return "standoff"
end

return BurstRules
