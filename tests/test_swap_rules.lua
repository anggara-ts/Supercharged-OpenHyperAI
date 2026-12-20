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

-- Game 213: Puck bought a low-mana Clarity into six main items and every pull of it was refused.
T.test("swap rules: a Clarity or Dust is bought only for a main slot still free when it arrives (game 213)", function()
	local R = rules()
	T.eq(R.MainSlotFor(0, 0), false, "Puck 6:31: six main items, nothing stashed")
	T.eq(R.MainSlotFor(1, 0), true, "one free main slot")
	T.eq(R.MainSlotFor(1, 1), false, "the stashed item takes the free slot first")
	T.eq(R.MainSlotFor(2, 1), true, "room for both")
	T.eq(R.MainSlotFor(nil, nil), false, "no answer: no buy")
end)

T.test("swap rules: the park plan for a pull the engine undoes (game 213 trial)", function()
	local R = rules()
	-- Puck 6:55: Clarity in slot 6, Tango in slot 0, the other two backpack slots free: park the Tango in slot 8.
	local slot, why = R.ParkSlot(6, "item_clarity", 0, "item_tango", { [6] = "item_clarity" })
	T.eq(slot, 8, "the highest free backpack slot")
	T.eq(why, nil, "no reason when it parks")
	T.eq(R.ParkSlot(6, "item_clarity", 0, "item_tango", { [6] = "item_clarity", [8] = "item_branches" }), 7, "slot 7")
	-- The pulled item's own slot is never the park slot.
	T.eq(R.ParkSlot(8, "item_famango", 2, "item_gauntlets", { [8] = "item_famango" }), 7, "Huskar's lotus in 8")
	-- No park: the backpack is full, or the out item is a branch (the swap wrapper refuses to park one).
	local full = { [6] = "item_clarity", [7] = "item_dust", [8] = "item_famango" }
	T.eq(select(2, R.ParkSlot(6, "item_clarity", 0, "item_tango", full)), "pack-full", "backpack full")
	T.eq(select(2, R.ParkSlot(6, "item_clarity", 3, "item_branches", {})), "branch", "never a branch")
	-- The plain swap works: an empty main slot, or an item the engine does not undo (a Mango).
	T.eq(select(2, R.ParkSlot(6, "item_clarity", 4, nil, {})), "no-park", "empty main slot")
	T.eq(select(2, R.ParkSlot(6, "item_enchanted_mango", 0, "item_tango", {})), "no-park", "mango")
end)

-- Game 213: Techies -1:29 and Warlock bought the Magic Wand's branch into the sixth main slot; the pregame ward then
-- sent the grenade to the backpack.
T.test("swap rules: a support's branch waits for the ward's slot while the grenade is in main (game 213)", function()
	local R = rules()
	-- Techies at -1:29: tango, grenade, branch, stick, faerie fire in main, one slot free, the wand's branch next.
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", true, 4, 1, 0, false), true, "pregame: waits")
	T.eq(R.HoldBranchForGrenade(300, "item_branches", true, 5, 1, 0, false), true, "5:00: waits")
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", true, 4, 2, 0, false), false, "two free slots: buys")
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", true, 4, 2, 1, false), true, "one of them is the stash's")
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", true, 4, 1, 0, true), false, "the item finishes at once: buys")
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", false, 4, 1, 0, false), false, "grenade thrown: buys")
	T.eq(R.HoldBranchForGrenade(720, "item_branches", true, 4, 1, 0, false), false, "from 12:00: buys")
	T.eq(R.HoldBranchForGrenade(-89, "item_branches", true, 2, 1, 0, false), false, "a core buys no wards")
	T.eq(R.HoldBranchForGrenade(-89, "item_boots", true, 4, 1, 0, false), false, "other items are not held")
end)

T.test("grenade slot: the hold says why once a minute", function()
	T.stub.reset({ hero = "npc_dota_hero_techies", slot = 4 })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local bot = GetBot()
	bot.FindItemSlot = function(_, name)
		return name == "item_blood_grenade" and 1 or -1
	end
	bot.GetGold = function()
		return 85
	end
	-- Techies at -1:29: the wand's branch, then its recipe, with 85 gold.
	local wand = { "item_recipe_magic_wand", "item_branches" }
	T.eq(Item.GrenadeGuard.HoldBranch(bot, wand, 4, 1, 0), true, "waits")
	T.eq(Item.GrenadeGuard.HoldBranch(bot, wand, 4, 1, 0), true, "still waits")
	local lines = 0
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "grenade-slot why=hold-branch item=branches free=1 stash=0 grenade=1", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 1, "one line")
	T.eq(Item.GrenadeGuard.HoldBranch(bot, { "item_branches" }, 4, 1, 0), false, "a lone branch entry: buys")
	bot.GetGold = function()
		return 5000
	end
	T.eq(Item.GrenadeGuard.HoldBranch(bot, wand, 4, 1, 0), false, "gold for the whole wand: buys, it combines")
	bot.GetGold = function()
		return 85
	end
	bot.FindItemSlot = function()
		return 6
	end
	T.eq(Item.GrenadeGuard.HoldBranch(bot, wand, 4, 1, 0), false, "grenade in the backpack: buys")
end)
