-- Shared bot system: what a game pause changes in a bot's items and gold (#15). Games 089 and 091: after every pause
-- bots took stash items that no [SHy-BUY] line bought, replaying their early purchases in order (Zeus: Mantle, then
-- Circlet, then the Null Talisman recipe; Lion: Boots, Ring of Regen, Wind Lace). No script line prints during a pause,
-- so the change is read on the first think after it: the items and gold of the last think before the pause against
-- the ones now, once at the resume and once PAUSE_SETTLE seconds later (the copies may arrive a moment after).
-- Log: [SHy-BUY] pause-diff when=resume|settled paused= gold=before->after new= gone=.
-- Game 276 (t=1166, a 22 s pause): Necrophos got Boots and a Tango, Puck a TP and Earthshaker a Tango with no bought
-- line. No VScript line prints between the engine's Pause = true and Pause = false lines, and every script buy order
-- prints one (Purchase in item_purchase_generic.lua), so the buyer is outside our scripts (Valve's own bot buying or a
-- player's shared control; unverified). The settled report now prints `bought <item> via=pause` for each new item the
-- gold drop pays for, so "every buy is logged" holds for these too. A bought item the courier already took by then
-- (Sniper's Tango: `stash=tango` on the courier at the resume, never in his slots) is not seen: the gold the pause
-- spent beyond the items seen prints as `pause-spend ... unseen=`.
local PauseDiff = {}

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

-- The new items that the gold drop pays for: those are buys, not a courier delivery or a pickup (those cost no gold).
-- added: sorted item names (Changes); goldBefore / goldAfter: gold of the two snapshots; costOf(name): item cost.
-- Greedy in list order; a death in the pause also drops gold, so this may call an unpaid item bought (rare).
function PauseDiff.Bought(added, goldBefore, goldAfter, costOf)
	local budget = (goldBefore or 0) - (goldAfter or 0) + PauseDiff.GOLD_SLACK
	local bought = {}
	for _, name in ipairs(added or {}) do
		local cost = costOf(name) or 0
		if cost > 0 and cost <= budget then
			budget = budget - cost
			bought[#bought + 1] = { name = name, cost = cost }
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

local function Snapshot(bot)
	local items = {}
	for slot = 0, PauseDiff.LAST_SLOT do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			items[#items + 1] = (string.gsub(item:GetName(), "^item_", ""))
		end
	end
	return { t = DotaTime(), real = RealTime(), gold = bot:GetGold(), items = items }
end

local function Report(bot, when, before, now, paused)
	local added, gone = PauseDiff.Changes(before.items, now.items)
	print(
		string.format(
			"[SHy-BUY] t=%.0f %s pause-diff when=%s paused=%.0f gold=%d->%d new=%s gone=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			when,
			paused,
			before.gold,
			now.gold,
			#added > 0 and table.concat(added, ",") or "-",
			#gone > 0 and table.concat(gone, ",") or "-"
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
	local bought = PauseDiff.Bought(added, before.gold, goldAfter, costOf)
	for _, buy in ipairs(bought) do
		print(
			string.format(
				"[SHy-BUY] t=%.0f %s bought %s via=pause for=%s gold=%d cost=%d paused=%.0f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				buy.name,
				buy.name,
				now.gold,
				buy.cost,
				paused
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
		bot._pauseDiffPending = { before = last, at = now.t + PauseDiff.PAUSE_SETTLE, paused = paused }
	end
end

return PauseDiff
