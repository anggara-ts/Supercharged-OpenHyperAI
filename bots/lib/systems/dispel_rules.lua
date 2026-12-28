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
-- A hero damaged the unit this recently (seconds), read from the unit's own damage record.
DispelRules.HERO_HIT_WITHIN = 2

-- e: {
--   enemies     visible enemy heroes within HERO_RADIUS of the unit
--   heroHit     an enemy hero damaged the unit within HERO_HIT_WITHIN seconds (HitSource(...) == "enemy")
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

-- (#621) Where the unit's hero hit came from. Live game of 2026-12-28 (build 6ef1f7d, t=2646): Bloodseeker used Black
-- King Bar on Roshan's bash with no enemy hero near, `enemies=0 heroHit=y cause=hit`, one second after his own Bloodrage
-- (it drains its target, himself included: npc_dota_hero_bloodseeker.txt damage_pct 1.2, duration 8). The "any hero"
-- record counts a unit's own damage (and an ally's), so only an enemy player's damage is a hero hit.
-- r: {
--   anyHero  WasRecentlyDamagedByAnyHero read true
--   enemy    WasRecentlyDamagedByPlayer read true for an enemy player ID. A player ID needs no handle, so this reads
--            a hero in fog too (the Dust's unseen-damage check: game 049, Puck and Tinker hit from fog)
--   self     ... for the unit's own player ID
--   ally     ... for another player ID of our team
-- }
-- Returns "enemy" (the only one that counts), "self", "ally", "unknown" (any-hero read true, no player matched:
-- unverified what that is) or "n" (no hero hit).
function DispelRules.HitSource(r)
	if not r.anyHero then
		return "n"
	end
	if r.enemy then
		return "enemy"
	end
	if r.self then
		return "self"
	end
	if r.ally then
		return "ally"
	end
	return "unknown"
end

-- Manta's dodge of a tracking spell projectile (#562): not one from a neutral creep (the Mud Golem shards' unit-target
-- Hurl Boulder, npc_abilities.txt mud_golem_hurl_boulder) or from our own team. Every enemy-team caster still counts,
-- its summons and dominated creeps too (a brewling's boulder), and so does a caster that does not read (nil, in fog).
-- known: the caster handle reads; isOwnTeam, isNeutral: its team. Returns "enemy" | "fog", or nil and "ally" |
-- "neutral".
function DispelRules.DodgeCaster(known, isOwnTeam, isNeutral)
	if not known then
		return "fog"
	end
	if isOwnTeam then
		return nil, "ally"
	end
	if isNeutral then
		return nil, "neutral"
	end
	return "enemy"
end

return DispelRules
