-- Enemy heroes that heal or regenerate a lot: a mid Invoker's Spirit Vessel (-70% restoration) is worth its 2725 gold
-- against them (PR #593 round 4; maintainer, 2026-12-27). Unit name -> the ability that counts.
--
-- Rule: at max level, with no talent, Shard or Scepter, the ability restores at least 300 HP per cast (summed over the
-- heroes it can reach), or at least 30 HP per second while it runs, to the hero or allied heroes; or it is the hero's
-- always-on lifesteal (Lifestealer's Feast); or it passes the hero's own heals on to an ally (Io's Tether). Values
-- from the game files of 2026-12-11 (scripts/npc/heroes/npc_dota_hero_<name>.txt, AbilityValues); Spirit Vessel from
-- scripts/npc/items.txt (restoration_reduction_enemy 70, ItemCost 2725).
--
-- Not on the list:
--   * Keeper of the Light: Spirit Form illuminate_heal 60. Snapfire: Firesnap Cookie target_heal 0.
--   * Terrorblade: Demon Zeal hp_regen 20. Death Prophet: Exorcism / Witchcraft heal a share of damage (25% / 50%).
--   * Mars: Dauntless health_regen_per_enemy 50: the unit (flat or a percent) is not clear from the file; unverified.
--   * Visage: Stone Form hp_regen 150 heals the Familiars, not the hero.
--   * Heroes whose sustain is attack lifesteal on a timer or a proc (Troll Warlord Battle Trance 80%, Broodmother
--     Insatiable Hunger 100%, Monkey King Jingu Mastery 80%, Chaos Knight Chaos Strike 60%, Kez Raptor Dance 100%):
--     the maintainer asked for healing and regeneration heroes.
--   * Morphling: no heal or regen value in his abilities.
return {
	-- Mist Coil damage_heal 95 170 245 320.
	npc_dota_hero_abaddon = "abaddon_death_coil",
	-- Chemical Rage bonus_health_regen 50 85 120 (per second, 30 s).
	npc_dota_hero_alchemist = "alchemist_chemical_rage",
	-- Hand of God heal_amount 200 300 400, then heal_per_second 20 30 40, every allied hero.
	npc_dota_hero_chen = "chen_hand_of_god",
	-- Solar Guardian base_heal 45 70 95 every pulse_interval 0.5 s in radius 500.
	npc_dota_hero_dawnbreaker = "dawnbreaker_solar_guardian",
	-- Shadow Wave damage 85 105 125 145 on max_targets 3 4 5 6 (plus Dazzle); the file has no separate heal key, so
	-- the heal equal to damage is unverified.
	npc_dota_hero_dazzle = "dazzle_shadow_wave",
	-- Nature's Attendants heal 4 8 12 16 every heal_interval 0.5 s, wisp_count 9, heal_duration 7-13 s.
	npc_dota_hero_enchantress = "enchantress_natures_attendants",
	-- Berserker's Blood maximum_health_regen 25 40 55 70.
	npc_dota_hero_huskar = "huskar_berserkers_blood",
	-- Healing Ward healing_ward_heal_amount 2 3 4 5 (% max HP per second) in radius 400.
	npc_dota_hero_juggernaut = "juggernaut_healing_ward",
	-- Press the Attack hp_regen 24 36 48 60 for duration 5.
	npc_dota_hero_legion_commander = "legion_commander_press_the_attack",
	-- Feast hp_leech_percent 1.45 2.05 2.65 3.25 (% of the target's HP, every attack); Open Wounds heal_percent 50.
	npc_dota_hero_life_stealer = "life_stealer_feast",
	-- Death Pulse heal 70 90 110 130 on every allied hero in area_of_effect 500, cooldown 5 at max level; Sadist
	-- regen 3.3 (x hero_multiplier 4 for a hero kill) for regen_duration 8.
	npc_dota_hero_necrolyte = "necrolyte_death_pulse",
	-- Purification heal 90 160 230 300.
	npc_dota_hero_omniknight = "omniknight_purification",
	-- Purifying Flames heal_per_second 15 25 35 45, total_heal_tooltip 150 250 350 450.
	npc_dota_hero_oracle = "oracle_purifying_flames",
	-- Sun Ray base_heal 7 10 13 16 plus hp_perc_heal 0.4-1.6 (% max HP), tick_interval 0.2 (per tick or per second:
	-- unverified).
	npc_dota_hero_phoenix = "phoenix_sun_ray",
	-- Life Drain life_drain 150 250 350 per second, onto Pugna.
	npc_dota_hero_pugna = "pugna_life_drain",
	-- Shadow Dance bonus_regen 60 90 120.
	npc_dota_hero_slark = "slark_shadow_dance",
	-- Leech Seed flat_heal 15 25 35 45 plus leech_heal 10 15 20 25, healing_pulse_count 2, max_heal_units 5 in radius
	-- 650 (flat heal alone, summed: 45 x 2 x 5 = 450; how leech_heal adds is unverified). Living Armor heal_per_second
	-- 13 for duration 12.
	npc_dota_hero_treant = "treant_leech_seed",
	-- Soul Rip damage_per_unit 14 26 38 50 for max_units 10 (the same amount as a heal on an ally: unverified).
	npc_dota_hero_undying = "undying_soul_rip",
	-- Shadow Word damage 15 25 35 45 for duration 10, tick_interval 0.5 (the same value as a heal on an ally, and per
	-- second or per tick: unverified; at least 450 either way).
	npc_dota_hero_warlock = "warlock_shadow_word",
	-- Cold Embrace heal_additive 32 40 48 56 plus heal_percentage 1.5-4.5% max HP per second for duration 4.
	npc_dota_hero_winter_wyvern = "winter_wyvern_cold_embrace",
	-- Tether passes tether_heal_amp 55 75 95 115 (%) of every heal Io gets to the tethered ally.
	npc_dota_hero_wisp = "wisp_tether",
	-- Voodoo Restoration heal 20 30 40 50, heal_interval 0.33, to every allied hero in radius 650 (heal per interval or
	-- per second: unverified; 50 per second at least).
	npc_dota_hero_witch_doctor = "witch_doctor_voodoo_restoration",
}
