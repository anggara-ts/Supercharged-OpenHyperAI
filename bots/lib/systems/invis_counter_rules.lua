-- Rules against an invisible enemy hero (#612, game 276: the maintainer's Weaver went 27/2; 14 of the Radiant bots'
-- deaths to him were a bot alone, no core carried Dust and the supports' dispensers kept their sentries all game).
-- Maintainer (2026-12-28): "cores can buy dust too when they have free slot, and sell or use them if need space for
-- new item ... supports may plant sentry mid fights or chasing invisible enemies when needed".
-- The pure parts; the API side is core_dust.lua (the core Dust buy, sale and slot use) and the sentry rule in
-- ability_item_usage_generic.lua (Reveal.FightSpot). Tests: tests/test_invis_counter_rules.lua.
local InvisCounterRules = {}

-- Core Dust buy. Same level and Boots gate as the support Dust buy (item_purchase_generic.lua).
InvisCounterRules.CORE_DUST_MIN_LEVEL = 5
-- A backpack item at least this expensive is a new item that waits for a main slot (parked starting items, Magic Wand,
-- Raindrop and the like cost less). Dust is 80 gold (datafeed item 40, 1 charge).
InvisCounterRules.NEED_ITEM_COST = 1000
-- Away from a shop the core uses its Dust to free the slot once the new item has waited this long (seconds): the
-- item swap may still move a cheaper main item out in that time (Dust itself is never swapped out: item.lua
-- sCanNotSwitchItems).
InvisCounterRules.USE_WAIT = 10
-- No new core Dust for this long after one was sold or used to free a slot (no buy-sell loop, game 067's Clarity).
InvisCounterRules.REBUY_HOLD = 180

-- o: isCore, invisEnemy (Role.invisEnemyExist), level, hasBoots, dustHeld (any Dust in inventory, stash or courier),
-- courierBusy (courier value > 0), mainFree (empty main slots), stashCount (items in the stash, which take free main
-- slots first when they come), packCost (dearest backpack item but Dust), gold, cost (Dust), now, holdUntil.
-- Returns true, or false and why.
function InvisCounterRules.CoreDustBuy(o)
	if not o.isCore then
		return false, "not-core"
	end
	if not o.invisEnemy then
		return false, "no-invis-enemy"
	end
	if o.dustHeld then
		return false, "has-dust"
	end
	if (o.level or 0) < InvisCounterRules.CORE_DUST_MIN_LEVEL or not o.hasBoots then
		return false, "early"
	end
	if (o.now or 0) < (o.holdUntil or -999) then
		return false, "hold"
	end
	if o.courierBusy then
		return false, "courier"
	end
	-- A free main slot that nothing already bought will take; one more when a new item already waits in the
	-- backpack, or the Dust would be in its way at once.
	local need = 1
	if (o.packCost or 0) >= InvisCounterRules.NEED_ITEM_COST then
		need = 2
	end
	if (o.mainFree or 0) - (o.stashCount or 0) < need then
		return false, "main-full"
	end
	if (o.gold or 0) < (o.cost or 0) then
		return false, "gold"
	end
	return true, nil
end

-- Whether a core's Dust is in the way. dustSlot: its inventory slot (0-5 main, 6-8 backpack, 9-14 stash).
-- Returns "backpack" (a backpack Dust can't be used), "new-item" (main full, a new item waits in the backpack) or nil.
function InvisCounterRules.NeedSlot(mainFree, dustSlot, packCost)
	if dustSlot == nil or dustSlot < 0 then
		return nil
	end
	if dustSlot >= 6 and dustSlot <= 8 then
		return "backpack"
	end
	if dustSlot <= 5 and (mainFree or 0) <= 0 and (packCost or 0) >= InvisCounterRules.NEED_ITEM_COST then
		return "new-item"
	end
	return nil
end

-- What to do with a Dust that is in the way: "sell" at a shop the bot is already at; away from one "use" (a main-slot
-- Dust, once the need has lasted USE_WAIT seconds), never a walk to a shop (maintainer, 2026-12-28: "i'd lean to use it
-- if the bot need to go to fountain / secret shop to sell to save time"); else "wait".
function InvisCounterRules.FreeSlotAction(need, atShop, needFor)
	if need == nil then
		return nil
	end
	if atShop then
		return "sell"
	end
	if need == "new-item" and (needFor or 0) >= InvisCounterRules.USE_WAIT then
		return "use"
	end
	return "wait"
end

-- Sentry in a fight or a chase against an enemy hero out of sight. The bot plants on his last spot when he was seen
-- there within SEEN_MAX seconds (gone for more than SEEN_MIN, as the fader rule's "gone"), the spot is within RANGE of
-- the bot and still in our vision (so he went invisible there; one who walked into the fog is not worth a sentry,
-- game 049), and the bot either goes on someone (chase) or that hero hit it within the last HIT_SECONDS (hit).
InvisCounterRules.SEEN_MIN = 0.1
InvisCounterRules.SEEN_MAX = 2
InvisCounterRules.RANGE = 900
InvisCounterRules.HIT_SECONDS = 2
-- o: alive, capable (can go invisible: an invisibility hero or seen with an invisibility item), sinceSeen, dist,
-- spotVisible, goingOn, hit. Returns "chase", "hit" or nil.
function InvisCounterRules.UnseenSentryReason(o)
	if not o.alive or not o.capable or o.sinceSeen == nil then
		return nil
	end
	if o.sinceSeen <= InvisCounterRules.SEEN_MIN or o.sinceSeen > InvisCounterRules.SEEN_MAX then
		return nil
	end
	if (o.dist or math.huge) > InvisCounterRules.RANGE or not o.spotVisible then
		return nil
	end
	if o.hit then
		return "hit"
	end
	if o.goingOn then
		return "chase"
	end
	return nil
end

-- Where a fading enemy hero is, and whether he is out of sight. seenNow: his handle was read this frame (he is in
-- sight), handleLoc that read; lastSeenLoc and sinceSeen come from GetHeroLastSeenInfo, which lags behind a teleport
-- for at least a frame. Game 286, t=1975: Io's Relocate return landed him next to Earthshaker, the last-seen spot was
-- still the Radiant fountain, and the Dust lines said dist=11029 while the Dust went off within 1050 of him (game 305
-- t=2420: Sniper after a TP, 3394). Returns the location and gone (true: out of sight).
function InvisCounterRules.FaderPlace(seenNow, handleLoc, lastSeenLoc, sinceSeen)
	if seenNow then
		return handleLoc, false
	end
	if lastSeenLoc == nil then
		return handleLoc, true
	end
	return lastSeenLoc, (sinceSeen or 0) > InvisCounterRules.SEEN_MIN
end

return InvisCounterRules
