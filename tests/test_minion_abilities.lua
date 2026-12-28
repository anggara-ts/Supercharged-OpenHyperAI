-- bots/lib/hero/minion_lib/utils.lua: a minion's castable abilities are a list with no gaps (game 049, 20:29: a Chen
-- creep with a hidden slot left a hole and minion_with_skill.lua indexed nil).
local T = ...

local function fakeAbility(name, hidden, passive)
	return {
		GetName = function()
			return name
		end,
		IsHidden = function()
			return hidden == true
		end,
		IsPassive = function()
			return passive == true
		end,
		IsNull = function()
			return false
		end,
	}
end

-- bots/lib/hero/minion_lib/familiars.lua (#118): games 130-132 printed no familiar-stone line, so Visage's
-- familiars never turned to stone. A hurt familiar gets a Stone Form order from its own think and from Visage's
-- self-cast (visage_stone_form_self_cast orders the familiar closest to him; game data 2026-12-11).
local function visageFamiliar(owner, hp)
	local familiar = T.stub.newUnit({
		name = "npc_dota_visage_familiar1",
		team = owner:GetTeam(),
		loc = owner:GetLocation(),
		hp = hp,
		maxHp = 1000,
		hero = false,
	})
	local stone = familiar:GetAbilityByName("visage_summon_familiars_stone_form")
	stone.IsTrained = function()
		return true
	end
	stone.IsFullyCastable = function()
		return true
	end
	familiar.orders = {}
	familiar.Action_UseAbility = function(_, ability)
		familiar.orders[#familiar.orders + 1] = { "cast-self", ability:GetName() }
	end
	familiar.Action_UseAbilityOnLocation = function(_, ability)
		familiar.orders[#familiar.orders + 1] = { "cast-loc", ability:GetName() }
	end
	familiar.Action_AttackUnit = function()
		familiar.orders[#familiar.orders + 1] = { "attack" }
	end
	familiar.Action_MoveToLocation = function()
		familiar.orders[#familiar.orders + 1] = { "move" }
	end
	return familiar, stone
end

local function printedWith(...)
	local words = { ... }
	for _, line in ipairs(T.stub.printed) do
		local hit = true
		for _, word in ipairs(words) do
			if not string.find(tostring(line), word, 1, true) then
				hit = false
			end
		end
		if hit then
			return true
		end
	end
	return false
end

T.test("familiars: a familiar under 35% HP orders its own Stone Form (no-target cast)", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar = visageFamiliar(owner, 200)
	Familiars.Think(owner, familiar)
	T.eq(#familiar.orders, 1, "one order")
	T.eq(familiar.orders[1][1], "cast-self", "a no-target cast")
	T.eq(familiar.orders[1][2], "visage_summon_familiars_stone_form", "Stone Form")
	T.ok(printedWith("[SHy-VISAGE]", "familiar-stone ", "why=low-hp", "by=familiar"), "familiar-stone line")
	T.ok(printedWith("[SHy-VISAGE]", "stone-state", "ability=found"), "state line")
	familiar.HasModifier = function(_, name)
		return name == "modifier_visage_summon_familiars_stone_form_buff"
	end
	T.stub.time = 901.5
	Familiars.Think(owner, familiar)
	T.ok(printedWith("[SHy-VISAGE]", "familiar-stone-result", "stone=yes"), "result line says stone=yes")
end)

T.test("familiars: a healthy familiar with no enemy near is not stoned", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar = visageFamiliar(owner, 1000)
	Familiars.Think(owner, familiar)
	for _, order in ipairs(familiar.orders) do
		T.ok(order[1] ~= "cast-self", "no Stone Form order")
	end
end)

T.test("familiars: a hidden Stone Form handle logs the gate instead of ordering", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar, stone = visageFamiliar(owner, 200)
	stone.IsHidden = function()
		return true
	end
	Familiars.Think(owner, familiar)
	for _, order in ipairs(familiar.orders) do
		T.ok(order[1] ~= "cast-self", "no Stone Form order")
	end
	T.ok(printedWith("[SHy-VISAGE]", "stone-skip", "why=low-hp", "blocked=hidden"), "skip line")
end)

T.test("familiars: Visage's self-cast picks the hurt familiar closest to him", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar = visageFamiliar(owner, 200)
	local selfCast = owner:GetAbilityByName("visage_stone_form_self_cast")
	selfCast.IsTrained = function()
		return true
	end
	selfCast.IsFullyCastable = function()
		return true
	end
	local heroes = GetUnitList(UNIT_LIST_ALLIES)
	GetUnitList = function()
		local units = { familiar }
		for _, hero in ipairs(heroes) do
			units[#units + 1] = hero
		end
		return units
	end
	local desire, target, why = Familiars.ConsiderSelfCast(owner, selfCast)
	T.ok(desire > 0, "Visage casts Stone Form")
	T.ok(target == familiar, "for the familiar")
	T.eq(why, "low-hp", "because it is hurt")
	Familiars.NoteStoneOrder(target, why, "hero", owner)
	T.ok(printedWith("[SHy-VISAGE]", "familiar-stone ", "why=low-hp", "by=hero"), "familiar-stone line")
	T.ok(printedWith("[SHy-VISAGE]", "stone-scan", "familiars=1"), "scan line")
	T.stub.time = 900.5
	desire = Familiars.ConsiderSelfCast(owner, selfCast)
	T.eq(desire, BOT_ACTION_DESIRE_NONE, "no second order right after the first")
end)

T.test("familiars: found in UNIT_LIST_ALLIED_OTHER when UNIT_LIST_ALLIES holds none (games 133-134)", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar = visageFamiliar(owner, 200)
	owner.GetNearbyCreeps = function()
		return {}
	end
	GetUnitList = function(list)
		if list == UNIT_LIST_ALLIED_OTHER then
			return { familiar }
		end
		return {}
	end
	local found, count, source = Familiars.ClosestFamiliar(owner)
	T.ok(found == familiar, "found")
	T.eq(count, 1, "one familiar")
	T.eq(source, "allied-other", "the list that held it")
	Familiars.NoteSummon(owner)
	T.stub.time = 903
	Familiars.ProbeIfDue(owner)
	T.ok(
		printedWith("[SHy-VISAGE]", "familiar-probe", "allied-other:1(fam 1)", "npc_dota_visage_familiar1="),
		"probe line"
	)
end)

T.test("familiars: found in UNIT_LIST_ALL when other lists are empty (game 141)", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_visage", time = 900 })
	local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
	local familiar = visageFamiliar(owner, 200)
	owner.GetNearbyCreeps = function()
		return {}
	end
	GetUnitList = function(list)
		if list == UNIT_LIST_ALL then
			return { familiar }
		end
		return {}
	end
	local found, count, source = Familiars.ClosestFamiliar(owner)
	T.ok(found == familiar, "found")
	T.eq(count, 1, "one familiar")
	T.eq(source, "all", "the list that held it")
end)

T.test("minion abilities: hidden and passive slots leave no gap", function()
	T.stub.reset({ hero = "npc_dota_hero_chen" })
	local MinionUtils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
	local slots = {
		[0] = fakeAbility("creep_hidden", true),
		[1] = fakeAbility("creep_passive", false, true),
		[2] = fakeAbility("creep_nuke"),
		[4] = fakeAbility("creep_stun"),
	}
	local unit = {
		IsNull = function()
			return false
		end,
		GetAbilityInSlot = function(_, i)
			return slots[i]
		end,
	}
	MinionUtils.InitiateAbility(unit)
	T.eq(#unit.abilities, 2, "two castable abilities")
	T.eq(unit.abilities[1]:GetName(), "creep_nuke", "first")
	T.eq(unit.abilities[2]:GetName(), "creep_stun", "second")
	for i = 1, #unit.abilities do
		T.ok(unit.abilities[i] ~= nil, "no hole at " .. i)
	end
end)
