-- Pure rules for the Roshan diagnostics of bots/lib/systems/roshan_trace.lua (#404). No bot API calls.
--   SeenPlace / SeenLogDue: where Roshan is when the team sees him (`[SHy-ROSH] seen at= place= clockPit=`), to settle
--     which lair he uses by the clock, how long his walk between the lairs takes, and whether a "seen at a lair" read
--     (#87's RoshanRules.AtLair, 700) is him standing there or him walking past.
--   EmptyPitDue: a bot in Roshan mode standing at the take spot while Roshan is not seen (`[SHy-ROSH] empty-pit`).
--   CalledElsewhereDue: a bot whose Roshan desire is a call while another mode runs (`[SHy-ROSH] called-elsewhere`).
local RoshanTraceRules = {}

-- Farther than this from both lair centers, a sighting reads as Roshan walking between the lairs, not in a lair. The
-- number is the #404 card's (game 50:30 sparring log: the bots stood about 520 from the pit center); the lair size is
-- not in the game files (npc_units has no lair entity), so it is an estimate the `seen` lines check.
RoshanTraceRules.LAIR_WALK_RANGE = 400
-- A sighting this long after the last one is a new sighting (one line each).
RoshanTraceRules.NEW_SIGHT_GAP = 10
-- After a lair change, the walk is traced: a line every WATCH_EVERY seconds while he is seen, for WATCH_WINDOW seconds.
RoshanTraceRules.WATCH_WINDOW = 150
RoshanTraceRules.WATCH_EVERY = 5
RoshanTraceRules.PLACE_EVERY = 2
-- The empty-pit line: a bot within EMPTY_PIT_RANGE of the take spot, Roshan not seen for EMPTY_PIT_SECONDS (the #404
-- card's numbers: dist < 700, about 8 s), one line per bot every EMPTY_PIT_EVERY seconds while it lasts.
RoshanTraceRules.EMPTY_PIT_RANGE = 700
RoshanTraceRules.EMPTY_PIT_SECONDS = 8
RoshanTraceRules.EMPTY_PIT_EVERY = 10
-- A desire at or above CALL_DESIRE is a Roshan call (the gather answers 0.96, a finish 0.90+); the bot counts as called
-- elsewhere once it has stayed out of Roshan mode for CALLED_GRACE seconds of the call (the switch takes a think or two).
RoshanTraceRules.CALL_DESIRE = 0.9
RoshanTraceRules.CALLED_GRACE = 2
-- A desire under this ends the call (mode_roshan_generic.lua LogDesireChange's on / off line uses the same 0.3).
RoshanTraceRules.CALL_OFF = 0.3

local function Dist2(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- loc, radiantLair, direLair: Vectors or { x =, y = } tables. Returns place ("radiant" | "dire" | "walking"), the
-- distance to the radiant lair and to the dire lair. A location inside LAIR_WALK_RANGE of a lair is that lair.
function RoshanTraceRules.SeenPlace(loc, radiantLair, direLair)
	if loc == nil or radiantLair == nil or direLair == nil then
		return "unknown", -1, -1
	end
	local toRadiant, toDire = Dist2(loc, radiantLair), Dist2(loc, direLair)
	if toRadiant <= RoshanTraceRules.LAIR_WALK_RANGE and toRadiant <= toDire then
		return "radiant", toRadiant, toDire
	end
	if toDire <= RoshanTraceRules.LAIR_WALK_RANGE then
		return "dire", toRadiant, toDire
	end
	return "walking", toRadiant, toDire
end

-- Seconds since the last lair change (Fu.GetCurrentRoshanLocation: the clock lair changes every `period` seconds from
-- `first` on), or nil before the first change.
function RoshanTraceRules.SinceSwitch(now, first, period)
	if now == nil or first == nil or period == nil or period <= 0 or now < first then
		return nil
	end
	return (now - first) % period
end

-- state: the team's trace { seenAt = last sighting, logAt = last line, place = last place }, or nil. Returns due, why:
-- "new" (first sighting, or after NEW_SIGHT_GAP unseen), "place" (he went from a lair to walking, or back), "walk"
-- (within WATCH_WINDOW of a lair change, every WATCH_EVERY seconds), or false.
function RoshanTraceRules.SeenLogDue(state, now, place, sinceSwitch)
	if state == nil or state.seenAt == nil or now - state.seenAt >= RoshanTraceRules.NEW_SIGHT_GAP then
		return true, "new"
	end
	-- A place change prints at most every PLACE_EVERY seconds: Roshan fighting on the 400 line would flip it each think.
	if place ~= state.place and now - (state.logAt or -math.huge) >= RoshanTraceRules.PLACE_EVERY then
		return true, "place"
	end
	if
		sinceSwitch ~= nil
		and sinceSwitch <= RoshanTraceRules.WATCH_WINDOW
		and now - (state.logAt or -math.huge) >= RoshanTraceRules.WATCH_EVERY
	then
		return true, "walk"
	end
	return false, nil
end

-- s = { inRoshan, desire, takeDist, seenAge (nil: never seen), roshAlive, now, logAt }. True when the bot runs the
-- Roshan mode on a live answer (desire at or above CALL_OFF), stands within EMPTY_PIT_RANGE of the take spot, Roshan
-- is up by the timer and has not been seen for EMPTY_PIT_SECONDS, and the last line is EMPTY_PIT_EVERY seconds old.
function RoshanTraceRules.EmptyPitDue(s)
	if s == nil or not s.inRoshan or not s.roshAlive then
		return false
	end
	if (s.desire or 0) < RoshanTraceRules.CALL_OFF then
		return false
	end
	if s.takeDist == nil or s.takeDist < 0 or s.takeDist > RoshanTraceRules.EMPTY_PIT_RANGE then
		return false
	end
	if s.seenAge ~= nil and s.seenAge < RoshanTraceRules.EMPTY_PIT_SECONDS then
		return false
	end
	return (s.now or 0) - (s.logAt or -math.huge) >= RoshanTraceRules.EMPTY_PIT_EVERY
end

-- state: the bot's { calledAt = when this call began, logged = printed for this call }, updated in place. desire: this
-- think's Roshan answer; inRoshan: the bot's running mode is Roshan. Returns true once per call, when the bot has been
-- called for CALLED_GRACE seconds and is still in another mode. A desire under CALL_OFF ends the call.
function RoshanTraceRules.CalledElsewhereDue(state, now, desire, inRoshan)
	if state == nil then
		return false
	end
	if (desire or 0) < RoshanTraceRules.CALL_OFF then
		state.calledAt, state.logged = nil, nil
		return false
	end
	if (desire or 0) < RoshanTraceRules.CALL_DESIRE then
		return false
	end
	if state.calledAt == nil then
		state.calledAt = now
	end
	if inRoshan or state.logged or now - state.calledAt < RoshanTraceRules.CALLED_GRACE then
		return false
	end
	state.logged = true
	return true
end

return RoshanTraceRules
