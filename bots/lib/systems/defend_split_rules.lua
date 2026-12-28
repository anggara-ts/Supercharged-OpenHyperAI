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
-- Game 242 (#294 / #405 cause B): an open creep-only T1 / T2 lane gets one bot sent and no longer ends the strength
-- push (Rules.CountsForPush, Rules.PickSender).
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
--         heroes = enemy heroes seen near it, defenders = our heroes on it (near, claimed or assigned),
--         sent = the bot the split sent to it (Rules.PickSender; nil: none) }
-- Returns nil (no threat), "heroes" (a hero push: the team answers as before), "sent" (creeps only, the split sent one
-- bot to it), "covered" (creeps only, a defender on it: the rest keep pushing) or "open" (creeps only, nobody on it).
function Rules.LaneState(l)
	if l == nil or (l.desire or 0) < (l.threshold or 0.4) then
		return nil
	end
	if (l.heroes or 0) > 0 then
		return "heroes"
	end
	if l.sent ~= nil then
		return "sent"
	end
	if (l.defenders or 0) >= 1 then
		return "covered"
	end
	return "open"
end

-- Does a lane state count toward the team defend desire (end or block the push / the Roshan call)?
-- Game 242 (#294 / #405 cause B): `t=2528 dire split-read ... lanes=mid:open/0.80/h0/d0`, then `t=2530 dire strength-end
-- why=defend ... target=goodguys_tower4 front=5/2 alive=5/4`: five Dire heroes at the Radiant T4 left it for creeps at
-- their own mid T1, and in the 30s after, nobody defended it (`t=2711 tower-undefended lane=mid tier=1 hp=0.13
-- heroes=0 why=cut-push-group:5`). Now an open creep-only lane at a T1 / T2 (outer) gets one bot sent and the push goes
-- on, also when nobody can be sent (openGoesOn: the strength push). An open lane at our T3 or deeper is the base
-- assignment's (the base rims), so it counts as before. A hero lane counts.
function Rules.CountsForPush(state, outer, openGoesOn)
	if state == nil or state == "covered" or state == "sent" then
		return false
	end
	if state == "open" then
		return not (openGoesOn and outer == true)
	end
	return true
end

-- The team defend desire the push and the Roshan call compare with their threshold: the highest lane desire, leaving
-- out the covered creep-only lanes and the ones the split sent a bot to, and with openGoesOn (the strength push) the
-- open creep-only T1 / T2 lanes too (Rules.CountsForPush).
--   lanes  list of { lane, desire, heroes, defenders, sent, outer = the lane's furthest building is a T1 / T2 }
-- Returns the desire, the number of covered or sent lanes, and { [lane] = state } for the log.
function Rules.TeamDefendDesire(lanes, threshold, openGoesOn)
	local best, covered, states = 0, 0, {}
	for _, l in ipairs(lanes or {}) do
		l.threshold = threshold
		local state = Rules.LaneState(l)
		states[l.lane] = state
		if state == "covered" or state == "sent" then
			covered = covered + 1
		elseif state == nil or Rules.CountsForPush(state, l.outer, openGoesOn) then
			best = math.max(best, l.desire or 0)
		end
	end
	return best, covered, states
end

-- One bot sent to an open creep-only T1 / T2 lane while the team pushes or takes Roshan (#294, game 242; maintainer
-- 2026-12-23: "creep only can be defended with 1 hero, the others keep pushing", "yes count for TP ready"). Choices, not
-- game data:
Rules.SEND_THRESHOLD = 0.4 -- the lane threat that sends a bot: the push's and the Roshan call's defend threshold
Rules.KEEP_DESIRE = 0.2 -- the sent bot stays while the lane's defend desire is at least this (no flip around 0.4)
Rules.QUIET_SECONDS = 4 -- ... and goes back once it has been under that, or the lane free of the threat, this long
Rules.SEND_MAX = 60 -- seconds a bot stays sent; then it is released and not sent to that lane again for SEND_SKIP
Rules.SEND_SKIP = 20
-- The sent bot's defend desire on its lane: the base rim floor (defend.lua BaseAssignDesire 0.7). Its push and Roshan
-- desire stay under it (Rules.DefenderCap, DefenderLeavesRoshan), so the strength floor 0.78 does not hold it.
Rules.SEND_DESIRE = 0.7
Rules.SEND_MIN_HP = 0.4
-- A bot of the push group is sent only when it gets there within PUSH_SEND_ETA (a ready TP does it; walking back across
-- the map does not: the push keeps it). Any other bot within SEND_ETA.
Rules.PUSH_SEND_ETA = 20
Rules.SEND_ETA = 40
-- A push-group bot is sent only while the group keeps PUSH_KEEP bots without it (the wave watch's own rule for a pusher
-- it pulls to a creep wave, wave_watch_rules.lua PUSH_GROUP; #333 game 103: each base window lost 1-3 of its five
-- pushers to outer waves). With five pushing, two lanes can get one each.
Rules.PUSH_KEEP = 3
-- The team pushes (this many of our bots in the push group) or takes Roshan (this many in the Roshan mode): a bot is
-- sent only then. Otherwise the defend mode and the wave watch (#333) answer the lane as before.
Rules.BUSY_PUSH = 3
Rules.BUSY_ROSHAN = 2
function Rules.TeamBusy(pushGroup, inRoshan)
	if (pushGroup or 0) >= Rules.BUSY_PUSH then
		return true, "push"
	end
	if (inRoshan or 0) >= Rules.BUSY_ROSHAN then
		return true, "roshan"
	end
	return false, nil
end

-- Can this bot be sent? c = {
--   human      not a bot (a player is never sent)
--   laning     still in its laning phase
--   hp         HP share
--   busy       holds another job: a wave-watch claim, a base rim, another lane's send, another lane's defend mode, the
--              Roshan mode (the take keeps its bots; maintainer: the others keep taking Roshan)
--   fight      enemy heroes near it (it fights first)
--   skipped    released from this lane by the time limit lately (Rules.SEND_SKIP)
--   inPush     in the team's push group
--   pushLeft   bots in the push group now, before this one leaves (Rules.PUSH_KEEP)
--   tpRisk     its trip is a TP and the danger read at the tower refused it ("fog" | "danger", the wave watch's TP check
--              wave_watch_rules.lua TpClaimCheck; #333 game 120: bots TP'd to a T1 with enemies in the fog and died)
--   eta        seconds to the lane's building (walk, or a ready TP / Boots of Travel: DefendSplit.Eta)
-- }
-- Returns ok, or false and why: human | laning | hp | busy | fight | skipped | tp-fog | tp-danger | push-keep |
-- push-far | far.
function Rules.SendCandidate(c)
	if c.human then
		return false, "human"
	end
	if c.laning then
		return false, "laning"
	end
	if (c.hp or 0) < Rules.SEND_MIN_HP then
		return false, "hp"
	end
	if c.busy then
		return false, "busy"
	end
	if c.fight then
		return false, "fight"
	end
	if c.skipped then
		return false, "skipped"
	end
	if c.tpRisk ~= nil then
		return false, "tp-" .. tostring(c.tpRisk)
	end
	if c.inPush and (c.pushLeft or 0) - 1 < Rules.PUSH_KEEP then
		return false, "push-keep"
	end
	local eta = c.eta or math.huge
	if c.inPush and eta > Rules.PUSH_SEND_ETA then
		return false, "push-far"
	end
	if eta > Rules.SEND_ETA then
		return false, "far"
	end
	return true, nil
end

-- The bot to send: the nearest by eta among the candidates (Rules.SendCandidate). candidates: list of SendCandidate's
-- fields. Returns the index (nil: nobody, the push goes on) and, when nobody, the reasons as "why:count,..." in a fixed
-- order (for the log).
local SKIP_ORDER =
	{ "push-far", "push-keep", "far", "fight", "tp-fog", "tp-danger", "busy", "hp", "laning", "skipped", "human" }
function Rules.PickSender(candidates)
	local best, bestEta, why = nil, math.huge, {}
	for i, c in ipairs(candidates or {}) do
		local ok, skip = Rules.SendCandidate(c)
		if ok then
			if (c.eta or math.huge) < bestEta then
				best, bestEta = i, c.eta or math.huge
			end
		else
			why[skip] = (why[skip] or 0) + 1
		end
	end
	if best ~= nil then
		return best, "nearest"
	end
	local parts = {}
	for _, key in ipairs(SKIP_ORDER) do
		if why[key] ~= nil then
			parts[#parts + 1] = key .. ":" .. why[key]
		end
	end
	return nil, #parts > 0 and table.concat(parts, ",") or "no-bots"
end

-- Does the sent bot stay sent? s = {
--   alive     it is alive
--   heroes    enemy heroes seen at the lane (a hero push: the team answers it, the push ends as before)
--   outer     the lane's furthest building is still a T1 / T2 (false: the T2 fell, the base assignment has it; nil:
--             not read this second)
--   quietFor  seconds the lane has been under KEEP_DESIRE (0: the threat is on)
--   heldFor   seconds since it was sent
-- }
-- Returns keep, or false and why: dead | heroes | base | cleared | timeout.
function Rules.KeepSender(s)
	if not s.alive then
		return false, "dead"
	end
	if (s.heroes or 0) > 0 then
		return false, "heroes"
	end
	if s.outer == false then
		return false, "base"
	end
	if (s.quietFor or 0) >= Rules.QUIET_SECONDS then
		return false, "cleared"
	end
	if (s.heldFor or 0) >= Rules.SEND_MAX then
		return false, "timeout"
	end
	return true, nil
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

-- A bot assigned to a creep-only base rim, or sent to an open lane, leaves the push or Roshan for it: its push / Roshan
-- desire stays under its defend desire (the rim floor is 0.7 / 0.85, defend.lua BaseAssignDesire; the strength push floor
-- 0.78 and a Roshan take 0.9-1.0 used to keep it). Only while its defend desire is at least DEFENDER_MIN (the floor
-- applies: an "early" rim raises it only once the bot would reach the wave in time).
-- The game reads the running mode at 1.1 times the desire it returned (docs/BOT_API_RUNTIME.md), so the cap is worked out
-- for that reading. At 0.05 under a 0.70 defence the push read 0.71 and kept the bot: game 254 t=1014, Life Stealer, sent
-- to the top tower, stood on in the mid push and died in it. Games 244-254: 7 of 22 bots capped like that came, of 21
-- sent without a push to leave 16.
Rules.RUNNING_MODE_FACTOR = 1.1
Rules.DEFENDER_MARGIN = 0.02
Rules.DEFENDER_MIN = 0.5
-- Returns the capped desire and whether it was capped.
function Rules.DefenderCap(desire, defendDesire)
	if type(desire) ~= "number" or defendDesire == nil or defendDesire < Rules.DEFENDER_MIN then
		return desire, false
	end
	local cap = defendDesire / Rules.RUNNING_MODE_FACTOR - Rules.DEFENDER_MARGIN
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
