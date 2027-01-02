-- Tower defense desire, and the team chat that asks allies to come defend.
local SafetyRules = require(GetScriptDirectory() .. "/lib/systems/safety_rules")
local function arrayFilter(self, callback, thisArg)
	local result = {}
	local count = 0
	for i = 1, #self do
		if callback(thisArg, self[i], i - 1, self) then
			count = count + 1
			result[count] = self[i]
		end
	end
	return result
end
local function stringIncludes(self, searchString, position)
	if not position then
		position = 1
	else
		position = position + 1
	end
	local foundIndex = string.find(self, searchString, position, true)
	return foundIndex ~= nil
end
local function arrayFind(self, callback, thisArg)
	for i = 1, #self do
		local element = self[i]
		if callback(thisArg, element, i - 1, self) then
			return element
		end
	end
	return nil
end
local Defend = {}
-- Perf.Step (#543): names the steps of the defend desire in [SHy-PERFALL] kind=detail.
Defend.Step = require(GetScriptDirectory() .. "/lib/systems/perf").Step
local getDefendState, getGameState, getLaneState, getUnitLists, locationKey, locationRadiusKey, countRecentlySeenEnemies, isAliveBuilding, isBaseDefenseActive, isDefendingOtherLane, getWeightedEnemyCount, getMostThreatenedLane, getClosestPosition, noOtherTravelBootsDefender, getHighGroundWaitPoint, pingForDefense, localizationLoaded, Localization, maxDefendDesire, ancientThreatRadius, baseDefenseSeconds, enemyCountCacheSeconds, lastSeenSeconds, ourTeam, threatLaneLock, baseDefenseUntil, travelBootsDefenderTime, enemyCountCache, stateCacheSeconds, gameStateCache, laneStateCache, unitListCache
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local Barracks = Dota.Barracks
local BotMode = Dota.BotMode
local BotModeDesire = Dota.BotModeDesire
local Lane = Dota.Lane
local Tower = Dota.Tower
local UnitType = Dota.UnitType
local NativeOperators = require(GetScriptDirectory() .. "/lib/vendor/native_operators")
local vectorAdd = NativeOperators.add
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local getLocationToLocationDistance = Utils.GetLocationToLocationDistance
local CacheKeys = require(GetScriptDirectory() .. "/lib/systems/cache_keys")
-- Each bot reads its own laning-phase flag from the shared game state (Cache.OwnLaningPhase, #165).
local Cache = require(GetScriptDirectory() .. "/lib/systems/cache")
-- The last stand at our Ancient (#294): hold behind it, hit the closest, all in only for a kill or even numbers.
local LastStandRules = require(GetScriptDirectory() .. "/lib/systems/last_stand_rules")
function getDefendState(bot)
	if not bot._defend then
		bot._defend = {
			defendLoc = GetLaneFrontLocation(ourTeam, Lane.Mid, 0),
			weAreStronger = false,
			distanceToLane = { [Lane.Top] = 0, [Lane.Mid] = 0, [Lane.Bot] = 0 },
		}
	end
	return bot._defend
end
function getGameState()
	local now = DotaTime()
	if gameStateCache and now - gameStateCache.lastUpdate < stateCacheSeconds then
		return Cache.OwnLaningPhase(gameStateCache, "defend")
	end
	local team = GetTeam()
	local enemyTeam = GetOpposingTeam()
	local dotaTime = DotaTime()
	local gameMode = GetGameMode()
	local currentTime = gameMode == 23 and dotaTime * 1.65 or dotaTime
	local ourAncient = GetAncient(team)
	local ancientLocation = ourAncient ~= nil and ourAncient:GetLocation() or nil
	local defendersAtAncient = 0
	if ancientLocation ~= nil then
		local alliesNearAncient = Fu.GetAlliesNearLoc(ancientLocation, 2500)
		for _, ally in ipairs(alliesNearAncient) do
			if Fu.IsValidHero(ally) then
				defendersAtAncient = defendersAtAncient + 1
			end
		end
	end
	gameStateCache = {
		lastUpdate = now,
		currentTime = currentTime,
		gameMode = gameMode,
		team = team,
		enemyTeam = enemyTeam,
		ourAncient = ourAncient,
		enemyAncient = GetAncient(enemyTeam),
		aliveAllyCount = Fu.GetNumOfAliveHeroes(false),
		aliveEnemyCount = Fu.GetNumOfAliveHeroes(true),
		isLaningPhase = Fu.IsInLaningPhase(),
		isEarlyGame = Fu.IsEarlyGame(),
		isMidGame = Fu.IsMidGame(),
		isLateGame = Fu.IsLateGame(),
		teamFountain = Fu.GetTeamFountain(),
		teamFountainTpPoint = Fu.Utils.GetTeamFountainTpPoint(),
		enemiesOnHG = Fu.Utils.CountEnemyHeroesOnHighGround(team),
		enemiesAtAncient = ancientLocation ~= nil and Fu.Utils.CountEnemyHeroesNear(ancientLocation, 2200) or 0,
		ancientHP = ourAncient ~= nil and ourAncient:IsAlive() and Fu.GetHP(ourAncient) or 1,
		defendersAtAncient = defendersAtAncient,
	}
	return Cache.OwnLaningPhase(gameStateCache, "defend")
end
function getLaneState()
	local now = DotaTime()
	if laneStateCache and now - laneStateCache.lastUpdate < stateCacheSeconds then
		return laneStateCache
	end
	local team = GetTeam()
	local enemyTeam = GetOpposingTeam()
	laneStateCache = {
		lastUpdate = now,
		laneFronts = {
			[Lane.Top] = GetLaneFrontLocation(team, Lane.Top, 0),
			[Lane.Mid] = GetLaneFrontLocation(team, Lane.Mid, 0),
			[Lane.Bot] = GetLaneFrontLocation(team, Lane.Bot, 0),
		},
		enemyLaneFronts = {
			[Lane.Top] = GetLaneFrontLocation(enemyTeam, Lane.Top, 0),
			[Lane.Mid] = GetLaneFrontLocation(enemyTeam, Lane.Mid, 0),
			[Lane.Bot] = GetLaneFrontLocation(enemyTeam, Lane.Bot, 0),
		},
		highGroundEdgeWaitPoints = {
			[Lane.Top] = getHighGroundWaitPoint(team, Lane.Top),
			[Lane.Mid] = getHighGroundWaitPoint(team, Lane.Mid),
			[Lane.Bot] = getHighGroundWaitPoint(team, Lane.Bot),
		},
	}
	return laneStateCache
end
function getUnitLists()
	local now = DotaTime()
	if unitListCache and now - unitListCache.lastUpdate < stateCacheSeconds then
		return unitListCache
	end
	local teamMembers = {}
	do
		local i = 1
		while i <= #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(i)
			if member ~= nil then
				teamMembers[#teamMembers + 1] = member
			end
			i = i + 1
		end
	end
	unitListCache = {
		lastUpdate = now,
		enemyBuildings = GetUnitList(UnitType.EnemyBuildings),
		alliedHeroes = GetUnitList(UnitType.AlliedHeroes),
		enemyHeroes = arrayFilter(GetUnitList(UnitType.Enemies), function(_, unit)
			return Fu.IsValidHero(unit)
		end),
		alliedCreeps = GetUnitList(UnitType.AlliedCreeps),
		enemyCreeps = arrayFilter(GetUnitList(UnitType.Enemies), function(_, unit)
			return unit:IsCreep() or unit:IsAncientCreep()
		end),
		teamMembers = teamMembers,
	}
	return unitListCache
end
function locationKey(location)
	return location
			and (tostring(math.floor(location.x / 200) * 200) .. ":") .. tostring(math.floor(location.y / 200) * 200)
		or "0:0"
end
function locationRadiusKey(location, radius)
	return (locationKey(location) .. "|") .. tostring(math.floor(radius or 0))
end
function countRecentlySeenEnemies(location, radius, maxAge)
	if maxAge == nil then
		maxAge = lastSeenSeconds
	end
	local gameState = getGameState()
	local count = 0
	for _, playerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		do
			local continued
			repeat
				if not IsHeroAlive(playerId) then
					continued = true
					break
				end
				local lastSeenInfo = GetHeroLastSeenInfo(playerId)
				if
					lastSeenInfo
					and lastSeenInfo[1]
					and lastSeenInfo[1].time_since_seen <= maxAge
					and getLocationToLocationDistance(lastSeenInfo[1].location, location) <= radius
				then
					count = count + 1
				end
				continued = true
			until true
			if not continued then
				break
			end
		end
	end
	return count
end
function isAliveBuilding(unit)
	return unit ~= nil and unit:IsAlive() and unit:IsBuilding()
end
function isBaseDefenseActive()
	return DotaTime() < (baseDefenseUntil or -1)
end
function isDefendingOtherLane(bot, lane)
	local mode = bot:GetActiveMode()
	if lane == Lane.Top then
		return mode == BotMode.DefendTowerMid or mode == BotMode.DefendTowerBot
	end
	if lane == Lane.Mid then
		return mode == BotMode.DefendTowerTop or mode == BotMode.DefendTowerBot
	end
	if lane == Lane.Bot then
		return mode == BotMode.DefendTowerTop or mode == BotMode.DefendTowerMid
	end
	return false
end
function getWeightedEnemyCount(location, radius)
	local now = DotaTime()
	local cacheKey = locationRadiusKey(location, radius)
	local cached = enemyCountCache[cacheKey]
	if cached and now - cached.t <= enemyCountCacheSeconds then
		return cached.count
	end
	local unitLists = getUnitLists()
	local weightedCount = 0
	-- Heroes and creeps both count. The list used to be heroes only, so the creep
	-- weights below never applied and a creep wave read as 0.
	local units = {}
	for _, unit in ipairs(unitLists.enemyHeroes) do
		units[#units + 1] = unit
	end
	for _, unit in ipairs(unitLists.enemyCreeps) do
		units[#units + 1] = unit
	end
	for _, unit in ipairs(units) do
		if Fu.IsValid(unit) and GetUnitToLocationDistance(unit, location) <= radius then
			local unitName = unit:GetUnitName() or ""
			if Fu.IsValidHero(unit) and not Fu.IsSuspiciousIllusion(unit) then
				weightedCount = weightedCount + (Fu.IsCore(unit) and 1 or 0.5)
			elseif string.find(unitName, "upgraded_mega", 1, true) ~= nil then
				weightedCount = weightedCount + 0.6
			elseif string.find(unitName, "upgraded", 1, true) ~= nil then
				weightedCount = weightedCount + 0.4
			elseif string.find(unitName, "siege", 1, true) ~= nil then
				weightedCount = weightedCount + 0.5
			elseif
				string.find(unitName, "warlock_golem", 1, true) ~= nil
				or string.find(unitName, "lone_druid_bear", 1, true) ~= nil
			then
				weightedCount = weightedCount + 1
			elseif
				unit:IsCreep()
				or unit:IsAncientCreep()
				or unit:IsDominated()
				or unit:HasModifier("modifier_chen_holy_persuasion")
				or unit:HasModifier("modifier_dominated")
			then
				weightedCount = weightedCount + 0.2
			end
		end
	end
	weightedCount = math.floor(weightedCount)
	enemyCountCache[cacheKey] = { t = now, count = weightedCount }
	return weightedCount
end
-- Plain count of enemy creeps and summons near a spot, no weights.
local function CountEnemyCreepsNear(loc, radius)
	if loc == nil then
		return 0
	end
	local count = 0
	for _, unit in ipairs(getUnitLists().enemyCreeps) do
		if Fu.IsValid(unit) and unit:IsAlive() and GetUnitToLocationDistance(unit, loc) <= radius then
			count = count + 1
		end
	end
	return count
end
-- Records why a lane's defend desire came back zero, for the [SHy-DEFEND] log.
local function DefNone(bot, why)
	bot._defendWhy = why
	return BotModeDesire.None
end
local BASE_CREEP_RADIUS = 1400
-- The Ancient lost HP in the last 3s (read twice a second for the team).
local ancientHitState = { hp = nil, at = -999, checkAt = -999 }
local function AncientBeingHit(ancient)
	if ancient == nil or not ancient:IsAlive() then
		return false
	end
	local now = DotaTime()
	if now >= ancientHitState.checkAt then
		ancientHitState.checkAt = now + 0.5
		local hp = ancient:GetHealth()
		if ancientHitState.hp ~= nil and hp < ancientHitState.hp then
			ancientHitState.at = now
		end
		ancientHitState.hp = hp
	end
	return now - ancientHitState.at <= 3
end
-- Our base is being hit: heroes at the Ancient or on high ground, the Ancient
-- losing HP, or a creep wave at the T4s.
local function ReadBaseThreat(gameState)
	local ourAncient = gameState.ourAncient
	local threat = {
		exposed = false,
		ancHP = gameState.ancientHP or 1,
		heroes = gameState.enemiesAtAncient or 0,
		hg = gameState.enemiesOnHG or 0,
		creeps = 0,
		t4 = 0,
	}
	if ourAncient == nil or not ourAncient:IsAlive() then
		return threat
	end
	threat.creeps = CountEnemyCreepsNear(ourAncient:GetLocation(), BASE_CREEP_RADIUS)
	for _, id in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
		local tower = GetTower(gameState.team, id)
		if tower ~= nil and tower:IsAlive() then
			threat.t4 = threat.t4 + 1
		end
	end
	-- #53 (maintainer 2026-11-22): the Ancient counts while it is losing HP, not while it is below 95% (that never expires:
	-- game 068 52:00-52:30, all five held at 60% with nothing at the base).
	threat.hit = AncientBeingHit(ourAncient)
	threat.exposed = threat.heroes >= 1 or threat.hg >= 1 or threat.hit or threat.creeps >= 2
	return threat
end
-- #609: the same read for other modes (the secret shop trip waits while threat.exposed). Read only.
function Defend.BaseThreat()
	return ReadBaseThreat(getGameState())
end
function getMostThreatenedLane()
	local lanes = { Lane.Top, Lane.Mid, Lane.Bot }
	local bestLane = lanes[1]
	local bestScore = -1
	for _, lane in ipairs(lanes) do
		local building, healthScore, tier = unpack(Defend.GetFurthestBuildingOnLane(lane))
		local location = isAliveBuilding(building) and tier < 3 and building:GetLocation()
			or getHighGroundWaitPoint(ourTeam, lane)
		local heroCount = countRecentlySeenEnemies(location, 1800)
		local score = heroCount * 10
		if heroCount == 0 then
			local creepScore = math.min(getWeightedEnemyCount(location, 1200) * 0.4, 0.9)
			score = score + creepScore
		end
		if score > bestScore then
			bestScore = score
			bestLane = lane
		end
	end
	if DotaTime() <= threatLaneLock["until"] and threatLaneLock.lane ~= bestLane then
		if bestScore >= 10 then
			threatLaneLock = { lane = bestLane, ["until"] = DotaTime() + 3 }
			return bestLane
		end
		return threatLaneLock.lane
	end
	threatLaneLock = { lane = bestLane, ["until"] = DotaTime() + 3 }
	return bestLane
end
-- #543 MEASUREMENT: an experiment of the A/B harness. It comes out before this merges (AGENTS.md, Code conventions;
-- docs/MEASURING_PERFORMANCE.md), and with it the two switch tests in GetDefendDesireHelper's threat step.
--
-- What is measured: getMostThreatenedLane() and ReadBaseThreat() read only what the whole team shares (buildings,
-- where the enemy heroes were last seen, the creeps at the Ancient), yet the defend desire asks both once per lane
-- for every bot: 3 asks in a frame when one bot's desires are asked, up to 15 when all five are. One lane ask reads
-- the last-seen info of the five enemy heroes three times (a table of tables with a vector each). The step they are
-- in (defend.threat) allocated 323 kb a game second in games 432 to 434, 6% of all the scripts' garbage.
--   lane   the most threatened lane is worked out once per frame (one GameTime() value) and kept for the team;
--   base   the same for the base threat, at this one call site (the log and Defend.BaseThreat() read their own);
--   both   the two together.
-- Nothing is kept past the frame. The old functions are untouched: a second ask within a frame gives the same lane
-- and leaves the same lock (the lock is written with the same values), and the Ancient's HP watch reads at most
-- twice a second. Self-check, as in frame_cache.lua: every 64th kept answer is worked out again and compared. One
-- that differs prints "[SHy-DEFTEAM] ... differs" and the new answer is used; 3 that are 2% of a 5-minute window's
-- checks stop the experiment (PerfAb.Stop: every switch off, the old code from then on).
-- "[SHy-DEFTEAM] ... counts" every 5 minutes: the frames in which a switched read was asked, and per read the asks,
-- how many of them were answered from the kept answer, how many were checked and how many of those differed.
Defend.TeamReads = {
	CHECK_EVERY = 64,
	MIN_DIFFERS = 3,
	DIFFER_SHARE = 50, -- stop when the differing answers are 1 in 50 of the window's checks, or more
	MAX_DIFFER_LINES = 20, -- "differs" lines per game
	REPORT_WINDOW = 300, -- seconds of game time per "counts" line
	BASE_FIELDS = { "exposed", "ancHP", "heroes", "hg", "creeps", "t4", "hit" },
	switch = require(GetScriptDirectory() .. "/dev/perf_ab").Define({
		name = "defteam",
		variants = {
			{ name = "lane", on = { "lane" } },
			{ name = "base", on = { "base" } },
			{ name = "both", on = { "lane", "base" } },
		},
	}),
	lane = { at = nil, value = nil }, -- the kept lane and the GameTime() of its frame
	base = { at = nil, value = nil, state = nil }, -- the kept base threat, its frame and the game state it was read from
	frameAt = nil,
	reportAt = nil,
	windowStart = nil,
	differLines = 0,
}
function Defend.TeamReads.NewStats()
	return {
		frames = 0,
		laneAsks = 0,
		laneKept = 0,
		laneChecked = 0,
		laneDiffers = 0,
		baseAsks = 0,
		baseKept = 0,
		baseChecked = 0,
		baseDiffers = 0,
	}
end
Defend.TeamReads.stats = Defend.TeamReads.NewStats()
-- One counts line. Pure: tests read it.
function Defend.TeamReads.FormatCounts(now, teamName, span, counts)
	return string.format(
		"[SHy-DEFTEAM] t=%.0f %s counts window=%.0fs frames=%d laneAsks=%d laneKept=%d laneChecked=%d laneDiffers=%d"
			.. " baseAsks=%d baseKept=%d baseChecked=%d baseDiffers=%d",
		now,
		teamName,
		span,
		counts.frames,
		counts.laneAsks,
		counts.laneKept,
		counts.laneChecked,
		counts.laneDiffers,
		counts.baseAsks,
		counts.baseKept,
		counts.baseChecked,
		counts.baseDiffers
	)
end
function Defend.TeamReads.TeamName()
	return GetTeam() == TEAM_RADIANT and "radiant" or "dire"
end
-- A new frame: counted, and the counts line when its window is over.
function Defend.TeamReads.Frame(frame)
	local R = Defend.TeamReads
	if R.frameAt == frame then
		return
	end
	R.frameAt = frame
	local now = DotaTime()
	if R.reportAt == nil then
		R.windowStart = now
		R.reportAt = now + R.REPORT_WINDOW
	elseif now >= R.reportAt then
		pcall(print, R.FormatCounts(now, R.TeamName(), now - R.windowStart, R.stats))
		R.stats = R.NewStats()
		R.windowStart = now
		R.reportAt = now + R.REPORT_WINDOW
	end
	R.stats.frames = R.stats.frames + 1
end
-- A checked answer that was not the kept one.
function Defend.TeamReads.Differs(read, kept, fresh)
	local R = Defend.TeamReads
	local counts = R.stats
	if R.differLines < R.MAX_DIFFER_LINES then
		R.differLines = R.differLines + 1
		pcall(
			print,
			string.format(
				"[SHy-DEFTEAM] t=%.0f %s differs read=%s kept=%s fresh=%s",
				DotaTime(),
				R.TeamName(),
				read,
				tostring(kept),
				tostring(fresh)
			)
		)
	end
	local differs = counts.laneDiffers + counts.baseDiffers
	local checked = counts.laneChecked + counts.baseChecked
	if differs >= R.MIN_DIFFERS and differs * R.DIFFER_SHARE >= checked then
		require(GetScriptDirectory() .. "/dev/perf_ab").Stop("defteam-differs")
	end
end
-- The first field in which two base threats differ, as "<field>:<value>", or nil.
function Defend.TeamReads.BaseDiff(kept, fresh)
	for _, field in ipairs(Defend.TeamReads.BASE_FIELDS) do
		if kept[field] ~= fresh[field] then
			return field .. ":" .. tostring(kept[field]), field .. ":" .. tostring(fresh[field])
		end
	end
	return nil
end
function Defend.TeamReads.Lane()
	local R = Defend.TeamReads
	local frame = GameTime()
	R.Frame(frame)
	local kept, counts = R.lane, R.stats
	counts.laneAsks = counts.laneAsks + 1
	if kept.at ~= frame then
		kept.value = getMostThreatenedLane()
		kept.at = frame
		return kept.value
	end
	counts.laneKept = counts.laneKept + 1
	if counts.laneKept % R.CHECK_EVERY == 0 then
		local fresh = getMostThreatenedLane()
		counts.laneChecked = counts.laneChecked + 1
		if fresh ~= kept.value then
			counts.laneDiffers = counts.laneDiffers + 1
			local was = kept.value
			kept.value = fresh
			R.Differs("lane", was, fresh)
		end
	end
	return kept.value
end
function Defend.TeamReads.Base(gameState)
	local R = Defend.TeamReads
	local frame = GameTime()
	R.Frame(frame)
	local kept, counts = R.base, R.stats
	counts.baseAsks = counts.baseAsks + 1
	if kept.at ~= frame or kept.state ~= gameState then
		kept.value = ReadBaseThreat(gameState)
		kept.at = frame
		kept.state = gameState
		return kept.value
	end
	counts.baseKept = counts.baseKept + 1
	if counts.baseKept % R.CHECK_EVERY == 0 then
		local fresh = ReadBaseThreat(gameState)
		counts.baseChecked = counts.baseChecked + 1
		local was, now = R.BaseDiff(kept.value, fresh)
		if was ~= nil then
			counts.baseDiffers = counts.baseDiffers + 1
			kept.value = fresh
			R.Differs("base", was, now)
		end
	end
	return kept.value
end
-- Lane of a base threat: most enemy heroes last seen (8s) within 2200 of that lane's high-ground
-- spot (getHighGroundWaitPoint: in front of the T3 / barracks). Kept 20s when they drop out of sight, so a Dire push
-- that steps into fog does not hand the base to the first lane in the list (top); creep-only
-- threats fall back to the getMostThreatenedLane() lane.
local baseLaneMem = { lane = nil, t = -999 }
local function BaseThreatLane(team, fallback)
	local best, bestN = nil, 0
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local loc = getHighGroundWaitPoint(team, lane)
		if loc ~= nil then
			local heroCount = countRecentlySeenEnemies(loc, 2200, 8)
			if heroCount > bestN then
				best, bestN = lane, heroCount
			end
		end
	end
	if best ~= nil then
		baseLaneMem = { lane = best, t = DotaTime() }
		return best, "seen"
	end
	if baseLaneMem.lane ~= nil and DotaTime() - baseLaneMem.t <= 20 then
		return baseLaneMem.lane, "remembered"
	end
	return fallback, "fallback"
end
local laneNames = { [Lane.Top] = "top", [Lane.Mid] = "mid", [Lane.Bot] = "bot" }
-- Base siege: 3+ enemy heroes seen (last 5s) within 1800 of one of our T3s, barracks, T4s or the
-- Ancient. Kept for 10s after the last sighting, since vision on them flickers (game 037, t=1567-1572:
-- hg=5, then Hoodwink TP'd out to farm). Shared in Fu.Utils.GameStates.baseSiege, read by farm and
-- by the TP rules in ability_item_usage_generic.
local BASE_SIEGE_HEROES = 3
local BASE_SIEGE_HOLD = 10
local function BaseSiegeBuildings(team)
	local list = {}
	for _, entry in ipairs({
		{ GetTower(team, Tower.Top3), Lane.Top },
		{ GetTower(team, Tower.Mid3), Lane.Mid },
		{ GetTower(team, Tower.Bot3), Lane.Bot },
		{ GetBarracks(team, Barracks.TopMelee), Lane.Top },
		{ GetBarracks(team, Barracks.TopRanged), Lane.Top },
		{ GetBarracks(team, Barracks.MidMelee), Lane.Mid },
		{ GetBarracks(team, Barracks.MidRanged), Lane.Mid },
		{ GetBarracks(team, Barracks.BotMelee), Lane.Bot },
		{ GetBarracks(team, Barracks.BotRanged), Lane.Bot },
		{ GetTower(team, Tower.Base1), nil },
		{ GetTower(team, Tower.Base2), nil },
		{ GetAncient(team), nil },
	}) do
		if isAliveBuilding(entry[1]) then
			list[#list + 1] = entry
		end
	end
	return list
end
-- #405 (game 138, 68:54): Radiant's heroes died in Dire's base (t=4109-4131) and the kept siege (n=3) still held Dire's
-- dead4 window TPs (`[SHy-TP] tp-hold why=base-siege reason=window-tp:tower_bot` t=4135-4146, one enemy alive). The
-- record was only overwritten at 3+ and never cleared. Every check now recounts a kept siege and clears it when fewer
-- than BASE_SIEGE_HEROES enemy heroes are alive (IsHeroAlive, no vision needed: an enemy team with 3+ dead, an
-- advantage window, never holds it) or when every alive one was last seen away from it, however long ago (they left).
-- An alive hero out of sight there keeps the record, and each reader's own age limit (siege.at) ends it as before.
-- Line, once per clear: [SHy-DEFEND] base-siege-clear why=dead|left alive= near= was= age=.
local function AliveEnemyHeroes()
	local alive = 0
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			alive = alive + 1
		end
	end
	return alive
end
local function BaseSiegeRecount(states, now)
	local siege = states.baseSiege
	local alive = AliveEnemyHeroes()
	local near = countRecentlySeenEnemies(siege.loc, 1800, math.huge)
	local why = (alive < BASE_SIEGE_HEROES and "dead") or (near == 0 and "left") or nil
	if why == nil then
		siege.alive = alive
		return
	end
	states.baseSiege = nil
	-- Every clear prints (once per siege): age= says how long the record had been held.
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s base-siege-clear why=%s alive=%d near=%d was=%d age=%.0f lane=%s",
			now,
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			why,
			alive,
			near,
			siege.n or 0,
			now - siege.at,
			laneNames[siege.lane] or "base"
		)
	)
end
-- The sieged building (#294, game 101 18:24-18:30 and 35:08-35:27, game 232 t=2157-2180): the most enemy heroes seen in
-- the last 5s within 1800, and on a tie the building nearest to them (the smallest summed distance). The first building
-- in the list used to win a tie, so a group at our tier-4 towers, within 1800 of the top or bottom T3 as well, read
-- as a siege of that T3: game 232 t=2164, Windranger and Techies grouped on mid read `group-up-skip why=assigned-other
-- lane=top assigned=mid`, then `lane=bot` 11s later, and their mid defend fell from 0.70 to 0.30 under retreat.
-- Returns the count, the entry ({ building, lane }) and how many buildings shared that count, then the count and the
-- entry of the kept building (keptLoc: the spot of the siege we had; nil when none, or when that building fell).
local BASE_SIEGE_RADIUS = 1800
local function BaseSiegePick(buildings, keptLoc)
	local spots = {}
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			if info ~= nil and info[1] ~= nil and info[1].time_since_seen <= 5 then
				spots[#spots + 1] = info[1].location
			end
		end
	end
	local best, bestSum, bestEntry, tied = 0, math.huge, nil, 0
	local kept, keptEntry = nil, nil
	for _, entry in ipairs(buildings) do
		local loc = entry[1]:GetLocation()
		local n, sum = 0, 0
		for _, spot in ipairs(spots) do
			local d = getLocationToLocationDistance(spot, loc)
			if d <= BASE_SIEGE_RADIUS then
				n, sum = n + 1, sum + d
			end
		end
		if keptLoc ~= nil and getLocationToLocationDistance(keptLoc, loc) < 50 then
			kept, keptEntry = n, entry
		end
		if n > 0 and n == best then
			tied = tied + 1
		end
		if n > best or (n > 0 and n == best and sum < bestSum) then
			if n > best then
				tied = 1
			end
			best, bestSum, bestEntry = n, sum, entry
		end
	end
	return best, bestEntry, tied, kept, keptEntry
end
-- [SHy-DEFEND] base-siege-pick lane=<top|mid|bot|base> n= tied=<buildings with that count> at= was=<last printed lane>
-- changes=<building changes since the last line>: when the sieged building changes (a new siege included), at most
-- once per 2s per team; a change inside the 2s is printed with the next line (changes= above 1).
local BASE_SIEGE_PICK_LOG_GAP = 2
local function BaseSiegePickLog(states, now, n, entry, tied)
	local loc = entry[1]:GetLocation()
	local key = string.format("%.0f,%.0f", loc.x, loc.y)
	if states.baseSiegePickKey ~= key then
		states.baseSiegePickKey = key
		states.baseSiegePickChanges = (states.baseSiegePickChanges or 0) + 1
	end
	if (states.baseSiegePickChanges or 0) == 0 or now < (states.baseSiegePickLogAt or -999) then
		return
	end
	local lane = laneNames[entry[2]] or "base"
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s base-siege-pick lane=%s n=%d tied=%d at=%s was=%s changes=%d",
			now,
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			lane,
			n,
			tied,
			key,
			states.baseSiegePickLane or "-",
			states.baseSiegePickChanges
		)
	)
	states.baseSiegePickLane, states.baseSiegePickChanges = lane, 0
	states.baseSiegePickLogAt = now + BASE_SIEGE_PICK_LOG_GAP
end
function Defend.GetBaseSiege()
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	local states = Fu.Utils.GameStates
	local now = DotaTime()
	if now - (states.baseSiegeCheckAt or -99) >= 0.5 then
		states.baseSiegeCheckAt = now
		local held = states.baseSiege
		local keptLoc = held ~= nil and now - held.at <= BASE_SIEGE_HOLD and held.loc or nil
		local best, bestEntry, tied, kept, keptEntry = BaseSiegePick(BaseSiegeBuildings(GetTeam()), keptLoc)
		if best >= BASE_SIEGE_HEROES and bestEntry ~= nil then
			-- The building we had stays until another one has been the pick for a while (DefendLaneRules.SiegeKeep).
			-- [SHy-DEFEND] base-siege-keep lane=<kept> over=<the pick> n=<heroes at the pick> kept=<heroes at the kept one>:
			-- once each time another building becomes the pick. (The rules' own local is further down in this file.)
			local laneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
			local since = states.baseSiegeOtherSince
			local keep, otherSince = laneRules.SiegeKeep(now, kept, keptEntry == bestEntry, since)
			states.baseSiegeOtherSince = otherSince
			if keep and since == nil and otherSince ~= nil then
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s base-siege-keep lane=%s over=%s n=%d kept=%d",
						now,
						GetTeam() == TEAM_RADIANT and "radiant" or "dire",
						laneNames[keptEntry[2]] or "base",
						laneNames[bestEntry[2]] or "base",
						best,
						kept
					)
				)
			end
			if keep then
				bestEntry = keptEntry
			end
			BaseSiegePickLog(states, now, best, bestEntry, tied)
			states.baseSiege = {
				n = best,
				loc = bestEntry[1]:GetLocation(),
				lane = bestEntry[2],
				at = now,
				alive = AliveEnemyHeroes(),
			}
		else
			-- No siege count this check: the next one prints as new (base-siege-pick).
			states.baseSiegePickKey = nil
			if states.baseSiege ~= nil then
				BaseSiegeRecount(states, now)
			end
		end
	end
	local siege = states.baseSiege
	if siege ~= nil and now - siege.at <= BASE_SIEGE_HOLD then
		return siege
	end
	return nil
end
-- The defend lane rules for GroupUpPoint / SiegeGroupUp: the module-wide DefendLaneRules local is declared further
-- down, after these functions (same module, require returns the loaded one).
local HoldRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
-- Where heroes gather before taking on a siege: at the standing T4s, just behind them (DefendLaneRules.T4HoldPoint,
-- #294 game 122 49:04-50:20: the old point, 900 from our Ancient toward the fountain, was ~350 from the fountain, and
-- Lone Druid and Keeper of the Light waited there while the T4s fell). With both T4s down: the old point.
-- siegeLane (optional): the sieged lane; while its T3 stands the point is just behind that T3 on our high ground
-- (DefendLaneRules.T3HoldPoint, #294 live game 213 39:31: the bots waited at the T4s while the top T3 was hit).
-- Returns the point and "t3" | "t4" | "fountain".
local function GroupUpPoint(team, siegeLane)
	local ancient = GetAncient(team)
	if ancient == nil then
		return nil
	end
	local ancientLoc = ancient:GetLocation()
	local t3Id = siegeLane ~= nil
			and ({ [Lane.Top] = Tower.Top3, [Lane.Mid] = Tower.Mid3, [Lane.Bot] = Tower.Bot3 })[siegeLane]
		or nil
	local t3 = t3Id ~= nil and GetTower(team, t3Id) or nil
	if isAliveBuilding(t3) then
		local t3Loc = t3:GetLocation()
		local hx, hy = HoldRules.T3HoldPoint({ x = t3Loc.x, y = t3Loc.y }, { x = ancientLoc.x, y = ancientLoc.y })
		if hx ~= nil then
			return Vector(hx, hy, ancientLoc.z), "t3"
		end
	end
	local t4s = {}
	for _, tower in ipairs({ GetTower(team, Tower.Base1), GetTower(team, Tower.Base2) }) do
		if isAliveBuilding(tower) then
			local loc = tower:GetLocation()
			t4s[#t4s + 1] = { x = loc.x, y = loc.y }
		end
	end
	local x, y = HoldRules.T4HoldPoint(t4s, { x = ancientLoc.x, y = ancientLoc.y })
	if x ~= nil then
		return Vector(x, y, ancientLoc.z), "t4"
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(ancientLoc, 900), "fountain"
end
-- Game 037, 24:09-27:28 (15-2): heroes went into the siege one at a time, by TP, by walking from
-- the fountain after respawn, and from the jungle. A bot away from the siege (over 1800 from it, or at the group point:
-- HoldRules.AtSiege)
-- waits at the group point until 3 allies are with him (him included, within 1600 of him or of the
-- point), or 2 allies are already at the siege or teleporting to it.
local function SiegeGroupUp(bot, siege)
	local point, spot = GroupUpPoint(GetTeam(), siege.lane)
	if
		point == nil
		or HoldRules.AtSiege(GetUnitToLocationDistance(bot, siege.loc), GetUnitToLocationDistance(bot, point))
	then
		return nil
	end
	local grouped, engaged = 1, 0
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally ~= bot and ally:IsAlive() and not ally:IsIllusion() then
			if GetUnitToUnitDistance(ally, bot) <= 1600 or GetUnitToLocationDistance(ally, point) <= 1600 then
				grouped = grouped + 1
			elseif GetUnitToLocationDistance(ally, siege.loc) <= 1800 then
				engaged = engaged + 1
			end
		end
	end
	for _, playerId in ipairs(Fu.Utils.GetAllyIdsInTpToLocation(siege.loc, 2500)) do
		if playerId ~= bot:GetPlayerID() then
			engaged = engaged + 1
		end
	end
	if grouped >= 3 or engaged >= 2 then
		return nil
	end
	return { point = point, grouped = grouped, engaged = engaged, spot = spot }
end
local GROUP_UP_DESIRE = 0.7
function getClosestPosition(positions, location)
	local closestPosition = nil
	local closestDistance = math.huge
	do
		local i = 1
		while i <= 5 do
			local member = GetTeamMember(i)
			if Fu.IsValidHero(member) then
				local position = Fu.GetPosition(member)
				do
					local j = 1
					while j <= #positions do
						-- Was positions[j + 1]: skipped the first position in the list (pos 4 in { 4, 5, 3 }).
						if position == positions[j] then
							local distance = GetUnitToLocationDistance(member, location)
							if distance < closestDistance then
								closestDistance = distance
								closestPosition = position
							end
						end
						j = j + 1
					end
				end
			end
			i = i + 1
		end
	end
	return closestPosition or positions[1]
end
function Defend.GetFurthestBuildingOnLane(lane)
	local cacheKey = CacheKeys.FURTHEST_BUILDING + ourTeam * 10 + (lane or 0)
	local cached = Fu.Utils.GetCachedVars(cacheKey, 1)
	if cached ~= nil then
		return cached
	end
	local result = Defend.GetFurthestBuildingOnLaneHelper(lane)
	Fu.Utils.SetCachedVars(cacheKey, result)
	return result
end
function Defend.GetFurthestBuildingOnLaneHelper(lane)
	local team = ourTeam
	local building
	local function remapHealth(unit, fromMin, fromMax, toMin, toMax)
		local healthRatio = unit:GetHealth() / unit:GetMaxHealth()
		return RemapValClamped(healthRatio, fromMin, fromMax, toMin, toMax)
	end
	if lane == Lane.Top then
		building = GetTower(team, Tower.Top1)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 0.5, 1), 1 }
		end
		building = GetTower(team, Tower.Top2)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1, 2), 2 }
		end
		building = GetTower(team, Tower.Top3)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1.5, 2), 3 }
		end
		building = GetBarracks(team, Barracks.TopMelee)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetBarracks(team, Barracks.TopRanged)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetTower(team, Tower.Base1)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetTower(team, Tower.Base2)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetAncient(team)
		if isAliveBuilding(building) then
			return { building, 3, 5 }
		end
	elseif lane == Lane.Mid then
		building = GetTower(team, Tower.Mid1)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 0.5, 1), 1 }
		end
		building = GetTower(team, Tower.Mid2)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1, 2), 2 }
		end
		building = GetTower(team, Tower.Mid3)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1.5, 2), 3 }
		end
		building = GetBarracks(team, Barracks.MidMelee)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetBarracks(team, Barracks.MidRanged)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetTower(team, Tower.Base1)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetTower(team, Tower.Base2)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetAncient(team)
		if isAliveBuilding(building) then
			return { building, 3, 5 }
		end
	else
		building = GetTower(team, Tower.Bot1)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 0.5, 1), 1 }
		end
		building = GetTower(team, Tower.Bot2)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1, 2), 2 }
		end
		building = GetTower(team, Tower.Bot3)
		if isAliveBuilding(building) then
			return { building, remapHealth(building, 0.25, 1, 1.5, 2), 3 }
		end
		building = GetBarracks(team, Barracks.BotMelee)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetBarracks(team, Barracks.BotRanged)
		if isAliveBuilding(building) then
			return { building, 2.5, 3 }
		end
		building = GetTower(team, Tower.Base1)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetTower(team, Tower.Base2)
		if isAliveBuilding(building) then
			return { building, 2.5, 4 }
		end
		building = GetAncient(team)
		if isAliveBuilding(building) then
			return { building, 3, 5 }
		end
	end
	return { nil, 1, 0 }
end
function noOtherTravelBootsDefender(bot)
	local unitLists = getUnitLists()
	for _, member in ipairs(unitLists.teamMembers) do
		if bot ~= member and Fu.IsValidHero(member) and member.travel_boots_defender == true then
			return false
		end
	end
	return true
end
-- Where each lane's T3 stands, remembered after it falls (#53: the rim the bots hold once the T3 is down, game 068
-- 52:30). Read while the T3 is alive (the defend reads call this from the start of the game).
local tier3Spots = {}
local tier3TowerIds = { [Lane.Top] = Tower.Top3, [Lane.Mid] = Tower.Mid3, [Lane.Bot] = Tower.Bot3 }
local function Tier3Spot(team, lane)
	tier3Spots[team] = tier3Spots[team] or {}
	-- All three lanes on every read, so a lane is known before its own defence first asks.
	for spotLane, id in pairs(tier3TowerIds) do
		local tower = GetTower(team, id)
		if isAliveBuilding(tower) then
			tier3Spots[team][spotLane] = tower:GetLocation()
		end
	end
	return tier3Spots[team][lane]
end
local laneBarracksIds = {
	[Lane.Top] = { Barracks.TopMelee, Barracks.TopRanged },
	[Lane.Mid] = { Barracks.MidMelee, Barracks.MidRanged },
	[Lane.Bot] = { Barracks.BotMelee, Barracks.BotRanged },
}
-- The high-ground wait point (the rim): 250 behind the lane's T3 toward our Ancient; after the T3 falls, where it stood.
-- It used to move to a barracks, and with both barracks down to our lane front + 600, which can be mid-map (#53).
-- A barracks only when the T3 was never seen.
function getHighGroundWaitPoint(team, lane)
	local ancient = GetAncient(team)
	local anchorLocation = Tier3Spot(team, lane)
	if anchorLocation == nil then
		for _, id in ipairs(laneBarracksIds[lane] or {}) do
			local barracks = GetBarracks(team, id)
			if anchorLocation == nil and isAliveBuilding(barracks) then
				anchorLocation = barracks:GetLocation()
			end
		end
	end
	if anchorLocation ~= nil and ancient ~= nil then
		local ancientLocation = ancient:GetLocation()
		local direction = Vector(ancientLocation.x - anchorLocation.x, ancientLocation.y - anchorLocation.y, 0)
		local length = math.max(1, math.sqrt(direction.x * direction.x + direction.y * direction.y))
		return Vector(anchorLocation.x + direction.x / length * 250, anchorLocation.y + direction.y / length * 250, 0)
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(GetLaneFrontLocation(team, lane, 0), 600)
end
local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
-- #388: the defend forecast (pre-defend the next pushed tower, the base-race trade, the defender value).
local DefendForecast = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
-- #388: the print for a base-assign line; it adds pick= value= eta=, how this second's new bots for that rim were
-- picked: "clear" when a wave clearer went instead of the nearest bot (value= its spell, eta= its arrival), "nearest"
-- otherwise, "kept" when nobody new was picked. AssignRims sets .pick on each bot entry it picks.
local function BasePickPrint(assign, bots, names, lane)
	return function(line)
		local pick, values, etas = "kept", {}, {}
		for _, b in ipairs(bots) do
			local entry = b.pick
			if entry ~= nil and assign[b.id] == lane then
				if pick ~= "clear" then
					pick = entry.pick
				end
				if entry.pick ~= "nearest" then
					values[#values + 1] = (names[b.id] or tostring(b.id)) .. ":" .. tostring(entry.spell)
				end
				etas[#etas + 1] = string.format("%.0f", entry.eta or -1)
			end
		end
		print(
			string.format(
				"%s pick=%s value=%s eta=%s",
				line,
				pick,
				#values > 0 and table.concat(values, ",") or "-",
				#etas > 0 and table.concat(etas, ",") or "-"
			)
		)
	end
end
-- #53: every enemy creep with its lane (DefendLaneRules.CreepLane: "base" by our Ancient, else the lane whose path is
-- nearest), read once a second for the team. Game 068, 41:40: with mid and bottom both down to the T4s, the old count
-- (creeps within 1600 of each enemy lane front) counted the same creeps for both lanes.
local creepLaneCache = { at = -99, list = {} }
local creepLaneIds = { Lane.Top, Lane.Mid, Lane.Bot }
local function EnemyCreepLanes()
	local now = DotaTime()
	if now - creepLaneCache.at < 1 then
		return creepLaneCache.list
	end
	local ancient = GetAncient(ourTeam)
	local list = {}
	-- The high-ground zone (DefendLaneRules.HgZone, #294 maintainer 2026-12-19): our Ancient and the T3 spots, standing
	-- or fallen. Each creep is tagged with its zonePlace (DefendLaneRules.HgZonePlace) and inZone (inside the T3 line or
	-- in front of a T3).
	local spots = {}
	Tier3Spot(ourTeam, Lane.Top)
	for _, lane in ipairs(creepLaneIds) do
		local spot = (tier3Spots[ourTeam] or {})[lane]
		if spot ~= nil then
			spots[#spots + 1] = spot
		end
	end
	local zone = ancient ~= nil and DefendLaneRules.HgZone(ancient:GetLocation(), spots) or nil
	-- origin: the lane a base creep came up (its last lane outside the base, else its nearest lane path), for the base
	-- rim's mode lane (DefendLaneRules.BaseRimLane, #294 live game on 1c4f294, 56:00).
	local origin = creepLaneCache.origin or setmetatable({}, { __mode = "k" })
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if Fu.IsValid(unit) then
			local location = unit:GetLocation()
			local distances = {}
			for _, lane in ipairs(creepLaneIds) do
				local along = GetAmountAlongLane(lane, location)
				distances[lane] = along ~= nil and along.distance or nil
			end
			local ancientDist = ancient ~= nil and GetUnitToUnitDistance(unit, ancient) or nil
			local lane = DefendLaneRules.CreepLane(distances, creepLaneIds, ancientDist)
			if lane ~= "base" then
				origin[unit] = lane
			end
			list[#list + 1] = {
				unit = unit,
				lane = lane,
				origin = lane == "base" and (origin[unit] or DefendLaneRules.CreepLane(distances, creepLaneIds, nil))
					or lane,
				zonePlace = DefendLaneRules.HgZonePlace(zone, location),
				-- A lane creep, not a summon (DefendLaneRules.IsLaneCreepName; the rim's wave, #294 live game 213).
				laneCreep = DefendLaneRules.IsLaneCreepName(unit:GetUnitName()),
			}
			list[#list].inZone = list[#list].zonePlace == "inside" or list[#list].zonePlace == "front"
		end
	end
	creepLaneCache = { at = now, list = list, origin = origin, zone = zone }
	return list
end
-- The lane's furthest building and its tier. Read again when the cached one (1s) has died, so a lane whose building
-- just fell doesn't read tier 0 (game 068 t=2457: bottom read tier 0 and lost the lane pick to mid).
local function LaneBuildingEntry(lane)
	local entry = Defend.GetFurthestBuildingOnLane(lane)
	local building = entry ~= nil and entry[1] or nil
	if building ~= nil and not building:IsAlive() then
		entry = Defend.GetFurthestBuildingOnLaneHelper(lane)
		building = entry[1]
	end
	if building == nil or not building:IsAlive() then
		return nil, 0
	end
	return building, entry[3] or 0
end
-- HP ratio and tier of the lane's furthest building.
local function LaneBuilding(lane)
	local building, tier = LaneBuildingEntry(lane)
	if building == nil then
		return 1, 0
	end
	return building:GetHealth() / math.max(1, building:GetMaxHealth()), tier
end
-- Enemy creeps that threaten a lane: its own creeps within reach of its furthest building
-- (DefendLaneRules.ThreatRadius: 1600 for a T1 / T2, 2600 from a T3 on), and the base creeps once the lane is down to
-- the T4s. Each creep counts for one lane. Returns the count, the building's location (else the enemy lane front)
-- and the tier. Once a second per lane for the team.
local laneThreatCache = {}
local function LaneThreat(lane)
	local now = DotaTime()
	local cached = laneThreatCache[lane]
	if cached ~= nil and now - cached.at < 1 then
		return cached.creeps, cached.anchor, cached.tier
	end
	local building, tier = LaneBuildingEntry(lane)
	local anchor = building ~= nil and building:GetLocation() or nil
	local creeps = 0
	for _, entry in ipairs(EnemyCreepLanes()) do
		if Fu.IsValid(entry.unit) then
			local anchorDist = anchor ~= nil and GetUnitToLocationDistance(entry.unit, anchor) or nil
			if DefendLaneRules.CountsForLane(entry.lane, lane, tier, anchorDist) then
				creeps = creeps + 1
			end
		end
	end
	anchor = anchor or GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
	laneThreatCache[lane] = { at = now, creeps = creeps, anchor = anchor, tier = tier }
	return creeps, anchor, tier
end
-- #53 (maintainer 2026-11-22): the base defence splits over the threatened rims. A rim is a lane whose T2 is down
-- (its T3, or where the T3 stood) or "base" (the T4s / the Ancient, its creeps within BASE_RADIUS). Each threatened rim
-- (DefendLaneRules.RimThreat: a wave at it, a wave walking up with our creeps pushed, enemy heroes there, the Ancient
-- losing HP, the next wave due soon with our creeps losing it: "early", game 069) gets the nearest bots it needs (RimNeed); a bot keeps its rim until that wave is gone, and a bot no rim
-- needs leaves the defence (AssignRims). Once a second for the team. Log: [SHy-DEFEND] base-assign on change.
-- A lane down to its T3 or deeper (T2 down): part of the base / high-ground defence.
local function IsBaseLane(lane)
	local _, tier = LaneBuildingEntry(lane)
	return tier >= 3
end
local function UnitLaneOf(unit, ancient)
	local location = unit:GetLocation()
	local distances = {}
	for _, lane in ipairs(creepLaneIds) do
		local along = GetAmountAlongLane(lane, location)
		distances[lane] = along ~= nil and along.distance or nil
	end
	return DefendLaneRules.CreepLane(
		distances,
		creepLaneIds,
		ancient ~= nil and GetUnitToUnitDistance(unit, ancient) or nil
	)
end
local function IsBigCreep(unit)
	local name = unit:GetUnitName() or ""
	return stringIncludes(name, "siege") or stringIncludes(name, "upgraded_mega")
end
-- #400: base defence in a kill window (DefendLaneRules.BaseAssignSkip / WindowBaseFloor). The window: enemy heroes
-- dead now (IsHeroAlive), read once per game time for the team.
local basePushWindow = {
	at = -999,
	dead = 0,
	open = false,
	pushModes = {
		[BotMode.PushTowerTop] = true,
		[BotMode.PushTowerMid] = true,
		[BotMode.PushTowerBot] = true,
	},
}
function basePushWindow.Read()
	local now = DotaTime()
	if basePushWindow.at ~= now then
		local dead = 0
		for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
			if not IsHeroAlive(pid) then
				dead = dead + 1
			end
		end
		basePushWindow.at, basePushWindow.dead = now, dead
		basePushWindow.open = DefendLaneRules.PushWindowOpen(dead)
	end
	return basePushWindow
end
-- A bot left out of the base assignment (DefendLaneRules.BaseAssignSkip: roshan (mode, commit, or a Roshan step-out
-- stamp), fight, far; its latch is kept on the bot). Line on change, per bot: [SHy-DEFEND] base-assign-skip
-- why=far|roshan|fight eta= waveEta= rim= wave= dead= heroes= (enemy heroes within BASE_SKIP_FIGHT_RADIUS of the bot).
function basePushWindow.Skip(member, rimList)
	local window = basePushWindow.Read()
	local mode = member:GetActiveMode()
	local pushing = basePushWindow.pushModes[mode] == true
	local rims = {}
	for _, rim in ipairs(rimList) do
		rims[#rims + 1] = {
			lane = rim.lane,
			why = rim.why,
			waveEta = rim.waveEta,
			dist = GetUnitToLocationDistance(member, rim.loc),
			tpWalk = rim.tpWalk,
			wave = rim.enemyNear,
		}
	end
	local now = DotaTime()
	local ourAncient, theirAncient = GetAncient(ourTeam), GetAncient(GetOpposingTeam())
	local tp = Fu.Utils.GetItemFromFullInventory(member, "item_tpscroll")
	local heroesNear = #Fu.GetLastSeenEnemiesNearLoc(member:GetLocation(), DefendLaneRules.BASE_SKIP_FIGHT_RADIUS)
	local skip, why, rimLane, eta, threat, latch = DefendLaneRules.BaseAssignSkip({
		window = window.open,
		pushing = pushing,
		speed = member:GetCurrentMovementSpeed(),
		tpReady = Fu.CanCastAbility(tp),
		-- A hurt hitter stepping out of the take and back (#416 _roshRotateUntil, #87 _roshStepOutUntil) is still in it for
		-- 5 s after its stamp; the fields are read directly, no require of either PR.
		roshan = mode == BotMode.Roshan
			or (member._roshCommitUntil ~= nil and now < member._roshCommitUntil)
			or (member._roshRotateUntil or -1) + 5 > now
			or (member._roshStepOutUntil or -1) + 5 > now,
		-- 2026-12-28 (Q18 / Q25, game 279 t=2224): a Tormentor bot whose take ends before the rims' waves take a building
		-- stays on it (why=objective; [SHy-DEFEND] objective-hold).
		objectiveHold = DefendForecast.ObjectiveHoldRims(member, rimList),
		retreating = mode == BotMode.Retreat,
		enemyHalf = ourAncient ~= nil
			and theirAncient ~= nil
			and GetUnitToUnitDistance(member, theirAncient) < GetUnitToUnitDistance(member, ourAncient),
		heroesNear = heroesNear,
		rims = rims,
		latch = member._baseSkipLatch,
		now = now,
	})
	member._baseSkipLatch = latch
	local key = skip and (tostring(why) .. "|" .. tostring(rimLane)) or nil
	if key ~= nil and key ~= member._basePushSkip then
		local wave = 0
		for _, rim in ipairs(rims) do
			if rim.lane == rimLane then
				wave = rim.wave or 0
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-assign-skip why=%s eta=%.0f waveEta=%.0f rim=%s wave=%d dead=%d heroes=%d",
				now,
				(string.gsub(member:GetUnitName(), "npc_dota_hero_", "")),
				tostring(why),
				eta or -1,
				threat or -1,
				tostring(laneNames[rimLane] or rimLane),
				wave,
				window.dead,
				heroesNear
			)
		)
	end
	member._basePushSkip = key
	return skip
end
-- An assigned bot's rim floor in a kill window (DefendLaneRules.WindowBaseFloor): above the advantage push. Line on
-- change, per bot: [SHy-PUSH] advantage-push-skip why=base-assigned rim= wave= floor= dead=.
-- #87's small-threat keep (game 138, 74:02): one enemy hero on our high ground in a long dead3 window is answered by
-- one sent hero (Push.SmallThreatSent); every other bot keeps the window's push, so it gets no rim floor and no kill-push
-- hold here. push.lua is read lazily (it is loaded by then; a load-time require could loop) and only when it has the
-- functions, so a build without #87 behaves as before. Line on change, per bot:
-- [SHy-PUSH] advantage-push-free why=small-threat rim=
function basePushWindow.SmallThreatFree(bot)
	if basePushWindow.push == nil then
		local ok, push = pcall(require, GetScriptDirectory() .. "/lib/systems/push")
		basePushWindow.push = (ok and type(push) == "table") and push or false
	end
	local push = basePushWindow.push
	if not push or push.SmallThreatKept == nil or push.SmallThreatSent == nil then
		return false
	end
	return push.SmallThreatKept(bot:GetTeam()) and not push.SmallThreatSent(bot)
end
function basePushWindow.Floor(bot, rimLane, rim, floor)
	if basePushWindow.SmallThreatFree(bot) then
		if bot._basePushFree ~= rimLane then
			bot._basePushFree = rimLane
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s advantage-push-free why=small-threat rim=%s",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(laneNames[rimLane] or rimLane)
				)
			)
		end
		bot._basePushFloor = nil
		return floor
	end
	bot._basePushFree = nil
	-- The hold the push's kill floor reads, in or out of a window (Push.KillPushRimHeld, #400).
	bot._baseRimHoldAt, bot._baseRimHoldLane, bot._baseRimHoldWave = DotaTime(), rimLane, rim.enemyNear or 0
	local window = basePushWindow.Read()
	if not window.open then
		bot._basePushFloor = nil
		return floor
	end
	local tp = Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll")
	local eta = DefendLaneRules.DefenderEta(
		GetUnitToLocationDistance(bot, rim.loc),
		bot:GetCurrentMovementSpeed(),
		Fu.CanCastAbility(tp),
		rim.tpWalk
	)
	local threat = rim.why == "early" and (rim.waveEta or 0) or 0
	local raised, up = DefendLaneRules.WindowBaseFloor(floor, true, eta, threat)
	local key = up and tostring(rimLane) or nil
	if key ~= nil and key ~= bot._basePushFloor then
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s advantage-push-skip why=base-assigned rim=%s wave=%d floor=%.2f was=%.2f eta=%.0f dead=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[rimLane] or rimLane),
				rim.enemyNear or 0,
				raised,
				floor,
				eta,
				window.dead
			)
		)
	end
	bot._basePushFloor = key
	return raised
end
-- Enemy creeps this close to their lane front are its wave (map-scale choice: one lane wave's spread).
local WAVE_FRONT_RADIUS = 1200
local baseAssign = { at = -999, active = false, assign = {}, rims = {}, logKey = {} }
-- The base-assign line's tail (#294): free= the bots no rim kept from the last second, pool= the bots a rim 3+ enemy
-- heroes walk to sends together (DefendLaneRules.PoolGroupRims). kept=<hero>:<rim>:<secs> the bots StickyRims kept on
-- this rim and how long they have had it, split=<rim>:<hero>,... one defender per needy rim when two or more rims each
-- have one, heroEta= the seconds the nearest enemy hero on the way needs to reach this rim (RimHeroesOnWay); each only
-- when there is something to show (#294, live game on 7132d75, 57:27).
local function BaseAssignExtra(free, pool, names, rim, info)
	local lane = rim.lane
	local text = string.format(" free=%d", free or 0)
	if pool ~= nil and #pool > 0 then
		local who = {}
		for _, id in ipairs(pool) do
			who[#who + 1] = names[id] or tostring(id)
		end
		table.sort(who)
		text = text .. " pool=" .. table.concat(who, ",")
	end
	local kept, split = {}, {}
	for id, k in pairs(info ~= nil and info.kept or {}) do
		if k.lane == lane then
			kept[#kept + 1] =
				string.format("%s:%s:%.0f", names[id] or tostring(id), laneNames[k.lane] or k.lane, k.secs)
		end
	end
	for _, s in ipairs(info ~= nil and info.split or {}) do
		split[#split + 1] = string.format("%s:%s", laneNames[s.lane] or s.lane, names[s.id] or tostring(s.id))
	end
	if #kept > 0 then
		table.sort(kept)
		text = text .. " kept=" .. table.concat(kept, ",")
	end
	if #split > 0 then
		text = text .. " split=" .. table.concat(split, ",")
	end
	if rim.heroEta ~= nil then
		text = text .. string.format(" heroEta=%.0f", rim.heroEta)
	end
	if info ~= nil and info.gather == lane then
		if info.gatherHeld ~= nil then
			text = text .. string.format(" gather=held left=%.0f", info.gatherHeld)
		else
			text = text .. " gather=on"
		end
		text = text .. string.format(" heroes=%d ours=%d", rim.heroesOnWay or 0, rim.alliedNear or 0)
	end
	-- #294 (live game on 38657b6): a creep-only rim needs one defender, one more per three big creeps (big=, at most 3;
	-- maintainer 2026-12-23); pusherKept= the pushing bots no rim took.
	if rim.creepOnly then
		text = text
			.. string.format(" creepOnly=on big=%d pusherKept=%d", rim.big or 0, info ~= nil and info.pusherKept or 0)
		-- #294 (game 136): a hero rim short of its need with no gather; this creep-only rim needs nobody meanwhile.
		if info ~= nil and info.heroShort ~= nil then
			text = text .. " heroShort=on heroLane=" .. tostring(laneNames[info.heroShort] or info.heroShort)
		end
	end
	return text
end
local function BaseAssignment()
	local now = DotaTime()
	if now - baseAssign.at < 1 then
		return baseAssign
	end
	local logKey = baseAssign.logKey or {}
	local lastThreat = baseAssign.lastThreat or {}
	local heldHero = baseAssign.heldHero
	-- Each bot's rim and since when (DefendLaneRules.RimMoves / StickyRims, #294 live game on 7132d75, 57:27).
	local since = baseAssign.since or {}
	-- #294 (live game on 38657b6, 50:00-52:10): the last gather (GATHER_HOLD), when each bot was last seen pushing
	-- (PUSHER_LATCH) and the base-assign-move-skip throttle; the rim-cap line's last key and pick (#405 item, game 138).
	local gatherMemo, pusherAt, skipLog, capLog =
		baseAssign.gatherMemo or {}, baseAssign.pusherAt or {}, baseAssign.skipLog or {}, baseAssign.capLog or {}
	-- Since when each rim has been idle (DefendLaneRules.RimIdle; #294, live game on b6e489d, 30:15).
	local idleSince = baseAssign.idleSince or {}
	-- The high-ground zone's last state and since when (DefendLaneRules.HgZoneMode, #294 maintainer 2026-12-19).
	local hgMemo = baseAssign.hgMemo or {}
	-- Each rim's last clear read (DefendLaneRules.RimClearRead, #294 item 50): { [lane] = { on, held, at } }.
	local clearMemo = baseAssign.clearMemo or {}
	baseAssign = {
		at = now,
		active = false,
		assign = {},
		keep = {},
		rims = {},
		logKey = logKey,
		lastThreat = lastThreat,
		heldHero = heldHero,
		since = since,
		gatherMemo = gatherMemo,
		pusherAt = pusherAt,
		skipLog = skipLog,
		capLog = capLog,
		idleSince = idleSince,
		hgMemo = hgMemo,
		clearMemo = clearMemo,
	}
	local ancient = GetAncient(ourTeam)
	if ancient == nil or not ancient:IsAlive() then
		return baseAssign
	end
	local ancientLoc = ancient:GetLocation()
	local rimList = {}
	for _, lane in ipairs(creepLaneIds) do
		if IsBaseLane(lane) then
			local rimLoc = getHighGroundWaitPoint(ourTeam, lane)
			local front = GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
			local tpLoc = Fu.GetNearbyLocationToTp(rimLoc)
			rimList[#rimList + 1] = {
				lane = lane,
				loc = rimLoc,
				enemyAtRim = 0,
				enemyNear = 0,
				alliedNear = 0,
				front = front,
				waveCreeps = 0,
				waveAllied = 0,
				waveEta = front ~= nil and DefendLaneRules.WaveEta(Fu.GetLocationToLocationDistance(front, rimLoc))
					or nil,
				tpWalk = tpLoc ~= nil and Fu.GetLocationToLocationDistance(tpLoc, rimLoc) or nil,
				-- MoveHold lets a held bot go once this T3 falls (#294 items 18 / 25, night 12-23 fix).
				t3Alive = isAliveBuilding(GetTower(ourTeam, tier3TowerIds[lane])),
			}
		end
	end
	if #rimList == 0 then
		return baseAssign
	end
	baseAssign.active = true
	local baseRim = {
		lane = "base",
		loc = Fu.AdjustLocationWithOffsetTowardsFountain(ancientLoc, 300),
		enemyAtRim = 0,
		enemyNear = 0,
		alliedNear = 0,
	}
	rimList[#rimList + 1] = baseRim
	local byLane = {}
	for _, rim in ipairs(rimList) do
		byLane[rim.lane] = rim
	end
	-- The base rim's creeps by the lane they came up (DefendLaneRules.BaseRimLane: its bots' defend mode lane).
	baseRim.laneWeight = {}
	for _, entry in ipairs(EnemyCreepLanes()) do
		local rim = byLane[entry.lane]
		if rim == baseRim and entry.origin ~= nil and Fu.IsValid(entry.unit) then
			baseRim.laneWeight[entry.origin] = (baseRim.laneWeight[entry.origin] or 0)
				+ (IsBigCreep(entry.unit) and DefendLaneRules.BASE_BIG_CREEP_WEIGHT or 1)
		end
		if rim ~= nil and Fu.IsValid(entry.unit) then
			local d = rim == baseRim and 0 or GetUnitToLocationDistance(entry.unit, rim.loc)
			if d <= DefendLaneRules.HIGH_GROUND_RADIUS then
				rim.enemyNear = rim.enemyNear + 1
				if d <= DefendLaneRules.AT_RIM then
					rim.enemyAtRim = rim.enemyAtRim + 1
				end
				if IsBigCreep(entry.unit) then
					rim.siege = true
				end
				-- #294 (maintainer, 2026-12-23): the big creeps for the creep-only need (DefendLaneRules.IsBigCreepName).
				if DefendLaneRules.IsBigCreepName(entry.unit:GetUnitName()) then
					rim.bigNear = (rim.bigNear or 0) + 1
				end
			end
			-- The next wave: this lane's enemy creeps at its enemy lane front (game 069 early start).
			if rim.front ~= nil and GetUnitToLocationDistance(entry.unit, rim.front) <= WAVE_FRONT_RADIUS then
				rim.waveCreeps = rim.waveCreeps + 1
				if DefendLaneRules.IsBigCreepName(entry.unit:GetUnitName()) then
					rim.bigWave = (rim.bigWave or 0) + 1
				end
			end
		end
	end
	-- Our lane creeps between the wave and the rim (within its wave radius, on its lane), and those meeting the next
	-- wave at the enemy lane front.
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if Fu.IsValid(unit) then
			for _, rim in ipairs(rimList) do
				if rim ~= baseRim then
					local nearRim = GetUnitToLocationDistance(unit, rim.loc) <= DefendLaneRules.HIGH_GROUND_RADIUS
					local atFront = rim.front ~= nil and GetUnitToLocationDistance(unit, rim.front) <= WAVE_FRONT_RADIUS
					if (nearRim or atFront) and UnitLaneOf(unit, ancient) == rim.lane then
						if nearRim then
							rim.alliedNear = rim.alliedNear + 1
						end
						if atFront then
							rim.waveAllied = rim.waveAllied + 1
						end
					end
				end
			end
		end
	end
	local ancientHit = AncientBeingHit(ancient)
	-- The enemy heroes' last sightings, for the heroes walking up each lane (DefendLaneRules.RimHeroesOnWay, #294).
	local enemySeen = {}
	-- The enemy-dead window cap (DefendLaneRules.WindowCapOn, #405 item "(game 138, 68:55-69:31)"): enemy heroes dead
	-- (IsHeroAlive) and how long WINDOW_CAP_DEAD of them stay dead (KillWindow.NthLongestLeft: its respawn estimate,
	-- learned from our own deaths, comes with #87; without it the time is unknown and the cap stays off).
	local enemyDead = 0
	-- A hero who respawned since his last sighting stands at his fountain, not where he died (RimSighting, #294 item
	-- 81, game 287: his death spot, ~respawn-time old, counted near every rim and turned the clears off).
	-- Ticked here too (the push desire ticks it every think, but this read may come first in the frame of a respawn,
	-- when IsHeroAlive is already true and the kill window's slot is still dead). Once a second, pcall-wrapped.
	local killWindowMod = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	if killWindowMod.Tick ~= nil then
		killWindowMod.Tick()
	end
	local respawnOf = killWindowMod.Respawn
	local enemyFountain = Fu.GetEnemyFountain()
	local respawnedSeen = 0
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if not IsHeroAlive(playerId) then
			enemyDead = enemyDead + 1
		end
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local last = info ~= nil and info[1] or nil
			if last ~= nil and last.location ~= nil then
				local respawnedAgo, deadFor = nil, nil
				if respawnOf ~= nil then
					respawnedAgo, deadFor = respawnOf(playerId)
				end
				enemySeen[#enemySeen + 1] = DefendLaneRules.RimSighting(
					last.location,
					last.time_since_seen,
					respawnedAgo,
					deadFor,
					enemyFountain
				)
				if enemySeen[#enemySeen].respawn then
					respawnedSeen = respawnedSeen + 1
				end
			end
		end
	end
	-- The high-ground zone rule (#294, maintainer 2026-12-19: "yes please try to build high ground rule"): the zone's
	-- state from the enemy heroes' sightings (DefendLaneRules.HgZoneMode: heroes / lanes / sweep, each hero state held
	-- HG_HERO_LATCH s after its last sighting), where the heroes inside stand (point: their centre), and the enemy creeps
	-- in the zone (prio: a siege / mega creep or one hitting the Ancient). Log: [SHy-DEFEND] hg-zone, once per switch.
	local zone = creepLaneCache.zone
	local hg = { creeps = 0, list = {}, botNear = {}, big = false }
	local zoneRead
	hg.mode, hg.why, zoneRead = DefendLaneRules.HgZoneRead(zone, enemySeen, hgMemo, now)
	hg.heroes, hg.near = zoneRead.heroes, zoneRead.near
	if zoneRead.point ~= nil then
		hg.point = Vector(zoneRead.point.x, zoneRead.point.y, ancientLoc.z)
	end
	for _, entry in ipairs(EnemyCreepLanes()) do
		local unit = entry.unit
		if entry.inZone and Fu.IsValid(unit) then
			local big = IsBigCreep(unit)
			hg.list[#hg.list + 1] =
				{ unit = unit, prio = big or unit:GetAttackTarget() == ancient, front = entry.zonePlace == "front" }
			hg.big = hg.big or big
		end
	end
	hg.creeps = #hg.list
	-- HgZoneRead keeps the team's state and its start in hgMemo.mode / hgMemo.at: a step down waits HG_STATE_MIN from
	-- the switch (#294 item 40, night 12-23 fix). dir= up / down / first; hg-zone-hold once per state and wanted state.
	if zoneRead.switched then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-zone mode=%s from=%s dir=%s why=%s since=%.0f heroes=%d near=%d creeps=%d",
				now,
				ourTeam == TEAM_DIRE and "dire" or "radiant",
				hg.mode,
				tostring(zoneRead.from or "-"),
				zoneRead.dir or "-",
				hg.why,
				zoneRead.since or -1,
				hg.heroes,
				hg.near,
				hg.creeps
			)
		)
	end
	if zoneRead.hold ~= nil then
		local holdKey = string.format("%.1f-%s", hgMemo.at or -1, zoneRead.hold.want)
		if hgMemo.holdLog ~= holdKey then
			hgMemo.holdLog = holdKey
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s hg-zone-hold mode=%s want=%s held=%.0f left=%.0f heroes=%d near=%d creeps=%d",
					now,
					ourTeam == TEAM_DIRE and "dire" or "radiant",
					hg.mode,
					zoneRead.hold.want,
					DefendLaneRules.HG_STATE_MIN - zoneRead.hold.left,
					zoneRead.hold.left,
					hg.heroes,
					hg.near,
					hg.creeps
				)
			)
		end
	end
	baseAssign.hg = hg
	-- The nearest zone creep's distance to a point (nil: no zone creep).
	local function NearestZoneCreep(loc)
		local best = nil
		for _, c in ipairs(hg.list) do
			local d = GetUnitToLocationDistance(c.unit, loc)
			if best == nil or d < best then
				best = d
			end
		end
		return best
	end
	for _, rim in ipairs(rimList) do
		local radius = rim == baseRim and DefendLaneRules.BASE_RADIUS or 1600
		rim.heroes = #Fu.GetLastSeenEnemiesNearLoc(rim == baseRim and ancientLoc or rim.loc, radius)
		-- heroEta: the nearest of them, in seconds; far ones do not make a group rim (#294, live 7132d75, 57:27).
		rim.heroesOnWay, rim.heroEta = 0, nil
		if rim ~= baseRim then
			rim.heroesOnWay, rim.heroEta = DefendLaneRules.RimHeroesOnWay(enemySeen, rim.front, rim.loc)
			-- The enemy heroes that may be near the rim; none: its bots clear the wave out to RIM_CLEAR_RADIUS (the
			-- high-ground step, DefendLaneRules.RimClearHeroes / RimClearRadius, #294 game 231 32:52).
			-- Off, it turns on only with a margin (RimClearRead, #294 item 50: off / on / off within 10s).
			local alive = #GetTeamPlayers(GetOpposingTeam()) - enemyDead
			local lastClear = clearMemo[rim.lane] or {}
			rim.clearHeroes = DefendLaneRules.RimClearRead(enemySeen, rim.loc, alive, lastClear.on == true)
			local clearOn = rim.clearHeroes == 0
			-- held: the read without the margin would have turned it on.
			local clearHeld = not clearOn
				and not lastClear.on
				and DefendLaneRules.RimClearHeroes(enemySeen, rim.loc, alive) == 0
			-- [SHy-DEFEND] rim-clear act=on|held|off was= lastFor= why=: on a change only, per rim (was= and lastFor= the
			-- last state and its seconds; why= fresh|recent|aged|unseen what keeps it off, DefendLaneRules.RimClearWhy).
			if clearOn ~= (lastClear.on == true) or clearHeld ~= (lastClear.held == true) then
				local act = clearOn and "on" or clearHeld and "held" or "off"
				-- age= / dist= the youngest sighting that keeps it off; respawned= the sightings moved to the fountain
				-- (RimSighting, #294 item 81).
				local offWhy, offAge, offDist = nil, nil, nil
				if not clearOn then
					offWhy, offAge, offDist = DefendLaneRules.RimClearWhy(
						enemySeen,
						rim.loc,
						alive,
						(not lastClear.on) and DefendLaneRules.CLEAR_ON_AHEAD or 0
					)
				end
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s rim-clear lane=%s act=%s was=%s heroes=%d lastFor=%.0f why=%s age=%s dist=%s respawned=%d",
						now,
						ourTeam == TEAM_DIRE and "dire" or "radiant",
						tostring(laneNames[rim.lane] or rim.lane),
						act,
						lastClear.act or "-",
						rim.clearHeroes,
						now - (lastClear.at or now),
						offWhy or "-",
						offAge ~= nil and offAge < math.huge and string.format("%.0f", offAge) or "-",
						offDist ~= nil and string.format("%.0f", offDist) or "-",
						respawnedSeen
					)
				)
				clearMemo[rim.lane] = { on = clearOn, held = clearHeld, at = now, act = act }
			end
		end
		rim.why = DefendLaneRules.RimThreat({
			heroes = rim.heroes,
			enemyAtRim = rim.enemyAtRim,
			enemyNear = rim.enemyNear,
			alliedNear = rim.alliedNear,
			ancientHit = rim == baseRim and ancientHit,
			waveEta = rim.waveEta,
			waveCreeps = rim.waveCreeps,
			waveAllied = rim.waveAllied,
		})
		rim.need = DefendLaneRules.RimNeedWithHeroes(
			rim.why,
			DefendLaneRules.RimNeed(rim.why, rim.why == "early" and rim.waveCreeps or rim.enemyNear, rim.siege),
			rim.heroesOnWay,
			rim.heroEta
		)
		-- The big creeps of the creeps RimNeed counted (CreepOnlyNeed: one more defender per three; #294).
		if rim.why == "early" then
			rim.big = rim.bigWave or 0
		else
			rim.big = rim.bigNear or 0
		end
		if rim.why ~= nil then
			lastThreat[rim.lane] = now
		end
		rim.alive = DefendLaneRules.RimAlive(rim.why, rim.enemyNear, now - (lastThreat[rim.lane] or -999))
		-- Idle seconds: StickyRims lets a kept bot go after IDLE_RELEASE of them (DefendLaneRules.RimIdleRelease). In the
		-- zone's sweep state a zone creep within HG_SWEEP_REACH of the rim keeps it (its bot sweeps that creep).
		local sweepHolds = hg.creeps > 0 and DefendLaneRules.HgSweepHolds(hg.mode, NearestZoneCreep(rim.loc))
		if DefendLaneRules.RimIdle(rim) and not sweepHolds then
			idleSince[rim.lane] = idleSince[rim.lane] or now
		else
			idleSince[rim.lane] = nil
		end
		rim.idleSecs = idleSince[rim.lane] ~= nil and now - idleSince[rim.lane] or 0
	end
	local bots, names = {}, {}
	for i = 1, #GetTeamPlayers(ourTeam) do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member:IsAlive()
			and not member:IsIllusion()
			and IsPlayerBot(member:GetPlayerID())
			and Fu.GetHP(member) >= 0.3
			and not basePushWindow.Skip(member, rimList)
		then
			local dist, eta = {}, {}
			local tpReady = Fu.CanCastAbility(Fu.Utils.GetItemFromFullInventory(member, "item_tpscroll"))
			for _, rim in ipairs(rimList) do
				dist[rim.lane] = GetUnitToLocationDistance(member, rim.loc)
				-- #388: arrival time for the defender value tie-break (DefendForecastRules.ValuePick in AssignRims).
				eta[rim.lane] =
					DefendLaneRules.DefenderEta(dist[rim.lane], member:GetCurrentMovementSpeed(), tpReady, rim.tpWalk)
			end
			bots[#bots + 1] =
				{ id = member:GetPlayerID(), dist = dist, eta = eta, value = DefendForecast.BotValue(member) }
			names[member:GetPlayerID()] = string.gsub(member:GetUnitName(), "npc_dota_hero_", "")
			-- The sweep floor's reach (BaseAssignDesire): this bot's nearest zone creep.
			if hg.creeps > 0 then
				hg.botNear[member:GetPlayerID()] = NearestZoneCreep(member:GetLocation())
			end
		end
	end
	-- #294 (live game on 77ed2d5, 40:55): each bot's distance to the hold point (a held bot there counts as present for
	-- LoneRimHold), and a rim with nothing left to do keeps no bots while another needs them (FreeIdleRims).
	local holdPoint = GroupUpPoint(ourTeam)
	local botById = {}
	for _, b in ipairs(bots) do
		botById[b.id] = b
	end
	for i = 1, #GetTeamPlayers(ourTeam) do
		local member = GetTeamMember(i)
		local entry = member ~= nil and botById[member:GetPlayerID()] or nil
		if entry ~= nil and holdPoint ~= nil then
			entry.holdDist = GetUnitToLocationDistance(member, holdPoint)
		end
		-- #294 (live game on 38657b6): a bot in a push mode, or raised by the strength push, is a pusher for PUSHER_LATCH
		-- seconds (the last pick for a creep-only rim).
		if entry ~= nil then
			local mode = member:GetActiveMode()
			if
				mode == BotMode.PushTowerTop
				or mode == BotMode.PushTowerMid
				or mode == BotMode.PushTowerBot
				or now - (member._strengthPushAt or -999) <= 2
			then
				pusherAt[entry.id] = now
			end
			entry.pusher = now - (pusherAt[entry.id] or -999) <= DefendLaneRules.PUSHER_LATCH
			-- DefendPullHoldRules lets a hurt or retreating bot's heroes-pull move through (maintainer decision 2026-12-24).
			entry.hp, entry.retreat = Fu.GetHP(member), mode == BotMode.Retreat
		end
	end
	-- A bot keeps its rim 10s and until its wave is cleared, one bot per needy rim first (StickyRims, #294 live game on
	-- 7132d75, 57:27); a rim 3+ enemy heroes walk to takes the bots as one group (PoolGroupRims), and nobody goes alone
	-- there: its bots hold at the T4s until 2 can go (LoneRimHold, #294, game 122). DefendLaneRules.PlanRims runs them.
	local window = nil
	if enemyDead >= DefendLaneRules.WINDOW_CAP_DEAD then
		local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
		window = {
			dead = enemyDead,
			respawnLeft = KillWindow.NthLongestLeft ~= nil and KillWindow.NthLongestLeft(
				DefendLaneRules.WINDOW_CAP_DEAD
			) or nil,
		}
	end
	local plan = DefendLaneRules.PlanRims(
		rimList,
		bots,
		{ since = since, heldHero = heldHero, now = now, gather = gatherMemo, window = window }
	)
	local assign, count, held, switchWhy = plan.assign, plan.count, plan.held, plan.switchWhy
	local freeBots, pooled, loneHold = plan.freeBots, plan.pooled, plan.loneHold
	baseAssign.assign, baseAssign.rims, baseAssign.count, baseAssign.keep, baseAssign.heldHero =
		assign, byLane, count, plan.keep, held
	baseAssign.loneHold = loneHold
	-- The rim the team gathers on (StickyRims; its bots do not sweep: DefendThink).
	baseAssign.gather = plan.info.gather
	-- [SHy-DEFEND] base-assign-release: a bot StickyRims let go of an idle rim (RimIdleRelease; once per release).
	for id, r in pairs(plan.info.released or {}) do
		if assign[id] ~= r.lane then
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s base-assign-release bot=%s lane=%s why=idle secs=%.0f held=%.0f",
					now,
					ourTeam == TEAM_DIRE and "dire" or "radiant",
					names[id] or tostring(id),
					tostring(laneNames[r.lane] or r.lane),
					r.secs or 0,
					r.held or 0
				)
			)
		end
	end
	-- [SHy-DEFEND] pull-hold-end (DefendPullHoldRules, maintainer decision 2026-12-24): a pull hold ended, or a
	-- heroes-pull move under 5 s after the last one goes through; printed before that move's base-assign-move line.
	for _, e in ipairs(plan.pullEnds or {}) do
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s pull-hold-end why=%s lane=%s to=%s age=%.0f",
				now,
				names[e.id] or tostring(e.id),
				e.why,
				tostring(laneNames[e.from] or e.from),
				tostring(e.to ~= nil and (laneNames[e.to] or e.to) or "-"),
				e.age or 0
			)
		)
	end
	-- [SHy-DEFEND] base-assign-move: a bot that changed rims this second (on change only). unheld= why MoveHold let it
	-- through (DefendLaneRules.MoveUnheldWhy; pull: in a hero pull; back: after a gap out of the defence; -: MoveHold did
	-- not see the move). fromHeroes= / toHeroes= (#294 item 75): each rim's enemy heroes this second, at/onWay@eta
	-- (atRim heroes, heroes on the way and the nearest one's seconds; - for no rim), so a pull away from a lane a bigger
	-- group reaches can be read off the line.
	local function rimHeroes(lane)
		local rim = lane ~= nil and byLane[lane] or nil
		if rim == nil then
			return "-"
		end
		return string.format(
			"%d/%d@%s",
			rim.heroes or 0,
			rim.heroesOnWay or 0,
			rim.heroEta ~= nil and string.format("%.0f", rim.heroEta) or "-"
		)
	end
	for _, move in ipairs(plan.moves) do
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-assign-move from=%s to=%s why=%s held=%.0f unheld=%s fromHeroes=%s toHeroes=%s",
				now,
				names[move.id] or tostring(move.id),
				tostring(laneNames[move.from] or move.from),
				tostring(laneNames[move.to] or move.to),
				move.why,
				move.held,
				move.unheld or "-",
				rimHeroes(move.from),
				rimHeroes(move.to)
			)
		)
	end
	-- [SHy-DEFEND] base-assign-move-skip: a move DefendLaneRules.MoveHold kept back (#294, live game on 38657b6); on a
	-- new from/to, else once per 5s per bot.
	for _, hold in ipairs(plan.holds or {}) do
		local key = tostring(hold.from) .. ">" .. tostring(hold.to)
		local last = skipLog[hold.id]
		if last == nil or last.key ~= key or now - last.at >= 5 then
			skipLog[hold.id] = { key = key, at = now }
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s base-assign-move-skip why=hold from=%s to=%s left=%.0f start=%s",
					now,
					names[hold.id] or tostring(hold.id),
					tostring(laneNames[hold.from] or hold.from),
					tostring(laneNames[hold.to] or hold.to),
					hold.left,
					hold.start or "move"
				)
			)
		end
	end
	-- [SHy-DEFEND] pool-skip / pull-hold (#294, maintainer decisions 2026-12-24): a take of PoolGroupRims the hero pull
	-- stopped, and a heroes-pull move DefendPullHoldRules held; on a new rim pair, else once per 5s per bot (skipLog,
	-- own keys).
	for _, line in ipairs({ { "pool:", plan.poolSkips }, { "pull:", plan.pullHolds } }) do
		for _, hold in ipairs(line[2] or {}) do
			local key, logKey = tostring(hold.from) .. ">" .. tostring(hold.to), line[1] .. tostring(hold.id)
			local last = skipLog[logKey]
			if last == nil or last.key ~= key or now - last.at >= 5 then
				skipLog[logKey] = { key = key, at = now }
				local name = names[hold.id] or tostring(hold.id)
				local from, to = tostring(laneNames[hold.from] or hold.from), tostring(laneNames[hold.to] or hold.to)
				if line[1] == "pool:" then
					pcall(
						print,
						string.format("[SHy-DEFEND] t=%.0f %s pool-skip why=pull lane=%s from=%s", now, name, to, from)
					)
				else
					pcall(
						print,
						string.format(
							"[SHy-DEFEND] t=%.0f %s pull-hold why=heroes lane=%s to=%s left=%.0f",
							now,
							name,
							from,
							to,
							hold.left
						)
					)
				end
			end
		end
	end
	-- [SHy-DEFEND] rim-cap: the enemy-dead window cap's pick (kept=0|1, who=<hero>:<rim>, released= the bots taken off a
	-- rim this second); when the cap starts, then on change only, and one rim-cap-end when the window closes.
	local cap = plan.info.rimCap
	local capKey = nil
	if cap ~= nil then
		local released = {}
		for _, id in ipairs(cap.released) do
			released[#released + 1] = names[id] or tostring(id)
		end
		local who = cap.kept ~= nil
				and string.format(
					"%s:%s",
					names[cap.kept] or tostring(cap.kept),
					tostring(laneNames[cap.lane] or cap.lane)
				)
			or "-"
		capKey = who .. "|" .. table.concat(released, ",")
		if capLog.who == nil or capKey ~= capLog.key and (#released > 0 or who ~= capLog.who) then
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s rim-cap why=enemy-dead dead=%d respawnLeft=%.0f rims=%d kept=%d who=%s released=%s",
					now,
					ourTeam == TEAM_DIRE and "dire" or "radiant",
					cap.dead or 0,
					cap.respawnLeft or -1,
					cap.rims or 0,
					cap.kept ~= nil and 1 or 0,
					who,
					#released > 0 and table.concat(released, ",") or "-"
				)
			)
		end
		capLog.who = who
	elseif capLog.who ~= nil then
		capLog.who = nil
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s rim-cap-end dead=%d respawnLeft=%s",
				now,
				ourTeam == TEAM_DIRE and "dire" or "radiant",
				enemyDead,
				window ~= nil and window.respawnLeft ~= nil and string.format("%.0f", window.respawnLeft) or "-"
			)
		)
	end
	capLog.key = capKey
	if held ~= nil and heldHero ~= nil and held.lane ~= heldHero.lane then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-rim-switch from=%s to=%s why=%s",
				now,
				ourTeam == TEAM_DIRE and "dire" or "radiant",
				tostring(laneNames[heldHero.lane] or heldHero.lane),
				tostring(laneNames[held.lane] or held.lane),
				tostring(switchWhy or "hold-over")
			)
		)
	end
	-- The pull takes the lane a bigger group is about to reach, not the one with heroes at it (over=;
	-- DefendLaneRules.PullHeroes, game 251 t=2832). heroes= with that group, atRim= at the rim already.
	if
		held ~= nil
		and held.over ~= nil
		and (heldHero == nil or heldHero.lane ~= held.lane or heldHero.over ~= held.over)
	then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-pull-group lane=%s over=%s heroes=%d atRim=%d",
				now,
				ourTeam == TEAM_DIRE and "dire" or "radiant",
				tostring(laneNames[held.lane] or held.lane),
				tostring(laneNames[held.over] or held.over),
				held.count or 0,
				held.heroes or 0
			)
		)
	end
	for _, rim in ipairs(rimList) do
		local who = {}
		for id, lane in pairs(assign) do
			if lane == rim.lane then
				who[#who + 1] = names[id] or tostring(id)
			end
		end
		table.sort(who)
		local assigned = #who > 0 and table.concat(who, ",") or "-"
		local lone, heldName = "-", "-"
		for id, lane in pairs(loneHold) do
			if lane == rim.lane then
				lone, heldName = "hold", names[id] or tostring(id)
			end
		end
		-- #294 (game 136): bots taken off a rim 3+ heroes walk to from far that is not the gather's (LoneRimHold),
		-- free to push or farm instead of waiting at the T4s: `lone=release released=<names>`.
		local released = {}
		for id, lane in pairs(plan.loneRelease or {}) do
			if lane == rim.lane then
				released[#released + 1] = names[id] or tostring(id)
			end
		end
		if #released > 0 then
			table.sort(released)
			lone = "release"
			heldName = heldName .. " released=" .. table.concat(released, ",")
		end
		local group = (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES
		local key =
			string.format("%s|%d|%s|%s|%s", tostring(rim.why), rim.need, assigned, lone .. heldName, tostring(group))
		if key ~= logKey[rim.lane] then
			logKey[rim.lane] = key
			pcall(
				BasePickPrint(assign, bots, names, rim.lane),
				string.format(
					"[SHy-DEFEND] t=%.0f %s base-assign lane=%s rim=%.0f,%.0f wave=%d atRim=%d ours=%d heroes=%d next=%d nextOurs=%d nextEta=%.0f need=%d assigned=%s why=%s heroesSeen=%d lone=%s held=%s",
					now,
					ourTeam == TEAM_DIRE and "dire" or "radiant",
					tostring(laneNames[rim.lane] or rim.lane),
					rim.loc.x,
					rim.loc.y,
					rim.enemyNear,
					rim.enemyAtRim,
					rim.alliedNear,
					rim.heroes,
					rim.waveCreeps or 0,
					rim.waveAllied or 0,
					rim.waveEta or -1,
					rim.need,
					assigned,
					tostring(rim.why or "none"),
					rim.heroesOnWay or 0,
					lone,
					heldName .. BaseAssignExtra(freeBots, pooled[rim.lane], names, rim, plan.info)
				)
			)
		end
	end
	return baseAssign
end
-- The defend mode a bot uses for the "base" rim (DefendLaneRules.BaseRimLane): the lane whose creeps are at the
-- Ancient / the T4s (#294, live game on 1c4f294, 56:00), else its current defend lane when that lane is a base lane,
-- else the first base lane, so the mode doesn't flip between equal lanes. Returns the lane and why.
local function BaseModeLane(bot)
	local current = ({
		[BotMode.DefendTowerTop] = Lane.Top,
		[BotMode.DefendTowerMid] = Lane.Mid,
		[BotMode.DefendTowerBot] = Lane.Bot,
	})[bot:GetActiveMode()]
	local isBase = {}
	for _, lane in ipairs(creepLaneIds) do
		isBase[lane] = IsBaseLane(lane)
	end
	local baseRim = baseAssign.rims ~= nil and baseAssign.rims.base or nil
	local lane, why =
		DefendLaneRules.BaseRimLane(baseRim ~= nil and baseRim.laneWeight or nil, current, isBase, creepLaneIds)
	if lane == nil then
		return Lane.Mid, "first"
	end
	return lane, why
end
-- The defend mode lane of a bot with a rim (rim: its BaseAssignment lane or "base"). In the high-ground zone's sweep
-- state with creeps in the zone every base defender runs the same sweep step whatever its defend mode, so it keeps the
-- base lane it is defending (why=hg-zone) instead of switching modes for its rim's lane (#294, maintainer 2026-12-19).
-- Otherwise the rim's lane (BaseModeLane for "base"). The heroes state has no floor to back a kept lane, so it keeps
-- the rim's lane too.
local function RimModeLane(bot, rim)
	local hg = baseAssign.active and baseAssign.hg or nil
	if hg ~= nil and hg.mode == "sweep" and hg.creeps > 0 then
		local current = ({
			[BotMode.DefendTowerTop] = Lane.Top,
			[BotMode.DefendTowerMid] = Lane.Mid,
			[BotMode.DefendTowerBot] = Lane.Bot,
		})[bot:GetActiveMode()]
		if current ~= nil and IsBaseLane(current) then
			return current, "hg-zone"
		end
	end
	if rim == "base" then
		return BaseModeLane(bot)
	end
	return rim, "assigned"
end
function Defend.ShouldDefend(bot, building, radius)
	if not isAliveBuilding(building) then
		return false
	end
	local gameState = getGameState()
	local heroThreat = 0
	for _, playerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and lastSeen.time_since_seen <= lastSeenSeconds
					and GetUnitToLocationDistance(building, lastSeen.location) <= 1600
				then
					heroThreat = heroThreat + 1
				end
			end
		end
	end
	local unitLists = getUnitLists()
	local creepThreat = 0
	for _, unit in ipairs(unitLists.enemyCreeps) do
		if Fu.IsValid(unit) and GetUnitToUnitDistance(building, unit) <= radius then
			local unitName = unit:GetUnitName()
			-- NOTE: a table literal is never nil, so these tests do not do what they say: every
			-- creep lands in the upgraded_mega branch (0.6). Left as is on purpose, since the
			-- current tower defense is tuned around that count.
			if { string.find(unitName, "siege") } ~= nil and { string.find(unitName, "upgraded") } == nil then
				creepThreat = creepThreat + 0.5
			elseif { string.find(unitName, "upgraded_mega") } ~= nil then
				creepThreat = creepThreat + 0.6
			elseif { string.find(unitName, "upgraded") } ~= nil then
				creepThreat = creepThreat + 0.4
			elseif
				{ string.find(unitName, "warlock_golem") } ~= nil
				or { string.find(unitName, "shadow_shaman_ward") } ~= nil
			then
				creepThreat = creepThreat + 1
			elseif { string.find(unitName, "lone_druid_bear") } ~= nil then
				heroThreat = heroThreat + 1
			elseif
				unit:IsCreep()
				or unit:IsAncientCreep()
				or unit:IsDominated()
				or unit:HasModifier("modifier_chen_holy_persuasion")
				or unit:HasModifier("modifier_dominated")
			then
				creepThreat = creepThreat + 0.2
			end
		end
	end
	local threatCount = heroThreat + math.floor(creepThreat)
	local position = Fu.GetPosition(bot)
	local shouldDefend = false
	if threatCount == 1 then
		if position == 2 or position == 3 or position == getClosestPosition({ 4, 5 }, building:GetLocation()) then
			shouldDefend = true
		end
	elseif threatCount == 2 then
		if
			position == 2
			or position == 3
			or position == getClosestPosition({ 4, 5 }, building:GetLocation())
			or position == 1 and GetUnitToUnitDistance(bot, building) <= 3200
		then
			shouldDefend = true
		end
	elseif threatCount == 3 then
		if
			position == 2
			or position == 3
			or position == 4
			or position == 5
			or position == 1 and GetUnitToUnitDistance(bot, building) <= 3200
		then
			shouldDefend = true
		end
	elseif threatCount >= 4 then
		shouldDefend = true
	end
	if not shouldDefend then
		if DotaTime() - travelBootsDefenderTime >= 20 then
			bot.travel_boots_defender = false
		end
		if
			bot:GetUnitName() == "npc_dota_hero_tinker"
			and bot:GetLevel() >= 6
			and Fu.CanCastAbility(bot:GetAbilityByName("tinker_keen_teleport"))
			and noOtherTravelBootsDefender(bot)
		then
			bot.travel_boots_defender = true
			travelBootsDefenderTime = DotaTime()
			shouldDefend = true
		else
			local travelBoots = Fu.GetItem2(bot, "item_travel_boots") or Fu.GetItem2(bot, "item_travel_boots_2")
			if Fu.CanCastAbility(travelBoots) and noOtherTravelBootsDefender(bot) then
				bot.travel_boots_defender = true
				travelBootsDefenderTime = DotaTime()
				shouldDefend = true
			end
		end
		if not shouldDefend and position == getClosestPosition({ 2, 3 }, building:GetLocation()) then
			shouldDefend = true
		end
	end
	local recentlyDamaged = bot:WasRecentlyDamagedByAnyHero(5)
	if recentlyDamaged and shouldDefend then
		local closestPosition = getClosestPosition({ 2, 3, 4, 5 }, building:GetLocation())
		if Fu.GetPosition(bot) ~= closestPosition then
			return false
		end
	end
	return shouldDefend
end
local HgOutnumberedRules = require(GetScriptDirectory() .. "/lib/systems/hg_outnumbered_rules")
-- The high-ground outnumbered cut's hold for one bot (HgOutnumberedRules, #294, PR #548). bot._hgOutHold is the rule's
-- state plus logAt (the hold line's throttle) and didHold (the hold covered a clear reading in this cut).
-- [SHy-DEFEND] hg-outnumbered-hold-end why=clear|last-stand|no-hg secs=<cut length> lane=: once per cut the hold covered.
local function HgOutnumberedHoldEnded(bot, lane, state, ended)
	if ended ~= nil and state.didHold then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-outnumbered-hold-end why=%s secs=%.1f lane=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				ended.why,
				ended.secs,
				tostring(laneNames[lane])
			)
		)
	end
	if ended ~= nil then
		state.didHold, state.logAt = nil, nil
	end
end
-- Returns true while the cut applies (its own reading, or the hold after it).
-- [SHy-DEFEND] hg-outnumbered-hold lane= left= desire= enemies= allies= stronger=: the hold cut a reading whose own
-- conditions were clear (enemies / allies / stronger: that reading; - when not counted); at most every HOLD s per bot.
local function HgOutnumberedHold(bot, lane, fired, desire, enemies, allies, stronger)
	local state = bot._hgOutHold
	if state == nil then
		state = {}
		bot._hgOutHold = state
	end
	local now = DotaTime()
	local cut, held, left, ended = HgOutnumberedRules.Step(state, fired, now)
	if held then
		state.didHold = true
		if now >= (state.logAt or -999) then
			state.logAt = now + HgOutnumberedRules.HOLD
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s hg-outnumbered-hold lane=%s left=%.1f desire=%.2f enemies=%d allies=%s stronger=%s",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(laneNames[lane]),
					left,
					desire,
					enemies or 0,
					allies ~= nil and tostring(allies) or "-",
					stronger ~= nil and tostring(stronger) or "-"
				)
			)
		end
	end
	HgOutnumberedHoldEnded(bot, lane, state, ended)
	return cut
end
local function HgOutnumberedHoldEnd(bot, lane, why)
	local state = bot._hgOutHold
	HgOutnumberedHoldEnded(bot, lane, state, HgOutnumberedRules.End(state, why, DotaTime()))
end
function pingForDefense(bot, lane, desire, building, tier, alliesComing, enemyCount)
	local gameState = getGameState()
	if gameState.isLaningPhase or gameState.aliveAllyCount == 0 then
		return
	end
	if not isAliveBuilding(building) then
		return
	end
	if tier < 2 or desire <= 0.5 then
		return
	end
	if not Defend.ShouldDefend(bot, building, 1600) then
		return
	end
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.defendPings = Fu.Utils.GameStates.defendPings or { pingedTime = GameTime() }
	local defendPings = Fu.Utils.GameStates.defendPings
	if alliesComing >= 1 and alliesComing >= enemyCount then
		return
	end
	if GameTime() - defendPings.pingedTime <= 6 then
		return
	end
	local pingLocation =
		vectorAdd(Fu.AdjustLocationWithOffsetTowardsFountain(building:GetLocation(), 850), RandomVector(50))
	local retreatingAllies = Fu.GetRetreatingAlliesNearLoc(pingLocation, 1600)
	if #retreatingAllies == 0 then
		ChatRules.SayDecision(bot, Localization.Get("say_come_def"), "say_come_def")
		bot:ActionImmediate_Ping(pingLocation.x, pingLocation.y, false)
		defendPings.pingedTime = GameTime()
		defendPings.lane = lane
	end
end
function Defend.GetDefendDesireHelper(bot, lane)
	Defend.Step("defend.start")
	if bot.DefendLaneDesire == nil then
		bot.DefendLaneDesire = {}
	end
	if bot._defendCommitLane == nil then
		bot._defendCommitLane = 0
	end
	if bot._defendCommitUntil == nil then
		bot._defendCommitUntil = 0
	end
	local gameState = getGameState()
	local laneState = getLaneState()
	local team = gameState.team
	local ourAncient = gameState.ourAncient
	local commitLane = bot._defendCommitLane
	local commitUntil = bot._defendCommitUntil
	Defend.Step("defend.candidates")
	local candidates = {}
	for _, candidateLane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local laneDesire = GetDefendLaneDesire(candidateLane)
		if laneDesire > 0.1 then
			local laneFront = laneState.laneFronts[candidateLane]
			local distance = GetUnitToLocationDistance(bot, laneFront)
			local enemyCount = #Fu.GetLastSeenEnemiesNearLoc(laneFront, 2500)
			local building, healthScore, tier = unpack(Defend.GetFurthestBuildingOnLane(candidateLane))
			local tierWeight = tier >= 5 and 3 or (tier >= 4 and 2.5 or (tier >= 3 and 2 or (tier >= 2 and 1.5 or 1)))
			candidates[#candidates + 1] = {
				lane = candidateLane,
				desire = laneDesire * tierWeight,
				dist = distance,
				enemies = enemyCount,
				tier = tier,
			}
		end
	end
	-- #295, game 092: this gate ran before the base-lane gate and zeroed the assigned lane (other-lane /
	-- committed-other), so a full-HP bot read 0.00 on all three lanes while heroes stood on the Ancient.
	-- The assigned lane beats the Valve gate only when that lane is already a base lane (T2 down), or while
	-- 2+ heroes are at the Ancient. High ground, a hit on the Ancient, or creeps there do not skip the gate:
	-- the lanes would otherwise be scored freely and flip.
	local commitDesires, commitDists = {}, {}
	for _, candidate in ipairs(candidates) do
		commitDesires[candidate.lane] = candidate.desire
		commitDists[candidate.lane] = candidate.dist
	end
	Defend.Step("defend.assignment")
	local rawRim = nil
	local assignmentNow = BaseAssignment()
	if assignmentNow.active then
		rawRim = assignmentNow.assign[bot:GetPlayerID()]
	end
	local assignedLane, assignedWhy = rawRim, "assigned"
	if rawRim ~= nil then
		assignedLane, assignedWhy = RimModeLane(bot, rawRim)
	end
	local basePriority = (gameState.enemiesAtAncient or 0) >= 2
	-- A T1/T2 rim assignment must not zero the other lanes. Only a base lane, or a base under 2+ heroes, does.
	local gateAssigned = assignedLane
	if gateAssigned ~= nil and not IsBaseLane(gateAssigned) and not basePriority then
		gateAssigned = nil
	end
	local thisCandidate = arrayFind(candidates, function(_, candidate)
		return candidate.lane == lane
	end)
	local committedCandidate = nil
	if commitLane ~= 0 then
		committedCandidate = arrayFind(candidates, function(_, candidate)
			return candidate.lane == commitLane
		end)
	end
	local takeCommit = thisCandidate ~= nil
		and committedCandidate ~= nil
		and thisCandidate.tier > committedCandidate.tier
		and thisCandidate.enemies >= 1
	local commitActive = commitLane ~= 0 and DotaTime() < commitUntil
	local valveReason =
		DefendLaneRules.CommitZero(lane, nil, commitDesires, commitDists, commitLane, commitActive, false, takeCommit)
	local reason, nextCommit, gateRan = DefendLaneRules.CommitZero(
		lane,
		gateAssigned,
		commitDesires,
		commitDists,
		commitLane,
		commitActive,
		basePriority,
		takeCommit
	)
	if
		reason == nil
		and valveReason ~= nil
		and gateAssigned ~= nil
		and lane == gateAssigned
		and DotaTime() >= (bot._baseKeptLogAt or -999)
		and not Fu.IsMeepoClone(bot)
	then
		bot._baseKeptLogAt = DotaTime() + 5
		local valveLane = DefendLaneRules.ValvePriority(commitDesires, commitDists)
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-lane-kept lane=%s valve=%s commit=%s why=assigned",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				tostring(laneNames[valveLane] or valveLane or "-"),
				tostring(laneNames[commitLane] or (commitActive and commitLane or "-"))
			)
		)
	end
	if not gateRan then
		if DotaTime() >= commitUntil then
			bot._defendCommitLane = 0
		end
	-- #388 (game 212): Valve's lane pick does not refuse a bot the defend forecast sent to this lane (SentGatePass).
	elseif reason ~= nil and not DefendForecast.SentGatePass(bot, lane, reason, gateAssigned) then
		if nextCommit ~= nil then
			bot._defendCommitLane = nextCommit
			bot._defendCommitUntil = DotaTime() + 5
		end
		return DefNone(bot, reason)
	elseif nextCommit ~= nil then
		bot._defendCommitLane = nextCommit
		bot._defendCommitUntil = DotaTime() + 5
	end
	Defend.Step("defend.early")
	local defendState = getDefendState(bot)
	defendState.defendLoc = laneState.laneFronts[lane]
	local distanceToDefendLoc = GetUnitToLocationDistance(bot, defendState.defendLoc)
	local botLevel = bot:GetLevel()
	if
		bot:GetAssignedLane() ~= lane
		and distanceToDefendLoc > 3000
		and (
			Fu.GetPosition(bot) == 1 and botLevel < 7
			or Fu.GetPosition(bot) == 2 and botLevel < 7
			or Fu.GetPosition(bot) == 3 and botLevel < 6
			or Fu.GetPosition(bot) == 4 and botLevel < 4
			or Fu.GetPosition(bot) == 5 and botLevel < 4
		)
	then
		return DefNone(bot, "level")
	end
	if botLevel < 3 then
		return DefNone(bot, "level")
	end
	if gameState.isLaningPhase and bot:GetAssignedLane() == lane then
		local enemiesNearDefendLoc = Fu.GetLastSeenEnemiesNearLoc(defendState.defendLoc, 1200)
		if #enemiesNearDefendLoc <= 1 then
			return DefNone(bot, "laning")
		end
	end
	local isGroupPushing = false
	local activeMode = bot:GetActiveMode()
	local isPushing = activeMode == BotMode.PushTowerTop
		or activeMode == BotMode.PushTowerMid
		or activeMode == BotMode.PushTowerBot
	if isPushing then
		local nearbyAllies = Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
		local nearbyEnemies = Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 1400)
		if #nearbyAllies >= #nearbyEnemies then
			local pushingAllies = 0
			for _, ally in ipairs(nearbyAllies) do
				if Fu.IsValidHero(ally) and ally:GetActiveMode() == activeMode then
					pushingAllies = pushingAllies + 1
					if pushingAllies >= 3 then
						isGroupPushing = true
						break
					end
				end
			end
		end
	end
	Defend.Step("defend.threat")
	local recentlyDamaged = bot:WasRecentlyDamagedByAnyHero(5) or bot:WasRecentlyDamagedByTower(5)
	local threatLane
	if Defend.TeamReads.switch.lane then
		threatLane = Defend.TeamReads.Lane()
	else
		threatLane = getMostThreatenedLane()
	end
	local enemiesOnHG = gameState.enemiesOnHG
	local enemiesAtAncient = gameState.enemiesAtAncient
	-- Three allies pushing together keep pushing, unless our own base is being hit.
	-- A creep wave at the T4s used to lose the Ancient while the group pushed.
	local baseThreat
	if Defend.TeamReads.switch.base then
		baseThreat = Defend.TeamReads.Base(gameState)
	else
		baseThreat = ReadBaseThreat(gameState)
	end
	local baseHit = baseThreat.hit or baseThreat.creeps >= 2 or enemiesAtAncient >= 1
	if isGroupPushing and enemiesOnHG < 2 and not baseHit then
		return DefNone(bot, "push-group")
	end
	local ancientLow = ourAncient and ourAncient:IsAlive() and gameState.ancientHP < 0.4
	-- Last stand: enemy heroes at our Ancient while it is hurt or both T4s are gone. Game 036,
	-- 55:00-55:28: defend read 0.30-0.46 ("ancient-heroes", capped at maxDefendDesire) and 0.06-0.12 for Ogre
	-- ("hg-outnumbered"), and the Ancient fell from 0.77 to 0.13 with all five Radiant alive.
	-- Then: no outnumbered cut, no half desire, and the desire may reach 0.9 (above farm, push and
	-- most retreat rules; attack at 0.95 still fights). Not for a hurt bot (LastStandRules.Hurt: under 35% HP, until 45%).
	local teamLastStand = ourAncient
		and ourAncient:IsAlive()
		and enemiesAtAncient >= 1
		and (gameState.ancientHP < 0.95 or baseThreat.t4 == 0)
	-- Read by the desire wrappers and DefendThink (Defend.LastStandPlan, #294). A hurt bot is in the last stand too
	-- (game 237, 57:17-57:33: hurt defenders read 0.12 hg-outnumbered, then 0.00 base-not-needed, and left): this
	-- helper still cuts it, the wrapper (Defend.LastStandHold) keeps it on the hurt hold.
	if teamLastStand then
		bot._lastStandAt = DotaTime()
		bot._lastStandHurt = LastStandRules.Hurt(bot._lastStandHurt, Fu.GetHP(bot))
	else
		bot._lastStandHurt = nil
	end
	local lastStand = teamLastStand and not bot._lastStandHurt
	local lastStandDesire = 0.9
	if teamLastStand and DotaTime() >= (bot._ancLastStandLogAt or -999) then
		bot._ancLastStandLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s ancient-last-stand lane=%s anc=%.2f heroesAtAnc=%d t4=%d hp=%.2f hurt=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				gameState.ancientHP or -1,
				enemiesAtAncient,
				baseThreat.t4,
				Fu.GetHP(bot),
				tostring(bot._lastStandHurt == true)
			)
		)
	end
	-- #12, game 067 50:49-50:53: Primal Beast (43% at the group-up, 29% at defend 0.77) was held at his base while Death
	-- Prophet and Nyx hit him, and died 732 from the fountain. A hurt bot that heroes are hitting is let go by every
	-- defend rule below (group-up, base floors; the last stand only under 35%), so retreat takes it; it comes back when
	-- healed (SafetyRules.DefendLowHpRelease). Not when the Ancient is under 40%.
	if not ancientLow then
		local heroHit = bot:WasRecentlyDamagedByAnyHero(2.0)
		local releaseWhy = nil
		if heroHit then
			local enemiesNear = #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {})
			local alliesNear = math.max(0, #(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) - 1)
			releaseWhy =
				SafetyRules.DefendLowHpRelease(Fu.GetHP(bot), heroHit, enemiesNear, alliesNear, lastStand == true)
			if releaseWhy ~= nil and DotaTime() >= (bot._defendLowHpLogAt or -999) then
				bot._defendLowHpLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s group-up-skip why=%s hp=%.2f hitBy=%d allies=%d siege=%s fountainDist=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						releaseWhy,
						Fu.GetHP(bot),
						enemiesNear,
						alliesNear,
						tostring(Defend.GetBaseSiege() ~= nil),
						math.floor(bot:DistanceFromFountain())
					)
				)
			end
		end
		if releaseWhy ~= nil then
			return DefNone(bot, "low-hp-hit")
		end
	end
	-- Group up before taking on a base siege (SiegeGroupUp). 0.7: above the 0.65 attack "follow ally"
	-- that pulled heroes in from 2000-4000 away, and above farm's usual 0.6.
	Defend.Step("defend.siege")
	local siege = Defend.GetBaseSiege()
	-- The base rim walks to the Ancient (ancient-heroes), not a lane's T3 group-up (#295). A group-up on another
	-- lane must not zero the assigned base lane either: game 092 t=2626 had mid at 0.00(group-up-other-lane) while
	-- the assigned lane was already 0 from the commit gate.
	if rawRim == "base" then
		bot._defendGroupUpUntil = 0
		bot._defendGroupUpPoint = nil
	elseif siege ~= nil and not lastStand and not ancientLow and Fu.GetHP(bot) >= 0.3 then
		local group = SiegeGroupUp(bot, siege)
		if group ~= nil then
			local siegeLane = DefendLaneRules.SiegeLane(siege.lane, assignedLane, threatLane)
			local takeGroup = DefendLaneRules.TakeGroupUp(lane, siegeLane, assignedLane)
			local keepAssigned = assignedLane ~= nil and lane == assignedLane
			if
				lane == siegeLane
				and not takeGroup
				and DotaTime() >= (bot._groupUpAssignedSkipLogAt or -999)
				and not Fu.IsMeepoClone(bot)
			then
				bot._groupUpAssignedSkipLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s group-up-skip why=assigned-other lane=%s assigned=%s siege=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(laneNames[siegeLane]),
						tostring(laneNames[assignedLane] or assignedLane),
						siege.n
					)
				)
			end
			if not takeGroup and not keepAssigned and not (basePriority and assignedLane == nil) then
				return DefNone(bot, "group-up-other-lane")
			end
			if takeGroup then
				bot._defendGroupUpUntil = DotaTime() + 1
				bot._defendGroupUpPoint = group.point
				-- The lane whose read set the point: each defend mode reads all three lanes, so the mid mode's Think
				-- ran the top / bot siege's group-up (#294, game 095 t=4045-4061: Weaver `hg-step step=group-up
				-- lane=mid` walking between `group-up lane=top` and `lane=bot` points behind the fountain).
				bot._defendGroupUpLane = lane
				-- "t3" | "t4" | "fountain": the outnumbered fallback runs at the T3 spot only (#294 item 46).
				bot._defendGroupUpSpot = group.spot
				if DotaTime() >= (bot._groupUpLogAt or -999) then
					bot._groupUpLogAt = DotaTime() + 5
					-- minHero= / reach= (#294 item 46, diagnose): the closest enemy hero to the bot while it stood
					-- within 1200 of the point since the last group-up line (the Think's group-up step reads it), and the
					-- reach it hits a hero in. Games 276-283: one enemy-in-reach hit at a T3 spot in 172 lines.
					local minHero = bot._groupUpMinHero
					bot._groupUpMinHero = nil
					pcall(
						print,
						string.format(
							"[SHy-DEFEND] t=%.0f %s group-up lane=%s siege=%d at=%.0f,%.0f grouped=%d engaged=%d dist=%d fountainDist=%d spot=%s minHero=%s reach=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tostring(laneNames[siegeLane]),
							siege.n,
							siege.loc.x,
							siege.loc.y,
							group.grouped,
							group.engaged,
							math.floor(GetUnitToLocationDistance(bot, group.point)),
							math.floor(bot:DistanceFromFountain()),
							tostring(group.spot),
							minHero ~= nil and string.format("%.0f", minHero) or "-",
							tostring(bot._groupUpReach or "-")
						)
					)
				end
				defendState.defendLoc = group.point
				bot.laneToDefend = lane
				bot._defendWhy = "group-up"
				return GROUP_UP_DESIRE
			end
			if keepAssigned then
				bot._defendGroupUpUntil = 0
				bot._defendGroupUpPoint = nil
			end
		end
	end
	local outnumbered = not ancientLow
		and not lastStand
		and gameState.aliveEnemyCount >= 3
		and gameState.aliveEnemyCount > gameState.aliveAllyCount + 1
	local outnumberedDesire = maxDefendDesire * 0.5
	if enemiesOnHG >= 1 and not lastStand then
		local nearbyEnemies = Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 2000)
		local fired, alliesNearby, weAreStronger = false, nil, nil
		if #nearbyEnemies >= 2 then
			alliesNearby = 0
			for _, ally in ipairs(Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)) do
				if Fu.IsValidHero(ally) and ally ~= bot then
					alliesNearby = alliesNearby + 1
				end
			end
			weAreStronger = Fu.WeAreStronger(bot, 2500)
			fired = not weAreStronger and #nearbyEnemies >= alliesNearby
		end
		-- The cut holds HgOutnumberedRules.HOLD seconds after its last reading (#294, PR #548; game 242 t=2770-2776:
		-- read fresh it went 0.55 / 0.06 every 1-2 s, and a 0.17 retreat won on and off).
		local cutDesire = lane == threatLane and maxDefendDesire * 0.2 or maxDefendDesire * 0.1
		if HgOutnumberedHold(bot, lane, fired, cutDesire, #nearbyEnemies, alliesNearby, weAreStronger) then
			bot._defendWhy = "hg-outnumbered"
			return cutDesire
		end
	elseif bot._hgOutHold ~= nil and bot._hgOutHold.at ~= nil then
		HgOutnumberedHoldEnd(bot, lane, lastStand and "last-stand" or "no-hg")
	end
	Defend.Step("defend.baseFloor")
	local baseFloor = { active = false, floor = 0 }
	-- Lane creeps hit the Ancient or the T4s with no hero nearby. Only the closest bot answers.
	local ancientCreeps = baseThreat.creeps
	if ourAncient and ourAncient:IsAlive() then
		local ancientHP = gameState.ancientHP
		local defendersAtAncient = gameState.defendersAtAncient
		local heroFloor = lane == threatLane and (outnumbered and outnumberedDesire or maxDefendDesire)
			or (outnumbered and outnumberedDesire * 0.7 or maxDefendDesire * 0.7)
		local creepFloor = lane == threatLane and maxDefendDesire * 0.9 or maxDefendDesire * 0.6
		if enemiesAtAncient >= 2 or enemiesAtAncient >= 1 and ancientHP < 0.95 then
			local defendersNeeded = enemiesAtAncient + 1
			if defendersAtAncient < defendersNeeded then
				baseDefenseUntil = DotaTime() + baseDefenseSeconds
				baseFloor = {
					active = true,
					floor = heroFloor,
					forceLoc = Fu.AdjustLocationWithOffsetTowardsFountain(ourAncient:GetLocation(), 300),
				}
				if lane == threatLane then
					bot.laneToDefend = lane
				end
			end
		elseif enemiesAtAncient == 0 and (baseThreat.hit or ancientCreeps >= 2) then
			-- defendersAtAncient counts every ally within 2500 of the Ancient, this bot included. A hero who
			-- just respawned is ~1800 away, so it counted itself as the defender already there
			-- and walked out to farm while creeps hit the base.
			local selfAtBase = GetUnitToUnitDistance(bot, ourAncient) <= 3500
			local others = defendersAtAncient - ((GetUnitToUnitDistance(bot, ourAncient) <= 2500) and 1 or 0)
			local position = Fu.GetPosition(bot)
			local closestPosition = getClosestPosition({ 4, 5, 3 }, ourAncient:GetLocation())
			-- A full wave (5+) or a hurt Ancient needs more than the one closest support.
			local bigWave = ancientCreeps >= 5 or ancientHP < 0.85
			local rest = {}
			for _, pos in ipairs({ 4, 5, 3 }) do
				if pos ~= closestPosition then
					rest[#rest + 1] = pos
				end
			end
			local secondB = getClosestPosition(rest, ourAncient:GetLocation())
			if
				selfAtBase
				-- #388: the closest support by arrival time, or a wave clearer within a few seconds of it; game
				-- 242: the base rim's own bots when it has any, else only bots with no rim and no forecast send.
				or others <= 0 and DefendForecast.LonePick(
					bot,
					ourAncient:GetLocation(),
					{ 4, 5, 3 },
					"ancient-creeps",
					BaseAssignment(),
					"base"
				)
				or bigWave and others <= 1 and position == secondB
			then
				baseFloor = {
					active = true,
					floor = creepFloor,
					forceLoc = Fu.AdjustLocationWithOffsetTowardsFountain(ourAncient:GetLocation(), 300),
				}
				if lane == threatLane then
					bot.laneToDefend = lane
				end
			end
		end
	end
	if lastStand then
		if not baseFloor.active then
			baseFloor = {
				active = true,
				floor = 0,
				forceLoc = Fu.AdjustLocationWithOffsetTowardsFountain(ourAncient:GetLocation(), 300),
			}
		end
		baseFloor.floor = math.max(baseFloor.floor, lastStandDesire)
		baseDefenseUntil = DotaTime() + baseDefenseSeconds
	end
	if enemiesOnHG >= 2 and not recentlyDamaged then
		baseDefenseUntil = DotaTime() + baseDefenseSeconds
		local hgFloor = outnumbered and outnumberedDesire
			or (lane == threatLane and maxDefendDesire or maxDefendDesire * 0.7)
		local hgDefendLoc = ourAncient and Fu.AdjustLocationWithOffsetTowardsFountain(ourAncient:GetLocation(), 300)
			or defendState.defendLoc
		if not baseFloor.active then
			baseFloor = { active = true, floor = hgFloor, forceLoc = hgDefendLoc }
		else
			baseFloor.floor = math.max(baseFloor.floor, hgFloor)
		end
		if lane == threatLane then
			bot.laneToDefend = lane
		end
	end
	-- Base under threat: only the threatened lane defends. Every other lane used to keep a 0.7 share
	-- of the base floor, so when the attacked lane dipped for a moment (game 036, 37:09: Radiant
	-- enemies at the bottom T3 out of sight, bot read 0 "no-threat", top 0.30 "base-floor"), Primal
	-- Beast's defend mode flipped to top and he TPed from the fountain to the top T2, chatting
	-- "Defending the base!". The bot then stays on the base lane: no "no-threat" exit below either.
	-- #294: the team's rim assignment decides the lane when it gives this bot one, so this gate and BaseAssignDesire
	-- keep the same lane (they used to pick different ones and zero each other's: every lane read 0).
	local baseLane = nil
	if baseFloor.active or enemiesAtAncient >= 2 then
		local why, seenWhy, conflict
		local seenLane
		seenLane, seenWhy = BaseThreatLane(gameState.team, threatLane)
		baseLane, why, conflict = DefendLaneRules.ChooseBaseLane(assignedLane, seenLane)
		if why == "seen" then
			why = seenWhy
		end
		-- why=creeps-at-ancient: the base rim's creeps moved this bot off its current defend lane (#294, 1c4f294 56:00).
		local conflictWhy = why == "assigned" and assignedWhy or why
		if conflictWhy == "creeps-at-ancient" then
			conflict = true
		end
		if conflict and DotaTime() >= (bot._baseLaneConflictLogAt or -999) and not Fu.IsMeepoClone(bot) then
			bot._baseLaneConflictLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s base-lane-conflict own=%s(%s) assigned=%s fixed=%s why=%s hg=%d anc=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(laneNames[seenLane]),
					tostring(seenWhy),
					tostring(laneNames[assignedLane]),
					tostring(laneNames[baseLane]),
					tostring(conflictWhy),
					enemiesOnHG or 0,
					enemiesAtAncient or 0
				)
			)
		end
		if baseLane ~= nil and lane ~= baseLane then
			if DotaTime() >= (bot._baseLaneLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._baseLaneLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s base-lane=%s(%s) d8lane=%s hg=%d anc=%d skip=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(laneNames[baseLane]),
						why,
						tostring(laneNames[threatLane]),
						enemiesOnHG or 0,
						enemiesAtAncient or 0,
						tostring(laneNames[lane])
					)
				)
			end
			return DefNone(bot, "base-other-lane")
		end
		if baseLane ~= nil and baseLane ~= threatLane then
			-- The defend location and the lane to defend follow the threatened lane.
			bot.laneToDefend = baseLane
		end
	end
	local baseDefenseActive = isBaseDefenseActive()
	if ourAncient then
		if enemiesAtAncient >= 1 then
			baseDefenseUntil = DotaTime() + baseDefenseSeconds
		elseif baseDefenseActive then
			local weightedEnemies = getWeightedEnemyCount(ourAncient:GetLocation(), ancientThreatRadius)
			if weightedEnemies >= 2 then
				baseDefenseUntil = DotaTime() + 1.5
			end
		end
	end
	if baseFloor.active and baseFloor.forceLoc then
		defendState.defendLoc = baseFloor.forceLoc
	elseif baseDefenseActive and ourAncient and lane == threatLane then
		defendState.defendLoc = Fu.AdjustLocationWithOffsetTowardsFountain(ourAncient:GetLocation(), 300)
	end
	if baseDefenseActive then
		if lane ~= threatLane and not lastStand then
			bot._defendDesireHalved = true
		end
	else
		if Fu.Utils.GetLocationToLocationDistance(gameState.teamFountainTpPoint, defendState.defendLoc) < 3000 then
			local enemyLaneFront = laneState.enemyLaneFronts[lane]
			local enemiesNearFront = Fu.GetLastSeenEnemiesNearLoc(enemyLaneFront, 1600)
			local alliesNearFront = Fu.GetAlliesNearLoc(enemyLaneFront, 1600)
			if
				GetUnitToLocationDistance(bot, enemyLaneFront) > bot:GetAttackRange()
				and #enemiesNearFront <= #alliesNearFront + 1
			then
				defendState.defendLoc = enemyLaneFront
			end
		end
	end
	Defend.Step("defend.building")
	defendState.distanceToLane[lane] = GetUnitToLocationDistance(bot, defendState.defendLoc)
	-- Read by nothing, but kept: Fu.WeAreStronger keeps one answer per bot for 0.5 s whatever the radius, so this call
	-- decides what other callers read. Its own PR fixes that first (maintainer, 2026-12-25; #13).
	defendState.weAreStronger = Fu.WeAreStronger(bot, 2500)
	local position = Fu.GetPosition(bot)
	local isAssignedLane = bot:GetAssignedLane() == lane
	if
		not isAssignedLane and position == 1 and gameState.isLaningPhase
		or Fu.IsDoingRoshan(bot) and #Fu.GetAlliesNearLoc(Fu.GetCurrentRoshanLocation(), 2800) >= 3
		or Fu.IsDoingTormentor(bot)
			and (#Fu.GetAlliesNearLoc(Fu.GetTormentorLocation(team), 1600) >= 2 or #Fu.GetAlliesNearLoc(
				Fu.GetTormentorWaitingLocation(team),
				2500
			) >= 2)
			and enemiesAtAncient == 0
	then
		return DefNone(bot, "roshan-tormentor")
	end
	local building, healthScore, tier = unpack(Defend.GetFurthestBuildingOnLane(lane))
	if not isAliveBuilding(building) then
		return DefNone(bot, "no-building")
	end
	if tier >= 4 and ourAncient and ourAncient:IsAlive() and enemiesAtAncient >= 2 then
		bot._defendWhy = "ancient-heroes"
		if lastStand then
			bot._defendWhy = "ancient-last-stand"
			return lastStandDesire
		end
		if outnumbered then
			return outnumberedDesire
		end
		return lane == threatLane and maxDefendDesire or maxDefendDesire * 0.7
	end
	local distanceToBuilding = GetUnitToUnitDistance(bot, building)
	local walkTime = distanceToBuilding / math.max(1, bot:GetCurrentMovementSpeed())
	local tpScroll = Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll")
	local canTp = Fu.CanCastAbility(tpScroll)
	local canFurionTeleport = Fu.CanCastAbility(bot:GetAbilityByName("furion_teleportation"))
	local canKeenTeleport = Fu.CanCastAbility(bot:GetAbilityByName("tinker_keen_teleport"))
	-- #388 (live game 188): a bot the defend forecast sent walks in time when its walk is within the enemy's take time
	-- (DefendForecast.SentWalkReach), not only within 11s; Lion (eta=16 against theirTake=18-26) was left farming.
	local canReach = canTp
		or canFurionTeleport
		or canKeenTeleport
		or walkTime <= 11
		or DefendForecast.SentWalkReach(bot, lane, walkTime)
	local shouldDefend = Defend.ShouldDefend(bot, building, 1600)
	-- Creeps alone on our high ground (T3 or deeper, no enemy hero near). Any hero already
	-- there clears it; if nobody is, the closest support or anyone within 4000 comes. The
	-- old rule counted a creep as 0.2 (a 5-creep wave read as 1, needed 2) and only sent a
	-- support while no ally was near, itself included, so he arrived, quit, and came back.
	-- The wave counts from HG_WAVE_RADIUS (2600) out, not when it reaches the building, so a
	-- hero has time to walk there.
	if tier >= 3 and not baseFloor.active then
		local hgLoc = building:GetLocation()
		local hgRadius = Fu.Utils.HG_WAVE_RADIUS or 2600
		-- #53: this lane's creeps only (LaneThreat: each creep counts for the lane whose path it is nearest; the base
		-- creeps for a lane down to the T4s). Utils.CountHighGroundWave split them by the nearest T3 still standing.
		local hgCreeps = LaneThreat(lane)
		if hgCreeps >= 2 and #Fu.GetLastSeenEnemiesNearLoc(hgLoc, hgRadius) == 0 then
			local myDist = GetUnitToLocationDistance(bot, hgLoc)
			local others = #Fu.Utils.GetAllyIdsInTpToLocation(hgLoc, 2500)
			for _, ally in ipairs(Fu.GetAlliesNearLoc(hgLoc, 2500)) do
				if ally ~= bot then
					others = others + 1
				end
			end
			-- Rank among the living allied heroes by distance to the wave (1 = closest).
			local rank = 1
			for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if
					ally ~= bot
					and ally:IsAlive()
					and not ally:IsIllusion()
					and GetUnitToLocationDistance(ally, hgLoc) < myDist
				then
					rank = rank + 1
				end
			end
			-- A big wave (6+) or one already at the T4s / Ancient: 0.85, above farm, Roshan and
			-- rune (game 020, 64:23-64:40: 7-12 creeps on the Dire high ground with one T4 left,
			-- the only defender got 0.5 and every Dire hero stayed on attack, Roshan or farm).
			-- With nobody near, the closest ally always counts; with 8+ creeps the second
			-- closest comes too.
			local severe = hgCreeps >= 6 or tier >= 4
			local desire = severe and 0.85 or 0.5
			-- #388: the closest support by arrival time, or a wave clearer within a few seconds of it (LonePick).
			-- Game 242: only a bot the base assignment lets come (this rim's own, or one with no rim and no forecast
			-- send elsewhere); read before the distance checks, so a free pick always keeps its desire through the
			-- assignment's cut (why=hg-lone, BASE_ASSIGN_KEEP).
			local lonePick, lonePool = false, nil
			if others == 0 then
				lonePick, lonePool =
					DefendForecast.LonePick(bot, hgLoc, { 4, 5, 3 }, "hg-creeps", BaseAssignment(), lane)
			end
			-- Game 257: a bot no longer the free pick here (another was named, or an ally is at the spot) drops the
			-- pick it held for the heroes-near read (DefendForecast.LoneHeroesKeep).
			if not (lonePick and lonePool == "free") then
				DefendForecast.LoneDrop(bot, lane)
			end
			if
				myDist <= 2500
				or others == 0 and (lonePick or myDist <= 4000 or rank == 1)
				or hgCreeps >= 8 and others <= 1 and rank <= 2
			then
				bot._defendWhy = severe and "hg-creeps-big" or "hg-creeps"
				if lonePick and lonePool == "free" then
					bot._defendWhy = DefendForecast.LoneKeep(bot, lane, desire, myDist) or bot._defendWhy
				end
				return desire
			end
		end
	end
	if not shouldDefend and baseLane == nil then
		local enemiesNearBuilding = Fu.GetLastSeenEnemiesNearLoc(building:GetLocation(), 1200)
		if
			not canReach and #enemiesNearBuilding == 0
			or #enemiesNearBuilding == 0 and #Fu.GetAlliesNearLoc(building:GetLocation(), 1600) >= 1
		then
			return DefNone(bot, "no-threat")
		end
	end
	Defend.Step("defend.counts")
	local defendLocation = isAliveBuilding(building) and building:GetLocation()
		or GetLaneFrontLocation(ourTeam, lane, 0)
	local enemiesNearDefendLoc = Fu.GetLastSeenEnemiesNearLoc(defendLocation, 2500)
	local rawAlliesNearDefendLoc = Fu.GetAlliesNearLoc(defendLocation, 2500)
	-- A human who is not within PRESENT_RADIUS of the tower is not a defender here (#303): the bots must not count on them.
	local alliesNearDefendLoc = Fu.TeamGroup.PresentList(rawAlliesNearDefendLoc, defendLocation)
	if #alliesNearDefendLoc ~= #rawAlliesNearDefendLoc then
		Fu.TeamGroup.Log(bot, "count", "far-human", {
			{ "lane", tostring(laneNames[lane]) },
			{ "tier", tier },
			{ "raw_allies", #rawAlliesNearDefendLoc },
			{ "present_allies", #alliesNearDefendLoc },
			{ "humans_far", #rawAlliesNearDefendLoc - #alliesNearDefendLoc },
			{ "why", "far-human" },
		})
	end
	local alliesComing = #alliesNearDefendLoc + #Fu.Utils.GetAllyIdsInTpToLocation(defendLocation, 2500)
	local position = Fu.GetPosition(bot)
	local distanceToDefendLoc = GetUnitToLocationDistance(bot, defendLocation)
	local hasTpScroll = Fu.CanCastAbility(Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll"))
	local isHighGround = tier >= 3
	if #enemiesNearDefendLoc == 0 and not baseFloor.active then
		if isHighGround and shouldDefend and alliesComing == 0 then
			local weightedEnemies = getWeightedEnemyCount(defendLocation, 1600)
			if weightedEnemies >= 2 then
				local closestPosition = getClosestPosition({ 4, 5, 3 }, defendLocation)
				if position == closestPosition then
					bot._defendWhy = "hg-creeps"
					return 0.4
				end
			end
		end
		return DefNone(bot, "no-heroes")
	end
	local neededDefenders = #enemiesNearDefendLoc + 2
	local missingDefenders = neededDefenders - alliesComing
	if isHighGround and #enemiesNearDefendLoc >= 3 and not baseFloor.active then
		local selfCount = (distanceToDefendLoc < 3000 or hasTpScroll) and 1 or 0
		local defenders = alliesComing + selfCount
		if #enemiesNearDefendLoc > defenders + 1 then
			local ancientLow = ourAncient and ourAncient:IsAlive() and gameState.ancientHP < 0.4
			if not ancientLow then
				bot._defendWhy = "outnumbered"
				return maxDefendDesire * 0.3
			end
		end
	end
	if missingDefenders <= 0 and not baseFloor.active then
		if distanceToDefendLoc > 2000 then
			return DefNone(bot, "far")
		end
	end
	local alliesNearCount = #alliesNearDefendLoc
	if alliesNearCount < 3 then
		if missingDefenders > 0 and missingDefenders < 5 then
			local closerAllies = 0
			-- #294 (maintainer 2026-12-23: "yes count for TP ready"): "closer" is by ETA, a ready TP counted
			-- (DefendSplit.Eta: walk, or a TP scroll / Boots of Travel when it saves 8s), not by distance alone.
			local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
			local myEta, myHow = DefendSplit.Eta(bot, defendLocation)
			local closerTp = 0
			do
				local i = 1
				while i <= #GetTeamPlayers(ourTeam) do
					local member = GetTeamMember(i)
					if
						member ~= nil
						and member:IsAlive()
						and member ~= bot
						and member:IsBot()
						and not member:IsIllusion()
					then
						local distance = GetUnitToLocationDistance(member, defendLocation)
						if distance > 2500 then
							local memberEta, memberHow = DefendSplit.Eta(member, defendLocation)
							if DefendSplit.Rules.CloserByEta(myEta, memberEta) then
								closerAllies = closerAllies + 1
								if memberHow ~= "walk" then
									closerTp = closerTp + 1
								end
							end
						end
					end
					i = i + 1
				end
			end
			if
				closerAllies >= missingDefenders
				and DotaTime() >= (bot._othersCloserLogAt or -999)
				and not Fu.IsMeepoClone(bot)
			then
				bot._othersCloserLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s others-closer lane=%s myEta=%.0f how=%s closer=%d closerTp=%d missing=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(laneNames[lane]),
						myEta,
						tostring(myHow),
						closerAllies,
						closerTp,
						missingDefenders
					)
				)
			end
			if closerAllies >= missingDefenders then
				return DefNone(bot, "others-closer")
			end
		end
	end
	if #enemiesNearDefendLoc >= 4 or alliesNearCount >= 3 then
	elseif not isHighGround then
		if distanceToDefendLoc > 4000 then
			for _, otherLane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
				do
					local continued
					repeat
						if otherLane == lane then
							continued = true
							break
						end
						local otherLaneFront = GetLaneFrontLocation(ourTeam, otherLane, 0)
						local otherLaneDistance = GetUnitToLocationDistance(bot, otherLaneFront)
						local enemiesNearOtherLane = Fu.GetLastSeenEnemiesNearLoc(otherLaneFront, 2500)
						if #enemiesNearOtherLane >= 1 and otherLaneDistance < distanceToDefendLoc - 1500 then
							return DefNone(bot, "closer-lane")
						end
						continued = true
					until true
					if not continued then
						break
					end
				end
			end
		end
	end
	if gameState.isLaningPhase and tier == 2 and #enemiesNearDefendLoc <= 1 and not baseFloor.active then
		local enemiesHealthy = true
		for _, enemyHero in ipairs(enemiesNearDefendLoc) do
			if Fu.IsValidHero(enemyHero) and Fu.GetHP(enemyHero) < 0.8 then
				enemiesHealthy = false
				break
			end
		end
		if enemiesHealthy and Fu.GetHP(bot) > 0.8 then
			return DefNone(bot, "laning-safe")
		end
	end
	Defend.Step("defend.lane")
	local defendDesire = RemapValClamped(GetDefendLaneDesire(lane), 0, 1, 0, 0.7)
	local defendingOtherLane = isDefendingOtherLane(bot, lane)
	if tier <= 1 then
		if defendingOtherLane then
			return DefNone(bot, "defending-other")
		end
		-- #388: given up (DefendForecast.TowerLow) only against a hero push: an enemy hero at the tower under 25% HP, under
		-- 10% while our Glyph is ready; creeps alone never (maintainer, live game 137). A tower the forecast contests (we
		-- are as many as they are, DefendForecast.Contested) is not given up for its HP; a bot that cannot reach it in
		-- time still is (why=contest-no-reach).
		local towerLow = isAliveBuilding(building) and DefendForecast.TowerLow(building)
		if towerLow and DefendForecast.Contested(lane, tier) then
			if not canReach then
				return DefNone(bot, "contest-no-reach")
			end
		elseif towerLow or not canReach then
			return DefNone(bot, "tower-low-or-no-tp")
		end
	elseif tier == 2 then
		if defendingOtherLane then
			return DefNone(bot, "defending-other")
		end
		-- #388: given up (DefendForecast.TowerLow) only against a hero push: an enemy hero at the tower under 25% HP, under
		-- 10% while our Glyph is ready; creeps alone never (maintainer, live game 137). A tower the forecast contests (we
		-- are as many as they are, DefendForecast.Contested) is not given up for its HP; a bot that cannot reach it in
		-- time still is (why=contest-no-reach).
		local towerLow = isAliveBuilding(building) and DefendForecast.TowerLow(building)
		if towerLow and DefendForecast.Contested(lane, tier) then
			if not canReach then
				return DefNone(bot, "contest-no-reach")
			end
		elseif towerLow or not canReach then
			return DefNone(bot, "tower-low-or-no-tp")
		end
		defendDesire = defendDesire * 3
	else
		defendDesire = defendDesire * 5
	end
	bot._defendWhy = "lane"
	if baseFloor.active then
		if baseFloor.floor > defendDesire then
			bot._defendWhy = "base-floor"
		end
		defendDesire = math.max(defendDesire, baseFloor.floor)
	end
	if (#enemiesNearDefendLoc >= 4 or alliesNearCount >= 3) and not outnumbered then
		defendDesire = math.max(defendDesire, maxDefendDesire)
	end
	pingForDefense(bot, lane, defendDesire, building, tier, alliesComing, #enemiesNearDefendLoc)
	if defendDesire > maxDefendDesire * 0.8 then
		Fu.Utils.GameStates = Fu.Utils.GameStates or {}
		Fu.Utils.GameStates.recentDefendTime = DotaTime()
	end
	local laneDesires = bot.DefendLaneDesire
	laneDesires[lane] = defendDesire
	local topDesire = laneDesires[Lane.Top] or 0
	local midDesire = laneDesires[Lane.Mid] or 0
	local botDesire = laneDesires[Lane.Bot] or 0
	local maxDesire = math.max(topDesire, midDesire, botDesire)
	if maxDesire < 0.1 then
		bot.laneToDefend = nil
	else
		bot.laneToDefend = topDesire >= midDesire and topDesire >= botDesire and Lane.Top
			or (midDesire >= botDesire and Lane.Mid or Lane.Bot)
	end
	if distanceToDefendLoc < 1200 and not baseFloor.active then
		defendDesire = math.min(defendDesire, 0.55)
	end
	if distanceToDefendLoc < 900 and not baseFloor.active then
		local nearbyEnemies = Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 1200)
		if #nearbyEnemies > 0 then
			defendDesire = defendDesire * 0.5
		end
	end
	if bot._defendDesireHalved then
		defendDesire = defendDesire * 0.5
		bot._defendDesireHalved = false
	end
	do
		local topDistance = GetUnitToLocationDistance(bot, laneState.laneFronts[Lane.Top])
		local midDistance = GetUnitToLocationDistance(bot, laneState.laneFronts[Lane.Mid])
		local botDistance = GetUnitToLocationDistance(bot, laneState.laneFronts[Lane.Bot])
		local closestLane = Lane.Mid
		if topDistance < midDistance and topDistance < botDistance then
			closestLane = Lane.Top
		elseif botDistance < midDistance and botDistance < topDistance then
			closestLane = Lane.Bot
		end
		if closestLane == lane and defendDesire > 0 and defendDesire < 0.35 then
			defendDesire = math.max(0.05, defendDesire)
		end
	end
	return math.min(math.max(defendDesire, 0), lastStand and lastStandDesire or maxDefendDesire)
end
localizationLoaded, Localization = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
if not localizationLoaded then
	Localization = {
		Get = function(key)
			return "Defend here!"
		end,
	}
end
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local FarmDefend = require(GetScriptDirectory() .. "/lib/systems/farm_defend")
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
local defendRadius = 1600
maxDefendDesire = 0.6
ancientThreatRadius = 2600
baseDefenseSeconds = 4
enemyCountCacheSeconds = 0.35
lastSeenSeconds = 5
ourTeam = GetTeam()
threatLaneLock = { lane = Lane.Mid, ["until"] = -1 }
baseDefenseUntil = -1
travelBootsDefenderTime = 0
enemyCountCache = {}
stateCacheSeconds = 0.5
gameStateCache = nil
laneStateCache = nil
unitListCache = nil
local MODE_NAMES = nil
local function ModeName(mode)
	if MODE_NAMES == nil then
		MODE_NAMES = {}
		for _, name in ipairs({
			"NONE",
			"LANING",
			"ATTACK",
			"ROAM",
			"RETREAT",
			"SECRET_SHOP",
			"SIDE_SHOP",
			"PUSH_TOWER_TOP",
			"PUSH_TOWER_MID",
			"PUSH_TOWER_BOT",
			"DEFEND_TOWER_TOP",
			"DEFEND_TOWER_MID",
			"DEFEND_TOWER_BOT",
			"ASSEMBLE",
			"TEAM_ROAM",
			"FARM",
			"DEFEND_ALLY",
			"EVASIVE_MANEUVERS",
			"ROSHAN",
			"ITEM",
			"WARD",
			"RUNE",
			"OUTPOST",
		}) do
			local id = _G ~= nil and _G["BOT_MODE_" .. name] or nil
			if id ~= nil then
				MODE_NAMES[id] = string.lower(name)
			end
		end
	end
	return MODE_NAMES[mode] or tostring(mode)
end
-- [SHy-DEFEND]: every 5s per bot while our base is being hit. One line holds all
-- three lane desires with the reason each one came out, plus what the bot is doing.
local function LogBaseDefense(bot, defendLane, desire, why, gameState)
	bot._defendLaneDesire = bot._defendLaneDesire or {}
	bot._defendLaneWhy = bot._defendLaneWhy or {}
	bot._defendLaneDesire[defendLane] = desire
	bot._defendLaneWhy[defendLane] = why
	local now = DotaTime()
	-- Checked at most once a second (#52): the line prints at most every 5s, but until it printed the threat and
	-- high-ground wave reads below (every enemy creep, once per high-ground building) ran on every defend desire of
	-- all three lanes. The lane desires above are still stored on every call.
	if now < (bot._defendLogAt or -999) or now < (bot._defendLogCheckAt or -999) or Fu.IsMeepoClone(bot) then
		return
	end
	bot._defendLogCheckAt = now + 1
	local threat = ReadBaseThreat(gameState)
	local hgBuilding, hgCreeps = Fu.Utils.HighGroundCreepWaveNear(bot, 30000)
	if not threat.exposed and hgBuilding == nil then
		return
	end
	bot._defendLogAt = now + 5
	local function lane(id)
		return string.format("%.2f(%s)", bot._defendLaneDesire[id] or 0, bot._defendLaneWhy[id] or "-")
	end
	local ourAncient = gameState.ourAncient
	local ok, modeDesire = pcall(function()
		return bot:GetActiveModeDesire()
	end)
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s %s mode=%s/%.2f dist=%d top=%s mid=%s bot=%s anc=%.2f creeps=%d heroes=%d hg=%d hgcreeps=%d t4=%d hp=%.2f",
			now,
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""),
			ModeName(bot:GetActiveMode()),
			ok and type(modeDesire) == "number" and modeDesire or -1,
			ourAncient ~= nil and math.floor(GetUnitToUnitDistance(bot, ourAncient)) or -1,
			lane(Lane.Top),
			lane(Lane.Mid),
			lane(Lane.Bot),
			threat.ancHP,
			threat.creeps,
			threat.heroes,
			threat.hg,
			hgCreeps or 0,
			threat.t4,
			Fu.GetHP(bot)
		)
	)
end
local defendModeLane = {
	[BotMode.DefendTowerTop] = Lane.Top,
	[BotMode.DefendTowerMid] = Lane.Mid,
	[BotMode.DefendTowerBot] = Lane.Bot,
}
function Defend.GetDefendDesire(bot, lane)
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not stringIncludes(bot:GetUnitName(), "hero")
		or bot:IsIllusion()
	then
		return BotModeDesire.None
	end
	Defend.Step("defend.entry")
	bot._defendWhy = "?"
	-- Refresh the base-siege latch every think (farm and the TP rules read it), also when the
	-- helper returns early.
	Defend.GetBaseSiege()
	-- A human's defend order (#222, bots/lib/systems/human_orders.lua: `!def top`, a ping on our building or on an
	-- enemy wave coming to it): before the group cap below.
	local orderDesire = HumanOrders.DefendDesire(bot, lane)
	if orderDesire ~= nil then
		bot._defendWhy = "order"
		bot.laneToDefend = lane
		bot.defendDesire = orderDesire
		return orderDesire
	end
	local desire = math.min(Defend.GetDefendDesireHelper(bot, lane), 1)
	Defend.Step("defend.after")
	local why = bot._defendWhy or "?"
	local defendLoc = getDefendState(bot).defendLoc or GetLaneFrontLocation(ourTeam, lane, 0)
	local alliesNearDefendLoc = Fu.GetAlliesNearLoc(defendLoc, 2000)
	local enemiesNearDefendLoc = Fu.GetEnemiesNearLoc(defendLoc, 2000)
	local isStrongGroup = #alliesNearDefendLoc >= 3
		and #enemiesNearDefendLoc >= 1
		and #alliesNearDefendLoc > #enemiesNearDefendLoc
		and Fu.WeAreStronger(bot, 2500)
	if isStrongGroup and desire < 0.9 then
		if desire > 0.55 then
			why = why .. "+group-cap"
		end
		desire = math.min(desire, 0.55)
	end
	-- A "skirmish cut" stood here until 2026-12-25 (#13): desire x 0.35 with an enemy hero within 1200 and no base
	-- threat. It never applied: it walked the player ids of Fu.GetLastSeenEnemiesNearLoc as heroes, so
	-- Fu.IsValidHero was false for each of them. The idea is parked in #568.
	local gameState = getGameState()
	-- Don't call a defence the team is already holding. Game 038, 17:50: "They're pushing bot!" while four of
	-- ours were at the bottom T2 winning 4v1.
	local defenceHeld = false
	if desire >= 0.5 and (bot._lastDefendChatDesire or 0) < 0.5 then
		local front = GetLaneFrontLocation(ourTeam, lane, 0)
		local alliesAtFront = Fu.GetAlliesNearLoc(front, 1600) or {}
		local enemiesAtFront = Fu.GetLastSeenEnemiesNearLoc(front, 1600) or {}
		if #alliesAtFront >= 2 and #alliesAtFront > #enemiesAtFront then
			defenceHeld = true
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s chat-skip why=already-held lane=%s allies=%d enemies=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(lane),
					#alliesAtFront,
					#enemiesAtFront
				)
			)
		end
	end
	if desire >= 0.5 and (bot._lastDefendChatDesire or 0) < 0.5 and not defenceHeld then
		if FarmDefend.ClaimDecisionChat("defend_commit") then
			local chatKey = lane == Lane.Top and "say_defend_top"
				or (lane == Lane.Mid and "say_defend_mid" or "say_defend_bot")
			-- #53, game 068 41:40: "Defend mid!" while bottom pushed; both lanes were down to the T4s. A lane whose
			-- furthest building is a T4 or the Ancient is a base defence.
			local _, chatTier = LaneBuilding(lane)
			if gameState.enemiesAtAncient >= 1 or gameState.enemiesOnHG >= 1 or chatTier >= 4 then
				chatKey = "say_base_defend"
			end
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s defend-chat key=%s lane=%s tier=%d heroesAtAnc=%d hg=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					chatKey,
					tostring(laneNames[lane]),
					chatTier,
					gameState.enemiesAtAncient or 0,
					gameState.enemiesOnHG or 0
				)
			)
			local chatLines = Localization.Get(chatKey)
			if type(chatLines) == "table" and #chatLines > 0 then
				ChatRules.SayDecision(bot, chatLines[RandomInt(1, #chatLines)], chatKey)
			elseif type(chatLines) == "string" then
				ChatRules.SayDecision(bot, chatLines, chatKey)
			end
		end
	end
	bot._lastDefendChatDesire = desire
	bot.defendDesire = desire
	LogBaseDefense(bot, lane, desire, why, gameState)
	return desire
end
function Defend.OnEnd() end
-- #53, game 066 81:41-81:55: Elder Titan defended the bottom high ground (11-21 creeps) until the base-lane gate let
-- go for a moment; mid (8 creeps) then read 0.85 against bottom's 0.37, the engine switched him to mid, and he TP'd
-- to the far end of the map. A defender keeps the lane whose defend mode it is in (and for 10s after it leaves that
-- mode) unless another lane is clearly worse (DefendLaneRules.KeepLane); that lane is capped just below the held one.
-- Compares the final desires (after the group cap), so it wraps Defend.GetDefendDesire.
local function HoldDefendLane(bot, lane, desire, reason)
	local now = DotaTime()
	local activeLane = defendModeLane[bot:GetActiveMode()]
	if activeLane ~= nil then
		bot._defendHeldLane, bot._defendHeldAt = activeLane, now
	elseif bot._defendHeldLane ~= nil and now - (bot._defendHeldAt or -999) > DefendLaneRules.HOLD_SECONDS then
		bot._defendHeldLane = nil
	end
	bot._defendLaneRead = bot._defendLaneRead or {}
	bot._defendLaneRead[lane] = { desire = desire, at = now }
	local heldLane = bot._defendHeldLane
	if heldLane == nil or heldLane == lane or desire <= 0 then
		return desire
	end
	local heldRead = bot._defendLaneRead[heldLane]
	if heldRead == nil or now - heldRead.at > 1 or desire < heldRead.desire then
		return desire
	end
	local heldCreeps, heldFront, heldTier = LaneThreat(heldLane)
	local otherCreeps, otherFront, otherTier = LaneThreat(lane)
	local heldHp = LaneBuilding(heldLane)
	local otherHp = LaneBuilding(lane)
	local held = {
		desire = heldRead.desire,
		creeps = heldCreeps,
		heroes = #Fu.GetLastSeenEnemiesNearLoc(heldFront, DefendLaneRules.ThreatRadius(heldTier)),
		hp = heldHp,
		tier = heldTier,
	}
	local other = {
		desire = desire,
		creeps = otherCreeps,
		heroes = #Fu.GetLastSeenEnemiesNearLoc(otherFront, DefendLaneRules.ThreatRadius(otherTier)),
		hp = otherHp,
		tier = otherTier,
		why = reason,
	}
	local keep, why = DefendLaneRules.KeepLane(held, other, now - (bot._defendHeldAt or -999))
	local decision = why
	if (decision ~= bot._lanePickLast or now >= (bot._lanePickLogAt or -999)) and why ~= "no-held" then
		bot._lanePickLast = decision
		bot._lanePickLogAt = now + 5
		-- Numbers in chose/other order (game 069: they were held/other, so after a switch they read swapped).
		local chose, rest, choseLane, restLane, choseFront = held, other, heldLane, lane, heldFront
		if not keep then
			chose, rest, choseLane, restLane, choseFront = other, held, lane, heldLane, otherFront
		end
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s lane-pick chose=%s other=%s held=%s myDist=%d threat=%d/%d heroes=%d/%d hp=%.2f/%.2f tier=%d/%d desire=%.2f/%.2f otherWhy=%s why=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[choseLane]),
				tostring(laneNames[restLane]),
				tostring(laneNames[heldLane]),
				math.floor(GetUnitToLocationDistance(bot, choseFront)),
				chose.creeps,
				rest.creeps,
				chose.heroes,
				rest.heroes,
				chose.hp,
				rest.hp,
				chose.tier,
				rest.tier,
				chose.desire,
				rest.desire,
				tostring(reason),
				decision
			)
		)
	end
	if keep then
		return math.max(0, heldRead.desire - 0.05)
	end
	return desire
end
-- #53: in a base defence (BaseAssignment) a bot defends only the rim it was given: that lane's defend mode reads at
-- least 0.7 (0.85 for 6+ creeps or a siege / mega creep) while its wave is alive, every other base lane 0. A bot no rim
-- needs reads 0 on the base lanes and leaves the defence for farm or push. Urgent reasons (group-up, heroes at the
-- Ancient, the last stand, a human ping) and lanes with a standing T3 or a T1 / T2 are left alone. Enemy heroes at a
-- rim pull every bot there, at the desire the defend rules gave (outnumbered rules as before).
-- A human's defend order (`order`, #294, game 095 t=4038: Weaver's forced mid defence went 0.97->0.00 base-not-needed
-- one second in) keeps its lane for the order's time.
-- #388 (game 242): the lone pick of a bot the assignment left free (hg-lone, DefendForecast.LonePick pool=free) keeps
-- its high-ground creep desire; base-not-needed zeroed it and the named bot never came.
local BASE_ASSIGN_KEEP = {
	["group-up"] = true,
	["ancient-heroes"] = true,
	["ancient-last-stand"] = true,
	ping = true,
	order = true,
	["hg-lone"] = true,
}
-- Cuts the floor never lifts (they may still be zeroed for another lane): outnumbered by enemy heroes, and a siege
-- group-up on another lane.
local BASE_ASSIGN_NO_RAISE = { ["hg-outnumbered"] = true, outnumbered = true, ["group-up-other-lane"] = true }
-- [SHy-DEFEND] rim-early: this bot's ETA to its early rim against the wave's (walk, or TP when ready and faster).
local function EarlyStart(bot, rimLane, rim)
	local tp = Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll")
	local myEta, via = DefendLaneRules.DefenderEta(
		GetUnitToLocationDistance(bot, rim.loc),
		bot:GetCurrentMovementSpeed(),
		Fu.CanCastAbility(tp),
		rim.tpWalk
	)
	-- #165, game 138: once started, the bot keeps going until the wave arrives or the rim clears
	-- (DefendLaneRules.StartEarlyLatched). startAgo: on start=true, seconds since it started; on start=false, seconds
	-- since its last start for this lane (999: none).
	local now = DotaTime()
	local prior = bot._rimEarlyLatch
	local start, held, latch = DefendLaneRules.StartEarlyLatched(prior, rimLane, rim.waveEta, myEta, now)
	bot._rimEarlyLatch = latch
	local key = tostring(rimLane) .. "|" .. tostring(start) .. "|" .. tostring(held) .. "|" .. via
	if key ~= bot._rimEarlyKey or now >= (bot._rimEarlyLogAt or -999) then
		bot._rimEarlyKey = key
		bot._rimEarlyLogAt = now + 5
		local startAgo = 999
		if latch ~= nil then
			startAgo = now - latch.since
		elseif prior ~= nil and prior.lane == rimLane and prior.seen ~= nil then
			startAgo = now - prior.seen
		end
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s rim-early lane=%s waveEta=%.0f myEta=%.0f via=%s start=%s held=%s startAgo=%.1f next=%d nextOurs=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[rimLane] or rimLane),
				rim.waveEta or -1,
				myEta,
				via,
				tostring(start),
				held and "on" or "off",
				startAgo,
				rim.waveCreeps or 0,
				rim.waveAllied or 0
			)
		)
	end
	return start
end
local function BaseAssignDesire(bot, lane, desire, why)
	if BASE_ASSIGN_KEEP[why or ""] or bot:IsIllusion() or not bot:IsHero() or not IsBaseLane(lane) then
		return desire
	end
	local assignment = BaseAssignment()
	if not assignment.active then
		return desire
	end
	local rimLane = assignment.assign[bot:GetPlayerID()]
	local result, reason = desire, why
	local idle = false
	-- The zone's sweep state with a zone creep within HG_SWEEP_REACH of this bot (#294, maintainer 2026-12-19): the
	-- floor on its defend lane (RimModeLane) even when its own rim is idle; the bot sweeps the zone creeps.
	local hg = assignment.hg
	local sweepFloor = hg ~= nil
		and hg.creeps > 0
		and DefendLaneRules.HgSweepHolds(hg.mode, hg.botNear[bot:GetPlayerID()])
	if rimLane == nil then
		result, reason = 0, "base-not-needed"
	elseif RimModeLane(bot, rimLane) ~= lane then
		result, reason = 0, "base-assigned-other"
	else
		local rim = assignment.rims[rimLane]
		-- An early rim (the next wave still on its way): raise only once this bot would reach the rim with or just
		-- after the wave (DefendLaneRules.StartEarly), not as soon as the wave is seen. With 3+ enemy heroes walking up
		-- behind it (#294) the rim's bots go now, together, instead of each timing its own walk to the wave.
		local start = rim ~= nil
			and (
				rim.why ~= "early"
				or (rim.heroesOnWay or 0) >= DefendLaneRules.RIM_GROUP_HEROES
				or EarlyStart(bot, rimLane, rim)
			)
		-- An idle rim (need 0, no wave or hero there) gives no floor unless the next wave is in this bot's early-start
		-- window (DefendLaneRules.RimIdleFloor, #294 live game on b6e489d, 30:15): the bot reads the normal desire.
		if start and rim.alive and DefendLaneRules.RimIdle(rim) and not sweepFloor then
			local myEta = DefendLaneRules.DefenderEta(
				GetUnitToLocationDistance(bot, rim.loc),
				bot:GetCurrentMovementSpeed(),
				false,
				nil
			)
			start = DefendLaneRules.RimIdleFloor(rim, myEta)
			idle = not start and desire < 0.7
		end
		local floor = nil
		if start and rim.alive and rim.why ~= "heroes" then
			floor = (rim.enemyNear >= 6 or rim.siege) and 0.85 or 0.7
		end
		if sweepFloor then
			floor = math.max(floor or 0, (hg.creeps >= 6 or hg.big) and 0.85 or 0.7)
		end
		if floor ~= nil and not BASE_ASSIGN_NO_RAISE[why or ""] then
			if floor > desire then
				result, reason = floor, "base-assign"
			end
		elseif
			rimLane == "base"
			and assignment.loneHold ~= nil
			and assignment.loneHold[bot:GetPlayerID()] ~= nil
			and not BASE_ASSIGN_NO_RAISE[why or ""]
			and desire < 0.7
		then
			-- Held off a rim 3+ enemy heroes walk to (#294): wait at the T4s for the others, not farm into them.
			result, reason = 0.7, "lone-hold"
		end
	end
	-- The kill window's rim floor (basePushWindow.Floor, #400), applied after the rim block above rather than inside it
	-- (the block is #294's; one edit place each keeps the two PRs from conflicting). Once per read: on the floor the
	-- block gave, or, when the block left the desire alone (its floor did not beat it), on the plain rim floor under the
	-- block's own conditions, so the window can still lift the bot above that desire. A rim with no threat (why nil) gets
	-- no window floor of its own (#294: an idle rim gives no floor).
	local ranBlock = rimLane ~= nil
		and reason ~= "base-not-needed"
		and reason ~= "base-assigned-other"
		and reason ~= "lone-hold"
	local windowRim = ranBlock and assignment.rims[rimLane] or nil
	local blockRaised = reason == "base-assign" and result ~= desire
	local blockSkipped = result == desire and reason == why
	if
		windowRim ~= nil
		and windowRim.alive
		and windowRim.why ~= "heroes"
		and not BASE_ASSIGN_NO_RAISE[why or ""]
		and (
			blockRaised
			or blockSkipped
				and windowRim.why ~= nil
				and (windowRim.why ~= "early" or EarlyStart(bot, rimLane, windowRim))
		)
	then
		local plainFloor = blockRaised and result or (windowRim.enemyNear >= 6 or windowRim.siege) and 0.85 or 0.7
		local windowFloor = basePushWindow.Floor(bot, rimLane, windowRim, plainFloor)
		if windowFloor > result then
			result, reason = windowFloor, "base-assign"
		end
	end
	bot._defendWhy = reason
	-- Throttled per lane: the three lanes' reads of one think give different reasons.
	-- why=base-idle: the floor an idle rim did not give (desire unchanged).
	-- why=hg-sweep: the floor came with the zone's sweep state.
	local sweepRaised = sweepFloor and reason == "base-assign"
	local key = tostring(rimLane)
		.. "|"
		.. tostring(reason)
		.. (idle and "|idle" or "")
		.. (sweepRaised and "|sweep" or "")
	bot._baseAssignLog = bot._baseAssignLog or {}
	local last = bot._baseAssignLog[lane] or {}
	if (result ~= desire or idle) and (key ~= last.key or DotaTime() >= (last.at or -999)) then
		bot._baseAssignLog[lane] = { key = key, at = DotaTime() + 5 }
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s base-desire lane=%s rim=%s desire=%.2f->%.2f why=%s was=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				tostring(laneNames[rimLane] or rimLane or "none"),
				desire,
				result,
				idle and "base-idle" or sweepRaised and "hg-sweep" or reason,
				tostring(why)
			)
		)
	end
	return result
end
-- #53, game 069: 5 of 10 T1 / T2 that fell had no lane-* line for that lane in the 30s before. Diagnostic: a T1 / T2
-- losing HP with no ally within 1600 prints why nobody came: each living bot's mode and its final defend desire for
-- that lane with the reason (dead, roshan, defend-other, desire below the mode, cut by a defend rule).
-- [SHy-DEFEND] tower-undefended lane= tier= hp= creeps= heroes= why=<class:count,...> bots=<hero:mode/desire(why),...>
-- (once a second for the team, each lane at most every 10s).
local laneReads = {}
local undefended = { checkAt = -999, logAt = {}, hp = {} }
local function NoteLaneRead(bot, lane, desire, why)
	local id = bot:GetPlayerID()
	laneReads[id] = laneReads[id] or {}
	laneReads[id][lane] = { desire = desire, why = why, at = DotaTime() }
end
-- #165: this bot's last final defend desire for a lane (after the base assignment and the lane hold) and the rule
-- that gave it, when read within maxAge seconds; nil, nil otherwise. Farm reads it (FarmDefend.PingAnswer) to see
-- whether this bot's defend mode answers a defend call.
function Defend.LaneRead(bot, lane, maxAge)
	local read = (laneReads[bot:GetPlayerID()] or {})[lane]
	if read == nil or DotaTime() - read.at > (maxAge or 1) then
		return nil, nil
	end
	return read.desire, read.why
end
-- #294 split defence (bots/lib/systems/defend_split.lua): the team's base assignment of this second (active, assign =
-- { [player id] = rim lane }, rims = { [lane] = rim }, count = { [lane] = bots assigned }). Read only.
function Defend.BaseSummary()
	return BaseAssignment()
end
-- The fountain TP out (ability_item_usage_generic.lua) waits while our base needs this bot (DefendLaneRules.
-- FountainTpHold, #294 game 245 t=2004). Log: [SHy-TP] fountain-tp skip why=base-assigned|heroes-at-rim, every 5s.
function Defend.FountainTpHold(bot, landing)
	local assignment = BaseAssignment()
	local ancient = GetAncient(ourTeam)
	if not assignment.active or ancient == nil then
		return false
	end
	local rimLane = assignment.assign[bot:GetPlayerID()]
	local landDist = Fu.GetLocationToLocationDistance(landing, ancient:GetLocation())
	local why, lane, heroes = DefendLaneRules.FountainTpHold({
		landDist = landDist,
		rim = rimLane ~= nil and assignment.rims[rimLane] or nil,
		rims = assignment.rims,
	})
	if why == nil then
		return false
	end
	local now = DotaTime()
	if now >= (bot._fountainTpHoldLogAt or -999) then
		bot._fountainTpHoldLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s fountain-tp skip why=%s lane=%s heroes=%d assigned=%s landDist=%d to=%.0f,%.0f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				tostring(laneNames[lane] or lane),
				heroes,
				tostring(laneNames[rimLane] or rimLane or "-"),
				math.floor(landDist),
				landing.x,
				landing.y
			)
		)
	end
	return true
end
local function CheckUndefended()
	local now = DotaTime()
	if now < undefended.checkAt then
		return
	end
	undefended.checkAt = now + 1
	for _, lane in ipairs(creepLaneIds) do
		local building, tier = LaneBuildingEntry(lane)
		if building ~= nil and tier <= 2 then
			local hp = building:GetHealth() / math.max(1, building:GetMaxHealth())
			local last = undefended.hp[lane]
			local losing = last ~= nil and last.unit == building and hp < last.hp
			undefended.hp[lane] = { unit = building, hp = hp }
			local location = building:GetLocation()
			if losing and now >= (undefended.logAt[lane] or -999) and #Fu.GetAlliesNearLoc(location, 1600) == 0 then
				undefended.logAt[lane] = now + 10
				local classes, order, bots = {}, {}, {}
				for i = 1, #GetTeamPlayers(ourTeam) do
					local member = GetTeamMember(i)
					if member ~= nil then
						local name = string.gsub(member:GetUnitName(), "npc_dota_hero_", "")
						local class, detail
						if not member:IsAlive() then
							class, detail = "dead", name .. ":dead"
						else
							local mode = member:GetActiveMode()
							local read = (laneReads[member:GetPlayerID()] or {})[lane]
							local desire = read ~= nil and now - read.at <= 2 and read.desire or nil
							local readWhy = read ~= nil and tostring(read.why) or "?"
							if mode == BotMode.Roshan then
								class = "roshan"
							elseif defendModeLane[mode] ~= nil then
								class = "defend-other"
							elseif desire ~= nil and desire > 0 then
								class = "below-" .. ModeName(mode)
							elseif desire ~= nil then
								class = "cut-" .. readWhy
							else
								class = "no-read"
							end
							detail = string.format(
								"%s:%s/%.2f(%s)",
								name,
								ModeName(mode),
								desire or -1,
								desire ~= nil and readWhy or "-"
							)
						end
						if classes[class] == nil then
							classes[class] = 0
							order[#order + 1] = class
						end
						classes[class] = classes[class] + 1
						bots[#bots + 1] = detail
					end
				end
				local why = {}
				for _, class in ipairs(order) do
					why[#why + 1] = class .. ":" .. classes[class]
				end
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s tower-undefended lane=%s tier=%d hp=%.2f creeps=%d heroes=%d why=%s bots=%s",
						now,
						ourTeam == TEAM_DIRE and "dire" or "radiant",
						tostring(laneNames[lane]),
						tier,
						hp,
						(LaneThreat(lane)),
						#Fu.GetLastSeenEnemiesNearLoc(location, 1600),
						table.concat(why, ","),
						table.concat(bots, ",")
					)
				)
			end
		end
	end
end
-- #294 split defence (game 242: `t=2711 dire tower-undefended lane=mid tier=1 hp=0.13 creeps=7 heroes=0
-- why=cut-push-group:5`): the bot the split sent to an open creep-only T1 / T2 lane while the team pushes reads at least
-- 0.7 on that lane (why=split-send, DefendSplit.SendDesire), over the push-group and no-heroes cuts above; its push and
-- Roshan desire stay under it (DefendSplit.PushDesire / RoshanYield). Wrapped before the base assignment and the lane
-- hold below, so they and the lane read see it.
do
	local getDefendDesire = Defend.GetDefendDesire
	local DefendSplit = nil
	Defend.GetDefendDesire = function(bot, lane)
		local desire = getDefendDesire(bot, lane)
		Defend.Step("defend.wrappers")
		if bot == nil or not bot:IsAlive() then
			return desire
		end
		DefendSplit = DefendSplit or require(GetScriptDirectory() .. "/lib/systems/defend_split")
		local ok, lifted = pcall(DefendSplit.SendDesire, bot, lane, desire)
		if ok and type(lifted) == "number" then
			return lifted
		end
		if not ok and not Defend._splitSendErrorLogged then
			Defend._splitSendErrorLogged = true
			pcall(print, string.format("[SHy-ERROR] t=%.0f defend-split send-desire: %s", DotaTime(), tostring(lifted)))
		end
		return desire
	end
end
do
	local getDefendDesire = Defend.GetDefendDesire
	Defend.GetDefendDesire = function(bot, lane)
		local desire = getDefendDesire(bot, lane)
		if bot == nil or not bot:IsAlive() then
			return desire
		end
		-- #388 (game 257): a free lone pick whose read left the creep-only path because enemy heroes came near keeps its
		-- desire through the assignment's cut while its wave stands and they do not outnumber ours (why=hg-lone). The
		-- creep-only read itself (hg-lone) is checked too, so the bot's own fight read can end the pick there
		-- (2026-12-27), and a read at 0 ends a pick whose wave is gone.
		local loneRead = bot._defendWhy or ""
		if
			bot._loneFree ~= nil
			and bot._loneFree.lane == lane
			and (loneRead == "hg-lone" or not BASE_ASSIGN_KEEP[loneRead])
		then
			local loneWhy =
				DefendForecast.LoneHeroesKeep(bot, lane, desire, bot._defendWhy, BaseAssignment(), LaneThreat(lane))
			if loneWhy ~= nil then
				bot._defendWhy = loneWhy
			end
		end
		desire = BaseAssignDesire(bot, lane, desire, bot._defendWhy)
		-- #388: a bot the forecast sends reads the pre-defend desire on the forecast lane (why=pre-defend).
		desire = DefendForecast.DefendDesire(bot, lane, desire, bot._defendWhy)
		desire = HoldDefendLane(bot, lane, desire, bot._defendWhy)
		-- #394 (maintainer, 2026-12-27): a lone pick that ended outnumbered retreats; its lanes read 0 for a few
		-- seconds (why=lone-yield, [SHy-DEFEND] retreat-yield). A reason the base assignment keeps (a human's order or
		-- ping, a group-up, heroes at the Ancient) is not yielded: those are not a lone bot's job.
		if bot._loneYield ~= nil and (bot._defendWhy == "hg-lone" or not BASE_ASSIGN_KEEP[bot._defendWhy or ""]) then
			desire = DefendForecast.LoneYieldDesire(bot, lane, desire, bot._defendWhy)
		end
		NoteLaneRead(bot, lane, desire, bot._defendWhy)
		CheckUndefended()
		return desire
	end
end
-- #53: the defend modes' Think (mode_defend_tower_*_generic.lua). It replaces Valve's defend Think, which walked the bot
-- to the lane's furthest building (game 068: the T4s, then the Ancient; 0 hg-step lines in games 064-068 because this
-- had no caller). Every path issues one order through DefendStep, which logs
-- [SHy-DEFEND] hg-step step= lane= why= dist= ancDist= (each step at most every 5s). Teleports stay with the TP rule
-- (ability_item_usage_generic.lua: DefendLaneRules.DefendTpBlock and the bot._defendTpAt stamp); this only holds it.
local function StableOffset(bot)
	local now = DotaTime()
	if bot._defendOffset == nil or now >= (bot._defendOffsetUntil or -999) then
		bot._defendOffset = Fu.RandomForwardVector(150)
		bot._defendOffsetUntil = now + 4
	end
	return bot._defendOffset
end
-- A hero that cannot help an ally against an attacker (bot._yieldFrom, until bot._yieldUntil; set by hero_bex.lua's
-- save rule, #406) does not step into that attacker's attack range + 250: the step becomes a move to that distance on
-- the line from him to the bot (maintainer, 2026-12-12, live game 33:00: "bex just walk past DP on top lane behind dire
-- top t2"; she died to Death Prophet alone 3s after the defend walk took her in). Returns order, target or nil.
local function YieldStep(bot, now, targetLoc)
	local from = bot._yieldFrom
	if from == nil or now >= (bot._yieldUntil or -1) or not Fu.IsValidHero(from) then
		return nil
	end
	local keep = from:GetAttackRange() + 250
	if GetUnitToLocationDistance(from, targetLoc) > keep then
		return nil
	end
	local fromLoc, botLoc = from:GetLocation(), bot:GetLocation()
	local dx, dy = botLoc.x - fromLoc.x, botLoc.y - fromLoc.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		dx, dy, len = 1, 0, 1
	end
	return "move", Vector(fromLoc.x + dx / len * keep, fromLoc.y + dy / len * keep, botLoc.z)
end

local function DefendStep(bot, lane, step, why, order, target, info)
	do
		local creep = Defend.WaveHitInstead(bot, step, why, order)
		if creep ~= nil then
			step, why, order, target = "wave-hit", step .. "/" .. tostring(why), "attack", creep
		end
		-- An enemy Roshan's Banner: hit it first, never a creep it protects (#400, Defend.BannerStep).
		step, why, order, target = Defend.BannerStep(bot, step, why, order, target)
	end
	local now = DotaTime()
	local targetLoc = order == "attack" and target:GetLocation() or target
	local yieldOrder, yieldTarget = YieldStep(bot, now, targetLoc)
	if yieldOrder ~= nil then
		if now >= (bot._yieldLogAt or -999) then
			bot._yieldLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s yield step=%s from=%s dist=%d",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					step,
					(string.gsub(bot._yieldFrom:GetUnitName(), "npc_dota_hero_", "")),
					math.floor(GetUnitToUnitDistance(bot, bot._yieldFrom))
				)
			)
		end
		order, target, targetLoc = yieldOrder, yieldTarget, yieldTarget
	end
	-- The step this think took, for DefendLaneRules.HighGroundPairEntered on the next think (#294, game 100).
	bot._hgPrevStep, bot._hgPrevStepAt = step, now
	-- A waiting step covers an ally near it that an enemy hero is on (#294, hold_cover.lua): the log and the order below
	-- are the cover's, bot._hgPrevStep keeps the wait.
	if yieldOrder == nil then
		local ok, foe =
			pcall(require(GetScriptDirectory() .. "/lib/systems/hold_cover").Target, bot, step, why, order, target, now)
		if not ok and not Defend.coverErrorPrinted then
			Defend.coverErrorPrinted = true
			print(string.format("[SHy-DEFEND] t=%.0f hold-cover-error err=%s", now, tostring(foe)))
		elseif ok and foe ~= nil then
			step, why, order, target, targetLoc =
				"cover", step .. "/" .. tostring(why), "attack", foe, foe:GetLocation()
		end
	end
	-- Throttled per step name, so two steps that alternate print at most twice per 5s.
	bot._defendStepLogAt = bot._defendStepLogAt or {}
	if info.forceLog or now >= (bot._defendStepLogAt[step] or -999) then
		bot._defendStepLogAt[step] = now + 5
		local ancient = GetAncient(ourTeam)
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-step step=%s last=%s since=%.1f lane=%s why=%s dist=%d ancDist=%d spot=%s toSpot=%d tier=%d wave=%d heroes=%d allies=%d order=%s target=%s%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				step,
				tostring(info.hgLast or "-"),
				info.hgSince or -1,
				tostring(laneNames[lane]),
				tostring(why),
				math.floor(GetUnitToLocationDistance(bot, targetLoc)),
				ancient ~= nil and math.floor(GetUnitToUnitDistance(bot, ancient)) or -1,
				tostring(laneNames[info.spotLane] or info.spotLane),
				info.spotLoc ~= nil and math.floor(GetUnitToLocationDistance(bot, info.spotLoc)) or -1,
				info.tier or 0,
				info.wave or 0,
				info.heroes or 0,
				info.allies or 0,
				order,
				order == "attack" and (string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")) or "-",
				(
					info.allyFight ~= nil
						and string.format(
							" ally=%s rimDist=%d",
							info.allyFight,
							math.floor(info.allyFightRimDist or -1)
						)
					or (
						info.allyFightRimDist ~= nil
							and string.format(" rimDist=%d", math.floor(info.allyFightRimDist))
						or ""
					)
				)
					.. (info.zoneKept ~= nil and (" kept=" .. (info.zoneKept and "on" or "off")) or "")
					.. (
						info.clearOn == true and string.format(" clear=on waveOut=%d", info.waveOut or 0)
						or (
							info.clearOn == false
								and (" clear=off clearHeroes=" .. tostring(info.clearHeroes or "-"))
							or ""
						)
					)
			)
		)
	end
	if order == "attack" then
		bot:Action_AttackUnit(target, true)
	elseif order == "move" then
		bot:Action_MoveToLocation(target)
	else
		bot:Action_AttackMove(target)
	end
end
-- A move step that hits an enemy lane creep in reach instead (#400, maintainer 2026-12-07: "when pushing or defending,
-- always hit enemy creeps"). Only the walks WaveClearRules.DefendHitReach lists (lane-defend, forecast-hold: a creep
-- within attack range + 300), with no enemy hero seen within WaveClearRules.HERO_RADIUS of the bot in the last 5 s
-- (fog included), no hero hit on it in the last HERO_HIT_SECS and the creep out of enemy tower range. The lowest-HP
-- creep, or the current target while its swing may be on the way (WaveClearRules.PickCreep). DefendStep then logs
-- step=wave-hit why=<step>/<why>.
local WaveClearRules = require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")
local BannerGuard = require(GetScriptDirectory() .. "/lib/systems/banner_guard")
function Defend.WaveHitInstead(bot, step, why, order)
	local reach = WaveClearRules.DefendHitReach(step, why, order)
	if reach == nil or bot:WasRecentlyDamagedByAnyHero(WaveClearRules.HERO_HIT_SECS) then
		return nil
	end
	if #Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), WaveClearRules.HERO_RADIUS) > 0 then
		return nil
	end
	local range = bot:GetAttackRange() + reach
	local enemyTowers = bot:GetNearbyTowers(1600, true) or {}
	local current = bot:GetAttackTarget()
	local cands, list = {}, {}
	local _, bannerLocs = BannerGuard.EnemyBanners(bot)
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(range + 100, 1600), true) or {}) do
		local underTower = false
		for _, tower in ipairs(enemyTowers) do
			-- 700 attack range + ~150 of hull and margin, as the push Think's "700 + 150" (unverified for every tier).
			if Fu.IsValidBuilding(tower) and GetUnitToUnitDistance(creep, tower) <= 850 then
				underTower = true
			end
		end
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and not underTower
			and not BannerGuard.Protected(creep, bannerLocs)
		then
			list[#list + 1] = creep
			cands[#cands + 1] = {
				hp = creep:GetHealth(),
				inRange = GetUnitToUnitDistance(bot, creep) <= range,
				current = creep == current,
			}
		end
	end
	local index = WaveClearRules.PickCreep(cands, function(i)
		local creep = list[i]
		return Fu.WillKillTarget(
			creep,
			bot:GetAttackDamage() - 1,
			DAMAGE_TYPE_PHYSICAL,
			Fu.GetAttackProDelayTime(bot, creep)
		)
	end)
	return index ~= nil and list[index] or nil
end
-- An enemy Roshan's Banner on a defend step (#400, maintainer, live game on 63eb5ea ~46:00: "do bots prioritize roshan
-- banner after heroes? they seems to try to clear creep wave under banner protection"; the game data is in
-- wave_clear_rules.lua). On the steps WaveClearRules.BannerStep lists, a banner within reach with no enemy hero by it
-- (or more of us than of them there) is hit first: step=banner-hit why=<step>/<why>. The reach
-- (WaveClearRules.BannerReach) is attack range + BANNER_REACH; the banner's radius + attack range when the creeps the
-- step works on stand in it (BannerGuard.WaveInBanners; game 138 t=4450, TA's hit ended why=far at 1183 and she went
-- back to the immune creeps); BANNER_PULL_RADIUS when it is BANNER_PULL_HITS hero hits from dead (game 138 t=4452-4495:
-- 3 hits left for 44 s, Keeper ~1500 away). An attack on a creep the banner makes damage immune goes to the nearest
-- free creep within 1200 instead, or the bot holds where it stands. Logs: [SHy-DEFEND] banner-hit dist= hp= step=
-- finish= range= reach= by=range|wave|pull (every 5 s per bot, at once on a finish or a new reach kind) and
-- banner-skip-creep n= step= alt= (every 5 s per bot). A banner about to die (WaveClearRules.BannerFinish) is finished
-- with enemy heroes by it unless the bot's base rim is urgent (enemy heroes there, or the Ancient losing HP; game 132
-- t=4056). When the hits on a banner stop: [SHy-DEFEND] banner-hit-end why=far|heroes|step|dead hp= step= dist= range=
-- reach= by=, at most every 2 s per bot. Returns the step, why, order and target to use.
function Defend.BannerStep(bot, step, why, order, target)
	local banners, locs = BannerGuard.EnemyBanners(bot)
	local now = DotaTime()
	local name = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	local endWhy, endReach, endBy = nil, nil, nil
	if #banners > 0 and WaveClearRules.BannerStep(step, order) then
		local assignment = BaseAssignment()
		local rimLane = assignment.active and assignment.assign[bot:GetPlayerID()] or nil
		local rim = rimLane ~= nil and assignment.rims[rimLane] or nil
		local urgent = rim ~= nil and (rim.why == "heroes" or rim.why == "ancient-hit")
		-- The creeps this step works on under a banner: that banner is hit from its radius + attack range, and a banner
		-- BANNER_PULL_HITS from dead from BANNER_PULL_RADIUS (#400, live game 138 t=4450-4495,
		-- WaveClearRules.BannerReach). Not on hg-wait (a lone bot's back-off from a big wave keeps the short reach: the
		-- long walk would take it into that wave).
		local shortReach = step == "hg-wait"
		local inWave = not shortReach and BannerGuard.WaveInBanners(bot, locs, order, target) or nil
		local banner, dist, finish, missWhy, reach, reachBy =
			BannerGuard.BannerToHit(bot, banners, urgent, locs, inWave, shortReach)
		if banner ~= nil then
			-- Every 5 s, at once when it turns into a finish (the finish line may come only once before it dies) and
			-- when the reach changes kind (at most once a second).
			if
				now >= (bot._bannerHitLogAt or -999)
				or (finish and not bot._bannerHitFinishLogged)
				or (reachBy ~= bot._bannerHitBy and now - (bot._bannerHitLogAt or -999) >= -4)
			then
				bot._bannerHitLogAt = now + 5
				bot._bannerHitFinishLogged = finish
				bot._bannerHitBy = reachBy
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s banner-hit dist=%d hp=%d step=%s finish=%s range=%d reach=%d by=%s",
						now,
						name,
						math.floor(dist),
						banner:GetHealth(),
						step,
						tostring(finish),
						math.floor(bot:GetAttackRange()),
						math.floor(reach or 0),
						tostring(reachBy)
					)
				)
			end
			bot._bannerHitUnit, bot._bannerHitAt = banner, now
			return "banner-hit", step .. "/" .. tostring(why), "attack", banner
		end
		endWhy, endReach, endBy = missWhy, reach, reachBy
	end
	local last = bot._bannerHitUnit
	if last ~= nil then
		bot._bannerHitUnit, bot._bannerHitFinishLogged = nil, nil
		if now - (bot._bannerHitAt or -999) <= 3 and now >= (bot._bannerEndLogAt or -999) then
			bot._bannerEndLogAt = now + 2
			local alive = Fu.IsValid(last) and last:IsAlive()
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s banner-hit-end why=%s hp=%d step=%s dist=%d range=%d reach=%d by=%s",
					now,
					name,
					alive and (endWhy or "step") or "dead",
					alive and last:GetHealth() or 0,
					step,
					alive and math.floor(GetUnitToUnitDistance(bot, last)) or -1,
					math.floor(bot:GetAttackRange()),
					endReach ~= nil and math.floor(endReach) or -1,
					tostring(endBy or "-")
				)
			)
		end
	end
	if #banners == 0 then
		return step, why, order, target
	end
	if order == "attack" and BannerGuard.Protected(target, locs) then
		local free, protected = BannerGuard.FreeCreep(bot, locs, 1200)
		if now >= (bot._bannerSkipLogAt or -999) then
			bot._bannerSkipLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s banner-skip-creep n=%d step=%s alt=%s",
					now,
					name,
					math.max(1, protected),
					step,
					free ~= nil and "creep" or "hold"
				)
			)
		end
		if free ~= nil then
			return step, tostring(why) .. "/banner-skip", "attack", free
		end
		return step, tostring(why) .. "/banner-skip", "move", bot:GetLocation()
	end
	return step, why, order, target
end
-- The enemy hero on a lane we defend, for DefendLaneRules.LaneHero (#400): every enemy hero's last-seen spot against the
-- lane between our T3 spot and their T1 (their Ancient once the T1 is down), their lane front and waveLoc. Returns the
-- hero's name, where it stands and its distance to waveLoc, or nil.
function Defend.LaneHeroNear(lane, waveLoc)
	local enemyTeam = GetOpposingTeam()
	local tier1Ids = { [Lane.Top] = Tower.Top1, [Lane.Mid] = Tower.Mid1, [Lane.Bot] = Tower.Bot1 }
	local fromSpot = Tier3Spot(ourTeam, lane) or getHighGroundWaitPoint(ourTeam, lane)
	local enemyT1 = tier1Ids[lane] ~= nil and GetTower(enemyTeam, tier1Ids[lane]) or nil
	local enemyAncient = GetAncient(enemyTeam)
	local toSpot = isAliveBuilding(enemyT1) and enemyT1:GetLocation()
		or (enemyAncient ~= nil and enemyAncient:GetLocation() or nil)
	local fromAlong = fromSpot ~= nil and GetAmountAlongLane(lane, fromSpot) or nil
	local toAlong = toSpot ~= nil and GetAmountAlongLane(lane, toSpot) or nil
	local front = GetLaneFrontLocation(enemyTeam, lane, 0)
	local heroes, ids = {}, {}
	for _, playerId in ipairs(GetTeamPlayers(enemyTeam)) do
		if IsHeroAlive(playerId) then
			local seenInfo = GetHeroLastSeenInfo(playerId)
			local seen = seenInfo ~= nil and seenInfo[1] or nil
			if seen ~= nil and seen.location ~= nil then
				local along = GetAmountAlongLane(lane, seen.location)
				heroes[#heroes + 1] = {
					seenAgo = seen.time_since_seen,
					laneDist = along ~= nil and along.distance or nil,
					amount = along ~= nil and along.amount or nil,
					frontDist = front ~= nil and getLocationToLocationDistance(front, seen.location) or nil,
					waveDist = waveLoc ~= nil and getLocationToLocationDistance(waveLoc, seen.location) or nil,
				}
				ids[#heroes] = playerId
			end
		end
	end
	local index, where = DefendLaneRules.LaneHero(
		heroes,
		fromAlong ~= nil and fromAlong.amount or nil,
		toAlong ~= nil and toAlong.amount or nil
	)
	if index == nil then
		return nil
	end
	local name = string.gsub(GetSelectedHeroName(ids[index]) or "?", "npc_dota_hero_", "")
	return name, where, heroes[index].waveDist
end
-- hg-meet (#400, DefendLaneRules.HighGroundMeet): the rim's step when its wave fights below the step-down. Walks out to
-- the lane's nearest enemy creep between DefendLaneRules.MEET_FROM and MEET_REACH from the rim and hits it, or, when it
-- is beyond the leash plus the bot's attack range, moves to the leash point toward it. Returns true when it gave the
-- order. Log: hg-step step=hg-meet why=<why> waveTowerDist= heroesNear= hp= (the fields ride on why=, so the hg-step
-- format stays as it is); a meet skipped for a hero or low HP prints [SHy-DEFEND] hg-meet-skip why= hero= where= dist=
-- on change, at most every 5s.
function Defend.HighGroundMeet(bot, lane, rim, info, why)
	if info.wave > 0 or info.spotLane == "base" then
		return false
	end
	local botRimDist = GetUnitToLocationDistance(bot, rim)
	if botRimDist > DefendLaneRules.MEET_LEASH + DefendLaneRules.MEET_BOT_SLACK then
		return false
	end
	local meetCreep, meetDist = nil, math.huge
	local _, bannerLocs = BannerGuard.EnemyBanners(bot)
	for _, entry in ipairs(EnemyCreepLanes()) do
		local creep = entry.unit
		if
			entry.lane == info.spotLane
			and Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and not BannerGuard.Protected(creep, bannerLocs)
		then
			local rimDist = GetUnitToLocationDistance(creep, rim)
			if rimDist > DefendLaneRules.MEET_FROM and rimDist <= DefendLaneRules.MEET_REACH and rimDist < meetDist then
				meetCreep, meetDist = creep, rimDist
			end
		end
	end
	if meetCreep == nil then
		return false
	end
	local name, where, heroDist = Defend.LaneHeroNear(info.spotLane, meetCreep:GetLocation())
	local hp = Fu.GetHP(bot)
	local ok, skip = DefendLaneRules.HighGroundMeet({
		waveRimDist = meetDist,
		waveAtRim = info.wave > 0,
		botRimDist = botRimDist,
		hp = hp,
		laneHero = name ~= nil,
	})
	local towerSpot = Tier3Spot(ourTeam, info.spotLane) or rim
	local waveTowerDist = math.floor(GetUnitToLocationDistance(meetCreep, towerSpot))
	local now = DotaTime()
	if not ok then
		local key = tostring(skip) .. "|" .. tostring(name)
		if
			skip ~= "no-wave"
			and skip ~= "far"
			and (key ~= bot._hgMeetSkipKey or now >= (bot._hgMeetSkipLogAt or -999))
		then
			bot._hgMeetSkipKey, bot._hgMeetSkipLogAt = key, now + 5
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s hg-meet-skip why=%s hero=%s where=%s dist=%d lane=%s waveTowerDist=%d hp=%.2f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(skip),
					tostring(name or "-"),
					tostring(where or "-"),
					heroDist ~= nil and math.floor(heroDist) or -1,
					tostring(laneNames[info.spotLane] or info.spotLane),
					waveTowerDist,
					hp
				)
			)
		end
		return false
	end
	bot._hgMeetSkipKey = nil
	why = string.format(
		"%s waveTowerDist=%d heroesNear=%d hp=%.2f",
		tostring(why),
		waveTowerDist,
		#Fu.GetLastSeenEnemiesNearLoc(meetCreep:GetLocation(), DefendLaneRules.LANE_WAVE_RADIUS),
		hp
	)
	if meetDist <= DefendLaneRules.MEET_LEASH + bot:GetAttackRange() then
		DefendStep(bot, lane, "hg-meet", why, "attack", meetCreep, info)
		return true
	end
	local creepLoc = meetCreep:GetLocation()
	local dx, dy = creepLoc.x - rim.x, creepLoc.y - rim.y
	local length = math.max(1, math.sqrt(dx * dx + dy * dy))
	local spot =
		Vector(rim.x + dx / length * DefendLaneRules.MEET_LEASH, rim.y + dy / length * DefendLaneRules.MEET_LEASH, 0)
	DefendStep(bot, lane, "hg-meet", why, "move", spot, info)
	return true
end
-- hg-wait why=lone-wave-hit (#400, DefendLaneRules.LoneWaveHit): a ranged bot that LoneWaveBackOff sent back hits the
-- creep on our building nearest to it, from a spot out of reach of the creeps not hitting a building. The rim's wave:
-- spotLane's enemy creeps within DefendLaneRules.MEET_FROM of the rim, and the base creeps when includeBase. laneId: the
-- lane for the hero check. Returns the creep, or nil and why the bot keeps the back spot.
function Defend.LoneWaveHitCreep(bot, laneId, spotLane, rim, includeBase)
	local range = bot:GetAttackRange()
	if range < DefendLaneRules.RANGED_MIN then
		return nil, "melee"
	end
	local onBuilding, others = {}, {}
	local _, bannerLocs = BannerGuard.EnemyBanners(bot)
	for _, entry in ipairs(EnemyCreepLanes()) do
		local creep = entry.unit
		local inWave = entry.lane == "base" and includeBase
			or entry.lane == spotLane and GetUnitToLocationDistance(creep, rim) <= DefendLaneRules.MEET_FROM
		if inWave and Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local target = creep:GetAttackTarget()
			-- Not Fu.IsValid: it rejects buildings.
			if target ~= nil and not target:IsNull() and target:IsAlive() and target:IsBuilding() then
				-- One a banner makes damage immune is no target (#400, Defend.BannerStep).
				if not BannerGuard.Protected(creep, bannerLocs) then
					onBuilding[#onBuilding + 1] = creep
				end
			else
				others[#others + 1] = creep
			end
		end
	end
	if #onBuilding == 0 then
		return nil, "no-creep"
	end
	local botLoc = bot:GetLocation()
	local cands = {}
	for i, creep in ipairs(onBuilding) do
		local creepLoc = creep:GetLocation()
		local botDist = GetUnitToUnitDistance(bot, creep)
		local stand = botLoc
		if botDist > range then
			local scale = range / math.max(1, botDist)
			stand =
				Vector(creepLoc.x + (botLoc.x - creepLoc.x) * scale, creepLoc.y + (botLoc.y - creepLoc.y) * scale, 0)
		end
		local clearance = nil
		for _, other in ipairs(others) do
			local margin = GetUnitToLocationDistance(other, stand) - other:GetAttackRange()
			if clearance == nil or margin < clearance then
				clearance = margin
			end
		end
		cands[i] = { hitsBuilding = true, botDist = botDist, clearance = clearance }
	end
	local name = Defend.LaneHeroNear(laneId, onBuilding[1]:GetLocation())
	local index, why = DefendLaneRules.LoneWaveHit({ attackRange = range, laneHero = name ~= nil, cands = cands })
	if index == nil then
		return nil, why
	end
	return onBuilding[index]
end
-- [SHy-DEFEND] lone-wave-skip why=melee|lane-hero|no-creep|too-close wave=: why a lone defender kept its back spot (#400),
-- on change, at most every 5s. no-creep with creeps on our building would mean GetAttackTarget() did not name it.
function Defend.LoneWaveSkipLog(bot, why, wave)
	local now = DotaTime()
	if why == bot._loneWaveSkipWhy and now < (bot._loneWaveSkipLogAt or -999) then
		return
	end
	bot._loneWaveSkipWhy, bot._loneWaveSkipLogAt = why, now + 5
	pcall(
		print,
		string.format(
			"[SHy-DEFEND] t=%.0f %s lone-wave-skip why=%s wave=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(why),
			wave or 0
		)
	)
end
local function CreepScore(creep)
	local score = creep:GetAttackDamage() * creep:GetAttackSpeed() * (1 - Fu.GetHP(creep))
	local name = creep:GetUnitName() or ""
	if stringIncludes(name, "siege") then
		score = score + 10000
	elseif stringIncludes(name, "shadow_shaman_ward") then
		score = score + 9000
	elseif stringIncludes(name, "warlock_golem") then
		score = score + 8000
	end
	return score
end
-- The enemy creep to hit at our Ancient when no enemy hero is attackable there (#294, maintainer game 104 38:00: Spirit
-- Breaker and Huskar paced between the home spot and an attack-move while 4-6 lane creeps took the Ancient from 0.37
-- to 0.03). From the team's 1s creep cache (EnemyCreepLanes, lane "base" = within DefendLaneRules.BASE_RADIUS of the
-- Ancient, summons included), so a bot far from the Ancient sees them too. Only creeps hitting the Ancient or within
-- DefendLaneRules.BASE_CREEP_REACH of it (a wave only walking past the T4s is not chased), and creeps hitting one of our
-- units (a T4, a hero) anywhere in the base (DefendLaneRules.BaseCreepBonus, #294 live game on 1c4f294, 56:00); the
-- best by CreepScore (siege first), a creep on the Ancient first, then one on our units. Returns the creep and how many
-- such creeps there are.
local function BaseCreepTarget(ancient)
	if ancient == nil or not ancient:IsAlive() then
		return nil, 0
	end
	local best, bestScore, count = nil, -math.huge, 0
	for _, entry in ipairs(EnemyCreepLanes()) do
		local unit = entry.unit
		if entry.lane == "base" and Fu.IsValid(unit) and Fu.CanBeAttacked(unit) then
			local attackTarget = unit:GetAttackTarget()
			local onAncient = attackTarget == ancient
			local onOurs = not onAncient and Fu.IsValid(attackTarget) and attackTarget:GetTeam() == ourTeam
			local bonus = DefendLaneRules.BaseCreepBonus(onAncient, onOurs, GetUnitToUnitDistance(unit, ancient))
			if bonus ~= nil then
				count = count + 1
				local score = CreepScore(unit) + bonus
				if score > bestScore then
					best, bestScore = unit, score
				end
			end
		end
	end
	return best, count
end
-- A lone TP into 3+ enemy heroes waits until 2 allies are there or teleporting there (game 037: Kez, Meepo, Night Stalker
-- and Hoodwink TP'd into the bottom siege one after another). Holds the TP rule through bot._noTpUntil.
-- Live game 122 (14:51-15:22): four Dire bots held for each other (`defend-tp hold ... allies=0` each) and walked 7400 to
-- the bottom T2, which fell. So a held bot that could TP now notes itself in tpGroupNotes (the team's script state,
-- keyed by team as well), and bots noted for the same spot count as coming: with 2 others (there, teleporting or noted,
-- each player once; DefendLaneRules.DefendTpGroup) they all go in the same think window. A released bot keeps noting
-- until it TPs, so the others don't drop back to a hold. bot._defendTpGroupUntil / _defendTpGroupSpot let the TP rule's
-- own lone-into check (ability_item_usage_generic.lua TpHoldReason) pass for that spot.
-- [SHy-TP] defend-tp hold ... noted= (every 5s while held), defend-tp group n= (on each release).
-- Game 212: of five releases only one landed 3; the released bots that walked had been noted while the TP rule itself
-- would not teleport them (4000-5000 from the tower). DefendTpCanGo now asks the TP rule's own gates too
-- (DefendLaneRules.DefendTpReach) and says why not: the hold and group lines print self=.
-- Game 242 (t=1496-1499): of 3-4 released for the top T1 only Bloodseeker TP'd. DefendTpCanGo also leaves out a bot on
-- a base rim, wanting to retreat, under 75% HP, or that the TP rule's away-from-base check refuses; a group release
-- keeps such a bot held (hold line release=left-out), and a released bot still ready 2s later prints defend-tp miss.
local tpGroupNotes = {}
local function DefendTpCanGo(bot, lane, spot, now)
	if bot:IsChanneling() or bot:IsUsingAbility() or bot:HasModifier("modifier_teleporting") then
		return false, "busy"
	end
	-- The TP rule refuses a second defend TP to the same lane within 20s (DefendLaneRules.DefendTpBlock "recent").
	if DefendLaneRules.DefendTpBlock(now, bot._defendTpLane, bot._defendTpAt, lane, false, 0, 0) ~= nil then
		return false, "recent"
	end
	if
		not Fu.CanCastAbility(Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll"))
		and not Fu.CanCastAbility(Fu.GetItem2(bot, "item_travel_boots"))
		and not Fu.CanCastAbility(Fu.GetItem2(bot, "item_travel_boots_2"))
	then
		return false, "no-tp"
	end
	local why = DefendLaneRules.DefendTpReach({
		enemyTowers = #(bot:GetNearbyTowers(DefendLaneRules.TP_REACH_TOWER_RADIUS, true) or {}),
		enemiesNear = #(Fu.GetNearbyHeroes(bot, DefendLaneRules.TP_REACH_ENEMY_RADIUS, true) or {}),
		spotDist = GetUnitToLocationDistance(bot, spot),
		atFountainLate = bot:GetLevel() > 12 and bot:DistanceFromFountain() < 600,
	})
	if why ~= nil then
		return false, why
	end
	-- Game 242 t=1496-1499 (DefendLaneRules.DefendTpFit): a bot the base assignment puts on a base rim, wanting to
	-- retreat, or under TP_GROUP_MIN_HP is not counted. The rim is asked only for a T1 / T2: in the base defence the spot
	-- is the bot's own rim already.
	local retreat = bot._retreatFinalDesire
	local assignment = not IsBaseLane(lane) and BaseAssignment() or nil
	why = DefendLaneRules.DefendTpFit({
		hp = Fu.GetHP(bot),
		retreatDesire = retreat ~= nil and now - (retreat.t or -999) <= 1 and retreat.d or nil,
		baseRim = assignment ~= nil and assignment.active and assignment.assign[bot:GetPlayerID()] or nil,
	})
	if why ~= nil then
		return false, why
	end
	-- The TP rule's own away-from-base refusal (Bloodseeker t=1498), read as it reads it: an enemy hero seen or 2 enemy
	-- creeps within 4000 of our Ancient while the spot is 1500 farther from it than the bot. Once a second per bot.
	local ancient = GetAncient(ourTeam)
	if ancient ~= nil then
		local botToAncient = GetUnitToUnitDistance(bot, ancient)
		local spotToAncient = getLocationToLocationDistance(spot, ancient:GetLocation())
		if spotToAncient > botToAncient + 1500 then
			local base = bot._defendTpBaseThreat
			if base == nil or now - base.at >= 1 then
				local threat = #Fu.GetLastSeenEnemiesNearLoc(ancient:GetLocation(), 4000) >= 1
				local creeps = 0
				for _, entry in ipairs(threat and {} or EnemyCreepLanes()) do
					if Fu.IsValid(entry.unit) and GetUnitToUnitDistance(entry.unit, ancient) <= 4000 then
						creeps = creeps + 1
					end
				end
				base = { at = now, threat = threat or creeps >= 2 }
				bot._defendTpBaseThreat = base
			end
			if DefendLaneRules.DefendTpBlock(now, nil, nil, lane, base.threat, botToAncient, spotToAncient) ~= nil then
				return false, "away-from-base"
			end
		end
	end
	return true, "ready"
end
local function DefendTpHold(bot, lane, spot)
	if spot == nil or GetUnitToLocationDistance(bot, spot) <= 4000 then
		return
	end
	local enemiesThere = #Fu.GetLastSeenEnemiesNearLoc(spot, 2000)
	if enemiesThere < 3 then
		return
	end
	local now = DotaTime()
	local selfId = bot:GetPlayerID()
	local team = GetTeam()
	tpGroupNotes[team] = tpGroupNotes[team] or {}
	local notes = tpGroupNotes[team]
	-- No note when it can't TP now; an old note runs out after TP_GROUP_WINDOW (not cleared here: the Spirit Bear shares
	-- Lone Druid's player ID).
	local canGo, selfWhy = DefendTpCanGo(bot, lane, spot, now)
	if canGo then
		notes[selfId] = { x = spot.x, y = spot.y, at = now }
	end
	local thereIds = {}
	for _, ally in ipairs(Fu.GetAlliesNearLoc(spot, 2000)) do
		if ally ~= bot and not ally:IsIllusion() then
			thereIds[#thereIds + 1] = ally:GetPlayerID()
		end
	end
	local release, why, others, noted =
		DefendLaneRules.DefendTpGroup(notes, selfId, spot, now, thereIds, Fu.Utils.GetAllyIdsInTpToLocation(spot, 2500))
	-- Game 242: a bot the group does not count is not let go by it either (DefendLaneRules.TP_GROUP_KEEP_HELD); the hold
	-- line says release=left-out.
	local leftOut = release and why == "group" and DefendLaneRules.TP_GROUP_KEEP_HELD[selfWhy] == true
	if leftOut then
		release = false
	end
	if release then
		-- Lift this rule's own hold from the last think at once (a hero script's longer hold stays).
		if bot._defendTpHoldUntil ~= nil and bot._noTpUntil == bot._defendTpHoldUntil then
			bot._noTpUntil = now
		end
		bot._defendTpHoldUntil, bot._defendTpLeftOutWhy = nil, nil
		if why == "group" then
			local wasHeld = (bot._defendTpGroupUntil or -999) < now
			if wasHeld then
				bot._defendTpGroupFrom, bot._defendTpMissLogged = now, nil
			end
			bot._defendTpGroupUntil, bot._defendTpGroupSpot = now + 1, spot
			if wasHeld or now >= (bot._defendTpGroupLogAt or -999) then
				bot._defendTpGroupLogAt = now + 5
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s defend-tp group n=%d lane=%s enemies=%d noted=%d to=%.0f,%.0f self=%s dist=%d",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						others + 1,
						tostring(laneNames[lane]),
						enemiesThere,
						noted,
						spot.x,
						spot.y,
						selfWhy,
						math.floor(GetUnitToLocationDistance(bot, spot))
					)
				)
			end
		end
		-- Game 242: Techies was released `self=ready` and printed no defend TP at all; nothing said which TP gate refused
		-- him. A bot still ready TP_GROUP_MISS_AFTER into a group release (also once the release reads "there" because the
		-- others are teleporting) prints what that rule reads, once per release, up to TP_GROUP_MISS_UNTIL: the mode and
		-- its desire, the retreat desire, the base rim, the TP hold, and the rule's lane test (pathTp=no: the rule picks no
		-- defend TP spot for it, DefendLaneRules.DefendTpOffPath).
		if
			selfWhy == "ready"
			and not bot._defendTpMissLogged
			and bot._defendTpGroupFrom ~= nil
			and now - bot._defendTpGroupFrom >= DefendLaneRules.TP_GROUP_MISS_AFTER
			and now - bot._defendTpGroupFrom <= DefendLaneRules.TP_GROUP_MISS_UNTIL
		then
			bot._defendTpMissLogged = true
			local along = GetAmountAlongLane(lane, bot:GetLocation())
			local pathDist, amount = along ~= nil and along.distance or -1, along ~= nil and along.amount or -1
			local frontAmount = GetLaneFrontAmount(ourTeam, lane, false) or 0
			local atFountainLate = bot:GetLevel() > 12 and bot:DistanceFromFountain() < 600
			local tpDistance = DefendLaneRules.TP_REACH_SPOT
				+ 500
				+ (atFountainLate and DefendLaneRules.TP_REACH_FOUNTAIN_EXTRA or 0)
			local retreat = bot._retreatFinalDesire
			local assignment = BaseAssignment()
			local rim = assignment.active and assignment.assign[selfId] or nil
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s defend-tp miss lane=%s after=%.1f mode=%s desire=%.2f hp=%.2f retreat=%s pathDist=%d amount=%.2f front5=%.2f pathTp=%s rim=%s noTp=%.1f dist=%d",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tostring(laneNames[lane]),
					now - bot._defendTpGroupFrom,
					tostring(bot:GetActiveMode()),
					bot:GetActiveModeDesire() or 0,
					Fu.GetHP(bot),
					retreat ~= nil and now - (retreat.t or -999) <= 1 and string.format("%.2f", retreat.d or 0) or "-",
					math.floor(pathDist),
					amount,
					frontAmount / 5,
					DefendLaneRules.DefendTpOffPath(pathDist, amount, frontAmount, tpDistance) and "yes" or "no",
					tostring(laneNames[rim] or rim or "-"),
					math.max(0, (bot._noTpUntil or now) - now),
					math.floor(GetUnitToLocationDistance(bot, spot))
				)
			)
		end
		return
	end
	bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 1)
	bot._defendTpHoldUntil = now + 1
	-- A bot a group release left out prints at once for a new reason, at most every 3s (a retreat desire near its line
	-- can flip ready / left-out every think), then every 5s like any hold.
	local leftOutNew = leftOut and bot._defendTpLeftOutWhy ~= selfWhy and now >= (bot._defendTpLeftOutLogAt or -999)
	if leftOut then
		bot._defendTpLeftOutWhy = selfWhy
	end
	if now >= (bot._defendTpHoldLogAt or -999) or leftOutNew then
		bot._defendTpHoldLogAt = now + 5
		if leftOut then
			bot._defendTpLeftOutLogAt = now + 3
		end
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s defend-tp hold lane=%s enemies=%d allies=%d to=%.0f,%.0f noted=%d self=%s dist=%d release=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				enemiesThere,
				others - noted,
				spot.x,
				spot.y,
				noted,
				selfWhy,
				math.floor(GetUnitToLocationDistance(bot, spot)),
				leftOut and "left-out" or "-"
			)
		)
	end
end
-- The last stand at our Ancient (#294, bots/lib/systems/last_stand_rules.lua): enemy heroes at it while it is hurt or
-- both T4s are down (the desire helper's lastStand, stamped in bot._lastStandAt; under 30% HP a bot is not in it).
-- One plan for the team (the module is shared by the team's bots), kept LastStandRules.PLAN_SECONDS, so every bot
-- holds or commits together; the front line is measured from the hold spot. The kill read asks our allies' damage
-- estimates only; nothing is asked of an enemy's spells. Returns the plan, or nil when this bot is not in a last stand.
-- Log: [SHy-DEFEND] last-stand step= why= (per team, on a change at most every 2s, and every 5s while it lasts).
Defend._lastStandTeam = { at = -999, latch = {} }
function Defend.LastStandPlan(bot)
	local now = DotaTime()
	if now - (bot._lastStandAt or -999) > 1 then
		return nil
	end
	local team = Defend._lastStandTeam
	if now >= team.at and now - team.at < LastStandRules.PLAN_SECONDS then
		return team.plan
	end
	team.at = now
	team.plan = nil
	local ancient = GetAncient(ourTeam)
	if ancient == nil or not ancient:IsAlive() then
		return nil
	end
	local ancientLoc = ancient:GetLocation()
	-- Behind the Ancient, on the fountain side (maintainer, 2026-12-23: "stand behind the ancient so bots can back off
	-- to fountain faster"); the same spot the base-rim hold walks to.
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(ancientLoc, LastStandRules.HOLD_BEHIND)
	-- A hurt ally (under LastStandRules.HURT_HP) is alive but not grouped: it holds at the hurt spot and does not make the
	-- numbers even (its damage still counts for a kill while it stands in reach).
	local allies, alliesNear, alliesAlive, alliesHurt = {}, 0, 0, 0
	for i = 1, #GetTeamPlayers(ourTeam) do
		local ally = GetTeamMember(i)
		if ally ~= nil and ally:IsAlive() and not ally:IsIllusion() then
			alliesAlive = alliesAlive + 1
			allies[#allies + 1] = ally
			if ally._lastStandHurt == true or Fu.GetHP(ally) < LastStandRules.HURT_HP then
				alliesHurt = alliesHurt + 1
			elseif GetUnitToLocationDistance(ally, spot) <= LastStandRules.GROUP_RADIUS then
				alliesNear = alliesNear + 1
			end
		end
	end
	local units, enemies = {}, {}
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(ancientLoc, LastStandRules.ANCIENT_RADIUS)) do
		if Fu.IsValidHero(enemy) and Fu.CanBeAttacked(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			-- Only allies already in reach of him and able to act (Fu.IsOtherAllyCanKill counts the same way).
			local damage = 0
			for _, ally in ipairs(allies) do
				if
					GetUnitToUnitDistance(ally, enemy) <= ally:GetAttackRange() + LastStandRules.REACH_EXTRA
					and not Fu.IsDisabled(ally)
				then
					damage = damage
						+ (
							ally:GetEstimatedDamageToTarget(true, enemy, LastStandRules.KILL_SECONDS, DAMAGE_TYPE_ALL)
							or 0
						)
				end
			end
			units[#units + 1] = enemy
			enemies[#enemies + 1] = {
				dist = GetUnitToLocationDistance(enemy, spot),
				killable = damage >= enemy:GetHealth(),
			}
		end
	end
	local enemyCount = math.max(#Fu.GetLastSeenEnemiesNearLoc(ancientLoc, LastStandRules.ANCIENT_RADIUS), #enemies)
	local ancientHp = Fu.GetHP(ancient)
	local step, why, index = LastStandRules.Plan({
		enemyCount = enemyCount,
		enemies = enemies,
		alliesNear = alliesNear,
		-- A hurt ally is not on its way to the group: the team chips without waiting for it to heal.
		alliesAlive = alliesAlive - alliesHurt,
		ancientHp = ancientHp,
	})
	step, why = LastStandRules.Latch(team.latch, now, step, why)
	if step == nil then
		return nil
	end
	local plan = {
		step = step,
		why = why,
		target = index ~= nil and units[index] or nil,
		targetDist = index ~= nil and enemies[index].dist or -1,
		killable = index ~= nil and enemies[index].killable or false,
		enemies = enemyCount,
		near = alliesNear,
		alive = alliesAlive,
		hurt = alliesHurt,
		spot = spot,
	}
	team.plan = plan
	local key = step .. ":" .. tostring(why)
	if key ~= team.logKey and now >= (team.logAt or -999) - 3 or now >= (team.logAt or -999) then
		team.logKey, team.logAt = key, now + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s last-stand step=%s why=%s enemies=%d near=%d alive=%d hurt=%d target=%s spotDist=%d killable=%s anc=%.2f by=%s",
				now,
				ourTeam == TEAM_DIRE and "dire" or "radiant",
				step,
				tostring(why),
				enemyCount,
				alliesNear,
				alliesAlive,
				alliesHurt,
				plan.target ~= nil and (string.gsub(plan.target:GetUnitName(), "npc_dota_hero_", "")) or "-",
				math.floor(plan.targetDist),
				tostring(plan.killable),
				ancientHp,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
			)
		)
	end
	return plan
end
-- The hold outbids Valve's attack mode (0.95) while the team is outnumbered at the Ancient and nothing in the front line
-- can be killed: a lane that still reads the last stand's 0.90 after the base assignment and the lane hold reads
-- HOLD_DESIRE (or the raised hold, above an attack mode that reads higher: Defend.LastStandOverAttack), so the defend
-- Think below keeps the bot behind the Ancient. The lane hold caps the other lanes 0.05
-- under the held one (0.85), so only one lane is raised. A kill, even numbers or a low Ancient leave today's desire, and
-- attack mode fights as before. A human's order or ping keeps its own desire.
-- A hurt bot (LastStandRules.Hurt) reads HURT_DESIRE (0.90) on every step but a low Ancient: it holds at the hurt spot,
-- and the retreats above 0.90 still take it out.
-- Game 237, 57:17-57:33: a bot in the last stand was cut on every lane, so no lane read 0.90 any more: a hurt one by the
-- high ground's outnumbered cut, then the base assignment (`base-desire 0.12->0.00 why=base-not-needed
-- was=hg-outnumbered`), and a fit one too when one enemy hero at the Ancient left its read at `base-floor`. Such a cut
-- (LastStandRules.KeepOver) is undone on one base lane (BaseModeLane: its defend mode's, or the first base lane) when no
-- other lane read the last stand within the last second; on a step with no hold (a commit, a low Ancient) it reads the
-- last stand's own 0.90. Log: [SHy-DEFEND] last-stand-keep (on a change, every 5s).
Defend.LAST_STAND_MIN_DESIRE = 0.88
-- The raised hold (LastStandRules.OverAttack; maintainer 2026-12-24 on #553): a fit bot on gather / chip whose attack
-- mode read at or above the hold gets a hold above that attack desire (game 240: Bloodseeker's Valve attack mode, 1.08-
-- 1.42, took him off the 0.965 hold). Not while a human's forced order runs (HumanOrders.CapForOrder: the order's 0.97
-- outbids the plain hold and keeps doing so). Log: [SHy-DEFEND] last-stand-over-attack desire= attack= retreat= (on a
-- new attack reading, every 5s while it lasts).
function Defend.LastStandOverAttack(bot, lane, hold, step)
	if HumanOrders.CapForOrder(bot) ~= nil then
		return hold
	end
	local now = DotaTime()
	local state = bot._lastStandAttack
	if state == nil then
		state = {}
		bot._lastStandAttack = state
	end
	local attack = nil
	if bot:GetActiveMode() == BotMode.Attack then
		local modeDesire = bot:GetActiveModeDesire()
		attack = type(modeDesire) == "number" and modeDesire or nil
	end
	local retreat = nil
	if now - (bot._retreatDesireAt or -999) <= 1 then
		retreat = bot._retreatDesireNow
	end
	local raised, beat = LastStandRules.OverAttack(state, now, hold, attack, retreat)
	if beat ~= nil and (beat ~= state.logBeat or now >= (state.logAt or -999)) then
		state.logBeat, state.logAt = beat, now + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s last-stand-over-attack lane=%s desire=%.2f attack=%.2f retreat=%.2f step=%s hp=%.2f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				raised,
				beat,
				retreat or 0,
				step,
				Fu.GetHP(bot)
			)
		)
	end
	return raised
end
local function LastStandKeepLane(bot, lane)
	if not IsBaseLane(lane) or lane ~= BaseModeLane(bot) then
		return false
	end
	local now = DotaTime()
	for other, read in pairs(bot._defendLaneRead or {}) do
		if other ~= lane and now - read.at <= 1 and read.desire >= Defend.LAST_STAND_MIN_DESIRE then
			return false
		end
	end
	return true
end
function Defend.LastStandHold(bot, lane, desire)
	local why = bot._defendWhy
	if why == "order" or why == "ping" then
		return desire
	end
	local keep = desire < Defend.LAST_STAND_MIN_DESIRE
	if keep and not LastStandRules.KeepOver(why) then
		return desire
	end
	local plan = Defend.LastStandPlan(bot)
	if plan == nil then
		return desire
	end
	local hurt = bot._lastStandHurt == true
	local hold = LastStandRules.HoldDesire(plan.step, plan.why, hurt)
	if keep and not LastStandKeepLane(bot, lane) then
		return desire
	end
	if hold ~= nil and not hurt then
		hold = Defend.LastStandOverAttack(bot, lane, hold, plan.step)
	end
	if not keep then
		return hold ~= nil and math.max(desire, hold) or desire
	end
	-- A commit or a low Ancient: no hold, the last stand's own 0.90 (attack mode fights).
	local hurtHold = hurt and hold ~= nil
	hold = hold or LastStandRules.STAND_DESIRE
	local now = DotaTime()
	local key = tostring(lane) .. "|" .. tostring(why) .. "|" .. tostring(hurt) .. "|" .. plan.step
	if key ~= bot._lastStandKeepKey or now >= (bot._lastStandKeepLogAt or -999) then
		bot._lastStandKeepKey, bot._lastStandKeepLogAt = key, now + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s last-stand-keep lane=%s was=%s desire=%.2f->%.2f hurt=%s hp=%.2f step=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(laneNames[lane]),
				tostring(why),
				desire,
				hold,
				tostring(hurt),
				Fu.GetHP(bot),
				plan.step
			)
		)
	end
	bot._defendWhy = hurtHold and "last-stand-hurt" or "ancient-last-stand"
	return hold
end
-- Applied last, over the base assignment and the lane hold (the wrapper above).
do
	local getDefendDesire = Defend.GetDefendDesire
	Defend.GetDefendDesire = function(bot, lane)
		local desire = getDefendDesire(bot, lane)
		if bot == nil or not bot:IsAlive() then
			return desire
		end
		return Defend.LastStandHold(bot, lane, desire)
	end
end
-- A defender that answers a human's single ping on an enemy at its own tower (#222): its order stands in for this lane's
-- defend mode meanwhile (Orders.DefenderDesire). Wrapped last, so the order sees the desire as the engine would.
do
	local getDefendDesire = Defend.GetDefendDesire
	Defend.GetDefendDesire = function(bot, lane)
		local desire = getDefendDesire(bot, lane)
		if bot == nil or not bot:IsAlive() then
			return desire
		end
		return HumanOrders.DefenderDesire(bot, lane, desire)
	end
end
-- A hurt bot's last stand (LastStandRules.HurtAct): hold at the hurt spot, on the line from the Ancient to our fountain
-- (HURT_BEHIND); hit the plan's target or a lane creep only from there, in its attack range, while no enemy hero hit it in
-- HURT_SAFE_SECONDS; hit by one, walk into the fountain. A kill the team commits to: hit the target when in reach (its
-- damage was counted). Log: hg-step step=last-stand why=hurt-<act>, and [SHy-DEFEND] last-stand-hurt on a change of
-- act (every 5s while it lasts).
function Defend.LastStandHurtStep(bot, lane, plan, target, info)
	local ancient = GetAncient(ourTeam)
	local ancientLoc = ancient ~= nil and ancient:GetLocation() or plan.spot
	local hurtSpot = Fu.AdjustLocationWithOffsetTowardsFountain(ancientLoc, LastStandRules.HURT_BEHIND)
	local range = bot:GetAttackRange()
	local creep = nil
	for _, unit in ipairs(bot:GetNearbyLaneCreeps(math.min(1600, range), true) or {}) do
		if Fu.IsValid(unit) and Fu.CanBeAttacked(unit) then
			creep = unit
			break
		end
	end
	local spotDist = GetUnitToLocationDistance(bot, hurtSpot)
	local heroHit = bot:WasRecentlyDamagedByAnyHero(LastStandRules.HURT_SAFE_SECONDS)
	local act = LastStandRules.HurtAct({
		step = plan.step,
		why = plan.why,
		heroHit = heroHit,
		spotDist = spotDist,
		targetDist = target ~= nil and GetUnitToUnitDistance(bot, target) or nil,
		range = range,
		creepInRange = creep ~= nil,
	})
	local now = DotaTime()
	if act ~= bot._lastStandHurtAct or now >= (bot._lastStandHurtLogAt or -999) then
		bot._lastStandHurtAct, bot._lastStandHurtLogAt = act, now + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s last-stand-hurt act=%s step=%s why=%s hp=%.2f heroHit=%s spotDist=%d fountainDist=%d target=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				act,
				plan.step,
				tostring(plan.why),
				Fu.GetHP(bot),
				tostring(heroHit == true),
				math.floor(spotDist),
				math.floor(bot:DistanceFromFountain()),
				target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-"
			)
		)
	end
	info.spotLoc = hurtSpot
	if act == "fountain" then
		DefendStep(bot, lane, "last-stand", "hurt-fountain", "move", Fu.GetTeamFountain(), info)
	elseif act == "kill" or act == "hit" then
		DefendStep(bot, lane, "last-stand", "hurt-" .. act, "attack", target, info)
	elseif act == "creep" then
		DefendStep(bot, lane, "last-stand", "hurt-creep", "attack", creep, info)
	else
		DefendStep(bot, lane, "last-stand", "hurt-spot", "move", hurtSpot, info)
	end
	return true
end
-- The last stand's order (#294). gather / chip: hold behind the Ancient and hit the closest enemy hero only when it is in
-- reach and the bot stands within LEASH of the spot (no walking out to a hero, none past the front line); with no hero
-- in reach, a lane creep in attack range. commit for a kill: the closest killable front-line enemy. Any other commit
-- (even numbers, a low Ancient) and no plan: false, today's steps. Returns true when it gave the order.
function Defend.LastStandStep(bot, lane, info)
	local plan = Defend.LastStandPlan(bot)
	if plan == nil or plan.step == nil then
		return false
	end
	-- A human's defend order (#222) keeps its own steps.
	local order = HumanOrders.ForBot(bot)
	if order ~= nil and order.kind == "defend" then
		return false
	end
	local spot = plan.spot
	info.spotLoc, info.spotLane, info.heroes, info.allies = spot, "base", plan.enemies, plan.near
	local target = plan.target
	local valid = target ~= nil and Fu.IsValidHero(target) and Fu.CanBeAttacked(target)
	if bot._lastStandHurt == true and LastStandRules.HoldDesire(plan.step, plan.why, true) ~= nil then
		return Defend.LastStandHurtStep(bot, lane, plan, valid and target or nil, info)
	end
	if plan.step == "commit" then
		if plan.why == "kill" and valid then
			DefendStep(bot, lane, "last-stand", "kill", "attack", target, info)
			return true
		end
		return false
	end
	local spotDist = GetUnitToLocationDistance(bot, spot)
	local range = bot:GetAttackRange()
	if
		valid
		and LastStandRules.MayHit(spotDist)
		and GetUnitToUnitDistance(bot, target) <= range + LastStandRules.REACH_EXTRA
	then
		DefendStep(bot, lane, "last-stand", plan.step, "attack", target, info)
		return true
	end
	if spotDist > LastStandRules.AT_SPOT then
		DefendStep(bot, lane, "last-stand", plan.step, "move", spot, info)
		return true
	end
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(1600, range + 100), true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			DefendStep(bot, lane, "last-stand", plan.step, "attack", creep, info)
			return true
		end
	end
	DefendStep(bot, lane, "last-stand", plan.step, "move", spot, info)
	return true
end
-- Our heroes who can take part at a spot: this bot, and the allies within radius of it.
local function AlliesWithin(bot, location, radius)
	local count = 1
	for _, ally in ipairs(Fu.GetAlliesNearLoc(location, radius)) do
		if ally ~= bot and not ally:IsIllusion() then
			count = count + 1
		end
	end
	return count
end
-- The wave at a T1 / T2 when ours is not winning (DefendLaneRules.WaveNotWinning, #462): { ours =, theirs = }, else nil.
local function HeldWave(building)
	local loc = building:GetLocation()
	local radius = DefendLaneRules.WAVE_COUNT_RADIUS
	local theirs, ours = 0, 0
	for _, entry in ipairs(EnemyCreepLanes()) do
		if Fu.IsValid(entry.unit) and GetUnitToLocationDistance(entry.unit, loc) <= radius then
			theirs = theirs + 1
		end
	end
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if Fu.IsValid(unit) and GetUnitToLocationDistance(unit, loc) <= radius then
			ours = ours + 1
		end
	end
	if not DefendLaneRules.WaveNotWinning(ours, theirs) then
		return nil
	end
	return { ours = ours, theirs = theirs }
end
-- Our wave not winning (#462): log the hold (once per 3s per bot); with no target, wait behind the tower. Nothing
-- (nil) when the wave is not held (wave == nil) or when there is a target in the tower's reach.
-- [SHy-DEFEND] t= <hero> wave-hold ours= theirs= tower=<hp ratio> target=<name|->
local function WaveHold(bot, lane, building, wave, info, offset, target)
	if wave == nil then
		return nil
	end
	local now = DotaTime()
	if now >= (bot._waveHoldLogAt or -999) then
		bot._waveHoldLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s wave-hold ours=%d theirs=%d tower=%.2f target=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				wave.ours,
				wave.theirs,
				Fu.GetHP(building),
				target ~= nil and (string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")) or "-"
			)
		)
	end
	if target ~= nil then
		return nil
	end
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(building:GetLocation(), DefendLaneRules.WAVE_HOLD_BACK)
	return DefendStep(bot, lane, "wave-hold", "not-winning", "move", vectorAdd(spot, offset), info)
end
local function NearestAttackableHero(location, radius, bot)
	local best, bestDist = nil, math.huge
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(location, radius)) do
		if Fu.IsValidHero(enemy) and Fu.CanBeAttacked(enemy) then
			local d = GetUnitToUnitDistance(bot, enemy)
			if d < bestDist then
				best, bestDist = enemy, d
			end
		end
	end
	return best, bestDist
end
-- The walk to a point behind a T1 / T2 with enemy heroes at it (#303, live game 56070de: Sniper and Dark Willow at
-- 19:5x, the Dire five at 25:2x-27:0x walked in on the enemy side of the tower and died one at a time): straight when
-- the walk passes no enemy hero (TeamGroup.WalkRoute), else round the group through a waypoint on our side, else keep
-- off the group. Asked once a second per bot. Logs [SHy-DEFEND] lane-defend route=direct|behind|stand-off when the
-- route changes (a walk after 10s without one starts afresh).
local function LaneRouteTo(bot, lane, to, enemies)
	local TeamGroup = Fu.TeamGroup
	local now = DotaTime()
	local route = bot._laneDefendRoute
	if route ~= nil and now - route.at < 1 and getLocationToLocationDistance(route.to, to) <= 300 then
		return route.wp or to
	end
	local positions, cx, cy = {}, 0, 0
	for _, enemy in ipairs(enemies) do
		if Fu.IsValidHero(enemy) then
			local loc = enemy:GetLocation()
			positions[#positions + 1] = loc
			cx, cy = cx + loc.x, cy + loc.y
		end
	end
	local via, waypoint, blockedBy, angle = "direct", nil, 0, nil
	if #positions > 0 then
		local center = { x = cx / #positions, y = cy / #positions }
		via, waypoint, blockedBy, angle =
			TeamGroup.WalkRoute(bot:GetLocation(), to, positions, center, Fu.GetTeamFountain())
	end
	if route == nil or now - route.at > 10 then
		route = { lastVia = nil }
	end
	route.at, route.to = now, to
	route.wp = waypoint ~= nil and Vector(waypoint.x, waypoint.y, to.z) or nil
	if via ~= route.lastVia then
		route.lastVia = via
		pcall(
			print,
			TeamGroup.Format(now, (string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")), "defend", {
				{ "route", via },
				{ "lane", tostring(laneNames[lane]) },
				{ "blocked_by", blockedBy },
				{ "angle", angle or -1 },
				{ "dist", GetUnitToLocationDistance(bot, to) },
				{ "enemies", #positions },
			})
		)
	end
	bot._laneDefendRoute = route
	return route.wp or to
end
-- A grouped push at a T1 / T2 and not enough of us grouped to follow up (#303): hold behind the tower, never walk in.
-- A bot that is pressed steps straight away from the nearest hero. Otherwise it waits at the hold point (HoldBehind:
-- 1500 back against 4+ heroes with too few of us, else 700; reached through LaneRouteTo) and its own spell rules cast
-- from there; it right-clicks the nearest enemy only while it stands behind the tower at its hold point with that enemy
-- already in attack range (TeamGroup.ChipAct), and walks back to the hold point otherwise (live game 56070de, 19:59:
-- Sniper came in on the enemy side of the mid T2, 1414 from the tower and 1941 from the hold point, right-clicked
-- Keeper of the Light there and died to five heroes). Logs lane-hold / lane-chip act=attack|hold|back|cast
-- pos=behind|front.
local function LaneGroupHold(bot, lane, building, enemies, allies, group, info)
	local TeamGroup = Fu.TeamGroup
	local offset = StableOffset(bot)
	local botLocation = bot:GetLocation()
	local holdBehind = TeamGroup.HoldBehind(group.why)
	local holdPoint = Fu.AdjustLocationWithOffsetTowardsFountain(building:GetLocation(), holdBehind)
	local holdSpot = vectorAdd(holdPoint, offset)
	local towerToFountain = GetUnitToLocationDistance(building, Fu.GetTeamFountain())
	local behind = TeamGroup.IsBehind(bot:DistanceFromFountain(), towerToFountain)
	local pos = behind and "behind" or "front"
	info.spotLoc = holdPoint
	-- Read by TeamGroup.LogChipCast while the bot casts; one table per bot, updated in place.
	local chipState = bot._laneChipState or {}
	chipState.untilTime, chipState.lane, chipState.pos = DotaTime() + 1, laneNames[lane], pos
	bot._laneChipState = chipState
	local _, humansNear, humansFar = TeamGroup.PresentAllies(building:GetLocation(), defendRadius)
	local fields = {
		{ "lane", tostring(laneNames[lane]) },
		{ "tier", info.tier or 0 },
		{ "enemies", group.enemies or #enemies },
		{ "present", #allies },
		{ "grouped", group.grouped },
		{ "need", group.need },
		{ "humans_near", humansNear },
		{ "humans_far", humansFar },
		{ "tower_hp", group.towerHp or -1 },
		{ "hold_behind", holdBehind },
		{ "pos", pos },
		{ "why", group.why },
		{ "engaged", group.engaged or 0 },
	}
	-- The fog count when it raised the enemies (seen = the heroes in sight), and the big-push floor when it alone made
	-- this a hold (#303, games 114-115).
	if group.fog ~= nil then
		fields[#fields + 1] = { "fog", group.fog }
		fields[#fields + 1] = { "seen", #enemies }
		fields[#fields + 1] = { "src", group.src or "fog" }
	end
	if group.floor ~= nil then
		fields[#fields + 1] = { "floor", group.floor }
	end
	-- A power-no hold (game 212): the power read's raws it held on. power: no (a real no), blind-partial / blind (a read
	-- that counted fewer than the 4+ at the tower, judged on its estimate: unseen= and estRaw=, game 213 fix), or the
	-- read now (yes) while an earlier one keeps it (power_src=held).
	if group.why == "power-no" then
		local read = bot._weAreStrongerRead or {}
		fields[#fields + 1] = { "power", group.power or "no" }
		fields[#fields + 1] = { "allyRaw", math.floor((read.allyRaw or 0) + 0.5) }
		fields[#fields + 1] = { "enemyRaw", math.floor((read.enemyRaw or 0) + 0.5) }
		fields[#fields + 1] = { "raw_enemies", read.enemies or 0 }
		fields[#fields + 1] = { "power_src", (bot._lanePowerNo or {}).held and "held" or "read" }
		TeamGroup.AppendEstimate(fields, group.enemies or #enemies, read, group.estRaw)
	end
	-- The throttle key: a change of floor or fog prints at once (a far-hold followed by a floored far-hold would not).
	local logWhy = group.why .. "|" .. tostring(group.floor) .. "|" .. tostring(group.fog)
	local nearest, nearestDist = NearestAttackableHero(botLocation, defendRadius, bot)
	if nearest ~= nil and TeamGroup.IsPressed(nearestDist) then
		fields[#fields + 1] = { "pressed_by", (string.gsub(nearest:GetUnitName() or "?", "^npc_dota_hero_", "")) }
		TeamGroup.Log(bot, "hold", "pressed", fields)
		-- Straight away from that hero (from the front of the tower, "toward the fountain" walked into the group).
		local away = nearestDist >= 1
				and Fu.GetXUnitsTowardsLocation2(nearest:GetLocation(), botLocation, nearestDist + 500)
			or Fu.AdjustLocationWithOffsetTowardsFountain(botLocation, 500)
		return DefendStep(bot, lane, "lane-back", "pressed", "move", away, info)
	end
	local entries = {}
	for _, enemy in ipairs(enemies) do
		if Fu.IsValidHero(enemy) and Fu.CanBeAttacked(enemy) then
			entries[#entries + 1] = { unit = enemy, dist = GetUnitToUnitDistance(bot, enemy) }
		end
	end
	local attackRange = bot:GetAttackRange()
	local reach = TeamGroup.ChipReach(attackRange)
	local chip = TeamGroup.ChipTarget(entries, reach)
	if chip ~= nil then
		local toHold = GetUnitToLocationDistance(bot, holdSpot)
		local act, actWhy = TeamGroup.ChipAct({
			behind = behind,
			toHold = toHold,
			targetDist = chip.dist,
			attackRange = attackRange,
		})
		TeamGroup.Log(bot, "chip", actWhy .. "|" .. logWhy, {
			{ "act", act },
			{ "lane", tostring(laneNames[lane]) },
			{ "target", (string.gsub(chip.unit:GetUnitName() or "?", "^npc_dota_hero_", "")) },
			{ "dist", chip.dist },
			{ "range", attackRange },
			{ "reach", reach },
			{ "pos", pos },
			{ "to_hold", toHold },
			{ "hold_behind", holdBehind },
			{ "enemies", group.enemies or #enemies },
			{ "present", #allies },
			{ "grouped", group.grouped },
			{ "need", group.need },
			{ "why", actWhy },
			{ "fog", group.fog or "-" },
			{ "floor", group.floor or "-" },
		}, "chip:" .. act)
		if act == "attack" then
			bot:SetTarget(chip.unit)
			return DefendStep(bot, lane, "lane-chip", group.why, "attack", chip.unit, info)
		end
	else
		TeamGroup.Log(bot, "hold", logWhy, fields)
	end
	return DefendStep(bot, lane, "lane-hold", group.why, "move", LaneRouteTo(bot, lane, holdSpot, enemies), info)
end
-- The group-up walk around a siege (#294, game 099 35:46: Keeper of the Light walked up the top lane behind the five
-- heroes sieging our T3 and died 5s later). The siege heroes (seen or last seen within 10s, near the siege) block a
-- straight walk that passes within DefendLaneRules.GROUP_UP_BLOCK_RADIUS; the bot then walks in through another
-- high-ground rim, or TPs to the fountain when the walk is long, or stays out (via=hold) when no way in passes fewer of
-- them. Evaluated once a second per bot. Returns where to walk, or nil when it cast the TP. Log: [SHy-DEFEND] group-up-route via= on change (every 5s while not direct).
local GROUP_UP_TP_MIN_DIST = 4000
local function GroupUpWalk(bot, point)
	local now = DotaTime()
	local route = bot._groupUpRoute
	if route == nil or now - route.at >= 1 or getLocationToLocationDistance(route.point, point) > 300 then
		local siege = Defend.GetBaseSiege()
		local blockers = {}
		if siege ~= nil then
			for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam())) do
				if IsHeroAlive(playerId) then
					local seen = GetHeroLastSeenInfo(playerId)
					if
						seen ~= nil
						and seen[1] ~= nil
						and seen[1].time_since_seen <= 10
						and getLocationToLocationDistance(seen[1].location, siege.loc) <= 2400
					then
						blockers[#blockers + 1] = seen[1].location
					end
				end
			end
		end
		local waypoints, waypointLanes = {}, {}
		for _, lane in ipairs(creepLaneIds) do
			local rim = getHighGroundWaitPoint(ourTeam, lane)
			if rim ~= nil then
				waypoints[#waypoints + 1] = rim
				waypointLanes[#waypointLanes + 1] = lane
			end
		end
		local tp = Fu.Utils.GetItemFromFullInventory(bot, "item_tpscroll")
		local canTp = Fu.CanCastAbility(tp)
			and GetUnitToLocationDistance(bot, point) >= GROUP_UP_TP_MIN_DIST
			and bot:DistanceFromFountain() >= GROUP_UP_TP_MIN_DIST
			and not bot:WasRecentlyDamagedByAnyHero(2)
		local via, index, blockedBy = DefendLaneRules.GroupUpRoute(bot:GetLocation(), point, blockers, waypoints, canTp)
		route = {
			at = now,
			point = point,
			via = via,
			wp = index ~= nil and waypoints[index] or nil,
			wpLane = index ~= nil and waypointLanes[index] or nil,
			blockedBy = blockedBy,
			tp = tp,
		}
		bot._groupUpRoute = route
		local key = via .. "|" .. tostring(route.wpLane)
		if key ~= bot._groupUpRouteKey or (via ~= "direct" and now >= (bot._groupUpRouteLogAt or -999)) then
			bot._groupUpRouteKey = key
			bot._groupUpRouteLogAt = now + 5
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s group-up-route via=%s wp=%s blockedBy=%d siegeHeroes=%d dist=%d tp=%s",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					via,
					tostring(laneNames[route.wpLane] or "-"),
					blockedBy,
					#blockers,
					math.floor(GetUnitToLocationDistance(bot, point)),
					tostring(canTp)
				)
			)
		end
	end
	if route.via ~= "direct" then
		-- The TP rule (ability_item_usage_generic.lua) would TP to the tower nearest the siege: hold it.
		bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 1)
	end
	if route.via == "tp-fountain" and Fu.CanCastAbility(route.tp) then
		bot:Action_UseAbilityOnLocation(route.tp, Fu.GetTeamFountain())
		return nil
	end
	if route.wp ~= nil then
		return route.wp
	end
	if route.via == "hold" then
		-- No way in that passes fewer siege heroes than the straight walk: stay out of it.
		return bot:GetLocation()
	end
	return point
end
-- Enemies seen in the last maxUnseen seconds that could reach a point soon (the danger map's radius and look-ahead),
-- for the fog guard (#303, games 114-115). 0 before the team's first danger snapshot.
-- The second value is the forecast's count at the spot from the same snapshot (Fu.TeamGroup.ForecastCount: last seen
-- within 2500 in the last 10s, game 212); no extra engine call.
local function LaneFogCount(location, maxUnseen)
	local snap = DangerMap.Snapshot()
	if snap == nil or snap.enemies == nil or location == nil then
		return 0, 0
	end
	local Rules = DangerMap.Rules
	return Rules.Danger(snap.enemies, location.x, location.y, Rules.RADIUS, Rules.HORIZON, maxUnseen),
		Fu.TeamGroup.ForecastCount(snap.enemies, location.x, location.y)
end
-- The fog guard's creep step (#303, games 114-115: game 114 t=1513 Spirit Breaker walked alone to the wave in front of
-- the mid T2, four heroes came out of the fog at t=1516). Clears the wave only from behind the tower: a bot in front of
-- it, or beside it and far, walks to the hold point first; then it hits only the creeps at most FOG_CREEP_FRONT in
-- front of the tower and otherwise waits at the hold point. Logs [SHy-DEFEND] lane-fog act=back|clear|hold.
local function LaneFogCreeps(bot, lane, building, fog, info)
	local TeamGroup = Fu.TeamGroup
	local defendLocation = building:GetLocation()
	local towerToFountain = GetUnitToLocationDistance(building, Fu.GetTeamFountain())
	local botToFountain = bot:DistanceFromFountain()
	local holdSpot =
		vectorAdd(Fu.AdjustLocationWithOffsetTowardsFountain(defendLocation, TeamGroup.HOLD_BEHIND), StableOffset(bot))
	local fountain = Fu.GetTeamFountain()
	local away = TeamGroup.IsInFront(botToFountain, towerToFountain)
		or (
			not TeamGroup.IsBehind(botToFountain, towerToFountain)
			and GetUnitToLocationDistance(bot, defendLocation) > TeamGroup.HOLD_BEHIND + 400
		)
	local best, bestScore, nearest, nearestDist, front = nil, -1, nil, math.huge, 0
	if not away then
		for _, entry in ipairs(EnemyCreepLanes()) do
			local creep = entry.unit
			if
				Fu.IsValid(creep)
				and GetUnitToLocationDistance(creep, defendLocation) <= DefendLaneRules.TOWER_RADIUS
				and Fu.CanBeAttacked(creep)
			then
				if TeamGroup.FogCreepOk(GetUnitToLocationDistance(creep, fountain), towerToFountain) then
					local d = GetUnitToUnitDistance(bot, creep)
					if d <= 900 then
						local score = CreepScore(creep)
						if score > bestScore then
							best, bestScore = creep, score
						end
					end
					if d < nearestDist then
						nearest, nearestDist = creep, d
					end
				else
					front = front + 1
				end
			end
		end
	end
	local target = best or nearest
	local act = away and "back" or (target ~= nil and "clear" or "hold")
	TeamGroup.Log(bot, "fog", act, {
		{ "act", act },
		{ "lane", tostring(laneNames[lane]) },
		{ "tier", info.tier or 0 },
		{ "fog", fog },
		{ "present", info.allies or 0 },
		{ "pos", TeamGroup.IsBehind(botToFountain, towerToFountain) and "behind" or "front" },
		{ "creeps_front", front },
		{ "to_hold", GetUnitToLocationDistance(bot, holdSpot) },
	})
	info.spotLoc = holdSpot
	if target ~= nil then
		return DefendStep(bot, lane, "lane-fog", "fog-" .. act, "attack", target, info)
	end
	return DefendStep(bot, lane, "lane-fog", "fog-" .. act, "move", LaneRouteTo(bot, lane, holdSpot, {}), info)
end
-- T1 / T2 still standing: hold the building, take on heroes there when we can, clear its creeps.
local function LaneDefendThink(bot, lane, building, info)
	local defendLocation = building:GetLocation()
	local offset = StableOffset(bot)
	-- Our wave not winning there: only targets the tower reaches too, else wait behind the tower (#462).
	local wave = HeldWave(building)
	local enemies = Fu.GetEnemiesNearLoc(defendLocation, defendRadius)
	local allies = Fu.TeamGroup.PresentList(Fu.GetAlliesNearLoc(defendLocation, defendRadius), defendLocation)
	info.heroes, info.allies, info.spotLoc = #enemies, #allies, defendLocation
	-- A lone bot (no other of ours at the tower, none grouped with it) and its fog count (#303, games 114-115).
	local othersPresent = 0
	for _, ally in ipairs(allies) do
		if ally ~= bot then
			othersPresent = othersPresent + 1
		end
	end
	local grouped = Fu.TeamGroup.PresentAllies(bot:GetLocation(), Fu.TeamGroup.FOLLOW_RADIUS)
	local lone = Fu.TeamGroup.Lone(othersPresent, grouped)
	if #enemies >= 1 then
		local ancient = GetAncient(ourTeam)
		local ancientLow = ancient ~= nil and ancient:IsAlive() and Fu.GetHP(ancient) < 0.5
		local now = DotaTime()
		-- The enemies at the tower: the heroes in sight, or those seen there in the last FOG_COUNT_SEEN seconds when
		-- more, for every bot, not only a lone one (#303, game 122 t=1897).
		local fog, forecast = LaneFogCount(defendLocation, Fu.TeamGroup.FOG_COUNT_SEEN)
		local laneEnemies = Fu.TeamGroup.LaneEnemies(#enemies, fog, forecast)
		-- What made "stronger" true, for the lane-initiate line (game 120). A power read that counted no enemy hero
		-- while enemies are at the tower does not count (power=blind, game 122).
		-- A read that counted fewer than the 4+ at the tower is judged on its estimate (estRaw, game 213 fix).
		local even, strongerSrc, powerTag, weaker, estRaw = Fu.TeamGroup.LaneStronger({
			present = #allies,
			enemies = laneEnemies,
			ancientLow = ancientLow,
			power = Fu.WeAreStronger(bot, 2500),
			read = bot._weAreStrongerRead,
		})
		-- A grouped push (3+ heroes) at the tower: gather first, go in only with allies grouped that can follow up (#303).
		local group = nil
		-- Our others at the tower already in the fight there: a bot not grouped with them joins (live game 138).
		local engaged, joinTarget, joinAlly = Fu.TeamGroup.EngagedAllies(bot, allies, enemies, Fu.IsValidHero)
		do
			local towerHp = Fu.GetHP(building)
			local action, why, need, floor = Fu.TeamGroup.LaneDecision({
				enemies = laneEnemies,
				present = #allies,
				grouped = grouped,
				towerHp = towerHp,
				stronger = even,
				committed = now < (bot._teamGroupCommitUntil or -999),
				order = bot._defendWhy == "order",
				engaged = engaged,
				weaker = Fu.TeamGroup.PowerNo(bot, weaker, lane),
			})
			if action ~= nil then
				group = {
					action = action,
					why = why,
					need = need,
					grouped = grouped,
					towerHp = towerHp,
					enemies = laneEnemies,
					fog = laneEnemies > #enemies and laneEnemies or nil,
					src = Fu.TeamGroup.LaneSrc(#enemies, fog, forecast),
					floor = floor,
					engaged = engaged,
					power = powerTag,
					estRaw = estRaw,
				}
			end
		end
		if group ~= nil and group.action == "hold" then
			bot._teamGroupCommitUntil = nil
			bot._laneEvenSince = nil
			return LaneGroupHold(bot, lane, building, enemies, allies, group, info)
		end
		if group ~= nil then
			even = true
			bot._laneBackUntil = nil
			bot._teamGroupCommitUntil = now + Fu.TeamGroup.COMMIT_SECONDS
			-- What made the read (game 120): the source of "stronger", the Fu.WeAreStronger raws (cached 0.5s) and the
			-- team's lead.
			Fu.TeamGroup.Log(
				bot,
				"initiate",
				group.why,
				Fu.TeamGroup.AppendInitiateRead({
					{ "lane", tostring(laneNames[lane]) },
					{ "tier", info.tier or 0 },
					{ "enemies", group.enemies or #enemies },
					{ "present", #allies },
					{ "grouped", group.grouped },
					{ "need", group.need },
					{ "tower_hp", group.towerHp or -1 },
					{ "why", group.why },
					{ "seen", #enemies },
					{ "fog", fog },
					{ "forecast", forecast },
					{ "src", Fu.TeamGroup.LaneSrc(#enemies, fog, forecast) },
					{ "engaged", group.engaged or 0 },
				}, group.enemies or #enemies, group.grouped, strongerSrc, powerTag, bot._weAreStrongerRead, estRaw)
			)
			-- Join a fight already on: hit the hero our engaged allies fight, else walk to the nearest of them (not to
			-- the tower or the hold point, where Bex stood at t=846 of live game 138). Only a hero at the tower: an ally's
			-- chase further out is not followed.
			if group.why == "join-fight" then
				if
					Fu.IsValidHero(joinTarget)
					and Fu.CanBeAttacked(joinTarget)
					and GetUnitToLocationDistance(joinTarget, defendLocation) <= defendRadius
				then
					return DefendStep(bot, lane, "lane-fight", "join-fight", "attack", joinTarget, info)
				end
				if joinAlly ~= nil then
					return DefendStep(bot, lane, "lane-defend", "join-fight", "move", joinAlly:GetLocation(), info)
				end
			end
		end
		if even then
			bot._laneEvenSince = bot._laneEvenSince or now
		else
			bot._laneEvenSince = nil
		end
		local stayBack = DefendLaneRules.LaneStayBack(now, even, bot._laneBackUntil, bot._laneEvenSince)
		if not stayBack then
			local attackRange = bot:GetAttackRange()
			local engageRange = attackRange < 900 and 900 or math.min(attackRange, defendRadius)
			local target, targetDist = NearestAttackableHero(defendLocation, defendRadius, bot)
			if target ~= nil and targetDist <= engageRange then
				if wave ~= nil and not DefendLaneRules.InTowerReach(GetUnitToUnitDistance(target, building)) then
					return WaveHold(bot, lane, building, wave, info, offset)
				end
				if wave ~= nil then
					WaveHold(bot, lane, building, wave, info, offset, target)
				end
				return DefendStep(bot, lane, "lane-fight", "heroes-at-building", "attack", target, info)
			end
			-- From the enemy side of the tower, or from the side and far: to the hold point behind it first, round the
			-- enemy heroes (#303). From behind the tower the walk goes straight to it as before.
			local walkTo = vectorAdd(defendLocation, offset)
			local towerToFountain = GetUnitToLocationDistance(building, Fu.GetTeamFountain())
			local botToFountain = bot:DistanceFromFountain()
			if
				Fu.TeamGroup.IsInFront(botToFountain, towerToFountain)
				or (
					not Fu.TeamGroup.IsBehind(botToFountain, towerToFountain)
					and GetUnitToLocationDistance(bot, defendLocation) > Fu.TeamGroup.HOLD_BEHIND + 400
				)
			then
				local holdSpot = vectorAdd(
					Fu.AdjustLocationWithOffsetTowardsFountain(defendLocation, Fu.TeamGroup.HOLD_BEHIND),
					offset
				)
				walkTo = LaneRouteTo(bot, lane, holdSpot, enemies)
			end
			return DefendStep(bot, lane, "lane-defend", "heroes-at-building", "move", walkTo, info)
		end
		-- Outnumbered: back, and hold there (DefendLaneRules.LaneStayBack) instead of flipping back in each think.
		if not even then
			bot._laneBackUntil = now + DefendLaneRules.LANE_BACK_SECONDS
		end
		local fallback = Fu.AdjustLocationWithOffsetTowardsFountain(defendLocation, 400)
		return DefendStep(
			bot,
			lane,
			"lane-back",
			even and "hold-back" or "outnumbered",
			"move",
			LaneRouteTo(bot, lane, vectorAdd(fallback, offset), enemies),
			info
		)
	end
	bot._laneEvenSince = nil
	-- No enemy hero in sight: those seen near the tower in the last seconds count too, and outnumbered by them the bot
	-- waits behind the tower instead of walking to the wave (#294, game 243 t=2054: four bots took lane-wave at the top
	-- T2 with five enemies just out of sight; DefendOutnumbered.LaneWaveSkip, log lane-wave-skip why=fog-outnumbered).
	local DefendOutnumbered = require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered")
	if DefendOutnumbered.LaneWaveSkip(bot, lane, laneNames[lane], building, allies, offset, info, DefendStep) then
		return
	end
	local best, bestScore, nearest, nearestDist = nil, -1, nil, math.huge
	for _, entry in ipairs(EnemyCreepLanes()) do
		local creep = entry.unit
		if
			Fu.IsValid(creep)
			and GetUnitToLocationDistance(creep, defendLocation) <= DefendLaneRules.TOWER_RADIUS
			and Fu.CanBeAttacked(creep)
		then
			info.wave = info.wave + 1
			local d = GetUnitToUnitDistance(bot, creep)
			-- Our wave not winning: a creep out of the tower's reach is left for the tower (#462).
			if wave ~= nil and not DefendLaneRules.InTowerReach(GetUnitToUnitDistance(creep, building)) then
				d = math.huge
			end
			if d <= 900 then
				local score = CreepScore(creep)
				if score > bestScore then
					best, bestScore = creep, score
				end
			end
			if d < nearestDist then
				nearest, nearestDist = creep, d
			end
		end
	end
	local fog = (lone and info.wave > 0) and LaneFogCount(defendLocation, Fu.TeamGroup.FOG_SEEN) or 0
	if Fu.TeamGroup.FogGuard(lone, fog) then
		return LaneFogCreeps(bot, lane, building, fog, info)
	end
	if best ~= nil then
		-- Our wave not winning: best / nearest are creeps in the tower's reach; log the hold with the target (#462).
		WaveHold(bot, lane, building, wave, info, offset, best)
		return DefendStep(bot, lane, "lane-creep", "creeps-near", "attack", best, info)
	end
	if nearest ~= nil then
		WaveHold(bot, lane, building, wave, info, offset, nearest)
		return DefendStep(bot, lane, "lane-wave", "creeps-at-building", "attack", nearest, info)
	end
	-- Our wave not winning and no creep in the tower's reach: wait behind the tower (#462).
	if wave ~= nil then
		return WaveHold(bot, lane, building, wave, info, offset)
	end
	if GetUnitToLocationDistance(bot, defendLocation) > 500 then
		return DefendStep(bot, lane, "lane-defend", "walk", "move", vectorAdd(defendLocation, offset), info)
	end
	return DefendStep(bot, lane, "lane-defend", "hold", "attack-move", vectorAdd(defendLocation, offset), info)
end
-- Does an enemy lane creep fight one of our heroes: its attack target is one of them, or one of them attacks it (#294,
-- game 122)? Both ways, since a hero's own attack target can read nil between swings and during a cast. allies: our
-- real heroes (Fu.GetAlliesNearLoc, humans included). Returns that hero or nil.
local function RimCreepFightsAlly(creep, allies)
	local target = creep:GetAttackTarget()
	for _, ally in ipairs(allies) do
		if target == ally or ally:GetAttackTarget() == creep then
			return ally
		end
	end
	return nil
end
-- Lone poke (#294, live game on 7132d75, 35:50; DefendLaneRules.LonePokeSpot): a bot held at the T4s off a lane rim
-- (LoneRimHold) with a long-range area spell ready steps out on the rim-Ancient line to a spot that reaches the heroes
-- or the wave there, casts, and walks back (the hold's own move once the spell is used). Returns true when it gave this
-- think's order. Log: [SHy-DEFEND] lone-poke act=step|cast|back|skip why= spot= heroDist= spell= aim= on change
-- (act + why; a skip at most every 5s).
function Defend.LonePokeStep(bot, heldLane, info)
	local name = string.gsub(bot:GetUnitName() or "", "npc_dota_hero_", "")
	local entry = DefendLaneRules.LONE_POKE_SPELLS[name]
	if entry == nil then
		return false
	end
	local now = DotaTime()
	local state = bot._lonePoke or { act = "idle" }
	bot._lonePoke = state
	local function report(act, why, spot, heroDist)
		local key = act .. "/" .. tostring(why)
		if act == "idle" then
			state.act, state.key = act, key
			return
		end
		if key ~= state.key and (act ~= "skip" or now >= (state.skipLogAt or -999)) then
			if act == "skip" then
				state.skipLogAt = now + 5
			end
			pcall(
				print,
				string.format(
					"[SHy-DEFEND] t=%.0f %s lone-poke act=%s why=%s spot=%s heroDist=%d spell=%s aim=%s lane=%s",
					now,
					name,
					act,
					tostring(why),
					spot ~= nil and string.format("%d,%d", math.floor(spot.x), math.floor(spot.y)) or "-",
					math.floor(math.min(heroDist or -1, 99999)),
					entry.name,
					tostring(state.aimKind or "-"),
					tostring(laneNames[heldLane] or heldLane)
				)
			)
		end
		state.act, state.key = act, key
	end
	local ability = bot:GetAbilityByName(entry.name)
	if not Fu.CanCastAbility(ability) then
		-- Used (by this step, the hero file or the hold poke) while out on the poke, or no longer ready: back to the hold.
		-- A cast that another script gave while this step walked shows as act=cast why=seen first.
		if
			state.act == "step"
			and ability ~= nil
			and not ability:IsNull()
			and ((ability:GetCooldownTimeRemaining() or 0) > 0 or ability:IsHidden())
		then
			report("cast", "seen", bot:GetLocation(), nil)
		elseif state.act == "step" or state.act == "cast" then
			report("back", state.act == "cast" and "cast" or "not-ready", nil, nil)
		elseif state.act ~= "back" then
			report("idle", "not-ready")
		end
		return false
	end
	local reach = ability:GetCastRange() or 0
	if entry.travel ~= nil then
		local travel = ability:GetSpecialValueInt(entry.travel) or 0
		reach = reach > 0 and math.min(reach, travel) or travel
	end
	local ancient = GetAncient(ourTeam)
	if ancient == nil or reach <= 0 then
		report("skip", "no-data", nil, nil)
		return false
	end
	local rimLoc = getHighGroundWaitPoint(ourTeam, heldLane)
	local rim = { x = rimLoc.x, y = rimLoc.y }
	local ancientLoc = ancient:GetLocation()
	-- Every visible enemy hero for the distance rule; the aim: the hero nearest the rim within LONE_POKE_TARGET_RADIUS,
	-- else the held lane's creep nearest it.
	local heroes, aim, aimKind, aimDist = {}, nil, nil, DefendLaneRules.LONE_POKE_TARGET_RADIUS
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) then
			local loc = enemy:GetLocation()
			heroes[#heroes + 1] = { x = loc.x, y = loc.y }
			local d = GetUnitToLocationDistance(enemy, rimLoc)
			if d <= aimDist and not Fu.IsSuspiciousIllusion(enemy) then
				aim, aimKind, aimDist = loc, "hero", d
			end
		end
	end
	if aim == nil then
		for _, creepEntry in ipairs(EnemyCreepLanes()) do
			local creep = creepEntry.unit
			if creepEntry.lane == heldLane and Fu.IsValid(creep) then
				local d = GetUnitToLocationDistance(creep, rimLoc)
				if d <= aimDist then
					aim, aimKind, aimDist = creep:GetLocation(), "creep", d
				end
			end
		end
	end
	if aim == nil then
		if state.act == "step" then
			report("back", "no-target", nil, nil)
		elseif state.act ~= "back" then
			report("idle", "no-target")
		end
		return false
	end
	state.aimKind = aimKind
	local spirit = bot:HasModifier("modifier_keeper_of_the_light_spirit_form")
	local minHeroDist = DefendLaneRules.LonePokeHeroDist(spirit)
	local aimPoint = { x = aim.x, y = aim.y }
	local botLoc = bot:GetLocation()
	local ancientPoint = { x = ancientLoc.x, y = ancientLoc.y }
	local canHere, hereDist = DefendLaneRules.LonePokeFrom(
		{ x = botLoc.x, y = botLoc.y },
		rim,
		ancientPoint,
		aimPoint,
		heroes,
		reach,
		minHeroDist
	)
	if canHere then
		report("cast", aimKind, botLoc, hereDist)
		bot:Action_UseAbilityOnLocation(ability, aim)
		return true
	end
	local x, y, heroDist = DefendLaneRules.LonePokeSpot(rim, ancientPoint, aimPoint, heroes, reach, minHeroDist)
	if x == nil then
		-- y is the reason here. Keep the hold (the caller's order).
		report("skip", y, nil, heroDist)
		return false
	end
	local spot = Vector(x, y, ancientLoc.z)
	report("step", spirit and "walk-spirit" or "walk", spot, heroDist)
	info.spotLoc = spot
	bot:Action_MoveToLocation(spot)
	return true
end
-- The group-up at the T3 spot when its enemy heroes outnumber us (DefendLaneRules.GroupUpFallback, #294 item 46, night
-- 12-23 fix). Sets info.heroes / info.allies for the hg-step line (enemy heroes near the spot or the bot: game 245
-- t=1088 read heroes=0 with Death Prophet 402 from Techies, 931 from the spot; our heroes near the bot)
-- and info.forceLog on the first think of a fallback. Returns where to fall back to, or nil (hold the spot).
-- Log: [SHy-DEFEND] group-up-fallback to=ally|t4 on entry and on a change of target kind.
function Defend.GroupUpFallbackPoint(bot, point, info, now)
	local R = DefendLaneRules
	local seen, enemies = {}, 0
	local nearBot = Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), R.GROUP_UP_OUTNUMBERED_RADIUS)
	for _, ids in ipairs({ nearBot, Fu.GetLastSeenEnemiesNearLoc(point, R.GROUP_UP_OUTNUMBERED_RADIUS) }) do
		for _, id in ipairs(ids) do
			if not seen[id] then
				seen[id], enemies = true, enemies + 1
			end
		end
	end
	local allies = AlliesWithin(bot, bot:GetLocation(), R.GROUP_UP_ALLY_RADIUS)
	info.heroes, info.allies = enemies, allies
	local latched = (bot._groupUpFallbackUntil or -1) > now
	local ancient = GetAncient(ourTeam)
	if ancient == nil or (enemies <= allies and not latched) then
		bot._groupUpFallbackKind = nil
		return nil
	end
	local behind, names = {}, {}
	for i = 1, #GetTeamPlayers(ourTeam) do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member ~= bot
			and member:IsAlive()
			and not member:IsIllusion()
			and GetUnitToUnitDistance(member, bot) > R.GROUP_UP_ALLY_RADIUS
		then
			local loc = member:GetLocation()
			behind[#behind + 1] = { x = loc.x, y = loc.y }
			names[#behind] = string.gsub(member:GetUnitName(), "npc_dota_hero_", "")
		end
	end
	local t4 = GroupUpPoint(ourTeam)
	local botLoc, ancientLoc = bot:GetLocation(), ancient:GetLocation()
	local to, kind, outnumbered = R.GroupUpFallback({
		enemies = enemies,
		allies = allies,
		spot = { x = point.x, y = point.y },
		ancient = { x = ancientLoc.x, y = ancientLoc.y },
		bot = { x = botLoc.x, y = botLoc.y },
		behind = behind,
		t4 = t4 ~= nil and { x = t4.x, y = t4.y } or nil,
		latchUntil = bot._groupUpFallbackUntil,
		now = now,
	})
	if to == nil then
		bot._groupUpFallbackKind = nil
		return nil
	end
	if outnumbered then
		bot._groupUpFallbackUntil = now + R.GROUP_UP_FALLBACK_LATCH
	end
	if bot._groupUpFallbackKind ~= kind then
		info.forceLog = true
		local allyName = "-"
		for i, ally in ipairs(behind) do
			if ally == to then
				allyName = names[i]
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s group-up-fallback to=%s ally=%s heroes=%d allies=%d nearBot=%d toSpot=%d dist=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				kind,
				allyName,
				enemies,
				allies,
				#nearBot,
				math.floor(GetUnitToLocationDistance(bot, point)),
				math.floor(Fu.GetLocationToLocationDistance(botLoc, Vector(to.x, to.y, ancientLoc.z)))
			)
		)
	end
	bot._groupUpFallbackKind = kind
	return Vector(to.x, to.y, ancientLoc.z)
end
-- May the bot hit target, an enemy hero in its reach, from the T3 wait (DefendLaneRules.GroupUpHitOk, #294 game 245
-- t=1088)? rim: the sieged lane's rim read (nil: none). Log: [SHy-DEFEND] group-up-no-hit why=outnumbered|held, 5s.
function Defend.GroupUpMayHit(bot, point, rim, target, info, now)
	local allies = rim ~= nil and AlliesWithin(bot, rim.loc, 2500) or info.allies
	local ok, heroes, outnumbered = DefendLaneRules.GroupUpHitOk({
		nearHeroes = info.heroes,
		rimHeroes = rim ~= nil and rim.heroes or nil,
		heroesOnWay = rim ~= nil and rim.heroesOnWay or nil,
		heroEta = rim ~= nil and rim.heroEta or nil,
		allies = allies,
		holdUntil = bot._groupUpNoHitUntil,
		now = now,
	})
	if outnumbered then
		bot._groupUpNoHitUntil = now + DefendLaneRules.GROUP_UP_FALLBACK_LATCH
	end
	if not ok and now >= (bot._groupUpNoHitLogAt or -999) then
		bot._groupUpNoHitLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s group-up-no-hit why=%s heroes=%d allies=%d target=%s dist=%d toSpot=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				outnumbered and "outnumbered" or "held",
				heroes,
				allies,
				(string.gsub(target:GetUnitName() or "?", "npc_dota_hero_", "")),
				math.floor(GetUnitToUnitDistance(bot, target)),
				math.floor(GetUnitToLocationDistance(bot, point))
			)
		)
	end
	return ok
end
-- The zone creep a base defender hits (DefendLaneRules.HgSweepTarget; #294, maintainer 2026-12-19): from the team's 1s
-- list of zone creeps (BaseAssignment hg.list), within radius of the bot (nil: any), the nearest, a siege / mega creep
-- or one on the Ancient first; the last pick kept HG_TARGET_LATCH s (bot._hgZoneTarget). Returns the pick
-- ({ key = creep, dist, prio, front }, nil: none), the candidate count and whether the last pick was kept.
local function ZoneCreepPick(bot, hg, radius)
	local cands = {}
	for _, c in ipairs(hg.list) do
		local unit = c.unit
		if Fu.IsValid(unit) and Fu.CanBeAttacked(unit) then
			local d = GetUnitToUnitDistance(bot, unit)
			if radius == nil or d <= radius then
				cands[#cands + 1] = { key = unit, dist = d, prio = c.prio, front = c.front }
			end
		end
	end
	local pick, memo, kept = DefendLaneRules.HgSweepTarget(cands, bot._hgZoneTarget, DotaTime())
	bot._hgZoneTarget = memo
	return pick, #cands, kept
end
-- The zone's sweep state (no enemy hero in or near our high ground for HG_HERO_LATCH s): a bot with a rim hits the zone
-- creep nearest to it, whatever its lane or rim, so nobody idles on an empty lane spot or walks past creeps to reach its
-- own (game 210, 56:00: Huskar paced between the creeps on the Ancient and his spot while the rest hit the T4s). A wave
-- in front of a T3 too big for the heroes there (LoneWaveBackOff) is left to the rim code's hg-wait; inside the T3 line
-- there is no building left to fall back to. Log: hg-step step=hg-sweep dist= target= kept=. Returns true when it
-- gave the order.
local function HgSweepStep(bot, lane, hg, rawRim, info)
	local pick, count, kept = ZoneCreepPick(bot, hg, nil)
	if pick == nil then
		return false
	end
	local creepLoc = pick.key:GetLocation()
	if pick.front then
		local wave = 0
		for _, c in ipairs(hg.list) do
			if Fu.IsValid(c.unit) and GetUnitToLocationDistance(c.unit, creepLoc) <= 1200 then
				wave = wave + 1
			end
		end
		local helpers = AlliesWithin(bot, creepLoc, 2500)
		if DefendLaneRules.LoneWaveBackOff(wave, helpers, Fu.GetPosition(bot) >= 4, Fu.GetHP(bot)) then
			return false
		end
	end
	info.wave, info.spotLane, info.spotLoc, info.zoneKept = count, "zone", creepLoc, kept
	DefendStep(bot, lane, "hg-sweep", rawRim == "base" and "base-rim" or "zone", "attack", pick.key, info)
	return true
end
function Defend.DefendThink(bot, lane)
	if Fu.CanNotUseAction(bot) then
		-- A bot holding behind a tower that casts (its own spell rules): lane-chip act=cast (#303).
		Fu.TeamGroup.LogChipCast(bot)
		return
	end
	-- A forced defend order (#222): a far bot TPs first when that is clearly faster (game 077: they walked).
	if HumanOrders.TravelThink(bot, "defend", lane) then
		return
	end
	-- #325 (game 097, 27:00): one enemy hero on us that we beat (bots/lib/systems/duel_rules.lua): hit it.
	do
		local DuelRules = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
		local verdict, duelTarget = DuelRules.Read(bot)
		if verdict == "take" and duelTarget ~= nil and Fu.CanBeAttacked(duelTarget) then
			-- Game 101 (Huskar t=1001-1011): only while the target is in reach (DuelRules.TakeInReach), not a chase
			-- of a hero walking off from the defend mode.
			local distance = GetUnitToUnitDistance(bot, duelTarget)
			if DuelRules.TakeInReach(distance, bot:GetAttackRange()) then
				bot:Action_AttackUnit(duelTarget, true)
				return
			end
			local now = DotaTime()
			if now >= (bot._duelTakeSkipLogAt or -999) then
				bot._duelTakeSkipLogAt = now + 3
				local botTarget = bot:GetTarget()
				pcall(
					print,
					string.format(
						"[SHy-FIGHT] t=%.0f %s duel-take-skip why=range target=%s dist=%.0f reach=%.0f botTarget=%s",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						(string.gsub(duelTarget:GetUnitName(), "npc_dota_hero_", "")),
						distance,
						(bot:GetAttackRange() or 150) + DuelRules.TAKE_REACH_EXTRA,
						botTarget ~= nil
								and not botTarget:IsNull()
								and (string.gsub(botTarget:GetUnitName() or "?", "npc_dota_", ""))
							or "none"
					)
				)
			end
		end
	end
	local now = DotaTime()
	local offset = StableOffset(bot)
	local ancient = GetAncient(ourTeam)
	local ancientLoc = ancient ~= nil and ancient:GetLocation() or Fu.GetTeamFountain()
	local homeSpot = Fu.AdjustLocationWithOffsetTowardsFountain(ancientLoc, 300)
	local building, tier = LaneBuildingEntry(lane)
	-- last= / since= on the hg-step line: the bot's last hg-fight / hg-back and the seconds since it switched to it, read
	-- before this think's step (#294 item 10: a re-print of a held hg-fight 2s before the switch to hg-back looked
	-- like a flip under HG_STEP_HOLD).
	local info = {
		tier = tier,
		wave = 0,
		heroes = 0,
		spotLane = lane,
		hgLast = bot._hgFightBackStep,
		hgSince = bot._hgFightBackAt ~= nil and now - bot._hgFightBackAt or -1,
	}
	-- The last stand at our Ancient (#294): before the base rim and a leftover group-up, which walk out to the hero.
	if Defend.LastStandStep(bot, lane, info) then
		return
	end
	-- The "base" rim is the Ancient, whichever defend mode the lane label mapped to (#295). Game 092 sent
	-- a base-assign lane=base bot to that lane's group-up while the heroes hit the tier-4 towers.
	-- A !def order or a T1/T2 defend uses this Think too: only a base lane walks to the Ancient.
	local assignment = BaseAssignment()
	local rawRim = assignment.active and assignment.assign[bot:GetPlayerID()] or nil
	-- The high-ground zone rule (#294, maintainer 2026-12-19: "yes please try to build high ground rule"; BaseAssignment
	-- hg). Sweep state: a bot with a rim hits the zone creep nearest to it (HgSweepStep), not while an enemy hero hits it,
	-- in a siege group-up, held at the T4s (LoneRimHold), or on a rim that gathers for RIM_GROUP_HEROES+ heroes walking up
	-- (those are further out than the zone's "near").
	local hg = assignment.active and assignment.hg or nil
	local sweepRim = rawRim ~= nil and assignment.rims ~= nil and assignment.rims[rawRim] or nil
	if
		rawRim ~= nil
		and hg ~= nil
		and hg.mode == "sweep"
		and IsBaseLane(lane)
		and not (assignment.loneHold ~= nil and assignment.loneHold[bot:GetPlayerID()] ~= nil)
		and assignment.gather ~= rawRim
		and (sweepRim == nil or (sweepRim.heroesOnWay or 0) < DefendLaneRules.RIM_GROUP_HEROES)
		and (bot._defendGroupUpUntil or -1) <= now
		and not bot:WasRecentlyDamagedByAnyHero(2)
		and HgSweepStep(bot, lane, hg, rawRim, info)
	then
		return
	end
	-- Heroes state: the threat point is where the enemy heroes inside our T3 line stand (hg.point). A bot with a rim
	-- groups there (the high-ground step below, with that point as its rim and the zone creeps within HG_GROUP_RADIUS
	-- as its wave), unless they stand at the Ancient (the base rim's steps and ancient-heroes below) or the bot is held
	-- at the T4s (LoneRimHold).
	local heroPoint = nil
	if
		rawRim ~= nil
		and hg ~= nil
		and hg.mode == "heroes"
		and hg.point ~= nil
		and IsBaseLane(lane)
		and not (assignment.loneHold ~= nil and assignment.loneHold[bot:GetPlayerID()] ~= nil)
		and Fu.GetLocationToLocationDistance(hg.point, ancientLoc) > DefendLaneRules.BASE_RADIUS
	then
		heroPoint = hg.point
	end
	if rawRim == "base" and IsBaseLane(lane) and heroPoint == nil then
		local heroesAtAncient = ancient ~= nil
				and #Fu.GetLastSeenEnemiesNearLoc(ancientLoc, DefendLaneRules.BASE_RADIUS)
			or 0
		local baseRim = assignment.rims ~= nil and assignment.rims.base or nil
		if baseRim ~= nil then
			heroesAtAncient = math.max(heroesAtAncient, baseRim.heroes or 0)
		end
		-- A bot held off a lane rim 3+ enemy heroes walk to (DefendLaneRules.LoneRimHold, #294) waits at the T4s.
		local loneHeld = assignment.loneHold ~= nil and assignment.loneHold[bot:GetPlayerID()] ~= nil
		local baseSpot = loneHeld and GroupUpPoint(ourTeam) or homeSpot
		local baseWhy = loneHeld and "lone-hold" or "base-rim"
		info.heroes, info.spotLoc, info.spotLane = heroesAtAncient, baseSpot, "base"
		-- allies= on this step's hg-step line: our heroes at the Ancient, this bot included (#294, game 119: every
		-- ancient-heroes line read allies=0, the field was never set on this path).
		info.allies = #Fu.GetAlliesNearLoc(ancientLoc, DefendLaneRules.BASE_RADIUS)
		local target, targetDist = NearestAttackableHero(ancientLoc, DefendLaneRules.BASE_RADIUS + 400, bot)
		if target ~= nil and targetDist <= 1600 then
			return DefendStep(bot, lane, "ancient-heroes", baseWhy, "attack", target, info)
		end
		local creep, creepCount = BaseCreepTarget(ancient)
		if creep ~= nil then
			info.wave = creepCount
			return DefendStep(bot, lane, "ancient-creeps", baseWhy, "attack", creep, info)
		end
		-- Held with a long-range spell ready: poke the rim from a safe spot behind our tower (#294, live 35:50).
		if loneHeld and Defend.LonePokeStep(bot, assignment.loneHold[bot:GetPlayerID()], info) then
			return
		end
		if GetUnitToLocationDistance(bot, baseSpot) > 600 then
			return DefendStep(bot, lane, "ancient-heroes", baseWhy, "move", baseSpot, info)
		end
		local holdAt = loneHeld and baseSpot or ancientLoc
		return DefendStep(bot, lane, "ancient-heroes", baseWhy, "attack-move", vectorAdd(holdAt, offset), info)
	end
	-- Group-up (GetDefendDesireHelper): go to the group point and hold there; hit an enemy hero that comes within reach.
	if
		(bot._defendGroupUpUntil or -1) > now
		and bot._defendGroupUpPoint ~= nil
		and (bot._defendGroupUpLane == nil or bot._defendGroupUpLane == lane)
	then
		local point = bot._defendGroupUpPoint
		info.spotLoc = point
		-- Outnumbered at the T3 spot: fall back to the nearest ally behind it or the T4 point (#294 item 46).
		if bot._defendGroupUpSpot == "t3" then
			local fallTo = Defend.GroupUpFallbackPoint(bot, point, info, now)
			if fallTo ~= nil then
				return DefendStep(bot, lane, "group-up", "outnumbered-fallback", "move", fallTo, info)
			end
		end
		local reach = math.max(700, bot:GetAttackRange() + 150)
		local closeEnemies = bot:GetNearbyHeroes(reach, true, BotMode.None) or {}
		-- The group-up line's minHero= / reach= (#294 item 46, diagnose): the closest enemy hero while at the point.
		bot._groupUpReach = reach
		if GetUnitToLocationDistance(bot, point) <= 1200 then
			local nearEnemies = bot:GetNearbyHeroes(1600, true, BotMode.None) or {}
			if Fu.IsValidHero(nearEnemies[1]) then
				local d = GetUnitToUnitDistance(bot, nearEnemies[1])
				if bot._groupUpMinHero == nil or d < bot._groupUpMinHero then
					bot._groupUpMinHero = d
				end
			end
		end
		if
			Fu.IsValidHero(closeEnemies[1])
			and Fu.CanBeAttacked(closeEnemies[1])
			and GetUnitToLocationDistance(bot, point) <= 1200
			and (
				bot._defendGroupUpSpot ~= "t3"
				or Defend.GroupUpMayHit(
					bot,
					point,
					assignment.rims ~= nil and assignment.rims[bot._defendGroupUpLane or lane] or nil,
					closeEnemies[1],
					info,
					now
				)
			)
		then
			-- heroes= / allies= within 1200 of the bot on the T4 spot's line too (0 on every one until game 251).
			if bot._defendGroupUpSpot ~= "t3" then
				info.heroes = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
				info.allies = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
			end
			return DefendStep(bot, lane, "group-up", "enemy-in-reach", "attack", closeEnemies[1], info)
		end
		if GetUnitToLocationDistance(bot, point) > 300 then
			local walkTo = GroupUpWalk(bot, point)
			if walkTo == nil then
				return
			end
			local walkWhy = bot._groupUpRoute ~= nil and bot._groupUpRoute.via ~= "direct" and "walk-around" or "walk"
			return DefendStep(bot, lane, "group-up", walkWhy, "move", vectorAdd(walkTo, offset), info)
		end
		return DefendStep(bot, lane, "group-up", "hold", "attack-move", vectorAdd(point, offset), info)
	end
	-- Enemy heroes at our Ancient (within 1400: the T4s and the Ancient, not the rims ~1800-2100 out, which are the
	-- high-ground steps' call): every defender goes home.
	local heroesAtAncient = ancient ~= nil and #Fu.GetLastSeenEnemiesNearLoc(ancientLoc, DefendLaneRules.BASE_RADIUS)
		or 0
	if heroesAtAncient > 0 then
		info.heroes, info.spotLoc = heroesAtAncient, homeSpot
		info.allies = #Fu.GetAlliesNearLoc(ancientLoc, DefendLaneRules.BASE_RADIUS)
		local target, targetDist = NearestAttackableHero(ancientLoc, DefendLaneRules.BASE_RADIUS + 400, bot)
		if target ~= nil and targetDist <= 1600 then
			return DefendStep(bot, lane, "ancient-heroes", "fight", "attack", target, info)
		end
		-- A hero seen at the Ancient but not attackable now (dead, fogged, out of reach): the creeps on it first.
		local creep, creepCount = BaseCreepTarget(ancient)
		if creep ~= nil then
			info.wave = creepCount
			return DefendStep(bot, lane, "ancient-creeps", "fight", "attack", creep, info)
		end
		if GetUnitToLocationDistance(bot, homeSpot) > 600 then
			return DefendStep(bot, lane, "ancient-heroes", "walk", "move", homeSpot, info)
		end
		return DefendStep(bot, lane, "ancient-heroes", "hold", "attack-move", vectorAdd(ancientLoc, offset), info)
	end
	-- Hit by heroes and outnumbered around the bot: step back toward the fountain.
	if bot:WasRecentlyDamagedByAnyHero(2) then
		local enemiesNearMe = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
		if #enemiesNearMe > #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200) and not Fu.WeAreStronger(bot, 1600) then
			info.heroes = #enemiesNearMe
			local away = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 600)
			return DefendStep(bot, lane, "back-off", "hit-outnumbered", "move", away, info)
		end
	end
	local baseDefence = building == nil or tier >= 4
	if not baseDefence and tier <= 2 then
		-- #388: a bot counted for the tower's contest TPs in with the others, without the lone-TP hold.
		if not DefendForecast.ContestCounted(bot, lane) then
			DefendTpHold(bot, lane, building:GetLocation())
		end
		-- #388: a forecast pre-defender waits behind the tower before the hits; a hold-only one (1-2 of ours against 3+
		-- heroes) stays there while they are at it.
		local holdSpot, holdWhy = DefendForecast.HoldSpot(bot, lane, building)
		-- The wait before the hits: a sent bot may farm a camp near the hold spot instead (forecast-farm).
		if DefendForecast.FarmThink(bot, lane, building, holdSpot, holdWhy) then
			return
		end
		if holdSpot ~= nil then
			info.spotLoc = holdSpot
			if holdWhy == "hold-only" or GetUnitToLocationDistance(bot, holdSpot) > 300 then
				return DefendStep(bot, lane, "forecast-hold", holdWhy, "move", holdSpot, info)
			end
			return DefendStep(bot, lane, "forecast-hold", holdWhy, "attack-move", vectorAdd(holdSpot, offset), info)
		end
		return LaneDefendThink(bot, lane, building, info)
	end
	-- High ground: the T3 is the furthest building, or it is down. Hold the rim and meet the wave there.
	-- In a base defence the bot holds the rim the team gave it (BaseAssignment): a lane's rim, or "base" (the T4s / the
	-- Ancient). Without one (an urgent defence, or a T3 still standing) the mode lane's rim.
	local spotLane = lane
	local assignment = IsBaseLane(lane) and BaseAssignment() or nil
	local rimLane = assignment ~= nil and assignment.active and assignment.assign[bot:GetPlayerID()] or nil
	if rimLane ~= nil then
		spotLane = rimLane
	end
	local zoneHeroes = heroPoint ~= nil and rimLane ~= nil
	if zoneHeroes then
		spotLane = "zone"
	end
	info.spotLane = spotLane
	local rim = heroPoint
	if not zoneHeroes then
		rim = spotLane == "base" and homeSpot or getHighGroundWaitPoint(ourTeam, spotLane)
	end
	DefendTpHold(bot, lane, rim)
	-- The wave: an assigned bot meets only its own rim's wave (no walking to another rim); otherwise the lane's wave and
	-- the base creeps.
	-- A creep of the rim's lane fighting one of our heroes up to DefendLaneRules.ALLY_FIGHT_RADIUS out widens the wave
	-- to that radius for ALLY_FIGHT_HOLD seconds (#294, game 122 39:42: Huskar fought the mega wave ~1200 out alone
	-- while Templar Assassin, Lone Druid and the bear stood on the rim with `hg-spot wave=0`).
	local creepLanes = EnemyCreepLanes()
	local engagedAlly, rimFightAllies = nil, nil
	if spotLane ~= "base" and not zoneHeroes then
		for _, entry in ipairs(creepLanes) do
			local creep = entry.unit
			if
				entry.lane == spotLane
				and entry.laneCreep
				and Fu.IsValid(creep)
				and DefendLaneRules.InAllyFightBand(GetUnitToLocationDistance(creep, rim))
			then
				rimFightAllies = rimFightAllies or Fu.GetAlliesNearLoc(rim, DefendLaneRules.ALLY_FIGHT_RADIUS + 1000)
				engagedAlly = RimCreepFightsAlly(creep, rimFightAllies)
				if engagedAlly ~= nil then
					break
				end
			end
		end
	end
	if bot._rimFightLane ~= spotLane then
		bot._rimFightLane, bot._rimFightAt, bot._rimFightAlly = spotLane, nil, nil
	end
	if engagedAlly ~= nil then
		bot._rimFightAt = now
		bot._rimFightAlly = string.gsub(engagedAlly:GetUnitName() or "?", "npc_dota_hero_", "")
	end
	local allyRadius, allyWide = DefendLaneRules.RimWaveRadius(engagedAlly ~= nil, bot._rimFightAt, now)
	-- No enemy hero can be near the rim (its base-assign read, DefendLaneRules.RimClearHeroes): the wave reaches
	-- RIM_CLEAR_RADIUS (#294, game 231 32:52: Primal Beast and Io on the mid rim with `wave=0` while the rim read wave=11
	-- 1600-2600 out). Log: hg-step clear=on waveOut= (the wave creeps past the step-down) or clear=off clearHeroes=.
	local rimRead = assignment ~= nil and assignment.rims ~= nil and assignment.rims[spotLane] or nil
	local clearHeroes = nil
	if spotLane ~= "base" and not zoneHeroes and rimRead ~= nil then
		clearHeroes = rimRead.clearHeroes
	end
	local waveRadius, clearOn = DefendLaneRules.RimClearRadius(allyRadius, clearHeroes)
	local waveOut = 0
	if spotLane ~= "base" and not zoneHeroes then
		info.clearOn, info.clearHeroes = clearOn, clearHeroes
	end
	local best, bestScore, nearest, nearestDist = nil, -1, nil, math.huge
	-- The best / nearest creep's distance to the rim when only the widened radius counts it (nil: inside the step-down).
	local bestOut, nearestOut = nil, nil
	-- The best / nearest creep's distance to the rim (nil: a base creep or the zone), for the step-down rule, and the
	-- summons the rim's wave left out (#294, live game 213: DefendLaneRules.IsLaneCreepName / RimWaveStepDown).
	local bestRimDist, nearestRimDist, summons = nil, nil, 0
	if zoneHeroes then
		-- The heroes state's wave: the zone creeps within HG_GROUP_RADIUS of the bot, nearest first (siege first).
		local pick, count, kept = ZoneCreepPick(bot, hg, DefendLaneRules.HG_GROUP_RADIUS)
		info.wave, info.zoneKept = count, kept
		if pick ~= nil then
			best, nearest, nearestDist = pick.key, pick.key, pick.dist
		end
	else
		for _, entry in ipairs(creepLanes) do
			local creep = entry.unit
			local mine = entry.lane == spotLane or rimLane == nil and entry.lane == "base"
			if mine and Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
				local isBase = entry.lane == "base"
				local rimDist = not isBase and GetUnitToLocationDistance(creep, rim) or nil
				local inWave, widened = DefendLaneRules.InRimWave(isBase, rimDist, waveRadius)
				-- A lane rim's wave is lane creeps only: no walk down the ramp to a summon (game 213 39:25, Warlock's
				-- imp). The hg-spot attack-move still hits one that walks onto the rim.
				if inWave and not isBase and not entry.laneCreep then
					inWave, summons = false, summons + 1
				end
				if inWave then
					info.wave = info.wave + 1
					if widened then
						waveOut = waveOut + 1
					end
					local d = GetUnitToUnitDistance(bot, creep)
					if d <= 1200 then
						local score = CreepScore(creep)
						if score > bestScore then
							best, bestScore, bestOut, bestRimDist = creep, score, widened and rimDist or nil, rimDist
						end
					end
					if d < nearestDist then
						nearest, nearestDist, nearestOut, nearestRimDist = creep, d, widened and rimDist or nil, rimDist
					end
				end
			end
		end
	end
	info.waveOut = waveOut
	local stronger = Fu.WeAreStronger(bot, 2500)
	local waveTarget = best or nearest
	local waveSafe = false
	if waveTarget ~= nil then
		local heroesByWave = #Fu.GetLastSeenEnemiesNearLoc(waveTarget:GetLocation(), 1200)
		waveSafe = heroesByWave == 0
			or stronger
			or AlliesWithin(bot, waveTarget:GetLocation(), 2000) >= heroesByWave + 1
	end
	local heroesAtRim = #Fu.GetLastSeenEnemiesNearLoc(rim, 1600)
	local alliesAtRim = AlliesWithin(bot, rim, 2500)
	info.heroes, info.allies, info.spotLoc = heroesAtRim, alliesAtRim, rim
	-- No step down to a wave the enemy heroes walk up with unless we are more (DefendLaneRules.RimWaveStepDown, #294 live
	-- game 213 39:25: `heroesSeen=4 heroEta=8` on the top rim, three bots walked down). Log: hg-wave-skip why=
	-- heroes-behind (the wave creep left for the rim), why=heroes-held (only the last outnumbered read's count stops it,
	-- RIM_WAVE_HOLD, game 245 t=2013), or why=summon (only summons in the wave: no step down at all). allies= on it
	-- counts this bot only within the same 2500 of the rim as the others (RimStepAllies).
	local waveSkipWhy, waveSkipHeroes, waveSkipRimDist = nil, 0, nil
	local stepAllies = DefendLaneRules.RimStepAllies(alliesAtRim, GetUnitToLocationDistance(bot, rim), 2500)
	if bot._hgWaveHold ~= nil and bot._hgWaveHold.lane ~= spotLane then
		bot._hgWaveHold = nil
	end
	if waveTarget ~= nil and waveSafe and heroesAtRim == 0 then
		local targetRimDist = nearestRimDist
		if best ~= nil then
			targetRimDist = bestRimDist
		end
		local stepOk, behind, stepHeld = DefendLaneRules.RimWaveStepDown({
			rimDist = (not zoneHeroes and spotLane ~= "base") and targetRimDist or nil,
			heroesByWave = #Fu.GetLastSeenEnemiesNearLoc(
				waveTarget:GetLocation(),
				DefendLaneRules.RIM_WAVE_HEROES_RADIUS
			),
			heroesOnWay = rimRead ~= nil and rimRead.heroesOnWay or nil,
			heroEta = rimRead ~= nil and rimRead.heroEta or nil,
			allies = stepAllies,
			hold = bot._hgWaveHold,
			now = now,
		})
		if not stepOk then
			if not stepHeld then
				bot._hgWaveHold = { lane = spotLane, heroes = behind, at = now }
			end
			waveSafe, waveSkipWhy = false, stepHeld and "heroes-held" or "heroes-behind"
			waveSkipHeroes, waveSkipRimDist = behind, targetRimDist
		end
	elseif waveTarget == nil and summons > 0 and heroesAtRim == 0 then
		waveSkipWhy = "summon"
	end
	-- Printed at most every 5s per bot, or 1s after a switch between the two reasons; a think with no skip does not reset
	-- it (the strength read in waveSafe can waver within a second, game 095).
	local sinceSkipLog = now - (bot._hgWaveSkipAt or -999)
	if waveSkipWhy ~= nil and (sinceSkipLog >= 5 or (waveSkipWhy ~= bot._hgWaveSkipWhy and sinceSkipLog >= 1)) then
		bot._hgWaveSkipAt, bot._hgWaveSkipWhy = now, waveSkipWhy
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-wave-skip why=%s lane=%s wave=%d summons=%d heroes=%d allies=%d rimDist=%s target=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				waveSkipWhy,
				tostring(laneNames[spotLane] or spotLane),
				info.wave,
				summons,
				waveSkipHeroes,
				stepAllies,
				waveSkipRimDist ~= nil and string.format("%.0f", waveSkipRimDist) or "-",
				waveTarget ~= nil and (string.gsub(waveTarget:GetUnitName() or "?", "npc_dota_", "")) or "-"
			)
		)
	end
	local step = DefendLaneRules.HighGroundStep({
		heroesAtAncient = 0,
		heroesAtRim = heroesAtRim,
		alliesAtRim = alliesAtRim,
		stronger = stronger,
		waveNear = best ~= nil,
		wave = info.wave,
		waveSafe = waveSafe,
		ancientHit = AncientBeingHit(ancient),
	})
	-- Outnumbered at a lane rim, the heroes seen near it in the last seconds counted: hg-back, not a fight held at
	-- the rim (#294, game 243 t=2164: three bots held the top rim against five and died at t=2173;
	-- DefendOutnumbered.RimStep, log hg-fight-leash act=fall-back). The base rim keeps its own rules.
	-- The heroes state has it too, as lane=zone: one verdict for the team at the spot in our base where they stand.
	-- Game 253 t=2508: three of ours were back at the Ancient from four, one strength read said stronger, they walked
	-- out again, and all of ours died for one of theirs.
	step = require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered").RimStep(
		bot,
		step,
		zoneHeroes and "zone" or laneNames[spotLane],
		rim,
		info
	)
	-- hg-fight and hg-back flip on one think's strength read (#294, game 095 t=4043: both in one second, heroes=4
	-- allies=2): the other of the two waits DefendLaneRules.HG_STEP_HOLD seconds.
	-- The clock restarts on a switch and on a re-entry after another step (#294, game 100 t=2539: Huskar's hg-fight
	-- after group-up kept a 437s-old stamp, so hg-back followed in the same second). since= then reads the seconds
	-- since the bot last entered the step it leaves.
	local rawStep = step
	step = DefendLaneRules.HoldHighGroundStep(step, bot._hgFightBackStep, now - (bot._hgFightBackAt or -999))
	if
		DefendLaneRules.HighGroundPairEntered(
			step,
			rawStep,
			bot._hgFightBackStep,
			bot._hgPrevStep,
			now - (bot._hgPrevStepAt or -999)
		)
	then
		-- Every switch prints (the per-step throttle would hide it), so `step=hg-back last=hg-fight since=` reads
		-- how long ago the bot entered the other step. A re-entry of the same step does not print.
		info.forceLog = step ~= bot._hgFightBackStep
		bot._hgFightBackStep, bot._hgFightBackAt = step, now
	end
	local why = rimLane ~= nil and "base-assigned"
		or (baseDefence and "base-unassigned" or (tier == 3 and "t3" or "lane"))
	if zoneHeroes then
		why = "zone-heroes"
	end
	-- With the T3 standing, just behind it; once it is down, back to the Ancient (hg-back and hg-wait).
	local backSpot = homeSpot
	-- isAliveBuilding, not Fu.IsValidBuilding: that rejects an invulnerable T3 (Glyph, or its T2 still up; game 069).
	-- The heroes state: they are past the T3 already, so back to the Ancient.
	if tier == 3 and isAliveBuilding(GetTower(ourTeam, tier3TowerIds[lane])) and not zoneHeroes then
		backSpot = Fu.AdjustLocationWithOffsetTowardsFountain(rim, 400)
	end
	-- A wave too big for the heroes there or TPing in (DefendLaneRules.LoneWaveBackOff, #294 game 099 32:30: Dark
	-- Willow alone on 9 creeps): the bot waits behind the next building and lets it tank until help arrives.
	if step == "hg-near" or step == "hg-wave" then
		local helpers = alliesAtRim + #Fu.Utils.GetAllyIdsInTpToLocation(rim, 2500)
		local isSupport = Fu.GetPosition(bot) >= 4
		if DefendLaneRules.LoneWaveBackOff(info.wave, helpers, isSupport, Fu.GetHP(bot)) then
			info.allies = helpers
			-- A ranged bot still hits the creeps on our building when no enemy hero is on the lane (#400).
			local hitCreep, hitSkip = Defend.LoneWaveHitCreep(
				bot,
				spotLane ~= "base" and spotLane or lane,
				spotLane,
				rim,
				rimLane == nil or spotLane == "base"
			)
			-- A creep that turned off the building or a spot near the margin: keep hitting the same creep for
			-- DefendLaneRules.LONE_HIT_HOLD after the switch (no attack / walk-back flip every think).
			local held = bot._loneHitCreep
			if
				hitCreep == nil
				and (hitSkip == "too-close" or hitSkip == "no-creep")
				and bot._loneWaveWhy == "lone-wave-hit"
				and now - (bot._loneWaveWhyAt or -999) < DefendLaneRules.LONE_HIT_HOLD
				and Fu.IsValid(held)
				and Fu.CanBeAttacked(held)
			then
				hitCreep = held
			end
			local hitWhy = hitCreep ~= nil and "lone-wave-hit" or "lone-wave"
			if hitWhy ~= bot._loneWaveWhy then
				-- A switch prints at once, at most every LONE_HIT_HOLD seconds.
				info.forceLog = info.forceLog or now >= (bot._loneWaveLogAt or -999)
				bot._loneWaveLogAt = now + DefendLaneRules.LONE_HIT_HOLD
				bot._loneWaveWhy, bot._loneWaveWhyAt = hitWhy, now
			end
			bot._loneHitCreep = hitCreep
			if hitCreep ~= nil then
				local hitLog =
					string.format("%s creepDist=%d", hitWhy, math.floor(GetUnitToUnitDistance(bot, hitCreep)))
				return DefendStep(bot, lane, "hg-wait", hitLog, "attack", hitCreep, info)
			end
			Defend.LoneWaveSkipLog(bot, hitSkip, info.wave)
			if GetUnitToLocationDistance(bot, backSpot) > 400 then
				return DefendStep(bot, lane, "hg-wait", "lone-wave", "move", backSpot, info)
			end
			return DefendStep(bot, lane, "hg-wait", "lone-wave", "attack-move", vectorAdd(backSpot, offset), info)
		end
	end
	-- The wave creep it walks to is out past the step-down, counted only because an ally fights that wave (#294, game
	-- 122): why=ally-fighting ally= rimDist=, printed at once on entry (the 5s per-step throttle would hide it), at most
	-- once per 5s (best / nearest can swap between a creep inside and one outside the step-down as they take damage).
	local allyFightOut = step == "hg-near" and best ~= nil and bestOut
		or step == "hg-wave" and nearest ~= nil and nearestOut
		or nil
	-- Past the step-down with no ally fight there, only the clear radius counts it (no enemy hero can be near, #294 game
	-- 231): why=wave-out rimDist=, printed at once on entry the same way.
	local outWhy = nil
	if allyFightOut ~= nil then
		outWhy = DefendLaneRules.RimOutWhy(allyFightOut, allyWide, clearOn) or "ally-fighting"
		why = outWhy
		info.allyFightRimDist = allyFightOut
		if outWhy == "ally-fighting" then
			info.allyFight = bot._rimFightAlly or "?"
		end
		if bot._hgOutWhy ~= outWhy and now - (bot._hgAllyFightLogAt or -999) >= 5 then
			info.forceLog, bot._hgAllyFightLogAt = true, now
		end
	end
	bot._hgOutWhy = outWhy
	if step == "hg-fight" then
		-- Only a hero within reach of the bot: no chase down the ramp, out of the T3's range.
		local attackRange = bot:GetAttackRange()
		local engageRange = attackRange < 900 and 900 or math.min(attackRange, defendRadius)
		local target, targetDist = NearestAttackableHero(rim, 1600, bot)
		-- A lane rim's leash while the heroes coming up its lane are not clearly fewer (DefendLaneRules.HgFightLeash,
		-- #294 item 44, night 12-23 fix). Log: [SHy-DEFEND] hg-fight-leash act= on a change, else once per 5s.
		if spotLane ~= "base" and not zoneHeroes then
			local inReach = target ~= nil and targetDist <= engageRange
			local targetRimDist = inReach and GetUnitToLocationDistance(target, rim) or nil
			local botRimDist = GetUnitToLocationDistance(bot, rim)
			local act, enemies = DefendLaneRules.HgFightLeash({
				allies = alliesAtRim,
				heroesAtRim = heroesAtRim,
				heroesOnWay = rimRead ~= nil and rimRead.heroesOnWay or nil,
				heroEta = rimRead ~= nil and rimRead.heroEta or nil,
				targetRimDist = targetRimDist,
				botRimDist = botRimDist,
			})
			local leashKey = act or "free"
			if
				(act ~= nil or bot._hgLeashAct ~= nil)
				and (leashKey ~= (bot._hgLeashAct or "free") or now - (bot._hgLeashLogAt or -999) >= 5)
			then
				bot._hgLeashLogAt = now
				pcall(
					print,
					string.format(
						"[SHy-DEFEND] t=%.0f %s hg-fight-leash lane=%s act=%s enemies=%d allies=%d heroesAtRim=%d target=%s targetRimDist=%s toSpot=%d",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(laneNames[spotLane] or spotLane),
						leashKey,
						enemies,
						alliesAtRim,
						heroesAtRim,
						target ~= nil and (string.gsub(target:GetUnitName() or "?", "npc_dota_hero_", "")) or "-",
						targetRimDist ~= nil and string.format("%.0f", targetRimDist) or "-",
						math.floor(botRimDist)
					)
				)
			end
			bot._hgLeashAct = act
			if act == "back" then
				return DefendStep(bot, lane, step, "leash-back", "move", rim, info)
			elseif act == "hold" then
				return DefendStep(bot, lane, step, why, "attack-move", vectorAdd(rim, offset), info)
			end
		end
		if target ~= nil and targetDist <= engageRange then
			return DefendStep(bot, lane, step, why, "attack", target, info)
		end
		return DefendStep(bot, lane, step, why, "attack-move", vectorAdd(rim, offset), info)
	elseif step == "hg-back" then
		if GetUnitToLocationDistance(bot, backSpot) > 400 then
			return DefendStep(bot, lane, step, why, "move", backSpot, info)
		end
		return DefendStep(bot, lane, step, why, "attack-move", vectorAdd(backSpot, offset), info)
	elseif step == "hg-near" and best ~= nil then
		return DefendStep(bot, lane, step, why, "attack", best, info)
	elseif step == "hg-wave" and nearest ~= nil then
		return DefendStep(bot, lane, step, why, "attack", nearest, info)
	elseif step == "ancient-hit" then
		if GetUnitToLocationDistance(bot, homeSpot) > 1200 then
			return DefendStep(bot, lane, step, why, "move", homeSpot, info)
		end
		return DefendStep(bot, lane, step, why, "attack-move", vectorAdd(ancientLoc, offset), info)
	end
	-- The wave fights below the step-down with no enemy hero on the lane: walk out and hit it (#400).
	if step == "hg-spot" and Defend.HighGroundMeet(bot, lane, rim, info, why) then
		return
	end
	if info.wave > 0 then
		why = why .. "+wave-unsafe"
	end
	if GetUnitToLocationDistance(bot, rim) > 1200 then
		return DefendStep(bot, lane, "hg-spot", why, "move", vectorAdd(rim, offset), info)
	end
	return DefendStep(bot, lane, "hg-spot", why, "attack-move", vectorAdd(rim, offset), info)
end
Defend.BasePushWindow = basePushWindow
return Defend
