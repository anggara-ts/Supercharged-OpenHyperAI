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

-- Game 133, techies pos 4 (hero_techies.lua): 600 gold, the opening filled all 6 main slots and the first ward
-- landing in a full main inventory sent the grenade to the backpack, where no swap brings it back.
local POS4 = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_faerie_fire",
	"item_magic_wand",
	"item_tranquil_boots",
}

local function isComposite(Item)
	return function(name)
		return Item[name] ~= nil
	end
end

T.test("grenade slot: the game 133 pos 4 opening buys one branch fewer, and says so once", function()
	T.stub.reset({ hero = "npc_dota_hero_techies", slot = 4 })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local list = Item.GrenadeGuard.OpeningBuyList(POS4, isComposite(Item), "npc_dota_hero_techies")
	T.eq(
		table.concat(list, ","),
		"item_tango,item_blood_grenade,item_branches,item_magic_stick,item_faerie_fire,item_magic_wand,item_tranquil_boots",
		"double branches became one"
	)
	T.eq(#POS4, 7, "the hero's own list is not changed")
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "grenade-slot", 1, true) then
			line = printed
		end
	end
	T.ok(
		line ~= nil and string.find(line, "why=one-fewer-branch slots=6 branches=2->1", 1, true) ~= nil,
		"log: " .. tostring(line)
	)
end)

T.test("grenade slot: single branches, a build without the grenade and a build with room are unchanged", function()
	T.stub.reset({ hero = "npc_dota_hero_techies", slot = 4 })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local R = Item.GrenadeGuard.Rules
	local composite = isComposite(Item)
	-- Two single branches: the first one goes.
	local singles =
		{ "item_tango", "item_blood_grenade", "item_branches", "item_branches", "item_magic_stick", "item_faerie_fire" }
	local list = R.OneFewerBranch(singles, composite)
	T.eq(
		table.concat(list, ","),
		"item_tango,item_blood_grenade,item_branches,item_magic_stick,item_faerie_fire",
		"one single branch dropped"
	)
	-- No grenade: nothing changes (the same table comes back).
	local noGrenade = {
		"item_tango",
		"item_faerie_fire",
		"item_double_branches",
		"item_wraith_band",
		"item_flask",
		"item_magic_stick",
	}
	local same, info = R.OneFewerBranch(noGrenade, composite)
	T.ok(same == noGrenade and info == nil, "no grenade: unchanged")
	-- Room to spare: tango, grenade, branches, stick is 5 slots.
	local room = { "item_tango", "item_blood_grenade", "item_branches", "item_magic_stick" }
	same, info = R.OneFewerBranch(room, composite)
	T.ok(same == room and info == nil, "5 slots: unchanged")
	-- A composite ends the opening: the wand is not counted as a slot of its own.
	local early = { "item_tango", "item_blood_grenade", "item_double_branches", "item_magic_wand", "item_faerie_fire" }
	same, info = R.OneFewerBranch(early, composite)
	T.ok(same == early and info == nil, "a composite ends the opening")
	-- A grenade without a branch in the opening: nothing to drop.
	local noBranch =
		{ "item_tango", "item_blood_grenade", "item_flask", "item_circlet", "item_mantle", "item_faerie_fire" }
	same, info = R.OneFewerBranch(noBranch, composite)
	T.ok(same == noBranch and info == nil, "no branch: unchanged")
end)

T.test("grenade slot: the Magic Wand still completes with the one branch it lacks", function()
	local unit = T.stub.reset({ hero = "npc_dota_hero_techies", slot = 4 })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	-- The opening as bought now: tango, grenade, 1 branch, stick, faerie fire.
	local held = { "item_tango", "item_blood_grenade", "item_branches", "item_magic_stick", "item_faerie_fire" }
	for slot, name in ipairs(held) do
		unit._items[slot - 1] = newItem(name)
	end
	-- The stub's FindItemSlot answers -1; read the slots.
	unit.FindItemSlot = function(self, name)
		for slot = 0, 8 do
			local item = self._items[slot]
			if item ~= nil and item:GetName() == name then
				return slot
			end
		end
		return -1
	end
	local parts = Item.GetBasicItems({ "item_magic_wand" })
	local count = {}
	for _, part in ipairs(parts) do
		count[part] = (count[part] or 0) + 1
	end
	T.eq(count.item_branches, 1, "one branch to buy: " .. table.concat(parts, ","))
	T.eq(count.item_recipe_magic_wand, 1, "the recipe: " .. table.concat(parts, ","))
	T.eq(count.item_magic_stick, nil, "the stick is held")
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
