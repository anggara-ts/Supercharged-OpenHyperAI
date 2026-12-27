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
	-- Only the part the drop pays for.
	T.eq(#R.Bought({ "boots", "mantle" }, 800, 650, costOf), 1)
	-- The seen buys explain Necrophos' spend; Sniper's Tango went on the courier unseen (553 -> 465).
	T.eq(R.Unseen(1253, 665, bought), 0)
	T.eq(R.Unseen(553, 465, {}), 88)
	T.eq(R.Unseen(800, 810, {}), 0, "income, no spend")
end)
