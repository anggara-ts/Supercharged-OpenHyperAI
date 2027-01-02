-- bots/lib/systems/lane_tower_rules.lua: the tower-deflect walk-out re-path (#371, game 120). Its own file so it
-- does not collide with other branches appending to tests/test_lane_tower_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

T.test("deflect walk: a walk-out that gains nothing re-paths away, then direct (game 120 t=1477-1480)", function()
	local R = rules()
	-- Sniper's no-creep walk under the Dire top T2: dist 804, 805, 805, 806 of reach 868 while HP fell 0.79 -> 0.56.
	local progress, stalls = {}, 0
	for _, sample in ipairs({ { 1477.0, 804 }, { 1477.5, 805 }, { 1478.0, 805 }, { 1478.5, 805 }, { 1479.0, 806 } }) do
		if R.GlyphHoldStalled(progress, sample[2], sample[1]) then
			stalls = stalls + 1
		end
	end
	T.eq(stalls, 2, "two stalled seconds")
	T.eq(R.DeflectWalkMove(0, 0), "path", "a fresh walk: the pathed stand-off spot")
	T.eq(R.DeflectWalkMove(1, 0), "away", "first stall: a path straight away from the tower")
	T.eq(R.DeflectWalkMove(stalls, 0), "direct", "second stall: straight away, no path")
	T.eq(R.DeflectWalkMove(0, 2), "direct", "two dips: direct, as before")
	T.eq(R.DeflectWalkMove(nil, nil), "path", "no counts")
	-- The 3 s walk timed out at t=1480 inside the reach and was re-armed at once on the same tower.
	T.eq(R.DeflectStallSeed(2, 1479.0, 1480.0), 2, "re-armed 1 s later: keeps the direct move")
	T.eq(R.DeflectStallSeed(2, 1470.0, 1480.0), 0, "10 s later: a new walk")
	T.eq(R.DeflectStallSeed(nil, nil, 1480.0), 0, "no earlier walk")
end)

T.test("deflect walk: a running walk-out no longer blocks a deflect (game 122 t=2016-2018)", function()
	local R = rules()
	-- Techies' no-creep walk-out under the Dire top T3 ran 3 s with 2-4 of our creeps in the tower's reach and no
	-- deflect. The gate has no walk-out reason any more; its other guards still hold during a walk-out.
	T.eq(R.DeflectGate(2016, nil, nil, false), nil, "walk-out running, never deflected: deflect")
	T.eq(R.DeflectGate(2017, 2016, nil, false), "repeat", "1 s after the walk-out's deflect")
	T.eq(R.DeflectGate(2020, 2018, 2019, false), "failed", "a still-on-me 1 s ago")
	T.eq(R.DeflectGate(2016, nil, nil, true), "tower-exit", "the laning tower-exit walk still wins")
end)

T.test("deflect walk: no pathed walk back toward a tower that shoots the bot (game 122 t=2016-2017)", function()
	local R = rules()
	-- Techies: dist 621 -> 595 -> 570 -> 413 while the tower shot him (dips=1, then 2).
	T.eq(R.DeflectWalkMove(0, 0, true), "away", "tower on the bot: straight away, no bent spot")
	T.eq(R.DeflectWalkMove(0, 1, true), "direct", "one dip under fire: straight away, no path")
	T.eq(R.DeflectWalkMove(1, 0, true), "away", "a stall under fire: away, as before")
	T.eq(R.DeflectWalkMove(2, 0, true), "direct", "two stalls: direct, as before")
	T.eq(R.DeflectWalkMove(0, 1, false), "path", "tower off the bot: one dip keeps the pathed walk")
	T.eq(R.DeflectWalkMove(0, 2, false), "direct", "tower off the bot: two dips, direct as before")
	T.eq(R.DeflectWalkMove(0, 0, nil), "path", "unknown target: as before")
end)

T.test("deflect walk: a running walk holds the mode Thinks, one yield line (game 206)", function()
	local R = rules()
	T.eq(R.DeflectWalkActive(nil, 10), false, "no walk")
	T.eq(R.DeflectWalkActive({ waiting = true, untilAt = 13 }, 10), false, "post-switch creep wait")
	T.eq(R.DeflectWalkActive({ waiting = false, untilAt = 13 }, 10), true, "walking")
	T.eq(R.DeflectWalkActive({ waiting = false, untilAt = 13 }, 13.1), false, "timed out: holds nothing")
	T.eq(R.DeflectWalkActive({ waiting = false }, 10), false, "no end time")
	local walk = { waiting = false, untilAt = 13 }
	local hold, first = R.DeflectWalkModeHold(walk, 10)
	T.eq(hold, true, "held")
	T.eq(first, true, "first held Think: the yield line")
	hold, first = R.DeflectWalkModeHold(walk, 10.5)
	T.eq(hold, true, "still held")
	T.eq(first, false, "no second line for this walk")
	hold, first = R.DeflectWalkModeHold(walk, 14)
	T.eq(hold, false, "over: the mode acts")
	T.eq(first, false, "no line")
end)

T.test("deflect walk: the third stalled second ends it, then a rest on that tower (game 206)", function()
	local R = rules()
	T.eq(R.DeflectWalkGiveUp(1), false, "one stall: re-path")
	T.eq(R.DeflectWalkGiveUp(2), false, "two stalls: re-path")
	T.eq(R.DeflectWalkGiveUp(3), true, "three: the walk ends why=stalled")
	T.eq(R.DeflectWalkGiveUp(nil), false, "no count")
	T.eq(R.DeflectStallResting(1512, 1513), true, "1 s after: no back-off walk")
	T.eq(R.DeflectStallResting(1512, 1515.5), false, "3.5 s after: a new walk may start")
	T.eq(R.DeflectStallResting(nil, 1513), false, "never stalled")
end)

T.test("deflect walk: the lane goal, along the lane toward our base (maintainer, game 206)", function()
	local R = rules()
	-- Sniper (Dire) under the Radiant top T2: tower near -6501,-872 (the push hit-target line), Sniper at -5922,-544,
	-- east-north-east of it; the top lane runs north there, so the lane point toward the Dire end is about -6400,250
	-- (approximate: GetLocationAlongLane was not logged). tower -> bot (579, 328), tower -> lane point (101, 1122).
	local gx, gy, kind = R.DeflectLaneGoal(579, 328, 101, 1122, 1118)
	T.eq(kind, "lane", "off to the side of the lane: still the lane goal (the move is pathed)")
	T.near(gx, 101, 0.01, "the lane point x")
	T.near(gy, 1122, 0.01, "the lane point y")
	-- GlyphHomeGoal's stricter rule (a . l >= |a|^2: 426495 < 442825 here) gives the bent ring for this spot.
	T.eq(select(3, R.GlyphHomeGoal(579, 328, 101, 1122, 0, 0, 1118)), "fountain", "Glyph rule: the bent ring")
	T.eq(select(3, R.GlyphHomeGoal(700, 100, 101, 1122, 0, 0, 1118)), "fountain", "further to the side: the ring")
	T.eq(select(3, R.DeflectLaneGoal(700, 100, 101, 1122, 1118)), "lane", "deflect rule: the lane")
	-- Beyond the tower (toward the enemy base): the path back along the lane passes the tower, so the ring goals.
	T.eq(R.DeflectLaneGoal(-100, -600, 101, 1122, 1118), nil, "beyond the tower: no lane goal")
	T.eq(R.DeflectLaneGoal(579, 328, nil, nil, 1118), nil, "no lane point (a base tower): the ring goals")
	-- A lane point nearer than the exit distance is pushed out to it.
	gx, gy, kind = R.DeflectLaneGoal(300, 0, 500, 0, 1118)
	T.eq(kind, "lane", "short lane point")
	T.near(gx, 1118, 0.01, "pushed out to the exit distance")
	T.near(gy, 0, 0.01, "same direction")
end)

T.test("deflect walk: the fountain-line goal, straight away from the enemy fountain (live game 2026-12-19)", function()
	local R = rules()
	-- Exit 868 + 100 + 150 = 1118; the goals lie one more EXIT_STEP out, 1268.
	T.eq(R.DeflectGoalRadius(868), 1268, "goal radius: one step past the exit")
	-- Puck (Radiant) at -1043,5679 under the Dire top T2 (-129,6016, the push hit-target line); Dire fountain
	-- 6928,6372 (bots/lib/general_utils/map_info.lua). The lane point (-1328,5612) lay south-west in the trees; the
	-- maintainer: "they need to choose path north of it. line up dire fountain with t2".
	local gx, gy, kind = R.DeflectFountainLineGoal(-1043 + 129, 5679 - 6016, 6928 + 129, 6372 - 6016, 1268)
	T.eq(kind, "fountain-line", "Puck: the fountain-line goal")
	T.near(-129 + gx, -1395, 2, "Puck: goal x, west along the lane")
	T.near(6016 + gy, 5952, 2, "Puck: goal y, north of the lane point (5612)")
	-- Sniper (Dire) at -5922,-544 under the Radiant top T2 (-6501,-872, game 206); Radiant fountain -6619,-6336.
	gx, gy, kind = R.DeflectFountainLineGoal(579, 328, -6619 + 6501, -6336 + 872, 1268)
	T.eq(kind, "fountain-line", "Sniper: the fountain-line goal")
	T.near(-6501 + gx, -6474, 2, "Sniper: goal x, on the top lane (it runs north there)")
	T.near(-872 + gy, 396, 2, "Sniper: goal y, north toward the Dire end, next to the lane point (-6400,250)")
	-- The other tower spot the game-206 lines allow (-6100,-900): Sniper still east of the line, a sane goal north.
	gx, gy, kind = R.DeflectFountainLineGoal(-5922 + 6100, -544 + 900, -6619 + 6100, -6336 + 900, 1268)
	T.eq(kind, "fountain-line", "Sniper, tower at -6100,-900: the fountain-line goal")
	T.ok(-900 + gy > 300 and math.abs(-6100 + gx - -6000) < 150, "Sniper, tower at -6100,-900: north on the lane")
	-- Beyond the tower (on the enemy fountain's side): the walk would pass the tower.
	T.eq(R.DeflectFountainLineGoal(500, -100, 7057, 356, 1268), nil, "Puck east of the T2: no fountain-line goal")
	T.eq(R.DeflectFountainLineGoal(0, -600, -118, -5464, 1268), nil, "Sniper south of the T2: no fountain-line goal")
	-- Off to the side: the straight line to the goal comes about 80 closer to the tower than the bot stands (702 -> 619).
	T.eq(R.DeflectFountainLineGoal(-50, 700, 7057, 356, 1268), nil, "beside the tower: the lane goal applies")
	T.eq(R.DeflectFountainLineGoal(-914, -337, nil, nil, 1268), nil, "no fountain: nil")
	T.eq(R.DeflectFountainLineGoal(-914, -337, 0, 0, 1268), nil, "fountain on the tower: nil")
end)

T.test(
	"deflect walk: no walk-out in a sure kill on the bot's hero target (live game 2026-12-19, Bloodseeker)",
	function()
		local R = rules()
		-- Bloodseeker on Warlock under the Dire top T2: going-on-skip toKill=0.8 toDie=8.9, duel-take toKill=0.6 toDie=8.4.
		T.eq(R.DeflectSureKill(0.8, 8.9), true, "Warlock at 0.34: a sure kill")
		T.eq(R.DeflectSureKill(0.6, 8.4), true, "Warlock at 0.11: a sure kill")
		-- With the tower's hits in toDie the race is still won: 0.8 s against about 5 s.
		T.eq(R.DeflectSureKill(0.8, 5.0), true, "the tower's hits counted: still a sure kill")
		T.eq(R.DeflectSureKill(0.8, 2.0), false, "toDie not 3x toKill: deflect and walk out as before")
		T.eq(R.DeflectSureKill(2.0, 20), false, "a kill slower than 1.5 s: as before")
		T.eq(R.DeflectSureKill(math.huge, 9), false, "no damage on the target: as before")
		T.eq(R.DeflectSureKill(nil, 9), false, "unknown: as before")
		-- The numbers come from the laning going-on rule's helper (5 s of estimated damage).
		local GoingOn = require(GetScriptDirectory() .. "/lib/systems/lane_going_on_rules")
		T.near(GoingOn.SecondsToKill(400, 2500), 0.8, 0.001, "400 HP at 2500 per 5 s: 0.8 s")
	end
)

-- The item think on the stub: a no-creep back-off under an enemy tower on a straight lane. Stub top lane: y = 3000,
-- x from -6000 (amount 0) to 6000 (amount 1), the Dire end east; the Radiant tower stands at -2000,3000.
local function walkSetup(botX, botY)
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", team = TEAM_DIRE, time = 1503 })
	bot._loc = Vector(botX, botY, 0)
	GetAmountAlongLane = function(lane, loc)
		if lane == LANE_TOP then
			return { amount = (loc.x + 6000) / 12000, distance = math.abs(loc.y - 3000) }
		end
		return { amount = 0.5, distance = 5000 }
	end
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_top",
		team = TEAM_RADIANT,
		loc = Vector(-2000, 3000, 0),
		hero = false,
		maxHp = 2500,
	})
	function tower:IsBuilding()
		return true
	end
	function tower:CanBeSeen()
		return true
	end
	function tower:GetAttackTarget()
		return bot
	end
	-- A lane tower's 700 attack range (npc_units.txt, 7.42) and no hull radii: reach 700, exit 950.
	function tower:GetAttackRange()
		return 700
	end
	function tower:GetBoundingRadius()
		return 0
	end
	function bot:GetBoundingRadius()
		return 0
	end
	local orders = {}
	function bot:Action_MoveToLocation(loc)
		orders[#orders + 1] = { kind = "path", x = loc.x, y = loc.y }
	end
	function bot:Action_MoveDirectly(loc)
		orders[#orders + 1] = { kind = "direct", x = loc.x, y = loc.y }
	end
	local ok, Usage = T.stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	T.stub.printed = {}
	return bot, Usage, tower, orders
end

local function countPrinted(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("deflect walk smoke: a back-off walks the fountain line (pathed), and the push Think yields", function()
	local bot, Usage, tower, orders = walkSetup(-1500, 3400)
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts")
	local last = orders[#orders]
	T.ok(last ~= nil and last.kind == "path", "a pathed move")
	-- Reach 700, exit 950, goal radius 1100: on the line from the Radiant fountain (-6619,-6336) through the tower
	-- (-2000,3000), extended past it: -1512,3986.
	T.ok(
		last ~= nil and math.abs(last.x - -1512) < 2 and math.abs(last.y - 3986) < 2,
		"the fountain-line spot past the tower"
	)
	T.eq(countPrinted("tower-deflect-walk dist="), 1, "one walk line")
	T.eq(countPrinted("goal=fountain-line goalAt="), 1, "goal kind and spot on the walk line")
	-- Every Lua mode Think wrapped by SafeCall is held while the walk moves the bot; one yield line per walk.
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	function bot:GetActiveMode()
		return BOT_MODE_PUSH_TOWER_TOP
	end
	local ran = 0
	local pushThink = SafeCall(function()
		ran = ran + 1
	end, nil, "PUSH_TOWER_TOP_Think")
	pushThink()
	pushThink()
	T.eq(ran, 0, "push Think held during the walk")
	-- mode= is the BOT_MODE_* name in game (read from _G, as StuckModeName); the stub may give the number.
	T.eq(countPrinted("tower-deflect-walk-yield mode="), 1, "one yield line")
	T.ok(OhaCastGuard(bot), "farm's, ward's and Roshan's own guard call holds too")
	T.stub.time = T.stub.time + 3.5
	pushThink()
	T.eq(ran, 1, "the walk timed out: the push Think runs again")
end)

T.test("deflect walk smoke: a fountain-line spot that is not passable falls back to the lane point", function()
	local _, Usage, tower, orders = walkSetup(-1500, 3400)
	IsLocationPassable = function()
		return false
	end
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts")
	local last = orders[#orders]
	T.ok(last ~= nil and last.kind == "path", "a pathed move")
	-- The first lane step at least 1100 from the tower toward the Dire end: -800,3000.
	T.ok(last ~= nil and math.abs(last.x - -800) < 1 and math.abs(last.y - 3000) < 1, "the lane point toward our base")
	T.eq(countPrinted("goal=lane goalAt="), 1, "goal=lane on the walk line")
end)

T.test("deflect walk smoke: the walk ends past the exit distance, not at the margin (live game 2026-12-19)", function()
	local bot, Usage, tower = walkSetup(-1500, 3400)
	local t0 = T.stub.time
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts")
	-- 880 from the tower: past reach + margin (800), short of the exit (950). The old hold ended here.
	bot._loc = Vector(-2000 + 880 * 0.44344, 3000 + 880 * 0.89628, 0)
	T.stub.time = t0 + 0.4
	T.eq(Usage.WalkAfterDeflect(), true, "past the margin: still walking")
	T.eq(countPrinted("tower-deflect-walk-end"), 0, "no end line yet")
	bot._loc = Vector(-2000 + 960 * 0.44344, 3000 + 960 * 0.89628, 0)
	T.stub.time = t0 + 0.8
	T.eq(Usage.WalkAfterDeflect(), false, "past the exit: the walk ends")
	T.eq(countPrinted("tower-deflect-walk-end why=out"), 1, "why=out past the exit")
	T.eq(bot._deaggroWalk, nil, "no walk state")
end)

T.test("deflect walk smoke: a sure kill ends a running walk-out and its mode hold (live game 2026-12-19)", function()
	local bot, Usage, tower = walkSetup(-1500, 3400)
	local t0 = T.stub.time
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "no hero target: the walk-out starts")
	local warlock =
		T.stub.newUnit({ name = "npc_dota_hero_warlock", team = TEAM_RADIANT, loc = Vector(-1400, 3400, 0) })
	-- The kill estimate itself is LaneTowerRules.DeflectSureKill's (above); here only its wiring.
	Usage.DeflectSureKill = function()
		return warlock, 0.6, 8.4
	end
	T.stub.time = t0 + 0.3
	T.eq(Usage.WalkAfterDeflect(), false, "the walk-out ends")
	T.eq(bot._deaggroWalk, nil, "no walk state, so no mode hold")
	T.eq(countPrinted("tower-deflect-skip why=kill target=warlock toKill=0.6 toDie=8.4"), 1, "the kill skip line")
	T.eq(countPrinted("walk=end"), 1, "walk=end: a running walk-out ended for it")
	T.eq(countPrinted("tower-deflect-walk-end why=kill"), 1, "the walk end line")
	T.eq(Usage.DeflectKillSkip(tower, false), true, "a new deflect or back-off is skipped too")
	T.eq(countPrinted("tower-deflect-skip why=kill"), 1, "throttled: one line per 3 s")
end)

T.test("deflect walk smoke: beyond the tower the ring goal is used", function()
	-- South-west of the tower, on the Radiant fountain's side and beyond it along the lane.
	local _, Usage, tower, orders = walkSetup(-2300, 2500)
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts")
	T.ok(#orders >= 1, "a move order")
	T.eq(countPrinted("goal=lane"), 0, "no lane goal beyond the tower")
	T.eq(countPrinted("goal=fountain-line"), 0, "no fountain-line goal beyond the tower")
	-- The ring spot lies one step past the exit (950): the walk can pass the exit before it gets there.
	local last = orders[#orders]
	local towerLoc = tower:GetLocation()
	T.ok(
		last ~= nil and math.sqrt((last.x - towerLoc.x) ^ 2 + (last.y - towerLoc.y) ^ 2) > 951,
		"ring goal past the exit"
	)
end)

T.test("deflect walk smoke: a walk that stands still ends on its third stalled second, then rests", function()
	local bot, Usage, tower = walkSetup(-1500, 3400)
	local t0 = T.stub.time
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts")
	bot._deaggroWalk.untilAt = t0 + 10
	for step = 1, 3 do
		T.stub.time = t0 + step
		Usage.WalkAfterDeflect()
	end
	T.eq(countPrinted("tower-deflect-walk-repath why=stalled"), 2, "two re-path lines")
	T.eq(countPrinted("tower-deflect-walk-end why=stalled"), 1, "then the walk ends")
	T.eq(bot._deaggroWalk, nil, "no walk state")
	T.stub.time = t0 + 4
	T.eq(Usage.BackOffTower(tower, "no-creep"), "stalled", "resting: no new walk on this tower")
	T.stub.time = t0 + 7
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "after the rest: a new walk")
	-- On purpose: it keeps the stall count (DEFLECT_STALL_CARRY 5 s > the 3 s rest), so a bot still stuck there gives
	-- up after one more stalled second, not three.
	T.stub.time = t0 + 8
	Usage.WalkAfterDeflect()
	T.eq(countPrinted("tower-deflect-walk-end why=stalled"), 2, "the re-armed walk ends on its first stall")
end)

-- The Glyph walk-out (Usage.LeaveGlyphedTower) on the same stub lane: the Radiant tower at -2000,3000 is Glyphed, the
-- Dire bot stands inside its reach 700 on the Dire side (our side, east), and no straight walk is passable. Before
-- #297 Q52 the walk-out took the lane point by the engine's path (pick=lane-path), which in game 322 led Invoker back
-- toward the tower. Now every walk-out near a lane goes along it (maintainer 2026-12-29: "go forward or back, never
-- aside of the lane"): back toward our base, straight, never by the engine's path, and a dip switches to the next
-- lane point.
T.test(
	"glyph walk-out smoke: on our side of the tower the walk-out goes back along the lane, straight (#297 Q52)",
	function()
		local botX, botY = -1400, 3000
		local bot, Usage, tower, orders = walkSetup(botX, botY)
		local glyphOn = true
		function tower:HasModifier(name)
			return glyphOn and name == "modifier_fountain_glyph"
		end
		function bot:GetNearbyTowers(_, enemy)
			return enemy and { tower } or {}
		end
		IsLocationPassable = function()
			return false
		end
		local t0 = T.stub.time
		-- 600 from the tower: the walk-out starts, back along the lane (east); nothing is passable, so the walk is blocked
		-- but still a straight move (inside the reach the spot is never held).
		Usage.LeaveGlyphedTower()
		T.ok(bot._glyphLeaveHold ~= nil, "a walk-out holds")
		T.eq(countPrinted("glyph-leave why=zone"), 1, "the zone leave line")
		T.eq(
			countPrinted("glyph-leave-switch why=lane pick=esc-back-out walk=blocked way=back"),
			1,
			"back along the lane"
		)
		T.eq(orders[#orders].kind, "direct", "a straight move")
		T.ok(orders[#orders].x > botX + 300, "east, toward our base")
		-- 570: a dip of 30. The re-pick leaves out the walk that dipped: the next lane point.
		T.stub.time = t0 + 0.1
		bot._loc = Vector(-1430, 3000, 0)
		Usage.LeaveGlyphedTower()
		T.eq(countPrinted("glyph-leave-switch why=dip pick=esc-back-far"), 1, "the next lane point")
		-- 500: still falling.
		T.stub.time = t0 + 0.2
		bot._loc = Vector(-1500, 3000, 0)
		Usage.LeaveGlyphedTower()
		T.eq(countPrinted("pick=lane-path"), 0, "no lane walk by the engine's path")
		T.eq(countPrinted("why=path-fell"), 0, "so no path to drop")
		for _, order in ipairs(orders) do
			T.eq(order.kind, "direct", "every order straight")
			T.ok(math.abs(order.y - botY) < 1 and order.x > botX, "every order east along the lane line")
		end
		-- The Glyph ends.
		glyphOn = false
		T.stub.time = t0 + 8
		bot._loc = Vector(-900, 3000, 0)
		Usage.LeaveGlyphedTower()
		T.eq(countPrinted("glyph-leave-end"), 1, "the end line")
		T.eq(countPrinted("pathFell="), 0, "no dropped path")
		T.eq(countPrinted("stayIn=0"), 1, "no hold inside the reach")
	end
)

-- #297 Q52 (maintainer 2026-12-29: "go forward or back, never aside of the lane"; "if the bot position is closer
-- toward enemy fountain, then they can walk out of range towards enemy fountain"): the Dire bot stands 600 past the
-- Glyphed Radiant tower on the stub's top lane (west of it, toward the Radiant fountain). The older picks walked him
-- back across the tower by the engine's path; now he walks forward along the lane, straight, and each stall switches
-- to another lane point, never sideways and never the walk that stalled.
T.test("glyph walk-out smoke: past the tower the walk-out goes forward along the lane (#297 Q52)", function()
	local botX, botY = -2600, 3000
	local bot, Usage, tower, orders = walkSetup(botX, botY)
	local glyphOn = true
	function tower:HasModifier(name)
		return glyphOn and name == "modifier_fountain_glyph"
	end
	function bot:GetNearbyTowers(_, enemy)
		return enemy and { tower } or {}
	end
	local t0 = T.stub.time
	Usage.LeaveGlyphedTower()
	local hold = bot._glyphLeaveHold
	T.ok(hold ~= nil, "a walk-out holds")
	T.eq(countPrinted("glyph-leave why=zone"), 1, "the zone leave line")
	T.eq(countPrinted("tx=-2000 ty=3000"), 2, "the zone and switch lines name the tower's spot")
	T.eq(countPrinted("glyph-leave-switch why=lane pick=esc-forward-out walk=clear way=forward"), 1, "forward first")
	T.eq(hold.fallback, "escape", "kept as an escape walk")
	local first = orders[#orders]
	T.eq(first.kind, "direct", "a straight move, no engine path")
	T.ok(first.x < botX - 300 and math.abs(first.y - botY) < 1, "west along the lane, past the reach")
	-- Standing still: the first window starts, then a second with no gain is a stall.
	T.stub.time = t0 + 0.5
	Usage.LeaveGlyphedTower()
	T.stub.time = t0 + 1.6
	Usage.LeaveGlyphedTower()
	T.eq(countPrinted("glyph-leave-switch why=stalled pick=esc-forward-far"), 1, "a lane point a little farther")
	T.ok(orders[#orders].x < first.x and math.abs(orders[#orders].y - botY) < 1, "farther west, still on the lane")
	T.stub.time = t0 + 2.7
	Usage.LeaveGlyphedTower()
	T.stub.time = t0 + 3.8
	Usage.LeaveGlyphedTower()
	T.eq(countPrinted("glyph-leave-switch why=stalled pick=esc-forward-step300"), 1, "then the short step")
	T.eq(countPrinted("same=1"), 0, "never the walk that stalled")
	T.eq(countPrinted("pick=esc-back"), 0, "never back across the tower")
	T.eq(countPrinted("pick=stay"), 0, "never a hold inside the reach")
	for _, order in ipairs(orders) do
		T.ok(math.abs(order.y - botY) < 1, "every order on the lane line (y=3000), none sideways")
	end
	-- The Glyph ends (7 s after the last Glyphed think: GLYPH_STRUCTURE_SECONDS, the stub has no modifier time).
	glyphOn = false
	T.stub.time = t0 + 12
	Usage.LeaveGlyphedTower()
	T.eq(countPrinted("glyph-leave-end"), 1, "the end line")
	T.eq(countPrinted("stayIn=0 switches=3 escMissed=0 escOut=no"), 1, "no hold inside, three switches, never out")
	-- Decision D10: the end line carries the last pick's planned dip and walk (the step300 walk along the lane line).
	T.eq(countPrinted("escOut=no planDip=0 walk=clear"), 1, "the last pick: no planned dip, a clear walk")
end)

-- #297 item 30 (game 369 t=1920: Kunkka about 440 off the lane past the Dire bot T2 took the 200 step from his spot on
-- the lane, 49 nearer the tower than he stood, and fell 133 toward it). The Dire bot stands 500 off the stub's top
-- lane, past the Glyphed tower (583 from it). Every escape goal, the short steps too, ends no nearer the tower than
-- he stands (goalGain= 0 or more), and each switch line names the walks it read (walks=).
T.test("glyph walk-out smoke: off the lane, a short step never ends nearer the tower (#297 item 30)", function()
	local bot, Usage, tower = walkSetup(-2300, 3500)
	function tower:HasModifier(name)
		return name == "modifier_fountain_glyph"
	end
	function bot:GetNearbyTowers(_, enemy)
		return enemy and { tower } or {}
	end
	local t0 = T.stub.time
	Usage.LeaveGlyphedTower()
	T.ok(bot._glyphLeaveHold ~= nil, "a walk-out holds")
	-- Standing still: each second with no gain is a stall, and the next lane point is picked.
	for i = 1, 6 do
		T.stub.time = t0 + 0.5 + (i - 1) * 1.1
		Usage.LeaveGlyphedTower()
	end
	-- 500 off the lane both steps land on the first lane point whose walk dips 25 or less: one walk, step300.
	T.eq(countPrinted("glyph-leave-switch why=stalled pick=esc-forward-step300"), 1, "the short step is reached")
	T.eq(countPrinted("pick=esc-forward-step200"), 0, "no second name for the same lane point")
	local switches, worst, goals = 0, nil, {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "glyph-leave-switch", 1, true) then
			switches = switches + 1
			local gain = tonumber(string.match(line, "goalGain=(%-?%d+)"))
			T.ok(gain ~= nil, "goalGain= printed")
			T.ok(string.find(line, "walks=forward-", 1, true) ~= nil, "walks= names the walks read")
			if gain ~= nil and (worst == nil or gain < worst) then
				worst = gain
			end
			if string.find(line, "step=yes", 1, true) then
				local dip = tonumber(string.match(line, "planDip=(%-?%d+)"))
				T.ok(dip ~= nil and dip <= 25, "a step's walk dips 25 or less: " .. tostring(dip))
			end
			if string.find(line, "cycle=no", 1, true) then
				local gx, gy = string.match(line, "gx=(%-?%d+) gy=(%-?%d+)")
				local goal = gx ~= nil and (gx .. "," .. gy) or nil
				T.ok(goal ~= nil and goals[goal] == nil, "every pick before the cycle is another goal")
				goals[goal or "-"] = true
			end
		end
	end
	T.ok(switches >= 3, "out, far, step300")
	T.ok(worst ~= nil and worst >= 0, "no goal nearer the tower than the bot: " .. tostring(worst))
end)
