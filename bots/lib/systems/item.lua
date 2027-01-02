-- Shared bot system: item.
require(GetScriptDirectory() .. "/lib/systems/global_overrides")
local Role = require(GetScriptDirectory() .. "/lib/systems/role")
local RoshanDropRules = require(GetScriptDirectory() .. "/lib/systems/roshan_drop_rules")
local Item = {}
local specifiedItemSet = {
	["item_tpscroll"] = true,
	["item_travel_boots"] = true,
	["item_travel_boots_2"] = true,
	["item_blink"] = true,
	["item_black_king_bar"] = true,
	["item_manta"] = true,
	["item_force_staff"] = true,
}
local sDebugItems = {
	"item_mango_tree",
	"item_arcane_ring",
	"item_royal_jelly",
	"item_trusty_shovel",
	"item_clumsy_net",
	"item_essence_ring",
	"item_repair_kit",
	"item_greater_faerie_fire",
	"item_flicker",
	"item_ninja_gear",
	"item_illusionsts_cape",
	"item_havoc_hammer",
	"item_minotaur_horn",
	"item_force_boots",
	"item_woodland_striders",
	"item_fallen_sky",
	"item_ex_machina",
	"item_abyssal_blade",
	"item_ancient_janggo",
	"item_armlet",
	"item_black_king_bar",
	"item_blade_mail",
	"item_blink",
	"item_bloodstone",
	"item_bloodthorn",
	"item_bottle",
	"item_crimson_guard",
	"item_cyclone",
	"item_dagon",
	"item_dagon_2",
	"item_dagon_3",
	"item_dagon_4",
	"item_dagon_5",
	"item_diffusal_blade",
	"item_enchanted_mango",
	"item_ethereal_blade",
	"item_flask",
	"item_force_staff",
	"item_ghost",
	"item_glimmer_cape",
	"item_guardian_greaves",
	"item_heavens_halberd",
	"item_helm_of_the_dominator",
	"item_hurricane_pike",
	"item_invis_sword",
	"item_lotus_orb",
	"item_manta",
	"item_mekansm",
	"item_meteor_hammer",
	"item_mjollnir",
	"item_moon_shard",
	"item_nullifier",
	"item_orchid",
	"item_pipe",
	"item_refresher",
	"item_refresher_shard",
	"item_rod_of_atos",
	"item_satanic",
	"item_sheepstick",
	"item_shivas_guard",
	"item_silver_edge",
	"item_solar_crest",
	"item_sphere",
	"item_spirit_vessel",
	"item_tpscroll",
	"item_urn_of_shadows",
	"item_veil_of_discord",
}
local function ToSet(list)
	local set = {}
	for _, value in pairs(list) do
		set[value] = true
	end
	return set
end
local debugItemSet = ToSet(sDebugItems)
Item["sBasicItems"] = {
	"item_aegis",
	"item_boots_of_elves",
	"item_belt_of_strength",
	"item_blade_of_alacrity",
	"item_blades_of_attack",
	"item_blight_stone",
	"item_blink",
	"item_boots",
	"item_bottle",
	"item_branches",
	"item_broadsword",
	"item_chainmail",
	"item_cheese",
	"item_circlet",
	"item_clarity",
	"item_claymore",
	"item_cloak",
	"item_crown",
	"item_demon_edge",
	"item_dust",
	"item_eagle",
	"item_enchanted_mango",
	"item_energy_booster",
	"item_faerie_fire",
	"item_flask",
	"item_gauntlets",
	"item_gem",
	"item_ghost",
	"item_gloves",
	"item_holy_locket",
	"item_hyperstone",
	"item_infused_raindrop",
	"item_lifesteal",
	"item_magic_stick",
	"item_mantle",
	"item_mithril_hammer",
	"item_mystic_staff",
	"item_ogre_axe",
	"item_orb_of_frost",
	"item_platemail",
	"item_point_booster",
	"item_quarterstaff",
	"item_quelling_blade",
	"item_reaver",
	"item_refresher_shard",
	"item_ring_of_health",
	"item_ring_of_protection",
	"item_ring_of_regen",
	"item_robe",
	"item_relic",
	"item_sobi_mask",
	"item_shadow_amulet",
	"item_slippers",
	"item_smoke_of_deceit",
	"item_staff_of_wizardry",
	"item_talisman_of_evasion",
	"item_tango",
	"item_tango_single",
	"item_tpscroll",
	"item_ultimate_orb",
	"item_vitality_booster",
	"item_void_stone",
	"item_wind_lace",
	"item_ward_observer",
	"item_ward_sentry",
	"item_blitz_knuckles",
	"item_voodoo_mask",
	"item_fluffy_hat",
	"item_blood_grenade",
	"item_wizard_hat",
	"item_chasm_stone",
	"item_splintmail",
	"item_shawl",
}
Item["sSeniorItems"] = {
	"item_arcane_boots",
	"item_buckler",
	"item_basher",
	"item_dagon",
	"item_dagon_2",
	"item_dagon_3",
	"item_dagon_4",
	"item_dragon_lance",
	"item_force_staff",
	"item_headdress",
	"item_invis_sword",
	"item_kaya",
	"item_lesser_crit",
	"item_maelstrom",
	"item_mekansm",
	"item_essence_distiller",
	"item_specialists_array",
	"item_ring_of_basilius",
	"item_sange",
	"item_soul_booster",
	"item_travel_boots",
	"item_urn_of_shadows",
	"item_vanguard",
	"item_yasha",
	"item_rod_of_atos",
	"item_blink",
	"item_cyclone",
	"item_helm_of_the_dominator",
	"item_rod_of_atos",
}
Item["sTopItems"] = {
	"item_clarity",
	"item_tango",
	"item_flask",
	"item_faerie_fire",
	"item_enchanted_mango",
	"item_infused_raindrop",
	"item_blood_grenade",
	"item_abyssal_blade",
	"item_aether_lens",
	"item_armlet",
	"item_assault",
	"item_ancient_janggo",
	"item_aeon_disk",
	"item_bfury",
	"item_black_king_bar",
	"item_blade_mail",
	"item_bloodstone",
	"item_bloodthorn",
	"item_bottle",
	"item_bracer",
	"item_butterfly",
	"item_crimson_guard",
	"item_dagon_5",
	"item_desolator",
	"item_diffusal_blade",
	"item_echo_sabre",
	"item_ethereal_blade",
	"item_gem",
	"item_glimmer_cape",
	"item_guardian_greaves",
	"item_greater_crit",
	"item_hand_of_midas",
	"item_heart",
	"item_heavens_halberd",
	"item_hurricane_pike",
	"item_holy_locket",
	"item_kaya_and_sange",
	"item_lotus_orb",
	"item_manta",
	"item_mask_of_madness",
	"item_mjollnir",
	"item_monkey_king_bar",
	"item_moon_shard",
	"item_meteor_hammer",
	"item_null_talisman",
	"item_nullifier",
	"item_orb_of_frost",
	"item_phase_boots",
	"item_pipe",
	"item_power_treads",
	"item_radiance",
	"item_rapier",
	"item_refresher",
	"item_sange_and_yasha",
	"item_satanic",
	"item_sheepstick",
	"item_sphere",
	"item_shivas_guard",
	"item_silver_edge",
	"item_solar_crest",
	"item_soul_ring",
	"item_skadi",
	"item_spirit_vessel",
	"item_tpscroll",
	"item_tranquil_boots",
	"item_travel_boots_2",
	"item_veil_of_discord",
	"item_vladmir",
	"item_wraith_band",
	"item_yasha_and_kaya",
	"item_revenants_brooch",
	"item_boots_of_bearing",
	"item_essence_distiller",
	"item_specialists_array",
	"item_hydras_breath",
	"item_consecrated_wraps",
	"item_crellas_crozier",
}
local topItemSet = ToSet(Item["sTopItems"])
Item["tEarlyItem"] = {
	"item_clarity",
	"item_faerie_fire",
	"item_tango",
	"item_flask",
	"item_infused_raindrop",
	"item_bracer",
	"item_wraith_band",
	"item_null_talisman",
	"item_bottle",
	"item_soul_ring",
	-- Not the Refresher Shard or the Cheese (game 243, t=4767: Primal Beast sold the Shard he took at t=4181 for a
	-- free slot; both are in sNotSellItems, but this list does not read it).
	"item_blood_grenade",
	"item_branches",
	"item_gauntlets",
	"item_slippers",
	"item_circlet",
	"item_mantle",
}
Item["tSupportSellWhenFull"] = {
	"item_magic_wand",
	"item_magic_stick",
	"item_bracer",
	"item_wraith_band",
	"item_null_talisman",
	"item_infused_raindrop",
	"item_soul_ring",
	"item_bottle",
	"item_orb_of_frost",
	"item_blood_grenade",
	"item_ring_of_basilius",
	"item_urn_of_shadows",
	-- The team's one Mekansm, added after a support's boots by the team-item plan (#15, item_strategy.lua): sold for
	-- room late, like the Urn.
	"item_mekansm",
}
Item["tEarlyConsumableItem"] = {
	"item_clarity",
	"item_faerie_fire",
	"item_tango",
	"item_enchanted_mango",
	"item_flask",
	"item_infused_raindrop",
	"item_magic_stick",
	"item_quelling_blade",
	"item_branches",
	"item_blood_grenade",
	"item_gauntlets",
	"item_slippers",
	"item_circlet",
	"item_mantle",
	"item_magic_wand",
	"item_recipe_magic_wand",
	"item_magic_stick",
	"item_smoke_of_deceit",
}
Item["tEarlyBoots"] =
	{ "item_boots", "item_phase_boots", "item_power_treads", "item_tranquil_boots", "item_arcane_boots" }
Item["sCanNotSwitchItems"] = {
	"item_aegis",
	-- Swapped in from the backpack for a push; other swaps must not send it back.
	"item_roshans_banner",
	-- Game 032: every swap that would move a Ward Dispenser into the backpack was sent and had no
	-- effect (110 for Dust, 2 for the banner); wards are never the item moved out to make room.
	"item_ward_dispenser",
	"item_ward_observer",
	"item_ward_sentry",
	-- Swapped in to be eaten (game 032: Medusa's Vital Toadstool went back to the backpack).
	"item_foragers_health",
	"item_foragers_stats",
	"item_foragers_mana",
	"item_refresher_shard",
	"item_cheese",
	"item_bloodstone",
	"item_gem",
	"item_moon_shard",
	"item_black_king_bar",
	"item_famango",
	"item_great_famango",
	"item_greater_famango",
	-- A branch is a wand component. Parking it and pulling it back starts the backpack cooldown.
	"item_branches",
	-- Thrown from the main inventory only. Do not park it to make room for something else.
	"item_blood_grenade",
	-- Cast from a main slot only. Game 033: Witch Doctor and Shadow Shaman tried to swap a backpack
	-- Clarity in for their Dust every 6-13s from 7:21 to 33:39 (31 sent, none ever swapped back, so none took effect),
	-- and each one restarted the 11s swap gap for every other swap.
	"item_dust",
	-- Winter Wyvern's innate item (#47). scripts/npc/items.txt: UNSWAPPABLE, AllowedInBackpack 0. Game 070: once a
	-- real neutral took slot 16 it sat in main slot 2, and Dust was swapped in for it 20 times (24:46-50:40), every
	-- swap reverted ([SHy-ITEM] pull-check promote dust result=reverted dest=2(eldwurms_edda)).
	"item_eldwurms_edda",
}
Item["sSellList"] = {
	"item_black_king_bar",
	"item_quelling_blade",
	"item_ultimate_scepter",
	"item_magic_wand",
	"item_cyclone",
	"item_magic_wand",
	"item_shivas_guard",
	"item_magic_wand",
	"item_lotus_orb",
	"item_quelling_blade",
	"item_assault",
	"item_magic_wand",
	"item_assault",
	"item_quelling_blade",
	"item_assault",
	"item_orb_of_corrosion",
	"item_travel_boots",
	"item_magic_wand",
	"item_travel_boots",
	"item_phase_boots",
	"item_travel_boots_2",
	"item_phase_boots",
	"item_travel_boots",
	"item_arcane_boots",
	"item_assault",
	"item_ancient_janggo",
	"item_vladmir",
	"item_magic_wand",
	"item_solar_crest",
	"item_pavise",
	"item_spirit_vessel",
	"item_urn_of_shadows",
	"item_magic_wand",
	"item_recipe_magic_wand",
	"item_splintmail",
	"item_chainmail",
	"item_wizard_hat",
	"item_circlet",
}
local canNotSwitchItemSet = ToSet(Item["sCanNotSwitchItems"])
local sConsumableItems = {
	"item_clarity",
	"item_tango",
	"item_flask",
	"item_faerie_fire",
	"item_enchanted_mango",
	"item_infused_raindrop",
	"item_blood_grenade",
	"item_mango_tree",
	"item_royal_jelly",
	"item_greater_faerie_fire",
	"item_repair_kit",
	"item_cheese",
	"item_refresher_shard",
	"item_aegis",
}
local consumableItemSet = ToSet(sConsumableItems)
local sNotSellItems = {
	"item_abyssal_blade",
	"item_assault",
	"item_black_king_bar",
	"item_bloodstone",
	"item_bloodthorn",
	"item_butterfly",
	"item_bfury",
	"item_cheese",
	"item_crimson_guard",
	"item_pipe",
	"item_dust",
	"item_gem",
	"item_greater_crit",
	"item_guardian_greaves",
	"item_heart",
	"item_heavens_halberd",
	"item_hyperstone",
	"item_manta",
	"item_hurricane_pike",
	"item_mjollnir",
	"item_nullifier",
	"item_octarine_core",
	"item_radiance",
	"item_rapier",
	"item_refresher",
	"item_refresher_shard",
	"item_satanic",
	"item_sheepstick",
	"item_shivas_guard",
	"item_silver_edge",
	"item_skadi",
	"item_sphere",
	"item_ultimate_scepter",
	"item_travel_boots",
	"item_travel_boots_2",
	"item_ward_observer",
}
local notSellItemSet = ToSet(sNotSellItems)
local smallItemSet = { ["item_tpscroll"] = 1, ["item_flask"] = 1, ["item_enchanted_mango"] = 1 }
function Item.GetComponentList(itemName)
	local components = {}
	local componentSets = GetItemComponents(itemName)
	if #componentSets == 0 then
		components = { itemName }
	else
		local firstComponentSet = componentSets[1]
		for _, component in pairs(firstComponentSet) do
			components[#components + 1] = component
		end
	end
	return components
end
local sCompositeItems = {
	-- 7.42 items (game 204: [SHy-API] item ... parts= from GetItemComponents): Sabatons = Phase Boots + Armlet + recipe,
	-- Caduceus = Force Staff + Phylactery + recipe.
	"item_berserkers_sabatons",
	"item_caduceus",
	"item_abyssal_blade",
	"item_aether_lens",
	"item_arcane_boots",
	"item_armlet",
	"item_assault",
	"item_ancient_janggo",
	"item_aeon_disk",
	"item_bfury",
	"item_black_king_bar",
	"item_blade_mail",
	"item_bloodstone",
	"item_bloodthorn",
	"item_bracer",
	"item_buckler",
	"item_butterfly",
	"item_basher",
	"item_crimson_guard",
	"item_cyclone",
	"item_dagon",
	"item_dagon_2",
	"item_dagon_3",
	"item_dagon_4",
	"item_dagon_5",
	"item_desolator",
	"item_diffusal_blade",
	"item_dragon_lance",
	"item_echo_sabre",
	"item_ethereal_blade",
	"item_force_staff",
	"item_glimmer_cape",
	"item_guardian_greaves",
	"item_greater_crit",
	"item_hand_of_midas",
	"item_headdress",
	"item_heart",
	"item_heavens_halberd",
	"item_helm_of_the_dominator",
	"item_hurricane_pike",
	"item_holy_locket",
	"item_invis_sword",
	"item_kaya",
	"item_kaya_and_sange",
	"item_lotus_orb",
	"item_lesser_crit",
	"item_maelstrom",
	"item_magic_wand",
	"item_manta",
	"item_mask_of_madness",
	"item_mekansm",
	"item_mjollnir",
	"item_monkey_king_bar",
	"item_moon_shard",
	"item_meteor_hammer",
	"item_null_talisman",
	"item_nullifier",
	"item_oblivion_staff",
	"item_octarine_core",
	"item_orchid",
	"item_pers",
	"item_pipe",
	"item_radiance",
	"item_rapier",
	"item_refresher",
	"item_ring_of_basilius",
	"item_rod_of_atos",
	"item_sange",
	"item_sange_and_yasha",
	"item_satanic",
	"item_sheepstick",
	"item_sphere",
	"item_shivas_guard",
	"item_silver_edge",
	"item_solar_crest",
	"item_soul_booster",
	"item_soul_ring",
	"item_skadi",
	"item_spirit_vessel",
	"item_tranquil_boots",
	"item_travel_boots",
	"item_travel_boots_2",
	"item_urn_of_shadows",
	"item_ultimate_scepter_2",
	"item_vanguard",
	"item_veil_of_discord",
	"item_vladmir",
	"item_wraith_band",
	"item_yasha_and_kaya",
	"item_falcon_blade",
	"item_orb_of_corrosion",
	"item_witch_blade",
	"item_gungir",
	"item_mage_slayer",
	"item_overwhelming_blink",
	"item_swift_blink",
	"item_arcane_blink",
	"item_wind_waker",
	"item_revenants_brooch",
	"item_boots_of_bearing",
	"item_pavise",
	"item_phylactery",
	"item_harpoon",
	"item_disperser",
	"item_blood_grenade",
	"item_devastator",
	"item_essence_distiller",
	"item_specialists_array",
	"item_hydras_breath",
	"item_consecrated_wraps",
	"item_crellas_crozier",
	"item_new_1",
	"item_new_2",
	"item_new_3",
	"item_new_4",
	"item_new_5",
	"item_new_6",
}
-- The engine lists some recipes ahead of their ingredients. Buy the ingredients first.
local function RecipesLast(parts)
	if type(parts) ~= "table" then
		return parts
	end
	local ordered = {}
	for _, part in ipairs(parts) do
		if not string.find(part, "item_recipe_", 1, true) then
			ordered[#ordered + 1] = part
		end
	end
	for _, part in ipairs(parts) do
		if string.find(part, "item_recipe_", 1, true) then
			ordered[#ordered + 1] = part
		end
	end
	return ordered
end
for _, itemName in pairs(sCompositeItems) do
	Item[itemName] = RecipesLast(GetItemComponents(itemName)[1])
end
-- Boots of Travel 2 is Boots of Travel plus the recipe again (the recipe name the game reported
-- for it in game 020's purchases). Spelled out so the planner keeps level 1 as a step toward it.
Item["item_travel_boots_2"] = { "item_travel_boots", "item_recipe_travel_boots" }
Item["item_phase_boots"] = { "item_blades_of_attack", "item_boots", "item_chainmail" }
Item["item_power_treads_agi"] = { "item_boots", "item_boots_of_elves", "item_gloves" }
Item["item_power_treads_int"] = { "item_boots", "item_robe", "item_gloves" }
Item["item_power_treads_str"] = { "item_boots", "item_belt_of_strength", "item_gloves" }
Item["item_power_treads"] = { "item_boots", "item_belt_of_strength", "item_gloves" }
Item["item_ultimate_scepter"] =
	{ "item_point_booster", "item_ogre_axe", "item_blade_of_alacrity", "item_staff_of_wizardry" }
-- Stick and two branches do not combine on their own. The recipe has to be bought
-- with them, before the build moves on to boots.
Item["item_magic_wand"] = { "item_magic_stick", "item_branches", "item_branches", "item_recipe_magic_wand" }
-- Claymore and Blades of Attack do not combine on their own.
Item["item_lesser_crit"] = { "item_claymore", "item_blades_of_attack", "item_recipe_lesser_crit" }
Item["item_yasha"] = { "item_boots_of_elves", "item_blade_of_alacrity", "item_recipe_yasha" }
local itemAliases = {
	["item_double_tango"] = "item_tango",
	["item_double_clarity"] = "item_clarity",
	["item_double_flask"] = "item_flask",
	["item_double_enchanted_mango"] = "item_enchanted_mango",
	["item_broken_satanic"] = "item_satanic",
	["item_power_treads_agi"] = "item_power_treads",
	["item_power_treads_int"] = "item_power_treads",
	["item_power_treads_str"] = "item_power_treads",
	["item_mid_outfit"] = "item_power_treads",
	["item_medusa_outfit"] = "item_power_treads",
	["item_templar_assassin_outfit"] = "item_power_treads",
	["item_ranged_carry_outfit"] = "item_power_treads",
	["item_melee_carry_outfit"] = "item_power_treads",
	["item_phantom_assassin_outfit"] = "item_power_treads",
	["item_juggernaut_outfit"] = "item_phase_boots",
	["item_huskar_outfit"] = "item_phase_boots",
	["item_sven_outfit"] = "item_phase_boots",
	["item_bristleback_outfit"] = "item_power_treads",
	["item_tank_outfit"] = "item_power_treads",
	["item_dragon_knight_outfit"] = "item_soul_ring",
	["item_mage_outfit"] = "item_tranquil_boots",
	["item_crystal_maiden_outfit"] = "item_magic_wand",
	["item_priest_outfit"] = "item_arcane_boots",
}
Item["item_double_branches"] = { "item_branches", "item_branches" }
-- Two Gauntlets as one build entry. Two separate "item_gauntlets" entries do not work: the
-- second reads as done as soon as the first is owned.
Item["item_double_gauntlets"] = { "item_gauntlets", "item_gauntlets" }
Item["item_double_tango"] = { "item_tango", "item_tango" }
Item["item_double_clarity"] = { "item_clarity", "item_clarity" }
Item["item_double_flask"] = { "item_flask", "item_flask" }
Item["item_double_enchanted_mango"] = { "item_enchanted_mango", "item_enchanted_mango" }
Item["item_double_circlet"] = { "item_circlet", "item_circlet" }
Item["item_double_slippers"] = { "item_slippers", "item_slippers" }
Item["item_double_mantle"] = { "item_mantle", "item_mantle" }
Item["item_double_gauntlets"] = { "item_gauntlets", "item_gauntlets" }
Item["item_double_wraith_band"] = { "item_wraith_band", "item_wraith_band" }
Item["item_double_null_talisman"] = { "item_null_talisman", "item_null_talisman" }
Item["item_double_bracer"] = { "item_bracer", "item_bracer" }
Item["item_double_crown"] = { "item_crown", "item_crown" }
Item["item_broken_hurricane_pike"] = { "item_force_staff", "item_recipe_hurricane_pike" }
Item["item_broken_silver_edge"] = { "item_blitz_knuckles", "item_broadsword", "item_recipe_silver_edge" }
Item["item_broken_bfury"] = { "item_ring_of_health", "item_void_stone", "item_broadsword", "item_claymore" }
Item["item_broken_satanic"] = { "item_reaver", "item_claymore" }
Item["item_broken_soul_ring"] = { "item_ring_of_protection", "item_recipe_soul_ring" }
Item["item_four_branches"] = { "item_branches", "item_branches", "item_branches", "item_branches" }
Item["item_six_branches"] =
	{ "item_branches", "item_branches", "item_branches", "item_branches", "item_branches", "item_branches" }
Item["item_mid_outfit"] = {
	"item_tango",
	"item_faerie_fire",
	"item_double_branches",
	"item_wraith_band",
	"item_flask",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_power_treads_agi",
}
Item["item_medusa_outfit"] = {
	"item_null_talisman",
	"item_double_branches",
	"item_null_talisman",
	"item_null_talisman",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_power_treads_int",
}
Item["item_templar_assassin_outfit"] = {
	"item_tango",
	"item_faerie_fire",
	"item_double_branches",
	"item_wraith_band",
	"item_flask",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_power_treads_agi",
	"item_blight_stone",
}
Item["item_ranged_carry_outfit"] = {
	"item_tango",
	"item_flask",
	"item_double_branches",
	"item_slippers",
	"item_circlet",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_recipe_wraith_band",
	"item_power_treads_agi",
	"item_infused_raindrop",
}
Item["item_melee_carry_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_slippers",
	"item_recipe_wraith_band",
	"item_recipe_magic_wand",
	"item_power_treads_agi",
}
Item["item_phantom_assassin_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_slippers",
	"item_recipe_wraith_band",
	"item_recipe_magic_wand",
	"item_power_treads_agi",
	"item_blight_stone",
}
Item["item_juggernaut_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_slippers",
	"item_recipe_wraith_band",
	"item_recipe_magic_wand",
	"item_phase_boots",
	"item_wraith_band",
}
Item["item_huskar_outfit"] = {
	"item_tango",
	"item_flask",
	"item_double_branches",
	"item_gauntlets",
	"item_circlet",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_recipe_bracer",
	"item_boots",
	"item_bracer",
	"item_blades_of_attack",
	"item_chainmail",
}
Item["item_sven_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_gauntlets",
	"item_recipe_bracer",
	"item_recipe_magic_wand",
	"item_phase_boots",
}
Item["item_bristleback_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_gauntlets",
	"item_recipe_bracer",
	"item_recipe_magic_wand",
	"item_power_treads_str",
}
Item["item_tank_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_magic_stick",
	"item_gauntlets",
	"item_recipe_bracer",
	"item_recipe_magic_wand",
	"item_power_treads_str",
}
Item["item_dragon_knight_outfit"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_double_branches",
	"item_gauntlets",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_gauntlets",
	"item_power_treads_str",
	"item_broken_soul_ring",
}
Item["item_priest_outfit"] = {
	"item_tango",
	"item_tango",
	"item_branches",
	"item_magic_stick",
	"item_branches",
	"item_recipe_magic_wand",
	"item_arcane_boots",
	"item_flask",
	"item_urn_of_shadows",
}
Item["item_mage_outfit"] = {
	"item_tango",
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_recipe_null_talisman",
	"item_tranquil_boots",
	"item_flask",
}
Item["item_crystal_maiden_outfit"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_magic_stick",
	"item_recipe_magic_wand",
	"item_recipe_null_talisman",
	"item_arcane_boots",
	"item_flask",
}
Item["PvN_priest"] = {
	"item_tango",
	"item_flask",
	"item_bracer",
	"item_power_treads_int",
	"item_bracer",
	"item_ghost",
	"item_glimmer_cape",
	"item_aeon_disk",
	"item_cyclone",
	"item_sphere",
	"item_sheepstick",
	"item_moon_shard",
}
Item["PvN_mage"] = {
	"item_tango",
	"item_flask",
	"item_bracer",
	"item_power_treads_int",
	"item_bracer",
	"item_ghost",
	"item_glimmer_cape",
	"item_aeon_disk",
	"item_lotus_orb",
	"item_force_staff",
	"item_sheepstick",
	"item_moon_shard",
}
Item["PvN_melee_carry"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_blade_mail",
	"item_heavens_halberd",
	"item_diffusal_blade",
	"item_travel_boots",
	"item_abyssal_blade",
	"item_moon_shard",
}
Item["PvN_str_carry"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_bracer",
	"item_bracer",
	"item_power_treads_str",
	"item_blade_mail",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_abyssal_blade",
	"item_moon_shard",
}
Item["PvN_ranged_carry"] = {
	"item_tango",
	"item_flask",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_wraith_band",
	"item_dragon_lance",
	"item_ghost",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_broken_hurricane_pike",
	"item_bloodthorn",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_tank"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_bracer",
	"item_bracer",
	"item_power_treads_str",
	"item_blade_mail",
	"item_crimson_guard",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_assault",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_mid"] = {
	"item_tango",
	"item_flask",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_dragon_lance",
	"item_ghost",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_broken_hurricane_pike",
	"item_bloodthorn",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_antimage"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_blade_mail",
	"item_broken_bfury",
	"item_manta",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_abyssal_blade",
	"item_skadi",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_huskar"] = {
	"item_tango",
	"item_flask",
	"item_bracer",
	"item_bracer",
	"item_bracer",
	"item_power_treads_agi",
	"item_dragon_lance",
	"item_blade_mail",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_broken_hurricane_pike",
	"item_heart",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_clinkz"] = {
	"item_tango",
	"item_flask",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_dragon_lance",
	"item_blade_mail",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_solar_crest",
	"item_broken_hurricane_pike",
	"item_bloodthorn",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_BH"] = {
	"item_tango",
	"item_flask",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_ghost",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_solar_crest",
	"item_abyssal_blade",
	"item_bloodthorn",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_TA"] = {
	"item_tango",
	"item_flask",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_dragon_lance",
	"item_ghost",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_desolator",
	"item_broken_hurricane_pike",
	"item_bloodthorn",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_PA"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_blade_mail",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_desolator",
	"item_abyssal_blade",
	"item_nullifier",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_PL"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_wraith_band",
	"item_wraith_band",
	"item_power_treads_agi",
	"item_diffusal_blade",
	"item_blade_mail",
	"item_manta",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_abyssal_blade",
	"item_moon_shard",
	"item_travel_boots_2",
}
Item["PvN_OM"] = {
	"item_tango",
	"item_flask",
	"item_quelling_blade",
	"item_bracer",
	"item_bracer",
	"item_power_treads_int",
	"item_ghost",
	"item_hand_of_midas",
	"item_heavens_halberd",
	"item_travel_boots",
	"item_sheepstick",
	"item_moon_shard",
	"item_travel_boots_2",
}
function Item.IsConsumableItem(itemName)
	return consumableItemSet[itemName] == true
end
function Item.IsSmallItem(itemName)
	return smallItemSet[itemName] ~= nil
end
function Item.IsNeutralItem(itemName)
	return tNeutralItemLevelList[itemName] ~= nil
end
function Item.GetNeutralItemLevel(itemName)
	return tNeutralItemLevelList[itemName] or 0
end
function Item.GetMinTeamNeutralItemLevel()
	local minLevel = 999
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil then
			local neutralItem = member:GetItemInSlot(16)
			if neutralItem ~= nil then
				local neutralItemName = neutralItem:GetName()
				if Item.GetNeutralItemLevel(neutralItemName) < minLevel then
					minLevel = Item.GetNeutralItemLevel(neutralItemName)
				end
			else
				minLevel = 0
				break
			end
		end
	end
	return minLevel
end
function Item.GetInUseNeutralItemLevel(hero)
	local neutralItem = hero:GetItemInSlot(16)
	if neutralItem ~= nil then
		local neutralItemName = neutralItem:GetName()
		return Item.GetNeutralItemLevel(neutralItemName)
	end
	return 0
end
function Item.IsNotSellItem(itemName)
	return notSellItemSet[itemName] == true
end
function Item.IsCanNotSwitchItem(itemName)
	return canNotSwitchItemSet[itemName] == true
end
function Item.IsDebugItem(itemName)
	return debugItemSet[itemName] == true
end
function Item.IsSpecifiedItem(itemName)
	return specifiedItemSet[itemName] == true
end
function Item.IsTopItem(itemName)
	return topItemSet[itemName] == true
end
function Item.HasItem(hero, itemName)
	return hero:FindItemSlot(itemName) >= 0
end
function Item.HasItemWithName(hero, namePattern)
	for slot = 0, 8 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			if string.find(item:GetName(), namePattern) then
				return true
			end
		end
	end
	return false
end
function Item.IsItemInHero(itemName)
	return Item.IsItemInTargetHero(itemName, GetBot())
end
function Item.IsItemInTargetHero(itemName, hero)
	if itemName == "item_double_flask" then
		return Item.IsItemInHero("item_flask")
	end
	if itemName == "item_flask" and GetItemStockCount("item_flask") == 0 then
		return true
	end
	if itemAliases[itemName] ~= nil then
		return Item.IsItemInHero(itemAliases[itemName])
	end
	if string.find(itemName, "item_double") ~= nil then
		return Item.GetItemCountInSolt(hero, string.gsub(itemName, "_double", ""), 0, 8) >= 2
	end
	if string.find(itemName, "PvN_") ~= nil then
		return Item.IsItemInHero("item_moon_shard")
	end
	if itemName == "item_ultimate_scepter" and hero:HasScepter() then
		return true
	end
	if itemName == "item_moon_shard" and hero:HasModifier("modifier_item_moon_shard_consumed") then
		return true
	end
	if itemName == "item_ultimate_scepter_2" then
		return hero:HasScepter() and hero:FindItemSlot("item_ultimate_scepter") < 0
	end
	local slot = hero:FindItemSlot(itemName)
	return slot >= 0 and (slot <= 8 or Item.IsTopItem(itemName))
end
-- Basic items still to buy for a list. Owned copies are counted, and each owned copy covers
-- one entry only, so a recipe that needs two of a part (Soul Ring: two Gauntlets) buys the
-- second one. The old single "last repeat item" flag was shared with every other call and
-- often lost, so a Techies with one Gauntlets got only the Soul Ring recipe.
function Item.GetBasicItems(itemList, owned)
	local bot = GetBot()
	owned = owned or {}
	local basicItems = {}
	for _, itemName in pairs(itemList) do
		if owned[itemName] == nil then
			if Item.IsItemInHero(itemName) then
				owned[itemName] = math.max(1, Item.GetItemCountInSolt(bot, itemName, 0, 8))
			else
				owned[itemName] = 0
			end
		end
		if owned[itemName] > 0 then
			owned[itemName] = owned[itemName] - 1
		elseif Item[itemName] ~= nil then
			for _, basicItem in pairs(Item.GetBasicItems(Item[itemName], owned)) do
				basicItems[#basicItems + 1] = basicItem
			end
		else
			basicItems[#basicItems + 1] = itemName
		end
	end
	return basicItems
end
function Item.GetMainInvLessValItemSlot(hero)
	local lowestCost = 10000
	local lowestSlot = -1
	for slot = 0, 5 do
		local item = hero:GetItemInSlot(slot)
		if item == nil then
			return slot
		end
		if item ~= nil and not Item.IsCanNotSwitchItem(item:GetName()) then
			local cost = GetItemCost(item:GetName())
			if cost < lowestCost then
				lowestCost = cost
				lowestSlot = slot
			end
		end
	end
	return lowestSlot
end
function Item.GetBodyInvLessValItemSlot(hero)
	local lowestCost = 10000
	local lowestSlot = -1
	for slot = 0, 8 do
		local item = hero:GetItemInSlot(slot)
		if item == nil then
			return slot, -1
		end
		if item ~= nil and not Item.IsCanNotSwitchItem(item:GetName()) then
			local cost = GetItemCost(item:GetName())
			if cost < lowestCost then
				lowestCost = cost
				lowestSlot = slot
			end
		end
	end
	return lowestSlot, lowestCost
end
function Item.GetItemCharges(hero, itemName)
	local charges = 0
	for slot = 0, 16 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil and item:GetName() == itemName then
			charges = charges + item:GetCurrentCharges()
		end
	end
	return charges
end
-- Observer and sentry wards merge into item_ward_dispenser. An exact-name
-- count then reads 0, so a support carrying both re-buys wards every tick.
-- Dispenser current charges are observers. Secondary charges are sentries.
function Item.GetWardCharges(hero, wardType)
	local charges = 0
	for slot = 0, 16 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil and item:GetName() == wardType then
			-- One ward often reports 0 charges, so a cap of 1 still bought a second.
			local currentCharges = item:GetCurrentCharges()
			charges = charges + ((currentCharges ~= nil and currentCharges > 0) and currentCharges or 1)
		elseif item ~= nil and item:GetName() == "item_ward_dispenser" then
			if wardType == "item_ward_observer" then
				charges = charges + item:GetCurrentCharges()
			else
				local ok, nSentry = pcall(function()
					return item:GetSecondaryCharges()
				end)
				charges = charges + ((ok and type(nSentry) == "number") and nSentry or 1)
			end
		end
	end
	return charges
end
function Item.GetNeutralItemCount(hero)
	local count = 0
	local slots = { 6, 7, 8, 16 }
	for _, slot in pairs(slots) do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			local itemName = item:GetName()
			if Item.IsNeutralItem(itemName) and not Item.IsConsumableItem(itemName) then
				count = count + 1
			end
		end
	end
	return count
end
local function CountEmptySlots(hero, firstSlot, lastSlot)
	local count = 0
	for slot = firstSlot, lastSlot do
		if hero:GetItemInSlot(slot) == nil then
			count = count + 1
		end
	end
	return count
end
function Item.GetEmptyInventoryAmount(hero)
	return CountEmptySlots(hero, 0, 8)
end
function Item.GetEmptyNonBackpackInventoryAmount(hero)
	return CountEmptySlots(hero, 0, 5)
end
-- Greater Healing Lotus (item_greater_famango) stacks up to 3 per slot.
Item.GREATER_FAMANGO = "item_greater_famango"
Item.GREATER_FAMANGO_MAX_STACK = 3
function Item.GetLotusCharges(item)
	if item == nil or item:IsNull() then
		return 0
	end
	local charges = item:GetCurrentCharges()
	if charges == nil or charges <= 0 then
		return 1
	end
	return charges
end
function Item.CollectGreaterFamangoStacks(bot)
	local stacks = {}
	if bot == nil then
		return stacks
	end
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and item:GetName() == Item.GREATER_FAMANGO then
			stacks[#stacks + 1] = {
				slot = slot,
				item = item,
				charges = Item.GetLotusCharges(item),
			}
		end
	end
	return stacks
end
-- True if inventory has 2+ greater-famango piles that can merge (frees a slot).
function Item.CanStackGreaterFamango(bot)
	local stacks = Item.CollectGreaterFamangoStacks(bot)
	if #stacks < 2 then
		return false
	end
	for i = 1, #stacks do
		if stacks[i].charges < Item.GREATER_FAMANGO_MAX_STACK then
			return true
		end
	end
	return false
end
-- Drop a spare greater-famango so the next pick-up merges into an incomplete stack (max 3).
-- Returns true if a drop was issued (caller should pick up on a later think).
function Item.TryStackGreaterFamango(bot)
	if bot == nil or not Item.CanStackGreaterFamango(bot) then
		return false
	end
	local stacks = Item.CollectGreaterFamangoStacks(bot)
	local sink = nil
	for i = 1, #stacks do
		local stack = stacks[i]
		if stack.charges < Item.GREATER_FAMANGO_MAX_STACK then
			if sink == nil or stack.charges < sink.charges then
				sink = stack
			end
		end
	end
	if sink == nil then
		return false
	end
	local donor = nil
	for i = 1, #stacks do
		local stack = stacks[i]
		if stack.slot ~= sink.slot then
			donor = stack
			break
		end
	end
	if donor == nil or donor.item == nil then
		return false
	end
	bot:Action_DropItem(donor.item, bot:GetLocation())
	bot._lotusStackPickupUntil = DotaTime() + 3.0
	return true
end
-- After TryStackGreaterFamango drop: pick the ground greater back up to merge stacks.
function Item.TryPickupStackedGreaterFamango(bot)
	if bot == nil or bot._lotusStackPickupUntil == nil then
		return false
	end
	if DotaTime() > bot._lotusStackPickupUntil then
		bot._lotusStackPickupUntil = nil
		return false
	end
	local stacks = Item.CollectGreaterFamangoStacks(bot)
	local hasRoom = false
	for i = 1, #stacks do
		if stacks[i].charges < Item.GREATER_FAMANGO_MAX_STACK then
			hasRoom = true
			break
		end
	end
	if not hasRoom and Item.GetEmptyInventoryAmount(bot) <= 0 then
		bot._lotusStackPickupUntil = nil
		return false
	end
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if drop ~= nil and drop.item ~= nil and drop.item:GetName() == Item.GREATER_FAMANGO then
			local dist = GetUnitToLocationDistance(bot, drop.location)
			if dist <= 400 then
				if dist > 100 then
					bot:Action_MoveToLocation(drop.location)
				else
					bot:Action_PickUpItem(drop.item)
					bot._lotusStackPickupUntil = nil
				end
				return true
			end
		end
	end
	return false
end
-- Prefer freeing a lotus that cannot stack further (full greater stack, or lower tiers).
function Item.FindLotusToFreeSlot(bot)
	if bot == nil then
		return nil, -1, nil
	end
	local prefer = {
		"item_famango",
		"item_great_famango",
		"item_greater_famango",
	}
	-- First pass: greater at max stack, then lower tiers.
	for pass = 1, 2 do
		for _, name in ipairs(prefer) do
			for slot = 0, 8 do
				local item = bot:GetItemInSlot(slot)
				if item ~= nil and not item:IsNull() and item:GetName() == name then
					if name == Item.GREATER_FAMANGO then
						local charges = Item.GetLotusCharges(item)
						if pass == 1 and charges >= Item.GREATER_FAMANGO_MAX_STACK then
							return name, slot, item
						end
						if pass == 2 then
							return name, slot, item
						end
					elseif pass == 1 then
						return name, slot, item
					end
				end
			end
		end
	end
	return nil, -1, nil
end
function Item.GetEmptyNeutralBackpackAmount(hero)
	return CountEmptySlots(hero, 6, 8) + (hero:GetItemInSlot(16) == nil and 1 or 0)
end
function Item.GetEmptyBackpackSlot(hero)
	for slot = 6, 8 do
		if hero:GetItemInSlot(slot) == nil then
			return slot
		end
	end
	return -1
end
function Item.GetItemCount(unit, itemName)
	return Item.GetItemCountInSolt(unit, itemName, 0, 16)
end
function Item.GetItemCountInSolt(unit, itemName, firstSlot, lastSlot)
	local count = 0
	for slot = firstSlot, lastSlot do
		local item = unit:GetItemInSlot(slot)
		if item ~= nil and item:GetName() == itemName then
			count = count + 1
		end
	end
	return count
end
function Item.HasBasicItem(hero)
	local slot = -1
	for i = 1, #Item["sBasicItems"] do
		slot = hero:FindItemSlot(Item["sBasicItems"][i])
		if slot >= 0 and slot <= 5 then
			return true
		end
	end
	return false
end
local function HasBootsInSlots(hero, lastSlot)
	for _, bootsName in pairs(Item["tEarlyBoots"]) do
		local slot = hero:FindItemSlot(bootsName)
		if slot >= 0 and slot <= lastSlot then
			return true
		end
	end
	return false
end
function Item.HasBuyBoots(hero)
	return HasBootsInSlots(hero, 16)
end
function Item.HasBootsInMainSolt(hero)
	return HasBootsInSlots(hero, 8)
end
function Item.GetItemTotalWorthInSlots(unit)
	local totalWorth = 0
	for slot = 0, 16 do
		local item = unit:GetItemInSlot(slot)
		if item ~= nil then
			totalWorth = totalWorth + GetItemCost(item:GetName())
		end
	end
	return totalWorth
end
function Item.GetTheItemSolt(hero, firstSlot, lastSlot, findMostExpensive)
	local bestCost = findMostExpensive and -9999 or 99999
	local bestSlot = -1
	for slot = firstSlot, lastSlot do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			local cost = GetItemCost(item:GetName())
			if findMostExpensive and cost > bestCost or not findMostExpensive and cost < bestCost then
				bestCost = cost
				bestSlot = slot
			end
		end
	end
	return bestSlot
end
function Item.GetOutfitType(hero)
	local outfitByPosition =
		{ [1] = "outfit_mid", [2] = "outfit_tank", [3] = "outfit_carry", [4] = "outfit_mage", [5] = "outfit_priest" }
	local teamPlayers = GetTeamPlayers(GetTeam())
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local playerId = teamPlayers[i]
		if hero:GetPlayerID() == playerId then
			return outfitByPosition[i]
		end
	end
	return "outfit_carry"
end
function Item.GetRoleItemsBuyList(hero)
	return "pos_" .. tostring(Role.GetPosition(hero))
end
function Item.HasTargetItemCompositByItems(hero, purchaseList)
	local ownedComponents = {}
	for slot = 0, 8 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			local basicItems = Item.GetBasicItems({ item:GetName() })
			local intersection, isSubset = Item.GetIntersection(purchaseList, basicItems)
			if isSubset then
				ownedComponents = Item.MergeLists(ownedComponents, intersection)
			end
		end
	end
	return ownedComponents
end
function Item.GetReducedPurchaseList(hero, purchaseList)
	local ownedComponents = Item.HasTargetItemCompositByItems(hero, purchaseList)
	return Item.RemoveIntersectedItems(purchaseList, ownedComponents)
end
function Item.GetIntersection(firstList, secondList)
	local firstSet = {}
	for _, itemName in ipairs(firstList) do
		firstSet[itemName] = true
	end
	local intersection = {}
	local isSubset = true
	for _, itemName in ipairs(secondList) do
		if firstSet[itemName] then
			table.insert(intersection, itemName)
		else
			isSubset = false
		end
	end
	return intersection, isSubset
end
function Item.MergeLists(firstList, secondList)
	local merged = {}
	for _, itemName in ipairs(firstList) do
		table.insert(merged, itemName)
	end
	for _, itemName in ipairs(secondList) do
		table.insert(merged, itemName)
	end
	return merged
end
function Item.RemoveIntersectedItems(firstList, secondList)
	local secondSet = {}
	for _, itemName in ipairs(secondList) do
		secondSet[itemName] = true
	end
	local remaining = {}
	for _, itemName in ipairs(firstList) do
		if not secondSet[itemName] then
			table.insert(remaining, itemName)
		end
	end
	return remaining
end
function Item.GetItemWardSolt()
	local bot = GetBot()
	local wardNames = { "item_ward_observer", "item_ward_sentry", "item_ward_dispenser" }
	for _, wardName in pairs(wardNames) do
		local slot = bot:FindItemSlot(wardName)
		if slot ~= -1 then
			return slot
		end
	end
	return -1
end
-- Aegis: the team's best KDA near the pit (Item.AegisClaim below).
-- Roshan's Banner: a nearby support, then anyone else.
-- Cheese / Refresher Shard: a core with a free main slot, then a support with one, then anyone.
-- Game 034, 63:38: Roshan died, Phoenix took the Aegis and the Cheese (into his backpack, full
-- bag) and nobody took the Refresher Shard: these two were never claimed by anyone. A free main
-- slot matters: bot swaps do not take effect, so an item that lands in the backpack stays there.
function Item.RoshanClaimKind(name)
	if name == "item_aegis" then
		return "aegis"
	end
	if name == "item_roshans_banner" then
		return "banner"
	end
	if name == "item_cheese" or name == "item_refresher_shard" then
		return "consumable"
	end
	return nil
end
-- Did the bot put an item down for this very Roshan item (a bot._roshReturn entry with forItem)?
local function RoshanMadeRoomFor(hero, itemName)
	for _, entry in ipairs(hero._roshReturn or {}) do
		if itemName ~= nil and entry.forItem == itemName then
			return true
		end
	end
	return false
end
local function RoshanDropTier(hero, kind, itemName)
	local pos = Role.GetPosition(hero) or 3
	if kind == "consumable" then
		-- The Aegis holder and a bot still fetching what it put down for another item go last
		-- (RoshanDropRules.ConsumableTier); what it put down for this very item keeps it on the claim (BusyFor,
		-- madeRoom).
		local forItems = {}
		for _, entry in ipairs(hero._roshReturn or {}) do
			forItems[#forItems + 1] = entry.forItem or "-"
		end
		return RoshanDropRules.ConsumableTier({
			mainFree = Item.GetEmptyNonBackpackInventoryAmount(hero) > 0,
			pos = pos,
			busy = Item.HasItem(hero, "item_aegis") or RoshanDropRules.BusyFor(forItems, itemName),
			madeRoom = RoshanMadeRoomFor(hero, itemName),
		})
	end
	if pos >= 4 then
		return 1
	end
	return 2
end
-- Given up after RoshanDropRules.DROP_TRIES room drops (`room give-up why=loop`): left out of that item's claim for
-- GIVE_UP_SECONDS, so the next ally claims it.
local function RoshanGaveUp(hero, itemName)
	return hero._roshGiveUp ~= nil and DotaTime() < (hero._roshGiveUp[itemName] or -1)
end
local function RoshanDropCandidate(hero, itemName)
	if hero == nil or not hero:IsAlive() or not hero:IsHero() or hero:IsIllusion() then
		return false
	end
	if Item.HasItem(hero, itemName) then
		return false
	end
	-- No room for a Banner, Cheese or Refresher Shard: left out, so the claim falls to the next ally (#15 game 099,
	-- 44:08: `room skip roshans_banner why=bag-full` for Earth Spirit, who kept the claim; nobody took the Banner).
	-- The Aegis has its own claim (AegisCandidates: canTake).
	if Item.RoshanClaimKind(itemName) ~= "aegis" and not Item.RoshanHasRoom(hero) then
		return false
	end
	if RoshanGaveUp(hero, itemName) then
		return false
	end
	return true
end
-- Room is any free slot 0-8: a free main slot takes the item, a free backpack slot takes the main item put down for
-- it (or the Banner itself).
function Item.RoshanHasRoom(hero)
	for slot = 0, 8 do
		if hero:GetItemInSlot(slot) == nil then
			return true
		end
	end
	return false
end
local function HeroShort(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function ItemShort(name)
	return (string.gsub(name, "^item_", ""))
end
-- The main-slot item a full bag puts aside for the Aegis (RoshanDropRules.AsideItem), as { slot, name, cost }, or
-- nil (a main slot is free, or nothing can be dropped). Keep items (sCanNotSwitchItems, Divine Rapier) go last.
function Item.AegisAsideItem(hero)
	local items = {}
	for slot = 0, 5 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			local name = item:GetName()
			items[#items + 1] = {
				slot = slot,
				name = name,
				cost = GetItemCost(name) or 0,
				keep = Item.IsCanNotSwitchItem(name) or name == "item_rapier",
			}
		end
	end
	return RoshanDropRules.AsideItem(items)
end
-- One Aegis claim per team (#15). Who: maintainer 2026-12-13, the core with the most kills (the offlaner when the
-- pos 1/2 is underfarmed and, since 2027-01-02, the offlaner is within 800 of the Aegis), full main slots no reason
-- to pass him over, all nine full puts him after a core with room (replacing 2026-12-03 "aegis to core first unless
-- inventory full"): RoshanDropRules.Before and AegisClaimer.
-- Games 058, 063 and 067: two bots each dropped an item for the same Aegis (`room dropped ... for=aegis` from two
-- heroes within 2s), because the claim went to the closest core and flipped as both walked in. Now the claim is
-- worked out once per Aegis for the whole team (every bot of a team runs in one Lua state, so this table is
-- shared) and kept until the claimer dies, can't take it, walks out of range or makes no progress for
-- AEGIS_STUCK_SECONDS; then the next in that order takes over. A human ally near gets the first
-- RoshanDropRules.HUMAN_TAKER_WAIT seconds (5, the same wait as for a Cheese, Shard or Banner; the Aegis had its own
-- 15 s, AEGIS_HUMAN_WAIT, until the maintainer's decision of 2026-12-25, #119).
-- The contest (maintainer, 2026-12-25; RoshanDropRules.AegisClaimer): with an enemy hero seen within
-- RoshanDropRules.CONTEST_RADIUS of the Aegis, or the claimer disabled, the nearest ally that can take it holds the
-- claim. The claim line then reads why=contest or why=disabled, released=<the claimer before>:<contest, or what
-- holds it>, and every claim line ends with enemy=<the enemy hero seen nearest to the Aegis>:<its distance to it>
-- (enemy=- with none seen in the last CONTEST_SECONDS).
-- The underfarmed hand-over only within RoshanDropRules.UNDERFARMED_DIST of the Aegis (maintainer, 2027-01-02, open
-- question 5; games 398 and 407 left it on the ground for an offlaner 3300-3800 away): a claim line whose pick kept
-- its normal rank because the offlaner was too far reads skip=underfarmed-far skipHero=<the offlaner>
-- skipDist=<his distance to the Aegis>; every other claim line reads skip=-.
local AEGIS_STUCK_SECONDS = 10
local aegisClaims = {}
-- What keeps a hero from walking to the Aegis or picking it up now, or nil: the "disabled" of the contest rule. The
-- states are the ones the decision's plan lists: in a cyclone, stunned, hexed, rooted, asleep. A silence does not count
-- (it stops neither the walk nor the pick-up). These are the engine reads of docs/BOT_API_RUNTIME.md that Fu.IsDisabled
-- uses too (IsStunned, IsHexed, IsRooted, IsNightmared) plus HasModifier for the cyclone; Fu.IsDisabled itself is not
-- asked, because it counts a silence and func_utils loads this module.
-- What each state does to a move or pick-up order is the engine's and not in the game files (scripts/npc holds no
-- modifier states): unverified there. Known from the files: a cyclone lasts 2.5 s (7.42 items.txt, item_cyclone and
-- item_wind_waker, cyclone_duration), and a hexed hero still walks, at 140 (item_sheepstick, sheep_movement_speed), so
-- "hex" counts because the decision lists it, not because it stops the walk.
local function AegisDisabledWhy(hero)
	for _, name in ipairs(RoshanDropRules.CYCLONE_MODIFIERS) do
		if hero:HasModifier(name) then
			return "cyclone"
		end
	end
	if hero:IsStunned() then
		return "stun"
	end
	if hero:IsHexed() then
		return "hex"
	end
	if hero:IsRooted() then
		return "root"
	end
	if hero:IsNightmared() then
		return "sleep"
	end
	return nil
end
-- The enemy hero seen nearest to the Aegis within RoshanDropRules.CONTEST_RADIUS, and its distance to it, or nil. The
-- sighting read Item.RoshanLostTarget uses for a spot: the enemy hero list, alive and in sight now. An illusion is
-- left out where it can be told (IsIllusion, and the modifier_illusion read Fu.IsSuspiciousIllusion asks first).
local function AegisContestEnemy(loc)
	local nearest, nearestDist = nil, RoshanDropRules.CONTEST_RADIUS
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			enemy ~= nil
			and not enemy:IsNull()
			and enemy:IsAlive()
			and enemy:CanBeSeen()
			and not enemy:IsIllusion()
			and not enemy:HasModifier("modifier_illusion")
		then
			local dist = GetUnitToLocationDistance(enemy, loc)
			if dist <= nearestDist then
				nearest, nearestDist = enemy, dist
			end
		end
	end
	return nearest, nearestDist
end
local function AegisCandidates(loc)
	local cands = {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally:IsHero() and not ally:IsIllusion() then
			local id = ally:GetPlayerID()
			local alive = ally:IsAlive() and not Item.HasItem(ally, "item_aegis")
			local human = ally.IsBot ~= nil and not ally:IsBot()
			local freeSlot = alive and Item.GetEmptyNonBackpackInventoryAmount(ally) > 0
			local okNw, netWorth = pcall(function()
				return ally:GetNetWorth()
			end)
			cands[#cands + 1] = {
				unit = ally,
				id = id,
				kills = GetHeroKills(id) or 0,
				nw = okNw and type(netWorth) == "number" and netWorth or 0,
				kda = RoshanDropRules.Kda(GetHeroKills(id), GetHeroDeaths(id), GetHeroAssists(id)),
				pos = Role.GetPosition(ally) or 3,
				dist = GetUnitToLocationDistance(ally, loc),
				alive = alive,
				human = human,
				canTake = alive and (freeSlot or Item.AegisAsideItem(ally) ~= nil),
				freeSlot = freeSlot,
				-- All nine slots full (game 138, 61:25): the item put aside for the Aegis would stay on the ground.
				bagFull = alive and not Item.RoshanHasRoom(ally),
				hp = (ally:GetHealth() or 0) / math.max(1, ally:GetMaxHealth() or 1),
				retreating = not human and ally:GetActiveMode() == BOT_MODE_RETREAT,
				-- The contest rule: what holds it now ("cyclone", "stun", "hex", "root", "sleep"), nil when it can act.
				disabled = alive and AegisDisabledWhy(ally) or nil,
			}
		end
	end
	return cands
end
local function AegisClaimLog(state, pick, why, cands, passed, skipped)
	local runnerUp = nil
	for _, c in ipairs(cands) do
		if
			c ~= pick
			and c.alive
			and c.canTake
			and not state.excluded[c.id]
			and (runnerUp == nil or RoshanDropRules.Before(c, runnerUp))
		then
			runnerUp = c
		end
	end
	local near = 0
	for _, c in ipairs(cands) do
		if c.alive and c.dist <= RoshanDropRules.NEAR then
			near = near + 1
		end
	end
	-- The taker after this one (the next= field): RoshanGuardSpot keeps it at the Aegis while a human holds the claim.
	state.nextId = runnerUp ~= nil and runnerUp.id or nil
	-- The contest: the enemy hero last seen at the Aegis (Item.AegisClaim keeps the sighting), and how far from it.
	local enemy = "-"
	if state.enemyAt ~= nil and DotaTime() - state.enemyAt <= RoshanDropRules.CONTEST_SECONDS then
		enemy = string.format("%s:%.0f", tostring(state.enemyName), state.enemyDist or -1)
	end
	-- The underfarmed hand-over skipped for the offlaner's distance (2027-01-02, open question 5), or "-".
	local skip = "-"
	if skipped ~= nil then
		skip = string.format(
			"underfarmed-far skipHero=%s skipDist=%.0f skipNw=%.0f",
			HeroShort(skipped.unit),
			skipped.dist or -1,
			skipped.nw or 0
		)
	end
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s aegis-claim hero=%s kda=%.2f why=%s pos=%d dist=%.0f near=%d next=%s released=%s"
				.. " hp=%.2f retreat=%s core=%s free=%s kills=%d nw=%.0f passed=%s bagFull=%s enemy=%s skip=%s",
			DotaTime(),
			pick ~= nil and HeroShort(pick.unit) or "team",
			pick ~= nil and HeroShort(pick.unit) or "none",
			pick ~= nil and pick.kda or 0,
			why,
			pick ~= nil and pick.pos or 0,
			pick ~= nil and pick.dist or -1,
			near,
			runnerUp ~= nil and string.format("%s:%.2f", HeroShort(runnerUp.unit), runnerUp.kda) or "-",
			state.released or "-",
			pick ~= nil and pick.hp or -1,
			pick ~= nil and (pick.retreating and "yes" or "no") or "-",
			pick ~= nil and ((pick.pos or 3) <= 3 and "yes" or "no") or "-",
			pick ~= nil and (pick.freeSlot and "yes" or "no") or "-",
			pick ~= nil and pick.kills or 0,
			pick ~= nil and pick.nw or 0,
			passed ~= nil and string.format("%s:nw=%.0f", HeroShort(passed.unit), passed.nw or 0) or "-",
			pick ~= nil and (pick.bagFull and "yes" or "no") or "-",
			enemy,
			skip
		)
	)
	state.released = nil
end
-- Game 084, 35:01: the Aegis claimer Lina put her Null Talisman down for the Aegis and teleported home for a heal
-- in the same second; the Aegis and the Talisman were lost. The Aegis claimer, and a bot whose item put aside for a
-- Roshan item is still on the ground, don't teleport away (the TP rule reads bot._noTpUntil, a wrapper in
-- ability_item_usage_generic.lua that also covers the heal trip). Never with an enemy hero near: then a TP may be
-- the escape. [SHy-ROSH] tp-hold, once per reason and 10s per bot.
local ROSH_TP_HOLD_SECONDS = 1
local function RoshanHoldTp(unit, why)
	if unit == nil or not unit:IsAlive() or #(unit:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) > 0 then
		return
	end
	local now = DotaTime()
	-- Nor with a live Roshan on it (RoshanDangerWhy; live game 2026-12-24, t=3847: `tp-hold why=room-return hp=0.05`).
	if now < (unit._roshDangerUntil or -99) then
		return
	end
	unit._noTpUntil = math.max(unit._noTpUntil or -999, now + ROSH_TP_HOLD_SECONDS)
	-- One timer per reason (#15 game 100, t=3073-3077: Dark Willow held both claimer and room-return, and a single
	-- last-why timer printed them in turn about 57 times in 5s).
	unit._roshTpHoldLogAt = unit._roshTpHoldLogAt or {}
	if now >= (unit._roshTpHoldLogAt[why] or -99) then
		unit._roshTpHoldLogAt[why] = now + 10
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s tp-hold why=%s hp=%.2f mode=%d",
				now,
				HeroShort(unit),
				why,
				(unit:GetHealth() or 0) / math.max(1, unit:GetMaxHealth() or 1),
				unit:GetActiveMode() or -1
			)
		)
	end
end
-- The ally who takes the Aegis lying at loc, and why (RoshanDropRules.AegisClaimer), or nil.
function Item.AegisClaim(loc)
	local team = GetTeam()
	local now = DotaTime()
	local state = aegisClaims[team]
	-- Out of sight is not gone (RoshanDropRules.AegisNewClaim): the claim and the human's first go are kept while the
	-- Aegis lies unseen at the same spot, so a human walking back in does not get a second 5 s (live game b1e1ed2,
	-- t=2078).
	if
		state == nil
		or RoshanDropRules.AegisNewClaim({
			sameSpot = math.abs(state.loc.x - loc.x) <= 100 and math.abs(state.loc.y - loc.y) <= 100,
			unseenFor = now - state.lastSeen,
			reported = state.reported,
		})
	then
		state = { loc = loc, seen = now, lastSeen = now, excluded = {} }
		aegisClaims[team] = state
	end
	-- Back in sight after a gap: the claimer could not be seen walking, so the no-progress clock starts again.
	if now - state.lastSeen > 3 then
		state.bestAt = now
	end
	state.lastSeen = now
	if state.evalAt == now then
		return state.unit, state.why
	end
	state.evalAt = now
	local cands = AegisCandidates(loc)
	if state.current ~= nil then
		for _, c in ipairs(cands) do
			if c.id == state.current then
				if c.dist < (state.bestDist or math.huge) - 150 then
					state.bestDist, state.bestAt = c.dist, now
				elseif now - (state.bestAt or now) > AEGIS_STUCK_SECONDS then
					-- Stuck, held by a fight, or the room never came free: the next best takes it.
					state.excluded[c.id] = true
					state.released = HeroShort(c.unit) .. ":stuck"
				end
				if not c.alive then
					state.released = HeroShort(c.unit) .. ":dead"
				elseif not c.canTake then
					state.released = HeroShort(c.unit) .. ":no-room"
				end
			end
		end
	end
	-- The contest: an enemy hero seen at the Aegis counts for CONTEST_SECONDS (it may step into the fog or blink).
	local enemy, enemyDist = AegisContestEnemy(loc)
	if enemy ~= nil then
		state.contestUntil = now + RoshanDropRules.CONTEST_SECONDS
		state.enemyName, state.enemyDist, state.enemyAt = HeroShort(enemy), enemyDist, now
	end
	local pick, why, leaving, other, skipped = RoshanDropRules.AegisClaimer(cands, {
		current = state.current,
		excluded = state.excluded,
		humanWait = RoshanDropRules.HumanFirstGo(now - state.seen),
		contest = now <= (state.contestUntil or -1),
	})
	-- The fourth value: the pos 1/2 passed over (underfarmed), or who lost the claim in a contest.
	local passed = why == "underfarmed" and other or nil
	if why == "handover" and state.current ~= nil then
		-- The claimer so far has to leave (retreat, low HP) and a fit ally is there (in a contest: the nearest that can
		-- take it): it takes over at once, and the one that left doesn't get the claim back for this Aegis.
		state.excluded[state.current] = true
		for _, c in ipairs(cands) do
			if c.id == state.current then
				state.released = HeroShort(c.unit) .. ":" .. tostring(leaving)
			end
		end
	elseif why == "contest" or why == "disabled" then
		-- A take-over in a contest bars nobody. After a disabled claimer lost the claim the nearest is asked for
		-- CONTEST_SECONDS more, also with no enemy hero in sight (a stun from the fog), so the claimer so far takes the
		-- claim back when it is free and nearer.
		if why == "disabled" then
			state.contestUntil = math.max(state.contestUntil or -1, now + RoshanDropRules.CONTEST_SECONDS)
		end
		if other ~= nil and state.released == nil then
			state.released = HeroShort(other.unit) .. ":" .. tostring(leaving)
		end
	end
	local id = pick ~= nil and pick.id or nil
	if id ~= state.current or not state.logged then
		state.logged = true
		state.current = id
		state.bestDist, state.bestAt = pick ~= nil and pick.dist or nil, now
		AegisClaimLog(state, pick, why, cands, passed, skipped)
	end
	state.unit = pick ~= nil and pick.unit or nil
	state.why = why
	-- The human who holds the claim now (his first go), or nil; the end of his go prints once per Aegis
	-- ([SHy-ROSH] human-wait-end aegis, as for a Cheese, Shard or Banner: live game b1e1ed2 printed none for the Aegis).
	local humanBefore = state.humanUnit
	state.humanUnit = pick ~= nil and pick.human and pick.unit or nil
	if humanBefore ~= nil and state.humanUnit == nil and not state.humanEndLogged then
		state.humanEndLogged = true
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s human-wait-end aegis human=%s after=%.0f taker=%s why=%s",
				now,
				team == TEAM_RADIANT and "radiant" or "dire",
				HeroShort(humanBefore),
				now - state.seen,
				state.unit ~= nil and HeroShort(state.unit) or "none",
				tostring(why)
			)
		)
	end
	if state.unit ~= nil and not pick.human then
		RoshanHoldTp(state.unit, "claimer")
	end
	return state.unit, why
end
-- The ally that takes a Banner, Cheese or Shard lying at loc (RoshanDropTier order, the closest of a tier; someone of
-- a better tier within walking range keeps the claim), or nil.
-- When the team first saw each Cheese, Shard or Banner on the ground (RoshanDropRules.HUMAN_TAKER_WAIT): one entry per
-- team and item, shared by the team's bots (one Lua state); a new one when the item moved or went unseen for 5 s.
-- [SHy-ROSH] human-wait-end <item> human= after= taker= : once per item, when the claim first passes over a human.
local roshanHumanSeen = {}
local function RoshanClaimWinner(kind, itemName, loc)
	local tiers = kind == "consumable" and { 1, 2, 3, 4 } or { 1, 2 }
	local now = DotaTime()
	local team = GetTeam()
	roshanHumanSeen[team] = roshanHumanSeen[team] or {}
	local seen = roshanHumanSeen[team][itemName]
	if
		seen == nil
		or now - seen.lastSeen > 5
		or math.abs(seen.loc.x - loc.x) > 100
		or math.abs(seen.loc.y - loc.y) > 100
	then
		seen = { loc = loc, at = now, lastSeen = now }
		roshanHumanSeen[team][itemName] = seen
	end
	seen.lastSeen = now
	local humanFirstGo = RoshanDropRules.HumanFirstGo(now - seen.at)
	local passedHuman = nil
	local function closest(tier, maxDist)
		local best, bestDist, bestId = nil, maxDist, math.huge
		local players = GetTeamPlayers(GetTeam())
		for i = 1, #players do
			local ally = GetTeamMember(i)
			local human = ally ~= nil and ally.IsBot ~= nil and not ally:IsBot()
			if human and not humanFirstGo and RoshanDropCandidate(ally, itemName) then
				passedHuman = passedHuman or ally
			elseif RoshanDropCandidate(ally, itemName) and RoshanDropTier(ally, kind, itemName) == tier then
				local dist = GetUnitToLocationDistance(ally, loc)
				local id = ally:GetPlayerID() or 99
				if dist <= bestDist and (dist < bestDist or id < bestId) then
					best = ally
					bestDist = dist
					bestId = id
				end
			end
		end
		return best
	end
	local function winner(maxDist)
		for tierIndex = 1, #tiers do
			local ally = closest(tiers[tierIndex], maxDist)
			if ally ~= nil then
				return ally
			end
		end
		return nil
	end
	-- Someone of a better tier within walking range keeps the claim. Otherwise it falls through.
	local taker = winner(4000) or winner(math.huge)
	if passedHuman ~= nil and not seen.endLogged then
		seen.endLogged = true
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s human-wait-end %s human=%s after=%.0f taker=%s",
				now,
				team == TEAM_RADIANT and "radiant" or "dire",
				ItemShort(itemName),
				HeroShort(passedHuman),
				now - seen.at,
				taker ~= nil and HeroShort(taker) or "none"
			)
		)
	end
	return taker
end
-- The backpack item a full bag leaves on the ground to make room for a Cheese or Shard itself
-- (RoshanDropRules.SelfRoomSpare), or nil. Never a keep item, an undroppable one or the item put aside for the Aegis.
function Item.RoshanSelfRoomSpare(bot)
	local spares = {}
	local now = DotaTime()
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			spares[#spares + 1] = {
				item = item,
				name = name,
				cost = GetItemCost(name) or 0,
				keep = RoshanDropRules.UNDROPPABLE[name] == true
					or Item.IsCanNotSwitchItem(name)
					or (bot._roshKeep ~= nil and (bot._roshKeep[name] or -1) > now),
			}
		end
	end
	return RoshanDropRules.SelfRoomSpare(spares)
end
-- Could this full-bag bot make room for the item itself (a spare to leave, not given up, near)?
local function RoshanCanSelfRoom(hero, loc, itemName)
	return hero ~= nil
		and hero:IsAlive()
		and hero:IsHero()
		and not hero:IsIllusion()
		and (hero.IsBot == nil or hero:IsBot())
		and not Item.HasItem(hero, itemName)
		and not Item.RoshanHasRoom(hero)
		and not RoshanGaveUp(hero, itemName)
		and GetUnitToLocationDistance(hero, loc) <= 4000
		and Item.RoshanSelfRoomSpare(hero) ~= nil
end
-- Of the full-bag bots that could make room themselves, only the closest does (two would each leave a spare).
local function RoshanSelfRoomFirst(bot, loc, itemName)
	local myDist, myId = GetUnitToLocationDistance(bot, loc), bot:GetPlayerID() or 99
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally ~= bot and RoshanCanSelfRoom(ally, loc, itemName) then
			local dist, id = GetUnitToLocationDistance(ally, loc), ally:GetPlayerID() or 99
			if dist < myDist or dist == myDist and id < myId then
				return false
			end
		end
	end
	return true
end
-- A bag too full for a Cheese, Shard or Banner near it (#15, game 099): passed over, the next ally claims it. The line
-- names that ally (taker=, takerDist=; none: nobody can, or the one that would never walks from that far). With no
-- taker, the passer makes room for a Cheese or Shard itself when it has a spare (RoshanDropRules.SelfRoom; game 244,
-- t=3200: Techies passed the Refresher Shard and nobody took it for 75 s). Returns true when it claims it itself.
-- [SHy-ROSH] room pass <item> why=bag-full dist= taker= takerDist= self=yes|no spare= : once per 30 s per bot and
-- item, and on a change of self.
local function RoshanPassOrSelfRoom(bot, loc, itemName, kind)
	local now = DotaTime()
	local taker = RoshanClaimWinner(kind, itemName, loc)
	local takerDist = taker ~= nil and GetUnitToLocationDistance(taker, loc) or nil
	local spare = kind == "consumable"
			and not RoshanGaveUp(bot, itemName)
			and RoshanSelfRoomFirst(bot, loc, itemName)
			and Item.RoshanSelfRoomSpare(bot)
		or nil
	local selfRoom = RoshanDropRules.SelfRoom({ takerDist = takerDist, spare = spare })
	-- bot._roshSelfRoom[item] = when it last read yes (TryPickupRoshanDrop leaves the spare only on a fresh yes).
	bot._roshSelfRoom = bot._roshSelfRoom or {}
	bot._roshSelfRoom[itemName] = selfRoom and now or nil
	-- Per item: a Banner (never self) next to a Shard (self=yes) would flip one shared value every think.
	bot._roshPassLog = bot._roshPassLog or {}
	local passLog = bot._roshPassLog[itemName]
	if passLog == nil or now >= passLog.at or passLog.self ~= selfRoom then
		bot._roshPassLog[itemName] = { at = now + 30, self = selfRoom }
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s room pass %s why=bag-full dist=%.0f taker=%s takerDist=%.0f self=%s spare=%s",
				now,
				HeroShort(bot),
				ItemShort(itemName),
				GetUnitToLocationDistance(bot, loc),
				taker ~= nil and HeroShort(taker) or "none",
				takerDist or -1,
				selfRoom and "yes" or "no",
				spare ~= nil and ItemShort(spare.name) or "-"
			)
		)
	end
	return selfRoom
end
-- No room made for a Cheese or Refresher Shard next to an Aegis another ally claims (decision D11, 2027-01-02, Fable
-- finding 1): a main slot the room drop frees lets the Aegis in. Game 383, t=3784-3786: Axe, 254 from the Aegis Ursa
-- claimed from 1749 away, put Phase Boots and Magic Wand down `for=consumable ... item=refresher_shard`, and 2 s later
-- `[SHy-COURIER] axe arrived aegis slot=2`, `aegis-taken hero=axe claimer=ursa match=no`. With a free main slot the
-- Cheese or Shard is still picked up as before (nothing is dropped). Returns true (no claim now) or false.
-- [SHy-ROSH] t= <hero> room skip <item> why=aegis-near aegisDist= claimer= : every 5 s per bot.
local AEGIS_NEAR_ROOM = 1000
local function ConsumableRoomByAegis(bot, itemName)
	if Item.GetEmptyNonBackpackInventoryAmount(bot) > 0 then
		return false
	end
	local state = aegisClaims[GetTeam()]
	-- Only while another ally holds the claim (the rule names an Aegis another ally claims).
	local claimer = state ~= nil and not state.reported and state.unit or nil
	if claimer == nil or claimer == bot then
		return false
	end
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() and drop.item:GetName() == "item_aegis" then
			local aegisDist = GetUnitToLocationDistance(bot, drop.location)
			if aegisDist <= AEGIS_NEAR_ROOM then
				local now = DotaTime()
				if now >= (bot._roshAegisNearLogAt or -99) then
					bot._roshAegisNearLogAt = now + 5
					pcall(
						print,
						string.format(
							"[SHy-ROSH] t=%.0f %s room skip %s why=aegis-near aegisDist=%.0f claimer=%s",
							now,
							HeroShort(bot),
							(string.gsub(itemName, "^item_", "")),
							aegisDist,
							HeroShort(claimer)
						)
					)
				end
				return true
			end
		end
	end
	return false
end
function Item.ShouldClaimRoshanDrop(bot, loc, itemName)
	local kind = Item.RoshanClaimKind(itemName)
	if kind == nil or loc == nil then
		return false
	end
	if kind == "consumable" and ConsumableRoomByAegis(bot, itemName) then
		return false
	end
	if not RoshanDropCandidate(bot, itemName) then
		if
			kind ~= "aegis"
			and bot:IsAlive()
			and not Item.HasItem(bot, itemName)
			and not Item.RoshanHasRoom(bot)
			and GetUnitToLocationDistance(bot, loc) <= 4000
		then
			return RoshanPassOrSelfRoom(bot, loc, itemName, kind)
		end
		return false
	end
	if kind == "aegis" then
		return Item.AegisClaim(loc) == bot
	end
	return RoshanClaimWinner(kind, itemName, loc) == bot
end
-- Items a bot dropped to make room for a Roshan item (#15): bot._roshReturn = { { name, at, location }, ... }.
-- Game 051: Keeper dropped Tranquil Boots, Magic Wand and an Ogre Axe in one second for one Banner, Medusa
-- her Aghanim's Scepter for the Aegis. Each think dropped the next cheapest item because the first drop had
-- not landed yet, only the last name was remembered, and nothing kept the bot there to pick anything up.
-- Now: one drop per claim, every dropped item is remembered and fetched (the desire below stays up for it),
-- and each one ends with a line: picked-up, or lost with the reason.
local ROSHAN_RETURN_SECONDS = 30
local ROSHAN_RETURN_RANGE = 1500
local ROSHAN_DROP_WAIT = 3
-- Game 083, 39:59: `room lost glimmer_cape why=gone` came a second after the drop, and the Glimmer Cape turned up
-- in Largo's bag two seconds later (`[SHy-COURIER] t=2401 largo arrived glimmer_cape`): an item neither on the
-- ground nor in the bag for a moment was counted as lost. It has to stay missing this long first.
local ROSHAN_MISSING_GRACE = 3
-- Above Valve's item mode: it bid 1.00 at every Roshan drop in the logs (`[SHy-FLIP] ... item:1.00@` at the drop
-- second, games 036, 040, 051, 070) and took the Aegis for whoever stood closest: game 051, 62:37, Medusa put her
-- Scepter down for it and Keeper of the Light (item mode 1.00) took it the next second; game 069, 41:20, Vengeful
-- Spirit took it 345 from the pit while Alchemist was on the way. Below retreat's over-evasive 1.10. Used only with
-- no enemy hero near.
local ROSH_OVER_ITEM_MODE = 1.02
-- An item put aside for the Aegis is not sold while this lasts (the Aegis lasts 300s, 7.42 game file).
local ROSH_KEEP_SECONDS = 600
local function RoshanRoomLog(bot, what, itemName, detail)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s room %s %s%s",
			DotaTime(),
			HeroShort(bot),
			what,
			ItemShort(itemName),
			detail or ""
		)
	)
end
-- A live Roshan at a pit item (RoshanDropRules.RoshanDanger; live game 2026-12-24 on e2219b5, t=3837-3847: Techies
-- died in the pit putting his Wand down for a Cheese / Shard while Roshan hit him). Roshan is read from the neutral
-- creeps near the bot, once per frame per bot and only on the Roshan item paths. A sighting is kept for the team (one
-- Lua state per team) with the engine's kill time (GetRoshanKillTime, not on the DotaTime clock), so a kill since ends
-- it, and so does the next day/night change.
-- [SHy-ROSH] room skip <item> why=roshan-alive by= for=: once per 10 s per bot, item, reason and path.
local ROSH_SCAN_RADIUS = 1600
local roshanSighting = nil
local function RoshanKillMark()
	local ok, value = pcall(GetRoshanKillTime)
	return ok and value or 0
end
local function RoshanInSight(bot)
	local frame = GameTime()
	if bot._roshScanFrame ~= frame then
		bot._roshScanFrame = frame
		bot._roshInSight = nil
		for _, creep in pairs(bot:GetNearbyNeutralCreeps(ROSH_SCAN_RADIUS) or {}) do
			if
				creep ~= nil
				and not creep:IsNull()
				and creep:GetUnitName() == "npc_dota_roshan"
				and creep:IsAlive()
				and creep:CanBeSeen()
			then
				bot._roshInSight = creep
				local now, mark = DotaTime(), RoshanKillMark()
				roshanSighting = { at = now, loc = creep:GetLocation(), kill = mark, half = math.floor(now / 300) }
				if creep:GetAttackTarget() == bot then
					bot._roshHit = { at = now, kill = mark }
				end
				break
			end
		end
	end
	return bot._roshInSight
end
local function Dist2D(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
-- Why a live Roshan makes the pit item at spot (nil: only the bot itself) unsafe, or nil.
local function RoshanDangerWhy(bot, spot)
	if bot == nil or not bot:IsAlive() then
		return nil
	end
	local roshan = RoshanInSight(bot)
	local now, mark = DotaTime(), RoshanKillMark()
	local o = {}
	if bot._roshHit ~= nil and bot._roshHit.kill == mark then
		o.hitAgo = now - bot._roshHit.at
	end
	if roshan ~= nil then
		local roshanLoc = roshan:GetLocation()
		o.visible = true
		o.distBot = GetUnitToLocationDistance(bot, roshanLoc)
		o.distSpot = spot ~= nil and Dist2D(roshanLoc, spot) or nil
	end
	if spot ~= nil and roshanSighting ~= nil and roshanSighting.kill == mark then
		o.seenAgo = now - roshanSighting.at
		-- Day and night are 300 s each (Fu.CheckTimeOfDay).
		o.seenSameHalf = roshanSighting.half == math.floor(now / 300)
		o.seenDistSpot = Dist2D(roshanSighting.loc, spot)
	end
	local why = RoshanDropRules.RoshanDanger(o)
	if why ~= nil then
		-- Read by RoshanHoldTp: no TP hold while Roshan is on the bot (the TP may be the way out).
		bot._roshDangerUntil = now + RoshanDropRules.ROSH_HIT_HOLD
	end
	return why
end
-- True (and the throttled skip line) when a live Roshan keeps the bot from this pit item. The Aegis is never asked
-- (RoshanDropRules.RoshanDanger). what: claim (walk to it / put an item down for it) or return (fetch the put-aside).
local function RoshanPitDanger(bot, spot, itemName, what)
	if itemName == "item_aegis" then
		return false
	end
	local why = RoshanDangerWhy(bot, spot)
	if why == nil then
		return false
	end
	-- One timer per item, reason and path: the claim and the return are asked in the same think.
	local key = itemName .. ":" .. why .. ":" .. what
	local now = DotaTime()
	bot._roshDangerLogAt = bot._roshDangerLogAt or {}
	if now >= (bot._roshDangerLogAt[key] or -99) then
		bot._roshDangerLogAt[key] = now + 10
		RoshanRoomLog(
			bot,
			"skip",
			itemName,
			string.format(
				" why=roshan-alive by=%s for=%s dist=%.0f hp=%.2f mode=%d",
				why,
				what,
				spot ~= nil and GetUnitToLocationDistance(bot, spot) or -1,
				(bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1),
				bot:GetActiveMode() or -1
			)
		)
	end
	return true
end
-- The put-aside items (bot._roshReturn): kept off with a live Roshan at the first one, unless it was put down for the
-- Aegis (that lies only at a kill, like the Aegis itself).
local function RoshanReturnDanger(bot)
	local first = bot._roshReturn ~= nil and bot._roshReturn[1] or nil
	if first == nil then
		return false
	end
	return RoshanPitDanger(bot, first.location, first.forAegis and "item_aegis" or first.name, "return")
end
-- For the purchase think's own-drop pick-up: no walk back to an item lying next to a live Roshan.
function Item.RoshanDangerAt(bot, spot)
	return RoshanDangerWhy(bot, spot) ~= nil
end
-- The end of an item put aside for the Aegis: back in the bag (pickedBack=yes) or not.
local function AegisRoomLog(bot, entry, back, why)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s item=%s how=drop pickedBack=%s why=%s cost=%d slot=%d",
			DotaTime(),
			HeroShort(bot),
			entry.restore and "aegis-restore" or "aegis-room",
			ItemShort(entry.name),
			back and "yes" or "no",
			why,
			GetItemCost(entry.name) or 0,
			bot:FindItemSlot(entry.name)
		)
	)
end
-- The end of a backpack item put down to come back into a free main slot (Item.BackpackMoveDue): where it landed.
-- A move that did not end in a main slot counts against the item (BACKPACK_MOVE_TRIES).
local BACKPACK_MOVE_TRIES = 2
local BACKPACK_MOVE_BACKOFF = 120
local function BackpackMoveLog(bot, entry, back, why)
	local slot = bot:FindItemSlot(entry.name)
	local result = not back and "lost" or ((slot >= 0 and slot <= 5) and "main" or "backpack")
	bot._bpMoveTries = bot._bpMoveTries or {}
	if result == "main" then
		bot._bpMoveTries[entry.name] = nil
	else
		local tries = bot._bpMoveTries[entry.name] or { n = 0 }
		tries.n = tries.n + 1
		tries.untilAt = DotaTime() + BACKPACK_MOVE_BACKOFF
		bot._bpMoveTries[entry.name] = tries
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s backpack-move-result item=%s result=%s why=%s slot=%d",
			DotaTime(),
			HeroShort(bot),
			ItemShort(entry.name),
			result,
			why,
			slot
		)
	)
end
local function RoshanReturnDone(bot, entry, back, why)
	if entry.move then
		BackpackMoveLog(bot, entry, back, why)
	else
		RoshanRoomLog(bot, back and "picked-up" or "lost", entry.name, " why=" .. why)
		if entry.forAegis or entry.restore then
			AegisRoomLog(bot, entry, back, why)
		end
	end
	if entry.restore and bot._roshKeep ~= nil then
		bot._roshKeep[entry.name] = nil
	end
	-- A refill (drop-again why=refilled) was a backpack item the engine moved into the slot the first drop freed: back in
	-- the bag it is home again, with no aside record to end its keep. Games 279 and 280 (t=2065, t=2040): Bloodseeker's
	-- Quelling Blade came back at once but stayed unsellable for the whole 600 s keep (`sell-skip why=aegis-aside`
	-- from 2150 to 2554, its BKB pair sale refused every time).
	if back and entry.refillOf ~= nil and bot._roshKeep ~= nil and bot._roshKeep[entry.name] ~= nil then
		bot._roshKeep[entry.name] = nil
		RoshanRoomLog(bot, "keep-end", entry.name, " why=refill-back first=" .. ItemShort(entry.refillOf))
	end
end
-- Is the spot in sight, so that an item missing from the ground list there is really gone? Whether the list shows
-- items in the fog is not known (docs/BOT_API_RUNTIME.md has no answer), so an unseen spot proves nothing.
local function SpotInSight(bot, location)
	if GetUnitToLocationDistance(bot, location) <= 600 then
		return true
	end
	local ok, visible = pcall(IsLocationVisible, location)
	return ok and visible == true
end
-- An item put down at the pit that did not come back in time (a fight, a death, a walk away): remembered with its
-- spot until it is back, fetched when safe (Item.RoshanLostTarget) or bought again once seen gone (#15, maintainer
-- 2026-12-23). [SHy-ROSH] room lost <item> why= keep=yes.
local function RoshanKeepLost(bot, entry, why)
	RoshanRoomLog(
		bot,
		"lost",
		entry.name,
		string.format(" why=%s keep=yes at=%.0f,%.0f", why, entry.location.x, entry.location.y)
	)
	if entry.move then
		BackpackMoveLog(bot, entry, false, why)
	elseif entry.forAegis or entry.restore then
		AegisRoomLog(bot, entry, false, why)
	end
	if entry.restore and bot._roshKeep ~= nil then
		bot._roshKeep[entry.name] = nil
	end
	local lost = bot._roshLost or {}
	bot._roshLost = lost
	if #lost >= RoshanDropRules.LOST_MAX then
		local oldest = table.remove(lost, 1)
		RoshanRoomLog(bot, "lost", oldest.name, " why=list-full keep=no")
	end
	lost[#lost + 1] = {
		name = entry.name,
		item = entry.item,
		location = entry.location,
		countBefore = entry.countBefore,
		at = DotaTime(),
		why = why,
		missingSince = entry.missingSince,
	}
end
-- Is name a part of parent, at any depth (Item[parent] lists its components)?
function Item.IsPartOf(name, parent, depth)
	depth = depth or 0
	local parts = type(parent) == "string" and Item[parent] or nil
	if type(parts) ~= "table" or depth > 6 then
		return false
	end
	for _, part in pairs(parts) do
		if part == name or Item.IsPartOf(name, part, depth + 1) then
			return true
		end
	end
	return false
end
-- Put a gone item back on the buy list (RoshanDropRules.Rebuyable / RebuyIndex). [SHy-ROSH] room rebuy.
function Item.RoshanRebuy(bot, name, why)
	local cost = GetItemCost(name) or 0
	local list = bot.purchaseListInReverseOrder
	local skip = nil
	local partOf = bot.currBuyingItemInPurchaseList ~= nil and Item.IsPartOf(name, bot.currBuyingItemInPurchaseList)
	if partOf then
		skip = "part-of-current"
	elseif not RoshanDropRules.Rebuyable(name, cost) then
		skip = "not-rebuyable"
	elseif type(list) ~= "table" then
		skip = "no-list"
	end
	if skip ~= nil then
		RoshanRoomLog(bot, "rebuy", name, string.format(" why=%s rebuy=no skip=%s cost=%d", why, skip, cost))
		return false
	end
	local index = RoshanDropRules.RebuyIndex(#list, bot.currBuyingItemInPurchaseList ~= nil)
	table.insert(list, index, name)
	RoshanRoomLog(
		bot,
		"rebuy",
		name,
		string.format(" why=%s rebuy=yes cost=%d at=%d/%d gold=%d", why, cost, index, #list, bot:GetGold() or 0)
	)
	return true
end
-- Backpack items that may be left on the ground to make room for an item coming back (RoshanFetchRoom):
-- { item, cost } each.
local function RoshanRoomSpares(bot)
	local spares = {}
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil then
			local name = item:GetName()
			if not RoshanDropRules.UNDROPPABLE[name] and not Item.IsCanNotSwitchItem(name) then
				spares[#spares + 1] = { item = item, cost = GetItemCost(name) or 0 }
			end
		end
	end
	return spares
end
local function AegisOnGround()
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() and drop.item:GetName() == "item_aegis" then
			return true
		end
	end
	return false
end
-- True while this team's Aegis claim is still open (not yet aegis-taken). The claimer always counts; anyone else
-- only while the Aegis was seen in the last 5s (same window as a fresh claim state).
local function AegisStillInPlay(bot)
	local state = aegisClaims[GetTeam()]
	if state == nil or state.reported then
		return false
	end
	if state.unit == bot then
		return true
	end
	return DotaTime() - (state.lastSeen or -99) <= 5
end
-- The Aegis claimer casts no Eul's Scepter (or Wind Waker) on itself while it walks to the Aegis (maintainer,
-- 2026-12-25, #15: "apply default answer for open decisions"; the default: "the claimer casts no Eul's on itself while
-- walking to the Aegis"). Game 245, t=2259-2262: the claimer Death Prophet (`aegis-claim hero=death_prophet ...
-- why=most-kills ... dist=447`) cast Eul's on herself against a silence (`silence-dispel-wanted
-- spell=death_prophet_carrion_swarm`, then `cyclone-end mod=modifier_eul_cyclone held=2.5 ... own=true`), and Puck had
-- the Aegis before she came down (`aegis-taken hero=none claimer=death_prophet lost=yes`). 7.42 items.txt: item_cyclone
-- and item_wind_waker, cyclone_duration 2.5.
-- True (the caller skips the self-cast) while this team's claim is open (AegisStillInPlay), this bot holds it and the
-- Aegis still lies on the ground. Not in retreat mode: the bot walks away then, not to the Aegis, and the claim passes
-- on (AegisClaimer, why=handover). A cast on an enemy is never asked here. forWhat: what the self-cast was for.
-- [SHy-ITEM] t= <hero> cyclone-skip why=aegis-claimer for=<doom|low-hp|root|silence|projectile|linear|charge|dispel>
--   item= dist=<to the Aegis> hp= mode=     (at most every 3 s per bot)
function Item.AegisClaimerNoSelfCyclone(bot, itemName, forWhat)
	local state = aegisClaims[GetTeam()]
	if state == nil or state.unit ~= bot or not AegisStillInPlay(bot) then
		return false
	end
	if bot:GetActiveMode() == BOT_MODE_RETREAT or not AegisOnGround() then
		return false
	end
	if DotaTime() >= (bot._aegisCycloneSkipLogAt or -99) then
		bot._aegisCycloneSkipLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s cyclone-skip why=aegis-claimer for=%s item=%s dist=%.0f hp=%.2f mode=%d",
				DotaTime(),
				HeroShort(bot),
				tostring(forWhat),
				ItemShort(tostring(itemName)),
				GetUnitToLocationDistance(bot, state.loc),
				(bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1),
				bot:GetActiveMode() or -1
			)
		)
	end
	return true
end
-- Copies of an item name in slots 0-8.
function Item.CountNameInBag(bot, name)
	local count = 0
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and item:GetName() == name then
			count = count + 1
		end
	end
	return count
end
-- May the bot fetch this ground item as the one it put down (RoshanDropRules.OwnDrop)? Another player's item is
-- skipped, with one [SHy-ROSH] room skip-other line per entry.
function Item.RoshanOwnDrop(bot, entry, drop)
	local ownerPid = type(drop.playerid) == "number" and drop.playerid or nil
	if ownerPid == nil and drop.owner ~= nil and (drop.owner.IsNull == nil or not drop.owner:IsNull()) then
		local ok, pid = pcall(function()
			return drop.owner:GetPlayerID()
		end)
		ownerPid = ok and pid or nil
	end
	local own = RoshanDropRules.OwnDrop({
		sameHandle = entry.item ~= nil and drop.item == entry.item,
		ownerPid = ownerPid,
		botPid = bot:GetPlayerID(),
	})
	if not own and not entry.skipOtherLogged then
		entry.skipOtherLogged = true
		local ownerName = "-"
		if drop.owner ~= nil and (drop.owner.IsNull == nil or not drop.owner:IsNull()) then
			ownerName = HeroShort(drop.owner)
		end
		RoshanRoomLog(bot, "skip-other", entry.name, string.format(" owner=%s", ownerName))
	end
	return own
end
-- The ground item an entry stands for: the very handle it put down (anywhere), an item of that name at its spot that
-- is not another player's (game 215: two Wands at the pit), or an item of that name owned by this bot anywhere (an
-- ally's item mode picked it up and its foreign-item drop put it down elsewhere: games 133, 136 and 215 printed
-- `drop-foreign item=item_magic_wand owner=<this hero>` a few seconds before this hero's `room lost ... why=gone`).
function Item.FindOwnGroundDrop(bot, entry, onGround)
	local found = nil
	local botPid = bot:GetPlayerID()
	for _, drop in pairs(onGround or {}) do
		if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() and drop.item:GetName() == entry.name then
			if entry.item ~= nil and drop.item == entry.item then
				return drop
			end
			local atSpot = math.abs(drop.location.x - entry.location.x) <= 300
				and math.abs(drop.location.y - entry.location.y) <= 300
			if atSpot and Item.RoshanOwnDrop(bot, entry, drop) then
				found = drop
			elseif found == nil then
				local pid = type(drop.playerid) == "number" and drop.playerid or nil
				if pid == nil and drop.owner ~= nil and (drop.owner.IsNull == nil or not drop.owner:IsNull()) then
					local ok, ownerPid = pcall(function()
						return drop.owner:GetPlayerID()
					end)
					pid = ok and ownerPid or nil
				end
				if type(pid) == "number" and pid >= 0 and pid == botPid then
					found = drop
				end
			end
		end
	end
	return found
end
-- The dropped item to fetch next, as an entry of GetDroppedItemList, or nil. Entries that are done leave the
-- list here: back in the bag (picked-up), gone from the ground, out of time, or no room for it (why=no-room).
-- An Aegis aside that never left a main slot is not "picked-up" (match 9142687804): keep it for drop-again.
local function RoshanReturnTarget(bot)
	local pending = bot._roshReturn
	if pending == nil then
		return nil
	end
	local onGround = GetDroppedItemList() or {}
	local aegisOnGround = AegisOnGround()
	local claiming = AegisStillInPlay(bot)
	local newestAside = RoshanDropRules.AsideNewest(bot._roshAside)
	local hadAegis = Item.HasItem(bot, "item_aegis") or (newestAside ~= nil and newestAside.hadAegis == true)
	for index = #pending, 1, -1 do
		local entry = pending[index]
		local found = Item.FindOwnGroundDrop(bot, entry, onGround)
		local age = DotaTime() - entry.at
		local slot = bot:FindItemSlot(entry.name)
		local holdWhy = RoshanDropRules.AsideHoldWhy({
			forAegis = entry.forAegis == true,
			hadAegis = hadAegis,
			slot = slot,
			aegisOnGround = aegisOnGround,
			claiming = claiming,
		})
		local inBag = RoshanDropRules.BackInBag(entry.countBefore, Item.CountNameInBag(bot, entry.name))
		if not inBag then
			entry.leftBag = true
		end
		local back = found == nil and age > 1 and slot >= 0 and inBag
		if holdWhy ~= nil then
			-- Still making room for the Aegis: do not clear (failed drop looks like "back in the bag"), and do not
			-- fetch the aside item until the Aegis is held (pick Aegis first).
			entry.missingSince = nil
			entry.drop = nil
		elseif back or (entry.missingSince ~= nil and DotaTime() - entry.missingSince >= ROSHAN_MISSING_GRACE) then
			-- A second after the drop order the item is on the ground; not there any more and back in the bag means
			-- picked up. Neither on the ground nor in the bag for ROSHAN_MISSING_GRACE means taken by someone else:
			-- remembered (RoshanKeepLost) and bought again only if it stays missing (games 083 and 206: the item was in
			-- the bag a second or two after `room lost ... why=gone`; games 133, 136, 215: an ally's item mode took it).
			if back then
				-- why=still-held: it was never seen out of the bag, so the drop order did not land (live game
				-- 2026-12-24: every `picked-up ... why=gone` of the Cheese / Shard loop had the same item dropped again).
				RoshanReturnDone(bot, entry, true, entry.leftBag and "gone" or "still-held")
			else
				RoshanKeepLost(bot, entry, "gone")
			end
			table.remove(pending, index)
		elseif found == nil and age > 1 and SpotInSight(bot, entry.location) then
			-- Missing only counts where the spot is in sight (the bot walked off, or died: an unseen spot proves nothing).
			if entry.missingSince == nil then
				entry.missingSince = DotaTime()
			end
			entry.drop = nil
		elseif age > ROSHAN_RETURN_SECONDS then
			-- Not back in time (a fight, a death): remembered, fetched later or bought again (RoshanKeepLost).
			RoshanKeepLost(bot, entry, "timeout")
			table.remove(pending, index)
		elseif found ~= nil and GetUnitToLocationDistance(bot, found.location) > ROSHAN_RETURN_RANGE then
			RoshanKeepLost(bot, entry, "too-far")
			table.remove(pending, index)
		elseif found ~= nil then
			entry.missingSince = nil
			entry.drop = found
		else
			entry.missingSince = nil
			entry.drop = nil
		end
	end
	-- What fits back (RoshanDropRules.FetchPlan, game 128): the dearest first, and an item that can't fit (every slot
	-- full and no cheaper backpack item to leave for it) ends now instead of a pick-up order every think until the
	-- timeout. Only items on the ground count, so nothing is let go before it is down.
	local waiting = {}
	for _, entry in ipairs(pending) do
		if entry.drop ~= nil then
			waiting[#waiting + 1] = { entry = entry, cost = GetItemCost(entry.name) or 0 }
		end
	end
	local spareCosts = {}
	for _, spare in ipairs(RoshanRoomSpares(bot)) do
		spareCosts[#spareCosts + 1] = spare.cost
	end
	local fetch, leave = RoshanDropRules.FetchPlan(waiting, CountEmptySlots(bot, 0, 8), spareCosts)
	for _, left in ipairs(leave) do
		RoshanReturnDone(bot, left.entry, false, "no-room")
		for index = #pending, 1, -1 do
			if pending[index] == left.entry then
				table.remove(pending, index)
			end
		end
	end
	if #pending == 0 then
		-- Nothing left to fetch: the desire and the TP hold (room-return) end with the list.
		bot._roshReturn = nil
		return nil
	end
	return fetch[1] ~= nil and fetch[1].entry.drop or nil
end
local function EnemyHeroesNear(bot, radius)
	return #(bot:GetNearbyHeroes(radius, true, BOT_MODE_NONE) or {}) > 0
end
-- The spot a bot that is not the Aegis claimer keeps away from, so its item mode doesn't pick the thing up: the
-- Aegis on the ground while another ally claims it, and an item another ally put down to make room for a Roshan
-- item (Valve's item mode also picks up allies' items). Returns location, what, owner (the claimer / dropper).
local AEGIS_GUARD_RADIUS = 1000
local AEGIS_GUARD_STEP = 1250
local AEGIS_GUARD_SECONDS = 40
-- While a human holds the Aegis claim (state.humanUnit), does this bot wait near it (RoshanDropRules.HumanHold)?
local function AegisHumanHold(bot, state, dist)
	if state == nil or state.humanUnit == nil or state.humanUnit == bot then
		return false
	end
	return (
		RoshanDropRules.HumanHold({
			humanGo = true,
			pos = Role.GetPosition(bot) or 3,
			next = state.nextId ~= nil and state.nextId == bot:GetPlayerID(),
			hp = (bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1),
			dist = dist,
		})
	)
end
-- The guard is off for this bot: an enemy hero within 1600 of it (RoshanGuardSpot), so it does not step out and Valve's
-- item mode may take the Aegis for it (#119 item 9, game 374, t=2213-2214: none of the four Dire allies 171-295 from the
-- Aegis printed aegis-guard, an enemy was seen about 1300 away (`rally-threat seenDist=1257-1372`, the claim's
-- `enemy=-`: past CONTEST_RADIUS), and Beastmaster took it in item mode, `aegis-stay ... mode=21`). The guard and the
-- contest now meet: a guard that is off for an enemy turns the contest on (RoshanDropRules.AegisClaimer), so the claim
-- goes to the nearest ally that can take it, one with a free main slot first (RoshanDropRules.FreeSlotFirst). Only when
-- this bot has a free main slot itself (decision D11a, 2027-01-02): with six full main slots the engine's pick-up fails
-- (docs/BOT_API_RUNTIME.md, "no room in inventory"; 7.42 items.txt, item_aegis AllowedInBackpack 0), so the item mode
-- cannot hand it the Aegis, and the team's most-kills claim stands.
-- [SHy-ROSH] t= <hero> aegis-unguarded why=enemy enemy=<hero> enemyDist= aegisDist= dist= claimer= free=yes|no
-- contest=on|off : once per bot, per Aegis and per free= value (enemyDist from the bot, aegisDist from the Aegis to that
-- enemy, dist from the bot to the Aegis).
local function AegisGuardOff(bot, spot, owner)
	local state = aegisClaims[GetTeam()]
	if state == nil or state.reported then
		return
	end
	local now = DotaTime()
	local free = Item.GetEmptyNonBackpackInventoryAmount(bot) > 0
	if free then
		state.contestUntil = math.max(state.contestUntil or -1, now + RoshanDropRules.CONTEST_SECONDS)
	end
	local enemy, enemyDist = nil, math.huge
	for _, hero in ipairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
		if hero ~= nil and not hero:IsNull() then
			local dist = GetUnitToUnitDistance(bot, hero)
			if dist < enemyDist then
				enemy, enemyDist = hero, dist
			end
		end
	end
	local aegisDist = enemy ~= nil and GetUnitToLocationDistance(enemy, spot) or -1
	-- The claim line's enemy= field: the AegisContestEnemy sighting goes first (it is within CONTEST_RADIUS).
	if free and enemy ~= nil and now - (state.enemyAt or -99) > RoshanDropRules.CONTEST_SECONDS then
		state.enemyName, state.enemyDist, state.enemyAt = HeroShort(enemy), aegisDist, now
	end
	state.guardOffLogged = state.guardOffLogged or {}
	local key = tostring(bot:GetPlayerID()) .. (free and ":yes" or ":no")
	if state.guardOffLogged[key] then
		return
	end
	state.guardOffLogged[key] = true
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s aegis-unguarded why=enemy enemy=%s enemyDist=%.0f aegisDist=%.0f dist=%.0f claimer=%s free=%s contest=%s",
			now,
			HeroShort(bot),
			enemy ~= nil and HeroShort(enemy) or "-",
			enemy ~= nil and enemyDist or -1,
			aegisDist,
			GetUnitToLocationDistance(bot, spot),
			owner ~= nil and HeroShort(owner) or "-",
			free and "yes" or "no",
			free and "on" or "off"
		)
	)
end
-- Returns location, what, owner: what is "aegis" (step out of the guard radius), "aegis-wait" (a human holds the
-- claim: wait near it, RoshanDropRules.HumanHold) or the name of an item put down for a Roshan item.
local function RoshanGuardSpot(bot)
	if bot == nil or not bot:IsAlive() then
		return nil
	end
	local now = DotaTime()
	local spot, what, owner = nil, nil, nil
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() and drop.item:GetName() == "item_aegis" then
			local dist = GetUnitToLocationDistance(bot, drop.location)
			if dist <= RoshanDropRules.HUMAN_HOLD_RADIUS then
				local claimer = Item.AegisClaim(drop.location)
				local state = aegisClaims[GetTeam()]
				if claimer ~= nil and claimer ~= bot and state ~= nil and now - state.seen <= AEGIS_GUARD_SECONDS then
					if AegisHumanHold(bot, state, dist) then
						spot, what, owner = drop.location, "aegis-wait", claimer
						break
					elseif dist <= AEGIS_GUARD_RADIUS then
						spot, what, owner = drop.location, "aegis", claimer
						break
					end
				end
			end
		end
	end
	-- The Aegis went out of the team's sight while the human held the claim (live game b1e1ed2, t=2068-2078): the bots
	-- that wait walk back to where it lies, so the team sees it again and the claim can pass on.
	if spot == nil then
		local state = aegisClaims[GetTeam()]
		if
			state ~= nil
			and not state.reported
			and state.humanUnit ~= nil
			and now - state.lastSeen >= 0.5
			and now - state.seen <= AEGIS_GUARD_SECONDS
			and AegisHumanHold(bot, state, GetUnitToLocationDistance(bot, state.loc))
		then
			spot, what, owner = state.loc, "aegis-wait", state.humanUnit
		end
	end
	if spot == nil then
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local ally = GetTeamMember(i)
			if ally ~= nil and ally ~= bot and ally._roshReturn ~= nil then
				for _, entry in ipairs(ally._roshReturn) do
					if
						not entry.restore
						and now - entry.at <= ROSHAN_RETURN_SECONDS
						and GetUnitToLocationDistance(bot, entry.location) <= AEGIS_GUARD_RADIUS
					then
						spot, what, owner = entry.location, ItemShort(entry.name), ally
					end
				end
			end
		end
	end
	if spot == nil then
		return nil
	end
	if EnemyHeroesNear(bot, 1600) then
		if what == "aegis" then
			AegisGuardOff(bot, spot, owner)
		end
		return nil
	end
	return spot, what, owner
end
-- The effect line, once per Aegis per team: who took it, and was it the claimer. A human may take it at any time, also
-- after the claim went on to a bot (game 252, both of them): match=human. A taker outside the team (an enemy snatch) or
-- an Aegis that is just gone prints lost=yes and no match= field.
local function AegisTakenCheck()
	local state = aegisClaims[GetTeam()]
	local now = DotaTime()
	if state == nil or state.reported or now - state.lastSeen < 0.5 then
		return
	end
	local taker = nil
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally:IsHero() and Item.HasItem(ally, "item_aegis") then
			taker = ally
		end
	end
	-- Out of the team's sight is not taken (RoshanDropRules.AegisTakenNow): the live game b1e1ed2 printed lost=yes at
	-- t=2071 with the Aegis still in the pit, unseen since about t=2068.
	local verdict = RoshanDropRules.AegisTakenNow({
		taker = taker ~= nil,
		unseenFor = now - state.lastSeen,
		spotVisible = taker == nil and now - state.lastSeen >= 3 and IsLocationVisible(state.loc) or false,
	})
	if verdict == nil then
		if taker == nil and now - state.lastSeen >= 3 and not state.unseenLogged then
			-- Once per Aegis: the result line waits for the spot to come back into sight.
			state.unseenLogged = true
			pcall(
				print,
				string.format(
					"[SHy-ROSH] t=%.0f %s aegis-unseen claimer=%s since=%.0f keep=%d",
					now,
					GetTeam() == TEAM_RADIANT and "radiant" or "dire",
					state.unit ~= nil and HeroShort(state.unit) or "none",
					now - state.lastSeen,
					RoshanDropRules.AEGIS_UNSEEN_KEEP
				)
			)
		end
		return
	end
	state.reported = true
	local claimer = state.unit
	local result = "match=no"
	if verdict == "unseen" then
		result = "lost=unseen"
	elseif taker == nil then
		result = "lost=yes"
	elseif taker == claimer then
		result = "match=yes"
	elseif taker.IsBot ~= nil and not taker:IsBot() then
		result = "match=human"
	end
	-- The taker's mode half a second on (#119 item 9: game 374's taker was in 21, Valve's item mode).
	local takerMode = taker ~= nil and taker:GetActiveMode() or -1
	if type(takerMode) ~= "number" then
		takerMode = -1
	end
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s aegis-taken hero=%s claimer=%s %s why=%s mode=%d",
			DotaTime(),
			taker ~= nil and HeroShort(taker) or "team",
			taker ~= nil and HeroShort(taker) or "none",
			claimer ~= nil and HeroShort(claimer) or "none",
			result,
			state.why or "-",
			takerMode
		)
	)
end
-- The wait while a human holds the Aegis claim (RoshanDropRules.HumanHold): within HUMAN_HOLD_DIST the bot stops where
-- it is (one stop per wait), further out it walks to HUMAN_HOLD_STEP from the Aegis, on its own side; with the Aegis out
-- of the team's sight it walks onto its spot (act=look). dist, dx, dy: from the Aegis to the bot. True (Think is done).
-- [SHy-ROSH] t= <hero> aegis-wait human= dist= left= seen=yes|no act=stand|walk|look pos= next=yes|no : on a change of act
-- or human, else every 5 s per bot. left: the seconds of the human's first go still to run (0: run out, the Aegis unseen).
function Item.AegisWaitThink(bot, spot, human, dist, dx, dy)
	local now = DotaTime()
	local state = aegisClaims[GetTeam()]
	local seen = state ~= nil and now - state.lastSeen < 0.5
	local act = "walk"
	if not seen then
		-- Out of sight: walk onto the spot until the team sees the Aegis again (walking over it takes nothing).
		act = "look"
		bot:Action_MoveToLocation(spot)
	elseif dist <= RoshanDropRules.HUMAN_HOLD_DIST then
		act = "stand"
		-- Idle on purpose: no idle nudge to the lane front (HandleIdleBotState, global_overrides.lua).
		if bot._idleCheck ~= nil then
			bot._idleCheck.idleSince = 0
		end
		local key = state ~= nil and state.seen or -1
		if bot._roshWaitStopKey ~= key then
			bot._roshWaitStopKey = key
			bot:Action_ClearActions(true)
		end
	else
		local step = RoshanDropRules.HUMAN_HOLD_STEP
		bot:Action_MoveToLocation(Vector(spot.x + dx * step / dist, spot.y + dy * step / dist, spot.z or 0))
	end
	local key = act .. ":" .. tostring(human and human:GetPlayerID())
	if bot._roshWaitLogKey ~= key or now >= (bot._roshWaitLogAt or -99) then
		bot._roshWaitLogKey = key
		bot._roshWaitLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s aegis-wait human=%s dist=%.0f left=%.1f seen=%s act=%s pos=%d next=%s",
				now,
				HeroShort(bot),
				human ~= nil and HeroShort(human) or "-",
				dist,
				state ~= nil and math.max(0, RoshanDropRules.HUMAN_TAKER_WAIT - (now - state.seen)) or 0,
				seen and "yes" or "no",
				act,
				Role.GetPosition(bot) or 3,
				(state ~= nil and state.nextId ~= nil and state.nextId == bot:GetPlayerID()) and "yes" or "no"
			)
		)
	end
	return true
end
-- Team roam's Think: step out of AEGIS_GUARD_RADIUS of what RoshanGuardSpot names. [SHy-ROSH] aegis-guard.
function Item.TryGuardRoshanDrop(bot)
	local spot, what, owner = RoshanGuardSpot(bot)
	if spot == nil then
		return false
	end
	local loc = bot:GetLocation()
	local dx, dy = loc.x - spot.x, loc.y - spot.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		dx, dy, len = 1, 0, 1
	end
	if what == "aegis-wait" then
		return Item.AegisWaitThink(bot, spot, owner, len, dx, dy)
	end
	bot:Action_MoveToLocation(
		Vector(spot.x + dx * AEGIS_GUARD_STEP / len, spot.y + dy * AEGIS_GUARD_STEP / len, spot.z or 0)
	)
	local key = what .. ":" .. tostring(owner and owner:GetPlayerID())
	if bot._roshGuardKey ~= key or DotaTime() >= (bot._roshGuardLogAt or -99) then
		bot._roshGuardKey = key
		bot._roshGuardLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s aegis-guard what=%s owner=%s dist=%.0f",
				DotaTime(),
				HeroShort(bot),
				what,
				owner ~= nil and HeroShort(owner) or "-",
				len
			)
		)
	end
	return true
end
-- After the Aegis is gone (used or expired) the item put aside for it waits in the backpack, where a passive
-- (Octarine Core, boots) does nothing, and bot swaps from the backpack don't take effect (156 of 157 checked
-- swaps from the backpack into a main slot did nothing, `swap-noop`, games 032-070). Drop it and pick it up:
-- a picked-up item goes into a free main slot. Only in team roam (this Think) with no enemy hero near.
local function RoshanRestoreDue(bot)
	local asides = bot._roshAside
	if asides == nil then
		return nil
	end
	if Item.HasItem(bot, "item_aegis") then
		for _, aside in ipairs(asides) do
			aside.hadAegis = true
		end
		return nil
	end
	-- Every item put aside gets its own end (games 256 and 264: two items went down for one Aegis and only the second
	-- one's record was kept). The one to bring back now: the dearest that is due (the others wait their turn).
	local aegisOnGround = AegisOnGround()
	local claiming = AegisStillInPlay(bot)
	local due, dueCost = nil, -1
	for index = #asides, 1, -1 do
		local aside = asides[index]
		local slot = bot:FindItemSlot(aside.name)
		local age = DotaTime() - aside.at
		-- Match 9142687804: do not clear aside with already-main/gone while the Aegis claim is still open or the Aegis
		-- is on the ground (a failed drop leaves the item in a main slot; clearing kills drop-again).
		local holdWhy = RoshanDropRules.AsideHoldWhy({
			forAegis = true,
			hadAegis = aside.hadAegis == true,
			slot = slot,
			aegisOnGround = aegisOnGround,
			claiming = claiming,
		})
		local endWhy = nil
		if holdWhy == nil then
			if slot < 0 then
				endWhy = "gone"
			elseif slot <= 5 then
				endWhy = "already-main"
			elseif age > ROSH_KEEP_SECONDS then
				endWhy = "too-old"
			elseif not aside.hadAegis and age > ROSHAN_RETURN_SECONDS then
				endWhy = "no-aegis"
			end
		end
		if endWhy ~= nil then
			-- Gone, already back in a main slot, too old, or the Aegis never came: nothing to restore. Each end prints
			-- one line (game 122, 42:04: Viper's wand was back in a main slot and nothing said so). Back in a main slot
			-- is the restore done (aegis-restore); the others are an end without it (aegis-aside-clear).
			pcall(
				print,
				string.format(
					"[SHy-ROSH] t=%.0f %s %s item=%s pickedBack=%s why=%s hadAegis=%s age=%.0f slot=%d",
					DotaTime(),
					HeroShort(bot),
					endWhy == "already-main" and "aegis-restore" or "aegis-aside-clear",
					ItemShort(aside.name),
					endWhy == "already-main" and "yes" or "no",
					endWhy,
					aside.hadAegis and "yes" or "no",
					age,
					slot
				)
			)
			table.remove(asides, index)
			if bot._roshKeep ~= nil then
				bot._roshKeep[aside.name] = nil
			end
		elseif holdWhy == nil and aside.hadAegis then
			local cost = GetItemCost(aside.name) or 0
			if cost > dueCost then
				due, dueCost = aside, cost
			end
		end
	end
	if #asides == 0 then
		bot._roshAside = nil
	end
	if
		due == nil
		or not bot:IsAlive()
		or Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0
		or EnemyHeroesNear(bot, 1600)
		or bot:WasRecentlyDamagedByAnyHero(3.0)
		or bot._roshReturn ~= nil
	then
		return nil
	end
	-- No guard covers this drop: wait until no other ally (and its item mode) is close.
	for _, ally in ipairs(bot:GetNearbyHeroes(1000, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot then
			return nil
		end
	end
	return bot:FindItemSlot(due.name), due.name
end
-- Backpack items moved into a free main slot: the ones the removed swaps moved (they do nothing, or can't be cast,
-- from the backpack): the backpack promote list, Forager mushrooms, the low-mana Clarity / Mango, the team roam
-- Cheese / Refresher Shard / Clarity / Flask / Moon Shard, and wards. The dearest goes first.
Item.BACKPACK_MOVE_FIRST = {
	item_orchid = true,
	item_bloodthorn = true,
	item_sheepstick = true,
	item_heavens_halberd = true,
	item_abyssal_blade = true,
	item_ghost = true,
	item_black_king_bar = true,
	item_force_staff = true,
	item_hurricane_pike = true,
	item_blade_mail = true,
	item_glimmer_cape = true,
	item_nullifier = true,
	item_dust = true,
	item_cheese = true,
	item_famango = true,
	item_great_famango = true,
	item_greater_famango = true,
	item_refresher_shard = true,
	item_gem = true,
	item_foragers_health = true,
	item_foragers_stats = true,
	item_foragers_mana = true,
	item_moon_shard = true,
	item_clarity = true,
	item_enchanted_mango = true,
	item_flask = true,
	item_ward_observer = true,
	item_ward_sentry = true,
	item_ward_dispenser = true,
}
-- Used from the backpack (7.42 items.txt ItemCanBeUsedWithoutInventory 1; see the backpack-items test): no move.
local BACKPACK_USABLE = { item_smoke_of_deceit = true, item_roshans_banner = true }
-- A backpack item and a free main slot: the item to put down and pick up again, so it lands in the free main slot.
-- Bot swaps never take effect (#218 probe, game 236: every main/backpack swap result=noop); a picked-up item goes
-- into a free main slot (the Aegis restore drop, `aegis-restore ... pickedBack=yes slot<=5`). Same calm as that
-- restore: alive, no enemy hero within 1600, not hit by a hero for 3 s, no ally within 1000 (its item mode would
-- pick the item up), nothing of the pit on the ground. Returns the backpack slot, or nil.
function Item.BackpackMoveDue(bot)
	if bot == nil or not bot:IsAlive() or bot._roshReturn ~= nil or bot._roshAside ~= nil then
		return nil
	end
	-- Not in retreat: 0.97 and then the return list's 1.02 would outbid a retreat from a chaser in the fog.
	if bot:GetActiveMode() == BOT_MODE_RETREAT or Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0 then
		return nil
	end
	local best, bestRank = nil, -math.huge
	local now = DotaTime()
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			local tries = bot._bpMoveTries ~= nil and bot._bpMoveTries[name] or nil
			local backedOff = tries ~= nil and tries.n >= BACKPACK_MOVE_TRIES and now < (tries.untilAt or 0)
			if
				Item.BACKPACK_MOVE_FIRST[name]
				and not backedOff
				and not RoshanDropRules.UNDROPPABLE[name]
				and not BACKPACK_USABLE[name]
				and not (bot._roshKeep ~= nil and (bot._roshKeep[name] or -1) > now)
			then
				local ForeignItems = require(GetScriptDirectory() .. "/lib/systems/foreign_items")
				if not ForeignItems.Check(bot, item) then
					local rank = GetItemCost(name) or 0
					if rank > bestRank then
						best, bestRank = slot, rank
					end
				end
			end
		end
	end
	if best == nil or EnemyHeroesNear(bot, 1600) or bot:WasRecentlyDamagedByAnyHero(3.0) then
		return nil
	end
	for _, ally in ipairs(bot:GetNearbyHeroes(1000, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot then
			return nil
		end
	end
	-- Not while the courier brings this bot items: they take the free main slot (RoshanDropRules.BackpackMoveWait).
	-- Nor while a TP, a cast or a hero's cast hold has its orders (RoshanDropRules.BackpackMoveBusy, #119 item 40).
	local courierValue = bot:GetCourierValue() or 0
	local wait = RoshanDropRules.BackpackMoveBusy({
		channeling = bot:IsChanneling(),
		casting = bot:IsUsingAbility() or bot:IsCastingAbility(),
		castHold = bot._castHoldUntil ~= nil and now < bot._castHoldUntil,
		teleporting = bot:HasModifier("modifier_teleporting"),
		relocate = bot:HasModifier("modifier_wisp_relocate_return"),
	}) or RoshanDropRules.BackpackMoveWait(courierValue)
	if wait ~= nil then
		if now >= (bot._bpMoveWaitLogAt or -999) then
			bot._bpMoveWaitLogAt = now + 10
			local item = bot:GetItemInSlot(best)
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s backpack-move-skip why=%s item=%s from=%d courierValue=%d mainFree=%d",
					now,
					HeroShort(bot),
					wait,
					item ~= nil and ItemShort(item:GetName()) or "-",
					best,
					courierValue,
					Item.GetEmptyNonBackpackInventoryAmount(bot)
				)
			)
		end
		return nil
	end
	return best
end
-- Seen gone (spot in sight, not on the ground, not in the bag) or back: the remembered item's entry ends. Otherwise
-- the item to fetch now, as a GetDroppedItemList entry, when it is safe and near (RoshanDropRules.LostStep). At most
-- one scan per 0.5 s per bot (the desire asks every frame).
local LOST_SCAN_EVERY = 0.5
-- Team roam's desire for that walk: high (BOT_MODE_DESIRE_HIGH), under the Roshan-item 0.97 and a strong retreat; the
-- walk only starts with no enemy hero near the bot or the spot and at most LOST_FETCH_RANGE away (a judgement value,
-- not game data).
Item.ROSH_LOST_FETCH_DESIRE = 0.75
function Item.RoshanLostTarget(bot)
	local lost = bot._roshLost
	if lost == nil or #lost == 0 then
		return nil
	end
	local now = DotaTime()
	if now < (bot._roshLostScanAt or -99) + LOST_SCAN_EVERY then
		return bot._roshLostTarget
	end
	bot._roshLostScanAt = now
	bot._roshLostTarget = nil
	bot._roshLostEntry = nil
	local onGround = GetDroppedItemList() or {}
	local enemiesNearBot = #(bot:GetNearbyHeroes(RoshanDropRules.LOST_SAFE_RADIUS, true, BOT_MODE_NONE) or {})
	local block = nil
	local room = CountEmptySlots(bot, 0, 8) > 0
	local bestDist = math.huge
	for index = #lost, 1, -1 do
		local entry = lost[index]
		local found = Item.FindOwnGroundDrop(bot, entry, onGround)
		if found ~= nil then
			-- Moved (an ally's item mode took it and put it down again elsewhere): follow it.
			entry.location = found.location
			entry.missingSince = nil
		elseif entry.missingSince == nil and SpotInSight(bot, entry.location) then
			-- Seen missing once is enough: nothing puts it back on that spot, so the fog later does not reset it.
			entry.missingSince = now
		end
		local dist = GetUnitToLocationDistance(bot, entry.location)
		if found ~= nil and block == nil then
			local enemiesNearSpot = 0
			for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
				if
					enemy ~= nil
					and not enemy:IsNull()
					and enemy:IsAlive()
					and enemy:CanBeSeen()
					and GetUnitToLocationDistance(enemy, entry.location) <= RoshanDropRules.LOST_SAFE_RADIUS
				then
					enemiesNearSpot = enemiesNearSpot + 1
				end
			end
			block = RoshanDropRules.LostFetchBlock({
				alive = bot:IsAlive(),
				hp = (bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1),
				retreating = bot:GetActiveMode() == BOT_MODE_RETREAT,
				hit = bot:WasRecentlyDamagedByAnyHero(3.0),
				enemiesNearBot = enemiesNearBot,
				enemiesNearSpot = enemiesNearSpot,
				roshan = RoshanDangerWhy(bot, entry.location),
			})
		end
		-- A walk back that has gone on too long is given up for a while (RoshanDropRules.LOST_FETCH_SECONDS).
		if entry.fetchSince ~= nil and now - entry.fetchSince > RoshanDropRules.LOST_FETCH_SECONDS then
			entry.fetchSince = nil
			entry.fetchGiveups = (entry.fetchGiveups or 0) + 1
			entry.fetchBlockedUntil = entry.fetchGiveups >= RoshanDropRules.LOST_FETCH_GIVEUPS and math.huge
				or now + RoshanDropRules.LOST_FETCH_BACKOFF
			RoshanRoomLog(
				bot,
				"fetch-giveup",
				entry.name,
				string.format(" tries=%d dist=%.0f found=%s", entry.fetchGiveups, dist, found ~= nil and "yes" or "no")
			)
		end
		local step = RoshanDropRules.LostStep({
			back = found == nil and RoshanDropRules.BackInBag(entry.countBefore, Item.CountNameInBag(bot, entry.name)),
			onGround = found ~= nil,
			seenMissingFor = entry.missingSince ~= nil and now - entry.missingSince or nil,
			dist = dist,
			block = block,
			room = room,
			fetchBlocked = now < (entry.fetchBlockedUntil or -1),
		})
		if step == "back" then
			RoshanRoomLog(
				bot,
				"picked-up",
				entry.name,
				string.format(" why=fetched after=%.0f lost=%s", now - entry.at, entry.why or "-")
			)
			table.remove(lost, index)
		elseif step == "gone" then
			RoshanRoomLog(
				bot,
				"lost",
				entry.name,
				string.format(" why=gone keep=no after=%.0f lost=%s", now - entry.at, entry.why or "-")
			)
			table.remove(lost, index)
			Item.RoshanRebuy(bot, entry.name, "gone")
		elseif step == "fetch" and dist < bestDist then
			bestDist = dist
			bot._roshLostTarget = found
			bot._roshLostEntry = entry
			if not entry.fetchLogged then
				entry.fetchLogged = true
				RoshanRoomLog(
					bot,
					"fetch",
					entry.name,
					string.format(" dist=%.0f after=%.0f lost=%s", dist, now - entry.at, entry.why or "-")
				)
			end
		end
	end
	if #lost == 0 then
		bot._roshLost = nil
	end
	return bot._roshLostTarget
end
-- How far a Roshan item is worth walking to: the Aegis claimer comes from up to KEEP (why=far: nobody near could
-- take it), the other items from 4500.
local function RoshanDropRange(itemName)
	return itemName == "item_aegis" and RoshanDropRules.KEEP or RoshanDropRules.WALK_RANGE
end
-- maxRange (optional): only Roshan items within this range count, and the item put aside is not restored now. Team
-- roam passes it while enemy heroes are at our Ancient (its desire is 0 then): game 085, 59:00, Dire killed Roshan
-- while Radiant was in their base, team roam's ancient-threat gate skipped this desire for the whole team, so no
-- claimer went for the Aegis and no ally kept away from it, and Marci (not the claimer Chen, 159 from it) took it
-- through Valve's item mode a second later.
local function RoshanDropDesireBase(bot, maxRange)
	AegisTakenCheck()
	local desire = 0
	if DotaTime() >= (bot._roshNoRoomUntil or -1) then
		for _, drop in pairs(GetDroppedItemList() or {}) do
			if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() then
				local name = drop.item:GetName()
				if
					Item.RoshanClaimKind(name) ~= nil
					and not RoshanGaveUp(bot, name)
					and Item.ShouldClaimRoshanDrop(bot, drop.location, name)
					and GetUnitToLocationDistance(bot, drop.location)
						<= math.min(RoshanDropRange(name), maxRange or math.huge)
				then
					if name == "item_aegis" and not EnemyHeroesNear(bot, 1200) then
						return ROSH_OVER_ITEM_MODE
					end
					-- Not a Cheese / Shard / Banner next to a live Roshan (RoshanPitDanger).
					if not RoshanPitDanger(bot, drop.location, name, "claim") then
						desire = 0.97
					end
				end
			end
		end
	end
	-- Stay for what was dropped to make room: above retreat with no enemy hero near (game 084: Lina retreated with
	-- her Null Talisman on the ground), and no TP until it is back. Not with a live Roshan at it (live game
	-- 2026-12-24, t=3841-3847: this 1.02 outbid retreat's roshan-aggro 0.96): the item stays on the list, times out
	-- into the remembered ones (RoshanKeepLost) and is fetched when safe.
	if bot._roshReturn ~= nil and #bot._roshReturn > 0 and not RoshanReturnDanger(bot) then
		RoshanHoldTp(bot, "room-return")
		desire = EnemyHeroesNear(bot, 1200) and 0.97 or ROSH_OVER_ITEM_MODE
	end
	-- Next to the Aegis someone else claims (a Banner or Cheese claimer too: its Think takes its own item first).
	if RoshanGuardSpot(bot) ~= nil then
		return ROSH_OVER_ITEM_MODE
	end
	if desire > 0 or maxRange ~= nil then
		return desire
	end
	if RoshanRestoreDue(bot) ~= nil and RoshanDangerWhy(bot, nil) == nil then
		return 0.97
	end
	-- A backpack item into a free main slot (drop and pick up, a second or two): the restore's desire and calm.
	if Item.BackpackMoveDue(bot) ~= nil and RoshanDangerWhy(bot, nil) == nil then
		return 0.97
	end
	-- A remembered pit item, safe and near: walk back for it.
	if Item.RoshanLostTarget(bot) ~= nil then
		-- The Think walks only while this desire is the one team roam returned.
		bot._roshLostFetchAt = DotaTime()
		return Item.ROSH_LOST_FETCH_DESIRE
	end
	return 0
end
-- The pick-up hold after a room drop for a Cheese or Shard (RoshanDropRules.PickupHold; game 244, t=3146: Bloodseeker
-- left the pit in attack mode right after putting his Wraith Band down for the Shard). bot._roshHold = { item, since,
-- top, over, logged, loggedOver }: top is the highest attack / push desire read while that mode was the active one
-- (once team roam is active, GetActiveModeDesire is its own desire, so top is kept, not read again).
-- [SHy-ROSH] room hold <item> desire= over=<mode>:<desire> normal= since= dist= hp= enemies= : when the hold outbids
-- the bot's own desire, again when another mode is outbid, and on a resume at most every 2 s. room hold-end <item> why=
-- took= after= dist= mode= : when a hold that printed ends, at most every 2 s (dist: to the nearest item to pick up, -:
-- none on the ground; mode: the active mode then). The state lasts while the put-aside entry does.
local HOLD_LOG_GAP = 2
local holdOverModes = nil
local function RoshanHoldEnd(bot, why, dist)
	local hold = bot._roshHold
	if hold == nil or not hold.active then
		return
	end
	hold.active = false
	local now = DotaTime()
	if hold.logged and now >= (hold.endLogAt or -99) then
		hold.endLogAt = now + HOLD_LOG_GAP
		RoshanRoomLog(
			bot,
			"hold-end",
			hold.item,
			string.format(
				" why=%s took=%s after=%.1f dist=%s mode=%s",
				why,
				Item.HasItem(bot, hold.item) and "yes" or "no",
				DotaTime() - hold.since,
				dist ~= nil and dist < math.huge and string.format("%.0f", dist) or "-",
				holdOverModes ~= nil and holdOverModes[bot:GetActiveMode()] or tostring(bot:GetActiveMode())
			)
		)
	end
end
local function RoshanPickupHold(bot, normal)
	local entry = nil
	for _, candidate in ipairs(bot._roshReturn or {}) do
		if
			not candidate.restore
			and candidate.forItem ~= nil
			and Item.RoshanClaimKind(candidate.forItem) == "consumable"
			and (entry == nil or candidate.at >= entry.at)
		then
			entry = candidate
		end
	end
	if entry == nil then
		RoshanHoldEnd(bot, "done")
		bot._roshHold = nil
		return nil
	end
	local now = DotaTime()
	local hold = bot._roshHold
	if hold == nil or hold.item ~= entry.forItem or hold.entryAt ~= entry.at then
		-- A drop-again or refill drop for the same item keeps the desire seen so far (same fight) and the hold goes on:
		-- no hold-end for it (game 271, t=3458: Invoker's drop-again printed hold-end why=done took=no, then took=yes).
		local same = hold ~= nil and hold.item == entry.forItem
		if not same then
			RoshanHoldEnd(bot, "done")
		end
		hold = {
			item = entry.forItem,
			entryAt = entry.at,
			since = same and hold.since or now,
			top = same and hold.top or 0,
			over = same and hold.over or "-",
			logged = same and hold.logged or false,
			loggedOver = same and hold.loggedOver or nil,
			logAt = same and hold.logAt or nil,
			active = same and hold.active or nil,
			endLogAt = same and hold.endLogAt or nil,
		}
		bot._roshHold = hold
	end
	holdOverModes = holdOverModes
		or {
			[BOT_MODE_ATTACK] = "attack",
			[BOT_MODE_PUSH_TOWER_TOP] = "push_top",
			[BOT_MODE_PUSH_TOWER_MID] = "push_mid",
			[BOT_MODE_PUSH_TOWER_BOT] = "push_bot",
		}
	local active = bot:GetActiveMode()
	local overName = holdOverModes[active]
	if overName ~= nil then
		local activeDesire = bot:GetActiveModeDesire() or 0
		if activeDesire > hold.top then
			hold.top, hold.over = activeDesire, overName
		end
	end
	-- Something to pick up within DROP_RANGE: the Roshan item, or an item the bot put down for it.
	local nearDist = math.huge
	local onGround = GetDroppedItemList() or {}
	for _, drop in pairs(onGround) do
		if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() and drop.item:GetName() == entry.forItem then
			nearDist = math.min(nearDist, GetUnitToLocationDistance(bot, drop.location))
		end
	end
	-- The Roshan item still lies somewhere: a hold that ends with nothing near is why=far, not done.
	local forItemDown = nearDist < math.huge
	for _, own in ipairs(bot._roshReturn) do
		if not own.restore then
			local found = Item.FindOwnGroundDrop(bot, own, onGround)
			if found ~= nil then
				nearDist = math.min(nearDist, GetUnitToLocationDistance(bot, found.location))
			end
		end
	end
	local near = nearDist <= RoshanDropRules.DROP_RANGE
	local retreat = bot._retreatFinalDesire
	local hp = (bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1)
	local desire, why = RoshanDropRules.PickupHold({
		since = now - entry.at,
		near = near,
		roshan = near and RoshanDangerWhy(bot, entry.location) or nil,
		hp = hp,
		retreating = active == BOT_MODE_RETREAT,
		retreatDesire = retreat ~= nil and now - (retreat.t or -999) <= 1 and retreat.d or nil,
		top = hold.top,
		normal = normal,
		base = ROSH_OVER_ITEM_MODE,
		onGround = forItemDown,
	})
	if desire == nil then
		RoshanHoldEnd(bot, why, nearDist)
		return nil
	end
	local resumed = not hold.active
	hold.active = true
	if
		desire > normal
		and (not hold.logged or hold.loggedOver ~= hold.over or resumed and now >= (hold.logAt or -99))
	then
		hold.logged, hold.loggedOver, hold.logAt = true, hold.over, now + HOLD_LOG_GAP
		RoshanRoomLog(
			bot,
			"hold",
			hold.item,
			string.format(
				" desire=%.2f over=%s:%.2f normal=%.2f since=%.1f dist=%.0f hp=%.2f enemies=%d",
				desire,
				hold.over,
				hold.top,
				normal,
				now - entry.at,
				nearDist,
				hp,
				#(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {})
			)
		)
	end
	return desire
end
function Item.RoshanDropDesire(bot, maxRange)
	local desire = RoshanDropDesireBase(bot, maxRange)
	local hold = RoshanPickupHold(bot, desire)
	if hold ~= nil and hold > desire then
		return hold
	end
	return desire
end
-- The bag is full (0-8) and the dropped item is to come back: leave the cheapest backpack item that costs less
-- on the ground instead (it is the real cost of the Aegis then). Returns "pick" (a slot is free), "wait" (a drop
-- order went out or is on its way) or "none" (full, and nothing cheaper to leave: no room can be made).
local function RoshanFetchRoom(bot, itemName)
	if CountEmptySlots(bot, 0, 8) > 0 then
		return "pick"
	end
	if DotaTime() < (bot._roshLeftAt or -99) + 1.5 then
		-- The last drop order is on its way.
		return "wait"
	end
	local cheapest, cheapestCost = nil, GetItemCost(itemName) or 0
	for _, spare in ipairs(RoshanRoomSpares(bot)) do
		if spare.cost < cheapestCost then
			cheapest, cheapestCost = spare.item, spare.cost
		end
	end
	if cheapest == nil then
		return "none"
	end
	RoshanRoomLog(bot, "left", cheapest:GetName(), string.format(" for=%s cost=%d", ItemShort(itemName), cheapestCost))
	bot._roshLeftAt = DotaTime()
	bot:Action_DropItem(cheapest, bot:GetLocation())
	return "wait"
end
local function RoshanRemember(bot, item, fields)
	local entry = { name = item:GetName(), at = DotaTime(), location = bot:GetLocation(), item = item }
	-- Copies of the name before the drop: "back in the bag" counts them (RoshanDropRules.BackInBag).
	entry.countBefore = Item.CountNameInBag(bot, entry.name)
	-- The main slot it leaves: a backpack item the engine moves into it is dropped next, not another main item
	-- (TryPickupRoshanDrop, drop-again why=refilled).
	local slot = bot:FindItemSlot(entry.name)
	if slot ~= nil and slot >= 0 and slot <= 5 then
		entry.slot = slot
	end
	for key, value in pairs(fields or {}) do
		entry[key] = value
	end
	bot._roshReturn = bot._roshReturn or {}
	table.insert(bot._roshReturn, entry)
	bot._roshDropAt = DotaTime()
	-- The hold starts with the drop: the next team-roam think sets it too late. Game 252 t=769: Lion put his lotus down
	-- at the fountain (`backpack-move`) and took the forecast TP in the same frame; it lay there for 421 s.
	RoshanHoldTp(bot, "room-drop")
	bot:Action_DropItem(item, bot:GetLocation())
end
-- A put-aside item seen out of the bag has left it (the drop landed): RoshanReturnTarget's picked-up why=gone versus
-- why=still-held, and the give-up line's left=.
local function RoshanNoteLeftBag(bot)
	for _, entry in ipairs(bot._roshReturn or {}) do
		if
			not entry.leftBag
			and not RoshanDropRules.BackInBag(entry.countBefore, Item.CountNameInBag(bot, entry.name))
		then
			entry.leftBag = true
		end
	end
end
-- Has the newest room drop been seen out of the bag (RoshanNoteLeftBag)? Also returns that entry.
local function RoshanLastDropLanded(bot)
	local last = nil
	for _, entry in ipairs(bot._roshReturn or {}) do
		if not entry.restore and (last == nil or entry.at >= last.at) then
			last = entry
		end
	end
	return last ~= nil and last.leftBag == true, last
end
-- The bot's work on a Cheese, Shard or Banner it claims: bot._roshTries[name] = { drops, first, at }. drops counts the
-- tries (RoshanDropRules.LoopGiveUp). The effect line, once one more copy is in the bag than at the claim:
-- [SHy-ROSH] room taken <item> kind= drops= after= claim= slot= (after: since the bot reached the item, claim: since
-- it claimed it).
local function RoshanClaimWork(bot, itemName)
	local now = DotaTime()
	bot._roshTries = bot._roshTries or {}
	local work = bot._roshTries[itemName]
	if work == nil then
		work = { drops = 0, first = now, at = now, count = Item.CountNameInBag(bot, itemName) }
		bot._roshTries[itemName] = work
	end
	work.at = now
	return work
end
local function RoshanTakenCheck(bot)
	local tries = bot._roshTries
	if tries == nil then
		return
	end
	local now = DotaTime()
	for name, work in pairs(tries) do
		if Item.CountNameInBag(bot, name) > work.count then
			RoshanRoomLog(
				bot,
				"taken",
				name,
				string.format(
					" kind=%s drops=%d after=%.0f claim=%.0f slot=%d",
					Item.RoshanClaimKind(name) or "-",
					work.drops,
					now - (work.atItem or work.first),
					now - work.first,
					bot:FindItemSlot(name)
				)
			)
			tries[name] = nil
		elseif now - work.at > RoshanDropRules.GIVE_UP_SECONDS then
			tries[name] = nil
		end
	end
	if next(tries) == nil then
		bot._roshTries = nil
	end
end
-- Before another room drop for a Cheese or Shard: after RoshanDropRules.DROP_TRIES that did not get it, give it up
-- (the claim passes on, RoshanGaveUp) and log what the bag looked like. True when given up.
local function RoshanLoopGiveUp(bot, itemName, putAside, slot, entry)
	local work = RoshanClaimWork(bot, itemName)
	if not RoshanDropRules.LoopGiveUp(work.drops) then
		return false
	end
	local now = DotaTime()
	bot._roshGiveUp = bot._roshGiveUp or {}
	bot._roshGiveUp[itemName] = now + RoshanDropRules.GIVE_UP_SECONDS
	bot._roshTries[itemName] = nil
	local backpackFree = 0
	for bagSlot = 6, 8 do
		if bot:GetItemInSlot(bagSlot) == nil then
			backpackFree = backpackFree + 1
		end
	end
	RoshanRoomLog(
		bot,
		"give-up",
		itemName,
		string.format(
			" why=loop tries=%d item=%s slot=%d left=%s mainFree=%d backpack-free=%d after=%.0f hp=%.2f",
			work.drops,
			ItemShort(putAside or "-"),
			slot or -1,
			entry ~= nil and (entry.leftBag and "yes" or "no") or "-",
			Item.GetEmptyNonBackpackInventoryAmount(bot),
			backpackFree,
			now - work.first,
			(bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1)
		)
	)
	return true
end
function Item.TryPickupRoshanDrop(bot)
	if bot == nil or not bot:IsAlive() then
		return false
	end
	-- Also from the item purchase Think (every mode): the result line doesn't wait for a team roam desire.
	AegisTakenCheck()
	RoshanTakenCheck(bot)
	RoshanNoteLeftBag(bot)
	if bot._roshReturn ~= nil and #bot._roshReturn > 0 and not RoshanReturnDanger(bot) then
		RoshanHoldTp(bot, "room-return")
	end
	local best, bestDist, bestRank = nil, math.huge, math.huge
	if DotaTime() >= (bot._roshNoRoomUntil or -1) then
		for _, drop in pairs(GetDroppedItemList() or {}) do
			if drop ~= nil and drop.item ~= nil and not drop.item:IsNull() then
				local name = drop.item:GetName()
				if
					Item.RoshanClaimKind(name) ~= nil
					and not RoshanGaveUp(bot, name)
					and Item.ShouldClaimRoshanDrop(bot, drop.location, name)
					-- No walk to it and no room drop for it next to a live Roshan (the Aegis is never asked).
					and not RoshanPitDanger(bot, drop.location, name, "claim")
				then
					local dist = GetUnitToLocationDistance(bot, drop.location)
					-- The Aegis first: a Cheese next to it would otherwise take the free slot. Then the item this bot put
					-- something down for: a Shard lying nearer would take the slot made for the Cheese.
					local rank = name == "item_aegis" and dist - 1e6
						or RoshanMadeRoomFor(bot, name) and dist - 1e5
						or dist
					if rank < bestRank then
						best, bestDist, bestRank = drop, dist, rank
					end
				end
			end
		end
	end
	if best == nil or bestDist > RoshanDropRange(best.item:GetName()) then
		-- Nothing left to claim: fetch what was dropped to make room.
		local back = RoshanReturnTarget(bot)
		-- No walk, pick-up or hold for it next to a live Roshan, and false so the Roshan mode's Think still fights: the
		-- item stays on the list until it times out into the remembered ones (RoshanKeepLost), fetched when safe.
		if RoshanReturnDanger(bot) then
			return false
		end
		if back == nil then
			if bot._roshReturn ~= nil then
				return true
			end
			-- The Aegis is gone: bring the item put aside for it back into a main slot.
			local slot, asideName = RoshanRestoreDue(bot)
			if slot ~= nil and bot:GetActiveMode() == BOT_MODE_TEAM_ROAM and RoshanDangerWhy(bot, nil) == nil then
				local item = bot:GetItemInSlot(slot)
				if item ~= nil then
					RoshanRoomLog(bot, "restore-drop", item:GetName(), string.format(" slot=%d", slot))
					-- Only this item's record ends here; another item put aside for the same Aegis waits its turn.
					bot._roshAside = RoshanDropRules.AsideRemove(bot._roshAside, asideName)
					RoshanRemember(bot, item, { restore = true })
					return true
				end
			end
			if bot:GetActiveMode() ~= BOT_MODE_TEAM_ROAM then
				-- The purchase Think runs in every mode: the scan for remembered pit items (seen gone -> rebuy) runs
				-- here too; the walks below only in team roam, whose desire asked for them.
				Item.RoshanLostTarget(bot)
				return false
			end
			-- A backpack item into a free main slot: put down here, picked up through the return list (move=true).
			local moveSlot = Item.BackpackMoveDue(bot)
			local moveItem = moveSlot ~= nil and bot:GetItemInSlot(moveSlot) or nil
			if moveItem ~= nil and RoshanDangerWhy(bot, nil) == nil then
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s backpack-move item=%s from=%d mainFree=%d",
						DotaTime(),
						HeroShort(bot),
						ItemShort(moveItem:GetName()),
						moveSlot,
						Item.GetEmptyNonBackpackInventoryAmount(bot)
					)
				)
				RoshanRemember(bot, moveItem, { restore = true, move = true })
				return true
			end
			-- A remembered pit item: walk back and pick it up.
			local lostDrop = DotaTime() - (bot._roshLostFetchAt or -99) <= 0.5 and Item.RoshanLostTarget(bot) or nil
			if lostDrop ~= nil and lostDrop.item ~= nil and not lostDrop.item:IsNull() then
				local entry = bot._roshLostEntry
				if entry ~= nil and entry.fetchSince == nil then
					entry.fetchSince = DotaTime()
				end
				if GetUnitToLocationDistance(bot, lostDrop.location) > 120 then
					bot:Action_MoveToLocation(lostDrop.location)
				else
					bot:Action_PickUpItem(lostDrop.item)
				end
				return true
			end
			return false
		end
		if GetUnitToLocationDistance(bot, back.location) > 120 then
			bot:Action_MoveToLocation(back.location)
		else
			local room = RoshanFetchRoom(bot, back.item:GetName())
			if room == "pick" then
				bot:Action_PickUpItem(back.item)
			elseif room == "none" then
				-- No room can be made (RoshanReturnTarget's plan normally ends it first): no pick-up order the engine
				-- refuses every think (game 128: 193 of them, "no room"), the entry ends now.
				for index = #(bot._roshReturn or {}), 1, -1 do
					local entry = bot._roshReturn[index]
					if entry.drop == back then
						RoshanReturnDone(bot, entry, false, "no-room")
						table.remove(bot._roshReturn, index)
					end
				end
				if bot._roshReturn ~= nil and #bot._roshReturn == 0 then
					bot._roshReturn = nil
				end
			end
		end
		return true
	end
	local bestName = best.item:GetName()
	local bestKind = Item.RoshanClaimKind(bestName) or "drop"
	if bestKind ~= "aegis" then
		-- The work on it, for the room taken line and the give-up count.
		local work = RoshanClaimWork(bot, bestName)
		if work.atItem == nil and bestDist <= RoshanDropRules.DROP_RANGE then
			work.atItem = DotaTime()
		end
	end
	local backpackFree = 0
	for slot = 6, 8 do
		if bot:GetItemInSlot(slot) == nil then
			backpackFree = backpackFree + 1
		end
	end
	-- 7.42: the Banner is used from the backpack, like Smoke of Deceit (game file: AllowedInBackpack 1 for
	-- item_roshans_banner, 0 for item_aegis; maintainer, 2026-11-20). With the main slots full it goes into a
	-- free backpack slot and nothing is dropped for it; with no slot at all it is left alone.
	local mainFull = Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0
	if mainFull and bestKind == "banner" and backpackFree == 0 then
		bot._roshNoRoomUntil = DotaTime() + 30
		RoshanRoomLog(bot, "skip", best.item:GetName(), " why=bag-full")
		return false
	end
	if mainFull and bestKind ~= "banner" then
		-- Bot swaps do not take effect (216 of 217 checked swaps did nothing; every one of 60 checked swaps from a
		-- main slot into an empty backpack slot was a `swap-noop`, games 032-070), so moving an item to the
		-- backpack never made room. Drop it at his feet instead, pick up the Roshan item into the freed main
		-- slot, then pick the dropped item back up (it goes to the backpack). Game 021, 32:48: nobody took the
		-- Aegis, the claimant's bag was full.
		-- Only at the item (game 084: Lina put her Null Talisman down 2s after the claim, on her way out).
		if bestDist > RoshanDropRules.DROP_RANGE then
			bot:Action_MoveToLocation(best.location)
			return true
		end
		local landed, lastDrop = RoshanLastDropLanded(bot)
		bot._roshDropCut = nil
		if DotaTime() < (bot._roshDropAt or -99) + ROSHAN_DROP_WAIT and not landed then
			-- The drop order is on its way: wait for the slot instead of dropping a second item. A drop already seen out
			-- of the bag with the main row full again (the engine moved a backpack item into the freed slot) goes on to
			-- the refill drop at once, not 3 s later (game 244, Techies t=3268-3275: one 3 s wait per step).
			-- Unless another mode's order replaced it (RoshanDropRules.DropOrderReplaced, headless game 305 t=3369): the
			-- wait issues no order, so the bot walked on; the same item goes down again now (drop-again why=still-held
			-- ... cut=moved:<distance>). Only while that item is still in a main slot, so the drop-again takes it, and only
			-- from a mode whose Think runs this (team roam, Roshan): from the purchase Think under attack mode the next
			-- attack order would replace it again and spend the tries (RoshanDropRules.DROP_TRIES).
			local active = bot:GetActiveMode()
			local lastSlot = (active == BOT_MODE_TEAM_ROAM or active == BOT_MODE_ROSHAN)
					and lastDrop ~= nil
					and bot:FindItemSlot(lastDrop.name)
				or -1
			local moved = lastSlot >= 0
					and lastSlot <= 5
					and lastDrop.location ~= nil
					and GetUnitToLocationDistance(bot, lastDrop.location)
				or nil
			if not RoshanDropRules.DropOrderReplaced(moved) then
				return true
			end
			bot._roshDropCut = moved
		end
		-- Not while retreating: it would leave with its item on the ground (game 084, Lina). The Aegis claim passes
		-- on to an ally who can stay (RoshanDropRules.AegisClaimer, why=handover).
		if bot:GetActiveMode() == BOT_MODE_RETREAT then
			if DotaTime() >= (bot._roshRetreatSkipLogAt or -99) then
				bot._roshRetreatSkipLogAt = DotaTime() + 10
				RoshanRoomLog(bot, "skip", best.item:GetName(), " why=retreat")
			end
			return false
		end
		-- An item already put down for it that is still in a main slot: the drop order didn't go through (game 084,
		-- 50:27: Weaver dropped a Wraith Band and, 3s later, a Magic Wand for one Aegis). The same item goes down
		-- again instead of a second one. An Aegis aside is retried past the usual return window while the claim is
		-- still open (match 9142687804: clearing the entry early left no drop-again).
		local newestAside = RoshanDropRules.AsideNewest(bot._roshAside)
		for _, entry in ipairs(bot._roshReturn or {}) do
			local awaitingAegis = entry.forAegis
				and not entry.restore
				and not Item.HasItem(bot, "item_aegis")
				and not (newestAside ~= nil and newestAside.hadAegis)
			local slot = not entry.restore
					and (DotaTime() - entry.at <= ROSHAN_RETURN_SECONDS or awaitingAegis)
					and bot:FindItemSlot(entry.name)
				or -1
			if slot >= 0 and slot <= 5 then
				-- A Cheese or Shard gets RoshanDropRules.DROP_TRIES room drops, then the claim passes on.
				if bestKind == "consumable" and not entry.forAegis then
					if RoshanLoopGiveUp(bot, bestName, entry.name, slot, entry) then
						return false
					end
					local work = RoshanClaimWork(bot, bestName)
					work.drops = work.drops + 1
				end
				RoshanRoomLog(
					bot,
					"drop-again",
					entry.name,
					string.format(
						" slot=%d why=still-held item=%s%s",
						slot,
						ItemShort(entry.forItem or bestName),
						bot._roshDropCut ~= nil and string.format(" cut=moved:%.0f", bot._roshDropCut) or ""
					)
				)
				entry.at, entry.location = DotaTime(), bot:GetLocation()
				bot._roshDropAt = DotaTime()
				bot:Action_DropItem(bot:GetItemInSlot(slot), bot:GetLocation())
				return true
			end
		end
		-- Aside tracking survived without a return entry (or the entry was cleared): re-arm drop-again from _roshAside
		-- (each item put aside for this Aegis that is still in a main slot).
		if bestKind == "aegis" and bot._roshAside ~= nil and not Item.HasItem(bot, "item_aegis") then
			for _, aside in ipairs(bot._roshAside) do
				local asideSlot = not aside.hadAegis and bot:FindItemSlot(aside.name) or -1
				local asideItem = asideSlot >= 0 and asideSlot <= 5 and bot:GetItemInSlot(asideSlot) or nil
				if asideItem ~= nil then
					RoshanRoomLog(
						bot,
						"drop-again",
						asideItem:GetName(),
						string.format(" slot=%d why=still-held", asideSlot)
					)
					RoshanRemember(bot, asideItem, { forAegis = true, forItem = "item_aegis" })
					return true
				end
			end
		end
		-- The item went down but the main slot it left is full again: the engine moved a backpack item into it (game
		-- 100, 51:13-51:16: Dark Willow put her Tranquil Boots down for the Aegis, a backpack item took the slot, and
		-- 3s later she put her Blink down too). That item goes down instead of another main item, once per entry;
		-- it came from the backpack, so it goes back there. Every such drop takes a backpack item, so it can chain
		-- at most three times.
		for _, entry in ipairs(bot._roshReturn or {}) do
			local refill = not entry.restore
					and not entry.refilled
					and entry.slot ~= nil
					and DotaTime() - entry.at <= ROSHAN_RETURN_SECONDS
					and bot:FindItemSlot(entry.name) < 0
					and bot:GetItemInSlot(entry.slot)
				or nil
			local refillName = refill ~= nil and refill:GetName() or nil
			if
				refillName ~= nil
				and not RoshanDropRules.UNDROPPABLE[refillName]
				and not Item.IsCanNotSwitchItem(refillName)
				and refillName ~= "item_rapier"
			then
				entry.refilled = true
				RoshanRoomLog(
					bot,
					"drop-again",
					refillName,
					string.format(
						" slot=%d why=refilled first=%s item=%s",
						entry.slot,
						ItemShort(entry.name),
						ItemShort(entry.forItem or bestName)
					)
				)
				if entry.forAegis then
					bot._roshKeep = bot._roshKeep or {}
					bot._roshKeep[refillName] = DotaTime() + ROSH_KEEP_SECONDS
				end
				RoshanRemember(
					bot,
					refill,
					{ forAegis = entry.forAegis, refillOf = entry.name, forItem = entry.forItem }
				)
				return true
			end
		end
		local kind = bestKind
		local item = nil
		if kind == "aegis" then
			-- The cheapest item it can spare, a high-value one if it must (maintainer: even boots or Octarine).
			local aside = Item.AegisAsideItem(bot)
			item = aside ~= nil and bot:GetItemInSlot(aside.slot) or nil
		else
			local cheap = Item.GetMainInvLessValItemSlot(bot)
			item = cheap ~= nil and cheap >= 0 and bot:GetItemInSlot(cheap) or nil
		end
		if item == nil then
			return false
		end
		-- The dropped item comes back into the backpack. With no backpack slot it would stay on the ground:
		-- only the Aegis is worth that.
		if backpackFree == 0 and kind ~= "aegis" then
			-- No ally takes this Cheese / Shard (RoshanPassOrSelfRoom): leave the spare backpack item first, so the item
			-- put down for it has a slot to come back to. The spare is remembered like any item put down at the pit
			-- (fetched once a slot is free, bought again if gone). [SHy-ROSH] room left <spare> for= cost= why=self-room
			local selfRoomAt = bot._roshSelfRoom ~= nil and bot._roshSelfRoom[bestName] or nil
			local spare = kind == "consumable"
					and selfRoomAt ~= nil
					and DotaTime() - selfRoomAt <= 1
					and Item.RoshanSelfRoomSpare(bot)
				or nil
			if spare ~= nil then
				if DotaTime() < (bot._roshLeftAt or -99) + 1.5 then
					-- The last drop order is on its way.
					return true
				end
				RoshanRoomLog(
					bot,
					"left",
					spare.name,
					string.format(" for=%s cost=%d why=self-room", ItemShort(bestName), spare.cost or 0)
				)
				bot._roshLeftAt = DotaTime()
				RoshanKeepLost(bot, {
					name = spare.name,
					item = spare.item,
					location = bot:GetLocation(),
					countBefore = Item.CountNameInBag(bot, spare.name),
				}, "self-room")
				bot:Action_DropItem(spare.item, bot:GetLocation())
				return true
			end
			bot._roshNoRoomUntil = DotaTime() + 30
			RoshanRoomLog(bot, "skip", best.item:GetName(), " why=bag-full")
			return false
		end
		if kind == "consumable" then
			-- Live game 2026-12-24: the claim flipped after each drop and a new one followed 3 s later (4-36 times).
			if RoshanLoopGiveUp(bot, bestName, item:GetName(), bot:FindItemSlot(item:GetName()), nil) then
				return false
			end
			local work = RoshanClaimWork(bot, bestName)
			work.drops = work.drops + 1
		end
		RoshanRoomLog(
			bot,
			"dropped",
			item:GetName(),
			string.format(
				" for=%s cost=%d backpack-free=%d dist=%.0f hp=%.2f mode=%d",
				kind,
				GetItemCost(item:GetName()),
				backpackFree,
				bestDist,
				(bot:GetHealth() or 0) / math.max(1, bot:GetMaxHealth() or 1),
				bot:GetActiveMode() or -1
			)
				.. (kind == "consumable" and string.format(" tier=%d", RoshanDropTier(bot, kind, bestName)) or "")
				.. string.format(" item=%s", ItemShort(bestName))
		)
		if kind == "aegis" then
			-- Never sold while it waits for the Aegis to end (CDOTA_Bot_Script:ActionImmediate_SellItem in
			-- global_overrides.lua reads bot._roshKeep), then brought back into a main slot (RoshanRestoreDue).
			bot._roshKeep = bot._roshKeep or {}
			bot._roshKeep[item:GetName()] = DotaTime() + ROSH_KEEP_SECONDS
			-- One record per item (RoshanDropRules.AsideAdd): a second item put down for the same Aegis keeps the first.
			bot._roshAside = RoshanDropRules.AsideAdd(bot._roshAside, item:GetName(), DotaTime())
		end
		RoshanRemember(bot, item, { forAegis = kind == "aegis", forItem = bestName })
		return true
	end
	if bestDist > 120 then
		bot:Action_MoveToLocation(best.location)
	else
		bot:Action_PickUpItem(best.item)
	end
	return true
end
-- The low-mana Clarity rule (#15, bots/lib/systems/mana_rules.lua): the real mana pool, and only for a hero with a
-- trained ability that costs mana (Huskar bought ten Clarities in game 101).
local ManaRules = nil
function Item.WantsLowManaClarity(bot)
	ManaRules = ManaRules or require(GetScriptDirectory() .. "/lib/systems/mana_rules")
	return ManaRules.LowManaClarity(bot)
end
-- The Lone Druid -> bear item hand-off (#341, bots/lib/systems/ld_handoff.lua), loaded on first use: the root
-- scripts reach it through Item / Fu.Item without a new chunk local.
local LdHandoffModule = nil
function Item.LdHandoff()
	LdHandoffModule = LdHandoffModule or require(GetScriptDirectory() .. "/lib/systems/ld_handoff")
	return LdHandoffModule
end
return Item
