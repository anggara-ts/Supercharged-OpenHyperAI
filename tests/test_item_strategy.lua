-- bots/lib/systems/item_strategy.lua (#15, game 101): one copy of each team item per team, given to one bot by
-- position; the starting parts bought only for a team item that left the list go with it. Also the low-mana Clarity
-- rule (mana_rules.lua) and the lane observer push rule (lane_ward_rules.lua).
local T = ...
local Stub = T.stub

local function load(name)
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 2 })
	return require(GetScriptDirectory() .. "/lib/systems/" .. name)
end

-- Recipes as the game file gives them (tools/item-builds/items.json), enough for these lists.
local PARTS = {
	item_urn_of_shadows = { "item_sobi_mask", "item_ring_of_protection", "item_circlet", "item_recipe_urn_of_shadows" },
	item_spirit_vessel = { "item_urn_of_shadows", "item_diadem", "item_recipe_spirit_vessel" },
	item_mekansm = { "item_headdress", "item_chainmail", "item_recipe_mekansm" },
	item_headdress = { "item_ring_of_regen", "item_recipe_headdress" },
	item_wraith_band = { "item_slippers", "item_circlet", "item_recipe_wraith_band" },
	item_magic_wand = { "item_magic_stick", "item_branches", "item_branches", "item_recipe_magic_wand" },
}
local function partsOf(name)
	return PARTS[name]
end

local function team(humans)
	local members = {}
	for slot = 1, 5 do
		members[slot] = { id = 100 + slot, name = "npc_dota_hero_ally" .. slot, pos = slot, idx = slot, isBot = true }
	end
	for _, slot in ipairs(humans or {}) do
		members[slot].isBot = false
	end
	return members
end

local function indexOf(list, itemName)
	for index, name in ipairs(list) do
		if name == itemName then
			return index
		end
	end
	return nil
end

local function has(list, itemName)
	return indexOf(list, itemName) ~= nil
end

T.test("team items: Urn to pos 4, Mekansm to pos 5, Pipe and Crimson to pos 3", function()
	local S = load("item_strategy")
	local owners = S.PlanOwners(team(), {})
	T.eq(owners.urn, 104, "urn")
	T.eq(owners.mek, 105, "mek")
	T.eq(owners.pipe, 103, "pipe")
	T.eq(owners.crimson, 103, "crimson")
	T.eq(owners.vlad, nil, "Vladmir's is not a team item")
end)

T.test("team items: a human at the position passes the item to the next one", function()
	local S = load("item_strategy")
	local owners = S.PlanOwners(team({ 4 }), {})
	T.eq(owners.urn, 105, "pos 4 human: the Urn goes to pos 5")
	T.eq(owners.mek, 105, "mek stays with pos 5")
	owners = S.PlanOwners(team({ 4, 5 }), {})
	T.eq(owners.urn, nil, "both supports human: no bot buys the Urn")
	T.eq(owners.mek, nil, "both supports human: no bot buys Mekansm")
	owners = S.PlanOwners(team({ 3 }), {})
	T.eq(owners.pipe, 104, "pos 3 human: Pipe to pos 4")
end)

T.test("team items: a hero whose pin forbids Mekansm passes it on", function()
	local S = load("item_strategy")
	local members = team()
	members[5].name = "npc_dota_hero_night_stalker"
	T.eq(S.PlanOwners(members, {}).mek, 104, "Night Stalker pos 5: Mekansm to pos 4")
end)

T.test("team items: the flexible slot's Pipe or Crimson Guard wins over the position", function()
	local S = load("item_strategy")
	local members = team()
	members[4].name = "npc_dota_hero_venomancer"
	local plan, flexOwner = S.FlexPlan(members, { "item_pipe", "item_lotus_orb", "item_crimson_guard" })
	T.eq(plan[104], "item_pipe", "Venomancer's slot gets Pipe")
	local owners = S.PlanOwners(members, flexOwner)
	T.eq(owners.pipe, 104, "Pipe belongs to Venomancer")
	T.eq(owners.crimson, 103, "Crimson Guard stays with pos 3")
end)

T.test("a mid Keeper of the Light loses the Spirit Vessel and the Ring and Circlet bought for it (game 101)", function()
	local S = load("item_strategy")
	local list = {
		"item_tango",
		"item_double_branches",
		"item_circlet",
		"item_faerie_fire",
		"item_ring_of_protection",
		"item_boots",
		"item_spirit_vessel",
		"item_travel_boots",
		"item_octarine_core",
	}
	local owners = { urn = 104, mek = 105, pipe = 103, crimson = 103 }
	local out, stripped, inserted = S.ApplyPlan(list, 102, nil, owners, partsOf)
	T.eq(
		table.concat(out, ","),
		"item_tango,item_double_branches,item_faerie_fire,item_boots,item_travel_boots,item_octarine_core"
	)
	T.ok(has(stripped, "item_spirit_vessel") and has(stripped, "item_ring_of_protection"), table.concat(stripped, ","))
	T.ok(has(stripped, "item_circlet"), "circlet")
	T.eq(#inserted, 0, "nothing added")
end)

T.test("a starting part another kept item builds from stays", function()
	local S = load("item_strategy")
	local list =
		{ "item_tango", "item_circlet", "item_slippers", "item_wraith_band", "item_boots", "item_urn_of_shadows" }
	local out = S.ApplyPlan(list, 102, nil, { urn = 104 }, partsOf)
	T.ok(has(out, "item_circlet"), "the Wraith Band still needs the Circlet")
	T.ok(not has(out, "item_urn_of_shadows"), "the Urn is gone")
end)

T.test("a part bought after the boots is not a starting part and stays", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_boots", "item_headdress", "item_mekansm", "item_blink" }
	local out = S.ApplyPlan(list, 101, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_boots,item_headdress,item_blink")
end)

T.test("the owner keeps its own Urn and Spirit Vessel where its list has them, with the Ring", function()
	local S = load("item_strategy")
	local list = {
		"item_tango",
		"item_ring_of_protection",
		"item_tranquil_boots",
		"item_urn_of_shadows",
		"item_force_staff",
		"item_spirit_vessel",
	}
	local out, stripped, inserted = S.ApplyPlan(list, 104, nil, { urn = 104, mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), table.concat(list, ","))
	T.eq(#stripped + #inserted, 0, "nothing changed")
end)

T.test("an owner without the item gets it right after its boots", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_magic_wand", "item_arcane_boots", "item_force_staff", "item_glimmer_cape" }
	local out, _, inserted = S.ApplyPlan(list, 105, nil, { urn = 104, mek = 105 }, partsOf)
	T.eq(indexOf(out, "item_mekansm"), indexOf(out, "item_arcane_boots") + 1, "Mekansm after the boots")
	T.eq(table.concat(inserted, ","), "item_mekansm")
	-- Both families (pos 4 human): both go in after the boots, in plan order.
	out = S.ApplyPlan(list, 105, nil, { urn = 105, mek = 105 }, partsOf)
	T.eq(out[4], "item_urn_of_shadows", "Urn first")
	T.eq(out[5], "item_mekansm", "then Mekansm")
	-- No boots in the list: after the Magic Wand.
	out = S.ApplyPlan({ "item_tango", "item_magic_wand", "item_blink" }, 105, nil, { mek = 105 }, partsOf)
	T.eq(out[3], "item_mekansm", "after the wand")
end)

T.test("an empty list or a PvN list is left alone", function()
	local S = load("item_strategy")
	local owners = { urn = 104, mek = 104 }
	T.eq(#S.ApplyPlan({}, 104, nil, owners, partsOf), 0, "the Lone Druid bear's empty list")
	T.eq(table.concat(S.ApplyPlan({ "PvN_mid" }, 104, nil, owners, partsOf), ","), "PvN_mid", "PvN")
end)

T.test("a fixed Pipe the flexible plan gave to another bot goes; Lotus Orb stays personal", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_boots", "item_pipe", "item_lotus_orb", "item_team_aura" }
	local owners = { pipe = 104, crimson = 103 }
	local out = S.ApplyPlan(list, 103, "item_crimson_guard", owners, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_boots,item_lotus_orb,item_crimson_guard")
	-- The slot's pick already in the list: bought once.
	out = S.ApplyPlan({ "item_crimson_guard", "item_team_aura" }, 103, "item_crimson_guard", owners, partsOf)
	T.eq(table.concat(out, ","), "item_crimson_guard")
end)

T.test("ApplyTeamItems records what it took out, so the must-have farm wait skips it", function()
	local S = load("item_strategy")
	local bot = GetBot()
	local out = S.ApplyTeamItems(bot, { "item_tango", "item_ring_of_protection", "item_boots", "item_spirit_vessel" })
	T.ok(not has(out, "item_spirit_vessel"), "a pos 2 bot leaves the Vessel to pos 4")
	T.ok(S.WasStripped(bot:GetUnitName(), "item_spirit_vessel"), "recorded")
	T.ok(S.WasStripped(bot:GetUnitName(), "item_ring_of_protection"), "the Ring is recorded too")
	T.ok(not S.WasStripped(bot:GetUnitName(), "item_boots"), "the boots are not")
end)

T.test("AllyOwns: a family item an ally holds is skipped; upgrading our own is not", function()
	local S = load("item_strategy")
	local bot = GetBot()
	local ally = GetTeamMember(4)
	ally.FindItemSlot = function(_, name)
		return name == "item_mekansm" and 2 or -1
	end
	T.ok(S.AllyOwns(bot, "item_mekansm"), "an ally's Mekansm")
	T.ok(S.AllyOwns(bot, "item_guardian_greaves"), "Greaves is the same family")
	T.ok(not S.AllyOwns(bot, "item_lotus_orb"), "Lotus Orb is personal")
	bot.FindItemSlot = function(_, name)
		return name == "item_urn_of_shadows" and 0 or -1
	end
	T.ok(not S.AllyOwns(bot, "item_spirit_vessel"), "our own Urn into a Vessel")
end)

T.test("generate.js takes the team items out of the same positions the plan gives them to", function()
	local S = load("item_strategy")
	local source = T.read("tools/item-builds/generate.js")
	local fromJs = {}
	for items, positions in string.gmatch(source, "{ items: %[([^%]]*)%], positions: %[([^%]]*)%] }") do
		local names = {}
		for name in string.gmatch(items, '"(item_[%w_]+)"') do
			names[#names + 1] = name
		end
		fromJs[table.concat(names, ",")] = positions
	end
	local count = 0
	for _ in pairs(fromJs) do
		count = count + 1
	end
	T.eq(count, #S.TEAM_FAMILIES, "family count")
	for _, family in ipairs(S.TEAM_FAMILIES) do
		local key = table.concat(family.items, ",")
		T.eq(fromJs[key], table.concat(family.order, ", "), "positions of " .. key)
	end
end)

T.test("low-mana Clarity: only on the real mana pool and with a trained spell that costs mana", function()
	local M = load("mana_rules")
	-- Huskar (datafeed hero 59): every ability costs 0 mana.
	T.ok(not M.WantsClarity(20, 216, { 0, 0, 0, 0 }), "Huskar never")
	T.ok(M.WantsClarity(50, 300, { 0, 90 }), "a caster under 30%")
	T.ok(not M.WantsClarity(200, 300, { 90 }), "enough mana")
	T.ok(not M.WantsClarity(0, 0, { 90 }), "no mana pool")
	T.ok(not M.WantsClarity(10, 300, {}), "nothing trained yet")
end)

T.test("lane observer: skipped beyond our tower while an enemy hero was seen near it", function()
	local R = load("lane_ward_rules")
	local base = { x = -7000, y = -6500 }
	local tower = { x = 5000, y = -6000 }
	local beyond, behind = { x = 6082, y = 344 }, { x = 2000, y = -6200 }
	T.ok(R.BeyondOurTower(beyond, base, { tower }), "in front of the tower")
	T.ok(not R.BeyondOurTower(behind, base, { tower }), "behind the tower")
	T.ok(R.BeyondOurTower(behind, base, {}), "no tower left")
	local push = { { x = 6500, y = 900, ago = 1.5, name = "npc_dota_hero_x" } }
	T.ok(R.SkipPushedSpot(beyond, base, { tower }, push), "Spirit Breaker's spot, game 101")
	T.ok(not R.SkipPushedSpot(behind, base, { tower }, { { x = 2200, y = -6000, ago = 1 } }), "behind our tower")
	T.ok(not R.SkipPushedSpot(beyond, base, { tower }, { { x = 6500, y = 900, ago = 8 } }), "seen 8 s ago")
	T.ok(not R.SkipPushedSpot(beyond, base, { tower }, { { x = 9000, y = 5000, ago = 1 } }), "far away")
end)
