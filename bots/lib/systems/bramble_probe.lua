-- Bramble Maze probe (#310, game 095): can a bot see Dark Willow's brambles? Dire's Huskar walked onto them in lane
-- and logged `rooted` 15 times (34 for Dire); nothing in the bot code avoids them. Before any avoidance is written,
-- this logs what the bot API exposes, once per cast and team, about a second after an enemy Bramble Maze:
--   the cast    InstallCastCallback(-1, fn) reports `dark_willow_bramble_maze` with its `location` (game 068,
--               docs/BOT_API_RUNTIME.md), shared through EnemySpells.AddCastListener;
--   the units   GetUnitList for the thinker, enemy-other and enemy lists: how many units stand within SCAN_RADIUS of
--               the cast spot, their names, and how many carry modifier_dark_willow_bramble_maze (the danger modifier
--               Fu.IsLocationDangerous already looks for on enemy units, never checked in a game);
--   the zones   GetAvoidanceZones(): how many, and how many within SCAN_RADIUS.
-- And `[SHy-BRAMBLE] rooted` when a bot carries the bramble root, with the distance to the latest cast spot.
-- Datafeed 7.42 (npc_dota_hero_dark_willow.txt, 2026-11-30): placement_count 8 within placement_range 500 of the point,
-- placement_duration 12s, initial_creation_delay 0.3 then one every 0.075s (all 8 by ~0.85s), latch_range 90, root
-- latch_duration 1.0 / 1.5 / 2.0 / 2.5s. Movement reads the casts through BrambleProbe.EnemyMazes
-- (bots/lib/systems/maze_avoid.lua keeps laning and retreat from walking into a fresh maze, #310 game 110).
local MazeAvoidRules = require(GetScriptDirectory() .. "/lib/systems/maze_avoid_rules")

local BrambleProbe = {}

BrambleProbe.SPELL = "dark_willow_bramble_maze"
BrambleProbe.MODIFIER = "modifier_dark_willow_bramble_maze"
BrambleProbe.DURATION = 12
BrambleProbe.PROBE_AFTER = 1.0
BrambleProbe.SCAN_RADIUS = 700

local casts = {} -- { at, location, team, caster, probed = { [team] = true } }
local installed = false

function BrambleProbe.OnCast(cast)
	if type(cast) ~= "table" or cast.spell ~= BrambleProbe.SPELL or cast.location == nil then
		return
	end
	local now = DotaTime()
	local kept = {}
	for _, old in ipairs(casts) do
		if now - old.at <= BrambleProbe.DURATION then
			kept[#kept + 1] = old
		end
	end
	kept[#kept + 1] = {
		at = now,
		location = cast.location,
		team = cast.team,
		caster = cast.heroName and (string.gsub(cast.heroName, "npc_dota_hero_", "")) or "?",
		probed = {},
	}
	casts = kept
end

function BrambleProbe.Install()
	if installed then
		return
	end
	installed = true
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		EnemySpells.AddCastListener(BrambleProbe.OnCast)
	end
end

local function shortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and type(name) == "string" and (string.gsub(name, "npc_dota_", "")) or "?"
end

local function nearSpot(loc, spot, radius)
	return loc ~= nil and (loc.x - spot.x) ^ 2 + (loc.y - spot.y) ^ 2 <= radius * radius
end

-- One line per list: units within SCAN_RADIUS of the spot, with the bramble modifier, and up to 8 names.
local function probeList(bot, cast, label, listId, age)
	if listId == nil then
		return
	end
	local ok, units = pcall(GetUnitList, listId)
	local near, withMod, names, seen = 0, 0, {}, {}
	for _, unit in pairs(ok and units or {}) do
		local valid = unit ~= nil and not unit:IsNull()
		if valid and nearSpot(unit:GetLocation(), cast.location, BrambleProbe.SCAN_RADIUS) then
			near = near + 1
			local okMod, has = pcall(function()
				return unit:HasModifier(BrambleProbe.MODIFIER)
			end)
			if okMod and has then
				withMod = withMod + 1
			end
			local name = shortName(unit)
			if not seen[name] and #names < 8 then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-BRAMBLE] t=%.1f %s probe caster=%s at=%.0f,%.0f age=%.1f list=%s ok=%s near=%d mod=%d names=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			cast.caster,
			cast.location.x,
			cast.location.y,
			age,
			label,
			tostring(ok),
			near,
			withMod,
			#names > 0 and table.concat(names, ",") or "-"
		)
	)
end

local function probeZones(bot, cast, age)
	local ok, zones = pcall(GetAvoidanceZones)
	local total, near = 0, 0
	for _, zone in pairs(ok and type(zones) == "table" and zones or {}) do
		total = total + 1
		if type(zone) == "table" and nearSpot(zone.location, cast.location, BrambleProbe.SCAN_RADIUS) then
			near = near + 1
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-BRAMBLE] t=%.1f %s probe caster=%s age=%.1f list=avoidance ok=%s zones=%d near=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			cast.caster,
			age,
			tostring(ok),
			total,
			near
		)
	)
end

-- Every think of every bot (mode_retreat_generic.lua GetDesire). Cheap with no recent cast.
function BrambleProbe.Tick(bot)
	BrambleProbe.Install()
	if #casts == 0 or bot == nil or not bot:IsAlive() then
		return
	end
	local now = DotaTime()
	local team = bot:GetTeam()
	local latest = nil
	for _, cast in ipairs(casts) do
		local age = now - cast.at
		if cast.team ~= team and age <= BrambleProbe.DURATION then
			latest = cast
			if not cast.probed[team] and age >= BrambleProbe.PROBE_AFTER then
				cast.probed[team] = true
				probeList(bot, cast, "thinkers", UNIT_LIST_THINKERS, age)
				probeList(bot, cast, "enemy-other", UNIT_LIST_ENEMY_OTHER, age)
				probeList(bot, cast, "enemies", UNIT_LIST_ENEMIES, age)
				probeZones(bot, cast, age)
			end
		end
	end
	-- Where he stood when the latest maze was reported (the first think that sees it, within a frame of the cast
	-- callback): the rooted line's startDist= tells a bot the maze landed on (under 500) from one that walked in.
	if latest ~= nil and bot._brambleStartCastAt ~= latest.at then
		bot._brambleStartCastAt = latest.at
		bot._brambleStartDist = GetUnitToLocationDistance(bot, latest.location)
	end
	if latest ~= nil and now >= (bot._brambleRootLogAt or -999) then
		local okMod, rooted = pcall(function()
			return bot:HasModifier(BrambleProbe.MODIFIER)
		end)
		if okMod and rooted then
			bot._brambleRootLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-BRAMBLE] t=%.1f %s rooted caster=%s castDist=%.0f age=%.1f hp=%.2f phase=%s startDist=%.0f stepped=%s mode=%d",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					latest.caster,
					GetUnitToLocationDistance(bot, latest.location),
					now - latest.at,
					bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
					-- cast: the maze landed on him (age under 1s); walk-in: he moved onto a grown bramble.
					MazeAvoidRules.RootPhase(now - latest.at),
					bot._brambleStartDist or -1,
					-- maze_avoid.lua stepped him away from this maze before the root.
					bot._mazeAvoidCastAt == latest.at and "yes" or "no",
					bot:GetActiveMode()
				)
			)
		end
	end
end

-- The enemy mazes that still stand, for movement (#310): { at, x, y, caster } per cast of the other team within
-- DURATION. A cast whose team could not be read (the listener's team is nil) is left out, so no bot steps around an
-- allied maze.
local NO_MAZES = {}
function BrambleProbe.EnemyMazes(team, now)
	-- Every think of every bot asks: no table is made while no maze stands (the newest cast is the last one).
	local newest = casts[#casts]
	if newest == nil or now - newest.at > BrambleProbe.DURATION then
		return NO_MAZES
	end
	local mazes = {}
	for _, cast in ipairs(casts) do
		if cast.team ~= nil and cast.team ~= team and now - cast.at <= BrambleProbe.DURATION then
			mazes[#mazes + 1] = { at = cast.at, x = cast.location.x, y = cast.location.y, caster = cast.caster }
		end
	end
	return mazes
end

-- Tests: forget the recorded casts.
function BrambleProbe.Reset()
	casts = {}
end

return BrambleProbe
