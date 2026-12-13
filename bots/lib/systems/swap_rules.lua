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

-- The opening buy with the grenade (games 130-134). The engine undoes every swap of a backpack item into an occupied
-- main slot and refills a free main slot from the backpack, so a grenade sent to the backpack by a full main
-- inventory cannot be brought back, and a branch parked there cannot hold a slot. A build whose opening items fill all
-- 6 main slots with the grenade among them buys one Iron Branch fewer: the first item that arrives takes the free
-- slot. Maintainer, 2026-12-13: "for blood grenade, 1 fewer branch is fine".
local BRANCH_ENTRIES = { item_branches = 1, item_double_branches = 2 }

-- list: a hero's buy list (names). isComposite(name): true for an item made of parts (it combines: the opening ends
-- there). The opening is the leading entries until 6 slots are counted (one slot per entry, 2 for a double branch).
-- Returns the list (a new one when a branch was dropped) and nil, or a new list and {slots =, branches =} (branches
-- before the cut). A build without the grenade or with room to spare comes back unchanged.
function SwapRules.OneFewerBranch(list, isComposite)
	if type(list) ~= "table" then
		return list, nil
	end
	local slots, branches, grenade, branchAt = 0, 0, false, nil
	for index, name in ipairs(list) do
		local count = BRANCH_ENTRIES[name]
		if count == nil and isComposite ~= nil and isComposite(name) then
			break
		end
		slots = slots + (count or 1)
		if name == "item_blood_grenade" then
			grenade = true
		end
		if count ~= nil then
			branches = branches + count
			branchAt = branchAt or index
		end
		if slots >= 6 then
			break
		end
	end
	if not grenade or slots < 6 or branchAt == nil then
		return list, nil
	end
	local out = {}
	for index, name in ipairs(list) do
		if index ~= branchAt then
			out[#out + 1] = name
		elseif name == "item_double_branches" then
			out[#out + 1] = "item_branches"
		end
	end
	return out, { slots = slots, branches = branches }
end

return SwapRules
