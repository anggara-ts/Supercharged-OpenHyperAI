-- Keep laning and retreat from walking into an enemy Bramble Maze (#310, game 110 review: Spirit Breaker and Huskar
-- logged `rooted` 17 times before 11:00, often on mazes already standing 3-7s; 32 of the game's 56 first roots came 1s
-- or more after the cast, when every bramble had grown). The maze is the cast spot the enemy cast callback reports
-- (BrambleProbe.EnemyMazes), a disk of MazeAvoidRules.RADIUS for 12s; the geometry is in maze_avoid_rules.lua.
--
-- Runs from the item think (ability_item_usage_generic.lua, next to the Serpent Ward walk-out), which acts after the
-- mode thinks: retreat's movement is Valve's own Think, and laning moves from many places, so this is the one spot
-- that sees the order both make. While the bot is in laning or retreat and walking toward a fresh maze, at its edge
-- or outside (MazeAvoidRules.INNER to RADIUS + BAND from its spot), it steps out for HOLD seconds:
--   laning   straight out from the spot (back the way it came) and the rest of the item think waits that frame, so
--            no timed last hit walks it back in;
--   retreat  out and around, turned toward the fountain side; items still run after it.
-- A bot that stands still or walks away from the spot is left alone, and so is one deeper inside (the maze landed on
-- him): where the brambles stand inside the 500 area is not in the game data, so no exit path is guessed.
-- [SHy-BRAMBLE] t= <hero> step-out kind=laning|retreat caster= age= dist= to= hp=, once per maze and bot (the rooted
-- line's stepped=yes/no says whether a stepped-out bot was still caught by that maze).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local BrambleProbe = require(GetScriptDirectory() .. "/lib/systems/bramble_probe")
local Rules = require(GetScriptDirectory() .. "/lib/systems/maze_avoid_rules")

local MazeAvoid = {}

-- How long one step out is held before the next look (judgement value: about 150 range at 300 move speed).
MazeAvoid.HOLD = 0.5

local function ModeKind(bot)
	local mode = bot:GetActiveMode()
	if mode == BOT_MODE_LANING then
		return "laning"
	elseif mode == BOT_MODE_RETREAT then
		return "retreat"
	end
	return nil
end

-- Brambles root on touch; not while he cannot move or is debuff immune (datafeed immunity 4: the root does not
-- pierce debuff immunity).
local function CanStep(bot)
	return bot:IsAlive()
		and not bot:IsRooted()
		and not bot:IsStunned()
		and not bot:IsChanneling()
		-- A move order would cancel a spell in its cast point (an escape or a stun on the way home).
		and not bot:IsUsingAbility()
		and not bot:IsCastingAbility()
		and not bot:IsMagicImmune()
end

local function Log(bot, kind, maze, dist, toX, toY)
	pcall(
		print,
		string.format(
			"[SHy-BRAMBLE] t=%.1f %s step-out kind=%s caster=%s age=%.1f dist=%.0f to=%.0f,%.0f hp=%.2f",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			kind,
			maze.caster or "?",
			DotaTime() - maze.at,
			dist,
			toX,
			toY,
			Fu.GetHP(bot)
		)
	)
end

-- True when it ordered a step this frame and the rest of the item think should wait (laning only).
function MazeAvoid.Step(bot)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	BrambleProbe.Install()
	local now = DotaTime()
	local mazes = BrambleProbe.EnemyMazes(bot:GetTeam(), now)
	if #mazes == 0 then
		bot._mazeAvoidHold = nil
		return false
	end
	local kind = ModeKind(bot)
	if kind == nil or not CanStep(bot) then
		bot._mazeAvoidHold = nil
		return false
	end
	local hold = bot._mazeAvoidHold
	if hold ~= nil and hold.kind == kind and now < hold.untilAt and now - hold.castAt <= Rules.DURATION then
		if GetUnitToLocationDistance(bot, hold.to) > 40 then
			bot:Action_MoveToLocation(hold.to)
			return kind == "laning"
		end
	end
	bot._mazeAvoidHold = nil
	local location = bot:GetLocation()
	local okVelocity, velocity = pcall(function()
		return bot:GetVelocity()
	end)
	if not okVelocity or velocity == nil then
		return false
	end
	local maze, dist = Rules.Entering(mazes, now, location.x, location.y, velocity.x, velocity.y)
	if maze == nil then
		return false
	end
	local fountain = Fu.GetTeamFountain()
	local toX, toY = Rules.StepOut(maze, location.x, location.y, kind, fountain.x, fountain.y, velocity.x, velocity.y)
	local to = Vector(toX, toY, location.z)
	if not IsLocationPassable(to) then
		-- Turned toward the fountain lands on a cliff or a tree line: straight out instead.
		toX, toY = Rules.StepOut(maze, location.x, location.y, "laning", nil, nil, velocity.x, velocity.y)
		to = Vector(toX, toY, location.z)
		if not IsLocationPassable(to) then
			return false
		end
	end
	if bot._mazeAvoidCastAt ~= maze.at then
		bot._mazeAvoidCastAt = maze.at
		Log(bot, kind, maze, dist, toX, toY)
	end
	bot._mazeAvoidHold = { kind = kind, castAt = maze.at, untilAt = now + MazeAvoid.HOLD, to = to }
	bot:Action_MoveToLocation(to)
	return kind == "laning"
end

return MazeAvoid
