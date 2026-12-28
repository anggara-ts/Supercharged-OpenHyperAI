-- Where a laner's last-hit or deny walk-in ends (#71, live game 186; rules and the why: lane_walk_spot_rules.lua).
-- A ranged laner: attack range - 50 from the creep, on the side away from the enemy heroes and towers. A melee laner:
-- the old spot (attack range less the creep's hull, on the straight line).
-- [SHy-LH] t= <hero> walk-spot kind=lh|deny why=straight|arc|ours dist= range= room= straight-room= extra=
--   at most every LOG_EVERY s per bot, for a ranged walk-in: room / straight-room = the least room from an enemy
--   threat's reach at the chosen spot / at the old straight spot (- with no threat near), extra = the walk added.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot_rules")

local X = {}

local LOG_EVERY = 3
-- An enemy hero seen this recently still counts where it was last seen.
local SEEN_SECS = 3
-- Reach of a hero known only from its last-seen spot.
local FOG_REACH = 500
-- An enemy tower's attack range (7.40 tower data: 700) when the handle doesn't answer.
local TOWER_REACH = 700

local function Point(v)
	return { x = v.x, y = v.y }
end

local function Threats(bot)
	local threats = {}
	local seen = {}
	for _, hero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(hero) and hero:IsAlive() and not hero:IsIllusion() then
			local loc = hero:GetLocation()
			threats[#threats + 1] = { x = loc.x, y = loc.y, reach = (hero:GetAttackRange() or 0) + 100 }
			local pid = hero:GetPlayerID()
			if pid ~= nil then
				seen[pid] = true
			end
		end
	end
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if not seen[pid] and IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local last = info ~= nil and info[1] or nil
			if last ~= nil and last.location ~= nil and (last.time_since_seen or 99) <= SEEN_SECS then
				threats[#threats + 1] = { x = last.location.x, y = last.location.y, reach = FOG_REACH }
			end
		end
	end
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local loc = tower:GetLocation()
			threats[#threats + 1] = { x = loc.x, y = loc.y, reach = tower:GetAttackRange() or TOWER_REACH }
		end
	end
	return threats
end

local function Passable(x, y)
	return IsLocationPassable(Vector(x, y, 0))
end

local function MaybeLog(bot, kind, kept, creep, range)
	local now = DotaTime()
	if now < (bot._lhWalkSpotLogAt or -math.huge) then
		return
	end
	bot._lhWalkSpotLogAt = now + LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s walk-spot kind=%s why=%s dist=%d range=%d room=%s straight-room=%s extra=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			kind or "lh",
			kept.why,
			math.floor(GetUnitToUnitDistance(bot, creep)),
			math.floor(range),
			kept.room ~= nil and string.format("%d", kept.room) or "-",
			kept.straightRoom ~= nil and string.format("%d", kept.straightRoom) or "-",
			math.floor(kept.extra or 0)
		)
	)
end

-- The spot a walk-in for creep goes to. kind: "lh" or "deny" (the log only); log: print the walk-spot line (a real
-- walk-in, not a safety look ahead).
function X.Location(bot, creep, attackRange, kind, log)
	if not Rules.Applies(attackRange) then
		return Fu.GetXUnitsTowardsLocation2(
			creep:GetLocation(),
			bot:GetLocation(),
			attackRange - creep:GetBoundingRadius()
		)
	end
	local creepAt = Point(creep:GetLocation())
	local now = GameTime()
	local kept = bot._lhWalkSpot
	if not Rules.Keep(kept, creep, creepAt, now) then
		local ok, spot, why, room, straightRoom, extra = pcall(
			Rules.Spot,
			creepAt,
			Point(bot:GetLocation()),
			attackRange,
			Threats(bot),
			Point(Fu.GetTeamFountain()),
			Passable
		)
		if not ok or spot == nil then
			return Fu.GetXUnitsTowardsLocation2(
				creep:GetLocation(),
				bot:GetLocation(),
				attackRange - creep:GetBoundingRadius()
			)
		end
		kept = {
			id = creep,
			at = now,
			creepAt = creepAt,
			spot = Vector(spot.x, spot.y, creep:GetLocation().z),
			why = why,
			room = room,
			straightRoom = straightRoom,
			extra = extra,
		}
		bot._lhWalkSpot = kept
	end
	if log then
		MaybeLog(bot, kind, kept, creep, attackRange)
	end
	return kept.spot
end

-- The wait step-back (#71, game 186; WalkSpotRules.WaitBack). Called by the laning Think where it would walk to its wait
-- spot (no last-hit or deny order this think). True when it gave a move: the caller returns.
-- [SHy-LANE] t= <hero> wait-back creep-dist= range= to-dist= why=straight|arc|ours room=     a step-back start, at most
--   every LOG_EVERY s per bot
local SWING_PHASES = { windup = true, decided = true, attack = true }
function X.WaitBack(bot, attackRange, enemyLaneCreeps)
	if not Rules.Applies(attackRange) then
		return false
	end
	local timing = bot._lhTiming
	if timing ~= nil and SWING_PHASES[timing.phase] then
		return false
	end
	local now = GameTime()
	local held = bot._lhWaitBack
	if held ~= nil and now < held.untilAt then
		if GetUnitToLocationDistance(bot, held.spot) > 60 then
			bot:Action_MoveToLocation(held.spot)
		end
		return true
	end
	local nearest, nearestDist = nil, nil
	for _, creep in pairs(enemyLaneCreeps or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			local d = GetUnitToUnitDistance(bot, creep)
			if nearestDist == nil or d < nearestDist then
				nearest, nearestDist = creep, d
			end
		end
	end
	if nearest == nil or not Rules.WaitBack(attackRange, nearestDist) then
		return false
	end
	local ok, spot, why, room = pcall(
		Rules.Spot,
		Point(nearest:GetLocation()),
		Point(bot:GetLocation()),
		attackRange,
		Threats(bot),
		Point(Fu.GetTeamFountain()),
		Passable
	)
	if not ok or spot == nil then
		return false
	end
	local to = Vector(spot.x, spot.y, bot:GetLocation().z)
	bot._lhWaitBack = { spot = to, untilAt = now + Rules.WAIT_BACK_HOLD }
	bot:Action_MoveToLocation(to)
	if now < (bot._lhWaitBackLogAt or -math.huge) then
		return true
	end
	bot._lhWaitBackLogAt = now + LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s wait-back creep-dist=%d range=%d to-dist=%d why=%s room=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			math.floor(nearestDist),
			math.floor(attackRange),
			math.floor(GetUnitToLocationDistance(bot, to)),
			tostring(why),
			room ~= nil and tostring(math.floor(room)) or "-"
		)
	)
	return true
end

-- The kept spot for creep (nil with none, or a stale one).
local function Kept(bot, creep)
	local kept = bot._lhWalkSpot
	if kept ~= nil and kept.id == creep and GameTime() - (kept.at or -math.huge) < Rules.KEEP_SECS then
		return kept
	end
	return nil
end

-- The walk added over the straight line by the kept spot for creep (0 with none).
function X.Extra(bot, creep)
	local kept = Kept(bot, creep)
	return kept ~= nil and (kept.extra or 0) or 0
end

-- The walk to within reach of creep on the way to the kept spot (nil with no kept spot: the caller keeps the straight
-- walk). The walk clock's expected time uses it, so a detour is not sampled as a slow walk (last_hit_timing.lua).
function X.WalkToReach(bot, creep, reach)
	local kept = Kept(bot, creep)
	if kept == nil then
		return nil
	end
	return Rules.WalkToReach(Point(bot:GetLocation()), Point(kept.spot), Point(creep:GetLocation()), reach)
end

return X
