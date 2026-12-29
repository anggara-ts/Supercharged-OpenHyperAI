-- bots/lib/hero/minion.lua (#348, headless games 317-320): Summon Raptor's hawks roam around Beastmaster by
-- themselves and the engine refuses every order to one ("'CDOTA_Bot_Script::Action_MoveToLocation' called on an
-- entity (npc_dota_beastmaster_hawk ...) that isn't the currently running bot, its minions, or the courier!").
-- The minion think gives a hawk no order at all and prints one `[SHy-BEASTMASTER] hawk-free` line.
local T = ...

local function hawkOf(owner)
	local loc = owner:GetLocation()
	local hawk = T.stub.newUnit({
		name = "npc_dota_beastmaster_hawk",
		team = owner:GetTeam(),
		loc = Vector(loc.x + 280, loc.y, 0),
		maxHp = 450,
		hero = false,
	})
	hawk.orders = 0
	local function order()
		hawk.orders = hawk.orders + 1
	end
	hawk.Action_MoveToLocation = order
	hawk.Action_AttackUnit = order
	hawk.Action_AttackMove = order
	hawk.Action_UseAbility = order
	hawk.Action_UseAbilityOnEntity = order
	hawk.Action_UseAbilityOnLocation = order
	return hawk
end

local function hawkFreeLines()
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if
			string.find(tostring(line), "[SHy-BEASTMASTER]", 1, true)
			and string.find(tostring(line), "hawk-free", 1, true)
		then
			count = count + 1
		end
	end
	return count
end

T.test("beastmaster hawk: the minion think gives a hawk no order (the engine refuses them)", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_beastmaster", team = TEAM_DIRE, time = 2125 })
	local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
	local hawk = hawkOf(owner)
	for i = 0, 40 do
		T.stub.time = 2125 + i * 0.5
		Minion.MinionThink(hawk)
	end
	T.eq(hawk.orders, 0, "no order in 20 s of thinks")
	T.eq(hawkFreeLines(), 1, "one hawk-free line for the hawk")
end)

T.test("beastmaster hawk: no order even with an enemy hero next to the hawk or Beastmaster dead", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_beastmaster", team = TEAM_DIRE, time = 2125 })
	local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
	local hawk = hawkOf(owner)
	local enemy = T.stub.teams[TEAM_RADIANT][1]
	hawk.GetNearbyHeroes = function(_, _, enemies)
		return enemies and { enemy } or {}
	end
	Minion.MinionThink(hawk)
	owner._alive = false
	T.stub.time = 2130
	Minion.MinionThink(hawk)
	T.eq(hawk.orders, 0, "no order")
end)

T.test("beastmaster hawk: the second hawk of one summon prints no second line within 2 s", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_beastmaster", team = TEAM_DIRE, time = 2125 })
	local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
	local first, second = hawkOf(owner), hawkOf(owner)
	Minion.MinionThink(first)
	T.stub.time = 2125.75
	Minion.MinionThink(second)
	T.eq(hawkFreeLines(), 1, "one line per summon")
	T.stub.time = 2160
	Minion.MinionThink(hawkOf(owner))
	T.eq(hawkFreeLines(), 2, "the next summon prints again")
	T.eq(first.orders + second.orders, 0, "no order")
end)
