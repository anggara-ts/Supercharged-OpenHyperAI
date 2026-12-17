-- bots/lib/systems/lane_engage_disable.lua: the API side of the wave-won engage's one disable (maintainer, game 171),
-- run against the stub. The gates are tested in test_lane_engage_disable_rules.lua.
local T = ...

local function setup(manaRatio)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lion", time = 300 })
	local Disable = require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable")
	local enemy = T.stub.teams[TEAM_DIRE][3]
	enemy._loc = bot:GetLocation() + T.stub.Vector(500, 0, 0)
	bot._maxMana = 450
	bot._mana = 450 * (manaRatio or 1)
	local spike = bot:GetAbilityByName("lion_impale")
	spike.GetLevel = function()
		return 1
	end
	spike.IsFullyCastable = function()
		return true
	end
	spike.GetCastRange = function()
		return 650
	end
	spike.GetManaCost = function()
		return 90
	end
	spike.GetCastPoint = function()
		return 0.3
	end
	local cast = {}
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		cast[#cast + 1] = { ability = ability, loc = loc }
	end
	return bot, Disable, enemy, cast
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test("engage disable: Lion casts Earth Spike once on the engage target, then holds the attack order", function()
	local bot, Disable, enemy, cast = setup(1)
	local engage = {}
	T.eq(Disable.Think(bot, engage, enemy), true, "the cast order")
	T.eq(#cast, 1)
	T.eq(cast[1].ability:GetName(), "lion_impale")
	T.ok(printed("engage-disable spell=lion_impale") ~= nil, "the cast line")
	T.stub.time = 300.05
	T.eq(Disable.Think(bot, engage, enemy), true, "the first frame after the order: hold")
	bot.IsCastingAbility = function()
		return true
	end
	T.stub.time = 300.5
	T.eq(Disable.Think(bot, engage, enemy), true, "winding up: hold")
	bot.IsCastingAbility = function()
		return false
	end
	T.stub.time = 300.8
	T.eq(Disable.Think(bot, engage, enemy), false, "cast done: the engage attacks")
	T.eq(#cast, 1, "one cast per engage")
end)

T.test("engage disable: low mana keeps the spell and logs the skip once", function()
	local bot, Disable, enemy, cast = setup(0.6)
	local engage = {}
	T.eq(Disable.Think(bot, engage, enemy), false)
	T.eq(#cast, 0)
	T.ok(printed("engage-disable-skip why=mana spell=lion_impale") ~= nil)
end)

T.test("engage disable: a hero without a listed spell gives no order", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_zuus", time = 300 })
	local Disable = require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable")
	local engage = {}
	T.eq(Disable.Think(bot, engage, T.stub.teams[TEAM_DIRE][3]), false)
	T.eq(engage.disableNone, true)
end)
