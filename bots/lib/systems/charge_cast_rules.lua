-- Pure rule for Spirit Breaker's casts during Charge of Darkness (#47; bots/heroes/hero_spirit_breaker.lua wraps the
-- cast orders and asks it). No bot API calls: tests/test_charge_cast_rules.lua drives it with plain values.
--
-- Live game on build 56070de, 10:28: a save charge at Dark Willow ended after 2.0s, 752 from her, with no cancel of
-- ours; the only order that went through during it was a Blood Grenade cast (charge-end-read cast=item_blood_grenade).
-- In the earlier games 12 casts went out during a charge, all of them no-target items (Magic Wand, Phase Boots,
-- Shadow Blade), and 10 of those charges reached the target.
--
-- Game data (7.42 pak01_dir.vpk): scripts/npc/heroes/npc_dota_hero_spirit_breaker.txt, spirit_breaker_charge_of_darkness
-- is UNIT_TARGET | DONT_ALERT_TARGET | ROOT_DISABLES (not channelled), and neither its tooltip notes
-- (resource/localization/abilities_english.txt) nor the datafeed say what ends the charge. scripts/npc/items.txt:
-- item_blood_grenade is POINT | AOE with AbilityCastPoint 0.2 and no IMMEDIATE flag, while every item that did not end
-- a charge (item_magic_wand, item_phase_boots, item_invis_sword, item_silver_edge) is IMMEDIATE | NO_TARGET, and so is
-- spirit_breaker_bulldoze. That a targeted cast ends the charge is unverified in the game data; it matches the log.
-- So while the charge runs, a point-, unit- or tree-targeted cast order is refused (except the charge itself, a
-- retarget), and a no-target cast still goes out.
local Rules = {}

Rules.CHARGE_ABILITY = "spirit_breaker_charge_of_darkness"

-- The targeted cast orders of the bot API (docs/BOT_API_RUNTIME.md). Action_UseAbility (no target) is not here.
Rules.TARGETED_CAST_METHODS = {
	"Action_UseAbilityOnEntity",
	"Action_UseAbilityOnLocation",
	"Action_UseAbilityOnTree",
	"ActionPush_UseAbilityOnEntity",
	"ActionPush_UseAbilityOnLocation",
	"ActionPush_UseAbilityOnTree",
	"ActionQueue_UseAbilityOnEntity",
	"ActionQueue_UseAbilityOnLocation",
	"ActionQueue_UseAbilityOnTree",
}
local TARGETED = {}
for _, method in ipairs(Rules.TARGETED_CAST_METHODS) do
	TARGETED[method] = true
end

-- locked: the charge modifier is on and the charge lock holds (not a retreat out of a charge that is not the escape).
-- method: the order method name; abilityName: the cast ability or item name (nil when unreadable).
-- Returns true when the cast order must be refused.
function Rules.BlockCast(locked, method, abilityName)
	if not locked then
		return false
	end
	if not TARGETED[method] then
		return false
	end
	if abilityName == Rules.CHARGE_ABILITY then
		return false
	end
	return true
end

return Rules
