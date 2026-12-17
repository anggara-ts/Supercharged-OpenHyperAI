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

-- No spell order while her Shriek is ordered or runs inside The Howling Mass (maintainer, 2026-12-13: "rolling shriek is
-- still a channeling skill, although not stopped by rolling drive"). bex_shriek has AbilityChannelTime 4.0 and
-- AbilityCastAnimation ACT_DOTA_CHANNEL_ABILITY_3 (npc_dota_hero_bex.txt, client 7029), and in the live game on 38657b6
-- a spell order in the Mass came right before an early end (t=2297 a Grasp, ended 1.6s in; t=2581 a Horrors, 0.6s in).
-- The one way out is danger, the Shriek stop's own "dying" / "low-hp" (BexRules.ShriekStop): then a spell may save her.
-- o: shrieking, stopping (Shriek Stop already ordered), hp (0..1), hurtByHero, hpLossPerSec. Returns hold (bool), why
-- ("shriek" / "stopping" when held, "dying" / "low-hp" when she may cast).
function BexRules.ShriekCastHold(o)
	if not o.shrieking then
		return false, nil
	end
	if o.stopping then
		return true, "stopping"
	end
	local danger, why = BexRules.ShriekStop({
		hp = o.hp or 1,
		hurtByHero = o.hurtByHero,
		hpLossPerSec = o.hpLossPerSec,
		inMass = true,
	})
	if danger then
		return false, why
	end
	return true, "shriek"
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

-- The lane Cosmic Horrors harass on the core build (maintainer, 2026-12-13, game 133: "this game bex cast horror more
-- often than shriek"; 22 solo harass Horrors against 5 farm Shrieks and no hero Shriek, the glob always on cooldown
-- when the Shriek wanted it first). The Shriek is her damage (damage_per_second 50 / 100 / 150 / 200 over 4.0s), so
-- the harass glob is cast to open one: the Shriek learned and ready, the laner inside the Shriek's aim reach, the mana
-- for the glob and the Shriek with the Grasp still paid for (BexRules.CanSpend). A solo glob only while the Shriek is
-- not learned, or has more than SOLO_SHRIEK_CD seconds of cooldown left, and with SPEND_MP of the mana.
-- o: core (the support build keeps the old rule), canSpend (the old rule's answer), learned, shriekCd (seconds left),
-- mana, maxMana, horrorsCost, shriekCost, graspCost, dist (the laner's predicted distance), shriekReach.
-- Returns "open" (glob first, the Shriek follows), "solo" (glob alone), or nil and why ("shriek-wait" / "mana").
BexRules.SOLO_SHRIEK_CD = 8
function BexRules.HarassHorrors(o)
	if not o.core then
		if o.canSpend then
			return "solo"
		end
		return nil, "mana"
	end
	local mana, maxMana = o.mana or 0, o.maxMana or 0
	if o.learned and (o.shriekCd or 0) <= 0 then
		local opens = (o.dist or math.huge) <= (o.shriekReach or 0)
			and BexRules.CanSpend({
				mana = mana,
				maxMana = maxMana,
				cost = (o.horrorsCost or 0) + (o.shriekCost or 0),
				reserve = o.graspCost or 0,
			})
		if opens then
			return "open"
		end
		return nil, "shriek-wait"
	end
	if o.learned and (o.shriekCd or 0) <= BexRules.SOLO_SHRIEK_CD then
		return nil, "shriek-wait"
	end
	if mana >= (o.horrorsCost or 0) and maxMana > 0 and mana / maxMana >= BexRules.SPEND_MP then
		return "solo"
	end
	return nil, "mana"
end

-- Cosmic Horrors for lane harass / lane-combo must still have a hittable enemy hero inside the impact at the cast
-- location (live match 9142687804 ~0:21: `cosmic-horrors why=harass heroes=0` at max range; lane-combo
-- `horrors-spawned heroesHit=0 plannedHeroes=1`). Creep-wave / jungle clear (why=farm) needs no hero
-- (maintainer, 2026-12-14: Horrors + Shriek while pushing or farming). o: why, heroes (count inside impact_radius).
function BexRules.HorrorsNeedsHero(why)
	return why == "harass" or why == "lane-combo"
end
function BexRules.HorrorsOrderOk(why, heroes)
	if BexRules.HorrorsNeedsHero(why) and (heroes or 0) < 1 then
		return false, "no-hero"
	end
	return true
end

-- Creep clear with Cosmic Horrors while pushing or farming (maintainer, 2026-12-14). At least FARM_HORRORS_CREEPS
-- in the impact, mana for the glob (CanSpend or the shared spam gate said yes). Returns true to cast.
BexRules.FARM_HORRORS_CREEPS = 3
function BexRules.FarmHorrors(o)
	return (o.creeps or 0) >= BexRules.FARM_HORRORS_CREEPS and o.canSpend == true
end

-- The farm glob only opens a farm Shriek, so it waits whenever that Shriek could not follow (live game 187, 21:05: a
-- farm Horrors went out while the farm mode walked her home (`enemy-half-withdraw why=fewer-alive`), the farm Shriek was
-- skipped next second (`shriek-farm-skip why=hero`), and the glob fell on creeps she left). o: withdraw (a walk home or
-- retreat is on), hp (0..1), heroNear (as FarmShriekBlock), shriekCd (seconds left on the Shriek; not a number when not learned),
-- mana, horrorsCost, shriekCost. Returns nil (cast) or why it waits: "withdraw" / "hp" / "hero" / "shriek-cd" / "mana".
BexRules.FARM_HORRORS_SHRIEK_CD = 1
function BexRules.FarmHorrorsBlock(o)
	if o.withdraw then
		return "withdraw"
	end
	if (o.hp or 1) < BexRules.FARM_SHRIEK_MIN_HP then
		return "hp"
	end
	if o.heroNear then
		return "hero"
	end
	if type(o.shriekCd) ~= "number" or o.shriekCd > BexRules.FARM_HORRORS_SHRIEK_CD then
		return "shriek-cd"
	end
	if (o.mana or 0) < (o.horrorsCost or 0) + (o.shriekCost or 0) then
		return "mana"
	end
	return nil
end

-- The lane combo (maintainer lane plan, 2026-12-13, game 135, he played Bex: "cast horror to an area with many creeps and
-- a hero / while horror projectile is mid air bex can start shriek early and hopefully the horror would land in shriek
-- area, rooting enemies / horror units will spawn for each enemy units in the area / when shriek clear enemy creeps in
-- that area, all horror units will attack remaining hero / bex can cast grasp to ally unit near remaining enemy hero
-- after shriek ends"). Cosmic Horrors (bex_cosmic_horrors: impact_radius 275, tooltip "spawns an uncontrollable Cosmic
-- Horror for each affected enemy"; whether lane creeps count is unsettled, [SHy-BEX] horrors-spawned logs it), then the
-- Shriek at the glob's spot while it flies, then Eldritch Grasp after the Shriek.
-- The spot: o.points { {x=, y=, hero=} } (enemy heroes at their predicted spot, lane creeps where they stand), o.radius
-- (impact_radius), o.ox / o.oy (her spot) and o.range (the glob's cast range). Candidate centres: each hero and the middle
-- of each hero with a creep, within range of her. The best has at least one hero inside, and a second hero or two creeps
-- (LANE_COMBO_MIN_UNITS in all); more units wins, then the hero nearest the centre. Returns x, y, creeps, heroes, or nil.
BexRules.LANE_COMBO_MIN_UNITS = 3
function BexRules.LaneComboSpot(o)
	local points, radius = o.points or {}, o.radius or 275
	local candidates = {}
	for _, hero in ipairs(points) do
		if hero.hero then
			candidates[#candidates + 1] = { x = hero.x, y = hero.y }
			for _, creep in ipairs(points) do
				if not creep.hero then
					candidates[#candidates + 1] = { x = (hero.x + creep.x) / 2, y = (hero.y + creep.y) / 2 }
				end
			end
		end
	end
	local bestX, bestY, bestCreeps, bestHeroes, bestScore = nil, nil, 0, 0, -math.huge
	for _, spot in ipairs(candidates) do
		local dx, dy = spot.x - (o.ox or 0), spot.y - (o.oy or 0)
		if dx * dx + dy * dy <= (o.range or 900) ^ 2 then
			local creeps, heroes, nearest = 0, 0, math.huge
			for _, point in ipairs(points) do
				local px, py = point.x - spot.x, point.y - spot.y
				local dist = math.sqrt(px * px + py * py)
				if dist <= radius then
					if point.hero then
						heroes = heroes + 1
						nearest = math.min(nearest, dist)
					else
						creeps = creeps + 1
					end
				end
			end
			if heroes >= 1 and (heroes >= 2 or heroes + creeps >= BexRules.LANE_COMBO_MIN_UNITS) then
				local score = (heroes + creeps) * 10 + heroes * 3 - nearest / radius
				if score > bestScore then
					bestX, bestY, bestCreeps, bestHeroes, bestScore = spot.x, spot.y, creeps, heroes, score
				end
			end
		end
	end
	return bestX, bestY, bestCreeps, bestHeroes
end

-- The lane combo's gate. o: learned (Cosmic Horrors and the Shriek), shriekCd (seconds left), mana, cost (Horrors + Shriek
-- + Grasp), nearTower (her spot or the glob's spot is in an enemy tower's reach), hpRatio, enemyHeroes (enemy heroes near
-- her). The Shriek must be ready or ready within LANE_COMBO_SHRIEK_CD, as it follows the glob at once. Returns true, or
-- false and why ("learn" / "shriek-cd" / "mana" / "tower" / "danger").
BexRules.LANE_COMBO_SHRIEK_CD = 1.0
function BexRules.LaneComboGate(o)
	if not o.learned then
		return false, "learn"
	end
	if (o.shriekCd or 0) > BexRules.LANE_COMBO_SHRIEK_CD then
		return false, "shriek-cd"
	end
	if (o.mana or 0) < (o.cost or math.huge) then
		return false, "mana"
	end
	if o.nearTower then
		return false, "tower"
	end
	if (o.enemyHeroes or 0) >= 2 and (o.hpRatio or 1) < 0.6 then
		return false, "danger"
	end
	return true
end

-- The Grasp that closes the lane combo: the Shriek is over (it ended or was broken), an enemy hero is still alive near
-- the glob's spot, Grasp is ready and an allied unit holds one in its grab area. o: shriekOver, heroesNear, graspReady,
-- anchor (an allied unit or nil). Returns true, or false and why.
function BexRules.LaneComboGrasp(o)
	if not o.shriekOver then
		return false, "shriek-running"
	end
	if (o.heroesNear or 0) < 1 then
		return false, "no-hero"
	end
	if not o.graspReady then
		return false, "grasp-cd"
	end
	if o.anchor == nil then
		return false, "no-anchor"
	end
	return true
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

-- A farm Shriek (why=farm) is a 4s channel on creeps, so it waits while a fight can find her (game 185 8:49: a farm
-- Shriek at 60% HP channelled its full 4.5s while MudBot's Wraith King walked in and hit her; 0.18 HP at the end, dead
-- at 8:55). o: why, hp (0..1), heroNear (an enemy hero seen in the last FARM_SHRIEK_SEEN seconds within
-- FARM_SHRIEK_HERO_DIST). Returns nil (cast) or why it waits: "hero" / "hp". Other whys (harass, lane combo) are not gated.
BexRules.FARM_SHRIEK_MIN_HP = 0.5
BexRules.FARM_SHRIEK_HERO_DIST = 1200
BexRules.FARM_SHRIEK_SEEN = 5
function BexRules.FarmShriekBlock(o)
	if o.why ~= "farm" then
		return nil
	end
	if (o.hp or 1) < BexRules.FARM_SHRIEK_MIN_HP then
		return "hp"
	end
	if o.heroNear then
		return "hero"
	end
	return nil
end

-- A running farm Shriek stops when a fight finds her. o: why, inMass, heroClose (a visible enemy hero within the longer
-- of her attack range and its own, + FARM_STOP_HERO_PAD), hurtByHero (hero damage in the last second), hp, startHp (HP
-- at the order). Returns stop (bool), why ("farm-hero" / "farm-hit" / "farm-hp"; the Shriek's end line shows it as how=).
BexRules.FARM_STOP_HERO_PAD = 300
BexRules.FARM_STOP_HP_DROP = 0.15
function BexRules.FarmShriekStop(o)
	if o.why ~= "farm" or o.inMass then
		return false, nil
	end
	if o.hurtByHero then
		return true, "farm-hit"
	end
	if o.heroClose then
		return true, "farm-hero"
	end
	if o.startHp ~= nil and o.hp ~= nil and o.startHp - o.hp >= BexRules.FARM_STOP_HP_DROP then
		return true, "farm-hp"
	end
	return false, nil
end

-- The combo (maintainer trial, 2026-12-12, #406: "cast 2nd skill to an ally unit/building near many enemies and
-- instantly followed by skill 1. then scream 3rd skill towards those rooted enemies"): Eldritch Grasp, Cosmic Horrors
-- and Shriek in a row, which needs all three ready and the mana for all three (AbilityManaCost: Grasp 80-110,
-- Horrors 90-150, Shriek 100-130). c: graspReady, horrorsReady, shriekReady, mana, cost (the three costs added).
-- COMBO_MIN_HEROES: the catch a combo prefers (two or more), and what a horror-first circle must root. COMBO_MIN_CAUGHT:
-- the least a Grasp-first anchor may catch (maintainer, live game 131: "no need to limit grasp to 2+ enemy hero, 1 hero is
-- fine. the cooldown is only 16s"; npc_dota_hero_bex.txt gives Eldritch Grasp AbilityCooldown 26/22/18/14, -4 with
-- special_bonus_unique_bex_eldritch_grasp_cooldown; 16 is Cosmic Horrors'. Still short from level 3, so one hero it is).
BexRules.COMBO_MIN_HEROES = 2
BexRules.COMBO_MIN_CAUGHT = 1
function BexRules.ComboReady(c)
	return c.graspReady == true
		and c.horrorsReady == true
		and c.shriekReady == true
		and (c.mana or 0) >= (c.cost or math.huge)
end

-- Which combo (maintainer, 2026-12-13: "please design the combo based on the skill effect and cast range"). o.graspFirst:
-- { caught = enemy heroes within tentacle_range of the best allowed anchor (BexRules.ComboAnchorScore), rooted = how
-- many of them one Cosmic Horrors circle covers } or nil. o.horrorFirst: { rooted = heroes the best Cosmic Horrors
-- circle covers, caught = heroes within tentacle_range of that spot } or nil. Grasp first whenever an anchor catches
-- COMBO_MIN_HEROES; else horror first when one Horrors circle roots COMBO_MIN_HEROES (a horror spawns per hero hit, and
-- Grasp then goes on one); else Grasp first on an anchor that catches COMBO_MIN_CAUGHT (one hero, live game 131). Returns
-- variant ("grasp-first" / "horror-first") or nil, caught, rooted.
function BexRules.ComboPlan(o)
	local graspCaught = o.graspFirst ~= nil and (o.graspFirst.caught or 0) or 0
	if graspCaught >= BexRules.COMBO_MIN_HEROES then
		return "grasp-first", graspCaught, o.graspFirst.rooted or 0
	end
	if o.horrorFirst ~= nil and (o.horrorFirst.rooted or 0) >= BexRules.COMBO_MIN_HEROES then
		return "horror-first", o.horrorFirst.caught or 0, o.horrorFirst.rooted
	end
	if graspCaught >= BexRules.COMBO_MIN_CAUGHT then
		return "grasp-first", graspCaught, o.graspFirst.rooted or 0
	end
	return nil, 0, 0
end

-- A Grasp-first anchor (maintainer, 2026-12-13: "do bex cast grasp on buildings or units near enemy group? ... the
-- range is short enough to make her in danger"; game 130: 34 of 39 Grasps caught one hero). o: kind ("tower", "hero",
-- "creep", "horror", "self"), caught (enemy heroes within tentacle_range of it), nearSide (it is nearer our fountain
-- than the enemies' middle: the pull drags them toward our side), safe (from her back-off spot no caught hero is in
-- his attack reach), allyHp / allyRetreating (an allied hero anchor). Returns a score, 0 for not this one:
--   fewer than COMBO_MIN_CAUGHT caught (one hero since live game 131): 0;
--   herself: 0 (the pull lands them tentacle_pull_to_range 150 from the anchor, so on herself she is always in reach);
--   an allied hero who runs or is under 0.35 HP: 0 (the pull would drop the enemies on him);
--   the far side of the group (deeper toward them): only when safe;
--   else 100 per caught hero (a two-hero anchor beats any one-hero anchor), +50 for a tower (it shoots the clump), +25
--   for the near side.
-- A 0 comes with why not (the [SHy-BEX] combo-anchor-none line, live game 132): "self", "caught", "ally-low",
-- "far-unsafe".
function BexRules.ComboAnchorScore(o)
	local caught = o.caught or 0
	if o.kind == "self" then
		return 0, "self"
	end
	if caught < BexRules.COMBO_MIN_CAUGHT then
		return 0, "caught"
	end
	if o.kind == "hero" and (o.allyRetreating or (o.allyHp or 1) < 0.35) then
		return 0, "ally-low"
	end
	local nearSide = o.nearSide or o.kind == "tower"
	if not nearSide and not o.safe then
		return 0, "far-unsafe"
	end
	local score = caught * 100
	if o.kind == "tower" then
		score = score + 50
	end
	if nearSide then
		score = score + 25
	end
	return score
end

-- Where she waits while the tentacles hold them (the pull comes duration 3.0 after the Grasp): the point `dist` from
-- the anchor (ax, ay) on the side away from the enemies' middle (ex, ey) as seen from her (bx, by). Falls back to the
-- line from the anchor through her when she stands on the enemies' middle. Returns x, y.
function BexRules.ComboBackSpot(o)
	local dx, dy = o.bx - o.ex, o.by - o.ey
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		dx, dy = o.bx - o.ax, o.by - o.ay
		length = math.sqrt(dx * dx + dy * dy)
		if length < 1 then
			dx, dy, length = -1, 0, 1
		end
	end
	return o.ax + dx / length * o.dist, o.ay + dy / length * o.dist
end

-- Cosmic Horrors targeting reach (maintainer, 2026-12-14: ignore the blob's impact_radius for who we try; only the
-- spell's cast range. Earlier 2026-12-13 rule allowed cast range + radius - edge ≈ 1100 at base 900). The glob still
-- aims HORRORS_AIM_INSET inside the cast range toward the predicted spot. dist: distance to that predicted spot.
-- impact_radius still matters for the impact circle once the glob is thrown; it does not extend the "in range" gate.
BexRules.HORRORS_AIM_INSET = 10
-- Kept for aim / combo helpers that still talk about the circle's edge; not used in HorrorsReachMax.
BexRules.HORRORS_EDGE = 65
-- Farthest predicted spot that still counts: cast range only (radius ignored). [SHy-BEX] cosmic-horrors max= / over=.
function BexRules.HorrorsReachMax(castRange, _radius)
	return castRange
end
function BexRules.HorrorsReach(dist, castRange, radius)
	return dist <= BexRules.HorrorsReachMax(castRange, radius)
end

-- Hold Cosmic Horrors when the wanted spot is far past reach (maintainer, 2026-12-13: "agree to hold than wasting it").
-- Within HORRORS_HOLD_OVER past reachMax the glob is still thrown at max range; farther, wait.
BexRules.HORRORS_HOLD_OVER = 50
function BexRules.HorrorsHold(reach, reachMax)
	return reach - reachMax > BexRules.HORRORS_HOLD_OVER
end

-- The horror-first combo's Cosmic Horrors spot (maintainer, live game 132: "horror unit might not be found because
-- horror cast range is longer than grasp. has bex tried to cast on nearby ally unit near target enemy hero within grasp
-- cast range?"). Cosmic Horrors reaches 900 but Eldritch Grasp only 700 (AbilityCastRange, npc_dota_hero_bex.txt client
-- 7029; Aether Lens adds 200 to both and GetCastRange counts it), so the glob goes at most graspRange -
-- HORRORS_GRASP_INSET from her: the hit hero, and the horror that spawns on him, stay near her Grasp range. (bx, by):
-- Bex, (sx, sy): the densest spot. Returns x, y.
BexRules.HORRORS_GRASP_INSET = 50
function BexRules.HorrorsSpotCap(bx, by, sx, sy, graspRange)
	local cap = (graspRange or 700) - BexRules.HORRORS_GRASP_INSET
	local dx, dy = sx - bx, sy - by
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist <= cap or dist < 1 then
		return sx, sy
	end
	return bx + dx / dist * cap, by + dy / dist * cap
end

-- The horror-first combo's Grasp step, `elapsed` seconds after the Horrors cooldown showed. Read from the key names
-- only (unverified; combo-horror-scan dSpot= and the horror-walk line will show it): a horror is ejected from the hit
-- hero 0.3-0.7s after the glob lands (projectile_travel_time 0.75, secondary_projectile_time_min/max 0.3/0.7,
-- horror_eject_range_min/max 250/400, horror_overshoot_range 150), so it can be up after 1.45s and 550 from the hit
-- hero: wait HORROR_WAIT for it (the old 1.5s: any longer and a level 1-2 root, 1.0-1.5s from 0.75, is over before the
-- fallback Shriek), then walk up to HORROR_WALK_MAX toward it (about 1s at her 295 move speed) for HORROR_WALK more
-- seconds. A horror spawns only for a hero hit (horrors_per_hero), so with the glob down
-- (HORROR_LANDED: the flight 0.75 and 0.2 for the root to show) and no hero rooted none is coming (game 131 t=2871:
-- rooted=0, no-horror). o: dist (the horror's distance from her, nil when none was found near the spot), graspRange,
-- elapsed, rooted (the most enemy heroes seen rooted since the cast). Returns "cast", "walk", "wait", "missed" (nobody hit), "none" (no horror
-- came) or "far" (one came, out of her reach).
BexRules.HORROR_WAIT = 1.5
BexRules.HORROR_WALK = 1.0
BexRules.HORROR_WALK_MAX = 300
BexRules.HORROR_LANDED = 0.95
function BexRules.HorrorGraspStep(o)
	local elapsed = o.elapsed or 0
	if o.dist == nil then
		if o.rooted == 0 and elapsed > BexRules.HORROR_LANDED then
			return "missed"
		end
		return elapsed > BexRules.HORROR_WAIT and "none" or "wait"
	end
	local range = o.graspRange or 700
	if o.dist <= range then
		return "cast"
	end
	if o.dist - range <= BexRules.HORROR_WALK_MAX and elapsed <= BexRules.HORROR_WAIT + BexRules.HORROR_WALK then
		return "walk"
	end
	return elapsed > BexRules.HORROR_WAIT and "far" or "wait"
end

-- How far from the anchor she waits: the clump lands tentacle_pull_to_range 150 from the anchor on the enemies' side,
-- so it must stay inside the Horrors reach (BexRules.HorrorsReach) from there: horrorsRange + radius - 75 - 150, at
-- most COMBO_BACK_MAX. The maintainer asked for 900-1100 (inside the Shriek's 1100, outside their reach): 950 without
-- Aether Lens, 1050 with it (cast_range_bonus 200, items.txt). horrorsRange: her Horrors cast range now (GetCastRange
-- counts the lens).
BexRules.COMBO_BACK_MAX = 1050
function BexRules.ComboBackDist(horrorsRange, radius, pullTo)
	local reach = (horrorsRange or 900) - BexRules.HORRORS_AIM_INSET + (radius or 275) - BexRules.HORRORS_EDGE
	return math.min(reach - (pullTo or 150), BexRules.COMBO_BACK_MAX)
end

-- The Grasp-first timeline, seconds after the Grasp went out (its cooldown showed). o: pullDelay (Grasp duration 3.0),
-- pullFrom (the farthest caught hero's distance from the anchor), pullSpeed (pull_speed 1800), pullTo
-- (tentacle_pull_to_range 150), horrorsLand (Cosmic Horrors AbilityCastPoint 0.3 + projectile_travel_time 0.75),
-- shriekCastPoint (0.3), dist (her distance to the anchor at the Shriek), wait (the cast hold's wait before the Shriek
-- order goes out). The pull lands at pullDelay + (pullFrom - pullTo) / pullSpeed; the glob is timed to land then, on
-- the clump at the anchor (impact_radius 275 against a clump at 150), and the Shriek's first projectiles
-- (projectile_speed 1500) to reach the anchor then too. Returns horrorsAt (the Horrors order), shriekAt (the Shriek
-- request; never before horrorsAt + 0.4, the order lock), pullAt.
function BexRules.ComboTiming(o)
	local pullAt = (o.pullDelay or 3.0)
		+ math.max(0, (o.pullFrom or 425) - (o.pullTo or 150)) / math.max(1, o.pullSpeed or 1800)
	local horrorsAt = math.max(0, pullAt - (o.horrorsLand or 1.05))
	local reach = (o.shriekCastPoint or 0.3) + (o.dist or 850) / BexRules.SHRIEK_SPEED
	local shriekAt = math.max(horrorsAt + 0.4, pullAt - reach - (o.wait or 0))
	return horrorsAt, shriekAt, pullAt
end

-- No combo in a fight the retreat read calls lost (game 130: t=2051 a combo in the same second as `hard-retreat ...
-- leave=true why=fast-death toDie=1.3`, t=2733 and t=3504 the same at toDie=2.9 and 1.7). o: hardRetreat (the retreat
-- mode's hard-retreat hold, bot._hardRetreatUntil), toDie (BexRules.ToDie), closeHeroes (enemy heroes within
-- COMBO_CLOSE of her). Returns nil (go) or why not: "retreat", "dying" (toDie under COMBO_SECONDS: the one full combo
-- of game 130, t=3856-3860, ran 3.6s from the Grasp to its end), "close" (maintainer, 2026-12-13: "never start from a
-- spot where an unlatched enemy hero is within ~600 of her").
BexRules.COMBO_SECONDS = 3.6
BexRules.COMBO_CLOSE = 600
function BexRules.ComboGate(o)
	if o.hardRetreat then
		return "retreat"
	end
	if o.toDie ~= nil and o.toDie < BexRules.COMBO_SECONDS then
		return "dying"
	end
	if (o.closeHeroes or 0) >= 1 then
		return "close"
	end
	return nil
end

-- Seconds until she dies to the enemy heroes near: the retreat mode's estimate (mode_retreat_generic.lua fast-death
-- read: her HP over the summed GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_ALL) per second). incoming3: that
-- sum over 3s. nil when nothing hits her.
function BexRules.ToDie(health, incoming3)
	if (incoming3 or 0) <= 0 then
		return nil
	end
	return (health or 0) / (incoming3 / 3)
end

-- Shriek of Shuggoth on an enemy hero only with him held (maintainer, 2026-12-13: "when there is an enemy in range 900
-- and mana is enough, do bex cast cosmic horror before shriek? she seems to cast shriek often but not rooting the
-- enemy. clearing creep wave without hero is fine only to use shriek"; game 130: 39 Shrieks aimed at heroes, 11 with a
-- Cosmic Horrors in the 3s before). projectile_speed 1500 (bex_shriek, client 7029).
BexRules.SHRIEK_SPEED = 1500
-- Seconds from the decision until the first projectile reaches a hero `dist` away: the cast hold's wait, the cast
-- point (0.3) and the flight.
function BexRules.ShriekReach(dist, wait, castPoint)
	return (wait or 0) + (castPoint or 0.3) + (dist or 0) / BexRules.SHRIEK_SPEED
end

-- Our Cosmic Horrors glob in flight holds a hero for the Shriek: it has not landed yet (or just did, until the root
-- shows on him, 0.2s), he will be inside impact_radius where it lands, and the Shriek reaches him before the root
-- (root_duration 1.0-2.5) ends. A level-1 root (1.0s) ends before a Shriek decided after it landed reaches a hero 800
-- away (0.4 + 0.3 + 0.53s), so the Shriek is decided while the glob flies. o: now, landAt, untilAt, arrival (when the
-- Shriek reaches him), dist (his predicted distance from the landing spot), radius.
function BexRules.RootCovers(o)
	return o.now <= o.landAt + 0.2 and (o.dist or math.huge) <= (o.radius or 275) and o.arrival <= o.untilAt
end

-- The Shriek gate. o: why (the Shriek's purpose), held (enemy heroes in reach held at least until the Shriek reaches
-- them: rooted, stunned, disabled, or our glob on its way), horrorsReady, mana, horrorsCost, shriekCost, inRange (an
-- aimed hero within the Cosmic Horrors range). Returns "cast", "root" (Cosmic Horrors on him first, the Shriek follows
-- while the glob flies) or "skip", and for a skip why the root cannot go ("cd", "mana", "range").
-- "farm" (a wave or a camp, no hero aimed) and "mass" (the radial blast inside The Howling Mass: no cone to walk out
-- of, and the Mass rolls with them) are not gated. "combo" is not gated here: the combo times its own Horrors.
function BexRules.ShriekRootGate(o)
	if o.why == "farm" or o.why == "mass" or o.why == "combo" then
		return "cast", nil
	end
	if (o.held or 0) >= 1 then
		return "cast", nil
	end
	if not o.horrorsReady then
		return "skip", "cd"
	end
	if (o.mana or 0) < (o.horrorsCost or 0) + (o.shriekCost or 0) then
		return "skip", "mana"
	end
	if not o.inRange then
		return "skip", "range"
	end
	return "root", nil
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
-- ROLL_CORE_HP). Returns nil (roll) or why not: "alone" (fewer allies than their heroes minus one, and never none: game
-- 138, t=2013-2026, she rolled at one hero with no ally near him, 3157 away, and died; one hero read "not alone" with 0
-- allies) or "healthy" (their HP at ROLL_GROUP_HP or more and no core low).
BexRules.ROLL_GROUP_HP = 0.6
BexRules.ROLL_CORE_HP = 0.5
function BexRules.RollGate(o)
	local heroes = o.heroes or 0
	local allies = o.alliesAtGroup or 0
	if allies < heroes - 1 or heroes >= 1 and allies < 1 then
		return "alone"
	end
	if (o.groupHp or 1) >= BexRules.ROLL_GROUP_HP and not o.coreLow then
		return "healthy"
	end
	return nil
end

-- Madness (bex_madness, game data client 7029): max_madness 100; at 100 the hero is Mad (modifier_bex_madness_debuff,
-- 2.5 s: he attacks the nearest ally of his own). Madness per second: Howling Mass 18 / 20 / 22 by level, Shriek 20.
-- Maintainer, game 133, 15:50: "the 2 enemies has 80+ madness, she could use ultimate and outfight them".
BexRules.MADNESS_MAX = 100
BexRules.MADNESS_WINDOW = 2
BexRules.MASS_MADNESS_PER_SECOND = { 18, 20, 22 }
BexRules.SHRIEK_MADNESS_PER_SECOND = 20

-- Madness per second of the Mass (by level) or the Shriek, whichever is ready and bigger.
function BexRules.MadnessPerSecond(massLevel, massReady, shriekReady)
	local rate = 0
	if massReady and (massLevel or 0) >= 1 then
		rate = BexRules.MASS_MADNESS_PER_SECOND[math.min(massLevel, 3)]
	end
	if shriekReady then
		rate = math.max(rate, BexRules.SHRIEK_MADNESS_PER_SECOND)
	end
	return rate
end

-- Does this madness reach MADNESS_MAX within `window` seconds of that pressure? A negative madness (unreadable) never.
function BexRules.NearMad(madness, perSecond, window)
	if (madness or -1) < 0 then
		return false
	end
	return madness + (perSecond or 0) * (window or BexRules.MADNESS_WINDOW) >= BexRules.MADNESS_MAX
end

-- Do the enemies turned (Mad, or near it) open the roll gate? turned: heroes Mad or near; enemies: heroes at the spot;
-- allies: ours there. Two turned heroes, or as many as the enemies outnumber us by; never with none of ours there (game
-- 136, t=1013: why=madness turned=3 allies=0, dead to four heroes; game 138, t=3838: turned=2 allies=0 rolled alone).
function BexRules.MadnessOpens(turned, enemies, allies)
	turned = turned or 0
	if (allies or 0) < 1 then
		return false
	end
	return turned >= 1 and (turned >= 2 or turned >= (enemies or 0) - (allies or 0))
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
		-- Enemies Mad or about to be (o.turned, BexRules.MadnessOpens) open the gate.
		if gate ~= nil and BexRules.MadnessOpens(o.turned, math.max(heroes, o.groupAround or 0), o.alliesAtGroup) then
			gate = nil
		end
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

-- The mass-blink opener (maintainer, live game 131: "dagger may be suitable if she need to cast 1s ulti from outside
-- team fight then dagger to jump into enemy group"): The Howling Mass cast where she stands, outside the fight, then
-- Blink Dagger into the group once the transform is over. Game data: bex_howling_mass AbilityCastPoint 1.0,
-- transform_duration 0.5, max_velocity 550 (npc_dota_hero_bex.txt, client 7029); item_blink blink_range 1200,
-- blink_range_clamp 960 (an aim past the range lands only 960 away), blink_damage_cooldown 3.0 (items.txt).
-- Game 131 (build d3a0113): Blink bought at 20:23 and never cast by 29:00; 3 Masses, the Grasps caught one hero.
BexRules.MASS_BLINK_MIN = 700
BexRules.MASS_BLINK_MAX = 1400
BexRules.MASS_BLINK_HEROES = 2
BexRules.MASS_BLINK_ALLY = 1500
BexRules.BLINK_RANGE = 1200
-- The aim stays this far inside blink_range: past it the game blinks only blink_range_clamp 960.
BexRules.BLINK_AIM_INSET = 50
BexRules.MASS_CAST_POINT = 1.0
BexRules.MASS_TRANSFORM = 0.5
-- No modifier this long after the blink was due: the Mass never came up.
BexRules.MASS_BLINK_LATE = 1.0
-- The blink moved her when she went this far in MASS_BLINK_CHECK seconds: more than the rolling Mass alone covers
-- (max_velocity 550 x 0.5 = 275).
BexRules.MASS_BLINK_MOVED = 300
BexRules.MASS_BLINK_CHECK = 0.5
-- A Blink cooldown above this after the order was spent by the order (AbilityCooldown 15, Arcane Blink 9); at or under
-- it, hero damage put it there (blink_damage_cooldown 3.0 on every blink in items.txt).
BexRules.BLINK_DAMAGE_CD = 3.0

-- Whether to open with the mass-blink. o: massReady, blinkReady (castable, so not damage-disabled), noItemsInMass (a
-- blink in an earlier Mass of this game did not move her), mana, massCost, heroes (enemy heroes at the group spot), dist
-- (her distance to it), outsideReach (no enemy hero within his attack range + 150 of her), alliesAtGroup (our heroes
-- within MASS_BLINK_ALLY of the spot, Bex not counted), stronger (the fight read: we take this fight), hp, retreating,
-- hardRetreat, gate (the roll gate at the group, BexRules.RollGate: allies within 1200). Returns ok, why: "ally" /
-- "fight" when ok, else the first reason not ("no-mass", "no-blink", "no-item-in-mass", "mana", "retreat", "hp", "few",
-- "close", "far", "in-reach", "gate-alone", "alone").
-- gate-alone: game 138, every Mass cast with gate=alone was this opener (t=2164, 2851, 3472, 4235 died, 4435); one ally
-- within MASS_BLINK_ALLY (1500) passed it while the roll gate at the group said alone.
function BexRules.MassBlinkPlan(o)
	if not o.massReady then
		return false, "no-mass"
	end
	if not o.blinkReady then
		return false, "no-blink"
	end
	if o.noItemsInMass then
		return false, "no-item-in-mass"
	end
	if (o.mana or 0) < (o.massCost or math.huge) then
		return false, "mana"
	end
	if o.hardRetreat or o.retreating then
		return false, "retreat"
	end
	if (o.hp or 0) < 0.5 then
		return false, "hp"
	end
	if (o.heroes or 0) < BexRules.MASS_BLINK_HEROES then
		return false, "few"
	end
	local dist = o.dist or math.huge
	if dist < BexRules.MASS_BLINK_MIN then
		return false, "close"
	end
	if dist > BexRules.MASS_BLINK_MAX then
		return false, "far"
	end
	if not o.outsideReach then
		return false, "in-reach"
	end
	if o.gate == "alone" then
		return false, "gate-alone"
	end
	if (o.alliesAtGroup or 0) >= 1 then
		return true, "ally"
	end
	if o.stronger then
		return true, "fight"
	end
	return false, "alone"
end

-- When the blink goes after the Mass order at orderAt: cast point + transform (1.0 + 0.5 = 1.5s), and only with the
-- Mass up; never before the modifier showed (o.upAt, when known). Returns "wait", "blink", or "late" (no Mass
-- MASS_BLINK_LATE after it was due).
function BexRules.MassBlinkDue(o)
	local castPoint = (o.castPoint or 0) > 0 and o.castPoint or BexRules.MASS_CAST_POINT
	local transform = (o.transform or 0) > 0 and o.transform or BexRules.MASS_TRANSFORM
	local dueAt = math.max(o.orderAt + castPoint + transform, o.upAt or -math.huge)
	if o.now < dueAt then
		return "wait", dueAt
	end
	if o.massUp then
		return "blink", dueAt
	end
	if o.now >= dueAt + BexRules.MASS_BLINK_LATE then
		return "late", dueAt
	end
	return "wait", dueAt
end

-- The blink aim: the group spot (gx, gy) seen from Bex (bx, by), at most BLINK_RANGE - BLINK_AIM_INSET away. Returns
-- x, y and the blink's length.
function BexRules.MassBlinkSpot(bx, by, gx, gy)
	local dx, dy = gx - bx, gy - by
	local length = math.sqrt(dx * dx + dy * dy)
	local reach = BexRules.BLINK_RANGE - BexRules.BLINK_AIM_INSET
	if length <= reach then
		return gx, gy, length
	end
	return bx + dx / length * reach, by + dy / length * reach, reach
end

-- The answer MASS_BLINK_CHECK after the blink order: moved (how far she went), blinkCd (the Blink's cooldown then).
-- Returns ok and the verdict: "yes" (she moved), "refused" (no move, no cooldown: the order was not taken), "no-move"
-- (the Blink was spent, cooldown above BLINK_DAMAGE_CD, and she stayed), "unknown" (no move with a damage cooldown: a
-- hero hit her in that frame, which proves nothing).
function BexRules.MassBlinkResult(moved, blinkCd)
	if moved >= BexRules.MASS_BLINK_MOVED then
		return true, "yes"
	end
	local cd = blinkCd or 0
	if cd <= 0 then
		return false, "refused"
	end
	if cd > BexRules.BLINK_DAMAGE_CD then
		return false, "no-move"
	end
	return false, "unknown"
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
--   home ("fountain") on her own state only (BexRules.SteerHomeWhy below), never on the gate at a spot. Game 129: she
--   steered into the group at 0.62, 0.32 and 0.63 HP while hit, and at 0.15 not hit, and died each time. Home stays
--   home for the rest of this Mass (o.hurt runs out 1.5s after a hit: going back in hurt is how game 129 died);
--   the first pick: the best group (most heroes, then a core under ROLL_CORE_HP, then the nearest) whose roll gate is
--   not "alone". When every group says "alone" nothing is picked (no steer, the modes move her) and the pick is tried
--   again next think;
--   a kept target that died or left vision (no longer in o.groups): the nearest group not "alone"; none: no steer;
--   otherwise the kept target, unless a clearly better group (not "alone") is within MASS_REACH and the target was kept
--   STEER_KEEP seconds: more heroes, or as many heroes with a core under ROLL_CORE_HP where the kept group has none (one
--   strict order, so two groups never trade places back and forth; the wait covers counts that change as heroes move).
-- s: the state of this Mass from the last think (nil before the first pick): { target, picked, since, home, aloneSince }.
-- o: hp (0..1), hurt, barrierGone, retreat, now, groups: { { id, heroes, lowCore, dist, gate } } (one per enemy hero in
-- reach: the enemy heroes within 300 of him, a core among them under ROLL_CORE_HP, his distance, the roll gate there).
-- Returns the new state (target: an id, "fountain" or nil; home: why home) and why ("first" / "better" / "gone" /
-- "alone" / "home") when the target changed, else nil.
--
-- Game 138 (6 of 22 Masses ended how=died; the steer home came at HP 0.40-0.50, a second before the death):
--   home under STEER_HOME_HP, hit or not; when the barrier is gone (o.barrierGone) and a hero hits her under that
--   threshold; or when the retreat mode wants her out (o.retreat, BexRules.RetreatBreaksHold): t=3476 hard-retreat
--   desire 0.98 at HP 0.99, steered on into 3 heroes and died at 3490;
--   every pick (first, gone, better) only at a group whose roll gate is not "alone" (BexRules.RollGate: at least one of
--   ours within 1200 of it): t=2014 she rolled at visage with none of ours near, 3157 away, and died at 2026; t=2957 a
--   better group of 4 with 2 of ours near took her in. A kept target whose gate reads "alone" for STEER_ALONE_DROP
--   seconds in a row is dropped for the best group that is not (why "alone"), or none (no steer, the modes move her);
--   a shorter read keeps it (the 7132d75 back and forth came from re-reading the gate every think).
-- Match 9142687804 t=3747: BarrierGone at hp=0.89 then home=barrier was too eager (maintainer: turn the HP threshold
-- down; Engorge talent adds barrier per engorged hero — see SteerHomeWhy).
BexRules.STEER_HOME_HP = 0.35
BexRules.STEER_KEEP = 2.0
BexRules.STEER_ALONE_DROP = 1.5

-- Why she goes home in the Mass, or nil: "hp" (under STEER_HOME_HP), "barrier" (barrier gone, a hero hit her, and HP
-- under STEER_HOME_HP), "retreat" (the retreat mode wants her out). o: hp, hurt, barrierGone, retreat.
-- Engorge talent special_bonus_unique_bex_engorge_shield_per_hero: shield_per_hero 350 per engorged enemy hero
-- (npc_dota_hero_bex.txt, client 7029). BarrierGone is inferred from an HP drop of BARRIER_DROP below Mass peak; that
-- can fire while a large engorge barrier still remains, so barrierGone+hurt alone must not send a healthy Mass home
-- (match 9142687804 t=3747 home=barrier at hp=0.89).
function BexRules.SteerHomeWhy(o)
	if o.retreat == true then
		return "retreat"
	end
	if o.hp < BexRules.STEER_HOME_HP then
		if o.barrierGone == true and o.hurt == true then
			return "barrier"
		end
		return "hp"
	end
	return nil
end

function BexRules.SteerHome(o)
	return BexRules.SteerHomeWhy(o) ~= nil
end

-- The Mass barrier (shield_base 600 / 1200 / 1800, "an all-damage barrier", npc_dota_hero_bex.txt and
-- abilities_english.txt, client 7029; plus Engorge talent shield_per_hero 350 per engorged enemy hero) takes the
-- damage before her HP does, and the bot API has no read of what is left (unverified: no barrier value among the unit
-- methods in docs/BOT_API_RUNTIME.md). So it is inferred: gone once her HP fell BARRIER_DROP below the most she had
-- since the Mass came up. HP lost past the barrier in another way (unverified whether any exists) would read as gone
-- early; howling-mass-barrier prints the HP and the peak.
BexRules.BARRIER_DROP = 0.05
function BexRules.BarrierGone(hp, peakHp)
	return hp < (peakHp or hp) - BexRules.BARRIER_DROP
end

-- The retreat mode breaks Bex's cast hold (the outpost mode at 1.50, mode_outpost_generic.lua) when it wants her out:
-- game 138, 7 of her 13 deaths show mode26/1.50 in the last 3.5s, over a retreat read up to 0.98 (t=2853, 3476
-- hard-retreat healthy-outnumbered). o: desire (bot._retreatDesireNow), line (bot._retreatLineNow, its tag), age
-- (seconds since the retreat mode last read it), mass (Howling Mass up), shriek (intentional Shriek tracked).
-- Not tag 388, the trip home to complete an item (game 138, t=3856: 1.50 with no enemy near, inside a Mass that
-- ended at HP 0.91): it is no danger. Not tag 143 (disarmed in a fight) while she is in The Howling Mass or her own
-- Shriek is running: Mass does not right-click, and Shriek self-disarms (live match 9142687804 ~14:00: hold-break
-- line=143 steered the Mass to the fountain while the team was winning). Real danger / hard-retreat tags still break.
BexRules.RETREAT_BREAK = 0.9
BexRules.RETREAT_BREAK_FRESH = 1.0
-- How long a break lasts after the last read that asked for it, so a desire dipping under 0.9 does not flip it back.
BexRules.RETREAT_BREAK_HOLD = 3.0
BexRules.RETREAT_NOT_DANGER = { [388] = true }
-- Tag 143 in mode_retreat_generic.lua: IsDisarmed() with enemies near. Own Shriek / Mass self-disarm only.
BexRules.RETREAT_SELF_DISARM = { [143] = true }
-- Tags 201 / 202 in mode_retreat_generic.lua: the hard retreat (HardRetreatDesire: over-attack under 60% HP, healthy
-- but outnumbered, and their 2-3s holds). Game 143 (#407 item 99): in The Howling Mass it broke the hold and rolled her
-- home 4 times at 58-95% HP (t=1324, 1947, 2079, 2703; 2703 three seconds after a Mass Shriek), while rolling into a
-- group is what the Mass is for. In the Mass it no longer breaks the hold unless her HP is under MASS_STAY_HP or
-- MASS_STAY_HITTERS or more enemy heroes hit her (coordinator, 2026-12-16). Outside the Mass it still breaks.
BexRules.RETREAT_HARD = { [201] = true, [202] = true }
BexRules.MASS_STAY_HP = 0.35
BexRules.MASS_STAY_HITTERS = 2
-- Which hold exemption a retreat read falls under: "self-disarm" (tag 143 in the Mass or her Shriek), "mass-ride" (a
-- healthy hard retreat in the Mass), or "-". [SHy-BEX] hold-break prints it as gate=; a break with gate= other than "-"
-- would be a bug (#407 item 99).
function BexRules.HoldGate(o)
	if BexRules.RETREAT_SELF_DISARM[o.line or -1] and (o.mass == true or o.shriek == true) then
		return "self-disarm"
	end
	if BexRules.MassRidesHardRetreat(o) then
		return "mass-ride"
	end
	return "-"
end
-- In the Mass a hard-retreat read is kept off: true when the read is a hard retreat she rides out. o: line, mass, hp,
-- hitters (enemy heroes that hit her in the last 1.5s or attack her now).
function BexRules.MassRidesHardRetreat(o)
	return BexRules.RETREAT_HARD[o.line or -1] == true
		and o.mass == true
		and (o.hp or 0) >= BexRules.MASS_STAY_HP
		and (o.hitters or 0) < BexRules.MASS_STAY_HITTERS
end
function BexRules.RetreatBreaksHold(o)
	if (o.age or math.huge) > BexRules.RETREAT_BREAK_FRESH then
		return false
	end
	if BexRules.RETREAT_NOT_DANGER[o.line or -1] then
		return false
	end
	if BexRules.RETREAT_SELF_DISARM[o.line or -1] and (o.mass == true or o.shriek == true) then
		return false
	end
	if BexRules.MassRidesHardRetreat(o) then
		return false
	end
	return (o.desire or 0) >= BexRules.RETREAT_BREAK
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
	local homeWhy = BexRules.SteerHomeWhy(o)
	if homeWhy ~= nil then
		local state, why = changeTo("fountain", "home")
		state.home = homeWhy
		return state, why
	end
	local groups = o.groups or {}
	-- The best group whose gate is not "alone", other than `except`.
	local function bestOpen(except)
		local best = nil
		for _, group in ipairs(groups) do
			if group ~= except and group.gate ~= "alone" and (best == nil or BetterGroup(group, best)) then
				best = group
			end
		end
		return best
	end
	if not s.picked then
		local best = bestOpen(nil)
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
			if
				group.gate ~= "alone" and (nearest == nil or (group.dist or math.huge) < (nearest.dist or math.huge))
			then
				nearest = group
			end
		end
		return changeTo(nearest and nearest.id, "gone")
	end
	-- None of ours near the kept target for STEER_ALONE_DROP seconds in a row: drop it.
	if kept.gate == "alone" then
		s.aloneSince = s.aloneSince or o.now
		if o.now - s.aloneSince >= BexRules.STEER_ALONE_DROP then
			local best = bestOpen(kept)
			return changeTo(best and best.id, "alone")
		end
	else
		s.aloneSince = nil
	end
	if o.now - (s.since or o.now) < BexRules.STEER_KEEP then
		return s, nil
	end
	local best = nil
	for _, group in ipairs(groups) do
		if
			group ~= kept
			and group.gate ~= "alone"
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
--   No Engorge while a hero it would swallow is Mad (o.mad >= 1, modifier_bex_madness_debuff; maintainer, 2026-12-13:
--   "bex should not engorge enemies that are under madness hitting themselves"): swallowed, he is disabled and
--   invulnerable for 2s, so his Mad attacks on himself and his allies stop. Only "save" still goes then.
-- o.heroesIn: enemy heroes within the radius; o.shrieking. Returns cast, why, dir ("tower" / "allies" / nil); the
-- Madness skip returns false, "mad".
-- STALL_BACK: engorge_duration 2.0 + AbilityCastPoint 0.3 + 0.2.
BexRules.STALL_BACK = 2.5
BexRules.ENGORGE_AHEAD = 900
BexRules.ENGORGE_ALLIES = 2
function BexRules.Engorge(o)
	if (o.heroesIn or 0) < 1 or o.shrieking then
		return false, nil, nil
	end
	if (o.mad or 0) >= 1 then
		if o.allyDying then
			return true, "save", nil
		end
		return false, "mad", nil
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

-- The tentacle's slam (bex_tendril_strike, npc_dota_hero_bex.txt client 7029: AbilityCastRange 800, strike_cast_range
-- 800, strike_radius 150, affected_by_aoe_increase): a line from the tentacle toward its target, and the target is "the
-- target in range with the highest Madness" (abilities_english.txt, DOTA_Tooltip_ability_bex_tendril_Note0). The
-- radius belongs to the tentacle's own ability, so bex_tendril's GetSpecialValueInt cannot read it: a constant here.
-- Whether the line runs its full 800 past a nearer target is unverified (the tooltip says "slams down in a line"):
-- the rule counts the full length, and tendril-result / the game shows whether the heroes behind were hit.
BexRules.TENDRIL_STRIKE_RADIUS = 150
BexRules.TENDRIL_STRIKE_LENGTH = 800
-- Candidate spots: rings around the group's densest point (maintainer, live game 2026-12-13: "put aside so the tentacle
-- would whip onto one direction and area, hitting many enemies"), every 360 / TENDRIL_ANGLES degrees.
BexRules.TENDRIL_RINGS = { 500, 600, 700 }
BexRules.TENDRIL_ANGLES = 24

-- The heroes a slam from (sx, sy) toward the point t hits: those within strike radius of the segment of strike length.
function BexRules.TendrilLineHits(sx, sy, tx, ty, points, radius, length)
	radius = radius or BexRules.TENDRIL_STRIKE_RADIUS
	length = length or BexRules.TENDRIL_STRIKE_LENGTH
	local dx, dy = tx - sx, ty - sy
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then
		return 1
	end
	local ux, uy = dx / dist, dy / dist
	local hits = 0
	for _, point in ipairs(points) do
		local px, py = point.x - sx, point.y - sy
		local along = px * ux + py * uy
		local side = px * uy - py * ux
		if along >= 0 and along <= length and side * side <= radius * radius then
			hits = hits + 1
		end
	end
	return hits
end

-- One candidate spot: reach (heroes within attackRange), line (the slam at the expected target: the highest Madness in
-- reach; when several share it, the worst of their lines, since the game's pick among them is unknown), lineAvg (the
-- mean over every hero in reach), target (index into points).
function BexRules.TendrilScore(sx, sy, points, attackRange, radius, length)
	local reach, sum, topMad, line, target = 0, 0, nil, nil, nil
	for i, point in ipairs(points) do
		local dx, dy = point.x - sx, point.y - sy
		if dx * dx + dy * dy <= attackRange * attackRange then
			reach = reach + 1
			local hits = BexRules.TendrilLineHits(sx, sy, point.x, point.y, points, radius, length)
			sum = sum + hits
			local mad = point.mad or 0
			if topMad == nil or mad > topMad then
				topMad, line, target = mad, hits, i
			elseif mad == topMad and hits < line then
				line, target = hits, i
			end
		end
	end
	return { x = sx, y = sy, reach = reach, line = line or 0, lineAvg = reach > 0 and sum / reach or 0, target = target }
end

-- Where the Scepter Tendril goes for a group: to one side of it, on the group's long axis, so each slam's line runs
-- through as many enemy heroes as possible. Candidates: the rings TENDRIL_RINGS around the densest point (400 circle),
-- within castRange of Bex, plus BexRules.TendrilSpot's spot (the line from Bex, short of the group). The best has the
-- highest line, then lineAvg, then reach; a tie goes to the spot nearer Bex (her side: the tentacle,
-- hits_to_destroy_tooltip 15, is not the first thing the enemies reach). points: { {x=, y=, mad=}, ... }; o:
-- castRange, attackRange, radius, length. Returns the score table (x, y, reach, line, lineAvg, target) or nil.
function BexRules.TendrilLineSpot(bx, by, points, o)
	o = o or {}
	local castRange = o.castRange or 900
	local attackRange = o.attackRange or 800
	local cx, cy = BexRules.DensestPoint(points, 400)
	if cx == nil then
		return nil
	end
	local candidates = {}
	local fx, fy = BexRules.TendrilSpot(bx, by, points, castRange, attackRange, 400)
	candidates[1] = { x = fx, y = fy }
	for _, ring in ipairs(BexRules.TENDRIL_RINGS) do
		for i = 0, BexRules.TENDRIL_ANGLES - 1 do
			local angle = 2 * math.pi * i / BexRules.TENDRIL_ANGLES
			local sx, sy = cx + ring * math.cos(angle), cy + ring * math.sin(angle)
			local dx, dy = sx - bx, sy - by
			if dx * dx + dy * dy <= castRange * castRange then
				candidates[#candidates + 1] = { x = sx, y = sy }
			end
		end
	end
	local best, bestDist = nil, nil
	for _, spot in ipairs(candidates) do
		local score = BexRules.TendrilScore(spot.x, spot.y, points, attackRange, o.radius, o.length)
		local dx, dy = spot.x - bx, spot.y - by
		local dist = dx * dx + dy * dy
		local better = best == nil
			or score.line > best.line
			or score.line == best.line and score.lineAvg > best.lineAvg + 1e-9
			or score.line == best.line
				and math.abs(score.lineAvg - best.lineAvg) <= 1e-9
				and (score.reach > best.reach or score.reach == best.reach and dist < bestDist)
		if better then
			best, bestDist = score, dist
		end
	end
	return best
end

-- A save Shriek under an enemy tower (game 186, 13:29): Bex at 0.37 HP, 223 from the Dire bot T1, cast a save Shriek for
-- Wraith King (`shriek-cast why=save ... hp=0.37`) and died in it (`chase-stop why=low-hp ... enemyDmg=475`). The
-- Shriek holds her still for its cast point and channel (AbilityCastPoint 0.3 + AbilityChannelTime 4.0,
-- npc_dota_hero_bex.txt). No save Shriek within the tower's attack range + SAVE_TOWER_MARGIN under SAVE_TOWER_HP, unless
-- the ally would die within the channel and she would not. o: towerDist (nil: no enemy tower near), towerRange, hp,
-- allyToDie, selfToDie (seconds, nil: nothing hits them). Returns "tower" or nil.
BexRules.SAVE_TOWER_MARGIN = 100
BexRules.SAVE_TOWER_HP = 0.45
BexRules.SAVE_TOWER_CHANNEL = 0.3 + 4.0
function BexRules.SaveShriekTowerBlock(o)
	if o.towerDist == nil or o.towerDist > (o.towerRange or 700) + BexRules.SAVE_TOWER_MARGIN then
		return nil
	end
	if (o.hp or 0) >= BexRules.SAVE_TOWER_HP then
		return nil
	end
	local channel = BexRules.SAVE_TOWER_CHANNEL
	if o.allyToDie ~= nil and o.allyToDie <= channel and (o.selfToDie == nil or o.selfToDie > channel) then
		return nil
	end
	return "tower"
end

return BexRules
