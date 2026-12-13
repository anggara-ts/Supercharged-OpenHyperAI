-- Backpack swaps the engine undoes (#15). Pure rules, no bot API calls, so tests/test_swap_rules.lua can load them.
--
-- Games 038-062: 1186 of 1205 checked pulls of Dust, a Clarity or a healing lotus from the backpack into an OCCUPIED main
-- slot were back in the backpack 2s later ([SHy-ITEM] pull-check result=reverted), and the engine already ignored
-- 216 of 217 swaps checked 0.5s later in games 008-012. The occupied main item made no difference (Magic Wand,
-- Tango, an Observer Ward, a Witch Blade) and neither did a fight (ok and ok-fight alike). Every pull into an EMPTY
-- main slot stayed ("swap 6(famango)<->3(-)", "swap 6(famango)<->4(-)", "swap 6(famango)<->1(-)"). The few
-- exchanges that stayed happened in the same second as an item combining (recipe bought, ward stack merged),
-- which frees a main slot. Each undone exchange still sent the main item through the backpack.
local SwapRules = {}

-- The backpack items whose pull was measured. Other items (Forager mushrooms, the Banner, the grenade) have their
-- own rules and are left to them.
SwapRules.PULL_NEEDS_EMPTY_SLOT = {
	item_dust = true,
	item_clarity = true,
	item_famango = true,
	item_great_famango = true,
	item_greater_famango = true,
}

-- Seconds the callers wait before trying the same pull again (they check bot._pullBackoff).
SwapRules.PULL_SKIP_BACKOFF = 15

local function IsMain(slot)
	return slot ~= nil and slot >= 0 and slot <= 5
end

local function IsBackpack(slot)
	return slot ~= nil and slot >= 6 and slot <= 8
end

-- The swap slotA<->slotB (with the item names in them, nil for an empty slot) pulls one of the measured items
-- from the backpack into an occupied main slot, which the engine undoes. Returns the pulled item's name and the
-- main item's name, or nil when the swap is fine.
function SwapRules.UndonePull(slotA, nameA, slotB, nameB)
	local packName, mainName
	if IsBackpack(slotA) and IsMain(slotB) then
		packName, mainName = nameA, nameB
	elseif IsBackpack(slotB) and IsMain(slotA) then
		packName, mainName = nameB, nameA
	else
		return nil
	end
	if packName == nil or mainName == nil or not SwapRules.PULL_NEEDS_EMPTY_SLOT[packName] then
		return nil
	end
	return packName, mainName
end

-- Blood Grenade against Iron Branch (#15, games 130-132). An item that lands in a full main inventory (a purchase
-- at the shop, a courier delivery) sent the grenade to the backpack, where it cannot be thrown, while two branches
-- stayed in main: [SHy-ITEM] grenade-moved from=1 to=6 main=tango,ward_dispenser,branches,branches,magic_stick,...
-- with no swap of ours before it. items.txt (game data 2026-12-11): item_blood_grenade ItemCost 50, item_branches
-- ItemCost 55, so the engine seems to send the cheapest main item out (unverified: no game file states that rule).
-- Maintainer, game 132: "early game grenade is more useful than a branch ... swap with a branch instead when need a
-- slot or make branch price read as 49". From 12:00 the grenade is dead weight (sold or dropped), so the rule ends.
SwapRules.GRENADE_KEEP_UNTIL = 12 * 60
SwapRules.BRANCH_EARLY_VALUE = 49

-- The value a cheapest-slot picker compares when it chooses what to send to the backpack: the item's cost, except an
-- Iron Branch reads 49 before 12:00, below the grenade's 50, so a branch always goes out first.
function SwapRules.SwapOutValue(name, now, cost)
	if name == "item_branches" and (now or 0) < SwapRules.GRENADE_KEEP_UNTIL then
		return math.min(cost or 0, SwapRules.BRANCH_EARLY_VALUE)
	end
	return cost or 0
end

-- main: item names of slots 0-5 (nil for an empty slot). Returns whether every main slot is taken, and the slot of
-- the first item called name (or nil).
local function MainState(main, name)
	local full, found = true, nil
	for slot = 0, 5 do
		local item = main[slot]
		if item == nil then
			full = false
		elseif item == name and found == nil then
			found = slot
		end
	end
	return full, found
end

-- The guard: the grenade is in a full main inventory before 12:00 and an item is about to land there. Returns the
-- main slot of a branch to park in the backpack first, so the new item takes that slot instead of the grenade's.
-- A branch has no active, so the backpack cooldown costs it nothing; it only loses its +1 stats while there.
function SwapRules.GuardOutSlot(main, now)
	if (now or 0) >= SwapRules.GRENADE_KEEP_UNTIL then
		return nil
	end
	local full, grenade = MainState(main, "item_blood_grenade")
	if not full or grenade == nil then
		return nil
	end
	local _, branch = MainState(main, "item_branches")
	return branch
end

-- Items that never need a main slot of their own: a recipe or a part that combines, the TP scroll (its own slot), and
-- a ward when a ward item is in main already (they stack into the Ward Dispenser).
local WARD_ITEMS = { item_ward_observer = true, item_ward_sentry = true, item_ward_dispenser = true }
function SwapRules.BuyNeedsSlot(itemName, main)
	if itemName == nil or itemName == "item_tpscroll" or string.find(itemName, "^item_recipe_") then
		return false
	end
	if WARD_ITEMS[itemName] then
		for slot = 0, 5 do
			if main[slot] ~= nil and WARD_ITEMS[main[slot]] then
				return false
			end
		end
	end
	return true
end

-- The fallback when the grenade still ended up in the backpack before 12:00: the main slot to swap it with. A branch
-- first, then Faerie Fire, then a spare Tango (a shared single Tango, or a Tango stack when main holds a second one).
-- Never a Magic Stick or Wand, a ward, boots or anything else. Nil when a main slot is empty (the engine moves a
-- backpack item up into it by itself: game 131, t=145) or after 12:00.
function SwapRules.RestoreOutSlot(main, now)
	if (now or 0) >= SwapRules.GRENADE_KEEP_UNTIL then
		return nil
	end
	local full, branch = MainState(main, "item_branches")
	if not full then
		return nil
	end
	if branch ~= nil then
		return branch
	end
	local _, faerie = MainState(main, "item_faerie_fire")
	if faerie ~= nil then
		return faerie
	end
	local _, single = MainState(main, "item_tango_single")
	if single ~= nil then
		return single
	end
	local tangoSlots = {}
	for slot = 0, 5 do
		if main[slot] == "item_tango" then
			tangoSlots[#tangoSlots + 1] = slot
		end
	end
	if #tangoSlots >= 2 then
		return tangoSlots[#tangoSlots]
	end
	return nil
end

return SwapRules
