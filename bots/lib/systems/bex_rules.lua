-- Pure rules for Bex & Bogg (#406, new in client 7029, 2026-12-11): plain numbers in, so tests/test_bex.lua can check
-- them without the bot API. bots/heroes/hero_bex.lua and Rubick's bots/lib/hero/rubick_hero/bex.lua read the handles
-- and pass plain values in.
--
-- Game data: client 7029 scripts/npc/heroes/npc_dota_hero_bex.txt (local/game-data/2026-12-11) and the Valve datafeed
-- (https://www.dota2.com/datafeed/herodata?language=english&hero_id=150, read 2026-12-12; the cooldowns, mana costs,
-- cast ranges and target teams agree with the file). Tooltips: abilities_english.txt of the same client.
local BexRules = {}

-- bex_shriek: AbilityCastRange 1100, projectile_width_start 80, projectile_width_end 300, AbilityChannelTime 4.0. How
-- far a projectile flies is not in the file: the cast range is used as the cone's length (unverified).
BexRules.SHRIEK_LENGTH = 1100
BexRules.SHRIEK_WIDTH_START = 80
BexRules.SHRIEK_WIDTH_END = 300
-- Stop the channel (bex_shriek_stop) after this long with no enemy hero in the cone, so Bex is not disarmed for
-- nothing. A short grace: the cone turns slowly ("can turn slowly", tooltip) and a hero may step back in.
BexRules.SHRIEK_EMPTY_STOP = 0.6
-- Stop the channel when Bex is under this HP and a hero damaged her in the last second: she is disarmed and stands
-- still while channelling.
BexRules.SHRIEK_STOP_HP = 0.3

-- Is the point (px, py) in the Shriek cone from (ox, oy) aimed at (ax, ay)? The cone is a trapezoid: width wStart at
-- Bex, growing linearly to wEnd at `length`. A point counts with `margin` (a hero's hull) added to the half-width.
function BexRules.InCone(ox, oy, ax, ay, px, py, length, wStart, wEnd, margin)
	length = length or BexRules.SHRIEK_LENGTH
	wStart = wStart or BexRules.SHRIEK_WIDTH_START
	wEnd = wEnd or BexRules.SHRIEK_WIDTH_END
	margin = margin or 0
	local dx, dy = ax - ox, ay - oy
	local aimLength = math.sqrt(dx * dx + dy * dy)
	if aimLength < 1 then
		return false
	end
	local ux, uy = dx / aimLength, dy / aimLength
	local rx, ry = px - ox, py - oy
	local along = rx * ux + ry * uy
	if along < 0 or along > length + margin then
		return false
	end
	local side = math.abs(rx * uy - ry * ux)
	local halfWidth = (wStart + (wEnd - wStart) * math.min(along, length) / length) / 2
	return side <= halfWidth + margin
end

-- One think while Bex channels Shriek. o: emptyFor (seconds with no enemy hero in the cone), hp (0..1),
-- hurtByHero (a hero damaged her in the last second), inMass (The Howling Mass is up: the shriek is radial then, and
-- the cone check is not used), hpLossPerSec (share of her max HP lost per second lately, 0 when none). Returns stop
-- (bool), why ("dying" / "low-hp" / "empty").
function BexRules.ShriekStop(o)
	-- About to die: at the current loss she is under 5% HP within a second. Stopping frees her to move (and to be saved).
	local loss = o.hpLossPerSec or 0
	if loss > 0 and o.hp - loss <= 0.05 then
		return true, "dying"
	end
	if o.hp < BexRules.SHRIEK_STOP_HP and o.hurtByHero then
		return true, "low-hp"
	end
	if not o.inMass and (o.emptyFor or 0) >= BexRules.SHRIEK_EMPTY_STOP then
		return true, "empty"
	end
	return false, nil
end

-- Eldritch Grasp (bex_eldritch_grasp): cast on an allied unit or building ("AbilityUnitTargetTeam"
-- DOTA_UNIT_TARGET_TEAM_FRIENDLY; types hero, basic, building, other); tentacles grab every enemy within tentacle_range
-- (425 / 475 / 525 / 575) of it, slow them (slow_pct 25-40), and after duration 3.0 pull them to the ally
-- (tentacle_pull_to_range 150). Score of one ally as the anchor. c: kind ("tower", "hero", "self", "creep"),
-- heroes (enemy heroes the tentacles would grab), targetIn (the bot's fight target is one of them), allyHp (0..1),
-- allyRetreating (that ally hero runs away: pulling enemies onto him is a gift to them), anchorEnemies (enemy heroes
-- within 500 of the anchor already, who would not be moved much). Returns a score; 0 or less: not this one.
function BexRules.GraspScore(c)
	if (c.heroes or 0) < 1 then
		return 0
	end
	if c.kind == "hero" and (c.allyRetreating or (c.allyHp or 1) < 0.35) then
		return 0
	end
	-- Each grabbed hero counts more than the anchor: two heroes into a creep wave beat one under a tower.
	local score = c.heroes * 15
	if c.targetIn then
		score = score + 15
	end
	-- An allied tower pulls them under its fire; an allied hero who is fighting pulls them into his reach.
	if c.kind == "tower" then
		score = score + 12
	elseif c.kind == "hero" then
		score = score + 6
	elseif c.kind == "self" then
		-- On Bex herself: unverified that the game allows it (bex_grasp self-refused in the log says no).
		score = score + 2
	end
	return score
end

-- Candidate spots for a group of points: each point and the middle of each pair (two heroes 300 apart fit one 275
-- circle only through their middle).
local function Candidates(points)
	local list = {}
	for i, first in ipairs(points) do
		list[#list + 1] = { x = first.x, y = first.y }
		for j = i + 1, #points do
			local second = points[j]
			list[#list + 1] = { x = (first.x + second.x) / 2, y = (first.y + second.y) / 2 }
		end
	end
	return list
end

-- The best of the candidates by `covers(x, y)` (the points it covers), each tried as it is and through the middle of
-- the points it covers. Returns x, y, count (nil, nil, 0 for no points).
local function BestSpot(points, covers)
	local bestX, bestY, bestCount = nil, nil, 0
	for _, spot in ipairs(Candidates(points)) do
		local list = covers(spot.x, spot.y)
		local x, y, count = spot.x, spot.y, #list
		if count > 0 then
			local sumX, sumY = 0, 0
			for _, point in ipairs(list) do
				sumX, sumY = sumX + point.x, sumY + point.y
			end
			local mx, my = sumX / count, sumY / count
			local middle = #covers(mx, my)
			if middle >= count then
				x, y, count = mx, my, middle
			end
		end
		if count > bestCount then
			bestX, bestY, bestCount = x, y, count
		end
	end
	return bestX, bestY, bestCount
end

-- The densest spot of a group of points for a circle of `radius` (Cosmic Horrors' impact_radius 275).
-- points: { {x=, y=}, ... }. Returns x, y, count (nil, nil, 0 for no points).
function BexRules.DensestPoint(points, radius)
	return BestSpot(points, function(cx, cy)
		local list = {}
		for _, point in ipairs(points) do
			local dx, dy = point.x - cx, point.y - cy
			if dx * dx + dy * dy <= radius * radius then
				list[#list + 1] = point
			end
		end
		return list
	end)
end

-- Where to aim Shriek from (ox, oy) at the points (enemy heroes): the aim (a point the cone passes through) that puts
-- the most of them in the cone. Returns ax, ay, count (nil, nil, 0 for no points).
function BexRules.ShriekAim(ox, oy, points, length, margin)
	return BestSpot(points, function(ax, ay)
		local list = {}
		for _, point in ipairs(points) do
			if BexRules.InCone(ox, oy, ax, ay, point.x, point.y, length, nil, nil, margin) then
				list[#list + 1] = point
			end
		end
		return list
	end)
end

-- Mana for a farm or harass cast (maintainer, 2026-12-12, live game: "bex is not spammy enough to use 3rd skill for
-- farming when mana is full. she's also not harassing enemy hero"): with SPEND_MP of her mana or more, or when what
-- is left after the cast still pays for the combo. o: mana, maxMana, cost, reserve (the combo's mana).
BexRules.SPEND_MP = 0.8
function BexRules.CanSpend(o)
	local mana, cost = o.mana or 0, o.cost or 0
	if mana < cost then
		return false
	end
	if (o.maxMana or 0) > 0 and mana / o.maxMana >= BexRules.SPEND_MP then
		return true
	end
	return mana - cost >= (o.reserve or math.huge)
end

-- The Shriek aim with weights: points { {x=, y=, w=, hero=} } (a hero weighs more than a creep, so an aim that hits a
-- hero and the wave wins). Returns ax, ay, score, creeps, heroes in that cone (nil, nil, 0, 0, 0 for no points).
function BexRules.WeightedShriekAim(ox, oy, points, length, margin)
	local bestX, bestY, bestScore, bestCreeps, bestHeroes = nil, nil, 0, 0, 0
	for _, spot in ipairs(Candidates(points)) do
		local score, creeps, heroes = 0, 0, 0
		for _, point in ipairs(points) do
			if BexRules.InCone(ox, oy, spot.x, spot.y, point.x, point.y, length, nil, nil, margin) then
				score = score + (point.w or 1)
				if point.hero then
					heroes = heroes + 1
				else
					creeps = creeps + 1
				end
			end
		end
		if score > bestScore then
			bestX, bestY, bestScore, bestCreeps, bestHeroes = spot.x, spot.y, score, creeps, heroes
		end
	end
	return bestX, bestY, bestScore, bestCreeps, bestHeroes
end

-- A Shriek outside a fight. o: canSpend (BexRules.CanSpend), creeps and heroes in the best cone, laning. Returns
-- "harass" (an enemy laner in the cone while laning), "farm" (FARM_CREEPS or more creeps), or nil.
BexRules.FARM_CREEPS = 3
function BexRules.ShriekFarmWhy(o)
	if not o.canSpend then
		return nil
	end
	if o.laning and (o.heroes or 0) >= 1 then
		return "harass"
	end
	if (o.creeps or 0) >= BexRules.FARM_CREEPS then
		return "farm"
	end
	return nil
end

-- The combo (maintainer trial, 2026-12-12, #406: "cast 2nd skill to an ally unit/building near many enemies and
-- instantly followed by skill 1. then scream 3rd skill towards those rooted enemies"): Eldritch Grasp, Cosmic Horrors
-- and Shriek in a row, which needs all three ready and the mana for all three (AbilityManaCost: Grasp 80-110,
-- Horrors 90-150, Shriek 100-130). c: graspReady, horrorsReady, shriekReady, mana, cost (the three costs added).
BexRules.COMBO_MIN_HEROES = 2
function BexRules.ComboReady(c)
	return c.graspReady == true
		and c.horrorsReady == true
		and c.shriekReady == true
		and (c.mana or 0) >= (c.cost or math.huge)
end

-- Which combo. o.graspFirst: { caught = enemy heroes within tentacle_range of the best friendly anchor in Grasp range,
-- rooted = how many of them one Cosmic Horrors circle covers } or nil. o.horrorFirst: { rooted = heroes the best
-- Cosmic Horrors circle covers, caught = heroes within tentacle_range of that spot, where the horrors spawn and Grasp
-- would go on one } or nil (nil: no horror in Grasp range, or the game refused a horror as a Grasp target). Horror
-- first needs a hero rooted (a horror spawns only on a hit). Two or more caught heroes are needed; the variant that
-- catches more wins, then the one that roots more; a tie goes to Grasp first (its target is a known unit).
-- Returns variant ("grasp-first" / "horror-first") or nil, caught, rooted.
function BexRules.ComboPlan(o)
	local graspCaught, graspRooted = 0, 0
	if o.graspFirst ~= nil then
		graspCaught, graspRooted = o.graspFirst.caught or 0, o.graspFirst.rooted or 0
	end
	local horrorCaught, horrorRooted = 0, 0
	if o.horrorFirst ~= nil and (o.horrorFirst.rooted or 0) >= 1 then
		horrorCaught, horrorRooted = o.horrorFirst.caught or 0, o.horrorFirst.rooted or 0
	end
	if math.max(graspCaught, horrorCaught) < BexRules.COMBO_MIN_HEROES then
		return nil, 0, 0
	end
	if horrorCaught > graspCaught or horrorCaught == graspCaught and horrorRooted > graspRooted then
		return "horror-first", horrorCaught, horrorRooted
	end
	return "grasp-first", graspCaught, graspRooted
end

-- The Howling Mass (bex_howling_mass, ultimate): barrier shield_base 600 / 1200 / 1800, duration 12 / 13 / 14,
-- damage_radius 250 at 100 / 140 / 180 per second, slow_resistance 100, free pathing. AbilityCastPoint 1.0: a long
-- wind-up. An engage and team-fight ultimate, never an escape (maintainer, 2026-12-13, live game ~61:00: "she also used
-- ulti to run away previously, the ulti is not meant for that"; that game 7 of 18 casts were the old save cast at HP
-- 0.10-0.46, and 3 of them died in the cast point). o: heroesNear (enemy heroes within 600), alliesNear (allied heroes
-- within 1200, Bex not counted), hp (0..1), teamFight, engaging, targetNear (the fight target within 400). Returns cast
-- (bool), why ("teamfight" / "engage" / "roll").
--
-- Roll (maintainer, 2026-12-12: "bex can cast ultimate outside team fight area and then roll towards group of enemies
-- as much as possible, prioritizing enemy cores"): also from outside the fight, when an enemy group is within
-- MASS_REACH of Bex: two or more heroes, or a core while she is engaging; never at a spot with no enemy hero.
-- o.clusterHeroes / o.clusterCores: heroes and cores at the best roll spot (BexRules.WeightedSpot), o.clusterDist: how
-- far it is, o.retreating.
-- MASS_REACH: game 126 rolled 943 and 2181 in 13.5s (howling-mass-end moved=); 1400 leaves most of the 12-14s
-- (duration) for the fight itself.
BexRules.MASS_REACH = 1400

-- Roll only into a fight our side can win (maintainer, 2026-12-12, live game ~24:00: "bex to root and shriek to chip
-- enemy group instead of rolling into full health enemy team"; 4 roll casts with no hero near, 2 of them ended in her
-- death, at 0.08 HP with one ally and at 0.17 HP alone). o: heroes (enemy heroes at the roll spot), alliesAtGroup (our
-- heroes within 1200 of it, Bex not counted), groupHp (their summed HP / summed max HP), coreLow (a core there under
-- ROLL_CORE_HP). Returns nil (roll) or why not: "alone" (fewer allies than their heroes minus one) or "healthy" (their
-- HP at ROLL_GROUP_HP or more and no core low).
BexRules.ROLL_GROUP_HP = 0.6
BexRules.ROLL_CORE_HP = 0.5
function BexRules.RollGate(o)
	local heroes = o.heroes or 0
	if (o.alliesAtGroup or 0) < heroes - 1 then
		return "alone"
	end
	if (o.groupHp or 1) >= BexRules.ROLL_GROUP_HP and not o.coreLow then
		return "healthy"
	end
	return nil
end

-- The team-fight cast needs our heroes near too (game 128: 5 of 5 cast at HP 0.27-0.61 ended in her death): HP 50%+
-- with at least the enemy heroes near minus one. Game 129 (Bex 4/15):
--   no team-fight, engage or roll cast in a hard retreat (o.hardRetreat; 2755: cast in the second the retreat fired);
--   the engage cast takes the full gate around her (o.hereGate, BexRules.RollGate; 1779: after a blink, 5 enemies
--   near, one ally, dead 7s later), and the team fight its "alone" answer;
--   the roll gate counts every enemy hero around the spot (o.groupAround), not only the ones inside it (2838: rolled
--   while the retreat read 5 enemies within 1200 to 2 allies).
function BexRules.HowlingMass(o)
	if o.hardRetreat then
		return false, nil
	end
	local allies = o.alliesNear or 0
	local near = o.heroesNear or 0
	if near >= 2 and o.teamFight and o.hp >= 0.5 and allies >= near - 1 and o.hereGate ~= "alone" then
		return true, "teamfight"
	end
	if near >= 1 and o.engaging and o.targetNear and allies >= 1 and o.hp >= 0.5 and o.hereGate == nil then
		return true, "engage"
	end
	local heroes, cores = o.clusterHeroes or 0, o.clusterCores or 0
	if
		not o.retreating
		and o.hp >= 0.5
		and (o.clusterDist or math.huge) <= BexRules.MASS_REACH
		and heroes >= 1
		and (heroes >= 2 or cores >= 1 and o.engaging)
	then
		-- The third return: why the roll was skipped (BexRules.RollGate), for the poke and its log.
		local gate = BexRules.RollGate({
			heroes = math.max(heroes, o.groupAround or 0),
			alliesAtGroup = o.alliesAtGroup,
			groupHp = o.groupHp,
			coreLow = o.coreLow,
		})
		if gate ~= nil then
			return false, nil, gate
		end
		return true, "roll"
	end
	return false, nil
end

-- The roll order goes out up to 0.4s after the decision (the cast hold): it still needs an enemy hero at the roll spot
-- (o.heroes) within MASS_REACH (o.dist) then, or it is dropped.
function BexRules.RollStillOn(o)
	return (o.heroes or 0) >= 1 and (o.dist or math.huge) <= BexRules.MASS_REACH
end

-- Enemy weights for the roll: a core (pos 1-3) counts MASS_CORE_WEIGHT, a support 1 (maintainer: "prioritizing enemy
-- cores").
BexRules.MASS_CORE_WEIGHT = 2

-- The spot of a circle of `radius` with the most weight. points: { {x=, y=, w= (default 1), core= (bool)} }. Each point
-- and the middle of each pair are tried. Returns x, y, score, heroes, cores (nil, nil, 0, 0, 0 for no points).
function BexRules.WeightedSpot(points, radius)
	local bestX, bestY, bestScore, bestHeroes, bestCores = nil, nil, 0, 0, 0
	for _, spot in ipairs(Candidates(points)) do
		local score, heroes, cores = 0, 0, 0
		for _, point in ipairs(points) do
			local dx, dy = point.x - spot.x, point.y - spot.y
			if dx * dx + dy * dy <= radius * radius then
				score = score + (point.w or 1)
				heroes = heroes + 1
				if point.core then
					cores = cores + 1
				end
			end
		end
		if score > bestScore then
			bestX, bestY, bestScore, bestHeroes, bestCores = spot.x, spot.y, score, heroes, cores
		end
	end
	return bestX, bestY, bestScore, bestHeroes, bestCores
end

-- Where the rolling Mass goes (maintainer, 2026-12-13, live game ~61:00: "bex cast ulti and just back and forth outside
-- the team fight area looks like [a coward] while the HP is relatively high"; t=3652-3666 the steer went shadow_demon,
-- lina, lina, fountain, muerta, fountain, muerta, lina at HP 0.95-1.00: the best spot hopped between groups of equal
-- weight, and the roll gate re-read at each new spot sent her home whenever it said "alone"). A target, once picked,
-- is kept for the roll:
--   home ("fountain") only on her own HP: under 0.3, or under STEER_HOME_HP while a hero hit her (o.hurt). Game 129: she
--   steered into the group at 0.62, 0.32 and 0.63 HP while hit, and at 0.15 not hit, and died each time. Home stays
--   home for the rest of this Mass (o.hurt runs out 1.5s after a hit: going back in hurt is how game 129 died);
--   the first pick: the best group (most heroes, then a core under ROLL_CORE_HP, then the nearest) whose roll gate is
--   not "alone". The gate is read only for this pick. When every group says "alone" nothing is picked (no steer, the
--   modes move her) and the pick is tried again next think;
--   a kept target that died or left vision (no longer in o.groups): the nearest group, gate or not; none in reach: no
--   steer. Never home at high HP;
--   otherwise the kept target, unless a clearly better group is within MASS_REACH and the target was kept STEER_KEEP
--   seconds: more heroes, or as many heroes with a core under ROLL_CORE_HP where the kept group has none (one strict
--   order, so two groups never trade places back and forth; the wait covers counts that change as heroes move).
-- s: the state of this Mass from the last think (nil before the first pick): { target, picked, since }. o: hp (0..1),
-- hurt, now, groups: { { id, heroes, lowCore, dist, gate } } (one per enemy hero in reach: the enemy heroes within 300
-- of him, a core among them under ROLL_CORE_HP, his distance, the roll gate there). Returns the new state (target: an
-- id, "fountain" or nil) and why ("first" / "better" / "gone" / "home") when the target changed, else nil.
BexRules.STEER_HOME_HP = 0.5
BexRules.STEER_KEEP = 2.0

-- Her own HP rule for the way home in the Mass: under 0.3, or under STEER_HOME_HP while a hero hit her. o: hp, hurt.
function BexRules.SteerHome(o)
	return o.hp < 0.3 or o.hp < BexRules.STEER_HOME_HP and o.hurt == true
end

-- Is group a better than group b: more heroes, then a low core, then nearer.
local function BetterGroup(a, b)
	if a.heroes ~= b.heroes then
		return a.heroes > b.heroes
	end
	if (a.lowCore == true) ~= (b.lowCore == true) then
		return a.lowCore == true
	end
	return (a.dist or math.huge) < (b.dist or math.huge)
end

function BexRules.MassSteer(s, o)
	s = s or { picked = false }
	local function changeTo(target, why)
		if target == s.target then
			return s, nil
		end
		return { target = target, picked = s.picked or target ~= nil, since = o.now }, why
	end
	if s.target == "fountain" then
		return s, nil
	end
	if BexRules.SteerHome(o) then
		return changeTo("fountain", "home")
	end
	local groups = o.groups or {}
	if not s.picked then
		local best = nil
		for _, group in ipairs(groups) do
			if group.gate ~= "alone" and (best == nil or BetterGroup(group, best)) then
				best = group
			end
		end
		return changeTo(best and best.id, "first")
	end
	local kept = nil
	for _, group in ipairs(groups) do
		if group.id == s.target then
			kept = group
		end
	end
	if kept == nil then
		local nearest = nil
		for _, group in ipairs(groups) do
			if nearest == nil or (group.dist or math.huge) < (nearest.dist or math.huge) then
				nearest = group
			end
		end
		return changeTo(nearest and nearest.id, "gone")
	end
	if o.now - (s.since or o.now) < BexRules.STEER_KEEP then
		return s, nil
	end
	local best = nil
	for _, group in ipairs(groups) do
		if
			group ~= kept
			and (group.dist or math.huge) <= BexRules.MASS_REACH
			and (group.heroes > kept.heroes or group.heroes == kept.heroes and group.lowCore == true and kept.lowCore ~= true)
			and (best == nil or BetterGroup(group, best))
		then
			best = group
		end
	end
	if best ~= nil then
		return changeTo(best.id, "better")
	end
	return s, nil
end

-- Engorge (bex_engorge, only during The Howling Mass; client 7029 npc_dota_hero_bex.txt): NO_TARGET, AbilityCastPoint
-- 0.3, radius 350, engorge_duration 2.0 (swallowed enemies "disabled and invulnerable"), engorge_damage 150/225/300
-- magical + engorge_madness 25 at the ejection, thrown in a cone the way the Mass moves (knockback_enemy_distance 250),
-- break_distance 425. Only with a purpose (maintainer, 2026-12-12: "be aware that engorge make enemies invulnerable for
-- 2 seconds before dealing damage. this would prevent shriek to build up the mouth of madness, so please use it wisely.
-- for example to engorge enemies and puke them under ally tower. then use shriek afterwards, not during
-- invulnerabilities."), never while her Shriek runs:
--   "finish": the ejection damage kills a swallowed hero (o.killable >= 1);
--   "save": a swallowed hero is about to kill an ally hero next to him (o.allyDying);
--   "tower": our tower within ENGORGE_AHEAD (o.towerDist; dir "tower") or ENGORGE_ALLIES allied heroes within it
--   (o.alliesAhead; dir "allies"): she rolls there during the 2s, so they are thrown under it;
--   "stall" (maintainer, 2026-12-12: "engorge can also be used to wait for skills cooldown when all already used"):
--   Shriek, Cosmic Horrors and Eldritch Grasp are all down and one comes back within STALL_BACK (o.stall), and no
--   swallowed hero is one our team is about to kill (o.killSoon: the ejection could throw him out of it).
-- o.heroesIn: enemy heroes within the radius; o.shrieking. Returns cast, why, dir ("tower" / "allies" / nil).
-- STALL_BACK: engorge_duration 2.0 + AbilityCastPoint 0.3 + 0.2.
BexRules.STALL_BACK = 2.5
BexRules.ENGORGE_AHEAD = 900
BexRules.ENGORGE_ALLIES = 2
function BexRules.Engorge(o)
	if (o.heroesIn or 0) < 1 or o.shrieking then
		return false, nil, nil
	end
	if (o.killable or 0) >= 1 then
		return true, "finish", nil
	end
	if o.allyDying then
		return true, "save", nil
	end
	if o.towerDist ~= nil and o.towerDist <= BexRules.ENGORGE_AHEAD then
		return true, "tower", "tower"
	end
	if (o.alliesAhead or 0) >= BexRules.ENGORGE_ALLIES then
		return true, "tower", "allies"
	end
	if o.stall and not o.killSoon then
		return true, "stall", nil
	end
	return false, nil, nil
end

-- The stall check: spells = { {trained=, ready=, cd=, affordable=} } for Shriek, Cosmic Horrors and Eldritch Grasp. True
-- when none of the trained ones is ready and one is affordable and back within STALL_BACK.
function BexRules.StallReady(spells)
	local back = false
	for _, spell in ipairs(spells) do
		if spell.trained then
			if spell.ready then
				return false
			end
			if spell.affordable and (spell.cd or math.huge) <= BexRules.STALL_BACK then
				back = true
			end
		end
	end
	return back
end

-- Where the Scepter Tendril (bex_tendril, cast range 900, attack_range 800) goes: on the way from Bex to the enemy,
-- `share` of the distance, at most castRange away. Returns x, y.
function BexRules.TendrilPoint(bx, by, ex, ey, castRange, share)
	share = share or 0.5
	local dx, dy = ex - bx, ey - by
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then
		return bx, by
	end
	local step = math.min(dist * share, castRange or 900)
	return bx + dx / dist * step, by + dy / dist * step
end

-- Where the Scepter Tendril goes (maintainer, 2026-12-12; bex_tendril: AbilityCastRange 900, attack_range 800, damage
-- 350 "slams down in a line", one slam per attack_rate_tooltip 1.5 on the enemy with the most Madness): on the line from
-- Bex to the densest enemy group (400 circle), standOff short of its middle (the group then lies along the slam line,
-- and the tentacle, hits_to_destroy_tooltip 15, stays on Bex's side), at most castRange away. Returns x, y and the
-- heroes within attackRange of it (nil, nil, 0 for no points).
function BexRules.TendrilSpot(bx, by, points, castRange, attackRange, standOff)
	local cx, cy = BexRules.DensestPoint(points, 400)
	if cx == nil then
		return nil, nil, 0
	end
	local dx, dy = cx - bx, cy - by
	local dist = math.sqrt(dx * dx + dy * dy)
	local x, y = bx, by
	if dist >= 1 then
		local step = math.max(0, math.min(dist - (standOff or 400), castRange or 900))
		x, y = bx + dx / dist * step, by + dy / dist * step
	end
	local heroes = 0
	for _, point in ipairs(points) do
		local px, py = point.x - x, point.y - y
		if px * px + py * py <= (attackRange or 800) * (attackRange or 800) then
			heroes = heroes + 1
		end
	end
	return x, y, heroes
end

return BexRules
