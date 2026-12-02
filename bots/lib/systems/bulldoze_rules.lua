-- Pure rules for Spirit Breaker's Bulldoze (#136, game 102): cast it before a disable lands, and in a retreat under
-- pressure. No bot API calls, so tests/test_bulldoze_rules.lua drives them with plain values; the hero file
-- (bots/heroes/hero_spirit_breaker.lua X.ConsiderBulldozeIncoming / X.ConsiderBulldoze) reads the game and calls them.
--
-- Game data (Valve datafeed herodata hero_id=71, read 2026-12-02): spirit_breaker_bulldoze "gains movement speed and
-- status resistance to ram through enemies. Can be used while charging". status_resistance 40/50/60/70, movement_speed
-- 8/12/16/20 (%), duration 7, cast point 0, cooldown 22/20/18/16, mana 30/40/50/60, behavior 2052 (no target,
-- immediate). It is not a dispel: a stun or root already on him stays. Whether status resistance shortens a debuff
-- applied before the cast is unverified, so it goes out before the disable lands.
--
-- Maintainer, game 102 at 6:00 (PR #136): "do spirit breaker use bulldoze when disabled? it should use same rule for
-- self-dispel for debuff like lotus (before stun/slow/root)". Game 102 t=362-368: Dark Willow's Bramble Maze rooted
-- him at hp 0.79 (t=362.9), he died at t=368, and no Bulldoze was cast all game: the old rule cast it only in an engage
-- while hit, or in a retreat while the nearest enemy chased him (Dark Willow stood and cast).
local SpellStealRules = require(GetScriptDirectory() .. "/lib/systems/spell_steal_rules")
local DodgeRules = require(GetScriptDirectory() .. "/lib/systems/dodge_rules")

local Rules = {}

-- A projectile that lands within this many seconds gets the Bulldoze now. Bulldoze lasts 7s and has no cast point,
-- so an early cast loses little; a judgement value, not game data.
Rules.LEAD = 1.5
-- A disable zone cast at his feet counts this long after the cast callback reports it. Bramble Maze's root lands
-- 0.5-0.9s after the callback ([SHy-BRAMBLE] rooted age=0.5..0.9 in games 101 and 102); the datafeed's
-- initial_creation_delay is 0.3s, then one bramble every 0.075s (the probe's header, bramble_probe.lua).
Rules.ZONE_AGE = 1.0
-- How far from the cast point a zone reaches him. Bramble Maze: placement_range 500 + latch_range 90 (datafeed 7.42,
-- bramble_probe.lua's header). Other area disables: DEFAULT_ZONE_RADIUS, a judgement value around their usual
-- 225-375 radii, not read per spell.
Rules.ZONE_RADIUS = { dark_willow_bramble_maze = 590 }
Rules.DEFAULT_ZONE_RADIUS = 400
-- Retreat: hit by this many enemy heroes, or under RETREAT_HP while an enemy hero is close or hit him lately.
Rules.RETREAT_HIT_BY = 2
Rules.RETREAT_HP = 0.5

-- Is this spell a disable that Bulldoze's status resistance is worth spending on? A stun, root, hex, silence, taunt,
-- sleep or fear: Rubick's hand table (spell_steal_rules.lua KIND, area_disable / single_disable, checked against the
-- datafeed), the stun projectiles (stunProjectile: Fu.IsStunProjectileSpell) and the dangerous linear skillshots that
-- disable (dodge_rules.lua LINEAR, why stun / disable). Slows are not listed: no slow table read from game data exists
-- in the code yet, so a slow alone does not trigger it.
function Rules.IsDisable(name, stunProjectile)
	if name == nil then
		return false
	end
	if stunProjectile then
		return true
	end
	local kind = SpellStealRules.KIND[name]
	if kind == "area_disable" or kind == "single_disable" then
		return true
	end
	local spec = DodgeRules.LINEAR[name]
	return spec ~= nil and (spec.why == "stun" or spec.why == "disable")
end

-- A disable zone (an enemy area_disable cast with a location) reaches him: cast `age` seconds ago, its point `dist`
-- from him.
function Rules.ZoneReaches(name, age, dist)
	if name == nil or age == nil or dist == nil or age < 0 or age > Rules.ZONE_AGE then
		return false
	end
	if SpellStealRules.KIND[name] ~= "area_disable" then
		return false
	end
	return dist <= (Rules.ZONE_RADIUS[name] or Rules.DEFAULT_ZONE_RADIUS)
end

-- A projectile `tti` seconds from him (nil: unknown) gets the Bulldoze now: it lands within LEAD and the order can
-- still beat it (DodgeRules.LATENCY).
function Rules.InTime(tti)
	return tti ~= nil and tti >= DodgeRules.LATENCY and tti <= Rules.LEAD
end

-- In a retreat: "hit-by" (2+ enemy heroes hit him lately), "low-hp" (under RETREAT_HP while an enemy hero is close or
-- hit him lately), or nil. Chased or not (game 102 t=362: Dark Willow stood and cast). r: hitBy, hpRatio,
-- hitRecently, enemyClose.
function Rules.RetreatWhy(r)
	if (r.hitBy or 0) >= Rules.RETREAT_HIT_BY then
		return "hit-by"
	end
	if (r.hpRatio or 1) < Rules.RETREAT_HP and (r.hitRecently or r.enemyClose) then
		return "low-hp"
	end
	return nil
end

-- The chase cast (#136, maintainer after game 103: "no need to activate bulldoze upon arrival. use it when chasing or
-- almost being disabled"). Bulldoze's 8-20% move speed (datafeed hero 71) for an enemy hero getting away on foot.
-- CHASE_RANGE_MARGIN past his attack range, up to CHASE_MAX_DIST, at CHASE_HP or more: judgement values from the
-- coordinator.
Rules.CHASE_RANGE_MARGIN = 100
Rules.CHASE_MAX_DIST = 1200
Rules.CHASE_HP = 0.3
-- nil to cast, else why not. c: chasing (an attack or team-roam mode, or going on someone), charging, dist (to the
-- target hero, nil: none), attackRange, distGrew (the distance grew over the last ~0.5s), targetSpeed, ownSpeed,
-- hpRatio, invisible. Returns "not-chasing" | "charging" | "invisible" | "low-hp" | "no-target" | "in-range" | "far"
-- | "closing" (he catches up anyway).
function Rules.ChaseWhyNot(c)
	if not c.chasing then
		return "not-chasing"
	end
	if c.charging then
		return "charging"
	end
	if c.invisible then
		return "invisible"
	end
	if (c.hpRatio or 0) < Rules.CHASE_HP then
		return "low-hp"
	end
	if c.dist == nil then
		return "no-target"
	end
	if c.dist <= (c.attackRange or 0) + Rules.CHASE_RANGE_MARGIN then
		return "in-range"
	end
	if c.dist > Rules.CHASE_MAX_DIST then
		return "far"
	end
	if not c.distGrew and (c.targetSpeed or 0) < (c.ownSpeed or 0) then
		return "closing"
	end
	return nil
end

return Rules
