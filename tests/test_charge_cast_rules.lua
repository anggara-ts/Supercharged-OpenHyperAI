-- bots/lib/systems/charge_cast_rules.lua (#47): during Charge of Darkness, Spirit Breaker's point-, unit- and
-- tree-targeted casts are refused (live game on build 56070de: a Blood Grenade cast ended a save charge 752 from the
-- target), no-target casts and the charge's own order go out. Also the cast wrappers in hero_spirit_breaker.lua.
local T = ...
local Stub = T.stub

local CHARGE = "modifier_spirit_breaker_charge_of_darkness"

local function rules()
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	return require(GetScriptDirectory() .. "/lib/systems/charge_cast_rules")
end

T.test("charge cast rules: targeted casts are refused only while the charge lock holds", function()
	local R = rules()
	T.eq(R.BlockCast(true, "Action_UseAbilityOnLocation", "item_blood_grenade"), true, "ground item while charging")
	T.eq(R.BlockCast(true, "Action_UseAbilityOnEntity", "item_orchid"), true, "unit item while charging")
	T.eq(R.BlockCast(true, "Action_UseAbilityOnEntity", "spirit_breaker_nether_strike"), true, "unit ability")
	T.eq(R.BlockCast(true, "Action_UseAbilityOnTree", "item_tango"), true, "tree item while charging")
	T.eq(R.BlockCast(true, "ActionPush_UseAbilityOnLocation", "item_blink"), true, "a pushed ground cast")
	T.eq(R.BlockCast(true, "ActionQueue_UseAbilityOnEntity", "item_force_staff"), true, "a queued unit cast")
	T.eq(R.BlockCast(true, "Action_UseAbilityOnEntity", nil), true, "an unreadable ability name is refused too")
	T.eq(R.BlockCast(true, "Action_UseAbility", "item_magic_wand"), false, "no-target item goes out")
	T.eq(R.BlockCast(true, "Action_UseAbility", "spirit_breaker_bulldoze"), false, "Bulldoze goes out")
	T.eq(R.BlockCast(true, "ActionPush_UseAbility", "item_phase_boots"), false, "a pushed no-target cast goes out")
	T.eq(R.BlockCast(true, "Action_UseAbilityOnEntity", R.CHARGE_ABILITY), false, "the charge's own order goes out")
	T.eq(R.BlockCast(false, "Action_UseAbilityOnLocation", "item_blood_grenade"), false, "no charge: goes out")
end)

-- Loads the hero file, counts the class-level cast orders, and runs fn(bot, counts); restores the class methods.
local function withHero(fn)
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	local ok, X = Stub.load("bots/heroes/hero_spirit_breaker")
	if not ok then
		error(tostring(X), 0)
	end
	local bot = GetBot()
	local methods = { "Action_UseAbility", "Action_UseAbilityOnEntity", "Action_UseAbilityOnLocation" }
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

T.test("spirit breaker: no charge, targeted casts go out", function()
	withHero(function(bot, counts)
		bot:Action_UseAbilityOnLocation(named("item_blood_grenade"), Vector(0, 0, 0))
		T.eq(counts.Action_UseAbilityOnLocation, 1, "the ground cast reaches the class method")
	end)
end)

T.test("spirit breaker: charging, a ground or unit cast is refused and a no-target cast goes out", function()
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
		bot:Action_UseAbility(named("item_magic_wand"))
		T.eq(counts.Action_UseAbility, 1, "Magic Wand during the charge goes out")
		bot:Action_UseAbilityOnEntity(named("spirit_breaker_charge_of_darkness"), bot)
		T.eq(counts.Action_UseAbilityOnEntity, 1, "the charge's own order goes out")
	end)
end)

T.test("spirit breaker: charging in the retreat mode (not the escape), a targeted cast goes out", function()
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
