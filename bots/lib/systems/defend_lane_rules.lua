-- Shared bot system: pure rules for which lane a defender takes and when it teleports there (#53). No bot API calls,
-- so they can be tested with game numbers.
local DefendLaneRules = {}
-- #388: the defender value tie-break in AssignRims.
local DefendForecastRules = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")

-- How long a defender keeps the lane it picked after it left that lane's defend mode (s).
DefendLaneRules.HOLD_SECONDS = 10
-- Reasons of the other lane that are never capped: a siege group-up, heroes at the Ancient, the last stand, the base
-- floor (bots/lib/systems/defend.lua, bot._defendWhy).
DefendLaneRules.UNCAPPED = {
	["group-up"] = true,
	["ancient-heroes"] = true,
	["ancient-last-stand"] = true,
	["base-floor"] = true,
}

-- Keep the held lane over another threatened lane? Game 066, 81:41-81:55: Elder Titan defended the bottom high ground
-- (11-21 enemy creeps, 712-998 from his spot); when the base-lane gate let go for a moment, mid (8 creeps) read 0.85
-- against bottom's 0.37 and he took the mid defence, TP'd away and walked back for 34s. The desire alone can't tell:
-- mid's 0.85 came from a different rule than bottom's.
--   held / other: { desire = the lane's final defend desire, creeps = enemy creeps at the lane's threat, heroes = enemy
--                   heroes seen there, hp = HP ratio of the lane's furthest building, tier = its tier }
--   other.why     the other lane's defend reason (UNCAPPED reasons always win)
--   heldAge       seconds since the bot was last in the held lane's defend mode (0 while in it)
-- Returns true (keep the held lane; the other lane is capped below it), false (the other lane may win), and the
-- reason.
function DefendLaneRules.KeepLane(held, other, heldAge)
	if held == nil or other == nil or (held.desire or 0) <= 0.1 then
		return false, "no-held"
	end
	if (heldAge or math.huge) > DefendLaneRules.HOLD_SECONDS then
		return false, "expired"
	end
	if DefendLaneRules.UNCAPPED[other.why or ""] then
		return false, "urgent"
	end
	-- Both lanes end at the T4s or the Ancient (tier 4-5): one base defence, the lane label means nothing and the
	-- defend Think goes to the creeps either way (game 068, 41:40: "Defend mid!" while bottom pushed, both tier 4).
	local heldTier, otherTier = held.tier or 0, other.tier or 0
	if heldTier >= 4 and otherTier >= 4 then
		return true, "same-base"
	end
	if (other.heroes or 0) > (held.heroes or 0) then
		return false, "more-heroes"
	end
	-- Tier 0 = no building read (it just died, game 068 t=2457: bottom read tier 0 and lost to mid's tier 4 with 5
	-- enemy heroes and 10 creeps on bottom). Unknown, not shallower: no tier comparison then.
	if heldTier > 0 and otherTier > heldTier then
		return false, "deeper-tier"
	end
	local heldCreeps, otherCreeps = held.creeps or 0, other.creeps or 0
	if otherCreeps >= heldCreeps + 4 and otherCreeps >= heldCreeps * 1.5 then
		return false, "more-creeps"
	end
	if (other.hp or 1) + 0.25 < (held.hp or 1) then
		return false, "building-low"
	end
	return true, "hold"
end

-- Skip a defend teleport? Game 066, 81:55 and 82:35: Elder Titan TP'd to mid's far end (our own lane front, deep in
-- the enemy half), walked 10,000 back to his high ground in 34s, and TP'd out the same way again: the walk back
-- re-tripped the same condition.
--   now, lastLane, lastAt  the bot's last defend TP (lane and time), if any
--   lane                    the lane of this TP
--   baseThreat              enemy creeps or heroes are at our base (within 4000 of our Ancient)
--   botToAncient            the bot's distance to our Ancient
--   targetToAncient         the TP target's distance to our Ancient
-- Returns the reason ("recent", "away-from-base") or nil.
DefendLaneRules.TP_REPEAT_SECONDS = 20
function DefendLaneRules.DefendTpBlock(now, lastLane, lastAt, lane, baseThreat, botToAncient, targetToAncient)
	if lastLane == lane and lastAt ~= nil and now - lastAt < DefendLaneRules.TP_REPEAT_SECONDS then
		return "recent"
	end
	if baseThreat and targetToAncient > botToAncient + 1500 then
		return "away-from-base"
	end
	return nil
end

-- Lane threat (#53, game 068 41:40): each enemy creep counts once, for one lane. Map-scale choices, not game data:
--   BASE_RADIUS       a creep this close to our Ancient is at the base: every lane path ends there, so it belongs to no
--                     lane (the old ReadBaseThreat radius, defend.lua BASE_CREEP_RADIUS)
--   TOWER_RADIUS      reach of a T1 / T2 (the old lane-front radius)
--   HIGH_GROUND_RADIUS reach of a T3 / barracks / T4: a wave walking up the ramp counts (Utils.HG_WAVE_RADIUS)
DefendLaneRules.BASE_RADIUS = 1400
DefendLaneRules.TOWER_RADIUS = 1600
DefendLaneRules.HIGH_GROUND_RADIUS = 2600
function DefendLaneRules.ThreatRadius(tier)
	return (tier or 0) >= 3 and DefendLaneRules.HIGH_GROUND_RADIUS or DefendLaneRules.TOWER_RADIUS
end
-- The lane of a creep: "base" within BASE_RADIUS of our Ancient, else the lane whose path is nearest.
--   distances   { [lane] = distance from the lane path (GetAmountAlongLane(lane, loc).distance) }
--   lanes       the lane ids in order (ties go to the first)
--   ancientDist the creep's distance to our Ancient (nil: unknown)
function DefendLaneRules.CreepLane(distances, lanes, ancientDist)
	if ancientDist ~= nil and ancientDist <= DefendLaneRules.BASE_RADIUS then
		return "base"
	end
	local best, bestDist = nil, math.huge
	for _, lane in ipairs(lanes) do
		local d = distances[lane]
		if d ~= nil and d < bestDist then
			best, bestDist = lane, d
		end
	end
	return best
end
-- Does a creep of creepLane, anchorDist from the lane's furthest building (tier), count as that lane's threat? Base
-- creeps count for every lane whose furthest building is the T4s or the Ancient.
function DefendLaneRules.CountsForLane(creepLane, lane, tier, anchorDist)
	if creepLane == "base" then
		return (tier or 0) >= 4
	end
	return creepLane == lane and anchorDist ~= nil and anchorDist <= DefendLaneRules.ThreatRadius(tier)
end

-- The high-ground defence (#53, game 068 41:40 and 52:30): once a lane is down to its T3 or deeper, the bots hold the
-- rim (the T3 spot, remembered after the T3 falls) and meet the wave there with our creeps; they fall back to the
-- Ancient only for enemy heroes there, or for an Ancient being hit with no wave to meet.
--   s.heroesAtAncient  enemy heroes seen near our Ancient
--   s.heroesAtRim      enemy heroes seen near the rim
--   s.alliesAtRim      our heroes who can take part at the rim (this bot included, allies within 2500)
--   s.stronger         Fu.WeAreStronger around the bot
--   s.waveNear         a wave creep within reach of the bot
--   s.wave             wave creeps (near the rim or the Ancient)
--   s.waveSafe         no enemy heroes by the wave creep the bot would walk to, or we can take them
--   s.ancientHit       the Ancient lost HP in the last seconds
-- Returns the step: ancient-heroes, hg-fight, hg-back, hg-near, hg-wave, ancient-hit, hg-spot.
function DefendLaneRules.HighGroundStep(s)
	if (s.heroesAtAncient or 0) > 0 then
		return "ancient-heroes"
	end
	local heroesAtRim = s.heroesAtRim or 0
	if heroesAtRim > 0 then
		if s.stronger or (s.alliesAtRim or 0) >= heroesAtRim + 1 then
			return "hg-fight"
		end
		return "hg-back"
	end
	if (s.wave or 0) > 0 and s.waveSafe then
		return s.waveNear and "hg-near" or "hg-wave"
	end
	if s.ancientHit and (s.wave or 0) == 0 then
		return "ancient-hit"
	end
	return "hg-spot"
end

-- hg-fight <-> hg-back flips wait this long after the last switch between the two (#294, game 095 t=4043: hg-fight
-- then hg-back in one second while the strength read wavered). A choice against flip-flops, not game data.
DefendLaneRules.HG_STEP_HOLD = 3
-- step: HighGroundStep's answer; last: the last hg-fight / hg-back this bot took (nil: none), since: seconds since.
-- Returns last instead of the other of the two inside the hold; any other step goes through.
function DefendLaneRules.HoldHighGroundStep(step, last, since)
	local pair = step == "hg-fight" or step == "hg-back"
	if pair and last ~= nil and last ~= step and (since or math.huge) < DefendLaneRules.HG_STEP_HOLD then
		return last
	end
	return step
end

-- A think without a high-ground step for this long (out of the defend mode, a TP, a skipped think) ends the bot's run
-- on its last step. A choice above the think interval, not game data.
DefendLaneRules.HG_STEP_GAP = 1
-- Does this think start the hold clock (bot._hgFightBackAt) again? (#294, game 100 t=2539: Huskar took hg-fight after
-- group-up with a stamp from 437s earlier and switched to hg-back in the same second; 12 such switches under 3s.)
-- A switch between the two always does. Re-entering the same step after another step (hg-wave, group-up, hg-spot) or
-- after a gap does too, but only when the bot's own read picked it: a step HoldHighGroundStep kept is not a new entry,
-- or a back read between wave reads would keep the fight forever.
--   step: the step after HoldHighGroundStep; rawStep: HighGroundStep's read; pairLast: bot._hgFightBackStep;
--   prevStep / prevGap: the step of the bot's last DefendStep and the seconds since it.
function DefendLaneRules.HighGroundPairEntered(step, rawStep, pairLast, prevStep, prevGap)
	if step ~= "hg-fight" and step ~= "hg-back" then
		return false
	end
	if step ~= pairLast then
		return true
	end
	if rawStep ~= step then
		return false
	end
	return prevStep ~= step or (prevGap or math.huge) > DefendLaneRules.HG_STEP_GAP
end

-- Does this lane's read take the siege group-up? Only the siege's own lane, and for a bot with a rim assignment only
-- when the siege is on that rim (#294, game 099 t=2431-2451: Keeper of the Light, assigned mid, logged `group-up
-- lane=top` and `hg-step lane=mid` in turn every 2s; the group-up reason is kept by the base gate, so the top read won
-- every other second).
--   lane / siegeLane / assignedLane: lane ids (assignedLane nil: no assignment)
function DefendLaneRules.TakeGroupUp(lane, siegeLane, assignedLane)
	if lane ~= siegeLane then
		return false
	end
	return assignedLane == nil or assignedLane == siegeLane
end

-- The lane a siege belongs to for the group-up (#294, game 101 18:24-18:30 / 35:08-35:27). A building with a lane
-- (a T3, a barracks) gives its lane. The tier-4 towers and the Ancient have none: that siege is every base lane's, so a
-- bot with an assignment takes its assigned lane, else the team's most threatened lane. The team's pick used to decide
-- for every bot, so a bot assigned mid read a siege at the tier-4 towers as top's and skipped the group-up
-- (`group-up-skip why=assigned-other lane=top assigned=mid`, defend 0.70 -> 0.30 under retreat).
--   buildingLane / assignedLane / threatLane: lane ids or nil
function DefendLaneRules.SiegeLane(buildingLane, assignedLane, threatLane)
	return buildingLane or assignedLane or threatLane
end

-- The sieged building holds (#294, game 251 50:26-51:01): heroes between our mid barracks and a tier-4 tower 931 away
-- made the pick jump between the two every 2 to 17s, and each jump broke the group-up at the tier 4
-- (`group-up-skip why=assigned-other`). The kept building stays until another one has been the pick for
-- SIEGE_KEEP_SECONDS in a row; one that fell, or that no seen hero is near any more, goes at once. 3s: replayed on the
-- pick lines of games 237-251, lane changes within 10s of the last one drop from 52 to 13 (4s: 10, 5s: 9).
--   kept        enemy heroes seen near the kept building now (nil: none kept, or it fell)
--   same        the pick is the kept building
--   otherSince  when another building became the pick (nil: it is not)
-- Returns whether to keep it, and otherSince for the next check.
DefendLaneRules.SIEGE_KEEP_SECONDS = 3
function DefendLaneRules.SiegeKeep(now, kept, same, otherSince)
	if (kept or 0) <= 0 then
		return false, nil
	end
	if same then
		return true, nil
	end
	otherSince = otherSince or now
	if now - otherSince >= DefendLaneRules.SIEGE_KEEP_SECONDS then
		return false, nil
	end
	return true, otherSince
end

-- The group-up walk (#294, game 099 35:46-35:53): Keeper of the Light farmed west of the top lane and walked to the
-- base group-up point straight up the lane, behind the five heroes sieging our top T3 (dead 5s later). A path that
-- passes this close to a siege hero is blocked. A map-scale choice (about one cast range plus a step), not game data.
DefendLaneRules.GROUP_UP_BLOCK_RADIUS = 1200

-- Distance from point p to the segment a-b (x / y only).
function DefendLaneRules.SegmentDistance(a, b, p)
	local dx, dy = b.x - a.x, b.y - a.y
	local lengthSq = dx * dx + dy * dy
	local t = 0
	if lengthSq > 0 then
		t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq
		t = math.max(0, math.min(1, t))
	end
	local cx, cy = a.x + t * dx - p.x, a.y + t * dy - p.y
	return math.sqrt(cx * cx + cy * cy)
end

-- Siege heroes within radius of the walk a-b. A hero this close to the end point does not count: every route ends
-- there, so going round would not help.
local function Blockers(a, b, blockers, radius)
	local n = 0
	for _, p in ipairs(blockers or {}) do
		local toEnd = math.sqrt((p.x - b.x) ^ 2 + (p.y - b.y) ^ 2)
		if toEnd > radius and DefendLaneRules.SegmentDistance(a, b, p) <= radius then
			n = n + 1
		end
	end
	return n
end

-- How a bot walks to the group-up point.
--   from / to     the bot / the group-up point
--   blockers      the siege heroes' positions (seen or last seen)
--   waypoints     points inside our base the walk may go through (the high-ground rims), as positions
--   canTp         a TP is ready and the walk is long
--   radius        GROUP_UP_BLOCK_RADIUS when nil
-- Returns via ("direct", "base": through waypoints[index], "tp-fountain", "blocked": no clear way and no TP, through
-- the least blocked waypoint when it passes fewer siege heroes than the straight walk, "hold": not even that, the bot
-- stays out), the waypoint index (nil for direct / tp-fountain / hold) and the siege heroes on the straight path.
function DefendLaneRules.GroupUpRoute(from, to, blockers, waypoints, canTp, radius)
	radius = radius or DefendLaneRules.GROUP_UP_BLOCK_RADIUS
	local blockedBy = Blockers(from, to, blockers, radius)
	if blockedBy == 0 then
		return "direct", nil, 0
	end
	local best, bestLength = nil, math.huge
	local leastBad, leastBadCount, leastBadLength = nil, math.huge, math.huge
	for index, wp in ipairs(waypoints or {}) do
		local count = Blockers(from, wp, blockers, radius) + Blockers(wp, to, blockers, radius)
		local length = math.sqrt((wp.x - from.x) ^ 2 + (wp.y - from.y) ^ 2)
			+ math.sqrt((to.x - wp.x) ^ 2 + (to.y - wp.y) ^ 2)
		if count == 0 and length < bestLength then
			best, bestLength = index, length
		end
		if count < leastBadCount or (count == leastBadCount and length < leastBadLength) then
			leastBad, leastBadCount, leastBadLength = index, count, length
		end
	end
	if best ~= nil then
		return "base", best, blockedBy
	end
	if canTp then
		return "tp-fountain", nil, blockedBy
	end
	if leastBad ~= nil and leastBadCount < blockedBy then
		return "blocked", leastBad, blockedBy
	end
	return "hold", nil, blockedBy
end

-- A lone defender on a big high-ground wave (#294, game 099 32:30-32:38): Dark Willow held a 9-creep wave at our bottom
-- T3 alone (`base-assign need=3 ... ours=0`), the other two assigned heroes 8000-11000 away, and went from 96% to 26%
-- HP in 6s. One defender per CREEPS_PER_HERO creeps: a wave bigger than the helpers there (or TPing in) can take is
-- left to the next building, unless the bot is a core at good HP.
--   wave      enemy creeps of the rim's wave
--   helpers   our heroes at the rim or arriving within seconds (this bot included)
--   isSupport the bot plays position 4 or 5
--   hp        the bot's HP ratio
-- Returns true when the bot should step back behind the next building and wait for help.
DefendLaneRules.LONE_WAVE_CORE_HP = 0.5
function DefendLaneRules.LoneWaveBackOff(wave, helpers, isSupport, hp)
	if (wave or 0) <= DefendLaneRules.CREEPS_PER_HERO * math.max(1, helpers or 1) then
		return false
	end
	return isSupport or (hp or 1) < DefendLaneRules.LONE_WAVE_CORE_HP
end

-- Base defence split over the rims (#53, maintainer 2026-11-22: "walking back and forth between pushed top and bottom
-- wouldn't be efficient"; an enemy wave near the high ground is a threat when our creeps are pushed hard). A rim is a
-- lane whose T3 is down (its spot remembered), or "base": the T4s / the Ancient. Map-scale choices, not game data:
--   AT_RIM            enemy creeps this close to the rim are at our high ground: a threat whatever our creeps do
--   WAVE_RADIUS       enemy creeps this close are the rim's wave (HIGH_GROUND_RADIUS)
--   CREEPS_PER_HERO   one defender per this many creeps, +1 for a siege or mega creep
DefendLaneRules.AT_RIM = 1000
DefendLaneRules.CREEPS_PER_HERO = 5
-- Is a rim threatened? s.enemyAtRim (within AT_RIM), s.enemyNear (within WAVE_RADIUS, at-rim ones included),
-- s.alliedNear (our lane creeps within WAVE_RADIUS), s.heroes (enemy heroes seen at the rim), s.ancientHit (base rim
-- only: the Ancient lost HP in the last seconds).
-- s.waveEta / s.waveCreeps / s.waveAllied: the next wave on the lane (enemy creeps at its enemy lane front), its ETA
-- to the rim (WaveEta) and our creeps meeting it there.
-- Returns the reason ("heroes", "wave", "pushed", "ancient-hit", "early") or nil. A wave further out that our creeps hold
-- (as many of ours as of theirs) is no threat.
function DefendLaneRules.RimThreat(s)
	if (s.heroes or 0) > 0 then
		return "heroes"
	end
	if (s.enemyAtRim or 0) >= 2 then
		return "wave"
	end
	local near = s.enemyNear or 0
	if near >= 2 and (s.alliedNear or 0) < near then
		return "pushed"
	end
	if s.ancientHit then
		return "ancient-hit"
	end
	-- #53, game 069 (maintainer: the bots start walking when the creeps reach the T3, too late): the next wave further
	-- down the lane (its enemy lane front) with fewer of our creeps meeting it, within EARLY_HORIZON seconds.
	if
		s.waveEta ~= nil
		and s.waveEta <= DefendLaneRules.EARLY_HORIZON
		and (s.waveCreeps or 0) >= 2
		and (s.waveAllied or 0) < s.waveCreeps
	then
		return "early"
	end
	return nil
end
-- Early start (#53, game 069). Game data (installed scripts/npc/npc_units.txt, read 2026-11-22): lane creeps
-- (melee, ranged, siege, mega) have MovementSpeed 325; item_tpscroll AbilityChannelTime 3.0 (items.txt, 7.42).
-- EARLY_MARGIN (s) and EARLY_HORIZON (s) are choices.
DefendLaneRules.CREEP_SPEED = 325
DefendLaneRules.TP_CHANNEL = 3
DefendLaneRules.EARLY_MARGIN = 3
DefendLaneRules.EARLY_HORIZON = 25
-- Seconds the wave needs to walk distLeft to the rim.
function DefendLaneRules.WaveEta(distLeft)
	return math.max(0, distLeft or 0) / DefendLaneRules.CREEP_SPEED
end
-- Seconds the defender needs: walking, or a TP (channel + walk from the landing building) when one is ready and
-- faster. Returns the time and "walk" or "tp".
function DefendLaneRules.DefenderEta(walkDist, moveSpeed, tpReady, tpWalkDist)
	local speed = math.max(100, moveSpeed or 300)
	local walk = math.max(0, walkDist or 0) / speed
	if tpReady and tpWalkDist ~= nil then
		local tp = DefendLaneRules.TP_CHANNEL + math.max(0, tpWalkDist) / speed
		if tp < walk then
			return tp, "tp"
		end
	end
	return walk, "walk"
end
-- Start for an early rim now? When the defender would reach it with the wave or just after (myEta >= waveEta -
-- EARLY_MARGIN), so it arrives with or before the wave.
function DefendLaneRules.StartEarly(waveEta, myEta)
	return waveEta ~= nil and myEta ~= nil and myEta >= waveEta - DefendLaneRules.EARLY_MARGIN
end
-- Base defence in a kill window (#400, live game on 7132d75, 46:33; maintainer: "dazzle did not defend top t3" and
-- "didn't someone has to be assigned to defend the high ground? 2 lanes were pushed and i thought dazzle meant to be
-- assigned to defend"). At t=2788 the enemy five were dead (`advantage-push why=wipe ... desire=0.90`), the top rim had
-- 13 creeps and no enemy hero, and the base assignment gave it bex, dazzle, huskar and templar_assassin. Three of them
-- pushed bot ~11,500 away, held there at 0.99 (`wipe-tp-hold`), so they never came; Dazzle, ~1,000 from our Ancient,
-- read top at 0.85 under the window's 0.90 and walked across the map. In a kill window (WINDOW_DEAD+ enemy heroes
-- dead):
--   BaseAssignSkip   (below; since game 132 in or out of a window) a bot that would need longer than a threatened
--                    rim's wave plus FAR_PUSH_GRACE, for every threatened rim, is no defender: the rim goes to the
--                    next nearest bot or stays short. A pusher in the window counts walking, not the TP: the window
--                    holds its TP (`wipe-tp-hold`; game above: bex / huskar read `rim-early ... myEta=4 via=tp` and
--                    stayed).
--   WindowBaseFloor  an assigned bot's rim floor rises to WINDOW_BASE_FLOOR, above the window's push desire (0.90,
--                    PushRules.Advantage), so it defends its rim instead of joining the window.
-- Not while enemy heroes are at a rim (everyone is pulled there). Choices, not game data.
DefendLaneRules.WINDOW_DEAD = 2
DefendLaneRules.WINDOW_BASE_FLOOR = 0.92
DefendLaneRules.FAR_PUSH_GRACE = 10
function DefendLaneRules.PushWindowOpen(enemiesDead)
	return (enemiesDead or 0) >= DefendLaneRules.WINDOW_DEAD
end
-- Who the base assignment leaves out (#400, game 132), for creep-only rims: a bot that could not get there in time or
-- is busy with something worth more. Game 132: at t=4047 / 4054 the bottom rim (an "early" wave, then 10 creeps
-- "pushed" against our 9) took muerta, techies and lina out of a fight at the enemy T4 (5 of ours against 4); muerta
-- left a banner at 2 pips, walked 13,000 home and TPed at t=4071, lina died at t=4062 and visage alone at t=4063. At
-- t=2305-2320 muerta flipped between assigned and skipped every few seconds because the old skip read his push mode
-- and the "early" rim turned "pushed" (its threat time fell to 0). s:
--   window      a kill window is open (PushWindowOpen)
--   pushing     the bot's active mode is a push mode
--   speed       its move speed
--   tpReady     its TP is ready. In a kill window a pusher's TP does not count: the window holds it (`wipe-tp-hold`)
--   roshan      the bot is in the Roshan mode or committed to the take
--   objectiveHold  the objective hold keeps the bot on Roshan / the Tormentor (2026-12-28, Q18 / Q25: no visible enemy
--               hero with a threatened rim's wave, and the objective dies before that wave takes a building;
--               bots/lib/systems/objective_hold.lua)
--   retreating  the bot is in the retreat mode
--   enemyHalf   the bot is nearer the enemy Ancient than ours
--   heroesNear  enemy heroes seen within BASE_SKIP_FIGHT_RADIUS of the bot
--   rims        { lane, why (RimThreat), waveEta, dist (the bot's distance to the rim), tpWalk (walk from the TP
--               landing) }
--   latch       the bot's last skip { lane, why, at } (nil: none), now the game time
-- Enemy heroes at a rim or the Ancient losing HP pull everyone: no skip. Else, with a threatened rim:
--   roshan      never take a bot off Roshan
--   objective   a bot the objective hold keeps (game 279 t=2224: a Tormentor take broken by a 10-creep wave). Not
--               latched: the hold's own read keeps it from flipping, and the bot is free for the rim once it ends
--   fight       a bot fighting enemy heroes in the enemy half (any mode but retreat) stays in the fight. The radius is
--               the push's enemy count (push.lua, 1600): game 132 read huskar 1185 and bex 1159 from muerta
--   far         no threatened rim reachable within its threat time (WaveEta for an "early" or "pushed" rim, 0 for a
--               wave at the rim) plus FAR_PUSH_GRACE, walking or by a ready TP
-- A skip is latched for its rim: it holds while that rim stays threatened, the bot is more than BASE_SKIP_ARRIVED
-- from it and BASE_SKIP_LATCH seconds have not passed since the last fresh skip, so a mode flip or the ETA crossing
-- the grace line back and forth does not reassign the bot every few seconds. Returns skip, why, the rim's lane, the
-- bot's ETA to it, the rim's threat time and the latch to keep (nil: none). Choices, not game data.
DefendLaneRules.BASE_SKIP_FIGHT_RADIUS = 1600
DefendLaneRules.BASE_SKIP_ARRIVED = 1600
DefendLaneRules.BASE_SKIP_LATCH = 30
function DefendLaneRules.BaseAssignSkip(s)
	local canTp = s.tpReady and not (s.window and s.pushing)
	local threatened = {}
	local bestRim, bestEta, bestThreat = nil, nil, nil
	local inTime = false
	for _, rim in ipairs(s.rims or {}) do
		if rim.why == "heroes" or rim.why == "ancient-hit" then
			return false
		end
		if rim.why ~= nil and rim.dist ~= nil then
			threatened[rim.lane] = rim
			local threat = (rim.why == "early" or rim.why == "pushed") and (rim.waveEta or 0) or 0
			local eta = DefendLaneRules.DefenderEta(rim.dist, s.speed, canTp, rim.tpWalk)
			if eta <= threat + DefendLaneRules.FAR_PUSH_GRACE then
				inTime = true
			end
			if bestEta == nil or eta < bestEta then
				bestRim, bestEta, bestThreat = rim, eta, threat
			end
		end
	end
	if bestRim == nil then
		return false
	end
	local why = nil
	if s.roshan then
		why = "roshan"
	elseif s.objectiveHold then
		return true, "objective", bestRim.lane, bestEta, bestThreat, nil
	elseif s.enemyHalf and not s.retreating and (s.heroesNear or 0) > 0 then
		why = "fight"
	elseif not inTime then
		why = "far"
	end
	if why ~= nil then
		return true, why, bestRim.lane, bestEta, bestThreat, { lane = bestRim.lane, why = why, at = s.now or 0 }
	end
	local latch = s.latch
	local rim = latch ~= nil and threatened[latch.lane] or nil
	if
		rim ~= nil
		and rim.dist > DefendLaneRules.BASE_SKIP_ARRIVED
		and (s.now or 0) - (latch.at or 0) <= DefendLaneRules.BASE_SKIP_LATCH
	then
		local threat = (rim.why == "early" or rim.why == "pushed") and (rim.waveEta or 0) or 0
		return true,
			latch.why,
			rim.lane,
			(DefendLaneRules.DefenderEta(rim.dist, s.speed, canTp, rim.tpWalk)),
			threat,
			latch
	end
	return false
end
-- The rim floor of an assigned bot (0.85 or 0.7) in a kill window: WINDOW_BASE_FLOOR, when the bot reaches the rim in
-- time: eta (DefenderEta: walk, or a ready TP) at most threat (the wave's ETA for an "early" rim, else 0) plus
-- FAR_PUSH_GRACE. A far bot that was not in a push mode at the assignment (attack, roam, farm right after the kills)
-- keeps the old floor and so stays with the push. Returns the floor and whether it was raised.
function DefendLaneRules.WindowBaseFloor(floor, window, eta, threat)
	local inTime = (eta or math.huge) <= (threat or 0) + DefendLaneRules.FAR_PUSH_GRACE
	if window and inTime and floor < DefendLaneRules.WINDOW_BASE_FLOOR then
		return DefendLaneRules.WINDOW_BASE_FLOOR, true
	end
	return floor, false
end
-- The push's kill floor (push.lua: 0.91 after a kill, 0.99 with 2+ dead and the bot at 40% HP or more) beats every rim
-- floor (0.7, 0.85, WINDOW_BASE_FLOOR). A bot the base assignment holds on a rim with an enemy wave at it gets no kill
-- floor, on any lane (live game on 38657b6, t=3343: Huskar held on the mid rim, wave=8, went push_tower_mid at 0.99
-- over his 0.92 rim floor and walked into the wave at 0.40 HP). The defend side stamps the hold each time it reads the
-- rim floor (defend.lua basePushWindow.Floor); KILL_PUSH_HOLD_FRESH is how old that stamp may be, because the order
-- of the modes' GetDesire calls in a think is not known (a choice: about one base-assign refresh plus a margin).
DefendLaneRules.KILL_PUSH_HOLD_FRESH = 1.5
function DefendLaneRules.KillPushRimHold(holdAt, wave, now)
	if holdAt == nil or now == nil or (wave or 0) < 1 then
		return false
	end
	local age = now - holdAt
	return age >= 0 and age <= DefendLaneRules.KILL_PUSH_HOLD_FRESH
end
-- Defenders a rim needs: everyone for enemy heroes there (the high-ground fight rules decide fight or fall back), else
-- 1 per CREEPS_PER_HERO creeps (at least 1), +1 for a siege or mega creep, at most 5.
function DefendLaneRules.RimNeed(why, creeps, siege)
	if why == nil then
		return 0
	end
	if why == "heroes" then
		return 5
	end
	local need = math.max(1, math.ceil((creeps or 0) / DefendLaneRules.CREEPS_PER_HERO))
	if siege then
		need = need + 1
	end
	return math.min(5, need)
end
-- Assign defenders to rims.
--   rims     list of { lane = key, why = RimThreat reason or nil, need = RimNeed, alive = RimAlive,
--            heroes = enemy heroes there }
--   bots     list of { id = key, dist = { [lane] = distance to that rim } } (the bots that can defend); optional
--            (#388) eta = { [lane] = seconds to that rim } and value = { clear, disable, clearSpell, disableSpell }
--   previous { [bot id] = lane } from the last assignment
-- Rules: enemy heroes at a rim pull every bot there (the rim with the most heroes). Otherwise a bot keeps its rim while
-- that rim's wave is alive (no walking rim to rim mid-wave), then the nearest free bots fill each rim up to its need,
-- nearest pair first. A bot no rim needs gets nothing (it leaves the defence).
-- #388 (defender value): a bot with wave clear (a creep-only rim) goes instead of the nearest bot when it arrives
-- within DefendForecastRules.VALUE_ETA_WINDOW seconds of it (DefendForecastRules.ValuePick), and one clearer fills a
-- creep-only rim that needs 1-2 bots (one clearer instead of two right-clickers). Without eta / value: unchanged.
-- Returns { [bot id] = lane }, { [lane] = assigned count }, the map to pass as previous next time (empty after a
-- hero pull: once the heroes leave, the bots are reassigned by need, not kept where the heroes were), the hero-rim
-- hold { lane, at, heroes } (nil when no hero rim), why the hero rim was picked, and the new picks
-- { [bot id] = { pick = "nearest" | "clear", eta, spell } } (#388; each picked bot entry also gets it as .pick).
--   held   the previous hold (nil: none)
--   now    game time, for the 5s hold (#295)
-- How long a hero rim is kept, and how many more heroes another rim needs before it takes over now (#295). Choices,
-- not game data. Game 092: the rim flipped base / mid / top every 1-5s while heroes stood on the T4s.
DefendLaneRules.HERO_RIM_HOLD = 5
DefendLaneRules.HERO_RIM_MARGIN = 2
function DefendLaneRules.AssignRims(rims, bots, previous, held, now)
	local assign, count = {}, {}
	local byLane = {}
	for _, rim in ipairs(rims) do
		byLane[rim.lane] = rim
		count[rim.lane] = 0
	end
	-- On a tie the base rim wins (PickHeroRim, #294). The last hero rim is kept for HERO_RIM_HOLD seconds unless
	-- another rim has HERO_RIM_MARGIN more heroes (#295).
	local heroRim, why, heldAt = DefendLaneRules.PickHeroRim(rims, held, now)
	if heroRim ~= nil then
		for _, b in ipairs(bots) do
			assign[b.id] = heroRim.lane
			count[heroRim.lane] = count[heroRim.lane] + 1
		end
		return assign, count, {}, { lane = heroRim.lane, at = heldAt, heroes = heroRim.heroes or 0 }, why
	end
	previous = previous or {}
	local free, picks, cleared = {}, {}, {}
	for _, b in ipairs(bots) do
		local lane = previous[b.id]
		local rim = lane ~= nil and byLane[lane] or nil
		if rim ~= nil and rim.alive then
			assign[b.id] = lane
			count[lane] = count[lane] + 1
			if b.value ~= nil and b.value.clear and (rim.need or 0) <= 2 then
				cleared[lane] = true
			end
		else
			free[#free + 1] = b
		end
	end
	while true do
		local bestBot, bestRim, bestDist = nil, nil, math.huge
		for _, rim in ipairs(rims) do
			if (rim.need or 0) > count[rim.lane] and not cleared[rim.lane] then
				for i, b in ipairs(free) do
					local d = b.dist[rim.lane] or math.huge
					if d < bestDist then
						bestBot, bestRim, bestDist = i, rim, d
					end
				end
			end
		end
		if bestBot == nil then
			break
		end
		local index, pick = DefendForecastRules.ValuePick(free, bestBot, "clear", bestRim.lane)
		local b = table.remove(free, index)
		assign[b.id] = bestRim.lane
		count[bestRim.lane] = count[bestRim.lane] + 1
		picks[b.id] = {
			pick = pick,
			eta = type(b.eta) == "table" and b.eta[bestRim.lane] or nil,
			spell = b.value ~= nil and b.value.clearSpell or nil,
		}
		b.pick = picks[b.id]
		if pick == "clear" and (bestRim.need or 0) <= 2 then
			cleared[bestRim.lane] = true
		end
	end
	return assign, count, assign, nil, nil, picks
end
-- Does a rim keep its bots? While it is threatened, and while its wave lives up to RELEASE_SECONDS after the last
-- threat (a wave that our creeps now hold frees its bots after that, instead of keeping them all game).
DefendLaneRules.RELEASE_SECONDS = 5
function DefendLaneRules.RimAlive(why, enemyNear, sinceThreat)
	if why ~= nil then
		return true
	end
	return (enemyNear or 0) >= 1 and (sinceThreat or math.huge) <= DefendLaneRules.RELEASE_SECONDS
end

-- T1 / T2 lane defence: after a lane-back (outnumbered at the tower) the bot stays back LANE_BACK_SECONDS, unless the
-- numbers have been even or better for LANE_EVEN_SECONDS (game 069, 11:12-12:40: Nyx flipped lane-defend / lane-back
-- 13 times at the Dire mid T1, Io 8). Choices, not game data.
--   now        game time
--   even       allies at the tower >= enemy heroes there (or the fight reads as ours) right now
--   backUntil  the hold set by the last lane-back (nil: none)
--   evenSince  when the numbers became even (nil: not even)
-- Returns true while the bot should stay back.
DefendLaneRules.LANE_BACK_SECONDS = 4
DefendLaneRules.LANE_EVEN_SECONDS = 3
function DefendLaneRules.LaneStayBack(now, even, backUntil, evenSince)
	if not even then
		return true
	end
	if backUntil == nil or now >= backUntil then
		return false
	end
	return evenSince == nil or now - evenSince < DefendLaneRules.LANE_EVEN_SECONDS
end

-- An enemy hero on the lane we defend (#400, maintainer 2026-12-12: "if enemy were visible on top lane, waiting behind
-- tower is better"). A hero counts while it is visible or was seen in the last LANE_HERO_SECS, and stands
--   on the lane (LANE_WIDTH from the lane's path) between our T3 spot and the enemy's T1 (the enemy end of the lane once
--   their T1 is down), or within LANE_FRONT_RADIUS of the enemy's lane front, or within LANE_WAVE_RADIUS of the wave.
-- Map-scale choices, not game data. heroes: { { seenAgo =, laneDist =, amount =, frontDist =, waveDist = }, ... };
-- laneFrom / laneTo: GetAmountAlongLane amounts of the two ends (either order). Returns the index of the first such
-- hero and where it stands ("wave", "front", "lane"), or nil.
DefendLaneRules.LANE_HERO_SECS = 4
DefendLaneRules.LANE_WIDTH = 1200
DefendLaneRules.LANE_FRONT_RADIUS = 2000
DefendLaneRules.LANE_WAVE_RADIUS = 1600
function DefendLaneRules.LaneHero(heroes, laneFrom, laneTo)
	local low = math.min(laneFrom or 0, laneTo or 1)
	local high = math.max(laneFrom or 0, laneTo or 1)
	for i, h in ipairs(heroes or {}) do
		if (h.seenAgo or math.huge) <= DefendLaneRules.LANE_HERO_SECS then
			if (h.waveDist or math.huge) <= DefendLaneRules.LANE_WAVE_RADIUS then
				return i, "wave"
			end
			if (h.frontDist or math.huge) <= DefendLaneRules.LANE_FRONT_RADIUS then
				return i, "front"
			end
			if
				(h.laneDist or math.huge) <= DefendLaneRules.LANE_WIDTH
				and h.amount ~= nil
				and h.amount >= low
				and h.amount <= high
			then
				return i, "lane"
			end
		end
	end
	return nil
end

-- Meet a wave below the rim (#400, maintainer at 37:00 of the test game on df7ed7d: "kotl dropped farming and tp top t3
-- to defend, but just waiting behind tower not clearing creep wave a few range outside the tower"). The high-ground
-- steps meet only creeps within 1600 of the rim (the step-down, #294: no chase down the ramp into heroes); the wave
-- that fought our creeps there stood 1600-2600 from the rim (the base-assign wave radius), so the bot held the rim.
-- With no enemy hero on the lane (LaneHero) and the bot above MEET_MIN_HP it walks out to the wave, at most MEET_LEASH
-- from the rim (about 1750 from the T3: its 700 attack range, unverified for every tier, plus ~1050; a map-scale
-- choice), and hits it. s:
--   waveRimDist  the rim distance of the lane's nearest enemy creep past the step-down (nil: none)
--   waveAtRim    a creep of the lane is within the step-down (the existing steps meet it)
--   botRimDist   the bot's distance to the rim: a walk out from the rim, not from a walk in (a bot further than
--                MEET_LEASH + MEET_BOT_SLACK goes to the rim first, so it does not path to the wave through the jungle)
--   hp           the bot's HP ratio
--   laneHero     LaneHero found a hero
-- Returns true, or false and why ("no-wave", "far", "lane-hero", "low-hp").
-- MEET_FROM: the high-ground steps' step-down (defend.lua's STEP_DOWN on main), where hg-meet starts.
DefendLaneRules.MEET_FROM = 1600
DefendLaneRules.MEET_REACH = DefendLaneRules.HIGH_GROUND_RADIUS
DefendLaneRules.MEET_LEASH = 2000
DefendLaneRules.MEET_MIN_HP = 0.5
DefendLaneRules.MEET_BOT_SLACK = 600
function DefendLaneRules.HighGroundMeet(s)
	if s.waveAtRim or s.waveRimDist == nil or s.waveRimDist > DefendLaneRules.MEET_REACH then
		return false, "no-wave"
	end
	if (s.botRimDist or math.huge) > DefendLaneRules.MEET_LEASH + DefendLaneRules.MEET_BOT_SLACK then
		return false, "far"
	end
	if s.laneHero then
		return false, "lane-hero"
	end
	if (s.hp or 0) <= DefendLaneRules.MEET_MIN_HP then
		return false, "low-hp"
	end
	return true
end

-- A ranged defender sent back by LoneWaveBackOff still hits the creeps on our building (#400, maintainer at 42:00 of the
-- test game on df7ed7d: "kotl stand still behind ancient when barracks are being hit by creeps. no enemy heroes visible
-- nearby"). Only with no enemy hero on the lane (LaneHero) and an attack range of RANGED_MIN or more (melee keeps the
-- back-off). The creep hitting a building nearest to the bot, when the spot the bot hits it from (where it stands, or
-- its attack range from the creep) stays LONE_HIT_MARGIN outside the attack range of every creep not hitting a
-- building. Choices, not game data. s:
--   attackRange  the bot's attack range
--   laneHero     LaneHero found a hero
--   cands        { { hitsBuilding =, botDist =, clearance = <the least of (distance from the hit spot to a creep not
--                hitting a building - that creep's attack range); nil when there is none> }, ... }
-- Returns the index to hit, or nil and why ("lane-hero", "melee", "no-creep", "too-close").
-- LONE_HIT_HOLD: after a switch between hitting and waiting, a "too-close" or "no-creep" read keeps hitting the same creep
-- (while it lives) for this long, so the order does not flip every think (a choice, like HG_STEP_HOLD).
DefendLaneRules.RANGED_MIN = 300
DefendLaneRules.LONE_HIT_MARGIN = 150
DefendLaneRules.LONE_HIT_HOLD = 2
function DefendLaneRules.LoneWaveHit(s)
	if s.laneHero then
		return nil, "lane-hero"
	end
	if (s.attackRange or 0) < DefendLaneRules.RANGED_MIN then
		return nil, "melee"
	end
	local best, bestDist, any = nil, math.huge, false
	for i, c in ipairs(s.cands or {}) do
		if c.hitsBuilding then
			any = true
			local safe = c.clearance == nil or c.clearance >= DefendLaneRules.LONE_HIT_MARGIN
			if safe and (c.botDist or math.huge) < bestDist then
				best, bestDist = i, c.botDist or math.huge
			end
		end
	end
	if best ~= nil then
		return best
	end
	return nil, any and "too-close" or "no-creep"
end

-- The one base lane a bot defends while the base is under threat (#294). Two rules used to pick it on their own: the
-- bot's base-lane gate (the lane where enemy heroes were seen) and the team's rim assignment (AssignRims). When they
-- named different lanes each zeroed the other's, and every lane read 0. Game 091, 38:23-39:00: Zeus, Dark Willow and
-- Winter Wyvern at full HP stood in retreat mode at 0.00 while four Radiant heroes took the Ancient from 100% to 3%
-- (`base-lane=top(seen)` against `base-assign lane=mid ... assigned=dark_willow,...`). The assignment wins: it is the
-- team's decision and the one that also zeroes the other lanes.
--   assignedLane  the lane of this bot's assigned rim (nil: no assignment, or the bot is not assigned)
--   seenLane      the lane the gate's own rule picked (nil: none)
-- Returns the lane, its source ("assigned" | "seen"), and whether the two disagreed.
function DefendLaneRules.ChooseBaseLane(assignedLane, seenLane)
	if assignedLane ~= nil then
		return assignedLane, "assigned", seenLane ~= nil and seenLane ~= assignedLane
	end
	return seenLane, "seen", false
end

-- Which hero rim the team takes (#294 tie: the base rim wins; #295: keep the last one).
--   rims   list of { lane, why, heroes }
--   held   { lane, at } from the last pick, or nil
--   now    game time
-- Returns the rim, why ("heroes" | "hold" | "more-heroes" | "hold-over"), and the time the hold started.
-- The hold lasts HERO_RIM_HOLD seconds even when that entrance is empty for a frame (heroes walking
-- between the Ancient and a lane). Another rim takes over immediately when it has HERO_RIM_MARGIN
-- more heroes than the held count, or when the hold has run out.
function DefendLaneRules.PickHeroRim(rims, held, now)
	now = now or 0
	local best = nil
	for _, rim in ipairs(rims) do
		if rim.why == "heroes" then
			local heroes = rim.heroes or 0
			local bestHeroes = best ~= nil and (best.heroes or 0) or -1
			if heroes > bestHeroes or (heroes == bestHeroes and rim.lane == "base") then
				best = rim
			end
		end
	end
	local holding = held ~= nil and held.lane ~= nil and now - (held.at or -999) < DefendLaneRules.HERO_RIM_HOLD
	if holding then
		local heldRim = nil
		for _, rim in ipairs(rims) do
			if rim.lane == held.lane and rim.why == "heroes" then
				heldRim = rim
				break
			end
		end
		if heldRim == nil then
			-- Game 093, 50:33: Dire's rim went bot to base to mid in 2s, both why=hold-over. An
			-- empty frame dropped the hold, so the next entrance won at once. Keep the lane, and
			-- compare a new rim to the count we stored, not to zero.
			local stored = held.heroes or 0
			if best ~= nil and (best.heroes or 0) - stored >= DefendLaneRules.HERO_RIM_MARGIN then
				return best, "more-heroes", now
			end
			return { lane = held.lane, heroes = stored, why = "heroes" }, "hold", held.at
		end
		if best ~= nil and best.lane ~= heldRim.lane then
			local extra = (best.heroes or 0) - (heldRim.heroes or 0)
			if extra < DefendLaneRules.HERO_RIM_MARGIN then
				return heldRim, "hold", held.at
			end
			return best, "more-heroes", now
		end
	end
	if best == nil then
		return nil, nil, nil
	end
	local why = "heroes"
	if held ~= nil and held.lane ~= nil and held.lane ~= best.lane then
		why = "hold-over"
	end
	return best, why, now
end

-- Group defend TP (#303, live game 122, 14:51-15:22): after the Radiant took the mid T1, four Dire bots wanted to defend
-- their bottom T2 ~7400 away against 4 heroes; each held its TP until 2 allies were there or teleporting there
-- (`defend-tp hold ... allies=0`, game 037's rule against a lone TP into 3+), so each waited for the others and they all
-- walked; the T2 fell 30s later. Now each held bot notes itself as wanting to TP to the spot, and the others noted count
-- as coming. Map-scale choices, not game data:
--   TP_GROUP_RADIUS  a note for a spot this close is the same spot (one tower)
--   TP_GROUP_WINDOW  a note this old still counts (the TP rule rechecks about every 0.3s; a bot that stops noting -
--                    dead, left the defend, TPed - drops out after this)
--   TP_GROUP_NEED    others needed besides this bot (game 037: not alone, and not one after another; 3 go in together)
DefendLaneRules.TP_GROUP_RADIUS = 1000
DefendLaneRules.TP_GROUP_WINDOW = 1.5
DefendLaneRules.TP_GROUP_NEED = 2
-- Is a held defend TP released?
--   notes        { [playerId] = { x =, y =, at = } }: bots that want to TP (alive, TP ready, not channelling when noted)
--   selfId       this bot's player ID (its own note, and a sub-unit sharing it like the Spirit Bear, never counts)
--   spot         { x =, y = }: the spot this bot wants to TP to
--   now          game time
--   thereIds     player IDs of our heroes at the spot (or nil); a list
--   teleportIds  player IDs of our heroes teleporting to the spot; a list
-- Each player ID counts once (a noted bot that started its TP is also teleporting). Returns
--   release      true when the others (there, teleporting, noted) are at least TP_GROUP_NEED
--   why          "there" when those there or teleporting alone are enough (the game 037 rule), "group" when the noted
--                bots made the difference, nil when held
--   others       the distinct others counted
--   noted        how many of them came only from a note
function DefendLaneRules.DefendTpGroup(notes, selfId, spot, now, thereIds, teleportIds)
	local seen, arrived, noted = {}, 0, 0
	for _, list in ipairs({ thereIds or {}, teleportIds or {} }) do
		for _, id in ipairs(list) do
			if id ~= selfId and not seen[id] then
				seen[id] = true
				arrived = arrived + 1
			end
		end
	end
	for id, note in pairs(notes or {}) do
		if
			id ~= selfId
			and not seen[id]
			and note ~= nil
			and now - (note.at or -999) <= DefendLaneRules.TP_GROUP_WINDOW
		then
			local dx, dy = (note.x or 0) - spot.x, (note.y or 0) - spot.y
			if dx * dx + dy * dy <= DefendLaneRules.TP_GROUP_RADIUS * DefendLaneRules.TP_GROUP_RADIUS then
				seen[id] = true
				noted = noted + 1
			end
		end
	end
	local others = arrived + noted
	if arrived >= DefendLaneRules.TP_GROUP_NEED then
		return true, "there", others, noted
	end
	if others >= DefendLaneRules.TP_GROUP_NEED then
		return true, "group", others, noted
	end
	return false, nil, others, noted
end

-- Would the defend TP rule teleport this bot (ability_item_usage_generic.lua, item_tpscroll's defend branch)? Only such
-- a bot notes itself for a group defend TP (game 212, build 5037a70: of five `defend-tp group` releases only Radiant's
-- t=2920 landed 3). Bloodseeker at t=727 (4862 from the top T1) and Techies, Largo, Puck and Primal Beast at
-- t=2167-2177 (4000-4800 from the mid T2) were noted and counted, past DefendTpHold's 4000 but not past the rule's
-- 5000 (tpDistance 5500 - 500 to its TP spot; the forecast's sent-bot TP, #388, also needs more than 5000 from the
-- tower), so they walked and printed no defend-tp-try. The gates here are those every defend TP path of the rule shares:
-- no enemy tower within TP_REACH_TOWER_RADIUS (its first return), no enemy hero within TP_REACH_ENEMY_RADIUS (a hero in
-- sight; the rule counts one seen in the last 2s, nearbyEnemyCount == 0), and more than TP_REACH_SPOT from the spot
-- (TP_REACH_FOUNTAIN_EXTRA more at level 13+ within 600 of the fountain, as tpDistance). Not the rule's "far from the
-- lane path" test: in a build with #388 a forecast-sent bot near the lane path TPs anyway (game 212 t=2921, Radiant's
-- five at ~3500,3000, `defend-tp-try ... src=forecast`, the one release that worked). The rule measures the distance to
-- its own TP spot (the enemy lane front, or the forecast tower), this to the tower: an approximation. The numbers are
-- the rule's, not game data.
--   s = { enemyTowers, enemiesNear, spotDist, atFountainLate }
-- Returns nil when the rule could TP, else why not: "enemy-tower", "enemy-near" or "near-spot".
DefendLaneRules.TP_REACH_TOWER_RADIUS = 888
DefendLaneRules.TP_REACH_ENEMY_RADIUS = 1600
DefendLaneRules.TP_REACH_SPOT = 5000
DefendLaneRules.TP_REACH_FOUNTAIN_EXTRA = 600
function DefendLaneRules.DefendTpReach(s)
	if (s.enemyTowers or 0) > 0 then
		return "enemy-tower"
	end
	if (s.enemiesNear or 0) > 0 then
		return "enemy-near"
	end
	local extra = s.atFountainLate and DefendLaneRules.TP_REACH_FOUNTAIN_EXTRA or 0
	if (s.spotDist or 0) <= DefendLaneRules.TP_REACH_SPOT + extra then
		return "near-spot"
	end
	return nil
end

-- Who a group defend TP counts, past the TP rule's own gates (#303, game 242 build b673f28, t=1496-1499): four Radiant
-- bots held for their top T1 against 3-4 heroes were released together (`defend-tp group n=3`, then `n=4`), and only
-- Bloodseeker teleported within 3s, alone (`tpscroll why=fountain TP out`, t=1499). Techies was noted `self=ready` at
-- hp 0.34 (retreat/0.57 the second before) and went farming at t=1507. Wisp (hp 0.63-0.67) was put on the mid rim by
-- the base assignment at t=1500 and reached the top T1 only at t=1517. All five had been on that assignment at
-- t=1495-1496 while they were counted, and Bloodseeker's own defend TP was refused `why=away-from-base` at t=1498.
-- A bot that fails one of these is not noted:
--   base-assign  the team put it on a base rim (defend.lua BaseAssignment): its defend desire takes it there
--   retreat      the retreat mode's desire, published in the last second, is TP_GROUP_RETREAT_DESIRE or more
--   low-hp       under TP_GROUP_MIN_HP: #328's TpHoldRules.DEFEND_LOW_HP (game 102). A build with #328 holds a defend TP
--                under it while 3+ enemy heroes are at the tower and fewer of ours, which is every group TP, so such a
--                bot would be counted and then stay. Keep the two numbers in step.
-- The numbers are choices, not game data.
DefendLaneRules.TP_GROUP_MIN_HP = 0.75
DefendLaneRules.TP_GROUP_RETREAT_DESIRE = 0.5
--   s = { hp, retreatDesire (nil: none fresh), baseRim (the rim the base assignment gives the bot; nil: none) }
-- Returns nil when the bot may be counted, else why not: "base-assign", "retreat" or "low-hp".
function DefendLaneRules.DefendTpFit(s)
	if s.baseRim ~= nil then
		return "base-assign"
	end
	if (s.retreatDesire or 0) >= DefendLaneRules.TP_GROUP_RETREAT_DESIRE then
		return "retreat"
	end
	if (s.hp or 1) < DefendLaneRules.TP_GROUP_MIN_HP then
		return "low-hp"
	end
	return nil
end
-- A group release does not lift the hold of a bot left out for one of these reasons (game 037: no lone TP into 3+).
-- The TP rule refuses its own defend TP away from a threatened base (DefendTpBlock "away-from-base"), but its fountain
-- TP out does not ask: Bloodseeker at t=1498-1499. The game 037 release (2 of ours there or teleporting there) still
-- lets such a bot go. The other reasons (busy, recent, no-tp, enemy-tower, enemy-near, near-spot) are let go as before:
-- the TP rule sends none of them.
DefendLaneRules.TP_GROUP_KEEP_HELD = {
	["base-assign"] = true,
	retreat = true,
	["low-hp"] = true,
	["away-from-base"] = true,
}
-- A bot released this long with its TP still ready gets one [SHy-TP] defend-tp miss line: the TP rule refused it for a
-- reason the gates do not mirror (game 242 left Techies' unexplained). Asked up to TP_GROUP_MISS_UNTIL after the group
-- release, also while the release reads "there" (the others teleporting). Choices.
DefendLaneRules.TP_GROUP_MISS_AFTER = 2
DefendLaneRules.TP_GROUP_MISS_UNTIL = 6
-- The TP rule's lane test (ability_item_usage_generic.lua, item_tpscroll's defend branch): it picks a defend TP spot only
-- for a bot more than tpDistance from the lane's path, or before the first fifth of our lane front's amount. Printed on
-- the miss line, not a gate: in a build with #388 a forecast-sent bot near the path TPs anyway (game 212 t=2921).
--   pathDist, amount  GetAmountAlongLane(lane, bot location); frontAmount  GetLaneFrontAmount(team, lane, false)
function DefendLaneRules.DefendTpOffPath(pathDist, amount, frontAmount, tpDistance)
	return (pathDist or 0) > (tpDistance or 0) or (amount or 0) < (frontAmount or 0) / 5
end

-- The lane Valve's GetDefendLaneDesire (already times the tier weight) would commit to.
--   desires  { [lane] = score } for lanes over 0.1
--   dists    { [lane] = distance }, closer wins a tie (nil: no tie break)
-- Returns the lane, or nil when fewer than two lanes qualify (the commit gate does not run).
function DefendLaneRules.ValvePriority(desires, dists)
	local best, bestScore, bestDist, n = nil, -math.huge, math.huge, 0
	for lane, score in pairs(desires or {}) do
		n = n + 1
		local dist = dists ~= nil and dists[lane] or 0
		if best == nil or score > bestScore or (score == bestScore and dist < bestDist) then
			best, bestScore, bestDist = lane, score, dist
		end
	end
	if n < 2 then
		return nil
	end
	return best
end

-- T1 / T2 lane defence while our wave is not winning (#462). Game 177, 11:40: Mars and Lion defended our top T1 by
-- attacking any enemy creep within TOWER_RADIUS (1600) of it, about 900 past its attack range, and walked out into an
-- 8-creep wave; Mars went from 62% to 24% HP in 4 s and TP'd out, and the tower fell anyway (maintainer: "in fact mars
-- and lion went forward in front of t1, not inside the tower attack range"). With an even or losing wave a defender
-- attacks only units the tower also reaches and otherwise waits behind the tower, so the tower tanks the wave and the
-- wave comes to us. A winning wave keeps the old reach.
--   TOWER_ATTACK_RANGE  7.42 npc_units.txt: tower AttackRange 700 (taken from the tower's centre; the real reach adds
--                       both hull radii, so this errs on the safe side)
--   WAVE_COUNT_RADIUS   creeps this close to the tower count for the wave there: a choice
--   WAVE_HOLD_BACK      the hold spot, this far behind the tower toward our fountain: a choice
DefendLaneRules.TOWER_ATTACK_RANGE = 700
DefendLaneRules.WAVE_COUNT_RADIUS = 1200
DefendLaneRules.WAVE_HOLD_BACK = 300

-- Whether our wave at the tower is not winning: enemy creeps there and at least as many as ours (ours / theirs: the
-- lane creeps of each side within WAVE_COUNT_RADIUS). No enemy creep: nothing to hold against.
function DefendLaneRules.WaveNotWinning(ours, theirs)
	theirs = theirs or 0
	return theirs >= 1 and theirs >= (ours or 0)
end

-- Whether a unit at this distance from our tower may be attacked while our wave is not winning (the tower reaches it).
function DefendLaneRules.InTowerReach(distToTower)
	return distToTower ~= nil and distToTower <= DefendLaneRules.TOWER_ATTACK_RANGE
end

-- The commit gate (other-lane / committed-other) in front of the base-lane gate (#295, game 092).
-- Valve's desire times the tier weight picked one lane and zeroed the others, and a 5s commit kept that choice.
-- That ran before the base-lane gate, so the assigned base lane read 0 too: 43:41, full-HP Clinkz had
-- top=0.00(base-other-lane) mid=0.00(other-lane) bot=0.00(committed-other) with 4 heroes at the Ancient.
--   lane           the lane being scored
--   assignedLane   this bot's assigned base lane (nil: none). A "base" rim is already a mode lane.
--   desires, dists as ValvePriority
--   commitLane     the lane already committed (0 or nil: none)
--   commitActive   the commit has not expired
--   basePriority   true when the base is the defence (2+ heroes at the Ancient, or the base floor is on)
--   takeCommit     this lane is a deeper tier with enemies, so it may replace the commit
-- Returns the zero reason ("other-lane" | "committed-other") or nil, the lane to commit to (nil: leave it),
-- and whether the gate ran (false: fewer than two Valve lanes, the caller may clear an expired commit).
function DefendLaneRules.CommitZero(
	lane,
	assignedLane,
	desires,
	dists,
	commitLane,
	commitActive,
	basePriority,
	takeCommit
)
	local priority = DefendLaneRules.ValvePriority(desires, dists)
	if priority == nil then
		return nil, nil, false
	end
	if assignedLane ~= nil then
		if lane == assignedLane then
			return nil, assignedLane, true
		end
		return "other-lane", assignedLane, true
	end
	if basePriority then
		return nil, nil, true
	end
	if commitActive and commitLane ~= nil and commitLane ~= 0 and lane ~= commitLane then
		if takeCommit then
			return nil, lane, true
		end
		return "committed-other", nil, true
	end
	if lane ~= priority then
		return "other-lane", priority, true
	end
	return nil, priority, true
end

return DefendLaneRules
