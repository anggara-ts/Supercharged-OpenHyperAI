-- Purchase rules (#15). Pure, no bot API calls, so tests/test_buy_rules.lua can load them.
local BuyRules = {}

-- Plain Boots held beyond what the rest of the build turns into something (#15, game 063, 10:38: Shadow Fiend held
-- two pairs of Boots in his main slots; his build makes one pair into Boots of Travel). held: plain Boots the hero
-- holds (inventory, backpack, stash). planItems: the items still to buy, the current one included. partsOf(name):
-- the item's basic parts, the hero's own items not taken off. A Boots of Travel 2 next to a Boots of Travel in the plan
-- is made from that one, so it needs no Boots of its own. One pair is always kept.
-- Returns the number of extra pairs and the number the plan needs.
function BuyRules.ExtraBoots(held, planItems, partsOf)
	local planned = {}
	for _, name in ipairs(planItems or {}) do
		planned[name] = true
	end
	local needed = 0
	for _, name in ipairs(planItems or {}) do
		if name == "item_boots" then
			needed = needed + 1
		elseif not (name == "item_travel_boots_2" and planned.item_travel_boots) then
			for _, part in ipairs(partsOf(name) or {}) do
				if part == "item_boots" then
					needed = needed + 1
					break
				end
			end
		end
	end
	return math.max(0, (held or 0) - math.max(1, needed)), needed
end

-- The entries of wanted that queued does not cover yet, counted per name (#15). The rebuild of a stuck buy first
-- queues the missing parts of a held recipe, then adds the parts the whole item still needs. Game 065, 40:45: Dark
-- Willow held the Essence Distiller recipe, Chainmail and Wizard Hat but no Urn; the recipe step queued the Urn's four
-- parts and the second step appended the same four again (left=7), so she bought two Sobi Masks, two Rings of
-- Protection and two Urn recipes. queued: the parts already in the buy list. wanted: every part the item still needs
-- (Item.GetBasicItems of the item, the hero's own items taken off). Returns the parts to add, in wanted's order.
function BuyRules.BeyondQueued(queued, wanted)
	local have = {}
	for _, name in ipairs(queued or {}) do
		have[name] = (have[name] or 0) + 1
	end
	local add = {}
	for _, name in ipairs(wanted or {}) do
		if (have[name] or 0) > 0 then
			have[name] = have[name] - 1
		else
			add[#add + 1] = name
		end
	end
	return add
end

-- true when name is the item itself or any part of it at any depth, built parts included (#15). partsOf(item) gives
-- the item's direct parts or nil for a basic item. The old check walked basic parts only, so an Urn of Shadows held
-- for an Essence Distiller did not count as "still needed".
function BuyRules.IsPartOf(item, name, partsOf, depth)
	if item == name then
		return true
	end
	depth = depth or 0
	local parts = depth < 8 and partsOf(item) or nil
	if type(parts) ~= "table" then
		return false
	end
	for _, part in ipairs(parts) do
		if BuyRules.IsPartOf(part, name, partsOf, depth + 1) then
			return true
		end
	end
	return false
end

-- Items no sell pair sells (#15, maintainer after game 106: "wand only sold when need a room"). Game 104: Keeper of
-- the Light's Magic Wand went the moment his Boots of Travel arrived; game 106 t=1781: Sniper's for his Mjollnir. The
-- hero and shared sell lists hold no such pair any more; this also covers a list from the user's own settings.
BuyRules.PAIR_NEVER_SELLS = { item_magic_wand = true }

-- nil when the full-inventory rule may sell the Magic Wand, else why not (#15, maintainer after game 106: "wand only
-- sold when need a room"). Room is needed only when no main or backpack slot (0-8) is free and an item waits for
-- one: in the stash (a buy at a full inventory goes there) or on the courier. Game 106 t=1863 Dark Willow and t=2146
-- Earth Spirit sold their wands with one slot free and nothing arriving: the rule kept two slots free for a support
-- above level 10. freeSlots: empty slots 0-8; stashItems: items in stash slots 9-14; courierValue: GetCourierValue().
function BuyRules.WandSellWhyNot(freeSlots, stashItems, courierValue)
	if (freeSlots or 0) > 0 then
		return "free-slot"
	end
	if (stashItems or 0) <= 0 and (courierValue or 0) <= 0 then
		return "nothing-arriving"
	end
	return nil
end

-- Seconds after a TP restock in which a busy courier is taken to be carrying that TP (#15, game 110). Dark Willow's
-- courier took her scrolls from the stash at t=1611 (bought at 1592) and handed them over at 1696: 104 s.
BuyRules.TP_DELIVERY_WAIT = 120

-- nil when a bot with no TP charges on the hero or in the stash may buy one, else why not (#15, game 110: 9 of 54
-- `tp-restock` buys came 25-35 s after the same bot's last one, with that scroll still on the courier; Dark Willow
-- bought 2 at 26:32, the courier took them at 26:51 and she bought 2 more at 27:02). The TP charges read the hero and
-- the stash, not the courier, and the old 30 s hold was shorter than a delivery.
-- courierHasTp: Item.CourierHasItem's answer (true / false, nil when the courier can't be read). courierValue:
-- GetCourierValue(). sinceBuy: seconds since this bot's last restock. atFountain: a buy there goes straight into the
-- hero's inventory, so a scroll on the courier does not stop it.
function BuyRules.TpRestockWhyNot(courierHasTp, courierValue, sinceBuy, atFountain)
	sinceBuy = sinceBuy or math.huge
	if sinceBuy < 30 then
		return "recent-buy"
	end
	if atFountain then
		return nil
	end
	if courierHasTp == true then
		return "on-courier"
	end
	-- The courier's slots could not be read, or read no TP while it carries something soon after a restock: wait for
	-- the delivery instead of buying a second scroll for one use.
	if sinceBuy < BuyRules.TP_DELIVERY_WAIT and (courierHasTp == nil or (courierValue or 0) > 0) then
		return "courier-busy"
	end
	return nil
end

return BuyRules
