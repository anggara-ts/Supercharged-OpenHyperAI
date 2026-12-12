-- Shared bot system: the item purchase think's frame gate (#52). MEASUREMENT BUILD: an A/B experiment of
-- bots/dev/perf_ab.lua (docs/MEASURING_PERFORMANCE.md); the experiment and the path that loses come out before the PR
-- merges.
--
-- The engine calls ItemPurchaseThink on every frame, 9000 times per 5 minutes per bot (game 129, [SHy-PERFSUM]:
-- 290-650 ms per 5 minutes). Its buying, selling, TP and ward logic already runs at most once a second after 0:30
-- (item_purchase_generic.lua, bot.lastItemPurchaseFrameProcessTime). What still runs on every frame is the part above
-- that gate: the error guard's pcall, PauseDiff.Watch (a snapshot of 17 item slots, #15), the ARDM hero check, the
-- swap probe check and the role-rebuild check. Buyback and the courier are other entry points (BuybackUsageThink every
-- 2 s, CourierUsageThink every 0.5 s) and do not change here.
--
-- Arm purchase.gate: a frame on which that 1 s gate would stop the think anyway returns before all of it. The gate's
-- timer and rule are the think's own, so the think buys, sells and swaps on exactly the same frames. What moves: the
-- role rebuild and the ARDM hero change wait for the next run of the think (at most 1 s), and PauseDiff takes its
-- snapshot once a second (before and after that run, so a buy is never read as a pause change).
-- Maintainer, 2026-12-13: "agree to throttle itempurchasethink, it can even be longer like 1 seconds".
local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
local PauseDiff = require(GetScriptDirectory() .. "/lib/systems/pause_diff")
local PurchaseGate = {}

-- Seconds between two runs of the think's logic, and the game time before which it runs on every frame (the opening
-- buys at the fountain): the values of item_purchase_generic.lua's own gate.
PurchaseGate.PERIOD = 1
PurchaseGate.OPENING = 30

PurchaseGate.switch = PerfAb.Define({ name = "purchase", variants = { { name = "gate", on = { "gate" } } } })

-- Pure: true when the think would stop at its own gate on this frame. lastRunAt: the bot's
-- lastItemPurchaseFrameProcessTime (nil before its first run).
function PurchaseGate.Skips(lastRunAt, now)
	return lastRunAt ~= nil and now > PurchaseGate.OPENING and now - lastRunAt < PurchaseGate.PERIOD
end

-- Returns the think wrapped: with the switch off it is the think unchanged. getBot() returns the unit whose timer
-- the think keeps (item_purchase_generic.lua's own `bot`, which an ARDM hero change replaces).
function PurchaseGate.Wrap(think, getBot)
	if type(think) ~= "function" then
		return think
	end
	local switch = PurchaseGate.switch
	return function(...)
		if not switch.gate then
			return think(...)
		end
		local unit = getBot()
		if unit ~= nil and PurchaseGate.Skips(unit.lastItemPurchaseFrameProcessTime, DotaTime()) then
			return
		end
		think(...)
		-- The think's own Watch ran before its buys: a second snapshot after them, so the next one (a second later,
		-- or after a pause) compares against what the bot holds now.
		unit = getBot()
		if unit ~= nil then
			pcall(PauseDiff.Watch, unit)
		end
	end
end

return PurchaseGate
