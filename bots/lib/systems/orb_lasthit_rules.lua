-- Lane Illusory Orb last hits (#36, Puck; maintainer 2026-12-19: "make her cast orb to last hit while harassing,
-- especially when multiple creep is low health or creep is ranged/flagbearer. cast in a line with enemy hero when
-- possible"). Games 207-211: 8-25 last hits by 10:00 against Sniper's 31-45; her lane Orb went at Sniper only
-- (through=0 on 28 of 34 orb-harass casts in games 209-211). Plain numbers in, so tests/test_orb_lasthit_rules.lua can
-- check them without the bot API.
--
-- Game data (7.42, scripts/npc/heroes/npc_dota_hero_puck.txt, puck_illusory_orb): damage 70/140/210/280 magical,
-- radius 225, max_distance 1950, orb_speed 750 (450 is orb_vision), cast point 0.1, mana 90/100/110/120, cooldown
-- 12/11/10/9. The Orb flies its whole max_distance whatever point it is aimed at, so a line is the ray from Puck.
-- Creeps (scripts/npc/npc_units.txt): melee and ranged 0% magic resistance, flagbearer 40% (plus its aura's dynamic
-- total_magic_resistance, flagbearer_creep_aura_effect, radius 700), siege 80%. Bounty: melee 34-39, ranged 43-52,
-- flagbearer 34-39 (+10 bonus_gold from its aura), siege 59-72.
--
-- A creep entry: { x, y, hp, dmg, kind, attackGets, timed, lost }
--   hp          predicted HP when the Orb gets there (HP + regen - the attacks already on their way); <= 0: dead first
--   dmg         the Orb's damage after the creep's resistance (the hero file reads GetActualIncomingDamage)
--   kind        "melee" | "ranged" | "flag" | "siege" (LastHitRules.CreepKind)
--   attackGets  her own next attack kills it (in attack range, attack damage >= hp)
--   timed       the last-hit timing is winding up / holding her attack on it now
--   lost        she would lose it with her attack: an enemy hero contests it, or it is out of her reach
--   taken       an enemy hero denies it before the Orb gets there (OrbLastHit.EnemyTakes): the Orb does not kill it
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")

local OrbLastHit = {}

-- Score per killed creep, by bounty: ranged and flagbearer are worth more than a melee creep; a siege creep counts only
-- when the Orb really kills it (80% resistance: 56 damage at rank 4), then like a flagbearer.
OrbLastHit.KIND_WEIGHT = { melee = 1, ranged = 1.5, flag = 2, siege = 2 }
-- The line also passes within radius of the enemy hero: the harass the lane Orb was thrown for anyway.
OrbLastHit.HERO_BONUS = 1
-- The kinds one lone kill is worth an Orb for (the highest bounties, see above).
OrbLastHit.VALUABLE = { ranged = true, flag = true, siege = true }
-- Aim this far along the chosen line, not at the creep: in 24 games (086-211) the Orb strayed less the farther it was
-- aimed ([SHy-PUCK] orb-path, why=other, how=gone: aimed under 500 away 6-11% stayed within 225 of the line, aimed
-- 1500+ away 57-61%; mean largest offset 1221-1343 against 186-202).
OrbLastHit.AIM_DIST = 1900
-- An aim point closer than this to Puck has no direction.
OrbLastHit.MIN_AIM = 50
-- Mana: the Rift (100-130) stays after the Orb (the Orb + Jaunt / Rift escape), and at least this share of the pool.
-- 0.25 is the old two-creep rule's bar (mpRatio > 0.25). The harass needs 90% in effect (EscapeRules.SpareManaOrb's
-- regen * cooldown >= cost asks 7.5-13 mana/s); a last hit pays back in gold (2 melee creeps 68-78, 1 ranged
-- 43-52), so it gets the lower bar. In lane the Rift reserve is the binding one: StatusMana 75 + 23 int * 12 (the
-- engine's mana per int, not in the files) = 351 max mana at level 1, Orb 90 + Rift 100 = 190 (54%); level 5 (int
-- 38, 533 mana): Orb 110 + Rift 110 = 220 (41%).
OrbLastHit.MIN_MANA_RATIO = 0.25
-- An enemy hero this much beyond its attack range from the creep contests it.
OrbLastHit.CONTEST_MARGIN = 150
-- A creep farther than her attack range + this needs a walk: lost to her attack.
OrbLastHit.REACH_MARGIN = 200
-- No last-hit Orb with an enemy tower this close to Puck (tower attack range 700).
OrbLastHit.TOWER_RANGE = 850
-- The cast hold after the order: cast point (0.1) + this, so no attack order cuts the Orb in its cast point.
OrbLastHit.CAST_HOLD = 0.15
-- The result check waits this long after the last creep's Orb arrival (orb-lasthit-result).
OrbLastHit.RESULT_WAIT = 0.5
-- Fallback resistance when the engine's damage read is missing (npc_units.txt base values).
OrbLastHit.BASE_RESIST = { melee = 0, ranged = 0, flag = 0.4, siege = 0.8 }

function OrbLastHit.Weight(kind)
	return OrbLastHit.KIND_WEIGHT[kind] or 1
end

-- The Orb's damage to a creep: the engine's read (actual) when it is a number, else the raw damage less the kind's
-- base resistance.
function OrbLastHit.Damage(raw, kind, actual)
	if type(actual) == "number" and actual >= 0 then
		return actual
	end
	return (raw or 0) * (1 - (OrbLastHit.BASE_RESIST[kind] or 0))
end

-- Seconds until an enemy hero's next hit on a creep lands: the walk into its attack range, its attack point (the
-- wind-up at its attack speed) and, for a ranged hero, its projectile's flight. Its attack cooldown is left out (an
-- enemy's last attack time is not checked on the bot API, docs/BOT_API_RUNTIME.md "Attack timing"): the hit could
-- come later, never sooner. Game 213: Sniper's denies on Puck's Orb creeps had T=0.35-0.47 in his [SHy-LH] eta-check
-- lines (attack point 0.17, projectile 3000, npc_dota_hero_sniper.txt), the Orbs 0.6-2.2s (cast point 0.1 +
-- distance / 750).
function OrbLastHit.EnemyHitTime(dist, range, attackPoint, attackSpeed, projectileSpeed, moveSpeed)
	local walk = math.max(0, (dist or 0) - (range or 0))
	local t = (attackPoint or 0) / math.max(attackSpeed or 1, 0.1)
	if walk > 0 then
		t = t + walk / math.max(moveSpeed or 300, 100)
	end
	if (range or 0) > 320 and (projectileSpeed or 0) > 0 then
		t = t + math.min(dist or 0, range) / projectileSpeed
	end
	return t
end
-- The creep's lowest HP before the Orb gets there, for the race with an enemy hero: hp (the Orb's forecast, which
-- counts only the hits already on their way) less the damage per second of our lane creeps and towers on it (dps)
-- over the Orb's delay. The hits in flight are in both, so this can read low (a race the hero may not win).
function OrbLastHit.RaceHp(hp, dps, delay)
	return (hp or 0) - math.max(0, dps or 0) * math.max(0, delay or 0)
end
-- An enemy hero within its attack range + CONTEST_MARGIN takes the creep before the Orb (game 213: 8 of 19
-- orb-lasthit-result got=0; around 4 of them Sniper denied a creep, t=102-104, 210-212, 266-267, 300-301; the logs'
-- whole seconds can't tell a deny first from an Orb that missed): its hit lands before the Orb (hitTime < orbDelay),
-- and kills: its damage covers the creep's HP by the Orb's arrival (hp: OrbLastHit.RaceHp, the lowest HP before the
-- Orb; above that, no hit of his before the Orb kills it), which is under the deny bar (DenyRules.DENY_HP of its max
-- HP: Puck's Orb creeps are the enemy hero's own, so he can only deny them).
function OrbLastHit.EnemyTakes(dist, range, hitTime, orbDelay, enemyDamage, hp, maxHp)
	if type(hp) ~= "number" or type(enemyDamage) ~= "number" or type(hitTime) ~= "number" then
		return false
	end
	if (dist or math.huge) > (range or 0) + OrbLastHit.CONTEST_MARGIN then
		return false
	end
	if hitTime >= (orbDelay or 0) then
		return false
	end
	if hp > enemyDamage then
		return false
	end
	return type(maxHp) == "number" and maxHp > 0 and hp / maxHp < DenyRules.DENY_HP
end

-- The Orb kills it: alive when the Orb gets there, nobody takes it first, and the Orb's damage covers the rest.
function OrbLastHit.Kills(creep)
	return creep ~= nil
		and not creep.taken
		and type(creep.hp) == "number"
		and type(creep.dmg) == "number"
		and creep.hp > 0
		and creep.dmg >= creep.hp
end

-- The one creep her next attack takes anyway (not counted for the Orb): the timed one, else the most valuable creep
-- her attack kills. At most one: she attacks once per 1.7s (BaseAttackTime). busy: her attack is timed on a creep
-- not in the list, so no other creep is hers. Returns its index, or nil.
function OrbLastHit.ExemptIndex(creeps, busy)
	for i, creep in ipairs(creeps) do
		if creep.timed then
			return i
		end
	end
	if busy then
		return nil
	end
	local best, bestWeight = nil, -1
	for i, creep in ipairs(creeps) do
		if creep.attackGets and OrbLastHit.Kills(creep) and OrbLastHit.Weight(creep.kind) > bestWeight then
			best, bestWeight = i, OrbLastHit.Weight(creep.kind)
		end
	end
	return best
end

-- Distance from (px, py) to the segment from (sx, sy) along the unit direction (dx, dy) for len.
function OrbLastHit.SegmentDistance(sx, sy, dx, dy, len, px, py)
	local along = (px - sx) * dx + (py - sy) * dy
	if along < 0 then
		along = 0
	elseif along > len then
		along = len
	end
	local cx, cy = sx + dx * along, sy + dy * along
	return math.sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
end

-- The Orb thrown from (sx, sy) toward (tx, ty): what it kills and whether it hits the hero ({ x, y } or nil).
-- Returns nil when the point has no direction, else
-- { ax, ay (the aim point, aimDist along the line), score, kills, kinds (list), hero (bool), valuableLost (bool) }.
function OrbLastHit.ScoreLine(sx, sy, tx, ty, creeps, hero, radius, maxDist, exempt, aimDist)
	local dx, dy = tx - sx, ty - sy
	local len = math.sqrt(dx * dx + dy * dy)
	if len < OrbLastHit.MIN_AIM then
		return nil
	end
	dx, dy = dx / len, dy / len
	aimDist = math.min(aimDist or OrbLastHit.AIM_DIST, maxDist)
	local line = { ax = sx + dx * aimDist, ay = sy + dy * aimDist, score = 0, kills = 0, kinds = {}, hero = false }
	line.valuableLost = false
	for i, creep in ipairs(creeps) do
		if
			i ~= exempt
			and OrbLastHit.Kills(creep)
			and OrbLastHit.SegmentDistance(sx, sy, dx, dy, maxDist, creep.x, creep.y) <= radius
		then
			line.kills = line.kills + 1
			line.score = line.score + OrbLastHit.Weight(creep.kind)
			line.kinds[#line.kinds + 1] = creep.kind
			if OrbLastHit.VALUABLE[creep.kind] and creep.lost then
				line.valuableLost = true
			end
		end
	end
	if hero ~= nil and OrbLastHit.SegmentDistance(sx, sy, dx, dy, maxDist, hero.x, hero.y) <= radius then
		line.hero = true
		if line.kills > 0 then
			line.score = line.score + OrbLastHit.HERO_BONUS
		end
	end
	return line
end

-- The best line: toward each creep the Orb kills (the exempt one left out), toward the hero, and toward the midpoint of
-- each such creep and the hero. Higher score first, then more kills. Returns the line (nil when none) and the exempt
-- index.
function OrbLastHit.Best(sx, sy, creeps, hero, radius, maxDist, aimDist, busy)
	local exempt = OrbLastHit.ExemptIndex(creeps, busy)
	local points = {}
	if hero ~= nil then
		points[#points + 1] = { hero.x, hero.y }
	end
	for i, creep in ipairs(creeps) do
		if i ~= exempt and OrbLastHit.Kills(creep) then
			points[#points + 1] = { creep.x, creep.y }
			if hero ~= nil then
				points[#points + 1] = { (creep.x + hero.x) / 2, (creep.y + hero.y) / 2 }
			end
		end
	end
	local best = nil
	for _, point in ipairs(points) do
		local line = OrbLastHit.ScoreLine(sx, sy, point[1], point[2], creeps, hero, radius, maxDist, exempt, aimDist)
		if
			line ~= nil
			and (best == nil or line.score > best.score or (line.score == best.score and line.kills > best.kills))
		then
			best = line
		end
	end
	return best, exempt
end

-- Cast on this line? Returns cast, why: "multi" (2+ creeps die), "hero" (1 dies and the line hits the hero),
-- "valuable" (1 ranged / flagbearer / siege creep dies that her attack would lose), else false, "few".
function OrbLastHit.Decide(line)
	if line == nil or line.kills < 1 then
		return false, "few"
	end
	if line.kills >= 2 then
		return true, "multi"
	end
	if line.hero then
		return true, "hero"
	end
	if line.valuableLost then
		return true, "valuable"
	end
	return false, "few"
end

-- Mana for a last-hit Orb: the Rift stays after it, and the pool is at least MIN_MANA_RATIO full.
function OrbLastHit.SpareMana(mana, maxMana, orbCost, riftCost)
	if type(mana) ~= "number" or type(maxMana) ~= "number" or maxMana <= 0 or type(orbCost) ~= "number" then
		return false
	end
	if mana - orbCost < (riftCost or 0) then
		return false
	end
	return mana / maxMana >= OrbLastHit.MIN_MANA_RATIO
end

return OrbLastHit
