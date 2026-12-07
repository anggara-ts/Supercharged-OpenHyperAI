-- Defender value (#388): spells that make a hero the better pick to answer a defence, read live by
-- bots/lib/systems/defend_forecast.lua (DefendForecast.BotValue: learned, off cooldown, mana for it). The value is
-- only a tie-break on arrival time (DefendForecastRules.ValuePick): a hero with it goes instead of the nearest one when
-- it arrives within a few seconds of that one. It does not change what the hero casts (its hero file decides that).
--
-- Keyed by the hero's short name (npc_dota_hero_ cut off). Fields:
--   name   the ability
--   kind   "clear"    area damage that kills or nearly kills a lane wave (a creep-only wave: one clearer instead of
--                     two right-clickers)
--          "disable"  an area stun / root / taunt / sleep (a forecast or a rim with enemy heroes)
--          "both"     area damage with an area stun
--
-- Source for every value: the Valve datafeed, https://www.dota2.com/datafeed/herodata?language=english&hero_id=N
-- (read 2026-12-07, patch 7.42; N after each hero). dmg = the damage field (1 physical, 2 magical, 4 pure),
-- numbers at max level. Lane creep HP is not in the hero datafeed: "kills or nearly kills a wave" is a choice based on
-- the damage values, not a computed kill.
--
-- Checked and left out: venomancer_poison_nova (not in the 7.42 datafeed: Venomancer's abilities are
-- venomous_gale, snakebite, plague_ward, poison_sting, noxious_plague), earthshaker_echo_slam (damage per echo, no
-- disable; the bot keeps it for heroes), passives (Moon Glaive, Split Shot, Flak Cannon: always "ready", so they would
-- win every tie-break), heroes whose wave clear is a placed unit or a summon (Tinker's March, Plague Ward, Nature's
-- Prophet's treants).
-- stylua: ignore
return {
	-- 90: Illuminate, line, radius 400, range 1550, total_damage 500 (magical), channel up to 3s.
	keeper_of_the_light = { { name = "keeper_of_the_light_illuminate", kind = "clear" } },
	-- 35: Shrapnel, point, radius 475, 75 damage per second for 10s (magical), charges.
	sniper = { { name = "sniper_shrapnel", kind = "clear" } },
	-- 47: Nethertoxin, point, radius 400, 45-125 damage per second for 8s (magical).
	viper = { { name = "viper_nethertoxin", kind = "clear" } },
	-- 43: Crypt Swarm, line 900, radius 110-300, damage 325 (magical); Exorcism (ultimate), spirits in radius 700 for
	-- 40s, 68-74 per hit, also on buildings.
	death_prophet = {
		{ name = "death_prophet_carrion_swarm", kind = "clear" },
		{ name = "death_prophet_exorcism", kind = "clear" },
	},
	-- 25: Dragon Slave, line 1075, width 275-200, damage 245; Light Strike Array, radius 250, damage 215, stun 2.4s.
	lina = {
		{ name = "lina_dragon_slave", kind = "clear" },
		{ name = "lina_light_strike_array", kind = "both" },
	},
	-- 52: Split Earth, radius 210, damage 280, stun 1.7s; Diabolic Edict, radius 450, 30 pure per explosion for 8s;
	-- Pulse Nova (ultimate), radius 500, 180 per second.
	leshrac = {
		{ name = "leshrac_split_earth", kind = "both" },
		{ name = "leshrac_diabolic_edict", kind = "clear" },
		{ name = "leshrac_pulse_nova", kind = "clear" },
	},
	-- 64: Dual Breath, cone 850, radius 150-275, 80 burn per second for 5s; Ice Path, line 1100, radius 150, stun 2s;
	-- Macropyre (ultimate), line 1400, width 500, 180 per second for 10s.
	jakiro = {
		{ name = "jakiro_dual_breath", kind = "clear" },
		{ name = "jakiro_ice_path", kind = "disable" },
		{ name = "jakiro_macropyre", kind = "clear" },
	},
	-- 39: Scream of Pain, area_of_effect 600 around her, damage 345.
	queenofpain = { { name = "queenofpain_scream_of_pain", kind = "clear" } },
	-- 22: Arc Lightning, unit, jumps 11 times within radius 450, damage 180, cooldown 1.6.
	zuus = { { name = "zuus_arc_lightning", kind = "clear" } },
	-- 49: Breathe Fire, cone 750, radius 150-250, damage 320.
	dragon_knight = { { name = "dragon_knight_breathe_fire", kind = "clear" } },
	-- 5: Crystal Nova, point, radius 425, damage 260.
	crystal_maiden = { { name = "crystal_maiden_crystal_nova", kind = "clear" } },
	-- 27: Ether Shock, cone 600, radius 200-300, damage 320.
	shadow_shaman = { { name = "shadow_shaman_ether_shock", kind = "clear" } },
	-- 21: Powershot, line 3000, width 125, damage 470 (less per unit hit: damage_reduction 15%).
	windrunner = { { name = "windrunner_powershot", kind = "clear" } },
	-- 106: Flame Guard, radius 500 around him, 50 per second for 18s.
	ember_spirit = { { name = "ember_spirit_flame_guard", kind = "clear" } },
	-- 15: Plasma Field, radius 700 around him, 50-185 out and back.
	razor = { { name = "razor_plasma_field", kind = "clear" } },
	-- 45: Nether Blast, point, radius 400, damage 320 (65% to buildings), cooldown 5.
	pugna = { { name = "pugna_nether_blast", kind = "clear" } },
	-- 78: Thunder Clap, radius 400 around him, damage 320.
	brewmaster = { { name = "brewmaster_thunder_clap", kind = "clear" } },
	-- 96: Hoof Stomp, radius 325 around him, damage 280, stun 2.2s.
	centaur = { { name = "centaur_hoof_stomp", kind = "both" } },
	-- 70: Earthshock, radius 385 after a 250 hop, damage 260.
	ursa = { { name = "ursa_earthshock", kind = "clear" } },
	-- 97: Shockwave, line 1200, width 200, damage 300; Reverse Polarity (ultimate), radius 430, stun 3.5s, damage 300.
	magnataur = {
		{ name = "magnataur_shockwave", kind = "clear" },
		{ name = "magnataur_reverse_polarity", kind = "disable" },
	},
	-- 16: Epicenter (ultimate), radius 450 and up, 80 per pulse for 6s.
	sand_king = { { name = "sandking_epicenter", kind = "clear" } },
	-- 29: Anchor Smash, attack range + 225 around him, +200 attack damage (physical), cooldown 4; Ravage (ultimate),
	-- radius 1250, damage 455, stun 2.4s.
	tidehunter = {
		{ name = "tidehunter_anchor_smash", kind = "clear" },
		{ name = "tidehunter_ravage", kind = "disable" },
	},
	-- 7: Fissure, line 1600, radius 225, damage 280, stun 1.6s.
	earthshaker = { { name = "earthshaker_fissure", kind = "both" } },
	-- 36: Death Pulse, area_of_effect 500 around him, damage 280.
	necrolyte = { { name = "necrolyte_death_pulse", kind = "clear" } },
	-- 37: Chaotic Offering (ultimate), aoe 600, stun 0.8s, and a golem.
	warlock = { { name = "warlock_rain_of_chaos", kind = "disable" } },
	-- 33: Midnight Pulse, radius 600, 20 + 10% of current HP per second for 12s; Black Hole (ultimate), radius 420,
	-- 4s, no move / attack / cast.
	enigma = {
		{ name = "enigma_midnight_pulse", kind = "clear" },
		{ name = "enigma_black_hole", kind = "disable" },
	},
	-- 41: Chronosphere (ultimate), radius 500, 4.75s.
	faceless_void = { { name = "faceless_void_chronosphere", kind = "disable" } },
	-- 18: Storm Hammer, unit, bolt_aoe 310, damage 320, stun 1.75s.
	sven = { { name = "sven_storm_bolt", kind = "both" } },
	-- 28: Slithereen Crush, radius 325 around him, damage 300, stun 0.8s.
	slardar = { { name = "slardar_slithereen_crush", kind = "both" } },
	-- 26: Earth Spike, line 650 (+275), width 140, damage 300, stun 2.2s.
	lion = { { name = "lion_impale", kind = "both" } },
	-- 88: Impale, line 750, width 140, damage 280, stun 2s.
	nyx_assassin = { { name = "nyx_assassin_impale", kind = "both" } },
	-- 23: Torrent, point 1300, radius 250, damage 320, stun 1.4s.
	kunkka = { { name = "kunkka_torrent", kind = "both" } },
	-- 83: Overgrowth (ultimate), radius 800 around him, 5s root and disarm.
	treant = { { name = "treant_overgrowth", kind = "disable" } },
	-- 55: Vacuum, point, radius 550, damage 250, pulls them together.
	dark_seer = { { name = "dark_seer_vacuum", kind = "disable" } },
	-- 13: Dream Coil (ultimate), radius 375, heroes only, stun 2.5s when the coil breaks.
	puck = { { name = "puck_dream_coil", kind = "disable" } },
	-- 103: Echo Stomp, radius 475, damage 200 (physical), sleep 4.4s.
	elder_titan = { { name = "elder_titan_echo_stomp", kind = "both" } },
	-- 2: Berserker's Call, radius 315 around him, taunt 3s.
	axe = { { name = "axe_berserkers_call", kind = "disable" } },
	-- 112: Winter's Curse (ultimate), unit, radius 525, up to 6s.
	winter_wyvern = { { name = "winter_wyvern_winters_curse", kind = "disable" } },
	-- 104: Overwhelming Odds, radius 600 around her, damage 130 + 20 per unit.
	legion_commander = { { name = "legion_commander_overwhelming_odds", kind = "clear" } },
	-- 99: Quill Spray, radius 700 around him, 85 + 30 per stack (physical), cooldown 3.
	bristleback = { { name = "bristleback_quill_spray", kind = "clear" } },
	-- 9: Starstorm, radius 675 around her, damage 300.
	mirana = { { name = "mirana_starfall", kind = "clear" } },
	-- 19: Avalanche, point, radius 370, damage 360, stuns 0.3s per tick.
	tiny = { { name = "tiny_avalanche", kind = "both" } },
	-- 8: Blade Fury, radius 260 around him, 175 per second for 5s.
	juggernaut = { { name = "juggernaut_blade_fury", kind = "clear" } },
}
