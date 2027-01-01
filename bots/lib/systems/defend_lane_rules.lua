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
-- The defend mode lane of a bot on the "base" rim (#294, live game on 1c4f294, 56:00-56:25). Dire's Huskar held the
-- base rim alone in defend_tower_top (his mode when he got the rim) while the siege group at the Ancient had come up
-- the bottom lane: `base-lane-conflict own=bot(fallback) assigned=top fixed=top`, `base-desire lane=bot rim=base
-- desire=0.85->0.00 why=base-assigned-other was=hg-creeps-big`, and top raised to 0.70 instead. The lane is the one
-- whose creeps are at the Ancient / the T4s (weights: the base rim's creeps by the lane they came up, a siege or mega
-- creep BASE_BIG_CREEP_WEIGHT, a choice); on a tie the bot's current lane. With no creeps there: the current lane, else
-- the first base lane (as before).
--   weights  { [lane] = weight } (nil: none)
--   current  the bot's current defend lane (nil: not defending)
--   isBase   { [lane] = true } the lanes down to their T3 or deeper
--   lanes    the lane ids in order (ties between other lanes go to the first)
-- Returns the lane (nil: no base lane) and why: "creeps-at-ancient" (the creeps chose a lane other than the current
-- one), "current", "first".
DefendLaneRules.BASE_BIG_CREEP_WEIGHT = 3
function DefendLaneRules.BaseRimLane(weights, current, isBase, lanes)
	weights, isBase = weights or {}, isBase or {}
	local best, bestWeight = nil, 0
	for _, lane in ipairs(lanes or {}) do
		local w = weights[lane] or 0
		if isBase[lane] and w > bestWeight then
			best, bestWeight = lane, w
		end
	end
	local onCurrent = current ~= nil and isBase[current]
	if best ~= nil and not (onCurrent and (weights[current] or 0) >= bestWeight) then
		return best, "creeps-at-ancient"
	end
	if onCurrent then
		return current, "current"
	end
	for _, lane in ipairs(lanes or {}) do
		if isBase[lane] then
			return lane, "first"
		end
	end
	return nil, "first"
end
-- Which enemy creep at our Ancient the base rim hits (#294, same game, 56:00-56:25): only creeps hitting the Ancient or
-- within BASE_CREEP_REACH of it counted, so with the rest of the wave on the T4s, 900-1400 out, Huskar's step went
-- `ancient-creeps ... order=attack` -> `ancient-heroes ... wave=0 heroes=0 order=move toSpot=600-850` every ~5s and
-- walked him back to the home spot. A creep hitting one of our units (a T4, a hero, a creep) within the base counts too.
-- Returns the score bonus (a creep on the Ancient first, then one on our units) or nil (not a target).
DefendLaneRules.BASE_CREEP_REACH = 900
function DefendLaneRules.BaseCreepBonus(onAncient, onOurs, ancientDist)
	if onAncient then
		return 100000
	end
	if onOurs then
		return 50000
	end
	if ancientDist ~= nil and ancientDist <= DefendLaneRules.BASE_CREEP_REACH then
		return 0
	end
	return nil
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

-- Siege heroes within radius of the walk a-b. A hero at the end point (within GROUP_UP_END_RADIUS) does not count:
-- every route ends there, so going round would not help. Nor does one past the end point (within radius of it, on the
-- far side): the walk stops before it. Until #294 game 122 every hero within radius of the end was skipped; with the
-- group-up point at the T4s, siege heroes at a mid T3 / barracks ~1080 from it were skipped on a walk in through them.
-- GROUP_UP_END_RADIUS is a choice.
DefendLaneRules.GROUP_UP_END_RADIUS = 600
local function Blockers(a, b, blockers, radius)
	local n = 0
	local dx, dy = b.x - a.x, b.y - a.y
	local lengthSq = dx * dx + dy * dy
	for _, p in ipairs(blockers or {}) do
		local toEnd = math.sqrt((p.x - b.x) ^ 2 + (p.y - b.y) ^ 2)
		local past = lengthSq > 0 and ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq >= 1
		local atEnd = toEnd <= DefendLaneRules.GROUP_UP_END_RADIUS or (past and toEnd <= radius)
		if not atEnd and DefendLaneRules.SegmentDistance(a, b, p) <= radius then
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

-- The rim's wave reaches further out while one of our heroes fights that lane's creeps (#294, game 122 39:42-39:55:
-- Huskar met the mega wave ~1200 out from the top rim and fought it alone, his creeps ~1600-1750 from the rim, while
-- Templar Assassin, Lone Druid and the bear stood on the rim spot with `hg-spot wave=0`: only creeps within
-- RIM_STEP_DOWN of the rim counted). Map-scale choices, not game data:
--   RIM_STEP_DOWN      how far out from the rim a defender walks to meet a wave (the ramp below the T3, not the T2 area)
--   ALLY_FIGHT_RADIUS  a creep of the rim's lane this close to the rim that fights one of our heroes (its attack target
--                      is our hero, or our hero attacks it) widens the rim's wave to this radius
--   ALLY_FIGHT_HOLD    seconds the wider radius stays after the last such creep was seen (attack targets drop between
--                      swings and casts)
DefendLaneRules.RIM_STEP_DOWN = 1600
DefendLaneRules.ALLY_FIGHT_RADIUS = 2000
DefendLaneRules.ALLY_FIGHT_HOLD = 2
-- Is a creep rimDist from the rim in the band where a fight with our hero widens the wave (beyond the step-down, within
-- ALLY_FIGHT_RADIUS)? Only those are checked for a fight: inside the step-down the creep counts anyway.
function DefendLaneRules.InAllyFightBand(rimDist)
	return rimDist ~= nil and rimDist > DefendLaneRules.RIM_STEP_DOWN and rimDist <= DefendLaneRules.ALLY_FIGHT_RADIUS
end
-- The radius within which a creep of the rim's lane is the rim's wave.
--   engagedNow     a creep in the fight band fights one of our heroes this think
--   lastEngagedAt  when this bot last saw that for this rim (nil: never); now: game time
-- Returns ALLY_FIGHT_RADIUS and true while widened, else RIM_STEP_DOWN and false.
function DefendLaneRules.RimWaveRadius(engagedNow, lastEngagedAt, now)
	if engagedNow or (lastEngagedAt ~= nil and now - lastEngagedAt < DefendLaneRules.ALLY_FIGHT_HOLD) then
		return DefendLaneRules.ALLY_FIGHT_RADIUS, true
	end
	return DefendLaneRules.RIM_STEP_DOWN, false
end
-- Is a creep the rim's wave? isBase: a base creep (counted for a bot without a rim of its own), rimDist: its distance to
-- the rim, radius: RimWaveRadius's answer. The second value is true when only the widened radius counts it (the bot's
-- step then logs why=ally-fighting).
function DefendLaneRules.InRimWave(isBase, rimDist, radius)
	if isBase then
		return true, false
	end
	if rimDist == nil or rimDist > radius then
		return false, false
	end
	return true, rimDist > DefendLaneRules.RIM_STEP_DOWN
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
-- Early start latch (#165, game 138). Walking to the rim lowers myEta, so StartEarly turned false again, the push mode
-- walked the bot back out and it turned true again: Keeper at 48:46-49:01 read waveEta 16-17 against myEta 12-16
-- (start threshold 13-14) and flipped every ~0.5 s between defend top 0.92 and push mid 0.58 (15 mode changes); the
-- same at 49:14-49:17 (waveEta 10, myEta 7-8), and Bex at 48:28-48:39. Once a bot starts for an early rim it keeps
-- going while it keeps reading that rim's early wave. The latch ends when the bot has not read that rim for
-- EARLY_LATCH_GAP s: the wave arrived (the rim is no longer "early"), the rim cleared, or the bot got another lane.
-- EARLY_LATCH_GAP is a choice (a bot reads its rim every think).
--   latch    the state returned by the last call (nil: none)
--   rimLane  the early rim's lane; waveEta / myEta as in StartEarly; now the game time
-- Returns start, held (only the latch kept it: StartEarly alone says not yet) and the latch to keep (nil: none).
DefendLaneRules.EARLY_LATCH_GAP = 2
function DefendLaneRules.StartEarlyLatched(latch, rimLane, waveEta, myEta, now)
	local live = latch ~= nil
		and latch.lane == rimLane
		and latch.seen ~= nil
		and now - latch.seen <= DefendLaneRules.EARLY_LATCH_GAP
	local start = DefendLaneRules.StartEarly(waveEta, myEta)
	if not start and not live then
		return false, false, nil
	end
	if not live then
		latch = { lane = rimLane, since = now }
	end
	latch.seen = now
	return true, not start, latch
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
-- The hold also has count (its heroes with a group about to reach it) and over (PickHeroRim).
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
		local hold = {
			lane = heroRim.lane,
			at = heldAt,
			heroes = heroRim.atRim or heroRim.heroes or 0,
			count = heroRim.heroes or 0,
			over = heroRim.over,
		}
		return assign, count, {}, hold, why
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

-- Enemy heroes walking up a lane behind their wave (#294, game 122): `rim.heroes` counts only heroes seen in the last
-- 5s within 1600 of the rim, so a group behind its wave read 0 and one bot was sent alone. Keeper of the Light at the
-- bot rim (t=923-938: the Radiant five had just taken the bot T2 at ~6300,-400, dead vs 3), Huskar at the top rim
-- (t=2009-2018: the aegis push walking up the top lane from ~1300,5700), Templar Assassin at the bot rim
-- (t=2311-2322, the five on the bot lane). A hero counts for a lane rim when its last sighting (GetHeroLastSeenInfo
-- gives only the latest one, so "seen lately" and "missing, last seen there" are one test) is within
-- RIM_HEROES_SECONDS and within RIM_PATH_RADIUS of the lane from the rim to its enemy lane front, continued
-- RIM_BEHIND_FRONT past the front (the heroes walk behind their creeps). Map-scale choices, not game data:
-- 15s is about the walk from a fallen T2 to the T3 rim (~4000 at ~300 move speed).
DefendLaneRules.RIM_HEROES_SECONDS = 15
DefendLaneRules.RIM_PATH_RADIUS = 1600
DefendLaneRules.RIM_BEHIND_FRONT = 2500
-- With this many on the way the rim needs everyone, and a bot that would be there alone holds at the T4s instead.
DefendLaneRules.RIM_GROUP_HEROES = 3
--   seen   list of { x, y, age } (the enemy heroes' last sightings, alive heroes only)
--   front  the lane's enemy front ({ x, y }; nil: only the rim itself counts)
--   rim    the rim spot ({ x, y })
-- Returns the number of heroes on the way, and the seconds the nearest of them needs to reach the rim (nil: none).
-- That ETA (#294, live game on 7132d75, 57:27): the straight distance from its last sighting at HERO_SPEED, less the
-- sighting's age (it may have walked on since; at least 0). t=3436 `lane=mid ... heroesSeen=4 nextEta=25 lone=hold`
-- sent bex, huskar and templar_assassin to the Ancient while Lina and Muerta stood at the north outpost (~2700,-1220,
-- ~5400 from the mid rim: ~18s). Game 122 t=932 (the five seen 9-11s before at the fallen bottom T2, 3350-3860 from
-- the bottom rim) reads ~0s. HERO_SPEED is a choice (about a hero's move speed; unverified for every hero).
DefendLaneRules.HERO_SPEED = 300
function DefendLaneRules.RimHeroesOnWay(seen, front, rim)
	local far = rim
	if front ~= nil then
		local dx, dy = front.x - rim.x, front.y - rim.y
		local length = math.sqrt(dx * dx + dy * dy)
		if length > 0 then
			local scale = (length + DefendLaneRules.RIM_BEHIND_FRONT) / length
			far = { x = rim.x + dx * scale, y = rim.y + dy * scale }
		else
			far = front
		end
	end
	local n, eta = 0, nil
	for _, s in ipairs(seen or {}) do
		if
			(s.age or math.huge) <= DefendLaneRules.RIM_HEROES_SECONDS
			and DefendLaneRules.SegmentDistance(rim, far, s) <= DefendLaneRules.RIM_PATH_RADIUS
		then
			n = n + 1
			local dx, dy = s.x - rim.x, s.y - rim.y
			local secs = math.max(0, math.sqrt(dx * dx + dy * dy) / DefendLaneRules.HERO_SPEED - (s.age or 0))
			if eta == nil or secs < eta then
				eta = secs
			end
		end
	end
	return n, eta
end
-- The heroes on the way count for the group rules (RimNeedWithHeroes, PoolGroupRims, LoneRimHold) only when the nearest
-- reaches the rim within LONE_HOLD_HERO_ETA seconds (#294, live game on 7132d75, 57:27: far sightings must not pull
-- every bot to the Ancient). A choice: the walk from the rim to the T4s and back. heroEta nil (not given) counts as near.
DefendLaneRules.LONE_HOLD_HERO_ETA = 10
local function HeroesNear(heroEta)
	return heroEta == nil or heroEta <= DefendLaneRules.LONE_HOLD_HERO_ETA
end
-- A lane rim RIM_GROUP_HEROES or more enemy heroes walk to, the nearest within LONE_HOLD_HERO_ETA.
local function HeroGroupRim(rim)
	return rim.lane ~= "base" and (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES and HeroesNear(rim.heroEta)
end
-- Defenders a lane rim needs with heroes on the way: everyone when RIM_GROUP_HEROES or more come within
-- LONE_HOLD_HERO_ETA (the rim is threatened at all), else RimNeed's count.
function DefendLaneRules.RimNeedWithHeroes(why, need, heroesOnWay, heroEta)
	if why ~= nil and (heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES and HeroesNear(heroEta) then
		return 5
	end
	return need
end
-- The rim's wave is lane creeps only (#294, live game 213, 39:25): `hg-step step=hg-wave ... wave=1 heroes=0
-- order=attack target=warlock_minor_imp` walked Bloodseeker, Primal Beast and Techies down off the top high ground to
-- Warlock's imp while four enemy heroes walked up behind it (`base-assign lane=top ... heroesSeen=4 heroEta=8`); dead at
-- 39:29. The enemy creep list also holds summons (imps, treants, wolves, spiderlings). Lane creeps are
-- npc_dota_creep_goodguys_* / npc_dota_creep_badguys_* and the siege npc_dota_goodguys_siege / npc_dota_badguys_siege
-- (the names bots/lib/systems/wave_watch.lua and lane_pull.lua already read).
function DefendLaneRules.IsLaneCreepName(name)
	if type(name) ~= "string" then
		return false
	end
	return string.find(name, "creep_goodguys", 1, true) ~= nil
		or string.find(name, "creep_badguys", 1, true) ~= nil
		or string.find(name, "goodguys_siege", 1, true) ~= nil
		or string.find(name, "badguys_siege", 1, true) ~= nil
end
-- A rim's bots step down to a wave creep (hg-near / hg-wave) only when the enemy heroes with that wave are fewer than
-- the bots there (#294, live game 213, 39:25; plan: "do not step down to a wave when enemy heroes seen on that lane
-- stand with it and we are not more"). The heroes: the larger of those seen (last 5s) within RIM_WAVE_HEROES_RADIUS of
-- the wave creep and the rim's heroes on the way up its lane path (RimHeroesOnWay, its heroEta within
-- LONE_HOLD_HERO_ETA). A count, not Fu.WeAreStronger: with the heroes in the fog the strength read is blind (game 213
-- 39:04 `lane-initiate ... power=blind`). A creep within RIM_ON_RIM of the rim is not a step down (the bot hits it from
-- the rim, by the tower). Map-scale choices, not game data: 1600 the rim's own hero radius; 700 about a tower's reach.
DefendLaneRules.RIM_WAVE_HEROES_RADIUS = 1600
DefendLaneRules.RIM_ON_RIM = 700
--   s.rimDist       the wave creep's distance to the rim (nil: a base creep or the zone: no step down)
--   s.heroesByWave  enemy heroes seen within RIM_WAVE_HEROES_RADIUS of that creep
--   s.heroesOnWay   the rim's heroes on the way (base-assign heroesSeen; nil: no rim read)
--   s.heroEta       the nearest of them, seconds (nil: counts as near)
--   s.allies        our heroes at the rim (this bot only when it is there itself: RimStepAllies)
--   s.hold          the last outnumbered read { heroes, at } (nil: none), s.now
-- The last outnumbered read's heroes still count for RIM_WAVE_HOLD seconds (#294 item 44, game 245 t=2011-2013: Io and
-- Techies, ~4000 from the top rim, read heroes=4 allies=4, two seconds later fewer heroes were in sight and both walked
-- to the wave; dead at 2020). More of ours at the rim than that count still steps down at once. 5s is a choice.
-- Returns true when the bot may step down, the enemy heroes it counted, and true when only the held count stops it.
DefendLaneRules.RIM_WAVE_HOLD = 5
function DefendLaneRules.RimWaveStepDown(s)
	if s.rimDist == nil or s.rimDist <= DefendLaneRules.RIM_ON_RIM then
		return true, 0, false
	end
	local allies = s.allies or 1
	local onWay = HeroesNear(s.heroEta) and (s.heroesOnWay or 0) or 0
	local heroes = math.max(s.heroesByWave or 0, onWay)
	if heroes > 0 and allies <= heroes then
		return false, heroes, false
	end
	local hold = s.hold
	if
		hold ~= nil
		and s.now ~= nil
		and s.now >= hold.at
		and s.now - hold.at < DefendLaneRules.RIM_WAVE_HOLD
		and allies <= hold.heroes
	then
		return false, hold.heroes, true
	end
	return true, heroes, false
end
-- Our heroes at the rim for RimWaveStepDown. withBot: the count that always holds this bot; botRimDist: its distance to
-- the rim; radius: the one the other allies are counted in. A bot further out (still on its way) is not one of them
-- (game 245: Io ~4300 out).
function DefendLaneRules.RimStepAllies(withBot, botRimDist, radius)
	return botRimDist > radius and withBot - 1 or withBot
end
-- hg-fight's leash (#294 item 44, night 12-23 fix; a behaviour choice, low-medium confidence). Game 242: 7 deaths came
-- within 10s of `hg-wave-skip why=heroes-behind`. t=1768 the skip read heroes=5 allies=5; Bloodseeker's hg-fight (one
-- hero at the rim, five of ours: HighGroundStep's count) chased a hero 822 away (`hg-step step=hg-fight order=attack
-- target=hero dist=822`) and he died at 1770. hg-fight counted only the heroes at the rim, not those coming up the lane.
-- The enemy heroes: the larger of those at the rim and the rim's heroes on the way (RimHeroesOnWay, heroEta within
-- LONE_HOLD_HERO_ETA, as RimWaveStepDown). Unless our heroes at the rim outnumber them by HG_FIGHT_FREE_MARGIN, a bot
-- hits only a hero within HG_FIGHT_LEASH of the rim, and walks back to it once more than HG_FIGHT_LEASH +
-- HG_FIGHT_LEASH_SLACK out. Choices, not game data: 500 is about how far in front of the rim a standing T3 still hits
-- (the rim is 250 behind it, AttackRange 700; see RIM_CLEAR_RADIUS), the slack keeps one step out from flipping.
DefendLaneRules.HG_FIGHT_LEASH = 500
DefendLaneRules.HG_FIGHT_LEASH_SLACK = 300
DefendLaneRules.HG_FIGHT_FREE_MARGIN = 2
--   s { allies = our heroes at the rim (the bot counted), heroesAtRim, heroesOnWay, heroEta, targetRimDist = the hero
--     it would hit, distance to the rim (nil: none in reach), botRimDist }
-- Returns the act ("attack": the target is inside the leash; "back": walk back to the rim; "hold": attack-move on the
-- rim; nil: no leash, as before) and the enemy heroes it counted.
function DefendLaneRules.HgFightLeash(s)
	local onWay = HeroesNear(s.heroEta) and (s.heroesOnWay or 0) or 0
	local enemies = math.max(s.heroesAtRim or 0, onWay)
	if (s.allies or 1) >= enemies + DefendLaneRules.HG_FIGHT_FREE_MARGIN then
		return nil, enemies
	end
	if s.targetRimDist ~= nil and s.targetRimDist <= DefendLaneRules.HG_FIGHT_LEASH then
		return "attack", enemies
	end
	if (s.botRimDist or 0) > DefendLaneRules.HG_FIGHT_LEASH + DefendLaneRules.HG_FIGHT_LEASH_SLACK then
		return "back", enemies
	end
	return "hold", enemies
end
-- The rim's wave out to the base-assign read while no enemy hero can be near (#294, game 231 32:52-33:13, maintainer:
-- "io and primal beast do not clear creep wave in front of mid t3"). Primal Beast, then Io too, stood on the mid rim
-- behind the standing T3 with `hg-step step=hg-spot ... wave=0`, while the rim read `base-assign lane=mid wave=11 atRim=0
-- ... nextEta=5..8 need=2` (the wave 1600-2600 out, fighting our creeps) and all five enemy heroes were seen on the top
-- lane. Only lane creeps within RIM_STEP_DOWN of the rim were the step's wave. "The T3's attack range + 500 in front of
-- it" would not have reached that wave: a T3 hits 700 out (scripts/npc/npc_units.txt, npc_dota_goodguys_tower3_mid
-- AttackRange 700), so 1200 from the T3 is about 1450 from the rim, inside RIM_STEP_DOWN already. With no enemy hero
-- able to be near, the rim's wave is every lane creep within RIM_CLEAR_RADIUS: HIGH_GROUND_RADIUS, the radius the rim's
-- base-assign wave count and need come from. Map-scale choices, not game data:
--   RIM_CLEAR_RADIUS         the rim's wave reach while no enemy hero can be near
--   RIM_CLEAR_HEROES_RADIUS  an enemy hero this close to the rim keeps the step-down limit (the clear radius plus the
--                            radius of heroes counted by a wave creep, RIM_WAVE_HEROES_RADIUS)
DefendLaneRules.RIM_CLEAR_RADIUS = DefendLaneRules.HIGH_GROUND_RADIUS
DefendLaneRules.RIM_CLEAR_HEROES_RADIUS = DefendLaneRules.HIGH_GROUND_RADIUS + DefendLaneRules.RIM_WAVE_HEROES_RADIUS
-- The enemy heroes that may be near a rim. A sighting counts by its distance less the walk the hero may have made since
-- (HERO_SPEED per second of its age): a fresh one by where he stands, one in the fog for long almost always (a hero in
-- the fog for 20s may be anywhere within 6000 of his last sighting). An alive hero with no sighting at all counts too.
--   seen   list of { x, y, age } (the alive enemy heroes' last sightings; nil age: unknown, counts as near)
--   rim    the rim spot ({ x, y })
--   alive  the alive enemy heroes (nil: #seen)
--   ahead  seconds more of walk to count (nil: 0); RimClearRead turns the clear on with CLEAR_ON_AHEAD
-- Returns the count (0: the rim's wave reaches RIM_CLEAR_RADIUS).
function DefendLaneRules.RimClearHeroes(seen, rim, alive, ahead)
	local near, count = 0, 0
	for _, s in ipairs(seen or {}) do
		count = count + 1
		local dx, dy = s.x - rim.x, s.y - rim.y
		local age = s.age ~= nil and math.max(0, s.age) + (ahead or 0) or math.huge
		if
			math.sqrt(dx * dx + dy * dy) - DefendLaneRules.HERO_SPEED * age <= DefendLaneRules.RIM_CLEAR_HEROES_RADIUS
		then
			near = near + 1
		end
	end
	return near + math.max(0, (alive or count) - count)
end
-- The clear read with a margin to turn on (#294 item 50, games 276-283). The clear went off, on and off again within
-- 10s: game 278 t=3138-3147, four Dire bots `hg-spot clear=off clearHeroes=2`, `hg-wave why=wave-out` at 3142,
-- `hg-spot clear=off clearHeroes=2` at 3147 (a walk of ~1700 out and back); game 282 t=3072-3082 and game 283
-- t=2673-2678, Techies the same. The likely cause (the log has no sightings): a hero seen just past
-- RIM_CLEAR_HEROES_RADIUS counts as far, and a few seconds in the fog he may be near again. Off, the
-- clear turns on only when no hero could be near within CLEAR_ON_AHEAD more seconds; on, it stays on while no hero
-- can be near now (as before). CLEAR_ON_AHEAD is a choice: the walk to a wave at RIM_CLEAR_RADIUS is ~9s (2600 at
-- HERO_SPEED), but more than ~4.5s would keep game 231's clear off (the five on the top lane 6500-7400 from the mid rim,
-- seen 0-3s before), the case the clear was made for. So only the shortest clears are not started; `[SHy-DEFEND]
-- rim-clear act=on|held|off lastFor=` measures the rest.
DefendLaneRules.CLEAR_ON_AHEAD = 4
--   wasOn  the clear was on at this rim on the last read
-- Returns RimClearHeroes' count (0: clear on).
function DefendLaneRules.RimClearRead(seen, rim, alive, wasOn)
	return DefendLaneRules.RimClearHeroes(seen, rim, alive, (not wasOn) and DefendLaneRules.CLEAR_ON_AHEAD or 0)
end
-- Why the clear read is off (the rim-clear line's why=, #294 items 50 / 81): "fresh" a hero seen within CLEAR_FRESH
-- seconds may be near, "recent" one seen within CLEAR_ON_AHEAD seconds (a new sighting that reached the read a think or
-- two late: aging alone can't turn a clear off this soon, it turned on with CLEAR_ON_AHEAD seconds of walk to spare),
-- "aged" only fog sightings that have grown near (seen longer ago), "unseen" only an alive hero with no sighting, nil
-- when it is on. ahead as RimClearHeroes. CLEAR_FRESH is a choice (about a think's sighting lag).
-- Also returns the youngest sighting that keeps it off: its age and its distance to the rim (nil: none).
DefendLaneRules.CLEAR_FRESH = 1
function DefendLaneRules.RimClearWhy(seen, rim, alive, ahead)
	local best, count = nil, 0
	for _, s in ipairs(seen or {}) do
		count = count + 1
		if DefendLaneRules.RimClearHeroes({ s }, rim, 1, ahead) > 0 then
			local age = s.age or math.huge
			if best == nil or age < (best.age or math.huge) then
				best = s
			end
		end
	end
	if best ~= nil then
		local dx, dy = best.x - rim.x, best.y - rim.y
		local dist = math.sqrt(dx * dx + dy * dy)
		local age = best.age
		if age ~= nil and age <= DefendLaneRules.CLEAR_FRESH then
			return "fresh", age, dist
		end
		if age ~= nil and age <= DefendLaneRules.CLEAR_ON_AHEAD then
			return "recent", age, dist
		end
		return "aged", age, dist
	end
	if (alive or count) > count then
		return "unseen", nil, nil
	end
	return nil, nil, nil
end
-- A hero's sighting for the rim reads (#294 item 81, headless game 287). The engine keeps a dead hero's last sighting:
-- where he died, and its age grows while he is dead. After his respawn that sighting is ~respawn-time old, so
-- RimClearHeroes (distance less HERO_SPEED x age) counted him near every rim: t=3235, 3946 (x3, all Dire rims) and
-- 4141 (x3) `rim-clear act=off was=on lastFor=2..3 why=aged`, each 0-2s after a Radiant respawn (`[SHy-FIGHT] t=3234
-- radiant own-respawn techies ... api=70`, Wisp 3946, Techies 4140). A sighting older than the respawn is his fountain
-- instead, aged from the respawn (as DangerMap's Rules.EnemyPosition), until he is seen again. A death of at most
-- RESPAWN_MIN_DEAD seconds keeps the sighting: an Aegis (5s, scripts/npc/items.txt item_aegis reincarnate_time 5.0) or
-- Wraith King's Reincarnation (3s, npc_dota_hero_skeleton_king.txt reincarnate_time 3) brings him back where he fell
-- (KillWindow already holds those as alive when it knows of them; this covers an unseen Aegis). The 6 is that 5s plus
-- a think's lag, a choice.
--   seen          { x, y } the engine's last sighting
--   sinceSeen     its age in seconds (nil: unknown)
--   respawnedAgo  seconds since his last respawn (nil: none known)
--   deadFor       how long that death lasted (nil: unknown, taken as a respawn)
--   fountain      his team's fountain ({ x, y })
-- Returns { x, y, age, respawn = true when moved to the fountain }.
DefendLaneRules.RESPAWN_MIN_DEAD = 6
function DefendLaneRules.RimSighting(seen, sinceSeen, respawnedAgo, deadFor, fountain)
	if
		respawnedAgo ~= nil
		and respawnedAgo >= 0
		and sinceSeen ~= nil
		and sinceSeen > respawnedAgo
		and (deadFor == nil or deadFor > DefendLaneRules.RESPAWN_MIN_DEAD)
		and fountain ~= nil
	then
		return { x = fountain.x, y = fountain.y, age = respawnedAgo, respawn = true }
	end
	return { x = seen.x, y = seen.y, age = sinceSeen }
end
-- The rim's wave radius: radius (RimWaveRadius's answer), or RIM_CLEAR_RADIUS while clearHeroes (RimClearHeroes) is 0.
-- nil (no rim read: the base rim, the zone, a lane not on our high ground) keeps radius. Every high-ground lane has a
-- rim read, assigned bot or not. Returns the radius and true when the clear radius is on.
function DefendLaneRules.RimClearRadius(radius, clearHeroes)
	if clearHeroes == nil or clearHeroes > 0 then
		return radius, false
	end
	return math.max(radius, DefendLaneRules.RIM_CLEAR_RADIUS), true
end
-- Why a bot walks to a wave creep rimDist out from its rim: nil inside the step-down (the rim's own wave),
-- "ally-fighting" when an ally's fight widened the wave (allyWide, RimWaveRadius) and the creep is within that band,
-- "wave-out" when only the clear radius counts it (clearOn, RimClearRadius), else nil.
function DefendLaneRules.RimOutWhy(rimDist, allyWide, clearOn)
	if rimDist == nil or rimDist <= DefendLaneRules.RIM_STEP_DOWN then
		return nil
	end
	if allyWide and rimDist <= DefendLaneRules.ALLY_FIGHT_RADIUS then
		return "ally-fighting"
	end
	if clearOn then
		return "wave-out"
	end
	return nil
end
-- Bots a rim keeps from the last second, before AssignRims (#294, live game on 77ed2d5, 40:55, maintainer: "dire bots
-- still idle behind ancient when mid tower is under attack"). AssignRims keeps a bot on its rim while that rim is alive,
-- also after its threat is over (RimAlive's RELEASE_SECONDS) and beyond its need: t=2441-2442
-- `base-assign lane=base ... need=0 assigned=keeper_of_the_light,templar_assassin why=none` (one creep left at the
-- Ancient) while `lane=mid ... need=5 assigned=-` (8 creeps, 3 heroes on the way). When another rim needs more bots
-- than it keeps, a rim keeps only its need (the nearest of its bots; none when its need is 0) and the rest are free
-- for the others. With no unmet need elsewhere nothing changes (a cleared rim's bots still finish its wave).
--   rims      list of { lane, need, alive, heroesOnWay, heroEta }
--   bots      list of { id, dist = { [lane] = distance to that rim } }
--   previous  { [bot id] = lane } (AssignRims' previous)
--   sticky    { [bot id] = true } the bots StickyRims keeps (optional): freed only for a rim RIM_GROUP_HEROES or more
--             enemy heroes reach within LONE_HOLD_HERO_ETA (#294, live game on 7132d75, 57:27)
-- Returns the previous map to pass to AssignRims, how many bots are free this second (not kept by an alive rim), and
-- { [bot id] = true } for the sticky bots it freed.
function DefendLaneRules.FreeIdleRims(rims, bots, previous, sticky)
	previous = previous or {}
	local freedSticky = {}
	local byLane, keptOn = {}, {}
	for _, rim in ipairs(rims or {}) do
		byLane[rim.lane] = rim
		keptOn[rim.lane] = {}
	end
	for _, b in ipairs(bots or {}) do
		local rim = byLane[previous[b.id] or ""]
		if rim ~= nil and rim.alive then
			local list = keptOn[rim.lane]
			list[#list + 1] = b
		end
	end
	local unmet, heroUnmet = false, false
	for _, rim in ipairs(rims or {}) do
		if (rim.need or 0) > #keptOn[rim.lane] then
			unmet = true
			if HeroGroupRim(rim) then
				heroUnmet = true
			end
		end
	end
	local result = previous
	if unmet then
		result = {}
		for id, lane in pairs(previous) do
			result[id] = lane
		end
		for _, rim in ipairs(rims or {}) do
			local list = keptOn[rim.lane]
			local keep = math.max(0, rim.need or 0)
			if #list > keep then
				table.sort(list, function(a, b)
					return ((a.dist or {})[rim.lane] or math.huge) < ((b.dist or {})[rim.lane] or math.huge)
				end)
				for i = #list, keep + 1, -1 do
					local id = list[i].id
					local isSticky = sticky ~= nil and sticky[id]
					if heroUnmet or not isSticky then
						if isSticky then
							freedSticky[id] = true
						end
						result[id] = nil
						table.remove(list, i)
					end
				end
			end
		end
	end
	local kept = 0
	for _, list in pairs(keptOn) do
		kept = kept + #list
	end
	return result, #(bots or {}) - kept, freedSticky
end
-- Do these bots of a lane rim go in together (LoneRimHold's test)? RIM_GO_TOGETHER of them within RIM_PRESENT_REACH of
-- the rim or within AT_GROUP_POINT of the hold point (b.holdDist), or the two nearest arriving together (their
-- distances to the rim within RIM_ARRIVE_WINDOW).
local function RimGoesTogether(lane, members)
	local present, dists = 0, {}
	for _, b in ipairs(members) do
		local d = (b.dist or {})[lane] or math.huge
		dists[#dists + 1] = d
		if d <= DefendLaneRules.RIM_PRESENT_REACH or (b.holdDist or math.huge) <= DefendLaneRules.AT_GROUP_POINT then
			present = present + 1
		end
	end
	if present >= DefendLaneRules.RIM_GO_TOGETHER then
		return true
	end
	table.sort(dists)
	return #dists >= 2 and dists[2] < math.huge and dists[2] - dists[1] <= DefendLaneRules.RIM_ARRIVE_WINDOW
end
-- The bots of a lane rim RIM_GROUP_HEROES or more enemy heroes walk to go as one group, after AssignRims (#294, live game
-- on 77ed2d5, 40:55). AssignRims fills each rim nearest pair first, so a nearer creep rim can take the bots and leave the
-- hero rim one, whom LoneRimHold then holds: t=2443 `lane=mid ... need=5 assigned=- why=pushed heroesSeen=3 lone=hold
-- held=keeper_of_the_light` next to `lane=bot ... need=1 assigned=templar_assassin`. The hero rims, highest threat first
-- (wave at the rim + heroes on the way), take every unassigned bot up to their need, and when that is still fewer than
-- RIM_GO_TOGETHER, the bots of rims with fewer heroes on the way (not the base rim), nearest first, until the group has
-- RIM_GO_TOGETHER; when there are not that many, or they would not go in together (RimGoesTogether: they would only be
-- held), nothing is taken (a creep rim keeps its lone bot).
--   rims    list of { lane, why, need, enemyNear, heroesOnWay, heroEta }
--   assign  { [bot id] = lane } from AssignRims (changed in place)
--   count   { [lane] = assigned count } (changed in place)
--   bots    list of { id, dist = { [lane] = distance to that rim } }
--   sticky  { [bot id] = true } (optional, StickyRims): such a bot is taken off its creep rim only when the hero rim's
--           heroes arrive within MOVE_HERO_ETA (#294, live game on 7132d75, 57:27)
-- Only rims whose nearest hero is within LONE_HOLD_HERO_ETA count (HeroGroupRim).
--   keepLane  the hero rim of a hero pull (AssignRims' held lane; nil: no pull). Its bots are not taken (maintainer
--             decision 2026-12-24, "yes" to stopping it: game 242 t=2768 and t=2770, the pull put every Radiant bot on
--             the top rim, 2 heroes there, and this took two of them to the mid rim, 3 heroes walking up; the next
--             second the pull put them back. That made 4 of the 5 short flips of t=2764-2781.)
-- Returns { [lane] = list of the bot ids that go together } for each hero rim with RIM_GO_TOGETHER or more bots, and
-- the takes keepLane stopped: a list of { id, from = keepLane, to = the group rim } ([SHy-DEFEND] pool-skip).
function DefendLaneRules.PoolGroupRims(rims, assign, count, bots, sticky, keepLane)
	local group, byLane = {}, {}
	for _, rim in ipairs(rims or {}) do
		byLane[rim.lane] = rim
		if rim.why ~= nil and HeroGroupRim(rim) then
			group[#group + 1] = rim
		end
	end
	table.sort(group, function(a, b)
		return (a.enemyNear or 0) + (a.heroesOnWay or 0) > (b.enemyNear or 0) + (b.heroesOnWay or 0)
	end)
	local pooled, skipped = {}, {}
	for _, rim in ipairs(group) do
		local lane = rim.lane
		local function nearest(list)
			table.sort(list, function(a, b)
				return ((a.dist or {})[lane] or math.huge) < ((b.dist or {})[lane] or math.huge)
			end)
			return list
		end
		local function move(b)
			local from = assign[b.id]
			if from ~= nil then
				count[from] = (count[from] or 1) - 1
			end
			assign[b.id] = lane
			count[lane] = (count[lane] or 0) + 1
		end
		local unassigned = {}
		for _, b in ipairs(bots or {}) do
			if assign[b.id] == nil then
				unassigned[#unassigned + 1] = b
			end
		end
		for _, b in ipairs(nearest(unassigned)) do
			if (count[lane] or 0) >= (rim.need or 0) then
				break
			end
			move(b)
		end
		if (count[lane] or 0) < DefendLaneRules.RIM_GO_TOGETHER then
			local others, kept, all = {}, {}, {}
			local arriving = rim.heroEta == nil or rim.heroEta < DefendLaneRules.MOVE_HERO_ETA
			for _, b in ipairs(bots or {}) do
				local from = byLane[assign[b.id] or ""]
				if
					from ~= nil
					and from.lane ~= "base"
					and from.lane ~= lane
					and not HeroGroupRim(from)
					and (arriving or sticky == nil or not sticky[b.id])
				then
					all[#all + 1] = b
					if from.lane == keepLane then
						kept[#kept + 1] = b
					else
						others[#others + 1] = b
					end
				end
			end
			-- The bots it would take from these, nearest first, if the group then goes together (nil: none).
			local function pick(cands)
				local members, take = {}, {}
				for _, b in ipairs(bots or {}) do
					if assign[b.id] == lane then
						members[#members + 1] = b
					end
				end
				for _, b in ipairs(nearest(cands)) do
					if #members >= DefendLaneRules.RIM_GO_TOGETHER then
						break
					end
					members[#members + 1] = b
					take[#take + 1] = b
				end
				if #members >= DefendLaneRules.RIM_GO_TOGETHER and RimGoesTogether(lane, members) then
					return take
				end
				return nil
			end
			local take = pick(others)
			if take == nil and #kept > 0 then
				for _, b in ipairs(pick(all) or {}) do
					if assign[b.id] == keepLane then
						skipped[#skipped + 1] = { id = b.id, from = keepLane, to = lane }
					end
				end
			end
			for _, b in ipairs(take or {}) do
				move(b)
			end
		end
		if (count[lane] or 0) >= DefendLaneRules.RIM_GO_TOGETHER then
			local ids = {}
			for _, b in ipairs(bots or {}) do
				if assign[b.id] == lane then
					ids[#ids + 1] = b.id
				end
			end
			pooled[lane] = ids
		end
	end
	return pooled, skipped
end
-- Nobody goes alone to a lane rim RIM_GROUP_HEROES or more enemy heroes walk to (#294, game 122). Counting the bots
-- assigned is not enough: at t=932 all five Dire bots were assigned to the bottom rim, Keeper of the Light 544 from it
-- and the others 2900-5400 out (`hg-step toSpot=`), and he fought the three heroes there alone. A rim's bots go only
-- when RIM_GO_TOGETHER of them are within RIM_PRESENT_REACH of it; until then every bot of that rim holds at the T4s
-- ("base"). The reach covers the T4 hold point (DefendLaneRules.T4HoldPoint: ~1140-1780 from the Dire rims), so the
-- bots that gathered there go together. The base rim (the T4s / the Ancient) is the last stand and keeps whoever it
-- has. RIM_GO_TOGETHER and RIM_PRESENT_REACH are choices.
-- With both T4s down the hold point is 900 behind the Ancient (defend.lua GroupUpPoint), ~2400 from the Dire mid rim:
-- out of the reach, so the held bots never counted and held for good (live game on 77ed2d5, 40:55: both Dire T4s fell at
-- t=2154 and t=2421; t=2446-2460 `lane=mid ... need=5 assigned=- lone=hold` while Huskar, Keeper of the Light and
-- Templar Assassin stood there). A bot within DefendLaneRules.AT_GROUP_POINT of the hold point (b.holdDist) counts as
-- there too. And the rim's two nearest bots go when they arrive together: their distances to the rim differ by at most
-- RIM_ARRIVE_WINDOW (t=2443: Keeper of the Light at the hold point ~2450 from the mid rim, Templar Assassin ~2300 from it
-- by the bottom rim; positions approximate). A choice: ~3s at 300 move speed. The game 122 cases keep holding: t=932
-- 544 against 2888, t=2311 3694 against 6000, t=2012 619 against 5000.
DefendLaneRules.RIM_GO_TOGETHER = 2
DefendLaneRules.RIM_PRESENT_REACH = 2200
DefendLaneRules.RIM_ARRIVE_WINDOW = 1000
--   rims    list of { lane, heroesOnWay, heroEta }
--   assign  { [bot id] = lane } from AssignRims (changed in place)
--   count   { [lane] = assigned count } (changed in place)
--   bots    list of { id, dist = { [lane] = distance to that rim }, holdDist = distance to the hold point (nil: unknown) }
--   pooled  PoolGroupRims' answer (optional; a held rim's entry is removed: its group does not go)
--   gatherLane  the lane StickyRims gathers on (info.gather, also while GATHER_HOLD keeps it; nil: none)
-- A rim 3+ heroes walk to from further than LONE_HOLD_HERO_ETA holds its bots only when it is the gather's rim (#294,
-- game 136): t=4319 `lane=mid need=0 why=none heroesSeen=3 lone=hold held=muerta heroEta=20`, t=4749 and t=4819
-- `lane=bot ... heroEta=11|18 lone=hold held=shadow_demon` walked Shadow Demon 1842 and 2264 to the Ancient for heroes
-- 11-18s away. On another such rim the bots that would not go together are released instead (taken off the rim, not
-- sent to the T4s): free to push or farm until the gather forms or the heroes come within LONE_HOLD_HERO_ETA.
-- Returns { [bot id] = the lane it was taken off } for the held bots and the same for the released ones.
function DefendLaneRules.LoneRimHold(rims, assign, count, bots, pooled, gatherLane)
	local byId = {}
	for _, b in ipairs(bots or {}) do
		byId[b.id] = b
	end
	local held, released = {}, {}
	for _, rim in ipairs(rims or {}) do
		-- Only for heroes near the rim (HeroGroupRim: within LONE_HOLD_HERO_ETA; #294, live game on 7132d75, 57:27).
		-- Also a rim 3+ heroes walk to at any ETA when other bots exist to wait for (#294, game 133): held only on the
		-- gather's rim, else released (game 136).
		local near = HeroGroupRim(rim)
		local farGroup = rim.lane ~= "base"
			and (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES
			and #(bots or {}) >= 2
		if near or farGroup then
			local members = {}
			for id, lane in pairs(assign) do
				if lane == rim.lane then
					members[#members + 1] = byId[id] or { id = id }
				end
			end
			if not RimGoesTogether(rim.lane, members) then
				local into = (near or rim.lane == gatherLane) and held or released
				for _, b in ipairs(members) do
					into[b.id] = rim.lane
				end
				if pooled ~= nil then
					pooled[rim.lane] = nil
				end
			end
		end
	end
	for id, lane in pairs(held) do
		assign[id] = "base"
		count[lane] = (count[lane] or 1) - 1
		count.base = (count.base or 0) + 1
	end
	for id, lane in pairs(released) do
		assign[id] = nil
		count[lane] = (count[lane] or 1) - 1
	end
	return held, released
end
-- Sticky rims and split first (#294, live game on 7132d75, 57:27; maintainer: "dire is being pushed on top and bottom
-- lane, with creep wave distance relatively equals to the dire highground. the defenders seems to be back and forth
-- rather than split-defending assigning a hero for each top and bottom lane"). The Dire bots changed rims every few
-- seconds: t=3430 top=huskar,templar_assassin; t=3434 top dropped both (`wave=3 ours=7 need=0`: our creeps held the
-- wave for 5s, RimAlive let go); t=3436 a mid sighting far down the lane (`heroesSeen=4 nextEta=25 lone=hold`) sent
-- bex, huskar and templar_assassin to the Ancient; t=3439 top=bex,huskar bot=templar_assassin; t=3444 top=bex
-- bot=huskar,templar_assassin; t=3451 mid=bex bot=huskar. Before AssignRims (all numbers are choices):
--   STICKY_MIN        a bot keeps the rim it was given at least this many seconds,
--   STICKY_NEXT_WAVE  and after that until the rim is cleared (RimCleared: no enemy creep in its wave radius or at the
--                     rim, and the next wave more than this many seconds away), whatever our creeps do there.
--   MOVE_HERO_ETA     a kept bot moves only to a rim enemy heroes reach within this many seconds (RimHeroesOnWay's
--                     ETA), and only when it is that rim's nearest bot.
--   split first       when two or more rims need defenders, each rim with nobody gets one first: the free bots are
--                     matched to those rims together, least total distance, so a bot nearest to both rims does not
--                     leave the other one empty. AssignRims then fills each rim's need, nearest first (a bigger wave
--                     needs more, RimNeed). A rim with a wave at it (not an early one) and no free bot left takes a
--                     spare: a bot kept STICKY_MIN or more on a rim with more bots than it needs (that rim keeps at
--                     least one, its nearest).
-- Enemy heroes at a rim still pull everyone there (AssignRims, PickHeroRim): nothing here changes that.
DefendLaneRules.STICKY_MIN = 10
DefendLaneRules.STICKY_NEXT_WAVE = 15
DefendLaneRules.MOVE_HERO_ETA = 6
--   rim  { enemyNear, enemyAtRim, waveEta, waveCreeps }
function DefendLaneRules.RimCleared(rim)
	if (rim.enemyNear or 0) > 0 or (rim.enemyAtRim or 0) > 0 then
		return false
	end
	return rim.waveEta == nil or (rim.waveCreeps or 0) == 0 or rim.waveEta > DefendLaneRules.STICKY_NEXT_WAVE
end
-- An idle rim (#294, live game on b6e489d, 30:15-31:27): nothing to defend there this second. Radiant's top rim read
-- `base-assign lane=top wave=0 atRim=0 heroes=0 next=5 nextOurs=5 nextEta=13 need=0 assigned=primal_beast why=none
-- kept=primal_beast:top:1` from t=1815 to t=1887: our creeps held the next wave at the lane front, so its ETA stayed
-- 13-15s and RimCleared never let go, and the assignment's 0.70 floor (`base-desire lane=top desire=0.00->0.70
-- why=base-assign was=no-heroes` every 5s) held Primal Beast on the top T3 for 72s while 2-4 enemy heroes took the mid
-- T2 (`given-up-on lane=mid tier=2 hp=0.17`) and Techies died in the fight.
-- Idle: no threat (why nil), need 0, no enemy creep near or at the rim, no enemy hero there or on the way within
-- LONE_HOLD_HERO_ETA.
--   rim  { why, need, enemyNear, enemyAtRim, heroes, heroesOnWay, heroEta }
function DefendLaneRules.RimIdle(rim)
	return rim ~= nil
		and rim.why == nil
		and (rim.need or 0) == 0
		and (rim.enemyNear or 0) == 0
		and (rim.enemyAtRim or 0) == 0
		and (rim.heroes or 0) == 0
		and ((rim.heroesOnWay or 0) == 0 or not HeroesNear(rim.heroEta))
end
-- An idle rim gives its bot no defend floor unless the next wave is in this bot's early-start window (StartEarly: it
-- would reach the rim with or after that wave). The bot then reads the desire the normal defend rules gave.
--   rim    as RimIdle, plus waveEta / waveCreeps (the next wave); myEta: this bot's seconds to the rim
function DefendLaneRules.RimIdleFloor(rim, myEta)
	if not DefendLaneRules.RimIdle(rim) then
		return true
	end
	return (rim.waveCreeps or 0) > 0 and DefendLaneRules.StartEarly(rim.waveEta, myEta)
end
-- A rim idle for IDLE_RELEASE seconds or more (rim.idleSecs, kept by defend.lua) keeps no bot: StickyRims (also within
-- STICKY_MIN) and the window cap's KeptHere let go ([SHy-DEFEND] base-assign-release). A choice.
DefendLaneRules.IDLE_RELEASE = 5
function DefendLaneRules.RimIdleRelease(rim)
	return rim ~= nil and (rim.idleSecs or 0) >= DefendLaneRules.IDLE_RELEASE
end
-- The lane rim RIM_GROUP_HEROES or more enemy heroes walk to, whatever their ETA (StickyRims' gather step, #294, game
-- 133): the one with the most heroes, then the nearest. GATHER_FAR: a bot at least this far from it (map units, a
-- choice) may stay on a creep-only rim.
DefendLaneRules.GATHER_FAR = 3500
-- Gather hysteresis (#294, live game on 38657b6, 51:43-52:04): the mid gather went on, off and on again while five
-- heroes stayed in sight 20-29s down the lane, because the rim's own threat flipped (`lane=mid ... why=early heroesSeen=5
-- gather=on` t=3103, `why=none heroesSeen=5` t=3109 when our creeps met the next wave, `why=early ... gather=on` t=3119),
-- and the bots walked mid -> top -> mid in between. Once a rim gathers, it keeps the gather GATHER_HOLD seconds after
-- GatherRim stops naming it, unless RIM_GROUP_HEROES or more heroes are on the way to another rim. A choice.
DefendLaneRules.GATHER_HOLD = 10
-- A creep-only rim needs one defender (#294, live game on 38657b6, 50:00-52:10; maintainer decision, 2026-12-13:
-- "around min 50+ dire team seems to be disoriented between pushing bottom and defending top, instead of assigning a
-- defender that could hold the push and the rest keep pushing until radiant defender appear"). t=3049 all five Dire
-- bots joined a strength push on the Radiant bottom T3; t=3080-3084 `base-assign lane=top ... heroes=0 next=8-12
-- need=2-3 assigned=bex,huskar,templar_assassin why=early` (RimNeed: one per CREEPS_PER_HERO creeps) took three of them
-- for a creep wave; t=3097 `strength-end why=no-hg-go ... targetHp=1.00`: the T3 was never hit.
-- Creep-only: a lane rim threatened by creeps (not "heroes"), no enemy hero at it, none on the way within
-- LONE_HOLD_HERO_ETA and fewer than RIM_GROUP_HEROES on the way at all (those are the gather's). It needs
-- CREEP_ONLY_NEED bots plus one per CREEP_ONLY_BIG_PER_HERO big creeps (rim.big, IsBigCreepName), at most
-- CREEP_ONLY_MAX (#388's wave-clearer pick, when it is in the build, fills a rim that needs 1-2 with one clearer).
-- Maintainer decision (#294, 2026-12-23): "team can even send more than one, depending on push size / lanes (eg:
-- multiple lanes or many big creeps)"; the plan's numbers: 1 + floor(big / 3), at most 3 (one siege creep alone: 1).
-- The big-creep term is not capped by RimNeed's count (an early wave of five mega creeps reads RimNeed 1).
DefendLaneRules.CREEP_ONLY_NEED = 1
DefendLaneRules.CREEP_ONLY_BIG_PER_HERO = 3
DefendLaneRules.CREEP_ONLY_MAX = 3
-- A big lane creep: a siege creep (any tier) or a super / mega melee or ranged creep; a flagbearer, at any tier, counts
-- as a normal creep (maintainer plan, 2026-12-23). Names from scripts/npc/npc_units.txt (game files 2026-12-11):
-- npc_dota_{goodguys,badguys}_siege[_upgraded[_mega]], npc_dota_creep_{goodguys,badguys}_{melee,ranged}_upgraded[_mega]
-- (super / mega), npc_dota_creep_{goodguys,badguys}_flagbearer[_upgraded[_mega]] (normal here).
function DefendLaneRules.IsBigCreepName(name)
	if type(name) ~= "string" or string.find(name, "flagbearer", 1, true) ~= nil then
		return false
	end
	return string.find(name, "siege", 1, true) ~= nil or string.find(name, "_upgraded", 1, true) ~= nil
end
function DefendLaneRules.CreepOnlyRim(rim)
	if rim == nil or rim.lane == "base" or rim.why == nil or rim.why == "heroes" or rim.why == "ancient-hit" then
		return false
	end
	if (rim.heroes or 0) > 0 then
		return false
	end
	local onWay = rim.heroesOnWay or 0
	if onWay == 0 then
		return true
	end
	return onWay < DefendLaneRules.RIM_GROUP_HEROES
		and rim.heroEta ~= nil
		and rim.heroEta > DefendLaneRules.LONE_HOLD_HERO_ETA
end
--   rim  { need (RimNeed's), big (the big creeps RimNeed's count covers: at the rim, or in the next wave for "early") }
function DefendLaneRules.CreepOnlyNeed(rim)
	if (rim.need or 0) <= 0 then
		return 0
	end
	local extra = math.floor((rim.big or 0) / DefendLaneRules.CREEP_ONLY_BIG_PER_HERO)
	return math.min(DefendLaneRules.CREEP_ONLY_MAX, DefendLaneRules.CREEP_ONLY_NEED + extra)
end
-- PlanRims' answer (rim.creepOnly) when it ran, else CreepOnlyRim's (StickyRims called on its own, in tests).
local function CreepRim(rim)
	if rim.creepOnly ~= nil then
		return rim.creepOnly
	end
	return DefendLaneRules.CreepOnlyRim(rim)
end
-- A lane rim RIM_GROUP_HEROES or more heroes walk to, the nearest further than LONE_HOLD_HERO_ETA. When no gather forms
-- there (StickyRims: fewer than two bots to send), nobody is sent to it (need 0) until they come nearer: a lone bot
-- would only wait at the T4s (LoneRimHold's game-133 hold) instead of pushing or farming. The 57:27 churn replay in
-- tests/test_defend_lane_rules.lua: Templar Assassin, freed by the one-defender rule, would have waited at the Ancient
-- for four heroes 25s down mid.
function DefendLaneRules.FarGroupRim(rim)
	return rim.lane ~= "base"
		and (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES
		and not HeroesNear(rim.heroEta)
end
-- The bots in an active push (b.pusher: defend.lua marks a bot in a push mode or raised by the strength push, kept
-- PUSHER_LATCH seconds) are the last picks for a creep-only rim: while the rims pick their bots (StickyRims' split,
-- FreeIdleRims, AssignRims) such a bot counts PUSHER_DIST further from each creep-only rim, and PUSHER_DIST / HERO_SPEED
-- seconds later on #388's eta. A bot not pushing goes first; with only pushers, the nearest of them goes and the rest
-- keep pushing. Choices.
DefendLaneRules.PUSHER_DIST = 20000
DefendLaneRules.PUSHER_LATCH = 10
local function CopyTable(t)
	local copy = {}
	for k, v in pairs(t or {}) do
		copy[k] = v
	end
	return copy
end
-- Puts the pushers' penalised distances in place; returns what RestorePushers puts back.
local function PenalisePushers(rims, bots)
	local saved = {}
	for _, b in ipairs(bots) do
		if b.pusher then
			local dist, eta = nil, nil
			for _, rim in ipairs(rims) do
				if rim.creepOnly or rim.capped then
					dist = dist or CopyTable(b.dist)
					dist[rim.lane] = (dist[rim.lane] or math.huge) + DefendLaneRules.PUSHER_DIST
					if type(b.eta) == "table" and b.eta[rim.lane] ~= nil then
						eta = eta or CopyTable(b.eta)
						eta[rim.lane] = eta[rim.lane] + DefendLaneRules.PUSHER_DIST / DefendLaneRules.HERO_SPEED
					end
				end
			end
			if dist ~= nil then
				saved[#saved + 1] = { b = b, dist = b.dist, eta = b.eta }
				b.dist = dist
				if eta ~= nil then
					b.eta = eta
				end
			end
		end
	end
	return saved
end
local function RestorePushers(saved)
	for _, s in ipairs(saved) do
		s.b.dist, s.b.eta = s.dist, s.eta
	end
end
-- No ping-pong (#294, live game on 38657b6, 51:43-52:14): Templar Assassin went top -> mid (t=3103) -> top (t=3114) ->
-- mid (t=3124) -> top (t=3134), each move 9-11s after the last (StickyRims keeps a rim STICKY_MIN seconds, the gather
-- and the rims' need moved it on the next second). A bot moved by base-assign-move is not moved to another rim again
-- for MOVE_HOLD seconds, unless enemy heroes are at the new rim or reach it within MOVE_HERO_ETA. MOVE_HOLD is a
-- choice: twice STICKY_MIN, longer than the 9-11s flips of the log. A move in a hero pull is not MoveHold's: it was
-- never held until game 242 (t=2764-2781, Io's rim top / mid / top / mid / top / mid with five heroes between the two
-- rims); since the maintainer's decision of 2026-12-24 DefendPullHoldRules holds it about 5 s instead.
DefendLaneRules.MOVE_HOLD = 20
-- A rim RIM_GROUP_HEROES or more heroes reach within LONE_HOLD_HERO_ETA (HeroGroupRim) is never held either: it needs
-- everyone (#294, game 136: a bot held on its creep rim would leave the hero rim's bot alone, the 1+1 split).
local function HeroesArriving(rim)
	return rim ~= nil
		and (
			(rim.heroes or 0) > 0
			or (rim.heroesOnWay or 0) > 0 and rim.heroEta ~= nil and rim.heroEta < DefendLaneRules.MOVE_HERO_ETA
			or HeroGroupRim(rim)
		)
end
-- Why a bot's move off its rim is not held (nil: held). #294 items 18 / 25 (night 12-23 fix), game 242: 15 moves went
-- back within 20s of the move before. Most were let through on purpose (the old rim's wave was done, or heroes came to
-- the new rim), but the move that ends a hero pull (heroes-gone) set no hold, so the split took the bot back 12s later
-- (t=2285 Wisp mid -> bot heroes-gone, t=2297 bot -> mid split held=12, the bottom rim's wave still there). Now that
-- move starts the hold too (RimMoves). Let through, and logged as unheld= on base-assign-move:
--   pull-end   the bot was in a hero pull until now (it leaves the pulled rim; its next move is held)
--   first      its rim is its first assignment (StickyRims' STICKY_MIN applies, as before)
--   gone / done   the old rim is not a rim any more, or has no work left (alive: never stranded on a finished rim)
--   expired    MOVE_HOLD seconds passed
--   tower      the old rim's T3 fell since the move (the rim the bot was sent to is not the one it holds now)
--   heroes     enemy heroes at the new rim or reaching it soon (HeroesArriving)
--   uncovered  the new rim has creeps at it and the old one none near (game 242 t=2607: Primal Beast held on a mid
--              rim whose wave had not come, the top rim 12 creeps at it)
function DefendLaneRules.MoveUnheldWhy(entry, from, to, now)
	if entry.pull then
		return "pull-end"
	end
	if entry.movedAt == nil then
		return "first"
	end
	if from == nil then
		return "gone"
	end
	if not from.alive then
		return "done"
	end
	local age = now - entry.movedAt
	if age < 0 or age >= DefendLaneRules.MOVE_HOLD then
		return "expired"
	end
	if entry.t3 == true and from.t3Alive == false then
		return "tower"
	end
	if HeroesArriving(to) then
		return "heroes"
	end
	if to ~= nil and (to.enemyAtRim or 0) > 0 and (from.enemyNear or 0) == 0 then
		return "uncovered"
	end
	return nil
end
--   since   RimMoves' table (movedAt: when the bot's last move was; start: "move", or "pull" when that move ended a hero
--           pull; t3: the new rim's T3 was standing then)
-- Puts a held bot back on its rim (assign and count changed in place). Returns a list of { id, from, to, left, start }
-- and { [bot id] = MoveUnheldWhy's answer } for the moves it let through.
function DefendLaneRules.MoveHold(rims, assign, count, since, now)
	local byLane = {}
	for _, rim in ipairs(rims or {}) do
		byLane[rim.lane] = rim
	end
	local holds, unheld = {}, {}
	for id, lane in pairs(assign or {}) do
		local entry = (since or {})[id]
		if entry ~= nil and entry.on and lane ~= entry.lane then
			local why = DefendLaneRules.MoveUnheldWhy(entry, byLane[entry.lane], byLane[lane], now)
			if why == nil then
				holds[#holds + 1] = {
					id = id,
					from = entry.lane,
					to = lane,
					left = DefendLaneRules.MOVE_HOLD - (now - entry.movedAt),
					start = entry.start or "move",
				}
			else
				unheld[id] = why
			end
		end
	end
	table.sort(holds, function(a, b)
		return tostring(a.id) < tostring(b.id)
	end)
	for _, h in ipairs(holds) do
		count[h.to] = (count[h.to] or 1) - 1
		assign[h.id] = h.from
		count[h.from] = (count[h.from] or 0) + 1
	end
	return holds, unheld
end
function DefendLaneRules.GatherRim(rims)
	local best = nil
	for _, rim in ipairs(rims or {}) do
		if rim.lane ~= "base" and rim.why ~= nil and (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES then
			local more = best == nil or rim.heroesOnWay > best.heroesOnWay
			if best ~= nil and rim.heroesOnWay == best.heroesOnWay then
				more = (rim.heroEta or 99) < (best.heroEta or 99)
			end
			if more then
				best = rim
			end
		end
	end
	return best
end
-- Which rim without a defender gets one first: heroes on the way within LONE_HOLD_HERO_ETA, the Ancient losing HP, then
-- the bigger wave (creeps at the rim count twice, a siege or mega creep 3 more). Weights are choices.
local function RimUrgency(rim)
	local score = 2 * (rim.enemyAtRim or 0) + (rim.enemyNear or 0)
	if rim.why == "early" then
		score = score + (rim.waveCreeps or 0)
	end
	if rim.siege then
		score = score + 3
	end
	if rim.why == "ancient-hit" then
		score = score + 50
	end
	if (rim.heroesOnWay or 0) > 0 and rim.heroEta ~= nil and rim.heroEta <= DefendLaneRules.LONE_HOLD_HERO_ETA then
		score = score + 100
	end
	return score
end
local function MoreUrgent(a, b)
	local ua, ub = RimUrgency(a), RimUrgency(b)
	if ua ~= ub then
		return ua > ub
	end
	return tostring(a.lane) < tostring(b.lane)
end
local function ById(a, b)
	return tostring(a.id) < tostring(b.id)
end
local function RimDist(b, lane)
	return (b.dist or {})[lane] or math.huge
end
-- One candidate for each rim (#rims <= #cands), the least total distance (brute force: at most 4 rims and 5 bots).
-- Returns { [lane] = bot }.
local function SplitPick(rims, cands)
	local best, bestCost = {}, math.huge
	local used, pick = {}, {}
	local function walk(i, cost)
		if cost >= bestCost then
			return
		end
		if i > #rims then
			best, bestCost = {}, cost
			for lane, b in pairs(pick) do
				best[lane] = b
			end
			return
		end
		local lane = rims[i].lane
		for j, b in ipairs(cands) do
			if not used[j] then
				used[j], pick[lane] = true, b
				walk(i + 1, cost + math.min(RimDist(b, lane), 1e9))
				used[j], pick[lane] = false, nil
			end
		end
	end
	walk(1, 0)
	return best
end
--   rims   list of { lane, why, need, alive, enemyNear, enemyAtRim, waveEta, waveCreeps, heroesOnWay, heroEta, siege }
--          (alive set to true in place for a rim that keeps a bot)
--   bots   list of { id, dist = { [lane] = distance to that rim } }
--   since  { [bot id] = { lane, at, on, pull } } (RimMoves keeps it): the rim each bot had last second
--   now    game time
--   memo   { lane, at } (optional, changed in place): the last gather, for GATHER_HOLD
-- Returns the previous map for FreeIdleRims / AssignRims, { [bot id] = true } for the bots kept, and
-- { kept = { [bot id] = { lane, secs } }, moved = { [bot id] = "heroes" | "split" },
--   split = list of { lane, id } (one defender per rim, when two or more rims that need defenders each have one),
--   gather = the gathering rim's lane, gatherHeld = the seconds its hold has left (nil: GatherRim named it),
--   heroShort = the lane of a hero rim short of its need with no gather (creep-only rims get nobody meanwhile),
--   released = { [bot id] = { lane, secs = idle seconds, held = seconds it had the rim } } let go by RimIdleRelease }.
function DefendLaneRules.StickyRims(rims, bots, since, now, memo)
	since, rims, bots = since or {}, rims or {}, bots or {}
	local byLane, previous, sticky = {}, {}, {}
	local info = { kept = {}, moved = {}, split = {}, released = {} }
	local pull = false
	for _, rim in ipairs(rims) do
		byLane[rim.lane] = rim
		if rim.why == "heroes" then
			pull = true
		end
	end
	for _, b in ipairs(bots) do
		local s = since[b.id]
		local rim = s ~= nil and s.on and not s.pull and byLane[s.lane] or nil
		if rim ~= nil then
			previous[b.id] = s.lane
			-- A negative age (the clock went back) counts as expired.
			local secs = now - (s.at or now)
			if DefendLaneRules.RimIdleRelease(rim) then
				-- Idle IDLE_RELEASE seconds: let go (AssignRims keeps the bot only if the rim is alive another way).
				info.released[b.id] = { lane = s.lane, secs = rim.idleSecs, held = math.max(0, secs) }
			elseif (secs >= 0 and secs < DefendLaneRules.STICKY_MIN) or not DefendLaneRules.RimCleared(rim) then
				sticky[b.id] = true
				info.kept[b.id] = { lane = s.lane, secs = math.max(0, secs) }
				rim.alive = true
			end
		end
	end
	if pull then
		return previous, sticky, info
	end
	-- Heroes arriving: the rim's nearest bot goes there, from wherever it is.
	local arriving, taken = {}, {}
	for _, rim in ipairs(rims) do
		if
			rim.why ~= nil
			and (rim.heroesOnWay or 0) > 0
			and rim.heroEta ~= nil
			and rim.heroEta < DefendLaneRules.MOVE_HERO_ETA
		then
			arriving[#arriving + 1] = rim
		end
	end
	table.sort(arriving, function(a, b)
		if a.heroEta ~= b.heroEta then
			return a.heroEta < b.heroEta
		end
		return tostring(a.lane) < tostring(b.lane)
	end)
	for _, rim in ipairs(arriving) do
		local nearest = nil
		for _, b in ipairs(bots) do
			if not taken[b.id] and (nearest == nil or RimDist(b, rim.lane) < RimDist(nearest, rim.lane)) then
				nearest = b
			end
		end
		if nearest ~= nil then
			taken[nearest.id] = true
			if previous[nearest.id] ~= rim.lane then
				if previous[nearest.id] ~= nil then
					info.moved[nearest.id] = "heroes"
				end
				previous[nearest.id] = rim.lane
				info.kept[nearest.id] = nil
			end
			sticky[nearest.id] = true
			rim.alive = true
		end
	end
	-- Gather on a hero rim (#294, game 133, 48:15-49:20: five Dire heroes sieged the bottom range barracks, 28s away
	-- when the Radiant bots left Roshan: `base-assign ... split=mid:techies,bot:visage heroesSeen=5 heroEta=28`, three
	-- bots on the creep-only mid rim, Visage alone on the bottom, and four of them died one by one). Whatever the ETA,
	-- a lane rim RIM_GROUP_HEROES or more heroes walk to takes every bot but one far from it (GATHER_FAR) that stays
	-- on a creep-only rim; it needs everyone (need 5), and the split-first step below sends nobody alone to a
	-- creep-only rim meanwhile. LoneRimHold holds a bot that would still go there alone.
	local gatherRim = DefendLaneRules.GatherRim(rims)
	-- GATHER_HOLD: the last gather stays a while after GatherRim stops naming it (#294, live game on 38657b6).
	local gatherHeld = nil
	if gatherRim == nil and memo ~= nil and memo.lane ~= nil and byLane[memo.lane] ~= nil then
		local age = now - (memo.at or -math.huge)
		local other = false
		for _, rim in ipairs(rims) do
			if
				rim.lane ~= memo.lane
				and rim.lane ~= "base"
				and (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES
			then
				other = true
			end
		end
		if age >= 0 and age <= DefendLaneRules.GATHER_HOLD and not other then
			gatherRim = byLane[memo.lane]
			gatherHeld = DefendLaneRules.GATHER_HOLD - age
		end
	end
	local movers = {}
	if gatherRim ~= nil then
		local stay = nil
		for _, b in ipairs(bots) do
			local rim = byLane[previous[b.id] or ""]
			if
				rim ~= nil
				and rim ~= gatherRim
				and (rim.heroesOnWay or 0) < DefendLaneRules.RIM_GROUP_HEROES
				and RimDist(b, gatherRim.lane) >= DefendLaneRules.GATHER_FAR
				and (stay == nil or RimDist(b, gatherRim.lane) > RimDist(stay, gatherRim.lane))
			then
				stay = b
			end
		end
		-- While the heroes are further than LONE_HOLD_HERO_ETA, one defender stays on each creep-only rim (CreepOnlyRim;
		-- maintainer decision 2026-12-13, live game on 38657b6: one bot holds a creep push): the far one above, else the
		-- nearest of the bots on that rim. Heroes nearer: everyone goes, as before.
		local keepers = {}
		if stay ~= nil then
			keepers[previous[stay.id]] = stay
		end
		local far = not HeroesNear(gatherRim.heroEta)
		for _, b in ipairs(bots) do
			local rim = byLane[previous[b.id] or ""]
			if far and rim ~= nil and rim ~= gatherRim and rim.creepOnly and not taken[b.id] then
				local current = keepers[rim.lane]
				if current == nil or (current ~= stay and RimDist(b, rim.lane) < RimDist(current, rim.lane)) then
					keepers[rim.lane] = b
				end
			end
		end
		local staying = {}
		for _, b in pairs(keepers) do
			staying[b.id] = true
		end
		-- A bot on a creep rim our creeps hold (need 0) keeps it (the 57:27 rule: far sightings pull nobody off a
		-- held wave); the free bots and the others on a creep rim that needs them go.
		for _, b in ipairs(bots) do
			local rim = byLane[previous[b.id] or ""]
			if not taken[b.id] and not staying[b.id] and (rim == nil or rim == gatherRim or (rim.need or 0) > 0) then
				movers[#movers + 1] = b
			end
		end
		if #movers < 2 then
			gatherRim = nil
		end
	end
	if gatherRim ~= nil then
		gatherRim.need = math.max(gatherRim.need or 0, 5)
		gatherRim.alive = true
		for _, b in ipairs(movers) do
			if previous[b.id] ~= nil and previous[b.id] ~= gatherRim.lane then
				info.moved[b.id] = "gather"
			end
			info.kept[b.id] = nil
			previous[b.id] = gatherRim.lane
			sticky[b.id] = true
			taken[b.id] = true
		end
		info.gather = gatherRim.lane
		info.gatherHeld = gatherHeld
		if memo ~= nil and gatherHeld == nil then
			memo.lane, memo.at = gatherRim.lane, now
		end
	end
	-- Split first.
	local covered, free, needy, uncovered = {}, {}, {}, {}
	for _, b in ipairs(bots) do
		local lane = previous[b.id]
		local rim = lane ~= nil and byLane[lane] or nil
		if rim ~= nil and rim.alive then
			covered[lane] = covered[lane] or {}
			table.insert(covered[lane], b)
		else
			free[#free + 1] = b
		end
	end
	-- Hero rim short (#294, game 136): with no gather formed, a threatened rim RIM_GROUP_HEROES or more heroes reach
	-- within LONE_HOLD_HERO_ETA that has fewer bots than it needs. t=3546 `lane=mid ... need=5 why=pushed heroesSeen=5
	-- heroEta=6 split=mid:necrolyte,bot:visage`: the arriving step took Necrophos for mid, so the gather had one bot to
	-- move (Visage) and did not form, and the split sent Visage to the creep-only bottom rim (pulled back at t=3547).
	-- t=4834 `lane=bot ... need=5 why=pushed heroesSeen=4 heroEta=6 lone=hold held=necrolyte split=mid:shadow_demon,...`:
	-- Necrophos held alone at the T4s while Shadow Demon kept the mid creeps; the bottom barracks fell at t=4856. While a
	-- hero rim is short, no creep-only rim gets a bot here, and PlanRims sets the creep-only rims' need to 0 so the bots
	-- on them go to the hero rim too (info.heroShort = its lane). Only with RIM_GO_TOGETHER or more bots: a single bot
	-- keeps its creep rim (the 40:55 rule; alone it would only wait at the T4s).
	if gatherRim == nil and #bots >= DefendLaneRules.RIM_GO_TOGETHER then
		for _, rim in ipairs(rims) do
			if
				rim.why ~= nil
				and HeroGroupRim(rim)
				and #(covered[rim.lane] or {}) < (rim.need or 0)
				and (info.heroShort == nil or (rim.heroesOnWay or 0) > (byLane[info.heroShort].heroesOnWay or 0))
			then
				info.heroShort = rim.lane
			end
		end
	end
	for _, rim in ipairs(rims) do
		-- No bot is sent alone to a creep-only rim while a hero rim gathers (the far one that stays has it already), nor
		-- to a rim 3+ heroes walk to from far when no gather formed (FarGroupRim; PlanRims sets its need to 0), nor to a
		-- creep-only rim while a hero rim is short (heroShort).
		if
			rim.why ~= nil
			and (rim.need or 0) > 0
			and (gatherRim == nil or rim == gatherRim)
			and (rim == gatherRim or not DefendLaneRules.FarGroupRim(rim))
			and (info.heroShort == nil or not CreepRim(rim))
		then
			needy[#needy + 1] = rim
			if covered[rim.lane] == nil then
				uncovered[#uncovered + 1] = rim
			end
		end
	end
	local function give(b, lane)
		previous[b.id] = lane
		sticky[b.id] = true
		taken[b.id] = true
		covered[lane] = { b }
		byLane[lane].alive = true
	end
	if #uncovered > 0 and (#needy >= 2 or #free == 0) then
		table.sort(uncovered, MoreUrgent)
		table.sort(free, ById)
		local first, rest = {}, {}
		for i, rim in ipairs(uncovered) do
			if i <= #free then
				first[#first + 1] = rim
			elseif rim.why ~= "early" then
				rest[#rest + 1] = rim
			end
		end
		for lane, b in pairs(SplitPick(first, free)) do
			give(b, lane)
		end
		if #rest > 0 then
			local spares = {}
			for _, rim in ipairs(rims) do
				local list = covered[rim.lane]
				local keep = math.max(1, rim.need or 0)
				if list ~= nil and #list > keep then
					table.sort(list, function(a, b)
						return RimDist(a, rim.lane) < RimDist(b, rim.lane)
					end)
					for i = keep + 1, #list do
						local kept = info.kept[list[i].id]
						if not taken[list[i].id] and (kept == nil or kept.secs >= DefendLaneRules.STICKY_MIN) then
							spares[#spares + 1] = list[i]
						end
					end
				end
			end
			table.sort(spares, ById)
			while #rest > #spares do
				rest[#rest] = nil
			end
			for lane, b in pairs(SplitPick(rest, spares)) do
				info.moved[b.id] = "split"
				info.kept[b.id] = nil
				give(b, lane)
			end
		end
	end
	if #needy >= 2 then
		for _, rim in ipairs(needy) do
			local list = covered[rim.lane]
			if list ~= nil and #list > 0 then
				local nearest = list[1]
				for _, b in ipairs(list) do
					if RimDist(b, rim.lane) < RimDist(nearest, rim.lane) then
						nearest = b
					end
				end
				info.split[#info.split + 1] = { lane = rim.lane, id = nearest.id }
			end
		end
		if #info.split < 2 then
			info.split = {}
		end
	end
	return previous, sticky, info
end
-- Who changed rims this second, and why ([SHy-DEFEND] base-assign-move, #294 live game on 7132d75, 57:27).
--   since   { [bot id] = { lane, at, on, pull, off, pullAt } } (changed in place; StickyRims reads it next second;
--           pullAt: when its last heroes-pull move was, for DefendPullHoldRules)
--   assign  this second's { [bot id] = lane } (after PoolGroupRims and LoneRimHold)
--   now     game time
--   s       { before = assign before PoolGroupRims, loneHold = LoneRimHold's answer (a held bot counts on the rim it
--           is held off), moved = StickyRims' info.moved, pull = enemy heroes at a rim pulled everyone, unheld =
--           MoveHold's second answer, t3Alive = { [lane] = rim.t3Alive } }
-- A move is a bot that had another rim this second or up to STICKY_MIN seconds ago. why: heroes-pull, heroes-gone (the
-- pull ended), heroes (StickyRims), heroes-free (FreeIdleRims for a hero rim), split, heroes-pool, need.
-- Returns a list of { id, from, to, why, held = seconds it had the old rim, unheld = why MoveHold let it through
-- ("pull" in a hero pull, "back" after a gap out of the defence, nil: MoveHold did not see it) }, sorted by id.
function DefendLaneRules.RimMoves(since, assign, now, s)
	s = s or {}
	local loneHold, before, moved = s.loneHold or {}, s.before or {}, s.moved or {}
	local unheld, t3Alive = s.unheld or {}, s.t3Alive or {}
	local pull = s.pull and true or false
	local current = {}
	for id, lane in pairs(assign or {}) do
		current[id] = loneHold[id] or lane
	end
	for id, entry in pairs(since) do
		if current[id] == nil and entry.on then
			entry.on, entry.off = false, now
		end
	end
	local moves = {}
	for id, lane in pairs(current) do
		local entry = since[id]
		if entry ~= nil and entry.lane == lane then
			-- Back on the same rim after a gap or a hero pull: its time starts again.
			if not entry.on or entry.pull then
				entry.at = now
			end
			entry.on, entry.pull = true, pull
		else
			local movedAt, start, pullAt = nil, nil, nil
			if entry ~= nil and (entry.on or now - (entry.off or -math.huge) <= DefendLaneRules.STICKY_MIN) then
				-- MoveHold reads movedAt and never holds a move in a hero pull; DefendPullHoldRules reads pullAt and
				-- holds the next heroes-pull move about 5 s (maintainer decision 2026-12-24, game 242 t=2764-2781: Io's
				-- rim flipped top / mid every 1-6 s). The move that ends a pull (heroes-gone) is not held either, but it
				-- starts MoveHold's hold for the next move (#294 items 18 / 25, night 12-23 fix: start=pull).
				if not pull then
					movedAt, start = now, entry.pull and "pull" or "move"
				else
					pullAt = now
				end
				local why = "need"
				if pull then
					why = "heroes-pull"
				elseif entry.pull then
					why = "heroes-gone"
				elseif moved[id] ~= nil then
					why = moved[id]
				elseif before[id] ~= lane then
					why = "heroes-pool"
				end
				moves[#moves + 1] = {
					id = id,
					from = entry.lane,
					to = lane,
					why = why,
					held = now - (entry.at or now),
					-- back: the bot was out of the defence (an idle rim's release, base-assign-skip) and came back
					-- within STICKY_MIN; MoveHold sees only bots that were on a rim (#294 item 18, games 276-282:
					-- all four unheld=- moves under 10s came this way).
					unheld = pull and "pull" or unheld[id] or (not entry.on and "back" or nil),
				}
			end
			since[id] = {
				lane = lane,
				at = now,
				on = true,
				pull = pull,
				movedAt = movedAt,
				start = start,
				pullAt = pullAt,
				t3 = t3Alive[lane],
			}
		end
	end
	table.sort(moves, ById)
	return moves
end
-- Rims during an enemy-dead window (#405 task item "(game 138, 68:55-69:31)", worked on #294's branch). t=4134
-- `advantage-start why=dead3 dead=4 deadLong=4 respawnLeft=48`: four Radiant heroes dead, the five Dire bots pushing
-- the Radiant bottom T3. The creep waves at our rims then took four of them in turn: t=4135 `lane=bot ... need=1
-- assigned=bex creepOnly=on pusherKept=4`, t=4137 `lane=mid ... assigned=huskar`, t=4141 `lane=base ... wave=4 atRim=4
-- assigned=keeper_of_the_light`, t=4150 `lane=top ... assigned=dazzle` (Bex still on the bottom rim), and the push did
-- not hit the T3 (`strength-end why=no-hg-go targetHp=1.00`). With WINDOW_CAP_DEAD or more enemy heroes dead and that
-- many of them still dead for more than WINDOW_CAP_RESPAWN seconds (window.respawnLeft: the WINDOW_CAP_DEAD-th longest
-- respawn left, which is the shortest of them when exactly WINDOW_CAP_DEAD are dead), the rims with no enemy hero keep
-- at most ONE bot for the whole team; the others are released to push. Both numbers are choices (the issue card's
-- dead3 and 40s).
DefendLaneRules.WINDOW_CAP_DEAD = 3
DefendLaneRules.WINDOW_CAP_RESPAWN = 40
--   window  { dead = enemy heroes dead (IsHeroAlive), respawnLeft = seconds (nil: unknown) } or nil
function DefendLaneRules.WindowCapOn(window)
	return window ~= nil
		and (window.dead or 0) >= DefendLaneRules.WINDOW_CAP_DEAD
		and window.respawnLeft ~= nil
		and window.respawnLeft > DefendLaneRules.WINDOW_CAP_RESPAWN
end
-- A rim the window cap covers: no enemy hero at it and none on the way within LONE_HOLD_HERO_ETA; a creep-only lane
-- rim (CreepOnlyRim), a lane rim with no threat left (its bots finishing a wave), or the base rim with creeps only. The
-- Ancient being hit is never capped (the last stand).
function DefendLaneRules.WindowCapRim(rim)
	if rim == nil or (rim.heroes or 0) > 0 or rim.why == "heroes" or rim.why == "ancient-hit" then
		return false
	end
	if rim.creepOnly or rim.lane == "base" then
		return true
	end
	return rim.why == nil and ((rim.heroesOnWay or 0) == 0 or not HeroesNear(rim.heroEta))
end
local function HasIncumbent(rim, since)
	for _, entry in pairs(since or {}) do
		if entry.on and not entry.pull and entry.lane == rim.lane then
			return true
		end
	end
	return false
end
-- A bot holds this rim and StickyRims would keep it there: it has had the rim under STICKY_MIN seconds, or the rim's
-- wave is not cleared (RimCleared), and the rim has not been idle IDLE_RELEASE seconds (RimIdleRelease).
local function KeptHere(rim, since, now)
	for _, entry in pairs(since or {}) do
		if entry.on and not entry.pull and entry.lane == rim.lane then
			local secs = (now or 0) - (entry.at or now or 0)
			if
				not DefendLaneRules.RimIdleRelease(rim)
				and ((secs >= 0 and secs < DefendLaneRules.STICKY_MIN) or not DefendLaneRules.RimCleared(rim))
			then
				return true
			end
		end
	end
	return false
end
-- The one rim the cap keeps a bot on: the base rim's wave first; then the rim whose bot StickyRims would keep there
-- (KeptHere: no hop to the next early wave a second later; the one-second flickers of "early" in the log, top at
-- t=4150 and none at t=4151); then a threatened rim before one with no threat left; then a rim a bot holds; then the
-- more urgent (RimUrgency). nil: none (no threat and nobody on a capped rim).
function DefendLaneRules.WindowCapLane(capRims, since, now)
	local function before(a, b)
		local ba, bb = a.why ~= nil and a.lane == "base", b.why ~= nil and b.lane == "base"
		if ba ~= bb then
			return ba
		end
		local ka, kb = KeptHere(a, since, now), KeptHere(b, since, now)
		if ka ~= kb then
			return ka
		end
		local ta, tb = a.why ~= nil, b.why ~= nil
		if ta ~= tb then
			return ta
		end
		local ia, ib = HasIncumbent(a, since), HasIncumbent(b, since)
		if ia ~= ib then
			return ia
		end
		return MoreUrgent(a, b)
	end
	local best = nil
	for _, rim in ipairs(capRims or {}) do
		if best == nil or before(rim, best) then
			best = rim
		end
	end
	if best == nil or (best.why == nil and not HasIncumbent(best, since)) then
		return nil
	end
	return best.lane
end
-- After AssignRims and MoveHold: of the bots on capped rims, only one stays, on keptLane: the one already there, else
-- the one the cap kept on another capped rim last second (it follows the cap from rim to rim, so the same hero stays
-- out of the push instead of a new one each time the cap's rim changes; a bot another rim took is not taken), else
-- one not pushing, else the nearest. The others are taken off (assign and count changed in place); RimMoves then ends
-- their rim (no move line). Returns { lane = keptLane, kept = bot id or nil, released = sorted ids of the bots taken
-- off a rim they held last second (a bot picked and taken off in the same second never left the push) }.
function DefendLaneRules.WindowCapStrip(capRims, assign, count, bots, since, keptLane)
	local capped = {}
	for _, rim in ipairs(capRims or {}) do
		capped[rim.lane] = true
	end
	local function there(b)
		local entry = (since or {})[b.id]
		return entry ~= nil and entry.on and not entry.pull and entry.lane == keptLane
	end
	local function onOther(b)
		local entry = (since or {})[b.id]
		local lane = assign[b.id]
		return entry ~= nil
			and entry.on
			and not entry.pull
			and capped[entry.lane]
			and entry.lane ~= keptLane
			and (lane == nil or capped[lane])
	end
	local keep = nil
	for _, b in ipairs(bots or {}) do
		if keptLane ~= nil and (assign[b.id] == keptLane or onOther(b)) then
			local better = keep == nil
			if not better and there(b) ~= there(keep) then
				better = there(b)
			elseif not better and onOther(b) ~= onOther(keep) then
				better = onOther(b)
			elseif not better and (not b.pusher) ~= not keep.pusher then
				better = not b.pusher
			elseif not better then
				better = RimDist(b, keptLane) < RimDist(keep, keptLane)
			end
			if better then
				keep = b
			end
		end
	end
	if keep ~= nil and assign[keep.id] ~= keptLane then
		local from = assign[keep.id]
		if from ~= nil then
			count[from] = math.max(0, (count[from] or 1) - 1)
		end
		assign[keep.id] = keptLane
		count[keptLane] = (count[keptLane] or 0) + 1
	end
	local released = {}
	for _, b in ipairs(bots or {}) do
		local lane = assign[b.id]
		if lane ~= nil and capped[lane] and b ~= keep then
			assign[b.id] = nil
			count[lane] = math.max(0, (count[lane] or 1) - 1)
			local entry = (since or {})[b.id]
			if entry ~= nil and entry.on then
				released[#released + 1] = b.id
			end
		end
	end
	table.sort(released, function(a, b)
		return tostring(a) < tostring(b)
	end)
	return { lane = keptLane, kept = keep ~= nil and keep.id or nil, released = released }
end
local DefendPullHoldRules = require(GetScriptDirectory() .. "/lib/systems/defend_pull_hold_rules")
-- The base assignment for one second, in order: the creep-only cap (CreepOnlyRim: rim.creepOnly and rim.need set in
-- place), StickyRims, FreeIdleRims, AssignRims (pushers last for creep-only rims), MoveHold, PoolGroupRims,
-- DefendPullHoldRules.PullHold, LoneRimHold, RimMoves (defend.lua BaseAssignment calls this; the tests replay the same
-- chain). Also returned: poolSkips (PoolGroupRims' second answer), pullHolds and pullEnds (PullHold's).
--   s  { since (RimMoves' table, changed in place), heldHero (AssignRims' held), now, gather (StickyRims' memo, optional,
--      changed in place), window (WindowCapOn's { dead, respawnLeft }, optional: the enemy-dead window cap; info.rimCap
--      = WindowCapStrip's answer plus dead, respawnLeft and rims = how many rims it covered) }
-- Returns { assign, count, keep, held, switchWhy (AssignRims), pooled, loneHold, loneRelease (LoneRimHold's released
-- bots: off a far group rim that is not the gather's), freeBots, info (StickyRims; kept and
-- split emptied during a hero pull; pusherKept = the pushers no rim took), moves, holds and unheld (MoveHold) }.
-- rims[i].t3Alive (optional): the rim's T3 stands (MoveHold's tower exemption).
function DefendLaneRules.PlanRims(rims, bots, s)
	local now = s.now or 0
	s.since = s.since or {}
	-- The lane of a gather that may still be held (GATHER_HOLD) is not capped: the hold gives it everyone.
	local gather = s.gather
	local heldLane = nil
	if gather ~= nil and gather.lane ~= nil and gather.at ~= nil then
		local age = now - gather.at
		if age >= 0 and age <= DefendLaneRules.GATHER_HOLD then
			heldLane = gather.lane
		end
	end
	for _, rim in ipairs(rims) do
		rim.creepOnly = rim.lane ~= heldLane and DefendLaneRules.CreepOnlyRim(rim)
		if rim.creepOnly then
			rim.need = DefendLaneRules.CreepOnlyNeed(rim)
		end
	end
	-- The enemy-dead window cap (WindowCapOn): one capped rim keeps a need of at most 1, the others need nobody (the
	-- split sends nobody there); WindowCapStrip takes the extra bots off after AssignRims and MoveHold.
	local capRims, capLane = nil, nil
	for _, rim in ipairs(rims) do
		rim.capped = false
	end
	if DefendLaneRules.WindowCapOn(s.window) then
		capRims = {}
		for _, rim in ipairs(rims) do
			if rim.lane ~= heldLane and DefendLaneRules.WindowCapRim(rim) then
				rim.capped = true
				capRims[#capRims + 1] = rim
			end
		end
		capLane = DefendLaneRules.WindowCapLane(capRims, s.since, now)
		for _, rim in ipairs(capRims) do
			rim.need = rim.lane == capLane and math.min(rim.need or 0, 1) or 0
		end
	end
	local saved = PenalisePushers(rims, bots)
	local previous, sticky, info = DefendLaneRules.StickyRims(rims, bots, s.since, now, gather)
	for _, rim in ipairs(rims) do
		if info.gather ~= rim.lane and DefendLaneRules.FarGroupRim(rim) then
			rim.need = 0
		end
		-- A hero rim short of its need with no gather (StickyRims' heroShort, #294 game 136): the creep-only rims need
		-- nobody, so FreeIdleRims frees their bots (heroUnmet) and AssignRims sends them to the hero rim, not by
		-- nearest pair to a creep wave.
		if info.heroShort ~= nil and rim.creepOnly then
			rim.need = 0
		end
	end
	local plan = { info = info }
	local freedSticky
	previous, plan.freeBots, freedSticky = DefendLaneRules.FreeIdleRims(rims, bots, previous, sticky)
	for id in pairs(freedSticky or {}) do
		info.moved[id] = info.moved[id] or "heroes-free"
	end
	plan.assign, plan.count, plan.keep, plan.held, plan.switchWhy =
		DefendLaneRules.AssignRims(rims, bots, previous, s.heldHero, now)
	RestorePushers(saved)
	plan.holds, plan.unheld = {}, {}
	if plan.held == nil then
		plan.holds, plan.unheld = DefendLaneRules.MoveHold(rims, plan.assign, plan.count, s.since, now)
	end
	local t3Alive = {}
	for _, rim in ipairs(rims) do
		t3Alive[rim.lane] = rim.t3Alive
	end
	if capRims ~= nil and plan.held == nil then
		info.rimCap = DefendLaneRules.WindowCapStrip(capRims, plan.assign, plan.count, bots, s.since, capLane)
		info.rimCap.dead, info.rimCap.respawnLeft, info.rimCap.rims = s.window.dead, s.window.respawnLeft, #capRims
	end
	local before = {}
	for id, lane in pairs(plan.assign) do
		before[id] = lane
	end
	-- In a hero pull the pull's rim keeps its bots (PoolGroupRims' keepLane), and a bot's next heroes-pull move waits
	-- about 5 s (DefendPullHoldRules; maintainer decisions 2026-12-24, game 242 t=2764-2781). The hold runs before
	-- LoneRimHold, so a bot it keeps on a rim 3+ heroes walk to still waits at the T4s until two can go.
	local keepLane = plan.held ~= nil and plan.held.lane or nil
	plan.pooled, plan.poolSkips = DefendLaneRules.PoolGroupRims(rims, plan.assign, plan.count, bots, sticky, keepLane)
	plan.pullHolds, plan.pullEnds = DefendPullHoldRules.PullHold(rims, plan.assign, plan.count, s.since, bots, now, {
		pull = plan.held ~= nil,
		arriving = HeroesArriving,
		pooled = plan.pooled,
	})
	plan.loneHold, plan.loneRelease =
		DefendLaneRules.LoneRimHold(rims, plan.assign, plan.count, bots, plan.pooled, info.gather)
	info.pusherKept = 0
	for _, b in ipairs(bots) do
		if b.pusher and plan.assign[b.id] == nil then
			info.pusherKept = info.pusherKept + 1
		end
	end
	plan.moves = DefendLaneRules.RimMoves(s.since, plan.assign, now, {
		before = before,
		loneHold = plan.loneHold,
		moved = info.moved,
		pull = plan.held ~= nil,
		unheld = plan.unheld,
		t3Alive = t3Alive,
	})
	if plan.held ~= nil then
		info.kept, info.split, info.released = {}, {}, {}
	end
	return plan
end
-- Lone poke (#294, live game on 7132d75, 35:50; maintainer: "kotl is only one dire hero alive. he did not cast
-- illuminate to defend mid t3 and instead standing near ancient"). A bot LoneRimHold holds at the T4s, with a long-range
-- area spell ready, steps out to a spot from which the spell reaches the heroes or the wave at the held rim, casts and
-- walks back. t=2152-2171: Keeper of the Light held ~500 from the Ancient, ~1900 from Lina, Muerta and Visage at
-- the mid T3 (`[SHy-POKE] skip why=no-aim` every 5s): Illuminate travels 1550.
-- The spot is on the line from the held rim (DefendLaneRules' rim: behind our T3, or where it stood) toward our
-- Ancient, so the bot never walks past our tower toward them; within the spell's reach (less LONE_POKE_REACH_MARGIN)
-- of the aim; and at least LONE_POKE_HERO_DIST from every visible enemy hero (LONE_POKE_HERO_DIST_SPIRIT in Keeper's
-- Spirit Form, where the spirit channels Illuminate and Keeper can walk away). Of the spots that qualify, the one
-- furthest back (the safest). All four numbers are choices (the maintainer's 1200 / 1000).
DefendLaneRules.LONE_POKE_HERO_DIST = 1200
DefendLaneRules.LONE_POKE_HERO_DIST_SPIRIT = 1000
DefendLaneRules.LONE_POKE_REACH_MARGIN = 100
DefendLaneRules.LONE_POKE_STEP = 100
-- The aim: an enemy hero within LONE_POKE_TARGET_RADIUS of the rim (the nearest to it), else the held lane's creep
-- nearest to it. A choice.
DefendLaneRules.LONE_POKE_TARGET_RADIUS = 1200
-- The spells, keyed by the hero's short name: long-range area spells cast at a point without moving the hero. The
-- reach is read from the ability at run time: the special value `travel` (a wave that travels that far from the
-- hero), else the cast range. Which spells qualify follows the game-file notes of the hold-poke list (#380 / #381,
-- scripts/npc/heroes in pak01_dir.vpk, 7.42): Illuminate travels range 1550 (cast range 1800, radius 400), Powershot
-- arrow_range 3000, Shrapnel cast range 1800, Fissure 1600, Shadow Poison / Wild Axes / Blood Rite 1500, Wave of
-- Terror 1400. A spell whose reach is under LONE_POKE_HERO_DIST never finds a spot (why=out-of-reach).
DefendLaneRules.LONE_POKE_SPELLS = {
	keeper_of_the_light = { name = "keeper_of_the_light_illuminate", travel = "range" },
	windrunner = { name = "windrunner_powershot", travel = "arrow_range" },
	sniper = { name = "sniper_shrapnel" },
	earthshaker = { name = "earthshaker_fissure" },
	shadow_demon = { name = "shadow_demon_shadow_poison" },
	beastmaster = { name = "beastmaster_wild_axes" },
	bloodseeker = { name = "bloodseeker_blood_bath" },
	vengefulspirit = { name = "vengefulspirit_wave_of_terror" },
}
function DefendLaneRules.LonePokeHeroDist(spiritForm)
	return spiritForm and DefendLaneRules.LONE_POKE_HERO_DIST_SPIRIT or DefendLaneRules.LONE_POKE_HERO_DIST
end
local function PlaneDist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
-- The nearest enemy hero's distance from p (math.huge with none).
local function NearestHeroDist(p, heroes)
	local nearest = math.huge
	for _, h in ipairs(heroes or {}) do
		nearest = math.min(nearest, PlaneDist(p, h))
	end
	return nearest
end
-- May the bot cast from p: not past the rim toward the enemy (on the Ancient's side of the line through the rim at a
-- right angle to the rim-Ancient line, LONE_POKE_STEP of slack), the aim in reach, every hero minHeroDist away?
--   p, rim, ancient, aim  { x, y };  heroes  list of { x, y };  reach  the spell's reach;  minHeroDist  the hero rule
-- Returns ok, the nearest hero's distance.
function DefendLaneRules.LonePokeFrom(p, rim, ancient, aim, heroes, reach, minHeroDist)
	local heroDist = NearestHeroDist(p, heroes)
	local dx, dy = ancient.x - rim.x, ancient.y - rim.y
	local length = math.sqrt(dx * dx + dy * dy)
	if length > 0 and ((p.x - rim.x) * dx + (p.y - rim.y) * dy) / length < -DefendLaneRules.LONE_POKE_STEP then
		return false, heroDist
	end
	return PlaneDist(p, aim) <= reach - DefendLaneRules.LONE_POKE_REACH_MARGIN and heroDist >= minHeroDist, heroDist
end
-- The spot to poke from: every LONE_POKE_STEP on the line from the rim to the Ancient, the one furthest back that
-- LonePokeFrom allows. Returns x, y, the nearest hero's distance from it; or nil, why ("out-of-reach": no spot on the
-- line reaches the aim; "too-close": the spots that reach it are within minHeroDist of a hero), the nearest hero's
-- distance from the best spot in reach (-1 with none).
function DefendLaneRules.LonePokeSpot(rim, ancient, aim, heroes, reach, minHeroDist)
	local dx, dy = ancient.x - rim.x, ancient.y - rim.y
	local length = math.sqrt(dx * dx + dy * dy)
	local ux, uy = 0, 0
	if length > 0 then
		ux, uy = dx / length, dy / length
	end
	local steps = math.floor(length / DefendLaneRules.LONE_POKE_STEP)
	local inReachDist = -1
	for k = steps, 0, -1 do
		local d = k * DefendLaneRules.LONE_POKE_STEP
		local p = { x = rim.x + ux * d, y = rim.y + uy * d }
		local ok, heroDist = DefendLaneRules.LonePokeFrom(p, rim, ancient, aim, heroes, reach, minHeroDist)
		if ok then
			return p.x, p.y, heroDist
		end
		if PlaneDist(p, aim) <= reach - DefendLaneRules.LONE_POKE_REACH_MARGIN and heroDist > inReachDist then
			inReachDist = heroDist
		end
	end
	return nil, inReachDist >= 0 and "too-close" or "out-of-reach", inReachDist
end

-- Where the team holds while it waits for respawns or for more defenders (#294, game 122 49:04-50:20: Lone Druid and
-- Keeper of the Light held the siege group-up point 900 behind the Ancient, ~350 from the fountain, while the
-- tier-4 towers fell). At the standing T4s: their middle, HOLD_TO_ANCIENT closer to the Ancient (behind the towers).
-- nil when both T4s are down (the caller keeps its old point). HOLD_TO_ANCIENT is a choice.
DefendLaneRules.HOLD_TO_ANCIENT = 200
--   t4s      list of { x, y } (the standing T4s)
--   ancient  { x, y }
-- Returns x, y or nil.
function DefendLaneRules.T4HoldPoint(t4s, ancient)
	if t4s == nil or #t4s == 0 then
		return nil
	end
	local x, y = 0, 0
	for _, t in ipairs(t4s) do
		x, y = x + t.x, y + t.y
	end
	x, y = x / #t4s, y / #t4s
	if ancient ~= nil then
		local dx, dy = ancient.x - x, ancient.y - y
		local length = math.sqrt(dx * dx + dy * dy)
		if length > 0 then
			local step = math.min(DefendLaneRules.HOLD_TO_ANCIENT, length)
			x, y = x + dx / length * step, y + dy / length * step
		end
	end
	return x, y
end
-- While the sieged lane's T3 stands, the team waits on our high ground just behind it, not at the T4s (#294, live game
-- 213 39:31-40:05, maintainer: "the wait rule is correct. but primal beast and techies waited too far, no t3 were down
-- so they can't defend top t3 by chipping when that happened": `group-up lane=top siege=4 ... spot=t4` and
-- `hg-step step=group-up why=hold ancDist=341-371` while Huskar still hit the top T3 at 381 HP). T3_HOLD_BEHIND from the
-- T3 toward our Ancient: the high-ground hg-back spot (the rim, 250 behind the T3, plus 400), so a hero hitting the
-- T3 is one step away for the group-up's hit (its reach: max(700, attack range + 150)) and the tower covers the spot.
-- A choice from the existing hold-behind distances, not game data. nil without a T3 (the caller uses the T4 point).
DefendLaneRules.T3_HOLD_BEHIND = 650
--   t3       { x, y } of the sieged lane's standing T3 (nil: none)
--   ancient  { x, y }
-- Returns x, y or nil.
function DefendLaneRules.T3HoldPoint(t3, ancient)
	if t3 == nil then
		return nil
	end
	if ancient == nil then
		return t3.x, t3.y
	end
	local dx, dy = ancient.x - t3.x, ancient.y - t3.y
	local length = math.sqrt(dx * dx + dy * dy)
	if length <= 0 then
		return t3.x, t3.y
	end
	local step = math.min(DefendLaneRules.T3_HOLD_BEHIND, length)
	return t3.x + dx / length * step, t3.y + dy / length * step
end
-- Outnumbered at the T3 group-up spot (#294 item 46, night 12-23 fix). Game 242 t=2246-2258: Techies and Bloodseeker
-- held the top T3 spot (`group-up ... grouped=2 spot=t3`) with three enemy heroes at the rim; Bloodseeker left, Death
-- Prophet hit Techies from 2250 (`hit-hero-take target=techies`), and he died at 2258, 389 from the spot, while Wisp
-- (982 away) and Bloodseeker (1647) were still on their way. When the enemy heroes seen near the spot outnumber our
-- heroes near the bot, a bot near the spot falls back to the nearest ally behind it (nearer our Ancient than the spot,
-- within GROUP_UP_FALLBACK_REACH), else to the T4 point, and walks back once the numbers are even for
-- GROUP_UP_FALLBACK_LATCH seconds. All four numbers are choices: GROUP_UP_OUTNUMBERED_RADIUS about 3s of a hero's walk,
-- GROUP_UP_ALLY_RADIUS a fight's reach, GROUP_UP_FALLBACK_NEAR the group-up's own reach (AT_GROUP_POINT).
DefendLaneRules.GROUP_UP_OUTNUMBERED_RADIUS = 1000
DefendLaneRules.GROUP_UP_ALLY_RADIUS = 800
DefendLaneRules.GROUP_UP_FALLBACK_REACH = 3000
DefendLaneRules.GROUP_UP_FALLBACK_LATCH = 3
DefendLaneRules.GROUP_UP_FALLBACK_NEAR = 1200
--   s  { enemies = enemy heroes seen near the spot or the bot, allies = our heroes within GROUP_UP_ALLY_RADIUS of the bot (it
--      counted), spot / ancient / bot = { x, y }, behind = list of { x, y } (our other heroes further than
--      GROUP_UP_ALLY_RADIUS from the bot), t4 = { x, y } (the T4 group point), latchUntil, now }
-- Returns nil (hold the spot as before), or the point to fall back to and "ally" | "t4"; the third answer is true when
-- the bot is outnumbered now (the caller then sets latchUntil = now + GROUP_UP_FALLBACK_LATCH).
function DefendLaneRules.GroupUpFallback(s)
	local outnumbered = (s.enemies or 0) > (s.allies or 0)
	local latched = s.latchUntil ~= nil and s.now ~= nil and s.now < s.latchUntil
	local function dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	-- A walker far from the spot walks on; once falling back, the bot keeps going while the latch runs.
	local near = s.bot ~= nil and s.spot ~= nil and dist(s.bot, s.spot) <= DefendLaneRules.GROUP_UP_FALLBACK_NEAR
	if not latched and not (outnumbered and near) then
		return nil, nil, outnumbered
	end
	local best, bestDist = nil, math.huge
	if s.bot ~= nil and s.spot ~= nil and s.ancient ~= nil then
		local spotDist = dist(s.spot, s.ancient)
		for _, ally in ipairs(s.behind or {}) do
			local d = dist(ally, s.bot)
			if dist(ally, s.ancient) < spotDist and d <= DefendLaneRules.GROUP_UP_FALLBACK_REACH and d < bestDist then
				best, bestDist = ally, d
			end
		end
	end
	if best ~= nil then
		return best, "ally", outnumbered
	end
	if s.t4 ~= nil then
		return s.t4, "t4", outnumbered
	end
	return nil, nil, outnumbered
end
-- May a bot waiting at the T3 group-up spot hit an enemy hero in reach (hg-step why=enemy-in-reach)? Not while the enemy
-- heroes at that rim or near it outnumber ours there (#294 item 46, game 245 t=1088: Techies, 931 from the spot, hit
-- Death Prophet with four heroes on the way to the top rim (`heroesSeen=4 heroEta=5`) against two of ours; dead at 1095).
-- An outnumbered read lasts GROUP_UP_FALLBACK_LATCH seconds.
--   s  { nearHeroes = enemy heroes seen near the spot or the bot, rimHeroes = those at the rim, heroesOnWay / heroEta =
--      the rim's heroes on the way (as HgFightLeash), allies = our heroes at the rim, holdUntil, now }
-- Returns true when it may hit, the enemy heroes counted, and true when it is outnumbered now (the caller then sets
-- holdUntil = now + GROUP_UP_FALLBACK_LATCH).
function DefendLaneRules.GroupUpHitOk(s)
	local onWay = HeroesNear(s.heroEta) and (s.heroesOnWay or 0) or 0
	local heroes = math.max(s.nearHeroes or 0, s.rimHeroes or 0, onWay)
	local outnumbered = heroes > (s.allies or 1)
	local held = s.holdUntil ~= nil and s.now ~= nil and s.now < s.holdUntil
	return not outnumbered and not held, heroes, outnumbered
end
-- No fountain TP out of the base while it needs the bot (#294, game 245 t=2004-2006: Io and Techies TP'd from the
-- fountain to the mid outpost while the top rim read `need=5 ... heroesSeen=4 heroEta=8`; both walked back and died at
-- t=2020). Held when the base assignment names the bot for a rim that is not idle (RimIdle), or when RIM_GROUP_HEROES
-- enemy heroes are at a rim or reach it within LONE_HOLD_HERO_ETA. A landing within FOUNTAIN_TP_HOME of our Ancient
-- stays in the base (the reach of the base-siege TP hold, ability_item_usage_generic.lua TpHoldReason; a choice).
DefendLaneRules.FOUNTAIN_TP_HOME = 5000
--   s  { landDist = the landing's distance to our Ancient, rim = the bot's assigned rim (nil: none), rims = { [lane] =
--      rim } }
-- Returns nil (go), or "base-assigned" | "heroes-at-rim", the rim's lane and the enemy heroes counted there.
function DefendLaneRules.FountainTpHold(s)
	local function heroesAt(rim)
		return math.max(rim.heroes or 0, HeroesNear(rim.heroEta) and rim.heroesOnWay or 0)
	end
	if s.landDist ~= nil and s.landDist <= DefendLaneRules.FOUNTAIN_TP_HOME then
		return nil
	end
	if s.rim ~= nil and not DefendLaneRules.RimIdle(s.rim) then
		return "base-assigned", s.rim.lane, heroesAt(s.rim)
	end
	local lane, most = nil, 0
	for _, rim in pairs(s.rims or {}) do
		local heroes = heroesAt(rim)
		if heroes > most then
			lane, most = rim.lane, heroes
		end
	end
	if most >= DefendLaneRules.RIM_GROUP_HEROES then
		return "heroes-at-rim", lane, most
	end
	return nil
end
-- Is a bot already at the siege (it fights there instead of grouping up)? Within SIEGE_REACH of the siege building
-- and not at the group point: a group point at the T4s can be within that reach of a T3 or barracks siege
-- (game 122: the siege at 4336,4183 and 4702,3824), and a bot holding there is grouping, not fighting.
-- AT_GROUP_POINT is the group-up's own reach (it hits an enemy hero within 1200 of the point), so a bot that steps
-- out to hit one does not drop the group-up.
DefendLaneRules.SIEGE_REACH = 1800
DefendLaneRules.AT_GROUP_POINT = 1200
function DefendLaneRules.AtSiege(botToSiege, botToPoint)
	if (botToSiege or math.huge) > DefendLaneRules.SIEGE_REACH then
		return false
	end
	return botToPoint == nil or botToPoint > DefendLaneRules.AT_GROUP_POINT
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

-- The enemy heroes a rim counts with against another lane's pull: the ones at it, or for a lane rim a group
-- (RIM_GROUP_HEROES or more on the way) whose nearest hero reaches it within MOVE_HERO_ETA seconds. Game 251 t=2832:
-- one hero stood at the top rim and four were 2 s from the mid rim (`lane=mid ... heroes=0 why=pushed heroesSeen=4
-- heroEta=2`). The pull compared 1 with 0 and took all five bots off mid; at t=2838 they were sent back. Over games 242
-- to 251, 7 of the 8 pulls off a rim that a bigger group was about to reach were undone within 10 s, against 9 of 58
-- other pulls between lanes.
function DefendLaneRules.PullHeroes(rim)
	local heroes, onWay = rim.heroes or 0, rim.heroesOnWay or 0
	if
		rim.lane ~= "base"
		and onWay >= DefendLaneRules.RIM_GROUP_HEROES
		and rim.heroEta ~= nil
		and rim.heroEta < DefendLaneRules.MOVE_HERO_ETA
	then
		return math.max(heroes, onWay)
	end
	return heroes
end
-- pick: the lane rim the heroes at the rims choose (nil: none, only a hold runs); pulled: its lane, or the held one.
-- Returns pick, or the lane rim with more heroes by PullHeroes: { lane, why, heroes = that count, atRim, over = pulled }.
local function PickWithGroups(rims, pick, pulled)
	local most = 0
	for _, rim in ipairs(rims) do
		if rim.lane == pulled then
			most = DefendLaneRules.PullHeroes(rim)
		end
	end
	if pick ~= nil and most > (pick.heroes or 0) then
		pick = { lane = pick.lane, why = pick.why, heroes = most, atRim = pick.heroes or 0 }
	end
	for _, rim in ipairs(rims) do
		local heroes = DefendLaneRules.PullHeroes(rim)
		if rim.lane ~= "base" and rim.lane ~= pulled and heroes > most then
			pick = { lane = rim.lane, why = "heroes", heroes = heroes, atRim = rim.heroes or 0, over = pulled }
			most = heroes
		end
	end
	return pick
end

-- Which hero rim the team takes (#294 tie: the base rim wins; #295: keep the last one).
--   rims   list of { lane, why, heroes, heroesOnWay, heroEta }
--   held   { lane, at, heroes, count } from the last pick, or nil
--   now    game time
-- Between lane rims a group about to reach one counts too (PullHeroes); against the base rim only the heroes at a rim
-- do, because the heroes at the Ancient come first. A group alone starts no pull (StickyRims' gather sends the bots).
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
	local pulled = best ~= nil and best.lane or holding and held.lane or nil
	if pulled ~= nil and pulled ~= "base" and not (holding and held.lane == "base") then
		best = PickWithGroups(rims, best, pulled)
	end
	local toBase = best ~= nil and best.lane == "base"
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
			if best ~= nil and best.lane == held.lane then
				return best, "heroes", now -- its group is about to reach it
			end
			local stored = not toBase and held.count or held.heroes or 0
			if best ~= nil and (best.heroes or 0) - stored >= DefendLaneRules.HERO_RIM_MARGIN then
				return best, "more-heroes", now
			end
			local kept = held.count or held.heroes or 0
			return { lane = held.lane, heroes = kept, atRim = held.heroes, over = held.over, why = "heroes" },
				"hold",
				held.at
		end
		if best ~= nil and best.lane ~= heldRim.lane then
			local heldHeroes = toBase and (heldRim.heroes or 0) or DefendLaneRules.PullHeroes(heldRim)
			local extra = (best.heroes or 0) - heldHeroes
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

-- The high-ground zone rule (#294, maintainer 2026-12-19: "yes please try to build high ground rule"). Inside our
-- high ground the base defence follows one zone instead of a spot per lane: game 210 (56:00-56:25) Huskar defended the
-- Ancient alone and paced between the creeps on it and his spot while the rest of the wave hit the T4s; game 208
-- (30:15-31:27) Primal Beast stood at an empty top T3. The zone is the area inside our T3 line plus HG_ZONE_FRONT in
-- front of each T3 spot (standing or fallen: defend.lua Tier3Spot). Map-scale choices, not game data:
--   HG_ZONE_FRONT    a wave hitting a T3 stands within this of it
--   HG_ZONE_NEAR     an enemy hero this close to a T3 spot is near the zone (about 8s of walk at HERO_SPEED)
--   HG_HERO_LATCH    the zone's hero states last this long after the last sighting that made them (seen or last seen
--                    in the fog: the sighting's own time, so a hero 3s in the fog still counts)
--   HG_TARGET_LATCH  a sweeping bot keeps its creep target this long (or until it dies)
--   HG_GROUP_RADIUS  in the heroes state the bots hit only the creeps this close to them (the group)
--   HG_SIEGE_PICK    a siege / mega creep, or a creep on the Ancient, wins over a nearer creep up to this much nearer
--   HG_SWEEP_REACH   a zone creep this close keeps a bot's defend floor and its rim from the idle release
DefendLaneRules.HG_ZONE_FRONT = 800
DefendLaneRules.HG_ZONE_NEAR = 2500
DefendLaneRules.HG_HERO_LATCH = 10
DefendLaneRules.HG_TARGET_LATCH = 2
DefendLaneRules.HG_GROUP_RADIUS = 600
DefendLaneRules.HG_SIEGE_PICK = 600
DefendLaneRules.HG_SWEEP_REACH = 2500
-- The zone from our Ancient and the T3 spots ({x, y} each; a lane whose T3 was never seen is left out). nil without
-- an Ancient or a T3 spot.
function DefendLaneRules.HgZone(ancient, spots)
	if ancient == nil then
		return nil
	end
	local zone = { ancient = { x = ancient.x, y = ancient.y }, spots = {} }
	for _, spot in ipairs(spots or {}) do
		zone.spots[#zone.spots + 1] = { x = spot.x, y = spot.y, reach = PlaneDist(spot, ancient) }
	end
	if #zone.spots == 0 then
		return nil
	end
	return zone
end
-- Where a point is: "inside" (past the T3 line: no further from our Ancient than the T3 spot nearest to it),
-- "front" (within HG_ZONE_FRONT of a T3 spot), "near" (within HG_ZONE_NEAR of one), or nil (outside).
function DefendLaneRules.HgZonePlace(zone, p)
	if zone == nil or p == nil then
		return nil
	end
	local nearest, nearestDist = nil, math.huge
	for _, spot in ipairs(zone.spots) do
		local d = PlaneDist(spot, p)
		if d < nearestDist then
			nearest, nearestDist = spot, d
		end
	end
	if PlaneDist(zone.ancient, p) <= nearest.reach then
		return "inside"
	end
	if nearestDist <= DefendLaneRules.HG_ZONE_FRONT then
		return "front"
	end
	if nearestDist <= DefendLaneRules.HG_ZONE_NEAR then
		return "near"
	end
	return nil
end
-- A creep in the zone: inside or in front of a T3.
function DefendLaneRules.InHgZone(zone, p)
	local place = DefendLaneRules.HgZonePlace(zone, p)
	return place == "inside" or place == "front"
end
-- The zone's state for the team:
--   "heroes"  an enemy hero past a T3 (inside) within HG_HERO_LATCH: the base defenders group where those heroes stand
--   "lanes"   an enemy hero at a T3 front or near the zone within HG_HERO_LATCH, none inside: the per-lane rims as
--             before, so the bots group at that lane before the heroes arrive
--   "sweep"   no enemy hero in or near the zone for HG_HERO_LATCH: every base defender hits the zone creep nearest to
--             it, whatever its lane
-- Both hero states end only HG_HERO_LATCH seconds after the last sighting, so a hero who steps into the fog, or one
-- that flickers in and out of sight, does not flip the state (the Huskar back-and-forth at 56:32 was such a switch).
--   insideAt / nearAt  game time of the latest sighting inside / in or near the zone (nil: none)
-- Returns the state and why ("hero-inside" | "hero-near" | "no-heroes").
function DefendLaneRules.HgZoneMode(insideAt, nearAt, now)
	if insideAt ~= nil and now - insideAt < DefendLaneRules.HG_HERO_LATCH then
		return "heroes", "hero-inside"
	end
	if nearAt ~= nil and now - nearAt < DefendLaneRules.HG_HERO_LATCH then
		return "lanes", "hero-near"
	end
	return "sweep", "no-heroes"
end
-- A zone state lasts at least HG_STATE_MIN from the switch into it before the zone steps down (heroes -> lanes or sweep,
-- lanes -> sweep); a step up (sweep -> lanes -> heroes) is at once (#294 item 40, night 12-23 fix). Game 242: Radiant
-- had 36 hg-zone switches, 7 of them a step down within 10s of the switch before (t=1810 lanes, 1817 sweep, 1819 lanes,
-- 1829 sweep; 2557 lanes, 2559 sweep; 2330 heroes, 2340 sweep; 2589 heroes, 2598 sweep; 2810 lanes, 2817 sweep).
-- HgZoneMode's latch runs from the last sighting, which can be older than the switch (2598: a sighting 1s old at
-- 2589), and a hero seen near for a moment after the heroes state ended started a second latch. HG_STATE_MIN is
-- HG_HERO_LATCH plus a 2s margin (one read a second, game times printed rounded), a choice.
DefendLaneRules.HG_STATE_MIN = 12
DefendLaneRules.HG_STATE_RANK = { sweep = 0, lanes = 1, heroes = 2 }
--   mode / why  HgZoneMode's read; current / at  the state the team is in and since when (nil: none yet)
-- Returns the state to use, its why ("hold" while a step down waits) and, while it waits, { want = the state the read
-- asks for, left = seconds until it may step down }.
function DefendLaneRules.HgZoneHold(mode, why, current, at, now)
	local rank = DefendLaneRules.HG_STATE_RANK
	if current == nil or at == nil or mode == current or (rank[mode] or 0) > (rank[current] or 0) then
		return mode, why, nil
	end
	local held = now - at
	if held >= 0 and held < DefendLaneRules.HG_STATE_MIN then
		return current, "hold", { want = mode, left = DefendLaneRules.HG_STATE_MIN - held }
	end
	return mode, why, nil
end
-- The team's zone read, once a second (defend.lua BaseAssignment): the enemy heroes' sightings, kept in memo so the
-- latches outlive the sighting that started them (the engine keeps only each hero's latest sighting: a hero seen inside,
-- then at the T3 front a second later, must still hold the heroes state).
--   sightings  list of { x, y, age } (age: seconds since seen)
--   memo       { insideAt, nearAt, point, mode, at } kept by the caller between reads (updated in place; mode / at: the
--              team's state and since when, HgZoneHold)
-- Returns the state, why, and { heroes = fresh sightings inside, near = fresh sightings in or near the zone, point =
-- the heroes state's threat point: the centre of the fresh sightings inside, else of those at a T3 front, else the
-- last inside centre; nil outside the heroes state; switched = true on a switch, with from = the state before (nil: the
-- first read), since = its seconds (nil: none) and dir = "up" | "down" | "first"; hold = HgZoneHold's wait (nil: none) }.
-- Fresh: seen within HG_HERO_LATCH.
function DefendLaneRules.HgZoneRead(zone, sightings, memo, now)
	local inside, front, near = { n = 0, x = 0, y = 0 }, { n = 0, x = 0, y = 0 }, 0
	for _, s in ipairs(sightings or {}) do
		local place = DefendLaneRules.HgZonePlace(zone, s)
		local age = s.age or math.huge
		local fresh = age < DefendLaneRules.HG_HERO_LATCH
		if place ~= nil then
			memo.nearAt = math.max(memo.nearAt or -math.huge, now - age)
			near = near + (fresh and 1 or 0)
		end
		if place == "inside" then
			memo.insideAt = math.max(memo.insideAt or -math.huge, now - age)
		end
		local sum = place == "inside" and inside or place == "front" and front or nil
		if fresh and sum ~= nil then
			sum.n, sum.x, sum.y = sum.n + 1, sum.x + s.x, sum.y + s.y
		end
	end
	if inside.n > 0 then
		memo.point = { x = inside.x / inside.n, y = inside.y / inside.n }
	end
	local rawMode, rawWhy = DefendLaneRules.HgZoneMode(memo.insideAt, memo.nearAt, now)
	local mode, why, hold = DefendLaneRules.HgZoneHold(rawMode, rawWhy, memo.mode, memo.at, now)
	local switch = { switched = memo.mode ~= mode, from = memo.mode, hold = hold }
	if switch.switched then
		local rank = DefendLaneRules.HG_STATE_RANK
		switch.since = memo.at ~= nil and now - memo.at or nil
		switch.dir = memo.mode == nil and "first" or ((rank[mode] or 0) > (rank[memo.mode] or 0) and "up" or "down")
		memo.mode, memo.at = mode, now
	end
	local point = nil
	if mode == "heroes" then
		if inside.n > 0 then
			point = memo.point
		elseif front.n > 0 then
			point = { x = front.x / front.n, y = front.y / front.n }
		else
			point = memo.point
		end
	end
	switch.heroes, switch.near, switch.point = inside.n, near, point
	return mode, why, switch
end
-- The creep a zone defender hits: the nearest, except that a priority creep (siege / mega, or one hitting the Ancient)
-- up to HG_SIEGE_PICK further wins. The last pick is kept HG_TARGET_LATCH seconds while it is still a candidate (alive,
-- in the zone, and within the radius the caller used).
--   cands  list of { key = <any>, dist = distance to the bot, prio = true for a priority creep }
--   memo   the last pick { key, at } (nil: none)
-- Returns the candidate (nil: none), the new memo, and true when the last pick was kept.
function DefendLaneRules.HgSweepTarget(cands, memo, now)
	cands = cands or {}
	if memo ~= nil and now - (memo.at or -math.huge) < DefendLaneRules.HG_TARGET_LATCH then
		for _, c in ipairs(cands) do
			if c.key == memo.key then
				return c, memo, true
			end
		end
	end
	local nearest = nil
	for _, c in ipairs(cands) do
		if nearest == nil or c.dist < nearest.dist then
			nearest = c
		end
	end
	if nearest == nil then
		return nil, nil, false
	end
	local pick = nearest
	if not nearest.prio then
		for _, c in ipairs(cands) do
			if
				c.prio
				and c.dist <= nearest.dist + DefendLaneRules.HG_SIEGE_PICK
				and (not pick.prio or c.dist < pick.dist)
			then
				pick = c
			end
		end
	end
	return pick, { key = pick.key, at = now }, false
end
-- In the sweep state a zone creep within HG_SWEEP_REACH of a bot (or a rim) keeps the bot's defend floor and the rim
-- from the idle release; with none that close (or no zone creep) the idle rules apply as before.
function DefendLaneRules.HgSweepHolds(mode, nearestDist)
	return mode == "sweep" and nearestDist ~= nil and nearestDist <= DefendLaneRules.HG_SWEEP_REACH
end

return DefendLaneRules
