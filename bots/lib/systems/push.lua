-- Push desire and which lane the team should push.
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
local function arraySome(self, callback, thisArg)
	for i = 1, #self do
		if callback(thisArg, self[i], i - 1, self) then
			return true
		end
	end
	return false
end
local Push = {}
local refreshThreatState, getGameState, getLocationState, getUnitState, discountLaneCost, getLaneTargetBuilding, enemyAncient, lastThreatTick, teamPushLane, enemyHeroesAtAncient, enemyHeroesOnHighGround, laneFrontHasEnemies, wasDefendPinged, recentDefendTime, maxPushDesire, lockedPushLane, lockedPushLaneUntil, isBotOnlyGame, pushAfterDefendUntil, lastDefendDesire, pushAfterDefendSeconds, stateCacheSeconds, gameStateCache, locationStateCache, unitStateCache, ancientThreatRadius, laneTargetCache
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local Barracks = Dota.Barracks
local BotMode = Dota.BotMode
local BotModeDesire = Dota.BotModeDesire
local DamageType = Dota.DamageType
local Lane = Dota.Lane
local Team = Dota.Team
local Tower = Dota.Tower
local UnitType = Dota.UnitType
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local isValidUnit = Utils.IsValidUnit
local getLocationToLocationDistance = Utils.GetLocationToLocationDistance
local radiantFountainTpPoint = Utils.RadiantFountainTpPoint
local direFountainTpPoint = Utils.DireFountainTpPoint
local Cache = require(GetScriptDirectory() .. "/lib/systems/cache")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
-- Our base is being hit. A fresh kill must not pull the team away from it, since
-- defend desire tops out at 0.6 and the kill floor is 0.91 or 0.99.
local BASE_CREEP_RADIUS = 1600
local baseThreat = { exposed = false, why = "" }
local function ReadBaseThreat(ancient, heroesAtAncient, heroesOnHG)
	local threat = { exposed = false, why = "", creeps = 0, ancHP = 1 }
	if ancient == nil or not ancient:IsAlive() then
		return threat
	end
	threat.ancHP = ancient:GetHealth() / math.max(1, ancient:GetMaxHealth())
	local loc = ancient:GetLocation()
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if unit ~= nil and unit:IsAlive() and GetUnitToLocationDistance(unit, loc) <= BASE_CREEP_RADIUS then
			threat.creeps = threat.creeps + 1
		end
	end
	local why = {}
	if (heroesAtAncient or 0) >= 1 then
		why[#why + 1] = "heroes=" .. heroesAtAncient
	end
	if (heroesOnHG or 0) >= 1 then
		why[#why + 1] = "hg=" .. heroesOnHG
	end
	if threat.ancHP < 0.95 then
		why[#why + 1] = string.format("anc=%.2f", threat.ancHP)
	end
	if threat.creeps >= 2 then
		why[#why + 1] = "creeps=" .. threat.creeps
	end
	threat.exposed = #why > 0
	threat.why = table.concat(why, ",")
	threat.heroes = (heroesAtAncient or 0) + (heroesOnHG or 0)
	return threat
end
-- Creeps only (no enemy hero at the Ancient or on high ground): only the allies closest to the
-- Ancient stay for it, 1 (2 with 8+ creeps or the Ancient below 95%); the rest may take the kill
-- push. Game 018: after Radiant lost barracks, super creeps kept 2+ creeps near the Ancient most
-- of the time, so all five held 75 kill windows (54:55: Gyrocopter, Techies and Warlock dead,
-- held for 4 creeps) and Dire lost no building after 47:28 while Radiant had 22 kills to 8.
local function MustStayForBase(bot)
	if not baseThreat.exposed then
		return false
	end
	if (baseThreat.heroes or 0) >= 1 then
		return true
	end
	local ancient = GetAncient(GetTeam())
	if ancient == nil then
		return true
	end
	local keep = ((baseThreat.creeps or 0) >= 8 or (baseThreat.ancHP or 1) < 0.95) and 2 or 1
	local myDist = GetUnitToUnitDistance(bot, ancient)
	local closer = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= nil
			and ally ~= bot
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(ally, ancient) < myDist
		then
			closer = closer + 1
		end
	end
	return closer < keep
end
local getGlobalGameState = Cache.getGlobalGameState
local getGlobalLocationState = Cache.getGlobalLocationState
local getCachedAlliesNearLoc = Cache.getCachedAlliesNearLoc
local getCachedEnemiesNearLoc = Cache.getCachedEnemiesNearLoc
local autoCleanupCache = Cache.autoCleanupCache
local NativeOperators = require(GetScriptDirectory() .. "/lib/vendor/native_operators")
local add = NativeOperators.add
local CacheKeys = require(GetScriptDirectory() .. "/lib/systems/cache_keys")
function refreshThreatState(team)
	local gameTime = GameTime()
	if math.floor(gameTime * 10) == lastThreatTick then
		return
	end
	lastThreatTick = math.floor(gameTime * 10)
	local gameState = getGlobalGameState()
	local ourAncient = gameState.ourAncient
	enemyHeroesAtAncient = ourAncient ~= nil
			and Fu.Utils.CountEnemyHeroesNear(ourAncient:GetLocation(), ancientThreatRadius)
		or 0
	enemyHeroesOnHighGround = Fu.Utils.CountEnemyHeroesOnHighGround(team)
	baseThreat = ReadBaseThreat(ourAncient, enemyHeroesAtAncient, enemyHeroesOnHighGround)
	laneFrontHasEnemies = {}
	for _, lane in ipairs({ Lane.Top, Lane.Mid, Lane.Bot }) do
		local laneFrontLocation = GetLaneFrontLocation(team, lane, 0)
		laneFrontHasEnemies[lane] = Push.LaneFrontBlocked(team, lane, laneFrontLocation)
	end
	local gameStates = Fu.Utils.GameStates
	wasDefendPinged = gameStates ~= nil
		and gameStates.defendPings ~= nil
		and gameTime - gameStates.defendPings.pingedTime <= 5
	recentDefendTime = (gameStates or {}).recentDefendTime or 0
	teamPushLane = nil
end
-- Lane-front gate (#12, game 084 43:52-43:59; bots/lib/systems/tempo_rules.lua LaneFrontBlocks): 2+ enemy heroes
-- within 2200 of the lane front block the lane's push only when they outnumber our heroes there (within 2200, or in
-- that lane's push mode within 4000: walking in), or when we have fewer alive. It used to block on 2 enemies whatever
-- our numbers. The ally count is read only with 2+ enemies there, at most once per second per lane.
-- Logs (per team and lane, on change, repeated every 15s): [SHy-PUSH] push-gate why=lane-front-enemies / push-keep
-- why=outnumber.
local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
local LANE_FRONT_RADIUS = 2200
local LANE_FRONT_WALK_IN = 4000
local LANE_PUSH_MODE = {
	[Lane.Top] = BotMode.PushTowerTop,
	[Lane.Mid] = BotMode.PushTowerMid,
	[Lane.Bot] = BotMode.PushTowerBot,
}
local laneFrontAllies, laneFrontLog = {}, {}
local function CountLaneFrontAllies(lane, laneFrontLocation)
	local count = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local dist = GetUnitToLocationDistance(ally, laneFrontLocation)
			if
				dist <= LANE_FRONT_RADIUS
				or dist <= LANE_FRONT_WALK_IN and ally:GetActiveMode() == LANE_PUSH_MODE[lane]
			then
				count = count + 1
			end
		end
	end
	return count
end
local function LogLaneFront(team, lane, why, enemies, allies, aliveUs, aliveThem)
	local now = DotaTime()
	local byTeam = laneFrontLog[team] or {}
	laneFrontLog[team] = byTeam
	local last = byTeam[lane] or { why = nil, at = -999 }
	local changed = last.why ~= why
	if changed and now - last.at < 3 or not changed and (why == nil or now - last.at < 15) then
		return
	end
	byTeam[lane] = { why = why, at = now }
	if why == nil then
		return
	end
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s %s lane=%d enemies=%d allies=%d alive=%d/%d",
			now,
			team == TEAM_DIRE and "dire" or "radiant",
			(why == "outnumber" or why == "alive-lead") and ("push-keep why=" .. why)
				or ("push-gate why=lane-front-enemies gate=" .. tostring(why)),
			lane,
			enemies,
			allies,
			aliveUs,
			aliveThem
		)
	)
end
function Push.LaneFrontBlocked(team, lane, laneFrontLocation)
	local enemies = Fu.Utils.CountEnemyHeroesNear(laneFrontLocation, LANE_FRONT_RADIUS)
	if enemies < TempoRules.LANE_FRONT_MIN_ENEMIES then
		LogLaneFront(team, lane, nil, enemies, 0, 0, 0)
		return false
	end
	local now = DotaTime()
	local byTeam = laneFrontAllies[team] or {}
	laneFrontAllies[team] = byTeam
	local cached = byTeam[lane]
	if cached == nil or now - cached.at >= 1 or now < cached.at then
		cached = { at = now, allies = CountLaneFrontAllies(lane, laneFrontLocation) }
		byTeam[lane] = cached
	end
	local gameState = getGlobalGameState()
	local aliveUs, aliveThem = gameState.aliveAllyCount or 0, gameState.aliveEnemyCount or 0
	local blocked, why = TempoRules.LaneFrontBlocks(enemies, cached.allies, aliveUs, aliveThem)
	LogLaneFront(team, lane, why, enemies, cached.allies, aliveUs, aliveThem)
	return blocked
end
function getGameState()
	local now = DotaTime()
	if gameStateCache and now - gameStateCache.lastUpdate < stateCacheSeconds then
		return Cache.OwnLaningPhase(gameStateCache, "push")
	end
	local team = GetTeam()
	local enemyTeam = GetOpposingTeam()
	local dotaTime = DotaTime()
	local gameMode = GetGameMode()
	local currentTime = gameMode == 23 and dotaTime * 2 or dotaTime
	gameStateCache = {
		lastUpdate = now,
		currentTime = currentTime,
		gameMode = gameMode,
		team = team,
		enemyTeam = enemyTeam,
		ourAncient = GetAncient(team),
		enemyAncient = GetAncient(enemyTeam),
		aliveAllyCount = Fu.GetNumOfAliveHeroes(false),
		aliveEnemyCount = Fu.GetNumOfAliveHeroes(true),
		aliveAllyCoreCount = Fu.GetAliveCoreCount(false),
		aliveEnemyCoreCount = Fu.GetAliveCoreCount(true),
		teamNetworth = Fu.GetInventoryNetworth(),
		enemyNetworth = select(2, Fu.GetInventoryNetworth()),
		averageLevel = Fu.GetAverageLevel(false),
		hasAegis = Fu.DoesTeamHaveAegis(),
		isEarlyGame = Fu.IsEarlyGame(),
		isMidGame = Fu.IsMidGame(),
		isLateGame = Fu.IsLateGame(),
		isLaningPhase = Fu.IsInLaningPhase(),
	}
	return Cache.OwnLaningPhase(gameStateCache, "push")
end
function getLocationState()
	local now = DotaTime()
	if locationStateCache and now - locationStateCache.lastUpdate < stateCacheSeconds then
		return locationStateCache
	end
	local team = GetTeam()
	locationStateCache = {
		lastUpdate = now,
		laneFronts = {
			[Lane.Top] = GetLaneFrontLocation(team, Lane.Top, 0),
			[Lane.Mid] = GetLaneFrontLocation(team, Lane.Mid, 0),
			[Lane.Bot] = GetLaneFrontLocation(team, Lane.Bot, 0),
		},
		teamFountain = Fu.GetTeamFountain(),
		enemyFountain = Fu.GetTeamFountain(),
		roshanLocation = Fu.GetCurrentRoshanLocation(),
		tormentorLocation = Fu.GetTormentorLocation(team),
		tormentorWaitingLocation = Fu.GetTormentorWaitingLocation(team),
	}
	return locationStateCache
end
function getUnitState()
	local now = DotaTime()
	if unitStateCache and now - unitStateCache.lastUpdate < stateCacheSeconds then
		return unitStateCache
	end
	unitStateCache = {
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
	}
	return unitStateCache
end
function Push.GetPushDesireHelper(bot, lane)
	if bot.laneToPush == nil then
		bot.laneToPush = lane
	end
	maxPushDesire = 0.525
	autoCleanupCache()
	local gameState = getGlobalGameState()
	local locationState = getGlobalLocationState()
	local team = gameState.team
	refreshThreatState(team)
	local killWindow = KillWindow.Tick()
	local killOpen = killWindow.fresh >= 1
		and not killWindow.buyback
		and gameState.aliveAllyCount > gameState.aliveEnemyCount
		and Fu.GetHP(bot) >= 0.3
	local killPush = killOpen and enemyHeroesAtAncient < 1 and not MustStayForBase(bot)
	if killOpen and not killPush then
		KillWindow.LogPushHeld(bot, lane, killWindow, baseThreat.why)
	end
	if killWindow.buyback then
		return BotModeDesire.None
	end
	local activeMode = bot:GetActiveMode()
	local isAssignedLane = bot:GetAssignedLane() == lane
	enemyAncient = gameState.enemyAncient
	if gameState.isLateGame then
		maxPushDesire = 0.65
	elseif gameState.isMidGame then
		maxPushDesire = 0.575
	end
	if gameState.isLaningPhase and not isAssignedLane and Fu.IsCore(bot) then
		return BotModeDesire.None
	end
	if gameState.aliveAllyCount <= gameState.aliveEnemyCount - 2 then
		return BotModeDesire.None
	end
	if wasDefendPinged then
		return BotModeDesire.None
	end
	-- Base threat still cancels most pushes, but allow finishing a live HG fight.
	if enemyHeroesAtAncient >= 1 then
		local isNearEnemyAncient = enemyAncient and GetUnitToUnitDistance(bot, enemyAncient) < 2500
		local alliesNearby = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
		if not (isNearEnemyAncient and alliesNearby >= 3 and gameState.aliveAllyCount >= gameState.aliveEnemyCount) then
			return BotModeDesire.None
		end
	end
	if laneFrontHasEnemies[lane] then
		return BotModeDesire.None
	end
	if gameState.isLaningPhase then
		do
			local i = 1
			while i <= 5 do
				local teamMember = GetTeamMember(i)
				if teamMember ~= nil and teamMember:GetLevel() < 6 then
					return BotModeDesire.None
				end
				i = i + 1
			end
		end
	end
	local nearbyAllies = Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
	local allyCoreCount = 0
	local enemyCoreCount = 0
	for _, allyHero in ipairs(nearbyAllies) do
		if Fu.IsValidHero(allyHero) and Fu.IsCore(allyHero) then
			allyCoreCount = allyCoreCount + 1
		end
	end
	for _, enemyHero in ipairs(nearbyEnemies) do
		if Fu.IsValidHero(enemyHero) and Fu.IsCore(enemyHero) then
			enemyCoreCount = enemyCoreCount + 1
		end
	end
	if
		#nearbyAllies < #nearbyEnemies and allyCoreCount < enemyCoreCount
		or #nearbyAllies <= 1 and #nearbyEnemies > 0
	then
		return BotModeDesire.None
	end
	if activeMode == BotMode.PushTowerTop then
		bot.laneToPush = Lane.Top
	elseif activeMode == BotMode.PushTowerMid then
		bot.laneToPush = Lane.Mid
	elseif activeMode == BotMode.PushTowerBot then
		bot.laneToPush = Lane.Bot
	end
	local alliesNearBot = getCachedAlliesNearLoc(bot:GetLocation(), 1600)
	local enemiesNearBot = getCachedEnemiesNearLoc(bot:GetLocation(), 1600)
	local enemyFountainTpPoint = team == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local laneFrontLocation = GetLaneFrontLocation(team, lane, 0)
	if #alliesNearBot <= 1 and gameState.aliveEnemyCount >= 3 then
		return BotModeDesire.None
	end
	local isNearEnemyFountain = getLocationToLocationDistance(laneFrontLocation, enemyFountainTpPoint) < 5000
	if isNearEnemyFountain and (#alliesNearBot < 3 or gameState.aliveAllyCount < gameState.aliveEnemyCount) then
		maxPushDesire = math.min(maxPushDesire, 0.15)
	end
	if Fu.GetHP(bot) < 0.5 then
		maxPushDesire = math.min(maxPushDesire, 0.25)
	end
	if gameState.aliveEnemyCount >= 5 and gameState.aliveAllyCount <= gameState.aliveEnemyCount then
		maxPushDesire = math.min(maxPushDesire, 0.41)
	end
	if Fu.IsDoingRoshan(bot) and #Fu.GetAlliesNearLoc(locationState.roshanLocation, 2800) >= 3 then
		return BotModeDesire.None
	end
	local ourAncient = gameState.ourAncient
	if Fu.IsValidBuilding(ourAncient) and Push.IsHealthyInsideFountain(bot) then
		local enemiesNearAncient = Fu.GetEnemiesNearLoc(ourAncient:GetLocation(), 1000)
		if
			gameState.aliveAllyCount >= #enemiesNearAncient
			and gameState.aliveAllyCoreCount >= gameState.aliveEnemyCoreCount
		then
			return 0.6
		end
	end
	if
		enemyAncient
		and GetUnitToUnitDistance(bot, enemyAncient) < 1000
		and Fu.CanBeAttacked(enemyAncient)
		and Fu.GetHP(bot) > 0.4
		and not Push.HasBackdoorProtect(enemyAncient)
	then
		bot:SetTarget(enemyAncient)
		bot:Action_AttackUnit(enemyAncient, true)
		return 0.6
	end
	-- Game 037 (30:34 and 33:36, 3-0 each): with all five Dire alive and Dire ahead, the lock capped
	-- push to 0.40 at the Dire bottom T2 and the bots stayed there (capped push was still their top
	-- mode) until Dire came. Behind (enemy net worth 2000+ higher, or our average level 1+ lower) with
	-- every enemy alive and the lane's next target a T2 or deeper: no push on that lane. An Aegis push
	-- still goes. The per-lane flag (GameStates.enemyHalfOff[lane]) also walks farm off the enemy half
	-- on that lane for 20s (mode_farm_generic).
	do
		local enemyPlayers = #GetTeamPlayers(GetOpposingTeam())
		local allEnemiesAlive = enemyPlayers > 0 and gameState.aliveEnemyCount >= enemyPlayers
		local behindNetworth = (gameState.enemyNetworth or 0) > (gameState.teamNetworth or 0) + 2000
		local behindLevel = Fu.GetAverageLevel(true) >= (gameState.averageLevel or 0) + 1
		local tier = Push.GetLaneBuildingTier(lane)
		if
			allEnemiesAlive
			and gameState.aliveEnemyCount >= gameState.aliveAllyCount
			and (behindNetworth or behindLevel)
			and tier >= 2
			and not (gameState.hasAegis and gameState.aliveAllyCount >= 4)
			and not gameState.isLaningPhase
		then
			Fu.Utils.GameStates = Fu.Utils.GameStates or {}
			Fu.Utils.GameStates.enemyHalfOff = Fu.Utils.GameStates.enemyHalfOff or {}
			Fu.Utils.GameStates.enemyHalfOff[lane] = DotaTime() + 20
			if DotaTime() >= (bot._pushBehindLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._pushBehindLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-PUSH] t=%.0f %s behind-stop lane=%s tier=%d alive=%d/%d nw=%d/%d lvl=%.1f/%.1f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(lane),
						tier,
						gameState.aliveAllyCount,
						gameState.aliveEnemyCount,
						math.floor(gameState.teamNetworth or 0),
						math.floor(gameState.enemyNetworth or 0),
						gameState.averageLevel or 0,
						Fu.GetAverageLevel(true)
					)
				)
			end
			return BotModeDesire.None
		end
	end
	local attackTarget = bot:GetAttackTarget()
	-- Wait for creeps instead of fully dropping push when glyph/backdoor is up.
	if Fu.IsValidBuilding(attackTarget) and Push.HasBackdoorProtect(attackTarget) then
		maxPushDesire = math.min(maxPushDesire, 0.25)
	end
	local anyLaneBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Top)
		or not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Mid)
		or not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Bot)
	local isSiegingAncient = false
	if anyLaneBarracksDown and enemyAncient then
		local distanceToAncient = GetUnitToUnitDistance(bot, enemyAncient)
		local alliesNearAncient = Fu.GetAlliesNearLoc(enemyAncient:GetLocation(), 3000)
		if distanceToAncient < 3000 and #alliesNearAncient >= 2 then
			isSiegingAncient = true
		end
	end
	local aliveAllyCount = gameState.aliveAllyCount
	local aliveEnemyCount = gameState.aliveEnemyCount
	if teamPushLane == nil then
		teamPushLane = Push.WhichLaneToPush(bot, lane)
	end
	local isTeamPushLane = teamPushLane == lane
	local hasHumanEnemy = Fu.Utils.IsHumanPlayerInTeam(GetOpposingTeam())
	if hasHumanEnemy then
		local laneTarget = getLaneTargetBuilding(lane)
		if laneTarget == nil or not Fu.IsValidBuilding(laneTarget) then
			return BotModeDesire.None
		end
	else
		local distanceToEnemyFountain = getLocationToLocationDistance(bot:GetLocation(), enemyFountainTpPoint)
		local isBotNearEnemyFountain = distanceToEnemyFountain < 5000
		local botLaneToPush = bot.laneToPush
		local isLaneBarracksAlive = Fu.Utils.IsAnyBarracksOnLaneAlive(false, lane)
		if isBotNearEnemyFountain and lane == botLaneToPush and isLaneBarracksAlive then
		elseif not isTeamPushLane then
			return BotModeDesire.None
		end
	end
	local pushingTeammates = 0
	local teamPlayers = GetTeamPlayers(gameState.team)
	do
		local i = 1
		while i <= #teamPlayers do
			local teamMember = GetTeamMember(i)
			if teamMember ~= nil and teamMember:IsAlive() and teamMember ~= bot then
				local memberMode = teamMember:GetActiveMode()
				local isMemberPushing = memberMode == BotMode.PushTowerTop
					or memberMode == BotMode.PushTowerMid
					or memberMode == BotMode.PushTowerBot
				local isMemberAtFront = GetUnitToLocationDistance(teamMember, laneFrontLocation) < 2500
				if isMemberPushing or isMemberAtFront then
					pushingTeammates = pushingTeammates + 1
				end
			end
			i = i + 1
		end
	end
	if isBotOnlyGame == nil then
		isBotOnlyGame = not Fu.Utils.IsHumanPlayerInTeam(GetTeam())
			and not Fu.Utils.IsHumanPlayerInTeam(GetOpposingTeam())
	end
	if isBotOnlyGame and not gameState.isLaningPhase and not gameState.isEarlyGame then
		if pushingTeammates >= 2 and lane == teamPushLane then
			local laneFront = GetLaneFrontLocation(team, lane, 0)
			local ourFountainTpPoint = team == Team.Radiant and radiantFountainTpPoint or direFountainTpPoint
			local distanceToOurFountain = getLocationToLocationDistance(laneFront, ourFountainTpPoint)
			local distanceToEnemyFountain = getLocationToLocationDistance(laneFront, enemyFountainTpPoint)
			if distanceToEnemyFountain < distanceToOurFountain then
				lockedPushLane = lane
				lockedPushLaneUntil = DotaTime() + 8
			end
		end
		if lockedPushLane ~= nil and DotaTime() < lockedPushLaneUntil then
			if lane == lockedPushLane then
				-- Game 036 (23:25, 30:01, 35:11): this lock returned before every later safety cap, so
				-- four bots stayed on the Dire high ground with all 5 Dire alive and got wiped. The
				-- caps now apply inside the lock: maxPushDesire already holds the HG / own-HP / 5-alive caps.
				local lockDesire = math.max(0.55, RemapValClamped(GetPushLaneDesire(lane), 0, 1, 0, maxPushDesire))
				local capReason = nil
				if maxPushDesire < lockDesire then
					lockDesire, capReason = maxPushDesire, "cap"
				end
				if #alliesNearBot <= 1 and #enemiesNearBot >= 2 and lockDesire > 0.2 then
					lockDesire, capReason = 0.2, "alone-vs-2"
				end
				if
					enemyAncient
					and Push.GetLaneBuildingTier(lane) >= 2
					and GetUnitToUnitDistance(bot, enemyAncient) < 6000
					and #alliesNearBot < gameState.aliveEnemyCount
					and lockDesire > 0.4
				then
					lockDesire, capReason = 0.4, "fewer-than-alive"
				end
				if isNearEnemyFountain and #alliesNearBot >= 2 then
					local hurtCount, hpSum = 0, 0
					for _, allyHero in ipairs(alliesNearBot) do
						if Fu.IsValidHero(allyHero) then
							local allyHp = Fu.GetHP(allyHero)
							hpSum = hpSum + allyHp
							if allyHp < 0.4 then
								hurtCount = hurtCount + 1
							end
						end
					end
					if
						hurtCount >= 2
						and hpSum / #alliesNearBot < 0.6
						and gameState.aliveEnemyCount >= #alliesNearBot - 2
						and lockDesire > 0.15
					then
						lockDesire, capReason = 0.15, "group-hurt"
					end
				end
				if capReason ~= nil and DotaTime() >= (bot._pushLockCapLogAt or -999) and not Fu.IsMeepoClone(bot) then
					bot._pushLockCapLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s lock-capped lane=%s why=%s desire=%.2f allies=%d enemies=%d alive=%d/%d hg=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tostring(lane),
							capReason,
							lockDesire,
							#alliesNearBot,
							#enemiesNearBot,
							gameState.aliveAllyCount,
							gameState.aliveEnemyCount,
							tostring(isNearEnemyFountain)
						)
					)
				end
				return lockDesire
			else
				return BotModeDesire.None
			end
		else
			lockedPushLane = nil
		end
	end
	local laneDesire = RemapValClamped(GetPushLaneDesire(lane), 0, 1, 0, maxPushDesire)
	local botLevel = bot:GetLevel()
	local hpRatio = Fu.GetHP(bot)
	local allyCoreCount = gameState.aliveAllyCoreCount
	local enemyCoreCount = gameState.aliveEnemyCoreCount
	local canPush = aliveEnemyCount == 0
		or allyCoreCount >= enemyCoreCount
		or allyCoreCount >= 1 and aliveAllyCount >= aliveEnemyCount + 2
		or enemyAncient and GetUnitToUnitDistance(bot, enemyAncient) < 3500 and #alliesNearBot >= #enemiesNearBot
	if not canPush then
		return BotModeDesire.None
	end
	if not gameState.isEarlyGame then
		if gameState.hasAegis and aliveAllyCount >= 4 then
			laneDesire = laneDesire + 0.25
			maxPushDesire = math.max(maxPushDesire, 0.6)
		end
		if aliveAllyCount >= aliveEnemyCount and gameState.averageLevel >= 12 then
			local networthLead = gameState.teamNetworth - gameState.enemyNetworth
			laneDesire = laneDesire + RemapValClamped(networthLead, 5000, 10000, 0, 0.5)
		end
	end
	local isReadyToPush = botLevel >= 6
		and (
			not gameState.isLaningPhase
			or aliveAllyCount >= aliveEnemyCount + 2
			or aliveEnemyCount <= 2 and aliveAllyCount >= 4
		)
	if enemyHeroesOnHighGround >= 2 and DotaTime() - recentDefendTime < 10 then
		return BotModeDesire.None
	end
	if enemyAncient and Push.GetLaneBuildingTier(lane) >= 2 then
		local distanceToEnemyAncient = GetUnitToUnitDistance(bot, enemyAncient)
		if
			distanceToEnemyAncient < 6000
			and #alliesNearBot + 1 < aliveEnemyCount
			and hpRatio < 0.65
			and not (killPush and #alliesNearBot >= 2 and #enemiesNearBot < #alliesNearBot)
		then
			return BotModeDesire.None
		elseif distanceToEnemyAncient < 6000 and #alliesNearBot < aliveEnemyCount then
			maxPushDesire = math.min(maxPushDesire, 0.4)
		end
	end
	local pushDesire = math.min(math.max(laneDesire, 0), maxPushDesire)
	local earlyGameEnd = gameState.gameMode == 23 and 12 * 60 or 15 * 60
	if DotaTime() < earlyGameEnd then
		local laneTier = Push.GetLaneBuildingTier(lane)
		if laneTier >= 3 then
			local deadEnemyCount = 5 - aliveEnemyCount
			if deadEnemyCount < 2 then
				local otherLanes = lane == Lane.Top and { Lane.Mid, Lane.Bot }
					or (lane == Lane.Mid and { Lane.Top, Lane.Bot } or { Lane.Top, Lane.Mid })
				local anyOtherLaneOpen = arraySome(otherLanes, function(_, otherLane)
					return Push.GetLaneBuildingTier(otherLane) <= 2
				end)
				if anyOtherLaneOpen then
					pushDesire = math.min(pushDesire, 0.1)
				end
			end
		end
	end
	if #alliesNearBot <= 1 and #enemiesNearBot >= 2 then
		pushDesire = math.min(pushDesire, 0.2)
	end
	local groupHurt = false
	if isNearEnemyFountain and #alliesNearBot >= 2 then
		local hurtCount = 0
		local hpSum = 0
		for _, allyHero in ipairs(alliesNearBot) do
			if Fu.IsValidHero(allyHero) then
				local allyHp = Fu.GetHP(allyHero)
				hpSum = hpSum + allyHp
				if allyHp < 0.4 then
					hurtCount = hurtCount + 1
				end
			end
		end
		local averageHp = #alliesNearBot > 0 and hpSum / #alliesNearBot or 1
		if hurtCount >= 2 and averageHp < 0.6 and aliveEnemyCount >= #alliesNearBot - 2 then
			pushDesire = math.min(pushDesire, 0.15)
			groupHurt = true
		end
	end
	if isBotOnlyGame then
		if not gameState.isLaningPhase then
			pushDesire = math.max(pushDesire, 0.02)
		end
		if isReadyToPush and hpRatio > 0.4 and not gameState.isEarlyGame then
			if aliveEnemyCount <= 2 and aliveAllyCount >= 4 then
				pushDesire = math.max(pushDesire, aliveEnemyCount == 0 and 0.525 or 0.45)
			end
			if isSiegingAncient then
				pushDesire = math.max(pushDesire, 0.5)
			end
		end
		if isTeamPushLane and Fu.GetPosition(bot) >= 4 then
			local laneMode = lane == Lane.Top and BotMode.PushTowerTop
				or (lane == Lane.Mid and BotMode.PushTowerMid or BotMode.PushTowerBot)
			local laneModeAllies = 0
			do
				local i = 1
				while i <= #GetTeamPlayers(GetTeam()) do
					local teamMember = GetTeamMember(i)
					if
						teamMember
						and teamMember ~= bot
						and teamMember:IsAlive()
						and teamMember:GetActiveMode() == laneMode
					then
						laneModeAllies = laneModeAllies + 1
					end
					i = i + 1
				end
			end
			if laneModeAllies >= 3 then
				pushDesire = math.max(pushDesire, maxPushDesire)
			end
		end
	end
	if isBotOnlyGame then
		local defendDesire = GetDefendLaneDesire(lane)
		local previousDefendDesire = lastDefendDesire[lane] or 0
		lastDefendDesire[lane] = defendDesire
		if previousDefendDesire > 0.3 and defendDesire < 0.15 then
			pushAfterDefendUntil[lane] = DotaTime() + pushAfterDefendSeconds
		end
		if pushAfterDefendUntil[lane] and DotaTime() < pushAfterDefendUntil[lane] then
			pushDesire = math.max(pushDesire, 0.45)
		end
	end
	-- A fresh kill lifts the high-ground caps. Buyback already returned none above.
	if
		killPush
		and not groupHurt
		and #alliesNearBot >= 2
		and #enemiesNearBot < #alliesNearBot
		and (teamPushLane == nil or teamPushLane == lane)
		and not Push.KillPushRimHeld(bot, lane, killWindow)
	then
		-- One death beats farm (VERYHIGH ~0.9) and loses to a close outpost (0.95).
		-- Two deaths beat the outpost channel itself (0.98 on the point).
		local floor = 0.91
		if killWindow.fresh >= 2 and Fu.GetHP(bot) >= 0.4 then
			floor = 0.99
		end
		if pushDesire < floor then
			KillWindow.LogPush(
				bot,
				lane,
				pushDesire,
				floor,
				killWindow,
				Fu.GetHP(bot),
				gameState.aliveAllyCount,
				gameState.aliveEnemyCount
			)
			pushDesire = floor
		end
	end
	return pushDesire
end
function discountLaneCost(cost, location)
	local alliesNearLocation = #Fu.GetAlliesNearLoc(location, 1600)
	return cost / (1 + 0.25 * alliesNearLocation)
end
function getLaneTargetBuilding(lane)
	local tick = math.floor(GameTime() * 10)
	local cached = laneTargetCache[lane]
	if cached and cached.tick == tick then
		return cached.result
	end
	local enemyTeam = GetOpposingTeam()
	local target = nil
	local towerIds = lane == Lane.Top and { Tower.Top1, Tower.Top2, Tower.Top3 }
		or (lane == Lane.Mid and { Tower.Mid1, Tower.Mid2, Tower.Mid3 } or { Tower.Bot1, Tower.Bot2, Tower.Bot3 })
	for _, towerId in ipairs(towerIds) do
		local tower = GetTower(enemyTeam, towerId)
		if tower ~= nil and tower:IsAlive() then
			target = tower
			break
		end
	end
	if not target then
		local barracksIds = lane == Lane.Top and { Barracks.TopRanged, Barracks.TopMelee }
			or (
				lane == Lane.Mid and { Barracks.MidRanged, Barracks.MidMelee }
				or { Barracks.BotRanged, Barracks.BotMelee }
			)
		for _, barracksId in ipairs(barracksIds) do
			local barracks = GetBarracks(enemyTeam, barracksId)
			if barracks ~= nil and barracks:IsAlive() then
				target = barracks
				break
			end
		end
	end
	if not target then
		local baseTower1 = GetTower(enemyTeam, Tower.Base1)
		local baseTower2 = GetTower(enemyTeam, Tower.Base2)
		if baseTower1 ~= nil and baseTower1:IsAlive() then
			target = baseTower1
		elseif baseTower2 ~= nil and baseTower2:IsAlive() then
			target = baseTower2
		end
	end
	if not target then
		local ancient = GetAncient(enemyTeam)
		if ancient ~= nil and ancient:IsAlive() then
			target = ancient
		end
	end
	laneTargetCache[lane] = { tick = tick, result = target }
	return target
end
function Push.WhichLaneToPush(bot, lane)
	local locationState = getLocationState()
	local gameState = getGameState()
	local topLaneCost = 0
	local midLaneCost = 0
	local botLaneCost = 0
	local topLaneFront = locationState.laneFronts[Lane.Top]
	local midLaneFront = locationState.laneFronts[Lane.Mid]
	local botLaneFront = locationState.laneFronts[Lane.Bot]
	local topLaneTarget = getLaneTargetBuilding(Lane.Top)
	local midLaneTarget = getLaneTargetBuilding(Lane.Mid)
	local botLaneTarget = getLaneTargetBuilding(Lane.Bot)
	local alliedHeroes = GetUnitList(UnitType.AlliedHeroes)
	for _, allyHero in ipairs(alliedHeroes) do
		if Fu.IsValidHero(allyHero) then
			local topCost = GetUnitToLocationDistance(allyHero, topLaneFront) * 0.9 * 0.6
			local midCost = GetUnitToLocationDistance(allyHero, midLaneFront) * 0.6
			local botCost = GetUnitToLocationDistance(allyHero, botLaneFront) * 0.9 * 0.6
			if topLaneTarget ~= nil then
				topCost = topCost + GetUnitToUnitDistance(allyHero, topLaneTarget) * 0.9 * 0.4
			end
			if midLaneTarget ~= nil then
				midCost = midCost + GetUnitToUnitDistance(allyHero, midLaneTarget) * 0.4
			end
			if botLaneTarget ~= nil then
				botCost = botCost + GetUnitToUnitDistance(allyHero, botLaneTarget) * 0.9 * 0.4
			end
			if Fu.IsCore(allyHero) and allyHero and not allyHero:IsBot() then
				topCost = topCost * 0.2
				midCost = midCost * 0.2
				botCost = botCost * 0.2
			elseif not Fu.IsCore(allyHero) then
				topCost = topCost * 1.5
				midCost = midCost * 1.5
				botCost = botCost * 1.5
			end
			topLaneCost = topLaneCost + topCost
			midLaneCost = midLaneCost + midCost
			botLaneCost = botLaneCost + botCost
		end
	end
	local enemiesAtTop = 0
	local enemiesAtMid = 0
	local enemiesAtBot = 0
	for _, playerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo and lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if lastSeen and lastSeen ~= nil then
					if Fu.GetDistance(topLaneFront, lastSeen.location) <= 1600 then
						enemiesAtTop = enemiesAtTop + 1
					elseif Fu.GetDistance(midLaneFront, lastSeen.location) <= 1600 then
						enemiesAtMid = enemiesAtMid + 1
					elseif Fu.GetDistance(botLaneFront, lastSeen.location) <= 1600 then
						enemiesAtBot = enemiesAtBot + 1
					end
				end
			end
		end
	end
	local incomingTeleports = GetIncomingTeleports()
	for _, teleport in ipairs(incomingTeleports) do
		if teleport and Push.IsEnemyTP(teleport.playerid) then
			if Fu.GetDistance(topLaneFront, teleport.location) <= 1600 then
				enemiesAtTop = enemiesAtTop + 1
			elseif Fu.GetDistance(midLaneFront, teleport.location) <= 1600 then
				enemiesAtMid = enemiesAtMid + 1
			elseif Fu.GetDistance(botLaneFront, teleport.location) <= 1600 then
				enemiesAtBot = enemiesAtBot + 1
			end
		end
	end
	topLaneCost = topLaneCost * (0.05 * enemiesAtTop + 1)
	midLaneCost = midLaneCost * (0.05 * enemiesAtMid + 1)
	botLaneCost = botLaneCost * (0.05 * enemiesAtBot + 1)
	local topTier = Push.GetLaneBuildingTier(Lane.Top)
	local midTier = Push.GetLaneBuildingTier(Lane.Mid)
	local botTier = Push.GetLaneBuildingTier(Lane.Bot)
	topLaneCost = topLaneCost * RemapValClamped(topTier, 1, 3, 0.25, 1)
	midLaneCost = midLaneCost * RemapValClamped(midTier, 1, 3, 0.25, 1)
	botLaneCost = botLaneCost * RemapValClamped(botTier, 1, 3, 0.25, 1)
	local topBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Top)
	local midBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Mid)
	local botBarracksDown = not Fu.Utils.IsAnyBarracksOnLaneAlive(false, Lane.Bot)
	if topBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Top) then
		topLaneCost = topLaneCost * 0.15
	end
	if midBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Mid) then
		midLaneCost = midLaneCost * 0.15
	end
	if botBarracksDown and Fu.Utils.IsAnyBarracksOnLaneAlive(true, Lane.Bot) then
		botLaneCost = botLaneCost * 0.15
	end
	topLaneCost = discountLaneCost(topLaneCost, topLaneFront)
	midLaneCost = discountLaneCost(midLaneCost, midLaneFront)
	botLaneCost = discountLaneCost(botLaneCost, botLaneFront)
	if topLaneCost < midLaneCost and topLaneCost < botLaneCost then
		return Lane.Top
	end
	if midLaneCost < topLaneCost and midLaneCost < botLaneCost then
		return Lane.Mid
	end
	if botLaneCost < topLaneCost and botLaneCost < midLaneCost then
		return Lane.Bot
	end
	return Lane.Mid
end
function Push.IsEnemyTP(playerId)
	local gameState = getGameState()
	for _, enemyPlayerId in ipairs(GetTeamPlayers(gameState.enemyTeam)) do
		if enemyPlayerId == playerId then
			return true
		end
	end
	return false
end
function Push.GetSpecialUnitsNearby(bot, units, range)
	local unitState = getUnitState()
	local specialUnits = { unpack(units) }
	for _, unit in ipairs(unitState.enemyHeroes) do
		if isValidUnit(unit) and Fu.IsInRange(bot, unit, range) then
			local unitName = unit:GetUnitName()
			if
				stringIncludes(unitName, "invoker_forge_spirit")
				or stringIncludes(unitName, "lycan_wolf")
				or stringIncludes(unitName, "eidolon")
				or stringIncludes(unitName, "beastmaster_boar")
				or stringIncludes(unitName, "beastmaster_greater_boar")
				or stringIncludes(unitName, "furion_treant")
				or stringIncludes(unitName, "broodmother_spiderling")
				or stringIncludes(unitName, "skeleton_warrior")
				or stringIncludes(unitName, "warlock_golem")
				or unit:HasModifier("modifier_dominated")
				or unit:HasModifier("modifier_chen_holy_persuasion")
			then
				specialUnits[#specialUnits + 1] = unit
			end
		end
	end
	return specialUnits
end
function Push.IsHealthyInsideFountain(unit)
	return unit:HasModifier("modifier_fountain_aura_buff") and Fu.GetHP(unit) > 0.9 and Fu.GetMP(unit) > 0.85
end
-- The enemy creep in attack range to hit while pushing (#400, maintainer 2026-12-07: "when pushing or defending,
-- always hit enemy creeps"): the lowest-HP one, or the current target while its swing may be on the way
-- (WaveClearRules.PickCreep). units: the push Think's list (enemy creeps and summons within 1600); keep(unit): the
-- Think's own filters (no Roshan / Tormentor, no neutral that is not hitting us, nothing past the enemy tower). nil
-- when none is in range: the Think's old walk to the nearest one runs. The overlay no longer holds a pushing bot for a
-- last hit (RoamRules.PushHitSkipWhy), so the last hits come from here.
-- [SHy-PUSH] wave-hit target= hp= pick=lowest|current inRange= : at most every 5 s per bot.
local WaveClearRules = require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")
-- Creeps an enemy Roshan's Banner makes damage immune are skipped (#400, BannerGuard; live game on 63eb5ea ~46:00).
local BannerGuard = require(GetScriptDirectory() .. "/lib/systems/banner_guard")
function Push.WaveCreep(bot, units, attackRange, keep)
	local cands, list = {}, {}
	local current = bot:GetAttackTarget()
	local _, bannerLocs = BannerGuard.EnemyBanners(bot)
	for _, unit in ipairs(units or {}) do
		if
			Fu.IsValid(unit)
			and not unit:IsHero()
			and Fu.CanBeAttacked(unit)
			and keep(unit)
			and not BannerGuard.Protected(unit, bannerLocs)
		then
			list[#list + 1] = unit
			cands[#cands + 1] = {
				hp = unit:GetHealth(),
				inRange = GetUnitToUnitDistance(bot, unit) <= attackRange + 50,
				current = unit == current,
			}
		end
	end
	-- An enemy Roshan's Banner in range goes first: its creeps take no damage while it stands, and it dies to a fixed
	-- number of hero hits (pips), so the lowest-HP read against creeps' health means nothing for it (#400).
	for i, unit in ipairs(list) do
		if cands[i].inRange and string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
			return unit
		end
	end
	local index, pick = WaveClearRules.PickCreep(cands, function(i)
		local unit = list[i]
		-- A banner's health is in pips: every hero hit takes the same, whatever the damage (#400).
		if string.find(unit:GetUnitName() or "", "roshans_banner", 1, true) then
			return WaveClearRules.BannerHitKills(unit:GetHealth(), unit:GetMaxHealth())
		end
		return Fu.WillKillTarget(
			unit,
			bot:GetAttackDamage() - 1,
			DAMAGE_TYPE_PHYSICAL,
			Fu.GetAttackProDelayTime(bot, unit)
		)
	end)
	if index == nil then
		return nil
	end
	local target = list[index]
	if DotaTime() >= (bot._pushWaveHitLogAt or -999) then
		bot._pushWaveHitLogAt = DotaTime() + 5
		local inRange = 0
		for _, c in ipairs(cands) do
			if c.inRange then
				inRange = inRange + 1
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s wave-hit target=%s hp=%d pick=%s inRange=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")),
				target:GetHealth(),
				pick,
				inRange
			)
		)
	end
	return target
end
-- #400 (live game on 38657b6, 55:43): a bot the base assignment holds on a rim with an enemy wave at it gets no kill
-- floor, on any lane, its rim's lane included (Huskar: mid rim, push_tower_mid). defend.lua basePushWindow.Floor
-- stamps the hold; DefendLaneRules.KillPushRimHold reads it. The floor's HP check stays live: it is read every call.
-- Line when the rim changes, else every 5 s, per bot (the helper runs for each lane):
-- [SHy-PUSH] kill-push-skip why=base-assigned rim= wave= lane= floor= dead= hp=
do
	local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
	local laneLabel = { [Lane.Top] = "top", [Lane.Mid] = "mid", [Lane.Bot] = "bot" }
	function Push.KillPushRimHeld(bot, lane, killWindow)
		local now = DotaTime()
		if not DefendLaneRules.KillPushRimHold(bot._baseRimHoldAt, bot._baseRimHoldWave, now) then
			return false
		end
		local rim = laneLabel[bot._baseRimHoldLane] or tostring(bot._baseRimHoldLane)
		if rim ~= bot._killPushSkipRim or now >= (bot._killPushSkipLogAt or -999) then
			bot._killPushSkipRim, bot._killPushSkipLogAt = rim, now + 5
			local hp = Fu.GetHP(bot)
			pcall(
				print,
				string.format(
					"[SHy-PUSH] t=%.0f %s kill-push-skip why=base-assigned rim=%s wave=%d lane=%s floor=%.2f dead=%d hp=%.2f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					rim,
					bot._baseRimHoldWave or 0,
					laneLabel[lane] or tostring(lane),
					((killWindow.fresh or 0) >= 2 and hp >= 0.4) and 0.99 or 0.91,
					killWindow.fresh or 0,
					hp
				)
			)
		end
		return true
	end
end
function Push.GetAllyHeroesAttackingUnit(unit)
	local unitState = getUnitState()
	local attackers = {}
	for _, allyHero in ipairs(unitState.alliedHeroes) do
		if
			Fu.IsValidHero(allyHero)
			and not Fu.IsSuspiciousIllusion(allyHero)
			and not Fu.IsMeepoClone(allyHero)
			and allyHero:GetAttackTarget() == unit
		then
			attackers[#attackers + 1] = allyHero
		end
	end
	return attackers
end
function Push.GetAllyCreepsAttackingUnit(unit)
	local unitState = getUnitState()
	local attackers = {}
	for _, creep in ipairs(unitState.alliedCreeps) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == unit then
			attackers[#attackers + 1] = creep
		end
	end
	return attackers
end
function Push.GetLaneBuildingTier(lane)
	local gameState = getGameState()
	local enemyTeam = gameState.enemyTeam
	if lane == Lane.Top then
		if GetTower(enemyTeam, Tower.Top1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Top2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Top3) ~= nil
			or GetBarracks(enemyTeam, Barracks.TopMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.TopRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	elseif lane == Lane.Mid then
		if GetTower(enemyTeam, Tower.Mid1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Mid2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Mid3) ~= nil
			or GetBarracks(enemyTeam, Barracks.MidMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.MidRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	elseif lane == Lane.Bot then
		if GetTower(enemyTeam, Tower.Bot1) ~= nil then
			return 1
		elseif GetTower(enemyTeam, Tower.Bot2) ~= nil then
			return 2
		elseif
			GetTower(enemyTeam, Tower.Bot3) ~= nil
			or GetBarracks(enemyTeam, Barracks.BotMelee) ~= nil
			or GetBarracks(enemyTeam, Barracks.BotRanged) ~= nil
		then
			return 3
		else
			return 4
		end
	end
	return 1
end
function Push.HasBackdoorProtect(building)
	return building:HasModifier("modifier_fountain_glyph")
		or building:HasModifier("modifier_backdoor_protection")
		or building:HasModifier("modifier_backdoor_protection_in_base")
		or building:HasModifier("modifier_backdoor_protection_active")
end
function Push.IsAnyTargetBackdooredAt(bot, lane)
	local locationState = getLocationState()
	local unitState = getUnitState()
	local laneFront = locationState.laneFronts[lane]
	local nearestBuilding = nil
	local nearestDistance = math.huge
	for _, building in ipairs(unitState.enemyBuildings) do
		if Fu.IsValidBuilding(building) then
			local distance = GetUnitToLocationDistance(building, laneFront)
			if distance < nearestDistance then
				nearestBuilding = building
				nearestDistance = distance
			end
		end
	end
	return not not (nearestBuilding and Push.HasBackdoorProtect(nearestBuilding))
end
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
enemyAncient = nil
lastThreatTick = -1
teamPushLane = nil
enemyHeroesAtAncient = 0
enemyHeroesOnHighGround = 0
laneFrontHasEnemies = {}
wasDefendPinged = false
recentDefendTime = 0
maxPushDesire = 0.525
lockedPushLane = nil
lockedPushLaneUntil = 0
isBotOnlyGame = nil
pushAfterDefendUntil = {}
lastDefendDesire = {}
pushAfterDefendSeconds = 10
stateCacheSeconds = 0.5
local botStateCacheSeconds = 0.2
gameStateCache = nil
locationStateCache = nil
unitStateCache = nil
local botStateCache = {}
local function getBotState(bot, targetLocation)
	local now = DotaTime()
	local playerId = bot:GetPlayerID()
	local cached = botStateCache[playerId]
	if cached and now - cached.lastUpdate < botStateCacheSeconds then
		return cached
	end
	local location = bot:GetLocation()
	local attackRange = bot:GetAttackRange()
	local gameState = getGameState()
	botStateCache[playerId] = {
		lastUpdate = now,
		botId = playerId,
		attackRange = attackRange,
		location = location,
		hp = Fu.GetHP(bot),
		mp = Fu.GetMP(bot),
		nearbyTowers = bot:GetNearbyTowers(1200, true),
		nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1200, false),
		nearbyCreeps = bot:GetNearbyCreeps(1600, true),
		attackTarget = bot:GetAttackTarget(),
		distanceToAncient = gameState.enemyAncient and GetUnitToUnitDistance(bot, gameState.enemyAncient) or math.huge,
		distanceToTargetLoc = targetLocation and GetUnitToLocationDistance(bot, targetLocation) or 0,
	}
	return botStateCache[playerId]
end
local targetLockSeconds = 1.2
local switchTargetMargin = 0.25
local maxTargetDistance = 2600
local rangedBarracksCost = 0
local meleeBarracksCost = 0.1
local tier3TowerCost = 0.5
local baseTowerCost = 1.8
ancientThreatRadius = 2200
local targetLocks = {}
local hasLocalization, Localization = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
if not hasLocalization then
	Localization = {
		Get = function()
			return nil
		end,
	}
end
local FarmDefend = require(GetScriptDirectory() .. "/lib/systems/farm_defend")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local function getLocalizedLine(key)
	local lines = Localization.Get(key)
	if type(lines) == "table" and #lines > 0 then
		return lines[RandomInt(1, #lines)]
	end
	if type(lines) == "string" then
		return lines
	end
	return nil
end
function Push.GetPushDesire(bot, lane)
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not stringIncludes(bot:GetUnitName(), "hero")
		or bot:IsIllusion()
	then
		return BotModeDesire.None
	end
	-- A human's push order (#222, bots/lib/systems/human_orders.lua: `!push <lane>`, a ping on an enemy building or
	-- its wave, of any ping type): before the level and lane checks below, which would refuse it.
	local orderDesire = HumanOrders.PushDesire(bot, lane)
	if orderDesire ~= nil then
		bot.pushDesire = orderDesire
		return orderDesire
	end
	if bot:GetLevel() < 6 then
		return BotModeDesire.None
	end
	local desire = math.min(Push.GetPushDesireHelper(bot, lane), 1)
	bot.pushDesire = desire
	if desire >= 0.5 and (bot._lastPushChatDesire or 0) < 0.5 and FarmDefend.ClaimDecisionChat("late_push") then
		local chatKey = lane == Lane.Top and "say_push_top" or (lane == Lane.Mid and "say_push_mid" or "say_push_bot")
		local chatLine = getLocalizedLine(chatKey) or getLocalizedLine("say_leave_farm_push")
		if chatLine then
			ChatRules.SayDecision(bot, chatLine, chatKey)
		end
	end
	bot._lastPushChatDesire = desire
	-- A bot carrying out a human's forced order elsewhere (#222): this lane stays under the order's desire, so a kill
	-- push (0.99) does not pull it away (maintainer, game 078: the human insisting outranks the team's calls).
	local orderCap = HumanOrders.CapForOrder(bot)
	if orderCap ~= nil and desire > orderCap then
		bot.pushDesire = orderCap
		return orderCap
	end
	return desire
end
local function isAttackableBuilding(unit)
	return not not unit and Fu.IsValidBuilding(unit) and Fu.CanBeAttacked(unit)
end
local function isBarracks(unit)
	local unitName = unit ~= nil and unit:GetUnitName() or ""
	return stringIncludes(unitName, "rax")
end
local function isMeleeBarracks(unit)
	return isBarracks(unit) and not not unit and stringIncludes(unit:GetUnitName(), "melee")
end
local function isRangedBarracks(unit)
	return isBarracks(unit) and not not unit and stringIncludes(unit:GetUnitName(), "ranged")
end
local function isExposedMeleeBarracks(unit)
	if not isMeleeBarracks(unit) then
		return false
	end
	local enemyTeam = GetOpposingTeam()
	local unitName = unit:GetUnitName()
	local rangedBarracks = nil
	if stringIncludes(unitName, "top") then
		rangedBarracks = GetBarracks(enemyTeam, Barracks.TopRanged)
	elseif stringIncludes(unitName, "mid") then
		rangedBarracks = GetBarracks(enemyTeam, Barracks.MidRanged)
	else
		rangedBarracks = GetBarracks(enemyTeam, Barracks.BotRanged)
	end
	return rangedBarracks == nil or not rangedBarracks:IsAlive()
end
local function isTier3Tower(unit)
	return unit == GetTower(GetOpposingTeam(), Tower.Top3)
		or unit == GetTower(GetOpposingTeam(), Tower.Mid3)
		or unit == GetTower(GetOpposingTeam(), Tower.Bot3)
end
local function isBaseTower(unit)
	return unit == GetTower(GetOpposingTeam(), Tower.Base1)
		or unit == GetTower(GetOpposingTeam(), Tower.Base2)
		or GetUnitToUnitDistance(unit, GetAncient(GetOpposingTeam())) < 500
end
local function isOuterTower(unit)
	local enemyTeam = GetOpposingTeam()
	return unit == GetTower(enemyTeam, Tower.Top1)
		or unit == GetTower(enemyTeam, Tower.Mid1)
		or unit == GetTower(enemyTeam, Tower.Bot1)
		or unit == GetTower(enemyTeam, Tower.Top2)
		or unit == GetTower(enemyTeam, Tower.Mid2)
		or unit == GetTower(enemyTeam, Tower.Bot2)
end
local outerTowerCost = 0.2
-- The team's measured damage on the base-first targets (#316, game 100; #335, game 101): every 0.5s the HP of the
-- enemy T4s (the Ancient once both are down) is sampled; dmg5s is the HP they lost over the last 5s, summed. Only
-- those buildings count: in game 101 at 18:29 a `dmg5s=3265` read on the mid barracks (spells and creeps) sent the
-- team to the T4s, which then lost 1370 in 5s, and neither fell. hitters: allies whose attack target is one of those
-- buildings; hittersSince: since when two or more have hit them (a sample more than 1s old breaks the run).
-- TempoRules.BaseDamageSource uses the measured loss only once enough hitters have run 5s, so creeps chipping a T4 and
-- the first swings do not read as the team's damage. Per team (both teams' bots share this module).
Push.buildingHp = {}
function Push.SampleBuildingDamage(now)
	local team = GetTeam()
	local state = Push.buildingHp[team]
	if state == nil then
		state = { at = -999, samples = {}, dmg5s = 0, hitters = 0, hittersSince = nil }
		Push.buildingHp[team] = state
	end
	if now - state.at < 0.5 then
		return state
	end
	local lastAt = state.at
	state.at = now
	local enemyTeam = GetOpposingTeam()
	local targets = {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			targets[#targets + 1] = { key = "t4-" .. id, unit = t4 }
		end
	end
	if #targets == 0 then
		local ancient = GetAncient(enemyTeam)
		if ancient ~= nil and ancient:IsAlive() then
			targets[1] = { key = "ancient", unit = ancient }
		end
	end
	local total = 0
	for _, target in ipairs(targets) do
		local list = state.samples[target.key] or {}
		state.samples[target.key] = list
		local hp = target.unit:GetHealth()
		list[#list + 1] = { t = now, hp = hp }
		while #list > 1 and list[1].t < now - 5 do
			table.remove(list, 1)
		end
		total = total + math.max(0, list[1].hp - hp)
	end
	state.dmg5s = total
	local hitters = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local attackTarget = member:GetAttackTarget()
			for _, target in ipairs(targets) do
				if attackTarget ~= nil and attackTarget == target.unit then
					hitters = hitters + 1
					break
				end
			end
		end
	end
	if hitters < TempoRules.BASE_MEASURE_HITTERS then
		state.hittersSince = nil
	elseif state.hittersSince == nil or now - lastAt > 1 then
		state.hittersSince = now
	end
	state.hitters = hitters
	return state
end

-- The heroes' estimated damage on a T4 over 5s (TempoRules.HeroBuildingDmg5s), for when no T4 has been hit for 5s:
-- each alive allied hero within BASE_ESTIMATE_RADIUS of the enemy Ancient, one attack after the T4's armor (the
-- engine's GetActualIncomingDamage; whether it applies a building's own damage reduction is unverified) over its seconds
-- per attack. The radius is a choice (the T3s, barracks and T4s sit inside it), not game data.
Push.BASE_ESTIMATE_RADIUS = 4000
function Push.EstimateBaseDamage()
	local enemyTeam = GetOpposingTeam()
	local ancient = GetAncient(enemyTeam)
	if ancient == nil or not ancient:IsAlive() then
		return 0, 0
	end
	local target = GetTower(enemyTeam, Tower.Base1)
	if target == nil or not target:IsAlive() then
		target = GetTower(enemyTeam, Tower.Base2)
	end
	if target == nil or not target:IsAlive() then
		target = ancient
	end
	local hits = {}
	local raw = false
	-- The engine refuses GetActualIncomingDamage and GetArmor on a building we cannot see (v0.15 verification game:
	-- "[Developer] 'CDOTA_Bot_Script::GetActualIncomingDamage' called on an entity (npc_dota_badguys_tower4 ...) that
	-- cannot be seen!", several a second) and answers 0, which is the raw case below. So an unseen T4 or Ancient is
	-- that raw case at once, without asking (#348); the decision is the one the 0 gave.
	local targetSeen = target:CanBeSeen() == true
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member:IsAlive()
			and GetUnitToUnitDistance(member, ancient) <= Push.BASE_ESTIMATE_RADIUS
		then
			local damage = member:GetAttackDamage() or 0
			local reduced = targetSeen and (target:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL) or 0) or 0
			-- A building that reads no damage at all would turn the estimate off (and base-first on through the
			-- unmeasured rule): take the raw attack instead, and say so (src=estimate-raw).
			if reduced <= 0 and damage > 0 then
				reduced, raw = damage, true
			end
			hits[#hits + 1] = { damage = reduced, secondsPerAttack = member:GetSecondsPerAttack() or 1 }
		end
	end
	return TempoRules.HeroBuildingDmg5s(hits), #hits, raw, target
end

-- [SHy-PUSH] base-first-raw (#335, game 102 t=1574: `src=estimate-raw est=3433`, 953 one second later): the building
-- the estimate read, whether it is seen, invulnerable, and which backdoor / Glyph modifier it has, so a game shows why
-- GetActualIncomingDamage read 0 on it. Once per 10s per team.
Push.baseFirstRawLogAt = {}
function Push.LogBaseFirstRaw(bot, target, estimate, heroesNear)
	local team = GetTeam()
	local now = DotaTime()
	if now < (Push.baseFirstRawLogAt[team] or -999) or target == nil or target:IsNull() then
		return
	end
	Push.baseFirstRawLogAt[team] = now + 10
	local modifiers = {}
	for _, name in ipairs({
		"modifier_backdoor_protection",
		"modifier_backdoor_protection_in_base",
		"modifier_backdoor_protection_active",
		"modifier_fountain_glyph",
	}) do
		if target:HasModifier(name) then
			modifiers[#modifiers + 1] = (string.gsub(name, "modifier_", ""))
		end
	end
	-- Armor only of a seen building: the engine refuses GetArmor on an unseen one (#348).
	local okArmor, armor = false, nil
	if target:CanBeSeen() then
		okArmor, armor = pcall(function()
			return target:GetArmor()
		end)
	end
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s base-first-raw target=%s seen=%s invuln=%s mods=%s armor=%s hp=%d est=%d heroesNear=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(target:GetUnitName(), "npc_dota_", "")),
			tostring(target:CanBeSeen()),
			tostring(target:IsInvulnerable()),
			#modifiers > 0 and table.concat(modifiers, ",") or "-",
			okArmor and type(armor) == "number" and string.format("%.0f", armor) or "-",
			math.floor(target:GetHealth() or 0),
			math.floor(estimate or 0),
			heroesNear or 0
		)
	)
end
-- Our lane creeps at the enemy T4s (#501): count = our lane creeps within TempoRules.BACKDOOR_RADIUS of a live T4 now
-- (each creep once), off[id] = that T4's backdoor protection is off (TempoRules.BackdoorOff: a creep of ours near it
-- now or in the last BACKDOOR_ACTIVATION seconds). Every 0.5s per team, like Push.SampleBuildingDamage.
Push.baseCreeps = {}
function Push.CreepsAtT4(now)
	local team = GetTeam()
	local state = Push.baseCreeps[team]
	if state == nil then
		state = { at = -999, count = 0, off = {}, lastSeen = {} }
		Push.baseCreeps[team] = state
	end
	if now - state.at < 0.5 then
		return state
	end
	state.at = now
	local enemyTeam = GetOpposingTeam()
	local live = {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			live[#live + 1] = { id = id, unit = t4, near = 0 }
		end
	end
	local count = 0
	if #live > 0 then
		for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
			if creep ~= nil and not creep:IsNull() and creep:IsAlive() then
				local name = creep:GetUnitName() or ""
				local laneCreep = string.find(name, "creep_goodguys", 1, true) ~= nil
					or string.find(name, "creep_badguys", 1, true) ~= nil
					or string.find(name, "goodguys_siege", 1, true) ~= nil
					or string.find(name, "badguys_siege", 1, true) ~= nil
				if laneCreep then
					local counted = false
					for _, entry in ipairs(live) do
						if GetUnitToUnitDistance(creep, entry.unit) <= TempoRules.BACKDOOR_RADIUS then
							entry.near = entry.near + 1
							if not counted then
								count, counted = count + 1, true
							end
						end
					end
				end
			end
		end
	end
	state.count = count
	state.off = {}
	for _, entry in ipairs(live) do
		if entry.near > 0 then
			state.lastSeen[entry.id] = now
		end
		local seen = state.lastSeen[entry.id]
		state.off[entry.id] = TempoRules.BackdoorOff(entry.near, seen ~= nil and now - seen or nil)
	end
	return state
end

-- Does base-first fit the window (TempoRules.BaseFirstFits)? Once per frame per team. Log: [SHy-PUSH] base-first-check
-- on a change of the answer, and every 10s while it is not "fits".
Push.baseFirstCache = {}
function Push.BaseFirstFit(bot)
	local team = GetTeam()
	local now = DotaTime()
	local cache = Push.baseFirstCache[team]
	if cache ~= nil and cache.at == now then
		return cache.fits, cache
	end
	-- Measured only while the team has hit a T4 (the Ancient once both are down) for a full 5s; otherwise the heroes'
	-- estimate (#335, TempoRules.BaseDamageSource).
	local damage = Push.SampleBuildingDamage(now)
	local estimate, heroesNear, raw, rawTarget = Push.EstimateBaseDamage()
	local hittersFor = damage.hittersSince ~= nil and now - damage.hittersSince or 0
	local dmg5s, src = TempoRules.BaseDamageSource(damage.dmg5s, damage.hitters, hittersFor, heroesNear, estimate)
	-- A raw read (the T4 took no damage after its armor) is unknown, never fits (#335, game 102 t=1574:
	-- TempoRules.BaseFirstFits raw). The building it read is logged (Push.LogBaseFirstRaw).
	local rawRead = src == "estimate" and raw == true
	if rawRead then
		src = "estimate-raw"
		Push.LogBaseFirstRaw(bot, rawTarget, estimate, heroesNear)
	end
	local enemyTeam = GetOpposingTeam()
	-- hpLeft: the live T4s and the Ancient (#501: taking both T4s alone does not end the game); towers: each live T4's
	-- HP and whether our creeps keep its backdoor protection off (Push.CreepsAtT4).
	local creeps = Push.CreepsAtT4(now)
	local hpLeft, t4Alive, covered, towers = 0, 0, 0, {}
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and t4:IsAlive() then
			hpLeft = hpLeft + t4:GetHealth()
			t4Alive = t4Alive + 1
			local off = creeps.off[id] == true
			if off then
				covered = covered + 1
			end
			towers[#towers + 1] = { hp = t4:GetHealth(), covered = off }
		end
	end
	local ancient = GetAncient(enemyTeam)
	local ancientHp = ancient ~= nil and ancient:IsAlive() and ancient:GetHealth() or 0
	hpLeft = hpLeft + ancientHp
	local barracksStanding = false
	local barracksHit = false
	for _, id in ipairs({
		Barracks.TopMelee,
		Barracks.TopRanged,
		Barracks.MidMelee,
		Barracks.MidRanged,
		Barracks.BotMelee,
		Barracks.BotRanged,
	}) do
		local rax = GetBarracks(enemyTeam, id)
		if rax ~= nil and rax:IsAlive() then
			barracksStanding = true
			if rax:GetHealth() < rax:GetMaxHealth() then
				barracksHit = true
			end
		end
	end
	local window = KillWindow.WindowLeft()
	-- #501: barracks first unless the window ends the game with our creeps at a T4 (TempoRules.BaseFirstFits base).
	local fits, need, why = TempoRules.BaseFirstFits(hpLeft, dmg5s, window, barracksHit, rawRead, {
		towers = towers,
		ancientHp = ancientHp,
		measured = src == "measured",
		covered = covered,
		barracksStanding = barracksStanding,
	})
	local last = cache
	cache = {
		at = now,
		fits = fits,
		why = why,
		need = need,
		window = window,
		dmg5s = dmg5s,
		src = src,
		estimate = estimate,
		heroesNear = heroesNear,
		hitters = damage.hitters,
		hpLeft = hpLeft,
		t4Alive = t4Alive,
		barracksHit = barracksHit,
		ancientHp = ancientHp,
		creepsAtT4 = creeps.count,
		covered = covered,
		logAt = last ~= nil and last.logAt or -999,
	}
	Push.baseFirstCache[team] = cache
	-- A change to or from "raw" keeps the 10s throttle: the raw read came and went within a second (game 102 t=1574-1575).
	-- A change to "fits" always prints (the window-target and base-first lines are read against it).
	local changed = last == nil or last.why ~= why
	if changed and why ~= "fits" and (why == "raw" or last ~= nil and last.why == "raw") and now < cache.logAt then
		changed = false
	end
	if changed or (why ~= "fits" and now >= cache.logAt) then
		cache.logAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s base-first-check fits=%s why=%s need=%s window=%s dmg5s=%d hpLeft=%d t4=%d barracksHit=%s src=%s est=%d heroesNear=%d hitters=%d ancient=%d creepsAtT4=%d t4Covered=%d rax=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(fits),
				why,
				need ~= nil and string.format("%.0f", need) or "-",
				window ~= nil and string.format("%.0f", window) or "-",
				math.floor(dmg5s),
				math.floor(hpLeft),
				t4Alive,
				tostring(barracksHit),
				src,
				math.floor(estimate),
				heroesNear,
				damage.hitters or 0,
				math.floor(ancientHp),
				creeps.count,
				covered,
				tostring(barracksStanding)
			)
		)
	end
	return fits, cache
end

-- The T4 a base-first push should take (#335, game 102 t=1735: `base-first target=badguys_tower4 need=16 window=42`
-- while the advantage window's lane target stayed `badguys_range_rax_mid`, and the bots walked to the mid barracks for
-- 15s). While the team's last base-first check (Push.BaseFirstFit, within BASE_FIRST_T4_FRESH seconds) answered
-- why=fits, the standing enemy T4 nearest `unit`; else nil. Read by the advantage window's lane target in push.lua
-- (#87's WindowLane, when that PR is in the build: it sets the window's target to this T4 so its T4 filter applies).
Push.BASE_FIRST_T4_FRESH = 2
function Push.BaseFirstT4(unit)
	local cache = Push.baseFirstCache[GetTeam()]
	if
		cache == nil
		or cache.fits ~= true
		or cache.why ~= "fits"
		or DotaTime() - (cache.at or -999) > Push.BASE_FIRST_T4_FRESH
	then
		return nil
	end
	local enemyTeam = GetOpposingTeam()
	local best, bestDistance = nil, math.huge
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		local t4 = GetTower(enemyTeam, id)
		if t4 ~= nil and not t4:IsNull() and t4:IsAlive() then
			local distance = unit ~= nil and GetUnitToUnitDistance(unit, t4) or 0
			if distance < bestDistance then
				best, bestDistance = t4, distance
			end
		end
	end
	return best
end
local function getBuildingCost(bot, building, targetLocation)
	if not isAttackableBuilding(building) then
		return math.huge
	end
	local baseCost = 2
	if stringIncludes(building:GetUnitName(), "fillers") then
		-- The fillers after every tower, barracks and the Ancient, and never while a T4 stands, Glyphed or out of
		-- range included (#316, game 099 t=2700: a filler 663 away cost 2.12 and the last T4 2549 away 2.25, so Death
		-- Prophet's lane-done push hit the fillers for 12s while the T4 stood).
		local enemyTeam = GetOpposingTeam()
		local leftT4, rightT4 = GetTower(enemyTeam, Tower.Base1), GetTower(enemyTeam, Tower.Base2)
		baseCost = TempoRules.FillerCost((leftT4 ~= nil and leftT4:IsAlive()) or (rightT4 ~= nil and rightT4:IsAlive()))
		if baseCost == math.huge then
			return baseCost
		end
	elseif isRangedBarracks(building) then
		baseCost = rangedBarracksCost
	elseif isMeleeBarracks(building) then
		baseCost = isExposedMeleeBarracks(building) and rangedBarracksCost or meleeBarracksCost
	elseif isOuterTower(building) then
		baseCost = outerTowerCost
	elseif isTier3Tower(building) then
		baseCost = tier3TowerCost
	elseif isBaseTower(building) then
		-- With two enemy heroes or fewer alive, the base towers and the Ancient come before the barracks (games 096,
		-- 099).
		local enemiesAlive, alliesAlive = 0, 0
		for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
			if IsHeroAlive(pid) then
				enemiesAlive = enemiesAlive + 1
			end
		end
		for _, pid in pairs(GetTeamPlayers(GetTeam()) or {}) do
			if IsHeroAlive(pid) then
				alliesAlive = alliesAlive + 1
			end
		end
		-- Only when the window covers both T4s at the team's measured damage (#316, game 100); otherwise a barracks
		-- that has taken hits is kept (Push.BaseFirstFit, TempoRules.BaseFirstFits). While a barracks stands, only
		-- when the window covers both T4s and the Ancient with our creeps at a T4 (#501).
		local fits = nil
		if enemiesAlive <= TempoRules.BASE_FIRST_ALIVE then
			fits = Push.BaseFirstFit(bot)
		end
		baseCost = TempoRules.BaseTowerCost(baseTowerCost, enemiesAlive, Fu.GetHP(bot), alliesAlive, fits)
	end
	local distance = GetUnitToUnitDistance(bot, building)
	if distance > maxTargetDistance then
		return math.huge
	end
	local distanceCost = distance / 2000
	local targetLocationCost = targetLocation and GetUnitToLocationDistance(building, targetLocation) / 2500 or 0
	return baseCost + 0.35 * distanceCost + 0.2 * targetLocationCost
end
-- [SHy-PUSH] base-first: the push picked a base tower or the Ancient over the barracks because two enemy heroes or
-- fewer are alive (#316, TempoRules.BaseTowerCost). A base tower costs at least baseTowerCost otherwise, so a cheaper
-- one was picked by that rule. Once per 5s per bot.
function Push.LogBaseFirst(bot, building, cost)
	if cost >= baseTowerCost or not isBaseTower(building) or DotaTime() < (bot._baseFirstLogAt or -999) then
		return
	end
	bot._baseFirstLogAt = DotaTime() + 5
	local alive = 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			alive = alive + 1
		end
	end
	local check = Push.baseFirstCache[GetTeam()] or {}
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s base-first target=%s alive=%d dist=%d cost=%.2f hp=%.2f why=%s need=%s window=%s dmg5s=%d src=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			alive,
			GetUnitToUnitDistance(bot, building),
			cost,
			Fu.GetHP(bot),
			tostring(check.why or "-"),
			check.need ~= nil and string.format("%.0f", check.need) or "-",
			check.window ~= nil and string.format("%.0f", check.window) or "-",
			math.floor(check.dmg5s or 0),
			tostring(check.src or "-")
		)
	)
end
local function pickPushTarget(bot, lane, targetLocation)
	-- Keeps the team's building damage read for the base-first check (#316); at most every 0.5s per team.
	Push.SampleBuildingDamage(DotaTime())
	local playerId = bot:GetPlayerID()
	targetLocks[playerId] = targetLocks[playerId] or {}
	targetLocks[playerId][lane] = targetLocks[playerId][lane] or {}
	local lock = targetLocks[playerId][lane]
	local now = GameTime()
	local lockedTarget = lock.target or nil
	if lockedTarget and isAttackableBuilding(lockedTarget) and now < (lock.lockUntil or 0) then
		return lockedTarget
	end
	local lockedCost = lockedTarget and getBuildingCost(bot, lockedTarget, targetLocation) or math.huge
	local unitState = getUnitState()
	local bestBuilding = nil
	local bestCost = math.huge
	for _, building in ipairs(unitState.enemyBuildings) do
		local cost = getBuildingCost(bot, building, targetLocation)
		if cost < bestCost then
			bestBuilding = building
			bestCost = cost
		end
	end
	if lockedTarget and isAttackableBuilding(lockedTarget) then
		if bestBuilding and bestCost + switchTargetMargin < lockedCost then
			lock.target = bestBuilding
			lock.lockUntil = now + targetLockSeconds
			Push.LogBaseFirst(bot, bestBuilding, bestCost)
			return bestBuilding
		else
			lock.lockUntil = now + 0.6
			return lockedTarget
		end
	end
	if bestBuilding then
		lock.target = bestBuilding
		lock.lockUntil = now + targetLockSeconds
		Push.LogBaseFirst(bot, bestBuilding, bestCost)
		return bestBuilding
	end
	lock.target = nil
	lock.lockUntil = nil
	return nil
end
laneTargetCache = {}
local function getAllyLaneTower(team, lane)
	local towerIds = lane == Lane.Top and { 0, 3, 6 } or (lane == Lane.Mid and { 1, 4, 7 } or { 2, 5, 8 })
	for _, towerId in ipairs(towerIds) do
		local tower = GetTower(team, towerId)
		if tower and tower:IsAlive() then
			return tower
		end
	end
	return nil
end
-- #12 (game 050, 12:50): Ringmaster and Clinkz walked past Radiant's mid T1 in push mode and nothing said why.
-- Which branch of PushThink ran, toward which unit or point, near an enemy tower (within 1600). Printed when the
-- branch changes (at most every 2s), else every 5s.
local function LogPushStep(bot, lane, step, unit, location)
	local now = DotaTime()
	if now < (bot._pushStepAnyAt or -999) or step == bot._pushStepLast and now < (bot._pushStepLogAt or -999) then
		return
	end
	if #(bot:GetNearbyTowers(1600, true) or {}) == 0 then
		bot._pushStepAnyAt = now + 1
		return
	end
	bot._pushStepLast = step
	bot._pushStepAnyAt = now + 2
	bot._pushStepLogAt = now + 5
	local to = location or (unit ~= nil and unit:GetLocation()) or bot:GetLocation()
	local at = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-PUSH] t=%.0f %s step=%s lane=%d target=%s dist=%d at=%d,%d to=%d,%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			step,
			lane,
			unit ~= nil and (string.gsub(unit:GetUnitName(), "npc_dota_", "")) or "none",
			math.floor(GetUnitToLocationDistance(bot, to)),
			math.floor(at.x),
			math.floor(at.y),
			math.floor(to.x),
			math.floor(to.y)
		)
	)
end
function Push.PushThink(bot, lane)
	if Fu.CanNotUseAction(bot) then
		return
	end
	-- A forced push order (#222): a far bot TPs first when that is clearly faster (game 077: they walked).
	if HumanOrders.TravelThink(bot, "push", lane) then
		return
	end
	if Fu.TryDropTowerAggro(bot) then
		return
	end
	if Fu.TryDenyTower(bot) then
		return
	end
	if Fu.TryDenyAllyHero(bot) then
		return
	end
	local enemyFountainTpPoint = GetTeam() == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local botUnit = bot
	if getLocationToLocationDistance(bot:GetLocation(), enemyFountainTpPoint) < 1500 then
		botUnit._fountainRetreatUntil = DotaTime() + 4
		local allyLaneCreeps = bot:GetNearbyLaneCreeps(1600, false)
		if allyLaneCreeps and #allyLaneCreeps >= 1 then
			local lastCreepLocation = allyLaneCreeps[#allyLaneCreeps]:GetLocation()
			botUnit._fountainRetreatLoc = Fu.AdjustLocationWithOffsetTowardsFountain(lastCreepLocation, 200)
		else
			botUnit._fountainRetreatLoc = GetLaneFrontLocation(GetTeam(), lane, -500)
		end
	end
	if botUnit._fountainRetreatUntil and DotaTime() <= botUnit._fountainRetreatUntil then
		if bot:WasRecentlyDamagedByAnyHero(1) then
		elseif botUnit._fountainRetreatLoc and GetUnitToLocationDistance(bot, botUnit._fountainRetreatLoc) > 300 then
			bot:Action_MoveToLocation(botUnit._fountainRetreatLoc)
			return
		else
			botUnit._fountainRetreatUntil = 0
		end
	end
	do
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
		local distanceToFront = GetUnitToLocationDistance(bot, laneFront)
		if distanceToFront > 2000 and not bot:WasRecentlyDamagedByAnyHero(3) then
			LogPushStep(bot, lane, "to-front", nil, laneFront)
			bot:Action_MoveToLocation(add(laneFront, RandomVector(100)))
			return
		end
	end
	autoCleanupCache()
	local gameState = getGlobalGameState()
	local locationState = getGlobalLocationState()
	local botState = getBotState(bot)
	local botLocation = botState.location
	local alliesNearBot = getCachedAlliesNearLoc(botLocation, 1600)
	local enemiesNearBot = getCachedEnemiesNearLoc(botLocation, 1600)
	local attackRange = botState.attackRange
	local hpRatio = botState.hp
	local laneFrontOffset = math.min(hpRatio, 0.7) * 1000 - 700 + RemapValClamped(attackRange, 300, 700, 0, -600)
	local enemyTowers = botState.nearbyTowers
	local allyLaneCreeps = botState.nearbyLaneCreeps
	if #alliesNearBot < #enemiesNearBot or Push.IsAnyTargetBackdooredAt(bot, lane) then
		local maxEnemyRange = 0
		for _, enemyHero in ipairs(enemiesNearBot) do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				local enemyRange = enemyHero:GetAttackRange()
				if enemyRange > maxEnemyRange then
					maxEnemyRange = enemyRange
				end
			end
		end
		laneFrontOffset = -1000 - maxEnemyRange
	end
	local targetLocation = GetLaneFrontLocation(gameState.team, lane, laneFrontOffset)
	local ourFountainTpPoint = gameState.team == Team.Radiant and radiantFountainTpPoint or direFountainTpPoint
	if getLocationToLocationDistance(targetLocation, ourFountainTpPoint) < 3000 then
		local allyTower = getAllyLaneTower(gameState.team, lane)
		if allyTower then
			targetLocation = allyTower:GetLocation()
		else
			targetLocation = GetLaneFrontLocation(gameState.team, lane, 0)
		end
	end
	local botDistanceToFountain = getLocationToLocationDistance(botLocation, ourFountainTpPoint)
	local targetDistanceToFountain = getLocationToLocationDistance(targetLocation, ourFountainTpPoint)
	if botDistanceToFountain > targetDistanceToFountain + 500 then
		if #allyLaneCreeps >= 2 or #alliesNearBot >= 3 then
			targetLocation = botLocation
		end
	end
	if
		not botState.distanceToTargetLoc
		or math.abs(botState.distanceToTargetLoc - GetUnitToLocationDistance(bot, targetLocation)) > 50
	then
		getBotState(bot, targetLocation)
	end
	if
		Fu.IsValidBuilding(enemyTowers[1])
		and (enemyTowers[1]:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(#allyLaneCreeps <= 2 and 4 or 2))
	then
		local safeDistance = enemyTowers[1]:GetAttackRange() + 200
		local shouldStepOut = false
		-- Also step out when an attack order on an allied creep failed to move the tower's aggro
		-- in the last 6s (ability_item_usage_generic DeflectTowerAggro).
		if hpRatio < 0.6 or DotaTime() < (bot._deaggroFailedAt or -99) + 6 then
			shouldStepOut = true
		else
			local towerDamage = enemyTowers[1]:GetAttackDamage() * enemyTowers[1]:GetAttackSpeed() * 5
				- bot:GetHealthRegen() * 5
			if bot:GetActualIncomingDamage(towerDamage, DamageType.Physical) / bot:GetHealth() > 0.4 then
				shouldStepOut = true
			end
		end
		if shouldStepOut then
			local retreatLocation =
				Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), safeDistance)
			LogPushStep(bot, lane, "tower-step-out", enemyTowers[1], retreatLocation)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(80)))
			return
		end
	end
	do
		local laneBuilding = enemyTowers[1] or getLaneTargetBuilding(lane)
		if
			laneBuilding ~= nil
			and Fu.Utils.IsValidTower(laneBuilding)
			and laneBuilding:HasModifier("modifier_fountain_glyph")
		then
			local maxEnemyRange = 0
			local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
			for _, enemyHero in ipairs(nearbyEnemies) do
				if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
					local enemyRange = enemyHero:GetAttackRange()
					if enemyRange > maxEnemyRange then
						maxEnemyRange = enemyRange
					end
				end
			end
			local backOffset = -1000 - maxEnemyRange
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, backOffset)
			local enemyCreeps = bot:GetNearbyCreeps(attackRange + 200, true) or {}
			if
				#enemyCreeps > 0
				and Fu.CanBeAttacked(enemyCreeps[1])
				and not enemyCreeps[1]:HasModifier("modifier_fountain_glyph")
			then
				bot:Action_AttackUnit(enemyCreeps[1], true)
			else
				bot:Action_MoveToLocation(add(retreatLocation, RandomVector(200)))
			end
			return
		end
	end
	do
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(1200, true)
		local creepOnMe = false
		if enemyLaneCreeps then
			for _, creep in ipairs(enemyLaneCreeps) do
				if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
					creepOnMe = true
					break
				end
			end
		end
		if not creepOnMe then
			creepOnMe = bot:WasRecentlyDamagedByCreep(1.0)
		end
		-- targetLocation can be the hero's own spot once they are ahead of the wave, so moving there
		-- left them standing in the creeps that were already hitting them.
		if creepOnMe then
			local heroes = bot:GetNearbyHeroes(1000, true, BotMode.None) or {}
			if #heroes == 0 then
				local away = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700)
				bot:Action_MoveToLocation(away)
				return
			end
		end
	end
	-- Allow hitting a tower already in attack range even without a creep wave
	-- (supports like Shadow Shaman often stand on tower with no ally creeps).
	local buildingInHitRange = false
	do
		local earlyBuilding = enemyTowers[1] or getLaneTargetBuilding(lane)
		if
			earlyBuilding ~= nil
			and Fu.IsValidBuilding(earlyBuilding)
			and Fu.CanBeAttacked(earlyBuilding)
			and not Push.HasBackdoorProtect(earlyBuilding)
			and Fu.IsInRange(bot, earlyBuilding, attackRange + 150)
		then
			buildingInHitRange = true
		end
	end
	local hasPushSupport = #allyLaneCreeps >= 1 or #alliesNearBot > #enemiesNearBot or buildingInHitRange
	local enemyFountainPoint = gameState.team == Team.Radiant and direFountainTpPoint or radiantFountainTpPoint
	local distanceToEnemyFountain = getLocationToLocationDistance(botLocation, enemyFountainPoint)
	if distanceToEnemyFountain < 3000 or botState.distanceToAncient < 1500 then
		local wasHitByTower = bot:WasRecentlyDamagedByTower(3)
		local isUnsupported = #allyLaneCreeps < 2 and #alliesNearBot < 3
		if wasHitByTower and isUnsupported then
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
			return
		end
		if distanceToEnemyFountain < 2000 and not bot:WasRecentlyDamagedByAnyHero(1) then
			enemyAncient = gameState.enemyAncient
			if
				enemyAncient
				and Fu.CanBeAttacked(enemyAncient)
				and not Push.HasBackdoorProtect(enemyAncient)
				and botState.distanceToAncient < 1000
			then
				bot:Action_AttackUnit(enemyAncient, true)
				return
			end
			local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
			bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
			return
		end
	end
	enemyAncient = gameState.enemyAncient
	local alliesNearAncient = enemyAncient and Fu.GetAlliesNearLoc(enemyAncient:GetLocation(), 1600)
	if
		enemyAncient
		and botState.distanceToAncient < 1000
		and Fu.CanBeAttacked(enemyAncient)
		and not Push.HasBackdoorProtect(enemyAncient)
		and (
			#Push.GetAllyHeroesAttackingUnit(enemyAncient) >= 3
			or #Push.GetAllyCreepsAttackingUnit(enemyAncient) >= 4
			or enemyAncient:GetHealthRegen() < 20
			or (alliesNearAncient and #alliesNearAncient or 0) >= 4
		)
	then
		bot:Action_AttackUnit(enemyAncient, true)
		return
	end
	if not hasPushSupport then
		local distanceToTarget = GetUnitToLocationDistance(bot, targetLocation)
		if distanceToTarget > 300 then
			LogPushStep(bot, lane, "no-support-move", nil, targetLocation)
			bot:Action_MoveToLocation(targetLocation)
			return
		end
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, -300)
		LogPushStep(bot, lane, "no-support-attack-move", nil, laneFront)
		bot:Action_AttackMove(laneFront)
		return
	end
	local specialUnitRange = math.min(700 + attackRange, 1600)
	if enemyAncient and botState.distanceToAncient < 2600 then
		specialUnitRange = 1600
	end
	local specialUnits = botState.nearbyCreeps
	local cacheKey = CacheKeys.PUSH_SPECIAL_CREEPS + bot:GetPlayerID()
	local cachedUnits = Fu.Utils.GetCachedVars(cacheKey, 0.2)
	if cachedUnits then
		specialUnits = cachedUnits
	else
		specialUnits = Push.GetSpecialUnitsNearby(bot, specialUnits, specialUnitRange)
		Fu.Utils.SetCachedVars(cacheKey, specialUnits)
	end
	local teamFountain = locationState.teamFountain
	local hasEnemyTower = Fu.IsValidBuilding(enemyTowers[1])
	local towerDistanceToFountain = hasEnemyTower and GetUnitToLocationDistance(enemyTowers[1], teamFountain) or 0
	-- Priority while pushing: heroes > creeps > towers.
	do
		local nearbyEnemies = bot:GetNearbyHeroes(1200, true, BotMode.None) or {}
		if #nearbyEnemies > 0 and #alliesNearBot >= #nearbyEnemies then
			local weakestEnemy = nil
			local lowestHealth = 999999
			for _, enemyHero in ipairs(nearbyEnemies) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanBeAttacked(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
				then
					local health = enemyHero:GetHealth()
					if health < lowestHealth then
						lowestHealth = health
						weakestEnemy = enemyHero
					end
				end
			end
			if weakestEnemy then
				LogPushStep(bot, lane, "hit-hero", weakestEnemy, nil)
				bot:Action_AttackUnit(weakestEnemy, true)
				return
			end
		end
	end
	-- A creep in attack range first, the lowest-HP one (#400, Push.WaveCreep), with the filters of the loop below.
	do
		local waveCreep = Push.WaveCreep(bot, specialUnits, attackRange, function(unit)
			if Fu.IsTormentor(unit) or Fu.IsRoshan(unit) then
				return false
			end
			if unit:GetTeam() == TEAM_NEUTRAL and unit:GetAttackTarget() ~= bot then
				return false
			end
			return not hasEnemyTower or GetUnitToLocationDistance(unit, teamFountain) < towerDistanceToFountain + 500
		end)
		if waveCreep ~= nil then
			bot:Action_AttackUnit(waveCreep, true)
			return
		end
	end
	-- Attack the first special unit that qualifies; skip the rest (was a repeat/break "continue").
	for _, unit in ipairs(specialUnits) do
		if not Fu.IsValid(unit) or not Fu.CanBeAttacked(unit) then
			goto continue
		end
		if Fu.IsTormentor(unit) or Fu.IsRoshan(unit) then
			goto continue
		end
		-- Game 032, 13:25: Techies, Pudge and OD, pushing mid, paced by a neutral camp next to
		-- the Dire outpost (moved 98-215 in 10s): the nearby-creep list includes neutrals, so
		-- they hit the camp, then walked back toward the lane. Pushing leaves neutrals alone
		-- unless one is hitting this hero.
		if unit:GetTeam() == TEAM_NEUTRAL and unit:GetAttackTarget() ~= bot then
			goto continue
		end
		if hasEnemyTower and GetUnitToLocationDistance(unit, teamFountain) >= towerDistanceToFountain + 500 then
			goto continue
		end
		LogPushStep(bot, lane, "hit-unit", unit, nil)
		bot:Action_AttackUnit(unit, true)
		do
			return
		end
		::continue::
	end
	local pushTarget = pickPushTarget(bot, lane, targetLocation)
	if
		pushTarget
		and Fu.IsValidBuilding(pushTarget)
		and Fu.CanBeAttacked(pushTarget)
		and not Push.HasBackdoorProtect(pushTarget)
	then
		if Fu.IsInRange(bot, pushTarget, attackRange + 150) then
			LogPushStep(bot, lane, "hit-target", pushTarget, nil)
			bot:Action_AttackUnit(pushTarget, true)
		else
			local approachLocation = Fu.AdjustLocationWithOffsetTowardsFountain(pushTarget:GetLocation(), attackRange)
			LogPushStep(bot, lane, "approach-target", pushTarget, approachLocation)
			bot:Action_MoveToLocation(add(approachLocation, RandomVector(50)))
		end
		return
	end
	local laneTarget = getLaneTargetBuilding(lane)
	if
		laneTarget ~= nil
		and Fu.IsValidBuilding(laneTarget)
		and Fu.CanBeAttacked(laneTarget)
		and not Push.HasBackdoorProtect(laneTarget)
	then
		local distance = GetUnitToUnitDistance(bot, laneTarget)
		if distance <= attackRange + 150 then
			LogPushStep(bot, lane, "hit-lane-building", laneTarget, nil)
			bot:Action_AttackUnit(laneTarget, true)
			return
		else
			local approachLocation = Fu.AdjustLocationWithOffsetTowardsFountain(laneTarget:GetLocation(), attackRange)
			LogPushStep(bot, lane, "approach-lane-building", laneTarget, approachLocation)
			bot:Action_MoveToLocation(approachLocation)
			return
		end
	end
	-- The tower ahead is backdoor-protected (no creeps of ours at it): wait for the wave outside its attack
	-- range. The fallback below attack-moves to the lane front, which is right under that tower: game 038,
	-- 27:50, Dire's five idled under Radiant's bottom T2 (push capped to 0.25 by the backdoor) taking hits.
	for _, tower in ipairs(bot:GetNearbyTowers(1200, true) or {}) do
		if Fu.IsValidBuilding(tower) and Push.HasBackdoorProtect(tower) then
			-- GetAttackRange on a building is not in docs/BOT_API_RUNTIME.md: guarded, with 700 as an unverified
			-- fallback; the log prints the range used so a game confirms it.
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local baseRange = (okRange and type(rawRange) == "number" and rawRange > 0) and rawRange or 700
			local towerRange = baseRange + tower:GetBoundingRadius() + bot:GetBoundingRadius()
			local towerDistance = GetUnitToUnitDistance(bot, tower)
			if towerDistance < towerRange + 150 then
				if DotaTime() >= (bot._pushWaitOutsideLogAt or -999) then
					bot._pushWaitOutsideLogAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUSH] t=%.0f %s wait-outside-tower why=backdoor tower=%s dist=%d range=%d",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							tower:GetUnitName(),
							towerDistance,
							towerRange
						)
					)
				end
				local waitLocation = Fu.AdjustLocationWithOffsetTowardsFountain(tower:GetLocation(), towerRange + 250)
				bot:Action_MoveToLocation(add(waitLocation, RandomVector(80)))
				return
			end
		end
	end
	if distanceToEnemyFountain > 2500 then
		local nearbyEnemies = bot:GetNearbyHeroes(attackRange + 300, true, BotMode.None) or {}
		for _, enemyHero in ipairs(nearbyEnemies) do
			if Fu.IsValidHero(enemyHero) and Fu.CanBeAttacked(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				bot:Action_AttackUnit(enemyHero, true)
				return
			end
		end
	end
	if distanceToEnemyFountain < 2500 and #allyLaneCreeps < 2 then
		local retreatLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
		LogPushStep(bot, lane, "fallback-back", nil, retreatLocation)
		bot:Action_MoveToLocation(add(retreatLocation, RandomVector(100)))
	else
		local distanceToTarget = GetUnitToLocationDistance(bot, targetLocation)
		if distanceToTarget > 300 then
			LogPushStep(bot, lane, "fallback-move", nil, targetLocation)
			bot:Action_MoveToLocation(targetLocation)
		else
			local laneFront = GetLaneFrontLocation(gameState.team, lane, 200)
			LogPushStep(bot, lane, "fallback-attack-move", nil, laneFront)
			bot:Action_AttackMove(laneFront)
		end
	end
end
function Push.TryClearingOtherLaneHighGround(bot, location)
	local gameState = getGameState()
	local unitState = getUnitState()
	local enemyBuildings = unitState.enemyBuildings
	local function isTargetable(building)
		return Fu.IsValidBuilding(building) and Fu.CanBeAttacked(building) and not Push.HasBackdoorProtect(building)
	end
	local nearestBarracks = nil
	local nearestDistance = math.huge
	for _, building in ipairs(enemyBuildings) do
		if
			isTargetable(building)
			and (
				building == GetBarracks(gameState.enemyTeam, Barracks.TopMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.TopRanged)
				or building == GetBarracks(gameState.enemyTeam, Barracks.MidMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.MidRanged)
				or building == GetBarracks(gameState.enemyTeam, Barracks.BotMelee)
				or building == GetBarracks(gameState.enemyTeam, Barracks.BotRanged)
			)
		then
			local distance = GetUnitToLocationDistance(building, location)
			if distance < nearestDistance then
				nearestBarracks = building
				nearestDistance = distance
			end
		end
	end
	if nearestBarracks then
		return nearestBarracks
	end
	local nearestTier3Tower = nil
	nearestDistance = math.huge
	for _, building in ipairs(enemyBuildings) do
		if
			isTargetable(building)
			and (
				building == GetTower(gameState.enemyTeam, Tower.Top3)
				or building == GetTower(gameState.enemyTeam, Tower.Mid3)
				or building == GetTower(gameState.enemyTeam, Tower.Bot3)
			)
		then
			local distance = GetUnitToLocationDistance(building, location)
			if distance < nearestDistance then
				nearestTier3Tower = building
				nearestDistance = distance
			end
		end
	end
	if nearestTier3Tower then
		return nearestTier3Tower
	end
	return nil
end
function Push.CanBeAttacked(unit)
	return not not unit and unit:CanBeSeen() and not unit:IsInvulnerable()
end
function Push.IsInDangerWithinTower(unit, threshold, seconds)
	local unitState = getUnitState()
	local incomingDamage = 0
	for _, enemyHero in ipairs(unitState.enemyHeroes) do
		if
			Fu.IsValid(enemyHero)
			and Fu.IsInRange(unit, enemyHero, 1600)
			and (enemyHero:GetAttackTarget() == unit or Fu.IsChasingTarget(enemyHero, unit))
		then
			incomingDamage = incomingDamage
				+ unit:GetActualIncomingDamage(
					enemyHero:GetAttackDamage() * enemyHero:GetAttackSpeed() * seconds,
					DamageType.Physical
				)
		end
	end
	return incomingDamage / unit:GetHealth() * 1.2 > threshold
end
function Push.ShouldWaitForImportantItemsSpells(bot)
	return false
end
function Push.FindBestHGTarget(bot, maxDistance, targetLocation)
	local gameState = getGameState()
	local unitState = getUnitState()
	local function isBarracks(building)
		return stringIncludes(building:GetUnitName(), "rax")
	end
	local function isMelee(building)
		return stringIncludes(building:GetUnitName(), "melee")
	end
	local function isRanged(building)
		return stringIncludes(building:GetUnitName(), "ranged")
	end
	local function isTier3Tower(building)
		return building == GetTower(gameState.enemyTeam, Tower.Top3)
			or building == GetTower(gameState.enemyTeam, Tower.Mid3)
			or building == GetTower(gameState.enemyTeam, Tower.Bot3)
	end
	local function isBaseTower(building)
		return building == GetTower(gameState.enemyTeam, Tower.Base1)
			or building == GetTower(gameState.enemyTeam, Tower.Base2)
	end
	local meleeBarracks = nil
	local meleeDistance = math.huge
	local rangedBarracks = nil
	local rangedDistance = math.huge
	local tier3Tower = nil
	local tier3Distance = math.huge
	local baseTower = nil
	local baseDistance = math.huge
	local otherBuilding = nil
	local otherDistance = math.huge
	for _, building in ipairs(unitState.enemyBuildings) do
		if Fu.IsValidBuilding(building) and Fu.CanBeAttacked(building) and not Push.HasBackdoorProtect(building) then
			local distance = GetUnitToUnitDistance(bot, building)
			if distance <= maxDistance then
				local targetDistance = targetLocation and GetUnitToLocationDistance(building, targetLocation) or 0
				if isBarracks(building) then
					if isMelee(building) then
						if
							distance < meleeDistance
							or distance == meleeDistance
								and targetDistance < (meleeBarracks and GetUnitToLocationDistance(
									meleeBarracks,
									targetLocation
								) or targetDistance)
						then
							meleeBarracks = building
							meleeDistance = distance
						end
					elseif isRanged(building) then
						if
							distance < rangedDistance
							or distance == rangedDistance
								and targetDistance < (rangedBarracks and GetUnitToLocationDistance(
									rangedBarracks,
									targetLocation
								) or targetDistance)
						then
							rangedBarracks = building
							rangedDistance = distance
						end
					end
				elseif isTier3Tower(building) then
					if
						distance < tier3Distance
						or distance == tier3Distance
							and targetDistance < (tier3Tower and GetUnitToLocationDistance(tier3Tower, targetLocation) or targetDistance)
					then
						tier3Tower = building
						tier3Distance = distance
					end
				elseif isBaseTower(building) then
					if
						distance < baseDistance
						or distance == baseDistance
							and targetDistance < (baseTower and GetUnitToLocationDistance(baseTower, targetLocation) or targetDistance)
					then
						baseTower = building
						baseDistance = distance
					end
				else
					if
						distance < otherDistance
						or distance == otherDistance
							and targetDistance < (otherBuilding and GetUnitToLocationDistance(
								otherBuilding,
								targetLocation
							) or targetDistance)
					then
						otherBuilding = building
						otherDistance = distance
					end
				end
			end
		end
	end
	return meleeBarracks or rangedBarracks or tier3Tower or otherBuilding
end
return Push
