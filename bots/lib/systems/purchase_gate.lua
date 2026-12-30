-- Shared bot system: the item purchase think's frame gate (#52).
--
-- The engine calls ItemPurchaseThink on every frame, 9000 times per 5 minutes per bot (game 129, [SHy-PERFSUM]:
-- 290-650 ms per 5 minutes). Its buying, selling, TP and ward logic runs at most once a second after the opening
-- (item_purchase_generic.lua, bot.lastItemPurchaseFrameProcessTime and bots/lib/systems/purchase_rules.lua). What
-- still ran on every frame was the part above that gate: the error guard's pcall, PauseDiff.Watch (a snapshot of 17
-- item slots, #15), the ARDM hero check, the swap probe check and the role-rebuild check. Buyback and the courier are
-- other entry points (BuybackUsageThink every 2 s, CourierUsageThink every 0.5 s) and do not change here.
--
-- A frame on which that gate would stop the think anyway returns before all of it. The gate's timer and rule are the
-- think's own, so the think buys, sells and swaps on exactly the same frames. What moves: the role rebuild and the
-- ARDM hero change wait for the next run of the think (at most 1 s), and PauseDiff takes its snapshot once a second
-- (before and after that run, so a buy is never read as a pause change).
-- Measured in games 132-134 (A/B harness, #52): faster in every team, z -5.8 to -13.7, about 4-6% of script time.
-- Maintainer, 2026-12-13: "agree to throttle itempurchasethink, it can even be longer like 1 seconds".
local PauseDiff = require(GetScriptDirectory() .. "/lib/systems/pause_diff")
local PurchaseRules = require(GetScriptDirectory() .. "/lib/systems/purchase_rules")
local PauseRebuy = require(GetScriptDirectory() .. "/lib/systems/pause_rebuy")
local PurchaseGate = {}

-- True when the think would stop at its own gate on this frame: the same rule, on the bot's own fields (timer, first
-- think, opening shop done).
function PurchaseGate.Skips(unit, now)
	return PurchaseRules.Waits(
		unit.lastItemPurchaseFrameProcessTime,
		now,
		PurchaseRules.FirstThink(unit._purchaseFirstAt, now),
		unit._openingShopDone
	)
end

-- Returns the think wrapped. getBot() returns the unit whose timer the think keeps (item_purchase_generic.lua's own
-- `bot`, which an ARDM hero change replaces).
function PurchaseGate.Wrap(think, getBot)
	if type(think) ~= "function" then
		return think
	end
	return function(...)
		local unit = getBot()
		if unit ~= nil and PurchaseGate.Skips(unit, DotaTime()) then
			return
		end
		think(...)
		-- The think's own Watch ran before its buys: a second snapshot after them, so the next one (a second later,
		-- or after a pause) compares against what the bot holds now.
		unit = getBot()
		if unit ~= nil then
			pcall(PauseDiff.Watch, unit)
			-- #613: the buy list's state after the think, printed by the first think after a pause.
			pcall(PauseRebuy.Record, unit)
		end
	end
end

return PurchaseGate
