-- Pure rules for the laning "step up to a dying creep" (#386 item 2, maintainer live game 122: "when laning, bot detect
-- nearby ally/enemy creeps with HP <50% and move near it until attack range to prepare for last hit. but keep in mind to
-- keep safe distance with enemy heroes"). No API calls: the API side (lane_lh_prep.lua) passes plain tables, so
-- tests/test_lane_lh_prep_rules.lua can check them.
-- Game 122: 178 of 216 [SHy-LH] missed lines had walk=1 and 90 walk-skip why=too-late at 595-842 from the creep: the
-- bots waited at the stand-off spot (the lane front less max(attack range, enemy range)) and the walk-in came too late.
-- The old wait spot (LaneTowerRules.CreepWaitSpot) only moved short-range heroes (range 425 or less) to enemy creeps
-- within 2.5 hits; it stays a subset of this rule.
local PrepRules = {}

-- A creep under this share of its max HP is worth standing by: an enemy creep for the last hit, one of ours for the
-- deny (a lane creep can be denied under 50% HP).
PrepRules.PREP_HP = 0.5
-- The old short-range wait spot: an enemy creep within this many of the bot's hits.
PrepRules.SHORT_HITS = 2.5
-- Not a creep this close to an enemy tower (the old wait spot's 750).
PrepRules.TOWER_DIST = 750
-- The spot is inside the attack-range edge on the bot's side: attack range + the creep's bounding radius - IN_RANGE_PAD
-- from the creep's center (maintainer, live game 170: "stand at the attack range edge with some buff (eg -50 range)").
-- Before it was + 40 (EDGE_PAD), outside reach: every hit from the spot began with a short walk (game 169: Sniper's
-- orders from the spot read dist=600-640 with range=550, walk=1). Whether the engine adds the hero's hull to the reach is
-- unverified (docs/LANING_LH_DENY_IMPROVEMENT.md); 50 inside the range + creep hull is in reach either way.
PrepRules.IN_RANGE_PAD = 50
-- Guard for melee and short range: the spot keeps at least both hulls + MIN_GAP from the creep's center, so a melee hero
-- does not stand on the creep (body-blocking it or the wave). 60 is a little over a hero hull (GetBoundingRadius, ~24)
-- of free ground between the two hulls.
PrepRules.MIN_GAP = 60

local function dist2(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

-- Distance from the creep's center to the spot. attackRange, creepBound, heroBound: GetAttackRange and the two units'
-- GetBoundingRadius.
function PrepRules.SpotDist(attackRange, creepBound, heroBound)
	local creepHull = math.max(0, creepBound or 0)
	local inRange = (attackRange or 0) + creepHull - PrepRules.IN_RANGE_PAD
	return math.max(inRange, creepHull + math.max(0, heroBound or 0) + PrepRules.MIN_GAP)
end
-- An enemy hero is kept this much farther from the spot than his attack range. A melee hero counts as range MELEE_REACH:
-- one step of his toward the spot (a plain margin for his move speed, not a computed chase). 150 until live game 180
-- (maintainer: "just stand by outside visible enemy attack range + safe distance (eg 100), and keep as close to the dying
-- creep when last hitting").
PrepRules.SAFE_PAD = 100
PrepRules.MELEE_REACH = 350
-- A melee laner going for a last hit keeps only the enemy hero's attack range (no SAFE_PAD) while its HP is at
-- MELEE_PAD_HP or more (maintainer, game 172: "we can try melee hero attack range without +150 and let's see if that
-- put them in danger"). Game 171: all 14 of Wraith King's last-hit lh-prep lines had creeps=0; the spot was moved back
-- by this hero margin (safe=part, MudBot's Lion / Crystal Maiden 512-786 from it with 750 needed), and 52% of his
-- orders started 150+ outside his range. Denies and ranged laners keep the pad. MELEE_RANGE: attack range at or
-- below this is melee (melee heroes are 150-250 in the 7.42 hero files; ranged start at 300+).
PrepRules.MELEE_PAD_HP = 0.6
PrepRules.MELEE_RANGE = 250
-- When the spot is not safe, points on the line from it back to the bot are tried every LINE_STEP; a point within
-- LINE_STEP of the bot gains nothing over the stand-off spot.
PrepRules.LINE_STEP = 50
-- Enemy lane creeps (#386, sparring game vs mudbot: t=397 and t=408 Sniper walked to deny our siege creep among the
-- enemy wave, dist=876 / 686 safe=yes, and 1-3 creeps hit him): a creep that would take the bot as its target at the
-- spot (no target now, the bot already, or the creep the bot goes for, which dies) keeps the spot this far past its
-- acquisition range (LaneTowerRules.AggroAcquire: 500 melee, 600 ranged, 800 siege; the creep-aggro step's pad).
PrepRules.CREEP_PAD = 50

-- Step up at all? hp: the bot's HP share (the old rule's LaneTowerRules.STANDOFF_HP gate, passed in); onBot: enemy lane
-- creeps hitting the bot now (2+ is creep aggro: lane_aggro_step.lua's business). Returns ok, why.
function PrepRules.Gate(hp, minHp, onBot)
	if (hp or 0) < (minHp or 0) then
		return false, "hp"
	end
	if (onBot or 0) >= 2 then
		return false, "aggro"
	end
	return true
end

-- creeps: { kind ("lh" | "deny"), hp, hpShare, dist (bot to creep), nearTower (within TOWER_DIST of an enemy tower),
-- blocked (its spot is in the tower-exit zone or a deep tower's reach) }; s: { shortRange (the bot's attack range is
-- 425 or less), damage (the bot's attack damage) }. Returns the index of the nearest creep worth standing by, or nil.
function PrepRules.Pick(creeps, s)
	local best = nil
	for index, creep in ipairs(creeps or {}) do
		local low = (creep.hpShare or 1) < PrepRules.PREP_HP
		if not low and s ~= nil and s.shortRange and creep.kind == "lh" then
			low = (creep.hp or math.huge) <= (s.damage or 0) * PrepRules.SHORT_HITS
		end
		if low and (creep.hp or 0) > 0 and not creep.nearTower and not creep.blocked then
			if best == nil or (creep.dist or math.huge) < (creeps[best].dist or math.huge) then
				best = index
			end
		end
	end
	return best
end

-- Which creep to stand by (maintainer, live game 178 11:36: "WK also stand far behind melee creep; near ranged/siege
-- creep. and not coming to dying creep for last hit"). Game 178 t=689-702: Wraith King's lh-prep took the nearest
-- creep, our siege creep at 39% (`lh-prep creep=goodguys_siege kind=deny dist=439`), and stood by it 5.8 s while two
-- enemy creeps died at the melee line 760 away (`walk-skip why=too-late dist=760/762`). Now the candidate that dies
-- soonest (its HP over the damage per second its attackers put on it, creep.dps) is taken; a deny counts DENY_MARGIN s
-- later than it is, so it wins only when it dies that much sooner than the best last hit. A candidate nobody hits
-- (dps 0) is left while another one takes damage; with no damage on any of them the nearest one stays the pick.
PrepRules.DENY_MARGIN = 1.5

local function isCandidate(creep, s)
	local low = (creep.hpShare or 1) < PrepRules.PREP_HP
	if not low and s ~= nil and s.shortRange and creep.kind == "lh" then
		low = (creep.hp or math.huge) <= (s.damage or 0) * PrepRules.SHORT_HITS
	end
	return low and (creep.hp or 0) > 0 and not creep.nearTower and not creep.blocked
end

-- Seconds until the creep dies to the damage on it now (nil: nobody hits it).
function PrepRules.Death(creep)
	if (creep.dps or 0) <= 0 then
		return nil
	end
	return (creep.hp or 0) / creep.dps
end

local function effectiveDeath(creep)
	local death = PrepRules.Death(creep)
	if death == nil then
		return nil
	end
	return death + (creep.kind == "deny" and PrepRules.DENY_MARGIN or 0)
end

-- creeps: as Pick, plus dps (damage per second on it now, 0 or nil: none). Returns index, why, death:
-- why "only" (one candidate), "soonest" (dies first, deny margin counted), "lh-first" (a deny dies sooner but not by
-- DENY_MARGIN, so the last hit is taken), "nearest" (no candidate takes damage: the old nearest pick); death: the
-- pick's seconds to die (nil: not hit). nil when there is no candidate.
function PrepRules.PickSoonest(creeps, s)
	local list = {}
	local anyDamage = false
	for index, creep in ipairs(creeps or {}) do
		if isCandidate(creep, s) then
			list[#list + 1] = index
			if (creep.dps or 0) > 0 then
				anyDamage = true
			end
		end
	end
	if #list == 0 then
		return nil
	end
	if #list == 1 then
		return list[1], "only", PrepRules.Death(creeps[list[1]])
	end
	if not anyDamage then
		local best = PrepRules.Pick(creeps, s)
		return best, "nearest", nil
	end
	local best, bestEff, rawBest, rawDeath = nil, math.huge, nil, math.huge
	for _, index in ipairs(list) do
		local creep = creeps[index]
		local eff = effectiveDeath(creep)
		if eff ~= nil then
			if eff < bestEff or (eff == bestEff and (creep.dist or 0) < (creeps[best].dist or 0)) then
				best, bestEff = index, eff
			end
			local death = PrepRules.Death(creep)
			if death < rawDeath then
				rawBest, rawDeath = index, death
			end
		end
	end
	local why = "soonest"
	if rawBest ~= best and creeps[rawBest].kind == "deny" and creeps[best].kind == "lh" then
		why = "lh-first"
	end
	return best, why, PrepRules.Death(creeps[best])
end

-- A second candidate this close to the pick (creep centers) is covered from one spot (game 178: the melee clash line).
PrepRules.COVER_DIST = 450
-- The spot moves toward the other creep in these steps, at most half the way, while the pick stays within the bot's
-- attack range + COVER_REACH_PAD of it.
PrepRules.COVER_STEP = 25
PrepRules.COVER_REACH_PAD = 60

-- The other candidate to cover with the pick: the soonest-dying one (deny margin counted; any candidate when no damage
-- info) within COVER_DIST of the picked creep. creeps need x, y. Returns its index or nil.
function PrepRules.Partner(creeps, pick, s)
	local picked = creeps[pick]
	if picked == nil or picked.x == nil then
		return nil
	end
	local best, bestEff = nil, math.huge
	for index, creep in ipairs(creeps or {}) do
		if index ~= pick and creep.x ~= nil and isCandidate(creep, s) then
			if dist2(creep.x, creep.y, picked.x, picked.y) <= PrepRules.COVER_DIST then
				local eff = effectiveDeath(creep) or (1000 + (creep.dist or 0))
				if eff < bestEff then
					best, bestEff = index, eff
				end
			end
		end
	end
	return best
end

-- The spot pulled from spot toward the other creep (other: { x, y }), at most half the way, keeping the picked creep
-- (picked: { x, y }) within reach (the bot's attack range + COVER_REACH_PAD). A spot already out of reach stays.
function PrepRules.CoverSpot(spot, picked, other, reach)
	local total = dist2(spot.x, spot.y, other.x, other.y)
	if total <= PrepRules.COVER_STEP or dist2(spot.x, spot.y, picked.x, picked.y) > reach then
		return { x = spot.x, y = spot.y }
	end
	local ux, uy = (other.x - spot.x) / total, (other.y - spot.y) / total
	local best = { x = spot.x, y = spot.y }
	local moved = PrepRules.COVER_STEP
	while moved <= total / 2 do
		local x, y = spot.x + ux * moved, spot.y + uy * moved
		if dist2(x, y, picked.x, picked.y) > reach then
			break
		end
		best = { x = x, y = y }
		moved = moved + PrepRules.COVER_STEP
	end
	return best
end

-- The pad kept past an enemy hero's attack range: 0 for a melee bot (botRange <= MELEE_RANGE) going for a last hit
-- (kind "lh") at MELEE_PAD_HP or more, else SAFE_PAD.
function PrepRules.HeroPad(botRange, kind, hp)
	if (botRange or 0) <= PrepRules.MELEE_RANGE and kind == "lh" and (hp or 0) >= PrepRules.MELEE_PAD_HP then
		return 0
	end
	return PrepRules.SAFE_PAD
end

-- How far an enemy hero with this attack range must stay from the spot (pad: HeroPad, nil: SAFE_PAD).
function PrepRules.HeroNeed(range, pad)
	return math.max(range or 0, PrepRules.MELEE_REACH) + (pad or PrepRules.SAFE_PAD)
end

-- How far an enemy lane creep that would target the bot must stay from the spot (acquire: its acquisition range).
function PrepRules.CreepNeed(acquire)
	return (acquire or 600) + PrepRules.CREEP_PAD
end

local function safeAt(x, y, heroes, creeps, pad)
	for _, hero in ipairs(heroes or {}) do
		if dist2(x, y, hero.x, hero.y) <= PrepRules.HeroNeed(hero.range, pad) then
			return false
		end
	end
	for _, creep in ipairs(creeps or {}) do
		if dist2(x, y, creep.x, creep.y) <= PrepRules.CreepNeed(creep.acquire) then
			return false
		end
	end
	return true
end

-- Enemy lane creeps (creeps: { x, y, acquire }) that would target the bot at this point.
function PrepRules.CreepsAt(point, creeps)
	local count = 0
	for _, creep in ipairs(creeps or {}) do
		if dist2(point.x, point.y, creep.x, creep.y) <= PrepRules.CreepNeed(creep.acquire) then
			count = count + 1
		end
	end
	return count
end

-- Which way the spot lies from the creep: toward the bot ("bot"), or toward our fountain ("fountain") when the bot
-- stands farther from our fountain than the creep (#386 sparring game: a bot left on the enemy side of the wave after a
-- harass got its spot on that side too). Fountain distances of the bot and the creep.
function PrepRules.Anchor(botFountainDist, creepFountainDist)
	if (botFountainDist or 0) > (creepFountainDist or 0) then
		return "fountain"
	end
	return "bot"
end

-- Where to stand. bot, spot: { x, y }; heroes: { x, y, range } for each visible enemy hero near; creeps (optional):
-- { x, y, acquire } for each enemy lane creep that would target the bot (see CREEP_PAD). Returns { x, y, safe = "yes" }
-- for the spot itself, { x, y, safe = "part" } for the safe point on the line from the spot back to the bot nearest
-- the spot, or nil (no safe point that gains ground: keep the stand-off spot). pad: the hero pad (HeroPad), nil: SAFE_PAD.
-- around (optional, ArcSpot): first a safe point still in range of the creep ({ safe = "arc" }).
function PrepRules.SafeSpot(bot, spot, heroes, creeps, pad, around)
	if safeAt(spot.x, spot.y, heroes, creeps, pad) then
		return { x = spot.x, y = spot.y, safe = "yes" }
	end
	if around ~= nil then
		local arc = PrepRules.ArcSpot(spot, around, heroes, creeps, pad)
		if arc ~= nil then
			return arc
		end
	end
	local total = dist2(bot.x, bot.y, spot.x, spot.y)
	if total <= PrepRules.LINE_STEP then
		return nil
	end
	local ux, uy = (bot.x - spot.x) / total, (bot.y - spot.y) / total
	local back = PrepRules.LINE_STEP
	while back < total - PrepRules.LINE_STEP do
		local x, y = spot.x + ux * back, spot.y + uy * back
		if safeAt(x, y, heroes, creeps, pad) then
			return { x = x, y = y, safe = "part" }
		end
		back = back + PrepRules.LINE_STEP
	end
	return nil
end

-- In reach of the creep but not where the edge spot is (live game 180, the maintainer's "keep as close to the dying creep
-- when last hitting"): when the edge spot is inside an enemy hero's reach, points around the creep within the bot's
-- attack range are tried before the old step back toward the bot (which leaves the range: every hit from there began
-- with a walk). Turned ARC_STEP degrees at a time up to ARC_MAX either side of the edge spot's direction, and at each
-- angle from the edge distance in toward the creep by ARC_RADIUS_STEP down to the hull guard.
PrepRules.ARC_STEP = 15
PrepRules.ARC_MAX = 90
PrepRules.ARC_RADIUS_STEP = 50

-- around: { x, y (the creep), max (the edge spot's distance from it), min (the hull guard) }. The safe point in the bot's
-- range of the creep nearest in angle to the edge spot, { x, y, safe = "arc" }, or nil.
function PrepRules.ArcSpot(spot, around, heroes, creeps, pad)
	local dx, dy = spot.x - around.x, spot.y - around.y
	local base = math.atan2(dy, dx)
	local maxR = around.max or math.sqrt(dx * dx + dy * dy)
	local minR = math.min(around.min or maxR, maxR)
	local offset = 0
	while offset <= PrepRules.ARC_MAX do
		for _, sign in ipairs(offset == 0 and { 1 } or { 1, -1 }) do
			local angle = base + sign * math.rad(offset)
			local radius = maxR
			while radius >= minR do
				local x, y = around.x + math.cos(angle) * radius, around.y + math.sin(angle) * radius
				if safeAt(x, y, heroes, creeps, pad) then
					return { x = x, y = y, safe = "arc" }
				end
				radius = radius - PrepRules.ARC_RADIUS_STEP
			end
		end
		offset = offset + PrepRules.ARC_STEP
	end
	return nil
end

-- Print a line? On a change of creep (or of safe), at most every LOG_GAP s. lane_lh_prep.lua compares with the last
-- creep printed, not the last one picked, so a change inside the gap prints once the gap ends. Live game 206: a change
-- of pick 1-2 s after a line was swallowed, and the next 37 s on that same pick printed no lh-prep line.
PrepRules.LOG_GAP = 3
function PrepRules.ShouldLog(changed, now, nextAt)
	return changed and now >= (nextAt or -math.huge)
end

-- When the held lh-prep creep is dropped. Maintainer, live game 206 6:26: "sniper waited too far from creep wave, he's
-- standing beside the tower ... should still near front creep wave to farm last hits".
-- What the log of t=373-411 shows for Dire Sniper:
-- * lh-prep took our siege creep at 24% HP (`lh-prep creep=badguys_siege kind=deny hp=0.24 pick=nearest death=-1.0`).
-- * Nobody hit it, because siege creeps trail the wave. It stayed under 50% HP and stayed the pick for its whole life:
--   10% at t=421, killed by the tower at t=430.
-- * Its spot, a full attack range behind the siege, was by our mid T1. He stood there 37 s (`wait-still kind=prep`
--   lines) with no last-hit or deny order (`cancel ... since=37.70` at t=411), while the wave fought outside his scan.
-- Now the pick is dropped when:
-- * dead: the held creep is dead or gone. The wait ends; the bot takes the next pick or the wait spot.
-- * behind: the spot is more than the bot's attack range + BEHIND_PAD behind our lane front (nearer our fountain),
--   and the creep does not die within SOON_SECS (nobody hits it, or only slowly). A creep by our tower that dies within
--   SOON_SECS is still taken: it is the soonest kill (PickSoonest picked it).
-- * stale: the same creep has been held more than STALE_SECS with no last-hit or deny order, and it does not die within
--   SOON_SECS. It is left out of the pick until it dies within SOON_SECS (StaleCleared), so it is not held again on the
--   next think.
-- Whether the front wave holds creeps that die soon is not judged here. The lh-prep scan does not reach the front
-- (enemy creeps within 800 of the bot, ours within 1200), so the exception is a behind creep that dies soon.
PrepRules.BEHIND_PAD = 200
PrepRules.SOON_SECS = 3
PrepRules.STALE_SECS = 4

local function diesSoon(death)
	return death ~= nil and death <= PrepRules.SOON_SECS
end

-- How far the spot is behind our lane front: the front's distance to our fountain minus the spot's (positive: the spot
-- is nearer our fountain than the front).
function PrepRules.BehindFront(spotFountainDist, frontFountainDist)
	return (frontFountainDist or 0) - (spotFountainDist or 0)
end

-- s: { alive (false: the held creep is dead or gone), behind (BehindFront of its spot, nil: not known), range (the bot's
-- attack range), death (Death of the creep, nil: nobody hits it), held (seconds it has been the pick with no last-hit or
-- deny order, nil: 0) }. Returns why ("dead" | "behind" | "stale"), or nil to keep it.
function PrepRules.Drop(s)
	if s.alive == false then
		return "dead"
	end
	if diesSoon(s.death) then
		return nil
	end
	if s.behind ~= nil and s.behind > (s.range or 0) + PrepRules.BEHIND_PAD then
		return "behind"
	end
	if (s.held or 0) > PrepRules.STALE_SECS then
		return "stale"
	end
	return nil
end

-- A creep dropped as stale can be picked again once it dies within SOON_SECS (death: its Death now, nil: not hit).
function PrepRules.StaleCleared(death)
	return diesSoon(death)
end

return PrepRules
