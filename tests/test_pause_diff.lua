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
