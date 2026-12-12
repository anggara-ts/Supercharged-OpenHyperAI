-- Bex & Bogg (#406, client 7029, 2026-12-11): a new hero must break nothing when a human (or a bot) plays it. Every
-- per-hero table read with the unit name either knows npc_dota_hero_bex or answers with its default.
local T = ...
local Stub = T.stub

local BEX = "npc_dota_hero_bex"

local function data(name)
	return require(GetScriptDirectory() .. "/lib/data/" .. name)
end

T.test("bex: hero name constant, names and display name", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Heroes = require(GetScriptDirectory() .. "/lib/dota/heroes")
	T.eq(Heroes.HeroName.Bex, BEX, "HeroName.Bex")
	local names = data("hero_names")
	T.ok(names[BEX] ~= nil, "hero_names has Bex")
	T.eq(names[BEX].sShortName, "bex", "short name")
	local display = data("hero_display_names")
	T.eq(display.en[BEX], "Bex & Bogg", "English display name (abilities_english.txt)")
end)

T.test("bex: roles from the game file (Support, Disabler, Initiator 2; Pusher, Durable 1; ranged)", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Roles = data("hero_roles_map")
	T.eq(Roles.IsSupport(BEX), true, "support")
	T.eq(Roles.IsDisabler(BEX), true, "disabler")
	T.eq(Roles.IsInitiator(BEX), true, "initiator")
	T.eq(Roles.IsRanged(BEX), true, "ranged")
	T.eq(Roles.IsCarry(BEX), false, "not a carry")
	T.eq(Roles.IsNuker(BEX), false, "not a nuker")
	T.eq(Roles.InvisHeroes[BEX], nil, "not an invisibility hero")
end)

T.test("bex: an enemy Bex in the team item plan (EnemyDamage, EnemyHeavyPhysical)", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX, BEX, BEX, BEX, BEX } })
	local Strategy = require(GetScriptDirectory() .. "/lib/systems/item_strategy")
	local magic, physical = Strategy.EnemyDamage()
	T.near(magic, 5 * 0.25 * 2, 1e-9, "magic weight: disabler 2 x 0.25 each")
	T.near(physical, 5 * 0.25 * 1, 1e-9, "physical weight: pusher 1 x 0.25 each")
	local heavy = Strategy.EnemyHeavyPhysical()
	T.eq(heavy, false, "no Halberd against Bex")
end)

T.test("bex: chat names, matchups and turn rate answer with their defaults", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Chat = require(GetScriptDirectory() .. "/lib/systems/chat")
	local enemy = Stub.teams[TEAM_DIRE][1]
	T.eq(enemy:GetUnitName(), BEX, "stub enemy is Bex")
	T.eq(Chat.GetNormName(enemy), "Bex & Bogg", "norm name")
	local Matchups = data("matchups_data")
	T.eq(Matchups.GetAdvantage(BEX, "npc_dota_hero_axe"), 0, "no matchup data: 0")
	T.eq(Matchups.GetAdvantage("npc_dota_hero_axe", BEX), 0, "no matchup data the other way: 0")
	T.eq(Matchups.IsSynergy(BEX, "npc_dota_hero_axe"), false, "no synergy data")
	T.eq(Matchups.IsCounter("npc_dota_hero_axe", BEX), false, "no counter data")
	local LastHit = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
	-- Datafeed hero_id 150: turn_rate 0.6, the base rate.
	T.eq(LastHit.TurnRate(BEX), LastHit.BASE_TURN_RATE, "turn rate")
end)

T.test("bex: Cosmic Horrors and the Tendril are not controlled as minions", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5 })
	local MinionUtils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
	for _, name in ipairs({ "npc_dota_bex_cosmic_horror", "npc_dota_bex_cosmic_horror_lesser", "npc_dota_bex_tendril" }) do
		local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, hero = false })
		T.ok(MinionUtils.CantBeControlled(unit), name)
	end
end)
