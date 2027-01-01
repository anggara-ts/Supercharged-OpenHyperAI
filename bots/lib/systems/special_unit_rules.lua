-- Pure rules for bots/lib/hero/special_units.lua (#185): plain numbers in, so tests/test_special_unit_rules.lua can
-- check them without the bot API.
local SpecialUnitRules = {}

local function remap(value, fromLow, fromHigh, toLow, toHigh)
	local ratio = (value - fromLow) / (fromHigh - fromLow)
	ratio = math.max(0, math.min(1, ratio))
	return toLow + (toHigh - toLow) * ratio
end

-- Undying's Tombstone. 7.42 (Valve datafeed hero_id=85 and npc_dota_hero_undying.txt in pak01_dir.vpk): pip health
-- tombstone_health / hits_to_destroy 5/6/7/8 (+4 talent), duration 30, radius 1200, a zombie next to every enemy in
-- the radius every 4/3.6/3.2/2.8s; zombies slow, Deathlust makes them faster on targets under 40% HP.
-- npc_units.txt: npc_dota_unit_tombstone1-4 StatusHealth 20/24/28/32, 4x the hit count. Which scale the bot API's
-- GetHealth reports is unverified, so: max health 20 or more reads 4 health per hero hit, less reads 1 (pips).
SpecialUnitRules.TOMBSTONE_RADIUS = 1200
SpecialUnitRules.TOMBSTONE_CLOSE = 600
SpecialUnitRules.TOMBSTONE_FEW_HITS = 3
SpecialUnitRules.TOMBSTONE_ALLIES = 2
SpecialUnitRules.TOMBSTONE_MIN_HP = 0.25
-- Attack mode tops out at 0.95 (games 064 / 065: 86 of the attack lines read 0.95, none higher).
SpecialUnitRules.TOMBSTONE_PRIORITY_DESIRE = 0.98
-- A bot slowed by the zombies hits a Tombstone this close that dies in TOMBSTONE_FEW_HITS hits instead of running.
SpecialUnitRules.TOMBSTONE_SLOW_HIT_RANGE = 400

function SpecialUnitRules.TombstoneHitsLeft(health, maxHealth)
	if health == nil or health <= 0 then
		return 0
	end
	local perHit = (maxHealth or 0) >= 20 and 4 or 1
	return math.ceil(health / perHit - 1e-6)
end

-- With enemy heroes in the fight (#185, game 069 37:39-37:49): Axe hit a full Tombstone (8 hits) alone with 3 allies
-- vs 4 enemies near, Puck at 17% and Vengeful Spirit at 39%; the close rule gave it 0.98 and all three died. Then the
-- Tombstone comes first only when it dies quickly: hits left / allied heroes on it within TOMBSTONE_KILL_TIME, at an
-- assumed TOMBSTONE_HITS_PER_SECOND per hero (about one attack a second: base attack time 1.7 with mid-game attack
-- speed; a guess, not game data), or TOMBSTONE_FEW_HITS hits or fewer. A hero with a teamfight spell ready (its
-- ultimate, or an initiator spell, X.TeamfightSpellReady) fights instead unless the Tombstone dies in
-- TOMBSTONE_TEAMFIGHT_HITS (maintainer, 2026-11-22: "idea of teamfight spell to keep fighting is good").
SpecialUnitRules.TOMBSTONE_FIGHT_RANGE = 1200
SpecialUnitRules.TOMBSTONE_HITTER_RANGE = 700
SpecialUnitRules.TOMBSTONE_HITS_PER_SECOND = 1
SpecialUnitRules.TOMBSTONE_KILL_TIME = 2.5
SpecialUnitRules.TOMBSTONE_TEAMFIGHT_HITS = 2
-- Seconds the allied heroes on it take to kill it (TOMBSTONE_HITS_PER_SECOND each; the bot counts as at least one).
function SpecialUnitRules.TombstoneKillTime(hitsLeft, hitters)
	return hitsLeft / (math.max(1, hitters or 1) * SpecialUnitRules.TOMBSTONE_HITS_PER_SECOND)
end

-- Kill the Tombstone first (above attack mode, no even-fight gate): close (TOMBSTONE_CLOSE), a few hits from dying
-- and inside its radius, or TOMBSTONE_ALLIES+ allied heroes inside its radius. Never while retreating or under
-- TOMBSTONE_MIN_HP. dist: bot to the Tombstone; alliesInRadius: allied heroes (the bot too) within the radius.
-- fight (nil: no enemy hero near): enemies = enemy heroes within TOMBSTONE_FIGHT_RANGE of the bot, hitters = allied
-- heroes (the bot too) within TOMBSTONE_HITTER_RANGE of the Tombstone, teamfightReady = a teamfight spell ready.
-- Returns the priority and, when the fight rule turned it down, why ("teamfight-ready" | "slow-kill").
function SpecialUnitRules.TombstonePriority(dist, hitsLeft, alliesInRadius, retreating, hpRatio, fight)
	if retreating or hpRatio < SpecialUnitRules.TOMBSTONE_MIN_HP then
		return false
	end
	local base = dist <= SpecialUnitRules.TOMBSTONE_CLOSE
		or hitsLeft <= SpecialUnitRules.TOMBSTONE_FEW_HITS and dist <= SpecialUnitRules.TOMBSTONE_RADIUS
		or alliesInRadius >= SpecialUnitRules.TOMBSTONE_ALLIES
	if not base or fight == nil or (fight.enemies or 0) <= 0 then
		return base
	end
	if fight.teamfightReady and hitsLeft > SpecialUnitRules.TOMBSTONE_TEAMFIGHT_HITS then
		return false, "teamfight-ready"
	end
	if
		hitsLeft <= SpecialUnitRules.TOMBSTONE_FEW_HITS
		or SpecialUnitRules.TombstoneKillTime(hitsLeft, fight.hitters) <= SpecialUnitRules.TOMBSTONE_KILL_TIME
	then
		return true
	end
	return false, "slow-kill"
end

-- The desire for the Tombstone and whether it is the priority case. Outside it the old rule: only when the fight is
-- even (alliesNear >= enemiesNear, heroes within 1600 of the bot) and not retreating; within attack range + 200 0.40
-- to 0.96 by the bot's HP, farther 0.56 (team roam then scales both by HP). fight: see TombstonePriority. When the
-- fight rule turned the priority down: 0 with a teamfight spell ready (fight), else the old rule held under
-- TOMBSTONE_FIGHT_CAP (below attack mode's 0.95, so a fight wins). Returns desire, priority, why.
SpecialUnitRules.TOMBSTONE_FIGHT_CAP = 0.9
function SpecialUnitRules.TombstoneDesire(
	dist,
	attackRange,
	hitsLeft,
	alliesInRadius,
	alliesNear,
	enemiesNear,
	retreating,
	hpRatio,
	fight
)
	local priority, why = SpecialUnitRules.TombstonePriority(dist, hitsLeft, alliesInRadius, retreating, hpRatio, fight)
	if priority then
		return SpecialUnitRules.TOMBSTONE_PRIORITY_DESIRE, true
	end
	if why == "teamfight-ready" then
		return 0, false, why
	end
	local desire = 0
	if alliesNear >= enemiesNear and not retreating then
		desire = dist <= attackRange + 200 and remap(hpRatio, 0.25, 0.9, 0.4, 0.96) or 0.56
	end
	if why ~= nil then
		desire = math.min(desire, SpecialUnitRules.TOMBSTONE_FIGHT_CAP)
	end
	return desire, false, why
end

-- A zombie-slowed bot hits the Tombstone instead of running to the fountain.
function SpecialUnitRules.TombstoneHitWhenSlowed(dist, hitsLeft)
	return dist <= SpecialUnitRules.TOMBSTONE_SLOW_HIT_RANGE and hitsLeft <= SpecialUnitRules.TOMBSTONE_FEW_HITS
end

-- Zeus's Nimbus (#526). Game data (datafeed hero_id=22, zuus_cloud): 30 s, a Lightning Bolt every 2.5 s on enemies
-- within 450, 8 hit pips, 125 gold. The base rules are the Banner's (1.0 in attack range, ...), so a bot in range
-- held 1.0 at any HP. Game 216: six Radiant deaths followed `special-unit-cloud why=in-range desire=1.00` picks at
-- even numbers or low HP: Techies t=1481 (hp 0.81 -> 0.15 hitting the cloud 3v3), Techies t=1864 (8% HP), Puck
-- t=1990 (a pick at ~25% HP), Wisp t=1993 (the pick beat its retreat hold of 0.93). The cloud is cast over a fight,
-- so "in range of it" is "standing in the fight". Now:
--   - in-range scales with own HP like the other rules: RemapValClamped(hp, 0.3, 0.9, 0, 1);
--   - in-range and near give 0 under CLOUD_MIN_HP ("low-hp"), and near is never above in-range at the same HP (a
--     step back must not raise the desire, or the bot walks in and out);
--   - in-range and near, with an enemy hero within attack range + CLOUD_FIGHT_REACH and the fight not ours (allies <
--     enemies within 1600, or our HP share below the healthiest of those enemy heroes'), are capped at the even
--     rule's value ("fight");
--   - never above a running retreat hold: at most its desire - 0.05, as team roam's outnumbered cap ("retreat-hold").
-- Team roam then scales any desire under 0.95 by HP again (mode_team_roam_generic.lua), as it does for near.
SpecialUnitRules.CLOUD_MIN_HP = 0.35
SpecialUnitRules.CLOUD_FIGHT_REACH = 300
local function cloudInRange(hp)
	return remap(hp, 0.3, 0.9, 0, 1)
end
local function cloudEven(hp)
	return remap(hp, 0.2, 0.9, 0, 0.7)
end
-- base: the distance / count rule that matched: "in-range" | "near" | "no-enemy" | "even".
-- o.hp: own HP ratio; o.allies / o.enemies: heroes within 1600 (the even rule's counts); o.fightEnemies: enemy heroes
-- within attack range + CLOUD_FIGHT_REACH; o.fightEnemyHp: the highest HP ratio among them; o.holdDesire: retreat's
-- desire while a retreat hold runs, else nil.
-- Returns desire, why (base, or the cap that cut it: "low-hp" | "fight" | "retreat-hold"), cut.
function SpecialUnitRules.CloudDesire(base, o)
	local hp = o.hp or 0
	local desire
	if base == "in-range" then
		desire = cloudInRange(hp)
	elseif base == "near" then
		desire = math.min(remap(hp, 0.1, 0.9, 0, 0.96), cloudInRange(hp))
	elseif base == "no-enemy" then
		desire = remap(hp, 0.2, 0.9, 0, 0.9)
	elseif base == "even" then
		desire = cloudEven(hp)
	else
		return 0, base, false
	end
	local why, cut = base, false
	if base == "in-range" or base == "near" then
		if hp < SpecialUnitRules.CLOUD_MIN_HP then
			return 0, "low-hp", true
		end
		local fightEnemies = o.fightEnemies or 0
		if fightEnemies > 0 and ((o.allies or 0) < (o.enemies or 0) or hp < (o.fightEnemyHp or 0)) then
			local cap = cloudEven(hp)
			if desire > cap then
				desire, why, cut = cap, "fight", true
			end
		end
	end
	if o.holdDesire ~= nil then
		local cap = math.max(0, o.holdDesire - 0.05)
		if desire > cap then
			desire, why, cut = cap, "retreat-hold", true
		end
	end
	return desire, why, cut
end

-- A Techies land mine (#410; maintainer, 2026-12-29: "remove the +200 range mine attack, and keep the desire 1. melee
-- hero need to walk and the mine could have blown before hit. the mine damage is quite big so we need to destroy it
-- when possible"). Game data (npc_dota_hero_techies.txt, techies_land_mines; GameValues: radius 500): radius 500,
-- activation_delay 1, damage 400/550/700 (magical), proximity_threshold 1.0; npc_units.txt npc_dota_techies_land_mine:
-- StatusHealth 4, tooltip_health_pips 1 (one hit kills it). A hero that walks within 500 starts the 1 s fuse, and a melee
-- hero still has to cross most of that 500 before its first hit, so the mine blows first. Before: 1 within attack
-- range, 0-0.96 by HP within attack range + 200, and farther 0-0.9 with no enemy hero near or 0-0.7 at even counts; all
-- but the first walked the bot onto the mine. Now: MINE_DESIRE within the bot's own attack range, else 0 (no walk).
SpecialUnitRules.MINE_DESIRE = 1
function SpecialUnitRules.MineDesire(dist, attackRange)
	if dist ~= nil and attackRange ~= nil and dist <= attackRange then
		return SpecialUnitRules.MINE_DESIRE
	end
	return 0
end

return SpecialUnitRules
