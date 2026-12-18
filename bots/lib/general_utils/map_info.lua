-- Shared helper: map info.
local function installMapInfo(Fu)
	local radiantFountain = Vector(-6619, -6336, 384)
	local direFountain = Vector(6928, 6372, 392)
	local tormentorDayLocation = Vector(7714, -6016, 392)
	local tormentorNightLocation = Vector(-7678, 6337, 392)
	function Fu.GetTeamFountain()
		local team = GetTeam()
		if team == TEAM_DIRE then
			return direFountain
		else
			return radiantFountain
		end
	end
	function Fu.GetEnemyFountain()
		local team = GetTeam()
		if team == TEAM_DIRE then
			return radiantFountain
		else
			return direFountain
		end
	end
	function Fu.GetEscapeLoc()
		local bot = GetBot()
		local team = GetTeam()
		if bot:DistanceFromFountain() > 2500 then
			return GetAncient(team):GetLocation()
		else
			if team == TEAM_DIRE then
				return direFountain
			else
				return radiantFountain
			end
		end
	end
	function Fu.GetDistanceFromEnemyFountain(unit)
		local enemyFountain = Fu.GetEnemyFountain()
		local distance = GetUnitToLocationDistance(unit, enemyFountain)
		return distance
	end
	function Fu.GetDistanceFromAllyFountain(unit)
		local allyFountain = Fu.GetTeamFountain()
		local distance = GetUnitToLocationDistance(unit, allyFountain)
		return distance
	end
	function Fu.GetDistanceFromAncient(unit, isEnemy)
		local ancient = GetAncient(GetTeam())
		if isEnemy then
			ancient = GetAncient(GetOpposingTeam())
		end
		return GetUnitToUnitDistance(unit, ancient)
	end
	function Fu.IsRoshanCloseToChangingSides()
		return DotaTime() % 300 >= 300 - 30
	end
	function Fu.IsLocHaveTower(radius, isEnemy, location)
		local team = GetTeam()
		if isEnemy then
			team = GetOpposingTeam()
		end
		if
			not isEnemy and Fu.GetLocationToLocationDistance(location, Fu.GetTeamFountain()) < 2500
			or isEnemy and Fu.GetLocationToLocationDistance(location, Fu.GetEnemyFountain()) < 2500
		then
			return true
		end
		for towerId = 0, 10 do
			local tower = GetTower(team, towerId)
			if tower ~= nil and GetUnitToLocationDistance(tower, location) <= radius then
				return true
			end
		end
		return false
	end
	-- Our fillers (`npc_dota_<side>_fillers`, the base buildings around the Ancient) from the allied building list,
	-- read at most every 10s and re-checked alive on every use: the TP helper runs per rim per defend think (#52).
	-- The list holds them: game 129 logged `[SHy-PUSH] fort-window-skip skipped=badguys_fillers` from the enemy one.
	local tpFillers = { at = -999, list = {} }
	local function LivingTpFillers()
		local now = DotaTime()
		if now >= tpFillers.at + 10 or now < tpFillers.at then
			tpFillers.at = now
			tpFillers.list = {}
			for _, building in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
				if
					building ~= nil
					and not building:IsNull()
					and string.find(building:GetUnitName() or "", "fillers", 1, true) ~= nil
				then
					tpFillers.list[#tpFillers.list + 1] = building
				end
			end
		end
		local living = {}
		for _, building in ipairs(tpFillers.list) do
			if not building:IsNull() and building:IsAlive() then
				living[#living + 1] = building
			end
		end
		return living
	end
	-- Our building a TP aimed at location lands at: the one nearest it among our towers, barracks and fillers, or an
	-- outpost of ours 1300 nearer than those (and not contested). Returns the building, or nil (none left).
	-- #400 (maintainer, live game 7132d75 74:33: "it only need 3 second to cast TP to reach top lane t3"): with every
	-- Dire tower dead this looked at towers and outposts only and fell back to the fountain (`tp-skip why=not-worth
	-- walk=18s tp=16s`), while the top melee barracks and the fillers still stood by the wave. The TP targets "a
	-- target friendly building" (abilities_english.txt DOTA_Tooltip_ability_item_tpscroll_Description; items.txt
	-- item_tpscroll: DOTA_UNIT_TARGET_TEAM_FRIENDLY, DOTA_UNIT_TARGET_BUILDING, DOTA_UNIT_TARGET_FLAG_INVULNERABLE), so
	-- a barracks or a filler counts. The Ancient is left out: the game data has nothing fort-specific either way, so
	-- whether a TP lands at it is unverified.
	function Fu.GetNearbyTpBuilding(location)
		local team = GetTeam()
		local bestBuilding = nil
		local bestDistance = 99999
		for towerId = 0, 10, 1 do
			local tower = GetTower(team, towerId)
			if tower ~= nil and GetUnitToLocationDistance(tower, location) < bestDistance then
				bestBuilding = tower
				bestDistance = GetUnitToLocationDistance(tower, location)
			end
		end
		-- BARRACKS_TOP_MELEE (0) .. BARRACKS_BOT_RANGED (5), docs/BOT_API_RUNTIME.md.
		for barracksId = 0, 5, 1 do
			local barracks = GetBarracks(team, barracksId)
			if
				barracks ~= nil
				and not barracks:IsNull()
				and barracks:IsAlive()
				and GetUnitToLocationDistance(barracks, location) < bestDistance
			then
				bestBuilding = barracks
				bestDistance = GetUnitToLocationDistance(barracks, location)
			end
		end
		for _, filler in ipairs(LivingTpFillers()) do
			if GetUnitToLocationDistance(filler, location) < bestDistance then
				bestBuilding = filler
				bestDistance = GetUnitToLocationDistance(filler, location)
			end
		end
		local watchTowers = Fu.Site.GetAllWatchTower()
		for _, watchTower in pairs(watchTowers) do
			if
				watchTower ~= nil
				and watchTower:GetTeam() == team
				and GetUnitToLocationDistance(watchTower, location) < bestDistance - 1300
				and (
					not Fu.IsEnemyHeroAroundLocation(watchTower:GetLocation(), 600)
					or Fu.IsAllyHeroAroundLocation(watchTower:GetLocation(), 600)
				)
			then
				bestBuilding = watchTower
				bestDistance = GetUnitToLocationDistance(watchTower, location) + 1300
			end
		end
		return bestBuilding
	end
	-- Where to aim a TP toward location: location itself near our fountain, else 575 from our building nearest it
	-- (Fu.GetNearbyTpBuilding) toward it; the engine lands at the building nearest the aimed point. One value only:
	-- Tinker passes it as the last argument of GetUnitToLocationDistance.
	function Fu.GetNearbyLocationToTp(location)
		local fountain = Fu.GetTeamFountain()
		if Fu.GetLocationToLocationDistance(location, fountain) <= 2500 then
			return location
		end
		local bestBuilding = Fu.GetNearbyTpBuilding(location)
		if bestBuilding ~= nil then
			return Fu.GetLocationTowardDistanceLocation(bestBuilding, location, 575)
		end
		return fountain
	end
	function Fu.IsInAllyArea(unit)
		local allyAncient = GetAncient(GetTeam())
		local enemyAncient = GetAncient(GetOpposingTeam())
		if GetUnitToUnitDistance(unit, allyAncient) + 768 < GetUnitToUnitDistance(unit, enemyAncient) then
			return true
		end
		return false
	end
	function Fu.IsInEnemyArea(unit)
		local allyAncient = GetAncient(GetTeam())
		local enemyAncient = GetAncient(GetOpposingTeam())
		if GetUnitToUnitDistance(unit, enemyAncient) + 1280 < GetUnitToUnitDistance(unit, allyAncient) then
			return true
		end
		return false
	end
	function Fu.IsAllyHeroAroundLocation(location, radius)
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(i)
			if member ~= nil and member:IsAlive() and GetUnitToLocationDistance(member, location) <= radius then
				return true
			end
		end
		return false
	end
	function Fu.IsEnemyHeroAroundLocation(location, radius)
		for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
			if IsHeroAlive(playerId) then
				local lastSeenInfo = GetHeroLastSeenInfo(playerId)
				if lastSeenInfo ~= nil then
					local lastSeen = lastSeenInfo[1]
					if
						lastSeen ~= nil
						and Fu.GetLocationToLocationDistance(location, lastSeen.location) <= radius
						and lastSeen.time_since_seen < 2.0
					then
						return true
					end
				end
			end
		end
		return false
	end
	function Fu.IsEarlyGame()
		return DotaTime() < (Fu.IsModeTurbo() and 7 * 60 or 12 * 60)
	end
	function Fu.IsMidGame()
		local time = DotaTime()
		local midGameStart = Fu.IsModeTurbo() and 7 * 60 or 12 * 60
		local lateGameStart = Fu.IsModeTurbo() and 20 * 60 or 26 * 60
		return time >= midGameStart and time < lateGameStart
	end
	function Fu.IsLateGame()
		return DotaTime() >= (Fu.IsModeTurbo() and 20 * 60 or 26 * 60)
	end
	local function ScanForTurbo()
		for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES)) do
			if unit ~= nil and unit:GetUnitName() == "npc_dota_courier" then
				if unit:GetCurrentMovementSpeed() == 1100 then
					return true
				end
			end
		end
		return false
	end
	-- The answer of this frame is kept (#52): the early / mid / late game checks and the mode timers ask it 6 times
	-- per bot per frame (counted in the tests' stub API), and every call read each allied unit on the map. Within a
	-- frame (GameTime()) a new scan would say the same. Measured in games 083 and 084 (#251): 3.1% to 3.7% less script
	-- time per frame. Kept per frame, not once per game: the answer comes from the courier's speed, and a scan while
	-- no courier is on the allied list (before it spawns; while it is dead, unverified) says false.
	local turboAt, turboNow = nil, false
	function Fu.IsModeTurbo()
		local now = GameTime()
		if now ~= turboAt then
			turboAt, turboNow = now, ScanForTurbo()
		end
		return turboNow
	end
	-- Dev-only hook for the per-frame stress benchmark (bots/dev/perf_stress.lua): make the next
	-- IsModeTurbo call scan the allied units again instead of returning this frame's cached answer.
	function Fu.ResetTurboCacheForBenchmark()
		turboAt = nil
	end
	function Fu.CheckTimeOfDay()
		local dayNightCycle = 600
		local cycleTime = DotaTime() % dayNightCycle
		local dayLength = 300
		if cycleTime < dayLength then
			return "day", cycleTime
		else
			return "night", cycleTime
		end
	end
	local lastRoshanKillTime = 0.0
	-- Roshan's last kill on the DotaTime() clock (0 = never killed). GetRoshanKillTime() is not on that clock: in game
	-- 084 it read ~195s ahead of DotaTime() for both kills (#12; the kill at t~2097 was counted from t=2292, so the
	-- first "11 minutes up" call came at t=2952 = 2292 + 660; the kill at t~3016 gave `seen-alive since-kill=406` at
	-- t=3617, a kill time of 3211). That matches GameTime(), which also counts the time before the horn (unverified).
	-- So the DotaTime() of the first think that sees a new value is kept instead (every bot's Roshan mode reads it each
	-- think, so that is the kill within a frame), and the raw value is logged once per kill:
	-- [SHy-ROSH] kill-time raw= dota= game=.
	local rawRoshanKillTime = 0
	function Fu.GetRoshanKillTime()
		local raw = GetRoshanKillTime() or 0
		if raw > 0 and raw ~= rawRoshanKillTime then
			rawRoshanKillTime = raw
			lastRoshanKillTime = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-ROSH] t=%.0f %s kill-time raw=%.1f dota=%.1f game=%.1f rawAhead=%.1f",
					DotaTime(),
					GetTeam() == TEAM_DIRE and "dire" or "radiant",
					raw,
					DotaTime(),
					GameTime(),
					raw - DotaTime()
				)
			)
		end
		return raw > 0 and lastRoshanKillTime or 0
	end
	-- Roshan seen alive after his last kill (any unit of ours sees him: the neutral unit list holds the visible ones).
	-- Without it he counted as dead until the longest respawn wait (11 min), though a bot or the human can see him back
	-- in the pit from 8 min on (game 082, maintainer: "can't bot see roshan is up even after we peek into his pit?").
	local roshanSeenAt, roshanScanAt = -math.huge, -math.huge
	function Fu.IsRoshanAlive()
		local killTime = Fu.GetRoshanKillTime()
		if killTime == 0 or DotaTime() - killTime > (Fu.IsModeTurbo() and 6 * 60 or 11 * 60) then
			return true
		end
		local now = DotaTime()
		if roshanSeenAt <= lastRoshanKillTime and now >= roshanScanAt then
			roshanScanAt = now + 1
			for _, unit in pairs(GetUnitList(UNIT_LIST_NEUTRAL_CREEPS) or {}) do
				if unit ~= nil and not unit:IsNull() and unit:IsAlive() and unit:GetUnitName() == "npc_dota_roshan" then
					roshanSeenAt = now
					pcall(
						print,
						string.format(
							"[SHy-ROSH] t=%.0f %s seen-alive since-kill=%.0f",
							now,
							GetTeam() == TEAM_DIRE and "dire" or "radiant",
							now - lastRoshanKillTime
						)
					)
					break
				end
			end
		end
		return roshanSeenAt > lastRoshanKillTime
	end
	function Fu.IsInLaningPhase()
		local bot = GetBot()
		if bot.isInLanePhase ~= nil and bot.isInLanePhase then
			return true
		end
		return false
	end
	function Fu.IsLocationInChrono(location)
		for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and GetUnitToLocationDistance(enemyHero, location) < 300
				and enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
			then
				return true
			end
		end
		for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
			if
				Fu.IsValidHero(allyHero)
				and not allyHero:IsIllusion()
				and GetUnitToLocationDistance(allyHero, location) < 300
				and allyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
			then
				return true
			end
		end
		return false
	end
	function Fu.IsLocationInBlackHole(location)
		for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and GetUnitToLocationDistance(enemyHero, location) < 300
				and (
					enemyHero:HasModifier("modifier_enigma_black_hole_pull")
					or enemyHero:HasModifier("modifier_enigma_black_hole_pull_scepter")
				)
			then
				return true
			end
		end
		return false
	end
	function Fu.IsEnemyChronosphereInLocation(location)
		local radius = 500
		for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES)) do
			if
				Fu.IsValid(unit)
				and GetUnitToLocationDistance(unit, location) <= radius
				and unit:HasModifier("modifier_faceless_void_chronosphere_freeze")
			then
				return true
			end
		end
		return false
	end
	function Fu.IsEnemyBlackHoleInLocation(location)
		local radius = 500
		for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES)) do
			if
				Fu.IsValid(unit)
				and GetUnitToLocationDistance(unit, location) <= radius
				and (
					unit:HasModifier("modifier_enigma_black_hole_pull")
					or unit:HasModifier("modifier_enigma_black_hole_pull_scepter")
				)
			then
				return true
			end
		end
		return false
	end
	function Fu.IsLocationInArena(location, radius)
		for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and GetUnitToLocationDistance(enemyHero, location) < radius
				and (
					enemyHero:HasModifier("modifier_mars_arena_of_blood_leash")
					or enemyHero:HasModifier("modifier_mars_arena_of_blood_animation")
				)
			then
				return true
			end
		end
		for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
			if
				Fu.IsValidHero(allyHero)
				and not allyHero:IsIllusion()
				and GetUnitToLocationDistance(allyHero, location) < radius
				and allyHero:HasModifier("modifier_mars_arena_of_blood_animation")
			then
				return true
			end
		end
		return false
	end
	function Fu.IsHumanInLoc(location, radius)
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(i)
			if
				member ~= nil
				and member:IsAlive()
				and not member:IsBot()
				and not member:IsIllusion()
				and not member:HasModifier("modifier_arc_warden_tempest_double")
				and not Fu.IsMeepoClone(member)
				and GetUnitToLocationDistance(member, location) <= radius
			then
				return true
			end
		end
		return false
	end
	function Fu.GetCurrentRoshanLocation()
		local radiantRoshanLocation = Fu.Utils.RadiantRoshanLoc
		local direRoshanLocation = Fu.Utils.DireRoshanLoc
		if DotaTime() < 15 * 60 then
			return radiantRoshanLocation
		end
		if Fu.CheckTimeOfDay() == "day" then
			return radiantRoshanLocation
		else
			return direRoshanLocation
		end
	end
	function Fu.GetTormentorLocation(_)
		if Fu.CheckTimeOfDay() == "day" then
			return tormentorDayLocation
		else
			return tormentorNightLocation
		end
	end
	local radiantDayWaitLocation = Vector(7090, -7220, 256)
	local direDayWaitLocation = Vector(8280, -5350, 128)
	local radiantNightWaitLocation = Vector(-8130, 5450, 128)
	local direNightWaitLocation = Vector(-6970, 7330, 256)
	-- Game 036, 30:51: two cores went to the Tormentor while Dire took our bottom T2. Returns why
	-- our side needs us (a lane defend desire over 0.5, or enemy heroes within 1200 of one of our
	-- towers or barracks), or nil.
	function Fu.OurLaneThreatened()
		for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
			if (GetDefendLaneDesire(lane) or 0) > 0.5 then
				return "defend-lane" .. tostring(lane)
			end
		end
		for _, building in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
			if building ~= nil and not building:IsNull() and building:IsAlive() then
				local buildingName = building:GetUnitName() or ""
				if
					(string.find(buildingName, "tower", 1, true) or string.find(buildingName, "rax", 1, true))
					and #Fu.GetEnemiesNearLoc(building:GetLocation(), 1200) >= 1
				then
					return "enemy-at-" .. (string.gsub(buildingName, "npc_dota_", ""))
				end
			end
		end
		return nil
	end
	function Fu.GetTormentorWaitingLocation(_)
		local timeOfDay = Fu.CheckTimeOfDay()
		if timeOfDay == "day" then
			return GetTeam() == TEAM_RADIANT and radiantDayWaitLocation or direDayWaitLocation
		else
			return GetTeam() == TEAM_RADIANT and radiantNightWaitLocation or direNightWaitLocation
		end
	end
	local teamPlayerIds = nil
	function Fu.IsClosestToDustLocation(bot, location)
		if teamPlayerIds == nil then
			teamPlayerIds = GetTeamPlayers(GetTeam())
		end
		local closestMember = nil
		local closestDistance = 100000
		-- GetTeamMember takes a team slot (1-5), not a player ID; this loop used to pass the player ID.
		for i = 1, #teamPlayerIds do
			local member = GetTeamMember(i)
			if
				Fu.IsValidHero(member)
				and member:GetItemSlotType(member:FindItemSlot("item_dust")) == ITEM_SLOT_TYPE_MAIN
				and member:GetItemInSlot(member:FindItemSlot("item_dust")):IsFullyCastable()
				and not Fu.IsSuspiciousIllusion(member)
			then
				local distance = GetUnitToLocationDistance(member, location)
				if distance < closestDistance then
					closestMember = member
					closestDistance = distance
				end
			end
		end
		if closestMember ~= nil then
			return closestMember == bot
		end
	end
	function Fu.GetPushTPLocation(lane)
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
		local tpLocation = Fu.GetNearbyLocationToTp(laneFront)
		if Fu.GetLocationToLocationDistance(laneFront, tpLocation) < 1600 then
			return tpLocation
		end
	end
	function Fu.GetDefendTPLocation(lane)
		return GetLaneFrontLocation(GetTeam(), lane, -950)
	end
end
return installMapInfo
