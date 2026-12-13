-- #15: bots/lib/systems/swap_rules.lua (backpack pulls the engine undoes) and Item.PartsToBuy (a built part of a held
-- recipe is bought as its basic parts).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/swap_rules")
end

T.test("swap rules: Dust, Clarity or a lotus into an occupied main slot is an undone pull", function()
	local R = rules()
	-- Game 062 t=2016: Dazzle's Dust (slot 8) for a Headdress (slot 1), reverted 2s later.
	local pulled, occupant = R.UndonePull(8, "item_dust", 1, "item_headdress")
	T.eq(pulled, "item_dust", "dust pulled")
	T.eq(occupant, "item_headdress", "headdress in the main slot")
	-- The same swap with the slots the other way round.
	T.eq(R.UndonePull(2, "item_magic_wand", 7, "item_clarity"), "item_clarity", "clarity, slots reversed")
	T.eq(R.UndonePull(6, "item_famango", 5, "item_great_famango"), "item_famango", "lotus onto a lotus")
	-- An Observer Ward costs nothing and the Clarity still came back (two pull-checks).
	T.eq(R.UndonePull(6, "item_clarity", 0, "item_ward_observer"), "item_clarity", "clarity onto a ward")
end)

T.test("swap rules: pulls the engine keeps, and swaps of other items, are left alone", function()
	local R = rules()
	-- Every pull into an empty main slot stayed (game 049 t=2345 Tinker, game 054 t=800 Omniknight).
	T.eq(R.UndonePull(6, "item_famango", 3, nil), nil, "lotus into an empty slot")
	T.eq(R.UndonePull(7, "item_dust", 4, nil), nil, "dust into an empty slot")
	-- Items with their own rules.
	T.eq(R.UndonePull(6, "item_foragers_health", 1, "item_headdress"), nil, "forage mushroom")
	T.eq(R.UndonePull(6, "item_blood_grenade", 0, "item_tango"), nil, "grenade")
	T.eq(R.UndonePull(6, "item_roshans_banner", 2, "item_blink"), nil, "banner")
	-- Main to main and backpack to backpack.
	T.eq(R.UndonePull(1, "item_dust", 2, "item_magic_wand"), nil, "main to main")
	T.eq(R.UndonePull(6, "item_dust", 7, "item_clarity"), nil, "backpack to backpack")
	-- Parking a main item into the backpack is not a pull of the listed items.
	T.eq(R.UndonePull(1, "item_ward_observer", 6, "item_tango"), nil, "ward parked for a tango")
end)

-- Blood Grenade against Iron Branch (game 132; items.txt: grenade ItemCost 50, branch 55).
T.test("swap rules: before 12:00 a branch reads below the Blood Grenade for every cheapest-slot picker", function()
	local R = rules()
	T.ok(R.SwapOutValue("item_branches", 300, 55) < R.SwapOutValue("item_blood_grenade", 300, 50), "5:00")
	T.ok(R.SwapOutValue("item_branches", -60, 55) < R.SwapOutValue("item_blood_grenade", -60, 50), "pregame")
	T.eq(R.SwapOutValue("item_branches", 300, 55), 49, "the maintainer's 49")
	-- From 12:00 the grenade is dead weight and the real costs apply.
	T.ok(R.SwapOutValue("item_branches", 720, 55) > R.SwapOutValue("item_blood_grenade", 720, 50), "12:00")
	T.eq(R.SwapOutValue("item_magic_stick", 300, 200), 200, "other items keep their cost")
end)

local SUPPORT_MAIN = {
	[0] = "item_tango",
	[1] = "item_blood_grenade",
	[2] = "item_branches",
	[3] = "item_branches",
	[4] = "item_magic_stick",
	[5] = "item_faerie_fire",
}

T.test("swap rules: the guard parks a branch when the grenade sits in a full main inventory", function()
	local R = rules()
	T.eq(R.GuardOutSlot(SUPPORT_MAIN, -32), 2, "game 132 t=-32: the first branch")
	local open = { [0] = "item_tango", [1] = "item_blood_grenade", [2] = "item_branches" }
	T.eq(R.GuardOutSlot(open, -32), nil, "a free main slot: nothing to do")
	local noBranch = {
		[0] = "item_tango",
		[1] = "item_blood_grenade",
		[2] = "item_wind_lace",
		[3] = "item_circlet",
		[4] = "item_magic_stick",
		[5] = "item_faerie_fire",
	}
	T.eq(R.GuardOutSlot(noBranch, 100), nil, "no branch: nothing is parked")
	T.eq(R.GuardOutSlot(SUPPORT_MAIN, 720), nil, "12:00: off")
	T.eq(R.BuyNeedsSlot("item_ward_sentry", SUPPORT_MAIN), true, "a first ward needs a slot")
	local withWard = { [0] = "item_ward_observer" }
	T.eq(R.BuyNeedsSlot("item_ward_sentry", withWard), false, "a ward stacks with a ward")
	T.eq(R.BuyNeedsSlot("item_recipe_magic_wand", SUPPORT_MAIN), false, "a recipe combines")
	T.eq(R.BuyNeedsSlot("item_tpscroll", SUPPORT_MAIN), false, "the TP scroll has its own slot")
end)

T.test("swap rules: the fallback takes a branch, then Faerie Fire, then a spare Tango", function()
	local R = rules()
	local main = {
		[0] = "item_tango",
		[1] = "item_ward_dispenser",
		[2] = "item_branches",
		[3] = "item_branches",
		[4] = "item_magic_stick",
		[5] = "item_faerie_fire",
	}
	T.eq(R.RestoreOutSlot(main, -33), 2, "a branch first")
	main[2], main[3] = "item_clarity", "item_wind_lace"
	T.eq(R.RestoreOutSlot(main, 100), 5, "no branch: Faerie Fire")
	main[5] = "item_tango"
	T.eq(R.RestoreOutSlot(main, 100), 5, "a second Tango stack")
	main[5] = "item_boots"
	T.eq(R.RestoreOutSlot(main, 100), nil, "never the stick, the ward, boots or a single Tango")
	main[5] = nil
	T.eq(R.RestoreOutSlot(main, 100), nil, "a free main slot: the game moves the grenade up by itself")
	T.eq(R.RestoreOutSlot(SUPPORT_MAIN, 720), nil, "12:00: off")
end)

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
		IsPassive = function()
			return true
		end,
		GetCooldown = function()
			return 0
		end,
	}
end

-- A support with a real bag: swaps and purchases change it (set on the unit class before the scripts load, so the
-- swap and purchase wrappers in global_overrides.lua sit in front of them as in game).
local function supportWithBag(time, main, pack)
	local unit = T.stub.reset({ hero = "npc_dota_hero_dazzle", slot = 5, time = time })
	for slot = 0, 5 do
		unit._items[slot] = main[slot] ~= nil and newItem(main[slot]) or nil
	end
	for slot = 6, 8 do
		unit._items[slot] = pack[slot] ~= nil and newItem(pack[slot]) or nil
	end
	unit.FindItemSlot = function(self, name)
		for slot = 0, 16 do
			local item = self._items[slot]
			if item ~= nil and item:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.GetGold = function()
		return 0
	end
	CDOTA_Bot_Script.ActionImmediate_SwapItems = function(self, slotA, slotB)
		self._items[slotA], self._items[slotB] = self._items[slotB], self._items[slotA]
	end
	CDOTA_Bot_Script.ActionImmediate_PurchaseItem = function(self, name)
		for slot = 0, 8 do
			if self._items[slot] == nil then
				self._items[slot] = newItem(name)
				return 0
			end
		end
		return 0
	end
	return unit
end

local function slotName(unit, slot)
	local item = unit._items[slot]
	return item ~= nil and item:GetName() or "-"
end

T.test("grenade guard: a ward bought into a full main inventory takes a branch's slot, not the grenade's", function()
	local unit = supportWithBag(-32, SUPPORT_MAIN, {})
	require(GetScriptDirectory() .. "/lib/systems/item")
	unit:ActionImmediate_PurchaseItem("item_ward_sentry")
	T.eq(unit:FindItemSlot("item_blood_grenade"), 1, "the grenade stays in main")
	T.eq(slotName(unit, 2), "item_ward_sentry", "the ward takes the branch's slot")
	T.eq(slotName(unit, 6), "item_branches", "the branch is parked in the backpack")
end)

T.test("grenade guard: a courier bringing a free Observer Ward parks a branch, and the ward takes its slot", function()
	local unit = supportWithBag(200, SUPPORT_MAIN, {})
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	-- PreferBloodGrenadeOverBranch records the grenade's slot; the courier value stays 0 (an Observer Ward costs 0).
	unit._grenadeLastSlot = 1
	local courier = T.stub.newUnit({
		name = "npc_dota_courier",
		team = unit:GetTeam(),
		hero = false,
		loc = Vector(unit._loc.x + 200, unit._loc.y, 0),
	})
	courier._items[0] = newItem("item_ward_observer")
	unit.theCourier = courier
	rawset(_G, "GetCourierState", function()
		return COURIER_STATE_DELIVERING_ITEMS
	end)
	Item.GrenadeGuard.Courier(unit)
	T.eq(slotName(unit, 6), "item_branches", "the branch is parked before the hand-over")
	T.eq(unit:FindItemSlot("item_blood_grenade"), 1, "the grenade stays in main")
	-- The hand-over: the ward lands in the freed slot, and the next frame's check reads the outcome.
	unit._items[2], courier._items[0] = courier._items[0], nil
	T.stub.time = T.stub.time + 0.6
	Item.GrenadeGuard.Courier(unit)
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "grenade-guard", 1, true) and string.find(printed, "why=courier", 1, true) then
			line = printed
		end
	end
	T.ok(line ~= nil and string.find(line, "result=ok", 1, true) ~= nil, "guard line: " .. tostring(line))
end)

T.test("grenade fallback: a grenade in the backpack comes back over a branch away from enemies", function()
	local main = {
		[0] = "item_tango",
		[1] = "item_ward_dispenser",
		[2] = "item_branches",
		[3] = "item_branches",
		[4] = "item_magic_stick",
		[5] = "item_faerie_fire",
	}
	local unit = supportWithBag(100, main, { [6] = "item_blood_grenade" })
	local ok, err = T.stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	local firstError = nil
	for _ = 1, 8 do
		T.stub.time = T.stub.time + 1
		local okThink, thinkErr = pcall(_G.ItemPurchaseThink)
		if not okThink and firstError == nil then
			firstError = tostring(thinkErr)
		end
	end
	local note = " (think error: " .. tostring(firstError) .. ")"
	T.eq(unit:FindItemSlot("item_blood_grenade"), 2, "the grenade is back in main" .. note)
	T.eq(slotName(unit, 6), "item_branches", "a branch went to the backpack, not the stick or the ward" .. note)
	T.eq(slotName(unit, 4), "item_magic_stick", "the stick stays" .. note)
end)

T.test("purchase: a missing Urn for a held Spirit Vessel recipe is bought as its parts", function()
	T.stub.reset({ hero = "npc_dota_hero_chen", slot = 4 })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local parts = Item.PartsToBuy("item_urn_of_shadows")
	local seen = table.concat(parts, ",")
	local has = {}
	for _, part in ipairs(parts) do
		has[part] = true
	end
	-- 7.42 item_recipe_urn_of_shadows: Sobi Mask, Ring of Protection, Circlet, and the recipe.
	T.ok(not has.item_urn_of_shadows, "the Urn itself is not bought: " .. seen)
	T.ok(has.item_sobi_mask and has.item_ring_of_protection and has.item_circlet, "its parts are: " .. seen)
	T.eq(parts[#parts], "item_recipe_urn_of_shadows", "recipe last: " .. seen)
	-- A basic part stays as it is.
	local diadem = Item.PartsToBuy("item_diadem")
	T.eq(#diadem, 1, "one entry for a Diadem")
	T.eq(diadem[1], "item_diadem", "the Diadem")
end)
