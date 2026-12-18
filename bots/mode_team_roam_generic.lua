-- Roam with teammates to gank.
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
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local EnemyRoleEstimation = require(GetScriptDirectory() .. "/lib/hero/enemy_role_estimation")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Item = require(GetScriptDirectory() .. "/lib/systems/item")
local Role = require(GetScriptDirectory() .. "/lib/systems/role")
local SpecialUnits = require(GetScriptDirectory() .. "/lib/hero/special_units")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local HuntTrace = require(GetScriptDirectory() .. "/lib/systems/hunt_trace")
local RoamRules = require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
local LastHitOverlay = require(GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
local TeamRoam = {}
TeamRoam.Difficulty = require(GetScriptDirectory() .. "/lib/systems/difficulty_hooks")
local team = GetTeam()
local engageTarget = nil
local isAttackingTowerCreep, towerCreepTarget = false, nil
local towerCreepStartTime, towerCreepDuration = 0, 0
local spareDuration = 15
local roleInitialized, isSupport, isCore, isPvNMode = false, false, false, false
local hasSpecialUnitTarget = false
local lastIdleCheckTime, isIdle = -1, false
local isHelpingAlly, isHelpingCore = false, false
local alliesNear, enemiesNear
local isAvoidingTower = false
local towerAvoidLocation = nil
local towerAvoidUntil = 0
local towerAvoidDuration = 3
local itemToPickUp = nil
local minPickupItemCost = 200
-- With enemy heroes at our Ancient, only Roshan items (the Aegis, an item put aside for it) this close still pull a
-- bot into team roam (Item.RoshanDropDesire maxRange): the claimer at the pit, not one walking in from afar.
local ROSH_DROP_RANGE_BASE_THREAT = 1500
local ignoredItems, pickupAttempts = {}, 0
local lastItemScanTime = -90
local lastCheeseSwapTime = -90
local lastClaritySwapTime = -90
local lastFlaskSwapTime = -90
local lastRefresherShardSwapTime = -90
local lastMoonShardSwapTime = -90
local lastSellCheckTime = 0
local shouldAvoidEffects = false
local isEscapingTower = false
local towerEscapeUntil = 0
local towerEscapeDuration = 2
local towerEscapeLocation = nil
-- The hit team roam offers the last-hit overlay this think (#165): the snipe, or a hunt on a creep.
local offerUnit, offerDesire, offerWhy = nil, 0, nil
-- A snipe that wins team roam as a mode (a Valve-run active mode, RoamRules.SnipePath): Think hits it. snipeModeWin:
-- this think's desire came from it, so team roam keeps that path on its next think instead of flipping back.
local snipeCreep, snipeModeWin, snipeWinLast = nil, false, false
-- The hero / courier hunt that set team roam's desire last think, and when it started (exit rules while team roam
-- runs: RoamRules.HuntExitWhy). roamNoHold: this think's desire must not be bridged by mode_hold (a hunt that ended
-- on purpose, a special unit cut below retreat).
local huntTarget, huntStartAt, huntStartDist = nil, -90, 0
local roamNoHold = false
local engageTargetHoldTime = 1.2
local engageTargetLockedUntil = -90
local function setEngageTarget(target)
	if target == nil then
		return
	end
	if engageTarget ~= nil and engageTarget ~= target and DotaTime() < engageTargetLockedUntil then
		return
	end
	engageTarget = target
	bot:SetTarget(target)
	engageTargetLockedUntil = DotaTime() + engageTargetHoldTime
end
-- Drop sticky chase when outnumbered / alone after enemy backup arrives.
local function ShouldAbortStickyEngage(bot, target)
	if not Fu.IsValidHero(target) then
		return true
	end
	-- Finish a one-hit kill even when more enemies are nearby.
	if Fu.ShouldFinishCommittedKill(bot, target) then
		return false
	end
	local allies = Fu.GetAllyCount(bot, 1400)
	local enemies = Fu.GetEnemyCount(bot, 1400)
	local lastSeen = Fu.GetLastSeenEnemiesNearLoc and Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 2000) or {}
	local pressure = math.max(enemies, #lastSeen)
	if allies <= 1 and pressure >= 2 then
		return true
	end
	if pressure >= allies + 1 and not Fu.WeAreStronger(bot, 1400) then
		return true
	end
	return false
end
local function ClearEngageTarget()
	engageTarget = nil
	engageTargetLockedUntil = -90
	bot:SetTarget(nil)
end
local function adjustDesire(desire)
	return RoamRules.AdjustDesire(desire, Fu.IsPushing(bot), Fu.IsInLaningPhase())
end
-- #185: the Tombstone priority (close, nearly dead, or allies in its radius) stays above attack mode (0.95); the
-- laning cap (0.72) and the push cap (0.5) would put it under again (game 065: `special-unit,raw=0.95,cap=lane`).
-- A wrapper, so the caps above stay as they are (#165 rewrites them).
do
	local cappedDesire = adjustDesire
	adjustDesire = function(desire)
		if hasSpecialUnitTarget and bot._tombstonePriority then
			return desire
		end
		return cappedDesire(desire)
	end
end
-- Diagnostics (#165, mode flip-flops): the rule that set this think's desire. Assigned before each return of
-- GetDesire / GetDesireHelper; read only by RoamTrace, never by a decision.
local roamWhy = "none"
-- What a hunt rule (CarryFindTarget / SupportFindTarget) is after: mostly creeps, not heroes.
local function HuntKind(target)
	if target:IsHero() then
		return target:GetTeam() == team and "ally" or "hero"
	end
	if target:IsCourier() then
		return "courier"
	end
	if target:IsBuilding() then
		return "building"
	end
	if target:GetTeam() == team then
		return "deny"
	end
	if target:GetTeam() == TEAM_NEUTRAL then
		return "neutral"
	end
	return "lane"
end
local function HuntWhy(prefix, target)
	local okK, kind = pcall(HuntKind, target)
	return prefix .. "/" .. (okK and kind or "?")
end
-- Every think: the rule, raw and capped desire for [SHy-FLIP] (bot._roam*, latched while another mode runs, so the
-- values are the ones team roam won with), the per-minute [SHy-ROAMSTAT] line and the [SHy-HUNT] trace.
local function RoamTrace(raw, final)
	local now = DotaTime()
	local activeMode = bot:GetActiveMode()
	local roamActive = activeMode == BOT_MODE_TEAM_ROAM
	-- Step tells activations by this name: never rely on the BOT_MODE_* scan for team roam itself.
	local modeName = roamActive and "team_roam" or RoamStats.ModeName(activeMode)
	if HuntTrace.IsTraced(botName) then
		local okH, errH = pcall(HuntTrace.Tick, bot, modeName)
		if not okH and not bot._huntTraceErr then
			bot._huntTraceErr = true
			print(string.format("[SHy-HUNT] t=%.0f %s error=%s", now, botName, tostring(errH)))
		end
	end
	local cap = RoamStats.CapLabel(raw, final)
	if not roamActive then
		bot._roamWhy, bot._roamRaw, bot._roamDes, bot._roamCap, bot._roamMode = roamWhy, raw, final, cap, modeName
	end
	local stats = bot._roamStats
	if stats == nil then
		stats = RoamStats.New()
		bot._roamStats = stats
	end
	local targetValid = roamActive
		and engageTarget ~= nil
		and Fu.IsValid(engageTarget)
		and TeamRoam.CanBeAttacked(engageTarget)
	local line = RoamStats.Step(stats, now, modeName, roamWhy, cap, bot:GetLastHits() + bot:GetDenies(), targetValid)
	if line ~= nil then
		print(string.format("[SHy-ROAMSTAT] t=%.0f %s %s", now, (string.gsub(botName, "npc_dota_hero_", "")), line))
	end
end
-- Returns final unchanged; the diagnostics cannot change it (pcall).
local function RoamDone(raw, final)
	local okT, errT = pcall(RoamTrace, raw, final)
	-- A broken trace prints once per bot instead of leaving no ROAMSTAT line and no clue.
	if not okT and not bot._roamTraceErr then
		bot._roamTraceErr = true
		pcall(print, string.format("[SHy-ROAMSTAT] t=%.0f %s error=%s", DotaTime(), botName, tostring(errT)))
	end
	return final
end
function GetDesire()
	roamWhy = "none"
	roamNoHold = false
	-- The enemy hero this think's desire is for (help-core, help-ally, a hero hunt), else nil: Smoke reads it (#15).
	bot._roamHeroTarget = nil
	offerUnit, offerDesire, offerWhy = nil, 0, nil
	LastHitOverlay.Offer(bot, nil)
	snipeWinLast, snipeModeWin, snipeCreep = snipeModeWin, false, nil
	local botMode = bot:GetActiveMode()
	if
		DotaTime() > 0
		and (
			botMode == BOT_MODE_ITEM
			or BOT_MODE_WISDOM_SHRINE and botMode == BOT_MODE_WISDOM_SHRINE
			or BOT_MODE_LOTUS_POOL and botMode == BOT_MODE_LOTUS_POOL
		)
	then
		if bot._stuckModeTime == nil then
			bot._stuckModeTime = DotaTime()
		end
		if DotaTime() - bot._stuckModeTime > 5 then
			if not bot._stuckUnsticking then
				local traceOk, trace = pcall(require, GetScriptDirectory() .. "/lib/systems/match_trace")
				if traceOk and trace.Event then
					trace.Event(bot, "stuck", "held item/shrine/lotus mode for 5s, leaving it")
				end
			end
			bot._stuckUnsticking = true
			roamWhy = "stuck-unstick"
			local enemyHeroes = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
			if #enemyHeroes > 0 then
				return RoamDone(0.85, 0.85)
			end
			return RoamDone(0.8, 0.8)
		end
	else
		bot._stuckModeTime = nil
		bot._stuckUnsticking = false
	end
	-- A stalled visit of Valve's watcher mode (#111, bots/lib/systems/watcher_native.lua): above the watcher mode for a
	-- bounded walk back to the lane front, like the item / shrine unstick above (it ends itself on death or danger).
	do
		local rescueDesire, rescueEnded =
			require(GetScriptDirectory() .. "/lib/systems/watcher_native").RescueDesire(bot)
		if rescueDesire > 0 then
			roamWhy = "watcher-rescue"
			return RoamDone(rescueDesire, rescueDesire)
		end
		roamNoHold = rescueEnded
	end
	if ShouldSkipBotThink(GetBot()) then
		roamWhy = "skip"
		return RoamDone(0, 0)
	end
	if Fu.GetEnemiesAroundAncient(bot, 3200) > 0 then
		-- The Roshan items close by still count (#15, game 085, 59:00: with this gate first, nobody went for the Aegis
		-- or kept away from it, and Valve's item mode gave it to the nearest hero instead of the claimer).
		local dropDesire = Item.RoshanDropDesire(bot, ROSH_DROP_RANGE_BASE_THREAT)
		if dropDesire > 0 then
			roamWhy = "rosh-drop"
			if DotaTime() >= (bot._roshThreatLogAt or -99) then
				bot._roshThreatLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-ROSH] t=%.0f %s drop-under-threat desire=%.2f mode=%d",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						dropDesire,
						bot:GetActiveMode() or -1
					)
				)
			end
			return RoamDone(dropDesire, dropDesire)
		end
		roamWhy = "ancient-threat"
		return RoamDone(BOT_MODE_DESIRE_NONE, BOT_MODE_DESIRE_NONE)
	end
	if bot:WasRecentlyDamagedByTower(3.0) then
		local enemyAncient = GetAncient(GetOpposingTeam())
		if enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) < 3000 then
			roamWhy = "enemy-ancient-tower"
			return RoamDone(BOT_MODE_DESIRE_NONE, BOT_MODE_DESIRE_NONE)
		end
	end
	local desire = GetDesireHelper()
	if roamWhy == "rosh-drop" then
		-- Not cut by the push / laning caps: in a push mode right after Roshan 0.97 became 0.5, below Valve's
		-- item mode, and another hero picked the Aegis up (#15).
		return RoamDone(desire, desire)
	end
	if offerUnit ~= nil then
		LastHitOverlay.Offer(bot, offerUnit, adjustDesire(offerDesire), offerWhy)
	end
	-- Difficulty (#232): hero hunts off on Passive / Easy, careful on Medium; no help fights on Passive.
	desire, roamWhy = TeamRoam.Difficulty.GateRoam(
		bot,
		desire,
		roamWhy,
		engageTarget,
		alliesNear and #alliesNear or 0,
		enemiesNear and #enemiesNear or 0
	)
	return RoamDone(desire, adjustDesire(desire))
end
-- [SHy-ROAM] hunt-end: a hero / courier hunt that ran as team roam stopped (RoamRules.HuntExitWhy, or the hunt found
-- nothing / only a creep). Its desire drops at once (no mode_hold bridge: Think would have nothing to do).
local function EndHunt(why, target)
	roamWhy = "hunt-end/" .. why
	roamNoHold = true
	engageTarget = nil
	if DotaTime() >= (bot._huntEndLogAt or -99) then
		bot._huntEndLogAt = DotaTime() + 5
		local okN, targetName = pcall(function()
			return target:GetUnitName()
		end)
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s hunt-end why=%s target=%s lasted=%.1f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				okN and tostring(targetName) or "?",
				DotaTime() - huntStartAt
			)
		)
	end
end
-- Retreat's desire from its last think (mode_retreat_generic.lua publishes it), or nil.
local function RetreatDesireNow()
	local last = bot._retreatFinalDesire
	if last == nil or DotaTime() - last.t > 1 then
		return nil
	end
	return last.d
end
function GetDesireHelper()
	local hpRatio = Fu.GetHP(bot)
	isAvoidingTower = false
	hasSpecialUnitTarget = false
	local runningHunt = huntTarget
	huntTarget = nil
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not string.find(botName, "hero")
		or bot:IsIllusion()
	then
		roamWhy = "skip"
		return BOT_MODE_DESIRE_NONE
	end
	local dropDesire = Item.RoshanDropDesire(bot)
	if dropDesire > 0 then
		roamWhy = "rosh-drop"
		return dropDesire
	end
	if Fu.IsInLaningPhase() then
		if DotaTime() < towerAvoidUntil and towerAvoidLocation ~= nil then
			isAvoidingTower = true
			roamWhy = "tower-avoid"
			return bot:GetActiveModeDesire() + 0.05
		end
		if bot:GetActiveMode() == BOT_MODE_WATCHER then
			local enemyTowers = bot:GetNearbyTowers(1000, true)
			if Fu.IsValidBuilding(enemyTowers[1]) then
				local towerDistance = GetUnitToUnitDistance(bot, enemyTowers[1])
				if towerDistance < 1200 then
					isAvoidingTower = true
					towerAvoidLocation = Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), 1200)
					towerAvoidUntil = DotaTime() + towerAvoidDuration
					roamWhy = "tower-avoid"
					return bot:GetActiveModeDesire() + 0.05
				end
			end
		end
	end
	Utils.SetFrameProcessTime(bot)
	EnemyRoleEstimation.UpdateEnemyHeroPositions()
	shouldAvoidEffects = false
	bot.laneToPush = Fu.GetMostPushLaneDesire()
	bot.laneToDefend = Fu.GetMostDefendLaneDesire()
	if DotaTime() - lastIdleCheckTime >= 1 or isIdle then
		isIdle = Fu.CheckBotIdleState()
		lastIdleCheckTime = DotaTime()
	end
	if not roleInitialized then
		roleInitialized = true
		isPvNMode = Fu.Role.IsPvNMode()
		isCore = Fu.IsCore(bot)
		isSupport = not isCore
	end
	ItemOpsDesire()
	-- Laning phase: cover a nearby ally an enemy hero engages (#228, bots/lib/systems/lane_cover.lua; it returns 0 after
	-- the laning phase and ends a running cover there). help-core and help-ally below run only after it.
	do
		local LaneCover = require(GetScriptDirectory() .. "/lib/systems/lane_cover")
		local okCover, coverDesire, coverTarget = pcall(LaneCover.Desire, bot)
		if okCover and type(coverDesire) == "number" and coverDesire > 0 and Fu.IsValidHero(coverTarget) then
			if ShouldAbortStickyEngage(bot, coverTarget) then
				-- Think would drop the target and stand still at this desire.
				LaneCover.End(bot, "outnumbered")
			else
				isEscapingTower, isAttackingTowerCreep, towerCreepStartTime = false, false, 0
				setEngageTarget(coverTarget)
				engageTarget = coverTarget
				roamWhy = "lane-cover"
				return coverDesire
			end
		end
		if not okCover and not bot._laneCoverErr then
			bot._laneCoverErr = true
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s lane-cover-error err=%s",
					DotaTime(),
					botName,
					tostring(coverDesire)
				)
			)
		end
	end
	local helpTarget
	if not Fu.IsInLaningPhase() then
		helpTarget, isHelpingCore = TeamRoam.ConsiderHelpWhenCoreIsTargeted()
		-- Not deeper into their half while the window-end withdraw walks this bot home (game 131 fix).
		if isHelpingCore and Fu.IsValidHero(helpTarget) and TeamRoam.HelpCoreBlockedAfterWindow(helpTarget) then
			isHelpingCore = false
			-- No mode_hold bridge of a running help-core over the walk home.
			roamNoHold = true
		end
		if isHelpingCore and Fu.IsValidHero(helpTarget) then
			local distance = GetUnitToUnitDistance(bot, helpTarget)
			if distance < 3000 or Fu.GetHP(helpTarget) < 0.3 then
				setEngageTarget(helpTarget)
				engageTarget = helpTarget
				bot._roamHeroTarget = helpTarget
				local maxDesire = RemapValClamped(distance, 1000, 4000, 0.85, 0.4)
				roamWhy = "help-core"
				local helpDesire = RemapValClamped(hpRatio, 0.25, 0.7, BOT_MODE_DESIRE_NONE, maxDesire)
				-- #165 (game 188): a help that team roam already runs is kept (it used to switch itself off here).
				if bot:GetActiveMode() == BOT_MODE_TEAM_ROAM and DotaTime() >= (bot._helpCoreKeepLogAt or -99) then
					bot._helpCoreKeepLogAt = DotaTime() + 5
					local targetName = string.gsub(helpTarget:GetUnitName(), "npc_dota_hero_", "")
					pcall(
						print,
						string.format(
							"[SHy-ROAM] t=%.0f %s help-core-keep target=%s dist=%.0f desire=%.2f hp=%.2f",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							targetName,
							distance,
							helpDesire,
							hpRatio
						)
					)
				end
				return helpDesire
			end
		end
	end
	alliesNear = Fu.GetAlliesNearLoc(bot:GetLocation(), 2200)
	enemiesNear = Fu.GetEnemiesNearLoc(bot:GetLocation(), 2000)
	if not Fu.IsInLaningPhase() then
		helpTarget, isHelpingAlly = ConsiderHelpAlly()
		if isHelpingAlly then
			setEngageTarget(helpTarget)
			engageTarget = helpTarget
			bot._roamHeroTarget = helpTarget
			roamWhy = "help-ally"
			return RemapValClamped(hpRatio, 0.3, 0.7, BOT_MODE_DESIRE_NONE, 0.4)
		end
	end
	isEscapingTower = false
	if Fu.IsLaning(bot) then
		if DotaTime() < towerEscapeUntil and towerEscapeLocation ~= nil then
			isEscapingTower = true
			roamWhy = "tower-escape"
			return 0.7
		end
		local enemyTowers = bot:GetNearbyTowers(900, true)
		if Fu.IsValidBuilding(enemyTowers[1]) then
			local towerTarget = enemyTowers[1]:GetAttackTarget()
			local allyCreeps = bot:GetNearbyLaneCreeps(900, false)
			local properTarget = Fu.GetProperTarget(bot)
			if
				towerTarget == bot
				or #allyCreeps == 0
					and (bot:WasRecentlyDamagedByTower(2.0) or Fu.IsValidHero(properTarget) and Fu.IsRecklesslyDivingTower(
						bot,
						properTarget
					))
			then
				isEscapingTower = true
				towerEscapeLocation = Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), 1200)
				towerEscapeUntil = DotaTime() + towerEscapeDuration
				roamWhy = "tower-escape"
				return 0.7
			end
		end
	end
	-- The snipe no longer wins team roam as a mode (#165): it is offered to the last-hit overlay at its old desire
	-- (1.50, cut like team roam's own), which hits only where that desire beats the active mode, and holds the mode's
	-- Think until the hit. Team roam's other rules below still decide its own desire. A Valve-run mode (defend,
	-- Valve's attack mode, ...) cannot be held from Lua: there the snipe wins team roam as a mode as before (game 064:
	-- 1/23 overlay snipes got the hit in attack mode, 39/53 as a mode in game 063). No snipe during a hunting
	-- spell's trace or next to an enemy hero in a fight (RoamRules.SnipePath).
	if hpRatio > 0.3 then
		local lastHitCreep = TeamRoam.GetLastHitCreep()
		if Fu.IsValid(lastHitCreep) and Fu.CanBeAttacked(lastHitCreep) then
			local why = TeamRoam.LastHitWithdrawWhy(lastHitCreep)
			-- No snipe while a tower hold is on and not paused (mode_retreat_generic.lua TowerHoldCheck): game 069,
			-- t=748-751, Alchemist's snipe (1.50) beat the hold's retreat (1.10) twice at Dire's mid T1.
			local towerHold = bot._towerChaseHold
			if why == nil and towerHold ~= nil and not towerHold.paused then
				why = "tower-hold"
			end
			local path = nil
			-- Enemy lane creeps hitting the bot (RoamRules.CreepAggroWhy, #165 game 078: Winter Wyvern held on snipes
			-- with 2 creeps on her): no snipe, neither through the overlay nor as a mode; the active mode and the kite
			-- step act. [SHy-ROAM] snipe-skip why=creep-aggro at=offer.
			local aggro = LastHitOverlay.CreepAggro(bot)
			if why == nil and aggro.on then
				LastHitOverlay.LogAggroSkip(bot, "offer", "snipe", aggro)
				why = "creep-aggro"
			elseif why == nil then
				local activeMode = bot:GetActiveMode()
				local modeName = activeMode == BOT_MODE_TEAM_ROAM and "team_roam" or RoamStats.ModeName(activeMode)
				path = RoamRules.SnipePath(
					LastHitOverlay.ModeHoldable(bot),
					LastHitOverlay.FightingHero(bot),
					bot._huntTrace ~= nil or bot:HasModifier("modifier_spirit_breaker_charge_of_darkness"),
					snipeWinLast and activeMode == BOT_MODE_TEAM_ROAM
				)
				if path ~= "overlay" and DotaTime() >= (bot._roamSnipePathLogAt or -999) then
					bot._roamSnipePathLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-ROAM] t=%.0f %s snipe-path path=%s mode=%s fight=%s hunting=%s",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							path,
							modeName,
							tostring(LastHitOverlay.FightingHero(bot)),
							tostring(bot._huntTrace ~= nil)
						)
					)
				end
			end
			if path == "overlay" then
				offerUnit, offerDesire, offerWhy = lastHitCreep, BOT_DESIRE_OVERRIDE * 1.5, "snipe"
			elseif path == "mode" then
				snipeCreep = lastHitCreep
				snipeModeWin = true
				roamWhy = "snipe"
				return BOT_DESIRE_OVERRIDE * 1.5
			elseif path == "none" then
				roamWhy = "snipe-none"
			elseif why == "creep-aggro" then
				roamWhy = "snipe-aggro"
			elseif DotaTime() >= (bot._roamLastHitSkipLogAt or -999) then
				bot._roamLastHitSkipLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-ROAM] t=%.0f %s last-hit-skip why=%s creep=%.0f,%.0f",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						why,
						lastHitCreep:GetLocation().x,
						lastHitCreep:GetLocation().y
					)
				)
			end
		end
	end
	if not bot:IsAlive() or bot:GetCurrentActionType() == BOT_ACTION_TYPE_DELAY then
		roamWhy = "action-delay"
		return BOT_MODE_DESIRE_NONE
	end
	if botName == "npc_dota_hero_lone_druid" or bot.isBear and botName == "npc_dota_hero_lone_druid_bear" then
		-- [SHy-LD] handoff step=pickup|repick|gone: what became of each item Lone Druid dropped for the bear (#341).
		Item.LdHandoff().Watch(bot)
		local loneDruid = Utils.GetLoneDruid(bot)
		local bearItemsMap = loneDruid and loneDruid.bearItemsMap
		if
			bearItemsMap
			and loneDruid.hero
			and loneDruid.bear
			and Fu.IsValidHero(loneDruid.hero)
			and loneDruid.hero:IsAlive()
			and Fu.IsValidHero(loneDruid.bear)
			and loneDruid.bear:IsAlive()
			and bot:DistanceFromFountain() > 3000
		then
			local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
			if #enemyHeroes == 0 and not Fu.IsInTeamFight(bot, 1200) then
				local hasItemToTransfer = false
				for slot = 0, 8 do
					local item = loneDruid.hero:GetItemInSlot(slot)
					if
						item ~= nil
						and bearItemsMap[item:GetName()]
						and loneDruid.bear:FindItemSlot(item:GetName()) < 0
					then
						hasItemToTransfer = true
						break
					end
				end
				if not hasItemToTransfer then
					-- Only a bear item waits for the bear (#341: any other drop of Lone Druid's held both here).
					for _, droppedItem in pairs(GetDroppedItemList()) do
						if
							droppedItem
							and droppedItem.item
							and droppedItem.owner == loneDruid.hero
							and bearItemsMap[droppedItem.item:GetName()]
							and loneDruid.bear:FindItemSlot(droppedItem.item:GetName()) < 0
						then
							hasItemToTransfer = true
							break
						end
					end
				end
				if hasItemToTransfer then
					bot._ldItemTransfer = true
					roamWhy = "ld-transfer"
					return 0.6
				end
			end
		end
		bot._ldItemTransfer = false
	end
	if bot.isBear or botName == "npc_dota_hero_lone_druid_bear" then
		bot._bearFollowHero = false
		local loneDruid = Utils.GetLoneDruid(bot)
		local hasScepter = bot:HasModifier("modifier_item_ultimate_scepter_consumed")
			or bot:FindItemSlot("item_ultimate_scepter") >= 0
		if
			not loneDruid
			or not loneDruid.hero
			or not Fu.IsValidHero(loneDruid.hero)
			or not loneDruid.hero:IsAlive()
		then
		elseif hasScepter then
			local bearItemsMap = loneDruid.bearItemsMap
			local hasItemToTransfer = false
			if bearItemsMap then
				for slot = 0, 8 do
					local item = loneDruid.hero:GetItemInSlot(slot)
					if item ~= nil and bearItemsMap[item:GetName()] and bot:FindItemSlot(item:GetName()) < 0 then
						hasItemToTransfer = true
						break
					end
				end
			end
			if hasItemToTransfer then
				local heroDistance = GetUnitToUnitDistance(bot, loneDruid.hero)
				if heroDistance > 700 then
					bot._bearFollowHero = true
					roamWhy = "bear-follow"
					return 0.5
				end
			end
		else
			local heroDistance = GetUnitToUnitDistance(bot, loneDruid.hero)
			local bearHp = Fu.GetHP(bot)
			if bearHp < 0.3 then
				bot._bearFollowHero = false
			elseif heroDistance > 990 then
				bot._bearFollowHero = true
				roamWhy = "bear-follow"
				return 0.6
			end
			local heroMode = loneDruid.hero:GetActiveMode()
			if
				(
					heroMode == BOT_MODE_FARM
					or heroMode == BOT_MODE_ROSHAN
					or heroMode == BOT_MODE_SIDE_SHOP
					or heroMode == BOT_MODE_WATCHER
				) and heroDistance > 700
			then
				bot._bearFollowHero = true
				roamWhy = "bear-follow"
				return 0.5
			end
		end
	end
	local specialUnitDesire = SpecialUnits.GetDesire(bot)
	if specialUnitDesire > 0 then
		hasSpecialUnitTarget = true
		roamWhy = "special-unit"
		-- Deward / serpent-escape / high-priority specials: keep desire even if HP isn't full.
		local desire = specialUnitDesire
		if specialUnitDesire < 0.95 then
			desire = RemapValClamped(hpRatio, 0.1, 0.8, BOT_MODE_DESIRE_NONE, specialUnitDesire)
		end
		-- Outnumbered: never above retreat (game 063, 15:38: Zeus left a hard retreat for a special unit at 0.96).
		local retreatDesire = RetreatDesireNow()
		-- Exempt: the serpent ward escape, and a priority Tombstone a few hits from dying while the bot is healthy
		-- (RoamRules).
		local exemptWhy =
			RoamRules.SpecialUnitCapExempt(bot._specialUnitWhy, bot._tombstonePriority, hpRatio, bot._tombstoneHitsLeft)
		local capped, cut = RoamRules.SpecialUnitCap(desire, #alliesNear, #enemiesNear, retreatDesire, exemptWhy ~= nil)
		if
			exemptWhy == "tombstone"
			and #alliesNear < #enemiesNear
			and DotaTime() >= (bot._specialExemptLogAt or -99)
		then
			bot._specialExemptLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s special-unit-cap-exempt why=tombstone hits-left=%d desire=%.2f retreat=%.2f allies=%d enemies=%d hp=%.2f",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot._tombstoneHitsLeft or -1,
					desire,
					retreatDesire or -1,
					#alliesNear,
					#enemiesNear,
					hpRatio
				)
			)
		end
		if cut then
			roamWhy = "special-unit-capped"
			roamNoHold = true
			if DotaTime() >= (bot._specialCapLogAt or -99) then
				bot._specialCapLogAt = DotaTime() + 5
				local unit = bot.special_unit_target
				pcall(
					print,
					string.format(
						"[SHy-ROAM] t=%.0f %s special-unit-capped why=outnumbered desire=%.2f cap=%.2f retreat=%.2f allies=%d enemies=%d unit=%s hp=%.2f",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						desire,
						capped,
						retreatDesire,
						#alliesNear,
						#enemiesNear,
						Fu.IsValid(unit) and unit:GetUnitName() or "?",
						hpRatio
					)
				)
			end
		end
		return capped
	end
	if Fu.IsInLaningPhase() and bot:HasModifier("modifier_warlock_upheaval") then
		shouldAvoidEffects = true
		roamWhy = "avoid-effects"
		return BOT_ACTION_DESIRE_VERYHIGH + 0.1
	end
	if HasModifierThatNeedToAvoidEffects() then
		shouldAvoidEffects = true
		roamWhy = "avoid-effects"
		return RemapValClamped(hpRatio, 0.3, 1, BOT_ACTION_DESIRE_VERYHIGH, BOT_ACTION_DESIRE_NONE)
	end
	-- Pick-off (#350): a core in farm leaves its camp (or its cleared lane) for a lone enemy hero it beats 1-v-1.
	-- Before the mode gate below: it starts from farm / laning and keeps running as team roam (TeamRoam.PickOff).
	local pickOffDesire = TeamRoam.PickOff(hpRatio)
	if pickOffDesire ~= nil then
		return pickOffDesire
	end
	-- A hero / courier hunt that won team roam keeps running while team roam is the active mode, until an exit rule
	-- (#165: the gate below does not list team roam, so it used to switch the hunt off on its first think).
	local keepHunt = false
	-- Laning mode is not in the gate below: a courier the lane rule allows opens it (#165, game 067).
	local laneCourier = nil
	if bot:GetActiveMode() == BOT_MODE_LANING and #alliesNear >= #enemiesNear then
		laneCourier = TeamRoam.CourierHunt(bot, math.min(bot:GetAttackRange() + 50, 1200), bot:GetLevel(), hpRatio)
	end
	if runningHunt ~= nil and bot:GetActiveMode() == BOT_MODE_TEAM_ROAM then
		local valid = Fu.IsValid(runningHunt) and TeamRoam.CanBeAttacked(runningHunt)
		-- #482: a hunt on Wraith King ends when he turns into his Wraith (he dies when it ends; damage is wasted).
		if valid and Fu.IsDamageWasted(runningHunt) then
			require(GetScriptDirectory() .. "/lib/systems/wraith_rules").LogSkip(
				bot:GetUnitName(),
				"hunt",
				"running=yes"
			)
			valid = false
		end
		local exitWhy = RoamRules.HuntExitWhy(
			valid,
			valid and GetUnitToUnitDistance(bot, runningHunt) or 0,
			RoamRules.HuntKeepRange(bot:GetAttackRange(), huntStartDist),
			#alliesNear,
			#enemiesNear
		)
		if exitWhy ~= nil then
			EndHunt(exitWhy, runningHunt)
			return BOT_ACTION_DESIRE_NONE
		end
		keepHunt = true
	end
	if
		not keepHunt
		and laneCourier == nil
		and not Fu.IsFarming(bot)
		and not Fu.IsPushing(bot)
		and not Fu.IsDefending(bot)
		and not Fu.IsDoingRoshan(bot)
		and not Fu.IsDoingTormentor(bot)
		and bot:GetActiveMode() ~= BOT_MODE_RUNE
		and bot:GetActiveMode() ~= BOT_MODE_SECRET_SHOP
		and bot:GetActiveMode() ~= BOT_MODE_OUTPOST
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and bot:GetActiveMode() ~= BOT_MODE_ATTACK
		and bot:GetActiveMode() ~= BOT_MODE_DEFEND_ALLY
		and bot:GetActiveMode() ~= BOT_MODE_ROAM
	then
		-- Team roam itself is not in this list: only a running hero / courier hunt passes while it is active (above).
		roamWhy = "gate-off"
		return BOT_ACTION_DESIRE_NONE
	elseif #alliesNear >= #enemiesNear then
		local maxDesire = BOT_MODE_DESIRE_VERYHIGH + 0.04
		local attackTarget, targetDesire, prefix = nil, 0, nil
		if isCore then
			attackTarget, targetDesire = TeamRoam.CarryFindTarget()
			prefix = "hunt-carry"
		end
		if attackTarget == nil and isSupport then
			attackTarget, targetDesire = TeamRoam.SupportFindTarget()
			prefix = "hunt-support"
		end
		-- #482: no hunt on an enemy Wraith King in his Wraith form (disables still go out from the hero's own rules).
		if attackTarget ~= nil and Fu.IsDamageWasted(attackTarget) then
			require(GetScriptDirectory() .. "/lib/systems/wraith_rules").LogSkip(
				bot:GetUnitName(),
				"hunt",
				"rule=" .. tostring(prefix)
			)
			attackTarget = nil
		end
		if attackTarget ~= nil then
			local clampedDesire =
				Clamp(RemapValClamped(hpRatio, 0, 0.4, BOT_MODE_DESIRE_NONE, targetDesire), 0, maxDesire)
			local okK, kind = pcall(HuntKind, attackTarget)
			if okK and RoamRules.HuntNeedsMode(kind) then
				engageTarget = attackTarget
				bot:SetTarget(attackTarget)
				bot._roamHeroTarget = kind == "hero" and attackTarget or nil
				roamWhy = HuntWhy(prefix, attackTarget)
				if attackTarget ~= runningHunt then
					huntStartAt = DotaTime()
					huntStartDist = GetUnitToUnitDistance(bot, attackTarget)
				end
				huntTarget = attackTarget
				return clampedDesire
			end
			-- A creep, a deny, a tower: one hit next to the bot, by the last-hit overlay, without a mode change. The
			-- snipe (checked above) goes first. Not in a Valve-run mode (defend, Valve's attack mode): the overlay cannot
			-- hold its Think, and winning team roam for it was the old one-think flip.
			if not LastHitOverlay.ModeHoldable(bot) then
				roamWhy = "valve-mode-" .. HuntWhy(prefix, attackTarget)
			else
				if offerUnit == nil then
					offerUnit, offerDesire, offerWhy = attackTarget, clampedDesire, HuntWhy(prefix, attackTarget)
				end
				roamWhy = "overlay-" .. HuntWhy(prefix, attackTarget)
			end
			if keepHunt then
				EndHunt("to-creep", runningHunt)
			end
			return BOT_ACTION_DESIRE_NONE
		end
		if keepHunt then
			EndHunt("no-target", runningHunt)
			return BOT_ACTION_DESIRE_NONE
		end
		if bot:IsAlive() and bot:DistanceFromFountain() > 4600 then
			if
				towerCreepStartTime ~= 0
				and TeamRoam.IsValid(towerCreepTarget)
				and DotaTime() < towerCreepStartTime + towerCreepDuration
			then
				roamWhy = "tower-creep"
				return BOT_MODE_DESIRE_VERYHIGH
			else
				towerCreepStartTime, isAttackingTowerCreep = 0, false
			end
			towerCreepDuration, towerCreepTarget = TeamRoam.ShouldAttackTowerCreep(bot)
			if towerCreepDuration ~= 0 and towerCreepTarget ~= nil then
				if towerCreepStartTime == 0 then
					towerCreepStartTime = DotaTime()
					isAttackingTowerCreep = true
				end
				bot:SetTarget(towerCreepTarget)
				roamWhy = "tower-creep"
				return BOT_MODE_DESIRE_VERYHIGH
			end
		end
	end
	return 0.0
end
-- No last-hit snipe on a creep in the enemy half while the team is pulling out of it: push.lua
-- found us behind on a lane (GameStates.enemyHalfOff[lane], 20s) or farm is walking this bot home
-- (bot._farmWithdrawUntil). Returns the reason, or nil.
function TeamRoam.LastHitWithdrawWhy(creep)
	if not Fu.IsInEnemyArea(creep) then
		return nil
	end
	if (bot._farmWithdrawUntil or -1) > DotaTime() then
		return "withdraw"
	end
	local states = Fu.Utils.GameStates
	if states ~= nil and states.enemyHalfOff ~= nil then
		for _, untilAt in pairs(states.enemyHalfOff) do
			if untilAt > DotaTime() then
				return "behind"
			end
		end
	end
	return nil
end
-- #185: no last-hit snipe on an Undying zombie while a priority Tombstone is within 1600 (SpecialUnits.PriorityTombstone):
-- the Tombstone first, the zombies stop with it. Game 067, t=1423-1426: Primal Beast and Puck had the Tombstone at
-- prio=yes 0.98 and the snipe hit zombies instead. Asked only for a zombie the snipe would take, so the log line is a
-- real skip: [SHy-ROAM] snipe-skip why=tombstone-first (once per 5s per bot).
function TeamRoam.ZombieWhileTombstone(creep)
	if string.find(creep:GetUnitName(), "undying_zombie", 1, true) == nil then
		return false
	end
	local tombstone, dist, hitsLeft = SpecialUnits.PriorityTombstone(bot, Fu.IsRetreating(bot), Fu.GetHP(bot))
	if tombstone == nil then
		return false
	end
	if DotaTime() >= (bot._zombieSnipeSkipLogAt or -999) then
		bot._zombieSnipeSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s snipe-skip why=tombstone-first unit=%s tombstone-dist=%d hits-left=%d",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				creep:GetUnitName(),
				dist,
				hitsLeft
			)
		)
	end
	return true
end
function TeamRoam.GetLastHitCreep()
	if Fu.IsRetreating(bot) or not Fu.IsCore(bot) and Fu.IsThereCoreNearby(800) or Fu.IsInTeamFight(bot, 1200) then
		return nil
	end
	local enemyTowers = bot:GetNearbyTowers(1000, true)
	local enemyCreeps = bot:GetNearbyCreeps(1200, true)
	for _, creep in pairs(enemyCreeps) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and Fu.IsInRange(bot, creep, bot:GetAttackRange() + 300)
			and not Fu.IsRoshan(creep)
			and not Fu.IsTormentor(creep)
		then
			local attackDelay = Fu.GetAttackProDelayTime(bot, creep)
			if
				Fu.WillKillTarget(creep, bot:GetAttackDamage() - 1, DAMAGE_TYPE_PHYSICAL, attackDelay)
				and (
					#enemyTowers == 0
					or Fu.IsValidBuilding(enemyTowers[1]) and not Fu.IsInRange(creep, enemyTowers[1], 750)
				)
			then
				local alliesNearCreep = Fu.GetAlliesNearLoc(creep:GetLocation(), 1000)
				local enemiesNearCreep = Fu.GetEnemiesNearLoc(creep:GetLocation(), 1000)
				if #alliesNearCreep >= #enemiesNearCreep and not TeamRoam.ZombieWhileTombstone(creep) then
					return creep
				end
			end
		end
	end
	return nil
end
function HasModifierThatNeedToAvoidEffects()
	return bot:HasModifier("modifier_jakiro_macropyre_burn")
		or bot:HasModifier("modifier_dark_seer_wall_slow")
		or (
				bot:HasModifier("modifier_sandking_sand_storm_slow")
				or bot:HasModifier("modifier_sand_king_epicenter_slow")
			)
			and (not bot:HasModifier("modifier_black_king_bar_immune") or not bot:HasModifier("modifier_magic_immune") or not bot:HasModifier(
				"modifier_omniknight_repel"
			))
end
function ConsiderHelpAlly()
	if Fu.GetHP(bot) < 0.5 then
		return nil, false
	end
	if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.GetHP(bot) < 0.6 then
		return nil, false
	end
	local searchRange = 3500
	local modeDesire = bot:GetActiveModeDesire()
	local ally = Fu.GetClosestAlly(bot, searchRange)
	if
		ally ~= nil
		and Fu.GetHP(bot) >= Fu.GetHP(ally)
		and (not Fu.IsCore(bot) or Fu.IsCore(bot) and (not Fu.IsInLaningPhase() or Fu.IsInRange(bot, ally, 1600)))
		-- #165 (game 188): stays on in team roam, its own mode (RoamRules.HelpCoreAllowed).
		and RoamRules.HelpCoreAllowed(Fu.IsGoingOnSomeone(bot), bot:GetActiveMode() == BOT_MODE_TEAM_ROAM)
		and not (Fu.IsRetreating(bot) and modeDesire > 0.8)
	then
		local alliesNearAlly = Fu.GetAlliesNearLoc(ally:GetLocation(), 1200)
		local enemiesNearAlly = Fu.GetEnemiesNearLoc(ally:GetLocation(), 1600)
		if #enemiesNearAlly > #alliesNearAlly + 1 then
			return nil, false
		end
		for _, enemyHero in pairs(enemiesNearAlly) do
			if
				Fu.IsValidHero(enemyHero)
				and GetUnitToUnitDistance(enemyHero, ally) <= 1600
				and #alliesNearAlly + 1 >= #enemiesNearAlly
			then
				if
					enemyHero:GetAttackTarget() == ally
					or Fu.IsChasingTarget(enemyHero, ally)
					or ally:WasRecentlyDamagedByHero(enemyHero, 2.5)
				then
					return enemyHero, true
				end
			end
		end
	end
	return nil, false
end
function OnStart() end
function OnEnd()
	towerCreepStartTime = 0
	isAttackingTowerCreep = false
	itemToPickUp = nil
end
function Think()
	-- The watcher rescue (#111) set this think's desire: walk to the lane front.
	if require(GetScriptDirectory() .. "/lib/systems/watcher_native").RescueThink(bot) then
		return
	end
	if bot._stuckUnsticking then
		local enemyHeroes = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
		if #enemyHeroes > 0 and Fu.IsValidHero(enemyHeroes[1]) and Fu.CanBeAttacked(enemyHeroes[1]) then
			bot:Action_AttackUnit(enemyHeroes[1], false)
			bot._stuckModeTime = nil
			bot._stuckUnsticking = false
			return
		end
		local lane = bot:GetAssignedLane() or LANE_MID
		bot:Action_MoveToLocation(GetLaneFrontLocation(GetTeam(), lane, 0))
		bot._stuckModeTime = nil
		bot._stuckUnsticking = false
		return
	end
	if Fu.CanNotUseAction(bot) then
		return
	end
	if Item.TryPickupRoshanDrop(bot) then
		return
	end
	if Item.TryGuardRoshanDrop(bot) then
		return
	end
	if isAvoidingTower and towerAvoidLocation ~= nil then
		bot:Action_MoveToLocation(towerAvoidLocation + RandomVector(50))
		return
	end
	if bot._bearFollowHero then
		local loneDruid = Utils.GetLoneDruid(bot)
		if loneDruid and loneDruid.hero and Fu.IsValidHero(loneDruid.hero) and loneDruid.hero:IsAlive() then
			local heroTarget = Fu.GetProperTarget(loneDruid.hero)
			if Fu.IsValid(heroTarget) and Fu.CanBeAttacked(heroTarget) then
				local distance = GetUnitToUnitDistance(bot, heroTarget)
				local heroDistance = GetUnitToUnitDistance(bot, loneDruid.hero)
				if distance < 1000 and heroDistance < 900 then
					bot:Action_AttackUnit(heroTarget, true)
					return
				end
			end
			bot:Action_MoveToLocation(loneDruid.hero:GetLocation())
			return
		end
	end
	ItemOpsThink()
	-- The snipe's hit is the last-hit overlay's (bots/lib/systems/last_hit_overlay.lua, from ItemUsageThink), except
	-- where it won team roam as a mode (a Valve-run mode was active: RoamRules.SnipePath).
	if snipeCreep ~= nil and Fu.IsValid(snipeCreep) then
		bot:Action_AttackUnit(snipeCreep, true)
		return
	end
	if engageTarget ~= nil then
		if not Fu.Utils.IsValidUnit(engageTarget) or not TeamRoam.CanBeAttacked(engageTarget) then
			engageTarget = nil
		end
	end
	if shouldAvoidEffects then
		bot:Action_MoveToLocation(
			Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), Fu.GetTeamFountain(), 600)
				+ RandomVector(200)
		)
		return
	end
	if isEscapingTower then
		if towerEscapeLocation ~= nil then
			bot:Action_MoveToLocation(towerEscapeLocation)
			return
		end
		local enemyTowers = bot:GetNearbyTowers(900, true)
		if Fu.IsValidBuilding(enemyTowers[1]) then
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), 900))
			return
		end
	end
	if bot._ldItemTransfer then
		local loneDruid = Utils.GetLoneDruid(bot)
		local bearItemsMap = loneDruid and loneDruid.bearItemsMap
		if
			bearItemsMap
			and loneDruid.hero
			and loneDruid.bear
			and Fu.IsValidHero(loneDruid.hero)
			and Fu.IsValidHero(loneDruid.bear)
		then
			if bot.isBear then
				local handoffDrop, handoffDist = Item.LdHandoff().BearTarget(bot, Fu.GetHP(bot))
				if handoffDrop ~= nil then
					Item.LdHandoff().BearFetch(bot, handoffDrop, handoffDist, "team_roam")
					return
				end
				local heroDistance = GetUnitToUnitDistance(bot, loneDruid.hero)
				if heroDistance > 250 then
					bot:Action_MoveToLocation(loneDruid.hero:GetLocation())
					return
				end
			else
				local itemToDrop = nil
				for slot = 0, 8 do
					local item = bot:GetItemInSlot(slot)
					if
						item ~= nil
						and bearItemsMap[item:GetName()]
						and loneDruid.bear:FindItemSlot(item:GetName()) < 0
					then
						itemToDrop = item
						break
					end
				end
				if itemToDrop ~= nil then
					if GetUnitToUnitDistance(bot, loneDruid.bear) > 400 then
						bot:Action_MoveToLocation(loneDruid.bear:GetLocation())
						return
					end
					Item.LdHandoff().NoteDrop(bot, itemToDrop:GetName())
					bot:Action_DropItem(itemToDrop, loneDruid.bear:GetLocation())
					return
				end
				-- Dropped: step off the item so no pickup of his own takes it back (#341, game 121).
				local stepOff = Item.LdHandoff().StepOffPoint(bot)
				if stepOff ~= nil then
					bot:Action_MoveToLocation(stepOff)
					return
				end
			end
		end
	end
	if hasSpecialUnitTarget then
		if Fu.IsValid(bot.special_unit_target) then
			bot:Action_AttackUnit(bot.special_unit_target, false)
			return
		end
	end
	if isAttackingTowerCreep then
		bot:Action_AttackUnit(towerCreepTarget, false)
		return
	end
	if isIdle then
		isIdle = Fu.CheckBotIdleState()
	end
	if Fu.Utils.IsValidUnit(engageTarget) and (isHelpingAlly or isCore or isSupport) then
		-- A running pick-off (#350) has its own backup / tower / read ends (PickOffRules.KeepWhy): the sticky abort
		-- here would clear the target every think while GetDesire set it again, and the bot would stand still.
		if
			Fu.IsValidHero(engageTarget)
			and not TeamRoam.PickOffOn(engageTarget)
			and ShouldAbortStickyEngage(bot, engageTarget)
		then
			ClearEngageTarget()
			return
		end
		local distance = GetUnitToUnitDistance(bot, engageTarget)
		local attackRange = bot:GetAttackRange()
		if attackRange >= 400 and distance > attackRange + 100 then
			local attackLocation = Fu.VectorTowards(engageTarget:GetLocation(), bot:GetLocation(), attackRange - 50)
			bot:Action_MoveToLocation(attackLocation)
		else
			bot:Action_AttackUnit(engageTarget, false)
		end
		return
	end
end
function TeamRoam.SupportFindTarget()
	local hpRatio = Fu.GetHP(bot)
	if TeamRoam.CanNotUseAttack(bot) or DotaTime() < 0 then
		return nil, 0
	end
	local enemyTowers = bot:GetNearbyTowers(800, true)
	if Fu.IsValidBuilding(enemyTowers[1]) then
		local properTarget = Fu.GetProperTarget(bot)
		if Fu.IsValidHero(properTarget) and Fu.IsRecklesslyDivingTower(bot, properTarget) then
			return nil, 0
		end
	end
	local canHitCreep = TeamRoam.IsModeSuitToHitCreep(bot)
	local attackRange = math.min(bot:GetAttackRange() + 50, 1200)
	local target = Fu.GetProperTarget(bot)
	local botMode = bot:GetActiveMode()
	local botLevel = bot:GetLevel()
	local attackDamage = bot:GetAttackDamage()
	local creepDamage = TeamRoam.GetAttackDamageToCreep(bot) - 1
	if TeamRoam.CanBeAttacked(target) and target == engageTarget and GetUnitToUnitDistance(bot, target) <= 1600 then
		if target:GetTeam() == bot:GetTeam() then
			if target:GetHealth() > TeamRoam.GetLastHitHealth(bot, target) then
				return target, BOT_MODE_DESIRE_VERYHIGH * 1.08
			end
			return target, BOT_MODE_DESIRE_VERYHIGH * 1.04
		end
		if
			target:IsCourier()
			and GetUnitToUnitDistance(bot, target) <= attackRange + 300
			and hpRatio > 0.3
			and not Fu.IsRetreating(bot)
		then
			return target, BOT_DESIRE_OVERRIDE * 1.5
		end
		if target:IsHero() and not Fu.IsInLaningPhase() and (bot:GetCurrentMovementSpeed() < 300 or botLevel >= 25) then
			if ShouldAbortStickyEngage(bot, target) then
				ClearEngageTarget()
				return nil, 0
			end
			return target, BOT_MODE_DESIRE_ABSOLUTE
		end
		if Fu.IsPushing(bot) and not target:IsHero() then
			return nil, 0
		end
		if not target:IsHero() and GetUnitToUnitDistance(bot, target) < attackRange + 50 then
			return target, BOT_DESIRE_OVERRIDE * 0.98
		end
		if not target:IsHero() and GetUnitToUnitDistance(bot, target) > attackRange + 300 then
			return target, BOT_DESIRE_OVERRIDE * 0.7
		end
		return target, BOT_DESIRE_OVERRIDE * 0.96
	end
	-- Also in the laning phase now (RoamRules.CourierSkipWhy, #165 game 067).
	local enemyCourier = TeamRoam.CourierHunt(bot, attackRange, botLevel, hpRatio)
	if enemyCourier ~= nil then
		return enemyCourier, BOT_DESIRE_OVERRIDE * 1.2
	end
	if
		botMode == BOT_MODE_RETREAT
		and botLevel > 9
		and not TeamRoam.CanBeInVisible(bot)
		and TeamRoam.ShouldNotRetreat(bot)
	then
		target = Fu.GetAttackableWeakestUnit(bot, attackRange + 50, true, true)
		if target ~= nil then
			return target, BOT_DESIRE_OVERRIDE * 1.09
		end
	end
	local lastHitDamage = creepDamage - 1
	if
		canHitCreep
		and not TeamRoam.HasHumanAlly(bot)
		and (hpRatio > 0.5 or not bot:WasRecentlyDamagedByAnyHero(2.0))
	then
		local extraRange = botLevel > 20 and 200 or (botLevel > 12 and 300 or 400)
		target = TeamRoam.GetNearbyLastHitCreep(false, true, lastHitDamage, attackRange + extraRange, bot)
		if target ~= nil then
			return target, BOT_MODE_DESIRE_ABSOLUTE
		end
		local enemyTowers = bot:GetNearbyTowers(attackRange + 150, true)
		if
			TeamRoam.CanBeAttacked(enemyTowers[1])
			and Fu.IsWithoutTarget(bot)
			and TeamRoam.IsLastHitCreep(enemyTowers[1], attackDamage * 2)
		then
			return enemyTowers[1], BOT_MODE_DESIRE_ABSOLUTE
		end
		local neutralCreeps = bot:GetNearbyNeutralCreeps(attackRange + 150)
		local allyHeroes = Fu.GetNearbyHeroes(bot, 1300, false, BOT_MODE_NONE)
		if Fu.IsWithoutTarget(bot) and botMode ~= BOT_MODE_FARM and #neutralCreeps > 0 and #allyHeroes <= 1 then
			for i = 1, #neutralCreeps do
				if
					TeamRoam.CanBeAttacked(neutralCreeps[i])
					and not TeamRoam.IsAllysTarget(neutralCreeps[i])
					and not Fu.IsTormentor(neutralCreeps[i])
					and not Fu.IsRoshan(neutralCreeps[i])
					and TeamRoam.IsLastHitCreep(neutralCreeps[i], lastHitDamage)
				then
					return neutralCreeps[i], BOT_MODE_DESIRE_ABSOLUTE
				end
			end
		end
	end
	local denyDamage = attackDamage + 3
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 750, true, BOT_MODE_NONE)
	if
		canHitCreep
		and bot:GetLevel() <= 8
		and bot:GetNetWorth() < 13998
		and (hpRatio > 0.38 or not bot:WasRecentlyDamagedByAnyHero(3.0))
		and (enemyHeroes[1] == nil or enemyHeroes[1]:GetLevel() < 10)
		and bot:DistanceFromFountain() > 3800
		and Fu.GetDistanceFromEnemyFountain(bot) > 5000
	then
		local rangeLastHitCreep =
			TeamRoam.GetExceptRangeLastHitCreep(true, lastHitDamage * 1.1, 0, attackRange + 60, bot)
		if
			rangeLastHitCreep == nil
			or denyDamage > 130
			or not TeamRoam.IsOthersTarget(rangeLastHitCreep)
			or not TeamRoam.IsMostAttackDamage(bot)
		then
			target = TeamRoam.GetNearbyLastHitCreep(false, false, denyDamage, attackRange + 300, bot)
			if target ~= nil then
				return target, BOT_DESIRE_OVERRIDE * 0.97
			end
		end
		local allyTowers = bot:GetNearbyTowers(attackRange + 300, false)
		if Fu.IsWithoutTarget(bot) and #allyTowers > 0 then
			if
				TeamRoam.CanBeAttacked(allyTowers[1])
				and Fu.GetHP(allyTowers[1]) < 0.08
				and TeamRoam.IsLastHitCreep(allyTowers[1], denyDamage * 3)
			then
				return allyTowers[1], BOT_MODE_DESIRE_ABSOLUTE
			end
		end
	end
	return nil, 0
end
function TeamRoam.CarryFindTarget()
	local hpRatio = Fu.GetHP(bot)
	if TeamRoam.CanNotUseAttack(bot) or DotaTime() < 0 then
		return nil, 0
	end
	local enemyTowers = bot:GetNearbyTowers(800, true)
	if Fu.IsValidBuilding(enemyTowers[1]) then
		local properTarget = Fu.GetProperTarget(bot)
		if Fu.IsValidHero(properTarget) and Fu.IsRecklesslyDivingTower(bot, properTarget) then
			return nil, 0
		end
	end
	local canHitCreep = TeamRoam.IsModeSuitToHitCreep(bot)
	local attackRange = math.min(bot:GetAttackRange() + 50, 1170)
	if botName == "npc_dota_hero_templar_assassin" then
		attackRange = attackRange + 100
	end
	local target = Fu.GetProperTarget(bot)
	local healthRatio = bot:GetHealth() / bot:GetMaxHealth()
	local botMode = bot:GetActiveMode()
	local botLevel = bot:GetLevel()
	local attackDamage = bot:GetAttackDamage() - 0.8
	local creepDamage = TeamRoam.GetAttackDamageToCreep(bot) - 1.2
	if TeamRoam.CanBeAttacked(target) and target == engageTarget and GetUnitToUnitDistance(bot, target) <= 1600 then
		if target:GetTeam() == bot:GetTeam() then
			if target:GetHealth() > TeamRoam.GetLastHitHealth(bot, target) then
				return target, BOT_MODE_DESIRE_VERYHIGH * 1.08
			end
			return target, BOT_MODE_DESIRE_VERYHIGH * 1.04
		end
		if
			target:IsCourier()
			and GetUnitToUnitDistance(bot, target) <= attackRange + 300
			and hpRatio > 0.3
			and not Fu.IsRetreating(bot)
		then
			return target, BOT_DESIRE_OVERRIDE * 1.5
		end
		if target:IsHero() and not Fu.IsInLaningPhase() and (bot:GetCurrentMovementSpeed() < 300 or botLevel >= 25) then
			if botName == "npc_dota_hero_antimage" then
				local blinkAbility = bot:GetAbilityByName("antimage_blink")
				if blinkAbility ~= nil and blinkAbility:IsFullyCastable() then
					return nil, BOT_MODE_DESIRE_NONE
				end
			end
			if ShouldAbortStickyEngage(bot, target) then
				ClearEngageTarget()
				return nil, 0
			end
			return target, BOT_MODE_DESIRE_ABSOLUTE
		end
		if Fu.IsPushing(bot) and not target:IsHero() then
			return nil, 0
		end
		if not target:IsHero() and GetUnitToUnitDistance(bot, target) < attackRange + 50 then
			return target, BOT_DESIRE_OVERRIDE * 0.98
		end
		if not target:IsHero() and GetUnitToUnitDistance(bot, target) > attackRange + 300 then
			return target, BOT_DESIRE_OVERRIDE * 0.7
		end
		return target, BOT_DESIRE_OVERRIDE * 0.96
	end
	if bot:HasModifier("modifier_phantom_lancer_phantom_edge_boost") then
		return nil, 0
	end
	-- Also in the laning phase now (RoamRules.CourierSkipWhy, #165 game 067).
	local enemyCourier = TeamRoam.CourierHunt(bot, attackRange, botLevel, hpRatio)
	if enemyCourier ~= nil then
		return enemyCourier, BOT_DESIRE_OVERRIDE * 1.2
	end
	if
		botMode == BOT_MODE_RETREAT
		and botName ~= "npc_dota_hero_bristleback"
		and botLevel > 9
		and not TeamRoam.CanBeInVisible(bot)
		and TeamRoam.ShouldNotRetreat(bot)
	then
		target = Fu.GetAttackableWeakestUnit(bot, attackRange + 50, true, true)
		if target ~= nil then
			return target, BOT_DESIRE_OVERRIDE * 1.09
		end
	end
	local echoSabre = Fu.IsItemAvailable("item_echo_sabre")
	if
		echoSabre ~= nil
		and (echoSabre:IsFullyCastable() or echoSabre:GetCooldownTimeRemaining() < bot:GetAttackPoint() + 0.8)
		and canHitCreep
		and (healthRatio > 0.35 or not bot:WasRecentlyDamagedByAnyHero(1.0))
	then
		local echoDamage = creepDamage * 2
		if echoSabre:IsFullyCastable() or echoSabre:GetCooldownTimeRemaining() < bot:GetAttackPoint() then
			target = TeamRoam.GetNearbyLastHitCreep(true, true, echoDamage, 350, bot)
			if target ~= nil then
				return target, BOT_MODE_DESIRE_ABSOLUTE * 0.98
			end
		end
		local enemyTowers = bot:GetNearbyTowers(1000, true)
		if
			(echoSabre:IsFullyCastable() or echoSabre:GetCooldownTimeRemaining() < bot:GetAttackPoint() + 0.8)
			and #enemyTowers == 0
		then
			for searchRange = 400, 580, 60 do
				target = TeamRoam.GetExceptRangeLastHitCreep(true, echoDamage, 350, searchRange, bot)
				if target ~= nil then
					return target, BOT_MODE_DESIRE_HIGH
				end
			end
		end
	end
	local lastHitDamage = creepDamage
	if
		canHitCreep
		and not TeamRoam.HasHumanAlly(bot)
		and (healthRatio > 0.5 or not bot:WasRecentlyDamagedByAnyHero(2.0))
	then
		local extraRange = 430
		if botLevel > 12 then
			extraRange = 380
		end
		if botLevel > 20 then
			extraRange = 330
		end
		target = TeamRoam.GetNearbyLastHitCreep(true, true, lastHitDamage, attackRange + extraRange, bot)
		if target ~= nil then
			return target, BOT_MODE_DESIRE_ABSOLUTE
		end
	end
	local denyDamage = attackDamage + 3
	local enemyHeroes = bot:GetNearbyHeroes(650, true, BOT_MODE_NONE)
	if
		canHitCreep
		and (healthRatio > 0.38 or not bot:WasRecentlyDamagedByAnyHero(3.0))
		and (enemyHeroes[1] == nil or enemyHeroes[1]:GetLevel() < 12)
		and bot:DistanceFromFountain() > 3800
		and Fu.GetDistanceFromEnemyFountain(bot) > 5000
	then
		if bot:GetLevel() <= 8 then
			local rangeLastHitCreep =
				TeamRoam.GetExceptRangeLastHitCreep(true, lastHitDamage * 1.5, 0, attackRange + 60, bot)
			if
				rangeLastHitCreep == nil
				or denyDamage > 130
				or not TeamRoam.IsOthersTarget(rangeLastHitCreep)
				or not TeamRoam.IsMostAttackDamage(bot)
			then
				target = TeamRoam.GetNearbyLastHitCreep(false, false, denyDamage, attackRange + 300, bot)
				if target ~= nil then
					return target, BOT_MODE_DESIRE_ABSOLUTE * 0.97
				end
			end
		end
		local allyTowers = bot:GetNearbyTowers(attackRange + 300, false)
		if Fu.IsWithoutTarget(bot) and #allyTowers > 0 then
			if
				TeamRoam.CanBeAttacked(allyTowers[1])
				and Fu.GetHP(allyTowers[1]) < 0.05
				and TeamRoam.IsLastHitCreep(allyTowers[1], denyDamage * 3)
			then
				return allyTowers[1], BOT_MODE_DESIRE_ABSOLUTE
			end
		end
	end
	if
		canHitCreep
		and bot:GetLevel() <= 8
		and TeamRoam.CanAttackTogether(bot)
		and (enemyHeroes[1] == nil or enemyHeroes[1]:GetLevel() < 12)
		and bot:DistanceFromFountain() > 3800
		and Fu.GetDistanceFromEnemyFountain(bot) > 5000
	then
		local allyHeroes = bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE)
		local togetherCount = TeamRoam.GetCanTogetherCount(allyHeroes)
		local mostDamageAlly = TeamRoam.GetMostDamageUnit(allyHeroes)
		if mostDamageAlly ~= nil and togetherCount >= 2 then
			local enemyLaneCreeps = mostDamageAlly:GetNearbyLaneCreeps(1600, true)
			local allyTowers = bot:GetNearbyTowers(1400, false)
			if allyTowers[1] ~= nil and allyTowers[1]:GetAttackTarget() ~= nil then
				local towerDamage = allyTowers[1]:GetAttackDamage()
				local towerTarget = allyTowers[1]:GetAttackTarget()
				for _, creep in pairs(enemyLaneCreeps) do
					if
						towerTarget == creep
						and TeamRoam.CanBeAttacked(creep)
						and creep:GetHealth() < TeamRoam.GetLastHitHealth(allyTowers[1], creep)
						and creep:GetHealth() > TeamRoam.GetLastHitHealth(bot, creep)
					then
						local totalDamage = 0
						local attackerCount = 0
						for _, ally in pairs(allyHeroes) do
							if
								TeamRoam.CanAttackTogether(ally)
								and GetUnitToUnitDistance(ally, creep) <= ally:GetAttackRange() + 50
							then
								totalDamage = ally:GetAttackDamage() + totalDamage
								attackerCount = attackerCount + 1
							end
						end
						if
							TeamRoam.IsLastHitCreep(creep, totalDamage)
							and attackerCount >= 2
							and GetUnitToUnitDistance(bot, creep) <= bot:GetAttackRange() + 50
						then
							return creep, BOT_MODE_DESIRE_ABSOLUTE
						end
					end
				end
			end
			local rangeLastHitCreep = TeamRoam.GetExceptRangeLastHitCreep(
				true,
				mostDamageAlly:GetAttackDamage() * 1.2,
				0,
				800,
				mostDamageAlly
			)
			if rangeLastHitCreep == nil or not TeamRoam.IsOthersTarget(rangeLastHitCreep) then
				local allyCreeps = mostDamageAlly:GetNearbyCreeps(1600, false)
				for _, creep in pairs(allyCreeps) do
					if
						TeamRoam.CanBeAttacked(creep)
						and creep:GetHealth() / creep:GetMaxHealth() < 0.5
						and not TeamRoam.IsLastHitCreep(creep, denyDamage)
						and not Fu.IsTormentor(creep)
						and not Fu.IsRoshan(creep)
						and Fu.IsDeniableLaneCreep(creep)
					then
						local totalDamage = 0
						local attackerCount = 0
						for _, ally in pairs(allyHeroes) do
							if
								TeamRoam.CanAttackTogether(ally)
								and GetUnitToUnitDistance(ally, creep) <= ally:GetAttackRange() + 150
							then
								totalDamage = ally:GetAttackDamage() + totalDamage
								attackerCount = attackerCount + 1
							end
						end
						if
							TeamRoam.IsLastHitCreep(creep, totalDamage)
							and attackerCount >= 2
							and GetUnitToUnitDistance(bot, creep) <= bot:GetAttackRange() + 150
						then
							return creep, BOT_MODE_DESIRE_HIGH
						end
					end
				end
			end
		end
	end
	local enemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	local enemyLaneCreepsNear = bot:GetNearbyLaneCreeps(1200, true)
	local rangeLastHitCreep = TeamRoam.GetExceptRangeLastHitCreep(true, lastHitDamage * 1.2, 0, attackRange + 120, bot)
	if
		canHitCreep
		and botLevel >= 8
		and enemyHeroes[1] == nil
		and (lastHitDamage > 118 or bot:GetSecondsPerAttack() < 0.7)
		and (
			rangeLastHitCreep == nil
			or not TeamRoam.IsMostAttackDamage(bot)
			or not TeamRoam.IsOthersTarget(rangeLastHitCreep)
		)
	then
		local enemyTowers = bot:GetNearbyTowers(900, true)
		if botName ~= "npc_dota_hero_templar_assassin" then
			local laneCreepsInRange = bot:GetNearbyLaneCreeps(attackRange + 150, true)
			for _, creep in pairs(laneCreepsInRange) do
				if
					TeamRoam.CanBeAttacked(creep)
					and not TeamRoam.IsLastHitCreep(creep, lastHitDamage * 1.2)
					and not TeamRoam.IsOthersTarget(creep)
				then
					local allyLaneCreeps = bot:GetNearbyLaneCreeps(600, false)
					if TeamRoam.IsLastHitCreep(creep, lastHitDamage * 2) then
						return creep, BOT_MODE_DESIRE_ABSOLUTE
					elseif
						TeamRoam.IsLastHitCreep(creep, lastHitDamage * 3 - 5)
						and #allyLaneCreeps == 0
						and botLevel >= 3
					then
						return creep, BOT_MODE_DESIRE_ABSOLUTE * 0.9
					end
				end
			end
		end
		if
			bot:DistanceFromFountain() > 3800
			and not isPvNMode
			and bot:GetLevel() <= 6
			and Fu.GetDistanceFromEnemyFountain(bot) > 5000
			and enemyTowers[1] == nil
			and bot:GetNetWorth() < 19800
			and denyDamage > 110
		then
			local allyCreeps = bot:GetNearbyCreeps(attackRange + 120, false)
			for _, creep in pairs(allyCreeps) do
				if
					TeamRoam.CanBeAttacked(creep)
					and creep:GetHealth() / creep:GetMaxHealth() < 0.5
					and TeamRoam.IsLastHitCreep(creep, denyDamage * 2)
					and (not TeamRoam.IsLastHitCreep(creep, denyDamage * 1.2) or #enemyLaneCreepsNear == 0)
					and not TeamRoam.IsOthersTarget(creep)
					and not Fu.IsTormentor(creep)
					and not Fu.IsRoshan(creep)
					and Fu.IsDeniableLaneCreep(creep)
				then
					return creep, BOT_MODE_DESIRE_ABSOLUTE
				end
			end
		end
		local enemyCreeps = bot:GetNearbyCreeps(1600, true)
		local attackingAllies = Fu.GetSpecialModeAllies(bot, 2500, BOT_MODE_ATTACK)
		local teamFightLocation = Fu.GetTeamFightLocation(bot)
		local defendLane, defendDesire = Fu.GetMostDefendLaneDesire()
		if
			TeamRoam.CanBeAttacked(enemyCreeps[1])
			and bot:GetHealth() > 300
			and not TeamRoam.IsAllysTarget(enemyCreeps[1])
			and not Fu.IsRoshan(enemyCreeps[1])
			and (enemyCreeps[1]:GetTeam() == TEAM_NEUTRAL or lastHitDamage > 110)
			and (not enemyCreeps[1]:IsAncientCreep() or lastHitDamage > 150)
			and (not Fu.IsKeyWordUnit("warlock", enemyCreeps[1]) or hpRatio > 0.58)
			and (teamFightLocation == nil or GetUnitToLocationDistance(bot, teamFightLocation) >= 3000)
			and defendDesire <= 0.8
			and botMode ~= BOT_MODE_FARM
			and botMode ~= BOT_MODE_RUNE
			and botMode ~= BOT_MODE_LANING
			and botMode ~= BOT_MODE_ASSEMBLE
			and botMode ~= BOT_MODE_SECRET_SHOP
			and botMode ~= BOT_MODE_SIDE_SHOP
			and botMode ~= BOT_MODE_WATCHER
			and botMode ~= BOT_MODE_WARD
			and GetRoshanDesire() < BOT_MODE_DESIRE_HIGH
			and not bot:WasRecentlyDamagedByAnyHero(2.0)
			and bot:GetAttackTarget() == nil
			and botLevel >= 10
			and #attackingAllies == 0
			and #enemyTowers == 0
			and not Fu.IsTormentor(enemyCreeps[1])
			and not Fu.IsRoshan(enemyCreeps[1])
		then
			if
				enemyCreeps[1]:GetTeam() == TEAM_NEUTRAL
				and Fu.IsInRange(bot, enemyCreeps[1], attackRange + 100)
				and (#enemyCreeps <= 2 or lastHitDamage > 220 or botName == "npc_dota_hero_antimage")
			then
				Fu.Role["availableCampTable"] = TeamRoam.UpdateCommonCamp(enemyCreeps[1], Fu.Role["availableCampTable"])
			end
			return enemyCreeps[1], BOT_MODE_DESIRE_ABSOLUTE
		end
		if bot:GetHealth() > 160 and Fu.IsWithoutTarget(bot) then
			local neutralCreeps = bot:GetNearbyNeutralCreeps(attackRange + 150)
			if #neutralCreeps > 0 and botMode ~= BOT_MODE_FARM then
				for i = 1, #neutralCreeps do
					if
						TeamRoam.CanBeAttacked(neutralCreeps[i])
						and not TeamRoam.IsAllysTarget(neutralCreeps[i])
						and not Fu.IsTormentor(neutralCreeps[i])
						and not Fu.IsRoshan(neutralCreeps[i])
						and TeamRoam.IsLastHitCreep(neutralCreeps[i], lastHitDamage * 2)
					then
						return neutralCreeps[i], BOT_MODE_DESIRE_ABSOLUTE
					end
				end
			end
		end
	end
	return nil, 0
end
local hasHumanTeammate = nil
function TeamRoam.HasHumanAlly(unit)
	if hasHumanTeammate == false then
		return false
	end
	if hasHumanTeammate == nil then
		local players = GetTeamPlayers(GetTeam())
		for i = 1, #players do
			if not IsPlayerBot(players[i]) then
				hasHumanTeammate = true
				break
			end
		end
		if hasHumanTeammate ~= true then
			hasHumanTeammate = false
		end
	end
	local allyHeroes = unit:GetNearbyHeroes(900, false, BOT_MODE_NONE)
	for _, ally in pairs(allyHeroes) do
		if not ally:IsBot() then
			return true
		end
	end
	return false
end
function TeamRoam.IsCreepTarget(unit)
	local bot = GetBot()
	local creeps = bot:GetNearbyCreeps(1200, true)
	for _, creep in pairs(creeps) do
		if
			TeamRoam.IsValid(creep)
			and creep:GetAttackTarget() == unit
			and not Fu.IsTormentor(creep)
			and not Fu.IsRoshan(creep)
		then
			return true
		end
	end
	local creeps = bot:GetNearbyCreeps(1200, false)
	for _, creep in pairs(creeps) do
		if
			TeamRoam.IsValid(creep)
			and creep:GetAttackTarget() == unit
			and not Fu.IsTormentor(creep)
			and not Fu.IsRoshan(creep)
		then
			return true
		end
	end
	return false
end
function TeamRoam.IsValid(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive() and unit:CanBeSeen()
end
function TeamRoam.GetAttackDamageToCreep(unit)
	if unit:GetItemSlotType(unit:FindItemSlot("item_quelling_blade")) == ITEM_SLOT_TYPE_MAIN then
		if unit:GetAttackRange() > 310 or unit:GetUnitName() == "npc_dota_hero_templar_assassin" then
			return unit:GetAttackDamage() + 4
		else
			return unit:GetAttackDamage() + 8
		end
	end
	if unit:FindItemSlot("item_bfury") >= 0 then
		return unit:GetAttackDamage() + 15
	end
	return unit:GetAttackDamage()
end
function TeamRoam.CanNotUseAttack(unit)
	return not unit:IsAlive()
		or Fu.HasQueuedAction(unit)
		or unit:IsInvulnerable()
		or unit:IsCastingAbility()
		or unit:IsUsingAbility()
		or unit:IsChanneling()
		or unit:IsStunned()
		or unit:IsDisarmed()
		or unit:IsHexed()
		-- Not IsRooted: a rooted hero still attacks what is in range.
		or TeamRoam.WillBreakInvisible(unit)
end
function TeamRoam.WillBreakInvisible(unit)
	-- Game 031, 46:50: under Moonlight Shadow Doom hit OD with Infernal Blade, faded again and then
	-- stood still: an invisible bot was treated as unable to attack. Moonlight Shadow is an engage,
	-- and going on someone or in a team fight any invisibility is fine to attack out of.
	if unit:IsInvisible() then
		if unit:HasModifier("modifier_mirana_moonlight_shadow") then
			return false
		end
		local okF, fighting = pcall(function()
			return Fu.IsGoingOnSomeone(unit) or Fu.IsInTeamFight(unit, 1200)
		end)
		if okF and fighting then
			return false
		end
	end
	local invisibleAttackers = {
		["npc_dota_hero_riki"] = true,
		["npc_dota_hero_phantom_assassin"] = true,
		["npc_dota_hero_templar_assassin"] = true,
		["npc_dota_hero_bounty_hunter"] = true,
	}
	if unit:IsInvisible() and not invisibleAttackers[unit:GetUnitName()] then
		return true
	end
	return false
end
-- #404: Frostbite blocks our attack only on a non-ancient creep, not on a hero, Roshan or the Tormentor.
TeamRoam.FrostbiteRules = require(GetScriptDirectory() .. "/lib/systems/frostbite_rules")
function TeamRoam.CanBeAttacked(unit)
	return unit ~= nil
		and unit:IsAlive()
		and unit:CanBeSeen()
		and not unit:IsNull()
		and not unit:IsAttackImmune()
		and not unit:IsInvulnerable()
		and not unit:HasModifier("modifier_fountain_glyph")
		and not TeamRoam.FrostbiteRules.UnitBlocksAttack(unit, team)
		and (
			unit:GetTeam() ~= team
			or unit:GetUnitName() ~= "npc_dota_wraith_king_skeleton_warrior"
				and unit:GetHealth() / unit:GetMaxHealth() < 0.5
		)
end
-- Courier hunt (RoamRules.CourierSkipWhy, #165 game 067): the nearest visible enemy courier within COURIER_LOOK, and
-- whether to hunt it. Lane rules: attack range + 400, no enemy hero within 800 of the courier, not retreating or on a
-- rune spot. In laning mode (not in team roam's mode gate) a courier the rule allows lets the hunt rules run. Lines:
--   [SHy-ROAM] t= <hero> courier-hunt start dist= laning= range=      when the hunt picks a courier
--   [SHy-ROAM] t= <hero> courier-skip why=<pushing|retreat|hp|rune|range|enemies|tower> dist= laning=   on change, or 10s
local COURIER_LOOK = 1600
function TeamRoam.NearestEnemyCourier(unit)
	if GetGameMode() == 23 or Fu.GetDistanceFromEnemyFountain(unit) < 1400 then
		return nil
	end
	local best, bestDist = nil, COURIER_LOOK
	for _, courier in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
		if
			courier ~= nil
			and courier:IsCourier()
			and courier:IsAlive()
			and not courier:IsInvulnerable()
			and not courier:IsAttackImmune()
			and not courier:HasModifier("modifier_fountain_aura")
		then
			local dist = GetUnitToUnitDistance(unit, courier)
			if dist <= bestDist then
				best, bestDist = courier, dist
			end
		end
	end
	return best, bestDist
end
-- An enemy tower within radius of the unit (towers the bot can see within 1600 of itself).
function TeamRoam.EnemyTowerNear(bot0, unit, radius)
	for _, tower in ipairs(bot0:GetNearbyTowers(1600, true) or {}) do
		if tower ~= nil and tower:IsAlive() and GetUnitToUnitDistance(tower, unit) <= radius then
			return true
		end
	end
	return false
end
-- Within radius of a power-rune or bounty spot.
function TeamRoam.NearRuneSpot(unit, radius)
	for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2, RUNE_BOUNTY_1, RUNE_BOUNTY_2 }) do
		if GetUnitToLocationDistance(unit, GetRuneSpawnLocation(id)) <= radius then
			return true
		end
	end
	return false
end
function TeamRoam.CourierHunt(unit, attackRange, level, hp)
	-- The enemy list scan at most every 0.3s per bot (GetEnemyCourier's old cadence was 0.1s for all bots).
	local now = DotaTime()
	local cache = unit._courierScan
	if cache == nil or now - cache.at >= 0.3 then
		local found, foundDist = TeamRoam.NearestEnemyCourier(unit)
		cache = { at = now, courier = found, dist = foundDist }
		unit._courierScan = cache
	end
	local courier = cache.courier
	if courier == nil or not courier:IsAlive() or courier:IsInvulnerable() or courier:IsAttackImmune() then
		unit._courierHunt = nil
		return nil
	end
	local laning = Fu.IsInLaningPhase()
	local dist = GetUnitToUnitDistance(unit, courier)
	local why = RoamRules.CourierSkipWhy({
		dist = dist,
		attackRange = attackRange,
		level = level,
		laning = laning,
		pushing = Fu.IsPushing(unit),
		enemiesNearCourier = laning
				and #(Fu.GetEnemiesNearLoc(courier:GetLocation(), RoamRules.COURIER_LANE_SAFE) or {})
			or 0,
		towerNearCourier = laning and TeamRoam.EnemyTowerNear(unit, courier, RoamRules.COURIER_LANE_SAFE),
		retreating = Fu.IsRetreating(unit),
		onRune = unit:GetActiveMode() == BOT_MODE_RUNE and TeamRoam.NearRuneSpot(unit, 400),
		hp = hp,
	})
	local name = string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")
	if why ~= nil then
		unit._courierHunt = nil
		if why ~= unit._courierSkipWhy or now >= (unit._courierSkipLogAt or -999) then
			unit._courierSkipWhy = why
			unit._courierSkipLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s courier-skip why=%s dist=%d laning=%s",
					now,
					name,
					why,
					dist,
					tostring(laning)
				)
			)
		end
		return nil
	end
	if unit._courierHunt ~= courier then
		unit._courierHunt = courier
		unit._courierSkipWhy = nil
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s courier-hunt start dist=%d laning=%s range=%d",
				now,
				name,
				dist,
				tostring(laning),
				RoamRules.CourierRange(attackRange, level, laning)
			)
		)
	end
	return courier
end
-- Pick-off (#350, bots/lib/systems/pick_off_rules.lua): a core in its farm mode (a jungle camp, or a lane wave once the
-- laning phase is over) goes for a visible lone enemy hero within PickOffRules.WALK_RANGE that it beats in a 1-v-1,
-- after it cleared an enemy wave on our half next to it. Maintainer (2026-12-03): "clear lane wave before 1v1, but
-- prioritize 1v1 over jungle farm". It runs as a hero hunt of team roam (engageTarget, Think's engage step; roamWhy
-- "hunt-pickoff/hero") at PickOffRules.DESIRE, until PickOffRules.KeepWhy ends it. State: bot._pickOffRun. Lines:
--   [SHy-ROAM] t= <hero> pick-off target= toKill= toDie= from=farm|lane why=wins dist= hp= targetHp= wave= waveDist=
--   [SHy-ROAM] t= <hero> pick-off-skip why=wave target= toKill= toDie= creeps= from= dist= waveDist=   (10s per bot)
--   [SHy-ROAM] t= <hero> pick-off-arrive target= after= dist= toKill= toDie= startToKill= startToDie= ... (once per run)
--   [SHy-ROAM] t= <hero> pick-off-end result=kill|leave|lost why= target= lasted= hp= toKill= toDie= dist= died=
--   The start, arrive and end lines end with the duel read's inputs (TeamRoam.PickOffInputs).
TeamRoam.PickOffRules = require(GetScriptDirectory() .. "/lib/systems/pick_off_rules")
-- A pick-off is running on this hero (Think skips its sticky-engage abort for it).
function TeamRoam.PickOffOn(target)
	local run = bot._pickOffRun
	if run == nil or target == nil then
		return false
	end
	local ok, same = pcall(function()
		return target:GetPlayerID() == run.pid
	end)
	return ok and same == true
end
-- The hero of player pid among the visible enemy heroes (a kept handle can read IsNull while the hero lives:
-- docs/BOT_API_RUNTIME.md), or nil.
function TeamRoam.PickOffFind(enemies, pid)
	for _, enemy in ipairs(enemies) do
		if enemy:GetPlayerID() == pid then
			return enemy
		end
	end
	return nil
end
-- The place read of a candidate: { dist, othersNearTarget, othersNearBot, unseenNear, underTower }. enemies: the
-- visible real enemy heroes (Fu.GetRealEnemyHeroes). Unseen enemies last seen near the target or the bot within
-- PickOffRules.UNSEEN_SECONDS count as backup (GetHeroLastSeenInfo, by player ID).
function TeamRoam.PickOffPlace(target, enemies)
	local Rules = TeamRoam.PickOffRules
	local targetLoc = target:GetLocation()
	local read = {
		dist = GetUnitToUnitDistance(bot, target),
		othersNearTarget = 0,
		othersNearBot = 0,
		unseenNear = 0,
		underTower = Fu.IsLocHaveTower(Rules.TOWER_RADIUS, true, targetLoc),
	}
	local seen = {}
	for _, enemy in ipairs(enemies) do
		seen[enemy:GetPlayerID()] = true
		if enemy ~= target and enemy:GetPlayerID() ~= target:GetPlayerID() then
			if GetUnitToUnitDistance(enemy, target) <= Rules.LONE_RADIUS then
				read.othersNearTarget = read.othersNearTarget + 1
			elseif GetUnitToUnitDistance(enemy, bot) <= Rules.LONE_RADIUS then
				read.othersNearBot = read.othersNearBot + 1
			end
		end
	end
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if not seen[pid] and IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local last = info ~= nil and info[1] or nil
			if
				last ~= nil
				and last.location ~= nil
				and (last.time_since_seen or math.huge) <= Rules.UNSEEN_SECONDS
				and (
					Fu.GetLocationToLocationDistance(last.location, targetLoc) <= Rules.LONE_RADIUS
					or GetUnitToLocationDistance(bot, last.location) <= Rules.LONE_RADIUS
				)
			then
				read.unseenNear = read.unseenNear + 1
			end
		end
	end
	return read
end
-- GetEstimatedDamageToTarget(available, to, ESTIMATE_SECONDS, DAMAGE_TYPE_ALL) of from, or 0. available = true counts
-- only the spells it can cast now (inferred from games 114-115: the read drops while a spell is cast).
function TeamRoam.PickOffEstimate(from, to, available)
	local ok, damage = pcall(function()
		return from:GetEstimatedDamageToTarget(available, to, TeamRoam.PickOffRules.ESTIMATE_SECONDS, DAMAGE_TYPE_ALL)
	end)
	return ok and type(damage) == "number" and damage or 0
end
-- Our attack damage per second against target, after its armour (GetActualIncomingDamage, physical), or 0.
function TeamRoam.PickOffAttackDps(target)
	local ok, dps = pcall(function()
		local hit = target:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		return hit / math.max(0.1, bot:GetSecondsPerAttack())
	end)
	return ok and type(dps) == "number" and dps or 0
end
-- The duel read (PickOffRules.Read, #350 games 114-115): toKill, toDie and its inputs { est, atk, burst }. Our
-- ready spells count once (the burst), the rest of the target's HP goes at our attack DPS. The target must be seen
-- (an unseen hero's GetHealth reads 666 and its damage 0: docs/BOT_API_RUNTIME.md).
function TeamRoam.PickOffDuel(target)
	local est = TeamRoam.PickOffEstimate(bot, target, true)
	local enemyEst = TeamRoam.PickOffEstimate(target, bot, true)
	local atk = TeamRoam.PickOffAttackDps(target)
	local toKill, toDie, burst = TeamRoam.PickOffRules.Read(bot:GetHealth(), target:GetHealth(), est, enemyEst, atk)
	return toKill, toDie, { est = est, enemyEst = enemyEst, atk = atk, burst = burst }
end
-- The inputs of the duel read for the start / arrive / end lines: est= (our estimate, ready spells), estAll= (every
-- spell, cooldown and mana ignored), atk= (attack DPS), burst=, enemyEst= / enemyEstAll= (the target's on us, for
-- toDie), targetHpAbs=, mp= (our mana), targetMs= / ms= (move speeds: does it walk away?).
function TeamRoam.PickOffInputs(target, duel)
	if target == nil or duel == nil then
		return "est=-1"
	end
	return string.format(
		"est=%.0f estAll=%.0f atk=%.0f burst=%.0f enemyEst=%.0f enemyEstAll=%.0f targetHpAbs=%.0f mp=%.2f ms=%.0f targetMs=%.0f",
		duel.est or -1,
		TeamRoam.PickOffEstimate(bot, target, false),
		duel.atk or -1,
		duel.burst or -1,
		duel.enemyEst or -1,
		TeamRoam.PickOffEstimate(target, bot, false),
		target:GetHealth(),
		bot:GetMana() / math.max(1, bot:GetMaxMana()),
		bot:GetCurrentMovementSpeed(),
		target:GetCurrentMovementSpeed()
	)
end
-- Enemy lane creeps within PickOffRules.WAVE_RADIUS of the bot on our half of the map (closer to our Ancient), and
-- the target's distance to the nearest of them (math.huge when none). The farm mode does not take a wave with an
-- enemy hero within 1600 of it, so a hero standing at the wave is fought there (PickOffRules.WaveFirst).
function TeamRoam.PickOffWave(target)
	local ourAncient, theirAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	if ourAncient == nil or theirAncient == nil then
		return 0, math.huge
	end
	local count, targetDist = 0, math.huge
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(TeamRoam.PickOffRules.WAVE_RADIUS, true) or {}) do
		if
			creep ~= nil
			and not creep:IsNull()
			and creep:IsAlive()
			and GetUnitToUnitDistance(creep, ourAncient) < GetUnitToUnitDistance(creep, theirAncient)
		then
			count = count + 1
			targetDist = math.min(targetDist, GetUnitToUnitDistance(creep, target))
		end
	end
	return count, targetDist
end
function TeamRoam.PickOffShort(unitName)
	return (string.gsub(unitName or "?", "npc_dota_hero_", ""))
end
-- Ends the running pick-off with its [SHy-ROAM] pick-off-end line (once per pick-off).
function TeamRoam.EndPickOff(run, why, now, dist, toKill, toDie, botDied, target, duel)
	local Rules = TeamRoam.PickOffRules
	bot._pickOffRun = nil
	local result = Rules.Result(why)
	if result ~= "kill" then
		bot._pickOffCooldownUntil = now + Rules.COOLDOWN
	end
	if
		engageTarget ~= nil
		and not engageTarget:IsNull()
		and engageTarget:IsHero()
		and engageTarget:GetPlayerID() == run.pid
	then
		engageTarget = nil
	end
	roamWhy = "pick-off-end/" .. why
	roamNoHold = true
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s pick-off-end result=%s why=%s target=%s lasted=%.1f hp=%.2f toKill=%.1f toDie=%.1f dist=%d died=%s from=%s arrived=%s badFor=%.1f startToKill=%.1f targetHp=%.2f %s",
			now,
			TeamRoam.PickOffShort(botName),
			result,
			why,
			TeamRoam.PickOffShort(run.name),
			now - run.at,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			toKill or -1,
			toDie or -1,
			dist or -1,
			tostring(botDied == true),
			run.from,
			tostring(run.arrivedAt ~= nil),
			run.duelBadAt ~= nil and now - run.duelBadAt or 0,
			run.startToKill or -1,
			duel ~= nil and target:GetHealth() / math.max(1, target:GetMaxHealth()) or -1,
			TeamRoam.PickOffInputs(duel ~= nil and target or nil, duel)
		)
	)
end
-- [SHy-ROAM] pick-off-arrive: once per pick-off, the first think within attack range + PickOffRules.ARRIVE_MARGIN of
-- the target, with the read there next to the start's (games 114-115: the start read was far better than this one).
function TeamRoam.PickOffArriveLog(run, target, now, dist, toKill, toDie, duel)
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s pick-off-arrive target=%s after=%.1f dist=%d toKill=%.1f toDie=%.1f startToKill=%.1f startToDie=%.1f hp=%.2f targetHp=%.2f casting=%s %s",
			now,
			TeamRoam.PickOffShort(botName),
			TeamRoam.PickOffShort(run.name),
			now - run.at,
			dist,
			toKill or -1,
			toDie or -1,
			run.startToKill or -1,
			run.startToDie or -1,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			target:GetHealth() / math.max(1, target:GetMaxHealth()),
			tostring(bot:IsCastingAbility() or bot:IsChanneling()),
			TeamRoam.PickOffInputs(target, duel)
		)
	)
end
-- A running pick-off: team roam's desire, or nil when it ended.
function TeamRoam.PickOffKeep(run, hpRatio, now)
	local Rules = TeamRoam.PickOffRules
	local botDied = not bot:IsAlive() or GetHeroDeaths(bot:GetPlayerID()) > run.deaths
	local targetDead = not IsHeroAlive(run.pid)
	local enemies = Fu.GetRealEnemyHeroes()
	local target = (not botDied and not targetDead) and TeamRoam.PickOffFind(enemies, run.pid) or nil
	local visible = target ~= nil and target:CanBeSeen()
	local attackable = visible and TeamRoam.CanBeAttacked(target)
	local place = attackable and TeamRoam.PickOffPlace(target, enemies) or {}
	local toKill, toDie, duel
	if attackable then
		toKill, toDie, duel = TeamRoam.PickOffDuel(target)
	end
	-- A read past the keep margin ends the pick-off only after PickOffRules.DUEL_GRACE, counted from the end of our cast
	-- or channel: a spell leaves the estimate before its damage lands (game 115 t=724: leshrac's pick-off on chen ended
	-- why=duel at dist 554 with chen at 0.90 HP; chen was at 0.69 at t=726).
	if
		duel ~= nil
		and Rules.KeepReadBad(toKill, toDie)
		and not (bot:IsCastingAbility() or bot:IsChanneling() or bot:IsUsingAbility())
	then
		run.duelBadAt = run.duelBadAt or now
	else
		run.duelBadAt = nil
	end
	if duel ~= nil and run.arrivedAt == nil and place.dist <= bot:GetAttackRange() + Rules.ARRIVE_MARGIN then
		run.arrivedAt = now
		TeamRoam.PickOffArriveLog(run, target, now, place.dist, toKill, toDie, duel)
	end
	local why = Rules.KeepWhy({
		botDied = botDied,
		targetDead = targetDead,
		visible = visible,
		attackable = attackable,
		dist = place.dist,
		othersNearTarget = place.othersNearTarget,
		othersNearBot = place.othersNearBot,
		unseenNear = place.unseenNear,
		underTower = place.underTower,
		toKill = toKill,
		toDie = toDie,
		duelBadFor = run.duelBadAt ~= nil and now - run.duelBadAt or 0,
		hp = hpRatio,
		retreating = bot:GetActiveMode() == BOT_MODE_RETREAT,
		age = now - run.at,
	})
	if why ~= nil then
		TeamRoam.EndPickOff(run, why, now, place.dist, toKill, toDie, botDied, target, duel)
		return nil
	end
	engageTarget = target
	bot:SetTarget(target)
	roamWhy = "hunt-pickoff/hero"
	return Rules.DESIRE
end
-- Start or keep a pick-off; returns team roam's desire, or nil (the other team roam rules decide).
function TeamRoam.PickOffStep(hpRatio)
	local Rules = TeamRoam.PickOffRules
	local now = DotaTime()
	local run = bot._pickOffRun
	if run ~= nil then
		return TeamRoam.PickOffKeep(run, hpRatio, now)
	end
	-- The start scan at most every SCAN_SECONDS per bot (two damage estimates per lone hero; CourierHunt does the same).
	if not isCore or now < 0 or now < (bot._pickOffScanAt or -99) then
		return nil
	end
	bot._pickOffScanAt = now + Rules.SCAN_SECONDS
	local activeMode = bot:GetActiveMode()
	local modeName = (activeMode == BOT_MODE_FARM and "farm") or (activeMode == BOT_MODE_LANING and "laning") or nil
	if modeName == nil then
		return nil
	end
	local farmWhy = bot._farmExitReason
	local from = Rules.From(modeName, farmWhy == "farming_camp" or farmWhy == "walk_to_camp", Fu.IsInLaningPhase())
	if from == nil then
		return nil
	end
	local botWhy = Rules.BotSkipWhy({
		core = true,
		hp = hpRatio,
		retreating = Fu.IsRetreating(bot),
		cooldown = (bot._pickOffCooldownUntil or -99) - now,
	})
	if botWhy ~= nil or TeamRoam.CanNotUseAttack(bot) then
		return nil
	end
	local enemies = Fu.GetRealEnemyHeroes()
	local best = nil
	for _, enemy in ipairs(enemies) do
		if
			enemy:CanBeSeen()
			and GetUnitToUnitDistance(bot, enemy) <= Rules.WALK_RANGE
			and TeamRoam.CanBeAttacked(enemy)
		then
			local read = TeamRoam.PickOffPlace(enemy, enemies)
			if Rules.PlaceSkipWhy(read) == nil then
				read.toKill, read.toDie, read.duel = TeamRoam.PickOffDuel(enemy)
				read.ratio = read.toKill / math.max(0.1, read.toDie)
				read.target = enemy
				if Rules.Beats(read.toKill, read.toDie) and (best == nil or read.ratio < best.ratio) then
					best = read
				end
			end
		end
	end
	if best == nil then
		return nil
	end
	local target = best.target
	local creeps, waveDist = TeamRoam.PickOffWave(target)
	if Rules.WaveFirst(creeps, waveDist) then
		if now >= (bot._pickOffWaveLogAt or -999) then
			bot._pickOffWaveLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s pick-off-skip why=wave target=%s toKill=%.1f toDie=%.1f creeps=%d from=%s dist=%d waveDist=%d",
					now,
					TeamRoam.PickOffShort(botName),
					TeamRoam.PickOffShort(target:GetUnitName()),
					best.toKill,
					best.toDie,
					creeps,
					from,
					best.dist,
					math.min(waveDist, 99999)
				)
			)
		end
		return nil
	end
	bot._pickOffRun = {
		pid = target:GetPlayerID(),
		name = target:GetUnitName(),
		at = now,
		from = from,
		deaths = GetHeroDeaths(bot:GetPlayerID()),
		startToKill = best.toKill,
		startToDie = best.toDie,
	}
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s pick-off target=%s toKill=%.1f toDie=%.1f from=%s why=wins dist=%d hp=%.2f targetHp=%.2f wave=%d waveDist=%d %s",
			now,
			TeamRoam.PickOffShort(botName),
			TeamRoam.PickOffShort(target:GetUnitName()),
			best.toKill,
			best.toDie,
			from,
			best.dist,
			hpRatio,
			target:GetHealth() / math.max(1, target:GetMaxHealth()),
			creeps,
			math.min(waveDist, 99999),
			TeamRoam.PickOffInputs(target, best.duel)
		)
	)
	engageTarget = target
	bot:SetTarget(target)
	roamWhy = "hunt-pickoff/hero"
	return Rules.DESIRE
end
-- Pick-off guarded: an error prints once per bot and leaves the other team roam rules to decide.
function TeamRoam.PickOff(hpRatio)
	local ok, desire = pcall(TeamRoam.PickOffStep, hpRatio)
	if ok then
		return desire
	end
	if not bot._pickOffErr then
		bot._pickOffErr = true
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s pick-off error=%s",
				DotaTime(),
				TeamRoam.PickOffShort(botName),
				tostring(desire)
			)
		)
	end
	return nil
end
function TeamRoam.WeakestUnitExceptRangeCanBeAttacked(isHero, isEnemy, minDistance, range, unit)
	local units = {}
	local weakest = nil
	local lowestHealth = 4999
	local health = 0
	if range > 1600 then
		range = 1600
	end
	if isHero then
		units = unit:GetNearbyHeroes(range, isEnemy, BOT_MODE_NONE)
	else
		units = unit:GetNearbyLaneCreeps(range, isEnemy)
	end
	for _, candidate in pairs(units) do
		if
			TeamRoam.IsValid(candidate)
			and GetUnitToUnitDistance(unit, candidate) > minDistance
			and TeamRoam.CanBeAttacked(candidate)
			and not candidate:HasModifier("modifier_crystal_maiden_frostbite")
		then
			health = candidate:GetHealth() / 1
			if health < lowestHealth then
				weakest = candidate
				lowestHealth = health
			end
		end
	end
	return weakest
end
function TeamRoam.GetNearbyLastHitCreep(ignoreAllyTargets, isEnemy, damage, range, unit)
	if range > 1600 then
		range = 1600
	end
	local creeps = unit:GetNearbyLaneCreeps(range, isEnemy)
	local damageType = DAMAGE_TYPE_PHYSICAL
	local unitName = unit:GetUnitName()
	if
		isEnemy
		and unitName == "npc_dota_hero_templar_assassin"
		and unit:HasModifier("modifier_templar_assassin_refraction_damage")
	then
		local ability = unit:GetAbilityByName("templar_assassin_refraction")
		local bonusDamage = ability:GetSpecialValueInt("bonus_damage")
		damage = damage + bonusDamage
	end
	if isEnemy and unitName == "npc_dota_hero_kunkka" then
		local ability = unit:GetAbilityByName("kunkka_tidebringer")
		if ability:IsFullyCastable() then
			local bonusDamage = ability:GetSpecialValueInt("damage_bonus")
			damage = damage + bonusDamage
		end
	end
	for _, creep in pairs(creeps) do
		if
			TeamRoam.CanBeAttacked(creep)
			and creep:GetHealth() < damage + 256
			and (ignoreAllyTargets or not TeamRoam.IsAllysTarget(creep))
			and (isEnemy or Fu.IsDeniableLaneCreep(creep))
		then
			local attackDelay = Fu.GetAttackProDelayTime(unit, creep)
			if isEnemy and unitName == "npc_dota_hero_antimage" and Fu.IsKeyWordUnit("ranged", creep) then
				local ability = unit:GetAbilityByName("antimage_mana_break")
				if ability:IsTrained() then
					local bonusDamage = 0.5 * ability:GetSpecialValueInt("mana_per_hit")
					damage = damage + bonusDamage
				end
			end
			local totalDamage = damage * 1
			if Fu.WillKillTarget(creep, totalDamage, damageType, attackDelay) then
				return creep
			end
		end
	end
	return nil
end
function TeamRoam.GetExceptRangeLastHitCreep(isEnemy, damage, minDistance, range, unit)
	local creep = TeamRoam.WeakestUnitExceptRangeCanBeAttacked(false, isEnemy, minDistance, range, unit)
	local damageType = DAMAGE_TYPE_PHYSICAL
	if TeamRoam.IsValid(creep) then
		if not isEnemy and creep:GetHealth() / creep:GetMaxHealth() >= 0.5 then
			return nil
		end
		damage = damage * 1
		local attackDelay = Fu.GetAttackProDelayTime(unit, creep)
		if Fu.WillKillTarget(creep, damage, damageType, attackDelay) then
			return creep
		end
	end
	return nil
end
function TeamRoam.IsLastHitCreep(creep, damage)
	if TeamRoam.CanBeAttacked(creep) then
		damage = damage * 1
		if
			creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL)
				+ Fu.GetCreepAttackProjectileWillRealDamage(creep, 0.66)
			> creep:GetHealth() + 1
		then
			return true
		end
	end
	return false
end
function TeamRoam.GetLastHitHealth(attacker, creep)
	if TeamRoam.CanBeAttacked(creep) then
		local damage = TeamRoam.GetAttackDamageToCreep(attacker) * 1
		return creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL)
	end
	return attacker:GetAttackDamage()
end
function TeamRoam.IsAllysTarget(unit)
	local bot = GetBot()
	local allyHeroes = bot:GetNearbyHeroes(1000, false, BOT_MODE_NONE)
	if #allyHeroes < 2 then
		return false
	end
	for _, ally in pairs(allyHeroes) do
		if ally ~= bot and not ally:IsIllusion() and (ally:GetTarget() == unit or ally:GetAttackTarget() == unit) then
			return true
		end
	end
	return false
end
function TeamRoam.IsEnemysTarget(unit)
	local bot = GetBot()
	local enemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(enemyHeroes) do
		if TeamRoam.IsValid(enemyHero) and Fu.GetProperTarget(enemyHero) == unit then
			return true
		end
	end
	return false
end
function TeamRoam.CanAttackTogether(unit)
	local allyHeroes = unit:GetNearbyHeroes(1200, false, BOT_MODE_NONE)
	local enemyHeroes = unit:GetNearbyHeroes(600, true, BOT_MODE_NONE)
	return unit ~= nil
		and unit:IsAlive()
		and not unit:IsIllusion()
		and Fu.GetProperTarget(unit) == nil
		and #allyHeroes >= 2
		and (enemyHeroes[1] == nil or enemyHeroes[1]:GetLevel() < 10)
end
function TeamRoam.GetMostDamageUnit(units)
	local mostDamage = 0
	local mostDamageUnit = nil
	for _, unit in pairs(units) do
		if
			unit ~= nil
			and unit:IsAlive()
			and Fu.GetProperTarget(unit) == nil
			and unit:GetAttackDamage() > mostDamage
		then
			mostDamage = unit:GetAttackDamage()
			mostDamageUnit = unit
		end
	end
	return mostDamageUnit
end
function TeamRoam.GetCanTogetherCount(allyHeroes)
	local count = 0
	for _, ally in pairs(allyHeroes) do
		if TeamRoam.IsValid(ally) and TeamRoam.CanAttackTogether(ally) then
			count = count + 1
		end
	end
	return count
end
function TeamRoam.IsOthersTarget(unit)
	local bot = GetBot()
	if TeamRoam.IsValid(unit) then
		if TeamRoam.IsAllysTarget(unit) then
			return true
		end
		if TeamRoam.IsEnemysTarget(unit) then
			return true
		end
		if TeamRoam.IsCreepTarget(unit) then
			return true
		end
		local enemyTowers = bot:GetNearbyTowers(1600, true)
		for _, tower in pairs(enemyTowers) do
			if Fu.IsValidBuilding(tower) and tower:GetAttackTarget() == unit then
				return true
			end
		end
		local allyTowers = bot:GetNearbyTowers(1600, false)
		for _, tower in pairs(allyTowers) do
			if Fu.IsValidBuilding(tower) and tower:GetAttackTarget() == unit then
				return true
			end
		end
	end
	return false
end
function TeamRoam.CanBeInVisible(unit)
	local enemyTowers = unit:GetNearbyTowers(800, true)
	if #enemyTowers > 0 or unit:HasModifier("modifier_item_dustofappearance") then
		return false
	end
	if unit:IsInvisible() then
		return true
	end
	local glimmerCape = Fu.IsItemAvailable("item_glimmer_cape")
	if glimmerCape ~= nil and glimmerCape:IsFullyCastable() then
		return true
	end
	local shadowBlade = Fu.IsItemAvailable("item_invis_sword")
	if shadowBlade ~= nil and shadowBlade:IsFullyCastable() then
		return true
	end
	local silverEdge = Fu.IsItemAvailable("item_silver_edge")
	if silverEdge ~= nil and silverEdge:IsFullyCastable() then
		return true
	end
	return false
end
local lastCampUpdateTime = 0
function TeamRoam.UpdateCommonCamp(creep, camps)
	if lastCampUpdateTime < DotaTime() - 3.0 then
		lastCampUpdateTime = DotaTime()
		for i = 1, #camps do
			if GetUnitToLocationDistance(creep, camps[i].cattr.location) < 500 then
				table.remove(camps, i)
				return camps
			end
		end
	end
	return camps
end
-- Help-core after a push window (RoamRules.HelpCoreAfterWindow, #12 game 131 fix): true while push.lua's window-end
-- withdraw (bot._windowEndWithdraw) runs and helping would take this bot deeper into their half, unless the core
-- fights within RoamRules.HELP_CORE_FIGHT_RADIUS of it and the fight read (Fu.WeAreStronger at the core) wins. Line
-- (at most every 3s per bot): [SHy-ROAM] help-core-skip why=enemy-half-after-window target= core= coreDist= fights=
-- stronger=.
function TeamRoam.HelpCoreBlockedAfterWindow(target)
	local windowEnd = bot._windowEndWithdraw
	if windowEnd == nil or not windowEnd.active or DotaTime() - windowEnd.at > 1 then
		return false
	end
	local enemyAncient = GetAncient(GetOpposingTeam())
	local deeper = enemyAncient ~= nil
		and GetUnitToUnitDistance(target, enemyAncient) < GetUnitToUnitDistance(bot, enemyAncient)
	local radius = RoamRules.HELP_CORE_FIGHT_RADIUS
	local core = Fu.GetClosestCore(bot, 3500)
	local coreDist = core ~= nil and GetUnitToUnitDistance(bot, core) or nil
	local coreFights = core ~= nil and (core:WasRecentlyDamagedByAnyHero(2) or Fu.IsValidHero(core:GetAttackTarget()))
	local stronger = coreFights and coreDist ~= nil and coreDist <= radius and Fu.WeAreStronger(core, radius) or false
	local help, why = RoamRules.HelpCoreAfterWindow({
		withdraw = true,
		deeper = deeper,
		coreDist = coreDist,
		coreFights = coreFights,
		stronger = stronger,
	})
	if help then
		return false
	end
	if DotaTime() >= (bot._helpCoreSkipLogAt or -999) then
		bot._helpCoreSkipLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s help-core-skip why=%s target=%s core=%s coreDist=%d fights=%s stronger=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				core ~= nil and (string.gsub(core:GetUnitName(), "npc_dota_hero_", "")) or "-",
				math.floor(coreDist or -1),
				tostring(coreFights),
				tostring(stronger)
			)
		)
	end
	return true
end
function TeamRoam.ConsiderHelpWhenCoreIsTargeted()
	if Fu.GetHP(bot) < 0.4 then
		return nil, false
	end
	if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.GetHP(bot) < 0.55 then
		return nil, false
	end
	local searchRange = 3500
	local modeDesire = bot:GetActiveModeDesire()
	local core = Fu.GetClosestCore(bot, searchRange)
	if
		core ~= nil
		and Fu.GetHP(core) > 0.2
		and (not Fu.IsCore(bot) or bot.isBear or Fu.IsCore(bot) and (not Fu.IsInLaningPhase() or Fu.IsInRange(
			bot,
			core,
			1600
		)))
		-- #165 (game 188): stays on in team roam, its own mode (RoamRules.HelpCoreAllowed).
		and RoamRules.HelpCoreAllowed(Fu.IsGoingOnSomeone(bot), bot:GetActiveMode() == BOT_MODE_TEAM_ROAM)
		and not (Fu.IsRetreating(bot) and modeDesire > 0.8)
	then
		local alliesNearCore = Fu.GetAlliesNearLoc(core:GetLocation(), 1200)
		local enemiesNearCore = Fu.GetEnemiesNearLoc(core:GetLocation(), 1600)
		if #enemiesNearCore > #alliesNearCore + 1 then
			return nil, false
		end
		for _, enemyHero in pairs(enemiesNearCore) do
			if
				Fu.IsValidHero(enemyHero)
				and GetUnitToUnitDistance(enemyHero, core) <= 1600
				and #alliesNearCore + 1 >= #enemiesNearCore
			then
				if
					enemyHero:GetAttackTarget() == core
					or Fu.IsChasingTarget(enemyHero, core)
					or core:WasRecentlyDamagedByHero(enemyHero, 2.5)
				then
					return enemyHero, true
				end
			end
		end
	end
	return nil, false
end
function TeamRoam.IsModeSuitToHitCreep(unit)
	local botMode = unit:GetActiveMode()
	local enemies = Fu.GetEnemyList(unit, 750)
	if #enemies >= 3 or enemies[1] ~= nil and enemies[1]:GetLevel() >= 8 then
		return false
	end
	if unit:HasModifier("modifier_axe_battle_hunger") then
		if #unit:GetNearbyLaneCreeps(unit:GetAttackRange() + 180, true) > 0 then
			return true
		end
	end
	if
		unit:GetLevel() <= 3
		and botMode ~= BOT_MODE_EVASIVE_MANEUVERS
		and (botMode ~= BOT_MODE_RETREAT or botMode == BOT_MODE_RETREAT and unit:GetActiveModeDesire() < 0.78)
	then
		return true
	end
	return botMode ~= BOT_MODE_ATTACK
		and botMode ~= BOT_MODE_EVASIVE_MANEUVERS
		and (botMode ~= BOT_MODE_RETREAT or botMode == BOT_MODE_RETREAT and unit:GetActiveModeDesire() < 0.68)
end
function TeamRoam.IsMostAttackDamage(unit)
	for _, ally in pairs(Fu.GetNearbyHeroes(unit, 800, false, BOT_MODE_NONE)) do
		if ally ~= unit and not TeamRoam.CanNotUseAttack(ally) and ally:GetAttackDamage() > unit:GetAttackDamage() then
			return false
		end
	end
	return true
end
function TeamRoam.ShouldNotRetreat(unit)
	do
		local alliesNearUnit = Fu.GetAlliesNearLoc(unit:GetLocation(), 1000)
		local enemiesNearUnit = Fu.GetEnemiesNearLoc(unit:GetLocation(), 1000)
		local isOutmatched = #alliesNearUnit < #enemiesNearUnit or not Fu.WeAreStronger(unit, 1000)
		if (unit:WasRecentlyDamagedByAnyHero(1.2) or unit:WasRecentlyDamagedByTower(1.2)) and isOutmatched then
			return false
		end
	end
	if
		unit:HasModifier("modifier_item_satanic_unholy")
		or unit:HasModifier("modifier_abaddon_borrowed_time")
		or unit:GetCurrentMovementSpeed() < 240 and not unit:HasModifier("modifier_arc_warden_spark_wraith_purge")
	then
		return true
	end
	local attackingAllies = Fu.GetNearbyHeroes(unit, 1000, false, BOT_MODE_ATTACK)
	if
		(unit:HasModifier("modifier_item_mask_of_madness_berserk") or Fu.CanIgnoreLowHp(unit))
		and (#attackingAllies >= 1 or Fu.GetHP(unit) > 0.6)
		and (unit:WasRecentlyDamagedByAnyHero(1) or unit:WasRecentlyDamagedByTower(1))
	then
		return true
	end
	local allies = Fu.GetAllyList(unit, 800)
	if #allies <= 1 then
		return false
	end
	if
		botName == "npc_dota_hero_medusa"
		or unit:FindItemSlot("item_abyssal_blade") >= 0
		or unit:HasModifier("modifier_muerta_pierce_the_veil_buff")
			and (unit:WasRecentlyDamagedByAnyHero(1) or Fu.GetHP(unit) > 0.2 or unit:WasRecentlyDamagedByTower(1))
			and #allies >= 3
			and #attackingAllies >= 1
	then
		return true
	end
	if botName == "npc_dota_hero_skeleton_king" and unit:GetLevel() >= 6 and #attackingAllies >= 1 then
		local reincarnationAbility = unit:GetAbilityByName("skeleton_king_reincarnation")
		if
			reincarnationAbility
			and reincarnationAbility:GetCooldownTimeRemaining() <= 1.0
			and unit:GetMana() >= 160
		then
			return true
		end
	end
	for _, ally in pairs(allies) do
		if Fu.IsValid(ally) then
			if
				Fu.GetHP(unit) >= 0.3
				and (
					Fu.GetHP(ally) > 0.88 and ally:GetLevel() >= 12 and ally:GetActiveMode() ~= BOT_MODE_RETREAT
					or ally:HasModifier("modifier_black_king_bar_immune")
					or ally:IsMagicImmune()
					or ally:HasModifier("modifier_item_mask_of_madness_berserk") and ally:GetAttackTarget() ~= nil
					or ally:HasModifier("modifier_abaddon_borrowed_time")
					or ally:HasModifier("modifier_item_satanic_unholy")
					or Fu.CanIgnoreLowHp(ally)
				)
			then
				return true
			end
		end
	end
	return false
end
local lastTowerAttackTime = 0
function TeamRoam.ShouldAttackTowerCreep(unit)
	if TeamRoam.CanNotUseAttack(unit) then
		return 0
	end
	if
		unit:GetLevel() > 2
		and unit:GetAnimActivity() == 1502
		and unit:GetTarget() == nil
		and unit:GetAttackTarget() == nil
		and TeamRoam.IsModeSuitToHitCreep(unit)
		and Fu.GetHP(unit) > 0.38
		and not unit:WasRecentlyDamagedByAnyHero(2.0)
	then
		local searchRange = math.min(unit:GetAttackRange() + 150, 1250)
		local allyLaneCreeps = unit:GetNearbyLaneCreeps(800, false)
		local enemyLaneCreeps = unit:GetNearbyLaneCreeps(800, true)
		local attackTime = unit:GetSecondsPerAttack() * 0.75
		local attackTarget = nil
		local enemyTowers = unit:GetNearbyTowers(searchRange, true)
		local moveSpeed = unit:GetCurrentMovementSpeed()
		if
			TeamRoam.CanBeAttacked(enemyTowers[1])
			and (enemyTowers[1]:GetAttackTarget() ~= unit or Fu.GetHP(unit) > 0.8)
			and #allyLaneCreeps > 0
			and lastTowerAttackTime < DotaTime() - 1.0
		then
			attackTarget = enemyTowers[1]
			local extraDistance = GetUnitToUnitDistance(unit, attackTarget) - unit:GetAttackRange()
			if extraDistance > 0 then
				attackTime = attackTime + extraDistance / moveSpeed
			end
			lastTowerAttackTime = DotaTime()
			return attackTime, attackTarget
		end
		local enemyBarracks = unit:GetNearbyBarracks(searchRange, true)
		if TeamRoam.CanBeAttacked(enemyBarracks[1]) and #allyLaneCreeps > 0 then
			attackTarget = enemyBarracks[1]
			local extraDistance = GetUnitToUnitDistance(unit, attackTarget) - unit:GetAttackRange()
			if extraDistance > 0 then
				attackTime = attackTime + extraDistance / moveSpeed
			end
			return attackTime, attackTarget
		end
		local enemyAncient = GetAncient(GetOpposingTeam())
		if
			Fu.IsInRange(unit, enemyAncient, searchRange + 80)
			and TeamRoam.CanBeAttacked(enemyAncient)
			and #enemyLaneCreeps == 0
		then
			attackTarget = enemyAncient
			local extraDistance = GetUnitToUnitDistance(unit, attackTarget) - unit:GetAttackRange()
			if extraDistance > 0 then
				attackTime = attackTime + extraDistance / moveSpeed
			end
			return attackTime, attackTarget
		end
	end
	local allyTowers = unit:GetNearbyTowers(1600, false)
	if allyTowers[1] == nil or not TeamRoam.IsMostAttackDamage(unit) or unit:GetLevel() > 12 then
		return 0, nil
	end
	if allyTowers[1] ~= nil and allyTowers[1]:GetAttackTarget() ~= nil then
		local towerTarget = allyTowers[1]:GetAttackTarget()
		local allyCreepsNear = unit:GetNearbyLaneCreeps(500, false)
		if
			not towerTarget:IsHero()
			and TeamRoam.CanBeAttacked(towerTarget)
			and #allyCreepsNear == 0
			and not TeamRoam.IsCreepTarget(towerTarget)
			and GetUnitToUnitDistance(unit, towerTarget) < unit:GetAttackRange() + 100
		then
			local towerHitDamage = TeamRoam.GetLastHitHealth(allyTowers[1], towerTarget)
			local unitHitDamage = TeamRoam.GetLastHitHealth(unit, towerTarget)
			local attackTime = unit:GetSecondsPerAttack() - 0.3
			local health = towerTarget:GetHealth()
			if
				towerHitDamage > unitHitDamage
				and health > towerHitDamage
				and health % towerHitDamage > unitHitDamage
			then
				return attackTime, towerTarget
			end
		end
	end
	return 0, nil
end
function ItemOpsDesire()
	if DotaTime() >= lastItemScanTime + 2.0 then
		for _, droppedItem in pairs(GetDroppedItemList()) do
			if droppedItem ~= nil then
				local itemName = droppedItem.item:GetName()
				if
					not Fu.Utils.SetContains(itemName) and not Fu.Utils.HasValue(Item["tEarlyConsumableItem"], itemName)
				then
					if
						(itemName == "item_aegis" or itemName == "item_roshans_banner")
						and Item.ShouldClaimRoshanDrop(bot, droppedItem.location, itemName)
					then
						itemToPickUp = droppedItem
					end
					if itemName == "item_cheese" and Fu.GetPosition(bot) <= 3 and not Fu.HasItem(bot, "item_aegis") then
						itemToPickUp = droppedItem
					end
					if itemName == "item_refresher_shard" then
						local mostUltimateCdUnit = Fu.GetMostUltimateCDUnit()
						if mostUltimateCdUnit ~= nil and mostUltimateCdUnit:IsBot() and bot == mostUltimateCdUnit then
							itemToPickUp = droppedItem
						end
					end
					local owner = droppedItem.owner
					-- Don't chase own lotuses/wards (handoffs / old lotus drops).
					if
						owner ~= nil
						and owner == bot
						and not string.find(itemName, "token")
						and itemName ~= "item_famango"
						and itemName ~= "item_great_famango"
						and itemName ~= "item_greater_famango"
						and itemName ~= "item_ward_observer"
						and itemName ~= "item_ward_sentry"
						and itemName ~= "item_ward_dispenser"
						and Item.RoshanClaimKind(itemName) == nil
						-- Lone Druid's hand-off to the bear (#341).
						and not Item.LdHandoff().LeaveForBear(bot, droppedItem, "item-ops")
					then
						itemToPickUp = droppedItem
					end
					if itemToPickUp ~= nil and GetItemCost(itemName) > minPickupItemCost then
						return RemapValClamped(
							Fu.Utils.GetLocationToLocationDistance(droppedItem.location, bot:GetLocation()),
							5000,
							0,
							BOT_ACTION_DESIRE_NONE,
							BOT_ACTION_DESIRE_VERYHIGH
						)
					end
				end
			end
		end
		lastItemScanTime = DotaTime()
	end
	TrySellOrDropItem()
	TrySwapInvItemForCheese()
	TrySwapInvItemForRefresherShard()
	TrySwapInvItemForClarity()
	TrySwapInvItemForFlask()
	TrySwapInvItemForMoonshard()
end
function ItemOpsThink()
	-- Picked before the hand-off began (#341): Lone Druid leaves it for the bear.
	if
		itemToPickUp ~= nil
		and not itemToPickUp.item:IsNull()
		and Item.LdHandoff().LeaveForBear(bot, itemToPickUp, "item-ops")
	then
		itemToPickUp = nil
	end
	if itemToPickUp ~= nil then
		if Fu.Item.GetEmptyInventoryAmount(bot) > 0 and not itemToPickUp.item:IsNull() then
			local itemName = itemToPickUp.item:GetName()
			if pickupAttempts >= 3 and not Utils.SetContains(itemName) then
				pickupAttempts = 0
				Utils.AddToSet(ignoredItems, itemToPickUp.item)
			end
			if not Utils.SetContains(itemName) and not Utils.HasValue(Item["tEarlyConsumableItem"], itemName) then
				if itemName == "item_aegis" or itemName == "item_roshans_banner" then
					if Item.ShouldClaimRoshanDrop(bot, itemToPickUp.location, itemName) then
						GoPickUpItem(itemToPickUp)
					end
				elseif itemName == "item_cheese" then
					if Fu.GetPosition(bot) <= 3 and not Fu.HasItem(bot, "item_aegis") then
						GoPickUpItem(itemToPickUp)
					end
				else
					GoPickUpItem(itemToPickUp)
				end
			end
		end
	end
end
function GoPickUpItem(droppedItem)
	local distance = GetUnitToLocationDistance(bot, droppedItem.location)
	if distance > 200 and distance < 2000 then
		bot:Action_MoveToLocation(droppedItem.location)
	elseif distance <= 100 then
		pickupAttempts = pickupAttempts + 1
		bot:Action_PickUpItem(droppedItem.item)
		return
	end
end
-- item_purchase_generic.lua sets bot._pullBackoff[name] when a backpack-to-inventory pull of that
-- item was reverted; the swaps below wait it out too instead of pulling the item again.
local function SwapBackedOff(itemName)
	if bot._pullBackoff == nil or (bot._pullBackoff[itemName] or -1) <= DotaTime() then
		return false
	end
	local slot = bot:FindItemSlot(itemName)
	if slot >= 6 and slot <= 8 and DotaTime() >= (bot._roamSwapSkipLogAt or -999) then
		bot._roamSwapSkipLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s roam-swap-skip %s backoff=%.0fs",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				itemName,
				bot._pullBackoff[itemName] - DotaTime()
			)
		)
	end
	return true
end
function TrySwapInvItemForClarity()
	if
		DotaTime() >= lastClaritySwapTime + 6.3
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and not SwapBackedOff("item_clarity")
	then
		local slot = bot:FindItemSlot("item_clarity")
		if slot and bot:GetItemSlotType(slot) == ITEM_SLOT_TYPE_BACKPACK then
			local targetSlot = Fu.Item.GetMainInvLessValItemSlot(bot)
			if targetSlot ~= -1 then
				bot:ActionImmediate_SwapItems(slot, targetSlot)
			end
		end
		lastClaritySwapTime = DotaTime()
	end
end
function TrySwapInvItemForFlask()
	if
		DotaTime() >= lastFlaskSwapTime + 6.2
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and not SwapBackedOff("item_flask")
	then
		local slot = bot:FindItemSlot("item_flask")
		if slot and bot:GetItemSlotType(slot) == ITEM_SLOT_TYPE_BACKPACK then
			local targetSlot = Fu.Item.GetMainInvLessValItemSlot(bot)
			if targetSlot ~= -1 then
				bot:ActionImmediate_SwapItems(slot, targetSlot)
			end
		end
		lastFlaskSwapTime = DotaTime()
	end
end
function TrySwapInvItemForMoonshard()
	if
		DotaTime() >= lastMoonShardSwapTime + 10.0
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and not SwapBackedOff("item_moon_shard")
	then
		local slot = bot:FindItemSlot("item_moon_shard")
		if slot and bot:GetItemSlotType(slot) == ITEM_SLOT_TYPE_BACKPACK then
			local targetSlot = Fu.Item.GetMainInvLessValItemSlot(bot)
			if targetSlot ~= -1 then
				bot:ActionImmediate_SwapItems(slot, targetSlot)
			end
		end
		lastMoonShardSwapTime = DotaTime()
	end
end
function TrySwapInvItemForCheese()
	if
		DotaTime() >= lastCheeseSwapTime + 2.3
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and not SwapBackedOff("item_cheese")
	then
		local slot = bot:FindItemSlot("item_cheese")
		if bot:GetItemSlotType(slot) == ITEM_SLOT_TYPE_BACKPACK then
			local targetSlot = Fu.Item.GetMainInvLessValItemSlot(bot)
			if targetSlot ~= -1 then
				bot:ActionImmediate_SwapItems(slot, targetSlot)
			end
		end
		lastCheeseSwapTime = DotaTime()
	end
end
function TrySwapInvItemForRefresherShard()
	if
		DotaTime() >= lastRefresherShardSwapTime + 2.2
		and bot:GetActiveMode() ~= BOT_MODE_WARD
		and not SwapBackedOff("item_refresher_shard")
	then
		local slot = bot:FindItemSlot("item_refresher_shard")
		if bot:GetItemSlotType(slot) == ITEM_SLOT_TYPE_BACKPACK then
			local targetSlot = Fu.Item.GetMainInvLessValItemSlot(bot)
			if targetSlot ~= -1 then
				bot:ActionImmediate_SwapItems(slot, targetSlot)
			end
		end
		lastRefresherShardSwapTime = DotaTime()
	end
end
function TrySellOrDropItem()
	if DotaTime() > 0 and DotaTime() - lastSellCheckTime > 3 then
		lastSellCheckTime = DotaTime()
		if bot:GetLevel() >= 6 and bot:GetNetWorth() >= 14000 and Utils.CountBackpackEmptySpace(bot) <= 1 then
			for i = 1, #Item["tEarlyConsumableItem"] do
				local itemName = Item["tEarlyConsumableItem"][i]
				local slot = bot:FindItemSlot(itemName)
				-- Sell only. A consumable dropped in the field was picked straight back up
				-- (by the engine's own item mode, nothing of ours picks these), then dropped
				-- again 3s later: Bristleback looped a Clarity at 55:30.
				-- Not the Magic Wand: it goes only for room, by the purchase script's full-inventory rule (#15,
				-- maintainer after game 106: "wand only sold when need a room").
				if itemName ~= "item_magic_wand" and slot >= 6 and slot <= 8 and bot:DistanceFromFountain() <= 300 then
					pcall(
						print,
						string.format(
							"[SHy-ITEM] t=%.0f %s consumable-sold %s",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							(string.gsub(itemName, "^item_", ""))
						)
					)
					bot:ActionImmediate_SellItem(bot:GetItemInSlot(slot))
				end
			end
		end
	end
end
function Fu.FindLeastExpensiveItemSlot()
	local lowestCost = 100000
	local cheapestSlot = -1
	for slot = 0, 5 do
		if
			bot:GetItemInSlot(slot) ~= nil
			and bot:GetItemInSlot(slot):GetName() ~= "item_aegis"
			and bot:GetItemInSlot(slot):GetName() ~= "item_rapier"
		then
			local itemName = bot:GetItemInSlot(slot):GetName()
			if
				Fu.Item.SwapOutValue(itemName) < lowestCost
				and not (itemName == "item_ward_observer" or itemName == "item_ward_sentry")
			then
				lowestCost = Fu.Item.SwapOutValue(itemName)
				cheapestSlot = slot
			end
		end
	end
	return cheapestSlot
end
-- Hold the desire through short dips while this mode is active (bots/lib/systems/mode_hold.lua).
GetDesire = require(GetScriptDirectory() .. "/lib/systems/mode_hold").Wrap(
	GetDesire,
	"team_roam",
	BOT_MODE_TEAM_ROAM,
	function()
		-- No bridge when the drop is on purpose (a hunt that ended, a special unit cut below retreat).
		return not roamNoHold
	end
)
if SafeCall then
	local originalGetDesire = GetDesire
	local originalThink = Think
	if originalGetDesire then
		GetDesire = SafeCall(originalGetDesire, 0, "TEAM_ROAM_GetDesire")
	end
	if originalThink then
		Think = SafeCall(originalThink, nil, "TEAM_ROAM_Think")
	end
end
TeamRoam.GetDesire = GetDesire
TeamRoam.Think = Think
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("team_roam.GetDesire", GetDesire)
	Think = Perf.Wrap("team_roam.Think", Think)
end
return TeamRoam
