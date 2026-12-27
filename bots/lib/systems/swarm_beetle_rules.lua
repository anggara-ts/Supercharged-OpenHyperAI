-- Pure rules for Weaver's Swarm beetles on our heroes (#602; bots/lib/systems/swarm_beetle.lua calls them). Plain
-- values in, so tests/test_swarm_beetle_rules.lua checks them without the bot API.
--
-- Maintainer, 2026-12-27 (live game 089efa0): "bots don't kill the swarm when safe (not being engaged), prioritize below
-- heroes but on top of creeps".
--
-- Game data (local/game-data/2026-12-11 npc_dota_hero_weaver.txt, weaver_the_swarm; npc_units.txt,
-- npc_dota_weaver_swarm): 12 beetles, each latches on an enemy unit for "duration" 16 s and bites for "damage"
-- 18/23/28/33 every "attack_rate" 1.2/1.05/0.9/0.75 s (physical), each bite takes "armor_reduction" 1 armor (+0.5
-- talent); a beetle dies to "destroy_attacks" 3/4/4/5 attacks (+1 talent). The beetle unit: StatusHealth 100, armor 0,
-- bounty 32-34 gold and 20 XP (more than a lane creep), NO_ATTACK, MovementSpeed 0 (it rides on its host).
-- So a beetle on a bot left alone is 13-21 bites (234-693 damage and 13-21 armor at the cap) over its 16 s, and it
-- dies to 3-5 hits.
local Rules = {}

-- Team roam's desire for a beetle when it is safe: above the farm mode's VERYHIGH (0.9) and the laning mode's core
-- desire (0.79), below attack mode's top (0.95), so a fight on an enemy hero still wins. Not scaled by HP: the beetle
-- bites the host wherever it goes, so a hurt bot gains the most from killing it.
Rules.DESIRE = 0.93
-- A beetle within this of an allied hero (the bot too) rides on that hero. It has no movement of its own; a flying
-- beetle (750 speed, not latched yet) is not near a hero for long.
Rules.LATCH_RANGE = 150
-- The bot hits a beetle on an ally within its attack range + REACH_PAD (the plan's "attack range + 200").
Rules.REACH_PAD = 200
-- Unsafe: an enemy hero within the larger of its own and the bot's attack range, + SAFE_PAD.
Rules.SAFE_PAD = 100
-- A fight on an enemy hero the bot is on (attack / roam / defend-ally target, or its attack target) within this.
Rules.FIGHT_REACH = 1200
-- The Swarm's duration (game data above); a beetle gone a second before it would expire was killed.
Rules.DURATION = 16
-- The attack order on the same beetle again only after this many seconds (or when the bot attacks something else).
Rules.ORDER_GAP = 1.0
-- The log line: on a change of act / why / beetle, else at most every LOG_GAP seconds per bot.
Rules.LOG_GAP = 3
-- Hits to kill when the API reports the beetle's health on its 100-point scale: level 2-3 (game data: 3/4/4/5).
Rules.DEFAULT_ATTACKS = 4

-- Reach of the bot to a beetle.
function Rules.InReach(dist, attackRange)
	return dist <= (attackRange or 0) + Rules.REACH_PAD
end

-- Is the bot within an enemy hero's reach: the larger attack range of the two + SAFE_PAD.
function Rules.EnemyInRange(dist, enemyRange, botRange)
	return dist <= math.max(enemyRange or 0, botRange or 0) + Rules.SAFE_PAD
end

-- Why the bot does not hit the beetle now, or nil (hit it). o: attacked (an enemy hero's attack target is the bot),
-- inRange (an enemy hero within EnemyInRange), teamfight (Fu.IsInTeamFight), fight (on an enemy hero within
-- FIGHT_REACH), outnumbered (only for the mode hooks: team roam applies its own outnumbered cap).
function Rules.SkipWhy(o)
	if o.attacked then
		return "hero-attacking"
	end
	if o.inRange then
		return "hero-in-range"
	end
	if o.teamfight then
		return "teamfight"
	end
	if o.fight then
		return "fight"
	end
	if o.outnumbered then
		return "outnumbered"
	end
	return nil
end

-- Which of two beetles to take: one on the bot itself first, then the nearer one. a / b: { self = bool, dist = n }.
function Rules.Better(a, b)
	if b == nil then
		return true
	end
	if a.self ~= b.self then
		return a.self == true
	end
	return a.dist < b.dist
end

-- Hits left. Unverified which scale the bot API's GetHealth reports for an attack-count unit: a max health of 10 or
-- less reads as the hit count itself, more as the 100-point health split into DEFAULT_ATTACKS hits.
function Rules.HitsLeft(health, maxHealth)
	if health == nil or health <= 0 then
		return 0
	end
	if (maxHealth or 0) <= 10 then
		return math.ceil(health - 1e-6)
	end
	return math.ceil(health / maxHealth * Rules.DEFAULT_ATTACKS - 1e-6)
end

-- How a beetle the bot saw went away. age: seconds since this bot first saw it on a host (its latch can be earlier);
-- hostAlive: the host still lives; firstHits / lastHits: its hits left when first and last seen. Killed only when it
-- had taken a hit (a beetle dies to attacks, so each hit lowers it): age alone can't tell, a beetle first seen late
-- expires early by this bot's clock. Not hit and 15+ s old: expired; not hit and younger: unknown.
function Rules.GoneWhy(age, hostAlive, firstHits, lastHits)
	if hostAlive == false then
		return "host-dead"
	end
	if firstHits ~= nil and lastHits ~= nil and lastHits < firstHits then
		return "killed"
	end
	if age >= Rules.DURATION - 1 then
		return "expired"
	end
	return "unknown"
end

-- Give the attack order this think? Not when the bot already attacks it and the last order is under ORDER_GAP old.
function Rules.OrderDue(now, lastAt, attackingIt)
	return not attackingIt or now - (lastAt or -99) >= Rules.ORDER_GAP
end

-- Print the decision line now? On a change of the key (act, why, beetle), else every LOG_GAP seconds.
function Rules.LogDue(now, lastAt, key, lastKey)
	return key ~= lastKey or now - (lastAt or -99) >= Rules.LOG_GAP
end

return Rules
