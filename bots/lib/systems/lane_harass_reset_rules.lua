-- Laning: where a harass ends (#386). Pure rules for bots/lib/systems/lane_harass_reset.lua
-- (tests/test_lane_harass_reset_rules.lua). The gates of the creep-aggro harass-and-reset itself stay in
-- lane_harass_rules.lua.
local LaneHarassResetRules = {}

-- Where a harass ends (#386, sparring game vs mudbot, maintainer: "they also seem to wait on enemy side of creep wave
-- after harassing, not getting back to safe side"). The reset stepped 350 toward the fountain from wherever the bot
-- stood (reset-end moved=295-613), and a plain harass (why=-, t=49 Death Prophet, t=307 Sniper) or the offside poke had
-- no step back at all. Now a harass ends on our side of the wave: behind our creep front by RESET_BEHIND, or at the
-- laning wait spot when that lies farther back. All positions are plain { x, y } tables: line = our lane front moved
-- RESET_BEHIND toward our base (GetLaneFrontLocation(team, lane, -RESET_BEHIND)), front = our lane front itself; the
-- lane direction there is line -> front.
LaneHarassResetRules.RESET_BEHIND = 200
-- A point within this past the line still counts as our side.
LaneHarassResetRules.RESET_SIDE_PAD = 50
-- The walk back ends within this of its goal (or once on our side).
LaneHarassResetRules.RESET_REACH = 100
-- The walk's time: distance / move speed + RESET_WALK_PAD, at most RESET_WALK_MAX s (the creep-aggro step stays off
-- while a reset runs).
LaneHarassResetRules.RESET_WALK_PAD = 0.5
LaneHarassResetRules.RESET_WALK_MAX = 4
-- A harass that stopped this recently, with the bot on their side, still gets the walk back ("after").
LaneHarassResetRules.RESET_AFTER_SECS = 3

local function along(point, line, front)
	local dx, dy = front.x - line.x, front.y - line.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return nil
	end
	return ((point.x - line.x) * dx + (point.y - line.y) * dy) / len
end

-- "ours" when the point is not past the line toward the enemy (more than RESET_SIDE_PAD), else "theirs".
function LaneHarassResetRules.ResetSide(point, line, front)
	local d = along(point, line, front)
	if d == nil or d <= LaneHarassResetRules.RESET_SIDE_PAD then
		return "ours"
	end
	return "theirs"
end

-- Where the walk back goes: "back" (the bot is already on our side: the old 350 step toward the fountain), "wait" (the
-- wait spot, when it lies behind the line) or "line".
function LaneHarassResetRules.ResetGoal(bot, line, front, wait)
	if LaneHarassResetRules.ResetSide(bot, line, front) == "ours" then
		return "back"
	end
	local d = wait ~= nil and along(wait, line, front) or nil
	if d ~= nil and d <= 0 then
		return "wait"
	end
	return "line"
end

-- Does this harass get a reset? kind: "aggro" (the creep-aggro hit and step, always), "plain" / "offside" (a ranged
-- hero's plain harass or offside poke) and "after" (a harass that stopped): only from their side.
function LaneHarassResetRules.ResetNeeded(kind, side)
	return kind == "aggro" or side == "theirs"
end

-- Seconds the walk back may take.
function LaneHarassResetRules.ResetWalkTime(dist, speed)
	return math.min(
		LaneHarassResetRules.RESET_WALK_MAX,
		(dist or 0) / math.max(100, speed or 0) + LaneHarassResetRules.RESET_WALK_PAD
	)
end

-- The walk back is done: at the goal, or on our side (not for "back", which runs its time as before).
function LaneHarassResetRules.ResetDone(goal, side, distToGoal)
	if goal == "back" then
		return false
	end
	return (distToGoal or math.huge) <= LaneHarassResetRules.RESET_REACH or side == "ours"
end

return LaneHarassResetRules
