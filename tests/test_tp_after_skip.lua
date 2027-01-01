-- #317 diagnostic: a retreat TP let through within DIES_HOLD seconds of a tp-skip prints tp-after-skip (games 300 and
-- 308: Sniper and Earthshaker died in the channel of such a TP).
local T = ...

T.test("retreat TP: a TP let through after a skip is logged, and every skip is stamped", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local logAt = string.find(
		src,
		"tp-after-skip last=%s ago=%.1f reason=%s why=%s hp=%.2f rate=%.0f ttd=%.1f burst=%s reach=%s",
		1,
		true
	)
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

T.test("retreat TP: ReachSummary names the first chaser and the rule that let him out (game 300)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_hold_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	-- Game 300 t=1496: Sniper at 0.20 HP, Bloodseeker 1326 away at 601 speed, seen 2.1s ago: he reaches her in the
	-- channel (the reach skip). A second later he is 3.1s out of sight: past REACH_UNSEEN, so he no longer counts.
	local function bloodseeker(unseen)
		return { name = "bloodseeker", dist = 1326, speed = 601, range = 150, hit = 60, held = 0, unseen = unseen }
	end
	local s = { chan = 3, hpShare = 0.2, hp = 120, chasers = { bloodseeker(2.1) } }
	T.ok(R.ReachPlan(s) ~= nil, "the skip")
	T.eq(R.ReachSummary(s), "n=1 near=bloodseeker:1326:2.1:1.8:reach")
	s.chasers = { bloodseeker(3.1) }
	T.eq(R.ReachPlan(s), nil, "a second later the TP goes")
	T.eq(R.ReachSummary(s), "n=1 near=bloodseeker:1326:3.1:1.8:fog", "the fog window let him out")
	-- The other rules.
	s.chasers = { { name = "lion", dist = 2000, speed = 300, unseen = 2.5 } }
	T.eq(select(2, string.match(R.ReachSummary(s), "^(.*):(%a[%a-]*)$")), "lost", "out of sight and far")
	s = { chan = 3, hpShare = 0.5, hp = 500, chasers = { { name = "lion", dist = 400, speed = 300, hit = 60 } } }
	T.eq(select(2, string.match(R.ReachSummary(s), "^(.*):(%a[%a-]*)$")), "not-lethal", "his hit does not kill her")
	s = { chan = 3, hpShare = 0.1, hp = 50, chasers = { { name = "lion", dist = 3000, speed = 300, hit = 60 } } }
	T.eq(select(2, string.match(R.ReachSummary(s), "^(.*):(%a[%a-]*)$")), "slow", "he does not reach her in time")
	T.eq(R.ReachSummary({ chan = 3, chasers = {} }), "n=0")
	T.eq(R.ReachSummary(nil), "n=-")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "TpHoldRules.ReachSummary(reachInput)", 1, true) ~= nil, "printed on tp-after-skip")
	T.ok(string.find(src, "reachInput = input", 1, true) ~= nil, "the reach check's input is kept")
end)

T.test("retreat TP: tp-after-skip names a fogged chaser and the reason in English (games 319-320)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_hold_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	-- Games 319-320: `near=pid0` / `near=pid5` for an enemy the bot had only seen in the fog.
	T.eq(R.ChaserName("puck", "npc_dota_hero_techies", 5), "puck", "the cached name wins")
	T.eq(R.ChaserName(nil, "npc_dota_hero_techies", 5), "techies", "the picked hero, prefix cut")
	T.eq(R.ChaserName(nil, nil, 0), "pid0", "no pick read")
	T.eq(R.ChaserName(nil, "", 5), "pid5", "an empty pick")
	T.eq(R.ChaserName("", "npc_dota_hero_puck", 5), "puck", "an empty cached name")
	-- Every retreat reason has an English name.
	for reason in pairs(R.RETREAT_REASONS) do
		T.ok(R.ReasonWhy(reason) ~= "-", "named: " .. reason)
	end
	T.eq(R.ReasonWhy("撤退:2"), "juke")
	T.eq(R.ReasonWhy("other"), "-")
	T.eq(R.ReasonWhy(nil), "-")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(src, "TpHoldRules.ChaserName(known.name, okName and selected or nil, pid)", 1, true) ~= nil,
		"a fogged chaser is named"
	)
	T.ok(string.find(src, "TpHoldRules.ReasonWhy(castReason)", 1, true) ~= nil, "printed on tp-after-skip")
end)
