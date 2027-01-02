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
	for _, why in ipairs({ "fight-wins", "finishing", "allies", "join", "window", "strength-go", "outnumber", "safe" }) do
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

-- Live game on 3f2b3ab t=2200 (#87): Bloodseeker (Dire) at Radiant's bottom barracks, pushing the bottom lane, took
-- `window-end-goal kind=home-tower at=2991,2550 dist=10922 tower=badguys_tower2_mid`, and the walk ran through Radiant's
-- base past their mid T3 and standing mid T2 (`tower-detour ... skip=no-path`). Tower spots: the goal points of that and
-- earlier logs with the 400 toward the fountain taken back off (mid T2 2704,2272; Radiant mid T3 -4640,-4144, mid T2
-- -3007,-2746); the bottom T3 and the top towers are approximate.
local TOP, MID, BOT = 1, 2, 3 -- LANE_TOP, LANE_MID, LANE_BOT
local BLOODSEEKER = { x = -4032, y = -5816 }
local DIRE_MID_T2 = { name = "badguys_tower2_mid", lane = MID, x = 2704, y = 2272 }
local DIRE_BOT_T3 = { name = "badguys_tower3_bot", lane = BOT, x = 6270, y = -1630 }
local DIRE_BOT_T2 = { name = "badguys_tower2_bot", lane = BOT, x = 6400, y = 384 }
local DIRE_TOP_T3 = { name = "badguys_tower3_top", lane = TOP, x = 3550, y = 5800 }
local RADIANT_STANDING = {
	{ lane = MID, tier = 3, x = -4640, y = -4144 },
	{ lane = MID, tier = 2, x = -3007, y = -2746 },
	{ lane = TOP, tier = 3, x = -6600, y = -3500 },
	{ lane = TOP, tier = 2, x = -6200, y = -900 },
	{ tier = 4, x = -5700, y = -4900 },
}

T.test(
	"window-end home: our tower on the push lane, not the nearest in a straight line (live 3f2b3ab t=2200)",
	function()
		local R = rules()
		local towers = { DIRE_MID_T2, DIRE_BOT_T3, DIRE_BOT_T2, DIRE_TOP_T3 }
		local home, pick = R.WindowEndHomeTower(BLOODSEEKER, BOT, towers, RADIANT_STANDING, R.HOME_TOWER_REACH, true)
		T.eq(home, DIRE_BOT_T3, "the bottom lane's nearest tower (mid T2 is nearer in a straight line)")
		T.eq(pick, "lane", "pick")
		T.eq(R.WindowEndHomeLaneTower(BLOODSEEKER, BOT, towers), DIRE_BOT_T3, "the lane step alone")
		T.eq(R.WindowEndHomeLaneTower(BLOODSEEKER, nil, towers), nil, "no push lane: no lane step")
		T.eq(R.HOME_TOWER_REACH, 900, "tower attack range 700 + 200")
	end
)

T.test("window-end home: from their base, not by a lane whose T3 stands (live 3f2b3ab t=2200)", function()
	local R = rules()
	-- No bottom tower of ours left: the straight segment to mid T2 misses their mid T3 (~1540) and mid T2 (~1180),
	-- so only the in-base exit rule keeps the walk off their mid.
	local towers = { DIRE_MID_T2, DIRE_TOP_T3 }
	T.ok(
		R.SegmentPointDistance(BLOODSEEKER.x, BLOODSEEKER.y, DIRE_MID_T2.x, DIRE_MID_T2.y, -4640, -4144) > 900,
		"T3 off"
	)
	local home, pick = R.WindowEndHomeTower(BLOODSEEKER, BOT, towers, RADIANT_STANDING, R.HOME_TOWER_REACH, true)
	T.eq(home, nil, "their mid and top T3 stand: no tower")
	T.eq(pick, "ancient", "our Ancient")
	-- Their mid T3 and T2 down: our mid T2 is the way out.
	local midT3Down = { RADIANT_STANDING[3], RADIANT_STANDING[4], RADIANT_STANDING[5] }
	home, pick = R.WindowEndHomeTower(BLOODSEEKER, BOT, towers, midT3Down, R.HOME_TOWER_REACH, true)
	T.eq(home, DIRE_MID_T2, "mid T2 once their mid T3 (and mid T2) are down")
	T.eq(pick, "clear", "pick")
end)

T.test("window-end home: outside their base, the nearest tower whose walk passes no enemy tower", function()
	local R = rules()
	local from = { x = -1000, y = -1000 }
	local blocked = { name = "near", lane = MID, x = 2000, y = 2000 }
	local clear = { name = "far", lane = TOP, x = -3000, y = 4000 }
	local enemy = { { lane = MID, tier = 2, x = 500, y = 600 } }
	local home, pick = R.WindowEndHomeTower(from, nil, { blocked, clear }, enemy, R.HOME_TOWER_REACH, false)
	T.eq(home, clear, "the nearer tower's walk passes their tower")
	T.eq(pick, "clear", "pick")
	home, pick = R.WindowEndHomeTower(from, nil, { blocked, clear }, {}, R.HOME_TOWER_REACH, false)
	T.eq(home, blocked, "no enemy tower: the nearest")
	T.eq(R.WindowEndHomeTower(from, nil, {}, enemy, R.HOME_TOWER_REACH, false), nil, "none of ours: Ancient")
end)

T.test("window-end home: farm walks to the push lane's tower and logs lane= pick=", function()
	local farm = T.read("bots/mode_farm_generic.lua")
	local push = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(push, "bot._pushThinkLane, bot._pushThinkAt = lane, DotaTime()", 1, true) ~= nil, "push stamps")
	T.ok(string.find(farm, "tower=%s lane=%s pick=%s", 1, true) ~= nil, "the goal line")
	T.ok(string.find(farm, "goal.loc = FarmMode.WindowEndHome()", 1, true) ~= nil, "the re-read")
	T.ok(string.find(farm, "bot._farmWithdrawTo = FarmMode.WindowEndHome()", 1, true) ~= nil, "at the goal")
	T.ok(string.find(farm, "homeLoc, homeTower = NearestOwnTower()", 1, true) == nil, "no straight-line pick left")
end)
