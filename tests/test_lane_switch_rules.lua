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
	-- The window on lane 1 follows it once, and so does the strength push on lane 2.
	T.eq(R.Follow({ record = record, now = 2040, lane = 1, standing = true }), 3, "the window moves to lane 3")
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
	local nextRecord, why = R.Note(record, { now = 1040, from = 3, to = 1, windowLane = 3, standing = true })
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
