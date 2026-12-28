-- Shared bot system: what a game pause changes in a bot's items and gold (#15). Games 089 and 091: after every pause
-- bots took stash items that no [SHy-BUY] line bought, replaying their early purchases in order (Zeus: Mantle, then
-- Circlet, then the Null Talisman recipe; Lion: Boots, Ring of Regen, Wind Lace). No script line prints during a pause,
-- so the change is read on the first think after it: the items and gold of the last think before the pause against
-- the ones now, once at the resume and once PAUSE_SETTLE seconds later (the copies may arrive a moment after).
-- Log: [SHy-BUY] pause-diff when=resume|settled paused= gold=before->after new= gone=; at the settled report
-- `bought <item> via=pause ... upgrade=<gone parts>|-` per buy and `pause-spend ... unseen=` for gold no buy explains.
-- Game 276 (t=1166, a 22 s pause): Necrophos got Boots and a Tango, Puck a TP and Earthshaker a Tango with no bought
-- line. No VScript line prints between the engine's Pause = true and Pause = false lines, and every script buy order
-- prints one (Purchase in item_purchase_generic.lua), so the buyer is outside our scripts (Valve's own bot buying or a
-- player's shared control; unverified). The settled report now prints `bought <item> via=pause` for each new item the
-- gold drop pays for, so "every buy is logged" holds for these too. A bought item the courier already took by then
-- (Sniper's Tango: `stash=tango` on the courier at the resume, never in his slots) is not seen: the gold the pause
-- spent beyond the items seen prints as `pause-spend ... unseen=`.
-- Game 314 (live): the settled report prices what the resume read and the settled read found new (Merge), and a buy
-- that only added charges to a stack already held (StackBuys); the bought line names the reads (seen=).
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local PauseDiff = {}

-- items.txt (2026-12-11) via game_values.lua: the charges one buy of a stackable item gives (item_tango 3), by full name.
local STACK = GameValues.ItemStack or {}
local function PerBuy(short)
	return STACK["item_" .. short]
end

-- A think gap with this much more real time than game time is a pause (game time stops while paused).
PauseDiff.PAUSE_GAP = 2
PauseDiff.PAUSE_SETTLE = 3
-- Every slot that holds an item: inventory and backpack 0-8, stash 9-14, TP 15, neutral 16.
PauseDiff.LAST_SLOT = 16

-- realGap / gameGap: seconds of RealTime() and DotaTime() between two thinks.
function PauseDiff.IsPause(realGap, gameGap)
	return realGap ~= nil and gameGap ~= nil and realGap - gameGap >= PauseDiff.PAUSE_GAP
end

-- A pause buy may land a few gold short of its cost in the drop (income in the seconds around the pause).
PauseDiff.GOLD_SLACK = 50

-- A recipe upgrade made in the pause: the gone items that are parts of `name` (its recipe, and their parts' recipes
-- down to UPGRADE_DEPTH levels) are taken out of `left` (gone name -> count) and their cost is returned with their
-- names. Game 283 (t=2211): Necrophos' Boots of Travel became Boots of Travel 2 (gold 2551 -> 553); the full 4500 was
-- over the 1998 drop, so the buy read as unseen spend. items.txt (2026-12-11): item_travel_boots_2 = item_travel_boots
-- (2500) + item_recipe_travel_boots (2000), ItemCost 4500; the upgrade costs the 2000 recipe.
PauseDiff.UPGRADE_DEPTH = 3
local function TakeGoneParts(name, left, costOf, partsOf, depth, used)
	local paid = 0
	for _, part in ipairs(partsOf(name) or {}) do
		if (left[part] or 0) > 0 then
			left[part] = left[part] - 1
			paid = paid + (costOf(part) or 0)
			used[#used + 1] = part
		elseif depth < PauseDiff.UPGRADE_DEPTH then
			paid = paid + TakeGoneParts(part, left, costOf, partsOf, depth + 1, used)
		end
	end
	return paid
end

-- The new items that the gold drop pays for: those are buys, not a courier delivery or a pickup (those cost no gold).
-- added / gone: sorted item names (Changes); goldBefore / goldAfter: gold of the two snapshots; costOf(name): item
-- cost; partsOf(name): the item's recipe parts (short names) or nil. A new item built from gone items is priced at its
-- cost minus theirs (the recipe and parts bought in the pause), and its entry names them in `upgrade`.
-- Greedy in list order; a death in the pause also drops gold, so this may call an unpaid item bought (rare).
function PauseDiff.Bought(added, goldBefore, goldAfter, costOf, gone, partsOf)
	-- No gold dropped: nothing was bought in the pause, and the slack must not price a cheap item in. Headless games
	-- 286-305 (t=-90, the 90 s start-up gap reads as a pause): gold 600 -> 600 at the resume, then the starting buys
	-- printed `bought ... via=plan`, and the settled report also called each 50-gold Blood Grenade `via=pause`.
	local drop = (goldBefore or 0) - (goldAfter or 0)
	if drop <= 0 then
		return {}
	end
	local budget = drop + PauseDiff.GOLD_SLACK
	local left = {}
	for _, name in ipairs(gone or {}) do
		left[name] = (left[name] or 0) + 1
	end
	local bought = {}
	for _, name in ipairs(added or {}) do
		local cost = costOf(name) or 0
		local used = {}
		if partsOf ~= nil and next(left) ~= nil then
			local trial = {}
			for part, n in pairs(left) do
				trial[part] = n
			end
			local paid = TakeGoneParts(name, trial, costOf, partsOf, 1, used)
			-- An item that is not a buy (its cost over the drop) keeps the gone parts for the next one.
			if #used > 0 and cost - paid > 0 and cost - paid <= budget then
				left = trial
				cost = cost - paid
			else
				used = {}
			end
		end
		if cost > 0 and cost <= budget then
			budget = budget - cost
			bought[#bought + 1] = { name = name, cost = cost, upgrade = #used > 0 and table.concat(used, "+") or nil }
		end
	end
	return bought
end

-- Gold the pause spent (before -> the first read after it) that the seen buys do not explain, or 0.
function PauseDiff.Unseen(goldBefore, goldResume, bought)
	local spent = (goldBefore or 0) - (goldResume or goldBefore or 0)
	for _, buy in ipairs(bought or {}) do
		spent = spent - (buy.cost or 0)
	end
	return math.max(0, spent)
end

-- Items in `after` that `before` did not have, and the other way round, counted as multisets (two Boots after one is
-- one new Boots). before / after: lists of item names. Returns two sorted lists.
function PauseDiff.Changes(before, after)
	local count = {}
	for _, name in ipairs(before or {}) do
		count[name] = (count[name] or 0) + 1
	end
	local added = {}
	for _, name in ipairs(after or {}) do
		if (count[name] or 0) > 0 then
			count[name] = count[name] - 1
		else
			added[#added + 1] = name
		end
	end
	local gone = {}
	for name, n in pairs(count) do
		for _ = 1, n do
			gone[#gone + 1] = name
		end
	end
	table.sort(added)
	table.sort(gone)
	return added, gone
end

-- Buys that only added charges to a stack the bot already held. Game 314 (t=-73, a pause before the horn): Earthshaker
-- 95 -> 5 gold with no new item; a Tango (90 gold) bought into the Tango he held shows only as 3 more charges
-- (items.txt: item_tango ItemStackable 1, ItemInitialCharges 3; unverified that it was a Tango, the log had no charges).
-- beforeCharges / afterCharges: short name -> charges of all copies held; perBuy(name): the charges one buy gives, nil
-- for an item that does not stack. Returns name -> whole buys the gained charges make.
function PauseDiff.StackBuys(beforeCharges, afterCharges, perBuy)
	local out = {}
	for name, after in pairs(afterCharges or {}) do
		local per = perBuy(name)
		local gained = (after or 0) - ((beforeCharges or {})[name] or 0)
		if per ~= nil and per > 0 and gained >= per then
			out[name] = math.floor(gained / per)
		end
	end
	return out
end

local function Expand(count)
	local out = {}
	for name, n in pairs(count) do
		for _ = 1, n do
			out[#out + 1] = name
		end
	end
	table.sort(out)
	return out
end

-- The new and gone items over the reads after a pause (the resume read and the settled one), as multisets: per name
-- the most copies one read found new (or gone); a read's stack buys (StackBuys) count as new copies when they are more
-- than its new names. Game 314 (t=2214): Bloodseeker's pause Boots were new at the resume and sold from the stash a
-- second later (#613's pause-refund, gold 942 -> 1444), so the settled diff alone priced only his Blades of Attack and
-- printed the Boots' 500 gold as pause-spend unseen=499. before: { items =, charges = }; reads: a list of { tag =,
-- items =, charges = } (charges may be nil); perBuy: as StackBuys. Returns added and gone (sorted names) and seen:
-- name -> the tags of the reads that found it new ("resume+settled"), with "+stack" when charges counted it.
function PauseDiff.Merge(before, reads, perBuy)
	local addMax, goneMax, seen, stacked = {}, {}, {}, {}
	for _, read in ipairs(reads or {}) do
		local added, gone = PauseDiff.Changes(before.items, read.items)
		local count = {}
		for _, name in ipairs(added) do
			count[name] = (count[name] or 0) + 1
		end
		if before.charges ~= nil and read.charges ~= nil then
			for name, buys in pairs(PauseDiff.StackBuys(before.charges, read.charges, perBuy)) do
				if buys > (count[name] or 0) then
					count[name] = buys
					stacked[name] = true
				end
			end
		end
		for name, n in pairs(count) do
			addMax[name] = math.max(addMax[name] or 0, n)
			seen[name] = seen[name] ~= nil and (seen[name] .. "+" .. read.tag) or read.tag
		end
		local goneCount = {}
		for _, name in ipairs(gone) do
			goneCount[name] = (goneCount[name] or 0) + 1
		end
		for name, n in pairs(goneCount) do
			goneMax[name] = math.max(goneMax[name] or 0, n)
		end
	end
	for name in pairs(stacked) do
		seen[name] = seen[name] .. "+stack"
	end
	return Expand(addMax), Expand(goneMax), seen
end

-- items: short names (a plain list: #613's pause_rebuy.lua reads it); charges: short name -> charges of the stackable
-- items held (one GetCurrentCharges per stackable item).
local function Snapshot(bot)
	local items, charges = {}, {}
	for slot = 0, PauseDiff.LAST_SLOT do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local fullName = item:GetName()
			local short = (string.gsub(fullName, "^item_", ""))
			items[#items + 1] = short
			if STACK[fullName] ~= nil then
				charges[short] = (charges[short] or 0) + (item:GetCurrentCharges() or 0)
			end
		end
	end
	return { t = DotaTime(), real = RealTime(), gold = bot:GetGold(), items = items, charges = charges }
end

-- The pause-diff line's stack= field: each stack whose charges grew by a buy or more, as name:before->after charges.
local function StackText(before, now)
	local parts = {}
	for name in pairs(PauseDiff.StackBuys(before.charges, now.charges, PerBuy)) do
		parts[#parts + 1] =
			string.format("%s:%d->%d", name, (before.charges or {})[name] or 0, (now.charges or {})[name] or 0)
	end
	table.sort(parts)
	return #parts > 0 and table.concat(parts, ",") or "-"
end

local function Report(bot, when, before, now, paused)
	local added, gone = PauseDiff.Changes(before.items, now.items)
	print(
		string.format(
			"[SHy-BUY] t=%.0f %s pause-diff when=%s paused=%.0f gold=%d->%d new=%s gone=%s stack=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			when,
			paused,
			before.gold,
			now.gold,
			#added > 0 and table.concat(added, ",") or "-",
			#gone > 0 and table.concat(gone, ",") or "-",
			StackText(before, now)
		)
	)
	if when ~= "settled" then
		return
	end
	-- The gold of the first read after the pause: it is taken before this think's own buys, so it holds only what the
	-- pause changed. The settled read can also hold income, a death (Necrophos 665 -> 514 in game 276) or a script buy.
	local goldAfter = before.goldResume or now.gold
	local costOf = function(name)
		local ok, cost = pcall(GetItemCost, "item_" .. name)
		return ok and type(cost) == "number" and cost or 0
	end
	-- The recipe of a new item, for an upgrade made in the pause (first set of parts, as the buy code reads it).
	local partsOf = function(name)
		local ok, sets = pcall(GetItemComponents, "item_" .. name)
		if not ok or type(sets) ~= "table" or type(sets[1]) ~= "table" then
			return nil
		end
		local parts = {}
		for _, part in ipairs(sets[1]) do
			parts[#parts + 1] = (string.gsub(part, "^item_", ""))
		end
		return parts
	end
	-- What the resume read found new counts too: an item sold or moved off the bot before this read (#613's stash sale,
	-- the courier) was still bought with the gold the resume read already missed.
	local reads = {}
	if before.resumeItems ~= nil then
		reads[#reads + 1] = { tag = "resume", items = before.resumeItems, charges = before.resumeCharges }
	end
	reads[#reads + 1] = { tag = "settled", items = now.items, charges = now.charges }
	local seen
	added, gone, seen = PauseDiff.Merge(before, reads, PerBuy)
	local bought = PauseDiff.Bought(added, before.gold, goldAfter, costOf, gone, partsOf)
	for _, buy in ipairs(bought) do
		print(
			string.format(
				"[SHy-BUY] t=%.0f %s bought %s via=pause for=%s gold=%d cost=%d paused=%.0f upgrade=%s seen=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				buy.name,
				buy.name,
				now.gold,
				buy.cost,
				paused,
				buy.upgrade or "-",
				seen[buy.name] or "-"
			)
		)
	end
	local unseen = PauseDiff.Unseen(before.gold, goldAfter, bought)
	if unseen > PauseDiff.GOLD_SLACK then
		print(
			string.format(
				"[SHy-BUY] t=%.0f %s pause-spend gold=%d->%d seen=%d unseen=%d paused=%.0f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				before.gold,
				goldAfter,
				#bought,
				unseen,
				paused
			)
		)
	end
end

-- Call once per think (ItemPurchaseThink). Cheap: one snapshot of 17 slots per think.
function PauseDiff.Watch(bot)
	if bot == nil or not bot:IsHero() or bot:IsIllusion() then
		return
	end
	local now = Snapshot(bot)
	local last = bot._pauseDiffLast
	bot._pauseDiffLast = now
	local pending = bot._pauseDiffPending
	if pending ~= nil and now.t >= pending.at then
		bot._pauseDiffPending = nil
		pcall(Report, bot, "settled", pending.before, now, pending.paused)
	end
	if last ~= nil and PauseDiff.IsPause(now.real - last.real, now.t - last.t) then
		local paused = (now.real - last.real) - (now.t - last.t)
		pcall(Report, bot, "resume", last, now, paused)
		last.goldResume = now.gold
		last.resumeItems = now.items
		last.resumeCharges = now.charges
		bot._pauseDiffPending = { before = last, at = now.t + PauseDiff.PAUSE_SETTLE, paused = paused }
	end
end

return PauseDiff
