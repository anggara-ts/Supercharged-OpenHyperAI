-- bots/lib/systems/farm_rules.lua: the window-end walk home always names its goal (FarmRules.WindowEndHomeGoal: our
-- nearest standing tower when no wave or camp is found), and every stay answer that stops the walk is one list
-- (FarmRules.WindowEndWalkStops, logged as [SHy-FARM] window-end-walk-stop); #87, game 276 t=2827-2832.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_undying" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_rules")
end

T.test("window-end goal: no wave or camp found, the goal is our nearest tower (game 276 Undying t=2827)", function()
	local R = rules()
	-- t=2827 `window-end-goal kind=none ... cands=14 taken=2 miss=far nearest=8767 inRange=0`, deep in Radiant's base.
	local towerLoc = { x = 4100, y = -1200 }
	local goal = R.WindowEndHomeGoal(nil, { loc = towerLoc, tower = "badguys_tower2_mid" })
	T.eq(goal.kind, "home-tower", "kind")
	T.eq(goal.tower, "badguys_tower2_mid", "the tower named")
	T.eq(goal.loc, towerLoc, "walks to it")
	T.eq(goal.key, nil, "no key: holds no claim against an ally's goal")
	T.eq(goal.camp, nil, "no camp: the farm pick does not take it")
	T.eq(goal.home, true, "read again on the walk's later asks")
	local ancient = R.WindowEndHomeGoal(nil, { loc = { x = 5500, y = 5000 } })
	T.eq(ancient.kind, "home-ancient", "no tower left: our Ancient")
	T.eq(ancient.tower, nil, "no tower")
	T.eq(R.WindowEndHomeGoal(nil, nil).kind, "home-ancient", "no read")
end)

T.test("window-end goal: a wave or camp found keeps its kind and key", function()
	local R = rules()
	local camp = { cattr = {} }
	local best = { kind = "camp", key = "-2596,3850", loc = { x = -2596, y = 3850 }, camp = camp, dist = 4000 }
	local goal = R.WindowEndHomeGoal(best, { loc = { x = 1, y = 1 }, tower = "badguys_tower1_top" })
	T.eq(goal.kind, "camp", "kind")
	T.eq(goal.key, "-2596,3850", "key")
	T.eq(goal.camp, camp, "camp")
	T.eq(goal.tower, nil, "no tower")
	T.eq(goal.home, false, "not a home goal")
	-- The pick itself: a camp within range that no ally holds.
	local picked = R.WindowEndGoal({ best })
	T.eq(R.WindowEndHomeGoal(picked).kind, "camp", "from FarmRules.WindowEndGoal")
end)

T.test("window-end walk: the stay answers that stop it", function()
	local R = rules()
	for _, why in ipairs({ "fight-wins", "finishing", "allies", "join", "window", "strength-go", "outnumber" }) do
		T.ok(R.WindowEndWalkStops(why), why .. " stops the walk")
	end
	-- The walk's own answers and the inactive ones do not.
	for _, why in ipairs({ "deep-base", "enemy-half", "tower", "low-alone", "late", "our-half", "not-in", "no-end" }) do
		T.ok(not R.WindowEndWalkStops(why), why .. " does not")
	end
	T.ok(not R.WindowEndWalkStops(nil), "no answer")
end)

T.test("window-end walk: farm logs the stop and names the home goal", function()
	local source = T.read("bots/mode_farm_generic.lua")
	T.ok(
		string.find(source, "FarmRules.WindowEndWalkStops(windowEnd.why)", 1, true) ~= nil,
		"the stop list is the rule"
	)
	T.ok(string.find(source, "window-end-walk-stop why=%s walk=%s", 1, true) ~= nil, "the stop line")
	T.ok(string.find(source, "inRange=%d tower=%s", 1, true) ~= nil, "the goal line names the tower")
	T.ok(string.find(source, 'best.kind or "none"', 1, true) == nil, "no kind=none goal left")
end)
