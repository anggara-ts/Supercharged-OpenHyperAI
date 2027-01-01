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
-- On X, not new chunk locals: this root script counts toward the engine's local limit (AGENTS.md).
X.Rules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
X.KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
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
local coresNearTormentor = 0
local supportsNearTormentor = 0
local hasHumanAlly = false
local tormentorStartTime = 0
local tormentorCooldownUntil = 0
local lastDebugLogTime = 0
local nextWaitMoveTime = 0
local lastScoutCheckTime = 0
local isTormentorSeen = false
function GetDesire()
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	local desire, reason, coreLvl, suppLvl, damage = GetDesireHelper()
	-- [SHy-TORMENTOR] not-ready: why the team does not go once the Tormentor is up, once per 60s per team (game 102: no
	-- Tormentor line at all). why= is the first unmet gate (TormentorRules.NotReadyWhy) or the mode's early reason.
	if
		desire <= 0
		and reason ~= "do_tormentor"
		and X.Rules.SpawnUp(DotaTime(), Fu.IsModeTurbo(), bot.tormentor_kill_time)
		and X.Rules.LogDue(X.Rules.notReadyLogAt, GetTeam(), DotaTime())
	then
		local why = reason
		if reason == "state_false_or_conditions_unmet" then
			why = X.Rules.NotReadyWhy(
				bot.tormentor_state == true,
				damage,
				coreLvl,
				suppLvl,
				not hasHumanAlly or X.DidHumanPingedOrAtLocation()
			)
		end
		local scoutBy = bot._tormentorScoutBy
		scoutBy = (scoutBy ~= nil and not scoutBy:IsNull())
				and ("(" .. (string.gsub(scoutBy:GetUnitName(), "npc_dota_hero_", "")) .. ")")
			or ""
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s not-ready why=%s reason=%s state=%s coreLvl=%s suppLvl=%s damage=%s alive=%d coresNear=%d suppsNear=%d killTime=%.0f human=%s scout=%s%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(why),
				tostring(reason),
				tostring(bot.tormentor_state),
				coreLvl ~= nil and string.format("%.1f", coreLvl) or "-",
				suppLvl ~= nil and string.format("%.1f", suppLvl) or "-",
				tostring(damage),
				Fu.GetNumOfAliveHeroes(false),
				coresNearTormentor,
				supportsNearTormentor,
				bot.tormentor_kill_time or 0,
				tostring(hasHumanAlly),
				tostring(bot._tormentorScout or "-"),
				scoutBy
			)
		)
	end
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
	return RemapValClamped(Fu.GetHP(bot), 0, 0.8, 0, desire)
end
function GetDesireHelper()
	-- The scout's why for the not-ready line is this frame's (set in the scout block below; "-" when it was not reached).
	bot._tormentorScout, bot._tormentorScoutBy = nil, nil
	tormentorLocation = Fu.GetTormentorLocation(GetTeam())
	tormentorWaitingLocation = Fu.GetTormentorWaitingLocation(GetTeam())
	local alliesNearTormentor = Fu.GetAlliesNearLoc(tormentorLocation, 900)
	local alliesNearWaitingSpot = Fu.GetAlliesNearLoc(tormentorWaitingLocation, 900)
	local aliveAllyCount = 0
	local respawnMinutes = X.Rules.RespawnMinutes(Fu.IsModeTurbo())
	local firstSpawnMinutes = X.Rules.FirstSpawnMinutes(Fu.IsModeTurbo())
	local humansNearTormentor = 0
	local alliesAttackingTormentor = 0
	local coreLevelSum = 0
	local supportLevelSum = 0
	coresNearTormentor = 0
	supportsNearTormentor = 0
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
			if Fu.IsCore(member) then
				if memberLevel < 13 then
					coreLevelSum = 0
				else
					coreLevelSum = coreLevelSum + memberLevel
				end
			else
				if memberLevel < 11 then
					supportLevelSum = 0
				else
					supportLevelSum = supportLevelSum + memberLevel
				end
			end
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
			-- A declined gather's retry time is the team's, like the kill time (X.GiveUpDeclined).
			if (member.tormentor_retry_at or 0) > (bot.tormentor_retry_at or 0) then
				bot.tormentor_retry_at = member.tormentor_retry_at
				bot.tormentor_retry_len = member.tormentor_retry_len
			end
			if not member:IsBot() and not hasHumanAlly then
				hasHumanAlly = true
			end
		end
	end
	-- No call starts before the team's retry time, so a clock that started before it is stale: a bot dead for the whole
	-- retry never ran the cooldown branch below (dead bots skip GetDesire), and its old clock would time out at once
	-- in the next call.
	if tormentorStartTime > 0 and tormentorStartTime < (bot.tormentor_retry_at or 0) then
		tormentorStartTime = 0
		canDoTormentor = false
	end
	-- After a give-up (timeout: this bot; declined: the team), no call and no scout until the retry. Checked before the
	-- scout below, which would otherwise walk the caller back at once.
	-- The whole attempt ends here for every bot, not only the caller (each bot's clock is its own script's): game 110,
	-- four bots timed out 136-216s after Dark Willow's team give-up on the clock of the declined call.
	local calledOff = X.CalledOff()
	if calledOff or DotaTime() < math.max(tormentorCooldownUntil, bot.tormentor_retry_at or 0) then
		bot.tormentor_state = false
		bot.tormentor_team_healthy = false
		tormentorStartTime = 0
		canDoTormentor = false
		X.RestartAcks()
		return BOT_MODE_DESIRE_NONE, calledOff and "human-off" or "tormentor_cooldown"
	end
	if
		#alliesNearTormentor <= 1
		and humansNearTormentor == 0
		and DotaTime() > (Fu.IsModeTurbo() and 25 * 60 or 40 * 60)
	then
		return BOT_MODE_DESIRE_NONE, "late_no_allies"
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
		X.RestartAcks()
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
			X.RestartAcks()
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
			X.RestartAcks()
			return BOT_MODE_DESIRE_NONE, "lane_threatened"
		end
	end
	-- Not while our smoke is on the bot, and not in a dead-enemy push window (game 101: Dark Willow smoked for a push
	-- at t=1995, then waited at the Tormentor and missed the push window at t=2038). TormentorRules.StayWhy.
	do
		local killWindow = X.KillWindow.Tick()
		local why = X.Rules.StayWhy(
			bot:HasModifier("modifier_smoke_of_deceit"),
			killWindow.fresh,
			killWindow.buyback,
			Fu.GetNumOfAliveHeroes(false),
			Fu.GetNumOfAliveHeroes(true),
			alliesAttackingTormentor
		)
		if why ~= nil then
			X.HoldCall(why, killWindow.fresh)
			return BOT_MODE_DESIRE_NONE, why
		end
	end
	-- Not while four or more of us push an enemy building (maintainer 2027-01-01 on #518; headless 347 t=2025: the call
	-- took all four pushers from under the T2 and Echo Slam caught three of them as they came back): the whole team's
	-- call waits, before the scout and the take, until the push ends or breaks (Spread.TormentorSkip). A wait, not a
	-- decline: the acks start again after it. [SHy-TORMENTOR] skip why=push-group / skip-end.
	X.Spread = X.Spread or require(GetScriptDirectory() .. "/lib/systems/spread")
	if
		X.Spread.TormentorSkip(
			bot,
			bot.tormentor_state == true or X.Rules.SpawnUp(DotaTime(), Fu.IsModeTurbo(), bot.tormentor_kill_time)
		)
	then
		X.RestartAcks()
		return BOT_MODE_DESIRE_NONE, "push_group"
	end
	coreLevelSum = coreLevelSum / 3
	supportLevelSum = supportLevelSum / 2
	if supportLevelSum < 11 then
		return BOT_MODE_DESIRE_NONE, "supp_lvl_low", coreLevelSum, supportLevelSum
	end
	local isGoodRightClickDamage = X.IsGoodRighClickDamage()
	if DotaTime() >= firstSpawnMinutes * 60 and DotaTime() - bot.tormentor_kill_time >= respawnMinutes * 60 then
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
				-- Why the scout does not go, for the not-ready line (scout=): hit by a hero in the last 15s, or another
				-- bot is the scout (scout=not-closest(<hero>)).
				bot._tormentorScoutBy = nil
				if closestBot ~= nil and bot == closestBot and bot.tormentor_state == false then
					if not bot:WasRecentlyDamagedByAnyHero(15) then
						bot._tormentorScout = "go"
						return BOT_MODE_DESIRE_VERYHIGH, "scout_go"
					end
					bot._tormentorScout = "hit"
				else
					bot._tormentorScout = closestBot == nil and "none" or "not-closest"
					bot._tormentorScoutBy = closestBot
				end
			else
				-- gates: levels or right-click damage; far: this bot is near the enemy Ancient or 9200+ from the Tormentor.
				bot._tormentorScout = (coreLevelSum >= 13 and supportLevelSum >= 11 and isGoodRightClickDamage)
						and "far"
					or "gates"
				bot._tormentorScoutBy = nil
			end
		else
			bot.tormentor_state = true
		end
	else
		bot.tormentor_state = false
	end
	if bot.tormentor_state == true and tormentorStartTime == 0 then
		tormentorStartTime = DotaTime()
	end
	-- The timeout counts only while this bot's call is on (game 110: a stale clock from a declined call fired 136-216s
	-- later with the Tormentor never in view). TormentorRules.TimeoutGiveUp.
	if
		bot.tormentor_state == true
		and tormentorStartTime > 0
		and DotaTime() - tormentorStartTime > X.Rules.TIMEOUT_SECONDS
	then
		local tormentor = nil
		local neutralCreeps = bot:GetNearbyNeutralCreeps(1600)
		for _, creep in pairs(neutralCreeps) do
			if Fu.IsValid(creep) and Fu.IsTormentor(creep) then
				tormentor = creep
				break
			end
		end
		local tormentorHp = tormentor ~= nil and Fu.GetHP(tormentor) or nil
		local giveUp, writeKillTime =
			X.Rules.TimeoutGiveUp(bot.tormentor_state == true, tormentorStartTime, DotaTime(), tormentorHp)
		if giveUp then
			if writeKillTime then
				bot.tormentor_kill_time = DotaTime()
			end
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
					"[SHy-TORMENTOR] t=%.0f %s give-up why=timeout tormentorHp=%.2f retry-after=90s killTime=%s",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					tormentorHp or -1,
					writeKillTime and "written" or "kept"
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
			-- A wait, not a decline: the acks start again once the team is healthy.
			X.RestartAcks()
			return BOT_MODE_DESIRE_NONE, "team_not_healthy"
		end
		-- The bot is ready to go. Five seconds after the call, fewer than three allies (or no core) are at the spot or
		-- on the way: give up now instead of waiting out the timeout (game 101, TormentorRules.GatherShort). A human's
		-- call is kept.
		do
			local acks = X.ReadAcks()
			local humanCalled = humansNearTormentor >= 1 or (hasHumanAlly and X.DidHumanPingedOrAtLocation())
			local short = X.Rules.GatherShort(acks.callAge, acks.avail, acks.availCores, humanCalled)
			local giveUp
			giveUp, bot._tormentorShortSince = X.Rules.DeclinedGiveUp(short, bot._tormentorShortSince, DotaTime())
			if giveUp then
				X.GiveUpDeclined(acks)
				return BOT_MODE_DESIRE_NONE, "tormentor_declined"
			end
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
		return desire - #nearbyEnemies * BOT_MODE_DESIRE_VERYHIGH / 5, "do_tormentor"
	end
	if bot.tormentor_state == false then
		bot.tormentor_team_healthy = false
	end
	canDoTormentor = false
	-- Not ready (levels, damage, the first-kill bar, no human ping): the team waits, so no ally is read as declined.
	X.RestartAcks()
	-- The levels and the damage read go to the not-ready line (GetDesire).
	return BOT_MODE_DESIRE_NONE,
		"state_false_or_conditions_unmet",
		coreLevelSum,
		supportLevelSum,
		isGoodRightClickDamage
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
	-- Acks (X.ReadAcks): the four-with-two-cores bar drops to the allies who are coming (a core busy elsewhere used to
	-- hold the whole group).
	local acks = X.ReadAcks()
	local avail, availCores, declined = acks.avail, acks.availCores, acks.declined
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
-- Acks: who the gather waits for. An ally counts when at the spot, in this mode (bots), or in the first
-- TormentorRules.ACK_SECONDS of the call; one that stayed in another mode after that declined. The mode is
-- BOT_MODE_ASSEMBLE_WITH_HUMANS (15, docs/BOT_API_RUNTIME.md; the logs name it assemble_with_humans):
-- Fu.IsDoingTormentor tests SIDE_SHOP / WATCHER and never matched, so a bot walking here from far read as declined
-- (game 101 t=2020: Dark Willow listed Earth Spirit as declined while Earth Spirit ran this mode).
-- The call clock starts on the first read while the call is on (X.RestartAcks starts it again).
function X.ReadAcks()
	local now = DotaTime()
	if bot.tormentor_state then
		bot._tormentorCallAt = bot._tormentorCallAt or now
	else
		bot._tormentorCallAt = nil
	end
	local callAge = now - (bot._tormentorCallAt or now)
	local avail, availCores, here = 0, 0, 0
	local declined = {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() then
			local isHere = GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 1600
				or GetUnitToLocationDistance(member, tormentorLocation) <= 900
			local coming = member:IsBot() and member:GetActiveMode() == BOT_MODE_ASSEMBLE_WITH_HUMANS
			if isHere then
				here = here + 1
			end
			if isHere or member == bot or coming or callAge < X.Rules.ACK_SECONDS then
				avail = avail + 1
				if Fu.IsCore(member) then
					availCores = availCores + 1
				end
			else
				declined[#declined + 1] = (string.gsub(member:GetUnitName(), "npc_dota_hero_", ""))
			end
		end
	end
	return { callAge = callAge, avail = avail, availCores = availCores, here = here, declined = declined }
end
-- A stay gate held the bot away: its ack clock starts again when the gate lifts, so the allies who were held too are
-- not read as declined.
function X.RestartAcks()
	bot._tormentorCallAt = nil
	bot._tormentorShortSince = nil
end
-- Log: [SHy-TORMENTOR] stay why=smoke|push-window dead= (every 10s per bot while a call is on).
function X.HoldCall(why, dead)
	X.RestartAcks()
	if bot.tormentor_state == true and DotaTime() >= (bot._tormentorStayLogAt or -999) then
		bot._tormentorStayLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s stay why=%s dead=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				dead or 0
			)
		)
	end
end
-- The gather is short of allies (TormentorRules.GatherShort): give up for the whole team and retry after
-- TormentorRules.RetrySeconds (90s, doubled when the last declined gather was just before). Unlike the timeout, the
-- kill time is left alone: the Tormentor was not killed, so the next call keeps the first-kill bar.
-- Log: [SHy-TORMENTOR] give-up why=declined.
function X.GiveUpDeclined(acks)
	local now = DotaTime()
	local lastLen = bot.tormentor_retry_len
	local lastAt = bot.tormentor_retry_at ~= nil and lastLen ~= nil and bot.tormentor_retry_at - lastLen or nil
	local retry = X.Rules.RetrySeconds(lastAt, lastLen, now)
	bot.tormentor_state = false
	bot.tormentor_team_healthy = false
	bot.tormentor_retry_at = now + retry
	bot.tormentor_retry_len = retry
	-- The give-up is the team's: clear every ally's call now, a dead one's too (its stale state would start the call
	-- again once the retry is over). Each bot's own clock is cleared in GetDesireHelper: in the cooldown branch, or
	-- after the retry when the clock started before it (a bot that was dead throughout).
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot then
			member.tormentor_state = false
			member.tormentor_team_healthy = false
			if (member.tormentor_retry_at or 0) < bot.tormentor_retry_at then
				member.tormentor_retry_at = bot.tormentor_retry_at
				member.tormentor_retry_len = retry
			end
		end
	end
	tormentorCooldownUntil = bot.tormentor_retry_at
	tormentorStartTime = 0
	canDoTormentor = false
	X.RestartAcks()
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s give-up why=declined here=%d avail=%d cores=%d age=%.0f declined=%s retry-after=%ds",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			acks.here,
			acks.avail,
			acks.availCores,
			acks.callAge,
			#acks.declined > 0 and table.concat(acks.declined, ",") or "-",
			retry
		)
	)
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
function X.IsGoodRighClickDamage()
	if bot.tormentor_kill_time > 0 then
		return true
	end
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:CanBeSeen() and Fu.IsCore(member) and not Fu.DoesUnitHaveTemporaryBuff(member) then
			local position = Fu.GetPosition(member)
			local rightClickDamage = member:GetAttackDamage() * member:GetAttackSpeed()
			if position == 1 then
				rightClickDamage = rightClickDamage * 0.50
			elseif position == 2 then
				rightClickDamage = rightClickDamage * 0.25
			elseif position == 3 then
				rightClickDamage = rightClickDamage * 0.25
			end
			local playerId = member:GetPlayerID()
			if bestRightClickDamage[playerId] == nil then
				bestRightClickDamage[playerId] = 0
			end
			if bestRightClickDamage[playerId] < rightClickDamage then
				bestRightClickDamage[playerId] = rightClickDamage
			end
		end
	end
	local totalDamage = 0
	for _, damage in pairs(bestRightClickDamage) do
		totalDamage = totalDamage + damage
	end
	if
		not Fu.IsDoingTormentor(bot)
		and Fu.GetFirstBotInTeam() == bot
		and bot.tormentor_state == true
		and DotaTime() - lastThresholdChatTime < 30
		and totalDamage >= 500.0
	then
		ChatRules.SayDecision(bot, Localization.Get("say_tormentor_ready"), "tormentor_threshold")
		lastThresholdChatTime = DotaTime()
	end
	return totalDamage >= 500.0
end
local humanPinged = false
X.HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
-- A human's X-ping beside the Tormentor (or our waiting spot) called it off for the whole team (#222; maintainer,
-- 2026-12-25: "same x-ping rule" as Roshan's): no gather, no take, no scout. A "go" ping from before it is forgotten, so
-- the team waits for a new one when it is over. Shows as [SHy-PING] tormentor-off and [SHy-TORMENTOR] not-ready
-- why=human-off.
function X.CalledOff()
	if not X.HumanOrders.TormentorCalledOff() then
		return false
	end
	humanPinged = false
	return true
end
function X.DidHumanPingedOrAtLocation()
	local humanPlayer, ping = Fu.GetHumanPing()
	if bot.tormentor_state == true and humanPlayer and ping and not humanPinged then
		-- A normal ping there or one clicked on it; an X-ping beside it is no "go", nor a ping whose order was refused as
		-- too weak (#576, Orders.CallsTormentor).
		if GameTime() < ping.time + 15 and X.HumanOrders.CallsTormentor(ping, bot) then
			humanPinged = true
		end
	end
	if bot.tormentor_state == false then
		humanPinged = false
	elseif bot.tormentor_state == true and humanPinged then
		return true
	end
	return false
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
-- A human's Tormentor order (#222, bots/lib/systems/human_orders.lua) goes before this mode's own call for the bots on
-- it.
do
	local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local safe = SafeCall or function(fn)
		return fn
	end
	local getDesire, think = GetDesire, Think
	GetDesire = safe(function()
		return HumanOrders.TormentorDesire(bot) or getDesire()
	end, 0, "TORMENTOR_ORDER_GetDesire")
	Think = safe(function()
		if not HumanOrders.TormentorThink(bot) then
			think()
		end
	end, nil, "TORMENTOR_ORDER_Think")
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("assemble_with_humans.GetDesire", GetDesire)
	Think = Perf.Wrap("assemble_with_humans.Think", Think)
end
