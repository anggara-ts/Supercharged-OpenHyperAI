-- Long-range area spells a bot may cast from behind its own tower while it holds against a pushing group (#380;
-- the rule is bots/lib/systems/hold_poke_rules.lua, the game side bots/lib/systems/hold_poke.lua).
--
-- Source: the installed game files, scripts/npc/heroes/npc_dota_hero_<name>.txt in "dota 2 beta/game/dota/
-- pak01_dir.vpk" (7.42, file dated 2026-12-05, read 2026-12-07): each hero's AbilityDefinitions block. The numbers
-- in the comments are AbilityCastRange (top level or in AbilityValues) and the AbilityValues named by the keys below,
-- at max level. At run time every number is read from the ability (GetCastRange / GetSpecialValueInt), so a talent or
-- an item that changes it counts; the comments only explain why the spell is in the list.
--
-- In the list: area damage (or an area root / stun that also damages), cast at a point without moving the hero, and
-- reaching heroes that stand at our tower from about 700 behind it: cast range + radius, or the travel of a line,
-- of about 900 or more.
--
-- Fields:
--   aim      "circle"      an area around the aim point (radius = the special value `radius`)
--            "line"        a wave from the hero toward the aim point that travels `travel` (or the cast range when
--                          `travel` is nil) whatever the aim point
--            "point-line"  a path from the hero to the aim point only (the game file has no travel key; heroes past
--                          the aim point are not counted, so the count is never too high)
--   radius   special-value key of a circle's radius
--   width    special-value key of a line's half width at the hero; `widthEnd` at the far end (nil: the same)
--   half     the width keys are named "...width": unverified whether the engine reads them as a radius or as a full
--            width, so half the value is counted (the safe read; a hero at the edge may be hit but not counted)
--   travel   special-value key of a line's travel distance (nil: the cast range)
--   ult      an ultimate (AbilityType ABILITY_TYPE_ULTIMATE): needs 3 heroes in reach, or the tower under 25%
--   channel  channelled (AbilityBehavior DOTA_ABILITY_BEHAVIOR_CHANNELLED): released when an enemy hero comes close
--   release  the sub-ability that ends the channel early (nil: the channel is stopped)
--   zone     special-value key of how long the area stays: no second cast on the same spot while it stands
--   speed    special-value key of a channelled line's wave speed: its result is read after the channel plus the
--            wave's travel (travel / speed; #381, game 121)
--   delay    special-value key of the seconds between the cast point and the hit, for a spell that hits later than the
--            usual 2 s read of the result (#381, game 253: Blood Rite lands 2.9 s after the order and always read
--            hit=0)
--
-- Checked and left out (game file numbers):
--   keeper_of_the_light_blinding_light  725 + 500: in reach, but its knockback throws the group out of Illuminate's
--                                       path, and #378 / #379 are still collecting Keeper's group evidence
--   puck_illusory_orb, grimstroke_dark_artistry  1950 / 1400: bot casts curve (docs/BOT_API_RUNTIME.md, no alt-cast)
--   lion_impale        650 (+ length_buffer 275): the aim point must be within 650; a hero 900 away is only on the tail
--   nyx_assassin_impale 750, dragon_knight_breathe_fire 750, venomancer_venomous_gale 800, snapfire_scatterblast 800:
--                      travel under 900
--   arc_warden_spark_wraith, zuus_lightning_bolt, mirana_arrow, pudge_meat_hook, hoodwink_sharpshooter,
--   spectre_spectral_dagger: one target, or the first hero hit
--   earth_spirit_rolling_boulder, shredder_timber_chain, phoenix_icarus_dive, primal_beast_onslaught,
--   magnataur_skewer, void_spirit_astral_step, morphling_waveform, sandking_burrowstrike, ember_spirit_sleight_of_fist,
--   ember_spirit_fire_remnant, dawnbreaker_celestial_hammer: they move the hero
--   pugna_nether_ward, witch_doctor_death_ward, undying_tombstone, tinker_march_of_the_machines,
--   elder_titan_ancestral_spirit, weaver_the_swarm, techies_*: placed units or mines
--   tusk_ice_shards (blocks our own way), hoodwink_bushwhack (needs a tree), brewmaster_cinder_brew (damage only when
--   lit), skywrath_mage_mystic_flare (radius 170), shredder_chakram (must be pulled back), kunkka_ghostship (starts
--   behind Kunkka), gyrocopter_call_down (strikes 500 apart), dark_willow_terrorize (no damage),
--   ancient_apparition_ice_vortex / undying_decay / tiny_avalanche (little damage or a melee core's spell; can be
--   added after a game shows the rule works)
return {
	-- Maintainer's examples (#380) ---------------------------------------------------------------------------------
	keeper_of_the_light = {
		-- Cast range 1800, the wave travels range 1550 at speed 900 (1.7s) after the channel, radius 400, channel up to
		-- max_channel_time 3 (AbilityChannelTime 3); release with keeper_of_the_light_illuminate_end.
		{
			name = "keeper_of_the_light_illuminate",
			aim = "line",
			travel = "range",
			width = "radius",
			channel = true,
			release = "keeper_of_the_light_illuminate_end",
			speed = "speed",
		},
	},
	earthshaker = {
		-- AbilityCastRange 1600 (in AbilityValues), fissure_radius 225; no length key, so only to the aim point.
		{ name = "earthshaker_fissure", aim = "point-line", width = "fissure_radius" },
	},
	queenofpain = {
		-- Ultimate. Cast range 700, the wave travels distance 900, starting_aoe 100 to final_aoe 450. Reaches a hero
		-- about 900 away: from 700 behind the tower, only heroes at or behind the tower's own spot.
		{
			name = "queenofpain_sonic_wave",
			aim = "line",
			travel = "distance",
			width = "starting_aoe",
			widthEnd = "final_aoe",
			ult = true,
		},
	},
	dark_willow = {
		-- Cast range 1000-1300, placement_range 500: 8 brambles (placement_count) within 500 of the aim point, each
		-- roots and damages a hero that touches it (latch_range 90). Where they stand is not in the game data, so a hero
		-- counted inside the 500 area is not sure to be latched.
		{ name = "dark_willow_bramble_maze", aim = "circle", radius = "placement_range", zone = "placement_duration" },
	},
	sniper = {
		-- Cast range 1800, radius 400-475, duration 10, 3 charges (AbilityCharges) and no cooldown: the zone key keeps
		-- the charges from going onto one spot.
		{ name = "sniper_shrapnel", aim = "circle", radius = "radius", zone = "duration" },
	},
	death_prophet = {
		-- Cast range 900, travels range 900, start_radius 110 to end_radius 300.
		{
			name = "death_prophet_carrion_swarm",
			aim = "line",
			travel = "range",
			width = "start_radius",
			widthEnd = "end_radius",
		},
	},
	-- Other heroes that qualify ------------------------------------------------------------------------------------
	lina = {
		-- Cast range 1075, travels dragon_slave_distance 1075, dragon_slave_width_initial 275 to _end 200.
		{
			name = "lina_dragon_slave",
			aim = "line",
			travel = "dragon_slave_distance",
			width = "dragon_slave_width_initial",
			widthEnd = "dragon_slave_width_end",
			half = true,
		},
		-- AbilityCastRange 700, light_strike_array_aoe 250 (950), stun after 0.5.
		{ name = "lina_light_strike_array", aim = "circle", radius = "light_strike_array_aoe" },
	},
	magnataur = {
		-- AbilityCastRange 1200, shock_width 200.
		{ name = "magnataur_shockwave", aim = "point-line", width = "shock_width", half = true },
	},
	vengefulspirit = {
		-- Cast range 1400, wave_width 325.
		{ name = "vengefulspirit_wave_of_terror", aim = "point-line", width = "wave_width", half = true },
	},
	jakiro = {
		-- AbilityCastRange 850, start_radius 150 to end_radius 275 (1125).
		{ name = "jakiro_dual_breath", aim = "point-line", width = "start_radius", widthEnd = "end_radius" },
		-- Cast range 1100, path_radius 150, stun.
		{ name = "jakiro_ice_path", aim = "point-line", width = "path_radius" },
		-- Ultimate. AbilityCastRange 1400, path_width 500, burns for duration 10.
		{
			name = "jakiro_macropyre",
			aim = "point-line",
			width = "path_width",
			half = true,
			ult = true,
			zone = "duration",
		},
	},
	shadow_demon = {
		-- Cast range 1500, radius 200.
		{ name = "shadow_demon_shadow_poison", aim = "point-line", width = "radius" },
	},
	beastmaster = {
		-- Cast range 1500, range 1500, radius 175 (the axes fly to the aim point and back).
		{ name = "beastmaster_wild_axes", aim = "point-line", width = "radius" },
	},
	windrunner = {
		-- Cast range 3000, travels arrow_range 3000 at arrow_speed 3000 (1s), arrow_width 125, channel 1.0 (stopping it
		-- early fires the arrow).
		{
			name = "windrunner_powershot",
			aim = "line",
			travel = "arrow_range",
			width = "arrow_width",
			half = true,
			channel = true,
			speed = "arrow_speed",
		},
	},
	kunkka = {
		-- Cast range 1300, radius 250, erupts after delay 1.6.
		{ name = "kunkka_torrent", aim = "circle", radius = "radius", delay = "delay" },
	},
	bloodseeker = {
		-- Cast range 1500, radius 600, lands after delay 2.6.
		{ name = "bloodseeker_blood_bath", aim = "circle", radius = "radius", delay = "delay" },
	},
	crystal_maiden = {
		-- AbilityCastRange 700, radius 425 (1125).
		{ name = "crystal_maiden_crystal_nova", aim = "circle", radius = "radius" },
	},
	viper = {
		-- Cast range 900, radius 400, lasts duration 8.
		{ name = "viper_nethertoxin", aim = "circle", radius = "radius", zone = "duration" },
	},
	pugna = {
		-- Cast range 600, radius 400 (1000).
		{ name = "pugna_nether_blast", aim = "circle", radius = "radius" },
	},
	batrider = {
		-- Cast range 1300, explosion_radius 400.
		{ name = "batrider_flamebreak", aim = "circle", radius = "explosion_radius" },
	},
	abyssal_underlord = {
		-- Cast range 675, radius 425 (1100), waves for wave_duration 7.
		{ name = "abyssal_underlord_firestorm", aim = "circle", radius = "radius", zone = "wave_duration" },
	},
	silencer = {
		-- Cast range 850, radius 350 (1200).
		{ name = "silencer_curse_of_the_silent", aim = "circle", radius = "radius" },
	},
	enigma = {
		-- Cast range 700, radius 600 (1300), lasts duration 12.
		{ name = "enigma_midnight_pulse", aim = "circle", radius = "radius", zone = "duration" },
	},
	alchemist = {
		-- Cast range 900, radius 350-500, lasts duration 15.
		{ name = "alchemist_acid_spray", aim = "circle", radius = "radius", zone = "duration" },
	},
	warlock = {
		-- Cast range 800, aoe 575-650, channel 10-16.
		{ name = "warlock_upheaval", aim = "circle", radius = "aoe", channel = true },
	},
	disruptor = {
		-- Ultimate. Cast range 800, radius 550 (1350).
		{ name = "disruptor_static_storm", aim = "circle", radius = "radius", ult = true },
	},
	obsidian_destroyer = {
		-- Ultimate. Cast range 700, radius 500-550.
		{ name = "obsidian_destroyer_sanity_eclipse", aim = "circle", radius = "radius", ult = true },
	},
	elder_titan = {
		-- Ultimate. Cast range 2400, crack_width 315, splits after crack_time 2.7.
		{ name = "elder_titan_earth_splitter", aim = "point-line", width = "crack_width", half = true, ult = true },
	},
}
