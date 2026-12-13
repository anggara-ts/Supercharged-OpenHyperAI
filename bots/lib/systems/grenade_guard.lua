-- Keeps the Blood Grenade in the main inventory before 12:00 (#15, games 130-134). The rules are in swap_rules.lua.
--
-- An item that landed in a full main inventory (a purchase at the fountain, a courier delivery) sent the grenade (the
-- cheapest main item, cost 50) to the backpack, where it cannot be thrown, while branches stayed in main. Swaps cannot
-- undo that: the engine reverts a backpack item swapped into an occupied main slot (games 133/134, 9 of 9) and
-- refills a free main slot from the backpack within 0.5 s. So the guard plants a branch (see Plant) when the courier
-- is delivering, which frees a main slot the new item takes; the same plant frees a slot for the grenade already in the
-- backpack (item_purchase_generic.lua). [SHy-ITEM] grenade-guard prints the outcome once the slot is read.
local SwapRules = require(GetScriptDirectory() .. "/lib/systems/swap_rules")

local GrenadeGuard = {}
GrenadeGuard.Rules = SwapRules

-- The courier hands items over once it reaches the hero (game 133: state 3 at 899, the grenade gone 2 s later). A
-- planted slot stays free, so the guard acts anywhere inside this distance while the courier is delivering.
local COURIER_GUARD_RANGE = 1500
-- Plants per game (before 12:00): a loop that keeps feeding the backpack must not eat every branch.
local MAX_PLANTS = 2
-- The result is read once the parked branch's slot holds the new item, or after CHECK_TIMEOUT seconds.
local CHECK_TIMEOUT = 8.0
-- A courier this close while a plant would be due but did not happen prints a skip line (state, distance, items).
local COURIER_SKIP_LOG_RANGE = 1500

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

-- Plants an Iron Branch (a point cast, range 400, cast point 0: items.txt 2026-12-11) so its main slot is free. Games 133
-- and 134: the engine undoes every swap of a backpack item into an occupied main slot (9 of 9 grenade restores gave
-- noop), and a branch parked in an empty backpack slot was back in main 0.5 s later (the engine refills a free main
-- slot from the backpack; 134 techies t=-84 branch-back). A free main slot that nothing in the backpack can fill
-- stays free: the item that lands takes it, or the engine moves the grenade up by itself (game 133 t=4).
-- True when the order went out.
function GrenadeGuard.Plant(bot, slot)
	local branch = bot:GetItemInSlot(slot)
	if branch == nil or branch:IsNull() or branch:GetName() ~= "item_branches" then
		return false
	end
	local loc = bot:GetLocation()
	bot:Action_UseAbilityOnLocation(branch, Vector(loc.x + 100, loc.y, loc.z or 0))
	return true
end

-- Frees a main slot by planting a branch when the grenade sits in a full main inventory before 12:00 and an item is
-- about to land. why: courier, buy; forItem: what is about to land. True when the cast was ordered.
function GrenadeGuard.Guard(bot, why, forItem, dist)
	local now = DotaTime()
	if now < (bot._grenadeGuardNext or -999) or bot._grenadeGuard ~= nil or (bot._grenadePlants or 0) >= MAX_PLANTS then
		return false
	end
	local out = SwapRules.GuardOutSlot(GrenadeGuard.MainNames(bot), now)
	if out == nil then
		return false
	end
	bot._grenadeGuardNext = now + 1
	local result = nil
	if GrenadeGuard.Plant(bot, out) then
		bot._grenadePlants = (bot._grenadePlants or 0) + 1
		bot._grenadeGuard = {
			at = now,
			why = why,
			from = out,
			to = -1,
			item = forItem,
			dist = dist,
			grenade = bot:FindItemSlot("item_blood_grenade"),
		}
		return true
	end
	result = "no-branch"
	if now >= (bot._grenadeGuardLogAt or -999) then
		bot._grenadeGuardLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s grenade-guard out=item_branches why=%s from=%d for=%s dist=%.0f result=%s",
				now,
				HeroName(bot),
				why,
				out,
				Short(forItem or "-"),
				dist or -1,
				result
			)
		)
	end
	return false
end

-- Reads the outcome of the last plant, once, when the planted branch's main slot holds a new item or CHECK_TIMEOUT
-- seconds have passed. ok: the new item took the branch's slot and the grenade is still in main (or was thrown);
-- not-planted: a branch is still in that slot (the cast did not go through); grenade-out: the grenade went to the
-- backpack anyway; nothing-landed: the slot stayed free (the item never came, or came later).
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
		if inFrom == nil or now < guard.at + 1.0 then
			return
		end
	end
	bot._grenadeGuard = nil
	local result
	if packed then
		result = "grenade-out"
	elseif landed then
		result = "ok"
	elseif inFrom ~= nil then
		result = "not-planted"
	else
		result = "nothing-landed"
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s grenade-guard out=item_branches why=%s from=%d for=%s dist=%.0f result=%s grenade=%d->%d now=%s after=%.1f",
			now,
			HeroName(bot),
			guard.why,
			guard.from,
			Short(guard.item or "-"),
			guard.dist or -1,
			result,
			guard.grenade,
			grenade,
			inFrom ~= nil and Short(inFrom:GetName()) or "-",
			now - guard.at
		)
	)
end

-- True when the courier carries anything (every player has an own courier, so it is this bot's). Observer Wards
-- cost 0 (items.txt), so the courier value can be 0 with a ward on board: read the slots instead.
local function CourierItems(courier)
	local names = {}
	-- Full names (item_ward_dispenser) for the slot rules, short ones for the log.
	for slot = 0, 8 do
		local ok, item = pcall(courier.GetItemInSlot, courier, slot)
		if ok and item ~= nil and not item:IsNull() then
			names[#names + 1] = item:GetName()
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
	local main = GrenadeGuard.MainNames(bot)
	local needsSlot = nil
	for _, name in ipairs(items) do
		if SwapRules.BuyNeedsSlot(name, main) then
			needsSlot = name
			break
		end
	end
	if delivering and dist <= COURIER_GUARD_RANGE and needsSlot ~= nil then
		if GrenadeGuard.Guard(bot, "courier", needsSlot, dist) then
			return
		end
	end
	-- Near but not planted: say why once per 10 s while a plant would be due (full main, grenade and a branch in it).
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
				(string.gsub(table.concat(items, "+"), "item_", ""))
			)
		)
	end
end

-- Before a purchase (the ActionImmediate_PurchaseItem wrapper in global_overrides.lua): an item bought at the
-- fountain may land in the inventory at once; a planted slot stays free either way.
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
