-- Shared bot system: sell back what a game pause bought against the limits (#613).
--
-- Games 063, 074, 088, 089, 091, 092 (#15, #298) and 276 (#613): during a pause bots get items that no script line
-- bought, and the gold pays for them (game 276, 19:26, a 22 s pause: Necrophos got a second pair of Boots and a Tango,
-- gold 1253 -> 665 (the `pause-diff` line); Earthshaker and Sniper a Tango, Puck a TP). The cause is outside our
-- scripts: no VScript line prints between the engine's `Pause = true` and `Pause = false` lines, every script buy runs
-- behind a DotaTime() gate that stands still in a pause (purchase_rules.lua, the 1 s period), and the state the buy
-- list keeps (the list, the item and part being bought) is printed below so a game can show whether a pause changes it.
-- The buyer is most likely Valve's own bot buying (unverified). A script cannot refuse a buy it never sees, so the
-- limit is applied after the resume:
--   1. PauseDiff (pause_diff.lua) keeps the items and gold from before the pause (bot._pauseDiffPending.before).
--   2. While some of the pause's spend is not matched by an item (at most WINDOW_MAX s after the resume: the courier
--      may carry the items a while), each new item that the spend pays for is judged once by PauseRebuyRules.Verdict
--      (no second Boots, no starting item after the laning stage, no second TP). Items that come with a fresh gold drop
--      between two thinks are the script's own buys and are left alone.
--   3. A refused item is sold: from the stash at once (whether a stash sale works away from a shop is unverified; the
--      result line says), from the backpack or bag at the next shop visit. A copy on the courier is waited for.
-- Logs ([SHy-BUY]):
--   pause-state   the first purchase think after a pause: the buy list before -> now (list length, the item and the
--                 part being bought, parts left), gold before -> now and the gold the pause spent.
--   pause-rebuy   each new item the pause paid for: verdict=keep|sell why= cost= plan= (how many of it the rest of the
--                 build is made from); own-buy (a script buy, left alone).
--                 The pause's gold that no item is found for is #154's line (pause-spend unseen=), not printed here.
--   pause-refund  each refused item: sold (gold before -> after) | failed (where, moved=yes when the courier took it,
--                 fountain distance) | gave-up (reason=gone|no-shop|sale-failed, the thinks it waited at a shop, the
--                 nearest it came to the fountain while it held the copy, the failed sales).
local PauseDiff = require(GetScriptDirectory() .. "/lib/systems/pause_diff")
local Rules = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy_rules")
local PauseRebuy = {}

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Short(name)
	return (string.gsub(tostring(name or "-"), "^item_", ""))
end

local function Log(bot, fmt, ...)
	pcall(print, string.format("[SHy-BUY] t=%.0f %s " .. fmt, DotaTime(), HeroName(bot), ...))
end

-- Items in slots 0-16 (as PauseDiff's snapshot: inventory, backpack, stash, TP, neutral), without the item_ prefix.
local function ItemNames(bot)
	local names = {}
	for slot = 0, PauseDiff.LAST_SLOT do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			names[#names + 1] = (string.gsub(item:GetName(), "^item_", ""))
		end
	end
	return names
end

local function CountItem(bot, name)
	local n = 0
	for slot = 0, PauseDiff.LAST_SLOT do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and item:GetName() == name then
			n = n + 1
		end
	end
	return n
end

-- Basic item -> how many the rest of the build is made from (the list still to buy and the item being bought). An
-- owned-count table that is always 0 makes Item.GetBasicItems list every part (as NeededLater in
-- item_purchase_generic.lua).
local function PlanNeeds(bot)
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local plan = {}
	for _, it in ipairs(bot.purchaseListInReverseOrder or {}) do
		plan[#plan + 1] = it
	end
	if bot.currBuyingItemInPurchaseList ~= nil then
		plan[#plan + 1] = bot.currBuyingItemInPurchaseList
	end
	local none = setmetatable({}, {
		__index = function()
			return 0
		end,
	})
	local needs = {}
	for _, it in ipairs(plan) do
		local ok, parts = pcall(Item.GetBasicItems, { it }, none)
		if ok and type(parts) == "table" then
			for _, part in ipairs(parts) do
				needs[part] = (needs[part] or 0) + 1
			end
		end
	end
	return needs
end

-- The buy list's state, kept after every purchase think (PurchaseGate.Wrap) so the first think after a pause can print
-- it next to the state it finds.
function PauseRebuy.Record(bot)
	if bot == nil then
		return
	end
	local p = bot._pauseRebuyPlan
	if p == nil then
		p = {}
		bot._pauseRebuyPlan = p
	end
	p.list = #(bot.purchaseListInReverseOrder or {})
	p.cur = bot.currBuyingItemInPurchaseList
	p.basic = bot.currBuyingBasicItem
	p.parts = #(bot.currBuyingBasicItemList or {})
end

local function Start(bot, pending)
	local before = pending.before
	local gold = bot:GetGold()
	local held = {}
	for _, short in ipairs(before.items or {}) do
		local name = "item_" .. short
		held[name] = (held[name] or 0) + 1
	end
	local old = bot._pauseRebuy
	bot._pauseRebuy = {
		before = before,
		held = held,
		resumeAt = DotaTime(),
		budget = (before.gold or 0) - gold + Rules.GOLD_SLACK,
		judged = {},
		queue = old ~= nil and old.queue or {},
		lastGold = gold,
	}
	local p = bot._pauseRebuyPlan or {}
	Log(
		bot,
		"pause-state paused=%.0f plan=%d->%d current=%s->%s basic=%s->%s parts=%d->%d gold=%d->%d spent=%d",
		pending.paused or 0,
		p.list or -1,
		#(bot.purchaseListInReverseOrder or {}),
		Short(p.cur),
		Short(bot.currBuyingItemInPurchaseList),
		Short(p.basic),
		Short(bot.currBuyingBasicItem),
		p.parts or -1,
		#(bot.currBuyingBasicItemList or {}),
		before.gold or -1,
		gold,
		(before.gold or 0) - gold
	)
end

-- New items the pause paid for, each copy judged once. gold: the bot's gold now (before this think's buys).
local function Judge(bot, state, now, gold)
	local added = PauseDiff.Changes(state.before.items, ItemNames(bot))
	local fresh = {}
	local seen = {}
	for _, short in ipairs(added) do
		seen[short] = (seen[short] or 0) + 1
		if seen[short] > (state.judged[short] or 0) then
			fresh[#fresh + 1] = short
		end
	end
	if #fresh == 0 then
		return
	end
	-- The script bought something in the last think (the gold dropped): what is new now is its buy.
	if state.lastGold - gold >= Rules.FRESH_DROP then
		for _, short in ipairs(fresh) do
			state.judged[short] = (state.judged[short] or 0) + 1
			Log(bot, "pause-rebuy %s verdict=keep why=own-buy gold=%d->%d", short, state.lastGold, gold)
		end
		return
	end
	local paid, left = Rules.Paid(fresh, state.budget, function(short)
		return GetItemCost("item_" .. short)
	end)
	state.budget = left
	local needs = nil
	for _, buy in ipairs(paid) do
		state.judged[buy.name] = (state.judged[buy.name] or 0) + 1
		local name = "item_" .. buy.name
		needs = needs or PlanNeeds(bot)
		local verdict, why = Rules.Verdict(name, {
			held = state.held,
			laning = bot.isInLanePhase == true,
			planNeeds = needs,
			level = bot:GetLevel(),
		})
		Log(
			bot,
			"pause-rebuy %s verdict=%s why=%s cost=%d held=%d laning=%s plan=%d",
			buy.name,
			verdict,
			why,
			buy.cost,
			state.held[name] or 0,
			tostring(bot.isInLanePhase == true),
			needs[name] or 0
		)
		if verdict == "sell" then
			state.queue[#state.queue + 1] =
				{ name = name, why = why, at = now, count = CountItem(bot, name), cost = buy.cost }
		end
	end
end

-- Returns whether the bot is at a shop, and its fountain distance (for the gave-up line).
local function AtShop(bot)
	local fountain, secret, side = bot:DistanceFromFountain(), bot:DistanceFromSecretShop(), bot:DistanceFromSideShop()
	-- A negative distance is "no such shop" (DistanceFromSideShop() is -2147483648 on this map; SellMarkedItems).
	return (fountain >= 0 and fountain <= 500) or (secret >= 0 and secret <= 200) or (side >= 0 and side <= 200),
		fountain
end

-- The slot to sell from: the stash (9-14) first, anywhere unless a stash sale failed before; then, only at a shop, the
-- backpack before the main slots (8 down to 0), so the pair in use stays and the copy goes. The TP slot (15) is the TP
-- that is kept.
local function SellSlot(bot, entry, atShop)
	if atShop or not entry.stashFailed then
		for slot = 9, 14 do
			local item = bot:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() and item:GetName() == entry.name then
				return slot, item
			end
		end
	end
	if atShop then
		for slot = 8, 0, -1 do
			local item = bot:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() and item:GetName() == entry.name then
				return slot, item
			end
		end
	end
	return nil
end

local function Sell(bot, state, now)
	local atShop, fountain = nil, nil
	for i = #state.queue, 1, -1 do
		local entry = state.queue[i]
		local count = CountItem(bot, entry.name)
		local try = entry.try
		if try ~= nil then
			if now - try.at >= 1 then
				entry.try = nil
				local where = try.slot >= 9 and "stash" or "bag"
				if Rules.Sold(try.count, count, try.gold, bot:GetGold(), entry.cost) then
					Log(
						bot,
						"pause-refund sold %s why=%s slot=%d where=%s gold=%d->%d cost=%d",
						Short(entry.name),
						entry.why,
						try.slot,
						where,
						try.gold,
						bot:GetGold(),
						entry.cost
					)
					table.remove(state.queue, i)
				else
					entry.retryAt = now + Rules.RETRY
					entry.fails = (entry.fails or 0) + 1
					if try.slot >= 9 then
						entry.stashFailed = true
					end
					Log(
						bot,
						"pause-refund failed %s why=%s slot=%d where=%s moved=%s fountain=%d",
						Short(entry.name),
						entry.why,
						try.slot,
						where,
						count < try.count and "yes" or "no",
						math.floor(bot:DistanceFromFountain())
					)
				end
			end
		elseif now - entry.at > Rules.GIVE_UP then
			-- Live game a1bff8d (t=1937): Dazzle's pause-bought Blood Grenade had left the bag (dropped at t=1757) and
			-- his Mango sat in a main slot for 180 s with no shop visit (fountain 5000-7600 away); the reason says which.
			Log(
				bot,
				"pause-refund gave-up %s why=%s reason=%s held=%d of=%d shopThinks=%d nearest=%s fails=%d",
				Short(entry.name),
				entry.why,
				Rules.GiveUpReason(count, entry.count, entry.shopThinks),
				count,
				entry.count,
				entry.shopThinks or 0,
				entry.nearest ~= nil and tostring(math.floor(entry.nearest)) or "-",
				entry.fails or 0
			)
			table.remove(state.queue, i)
		elseif count >= entry.count and now >= (entry.retryAt or -999) then
			-- Fewer copies than when it was judged: the copy is on the courier (or was used); wait for it.
			if atShop == nil then
				atShop, fountain = AtShop(bot)
			end
			if atShop then
				entry.shopThinks = (entry.shopThinks or 0) + 1
			end
			if fountain >= 0 and (entry.nearest == nil or fountain < entry.nearest) then
				entry.nearest = fountain
			end
			local slot, item = SellSlot(bot, entry, atShop)
			if slot ~= nil then
				entry.try = { at = now, count = count, gold = bot:GetGold(), slot = slot }
				bot:ActionImmediate_SellItem(item)
				-- SellMarkedItems waits a second (its own 1 s timer), so it does not sell a second copy of the same
				-- item in this think (#154 also sells a spare pair of Boots).
				bot._sellMarkAt = now
				return
			end
		end
	end
end

local function Run(bot)
	local pending = bot._pauseDiffPending
	if pending ~= nil and pending ~= bot._pauseRebuySeen and pending.before ~= nil then
		bot._pauseRebuySeen = pending
		Start(bot, pending)
	end
	local state = bot._pauseRebuy
	if state == nil then
		return
	end
	local now = DotaTime()
	local gold = bot:GetGold()
	local judging = Rules.Judging(now, state.resumeAt, state.budget)
	if judging then
		Judge(bot, state, now, gold)
		judging = Rules.Judging(now, state.resumeAt, state.budget)
	end
	state.lastGold = gold
	Sell(bot, state, now)
	if not judging and #state.queue == 0 then
		bot._pauseRebuy = nil
	end
end

-- Call once per purchase think, right after PauseDiff.Watch (it sets bot._pauseDiffPending on the resume). An error
-- prints once per bot as [SHy-ERROR] (the caller's pcall would hide it).
function PauseRebuy.Tick(bot)
	if bot == nil or not bot:IsHero() or bot:IsIllusion() then
		return
	end
	local ok, err = pcall(Run, bot)
	if not ok and not bot._pauseRebuyErr then
		bot._pauseRebuyErr = true
		pcall(print, string.format("[SHy-ERROR] t=%.1f %s pause-rebuy: %s", DotaTime(), HeroName(bot), tostring(err)))
	end
end

return PauseRebuy
