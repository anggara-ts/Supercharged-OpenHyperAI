-- Rooted or leashed: can't leap, blink or TP now (#348, live game on build 3f2b3ab, 2026-12-28).
--
-- A spell or item whose AbilityBehavior carries DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES (Blast Off, Skewer, Blink Dagger,
-- TP Scroll, ...) is refused by the engine while its caster is rooted, and also while he is leashed: the server console
-- prints "tried to execute invalid order (73). Ability can't be used while rooted." for each order. A leash does not
-- show in IsRooted(): in that game 60 such lines fell in the seconds after Puck's four Dream Coils (t=1487, 2157-2160,
-- 2415-2418, 2898), Techies' own probe read root=no on 9 refused Blast Off orders, and [SHy-CORNERED] read
-- rooted=false on him at t=1487. So a leash is read from its modifier.
--
-- Leash modifiers, from resource/localization/abilities_english.txt (game files 2026-12-11):
--   modifier_puck_coiled                   "Leashed to the dream coil" (Dream Coil)
--   modifier_slark_pounce_leash            "Leashed to Slark, can only move a limited distance away." (Pounce)
--   modifier_tidehunter_dead_in_the_water  "Leashed. Slowed severely while dragging the anchor." (Dead in the Water)
-- Only Dream Coil is seen refusing in a game; that the other two refuse the same casts is unverified (same word in
-- the tooltip). Not listed: Grimstroke's Soulbind (modifier_grimstroke_soul_chain, "Leashed and prevented from blinking
-- if bound": the modifier is on the target before a second hero is bound, and the bot API can't tell bound from not)
-- and Ancient Apparition's Cold Feet (modifier_cold_feet leashes only with special_bonus_unique_ancient_apparition_3).
--
-- Logs (bots/lib/general_utils/hero_state.lua and the order watch below), each at most once per 3 s per bot and spell:
--   [SHy-LEASH] t= <hero> skip spell=<name> why=<rooted|coil|pounce|anchor>    a hero file did not order it
--   [SHy-LEASH] t= <hero> order spell=<name> why=<...> method=<order>          an order went out anyway (the engine
--                                                                             refuses it): names the code to fix
local LeashRules = {}

-- { modifier, why }
LeashRules.MODIFIERS = {
	{ "modifier_puck_coiled", "coil" },
	{ "modifier_slark_pounce_leash", "pounce" },
	{ "modifier_tidehunter_dead_in_the_water", "anchor" },
}
-- Heroes whose spells apply them (either team: a Rubick steals from the other side, so the original hero is there).
LeashRules.HEROES = {
	npc_dota_hero_puck = true,
	npc_dota_hero_slark = true,
	npc_dota_hero_tidehunter = true,
}
-- Every spell and item with DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES in scripts/npc (heroes/*.txt, npc_abilities.txt,
-- items.txt; game files 2026-12-11): 68 names. The same 68 as hold_still_rules.lua (its MOVES_CASTER flag block and
-- the 8 flagged teleports), without its tooltip additions, which the engine does not refuse.
LeashRules.ROOT_DISABLES = {}
for _, name in ipairs({
	"abyssal_underlord_portal_warp",
	"antimage_blink",
	"chaos_knight_armageddon",
	"chaos_knight_reality_rift",
	"dawnbreaker_converge",
	"earth_spirit_rolling_boulder",
	"ember_spirit_activate_fire_remnant",
	"ember_spirit_sleight_of_fist",
	"enraged_wildkin_hurricane",
	"faceless_void_time_walk",
	"faceless_void_time_walk_reverse",
	"furion_teleportation",
	"item_arcane_blink",
	"item_blink",
	"item_fallen_sky",
	"item_flicker",
	"item_horizon",
	"item_ogre_seal_totem",
	"item_overwhelming_blink",
	"item_pogo_stick",
	"item_super_blink",
	"item_swift_blink",
	"item_tpscroll",
	"juggernaut_trinity",
	"juggernaut_vaulted_strike",
	"kez_grappling_claw",
	"lone_druid_spirit_bear_return",
	"magnataur_skewer",
	"marci_companion_run",
	"meepo_petrify",
	"meepo_poof",
	"mirana_leap",
	"monkey_king_primal_spring",
	"monkey_king_transfiguration",
	"monkey_king_tree_dance",
	"morphling_waveform",
	"necrolyte_death_seeker",
	"ogre_seal_flop",
	"pangolier_gyroshell",
	"pangolier_swashbuckle",
	"phantom_assassin_phantom_strike",
	"phantom_lancer_doppelwalk",
	"phoenix_icarus_dive",
	"phoenix_sun_ray_toggle_move",
	"primal_beast_onslaught",
	"puck_ethereal_jaunt",
	"queenofpain_blink",
	"riki_blink_strike",
	"ringmaster_summon_unicycle",
	"ringmaster_whoopee_cushion",
	"sandking_burrowstrike",
	"shredder_timber_chain",
	"slark_pounce",
	"spectre_reality",
	"spirit_breaker_charge_of_darkness",
	"spirit_breaker_nether_strike",
	"stone_of_recall_teleport",
	"storm_spirit_ball_lightning",
	"techies_suicide",
	"templar_assassin_hidden_gates",
	"tinker_keen_teleport",
	"tusk_drinking_buddies",
	"tusk_snowball",
	"twin_gate_portal_warp",
	"viper_nose_dive",
	"void_spirit_astral_step",
	"void_spirit_dissimilate",
	"zuus_heavenly_jump",
}) do
	LeashRules.ROOT_DISABLES[name] = true
end
-- The cast orders the watch wraps (docs/BOT_API_RUNTIME.md).
LeashRules.METHODS = {}
for _, prefix in ipairs({ "Action_", "ActionPush_", "ActionQueue_" }) do
	for _, order in ipairs({ "UseAbility", "UseAbilityOnEntity", "UseAbilityOnLocation", "UseAbilityOnTree" }) do
		LeashRules.METHODS[#LeashRules.METHODS + 1] = prefix .. order
	end
end
LeashRules.LOG_EVERY = 3 -- game seconds between two lines of one bot and spell

local RECHECK_PRESENT = 30 -- game seconds between looks for a leashing hero before the clock passes 0
local present = false
local absent = false -- no leashing hero once the clock passed 0: no more looks this game
local presentCheckedAt = nil

-- Pure: the leash a unit is under, given a HasModifier(unit, name) read; nil when none.
function LeashRules.WhyFrom(hasModifier, unit)
	for _, entry in ipairs(LeashRules.MODIFIERS) do
		if hasModifier(unit, entry[1]) then
			return entry[2]
		end
	end
	return nil
end

-- Pure: why a ROOT_DISABLES cast can't go out now (rooted first), or nil.
function LeashRules.BlockedWhy(rooted, leashWhy)
	if rooted then
		return "rooted"
	end
	return leashWhy
end

-- Pure: does the engine refuse this spell or item while rooted or leashed?
function LeashRules.RootDisables(name)
	return name ~= nil and LeashRules.ROOT_DISABLES[name] == true
end

-- Pure: is a line due (nil lastAt: never printed)?
function LeashRules.LogDue(lastAt, now)
	return lastAt == nil or now - lastAt >= LeashRules.LOG_EVERY
end

-- True when a hero that leashes was picked on either team.
function LeashRules.Present()
	if present then
		return true
	end
	if absent then
		return false
	end
	local now = DotaTime()
	if presentCheckedAt ~= nil and now - presentCheckedAt < RECHECK_PRESENT and now <= 0 then
		return false
	end
	presentCheckedAt = now
	for _, team in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
		for _, playerId in ipairs(GetTeamPlayers(team) or {}) do
			if LeashRules.HEROES[GetSelectedHeroName(playerId)] then
				present = true
				return true
			end
		end
	end
	absent = now > 0
	return false
end

-- For the tests: forget the game's hero check.
function LeashRules.Reset()
	present, absent, presentCheckedAt = false, false, nil
end

local function OwnHasModifier(unit, name)
	return unit:HasModifier(name)
end

-- The unit's leash this frame (kept on the handle until GameTime() changes, never longer), or nil. No modifier read
-- in a game without a leashing hero. hasModifier: optional HasModifier(unit, name); the unit's own method by default.
function LeashRules.Why(unit, hasModifier)
	if unit == nil or not LeashRules.Present() then
		return nil
	end
	local frame = GameTime()
	if unit._leashFrame ~= frame then
		unit._leashFrame = frame
		unit._leashWhy = LeashRules.WhyFrom(hasModifier or OwnHasModifier, unit) or false
	end
	return unit._leashWhy or nil
end

local function UnitName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and (string.gsub(tostring(name), "npc_dota_hero_", "")) or "?"
end

-- One [SHy-LEASH] line, throttled per unit and spell. kind: "skip" (not ordered) or "order" (sent anyway).
function LeashRules.Log(unit, kind, spell, why, method)
	local now = DotaTime()
	unit._leashLogAt = unit._leashLogAt or {}
	local key = kind .. ":" .. tostring(spell)
	if not LeashRules.LogDue(unit._leashLogAt[key], now) then
		return
	end
	unit._leashLogAt[key] = now
	print(
		string.format(
			"[SHy-LEASH] t=%.0f %s %s spell=%s why=%s%s",
			now,
			UnitName(unit),
			kind,
			tostring(spell),
			tostring(why),
			method ~= nil and (" method=" .. method) or ""
		)
	)
end

-- Log only: a ROOT_DISABLES cast ordered while the caster is rooted or leashed. The order still goes out (the engine
-- refuses it either way), so no decision changes; the line names the code that sent it.
local rawHasModifier = nil
function LeashRules.WatchOrder(unit, ability, method)
	if ability == nil or not LeashRules.Present() then
		return
	end
	local okName, name = pcall(function()
		return ability:GetName()
	end)
	if not okName or not LeashRules.RootDisables(name) then
		return
	end
	local why = LeashRules.BlockedWhy(unit:IsRooted(), LeashRules.Why(unit, rawHasModifier))
	if why ~= nil then
		LeashRules.Log(unit, "order", name, why, method)
	end
end

-- Wraps the cast orders of CDOTA_Bot_Script (global_overrides.lua, before order_restrict.lua). hasModifier: the
-- engine's own HasModifier.
function LeashRules.InstallOrderWatch(hasModifier)
	if LeashRules.installed then
		return
	end
	LeashRules.installed = true
	local UnitClass = CDOTA_Bot_Script
	if UnitClass == nil then
		return
	end
	rawHasModifier = hasModifier
	for _, method in ipairs(LeashRules.METHODS) do
		local original = UnitClass[method]
		if original ~= nil then
			UnitClass[method] = function(self, ability, ...)
				if self ~= nil then
					pcall(LeashRules.WatchOrder, self, ability, method)
				end
				return original(self, ability, ...)
			end
		end
	end
end

return LeashRules
