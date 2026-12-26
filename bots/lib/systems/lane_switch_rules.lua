-- Pure rules for the team's push lane switch (PR #327 item 23, maintainer 2026-12-24: "use your default answers"; no
-- bot API calls, so tests/test_lane_switch_rules.lua feeds them plain values). bots/lib/systems/push.lua writes the
-- record from the high-ground no-creep hold (Push.NoCreepLeaveHighGround, act=switch-lane) and moves the advantage
-- window to it; bots/lib/systems/strength_push.lua moves a running strength push to it (StrengthPush.FollowLaneSwitch).
--
-- Game 216 (build 3a97834): at t=2039 the window went to lane 1 (`window-lane lane=1 why=hg-gate`), the bots held at the
-- mid T3 with no creeps picked `act=switch-lane lane=3` at t=2040-2041, the window was not on their lane so it did not
-- follow, the strength push stayed on lane 2, and the window ended at t=2045 (the bot T3 was first hit at t=2469). At
-- t=2220-2221 the hold picked `switch-lane lane=1` inside a lane-2 strength push with no window: the strength push
-- stayed on lane 2. Now one record per team (lane, time) is the switch the window and the strength push both take.
local LaneSwitchRules = {}

-- How long a switch stays the team's lane: about the walk from one T3 to the next (a choice, not game data). The first
-- switch holds this long, so bots held at different towers in the same second do not send the team two ways.
LaneSwitchRules.KEEP_SECONDS = 30

-- The record is fresh: written at most KEEP_SECONDS ago.
function LaneSwitchRules.Fresh(record, now)
	if record == nil or record.at == nil or now == nil then
		return false
	end
	local age = now - record.at
	return age >= 0 and age <= LaneSwitchRules.KEEP_SECONDS
end

-- A bot of the team picked a switch (the high-ground no-creep hold). s: now, from (the lane of the tower it is held
-- at), to (the switch lane), windowLane (the running advantage window's lane, nil: none), strengthLane (the running
-- strength push's lane, nil: none), standing (the current record's T3 stands). Returns the record to keep and why:
--   "new"        a new record { lane = to, from =, at = now };
--   "held"       a fresh record whose T3 stands is kept, whichever lane this bot picked (the first switch holds);
--   "not-team"   the held tower is on neither the window's nor the strength push's lane: a bot alone on another lane
--                does not move the team's push;
--   "none"       no switch to note (no lane, or the same lane).
function LaneSwitchRules.Note(record, s)
	if s.to == nil or s.to == s.from then
		return record, "none"
	end
	if LaneSwitchRules.Fresh(record, s.now) and s.standing then
		return record, "held"
	end
	if s.from == nil or (s.from ~= s.windowLane and s.from ~= s.strengthLane) then
		return record, "not-team"
	end
	return { lane = s.to, from = s.from, at = s.now }, "new"
end

-- The lane a reader takes from the record, or nil. s: record, now, lane (the reader's lane now, nil: none yet), seen
-- (the record's at that this reader already took, nil: none), standing (the record's T3 stands). A fresh record whose
-- T3 stands moves a reader on another lane, once per record (seen): a later re-pick of that reader by its own rules is
-- not undone.
function LaneSwitchRules.Follow(s)
	local record = s.record
	if not LaneSwitchRules.Fresh(record, s.now) or not s.standing then
		return nil
	end
	if record.lane == nil or record.lane == s.lane or (s.seen ~= nil and s.seen == record.at) then
		return nil
	end
	return record.lane
end

return LaneSwitchRules
