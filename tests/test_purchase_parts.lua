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
