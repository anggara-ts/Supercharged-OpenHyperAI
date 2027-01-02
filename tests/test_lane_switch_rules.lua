-- bots/lib/systems/lane_switch_rules.lua (PR #327 item 23, maintainer 2026-12-24): one team record of a push lane
-- switch that the advantage window and the strength push both take.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_switch_rules")
end

-- Game 216 t=2039-2041: the window on lane 1 (hg-gate), the strength push on lane 2, the bots held at the mid T3 with no
-- creeps picked lane 3 (the bot T3, our creeps at it).
T.test("lane switch: the held lane is the strength push's, so the team record is written (game 216 t=2040)", function()
	local R = rules()
	local record, why = R.Note(nil, { now = 2040, from = 2, to = 3, windowLane = 1, strengthLane = 2 })
	T.eq(why, "new")
	T.eq(record.lane, 3)
	T.eq(record.from, 2)
	T.eq(record.at, 2040)
	-- The strength push on lane 2 follows it once. The window on lane 1 does not since #614 (maintainer 2026-12-28: "only
	-- to the lane near to it"): top and bot are not neighbours.
	local to, why1 = R.Follow({ record = record, now = 2040, lane = 1, standing = true })
	T.eq(to, nil, "the window on lane 1 stays: lane 3 is not next to it")
	T.eq(why1, "not-neighbour")
	T.eq(R.Follow({ record = record, now = 2041, lane = 2, standing = true }), 3, "the strength push moves to lane 3")
	T.eq(R.Follow({ record = record, now = 2041, lane = 3, standing = true }), nil, "already there: nothing")
	T.eq(R.Follow({ record = record, now = 2042, lane = 1, seen = 2040, standing = true }), nil, "taken once only")
end)

-- Game 216 t=2220-2221: no window, a strength push on lane 2, the hold picked lane 1 (the top T3).
T.test("lane switch: a strength push with no window takes it (game 216 t=2220)", function()
	local R = rules()
	local record, why = R.Note(nil, { now = 2220, from = 2, to = 1, strengthLane = 2 })
	T.eq(why, "new")
	T.eq(R.Follow({ record = record, now = 2223, lane = 2, standing = true }), 1)
	-- A window that starts at t=2226 (none before: no lane, nothing seen) picks it too.
	T.eq(R.Follow({ record = record, now = 2226, standing = true }), 1)
end)

T.test("lane switch: the first switch holds while fresh and its T3 stands", function()
	local R = rules()
	local first = R.Note(nil, { now = 100, from = 2, to = 3, windowLane = 2 })
	local kept, why = R.Note(first, { now = 101, from = 2, to = 1, windowLane = 2, standing = true })
	T.eq(why, "held", "another bot's pick in the next second does not send the team the other way")
	T.ok(kept == first)
	kept, why = R.Note(first, { now = 110, from = 2, to = 3, windowLane = 3, standing = true })
	T.eq(why, "held", "the same switch again keeps its time")
	T.eq(kept.at, 100)
	-- Its T3 fell: a new switch may be written.
	local nextRecord
	nextRecord, why = R.Note(first, { now = 112, from = 2, to = 1, windowLane = 2, standing = false })
	T.eq(why, "new")
	T.eq(nextRecord.lane, 1)
end)

T.test("lane switch: a bot alone on another lane does not move the team", function()
	local R = rules()
	local record, why = R.Note(nil, { now = 500, from = 2, to = 3, windowLane = 1 })
	T.eq(why, "not-team")
	T.eq(record, nil)
	record, why = R.Note(nil, { now = 500, from = 2, to = 3 })
	T.eq(why, "not-team", "no window and no strength push: no team record")
	T.eq(select(2, R.Note(nil, { now = 500, from = 2, to = 2, windowLane = 2 })), "none")
	T.eq(select(2, R.Note(nil, { now = 500, from = 2, windowLane = 2 })), "none")
end)

T.test("lane switch: the record lasts about 30 s, and not past its T3", function()
	local R = rules()
	local record = R.Note(nil, { now = 1000, from = 2, to = 3, windowLane = 2 })
	T.ok(R.Fresh(record, 1000))
	T.ok(R.Fresh(record, 1000 + R.KEEP_SECONDS))
	T.ok(not R.Fresh(record, 1000 + R.KEEP_SECONDS + 1), "expired")
	T.ok(not R.Fresh(nil, 1000))
	T.eq(R.Follow({ record = record, now = 1031, lane = 1, standing = true }), nil, "expired: no follow")
	T.eq(R.Follow({ record = record, now = 1010, lane = 1, standing = false }), nil, "its T3 is down: no follow")
	-- An expired record is replaced by the next switch.
	local nextRecord, why = R.Note(record, { now = 1040, from = 3, to = 2, windowLane = 3, standing = true })
	T.eq(why, "new")
	T.eq(nextRecord.at, 1040)
end)

-- StrengthPush.FollowLaneSwitch on the stub (game 216 t=2220-2221: a strength push on lane 2 / goodguys_tower3_mid, the
-- hold's switch to lane 1 / goodguys_tower3_top). The tower is a plain table, so no stub call is needed for it.
T.test("strength push: a running window takes the team's lane switch once (game 216 t=2221)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	T.stub.time = 2221
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
	local alive, seen = true, true
	local topT3 = {
		IsNull = function()
			return false
		end,
		IsAlive = function()
			return alive
		end,
		CanBeSeen = function()
			return seen
		end,
		GetHealth = function()
			return 1600
		end,
		GetMaxHealth = function()
			return 2000
		end,
		GetUnitName = function()
			return "npc_dota_goodguys_tower3_top"
		end,
	}
	local team = GetTeam()
	local state = S.State(team)
	state.active, state.lane, state.startedAt, state.arrivedAt = true, 2, 2215, 2218
	state.targetName, state.hgGoAt = "goodguys_tower3_mid", nil
	Utils.GameStates.pushLaneSwitch = { [team] = { lane = 1, from = 2, at = 2220, target = topT3, by = "pudge" } }
	S.FollowLaneSwitch(state, team, 2221)
	T.eq(state.lane, 1, "the strength push goes to the switch's lane")
	T.ok(state.target == topT3, "and its T3")
	T.eq(state.targetName, "goodguys_tower3_top")
	T.eq(state.startedAt, 2221, "the gather clock starts again (no no-gather end at the next tick)")
	T.eq(state.arrivedAt, nil)
	T.ok(state.highGround, "a T3: the hold clock waits for the high-ground go")
	T.near(state.lastTargetHp, 0.8, 0.001)
	-- Taken once per record and window: a later move of the window by its own rules is not undone.
	state.lane = 2
	S.FollowLaneSwitch(state, team, 2222)
	T.eq(state.lane, 2, "taken once")
	-- A new window within the record's 30 s takes it again.
	state.startedAt = 2230
	S.FollowLaneSwitch(state, team, 2230)
	T.eq(state.lane, 1, "a new window takes the fresh switch")
	-- A T3 in fog (no HP read): still taken, its HP counted as full, as the window's own pick does.
	state.lane, state.startedAt, seen = 2, 2232, false
	S.FollowLaneSwitch(state, team, 2232)
	T.eq(state.lane, 1, "unseen T3: still taken")
	T.eq(state.lastTargetHp, 1, "unseen: full")
	seen = true
	-- Not after its T3 fell, not after 30 s, not with no window running.
	state.lane, state.startedAt = 2, 2240
	alive = false
	S.FollowLaneSwitch(state, team, 2241)
	T.eq(state.lane, 2, "its T3 is down")
	alive = true
	S.FollowLaneSwitch(state, team, 2251)
	T.eq(state.lane, 2, "expired")
	state.active, state.startedAt = false, 2242
	S.FollowLaneSwitch(state, team, 2242)
	T.eq(state.lane, 2, "no window running")
	Utils.GameStates.pushLaneSwitch = nil
end)

-- #614 (maintainer 2026-12-28): "only to the lane near to it. if the case is bottom lane barracks down and mid lane t2
-- is not down yet, do not cross to top lane t3. back off instead and do other things"; earlier: "they can switch to
-- destroy other lane t3/barracks if the t2 on that lane is already down, even if on that lane our creep wave is not there
-- yet".
T.test("lane switch: only to a neighbouring lane (top or bot <-> mid, never top <-> bot)", function()
	local R = rules()
	T.ok(R.IsNeighbour(1, 2) and R.IsNeighbour(2, 1), "top and mid")
	T.ok(R.IsNeighbour(3, 2) and R.IsNeighbour(2, 3), "bot and mid")
	T.ok(not R.IsNeighbour(1, 3) and not R.IsNeighbour(3, 1), "top and bot are not")
	T.ok(not R.IsNeighbour(2, 2), "the same lane is not")
	T.ok(not R.IsNeighbour(nil, 2) and not R.IsNeighbour(2, nil), "no lane")
	-- A record from top to bot is never written, whatever the window and the strength push hold.
	local record, why = R.Note(nil, { now = 900, from = 1, to = 3, windowLane = 1, strengthLane = 1 })
	T.eq(why, "not-neighbour")
	T.eq(record, nil)
	-- A reader with no lane yet may take any record.
	T.eq(R.Follow({ record = { lane = 3, from = 2, at = 900 }, now = 901, standing = true }), 3)
	-- A reader on bot does not follow a record to top.
	local to, why2 = R.Follow({ record = { lane = 1, from = 2, at = 900 }, now = 901, lane = 3, standing = true })
	T.eq(to, nil)
	T.eq(why2, "not-neighbour")
end)

T.test("lane switch: the maintainer's case, bot barracks down and mid T2 up: no cross to top, back off", function()
	local R = rules()
	-- Held at the bot high ground (lane 3). Mid: T2 standing. Top: T2 down, T3 seen, protection off.
	local lanes = {
		{ t2Down = true, t3Standing = true, seen = true, protected = false, dist = 7000 },
		{ t2Down = false, t3Standing = true, seen = true, protected = false, dist = 3500 },
		{ t2Down = true, t3Standing = false, seen = false, protected = false, dist = 0 },
	}
	local lane, why = R.Pick(3, lanes)
	T.eq(lane, nil, "no switch: the existing hold / leave takes over")
	T.eq(why, "t2-up", "mid's T2 stands")
	T.eq(select(2, R.Candidate(3, 1, lanes[1])), "not-neighbour", "top is not next to bot")
	-- Once mid's T2 is down (its T3 seen, protection off) the switch goes to mid.
	lanes[2].t2Down = true
	T.eq((R.Pick(3, lanes)), 2)
end)

T.test("lane switch: no own creeps needed; an unseen or protected T3 is not open", function()
	local R = rules()
	-- Held at mid: top and bot T3 seen with the protection off, no creeps of ours at either (creeps= is log only).
	local lanes = {
		{ t2Down = true, t3Standing = true, seen = true, protected = false, creeps = 0, dist = 4200 },
		{ t2Down = true, t3Standing = true, seen = true, protected = false, creeps = 0, dist = 0 },
		{ t2Down = true, t3Standing = true, seen = true, protected = false, creeps = 0, dist = 3100 },
	}
	local lane, why = R.Pick(2, lanes)
	T.eq(lane, 3, "the nearest open neighbour, no creeps there")
	T.eq(why, "ok")
	lanes[3].protected = true
	T.eq((R.Pick(2, lanes)), 1, "bot's T3 protected: top")
	lanes[1].seen = false
	lane, why = R.Pick(2, lanes)
	T.eq(lane, nil, "top's T3 unseen: counts as not open")
	T.eq(why, "protected", "the most telling refusal: bot's seen protection")
	lanes[3].protected = false
	lanes[3].t3Standing = false
	lane, why = R.Pick(2, lanes)
	T.eq(lane, nil)
	T.eq(why, "unseen")
	T.eq(select(2, R.Candidate(2, 2, lanes[2])), "same", "never the held lane itself")
	T.eq(select(2, R.Candidate(2, 3, lanes[3])), "no-t3", "a fallen T3 is no target")
	T.eq(select(2, R.Candidate(2, 1, nil)), "no-t3")
end)

T.test("lane switch: no own pick back to the lane a fresh team switch came from", function()
	local R = rules()
	-- The team switched mid -> bot; a bot now held at the bot T3 with no creeps must not pick mid again.
	local lanes = {
		{ t2Down = true, t3Standing = true, seen = true, protected = false, dist = 7000 },
		{ t2Down = true, t3Standing = true, seen = true, protected = false, dist = 3100 },
		{ t2Down = true, t3Standing = true, seen = true, protected = false, dist = 0 },
	}
	local lane, why = R.Pick(3, lanes, 2)
	T.eq(lane, nil)
	T.eq(why, "just-left")
	T.eq((R.Pick(3, lanes)), 2, "with no fresh switch, mid is open")
end)

T.test("lane switch: the hold lets the push go in at the switch's T3 with no creeps", function()
	local R = rules()
	local record = { lane = 3, from = 2, at = 700 }
	local function go(over)
		local s = { record = record, now = 705, lane = 3, isTarget = true, seen = true, protected = false }
		for key, value in pairs(over or {}) do
			s[key] = value
		end
		return R.Go(s)
	end
	T.eq(select(2, go()), "ok", "the switch's T3, seen open: go")
	T.eq(select(2, go({ seen = false, protected = true })), "ok", "unseen: the switch's answer is kept")
	T.eq(select(2, go({ protected = true })), "protected", "a seen read with the protection back on: hold")
	T.eq(select(2, go({ isTarget = false })), "other", "another tower: the hold as before")
	T.eq(select(2, go({ lane = 2 })), "other", "a push on another lane")
	T.eq(select(2, go({ now = 700 + R.KEEP_SECONDS + 1 })), "none", "an expired switch")
	T.eq(select(2, R.Go({ now = 705, lane = 3, isTarget = true })), "none", "no record")
end)

T.test("strength push: a running window on top does not take a switch to bot (#614)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	T.stub.time = 2300
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
	local botT3 = {
		IsNull = function()
			return false
		end,
		IsAlive = function()
			return true
		end,
		CanBeSeen = function()
			return true
		end,
		GetHealth = function()
			return 1600
		end,
		GetMaxHealth = function()
			return 2000
		end,
		GetUnitName = function()
			return "npc_dota_goodguys_tower3_bot"
		end,
	}
	local team = GetTeam()
	local state = S.State(team)
	state.active, state.lane, state.startedAt, state.arrivedAt = true, 1, 2290, 2295
	state.targetName, state.target, state.hgGoAt = "goodguys_tower3_top", nil, nil
	Utils.GameStates.pushLaneSwitch = { [team] = { lane = 3, from = 2, at = 2299, target = botT3, by = "lion" } }
	S.FollowLaneSwitch(state, team, 2300)
	T.eq(state.lane, 1, "stays on top")
	T.eq(state.targetName, "goodguys_tower3_top")
	T.eq(state.laneSwitchRefusedAt, 2299, "the refusal is logged once for this record")
	-- The same window on mid takes it.
	state.lane, state.startedAt = 2, 2301
	S.FollowLaneSwitch(state, team, 2301)
	T.eq(state.lane, 3, "mid is next to bot")
	Utils.GameStates.pushLaneSwitch = nil
	state.active = false
end)

-- Maintainer (2026-12-28, #614): "keep the tower damage check for the decision whether to switch lane or back off".
T.test("lane switch: the tower damage check decides between switching and backing off", function()
	local R = rules()
	-- Four heroes at 400 damage per second on a 1600 HP T3: 4 s; the T3 hits this bot for 150 per second, shared over
	-- four: 150 taken, under 60% of 800 HP.
	local s = { towerHp = 1600, groupDps = 400, heroes = 4, towerDps = 150, health = 800, hpShare = 0.6 }
	local ok, fallSecs, taken = R.TowerDamageOk(s)
	T.ok(ok, "switch")
	T.near(fallSecs, 4, 0.001)
	T.near(taken, 150, 0.001)
	-- One hero alone: 1600 / 100 = 16 s, 150 x 16 = 2400 taken, over 480: back off.
	s.groupDps, s.heroes = 100, 1
	T.ok(not R.TowerDamageOk(s), "too much tower damage: no switch")
	-- No damage read (nobody near enough): no switch.
	s.groupDps, s.heroes = 0, 0
	local none, noFall = R.TowerDamageOk(s)
	T.ok(not none)
	T.eq(noFall, nil)
end)

-- Headless game 291 (build f8ada09) t=2546-2567: Bloodseeker's switch 3->2 at the Radiant mid T3 (towerHp=1822), four
-- of ours, one enemy alive. The record is { lane = 2, from = 3, at = 2546 }.
T.test("lane switch: the fresh switch is the team's push lane for 30 s (headless game 291 t=2553, t=2566)", function()
	local R = rules()
	local record = { lane = 2, from = 3, at = 2546 }
	T.eq(R.TeamLane(record, 2553, true), 2, "age 7: the window restart does not keep lane 1")
	T.eq(R.TeamLane(record, 2566, true), 2, "age 20: the lane-front pick does not move the team off lane 2")
	T.eq(R.TeamLane(record, 2546 + R.KEEP_SECONDS + 1, true), nil, "after 30 s the lane pick decides again")
	T.eq(R.TeamLane(record, 2566, false), nil, "the T3 fell")
	T.eq(R.TeamLane(nil, 2566, true), nil, "no switch")
end)

T.test("lane switch: the go keeps a bot that passes its own tower damage check (headless game 291)", function()
	local R = rules()
	local record = { lane = 2, from = 3, at = 2546 }
	-- The T3 (npc_units.txt tier 3: 170-174 damage every 0.9 s, about 191 per second before armor), 1822 HP, the
	-- group's 428 per second (`tower-no-creep-hold groupDps=428`): 4.3 s, 191 x 4.3 / 4 = 203 taken by each of four.
	-- Bloodseeker's HP is not in the log; 1500 (unverified) leaves 900 at the 60% share.
	local ok, fallSecs, taken = R.TowerDamageOk({
		towerHp = 1822,
		groupDps = 428,
		heroes = 4,
		towerDps = 191,
		health = 1500,
		hpShare = 0.6,
	})
	T.ok(ok)
	T.near(fallSecs, 4.26, 0.01)
	T.near(taken, 203, 1)
	local function holds(over)
		local s = { record = record, now = 2550, lane = 2, isTarget = true, seen = true, protected = false }
		s.damageOk = ok
		for key, value in pairs(over or {}) do
			s[key] = value
		end
		return select(2, R.GoHolds(s))
	end
	T.eq(holds(), "ok", "t=2550: Necrophos at 1.00 HP stays on the T3, no deflect walk-out or group step-out")
	T.eq(holds({ now = 2566 }), "ok", "age 20: still")
	T.eq(holds({ damageOk = false }), "tower-damage", "a bot that fails its own damage check backs off as before")
	T.eq(holds({ damageOk = nil, seen = false }), "ok", "an unseen T3: the switch's answer stands")
	T.eq(holds({ protected = true }), "protected", "a seen read with the protection back on")
	T.eq(holds({ lane = 1 }), "other", "a push on another lane")
	T.eq(holds({ now = 2546 + R.KEEP_SECONDS + 1 }), "none", "the switch ran out")
end)

T.test("front walk hold: the switch's T3 keeps the push, an own step-out holds (headless game 291)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- t=2546: Earthshaker and Necrophos `step=to-front dist=3013/3194` from the T3 they had just been sent to; t=2566 Puck
	-- and Necrophos `to-front dist=6161/5741`. Four of ours there.
	local s = { window = false, alliesNear = 4, othersNear = 3, switchGo = true, switchTargetDist = 1103 }
	T.eq(P.FrontWalkHold(s), "switch", "no walk to our lane front")
	s.groupSince, s.groupTowerDist = 2, 1109
	T.eq(P.FrontWalkHold(s), "switch", "a teammate's step-out at that T3 does not hold this bot")
	s.ownSince = 1
	T.eq(P.FrontWalkHold(s), "step-out", "its own step-out (Puck 0.57, Earthshaker 0.33) still holds it")
	s.ownSince = nil
	s.othersNear = 1
	-- PR #327 item 61 (headless game 318): during the switch too few at its T3 means the others are still walking to it.
	T.eq(P.FrontWalkHold(s), "switch-walk", "too few there yet: it waits at the switch's spot, no walk to our front")
	s.othersNear, s.switchTargetDist, s.groupSince, s.groupTowerDist = 3, 2500, nil, nil
	T.eq(P.FrontWalkHold(s), "switch-walk", "farther from the T3: the walk goes to it (game 299 fix)")
	s.switchGo, s.switchTargetDist = false, nil
	T.eq(P.FrontWalkHold(s), nil, "no switch, no step-out: the walk runs")
	s.groupSince, s.groupTowerDist = 2, 1109
	T.eq(P.FrontWalkHold(s), "group-step-out", "no switch: the team's step-out holds as before")
end)

T.test("gather act: no creep-wave wait at the switch's T3 for a healthy bot (headless game 291 t=2551-2566)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- t=2551: Bloodseeker `gather-act act=wait why=tower attackers=1 toDie=99.0 hp=0.92` under the mid T3.
	local s = { creepsOnMe = 1, underTower = true, hp = 0.92, toDie = 99, switchGo = true }
	T.eq(select(2, P.GatherAct(s)), "switch", "the push's step hits the T3")
	T.eq(P.GatherAct(s), nil)
	s.switchGo = false
	T.eq(select(2, P.GatherAct(s)), "tower", "no switch: the wait under the tower as before")
	-- t=2557-2558: why=hold and why=spot after the wait began.
	local held = { creepsOnMe = 0, hp = 0.8, toDie = 99, waitAge = 1, spotHolding = true, switchGo = true }
	T.eq(select(2, P.GatherAct(held)), "switch", "no hold out of the wave")
	held.switchGo = false
	T.eq(select(2, P.GatherAct(held)), "hold", "no switch: the hold as before")
	-- A bot the creeps on it would kill still steps out.
	s.switchGo, s.hp = true, 0.3
	T.eq(select(2, P.GatherAct(s)), "tower", "hurt: the wait under the tower")
	s.hp, s.toDie = 0.9, 4
	T.eq(select(2, P.GatherAct(s)), "tower", "4 s to live: the wait under the tower")
end)

-- Headless game 296 (build d0675bf) t=3739-3743: held 1772-2308 from the Radiant bottom T3 while finishing the last T4
-- (`finish-tower-check hp=1202 dmg5s=4949`), the bots picked `act=switch-lane lane=3`; `team-lane-switch` fired the
-- second the T4 fell, with the Ancient open.
T.test("lane switch: no switch while the base is the push's (headless game 296 t=3739-3743)", function()
	local R = rules()
	T.eq(R.BaseBlock({ finishT4 = true, t4Dist = 289 }), "t4-finish", "finishing the T4")
	T.eq(R.BaseBlock({ t4Dist = 599 }), "t4-near", "at the T4s")
	T.eq(R.BaseBlock({ t4Dist = R.BASE_T4_NEAR + 1 }), nil, "held at a T3 away from the T4s: the switch as before")
	T.eq(R.BaseBlock({ windowBase = true }), "base-window", "the window's target is the Ancient (t=3743)")
	T.eq(R.BaseBlock({ fortOpen = true }), "fort-open", "the last T4 fell (t=3742.97)")
	T.eq(R.BaseBlock({ heldT4 = true, t4Dist = 0 }), nil, "held at a T4 itself: the hold's old answers")
	T.eq(R.BaseBlock({}), nil)
	-- Game 291's switch: the bots at the mid T3, about 2500 from the T4s, no window, the T4s up.
	T.eq(R.BaseBlock({ t4Dist = 2500 }), nil, "game 291 t=2546")
end)

T.test("lane switch: the go is read only near the switch's T3 (headless game 296 t=3743-3769)", function()
	local R = rules()
	T.ok(R.GoNear(1692), "Necrophos at the T3")
	T.ok(not R.GoNear(11215), "Earthshaker 11215 away")
	T.ok(not R.GoNear(nil))
end)

-- Headless game 299 (build b65fefa) t=2522: Earthshaker's hold at the Radiant mid T3 (`towerHp=2413 groupDps=367
-- fallSecs=6.6`) switched to the bottom T3 3093 away; Necrophos followed at fallSecs=6.3.
T.test("lane switch: no switch away from a tower the group is finishing (headless game 299 t=2522)", function()
	local R = rules()
	-- The check on the held tower: five heroes (`heroes=5 groupDps=528` on the yield lines), the T3's 191 per second.
	local ok, checkFall = R.TowerDamageOk({
		towerHp = 2413,
		groupDps = 528,
		heroes = 5,
		towerDps = 191,
		health = 1200,
		hpShare = 0.6,
	})
	T.ok(ok)
	T.ok(R.StayHere({ holdFallSecs = 2413 / 367, damageOk = ok, real5s = 87 }), "6.6 s: stay and hit it")
	T.ok(not R.StayHere({ holdFallSecs = nil, damageOk = ok }), "no hits yet: not on the check's 4.6 s (game 303)")
	T.ok(not R.StayHere({ holdFallSecs = 12, damageOk = ok, checkFallSecs = checkFall }), "12 s: the switch as before")
	T.ok(not R.StayHere({ holdFallSecs = 6.6, damageOk = false }), "too much tower damage: as before")
	T.ok(not R.StayHere({ damageOk = true }), "no hits read")
end)

-- Headless game 303 (build f78b641): `act=finish-here` on the check's estimate with nobody hitting. t=2955 four bots
-- 1889-2011 from the Radiant mid T3 (`towerHp=2500 groupDps=0 holdFall=- checkFall=4.3`), t=2965 Earthshaker at
-- dist=5488 (`checkFall=8.0`, the window withdrawing), t=3675 Puck 2244 from the bottom T3 (`checkFall=3.5`); nobody
-- hit the tower and Puck's own read 3 s later was `groupDps=29 fallSecs=84.5`.
T.test("lane switch: finish-here only on the hold's own hit read (headless game 303 t=2955-3675)", function()
	local R = rules()
	for _, checkFall in ipairs({ 4.3, 8.0, 3.5 }) do
		T.ok(
			not R.StayHere({ holdFallSecs = nil, damageOk = true, checkFallSecs = checkFall }),
			"no hits: " .. checkFall
		)
	end
	T.ok(not R.StayHere({ holdFallSecs = 2500 / 29.6, damageOk = true }), "Puck's later 84.5 s: the switch as before")
	-- A bot that gets there before the tower falls stays; reach 868, a 300 move speed.
	T.ok(R.StayHere({ holdFallSecs = 6.6, damageOk = true, arriveSecs = 0, hpRatio = 0.76 }), "in reach")
	T.ok(
		R.StayHere({ holdFallSecs = 6.6, damageOk = true, arriveSecs = (2011 - 868) / 300, hpRatio = 0.76 }),
		"3.8 s walk"
	)
	T.ok(
		not R.StayHere({ holdFallSecs = 6.6, damageOk = true, arriveSecs = (5488 - 868) / 300, hpRatio = 0.76 }),
		"15.4 s walk"
	)
end)

-- Headless game 304 (build 46143ff) t=2338-2345: `act=finish-here holdFall=3.7-6.7` at the Radiant mid T3 (towerHp
-- 1996-1896) walked the bots into reach, and the out / hold band walked them out again (Bloodseeker `act=out dist=791
-- reach=868 turn=in-reach`); the T3 stayed at 1896 HP and fell at t=2571. Same at t=2584 (the T4, holdFall=10.0,
-- Bloodseeker act=out at dist=906) and game 305 t=2913 (the T4 at 1132 HP, Necrophos act=out at dist=854).
T.test("lane switch: the stay comes before the out / hold band (headless game 304 t=2338-2345)", function()
	local R = rules()
	-- The bots in reach (arrive 0) on the hold's reads: they stay and hit the tower.
	for _, holdFall in ipairs({ 3.7, 4.2, 6.2, 6.7, 10.0, 7.0 }) do
		T.ok(
			R.StayHere({ holdFallSecs = holdFall, damageOk = true, arriveSecs = 0, hpRatio = 1896 / 2500 }),
			"in reach: " .. holdFall
		)
	end
	-- Push.TowerNoCreepHoldThink asks Push.NoCreepStayHere before Push.TowerHoldBand, and the band only without a stay.
	local src = T.read("bots/lib/systems/push.lua")
	local think = src:match("function Push%.TowerNoCreepHoldThink%(.-\nend\n")
	T.ok(think ~= nil, "the hold's think")
	local stayAt = think:find("Push.NoCreepStayHere(bot, tower, fallSecs)", 1, true)
	local bandAt = think:find("Push.TowerHoldBand(bot, tower, reach, towerDist)", 1, true)
	T.ok(stayAt ~= nil and bandAt ~= nil and stayAt < bandAt, "stay before band")
	T.ok(think:find("if stayAct == nil then\n\t\tbandAct, turn, changedAge = Push.TowerHoldBand(", 1, true) ~= nil)
	-- The high-ground leave no longer asks it (it ran after the band).
	local leave = src:match("function Push%.NoCreepLeaveHighGround%(.-\nend\n")
	T.ok(leave ~= nil and leave:find("NoCreepStayHere", 1, true) == nil, "not in the leave")
end)

-- The stay ends without hits that land (#615 decision): headless game 304 t=2339-2346 the Radiant mid T3 stayed at
-- 1896 HP (no measured loss) while the hold read `holdFall=4.2-6.7`; before that it fell 1996 -> 1896 in about 1.5 s.
T.test("lane switch: the stay ends with no real damage after 3 s in reach (headless game 304 t=2339-2346)", function()
	local R = rules()
	T.eq(R.StayReal({ inReachSecs = 3, real5s = 0 }), "no-real-damage", "1896 HP held for 3 s in reach")
	T.eq(R.StayReal({ inReachSecs = 2, real5s = 0 }), "stay", "under 3 s in reach")
	T.eq(R.StayReal({ inReachSecs = nil, real5s = 0 }), "stay", "walking in")
	T.eq(R.StayReal({ inReachSecs = 5, real5s = nil }), "stay", "under 2 s of samples")
	T.eq(R.StayReal({ inReachSecs = 5, real5s = 100 / 1.5 * 5 }), "stay", "1996 -> 1896: hits land")
	T.eq(R.StayReal({ glyph = true, inReachSecs = 5, real5s = 0 }), "glyph-wait", "the Glyph: wait it out")
end)

-- #327 item 62 (headless game 359 t=2599-2616): the tower back-off walk-out yields to a fresh stay on that tower only.
T.test("lane switch: the back-off walk-out yields to a fresh stay on the same tower (headless game 359)", function()
	local R = rules()
	local tower, other = {}, {}
	T.eq(R.StayDeflectYields({ stayTower = tower, stayAt = 100, tower = tower, now = 100.5 }), true, "fresh")
	T.eq(R.StayDeflectYields({ stayTower = tower, stayAt = 100, tower = tower, now = 101.5 }), true, "1.5 s old")
	T.eq(R.StayDeflectYields({ stayTower = tower, stayAt = 100, tower = tower, now = 101.6 }), false, "stale")
	T.eq(R.StayDeflectYields({ stayTower = tower, stayAt = 100, tower = other, now = 100.5 }), false, "another tower")
	T.eq(R.StayDeflectYields({ stayTower = nil, stayAt = nil, tower = tower, now = 100 }), false, "no stay")
	T.eq(R.StayDeflectYields({ stayTower = tower, stayAt = 101, tower = tower, now = 100 }), false, "a future stamp")
end)

-- Headless game 301 t=3184-3200 (#615's agent): the open-lane lock chose goodguys_tower3_top and the no-creep hold's
-- act=leave-hg walked the bot off it. The hold leaves #615's live target to the push, and push.lua loads open_lane once.
T.test("no-creep hold: leaves #615's open-lane target to the push (headless game 301 t=3200)", function()
	local src = T.read("bots/lib/systems/push.lua")
	local think = src:match("function Push%.TowerNoCreepHoldThink%(.-\nend\n")
	T.ok(
		think ~= nil and think:find("if Push.OpenLaneTargetIs(bot, lane, tower) then\n\t\treturn false", 1, true) ~= nil
	)
	local _, loads = src:gsub('pcall%(require, GetScriptDirectory%(%) %.%. "/lib/systems/open_lane"%)', "")
	T.eq(loads, 1, "one guarded load")
	local helper = src:match("function Push%.OpenLaneTargetIs%(.-\nend\n")
	T.ok(helper ~= nil and helper:find("require", 1, true) == nil, "no require per think")
	-- Without #615 the hold runs as before (no module: nil, not an error).
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	local saved = P.OpenLane
	P.OpenLane = nil
	T.ok(not P.OpenLaneTargetIs(nil, 1, {}))
	P.OpenLane = {
		Target = function(lane)
			return lane == 1 and "t3top" or nil
		end,
	}
	T.ok(P.OpenLaneTargetIs(nil, 1, "t3top"))
	T.ok(not P.OpenLaneTargetIs(nil, 2, "t3top"))
	P.OpenLane = saved
end)

-- #615's agent (games 365, 411, 416, 425, 434): in the second of an open-lane switch the record is on the new lane while
-- the bot's push mode is still on the old one; the hold must leave the switched T3 to the push all the same.
T.test("no-creep hold: the open-lane target counts on the switch's lane, not the bot's (game 434)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	local saved = P.OpenLane
	local t3 = T.stub.newUnit({ name = "npc_dota_goodguys_tower3_top", team = TEAM_RADIANT, hero = false })
	local record = { lane = 1 }
	P.OpenLane = {
		Record = function()
			return record
		end,
		Target = function(lane)
			return lane == 1 and t3 or nil
		end,
	}
	T.stub.printed = {}
	T.ok(P.OpenLaneTargetIs(bot, 2, t3), "the bot still on lane 2: the switch's T3 on lane 1 counts")
	local seen = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(tostring(line), "open-lane-hold-skip lane=2 switch=1 tower=goodguys_tower3_top", 1, true) then
			seen = seen + 1
		end
	end
	T.eq(seen, 1, "the line")
	T.ok(P.OpenLaneTargetIs(bot, 1, t3), "on the switch's lane")
	record.ended = true
	T.ok(not P.OpenLaneTargetIs(bot, 2, t3), "an ended record: the bot's own lane")
	P.OpenLane = saved
end)

-- Headless game 307 (build 2a21de7): finish-here on towers nobody hit. t=1884 Sniper, Techies and Invoker at
-- badguys_tower3_mid (`towerHp=2500 holdFall=8.7-9.3 real5s=-`, arrive 0.7-2.1, 6 s into a window-end walk); t=3063
-- Techies, Wisp and Sniper at badguys_tower4 (`towerHp=2600 holdFall=8.7`, nobody hitting).
T.test("lane switch: no stay at a tower nobody hit, in a walk home or at an unsafe T4 (headless game 307)", function()
	local R = rules()
	for _, holdFall in ipairs({ 9.3, 8.7 }) do
		T.ok(not R.StayHere({ holdFallSecs = holdFall, damageOk = true, arriveSecs = 0.7, hpRatio = 1 }), "full HP")
	end
	T.ok(not R.StayHere({ holdFallSecs = 8.7, damageOk = true, arriveSecs = 0.6, hpRatio = 1, real5s = 0 }), "no loss")
	T.ok(
		R.StayHere({ holdFallSecs = 8.7, damageOk = true, arriveSecs = 0.6, hpRatio = 1, real5s = 87 }),
		"hits landing"
	)
	T.ok(R.StayHere({ holdFallSecs = 8.7, damageOk = true, arriveSecs = 0.6, hpRatio = 0.89 }), "already hit")
	T.stub.reset({ hero = "npc_dota_hero_sniper", time = 1884 })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	T.ok(P.WindowEndWalkOn({ _windowEndWithdraw = { active = true, at = 1883.5 } }, 1884), "window-end walk")
	T.ok(P.WindowEndWalkOn({ _farmWithdrawUntil = 1885 }, 1884), "the farm withdraw walk")
	T.ok(not P.WindowEndWalkOn({ _windowEndWithdraw = { active = true, at = 1880 } }, 1884), "an old stamp")
	-- The T4: #615's FinishT4 decides when its read and rule are there.
	local t4 = {
		GetUnitName = function()
			return "npc_dota_badguys_tower4"
		end,
	}
	local savedLane, savedRead = P.OpenLane, P.OpenLaneFinishT4Read
	P.OpenLane, P.OpenLaneFinishT4Read = nil, nil
	T.ok(P.StayT4Safe(t4), "without #615: StayHere alone")
	P.OpenLane = {
		Rules = {
			FinishT4 = function(read)
				return (read.hitting or 0) >= 1 and (read.allies or 0) >= 2
			end,
		},
	}
	P.OpenLaneFinishT4Read = function()
		return { tower = "badguys_tower4", hp = 2600, allies = 3, hitting = 0 }
	end
	T.ok(not P.StayT4Safe(t4), "nobody hitting the T4 (t=3063)")
	P.OpenLaneFinishT4Read = function()
		return { tower = "badguys_tower4", hp = 900, allies = 3, hitting = 2 }
	end
	T.ok(P.StayT4Safe(t4), "the group finishes it")
	P.OpenLaneFinishT4Read = function()
		return nil
	end
	T.ok(not P.StayT4Safe(t4), "no T4 being hit")
	P.OpenLane, P.OpenLaneFinishT4Read = savedLane, savedRead
end)

-- Headless game 307 t=3060-3086: the lock on lane 2 capped by hg-many (`lock-capped lane=2 why=cap src=hg-many
-- hgMode=hold` at t=3066, `hg-many ok=false lane=2 t3=up`, `ok=true lane=3 t3=down` at t=3065) gated lane 3 (`push-gate
-- lane=3 why=not-team-lane` / `lock-other-lane was=0.58`); nobody pushed for about 20 s.
T.test("lane switch: a lane the hg-many hold caps does not gate an allowed lane (headless game 307 t=3066)", function()
	local R = rules()
	T.ok(R.HgManyFrees({ heldAt = 3066, now = 3066.5, otherAllowed = true }), "lane 3 goes")
	T.ok(not R.HgManyFrees({ heldAt = 3066, now = 3066.5, otherAllowed = false }), "lane 3 held too: as before")
	T.ok(not R.HgManyFrees({ heldAt = 3060, now = 3066, otherAllowed = true }), "an old hold")
	T.ok(not R.HgManyFrees({ heldAt = nil, now = 3066, otherAllowed = true }), "no hold")
	local src = T.read("bots/lib/systems/push.lua")
	T.ok(src:find('CapPush(0.15, "hg-many")\n\t\tPush.NoteHgManyHold(team, lane)', 1, true) ~= nil, "the cap stamps")
	T.ok(src:find('Push.HgManyFreesLane(team, teamPushLane, lane, "team")', 1, true) ~= nil, "the team lane")
	T.ok(src:find('Push.HgManyFreesLane(team, lockedPushLane, lane, "lock")', 1, true) ~= nil, "the lock")
end)

-- Headless game 307 t=3370 and t=4808: `window-lane lane=3 why=pick window=dead2 target=badguys_tower4` with most of
-- theirs alive. The dead window's gate follows #615's T4 rule (OpenLane.T4Allowed) when it is in the build.
T.test("dead window: a T4 the #615 rule refuses does not pass the gate (headless game 307 t=3370)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper", time = 3370 })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	local function building(name)
		return {
			GetUnitName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local t4, t3 = building("npc_dota_badguys_tower4"), building("npc_dota_badguys_tower3_bot")
	local saved = P.OpenLane
	P.OpenLane = nil
	T.ok(not P.WindowT4Refused(t4), "without #615: as before")
	local logged = {}
	local allowed, why = false, "few-dead"
	P.OpenLane = {
		T4Allowed = function()
			return allowed, why, { win = { dead = 2 } }
		end,
		LogT4 = function(src, ok, logWhy, _, target)
			logged[#logged + 1] = { src = src, ok = ok, why = logWhy, target = target }
		end,
	}
	T.ok(P.WindowT4Refused(t4), "2 of theirs dead: refused")
	T.eq(logged[1].src, "window")
	T.eq(logged[1].ok, false)
	T.eq(logged[1].why, "few-dead")
	T.ok(not P.WindowT4Refused(t3), "a T3 is not asked")
	T.eq(#logged, 1)
	-- Kept for the frame (one DotaTime() value): asked again in the same frame, no new read and no new line.
	allowed, why = true, "dead-window"
	T.ok(P.WindowT4Refused(t4), "same frame: the kept answer")
	T.eq(#logged, 1)
	T.stub.time = 3370 + 1 / 30
	T.ok(not P.WindowT4Refused(t4), "4 dead with the time: taken")
	T.eq(logged[2].ok, true)
	T.stub.time = 3370 + 2 / 30
	P.OpenLane.T4Allowed = function()
		error("read failed")
	end
	T.ok(not P.WindowT4Refused(t4), "a failed read: as before")
	P.OpenLane = saved
	-- The refusal is a dead-window skip (the window ends, no keep), and the gate is wrapped after its definition.
	T.ok(P.IsDeadHgSkip("t4-rule"))
	T.ok(P.IsDeadHgSkip("hg-not-ready"))
	T.ok(not P.IsDeadHgSkip("ready"))
	local src = T.read("bots/lib/systems/push.lua")
	local wrapAt = src:find("local deadHgTarget = Push.DeadHgTarget", 1, true)
	local defAt = src:find("function Push.DeadHgTarget(group, target, why, respawnLeft, adv)", 1, true)
	T.ok(wrapAt ~= nil and defAt ~= nil and defAt < wrapAt, "wrapped after the gate's definition")
	T.ok(src:find('return false, "t4-rule", eta, here', 1, true) ~= nil)
end)

-- Game 314 t=2983: the wipe window (advantage-push why=wipe alive=5/0) took goodguys_tower4 through window-target
-- why=base-first and the bots' own base-target-pick why=base-first, with no t4-take line: the T4 rule was asked only by
-- the dead2 / dead3 gate. Both base-first paths now ask it (src=base-first).
T.test("base-first: the window's T4 and a bot's own T4 pick follow the #615 T4 rule (game 314 t=2983)", function()
	T.stub.reset({ hero = "npc_dota_hero_primal_beast", time = 2983 })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	local function building(name)
		return {
			GetUnitName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local t4, fort = building("npc_dota_goodguys_tower4"), building("npc_dota_goodguys_fort")
	local saved = P.OpenLane
	P.OpenLane = nil
	T.ok(not P.BaseFirstT4Refused(t4), "without #615: as before")
	local logged = {}
	local allowed, why = true, "dead-window"
	P.OpenLane = {
		T4Allowed = function()
			return allowed, why, { win = { dead = 5 } }
		end,
		LogT4 = function(src, ok, logWhy, _, target)
			logged[#logged + 1] = { src = src, ok = ok, why = logWhy, target = target }
		end,
	}
	-- The rule allows: taken, logged src=base-first once a frame (the window's target and the bots' picks ask alike).
	T.ok(not P.BaseFirstT4Refused(t4), "the rule allows: taken")
	T.ok(not P.BaseFirstT4Refused(t4), "asked again in the frame")
	T.eq(#logged, 1)
	T.eq(logged[1].src, "base-first")
	T.eq(logged[1].ok, true)
	-- Game 314 t=2983 itself: all five dead by the engine, but kill_window counts 2 with more than 5 s left
	-- (advantage-push dead=2 alive=5/0): few-dead, refused.
	T.stub.time = 2983 + 1 / 30
	allowed, why = false, "few-dead"
	T.ok(P.BaseFirstT4Refused(t4), "few dead: refused")
	T.eq(logged[2].ok, false)
	T.ok(not P.BaseFirstT4Refused(fort), "the Ancient is not asked")
	T.eq(#logged, 2)
	P.OpenLane = saved
	local src = T.read("bots/lib/systems/push.lua")
	T.ok(
		src:find("if t4 == nil or Push.DeadHgRefuses(adv, t4) or Push.BaseFirstT4Refused(t4, bot) then", 1, true) ~= nil,
		"the window's base-first target asks the rule in any window"
	)
	T.ok(
		src:find("if fits == true and Push.BaseFirstT4Refused(building, bot) then", 1, true) ~= nil,
		"the pick's base-first cost asks it"
	)
end)

-- Game 335 t=2889 and t=3323: after the mid melee barracks fell, four Dire bots `base-target-pick goodguys_tower4
-- why=t4-only` and three `t4-direct-hit`, with no t4-take line (the second time one second after the window's own
-- `t4-skip src=window`). The plain pick's cost never asked #615's T4 rule; now it does while a barracks stands.
T.test("pick: a t4-only T4 follows the #615 T4 rule, the window's own T4 keeps its gate (game 335 t=2889)", function()
	T.stub.reset({ hero = "npc_dota_hero_naga_siren", time = 2889 })
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	-- The pure exemption: nil means "ask the rule".
	T.eq(R.PickT4Exempt({ isT4 = false, raxStanding = true, ruleLoaded = true }), "-", "not a T4")
	T.eq(R.PickT4Exempt({ isT4 = true, windowOwn = true, raxStanding = true, ruleLoaded = true }), "window")
	T.eq(R.PickT4Exempt({ isT4 = true, raxStanding = false, ruleLoaded = true }), "no-rax", "no barracks: as before")
	T.eq(R.PickT4Exempt({ isT4 = true, raxStanding = true, ruleLoaded = false }), "off", "no #615 in the build")
	T.eq(R.PickT4Exempt({ isT4 = true, raxStanding = true, ruleLoaded = true }), nil, "t4-only: asks the rule")
	local function building(name)
		return {
			GetUnitName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local t4, rax = building("npc_dota_goodguys_tower4"), building("npc_dota_goodguys_range_rax_mid")
	local otherT4 = building("npc_dota_goodguys_tower4")
	local savedLane, savedRax = P.OpenLane, P.EnemyRaxStanding
	-- The stub has no barracks: none stands.
	T.ok(not P.EnemyRaxStanding(), "stub: no barracks")
	P.EnemyRaxStanding = function()
		return true
	end
	P.OpenLane = nil
	T.eq(select(2, P.PickT4Refused(t4, nil, nil)), "off", "without #615: as before")
	T.ok(not P.PickT4Refused(t4, nil, nil))
	local logged = {}
	local allowed, why = false, "few-dead"
	P.OpenLane = {
		T4Allowed = function()
			return allowed, why, { win = { dead = 2 } }
		end,
		LogT4 = function(src, ok, logWhy, _, target)
			logged[#logged + 1] = { src = src, ok = ok, why = logWhy, target = target }
		end,
	}
	-- Game 335 t=2889: 2 of theirs dead, a barracks stands, no T4 window: refused, logged src=pick.
	local refused, t4rule = P.PickT4Refused(t4, nil, nil)
	T.ok(refused, "few dead: refused")
	T.eq(t4rule, "skip")
	T.eq(logged[1].src, "pick")
	T.eq(logged[1].ok, false)
	T.ok(not P.PickT4Refused(rax, nil, nil), "a barracks is not asked")
	T.eq(#logged, 1)
	-- The window's own T4 is not asked again here (its gate decided); another T4 is.
	T.eq(select(2, P.PickT4Refused(t4, nil, t4)), "window")
	T.ok(P.PickT4Refused(otherT4, nil, t4), "another T4 than the window's: asked")
	-- Four dead with the time: taken.
	T.stub.time = 2889 + 1 / 30
	allowed, why = true, "dead-window"
	refused, t4rule = P.PickT4Refused(t4, nil, nil)
	T.ok(not refused)
	T.eq(t4rule, "take")
	-- No barracks left: the pick is as before (an open question), the rule is not asked.
	P.EnemyRaxStanding = function()
		return false
	end
	local count = #logged
	T.stub.time = 2889 + 2 / 30
	allowed = false
	T.eq(select(2, P.PickT4Refused(t4, nil, nil)), "no-rax")
	T.eq(#logged, count)
	P.OpenLane, P.EnemyRaxStanding = savedLane, savedRax
	-- Wired into the pick, the lock and the direct hit; the pick line carries t4rule=.
	local src = T.read("bots/lib/systems/push.lua")
	T.ok(src:find("refused, t4Rule = Push.PickT4Refused(building, bot, windowT4)", 1, true) ~= nil, "the pick asks")
	T.ok(
		src:find("if lockedTarget ~= nil and Push.PickT4Refused(lockedTarget, bot, windowT4) then", 1, true) ~= nil,
		"a lock on a refused T4 is dropped"
	)
	T.ok(src:find("or Push.PickT4Refused(t4, bot, windowT4)", 1, true) ~= nil, "the direct hit skips the lock's T4")
	T.ok(src:find("cost=%.2f dist=%d t4rule=%s", 1, true) ~= nil, "the pick line")
end)

T.test("front walk hold: a bot far from the switch's T3 walks to it (headless game 299 t=2522-2528)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local R = rules()
	-- Bloodseeker 2981 from the bottom T3 (`step=to-front dist=10284` to our creep front), Earthshaker 4285.
	local s = { window = false, alliesNear = 4, othersNear = 3, switchGo = true, switchTargetDist = 2981 }
	T.eq(P.FrontWalkHold(s), "switch-walk", "to the T3, not to our lane front")
	s.switchTargetDist = 4285
	T.eq(P.FrontWalkHold(s), "switch-walk")
	T.ok(R.GoNear(4285), "read that far")
	s.switchTargetDist = 1500
	T.eq(P.FrontWalkHold(s), "switch", "near it: the push takes it")
	s.ownSince = 1
	s.switchTargetDist = 2981
	T.eq(P.FrontWalkHold(s), "step-out", "its own step-out first")
	T.ok(not R.GoNear(11215), "game 296: Earthshaker 11215 away is not asked")
end)

-- PR #327 item 61, headless game 318 t=2412-2420: `team-lane-switch lane=3 window=2 tower=badguys_tower3_bot`. Sniper,
-- 982 from that T3 with no other of ours there yet (`front-hold why=group-back allies=0`), took `step=to-front dist=3748`
-- to our lane front; Io (2024 switch-walk, 1956 group-back), Techies and Magnus flipped at the 2000 line every think.
T.test(
	"front walk hold: during a lane switch too few at its T3 wait there, not at our front (headless game 318)",
	function()
		T.stub.reset({ hero = "npc_dota_hero_sniper" })
		local P = require(GetScriptDirectory() .. "/lib/systems/push_rules")
		-- Sniper: the window runs on that lane too (window=2), alliesNear 3, nobody else at the T3.
		local sniper = {
			window = true,
			windowTargetDist = 982,
			alliesNear = 3,
			othersNear = 0,
			switchGo = true,
			switchTargetDist = 982,
		}
		T.eq(P.FrontWalkHold(sniper), "switch-walk", "Sniper waits at the switch's spot")
		-- Io on both sides of the 2000 line: the same answer.
		local io = { window = true, windowTargetDist = 1956, alliesNear = 3, othersNear = 0, switchGo = true }
		io.switchTargetDist = 1956
		T.eq(P.FrontWalkHold(io), "switch-walk", "1956, nobody there yet")
		io.windowTargetDist, io.switchTargetDist, io.othersNear = 2024, 2024, 3
		T.eq(P.FrontWalkHold(io), "switch-walk", "2024: the walk to it")
		-- Enough there: the push goes on, as before.
		io.windowTargetDist, io.switchTargetDist, io.othersNear = 1956, 1956, 2
		T.eq(P.FrontWalkHold(io), "window", "two others there: the window's push")
		io.window = false
		T.eq(P.FrontWalkHold(io), "switch", "no window: the switch's push")
		-- Its own step-out with nobody left during the switch: it waits at the switch's spot too.
		io.othersNear, io.ownSince = 0, 2
		T.eq(P.FrontWalkHold(io), "switch-walk", "own step-out alone: wait at the switch's spot")
		-- The spot is stood on now: its reach is floored at the tier's game-data range (an unseen T3 read reach=368).
		local src = T.read("bots/lib/systems/push.lua")
		T.ok(
			src:find("towerValues.AttackRange + switchTower:GetBoundingRadius() + bot:GetBoundingRadius()", 1, true)
				~= nil,
			"the gather spot's reach floor"
		)
		-- No switch (live game 188): the walk back with the group stays.
		sniper.switchGo, sniper.switchTargetDist = false, nil
		T.eq(P.FrontWalkHold(sniper), "group-back", "no switch: it walks back with the group")
		T.eq(
			P.FrontWalkHold({ window = true, windowTargetDist = 982, alliesNear = 3, othersNear = 0, switchGo = true }),
			"group-back",
			"switch's T3 not known: as before"
		)
	end
)

-- #327 item 62 (game 314 t=2907-2911): a fresh stay the stay rule drops prints one stay-stop line, at most once per 3 s.
T.test("no-creep hold: a dropped fresh stay prints stay-stop once per 3 s; a stale one prints nothing", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_puck" })
	local P = require(GetScriptDirectory() .. "/lib/systems/push")
	local t3 = T.stub.newUnit({ name = "npc_dota_goodguys_tower3_mid", team = TEAM_RADIANT, hero = false })
	local now = T.stub.time
	local function lines()
		local n = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), "stay-stop why=hold-fall tower=goodguys_tower3_mid", 1, true) then
				n = n + 1
			end
		end
		return n
	end
	T.stub.printed = {}
	bot._stayHere = { tower = t3, at = now - 0.5, towerHp = 2233 }
	T.eq(P.NoCreepStayStop(bot, t3, now, "hold-fall", 11.2, 0), nil)
	T.eq(lines(), 1, "the line")
	T.eq(bot._stayHere, nil, "the stay is gone")
	bot._stayHere = { tower = t3, at = now, towerHp = 2233 }
	P.NoCreepStayStop(bot, t3, now + 1, "hold-fall", 11.2, 0)
	T.eq(lines(), 1, "no second line within 3 s")
	bot._stayHere = { tower = t3, at = now + 2, towerHp = 2233 }
	P.NoCreepStayStop(bot, t3, now + 6, "hold-fall", 11.2, 0)
	T.eq(lines(), 1, "a stale stay: no line")
end)
