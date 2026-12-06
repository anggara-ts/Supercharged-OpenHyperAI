-- bots/lib/general_utils/bot_mode.lua Fu.GetTeamFightLocation (#328, game 106): an ally in a team fight with no
-- ally in the attack mode near it gave Fu.GetCenterOfUnits({}) = Vector(0,0), the map centre
-- (`[SHy-TP] tp-fight-go allies=0 enemies=0 fight=0,0`). The fight is where that ally stands.
local T = ...
local Stub = T.stub

-- A Radiant bot; ally slot 3 is in a team fight at (2000, 1500) with 2 enemies near.
local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 1700 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local fighter = Stub.teams[TEAM_RADIANT][3]
	fighter._loc = Vector(2000, 1500, 0)
	Fu.IsInTeamFight = function(unit)
		return unit == fighter
	end
	Fu.GetEnemyCount = function(unit)
		return unit == fighter and 2 or 0
	end
	return bot, Fu, fighter
end

T.test("Fu.GetTeamFightLocation: no attack-mode ally near the fight gives the fighter's spot, not 0,0", function()
	local bot, Fu = setup()
	local location = Fu.GetTeamFightLocation(bot)
	T.ok(location ~= nil, "a fight is found")
	T.near(location.x, 2000, 1, "x")
	T.near(location.y, 1500, 1, "y")
end)

T.test("Fu.GetTeamFightLocation: attack-mode allies near the fight give their centre", function()
	local bot, Fu, fighter = setup()
	local helper = Stub.teams[TEAM_RADIANT][4]
	helper._loc = Vector(2400, 1900, 0)
	local attackMode = function()
		return BOT_MODE_ATTACK
	end
	fighter.GetActiveMode = attackMode
	helper.GetActiveMode = attackMode
	local location = Fu.GetTeamFightLocation(bot)
	T.near(location.x, 2200, 1, "x")
	T.near(location.y, 1700, 1, "y")
end)

T.test("Fu.GetTeamFightLocation: no ally in a team fight gives nil", function()
	local bot, Fu = setup()
	Fu.IsInTeamFight = function()
		return false
	end
	T.eq(Fu.GetTeamFightLocation(bot), nil, "no fight")
end)
