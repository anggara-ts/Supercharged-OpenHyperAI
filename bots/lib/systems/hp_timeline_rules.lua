-- One HP timeline for a lane creep, shared by last hits and denies (docs/LANING_LH_DENY_IMPROVEMENT.md, "Design: one
-- formula for last hit and deny"). Pure: no bot API, so tests/test_hp_timeline_rules.lua runs it as is. The game side
-- (which units hit the creep, the per-frame check) is bots/lib/systems/hp_timeline.lua.
--
-- Not used by any decision yet: the [SHy-LH] eta-check log compares it with today's pick and walk gate first, and the
-- margins come from that log (design sections 6 and 8).
local Rules = {}

-- Seconds ahead the timeline looks (as DenyRules.DEATH_HORIZON, game 105).
Rules.HORIZON = 6
-- A queue never steps more than this many hits (as DenyRules.DeathTime).
Rules.MAX_STEPS = 200

-- Seconds from now until a unit's next hit lands on the creep. lastAttack: its GetLastAttackTime() (the last
-- release, GameTime); interval: seconds per attack; flight: projectile time to the creep (0 for melee).
-- A unit inside its attack cycle releases at lastAttack + interval, in both bounds. A unit that has not released for a
-- full attack (it just turned to the creep, or is mid wind-up) is the unknown: the early bound reads it as releasing
-- now, the late bound as releasing a full attack from now.
function Rules.HitterFirst(now, lastAttack, interval, flight, late)
	flight = flight or 0
	if type(interval) ~= "number" or interval <= 0 then
		return flight
	end
	if type(lastAttack) == "number" and lastAttack + interval > now then
		return lastAttack + interval - now + flight
	end
	if late then
		return interval + flight
	end
	return flight
end

-- Runs the hits on a creep. hp, regen: the creep's HP and HP per second; hitters: { hit = damage after armour,
-- first = seconds until its next hit lands, interval = seconds per attack or nil (one hit only: a projectile in flight),
-- kind = a label }; T: when our hit lands. Our own hits are not in hitters.
-- Returns death (seconds until the creep dies without us, math.huge past the horizon), hpT (its HP just before our
-- hit lands: every hit landing before T counted, and 0 when it died before T) and the killing hit's kind (or nil).
function Rules.Run(hp, regen, hitters, T, horizon)
	horizon = horizon or Rules.HORIZON
	regen = regen or 0
	T = T or 0
	local queue = {}
	for _, hitter in ipairs(hitters or {}) do
		if type(hitter.hit) == "number" and hitter.hit > 0 and type(hitter.first) == "number" then
			queue[#queue + 1] = {
				at = math.max(0, hitter.first),
				hit = hitter.hit,
				interval = hitter.interval,
				kind = hitter.kind,
			}
		end
	end
	local landed = 0
	local hpT = nil
	if hp <= 0 then
		return 0, 0, nil
	end
	for _ = 1, Rules.MAX_STEPS do
		local soonest = nil
		for _, entry in ipairs(queue) do
			if entry.at ~= nil and (soonest == nil or entry.at < soonest.at) then
				soonest = entry
			end
		end
		if soonest == nil or soonest.at > horizon then
			break
		end
		if hpT == nil and soonest.at >= T then
			hpT = hp + regen * T - landed
		end
		landed = landed + soonest.hit
		if hp + regen * soonest.at - landed <= 0 then
			return soonest.at, hpT or 0, soonest.kind
		end
		if type(soonest.interval) == "number" and soonest.interval > 0 then
			soonest.at = soonest.at + math.max(0.1, soonest.interval)
		else
			soonest.at = nil
		end
	end
	return math.huge, hpT or (hp + regen * T - landed), nil
end

-- The decision the design gives (section 1), for the log only. De / Dl: death, early and late bound; hpTe / hpTl: HP
-- when our hit lands, early and late bound; T: our landing; A: our hit after armour; margin: seconds kept before the
-- death; earlyHits: LastHitRules.EARLY_HITS; anyHitter: something hits the creep (an early swing needs one).
-- Returns "too-late", "sure", "early" or "wait".
function Rules.Decide(De, hpTe, hpTl, T, A, margin, earlyHits, anyHitter)
	if De <= T + (margin or 0) then
		return "too-late"
	end
	if hpTl <= A then
		return "sure"
	end
	if anyHitter and hpTe <= (earlyHits or 1.5) * A then
		return "early"
	end
	return "wait"
end

-- In attack range without a walk: Fu.GetAttackProDelayTime adds no walk term (bots/lib/general_utils/combat.lua).
-- ranged: attack range above 320, or Templar Assassin; intellect: an intelligence hero (projectile offset 59, else 39).
-- A range of 321-325 also gets the melee term (range + 50), which is larger, so the ranged one decides. Sniper gets no
-- walk term in the delay function at any distance; here he is ranged like the others. Not used by a decision yet:
-- the eta-check log prints it next to the four boundaries the code uses today (design section 4).
function Rules.InRange(distance, range, ranged, intellect)
	if ranged then
		return distance <= range + (intellect and 59 or 39) / 1.2
	end
	return distance <= range + 50
end

return Rules
