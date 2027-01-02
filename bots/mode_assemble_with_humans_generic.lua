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
X.StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
X.HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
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
-- The TP hold's log throttle and the TP channel watch's stamp (#495, game 244).
X.TormentorTp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
-- Team levels of this frame for TakeRules.LevelAverages (reused buffers, filled in GetDesireHelper's member loop).
X.levels, X.levelIsCore, X.levelCount = {}, {}, 0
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
	X.TrackTake()
	X.TrackClock(reason)
	X.TrackAssumed()
	X.LogLate(reason)
	-- The answer the engine gets, for the push hold of a committed call (TormentorTp.PushHold, #495 item 22).
	bot._tormentorDesireNow = RemapValClamped(Fu.GetHP(bot), 0, 0.8, 0, desire)
	bot._tormentorDesireAt = DotaTime()
	return bot._tormentorDesireNow
end
function GetDesireHelper()
	-- The scout's why for the not-ready line is this frame's (set in the scout block below; "-" when it was not reached).
	bot._tormentorScout, bot._tormentorScoutBy = nil, nil
	-- The call's go mark (X.ReadAcks) ends with the call: farm's hold follows it (TakeRules.FarmHoldOn).
	if bot.tormentor_state ~= true then
		bot._tormentorCallOn = nil
	end
	X.AimCorner()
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
				if Fu.IsTormentor(member:GetAttackTarget()) and Fu.IsAttacking(member) then
					alliesAttackingTormentor = alliesAttackingTormentor + 1
					-- Who hit it in this take, for a failed one (X.FailedTake): on the hero, so a teammate sees it
					-- once this one is dead.
					member._tormentorHitAt = DotaTime()
				end
				-- Under TakeRules.FAILED_HP while it hit it (X.FailedTake reads the low point, not the HP when they stop).
				if
					member._tormentorHitAt ~= nil
					and DotaTime() - member._tormentorHitAt <= X.TakeRules.TAKEN_WINDOW
					and Fu.GetHP(member) < X.TakeRules.FAILED_HP
				then
					member._tormentorLowAt = DotaTime()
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
	-- For the late-gate line's label (X.LogLate, TakeRules.LateGateLabel).
	X.humansNear = humansNearTormentor
	-- The team's hits on it, for the take (X.TrackTake, TakeRules.TakeOutcome).
	if alliesAttackingTormentor >= 1 then
		X.hitSince, X.hitAt = X.hitSince or DotaTime(), DotaTime()
	end
	-- No call starts before the team's retry time, so a clock that started before it is stale: a bot dead for the whole
	-- retry never ran the cooldown branch below (dead bots skip GetDesire), and its old clock would time out at once
	-- in the next call.
	if tormentorStartTime > 0 and tormentorStartTime < (bot.tormentor_retry_at or 0) then
		tormentorStartTime = 0
		canDoTormentor = false
	end
	-- After a give-up (declined, or a timeout with no ally hitting the Tormentor: the team; any other timeout: this
	-- bot), no call and no scout until the retry. Checked before the scout below, which would otherwise walk the caller
	-- back at once.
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
	-- Defend first (maintainer, 2026-12-24: "yes defending is more important than tormentor"): a late call waits while
	-- all our tier-2 towers are down and all five enemies are alive (TakeRules.DefendFirstWhy, game 244 t=2566-2576). A
	-- wait like base_threatened: a running call is held, no new call starts. Before the late gate, so the line shows
	-- this reason when both would stop the call.
	if X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo()) then
		local enemiesAlive = Fu.GetNumOfAliveHeroes(true)
		-- The towers are read only when the enemy count could hold the call.
		local t2Alive = enemiesAlive >= X.TakeRules.DEFEND_FIRST_ENEMIES and X.OurT2Alive() or nil
		local why = X.TakeRules.DefendFirstWhy(true, t2Alive, enemiesAlive)
		if why ~= nil then
			X.LogDefendFirst(t2Alive, enemiesAlive)
			X.RestartAcks()
			return BOT_MODE_DESIRE_NONE, why
		end
	end
	if
		X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo())
		and X.TakeRules.LateGateWhy(true, bot.tormentor_state == true, humansNearTormentor, X.HealthyAlliesNear())
	then
		-- After 40:00 (25:00 Turbo) a new call needs 3 healthy allies within 4000 of the Tormentor; a running call
		-- (state on, any bot of the team) goes on (#495, TakeRules.LateGateWhy).
		X.LogBusy("late-gate")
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
		-- A stay like the others (#495 Q32, maintainer 2026-12-29): the short count and the away clock start again
		-- (X.RestartAcks), so the allies get the usual seconds to come back once it lifts. Headless 315 t=2223-2241: this
		-- wait held the call 18 s and the give-up fired the moment it lifted, on the short count from before it. Log, every
		-- 10 s per bot while a call is on: [SHy-TORMENTOR] stay why=near-enemy-ancient|roshan restart=yes
		if bot.tormentor_state == true and DotaTime() >= (bot._tormentorStayLogAt or -999) then
			bot._tormentorStayLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s stay why=%s restart=yes",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					Fu.IsDoingRoshan(bot) and "roshan" or "near-enemy-ancient"
				)
			)
		end
		X.RestartAcks()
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
	coreLevelSum = coreLevelSum / 3
	supportLevelSum = supportLevelSum / 2
	if supportLevelSum < 11 then
		return BOT_MODE_DESIRE_NONE, "supp_lvl_low", coreLevelSum, supportLevelSum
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
			-- A sighting turned the call on (X.IsTormentorAlive: a bot within 350 sees it), not a guess or an ally's
			-- state: [SHy-TORMENTOR] seen-alive dist= by= byDist= (game 301 t=2329: Primal Beast's look started Dire's
			-- call with no line). The first bot to think after the look prints it: dist= is its own distance, by= and
			-- byDist= the looker's (game 307 t=1921: Sniper printed it from 13764 for Wisp's look at 261).
			if bot.tormentor_state ~= true then
				local seenBy = X.seenBy
				local seenByOk = seenBy ~= nil and not seenBy:IsNull()
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s seen-alive dist=%.0f by=%s byDist=%.0f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						GetUnitToLocationDistance(bot, tormentorLocation),
						seenByOk and (string.gsub(seenBy:GetUnitName(), "npc_dota_hero_", "")) or "-",
						seenByOk and GetUnitToLocationDistance(seenBy, tormentorLocation) or -1
					)
				)
			end
			bot.tormentor_state = true
		end
	else
		bot.tormentor_state = false
	end
	if bot.tormentor_state == true and tormentorStartTime == 0 then
		tormentorStartTime = DotaTime()
	end
	-- The timeout counts only while this bot's call is on (game 110: a stale clock from a declined call fired 136-216s
	-- later with the Tormentor never in view). TormentorRules.TimeoutGiveUp. Its seconds count from this bot's arrival at
	-- the gather, not from the call (X.ClockStart, TakeRules.TimeoutStart; game 242).
	if
		bot.tormentor_state == true
		and tormentorStartTime > 0
		and DotaTime() - X.ClockStart() > X.Rules.TIMEOUT_SECONDS
		and not X.TakeRules.TakeRuns(X.hitSince, X.hitAt, DotaTime())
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
		-- A sighting for the team's assumed-end line (X.TrackAssumed): game 295 t=3135, Techies' timeout read found it
		-- alive (tormentorHp=1.00) and the assumer's line still said why=empty.
		if tormentor ~= nil then
			bot.tormentor_seen_at = DotaTime()
		end
		local giveUp, writeKillTime =
			X.Rules.TimeoutGiveUp(bot.tormentor_state == true, X.ClockStart(), DotaTime(), tormentorHp)
		if giveUp then
			if writeKillTime then
				bot.tormentor_kill_time = DotaTime()
			end
			-- Read before the clock is cleared below: clock= arrived|walk|cap (TakeRules.TimeoutStart), callSecs since
			-- this bot's call start, held= seconds behind a hold gate, eta= its walk time read at the call.
			local clock = X.clock.key == tormentorStartTime and X.clock or {}
			local callSecs = DotaTime() - tormentorStartTime
			bot.tormentor_state = false
			bot.tormentor_team_healthy = false
			tormentorStartTime = 0
			canDoTormentor = false
			-- Nothing set this cooldown, so the check above never fired and a failed attempt could restart at
			-- once. Wait 90s before the next try.
			tormentorCooldownUntil = DotaTime() + 90
			-- team=yes: the call is over for everyone (TakeRules.TimeoutForTeam, game 251).
			local forTeam = X.TakeRules.TimeoutForTeam(alliesAttackingTormentor)
			if forTeam then
				X.EndTeamCall(tormentorCooldownUntil, nil)
			end
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s give-up why=timeout team=%s tormentorHp=%.2f retry-after=90s killTime=%s clock=%s callSecs=%.0f atSpotSecs=%.0f held=%.0f eta=%.0f dist=%.0f wentSecs=%.0f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					forTeam and "yes" or "no",
					tormentorHp or -1,
					writeKillTime and "written" or "kept",
					tostring(clock.why or "call"),
					callSecs,
					clock.arrivedAt ~= nil and DotaTime() - clock.arrivedAt or -1,
					clock.held or 0,
					clock.eta or -1,
					GetUnitToLocationDistance(bot, tormentorLocation),
					clock.wentAt ~= nil and DotaTime() - clock.wentAt or -1
				)
			)
			return BOT_MODE_DESIRE_NONE, "tormentor_timeout"
		end
	end
	if bot.tormentor_state == false then
		tormentorStartTime = 0
	end
	local teamReady = bot.tormentor_state == true
		and isGoodRightClickDamage
		and coreLevelSum >= 13
		and supportLevelSum >= 11
	local humanGo = teamReady and (not hasHumanAlly or X.DidHumanPingedOrAtLocation())
	local enoughAlive = teamReady
		and (
			bot.tormentor_kill_time == 0 and aliveAllyCount >= 5
			or bot.tormentor_kill_time == 0 and aliveAllyCount >= 4 and coresNearTormentor >= 3 and supportsNearTormentor >= 1
			or bot.tormentor_kill_time > 0 and aliveAllyCount >= 3 and Fu.GetAliveAllyCoreCount() >= 2
			or alliesAttackingTormentor >= 2 and coresNearTormentor >= 2
		)
	if enoughAlive and hasHumanAlly then
		X.AskHuman(humanGo, aliveAllyCount)
	end
	if humanGo and enoughAlive then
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
			local humanCalled = humansNearTormentor >= 1 or (hasHumanAlly and X.DidHumanPingedOrAtLocation())
			-- Before the acks start (the call's first frame, or again after a hold restarted them), the call waits
			-- while busy allies leave it short of MIN_ALLIES free ones (TakeRules.StartWaitWhy, #495 game 243): the
			-- bots don't set off, TP and come back. Read before X.ReadAcks, which starts the acks.
			if bot._tormentorCallAt == nil then
				X.HealthyAlliesNear()
				if X.TakeRules.StartWaitWhy(false, humanCalled, X.freeCount, X.busyCount) ~= nil then
					X.LogBusy("start")
					X.RestartAcks()
					return BOT_MODE_DESIRE_NONE, "busy_allies"
				end
			end
			local acks = X.ReadAcks()
			-- The first frame the call is committed (TpHoldWhy says go): the strength push holds (TormentorTp.CommitBy).
			if
				bot._tormentorCommitCall ~= tormentorStartTime
				and X.TakeRules.TpHoldWhy(acks.callAge, acks.answered, acks.committed) == nil
			then
				bot._tormentorCommitCall = tormentorStartTime
				X.TormentorTp.Commit(bot, DotaTime())
			end
			local short = X.Rules.GatherShort(acks.callAge, acks.avail, acks.availCores, humanCalled)
			local giveUp
			giveUp, bot._tormentorShortSince = X.Rules.DeclinedGiveUp(short, bot._tormentorShortSince, DotaTime())
			if giveUp then
				return BOT_MODE_DESIRE_NONE, X.GiveUpDeclined(acks)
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
		X.LogCallOk(#alliesNearTormentor, humansNearTormentor)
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
	-- A take that has begun goes on while two of ours are left there (its HP never reads low, TakeRules).
	local taking = X.TakeRules.TakeRuns(X.hitSince, X.hitAt, DotaTime())
		and #Fu.GetAlliesNearLoc(tormentorLocation, 900) >= 2
	-- X.early: it is not in this corner yet, so everybody waits, the scout too (no call on yet): game 286 t=2062-2083,
	-- Wisp scouted the next corner 38 s before the Tormentor moved there and went back and forth between approach and
	-- hold-unseen at its empty spot. It walks up to look once the corner has changed.
	local waiting = not taking
		and (X.early or bot.tormentor_state == true and not X.IsEnoughAllies(tormentorWaitingLocation, 1600))
	local distance = GetUnitToLocationDistance(bot, tormentorLocation)
	-- Lane creeps only while waiting, and only inside the gather ring (TakeRules.WaitCreepOk, #495 game 276: Sniper
	-- likely hit the top wave from the ring's edge, and the start rule flipped with him).
	if
		waiting
		and distance > 800
		and distance < 1800
		and X.TakeRules.WaitCreepOk(waiting, GetUnitToLocationDistance(bot, tormentorWaitingLocation))
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(Min(1600, bot:GetAttackRange() + 300), true)
		if Fu.IsValid(laneCreeps[1]) and Fu.CanBeAttacked(laneCreeps[1]) then
			X.LogOrder("wait-creep", distance)
			bot:Action_AttackUnit(laneCreeps[1], false)
			return
		end
	end
	if waiting then
		if not X.early and X.GetClosestBot() == bot and DotaTime() > lastScoutCheckTime + 15.0 then
			if distance <= 350 then
				local neutralCreeps = bot:GetNearbyNeutralCreeps(900)
				for i = #neutralCreeps, 1, -1 do
					if Fu.IsValid(neutralCreeps[i]) and string.find(neutralCreeps[i]:GetUnitName(), "miniboss") then
						lastScoutCheckTime = DotaTime()
						isTormentorSeen = true
					end
				end
				if not isTormentorSeen and X.settled then
					bot.tormentor_kill_time = DotaTime()
					bot.tormentor_state = false
					isTormentorSeen = false
				end
			end
			X.LogOrder("scout", distance)
			bot:Action_MoveToLocation(tormentorLocation)
			return
		end
		-- Far from the Tormentor gather spot: TP or Twin Gate when clearly faster, once the allies answered and committed
		-- (X.TravelGo; a channel already running goes on).
		if GetUnitToLocationDistance(bot, tormentorWaitingLocation) > 3000 and X.TravelGo(tormentorWaitingLocation) then
			X.LogOrder("travel", distance)
			return
		end
		X.LogOrder("wait", distance)
		if DotaTime() >= nextWaitMoveTime then
			bot:Action_MoveToLocation(tormentorWaitingLocation + RandomVector(300))
			nextWaitMoveTime = DotaTime() + RandomFloat(0.05, 0.2)
			return
		end
	else
		-- The go side, in the gather's ring: the bot counts toward renewing the committed call's hold (#495 Q50,
		-- TormentorTp.RenewGo; the team count runs at most once a second per bot).
		if distance <= 900 or GetUnitToLocationDistance(bot, tormentorWaitingLocation) <= 1600 then
			X.TormentorTp.RenewGo(bot, DotaTime())
		end
		if distance > bot:GetAttackRange() + 50 then
			if distance > 3000 and X.TravelGo(tormentorLocation) then
				X.LogOrder("travel", distance)
				return
			end
			X.LogOrder("go", distance)
			bot:Action_MoveToLocation(tormentorLocation)
			return
		else
			local seen = false
			local neutralCreeps = bot:GetNearbyNeutralCreeps(900)
			for _, creep in pairs(neutralCreeps) do
				if Fu.IsValid(creep) and string.find(creep:GetUnitName(), "miniboss") then
					seen = true
					tormentorUnit = creep
					if GetUnitToUnitDistance(bot, creep) > bot:GetAttackRange() + 50 then
						X.LogOrder("close-in", distance)
						bot:Action_MoveDirectly(tormentorLocation)
						return
					else
						if taking or X.IsEnoughAllies(tormentorLocation, 900) then
							X.LogOrder("attack", distance)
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
			-- No Tormentor in sight at attack range: walk on to the spot (TakeRules.ApproachUnseen); this branch gave no
			-- order before, so a ranged bot stood ~650 from a spot it could not see.
			if X.TakeRules.ApproachUnseen(seen, distance) then
				X.LogOrder("approach", distance)
				bot:Action_MoveToLocation(tormentorLocation)
				return
			end
			X.LogOrder(seen and "hold" or "hold-unseen", distance)
			-- A hold gave no order, and the item think walks a bot idle for 5 s to its lane front (HandleIdleBotState in
			-- global_overrides.lua): game 286, Wisp was walked ~350 out every 9 s and came back (order=approach /
			-- hold-unseen, t=2062-2083). A short step inside the spot keeps it there (TakeRules.HOLD_STEP).
			if DotaTime() >= nextWaitMoveTime then
				bot:Action_MoveToLocation(tormentorLocation + RandomVector(X.TakeRules.HOLD_STEP))
				nextWaitMoveTime = DotaTime() + RandomFloat(X.TakeRules.HOLD_MOVE_GAP, 2 * X.TakeRules.HOLD_MOVE_GAP)
			end
		end
	end
end
-- [SHy-TORMENTOR] order=<branch> flips= dist= waitDist= here=<n>/<avail> cores= supps= seen= visible= early= target=
-- (#495, game 276): which branch of Think gave the order, on a change or a flap, at most every
-- TakeRules.ORDER_LOG_GAP seconds per bot (TakeRules.OrderLogDue), also across a change of call (TakeRules.OrderCallKey:
-- the call's start, not the ack clock, which a stay gate restarts: game 287 t=3039-3042, Sniper printed order=wait 14
-- times in 4 s). here/avail/cores/supps: the gather count of the
-- waiting spot (X.IsEnoughAllies); seen: a Tormentor handle in sight; visible: its spot in our vision; target: the
-- bot's attack target (another system's attack order shows here). The first approach of a call also prints
-- `[SHy-TORMENTOR] approach why=unseen dist=` once.
function X.LogOrder(order, distance)
	local now = DotaTime()
	local call = X.TakeRules.OrderCallKey(tormentorStartTime, bot.tormentor_kill_time)
	if X.orderCall ~= call then
		X.orderCall, X.orderLogged, X.orderLast, X.orderFlips = call, nil, nil, 0
		X.approachLogged = false
	end
	if order ~= X.orderLast then
		X.orderFlips = (X.orderFlips or 0) + 1
		X.orderLast = order
	end
	if order == "approach" and not X.approachLogged then
		X.approachLogged = true
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s approach why=unseen dist=%.0f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				distance
			)
		)
	end
	if not X.TakeRules.OrderLogDue(X.orderLogged, order, X.orderFlips, X.orderLogAt, now) then
		return
	end
	local name = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
	local target = bot:GetAttackTarget()
	local targetName = "-"
	if target ~= nil and not target:IsNull() then
		targetName = (string.gsub(target:GetUnitName() or "?", "npc_dota_", ""))
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s order=%s flips=%d dist=%.0f waitDist=%.0f here=%d/%d cores=%d supps=%d seen=%s visible=%s early=%s target=%s",
			now,
			name,
			order,
			X.orderFlips or 0,
			distance,
			GetUnitToLocationDistance(bot, tormentorWaitingLocation),
			X.gatherHere or -1,
			X.gatherAvail or -1,
			X.gatherCores or -1,
			X.gatherSupps or -1,
			Fu.IsTormentor(tormentorUnit) and "yes" or "no",
			IsLocationVisible(tormentorLocation) and "yes" or "no",
			X.early and "yes" or "no",
			targetName
		)
	)
	X.orderLogged, X.orderLogAt, X.orderFlips = order, now, 0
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
							-- Who saw it, for the seen-alive line (game 307: Sniper's think, 13764 away, started the call
							-- that Wisp's look at 261 had seen).
							X.seenBy = member
							return true
						end
					end
					-- Not while it is on its way here (X.AimCorner). Log (a new read only: the kill time then holds the
					-- respawn wait, so this read does not run again): [SHy-TORMENTOR] seen-empty ... via=near, the scout's
					-- (or any bot's within 350) empty read; via=call is X.CheckEmpty's.
					if X.settled then
						-- Not right after our hits: that is a kill, and the taken line says so (game 294 t=2322).
						if
							(member.tormentor_kill_time or 0) < DotaTime() - 1
							and (X.hitAt == nil or DotaTime() - X.hitAt > X.TakeRules.TAKEN_WINDOW)
						then
							pcall(
								print,
								string.format(
									"[SHy-TORMENTOR] t=%.0f %s seen-empty dist=%.0f callSecs=%.0f atSpot=%d assumed=%s via=near",
									DotaTime(),
									(string.gsub(member:GetUnitName(), "npc_dota_hero_", "")),
									GetUnitToLocationDistance(member, tormentorLocation),
									tormentorStartTime > 0 and DotaTime() - tormentorStartTime or -1,
									#Fu.GetAlliesNearLoc(tormentorLocation, X.TakeRules.EMPTY_RADIUS),
									X.assumedAt ~= nil and "yes" or "no"
								)
							)
						end
						member.tormentor_kill_time = DotaTime()
					end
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
	local list = X.AckList
	local allComing = alliesInRange >= math.max(3, avail) and coresInRange >= needCores
	-- The gather count of the waiting spot, for the order line (X.LogOrder).
	if radius >= 1600 then
		X.gatherHere, X.gatherAvail, X.gatherCores, X.gatherSupps = alliesInRange, avail, coresInRange, supportsInRange
	end
	if
		radius >= 1600
		and (#declined > 0 or #acks.away > 0 or #acks.pulled > 0)
		and DotaTime() >= (bot._tormentorAckLogAt or -999)
	then
		bot._tormentorAckLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s gather here=%d/%d cores=%d/%d declined=%s away=%s pulled=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				alliesInRange,
				avail,
				coresInRange,
				needCores,
				list(declined),
				list(acks.away),
				list(acks.pulled)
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
	local enough = (
		bot.tormentor_kill_time == 0 and alliesInRange >= 5
		or bot.tormentor_kill_time == 0 and alliesInRange >= 4 and coresInRange >= 3 and supportsInRange >= 1
		or bot.tormentor_kill_time == 0 and waitedLong
		or bot.tormentor_kill_time > 0 and alliesInRange >= 3
		or allComing
	) and coresInRange >= needCores
	-- A group that met the start rule goes on while it is all still there (TakeRules.GoHolds, game 295 t=3123-3131):
	-- an ally who comes back to the call raised the "everyone coming" bar (here=4/4 to 4/5), and the four at the spot
	-- went back to waiting for him (Magnus flips=9) until the timeout. Log: [SHy-TORMENTOR] go-held here= avail=
	-- latched= (once per call per bot).
	local latch = bot._tormentorGo
	if enough then
		if radius >= 1600 and tormentorStartTime > 0 and (latch == nil or latch.call ~= tormentorStartTime) then
			bot._tormentorGo = { call = tormentorStartTime, here = alliesInRange, cores = coresInRange }
		end
		return true
	end
	if
		latch ~= nil
		and X.TakeRules.GoHolds(latch.call, tormentorStartTime, latch.here, latch.cores, alliesInRange, coresInRange)
	then
		if latch.logged ~= true then
			latch.logged = true
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s go-held here=%d avail=%d cores=%d latched=%d/%d radius=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					alliesInRange,
					avail,
					coresInRange,
					latch.here,
					latch.cores,
					radius
				)
			)
		end
		return true
	end
	return false
end
-- Acks: who the gather waits for. An ally counts when at the spot, in this mode (bots), or in the first
-- TormentorRules.ACK_SECONDS of the call; one that stayed in another mode after that declined. The mode is
-- BOT_MODE_ASSEMBLE_WITH_HUMANS (15, docs/BOT_API_RUNTIME.md; the logs name it assemble_with_humans):
-- Fu.IsDoingTormentor tests SIDE_SHOP / WATCHER and never matched, so a bot walking here from far read as declined
-- (game 101 t=2020: Dark Willow listed Earth Spirit as declined while Earth Spirit ran this mode).
-- The call clock starts on the first read while the call is on (X.RestartAcks starts it again).
-- Each ally's answer streak (TakeRules.AnswerStreak, per team slot) gives the committed count of the TP hold (#495, game
-- 244). The read is kept on the bot (_tormentorAckAt / _tormentorAnswered / _tormentorCommitted) for the TP-scroll rule
-- and the TP channel watch (bots/lib/systems/tormentor_tp.lua), so all three read one count.
function X.ReadAcks()
	local now = DotaTime()
	if bot.tormentor_state then
		if bot._tormentorCallAt == nil then
			bot._tormentorCallAt = now
			-- The call went (past its start wait). Not cleared by a stay (X.RestartAcks), only when the call ends
			-- (GetDesireHelper): farm's hold reads it (TakeRules.FarmHoldOn, game 314).
			bot._tormentorCallOn = bot._tormentorCallOn or now
			bot._tormentorAnswerSince, bot._tormentorAnswerSeen = {}, {}
		end
	else
		bot._tormentorCallAt = nil
	end
	local callAge = now - (bot._tormentorCallAt or now)
	local avail, availCores, here, answered, committed = 0, 0, 0, 0, 0
	local declined, away, pulled, pulledModes = {}, {}, {}, {}
	local since, seen = bot._tormentorAnswerSince or {}, bot._tormentorAnswerSeen or {}
	bot._tormentorAnswerSince, bot._tormentorAnswerSeen = since, seen
	-- Who went for this call, per team slot (TakeRules.WentAck, headless 314/315): kept for the call's go mark, so a stay
	-- (X.RestartAcks) keeps it; awayAt: when a slot that went was first read out of our mode since its last answer.
	local wentRead = bot._tormentorWent
	if wentRead == nil or wentRead.call ~= bot._tormentorCallOn then
		wentRead = { call = bot._tormentorCallOn, went = {}, awayAt = {} }
		bot._tormentorWent = wentRead
	end
	for i = 1, 5 do
		local member = GetTeamMember(i)
		local isAnswer = false
		-- A TP for this call (its own go mark, TormentorTp.Stamp).
		if member ~= nil and member._tormentorTpCall ~= nil and member._tormentorTpCall == member._tormentorCallOn then
			wentRead.went[i] = true
		end
		if member ~= nil and member:IsAlive() then
			local isHere = GetUnitToLocationDistance(member, tormentorWaitingLocation) <= 1600
				or GetUnitToLocationDistance(member, tormentorLocation) <= 900
			-- Or finishing its camp under farm's hold for the call (TakeRules.FinishComing).
			local coming = member:IsBot()
				and (
					member:GetActiveMode() == BOT_MODE_ASSEMBLE_WITH_HUMANS
					or X.TakeRules.FinishComing(member._tormentorFinishAt, now)
				)
			if isHere then
				here = here + 1
			end
			-- Answered (X.TpOk): at the spot or in this mode, whatever the call's age.
			isAnswer = isHere or coming or member == bot
			if isAnswer then
				answered = answered + 1
			end
			-- An ally that went for the call and left our mode: away (counts) or pulled (TakeRules.WentAck).
			local wentAck, wentLabel = nil, nil
			if not isAnswer and callAge >= X.Rules.ACK_SECONDS and wentRead.went[i] and member:IsBot() then
				wentRead.awayAt[i] = wentRead.awayAt[i] or now
				local mode = member:GetActiveMode()
				wentLabel = X.TakeRules.BusyNow(true, mode, member:GetActiveModeDesire())
				wentAck = X.TakeRules.WentAck(true, wentLabel, wentRead.awayAt[i], now)
				wentLabel = wentLabel or X.TakeRules.MODE_LABEL[mode] or ("mode" .. tostring(mode))
			end
			-- Clearing a wave at our tower (farm's wave claim): away, not declined (TakeRules.WaveClaimAway, PR #497
			-- question B).
			local claiming = not isAnswer
				and member:IsBot()
				and X.TakeRules.WaveClaimAway(member._waveClaimDesireAt, now)
			if isHere or member == bot or coming or callAge < X.Rules.ACK_SECONDS or wentAck == "away" or claiming then
				avail = avail + 1
				if Fu.IsCore(member) then
					availCores = availCores + 1
				end
				if wentAck == "away" then
					away[#away + 1] = string.gsub(member:GetUnitName(), "npc_dota_hero_", "") .. ":" .. wentLabel
				elseif claiming and callAge >= X.Rules.ACK_SECONDS then
					away[#away + 1] = string.gsub(member:GetUnitName(), "npc_dota_hero_", "") .. ":wave-claim"
				end
			elseif wentAck == "pulled" then
				pulled[#pulled + 1] = string.gsub(member:GetUnitName(), "npc_dota_hero_", "") .. ":" .. wentLabel
				pulledModes[#pulledModes + 1] = wentLabel
			else
				declined[#declined + 1] = (string.gsub(member:GetUnitName(), "npc_dota_hero_", ""))
			end
		end
		if isAnswer then
			wentRead.awayAt[i] = nil
		end
		since[i], seen[i] = X.TakeRules.AnswerStreak(since[i], seen[i], isAnswer, now)
		if isAnswer and X.TakeRules.IsCommitted(since[i], seen[i], bot._tormentorCallAt, now) then
			committed = committed + 1
			wentRead.went[i] = true
		end
	end
	bot._tormentorAckAt, bot._tormentorAnswered, bot._tormentorCommitted = now, answered, committed
	return {
		callAge = callAge,
		avail = avail,
		availCores = availCores,
		here = here,
		declined = declined,
		away = away,
		pulled = pulled,
		pulledModes = pulledModes,
		answered = answered,
		committed = committed,
	}
end
-- The mode's own TP / Twin Gate (ObjectiveTravel.Go in Think) waits like the TP-scroll rule: no TP before the acks
-- ran TormentorRules.ACK_SECONDS with MIN_ALLIES allies answered (TakeRules.TpHoldWhy, #495 game 243: Windrunner's
-- travel TP at t=2922, call age 0, while every other ally went back to a defend or a push). The scout's walk (no call
-- on) is held only in the late game (why=scout). Game 244: also not before 3 allies committed (why=commit,
-- TakeRules.TpHoldWhy). Log:
-- [SHy-TORMENTOR] tp-hold why= age= answered= committed= need= via=travel, each why every 10s per bot.
function X.TpOk()
	if bot.tormentor_state ~= true then
		-- The scout's look takes no TP in the late game (40:00, 25:00 Turbo): game 251 t=2863, Silencer's TP 6 s after
		-- `call-skip why=busy-allies canCome=2`; the late gate closed at t=2871 and he farmed there.
		if not X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo()) then
			return true
		end
		if X.TormentorTp.HoldLogDue(bot, "scout", DotaTime()) then
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s tp-hold why=scout via=travel",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
				)
			)
		end
		return false
	end
	local acks = X.ReadAcks()
	local why = X.TakeRules.TpHoldWhy(acks.callAge, acks.answered, acks.committed)
	if why == nil then
		return true
	end
	if X.TormentorTp.HoldLogDue(bot, why, DotaTime()) then
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s tp-hold why=%s age=%.0f answered=%d committed=%d need=%d via=travel",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				acks.callAge,
				acks.answered,
				acks.committed,
				X.Rules.MIN_ALLIES
			)
		)
	end
	return false
end
-- The mode's TP / Twin Gate toward loc (ObjectiveTravel.Go), once the allies answered and committed (X.TpOk; a channel
-- already running goes on). A TP cast on a call is stamped for the channel watch (TormentorTp.Stamp, #495 game 244),
-- the scout's walk (no call on) and a gate are not. Returns true when the bot travels (the caller does not walk).
function X.TravelGo(loc)
	if bot:IsChanneling() then
		return ObjectiveTravel.Go(bot, loc, "tormentor")
	end
	if not X.TpOk() then
		return false
	end
	-- Not to a corner the call leaves before the bot is there (TormentorTp.CornerHold, game 303); a walk goes on.
	local okBest, eta, travelHow = pcall(ObjectiveTravel.Best, bot, loc)
	if okBest and travelHow ~= "walk" and type(eta) == "number" then
		local left = X.TormentorTp.CornerHold(bot, DotaTime(), eta)
		if left ~= nil then
			if X.TormentorTp.HoldLogDue(bot, "corner", DotaTime()) then
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s tp-hold why=corner left=%.0f eta=%.0f via=travel",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						left,
						eta
					)
				)
			end
			return false
		end
	end
	local went, how = ObjectiveTravel.Go(bot, loc, "tormentor")
	if went and how == "tp" and bot.tormentor_state == true then
		X.TormentorTp.Stamp(bot)
	end
	return went
end
-- A stay gate held the bot away: its ack clock starts again when the gate lifts, so the allies who were held too are
-- not read as declined. The ack read kept for the TP-scroll rule and the TP watch goes too, and so does the away clock
-- of the allies that went (#495 Q32: their AWAY_GRACE counts again from the first read after the stay; who went is kept).
function X.RestartAcks()
	bot._tormentorCallAt = nil
	bot._tormentorShortSince = nil
	bot._tormentorAckAt = nil
	local wentRead = bot._tormentorWent
	if wentRead ~= nil and wentRead.awayAt ~= nil then
		for i = 1, 5 do
			wentRead.awayAt[i] = nil
		end
	end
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
-- The call is over for the whole team until retryAt (TakeRules.EndTeamCall).
function X.EndTeamCall(retryAt, retryLen)
	local members = { bot }
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot then
			members[#members + 1] = member
		end
	end
	X.TakeRules.EndTeamCall(members, retryAt, retryLen)
end
-- A list of names for a log line ("-" when empty).
function X.AckList(names)
	return #names > 0 and table.concat(names, ",") or "-"
end
-- The gather is short of allies (TormentorRules.GatherShort): give up for the whole team and retry after
-- TormentorRules.RetrySeconds (90s, doubled when the last declined gather was just before). Unlike the timeout, the
-- kill time is left alone: the Tormentor was not killed, so the next call keeps the first-kill bar. The reason is
-- why=pulled when an ally that went for the call was pulled away (TakeRules.WentAck / GiveUpWhy, headless 314: a base
-- defence after the TPs), why=declined otherwise. Returns the desire reason (tormentor_pulled / tormentor_declined).
-- Log: [SHy-TORMENTOR] give-up why=declined|pulled by= pulled= away= declined= (once: the call ends for the team).
function X.GiveUpDeclined(acks)
	local now = DotaTime()
	local lastLen = bot.tormentor_retry_len
	local lastAt = bot.tormentor_retry_at ~= nil and lastLen ~= nil and bot.tormentor_retry_at - lastLen or nil
	local retry = X.Rules.RetrySeconds(lastAt, lastLen, now)
	-- The give-up is the team's (TakeRules.EndTeamCall). Each bot's own clock is cleared in GetDesireHelper: in the
	-- cooldown branch, or after the retry when the clock started before it (a bot that was dead throughout).
	X.EndTeamCall(now + retry, retry)
	tormentorCooldownUntil = now + retry
	tormentorStartTime = 0
	canDoTormentor = false
	X.RestartAcks()
	local why, by = X.TakeRules.GiveUpWhy(acks.pulledModes)
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s give-up why=%s by=%s here=%d avail=%d cores=%d age=%.0f declined=%s pulled=%s away=%s retry-after=%ds",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			by or "-",
			acks.here,
			acks.avail,
			acks.availCores,
			acks.callAge,
			X.AckList(acks.declined),
			X.AckList(acks.pulled),
			X.AckList(acks.away),
			retry
		)
	)
	return why == "pulled" and "tormentor_pulled" or "tormentor_declined"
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
-- The team's table, shared by its five bots (TakeRules.TeamDamage, game 242: the views differed by bot).
local bestRightClickDamage = X.TakeRules.TeamDamage(GetTeam())
local lastThresholdChatTime = 0
-- The cores' readings (#495, game 216): taken at most once a second at the top of GetDesireHelper, before any of its
-- gates, so the number moves even while a gate (the late gate, a threatened lane) returns first; it used to be read
-- only when the mode got as far as the call check, so each bot's view held whatever reading it once got (game 216:
-- Puck 53, Techies 408, Bloodseeker 453 for the same team). A reading counts unless a damage or attack-speed buff is
-- on (TakeRules.DamageSkip); it used to skip a core with any timed modifier (Fu.DoesUnitHaveTemporaryBuff). Each core
-- keeps its best clean reading, the best any bot of the team read (one table per team, so the five bots agree). The
-- readings are stored raw (attack damage x attack speed) and weighted by damage rank when summed (X.DamageTotal,
-- TakeRules.RankedDamage; game 273: they were weighted by lobby position when read).
-- X.damageParts[playerId] = { name, pos, now, skip }: this bot's last reading, for the damage-parts line.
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
			local rightClickDamage = X.TakeRules.CoreDamage(member:GetAttackDamage(), member:GetAttackSpeed())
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
-- view: total= (the best readings weighted by damage rank, the number the bar reads), bar=, and per core
-- name:pN:now=:best= (raw readings, not weighted, since game 273), with skip=<buff> when this second's reading did not
-- count; rank=<name>:<weight>,... the cores high to low with the weight each one got.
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
	local total, ranked = X.DamageTotal()
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s damage-parts total=%.0f bar=%.0f killTime=%.0f parts=%s rank=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			total,
			X.TakeRules.DAMAGE_BAR,
			bot.tormentor_kill_time or 0,
			table.concat(parts, ","),
			X.TakeRules.RankText(ranked)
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
		-- It read "< 30" since the first version, so the line could only come in the first 30 s of a game: never.
		and DotaTime() - lastThresholdChatTime >= X.TakeRules.INVITE_SECONDS
		and totalDamage >= X.TakeRules.DAMAGE_BAR
	then
		ChatRules.SayDecision(bot, Localization.Get("say_tormentor_ready"), "tormentor_threshold")
		lastThresholdChatTime = DotaTime()
	end
	return totalDamage >= X.TakeRules.DAMAGE_BAR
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
	-- A yes is for one call. It used to hold for the rest of the game: nothing took it back.
	humanPinged = humanPinged
		and X.TakeRules.YesHolds(X.yesFor, X.yesAt, bot.tormentor_kill_time, bot.tormentor_retry_at)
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
	elseif bot.tormentor_state == true and (humanPinged or X.HumanCame()) then
		humanPinged, X.yesFor, X.yesAt = true, bot.tormentor_kill_time, DotaTime()
		return true
	end
	return false
end
-- The same answer while no call is on yet (X.AssumeUp): the check above reads only a running call's.
function X.HumanSaysGo()
	local state = bot.tormentor_state
	bot.tormentor_state = true
	local go = X.DidHumanPingedOrAtLocation()
	bot.tormentor_state = state
	return go
end
-- The human came to the Tormentor after a bot asked: a yes, like the ping (TakeRules.CameAfterInvite).
function X.HumanCame()
	local invite = X.TakeRules.invites[GetTeam()]
	if not X.TakeRules.CameAfterInvite(invite, DotaTime(), X.humansNear) then
		return false
	end
	invite.came = true
	return true
end
-- Only the human's word is missing (go false): one bot asks for it in team chat and pings the Tormentor
-- (TakeRules.InviteWhy). Logs [SHy-TORMENTOR] invite up=seen|assumed there=yes|no (a human stands there already) alive=
-- free= busy= at=, and once the human said yes: [SHy-TORMENTOR] human-go by=ping|came after=<seconds since the question>.
function X.AskHuman(go, aliveAllyCount)
	local now, team = DotaTime(), GetTeam()
	local invite = X.TakeRules.invites[team]
	if go then
		if invite ~= nil and not invite.answered and now - invite.at <= X.TakeRules.INVITE_SECONDS then
			invite.answered = true
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s human-go by=%s after=%.0f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					invite.came and "came" or "ping",
					now - invite.at
				)
			)
		end
		return
	end
	-- Before the team read below: this runs every frame.
	if X.TakeRules.AskedLately(invite, now) then
		return
	end
	local humansAlive = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and not member:IsBot() and member:IsAlive() then
			humansAlive = humansAlive + 1
		end
	end
	X.HealthyAlliesNear()
	local healthy, teamCall = X.IsTeamHealthy(), X.TeamCallWhy(now)
	if X.TakeRules.InviteWhy(invite, now, humansAlive, healthy, X.freeCount, X.busyCount, teamCall) ~= nil then
		return
	end
	local there = (X.humansNear or 0) >= 1
	X.TakeRules.invites[team] = { at = now, there = there }
	bot:ActionImmediate_Chat(Localization.Get("say_tormentor_ask"), false)
	bot:ActionImmediate_Ping(tormentorLocation.x, tormentorLocation.y, true)
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s invite up=%s there=%s alive=%d free=%d busy=%d at=%.0f,%.0f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			bot.tormentor_state == true and "seen" or "assumed",
			there and "yes" or "no",
			aliveAllyCount,
			X.freeCount or -1,
			X.busyCount or -1,
			tormentorLocation.x,
			tormentorLocation.y
		)
	)
end
-- What the team is on, so that no bot asks for the Tormentor now (TakeRules.InviteWhy): "push" (a strength push),
-- "order" (a human's order) or "roshan" (two bots in the Roshan mode); nil: nothing.
function X.TeamCallWhy(now)
	local push = X.StrengthPush.State(GetTeam())
	if push.active and now - push.lastTick <= 5 then
		return "push"
	end
	if X.HumanOrders.state.order ~= nil then
		return "order"
	end
	local atRoshan = 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and member:IsBot() and member:GetActiveMode() == BOT_MODE_ROSHAN then
			atRoshan = atRoshan + 1
		end
	end
	return atRoshan >= 2 and "roshan" or nil
end
-- The corner this frame's call is about, with its spot and our waiting spot (TormentorRules.Aim): the Tormentor changes
-- its corner with day and night, so shortly before that a call goes to the next one. X.early: it is not there yet.
-- X.settled: it has been there for TakeRules.SETTLE seconds, so a spot that looks empty is empty. When the corner of a
-- running call changes, its timeout starts again for the walk there. Log: [SHy-TORMENTOR] corner to=top|bot in=<seconds
-- until it is there> (once per bot and change).
function X.AimCorner()
	local now, team = DotaTime(), GetTeam()
	local left = X.Rules.CornerLeft(now)
	local gathered, stays = 0, false
	if X.half ~= nil then
		-- Our heroes there count only when the change is near.
		if left <= X.Rules.NEXT_CORNER then
			gathered = #Fu.GetAlliesNearLoc(Fu.GetTormentorWaitingLocation(team, X.half), 1600)
		end
		-- Hitting it, or still seeing it there after the change.
		stays = X.TakeRules.TakeRuns(X.hitSince, X.hitAt, now)
			or Fu.IsTormentor(tormentorUnit)
				and X.half ~= X.Rules.Half(now)
				and GetUnitToLocationDistance(tormentorUnit, Fu.GetTormentorLocation(team, X.half)) <= 900
	end
	local half = X.Rules.Aim(X.half, now, gathered, stays)
	local early = half ~= X.Rules.Half(now) and not stays
	if X.half ~= nil and half ~= X.half then
		-- A take that stopped this frame (the stop let the call turn) is judged before its hits are cleared.
		if X.hitAt ~= nil and now - X.hitAt > X.TakeRules.TAKEN_WINDOW then
			X.FailedTake(now)
		end
		tormentorUnit, isTormentorSeen = nil, false
		X.takeUnit, X.hitAt, X.hitSince = nil, nil, nil
		if tormentorStartTime > 0 then
			tormentorStartTime = now
		end
		if bot.tormentor_state == true then
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s corner to=%s in=%.0f",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					half == "day" and "bot" or "top",
					early and left or 0
				)
			)
		end
	end
	X.half, X.early = half, early
	-- For the TP-scroll rule (TormentorTp.Spot / CornerHold, game 303): the call's corner, not the time of day's.
	bot._tormentorHalf, bot._tormentorStays = half, stays
	X.settled = not early and X.Rules.HALF_SECONDS - left >= X.TakeRules.SETTLE
	tormentorLocation = Fu.GetTormentorLocation(team, half)
	tormentorWaitingLocation = Fu.GetTormentorWaitingLocation(team, half)
end
-- The allies who can come to a late call (the late gate, #495; TakeRules.LateAllyCanCome): alive, with
-- TakeRules.LATE_ALLY_HP or more, not in a fight, and at the Tormentor within TakeRules.LATE_ALLY_ETA seconds
-- (ObjectiveTravel.Eta: walk, or a ready TP to our tower nearest it). This bot counts too. It used to count the allies
-- already within 4000 of the Tormentor, which never reached 3 after 40:00 in game 215. Kept for one second
-- (ObjectiveTravel.Best reads each ally's items and our towers); X.canComeDetail lists hero:eta for the late-gate line,
-- with "!" for an ally in a fight, "-" for one that is dead or hurt and "(mode/desire)" for a busy one.
-- Busy (#495, game 243; TakeRules.BusyNow / BusyHeld): an ally held by a defend, or by another mode above the call's
-- desire, does not count; the same read gives the call's start wait its free and busy counts (X.freeCount: alive and
-- not busy, humans included; X.busyCount), and X.busyBlocked / X.busyDetail feed the call-skip line (X.LogBusy).
function X.HealthyAlliesNear()
	local now = DotaTime()
	if X.canComeAt ~= nil and now - X.canComeAt < 1 and now >= X.canComeAt then
		return X.canComeCount
	end
	local location = tormentorLocation
	local count, detail = 0, {}
	local free, busyCount, busyBlocked, busyDetail = 0, 0, 0, {}
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil then
			local name = string.sub((string.gsub(member:GetUnitName(), "npc_dota_hero_", "")), 1, 8)
			local alive = member:IsAlive() and Fu.IsValidHero(member)
			local hp = alive and Fu.GetHP(member) or 0
			local inFight = false
			local eta = nil
			local busy = nil
			if alive then
				inFight = #Fu.GetEnemiesNearLoc(member:GetLocation(), X.TakeRules.LATE_FIGHT_RADIUS) > 0
					or member:WasRecentlyDamagedByAnyHero(X.TakeRules.LATE_FIGHT_HIT)
				eta = ObjectiveTravel.Eta(member, location)
				busy = X.ReadBusy(member, now)
				if busy ~= nil then
					busyCount = busyCount + 1
					busyDetail[#busyDetail + 1] = name .. ":" .. busy
				else
					free = free + 1
				end
			end
			if X.TakeRules.LateAllyCanCome(alive, hp, inFight, eta, busy ~= nil) then
				count = count + 1
			elseif busy ~= nil and X.TakeRules.LateAllyCanCome(alive, hp, inFight, eta) then
				busyBlocked = busyBlocked + 1
			end
			if not alive or hp < X.TakeRules.LATE_ALLY_HP then
				detail[#detail + 1] = name .. ":-"
			else
				detail[#detail + 1] = string.format(
					"%s:%.0f%s%s",
					name,
					eta or -1,
					inFight and "!" or "",
					busy ~= nil and ("(" .. busy .. ")") or ""
				)
			end
		end
	end
	X.canComeAt, X.canComeCount, X.canComeDetail = now, count, table.concat(detail, ",")
	X.freeCount, X.busyCount, X.busyBlocked = free, busyCount, busyBlocked
	X.busyDetail = #busyDetail > 0 and table.concat(busyDetail, ",") or "-"
	return count
end
-- One ally's busy read (TakeRules.BusyNow, kept TakeRules.BUSY_HOLD seconds by TakeRules.BusyRead / BusyHeld): the
-- record is on the ally's handle, so every bot of the team reads the same one. Returns "mode/desire" of the last busy
-- read while it holds, or nil.
function X.ReadBusy(member, now)
	local isBot = member:IsBot()
	local mode = isBot and member:GetActiveMode() or nil
	local desire = isBot and member:GetActiveModeDesire() or 0
	local label = X.TakeRules.BusyNow(isBot, mode, desire)
	if label ~= nil then
		label = string.format("%s/%.2f", label, desire)
	end
	member._tormentorBusyAt, member._tormentorBusyWhy =
		X.TakeRules.BusyRead(member._tormentorBusyAt, member._tormentorBusyWhy, mode, label, now)
	if X.TakeRules.BusyHeld(member._tormentorBusyAt, now) then
		return member._tormentorBusyWhy
	end
	return nil
end
-- Our tier-2 towers standing (the defend-first wait, TakeRules.DefendFirstWhy).
X.T2_TOWERS = { TOWER_TOP_2, TOWER_MID_2, TOWER_BOT_2 }
function X.OurT2Alive()
	local count = 0
	for _, towerId in ipairs(X.T2_TOWERS) do
		local tower = GetTower(GetTeam(), towerId)
		if tower ~= nil and tower:IsAlive() then
			count = count + 1
		end
	end
	return count
end
-- Log: [SHy-TORMENTOR] call-skip why=defend-first t2= alive= state= once per team a minute while the wait holds a call
-- (state=on) or a Tormentor that should be up (TormentorRules.SpawnUp); nothing while there is no call to hold.
function X.LogDefendFirst(t2Alive, enemiesAlive)
	if bot.tormentor_state ~= true and not X.Rules.SpawnUp(DotaTime(), Fu.IsModeTurbo(), bot.tormentor_kill_time) then
		return
	end
	if not X.TakeRules.DefendFirstLogDue(X.TakeRules.defendFirstLogAt, GetTeam(), DotaTime()) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s call-skip why=defend-first t2=%d alive=%d state=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			t2Alive,
			enemiesAlive,
			bot.tormentor_state == true and "on" or "off"
		)
	)
end
-- [SHy-TORMENTOR] call-skip why=busy-allies (#495, game 243): a call is not made, or waits, because allies are busy.
-- at=late-gate: the late gate closed only because of them (TakeRules.BusyClosed); at=start: the call's start wait
-- (TakeRules.StartWaitWhy); at=assume: no guess (assume-wait why=busy). Once per team when the place or the busy allies
-- change, at most every 20s (TakeRules.LateLogDue). modes=hero:mode/desire of the busy ones.
function X.LogBusy(at)
	if at == "late-gate" and not X.TakeRules.BusyClosed(X.canComeCount, X.busyBlocked) then
		return
	end
	local modes = X.busyDetail or "-"
	local key = at .. ":" .. (string.gsub(modes, "/[%d%.]+", ""))
	if not X.TakeRules.LateLogDue(X.TakeRules.busyLogAt, GetTeam(), key, DotaTime()) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s call-skip why=busy-allies at=%s canCome=%d free=%d busy=%d need=%d modes=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			at,
			X.canComeCount or 0,
			X.freeCount or 0,
			X.busyCount or 0,
			at == "late-gate" and X.TakeRules.LATE_ALLY_MIN or X.Rules.MIN_ALLIES,
			modes
		)
	)
end
-- Allied heroes alive with TakeRules.LATE_ALLY_HP or more within TakeRules.LATE_ALLY_RADIUS of our Tormentor (the
-- old late-gate count, now only the call-ok line's alliesNear4000= field).
function X.HealthyAlliesNear4000()
	local location = tormentorLocation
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
-- The team's right-click damage read by X.IsGoodRighClickDamage (its bar is 500), for the late-gate and assumed-up lines:
-- each core's best raw reading, weighted by its damage rank (TakeRules.RankedDamage, game 273). Returns the total and
-- the ranked list (TakeRules.RankText). A core's name comes from this bot's last reading of him (X.damageParts), else
-- his player ID.
function X.DamageTotal()
	local readings = {}
	for playerId, damage in pairs(bestRightClickDamage) do
		local part = X.damageParts[playerId]
		readings[#readings + 1] = { name = part and part.name or ("id" .. tostring(playerId)), damage = damage }
	end
	return X.TakeRules.RankedDamage(readings)
end
-- [SHy-TORMENTOR] late-gate (#495): after 40:00 (25:00 Turbo), while no call runs, once per team when the gate's answer
-- or the reason after it changes (TakeRules.LateLogDue). open: allies who can come reach TakeRules.LATE_ALLY_MIN;
-- human: only a human near the Tormentor opens it; closed: neither (TakeRules.LateGateLabel: the gate's own answer,
-- not the mode's reason, which an earlier gate can give). next=: the mode's reason this frame (late_few_allies when
-- the gate closed it; the next gate or do_tormentor when open). humans=: humans near the Tormentor.
function X.LogLate(reason)
	if
		bot.tormentor_state == true
		or not X.TakeRules.IsLate(DotaTime(), Fu.IsModeTurbo())
		or X.canComeAt == nil
		or DotaTime() - X.canComeAt > 1.5
	then
		return
	end
	local label = X.TakeRules.LateGateLabel(X.canComeCount, X.humansNear)
	local key = label .. ":" .. tostring(reason)
	if not X.TakeRules.LateLogDue(X.TakeRules.lateLogAt, GetTeam(), key, DotaTime()) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s late-gate %s canCome=%d need=%d alliesNear4000=%d next=%s damage=%.0f killTime=%.0f allies=%s humans=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			label,
			X.canComeCount or 0,
			X.TakeRules.LATE_ALLY_MIN,
			X.HealthyAlliesNear4000(),
			tostring(reason),
			X.DamageTotal(),
			bot.tormentor_kill_time or 0,
			X.canComeDetail or "-",
			X.humansNear or 0
		)
	)
end
-- Assume the Tormentor is up (#495, TakeRules.AssumedUp): called in the spawn branch of GetDesireHelper, after the level
-- bar and the right-click damage are known. No sighting by TakeRules.ASSUME_GRACE seconds after it should be back, and
-- nothing that stops the call next (TakeRules.AssumeBlockWhy): the call starts as if a teammate had seen it
-- (`bot.tormentor_state`, which the team copies). A team with a human waits for his yes, and one bot asks for it
-- (X.AskHuman); the yes starts the call. Logs `assumed-up` once, and `assume-wait why=` once per team when the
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
	local levelsOk = X.TakeRules.LevelsReady(coreLevel, suppLevel)
	local alive = Fu.GetNumOfAliveHeroes(false)
	-- A ping counts only from the moment the team is ready: an earlier one is not kept for later.
	local why = X.TakeRules.AssumeBlockWhy(
		levelsOk,
		damageOk,
		hasHumanAlly and not (levelsOk and damageOk and X.HumanSaysGo()),
		bot.tormentor_kill_time,
		alive,
		Fu.GetAliveAllyCoreCount(),
		X.IsTeamHealthy()
	)
	if why == "human" then
		X.AskHuman(false, alive)
	end
	-- No guess while the call's start wait would hold it (#495, game 243 t=2004: assumed up while all five were in a
	-- strength push at 0.78, declined at t=2011); a human's yes is kept, as in the call itself. The busy read comes last:
	-- X.HealthyAlliesNear reads every ally's travel time.
	if why == nil then
		X.HealthyAlliesNear()
		if X.TakeRules.StartWaitWhy(false, hasHumanAlly, X.freeCount, X.busyCount) ~= nil then
			why = "busy"
			X.LogBusy("assume")
		end
	end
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
		if X.hitAt ~= nil or Fu.IsTormentor(tormentorUnit) then
			X.assumedSeen = true
			bot.tormentor_seen_at = DotaTime()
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
	-- Seen by this bot, or by an ally since the guess (bot.tormentor_seen_at: the timeout's read, an ally's sighting).
	local seen = X.assumedSeen
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and (member.tormentor_seen_at or -math.huge) >= X.assumedAt then
			seen = true
		end
	end
	local why = X.TakeRules.AssumedEndWhy(X.assumedAt, takenAt, seen, bot.tormentor_kill_time)
	if why == "empty" or why == "ended" then
		-- Nothing seen: the team makes no new guess for TakeRules.ASSUME_RETRY seconds (X.AssumeUp).
		bot.tormentor_assume_blank_end = DotaTime()
	end
	local spot = tormentorLocation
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
-- [SHy-TORMENTOR] taken (#495): ours hit the Tormentor (X.hitAt, GetDesireHelper) and it is gone
-- (TakeRules.TakeOutcome): the team logs the take once, and the call ends with the kill time of now. Runs every
-- GetDesire. secs=: since the first hit; hitters=: our heroes there.
function X.TrackTake()
	if X.hitAt == nil then
		return
	end
	local now = DotaTime()
	local found = nil
	if Fu.IsTormentor(tormentorUnit) then
		found = tormentorUnit
	elseif GetUnitToLocationDistance(bot, tormentorLocation) <= 1600 then
		for _, creep in pairs(bot:GetNearbyNeutralCreeps(1600)) do
			if Fu.IsTormentor(creep) then
				found = creep
				break
			end
		end
	end
	X.takeUnit = found or X.takeUnit
	local hitters = #Fu.GetAlliesNearLoc(tormentorLocation, X.TakeRules.TAKEN_RADIUS)
	local outcome = X.TakeRules.TakeOutcome(
		X.hitAt,
		now,
		found ~= nil or Fu.IsTormentor(X.takeUnit),
		hitters,
		IsLocationVisible(tormentorLocation),
		X.Rules.HALF_SECONDS - X.Rules.CornerLeft(now)
	)
	-- Only a bot that saw it in this take, near the spot, reads it as gone (TakeRules.TakeJudge, game 289 t=2799: Wisp
	-- 10556 away, with no handle and no search, printed taken the second Sniper's first hit landed; Radiant left a live
	-- Tormentor). The others keep the hit until a judge's kill time reaches them or it drops.
	if
		outcome == "taken"
		and not X.TakeRules.TakeJudge(X.takeUnit ~= nil, GetUnitToLocationDistance(bot, tormentorLocation))
	then
		outcome = "wait"
	end
	if outcome == "taken" then
		local logged = false
		for i = 1, 5 do
			local member = GetTeamMember(i)
			if member ~= nil and (member.tormentor_taken_at or -999) > now - 60 then
				logged = true
			end
		end
		if not logged then
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s taken secs=%.0f hitters=%d by=%s",
					now,
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					now - X.hitSince,
					hitters,
					GetTeam() == TEAM_RADIANT and "radiant" or "dire"
				)
			)
		end
		bot.tormentor_taken_at, bot.tormentor_kill_time = now, now
		bot.tormentor_state, bot.tormentor_team_healthy = false, false
	end
	if outcome == "drop" then
		X.FailedTake(now)
	end
	if outcome == "taken" or outcome == "drop" then
		X.takeUnit, X.hitAt, X.hitSince = nil, nil, nil
	end
end
-- The take stopped after a death or with most of ours hurt (TakeRules.TakeFailed, #495 game 303): the team gives up
-- the call and retries after TormentorRules.RetrySeconds, like a declined gather (the kill time stays). Not when a
-- human is at the spot (they decide), and not when somebody logged it taken. The hitters are the heroes stamped in
-- GetDesireHelper since this take's first hit; a dead one counts through a teammate's read, a hurt one is under
-- FAILED_HP now or was while it hit it. Also run by X.AimCorner when the stop turns the call to the next corner (it
-- clears the hits before X.TrackTake runs). Log (once per team: the
-- call is off for the others after it):
-- [SHy-TORMENTOR] give-up why=failed-take by=death|hurt hitters= hurt= dead= secs= retry-after=
function X.FailedTake(now)
	if bot.tormentor_state ~= true or X.hitSince == nil or (X.humansNear or 0) >= 1 then
		return
	end
	local hitters, hurt, dead = 0, 0, 0
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil then
			if (member.tormentor_taken_at or -999) > now - 60 then
				return
			end
			if (member._tormentorHitAt or -math.huge) >= X.hitSince then
				hitters = hitters + 1
				if not member:IsAlive() then
					dead = dead + 1
				elseif
					(member._tormentorLowAt or -math.huge) >= X.hitSince
					or Fu.GetHP(member) < X.TakeRules.FAILED_HP
				then
					hurt = hurt + 1
				end
			end
		end
	end
	local why = X.TakeRules.TakeFailed("drop", hitters, hurt, dead)
	if why == nil then
		return
	end
	local lastLen = bot.tormentor_retry_len
	local lastAt = bot.tormentor_retry_at ~= nil and lastLen ~= nil and bot.tormentor_retry_at - lastLen or nil
	local retry = X.Rules.RetrySeconds(lastAt, lastLen, now)
	X.EndTeamCall(now + retry, retry)
	tormentorCooldownUntil = now + retry
	tormentorStartTime = 0
	canDoTormentor = false
	X.RestartAcks()
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s give-up why=failed-take by=%s hitters=%d hurt=%d dead=%d secs=%.0f retry-after=%ds",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			hitters,
			hurt,
			dead,
			now - X.hitSince,
			retry
		)
	)
end
-- The call's timeout clock (#495, game 242; TakeRules.TimeoutStart). This bot's due time: its first arrival at the
-- gather, or before it the time it should have arrived (its call start plus its walk time read once at the call), plus
-- the seconds it waits behind a hold gate (TakeRules.CLOCK_HOLDS: the reason GetDesireHelper returned this frame). It
-- publishes that as bot.tormentor_due_at, and the 60s count from the latest due time of the team's bots on the call, so
-- the five give up together and only once the last one had the time to get there; the clock never runs past
-- TakeRules.CLOCK_CAP from the call start (a gate that returns before the timeout check still delays the give-up to the
-- frame it lifts). Runs every GetDesire after GetDesireHelper, so a bot held by a gate still records its arrival.
-- X.clock belongs to the call start it was read for (key = tormentorStartTime), so every place that clears that clock
-- also ends the record. Logs [SHy-TORMENTOR] arrived once per call per bot.
X.clock = {}
function X.TrackClock(reason)
	local clock = X.clock
	if bot.tormentor_state ~= true or tormentorStartTime <= 0 then
		clock.key = nil
		bot.tormentor_due_at = nil
		return
	end
	local now = DotaTime()
	if clock.key ~= tormentorStartTime then
		clock.key = tormentorStartTime
		clock.eta = ObjectiveTravel.Eta(bot, tormentorWaitingLocation)
		clock.arrivedAt, clock.held, clock.tickAt, clock.saw, clock.emptySince = nil, 0, now, false, nil
		clock.wentAt = nil
	end
	-- The call goes (the first do_tormentor of this call: the start waits are over): its clock starts here, with the
	-- walk read again (TakeRules.ClockFrom, game 301: a call that waited 135 s for busy and dead allies timed out 4 s
	-- after the bots set off, `give-up why=timeout clock=ally callSecs=139 atSpotSecs=-1`). Seconds held before it do
	-- not count either.
	if reason == "do_tormentor" and clock.wentAt == nil then
		clock.wentAt, clock.held = now, 0
		clock.eta = ObjectiveTravel.Eta(bot, tormentorWaitingLocation)
	end
	local clockFrom = X.TakeRules.ClockFrom(clock.key, clock.wentAt)
	-- One frame's step, at most 1s (a dead bot runs no GetDesire, so its dead time is not counted as held).
	local step = math.min(math.max(now - clock.tickAt, 0), 1)
	clock.tickAt = now
	local here = GetUnitToLocationDistance(bot, tormentorWaitingLocation) <= 1600
		or GetUnitToLocationDistance(bot, tormentorLocation) <= 900
	if here and clock.arrivedAt == nil then
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s arrived secs=%.0f eta=%.0f held=%.0f dist=%.0f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				now - clock.key,
				clock.eta or -1,
				clock.held,
				GetUnitToLocationDistance(bot, tormentorLocation)
			)
		)
		clock.arrivedAt, clock.held = now, 0
	elseif X.TakeRules.CLOCK_HOLDS[reason] or X.early then
		clock.held = clock.held + step
	end
	local timeout = X.Rules.TIMEOUT_SECONDS
	bot.tormentor_due_at = X.TakeRules.TimeoutStart(clockFrom, clock.eta, clock.arrivedAt, clock.held, timeout)
	local allyDue = nil
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and member.tormentor_due_at ~= nil then
			allyDue = math.max(allyDue or -math.huge, member.tormentor_due_at)
		end
	end
	clock.start, clock.why =
		X.TakeRules.TimeoutStart(clockFrom, clock.eta, clock.arrivedAt, clock.held, timeout, allyDue)
	X.CheckEmpty(clock, now)
end
-- The timeout's start for this bot's call (X.TrackClock); the call start itself before the first read.
function X.ClockStart()
	if X.clock.key == tormentorStartTime and X.clock.start ~= nil then
		return X.clock.start
	end
	return tormentorStartTime
end
-- [SHy-TORMENTOR] seen-empty (#495, game 242; TakeRules.SpotEmpty): this bot is within TakeRules.EMPTY_RADIUS of the
-- Tormentor with the spot in vision, has not seen the Tormentor in this call, and finds none near it for
-- TakeRules.EMPTY_HOLD: the call ends at once for the team. It writes the kill time, as X.IsTormentorAlive does for a
-- bot within 350, and the team copies it. assumed=: this bot started the call without a sighting (X.AssumeUp).
function X.CheckEmpty(clock, now)
	if clock.saw then
		return
	end
	if X.hitAt ~= nil or Fu.IsTormentor(tormentorUnit) then
		clock.saw, clock.emptySince = true, nil
		return
	end
	local distance = GetUnitToLocationDistance(bot, tormentorLocation)
	if distance > X.TakeRules.EMPTY_RADIUS or not X.settled or not IsLocationVisible(tormentorLocation) then
		clock.emptySince = nil
		return
	end
	for _, creep in pairs(bot:GetNearbyNeutralCreeps(1600)) do
		if Fu.IsTormentor(creep) then
			clock.saw, clock.emptySince = true, nil
			return
		end
	end
	clock.emptySince = clock.emptySince or now
	if not X.TakeRules.SpotEmpty(clock.emptySince, now) then
		return
	end
	local callSecs = now - clock.key
	bot.tormentor_kill_time = now
	bot.tormentor_state = false
	bot.tormentor_team_healthy = false
	canDoTormentor = false
	-- The clock too, as the timeout give-up clears it: an ally still on the call copies the state back on the next
	-- frame, and while a gate returns before the spawn branch (which turns it off after a kill time) a kept clock
	-- would start this record again and end the call a second time.
	tormentorStartTime = 0
	clock.key = nil
	bot.tormentor_due_at = nil
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s seen-empty dist=%.0f callSecs=%.0f atSpot=%d assumed=%s via=call",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			distance,
			callSecs,
			#Fu.GetAlliesNearLoc(tormentorLocation, X.TakeRules.EMPTY_RADIUS),
			X.assumedAt ~= nil and "yes" or "no"
		)
	)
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
