-- Pure rules for Crystal Maiden's spells on Roshan (#476, live game 188). No bot API calls, so
-- tests/test_crystal_maiden_rosh_rules.lua drives them with plain values; the hero file
-- (bots/heroes/hero_crystal_maiden.lua X.RoshanFrostbite / ConsiderQ's Roshan branch) reads the game and calls them.
--
-- Maintainer, live game 188 at 28:00: "CM seems to no longer use frostbite on roshan". SkillsComplement asks
-- ConsiderQ (Crystal Nova) before ConsiderW (Frostbite), and both Roshan branches wanted a flat 400 mana (the Nova one in
-- a second branch none at all), so a Nova on Roshan spent the mana first and the Frostbite rarely found 400.
-- Frostbite comes first on Roshan: it is a root that also disarms ("Encases an enemy unit in ice, prohibiting movement
-- and attack", Valve datafeed herodata hero_id=5, crystal_maiden_frostbite, read 2026-12-17), so for its duration
-- (1.5/2/2.5/3 s) Roshan hits nobody, which saves the team more HP than the Nova's damage (110/160/210/260).
-- Mana costs are read from the abilities (datafeed: Frostbite 125/135/145/155, Nova 115/135/155/175, Freezing Field
-- 250/425/600).

local Rules = {}

-- Freezing Field's mana is kept back once its cooldown is this close to ready (seconds; as crystal_nova_wave_rules).
Rules.FIELD_SOON = 15

-- Mana to keep for Freezing Field: its cost when it is learned and ready within FIELD_SOON, else 0.
function Rules.FieldKeep(fieldCost, fieldCooldown)
	if fieldCost == nil or fieldCost <= 0 then
		return 0
	end
	if (fieldCooldown or 0) > Rules.FIELD_SOON then
		return 0
	end
	return fieldCost
end

-- Frostbite on Roshan. o.disabled / o.disarmed: Roshan is already held (another root, a stun, a Frostbite still on him);
-- o.inRange; o.canCast: the spell block lets a single-target spell through (Fu.CanCastOnTargetAdvanced); o.mana,
-- o.frostbiteCost, o.fieldKeep. Returns cast (bool), why ("cast", "held", "range", "block", "mana").
function Rules.Frostbite(o)
	if o.disabled or o.disarmed then
		return false, "held"
	end
	if not o.inRange then
		return false, "range"
	end
	if o.canCast == false then
		return false, "block"
	end
	if (o.mana or 0) < (o.frostbiteCost or 0) + (o.fieldKeep or 0) then
		return false, "mana"
	end
	return true, "cast"
end

-- Crystal Nova on Roshan. o.frostbiteNow: Rules.Frostbite would cast this think; o.mana, o.novaCost, o.frostbiteCost
-- (the next Frostbite stays affordable after the Nova), o.fieldKeep. Returns cast (bool), why
-- ("cast", "frostbite-first", "mana").
function Rules.Nova(o)
	if o.frostbiteNow then
		return false, "frostbite-first"
	end
	if (o.mana or 0) < (o.novaCost or 0) + (o.frostbiteCost or 0) + (o.fieldKeep or 0) then
		return false, "mana"
	end
	return true, "cast"
end

return Rules
