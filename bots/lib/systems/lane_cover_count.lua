-- Shared bot system: which of our lane creeps cover a laning bot (level with it or ahead of it toward the enemy, along
-- the lane), and the step back when the bot stands ahead of our whole wave (#71, maintainer after game 177: a bot "may
-- stand still thinking he's safe because ally creep count is high while in fact he's the front most and vulnerable
-- while ally creep is behind them"). The rules are in lane_cover_count_rules.lua (tests/test_lane_cover_count_rules.lua).
--
-- Cost (maintainer: "if the improvement is light we can go"): one lane direction per bot per frame (one
-- GetAmountAlongLane and two GetLocationAlongLane calls), then plain dot products for the creep lists the caller
-- already has. No per-creep engine lane call.
--
-- Users: the wave-won engage's creep count (lane_wave_engage.lua), the enemy-tower hit in mode_laning_generic.lua,
-- retreat's "tower hit with no creeps" (mode_retreat_generic.lua), and the laning step below.
-- Logs:
--   [SHy-LANE] t= <hero> ahead-of-wave why=hero|creeps ours= covering= enemyHero= enemyCreeps= hp=
--     when the step back starts, then at most every LOG_GAP s while it runs
--   [SHy-LANE] t= <hero> ahead-of-wave-end secs= hp=
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_cover_count_rules")

local X = {}

local ORDER_GAP = 0.4
local ARRIVE = 80

local function xy(loc)
	return { x = loc.x, y = loc.y }
end

-- The lane the callers without one use: the laning Think stores the bot's lane each think.
function X.SetLane(bot, lane)
	bot._coverLane = lane
end

-- The lane direction toward the enemy at the bot, once per bot per frame. Returns dx, dy or nil.
local function direction(bot, lane)
	lane = lane or bot._coverLane or bot:GetAssignedLane()
	if lane == nil then
		return nil
	end
	local now = GameTime()
	local cached = bot._coverDir
	if cached ~= nil and cached.at == now and cached.lane == lane then
		return cached.dx, cached.dy
	end
	local dx, dy = nil, nil
	local okAlong, along = pcall(GetAmountAlongLane, lane, bot:GetLocation())
	if okAlong and type(along) == "table" and type(along.amount) == "number" then
		local a0, a1 = Rules.DirAmounts(along.amount)
		local ok0, p0 = pcall(GetLocationAlongLane, lane, a0)
		local ok1, p1 = pcall(GetLocationAlongLane, lane, a1)
		local fountain = Fu.GetTeamFountain()
		if ok0 and ok1 and p0 ~= nil and p1 ~= nil and fountain ~= nil then
			dx, dy = Rules.Direction(xy(p0), xy(p1), xy(fountain))
		end
	end
	bot._coverDir = { at = now, lane = lane, dx = dx, dy = dy }
	return dx, dy
end

local function positions(creeps)
	local list, units = {}, {}
	for _, creep in pairs(creeps or {}) do
		if Fu.IsValid(creep) then
			local loc = creep:GetLocation()
			list[#list + 1] = { x = loc.x, y = loc.y }
			units[#units + 1] = creep
		end
	end
	return list, units
end

-- covering, ours, ahead for these creeps of ours. Without a lane direction: every valid creep covers, ahead false.
function X.Count(bot, creeps, lane)
	local list = positions(creeps)
	local dx, dy = direction(bot, lane)
	if dx == nil then
		return #list, #list, false
	end
	return Rules.Count(dx, dy, xy(bot:GetLocation()), list)
end

-- The creeps of ours that cover the bot (all valid ones without a lane direction).
function X.Filter(bot, creeps, lane)
	local list, units = positions(creeps)
	local dx, dy = direction(bot, lane)
	if dx == nil then
		return units
	end
	local botLoc = bot:GetLocation()
	local botProj = dx * botLoc.x + dy * botLoc.y
	local out = {}
	for i, p in ipairs(list) do
		if dx * p.x + dy * p.y >= botProj - Rules.LEVEL_PAD then
			out[#out + 1] = units[i]
		end
	end
	return out
end

local function finish(bot, now)
	local state = bot._aheadOfWave
	if state == nil then
		return
	end
	bot._aheadOfWave = nil
	print(
		string.format(
			"[SHy-LANE] t=%.0f %s ahead-of-wave-end secs=%.1f hp=%.2f",
			DotaTime(),
			string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""),
			now - state.since,
			Fu.GetHP(bot)
		)
	)
end

-- The laning step: a bot ahead of our whole wave with an enemy hero or the enemy wave near steps back behind our lane
-- front. ctx: { lane, allyCreeps, enemyCreeps, enemies (nearby enemy heroes), swing (a last hit / deny timed or held),
-- engage (a running wave-won engage) }. Returns true when it gave the order this think.
function X.Think(bot, ctx)
	local now = DotaTime()
	local covering, ours, ahead = X.Count(bot, ctx.allyCreeps, ctx.lane)
	local heroDist = nil
	for _, enemy in pairs(ctx.enemies or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local d = GetUnitToUnitDistance(bot, enemy)
			if heroDist == nil or d < heroDist then
				heroDist = d
			end
		end
	end
	local enemyCreeps = 0
	for _, creep in pairs(ctx.enemyCreeps or {}) do
		if Fu.IsValid(creep) and GetUnitToUnitDistance(bot, creep) <= Rules.CREEP_RADIUS then
			enemyCreeps = enemyCreeps + 1
		end
	end
	local why = Rules.StepBack({
		ahead = ahead,
		enemyHeroDist = heroDist,
		enemyCreeps = enemyCreeps,
		swing = ctx.swing,
		engage = ctx.engage,
	})
	if why == nil then
		finish(bot, now)
		return false
	end
	local okSpot, spot = pcall(GetLaneFrontLocation, GetTeam(), ctx.lane, -Rules.BACK_BEHIND)
	if not okSpot or spot == nil then
		finish(bot, now)
		return false
	end
	local state = bot._aheadOfWave
	if state == nil then
		state = { since = now, logAt = -999, orderAt = -999 }
		bot._aheadOfWave = state
	end
	if now >= state.logAt then
		state.logAt = now + Rules.LOG_GAP
		print(
			string.format(
				"[SHy-LANE] t=%.0f %s ahead-of-wave why=%s ours=%d covering=%d enemyHero=%d enemyCreeps=%d hp=%.2f",
				now,
				string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""),
				why,
				ours,
				covering,
				heroDist ~= nil and math.floor(heroDist) or -1,
				enemyCreeps,
				Fu.GetHP(bot)
			)
		)
	end
	if GetUnitToLocationDistance(bot, spot) <= ARRIVE then
		return false
	end
	if now >= state.orderAt + ORDER_GAP then
		state.orderAt = now
		bot:Action_MoveToLocation(spot)
	end
	return true
end

return X
