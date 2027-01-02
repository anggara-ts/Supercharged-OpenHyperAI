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
-- hit) switched 2 -> 1 to the top T3 (seen, unprotected, dist 1888, atHg 5, creeps900 0, creepsHg 1, enemyT4 yes; 2 of
-- them dead, window=dead2+aegis; base-first-check t=3169: hpLeft 8804 with the Ancient's 4500, dmg5s 2367). The
-- maintainer (2026-12-28): the switch goes ("bringing down t4s is harder than t3+barracks"), with a creep of ours in their
-- base from any lane ("as long as our creeps in enemy base, even if the creeps is from different lane"); the T4s only
-- with 4 or more dead whose respawn covers taking them ("we can go t4 if 4 enemies down and death timer is enough").
T.test(
	"open lane: a lane-done switch to a creepless T3 goes with our creeps in their base (game 301 t=3181)",
	function()
		local R = rules()
		local top = lane("t3", { dist = 1888 })
		top.creeps900 = 0
		local lanes = { top, lane(nil), lane("t3", { t2Down = false }) }
		local window = R.T4DeadWindow({ dead = 2, nthLeft = nil, t4Hp = 8804 - 4500, dps = 2367 / 5, covered = 2 })
		T.eq(window.stay, false, "2 dead: not the T4 window")
		T.eq(window.why, "few-dead")
		local s = {
			current = 2,
			trigger = "lane-done",
			atHg = 5,
			lanes = lanes,
			enemyT4 = true,
			creepsHg = 1,
			t4Window = window,
		}
		local pick, why = R.Pick(s)
		T.eq(pick, 1, "the switch to the top T3 goes")
		T.eq(why, "ok")
		-- No creep of ours anywhere in their base (game 301 t=3016 read creepsHg=0): no switch, and nothing to take in
		-- their base: a back-off (the maintainer, 2026-12-28: "do not wait, back off"), with the usual stays.
		s.creepsHg = 0
		pick, why = R.Pick(s)
		T.eq(pick, nil)
		T.eq(why, "no-creeps-in-base")
		T.eq(select(2, R.BackOff("lane-done", why, { aliveThem = 3, windowOn = false })), "back-off")
		T.eq(
			select(2, R.BackOff("lane-done", why, { aliveThem = 3, windowOn = true })),
			"window",
			"our window on: stays"
		)
		T.eq(select(2, R.BackOff("lane-done", why, { aliveThem = 2, windowOn = false })), "enemy-few")
		-- A protected (or unseen) T3 still answers first, and backs off as before.
		top.protected = true
		T.eq(select(2, R.Pick(s)), "protected")
		top.protected = false
		top.seen = false
		T.eq(select(2, R.Pick(s)), "unseen")
		top.seen = true
		-- creepsHg not read: allowed. A barracks lane is not affected (a barracks does not shoot).
		s.creepsHg = nil
		T.eq(R.Pick(s), 1)
		s.creepsHg = 0
		local rax = lane("rax", { dist = 1888 })
		s.lanes = { rax, lane(nil), lane(nil) }
		T.eq(R.Pick(s), 1)
		-- The T3-stands trigger never takes a T3 (t3-not-open, as before).
		s.creepsHg, s.trigger, s.lanes = 1, "t3-stands", lanes
		T.eq(select(2, R.Pick(s)), "t3-not-open")
		-- No T4 standing: the Ancient is open, no switch at all (game 302).
		s.trigger, s.enemyT4 = "lane-done", false
		T.eq(select(2, R.Pick(s)), "fort")
	end
)

-- The T4 exception: 4 of them dead, the 4th longest respawn 40 s; game 301's T4 HP (4304) and damage (2367 per 5 s):
-- 4304 / 473.4 + 6 = 15.1 s <= 0.75 * 40. The done lane stays on its T4.
T.test("open lane: with 4 dead long enough to take the T4s a done lane stays on them", function()
	local R = rules()
	T.eq(R.STAY_DEAD, 4)
	local read = { dead = 4, nthLeft = 40, t4Hp = 4304, dps = 2367 / 5, covered = 2 }
	local window = R.T4DeadWindow(read)
	T.eq(window.stay, true)
	T.eq(window.why, "ok")
	T.near(window.t4Secs, 15.1, 0.1)
	local top = lane("t3", { dist = 1888 })
	local s = { current = 2, trigger = "lane-done", atHg = 5, lanes = { top, lane(nil), lane(nil) }, enemyT4 = true }
	s.creepsHg, s.t4Window = 1, window
	local pick, why = R.Pick(s)
	T.eq(pick, nil)
	T.eq(why, "t4-dead-window")
	-- A barracks next door waits too: the T4s are the step to their Ancient.
	s.lanes = { lane("rax", { dist = 1500 }), lane(nil), lane(nil) }
	T.eq(select(2, R.Pick(s)), "t4-dead-window")
	-- Too short: the 4th respawn in 18 s (15.1 > 13.5), or 3 dead, or no damage read, or no T4 covered: the switch goes.
	read.nthLeft = 18
	T.eq(R.T4DeadWindow(read).why, "short")
	s.t4Window = R.T4DeadWindow(read)
	T.eq(R.Pick(s), 1)
	read.nthLeft = 40
	read.dead = 3
	T.eq(R.T4DeadWindow(read).why, "few-dead")
	read.dead, read.dps = 4, nil
	T.eq(R.T4DeadWindow(read).why, "no-damage")
	read.dps, read.covered = 2367 / 5, 0
	T.eq(R.T4DeadWindow(read).why, "backdoor")
	-- Only a done lane: the T3-stands trigger does not read the window.
	s.t4Window = R.T4DeadWindow({ dead = 5, nthLeft = 60, t4Hp = 2600, dps = 500, covered = 1 })
	s.trigger = "t3-stands"
	T.eq(R.Pick(s), 1)
end)

-- A creepless T3 (creeps900 0) needs the group able to take it (the maintainer, 2026-12-28: "agree to your idea for
-- creepless t3"): OpenLaneRules.T3TakeOk, #327's tower damage check, no backdoor regen (our creeps in their base keep it
-- off). Fails: a back-off, unless the T4 dead window holds first. With creeps near the T3 it is not read.
T.test("open lane: a creepless T3 switch needs the group to take it, else T4 window or back-off", function()
	local R = rules()
	-- Five heroes at 550/s after its armour: 2500 / 550 = 4.5 s, 85/s of its hits over 5 = 77 each, under 0.6 x 2000.
	local strong = { towerHp = 2500, groupDps = 550, heroes = 5, towerDps = 85, health = 2000 }
	local ok, fallSecs, taken = R.T3TakeOk(strong)
	T.eq(ok, true)
	T.near(fallSecs, 4.55, 0.01)
	T.near(taken, 77.3, 0.1)
	-- Two heroes at 75/s (the group damage #327's hold read in game 301): 33 s, 1417 each, over 0.6 x 1000.
	local weak = { towerHp = 2500, groupDps = 75, heroes = 2, towerDps = 85, health = 1000 }
	T.eq(R.T3TakeOk(weak), false)
	T.eq(R.T3TakeOk({ towerHp = 2500, groupDps = 0, heroes = 3, towerDps = 85, health = 2000 }), false, "no damage")
	T.eq(R.T3TakeOk(nil), false)
	local top = lane("t3", { dist = 1888 })
	top.creeps900, top.take = 0, strong
	local s = { current = 2, trigger = "lane-done", atHg = 5, lanes = { top, lane(nil), lane(nil) }, enemyT4 = true }
	s.creepsHg = 1
	T.eq(R.Pick(s), 1, "the group takes it: the switch goes")
	top.take = weak
	local pick, why = R.Pick(s)
	T.eq(pick, nil)
	T.eq(why, "t3-no-creeps-damage")
	T.eq(select(2, R.BackOff("lane-done", why, { aliveThem = 3, windowOn = false })), "back-off")
	T.eq(select(2, R.BackOff("lane-done", why, { aliveThem = 2, windowOn = false })), "enemy-few", "the usual stay")
	-- 4+ dead long enough for the T4s: the T4 first (before any candidate).
	s.t4Window = R.T4DeadWindow({ dead = 4, nthLeft = 40, t4Hp = 4304, dps = 2367 / 5, covered = 2 })
	T.eq(select(2, R.Pick(s)), "t4-dead-window")
	s.t4Window = nil
	-- No creeps in their base answers first; creeps near the T3: the take is not read.
	s.creepsHg = 0
	T.eq(select(2, R.Pick(s)), "no-creeps-in-base")
	s.creepsHg = 3
	top.creeps900 = 1
	T.eq(R.Pick(s), 1, "creeps at the T3: as before")
end)

-- Headless game 305 (build 46143ff) t=2897: in a wipe window (advantage-push dead=5 at 2895, respawnLeft=7, dead3 by
-- 2903) the window switched 2 -> 3 to the bot T3 (creeps900 1, creepsHg 9). The T4s: hpLeft 5866 with the Ancient's 666,
-- dmg5s 1678 (base-first-check t=2900, need=23 window=16). The 4th respawn about 6 s away: 5200 / 335.6 + 6 = 21.5 s >
-- 0.75 x 6, so the T4 window does not hold and the switch goes.
T.test("open lane: a wipe whose 4th respawn is near does not keep a done lane on its T4s (game 305 t=2897)", function()
	local R = rules()
	local window = R.T4DeadWindow({ dead = 4, nthLeft = 6, t4Hp = 5866 - 666, dps = 1678 / 5, covered = 2 })
	T.eq(window.stay, false)
	T.eq(window.why, "short")
	T.near(window.t4Secs, 21.5, 0.1)
	local bot3 = lane("t3", { dist = 2134 })
	bot3.creeps900 = 1
	local s = { current = 2, trigger = "lane-done", atHg = 4, lanes = { lane(nil), lane(nil), bot3 }, enemyT4 = true }
	s.creepsHg, s.t4Window = 9, window
	T.eq(R.Pick(s), 3)
	-- The same wipe 5 s earlier with long timers (wisp 50 s, invoker 65 s): 4 left for 40 s holds the T4s.
	s.t4Window = R.T4DeadWindow({ dead = 5, nthLeft = 40, t4Hp = 5200, dps = 1678 / 5, covered = 2 })
	T.eq(select(2, R.Pick(s)), "t4-dead-window")
end)

-- Headless game 305 (build 46143ff) t=3113: Sniper's Glyph ended the switch to goodguys_range_rax_bot 3 s after it was
-- made (open-lane-end why=protected). A Glyph is logged, not protection: the push waits it out.
T.test("open lane: a Glyph does not count as protection (game 305 t=3113)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local OpenLane = require(GetScriptDirectory() .. "/lib/systems/open_lane")
	local rax = T.stub.newUnit({
		name = "npc_dota_goodguys_range_rax_bot",
		team = TEAM_RADIANT,
		loc = Vector(0, 0, 0),
		hero = false,
	})
	local mods = { modifier_fountain_glyph = true }
	rax.HasModifier = function(_, name)
		return mods[name] == true
	end
	local read = OpenLane.ProtectionRead(rax)
	T.eq(read.seen, true)
	T.eq(read.glyph, true)
	T.eq(read.on, false, "the Glyph alone")
	mods.modifier_backdoor_protection_active = true
	T.eq(OpenLane.ProtectionRead(rax).on, true, "a backdoor read still is")
end)

-- Headless game 305 (build 46143ff) t=3110: four of ours at the lane-2 T4 at 883 of 2600 HP (finish-tower-check
-- dmg5s=4275 allies=4, real=0 at 3109 as they had just started, two on step=hit-target at 3110; alive=5/2) when the held
-- go switched them to the bottom ranged barracks. The maintainer (2026-12-28): "if the group can bring t4 down safely,
-- then continue before switching". 883 / (4275 / 5) = 1.0 s: finishing, no switch.
T.test("open lane: a group finishing a T4 it can take safely does not switch (game 305 t=3110)", function()
	local R = rules()
	local read = { hp = 883, allies = 4, hitting = 2, estimate5s = 4275, real5s = 0, enemiesComing = false }
	local finishing, fallSecs = R.FinishT4(read)
	T.eq(finishing, true)
	T.near(fallSecs, 1.03, 0.01)
	-- Once measured, the smaller read counts: 883 HP losing 300 per 5 s is 14.7 s, over FINISH_T4_SECS (10).
	read.real5s = 300
	finishing, fallSecs = R.FinishT4(read)
	T.eq(finishing, false)
	T.near(fallSecs, 14.7, 0.1)
	read.real5s = 2000
	T.eq(R.FinishT4(read), true, "2000 per 5 s: 2.2 s")
	-- Not safe with every enemy alive and about as many coming (the finish rule's own refusal).
	read.enemiesComing = true
	T.eq(R.FinishT4(read), false)
	read.enemiesComing = false
	-- No fixed HP line: a full T4 with a strong group falls in 2600 / (7000 / 5) = 1.9 s.
	T.eq(R.FinishT4({ hp = 2600, allies = 5, hitting = 3, estimate5s = 7000 }), true)
	-- Nobody hitting it yet, one hero alone, or no damage read: not finishing.
	T.eq(R.FinishT4({ hp = 883, allies = 4, hitting = 0, estimate5s = 4275 }), false)
	T.eq(R.FinishT4({ hp = 883, allies = 1, hitting = 1, estimate5s = 4275 }), false)
	T.eq(R.FinishT4({ hp = 883, allies = 3, hitting = 1, estimate5s = 0 }), false)
	T.eq(R.FinishT4(nil), false)
end)

-- Which skips back off (the maintainer, 2026-12-28: "'otherwise back off' is when the team has noting to do in enemy
-- base. do not wait, back off. the wait made them caught by magnus or group damager"): a done lane with nothing it can
-- take in their base backs off; a skip that leaves the group a live target keeps it.
T.test("open lane: a done lane with nothing to take in their base backs off, a live target keeps it", function()
	local R = rules()
	for _, why in ipairs({ "protected", "unseen", "t2-up", "t3-no-creeps-damage", "no-creeps-in-base" }) do
		T.eq(R.BackOffWhy("lane-done", why), true, why)
	end
	for _, why in ipairs({ "no-target", "fort", "finishing", "t4-dead-window", "finishing-t4", "not-at-hg", "held" }) do
		T.eq(R.BackOffWhy("lane-done", why), false, why)
	end
	T.eq(R.BackOffWhy("t3-stands", "protected"), false, "the current T3 stands: still a target")
	-- No building next to the done lane: the T4s are the target while a creep of ours is in their base; with none
	-- there they keep their protection, nothing to take: no-creeps-in-base, a back-off.
	local s =
		{ current = 2, trigger = "lane-done", atHg = 5, lanes = { lane(nil), lane(nil), lane(nil) }, enemyT4 = true }
	s.creepsHg = 2
	T.eq(select(2, R.Pick(s)), "no-target")
	s.creepsHg = 0
	T.eq(select(2, R.Pick(s)), "no-creeps-in-base")
	s.creepsHg = nil
	T.eq(select(2, R.Pick(s)), "no-target", "not read: as before")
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

-- The T4 pick of a strength push and a dead window (#614, OpenLaneRules.T4Target; the maintainer, 2026-12-28: "we can go
-- t4 if 4 enemies down and death timer is enough to bring towers down", "if the group can bring t4 down safely, then
-- continue before switching"). Headless games 306 / 307 (build 2a21de7), the strength-push lines' alive= and allyDist=.
T.test("open lane: a strength push takes a T4 only in a dead window or to finish it (games 306, 307)", function()
	local R = rules()
	local Strength = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local function pickT4(dead, nthLeft, finishing)
		local window = R.T4DeadWindow({ dead = dead, nthLeft = nthLeft, t4Hp = 5200, dps = 1321 / 5 })
		return R.T4Target(window, finishing)
	end
	-- 306 t=2635 (alive 5/5): mid done (both barracks down at 2607), its T4 at allyDist 7168; the top and bottom T2 stand.
	local ok, why = pickT4(0, nil, false)
	T.eq(ok, false)
	T.eq(why, "few-dead", "nobody dead")
	local lanes = {
		{ lane = 1, tier = 2, hp = 1.0, allyDist = 5048 },
		{ lane = 2, tier = 4, hp = 1.0, allyDist = 7168, t4 = true },
		{ lane = 3, tier = 2, hp = 1.0, allyDist = 4053 },
	}
	T.eq(Strength.PickLane(lanes, "lead").lane, 2, "before: the T4 (-6000 for the open high ground)")
	T.eq(Strength.PickLane(Strength.DropT4(lanes, ok), "lead").lane, 3, "now: the nearer T2")
	-- 306 t=3160 (5/5) and t=3335 (5/2, three dead): the bottom T2 fell at 3028, its T3 is the target.
	lanes[3] = { lane = 3, tier = 3, hp = 1.0, allyDist = 3000 }
	lanes[2].allyDist = 3084
	T.eq(Strength.PickLane(Strength.DropT4(lanes, (pickT4(0, nil, false))), "lead").lane, 3, "t=3160: the bottom T3")
	ok, why = pickT4(3, nil, false)
	T.eq(ok, false, "t=3335: three dead is not four")
	T.eq(why, "few-dead")
	T.eq(Strength.PickLane(Strength.DropT4(lanes, ok), "lead").lane, 3, "t=3335: the bottom T3")
	-- 307 t=2863 (late-even, 5/5): the bottom T4 at allyDist 3792, the mid T3 open beside it (its T2 down at 1878).
	local lateLanes = {
		{ lane = 2, tier = 3, hp = 1.0, allyDist = 6385 },
		{ lane = 3, tier = 4, hp = 1.0, allyDist = 3792, t4 = true },
	}
	T.eq(Strength.PickLane(lateLanes, "late-even").lane, 3, "before: the T4")
	T.eq(Strength.PickLane(Strength.DropT4(lateLanes, (pickT4(0, nil, false))), "late-even").lane, 2, "now: the mid T3")
	-- Four dead with 40 s left: 5200 / 264 + 6 = 26 s <= 0.75 * 40 = 30 s: the T4 goes.
	ok, why = pickT4(4, 40, false)
	T.eq(ok, true)
	T.eq(why, "dead-window")
	T.eq(Strength.PickLane(Strength.DropT4(lanes, ok), "lead").lane, 2, "the T4 with four of them dead")
	T.eq(select(2, pickT4(4, 20, false)), "short", "20 s left is too short")
	-- A group finishing a T4 it can take safely keeps it.
	ok, why = pickT4(1, nil, true)
	T.eq(ok, true)
	T.eq(why, "finishing")
	-- Only T4s left and the pick refused: no window (the caller's why=t4-dead-window).
	T.eq(Strength.PickLane(Strength.DropT4({ lanes[2] }, false), "lead"), nil, "no other target: no push")
	T.eq(
		Strength.PickLane(Strength.DropT4({ lanes[2] }, nil), "lead").lane,
		2,
		"no T4 read (none was a candidate): as before"
	)
	local barracks = { { lane = 2, tier = 4, hp = 1.0, allyDist = 300 } }
	T.eq(Strength.PickLane(Strength.DropT4(barracks, false), "lead").lane, 2, "a barracks or the Ancient is not a T4")
end)

-- A done lane with only the T4s left (#614): with our creeps in their base the T4s were the target whatever the enemy's
-- state; now only when the T4 read covers them, else a back-off ("do not wait, back off"), with the usual stays.
T.test("open lane: a done lane with only the T4s left backs off when the T4 read refuses them", function()
	local R = rules()
	local s = {
		current = 2,
		trigger = "lane-done",
		atHg = 5,
		lanes = { lane(nil), lane(nil), lane(nil) },
		enemyT4 = true,
		creepsHg = 2,
	}
	s.t4Window = R.T4DeadWindow({ dead = 0, nthLeft = nil, t4Hp = 5200, dps = 264, covered = 2 })
	T.eq(select(2, R.Pick(s)), "t4-refused", "game 306 t=2635: nobody dead")
	T.eq(R.BackOffWhy("lane-done", "t4-refused"), true, "a back-off")
	T.eq(R.BackOff("lane-done", "t4-refused", { aliveThem = 2 }), false, "2 of them alive: the push stays")
	s.t4Window = R.T4DeadWindow({ dead = 4, nthLeft = 40, t4Hp = 5200, dps = 264, covered = 2 })
	T.eq(select(2, R.Pick(s)), "t4-dead-window", "4 dead covering the T4s: they stay on the T4s")
	s.t4Window = nil
	T.eq(select(2, R.Pick(s)), "no-target", "not read: as before")
end)
