-- Gather when a human player calls the team together.
local X = {}
local bot = GetBot()
local botName = bot:GetUnitName()
if
	bot == nil
	or bot:IsInvulnerable()
	or not bot:IsHero()
	or not bot:IsAlive()
	or not string.find(botName, "hero")
	or bot:IsIllusion()
then
	return
end
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local ObjectiveTravel = require(GetScriptDirectory() .. "/lib/systems/objective_travel")
local tormentorUnit = nil
local tormentorLocation = 0
local tormentorWaitingLocation = 0
local lastPingTime = 0
local canDoTormentor = false
if bot.tormentor_state == nil then
	bot.tormentor_state = false
end
if bot.tormentor_kill_time == nil then
	bot.tormentor_kill_time = 0
end
-- On X, not new chunk locals: this root script counts toward the engine's local limit (AGENTS.md).
X.TakeRules = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
-- Team levels of this frame for TakeRules.LevelAverages (reused buffers, filled in GetDesireHelper's member loop).
X.levels, X.levelIsCore, X.levelCount = {}, {}, 0
local coresNearTormentor = 0
local supportsNearTormentor = 0
local hasHumanAlly = false
local tormentorStartTime = 0
local tormentorCooldownUntil = 0
local tormentorTimeout = 60
local lastDebugLogTime = 0
local nextWaitMoveTime = 0
local lastScoutCheckTime = 0
local isTormentorSeen = false
function GetDesire()
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	local desire, reason = GetDesireHelper()
	if IsDebug and DotaTime() > 60 and DotaTime() > lastDebugLogTime + 15 then
		lastDebugLogTime = DotaTime()
		log(
			"[TORMENTOR] %s t=%.0f desire=%.2f state=%s killTime=%.0f canDo=%s reason=%s",
			bot:GetUnitName(),
			DotaTime(),
			desire,
			tostring(bot.tormentor_state),
			bot.tormentor_kill_time or 0,
			tostring(canDoTormentor),
			tostring(reason or "none")
		)
	end
	X.TrackTake()
	X.TrackAssumed()
	X.LogLate(reason)
	return RemapValClamped(Fu.GetHP(bot), 0, 0.8, 0, desire)
end
function GetDesireHelper()
	tormentorLocation = Fu.GetTormentorLocation(GetTeam())
	tormentorWaitingLocation = Fu.GetTormentorWaitingLocation(GetTeam())
	local alliesNearTormentor = Fu.GetAlliesNearLoc(tormentorLocation, 900)
	local alliesNearWaitingSpot = Fu.GetAlliesNearLoc(tormentorWaitingLocation, 900)
	local aliveAllyCount = 0
	local respawnMinutes = Fu.IsModeTurbo() and 5 or 10
	local firstSpawnMinutes = Fu.IsModeTurbo() and 10 or 20
	local humansNearTormentor = 0
	local alliesAttackingTormentor = 0
	local coreLevelSum = 0
	local supportLevelSum = 0
	coresNearTormentor = 0
	supportsNearTormentor = 0
	X.levelCount = 0
	-- The cores' damage readings, before any gate below returns (X.SampleDamage, #495 game 216).
	X.SampleDamage()
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil then
			local memberLevel = member:GetLevel()
			if member:IsAlive() then
				aliveAllyCount = aliveAllyCount + 1
				if not member:IsBot() then
					if bot.tormentor_state == false and Fu.IsValidHero(member) then
						if
							GetUnitToLocationDistance(member, tormentorLocation) <= 1300
							and IsLocationVisible(tormentorLocation)
						then
							local neutralCreeps = member:GetNearbyNeutralCreeps(1300)
							for j = #neutralCreeps, 1, -1 do
								if
									Fu.IsValid(neutralCreeps[j])
									and string.find(neutralCreeps[j]:GetUnitName(), "miniboss")
								then
									bot.tormentor_state = true
								end
							end
						end
					end
					if
						GetUnitToLocationDistance(member, tormentorLocation) <= 1600
						or GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 1600
					then
						humansNearTormentor = humansNearTormentor + 1
					end
				end
				local memberTarget = Fu.GetProperTarget(member)
				if Fu.IsTormentor(memberTarget) and Fu.IsAttacking(member) then
					alliesAttackingTormentor = alliesAttackingTormentor + 1
				end
				if member.tormentor_team_healthy == nil then
					member.tormentor_team_healthy = false
				end
				if member.tormentor_team_healthy == true then
					bot.tormentor_team_healthy = true
				end
				if Fu.IsCore(member) then
					if
						GetUnitToLocationDistance(member, tormentorLocation) <= 900
						or GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 900
					then
						coresNearTormentor = coresNearTormentor + 1
					end
				else
					if
						GetUnitToLocationDistance(member, tormentorLocation) <= 900
						or GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 900
					then
						supportsNearTormentor = supportsNearTormentor + 1
					end
				end
			end
			-- Every member that exists, alive or dead: averaged after the late gate below (TakeRules.LevelAverages).
			X.levelCount = X.levelCount + 1
			X.levels[X.levelCount] = memberLevel
			X.levelIsCore[X.levelCount] = Fu.IsCore(member)
			if member.tormentor_state == true then
				bot.tormentor_state = true
			end
			if
				member.tormentor_kill_time ~= nil
				and member.tormentor_kill_time > 0
				and member.tormentor_kill_time > bot.tormentor_kill_time
			then
				bot.tormentor_kill_time = member.tormentor_kill_time
			end
			if not member:IsBot() and not hasHumanAlly then
				hasHumanAlly = true
			end
		end
	end
	if
		X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo())
		and X.TakeRules.LateGateWhy(true, bot.tormentor_state == true, humansNearTormentor, X.HealthyAlliesNear())
	then
		-- After 40:00 (25:00 Turbo) a new call needs 3 healthy allies within 4000 of the Tormentor; a running call
		-- (state on, any bot of the team) goes on (#495, TakeRules.LateGateWhy).
		return BOT_MODE_DESIRE_NONE, "late_few_allies"
	end
	-- Team levels (#495): averages of the members that exist (TakeRules.LevelAverages), not the old running sums that
	-- went back to 0 at every member under the bar. coreLevelSum / supportLevelSum hold 3x and 2x the averages here, so
	-- the "/ 3" and "/ 2" further down (left as they are) turn them into the averages.
	do
		local coreAvg, suppAvg, coreOld, suppOld = X.TakeRules.LevelAverages(X.levels, X.levelIsCore, X.levelCount)
		coreLevelSum = coreAvg * 3
		supportLevelSum = suppAvg * 2
		X.coreAvg, X.suppAvg = coreAvg, suppAvg
		X.oldLevelsBlocked = not X.TakeRules.LevelsReady(coreOld, suppOld)
		if bot.tormentor_state ~= true then
			X.callOkLogged = false
		end
	end
	local enemyAncient = GetAncient(GetOpposingTeam())
	if
		#alliesNearTormentor <= 1
		and humansNearTormentor == 0
		and GetUnitToLocationDistance(bot, tormentorLocation) > 1600
		and (
			GetUnitToUnitDistance(bot, enemyAncient) < 4000
				and #Fu.GetEnemiesNearLoc(enemyAncient:GetLocation(), 4000) > 0
			or Fu.IsDoingRoshan(bot) and bot:GetActiveModeDesire() >= BOT_MODE_DESIRE_HIGH
		)
	then
		return BOT_MODE_DESIRE_NONE, "near_enemy_ancient_or_rosh"
	end
	if
		#Fu.GetEnemiesNearLoc(GetAncient(GetTeam()):GetLocation(), 2000) >= 2
		or (
			GetTower(GetTeam(), TOWER_TOP_3) == nil
			or GetTower(GetTeam(), TOWER_MID_3) == nil
			or GetTower(GetTeam(), TOWER_BOT_3) == nil
		)
	then
		return BOT_MODE_DESIRE_NONE, "base_threatened"
	end
	-- Base siege (defend.lua Defend.GetBaseSiege, kept 10s after the last sighting): stay home.
	do
		local states = Fu.Utils.GameStates
		local siege = states ~= nil and states.baseSiege or nil
		if siege ~= nil and DotaTime() - siege.at <= 10 then
			if bot.tormentor_state == true and DotaTime() >= (bot._tormentorStayLogAt or -999) then
				bot._tormentorStayLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s stay why=base-siege(%d)",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						siege.n
					)
				)
			end
			return BOT_MODE_DESIRE_NONE, "base_siege"
		end
	end
	-- Not only the Ancient and T3s: a lane we should defend or enemy heroes at any of our towers
	-- or barracks keeps us home (game 036, bottom T2 lost at 31:18 during a Tormentor call).
	do
		local why = Fu.OurLaneThreatened()
		if why ~= nil then
			if bot.tormentor_state == true and DotaTime() >= (bot._tormentorStayLogAt or -999) then
				bot._tormentorStayLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s stay why=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						why
					)
				)
			end
			return BOT_MODE_DESIRE_NONE, "lane_threatened"
		end
	end
	coreLevelSum = coreLevelSum / 3
	supportLevelSum = supportLevelSum / 2
	if supportLevelSum < 11 then
		return BOT_MODE_DESIRE_NONE, "supp_lvl_low"
	end
	local isGoodRightClickDamage = X.IsGoodRighClickDamage()
	if DotaTime() >= firstSpawnMinutes * 60 and DotaTime() - bot.tormentor_kill_time >= respawnMinutes * 60 then
		X.AssumeUp(coreLevelSum, supportLevelSum, isGoodRightClickDamage, firstSpawnMinutes, respawnMinutes)
		if not X.IsTormentorAlive() and bot.tormentor_state ~= true then
			if
				coreLevelSum >= 13
				and supportLevelSum >= 11
				and GetUnitToUnitDistance(bot, enemyAncient) > 4000
				and GetUnitToLocationDistance(bot, tormentorLocation) <= 9200
				and isGoodRightClickDamage
			then
				local closestBot = nil
				local closestDistance = 100000
				for i = 1, 5 do
					local member = GetTeamMember(i)
					if Fu.IsValidHero(member) and member:IsBot() then
						local distance = GetUnitToLocationDistance(member, tormentorLocation)
						if distance < closestDistance and (not Fu.IsCore(member) or distance < 2800) then
							closestBot = member
							closestDistance = distance
						end
					end
				end
				if closestBot ~= nil and bot == closestBot and bot.tormentor_state == false then
					if not bot:WasRecentlyDamagedByAnyHero(15) then
						return BOT_MODE_DESIRE_VERYHIGH, "scout_go"
					end
				end
			end
		else
			bot.tormentor_state = true
		end
	else
		bot.tormentor_state = false
	end
	if DotaTime() < tormentorCooldownUntil then
		bot.tormentor_state = false
		return BOT_MODE_DESIRE_NONE, "tormentor_cooldown"
	end
	if bot.tormentor_state == true and tormentorStartTime == 0 then
		tormentorStartTime = DotaTime()
	end
	if tormentorStartTime > 0 and DotaTime() - tormentorStartTime > tormentorTimeout then
		local tormentor = nil
		local neutralCreeps = bot:GetNearbyNeutralCreeps(1600)
		for _, creep in pairs(neutralCreeps) do
			if Fu.IsValid(creep) and Fu.IsTormentor(creep) then
				tormentor = creep
				break
			end
		end
		if tormentor == nil or Fu.GetHP(tormentor) > 0.3 then
			bot.tormentor_kill_time = DotaTime()
			bot.tormentor_state = false
			bot.tormentor_team_healthy = false
			tormentorStartTime = 0
			canDoTormentor = false
			-- Nothing set this cooldown, so the check above never fired and a failed attempt could restart at
			-- once. Wait 90s before the next try.
			tormentorCooldownUntil = DotaTime() + 90
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s give-up why=timeout tormentorHp=%.2f retry-after=90s",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tormentor ~= nil and Fu.GetHP(tormentor) or -1
				)
			)
			return BOT_MODE_DESIRE_NONE, "tormentor_timeout"
		end
	end
	if bot.tormentor_state == false then
		tormentorStartTime = 0
	end
	if
		bot.tormentor_state == true
		and isGoodRightClickDamage
		and coreLevelSum >= 13
		and supportLevelSum >= 11
		and (not hasHumanAlly or hasHumanAlly and X.DidHumanPingedOrAtLocation())
		and (
			bot.tormentor_kill_time == 0 and aliveAllyCount >= 5
			or bot.tormentor_kill_time == 0 and aliveAllyCount >= 4 and coresNearTormentor >= 3 and supportsNearTormentor >= 1
			or bot.tormentor_kill_time > 0 and aliveAllyCount >= 3 and Fu.GetAliveAllyCoreCount() >= 2
			or alliesAttackingTormentor >= 2 and coresNearTormentor >= 2
		)
	then
		if bot.tormentor_state == true and bot.tormentor_team_healthy == false and bot == Fu.GetFirstBotInTeam() then
			if X.IsTeamHealthy() then
				bot.tormentor_team_healthy = true
			end
		end
		if bot.tormentor_team_healthy == false then
			return BOT_MODE_DESIRE_NONE, "team_not_healthy"
		end
		canDoTormentor = true
		if
			Fu.GetHP(bot) < 0.3
			and not bot:HasModifier("modifier_item_crimson_guard_extra")
			and Fu.IsTormentor(tormentorUnit)
		then
			local tormentorHp = Fu.GetHP(tormentorUnit)
			if tormentorHp > 0.15 and Fu.GetHP(bot) < tormentorHp then
				return BOT_MODE_DESIRE_NONE, "bot_low_hp"
			end
		end
		local desire = BOT_MODE_DESIRE_VERYHIGH
		if
			#alliesNearTormentor >= 2
			or #alliesNearWaitingSpot >= 2
			or coresNearTormentor >= 1
			or supportsNearTormentor >= 2
			or humansNearTormentor >= 1
		then
			desire = BOT_MODE_DESIRE_VERYHIGH
		else
			desire = BOT_MODE_DESIRE_HIGH
		end
		local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
		X.LogCallOk(#alliesNearTormentor, humansNearTormentor)
		return desire - #nearbyEnemies * BOT_MODE_DESIRE_VERYHIGH / 5, "do_tormentor"
	end
	if bot.tormentor_state == false then
		bot.tormentor_team_healthy = false
	end
	canDoTormentor = false
	return BOT_MODE_DESIRE_NONE, "state_false_or_conditions_unmet"
end
function Think()
	if Fu.CanNotUseAction(bot) then
		return
	end
	if
		bot.tormentor_state == true
		and GetUnitToLocationDistance(bot, tormentorLocation) > 800
		and GetUnitToLocationDistance(bot, tormentorLocation) < 1800
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(Min(1600, bot:GetAttackRange() + 300), true)
		if Fu.IsValid(laneCreeps[1]) and Fu.CanBeAttacked(laneCreeps[1]) then
			bot:Action_AttackUnit(laneCreeps[1], false)
			return
		end
	end
	if bot.tormentor_state == true and not X.IsEnoughAllies(tormentorWaitingLocation, 1600) then
		if X.GetClosestBot() == bot and DotaTime() > lastScoutCheckTime + 15.0 then
			if GetUnitToLocationDistance(bot, tormentorLocation) <= 350 then
				local neutralCreeps = bot:GetNearbyNeutralCreeps(900)
				for i = #neutralCreeps, 1, -1 do
					if Fu.IsValid(neutralCreeps[i]) and string.find(neutralCreeps[i]:GetUnitName(), "miniboss") then
						lastScoutCheckTime = DotaTime()
						isTormentorSeen = true
					end
				end
				if not isTormentorSeen then
					bot.tormentor_kill_time = DotaTime()
					bot.tormentor_state = false
					isTormentorSeen = false
				end
			end
			bot:Action_MoveToLocation(tormentorLocation)
			return
		end
		-- Far from the Tormentor gather spot: TP or Twin Gate when clearly faster.
		if
			GetUnitToLocationDistance(bot, tormentorWaitingLocation) > 3000
			and ObjectiveTravel.Go(bot, tormentorWaitingLocation, "tormentor")
		then
			return
		end
		if DotaTime() >= nextWaitMoveTime then
			bot:Action_MoveToLocation(tormentorWaitingLocation + RandomVector(300))
			nextWaitMoveTime = DotaTime() + RandomFloat(0.05, 0.2)
			return
		end
	else
		if GetUnitToLocationDistance(bot, tormentorLocation) > bot:GetAttackRange() + 50 then
			if
				GetUnitToLocationDistance(bot, tormentorLocation) > 3000
				and ObjectiveTravel.Go(bot, tormentorLocation, "tormentor")
			then
				return
			end
			bot:Action_MoveToLocation(tormentorLocation)
			return
		else
			local neutralCreeps = bot:GetNearbyNeutralCreeps(900)
			for _, creep in pairs(neutralCreeps) do
				if Fu.IsValid(creep) and string.find(creep:GetUnitName(), "miniboss") then
					tormentorUnit = creep
					if GetUnitToUnitDistance(bot, creep) > bot:GetAttackRange() + 50 then
						bot:Action_MoveDirectly(tormentorLocation)
						return
					else
						if X.IsEnoughAllies(tormentorLocation, 900) or Fu.GetHP(creep) < 0.25 then
							bot:Action_AttackUnit(creep, true)
							return
						end
					end
					if Fu.GetFirstBotInTeam() == bot and canDoTormentor and DotaTime() > lastPingTime + 15 then
						lastPingTime = DotaTime()
						bot:ActionImmediate_Chat(Localization.Get("can_try_tormentor"), false)
						bot:ActionImmediate_Ping(creep:GetLocation().x, creep:GetLocation().y, true)
						return
					end
				end
			end
		end
	end
end
function X.IsTormentorAlive()
	if IsLocationVisible(tormentorLocation) then
		for i = 1, 5 do
			local member = GetTeamMember(i)
			if member ~= nil and member:IsAlive() then
				if GetUnitToLocationDistance(member, tormentorLocation) <= 350 then
					local neutralCreeps = member:GetNearbyNeutralCreeps(900)
					for j = #neutralCreeps, 1, -1 do
						if Fu.IsValid(neutralCreeps[j]) and string.find(neutralCreeps[j]:GetUnitName(), "miniboss") then
							return true
						end
					end
					member.tormentor_kill_time = DotaTime()
				end
			end
		end
	end
	return false
end
function X.IsEnoughAllies(location, radius)
	local alliesInRange = 0
	local coresInRange = 0
	local supportsInRange = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			if GetUnitToLocationDistance(member, location) <= radius then
				alliesInRange = alliesInRange + 1
				if Fu.IsCore(member) then
					coresInRange = coresInRange + 1
				else
					supportsInRange = supportsInRange + 1
				end
			end
		end
	end
	-- Acks: who the gather waits for. An ally counts when at the spot, in Tormentor mode (bots),
	-- or in the first 5s of the call. One that stayed in another mode after that declined, and
	-- the four-with-two-cores bar drops to the allies who are coming (a core busy elsewhere
	-- used to hold the whole group).
	if bot.tormentor_state then
		bot._tormentorCallAt = bot._tormentorCallAt or DotaTime()
	else
		bot._tormentorCallAt = nil
	end
	local callAge = DotaTime() - (bot._tormentorCallAt or DotaTime())
	local avail, availCores = 0, 0
	local declined = {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local here = GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 1600
				or GetUnitToLocationDistance(member, tormentorLocation) <= 900
			if here or member == bot or (member:IsBot() and Fu.IsDoingTormentor(member)) or callAge < 5 then
				avail = avail + 1
				if Fu.IsCore(member) then
					availCores = availCores + 1
				end
			else
				declined[#declined + 1] = (string.gsub(member:GetUnitName(), "npc_dota_hero_", ""))
			end
		end
	end
	local needCores = math.min(2, math.max(1, availCores))
	local allComing = alliesInRange >= math.max(3, avail) and coresInRange >= needCores
	if radius >= 1600 and #declined > 0 and DotaTime() >= (bot._tormentorAckLogAt or -999) then
		bot._tormentorAckLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s gather here=%d/%d cores=%d/%d declined=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				alliesInRange,
				avail,
				coresInRange,
				needCores,
				table.concat(declined, ",")
			)
		)
	end
	-- Four heroes with two cores waited ~75s for the fifth (28:00) while a creep wave grew on
	-- our high ground. Once four with two cores have been gathered for 20s, they start.
	-- One timer for the whole gather. Only the wide waiting-spot check (1600) resets it, so the
	-- closer check at the Tormentor (900) does not start a second 20s wait.
	if alliesInRange >= 4 and coresInRange >= 2 then
		bot._tormentorGatherSince = bot._tormentorGatherSince or DotaTime()
	elseif radius >= 1600 then
		bot._tormentorGatherSince = nil
	end
	local since = bot._tormentorGatherSince
	local waitedLong = since ~= nil and DotaTime() - since >= 20 and alliesInRange >= 4 and coresInRange >= 2
	return (
		bot.tormentor_kill_time == 0 and alliesInRange >= 5
		or bot.tormentor_kill_time == 0 and alliesInRange >= 4 and coresInRange >= 3 and supportsInRange >= 1
		or bot.tormentor_kill_time == 0 and waitedLong
		or bot.tormentor_kill_time > 0 and alliesInRange >= 3
		or allComing
	) and coresInRange >= needCores
end
function X.GetClosestBot()
	local alliesNearWaitingSpot = Fu.GetAlliesNearLoc(tormentorWaitingLocation, 2800)
	local closestBot = nil
	local closestScore = math.huge
	for _, allyHero in pairs(alliesNearWaitingSpot) do
		if Fu.IsValidHero(allyHero) and GetUnitToLocationDistance(allyHero, tormentorLocation) < 2000 then
			local distance = GetUnitToLocationDistance(allyHero, tormentorLocation)
			if closestScore > distance * (1 - Fu.GetHP(allyHero)) then
				closestScore = distance
				closestBot = allyHero
			end
		end
	end
	return closestBot
end
function X.IsTeamHealthy()
	local healthyCount = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if Fu.IsValid(member) and (Fu.GetHP(member) > 0.5 or not member:IsBot()) then
			healthyCount = healthyCount + 1
		end
	end
	return healthyCount >= Fu.GetNumOfAliveHeroes(false)
end
local bestRightClickDamage = {}
local lastThresholdChatTime = 0
-- The cores' readings (#495, game 216): taken at most once a second at the top of GetDesireHelper, before any of its
-- gates, so the number moves even while a gate (the late gate, a threatened lane) returns first; it used to be read
-- only when the mode got as far as the call check, so each bot's view held whatever reading it once got (game 216:
-- Puck 53, Techies 408, Bloodseeker 453 for the same team). A reading counts unless a damage or attack-speed buff is
-- on (TakeRules.DamageSkip); it used to skip a core with any timed modifier (Fu.DoesUnitHaveTemporaryBuff). Each core
-- keeps its best clean reading. X.damageParts[playerId] = { name, pos, now, skip } for the damage-parts line.
X.damageParts = {}
function X.SampleDamage()
	local now = DotaTime()
	if
		X.damageSampleAt ~= nil
		and now - X.damageSampleAt < X.TakeRules.DAMAGE_SAMPLE_GAP
		and now >= X.damageSampleAt
	then
		return
	end
	X.damageSampleAt = now
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and member:CanBeSeen() and Fu.IsCore(member) then
			local position = Fu.GetPosition(member)
			local rightClickDamage = X.TakeRules.CoreDamage(member:GetAttackDamage(), member:GetAttackSpeed(), position)
			local skip = X.TakeRules.DamageSkip(member:GetUnitName(), Fu.GetHP(member), function(name)
				return member:HasModifier(name)
			end)
			local playerId = member:GetPlayerID()
			if bestRightClickDamage[playerId] == nil then
				bestRightClickDamage[playerId] = 0
			end
			if skip == nil and bestRightClickDamage[playerId] < rightClickDamage then
				bestRightClickDamage[playerId] = rightClickDamage
			end
			X.damageParts[playerId] = {
				name = string.sub((string.gsub(member:GetUnitName(), "npc_dota_hero_", "")), 1, 8),
				pos = position,
				now = rightClickDamage,
				skip = skip,
			}
		end
	end
	X.LogDamageParts()
end
-- [SHy-TORMENTOR] damage-parts (#495, game 216): once a minute per team from 15:00 (5:00 in Turbo), this bot's
-- view: total= (the sum of the best readings, the number the bar reads), bar=, and per core name:pN:now=:best=, with
-- skip=<buff> when this second's reading did not count.
function X.LogDamageParts()
	if not X.TakeRules.DamageLogDue(X.TakeRules.damageLogAt, GetTeam(), DotaTime(), Fu.IsModeTurbo() and 10 or 20) then
		return
	end
	local parts = {}
	for playerId, part in pairs(X.damageParts) do
		parts[#parts + 1] = string.format(
			"%s:p%d:now=%.0f:best=%.0f%s",
			part.name,
			part.pos or 0,
			part.now,
			bestRightClickDamage[playerId] or 0,
			part.skip and (":skip=" .. part.skip) or ""
		)
	end
	table.sort(parts)
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s damage-parts total=%.0f bar=%.0f killTime=%.0f parts=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			X.DamageTotal(),
			X.TakeRules.DAMAGE_BAR,
			bot.tormentor_kill_time or 0,
			table.concat(parts, ",")
		)
	)
end
function X.IsGoodRighClickDamage()
	if bot.tormentor_kill_time > 0 then
		return true
	end
	local totalDamage = X.DamageTotal()
	if
		not Fu.IsDoingTormentor(bot)
		and Fu.GetFirstBotInTeam() == bot
		and bot.tormentor_state == true
		and DotaTime() - lastThresholdChatTime < 30
		and totalDamage >= X.TakeRules.DAMAGE_BAR
	then
		ChatRules.SayDecision(bot, Localization.Get("say_tormentor_ready"), "tormentor_threshold")
		lastThresholdChatTime = DotaTime()
	end
	return totalDamage >= X.TakeRules.DAMAGE_BAR
end
local humanPinged = false
function X.DidHumanPingedOrAtLocation()
	local humanPlayer, ping = Fu.GetHumanPing()
	if bot.tormentor_state == true and humanPlayer and ping and not humanPinged then
		if
			Fu.GetDistance(ping.location, tormentorWaitingLocation) <= 800
			or Fu.GetDistance(ping.location, tormentorLocation) <= 800
		then
			if GameTime() < ping.time + 15 then
				humanPinged = true
			end
		end
	end
	if bot.tormentor_state == false then
		humanPinged = false
	elseif bot.tormentor_state == true and humanPinged then
		return true
	end
	return false
end
-- The allies who can come to a late call (the late gate, #495; TakeRules.LateAllyCanCome): alive, with
-- TakeRules.LATE_ALLY_HP or more, not in a fight, and at the Tormentor within TakeRules.LATE_ALLY_ETA seconds
-- (ObjectiveTravel.Eta: walk, or a ready TP to our tower nearest it). This bot counts too. It used to count the allies
-- already within 4000 of the Tormentor, which never reached 3 after 40:00 in game 215. Kept for one second
-- (ObjectiveTravel.Best reads each ally's items and our towers); X.canComeDetail lists hero:eta for the late-gate line,
-- with "!" for an ally in a fight and "-" for one that is dead or hurt.
function X.HealthyAlliesNear()
	local now = DotaTime()
	if X.canComeAt ~= nil and now - X.canComeAt < 1 and now >= X.canComeAt then
		return X.canComeCount
	end
	local location = Fu.GetTormentorLocation(GetTeam())
	local count, detail = 0, {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil then
			local name = string.sub((string.gsub(member:GetUnitName(), "npc_dota_hero_", "")), 1, 8)
			local alive = member:IsAlive() and Fu.IsValidHero(member)
			local hp = alive and Fu.GetHP(member) or 0
			local inFight = false
			local eta = nil
			if alive then
				inFight = #Fu.GetEnemiesNearLoc(member:GetLocation(), X.TakeRules.LATE_FIGHT_RADIUS) > 0
					or member:WasRecentlyDamagedByAnyHero(X.TakeRules.LATE_FIGHT_HIT)
				eta = ObjectiveTravel.Eta(member, location)
			end
			if X.TakeRules.LateAllyCanCome(alive, hp, inFight, eta) then
				count = count + 1
			end
			if not alive or hp < X.TakeRules.LATE_ALLY_HP then
				detail[#detail + 1] = name .. ":-"
			else
				detail[#detail + 1] = string.format("%s:%.0f%s", name, eta or -1, inFight and "!" or "")
			end
		end
	end
	X.canComeAt, X.canComeCount, X.canComeDetail = now, count, table.concat(detail, ",")
	return count
end
-- Allied heroes alive with TakeRules.LATE_ALLY_HP or more within TakeRules.LATE_ALLY_RADIUS of our Tormentor (the
-- old late-gate count, now only the call-ok line's alliesNear4000= field).
function X.HealthyAlliesNear4000()
	local location = Fu.GetTormentorLocation(GetTeam())
	local count = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and member:IsAlive()
			and Fu.GetHP(member) >= X.TakeRules.LATE_ALLY_HP
			and GetUnitToLocationDistance(member, location) <= X.TakeRules.LATE_ALLY_RADIUS
		then
			count = count + 1
		end
	end
	return count
end
-- The team's right-click damage read by X.IsGoodRighClickDamage (its bar is 500), for the late-gate and assumed-up lines.
function X.DamageTotal()
	local total = 0
	for _, damage in pairs(bestRightClickDamage) do
		total = total + damage
	end
	return total
end
-- [SHy-TORMENTOR] late-gate (#495): after 40:00 (25:00 Turbo), while no call runs, once per team when the gate's answer
-- or the reason after it changes (TakeRules.LateLogDue). open: allies who can come reach TakeRules.LATE_ALLY_MIN;
-- next=: the mode's reason this frame (late_few_allies when closed; the next gate or do_tormentor when open).
function X.LogLate(reason)
	if
		bot.tormentor_state == true
		or not X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo())
		or X.canComeAt == nil
		or DotaTime() - X.canComeAt > 1.5
	then
		return
	end
	local open = reason ~= "late_few_allies"
	local key = (open and "open:" or "closed:") .. tostring(reason)
	if not X.TakeRules.LateLogDue(X.TakeRules.lateLogAt, GetTeam(), key, DotaTime()) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s late-gate %s canCome=%d need=%d alliesNear4000=%d next=%s damage=%.0f killTime=%.0f allies=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			open and "open" or "closed",
			X.canComeCount or 0,
			X.TakeRules.LATE_ALLY_MIN,
			X.HealthyAlliesNear4000(),
			tostring(reason),
			X.DamageTotal(),
			bot.tormentor_kill_time or 0,
			X.canComeDetail or "-"
		)
	)
end
-- Assume the Tormentor is up (#495, TakeRules.AssumedUp): called in the spawn branch of GetDesireHelper, after the level
-- bar and the right-click damage are known. No sighting by TakeRules.ASSUME_GRACE seconds after it should be back, and
-- nothing that stops the call next (TakeRules.AssumeBlockWhy): the call starts as if a teammate had seen it
-- (`bot.tormentor_state`, which the team copies). Logs `assumed-up` once, and `assume-wait why=` once per team when the
-- time has come but a check stops it (when the why changes, at most every 20s).
function X.AssumeUp(coreLevel, suppLevel, damageOk, firstSpawnMinutes, respawnMinutes)
	if bot.tormentor_state == true then
		return
	end
	local lastBlankEnd = nil
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member.tormentor_assume_blank_end ~= nil then
			lastBlankEnd = math.max(lastBlankEnd or -math.huge, member.tormentor_assume_blank_end)
		end
	end
	if
		not X.TakeRules.AssumedUp(DotaTime(), bot.tormentor_kill_time, firstSpawnMinutes, respawnMinutes, lastBlankEnd)
	then
		return
	end
	local why = X.TakeRules.AssumeBlockWhy(
		X.TakeRules.LevelsReady(coreLevel, suppLevel),
		damageOk,
		hasHumanAlly,
		bot.tormentor_kill_time,
		Fu.GetNumOfAliveHeroes(false),
		Fu.GetAliveAllyCoreCount(),
		X.IsTeamHealthy()
	)
	if why ~= nil then
		if X.TakeRules.LateLogDue(X.TakeRules.assumeLogAt, GetTeam(), why, DotaTime()) then
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s assume-wait why=%s coreAvg=%.1f suppAvg=%.1f damage=%.0f alive=%d killTime=%.0f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					why,
					coreLevel or 0,
					suppLevel or 0,
					X.DamageTotal(),
					Fu.GetNumOfAliveHeroes(false),
					bot.tormentor_kill_time or 0
				)
			)
		end
		return
	end
	bot.tormentor_state = true
	X.assumedAt, X.assumedSeen = DotaTime(), false
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s assumed-up killTime=%.0f coreAvg=%.1f suppAvg=%.1f damage=%.0f late=%s canCome=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			bot.tormentor_kill_time or 0,
			coreLevel or 0,
			suppLevel or 0,
			X.DamageTotal(),
			tostring(X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo())),
			X.canComeAt ~= nil and tostring(X.canComeCount) or "-"
		)
	)
end
-- [SHy-TORMENTOR] assumed-end (#495): the call this bot assumed has ended; why= TakeRules.AssumedEndWhy (taken, seen,
-- empty: the spot was empty or the call timed out with nothing seen, ended: a gate or a give-up).
function X.TrackAssumed()
	if X.assumedAt == nil then
		return
	end
	if bot.tormentor_state == true then
		if X.takeAt ~= nil or Fu.IsTormentor(tormentorUnit) then
			X.assumedSeen = true
		end
		return
	end
	local takenAt = nil
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and (member.tormentor_taken_at or -math.huge) > (takenAt or -math.huge) then
			takenAt = member.tormentor_taken_at
		end
	end
	local why = X.TakeRules.AssumedEndWhy(X.assumedAt, takenAt, X.assumedSeen, bot.tormentor_kill_time)
	if why == "empty" or why == "ended" then
		-- Nothing seen: the team makes no new guess for TakeRules.ASSUME_RETRY seconds (X.AssumeUp).
		bot.tormentor_assume_blank_end = DotaTime()
	end
	local spot = Fu.GetTormentorLocation(GetTeam())
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s assumed-end why=%s secs=%.0f killTime=%.0f dist=%.0f atSpot=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			DotaTime() - X.assumedAt,
			bot.tormentor_kill_time or 0,
			GetUnitToLocationDistance(bot, spot),
			#Fu.GetAlliesNearLoc(spot, 900)
		)
	)
	X.assumedAt, X.assumedSeen = nil, nil
end
-- [SHy-TORMENTOR] call-ok: once per call per bot, when the call goes on only through the new rules (#495): the team's
-- levels pass on average but not by the old running sums, and/or it is late with at most one ally at the Tormentor.
function X.LogCallOk(alliesAtTormentor, humansNear)
	if X.callOkLogged then
		return
	end
	local why = X.TakeRules.CallOkWhy(
		X.oldLevelsBlocked == true,
		X.TakeRules.OldLateBlocked(X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo()), alliesAtTormentor, humansNear)
	)
	if why == nil then
		return
	end
	X.callOkLogged = true
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s call-ok why=%s coreAvg=%.1f suppAvg=%.1f alliesNear4000=%d canCome=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			X.coreAvg or 0,
			X.suppAvg or 0,
			X.HealthyAlliesNear4000(),
			X.HealthyAlliesNear()
		)
	)
end
-- [SHy-TORMENTOR] taken (#495): during a call, a bot within TakeRules.TAKEN_RADIUS of the Tormentor keeps its last HP
-- read; when the Tormentor is gone soon after a read under TakeRules.TAKEN_HP (TakeRules.TakeOutcome), the team logs
-- the take once. Runs every GetDesire, also after the call's state went off at the kill.
function X.TrackTake()
	if bot.tormentor_state ~= true and X.takeAt == nil then
		X.takeStart = nil
		return
	end
	local now = DotaTime()
	local spot = Fu.GetTormentorLocation(GetTeam())
	local distance = GetUnitToLocationDistance(bot, spot)
	local found = nil
	if Fu.IsTormentor(tormentorUnit) then
		found = tormentorUnit
	elseif distance <= 1600 then
		for _, creep in pairs(bot:GetNearbyNeutralCreeps(1600)) do
			if Fu.IsTormentor(creep) then
				found = creep
				break
			end
		end
	end
	if found ~= nil and bot.tormentor_state == true and distance <= X.TakeRules.TAKEN_RADIUS then
		X.takeUnit, X.takeHp, X.takeAt = found, Fu.GetHP(found), now
		X.takeStart = X.takeStart or now
		return
	end
	local outcome = X.TakeRules.TakeOutcome(
		X.takeHp,
		X.takeAt,
		now,
		found ~= nil or Fu.IsTormentor(X.takeUnit),
		#Fu.GetAlliesNearLoc(spot, X.TakeRules.TAKEN_RADIUS),
		IsLocationVisible(spot)
	)
	if outcome == "taken" then
		local logged = false
		for i = 1, 5 do
			local member = GetTeamMember(i)
			if member ~= nil and (member.tormentor_taken_at or -999) > now - 60 then
				logged = true
			end
		end
		if not logged then
			bot.tormentor_taken_at = now
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s taken lastHp=%.2f secs=%.0f hitters=%d by=%s",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					X.takeHp,
					now - (X.takeStart or now),
					#Fu.GetAlliesNearLoc(spot, X.TakeRules.TAKEN_RADIUS),
					GetTeam() == TEAM_RADIANT and "radiant" or "dire"
				)
			)
		end
	end
	if outcome == "taken" or outcome == "drop" then
		X.takeUnit, X.takeHp, X.takeAt, X.takeStart = nil, nil, nil, nil
	end
end
if SafeCall then
	local getDesire = GetDesire
	local think = Think
	if getDesire then
		GetDesire = SafeCall(getDesire, 0, "WATCHER_GetDesire")
	end
	if think then
		Think = SafeCall(think, nil, "WATCHER_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("assemble_with_humans.GetDesire", GetDesire)
	Think = Perf.Wrap("assemble_with_humans.Think", Think)
end
