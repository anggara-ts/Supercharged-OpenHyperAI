-- Laning: a support pulls a neutral camp into our next lane wave while our wave pushes into the enemy T1 (#408;
-- maintainer decision 2026-12-12: "ally supports should pull camps instead to pull creeps towards camp and holding
-- push"). The rules are in lane_pull_rules.lua (tests/test_lane_pull_rules.lua); the camp list, the camp's creeps,
-- the enemy check and the lane core are read with stack.lua's helpers (Stack.*); the lane-core rule is the pull's own.
--
-- Runs from the laning mode (bots/mode_laning_generic.lua): X.Think early in its Think (true: the pull gave the
-- order), X.Track and X.Desire in its GetDesire (every frame, also when another mode runs: aborts and the result).
-- Steps: walk to a spot between the camp and our lane (walk), wait there for our next wave (wait), hit a neutral when
-- the wave's time to the lane point next to the camp is about the neutrals' time there (hit), walk to where the wave
-- will be (lead), and let go once our creeps and the neutrals fight (met) or the neutrals do not follow.
--
-- Lines:
--   [SHy-PULL] camp-candidate lane= camp=<x,y> type= pathDist= pathPoint=<x,y> amount= ok=   once per team and lane
--   [SHy-PULL] start lane= camp=<x,y> type= hitAt=<x,y> pathPoint=<x,y> pathDist= dist= front= frontToEnemyT1= amount= pos=
--   [SHy-PULL] hit camp= type= second= hitAt=<bot x,y> walkTo=<x,y> wave=<x,y> waveEta= neutralEta= landed= neutrals=
--   [SHy-PULL] result ok=yes|no why=met|no-aggro|neutrals-reset|timeout|interrupted|empty|unseen|no-wave|late
--     stop= lane= camp= type= second= met=<x,y> metAfter= front-before= front-after= neutralsFollowed= hitAt= walkTo=
--     RESULT_AFTER s after the hit (or the start), so front-after shows what the pull did to the lane.
--   [SHy-PULL] skip why= ...   at most every SKIP_LOG_EVERY s per bot, or when the reason changes; not for the
--     ordinary outs (not a support, the clock, the same wave, the lane not pushed).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Stack = require(GetScriptDirectory() .. "/lib/systems/stack")
local StackRules = require(GetScriptDirectory() .. "/lib/systems/stack_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_pull_rules")
local MapObjectives = require(GetScriptDirectory() .. "/lib/systems/map_objectives")

local X = {}

-- A pull that the laning mode has not run for this long (another mode won) is dropped.
local LOST_MODE_SECONDS = 3
-- No pull of a camp with a visible enemy hero this close to it. A running pull ends when an enemy hero comes within
-- ABORT_ENEMY_RADIUS of the camp (walking there) or of the bot (at the camp, leading the neutrals). Enemy heroes near
-- the bot at the lane front are normal and do not stop a start.
local ENEMY_RADIUS = 1500
local ABORT_ENEMY_RADIUS = 1200
-- Our lane creeps within this of the lane point count for the wave.
local WAVE_SCAN = 2800
-- The bot is at its spot within this.
local ARRIVE_DIST = 150
-- A camp out of sight is stepped in on until this close to its centre.
local STEP_MIN = 250
-- A neutral attacked by our lane creep counts for the camp within this of the camp centre (it followed the bot out).
local MET_CAMP_RADIUS = 2000
local SKIP_LOG_EVERY = 10
-- Seconds between the scans of the camp and the wave while waiting, and of the targets while leading.
local SCAN_EVERY = 0.3

local LANE_NAMES = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
local T1_BY_LANE = { [LANE_TOP] = TOWER_TOP_1, [LANE_MID] = TOWER_MID_1, [LANE_BOT] = TOWER_BOT_1 }

-- Per team and lane: the camps of our side with their nearest creep-path point (computed once, logged once).
local candidates = {}
-- Per team and camp: pulls that worked / failed this game.
local campStats = {}
-- Per team and camp: the bot pulling it now.
local claims = {}

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end
local function Log(fmt, ...)
	pcall(print, string.format(fmt, ...))
end
local function XY(v)
	if v == nil then
		return "-"
	end
	return string.format("%.0f,%.0f", v.x, v.y)
end
local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
local function TeamKey(key)
	return tostring(GetTeam()) .. ":" .. key
end

local function LaneT1(team, lane)
	local id = T1_BY_LANE[lane]
	if id == nil then
		return nil
	end
	local tower = GetTower(team, id)
	if tower ~= nil and Fu.IsValidBuilding(tower) and tower:IsAlive() then
		return tower
	end
	return nil
end

-- Our lane front as a share of the way from our T1 to the enemy T1 (nil when a T1 is down), the front location and
-- the engine's front amount (logged only: which end it counts from is not settled, see Rules.FrontShare).
local function Front(lane)
	local ourT1, enemyT1 = LaneT1(GetTeam(), lane), LaneT1(GetOpposingTeam(), lane)
	local okLoc, front = pcall(GetLaneFrontLocation, GetTeam(), lane, 0)
	local okAmount, amount = pcall(GetLaneFrontAmount, GetTeam(), lane, false)
	amount = okAmount and type(amount) == "number" and amount or -1
	if ourT1 == nil or enemyT1 == nil or not okLoc or front == nil then
		return nil, nil, amount, enemyT1
	end
	return Rules.FrontShare(Dist(front, ourT1:GetLocation()), Dist(front, enemyT1:GetLocation())),
		front,
		amount,
		enemyT1
end

local function IsLaneCreep(unit)
	local name = unit:GetUnitName() or ""
	return string.find(name, "creep_goodguys", 1, true) ~= nil
		or string.find(name, "creep_badguys", 1, true) ~= nil
		or string.find(name, "goodguys_siege", 1, true) ~= nil
		or string.find(name, "badguys_siege", 1, true) ~= nil
end

-- The camps of our side with the nearest point of our lane's creep path (sampled from BEHIND_T1 behind our T1 to the
-- point between the T1s, Rules.PathRange). Once per team and lane; each one logged once.
local function Candidates(bot, lane, ourT1)
	local cacheKey = TeamKey(tostring(lane))
	if candidates[cacheKey] ~= nil then
		return candidates[cacheKey]
	end
	local list = {}
	local okAlong, along = pcall(GetAmountAlongLane, lane, ourT1:GetLocation())
	if not okAlong or type(along) ~= "table" or type(along.amount) ~= "number" then
		return list
	end
	local enemyT1 = LaneT1(GetOpposingTeam(), lane)
	local enemyAmount = nil
	if enemyT1 ~= nil then
		local okEnemy, enemyAlong = pcall(GetAmountAlongLane, lane, enemyT1:GetLocation())
		if okEnemy and type(enemyAlong) == "table" and type(enemyAlong.amount) == "number" then
			enemyAmount = enemyAlong.amount
		end
	end
	local function LocAt(amount)
		local okPoint, point = pcall(GetLocationAlongLane, lane, amount)
		return okPoint and point or nil
	end
	local fromAmount, toAmount = Rules.PathRange(along.amount, enemyAmount, LocAt, Fu.GetTeamFountain())
	local points = {}
	for _, amount in ipairs(Rules.PathSamples(fromAmount, toAmount, 32)) do
		local okPoint, point = pcall(GetLocationAlongLane, lane, amount)
		if okPoint and point ~= nil then
			points[#points + 1] = { loc = point, amount = amount }
		end
	end
	local ourSide = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	local spawners = Stack.Spawners()
	if spawners[1] == nil then
		-- Not read yet: try again next time, no cache.
		return list
	end
	for _, spawner in ipairs(spawners) do
		local side, _, by = Fu.Site.CampSide(spawner)
		if side == ourSide and by == "position" then
			local best, bestDist = nil, math.huge
			for _, p in ipairs(points) do
				local d = Dist(spawner.location, p.loc)
				if d < bestDist then
					best, bestDist = p, d
				end
			end
			if best ~= nil then
				local c = {
					key = Stack.CampKey(spawner.location),
					loc = spawner.location,
					type = tostring(spawner.type),
					pathPoint = best.loc,
					pathDist = bestDist,
					amount = best.amount,
				}
				list[#list + 1] = c
				-- Only the camps near the lane are worth a line (two path limits: the ones just out show the margin).
				if bestDist <= Rules.PATH_DIST_MAX * 2 then
					local ok = Rules.CampOk({ ourSide = true, type = c.type, pathDist = bestDist, dist = 0 })
					Log(
						"[SHy-PULL] t=%.0f %s camp-candidate lane=%s camp=%s type=%s pathDist=%d pathPoint=%s amount=%.3f ok=%s",
						DotaTime(),
						HeroName(bot),
						LANE_NAMES[lane] or tostring(lane),
						XY(c.loc),
						c.type,
						math.floor(bestDist),
						XY(best.loc),
						best.amount,
						ok and "yes" or "no"
					)
				end
			end
		end
	end
	candidates[cacheKey] = list
	return list
end

local function LogSkip(bot, now, why, extra)
	if bot._pullSkipWhy == why and now < (bot._pullSkipAt or -999) then
		return
	end
	bot._pullSkipWhy = why
	bot._pullSkipAt = now + SKIP_LOG_EVERY
	Log("[SHy-PULL] t=%.0f %s skip why=%s%s", now, HeroName(bot), why, extra or "")
end

-- Where the bot waits: WAIT_DIST from the camp toward the lane point (farther out when that spot is blocked).
local function WaitSpot(camp)
	for _, d in ipairs({ Rules.WAIT_DIST, Rules.WAIT_DIST + 200, Rules.WAIT_DIST + 400 }) do
		local x, y = StackRules.PointFromCamp(camp.loc.x, camp.loc.y, camp.pathPoint.x, camp.pathPoint.y, d)
		local spot = Vector(x, y, camp.loc.z or 0)
		if IsLocationPassable(spot) then
			return spot
		end
	end
	return camp.pathPoint
end

-- Ordinary outs, no skip line.
local QUIET = {
	["not-support"] = true,
	["too-early"] = true,
	["too-late"] = true,
	["same-wave"] = true,
	["not-pushed"] = true,
	["no-t1"] = true,
}

-- Our wave in this lane is at the enemy T1 (within Rules.PUSHED_DIST of it). False when a T1 is down or not seen. The
-- lotus mode's pushed-lane look (map_objectives.lua, Rules.PushedLook) asks this.
function X.LanePushed(lane)
	local _, frontLoc, _, enemyT1 = Front(lane)
	return frontLoc ~= nil and enemyT1 ~= nil and Dist(frontLoc, enemyT1:GetLocation()) <= Rules.PUSHED_DIST
end

-- The lotus mode chose a pushed-lane look for this bot within this many seconds: the pull waits for it.
local LOTUS_FIRST_FRESH = 2

-- This bot's task for the wave (Rules.Schedule): "lotus" while a lotus mark is near and a pool is in its walk,
-- "lotus-first" while the lotus mode is on a pushed-lane look for it, "stack" while the stack system may start this
-- minute, else "pull".
function X.Task(bot, now)
	local interval = MapObjectives.LotusInterval()
	local toMark = MapObjectives.SecondsToNextMark(interval)
	local inReach = false
	if toMark <= Rules.LOTUS_LEAD or interval - toMark <= Rules.LOTUS_AFTER then
		local okPools, locs = pcall(MapObjectives.GetLotusPoolLocations)
		if okPools and locs ~= nil then
			local loc, dist = MapObjectives.PickLotusForBot(bot, locs)
			inReach = loc ~= nil and dist <= MapObjectives.WALK_WINDOW
		end
	end
	return Rules.Schedule({
		time = now,
		lanePhase = bot.isInLanePhase,
		lotusInterval = interval,
		toLotusMark = toMark,
		lotusInReach = inReach,
		lastStackAt = bot._stackLastAt,
		lotusFirst = now - (bot._lotusPushedLookAt or -999) <= LOTUS_FIRST_FRESH,
	})
end

-- Try to start a pull. Returns true when one started.
local function TryStart(bot, lane)
	local now = DotaTime()
	if now < (bot._pullTryAt or -1) then
		return false
	end
	bot._pullTryAt = now + 1
	local pos = Fu.GetPosition(bot)
	-- The bot's own laning phase (#352: until a T1 of its lane falls, at most 15:00; was END_TIME, 10:00).
	local lanePhase = bot.isInLanePhase
	if pos ~= 4 and pos ~= 5 or lanePhase == false or lanePhase == nil and now >= Rules.END_TIME then
		return false
	end
	-- The candidate camps are logged on a support's first laning think, so a game without a pull still shows them.
	local ourT1 = LaneT1(GetTeam(), lane)
	if ourT1 ~= nil then
		Candidates(bot, lane, ourT1)
	end
	local front, frontLoc, amount, enemyT1 = Front(lane)
	local frontToEnemyT1 = nil
	if front ~= nil and frontLoc ~= nil and enemyT1 ~= nil then
		frontToEnemyT1 = Dist(frontLoc, enemyT1:GetLocation())
	end
	local _, partner, partnerHp, partnerEnemies, partnerHit = Stack.PartnerThreat(pos)
	local ok, why = Rules.CanStart({
		pos = pos,
		time = now,
		lanePhase = bot.isInLanePhase,
		lastPullAt = bot._pullLastAt,
		hp = Fu.GetHP(bot),
		frontToEnemyT1 = frontToEnemyT1,
		task = X.Task(bot, now),
		partnerThreat = Rules.CoreThreat(partner ~= nil and partner:IsAlive(), partnerHp, partnerHit),
		botHit = bot:WasRecentlyDamagedByAnyHero(3.0),
		stacking = Stack.IsActive(bot) or Stack.AbortHold(bot),
	})
	if not ok then
		-- The lotus / stack yields: once per wave.
		local waveKey = math.floor(now / Rules.WAVE_PERIOD)
		local yield = why == "lotus" or why == "stack" or why == "lotus-first"
		local once = not yield or bot._pullYieldLog ~= why .. waveKey
		if not QUIET[why] and once then
			if yield then
				bot._pullYieldLog = why .. waveKey
				bot._pullSkipWhy, bot._pullSkipAt = nil, nil
			end
			LogSkip(
				bot,
				now,
				why,
				string.format(
					" front=%.2f frontToEnemyT1=%d partnerHp=%.2f partnerEnemies=%d partnerHit=%s",
					front or -1,
					math.floor(frontToEnemyT1 or -1),
					partnerHp or -1,
					partnerEnemies or 0,
					partnerHit and "yes" or "no"
				)
			)
		end
		return false
	end
	local camps = {}
	for _, c in ipairs(Candidates(bot, lane, ourT1)) do
		local stats = campStats[TeamKey(c.key)] or {}
		local claim = claims[TeamKey(c.key)]
		camps[#camps + 1] = {
			camp = c,
			ourSide = true,
			type = c.type,
			pathDist = c.pathDist,
			dist = GetUnitToLocationDistance(bot, c.loc),
			fails = stats.fails,
			wins = stats.wins,
			respawnAt = stats.respawnAt,
			time = now,
			claimed = claim ~= nil and claim ~= bot or Stack.IsClaimed(c.key, bot),
		}
	end
	local spawners = Stack.Spawners()
	local pick = Rules.PickCamp(camps, function(c)
		if
			Stack.EnemyHeroNear(c.camp.loc, ENEMY_RADIUS)
			or Fu.Site.IsCampDangerous(bot, { cattr = { location = c.camp.loc } })
		then
			return "enemy"
		end
		if IsLocationVisible(c.camp.loc) and Stack.CampCreeps(c.camp.loc, spawners, nil) == 0 then
			return "empty"
		end
		return false
	end)
	if pick == nil then
		local counts, order, failed = {}, {}, nil
		for _, c in ipairs(camps) do
			if counts[c.why] == nil then
				counts[c.why] = 0
				order[#order + 1] = c.why
			end
			counts[c.why] = counts[c.why] + 1
			if c.why == "camp-failed" and (failed == nil or c.dist < failed.dist) then
				failed = c
			end
		end
		if failed ~= nil and counts["ok"] == nil then
			LogSkip(
				bot,
				now,
				"camp-failed",
				string.format(" camp=%s fails=%d front=%.2f", XY(failed.camp.loc), failed.fails or 0, front)
			)
			return false
		end
		local parts = {}
		for _, w in ipairs(order) do
			parts[#parts + 1] = w .. ":" .. counts[w]
		end
		LogSkip(bot, now, "no-camp", string.format(" camps=%s front=%.2f", table.concat(parts, ","), front))
		return false
	end
	local camp = pick.camp
	local hitAt = WaitSpot(camp)
	claims[TeamKey(camp.key)] = bot
	bot._pullLastAt = now
	bot._lanePull = {
		phase = "walk",
		key = camp.key,
		loc = camp.loc,
		type = camp.type,
		lane = lane,
		pathPoint = camp.pathPoint,
		hitAt = hitAt,
		enemyT1Loc = enemyT1:GetLocation(),
		startAt = now,
		modeSeenAt = now,
		frontBefore = front,
		amountBefore = amount,
	}
	Log(
		"[SHy-PULL] t=%.0f %s start lane=%s camp=%s type=%s hitAt=%s pathPoint=%s pathDist=%d dist=%d front=%.2f frontToEnemyT1=%d amount=%.2f pos=%d",
		now,
		HeroName(bot),
		LANE_NAMES[lane] or tostring(lane),
		XY(camp.loc),
		camp.type,
		XY(hitAt),
		XY(camp.pathPoint),
		math.floor(camp.pathDist),
		math.floor(pick.dist),
		front,
		math.floor(frontToEnemyT1),
		amount,
		pos
	)
	return true
end

local function PrintResult(bot, r)
	local front, _, amountAfter = Front(r.lane)
	-- Games 179 and 181 printed front-after=-1.00 with both T1s standing: say which read failed (front-why=), and the
	-- engine's own lane amount before and after, which needs no tower.
	local frontWhy = "ok"
	if front == nil then
		if LaneT1(GetTeam(), r.lane) == nil then
			frontWhy = "our-t1"
		elseif LaneT1(GetOpposingTeam(), r.lane) == nil then
			frontWhy = "enemy-t1"
		else
			frontWhy = "front"
		end
	end
	local ok = r.why == "met"
	Log(
		"[SHy-PULL] t=%.0f %s result ok=%s why=%s stop=%s lane=%s camp=%s type=%s phase=%s second=%s met=%s metAfter=%s"
			.. " front-before=%.2f front-after=%.2f front-why=%s amount-before=%.2f amount-after=%.2f"
			.. " neutralsFollowed=%s hitAt=%s walkTo=%s",
		DotaTime(),
		HeroName(bot),
		ok and "yes" or "no",
		r.why,
		r.stop or "-",
		LANE_NAMES[r.lane] or tostring(r.lane),
		XY(r.loc),
		r.type,
		r.endPhase or "-",
		r.hitSecond ~= nil and string.format("%.1f", r.hitSecond) or "-",
		XY(r.metLoc),
		r.metAfter ~= nil and string.format("%.1f", r.metAfter) or "-",
		r.frontBefore or -1,
		front or -1,
		frontWhy,
		r.amountBefore or -1,
		amountAfter or -1,
		r.followed and "yes" or "no",
		r.hitLoc ~= nil and XY(r.hitLoc) or "-",
		XY(r.walkTo)
	)
end

-- End the running pull: the bot goes back to the laning logic, the result line follows RESULT_AFTER s after the hit.
local function Finish(bot, why, stop, metLoc)
	local p = bot._lanePull
	if p == nil then
		return
	end
	local now = DotaTime()
	bot._lanePull = nil
	if claims[TeamKey(p.key)] == bot then
		claims[TeamKey(p.key)] = nil
	end
	local stats = campStats[TeamKey(p.key)] or { fails = 0, wins = 0 }
	campStats[TeamKey(p.key)] = stats
	if why == "met" then
		stats.wins = stats.wins + 1
	elseif Rules.CountsAsFail(why) then
		stats.fails = stats.fails + 1
	end
	stats.respawnAt = Rules.RespawnAt(why, now) or stats.respawnAt
	p.why = why
	p.stop = stop
	p.endPhase = p.phase
	p.metLoc = metLoc
	p.metAfter = metLoc ~= nil and p.hitTime ~= nil and now - p.hitTime or nil
	-- Results wait in a queue: the next wave's pull may start before this one's line is due.
	bot._lanePullResults = bot._lanePullResults or {}
	table.insert(bot._lanePullResults, p)
end

-- Our lane creep that reaches the lane point first, with its time (nil: none coming).
local function NextWave(p)
	local pointToEnemy = Dist(p.pathPoint, p.enemyT1Loc)
	local best, bestEta = nil, nil
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if Fu.IsValid(creep) and IsLaneCreep(creep) then
			local loc = creep:GetLocation()
			local d = Dist(loc, p.pathPoint)
			if d <= WAVE_SCAN then
				local ahead = pointToEnemy - Dist(loc, p.enemyT1Loc)
				local eta = Rules.WaveEta(d, ahead, creep:GetCurrentMovementSpeed())
				if eta ~= nil and (bestEta == nil or eta < bestEta) then
					best, bestEta = creep, eta
				end
			end
		end
	end
	return best, bestEta
end

local function ScanCamp(bot, p, now)
	local scan = p.scan
	if scan ~= nil and now - scan.at < SCAN_EVERY then
		return scan
	end
	local list = {}
	local n, nearest = Stack.CampCreeps(p.loc, Stack.Spawners(), bot, list)
	local wave, waveEta = NextWave(p)
	scan = {
		at = now,
		count = n,
		creep = nearest,
		list = list,
		visible = IsLocationVisible(p.loc),
		wave = wave,
		waveEta = waveEta,
	}
	p.scan = scan
	return scan
end

local function LogHit(bot, p, now, landed)
	p.hitTime = now
	p.hitSecond = Rules.Second(now)
	p.hitLoc = bot:GetLocation()
	Log(
		"[SHy-PULL] t=%.0f %s hit camp=%s type=%s second=%.1f hitAt=%s walkTo=%s wave=%s waveEta=%.1f neutralEta=%.1f"
			.. " landed=%s neutrals=%d campDist=%d",
		now,
		HeroName(bot),
		XY(p.loc),
		p.type,
		p.hitSecond,
		XY(p.hitLoc),
		XY(p.walkTo),
		XY(p.waveLoc),
		p.waveEta or -1,
		p.neutralEta or -1,
		landed and "yes" or "no",
		#(p.neutrals or {}),
		math.floor(Dist(p.loc, p.pathPoint))
	)
end

-- The lead phase: whether our creeps and the camp's neutrals fight (and where), whether a neutral targets the bot.
local function LeadScan(bot, p)
	local metLoc, following = nil, false
	for _, neutral in ipairs(p.neutrals or {}) do
		if Fu.IsValid(neutral) then
			local target = neutral:GetAttackTarget()
			if target ~= nil then
				if target == bot then
					following = true
				elseif
					Fu.IsValid(target)
					and target:GetTeam() == GetTeam()
					and not target:IsHero()
					and IsLaneCreep(target)
				then
					metLoc = metLoc or neutral:GetLocation()
				end
			end
		end
	end
	if metLoc == nil then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
			if Fu.IsValid(creep) then
				local target = creep:GetAttackTarget()
				if
					target ~= nil
					and Fu.IsValid(target)
					and target:GetTeam() == TEAM_NEUTRAL
					and GetUnitToLocationDistance(target, p.loc) <= MET_CAMP_RADIUS
				then
					metLoc = target:GetLocation()
					break
				end
			end
		end
	end
	return metLoc, following
end

-- Called early in the laning mode's Think. lane: the bot's lane. Returns true when the pull gave the order.
function X.Think(bot, lane)
	if bot._lanePull == nil and not TryStart(bot, lane) then
		return false
	end
	local p = bot._lanePull
	local now = DotaTime()
	p.modeSeenAt = now
	if p.phase == "walk" then
		if now - p.startAt > Rules.WALK_MAX then
			Finish(bot, "late")
			return false
		end
		if GetUnitToLocationDistance(bot, p.hitAt) > ARRIVE_DIST then
			bot:Action_MoveToLocation(p.hitAt)
			return true
		end
		p.phase = "wait"
		p.waitAt = now
	end
	if p.phase == "wait" then
		local scan = ScanCamp(bot, p, now)
		if scan.creep == nil then
			if scan.visible then
				Finish(bot, "empty")
				return false
			end
			if GetUnitToLocationDistance(bot, p.loc) > STEP_MIN then
				p.stepped = true
				bot:Action_MoveToLocation(p.loc)
				return true
			end
			Finish(bot, "unseen")
			return false
		end
		if p.stepped and p.holdAt == nil then
			p.holdAt = bot:GetLocation()
		end
		local neutralEta = Rules.NeutralEta(Dist(p.loc, p.pathPoint), scan.creep:GetCurrentMovementSpeed())
		if Fu.IsValid(scan.wave) and Rules.HitNow(scan.waveEta, neutralEta) then
			local waveLoc = scan.wave:GetLocation()
			local x, y = Rules.WaveAt(
				waveLoc.x,
				waveLoc.y,
				p.pathPoint.x,
				p.pathPoint.y,
				scan.wave:GetCurrentMovementSpeed(),
				neutralEta
			)
			p.walkTo = Vector(x, y, p.pathPoint.z or 0)
			p.waveLoc = waveLoc
			p.waveEta = scan.waveEta
			p.neutralEta = neutralEta
			p.neutrals = scan.list
			p.target = scan.creep
			p.phase = "hit"
			p.orderAt = now
			p.orderedAt = now
			p.lastAttack = bot:GetLastAttackTime()
			bot:Action_AttackUnit(scan.creep, true)
			return true
		end
		if now - p.waitAt > Rules.WAIT_MAX then
			Finish(bot, "no-wave")
			return false
		end
		bot:Action_MoveToLocation(p.holdAt or p.hitAt)
		return true
	end
	if p.phase == "hit" then
		local landed = bot:GetLastAttackTime() > p.lastAttack
		if landed or now - p.orderAt >= Rules.HIT_MAX then
			LogHit(bot, p, now, landed)
			p.phase = "lead"
			bot:Action_MoveToLocation(p.walkTo)
			return true
		end
		if not Fu.IsValid(p.target) or not p.target:CanBeSeen() then
			local _, creep = Stack.CampCreeps(p.loc, Stack.Spawners(), bot)
			if creep == nil then
				LogHit(bot, p, now, false)
				Finish(bot, "no-aggro")
				return false
			end
			p.target = creep
			p.orderedAt = -math.huge
		end
		-- As the stack: repeat the order only when the bot is not attacking, at most every 0.7 s.
		if
			p.orderedAt == -math.huge
			or now - p.orderedAt >= 0.7 and bot:GetCurrentActionType() ~= BOT_ACTION_TYPE_ATTACK
		then
			p.orderedAt = now
			bot:Action_AttackUnit(p.target, true)
		end
		return true
	end
	-- lead
	if p.leadScanAt == nil or now - p.leadScanAt >= SCAN_EVERY then
		p.leadScanAt = now
		local metLoc, following = LeadScan(bot, p)
		if following then
			p.followed = true
			p.followedAt = now
		end
		local state = Rules.LeadState(now - p.hitTime, metLoc ~= nil, p.followed, p.followedAt and now - p.followedAt)
		if state ~= "lead" then
			Finish(bot, state, nil, metLoc)
			return false
		end
	end
	if GetUnitToLocationDistance(bot, p.walkTo) > ARRIVE_DIST then
		bot:Action_MoveToLocation(p.walkTo)
		return true
	end
	-- At the meet point before the wave: on to our nearest lane creep.
	local creeps = bot:GetNearbyLaneCreeps(1600, false) or {}
	if Fu.IsValid(creeps[1]) then
		bot:Action_MoveToLocation(creeps[1]:GetLocation())
	else
		bot:Action_MoveToLocation(p.walkTo)
	end
	return true
end

-- Every frame from the laning mode's GetDesire, before its early returns: the result line, and the end of a pull
-- that is no longer safe or that another mode took over.
function X.Track(bot)
	local now = DotaTime()
	local results = bot._lanePullResults
	if results ~= nil and results[1] ~= nil then
		local r = results[1]
		if now >= (r.hitTime or r.startAt) + Rules.RESULT_AFTER then
			table.remove(results, 1)
			PrintResult(bot, r)
		end
	end
	local p = bot._lanePull
	if p == nil or now < (p.checkAt or -1) then
		return
	end
	p.checkAt = now + 0.5
	if not bot:IsAlive() then
		Finish(bot, "interrupted", "dead")
		return
	end
	if bot:GetActiveMode() == BOT_MODE_LANING then
		p.modeSeenAt = now
	elseif now - p.modeSeenAt > LOST_MODE_SECONDS then
		Finish(bot, "interrupted", "mode-" .. tostring(bot:GetActiveMode()))
		return
	end
	if Fu.GetHP(bot) < 0.5 or bot:WasRecentlyDamagedByAnyHero(2.0) then
		Finish(bot, "interrupted", "hit")
		return
	end
	if Stack.EnemyHeroNear(p.phase == "walk" and p.loc or bot:GetLocation(), ABORT_ENEMY_RADIUS) then
		Finish(bot, "interrupted", "enemy")
		return
	end
	local _, partner, partnerHp = Stack.PartnerThreat(Fu.GetPosition(bot))
	if Rules.CoreAbort(partner ~= nil and partner:IsAlive(), partnerHp) then
		Finish(bot, "interrupted", "partner")
	end
end

-- The laning mode's desire while a pull runs (Rules.Desire); a pull the laning mode stands down from ends.
function X.Desire(bot, own)
	local desire, drop = Rules.Desire(own, bot._lanePull ~= nil)
	if drop then
		Finish(bot, "interrupted", "laning-off")
	end
	return desire
end

function X.IsActive(bot)
	return bot._lanePull ~= nil
end

-- Whether a bot of ours other than `bot` pulls or stacks the camp at this location (#140: a core leaving a pushed lane
-- does not take the camp its support is pulling).
function X.IsCampClaimed(location, bot)
	local key = Stack.CampKey(location)
	local claim = claims[TeamKey(key)]
	return claim ~= nil and claim ~= bot or Stack.IsClaimed(key, bot)
end

return X
