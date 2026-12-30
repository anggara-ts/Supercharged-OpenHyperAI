-- bots/lib/systems/pause_diff.lua (#15): what a pause changes in a bot's items.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/pause_diff")
end

T.test("pause diff: a pause is a think gap with much more real time than game time", function()
	local R = load()
	T.eq(R.IsPause(39, 0.03), true, "game 091: a 39 s pause")
	T.eq(R.IsPause(0.4, 0.4), false, "a normal think")
	T.eq(R.IsPause(1.2, 0.1), false, "a short hitch")
	T.eq(R.IsPause(nil, 0), false)
end)

T.test("pause diff: new and gone items are counted as multisets", function()
	local R = load()
	-- Game 091, about 14:30: Zeus got a Mantle and a Mango in the stash with no buy.
	local added, gone = R.Changes({ "boots", "magic_wand", "null_talisman" }, {
		"boots",
		"magic_wand",
		"null_talisman",
		"mantle",
		"enchanted_mango",
	})
	T.eq(table.concat(added, ","), "enchanted_mango,mantle")
	T.eq(#gone, 0)
	-- A second pair of boots is new even though he had boots.
	added = R.Changes({ "boots" }, { "boots", "boots" })
	T.eq(table.concat(added, ","), "boots")
	-- An item used up during the pause shows as gone.
	local _, gone2 = R.Changes({ "tango", "clarity" }, { "tango" })
	T.eq(table.concat(gone2, ","), "clarity")
end)

T.test("pause diff: the new items the gold drop pays for are buys", function()
	local R = load()
	local costs = { boots = 500, tango = 90, tpscroll = 100, mantle = 140 }
	local costOf = function(name)
		return costs[name] or 0
	end
	-- Game 276, t=1166 (22 s pause): Necrophos 1253 -> 665 gold at the resume, new Boots and Tango.
	local bought = R.Bought({ "boots", "tango" }, 1253, 665, costOf)
	T.eq(#bought, 2)
	T.eq(bought[1].name, "boots")
	T.eq(bought[2].cost, 90)
	-- Puck 259 -> 160 for a 100-gold TP: a few gold short is still a buy.
	T.eq(#R.Bought({ "tpscroll" }, 259, 160, costOf), 1)
	-- No gold spent: a courier delivery or a pickup, not a buy.
	T.eq(#R.Bought({ "mantle" }, 800, 810, costOf), 0)
	-- Headless game 305, t=-87: gold 600 -> 600 at the resume; the starting buys came after it, by the scripts. A
	-- 50-gold item fits the slack but no gold dropped, so it is not a pause buy.
	costs.blood_grenade = 50
	T.eq(#R.Bought({ "blood_grenade", "branches", "tango" }, 600, 600, costOf), 0)
	-- Only the part the drop pays for.
	T.eq(#R.Bought({ "boots", "mantle" }, 800, 650, costOf), 1)
	-- The seen buys explain Necrophos' spend; Sniper's Tango went on the courier unseen (553 -> 465).
	T.eq(R.Unseen(1253, 665, bought), 0)
	T.eq(R.Unseen(553, 465, {}), 88)
	T.eq(R.Unseen(800, 810, {}), 0, "income, no spend")
end)

T.test("pause diff: a recipe upgrade made in the pause is priced at its recipe, not the full item", function()
	local R = load()
	-- items.txt (2026-12-11): item_travel_boots 2500 = item_boots + item_recipe_travel_boots (2000);
	-- item_travel_boots_2 4500 = item_travel_boots + item_recipe_travel_boots.
	local costs = { boots = 500, travel_boots = 2500, travel_boots_2 = 4500, recipe_travel_boots = 2000, mantle = 140 }
	local recipes = {
		travel_boots = { "boots", "recipe_travel_boots" },
		travel_boots_2 = { "travel_boots", "recipe_travel_boots" },
	}
	local costOf = function(name)
		return costs[name] or 0
	end
	local partsOf = function(name)
		return recipes[name]
	end
	-- Game 283, t=2211: Necrophos 2551 -> 553 at the resume, new Boots of Travel 2, his Boots of Travel gone.
	local bought = R.Bought({ "travel_boots_2" }, 2551, 553, costOf, { "travel_boots" }, partsOf)
	T.eq(#bought, 1)
	T.eq(bought[1].name, "travel_boots_2")
	T.eq(bought[1].cost, 2000)
	T.eq(bought[1].upgrade, "travel_boots")
	T.eq(R.Unseen(2551, 553, bought), 0, "the upgrade explains the drop")
	-- Without the gone items (the old call) the full 4500 is over the drop: not a buy.
	T.eq(#R.Bought({ "travel_boots_2" }, 2551, 553, costOf), 0)
	-- Both levels in one pause: the plain Boots, two recipes (4000).
	bought = R.Bought({ "travel_boots_2" }, 4100, 100, costOf, { "boots" }, partsOf)
	T.eq(#bought, 1)
	T.eq(bought[1].cost, 4000)
	T.eq(bought[1].upgrade, "boots")
	-- An upgrade with no gold spent (the recipe was already in the stash) is not a buy, and the gone part stays for
	-- the next new item.
	T.eq(#R.Bought({ "travel_boots_2" }, 900, 910, costOf, { "travel_boots" }, partsOf), 0)
	-- A gone item that is not a part changes nothing: Mantle bought, Clarity drunk.
	bought = R.Bought({ "mantle" }, 800, 660, costOf, { "clarity" }, partsOf)
	T.eq(#bought, 1)
	T.eq(bought[1].cost, 140)
	T.eq(bought[1].upgrade, nil)
end)

T.test("pause diff: a buy into a stack already held counts by its charges (StackBuys)", function()
	local R = load()
	-- items.txt (2026-12-11): item_tango ItemInitialCharges 3, item_clarity 1; Magic Stick does not stack.
	local perBuy = { tango = 3, clarity = 1 }
	local of = function(name)
		return perBuy[name]
	end
	-- Game 314, t=-73: Earthshaker 95 -> 5 gold and no new item; his Tango 3 -> 6 charges is one Tango bought.
	local buys = R.StackBuys({ tango = 3, clarity = 1 }, { tango = 6, clarity = 1 }, of)
	T.eq(buys.tango, 1)
	T.eq(buys.clarity, nil, "no clarity charge gained")
	-- Two Tangoes into one stack; a charge eaten (3 -> 2) is no buy; a stick's charges are never counted.
	T.eq(R.StackBuys({ tango = 3 }, { tango = 9 }, of).tango, 2)
	T.eq(R.StackBuys({ tango = 3 }, { tango = 2 }, of).tango, nil)
	T.eq(R.StackBuys({ magic_stick = 2 }, { magic_stick = 10 }, of).magic_stick, nil)
	-- A Tango with no stack before (a new copy) counts too; Merge keeps the larger of names and charges.
	T.eq(R.StackBuys({}, { tango = 3 }, of).tango, 1)
end)

T.test("pause diff: the resume and the settled reads are merged, stacks included (Merge)", function()
	local R = load()
	local perBuy = { tango = 3 }
	local of = function(name)
		return perBuy[name]
	end
	local costs = { boots = 500, blades_of_attack = 450, tango = 90 }
	local costOf = function(name)
		return costs[name] or 0
	end
	-- Game 314, t=2214: Bloodseeker 1891 -> 942; the resume read had Blades and Boots new, the settled one only the
	-- Blades (#613 sold the Boots from the stash at t=2215). Both are buys and nothing is unseen.
	local before = { items = { "phase_boots", "maelstrom" }, charges = {} }
	local added, gone, seen = R.Merge(before, {
		{ tag = "resume", items = { "phase_boots", "maelstrom", "blades_of_attack", "boots" }, charges = {} },
		{ tag = "settled", items = { "phase_boots", "maelstrom", "blades_of_attack" }, charges = {} },
	}, of)
	T.eq(table.concat(added, ","), "blades_of_attack,boots")
	T.eq(#gone, 0)
	T.eq(seen.boots, "resume")
	T.eq(seen.blades_of_attack, "resume+settled")
	local bought = R.Bought(added, 1891, 942, costOf, gone)
	T.eq(#bought, 2)
	T.eq(R.Unseen(1891, 942, bought), 0, "the Boots no longer read as unseen spend")
	-- Two copies in one read and one in the other: two, not three.
	added = R.Merge({ items = {} }, {
		{ tag = "resume", items = { "boots", "boots" } },
		{ tag = "settled", items = { "boots" } },
	}, of)
	T.eq(#added, 2)
	-- Game 314, t=-73: Earthshaker's Tango 3 -> 6 charges, no new name: one Tango, seen by its charges.
	before = { items = { "tango", "magic_stick" }, charges = { tango = 3 } }
	added, gone, seen = R.Merge(before, {
		{ tag = "resume", items = { "tango", "magic_stick" }, charges = { tango = 6 } },
		{ tag = "settled", items = { "tango", "magic_stick" }, charges = { tango = 6 } },
	}, of)
	T.eq(table.concat(added, ","), "tango")
	T.eq(seen.tango, "resume+settled+stack")
	bought = R.Bought(added, 95, 5, costOf, gone)
	T.eq(#bought, 1)
	T.eq(R.Unseen(95, 5, bought), 0)
	-- A new Tango copy (3 charges) next to the held one: one buy, not two (names and charges agree).
	local copyAdded, _, copySeen = R.Merge(before, {
		{ tag = "settled", items = { "tango", "tango", "magic_stick" }, charges = { tango = 6 } },
	}, of)
	T.eq(#copyAdded, 1)
	T.eq(copySeen.tango, "settled")
	-- A snapshot without charges (no stack read): names only.
	added = R.Merge({ items = { "tango" } }, { { tag = "settled", items = { "tango" }, charges = { tango = 6 } } }, of)
	T.eq(#added, 0)
	-- Gone items merge as the most copies one read missed (a recipe upgrade's parts).
	local _, upgradeGone = R.Merge({ items = { "maelstrom", "hyperstone" } }, {
		{ tag = "resume", items = { "mjollnir" } },
		{ tag = "settled", items = { "mjollnir" } },
	}, of)
	T.eq(table.concat(upgradeGone, ","), "hyperstone,maelstrom")
end)

T.test("pause diff: the stackable table comes from the game files", function()
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	-- items.txt (2026-12-11): ItemStackable 1 with ItemInitialCharges; Bottle and Magic Stick do not stack.
	T.eq(GameValues.ItemStack.item_tango, 3)
	T.eq(GameValues.ItemStack.item_clarity, 1)
	T.eq(GameValues.ItemStack.item_bottle, nil)
	T.eq(GameValues.ItemStack.item_magic_stick, nil)
end)
