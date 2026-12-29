-- Laning danger zone, the runtime side (#71, live game 188). Rules: lane_danger_rules.lua.
--
-- Maintainer, live game 188: "'His waiting spot may sit inside enemy tower range' this is what we must gate. no waiting
-- spot in dangerous area". Many rules make a laning spot (the front follow, the last-hit wait, the step back, the tower
-- clamp, the pushed-lane back spot, ...) and several live in their own files, so the gate sits where they all end: the
-- move and attack orders the laning Think gives. While the laning Think runs (bot._laneDangerOn, set by
-- mode_laning_generic.lua):
--   Action_MoveToLocation   a goal inside a zone is moved outside it (Rules.Clamp)
--   Action_AttackUnit       on a creep: a walk-in whose attack spot is inside a zone walks to the clamped spot instead;
--                           a swing that needs no walk (a last hit or deny under way) goes out
-- Not gated: attacks on heroes (lane_tower_reach.lua gates those, with its kill exception), attacks on buildings (the
-- tower hit of tower-idle, given only while already inside), and every order outside the laning Think. A spot made by
-- a rule with its own exception (the HOLDERS clamp of the wait spot) is still clamped here: no exception for waiting.
-- Exception: a committed engage with an allied hero (a running wave-won engage with another of ours within
-- ENGAGE_ALLY_RADIUS of its target).
--   [SHy-LANE] t= <hero> tower-clamp-front why=front-under-tower|hero-under-tower|spot order=move|attack from=x,y
--   to=x,y tower=   at most every LOG_EVERY s per bot and order
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_danger_rules")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")

local X = {}

X.ENGAGE_ALLY_RADIUS = 1200
X.LOG_EVERY = 3
-- Every enemy tower by handle (GetNearbyTowers stops at 1600, and a goal can lie farther from the bot than that).
local TOWER_IDS = {
	TOWER_TOP_1,
	TOWER_TOP_2,
	TOWER_TOP_3,
	TOWER_MID_1,
	TOWER_MID_2,
	TOWER_MID_3,
	TOWER_BOT_1,
	TOWER_BOT_2,
	TOWER_BOT_3,
	TOWER_BASE_1,
	TOWER_BASE_2,
}

-- The danger zones around this bot: { x, y, reach, unit }. Once per frame per bot.
function X.Zones(bot)
	local now = GameTime()
	if bot._dangerZonesAt == now and bot._dangerZones ~= nil then
		return bot._dangerZones
	end
	local zones = {}
	local botRadius = bot:GetBoundingRadius()
	for _, id in ipairs(TOWER_IDS) do
		local tower = GetTower(GetOpposingTeam(), id)
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okRange, range = pcall(function()
				return tower:GetAttackRange()
			end)
			local loc = tower:GetLocation()
			zones[#zones + 1] = {
				x = loc.x,
				y = loc.y,
				reach = LaneTowerRules.Reach(okRange and range or nil, tower:GetBoundingRadius(), botRadius),
				unit = tower,
			}
		end
	end
	bot._dangerZones, bot._dangerZonesAt = zones, now
	return zones
end

-- A running wave-won engage with another allied hero near its target.
function X.Committed(bot)
	local engage = bot._waveEngage
	if engage == nil or not Fu.IsValidHero(engage.target) then
		return false
	end
	return #(Fu.GetAlliesNearLoc(engage.target:GetLocation(), X.ENGAGE_ALLY_RADIUS) or {}) >= 2
end

-- Why the spot was in a zone: our lane front is in it, an enemy hero is in it, or only the spot.
local function Why(bot, zone)
	-- The laning mode's lane (lane_cover_count.lua SetLane): the engine's is not Io's (lane_burst.lua laneOf).
	local okFront, front = pcall(GetLaneFrontLocation, GetTeam(), bot._coverLane or bot:GetAssignedLane(), 0)
	if okFront and front ~= nil and Rules.InDanger(front.x, front.y, { zone }) ~= nil then
		return "front-under-tower"
	end
	for _, enemy in pairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) then
			local loc = enemy:GetLocation()
			if Rules.InDanger(loc.x, loc.y, { zone }) ~= nil then
				return "hero-under-tower"
			end
		end
	end
	return "spot"
end

local function Log(bot, order, zone, fromX, fromY, toX, toY)
	local now = DotaTime()
	bot._dangerLogAt = bot._dangerLogAt or {}
	if now < (bot._dangerLogAt[order] or -999) then
		return
	end
	bot._dangerLogAt[order] = now + X.LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s tower-clamp-front why=%s order=%s from=%d,%d to=%d,%d tower=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			Why(bot, zone),
			order,
			math.floor(fromX),
			math.floor(fromY),
			math.floor(toX),
			math.floor(toY),
			Fu.IsValidBuilding(zone.unit) and (string.gsub(zone.unit:GetUnitName(), "npc_dota_", "")) or "-"
		)
	)
end

-- A safe goal for a laning move: the goal itself, or the clamped spot (a Vector).
function X.GuardMove(bot, loc)
	if loc == nil or X.Committed(bot) then
		return loc
	end
	local zones = X.Zones(bot)
	if #zones == 0 then
		return loc
	end
	local home = Fu.GetTeamFountain()
	local x, y, clamped, zone = Rules.Clamp(loc.x, loc.y, zones, home.x, home.y)
	if not clamped then
		return loc
	end
	pcall(Log, bot, "move", zone, loc.x, loc.y, x, y)
	return Vector(x, y, loc.z or 0)
end

-- For an attack on a creep: nil (it goes out), or the spot to walk to instead.
function X.GuardAttack(bot, target)
	if target == nil or not Fu.IsValid(target) or target:IsHero() or target:IsBuilding() or X.Committed(bot) then
		return nil
	end
	local zones = X.Zones(bot)
	if #zones == 0 then
		return nil
	end
	local home = Fu.GetTeamFountain()
	local b, t = bot:GetLocation(), target:GetLocation()
	local range = bot:GetAttackRange() or 0
	local x, y = Rules.GuardAttack(b.x, b.y, t.x, t.y, range, zones, home.x, home.y)
	if x == nil then
		return nil
	end
	local ax, ay = Rules.AttackSpot(b.x, b.y, t.x, t.y, range)
	pcall(Log, bot, "attack", Rules.InDanger(ax, ay, zones) or zones[1], ax, ay, x, y)
	return Vector(x, y, t.z or 0)
end

-- Wraps the unit class's move and attack orders once per Lua state (class: CDOTA_Bot_Script). The gate acts only on a
-- bot whose laning Think is running.
function X.Install(class)
	if class == nil or rawget(class, "_shyLaneDangerMove") ~= nil then
		return
	end
	local move, attack = class.Action_MoveToLocation, class.Action_AttackUnit
	if move == nil or attack == nil then
		return
	end
	rawset(class, "_shyLaneDangerMove", move)
	class.Action_MoveToLocation = function(self, loc, ...)
		if self._laneDangerOn then
			local ok, safe = pcall(X.GuardMove, self, loc)
			if ok and safe ~= nil then
				loc = safe
			end
		end
		return move(self, loc, ...)
	end
	class.Action_AttackUnit = function(self, target, ...)
		if self._laneDangerOn then
			local ok, spot = pcall(X.GuardAttack, self, target)
			if ok and spot ~= nil then
				return move(self, spot)
			end
		end
		return attack(self, target, ...)
	end
end

return X
