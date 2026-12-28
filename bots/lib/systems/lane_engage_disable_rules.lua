-- Pure rules for one disable on the target of a wave-won engage (maintainer, game 171: "when our creep lane wave is
-- winning (the last enemy creep wave is being killed) heroes can start targetting enemy heroes with disables
-- (slow/stun) with hope that ally creep will help hit them"). No API calls: the API side (lane_engage_disable.lua)
-- passes plain values, so tests/test_lane_engage_disable_rules.lua can check them.
-- The wave-won engage (#345, lane_wave_engage.lua) only attacked; hero files cast their disables on a hero only in
-- their Fu.IsGoingOnSomeone branches (roam / team roam / attack / defend-ally modes), never in laning mode.
local Rules = {}

-- The lane disables, by ability name. cast: "unit" (on the hero) or "point" (on his predicted spot); effect from the
-- installed game files (scripts/npc/heroes/npc_dota_hero_<name>.txt, client of 2026-12-11; AbilityBehavior there):
--   lion_impale                  POINT | UNIT_TARGET: Earth Spike, a line stun; cast on his spot (cast point 0.3)
--   crystal_maiden_frostbite     UNIT_TARGET: Frostbite, a root with damage over time (cast point 0.3)
--   mars_spear                   POINT | DIRECTIONAL: Spear of Mars, damage and a knock-back, a stun when pinned
--   skeleton_king_hellfire_blast UNIT_TARGET: Wraithfire Blast, a stun then a slow with damage (cast point 0.35)
--   sniper_shrapnel              AOE | POINT: Shrapnel, a slow with damage in the area (charges, cast point 0.3)
Rules.DISABLES = {
	lion_impale = { cast = "point", effect = "stun" },
	crystal_maiden_frostbite = { cast = "unit", effect = "root" },
	mars_spear = { cast = "point", effect = "stun" },
	skeleton_king_hellfire_blast = { cast = "unit", effect = "stun" },
	sniper_shrapnel = { cast = "point", effect = "slow" },
}
-- Checked in this order (one spell per hero today; the order matters only if a hero gets two).
Rules.ORDER = {
	"lion_impale",
	"crystal_maiden_frostbite",
	"mars_spear",
	"skeleton_king_hellfire_blast",
	"sniper_shrapnel",
}

-- Mana kept for a later kill: the cast goes out when the bot keeps MANA_KEEP of its max mana after it, or when the
-- target is already under TARGET_LOW HP (the disable is the kill setup then).
Rules.MANA_KEEP = 0.5
Rules.TARGET_LOW = 0.6
-- A point spell is aimed this far into the cast (cast point + travel): at most LEAD_MAX seconds of his walk.
Rules.LEAD_MAX = 0.8
-- After the order the engage gives no attack order for the cast point plus this (turn and a frame), so the attack
-- order does not cancel the wind-up.
Rules.CAST_HOLD_PAD = 0.4
-- Into the cast range by this much at most: a spell is not cast from farther (the bot attacks / walks instead).
Rules.RANGE_PAD = 50

-- s: { known (the ability is in DISABLES), castable (IsFullyCastable), mana, maxMana, cost (GetManaCost), targetHp
-- (ratio), dist (bot to target), range (cast range), tried (this engage already cast one) }. Returns nil when it may cast,
-- else why not (for the skip line): "tried" | "unknown" | "not-ready" | "mana" | "range".
function Rules.Block(s)
	if s.tried then
		return "tried"
	end
	if not s.known then
		return "unknown"
	end
	if not s.castable then
		return "not-ready"
	end
	local maxMana = math.max(1, s.maxMana or 1)
	local after = ((s.mana or 0) - (s.cost or 0)) / maxMana
	if after < Rules.MANA_KEEP and (s.targetHp or 1) >= Rules.TARGET_LOW then
		return "mana"
	end
	if (s.dist or math.huge) > (s.range or 0) + Rules.RANGE_PAD then
		return "range"
	end
	return nil
end

-- Seconds to lead a point spell: cast point + the distance over speed (nil speed: no travel), capped.
function Rules.Lead(castPoint, dist, speed)
	local lead = (castPoint or 0)
	if speed ~= nil and speed > 0 then
		lead = lead + (dist or 0) / speed
	end
	return math.min(lead, Rules.LEAD_MAX)
end

return Rules
