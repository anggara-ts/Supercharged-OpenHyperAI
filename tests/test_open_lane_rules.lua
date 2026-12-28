-- bots/lib/systems/open_lane_rules.lua (#614, maintainer 2026-12-28, goodnight questions 16 and 8): the open-lane switch
-- on the enemy high ground (neighbouring lanes only) and the wait back from the rim while the go waits for a far ally.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/open_lane_rules")
end

-- A lane read: kind "t3" / "rax" / nil, T2 down, seen and not protected unless said.
local function lane(kind, opts)
	opts = opts or {}
	local info = { kind = kind, t2Down = opts.t2Down ~= false, seen = opts.seen ~= false, dist = opts.dist or 3000 }
	info.protected = opts.protected == true
	return info
end

T.test("open lane: mid is next to top and bot, top and bot only to mid", function()
	local R = rules()
	T.eq(R.IsNeighbour(1, 2), true)
	T.eq(R.IsNeighbour(3, 2), true)
	T.eq(R.IsNeighbour(2, 1), true)
	T.eq(R.IsNeighbour(2, 3), true)
	T.eq(R.IsNeighbour(1, 3), false, "top to bot crosses the base")
	T.eq(R.IsNeighbour(3, 1), false, "bot to top crosses the base")
	T.eq(R.IsNeighbour(2, 2), false)
end)

T.test("open lane: the triggers", function()
	local R = rules()
	T.eq(R.Trigger({ currentDone = true }), "lane-done")
	T.eq(R.Trigger({ currentT3 = true, neighbourOpen = true }), "t3-stands")
	T.eq(R.Trigger({ currentT3 = true, neighbourOpen = false }), nil, "nothing open next to it")
	T.eq(R.Trigger({ currentT3 = false, neighbourOpen = true }), nil, "the current lane is open itself")
end)

-- Game 276 43:50: the push on the mid T3 (standing), the top T3 down and its barracks standing.
T.test("open lane: the mid T3 stands and the top barracks is open: switch to top (game 276 43:50)", function()
	local R = rules()
	local lanes = { lane("rax"), lane("t3"), lane(nil) }
	local pick, why = R.Pick({ current = 2, trigger = "t3-stands", atHg = 4, targetHp = 1, lanes = lanes })
	T.eq(pick, 1)
	T.eq(why, "ok")
end)

T.test("open lane: no switch while the target is being finished or the group is not on their high ground", function()
	local R = rules()
	local lanes = { lane("rax"), lane("t3"), lane(nil) }
	T.eq(
		select(2, R.Pick({ current = 2, trigger = "t3-stands", atHg = 4, targetHp = 0.4, lanes = lanes })),
		"finishing"
	)
	T.eq(select(2, R.Pick({ current = 2, trigger = "t3-stands", atHg = 1, targetHp = 1, lanes = lanes })), "not-at-hg")
	T.eq(select(2, R.Pick({ current = 2, atHg = 4, lanes = lanes })), "no-trigger")
end)

-- Maintainer 2026-12-28: "if the case is bottom lane barracks down and mid lane t2 is not down yet, do not cross to top
-- lane t3. back off instead and do other things".
T.test("open lane: bot barracks down, mid T2 up: no cross to the top T3, back off", function()
	local R = rules()
	local lanes = { lane("t3"), lane("t3", { t2Down = false }), lane(nil) }
	local pick, why = R.Pick({ current = 3, trigger = "lane-done", atHg = 4, lanes = lanes })
	T.eq(pick, nil)
	T.eq(why, "t2-up")
	T.eq(R.BackOff("lane-done", why), true)
	-- Mid's T2 down: mid's T3 is the next step.
	lanes[2] = lane("t3")
	T.eq(R.Pick({ current = 3, trigger = "lane-done", atHg = 4, lanes = lanes }), 2)
end)

T.test("open lane: a barracks lane before a T3 lane, then the nearest", function()
	local R = rules()
	local lanes = { lane("t3", { dist = 1000 }), lane(nil), lane("rax", { dist = 4000 }) }
	T.eq(R.Pick({ current = 2, trigger = "lane-done", atHg = 3, lanes = lanes }), 3, "the barracks first")
	lanes[3] = lane("t3", { dist = 4000 })
	T.eq(R.Pick({ current = 2, trigger = "lane-done", atHg = 3, lanes = lanes }), 1, "two T3s: the nearer")
end)

T.test("open lane: only a seen, unprotected building is taken", function()
	local R = rules()
	local lanes = { lane("rax", { protected = true }), lane("t3"), lane(nil) }
	local pick, why = R.Pick({ current = 2, trigger = "t3-stands", atHg = 4, lanes = lanes })
	T.eq(pick, nil)
	T.eq(why, "protected")
	lanes[1] = lane("rax", { seen = false })
	T.eq(select(2, R.Pick({ current = 2, trigger = "t3-stands", atHg = 4, lanes = lanes })), "unseen")
	-- With the current T3 standing another lane's T3 is not worth the walk.
	lanes[1] = lane("t3")
	lanes[3] = lane("t3")
	T.eq(select(2, R.Pick({ current = 2, trigger = "t3-stands", atHg = 4, lanes = lanes })), "t3-not-open")
end)

T.test("open lane: the back-off is for a fallen lane only, not for a group away from their high ground", function()
	local R = rules()
	T.eq(R.BackOff("lane-done", "protected"), true)
	T.eq(R.BackOff("lane-done", "not-at-hg"), false)
	T.eq(R.BackOff("lane-done", "ok"), false)
	T.eq(R.BackOff("t3-stands", "t2-up"), false)
end)

-- Game 284 (build be2e58c): t=2969 `strength-end why=open-lane-back-off ... alive=5/2` in a dead3 window, t=3703
-- `... alive=5/0` in a dead2 window; the push went on and Dire won at t=3727. Those are reasons to stay.
T.test("open lane: no back-off with 2 or fewer of them alive or our advantage window on (game 284)", function()
	local R = rules()
	local backOff, why = R.BackOff("lane-done", "unseen", { aliveThem = 2, windowOn = true })
	T.eq(backOff, false)
	T.eq(why, "enemy-few", "t=2969: 2 alive")
	backOff, why = R.BackOff("lane-done", "unseen", { aliveThem = 0, windowOn = true })
	T.eq(backOff, false)
	T.eq(why, "enemy-few", "t=3703: a wipe")
	backOff, why = R.BackOff("lane-done", "t2-up", { aliveThem = 4, windowOn = true })
	T.eq(backOff, false)
	T.eq(why, "window", "an advantage window runs")
	backOff, why = R.BackOff("lane-done", "t2-up", { aliveThem = 3, windowOn = false })
	T.eq(backOff, true, "3 alive, no window: back off")
	T.eq(why, "back-off")
	-- Not a back-off case at all: no stay reason either.
	T.eq(select(2, R.BackOff("lane-done", "ok", { aliveThem = 1 })), nil)
	T.eq(R.STAY_ALIVE, 2)
end)

T.test("open lane: a back-off lasts 15 s and ends when the push may stay again", function()
	local R = rules()
	T.eq(R.BackOffLive({ age = 0, aliveThem = 5, windowOn = false }), true)
	T.eq(R.BackOffLive({ age = 15, aliveThem = 3, windowOn = false }), true)
	T.eq(select(2, R.BackOffLive({ age = 16, aliveThem = 5, windowOn = false })), "timeout")
	T.eq(select(2, R.BackOffLive({ age = 5, aliveThem = 2, windowOn = false })), "enemy-few")
	T.eq(select(2, R.BackOffLive({ age = 5, aliveThem = 4, windowOn = true })), "window")
	T.eq(select(2, R.BackOffLive(nil)), "none")
	T.ok(R.BACK_OFF_SECONDS <= 20, "under the strength window's 20 s cooldown")
end)

T.test("open lane: a switch is held 30s and lives while its building stands unprotected", function()
	local R = rules()
	local record = { lane = 1, at = 100 }
	T.eq(R.Held(record, 100), true)
	T.eq(R.Held(record, 130), true)
	T.eq(R.Held(record, 131), false)
	T.eq(R.Held(nil, 100), false)
	T.eq(R.Live(record, true, true, false), true)
	T.eq(select(2, R.Live(record, false, false, false)), "down")
	T.eq(select(2, R.Live(record, true, true, true)), "protected")
	T.eq(R.Live(record, true, false, true), true, "unseen keeps the last answer")
	T.eq(select(2, R.Live(nil, true, true, false)), "none")
end)

-- Game 276 41:03: `hg-ready-hold why=hg-not-ready lane=2 n=5 far=1`.
T.test("open lane: a go held for a far ally switches when it can, else waits back (game 276 41:03)", function()
	local R = rules()
	T.eq(R.HgWait({ holding = true, far = 1, switched = true }), "switch")
	T.eq(R.HgWait({ holding = true, far = 1, switched = false }), "back")
	T.eq(R.HgWait({ holding = true, far = 0 }), nil, "together (a hold for HP is not this rule)")
	T.eq(R.HgWait({ holding = false, far = 1 }), nil)
	T.eq(R.WAIT_BACK, 1600)
end)

T.test("open lane: the reader runs on the stub (no base buildings, nobody on their high ground)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local OpenLane = require(GetScriptDirectory() .. "/lib/systems/open_lane")
	local bot = GetBot()
	local pick, _, _, trigger, why = OpenLane.Pick(bot, 2, nil, "strength")
	T.eq(pick, nil)
	T.eq(trigger, "lane-done")
	T.eq(why, "not-at-hg")
	T.eq(OpenLane.Target(2, bot), nil)
	T.eq(OpenLane.WalkThink(bot, 2), false)
	T.eq(OpenLane.HgWaitThink(bot, 2, { ok = true, far = 0 }), false)
end)

-- Radiant bots, three of them on Dire's high ground (within 5000 of Dire's fountain), Dire's mid T3 standing, the top
-- T2 and T3 down and the top ranged barracks standing (game 276 43:50, mirrored).
local function baseScene(withTopBarracks)
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", time = 2630 })
	local Stub = T.stub
	for i = 1, 3 do
		Stub.teams[TEAM_RADIANT][i]._loc = Vector(4500 + i * 50, 4000, 0)
	end
	Stub.towers[TEAM_DIRE][TOWER_MID_3] = Stub.newUnit({
		name = "npc_dota_badguys_tower3_mid",
		team = TEAM_DIRE,
		loc = Vector(4000, 3500, 0),
		hero = false,
	})
	-- A T4 stands (with both down the switch is off: OpenLaneRules.Live / Pick "fort").
	Stub.towers[TEAM_DIRE][TOWER_BASE_1] = Stub.newUnit({
		name = "npc_dota_badguys_tower4",
		team = TEAM_DIRE,
		loc = Vector(5300, 4700, 0),
		hero = false,
	})
	local barracks = Stub.newUnit({
		name = "npc_dota_badguys_range_rax_top",
		team = TEAM_DIRE,
		loc = Vector(6000, 1500, 0),
		hero = false,
	})
	GetBarracks = function(team, id)
		if withTopBarracks and team == TEAM_DIRE and id == BARRACKS_TOP_RANGED then
			return barracks
		end
		return nil
	end
	return bot, barracks
end

T.test("open lane: the reader switches to the open top barracks and walks there (game 276 43:50)", function()
	local bot, barracks = baseScene(true)
	local OpenLane = require(GetScriptDirectory() .. "/lib/systems/open_lane")
	local pick, target, kind, trigger, why = OpenLane.Pick(bot, 2, 1, "strength")
	T.eq(trigger, "t3-stands")
	T.eq(why, "ok")
	T.eq(pick, 1)
	T.eq(target, barracks)
	T.eq(kind, "rax")
	T.eq(OpenLane.Target(1, bot), barracks)
	T.eq(OpenLane.Record(TEAM_RADIANT).from, 2)
	-- A second ask within the hold gives nothing.
	T.eq(select(5, OpenLane.Pick(bot, 2, 1, "strength")), "held")
	-- The bot on their high ground walks to it (2700 away).
	T.eq(OpenLane.WalkThink(bot, 1), true)
	-- The held go on mid: the switch the team made from mid sends the bot to the barracks.
	T.eq(OpenLane.HgWaitThink(bot, 2, { ok = false, far = 1, n = 3 }), true)
	-- The window that took it ends: so does the switch.
	OpenLane.EndRecord(TEAM_RADIANT, 1, "window-end")
	T.eq(OpenLane.Target(1, bot), nil)
	local printed = table.concat(T.stub.printed, "\n")
	T.ok(string.find(printed, "open-lane-switch lane=1 was=2", 1, true) ~= nil, "switch line")
	T.ok(string.find(printed, "open-lane-read lane=1 building=badguys_range_rax_top", 1, true) ~= nil, "read line")
	T.ok(string.find(printed, "open-lane-end why=window-end", 1, true) ~= nil, "end line")
end)

T.test("open lane: a held go with no open lane next to it waits back from the rim (game 276 41:03)", function()
	local bot = baseScene(false)
	local OpenLane = require(GetScriptDirectory() .. "/lib/systems/open_lane")
	T.eq(OpenLane.HgWaitThink(bot, 2, { ok = false, far = 1, n = 5 }), true)
	local spot, anchor = OpenLane.WaitSpot(TEAM_RADIANT, 2)
	T.ok(spot ~= nil, "a wait spot")
	T.ok(math.sqrt((spot.x - anchor.x) ^ 2 + (spot.y - anchor.y) ^ 2) >= 1600, "1600+ back from the rim")
	T.ok(string.find(table.concat(T.stub.printed, "\n"), "hg-wait-back lane=2 far=1", 1, true) ~= nil, "wait line")
	-- Together: nothing here.
	T.eq(OpenLane.HgWaitThink(bot, 2, { ok = false, far = 0, n = 5 }), false)
end)

T.test("open lane: a back-off walks our bots off their high ground, and ends on a stay reason or after 15 s", function()
	local bot = baseScene(false)
	local OpenLane = require(GetScriptDirectory() .. "/lib/systems/open_lane")
	T.eq(OpenLane.BackOffThink(bot, false), false, "no back-off running")
	T.eq(OpenLane.EnemiesAlive(), 5)
	OpenLane.StartBackOff(TEAM_RADIANT, 2, "t2-up", 5, bot)
	T.eq(OpenLane.BackOffThink(bot, false), true, "on their high ground: walks off")
	T.ok(OpenLane.BackingOff(bot, false) ~= nil, "the desire floor reads it")
	T.eq(OpenLane.BackOffRunning(TEAM_RADIANT), true)
	-- Our advantage window opens: the back-off ends, the push may go on.
	T.eq(OpenLane.BackOffThink(bot, true), false)
	T.eq(OpenLane.BackingOff(bot, false), nil, "ended once")
	-- Two of them die: ends too.
	OpenLane.StartBackOff(TEAM_RADIANT, 2, "unseen", 5, bot)
	for i = 1, 3 do
		T.stub.teams[TEAM_DIRE][i]._alive = false
	end
	T.eq(OpenLane.EnemiesAlive(), 2)
	T.eq(OpenLane.BackOffThink(bot, false), false)
	for i = 1, 3 do
		T.stub.teams[TEAM_DIRE][i]._alive = true
	end
	-- A bot that was never on their high ground in this back-off is not moved; one that was keeps walking to the
	-- back-off spot (past their high ground) once off it, so it does not stop on the line; it times out after 15 s.
	T.stub.time = T.stub.time + 1
	OpenLane.StartBackOff(TEAM_RADIANT, 2, "protected", 5, bot)
	local onHg = bot._loc
	bot._loc = Vector(-2000, -2000, 0)
	T.eq(OpenLane.BackOffThink(bot, false), false, "never on their high ground: left alone")
	bot._loc = onHg
	T.eq(OpenLane.BackOffThink(bot, false), true, "on it: walks off")
	bot._loc = Vector(-2000, -2000, 0)
	T.eq(OpenLane.BackOffThink(bot, false), true, "off it: keeps walking to the spot")
	local spot = OpenLane.BackOffSpot(TEAM_RADIANT, 2)
	local fountain = Vector(6982, 6422, 0) -- Utils.DireFountainTpPoint
	T.ok(math.sqrt((spot.x - fountain.x) ^ 2 + (spot.y - fountain.y) ^ 2) >= 5000, "the spot is off their high ground")
	bot._loc = onHg
	T.stub.time = T.stub.time + 16
	T.eq(OpenLane.BackOffThink(bot, false), false, "timed out")
	local printed = table.concat(T.stub.printed, "\n")
	T.ok(string.find(printed, "open-lane-back-off lane=2 pick=t2-up alive=5", 1, true) ~= nil, "start line")
	T.ok(string.find(printed, "open-lane-back-walk lane=2", 1, true) ~= nil, "walk line")
	T.ok(string.find(printed, "open-lane-back-off-end why=window lane=2", 1, true) ~= nil, "window end line")
	T.ok(string.find(printed, "open-lane-back-off-end why=enemy-few lane=2", 1, true) ~= nil, "enemy-few end line")
	T.ok(string.find(printed, "open-lane-back-off-end why=timeout lane=2", 1, true) ~= nil, "timeout end line")
end)

-- Game 290 (build f8ada09): t=3104 the dead3 window's target fell, the bot T3 was unseen and the window took the mid T4;
-- t=3106 the strength window switched 2 -> 3 to the bot T3 while the window held the group on the T4 (2275 of 2600
-- HP, 0.87; npc_units.txt 2026-12-11 StatusHealth 2600) until 3134, and the first hit on the T3 came at 3145.
T.test("open lane: an advantage window follows a switch that left its lane (game 290 t=3106)", function()
	local R = rules()
	local s = { current = 2, recordFrom = 2, recordLane = 3, live = true, targetHp = 2275 / 2600, baseFirst = false }
	T.eq(R.WindowFollow(s), true, "the T4 at 0.87: follow to the bot T3")
	s.targetHp = nil
	T.eq(R.WindowFollow(s), true, "an unseen target: follow")
	s.targetHp = 0.35
	T.eq(select(2, R.WindowFollow(s)), "finishing", "the T4 at 0.35 (its HP at 3144): finish it first")
	s.targetHp = 0.87
	s.baseFirst = true
	T.eq(select(2, R.WindowFollow(s)), "base-first", "a T4 base-first picked because it fits: keep it")
	s.baseFirst = false
	s.live = false
	T.eq(select(2, R.WindowFollow(s)), "none", "the switch's building is down or protected again")
	s.live = true
	-- t=3043: the window made the switch itself (lane 1 -> 2) and is on lane 2 already; a switch from lane 1 does not
	-- move a window on lane 3.
	T.eq(select(2, R.WindowFollow({ current = 2, recordFrom = 1, recordLane = 2, live = true })), "other-lane")
	T.eq(select(2, R.WindowFollow({ current = 3, recordFrom = 1, recordLane = 2, live = true })), "other-lane")
	T.eq(select(2, R.WindowFollow(nil)), "none")
end)

-- Game 294 (build 84615b8): t=4650 the wipe window switched 2 -> 3 to the bot T3; within 1600 of it (Puck about 1570 at
-- t=4670) the push's own pick took the nearer T4 (t4-direct-hit 4672) and the T3 took no hit before the window ended
-- at 4685. Near the switch's building it is the target; farther the bot still walks (open-lane-walk 1604 / 1605).
T.test("open lane: near the switch's building it is the push target (game 294 t=4670)", function()
	local R = rules()
	T.eq(R.WALK_NEAR, 1600)
	T.eq(R.NearTarget({ live = true, attackable = true, dist = 1570 }), true, "Puck at about 1570: the bot T3")
	T.eq(R.NearTarget({ live = true, attackable = true, dist = 1604 }), false, "Primal Beast at 1604: still walks")
	T.eq(R.NearTarget({ live = true, attackable = false, dist = 900 }), false, "the building can't be hit now")
	T.eq(R.NearTarget({ live = false, attackable = true, dist = 900 }), false, "the switch ended")
	T.eq(R.NearTarget(nil), false)
end)

-- Game 301 (build f61a093): t=3181 Dire's window on mid (both mid barracks down, the T4 at 2031 of 2600 HP and being
-- hit) switched 2 -> 1 to the top T3 (seen, unprotected, dist 1888, atHg 5, creeps900 0, creepsHg 1, enemyT4 yes); the
-- T3 took no hit (1774 HP until the window ended 41 s later). Game 290 t=3043 (creeps900 8) fell 14 s after its switch.
T.test("open lane: a lane-done switch skips a T3 with no creeps of ours while a T4 stands (game 301 t=3181)", function()
	local R = rules()
	local top = lane("t3", { dist = 1888 })
	top.creeps900 = 0
	local lanes = { top, lane(nil), lane("t3", { t2Down = false }) }
	local s = { current = 2, trigger = "lane-done", atHg = 5, lanes = lanes, enemyT4 = true }
	local pick, why = R.Pick(s)
	T.eq(pick, nil, "no switch: the T4 stays the next building")
	T.eq(why, "t3-no-creeps")
	T.eq(R.BackOff("lane-done", why, { aliveThem = 3 }), false, "not a back-off: the window chains on to the T4")
	-- With our creeps at it (game 290 t=3043, creeps900 8) it still switches.
	top.creeps900 = 8
	T.eq(R.Pick(s), 1)
	-- No T4 standing: the Ancient is open, no switch at all (game 302).
	top.creeps900 = 0
	s.enemyT4 = false
	T.eq(select(2, R.Pick(s)), "fort")
	-- A barracks lane with no creeps of ours is not affected (a barracks does not shoot).
	s.enemyT4 = true
	local rax = lane("rax", { dist = 1888 })
	rax.creeps900 = 0
	s.lanes = { rax, lane(nil), lane(nil) }
	T.eq(R.Pick(s), 1)
	-- The T3-stands trigger never takes a T3 (t3-not-open, as before).
	s.trigger, s.lanes = "t3-stands", lanes
	T.eq(select(2, R.Pick(s)), "t3-not-open")
end)

-- Game 302 (build f78b641): t=4217 the window switched 2 -> 3 to the bot T3 (dist 1906, atHg 5, creeps900 0); the last
-- T4 fell at 4218.8 and the window read the fort (window-target why=no-t4), but the switch stood until the strength
-- window timed out at 4257 (bots between open-lane-walk 1612-2357 and fort-window-skip, the Ancient 1.00 -> 0.36).
T.test("open lane: the switch ends when both T4s fall, and the strength window chains on (game 302 t=4219)", function()
	local R = rules()
	local record = { lane = 3, from = 2, at = 4217 }
	T.eq(R.Live(record, true, true, false, 4218, true), true, "t=4218: a T4 stands")
	local live, why = R.Live(record, true, true, false, 4219, false)
	T.eq(live, false)
	T.eq(why, "fort", "t=4219: both T4s down")
	T.eq(R.Live(record, true, true, false, 4219, nil), true, "not read: as before")
	T.eq(select(2, R.Live(record, false, false, false, 4219, false)), "down", "the building itself fell first")
	local lanes = { lane(nil), lane(nil), lane("t3", { dist = 1906 }) }
	T.eq(select(2, R.Pick({ current = 2, trigger = "lane-done", atHg = 5, lanes = lanes, enemyT4 = false })), "fort")
	local Strength = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	T.eq(Strength.Cooldown("open-lane-fort"), Strength.Cooldown("building-down"), "5 s, as after a fallen building")
end)
