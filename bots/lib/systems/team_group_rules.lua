-- Shared bot system: pure rules for a team that must not walk into a grouped enemy one bot at a time (#303), plus a
-- few thin readers of the bot API. The rules take plain numbers, so tests/test_team_group_rules.lua can pin them with
-- game values; the readers at the end (PresentAllies, PresentList, Log) are the only code that calls the bot API.
--
-- Registered once on Fu (bots/lib/func_utils.lua) as Fu.TeamGroup, so a mode or hero file adds no top-level local.
--
-- What the numbers are: choices of the maintainer's review (2026-11-29), not game data. Every one is a field of the
-- returned table so a test or a later change can read it.
--   * A human counts as present only within PRESENT_RADIUS (1600, the radius of defend.lua's defendRadius): a human
--     who farms another lane is not at the tower, and the bots must not count on them.
--   * A push of GROUP_ENEMIES (3) or more heroes at a T1 / T2 is a grouped push; below that the old lane rules run.
--   * A bot goes in (initiates) when the allies grouped around it can follow up (FollowersNeeded), or the tower is
--     about to fall (TOWER_FALLING_HP), or the old rules read the fight as ours (stronger / ancient low).
--   * Until then it holds HOLD_BEHIND units behind the tower on the fountain side, and may chip one enemy that is
--     within ChipReach of it. It never walks to reach a target.
local TeamGroupRules = {}

-- A human is present within this distance of the point asked about (units).
TeamGroupRules.PRESENT_RADIUS = 1600
-- Enemy heroes at a tower that make it a grouped push.
TeamGroupRules.GROUP_ENEMIES = 3
-- Allies this close to a bot count as grouped with it (they can follow up on an initiate).
TeamGroupRules.FOLLOW_RADIUS = 900
-- Fewest grouped allies (the bot included) that can start a fight.
TeamGroupRules.MIN_FOLLOWERS = 2
-- Grouped allies needed = enemies - INITIATE_SLACK (at least MIN_FOLLOWERS); one less while committed.
TeamGroupRules.INITIATE_SLACK = 1
TeamGroupRules.COMMIT_SLACK = 1
-- A fight started stays started this long, so one death does not flip the team back to holding (#165).
TeamGroupRules.COMMIT_SECONDS = 6
-- A T1 / T2 under this HP ratio with a grouped push at it is about to fall: go in. defend.lua gives the lane up under
-- 0.25 ("tower-low-or-no-tp"), the Glyph saves under 0.36 (glyph_rules.lua TOWER_SAVE_HP).
TeamGroupRules.TOWER_FALLING_HP = 0.35
-- Where a holding bot waits: this far behind the tower, toward the fountain.
TeamGroupRules.HOLD_BEHIND = 700
-- An enemy hero closer than this to a holding bot is a threat: step back instead of chipping.
TeamGroupRules.DANGER_RADIUS = 600
-- Chip reach: at least CHIP_REACH, or the bot's attack range plus CHIP_BUFFER (a ranged hero's spells reach about as
-- far as its attack range or a little more). A melee hero's reach is the minimum, so it holds.
TeamGroupRules.CHIP_REACH = 700
TeamGroupRules.CHIP_BUFFER = 100
-- A decision line repeats at most this often while it does not change (seconds).
TeamGroupRules.LOG_SECONDS = 5

-- Is a unit at dist from the point present? A bot is present within radius; a human only within PRESENT_RADIUS too.
function TeamGroupRules.IsPresent(isHuman, dist, radius)
	if dist == nil then
		return false
	end
	local limit = radius or TeamGroupRules.PRESENT_RADIUS
	if isHuman then
		limit = math.min(limit, TeamGroupRules.PRESENT_RADIUS)
	end
	return dist <= limit
end

-- Count entries { human = bool, dist = number }: returns present, humans present, humans not present.
function TeamGroupRules.Count(entries, radius)
	local present, humansNear, humansFar = 0, 0, 0
	for _, entry in ipairs(entries or {}) do
		if TeamGroupRules.IsPresent(entry.human, entry.dist, radius) then
			present = present + 1
			if entry.human then
				humansNear = humansNear + 1
			end
		elseif entry.human then
			humansFar = humansFar + 1
		end
	end
	return present, humansNear, humansFar
end

-- Allies grouped around the bot that an initiate needs, the bot included. committed = a fight already started.
function TeamGroupRules.FollowersNeeded(enemies, committed)
	local slack = TeamGroupRules.INITIATE_SLACK
	if committed then
		slack = slack + TeamGroupRules.COMMIT_SLACK
	end
	return math.max(TeamGroupRules.MIN_FOLLOWERS, (enemies or 0) - slack)
end

-- The lane decision at a T1 / T2 with enemy heroes at it. s = {
--   enemies    enemy heroes at the tower
--   present    our heroes at the tower (a human only within PRESENT_RADIUS), the bot included
--   grouped    our heroes within FOLLOW_RADIUS of the bot, the bot included
--   towerHp    the tower's HP ratio (nil: unknown)
--   stronger   the old lane rules read the fight as ours (Fu.WeAreStronger, or the Ancient is low)
--   committed  a fight this bot started is still on
--   order      a human's defend order is on (#222): it goes in against a grouped push too
-- }
-- Returns action, why, need. action is "hold" or "initiate"; nil (why "small") when fewer than GROUP_ENEMIES enemy
-- heroes are at the tower, so the old lane rules decide.
function TeamGroupRules.LaneDecision(s)
	local enemies = s.enemies or 0
	local need = TeamGroupRules.FollowersNeeded(enemies, s.committed)
	if enemies < TeamGroupRules.GROUP_ENEMIES then
		return nil, "small", need
	end
	if s.order then
		return "initiate", "order", need
	end
	if s.towerHp ~= nil and s.towerHp <= TeamGroupRules.TOWER_FALLING_HP then
		return "initiate", "tower-falling", need
	end
	if s.stronger then
		return "initiate", "stronger", need
	end
	if (s.grouped or 0) >= need then
		return "initiate", "allies-grouped", need
	end
	if (s.present or 0) < need then
		return "hold", "outnumbered", need
	end
	return "hold", "waiting-for-group", need
end

-- How far a holding bot may chip from, given its attack range.
function TeamGroupRules.ChipReach(attackRange)
	return math.max(TeamGroupRules.CHIP_REACH, (attackRange or 0) + TeamGroupRules.CHIP_BUFFER)
end

-- The one enemy to chip: the nearest of entries { unit = handle, dist = number } within reach (the one nearest to us
-- is the one that stands away from its group; the rest stay out of reach). nil when none is within reach.
function TeamGroupRules.ChipTarget(entries, reach)
	local best = nil
	for _, entry in ipairs(entries or {}) do
		if entry.dist ~= nil and entry.dist <= reach and (best == nil or entry.dist < best.dist) then
			best = entry
		end
	end
	return best
end

-- Is an enemy this far from a holding bot too close to stand and chip?
function TeamGroupRules.IsPressed(nearestEnemyDist)
	return nearestEnemyDist ~= nil and nearestEnemyDist < TeamGroupRules.DANGER_RADIUS
end

-- The weight of one hero in the team push lane's cost (push.lua WhichLaneToPush). A support's lane counts less (x1.5
-- cost); a core counts the same for a human and a bot. Before #303 a human core's cost was x0.2, so the team push
-- lane was wherever the human stood and the bots walked there one by one.
function TeamGroupRules.LaneCostWeight(isCore)
	if isCore then
		return 1
	end
	return 1.5
end

-- Do the cohesion boosts of push.lua (the 8s lane lock, the push floors, the supports following a lane, the push
-- after a defend) apply to this team? They did only when no human played on either team. Now they apply to every team
-- with at least one bot, a human or not. botCount = bots on the team.
function TeamGroupRules.CohesionBoosts(botCount)
	return (botCount or 0) >= 1
end

local function formatValue(value)
	if type(value) == "number" then
		if value == math.floor(value) then
			return string.format("%d", value)
		end
		return string.format("%.2f", value)
	end
	return tostring(value)
end

-- One decision line: [SHy-DEFEND] t=<s> <hero> lane-<kind> key=value ... (fields = { { key, value }, ... }).
-- kind: hold, chip, initiate (a decision) or count (a human changed a count).
function TeamGroupRules.Format(now, hero, kind, fields)
	local parts = {}
	for _, field in ipairs(fields or {}) do
		parts[#parts + 1] = field[1] .. "=" .. formatValue(field[2])
	end
	return string.format("[SHy-DEFEND] t=%.0f %s lane-%s %s", now, hero, kind, table.concat(parts, " "))
end

-- state = { key, at }: print when the key changed or LOG_SECONDS passed. Updates state when it says yes.
function TeamGroupRules.ShouldLog(state, key, now)
	if state.key ~= key or now - (state.at or -999) >= TeamGroupRules.LOG_SECONDS then
		state.key, state.at = key, now
		return true
	end
	return false
end

-- Bot API readers (not tested with the stub).

-- Our alive heroes (not illusions) near a location: how many are present (a human only within PRESENT_RADIUS of it),
-- how many of those are humans, and how many humans are alive but not present. radius limits the bots.
function TeamGroupRules.PresentAllies(location, radius)
	local entries = {}
	if location == nil then
		return 0, 0, 0
	end
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and not member:IsIllusion() then
			entries[#entries + 1] = { human = not member:IsBot(), dist = GetUnitToLocationDistance(member, location) }
		end
	end
	return TeamGroupRules.Count(entries, radius)
end

-- The heroes of a list (already within some radius of location) without the humans who are not present there.
function TeamGroupRules.PresentList(heroes, location)
	local kept = {}
	for _, hero in ipairs(heroes or {}) do
		local human = hero.IsBot ~= nil and not hero:IsBot()
		if not human or TeamGroupRules.IsPresent(true, GetUnitToLocationDistance(hero, location)) then
			kept[#kept + 1] = hero
		end
	end
	return kept
end

-- Print one decision line for the bot, at most every LOG_SECONDS per kind while its why does not change.
function TeamGroupRules.Log(bot, kind, why, fields)
	bot._teamGroupLog = bot._teamGroupLog or {}
	bot._teamGroupLog[kind] = bot._teamGroupLog[kind] or {}
	if not TeamGroupRules.ShouldLog(bot._teamGroupLog[kind], why, DotaTime()) then
		return
	end
	local hero = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	pcall(print, TeamGroupRules.Format(DotaTime(), hero, kind, fields))
end

return TeamGroupRules
