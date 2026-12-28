-- bots/lib/systems/ability_guard.lua (#348): a cooldown read on a spell of a unit not on our team is answered 0 without
-- the engine (which refuses it with a console warning, live game 236).
local T = ...

local function load()
	local Guard = require(GetScriptDirectory() .. "/lib/systems/ability_guard")
	Guard.Reset()
	return Guard
end

local function fakeClass(calls)
	local Class = {}
	Class.__index = Class
	function Class:GetCooldownTimeRemaining()
		calls.engine = calls.engine + 1
		return 7
	end
	function Class:GetCooldown()
		calls.engine = calls.engine + 1
		return 20
	end
	function Class:GetCaster()
		return self.caster
	end
	function Class:GetName()
		return self.name
	end
	return Class
end

local function unit(team, name)
	return {
		GetTeam = function()
			return team
		end,
		GetUnitName = function()
			return name
		end,
	}
end

T.test("ability guard: an enemy's cooldown is answered 0 without the engine, ours is asked", function()
	local Guard = load()
	local calls = { engine = 0 }
	local Class = fakeClass(calls)
	T.eq(Guard.Install(Class, 2), true)
	T.eq(Guard.Install(Class, 2), false, "once")
	local mine = setmetatable({ caster = unit(2, "npc_dota_hero_puck"), name = "puck_dream_coil" }, Class)
	local theirs = setmetatable({ caster = unit(3, "npc_dota_hero_lion"), name = "lion_impale" }, Class)
	local roshan = setmetatable({ caster = unit(4, "npc_dota_roshan"), name = "roshan_spell_block" }, Class)
	T.eq(mine:GetCooldownTimeRemaining(), 7)
	T.eq(mine:GetCooldown(), 20)
	T.eq(calls.engine, 2)
	T.eq(theirs:GetCooldownTimeRemaining(), 0)
	T.eq(theirs:GetCooldown(), 0)
	T.eq(roshan:GetCooldownTimeRemaining(), 0, "a neutral is not ours either")
	T.eq(calls.engine, 2, "no engine call for them")
	T.eq(Guard.count, 3)
	-- No caster read: the old call goes ahead.
	local unknown = setmetatable({ name = "item_blink" }, Class)
	T.eq(unknown:GetCooldownTimeRemaining(), 7)
end)

T.test("ability guard: install prints installed=yes and the wrapped method count", function()
	local Guard = load()
	local calls = { engine = 0 }
	local Class = fakeClass(calls)
	T.stub.printed = {}
	T.stub.time = 5
	T.eq(Guard.Install(Class, 2), true)
	local found = false
	for _, line in ipairs(T.stub.printed) do
		if line == "[SHy-APIGUARD] t=5 installed=yes team=2 methods=2" then
			found = true
		end
	end
	T.ok(found, "installed=yes line")
end)

T.test("ability guard: global_overrides installs it", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	T.ok(src:find('lib/systems/ability_guard").Install(CDOTABaseAbility_BotScript)', 1, true) ~= nil)
end)
