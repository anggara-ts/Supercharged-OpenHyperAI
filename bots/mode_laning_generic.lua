-- Laning mode for the opening of the game.
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local LaneHarassRules = require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local TeamMemory = require(GetScriptDirectory() .. "/lib/systems/team_memory")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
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
if bot.isInLanePhase == nil then
	bot.isInLanePhase = false
end
local overrideMode = nil
local allyLaneCreeps = nil
local enemyLaneCreeps = nil
local furthestEnemyAttackRange = 0
local nearbyEnemies = nil
local botLane = nil
local attackRange = bot:GetAttackRange()
local attackDamage = bot:GetAttackDamage()
local humanCount, botCount = Fu.Utils.NumHumanBotPlayersInTeam(GetTeam())
local hasPickedAnnouncer = false
local hasAnnouncedPositions = false
if Utils.BuggyHeroesDueToValveTooLazy[botName] then
	overrideMode = dofile(GetScriptDirectory() .. "/lib/systems/override_generic/mode_laning_generic")
end
-- Positions 1-3 are cores. Positions 4 and 5 are supports.
local function IsCoreRole()
	return Fu.GetPosition(bot) <= 3
end
local function IsSupportRole()
	return Fu.GetPosition(bot) >= 4
end
-- When a human is supporting, AI cores in the lane should farm more actively.
local function IsHumanSupportOnTeam()
	return Fu.IsPosxHuman(4) or Fu.IsPosxHuman(5)
end
-- Creep value (#71, maintainer 2026-11-21): flagbearer > siege > ranged > melee, LastHitRules.KIND_VALUE.
local function GetCreepKind(creep)
	return LastHitRules.CreepKind(creep:GetUnitName())
end
-- Diagnostic (#71, game 047: enemy heroes kept walking behind our tower in the laning phase): when this bot is inside
-- an enemy tower's range in the laning phase, say which mode took it there. At most every 10s.
local function LogInEnemyTower()
	if not Fu.IsInLaningPhase() or DotaTime() < (bot._inEnemyTowerLogAt or -999) or not bot:IsAlive() then
		return
	end
	for _, tower in pairs(bot:GetNearbyTowers(1000, true) or {}) do
		if Fu.IsValidBuilding(tower) and GetUnitToUnitDistance(bot, tower) <= (tower:GetAttackRange() or 700) + 100 then
			bot._inEnemyTowerLogAt = DotaTime() + 10
			local target = bot:GetAttackTarget()
			-- Games 059 and 062: 53 of 64 lines were laning mode, 7 of 64 with the tower shooting the bot. Whether
			-- that is a wave fight at the tower (our creeps there to hold it) or a walk past the tower is not in the
			-- line: holders= our lane creeps in the tower's range, past= the bot is deeper than the tower (closer to
			-- the enemy fountain), act= the bot's current action type.
			local reach = (tower:GetAttackRange() or 700) + 100
			local holders = 0
			for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
				if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= reach then
					holders = holders + 1
				end
			end
			local enemyFountain = Fu.GetEnemyFountain()
			local past = enemyFountain ~= nil
				and GetUnitToLocationDistance(bot, enemyFountain) < GetUnitToLocationDistance(tower, enemyFountain)
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s in-enemy-tower mode=%d desire=%.2f towerOnMe=%s target=%s hp=%.2f holders=%d past=%s act=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					bot:GetActiveMode(),
					bot:GetActiveModeDesire(),
					tostring(tower:GetAttackTarget() == bot),
					target ~= nil and not target:IsNull() and target:GetUnitName() or "-",
					Fu.GetHP(bot),
					holders,
					tostring(past),
					bot:GetCurrentActionType() or -1
				)
			)
			return
		end
	end
end
-- #12, game 064 0:32: laning mode walked Dire's Abaddon (level 1) to 393 from Radiant's mid T2 on his way to the lane,
-- and he died 3.5s later; the engine's path ignores towers. A long walk whose straight line crosses an enemy T2/T3's
-- range (+200) goes round it instead (bots/lib/systems/safety_rules.lua). T1s are left to the lane rules: the lane is
-- fought at them.
local SafetyRules = require(GetScriptDirectory() .. "/lib/systems/safety_rules")
local function LaningTowerDetour(goal)
	if GetUnitToLocationDistance(bot, goal) < 800 then
		return nil
	end
	local here = bot:GetLocation()
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		local name = Fu.IsValidBuilding(tower) and tower:GetUnitName() or ""
		if string.find(name, "tower[23]_") ~= nil then
			local towerLocation = tower:GetLocation()
			local ring = (tower:GetAttackRange() or 700) + 200
			local x, y = SafetyRules.TowerDetour(here.x, here.y, goal.x, goal.y, towerLocation.x, towerLocation.y, ring)
			if x ~= nil then
				local point = Vector(x, y, here.z)
				if IsLocationPassable(point) then
					if DotaTime() >= (bot._towerDetourLogAt or -999) then
						bot._towerDetourLogAt = DotaTime() + 3
						pcall(
							print,
							string.format(
								"[SHy-LANE] t=%.0f %s tower-detour tower=%s dist=%d ring=%d to=%.0f,%.0f goal=%.0f,%.0f hp=%.2f lvl=%d",
								DotaTime(),
								(string.gsub(botName, "npc_dota_hero_", "")),
								(string.gsub(name, "npc_dota_", "")),
								math.floor(GetUnitToUnitDistance(bot, tower)),
								ring,
								x,
								y,
								goal.x,
								goal.y,
								Fu.GetHP(bot),
								bot:GetLevel()
							)
						)
					end
					return point
				end
			end
		end
	end
	return nil
end
-- Creep score (#71, maintainer game 050: "check all heroes' creep stats"). Last hits and denies every minute
-- until 15:00, then every 5 minutes. (Finished games also have the engine's end-of-match numbers.)
local function LogCreepScore()
	local now = DotaTime()
	if now < 0 or now < (bot._csLogAt or -999) or bot:IsIllusion() then
		return
	end
	bot._csLogAt = now + (now < 900 and 60 or 300)
	pcall(
		print,
		string.format(
			"[SHy-CS] t=%.0f %s lh=%d dn=%d lvl=%d nw=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			bot:GetLastHits(),
			bot:GetDenies(),
			bot:GetLevel(),
			bot:GetNetWorth()
		)
	)
	-- The enemy heroes' levels next to ours (maintainer, game 161: "add mudbot level by same hero side by side"), from
	-- the team's first bot only: hero:level(K/D) in the enemy team's player order. The level is GetHeroLevel(playerId)
	-- (whether it answers for an enemy player is unconfirmed: "?" when it does not), then the level read on the
	-- hero's handle while we see it ("-" when not seen), so the line shows whether the two agree.
	local firstBot = nil
	for _, playerId in ipairs(GetTeamPlayers(GetTeam()) or {}) do
		if IsPlayerBot(playerId) then
			firstBot = playerId
			break
		end
	end
	if firstBot ~= bot:GetPlayerID() then
		return
	end
	local seen = {}
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and enemyHero:CanBeSeen() then
			seen[enemyHero:GetPlayerID()] = enemyHero:GetLevel()
		end
	end
	local parts = {}
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		local okLevel, level = pcall(GetHeroLevel, playerId)
		parts[#parts + 1] = string.format(
			"%s:%s(%s)%d/%d",
			(string.gsub(GetSelectedHeroName(playerId) or "?", "npc_dota_hero_", "")),
			okLevel and type(level) == "number" and level > 0 and tostring(level) or "?",
			seen[playerId] ~= nil and tostring(seen[playerId]) or "-",
			GetHeroKills(playerId) or 0,
			GetHeroDeaths(playerId) or 0
		)
	end
	pcall(
		print,
		string.format(
			"[SHy-CS] t=%.0f %s enemy-levels %s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			table.concat(parts, " ")
		)
	)
end
-- [SHy-AGGRO] pull-result (#71, maintainer: "please add the result log, that would be helpful to see if it worked"):
-- ~0.5s after a pull, how many of the enemy creeps that were within 500 of the bot at the order now attack it.
-- before= those already on it at the order, gone= the ones dead or out of sight since. Once per pull.
local function WatchAggroPull()
	local pull = bot._aggroPull
	if pull == nil or DotaTime() - pull.at < 0.5 then
		return
	end
	bot._aggroPull = nil
	local switched, gone = 0, 0
	for _, creep in ipairs(pull.creeps) do
		if Fu.IsValid(creep) then
			if creep:GetAttackTarget() == bot then
				switched = switched + 1
			end
		else
			gone = gone + 1
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s pull-result switched=%d creeps=%d before=%d gone=%d after=%.1f bait=%s bait-dist=%d near=%s alive=%s dists=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			switched,
			#pull.creeps,
			pull.before,
			gone,
			DotaTime() - pull.at,
			pull.bait,
			pull.baitDist,
			tostring(pull.baitDist <= LaneTowerRules.BAIT_NEAR),
			tostring(bot:IsAlive()),
			pull.dists or "-"
		)
	)
end
-- Step out of an enemy tower's range (#71, game 071 5:33-5:55: Largo laned inside Dire's top T1 range at 67% then 58%
-- HP while Phantom Assassin punished, and died there; `in-enemy-tower` only logged it). A laning bot inside an enemy
-- tower's reach + LaneTowerRules.EXIT_MARGIN with a visible enemy hero within 1200 walks out (no last hit, deny or
-- harass from in there) unless the tower shoots a creep, its HP is 70%+ and no enemy hero is within his own attack
-- range + 200 of it (LaneTowerRules.ExitReason). It walks to a spot past the margin, between "away from the tower" and
-- "toward our fountain", and holds that walk for 1s; for 3s after, the wait spot and the tower hit don't walk it back in.
-- [SHy-LANE] tower-exit why= hp= heroes= gap= (nearest enemy hero: distance minus his attack range), at most every 3s
-- or when why= changes.
-- Live game 187: no idle stand inside, also with no enemy hero near (LaneTowerRules.IdleAct): a timed last hit goes
-- on; else, with 2+ of our creeps holding the tower and it shooting one, the bot hits the tower; else it walks out.
-- [SHy-LANE] tower-idle act=hit|exit why= holders= hp= heroes= tower= (stays ExitReason allowed), every 3s or on change
-- [SHy-LANE] tower-idle act=kill (lane_tower_reach.lua): a hero that dies to our next 2 hits keeps laning on
local function TowerExit()
	local now = DotaTime()
	if bot._towerExitUntil ~= nil and now < bot._towerExitUntil and bot._towerExitTo ~= nil then
		LastHitTiming.Clear(bot)
		bot:Action_MoveToLocation(bot._towerExitTo)
		return true
	end
	for _, tower in pairs(bot:GetNearbyTowers(1200, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local reach =
				LaneTowerRules.Reach(okRange and rawRange or nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
			local dist = GetUnitToUnitDistance(bot, tower)
			if LaneTowerRules.InZone(dist, reach) then
				local heroes, reachGap = 0, nil
				for _, enemyHero in pairs(nearbyEnemies or {}) do
					if
						Fu.IsValidHero(enemyHero)
						and not Fu.IsSuspiciousIllusion(enemyHero)
						and GetUnitToUnitDistance(bot, enemyHero) <= 1200
					then
						heroes = heroes + 1
						local gap = GetUnitToUnitDistance(bot, enemyHero) - enemyHero:GetAttackRange()
						if reachGap == nil or gap < reachGap then
							reachGap = gap
						end
					end
				end
				local target = tower:GetAttackTarget()
				local towerOnMe = target == bot
				local towerOnCreep = Fu.IsValid(target) and target:IsCreep()
				local exitWhy = LaneTowerRules.ExitReason(towerOnMe, towerOnCreep, Fu.GetHP(bot), reachGap)
				-- Live game 187 (maintainer: "attacking hero would aggro tower to him. it's better to attack the tower, or
				-- walk back outside tower range for safety, not standing still inside"): no idle stand in here
				-- (LaneTowerRules.IdleAct). A hero that dies to our next 2 hits while we survive the tower first
				-- (lane_tower_reach.lua KillOk, tower-idle act=kill): laning goes on and may take him.
				bot._inEnemyTowerReachAt = now
				local TowerReach = require(GetScriptDirectory() .. "/lib/systems/lane_tower_reach")
				local attackRange = bot:GetAttackRange() or 0
				for _, enemyHero in pairs(nearbyEnemies or {}) do
					if
						Fu.IsValidHero(enemyHero)
						and not Fu.IsSuspiciousIllusion(enemyHero)
						and GetUnitToUnitDistance(bot, enemyHero) <= attackRange + 100
						and TowerReach.KillOk(bot, enemyHero, tower)
					then
						return false
					end
				end
				-- holders: our lane creeps in the tower's reach; switching: its creep dies to its next shot; busy: a
				-- timed last hit or deny under way (laning takes it).
				local holders = 0
				for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
					if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= reach then
						holders = holders + 1
					end
				end
				local switching = towerOnCreep and target:GetHealth() <= (tower:GetAttackDamage() or 0)
				-- Live game 188 (t=459 `in-enemy-tower holders=4 act=2`, no tower-idle line, 213 from the Dire mid T1 at
				-- t=462): the log does not say which path walked him in. Two could: the pushed-lane outing handing
				-- the think back for a last hit (lane_pushed.lua LastHitReady, now only a hit with no walk outside the
				-- danger zone), or this busy, which counted a timed hit still needing a walk deeper in. Busy now means
				-- a swing that needs no walk (the creep within attack range + SWING_PAD); tower-idle act=busy logs it.
				local timedCreep = LastHitTiming.TimedHit(bot)
				local busy = Fu.IsValid(timedCreep)
					and GetUnitToUnitDistance(bot, timedCreep)
						<= attackRange + require(GetScriptDirectory() .. "/lib/systems/lane_danger_rules").SWING_PAD
				local act, why = LaneTowerRules.IdleAct(exitWhy, towerOnMe, busy, towerOnCreep, holders, switching)
				if act == nil and why == "busy" and now >= (bot._towerBusyLogAt or -999) then
					bot._towerBusyLogAt = now + 3
					pcall(
						print,
						string.format(
							"[SHy-LANE] t=%.0f %s tower-idle act=busy creep=%d dist=%d holders=%d",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							math.floor(timedCreep:GetHealth()),
							GetUnitToUnitDistance(bot, timedCreep),
							holders
						)
					)
				end
				if
					act ~= nil
					and exitWhy == nil
					and (now >= (bot._towerIdleLogAt or -999) or bot._towerIdleAct ~= act)
				then
					bot._towerIdleLogAt = now + 3
					bot._towerIdleAct = act
					pcall(
						print,
						string.format(
							"[SHy-LANE] t=%.0f %s tower-idle act=%s why=%s holders=%d hp=%.2f heroes=%d tower=%s",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							act,
							why,
							holders,
							Fu.GetHP(bot),
							heroes,
							(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
						)
					)
				end
				if act == nil then
					return false
				end
				if act == "hit" then
					LastHitTiming.Clear(bot)
					if bot:GetAttackTarget() ~= tower then
						bot:Action_AttackUnit(tower, true)
					end
					return true
				end
				local towerLoc = tower:GetLocation()
				local away = (bot:GetLocation() - towerLoc):Normalized()
				local home = (Fu.GetTeamFountain() - towerLoc):Normalized()
				local dir = away + home
				if dir:Length2D() < 0.3 then
					dir = home
				end
				local exitTo = towerLoc
					+ dir:Normalized() * (reach + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP)
				bot._towerExitUntil = now + 1
				bot._towerExitTo = exitTo
				bot._towerExitZone = { tower = tower, reach = reach, untilTime = now + 3, spot = exitTo }
				if now >= (bot._towerExitLogAt or -999) or bot._towerExitWhy ~= why then
					bot._towerExitLogAt = now + 3
					bot._towerExitWhy = why
					pcall(
						print,
						string.format(
							"[SHy-LANE] t=%.0f %s tower-exit why=%s hp=%.2f heroes=%d gap=%d dist=%d reach=%d tower=%s",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							why,
							Fu.GetHP(bot),
							heroes,
							reachGap ~= nil and math.floor(reachGap) or -1,
							math.floor(dist),
							math.floor(reach),
							(string.gsub(tower:GetUnitName(), "npc_dota_", ""))
						)
					)
				end
				LastHitTiming.Clear(bot)
				bot:Action_MoveToLocation(exitTo)
				return true
			end
		end
	end
	return false
end
-- For 3s after a tower exit: is this spot back inside that tower's zone? Then the caller uses the exit spot instead.
local function InTowerExitZone(location)
	local zone = bot._towerExitZone
	if zone == nil or DotaTime() > zone.untilTime or not Fu.IsValidBuilding(zone.tower) then
		return false
	end
	return LaneTowerRules.InZone(GetUnitToLocationDistance(zone.tower, location), zone.reach)
end
-- Last-hit attempts in the laning phase (#71, maintainer game 050 6:30: Weaver's hits look late; she missed 42
-- last hits, Kez 11). The first attack (or walk-in) order on a creep starts an attempt with the creep's HP and when
-- the hit is expected to land; when that creep dies, say whether the bot's last-hit count went up and how long it
-- really took.
-- Games 051-062 read this line wrong: the attempt started when GetBestLastHitCreep picked a creep, before the
-- support / tower / harasser gates, so creeps a support left to its core counted as "missed" (game 062: Nyx 0 of 18,
-- Dazzle 0 of 13), and the death was only seen at the next laning GetDesire (about 3 a second), which added up to
-- 0.3s to took=. Now the attempt starts at the order, both the laning GetDesire and Think look, and the line adds:
--   launch=  seconds from the order to the bot's first attack after it (GetLastAttackTime, read while the creep
--            lived), -1 when none was seen;
--   gap=     seconds since the previous look before the death was seen (took= can be late by up to this much);
--   walk=    1 when the order was a walk-in, pos= the bot's position.
-- Forward declaration: the harass-and-reset end line, defined with the harass code below.
local FinishHarassReset
local function TrackLastHitAttempt()
	local now = DotaTime()
	local lastLook = bot._lhLookAt or now
	bot._lhLookAt = now
	local attempt = bot._lhAttempt
	if attempt == nil then
		return
	end
	local creep = attempt.creep
	local dead = creep == nil or creep:IsNull() or not creep:IsAlive()
	-- The bot's first attack after the order, read while the creep lives (later reads could be the next creep).
	if attempt.deadAt == nil and attempt.launchAt == nil then
		local lastAttack = bot:GetLastAttackTime()
		if lastAttack ~= nil and lastAttack >= attempt.orderAt then
			attempt.launchAt = lastAttack
		end
	end
	if not dead then
		if now - attempt.at > 4 then
			bot._lhAttempt = nil
		end
		return
	end
	-- The counter can update a moment after the death.
	if attempt.deadAt == nil then
		-- Not looked at for a while (dead bot, skipped think): when the creep died is unknown, no line.
		if now - attempt.at > 4 or now - lastLook > 1 then
			bot._lhAttempt = nil
			return
		end
		attempt.deadAt = now
		attempt.gap = now - lastLook
	end
	if now - attempt.deadAt < 0.3 then
		return
	end
	bot._lhAttempt = nil
	local launch = attempt.launchAt ~= nil and attempt.launchAt - attempt.orderAt or -1
	local got = bot:GetLastHits() > attempt.lastHits
	-- A backup behind the core (#71, game 064): took (we got it), core-took (the core did: the plan worked), lost.
	local backupResult = nil
	local core = attempt.backupCore
	if core ~= nil then
		local coreGot = not core:IsNull() and attempt.coreLastHits ~= nil and core:GetLastHits() > attempt.coreLastHits
		backupResult = got and "took" or coreGot and "core-took" or "lost"
		pcall(
			print,
			string.format(
				"[SHy-LH] t=%.0f %s backup creep-hp=%d coreEta=%.2f myEta=%.2f result=%s core=%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				attempt.hp,
				attempt.coreEta or -1,
				attempt.delay,
				backupResult,
				core:IsNull() and "-" or (string.gsub(core:GetUnitName(), "npc_dota_hero_", ""))
			)
		)
	end
	pcall(LastHitTiming.NoteResult, bot, got, launch, attempt.early, attempt.cancels, backupResult)
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s %s creep-hp=%d dmg=%d expect=%.2f took=%.2f launch=%.2f gap=%.2f walk=%d pos=%d kind=%s turn=%.2f early=%s cancels=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			got and "got" or "missed",
			attempt.hp,
			attempt.damage,
			attempt.delay,
			attempt.deadAt - attempt.at,
			launch,
			attempt.gap or 0,
			attempt.walk and 1 or 0,
			Fu.GetPosition(bot),
			attempt.kind or "-",
			attempt.turn or 0,
			attempt.early and "yes" or "no",
			attempt.cancels or 0
		)
	)
end
-- The attack timing numbers the hit prediction uses (Fu.GetAttackProDelayTime), once per bot while it is mid-attack
-- on a last-hit creep (#71, game 050: does GetAnimCycle() run 0-1 or in seconds next to GetAttackPoint()?). In games
-- 059 and 062 the shortest expect= of melee heroes matches the game files' AttackAnimationPoint / attack speed
-- (Earth Spirit 0.35 -> 0.28, Meepo 0.38 -> 0.27), so GetAttackPoint() reads in seconds; the cycle is the open part.
local function ProbeAttackTiming(creep)
	if bot._lhProbeDone or bot:GetAttackTarget() ~= creep or bot:GetAnimActivity() ~= 1503 then
		return
	end
	bot._lhProbeDone = true
	local attackPoint = bot:GetAttackPoint()
	local attackSpeed = bot:GetAttackSpeed()
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s probe attackPoint=%.3f attackSpeed=%.3f secPerAttack=%.3f pointTime=%.3f cycle=%.3f sinceAttack=%.3f",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			attackPoint,
			attackSpeed,
			bot:GetSecondsPerAttack(),
			attackPoint / math.max(0.01, attackSpeed),
			bot:GetAnimCycle(),
			GameTime() - bot:GetLastAttackTime()
		)
	)
end
-- An attack or walk-in order on a last-hit creep: arms the per-frame timing (LastHitTiming) and starts the attempt the
-- first time for this creep.
local function OrderLastHit(creep, walk, backupCore)
	local pick = bot._lhPick
	local picked = pick ~= nil and pick.creep == creep
	LastHitTiming.Arm(bot, creep, {
		damage = picked and pick.damage or attackDamage - LastHitTiming.LowRoll(bot),
		allowEarly = picked and pick.allowEarly or false,
		walk = walk,
		backupCore = backupCore,
	})
	local attempt = bot._lhAttempt
	if attempt ~= nil and attempt.creep == creep then
		pcall(ProbeAttackTiming, creep)
		return
	end
	if not Fu.IsInLaningPhase() then
		return
	end
	bot._lhAttempt = {
		creep = creep,
		at = DotaTime(),
		orderAt = GameTime(),
		hp = creep:GetHealth(),
		damage = picked and pick.damage or attackDamage - LastHitTiming.LowRoll(bot),
		delay = picked and pick.delay or Fu.GetAttackProDelayTime(bot, creep),
		lastHits = bot:GetLastHits(),
		walk = walk,
		kind = picked and pick.kind or GetCreepKind(creep),
		turn = picked and pick.turn or 0,
		early = picked and pick.early or false,
		cancels = 0,
		backupCore = backupCore,
		coreLastHits = backupCore ~= nil and backupCore:GetLastHits() or nil,
		coreEta = backupCore ~= nil and Fu.GetAttackProDelayTime(backupCore, creep) or nil,
	}
	-- The one-timeline check (hp_timeline.lua, [SHy-LH] eta-check at=order): logs only.
	pcall(require(GetScriptDirectory() .. "/lib/systems/hp_timeline").Note, bot, creep, {
		kind = "lh",
		at = "order",
		T = bot._lhAttempt.delay,
		damage = bot._lhAttempt.damage,
		old = picked and (pick.early and "early" or "sure") or "-",
		walk = walk,
	})
end
function GetDesire()
	-- A support's camp pull into our lane (#408): its aborts and its [SHy-PULL] result line, also when another mode runs.
	pcall(require(GetScriptDirectory() .. "/lib/systems/lane_pull").Track, bot)
	-- Before the dead / invulnerable return, so a pull that ends in a death still prints its result.
	pcall(WatchAggroPull)
	-- A wave-won engage ends here when laning is not the mode or the bot died (lane_wave_engage.lua); before the dead
	-- return, so a death ends it and its laning hold does not outlive the respawn.
	pcall(require(GetScriptDirectory() .. "/lib/systems/lane_wave_engage").Watch, bot)
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	pcall(LogInEnemyTower)
	pcall(LogCreepScore)
	pcall(TrackLastHitAttempt)
	-- The deny attempt's end ([SHy-LH] deny got|missed|cancelled, #71 game 102).
	pcall(require(GetScriptDirectory() .. "/lib/systems/deny_timing").Track, bot)
	pcall(LastHitTiming.LogMinute, bot)
	-- A harass-and-reset ends here too when laning is not the mode (its Think does not run then).
	if bot._harassReset ~= nil and DotaTime() > bot._harassReset.untilTime then
		pcall(FinishHarassReset)
	end
	-- A running wave-won engage holds the laning desire until a kill or a retreat (maintainer 2026-12-03; game 106: 8 of
	-- 28 engages ended when another mode, the outpost's 0.60 among them, took the bot): LaneHarassRules.HoldDesire.
	local desire = GetDesireRaw()
	local okHold, heldDesire =
		pcall(require(GetScriptDirectory() .. "/lib/systems/lane_wave_engage").HoldDesire, bot, desire)
	if okHold and heldDesire ~= nil then
		return heldDesire
	end
	return desire
end
function GetDesireRaw()
	PickOneAnnouncer()
	AnnounceMessages()
	local botLevel = bot:GetLevel()
	local gameTime = DotaTime()
	local LanePhase = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")
	attackRange = bot:GetAttackRange()
	allyLaneCreeps = bot:GetNearbyLaneCreeps(1200, false)
	enemyLaneCreeps = bot:GetNearbyLaneCreeps(800, true)
	nearbyEnemies = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	furthestEnemyAttackRange = GetFurthestEnemyAttackRange(nearbyEnemies)
	if overrideMode then
		botLane = overrideMode.GetBotTargetLane()
	else
		if IsLanMode and IsLanMode() then
			botLane = bot:GetAssignedLane()
		else
			local position = Fu.GetPosition(bot)
			if GetTeam() == TEAM_RADIANT then
				if position == 2 then
					botLane = LANE_MID
				elseif position == 1 or position == 5 then
					botLane = LANE_BOT
				elseif position == 3 or position == 4 then
					botLane = LANE_TOP
				end
			else
				if position == 2 then
					botLane = LANE_MID
				elseif position == 1 or position == 5 then
					botLane = LANE_TOP
				elseif position == 3 or position == 4 then
					botLane = LANE_BOT
				end
			end
			if botLane == nil then
				botLane = bot:GetAssignedLane() or LANE_MID
			end
		end
	end
	-- The lane for the "covering creeps" reads of the other modes (#71, lane_cover_count.lua).
	require(GetScriptDirectory() .. "/lib/systems/lane_cover_count").SetLane(bot, botLane)
	-- The laning-phase flag (Fu.IsInLaningPhase), for every hero: until a T1 of this bot's lane falls (ours or theirs),
	-- at most to 15:00 (#352, maintainer decision 2026-12-29; lane_phase.lua prints [SHy-LANE] laning-end). Set before
	-- any return, so an early return below never clears it (game 107 0:31: every Dire bot's laning desire was 0 and the
	-- farm mode's idle fallback, which waits for the laning phase to end, walked them out of their lanes).
	bot.isInLanePhase = require(GetScriptDirectory() .. "/lib/systems/lane_phase").On(bot, botLane)
	attackDamage = bot:GetAttackDamage()
	if bot:GetItemSlotType(bot:FindItemSlot("item_quelling_blade")) == ITEM_SLOT_TYPE_MAIN then
		if bot:GetAttackRange() > 310 or bot:GetUnitName() == "npc_dota_hero_templar_assassin" then
			attackDamage = attackDamage + 4
		else
			attackDamage = attackDamage + 8
		end
	end
	if gameTime < 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Each early return below prints [SHy-LANE] desire-zero why=<reason> when the reason changes (LanePhase.LogZero:
	-- at most every 4s per bot), and desire-back when the normal branches take over again.
	local ancientThreat = Fu.GetEnemiesAroundAncient(bot, 3200)
	if ancientThreat > 0 then
		return LanePhase.LogZero(bot, "ancient", BOT_MODE_DESIRE_NONE, function()
			local counted = {}
			Fu.GetEnemiesAroundAncient(bot, 3200, counted)
			return string.format(" threat=%.1f counted=%s", ancientThreat, table.concat(counted, ","))
		end)
	end
	if bot:WasRecentlyDamagedByAnyHero(3) and #Fu.Utils.GetLastSeenEnemyIdsNearLocation(bot:GetLocation(), 800) > 0 then
		if Fu.GetHP(bot) < 0.4 and not Fu.WeAreStronger(bot, 1200) then
			return LanePhase.LogZero(bot, "low-hp", BOT_MODE_DESIRE_VERYLOW, function()
				return string.format(" hp=%.2f", Fu.GetHP(bot))
			end)
		end
	end
	if
		nearbyEnemies ~= nil
		and #nearbyEnemies >= 1
		and (bot:WasRecentlyDamagedByAnyHero(2.0) or Fu.IsGoingOnSomeone(bot))
	then
		local firstEnemy = nearbyEnemies[1]
		local distance = Fu.IsValidHero(firstEnemy) and GetUnitToUnitDistance(bot, firstEnemy) or -1
		-- Only a won chase (#469, game 183: our HP, the hero count, kill before we die, no enemy tower; lane_going_on.lua).
		if
			distance >= 0
			and distance < 1000
			and Fu.GetHP(firstEnemy) < 0.6
			and require(GetScriptDirectory() .. "/lib/systems/lane_going_on").Allow(bot, firstEnemy)
		then
			return LanePhase.LogZero(bot, "going-on", 0.1, function()
				return string.format(
					" enemy=%s dist=%d enemyHp=%.2f hit=%s",
					string.gsub(firstEnemy:GetUnitName(), "npc_dota_hero_", ""),
					math.floor(distance),
					Fu.GetHP(firstEnemy),
					tostring(bot:WasRecentlyDamagedByAnyHero(2.0))
				)
			end)
		end
	end
	if Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot) then
		return LanePhase.LogZero(bot, "team-push", BOT_MODE_DESIRE_NONE, function()
			return Fu.Utils.TeamPushWhy[GetTeam()] or ""
		end)
	end
	-- AI cores contest last hits and denies when a human is supporting them.
	local bHumanSupport = IsHumanSupportOnTeam()
	if overrideMode or (IsCoreRole() and bHumanSupport) then
		if gameTime <= 9 * 60 then
			-- Wider than enemyLaneCreeps for ranged heroes (#71, live game 184; lane_lh_scan.lua).
			local lastHitCreep, _ = GetBestLastHitCreep(
				require(GetScriptDirectory() .. "/lib/systems/lane_lh_scan").Creeps(bot, attackRange, enemyLaneCreeps)
			)
			local denyCreep = nil
			if IsCoreRole() and bHumanSupport then
				denyCreep = GetBestDenyCreep(allyLaneCreeps)
			end
			if Fu.IsValid(lastHitCreep) or Fu.IsValid(denyCreep) then
				-- Supports only get this boost when no core is around.
				local nCoreRadius = IsSupportRole() and 1000 or 700
				if Fu.GetPosition(bot) <= 2 or not Fu.IsThereNonSelfCoreNearby(nCoreRadius) then
					-- A boost (0.6), not a zero: counted as a normal branch by the desire-zero log.
					LanePhase.LogZero(bot, nil)
					return 0.6
				end
			end
		end
	end
	if overrideMode and overrideMode.GetDesire ~= nil then
		LanePhase.LogZero(bot, nil)
		return overrideMode.GetDesire()
	end
	if GetGameMode() == GAMEMODE_1V1MID or GetGameMode() == GAMEMODE_MO then
		return 1
	end
	local secondTowerByLane = { [LANE_TOP] = TOWER_TOP_2, [LANE_MID] = TOWER_MID_2, [LANE_BOT] = TOWER_BOT_2 }
	local enemySecondTower = secondTowerByLane[botLane] and GetTower(GetOpposingTeam(), secondTowerByLane[botLane])
	if enemySecondTower == nil or not enemySecondTower:IsAlive() then
		LanePhase.LogZero(bot, "t2-gone", 0, function()
			return string.format(" lane=%s", tostring(botLane))
		end)
		-- The lane's enemy T2 is gone: the laning desire stays 0 for good, so the laning phase is over for this bot and
		-- the farm mode (and its idle fallback) may take it, as before #352.
		bot.isInLanePhase = false
		return 0
	end
	local hpRatio = Fu.GetHP(bot)
	local isSafe = #nearbyEnemies == 0 or bot:HasModifier("modifier_tower_aura_bonus")
	local desireScale = isSafe and 1 or RemapValClamped(hpRatio, 0, 0.7, 0, 1)
	LanePhase.LogZero(bot, nil)
	if gameTime <= 10 then
		return 0.268 * desireScale
	end
	-- The whole laning phase (#352: to 10:00 before; now until a T1 of this lane falls, at most 15:00), so the flag
	-- that keeps the farm mode off never stands with the laning desire at 0.
	if bot.isInLanePhase then
		if Fu.IsCore(bot) and isSafe and not bot:WasRecentlyDamagedByAnyHero(5.0) and not Fu.IsRetreating(bot) then
			return BOT_MODE_DESIRE_HIGH + 0.04
		end
		return (BOT_MODE_DESIRE_MODERATE - 0.05) * desireScale
	end
	if gameTime <= 12 * 60 and botLevel <= 11 then
		return 0.2 * desireScale
	end
	return LanePhase.LogZero(bot, "phase-end", BOT_MODE_DESIRE_NONE, function()
		return string.format(" level=%d", botLevel)
	end)
end
-- While a camp pull runs the laning mode keeps the bot (lane_pull_rules.lua PULL_DESIRE), unless it stands down (#408).
-- Wraps GetDesireRaw here (a block local, no new chunk local or global) so GetDesire keeps main's lines.
do
	local LaneDesireRaw = GetDesireRaw
	function GetDesireRaw()
		local desire = LaneDesireRaw()
		local okPull, pullDesire = pcall(require(GetScriptDirectory() .. "/lib/systems/lane_pull").Desire, bot, desire)
		if okPull and type(pullDesire) == "number" then
			desire = pullDesire
		end
		-- Next to our tower, a ready last hit or deny keeps laning above Valve's evasive maneuvers for that swing (#71,
		-- game 173: Sniper 0.30 vs evasive 0.40 under our mid T1; lane_evasive_hold_rules.lua).
		local okHold, holdDesire =
			pcall(require(GetScriptDirectory() .. "/lib/systems/lane_evasive_hold").Desire, bot, desire, {
				attackRange = attackRange,
				attackDamage = attackDamage,
				enemyLaneCreeps = enemyLaneCreeps,
				allyLaneCreeps = allyLaneCreeps,
				nearbyEnemies = nearbyEnemies,
			})
		if okHold and type(holdDesire) == "number" then
			return holdDesire
		end
		return desire
	end
end
function GetFurthestEnemyAttackRange(enemies)
	local furthestRange = 0
	for _, enemyHero in pairs(enemies) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local range = enemyHero:GetAttackRange()
			if range > furthestRange then
				furthestRange = range
			end
		end
	end
	return furthestRange
end
-- Early starts (#71, game 063): a support leaves last hits to a core near it, so it only starts early alone. Off for
-- a bot whose stop orders keep failing (LastHitTiming.EarlyAllowed, [SHy-LH] early-off).
local function AllowEarlyStart()
	return LastHitTiming.EarlyAllowed(bot) and (not IsSupportRole() or not Fu.IsThereNonSelfCoreNearby(1000))
end
-- A walk-in whose hit (delay: walk, turn, wind-up, flight) lands after the creep's estimated death to our creeps and
-- towers (#71, game 064: expect= later than the creep's death in 91 of 120 walk-in misses): not opened, so the bot
-- picks another creep or a deny ([SHy-LH] walk-skip why=too-late, minute walk-skip=).
local function WalkInTooLate(creep, delay, backup, class)
	if Fu.IsValid(creep) then
		local pad = creep:GetBoundingRadius() or 0
		if GetUnitToUnitDistance(bot, creep) <= attackRange + pad then
			return false
		end
	end
	local walk = Fu.IsValid(creep)
		and GetUnitToUnitDistance(bot, creep) > attackRange + (creep:GetBoundingRadius() or 0)
	local ok, death, dps = pcall(LastHitTiming.DeathEta, bot, creep)
	local slack = LastHitRules.WalkSlack(walk, class, delay)
	if not ok or not LastHitRules.WalkTooLate(delay, death + slack) then
		return false
	end
	pcall(LastHitTiming.NoteWalkSkip, bot, creep, delay, death, dps, backup)
	-- The one-timeline check (hp_timeline.lua, [SHy-LH] eta-check at=skip): logs only.
	pcall(require(GetScriptDirectory() .. "/lib/systems/hp_timeline").Note, bot, creep, {
		kind = "lh",
		at = "skip",
		T = delay,
		damage = attackDamage - LastHitTiming.LowRoll(bot),
		old = "too-late",
		oldDeath = death,
		walk = true,
	})
	return true
end
-- A support's deny met a last hit being timed (#71): which one it kept. At most every 3s per bot.
local function LogDenyOverHit(denyCreep, timedCreep, keepHit)
	if DotaTime() < (bot._lhDenyLogAt or -999) then
		return
	end
	bot._lhDenyLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny-vs-hit choice=%s deny=%s hit=%s hit-hp=%d phase=%s backup=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			keepHit and "hit" or "deny",
			GetCreepKind(denyCreep),
			Fu.IsValid(timedCreep) and GetCreepKind(timedCreep) or "-",
			Fu.IsValid(timedCreep) and timedCreep:GetHealth() or -1,
			bot._lhTiming ~= nil and bot._lhTiming.phase or "-",
			bot._lhTiming ~= nil and bot._lhTiming.backupCore ~= nil and 1 or 0
		)
	)
end
-- The last-hit pick (#71). Every creep is classified for the moment our hit would land (turn, walk, wind-up, flight;
-- attacks in flight, creeps and towers mid-swing, our tower's next shot): "sure" (our hit kills it) or "early" (within
-- 1.5 of our hits: start the swing, LastHitTiming cancels it if the creep is not low enough at the attack point).
-- Among them: a sure kill beats an early one, then creep value less a walk-in penalty, then the hit that lands first
-- (LastHitRules.PickScore). Before: the first creep in list order with the highest of ranged 3 / flagbearer 2 / melee 1,
-- sure kills only.
function GetBestLastHitCreep(creeps)
	local damage = attackDamage - LastHitTiming.LowRoll(bot)
	local bonus = bot._lastHitBonus or 0
	local allowEarly = AllowEarlyStart()
	local best, enemies, prepos = nil, nil, nil
	for _, creep in pairs(creeps) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local attackDelay = Fu.GetAttackProDelayTime(bot, creep)
			local okT, towerShot = pcall(LastHitTiming.TowerShotBefore, bot, creep, attackDelay)
			towerShot = okT and towerShot or 0
			-- The tower shot lands first; our hit then needs to finish what's left, and the tower alone must not
			-- kill it (that gold is lost either way).
			local towerKills = towerShot > 0 and towerShot >= creep:GetHealth()
			if towerShot > 0 and not towerKills and DotaTime() >= (bot._lhTowerLogAt or -999) then
				bot._lhTowerLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-LANE] t=%.0f %s lh-tower creep-hp=%d tower=%d hit=%d delay=%.2f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						creep:GetHealth(),
						math.floor(towerShot),
						damage,
						attackDelay
					)
				)
			end
			-- A higher position's wind-up does not count at the pick (#309): logged as yield-skip by Yield below.
			local predictedHp, ourHit, incomingKills, swingKill, _, skippedKill =
				LastHitTiming.Predict(creep, damage, attackDelay, towerShot, nil, Fu.GetPosition(bot))
			local class = LastHitRules.Classify(predictedHp, ourHit, incomingKills, allowEarly)
			local hitDamage = damage
			if class ~= "sure" and bonus > 0 then
				-- Clinkz's Searing Arrows (#48): a hit that only kills with the bonus.
				local _, bonusHit = LastHitTiming.Predict(creep, damage + bonus, attackDelay, towerShot)
				if LastHitRules.Classify(predictedHp, bonusHit, incomingKills, false) == "sure" then
					class, hitDamage = "sure", damage + bonus
				end
			end
			-- An ally's swing kills it first, or (a support) a core is swinging at it: left to them ([SHy-LH] yield).
			class = LastHitTiming.Yield(bot, creep, class, swingKill, attackDelay, skippedKill)
			-- Dropped under creep aggro after repeated cancels (#223, game 102): only a sure hit, no early swing.
			-- One cancel per creep (#71, game 188, LastHitTiming.EarlySpent): after it, a sure hit only.
			if class == "early" and (LastHitTiming.Dropped(bot, creep) or LastHitTiming.EarlySpent(bot, creep)) then
				class = nil
			end
			-- A ranged enemy hero in range can take it before our re-swing (#71, games 187-188;
			-- LastHitRules.EarlyContested): no early swing. A sure pick is timed sure-only; an early pick is dropped
			-- (why=contested act=skip) or, at 2+ of our hits (LastHitRules.ContestAct, game 188), kept as this frame's
			-- pre-position candidate: Think walks to its attack spot when nothing else is ordered (why=prepos).
			local earlyOk = allowEarly
			if class ~= nil and allowEarly then
				local contest = require(GetScriptDirectory() .. "/lib/systems/lane_contest")
				enemies = enemies or Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
				local contested, contestName, contestGap = contest.Contested(enemies, creep, ourHit)
				if contested then
					earlyOk = false
					local act = class == "early" and LastHitRules.ContestAct(creep:GetHealth(), ourHit) or "sure-only"
					if act == "prepos" then
						local hits = creep:GetHealth() / math.max(1, ourHit)
						if prepos == nil or hits < prepos.hits then
							prepos =
								{ creep = creep, hits = hits, ourHit = ourHit, name = contestName, gap = contestGap }
						end
					else
						contest.Log(bot, "lh", act, creep, ourHit, contestName, contestGap)
					end
					if class == "early" then
						class = nil
					end
				end
			end
			-- A race an enemy ranged hero wins (#71, game 189; LastHitRules.RaceLost): its next hit kills the creep
			-- RACE_MARGIN or more before ours lands, so no swing ([SHy-LH] lh-skip why=prepos act=hold race=).
			if class ~= nil then
				local contest = require(GetScriptDirectory() .. "/lib/systems/lane_contest")
				enemies = enemies or Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
				local lost, raceName, raceGap, raceEta = contest.RaceLost(enemies, creep, attackDelay)
				if lost then
					class = nil
					contest.Log(
						bot,
						"lh",
						"hold",
						creep,
						ourHit,
						raceName,
						raceGap,
						"prepos",
						string.format(" race=%.2f/%.2f", attackDelay, raceEta)
					)
				end
			end
			local walk = GetUnitToUnitDistance(bot, creep) > attackRange
			if class ~= nil and walk and WalkInTooLate(creep, attackDelay, false, class) then
				class = nil
			end
			if class ~= nil then
				local kind = GetCreepKind(creep)
				local score = LastHitRules.PickScore(kind, class == "sure", walk)
				if best == nil or LastHitRules.BetterPick(score, attackDelay, best.score, best.delay) then
					best = {
						creep = creep,
						damage = hitDamage,
						bonus = hitDamage > damage,
						delay = attackDelay,
						score = score,
						kind = kind,
						early = class == "early",
						turn = Fu.GetTurnTime(bot, creep),
						allowEarly = earlyOk,
					}
				end
			end
		end
	end
	if best ~= nil and best.bonus then
		bot._lastHitNeedsBonus = { creep = best.creep, at = DotaTime() }
	end
	-- A pre-position only when no creep is picked this frame (#71, game 188; lane_contest.lua NotePrepos).
	require(GetScriptDirectory() .. "/lib/systems/lane_contest").NotePrepos(bot, best == nil and prepos or nil)
	-- The pick only: the attempt for [SHy-LH] starts when Think orders the hit (OrderLastHit).
	bot._lhPick = best
	return best ~= nil and best.creep or nil
end
-- The deny pick (#71, game 102): timed like a last hit (deny_timing.lua): every allied creep under half HP is
-- classified for the moment our hit would land (sure, or early within 1.5 of our hits while enemy creeps or towers hit
-- it), then the same order as last hits (sure first, creep value less a walk-in penalty, the hit that lands first).
-- Before: only creeps already within one hit (no prediction), in range first, by value.
-- The deny damage leaves out Quelling Blade's bonus (attackDamage has it for last hits): game 174, all four melee denies
-- with Quelling Blade whose hit landed on a living creep left it at 1-4 HP (`[SHy-LH] hit-landed kind=deny alive=yes`:
-- Wraith King hit=72 hp-after=3, hit=83 hp-after=1; Mars hit=70 hp-after=4), less than the +8 counted. Whether the bonus
-- applies to an allied creep is not in the item's data (unverified); the shortfalls say it does not.
function GetBestDenyCreep(creeps)
	return require(GetScriptDirectory() .. "/lib/systems/deny_timing").Pick(
		bot,
		creeps,
		bot:GetAttackDamage(),
		attackRange
	)
end
local nextMoveTime = 0
local function ShiftTowerAggro(allyCreeps)
	local enemyTowers = bot:GetNearbyTowers(900, true)
	if Fu.IsValidBuilding(enemyTowers[1]) and enemyTowers[1]:GetAttackTarget() == bot then
		for _, creep in pairs(allyCreeps) do
			if Fu.IsValid(creep) and Fu.IsInRange(bot, creep, attackRange + 100) then
				bot:Action_AttackUnit(creep, true)
				return true
			end
		end
	end
	return false
end
local function GetLanePartner()
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and Fu.IsValidHero(member) and member:GetAssignedLane() == botLane then
			return member
		end
	end
	return nil
end
-- Ally T1 ↔ enemy T1 is ~7k mid / ~11k side lanes; midpoint ≈ 3.5k / 5.5k from our T1.
-- Harass up to ~lane midpoint on our half; never inside enemy T1 range.
local OFFSIDE_ENEMY_FROM_T1 = 3800
local OFFSIDE_SELF_FROM_T1 = 4000
local function GetLaneT1(team, lane)
	if lane == LANE_TOP then
		return GetTower(team, TOWER_TOP_1)
	elseif lane == LANE_MID then
		return GetTower(team, TOWER_MID_1)
	elseif lane == LANE_BOT then
		return GetTower(team, TOWER_BOT_1)
	end
	return nil
end
local function PrettyHeroName(unit)
	local name = string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")
	name = string.gsub(name, "_(%l)", function(letter)
		return " " .. string.upper(letter)
	end)
	return string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2)
end
local function AnnounceOffsideHarass(target)
	local now = DotaTime()
	if bot.sOffsideHarassChatTime ~= nil and now - bot.sOffsideHarassChatTime < 10 then
		return
	end
	bot.sOffsideHarassChatTime = now
	-- Required here, not at the top: this root script is near the engine's chunk-locals limit.
	local HeroDisplayNames = require(GetScriptDirectory() .. "/lib/data/hero_display_names")
	local names = HeroDisplayNames[Localization.GetLocale()] or HeroDisplayNames.en
	local name = names[target:GetUnitName()] or HeroDisplayNames.en[target:GetUnitName()] or PrettyHeroName(target)
	local line = Localization.Get("say_harass")
	if type(line) ~= "string" or line == "" then
		line = "Harassing {target}"
	end
	ChatRules.SayDecision(bot, (string.gsub(line, "{target}", name)), "harass")
end
-- Right-clicking a hero pulls every enemy lane creep within 500 that is not already on us.
local function CreepAggroCounts(hero)
	local creeps = hero:GetNearbyLaneCreeps(500, true) or {}
	local fresh, hitting = 0, 0
	for _, creep in pairs(creeps) do
		if Fu.IsValid(creep) then
			if creep:GetAttackTarget() == hero then
				hitting = hitting + 1
			else
				fresh = fresh + 1
			end
		end
	end
	return fresh, hitting
end
local function CreepAggroUnsafe(hero)
	local fresh, hitting = CreepAggroCounts(hero)
	return fresh > 0 or hitting >= 2
end
-- Diagnostic (#71): with an enemy hero in attack range and no last hit to take, did the bot harass, and if not,
-- which gate stopped it (hp / creep-aggro / tower)? The maintainer sees bots stand idle between last hits.
-- At most every 5s per bot.
-- noreset= (#71, games 059 / 062): on a creep-aggro skip, the gate that also stopped the harass-and-reset.
local function LogHarass(enemyHero, target, why, fresh, hitting, noReset)
	if DotaTime() < (bot._harassLogAt or -999) then
		return
	end
	bot._harassLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-HARASS] t=%.0f %s %s target=%s why=%s hp=%.2f fresh=%d hitting=%d range=%d dist=%d noreset=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			target ~= nil and "hit" or "skip",
			(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", "")),
			why or "-",
			Fu.GetHP(bot),
			fresh,
			hitting,
			attackRange,
			GetUnitToUnitDistance(bot, enemyHero),
			noReset or "-"
		)
	)
end
-- The end of a harass-and-reset (#71, game 064: t=57 Zeus hit Nyx with why=reset, and nothing showed whether he
-- stepped back; the kite lines right after said attack mode). One line per reset, from the laning Think or GetDesire
-- (which runs in every mode):
--   hit=    our harass hit went out; steps= laning Thinks that ordered the step back (0: laning was not the mode);
--   moved=  how far the bot is from where it hit; aggro= enemy lane creeps within 500 still on us; mode= active mode;
--   kind= side= goal= walked= laning= (#386): which harass it was, the side of our creep front the bot ended on,
--   where the walk back went, whether the laning Think walked it and whether laning is the mode at the end
--   (lane_harass_reset.lua).
FinishHarassReset = function()
	local reset = bot._harassReset
	bot._harassReset = nil
	if reset == nil then
		return
	end
	local aggro = 0
	for _, creep in pairs(bot:GetNearbyLaneCreeps(500, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			aggro = aggro + 1
		end
	end
	local okSide, side =
		pcall(require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset").Side, bot, reset.lane or botLane)
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s reset-end target=%s hit=%s steps=%d moved=%d aggro=%d mode=%d hp=%.2f kind=%s side=%s goal=%s walked=%s laning=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			Fu.IsValid(reset.target) and (string.gsub(reset.target:GetUnitName(), "npc_dota_hero_", "")) or "-",
			(reset.hit or bot:GetLastAttackTime() >= reset.at) and "yes" or "no",
			reset.steps or 0,
			reset.from ~= nil and math.floor(Fu.GetLocationToLocationDistance(reset.from, bot:GetLocation())) or -1,
			aggro,
			bot:GetActiveMode(),
			Fu.GetHP(bot),
			reset.kind or "aggro",
			okSide and side or "-",
			reset.goalKind or "-",
			(reset.steps or 0) > 0 and "yes" or "no",
			bot:GetActiveMode() == BOT_MODE_LANING and "yes" or "no"
		)
	)
end
-- Aggressive lane poke on our half. LH/deny still come first in Think.
local function ConsiderOffsideHarass(enemyHeroes)
	if not Fu.IsInLaningPhase or not Fu.IsInLaningPhase() then
		return nil
	end
	if Fu.GetHP(bot) < 0.55 or CreepAggroUnsafe(bot) then
		return nil
	end
	if bot:WasRecentlyDamagedByAnyHero(1.0) and Fu.GetHP(bot) < 0.75 then
		return nil
	end
	local allyT1 = GetLaneT1(GetTeam(), botLane)
	local enemyT1 = GetLaneT1(GetOpposingTeam(), botLane)
	if allyT1 == nil or not allyT1:IsAlive() then
		return nil
	end
	local currentAttackRange = bot:GetAttackRange()
	local best = nil
	local bestDist = 99999
	for _, enemy in pairs(enemyHeroes or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanBeAttacked(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and Fu.IsInRange(bot, enemy, currentAttackRange + 250)
		then
			-- Never stand inside enemy tower attack range.
			if
				enemyT1 ~= nil
				and enemyT1:IsAlive()
				and GetUnitToUnitDistance(bot, enemyT1) < (enemyT1:GetAttackRange() or 700) + 180
			then
				goto continue_enemy
			end
			-- Don't chase a hero who is hugging their own T1 (rune/tower bait).
			if
				enemyT1 ~= nil
				and enemyT1:IsAlive()
				and GetUnitToUnitDistance(enemy, enemyT1) < (enemyT1:GetAttackRange() or 700) + 250
			then
				goto continue_enemy
			end
			local enemyToAllyT1 = GetUnitToUnitDistance(enemy, allyT1)
			local selfToAllyT1 = GetUnitToUnitDistance(bot, allyT1)
			if enemyToAllyT1 <= OFFSIDE_ENEMY_FROM_T1 and selfToAllyT1 <= OFFSIDE_SELF_FROM_T1 then
				local dist = GetUnitToUnitDistance(bot, enemy)
				if dist < bestDist then
					bestDist = dist
					best = enemy
				end
			end
			::continue_enemy::
		end
	end
	return best
end
-- A short-range laner held back at the enemy's attack range (600 vs a ranged laner) is too
-- far to walk in for a last hit before the creeps finish it. It stands by the wave
-- (LaneTowerRules.CloseStandOff: melee or short-range, any role, when outranged; #71 games 101 / 108).
local function LaneStandOff()
	local standOff = math.max(attackRange, 250, furthestEnemyAttackRange)
	if LaneTowerRules.CloseStandOff(attackRange, Fu.GetHP(bot), furthestEnemyAttackRange) then
		standOff = math.min(standOff, LaneTowerRules.CLOSE_STANDOFF)
	end
	-- A ranged laner at 60%+ HP waits 150 inside its own range from the front, so our front creep is in range for a
	-- deny (maintainer, live game 173; lane_standoff_rules.lua). Printed as standoff= on the [SHy-LANE] pos= line.
	local closer =
		require(GetScriptDirectory() .. "/lib/systems/lane_standoff_rules").Ranged(attackRange, Fu.GetHP(bot))
	if closer ~= nil then
		standOff = math.min(standOff, closer)
	end
	return standOff
end
-- The allied core (bot or human) within 1000 of this support, or nil. A support next to it takes backup last hits
-- (#71, game 064): its hit lands just after the core's, so it only gets the creeps the core misses.
local function LaneCoreNear()
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and Fu.IsCore(ally) and not ally:IsIllusion() then
			return ally
		end
	end
	return nil
end
-- The enemy lane creep the core is attacking, when it is one near us.
local function CoreLastHitCreep(core)
	local target = core:GetAttackTarget()
	if target == nil or target:IsNull() or not target:IsAlive() then
		return nil
	end
	for _, creep in pairs(enemyLaneCreeps or {}) do
		if creep == target then
			return target
		end
	end
	return nil
end
-- Enemy heroes harassing us: aiming at us now, or hit us in the last 1.5s.
local function Harassers()
	local list = {}
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and (enemyHero:GetAttackTarget() == bot or bot:WasRecentlyDamagedByHero(enemyHero, 1.5))
		then
			list[#list + 1] = enemyHero
		end
	end
	return list
end
local function LaneLog(fmt, ...)
	if DotaTime() >= (bot._laneRiskLogAt or -999) then
		bot._laneRiskLogAt = DotaTime() + 2
		pcall(print, string.format(fmt, ...))
	end
end
-- Walking in for a last hit with a harasser on us (user rule 2026-11-17). The spot we attack from
-- is inside a harasser's attack range + 100: skip below 40% HP, skip a melee creep below 60% HP
-- (ranged / siege / flagbearer still worth it), and a ranged bot below 60% only last-hits from
-- where it stands. Returns why it skips, or nil.
local function LastHitRisk(creep, spot, needsWalk)
	local hp = Fu.GetHP(bot)
	if hp >= 0.6 then
		return nil
	end
	local danger = nil
	for _, harasser in pairs(Harassers()) do
		if GetUnitToLocationDistance(harasser, spot) <= harasser:GetAttackRange() + 100 then
			danger = harasser
			break
		end
	end
	if danger == nil then
		return nil
	end
	local valuable = GetCreepKind(creep) ~= "melee"
	if hp < 0.4 then
		return "low-hp", danger
	end
	if not valuable then
		return "melee-creep", danger
	end
	if attackRange > 326 and needsWalk then
		return "ranged-walk", danger
	end
	return nil
end
-- [SHy-LANE]: every 20s per bot in the laning phase. Last hits, denies, where it
-- stands relative to the wave, and how often a support took or left a last hit.
local function LogLaning()
	local now = DotaTime()
	if now < 0 or now > 10 * 60 or now < (bot._laneLogAt or -999) then
		return
	end
	bot._laneLogAt = now + 20
	local nearest = 99999
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if Fu.IsValid(creep) then
			nearest = math.min(nearest, GetUnitToUnitDistance(bot, creep))
		end
	end
	local partner = GetLanePartner()
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s pos=%d lane=%s range=%d standoff=%d enemyRange=%d creep=%d lh=%d dn=%d partner=%s supTook=%d supLeft=%d hp=%.2f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			Fu.GetPosition(bot),
			tostring(botLane),
			math.floor(attackRange),
			math.floor(LaneStandOff()),
			math.floor(furthestEnemyAttackRange or 0),
			math.floor(nearest),
			bot:GetLastHits(),
			bot:GetDenies(),
			partner ~= nil and (string.gsub(partner:GetUnitName(), "npc_dota_hero_", "")) or "-",
			bot._laneSupportTook or 0,
			bot._laneSupportLeft or 0,
			Fu.GetHP(bot)
		)
	)
	bot._laneSupportTook = 0
	bot._laneSupportLeft = 0
end
-- Enemy summons attacking this hero: spiderlings, wolves, golems, treants. Lane creeps,
-- heroes and buildings are handled elsewhere.
local function SummonsOnMe()
	local count = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
		if
			Fu.IsValid(unit)
			and not unit:IsHero()
			and not unit:IsBuilding()
			and unit:GetTeam() ~= TEAM_NEUTRAL
			and not string.find(unit:GetUnitName() or "", "npc_dota_creep_", 1, true)
			and unit:GetAttackTarget() == bot
			and GetUnitToUnitDistance(unit, bot) <= 800
		then
			count = count + 1
		end
	end
	return count
end
-- Custom laning Think for all roles so cores also harass (not only buggy/human-support).
do
	function Think()
		pcall(TrackLastHitAttempt)
		pcall(require(GetScriptDirectory() .. "/lib/systems/deny_timing").Track, bot)
		-- A last-hit timing this think does not re-arm is dropped (LastHitTiming.Tick, next frame at the latest).
		LastHitTiming.BeginThink(bot)
		LogLaning()
		-- Game 184 fix (#325): a badly lost lane duel keeps out of the enemy hero's reach, sure last hits aside.
		local okEdge, edged = pcall(require(GetScriptDirectory() .. "/lib/systems/lane_duel_edge").Apply, bot)
		if okEdge and edged then
			return
		end
		-- Standing at the lane spot while two or more summons bite is how a hero melted to
		-- spiderlings. Step back toward the tower and let the creeps or tower take them.
		local summons = SummonsOnMe()
		if summons >= 2 then
			if DotaTime() >= (bot._summonStepLogAt or -999) then
				bot._summonStepLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-LANE] t=%.0f %s summons-step-back count=%d hp=%.2f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						summons,
						Fu.GetHP(bot)
					)
				)
			end
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 500))
			return
		end
		-- Two or more enemy heroes whose summed burst beats our HP (#448, games 170-172: Wraith King died from about half
		-- HP to Mars + Lion's stun chain while the HP gates waited for 40%): out of their reach first, before a running
		-- engage, last hits or harass. lane_burst.lua; [SHy-LANE] burst-back / burst-back-end / burst-check.
		do
			local okBurst, backed = pcall(
				require(GetScriptDirectory() .. "/lib/systems/lane_burst").Think,
				bot,
				GetLaneT1(GetTeam(), botLane),
				botLane
			)
			if not okBurst and not bot._laneBurstErr then
				bot._laneBurstErr = true
				pcall(
					print,
					string.format("[SHy-LANE] t=%.0f %s burst-error error=%s", DotaTime(), botName, tostring(backed))
				)
			elseif okBurst and backed then
				LastHitTiming.Clear(bot)
				return
			end
		end
		-- Safe for harass / wave-won engage: not by the enemy T1 or a deep tower. Defined here so a running engage
		-- can keep AttackUnit on its target before last-hit / deny / creep-aggro / tower-exit (game 109 fix below).
		local enemyT1Harass = GetLaneT1(GetOpposingTeam(), botLane)
		local TowerReachHarass = require(GetScriptDirectory() .. "/lib/systems/lane_tower_reach")
		local function SafeToHarassHero(hero)
			-- A burst step out by our wave (lane_burst.lua aim=wave) lets the last hits run, not a harass.
			if bot._burstBack ~= nil then
				return false
			end
			if not Fu.IsValidHero(hero) or not Fu.CanBeAttacked(hero) or Fu.IsSuspiciousIllusion(hero) then
				return false
			end
			if enemyT1Harass ~= nil and enemyT1Harass:IsAlive() then
				local t1Range = enemyT1Harass:GetAttackRange() or 700
				local nearT1 = GetUnitToUnitDistance(bot, enemyT1Harass) < t1Range + 180
					or GetUnitToUnitDistance(hero, enemyT1Harass) < t1Range + 250
				if nearT1 and not TowerReachHarass.KillOk(bot, hero, enemyT1Harass) then
					return false
				end
			end
			-- Live game 187: any enemy tower's zone (LaneTowerRules.Reach + EXIT_MARGIN) around the hero or the spot
			-- we would hit him from, all three enemy T1 handles too; a hero attack there draws the tower. Kill exception:
			-- he dies to our next 2 hits and we survive (lane_tower_reach.lua, tower-idle act=kill).
			if TowerReachHarass.HeroAttackBlocked(bot, hero, attackRange) then
				return false
			end
			-- Early game: not from or into a tier-2+ enemy tower's range (#12, game 087 0:26: Puck harassed Marci
			-- past Dire's mid T1 into the T2's range and died there; the T1 test above never saw the T2).
			local deepTower, deepDist = DeepTower.InReach(bot:GetLocation(), hero:GetLocation())
			if deepTower ~= nil then
				DeepTower.LogSkip(bot, "harass", deepTower, deepDist, hero)
				return false
			end
			return true
		end
		-- A running wave-won engage keeps AttackUnit on the target ahead of last-hit / deny / creep-aggro / tower-exit
		-- (game 109: SB engage 6.4s at dist=378 with hit=no while deny + LH + creep-aggro-step stole every order; KotL
		-- 8.3s hit=no with would=far). New engages still start after last hits further down. EngageStop still ends on
		-- tower / backup after a hit or ENGAGE_HIT_GRACE.
		-- A lane trade window a hero script opened (bot._laneTrade: Invoker's lane Cold Snap, #592): AttackUnit on the
		-- target until it ends, ahead of last hits, denies and the harass reset (lane_trade_window.lua). A bot whose
		-- script never sets the field runs as before.
		if bot._laneTrade ~= nil then
			local okTrade, traded =
				pcall(require(GetScriptDirectory() .. "/lib/systems/lane_trade_window").Think, bot, attackRange)
			if not okTrade then
				bot._laneTrade = nil
				if not bot._laneTradeErr then
					bot._laneTradeErr = true
					pcall(
						print,
						string.format(
							"[SHy-HARASS] t=%.0f %s trade-window error=%s",
							DotaTime(),
							botName,
							tostring(traded)
						)
					)
				end
			elseif traded then
				LastHitTiming.Clear(bot)
				return
			end
		end
		if bot._waveEngage ~= nil then
			LastHitTiming.Clear(bot)
			do
				local WaveEngage = require(GetScriptDirectory() .. "/lib/systems/lane_wave_engage")
				local okEngage, engaged = pcall(
					WaveEngage.Think,
					bot,
					allyLaneCreeps,
					enemyLaneCreeps,
					nearbyEnemies,
					attackRange,
					SafeToHarassHero
				)
				if not okEngage and not bot._waveEngageErr then
					bot._waveEngageErr = true
					pcall(
						print,
						string.format(
							"[SHy-HARASS] t=%.0f %s engage-error error=%s",
							DotaTime(),
							botName,
							tostring(engaged)
						)
					)
				elseif okEngage and engaged then
					return
				end
			end
		end
		-- Inside an enemy tower's range with an enemy hero near: out first (#71, game 071), before the creep-attack below
		-- that would keep a hurt bot under the tower.
		local okExit, exited = pcall(TowerExit)
		if not okExit and not bot._towerExitErr then
			-- Once per bot: a broken step-out would silently leave every bot under the tower.
			bot._towerExitErr = true
			pcall(
				print,
				string.format("[SHy-LANE] t=%.0f %s tower-exit error=%s", DotaTime(), botName, tostring(exited))
			)
		elseif okExit and exited then
			return
		end
		-- Weaver's Swarm (#602): a beetle on this bot or an ally in reach is hit before the pull, the creeps and the last
		-- hits when no enemy hero engages and we are not outnumbered (swarm_beetle.lua; [SHy-ROAM] swarm by=laning).
		if require(GetScriptDirectory() .. "/lib/systems/swarm_beetle").ModeThink(bot, "laning") then
			LastHitTiming.Clear(bot)
			return
		end
		-- Our wave pushes into the enemy T1: a support pulls a camp of ours into the next wave (#408, maintainer
		-- 2026-12-12). lane_pull.lua; [SHy-PULL] start / hit / result / skip.
		do
			local okPull, pulled = pcall(require(GetScriptDirectory() .. "/lib/systems/lane_pull").Think, bot, botLane)
			if not okPull and not bot._lanePullErr then
				bot._lanePullErr = true
				pcall(
					print,
					string.format("[SHy-PULL] t=%.0f %s error error=%s", DotaTime(), botName, tostring(pulled))
				)
			elseif okPull and pulled then
				return
			end
		end
		-- Enemy lane creeps hitting the bot: out of their acquisition range for 2s, then the wait spot below (#71, game
		-- 100 4:00-4:26: Dark Willow went from 98% to 25% HP in laning mode with no reply). Before the deny / last hit,
		-- whose orders would keep it in the wave. lane_aggro_step.lua; [SHy-LANE] creep-aggro-step / creep-aggro-end.
		do
			-- #410 (live game df7ed7d 5:00-5:09): Huskar hits back first. In a stand, and in a trade while enemy
			-- creeps hit him with no creep of ours near, the step below and the wait spot walked him off or left
			-- him standing (no attack for 26 s, dead at 5:09). HuskarFight.HitBack; [SHy-HUSKAR] hit-back.
			local okHit, hitsBack = pcall(require(GetScriptDirectory() .. "/lib/systems/huskar_fight").HitBack, bot)
			if okHit and hitsBack then
				return
			end
			local AggroStep = require(GetScriptDirectory() .. "/lib/systems/lane_aggro_step")
			local okStep, stepped = pcall(AggroStep.Think, bot, GetLaneT1(GetTeam(), botLane))
			if not okStep and not bot._aggroStepErr then
				bot._aggroStepErr = true
				pcall(
					print,
					string.format(
						"[SHy-LANE] t=%.0f %s creep-aggro-error error=%s",
						DotaTime(),
						botName,
						tostring(stepped)
					)
				)
			elseif okStep and stepped then
				return
			end
		end
		-- Ahead of our whole wave with an enemy hero or their wave near: back behind our lane front (#71, maintainer
		-- after game 177: "he's the front most and vulnerable while ally creep is behind them"). Not during a timed
		-- last hit / deny or a wave-won engage. lane_cover_count.lua; [SHy-LANE] ahead-of-wave / ahead-of-wave-end.
		do
			local okAhead, stepped =
				pcall(require(GetScriptDirectory() .. "/lib/systems/lane_cover_count").Think, bot, {
					lane = botLane,
					allyCreeps = allyLaneCreeps,
					enemyCreeps = enemyLaneCreeps,
					enemies = nearbyEnemies,
					swing = Fu.IsValid(LastHitTiming.TimedHit(bot)),
					engage = bot._waveEngage ~= nil,
				})
			if not okAhead and not bot._aheadErr then
				bot._aheadErr = true
				pcall(
					print,
					string.format(
						"[SHy-LANE] t=%.0f %s ahead-of-wave-error error=%s",
						DotaTime(),
						botName,
						tostring(stepped)
					)
				)
			elseif okAhead and stepped then
				return
			end
		end
		-- A free enemy wave (#71, live game 56070de 0:38-2:00): enemy lane creeps in front with none of ours fighting
		-- them and no enemy hero set to punish: hit them (or walk them under our tower when they hit us) instead of
		-- waiting for last hits that never come. lane_free_wave.lua; [SHy-LANE] free-wave act=hit|tower|stop.
		do
			local FreeWave = require(GetScriptDirectory() .. "/lib/systems/lane_free_wave")
			local okWave, acted = pcall(FreeWave.Think, bot, {
				ourT1 = GetLaneT1(GetTeam(), botLane),
				enemies = nearbyEnemies,
				leaveKills = IsSupportRole() and LaneCoreNear() ~= nil,
				inExitZone = InTowerExitZone,
			})
			if not okWave and not bot._freeWaveErr then
				bot._freeWaveErr = true
				pcall(
					print,
					string.format("[SHy-LANE] t=%.0f %s free-wave-error error=%s", DotaTime(), botName, tostring(acted))
				)
			elseif okWave and acted then
				return
			end
		end
		-- Our wave gone (#386, maintainer live game 122): no creep of ours with the enemy wave in front (or one left
		-- within two enemy creep hits, after its deny): out of the enemy creeps' acquisition range toward our T1 before
		-- they hit, and hold there until our wave is back. lane_no_wave.lua; [SHy-LANE] no-wave-back / no-wave-end.
		do
			local NoWave = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave")
			local okBack, backed = pcall(NoWave.Think, bot, {
				ourT1 = GetLaneT1(GetTeam(), botLane),
				inExitZone = InTowerExitZone,
				exitSpot = function()
					return bot._towerExitZone.spot
				end,
				denyPick = function()
					return GetBestDenyCreep(allyLaneCreeps)
				end,
			})
			if not okBack and not bot._noWaveErr then
				bot._noWaveErr = true
				pcall(
					print,
					string.format("[SHy-LANE] t=%.0f %s no-wave-error error=%s", DotaTime(), botName, tostring(backed))
				)
			elseif okBack and backed then
				return
			end
		end
		local enemyTowers = bot:GetNearbyTowers(1200, true)
		if ShiftTowerAggro(allyLaneCreeps) then
			return
		end
		if Fu.IsValidBuilding(enemyTowers[1]) then
			local towerDistance = GetUnitToUnitDistance(bot, enemyTowers[1])
			if towerDistance < 800 and #enemyLaneCreeps < 3 then
				if DotaTime() >= nextMoveTime then
					bot:Action_MoveToLocation(
						Fu.VectorAway(bot:GetLocation(), enemyTowers[1]:GetLocation(), 950) + RandomVector(75)
					)
					nextMoveTime = DotaTime() + RandomFloat(1, 3)
					return
				end
			end
		end
		local bSupport = IsSupportRole()
		-- Supports deny first and leave the last hits to their core. A last hit the per-frame timing is holding (a
		-- backup wind-up, a hold after a cancel, a decided release) goes on unless the deny is worth more (#71,
		-- maintainer game 064: supports must still deny first); before, the deny order replaced it.
		if bSupport then
			local denyCreep = GetBestDenyCreep(allyLaneCreeps)
			if Fu.IsValid(denyCreep) and InTowerExitZone(denyCreep:GetLocation()) then
				denyCreep = nil
			end
			if Fu.IsValid(denyCreep) then
				local DenyTiming = require(GetScriptDirectory() .. "/lib/systems/deny_timing")
				local timedCreep = LastHitTiming.TimedHit(bot)
				-- This deny is the one being timed (wind-up watched, holding after a cancel): keep it armed.
				if timedCreep == denyCreep then
					DenyTiming.Order(bot, denyCreep, attackRange)
					return
				end
				local keepHit = Fu.IsValid(timedCreep)
					and not LastHitRules.DenyBeatsTimedHit(GetCreepKind(denyCreep), GetCreepKind(timedCreep))
				if timedCreep ~= nil then
					LogDenyOverHit(denyCreep, timedCreep, keepHit)
				end
				if keepHit then
					LastHitTiming.KeepTimed(bot)
					return
				end
				-- The deny's arm replaces the timed last hit (another creep), as the old Clear did. false: a walk-in to a
				-- creep given up under harass (deny_timing.lua X.Remember), no order: go on.
				if DenyTiming.Order(bot, denyCreep, attackRange) ~= false then
					return
				end
			end
		end
		-- A last-hit swing whose release is decided goes on until it launches (#71, game 110 fix: TA 4:21 and Sniper
		-- 6:03 printed [SHy-LH] release, the pick below then left that creep out (walk-skip why=too-late), nothing
		-- re-armed it and the wave-won engage's attack replaced the swing: missed launch=-1.00). No order meanwhile;
		-- counted in the [SHy-LH] minute line's swing-kept=.
		if LastHitTiming.KeepDecided(bot) then
			return
		end
		-- A support next to its core backs up the creep the core is hitting, else any creep about to die.
		local backupCore = bSupport and LaneCoreNear() or nil
		local lastHitCreep = backupCore ~= nil and CoreLastHitCreep(backupCore) or nil
		-- Not a backup walk-in that lands after the creep dies to our creeps and towers (the core's hit not counted).
		if
			lastHitCreep ~= nil
			and GetUnitToUnitDistance(bot, lastHitCreep) > attackRange
			and not LastHitTiming.Holding(bot, lastHitCreep)
			and WalkInTooLate(lastHitCreep, Fu.GetAttackProDelayTime(bot, lastHitCreep), true)
		then
			lastHitCreep = nil
		end
		if lastHitCreep == nil then
			-- Wider than enemyLaneCreeps for ranged heroes (#71, live game 184: Sniper never reached their ranged creeps;
			-- lane_lh_scan.lua, [SHy-LANE] lh-scan).
			local LhScan = require(GetScriptDirectory() .. "/lib/systems/lane_lh_scan")
			lastHitCreep = GetBestLastHitCreep(LhScan.Creeps(bot, attackRange, enemyLaneCreeps))
			LhScan.NotePick(bot, lastHitCreep)
		end
		if Fu.IsValid(lastHitCreep) then
			if
				Fu.IsValidBuilding(enemyTowers[1])
				and Fu.IsValid(enemyLaneCreeps[1])
				and GetUnitToUnitDistance(enemyLaneCreeps[1], enemyTowers[1]) < 700
				and GetUnitToUnitDistance(enemyLaneCreeps[1], bot) > attackRange
			then
				local creepsNearTower = bot:FindAoELocation(false, false, enemyTowers[1]:GetLocation(), 0, 650, 0, 0)
				if creepsNearTower.count <= 3 then
					goto a5
				end
			end
			local bCanLastHit
			if bSupport then
				-- Game 064: supports got almost nothing (Hoodwink 2 / 23, Abaddon 0 / 21): with a core near they only
				-- went when their own hit was naturally slower than the core's. Now a support with a core near always
				-- goes as the core's backup: LastHitTiming lands its hit LastHitRules.BACKUP_MARGIN after the core's
				-- and stops it when the core's hit kills the creep. Without a core near it takes the creep normally.
				-- [SHy-LANE] took= counts creeps taken alone, left= creeps backed up behind the core.
				bCanLastHit = true
				if bot._laneSupportCreep ~= lastHitCreep then
					bot._laneSupportCreep = lastHitCreep
					if backupCore == nil then
						bot._laneSupportTook = (bot._laneSupportTook or 0) + 1
					else
						bot._laneSupportLeft = (bot._laneSupportLeft or 0) + 1
					end
				end
			else
				local lanePartner = GetLanePartner()
				bCanLastHit = lanePartner == nil
					or Fu.IsCore(bot)
					or not Fu.IsCore(bot)
						and Fu.IsCore(lanePartner)
						and (not lanePartner:IsAlive() or GetUnitToUnitDistance(lanePartner, lastHitCreep) > lanePartner:GetAttackRange() + 400)
			end
			if bCanLastHit then
				local creepDistance = GetUnitToUnitDistance(bot, lastHitCreep)
				do
					local spot = bot:GetLocation()
					if creepDistance > attackRange then
						-- The walk-in's own spot (a ranged laner: range - 50, away from the enemies; #71, live game 186).
						spot = require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").Location(
							bot,
							lastHitCreep,
							attackRange,
							"lh",
							false
						)
					end
					local why, harasser = LastHitRisk(lastHitCreep, spot, creepDistance > attackRange)
					-- Not from inside an enemy tower's range (#71, game 044 4:20: Puck walked under Radiant's bottom
					-- T1 for a last hit). Supports never; cores only above 50% HP with 2+ of our lane creeps in that
					-- range to hold the tower.
					local tower = enemyTowers[1]
					if why == nil and Fu.IsValidBuilding(tower) and tower:IsAlive() then
						local towerReach = (tower:GetAttackRange() or 700) + 150
						if GetUnitToLocationDistance(tower, spot) <= towerReach then
							local holders = 0
							for _, creep in pairs(allyLaneCreeps or {}) do
								if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= towerReach then
									holders = holders + 1
								end
							end
							if bSupport or Fu.GetHP(bot) <= 0.5 or holders < 2 then
								why, harasser = "tower", tower
							end
						end
					end
					-- Early game: never from inside a tier-2+ enemy tower's range (#12, game 087). The tower list above
					-- misses a T2 while its T1 stands (invulnerable), and the core exception is for a T1 only.
					if why == nil then
						local deepTower, deepDist = DeepTower.InReach(spot)
						if deepTower ~= nil then
							why, harasser = "deep-tower", deepTower
							DeepTower.LogSkip(bot, "lasthit", deepTower, deepDist, lastHitCreep)
						end
					end
					-- Just walked out of an enemy tower's range (TowerExit): no walk back in for a last hit.
					if why == nil and InTowerExitZone(spot) then
						why, harasser = "tower-exit", bot._towerExitZone.tower
					end
					if why ~= nil then
						LaneLog(
							"[SHy-LANE] t=%.0f %s lasthit-skip why=%s creep=%s by=%s hp=%.2f walk=%d",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							why,
							(string.gsub(lastHitCreep:GetUnitName(), "npc_dota_", "")),
							(string.gsub(harasser:GetUnitName(), "npc_dota_hero_", "")),
							Fu.GetHP(bot),
							math.max(0, math.floor(creepDistance - attackRange))
						)
						goto a5
					end
				end
				-- The per-frame timing owns this hit (a wind-up being watched, holding after a cancel, or an attack it
				-- ordered): keep it armed and give no order that would replace it.
				if LastHitTiming.Holding(bot, lastHitCreep) then
					OrderLastHit(lastHitCreep, false, backupCore)
					return
				end
				-- A backup hit: walk into range, then the per-frame timing attacks when the core's hit is due first.
				if backupCore ~= nil then
					OrderLastHit(lastHitCreep, true, backupCore)
					if creepDistance > attackRange then
						bot:Action_MoveDirectly(
							require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").Location(
								bot,
								lastHitCreep,
								attackRange,
								"lh",
								true
							)
						)
					end
					return
				end
				local pick = bot._lhPick
				local early = pick ~= nil and pick.creep == lastHitCreep and pick.early
				if creepDistance > attackRange then
					local moveLocation = require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").Location(
						bot,
						lastHitCreep,
						attackRange,
						"lh",
						true
					)
					OrderLastHit(lastHitCreep, true)
					bot:Action_MoveDirectly(moveLocation)
					return
				elseif
					early
					and not LastHitRules.CanTimeWindup(
						bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed()),
						LastHitTiming.FrameGap(bot)
					)
				then
					-- Too few frames inside this hero's wind-up to check it: no early swing, the per-frame timing
					-- attacks when the hit is sure.
					OrderLastHit(lastHitCreep, true)
					return
				else
					OrderLastHit(lastHitCreep, false)
					bot:SetTarget(lastHitCreep)
					bot:Action_AttackUnit(lastHitCreep, false)
					return
				end
			end
			::a5::
		end
		-- Cores deny after looking for a last hit. Supports already denied above.
		if not bSupport then
			local coreDenyCreep = GetBestDenyCreep(allyLaneCreeps)
			if Fu.IsValid(coreDenyCreep) and not InTowerExitZone(coreDenyCreep:GetLocation()) then
				if
					require(GetScriptDirectory() .. "/lib/systems/deny_timing").Order(bot, coreDenyCreep, attackRange)
					~= false
				then
					return
				end
			end
			-- Pre-position for a contested creep at 2+ of our hits (#71, game 188; LastHitRules.ContestAct): no early
			-- swing, but walk now to its attack spot (range - 50, the side away from the enemies), so the sure hit needs
			-- no walk. The spot passes the last-hit walk-in's checks (harass risk, enemy tower reach + 150 with no
			-- creep-holder exception, deep tower, tower exit); otherwise nothing is ordered here.
			-- [SHy-LH] lh-skip why=prepos act=move|hold.
			local contest = require(GetScriptDirectory() .. "/lib/systems/lane_contest")
			local prepos = contest.Prepos(bot, attackRange, 600)
			if prepos ~= nil then
				local creep = prepos.creep
				if GetUnitToUnitDistance(bot, creep) <= attackRange then
					contest.Log(bot, "lh", "hold", creep, prepos.ourHit, prepos.name, prepos.gap, "prepos")
				else
					local spot = require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").Location(
						bot,
						creep,
						attackRange,
						"lh",
						false
					)
					local blocked = LastHitRisk(creep, spot, true) ~= nil
					local tower = enemyTowers[1]
					if
						not blocked
						and Fu.IsValidBuilding(tower)
						and tower:IsAlive()
						and GetUnitToLocationDistance(tower, spot) <= (tower:GetAttackRange() or 700) + 150
					then
						blocked = true
					end
					blocked = blocked or DeepTower.InReach(spot) ~= nil or InTowerExitZone(spot)
					if not blocked then
						contest.Log(bot, "lh", "move", creep, prepos.ourHit, prepos.name, prepos.gap, "prepos")
						bot:Action_MoveDirectly(spot)
						return
					end
				end
			end
		end
		-- Offside poke (after LH/deny, before general harass). Stay in attack range.
		-- Walking closer is what pulls the wave onto her.
		-- #386: not while a harass reset walks back; a ranged poke from their side of our creep front is one hit and the
		-- walk back (lane_harass_reset.lua kind=offside), a melee one walks back once it stops (kind=after).
		do
			local offside = bot._harassReset == nil and ConsiderOffsideHarass(nearbyEnemies) or nil
			if offside ~= nil and GetUnitToUnitDistance(bot, offside) <= attackRange then
				AnnounceOffsideHarass(offside)
				local HarassReset = require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset")
				HarassReset.Harassed(bot, offside)
				if attackRange > LaneHarassRules.RANGED_ABOVE then
					local okNew, reset = pcall(HarassReset.New, bot, offside, "offside", botLane)
					bot._harassReset = okNew and reset or nil
				end
				bot:Action_AttackUnit(offside, true)
				return
			end
		end
		if overrideMode then
			overrideMode.Think()
			return
		end
		if
			Fu.IsValidBuilding(enemyTowers[1])
			and Fu.CanBeAttacked(enemyTowers[1])
			and Fu.IsValid(enemyTowers[1]:GetAttackTarget())
			and enemyTowers[1]:GetAttackTarget():IsCreep()
			and not InTowerExitZone(enemyTowers[1]:GetLocation())
		then
			-- Only our creeps level with the bot or ahead of it count (#71, lane_cover_count.lua): creeps behind it do not
			-- hold the tower's aggro off it.
			local covering =
				require(GetScriptDirectory() .. "/lib/systems/lane_cover_count").Count(bot, allyLaneCreeps, botLane)
			if covering >= 3 then
				bot:Action_AttackUnit(enemyTowers[1], true)
				return
			end
		end
		do
			local reset = bot._harassReset
			if reset ~= nil then
				-- Once the hit is out the walk back goes on without the target (#386: it may die or vanish meanwhile).
				local walking = reset.steps > 0 or bot:GetLastAttackTime() >= reset.at
				if DotaTime() > reset.untilTime or (not walking and not Fu.IsValidHero(reset.target)) then
					pcall(FinishHarassReset)
				elseif walking or GameTime() - reset.at > 1 then
					reset.steps = reset.steps + 1
					if reset.steps == 1 then
						reset.hit = bot:GetLastAttackTime() >= reset.at
					end
					-- The walk back to our side of the wave (#386, lane_harass_reset.lua); the old step on an error.
					local okStep, done = pcall(
						require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset").Step,
						bot,
						reset,
						LaneStandOff()
					)
					if not okStep then
						if not bot._harassResetErr then
							bot._harassResetErr = true
							pcall(
								print,
								string.format(
									"[SHy-HARASS] t=%.0f %s reset-error error=%s",
									DotaTime(),
									botName,
									tostring(done)
								)
							)
						end
						bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 350))
					elseif done then
						pcall(FinishHarassReset)
					end
					return
				else
					-- The reset's hit, re-ordered every think for up to 2.5s: dropped once it would be under a deep
					-- tower (#12, game 087).
					local deepTower, deepDist = DeepTower.InReach(bot:GetLocation(), reset.target:GetLocation())
					if deepTower == nil then
						bot:Action_AttackUnit(reset.target, true)
						return
					end
					DeepTower.LogSkip(bot, "reset", deepTower, deepDist, reset.target)
					pcall(FinishHarassReset)
				end
			end
		end
		-- Tower punish (#71, maintainer game 047: enemy heroes walked behind our tower and nobody hit them). An enemy hero
		-- inside our tower's range is a free target above 40% HP: the tower hits him and takes the creep aggro.
		do
			local ourTower = GetLaneT1(GetTeam(), botLane)
			for _, tower in pairs(bot:GetNearbyTowers(1200, false) or {}) do
				if Fu.IsValidBuilding(tower) then
					ourTower = tower
					break
				end
			end
			if Fu.IsValidBuilding(ourTower) and ourTower:IsAlive() and Fu.GetHP(bot) > 0.4 then
				local reach = (ourTower:GetAttackRange() or 700) - 50
				for _, enemyHero in pairs(nearbyEnemies) do
					if
						Fu.IsValidHero(enemyHero)
						and not Fu.IsSuspiciousIllusion(enemyHero)
						and Fu.CanBeAttacked(enemyHero)
						and GetUnitToUnitDistance(enemyHero, ourTower) <= reach
						and GetUnitToUnitDistance(bot, enemyHero) <= attackRange + 400
					then
						if DotaTime() >= (bot._towerPunishLogAt or -999) then
							bot._towerPunishLogAt = DotaTime() + 5
							pcall(
								print,
								string.format(
									"[SHy-LANE] t=%.0f %s tower-punish target=%s towerOn=%s hp=%.2f",
									DotaTime(),
									(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
									(string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", "")),
									tostring(ourTower:GetAttackTarget() == enemyHero),
									Fu.GetHP(bot)
								)
							)
						end
						bot:Action_AttackUnit(enemyHero, true)
						return
					end
				end
			end
		end
		-- Wave-won engage start (#71, maintainer game 103): our lane creeps killed the enemy wave and stand by an enemy
		-- laner, so walk in and hit him and they join. After the last hit, deny and tower punish above, so a pending
		-- last hit still goes first on the *start*; a *running* engage continues earlier in Think (game 109: otherwise
		-- LH / deny / creep-aggro stole Action_AttackUnit). Not by the enemy T1 or a deep tower (SafeToHarassHero).
		-- lane_wave_engage.lua, gates in lane_harass_rules.lua; holds until a kill or a retreat (maintainer 2026-12-03).
		-- [SHy-HARASS] engage / engage-hold / engage-end / engage-skip.
		do
			local WaveEngage = require(GetScriptDirectory() .. "/lib/systems/lane_wave_engage")
			local okEngage, engaged = pcall(
				WaveEngage.Think,
				bot,
				allyLaneCreeps,
				enemyLaneCreeps,
				nearbyEnemies,
				attackRange,
				SafeToHarassHero
			)
			if not okEngage and not bot._waveEngageErr then
				-- Once per bot: a broken engage would silently skip the harass below too.
				bot._waveEngageErr = true
				pcall(
					print,
					string.format(
						"[SHy-HARASS] t=%.0f %s engage-error error=%s",
						DotaTime(),
						botName,
						tostring(engaged)
					)
				)
			elseif okEngage and engaged then
				return
			end
		end
		-- Harass a hero in attack range: supports above 50% HP, cores above 45%, no fresh creep aggro, not by
		-- the enemy T1 (unchanged rules; now one pass with a log of the gate that stops it).
		do
			local inRange = nil
			for _, enemyHero in pairs(nearbyEnemies) do
				if
					Fu.IsValidHero(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
					and Fu.IsInRange(bot, enemyHero, attackRange)
				then
					inRange = enemyHero
					break
				end
			end
			if inRange ~= nil then
				local fresh, hitting = CreepAggroCounts(bot)
				local hpNeed = Fu.IsCore(bot) and 0.45 or 0.5
				local target, why = nil, nil
				if Fu.GetHP(bot) <= hpNeed then
					why = "hp"
				elseif fresh > 0 or hitting >= 2 then
					why = "creep-aggro"
				else
					for _, enemyHero in pairs(nearbyEnemies) do
						if SafeToHarassHero(enemyHero) and Fu.IsInRange(bot, enemyHero, attackRange) then
							target = enemyHero
							break
						end
					end
					if target == nil then
						why = "tower"
					end
				end
				-- Harass and reset (#71): game 044 skipped 19 of 26 harass chances for creep aggro. A ranged bot over
				-- 60% HP with at most 2 fresh creeps near still takes one hit, then steps back toward its fountain
				-- for 1.2s so the creeps that turned on it lose it (the usual "hit and step back"). Every ranged hero
				-- now (LaneHarassRules.ResetBlock), not only range 400+: game 059's Zeus skipped it twice.
				local noReset = nil
				if target == nil and why == "creep-aggro" then
					noReset = LaneHarassRules.ResetBlock(
						attackRange,
						Fu.GetHP(bot),
						fresh,
						hitting,
						SafeToHarassHero(inRange),
						DotaTime() >= (bot._harassResetNextAt or -999)
					)
					-- Not ahead of our wave, nor with two enemy heroes near (#469, game 183 0:34; lane_reset_gate.lua).
					if noReset == nil then
						noReset = require(GetScriptDirectory() .. "/lib/systems/lane_reset_gate").Block(
							bot,
							botLane,
							allyLaneCreeps
						)
					end
					if noReset == nil then
						target = inRange
						why = "reset"
						bot._harassReset = {
							target = inRange,
							at = GameTime(),
							untilTime = DotaTime() + 2.5,
							from = bot:GetLocation(),
							steps = 0,
							kind = "aggro",
							lane = botLane,
						}
						bot._harassResetNextAt = DotaTime() + 6
					end
				end
				LogHarass(inRange, target, why, fresh, hitting, noReset)
				if target ~= nil then
					-- #386: a ranged plain harass from their side of our creep front is one hit and the walk back
					-- (lane_harass_reset.lua kind=plain); a melee one walks back once it stops (kind=after, below).
					if why == nil then
						local HarassReset = require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset")
						HarassReset.Harassed(bot, target)
						if attackRange > LaneHarassRules.RANGED_ABOVE and bot._harassReset == nil then
							local okNew, reset = pcall(HarassReset.New, bot, target, "plain", botLane)
							bot._harassReset = okNew and reset or nil
						end
					end
					bot:Action_AttackUnit(target, true)
					return
				end
			end
		end
		-- A harass that just stopped with the bot on their side of our creep front: walk back now (#386 kind=after).
		if bot._harassLast ~= nil and bot._harassReset == nil then
			local okAfter, reset =
				pcall(require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset").After, bot, botLane)
			if okAfter and reset ~= nil then
				bot._harassReset = reset
				reset.steps = 1
				reset.hit = true
				pcall(
					require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset").Step,
					bot,
					reset,
					LaneStandOff()
				)
				return
			end
		end
		-- Harassed with no last hit to take and no trade above: step out of the harasser's attack
		-- range + 100 toward our fountain for 1s, then the wait spot below brings us back.
		if bot._harassStepUntil ~= nil and DotaTime() < bot._harassStepUntil then
			bot:Action_MoveToLocation(bot._harassStepTo)
			return
		end
		do
			for _, harasser in pairs(Harassers()) do
				local dist = GetUnitToUnitDistance(bot, harasser)
				if bot:WasRecentlyDamagedByHero(harasser, 1.5) and dist <= harasser:GetAttackRange() + 100 then
					local need = math.max(150, harasser:GetAttackRange() + 150 - dist)
					bot._harassStepUntil = DotaTime() + 1.0
					bot._harassStepTo = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), need)
					LaneLog(
						"[SHy-LANE] t=%.0f %s harass-step by=%s dist=%d step=%d hp=%.2f",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						(string.gsub(harasser:GetUnitName(), "npc_dota_hero_", "")),
						dist,
						need,
						Fu.GetHP(bot)
					)
					bot:Action_MoveToLocation(bot._harassStepTo)
					return
				end
			end
		end
		-- Creep-aggro pull (#71 games 099 / 101 / 108): A-click a visible enemy hero so nearby lane creeps turn on
		-- us, then step back toward our tower for 1.5s so they follow. Melee any role (farm), or short-range when
		-- outranged (LaneTowerRules.AggroPullWhy). HP 60%+, 2+ enemy creeps within 500, wave within 1500 of the
		-- enemy T1, at most one enemy hero within 800, once every 8s.
		if bot._aggroBackUntil ~= nil and DotaTime() < bot._aggroBackUntil then
			bot:Action_MoveToLocation(bot._aggroBackTo)
			return
		end
		local pullWhy = LaneTowerRules.AggroPullWhy(attackRange, Fu.GetHP(bot), furthestEnemyAttackRange)
		-- A ranged laner the enemy creeps drifted onto steps back to range - 50 (lane_walk_spot.lua WaitBack, #71 game
		-- 186). Not while an aggro pull is wanted: that one draws the creeps on purpose.
		if
			pullWhy == nil
			and require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").WaitBack(
				bot,
				attackRange,
				enemyLaneCreeps
			)
		then
			return
		end
		if pullWhy ~= nil and DotaTime() >= (bot._aggroNextAt or -999) then
			-- Creeps within their own acquisition range less a pad (LaneTowerRules.InPullRange), not 500 for all.
			local close = 0
			for _, creep in pairs(enemyLaneCreeps or {}) do
				if
					Fu.IsValid(creep)
					and LaneTowerRules.InPullRange(GetCreepKind(creep), GetUnitToUnitDistance(bot, creep))
				then
					close = close + 1
				end
			end
			local enemyT1 = GetLaneT1(GetOpposingTeam(), botLane)
			local nearTower = enemyT1 ~= nil
				and enemyT1:IsAlive()
				and Fu.IsValid(enemyLaneCreeps[1])
				and GetUnitToUnitDistance(enemyLaneCreeps[1], enemyT1) <= 1500
			local heroesClose = 0
			for _, enemyHero in pairs(nearbyEnemies or {}) do
				if Fu.IsValidHero(enemyHero) and GetUnitToUnitDistance(bot, enemyHero) <= 800 then
					heroesClose = heroesClose + 1
				end
			end
			if close >= 2 and nearTower and heroesClose <= 1 then
				-- The bait (#71): the nearest visible enemy hero within 1000, else the first visible one anywhere (games 071-072:
				-- the first in the list was 7000-16000 away in most pulls). pull-result shows whether a far bait works too.
				local baits, baitDists = {}, {}
				for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
					if
						Fu.IsValidHero(enemyHero)
						and enemyHero:CanBeSeen()
						and not Fu.IsSuspiciousIllusion(enemyHero)
					then
						baits[#baits + 1] = enemyHero
						baitDists[#baitDists + 1] = GetUnitToUnitDistance(bot, enemyHero)
					end
				end
				local baitIndex = LaneTowerRules.PickBait(baitDists)
				local bait = baitIndex ~= nil and baits[baitIndex] or nil
				if bait ~= nil then
					bot._aggroNextAt = DotaTime() + 8
					bot._aggroBackUntil = DotaTime() + 1.5
					bot._aggroBackTo = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 350)
					local baitDist = baitDists[baitIndex]
					local nearCreeps, before, dists = {}, 0, {}
					for _, creep in pairs(enemyLaneCreeps or {}) do
						if
							Fu.IsValid(creep)
							and LaneTowerRules.InPullRange(GetCreepKind(creep), GetUnitToUnitDistance(bot, creep))
						then
							local creepDist = GetUnitToUnitDistance(bot, creep)
							nearCreeps[#nearCreeps + 1] = creep
							dists[#dists + 1] = string.format("%d", creepDist)
							if creep:GetAttackTarget() == bot then
								before = before + 1
							end
						end
					end
					bot._aggroPull = {
						at = DotaTime(),
						creeps = nearCreeps,
						before = before,
						bait = (string.gsub(bait:GetUnitName(), "npc_dota_hero_", "")),
						baitDist = baitDist,
						dists = table.concat(dists, "/"),
					}
					pcall(
						print,
						string.format(
							"[SHy-AGGRO] t=%.0f %s pull why=%s creeps=%d bait=%s bait-dist=%d near=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							pullWhy,
							close,
							(string.gsub(bait:GetUnitName(), "npc_dota_hero_", "")),
							baitDist,
							tostring(baitDist <= LaneTowerRules.BAIT_NEAR)
						)
					)
					pcall(
						print,
						string.format(
							"[SHy-LANE] t=%.0f %s aggro-pull why=%s creeps=%d bait=%s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							pullWhy,
							close,
							(string.gsub(bait:GetUnitName(), "npc_dota_hero_", ""))
						)
					)
					bot:Action_AttackUnit(bait, true)
					return
				end
			end
		end
		-- Step up to a dying creep (#386 item 2, maintainer live game 122; before: only short-range laners, enemy creeps
		-- within 2.5 hits): stand at the attack-range edge of the nearest lane creep under 50% HP (last hit or deny),
		-- not 300 behind the wave, so the hit needs no walk-in; kept out of every visible enemy hero's attack range +
		-- 150. Not next to the enemy tower. lane_lh_prep.lua; [SHy-LANE] lh-prep.
		do
			local _, onBot = CreepAggroCounts(bot)
			local LhPrep = require(GetScriptDirectory() .. "/lib/systems/lane_lh_prep")
			local okPrep, prepped = pcall(LhPrep.Think, bot, {
				attackRange = attackRange,
				damage = bot:GetAttackDamage(),
				enemyCreeps = enemyLaneCreeps,
				allyCreeps = allyLaneCreeps,
				enemyTower = enemyTowers[1],
				enemies = nearbyEnemies,
				inExitZone = InTowerExitZone,
				onBot = onBot,
				lane = botLane,
			})
			if not okPrep and not bot._lhPrepErr then
				bot._lhPrepErr = true
				pcall(
					print,
					string.format("[SHy-LANE] t=%.0f %s lh-prep-error error=%s", DotaTime(), botName, tostring(prepped))
				)
			elseif okPrep and prepped then
				return
			end
		end
		-- Our wave walking out past a ranged laner (#386, live game 179): (range - 100) behind our front creep until the
		-- waves meet, not the lane-front wait spot. lane_follow_front.lua; [SHy-LANE] follow-front.
		do
			local okFollow, followed =
				pcall(require(GetScriptDirectory() .. "/lib/systems/lane_follow_front").Think, bot)
			if okFollow and followed then
				return
			end
		end
		local allyFrontAmount = GetLaneFrontAmount(GetTeam(), botLane, false)
		local enemyFrontAmount = GetLaneFrontAmount(GetOpposingTeam(), botLane, false)
		local standOff = LaneStandOff()
		-- Not inside the enemy tower's range (#71, live game 179: our front at the Dire mid T1 put Sniper's wait spot
		-- inside it, and he flip-flopped between laning and tower-escape). lane_tower_clamp.lua; [SHy-LANE] tower-clamp.
		local TowerClamp = require(GetScriptDirectory() .. "/lib/systems/lane_tower_clamp")
		local waitLocation = TowerClamp.Clamp(bot, GetLaneFrontLocation(GetTeam(), botLane, -standOff))
		if enemyFrontAmount < allyFrontAmount then
			waitLocation = TowerClamp.Clamp(bot, GetLaneFrontLocation(GetOpposingTeam(), botLane, -standOff))
		end
		-- Our wave gone and the bot under our tower (#386): wait there, not at the lane front by the enemy wave.
		do
			local towerHold = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave").TowerHold(bot)
			if towerHold ~= nil then
				waitLocation = towerHold
			end
		end
		if InTowerExitZone(waitLocation) then
			waitLocation = bot._towerExitZone.spot
		end
		-- Stand still once there (#386 item 3: Inner Peace, Meld); a new move only when the spot moves or the bot is
		-- pushed off it. lane_wait_still.lua; [SHy-LANE] wait-still / meld-hold. X.Wait gives the move itself (or none);
		-- the plain move below runs when it fails or for a walk of 800+ (act "far"; with #159 that move takes the
		-- tower detour, which only long walks get).
		local waitOk, waitAct = false, nil
		if nextMoveTime <= DotaTime() then
			waitOk, waitAct = pcall(
				require(GetScriptDirectory() .. "/lib/systems/lane_wait_still").Wait,
				bot,
				waitLocation,
				"wait",
				RandomVector(100),
				false,
				800
			)
		end
		if waitOk and waitAct ~= "far" then
			nextMoveTime = DotaTime() + RandomFloat(0.3, 0.9)
		end
		if DotaTime() >= nextMoveTime then
			bot:Action_MoveToLocation(LaningTowerDetour(waitLocation) or (waitLocation + RandomVector(100)))
			nextMoveTime = DotaTime() + RandomFloat(0.3, 0.9)
		end
	end
end
function PickOneAnnouncer()
	if hasPickedAnnouncer then
		return
	end
	local playerId = bot:GetPlayerID()
	local team = bot:GetTeam()
	local lowestBotId = playerId
	for otherId = 0, 63 do
		if otherId ~= playerId then
			local isBotOk, isBot = pcall(IsPlayerBot, otherId)
			local teamOk, otherTeam = pcall(GetTeamForPlayer, otherId)
			if isBotOk and teamOk and isBot and otherTeam == team and otherId < lowestBotId then
				lowestBotId = otherId
			end
		end
	end
	bot.isAnnouncer = playerId == lowestBotId
	hasPickedAnnouncer = true
end
-- A core leaves a lane pushed into the enemy tower for a camp, or waits at our T1 (#140, maintainer, live game 180: "lane
-- pushed too far should pull core out of lane, like support would pull a camp"). lane_pushed.lua; [SHy-LANE]
-- pushed-out / pushed-in. Wraps Think and GetDesireRaw here (block locals, no new chunk local or global), so their own
-- lines stay as they are.
do
	local LaneThinkBase = Think
	function Think()
		local okPushed, handled = pcall(require(GetScriptDirectory() .. "/lib/systems/lane_pushed").Think, bot, botLane)
		if okPushed and handled then
			return
		end
		if not okPushed and not bot._lanePushedErr then
			bot._lanePushedErr = true
			pcall(print, string.format("[SHy-LANE] t=%.0f pushed-error error=%s", DotaTime(), tostring(handled)))
		end
		LaneThinkBase()
	end
	local LaneDesireBase = GetDesireRaw
	function GetDesireRaw()
		local desire = LaneDesireBase()
		local okHold, held = pcall(require(GetScriptDirectory() .. "/lib/systems/lane_pushed").Desire, bot, desire)
		if okHold and type(held) == "number" then
			return held
		end
		return desire
	end
end
-- No laning spot inside an enemy tower's reach + 150 (maintainer, live game 188: "no waiting spot in dangerous area").
-- Every move and creep attack the laning Think gives (the pushed-lane wrapper above included) passes the danger zone
-- check in lane_danger.lua; [SHy-LANE] tower-clamp-front.
do
	local LaneDanger = require(GetScriptDirectory() .. "/lib/systems/lane_danger")
	LaneDanger.Install(CDOTA_Bot_Script)
	local LaneThinkGuarded = Think
	function Think()
		bot._laneDangerOn = true
		local ok, err = pcall(LaneThinkGuarded)
		bot._laneDangerOn = false
		if not ok then
			error(err, 0)
		end
	end
end
-- One bot per team (the announcer) posts the welcome in team chat. The position lines go first. The language pair
-- follows ChatRules.WELCOME_LANG_AFTER_POS seconds after the team's first one (maintainer 2026-12-07, #382), the
-- version line WELCOME_AFTER_POS seconds after it (or WELCOME_START when none was said). Then
-- the update date, a longer pause, and the two Workshop lines (ChatRules.WELCOME_GAPS). The first two lines say
-- how to switch language with !sp (maintainer 2026-11-28). No !pos hint (2026-11-23). No URL: chat links are not
-- clickable (maintainer, 2026-11-22). TeamMemory keeps the progress per team,
-- so Meepo clones (same player ID as the announcer) don't repeat it; welcomeNext > 1 means the version line was said.
local WELCOME_START = ChatRules.WELCOME_START
local function SayWelcome()
	if not bot.isAnnouncer or GetGameState() ~= GAME_STATE_PRE_GAME then
		return
	end
	local lines = Localization.Get("welcome")
	local team = GetTeam()
	local nextLine = TeamMemory.Get(team, "welcomeNext") or 1
	if type(lines) ~= "table" or nextLine > #lines then
		return
	end
	-- Line 1 (the language pair) waits ChatRules.WELCOME_LANG_AFTER_POS after the position lines, line 3 (the
	-- version) WELCOME_AFTER_POS; the others only their gap (ChatRules.WelcomeLineAt).
	local posSaidAt = TeamMemory.Get(team, "posSaidAt")
	local startAt = ChatRules.WelcomeLineAt(nextLine, posSaidAt)
	if startAt == nil and nextLine == 1 then
		startAt = WELCOME_START
	end
	if startAt ~= nil and DotaTime() < startAt then
		return
	end
	local gap = ChatRules.WelcomeGap(nextLine)
	local saidAt = TeamMemory.Get(team, "welcomeAt")
	if nextLine > 1 and (saidAt == nil or DotaTime() < saidAt + gap) then
		return
	end
	TeamMemory.Set(team, "welcomeNext", nextLine + 1)
	TeamMemory.Set(team, "welcomeAt", DotaTime())
	local versionOk, versionModule = pcall(require, GetScriptDirectory() .. "/customize/version")
	local versionText, dateText = ChatRules.WelcomeVersion(versionOk and versionModule or nil)
	bot:ActionImmediate_Chat(ChatRules.FillWelcomeLine(lines[nextLine], versionText, dateText), false)
	-- One line per welcome line and team (#382): afterPos is the time since the team's first position line.
	print(
		string.format(
			"[SHy-CHAT] t=%.1f %s welcome-line n=%d afterPos=%.1f",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			nextLine,
			type(posSaidAt) == "number" and DotaTime() - posSaidAt or -1
		)
	)
	if nextLine == #lines then
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s welcome lines=%d locale=%s version=%s date=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				#lines,
				tostring(Localization.GetLocale()),
				(string.gsub(versionText, " ", "_")),
				(string.gsub(dateText, " ", "_"))
			)
		)
	end
end
function AnnounceMessages()
	if DotaTime() > 60 then
		return
	end
	pcall(SayWelcome)
	if GetGameMode() ~= GAMEMODE_1V1MID and not hasAnnouncedPositions then
		if DotaTime() >= 0 and humanCount > 0 and botCount > 0 then
			bot:ActionImmediate_Chat(
				Localization.Get("pos_select_closed") .. " (" .. tostring(Fu.GetPosition(bot)) .. ")",
				true
			)
			hasAnnouncedPositions = true
		end
	end
end
-- Hold the desire through short dips while laning (bots/lib/systems/mode_hold.lua). Game 030: the
-- flips left were mostly laning against rune or attack (OD, 4:00: laning 0.56 / rune 0.35, 9 times).
GetDesire = require(GetScriptDirectory() .. "/lib/systems/mode_hold").Wrap(GetDesire, "laning", BOT_MODE_LANING)
if SafeCall then
	local originalGetDesire = GetDesire
	local originalThink = Think
	if originalGetDesire then
		GetDesire = SafeCall(originalGetDesire, 0, "LANING_GetDesire")
	end
	if originalThink then
		Think = SafeCall(originalThink, nil, "LANING_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("laning.GetDesire", GetDesire)
	Think = Perf.Wrap("laning.Think", Think)
end
