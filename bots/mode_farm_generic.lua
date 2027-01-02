-- Farm mode. Decides when the bot keeps farming and when it leaves to defend a tower.
if
	GetBot():IsInvulnerable()
	or not GetBot():IsHero()
	or not string.find(GetBot():GetUnitName(), "hero")
	or GetBot():IsIllusion()
then
	return
end
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
local CustomizeGeneral = require(GetScriptDirectory() .. "/customize/general")
local FarmDefend = require(GetScriptDirectory() .. "/lib/systems/farm_defend")
local MatchTrace = require(GetScriptDirectory() .. "/lib/systems/match_trace")
local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
-- Human orders (#222): a camp the human pinged (bots/lib/systems/human_orders.lua).
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
local bot = GetBot()
local FarmMode = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
-- #227: the team danger map (no solo farm where 3+ enemies could arrive).
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
-- #333: the team's wave watch (one bot goes to an enemy wave walking to our T1/T2), on FarmMode: no new chunk local.
FarmMode.WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
-- #116: the bot's Madstone estimate (camp clears) and the lane slack while it still needs Madstone; on FarmMode too.
FarmMode.Madstone = require(GetScriptDirectory() .. "/lib/systems/madstone")
FarmMode.MadstoneRules = require(GetScriptDirectory() .. "/lib/systems/madstone_rules")
local radiantBaseLocation = Vector(-7174.000000, -6671.00000, 0.000000)
local direBaseLocation = Vector(7023.000000, 6450.000000, 0.000000)
local botName = bot:GetUnitName()
local secondOfMinute = 0
local preferredCamp = nil
local lastDesireLogTime = 0
local availableCamps = {}
local laneCreeps = {}
local farmState = 0
local farmStateNone = 0
local farmStateCamp = 1
local teamPlayers = nil
local lanes = { LANE_TOP, LANE_MID, LANE_BOT }
local lastAssembleTime = 0
local lastTeamActivityTime = 0
local lastKillCheckTime = 0
local killCheckInterval = 5.0
local allyKills = 0
local enemyKills = 0
local loseKillGap = RandomInt(35, 45)
local winKillGap = RandomInt(24, 34)
local positionChecked = false
local isOfflaner = false
local isMidlaner = false
local isCarry = false
local team = GetTeam()
local enemyHumanCount, enemyBotCount = Fu.Utils.NumHumanBotPlayersInTeam(GetOpposingTeam())
local allyHumanCount, allyBotCount = Fu.Utils.NumHumanBotPlayersInTeam(team)
local lastCacheCleanupTime = -100
local modeLocaleKeys = {
	[BOT_MODE_LANING] = "mode_laning",
	[BOT_MODE_FARM] = "mode_farming",
	[BOT_MODE_PUSH_TOWER_TOP] = "mode_pushing",
	[BOT_MODE_PUSH_TOWER_MID] = "mode_pushing",
	[BOT_MODE_PUSH_TOWER_BOT] = "mode_pushing",
	[BOT_MODE_DEFEND_TOWER_TOP] = "mode_defending",
	[BOT_MODE_DEFEND_TOWER_MID] = "mode_defending",
	[BOT_MODE_DEFEND_TOWER_BOT] = "mode_defending",
	[BOT_MODE_RETREAT] = "mode_retreating",
	[BOT_MODE_ROSHAN] = "mode_roshan",
	[BOT_MODE_ATTACK] = "mode_fighting",
	[BOT_MODE_ROAM] = "mode_roaming",
	[BOT_MODE_TEAM_ROAM] = "mode_fighting",
	[BOT_MODE_SIDE_SHOP] = "mode_tormentor",
}
if BOT_MODE_WATCHER then
	modeLocaleKeys[BOT_MODE_WATCHER] = "mode_tormentor"
end
-- Short modes that used to print as "busy".
if BOT_MODE_WARD then
	modeLocaleKeys[BOT_MODE_WARD] = "mode_warding"
end
if BOT_MODE_RUNE then
	modeLocaleKeys[BOT_MODE_RUNE] = "mode_rune"
end
if BOT_MODE_ITEM then
	modeLocaleKeys[BOT_MODE_ITEM] = "mode_item"
end
function FarmMode.GetModeLocaleKey(mode)
	return modeLocaleKeys[mode] or "mode_other"
end
if bot.farmLocation == nil then
	bot.farmLocation = bot:GetLocation()
end
-- [SHy-FARM] lines, at most one per 5s per bot.
local function FarmLog(fmt, ...)
	if DotaTime() < (bot._farmOhaLogAt or -999) then
		return
	end
	bot._farmOhaLogAt = DotaTime() + 5
	pcall(print, string.format(fmt, ...))
end
local function ShortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function CampLoc(camp)
	return camp ~= nil and camp.cattr ~= nil and camp.cattr.location or nil
end
local function CampKey(camp)
	local loc = CampLoc(camp)
	if loc == nil then
		return "none"
	end
	return string.format("%.0f,%.0f", loc.x, loc.y)
end
-- Every preferredCamp change goes through here. Game 062, 13:46-13:56: Dazzle walked back and forth by
-- our bottom T1 in farm mode with no mode flip; the target camp kept changing and nothing said so.
-- [SHy-FARM] camp-switch names a change to a different camp, including a drop and a new pick within 30s
-- (A -> none -> B), with the reason; n= counts the switches since the last printed line (5s throttle).
local campChosenAt = nil
local lastCampKey, lastCampAt, lastDropWhy = nil, -999, nil
local campSwitchLogAt, campSwitchCount = -999, 0
-- Camp memory (FarmRules.ReuseDroppedCamp): the camp dropped for a soft reason (mode end, mode-not-suitable,
-- withdraw), read again by PickCamp. keptFrom: the first drop time of a camp picked again from the memory. When
-- that camp is dropped again within 3s (a pick / drop cycle: the desire picks it and the same call drops it),
-- the memory keeps the first drop time, so the cycle does not restart the 30s on every drop; a camp farmed
-- longer after its reuse starts a new 30s when it is dropped.
local keptCamp = { key = nil, at = nil, why = nil }
local keptFrom = { key = nil, at = nil }
local campKeptLogAt, campKeptCount, campKeptSinceSwitch = -999, 0, 0
local function SetPreferredCamp(camp, why)
	local now = DotaTime()
	local fromKey = preferredCamp ~= nil and CampKey(preferredCamp) or nil
	local toKey = camp ~= nil and CampKey(camp) or nil
	-- #333: the reason a camp visit's camp was dropped or switched, for [SHy-FARM] camp-left (FarmMode.FinishStep).
	FarmMode.NoteCampChange(fromKey, toKey, why)
	preferredCamp = camp
	if toKey == fromKey then
		return
	end
	if toKey == nil then
		local heldFor = campChosenAt ~= nil and now - campChosenAt or math.huge
		lastCampKey, lastCampAt, lastDropWhy = fromKey, now, why
		campChosenAt = nil
		if FarmRules.SOFT_DROP[why] then
			-- The latest drop and whether farm itself was the active mode (FarmRules.UnsuitedWait, #140).
			keptCamp.lastAt = now
			keptCamp.selfDrop = bot:GetActiveMode() == BOT_MODE_FARM
			local droppedAt = now
			if keptFrom.key == fromKey and keptFrom.at ~= nil and heldFor < 3 then
				droppedAt = keptFrom.at
			end
			keptCamp.key, keptCamp.at, keptCamp.why = fromKey, droppedAt, why
		else
			keptCamp.key = nil
		end
		return
	end
	campChosenAt = now
	keptCamp.key = nil
	if why ~= "kept" then
		keptFrom.key, keptFrom.at = nil, nil
	end
	local prevKey = fromKey
	local switchWhy = why
	if prevKey == nil and lastCampKey ~= nil and now - lastCampAt <= 30 then
		prevKey = lastCampKey
		switchWhy = tostring(lastDropWhy) .. ">" .. why
	end
	lastCampKey, lastCampAt = toKey, now
	if prevKey == nil or prevKey == toKey then
		return
	end
	campSwitchCount = campSwitchCount + 1
	-- More than 3 switches in 20s (FarmRules.CampFlipStep, #12 game 132): one [SHy-FARM] camp-flip line per 20s.
	bot._campFlipTimes = bot._campFlipTimes or {}
	local flipN, flipping = FarmRules.CampFlipStep(bot._campFlipTimes, now)
	if flipping and now >= (bot._campFlipLogAt or -999) then
		bot._campFlipLogAt = now + FarmRules.CAMP_FLIP_WINDOW
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s camp-flip n=%d why=%s from=%s to=%s",
				now,
				ShortName(bot),
				flipN,
				switchWhy,
				prevKey,
				toKey
			)
		)
	end
	if now >= campSwitchLogAt then
		campSwitchLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s camp-switch from=%s to=%s why=%s n=%d kept=%d",
				now,
				ShortName(bot),
				prevKey,
				toKey,
				switchWhy,
				campSwitchCount,
				campKeptSinceSwitch
			)
		)
		campSwitchCount = 0
		campKeptSinceSwitch = 0
	end
end
-- Camp memory (FarmRules.ReuseDroppedCamp): a camp dropped on mode end, mode-not-suitable or withdraw is
-- picked again for 30s if it is still allowed and not cleared. [SHy-FARM] camp-kept prints a reuse that
-- differs from the plain nearest pick (10s throttle, n= reuses since the last line); camp-switch lines carry
-- kept= (reuses since the last switch line).
local function FindKeptCamp(camps, why, nearest)
	if keptCamp.key == nil then
		return nil
	end
	local now = DotaTime()
	for _, camp in ipairs(camps) do
		if CampKey(camp) == keptCamp.key then
			local loc = CampLoc(camp)
			local keptDist = GetUnitToLocationDistance(bot, loc)
			local nearestDist = nearest ~= nil and GetUnitToLocationDistance(bot, CampLoc(nearest)) or nil
			if
				FarmRules.ReuseDroppedCamp(now, why, keptCamp.why, keptCamp.at, keptDist, nearestDist)
				and Fu.Site.IsTheClosestOne(bot, loc)
				-- The camp gate (#140): the type's level, HP to start, the laning-phase limits.
				and Fu.Site.CampAllowed(bot, camp)
			then
				return camp, keptDist, nearestDist
			end
			return nil
		end
	end
	return nil
end
local function PickCamp(camps, why)
	camps = camps or {}
	-- During an enemy-half withdraw and for a while after a window-end walk (#12 game 132 fix): our own camps in our
	-- half only, the window-end goal camp first. Was any camp, which the withdraw dropped again (withdraw>pick).
	local setWhy = why
	local ownHalf = FarmMode.OwnHalfOnly()
	if ownHalf then
		local goalCamp = FarmMode.WindowEndGoalCamp()
		if goalCamp ~= nil then
			bot._windowEndGoal.used = true
			SetPreferredCamp(goalCamp, "window-end-goal")
			return preferredCamp
		end
		camps = FarmMode.OwnHalfCamps(camps)
		-- This walk home's own-half pick again after a soft drop of it (FarmMode.OwnHalfPickCamp, #87 item 204).
		local ownPick = FarmMode.OwnHalfPickCamp(camps)
		if ownPick ~= nil then
			SetPreferredCamp(ownPick, "own-half-kept")
			return preferredCamp
		end
		if why == "pick" then
			setWhy = "own-half"
		end
	end
	local nearest = Fu.Site.GetClosestNeutralSpwan(bot, camps)
	local kept, keptDist, nearestDist = nil, nil, nil
	if preferredCamp == nil then
		kept, keptDist, nearestDist = FindKeptCamp(camps, why, nearest)
	end
	if kept ~= nil then
		local now = DotaTime()
		-- Counted only where the memory changed the pick (the plain pick would take another camp).
		local differs = CampKey(kept) ~= CampKey(nearest)
		if differs then
			campKeptCount = campKeptCount + 1
			campKeptSinceSwitch = campKeptSinceSwitch + 1
		end
		if differs and now >= campKeptLogAt then
			campKeptLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s camp-kept camp=%s drop=%s age=%.1f dist=%.0f nearest=%s nearestDist=%.0f n=%d",
					now,
					ShortName(bot),
					keptCamp.key,
					tostring(keptCamp.why),
					now - (keptCamp.at or now),
					keptDist or -1,
					CampKey(nearest),
					nearestDist or -1,
					campKeptCount
				)
			)
			campKeptCount = 0
		end
		keptFrom.key, keptFrom.at = keptCamp.key, keptCamp.at
		SetPreferredCamp(kept, "kept")
	else
		SetPreferredCamp(nearest, setWhy)
	end
	if ownHalf then
		FarmMode.NoteOwnHalfPick(preferredCamp)
	end
	return preferredCamp
end
-- #140 (live game 180): the camp pick takes the camp worth the most gold per second, not the nearest one
-- (Fu.Site.GetClosestNeutralSpwan answers with Site.PickValueCamp while this flag is set), and a camp the level gate
-- dropped a moment ago is not picked again (FarmRules.UnsuitedWait: the pick / drop on every think walked the bot to it
-- and back). A wrapper, so PickCamp keeps main's lines (other tracked PRs change them).
do
	local BasePickCamp = PickCamp
	PickCamp = function(camps, why)
		if
			preferredCamp == nil
			and keptCamp.key ~= nil
			and FarmRules.UnsuitedWait(DotaTime(), keptCamp.why, keptCamp.selfDrop, keptCamp.lastAt)
		then
			return nil
		end
		local keepKey = lastCampKey ~= nil and DotaTime() - (lastCampAt or -999) <= 30 and lastCampKey or nil
		bot._farmValuePick = { keyOf = CampKey, keepKey = keepKey }
		-- A camp dropped as mode-not-suitable a moment ago, under any mode: the memory sits this pick out
		-- (FarmRules.MemoryWait, game 182 13:11 camp-kept n=17). Put back when nothing was picked.
		local hiddenKey = nil
		if
			preferredCamp == nil
			and keptCamp.key ~= nil
			and FarmRules.MemoryWait(DotaTime(), keptCamp.why, keptCamp.lastAt)
		then
			hiddenKey = keptCamp.key
			keptCamp.key = nil
		end
		local ok, picked = pcall(BasePickCamp, camps, why)
		bot._farmValuePick = nil
		if hiddenKey ~= nil and keptCamp.key == nil and preferredCamp == nil then
			keptCamp.key = hiddenKey
		end
		if not ok then
			error(picked, 0)
		end
		return picked
	end
end
-- Where our wave on a camp's lane is compared with the camp, toward their Ancient: the camp's nearest lane,
-- our lane front's distance to their Ancient and the camp's. Cached 2s per camp: farm's desire runs every
-- think, and the lane lookups add up over ~13 enemy camps.
local function CampDepths(camp)
	local campLoc = CampLoc(camp)
	local enemyAncient = GetAncient(GetOpposingTeam())
	if campLoc == nil or enemyAncient == nil then
		return nil
	end
	bot._campCover = bot._campCover or {}
	local key = CampKey(camp)
	local cached = bot._campCover[key]
	if cached ~= nil and DotaTime() < cached.until_ then
		return cached
	end
	local lane, laneDist = nil, math.huge
	for _, candidate in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local along = GetAmountAlongLane(candidate, campLoc)
		if along ~= nil and along.distance < laneDist then
			lane, laneDist = candidate, along.distance
		end
	end
	if lane == nil then
		return nil
	end
	local ancientLoc = enemyAncient:GetLocation()
	cached = {
		lane = lane,
		wave = Fu.GetLocationToLocationDistance(GetLaneFrontLocation(GetTeam(), lane, 0), ancientLoc),
		camp = Fu.GetLocationToLocationDistance(campLoc, ancientLoc),
		until_ = DotaTime() + 2,
	}
	bot._campCover[key] = cached
	return cached
end
local function LaneBehind(lane)
	local states = Fu.Utils.GameStates
	local untilAt = states ~= nil and states.enemyHalfOff ~= nil and states.enemyHalfOff[lane] or nil
	return untilAt ~= nil and untilAt > DotaTime()
end
-- While behind or with fewer heroes alive (keepOwnSide): an enemy camp stays open where our wave on its lane
-- is deeper than the camp, that lane is not the one marked behind, and no enemy hero was seen within 2500 of
-- it in the last 5s (FarmRules.EnemyCampOpenWhileBehind). Logs a camp when it opens, and when an open camp
-- closes again (blocked is the default and not printed); at most one line per 5s per bot, a change held
-- back by the throttle prints later.
local campOpenLogged = {}
local campOpenLogAt = -999
local function CampOpenWhileBehind(camp)
	local depths = CampDepths(camp)
	if depths == nil then
		return false, "no-lane"
	end
	local campLoc = CampLoc(camp)
	local enemiesNear = #Fu.GetLastSeenEnemiesNearLoc(campLoc, 2500)
	local open, why = FarmRules.EnemyCampOpenWhileBehind(depths.wave, depths.camp, LaneBehind(depths.lane), enemiesNear)
	local key = CampKey(camp)
	if (campOpenLogged[key] or false) ~= open and DotaTime() >= campOpenLogAt then
		campOpenLogAt = DotaTime() + 5
		campOpenLogged[key] = open
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s behind-camp %s why=%s lane=%d campToAncient=%d waveToAncient=%d enemies=%d alive=%d/%d at=%s",
				DotaTime(),
				ShortName(bot),
				open and "allow" or "block",
				why,
				depths.lane,
				depths.camp,
				depths.wave,
				enemiesNear,
				Fu.GetNumOfAliveHeroes(false),
				Fu.GetNumOfAliveHeroes(true),
				key
			)
		)
	end
	return open, why
end
-- Otherwise an enemy camp is fine only when our wave on its lane is at least as deep toward their Ancient as
-- the camp: the wave gives vision and draws them. Game 039, 27:00: Phantom Lancer farmed Dire camps with our
-- bottom wave pushed back toward us.
local function EnemyCampCovered(camp)
	local depths = CampDepths(camp)
	if depths == nil then
		return true
	end
	local covered = FarmRules.EnemyCampCovered(depths.wave, depths.camp)
	if not covered and DotaTime() >= (bot._farmSideLogAt or -999) then
		bot._farmSideLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s enemy-camp-uncovered lane=%d campToAncient=%d waveToAncient=%d at=%s",
				DotaTime(),
				ShortName(bot),
				depths.lane,
				depths.camp,
				depths.wave,
				CampKey(camp)
			)
		)
	end
	return covered
end
-- The camp rules of this think (set by the desire, read again by Think when it re-picks a camp, so Think
-- no longer picks from the unfiltered team table a camp the desire drops a moment later).
local keepOwnSideNow, aliveEnemyCountNow = false, 5
local function CampAllowedBySide(camp)
	if not Fu.Site.IsEnemyCamp(camp) or Fu.IsInLaningPhase() then
		return true
	end
	if keepOwnSideNow then
		return (CampOpenWhileBehind(camp))
	end
	-- With at most 2 enemies alive the enemy jungle is open anyway.
	return aliveEnemyCountNow <= 2 or EnemyCampCovered(camp)
end
-- Team danger map (#227, bots/lib/systems/danger_map.lua): after the laning phase a farm spot (camp, lane front or
-- the wave next to the bot) is skipped when no ally is within 1500 of it and 3+ enemies could reach it within 5s, or
-- it is on the far side (enemy camp, or nearer their living towers than ours) with 2+ enemies able to reach it or 3+
-- enemies missing. Game 073: 29 of 86 deaths with no ally within 1200, 22 of them against 3-5 enemies, 9 of those
-- with farm active in the 30s before. When every camp is skipped the list is empty (alt=none): the farm then takes
-- a safe lane, the idle walk or the team. [SHy-DANGER] farm-skip names a spot when its skip reason changes (5s
-- throttle per bot; a change held back prints later), with the spot taken instead (alt=).
-- Game 084 (t=1023-1029, Underlord at our mid T2, no enemy seen): a missing enemy's reach grows to 4500, so 4 missing
-- enemies closed the wave under our own tower, and farm, assemble and push took turns 16 times in 20s. Now:
-- - a lane wave or front our tower covers (T1: 1100, T2 and deeper: 1900 from it; DangerMap.Rules.OwnTowerCover)
--   counts only the enemies seen in the last 2s ([SHy-DANGER] farm-keep why=own-tower);
-- - a spot skipped for danger stays skipped 10s (DangerMap.Rules.HoldSkip; held=yes on farm-skip), by its name
--   (wave, lane<N>, camp key), so the farm does not pick and drop it every think;
-- - with nothing left (a wave or lane front skipped for danger, no camp) the bot waits for the safest wave by our towers
--   (SafestTowerWave, [SHy-DANGER] farm-keep why=no-alt) instead of leaving farm.
local DangerRules = DangerMap.Rules
local dangerLogged, dangerLogAt = {}, -999
-- One answer per spot per danger snapshot (rebuilt every 0.5s): the farm desire asks for every camp every think.
local spotCache, spotCacheAt = {}, nil
local skipHolds = {} -- spot name -> DangerRules.HoldSkip entry
local keepLogAt = {} -- farm-keep throttle per reason
local waveSkippedNow = false -- a lane wave or lane front was skipped for danger in this desire (GetDesireHelper resets it)
local NO_DANGER = { danger = 0, seen = 0, missing = 0, allies = 0, ownTower = -1, covered = false }
local function LogDangerKeep(why, spot, loc, info)
	if DotaTime() < (keepLogAt[why] or -999) then
		return
	end
	keepLogAt[why] = DotaTime() + 10
	pcall(
		print,
		string.format(
			"[SHy-DANGER] t=%.0f %s farm-keep why=%s spot=%s danger=%d visible=%d missing=%d ownTower=%.0f dist=%.0f",
			DotaTime(),
			ShortName(bot),
			why,
			spot,
			info.danger,
			info.seen,
			info.missing,
			info.ownTower,
			GetUnitToLocationDistance(bot, loc)
		)
	)
end
-- holdKey: the spot's name for the skip hold (wave, lane<N>, camp key; nil = no hold). isWave: a lane wave or front
-- (our tower's cover can keep it). Returns the skip reason (nil = farm it), the numbers (DangerMap.FarmSkip) and
-- whether the reason comes from the hold only.
local function SpotDangerWhy(loc, enemyCamp, holdKey, isWave)
	if loc == nil or Fu.IsInLaningPhase() then
		return nil, NO_DANGER, false
	end
	local snap = DangerMap.Snapshot()
	local at = snap ~= nil and snap.at or nil
	if at ~= spotCacheAt then
		spotCache, spotCacheAt = {}, at
	end
	local key = (math.floor(loc.x) * 100000 + math.floor(loc.y)) * 2 + (isWave and 1 or 0)
	local info = spotCache[key]
	if info == nil then
		local _
		_, info = DangerMap.FarmSkip(bot, loc, enemyCamp, isWave)
		spotCache[key] = info
	end
	local why = info.why
	if holdKey ~= nil then
		why, skipHolds[holdKey] = DangerRules.HoldSkip(skipHolds[holdKey], DotaTime(), info.why, info.covered)
	end
	if why ~= nil then
		waveSkippedNow = waveSkippedNow or isWave == true
	elseif info.kept ~= nil then
		LogDangerKeep(info.kept, holdKey or "-", loc, info)
	end
	return why, info, why ~= nil and info.why == nil
end
-- skips: DangerSkipEntry for spots skipped this call; clear: keys of spots that are not skipped (their logged state
-- resets). alt: the spot farmed instead, as text (or a function for it).
local function LogDangerSkips(skips, clear, alt)
	for _, key in ipairs(clear or {}) do
		dangerLogged[key] = nil
	end
	if skips == nil or DotaTime() < dangerLogAt then
		return
	end
	local first, changed = nil, 0
	for _, skip in ipairs(skips) do
		if dangerLogged[skip.key] ~= skip.why then
			changed = changed + 1
			first = first or skip
		end
	end
	if first == nil then
		return
	end
	dangerLogAt = DotaTime() + 5
	for _, skip in ipairs(skips) do
		dangerLogged[skip.key] = skip.why
	end
	local info = first.info
	pcall(
		print,
		string.format(
			"[SHy-DANGER] t=%.0f %s farm-skip spot=%s why=%s danger=%d visible=%d missing=%d allies=%d ownTower=%.0f held=%s dist=%.0f alt=%s n=%d",
			DotaTime(),
			ShortName(bot),
			first.key,
			first.why,
			info.danger,
			info.seen,
			info.missing,
			info.allies,
			info.ownTower,
			first.held and "yes" or "no",
			GetUnitToLocationDistance(bot, first.loc),
			type(alt) == "function" and alt() or tostring(alt),
			changed
		)
	)
end
local function DangerSkipEntry(key, loc, why, info, held)
	return { key = key, why = why, info = info, held = held == true, loc = loc }
end
local function CampAllowed(camp)
	if not CampAllowedBySide(camp) then
		return false
	end
	return SpotDangerWhy(CampLoc(camp), Fu.Site.IsEnemyCamp(camp), CampKey(camp), false) == nil
end
-- No alternative left (game 084 t=1028: lane2 skipped, alt=camp:none, then farm-left:end_fallback): the lane front
-- on our half with the fewest seen enemies near our towers (DangerRules.SafestTowerWave). The bot waits for it at
-- the edge of the tower's cover (DangerRules.CoverPoint), where the wave is farmed with only seen enemies counting.
-- Returns the spot and the lane candidate, or nil.
local function SafestTowerWave()
	local ourFountain, enemyFountain = Fu.GetTeamFountain(), Fu.GetEnemyFountain()
	local cands = {}
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local front = GetLaneFrontLocation(GetTeam(), lane, 0)
		local dist = GetUnitToLocationDistance(bot, front)
		if dist < 6000 and Fu.GetDistance(front, ourFountain) < Fu.GetDistance(front, enemyFountain) then
			local towerDist, _, tower = DangerMap.OwnTower(front)
			if tower ~= nil then
				cands[#cands + 1] = {
					key = "lane" .. lane,
					lane = lane,
					front = front,
					tower = tower,
					seen = DangerMap.SeenDanger(front),
					ownTower = towerDist,
					dist = dist,
				}
			end
		end
	end
	local best = DangerRules.SafestTowerWave(cands)
	if best == nil then
		return nil
	end
	local radius = (best.tower.tier or 1) >= 2 and DangerRules.COVER_DEEP or DangerRules.COVER_T1
	local x, y = DangerRules.CoverPoint(best.front.x, best.front.y, best.tower.x, best.tower.y, radius)
	local to = Vector(x, y, best.front.z or 0)
	if not IsLocationPassable(to) then
		to = Fu.AdjustLocationWithOffsetTowardsFountain(to, 200)
	end
	if not IsLocationPassable(to) or #Fu.GetLastSeenEnemiesNearLoc(to, 1600) > 0 then
		return nil
	end
	return to, best
end
-- The no-alternative keep (DangerRules.KeepStep; game 087: none of 6 farm-keep why=no-alt lines held, each was
-- followed within 2-4s by a camp pick or another spot). The wait point was chosen again on every think, only while
-- the farm had no camp at all, and Think walked past it to the lane front. Now the first choice is kept: no camp is
-- picked while it holds (Fu.Site.GetClosestNeutralSpwan drops camps another farming ally is nearer to, so the
-- allowed list flickers), Think waits at the point and hits the kept wave's creeps there, and the keep ends on
-- danger, low HP, the front leaving our towers, another mode for 4s, the wave farmed, a cap, or (after 8s with no
-- creeps yet) a camp. [SHy-DANGER] farm-keep why=no-alt at the start, farm-keep-end with lh= (last hits) at the end.
local noAltKeep = nil
local noAltRetryAt = -999
local keepEndLogAt, keepEndCount = -999, 0
local function NoAltKeepCreep()
	if noAltKeep == nil then
		return nil
	end
	local weakest, minHealth = nil, math.huge
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if
			Fu.IsValid(creep)
			and Fu.CanBeAttacked(creep)
			and GetUnitToLocationDistance(creep, noAltKeep.to) <= DangerRules.KEEP_REACH
			and creep:GetHealth() < minHealth
		then
			weakest, minHealth = creep, creep:GetHealth()
		end
	end
	return weakest
end
local function EndNoAltKeep(why)
	local keep = noAltKeep
	if keep == nil then
		return
	end
	noAltKeep = nil
	if why ~= "farmed" and why ~= "alt" then
		noAltRetryAt = DotaTime() + DangerRules.KEEP_RETRY
	end
	keepEndCount = keepEndCount + 1
	if DotaTime() < keepEndLogAt then
		return
	end
	keepEndLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-DANGER] t=%.0f %s farm-keep-end why=%s spot=%s held=%.0f lh=%d creeps=%s farm=%s dist=%.0f n=%d",
			DotaTime(),
			ShortName(bot),
			why,
			keep.key,
			DotaTime() - keep.startedAt,
			bot:GetLastHits() - keep.lastHits,
			keep.creepsAt ~= nil and "yes" or "no",
			bot:GetActiveMode() == BOT_MODE_FARM and "yes" or "no",
			GetUnitToLocationDistance(bot, keep.to),
			keepEndCount
		)
	)
	keepEndCount = 0
end
local function StartNoAltKeep()
	if DotaTime() < noAltRetryAt then
		return nil
	end
	local to, best = SafestTowerWave()
	if to == nil then
		return nil
	end
	local walk = GetUnitToLocationDistance(bot, to) / math.max(bot:GetCurrentMovementSpeed(), 100)
	noAltKeep = {
		key = best.key,
		lane = best.lane,
		to = to,
		startedAt = DotaTime(),
		untilT = DangerRules.KeepUntil(DotaTime(), walk),
		lastHits = bot:GetLastHits(),
	}
	pcall(
		print,
		string.format(
			"[SHy-DANGER] t=%.0f %s farm-keep why=no-alt spot=%s visible=%d missing=%d ownTower=%.0f wait=%.0f dist=%.0f until=%.0f farm=%s",
			DotaTime(),
			ShortName(bot),
			best.key,
			best.seen,
			DangerMap.Missing(),
			best.ownTower,
			Fu.GetDistance(to, best.front),
			GetUnitToLocationDistance(bot, to),
			noAltKeep.untilT - DotaTime(),
			bot:GetActiveMode() == BOT_MODE_FARM and "yes" or "no"
		)
	)
	return to
end
-- One desire think of the keep: the wait point, or nil when it ended.
local function TickNoAltKeep(camps)
	local keep = noAltKeep
	if keep == nil then
		return nil
	end
	local now = DotaTime()
	local front = GetLaneFrontLocation(GetTeam(), keep.lane, 0)
	local towerDist = DangerMap.OwnTower(front)
	local frontOk = towerDist <= DangerRules.FALLBACK_TOWER_REACH
		and Fu.GetDistance(front, Fu.GetTeamFountain()) < Fu.GetDistance(front, Fu.GetEnemyFountain())
	local campAllowed = false
	if now - keep.startedAt >= DangerRules.KEEP_MIN and keep.creepsAt == nil then
		campAllowed = Fu.Site.GetClosestNeutralSpwan(bot, camps or {}) ~= nil
	end
	local why = DangerRules.KeepStep(keep, now, {
		lowHp = bot:GetHealth() <= 200,
		seen = DangerMap.SeenDanger(front),
		enemiesNear = #Fu.GetLastSeenEnemiesNearLoc(keep.to, 1600),
		frontOk = frontOk,
		farmActive = bot:GetActiveMode() == BOT_MODE_FARM,
		creeps = NoAltKeepCreep() ~= nil and 1 or 0,
		campAllowed = campAllowed,
	})
	if why ~= nil then
		EndNoAltKeep(why)
		return nil
	end
	return keep.to
end
local function FilterCamps(camps)
	local allowed, skips, clear = {}, nil, {}
	for _, camp in ipairs(camps or {}) do
		if CampAllowedBySide(camp) then
			local loc = CampLoc(camp)
			local why, info, held = SpotDangerWhy(loc, Fu.Site.IsEnemyCamp(camp), CampKey(camp), false)
			if why == nil then
				allowed[#allowed + 1] = camp
				clear[#clear + 1] = CampKey(camp)
			else
				skips = skips or {}
				skips[#skips + 1] = DangerSkipEntry(CampKey(camp), loc, why, info, held)
			end
		end
	end
	if skips ~= nil then
		LogDangerSkips(skips, clear, function()
			return CampKey(Fu.Site.GetClosestNeutralSpwan(bot, allowed))
		end)
	else
		LogDangerSkips(nil, clear, nil)
	end
	return allowed
end
-- Base siege (bots/lib/systems/defend.lua Defend.GetBaseSiege: 3+ enemy heroes at a T3, barracks,
-- T4 or the Ancient, kept 10s after the last sighting).
local function BaseSiege()
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	if siege ~= nil and DotaTime() - siege.at <= 10 then
		return siege
	end
	return nil
end
-- Game 037 (30:34 and 33:36, 3-0 each): farm (lane creeps at the Dire T2) kept heroes on the Dire
-- side with all five Dire alive and Dire ahead. On the enemy side (Fu.IsInEnemyArea) after the
-- laning phase, farm walks the bot back to our nearest tower when: push found us behind on the lane
-- he is on (push.lua sets GameStates.enemyHalfOff[lane] for 20s), we have fewer heroes alive (lost
-- the last fight), or enemies seen near outnumber allies near. A started walk goes on until he is
-- within 600 of the tower point (25s at most), so he does not turn around at the IsInEnemyArea line.
local FARM_WITHDRAW_DESIRE = 0.5
-- A lane push.lua found us behind on (flag still set), or nil.
local function BehindLaneNear(radius)
	local states = Fu.Utils.GameStates
	if states == nil or states.enemyHalfOff == nil then
		return nil
	end
	for lane, untilAt in pairs(states.enemyHalfOff) do
		if
			untilAt > DotaTime() and (radius == nil or GetAmountAlongLane(lane, bot:GetLocation()).distance <= radius)
		then
			return lane
		end
	end
	return nil
end
-- The window-end walk stopped by a stay answer (FarmRules.WindowEndWalkStops, #87 game 276 fix: Undying's deep-base
-- walk of t=2827 stopped within 1.5 s with no line; he died in Radiant's base at t=2832, allies=1 against 4). Line
-- (once per window end and why per bot): [SHy-FARM] window-end-walk-stop why= walk= since= hp= allies= near= alive=
-- deep= at=. walk: the walk's own why; since: seconds the walk ran; allies: our other heroes within 1600 now (the
-- allies stay reads the most within 1600 over 3 s); near: within 1200 (the death line's allies=); deep: within
-- PushRules.WINDOW_END_DEEP_RADIUS of their Ancient now.
function FarmMode.LogWindowEndWalkStop(windowEnd)
	local key = tostring(windowEnd.endAt) .. ":" .. tostring(windowEnd.why)
	if bot._windowEndWalkStopLogged == key or Fu.IsMeepoClone(bot) then
		return
	end
	bot._windowEndWalkStopLogged = key
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local enemyAncient = GetAncient(GetOpposingTeam())
	local deep = enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) <= PushRules.WINDOW_END_DEEP_RADIUS
	local loc = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s window-end-walk-stop why=%s walk=%s since=%.1f hp=%.2f allies=%d near=%d alive=%d/%d deep=%d at=%.0f,%.0f",
			DotaTime(),
			ShortName(bot),
			tostring(windowEnd.why),
			tostring(bot._windowEndWalkWhy or "-"),
			DotaTime() - (bot._farmWithdrawStart or DotaTime()),
			Fu.GetHP(bot),
			math.max(0, #(Fu.GetAlliesNearLoc(loc, 1600) or {}) - 1),
			math.max(0, #(Fu.GetAlliesNearLoc(loc, 1200) or {}) - 1),
			Fu.GetNumOfAliveHeroes(false),
			Fu.GetNumOfAliveHeroes(true),
			deep and 1 or 0,
			loc.x,
			loc.y
		)
	)
end
-- #87 item 342 diagnostic (headless games 328 / 329, build a780b37): after `window-end-walk-stop why=safe` bots still
-- walked to our half (329 t=3558-3574: Dazzle, Earthshaker, Beastmaster `[SHy-HOMEWALK] mode=farm/0.55` at about
-- 810,800; Techies `camp-kept drop=withdraw` at t=3469, 6 s after his safe stop at t=3463). The safe stop clears the
-- window-end walk; what walks them on is the older general own-half withdraw below (game 131 / 132: behind on a lane
-- within 2500, fewer of ours alive, or last-seen enemies within 2500 outnumbering ours within 1600), whose
-- enemy-half-withdraw line is muted. This line names which reason took the bot, once per safe stop per bot, when that
-- withdraw starts a walk within WINDOW_END_WITHDRAW_SECONDS of the stop: [SHy-FARM] after-safe-withdraw why= since=
-- lane= enemies= allies= alive= at= to= (lane: the behind lane, - for the others; enemies / allies: the outnumbered
-- read, -1 for the others).
function FarmMode.LogAfterSafeWithdraw(why, to)
	local stop = bot._farmSafeStop
	if stop == nil or stop.logged or Fu.IsMeepoClone(bot) then
		return
	end
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local since = DotaTime() - stop.at
	if since > PushRules.WINDOW_END_WITHDRAW_SECONDS then
		bot._farmSafeStop = nil
		return
	end
	stop.logged = true
	local read = bot._farmWithdrawRead or {}
	local loc = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s after-safe-withdraw why=%s since=%.1f lane=%s enemies=%d allies=%d alive=%d/%d at=%.0f,%.0f to=%.0f,%.0f",
			DotaTime(),
			ShortName(bot),
			tostring(why),
			since,
			tostring(read.lane or "-"),
			read.enemies or -1,
			read.allies or -1,
			Fu.GetNumOfAliveHeroes(false),
			Fu.GetNumOfAliveHeroes(true),
			loc.x,
			loc.y,
			to ~= nil and to.x or 0,
			to ~= nil and to.y or 0
		)
	)
end
-- After a safe stop, `behind` and `fewer-alive` start no walk home while FarmRules.AfterSafeFreeStep holds (#87 D2,
-- goodnight 2027-01-02): armed in EnemyHalfWithdrawWhy by FarmMode.ArmAfterSafeFree (bot._farmSafeFree, its own
-- state: the diagnostic's bot._farmSafeStop lapses after 25 s, this one only when a read fails). Read at most once a
-- second, from
-- the top of GetDesireHelper so no early return there skips a failing read. The unaccounted count is the window-end
-- tick's own while it is fresh (the same window end, read within 1 s), else this bot's five last-seen reads
-- (Push.WindowEndUnaccounted), only while the state is on. The alive counts are the ones the withdraw reads
-- (Fu.GetNumOfAliveHeroes). Line (once, when it ends): [SHy-FARM] after-safe-free-end why=unaccounted|deficit|new-window
-- since= unaccounted= alive=ours/theirs arm=stop|safe edge= (since: seconds from the arming; arm / edge: as armed,
-- FarmMode.ArmAfterSafeFree). Returns free.
function FarmMode.AfterSafeFreeTick()
	local free = bot._farmSafeFree
	if free == nil or free.ended then
		return false
	end
	local now = DotaTime()
	if now - (free.readAt or -999) < 1 then
		return free.on == true
	end
	free.readAt = now
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local windowEnd = bot._windowEndWithdraw
	local unaccounted
	if
		windowEnd ~= nil
		and windowEnd.unaccountedEnd == free.endAt
		and type(windowEnd.unaccounted) == "number"
		and now - (windowEnd.unaccountedAt or -999) <= 1
	then
		unaccounted = windowEnd.unaccounted
	else
		unaccounted = Push.WindowEndUnaccounted()
	end
	local ours, theirs = Fu.GetNumOfAliveHeroes(false), Fu.GetNumOfAliveHeroes(true)
	local newWindow = Push.AdvantageActive(GetTeam()) or Push.WindowEndAt(GetTeam()) ~= free.endAt
	local on, endWhy = FarmRules.AfterSafeFreeStep({
		ended = false,
		newWindow = newWindow,
		alliesAlive = ours,
		enemiesAlive = theirs,
		unaccounted = unaccounted,
	})
	free.on, free.unaccounted, free.ours, free.theirs = on, unaccounted, ours, theirs
	if not on then
		free.ended = true
		if not Fu.IsMeepoClone(bot) then
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s after-safe-free-end why=%s since=%.1f unaccounted=%d alive=%d/%d arm=%s edge=%d",
					now,
					ShortName(bot),
					tostring(endWhy),
					now - free.at,
					type(unaccounted) == "number" and unaccounted or -1,
					ours,
					theirs,
					tostring(free.arm or "-"),
					free.edge or -1
				)
			)
		end
	end
	return on
end
-- A withdraw reason the after-safe free held off (#87 D2). Line (once per safe stop and reason): [SHy-FARM]
-- after-safe-free why=behind|fewer-alive unaccounted= alive=ours/theirs since= lane= arm=stop|safe edge= (lane: the
-- behind lane, -; arm / edge: FarmMode.ArmAfterSafeFree).
function FarmMode.LogAfterSafeFree(why, lane)
	local free = bot._farmSafeFree
	if free == nil or Fu.IsMeepoClone(bot) then
		return
	end
	free.logged = free.logged or {}
	if free.logged[why] then
		return
	end
	free.logged[why] = true
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s after-safe-free why=%s unaccounted=%d alive=%d/%d since=%.1f lane=%s arm=%s edge=%d",
			DotaTime(),
			ShortName(bot),
			tostring(why),
			free.unaccounted or -1,
			free.ours or -1,
			free.theirs or -1,
			DotaTime() - free.at,
			tostring(lane or "-"),
			tostring(free.arm or "-"),
			free.edge or -1
		)
	)
end
-- Arms the after-safe free (#87 D9, goodnight 2027-01-02, amends D2): on a fresh window-end tick (the caller's 1 s)
-- whose answer is safe and kept for this window end (safeEnd == endAt), with no farm window-end walk running, for a bot
-- whose walk just stopped there (arm=stop) or that was already safe with no walk (arm=safe). Only while the tick's
-- enemy-edge read is under FarmRules.AFTER_SAFE_FREE_EDGE_MAX (a later tick of the same window end may arm), and once
-- per bot per window end (FarmRules.AfterSafeFreeArms). arm=stop when a farm window-end walk ran for this bot in this
-- window end (bot._farmWalkRanEnd), else safe; edge: the edge read at the arming. An arming with no safe stop in this
-- window end also starts the diagnostic's bot._farmSafeStop (after-safe-withdraw), which the walk stop sets itself.
function FarmMode.ArmAfterSafeFree(windowEnd)
	if windowEnd.why ~= "safe" then
		return
	end
	local armed = bot._farmSafeFree
	local edge = windowEnd.unaccountedEnd == windowEnd.endAt and windowEnd.edgeEnemies or nil
	if
		not FarmRules.AfterSafeFreeArms({
			active = windowEnd.active,
			why = windowEnd.why,
			endAt = windowEnd.endAt,
			safeEnd = windowEnd.safeEnd,
			walking = bot._farmWithdrawWhy == "window-end",
			armedEnd = armed ~= nil and armed.endAt or nil,
			edge = edge,
		})
	then
		return
	end
	local now = DotaTime()
	local arm = bot._farmWalkRanEnd == windowEnd.endAt and "stop" or "safe"
	bot._farmSafeFree = { at = now, endAt = windowEnd.endAt, arm = arm, edge = edge }
	if bot._farmSafeStop == nil or bot._farmSafeStop.endAt ~= windowEnd.endAt then
		bot._farmSafeStop = { at = now, endAt = windowEnd.endAt }
	end
	FarmMode.AfterSafeFreeTick()
end
local function EnemyHalfWithdrawWhy()
	-- After a push window ended, a bot that pushed in it and stands in their half or at their tower with too few allies
	-- (push.lua Push.WindowEndWithdrawTick, #12 game 131 fix): before the laning / 10-minute gates and the camp skip.
	local windowEnd = bot._windowEndWithdraw
	if windowEnd ~= nil and DotaTime() - windowEnd.at <= 1 then
		if windowEnd.active then
			-- The walk's own why (deep-base / enemy-half / tower / low-alone), for the stop line below.
			bot._windowEndWalkWhy = windowEnd.why
			-- A walk ran in this window end: the after-safe free's arm=stop (FarmMode.ArmAfterSafeFree, #87 D9).
			bot._farmWalkRanEnd = windowEnd.endAt
			return "window-end"
		end
		-- A fight it wins, a finish, allies, a group push it joins (game 186 fix), a new window, the strength push's
		-- close-out (#405 / #87) or the base close-out (#87 game 244 decision) stop that walk at once (no why=finish
		-- walk below; FarmRules.WindowEndWalkStops).
		if bot._farmWithdrawWhy == "window-end" and FarmRules.WindowEndWalkStops(windowEnd.why) then
			FarmMode.LogWindowEndWalkStop(windowEnd)
			bot._farmWithdrawTo, bot._farmWithdrawWhy = nil, nil
			-- For FarmMode.LogAfterSafeWithdraw (#87 item 342 diagnostic).
			if windowEnd.why == "safe" then
				bot._farmSafeStop = { at = DotaTime(), endAt = windowEnd.endAt }
			end
		end
		-- The after-safe free (#87 D2 / D9): armed on this think, before the reasons below, after a walk stop or with no
		-- walk at all.
		FarmMode.ArmAfterSafeFree(windowEnd)
	end
	-- The general withdraw's reads, for FarmMode.LogAfterSafeWithdraw (set below on the branch that answers).
	bot._farmWithdrawRead = nil
	if Fu.IsInLaningPhase() or DotaTime() < 10 * 60 or not Fu.IsInEnemyArea(bot) then
		return nil
	end
	local aliveAllies = Fu.GetNumOfAliveHeroes(false)
	local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
	if Fu.DoesTeamHaveAegis() and aliveAllies >= 4 then
		return nil
	end
	local why = nil
	local behindLane = BehindLaneNear(2500)
	if behindLane ~= nil then
		why = "behind"
	elseif aliveEnemies > aliveAllies then
		why = "fewer-alive"
	end
	-- After a safe stop these two start no walk while the free holds (#87 D2): on to the outnumbered read below, which
	-- reads where their heroes are (no withdraw-skip, no return here).
	if FarmRules.AfterSafeFreeSuppresses(why) and FarmMode.AfterSafeFreeTick() then
		FarmMode.LogAfterSafeFree(why, behindLane)
		why = nil
	end
	if why ~= nil then
		bot._farmWithdrawRead = { lane = behindLane }
	end
	if why ~= nil then
		-- Not while farming toward (within 3000) a camp the farm rules allow in this state: one of ours, or an
		-- enemy camp behind our deeper wave (CampOpenWhileBehind). Otherwise the withdraw walks the bot home
		-- and the farm picks the same camp again. Only when farm is the active mode and the camp was already
		-- the target a second ago (the desire re-picks a camp every think, active or not).
		local campLoc = CampLoc(preferredCamp)
		if
			campLoc ~= nil
			and bot:GetActiveMode() == BOT_MODE_FARM
			and campChosenAt ~= nil
			and DotaTime() - campChosenAt >= 1
			and GetUnitToLocationDistance(bot, campLoc) <= 3000
			and (not Fu.Site.IsEnemyCamp(preferredCamp) or CampOpenWhileBehind(preferredCamp))
		then
			FarmLog(
				"[SHy-FARM] t=%.0f %s withdraw-skip why=%s camp=%s own=%s",
				DotaTime(),
				ShortName(bot),
				why,
				CampKey(preferredCamp),
				tostring(not Fu.Site.IsEnemyCamp(preferredCamp))
			)
			return nil
		end
		return why
	end
	local enemiesNear = #Fu.GetLastSeenEnemiesNearLoc(bot:GetLocation(), 2500)
	local alliesNear = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
	if enemiesNear > alliesNear then
		bot._farmWithdrawRead = { enemies = enemiesNear, allies = alliesNear }
		-- Not for a bot pushing within 3000 of their Ancient (#12, game 068 50:33-51:01: four Dire at Radiant's open
		-- Ancient were walked home at 0.5 because the five Radiant last seen at their fountain counted as near).
		-- Push and retreat keep their own enemy checks there.
		local enemyAncient = GetAncient(GetOpposingTeam())
		if
			DotaTime() - (bot._pushActiveAt or -999) <= 2
			and enemyAncient ~= nil
			and GetUnitToUnitDistance(bot, enemyAncient) <= 3000
		then
			FarmLog(
				"[SHy-FARM] t=%.0f %s withdraw-skip why=outnumbered-at-ancient push=%.2f enemies=%d allies=%d dist=%d",
				DotaTime(),
				ShortName(bot),
				bot.pushDesire or 0,
				enemiesNear,
				alliesNear,
				math.floor(GetUnitToUnitDistance(bot, enemyAncient))
			)
			-- A walk home already started would go on as why=finish.
			bot._farmWithdrawTo = nil
			return nil
		end
		return "outnumbered"
	end
	return nil
end
local function NearestOwnTower()
	local best, bestDistance = nil, math.huge
	for _, towerId in ipairs({
		TOWER_TOP_1,
		TOWER_TOP_2,
		TOWER_TOP_3,
		TOWER_MID_1,
		TOWER_MID_2,
		TOWER_MID_3,
		TOWER_BOT_1,
		TOWER_BOT_2,
		TOWER_BOT_3,
	}) do
		local tower = GetTower(GetTeam(), towerId)
		if tower ~= nil and tower:IsAlive() then
			local distance = GetUnitToUnitDistance(bot, tower)
			if distance < bestDistance then
				best, bestDistance = tower, distance
			end
		end
	end
	if best == nil then
		return GetAncient(GetTeam()):GetLocation(), nil
	end
	-- The tower too (second value), for the window-end goal's tower= (FarmRules.WindowEndHomeGoal).
	return Fu.AdjustLocationWithOffsetTowardsFountain(best:GetLocation(), 400), best
end
-- Meepo: another body with an enemy hero within 1200 that took hero damage in the last 3s (as
-- mode_rune_generic.lua RuneMode.MeepoBodyInFight), unless that fight is clearly lost: 2+ enemy
-- heroes there and more than our heroes there (Meepo bodies count as one). Returns the body and
-- the two counts, or nil.
local function MeepoBodyInFight()
	for _, meepo in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			meepo ~= bot
			and Fu.IsValidHero(meepo)
			and meepo:GetUnitName() == "npc_dota_hero_meepo"
			and meepo:WasRecentlyDamagedByAnyHero(3.0)
		then
			local enemies = 0
			for _, enemy in ipairs(meepo:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
					enemies = enemies + 1
				end
			end
			if enemies >= 1 then
				local allies = 1
				for _, ally in ipairs(meepo:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
					if
						Fu.IsValidHero(ally)
						and not ally:IsIllusion()
						and ally:GetUnitName() ~= "npc_dota_hero_meepo"
					then
						allies = allies + 1
					end
				end
				if enemies < 2 or enemies <= allies then
					return meepo, enemies, allies
				end
			end
		end
	end
	return nil
end
-- Idle fallback. Game 062, 30:30-31:50: after a wipe, Medusa, Leshrac and Nature's Prophet stood still
-- ~80s at the top lane with farm 0.06 (end_fallback) and Valve's assemble 0.10-0.11 as the best modes.
-- When the active (best) mode's desire stays under 0.15 for 10s while the bot does nothing
-- (FarmRules.IdleStep), farm takes over at IDLE_FALLBACK_DESIRE and walks to the nearest of: a wave on
-- our half with no enemy seen near it, a camp on our side; else to the team. It holds until the bot is
-- there, another mode wants more, or 25s passed (FarmRules.IdleHoldEnds).
local IDLE_FALLBACK_DESIRE = 0.3
local idleState = {}
local idleHold = nil
local idleModeNames = nil
local function ModeName(mode)
	if idleModeNames == nil then
		idleModeNames = {}
		for name, id in pairs({
			none = BOT_MODE_NONE,
			laning = BOT_MODE_LANING,
			attack = BOT_MODE_ATTACK,
			roam = BOT_MODE_ROAM,
			retreat = BOT_MODE_RETREAT,
			secret_shop = BOT_MODE_SECRET_SHOP,
			side_shop = BOT_MODE_SIDE_SHOP,
			push_top = BOT_MODE_PUSH_TOWER_TOP,
			push_mid = BOT_MODE_PUSH_TOWER_MID,
			push_bot = BOT_MODE_PUSH_TOWER_BOT,
			defend_top = BOT_MODE_DEFEND_TOWER_TOP,
			defend_mid = BOT_MODE_DEFEND_TOWER_MID,
			defend_bot = BOT_MODE_DEFEND_TOWER_BOT,
			assemble = BOT_MODE_ASSEMBLE,
			team_roam = BOT_MODE_TEAM_ROAM,
			farm = BOT_MODE_FARM,
			defend_ally = BOT_MODE_DEFEND_ALLY,
			evasive = BOT_MODE_EVASIVE_MANEUVERS,
			roshan = BOT_MODE_ROSHAN,
			item = BOT_MODE_ITEM,
			ward = BOT_MODE_WARD,
			rune = BOT_MODE_RUNE,
		}) do
			idleModeNames[id] = name
		end
	end
	return idleModeNames[mode] or tostring(mode)
end
-- Modes that wait on purpose at a low desire (rune: holding the river spot for the bounty; ward, shops, item).
-- (pairs over a keyed table: a mode constant this game lacks is just skipped)
local idleWaitModes = {}
for _, mode in pairs({
	rune = BOT_MODE_RUNE,
	ward = BOT_MODE_WARD,
	secret_shop = BOT_MODE_SECRET_SHOP,
	side_shop = BOT_MODE_SIDE_SHOP,
	item = BOT_MODE_ITEM,
}) do
	idleWaitModes[mode] = true
end
local function IdleBusy()
	return not bot:IsAlive()
		or not IsPlayerBot(bot:GetPlayerID())
		or bot.isBear
		or bot:HasModifier("modifier_arc_warden_tempest_double")
		or Fu.IsInLaningPhase()
		or idleWaitModes[bot:GetActiveMode()] == true
		or bot:HasModifier("modifier_fountain_aura_buff") and (Fu.GetHP(bot) < 0.95 or Fu.GetMP(bot) < 0.95)
		or bot:IsChanneling()
		or bot:IsCastingAbility()
		or bot:IsUsingAbility()
		or bot:GetAttackTarget() ~= nil
		or Fu.IsAttacking(bot)
		or #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) > 0
end
-- Where an idle bot goes: the nearest wave on our half or own camp (more than 800 away, so not where it
-- already stands), else the middle of the alive allies.
local function IdleTarget()
	local best, bestDist, bestKind, bestCamp = nil, math.huge, nil, nil
	local ourFountain, enemyFountain = Fu.GetTeamFountain(), Fu.GetEnemyFountain()
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local front = GetLaneFrontLocation(GetTeam(), lane, 0)
		local dist = GetUnitToLocationDistance(bot, front)
		if
			dist > 800
			and dist < bestDist
			and Fu.GetDistance(front, ourFountain) < Fu.GetDistance(front, enemyFountain)
			and not LaneBehind(lane)
			and #Fu.GetLastSeenEnemiesNearLoc(front, 1600) == 0
			and IsLocationPassable(front)
			and SpotDangerWhy(front, false, "lane" .. lane, true) == nil
		then
			best, bestDist, bestKind = front, dist, "wave-" .. lane
		end
	end
	for _, camp in ipairs(Fu.Role["availableCampTable"] or {}) do
		local loc = CampLoc(camp)
		-- The danger map's skip too (#227): with no safe wave or camp the walk goes to the team.
		if
			loc ~= nil
			and not Fu.Site.IsEnemyCamp(camp)
			and not Fu.Site.IsCampDangerous(bot, camp)
			and SpotDangerWhy(loc, false, CampKey(camp), false) == nil
		then
			local dist = GetUnitToLocationDistance(bot, loc)
			if dist > 800 and dist < bestDist then
				best, bestDist, bestKind, bestCamp = loc, dist, "camp", camp
			end
		end
	end
	if best ~= nil then
		return best, bestKind, bestCamp
	end
	local sumX, sumY, n = 0, 0, 0
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and member:IsAlive() then
			local loc = member:GetLocation()
			sumX, sumY, n = sumX + loc.x, sumY + loc.y, n + 1
		end
	end
	if n > 0 then
		local center = Vector(sumX / n, sumY / n, 0)
		if GetUnitToLocationDistance(bot, center) > 1500 then
			return center, "team", nil
		end
	end
	return nil
end
-- Their half by the enemy-half withdraw's own test (Fu.IsInEnemyArea), for a spot (FarmRules.InEnemyHalf).
function FarmMode.LocInEnemyHalf(loc)
	local ownAncient, enemyAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	if loc == nil or ownAncient == nil or enemyAncient == nil then
		return false
	end
	return FarmRules.InEnemyHalf(
		GetUnitToLocationDistance(enemyAncient, loc),
		GetUnitToLocationDistance(ownAncient, loc)
	)
end
-- While the enemy-half withdraw walks, and FarmRules.WINDOW_END_OWN_HALF seconds after a window-end walk, the camp
-- pick takes our own camps in our half only (#12 game 132 fix).
function FarmMode.OwnHalfOnly()
	local now = DotaTime()
	return (bot._farmWithdrawUntil or -1) > now or (bot._windowEndOwnHalfUntil or -1) > now
end
-- push.lua's window-end withdraw is on for this bot (read by the farm desire's walk on this think).
function FarmMode.WindowEndWalkStarting()
	local windowEnd = bot._windowEndWithdraw
	return windowEnd ~= nil and windowEnd.active == true and DotaTime() - windowEnd.at <= 1
end
-- The window-end walk's desire (#12, game 132 t=1754-1769 fix; PushRules.WindowEndHold): the walk's own desire (0.7),
-- or above attack mode (0.96) once attack held the bot at or above it, latched for the rest of that window end
-- (bot._windowEndHeld = endAt; push.lua rewrites bot._windowEndWithdraw every 0.25s, so the latch lives apart).
-- [SHy-PUSH] window-end-withdraw-held over=attack desire= attack= hp= (once per window end per bot).
function FarmMode.WindowEndWalkDesire()
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local state = bot._windowEndWithdraw
	local endAt = state.endAt
	local activeMode = bot:GetActiveMode()
	local attackDesire = bot:GetActiveModeDesire()
	local desire, held, why = PushRules.WindowEndHold({
		base = state.desire,
		attackActive = activeMode == BOT_MODE_ATTACK,
		attackDesire = attackDesire,
		held = endAt ~= nil and bot._windowEndHeld == endAt,
		hurt = FarmMode.WindowEndHurt(),
	})
	if held and why == "over-attack" then
		bot._windowEndHeld = endAt
		-- Once per window end: not through FarmLog, whose shared 5s throttle the enemy-half-withdraw line just used.
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-withdraw-held over=attack desire=%.2f attack=%.2f hp=%.2f",
				DotaTime(),
				ShortName(bot),
				desire,
				attackDesire,
				Fu.GetHP(bot)
			)
		)
	end
	return desire
end
-- The window-end walk is held over attack mode for this window end (FarmMode.WindowEndWalkDesire), and not hurt.
function FarmMode.WindowEndHeld()
	local state = bot._windowEndWithdraw
	return state ~= nil and state.endAt ~= nil and bot._windowEndHeld == state.endAt and not FarmMode.WindowEndHurt()
end
-- Hit by an enemy hero in the last second under PushRules.WINDOW_END_HELD_HURT_HP: the hold lets retreat take over.
function FarmMode.WindowEndHurt()
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	return Fu.GetHP(bot) < PushRules.WINDOW_END_HELD_HURT_HP and bot:WasRecentlyDamagedByAnyHero(1)
end
-- Within FarmRules.WINDOW_END_GOAL_RANGE of the hero too: game 132's Templar Assassin picked 336,7696 across the map.
function FarmMode.OwnHalfCamps(camps)
	local own = {}
	for _, camp in ipairs(camps or {}) do
		local loc = CampLoc(camp)
		if
			loc ~= nil
			and not Fu.Site.IsEnemyCamp(camp)
			and not FarmMode.LocInEnemyHalf(loc)
			and GetUnitToLocationDistance(bot, loc) <= FarmRules.WINDOW_END_GOAL_RANGE
		then
			own[#own + 1] = camp
		end
	end
	return own
end
-- The window-end walk's home (FarmRules.WindowEndHomeTower, #87 live game on 3f2b3ab t=2200: Bloodseeker at Radiant's
-- bottom barracks walked to our mid T2 through Radiant's base): our nearest standing tower on the lane the bot pushed,
-- else the nearest one whose walk passes no standing enemy tower, else our Ancient. Read only when the walk asks for its
-- goal (once per window end, and again after 25 s or at the goal); their towers only when the lane has none of ours.
-- Returns the goal point (400 toward our fountain), the tower (nil: our Ancient), the pick (lane|clear|ancient) and
-- the push lane (nil: none in the last HOME_TOWER_LANE_SECONDS before the window end).
FarmMode.HOME_LANE_TOWERS = {
	{ TOWER_TOP_1, LANE_TOP, 1 },
	{ TOWER_TOP_2, LANE_TOP, 2 },
	{ TOWER_TOP_3, LANE_TOP, 3 },
	{ TOWER_MID_1, LANE_MID, 1 },
	{ TOWER_MID_2, LANE_MID, 2 },
	{ TOWER_MID_3, LANE_MID, 3 },
	{ TOWER_BOT_1, LANE_BOT, 1 },
	{ TOWER_BOT_2, LANE_BOT, 2 },
	{ TOWER_BOT_3, LANE_BOT, 3 },
}
function FarmMode.WindowEndHome()
	local state = bot._windowEndWithdraw
	local endAt = state ~= nil and state.endAt or DotaTime()
	local lane = bot._pushThinkLane
	if (bot._pushThinkAt or -999) < endAt - FarmRules.HOME_TOWER_LANE_SECONDS then
		lane = nil
	end
	local here = bot:GetLocation()
	local from = { x = here.x, y = here.y }
	local towers = {}
	for _, entry in ipairs(FarmMode.HOME_LANE_TOWERS) do
		local tower = GetTower(GetTeam(), entry[1])
		if tower ~= nil and tower:IsAlive() then
			local loc = tower:GetLocation()
			towers[#towers + 1] = { lane = entry[2], x = loc.x, y = loc.y, unit = tower }
		end
	end
	local home, pick = FarmRules.WindowEndHomeLaneTower(from, lane, towers), "lane"
	if home == nil then
		local enemies = {}
		for _, entry in ipairs(FarmMode.HOME_LANE_TOWERS) do
			local tower = GetTower(GetOpposingTeam(), entry[1])
			if tower ~= nil and tower:IsAlive() then
				local loc = tower:GetLocation()
				enemies[#enemies + 1] = { lane = entry[2], tier = entry[3], x = loc.x, y = loc.y }
			end
		end
		for _, towerId in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
			local tower = GetTower(GetOpposingTeam(), towerId)
			if tower ~= nil and tower:IsAlive() then
				local loc = tower:GetLocation()
				enemies[#enemies + 1] = { tier = 4, x = loc.x, y = loc.y }
			end
		end
		local inBase = state ~= nil and state.inBaseEnd ~= nil and state.inBaseEnd == state.endAt
		home, pick = FarmRules.WindowEndHomeTower(from, nil, towers, enemies, FarmRules.HOME_TOWER_REACH, inBase)
	end
	if home == nil then
		return GetAncient(GetTeam()):GetLocation(), nil, "ancient", lane
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(home.unit:GetLocation(), 400), home.unit, pick, lane
end
-- The walk-home goal after a push window ends (#12, game 132 t=1415-1459; FarmRules.WindowEndGoal): the nearest of our
-- lane waves and own camps in our half that no ally's goal holds, once per window end (push.lua stamps endAt). The
-- withdraw walks there instead of to our nearest tower; a camp goal becomes the farm's camp when the walk ends. With
-- none, the goal is our tower on the push lane, else one whose walk passes no enemy tower (kind=home-tower tower=, else
-- home-ancient; FarmMode.WindowEndHome, FarmRules.WindowEndHomeGoal, game 276 fix), read again whenever the walk asks for
-- its goal later, so a tower that fell meanwhile is not walked to.
-- [SHy-PUSH] window-end-goal kind=wave|camp|home-tower|home-ancient at= dist= key= cands= taken= miss= nearest= inRange=
-- tower= lane= pick=lane|clear|ancient|- (once per window end per bot; lane=: the push lane, - none).
function FarmMode.PickWindowEndGoal()
	local now = DotaTime()
	local state = bot._windowEndWithdraw
	local endAt = state ~= nil and state.endAt or nil
	local goal = bot._windowEndGoal
	if goal ~= nil and endAt ~= nil and goal.endAt == endAt then
		if goal.home then
			goal.loc = FarmMode.WindowEndHome()
		end
		return goal.loc ~= nil and goal or nil
	end
	local taken, takenCount = {}, 0
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		local other = member ~= nil and member ~= bot and member:IsAlive() and member._windowEndGoal or nil
		if other ~= nil and other.key ~= nil and now - other.at <= FarmRules.WINDOW_END_GOAL_CLAIM then
			taken[other.key] = true
			takenCount = takenCount + 1
		end
	end
	local cands = {}
	local ownAncient, enemyAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
	local ownFountain, enemyFountain = Fu.GetTeamFountain(), Fu.GetEnemyFountain()
	for _, lane in ipairs(lanes) do
		local front = GetLaneFrontLocation(GetTeam(), lane, 0)
		local enemyHalf = front == nil
			or ownAncient == nil
			or enemyAncient == nil
			or not FarmRules.WaveOnOurSide(
				GetUnitToLocationDistance(enemyAncient, front),
				GetUnitToLocationDistance(ownAncient, front),
				Fu.GetDistance(front, ownFountain),
				Fu.GetDistance(front, enemyFountain)
			)
		if
			front ~= nil
			and not enemyHalf
			and not LaneBehind(lane)
			and IsLocationPassable(front)
			and #Fu.GetLastSeenEnemiesNearLoc(front, 1600) == 0
			and SpotDangerWhy(front, false, "lane" .. lane, true) == nil
		then
			local key = "lane" .. lane
			cands[#cands + 1] = {
				kind = "wave",
				key = key,
				loc = front,
				dist = GetUnitToLocationDistance(bot, front),
				enemyHalf = enemyHalf,
				enemyCamp = false,
				taken = taken[key] == true,
			}
		end
	end
	for _, camp in ipairs(Fu.Role["availableCampTable"] or {}) do
		local loc = CampLoc(camp)
		local enemyCamp = Fu.Site.IsEnemyCamp(camp)
		if
			loc ~= nil
			and not enemyCamp
			and not FarmMode.LocInEnemyHalf(loc)
			and (not Fu.Site.IsAncientCamp(camp) or bot:GetLevel() >= 10 and bot:GetArmor() >= 6)
			and not Fu.Site.IsCampDangerous(bot, camp)
			and SpotDangerWhy(loc, false, CampKey(camp), false) == nil
		then
			local key = CampKey(camp)
			cands[#cands + 1] = {
				kind = "camp",
				key = key,
				loc = loc,
				camp = camp,
				dist = GetUnitToLocationDistance(bot, loc),
				enemyHalf = false,
				enemyCamp = enemyCamp,
				taken = taken[key] == true,
			}
		end
	end
	local best = FarmRules.WindowEndGoal(cands)
	local homeLoc, homeTower, homePick, homeLane = nil, nil, nil, nil
	if best == nil then
		homeLoc, homeTower, homePick, homeLane = FarmMode.WindowEndHome()
	end
	goal = FarmRules.WindowEndHomeGoal(best, {
		loc = homeLoc,
		tower = homeTower ~= nil and string.gsub(homeTower:GetUnitName() or "?", "^npc_dota_", "") or nil,
		lane = homeLane,
	})
	goal.pick = homePick
	goal.endAt, goal.at = endAt, now
	bot._windowEndGoal = goal
	if not Fu.IsMeepoClone(bot) then
		-- A home goal says why no wave or camp was found (FarmRules.WindowEndGoalMiss, #87 item 204): miss=far|taken|
		-- no-cands nearest= inRange=; its dist= is the walk to that tower.
		local miss, missNearest, missInRange = "-", nil, 0
		if best == nil then
			miss, missNearest, missInRange = FarmRules.WindowEndGoalMiss(cands)
		end
		local goalDist = best ~= nil and best.dist or goal.loc ~= nil and GetUnitToLocationDistance(bot, goal.loc) or -1
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s window-end-goal kind=%s at=%s dist=%d key=%s cands=%d taken=%d miss=%s nearest=%d inRange=%d tower=%s lane=%s pick=%s",
				now,
				ShortName(bot),
				goal.kind,
				goal.loc ~= nil and string.format("%.0f,%.0f", goal.loc.x, goal.loc.y) or "-",
				math.floor(goalDist),
				tostring(goal.key or "-"),
				#cands,
				takenCount,
				miss,
				missNearest ~= nil and math.floor(missNearest) or -1,
				missInRange,
				tostring(goal.tower or "-"),
				tostring(homeLane or "-"),
				tostring(goal.pick or "-")
			)
		)
	end
	return goal.loc ~= nil and goal or nil
end
-- The goal camp after the walk (PickCamp): still in the team's camp table and allowed. Taken again after a soft drop
-- of it (FarmRules.GoalCampRetake, game 213 fix: was once only). Lines (once per goal and why): [SHy-FARM]
-- window-end-goal-kept why=retake drop= / why=closer dist=.
function FarmMode.LogGoalKept(goal, why, detail)
	if goal["logged-" .. why] or Fu.IsMeepoClone(bot) then
		return
	end
	goal["logged-" .. why] = true
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s window-end-goal-kept why=%s key=%s age=%.0f %s",
			DotaTime(),
			ShortName(bot),
			why,
			tostring(goal.key),
			DotaTime() - (goal.at or DotaTime()),
			detail
		)
	)
end
function FarmMode.WindowEndGoalCamp()
	local goal = bot._windowEndGoal
	if
		goal == nil
		or goal.camp == nil
		or not FarmRules.GoalCampRetake(goal.used, keptCamp.key, keptCamp.why, goal.key)
		or (bot._farmWithdrawUntil or -1) > DotaTime()
		or DotaTime() - goal.at > FarmRules.WINDOW_END_GOAL_KEEP
	then
		return nil
	end
	for _, camp in ipairs(Fu.Role["availableCampTable"] or {}) do
		if CampKey(camp) == goal.key then
			if goal.used and CampAllowed(camp) then
				FarmMode.LogGoalKept(goal, "retake", "drop=" .. tostring(keptCamp.why))
			end
			return CampAllowed(camp) and camp or nil
		end
	end
	return nil
end
-- The closer-camp switch leaves the goal camp (FarmRules.GoalCampKeep, game 213 t=2522 fix). Returns kept.
function FarmMode.GoalCampKept(campKey, campDist)
	-- The own-half pick of a walk home is kept the same way (FarmRules.OwnHalfPickKeep, #87 item 204).
	local pick = bot._ownHalfPick
	if pick ~= nil and FarmRules.OwnHalfPickKeep(DotaTime(), pick.at, pick.key, campKey) then
		FarmMode.LogOwnHalfPickKept(pick, "closer", string.format("dist=%.0f", campDist or -1))
		return true
	end
	local goal = bot._windowEndGoal
	if goal == nil or not FarmRules.GoalCampKeep(DotaTime(), goal.at, goal.key, campKey) then
		return false
	end
	FarmMode.LogGoalKept(goal, "closer", string.format("dist=%.0f", campDist or -1))
	return true
end
-- The strength push's close-out stopped this bot's walk home (FarmRules.StrengthGoClear, #405 / #87 game 244 fix):
-- the walk's goal of that window end, the own-half-only pick and the own-half camp picked since are cleared, and farm
-- drops the camp it holds when it is one of them, so the farm pick does not walk the bot back to our half against the
-- push. The base close-out's stay (why=outnumber) clears them too, and so does a walk that ended out of danger (why=safe,
-- #87 D1: the bot is free for its normal modes, no camp walk to our half). Called before the camp pick. Line (each
-- clear): [SHy-FARM] t= <hero> window-end-goal-clear why=strength-go|outnumber|safe key= dropped=yes|no ownHalf=yes|no
-- pick= end=
function FarmMode.StrengthGoClear()
	local state = bot._windowEndWithdraw
	local now = DotaTime()
	if state == nil or now - (state.at or -999) > 1 then
		return
	end
	local goal, pick = bot._windowEndGoal, bot._ownHalfPick
	local clear = FarmRules.StrengthGoClear({
		why = state.why,
		endAt = state.endAt,
		goalEndAt = goal ~= nil and goal.endAt or nil,
		ownHalfLeft = (bot._windowEndOwnHalfUntil or -1) - now,
		pickAt = pick ~= nil and pick.at or nil,
		unaccounted = state.unaccounted,
	})
	if clear == nil then
		return
	end
	local heldKey = preferredCamp ~= nil and CampKey(preferredCamp) or nil
	local dropped = heldKey ~= nil and (clear.goal and heldKey == goal.key or clear.pick and heldKey == pick.key)
	if dropped then
		SetPreferredCamp(nil, state.why)
	end
	if clear.goal then
		bot._windowEndGoal = nil
	end
	if clear.ownHalf then
		bot._windowEndOwnHalfUntil = nil
	end
	if clear.pick then
		bot._ownHalfPick = nil
	end
	if not Fu.IsMeepoClone(bot) then
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s window-end-goal-clear why=%s key=%s dropped=%s ownHalf=%s pick=%s end=%.0f",
				now,
				ShortName(bot),
				tostring(state.why),
				clear.goal and tostring(goal.key) or "-",
				dropped and "yes" or "no",
				clear.ownHalf and "yes" or "no",
				clear.pick and tostring(pick.key) or "-",
				state.endAt or -1
			)
		)
	end
end
-- The own-half pick (#87 item 204, FarmRules.OwnHalfPickKeep / OwnHalfPickRetake): the camp PickCamp set while
-- FarmMode.OwnHalfOnly holds, kept FarmRules.OWN_HALF_PICK_KEEP seconds from when it was picked. A new pick replaces
-- it only once that ran out or when it was not taken again (a hard drop: cleared, danger, low HP). Line (once per pick
-- and why): [SHy-FARM] own-half-pick-kept why=closer|retake key= age= dist=|drop=.
function FarmMode.NoteOwnHalfPick(camp)
	if camp == nil then
		return
	end
	local key = CampKey(camp)
	local pick = bot._ownHalfPick
	if pick ~= nil and pick.key == key and DotaTime() - pick.at <= FarmRules.OWN_HALF_PICK_KEEP then
		return
	end
	bot._ownHalfPick = { key = key, at = DotaTime() }
end
function FarmMode.LogOwnHalfPickKept(pick, why, detail)
	if pick["logged-" .. why] or Fu.IsMeepoClone(bot) then
		return
	end
	pick["logged-" .. why] = true
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s own-half-pick-kept why=%s key=%s age=%.0f %s",
			DotaTime(),
			ShortName(bot),
			why,
			tostring(pick.key),
			DotaTime() - pick.at,
			detail
		)
	)
end
-- The own-half pick taken again after a soft drop of it (FarmRules.OwnHalfPickRetake): in `camps` (PickCamp's own-half
-- list, our camps in our half within reach) and still allowed (CampAllowed, as FarmMode.WindowEndGoalCamp's retake).
-- Not while a withdraw walk holds (it drops the camp again). nil otherwise.
function FarmMode.OwnHalfPickCamp(camps)
	local pick = bot._ownHalfPick
	if
		pick == nil
		or preferredCamp ~= nil
		or (bot._farmWithdrawUntil or -1) > DotaTime()
		or not FarmRules.OwnHalfPickRetake(DotaTime(), pick.at, pick.key, keptCamp.key, keptCamp.why)
	then
		return nil
	end
	for _, camp in ipairs(camps or {}) do
		if CampKey(camp) == pick.key then
			if not CampAllowed(camp) then
				return nil
			end
			FarmMode.LogOwnHalfPickKept(pick, "retake", "drop=" .. tostring(keptCamp.why))
			return camp
		end
	end
	return nil
end
-- Returns farm's desire while the idle fallback runs, or nil. rawDesire: farm's own desire this think.
local function IdleFallback(rawDesire)
	local now = DotaTime()
	if idleHold ~= nil then
		local activeMode = bot:GetActiveMode()
		local other = activeMode ~= BOT_MODE_FARM and bot:GetActiveModeDesire() or nil
		local ends = FarmRules.IdleHoldEnds(
			now,
			idleHold.at,
			GetUnitToLocationDistance(bot, idleHold.to),
			other,
			IDLE_FALLBACK_DESIRE
		)
		if ends == nil and (not bot:IsAlive() or #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) > 0) then
			ends = "enemy-or-dead"
		end
		-- There with creeps to hit: keep the desire until they are gone (or the 25s run out), so the bot
		-- does not drop back to its low desire and stand next to the wave or camp for another 10s.
		if
			ends == "arrived"
			and now - idleHold.at <= FarmRules.IDLE_HOLD
			and (#bot:GetNearbyLaneCreeps(900, true) > 0 or #bot:GetNearbyNeutralCreeps(900) > 0)
		then
			ends = nil
		end
		if ends == nil then
			bot.farmLocation = idleHold.to
			return IDLE_FALLBACK_DESIRE
		end
		pcall(
			print,
			string.format(
				"[SHy-IDLE] t=%.0f %s end why=%s then=%s took=%.0f moved=%d",
				now,
				ShortName(bot),
				ends,
				idleHold.kind,
				now - idleHold.at,
				math.floor(GetUnitToLocationDistance(bot, idleHold.from))
			)
		)
		idleHold = nil
		idleState.since = nil
		return nil
	end
	local activeMode = bot:GetActiveMode()
	local activeDesire = bot:GetActiveModeDesire()
	-- #140 (game 092, Puck at 23% HP): a hurt bot with no heal running fires after 3s and walks to our fountain.
	local hp = Fu.GetHP(bot)
	local lowHp = FarmRules.IdleLowHp(hp, hp < FarmRules.IDLE_LOW_HP and FarmMode.IdleHealing())
	local fire, idleFor = FarmRules.IdleStep(idleState, now, activeDesire, IdleBusy(), nil, FarmRules.IdleAfter(lowHp))
	if not fire then
		return nil
	end
	local to, kind, camp = nil, nil, nil
	if lowHp then
		local fountain = Fu.GetTeamFountain()
		if fountain ~= nil and GetUnitToLocationDistance(bot, fountain) > FarmRules.IDLE_ARRIVE then
			to, kind = fountain, "fountain"
		end
	else
		to, kind, camp = IdleTarget()
	end
	if to == nil then
		-- Nowhere better to go: start the 10s over.
		idleState.since = now
		return nil
	end
	if camp ~= nil then
		SetPreferredCamp(camp, "idle")
	end
	idleHold = { to = to, kind = kind, at = now, from = bot:GetLocation() }
	bot.farmLocation = to
	pcall(
		print,
		string.format(
			"[SHy-IDLE] t=%.0f %s best=%s:%.2f second=%s for=%.0f then=%s to=%.0f,%.0f dist=%d hp=%.2f rt=%s",
			now,
			ShortName(bot),
			ModeName(activeMode),
			activeDesire,
			activeMode ~= BOT_MODE_FARM and string.format("farm:%.2f", rawDesire) or "-",
			idleFor,
			kind,
			to.x,
			to.y,
			math.floor(GetUnitToLocationDistance(bot, to)),
			hp,
			tostring(bot._retreatLineNow or "-")
		)
	)
	return IDLE_FALLBACK_DESIRE
end
-- A heal that is running (FarmRules.IdleLowHp: a hurt bot healing this way is not sent home). Asked only under
-- FarmRules.IDLE_LOW_HP, once per farm think.
function FarmMode.IdleHealing()
	return bot:HasModifier("modifier_flask_healing")
		or bot:HasModifier("modifier_tango_heal")
		or bot:HasModifier("modifier_bottle_regeneration")
		or bot:HasModifier("modifier_item_urn_heal")
		or bot:HasModifier("modifier_item_spirit_vessel_heal")
		or bot:HasModifier("modifier_fountain_aura_buff")
end
-- #165: [SHy-FARM] defend-ping-leave / defend-ping-stay, each at most every 10s per bot (own throttle, not FarmLog's).
-- exit= is farm's own exit this think for another reason than the call (e.g. mode_not_suitable_17): a stay line with
-- an exit and a low farm= is a bot that kept no real farm desire for that other reason.
function FarmMode.LogDefendPing(what, why, lane, trigger, defendDesire, defendWhy, farmDesire)
	local key = what == "leave" and "_farmPingLeaveLogAt" or "_farmPingStayLogAt"
	if DotaTime() < (bot[key] or -999) then
		return
	end
	bot[key] = DotaTime() + 10
	local laneName = lane == LANE_TOP and "top" or (lane == LANE_MID and "mid" or (lane == LANE_BOT and "bot" or "-"))
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s defend-ping-%s why=%s lane=%s trigger=%s defend=%.2f defendWhy=%s farm=%.2f exit=%s hp=%.2f",
			DotaTime(),
			ShortName(bot),
			what,
			tostring(why),
			laneName,
			tostring(trigger),
			defendDesire or -1,
			tostring(defendWhy or "-"),
			farmDesire or -1,
			tostring(bot._farmExitReason or "-"),
			Fu.GetHP(bot)
		)
	)
end
-- #165: farm yields to a defend call this bot answers (the old exit: reason, trace, the team's leave-farm chat).
function FarmMode.LeaveForDefendPing(why, lane, trigger, defendDesire, defendWhy, farmDesire)
	bot._farmExitReason = "defend_ping"
	MatchTrace.Decide(bot, "farm_exit", "defend_ping", "leave farm for defend ping", 8)
	FarmMode.LogDefendPing("leave", why, lane, trigger, defendDesire, defendWhy, farmDesire)
	if FarmDefend.ClaimDecisionChat("leave_farm_defend") then
		local chatLines = Localization.Get("say_leave_farm_defend")
		if type(chatLines) == "table" and #chatLines > 0 then
			ChatRules.SayDecision(bot, chatLines[RandomInt(1, #chatLines)], "leave_farm")
		elseif type(chatLines) == "string" then
			ChatRules.SayDecision(bot, chatLines, "leave_farm")
		end
	end
end
-- #165: the second check, with farm's final desire. True = farm yields (the caller returns VERYLOW).
function FarmMode.DefendPingYield(desire)
	local trigger = bot._farmPingCheckTrigger
	local answer, why, lane, defendDesire, defendWhy =
		FarmDefend.PingAnswer(bot, bot._farmPingCheckLane, trigger, desire)
	if answer then
		FarmMode.LeaveForDefendPing(why, lane, trigger, defendDesire, defendWhy, desire)
		return true
	end
	FarmMode.LogDefendPing("stay", why, lane, trigger, defendDesire, defendWhy, desire)
	return false
end
function GetDesire()
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	-- The team's wave watch (#333): at most once per second per team, whichever bot asks first.
	pcall(FarmMode.WaveWatch.Update)
	if bot.isBear or string.find(bot:GetUnitName(), "lone_druid_bear") then
		local hasScepter = bot:HasModifier("modifier_item_ultimate_scepter_consumed")
			or bot:FindItemSlot("item_ultimate_scepter") >= 0
		if not hasScepter then
			local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
			local loneDruid = Utils.GetLoneDruid(bot)
			if loneDruid and loneDruid.hero and Fu.IsValidHero(loneDruid.hero) and loneDruid.hero:IsAlive() then
				if loneDruid.hero:GetActiveMode() == BOT_MODE_FARM then
					return loneDruid.hero:GetActiveModeDesire() + 0.05
				end
			end
		end
	end
	-- Meepo: no farming while another body fights (losing one body kills them all).
	if bot:GetUnitName() == "npc_dota_hero_meepo" then
		local fightBody, enemies, allies = MeepoBodyInFight()
		if fightBody ~= nil then
			if DotaTime() >= (bot._meepoFarmSkipLogAt or -999) then
				bot._meepoFarmSkipLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-MEEPO] t=%.0f %s farm-skip body-in-fight dist=%d enemies=%d allies=%d",
						DotaTime(),
						Fu.IsMeepoClone(bot) and "clone" or "main",
						GetUnitToUnitDistance(bot, fightBody),
						enemies,
						allies
					)
				)
			end
			return 0
		end
	end
	-- A camp the human pinged (#222): this bot was picked to clear it; farm's camp code below does it.
	local orderCamp, orderDesire = HumanOrders.FarmCamp(bot)
	if orderCamp ~= nil then
		SetPreferredCamp(orderCamp, "human-order")
		return orderDesire
	end
	-- A human called this bot to the Tormentor (#222): no farming meanwhile.
	if HumanOrders.TormentorCalled(bot) then
		return 0
	end
	local ok, desire = pcall(GetDesireHelper)
	if not ok then
		if IsDebug then
			log("[FARM-ERROR] %s %s", bot:GetUnitName(), tostring(desire))
		end
		return BOT_MODE_DESIRE_VERYLOW
	end
	-- The enemy-half withdraw (GetDesireHelper) skips the push/defend/frequency scaling below: it is a
	-- walk home, not farming. Under 70% HP it fades out (retreat takes it from there).
	if bot._farmExitReason == "enemy_half_withdraw" and (bot._farmWithdrawUntil or -1) > DotaTime() then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		-- The window-end walk (game 131 fix) fades lower: Lina walked out at 0.61-0.70 HP, where 0.3-0.7 put it under
		-- team roam's hunt (0.64); a hurt bot's retreat still takes over.
		if bot._farmWithdrawWhy == "window-end" then
			-- Held over attack (game 132 fix): fades lower still, so 0.3-0.45 HP does not hand the bot back to attack.
			if FarmMode.WindowEndHeld() then
				local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
				return desire
					* RemapValClamped(
						Fu.GetHP(bot),
						PushRules.WINDOW_END_HELD_FADE_LOW,
						PushRules.WINDOW_END_HELD_FADE_HIGH,
						0,
						1
					)
			end
			return desire * RemapValClamped(Fu.GetHP(bot), 0.2, 0.45, 0, 1)
		end
		return desire * RemapValClamped(Fu.GetHP(bot), 0.3, 0.7, 0, 1)
	end
	-- #333: a support sent out of a push group for a wave (FarmMode.WaveClaimDesire, kind=push) skips the push
	-- scaling below (a team push would cut it to a third); not in a base siege.
	if bot._pushSpareClaimAt == DotaTime() and desire > 0 and BaseSiege() == nil then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		return desire * RemapValClamped(Fu.GetHP(bot), 0.3, 0.7, 0, 1)
	end
	-- #333 (game 243, t=1302-1315): any wave claim skips the scaling below too, not only kind=push. Io teleported to
	-- our top T1 for a 9-creep wave (wave-claim kind=support how=tp); the team's mid push at 0.75 cut his claim desire
	-- (0.9) to about 0.2 (x0.35 for the push, x0.65 with a human in the game), under his ward mode (0.28), and the wave
	-- hit the tower (wave-result cleared=no towerHit=189 why=busy). The claim already ends in a team fight near the
	-- bot (FarmMode.WaveClaimDesire), on danger at a TP target, and in a base siege (below).
	if bot._waveClaimDesireAt == DotaTime() and desire > 0 and BaseSiege() == nil then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		FarmMode.ClaimKeepLog(desire)
		return desire * RemapValClamped(Fu.GetHP(bot), 0.3, 0.7, 0, 1)
	end
	Fu.Utils["GameStates"] = Fu.Utils["GameStates"] or {}
	Fu.Utils["GameStates"]["defendPings"] = Fu.Utils["GameStates"]["defendPings"] or { pingedTime = GameTime() }
	if IsDebug and DotaTime() > 3 * 60 and DotaTime() > lastDesireLogTime + 10 then
		lastDesireLogTime = DotaTime()
		log(
			"[FARM-DESIRE] %s t=%.0f raw=%.2f exit=%s mode=%s pos=%d prefCamp=%s",
			bot:GetUnitName(),
			DotaTime(),
			desire,
			tostring(bot._farmExitReason or "normal"),
			tostring(bot:GetActiveMode()),
			Fu.GetPosition(bot),
			tostring(preferredCamp ~= nil)
		)
	end
	if desire > 0 and bot:GetUnitName() ~= "npc_dota_hero_huskar" then
		desire = desire * RemapValClamped(Fu.GetHP(bot), 0.3, 0.7, 0, 1)
	end
	if desire > 0 and Fu.IsInTeamFight(bot, 1200) then
		desire = desire * 0.4
	end
	local maxDefendDesire =
		math.max(GetDefendLaneDesire(LANE_TOP), GetDefendLaneDesire(LANE_MID), GetDefendLaneDesire(LANE_BOT))
	local maxPushDesire =
		math.max(GetPushLaneDesire(LANE_TOP), GetPushLaneDesire(LANE_MID), GetPushLaneDesire(LANE_BOT))
	if desire > 0.3 then
		if maxDefendDesire > 0.55 then
			desire = desire * RemapValClamped(maxDefendDesire, 0.4, 0.8, 1, 0.3)
		end
		if maxPushDesire > 0.45 then
			desire = desire * RemapValClamped(maxPushDesire, 0.35, 0.75, 1, 0.35)
		end
	end
	local pushFrequency = CustomizeGeneral.Push_Frequency or 1
	if (enemyHumanCount > 0 or allyHumanCount > 0) and pushFrequency <= 1 then
		pushFrequency = 2
	end
	if pushFrequency >= 3 then
		desire = desire * 0.3
	elseif pushFrequency >= 2 then
		desire = desire * 0.65
	end
	-- Do not lock farm when the team should push or defend.
	local shouldGroup = maxDefendDesire > 0.4
		or maxPushDesire > 0.35
		or (
			Fu.IsLateGame()
			and Fu.GetNumOfAliveHeroes(false) >= 3
			and Fu.GetNumOfAliveHeroes(false) >= Fu.GetNumOfAliveHeroes(true)
		)
	if desire > 0.15 and not shouldGroup then
		bot._farmCommitUntil = DotaTime() + 3.0
		bot._farmCommitFloor = desire * 0.7
	elseif shouldGroup then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
	end
	if bot._farmCommitUntil and DotaTime() <= bot._farmCommitUntil then
		desire = math.max(desire, bot._farmCommitFloor or 0)
	end
	-- Game 037, 24:09-27:28: Night Stalker and Hoodwink farmed (Hoodwink TP'd out to farm at t=1572)
	-- while 3-5 Dire took our bottom T2/T3, and the rest died one at a time. No farming during a base
	-- siege; defend's group-up (defend.lua) takes over.
	local siege = BaseSiege()
	if siege ~= nil then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		if desire > 0 then
			FarmLog(
				"[SHy-FARM] t=%.0f %s base-siege-hold siege=%d at=%.0f,%.0f dist=%d farm=%.2f",
				DotaTime(),
				ShortName(bot),
				siege.n,
				siege.loc.x,
				siege.loc.y,
				math.floor(GetUnitToLocationDistance(bot, siege.loc)),
				desire
			)
		end
		return BOT_MODE_DESIRE_NONE
	end
	-- A defend call already treats one hero on the high ground as a base fight.
	-- The 3s farm lock must not put him back in the jungle after that call.
	local ancient = GetAncient(GetTeam())
	if
		Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 1
		or ancient and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) >= 1
	then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		return BOT_MODE_DESIRE_NONE
	end
	-- A creep wave at our Ancient while this bot is at base (just respawned, or shopping):
	-- clear it before walking out. Farm (0.66) otherwise beat the defend floor and the bot
	-- walked to the middle of the map and back.
	if ancient ~= nil and GetUnitToUnitDistance(bot, ancient) <= 4500 then
		local creeps = 0
		local loc = ancient:GetLocation()
		for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
			if unit ~= nil and unit:IsAlive() and GetUnitToLocationDistance(unit, loc) <= 1400 then
				creeps = creeps + 1
			end
		end
		if creeps >= 2 then
			bot._farmCommitUntil = nil
			bot._farmCommitFloor = nil
			return BOT_MODE_DESIRE_NONE
		end
	end
	-- An ally close by is fighting enemy heroes: no farming. At 30:30 Earthshaker and Centaur
	-- started a fight ~2,100 away and Medusa's farm (0.66) kept beating attack (~0.6), so she
	-- walked back and forth instead of joining.
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= nil
			and ally ~= bot
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(bot, ally) <= 2500
		then
			local target = ally:GetAttackTarget()
			local hitting = target ~= nil
				and not target:IsNull()
				and target:IsHero()
				and target:GetTeam() ~= bot:GetTeam()
			local hit = ally:WasRecentlyDamagedByAnyHero(2.0)
				and #(ally:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) >= 1
			if hitting or hit then
				bot._farmCommitUntil = nil
				bot._farmCommitFloor = nil
				return BOT_MODE_DESIRE_NONE
			end
		end
	end
	-- Same for a creep wave on our high ground (T3 or barracks) with this bot already there.
	-- The defend mode takes it (hg-creeps); farm used to win and walk him away from it.
	if Fu.Utils.HighGroundCreepWaveNear ~= nil and Fu.Utils.HighGroundCreepWaveNear(bot, 2500) then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		return BOT_MODE_DESIRE_NONE
	end
	-- #165: a defend call this bot's defend mode did not take outright (GetDesireHelper): leave farm only if its
	-- defend desire beats farm's final desire; otherwise keep farming ([SHy-FARM] defend-ping-stay).
	if bot._farmPingCheckAt == DotaTime() and FarmMode.DefendPingYield(desire) then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		return BOT_MODE_DESIRE_VERYLOW
	end
	-- Idle fallback (IdleFallback): past the push-frequency scaling above, like the withdraw.
	local idleDesire = IdleFallback(desire)
	if idleDesire ~= nil and idleDesire > desire then
		bot._farmCommitUntil = nil
		bot._farmCommitFloor = nil
		bot._farmExitReason = "idle_fallback"
		return idleDesire
	end
	-- Evasive maneuvers is the engine's momentary dodge mode. Replying from it read as
	-- "I'm busy" for a bot that was really about to farm.
	if desire > 0.5 and bot:GetActiveMode() ~= BOT_MODE_EVASIVE_MANEUVERS and FarmDefend.ClaimAnnounce() then
		local localeKey = FarmMode.GetModeLocaleKey(bot:GetActiveMode())
		local modeName = Localization.Get(localeKey) or localeKey
		local message = Localization.Get("say_not_defending")
		if message then
			ChatRules.SayDecision(bot, string.format(message, modeName), "say_not_defending")
		end
	end
	return desire
end
-- Camp finish (#333, game 132): every return of the desire above goes through FarmMode.FinishStep, which logs a camp
-- left with neutrals alive ([SHy-FARM] camp-left) and floors the desire while the bot finishes its camp
-- (FarmRules.FinishFloor, [SHy-FARM] camp-finish).
FarmMode.RawGetDesire = GetDesire
function GetDesire()
	local desire = FarmMode.RawGetDesire()
	local ok, floored = pcall(FarmMode.FinishStep, desire)
	if ok and type(floored) == "number" then
		return floored
	end
	if not ok and not FarmMode.finishErrorPrinted then
		FarmMode.finishErrorPrinted = true
		pcall(print, string.format("[SHy-ERROR] t=%.1f %s farm FinishStep: %s", DotaTime(), botName, tostring(floored)))
	end
	return desire
end
function GetDesireHelper()
	bot._farmExitReason = nil
	bot._farmPingCheckAt = nil
	waveSkippedNow = false
	-- The no-alternative keep (#227): a camp set by another path (a human's camp, the code below) ends it, and so do
	-- death and its hard cap; while it holds no camp is picked here or in the farm block below.
	if noAltKeep ~= nil then
		if preferredCamp ~= nil then
			EndNoAltKeep("camp")
		elseif not bot:IsAlive() then
			EndNoAltKeep("dead")
		elseif DotaTime() - noAltKeep.startedAt >= DangerRules.KEEP_HARD then
			EndNoAltKeep("cap")
		end
	end
	-- [SHy-CAMP] survey, once per team (site.lua keeps the flag).
	Fu.Site.SurveyCamps(bot)
	-- A walk home the strength push's close-out stopped leaves no goal for this pick (FarmMode.StrengthGoClear).
	FarmMode.StrengthGoClear()
	-- The after-safe free's once-a-second read (#87 D2), ahead of the early returns below.
	FarmMode.AfterSafeFreeTick()
	-- Not while the enemy-half withdraw walks or a window-end walk is about to start (#12 game 132): the withdraw below
	-- dropped that pick again every think.
	if
		preferredCamp == nil
		and noAltKeep == nil
		and (bot._farmWithdrawUntil or -1) <= DotaTime()
		and not FarmMode.WindowEndWalkStarting()
	then
		PickCamp(availableCamps, "pick")
	end
	if DotaTime() - lastCacheCleanupTime > Utils.CachedVarsCleanTime then
		Utils.CleanupCachedVars()
		lastCacheCleanupTime = DotaTime()
	end
	Fu.Utils["GameStates"] = Fu.Utils["GameStates"] or {}
	Fu.Utils["GameStates"]["defendPings"] = Fu.Utils["GameStates"]["defendPings"] or { pingedTime = GameTime() }
	-- #165: a defend call drops farm only for a bot whose own defend mode answers it (FarmDefend.PingAnswer). The
	-- reasons that need no farm desire decide here; the rest wait for farm's final desire (FarmMode.DefendPingYield
	-- in GetDesire). Game 107: Huskar and Templar Assassin left farm for a mid call their defend modes never took.
	local pingLeave, pingLane, pingTrigger = FarmDefend.ShouldLeaveFarm(bot)
	if pingLeave then
		local answer, why, lane, defendDesire, defendWhy = FarmDefend.PingAnswer(bot, pingLane, pingTrigger, nil)
		if answer then
			FarmMode.LeaveForDefendPing(why, lane, pingTrigger, defendDesire, defendWhy, nil)
			return BOT_MODE_DESIRE_VERYLOW
		end
		bot._farmPingCheckAt, bot._farmPingCheckLane, bot._farmPingCheckTrigger = DotaTime(), pingLane, pingTrigger
	end
	local ancient = GetAncient(GetTeam())
	if
		Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 1
		or ancient and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) >= 1
	then
		bot._farmExitReason = "enemies_on_hg"
		MatchTrace.Decide(bot, "farm_exit", "enemies_on_hg", "leave farm: enemies on high ground / ancient", 8)
		if FarmDefend.ClaimDecisionChat("leave_farm_base") then
			local chatLines = Localization.Get("say_base_defend")
			if type(chatLines) == "table" and #chatLines > 0 then
				ChatRules.SayDecision(bot, chatLines[RandomInt(1, #chatLines)], "leave_farm")
			elseif type(chatLines) == "string" then
				ChatRules.SayDecision(bot, chatLines, "leave_farm")
			end
		end
		return BOT_MODE_DESIRE_NONE
	end
	if not positionChecked then
		positionChecked = true
		isOfflaner = Fu.GetPosition(bot) == 3
		isMidlaner = Fu.GetPosition(bot) == 2
		isCarry = Fu.GetPosition(bot) == 1
	end
	if DotaTime() < 50 then
		bot._farmExitReason = "too_early"
		return 0.0
	end
	-- Wave watch (#333): ahead of the enemy-half withdraw and the farm's other exits (game 100: 3 of 6 claims dropped
	-- as no-ack were bots in the withdraw, t=1028, 1125 and 1348; the claim is on our half, the way the withdraw goes).
	local waveClaimDesire = FarmMode.WaveClaimDesire()
	if waveClaimDesire ~= nil then
		return waveClaimDesire
	end
	local withdrawWhy = EnemyHalfWithdrawWhy()
	if
		withdrawWhy == nil
		and bot._farmWithdrawTo ~= nil
		and DotaTime() - (bot._farmWithdrawStart or -99) <= 25
		and GetUnitToLocationDistance(bot, bot._farmWithdrawTo) > 600
	then
		withdrawWhy = "finish"
	end
	-- No walk home that cuts a channel or a Bex Shriek (#406, game 186 35:28: a Mass Shriek ended at 1.8s the second the
	-- withdraw took the mode; the Shriek has no CHANNELLED behavior, so IsChanneling() does not see it: hero_bex.lua's
	-- bot._bexShriek does). The withdraw comes back on the next think after it ends.
	if withdrawWhy ~= nil and bot:IsAlive() and (bot:IsChanneling() or bot._bexShriek ~= nil) then
		if DotaTime() >= (bot._farmWithdrawSkipLogAt or -99) then
			bot._farmWithdrawSkipLogAt = DotaTime() + 3
			FarmLog(
				"[SHy-FARM] t=%.0f %s withdraw-skip why=channel withdraw=%s mode=%s bexShriek=%s",
				DotaTime(),
				ShortName(bot),
				withdrawWhy,
				tostring(bot:GetActiveMode()),
				tostring(bot._bexShriek ~= nil)
			)
		end
		return BOT_MODE_DESIRE_NONE
	end
	if withdrawWhy ~= nil and bot:IsAlive() then
		-- No camp is picked while the walk holds (top of this function), so this drops only the camp from before it.
		SetPreferredCamp(nil, "withdraw")
		if bot._farmWithdrawTo == nil or DotaTime() - (bot._farmWithdrawStart or -99) > 25 then
			-- A window-end walk goes to a goal in our half (a wave or own camp, FarmMode.PickWindowEndGoal), else
			-- to our nearest tower (game 132: the tower, then ~45s of camp picks across the map).
			local goal = withdrawWhy == "window-end" and FarmMode.PickWindowEndGoal() or nil
			bot._farmWithdrawTo = goal ~= nil and goal.loc
				or (withdrawWhy == "window-end" and FarmMode.WindowEndHome() or NearestOwnTower())
			bot._farmWithdrawStart = DotaTime()
			-- A general withdraw that walks the bot home after a safe stop (#87 item 342 diagnostic).
			if withdrawWhy ~= "window-end" and withdrawWhy ~= "finish" then
				FarmMode.LogAfterSafeWithdraw(withdrawWhy, bot._farmWithdrawTo)
			end
		elseif withdrawWhy == "window-end" and GetUnitToLocationDistance(bot, bot._farmWithdrawTo) <= 600 then
			-- At the goal while push still calls for the walk (an enemy tower near): on to our home tower (the push
			-- lane's, FarmMode.WindowEndHome), so the walk never holds the bot at their tower.
			bot._farmWithdrawTo = FarmMode.WindowEndHome()
		end
		local to = bot._farmWithdrawTo
		-- The walk's own why (a why=finish step keeps it): GetDesire's HP fade and the window-end stop read it.
		if withdrawWhy ~= "finish" then
			bot._farmWithdrawWhy = withdrawWhy
		end
		-- Own camps in our half only for a while after a window-end walk (FarmMode.OwnHalfOnly).
		if bot._farmWithdrawWhy == "window-end" then
			bot._windowEndOwnHalfUntil = DotaTime() + FarmRules.WINDOW_END_OWN_HALF
		end
		bot.farmLocation = to
		bot._farmWithdrawUntil = DotaTime() + 1
		bot._farmExitReason = "enemy_half_withdraw"
		FarmLog(
			"[SHy-FARM] t=%.0f %s enemy-half-withdraw why=%s mode=%s at=%.0f,%.0f to=%.0f,%.0f alive=%d/%d",
			DotaTime(),
			ShortName(bot),
			withdrawWhy,
			tostring(bot:GetActiveMode()),
			bot:GetLocation().x,
			bot:GetLocation().y,
			to.x,
			to.y,
			Fu.GetNumOfAliveHeroes(false),
			Fu.GetNumOfAliveHeroes(true)
		)
		-- The window-end walk home outranks team roam's hunts (push_rules.lua WINDOW_END_WITHDRAW_DESIRE), and attack
		-- mode once attack held the bot (FarmMode.WindowEndWalkDesire, game 132 fix).
		if withdrawWhy == "window-end" then
			return FarmMode.WindowEndWalkDesire()
		end
		return FARM_WITHDRAW_DESIRE
	end
	bot._farmWithdrawUntil = nil
	bot._farmWithdrawTo = nil
	bot._farmWithdrawWhy = nil
	local maxDefendDesire =
		math.max(GetDefendLaneDesire(LANE_TOP), GetDefendLaneDesire(LANE_MID), GetDefendLaneDesire(LANE_BOT))
	if maxDefendDesire > 0.5 then
		local defendLane, defendDesire = Fu.GetMostDefendLaneDesire()
		local defendFrontLocation = GetLaneFrontLocation(GetTeam(), defendLane, 0)
		local alliesAtFront = Fu.GetAlliesNearLoc(defendFrontLocation, 2500)
		if #alliesAtFront >= 3 then
			local frontDistance = GetUnitToLocationDistance(bot, defendFrontLocation)
			local hasTp = Fu.Item.GetItemCharges(bot, "item_tpscroll") >= 1
			if frontDistance <= 3500 or hasTp then
				bot._farmExitReason = "serious_defend"
				return BOT_MODE_DESIRE_VERYLOW
			end
		end
	end
	-- Only the bear reads the answer (canFarm below), so only the bear walks every unit for it (#486).
	local loneDruid = bot:GetUnitName() == "npc_dota_hero_lone_druid_bear" and Fu.CheckLoneDruid() or {}
	local botMode = bot:GetActiveMode()
	local botModeDesire = bot:GetActiveModeDesire()
	local isAlive = bot:IsAlive()
	local isMainHero = not bot:HasModifier("modifier_arc_warden_tempest_double") and not Fu.IsMeepoClone(bot)
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600)
	local alliesAtTormentor = Fu.GetAlliesNearLoc(Fu.GetTormentorLocation(GetTeam()), 1600)
	local alliesAtRoshan = Fu.GetAlliesNearLoc(Fu.GetCurrentRoshanLocation(), 1200)
	local isRoshanAlive = Fu.IsRoshanAlive()
	local allyNetworth, enemyNetworth = Fu.GetInventoryNetworth()
	local networthLead = allyNetworth - enemyNetworth
	local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
	local aliveAllies = Fu.GetNumOfAliveHeroes(false)
	if
		not isAlive
		or Fu.IsInLaningPhase()
		or Fu.IsDefending(bot) and botModeDesire > BOT_MODE_DESIRE_MODERATE
		or Fu.IsDoingRoshan(bot) and isMainHero
		or Fu.IsDoingTormentor(bot) and isMainHero
		or DotaTime() < 50
		or (botMode == BOT_MODE_SECRET_SHOP or botMode == BOT_MODE_RUNE or botMode == BOT_MODE_WARD or botMode == BOT_MODE_RETREAT or botMode == BOT_MODE_OUTPOST) and botModeDesire > 0
		or #alliesAtTormentor >= 2 and bot.tormentor_state == true
		or #alliesAtRoshan >= 2 and isRoshanAlive and isMainHero
		or Fu.DoesTeamHaveAegis() and not Fu.IsEarlyGame() and aliveAllies >= 4
		or FarmMode.IsUnitAroundLocation(GetAncient(GetTeam()):GetLocation(), 3200)
		or #nearbyEnemies > 0
		or aliveEnemies <= 1 and networthLead > 10000
	then
		if DotaTime() > 10 * 60 and DotaTime() > (bot._lastFarmEarlyLog or 0) + 15 then
			bot._lastFarmEarlyLog = DotaTime()
			log(
				string.format(
					"[FARM-EARLY] %s t=%.0f laning=%s defend=%s rosh=%s tor=%s enemies=%d ancient=%s aegis=%s nwAdv=%s alive=%dv%d",
					bot:GetUnitName(),
					DotaTime(),
					tostring(Fu.IsInLaningPhase()),
					tostring(Fu.IsDefending(bot) and botModeDesire > BOT_MODE_DESIRE_MODERATE),
					tostring(Fu.IsDoingRoshan(bot) and isMainHero),
					tostring(Fu.IsDoingTormentor(bot) and isMainHero),
					#nearbyEnemies,
					tostring(FarmMode.IsUnitAroundLocation(GetAncient(GetTeam()):GetLocation(), 3200)),
					tostring(Fu.DoesTeamHaveAegis() and not Fu.IsEarlyGame() and aliveAllies >= 4),
					tostring(aliveEnemies <= 1 and networthLead > 10000),
					aliveAllies,
					aliveEnemies
				)
			)
		end
		bot._farmExitReason = "early_exit"
		return BOT_MODE_DESIRE_NONE
	end
	if not isAlive then
		bot._farmExitReason = "dead"
		return BOT_MODE_DESIRE_NONE
	end
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local teamMember = GetTeamMember(i)
		if
			bot ~= teamMember
			and Fu.IsValidHero(teamMember)
			and Fu.IsInRange(bot, teamMember, 2000)
			and Fu.IsRetreating(teamMember)
		then
			local enemiesTargetingAlly = Fu.GetHeroesTargetingUnit(nearbyEnemies, teamMember)
			if #enemiesTargetingAlly >= 2 or teamMember:WasRecentlyDamagedByAnyHero(1.0) then
				bot._farmExitReason = "retreating_ally"
				return BOT_MODE_DESIRE_NONE
			end
		end
	end
	local teamFightLocation = Fu.GetTeamFightLocation(bot)
	if teamFightLocation ~= nil and GetUnitToLocationDistance(bot, teamFightLocation) < 2500 then
		if bot:GetLevel() >= 18 or not Fu.IsCore(bot) then
			bot._farmExitReason = "teamfight_nearby"
			return BOT_MODE_DESIRE_NONE
		end
	end
	local aliveEnemyCount = Fu.GetNumOfAliveHeroes(true)
	local aliveAllyCount = Fu.GetNumOfAliveHeroes(false)
	local roshanAlive = Fu.IsRoshanAlive()
	local alliesNearRoshan = Fu.GetAlliesNearLoc(Fu.GetCurrentRoshanLocation(), 1200)
	if teamPlayers == nil then
		teamPlayers = GetTeamPlayers(GetTeam())
	end
	if FarmMode.IsUnitAroundLocation(GetAncient(GetTeam()):GetLocation(), 3000) then
		bot._farmExitReason = "enemies_at_ancient"
		return BOT_MODE_DESIRE_NONE
	end
	secondOfMinute = math.floor(DotaTime()) % 60
	if
		not Fu.Role.IsCampRefreshDone()
		and Fu.Role.GetAvailableCampCount() < Fu.Role.GetCampCount()
		and (DotaTime() > 20 and secondOfMinute > 0 and secondOfMinute < 2)
	then
		Fu.Role["availableCampTable"], Fu.Role["campCount"] = Fu.Site.RefreshCamp(bot)
		Fu.Role["hasRefreshDone"] = true
	end
	if Fu.Role.IsCampRefreshDone() and secondOfMinute > 52 then
		Fu.Role["hasRefreshDone"] = false
	end
	availableCamps = Fu.Role["availableCampTable"]
	-- While behind (push.lua flag) or with fewer heroes alive: own-side camps, lane creeps, and enemy camps
	-- behind our deeper wave on a lane that is not the behind one (CampOpenWhileBehind). Game 062: any lane
	-- marked behind anywhere shut every enemy camp, and the wrapper bug in Site.IsEnemyCamp shut ours too.
	-- Otherwise enemy camps need our wave about as deep as the camp (EnemyCampCovered), see CampAllowed.
	local keepOwnSide = not Fu.IsInLaningPhase() and (BehindLaneNear(nil) ~= nil or aliveEnemyCount > aliveAllyCount)
	keepOwnSideNow, aliveEnemyCountNow = keepOwnSide, aliveEnemyCount
	availableCamps = FilterCamps(availableCamps)
	if preferredCamp ~= nil and not CampAllowed(preferredCamp) then
		-- Behind, or enemies seen at the camp: drop it now. Only uncovered: keep it the few seconds of the
		-- camp keep window (the wave front moves; a camp at the edge flipped back and forth).
		local hard = keepOwnSide or Fu.Site.IsCampDangerous(bot, preferredCamp)
		-- #333: a camp the bot is finishing (FarmMode.FinishHolds) is not dropped for being on the enemy side.
		local finishWait = keepOwnSide and FarmMode.FinishHolds() and not Fu.Site.IsCampDangerous(bot, preferredCamp)
		if FarmRules.CanSwitchCamp(DotaTime(), campChosenAt, hard) and not finishWait then
			if keepOwnSide then
				FarmLog(
					"[SHy-FARM] t=%.0f %s enemy-camp-drop at=%s",
					DotaTime(),
					ShortName(bot),
					CampKey(preferredCamp)
				)
			end
			local dropWhy = "uncovered"
			if keepOwnSide then
				dropWhy = "enemy-camp-drop"
			elseif CampAllowedBySide(preferredCamp) then
				dropWhy = "danger"
			end
			PickCamp(availableCamps, dropWhy)
		end
	end
	if isAlive and bot:HasModifier("modifier_arc_warden_tempest_double") then
		if roshanAlive then
			for _, allyHero in pairs(alliesNearRoshan) do
				if
					allyHero ~= bot
					and Fu.IsValidHero(allyHero)
					and allyHero:GetUnitName() == "npc_dota_hero_arc_warden"
					and Fu.IsDoingRoshan(allyHero)
				then
					local allyTarget = allyHero:GetAttackTarget()
					if Fu.IsRoshan(allyTarget) and Fu.GetHP(allyTarget) < 0.4 or botMode == BOT_MODE_ITEM then
						if preferredCamp == nil then
							PickCamp(availableCamps, "pick")
						end
						return RemapValClamped(
							Fu.GetHP(bot),
							0.2,
							0.7,
							BOT_MODE_DESIRE_MODERATE,
							BOT_MODE_DESIRE_VERYHIGH
						)
					end
				end
			end
		end
	end
	if isAlive and Fu.IsMeepoClone(bot) then
		if roshanAlive then
			for _, allyHero in pairs(alliesNearRoshan) do
				if
					allyHero ~= bot
					and Fu.IsValidHero(allyHero)
					and not Fu.IsMeepoClone(allyHero)
					and allyHero:GetUnitName() == "npc_dota_hero_meepo"
					and Fu.IsDoingRoshan(allyHero)
				then
					local allyTarget = allyHero:GetAttackTarget()
					if Fu.IsRoshan(allyTarget) and Fu.GetHP(allyTarget) < 0.25 or botMode == BOT_MODE_ITEM then
						if preferredCamp == nil then
							PickCamp(availableCamps, "pick")
						end
						return RemapValClamped(
							Fu.GetHP(bot),
							0.2,
							0.7,
							BOT_MODE_DESIRE_MODERATE,
							BOT_MODE_DESIRE_VERYHIGH
						)
					end
				end
			end
		end
	end
	if Fu.DoesTeamHaveAegis() and not Fu.IsEarlyGame() and aliveAllyCount >= 4 then
		bot._farmExitReason = "aegis_push"
		return BOT_MODE_DESIRE_VERYLOW
	end
	if DotaTime() > lastKillCheckTime + killCheckInterval then
		lastKillCheckTime = DotaTime()
		allyKills = Fu.GetNumOfTeamTotalKills(false)
		enemyKills = Fu.GetNumOfTeamTotalKills(true)
		if enemyKills > allyKills + loseKillGap and Fu.Role.NotSayRate() then
			Fu.Role["sayRate"] = true
			if RandomInt(1, 6) < 3 then
				bot:ActionImmediate_Chat(Localization.Get("say_will_lose"), true)
			else
				bot:ActionImmediate_Chat(Localization.Get("say_will_lose_2"), true)
			end
		end
		if allyKills > enemyKills + winKillGap and Fu.Role.NotSayRate() then
			Fu.Role["sayRate"] = true
			if RandomInt(1, 6) < 3 then
				bot:ActionImmediate_Chat(Localization.Get("say_will_win"), true)
			else
				bot:ActionImmediate_Chat(Localization.Get("say_will_win_2"), true)
			end
		end
	end
	local allyCount = Fu.GetAllyCount(bot, 1400)
	if allyCount >= 4 or bot:GetLevel() >= 23 and allyCount >= 3 or GetRoshanDesire() > BOT_MODE_DESIRE_VERYHIGH then
		local nearbyNeutrals = bot:GetNearbyNeutralCreeps(bot:GetAttackRange())
		if #nearbyNeutrals == 0 then
			lastTeamActivityTime = DotaTime()
		end
	end
	local handOfMidas = Fu.IsItemAvailable("item_hand_of_midas")
	if Fu.IsInAllyArea(bot) and Fu.CanCastAbility(handOfMidas) then
		if preferredCamp == nil then
			PickCamp(availableCamps, "pick")
		end
		return RemapValClamped(Fu.GetHP(bot), 0.2, 0.7, BOT_MODE_DESIRE_MODERATE, BOT_MODE_DESIRE_VERYHIGH)
	end
	if Fu.IsDefending(bot) and botModeDesire >= 0.75 then
		local defendLane, defendDesire = Fu.GetMostDefendLaneDesire()
		local defendFrontLocation = GetLaneFrontLocation(GetTeam(), defendLane, -600)
		local alliesAtFront = Fu.GetAlliesNearLoc(defendFrontLocation, 2200)
		local nearbyNeutrals = bot:GetNearbyNeutralCreeps(Min(bot:GetAttackRange(), 1600))
		if
			#nearbyNeutrals == 0
			and #alliesAtFront >= 2
			and (not isCarry or bot:GetLevel() >= 15 or Fu.IsLateGame())
		then
			lastTeamActivityTime = DotaTime()
		end
	end
	if lastTeamActivityTime > DotaTime() - 3.0 and not isCarry and not isMidlaner then
		bot._farmExitReason = "team_activity"
		return BOT_MODE_DESIRE_VERYLOW
	end
	local pushingAllies = 0
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local teamMember = GetTeamMember(i)
		if teamMember ~= nil and teamMember ~= bot and teamMember:IsAlive() then
			local mode = teamMember:GetActiveMode()
			if
				mode == BOT_MODE_PUSH_TOWER_TOP
				or mode == BOT_MODE_PUSH_TOWER_MID
				or mode == BOT_MODE_PUSH_TOWER_BOT
			then
				pushingAllies = pushingAllies + 1
			end
		end
	end
	if isOfflaner and Fu.IsLateGame() then
		if bot:GetActiveMode() == BOT_MODE_ASSEMBLE then
			lastAssembleTime = DotaTime()
		end
		if DotaTime() - lastAssembleTime < 5 then
			bot._farmExitReason = "assemble"
			return BOT_MODE_DESIRE_VERYLOW
		end
		if Fu.IsTeamActivityCount(bot, 3) then
			bot._farmExitReason = "team_activity_3"
			return BOT_MODE_DESIRE_VERYLOW
		end
	end
	if pushingAllies >= 4 then
		bot._farmExitReason = "4_allies_pushing"
		return BOT_MODE_DESIRE_VERYLOW
	end
	local isTimeToFarm = Fu.Site.IsTimeToFarm(bot)
	local isDefending = Fu.IsDefending(bot)
	local armor = bot:GetArmor()
	local canFarm = GetGameMode() ~= GAMEMODE_MO
		and isTimeToFarm
		and (not isDefending or botModeDesire < BOT_MODE_DESIRE_MODERATE)
		and (
			bot:GetUnitName() ~= "npc_dota_hero_lone_druid_bear"
			or bot:HasScepter() and not Fu.IsValid(loneDruid.hero)
		)
	if IsDebug and DotaTime() > 3 * 60 and not canFarm and DotaTime() > (bot._lastFarmBlockLog or 0) + 10 then
		bot._lastFarmBlockLog = DotaTime()
		log(
			"[FARM-BLOCK] %s t=%.0f SKIPPED: isTimeToFarm=%s defending=%s armor=%.0f pos=%s",
			bot:GetUnitName(),
			DotaTime(),
			tostring(isTimeToFarm),
			tostring(isDefending),
			armor,
			tostring(Fu.GetPosition(bot))
		)
	end
	if not canFarm and noAltKeep ~= nil then
		EndNoAltKeep("no-farm")
	end
	if canFarm then
		if preferredCamp == nil and noAltKeep == nil then
			PickCamp(availableCamps, "pick")
		end
		if Fu.GetDistanceFromEnemyFountain(bot) > 4000 then
			laneCreeps = bot:GetNearbyLaneCreeps(1600, true)
			if #laneCreeps == 0 and Fu.IsInAllyArea(bot) and FarmMode.IsNearLaneFront(bot) then
				laneCreeps = bot:GetNearbyLaneCreeps(1600, false)
			end
		end
		if keepOwnSide and #laneCreeps > 0 then
			local center = Fu.GetCenterOfUnits(laneCreeps)
			local ourAncient, theirAncient = GetAncient(GetTeam()), GetAncient(GetOpposingTeam())
			if
				ourAncient ~= nil
				and theirAncient ~= nil
				and GetUnitToLocationDistance(theirAncient, center) + 1280
					< GetUnitToLocationDistance(ourAncient, center)
			then
				laneCreeps = {}
			end
		end
		-- The wave next to the bot, by the danger map (#227): 3+ enemies could be there within 5s and no ally is near
		-- (or the far side with 2+ / 3+ missing). The lane fronts and camps below are checked the same way.
		if #laneCreeps > 0 then
			local waveCenter = Fu.GetCenterOfUnits(laneCreeps)
			local why, info, held = SpotDangerWhy(waveCenter, false, "wave", true)
			if why ~= nil then
				LogDangerSkips({ DangerSkipEntry("wave", waveCenter, why, info, held) }, nil, "next-spot")
				laneCreeps = {}
			else
				LogDangerSkips(nil, { "wave" }, nil)
			end
		end
		if #laneCreeps > 0 then
			local enemiesNearCreeps = Fu.GetEnemiesNearLoc(Fu.GetCenterOfUnits(laneCreeps), 1600)
			if #enemiesNearCreeps == 0 then
				-- The no-alternative keep (#227): its wave walked past the wait point under our tower (farmed: the
				-- keep did its job, this path goes on farming it), or another enemy wave was allowed (alt). Our own
				-- creeps walking through the cover do not end a keep that has not seen its wave yet.
				local ownCreeps = laneCreeps[1] ~= nil and laneCreeps[1]:GetTeam() == GetTeam()
				if noAltKeep ~= nil and TickNoAltKeep(availableCamps) ~= nil and NoAltKeepCreep() == nil then
					if noAltKeep.creepsAt ~= nil then
						EndNoAltKeep("farmed")
					elseif not ownCreeps then
						EndNoAltKeep("alt")
					end
				end
				if noAltKeep == nil or not ownCreeps then
					bot.farmLocation = Fu.GetCenterOfUnits(laneCreeps)
					if not ownCreeps then
						FarmMode.LaneOverCamp(0, bot.farmLocation)
					end
					return BOT_MODE_DESIRE_VERYHIGH
				end
				laneCreeps = {}
			elseif noAltKeep ~= nil then
				-- An enemy hero near the wave next to the bot: the farm leaves it, and the keep with it.
				EndNoAltKeep("danger")
			end
		end
		if #laneCreeps == 0 then
			local teamFountain = Fu.GetTeamFountain()
			local enemyFountain = Fu.GetEnemyFountain()
			local bestLane = nil
			local bestScore = 0
			local laneSkips, laneClear = nil, {}
			-- #333: a bot leaves a lane front another ally already stands on (that ally farms it), or whose wave another
			-- bot of ours walks to (FarmMode.LaneTaken). After the laning stage every role does this (2026-12-24
			-- decision); before it, only a core.
			local laneRole = FarmMode.WaveWatch.Rules.LaneRoleOk(Fu.IsCore(bot), Fu.IsInLaningPhase())
			-- #333 (2026-12-24 decision): the fronts with a real wave, for FarmMode.PickBaseLane after the loop.
			local waveFronts = {}
			for _, lane in pairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
				local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
				local frontDistance = GetUnitToLocationDistance(bot, laneFront)
				local distanceToOurFountain = Fu.GetDistance(laneFront, teamFountain)
				local distanceToEnemyFountain = Fu.GetDistance(laneFront, enemyFountain)
				local ourHalf = distanceToOurFountain < distanceToEnemyFountain
				-- A real enemy wave there (2+ creeps seen; nil: none). One in reach of the camp may be farther away
				-- the nearer it is to our Ancient (wave.reach, Rules.LaneReach).
				local wave = ourHalf and laneRole and FarmMode.LaneWaveRead(lane, laneFront, frontDistance) or nil
				if
					ourHalf
					and frontDistance < (wave ~= nil and wave.reach or FarmMode.WaveWatch.Rules.LANE_REACH)
					and not (laneRole and FarmMode.AllyOnSpot(laneFront, 1200))
					and not (laneRole and FarmMode.LaneTaken(lane, wave))
				then
					local lastSeenEnemies = Fu.GetLastSeenEnemiesNearLoc(laneFront, 1600)
					local dangerWhy, dangerInfo, held = nil, nil, false
					if #lastSeenEnemies == 0 then
						dangerWhy, dangerInfo, held = SpotDangerWhy(laneFront, false, "lane" .. lane, true)
						if dangerWhy ~= nil then
							laneSkips = laneSkips or {}
							laneSkips[#laneSkips + 1] =
								DangerSkipEntry("lane" .. lane, laneFront, dangerWhy, dangerInfo, held)
						else
							laneClear[#laneClear + 1] = "lane" .. lane
						end
					end
					if #lastSeenEnemies == 0 and dangerWhy == nil then
						local score = 1
							/ math.max(1, frontDistance)
							* distanceToEnemyFountain
							/ math.max(1, distanceToOurFountain)
						-- #333: a front with a real enemy wave (2+ creeps seen) ranks above an empty one.
						if wave ~= nil then
							score = score * 100
							waveFronts[#waveFronts + 1] = wave
						end
						if score > bestScore then
							bestScore = score
							bestLane = lane
						end
					end
				end
			end
			-- #333 (2026-12-24 decision): of the real waves in reach, the one nearest our base, not the one nearest the bot.
			bestLane = FarmMode.PickBaseLane(waveFronts, bestLane)
			LogDangerSkips(laneSkips, laneClear, function()
				if bestLane ~= nil then
					return "lane" .. bestLane
				end
				return "camp:" .. CampKey(preferredCamp)
			end)
			if bestLane ~= nil then
				local farmLaneLocation = GetLaneFrontLocation(GetTeam(), bestLane, 0)
				if not IsLocationPassable(farmLaneLocation) then
					farmLaneLocation = Fu.AdjustLocationWithOffsetTowardsFountain(farmLaneLocation, 200)
				end
				if IsLocationPassable(farmLaneLocation) then
					-- A lane front the danger map allows (#227): the keep's own lane goes on waiting at the cover
					-- point (the front may be past it); another lane ends the keep.
					if noAltKeep ~= nil and noAltKeep.lane ~= bestLane then
						EndNoAltKeep("alt")
					end
					if noAltKeep == nil then
						bot.farmLocation = farmLaneLocation
						-- #333: a bot takes a real wave there over its camp (Think follows the lane target).
						if FarmMode.LaneOverCamp(bestLane, farmLaneLocation) then
							-- #333 (game 245): the team's note in this frame, so the next bot picks something else.
							FarmMode.WaveWatch.PickLaneFarm(
								bot,
								bestLane,
								GetUnitToLocationDistance(bot, GetLaneFrontLocation(GetTeam(), bestLane, 0))
							)
						end
						return BOT_MODE_DESIRE_VERYHIGH
					end
				end
			end
		end
		if #laneCreeps == 0 then
			if preferredCamp == nil and noAltKeep == nil then
				PickCamp(availableCamps, "pick")
			end
			if IsDebug then
				log(
					"[FARM-CAMP] %s t=%.0f prefCamp=%s farmState=%d",
					bot:GetUnitName(),
					DotaTime(),
					tostring(preferredCamp ~= nil),
					farmState
				)
			end
			if preferredCamp ~= nil then
				if not Fu.Site.IsModeSuitableToFarm(bot) then
					-- #333: the camp is kept while the bot finishes it (FarmMode.FinishHolds); FinishStep floors this.
					if not FarmMode.FinishHolds() then
						SetPreferredCamp(nil, "mode-not-suitable")
					end
					bot._farmExitReason = "mode_not_suitable_" .. tostring(botMode)
					return BOT_MODE_DESIRE_VERYLOW
				elseif bot:GetHealth() <= 200 then
					SetPreferredCamp(nil, "low-hp")
					lastTeamActivityTime = DotaTime()
					bot._farmExitReason = "low_hp"
					return BOT_MODE_DESIRE_VERYLOW
				elseif farmState == farmStateCamp then
					bot._farmExitReason = "farming_camp"
					return BOT_MODE_DESIRE_ABSOLUTE
				else
					bot.farmLocation = preferredCamp.cattr.location
					bot._farmExitReason = "walk_to_camp"
					return BOT_MODE_DESIRE_VERYHIGH
				end
			end
		end
		-- Nothing left because the danger map skipped the waves (#227, game 084 alt=camp:none): wait for the safest wave
		-- by our towers instead of leaving farm and coming back every second. VERYHIGH like the lane front above: the
		-- push scaling in GetDesire already cuts it when the team pushes (game 084: 0.6 -> 0.24 at push 0.7), and a
		-- MODERATE (0.35 -> 0.15) lost to the bot's own weak push (0.20), which did not hit the wave either.
		-- Not gated on the active mode (Fu.Site.IsModeSuitableToFarm reads it): that would turn it on and off again.
		-- Game 087: the wait was chosen again every think and lost to the next camp pick; now it is kept
		-- (noAltKeep, TickNoAltKeep) until its own end rules say so.
		if #laneCreeps == 0 and preferredCamp == nil then
			local waitAt = TickNoAltKeep(availableCamps)
			if waitAt == nil and noAltKeep == nil and waveSkippedNow and bot:GetHealth() > 200 then
				waitAt = StartNoAltKeep()
			end
			if waitAt ~= nil then
				local keepCreep = NoAltKeepCreep()
				if keepCreep ~= nil then
					waitAt = keepCreep:GetLocation()
				end
				bot.farmLocation = waitAt
				bot._farmExitReason = "danger_no_alt"
				return BOT_MODE_DESIRE_VERYHIGH
			end
		end
	end
	if preferredCamp == nil then
		PickCamp(availableCamps, "pick")
		if preferredCamp ~= nil then
			bot.farmLocation = preferredCamp.cattr.location
		end
	end
	if not Fu.IsInLaningPhase() and Fu.IsCore(bot) and DotaTime() > 5 * 60 then
		if preferredCamp == nil then
			PickCamp(availableCamps, "pick")
		end
		if preferredCamp ~= nil then
			local maxPushDesire =
				math.max(GetPushLaneDesire(LANE_TOP), GetPushLaneDesire(LANE_MID), GetPushLaneDesire(LANE_BOT))
			local maxDefendDesire =
				math.max(GetDefendLaneDesire(LANE_TOP), GetDefendLaneDesire(LANE_MID), GetDefendLaneDesire(LANE_BOT))
			local aliveAllyHeroes = Fu.GetNumOfAliveHeroes(false)
			local aliveEnemyHeroes = Fu.GetNumOfAliveHeroes(true)
			-- Do not let this fallback beat push/defend: it used to always return VERYHIGH.
			local shouldGroup = maxDefendDesire > 0.4
				or maxPushDesire > 0.35
				or (Fu.IsLateGame() and aliveAllyHeroes >= 3 and aliveAllyHeroes >= aliveEnemyHeroes)
			if shouldGroup then
				bot._farmExitReason = "yield_to_push_defend"
				MatchTrace.Decide(
					bot,
					"farm_exit",
					"yield_to_push_defend",
					string.format(
						"yield farm push=%.2f defend=%.2f allies=%d enemies=%d",
						maxPushDesire,
						maxDefendDesire,
						aliveAllyHeroes,
						aliveEnemyHeroes
					),
					8
				)
				local chatKey = maxDefendDesire >= maxPushDesire and "say_leave_farm_defend" or "say_leave_farm_push"
				local chatKind = maxDefendDesire >= maxPushDesire and "leave_farm_defend" or "leave_farm_push"
				-- "Stop farming, push!" only when a push or defend actually bids (#307, game 095 59:24-60:23: four
				-- leave-farm lines from the late-game numbers rule alone, then more camp-switch: no mode beat farm's LOW).
				local bidding = maxDefendDesire > 0.4 or maxPushDesire > 0.35
				if not bidding and DotaTime() >= (bot._farmYieldLogAt or -999) then
					bot._farmYieldLogAt = DotaTime() + 10
					print(
						string.format(
							"[SHy-FARM] t=%.0f %s yield-quiet push=%.2f defend=%.2f allies=%d enemies=%d",
							DotaTime(),
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							maxPushDesire,
							maxDefendDesire,
							aliveAllyHeroes,
							aliveEnemyHeroes
						)
					)
				end
				if bidding and FarmDefend.ClaimDecisionChat(chatKind) then
					local chatLines = Localization.Get(chatKey)
					if type(chatLines) == "table" and #chatLines > 0 then
						ChatRules.SayDecision(bot, chatLines[RandomInt(1, #chatLines)], "leave_farm")
					elseif type(chatLines) == "string" then
						ChatRules.SayDecision(bot, chatLines, "leave_farm")
					end
				end
				return BOT_MODE_DESIRE_LOW
			end
			if not isTimeToFarm then
				bot._farmExitReason = "core_fallback_not_time"
				return BOT_MODE_DESIRE_MODERATE
			end
			return BOT_MODE_DESIRE_VERYHIGH
		end
	end
	if not Fu.IsInLaningPhase() and (Fu.IsLateGame() or bot:GetLevel() >= 18) then
		if preferredCamp == nil then
			PickCamp(availableCamps, "pick")
		end
		if preferredCamp ~= nil then
			return BOT_MODE_DESIRE_LOW
		end
	end
	if botModeDesire < 0.1 and DotaTime() > 5 * 60 then
		if preferredCamp ~= nil then
			return BOT_MODE_DESIRE_MODERATE
		end
		laneCreeps = bot:GetNearbyLaneCreeps(1600, true)
		-- The wave the danger map skipped above (or holds, #227) stays skipped here too.
		if #laneCreeps > 0 and SpotDangerWhy(Fu.GetCenterOfUnits(laneCreeps), false, "wave", true) ~= nil then
			laneCreeps = {}
		end
		if #laneCreeps > 0 then
			return BOT_MODE_DESIRE_MODERATE
		end
	end
	bot._farmExitReason = "end_fallback"
	return BOT_MODE_DESIRE_VERYLOW
end
function OnStart() end
function OnEnd()
	SetPreferredCamp(nil, "mode-end")
	-- #333: the camp visit's mode end, for [SHy-FARM] camp-left (FarmMode.FinishStep).
	FarmMode.NoteModeEnd()
	farmState = farmStateNone
	laneCreeps = {}
	bot._farmCommitKind = nil
	bot._farmCommitAt = 0
	bot:SetTarget(nil)
end
local lastThinkLogTime = 0
local function IsNeutralCreep(creep)
	if not Fu.IsValid(creep) or Fu.IsRoshan(creep) or Fu.IsTormentor(creep) then
		return false
	end
	if creep.IsNeutralUnitType and creep:IsNeutralUnitType() then
		return true
	end
	return creep.GetTeam and creep:GetTeam() == TEAM_NEUTRAL
end
-- Creeps kite off the camp box. A 900 scan from the hero marks the camp empty
-- while the last one is still alive, then a lane wave steals the bot.
local function CampNeutrals(bot, campLoc)
	local found = {}
	local seen = {}
	local function add(list)
		if list == nil then
			return
		end
		for _, creep in pairs(list) do
			if IsNeutralCreep(creep) and seen[creep] == nil then
				local nearBot = GetUnitToUnitDistance(bot, creep) <= 1400
				local nearCamp = campLoc ~= nil and GetUnitToLocationDistance(creep, campLoc) <= 1100
				if nearBot or nearCamp then
					seen[creep] = true
					found[#found + 1] = creep
				end
			end
		end
	end
	add(bot:GetNearbyNeutralCreeps(1600))
	add(bot:GetNearbyCreeps(1600, true))
	return found
end
function Think()
	if OhaCastGuard ~= nil and OhaCastGuard(GetBot()) then
		return
	end
	if IsDebug then
		local now = DotaTime()
		if now > lastThinkLogTime + 3 then
			lastThinkLogTime = now
			local canNotUseAction = Fu.CanNotUseAction(bot)
			local laneCreepsNearby = bot:GetNearbyLaneCreeps(1200, true)
			local neutralsNearby = bot:GetNearbyNeutralCreeps(900)
			log(
				"[FARM-THINK] %s t=%.0f desire=%.2f canNotUse=%s farmState=%d prefCamp=%s laneCreeps=%d neutrals=%d",
				bot:GetUnitName(),
				now,
				bot:GetActiveModeDesire(),
				tostring(canNotUseAction),
				farmState,
				tostring(preferredCamp ~= nil),
				#(laneCreepsNearby or {}),
				#(neutralsNearby or {})
			)
		end
	end
	if Fu.CanNotUseAction(bot) then
		return
	end
	-- The human's camp (#222): walk to it without stopping for lane creeps; at the camp the code below clears it.
	if HumanOrders.FarmThink(bot) then
		return
	end
	-- Enemy-half withdraw (GetDesireHelper): walk to our nearest tower, no stopping for creeps, around enemy heroes on
	-- the way (#12, live game 187 21:01: Bex walked home into Lion, Crystal Maiden and Sniper; withdraw_route.lua).
	if (bot._farmWithdrawUntil or -1) > DotaTime() and bot._farmWithdrawTo ~= nil then
		bot:Action_MoveToLocation(
			require(GetScriptDirectory() .. "/lib/systems/withdraw_route").Next(bot, bot._farmWithdrawTo)
		)
		return
	end
	-- Weaver's Swarm (#602): a beetle on this bot or an ally in reach is hit before camps and lane creeps when no enemy
	-- hero engages and we are not outnumbered (swarm_beetle.lua; [SHy-ROAM] swarm by=farm). Before the low-HP walk
	-- home: the beetle rides along and bites on the way.
	if require(GetScriptDirectory() .. "/lib/systems/swarm_beetle").ModeThink(bot, "farm") then
		return
	end
	if Fu.GetHP(bot) < 0.35 and bot:WasRecentlyDamagedByAnyHero(3.0) then
		local fountain = Fu.GetTeamFountain()
		bot:Action_MoveToLocation(fountain)
		return
	end
	-- #333 (game 245): the walk to a wave at our tower goes on past lane creeps, camps and the team's push.
	if FarmMode.ClaimWalkStep() then
		return
	end
	-- Idle fallback walk (IdleFallback) to a wave or the team; a camp target runs through the camp code below.
	if
		idleHold ~= nil
		and idleHold.kind ~= "camp"
		and (idleHold.kind == "fountain" or #bot:GetNearbyLaneCreeps(900, true) == 0)
	then
		bot:Action_MoveToLocation(idleHold.to)
		return
	end
	local pushingAllies = {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local teamMember = GetTeamMember(i)
		if teamMember ~= nil and teamMember ~= bot and teamMember:IsAlive() then
			local mode = teamMember:GetActiveMode()
			if
				mode == BOT_MODE_PUSH_TOWER_TOP
				or mode == BOT_MODE_PUSH_TOWER_MID
				or mode == BOT_MODE_PUSH_TOWER_BOT
			then
				if GetUnitToUnitDistance(bot, teamMember) < 5000 then
					table.insert(pushingAllies, teamMember)
				end
			end
		end
	end
	-- #333: not while the bot finishes its camp (FarmMode.FinishHolds).
	if #pushingAllies >= 3 and not FarmMode.FinishHolds() then
		local pushCenter = Fu.GetCenterOfUnits(pushingAllies)
		local offset = math.max(bot:GetAttackRange() / 2, 150)
		local followLocation = Fu.AdjustLocationWithOffsetTowardsFountain(pushCenter, offset)
		bot:Action_MoveToLocation(followLocation)
		return
	end
	if bot.isBear or string.find(bot:GetUnitName(), "lone_druid_bear") then
		local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
		local loneDruid = Utils.GetLoneDruid(bot)
		if loneDruid and loneDruid.hero and Fu.IsValidHero(loneDruid.hero) then
			local druidTarget = loneDruid.hero:GetAttackTarget()
			if
				Fu.IsValid(druidTarget)
				and Fu.CanBeAttacked(druidTarget)
				and GetUnitToUnitDistance(bot, druidTarget) < 1200
			then
				bot:Action_AttackUnit(druidTarget, true)
				return
			end
			local druidDistance = GetUnitToUnitDistance(bot, loneDruid.hero)
			if druidDistance > 500 then
				bot:Action_MoveToLocation(loneDruid.hero:GetLocation())
				return
			end
		end
	end
	-- The no-alternative keep (#227): wait at the cover point and hit only the kept wave's creeps there. The walk below
	-- stopped 1200 short of the point and the fallback then attack-moved to the lane front, out of the cover
	-- (game 087: wait= 200-903, so the front was the nearer target).
	if noAltKeep ~= nil and preferredCamp == nil then
		local keepCreep = NoAltKeepCreep()
		if keepCreep ~= nil then
			if GetUnitToUnitDistance(bot, keepCreep) > bot:GetAttackRange() then
				bot:Action_MoveToLocation(keepCreep:GetLocation())
			else
				bot:Action_AttackUnit(keepCreep, false)
			end
			return
		end
		if GetUnitToLocationDistance(bot, noAltKeep.to) > 150 then
			bot:Action_MoveToLocation(noAltKeep.to)
		end
		return
	end
	-- #333: a wave the desire picked over the camp this second (the wave watch's claim, or a lane wave a core takes,
	-- FarmMode.LaneOverCamp). Walk to it ahead of the camp; next to its creeps the lane code below hits them.
	local laneTarget = bot._farmLaneTarget
	local laneTargetNow = laneTarget ~= nil and DotaTime() - (laneTarget.at or -999) <= 1 and not FarmMode.FinishHolds()
	if laneTargetNow then
		farmState = farmStateNone
		-- #333 (2026-12-24 decision): the team's note that this bot farms that lane's wave (WaveWatch.LaneFarmBy).
		FarmMode.WaveWatch.NoteLaneFarm(
			bot,
			laneTarget.lane,
			GetUnitToLocationDistance(bot, laneTarget.loc),
			laneTarget.kind == "claim"
		)
		if #bot:GetNearbyLaneCreeps(900, true) == 0 then
			bot:Action_MoveToLocation(laneTarget.loc)
			return
		end
	end
	secondOfMinute = math.floor(DotaTime()) % 60
	if
		preferredCamp == nil
		and bot.farmLocation
		and IsLocationPassable(bot.farmLocation)
		and GetUnitToLocationDistance(bot, bot.farmLocation) > 1200
	then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(900, true)
		local nearbyNeutrals = bot:GetNearbyNeutralCreeps(500)
		if #nearbyLaneCreeps == 0 and #nearbyNeutrals == 0 then
			bot:Action_MoveToLocation(bot.farmLocation)
			return
		end
	end
	local commitDuration = 4.0
	bot._farmCommitKind = bot._farmCommitKind or nil
	bot._farmCommitAt = bot._farmCommitAt or 0
	local now = GameTime()
	local isCommitted = bot._farmCommitKind ~= nil and now - bot._farmCommitAt < commitDuration
	local campLoc = preferredCamp ~= nil and preferredCamp.cattr.location or nil
	local campCreeps = CampNeutrals(bot, campLoc)
	-- #333: the camp visit's neutrals, for the camp finish and [SHy-FARM] camp-left (FarmMode.FinishStep).
	FarmMode.NoteCamp(campLoc, campCreeps)
	local finishingCamp = #campCreeps > 0
		and (bot._farmCommitKind == "camp" or (campLoc ~= nil and GetUnitToLocationDistance(bot, campLoc) <= 1200))
	local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(900, true)
	local preferLane = true
	if preferredCamp ~= nil and nearbyLaneCreeps ~= nil and #nearbyLaneCreeps > 0 then
		local campLocation = preferredCamp.cattr.location
		local campDistance = GetUnitToLocationDistance(bot, campLocation)
		local creepDistance = GetUnitToUnitDistance(bot, nearbyLaneCreeps[1])
		preferLane = creepDistance * 1.3 < campDistance
	end
	if isCommitted and bot._farmCommitKind == "camp" or finishingCamp then
		preferLane = false
	end
	if laneTargetNow then
		preferLane = true
	end
	if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps > 0 and farmState ~= farmStateCamp and preferLane then
		bot._farmCommitKind = "lane"
		bot._farmCommitAt = now
		local enemyTowers = bot:GetNearbyTowers(1600, true)
		if Fu.IsValidBuilding(enemyTowers[1]) then
			if enemyTowers[1]:GetAttackTarget() == bot or bot:WasRecentlyDamagedByTower(5.0) then
				bot:Action_MoveToLocation(Fu.VectorAway(bot:GetLocation(), enemyTowers[1]:GetLocation(), 1600))
				return
			end
		end
		local weakestCreep = nil
		local minHealth = math.huge
		for _, creep in pairs(nearbyLaneCreeps) do
			if
				Fu.IsValid(creep)
				and Fu.CanBeAttacked(creep)
				and not Fu.IsRoshan(creep)
				and not Fu.IsTormentor(creep)
			then
				local health = creep:GetHealth()
				if health < minHealth then
					weakestCreep = creep
					minHealth = health
				end
			end
		end
		if Fu.IsValid(weakestCreep) then
			local attackRange = bot:GetAttackRange()
			if GetUnitToUnitDistance(bot, weakestCreep) > attackRange then
				bot:Action_MoveToLocation(weakestCreep:GetLocation())
				return
			else
				bot:Action_AttackUnit(weakestCreep, false)
				return
			end
		end
	end
	bot._farm_repick_at = bot._farm_repick_at or 0
	if GameTime() >= (bot._farm_repick_at or 0) then
		bot._farm_repick_at = GameTime() + 3.0
		if preferredCamp == nil then
			PickCamp(availableCamps, "pick")
		else
			local campDistance = GetUnitToLocationDistance(bot, preferredCamp.cattr.location)
			-- From the camps the desire allows (was the unfiltered team table: Think picked a camp the
			-- desire dropped again a moment later), and not within the keep window.
			-- #333: never while the bot finishes a camp (it stands at one with neutrals left).
			if
				campDistance > 1500
				and FarmRules.CanSwitchCamp(DotaTime(), campChosenAt, false)
				and not finishingCamp
				and not FarmMode.FinishHolds()
			then
				availableCamps = FilterCamps(Fu.Role["availableCampTable"])
				local closerCamp = Fu.Site.GetClosestNeutralSpwan(bot, availableCamps)
				if closerCamp and CampKey(closerCamp) ~= CampKey(preferredCamp) then
					local closerCampDistance = GetUnitToLocationDistance(bot, closerCamp.cattr.location)
					if
						closerCampDistance + 1000 < campDistance
						and not Fu.Site.IsCampDangerous(bot, closerCamp)
						-- The window-end goal camp is kept (FarmRules.GoalCampKeep, game 213 t=2522 fix), and so is a
						-- walk home's own-half pick (FarmRules.OwnHalfPickKeep, #87 item 204).
						and not FarmMode.GoalCampKept(CampKey(preferredCamp), campDistance)
					then
						SetPreferredCamp(closerCamp, "closer")
					end
				end
			end
		end
	end
	if preferredCamp == nil then
		PickCamp(availableCamps, "pick")
	end
	if preferredCamp ~= nil then
		local campLocation = preferredCamp.cattr.location
		local campDistance = GetUnitToLocationDistance(bot, campLocation)
		local laneCreepsNear = bot:GetNearbyLaneCreeps(1200, true)
		if #laneCreepsNear > 0 and not finishingCamp then
			local creepCenter = Fu.GetCenterOfUnits(laneCreepsNear)
			local creepCenterDistance = GetUnitToLocationDistance(bot, creepCenter)
			local enemiesNearCreeps = Fu.GetEnemiesNearLoc(creepCenter, 1600)
			local creepsOnEnemySide = GetUnitToLocationDistance(laneCreepsNear[1], Fu.GetEnemyFountain())
				< GetUnitToLocationDistance(laneCreepsNear[1], Fu.GetTeamFountain())
			if #enemiesNearCreeps == 0 and creepCenterDistance < campDistance and not creepsOnEnemySide then
				local targetCreep = laneCreepsNear[1]
				if Fu.IsValid(targetCreep) and Fu.CanBeAttacked(targetCreep) then
					if GetUnitToUnitDistance(bot, targetCreep) > bot:GetAttackRange() then
						bot:Action_MoveToLocation(targetCreep:GetLocation())
					else
						bot:Action_AttackUnit(targetCreep, false)
					end
					return
				end
			end
		end
		local campNeutrals = bot:GetNearbyCreeps(900, true)
		local alliesAtCamp = Fu.GetAlliesNearLoc(campLocation, 800)
		local allyFarmingCamp = false
		for _, allyHero in pairs(alliesAtCamp) do
			if
				allyHero ~= bot
				and Fu.IsValidHero(allyHero)
				and not allyHero:IsIllusion()
				and Fu.IsFarming(allyHero)
				and Fu.IsAttacking(allyHero)
			then
				allyFarmingCamp = true
				break
			end
		end
		-- Another ally is already on this camp: join it unless it is far (game 016: two bots near
		-- one camp kept turning away from each other; this gave way at 400).
		if allyFarmingCamp and campDistance > 1200 then
			Fu.Role["availableCampTable"] =
				Fu.Site.UpdateAvailableCamp(bot, preferredCamp, Fu.Role["availableCampTable"])
			availableCamps = FilterCamps(Fu.Role["availableCampTable"])
			PickCamp(availableCamps, "ally-on-camp")
		end
		if preferredCamp == nil then
		else
			campLocation = preferredCamp.cattr.location
			campDistance = GetUnitToLocationDistance(bot, campLocation)
			campNeutrals = CampNeutrals(bot, campLocation)
			local campLooksEmpty = (FarmMode.IsLocCanBeSeen(campLocation) and campDistance <= 700)
				or campDistance <= 300
			if #campNeutrals > 0 then
				bot._campEmptySince = 0
			elseif campLooksEmpty then
				if (bot._campEmptySince or 0) == 0 then
					bot._campEmptySince = now
				end
				if now - bot._campEmptySince > 1.2 then
					bot._campEmptySince = 0
					bot._farmCommitKind = nil
					FarmMode.MadstoneClear(preferredCamp)
					Fu.Role["availableCampTable"] =
						Fu.Site.UpdateAvailableCamp(bot, preferredCamp, Fu.Role["availableCampTable"])
					availableCamps = FilterCamps(Fu.Role["availableCampTable"])
					PickCamp(availableCamps, "cleared")
					farmState = farmStateNone
				end
			end
			if preferredCamp ~= nil and #campNeutrals > 0 then
				local weakestCreep = nil
				local minHealth = math.huge
				local ancientCreep = nil
				local anyAlive = nil
				for _, creep in pairs(campNeutrals) do
					if IsNeutralCreep(creep) then
						if
							anyAlive == nil
							or GetUnitToUnitDistance(bot, creep) < GetUnitToUnitDistance(bot, anyAlive)
						then
							anyAlive = creep
						end
						if Fu.CanBeAttacked(creep) then
							if not creep:IsAncientCreep() or bot:GetLevel() >= 10 and bot:GetArmor() >= 6 then
								local health = creep:GetHealth()
								if health < minHealth then
									weakestCreep = creep
									minHealth = health
								end
							elseif GetUnitToUnitDistance(bot, creep) < 700 then
								ancientCreep = creep
							end
						end
					end
				end
				local targetCreep = weakestCreep or ancientCreep
				if Fu.IsValid(targetCreep) then
					farmState = farmStateCamp
					bot._farmCommitKind = "camp"
					bot._farmCommitAt = now
					bot:SetTarget(targetCreep)
					bot:Action_AttackUnit(targetCreep, false)
					return
				elseif Fu.IsValid(anyAlive) then
					farmState = farmStateCamp
					bot._farmCommitKind = "camp"
					bot._farmCommitAt = now
					bot:Action_MoveToLocation(anyAlive:GetLocation())
					return
				end
			elseif preferredCamp ~= nil and campDistance > 200 then
				bot._farmCommitKind = "camp"
				bot._farmCommitAt = now
				bot:Action_MoveToLocation(campLocation)
				return
			elseif preferredCamp ~= nil and (bot._campEmptySince or 0) > 0 and now - bot._campEmptySince <= 1.2 then
				bot._farmCommitKind = "camp"
				bot._farmCommitAt = now
				bot:Action_MoveToLocation(campLocation)
				return
			end
		end
	end
	log(
		"[FARM-FALLBACK] %s t=%.0f prefCamp=%s laneCreeps=%d",
		bot:GetUnitName(),
		DotaTime(),
		tostring(preferredCamp ~= nil),
		#(laneCreeps or {})
	)
	local minDistance = 99999
	local nearestFront = nil
	for _, lane in pairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
		local distance = GetUnitToLocationDistance(bot, laneFront)
		if distance < minDistance then
			minDistance = distance
			nearestFront = laneFront
		end
	end
	-- The walk to farmLocation above stops 1200 short of it; this fallback then attack-moved to the nearest lane
	-- front. With that front more than 1200 from farmLocation the bot walked out of the ring and straight back
	-- (game 062, 13:46-13:56: Dazzle by our bottom T1 in farm, [SHy-STUCK] action=5 attack-move, path=2043
	-- moved=160; the likely cause). Head for farmLocation instead, so both branches agree.
	if
		nearestFront ~= nil
		and bot.farmLocation ~= nil
		and IsLocationPassable(bot.farmLocation)
		and Fu.GetLocationToLocationDistance(nearestFront, bot.farmLocation) > 1200
	then
		if DotaTime() >= (bot._farmFallbackLogAt or -999) then
			bot._farmFallbackLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s think-fallback to=farm-location at=%.0f,%.0f front=%.0f,%.0f dist=%d",
					DotaTime(),
					ShortName(bot),
					bot.farmLocation.x,
					bot.farmLocation.y,
					nearestFront.x,
					nearestFront.y,
					math.floor(GetUnitToLocationDistance(bot, bot.farmLocation))
				)
			)
		end
		bot:Action_AttackMove(bot.farmLocation)
	elseif nearestFront ~= nil then
		bot:Action_AttackMove(nearestFront)
	else
		bot:Action_AttackMove((radiantBaseLocation + direBaseLocation) / 2)
	end
	return
end
-- Wave watch (#333): this bot was picked for an enemy wave walking to our T1/T2 with nobody on it. It goes there
-- ahead of any camp (Think follows bot._farmLaneTarget; the item_tpscroll rule reads bot._waveClaimTpTo when the walk
-- is long). Asking takes the claim and prints [SHy-FARM] wave-claim; a bot that never gets here within
-- Rules.ACK_SECONDS loses it (wave-claim-drop why=no-ack). Not in a team fight next to the bot (the claim then drops).
-- Returns the desire, or nil when the bot holds no claim.
function FarmMode.WaveClaimDesire()
	bot._waveClaimTpTo = nil
	if not bot:IsAlive() or FarmMode.WaveWatch.HeldBy(bot) == nil then
		return nil
	end
	local teamFightLocation = Fu.GetTeamFightLocation(bot)
	if teamFightLocation ~= nil and GetUnitToLocationDistance(bot, teamFightLocation) < 2500 then
		return nil
	end
	local waveClaim = FarmMode.WaveWatch.ClaimFor(bot)
	if waveClaim == nil then
		return nil
	end
	-- #333, game 245: a walk whose TP was refused asks it again every few seconds, and TPs once it is safe.
	FarmMode.WaveWatch.RecheckTp(bot, waveClaim)
	-- #333, game 120: the danger at the TP's target is read again until the TP goes out; refused, the claim ends (one that
	-- began as a walk walks on).
	if
		waveClaim.tpTo ~= nil
		and not bot:IsChanneling()
		and GetUnitToLocationDistance(bot, waveClaim.tpTo) > 3000
		and not FarmMode.WaveWatch.TpStillSafe(bot, waveClaim)
	then
		return nil
	end
	bot.farmLocation = waveClaim.loc
	bot._farmLaneTarget = { loc = waveClaim.loc, at = DotaTime(), kind = "claim", lane = waveClaim.lane }
	bot._waveClaimTpTo = waveClaim.tpTo
	bot._waveClaimTpAt = DotaTime()
	-- The withdraw's walk (Think) gives way to the claim.
	bot._farmWithdrawUntil = nil
	bot._farmWithdrawTo = nil
	bot._farmExitReason = "wave_claim"
	-- Every claim skips GetDesire's push / defend / frequency scaling (FarmMode.ClaimKeep, game 243 second review).
	bot._waveClaimDesireAt = DotaTime()
	bot._waveClaimKind = waveClaim.kind
	bot._waveClaimLane = waveClaim.lane
	-- A support out of the team's push group (kind=push, #333 game 101 t=773 / t=1755: creep-only waves took our
	-- bottom T1 while 4-5 bots pushed elsewhere). Its desire beats the push floors, GetDesire skips the push scaling
	-- for it, and StrengthPush.LaneDesire keeps its push desire under it while bot._pushSpareClaimAt is fresh.
	if waveClaim.kind == "push" then
		bot._pushSpareClaimAt = DotaTime()
		return FarmMode.WaveWatch.Rules.PUSH_SPARE_DESIRE
	end
	return BOT_MODE_DESIRE_VERYHIGH
end

-- The walk of a claim for a wave at our tower (WaveWatch.WalkClaim), ahead of the camp finish, the push follow and the
-- lane creeps on the way. #333, game 245 t=1162-1186: Techies got 5462 nearer in 24s; on the way he hit lane creeps
-- (walk-hit t=1168), the farm switched his camp (camp-switch t=1172), then a bounty rune. Returns true when it moved.
-- Log: [SHy-FARM] wave-claim-walk: lane creeps or a camp finish it walked past; at most every 5s per bot.
function FarmMode.ClaimWalkStep()
	local target = bot._farmLaneTarget
	if target == nil or target.kind ~= "claim" or DotaTime() - (target.at or -999) > 1 then
		return false
	end
	local claim, dist = FarmMode.WaveWatch.WalkClaim(bot)
	if claim == nil then
		return false
	end
	farmState = farmStateNone
	FarmMode.WaveWatch.NoteLaneFarm(bot, claim.lane, dist, true)
	if DotaTime() >= (bot._waveClaimWalkLogAt or -999) then
		local creeps = #bot:GetNearbyLaneCreeps(900, true)
		local finishing = FarmMode.FinishHolds()
		if creeps > 0 or finishing then
			bot._waveClaimWalkLogAt = DotaTime() + 5
			FarmLog(
				"[SHy-FARM] t=%.0f %s wave-claim-walk lane=%s dist=%d creeps=%d finish=%s age=%.0f",
				DotaTime(),
				ShortName(bot),
				tostring(claim.lane),
				math.floor(dist),
				creeps,
				tostring(finishing),
				DotaTime() - claim.at
			)
		end
	end
	bot:Action_MoveToLocation(claim.loc)
	return true
end

-- [SHy-FARM] t= <hero> wave-claim-keep kind= lane= desire= push= defend=: a claim kept its desire where the team's push
-- or defend desire (above 0.45 / 0.55) would have scaled it down; at most once per 5 s per bot.
function FarmMode.ClaimKeepLog(desire)
	if DotaTime() < (bot._waveClaimKeepLogAt or -999) then
		return
	end
	local maxPush = math.max(GetPushLaneDesire(LANE_TOP), GetPushLaneDesire(LANE_MID), GetPushLaneDesire(LANE_BOT))
	local maxDefend =
		math.max(GetDefendLaneDesire(LANE_TOP), GetDefendLaneDesire(LANE_MID), GetDefendLaneDesire(LANE_BOT))
	if maxPush <= 0.45 and maxDefend <= 0.55 then
		return
	end
	bot._waveClaimKeepLogAt = DotaTime() + 5
	FarmLog(
		"[SHy-FARM] t=%.0f %s wave-claim-keep kind=%s lane=%s desire=%.2f push=%.2f defend=%.2f",
		DotaTime(),
		ShortName(bot),
		tostring(bot._waveClaimKind),
		tostring(bot._waveClaimLane),
		desire,
		maxPush,
		maxDefend
	)
end

-- Another allied hero within radius of loc that farms there: a human, a bot in farm mode, or a core (pos 1-3). A support
-- walking past does not count. Not this bot (by name: a handle from the unit list need not be the same object as
-- GetBot()), not an illusion.
function FarmMode.AllyOnSpot(loc, radius)
	local myName = bot:GetUnitName()
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= nil
			and ally:IsAlive()
			and not ally:IsIllusion()
			and ally:GetUnitName() ~= myName
			and GetUnitToLocationDistance(ally, loc) <= radius
			and (not ally:IsBot() or ally:GetActiveMode() == BOT_MODE_FARM or Fu.IsCore(ally))
		then
			return true
		end
	end
	return false
end

-- #333 (maintainer, game 099: "prioritize the task to make lane farm over jungle"): a bot takes a lane wave on our half
-- that no ally farms over its camp when it is in reach. A wave near our base uses WaveWatch.Rules.PreferBaseWave
-- (2026-12-24 decision: more slack the nearer our Ancient); an outer wave uses Rules.PreferLaneOverCamp. Sets
-- bot._farmLaneTarget, which Think follows ahead of the camp; the choice is held Rules.LANE_HOLD seconds while creeps are
-- left there, so the bot does not flip between the lane and the camp. lane: 1-3, 0 for the wave next to the bot.
-- Every role after the laning stage (2026-12-24 decision; Rules.LaneRoleOk), only a core before.
-- Log: [SHy-FARM] lane-over-camp, on a new choice (FarmMode.TakeLaneWave).
function FarmMode.LaneOverCamp(lane, loc)
	-- #333: no wave over a camp the bot is finishing (FarmMode.FinishHolds), not even a held one.
	if
		loc == nil
		or not FarmMode.WaveWatch.Rules.LaneRoleOk(Fu.IsCore(bot), Fu.IsInLaningPhase())
		or FarmMode.FinishHolds()
	then
		return false
	end
	local Rules = FarmMode.WaveWatch.Rules
	local now = DotaTime()
	local creeps = FarmMode.WaveWatch.EnemyCreepsNear(loc, 1200)
	local held = bot._farmLaneTarget
	if
		held ~= nil
		and held.kind == "lane"
		and held.lane == lane
		and now - (held.at or -999) <= 1.5
		and now - (held.chosenAt or -999) < Rules.LANE_HOLD
		and creeps >= 1
	then
		held.loc, held.at = loc, now
		return true
	end
	if Fu.GetDistance(loc, Fu.GetTeamFountain()) >= Fu.GetDistance(loc, Fu.GetEnemyFountain()) then
		return false
	end
	local campLoc = CampLoc(preferredCamp)
	-- #333: also a camp visit with neutrals left (farmState resets on every mode end, game 132).
	local finishing = FarmMode.AtCampWithNeutrals()
		or farmState == farmStateCamp and campLoc ~= nil and #CampNeutrals(bot, campLoc) > 0
	-- #333 (2026-12-24 decision): a wave near our base (or one hitting our tower) is decided by its own rule, with more
	-- slack the nearer our Ancient (FarmMode.BaseWaveRead); an outer wave goes on to the plain rule below.
	local read = FarmMode.BaseWaveRead(lane, loc, creeps, campLoc, finishing)
	if read.take ~= nil then
		if not read.take then
			return false
		end
		return FarmMode.TakeLaneWave(lane, loc, creeps, read)
	end
	local waveDist = GetUnitToLocationDistance(bot, loc)
	local campDist = campLoc ~= nil and GetUnitToLocationDistance(bot, campLoc) or nil
	-- #116: while the bot still needs Madstone for the open neutral tier, a wave past LANE_NEAR has less slack over
	-- the camp (MadstoneRules.LaneSlack); a wave within LANE_NEAR still wins.
	local need, cost = FarmMode.Madstone.Need(bot)
	local laneRead = {
		creeps = creeps,
		allyOn = FarmMode.AllyOnSpot(loc, 1200),
		waveDist = waveDist,
		campDist = campDist,
		finishing = finishing,
		slack = FarmMode.MadstoneRules.LaneSlack(Rules.LANE_SLACK, need, cost),
	}
	if not Rules.PreferLaneOverCamp(laneRead) then
		laneRead.slack = nil
		if Rules.PreferLaneOverCamp(laneRead) and now >= (bot._madstonePickLogAt or -999) then
			-- The plain rule would have taken the wave: the Madstone need kept the camp.
			bot._madstonePickLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s madstone-pick kind=camp-over-lane need=%d cost=%d wave=%d camp=%s creeps=%d",
					now,
					ShortName(bot),
					need,
					cost or 0,
					math.floor(waveDist),
					campDist ~= nil and tostring(math.floor(campDist)) or "none",
					creeps
				)
			)
		end
		return false
	end
	read.waveDist, read.campDist = waveDist, campDist
	return FarmMode.TakeLaneWave(lane, loc, creeps, read)
end

-- #333 (2026-12-24 decision): the read of a lane wave for FarmMode.LaneOverCamp: its depth (WaveWatch.BaseDepth), the
-- distances, and WaveWatch.Rules.PreferBaseWave's answer in read.take (nil: the rule does not apply, the plain rule
-- decides) with the slack it used in read.slack. read.rule is "base" or "plain".
function FarmMode.BaseWaveRead(lane, loc, creeps, campLoc, finishing)
	local Rules = FarmMode.WaveWatch.Rules
	local depth, deep, deepWhy = FarmMode.WaveWatch.BaseDepth(loc, lane)
	local read = { depth = depth, deep = deep, deepWhy = deepWhy, rule = "plain" }
	if not Rules.BaseApplies(depth, deep) then
		return read
	end
	read.creeps = creeps
	read.allyOn = FarmMode.AllyOnSpot(loc, 1200)
	read.waveDist = GetUnitToLocationDistance(bot, loc)
	read.campDist = campLoc ~= nil and GetUnitToLocationDistance(bot, campLoc) or nil
	read.finishing = finishing
	read.shrink = not deep and FarmMode.MadstoneShrink() or nil
	read.take, read.slack = Rules.PreferBaseWave(read)
	read.rule = "base"
	return read
end

-- The Madstone need's shrink of the lane slack as a factor 0-1 (nil: none). It comes from #116's FarmMode.Madstone and
-- FarmMode.MadstoneRules (PR #557) and is read only when that code is in the build; without it, nil.
function FarmMode.MadstoneShrink()
	local madstone, madstoneRules = FarmMode.Madstone, FarmMode.MadstoneRules
	if
		madstone == nil
		or madstoneRules == nil
		or type(madstone.Need) ~= "function"
		or type(madstoneRules.LaneSlack) ~= "function"
	then
		return nil
	end
	local need, cost = madstone.Need(bot)
	return madstoneRules.LaneSlack(1, need, cost)
end

-- The bot takes the lane wave over its camp (FarmMode.LaneOverCamp): the lane target Think follows (Think also writes
-- the team's note, WaveWatch.NoteLaneFarm). read: FarmMode.BaseWaveRead with waveDist and campDist.
-- Log: [SHy-FARM] lane-over-camp on a new choice (5s throttle): role= the bot's position, depth= the wave's distance to
-- our Ancient (-1: not known), slack= the slack the rule used (-1: the plain rule), deep= no, t2 or tower, rule=.
function FarmMode.TakeLaneWave(lane, loc, creeps, read)
	local now = DotaTime()
	local held = bot._farmLaneTarget
	local fresh = held ~= nil and held.kind == "lane" and held.lane == lane and now - (held.at or -999) <= 1.5
	bot._farmLaneTarget = {
		loc = loc,
		at = now,
		chosenAt = fresh and held.chosenAt or now,
		kind = "lane",
		lane = lane,
	}
	if not fresh and now >= (bot._laneOverCampLogAt or -999) then
		bot._laneOverCampLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s lane-over-camp lane=%d creeps=%d wave=%d camp=%s at=%.0f,%.0f role=%d depth=%d slack=%d deep=%s rule=%s mode=%s",
				now,
				ShortName(bot),
				lane,
				creeps,
				math.floor(read.waveDist or 0),
				read.campDist ~= nil and tostring(math.floor(read.campDist)) or "none",
				loc.x,
				loc.y,
				Fu.GetPosition(bot),
				math.floor(read.depth or -1),
				math.floor(read.slack or -1),
				read.deepWhy or "no",
				read.rule,
				-- farm: the bot goes there now. Another mode: farm's desire only offers it (game 245).
				tostring(ModeName(bot:GetActiveMode()))
			)
		)
	end
	return true
end

-- A lane front with a real enemy wave (2+ creeps seen within 1200) for the farm's lane pick: { lane, loc, dist, depth,
-- deep, campDist, inReach, reach }, nil when there is no real wave. dist is the bot's distance to it, depth and deep come
-- from WaveWatch.BaseDepth, and reach is how far away the front may be and still be a candidate.
function FarmMode.LaneWaveRead(lane, loc, dist)
	if FarmMode.WaveWatch.EnemyCreepsNear(loc, 1200) < 2 then
		return nil
	end
	local Rules = FarmMode.WaveWatch.Rules
	local depth, deep = FarmMode.WaveWatch.BaseDepth(loc, lane)
	local campLoc = CampLoc(preferredCamp)
	local campDist = campLoc ~= nil and GetUnitToLocationDistance(bot, campLoc) or nil
	-- In reach of the camp (Rules.WaveInReach): only such a wave gets the longer reach. A deep wave the camp beats stays
	-- a candidate only within LANE_REACH, as before, so the desire never picks a far front that Think then leaves for
	-- the camp.
	local inReach = Rules.WaveInReach(dist, campDist, Rules.BaseSlack(depth, deep, FarmMode.MadstoneShrink()))
	return {
		lane = lane,
		loc = loc,
		dist = dist,
		depth = depth,
		deep = deep,
		campDist = campDist,
		inReach = inReach,
		reach = inReach and Rules.LaneReach(depth) or Rules.LANE_REACH,
	}
end

-- Is a lane front's wave left to another bot of ours that walks to it in its farm mode (WaveWatch.LaneFarmBy)? wave is
-- FarmMode.LaneWaveRead's read (nil: no real wave there, then nothing is logged).
-- Log: [SHy-FARM] lane-skip why=taken (5s throttle per bot), for a real wave only.
function FarmMode.LaneTaken(lane, wave)
	local by = FarmMode.WaveWatch.LaneFarmBy(lane, bot, wave ~= nil and wave.dist or nil)
	if by == nil then
		return false
	end
	-- The bot picked it a moment ago and lost it to a nearer one (game 245): Think stops walking there.
	local held = bot._farmLaneTarget
	if held ~= nil and held.kind == "lane" and held.lane == lane then
		bot._farmLaneTarget = nil
	end
	if wave ~= nil and DotaTime() >= (bot._laneSkipLogAt or -999) then
		bot._laneSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s lane-skip why=taken lane=%d by=%s depth=%d dist=%d role=%d",
				DotaTime(),
				ShortName(bot),
				lane,
				(string.gsub(by, "npc_dota_hero_", "")),
				math.floor(wave.depth or -1),
				math.floor(wave.dist or 0),
				Fu.GetPosition(bot)
			)
		)
	end
	return true
end

-- #333 (2026-12-24 decision): of the lane fronts with a real wave (FarmMode.LaneWaveRead), the farm takes the one
-- nearest our Ancient when it is in reach of the camp (wave.inReach, WaveWatch.Rules.PickBaseWave), not the one nearest
-- the bot. A fresh lane choice is kept the flip guard's Rules.LANE_HOLD seconds while its wave is in reach. scoreLane
-- (the old pick by distance) is kept when no wave is in reach.
-- Log: [SHy-FARM] lane-pick why=nearest-base when the base-nearest wave beat a nearer one (5s throttle per bot).
function FarmMode.PickBaseLane(waves, scoreLane)
	if #waves == 0 then
		return scoreLane
	end
	local Rules = FarmMode.WaveWatch.Rules
	local now = DotaTime()
	local held = bot._farmLaneTarget
	local heldLane = nil
	if
		held ~= nil
		and held.kind == "lane"
		and now - (held.at or -999) <= 1.5
		and now - (held.chosenAt or -999) < Rules.LANE_HOLD
	then
		heldLane = held.lane
	end
	local lane, nearestLane, why = Rules.PickBaseWave(waves, heldLane)
	if lane == nil then
		return scoreLane
	end
	if why == "nearest-base" and now >= (bot._lanePickLogAt or -999) then
		bot._lanePickLogAt = now + 5
		local picked, nearest = nil, nil
		for _, wave in ipairs(waves) do
			if wave.lane == lane then
				picked = wave
			elseif wave.lane == nearestLane then
				nearest = wave
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s lane-pick why=nearest-base lane=%d depth=%d dist=%d over=%d overDepth=%d overDist=%d camp=%s role=%d",
				now,
				ShortName(bot),
				lane,
				math.floor(picked.depth or -1),
				math.floor(picked.dist or 0),
				nearestLane,
				math.floor(nearest.depth or -1),
				math.floor(nearest.dist or 0),
				picked.campDist ~= nil and tostring(math.floor(picked.campDist)) or "none",
				Fu.GetPosition(bot)
			)
		)
	end
	return lane
end

-- Camp visit and camp finish (#333, game 132; maintainer: "bots still often leave 1 unit in jungle camp, leave them
-- without clearing"). A visit starts when farm's Think is within 600 of its camp with neutrals there; every Think
-- notes the neutrals the bot would hit (FarmMode.NoteCamp). [SHy-FARM] camp-left prints once per visit when the bot
-- ends up beyond 1000 of the camp, or 3s after the farm mode ended without coming back, with neutrals still there:
-- n/hp/killSecs from the last Think at the camp, mode= the mode that took over, why= the camp switch or mode end that
-- dropped it (lane-target: a wave picked over the camp; walk: farm walked off without a drop), enemyNear= enemy
-- heroes within 1200 of the bot then, exit= farm's exit reason, finish= how the camp finish went (none: never started).
-- The finish (FarmRules.FinishFloor) floors farm's desire while the bot clears the last neutrals:
-- [SHy-FARM] camp-finish start / end why=cleared|timeout|enemy|hurt|fight|left|defend|hard|laning|lost|switch.
-- State per bot (each bot runs its own copy of this file): FarmMode.visit, FarmMode.finish.
function FarmMode.CampNeutralState(campLoc, creeps)
	local n, hp, maxHp = 0, 0, 0
	local strong = bot:GetLevel() >= 10 and bot:GetArmor() >= 6
	for _, creep in pairs(creeps or {}) do
		if
			IsNeutralCreep(creep)
			and Fu.CanBeAttacked(creep)
			and GetUnitToLocationDistance(creep, campLoc) <= 1100
			and (strong or not creep:IsAncientCreep())
		then
			n = n + 1
			hp = hp + creep:GetHealth()
			maxHp = maxHp + creep:GetMaxHealth()
		end
	end
	return n, hp, maxHp
end
function FarmMode.NoteCamp(campLoc, creeps)
	if campLoc == nil then
		return
	end
	local key = string.format("%.0f,%.0f", campLoc.x, campLoc.y)
	local v = FarmMode.visit
	local n, hp, maxHp = FarmMode.CampNeutralState(campLoc, creeps)
	if v == nil or v.key ~= key or v.left then
		if n == 0 or GetUnitToLocationDistance(bot, campLoc) > 600 then
			return
		end
		v = { key = key, loc = campLoc }
		FarmMode.visit = v
	end
	v.n, v.hp, v.maxHp, v.at = n, hp, maxHp, DotaTime()
	v.why, v.modeEndAt, v.nextMode, v.exit = nil, nil, nil, nil
end
-- #116: farm's Think found its camp empty (the cleared path). Counted as this bot's clear only when the bot's camp
-- visit for that camp saw neutrals there (FarmMode.NoteCamp opens a visit only within 600 with neutrals left), once.
function FarmMode.MadstoneClear(camp)
	local v = FarmMode.visit
	if camp == nil or v == nil or v.key ~= CampKey(camp) or v.madstone then
		return
	end
	v.madstone = true
	FarmMode.Madstone.OnClear(bot, camp.cattr ~= nil and camp.cattr.type or nil)
end
function FarmMode.NoteCampChange(fromKey, toKey, why)
	local v = FarmMode.visit
	if v ~= nil and not v.left and fromKey == v.key and toKey ~= fromKey then
		v.why = why
	end
end
function FarmMode.NoteModeEnd()
	local v = FarmMode.visit
	if v ~= nil and not v.left then
		v.modeEndAt = DotaTime()
		v.exit = bot._farmExitReason
		v.nextMode = nil
	end
end
-- True while the camp finish holds: no lane wave, push follow, closer camp, enemy-side drop or mode-not-suitable drop
-- takes the bot off its camp then.
function FarmMode.FinishHolds()
	local f = FarmMode.finish
	return f ~= nil and f.endedAt == nil
end
-- At a camp visit's camp (700) with neutrals left, noted by Think in the last 2s.
function FarmMode.AtCampWithNeutrals()
	local v = FarmMode.visit
	return v ~= nil
		and not v.left
		and (v.n or 0) > 0
		and DotaTime() - (v.at or -999) <= 2
		and GetUnitToLocationDistance(bot, v.loc) <= 700
end
-- Attack damage per second; armor and evasion ignored (an estimate, unverified against the neutrals' armor).
function FarmMode.BotDps()
	return bot:GetAttackDamage() / math.max(0.1, bot:GetSecondsPerAttack())
end
-- This bot's highest defend desire of the last second over the lanes (defend.lua NoteLaneRead), without the forecast's
-- pre-defend lifts (why "pre-defend", #388), and the highest of those lifts on its own.
function FarmMode.BestDefendRead()
	-- Required here, not at load (like farm_defend.lua): defend.lua is loaded by the defend modes.
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	local best, pre = 0, 0
	for _, lane in ipairs(lanes) do
		local desire, why = Defend.LaneRead(bot, lane, 1)
		if desire ~= nil then
			if why == "pre-defend" then
				pre = math.max(pre, desire)
			else
				best = math.max(best, desire)
			end
		end
	end
	return best, pre
end
function FarmMode.FinishEnd(why, now)
	local f = FarmMode.finish
	if f == nil or f.endedAt ~= nil then
		return
	end
	f.endedAt, f.why = now, why
	-- The desire hold (mode_hold.lua) would keep 95% of the floor for 2s more: not past the end, except a cleared camp.
	if why ~= "cleared" and bot._modeHold ~= nil then
		bot._modeHold.farm = nil
	end
	local v = f.visit
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s camp-finish end why=%s secs=%.1f camp=%s n=%d hp=%d mode=%s",
			now,
			ShortName(bot),
			why,
			now - f.startedAt,
			f.key,
			v ~= nil and v.n or -1,
			v ~= nil and v.hp or -1,
			ModeName(bot:GetActiveMode())
		)
	)
end
function FarmMode.CampLeftCheck(v, now)
	if v == nil or v.left then
		return
	end
	if v.modeEndAt ~= nil and v.nextMode == nil and bot:GetActiveMode() ~= BOT_MODE_FARM then
		v.nextMode = bot:GetActiveMode()
	end
	if (v.n or 0) <= 0 then
		v.left = true
		return
	end
	local dist = GetUnitToLocationDistance(bot, v.loc)
	local ended = v.modeEndAt ~= nil and now - v.modeEndAt >= 3 and bot:GetActiveMode() ~= BOT_MODE_FARM
	if dist <= 1000 and not ended then
		return
	end
	v.left = true
	if not bot:IsAlive() then
		return
	end
	local laneTarget = bot._farmLaneTarget
	local why = v.why
		or (v.modeEndAt ~= nil and "mode-end")
		or (laneTarget ~= nil and now - (laneTarget.at or -999) <= 3 and "lane-target")
		or "walk"
	local f = FarmMode.finish
	local finishWhy = (f ~= nil and f.visit == v) and (f.why or "on") or "none"
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s camp-left camp=%s n=%d hp=%d killSecs=%.1f mode=%s why=%s enemyNear=%d exit=%s dist=%d finish=%s",
			now,
			ShortName(bot),
			v.key,
			v.n,
			v.hp,
			v.hp / math.max(FarmMode.BotDps(), 1),
			ModeName(v.nextMode or bot:GetActiveMode()),
			tostring(why),
			#(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}),
			tostring(v.exit or bot._farmExitReason or "-"),
			math.floor(dist),
			finishWhy
		)
	)
end
-- Called with farm's desire on every GetDesire (the wrapper after GetDesire). Returns the desire, floored while the
-- camp finish holds.
function FarmMode.FinishStep(desire)
	local now = DotaTime()
	local v = FarmMode.visit
	FarmMode.CampLeftCheck(v, now)
	local f = FarmMode.finish
	local active = f ~= nil and f.endedAt == nil
	-- The visit's neutrals come from farm's Think, so the finish holds only while farm is the active mode. Think skips a
	-- cast, a channel or a stun (Fu.CanNotUseAction): up to 2s old while farm is still active.
	local maxAge = bot:GetActiveMode() == BOT_MODE_FARM and 2 or 0.5
	if v == nil or v.left or now - (v.at or -999) > maxAge then
		if active then
			FarmMode.FinishEnd((v ~= nil and (v.n or 0) <= 0) and "cleared" or "lost", now)
		end
		return desire
	end
	if active and f.visit ~= v then
		FarmMode.FinishEnd("switch", now)
		active = false
	end
	-- One finish per camp visit.
	if not active and f ~= nil and f.visit == v then
		return desire
	end
	-- Cheap reads first: no team or enemy reads for a camp too far or too slow to start.
	local dist = GetUnitToLocationDistance(bot, v.loc)
	local dps = FarmMode.BotDps()
	if
		not active
		and (
			(desire or 0) <= 0
			or dist > FarmRules.FINISH_START_DIST
			or not FarmRules.FinishQuick(v.n, v.hp, v.maxHp, v.hp / math.max(dps, 1))
		)
	then
		return desire
	end
	local defendDesire, preDefendDesire = FarmMode.BestDefendRead()
	local floor, why, killSecs = FarmRules.FinishFloor({
		n = v.n,
		hp = v.hp,
		maxHp = v.maxHp,
		dps = dps,
		botHp = Fu.GetHP(bot),
		enemies = #(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}),
		teamFight = Fu.IsInTeamFight(bot, 1200),
		dist = dist,
		elapsed = active and now - f.startedAt or nil,
		desire = desire,
		hardExit = FarmRules.FINISH_HARD_EXIT[bot._farmExitReason or ""] == true,
		laning = Fu.IsInLaningPhase(),
		defendDesire = defendDesire,
		preDefendDesire = preDefendDesire,
	})
	if floor == nil then
		if active then
			FarmMode.FinishEnd(why, now)
		end
		return desire
	end
	if not active then
		FarmMode.finish = { visit = v, key = v.key, startedAt = now }
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s camp-finish start camp=%s n=%d hp=%d killSecs=%.1f floor=%.2f desire=%.2f defend=%.2f preDefend=%.2f",
				now,
				ShortName(bot),
				v.key,
				v.n,
				v.hp,
				killSecs,
				floor,
				desire,
				defendDesire,
				preDefendDesire
			)
		)
	end
	return math.max(desire, floor)
end
function FarmMode.IsNearLaneFront(bot)
	local maxDistance = 1600
	for _, lane in pairs(lanes) do
		local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
		if GetUnitToLocationDistance(bot, laneFront) <= maxDistance then
			return true
		end
	end
	return false
end
function FarmMode.IsUnitAroundLocation(location, radius)
	for i, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) and i <= 3 then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local seenInfo = lastSeenInfo[1]
				if
					seenInfo ~= nil
					and Fu.GetDistance(location, seenInfo.location) <= radius
					and seenInfo.time_since_seen < 1.0
				then
					return true
				end
			end
		end
	end
	return false
end
function FarmMode.CouldBlade(bot, location)
	local quellingBlade = Fu.IsItemAvailable("item_quelling_blade")
	if quellingBlade == nil then
		quellingBlade = Fu.IsItemAvailable("item_bfury")
	end
	if quellingBlade ~= nil and quellingBlade:IsFullyCastable() then
		local trees = bot:GetNearbyTrees(380)
		local distance = GetUnitToLocationDistance(bot, location)
		local startLocation = Fu.Site.GetXUnitsTowardsLocation(bot, location, 32)
		local endLocation = Fu.Site.GetXUnitsTowardsLocation(bot, location, distance - 32)
		for _, tree in pairs(trees) do
			if tree ~= nil then
				local treeLocation = GetTreeLocation(tree)
				local lineInfo = PointToLineDistance(startLocation, endLocation, treeLocation)
				if
					lineInfo ~= nil
					and lineInfo.within
					and lineInfo.distance <= 96
					and Fu.GetLocationToLocationDistance(treeLocation, location) < distance
				then
					bot:Action_UseAbilityOnTree(quellingBlade, tree)
					return true
				end
			end
		end
	end
	return false
end
function FarmMode.CouldBlink(bot, location)
	local blinkRange = 1199
	local blinkAbility = Fu.IsItemAvailable("item_blink")
	if botName == "npc_dota_hero_antimage" then
		blinkAbility = bot:GetAbilityByName("antimage_blink")
		blinkRange = blinkAbility:GetSpecialValueInt("AbilityCastRange")
	end
	if botName == "npc_dota_hero_queenofpain" then
		blinkAbility = bot:GetAbilityByName("queenofpain_blink")
		blinkRange = Fu.GetProperCastRange(false, bot, blinkAbility:GetCastRange())
	end
	if blinkAbility ~= nil and blinkAbility:IsFullyCastable() and Fu.IsRunning(bot) then
		local distance = GetUnitToLocationDistance(bot, location)
		local blinkLocation = Fu.Site.GetXUnitsTowardsLocation(bot, location, blinkRange)
		if distance <= 600 then
			return false
		elseif distance < blinkRange + 1 then
			if botName == "npc_dota_hero_antimage" then
				bot:Action_ClearActions(true)
				if not Fu.IsPTReady(bot, ATTRIBUTE_INTELLECT) then
					Fu.SetQueueSwitchPtToINT(bot)
				end
				bot:ActionQueue_UseAbilityOnLocation(blinkAbility, location)
				return true
			end
			bot:Action_UseAbilityOnLocation(blinkAbility, location)
			return true
		elseif IsLocationPassable(blinkLocation) then
			if botName == "npc_dota_hero_antimage" then
				bot:Action_ClearActions(true)
				if not Fu.IsPTReady(bot, ATTRIBUTE_INTELLECT) then
					Fu.SetQueueSwitchPtToINT(bot)
				end
				bot:ActionQueue_UseAbilityOnLocation(blinkAbility, blinkLocation)
				return true
			end
			bot:Action_UseAbilityOnLocation(blinkAbility, blinkLocation)
			return true
		end
	end
	return false
end
function FarmMode.IsLocCanBeSeen(location)
	if GetUnitToLocationDistance(GetBot(), location) < 180 then
		return true
	end
	local rightOffset = location + Vector(5, 0)
	local upOffset = location + Vector(0, 10)
	local leftOffset = location + Vector(-15, 0)
	local downOffset = location + Vector(0, -20)
	return IsLocationVisible(downOffset)
		and IsLocationVisible(leftOffset)
		and IsLocationVisible(rightOffset)
		and IsLocationVisible(upOffset)
		and IsRadiusVisible(location, 10)
end
-- Hold the desire through short dips while this mode is active (bots/lib/systems/mode_hold.lua).
GetDesire = require(GetScriptDirectory() .. "/lib/systems/mode_hold").Wrap(GetDesire, "farm", BOT_MODE_FARM)
-- Group push (#12): push.lua marks a bot it wants in a group push (advantage window, or a joiner of a push with all
-- enemies alive) with bot._groupPushJoin = { at, desire, why }. Farm (0.6-0.77 in games 066/067) stays under that
-- push for the second the mark is fresh, so the bot walks to the lane instead of the next camp.
do
	local farmGetDesire = GetDesire
	GetDesire = function(...)
		local desire = farmGetDesire(...)
		local join = bot._groupPushJoin
		if type(desire) ~= "number" or join == nil or DotaTime() - (join.at or -999) > 1.0 then
			return desire
		end
		local under = math.max(0, (join.desire or 0) - 0.1)
		if desire <= under then
			return desire
		end
		if DotaTime() >= (bot._farmYieldPushLogAt or -999) then
			bot._farmYieldPushLogAt = DotaTime() + 8
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s yield-group-push farm=%.2f push=%.2f why=%s",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					desire,
					join.desire or 0,
					tostring(join.why)
				)
			)
		end
		return under
	end
end

-- Enemy jungle after a window-end walk (#12, maintainer decision 2026-12-30 D2; farm_jungle_rules.lua): for
-- FarmRules.WINDOW_END_OWN_HALF seconds after the walk, the camp pick (FarmMode.OwnHalfCamps, #87) takes our own camps
-- in our half only (games 131 / 132: a lone bot on the enemy side was ganked). With 3 or more enemies seen at their
-- base (FarmJungleRules.AtBase), it takes their camps too, those far from every enemy seen in the last 5 s and on the
-- bot's side of their jungle (FarmJungleRules.CampOpen). The camp list was already filtered by FilterCamps
-- (CampAllowedBySide: our wave as deep as the camp, and the danger map). Not while the window end can still start the
-- walk again (PushRules.WINDOW_END_WITHDRAW_SECONDS after it: a step into their half would walk the bot home again),
-- unless that walk already ended out of danger (#87 D1: it does not start again for that end).
-- Unseen: our half only, as before. Installed only where FarmMode.OwnHalfCamps exists (#87). Cost: at most 5
-- GetHeroLastSeenInfo reads per second per bot, only during a camp pick in that window. Lines (each decision change,
-- at most one per 3 s per bot; the pick once per camp per window):
-- [SHy-FARM] t= <hero> own-half-lift why=seen-base seen= camp= open= enemy= | own-half-keep why=unseen|fewer-alive|
-- walk-window|no-camp seen= camp=none open=0 enemy=, and own-half-lift-pick camp= dist= seen=
do
	local FarmJungleRules = require(GetScriptDirectory() .. "/lib/systems/farm_jungle_rules")
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- Their living heroes seen at their base and all those seen in the last few seconds (FarmJungleRules.AtBase), read
	-- at most once per second.
	function FarmMode.EnemiesSeenAtBase()
		local now = DotaTime()
		local cache = bot._seenAtBase
		if cache ~= nil and now - cache.at < 1 and now >= cache.at then
			return cache.spots, cache.fresh
		end
		local sightings = {}
		local enemyAncient = GetAncient(GetOpposingTeam())
		if enemyAncient ~= nil then
			for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
				if IsHeroAlive(playerId) then
					local info = GetHeroLastSeenInfo(playerId)
					local seen = info ~= nil and info[1] or nil
					if seen ~= nil and seen.location ~= nil then
						sightings[#sightings + 1] = {
							age = seen.time_since_seen,
							baseDist = GetUnitToLocationDistance(enemyAncient, seen.location),
							x = seen.location.x,
							y = seen.location.y,
						}
					end
				end
			end
		end
		local spots, fresh = FarmJungleRules.AtBase(sightings)
		bot._seenAtBase = { at = now, spots = spots, fresh = fresh }
		return spots, fresh
	end
	local function LogLift(state, why, seen, campKey, open, enemyCamps)
		local now = DotaTime()
		local window = bot._windowEndOwnHalfUntil
		local last = bot._ownHalfLiftLog
		local key = state .. ":" .. why
		if last ~= nil and (last.key == key and last.window == window or now < last.at + 3) then
			return
		end
		bot._ownHalfLiftLog = { key = key, window = window, at = now }
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s own-half-%s why=%s seen=%d camp=%s open=%d enemy=%d",
				now,
				ShortName(bot),
				state,
				why,
				seen,
				campKey,
				open,
				enemyCamps
			)
		)
	end
	-- Their camps from camps the pick may take after a window-end walk (nil: none, or not in that window).
	function FarmMode.EnemyJungleLift(camps)
		local now = DotaTime()
		if (bot._windowEndOwnHalfUntil or -1) <= now or (bot._farmWithdrawUntil or -1) > now then
			return nil
		end
		local enemyCamps = 0
		for _, camp in ipairs(camps or {}) do
			if Fu.Site.IsEnemyCamp(camp) then
				enemyCamps = enemyCamps + 1
			end
		end
		local spots, fresh = FarmMode.EnemiesSeenAtBase()
		local windowEnd = bot._windowEndWithdraw
		local lift, why = FarmJungleRules.Lift({
			atBase = #spots,
			fewerAlive = Fu.GetNumOfAliveHeroes(true) > Fu.GetNumOfAliveHeroes(false),
			walkCanReturn = windowEnd ~= nil
				and windowEnd.endAt ~= nil
				and now - windowEnd.endAt <= (PushRules.WINDOW_END_WITHDRAW_SECONDS or 0),
			-- The walk ended out of danger for this window end (#87 D1; nil where #87 is not in: as before).
			safeEnded = windowEnd ~= nil and windowEnd.endAt ~= nil and windowEnd.safeEnd == windowEnd.endAt,
		})
		if not lift then
			LogLift("keep", why, #spots, "none", 0, enemyCamps)
			return nil
		end
		local range = FarmRules.WINDOW_END_GOAL_RANGE or math.huge
		local open, best, bestDist = {}, nil, math.huge
		for _, camp in ipairs(camps or {}) do
			local loc = CampLoc(camp)
			if loc ~= nil and Fu.Site.IsEnemyCamp(camp) then
				local dist = GetUnitToLocationDistance(bot, loc)
				if dist <= range and FarmJungleRules.CampOpen(loc.x, loc.y, dist, fresh) then
					open[#open + 1] = camp
					if dist < bestDist then
						best, bestDist = camp, dist
					end
				end
			end
		end
		if best == nil then
			LogLift("keep", "no-camp", #spots, "none", 0, enemyCamps)
			return nil
		end
		LogLift("lift", why, #spots, CampKey(best), #open, enemyCamps)
		return open
	end
	local ownHalfCamps = FarmMode.OwnHalfCamps
	if ownHalfCamps ~= nil then
		FarmMode.OwnHalfCamps = function(camps)
			local own = ownHalfCamps(camps)
			for _, camp in ipairs(FarmMode.EnemyJungleLift(camps) or {}) do
				own[#own + 1] = camp
			end
			return own
		end
	end
	-- The camp the own-half pick took (#87 FarmMode.NoteOwnHalfPick): an enemy camp there came from the lift above, the
	-- line the in-game check reads (the lift line names the nearest open camp, the pick may still take one of ours).
	local noteOwnHalfPick = FarmMode.NoteOwnHalfPick
	if noteOwnHalfPick ~= nil then
		FarmMode.NoteOwnHalfPick = function(camp)
			local loc = CampLoc(camp)
			if loc ~= nil and Fu.Site.IsEnemyCamp(camp) then
				local key = CampKey(camp)
				local last = bot._ownHalfLiftPick
				local window = bot._windowEndOwnHalfUntil
				if last == nil or last.key ~= key or last.window ~= window then
					bot._ownHalfLiftPick = { key = key, window = window }
					local spots = FarmMode.EnemiesSeenAtBase()
					pcall(
						print,
						string.format(
							"[SHy-FARM] t=%.0f %s own-half-lift-pick camp=%s dist=%.0f seen=%d",
							DotaTime(),
							ShortName(bot),
							key,
							GetUnitToLocationDistance(bot, loc),
							#spots
						)
					)
				end
			end
			return noteOwnHalfPick(camp)
		end
	end
end
-- [SHy-ERROR] trap (farm). From ~11:20 every game an unwrapped entry point fails and the engine only
-- prints "Script Runtime Error: error in error handling" (its handler cannot run, typically a stack
-- overflow), then squelches it after 10 copies. Caught here and printed with its name, up to 3 times
-- per entry point per bot; the failing call still just stops, as before.
local OHA_TRAP_COUNT = {}
local function OHA_Trap(name, fn, fallback)
	if type(fn) ~= "function" then
		return fn
	end
	return function(...)
		local res = { pcall(fn, ...) }
		if res[1] then
			return unpack(res, 2)
		end
		local errorCount = (OHA_TRAP_COUNT[name] or 0) + 1
		OHA_TRAP_COUNT[name] = errorCount
		if errorCount <= 3 then
			local hero = "?"
			pcall(function()
				hero = GetBot():GetUnitName()
			end)
			pcall(print, string.format("[SHy-ERROR] t=%.1f %s %s: %s", DotaTime(), hero, name, tostring(res[2])))
		end
		return fallback
	end
end
GetDesire = OHA_Trap("FARM_GetDesire", GetDesire, 0)
Think = OHA_Trap("FARM_Run", Think, nil)
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("farm.GetDesire", GetDesire)
	Think = Perf.Wrap("farm.Think", Think)
end
-- Strength push (#12, bots/lib/systems/strength_push.lua): a bot raised by a strength push window keeps farm at or
-- under 0.70 for the second the mark is fresh, so it walks to the lane instead of the next camp (game 074 45:30-47:00:
-- four bots farmed camps with Dire's mid high ground open). Log [SHy-FARM] yield-strength-push.
do
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local farmGetDesire = GetDesire
	GetDesire = function(...)
		return StrengthPush.FarmCap(bot, farmGetDesire(...))
	end
end
