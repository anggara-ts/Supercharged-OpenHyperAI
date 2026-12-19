-- Shared bot system: is the walk to a ward spot or a lotus pool safe (#15, #32)? Reads the game for
-- walk_safety_rules.lua (the rules, the why and the evidence are there).
-- Logs (at most every LOG_GAP s per bot and reason):
--   [SHy-WARD] t= <hero> ward-skip why=path-hero|path-front|spot-hero kind= spot=x,y me=x,y seen= [cross= along=]
--   [SHy-LOTUS] t= <hero> skip why=path-hero|path-front|hp|hit|wave|contest-outnumbered pool=x,y hp= ours= theirs=
--     lane= seen= near= mark= with= [cross= along=]
--   seen=: enemy heroes counted from fog memory (unseen now, seen in the last SEEN_SECS); near=: enemy heroes counted
--   for the pool (ContestBlock); mark=: within CONTEST_MARK of a spawn; with=: our heroes walking with the bot;
--   cross= along= on path-front only: the way crosses our lane front, and how far the goal lies past it.
local Rules = require(GetScriptDirectory() .. "/lib/systems/walk_safety_rules")

local M = {}

-- Our lane creeps this close to our lane front count for the wave there.
local WAVE_RADIUS = 800

local function Hero(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Point(v)
	return { x = v.x, y = v.y }
end

-- Enemy heroes seen in the last Rules.SEEN_SECS (fog-safe: their last seen spot), as points, and how many of them are
-- unseen now (fog memory).
local function Enemies()
	local list, fogged = {}, 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local seen = info ~= nil and info[1] or nil
			local since = seen ~= nil and seen.time_since_seen or 99
			if seen ~= nil and seen.location ~= nil and since < Rules.SEEN_SECS then
				list[#list + 1] = Point(seen.location)
				if since >= 0.5 then
					fogged = fogged + 1
				end
			end
		end
	end
	return list, fogged
end

-- Our lane front of the bot's lane (nil before the horn or when the lane is unknown).
local function Front(bot)
	if DotaTime() <= 0 then
		return nil, nil
	end
	local lane = bot:GetAssignedLane()
	if lane == nil or lane == LANE_NONE then
		return nil, nil
	end
	local ok, front = pcall(GetLaneFrontLocation, GetTeam(), lane, 0)
	if not ok or front == nil then
		return nil, nil
	end
	return Point(front), lane
end

local function OurBase()
	local ancient = GetAncient(GetTeam())
	return ancient ~= nil and Point(ancient:GetLocation()) or nil
end

local function EnemyBase()
	local ancient = GetAncient(GetOpposingTeam())
	return ancient ~= nil and Point(ancient:GetLocation()) or nil
end

-- " cross=yes along=-1620" for a path-front skip, "" otherwise.
local function FrontText(why, cross, along)
	if why ~= "path-front" then
		return ""
	end
	return string.format(" cross=%s along=%.0f", cross and "yes" or "no", along or 0)
end

-- The lotus spawn interval (MapObjectives.LotusInterval: 180, Turbo 90), read lazily (map_objectives requires this
-- file).
local function LotusInterval()
	local ok, interval = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/map_objectives").LotusInterval()
	end)
	return ok and type(interval) == "number" and interval or 180
end

local function LogOnce(bot, key, line)
	local now = DotaTime()
	local logAt = bot._walkSafetyLogAt
	if logAt == nil then
		logAt = {}
		bot._walkSafetyLogAt = logAt
	end
	if now - (logAt[key] or -999) >= Rules.LOG_GAP then
		logAt[key] = now
		pcall(print, line)
	end
end

-- What the risk check reads once per call: the bot, the enemy heroes, our lane front and our base.
local function Context(bot)
	local allies = 1
	for _, ally in pairs(bot:GetNearbyHeroes(Rules.ALLY_RADIUS, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and ally:IsAlive() and not ally:IsIllusion() then
			allies = allies + 1
		end
	end
	local enemies, fogged = Enemies()
	return {
		me = Point(bot:GetLocation()),
		enemies = enemies,
		fogged = fogged,
		front = (Front(bot)),
		base = OurBase(),
		enemyBase = EnemyBase(),
		allies = allies,
	}
end

-- The walk's risk to a goal (a Vector), or nil; for path-front also cross and along (Rules.PathRisk). ctx:
-- Context(bot), or nil to read it now.
function M.Risk(bot, goal, enemySide, ctx)
	ctx = ctx or Context(bot)
	return Rules.PathRisk(ctx.me, Point(goal), ctx.enemies, ctx.front, ctx.base, enemySide, ctx.allies, ctx.enemyBase)
end

-- Ward spots (as Ward.* return them: { location =, side = }) without the risky ones; a risky spot stays out for
-- DROP_SECS.
function M.DropRiskySpots(bot, spots, kind)
	if spots == nil then
		return spots
	end
	local now = DotaTime()
	local dropped = bot._walkSafetyDropped
	if dropped == nil then
		dropped = {}
		bot._walkSafetyDropped = dropped
	end
	local ourSide = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	local me = bot:GetLocation()
	local okC, ctx = pcall(Context, bot)
	if not okC then
		return spots
	end
	local kept = {}
	for _, spot in pairs(spots) do
		if spot ~= nil and spot.location ~= nil then
			local key = string.format("%.0f,%.0f", spot.location.x, spot.location.y)
			local why = nil
			if (dropped[key] or -999) > now then
				why = "dropped"
			else
				local ok, risk, cross, along =
					pcall(M.Risk, bot, spot.location, spot.side ~= nil and spot.side ~= ourSide, ctx)
				why = ok and risk or nil
				if why ~= nil then
					dropped[key] = now + Rules.DROP_SECS
					LogOnce(
						bot,
						"ward" .. key .. why,
						string.format(
							"[SHy-WARD] t=%.0f %s ward-skip why=%s kind=%s spot=%s me=%.0f,%.0f seen=%d%s",
							now,
							Hero(bot),
							why,
							tostring(kind),
							key,
							me.x,
							me.y,
							ctx.fogged or 0,
							FrontText(why, cross, along)
						)
					)
				end
			end
			if why == nil then
				kept[#kept + 1] = spot
			end
		end
	end
	return kept
end

-- Why a lotus walk to the pool at loc is off, or nil (beside: already next to it).
-- strict (a new push-near check-in, #472 game 189): the HP and wave checks ask for a margin (walk_safety_rules.lua
-- LotusBlock hpMargin / waveMargin).
function M.LotusBlock(bot, loc, beside, strict)
	if loc == nil or beside then
		return nil
	end
	local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	local front, lane = Front(bot)
	local ours, theirs = 0, 0
	if front ~= nil then
		for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
			if creep ~= nil and creep:IsAlive() and Rules.Dist(Point(creep:GetLocation()), front) <= WAVE_RADIUS then
				ours = ours + 1
			end
		end
		for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
			if creep ~= nil and creep:IsAlive() and Rules.Dist(Point(creep:GetLocation()), front) <= WAVE_RADIUS then
				theirs = theirs + 1
			end
		end
	end
	local ctx = Context(bot)
	local risk, cross, along = M.Risk(bot, loc, false, ctx)
	local withUs = 1
	for _, ally in pairs(bot:GetNearbyHeroes(Rules.WITH_US, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and ally:IsAlive() and not ally:IsIllusion() then
			withUs = withUs + 1
		end
	end
	local nearMark = Rules.NearMark(DotaTime(), LotusInterval(), Rules.CONTEST_MARK)
	local contest, near = Rules.ContestBlock({
		pool = Point(loc),
		enemies = ctx.enemies,
		nearMark = nearMark,
		withUs = withUs,
	})
	local why = Rules.LotusBlock({
		hp = hp,
		hit = bot:WasRecentlyDamagedByAnyHero(1.5),
		ours = ours,
		theirs = theirs,
		risk = risk,
		contest = contest,
		hpMargin = strict and Rules.STRICT_HP_MARGIN or 0,
		waveMargin = strict and Rules.STRICT_WAVE_MARGIN or 0,
	})
	if why ~= nil then
		LogOnce(
			bot,
			"lotus" .. why,
			string.format(
				"[SHy-LOTUS] t=%.0f %s skip why=%s pool=%.0f,%.0f hp=%.2f ours=%d theirs=%d lane=%s seen=%d near=%d mark=%s with=%d%s",
				DotaTime(),
				Hero(bot),
				why,
				loc.x,
				loc.y,
				hp,
				ours,
				theirs,
				tostring(lane),
				ctx.fogged or 0,
				near or 0,
				nearMark and "yes" or "no",
				withUs,
				FrontText(why, cross, along)
			)
		)
	end
	return why
end

-- For a lotus contester whose lane-push / tower-push / pool-foes block was lifted: the walk check it skipped (LotusBlock),
-- or nil when it is beside the pool or passing by, or the check errs.
function M.ContesterBlock(bot, loc, beside, passBy)
	if loc == nil or beside or passBy then
		return nil
	end
	local ok, why = pcall(M.LotusBlock, bot, loc, beside)
	return ok and why or nil
end

return M
