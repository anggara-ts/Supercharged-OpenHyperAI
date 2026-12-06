-- "Last will" spells (#48): what a bot casts when it will die in a moment (bots/lib/systems/last_will.lua). Keyed by
-- the hero's short name (npc_dota_hero_ cut off). Each hero's list is tried in order, every save before any disable
-- (LastWillRules.Pick). The maintainer left the scope open; this is "saves and disables first, no plain nukes".
--
-- Fields:
--   name    the ability
--   kind    "save" (keeps the bot alive) or "disable" (stops the attacker)
--   cast    "none" (no target), "self" (unit target on the bot), "unit" (the attacker), "point" (the attacker's
--           spot), "aoe" (no target, the attacker within `radius`), "escape" (a point away from the enemies, toward
--           our fountain, at the spell's range; `rangeKey` names the special value when the cast range reads 0)
--   delay   seconds from the order until it works: the cast point, plus a transform time where the data has one
--   speed   projectile speed: the flight time to the attacker is added to `delay`
--   vs      "physical" (only while an enemy hero right-clicks the bot, or an unseen hero hits it), "magic" (only
--           while none does), nil (any damage)
--   at      "self": a point spell aimed at the bot itself, the attacker within `radius` (Blinding Light)
--   pierces true when the datafeed says it pierces debuff immunity (immunity 3); otherwise a magic-immune target is
--           skipped
--   buff    a save's modifier on the bot: the result line is judged 1s after it ends (LastWillRules.Verdict). The
--           names are the ones the hero files already read (not in the datafeed); Ghost Shroud's is the repo's
--           modifier_necrolyte_sadist_active (unverified for 7.42). A save without one (escapes, Time Lapse,
--           Martyr: name unknown) is judged 4s after the cast; so is a buff never seen on the bot (buffSecs=unseen:
--           a wrong name, or a cast that did not go off, e.g. the caster was stunned in the cast point).
--
-- Source for every value: the Valve datafeed, https://www.dota2.com/datafeed/herodata?language=english&hero_id=N
-- (read 2026-12-06, patch 7.42; N after each hero). target = target team / type, imm = the immunity field
-- (3 pierces debuff immunity, 4 does not; 1 and 2 are not documented: "unverified", treated as not piercing), cp =
-- cast point. A self-cast unit spell has target team friendly and target flags 0 (no "not self" flag).
-- stylua: ignore
return {
	-- 102: Borrowed Time, no target, cp 0, strong dispel, damage heals instead. It also turns itself on under 400 HP
	-- (hp_threshold); a manual cast covers a burst that starts above that.
	abaddon = {
		{ name = "abaddon_borrowed_time", kind = "save", cast = "none", delay = 0, buff = "modifier_abaddon_borrowed_time" },
	},
	-- 1: Blink, point, cp 0.4, range 875-1100; "can be used to dodge incoming projectiles".
	antimage = {
		{ name = "antimage_blink", kind = "save", cast = "escape", delay = 0.4 },
	},
	-- 3: Nightmare, unit (enemy or ally hero), imm 2 (unverified: treated as not piercing), cp 0.4, range 550-700;
	-- sleep, the target is invulnerable for its first second.
	bane = {
		{ name = "bane_nightmare", kind = "disable", cast = "unit", delay = 0.4 },
	},
	-- 38: Primal Roar, unit enemy, imm 3 (pierces), cp 0.5, range 600, stun 3-4s.
	beastmaster = {
		{ name = "beastmaster_primal_roar", kind = "disable", cast = "unit", delay = 0.5, pierces = true },
	},
	-- 81: Chaos Bolt, unit enemy, imm 4, cp 0.4, range 600, speed 900, stun 1.25-3.25s.
	chaos_knight = {
		{ name = "chaos_knight_chaos_bolt", kind = "disable", cast = "unit", delay = 0.4, speed = 900 },
	},
	-- 5: Frostbite, unit enemy, imm 4, cp 0.3, range 600: "prohibiting movement and attack" for 1.5-3s.
	crystal_maiden = {
		{ name = "crystal_maiden_frostbite", kind = "disable", cast = "unit", delay = 0.3 },
	},
	-- 50: Shallow Grave, unit ally (self), imm 1 (n/a, self), cp 0.3, range 900: "cannot die" for 4-5.5s.
	dazzle = {
		{ name = "dazzle_shallow_grave", kind = "save", cast = "self", delay = 0.3, buff = "modifier_dazzle_shallow_grave" },
	},
	-- 43: Silence, point, imm 4, cp 0.2, range 900, radius 450, projectile 1750: no spells for 3.5-5s (items still work).
	death_prophet = {
		{ name = "death_prophet_silence", kind = "disable", cast = "point", delay = 0.2, speed = 1750, vs = "magic" },
	},
	-- 49: Dragon Tail, unit enemy, imm 4, cp 0, range 150 (more in dragon form: the live cast range is read), stun
	-- 1.8-2.4s; the dragon form's projectile flies at 1600.
	dragon_knight = {
		{ name = "dragon_knight_dragon_tail", kind = "disable", cast = "unit", delay = 0, speed = 1600 },
	},
	-- 41: Time Walk, point, cp 0.3, range 650-800 (special value "range"): "backtracking any damage taken the last 2
	-- seconds", invulnerable while walking.
	faceless_void = {
		{ name = "faceless_void_time_walk", kind = "save", cast = "escape", delay = 0.3, rangeKey = "range" },
	},
	-- 8: Blade Fury, no target, cp 0: debuff immune with 80% magic resistance for 5s. No help against attacks.
	juggernaut = {
		{ name = "juggernaut_blade_fury", kind = "save", cast = "none", delay = 0, vs = "magic", buff = "modifier_juggernaut_blade_fury" },
	},
	-- 90: Blinding Light, point, imm 4, cp 0.3, range 500-725, radius 425-500: "knocking back units to the edge of the
	-- area" and 45% miss for 4s. Cast on the bot itself (range 0 is within any cast range), so a right-clicker within
	-- 425 is pushed to the edge, away from it; centred on him the push direction is unverified.
	keeper_of_the_light = {
		{ name = "keeper_of_the_light_blinding_light", kind = "disable", cast = "point", at = "self", radius = 425, delay = 0.3, vs = "physical" },
	},
	-- 54: Rage, no target, cp 0: debuff immune with 80% magic resistance for 3-6s. No help against attacks.
	life_stealer = {
		{ name = "life_stealer_rage", kind = "save", cast = "none", delay = 0, vs = "magic", buff = "modifier_life_stealer_rage" },
	},
	-- 26: Hex, unit enemy, imm 4, cp 0, range 575-650, 2-3.2s.
	lion = {
		{ name = "lion_voodoo", kind = "disable", cast = "unit", delay = 0 },
	},
	-- 138: Pierce the Veil, no target, cp 0, transform 0.35s, ethereal for 8s (Spectral Slug's text: ethereal is
	-- "immune to physical damage"); "Muerta will dodge projectiles upon transformation". Attacks only.
	muerta = {
		{ name = "muerta_pierce_the_veil", kind = "save", cast = "none", delay = 0.35, vs = "physical", buff = "modifier_muerta_pierce_the_veil_buff" },
	},
	-- 89: Song of the Siren, no target, imm 4, cp 1.0, radius 900-1400: enemies in range "cannot act".
	naga_siren = {
		{ name = "naga_siren_song_of_the_siren", kind = "disable", cast = "aoe", delay = 1.0, radius = 900 },
	},
	-- 36: Ghost Shroud, no target, cp 0: "unable to attack or be attacked" for 3-4.5s, takes more magic damage.
	necrolyte = {
		{ name = "necrolyte_ghost_shroud", kind = "save", cast = "none", delay = 0, vs = "physical", buff = "modifier_necrolyte_sadist_active" },
	},
	-- 76: Astral Imprisonment, unit (enemy or ally), imm 4, cp 0.3, range 650: "invulnerable and disabled" 1.75-4s.
	obsidian_destroyer = {
		{ name = "obsidian_destroyer_astral_imprisonment", kind = "disable", cast = "unit", delay = 0.3 },
	},
	-- 84: Fireblast, unit enemy, imm 4, cp 0.45, range 525, stun 1.2s.
	ogre_magi = {
		{ name = "ogre_magi_fireblast", kind = "disable", cast = "unit", delay = 0.45 },
	},
	-- 57: Guardian Angel, no target, imm 1 (n/a, allies), cp 0.4: immunity from physical damage in 700 for 4-5.5s.
	-- Martyr, unit ally (self), cp 0.3: debuff immunity and 60% magic resistance for 5s.
	omniknight = {
		{ name = "omniknight_guardian_angel", kind = "save", cast = "none", delay = 0.4, vs = "physical", buff = "modifier_omninight_guardian_angel" },
		{ name = "omniknight_martyr", kind = "save", cast = "self", delay = 0.3, vs = "magic" },
	},
	-- 111: False Promise, unit ally (self), cp 0.3, range 800-900: damage taken is delayed for 7-10s, strong dispel.
	-- Fate's Edict, unit (enemy or ally), imm 2 (unverified: treated as not piercing), cp 0.3, range 700: disarm.
	oracle = {
		{ name = "oracle_false_promise", kind = "save", cast = "self", delay = 0.3, buff = "modifier_oracle_false_promise_timer" },
		{ name = "oracle_fates_edict", kind = "disable", cast = "unit", delay = 0.3, vs = "physical" },
	},
	-- 45: Decrepify, unit (any), imm 4, cp 0.2, range 550-700: the target is "unable to attack or be attacked" 3.5s.
	pugna = {
		{ name = "pugna_decrepify", kind = "disable", cast = "unit", delay = 0.2, vs = "physical" },
	},
	-- 39: Blink, point, cp 0.33, range 1075-1300; "can be used to dodge incoming projectiles".
	queenofpain = {
		{ name = "queenofpain_blink", kind = "save", cast = "escape", delay = 0.33 },
	},
	-- 86: Telekinesis, unit enemy, imm 4, cp 0.1, range 550-625: lifted 0.95-1.7s.
	rubick = {
		{ name = "rubick_telekinesis", kind = "disable", cast = "unit", delay = 0.1 },
	},
	-- 79: Disruption, unit hero (enemy or ally), imm 4, cp 0.3, range 675: banished 2.75s.
	shadow_demon = {
		{ name = "shadow_demon_disruption", kind = "disable", cast = "unit", delay = 0.3 },
	},
	-- 27: Hex, unit enemy, imm 4, cp 0, range 550: "disabling their attacks and abilities" 2-2.9s.
	shadow_shaman = {
		{ name = "shadow_shaman_voodoo", kind = "disable", cast = "unit", delay = 0 },
	},
	-- 42: Wraithfire Blast, unit enemy, imm 4, cp 0.35, range 525, speed 1200, stun 1.2-1.8s.
	skeleton_king = {
		{ name = "skeleton_king_hellfire_blast", kind = "disable", cast = "unit", delay = 0.35, speed = 1200 },
	},
	-- 101: Ancient Seal, unit enemy, imm 4, cp 0.1, range 700-850: silence 3-6s.
	skywrath_mage = {
		{ name = "skywrath_mage_ancient_seal", kind = "disable", cast = "unit", delay = 0.1, vs = "magic" },
	},
	-- 28: Slithereen Crush, no target, imm 4, cp 0.25, radius 325: stun 0.8s.
	slardar = {
		{ name = "slardar_slithereen_crush", kind = "disable", cast = "aoe", delay = 0.25, radius = 325 },
	},
	-- 93: Shadow Dance, no target, cp 0: hidden, "immune to detection", for 4-4.5s (the 0.5s activation_delay is
	-- read here as the passive's; unverified). Attackers lose him; area spells still hit.
	slark = {
		{ name = "slark_shadow_dance", kind = "save", cast = "none", delay = 0, vs = "physical", buff = "modifier_slark_shadow_dance" },
	},
	-- 18: Storm Hammer, unit enemy, imm 4, cp 0.2, range 600, speed 1000, stun 1-1.75s.
	sven = {
		{ name = "sven_storm_bolt", kind = "disable", cast = "unit", delay = 0.2, speed = 1000 },
	},
	-- 46: Refraction, no target, imm 3, cp 0: a barrier that absorbs whole damage instances, 3-6 of them.
	templar_assassin = {
		{ name = "templar_assassin_refraction", kind = "save", cast = "none", delay = 0, buff = "modifier_templar_assassin_refraction_absorb" },
	},
	-- 19: Avalanche, point, imm 4, cp 0, range 600, radius 325-370, projectile 1500: 0.3s stuns over 1.5s.
	tiny = {
		{ name = "tiny_avalanche", kind = "disable", cast = "point", delay = 0, speed = 1500 },
	},
	-- 70: Enrage, no target, imm 3, cp 0: 80% damage reduction for 4-5s, strong dispel.
	ursa = {
		{ name = "ursa_enrage", kind = "save", cast = "none", delay = 0, buff = "modifier_ursa_enrage" },
	},
	-- 20: Magic Missile, unit enemy, imm 4, cp 0.3, range 650, speed 1350, stun 1.2-1.8s.
	vengefulspirit = {
		{ name = "vengefulspirit_magic_missile", kind = "disable", cast = "unit", delay = 0.3, speed = 1350 },
	},
	-- 63: Time Lapse, no target, cp 0.3: back to the HP of five seconds ago, strong dispel, disjoints projectiles.
	-- Shukuchi, no target, cp 0, fade_time 0.25: out of sight with max speed for 4s.
	weaver = {
		{ name = "weaver_time_lapse", kind = "save", cast = "none", delay = 0.3 },
		{ name = "weaver_shukuchi", kind = "save", cast = "none", delay = 0.25, vs = "physical", buff = "modifier_weaver_shukuchi" },
	},
	-- 112: Cold Embrace, unit ally (self), cp 0.3: "blocks all physical damage" for 4s and heals.
	-- Winter's Curse, unit enemy, imm 3 (pierces the primary target), cp 0.3, range 800: the target is frozen.
	winter_wyvern = {
		{ name = "winter_wyvern_cold_embrace", kind = "save", cast = "self", delay = 0.3, vs = "physical", buff = "modifier_winter_wyvern_cold_embrace" },
		{ name = "winter_wyvern_winters_curse", kind = "disable", cast = "unit", delay = 0.3, pierces = true },
	},
	-- 30: Paralyzing Cask, unit enemy, imm 4, cp 0.2, range 600, speed 1200, stun 0.8s per bounce.
	witch_doctor = {
		{ name = "witch_doctor_paralyzing_cask", kind = "disable", cast = "unit", delay = 0.2, speed = 1200 },
	},
}
