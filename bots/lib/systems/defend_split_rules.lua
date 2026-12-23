-- Shared bot system: pure rules of the split defence (#294, no bot API calls, tested in tests/test_defend_split_rules.lua).
-- bots/lib/systems/defend_split.lua reads the game and calls these.
--
-- Maintainer decisions (2026-12-23):
--   "when pushing, bots can split defending depend on push size. creep only can be defended with 1 hero, the others keep
--   pushing. multi lane pushes assign each lane defender"
--   "team can even send more than one, depending on push size / lanes (eg: multiple lanes or many big creeps) and even
--   can drop roshan when enemy hero seen to pushing near base, if the roshan killing time is not enough"
--   "yes count for TP ready" (the defender pick's ETA counts a ready TP scroll or Boots of Travel)
--
-- Before this, the team push (the strength window) and the team's Roshan call ended for everyone as soon as the engine's
-- team defend desire (GetDefendLaneDesire) read 0.4 on any lane, or 2+ enemy creeps stood at our base
-- (Utils.BaseUnderCreeps), however many of ours already defended there. Games 200-236: 62 `strength-end why=defend` and
-- 9 `why=base`; at least 21 of them had no enemy hero at the threatened lane (game 208 t=2493: Dire pushing the Radiant
-- Ancient at 48% with all five Radiant heroes dead ended `why=defend`).
local Rules = {}

-- A lane threat counts as a hero push when an enemy hero was seen this close to the lane's furthest building or our lane
-- front within HERO_SEEN_SECONDS. Choices, not game data: 2500 is the defend mode's own lane read (defend.lua, the
-- candidates loop), 10s covers a hero who stepped into the fog next to the wave.
Rules.HERO_RADIUS = 2500
Rules.HERO_SEEN_SECONDS = 10
-- One defender on a creep-only lane is enough (maintainer); an ally hero this close to the lane's building counts as it.
Rules.DEFENDER_RADIUS = 1600

-- One lane's threat for the split.
--   l = { desire = the engine's team defend desire for the lane, threshold = the desire that ends a push,
--         heroes = enemy heroes seen near it, defenders = our heroes on it (near, claimed or assigned) }
-- Returns nil (no threat), "heroes" (a hero push: the team answers as before), "covered" (creeps only, a defender on it:
-- the rest keep pushing) or "open" (creeps only, nobody on it yet: as before).
function Rules.LaneState(l)
	if l == nil or (l.desire or 0) < (l.threshold or 0.4) then
		return nil
	end
	if (l.heroes or 0) > 0 then
		return "heroes"
	end
	if (l.defenders or 0) >= 1 then
		return "covered"
	end
	return "open"
end

-- The team defend desire the push and the Roshan call compare with their threshold: the highest lane desire, leaving
-- out the covered creep-only lanes.
--   lanes  list of { lane, desire, heroes, defenders } (LaneState's fields)
-- Returns the desire, the number of covered lanes, and { [lane] = state } for the log.
function Rules.TeamDefendDesire(lanes, threshold)
	local best, covered, states = 0, 0, {}
	for _, l in ipairs(lanes or {}) do
		l.threshold = threshold
		local state = Rules.LaneState(l)
		states[l.lane] = state
		if state == "covered" then
			covered = covered + 1
		else
			best = math.max(best, l.desire or 0)
		end
	end
	return best, covered, states
end

-- Our base under creeps (Utils.BaseUnderCreeps) is covered when every threatened base rim (the team's base assignment,
-- defend.lua BaseAssignment: rim.why set) has no enemy hero and at least one bot assigned.
--   rims   list of { lane, why, heroes, assigned }
-- Returns covered (false when no rim is threatened: the creeps are somewhere the assignment does not see) and why.
function Rules.BaseCovered(rims)
	local threatened = 0
	for _, rim in ipairs(rims or {}) do
		if rim.why ~= nil then
			threatened = threatened + 1
			if rim.why == "heroes" or (rim.heroes or 0) > 0 then
				return false, "heroes"
			end
			if (rim.assigned or 0) < 1 then
				return false, "open"
			end
		end
	end
	if threatened == 0 then
		return false, "no-rim"
	end
	return true, "covered"
end

-- A bot assigned to a creep-only base rim leaves the push or Roshan for it: its push / Roshan desire stays this far
-- under its defend desire (the rim floor is 0.7 / 0.85, defend.lua BaseAssignDesire; the strength push floor 0.78 and a
-- Roshan take 0.9-1.0 used to keep it). Only while its defend desire is at least DEFENDER_MIN (the floor applies: an
-- "early" rim raises it only once the bot would reach the wave in time).
Rules.DEFENDER_MARGIN = 0.05
Rules.DEFENDER_MIN = 0.5
-- Returns the capped desire and whether it was capped.
function Rules.DefenderCap(desire, defendDesire)
	if type(desire) ~= "number" or defendDesire == nil or defendDesire < Rules.DEFENDER_MIN then
		return desire, false
	end
	local cap = defendDesire - Rules.DEFENDER_MARGIN
	if desire <= cap then
		return desire, false
	end
	return cap, true
end

-- The defender pick's distance with a ready TP (maintainer 2026-12-23: "yes count for TP ready"). The base assignment
-- ranks bots by distance to each rim; a bot whose TP gets it there faster counts as near as its ETA times its own speed.
-- Walking, the value is the plain distance, so the pick is unchanged for a bot without a TP.
--   walkDist  distance to the rim
--   speed     the bot's move speed
--   eta, how  ObjectiveTravel.Best's answer (seconds, "walk" | "tp" | "gate")
-- Returns the distance to rank by and how.
function Rules.PickDist(walkDist, speed, eta, how)
	walkDist = math.max(0, walkDist or 0)
	if how == nil or how == "walk" or eta == nil then
		return walkDist, "walk"
	end
	local dist = math.max(0, eta) * math.max(100, speed or 300)
	if dist >= walkDist then
		return walkDist, "walk"
	end
	return dist, how
end

-- Is another bot a better defender than me? Seconds it must be faster by (choice: about one creep's walk across a
-- tower's range, so two bots at the same ETA don't both stand down).
Rules.CLOSER_MARGIN = 2
function Rules.CloserByEta(myEta, otherEta)
	return myEta ~= nil and otherEta ~= nil and otherEta < myEta - Rules.CLOSER_MARGIN
end

-- Drop a Roshan take for enemy heroes pushing our base (maintainer 2026-12-23: "drop roshan when enemy hero seen to
-- pushing near base, if the roshan killing time is not enough").
--   s = { heroes = enemy heroes seen at our base rims (high ground or the Ancient),
--         killLeft = seconds to finish Roshan (nil: unknown),
--         returnSecs = this bot's seconds from here to the threatened building (walk or TP),
--         buildingLeft = seconds that building has at its HP loss rate (nil: it is not losing HP yet) }
-- With no HP loss yet the heroes still need to reach and hit it: HOLD_SECONDS (a choice).
-- Returns drop, why ("no-heroes" | "kill-unknown" | "no-time" | "fits"), the budget in seconds.
Rules.HOLD_SECONDS = 20
function Rules.RoshanBaseDrop(s)
	if (s.heroes or 0) < 1 then
		return false, "no-heroes", nil
	end
	local left = s.buildingLeft or Rules.HOLD_SECONDS
	local budget = left - (s.returnSecs or 0)
	if s.killLeft == nil then
		return true, "kill-unknown", budget
	end
	if s.killLeft > budget then
		return true, "no-time", budget
	end
	return false, "fits", budget
end
-- A drop holds this long (no walking in and out of the pit every second). Choice.
Rules.DROP_HOLD = 10

-- Seconds to kill Roshan: his HP over the measured damage rate, else over the group's estimate (nil when neither is
-- known or both are 0).
function Rules.KillLeft(roshHp, measuredRate, estimatedDps)
	if roshHp == nil or roshHp <= 0 then
		return 0
	end
	local rate = (measuredRate ~= nil and measuredRate > 0) and measuredRate or estimatedDps
	if rate == nil or rate <= 0 then
		return nil
	end
	return roshHp / rate
end

-- HP lost per second from samples { { t, hp }, ... } (oldest first) no older than window seconds before now; nil with
-- fewer than two samples or under minSpan seconds between them.
function Rules.LossRate(samples, now, window, minSpan)
	local first, last = nil, nil
	for _, s in ipairs(samples or {}) do
		if now - s.t <= window then
			first = first or s
			last = s
		end
	end
	if first == nil or last == nil or last.t - first.t < (minSpan or 1) then
		return nil
	end
	return math.max(0, (first.hp - last.hp) / (last.t - first.t))
end

-- A split defender at Roshan leaves the take when its rim's defend desire applies, unless Roshan dies within
-- FINISH_SECONDS anyway (a choice: about two of his attacks; the others finish him either way).
Rules.FINISH_SECONDS = 5
function Rules.DefenderLeavesRoshan(defendDesire, killLeft)
	if defendDesire == nil or defendDesire < Rules.DEFENDER_MIN then
		return false
	end
	return killLeft == nil or killLeft > Rules.FINISH_SECONDS
end

return Rules
