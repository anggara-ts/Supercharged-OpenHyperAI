-- Pure rules for the laning harass (#71). No API calls: the laning mode passes plain numbers, so tests/ can check them.
local LaneHarassRules = {}

-- Heroes with an attack range above this are ranged (the laning mode's own melee / ranged split: LastHitRisk and
-- LaneStandOff use 326). Game files 7.42: the shortest ranged hero attacks are Luna 330, Morphling 350, Gyrocopter
-- 365 and Zeus 380.
LaneHarassRules.RANGED_ABOVE = 326

-- Harass and reset (#71): with fresh enemy creeps near (a hit on their hero turns them on us), a ranged bot still takes
-- one hit and then steps back toward its fountain so they lose it. Returns nil when the reset may go, else the first
-- gate that stops it, for [SHy-HARASS] noreset=:
--   melee     not a ranged hero
--   hp        HP 60% or less
--   fresh     more than 2 fresh creeps near
--   hitting   a creep is already hitting us
--   tower     the target or the bot is by the enemy T1
--   cooldown  a reset ran less than 6s ago
-- Game 059: Zeus (range 365 by the API) skipped it twice (fresh=1, hitting=0, HP 88% and 94%) because the gate wanted
-- range 400 or more.
function LaneHarassRules.ResetBlock(attackRange, hpRatio, fresh, hitting, safeTarget, cooldownReady)
	if attackRange <= LaneHarassRules.RANGED_ABOVE then
		return "melee"
	end
	if hpRatio <= 0.6 then
		return "hp"
	end
	if fresh > 2 then
		return "fresh"
	end
	if hitting > 0 then
		return "hitting"
	end
	if not safeTarget then
		return "tower"
	end
	if not cooldownReady then
		return "cooldown"
	end
	return nil
end

-- Where a harass ends (#386, sparring game vs mudbot, maintainer: "they also seem to wait on enemy side of creep wave
-- after harassing, not getting back to safe side"). The reset stepped 350 toward the fountain from wherever the bot
-- stood (reset-end moved=295-613), and a plain harass (why=-, t=49 Death Prophet, t=307 Sniper) or the offside poke had
-- no step back at all. Now a harass ends on our side of the wave: behind our creep front by RESET_BEHIND, or at the
-- laning wait spot when that lies farther back. All positions are plain { x, y } tables: line = our lane front moved
-- RESET_BEHIND toward our base (GetLaneFrontLocation(team, lane, -RESET_BEHIND)), front = our lane front itself; the
-- lane direction there is line -> front.
LaneHarassRules.RESET_BEHIND = 200
-- A point within this past the line still counts as our side.
LaneHarassRules.RESET_SIDE_PAD = 50
-- The walk back ends within this of its goal (or once on our side).
LaneHarassRules.RESET_REACH = 100
-- The walk's time: distance / move speed + RESET_WALK_PAD, at most RESET_WALK_MAX s (the creep-aggro step stays off
-- while a reset runs).
LaneHarassRules.RESET_WALK_PAD = 0.5
LaneHarassRules.RESET_WALK_MAX = 4
-- A harass that stopped this recently, with the bot on their side, still gets the walk back ("after").
LaneHarassRules.RESET_AFTER_SECS = 3

local function along(point, line, front)
	local dx, dy = front.x - line.x, front.y - line.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return nil
	end
	return ((point.x - line.x) * dx + (point.y - line.y) * dy) / len
end

-- "ours" when the point is not past the line toward the enemy (more than RESET_SIDE_PAD), else "theirs".
function LaneHarassRules.ResetSide(point, line, front)
	local d = along(point, line, front)
	if d == nil or d <= LaneHarassRules.RESET_SIDE_PAD then
		return "ours"
	end
	return "theirs"
end

-- Where the walk back goes: "back" (the bot is already on our side: the old 350 step toward the fountain), "wait" (the
-- wait spot, when it lies behind the line) or "line".
function LaneHarassRules.ResetGoal(bot, line, front, wait)
	if LaneHarassRules.ResetSide(bot, line, front) == "ours" then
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
function LaneHarassRules.ResetNeeded(kind, side)
	return kind == "aggro" or side == "theirs"
end

-- Seconds the walk back may take.
function LaneHarassRules.ResetWalkTime(dist, speed)
	return math.min(
		LaneHarassRules.RESET_WALK_MAX,
		(dist or 0) / math.max(100, speed or 0) + LaneHarassRules.RESET_WALK_PAD
	)
end

-- The walk back is done: at the goal, or on our side (not for "back", which runs its time as before).
function LaneHarassRules.ResetDone(goal, side, distToGoal)
	if goal == "back" then
		return false
	end
	return (distToGoal or math.huge) <= LaneHarassRules.RESET_REACH or side == "ours"
end

return LaneHarassRules
