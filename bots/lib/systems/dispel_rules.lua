-- Pure rules for the dispel items (#562): plain values in, so tests/test_dispel.lua can check them without the bot API.
--
-- Game of 2026-12-24 (build e2219b5): Primal Beast used Black King Bar at the Ogre camp (t=4231, no enemy hero near,
-- Dire's last sight of him 38.5 s before). The Ogre Bruiser's Ogre Smash stuns heroes (scripts/npc/npc_units.txt,
-- npc_dota_neutral_ogre_mauler Ability1 = ogre_bruiser_ogre_smash; npc_abilities.txt: hero_stun_duration 2.4), and the
-- self-dispel read that stun as a reason to use the item. A creep's stun is not worth a dispel item: the item is kept for
-- the next fight unless a hero is part of it.
local DispelRules = {}

-- Visible enemy heroes this close to the unit mean a fight (the issue's ~1200; the same radius as the self-dispel's
-- "worth it" check in dispel.lua).
DispelRules.HERO_RADIUS = 1200
-- A hero damaged the unit this recently (seconds). This reads the unit's own damage record, so a hero in fog should
-- count too: unverified, the self-item line's enemies=0 heroHit=y will show it.
DispelRules.HERO_HIT_WITHIN = 2

-- e: {
--   enemies     visible enemy heroes within HERO_RADIUS of the unit
--   heroHit     a hero damaged the unit within HERO_HIT_WITHIN seconds
--   heroDebuff  one of the unit's listed debuffs is one only a hero (a hero spell or item) applies
-- }
-- Returns the hero cause that allows a dispel item ("near" | "hit" | "debuff"), or nil and "no-hero".
function DispelRules.HeroCause(e)
	if (e.enemies or 0) >= 1 then
		return "near"
	end
	if e.heroHit then
		return "hit"
	end
	if e.heroDebuff then
		return "debuff"
	end
	return nil, "no-hero"
end

-- Manta's dodge of a tracking spell projectile (#562): only one from an enemy hero is worth the item, the same test as
-- Fu.FindNotAttackProjectileIncoming (bots/lib/general_utils/projectile.lua): a caster that does not read (nil, in fog)
-- may be a hero and counts.
-- known: the caster handle reads; isHero, isEnemy: its answers. Returns "hero" | "fog", or nil and "not-hero" | "ally".
function DispelRules.DodgeCaster(known, isHero, isEnemy)
	if not known then
		return "fog"
	end
	if not isEnemy then
		return nil, "ally"
	end
	if not isHero then
		return nil, "not-hero"
	end
	return "hero"
end

return DispelRules
