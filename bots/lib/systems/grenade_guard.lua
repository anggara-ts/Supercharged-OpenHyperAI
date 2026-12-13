-- Keeps the Blood Grenade in the main inventory before 12:00 (#15, games 130-132). The rules are in swap_rules.lua.
--
-- An item that landed in a full main inventory (a purchase at the fountain, a courier delivery) sent the grenade to
-- the backpack, where it cannot be thrown, while branches stayed in main. A swap that brings the grenade back puts it
-- on the 6 s backpack cooldown (maintainer, game 132: "put grenade in inventory then swap with a branch, then it
-- would mute grenade for a few seconds"), so the guard parks a branch in the backpack just before the item lands,
-- and the item takes the branch's slot. [SHy-ITEM] grenade-guard prints the outcome 1 s later.
local SwapRules = require(GetScriptDirectory() .. "/lib/systems/swap_rules")

local GrenadeGuard = {}
GrenadeGuard.Rules = SwapRules

-- The courier hands items over once it reaches the hero; the hand-over range is not in the game files we read
-- (unverified), so the guard fires inside this distance while the courier is delivering.
local COURIER_GUARD_RANGE = 300
-- The result is read once the parked branch's slot holds the new item, or after CHECK_TIMEOUT seconds.
local CHECK_TIMEOUT = 5.0
-- A courier this close while a park would be due but did not happen prints a skip line (state, distance, items).
local COURIER_SKIP_LOG_RANGE = 900

local function Short(name)
	return (string.gsub(tostring(name), "^item_", ""))
end

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- Item names of the main slots 0-5 (nil for an empty slot).
function GrenadeGuard.MainNames(bot)
	local main = {}
	for slot = 0, 5 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			main[slot] = item:GetName()
		end
	end
	return main
end

-- Parks a branch in an empty backpack slot when the grenade sits in a full main inventory. why: courier or buy;
-- forItem: what is about to land. True when the swap went to the engine.
function GrenadeGuard.Guard(bot, why, forItem, dist)
	local now = DotaTime()
	if now < (bot._grenadeGuardNext or -999) or bot._grenadeGuard ~= nil then
		return false
	end
	local out = SwapRules.GuardOutSlot(GrenadeGuard.MainNames(bot), now)
	if out == nil then
		return false
	end
	bot._grenadeGuardNext = now + 1
	local pack = nil
	for slot = 6, 8 do
		if bot:GetItemInSlot(slot) == nil then
			pack = slot
			break
		end
	end
	local result = nil
	if pack == nil then
		result = "no-pack-slot"
	else
		-- A branch may leave main for this (the swap wrapper's branch rule), during a fight too (it has no active),
		-- and without the pair gap: the item lands now or never.
		bot._swapBranchOut = true
		bot._swapDespiteEnemies = true
		bot._swapDespiteCooldown = true
		bot:ActionImmediate_SwapItems(out, pack)
		bot._swapBranchOut, bot._swapDespiteEnemies, bot._swapDespiteCooldown = nil, nil, nil
		local check = bot._swapCheck
		if check ~= nil and check.at == now and check.a == out and check.b == pack then
			bot._grenadeGuard = {
				at = now,
				why = why,
				from = out,
				to = pack,
				item = forItem,
				dist = dist,
				grenade = bot:FindItemSlot("item_blood_grenade"),
			}
			return true
		end
		result = "refused"
	end
	if now >= (bot._grenadeGuardLogAt or -999) then
		bot._grenadeGuardLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s grenade-guard out=item_branches why=%s from=%d to=%s for=%s dist=%.0f result=%s",
				now,
				HeroName(bot),
				why,
				out,
				pack ~= nil and tostring(pack) or "-",
				Short(forItem or "-"),
				dist or -1,
				result
			)
		)
	end
	return false
end

-- Reads the outcome of the last park, once, when the parked branch's main slot holds a new item or CHECK_TIMEOUT
-- seconds have passed. ok: the new item took the branch's slot and the grenade is still in main (or was thrown);
-- branch-back: the branch went back to its main slot; grenade-out: the grenade went to the backpack anyway;
-- nothing-landed: the slot stayed empty (the item never came, or came later).
function GrenadeGuard.Check(bot)
	local guard = bot._grenadeGuard
	if guard == nil then
		return
	end
	local now = DotaTime()
	local inFrom = bot:GetItemInSlot(guard.from)
	if inFrom ~= nil and inFrom:IsNull() then
		inFrom = nil
	end
	local grenade = bot:FindItemSlot("item_blood_grenade")
	local landed = inFrom ~= nil and inFrom:GetName() ~= "item_branches"
	local packed = grenade >= 6 and grenade <= 8
	if not landed and not packed and now < guard.at + CHECK_TIMEOUT then
		if inFrom == nil or now < guard.at + 0.5 then
			return
		end
	end
	bot._grenadeGuard = nil
	local inTo = bot:GetItemInSlot(guard.to)
	local result
	if packed then
		result = "grenade-out"
	elseif landed then
		result = "ok"
	elseif inFrom ~= nil then
		result = "branch-back"
	else
		result = "nothing-landed"
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s grenade-guard out=item_branches why=%s from=%d to=%d for=%s dist=%.0f result=%s grenade=%d->%d now=%s,%s after=%.1f",
			now,
			HeroName(bot),
			guard.why,
			guard.from,
			guard.to,
			Short(guard.item or "-"),
			guard.dist or -1,
			result,
			guard.grenade,
			grenade,
			inFrom ~= nil and Short(inFrom:GetName()) or "-",
			inTo ~= nil and not inTo:IsNull() and Short(inTo:GetName()) or "-",
			now - guard.at
		)
	)
end

-- True when the courier carries anything (every player has an own courier, so it is this bot's). Observer Wards
-- cost 0 (items.txt), so the courier value can be 0 with a ward on board: read the slots instead.
local function CourierItems(courier)
	local names = {}
	for slot = 0, 8 do
		local ok, item = pcall(courier.GetItemInSlot, courier, slot)
		if ok and item ~= nil and not item:IsNull() then
			names[#names + 1] = Short(item:GetName())
		end
	end
	return names
end

-- Every frame (Usage.WatchArrivals): the courier is bringing items and is about to reach the bot.
function GrenadeGuard.Courier(bot)
	if bot._grenadeGuard ~= nil then
		GrenadeGuard.Check(bot)
		return
	end
	-- Cheap first: the grenade's last known slot (PreferBloodGrenadeOverBranch, item_purchase_generic.lua).
	local last = bot._grenadeLastSlot
	if last == nil or last < 0 or last > 5 then
		return
	end
	local now = DotaTime()
	local courier = bot.theCourier
	if now >= SwapRules.GRENADE_KEEP_UNTIL or now < (bot._grenadeGuardNext or -999) or courier == nil then
		return
	end
	local dist = GetUnitToUnitDistance(bot, courier)
	if dist > COURIER_SKIP_LOG_RANGE then
		return
	end
	local state = GetCourierState(courier)
	local delivering = state == COURIER_STATE_DELIVERING_ITEMS or state == COURIER_STATE_MOVING
	local items = CourierItems(courier)
	if delivering and dist <= COURIER_GUARD_RANGE and #items > 0 then
		GrenadeGuard.Guard(bot, "courier", table.concat(items, "+"), dist)
		return
	end
	-- Near but not parked: say why once per 10 s while a park would be due (full main, grenade and a branch in it).
	if
		#items > 0
		and now >= (bot._grenadeCourierSkipLogAt or -999)
		and SwapRules.GuardOutSlot(GrenadeGuard.MainNames(bot), now) ~= nil
	then
		bot._grenadeCourierSkipLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s grenade-guard why=courier result=skip state=%s dist=%.0f items=%s",
				now,
				HeroName(bot),
				tostring(state),
				dist,
				table.concat(items, "+")
			)
		)
	end
end

-- Before a purchase (the ActionImmediate_PurchaseItem wrapper in global_overrides.lua): an item bought at the
-- fountain lands in the inventory at once.
function GrenadeGuard.BeforeBuy(bot, itemName)
	local now = DotaTime()
	if now >= SwapRules.GRENADE_KEEP_UNTIL or bot:DistanceFromFountain() > 1000 then
		return
	end
	if not SwapRules.BuyNeedsSlot(itemName, GrenadeGuard.MainNames(bot)) then
		return
	end
	GrenadeGuard.Guard(bot, "buy", itemName, bot:DistanceFromFountain())
end

return GrenadeGuard
