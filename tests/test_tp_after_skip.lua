-- #317 diagnostic: a retreat TP let through within DIES_HOLD seconds of a tp-skip prints tp-after-skip (games 300 and
-- 308: Sniper and Earthshaker died in the channel of such a TP).
local T = ...

T.test("retreat TP: a TP let through after a skip is logged, and every skip is stamped", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local logAt = string.find(src, "tp-after-skip last=%s ago=%.1f reason=%s hp=%.2f rate=%.0f ttd=%.1f", 1, true)
	T.ok(logAt ~= nil, "the diagnostic line")
	T.ok(
		string.find(src, "skipAgo <= TpHoldRules.DIES_HOLD and now >= (bot._tpAfterSkipLogAt", 1, true) ~= nil,
		"throttled"
	)
	T.ok(string.find(src, "bot._tpAfterSkipLogAt = now + 2", 1, true) ~= nil, "at most every 2s")
	local stampAt = string.find(src, "bot._tpLastSkipAt, bot._tpLastSkipWhy = now, skipWhy", 1, true)
	T.ok(stampAt ~= nil, "every skip is stamped")
	-- The stamp sits after the skip's own log, right before the skip returns: not on the TP's way out.
	local returnAt = string.find(src, "return BOT_ACTION_DESIRE_NONE", stampAt, true)
	T.ok(returnAt ~= nil and returnAt - stampAt < 80, "stamped on the skip path")
end)
