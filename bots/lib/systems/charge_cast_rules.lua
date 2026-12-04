-- Pure rule for Spirit Breaker's casts during Charge of Darkness (#47; bots/heroes/hero_spirit_breaker.lua wraps the
-- cast orders and asks it). No bot API calls: tests/test_charge_cast_rules.lua drives it with plain values.
--
-- Live game on build 56070de, 10:28: a save charge at Dark Willow ended after 2.0s, 752 from her, with no cancel of
-- ours; the only order that went through during it was a Blood Grenade cast (charge-end-read cast=item_blood_grenade).
--
-- Game data (7.42 pak01_dir.vpk): scripts/npc/heroes/npc_dota_hero_spirit_breaker.txt, spirit_breaker_charge_of_darkness
-- is UNIT_TARGET | DONT_ALERT_TARGET | ROOT_DISABLES (not channelled), and neither its tooltip notes
-- (resource/localization/abilities_english.txt) nor the datafeed say which casts end the charge. scripts/npc/items.txt:
-- item_blood_grenade is POINT | AOE with AbilityCastPoint 0.2 and no IMMEDIATE flag. Not settled by the game data.
--
-- So it is an allowlist: while the charge lock holds, only these casts go out and every other cast order is refused,
-- no-target or not (maintainer, 2026-12-05: "not all non targeted items do not cancel charge. i'm not sure magic wand
-- don't stop charge. what i'm sure item like shadow blade, silver edge, bulldoze dont stop charge.").
--   spirit_breaker_charge_of_darkness  the charge itself (a new charge order)
--   spirit_breaker_bulldoze            maintainer; datafeed hero 71: "Can be used while charging"
--   item_invis_sword, item_silver_edge maintainer (game 102 and 2026-12-05)
--   item_magic_wand                    from the match logs only, not confirmed: 3 of 3 charges with a Wand cast ended
--                                      172-202 from the target (charge-end-read cast=item_magic_wand)
-- Refused, among others: item_phase_boots (logs: 1 of 3 charges with it ended near the target, 2 ended 1279 and 1719
-- away) and item_blood_grenade (the 10:28 charge above).
local Rules = {}

Rules.CHARGE_ABILITY = "spirit_breaker_charge_of_darkness"

Rules.ALLOWED_CASTS = {
	spirit_breaker_charge_of_darkness = true,
	spirit_breaker_bulldoze = true,
	item_invis_sword = true,
	item_silver_edge = true,
	item_magic_wand = true,
}

-- Every cast order of the bot API (docs/BOT_API_RUNTIME.md), no-target and targeted.
Rules.CAST_METHODS = {
	"Action_UseAbility",
	"Action_UseAbilityOnEntity",
	"Action_UseAbilityOnLocation",
	"Action_UseAbilityOnTree",
	"ActionPush_UseAbility",
	"ActionPush_UseAbilityOnEntity",
	"ActionPush_UseAbilityOnLocation",
	"ActionPush_UseAbilityOnTree",
	"ActionQueue_UseAbility",
	"ActionQueue_UseAbilityOnEntity",
	"ActionQueue_UseAbilityOnLocation",
	"ActionQueue_UseAbilityOnTree",
}

-- locked: the charge modifier is on and the charge lock holds (not a retreat out of a charge that is not the escape).
-- abilityName: the cast ability or item name (nil when unreadable: refused).
-- Returns true when the cast order must be refused.
function Rules.BlockCast(locked, abilityName)
	if not locked then
		return false
	end
	return Rules.ALLOWED_CASTS[abilityName] ~= true
end

return Rules
