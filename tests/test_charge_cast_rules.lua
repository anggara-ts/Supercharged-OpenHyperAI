-- bots/lib/systems/charge_cast_rules.lua (#47): during Charge of Darkness only the allowlisted casts go out (the charge
-- itself, Bulldoze, Shadow Blade, Silver Edge, Magic Wand); every other cast is refused, no-target or not (live game
-- on build 56070de: a Blood Grenade cast ended a save charge 752 from the target). Also the cast wrappers in
-- hero_spirit_breaker.lua.
local T = ...
local Stub = T.stub

local CHARGE = "modifier_spirit_breaker_charge_of_darkness"

local function rules()
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	return require(GetScriptDirectory() .. "/lib/systems/charge_cast_rules")
end

T.test("charge cast rules: only the allowlist goes out while the charge lock holds", function()
	local R = rules()
	for _, name in ipairs({
		"spirit_breaker_charge_of_darkness",
		"spirit_breaker_bulldoze",
		"item_invis_sword",
		"item_silver_edge",
		"item_magic_wand",
	}) do
		T.eq(R.BlockCast(true, name), false, name .. " goes out during the charge")
	end
	T.eq(R.BlockCast(true, "item_blood_grenade"), true, "Blood Grenade (ground) is refused")
	T.eq(R.BlockCast(true, "item_phase_boots"), true, "Phase Boots (no target, 2 of 3 charges ended far) is refused")
	T.eq(R.BlockCast(true, "item_orchid"), true, "a unit-targeted item is refused")
	T.eq(R.BlockCast(true, "spirit_breaker_nether_strike"), true, "Nether Strike is refused")
	T.eq(R.BlockCast(true, "item_black_king_bar"), true, "a no-target item not on the list is refused")
	T.eq(R.BlockCast(true, nil), true, "an unreadable ability name is refused")
	T.eq(R.BlockCast(false, "item_blood_grenade"), false, "no charge: everything goes out")
	T.eq(R.BlockCast(false, "item_phase_boots"), false, "no charge: Phase Boots go out")
end)

-- Loads the hero file, counts the class-level cast orders, and runs fn(bot, counts); restores the class methods.
local function withHero(fn)
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	local ok, X = Stub.load("bots/heroes/hero_spirit_breaker")
	if not ok then
		error(tostring(X), 0)
	end
	local bot = GetBot()
	local methods = {
		"Action_UseAbility",
		"Action_UseAbilityOnEntity",
		"Action_UseAbilityOnLocation",
		"ActionQueue_UseAbility",
	}
	local originals, counts = {}, {}
	for _, method in ipairs(methods) do
		originals[method] = CDOTA_Bot_Script[method]
		counts[method] = 0
		CDOTA_Bot_Script[method] = function()
			counts[method] = counts[method] + 1
		end
	end
	local okRun, err = pcall(fn, bot, counts)
	for _, method in ipairs(methods) do
		CDOTA_Bot_Script[method] = originals[method]
	end
	if not okRun then
		error(err, 0)
	end
end

local function named(name)
	return {
		GetName = function()
			return name
		end,
	}
end

T.test("spirit breaker: no charge, every cast goes out", function()
	withHero(function(bot, counts)
		bot:Action_UseAbilityOnLocation(named("item_blood_grenade"), Vector(0, 0, 0))
		T.eq(counts.Action_UseAbilityOnLocation, 1, "the ground cast reaches the class method")
		bot:Action_UseAbility(named("item_phase_boots"))
		T.eq(counts.Action_UseAbility, 1, "Phase Boots reach the class method")
	end)
end)

T.test("spirit breaker: charging, only the allowlisted casts go out", function()
	withHero(function(bot, counts)
		bot.HasModifier = function(_, name)
			return name == CHARGE
		end
		bot.GetActiveMode = function()
			return BOT_MODE_ATTACK
		end
		bot:Action_UseAbilityOnLocation(named("item_blood_grenade"), Vector(0, 0, 0))
		bot:Action_UseAbilityOnLocation(named("item_blood_grenade"), Vector(0, 0, 0))
		T.eq(counts.Action_UseAbilityOnLocation, 0, "Blood Grenade during the charge is refused")
		bot:Action_UseAbilityOnEntity(named("item_orchid"), bot)
		T.eq(counts.Action_UseAbilityOnEntity, 0, "a unit-targeted item during the charge is refused")
		bot:Action_UseAbility(named("item_phase_boots"))
		bot:ActionQueue_UseAbility(named("item_phase_boots"))
		T.eq(counts.Action_UseAbility + counts.ActionQueue_UseAbility, 0, "Phase Boots during the charge are refused")
		bot:Action_UseAbility(named("item_magic_wand"))
		bot:Action_UseAbility(named("item_silver_edge"))
		bot:Action_UseAbility(named("spirit_breaker_bulldoze"))
		T.eq(counts.Action_UseAbility, 3, "Magic Wand, Silver Edge and Bulldoze during the charge go out")
		bot:Action_UseAbilityOnEntity(named("spirit_breaker_charge_of_darkness"), bot)
		T.eq(counts.Action_UseAbilityOnEntity, 1, "the charge's own order goes out")
	end)
end)

T.test("spirit breaker: charging in the retreat mode (not the escape), casts go out", function()
	withHero(function(bot, counts)
		bot.HasModifier = function(_, name)
			return name == CHARGE
		end
		bot.GetActiveMode = function()
			return BOT_MODE_RETREAT
		end
		bot.chargeRetreat = false
		bot:Action_UseAbilityOnEntity(named("item_force_staff"), bot)
		T.eq(counts.Action_UseAbilityOnEntity, 1, "retreating out of a bad charge keeps its casts")
		bot.chargeRetreat = true
		bot:Action_UseAbilityOnEntity(named("item_force_staff"), bot)
		T.eq(counts.Action_UseAbilityOnEntity, 1, "the escape charge itself is kept")
	end)
end)
