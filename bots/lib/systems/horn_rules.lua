-- Pure rules for the Tormentor's Horn of Battle (#696): who picks a dropped horn up, when the holder blows it, and
-- what a cast that did not take does next. The engine reads and the orders are in bots/lib/systems/horn_of_battle.lua.
--
-- Game files (client 7052, scripts/npc/items.txt "item_horn_of_battle" / "item_horn_of_battle_greater"):
--   greater: DOTA_ABILITY_BEHAVIOR_NO_TARGET | IMMEDIATE, cooldown 30, 1 charge: a wave of Super Creeps (Mega Creeps
--            once all enemy barracks are down) with a catapult and a flagbearer in every lane.
--   lesser:  UNIT_TARGET, friendly building, cast range 99999: the same wave in the lane of the targeted barracks.
--   both:    ITEM_FULLY_SHAREABLE, AllowedInBackpack 1, ItemCanBeUsedWithoutInventory 1, SpeciallyBannedFromNeutralSlot 1,
--            not purchasable, not sellable, ItemCost 0.
-- How a horn reaches a hero (on the ground or straight into the killer's inventory) is not in the files:
-- [SHy-ITEM] horn-seen where= answers it.
local HornRules = {}

HornRules.GREATER = "item_horn_of_battle_greater"
HornRules.LESSER = "item_horn_of_battle"
HornRules.NAMES = { item_horn_of_battle_greater = true, item_horn_of_battle = true }

-- Pickup (maintainer's delegated decision, goodnight 2027-01-02, D1).
HornRules.HUMAN_RADIUS = 1200 -- a human ally this close to the drop gets HUMAN_WAIT seconds first
HornRules.HUMAN_WAIT = 5 -- the human took the horn in all 10 horn games (games 256-343)
HornRules.ENEMY_RADIUS = 1200 -- more enemy heroes than ours this close to the drop: nobody goes
HornRules.PICKUP_RANGE = 4500 -- the claimer walks at most this far, like a Roshan drop (Item.RoshanDropDesire)
HornRules.PICKUP_DESIRE = 0.97 -- team roam's desire for the walk, the Roshan drop's value
HornRules.PICKUP_TRIES = 6 -- pick-up orders within reach (one per 0.5 s) before the horn is left alone
HornRules.PICKUP_TIMEOUT = 60 -- seconds the claimer may walk to one horn in team roam (time in other modes not counted)
HornRules.GONE_AFTER = 2 -- seconds unseen, with its spot in vision or an ally on it, before a ground horn is gone
HornRules.GONE_ALLY_DIST = 300
HornRules.IGNORE_FOR = 60 -- seconds a horn that could not be picked up is left alone

-- Use.
HornRules.PUSH_MIN = 3 -- ours alive in one lane with push as the active mode
HornRules.DEFEND_ENEMIES = 2 -- enemy heroes within DEFEND_RADIUS of one of our T2, T3, barracks or the Ancient
HornRules.DEFEND_RADIUS = 1600
HornRules.DEADLINE = 90 -- seconds after the horn was first seen in the bot's inventory
HornRules.RESULT_AFTER = 1 -- the item is gone this long after a cast that took
HornRules.CAST_TRIES = 3 -- casts before the backpack fallback (a cast from the item think can be replaced on its tick)
HornRules.BACKPACK_LOCK = 6.5 -- an item out of the backpack can't be used for 6 s (docs/BOT_API_RUNTIME.md, game 085)
HornRules.GIVE_UP_FOR = 30 -- seconds without a cast after CAST_TRIES more tries failed

-- Pure: the key of a horn on the ground (the engine's handle for a dropped item is not known to be stable).
function HornRules.GroundKey(name, x, y)
	return string.format("%s@%d,%d", tostring(name), math.floor((x or 0) / 50 + 0.5), math.floor((y or 0) / 50 + 0.5))
end

-- Pure: which bot walks to a dropped horn.
--   bots: { { id = <any>, dist = <to the drop>, free = <empty slots 0-8> }, ... } (living real bots only)
--   humanDist: the nearest living human ally's distance to the drop (nil: none)
--   waited: seconds since the horn was first seen on the ground
--   enemies / allies: enemy / our heroes within ENEMY_RADIUS of the drop
-- Returns the winner's id, or nil and why ("enemies", "human-wait", "bag-full", "far", "nobody"), and the winner's
-- distance.
function HornRules.Claimer(bots, humanDist, waited, enemies, allies)
	if (enemies or 0) > (allies or 0) then
		return nil, "enemies"
	end
	if humanDist ~= nil and humanDist <= HornRules.HUMAN_RADIUS and (waited or 0) < HornRules.HUMAN_WAIT then
		return nil, "human-wait"
	end
	local best, anyone = nil, false
	for _, entry in ipairs(bots or {}) do
		anyone = true
		if (entry.free or 0) > 0 then
			if
				best == nil
				or entry.dist < best.dist
				or entry.dist == best.dist and tostring(entry.id) < tostring(best.id)
			then
				best = entry
			end
		end
	end
	if best == nil then
		return nil, anyone and "bag-full" or "nobody"
	end
	if best.dist > HornRules.PICKUP_RANGE then
		return nil, "far", best.dist
	end
	return best.id, nil, best.dist
end

-- Pure: is a horn that the last scan did not list gone? Only when its spot is in our vision (or an ally stands on it)
-- and it has been unseen GONE_AFTER seconds. A horn out of sight stays a pickup target (game 425: it lay unseen at
-- the Tormentor's spot from t=3182 to past t=5064).
function HornRules.GroundGone(unseenSecs, spotVisible, allyDist)
	if (unseenSecs or 0) < HornRules.GONE_AFTER then
		return false
	end
	return spotVisible == true or (allyDist or math.huge) <= HornRules.GONE_ALLY_DIST
end

-- Pure: has the claimer walked to this horn in team roam for too long?
function HornRules.WalkedTooLong(walkedSecs)
	return (walkedSecs or 0) > HornRules.PICKUP_TIMEOUT
end

-- Pure: the lane a group push runs in: the lane with the most of ours in a push mode there, when it has PUSH_MIN or
-- more. pushCounts: { [lane] = count }. lanes: the lane ids in a fixed order (ties go to the first).
function HornRules.PushLane(pushCounts, lanes)
	local bestLane, bestCount = nil, 0
	for _, lane in ipairs(lanes or {}) do
		local count = (pushCounts or {})[lane] or 0
		if count > bestCount then
			bestLane, bestCount = lane, count
		end
	end
	if bestCount >= HornRules.PUSH_MIN then
		return bestLane, bestCount
	end
	return nil, bestCount
end

-- Pure: when to blow the horn. pushLane / defendLane: from PushLane and the building read (nil: none). heldSecs:
-- seconds since the horn was first seen in this bot's inventory. Returns why ("push", "defend", "deadline") and the
-- lane (nil for the deadline: the caller uses mid), or nil.
function HornRules.UseWhy(pushLane, defendLane, heldSecs)
	if pushLane ~= nil then
		return "push", pushLane
	end
	if defendLane ~= nil then
		return "defend", defendLane
	end
	if (heldSecs or 0) >= HornRules.DEADLINE then
		return "deadline", nil
	end
	return nil
end

-- Pure: is the horn ready in this slot? The main slots read IsFullyCastable(); in the backpack (slots 6-8) that read
-- is unverified for an item usable from there, so the cooldown decides, as for Smoke of Deceit in the item think.
function HornRules.Ready(slot, fullyCastable, cooldown)
	if slot == nil or slot < 0 or slot > 8 then
		return false
	end
	if slot <= 5 then
		return fullyCastable == true
	end
	return not (type(cooldown) == "number" and cooldown > 0)
end

-- Pure: what follows a cast whose result was read RESULT_AFTER later.
--   used: the horn is gone. tries: casts so far in this episode. slot: where it was cast from. mainFree: an empty main
--   slot exists.
-- Returns "done", "retry" (cast again), "move" (into the empty main slot, then cast after BACKPACK_LOCK),
-- "main-full" (backpack, no main slot free: keep casting from the backpack after GIVE_UP_FOR) or "give-up".
function HornRules.AfterCast(used, tries, slot, mainFree)
	if used then
		return "done"
	end
	if (tries or 0) < HornRules.CAST_TRIES then
		return "retry"
	end
	if slot ~= nil and slot >= 6 and slot <= 8 then
		return mainFree and "move" or "main-full"
	end
	return "give-up"
end

return HornRules
