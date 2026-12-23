-- Where a Shrapnel on an enemy hero goes: the one aim every hero cast uses (hero_sniper.lua's lane, fight and retreat
-- casts, and the wave-won engage's disable in lane_engage_disable.lua). The rules (held / chase / escape) are in
-- sniper_lane_shrapnel_rules.lua (AimKind, AimCentre; tests/test_sniper_lane_shrapnel_rules.lua); this is the API side.
-- Maintainer, live game 187: "why not all sharpnel aim for escape path? except when there is team fight that hold
-- enemies on place".
-- Values: scripts/npc/heroes/npc_dota_hero_sniper.txt (client of 2026-12-11), sniper_shrapnel: AbilityCastPoint 0.3,
-- damage_delay 1.2 (0.8 with the Scattershot facet), radius 400 / 425 / 450 / 475. Read from the ability; the rule
-- file's values only when the read fails.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/sniper_lane_shrapnel_rules")

local X = {}

local function read(fn, fallback)
	local ok, value = pcall(fn)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	return fallback
end

-- Seconds from the order to the first damage: the cast point plus the damage delay.
function X.LeadTime(ability)
	if ability == nil or ability:IsNull() then
		return Rules.LEAD
	end
	local castPoint = read(function()
		return ability:GetCastPoint()
	end, Rules.CAST_POINT)
	local delay = read(function()
		return ability:GetSpecialValueFloat("damage_delay")
	end, Rules.DAMAGE_DELAY)
	return castPoint + delay
end

function X.Radius(ability)
	if ability == nil or ability:IsNull() then
		return 400
	end
	return read(function()
		return ability:GetAOERadius()
	end, 400)
end

local function isHeld(unit)
	if Fu.IsDisabled(unit) then
		return true
	end
	local ok, channelling = pcall(function()
		return unit:IsChanneling()
	end)
	return ok and channelling == true
end

local function xy(loc)
	return { x = loc.x, y = loc.y }
end

-- spot (Vector), aim, shift for a Shrapnel from bot on target. range: the cast range the centre stays in (nil: the
-- ability's own, 1800 in the game files).
function X.Spot(bot, ability, target, range)
	if range == nil and ability ~= nil and not ability:IsNull() then
		range = read(function()
			return ability:GetCastRange()
		end, Rules.CAST_RANGE)
	end
	local radius = X.Radius(ability)
	local leadTime = X.LeadTime(ability)
	local here = target:GetLocation()
	-- A held target, or 2+ held enemy heroes around him (a team fight that holds them): the held heroes' centre.
	local held = isHeld(target)
	local heldOthers, sumX, sumY, n = 0, 0, 0, 0
	if held then
		sumX, sumY, n = here.x, here.y, 1
	end
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if
			enemyHero ~= target
			and Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and GetUnitToUnitDistance(target, enemyHero) <= radius
			and isHeld(enemyHero)
		then
			local loc = enemyHero:GetLocation()
			heldOthers = heldOthers + 1
			sumX, sumY, n = sumX + loc.x, sumY + loc.y, n + 1
		end
	end
	local ahead = Fu.GetCorrectLoc(target, leadTime)
	local mx, my = ahead.x - here.x, ahead.y - here.y
	local moved = math.sqrt(mx * mx + my * my)
	local botLoc = bot:GetLocation()
	local bx, by = botLoc.x - here.x, botLoc.y - here.y
	local toBot = math.sqrt(bx * bx + by * by)
	local towardCos = -1
	if moved > 1 and toBot > 1 then
		towardCos = (mx * bx + my * by) / (moved * toBot)
	end
	local kind = Rules.AimKind({ held = held, heldOthers = heldOthers, moved = moved, towardCos = towardCos })
	if kind == "held" and n > 0 then
		local centre = Vector(sumX / n, sumY / n, here.z)
		return centre, "held", math.floor(Fu.GetLocationToLocationDistance(here, centre))
	end
	local fountain = Fu.GetEnemyFountain()
	if fountain == nil then
		return here, kind, 0
	end
	local x, y, aim, shift = Rules.AimCentre(kind, xy(here), xy(ahead), xy(fountain), radius, xy(botLoc), range)
	return Vector(x, y, here.z), aim, math.floor(shift)
end

return X
