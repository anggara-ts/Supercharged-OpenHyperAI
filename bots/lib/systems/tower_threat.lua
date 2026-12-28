-- Shared helper (#285): "a tower that exists or can hit me". Fu.IsValidBuilding (Utils.IsValidUnit) rejects a unit
-- that is invulnerable or that we cannot see, so a tier-2+ tower protected by the tower in front of it, a Glyphed tower
-- and a tower in the fog all read as no tower at all (game 087: harass and last hits under the Dire T2 at 0:26, Puck's
-- tower escape at 0:29, Radiant's pushes dropped as no-lane-target). Such a tower still shoots, and a building's
-- position reads in the fog (the GetLocation wrapper in global_overrides.lua answers for buildings). Code that means
-- "a tower is there / can hit me" asks this module; code that means "a tower I can attack" keeps Fu.IsValidBuilding.
--
-- Reads (what runs, and how often):
-- - TowerThreat.Stands / Range / RangeRule / KnownHp: one handle, no scan.
-- - TowerThreat.Near(team, location, radius): the team's 11 tower handles by id (GetTower) and their locations, read
--   once per game frame per team (GameTime(); nothing is kept past the frame), then a distance in Lua per tower.
-- A line printed by a caller should name what it read; this module prints nothing.
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
local Tower = Dota.Tower

local TowerThreat = {}

-- The handle is there and alive, seen or not, vulnerable or not (the rule Push.IsBuildingStanding and DeepTower used).
function TowerThreat.Stands(tower)
	if tower == nil or type(tower) == "number" or type(tower) == "string" or type(tower) == "boolean" then
		return false
	end
	return not tower:IsNull() and tower:IsAlive()
end

-- The attack range to count for a tower: the engine's while it is seen; else the tier's AttackRange from the game
-- files (scripts/npc/npc_units.txt, npc_dota_goodguys_tower<tier>_<lane>: 700 for every tier in 7.42, through
-- bots/lib/data/game_values.lua), tier 1's when the tier is unknown. The GetAttackRange wrapper in global_overrides.lua
-- answers 200 for any unit we cannot see, which is not a tower's reach. Pure: no bot API.
function TowerThreat.RangeRule(seen, apiRange, tier)
	if seen and type(apiRange) == "number" and apiRange > 0 then
		return apiRange
	end
	local row = GameValues.Tower[tier or 1] or GameValues.Tower[1]
	return row.AttackRange
end
function TowerThreat.Range(tower)
	local seen = tower:CanBeSeen()
	return TowerThreat.RangeRule(
		seen,
		seen and tower:GetAttackRange() or nil,
		TempoRules.TowerTier(tower:GetUnitName())
	)
end

-- A tower's HP ratio we know (#285, game 245: Radiant's mid T3 was at 0.57 from 27:55, and three strength pushes later
-- read it as targetHp=1.00 in the fog): seen now, else the last ratio a bot saw, else nil (never seen: the caller's
-- default). An estimate: a tower has StatusHealthRegen 0 (scripts/npc/npc_units.txt, every tower), but a T2-T4 has
-- backdoor protection (npc_abilities.txt backdoor_protection / _in_base: regen_rate 90, activation_time 15, radius
-- 900), so it may have healed since; which damage that heals is unverified (game 245: the T3 stayed at 1424 HP).
-- Barracks (StatusHealthRegen 5) and the Ancient (12) regenerate as well: callers ask this for towers only.
-- Returns ratio, src ("seen", "last" or "none"), age (seconds since the last sight, 0 when seen, nil when none).
-- Pure: no bot API.
function TowerThreat.KnownHp(seenRatio, lastRatio, lastAge)
	if seenRatio ~= nil then
		return seenRatio, "seen", 0
	end
	if lastRatio ~= nil then
		return lastRatio, "last", math.max(0, lastAge or 0)
	end
	return nil, "none", nil
end

-- The standing towers of a team this frame: { { tower =, id =, loc = }, ... } (the table is reused: read it in this
-- frame only, and do not keep or change it).
local framePerTeam = {}
function TowerThreat.Standing(team)
	local now = GameTime()
	local cached = framePerTeam[team]
	if cached ~= nil and cached.at == now then
		return cached.list
	end
	if cached == nil then
		cached = { at = now, list = {} }
		framePerTeam[team] = cached
	end
	cached.at = now
	local list = cached.list
	local count = 0
	for id = Tower.Top1, Tower.Base2 do
		local tower = GetTower(team, id)
		if TowerThreat.Stands(tower) then
			local loc = tower:GetLocation()
			if loc ~= nil then
				count = count + 1
				local entry = list[count]
				if entry == nil then
					entry = {}
					list[count] = entry
				end
				entry.tower, entry.id, entry.loc = tower, id, loc
			end
		end
	end
	for i = #list, count + 1, -1 do
		list[i] = nil
	end
	return list
end

-- The standing towers of a team within radius of location, nearest first: a new list of { tower =, dist = }. Seen or
-- not, invulnerable or not: filter with Fu.IsValidBuilding for "a tower I can attack".
function TowerThreat.Near(team, location, radius)
	local out = {}
	if location == nil or radius == nil then
		return out
	end
	for _, entry in ipairs(TowerThreat.Standing(team)) do
		local dx, dy = entry.loc.x - location.x, entry.loc.y - location.y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist <= radius then
			out[#out + 1] = { tower = entry.tower, dist = dist }
		end
	end
	if #out > 1 then
		table.sort(out, function(a, b)
			return a.dist < b.dist
		end)
	end
	return out
end

return TowerThreat
