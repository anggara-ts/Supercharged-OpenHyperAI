-- Laning: a harass ends on our side of the wave (#386, sparring game vs mudbot on build 499d4dd, maintainer: "they also
-- seem to wait on enemy side of creep wave after harassing, not getting back to safe side"). The harass-and-reset
-- stepped 350 toward the fountain from wherever the bot stood (reset-end moved=295-613), and a plain harass (why=-) or
-- the offside poke had no step back. Now:
--   - aggro    the harass-and-reset (creep aggro, ranged, unchanged gates): one hit, then the walk back;
--   - plain    a ranged hero's plain harass, from their side of our creep front: one hit, then the walk back;
--   - offside  a ranged hero's offside poke, from their side: the same;
--   - after    any harass (melee too) that stopped within RESET_AFTER_SECS with the bot on their side: the walk back.
-- The walk goes behind our creep front by 200, or to the laning wait spot when that lies farther back, and ends there or
-- once the bot is on our side (at most 4 s). When the bot is already on our side (an aggro reset there), it keeps the old
-- 350 step toward the fountain. Pure rules: lane_harass_reset_rules.lua (tests/test_lane_harass_reset_rules.lua).
-- [SHy-HARASS] reset-end ... kind=aggro|plain|offside|after side=ours|theirs goal=wait|line|back walked=yes|no laning=yes|no
--   (appended to the old reset-end line; side: where the bot is at the end, walked: the laning Think ordered a step,
--   laning: laning is the active mode at the end; a reset that ends in another mode, e.g. retreat, may end on theirs)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset_rules")

local X = {}

local function point(v)
	return { x = v.x, y = v.y }
end

-- Our lane front moved RESET_BEHIND toward our base, and the front itself.
local function lanePoints(lane)
	local team = GetTeam()
	return GetLaneFrontLocation(team, lane, -Rules.RESET_BEHIND), GetLaneFrontLocation(team, lane, 0)
end

-- "ours" | "theirs" for the bot in this lane ("-" with no lane).
function X.Side(bot, lane)
	if lane == nil then
		return "-"
	end
	local line, front = lanePoints(lane)
	return Rules.ResetSide(point(bot:GetLocation()), point(line), point(front))
end

-- A new reset for a harass on target (kind: see the header), or nil when it needs none (a plain / offside / after one
-- with the bot on our side). after: the hit already went out (the walk starts at once).
function X.New(bot, target, kind, lane)
	if kind ~= "aggro" and not Rules.ResetNeeded(kind, X.Side(bot, lane)) then
		return nil
	end
	local at = GameTime()
	if kind == "after" then
		at = math.min(at, bot:GetLastAttackTime())
	end
	return {
		target = target,
		at = at,
		untilTime = DotaTime() + 2.5,
		from = bot:GetLocation(),
		steps = 0,
		kind = kind,
		lane = lane,
	}
end

-- A harass order this think (plain / offside): remembered for the "after" walk.
function X.Harassed(bot, target)
	bot._harassLast = { at = DotaTime(), target = target }
end

-- The "after" walk: a harass stopped within RESET_AFTER_SECS with the bot on their side. Returns the reset or nil.
function X.After(bot, lane)
	local last = bot._harassLast
	if last == nil or DotaTime() - last.at > Rules.RESET_AFTER_SECS then
		return nil
	end
	bot._harassLast = nil
	return X.New(bot, last.target, "after", lane)
end

-- One think of the walk back (the hit went out). standOff: the laning wait spot's stand-off. Returns true when the
-- walk is done (the caller ends the reset).
function X.Step(bot, reset, standOff)
	local now = DotaTime()
	if reset.goalKind == nil then
		reset.goalKind = "back"
		if reset.lane ~= nil then
			local line, front = lanePoints(reset.lane)
			local wait = GetLaneFrontLocation(GetTeam(), reset.lane, -math.max(standOff or 0, Rules.RESET_BEHIND))
			reset.goalKind = Rules.ResetGoal(point(bot:GetLocation()), point(line), point(front), point(wait))
			if reset.goalKind == "wait" then
				reset.goal = wait
			elseif reset.goalKind == "line" then
				reset.goal = line
			end
		end
		if reset.goal ~= nil then
			local walk = Rules.ResetWalkTime(GetUnitToLocationDistance(bot, reset.goal), bot:GetCurrentMovementSpeed())
			reset.untilTime = math.max(reset.untilTime, now + walk)
		end
	end
	if reset.goal == nil then
		bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 350))
		return false
	end
	if Rules.ResetDone(reset.goalKind, X.Side(bot, reset.lane), GetUnitToLocationDistance(bot, reset.goal)) then
		return true
	end
	bot:Action_MoveToLocation(reset.goal)
	return false
end

return X
