-- Cores carry a Dust of Appearance against an invisible enemy hero (#612, game 276; maintainer, 2026-12-28: "cores can
-- buy dust too when they have free slot, and sell or use them if need space for new item"). Run from the purchase think
-- (item_purchase_generic.lua), once a second per core bot. The rules are in invis_counter_rules.lua; the Dust itself is
-- used by the shared Dust rule (ability_item_usage_generic.lua, DustDesire), as for supports.
--   buy   while an enemy hero can go invisible (Role.invisEnemyExist), from level 5 with Boots, into a free main slot
--         that nothing in the stash will take.
--   free  when the Dust is in the way (main full and a new item of 1000+ gold waits in the backpack, or the Dust itself
--         is in the backpack): sold only at a shop the bot is already at; it never walks to one to sell (maintainer,
--         2026-12-28: "i'd lean to use it if the bot need to go to fountain / secret shop to sell to save time"). Away
--         from a shop a main-slot Dust goes on the normal Dust rule for 10 s (an invisible enemy near gets it), then
--         is used to free the slot (bot._coreDustUseFor, read by DustDesire: use why=need-slot). A backpack Dust can't
--         be cast and waits for the next shop visit. No new core Dust for 3 minutes after a sale or a slot use.
-- [SHy-DUST] t= <hero> core-buy gold= free= stash= | core-skip why=main-full (once a minute) | core-sell why= |
-- core-use why=new-item pack= (at most every 10 s).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Item = require(GetScriptDirectory() .. "/lib/systems/item")
local Role = require(GetScriptDirectory() .. "/lib/systems/role")
local Rules = require(GetScriptDirectory() .. "/lib/systems/invis_counter_rules")

local CoreDust = {}

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- The dearest backpack item but Dust (slots 6-8), and its name.
local function DearestBackpackItem(bot)
	local best, bestName = 0, nil
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			if name ~= "item_dust" then
				local cost = GetItemCost(name) or 0
				if cost > best then
					best, bestName = cost, name
				end
			end
		end
	end
	return best, bestName
end

local function StashCount(bot)
	local count = 0
	for slot = 9, 14 do
		if bot:GetItemInSlot(slot) ~= nil then
			count = count + 1
		end
	end
	return count
end

-- At a shop, as SellMarkedItems reads it (item_purchase_generic.lua): the side shop distance is negative on this map.
local function AtShop(bot)
	local fountain, secret, side = bot:DistanceFromFountain(), bot:DistanceFromSecretShop(), bot:DistanceFromSideShop()
	return (fountain >= 0 and fountain <= 500) or (secret >= 0 and secret <= 200) or (side >= 0 and side <= 200)
end

local function FreeSlot(bot, now, dustSlot)
	local packCost, packName = DearestBackpackItem(bot)
	local need = Rules.NeedSlot(Item.GetEmptyNonBackpackInventoryAmount(bot), dustSlot, packCost)
	if need == nil then
		bot._coreDustNeedSince = nil
		bot._coreDustUseFor = nil
		return
	end
	bot._coreDustNeedSince = bot._coreDustNeedSince or now
	local action = Rules.FreeSlotAction(need, AtShop(bot), now - bot._coreDustNeedSince)
	local shouldLog = now >= (bot._coreDustFreeLogAt or -999) + 10
	if action == "sell" then
		local dust = bot:GetItemInSlot(dustSlot)
		if dust ~= nil then
			bot:ActionImmediate_SellItem(dust)
			bot._coreDustHoldUntil = now + Rules.REBUY_HOLD
			if shouldLog then
				bot._coreDustFreeLogAt = now
				print(
					string.format(
						"[SHy-DUST] t=%.0f %s core-sell why=%s slot=%d pack=%s",
						now,
						HeroName(bot),
						need,
						dustSlot,
						packName ~= nil and (string.gsub(packName, "^item_", "")) or "-"
					)
				)
			end
		end
	elseif action == "use" then
		bot._coreDustUseFor = need
		bot._coreDustHoldUntil = now + Rules.REBUY_HOLD
		if shouldLog then
			bot._coreDustFreeLogAt = now
			print(
				string.format(
					"[SHy-DUST] t=%.0f %s core-use why=%s waited=%.0f pack=%s",
					now,
					HeroName(bot),
					need,
					now - bot._coreDustNeedSince,
					packName ~= nil and (string.gsub(packName, "^item_", "")) or "-"
				)
			)
		end
	end
end

function CoreDust.Think(bot)
	local now = DotaTime()
	if now < (bot._coreDustAt or -999) + 1 then
		return
	end
	bot._coreDustAt = now
	if not Fu.IsCore(bot) or bot:GetUnitName() == "npc_dota_hero_lone_druid_bear" or not bot:IsAlive() then
		return
	end
	local dustSlot = bot:FindItemSlot("item_dust")
	if dustSlot >= 0 then
		FreeSlot(bot, now, dustSlot)
		return
	end
	bot._coreDustNeedSince = nil
	bot._coreDustUseFor = nil
	if Role.invisEnemyExist ~= true then
		return
	end
	local cost = GetItemCost("item_dust") or 0
	local packCost = DearestBackpackItem(bot)
	local mainFree, stashCount = Item.GetEmptyNonBackpackInventoryAmount(bot), StashCount(bot)
	local ok, why = Rules.CoreDustBuy({
		isCore = true,
		invisEnemy = true,
		level = bot:GetLevel(),
		hasBoots = Item.HasBuyBoots(bot),
		dustHeld = false,
		courierBusy = (bot:GetCourierValue() or 0) > 0,
		mainFree = mainFree,
		stashCount = stashCount,
		packCost = packCost,
		gold = bot:GetGold(),
		cost = cost,
		now = now,
		holdUntil = bot._coreDustHoldUntil,
	})
	if ok then
		bot:ActionImmediate_PurchaseItem("item_dust")
		print(
			string.format(
				"[SHy-DUST] t=%.0f %s core-buy gold=%d free=%d stash=%d",
				now,
				HeroName(bot),
				bot:GetGold(),
				mainFree,
				stashCount
			)
		)
	elseif why == "main-full" and now >= (bot._coreDustSkipLogAt or -999) + 60 then
		bot._coreDustSkipLogAt = now
		print(
			string.format(
				"[SHy-DUST] t=%.0f %s core-skip why=main-full free=%d stash=%d pack=%d",
				now,
				HeroName(bot),
				mainFree,
				stashCount,
				packCost
			)
		)
	end
end

return CoreDust
