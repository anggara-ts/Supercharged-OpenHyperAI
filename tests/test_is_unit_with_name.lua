-- Utils.IsUnitWithName (#385): a real name test. It wrapped string.find in a table, which is never nil, so it was true
-- for every unit (Invoker's minions, his Chaos Meteor target test, the outpost mode's Tombstone run).
local T = ...

local function unit(name)
	return {
		GetUnitName = function()
			return name
		end,
	}
end

T.test("IsUnitWithName: true only when the name is part of the unit's name", function()
	T.stub.reset({ hero = "npc_dota_hero_invoker" })
	local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
	T.eq(Utils.IsUnitWithName(unit("npc_dota_invoker_forged_spirit"), "forged_spirit"), true)
	T.eq(Utils.IsUnitWithName(unit("npc_dota_creep_badguys_melee"), "forged_spirit"), false, "was true for every unit")
	T.eq(Utils.IsUnitWithName(unit("npc_dota_roshan"), "roshan"), true)
	T.eq(Utils.IsUnitWithName(unit("npc_dota_miniboss"), "boss"), true, "the Tormentor")
	T.eq(Utils.IsUnitWithName(unit("npc_dota_unit_tombstone1"), "tombstone"), true)
	T.eq(Utils.IsUnitWithName(unit("npc_dota_hero_undying"), "tombstone"), false)
	T.eq(Utils.IsUnitWithName(unit("npc_dota_hero_pudge"), "."), false, "a plain find: no pattern characters")
	T.eq(Utils.IsUnitWithName(nil, "roshan"), false)
end)

T.test("outpost mode: the Tombstone run reads the enemy hero's HP, not the list", function()
	local src = T.read("bots/mode_outpost_generic.lua")
	T.ok(src:find("Fu.GetHP(nearbyEnemies) > 0.35", 1, true) == nil, "GetHP of the list is always 0")
	T.ok(src:find("Fu.GetHP(nearbyEnemies[1]) > 0.35", 1, true) ~= nil)
end)

-- Game 250/276 (#546): the zombies' slow is modifier_undying_tombstone_zombie_deathstrike_slow_counter
-- (abilities_english.txt "Deathlust Slow"; the logged modifier lists never show the name without _counter), so both
-- Tombstone rules never ran.
T.test("outpost mode: the Tombstone slow rules read the Deathlust _counter modifier", function()
	local src = T.read("bots/mode_outpost_generic.lua")
	T.ok(
		src:find('"modifier_undying_tombstone_zombie_deathstrike_slow"', 1, true) == nil,
		"the name without _counter never matches"
	)
	local count = 0
	for _ in src:gmatch('HasModifier%("modifier_undying_tombstone_zombie_deathstrike_slow_counter"%)') do
		count = count + 1
	end
	T.eq(count, 2, "the Think walk home / Tombstone hit and the desire's run")
end)
