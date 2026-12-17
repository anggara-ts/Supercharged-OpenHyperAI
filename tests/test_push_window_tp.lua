-- bots/lib/systems/push_rules.lua: the window TP's landing by the lane path and its go / walk, and the barracks names
-- (live game 190, #12).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test("window tp: lane path cost counts the walk off the lane", function()
	local R = rules()
	T.eq(R.LanePathCost(0, 9000, 0), 9000, "a spot on the lane walks the lane only")
	T.eq(
		R.LanePathCost(2270, 6000, 0),
		2270 * R.OFF_LANE_FACTOR + 6000,
		"the walk to the lane costs more than its line"
	)
	T.eq(R.LanePathCost(nil, nil, nil), 0, "no read: 0")
end)

T.test("window tp: an outpost off the lane loses to a lane spot (live game 190, 58:50)", function()
	local R = rules()
	-- Game 190: from our base the window TP'd sniper, drow_ranger and skeleton_king to the south outpost at -3592,-171,
	-- about 2270 off the mid lane, for badguys_range_rax_mid, and they walked back to the lane. By the lane path the
	-- outpost is 2270 * 1.5 off the lane plus the lane from its point (illustrative: 6500); our base tower on the lane
	-- walks the whole lane (illustrative: 9000).
	local cands = {
		{ kind = "tower", cost = R.LanePathCost(0, 9000, 0) },
		{ kind = "outpost", cost = R.LanePathCost(2270, 6500, 0) },
		{ kind = "fountain", cost = R.LanePathCost(0, 10500, 0) },
	}
	local index, why = R.WindowTpLandingPick(cands)
	T.eq(index, 1, "the base tower on the lane")
	T.eq(why, "lane")
	-- An outpost far better than any lane spot still wins.
	local far = {
		{ kind = "tower", cost = 9000 },
		{ kind = "outpost", cost = 9000 - R.WINDOW_TP_OUTPOST_MARGIN - 1 },
	}
	local index2, why2 = R.WindowTpLandingPick(far)
	T.eq(index2, 2, "an outpost beyond the margin")
	T.eq(why2, "outpost")
	T.eq(R.WindowTpLandingPick({}), nil, "no candidate")
end)

T.test("window tp: TP only when it saves five seconds", function()
	local R = rules()
	-- From the fountain the landing at our base tower walks almost the same lane: the channel makes it slower.
	T.eq(R.WindowTpDecision(25, 24), "walk", "1 s saved: walk")
	T.eq(R.WindowTpDecision(25, 20), "faster", "5 s saved: TP")
	T.eq(R.WindowTpDecision(nil, 10), "walk", "unknown: walk")
end)

T.test("barracks names: the ranged barracks is range_rax (live game 190, 59:00)", function()
	local R = rules()
	T.ok(R.IsRangedBarracksName("npc_dota_badguys_range_rax_mid"), "the real unit name")
	T.ok(R.IsRangedBarracksName("npc_dota_goodguys_range_rax_bot"), "Radiant too")
	T.ok(not R.IsRangedBarracksName("npc_dota_badguys_melee_rax_mid"), "melee is not ranged")
	T.ok(not R.IsRangedBarracksName("npc_dota_badguys_tower4"), "a T4 is not a barracks")
	T.ok(R.IsMeleeBarracksName("npc_dota_badguys_melee_rax_mid"), "melee barracks")
	T.ok(not R.IsRangedBarracksName(nil), "nil")
	-- push.lua no longer matches the word "ranged" for a barracks (it never matched the real name: a ranged barracks
	-- cost the default 2, above a T4's 1.8, so Sniper and Drow Ranger hit badguys_tower4 while it stood).
	local src = T.read("bots/lib/systems/push.lua")
	T.ok(not src:find('GetUnitName(), "ranged")', 1, true), 'no "ranged" name match left in push.lua')
	T.ok(src:find("PushRules.IsRangedBarracksName", 1, true) ~= nil, "push.lua uses the shared name rule")
	T.ok(src:find("base-target-pick target=%s why=%s", 1, true) ~= nil, "the pick is logged")
	T.ok(src:find("window-tp pick=%s why=%s walkSecs=%.0f tpSecs=%.0f", 1, true) ~= nil, "the window TP is logged")
end)
