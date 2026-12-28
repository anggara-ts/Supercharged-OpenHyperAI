-- Laning: a laner follows our walking wave (#386, maintainer live game 179 9:00). While our wave walks out past
-- the bot and has met no enemy creep yet, it keeps (attack range - 100) behind our front-most lane creep (a melee hero 250), re-aimed every
-- think, instead of the lane-front wait spot (which does not move until the waves meet). The rules and the root cause
-- are in lane_follow_front_rules.lua (tests/test_lane_follow_front_rules.lua). Called from the laning Think after the
-- last hits, denies and lh-prep, before the wait spot.
-- [SHy-LANE] t= <hero> follow-front front=x,y dist= range=        while it walks after our front creep, at most every 3 s
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local NoWave = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_follow_front_rules")

local X = {}

local CREEP_SCAN = 1600
local HERO_SCAN = 1600
local TOWER_SCAN = 1600
local LOG_GAP = 3
local STALE_AFTER = 1

local function shortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function unsafe(bot, spot)
	for _, tower in ipairs(bot:GetNearbyTowers(TOWER_SCAN, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			if GetUnitToLocationDistance(tower, spot) <= Rules.TOWER_REACH then
				return true
			end
		end
	end
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(HERO_SCAN, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			if GetUnitToLocationDistance(enemyHero, spot) <= (enemyHero:GetAttackRange() or 0) + Rules.HERO_PAD then
				return true
			end
		end
	end
	return false
end
-- Also the ranged wait spot's clamp to our front creep (lane_wait_still.lua, #386 item 46).
X.Unsafe = unsafe

-- Returns true when it ordered (or kept) the bot this think: the laning Think returns. Not while the no-wave tower hold
-- runs (lane_no_wave.lua: our wave is gone, its wait spot is by our tower).
function X.Think(bot)
	local range = bot:GetAttackRange() or 0
	local now = DotaTime()
	local state = bot._followFront
	if state ~= nil and now - state.seenAt > STALE_AFTER then
		bot._followFront = nil
		state = nil
	end
	local units, creeps = {}, {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(CREEP_SCAN, false) or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			local loc = creep:GetLocation()
			units[#units + 1] = creep
			creeps[#creeps + 1] = { x = loc.x, y = loc.y, hp = creep:GetHealth() / math.max(1, creep:GetMaxHealth()) }
		end
	end
	local fountainLoc = Fu.GetTeamFountain()
	local fountain = { x = fountainLoc.x, y = fountainLoc.y }
	local index, fresh = Rules.Front(creeps, fountain)
	local s = { range = range, blocked = NoWave.TowerHold(bot) ~= nil, fresh = fresh }
	local front, spot = nil, nil
	if index ~= nil then
		front = units[index]
		local botLoc = bot:GetLocation()
		local frontAt = creeps[index]
		local botAt = { x = botLoc.x, y = botLoc.y }
		local dx, dy = frontAt.x - fountain.x, frontAt.y - fountain.y
		local bx, by = botAt.x - fountain.x, botAt.y - fountain.y
		s.passed = math.sqrt(dx * dx + dy * dy) - math.sqrt(bx * bx + by * by)
		s.dist = GetUnitToUnitDistance(bot, front)
		if s.passed > Rules.PASSED and fresh >= Rules.WAVE_MIN and not s.blocked then
			for _, enemy in ipairs(bot:GetNearbyLaneCreeps(CREEP_SCAN, true) or {}) do
				if
					Fu.IsValid(enemy)
					and enemy:IsAlive()
					and GetUnitToUnitDistance(enemy, front) <= Rules.MET_RADIUS
				then
					s.met = true
					break
				end
			end
			if not s.met then
				local at = Rules.Spot(botAt, frontAt, Rules.Gap(range))
				spot = Vector(at.x, at.y, botLoc.z)
				s.unsafe = unsafe(bot, spot)
			end
		end
	end
	local act = Rules.Decide(s)
	if act == nil then
		bot._followFront = nil
		return false
	end
	if state == nil then
		state = {}
		bot._followFront = state
	end
	state.seenAt = now
	if act == "move" then
		bot:Action_MoveToLocation(spot)
		if bot._followFrontLogAt == nil or now - bot._followFrontLogAt >= LOG_GAP then
			bot._followFrontLogAt = now
			local frontLoc = front:GetLocation()
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s follow-front front=%d,%d dist=%d range=%d",
					now,
					shortName(bot),
					math.floor(frontLoc.x),
					math.floor(frontLoc.y),
					math.floor(s.dist or -1),
					math.floor(range)
				)
			)
		end
	end
	return true
end

return X
