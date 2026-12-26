-- bots/lib/systems/team_group_rules.lua: a team that does not walk into a grouped enemy one bot at a time (#303).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/team_group_rules")
end

T.test("present: a human counts only within the radius, a bot within the radius asked about", function()
	local R = rules()
	T.eq(R.IsPresent(true, 1000), true, "human at 1000")
	T.eq(R.IsPresent(true, 1600), true, "human at the radius")
	T.eq(R.IsPresent(true, 3000), false, "human at 3000")
	-- The defend desire asks about 2500: a bot there counts, a human there does not.
	T.eq(R.IsPresent(false, 2400, 2500), true, "bot at 2400 of 2500")
	T.eq(R.IsPresent(true, 2400, 2500), false, "human at 2400 of 2500")
	T.eq(R.IsPresent(false, nil), false, "no distance")
end)

T.test("present: a human far away is counted out, and counted as far", function()
	local R = rules()
	local present, near, far = R.Count({
		{ human = false, dist = 500 },
		{ human = false, dist = 2200 },
		{ human = true, dist = 2800 },
		{ human = false, dist = 900 },
	}, 2500)
	T.eq(present, 3, "three present")
	T.eq(near, 0, "no human near")
	T.eq(far, 1, "one human far")
	present, near, far = R.Count({ { human = true, dist = 800 }, { human = false, dist = 100 } }, 1600)
	T.eq(present, 2, "both present")
	T.eq(near, 1, "the human is near")
	T.eq(far, 0, "none far")
end)

T.test("followers needed: enemies minus one, at least two, one less once committed", function()
	local R = rules()
	T.eq(R.FollowersNeeded(5), 4, "5 enemies")
	T.eq(R.FollowersNeeded(4), 3, "4 enemies")
	T.eq(R.FollowersNeeded(3), 2, "3 enemies")
	T.eq(R.FollowersNeeded(2), 2, "never under the minimum")
	T.eq(R.FollowersNeeded(5, true), 3, "committed")
	T.eq(R.FollowersNeeded(3, true), 2, "committed, at the minimum")
end)

local function decide(R, over)
	local s = { enemies = 5, present = 2, grouped = 1, towerHp = 0.9, stronger = false, committed = false }
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return R.LaneDecision(s)
end

T.test("lane decision: under three enemy heroes the old lane rules decide", function()
	local R = rules()
	local action, why = decide(R, { enemies = 2 })
	T.eq(action, nil, "no group rule")
	T.eq(why, "small")
	action = decide(R, { enemies = 1, present = 1 })
	T.eq(action, nil, "one enemy")
end)

T.test("lane decision: game 087 shape, 5 enemies and two of ours at the tower: hold", function()
	local R = rules()
	local action, why, need = decide(R, { enemies = 5, present = 2, grouped = 1 })
	T.eq(action, "hold", "hold")
	T.eq(why, "far-hold", "five enemies and too few of us: the far hold")
	T.eq(need, 4, "needs four to follow")
	action, why = decide(R, { enemies = 3, present = 1, grouped = 1 })
	T.eq(action, "hold", "hold against three")
	T.eq(why, "outnumbered", "three enemies: the near hold")
	-- Five of ours at the tower but spread: wait for them to group.
	action, why = decide(R, { enemies = 5, present = 5, grouped = 2 })
	T.eq(action, "hold", "hold while spread")
	T.eq(why, "waiting-for-group")
end)

T.test("lane decision: initiate with allies grouped that can follow up", function()
	local R = rules()
	local action, why = decide(R, { enemies = 5, present = 4, grouped = 4 })
	T.eq(action, "initiate", "four grouped against five")
	T.eq(why, "allies-grouped")
	action = decide(R, { enemies = 5, present = 4, grouped = 3 })
	T.eq(action, "hold", "three grouped against five is one short")
	action = decide(R, { enemies = 3, present = 2, grouped = 2 })
	T.eq(action, "initiate", "two grouped against three")
end)

T.test("lane decision: a tower about to fall, a fight that reads as ours, a human's order: go in", function()
	local R = rules()
	local action, why = decide(R, { enemies = 3, towerHp = 0.3, grouped = 2 })
	T.eq(action, "initiate", "tower under 35%, two grouped")
	T.eq(why, "tower-falling")
	action = decide(R, { towerHp = 0.5 })
	T.eq(action, "hold", "tower at 50% holds")
	action, why = decide(R, { stronger = true, grouped = 4 })
	T.eq(action, "initiate", "stronger with four grouped against five")
	T.eq(why, "stronger")
	action, why = decide(R, { order = true })
	T.eq(action, "initiate", "order")
	T.eq(why, "order")
	-- An order does not change the small-fight rules: the old code decides.
	action = decide(R, { enemies = 2, order = true })
	T.eq(action, nil, "order against two")
end)

T.test("lane decision: a fight that started stays started with one ally fewer", function()
	local R = rules()
	local action = decide(R, { enemies = 5, present = 3, grouped = 3, committed = false })
	T.eq(action, "hold", "not committed: three of five holds")
	action = decide(R, { enemies = 5, present = 3, grouped = 3, committed = true })
	T.eq(action, "initiate", "committed: three of five stays in")
end)

T.test("chip: the nearest enemy within reach, never one out of reach", function()
	local R = rules()
	T.eq(R.ChipReach(600), 700, "a 600 range reaches the minimum")
	T.eq(R.ChipReach(150), 700, "melee holds at the minimum")
	T.eq(R.ChipReach(800), 900, "an 800 range adds the buffer")
	local near = { unit = "a", dist = 650 }
	local far = { unit = "b", dist = 720 }
	T.eq(R.ChipTarget({ far, near }, 700), near, "the nearest within reach")
	T.eq(R.ChipTarget({ far }, 700), nil, "none within reach: no move to reach one")
	T.eq(R.ChipTarget({}, 700), nil, "empty")
	T.eq(R.ChipTarget(nil, 700), nil, "nil list")
end)

T.test("pressed: an enemy under the danger radius means step back", function()
	local R = rules()
	T.eq(R.IsPressed(500), true, "500")
	T.eq(R.IsPressed(600), false, "at the radius")
	T.eq(R.IsPressed(nil), false, "no enemy")
end)

T.test("push lane cost: a human core weighs the same as a bot core; a support still weighs 1.5", function()
	local R = rules()
	T.eq(R.LaneCostWeight(true), 1, "core, human or bot")
	T.eq(R.LaneCostWeight(false), 1.5, "support")
end)

T.test("cohesion boosts: any team with a bot, a human on either team or not", function()
	local R = rules()
	T.eq(R.CohesionBoosts(5), true, "five bots")
	T.eq(R.CohesionBoosts(4), true, "four bots and a human")
	T.eq(R.CohesionBoosts(0), false, "no bot")
	T.eq(R.CohesionBoosts(nil), false, "unknown")
end)

T.test("log: one structured line, repeated at most every few seconds while the reason holds", function()
	local R = rules()
	local line = R.Format(1234.4, "lion", "hold", {
		{ "lane", "mid" },
		{ "enemies", 5 },
		{ "tower_hp", 0.456 },
		{ "why", "outnumbered" },
	})
	T.eq(line, "[SHy-DEFEND] t=1234 lion lane-hold lane=mid enemies=5 tower_hp=0.46 why=outnumbered")
	local state = {}
	T.eq(R.ShouldLog(state, "outnumbered", 100), true, "first")
	T.eq(R.ShouldLog(state, "outnumbered", 102), false, "same reason, 2s later")
	T.eq(R.ShouldLog(state, "waiting-for-group", 102), true, "the reason changed")
	T.eq(R.ShouldLog(state, "waiting-for-group", 108), true, "5s later")
end)

T.test("registered on Fu, and the ability script is untouched", function()
	local fu = T.read("bots/lib/func_utils.lua")
	T.ok(string.find(fu, "Fu.TeamGroup = require", 1, true) ~= nil, "Fu.TeamGroup")
	local ability = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(ability, "team_group_rules", 1, true) == nil, "ability script untouched")
end)

T.test("stronger: needs as many grouped allies as an even initiate, never one or two against four or five", function()
	local R = rules()
	T.eq(R.StrongerNeeded(5), 4, "five enemies: as many as an even initiate (game 120)")
	T.eq(R.StrongerNeeded(4), 3, "four enemies: the big-push floor (games 114-115)")
	T.eq(R.StrongerNeeded(3), 2, "three enemies: at least two")
	-- Live game 56070de, 20:00: Dark Willow alone (present=1 grouped=1) against five, stronger=true.
	local action, why = decide(R, { enemies = 5, present = 1, grouped = 1, stronger = true })
	T.eq(action, "hold", "alone against five holds")
	T.eq(why, "far-hold")
	action = decide(R, { enemies = 5, present = 2, grouped = 2, stronger = true })
	T.eq(action, "hold", "two against five holds")
	-- 19:54: Sniper alone against three (enemies=3 present=0 grouped=1), stronger=true.
	action, why = decide(R, { enemies = 3, present = 0, grouped = 1, stronger = true })
	T.eq(action, "hold", "alone against three holds")
	T.eq(why, "outnumbered")
	action, why = decide(R, { enemies = 3, present = 2, grouped = 2, stronger = true })
	T.eq(action, "initiate", "two against three on stronger")
	T.eq(why, "stronger", "stronger is asked before allies-grouped")
	action, why = decide(R, { enemies = 4, present = 3, grouped = 3, stronger = true })
	T.eq(action, "initiate", "three against four on stronger")
	T.eq(why, "stronger")
	-- Committed lowers the even need, not the stronger need: two against five stays out, three against five is the
	-- kept fight (allies-grouped, #165).
	action = decide(R, { enemies = 5, present = 2, grouped = 2, stronger = true, committed = true })
	T.eq(action, "hold", "committed, two against five")
	action, why = decide(R, { enemies = 5, present = 3, grouped = 3, stronger = true, committed = true })
	T.eq(action, "initiate", "committed, three against five")
	T.eq(why, "allies-grouped", "the kept fight, not the stronger read")
end)

T.test("stronger: three grouped against five hold on a stronger read (#303, game 120 t=1902)", function()
	local R = rules()
	-- Dire top T2: KotL enemies=5 present=4 grouped=3 need=4 why=stronger, Huskar present=5 grouped=3; KotL, Dazzle and
	-- Templar Assassin died at t=1907, Huskar at t=1912.
	local action, why, need, floor = decide(R, { enemies = 5, present = 4, grouped = 3, stronger = true })
	T.eq(action, "hold", "KotL: three grouped against five holds")
	T.eq(why, "waiting-for-group", "enough of us at the tower, not grouped")
	T.eq(need, 4)
	T.eq(floor, "stronger-short", "only the game 120 stronger need made the hold")
	action, why, need, floor = decide(R, { enemies = 5, present = 5, grouped = 3, stronger = true })
	T.eq(action, "hold", "Huskar: three grouped against five holds")
	T.eq(floor, "stronger-short")
	-- Four grouped against five still go in on stronger; three or four enemies keep their needs.
	action, why = decide(R, { enemies = 5, present = 4, grouped = 4, stronger = true })
	T.eq(why, "stronger", "four grouped against five")
	action, why = decide(R, { enemies = 4, present = 4, grouped = 3, stronger = true })
	T.eq(why, "stronger", "three grouped against four (Dazzle t=1900)")
	action, why = decide(R, { enemies = 3, present = 2, grouped = 2, stronger = true })
	T.eq(why, "stronger", "two grouped against three")
	-- short= on the initiate line: grouped allies missing to the uncommitted need.
	T.eq(R.Short(5, 3), 1, "three against five is one short")
	T.eq(R.Short(5, 4), 0)
	T.eq(R.Short(4, 3), 0)
	T.eq(R.Short(3, 2), 0)
	T.eq(R.Short(5, 5), -1)
end)

T.test("initiate read: the log fields say what made the read (#303, game 120)", function()
	local R = rules()
	local fields = R.AppendInitiateRead(
		{ { "why", "stronger" } },
		5,
		3,
		"count",
		false,
		{ allyRaw = 812.4, enemyRaw = 901.6, allies = 4, enemies = 5, radius = 2500 }
	)
	local line = R.Format(1902, "keeper_of_the_light", "initiate", fields)
	T.ok(string.find(line, "short=1", 1, true) ~= nil, line)
	T.ok(string.find(line, "stronger_src=count", 1, true) ~= nil, line)
	T.ok(string.find(line, "power=no", 1, true) ~= nil, line)
	T.ok(string.find(line, "allyRaw=812 enemyRaw=902", 1, true) ~= nil, line)
	T.ok(string.find(line, "raw_allies=4 raw_enemies=5 raw_r=2500", 1, true) ~= nil, line)
	T.ok(string.find(line, "nwLead=", 1, true) ~= nil, line)
	-- No read yet: dashes, no error.
	line = R.Format(1, "lion", "initiate", R.AppendInitiateRead({}, 3, 2, nil, nil, nil))
	T.ok(string.find(line, "stronger_src=no power=no allyRaw=- enemyRaw=-", 1, true) ~= nil, line)
end)

T.test("far hold: 4+ enemies and too few of us there wait 1500 back; otherwise 700", function()
	local R = rules()
	local action, why = decide(R, { enemies = 4, present = 2, grouped = 1 })
	T.eq(action, "hold")
	T.eq(why, "far-hold", "four enemies, two of three needed")
	action, why = decide(R, { enemies = 4, present = 3, grouped = 2 })
	T.eq(action, "hold")
	T.eq(why, "waiting-for-group", "enough of us there, spread: the near hold")
	action, why = decide(R, { enemies = 3, present = 1, grouped = 1 })
	T.eq(why, "outnumbered", "three enemies: the near hold")
	T.eq(R.HoldBehind("far-hold"), 1500, "far hold distance")
	T.eq(R.HoldBehind("outnumbered"), 700, "near hold distance")
	T.eq(R.HoldBehind("waiting-for-group"), 700, "waiting distance")
	T.ok(R.FAR_HOLD_BEHIND > R.HOLD_BEHIND, "the far hold is further back")
end)

T.test(
	"chip act: right-click only from behind the tower at the hold point with the target in range, never a chase",
	function()
		local R = rules()
		T.eq(R.IsBehind(5000, 5600), true, "closer to the fountain than the tower")
		T.eq(R.IsBehind(5800, 5600), false, "in front of the tower")
		T.eq(R.IsBehind(nil, 5600), false, "unknown")
		-- Live game 56070de, 19:59: Sniper in front of the mid T2, Zeus at 765 with a 710 range: walk back, no attack.
		local act, why = R.ChipAct({ behind = false, toHold = 1414, targetDist = 765, attackRange = 710 })
		T.eq(act, "back", "in front walks back")
		T.eq(why, "front")
		act = R.ChipAct({ behind = false, toHold = 0, targetDist = 300, attackRange = 710 })
		T.eq(act, "back", "in front walks back even with the target in range")
		act, why = R.ChipAct({ behind = true, toHold = 500, targetDist = 600, attackRange = 710 })
		T.eq(act, "back", "off the hold point walks back")
		T.eq(why, "off-hold")
		act, why = R.ChipAct({ behind = true, toHold = 100, targetDist = 700, attackRange = 710 })
		T.eq(act, "attack", "behind, at the hold point, in range")
		T.eq(why, "in-range")
		act, why = R.ChipAct({ behind = true, toHold = 100, targetDist = 765, attackRange = 710 })
		T.eq(act, "hold", "out of attack range: stand, the spell rules cast")
		T.eq(why, "out-of-range")
	end
)

-- The enemy group at a tower at (0, 0), our fountain far along +x: the hold point is on +x, the enemy side on -x.
local routeEnemies = { { x = 0, y = 0 }, { x = 150, y = 120 }, { x = -120, y = -80 } }
local routeCenter = { x = 10, y = 13 }
local routeFountain = { x = 10000, y = 0 }

T.test("walk route: from behind the tower straight to the hold point", function()
	local R = rules()
	local route, waypoint, blockedBy = R.WalkRoute(
		{ x = 3000, y = 0 },
		{ x = 1500, y = 0 },
		routeEnemies,
		routeCenter,
		routeFountain
	)
	T.eq(route, "direct", "from the fountain side, far hold")
	T.eq(waypoint, nil, "no waypoint")
	T.eq(blockedBy, 0, "nothing on the way")
	route = R.WalkRoute({ x = 2500, y = 300 }, { x = 700, y = 0 }, routeEnemies, routeCenter, routeFountain)
	T.eq(route, "direct", "from the fountain side, near hold: the heroes at the tower do not block the end point")
end)

T.test("walk route: from the enemy side round the group, never through it", function()
	local R = rules()
	-- Live game 56070de: Sniper / Dark Willow at 19:5x and the Dire five at 25:2x came in on the enemy side.
	local route, waypoint, blockedBy, angle = R.WalkRoute(
		{ x = -3000, y = 0 },
		{ x = 1500, y = 0 },
		routeEnemies,
		routeCenter,
		routeFountain
	)
	T.eq(route, "behind", "the straight walk passes the group")
	T.eq(blockedBy, 3, "all three on the straight walk")
	T.eq(angle, 90, "first to the side of the group")
	T.ok(math.abs(waypoint.y) > 1600 and math.abs(waypoint.x) < 100, "a flank point")
	T.eq(R.WalkBlockers({ x = -3000, y = 0 }, waypoint, routeEnemies), 0, "the walk to the waypoint is clear")
	-- From the flank, the next waypoint is nearer our side; from there the hold point is straight.
	local flankRoute, nextWaypoint, _, nextAngle = R.WalkRoute(
		{ x = 0, y = 1700 },
		{ x = 1500, y = 0 },
		routeEnemies,
		routeCenter,
		routeFountain
	)
	T.eq(flankRoute, "behind", "from the flank, still round")
	T.eq(nextAngle, 45, "the waypoint toward our side")
	T.ok(nextWaypoint.x > 1000 and nextWaypoint.y > 1000, "on the same side")
	route = R.WalkRoute(nextWaypoint, { x = 1500, y = 0 }, routeEnemies, routeCenter, routeFountain)
	T.eq(route, "direct", "from there straight to the hold point")
	-- The near hold point too: from the enemy side, round.
	route = R.WalkRoute({ x = -3000, y = 0 }, { x = 700, y = 0 }, routeEnemies, routeCenter, routeFountain)
	T.eq(route, "behind", "near hold from the enemy side")
end)

T.test("walk route: inside the group with no clear way, keep off it", function()
	local R = rules()
	local route, waypoint = R.WalkRoute(
		{ x = -500, y = 0 },
		{ x = 1500, y = 0 },
		routeEnemies,
		routeCenter,
		routeFountain
	)
	T.eq(route, "stand-off", "no clear way")
	T.near(
		math.sqrt((waypoint.x - routeCenter.x) ^ 2 + (waypoint.y - routeCenter.y) ^ 2),
		R.ROUTE_SIDE,
		1,
		"out to the side distance"
	)
	T.ok(waypoint.x < -1000, "on its own side")
end)

T.test("front of the tower: by more than the margin, from our fountain", function()
	local R = rules()
	T.eq(R.IsInFront(6100, 5600), true, "500 further than the tower")
	T.eq(R.IsInFront(5900, 5600), false, "within the margin")
	T.eq(R.IsInFront(5000, 5600), false, "behind")
	T.eq(R.IsInFront(nil, 5600), false, "unknown")
end)

T.test("big push: two grouped never go in against four, on stronger or committed (games 114-115)", function()
	local R = rules()
	T.eq(R.GroupedFloor(3), 2, "three enemies: the minimum")
	T.eq(R.GroupedFloor(4), 3, "four enemies")
	T.eq(R.GroupedFloor(5), 3, "five enemies")
	T.eq(R.FollowersNeeded(4, true), 3, "committed against four")
	T.eq(R.FollowersNeeded(5, true), 3, "committed against five keeps the #165 slack")
	-- Game 115 t=1711 riki: enemies=4 present=2 grouped=2, stronger -> initiate, dead at t=1718.
	local action, why, need, floor = decide(R, { enemies = 4, present = 2, grouped = 2, stronger = true })
	T.eq(action, "hold", "two against four on stronger holds")
	T.eq(why, "far-hold", "too few of us there: the far hold")
	T.eq(need, 3)
	T.eq(floor, "stronger", "the floor made the hold")
	-- t=1712 / t=1717: the same with the fight kept (committed), allies-grouped need=2 before.
	action, why, need, floor = decide(R, { enemies = 4, present = 2, grouped = 2, committed = true })
	T.eq(action, "hold", "two against four, committed, holds")
	T.eq(floor, "committed")
	-- Game 115 t=1298: a five-man walk-in, present=0 grouped=4: goes in (the floor reads grouped, not present).
	action, why = decide(R, { enemies = 4, present = 0, grouped = 4, stronger = true })
	T.eq(action, "initiate", "four grouped walking in")
	-- Three against five: a stronger read holds (game 120), a kept fight (committed) goes in.
	action = decide(R, { enemies = 5, present = 3, grouped = 3, stronger = true })
	T.eq(action, "hold", "three against five on stronger holds (game 120)")
	action = decide(R, { enemies = 5, present = 3, grouped = 3, committed = true })
	T.eq(action, "initiate", "three against five committed")
	-- The tower-falling rule is not floored for two grouped (48 such initiates two short in games 114-115, no death).
	action, why = decide(R, { enemies = 3, present = 2, grouped = 2, towerHp = 0.3 })
	T.eq(action, "initiate", "two grouped at a falling tower against three")
	T.eq(why, "tower-falling")
	-- No floor on a hold the old rules held too.
	action, why, need, floor = decide(R, { enemies = 4, present = 1, grouped = 1, stronger = true })
	T.eq(action, "hold")
	T.eq(floor, nil, "alone against four held before too")
	action, why, need, floor = decide(R, { enemies = 3, present = 1, grouped = 1, stronger = true })
	T.eq(floor, nil, "three enemies: no floor")
end)

T.test("tower falling: a bot alone holds against four or more (#303, game 121)", function()
	local R = rules()
	T.eq(R.TOWER_FALLING_MIN_GROUPED, 2)
	-- Game 121 t=1103 Dark Willow enemies=6 grouped=1; t=1228 / t=1233 Dazzle enemies=5 / 4 grouped=1 (dead t=1243).
	for _, enemies in ipairs({ 4, 5, 6 }) do
		local action, why, need, floor = decide(R, { enemies = enemies, present = 1, grouped = 1, towerHp = 0.3 })
		T.eq(action, "hold", "alone against " .. enemies .. " at a falling tower")
		T.eq(why, "far-hold", "too few of us there: the far hold")
		T.eq(need, R.FollowersNeeded(enemies, false))
		T.eq(floor, "tower-falling", "the lane-hold line names the floor")
	end
	-- Alone with others at the tower but not grouped: holds too (waiting for the group), still floored.
	local action, why, _, floor = decide(R, { enemies = 4, present = 3, grouped = 1, towerHp = 0.2 })
	T.eq(action, "hold")
	T.eq(why, "waiting-for-group")
	T.eq(floor, "tower-falling")
	-- A stronger read or a kept fight does not send a lone bot in either.
	action, _, _, floor = decide(R, { enemies = 4, present = 1, grouped = 1, towerHp = 0.3, stronger = true })
	T.eq(action, "hold", "stronger, alone")
	T.eq(floor, "tower-falling")
	action = decide(R, { enemies = 4, present = 1, grouped = 1, towerHp = 0.3, committed = true })
	T.eq(action, "hold", "committed, alone")
	-- Unchanged: alone against three still goes in, so does a human's order, and a tower above 35% has no floor.
	action, why = decide(R, { enemies = 3, present = 1, grouped = 1, towerHp = 0.3 })
	T.eq(action, "initiate", "alone against three")
	T.eq(why, "tower-falling")
	action, why = decide(R, { enemies = 5, present = 1, grouped = 1, towerHp = 0.3, order = true })
	T.eq(why, "order")
	action, _, _, floor = decide(R, { enemies = 4, present = 1, grouped = 1, towerHp = 0.5 })
	T.eq(action, "hold")
	T.eq(floor, nil, "tower not falling: no floor")
	-- Five grouped walk in at a falling tower: goes in (grouped to the need; since game 133 not on the tower rule).
	action, why = decide(R, { enemies = 5, present = 0, grouped = 5, towerHp = 0.3 })
	T.eq(action, "initiate")
	T.eq(why, "allies-grouped")
end)

T.test("tower falling: two or three grouped against five hold, not stronger (#303, game 133)", function()
	local R = rules()
	-- Game 133 t=1785: enemies=5 present=3 grouped=2 need=4 went in on tower-falling; 8 deaths followed.
	local action, why, need, floor = decide(R, { enemies = 5, present = 3, grouped = 2, towerHp = 0.3 })
	T.eq(action, "hold")
	T.eq(why, "tower-falling-outnumbered")
	T.eq(need, 4)
	T.eq(floor, "tower-falling")
	T.eq(R.HoldBehind(why), R.FAR_HOLD_BEHIND, "waits out of the tower's reach")
	action, why = decide(R, { enemies = 4, present = 2, grouped = 2, towerHp = 0.3 })
	T.eq(why, "tower-falling-outnumbered", "two grouped against four")
	-- Grouped to the need, or stronger with enough grouped: still goes in.
	action, why = decide(R, { enemies = 5, present = 4, grouped = 4, towerHp = 0.3 })
	T.eq(action, "initiate")
	T.eq(why, "allies-grouped")
	action, why = decide(R, { enemies = 5, present = 4, grouped = 4, towerHp = 0.3, stronger = true })
	T.eq(why, "stronger")
end)

T.test("fog: a lone bot counts the enemies that could reach the tower (games 114-115)", function()
	local R = rules()
	T.eq(R.Lone(0, 1), true, "nobody else at the tower, nobody grouped")
	T.eq(R.Lone(1, 1), false, "another of ours at the tower")
	-- Game 115 t=1298: a group walking in reads present=0 grouped=4: not alone.
	T.eq(R.Lone(0, 4), false, "a group walking in")
	T.eq(R.Lone(0, nil), true, "no grouped count: the bot alone")
	T.eq(R.LaneEnemies(2, 4), 4, "two in sight, four could be there")
	T.eq(R.LaneEnemies(3, 1), 3, "the heroes in sight when more")
	T.eq(R.LaneEnemies(1, nil), 1, "no fog count")
	T.ok(R.FOG_COUNT_SEEN <= R.FOG_SEEN, "the count that turns a fight into a hold has the shorter bound")
	-- Alone with two in sight and four in the fog: the far hold, not the old two-hero rules.
	local action, why = decide(R, { enemies = R.LaneEnemies(2, 4), present = 1, grouped = 1 })
	T.eq(action, "hold")
	T.eq(why, "far-hold")
	-- Game 114 t=1509-1513: Spirit Breaker alone, no hero in sight, danger=3 missing=0 at the wave: the guard is on.
	T.eq(R.FogGuard(true, 3), true, "alone, three could come")
	T.eq(R.FogGuard(true, 2), false, "two could come")
	T.eq(R.FogGuard(false, 5), false, "not alone")
	-- Creeps: at most FOG_CREEP_FRONT in front of the tower (distances to our fountain).
	T.eq(R.FogCreepOk(5000, 5100), true, "behind the tower")
	T.eq(R.FogCreepOk(5100 + R.FOG_CREEP_FRONT, 5100), true, "at the tower's front")
	T.eq(R.FogCreepOk(5100 + R.FOG_CREEP_FRONT + 1, 5100), false, "further in front")
	T.eq(R.FogCreepOk(nil, 5100), false, "unknown")
end)

T.test("defend.lua uses the fog guard and logs it", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(string.find(src, "Fu.TeamGroup.Lone(othersPresent, grouped)", 1, true) ~= nil, "lone check")
	T.ok(string.find(src, "Fu.TeamGroup.FogGuard(lone, fog)", 1, true) ~= nil, "fog guard in the creep step")
	T.ok(string.find(src, 'TeamGroup.Log(bot, "fog", act', 1, true) ~= nil, "lane-fog log")
	T.ok(
		string.find(src, "Fu.TeamGroup.LaneEnemies(#enemies, fog, forecast)", 1, true) ~= nil,
		"fog and forecast count"
	)
	-- Game 122: the fog count is read for every bot at the tower, not only a lone one.
	T.ok(
		string.find(src, "local fog, forecast = LaneFogCount(defendLocation, Fu.TeamGroup.FOG_COUNT_SEEN)", 1, true)
			~= nil,
		"fog count read"
	)
	T.ok(
		string.find(src, "lone and LaneFogCount(defendLocation, Fu.TeamGroup.FOG_COUNT_SEEN)", 1, true) == nil,
		"fog count for every bot, not only a lone one"
	)
	T.ok(string.find(src, "Fu.TeamGroup.LaneStronger({", 1, true) ~= nil, "stronger read from the tower count")
	T.ok(string.find(src, '{ "src", Fu.TeamGroup.LaneSrc(#enemies, fog, forecast) }', 1, true) ~= nil, "src= logged")
end)

-- Game 122 t=1897, Dire top T2: five Radiant heroes killed Dazzle there at t=1893 (death enemies=5); three were in sight
-- when Huskar, Keeper of the Light and Templar Assassin got there (present=3 grouped=3 tower_hp=0.56) and went in on
-- "stronger" (stronger_src=count power=yes enemyRaw=0 raw_enemies=0). (Two of the five had teleported home by then; the
-- danger map still had them at the tower, seen 4s before, which is what the count reads.)
T.test("lane: a group counts the enemies seen at the tower in the fog too (#303, game 122 t=1897)", function()
	local R = rules()
	local read = { allyRaw = 695, enemyRaw = 0, allies = 3, enemies = 0, radius = 1600 }
	-- The old inputs: three in sight, 3 present against 3 read as even, and the group went in.
	local stronger, src, power = R.LaneStronger({ present = 3, enemies = 3, power = true, read = read })
	T.eq(stronger, true)
	T.eq(src, "count")
	local action, why = decide(R, { enemies = 3, present = 3, grouped = 3, towerHp = 0.56, stronger = stronger })
	T.eq(action, "initiate", "the visible count alone goes in")
	T.eq(why, "stronger")
	-- Now: five seen there in the last FOG_COUNT_SEEN seconds, for every group (not only a lone bot).
	local enemies = R.LaneEnemies(3, 5)
	T.eq(enemies, 5)
	stronger, src, power = R.LaneStronger({ present = 3, enemies = enemies, power = true, read = read })
	T.eq(stronger, false, "3 present against 5, and a power read that saw no enemy")
	T.eq(src, "power-blind")
	T.eq(power, "blind")
	action, why = decide(R, { enemies = enemies, present = 3, grouped = 3, towerHp = 0.56, stronger = stronger })
	T.eq(action, "hold", "three hold against five")
	T.eq(why, "far-hold")
	-- The line prints the power read as used.
	local line = R.Format(1897, "huskar", "initiate", R.AppendInitiateRead({}, 5, 3, src, power, read))
	T.ok(string.find(line, "stronger_src=power-blind power=blind allyRaw=695 enemyRaw=0", 1, true) ~= nil, line)
end)

T.test("lane: a power read counts only when it saw the enemies at the tower (#303, game 122)", function()
	local R = rules()
	local seen = { allyRaw = 900, enemyRaw = 600, allies = 3, enemies = 2 }
	local stronger, src, power = R.LaneStronger({ present = 1, enemies = 2, power = true, read = seen })
	T.eq(stronger, true)
	T.eq(src, "power")
	T.eq(power, "yes")
	stronger, src, power =
		R.LaneStronger({ present = 1, enemies = 2, power = true, read = { enemyRaw = 0, enemies = 0 } })
	T.eq(stronger, false, "a read that saw nobody")
	T.eq(src, "power-blind")
	T.eq(power, "blind")
	stronger, src = R.LaneStronger({ present = 1, enemies = 2, power = true, read = nil })
	T.eq(stronger, false, "no read at all")
	T.eq(src, "power-blind")
	stronger, src, power = R.LaneStronger({ present = 1, enemies = 2, power = false, read = seen })
	T.eq(stronger, false)
	T.eq(src, "no")
	T.eq(power, "no")
	-- The head count and a low Ancient still read as ours.
	T.eq(select(2, R.LaneStronger({ present = 2, enemies = 2, power = false })), "count")
	T.eq(select(2, R.LaneStronger({ present = 1, enemies = 3, ancientLow = true, power = true })), "ancient")
	-- No enemy at the tower: the power read stands as it is.
	T.eq(select(3, R.LaneStronger({ present = 0, enemies = 0, power = true, read = {} })), "yes")
	-- An initiate line given a bool still prints yes / no.
	local line = R.Format(1, "lion", "initiate", R.AppendInitiateRead({}, 3, 2, "count", true, seen))
	T.ok(string.find(line, "power=yes", 1, true) ~= nil, line)
end)

-- Live game 138 (build 64496b0) t=846, Dire mid T1 (tower_hp=0.71): Huskar, Templar Assassin and Dazzle fought four
-- Radiant heroes in the river in front of the tower; Bex held 700 behind it with `lane-hold enemies=4 present=3
-- grouped=2 need=3 why=waiting-for-group` (maintainer: "min 14 bex standing behind mid t1 when her allies in team
-- fight"). Dazzle died at t=850.
T.test(
	"join fight: enough of us at the tower and allies already fighting there: go in (#303, live game 138)",
	function()
		local R = rules()
		local bex = { enemies = 4, present = 3, grouped = 2, towerHp = 0.71 }
		local action, why, need = decide(R, { enemies = 4, present = 3, grouped = 2, towerHp = 0.71, engaged = 2 })
		T.eq(action, "initiate", "two allies in the fight: go in")
		T.eq(why, "join-fight")
		T.eq(need, 3, "the need is unchanged")
		action, why = decide(R, { enemies = 4, present = 3, grouped = 2, towerHp = 0.71, engaged = 0 })
		T.eq(action, "hold", "nobody engaged yet: wait")
		T.eq(why, "waiting-for-group")
		action, why = decide(R, bex)
		T.eq(why, "waiting-for-group", "no engaged count given: as before")
		-- Templar Assassin at t=847, alone (grouped=1) with the others at the tower fighting: since game 212 a bot alone
		-- does not join against four (JOIN_MIN_GROUPED).
		local _, floor
		action, why, _, floor = decide(R, { enemies = 4, present = 3, grouped = 1, towerHp = 0.71, engaged = 1 })
		T.eq(action, "hold", "alone against four: holds (game 212)")
		T.eq(why, "waiting-for-group")
		T.eq(floor, "join-alone")
		-- Against three a bot alone still joins (game 212 t=1089 Bloodseeker, t=2379 Huskar).
		action, why = decide(R, { enemies = 3, present = 2, grouped = 1, towerHp = 0.61, engaged = 1 })
		T.eq(action, "initiate", "one ally in the fight is enough against three")
		T.eq(why, "join-fight")
	end
)

T.test("join fight: too few of us at the tower still hold, engaged or not (#303, live game 138)", function()
	local R = rules()
	local action, why = decide(R, { enemies = 4, present = 2, grouped = 1, engaged = 1 })
	T.eq(action, "hold", "two of ours against four")
	T.eq(why, "far-hold")
	action, why = decide(R, { enemies = 3, present = 1, grouped = 1, engaged = 2 })
	T.eq(action, "hold", "one of ours against three")
	T.eq(why, "outnumbered")
	-- A falling tower with two or three grouped against 4-5 keeps its far hold (game 133).
	action, why = decide(R, { enemies = 5, present = 5, grouped = 2, towerHp = 0.3, engaged = 2 })
	T.eq(action, "hold", "tower falling, outnumbered")
	T.eq(why, "tower-falling-outnumbered")
	-- A bot alone at a falling tower against 4+ (game 121) with enough of ours there: holds whether or not others fight
	-- (game 212: the live game 138 choice to join is reversed).
	action, why = decide(R, { enemies = 4, present = 3, grouped = 1, towerHp = 0.3 })
	T.eq(why, "waiting-for-group", "alone at a falling tower, nobody engaged")
	local _, floor
	action, why, _, floor = decide(R, { enemies = 4, present = 3, grouped = 1, towerHp = 0.3, engaged = 1 })
	T.eq(action, "hold", "alone at a falling tower, others fighting")
	T.eq(why, "waiting-for-group")
	T.eq(floor, "tower-falling")
end)

T.test("join fight: an ally is engaged when it attacks a hero, or is hit and neither retreating nor holding", function()
	local R = rules()
	T.eq(R.IsEngaged(true, false, false, false), true, "attacking")
	T.eq(R.IsEngaged(false, true, false, false), true, "hit, in the fight")
	T.eq(R.IsEngaged(false, true, true, false), false, "hit while retreating")
	T.eq(R.IsEngaged(false, false, false, false), false, "idle")
	T.eq(R.IsEngaged(true, false, true, false), true, "attacking while its mode reads retreat")
	-- Templar Assassin at t=847: poked while holding behind the tower (pressed_by=techies), not a fight to join.
	T.eq(R.IsEngaged(false, true, false, true), false, "hit while holding")
	T.eq(R.IsEngaged(true, false, false, true), false, "a holder's chip right-click")
end)

T.test("join fight: the engaged read on stub heroes (count, target, nearest ally)", function()
	local R = rules()
	local Stub = T.stub
	local ours = GetTeam()
	local theirs = ours == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT
	local function hero(name, team, x)
		return Stub.newUnit({ name = "npc_dota_hero_" .. name, team = team, loc = Vector(x, 0, 0) })
	end
	local function isValidHero(unit)
		return unit ~= nil and unit:IsAlive() and unit:IsHero()
	end
	local function hit()
		return true
	end
	local bot = hero("bex", ours, 0)
	local techies, dazzleFoe = hero("techies", theirs, 1500), hero("visage", theirs, 1000)
	local attacker = hero("huskar", ours, 500)
	attacker.GetAttackTarget = function()
		return techies
	end
	local struck = hero("dazzle", ours, 800)
	struck.WasRecentlyDamagedByAnyHero = hit
	local holder = hero("templar_assassin", ours, 300)
	holder.WasRecentlyDamagedByAnyHero = hit
	holder._laneChipState = { untilTime = DotaTime() + 1 }
	local runner = hero("lion", ours, 200)
	runner.WasRecentlyDamagedByAnyHero = hit
	runner.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	local count, target, nearAlly = R.EngagedAllies(
		bot,
		{ bot, attacker, struck, holder, runner },
		{ techies, dazzleFoe },
		isValidHero
	)
	T.eq(count, 2, "the attacker and the struck ally; not the bot, the holder or the runner")
	T.eq(target, dazzleFoe, "the struck ally's nearest enemy is nearer the bot than the attacker's target")
	T.eq(nearAlly, attacker, "the nearest engaged ally")
	count, target, nearAlly = R.EngagedAllies(bot, { bot, holder, runner }, { techies }, isValidHero)
	T.eq(count, 0, "nobody engaged")
	T.eq(target, nil)
	T.eq(nearAlly, nil)
end)

T.test("defend.lua reads the engaged allies, joins the fight and logs engaged=", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(
		string.find(src, "Fu.TeamGroup.EngagedAllies(bot, allies, enemies, Fu.IsValidHero)", 1, true) ~= nil,
		"engaged read at the tower"
	)
	T.ok(string.find(src, "engaged = engaged,", 1, true) ~= nil, "passed to LaneDecision")
	T.ok(string.find(src, '"lane-fight", "join-fight", "attack", joinTarget', 1, true) ~= nil, "attack step")
	local _, count = string.gsub(src, '{ "engaged", group.engaged or 0 }', "")
	T.eq(count, 2, "engaged= on the lane-initiate and lane-hold lines")
end)

-- Game 212 (build 5037a70), t=868 Puck (Radiant top T1) and t=2534 Primal Beast (Radiant mid T2): `lane-initiate
-- why=join-fight enemies=4 present=3 grouped=1 need=3` at tower_hp=0.23 / 0.17, each walking alone into four.
T.test("join fight: a bot alone does not join against four, at a falling tower or not (#303, game 212)", function()
	local R = rules()
	T.eq(R.JOIN_MIN_GROUPED, 2)
	for _, towerHp in ipairs({ 0.23, 0.17 }) do
		local action, why, need, floor =
			decide(R, { enemies = 4, present = 3, grouped = 1, towerHp = towerHp, engaged = 1, stronger = false })
		T.eq(action, "hold", "alone at tower_hp=" .. towerHp)
		T.eq(why, "waiting-for-group")
		T.eq(need, 3)
		T.eq(floor, "tower-falling", "the lane-hold line names the floor")
	end
	-- Two grouped still join (live game 138, Bex: enemies=4 present=3 grouped=2).
	local action, why = decide(R, { enemies = 4, present = 3, grouped = 2, towerHp = 0.71, engaged = 2 })
	T.eq(action, "initiate")
	T.eq(why, "join-fight")
end)

-- Game 212 (build 5037a70) t=1352, Radiant top T2 at full HP: Techies and Puck `lane-initiate why=stronger
-- stronger_src=count power=no enemies=4 present=4 grouped=4 need=3 seen=1 fog=4 engaged=2|3 allyRaw=759|752
-- enemyRaw=780|790 raw_enemies=4`. The forecast had read 5 there at t=1349 (`forecast-lane enemies=5`). Techies, Puck and
-- Largo died at t=1354-1356 (Bloodseeker later), the T2 fell at t=1374.
T.test("power: a real power=no holds against four or more (#303, game 212 t=1352)", function()
	local R = rules()
	local read = { allyRaw = 759, enemyRaw = 780, allies = 4, enemies = 4, radius = 1600 }
	local stronger, src, power, weaker = R.LaneStronger({ present = 4, enemies = 4, power = false, read = read })
	T.eq(stronger, false, "against 4+ the head count does not beat a real no (game 213 fix)")
	T.eq(src, "no")
	T.eq(power, "no")
	T.eq(weaker, true, "a power read that saw the four and reads them stronger")
	local action, why, need, floor = decide(
		R,
		{ enemies = 4, present = 4, grouped = 4, towerHp = 1, stronger = stronger, engaged = 2, weaker = weaker }
	)
	T.eq(action, "hold", "four grouped against four on a head count with power=no")
	T.eq(why, "power-no")
	T.eq(need, 3)
	T.eq(floor, nil)
	T.eq(R.HoldBehind(why), R.FAR_HOLD_BEHIND, "waits out of their reach")
	-- allies-grouped (no stronger read) and join-fight hold the same way.
	action, why = decide(R, { enemies = 4, present = 4, grouped = 4, towerHp = 1, weaker = true })
	T.eq(why, "power-no", "allies-grouped holds on power=no")
	action, why = decide(R, { enemies = 4, present = 4, grouped = 2, towerHp = 1, engaged = 2, weaker = true })
	T.eq(why, "power-no", "join-fight holds on power=no")
	-- The forecast's 5: grouped 4 meets the need of 4 for five, and power=no still holds.
	local enemies = R.LaneEnemies(1, 4, 5)
	T.eq(enemies, 5, "the larger of seen, fog and forecast")
	action, why, need = decide(R, { enemies = enemies, present = 4, grouped = 4, towerHp = 1, weaker = true })
	T.eq(action, "hold")
	T.eq(why, "power-no")
	T.eq(need, 4)
	-- Before the fix (no weaker input), the same numbers went in.
	action, why = decide(R, { enemies = 4, present = 4, grouped = 4, towerHp = 1, stronger = true, engaged = 2 })
	T.eq(why, "stronger", "unchanged without a power=no")
	action, why = decide(R, { enemies = 5, present = 4, grouped = 4, towerHp = 1 })
	T.eq(why, "allies-grouped", "unchanged without a power=no")
end)

T.test("power: what a power=no does not hold (#303, game 212)", function()
	local R = rules()
	-- A blind read (it counted no enemy) with more of ours in it than counted, no read at all, or a power=yes that saw
	-- them all is not weaker. (A blind read with as many of ours as counted is, since game 213: the next test.)
	local blindRead = { allyRaw = 875, enemyRaw = 0, allies = 5, enemies = 0 }
	T.eq(
		select(4, R.LaneStronger({ present = 4, enemies = 4, power = false, read = blindRead })),
		false,
		"blind, 5 of ours"
	)
	T.eq(select(4, R.LaneStronger({ present = 4, enemies = 4, power = false, read = nil })), false, "no read")
	local seen = { allyRaw = 900, enemyRaw = 600, allies = 4, enemies = 4 }
	T.eq(select(4, R.LaneStronger({ present = 4, enemies = 4, power = true, read = seen })), false, "power=yes")
	T.eq(select(4, R.LaneStronger({ present = 0, enemies = 0, power = false, read = seen })), false, "nobody at tower")
	-- Against three the old rules stand.
	local action, why = decide(R, { enemies = 3, present = 3, grouped = 3, towerHp = 1, weaker = true })
	T.eq(action, "initiate", "against three")
	T.eq(why, "allies-grouped")
	-- A falling tower holds too since game 213 (it went in on allies-grouped before), and names the floor.
	local need, floor
	action, why, need, floor = decide(R, { enemies = 4, present = 4, grouped = 4, towerHp = 0.3, weaker = true })
	T.eq(action, "hold", "tower falling")
	T.eq(why, "power-no")
	T.eq(need, 3)
	T.eq(floor, "power-falling", "not the game 121 floor name")
	-- Against three a falling tower still sends them in.
	action, why = decide(R, { enemies = 3, present = 3, grouped = 3, towerHp = 0.3, weaker = true })
	T.eq(why, "tower-falling", "against three")
	-- A fight the bot already started holds too (one initiate would otherwise keep it in for 6s); a human's order goes in.
	action, why = decide(R, { enemies = 4, present = 4, grouped = 4, towerHp = 1, committed = true, weaker = true })
	T.eq(action, "hold", "committed")
	T.eq(why, "power-no")
	action, why = decide(R, { enemies = 5, present = 1, grouped = 1, towerHp = 1, order = true, weaker = true })
	T.eq(why, "order")
end)

T.test("forecast count: last seen within 2500 of the tower in the last 10s (#303, game 212)", function()
	local R = rules()
	T.eq(R.FORECAST_RADIUS, 2500)
	T.eq(R.FORECAST_SEEN, 10)
	local enemies = {
		{ x = 100, y = 0, unseen = 0 },
		{ x = 2400, y = 0, unseen = 9 },
		{ x = 2600, y = 0, unseen = 0 },
		{ x = 0, y = 200, unseen = 11 },
		{ x = 0, y = -1700, unseen = 10 },
	}
	T.eq(R.ForecastCount(enemies, 0, 0), 3, "in range and fresh")
	T.eq(R.ForecastCount({}, 0, 0), 0)
	T.eq(R.ForecastCount(nil, 0, 0), 0)
	T.eq(R.LaneEnemies(2, 3, nil), 3, "no forecast count")
	T.eq(R.LaneEnemies(4, 1, 2), 4, "the heroes in sight when more")
end)

T.test("power: a real no keeps holding for POWER_NO_SECONDS, a blind read does not lift it (game 212)", function()
	local R = rules()
	T.eq(R.POWER_NO_SECONDS, 5)
	-- t=1352 no; from the hold point the read then counts nobody (blind / no without enemies): still held.
	local held, at = R.PowerNoHeld(nil, true, 1352)
	T.eq(held, true)
	T.eq(at, 1352)
	held, at = R.PowerNoHeld(at, false, 1355)
	T.eq(held, true, "3s after a real no")
	T.eq(at, 1352, "the last real no stays the mark")
	held, at = R.PowerNoHeld(at, true, 1356)
	T.eq(held, true, "another real no")
	T.eq(at, 1356)
	held = R.PowerNoHeld(at, false, 1361)
	T.eq(held, true, "at the limit")
	held = R.PowerNoHeld(at, false, 1361.5)
	T.eq(held, false, "past it")
	T.eq((R.PowerNoHeld(nil, false, 1352)), false, "never a real no")
	-- On a bot: per lane, and power_src=held only when an earlier read keeps it.
	local bot = {}
	T.eq(R.PowerNo(bot, true, 1), true)
	T.eq(bot._lanePowerNo.held, false, "this read")
	T.eq(R.PowerNo(bot, false, 1), true, "the same second, a blind read")
	T.eq(bot._lanePowerNo.held, true, "kept by the earlier read")
	T.eq(R.PowerNo(bot, false, 2), false, "another lane starts over")
end)

T.test("lane src: which count made the enemies (game 212)", function()
	local R = rules()
	T.eq(R.LaneSrc(4, 2, 3), "seen")
	T.eq(R.LaneSrc(1, 4, 4), "fog", "fog on a tie")
	T.eq(R.LaneSrc(1, 4, 5), "forecast", "game 212 t=1352 with the t=1349 forecast")
	T.eq(R.LaneSrc(0, nil, nil), "seen")
end)

T.test("defend.lua passes the power read and the forecast count to the lane decision (game 212)", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(
		string.find(src, "local even, strongerSrc, powerTag, weaker, estRaw = Fu.TeamGroup.LaneStronger({", 1, true)
			~= nil,
		"weaker read"
	)
	T.ok(string.find(src, "bot._weAreStrongerRead, estRaw)", 1, true) ~= nil, "estimate on the lane-initiate line")
	T.ok(string.find(src, '{ "power", group.power or "no" }', 1, true) ~= nil, "the hold line prints the power tag")
	T.ok(
		string.find(src, "TeamGroup.AppendEstimate(fields, group.enemies or #enemies, read, group.estRaw)", 1, true)
			~= nil,
		"the hold line prints the estimate"
	)
	T.ok(
		string.find(src, "weaker = Fu.TeamGroup.PowerNo(bot, weaker, lane),", 1, true) ~= nil,
		"passed to LaneDecision"
	)
	T.ok(string.find(src, '{ "forecast", forecast },', 1, true) ~= nil, "forecast= on the lane-initiate line")
	T.ok(string.find(src, 'if group.why == "power-no" then', 1, true) ~= nil, "the power-no hold prints the read")
end)

-- Game 213 (build 437cde2) t=2067-2068, Radiant top T1 (tower_hp=0.22, enemies=5 present=4 grouped=4 need=4): Primal
-- Beast and Puck initiated on `stronger_src=power power=yes allyRaw=852 enemyRaw=226 raw_enemies=1 raw_r=1600`, Io on
-- `power=yes allyRaw=852 enemyRaw=811 raw_enemies=4`, Puck and Techies on `why=allies-grouped power=blind enemyRaw=0
-- raw_allies=4`. Techies, Io, Primal Beast and Puck died at t=2071-2090.
T.test(
	"power: a read that saw fewer than the five at the tower is judged on its estimate (#303, game 213 t=2067)",
	function()
		local R = rules()
		local oneOfFive = { allyRaw = 852, enemyRaw = 226, allies = 4, enemies = 1, radius = 1600 }
		local stronger, src, power, weaker, estRaw =
			R.LaneStronger({ present = 4, enemies = 5, power = true, read = oneOfFive })
		T.eq(stronger, false, "1 of 5 seen is not a yes")
		T.eq(src, "power-blind")
		T.eq(power, "blind-partial")
		T.eq(weaker, true)
		T.near(estRaw, 1130, 0.01, "226 + 4 x 226")
		local action, why, need, floor =
			decide(R, { enemies = 5, present = 4, grouped = 4, towerHp = 0.22, stronger = stronger, weaker = weaker })
		T.eq(action, "hold", "four grouped hold against five at a falling T1")
		T.eq(why, "power-no")
		T.eq(need, 4)
		T.eq(floor, "power-falling")
		-- Before the fix (power=yes, no weaker) the same numbers went in.
		action, why = decide(R, { enemies = 5, present = 4, grouped = 4, towerHp = 0.22, stronger = true })
		T.eq(action, "initiate", "unchanged without the estimate")
		T.eq(why, "stronger")
		-- Io: 4 of 5 seen, 852 against 811 + 811 / 4 = 1013.75.
		local fourOfFive = { allyRaw = 852, enemyRaw = 811, allies = 4, enemies = 4, radius = 2500 }
		stronger, src, power, weaker, estRaw =
			R.LaneStronger({ present = 4, enemies = 5, power = true, read = fourOfFive })
		T.eq(power, "blind-partial", "4 of 5 seen")
		T.eq(weaker, true)
		T.near(estRaw, 1013.75, 0.01)
		-- Puck: a blind read, each unseen one our average hero (852 / 4): 5 x 213 = 1065.
		local blind = { allyRaw = 852, enemyRaw = 0, allies = 4, enemies = 0, radius = 1600 }
		stronger, src, power, weaker, estRaw = R.LaneStronger({ present = 4, enemies = 5, power = true, read = blind })
		T.eq(src, "power-blind")
		T.eq(power, "blind")
		T.eq(weaker, true, "blind against five with four of ours")
		T.near(estRaw, 1065, 0.01)
		-- The lines print the estimate.
		local line = R.Format(
			2067,
			"primal_beast",
			"initiate",
			R.AppendInitiateRead({}, 5, 4, "power-blind", "blind-partial", oneOfFive, 1130)
		)
		T.ok(
			string.find(line, "stronger_src=power-blind power=blind-partial allyRaw=852 enemyRaw=226", 1, true) ~= nil,
			line
		)
		T.ok(string.find(line, "raw_enemies=1", 1, true) ~= nil, line)
		T.ok(string.find(line, "unseen=4 estRaw=1130", 1, true) ~= nil, line)
		line = R.Format(1, "lion", "initiate", R.AppendInitiateRead({}, 5, 4, "power", "yes", fourOfFive, nil))
		T.ok(string.find(line, "unseen=", 1, true) == nil, "no estimate, no fields: " .. line)
	end
)

-- Game 213 t=1427, Radiant mid T2 (tower_hp=0.42): four bots initiated at 4v4 on `why=stronger stronger_src=count
-- power=blind allyRaw=661 enemyRaw=0 raw_allies=4 raw_enemies=0`; at t=1430-1431 the read saw the four and held
-- (`power=no allyRaw=692 enemyRaw=843 raw_enemies=4`). Puck, Techies and Io died at t=1438-1444.
T.test("power: against four a blind read does not let the head count win (#303, game 213 t=1427)", function()
	local R = rules()
	local blind = { allyRaw = 661, enemyRaw = 0, allies = 4, enemies = 0, radius = 1600 }
	local stronger, src, power, weaker, estRaw =
		R.LaneStronger({ present = 4, enemies = 4, power = true, read = blind })
	T.eq(stronger, false, "4 present against 4 on a blind read")
	T.eq(src, "power-blind")
	T.eq(power, "blind")
	T.eq(weaker, true, "a tie is theirs")
	T.near(estRaw, 661, 0.01)
	local action, why, need =
		decide(R, { enemies = 4, present = 4, grouped = 4, towerHp = 0.42, stronger = stronger, weaker = weaker })
	T.eq(action, "hold")
	T.eq(why, "power-no")
	T.eq(need, 3)
	-- Ties of other sizes too (float rounding of allyRaw * n / n).
	for n = 4, 7 do
		local read = { allyRaw = 700.1 + n / 3, enemyRaw = 0, allies = n, enemies = 0 }
		T.eq(select(4, R.LaneStronger({ present = n, enemies = n, power = true, read = read })), true, "tie " .. n)
	end
	-- One more of ours in the read than counted: not weaker, the head count stands.
	local five = { allyRaw = 875, enemyRaw = 0, allies = 5, enemies = 0 }
	stronger, src, power, weaker = R.LaneStronger({ present = 5, enemies = 4, power = true, read = five })
	T.eq(stronger, true)
	T.eq(src, "count")
	T.eq(power, "blind")
	T.eq(weaker, false)
end)

T.test("power: what the estimate leaves alone (#303, game 213)", function()
	local R = rules()
	-- A read that saw them all: no estimate.
	local all = { allyRaw = 900, enemyRaw = 600, allies = 4, enemies = 4 }
	local stronger, src, power, weaker, estRaw = R.LaneStronger({ present = 3, enemies = 4, power = true, read = all })
	T.eq(stronger, true)
	T.eq(src, "power")
	T.eq(power, "yes")
	T.eq(weaker, false)
	T.eq(estRaw, nil)
	-- A partial read that is still ours with the unseen ones added: a yes (900 against 500 + 500 / 3).
	local partial = { allyRaw = 900, enemyRaw = 500, allies = 4, enemies = 3 }
	stronger, src, power, weaker, estRaw = R.LaneStronger({ present = 3, enemies = 4, power = true, read = partial })
	T.eq(stronger, true)
	T.eq(src, "power")
	T.eq(power, "yes")
	T.eq(weaker, false)
	T.near(estRaw, 666.67, 0.01)
	-- Under four at the tower the old rules stand (no estimate): 1 of 3 seen is still a yes.
	local oneOfThree = { allyRaw = 852, enemyRaw = 226, allies = 4, enemies = 1 }
	stronger, src, power, weaker, estRaw = R.LaneStronger({ present = 2, enemies = 3, power = true, read = oneOfThree })
	T.eq(src, "power")
	T.eq(power, "yes")
	T.eq(weaker, false)
	T.eq(estRaw, nil)
	-- No ally side in the read (no read at all): as before.
	stronger, src, power, weaker, estRaw = R.LaneStronger({ present = 4, enemies = 4, power = true, read = nil })
	T.eq(src, "count")
	T.eq(weaker, false)
	T.eq(estRaw, nil)
	-- A real no that saw some of them stays a no (not blind-partial).
	local partNo = { allyRaw = 500, enemyRaw = 600, allies = 3, enemies = 2 }
	stronger, src, power, weaker = R.LaneStronger({ present = 3, enemies = 4, power = false, read = partNo })
	T.eq(power, "no")
	T.eq(src, "no")
	T.eq(weaker, true)
	-- UnseenEnemyRaw itself.
	local est, unseen = R.UnseenEnemyRaw(all, 4)
	T.eq(est, 600)
	T.eq(unseen, 0)
	est, unseen = R.UnseenEnemyRaw({ allyRaw = 600, allies = 3, enemyRaw = 0, enemies = 0 }, 4)
	T.near(est, 800, 0.01, "4 x our average 200")
	T.eq(unseen, 4)
	T.eq(select(2, R.UnseenEnemyRaw(nil, 0)), 0)
	T.eq(#R.AppendEstimate({}, 4, all, nil), 0, "nothing without an estimate")
end)
