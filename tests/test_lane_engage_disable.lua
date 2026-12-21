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

-- Live game 187, 10:00 (maintainer: "sniper throw sharpnel behind enemy escape path, not in front of it so it missed"):
-- the engage's Shrapnel on the fleeing enemy Sniper (9% HP, 977 away) went on his spot after the cast point only. Now
-- it goes through the shared Shrapnel aim: his escape side plus his walk over the cast point and the damage delay.
T.test("engage disable: Sniper's Shrapnel on a fleeing target lands on his escape path (live game 187)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", time = 600 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local Disable = require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable")
	local enemy = T.stub.teams[TEAM_DIRE][3]
	local fountain = Fu.GetEnemyFountain()
	local away = (fountain - bot:GetLocation()):Normalized()
	enemy._loc = bot:GetLocation() + away * 977
	enemy._hp = enemy._maxHp * 0.09
	-- He runs home at 330.
	enemy.GetExtrapolatedLocation = function(self, delay)
		return self._loc + away * 330 * (delay or 0)
	end
	enemy.GetMovementDirectionStability = function()
		return 1
	end
	bot._maxMana = 400
	bot._mana = 400
	local shrapnel = bot:GetAbilityByName("sniper_shrapnel")
	shrapnel.GetLevel = function()
		return 2
	end
	shrapnel.IsFullyCastable = function()
		return true
	end
	shrapnel.GetCastRange = function()
		return 1800
	end
	shrapnel.GetManaCost = function()
		return 75
	end
	shrapnel.GetCastPoint = function()
		return 0.3
	end
	shrapnel.GetAOERadius = function()
		return 425
	end
	shrapnel.GetSpecialValueFloat = function(_, key)
		return key == "damage_delay" and 1.2 or 0
	end
	local cast = {}
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		cast[#cast + 1] = { ability = ability, loc = loc }
	end
	T.eq(Disable.Think(bot, {}, enemy), true, "the cast order")
	T.eq(#cast, 1)
	local spot = cast[1].loc
	local ahead = (spot - enemy._loc):Dot(away)
	T.ok(ahead >= 330 * 1.5 - 425, "the centre is ahead of him on his way home: " .. ahead)
	T.ok((spot - enemy._loc):Length2D() <= 425 - 60, "he stands inside the circle when it lands")
	T.ok(printed("engage-disable spell=sniper_shrapnel") ~= nil, "the cast line")
	T.ok(string.find(printed("engage-disable spell=sniper_shrapnel"), "aim=escape", 1, true) ~= nil, "aim=escape")
end)
