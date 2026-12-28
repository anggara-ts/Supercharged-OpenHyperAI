-- item_purchase_generic.lua buys every part an item needs, also a part the bot already holds one of (#38).
-- Game 055: Weaver held a Magic Stick and one Iron Branch, bought the Magic Wand recipe and never the second
-- Branch (7.42: Magic Wand = Magic Stick + 2 Iron Branches + recipe), so the Wand never formed.
local T = ...
local Stub = T.stub

-- #15 (games 131-132): Dazzle's Nothl Projection starts a second Dazzle script instance, and that instance tried
-- to buy all game (270 `[SHy-BUY] ... buy-failed` lines). A second Dazzle unit of the same player, not the team
-- member, buys nothing; the main Dazzle, in the same game, still buys.
T.test("purchase: a second Dazzle unit of the same player buys nothing, the main Dazzle still buys", function()
	local main = Stub.reset({ hero = "npc_dota_hero_dazzle", slot = 5 })
	local extra = Stub.newUnit({
		name = "npc_dota_hero_dazzle",
		team = main:GetTeam(),
		pid = main:GetPlayerID(),
		loc = main:GetLocation(),
	})
	local bought = { main = 0, extra = 0 }
	for key, unit in pairs({ main = main, extra = extra }) do
		unit.GetGold = function()
			return 5000
		end
		unit.ActionImmediate_PurchaseItem = function()
			bought[key] = bought[key] + 1
			return 0
		end
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads for the main Dazzle: " .. tostring(err))
	local mainThink = _G.ItemPurchaseThink
	Stub.bot = extra
	ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads for the second Dazzle: " .. tostring(err))
	local extraThink = _G.ItemPurchaseThink
	for _ = 1, 40 do
		Stub.time = Stub.time + 1
		Stub.bot = main
		pcall(mainThink)
		Stub.bot = extra
		pcall(extraThink)
	end
	Stub.bot = main
	T.eq(bought.extra, 0, "the second Dazzle orders no purchase")
	T.ok(bought.main > 0, "the main Dazzle still buys: " .. bought.main)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.ok(not Fu.IsExtraHeroInstance(main, "test"), "the team member is not an extra instance")
	local logged = false
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-INSTANCE]", 1, true) and string.find(line, "dazzle second-instance", 1, true) then
			logged = true
		end
	end
	T.ok(logged, "[SHy-INSTANCE] dazzle second-instance is printed")
end)

-- Weaver pos 4 with her start kit in the bag (one Branch, a Magic Stick) and gold for the rest; runs the buy
-- think until it stops buying and returns what it bought.
local function buyAfterStart(held)
	local unit = Stub.reset({ hero = "npc_dota_hero_weaver", slot = 4 })
	local bag = {}
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
			GetCurrentCharges = function()
				return 1
			end,
		}
	end
	for slot, name in ipairs(held) do
		bag[slot - 1] = newItem(name)
	end
	local bought = {}
	unit.GetItemInSlot = function(_, slot)
		return bag[slot]
	end
	unit.FindItemSlot = function(_, name)
		for slot = 0, 16 do
			if bag[slot] ~= nil and bag[slot]:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.GetGold = function()
		return 5000
	end
	unit.ActionImmediate_PurchaseItem = function(_, name)
		bought[#bought + 1] = name
		for slot = 0, 8 do
			if bag[slot] == nil then
				bag[slot] = newItem(name)
				break
			end
		end
		return 0
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	for _ = 1, 60 do
		Stub.time = Stub.time + 1
		pcall(_G.ItemPurchaseThink)
	end
	return bought
end

-- #52 (maintainer, 2026-12-13: "so first 5 seconds of the game can use full ticks, after that throttle to 1 second"):
-- the think runs on every frame for 5 s from the bot's first think, where the starting kit is bought, and far less
-- often after (bots/lib/systems/purchase_rules.lua).
T.test("purchase: a pos 5 buys its whole starting kit in its first 5 s, and the think slows down after", function()
	local unit = Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, time = -90 })
	local bag = {}
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
			GetCurrentCharges = function()
				return 1
			end,
		}
	end
	unit.GetItemInSlot = function(_, slot)
		return bag[slot]
	end
	unit.FindItemSlot = function(_, name)
		for slot = 0, 16 do
			if bag[slot] ~= nil and bag[slot]:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.GetGold = function()
		return 5000
	end
	local bought = {}
	unit.ActionImmediate_PurchaseItem = function(_, name)
		bought[#bought + 1] = { name = name, t = Stub.time }
		for slot = 0, 8 do
			if bag[slot] == nil then
				bag[slot] = newItem(name)
				break
			end
		end
		return 0
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	local runsIn, runsAfter = 0, 0
	local lastRun = nil
	for _ = 1, 300 do -- 10 s
		Stub.time = Stub.time + 1 / 30
		pcall(_G.ItemPurchaseThink)
		if unit.lastItemPurchaseFrameProcessTime ~= lastRun then
			lastRun = unit.lastItemPurchaseFrameProcessTime
			if Stub.time < -85 then
				runsIn = runsIn + 1
			else
				runsAfter = runsAfter + 1
			end
		end
	end
	-- The kit: the first five entries of the hero's buy list, as their basic items.
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local buyList = require(GetScriptDirectory() .. "/heroes/hero_lion").sBuyList
	T.eq(buyList[1], "item_tango", "the list starts with the kit")
	local owed = {}
	for i = 1, 5 do
		for _, part in ipairs(Item.GetBasicItems({ buyList[i] })) do
			owed[part] = (owed[part] or 0) + 1
		end
	end
	local seen = {}
	for _, buy in ipairs(bought) do
		seen[#seen + 1] = string.format("%s@%.1f", buy.name, buy.t)
		if buy.t < -85 and (owed[buy.name] or 0) > 0 then
			owed[buy.name] = owed[buy.name] - 1
		end
	end
	for name, left in pairs(owed) do
		T.eq(left, 0, name .. " bought in the first 5 s: " .. table.concat(seen, ","))
	end
	T.ok(runsIn >= 140, "every frame in the first 5 s, ran " .. runsIn)
	T.ok(runsAfter >= 4 and runsAfter <= 21, "at most 4 times a second after, ran " .. runsAfter)
end)

T.test("purchase: a Magic Wand with one Branch held buys the second Branch before the recipe", function()
	local bought =
		buyAfterStart({ "item_tango", "item_blood_grenade", "item_branches", "item_circlet", "item_magic_stick" })
	local seen = table.concat(bought, ",")
	local branch, recipe = nil, nil
	for index, name in ipairs(bought) do
		if name == "item_branches" and branch == nil then
			branch = index
		end
		if name == "item_recipe_magic_wand" and recipe == nil then
			recipe = index
		end
	end
	T.ok(recipe ~= nil, "the recipe is bought: " .. seen)
	T.ok(branch ~= nil and branch < recipe, "a second Branch before the recipe: " .. seen)
end)

-- #15 (game 276, t=1204): Necrophos held two plain Boots, sold one at the fountain and still printed sell-failed,
-- because the check one second later found the other pair. Two pairs, an empty plan, the bot in its fountain: the
-- spare pair is sold; sell-failed prints only when the sale did not go through.
local function sellSecondBoots(sellWorks, locked)
	local unit = Stub.reset({ hero = "npc_dota_hero_necrolyte", slot = 1 })
	local bag = {}
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
			GetCurrentCharges = function()
				return 1
			end,
		}
	end
	bag[0] = newItem("item_boots")
	bag[4] = newItem("item_boots")
	unit.GetItemInSlot = function(_, slot)
		return bag[slot]
	end
	unit.FindItemSlot = function(_, name)
		for slot = 0, 16 do
			if bag[slot] ~= nil and bag[slot]:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.DistanceFromFountain = function()
		return 0
	end
	local sold = 0
	unit.ActionImmediate_SellItem = function(_, item)
		sold = sold + 1
		if sellWorks then
			for slot = 0, 16 do
				if bag[slot] == item then
					bag[slot] = nil
				end
			end
		end
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	unit.purchaseListInReverseOrder = {}
	unit.currBuyingItemInPurchaseList = nil
	if locked then
		unit._roshKeep = { item_boots = Stub.time + 600 }
	end
	Stub.printed = {}
	for _ = 1, 3 do
		Stub.time = Stub.time + 1.1
		pcall(_G.SellMarkedItems)
	end
	local failed, soldLines = 0, 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "sell-failed boots", 1, true) then
			failed = failed + 1
		end
		-- Game 283: a sale printed nothing, so a Boots that went missing could not be traced.
		if
			string.find(line, "[SHy-ITEM]", 1, true) and string.find(line, "sold boots why=extra held=2->1", 1, true)
		then
			soldLines = soldLines + 1
		end
	end
	local held = 0
	for slot = 0, 16 do
		if bag[slot] ~= nil then
			held = held + 1
		end
	end
	return sold, failed, held, soldLines
end

T.test("purchase: selling one of two plain Boots is not logged as sell-failed", function()
	local sold, failed, held, soldLines = sellSecondBoots(true)
	T.eq(sold, 1, "one sell order")
	T.eq(held, 1, "one pair is kept")
	T.eq(failed, 0, "no sell-failed line after the sale went through")
	T.eq(soldLines, 1, "one sold line for the sale")
end)

T.test("purchase: a sale that does not go through still prints sell-failed", function()
	local sold, failed, held, soldLines = sellSecondBoots(false)
	T.eq(sold, 1, "one sell order, then the 30 s block")
	T.eq(held, 2, "both pairs still held")
	T.eq(failed, 1, "one sell-failed line")
	T.eq(soldLines, 0, "no sold line for a sale that failed")
end)

-- Games 279 and 280: an item locked for the Aegis (bot._roshKeep) was ordered sold, the sell wrapper refused it, and a
-- sell-failed line followed one second later. A locked item gets no sell order at all.
T.test("purchase: an item locked for the Aegis gets no sell order and no sell-failed", function()
	local sold, failed, held = sellSecondBoots(false, true)
	T.eq(sold, 0, "no sell order while locked")
	T.eq(held, 2, "both pairs still held")
	T.eq(failed, 0, "no sell-failed line")
end)
