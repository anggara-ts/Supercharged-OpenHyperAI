-- bots/lib/systems/pause_rebuy.lua (#613): the sell-back after a pause, run through PauseRebuy.Tick on the stub.
local T = ...
local Stub = T.stub

local COST = {
	item_boots = 500,
	item_tango = 90,
	item_clarity = 50,
	item_tpscroll = 100,
	item_null_talisman = 505,
	item_magic_wand = 450,
}

local function newItem(name)
	return {
		GetName = function()
			return name
		end,
		IsNull = function()
			return false
		end,
	}
end

-- A bot with a bag (slot -> item name), gold and a fountain distance the test moves. Selling removes the item and pays
-- half its cost, unless sale.fail is set (then the order does nothing).
local function setup(hero, bag, gold)
	local unit = Stub.reset({ hero = hero, time = 1166 })
	GetItemCost = function(name)
		return COST[name] or 0
	end
	local state = { bag = {}, gold = gold, fountain = 5000, sale = {} }
	for slot, name in pairs(bag) do
		state.bag[slot] = newItem(name)
	end
	unit.GetItemInSlot = function(_, slot)
		return state.bag[slot]
	end
	unit.GetGold = function()
		return state.gold
	end
	unit.GetLevel = function()
		return 12
	end
	unit.DistanceFromFountain = function()
		return state.fountain
	end
	unit.DistanceFromSecretShop = function()
		return 6000
	end
	unit.DistanceFromSideShop = function()
		return -2147483648
	end
	unit.ActionImmediate_SellItem = function(_, item)
		if state.sale.fail then
			return
		end
		for slot, it in pairs(state.bag) do
			if it == item then
				state.bag[slot] = nil
				state.gold = state.gold + math.floor((COST[item:GetName()] or 0) / 2)
				state.sold = (state.sold or 0) + 1
				return
			end
		end
	end
	unit.isInLanePhase = false
	unit.purchaseListInReverseOrder = { "item_shivas_guard" }
	return unit, state
end

local function printed(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- PauseDiff's snapshot from before the pause (names without item_), as Watch leaves it on the resume.
local function pause(unit, items, gold)
	unit._pauseDiffPending = { before = { t = 1166, real = 1000, gold = gold, items = items }, at = 1170, paused = 22 }
end

T.test(
	"pause rebuy: game 276 Necrophos, the second Boots and the Tango come by courier and are sold at the fountain",
	function()
		local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
		local unit, state = setup("npc_dota_hero_necrolyte", { [0] = "item_boots", [1] = "item_null_talisman" }, 665)
		pause(unit, { "boots", "null_talisman" }, 1253)
		-- t=1167: the resume; the courier already took the stash (tango, boots), so nothing new is in the slots yet.
		Stub.time = 1167
		PauseRebuy.Tick(unit)
		T.ok(printed("pause%-state paused=22") ~= nil, "pause-state prints on the first think after the pause")
		T.eq(printed("pause%-rebuy"), nil, "nothing to judge before the courier arrives")
		-- t=1170: the courier delivers both into the backpack, far from a shop.
		Stub.time = 1170
		state.bag[6] = newItem("item_boots")
		state.bag[7] = newItem("item_tango")
		state.gold = 667
		PauseRebuy.Tick(unit)
		T.ok(printed("pause%-rebuy boots verdict=sell why=boots%-owned") ~= nil, "the second pair is refused")
		T.ok(printed("pause%-rebuy tango verdict=sell why=starting%-item") ~= nil, "the Tango is refused after laning")
		T.eq(state.sold, nil, "not sold away from a shop")
		-- t=1200: at the fountain. One sale per think, each checked on the next think.
		state.fountain = 0
		for t = 1200, 1204 do
			Stub.time = t
			PauseRebuy.Tick(unit)
		end
		T.eq(state.sold, 2)
		T.ok(printed("pause%-refund sold tango") ~= nil)
		T.ok(printed("pause%-refund sold boots why=boots%-owned slot=6 where=bag") ~= nil, "the backpack copy goes")
		T.eq(state.bag[0]:GetName(), "item_boots", "the pair in use stays")
		T.eq(state.bag[6], nil)
		T.eq(unit._pauseRebuy, nil, "done: the pause's spend is matched and nothing is left to sell")
	end
)

T.test("pause rebuy: a stash sale the courier interrupts is not counted as sold; a script buy is left alone", function()
	local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
	-- Game 276 Earthshaker: a Tango in the stash at the resume; here the pause also bought a TP that is still on the
	-- courier (gold 411 -> 222), so new items are still looked for.
	local unit, state = setup("npc_dota_hero_earthshaker", { [0] = "item_arcane_boots", [9] = "item_tango" }, 222)
	pause(unit, { "arcane_boots" }, 411)
	state.sale.fail = true
	Stub.time = 1167
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-rebuy tango verdict=sell") ~= nil)
	-- The order went to the stash copy; before the next think the courier took it (no gold).
	state.bag[9] = nil
	Stub.time = 1168
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-refund failed tango why=starting%-item slot=9 where=stash moved=yes") ~= nil)
	T.eq(printed("pause%-refund sold"), nil)
	T.eq(#unit._pauseRebuy.queue, 1, "still waiting for the copy")
	-- The script buys a Clarity in the next think (gold drops by 50): that one is the script's, not the pause's.
	state.bag[9] = nil
	state.bag[1] = newItem("item_clarity")
	state.gold = 172
	Stub.time = 1169
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-rebuy clarity verdict=keep why=own%-buy") ~= nil)
	-- The Tango comes back by courier and is sold at the fountain after the retry wait.
	state.sale.fail = false
	state.bag[2] = newItem("item_tango")
	state.fountain = 0
	for t = 1200, 1202 do
		Stub.time = t
		PauseRebuy.Tick(unit)
	end
	T.ok(printed("pause%-refund sold tango") ~= nil)
	T.eq(state.bag[1]:GetName(), "item_clarity", "the script's Clarity stays")
end)

T.test(
	"pause rebuy: live game a1bff8d Dazzle, a courier-late Grenade and Mango are judged on arrival and given up with a reason",
	function()
		local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
		COST.item_blood_grenade = 50
		COST.item_enchanted_mango = 65
		local unit, state = setup("npc_dota_hero_dazzle", { [0] = "item_mekansm", [3] = "item_magic_wand" }, 912)
		unit.purchaseListInReverseOrder = { "item_force_staff", "item_glimmer_cape" }
		pause(unit, { "mekansm", "magic_wand" }, 1026)
		-- t=1728: the resume; the courier took the Grenade and the Mango from the stash in the same think.
		Stub.time = 1728
		PauseRebuy.Tick(unit)
		T.eq(printed("pause%-rebuy"), nil, "nothing in the slots yet")
		-- t=1756: the courier delivers them, 28 s after the resume (inside WINDOW_MAX, the 114 spent still unmatched).
		Stub.time = 1756
		state.bag[5] = newItem("item_enchanted_mango")
		state.bag[7] = newItem("item_blood_grenade")
		state.fountain = 6000
		PauseRebuy.Tick(unit)
		T.ok(printed("pause%-rebuy blood_grenade verdict=sell why=starting%-item .* plan=0") ~= nil)
		T.ok(printed("pause%-rebuy enchanted_mango verdict=sell why=starting%-item .* plan=0") ~= nil)
		-- t=1757: the Grenade leaves the bag; the Mango stays, and no shop is visited in the next 180 s.
		state.bag[7] = nil
		for t = 1757, 1937 do
			Stub.time = t
			PauseRebuy.Tick(unit)
		end
		T.eq(state.sold, nil, "nothing sold away from a shop")
		T.ok(printed("pause%-refund gave%-up blood_grenade why=starting%-item reason=gone held=0 of=1") ~= nil)
		T.ok(
			printed(
				"pause%-refund gave%-up enchanted_mango why=starting%-item reason=no%-shop held=1 of=1 shopThinks=0 nearest=6000"
			) ~= nil
		)
		T.eq(unit._pauseRebuy, nil, "done once both are given up")
	end
)

T.test("pause rebuy: pause-bought Branches are kept while the build still makes a Magic Wand from them", function()
	local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
	COST.item_branches = 55
	-- Live game a1bff8d t=2109 (gold 74 -> 21, Branches in the stash), but with a Magic Wand still in the plan.
	local unit, state = setup("npc_dota_hero_dazzle", { [0] = "item_holy_locket", [9] = "item_branches" }, 21)
	unit.purchaseListInReverseOrder = { "item_glimmer_cape", "item_magic_wand" }
	pause(unit, { "holy_locket" }, 74)
	Stub.time = 2109
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-rebuy branches verdict=keep why=build%-needs .* plan=2") ~= nil, "the wand needs two Branches")
	T.eq(state.sold, nil)
	-- Without the wand in the plan the same buy is sold from the stash.
	local unit2, state2 = setup("npc_dota_hero_dazzle", { [0] = "item_holy_locket", [9] = "item_branches" }, 21)
	unit2.purchaseListInReverseOrder = { "item_glimmer_cape" }
	pause(unit2, { "holy_locket" }, 74)
	Stub.time = 2109
	PauseRebuy.Tick(unit2)
	T.ok(printed("pause%-rebuy branches verdict=sell why=starting%-item .* plan=0") ~= nil)
	Stub.time = 2110
	PauseRebuy.Tick(unit2)
	T.eq(state2.sold, 1)
	T.ok(printed("pause%-refund sold branches why=starting%-item slot=9 where=stash") ~= nil)
end)

T.test("pause rebuy: game 339 Dazzle, the courier waits and the Crown and Branches are sold from the stash", function()
	local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
	COST.item_crown = 450
	COST.item_branches = 55
	local unit, state = setup("npc_dota_hero_dazzle", { [0] = "item_holy_locket" }, 609)
	unit.purchaseListInReverseOrder = { "item_force_staff", "item_glimmer_cape" }
	local real = 3000
	RealTime = function()
		return real
	end
	-- The courier thinks before the pause (t=2008), then 17 s of real time pass with game time stopped.
	Stub.time = 2008
	T.eq(PauseRebuy.CourierWait(unit), false, "no pause yet")
	-- t=2025: the resume. The pause bought a Crown and Branches (gold 609 -> 106); they are in the stash.
	Stub.time = 2025
	real = 3000 + 17 + 17
	state.bag[9] = newItem("item_crown")
	state.bag[10] = newItem("item_branches")
	state.gold = 106
	T.eq(PauseRebuy.CourierWait(unit), true, "the courier waits")
	T.ok(printed("%[SHy%-COURIER%] t=2025 dazzle pause%-wait paused=17 secs=3 stash=2") ~= nil)
	-- The purchase think: both refused, the Crown as not-in-plan, the Branches as a starting item.
	pause(unit, { "holy_locket" }, 609)
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-rebuy crown verdict=sell why=not%-in%-plan cost=450 .* plan=0") ~= nil)
	T.ok(printed("pause%-rebuy branches verdict=sell why=starting%-item .* plan=0") ~= nil)
	-- One stash sale per think, each checked on the next think, while the courier still waits.
	for _, t in ipairs({ 2026, 2027 }) do
		Stub.time = t
		real = real + 1
		T.eq(PauseRebuy.CourierWait(unit), true, "still waiting at " .. t)
		PauseRebuy.Tick(unit)
	end
	T.eq(state.sold, 2, "both sold from the stash, away from a shop")
	T.ok(printed("pause%-refund sold crown why=not%-in%-plan slot=9 where=stash") ~= nil)
	T.ok(printed("pause%-refund sold branches why=starting%-item slot=10 where=stash") ~= nil)
	-- t=2028: the wait ends.
	Stub.time = 2028
	real = real + 1
	T.eq(PauseRebuy.CourierWait(unit), false)
	T.ok(printed("pause%-wait done stash=0") ~= nil)
	Stub.time = 2028.5
	real = real + 0.5
	T.eq(PauseRebuy.CourierWait(unit), false, "no second done line")
end)

T.test("pause rebuy: game 339 Earthshaker, the pause's Belt of Strength goes with the second Boots", function()
	local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
	COST.item_belt_of_strength = 450
	COST.item_arcane_boots = 1400
	-- t=1729: gold 1071 -> 122 for Boots and a Belt of Strength, Arcane Boots owned, building Kaya.
	local unit, state = setup(
		"npc_dota_hero_earthshaker",
		{ [0] = "item_arcane_boots", [9] = "item_boots", [10] = "item_belt_of_strength" },
		122
	)
	unit.purchaseListInReverseOrder = { "item_kaya" }
	pause(unit, { "arcane_boots" }, 1071)
	Stub.time = 1729
	PauseRebuy.Tick(unit)
	T.ok(printed("pause%-rebuy belt_of_strength verdict=sell why=not%-in%-plan cost=450 .* plan=0") ~= nil)
	T.ok(printed("pause%-rebuy boots verdict=sell why=boots%-owned") ~= nil)
	for t = 1730, 1731 do
		Stub.time = t
		PauseRebuy.Tick(unit)
	end
	T.eq(state.sold, 2)
	T.eq(state.bag[0]:GetName(), "item_arcane_boots", "the pair in use stays")
end)
