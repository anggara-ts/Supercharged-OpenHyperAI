-- item_purchase_generic.lua buys every part an item needs, also a part the bot already holds one of (#38).
-- Game 055: Weaver held a Magic Stick and one Iron Branch, bought the Magic Wand recipe and never the second
-- Branch (7.42: Magic Wand = Magic Stick + 2 Iron Branches + recipe), so the Wand never formed.
local T = ...
local Stub = T.stub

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
