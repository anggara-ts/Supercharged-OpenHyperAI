-- Shared bot system: items in a bot's inventory that another player owns (#141).
--
-- The bot API has no owner or purchaser read for an item in an inventory (docs/BOT_API_RUNTIME.md: none of the
-- 50 ability/item methods). The only owner it shows is on the ground: GetDroppedItemList() entries carry the
-- item, its owner unit and the location (item_purchase_generic.lua re-picks its own drops with drop.owner == bot).
-- Three ways an item is known to be foreign here:
--   drop-list      the item handle was seen on the ground with another player's hero as its owner (the handle is
--                  remembered, then found in the bot's inventory; whether the engine hands out the same handle
--                  both times is unverified, the [SHy-ITEM] drop-foreign line says how= when it works)
--   not-consumed   a Forager mushroom whose eat orders consumed nothing (another player's mushrooms can't be
--                  eaten: game 062, Medusa and Nyx Assassin held Nature's Prophet's mushrooms for 15+ minutes)
--   no-kit         a Forager mushroom in the bag of a bot that holds no Forager's Kit and never held one (#116,
--                  game 087); see NoKitForage
-- A foreign item is never used, eaten or swapped into the main slots, and is dropped once (DropForeignItems in
-- ability_item_usage_generic.lua).
local ForeignItems = {}

-- Items anyone can use whoever bought them: "ItemShareability" ITEM_FULLY_SHAREABLE or ITEM_PARTIALLY_SHAREABLE in
-- the 7.42 items.txt (scripts/npc/items.txt). Divine Rapier and Aegis go to whoever picks them up. None of these is
-- ever foreign.
ForeignItems.SHAREABLE = {
	item_aegis = true,
	item_aghanims_shard_roshan = true,
	item_bottle = true,
	item_cheese = true,
	item_courier = true,
	item_dust = true,
	item_famango = true,
	item_gem = true,
	item_great_famango = true,
	item_greater_famango = true,
	item_madstone_bundle = true,
	item_rapier = true,
	item_refresher_shard = true,
	item_roshans_banner = true,
	item_royale_with_cheese = true,
	item_smoke_of_deceit = true,
	item_tango_single = true,
	item_tier1_token = true,
	item_tier2_token = true,
	item_tier3_token = true,
	item_tier4_token = true,
	item_tier5_token = true,
	item_tpscroll = true,
	item_ultimate_scepter_roshan = true,
	item_ward_dispenser = true,
	item_ward_observer = true,
	item_ward_sentry = true,
}

ForeignItems.FORAGE = { item_foragers_health = true, item_foragers_stats = true, item_foragers_mana = true }

-- Pure: is an item with this owner foreign to the bot? Unknown owners (nil: a mushroom grown by the kit lies on
-- the ground without one; game 062, Kez ate one without ever holding a Forager's Kit) are not.
function ForeignItems.IsForeignOwner(itemName, ownerPid, botPid)
	if itemName == nil or ForeignItems.SHAREABLE[itemName] then
		return false
	end
	if type(ownerPid) ~= "number" or type(botPid) ~= "number" or ownerPid < 0 then
		return false
	end
	return ownerPid ~= botPid
end

-- Pure: may the bot spend an order on dropping a foreign item now? Not with an enemy hero near, not while a hero
-- hits it, not while retreating or fighting (an order would cancel the step or the attack).
function ForeignItems.SafeToDrop(enemiesNear, hitByHero, retreating, fighting, busy)
	return enemiesNear == 0 and not hitByHero and not retreating and not fighting and not busy
end

-- The dropped-item list, read at most once per 0.2s of game time for every bot that asks. Each entry also
-- records the owner of the item handle for the inventory check.
local ownerByItem = setmetatable({}, { __mode = "k" })
local dropCache, dropCacheAt = {}, nil
local function OwnerPid(drop)
	if type(drop.playerid) == "number" then
		return drop.playerid
	end
	local owner = drop.owner
	if owner == nil or (owner.IsNull ~= nil and owner:IsNull()) then
		return nil
	end
	local ok, pid = pcall(function()
		return owner:GetPlayerID()
	end)
	return ok and pid or nil
end
local function OwnerName(drop)
	local owner = drop.owner
	if owner == nil or (owner.IsNull ~= nil and owner:IsNull()) then
		return "unknown"
	end
	local ok, name = pcall(function()
		return owner:GetUnitName()
	end)
	return ok and type(name) == "string" and (string.gsub(name, "^npc_dota_hero_", "")) or "unknown"
end
-- Whether an item handle was seen on the ground, and whose it was there: owner name, or "none" for no owner. For the
-- [SHy-FORAGE] no-kit line (#116: how another hero's mushrooms reach a bot is unverified).
local groundSeen = setmetatable({}, { __mode = "k" })
function ForeignItems.GroundSeen(item)
	return item ~= nil and groundSeen[item] or nil
end
-- Entries: { item, name, owner (unit or nil), ownerPid, ownerName, location }.
function ForeignItems.DropList()
	local now = DotaTime()
	if dropCacheAt ~= nil and now >= dropCacheAt and now < dropCacheAt + 0.2 then
		return dropCache
	end
	dropCacheAt = now
	local list = {}
	for _, drop in pairs(GetDroppedItemList() or {}) do
		local item = drop ~= nil and drop.item or nil
		if item ~= nil and not item:IsNull() and drop.location ~= nil then
			local entry = {
				item = item,
				name = item:GetName(),
				owner = drop.owner,
				ownerPid = OwnerPid(drop),
				ownerName = OwnerName(drop),
				location = drop.location,
			}
			list[#list + 1] = entry
			if ForeignItems.FORAGE[entry.name] then
				groundSeen[item] = entry.ownerPid ~= nil and entry.ownerName or "none"
			end
			if entry.ownerPid ~= nil then
				ownerByItem[item] = { pid = entry.ownerPid, name = entry.ownerName }
			end
		end
	end
	dropCache = list
	return list
end

-- Is this inventory item foreign to the bot? Returns foreign, owner name, how.
function ForeignItems.Check(bot, item)
	if item == nil or item:IsNull() then
		return false
	end
	local name = item:GetName()
	local marked = bot._foreignNames ~= nil and bot._foreignNames[name] or nil
	if marked ~= nil then
		return true, marked.owner, marked.how
	end
	local rec = ownerByItem[item]
	if rec ~= nil and ForeignItems.IsForeignOwner(name, rec.pid, bot:GetPlayerID()) then
		return true, rec.name, "drop-list"
	end
	if ForeignItems.FORAGE[name] and ForeignItems.NoKitForage(name, ForeignItems.HadKit(bot)) then
		return true, "unknown", "no-kit"
	end
	return false
end

-- Pure: is this a mushroom of the bot's own Forager's Kit? The kit sits in the neutral slot (16) and grows its
-- mushrooms into the bot's own backpack ([SHy-NEUTRAL] t=786 puck slot16=item_foragers_kit, game 077). neutralName:
-- the name of the item in slot 16.
function ForeignItems.IsOwnKitForage(itemName, neutralName)
	return ForeignItems.FORAGE[itemName] == true and neutralName == "item_foragers_kit"
end
-- Pure: a mushroom in the bag of a bot that does not hold a Forager's Kit, and never held one this game (#116, game
-- 087: Sven's mushrooms reached Puck, Largo and Brewmaster, none of whom had the kit; each one's eat orders consumed
-- nothing, 7 orders twice, before it was dropped). It is not eaten or swapped, and DropForeignItems drops it once.
-- hadKit: the bot holds the kit, or held it earlier this game: its own mushrooms stay its own after the kit is
-- replaced by another neutral (ForeignItems.HadKit; also latched by the slot-16 check in item_purchase_generic.lua).
-- The rule (maintainer, D8 2026-11-27): "heroes can't eat others (ally/enemy) mushrooms. a hero can only eat their
-- own mushrooms. one hero may have changed neutral item from Forager's Kit to another item when they still have
-- Forager's Kit in their inventory." It fits the logs: game 087 (three allies, no eat) and game 062 (Nyx Assassin,
-- three not-consumed lines on Nature's Prophet's mushroom). Game 062's Kez printed one eat order for a mushroom with
-- no kit and no not-consumed line after it; one order with no follow-up does not show the mushroom was eaten.
function ForeignItems.NoKitForage(itemName, hadKit)
	return ForeignItems.FORAGE[itemName] == true and not hadKit
end
function ForeignItems.NeutralName(bot)
	local item = bot:GetItemInSlot(16)
	return item ~= nil and not item:IsNull() and item:GetName() or nil
end
-- Whether the bot holds or held a Forager's Kit this game (read off slot 16, remembered on the bot).
function ForeignItems.HadKit(bot)
	if bot._hadForagersKit then
		return true
	end
	if ForeignItems.NeutralName(bot) == "item_foragers_kit" then
		bot._hadForagersKit = true
		return true
	end
	return false
end

-- Mark an item name as foreign for this bot for the rest of the game (used for Forager mushrooms, which stack, so
-- the name is the item). Returns whether it was marked.
-- Never a "not-consumed" mushroom while the bot holds its own Forager's Kit (#116, game 077, 18:13: Puck's own
-- Tomo'kan Ringcap read not-consumed 2s after it left the backpack, was marked owner=unknown and dropped; the ground
-- said it was his, and it stayed there).
function ForeignItems.MarkName(bot, name, owner, how)
	if how == "not-consumed" and ForeignItems.IsOwnKitForage(name, ForeignItems.NeutralName(bot)) then
		return false
	end
	bot._foreignNames = bot._foreignNames or {}
	if bot._foreignNames[name] == nil then
		bot._foreignNames[name] = { owner = owner or "unknown", how = how or "unknown" }
	end
	return true
end

-- An own mushroom that waits in the backpack with every main slot full is given up after this long (#116, game
-- 100: Huskar's and Keeper's Vital Toadstools sat in the backpack from 26:33 to the end, 53 `wait-slot
-- why=main-full` lines, never eaten). It can't be moved in: a script swap with an occupied main slot does nothing
-- (docs/BOT_API_RUNTIME.md, 0 of 6), and dropping a main item for it risks that item for little: the Vital
-- Toadstool is 1% max HP regen for 10s, lost on a hero's hit (7.42 items.txt item_foragers_health:
-- health_regen_pct 1, buff_duration 10, break_on_hero_damage 1), the Ironwood Nut one attribute point (bonus_stat
-- 1). Its cost is 0, so selling earns nothing: it is dropped, which frees the backpack slot (a Roshan item's room
-- drop needs one) and ends the wait lines. An ally that walks over it gets another player's mushroom, which the
-- no-kit rule drops again. The 180s is a judgement value.
ForeignItems.FORAGE_GIVE_UP_AFTER = 180
-- Drop orders per give-up (a drop order can be lost, game 084: item.lua drop-again).
ForeignItems.FORAGE_GIVE_UP_TRIES = 3
-- Pure: the next give-up step for a mushroom that has waited `waited` seconds with the main slots full and had
-- `tries` drop orders: "wait", "drop", or "done" (the tries are used up: no more orders or lines).
function ForeignItems.ForageGiveUp(waited, tries)
	if (tries or 0) >= ForeignItems.FORAGE_GIVE_UP_TRIES then
		return "done"
	end
	if waited >= ForeignItems.FORAGE_GIVE_UP_AFTER then
		return "drop"
	end
	return "wait"
end

-- The wait and the give-up for the bot's own mushrooms in the backpack while every main slot is full (#116, game
-- 100). Called from ItemPurchaseThink; returns true when it gave a drop order (the caller ends its think there).
-- It moves nothing into the main slots: there are no swap orders any more (#218, maintainer 2026-12-23: "yes drop
-- swap, use item drop instead"); with a main slot free the wait ends, and the mushroom is left to the code that
-- brings a backpack item into a free main slot.
-- Same calm and 3 s step as the old forage swap: no enemy hero within 1200, not hit by a hero for 3 s.
-- bot._forageGiveUp[name] = { since (the first wait with the main slots full), tries (drop orders) }.
-- Lines: [SHy-FORAGE] wait-slot item= slot= why=main-full (at most once per 60 s per bot), and
-- [SHy-FORAGE] give-up item= slot= waited= try= (each drop order; the next 3 s step repeats it while the mushroom
-- is still in the bag, up to FORAGE_GIVE_UP_TRIES). The own-drop pick-up leaves it (bot._forageDropped).
function ForeignItems.ForageWaitThink(bot, now)
	if now <= (bot._forageWaitStepAt or -100) + 3.0 then
		return false
	end
	-- A wait ends when its mushroom left the backpack (eaten, dropped, moved in).
	for name in pairs(bot._forageGiveUp or {}) do
		local slotNow = bot:FindItemSlot(name)
		if slotNow < 6 or slotNow > 8 then
			bot._forageGiveUp[name] = nil
		end
	end
	local forageName, forageSlot, forageItem = nil, -1, nil
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			if ForeignItems.FORAGE[name] and not ForeignItems.Check(bot, item) then
				forageName, forageSlot, forageItem = name, slot, item
				break
			end
		end
	end
	if forageItem == nil then
		return false
	end
	if #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) > 0 or bot:WasRecentlyDamagedByAnyHero(3.0) then
		return false
	end
	bot._forageWaitStepAt = now
	bot._forageGiveUp = bot._forageGiveUp or {}
	for slot = 0, 5 do
		if bot:GetItemInSlot(slot) == nil then
			bot._forageGiveUp[forageName] = nil
			return false
		end
	end
	local giveUp = bot._forageGiveUp[forageName]
	if giveUp == nil then
		giveUp = { since = now, tries = 0 }
		bot._forageGiveUp[forageName] = giveUp
	end
	local hero = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	local step = ForeignItems.ForageGiveUp(now - giveUp.since, giveUp.tries)
	if step == "drop" then
		giveUp.tries = giveUp.tries + 1
		bot._forageDropped = bot._forageDropped or {}
		bot._forageDropped[forageName] = now
		pcall(
			print,
			string.format(
				"[SHy-FORAGE] t=%.0f %s give-up item=%s slot=%d waited=%.0f try=%d",
				now,
				hero,
				forageName,
				forageSlot,
				now - giveUp.since,
				giveUp.tries
			)
		)
		bot:Action_DropItem(forageItem, bot:GetLocation())
		return true
	end
	if step == "wait" and now >= (bot._forageWaitLogAt or -999) then
		bot._forageWaitLogAt = now + 60
		pcall(
			print,
			string.format(
				"[SHy-FORAGE] t=%.0f %s wait-slot item=%s slot=%d why=main-full",
				now,
				hero,
				forageName,
				forageSlot
			)
		)
	end
	return false
end

-- Was this name dropped as foreign by this bot? Its own-drop pick-ups leave it on the ground.
function ForeignItems.WasDropped(bot, name)
	return bot._foreignDropped ~= nil and bot._foreignDropped[name] ~= nil
end

return ForeignItems
