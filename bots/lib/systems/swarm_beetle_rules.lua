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
-- dies to 3-5 hits (3-6 with the talent).
-- The bot API reads its health as 4 per hit left: game 273 read max health 12/16/20/24 (= 4 x destroy_attacks 3/4/4/5,
-- +1 with the talent) and a hero hit took 4 (12 -> 8 -> 4).
local Rules = {}

-- Team roam's desire for a beetle when it is safe: above the farm mode's VERYHIGH (0.9) and the laning mode's core
-- desire (0.79), below attack mode's top (0.95), so a fight on an enemy hero still wins. Not scaled by HP (the beetle
-- bites the host wherever it goes, so a hurt bot gains the most from killing it), but under LOW_HP while retreat wants
-- the bot out it is not safe (LowHpRetreat). Push (0.99) outbids it: the push Think hits the beetle itself.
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
-- Health one hit takes, as the bot API reads it (game 273, see the top).
Rules.HIT_HP = 4
-- Unsafe for this many seconds after an enemy hero attacked the bot or stood in reach, and while the bot was damaged
-- by a hero within it (WasRecentlyDamagedByAnyHero; game 273: Weaver hit bots from out of sight at t=1207, 2857, 2885).
Rules.UNSAFE_MEMORY = 2
-- A beetle's bites at most, per second: 33 damage every 0.75 s at level 4 (game data above), before armor. A bot with
-- beetles on it that lost more than its beetles' bites over UNSAFE_MEMORY took other damage.
Rules.BITE_DPS = 44
-- Not safe under this HP while retreat's desire is RETREAT_HIGH or more (BOT_MODE_DESIRE_HIGH 0.75; unverified as the
-- best line: game 273 t=2857 wisp hp 0.08 and t=2885 sniper hp 0.04 died hitting a beetle in mode=retreat).
Rules.LOW_HP = 0.35
Rules.RETREAT_HIGH = 0.75

-- Reach of the bot to a beetle.
function Rules.InReach(dist, attackRange)
	return dist <= (attackRange or 0) + Rules.REACH_PAD
end

-- Is the bot within an enemy hero's reach: the larger attack range of the two + SAFE_PAD.
function Rules.EnemyInRange(dist, enemyRange, botRange)
	return dist <= math.max(enemyRange or 0, botRange or 0) + Rules.SAFE_PAD
end

-- Why the bot does not hit the beetle now, or nil (hit it). o: attacked (an enemy hero's attack target is the bot),
-- inRange (an enemy hero within EnemyInRange), heroDamage (HeroDamageUnsafe), recent (attacked / inRange read within
-- UNSAFE_MEMORY), lowHp (LowHpRetreat), tower (hit by a tower within UNSAFE_MEMORY), teamfight (Fu.IsInTeamFight),
-- fight (on an enemy hero within FIGHT_REACH), outnumbered (only for the mode hooks: team roam applies its own
-- outnumbered cap).
function Rules.SkipWhy(o)
	if o.attacked then
		return "hero-attacking"
	end
	if o.inRange then
		return "hero-in-range"
	end
	if o.heroDamage then
		return "hero-damage"
	end
	if o.recent then
		return "hero-recent"
	end
	if o.lowHp then
		return "low-hp"
	end
	if o.tower then
		return "tower"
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

-- Hits left: the health read over HIT_HP, rounded up (a hit by a creep or a tower can take less than a hero's 4).
function Rules.HitsLeft(health)
	if health == nil or health <= 0 then
		return 0
	end
	return math.ceil(health / Rules.HIT_HP - 1e-6)
end

-- An attacked / in-range read within UNSAFE_MEMORY seconds (unsafeAt: when it was last read, nil: never).
function Rules.Recent(now, unsafeAt)
	return unsafeAt ~= nil and now - unsafeAt < Rules.UNSAFE_MEMORY
end

-- Unsafe from hero damage? heroDamaged: WasRecentlyDamagedByAnyHero(UNSAFE_MEMORY); selfBeetles: the most beetles on
-- the bot over UNSAFE_MEMORY;
-- hpLoss: the bot's HP lost over UNSAFE_MEMORY. Unverified whether the beetles' own bites read as hero damage (the
-- damage is Weaver's): with beetles on the bot the read counts only when the bot lost more than they can bite (an
-- unseen Weaver's hits on top). A hero the bot can see hitting it is the attacked / inRange read.
function Rules.HeroDamageUnsafe(heroDamaged, selfBeetles, hpLoss)
	if not heroDamaged then
		return false
	end
	if (selfBeetles or 0) <= 0 then
		return true
	end
	return (hpLoss or 0) > selfBeetles * Rules.BITE_DPS * Rules.UNSAFE_MEMORY
end

-- Low HP while retreat wants the bot out (retreatDesire: retreat's last desire, nil when unknown).
function Rules.LowHpRetreat(hp, retreatDesire)
	return hp < Rules.LOW_HP and retreatDesire ~= nil and retreatDesire >= Rules.RETREAT_HIGH
end

-- How a beetle the team saw went away. age: seconds from when a bot first saw it on a host to when it was last seen
-- alive (its latch can be earlier); hostAlive: the host still lives; lastHits: its hits left when last seen (read every
-- think, so the last read is a frame before it went). Killed: one hit left at the last read (a beetle dies to
-- attacks). Else 15+ s seen: expired; else unknown.
function Rules.GoneWhy(age, hostAlive, lastHits)
	if hostAlive == false then
		return "host-dead"
	end
	if lastHits ~= nil and lastHits <= 1 then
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
