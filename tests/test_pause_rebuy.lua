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
