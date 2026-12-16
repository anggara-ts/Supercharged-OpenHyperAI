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

-- Distance from the creep's center to the spot. attackRange, creepBound, heroBound: GetAttackRange and the two units'
-- GetBoundingRadius.
function PrepRules.SpotDist(attackRange, creepBound, heroBound)
	local creepHull = math.max(0, creepBound or 0)
	local inRange = (attackRange or 0) + creepHull - PrepRules.IN_RANGE_PAD
	return math.max(inRange, creepHull + math.max(0, heroBound or 0) + PrepRules.MIN_GAP)
end
-- An enemy hero is kept this much farther from the spot than his attack range. A melee hero counts as range MELEE_REACH:
-- one step of his toward the spot (a plain margin for his move speed, not a computed chase).
PrepRules.SAFE_PAD = 150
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

local function dist2(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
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
function PrepRules.SafeSpot(bot, spot, heroes, creeps, pad)
	if safeAt(spot.x, spot.y, heroes, creeps, pad) then
		return { x = spot.x, y = spot.y, safe = "yes" }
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

-- Print a line? On a change of creep (or of safe), at most every LOG_GAP s.
PrepRules.LOG_GAP = 3
function PrepRules.ShouldLog(changed, now, nextAt)
	return changed and now >= (nextAt or -math.huge)
end

return PrepRules
