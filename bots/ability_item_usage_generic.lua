-- Casts abilities and uses items while the bot is already in some other mode.
local Usage = {}
local PerfParts = require(GetScriptDirectory() .. "/lib/systems/perf")
-- Perf.Part helpers for ItemUsageThink (#52).
local function PartStart()
	-- Ends the running lap (PerfParts.Lap below, #52 game 129: a third of the think was in no part).
	return PerfParts.Lap(nil)
end
local function PartEnd(name, startedAt)
	-- The lap that starts after each timed part; the next PerfParts.Lap in ItemUsageThink ends it.
	local after = name == "watchers" and "last-will" or name == "items" and "last-stand" or "dispel"
	PerfParts.PartSince(name, startedAt, after)
end
local bot = GetBot()
local botName = bot:GetUnitName()
if bot == nil or bot:IsInvulnerable() or not bot:IsHero() or not string.find(botName, "hero") or bot:IsIllusion() then
	return
end
if not bot.frameProcessTime then
	bot.frameProcessTime = 0.1
end
local team = GetTeam()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitOverlay = require(GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
-- Logs switched off once their feature works (the TP diag lines, game 029).
local function NoLog() end
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local AboutRules = require(GetScriptDirectory() .. "/lib/systems/about_rules")
local BotBuild = dofile(GetScriptDirectory() .. "/heroes/" .. string.gsub(botName, "npc_dota_", ""))
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local CurseLog = require(GetScriptDirectory() .. "/lib/systems/curse_log")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local MatchTrace = require(GetScriptDirectory() .. "/lib/systems/match_trace")
local TeamMemory = require(GetScriptDirectory() .. "/lib/systems/team_memory")
local RelocateRules = require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
local ChargeTracker = require(GetScriptDirectory() .. "/lib/systems/charge_tracker")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local GlyphRules = require(GetScriptDirectory() .. "/lib/systems/glyph_rules")
local SpecialUnits = require(GetScriptDirectory() .. "/lib/hero/special_units")
local ForeignItems = require(GetScriptDirectory() .. "/lib/systems/foreign_items")
local AeonHold = require(GetScriptDirectory() .. "/lib/systems/aeon_hold")
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
-- One table, not three chunk locals: this file's main chunk has to stay under Lua's 200-local limit.
local Ping = { lastHumanPingTime = -1, pingLoggerId = nil, pingLoggerAt = -999 }
-- Which bot logs the pings, re-read once a second (#52: five team members read on every item think of every bot).
local function LogHumanPing()
	local myId = bot:GetPlayerID()
	if DotaTime() >= Ping.pingLoggerAt or DotaTime() < Ping.pingLoggerAt - 1 then
		Ping.pingLoggerAt = DotaTime() + 1
		Ping.pingLoggerId = nil
		-- GetTeamMember takes a team slot (1-5), not a player ID (game 037 review).
		for slot = 1, #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(slot)
			if member ~= nil and member:IsBot() and not member:IsIllusion() and member:IsAlive() then
				local id = member:GetPlayerID()
				if Ping.pingLoggerId == nil or id < Ping.pingLoggerId then
					Ping.pingLoggerId = id
				end
			end
		end
	end
	if Ping.pingLoggerId ~= myId then
		return
	end
	local human, ping = Utils.GetHumanPing()
	if human == nil or ping == nil or ping.location == nil or ping.time == nil or ping.time == 0 then
		return
	end
	if ping.time == Ping.lastHumanPingTime or GameTime() - ping.time > 1.5 then
		Ping.lastHumanPingTime = ping.time
		return
	end
	Ping.lastHumanPingTime = ping.time
	local loc = ping.location
	print(string.format(
		"[SHy-PING] %.0f %.0f %.0f normal=%s t=%.1f from=%s",
		loc.x,
		loc.y,
		loc.z or 0,
		tostring(ping.normal_ping),
		DotaTime(),
		-- Whose ping (#222): Utils.GetHumanPing reads the newest among all the team's humans.
		(string.gsub(human:GetUnitName(), "npc_dota_hero_", ""))
	))
end
-- Does the heavy part of the item think wait this frame (#671)? `last` is the game time of its last run, nil before
-- the first. The game clock is not monotonic: it runs up to 0 while the heroes are picked and steps back to -90 when
-- the pre-game starts, so a stamp from the pick lies ahead of the clock until the horn. `now - last < interval` was
-- then true on every frame, also with interval 0 (no attack target), and no bot used an item or a hero spell through
-- the item think before the horn. A stamp ahead of the clock counts as no stamp. Returns waits, clockBack.
function Usage.HeavyThinkWaits(now, last, interval)
	if last == nil then
		return false, false
	end
	if last > now then
		return false, true
	end
	return now - last < interval, false
end
-- When already attacking a valid target and not in danger, skip heavy item/ability
-- rescans for ~3 engine frames * ThinkLess (DotaTime-based, not wall clock).
local function ShouldThrottleHeavyThink()
	local thinkLess = tonumber(CustomLoader.ThinkLess) or 1
	if thinkLess <= 0 then
		return false
	end
	local now = DotaTime()
	local tgt = bot:GetAttackTarget()
	local locked = tgt ~= nil
		and not tgt:IsNull()
		and tgt:IsAlive()
		and not tgt:IsInvulnerable()
		and GetUnitToUnitDistance(bot, tgt) <= 1600
	-- Calm frames (#543): a bot that is not in danger and sees no enemy hero within 1600 waits like a locked one, also
	-- with no attack target or with a creep hitting it (Usage.HeavyThinkCalm). The state is read on every tick, so
	-- the heavy part runs on the tick a hero comes near, a hero or tower hits, or the health drops below 45%.
	local danger = bot:GetHealth() / math.max(1, bot:GetMaxHealth()) < 0.45
		or bot:WasRecentlyDamagedByAnyHero(1.2)
		or bot:WasRecentlyDamagedByTower(1.2)
	local unlocked = not locked or bot:WasRecentlyDamagedByCreep(1.0)
	local calm = not danger and unlocked and Usage.HeavyThinkCalm(bot)
	bot._heavyThinkCalm = calm
	local urgent = danger or (unlocked and not calm)
	-- Urgent / no target: every tick. Locked & safe: every ~3 ticks * ThinkLess.
	local interval = urgent and 0 or (0.033 * 3 * math.max(1, thinkLess))
	local last = bot._ohaHeavyThinkAt
	local waits, clockBack = Usage.HeavyThinkWaits(now, last, interval)
	if waits then
		return true
	end
	if clockBack then
		-- Once per clock step: the stamp is set to `now` below (#671).
		print(
			string.format(
				"[SHy-THINK] t=%.0f %s heavy-think clock-back stamp=%.1f now=%.1f",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				last,
				now
			)
		)
	end
	bot._ohaHeavyThinkAt = now
	return false
end
local hasDispel, Dispel = pcall(require, GetScriptDirectory() .. "/lib/systems/dispel")
if not hasDispel then
	Dispel = nil
end
if GAMEMODE_TURBO == nil then
	GAMEMODE_TURBO = 23
end
if GAMEMODE_ARDM == nil then
	GAMEMODE_ARDM = 20
end
if BotBuild == nil then
	log("[ERROR] BotBuild is nil for %s - hero file failed to load. No items/abilities.", botName)
	return
end
local useDefaultItem = BotBuild["bDefaultItem"]
local abilityLevelUpList = BotBuild["sSkillList"]
local radiantFountain = Vector(-6619, -6336, 384)
local direFountain = Vector(6928, 6372, 392)
local pendingArdmReload = false
local lastPosition = nil
local kezSwappedAbility = {
	["kez_echo_slash"] = "kez_falcon_rush",
	["kez_falcon_rush"] = "kez_echo_slash",
	["kez_grappling_claw"] = "kez_talon_toss",
	["kez_talon_toss"] = "kez_grappling_claw",
	["kez_kazurai_katana"] = "kez_shodo_sai",
	["kez_shodo_sai"] = "kez_kazurai_katana",
	["kez_raptor_dance"] = "kez_ravens_veil",
	["kez_ravens_veil"] = "kez_raptor_dance",
}
local function ReloadBotBuild(reason)
	local heroFile = string.gsub(botName, "npc_dota_", "")
	log("[Reload] %s for %s, loading bots/heroes/%s", reason, botName, heroFile)
	local loaded, build = pcall(dofile, GetScriptDirectory() .. "/heroes/" .. heroFile)
	if loaded and build ~= nil then
		BotBuild = build
		useDefaultItem = BotBuild["bDefaultItem"]
		if build["sSkillList"] ~= nil and #build["sSkillList"] > 0 then
			local fullSkillList = build["sSkillList"]
			-- Drop what is already learned, by each ability's own level (#45). "Hero level minus unspent
			-- points" skipped entries the hero never learned once a level had passed without a point.
			local remainingSkills = Fu.Skill.GetRemainingSkillList(fullSkillList, function(name)
				local listed = bot:GetAbilityByName(name)
				return listed ~= nil and listed:GetLevel() or 0
			end)
			local pointsSpent = #fullSkillList - #remainingSkills
			if #remainingSkills > 0 then
				abilityLevelUpList = remainingSkills
			else
				abilityLevelUpList =
					Fu.Utils.CombineTablesUnique(Fu.Skill.GetTalentList(bot), Fu.Skill.GetAbilityList(bot))
			end
			log("[Reload] Skill list: %s entries remaining (spent %s points)", #abilityLevelUpList, pointsSpent)
		end
	else
		log("[Reload] dofile FAILED for %s: %s", heroFile, build)
	end
end
local function CheckArdmHeroSwap()
	local isStale, currentBot, currentName = Fu.IsStaleARDMHero(bot, botName)
	if isStale then
		log("[ARDM] Stale ability script: this=%s, current=%s", botName, currentName)
		return true
	end
	if currentName ~= botName then
		log("[ARDM] Hero swap detected: %s -> %s", botName, currentName)
		bot = currentBot
		botName = currentName
		pendingArdmReload = true
	elseif currentBot ~= bot then
		bot = currentBot
	end
	if pendingArdmReload and bot:IsAlive() then
		pendingArdmReload = false
		local heroFile = string.gsub(botName, "npc_dota_", "")
		log("[ARDM] Loading bots/heroes/%s.lua for %s", heroFile, botName)
		local loaded, build = pcall(dofile, GetScriptDirectory() .. "/heroes/" .. heroFile)
		if not loaded then
			log("[ARDM] dofile FAILED for %s: %s", heroFile, build)
		end
		if loaded and build ~= nil and build["sSkillList"] ~= nil and #build["sSkillList"] > 0 then
			BotBuild = build
			useDefaultItem = BotBuild["bDefaultItem"]
			abilityLevelUpList = BotBuild["sSkillList"]
			log(
				"[ARDM] Loaded bots/heroes for %s with %s skill entries, first: %s",
				botName,
				#abilityLevelUpList,
				abilityLevelUpList[1]
			)
		else
			local abilityList = Fu.Skill.GetAbilityList(bot)
			local talentList = Fu.Skill.GetTalentList(bot)
			log(
				"[ARDM] bots/heroes load failed or empty for %s, abilities: %s, talents: %s",
				botName,
				#abilityList,
				#talentList
			)
			if #abilityList > 0 then
				BotBuild = nil
				useDefaultItem = false
				abilityLevelUpList = Fu.Utils.CombineTablesUnique(talentList, abilityList)
				log("[ARDM] Using generic build for %s with %s entries", botName, #abilityLevelUpList)
			else
				log("[ARDM] Abilities not ready for %s, retrying next frame", botName)
				pendingArdmReload = true
			end
		end
	elseif pendingArdmReload and not bot:IsAlive() then
		log("[ARDM] Waiting for %s to respawn", botName)
	end
	return false
end
-- "I play position 1 (Safelane)": the position name from the `!pos` list (#210, maintainer 2026-11-23).
local function PlayPosLine(position)
	local PosRules = require(GetScriptDirectory() .. "/lib/systems/pos_command_rules")
	return Localization.Get("say_play_pos")
		.. tostring(position)
		.. " ("
		.. PosRules.Name(position, Localization.Get("pos_names"))
		.. ")"
end
local function LevelUpAbilities()
	if GetGameState() ~= GAME_STATE_PRE_GAME and GetGameState() ~= GAME_STATE_GAME_IN_PROGRESS then
		return
	end
	if Fu.CanNotUseAbility(bot) then
		return
	end
	local position = Fu.GetPosition(bot)
	-- The first "I will play position N" waits until the team's welcome has said the version line (maintainer,
	-- 2026-11-23: "print the bot version at the beginning of the game before ally bot state their position"), at most
	-- ChatRules.WELCOME_FIRST_WAIT seconds after the welcome's start. A swap while it waits still reloads the build.
	if
		lastPosition == nil
		and bot.announcedRole == nil
		and bot.isBear == nil
		and GetGameMode() ~= GAMEMODE_1V1MID
		and GetGameState() == GAME_STATE_PRE_GAME
	then
		-- Required here, not at the top: the require block is where most open PRs add lines.
		local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
		local now = DotaTime()
		bot._playPosWait = bot._playPosWait or { at = now, position = position }
		local versionSaid = (TeamMemory.Get(GetTeam(), "welcomeNext") or 1) > 1
		local waits, by = ChatRules.PositionLineWaits(versionSaid, bot._playPosWait.at, ChatRules.WELCOME_START, now)
		if waits then
			goto positionLineDone
		end
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s welcome-first waited=%.0f by=%s pos=%s",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				now - bot._playPosWait.at,
				by,
				tostring(position)
			)
		)
		if bot._playPosWait.position ~= position then
			-- The position changed while the line waited: the swap branch below reloads the build and says it.
			lastPosition = bot._playPosWait.position
		end
	end
	if lastPosition == nil then
		lastPosition = position
		if
			bot.isBear == nil
			and GetGameMode() ~= GAMEMODE_1V1MID
			and GetGameState() == GAME_STATE_PRE_GAME
			and bot.announcedRole ~= position
		then
			pcall(function()
				bot:ActionImmediate_Chat(PlayPosLine(position), false)
				bot.announcedRole = position
				if TeamMemory.Get(GetTeam(), "posSaidAt") == nil then
					TeamMemory.Set(GetTeam(), "posSaidAt", DotaTime())
				end
			end)
		end
	elseif position ~= lastPosition then
		print(
			string.format(
				"[SHy-ROLE] t=%.0f %s position-change pos=%s->%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(lastPosition),
				tostring(position)
			)
		)
		lastPosition = position
		ReloadBotBuild("Position swap to pos" .. position)
		bot.needPurchaseRebuild = true
		if bot.isBear == nil and bot.announcedRole ~= position then
			-- After a swap the line answers the player's command: not filtered as a repeat (game 088, #211).
			local ChatGuard = require(GetScriptDirectory() .. "/lib/systems/chat_guard")
			pcall(function()
				ChatGuard.SayDirect(bot, PlayPosLine(position), false)
				bot.announcedRole = position
			end)
		end
	end
	::positionLineDone::
	if bot:GetLevel() >= 30 and botName == "npc_dota_hero_bloodseeker" then
		return
	end
	if DotaTime() < 15 then
		bot.theRole = Fu.Role.GetCurrentSuitableRole(bot, botName)
	end
	local botLocation = bot:GetLocation()
	if
		bot:IsAlive()
		and DotaTime() > 90
		and bot:GetCurrentActionType() == BOT_ACTION_TYPE_MOVE_TO
		and not IsLocationPassable(botLocation)
	then
		if bot.stuckLoc == nil then
			bot.stuckLoc = botLocation
			bot.stuckTime = DotaTime()
		elseif bot.stuckLoc ~= botLocation then
			bot.stuckLoc = botLocation
			bot.stuckTime = DotaTime()
		end
	else
		bot.stuckTime = nil
		bot.stuckLoc = nil
	end
	local level = bot:GetLevel()
	-- What the script finds on its first look after a level-up, levels 14 to 26 (#45): points= is the unspent
	-- points, attr= the attribute bonus rank. points=0 with attr= one higher than on the line before means the
	-- game spent that level's point on the attribute bonus before the script ran.
	if level ~= bot.ohaLevelSeen then
		bot.ohaLevelSeen = level
		if level >= 14 and level <= 26 then
			local attributeBonus = bot:GetAbilityByName("special_bonus_attributes")
			print(
				string.format(
					"[SHy-SKILL] t=%.0f %s level-up level=%d points=%d attr=%d next=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					level,
					bot:GetAbilityPoints(),
					attributeBonus ~= nil and attributeBonus:GetLevel() or -1,
					tostring(abilityLevelUpList[1])
				)
			)
		end
	end
	if GetGameMode() == GAMEMODE_ARDM and bot:GetAbilityPoints() > 0 then
		if #abilityLevelUpList > 0 then
			log(
				"[ARDM] %s Lv%s has %s ability points, skill list has %s entries, next: %s",
				botName,
				level,
				bot:GetAbilityPoints(),
				#abilityLevelUpList,
				abilityLevelUpList[1]
			)
		else
			log(
				"[ARDM] %s Lv%s has %s ability points, skill list has %s entries",
				botName,
				level,
				bot:GetAbilityPoints(),
				#abilityLevelUpList
			)
		end
	end
	-- The ranks a hero has at hero level 7, 12 and 18, once its points are spent (#45): one line shows which
	-- ability was maxed first, the early value points and the ultimate's rank, so a game can check a build.
	local ranksLogged = bot.ohaRanksLogged
	if ranksLogged == nil then
		ranksLogged = {}
		bot.ohaRanksLogged = ranksLogged
	end
	for _, rankLevel in ipairs({ 7, 12, 18 }) do
		if not ranksLogged[rankLevel] and (level > rankLevel or level == rankLevel and bot:GetAbilityPoints() == 0) then
			ranksLogged[rankLevel] = true
			local ranks = {}
			for slot = 0, 10 do
				local slotAbility = bot:GetAbilityInSlot(slot)
				if
					slotAbility ~= nil
					and not slotAbility:IsNull()
					and not slotAbility:IsTalent()
					and not slotAbility:IsHidden()
					and slotAbility:GetMaxLevel() > 1
				then
					ranks[#ranks + 1] = slotAbility:GetName() .. "=" .. slotAbility:GetLevel()
				end
			end
			print(
				string.format(
					"[SHy-SKILL] t=%.0f %s ranks-%d level=%d points=%d %s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					rankLevel,
					level,
					bot:GetAbilityPoints(),
					table.concat(ranks, " ")
				)
			)
		end
	end
	-- Talents (#45): an order sent below is checked here on a later think. The entry leaves the list, and
	-- [SHy-TALENT] learned= prints, only once the talent really has its level. required= / canUpgrade= are
	-- what the engine answered when the order went out, points= the unspent points then, attr= the level of
	-- special_bonus_attributes; late= is how many hero levels after its tier's level a first pick came.
	local talentOrder = bot.ohaTalentOrder
	if talentOrder ~= nil then
		local orderedTalent = bot:GetAbilityByName(talentOrder.name)
		if orderedTalent == nil or orderedTalent:IsNull() then
			bot.ohaTalentOrder = nil
		elseif orderedTalent:GetLevel() >= 1 then
			bot.ohaTalentOrder = nil
			-- A talent ordered without a point (#488) is not the list's first entry.
			for index = 1, #abilityLevelUpList do
				if abilityLevelUpList[index] == talentOrder.name then
					table.remove(abilityLevelUpList, index)
					break
				end
			end
			print(
				string.format(
					"[SHy-TALENT] t=%.0f %s learned=%s level=%d%s required=%s canUpgrade=%s points=%d attr=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					talentOrder.name,
					talentOrder.level,
					talentOrder.firstPick and string.format(" late=%d", talentOrder.level - talentOrder.talentLevel)
						or "",
					tostring(talentOrder.required),
					tostring(talentOrder.canUpgrade),
					talentOrder.points,
					talentOrder.attributes
				)
			)
		elseif not talentOrder.rejected and DotaTime() > talentOrder.time + 3 then
			talentOrder.rejected = true
			if talentOrder.points == 0 then
				-- The game wants a point for a talent after all (#488): no more orders without one this game.
				bot.ohaFreeTalentRefused = true
			end
			print(
				string.format(
					"[SHy-TALENT] t=%.0f %s rejected talent=%s level=%d required=%s canUpgrade=%s points=%d attr=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					talentOrder.name,
					talentOrder.level,
					tostring(talentOrder.required),
					tostring(talentOrder.canUpgrade),
					talentOrder.points,
					talentOrder.attributes
				)
			)
		end
	end
	-- A due talent without a point (#488, Skill.GetDueTalentIndex): a tier's first talent whose level is reached,
	-- ordered once per hero level while the bot has no point (levels 15-17 and 19-22 give a bot none). The order
	-- is checked like any other above: learned= / rejected= with points=0. One refusal ends it for the game, and
	-- the old way (the talent with the next point: 23 / 24) still follows.
	if
		bot.ohaFreeTalentLevel ~= level
		and not bot.ohaFreeTalentRefused
		and level >= 10
		and level <= 25
		and #abilityLevelUpList >= 1
		and bot:GetAbilityPoints() == 0
		and (bot.ohaTalentOrder == nil or bot.ohaTalentOrder.rejected)
		and GetGameMode() ~= GAMEMODE_ARDM
		and botName ~= "npc_dota_hero_meepo"
		and not Fu.IsTryingtoUseAbility(bot)
	then
		bot.ohaFreeTalentLevel = level
		local talentList = nil
		local dueIndex, dueLevel = Fu.Skill.GetDueTalentIndex(abilityLevelUpList, level, function(name)
			local listed = name ~= nil and bot:GetAbilityByName(name) or nil
			if listed == nil or listed:IsNull() or not listed:IsTalent() or listed:GetLevel() >= 1 then
				return nil
			end
			talentList = talentList or Fu.Skill.GetTalentList(bot)
			return Fu.Skill.GetTalentHeroLevel(talentList, name, function(otherName)
				local otherTalent = bot:GetAbilityByName(otherName)
				return otherTalent ~= nil and otherTalent:GetLevel() >= 1
			end)
		end)
		if dueIndex ~= nil then
			local dueName = abilityLevelUpList[dueIndex]
			local dueTalent = bot:GetAbilityByName(dueName)
			local attributes = bot:GetAbilityByName("special_bonus_attributes")
			bot.ohaTalentOrder = {
				name = dueName,
				level = level,
				time = DotaTime(),
				talentLevel = dueLevel,
				firstPick = true,
				required = dueTalent:GetHeroLevelRequiredToUpgrade(),
				canUpgrade = dueTalent:CanAbilityBeUpgraded(),
				points = 0,
				attributes = attributes ~= nil and attributes:GetLevel() or -1,
			}
			bot:ActionImmediate_LevelAbility(dueName)
		end
	end
	if #abilityLevelUpList >= 1 and bot:GetAbilityPoints() > 0 then
		if Fu.IsTryingtoUseAbility(bot) then
			return
		end
		-- The game gives a bot no point at levels 15-17 and 19-22 (Skill.GetLatePriorityIndex): the one point
		-- at 18 goes to the ultimate, and from 23 an open talent goes before a basic rank. Not in ARDM.
		if level >= Fu.Skill.LATE_ULTIMATE_LEVEL and GetGameMode() ~= GAMEMODE_ARDM then
			local talentList = nil
			local lateIndex, lateReason = Fu.Skill.GetLatePriorityIndex(abilityLevelUpList, level, function(name)
				local listed = name ~= nil and bot:GetAbilityByName(name) or nil
				return listed ~= nil
					and not listed:IsNull()
					and listed:IsUltimate()
					and not listed:IsHidden()
					and listed:CanAbilityBeUpgraded()
					and listed:GetLevel() < listed:GetMaxLevel()
					and level >= listed:GetHeroLevelRequiredToUpgrade()
			end, function(name)
				local listed = name ~= nil and bot:GetAbilityByName(name) or nil
				if listed == nil or listed:IsNull() or not listed:IsTalent() or listed:GetLevel() >= 1 then
					return nil
				end
				talentList = talentList or Fu.Skill.GetTalentList(bot)
				return Fu.Skill.GetTalentHeroLevel(talentList, name, function(otherName)
					local otherTalent = bot:GetAbilityByName(otherName)
					return otherTalent ~= nil and otherTalent:GetLevel() >= 1
				end)
			end)
			if lateIndex > 1 then
				local promoted = table.remove(abilityLevelUpList, lateIndex)
				table.insert(abilityLevelUpList, 1, promoted)
				print(
					string.format(
						"[SHy-SKILL] t=%.0f %s promote entry=%s why=%s from=%d level=%d points=%d",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						promoted,
						lateReason,
						lateIndex,
						level,
						bot:GetAbilityPoints()
					)
				)
			end
		end
		local abilityName = abilityLevelUpList[1]
		if abilityName == nil then
			log("[WARN] Nil entry in sAbilityLevelUpList for %s, removing", botName)
			table.remove(abilityLevelUpList, 1)
			return
		end
		local ability = bot:GetAbilityByName(abilityName)
		if ability == nil and GetGameMode() == GAMEMODE_ARDM then
			local abilityList = Fu.Skill.GetAbilityList(bot)
			local talentList = Fu.Skill.GetTalentList(bot)
			if #abilityList >= 3 then
				log(
					"[ARDM] Ability '%s' not found on %s, rebuilding skill list (abilities: %s, talents: %s)",
					abilityName,
					botName,
					#abilityList,
					#talentList
				)
				abilityLevelUpList = Fu.Utils.CombineTablesUnique(talentList, abilityList)
				return
			else
				log("[ARDM] Abilities not ready for %s (%s), waiting", botName, #abilityList)
				return
			end
		end
		if ability ~= nil and ability:IsHidden() then
			local swappedName = kezSwappedAbility[abilityName]
			if swappedName then
				local swappedAbility = bot:GetAbilityByName(swappedName)
				if swappedAbility ~= nil and not swappedAbility:IsHidden() then
					ability = swappedAbility
					abilityName = swappedName
				end
			end
		end
		if abilityName == "phoenix_fire_spirits" then
			local launchFireSpirit = bot:GetAbilityByName("phoenix_launch_fire_spirit")
			if launchFireSpirit ~= nil and not launchFireSpirit:IsHidden() then
				return
			end
		end
		if abilityName == "alchemist_unstable_concoction" then
			local concoctionThrow = bot:GetAbilityByName("alchemist_unstable_concoction_throw")
			if concoctionThrow ~= nil and not concoctionThrow:IsHidden() then
				return
			end
		end
		if ability == nil then
			log("[WARN] Ability %s not found on %s, skipping", abilityName, botName)
			table.remove(abilityLevelUpList, 1)
			return
		end
		-- An entry that holds the list back for 20s (it needs a higher hero level, or the engine refuses it)
		-- used to show in debug runs only. Once per entry (#45); the list's length tells two entries of the
		-- same ability apart.
		local skillWait = bot.ohaSkillWait
		if skillWait == nil or skillWait.name ~= abilityName or skillWait.entriesLeft ~= #abilityLevelUpList then
			bot.ohaSkillWait = { name = abilityName, entriesLeft = #abilityLevelUpList, since = DotaTime() }
		elseif not skillWait.logged and DotaTime() > skillWait.since + 20 then
			skillWait.logged = true
			print(
				string.format(
					"[SHy-SKILL] t=%.0f %s waiting ability=%s level=%d points=%d rank=%d required=%s canUpgrade=%s hidden=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					abilityName,
					level,
					bot:GetAbilityPoints(),
					ability:GetLevel(),
					tostring(ability:GetHeroLevelRequiredToUpgrade()),
					tostring(ability:CanAbilityBeUpgraded()),
					tostring(ability:IsHidden())
				)
			)
		end
		-- Talents (#45). Game 050: every bot learned its level 15 talent at hero level 18 and the level 20 / 25
		-- ones at 25 / 26, though the list has them as the 15th, 18th and 19th point. The list waited on CanLearn
		-- below, whose hero-level check asks GetHeroLevelRequiredToUpgrade. For a talent the level now comes
		-- from its tier (Skill.GetTalentHeroLevel): one order per hero level, confirmed by the check above, with
		-- the engine's own answers in the log line. An order the engine refuses keeps the entry (as before).
		-- Not in ARDM, whose list is every talent first: that one keeps the old path.
		if ability:IsTalent() and abilityName ~= "special_bonus_attributes" and GetGameMode() ~= GAMEMODE_ARDM then
			local talentLevel = Fu.Skill.GetTalentHeroLevel(Fu.Skill.GetTalentList(bot), abilityName, function(name)
				local otherTalent = bot:GetAbilityByName(name)
				return otherTalent ~= nil and otherTalent:GetLevel() >= 1
			end)
			if talentLevel ~= nil then
				local lastOrder = bot.ohaTalentOrder
				if ability:GetLevel() >= 1 then
					table.remove(abilityLevelUpList, 1)
				elseif level < talentLevel then
					return
				elseif lastOrder == nil or lastOrder.name ~= abilityName or lastOrder.level ~= level then
					local attributes = bot:GetAbilityByName("special_bonus_attributes")
					bot.ohaTalentOrder = {
						name = abilityName,
						level = level,
						time = DotaTime(),
						talentLevel = talentLevel,
						-- late= is not printed for Meepo: his hand-made list (skill.lua) takes the first
						-- talent with the 11th point, behind a Divided We Stand rank.
						firstPick = talentLevel < 27 and botName ~= "npc_dota_hero_meepo",
						required = ability:GetHeroLevelRequiredToUpgrade(),
						canUpgrade = ability:CanAbilityBeUpgraded(),
						points = bot:GetAbilityPoints(),
						attributes = attributes ~= nil and attributes:GetLevel() or -1,
					}
					bot:ActionImmediate_LevelAbility(abilityName)
				elseif lastOrder.rejected and level > 25 then
					-- Refused at this level, and past 25 nothing later changes that: free the list.
					table.remove(abilityLevelUpList, 1)
				elseif
					lastOrder.canUpgrade == true
					and type(lastOrder.required) == "number"
					and level >= lastOrder.required
					and DotaTime() > lastOrder.time + 5
				then
					-- The engine said yes and the talent is still not learned: the order was dropped, send it
					-- again. (An order the engine said no to is sent once per hero level.)
					lastOrder.time = DotaTime()
					bot:ActionImmediate_LevelAbility(abilityName)
				end
				return
			end
		end
		-- The server rejects a train order for anything the hero cannot learn right now
		-- ("Ability is not owned by specified unit"). Only send one that will land.
		local function CanLearn(candidate)
			return candidate ~= nil
				and not candidate:IsNull()
				and not candidate:IsHidden()
				and candidate:GetName() ~= "generic_hidden"
				and not Utils.AbilityBehaviorHasFlag(candidate:GetBehavior(), DOTA_ABILITY_BEHAVIOR_NOT_LEARNABLE or 64)
				and candidate:CanAbilityBeUpgraded()
				and candidate:GetLevel() < candidate:GetMaxLevel()
				and level >= candidate:GetHeroLevelRequiredToUpgrade()
		end
		local function FallbackAbility()
			local best = nil
			for slot = 0, 25 do
				local candidate = bot:GetAbilityInSlot(slot)
				if CanLearn(candidate) then
					if candidate:IsUltimate() then
						return candidate
					end
					if
						not candidate:IsTalent()
						and (best == nil or best:IsTalent() or candidate:GetLevel() < best:GetLevel())
					then
						best = candidate
					elseif best == nil then
						best = candidate
					end
				end
			end
			return best
		end
		-- Every talent a bot learns (#107: the 7.42 first picks are checked from this line).
		local function LogTalent(learned)
			if learned ~= nil and learned:IsTalent() then
				pcall(
					print,
					string.format(
						"[SHy-TALENT] t=%.0f %s learned=%s level=%d",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						learned:GetName(),
						level
					)
				)
			end
		end
		if CanLearn(ability) then
			bot:ActionImmediate_LevelAbility(ability:GetName())
			LogTalent(ability)
			table.remove(abilityLevelUpList, 1)
		elseif
			abilityName == "generic_hidden"
			or ability:IsHidden() and level >= 25
			or Utils.AbilityBehaviorHasFlag(ability:GetBehavior(), DOTA_ABILITY_BEHAVIOR_NOT_LEARNABLE or 64)
			or ability:GetLevel() >= ability:GetMaxLevel()
		then
			-- This entry can never be learned. Spend the point on something that can.
			table.remove(abilityLevelUpList, 1)
			local fallback = FallbackAbility()
			log(
				"[WARN] %s cannot learn %s, using %s instead",
				botName,
				abilityName,
				fallback and fallback:GetName() or "nothing"
			)
			if fallback ~= nil then
				bot:ActionImmediate_LevelAbility(fallback:GetName())
				LogTalent(fallback)
			end
		elseif not ability:IsHidden() and level >= ability:GetHeroLevelRequiredToUpgrade() then
			table.remove(abilityLevelUpList, 1)
			local fallback = FallbackAbility()
			log(
				"[WARN] %s cannot upgrade %s now, using %s instead",
				botName,
				abilityName,
				fallback and fallback:GetName() or "nothing"
			)
			if fallback ~= nil then
				bot:ActionImmediate_LevelAbility(fallback:GetName())
				LogTalent(fallback)
			end
		else
			log("[WARN] Skipped to level up ability %s for %s for this time because it may fail.", abilityName, botName)
			if level > 25 then
				log("[WARN] Ignore ability %s for %s because it may always fail.", abilityName, botName)
				table.remove(abilityLevelUpList, 1)
			end
		end
	end
	if level > 25 and level < 30 and bot:GetAbilityPoints() >= 1 and #abilityLevelUpList <= 3 then
		abilityLevelUpList = Fu.Utils.CombineTablesUnique(Fu.Skill.GetTalentList(bot), Fu.Skill.GetAbilityList(bot))
	end
	if GetGameMode() == GAMEMODE_ARDM and #abilityLevelUpList == 0 and bot:GetAbilityPoints() > 0 then
		log(
			"[ARDM] Skill list exhausted for %s at Lv%s with %s points, rebuilding",
			botName,
			level,
			bot:GetAbilityPoints()
		)
		abilityLevelUpList = Fu.Utils.CombineTablesUnique(Fu.Skill.GetTalentList(bot), Fu.Skill.GetAbilityList(bot))
	end
end
function Usage.GetLaneByPosition(unit)
	if IsLanMode and IsLanMode() then
		local assignedLane = unit:GetAssignedLane()
		if assignedLane == LANE_TOP or assignedLane == LANE_MID or assignedLane == LANE_BOT then
			return assignedLane
		end
	end
	local position = Fu.GetPosition(unit)
	if GetTeam() == TEAM_RADIANT then
		if position == 1 then
			return LANE_BOT
		elseif position == 2 then
			return LANE_MID
		elseif position == 3 or position == 4 then
			return LANE_TOP
		elseif position == 5 then
			return LANE_BOT
		end
	else
		if position == 1 then
			return LANE_TOP
		elseif position == 2 then
			return LANE_MID
		elseif position == 3 or position == 4 then
			return LANE_BOT
		elseif position == 5 then
			return LANE_TOP
		end
	end
	return unit:GetAssignedLane() or LANE_MID
end
function Usage.GetNumEnemyNearby(unit)
	local count = 0
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local seen = lastSeenInfo[1]
				if
					seen ~= nil
					and GetUnitToLocationDistance(unit, seen.location) <= 3000
					and seen.time_since_seen < 1.0
				then
					count = count + 1
				end
			end
		end
	end
	return count
end
local deathTime = 0
function Usage.GetRemainingRespawnTime()
	if deathTime == 0 then
		return 0
	else
		return bot:GetRespawnTime() - (DotaTime() - deathTime)
	end
end
-- Kill and chat state for SetTalkMessage. One chunk local (the 200-local limit).
local Talk = {
	sayEndDeathThreshold = RandomInt(14, 20),
	chatReplyDelay = RandomInt(19, 56) / 10,
	killStreakEndedTime = -999,
	lastGold = 9999,
	lastKills = 999,
	saidFirstBloodAt = nil,
	begDeaths = nil,
	lastDeaths = 0,
	killStreak = 0,
	replyCount = 0,
	maxReplies = RandomInt(5, 9),
	chatCallbackInstalled = false,
}
local humanChatTime = nil
local humanChatString = nil
local replyToAllChat = false
-- Seconds between two heard-any lines of one sender.
local HEARD_ANY_GAP = 0.5
-- [SHy-CHAT] heard-any: every chat event from a human (maintainer, 2026-11-24: does an alt-clicked item, "Smoke of
-- Deceit is ready", reach the chat callback at all?), at most one line per HEARD_ANY_GAP per sender (an event with no
-- player_id prints from=?); and the chat event's key names once per distinct set of keys, in case an item alert has
-- another shape. Only in the local match log.
local function LogHeardAny(chatEvent)
	local keys = {}
	for key, value in pairs(chatEvent) do
		keys[#keys + 1] = tostring(key) .. ":" .. type(value)
	end
	table.sort(keys)
	local keySet = table.concat(keys, ",")
	Usage._chatKeySets = Usage._chatKeySets or {}
	if not Usage._chatKeySets[keySet] then
		Usage._chatKeySets[keySet] = true
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s chat-event keys=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				keySet
			)
		)
	end
	local senderId = chatEvent.player_id
	if senderId ~= nil and IsPlayerBot(senderId) then
		return
	end
	local throttleKey = senderId ~= nil and senderId or "?"
	Usage._heardAnyAt = Usage._heardAnyAt or {}
	local now = GameTime()
	if now < (Usage._heardAnyAt[throttleKey] or -999) + HEARD_ANY_GAP then
		return
	end
	Usage._heardAnyAt[throttleKey] = now
	local text = type(chatEvent.string) == "string" and chatEvent.string or tostring(chatEvent.string)
	local nameOk, senderHero = false, nil
	if senderId ~= nil then
		nameOk, senderHero = pcall(GetSelectedHeroName, senderId)
	end
	print(
		string.format(
			"[SHy-CHAT] t=%.0f %s heard-any from=%s team_only=%s len=%d text=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			nameOk
					and type(senderHero) == "string"
					and senderHero ~= ""
					and (string.gsub(senderHero, "npc_dota_hero_", ""))
				or (senderId ~= nil and tostring(senderId) or "?"),
			tostring(chatEvent.team_only),
			#text,
			(string.gsub(text, "%c+", " ")):sub(1, 60)
		)
	)
end
-- A chat line asked for inside the chat callback, said from this bot's next think instead: an ActionImmediate_Chat
-- from the callback itself says nothing (game 078: the old `!debug` switched the mode at t=700 but its "Verbose
-- debug ON" never reached the chat; now used by the `!chatty` reply). { text =, allChat =, what = the log word }, or nil.
local callbackChat = nil
function Usage.SetTalkMessage()
	local playerId = bot:GetPlayerID()
	local gold = bot:GetGold()
	local kills = GetHeroKills(playerId)
	local deaths = GetHeroDeaths(playerId)
	local turboGoldScale = GetGameMode() == GAMEMODE_TURBO and 2.0 or 1.0
	if callbackChat ~= nil then
		local line = callbackChat
		callbackChat = nil
		local said = pcall(function()
			bot:ActionImmediate_Chat(line.text, line.allChat)
		end) and "yes" or "error"
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s %s said=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				line.what,
				said
			)
		)
	end
	-- The chat callback carries every chat command (!push, !chatty, ...), so it does not depend on the reply count;
	-- only the small-talk replies below stop after Talk.maxReplies (#222). One per team (Fu.Role.chatListenerId): a later
	-- re-pick of the reply member (Role.GetReplyMemberID) must not install a second one.
	if playerId == Fu.Role.GetReplyMemberID() then
		if
			not Talk.chatCallbackInstalled
			and Fu.Role.chatListenerId == nil
			and GetGameState() == GAME_STATE_GAME_IN_PROGRESS
		then
			Talk.chatCallbackInstalled = true
			Fu.Role.chatListenerId = playerId
			InstallChatCallback(function(chatEvent)
				Usage.SetReplyHumanTime(chatEvent)
			end)
			print(
				string.format(
					"[SHy-CHAT] t=%.0f %s listener team=%s id=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					GetTeam() == TEAM_RADIANT and "radiant" or "dire",
					playerId
				)
			)
		end
		if
			Talk.replyCount <= Talk.maxReplies
			and humanChatString ~= nil
			and humanChatTime ~= nil
			and DotaTime() > humanChatTime + Talk.chatReplyDelay
		then
			local replyString = Fu.Chat.GetReplyString(humanChatString, replyToAllChat)
			if replyString ~= nil then
				if Talk.replyCount == Talk.maxReplies then
					replyString = Fu.Chat.GetStopReplyString()
				end
				bot:ActionImmediate_Chat(replyString, replyToAllChat)
				Talk.replyCount = Talk.replyCount + 1
				Talk.chatReplyDelay = RandomInt(6, 30) / 10
				if Talk.chatReplyDelay > 2.0 then
					Talk.chatReplyDelay = RandomInt(6, 30) / 10
				end
			end
			humanChatString = nil
			humanChatTime = nil
		end
	end
	-- One chat per player: every Meepo body (and Arc Warden's Tempest Double) runs this with its own kill count, and
	-- each rolled its own line (game 043: Meepo said "mostly vici" and "?" for one kill, #8).
	if
		Fu.Customize.Allow_Trash_Talk
		and not Fu.IsMeepoClone(bot)
		and not bot:HasModifier("modifier_arc_warden_tempest_double")
	then
		if
			DotaTime() < 600
			and bot:IsAlive()
			and kills > Talk.lastKills
			and Fu.GetNumOfTeamTotalKills(false) == 1
			and Fu.GetNumOfTeamTotalKills(true) == 0
			and RandomInt(1, 9) > 4
		then
			local chatLine = Localization.Get("got_first_blood")[RandomInt(1, #Localization.Get("got_first_blood"))]
			bot:ActionImmediate_Chat(chatLine, true)
			Talk.saidFirstBloodAt = kills
		end
		if
			bot:IsAlive()
			and bot:GetHealth() / bot:GetMaxHealth() < 0.15
			and bot:WasRecentlyDamagedByAnyHero(1.0)
			and #Fu.GetNearbyHeroes(bot, 700, true, BOT_MODE_NONE) >= 1
			and #Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE) <= 1
			and Talk.begDeaths ~= deaths
		then
			Talk.begDeaths = deaths
			local hpRatio = bot:GetHealth() / bot:GetMaxHealth()
			local enemyCount = #Fu.GetNearbyHeroes(bot, 700, true, BOT_MODE_NONE)
			local said = false
			local lines = Localization.Get("doomed_beg")
			if lines ~= nil and #lines > 0 and RandomInt(1, 3) == 1 then
				bot:ActionImmediate_Chat(lines[RandomInt(1, #lines)], true)
				said = true
			end
			print(
				string.format(
					"[SHy-CHAT] t=%.0f %s doomed-beg said=%s hp=%.2f enemies=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					said and "yes" or "no",
					hpRatio,
					enemyCount
				)
			)
		end
		-- One chat line per kill: first blood's bonus gold also passed the kill-gold check below, so the first blood got
		-- two lines (maintainer, 2026-11-23).
		if
			bot:IsAlive()
			and gold > Talk.lastGold + 300 * turboGoldScale
			and kills > Talk.lastKills
			and Talk.saidFirstBloodAt ~= kills
		then
			local chatLine = "?"
			if Fu.Customize.Trash_Talk_Level and Fu.Customize.Trash_Talk_Level >= 2 then
				-- A normal kill: one of our lines 3 times in 4, "?" once in 4 (#90; it was 2 in 9).
				if RandomInt(1, 4) > 1 then
					chatLine = Localization.Get("got_a_kill")[RandomInt(1, #Localization.Get("got_a_kill"))]
				end
				if gold > Talk.lastGold + 800 * turboGoldScale and RandomInt(1, 9) > 4 then
					chatLine = Localization.Get("got_big_kill")[RandomInt(1, #Localization.Get("got_big_kill"))]
				end
				if gold > Talk.lastGold + 1000 * turboGoldScale and RandomInt(1, 9) > 3 then
					chatLine = Localization.Get("got_big_kill_2")[RandomInt(1, #Localization.Get("got_big_kill_2"))]
				end
				if gold > Talk.lastGold + 1500 * turboGoldScale then
					chatLine = Localization.Get("got_big_kill_3")[RandomInt(1, #Localization.Get("got_big_kill_3"))]
				end
			end
			if RandomInt(1, 9) > 4 then
				bot:ActionImmediate_Chat(chatLine, true)
			end
		end
		if not bot:IsAlive() then
			if Talk.killStreak >= 8 and Talk.killStreakEndedTime == -999 then
				Talk.killStreakEndedTime = DotaTime()
				Talk.killStreak = 0
			end
			if Talk.killStreakEndedTime ~= -999 and Talk.killStreakEndedTime < DotaTime() - Talk.chatReplyDelay then
				bot:ActionImmediate_Chat(
					Localization.Get("kill_streak_ended")[RandomInt(1, #Localization.Get("kill_streak_ended"))],
					true
				)
				Talk.killStreakEndedTime = -999
				Talk.chatReplyDelay = RandomInt(36, 49) / 10
			end
		end
		if kills == 0 and deaths >= Talk.sayEndDeathThreshold and Fu.Role.NotSayJiDi() then
			bot:ActionImmediate_Chat(Localization.Get("say_end")[RandomInt(1, #Localization.Get("say_end"))], true)
			Fu.Role["sayJiDi"] = true
		end
	end
	if Talk.lastDeaths == deaths then
		if kills >= Talk.lastKills + 1 then
			Talk.killStreak = Talk.killStreak + 1
		end
	else
		Talk.killStreak = 0
	end
	Talk.lastKills = GetHeroKills(playerId)
	Talk.lastDeaths = GetHeroDeaths(playerId)
	Talk.lastGold = bot:GetGold()
end
-- `!pos` (#210): every bot of the team says its position in team chat, "Pos 1 Safelane" ... "Pos 5 Hard Support".
-- hero_selection.lua (draft and pre-game) and the reply member's chat callback (in game) put the request on the
-- shared Role table; each bot answers it from its own think, pos 1 first (bots/lib/systems/pos_command_rules.lua).
do
	local PosRules = require(GetScriptDirectory() .. "/lib/systems/pos_command_rules")
	function Usage.NotePosRequest(chatText, senderPlayerId)
		local posCommand = PosRules.Parse(chatText)
		if posCommand == nil then
			return false
		end
		if posCommand.kind == "list" and not IsPlayerBot(senderPlayerId) and Fu.Role.IsAllyMemberID(senderPlayerId) then
			Fu.Role.PosListRequest = { at = GameTime(), sender = senderPlayerId }
			print(
				string.format(
					'[SHy-ROLE] t=%.0f %s cmd="%s" result=list-request via=bot-chat',
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					chatText
				)
			)
		end
		return true
	end
	function Usage.AnswerPosRequest()
		local request = Fu.Role.PosListRequest
		if
			request == nil
			or bot.isBear ~= nil
			or bot:IsIllusion()
			or Fu.IsMeepoClone(bot)
			or bot:HasModifier("modifier_arc_warden_tempest_double")
		then
			return
		end
		local position = Fu.GetPosition(bot)
		local now = GameTime()
		local state = PosRules.AnswerState(request.at, bot.posRequestHandledAt, bot.posAnsweredAt, now, position)
		if state == "none" or state == "wait" then
			return
		end
		bot.posRequestHandledAt = request.at
		if state == "drop" then
			return
		end
		bot.posAnsweredAt = now
		local line = PosRules.Line(position, Localization.Get("pos_names"), Localization.Get("say_pos_prefix"))
		local said = pcall(function()
			bot:ActionImmediate_Chat(line, false)
		end)
		print(
			string.format(
				'[SHy-ROLE] t=%.0f %s pos-say pos=%s said=%s line="%s"',
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(position),
				said and "yes" or "no",
				line
			)
		)
	end
	-- A refused `!pos Y` / `!Xpos Y` (hero_selection.lua QueueSwapReply): the chosen bot says the reason in team chat,
	-- once. Any bot drops a reply nobody said within PosRules.ReplyMaxAge, so a lost reply still leaves a log line.
	local ChatGuard = require(GetScriptDirectory() .. "/lib/systems/chat_guard")
	function Usage.AnswerPosSwapReply()
		local reply = Fu.Role.PosSwapReply
		if
			reply == nil
			or bot.isBear ~= nil
			or bot:IsIllusion()
			or Fu.IsMeepoClone(bot)
			or bot:HasModifier("modifier_arc_warden_tempest_double")
		then
			return
		end
		local stale = GameTime() - reply.at > PosRules.ReplyMaxAge
		if not stale and bot:GetPlayerID() ~= reply.speaker then
			return
		end
		Fu.Role.PosSwapReply = nil
		local said = "stale"
		if not stale then
			-- A reply to a typed command skips the repeat guard (game 088: the same command typed twice must be answered
			-- twice), see ChatGuard.SayDirect.
			said = pcall(function()
				ChatGuard.SayDirect(bot, reply.line, false)
			end) and "yes" or "error"
		end
		print(
			string.format(
				'[SHy-ROLE] t=%.0f %s swap-reply result=%s said=%s line="%s"',
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(reply.result),
				said,
				reply.line
			)
		)
	end
end
-- The team's reply bot says the `!sp` result. Queued by Localization.TakeLanguageCommand, because a chat
-- callback cannot speak (game 078). One line, then the note is cleared, so the other bots stay quiet.
function Usage.SayLanguageReply()
	if bot.isBear ~= nil or bot:IsIllusion() or Fu.IsMeepoClone(bot) then
		return
	end
	local line = TeamMemory.Get(GetTeam(), "langReply")
	if type(line) ~= "string" or line == "" then
		return
	end
	if bot:GetPlayerID() ~= Fu.Role.GetReplyMemberID() then
		return
	end
	TeamMemory.Set(GetTeam(), "langReply", nil)
	local said = pcall(function()
		bot:ActionImmediate_Chat(line, TeamMemory.Get(GetTeam(), "langReplyAll") == true)
	end) and "yes" or "error"
	print(
		string.format(
			"[SHy-CHAT] t=%.0f %s lang said=%s locale=%s all=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			said,
			tostring(Localization.GetLocale()),
			tostring(TeamMemory.Get(GetTeam(), "langReplyAll") == true)
		)
	)
end
function Usage.SetReplyHumanTime(chatEvent)
	pcall(LogHeardAny, chatEvent)
	local chatText = chatEvent.string
	local senderPlayerId = chatEvent.player_id
	-- [SHy-CHAT] heard: one line per `!` command that reached the team's chat callback (game 077: `!push` and
	-- `!debug` were lost with no trace in the log), so a lost command shows by its missing line.
	local commandWord = type(chatText) == "string" and chatText:match("^%s*(![^%s]*)") or nil
	if commandWord ~= nil then
		local nameOk, senderHero = pcall(GetSelectedHeroName, senderPlayerId)
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s heard cmd=%s from=%s team_only=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				commandWord:lower(),
				nameOk
						and type(senderHero) == "string"
						and senderHero ~= ""
						and (string.gsub(senderHero, "npc_dota_hero_", ""))
					or tostring(senderPlayerId),
				tostring(chatEvent.team_only)
			)
		)
	end
	-- Human orders (#222): `!push top`, `!def mid`, `!rosh`, `!group`, `!stop` (bots/lib/systems/human_orders.lua).
	if require(GetScriptDirectory() .. "/lib/systems/human_orders").OnChat(chatEvent) then
		return
	end
	-- The other team's `!sp` confirmation (said in all chat): follow its language, silently.
	if
		Localization.FollowLanguageReply(
			chatText,
			IsPlayerBot(senderPlayerId) and GetTeamForPlayer(senderPlayerId) ~= GetTeam()
		)
	then
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s lang-follow locale=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(Localization.GetLocale())
			)
		)
		return
	end
	-- `!sp ru` and `!speak ru`. One bot confirms a set language in all chat (Usage.SayLanguageReply), so the
	-- other team's scripts follow it. A code this script has no lines for is refused in team chat, so a mistype
	-- is not silent. `!sp jp` is Japanese.
	if Localization.TakeLanguageCommand(chatText, GetTeam()) then
		return
	end
	-- Position commands (#210): `!pos` asks the bots for their positions; none of them gets a chat reply.
	if Usage.NotePosRequest(chatText, senderPlayerId) then
		return
	end
	local chatCommand = Fu.Utils.TrimString(chatText or ""):lower()
	-- `!debug` / `!verbose` are gone (maintainer, 2026-11-24: "i dont think we need !debug anymore, we have logger
	-- anyway"): the [SHy-*] lines always print. Typing one does nothing; it returns here so it never reaches the small
	-- talk below. Utils.DebugMode / IsDebug stay false, so the old log() calls stay silent.
	if chatCommand == "!debug" or chatCommand == "!verbose" then
		return
	end
	-- `!chatty` is the heroes' decision chat ("Pushing top!", "Taking lotus", ChatRules.SayDecision). Maintainer,
	-- 2026-11-24: "chatty is for hero chat when doing actions".
	if chatCommand == "!chatty" then
		if not IsPlayerBot(senderPlayerId) and (chatEvent.team_only or Fu.Role.IsAllyMemberID(senderPlayerId)) then
			Fu.Utils.GameStates = Fu.Utils.GameStates or {}
			Fu.Utils.GameStates.chattyChat = not Fu.Utils.GameStates.chattyChat
			local on = Fu.Utils.GameStates.chattyChat
			local reply = Localization.Get(on and "say_chatty_on" or "say_chatty_off")
			if type(reply) == "table" and #reply > 0 then
				reply = reply[RandomInt(1, #reply)]
			end
			-- Said from this bot's next think (callbackChat): [SHy-CHAT] chatty on|off said=.
			callbackChat = {
				text = type(reply) == "string" and reply or (on and "chatty ON." or "chatty OFF."),
				allChat = false,
				what = on and "chatty on" or "chatty off",
			}
		end
		return
	end
	-- `!about` (#215): the team's first bot answers it from its own think (Usage.AnswerAboutRequest); no chat reply.
	if AboutRules.IsCommand(chatText) then
		AboutRules.Note(
			Fu.Role,
			chatText,
			IsPlayerBot(senderPlayerId),
			chatEvent.team_only,
			Fu.Role.IsAllyMemberID(senderPlayerId),
			GameTime()
		)
		return
	end
	if chatText ~= "-都来守家" or Fu.Role.IsAllyMemberID(senderPlayerId) then
		Fu.Role.SetLastChatString(chatText)
	end
	-- Small talk only for an enemy human's all chat (ChatRules.SmallTalkReply; game 080: the bots answered the
	-- maintainer's team chat with trash talk). [SHy-CHAT] smalltalk-skip why=ally, once per 30s.
	local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
	local reply, skipWhy = ChatRules.SmallTalkReply(
		IsPlayerBot(senderPlayerId),
		chatEvent.team_only,
		Fu.Role.IsEnemyMemberID(senderPlayerId)
	)
	if reply then
		humanChatString = chatText
		humanChatTime = DotaTime()
		replyToAllChat = true
	elseif skipWhy == "ally" and DotaTime() >= (Usage._smallTalkSkipLogAt or -999) then
		Usage._smallTalkSkipLogAt = DotaTime() + ChatRules.SMALLTALK_SKIP_LOG_GAP
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s smalltalk-skip why=ally team_only=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(chatEvent.team_only)
			)
		)
	end
end
-- [SHy-BUYBACK]: every buyback with its reason, and while dead a skipped one with its reason (BuybackSkipLog; game 110:
-- four Dire heroes were dead as the fort fell and no buyback line said why). cost / cd: the buyback's gold cost and
-- cooldown; base: enemy heroes seen within 1600 of our Ancient.
-- Buyback helpers share one chunk local (the 200-local limit).
local Buyback = {
	LastStand = require(GetScriptDirectory() .. "/lib/systems/last_stand_rules"),
	KillWindowRules = require(GetScriptDirectory() .. "/lib/systems/kill_window_rules"),
}
-- While alive (once a second): the reincarnation delay a death now would have, nil when none is ready (#294).
-- Own hero only: the Aegis in the inventory, or Wraith King's Reincarnation learned and off cooldown.
function Buyback.NoteReincarnation()
	if DotaTime() < (Buyback.reincarnationReadAt or -99) + 1 then
		return
	end
	Buyback.reincarnationReadAt = DotaTime()
	local delay = nil
	if bot:FindItemSlot("item_aegis") >= 0 then
		delay = Buyback.KillWindowRules.AEGIS_REINCARNATE
	elseif bot:GetUnitName() == "npc_dota_hero_skeleton_king" then
		local reincarnation = bot:GetAbilityByName("skeleton_king_reincarnation")
		if reincarnation ~= nil and reincarnation:GetLevel() > 0 and reincarnation:GetCooldownTimeRemaining() <= 0 then
			delay = Buyback.KillWindowRules.WK_REINCARNATE
		end
	end
	Buyback.reincarnateDelay = delay
end
function Buyback.BuybackLog(what, why, ancientHp, remaining)
	local ancient = GetAncient(GetTeam())
	ancientHp = ancientHp or (ancient ~= nil and Fu.GetHP(ancient) or 1)
	pcall(
		print,
		string.format(
			"[SHy-BUYBACK] t=%.0f %s %s why=%s pos=%d anc=%.2f remaining=%.0f gold=%d cost=%d cd=%.0f base=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			what,
			why,
			Fu.GetPosition(bot),
			ancientHp,
			remaining,
			bot:GetGold(),
			bot:GetBuybackCost(),
			bot:GetBuybackCooldown(),
			ancient ~= nil and #Fu.GetEnemiesNearLoc(ancient:GetLocation(), 1600) or -1
		)
	)
end
function Buyback.BuybackNow(why, ancientHp, remaining)
	Fu.Role["lastbbtime"] = DotaTime()
	Buyback.BuybackLog("buyback", why, ancientHp, remaining)
	bot:ActionImmediate_Buyback()
end
-- Once per 20s while the reason stays the same; a changed reason after 5s.
function Buyback.BuybackSkipLog(why, ancientHp, remaining)
	local wait = why == bot._buybackSkipWhy and 20 or 5
	if DotaTime() < (bot._buybackSkipLogAt or -99) + wait then
		return
	end
	bot._buybackSkipLogAt = DotaTime()
	bot._buybackSkipWhy = why
	Buyback.BuybackLog("skip", why, ancientHp, remaining)
end
-- `!about` (#215): the team's first bot (GetTeamPlayers order) says the script name, the version (the welcome's
-- text: AboutRules.VersionOf, from bots/customize/version.lua) and where to send feedback, in the chat the command came from. Called from the buyback
-- think, which also runs while the hero is dead; bots/lib/systems/about_rules.lua has the rules.
function Usage.AnswerAboutRequest()
	if
		Fu.Role.AboutRequest == nil
		or bot.isBear ~= nil
		or bot:IsIllusion()
		or bot:HasModifier("modifier_arc_warden_tempest_double")
		or bot:GetPlayerID() ~= AboutRules.FirstBotId(GetTeamPlayers(GetTeam()), IsPlayerBot)
	then
		return
	end
	local result, request = AboutRules.Decide(Fu.Role, GameTime())
	if result == "none" then
		return
	end
	local versionOk, versionModule = pcall(require, GetScriptDirectory() .. "/customize/version")
	local version = AboutRules.VersionOf(versionOk and versionModule or nil)
	local said = "-"
	if result == "answer" then
		local line = AboutRules.Line(Localization.Get("say_about"), version)
		said = pcall(function()
			bot:ActionImmediate_Chat(line, request.allChat == true)
		end) and "yes" or "error"
	end
	print(
		string.format(
			"[SHy-CHAT] t=%.0f %s about team=%s result=%s chat=%s said=%s version=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			result,
			request.allChat and "all" or "team",
			said,
			(string.gsub(version, " ", "_"))
		)
	)
end
-- A human of the team pinging our fountain area PingStreak.COUNT times in a row (#215): the bot that reads the last
-- ping says PingStreak.Line() in team chat, at most once per PingStreak.COOLDOWN seconds per team. Called from
-- BuybackUsageThink before its 2s throttle (GetMostRecentPing keeps only the last ping), every 0.1s per bot; every
-- bot of the team feeds the same streak (bots/lib/systems/ping_streak.lua).
function Usage.WatchFountainPings()
	local now = GameTime()
	if
		now < (bot._fountainPingAt or -1)
		or bot.isBear ~= nil
		or bot:IsIllusion()
		or bot:HasModifier("modifier_arc_warden_tempest_double")
		or Fu.IsMeepoClone(bot)
	then
		return
	end
	bot._fountainPingAt = now + 0.1
	-- Required here, not at the top: the require block is where most open PRs add lines.
	local PingStreak = require(GetScriptDirectory() .. "/lib/systems/ping_streak")
	local team = GetTeam()
	local shared = PingStreak.Team(team)
	if shared.slots == nil or now >= shared.slotsAt or now < shared.slotsAt - 5 then
		-- The humans' team slots, re-read every 5s, from GetTeamMember itself (PingStreak.HumanSlots): the
		-- GetTeamPlayers order is not the GetTeamMember slot order on a Dire team with a human (games 086 and 087: the
		-- human was GetTeamMember(1) but second in GetTeamPlayers, so slot 2, Zeus, was read and no ping counted).
		local members = {}
		for slot = 1, #GetTeamPlayers(team) do
			local member = GetTeamMember(slot)
			if member ~= nil and not member:IsNull() then
				members[slot] = { bot = member:IsBot(), id = member:GetPlayerID() }
			end
		end
		local slotsKey
		shared.slots, slotsKey = PingStreak.HumanSlots(members)
		shared.slotsAt = now + 5
		-- [SHy-CHAT] fountain-watch (#222): which humans the team reads pings from, once per change per team.
		if slotsKey ~= shared.slotsKey then
			shared.slotsKey = slotsKey
			local playerIds = {}
			for _, playerId in ipairs(GetTeamPlayers(team)) do
				playerIds[#playerIds + 1] = tostring(playerId)
			end
			print(
				string.format(
					"[SHy-CHAT] t=%.0f %s fountain-watch team=%s humans=%s players=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					team == TEAM_RADIANT and "radiant" or "dire",
					slotsKey,
					table.concat(playerIds, ",")
				)
			)
		end
	end
	local fountain = Fu.GetTeamFountain()
	-- Our fountain building: `dota_fountain` in the allied building list (nearest the spawn point, within 3000),
	-- looked up every 5s until found, then kept for the team. Game 077: Fu.GetTeamFountain() is the spawn point, ~1040
	-- from the building, so 6 pings on the building itself counted nothing.
	if shared.building == nil and (now >= (shared.buildingLookAt or -999) or now < shared.buildingLookAt - 5) then
		shared.buildingLookAt = now + 5
		local bestDist = 3000
		for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
			if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == "dota_fountain" then
				local loc = unit:GetLocation()
				local dist = math.sqrt((loc.x - fountain.x) ^ 2 + (loc.y - fountain.y) ^ 2)
				if dist <= bestDist then
					shared.building, bestDist = loc, dist
				end
			end
		end
		if shared.building ~= nil then
			print(
				string.format(
					"[SHy-CHAT] t=%.0f %s fountain-building team=%s at=%.0f,%.0f from-spawn=%.0f",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					team == TEAM_RADIANT and "radiant" or "dire",
					shared.building.x,
					shared.building.y,
					bestDist
				)
			)
		end
	end
	local building = shared.building
	for _, human in ipairs(shared.slots) do
		local member = GetTeamMember(human.slot)
		local ping = member ~= nil and not member:IsNull() and member:GetMostRecentPing() or nil
		if ping ~= nil and ping.location ~= nil then
			local state = shared.humans[human.id]
			if state == nil then
				state = { count = 0 }
				shared.humans[human.id] = state
			end
			local seenBefore = state.seen
			local done = PingStreak.Step(
				state,
				ping.time,
				ping.location.x,
				ping.location.y,
				fountain.x,
				fountain.y,
				now,
				building and building.x,
				building and building.y
			)
			-- [SHy-CHAT] fountain-ping (game 078): one line per new ping that is near the fountain or ends a running count, so
			-- the next game shows how far a streak got. Each ping is read once per team (state.seen), so this prints at
			-- most once per ping.
			if state.seen ~= seenBefore and (state.near or (state.prevCount or 0) > 0) then
				print(
					string.format(
						"[SHy-CHAT] t=%.0f %s fountain-ping team=%s human=%d count=%d near=%s gap=%s old=%s at=%.0f,%.0f",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						team == TEAM_RADIANT and "radiant" or "dire",
						human.id,
						done and PingStreak.COUNT or (state.count or 0),
						tostring(state.near),
						state.gap ~= nil and string.format("%.1f", state.gap) or "-",
						tostring(state.old),
						ping.location.x,
						ping.location.y
					)
				)
			end
			if done then
				local said = "throttled"
				if PingStreak.Allow(shared, now) then
					said = pcall(function()
						bot:ActionImmediate_Chat(PingStreak.Line(), false)
					end) and "yes" or "error"
				end
				print(
					string.format(
						"[SHy-CHAT] t=%.0f %s egg team=%s human=%d said=%s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						team == TEAM_RADIANT and "radiant" or "dire",
						human.id,
						said
					)
				)
			end
		end
	end
end
local function ConsiderBuyback()
	if Fu.IsMeepoClone(bot) then
		return
	end
	Usage.SetTalkMessage()
	Usage.AnswerAboutRequest()
	if bot:HasModifier("modifier_arc_warden_tempest_double") or not Fu.Role.ShouldBuyBack() then
		return
	end
	if bot:IsAlive() and deathTime ~= 0 then
		deathTime = 0
	end
	if not bot:IsAlive() then
		if deathTime == 0 then
			deathTime = DotaTime()
		end
	end
	if bot:IsAlive() then
		Buyback.NoteReincarnation()
		return
	end
	if not bot:HasBuyback() then
		-- No gold for it or on cooldown: the line's gold / cost / cd say which.
		Buyback.BuybackSkipLog("no-buyback", nil, Usage.GetRemainingRespawnTime())
		return
	end
	-- Reincarnating (the Aegis, or Wraith King's ultimate): a buyback would buy nothing (#294).
	if Buyback.LastStand.Reincarnating(Buyback.reincarnateDelay, DotaTime() - deathTime) then
		return
	end
	local ancient = GetAncient(GetTeam())
	local respawnTime = bot:GetRespawnTime()
	local remainingRespawnTime = Usage.GetRemainingRespawnTime()
	local ancientHp = ancient ~= nil and Fu.GetHP(ancient) or 1
	-- The last stand (#294, maintainer 2026-12-23: "always buyback"): enemy heroes at our Ancient or its T4s, seen or
	-- last seen within 5s, and a buyback that saves more than a few seconds: any level, any position. The rules below
	-- keep a dead bot out at level 15 or lower, with fewer enemies at the base than our alive heroes, or as a support
	-- while the Ancient is above 80%.
	if
		ancient ~= nil
		and Buyback.LastStand.AncientBuyback(
			#Fu.GetLastSeenEnemiesNearLoc(ancient:GetLocation(), Buyback.LastStand.BUYBACK_RADIUS),
			remainingRespawnTime
		)
	then
		Buyback.BuybackNow("ancient-stand", ancientHp, remainingRespawnTime)
		-- The stand it buys back for (game 243 t=3884-3892): the retreat mode keeps the bot in it while the base siege
		-- lasts (mode_retreat_generic.lua Retreat.BuybackStandTick, LastStandRules.BuybackStand).
		bot._buybackStand = { at = DotaTime() }
		return
	end
	if bot:GetLevel() <= 15 then
		return
	end
	-- Game 037: this compared the Ancient's absolute HP with 0.8 and a table with 0, so it never fired.
	-- Fu.GetEnemiesAroundLoc returns a threat score, not a count.
	if ancient ~= nil and ancientHp < 0.8 then
		local enemiesNearAncient = Fu.GetEnemiesAroundLoc(ancient:GetLocation(), 1500)
		local alliesNearAncient = Fu.GetAlliesNearLoc(ancient:GetLocation(), 1500)
		if enemiesNearAncient > 1 and #alliesNearAncient == 0 and remainingRespawnTime > 20 then
			Buyback.BuybackNow("ancient-hp", ancientHp, remainingRespawnTime)
			return
		end
	end
	if respawnTime < 45 then
		Buyback.BuybackSkipLog("short-respawn", ancientHp, remainingRespawnTime)
		return
	end
	local wantWhy = nil
	if bot:GetLevel() > 24 and remainingRespawnTime > 80 and Fu.GetTeamFightLocation(bot) ~= nil then
		wantWhy = "teamfight"
	end
	if wantWhy == nil and remainingRespawnTime >= 40 and ancient ~= nil then
		local enemyCountNearAncient = Usage.GetNumEnemyNearby(ancient)
		local aliveAllyCount = Fu.GetNumOfAliveHeroes(false)
		if enemyCountNearAncient > 0 and enemyCountNearAncient >= aliveAllyCount then
			wantWhy = "enemies-at-base"
		end
	end
	if wantWhy == nil then
		-- No fight to join and no more enemies at our base than allies alive (base= on the line).
		Buyback.BuybackSkipLog("no-reason", ancientHp, remainingRespawnTime)
		return
	end
	-- Game 037: Lion (pos 5) bought back with five Dire on our high ground and died again 39s later. A
	-- support buys back only for an Ancient defense (the Ancient hurt with enemies at it) or into a
	-- fight we are winning (more allies than enemies at the team fight).
	if Fu.GetPosition(bot) >= 4 then
		local supportWhy = nil
		if ancient ~= nil and ancientHp < 0.8 and #Fu.GetEnemiesNearLoc(ancient:GetLocation(), 1600) > 0 then
			supportWhy = "ancient-defense"
		else
			local fightLocation = Fu.GetTeamFightLocation(bot)
			if
				fightLocation ~= nil
				and #Fu.GetAlliesNearLoc(fightLocation, 1600) > #Fu.GetEnemiesNearLoc(fightLocation, 1600)
			then
				supportWhy = "won-fight"
			end
		end
		if supportWhy == nil then
			Buyback.BuybackSkipLog("support-" .. wantWhy, ancientHp, remainingRespawnTime)
			return
		end
		wantWhy = wantWhy .. "+" .. supportWhy
	end
	Buyback.BuybackNow(wantWhy, ancientHp, remainingRespawnTime)
end
bot.SShopUser = false
-- Courier timing shares one chunk local (the 200-local limit).
local Courier =
	{ lastCourierActionTime = -90, courierState = -1, lastCourierReturnTime = -90, lastCourierBurstTime = -90 }
local function ManageCourier()
	if
		DotaTime() < -56
		or bot:HasModifier("modifier_arc_warden_tempest_double")
		or Courier.lastCourierReturnTime + 5.0 > DotaTime()
	then
		return
	end
	if bot.theCourier == nil then
		bot.theCourier = Usage.GetBotCourier(bot)
		return
	end
	local reportEnabled = 10 == 10
	local courier = bot.theCourier
	Courier.courierState = GetCourierState(courier)
	local courierHpRatio = courier:GetHealth() / courier:GetMaxHealth()
	local now = DotaTime()
	local isAlive = bot:IsAlive()
	local botLevel = bot:GetLevel()
	local deliverCooldown = 2.3
	local returnCooldown = 5.0
	if Courier.courierState == COURIER_STATE_DEAD then
		return
	end
	if Usage.IsCourierTargetedByUnit(courier) then
		if now > Courier.lastCourierReturnTime + returnCooldown then
			Courier.lastCourierReturnTime = now
			Fu.SetReportMotive(reportEnabled, "信使可能会被攻击")
			bot:ActionImmediate_Courier(courier, COURIER_ACTION_RETURN_STASH_ITEMS)
			local courierBurst = courier:GetAbilityByName("courier_burst")
			if courierBurst and courierBurst:IsFullyCastable() then
				bot:ActionImmediate_Courier(courier, COURIER_ACTION_BURST)
			end
			return
		end
	end
	if bot.SShopUser and (not isAlive or bot:GetActiveMode() == BOT_MODE_SECRET_SHOP or not bot.SecretShop) then
		bot.SShopUser = false
		Fu.SetReportMotive(reportEnabled, "让信使返回基地避免被卡住")
		bot:ActionImmediate_Courier(courier, COURIER_ACTION_RETURN_STASH_ITEMS)
		return
	end
	if
		(
			Courier.courierState == COURIER_STATE_RETURNING_TO_BASE
			or Courier.courierState == COURIER_STATE_AT_BASE
			or Courier.courierState == COURIER_STATE_IDLE
		) and now > Courier.lastCourierReturnTime + returnCooldown
	then
		if Courier.courierState == COURIER_STATE_AT_BASE and courierHpRatio < 0.8 then
			return
		end
		if Courier.courierState == COURIER_STATE_IDLE and courier:DistanceFromFountain() > 800 then
			Fu.SetReportMotive(reportEnabled, "让空闲的信使返回")
			bot:ActionImmediate_Courier(courier, COURIER_ACTION_RETURN_STASH_ITEMS)
			return
		end
		-- Before 0:20 stash items wait, except wards: supports buy them at -60s (after the
		-- human's 30s on fresh stock) wherever they are, and the courier brings them out.
		if
			isAlive
			and now < 20
			and (
				Courier.courierState == COURIER_STATE_AT_BASE
				or Courier.courierState == COURIER_STATE_IDLE and courier:DistanceFromFountain() < 800
			)
		then
			local wardInStash = false
			for slot = 9, 14 do
				local stashItem = bot:GetItemInSlot(slot)
				local stashItemName = stashItem ~= nil and stashItem:GetName() or ""
				if
					stashItemName == "item_ward_observer"
					or stashItemName == "item_ward_sentry"
					or stashItemName == "item_ward_dispenser"
				then
					wardInStash = true
					break
				end
			end
			if wardInStash then
				pcall(Usage.LogCourier, "take")
				bot:ActionImmediate_Courier(courier, COURIER_ACTION_TAKE_STASH_ITEMS)
				Courier.lastCourierActionTime = now
				return
			end
			if bot:GetCourierValue() > 0 and now > Courier.lastCourierActionTime + deliverCooldown then
				pcall(Usage.LogCourier, "deliver")
				bot:ActionImmediate_Courier(courier, COURIER_ACTION_TRANSFER_ITEMS)
				Courier.lastCourierActionTime = now
				return
			end
		end
		if
			isAlive
			and (not Usage.IsInvFull(bot) or now <= 5 * 60 or bot.currBuyingBasicItemList ~= nil and #bot.currBuyingBasicItemList == 0 and bot.currBuyingItemInPurchaseList ~= "item_travel_boots")
			and (
				Courier.courierState == COURIER_STATE_AT_BASE
				or Courier.courierState == COURIER_STATE_IDLE and courier:DistanceFromFountain() < 800
			)
		then
			local stashItemCount = Usage.GetNumStashItem(bot)
			if stashItemCount > 0 and now >= 20 then
				if
					bot.currBuyingBasicItemList ~= nil and #bot.currBuyingBasicItemList == 0
					or bot.currBuyingBasicItem ~= nil
						and (IsItemPurchasedFromSecretShop(bot.currBuyingBasicItem) or Usage.GetNumStashItem(bot) == 6 or bot:GetGold() + 80 < GetItemCost(
							bot.currBuyingBasicItem
						))
				then
					Fu.SetReportMotive(reportEnabled, "信使取出物品并开始运输")
					pcall(Usage.LogCourier, "take")
					bot:ActionImmediate_Courier(courier, COURIER_ACTION_TAKE_STASH_ITEMS)
					Courier.lastCourierActionTime = now
					if now > Courier.lastCourierBurstTime + returnCooldown then
						Courier.lastCourierBurstTime = now
						local courierBurst = courier:GetAbilityByName("courier_burst")
						if courierBurst and courierBurst:IsFullyCastable() then
							Fu.SetReportMotive(reportEnabled, "信使加速配送")
							bot:ActionImmediate_Courier(courier, COURIER_ACTION_BURST)
						end
					end
				end
			end
		end
		if
			isAlive
			and bot.SecretShop
			and courier:DistanceFromFountain() < 7000
			and Fu.Item.GetEmptyInventoryAmount(courier) >= 2
			and not Usage.IsEnemyHeroAroundSecretShop()
			and now > Courier.lastCourierActionTime + deliverCooldown
		then
			Fu.SetReportMotive(reportEnabled, "信使前往神秘商店购物")
			bot:ActionImmediate_Courier(courier, COURIER_ACTION_SECRET_SHOP)
			bot.SShopUser = true
			Courier.lastCourierActionTime = now
			return
		end
		if
			isAlive
			and now >= 20
			and bot:GetCourierValue() > 0
			and bot:GetStashValue() < 100
			and (not Usage.IsInvFull(bot) or Usage.GetNumStashItem(bot) == 0 and bot.currBuyingBasicItemList ~= nil and #bot.currBuyingBasicItemList == 0)
			and (courier:DistanceFromFountain() < 4000 + botLevel * 200 or GetUnitToUnitDistance(bot, courier) < 1800)
			and now > Courier.lastCourierActionTime + deliverCooldown
		then
			Fu.SetReportMotive(reportEnabled, "信使运输背包中的东西")
			pcall(Usage.LogCourier, "deliver")
			bot:ActionImmediate_Courier(courier, COURIER_ACTION_TRANSFER_ITEMS)
			Courier.lastCourierActionTime = now
			return
		end
	end
end
function Usage.GetBotCourier(hero)
	local playerId = hero:GetPlayerID()
	for playerIndex = 0, 4 do
		local courier = GetCourier(playerIndex)
		if courier:GetPlayerID() == playerId then
			return courier
		end
	end
end
function Usage.GetNumStashItem(hero)
	local stashItemCount = 0
	for slot = 9, 14 do
		if hero:GetItemInSlot(slot) ~= nil then
			stashItemCount = stashItemCount + 1
		end
	end
	return stashItemCount
end
function Usage.IsThereRecipeInStash(hero)
	local recipeCount = 0
	for slot = 9, 14 do
		local item = hero:GetItemInSlot(slot)
		if item ~= nil then
			if string.find(item:GetName(), "item_recipe_") then
				recipeCount = recipeCount + 1
			end
		end
	end
	return recipeCount > 0
end
function Usage.IsCourierTargetedByUnit(courier)
	if GetGameMode() == GAMEMODE_TURBO then
		return false
	end
	local botLevel = bot:GetLevel()
	if Fu.GetHP(courier) < 0.9 then
		return true
	end
	if courier:DistanceFromFountain() < 900 then
		return false
	end
	for towerIndex = 0, 10 do
		local tower = GetTower(GetOpposingTeam(), towerIndex)
		if tower ~= nil and tower:CanBeSeen() then
			local towerTarget = tower:GetAttackTarget()
			if towerTarget == courier then
				return true
			end
			if towerTarget == nil and GetUnitToUnitDistance(courier, tower) < 999 then
				return true
			end
		end
	end
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and GetUnitToLocationDistance(courier, lastSeen.location) <= 800
					and lastSeen.time_since_seen < 1.8
				then
					return true
				end
			end
		end
	end
	local enemyHeroList = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	for _, enemy in pairs(enemyHeroList) do
		if GetUnitToUnitDistance(enemy, courier) <= 700 + botLevel * 15 then
			local alliesNearEnemy = Fu.GetAlliesNearLoc(enemy:GetLocation(), 600)
			if #alliesNearEnemy == 0 or enemy:GetAttackTarget() == courier then
				return true
			end
		end
		if
			enemy:GetUnitName() == "npc_dota_hero_sniper"
			and GetUnitToUnitDistance(enemy, courier) <= 1100 + botLevel * 30
		then
			return true
		end
		if GetUnitToUnitDistance(enemy, courier) <= enemy:GetAttackRange() + 88 then
			return true
		end
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		if enemy ~= nil and Fu.IsValidHero(enemy) and GetUnitToUnitDistance(enemy, courier) <= 700 + botLevel * 15 then
			local alliesNearEnemy = Fu.GetAlliesNearLoc(enemy:GetLocation(), 800)
			if #alliesNearEnemy == 0 or enemy:GetAttackTarget() == courier then
				return true
			end
		end
		if
			enemy ~= nil
			and Fu.IsValidHero(enemy)
			and GetUnitToUnitDistance(enemy, courier) <= enemy:GetAttackRange() + 100
		then
			return true
		end
	end
	local enemyCreeps = GetUnitList(UNIT_LIST_ENEMY_CREEPS)
	local alliesNearCourier = Fu.GetAlliesNearLoc(courier:GetLocation(), 1500)
	local allyCount = #alliesNearCourier
	for _, creep in pairs(enemyCreeps) do
		if
			GetUnitToUnitDistance(courier, creep) <= 800
			and (creep:GetAttackTarget() == courier or botLevel > 10)
			and (allyCount == 0 or creep:GetAttackTarget() == courier)
		then
			return true
		end
	end
	return false
end
function Usage.IsInvFull(hero)
	for slot = 0, 8 do
		if hero:GetItemInSlot(slot) == nil then
			return false
		end
	end
	return true
end
function Usage.IsEnemyHeroAroundSecretShop()
	local secretShop = GetShopLocation(team, SHOP_SECRET)
	local secretShop2 = GetShopLocation(team, SHOP_SECRET2)
	local teamSecretShop = team == TEAM_DIRE and secretShop2 or secretShop
	local secretShopApproach = (teamSecretShop + GetAncient(team):GetLocation()) * 0.5
	if Fu.IsEnemyHeroAroundLocation(secretShopApproach, 2000) then
		return true
	end
	return false
end
-- HP each charge of a healing item restores (game files: tango 7/s x 16s, shared tango 3.5/s x 16s, salve 30/s x 13s, faerie fire 85,
-- stick/wand 15 per charge, healing lotus 125 / great 400 / greater 900). Used by the heal-trip TP (#12).
local bagHealPerCharge = {
	item_tango = 112,
	item_tango_single = 56,
	item_flask = 390,
	item_faerie_fire = 85,
	item_magic_stick = 15,
	item_magic_wand = 15,
	item_famango = 125,
	item_great_famango = 400,
	item_greater_famango = 900,
}
-- Is something that is not a hero still hurting this bot? Roshan, a tower, creeps, or any HP lost over the last
-- ~2s (damage over time). Used to hold a TP channel that would be cut or end in a death.
function Usage.StillTakingDamage()
	local now = DotaTime()
	local hp = bot:GetHealth()
	local sample = bot._tpHpSample
	if sample == nil or now - sample.at > 2 then
		bot._tpHpSample = { hp = hp, at = now, prev = sample ~= nil and sample.hp or hp }
		sample = bot._tpHpSample
	end
	if bot:WasRecentlyDamagedByCreep(3.0) or bot:WasRecentlyDamagedByTower(3.0) then
		return true
	end
	for _, creep in pairs(bot:GetNearbyNeutralCreeps(900) or {}) do
		if creep ~= nil and not creep:IsNull() and creep:GetAttackTarget() == bot then
			return true
		end
	end
	-- Lower than either of the last two samples (2-4s back): still falling.
	return hp < math.max(sample.hp, sample.prev) - 25
end
-- No heal-trip TP while a wipe or dead3 window runs with an ally near and no enemy hero near (#12, game 102 t=1805:
-- `heal-trip hp=0.29 foes=0` took Death Prophet from their T4s to our fountain in a wipe window, PushRules.HealTripHold).
-- In a wipe window the bot's push floor drops to PushRules.HEAL_TRIP_HELD_HP for 15s (Push.HealTripHeldFloor), so it
-- stays at the push out of the T4's reach instead of the retreat walking it home. Returns true when the trip is held.
-- Game 104 fix 3: in a wipe, dead3 or base window the allies counted are also those within 3000 of the bot or 2500 of
-- the window's target / lane front (group=), a held bot's push floor is PushRules.HealTripHeldHp in any window, and a
-- trip for mana only (lowHp false) is held while hp is 0.5 or more (why=mana).
-- Line (once per 10s per bot): [SHy-TP] heal-trip-hold why= left= allies= group= dead= hp= floor=.
function Usage.HealTripHeld(unit, enemiesNear, hpRatio, lowHp)
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local why, left, dead, baseTarget, groupLoc = Push.AdvantageWindow(GetTeam())
	local allies = 0
	for _, ally in pairs(Fu.GetNearbyHeroes(unit, 1600, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= unit and not ally:IsIllusion() then
			allies = allies + 1
		end
	end
	local group = nil
	if why ~= nil then
		group = 0
		for slot = 1, 5 do
			local member = GetTeamMember(slot)
			if
				member ~= nil
				and member ~= unit
				and not member:IsNull()
				and member:IsAlive()
				and not member:IsIllusion()
				and (
					GetUnitToUnitDistance(member, unit) <= 3000
					or groupLoc ~= nil and GetUnitToLocationDistance(member, groupLoc) <= 2500
				)
			then
				group = group + 1
			end
		end
	end
	local hold, holdWhy = PushRules.HealTripHold({
		why = why,
		left = left,
		enemiesNear = enemiesNear,
		alliesNear = allies,
		groupNear = group,
		dead = dead,
		baseTarget = baseTarget,
		aegisHolder = why ~= nil and Fu.IsHaveAegis(unit),
		lowHp = lowHp,
		hp = hpRatio,
		-- Game 107 fix A.3: an Aegis window ends on the Aegis, not on one respawn; a held retreat TP holds the trip.
		aegisLeft = why ~= nil and string.find(why, "aegis", 1, true) ~= nil and Push.AegisLeft() or nil,
		retreatTpHeld = DotaTime() < (unit._retreatTpHeldUntil or -999),
	})
	local now = DotaTime()
	-- A held trip that goes now says why (game 103 t=1927: the hold ended on the window's why, not its dead count).
	-- Game 104 30:43: Earth Spirit's trip went in a T4 window with no line; a trip in a window now says why too
	-- (was=go: it was not held before; once per 10s per bot).
	-- Line (on the change): [SHy-TP] heal-trip-release why= window= dead= left= hp= group= was=held|go.
	-- A window-short release prints too (game 107 fix A.3: Death Prophet's 25:45 trip went with no line).
	if not hold then
		local inWindow = why ~= nil
			and (holdWhy == "window-short" or string.find(tostring(holdWhy), "window-", 1, true) ~= 1)
		if unit._healTripHolding or inWindow and now >= (unit._healTripGoLogAt or -999) then
			unit._healTripGoLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s heal-trip-release why=%s window=%s dead=%s left=%s hp=%.2f group=%s was=%s",
					now,
					(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
					tostring(holdWhy),
					tostring(why),
					tostring(dead or "-"),
					left ~= nil and string.format("%.0f", left) or "-",
					hpRatio,
					tostring(group or "-"),
					unit._healTripHolding and "held" or "go"
				)
			)
			unit._healTripHolding = nil
		end
		return false
	end
	unit._healTripHolding = true
	local wipe = holdWhy == "wipe"
	if wipe or holdWhy == "dead3" or holdWhy == "base" then
		unit._healTripHeldUntil = now + 15
	end
	if now >= (unit._healTripHoldLogAt or -999) then
		unit._healTripHoldLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s heal-trip-hold why=%s left=%s allies=%d group=%s dead=%s hp=%.2f floor=%s",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				holdWhy,
				left ~= nil and string.format("%.0f", left) or "-",
				allies,
				tostring(group or "-"),
				tostring(dead or "-"),
				hpRatio,
				(wipe or holdWhy == "dead3" or holdWhy == "base")
						and string.format("%.2f", PushRules.HealTripHeldHp(wipe))
					or "-"
			)
		)
	end
	return true
end
-- The Aegis holder stays in the advantage window (#12, game 103 35:19: Death Prophet took `tpscroll why=撤退:3` home
-- at 0.16 HP with the Aegis in a dead3+aegis window; the Aegis expired unused at about 39:09, 3s before the second T4
-- fell). A death with the Aegis respawns the bot where it fell, so its retreat TPs home are skipped while the window
-- runs. Called last in the retreat TP's condition, so it logs only a TP it stops.
-- Line (once per 10s per bot): [SHy-PUSH] aegis-stay why=retreat-tp (Push.LogAegisStay).
function Usage.AegisStay(unit)
	if not Fu.IsHaveAegis(unit) then
		return false
	end
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	if not Push.AdvantageActive(GetTeam()) then
		return false
	end
	Push.LogAegisStay(unit, "retreat-tp")
	return true
end
-- The low-HP retreat TP (`撤退:3`) waits in a wipe, dead3, T4 or Ancient window while no enemy hero is within 1600
-- (#12, game 105 fix A.4, t=1933: Death Prophet `tpscroll why=撤退:3 hp=0.20 foes=0 allies=0` out of the dead3 window
-- on their last T4; PushRules.RetreatTpHold). Under PushRules.RETREAT_TP_HOLD_HP, or with an enemy hero within 1600,
-- the TP goes. A held bot gets bot._retreatTpHeldUntil (3s, renewed while held): its push floor is that HP
-- (Push.HealTripHeldFloor) and the push holds it out of the towers' reach without hitting (Push.RetreatTpHeldThink).
-- Called last in the TP's condition, so it logs only a TP it stops.
-- Line (once per 10s per bot): [SHy-TP] retreat-tp-hold why=window kind= dead= hp= foes=.
function Usage.RetreatTpHeld(unit, enemiesNear, hpRatio)
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local why, _, dead, baseTarget = Push.AdvantageWindow(GetTeam())
	local hold, kind = PushRules.RetreatTpHold({
		why = why,
		dead = dead,
		baseTarget = baseTarget,
		enemiesNear = enemiesNear,
		hp = hpRatio,
	})
	if not hold then
		return false
	end
	local now = DotaTime()
	unit._retreatTpHeldUntil = now + 3
	if now >= (unit._retreatTpHoldLogAt or -999) then
		unit._retreatTpHoldLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s retreat-tp-hold why=window kind=%s window=%s dead=%s hp=%.2f foes=%d",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				tostring(kind),
				tostring(why),
				tostring(dead or "-"),
				hpRatio,
				enemiesNear or 0
			)
		)
	end
	return true
end
-- No farm TP while the bot answers a human order (#684; maintainer, 2026-12-31: "yes" to the default; game 341 t=2292:
-- Invoker on the way to a Tormentor order, `tpscroll why=飞鞋带线 targetLane=bot` took him to the bottom T2 and the
-- order gave up). Called last in each farm TP's condition, so it logs only a TP it stops. Line (once per 10s per bot):
-- [SHy-TP] tp-skip why=order reason= id= kind=.
function Usage.FarmTpOrderSkip(unit, reason)
	local order = require(GetScriptDirectory() .. "/lib/systems/human_orders").Responding(unit)
	if order == nil then
		return false
	end
	local now = DotaTime()
	if now >= (unit._farmTpOrderLogAt or -999) then
		unit._farmTpOrderLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-skip why=order reason=%s id=%s kind=%s",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				tostring(reason),
				tostring(order.id),
				tostring(order.kind)
			)
		)
	end
	return true
end
-- No lane-farm TP while the team's advantage window runs (#12, game 106 fix A.4: 22:13 Sniper `tpscroll why=线上打钱`
-- and 29:29 Viper `tpscroll why=飞鞋带线 hp=0.53` out of running windows). Called last in the farm TP's condition, so
-- it logs only a TP it stops. Line (once per 10s per bot): [SHy-TP] tp-skip why=window reason= window= hp=.
function Usage.FarmTpWindowSkip(unit, reason)
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local windowWhy = Push.AdvantageWindow(GetTeam())
	if windowWhy == nil then
		return false
	end
	local now = DotaTime()
	if now >= (unit._farmTpWindowLogAt or -999) then
		unit._farmTpWindowLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-skip why=window reason=%s window=%s hp=%.2f",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				tostring(reason),
				tostring(windowWhy),
				Fu.GetHP(unit)
			)
		)
	end
	return true
end
-- Calm frames of the item think (#543). In four headless games of 2026-12-30, 64 to 70% of a bot's item thinks had
-- no attack target, no enemy hero within 1600 and no hero or tower damage, and they held three quarters of the heavy
-- part's time (item rules, hero spells, last stand, dispel). ShouldThrottleHeavyThink runs the heavy part on every
-- third tick in those frames, as it does behind a locked target. True when the unit sees no enemy hero within 1600;
-- the caller has already ruled out danger (low health, a hero or tower hit).
function Usage.HeavyThinkCalm(unit)
	local foes = unit:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	return foes == nil or #foes == 0
end
-- Counts the item thinks at the heavy part's gate and passes `waits` through (#543). One line when a bot's first
-- item think reaches the gate, then one per five game minutes:
--   [SHy-THINK] t= <hero> heavy-think calm-rule=on|off thinkless=<Customize.ThinkLess>
--   [SHy-THINK] t= <hero> heavy-think counts frames= ran= calm= calm-wait= locked-wait= secs=
-- frames: thinks at the gate; ran: the heavy part ran; calm: calm frames (ran or waited); calm-wait / locked-wait:
-- frames that waited as calm / behind a locked target.
function Usage.NoteHeavyThink(unit, waits)
	local now = DotaTime()
	local stat = unit._heavyThinkStat
	if stat == nil then
		local thinkLess = tonumber(CustomLoader.ThinkLess) or 1
		print(
			string.format(
				"[SHy-THINK] t=%.0f %s heavy-think calm-rule=%s thinkless=%s",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				thinkLess > 0 and "on" or "off",
				tostring(thinkLess)
			)
		)
	end
	-- The clock steps back when the pre-game starts: the window starts again.
	if stat == nil or now < stat.at then
		stat = { at = now, frames = 0, ran = 0, calm = 0, calmWait = 0, lockedWait = 0 }
		unit._heavyThinkStat = stat
	end
	stat.frames = stat.frames + 1
	if unit._heavyThinkCalm then
		stat.calm = stat.calm + 1
	end
	if not waits then
		stat.ran = stat.ran + 1
		-- The tick the heavy part ran in, for [SHy-PERFTICK] heavy= (bots/lib/systems/perf_tick.lua).
		unit._heavyThinkRanAt = now
	elseif unit._heavyThinkCalm then
		stat.calmWait = stat.calmWait + 1
	else
		stat.lockedWait = stat.lockedWait + 1
	end
	if now - stat.at >= 300 then
		print(
			string.format(
				"[SHy-THINK] t=%.0f %s heavy-think counts frames=%d ran=%d calm=%d calm-wait=%d locked-wait=%d secs=%.0f",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				stat.frames,
				stat.ran,
				stat.calm,
				stat.calmWait,
				stat.lockedWait,
				now - stat.at
			)
		)
		unit._heavyThinkStat = { at = now, frames = 0, ran = 0, calm = 0, calmWait = 0, lockedWait = 0 }
	end
	return waits
end
-- The hp<0.2 heal-state TP home (`回复状态`) waits like the retreat TPs (#12, game 121 t=1755: Viper, the Aegis holder,
-- at 0.14 HP in a dead3+aegis window, `tp-skip why=window reason=boots-lane` then `tpscroll why=回复状态` to the top
-- lane in the same second and out of the push for ~45s). why=aegis: the bot holds the Aegis while a window runs
-- (Usage.AegisStay's rule); why=window: the retreat TP hold (Usage.RetreatTpHeld, under 0.15 HP it lets the TP go).
-- Called last in the TP's condition, so it logs only a TP it stops. The window hold also sets _retreatTpHeldUntil (the
-- push keeps the bot out of the towers' reach) and prints its own retreat-tp-hold line, as for `撤退:3`.
-- Line (once per 10s per bot): [SHy-TP] tp-skip why=aegis|window reason=heal-state window= hp= foes=.
-- The stale lane target it used to take: [SHy-TP] tp-skip why=stale-target reason=heal-state (at the TP block).
function Usage.HealStateTpSkip(unit, enemiesNear, hpRatio)
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local why = nil
	if Fu.IsHaveAegis(unit) and Push.AdvantageActive(GetTeam()) then
		why = "aegis"
	elseif Usage.RetreatTpHeld(unit, enemiesNear, hpRatio) then
		why = "window"
	end
	if why == nil then
		return false
	end
	local now = DotaTime()
	if now >= (unit._healStateTpSkipLogAt or -999) then
		unit._healStateTpSkipLogAt = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-skip why=%s reason=heal-state window=%s hp=%.2f foes=%d",
				now,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				why,
				tostring((Push.AdvantageWindow(GetTeam()))),
				hpRatio,
				enemiesNear or 0
			)
		)
	end
	return true
end
-- Main slots, backpack and stash (a Salve bought in lane lands in the stash first), plus a Salve or Tango the
-- emergency buy just ordered (item_purchase_generic.lua, bot._emergencyHealAt / _emergencyHealName) that is not in
-- any slot yet. Game 053, 7:05: Alchemist TP'd home on a heal trip (bag=15, his Magic Wand) with a Salve he had
-- just bought in his third slot.
local function BagHeal(unit)
	local total = 0
	local pending = unit._emergencyHealName
	-- Until it shows up in a slot, or 60s (a Salve bought in lane waits in the stash, then rides the courier).
	if pending ~= nil and DotaTime() - (unit._emergencyHealAt or -99) < 60 and unit:FindItemSlot(pending) < 0 then
		total = total + (bagHealPerCharge[pending] or 0)
	end
	for slot = 0, 14 do
		local item = unit:GetItemInSlot(slot)
		local perCharge = item ~= nil and bagHealPerCharge[item:GetName()] or nil
		if perCharge ~= nil then
			total = total + perCharge * math.max(1, item:GetCurrentCharges() or 1)
		end
	end
	return total
end
local stashItemSeenTime = {}
local castRangeBonus = 0
local enemyHasMonkeyKing = false
local lastTreadsSwitchTime = -90
local nearbyEnemies = {}
local nearbyEnemyTowers = {}
local botTarget = nil
local botMode = -1
-- Doom (or its Scepter aura): spells and healing are blocked, items are not (Valve data:
-- does_mute empty). It pierces BKB and cannot be dispelled. Items still work; only uses that
-- heal or restore mana for the doomed hero, or try to cure the silence, are wasted.
function Usage.IsDoomed(unit)
	return unit ~= nil
		and (
			unit:HasModifier("modifier_doom_bringer_doom") or unit:HasModifier("modifier_doom_bringer_doom_aura_enemy")
		)
end
-- Doom's talent special_bonus_unique_doom_10 "Doom applies Mute" (Valve data): with it, a
-- doomed hero cannot use items either. Checked on the enemy Doom, in addition to IsMuted().
function Usage.IsDoomMuted(unit)
	if not Usage.IsDoomed(unit) then
		return false
	end
	if unit:IsMuted() then
		return true
	end
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if enemy ~= nil and not enemy:IsNull() and enemy:GetUnitName() == "npc_dota_hero_doom_bringer" then
			local ok, trained = pcall(function()
				local talent = enemy:GetAbilityByName("special_bonus_unique_doom_10")
				return talent ~= nil and talent:IsTrained()
			end)
			if ok and trained then
				return true
			end
		end
	end
	return false
end
-- Only healing is blocked; mana still pays for item actives (BKB, Force Staff, Shiva's...).
-- Pure heals are skipped; HP+mana items only when mana is not low; mana items are not touched.
-- Doom item groups share one chunk local (the 200-local limit).
local Doom = {
	healOnly = {
		item_flask = true,
		item_tango = true,
		item_tango_single = true,
		item_faerie_fire = true,
		item_greater_faerie_fire = true,
		item_satanic = true,
	},
	healAndMana = {
		item_magic_stick = true,
		item_magic_wand = true,
		item_holy_locket = true,
		item_bottle = true,
		item_cheese = true,
	},
}
local function DoomWastes(name)
	if Doom.healOnly[name] then
		return true
	end
	return Doom.healAndMana[name] == true and bot:GetMana() / math.max(1, bot:GetMaxMana()) >= 0.3
end
-- The slots ConsiderItems reads: main, backpack (Smoke only), TP scroll, neutral. Built once instead of on every
-- item think (#52: one table less per bot per think); same slots in the same order.
Usage.itemThinkSlots = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 15, 16 }
local function ConsiderItems()
	Usage.SetStashItemTimeUpdate()
	-- WD: cash Gris-Gris before other item logic (bypasses CanCastAbility).
	if Usage.TryConsumeGrisGris and Usage.TryConsumeGrisGris() then
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Winter Wyvern: consume Eldwurm's Edda when it is off cooldown (#47); also runs the edda-result probe.
	if Usage.TryConsumeEdda and Usage.TryConsumeEdda() then
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Shadow Amulet during a teleport channel (item use below is off while channelling).
	if bot:IsAlive() and bot:HasModifier("modifier_teleporting") and Usage.AmuletDuringTeleport() then
		return BOT_ACTION_DESIRE_NONE
	end
	if
		not bot:IsAlive()
		or bot:IsMuted()
		or bot:IsHexed()
		or bot:IsStunned()
		or bot:IsChanneling()
		or bot:IsInvulnerable()
		or bot:IsUsingAbility()
		or bot:IsCastingAbility()
		or bot:NumQueuedActions() > 0
		or bot:HasModifier("modifier_teleporting")
		-- Plain Doom silences and blocks healing but leaves items usable (does_mute empty); its
		-- Mute talent blocks items too.
		or Usage.IsDoomMuted(bot)
		or bot:HasModifier("modifier_phantom_lancer_phantom_edge_boost")
		or bot:HasModifier("modifier_life_stealer_infest")
		or bot:HasModifier("modifier_nyx_assassin_vendetta") and Fu.IsRealInvisible(bot)
		or Usage.WillBreakInvisible(bot)
	then
		return BOT_ACTION_DESIRE_NONE
	end
	nearbyEnemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	nearbyEnemyTowers = bot:GetNearbyTowers(888, true)
	botTarget = Fu.GetProperTarget(bot)
	botMode = bot:GetActiveMode()
	if botMode ~= BOT_MODE_ATTACK and botMode ~= BOT_MODE_RETREAT then
		local isFighting = false
		local attackTarget = bot:GetAttackTarget()
		if attackTarget ~= nil and attackTarget:IsHero() then
			isFighting = true
		elseif #nearbyEnemies > 0 and (bot:WasRecentlyDamagedByAnyHero(2.0) or Fu.IsAttacking(bot)) then
			isFighting = true
		end
		if isFighting then
			botMode = BOT_MODE_ATTACK
		end
	end
	local aetherLens = Fu.IsItemAvailable("item_aether_lens")
	if aetherLens ~= nil then
		castRangeBonus = 250
	else
		castRangeBonus = 0
	end
	pcall(Usage.BannerFromBackpack)
	-- Smoke of Deceit is castable from the backpack. Other items stay in the main slots.
	-- Forage in the main inventory is eaten immediately. A backpack copy is swapped out and eaten.
	-- The name is read first (#52): this loop asked "can it be cast" twice for each of the six main slots on every
	-- item think (up to 12 ability reads a slot) and only then looked whether the item is a mushroom at all. Same
	-- log and same orders; nothing goes stale.
	for forageSlot = 0, 5 do
		local forage = bot:GetItemInSlot(forageSlot)
		local forageName = forage ~= nil and not forage:IsNull() and forage:GetName() or nil
		-- Another player's mushroom can't be eaten (#141): DropForeignItems drops it instead.
		if ForeignItems.FORAGE[forageName] and ForeignItems.Check(bot, forage) then
			forageName = nil
		end
		if
			forageName == "item_foragers_stats"
			or forageName == "item_foragers_health"
			or forageName == "item_foragers_mana"
		then
			if not Fu.CanCastAbility(forage) then
				if DotaTime() >= (bot._forageStuckLogAt or -999) then
					bot._forageStuckLogAt = DotaTime() + 20
					pcall(
						print,
						string.format(
							"[SHy-FORAGE] t=%.0f %s cannot-eat %s slot%d fully=%s cd=%.1f hidden=%s passive=%s mana=%.0f",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							forageName,
							forageSlot,
							tostring(forage:IsFullyCastable()),
							forage:GetCooldownTimeRemaining(),
							tostring(forage:IsHidden()),
							tostring(forage:IsPassive()),
							bot:GetMana()
						)
					)
				end
			elseif forageName == "item_foragers_health" then
				bot:Action_UseAbilityOnEntity(forage, bot)
				return BOT_ACTION_DESIRE_NONE
			else
				bot:Action_UseAbility(forage)
				return BOT_ACTION_DESIRE_NONE
			end
		end
	end
	for _, slot in pairs(Usage.itemThinkSlots) do
		local item = bot:GetItemInSlot(slot)
		local itemName = item ~= nil and item:GetName() or nil
		local inBackpack = slot >= 6 and slot <= 8
		local smokeFromBag = inBackpack and itemName == "item_smoke_of_deceit"
		if inBackpack and not smokeFromBag then
			itemName = nil
		end
		local ready = Fu.CanCastAbility(item)
		if itemName == "item_ancient_janggo" or itemName == "item_boots_of_bearing" then
			Usage.LogDrumCharges(item, ready)
		end
		-- (#414) A wanted escape Blink on cooldown or in its damage lock: [SHy-ITEM] blink-escape-skip.
		if not ready and itemName ~= nil and Usage.BLINK_ITEMS[itemName] then
			Usage.BlinkSkipCheck(item, false)
		end
		if smokeFromBag and item ~= nil and not item:IsNull() then
			local cooldown = item:GetCooldownTimeRemaining()
			ready = not (type(cooldown) == "number" and cooldown > 0)
		end
		if ready and itemName ~= nil and Usage.IsDoomed(bot) and DoomWastes(itemName) then
			ready = false
		end
		-- Another player's item can't be used from this inventory (#141).
		if ready and itemName ~= nil and ForeignItems.Check(bot, item) then
			ready = false
		end
		if ready and itemName ~= nil then
			if Usage.ConsiderItemDesire[itemName] ~= nil and not Usage.IsItemInStash(itemName) then
				local desire, target, castType, castReason = Usage.ConsiderItemDesire[itemName](item)
				if desire > 0 then
					local nearbyAllies = Fu.GetAllyList(bot, 1200) or {}
					MatchTrace.Item(
						bot,
						itemName,
						"use",
						string.format(
							"desire=%.2f cast=%s note=%s mode=%s allies=%d",
							desire,
							tostring(castType),
							tostring(castReason or ""),
							tostring(botMode),
							#nearbyAllies
						)
					)
					if string.find(itemName, "tpscroll", 1, true) or string.find(itemName, "travel_boots", 1, true) then
						Usage.LogTeleport(itemName, target, castReason, botMode)
						Usage.LogTpLanding(target)
						-- #53: the last defend TP (lane, time) for DefendLaneRules.DefendTpBlock, stamped at the cast.
						if string.find(tostring(castReason), "前往守塔", 1, true) ~= nil then
							bot._defendTpLane, bot._defendTpAt = bot._defendTpCandidateLane, DotaTime()
							-- #328: where the defend TP lands, once per TP.
							Usage.LogDefendTpAim()
						end
					end
					Usage.SetUseItem(item, target, castType)
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- #400: which of our buildings a TP aimed at a point lands at (Fu.GetNearbyTpBuilding: towers, barracks, fillers,
-- outposts; "fountain" when the fountain is nearer) and how far that building is from the aimed point.
-- [SHy-TP] t= <hero> tp-landing building= dist= (at most every 10s per bot).
function Usage.LogTpLanding(target)
	if DotaTime() < (bot._tpLandingLogAt or -999) then
		return
	end
	local ok, targetX = pcall(function()
		return target.x
	end)
	if not ok or type(targetX) ~= "number" then
		return
	end
	bot._tpLandingLogAt = DotaTime() + 10
	local okB, building = pcall(Fu.GetNearbyTpBuilding, target)
	local name, distance = "fountain", Fu.GetLocationToLocationDistance(target, Fu.GetTeamFountain())
	if okB and building ~= nil and GetUnitToLocationDistance(building, target) < distance then
		name = string.gsub(building:GetUnitName() or "?", "npc_dota_", "")
		distance = GetUnitToLocationDistance(building, target)
	end
	pcall(
		print,
		string.format(
			"[SHy-TP] t=%.0f %s tp-landing building=%s dist=%.0f",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			name,
			distance
		)
	)
end
-- [SHy-TP]: every teleport with its reason, where from and to, and which lane the target is
-- on next to the lane this bot is laning in (by position) and the engine's assignment.
function Usage.LogTeleport(item, target, reason, mode)
	if target == nil or type(target) ~= "userdata" and type(target) ~= "table" then
		return
	end
	local ok, targetX, targetY = pcall(function()
		return target.x, target.y
	end)
	if not ok or type(targetX) ~= "number" then
		return
	end
	local names = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
	local nearestLane, nearestDist = nil, math.huge
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local along = GetAmountAlongLane(lane, target)
		if along ~= nil and along.distance < nearestDist then
			nearestLane, nearestDist = lane, along.distance
		end
	end
	local here = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-TP] t=%.0f %s %s why=%s mode=%s hp=%.2f foes=%d allies=%d posLane=%s engineLane=%s from=%.0f,%.0f to=%.0f,%.0f targetLane=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			(string.gsub(item, "^item_", "")),
			tostring(reason),
			tostring(mode),
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			#(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}),
			#(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) - 1,
			tostring(names[Usage.GetLaneByPosition(bot)]),
			tostring(names[bot:GetAssignedLane()]),
			here.x,
			here.y,
			targetX,
			targetY,
			tostring(names[nearestLane])
		)
	)
end
function Usage.SetUseItem(item, target, castType)
	if item == nil or item:IsNull() then
		return
	end
	-- Never issue orders on hidden abilities (server: invalid order 60).
	if item.IsHidden and item:IsHidden() then
		return
	end
	if castType == "none" then
		bot:Action_UseAbility(item)
		return
	elseif castType == "unit" and type(target) == "table" then
		bot:Action_UseAbilityOnEntity(item, target)
		if string.find(item:GetName(), "tango") then
			bot._lastTangoUseTime = DotaTime()
		end
		return
	elseif
		castType == "ground" or target and type(target) ~= "number" and type(target) ~= "table" and target.x ~= nil
	then
		bot:Action_UseAbilityOnLocation(item, target)
		return
	elseif castType == "tree" then
		bot:Action_UseAbilityOnTree(item, target)
		bot._lastTangoUseTime = DotaTime()
		return
	elseif castType == "twice" then
		bot:Action_UseAbility(item)
		bot:ActionQueue_UseAbility(item)
		return
	end
end
function Usage.IsWithoutSpellShield(unit)
	return not unit:HasModifier("modifier_item_sphere_target")
		and not unit:HasModifier("modifier_antimage_spell_shield")
		and not unit:HasModifier("modifier_item_lotus_orb_active")
end
local lastStashCleanTime = -90
function Usage.SetStashItemTimeUpdate()
	local now = DotaTime()
	for slot = 6, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil then
			stashItemSeenTime[item:GetName()] = now
		end
	end
	if now > lastStashCleanTime + 7.0 then
		lastStashCleanTime = now
		for itemName, seenTime in pairs(stashItemSeenTime) do
			if seenTime ~= nil and seenTime < now - 7.0 then
				stashItemSeenTime[itemName] = nil
			end
		end
	end
end
function Usage.IsItemInStash(itemName)
	if stashItemSeenTime[itemName] ~= nil and DotaTime() < stashItemSeenTime[itemName] + 6.05 then
		return true
	end
	return false
end
function Usage.WillBreakInvisible(unit)
	-- Weaver's escape Shukuchi (bots/heroes/hero_weaver.lua sets _shukuchiEscape): no item until it ends (#161). Before the
	-- IsInvisible read, so it does not depend on it.
	if unit._shukuchiEscape ~= nil and unit:HasModifier("modifier_weaver_shukuchi") then
		return true
	end
	if not unit:IsInvisible() then
		return false
	end
	local unitName = botName
	if
		unitName == "npc_dota_hero_riki"
		or unitName == "npc_dota_hero_bounty_hunter"
		or unitName == "npc_dota_hero_slark"
	then
		return false
	end
	if unit:HasModifier("modifier_phantom_assassin_blur_active") then
		return false
	end
	if unit:HasModifier("modifier_item_glimmer_cape_fade") then
		return false
	end
	if unit:HasModifier("modifier_item_shadow_amulet_fade") then
		return true
	end
	if
		unit:HasModifier("modifier_item_invisibility_edge_windwalk")
		or unit:HasModifier("modifier_item_silver_edge_windwalk")
	then
		return true
	end
	if unit:HasModifier("modifier_smoke_of_deceit") then
		return true
	end
	return false
end
-- [SHy-ITEM] drum-charges (#9): once per game per bot and item, the first time the Drum / Boots of Bearing is off
-- cooldown: what the API reads for its charges and whether it counts as castable (the 7.42 Drum has no charges; the
-- old rule waited for one).
function Usage.LogDrumCharges(item, castable)
	local itemName = item:GetName()
	bot._drumChargesLogged = bot._drumChargesLogged or {}
	if bot._drumChargesLogged[itemName] or item:GetCooldownTimeRemaining() > 0 then
		return
	end
	bot._drumChargesLogged[itemName] = true
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s drum-charges item=%s charges=%s castable=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			itemName,
			tostring(item:GetCurrentCharges()),
			tostring(castable)
		)
	)
end
Usage.ConsiderItemDesire = {}
Usage.ConsiderItemDesire["item_abyssal_blade"] = function(item)
	-- Overwhelm is melee range (150) and pierces debuff immunity. A short
	-- approach is allowed on top of the real range.
	local castRange = 150 + castRangeBonus + 100
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local hMenace = Fu.GetRightclickMenaceLock(bot, castRange + 200, "pierce")
	if hMenace ~= nil and Usage.IsWithoutSpellShield(hMenace) then
		return BOT_ACTION_DESIRE_HIGH, hMenace, castType, "stun carry"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValid(enemy) and Fu.CanCastOnMagicImmune(enemy) and Usage.IsWithoutSpellShield(enemy) then
			if enemy:IsChanneling() or enemy:IsCastingAbility() then
				hEffectTarget = enemy
				castReason = "打断:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if botMode == BOT_MODE_RETREAT and not Fu.IsDisabled(enemy) then
				hEffectTarget = enemy
				castReason = "撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange + 50)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Drum of Endurance / Boots of Bearing active (#9). The old rule cast only when going on a hero within 680 and
-- returned at 0 charges, but the 7.42 Drum has no charges (ItemRequiresCharges is commented out in the game file),
-- so it was probably never cast. Now: escape > fight > chase > push (bots/lib/systems/drum_rules.lua). Ally counts
-- come from Fu.GetAllyList, which holds the bot itself (Arcane Boots below reads allyHeroes[2] as the first other
-- ally). [SHy-ITEM] drum why= item= allies= target=, at most once per 3s per bot.
local DrumRules = require(GetScriptDirectory() .. "/lib/systems/drum_rules")
-- An enemy tower, barracks or Ancient (the API has IsTower and IsFort, barracks go by name).
local function IsEnemyBuilding(unit)
	if unit == nil or unit:IsNull() or not unit:IsAlive() or unit:GetTeam() == team then
		return false
	end
	return unit:IsTower() or unit:IsFort() or string.find(unit:GetUnitName(), "rax", 1, true) ~= nil
end
Usage.ConsiderItemDesire["item_ancient_janggo"] = function(item)
	-- Riki's passive invisibility and Glimmer's fade are not broken by an item cast.
	local invisible = bot:IsInvisible()
		and botName ~= "npc_dota_hero_riki"
		and not bot:HasModifier("modifier_item_glimmer_cape_fade")
	local allies = Fu.GetAllyList(bot, DrumRules.RADIUS)
	local alliesOnBuilding = 0
	for _, ally in pairs(allies) do
		if Fu.IsValid(ally) and IsEnemyBuilding(ally:GetAttackTarget()) then
			alliesOnBuilding = alliesOnBuilding + 1
		end
	end
	local enemies = Fu.GetNearbyHeroes(bot, DrumRules.RADIUS, true, BOT_MODE_NONE)
	local attackingAllies = 0
	for _, ally in pairs(allies) do
		if Fu.IsValid(ally) and (ally:GetActiveMode() == BOT_MODE_ATTACK or Fu.IsValidHero(ally:GetAttackTarget())) then
			attackingAllies = attackingAllies + 1
		end
	end
	local targetDist, targetMovingAway = nil, false
	local goingOn = Fu.IsGoingOnSomeone(bot)
	if goingOn and Fu.IsValidHero(botTarget) and botTarget:CanBeSeen() then
		targetDist = GetUnitToUnitDistance(bot, botTarget)
		local ahead = botTarget:GetExtrapolatedLocation(0.5)
		targetMovingAway = ahead ~= nil and GetUnitToLocationDistance(bot, ahead) > targetDist + 30
	end
	local why = DrumRules.Why({
		vendetta = bot:HasModifier("modifier_nyx_assassin_vendetta"),
		invisible = invisible,
		retreating = Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT,
		hitByHero = bot:WasRecentlyDamagedByAnyHero(DrumRules.HIT_WITHIN),
		inFight = attackingAllies >= DrumRules.MIN_ALLIES and #enemies >= 1,
		allies = #allies,
		enemies = #enemies,
		goingOn = goingOn,
		targetDist = targetDist,
		attackRange = bot:GetAttackRange(),
		targetMovingAway = targetMovingAway,
		alliesOnBuilding = alliesOnBuilding,
	})
	if why == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	if DotaTime() >= (bot._drumLogAt or -999) then
		bot._drumLogAt = DotaTime() + 3
		local targetName = "-"
		if why == "chase" or why == "fight" then
			targetName = Fu.IsValidHero(botTarget) and string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "") or "-"
		elseif why == "push" then
			local buildingTarget = bot:GetAttackTarget()
			targetName = IsEnemyBuilding(buildingTarget) and buildingTarget:GetUnitName() or "ally-building"
		end
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s drum why=%s item=%s allies=%d enemies=%d target=%s dist=%.0f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				item:GetName(),
				#allies,
				#enemies,
				targetName,
				targetDist or -1
			)
		)
	end
	return BOT_ACTION_DESIRE_HIGH, bot, "none", "drum:" .. why
end
Usage.ConsiderItemDesire["item_arcane_boots"] = function(item)
	if bot:DistanceFromFountain() < 800 then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = 1200
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetAllyList(bot, radius)
	if #allyHeroes >= 2 and bot:GetHealth() <= 120 and bot:WasRecentlyDamagedByAnyHero(3.0) then
		castReason = "死前为队友用"
		return BOT_ACTION_DESIRE_HIGH, allyHeroes[2], castType, castReason
	end
	local lowManaAllyCount = 0
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:IsAlive() and ally:GetMaxMana() - ally:GetMana() > 180 then
			lowManaAllyCount = lowManaAllyCount + 1
		end
		if lowManaAllyCount >= 2 then
			castReason = "团队回蓝"
			return BOT_ACTION_DESIRE_HIGH, allyHeroes[2], castType, castReason
		end
	end
	if Fu.GetMP(bot) < 0.65 then
		castReason = "自己补蓝"
		return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Armlet of Mordiggian (Valve data: +35 damage, +25 strength, +4 armor while on, 45 HP/s drain;
-- neither the drain nor switching off can kill; the strength comes in and goes out over 0.6s).
-- Returning HIGH toggles it. On when it pays for the drain, off as soon as it no longer does;
-- the rules below switch it back on when needed.
-- 1. Worth on: an enemy hero within attack range + 300, Roshan, Tormentor, or a building while
--    pushing. Not lane creeps or neutrals (it used to be on through every farm).
-- 2. On early when chasing a hero within attack range + 600, so the strength is in by the hit.
-- 3. Held 3s after the last reason, and while an enemy hero is within 800 in a fight, so it
--    does not flicker off between targets.
-- 4. Not off below 30% HP with an enemy hero within 1200 (switching off takes the strength HP).
-- 5. Toggle trick: on, being hit, HP below what the strength gives (measured when it turns on):
--    off, then straight back on (at most once a second; not under Doom, which blocks the gain).
-- Never toggled under Ancient Apparition's Ice Blast: changing max HP there can drop him under
-- the shatter threshold.
Usage.ConsiderItemDesire["item_armlet"] = function(item)
	local on = item:GetToggleState()
	local now = DotaTime()
	if bot:HasModifier("modifier_ice_blast") then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Strength HP: max HP with it on minus off, measured once it has settled (0.6s+).
	if on and bot._armletOnAt ~= nil and now - bot._armletOnAt > 0.8 and bot._armletMaxOff ~= nil then
		bot._armletHpGain = math.max(0, bot:GetMaxHealth() - bot._armletMaxOff)
	elseif not on and (bot._armletOffAt == nil or now - bot._armletOffAt > 0.8) then
		bot._armletMaxOff = bot:GetMaxHealth()
	end
	local function TurnOn(why)
		bot._armletOnAt = now
		bot._armletWhy = why
		return BOT_ACTION_DESIRE_HIGH, nil, "none"
	end
	local function TurnOff(why)
		bot._armletOffAt = now
		bot._armletWhy = why
		return BOT_ACTION_DESIRE_HIGH, nil, "none"
	end
	-- 5. Second half of the trick: back on right away.
	if not on and bot._armletTrickAt ~= nil and now - bot._armletTrickAt < 0.5 then
		bot._armletTrickAt = nil
		return TurnOn("trick-on")
	end
	local doomed = Usage.IsDoomed(bot)
	local heroNear = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
	local hit = bot:WasRecentlyDamagedByAnyHero(1.5) or Fu.IsAttackProjectileIncoming(bot, 1000)
	if
		on
		and not doomed
		and hit
		and bot._armletHpGain ~= nil
		and bot._armletHpGain > 0
		and bot:GetHealth() < bot._armletHpGain * 0.9
		and now - (bot._armletTrickLast or -99) >= 1
	then
		bot._armletTrickAt = now
		bot._armletTrickLast = now
		return TurnOff("trick-off")
	end
	-- 1 and 2: reasons to be on.
	local want = false
	if Fu.IsValid(botTarget) and Fu.CanBeAttacked(botTarget) and not bot:IsDisarmed() then
		local reach = bot:GetAttackRange() + 300
		if botTarget:IsHero() and botTarget:GetTeam() ~= bot:GetTeam() then
			if Fu.IsInRange(bot, botTarget, reach) then
				want = true
			elseif Fu.IsGoingOnSomeone(bot) and Fu.IsInRange(bot, botTarget, reach + 300) then
				want = true
			end
		elseif (Fu.IsRoshan(botTarget) or Fu.IsTormentor(botTarget)) and Fu.IsInRange(bot, botTarget, reach) then
			want = true
		elseif
			botTarget:IsBuilding()
			and not string.find(botTarget:GetUnitName(), "OutpostName")
			and Fu.IsPushing(bot)
			and Fu.IsInRange(bot, botTarget, reach)
		then
			want = true
		end
	end
	-- Survival: on to gain the strength HP (blocked by Doom, so not then).
	if not doomed then
		if Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot) and Fu.GetHP(bot) < 0.2 then
			if
				bot:WasRecentlyDamagedByAnyHero(2.0)
				or Fu.IsAttackProjectileIncoming(bot, 1200)
				or Fu.IsStunProjectileIncoming(bot, 550)
			then
				want = true
			end
		end
		if
			Fu.GetAttackProjectileDamageByRange(bot, 600) > bot:GetHealth() * 2
			or Fu.IsStunProjectileIncoming(bot, 600) and Fu.GetHP(bot) < 0.25
		then
			want = true
		end
	end
	-- 3. Hold.
	if want then
		bot._armletHoldUntil = now + 3
	end
	local fightNear = #(Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE) or {}) > 0
		and (Fu.IsGoingOnSomeone(bot) or Fu.IsInTeamFight(bot, 1200))
	local holding = now < (bot._armletHoldUntil or -99) or fightNear
	-- 4. Low with enemies around: keep it on.
	local lowNearEnemy = Fu.GetHP(bot) < 0.3 and #heroNear > 0
	if not on then
		if want then
			return TurnOn("worth")
		end
		return BOT_ACTION_DESIRE_NONE
	end
	if want or holding or lowNearEnemy then
		return BOT_ACTION_DESIRE_NONE
	end
	return TurnOff("not-worth")
end
-- Sabatons of Mordiggian (item_berserkers_sabatons, 7.42: Phase Boots + Armlet + 2000; game data 2026-12-11): the same
-- kind of toggle as the Armlet it is built from (Mordiggian's Oath: +40 damage, +30 Strength, +5 armor, phased
-- movement, 45 HP/s drain, and the drain or switching off cannot kill), so the Armlet rule decides it (maintainer,
-- game 204: Pudge builds it late). [SHy-ITEM] sabatons-toggle on every switch, at most once per 3s.
Usage.ConsiderItemDesire["item_berserkers_sabatons"] = function(item)
	local desire, target, kind = Usage.ConsiderItemDesire["item_armlet"](item)
	if desire > 0 and DotaTime() >= (bot._sabatonsLogAt or -99) then
		bot._sabatonsLogAt = DotaTime() + 3
		print(
			string.format(
				"[SHy-ITEM] t=%.0f %s sabatons-toggle to=%s why=%s hp=%.2f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				item:GetToggleState() and "off" or "on",
				tostring(bot._armletWhy),
				Fu.GetHP(bot)
			)
		)
	end
	return desire, target, kind
end
-- Caduceus (7.42: Force Staff + Phylactery + 600; game data 2026-12-11): its active is Force Staff's Force (same "force"
-- shared cooldown, 550 range, 850 on an enemy), and Empower Spell is passive, so the Force Staff rule decides it
-- (maintainer, game 204: Abaddon upgrades the two into it). [SHy-ITEM] caduceus-force on each cast, at most once per 3s.
Usage.ConsiderItemDesire["item_caduceus"] = function(item)
	local desire, target, kind, reason = Usage.ConsiderItemDesire["item_force_staff"](item)
	if desire > 0 and DotaTime() >= (bot._caduceusLogAt or -99) then
		bot._caduceusLogAt = DotaTime() + 3
		print(
			string.format(
				"[SHy-ITEM] t=%.0f %s caduceus-force target=%s why=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				Fu.IsValid(target) and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or tostring(target),
				tostring(reason)
			)
		)
	end
	return desire, target, kind, reason
end
-- [SHy-DODGE] (#134): a defensive item used against an incoming spell (Blink, Eul's / Wind Waker, BKB, Lotus Orb,
-- Linken's), and 1.5s later whether the target was hit by a hero anyway, so a game shows if the dodge was in time.
-- projectile: from Fu.Find*ProjectileIncoming or Fu.FindLinearProjectileIncoming; caster / ability: from
-- Fu.FindWillBeCast*Spell. timing (#134): { kind = "tracking" | "linear", tti = seconds to impact, src = where the
-- speed came from }; without it (a spell being cast) kind=cast tti=-1.
function Usage.LogDodge(item, target, why, projectile, caster, ability, timing)
	local itemName = item:GetName()
	local now = DotaTime()
	-- (#134) One dodge per target per think: the items after this one in the same think see it and keep their
	-- charge (each item's order would replace the previous one anyway).
	bot._dodgeChosen = { t = now, target = target }
	-- (#343, game 104 fix) one dodge per Spirit Breaker charge, whichever path answered it (Usage.ChargeDodged)
	if why == "charge" or Fu.IsChargeTrackingProjectile(projectile) then
		bot._chargeDodgedAt = bot._chargeDodgedAt or {}
		bot._chargeDodgedAt[Usage.ChargeDodgeKey(target)] = now
	end
	bot._dodgeLogAt = bot._dodgeLogAt or {}
	if now < (bot._dodgeLogAt[itemName] or -99) then
		return
	end
	bot._dodgeLogAt[itemName] = now + 2
	timing = timing or {}
	local kind = timing.kind or (projectile ~= nil and "tracking" or "cast")
	local spell, dist = "will-cast", -1
	if projectile ~= nil then
		spell = projectile.ability ~= nil and projectile.ability:GetName() or "?"
		dist = projectile.location ~= nil and GetUnitToLocationDistance(target, projectile.location) or -1
		if Fu.IsStunProjectileSpell(spell) then
			why = "stun"
		end
	elseif ability ~= nil then
		spell = ability:GetName()
		dist = caster ~= nil and GetUnitToUnitDistance(target, caster) or -1
	end
	local targetName = target == bot and "self" or (string.gsub(target:GetUnitName(), "npc_dota_hero_", ""))
	print(
		string.format(
			"[SHy-DODGE] t=%.0f %s item=%s target=%s spell=%s dist=%.0f why=%s kind=%s tti=%.2f src=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			(string.gsub(itemName, "^item_", "")),
			targetName,
			spell,
			dist,
			why,
			kind,
			timing.tti or -1,
			timing.src or "none"
		)
	)
	bot._dodgePending = bot._dodgePending or {}
	table.insert(
		bot._dodgePending,
		{ at = now, item = itemName, handle = item, target = target, targetName = targetName, kind = kind }
	)
end
-- (#134) Did an earlier item in this think already dodge for this target?
local function DodgeChosenThisThink(target)
	local chosen = bot._dodgeChosen
	return chosen ~= nil and chosen.t == DotaTime() and chosen.target == target
end
-- [SHy-ERROR] dodge: an error in the projectile readers (fields of GetLinearProjectiles are not verified), first 3
-- distinct per bot, so a game without [SHy-DODGE] lines can tell "no skillshot" from "the reader throws".
local function LogDodgeError(where, err)
	bot._dodgeErrs = bot._dodgeErrs or {}
	local key = where .. ": " .. tostring(err)
	if bot._dodgeErrs[key] or (bot._dodgeErrCount or 0) >= 3 then
		return
	end
	bot._dodgeErrs[key] = true
	bot._dodgeErrCount = (bot._dodgeErrCount or 0) + 1
	print(string.format("[SHy-ERROR] t=%.1f %s dodge %s", DotaTime(), botName, key))
end
Usage.LogDodgeError = LogDodgeError
-- (#134) The reaction time of a dodge item starts with its cast point: 0 for Blink, Eul's, Wind Waker (7.42
-- items.txt AbilityCastPoint "0.0"), BKB, Lotus Orb and Linken's (no AbilityCastPoint: the default 0). Read from
-- the handle so a change in a patch is followed.
local function DodgeCastPoint(item)
	local ok, castPoint = pcall(item.GetCastPoint, item)
	return ok and type(castPoint) == "number" and castPoint or 0
end
-- [SHy-DODGE] too-late: a projectile that will land before the item can work, so the item is kept. Only for a
-- projectile seen for the first time in this think (one that was in the window before and passed up for another
-- reason is not "too late"); at most once per 3s per item. (No "kind" word here, so the `[SHy-DODGE] linear` / `tracking` checks only see real dodges.)
local function LogDodgeTooLate(item, target, spell, tti, src)
	local itemName = item:GetName()
	local now = DotaTime()
	bot._dodgeLateAt = bot._dodgeLateAt or {}
	if now < (bot._dodgeLateAt[itemName] or -99) then
		return
	end
	bot._dodgeLateAt[itemName] = now + 3
	print(
		string.format(
			"[SHy-DODGE] t=%.0f %s too-late item=%s target=%s spell=%s tti=%.2f src=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			(string.gsub(itemName, "^item_", "")),
			target == bot and "self" or (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			spell,
			tti or -1,
			src or "none"
		)
	)
end
-- (#134) A tracking projectile from `finder` (a Fu.Find*ProjectileIncoming) that this item should answer now: it
-- lands within the item's reaction time plus DodgeRules.SLACK (time to impact = distance / closing speed). The
-- old fixed ranges (350-1200) are only the search radius now. Returns projectile, timing (for LogDodge) or nil.
function Usage.TimedTrackingProjectile(item, target, finder, searchRange)
	if DodgeChosenThisThink(target) then
		return nil
	end
	local castPoint = DodgeCastPoint(item)
	local timing, late = nil, nil
	local ok, found = pcall(finder, target, searchRange, function(projectile)
		Fu.LogTrackingProjectileFields(projectile)
		-- (#343, game 104 fix) a charge another item answered already: not again
		if Fu.IsChargeTrackingProjectile(projectile) and Usage.ChargeDodged(target) then
			pcall(Usage.LogChargeSkip, item, target, "dodged")
			return false
		end
		local window, tti, src, first = Fu.TrackingProjectileWindow(target, projectile, castPoint)
		if window == "now" then
			timing = { kind = "tracking", tti = tti, src = src }
			return true
		end
		if window == "late" and first and late == nil then
			late = { projectile = projectile, tti = tti, src = src }
		end
		return false
	end)
	if not ok then
		LogDodgeError("tracking", found)
		return nil
	end
	if found ~= nil then
		return found, timing
	end
	if late ~= nil then
		local spell = late.projectile.ability ~= nil and late.projectile.ability:GetName() or "?"
		pcall(LogDodgeTooLate, item, target, spell, late.tti, late.src)
	end
	return nil
end
-- (#134) A dangerous linear skillshot (bots/lib/systems/dodge_rules.lua LINEAR) that will hit `target` and that
-- this item ("blink" | "cyclone" | "bkb") answers, when it is time to react. Returns the threat
-- (Fu.FindLinearProjectileIncoming) and the timing for LogDodge, or nil.
function Usage.LinearThreat(item, target, tool)
	if DodgeChosenThisThink(target) then
		return nil
	end
	local ok, threat = pcall(Fu.FindLinearProjectileIncoming, target, DodgeCastPoint(item), tool)
	if not ok then
		LogDodgeError("linear", threat)
		return nil
	end
	if threat == nil then
		return nil
	end
	if threat.window == "late" and threat.first then
		pcall(LogDodgeTooLate, item, target, threat.name, threat.tti, threat.src)
	end
	if threat.window ~= "now" then
		return nil
	end
	return threat, { kind = "linear", tti = threat.tti, src = threat.src }
end
-- #343: an enemy Spirit Breaker's charge at `target` (Fu.IncomingCharge) that this item should answer now: it lands
-- within the item's reaction time plus DodgeRules.SLACK (DodgeRules.Window on the charge's ETA), the same timing as a
-- stun projectile. Returns the breaker, his charge ability (LogDodge's spell=; nil when he has none by that name) and
-- the timing (kind=charge, src= the verdict: heading | closing), or nil. A charge landing before the item can work
-- prints too-late (at most every 3s per item) and keeps the item.
-- Game 104 fix: the charge is also listed in the target's incoming tracking projectiles (t=1295, Death Prophet's
-- Eul's: why=projectile kind=tracking tti=0.38). Eul's and Linken's read that path first in the same think; BKB's
-- projectile read comes after this one under narrower gates (an enemy within 600, going on someone or retreating), so
-- a listed charge is not skipped here: one item per charge comes from Usage.ChargeDodged, whichever read answered.
-- A listed charge shows as src=<verdict>+listed on the dodge line.
-- [SHy-DODGE] t= <hero> charge-skip item= target= why=dodged (at most every 3s per item).
function Usage.ChargeThreat(item, target)
	if DodgeChosenThisThink(target) then
		return nil
	end
	local ok, breaker, eta, verdict = pcall(Fu.IncomingCharge, target)
	if not ok then
		LogDodgeError("charge", breaker)
		return nil
	end
	if breaker == nil or eta == nil then
		return nil
	end
	if Usage.ChargeDodged(target) then
		pcall(Usage.LogChargeSkip, item, target, "dodged")
		return nil
	end
	local window = Fu.DodgeRules.Window(eta, DodgeCastPoint(item))
	if window == "late" then
		pcall(LogDodgeTooLate, item, target, "spirit_breaker_charge_of_darkness", eta, verdict)
		return nil
	end
	if window ~= "now" then
		return nil
	end
	local okAbility, ability = pcall(breaker.GetAbilityByName, breaker, "spirit_breaker_charge_of_darkness")
	local src = verdict
	if Fu.IsChargeInTrackingProjectiles(target) then
		src = tostring(verdict) .. "+listed"
	end
	return breaker, okAbility and ability or nil, { kind = "charge", tti = eta, src = src }
end
-- Did an item answer a Spirit Breaker charge at `target` within IncomingChargeRules.DODGED_HOLD? (stamped by LogDodge)
function Usage.ChargeDodged(target)
	local stamps = bot._chargeDodgedAt
	return stamps ~= nil and Fu.IncomingChargeRules.DodgedRecently(stamps[Usage.ChargeDodgeKey(target)], DotaTime())
end
-- The stamp's key: the player ID, else the unit name (as Fu.IncomingCharge keys its state), not the handle.
function Usage.ChargeDodgeKey(target)
	local okId, playerId = pcall(target.GetPlayerID, target)
	if okId and playerId ~= nil and playerId >= 0 then
		return playerId
	end
	return target:GetUnitName()
end
function Usage.LogChargeSkip(item, target, why)
	local itemName = item:GetName()
	local now = DotaTime()
	bot._chargeSkipLogAt = bot._chargeSkipLogAt or {}
	if now < (bot._chargeSkipLogAt[itemName] or -99) then
		return
	end
	bot._chargeSkipLogAt[itemName] = now + 3
	print(
		string.format(
			"[SHy-DODGE] t=%.0f %s charge-skip item=%s target=%s why=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			(string.gsub(itemName, "^item_", "")),
			target == bot and "self" or (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			why
		)
	)
end
function Usage.WatchDodgeResults()
	local pending = bot._dodgePending
	if pending == nil or #pending == 0 then
		return
	end
	local now = DotaTime()
	for i = #pending, 1, -1 do
		local entry = pending[i]
		if now - entry.at >= 1.5 then
			table.remove(pending, i)
			local target = entry.target
			local valid = target ~= nil and not target:IsNull()
			local alive = valid and target:IsAlive()
			local hit = valid and (not alive or target:WasRecentlyDamagedByAnyHero(now - entry.at))
			-- cast=false: the order never went out (another item's order replaced it, or the bot was disabled).
			local handle = entry.handle
			local cast = handle ~= nil and not handle:IsNull() and handle:GetCooldownTimeRemaining() > 0
			print(
				string.format(
					"[SHy-DODGE] t=%.0f %s result item=%s target=%s hit=%s cast=%s alive=%s after=%.1f kind=%s",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					(string.gsub(entry.item, "^item_", "")),
					entry.targetName,
					valid and tostring(hit) or "unknown",
					tostring(cast),
					tostring(alive),
					now - entry.at,
					entry.kind or "?"
				)
			)
		end
	end
end
Usage.ConsiderItemDesire["item_bfury"] = function(item)
	return Usage.ConsiderItemDesire["item_quelling_blade"](item)
end
Usage.ConsiderItemDesire["item_black_king_bar"] = function(item)
	if bot:HasModifier("modifier_dazzle_nothl_projection_soul_debuff") then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = 1300
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	-- (#134) A skillshot BKB blocks (DodgeRules.LINEAR bkb=true: Sacred Arrow, Earth Spike, Impale, Spear, ...)
	-- about to hit: the caster may stand farther than the 1300 above (Sacred Arrow flies 3000).
	if
		not bot:IsMagicImmune()
		and not bot:IsInvulnerable()
		and (#enemyHeroes > 0 or Fu.IsGoingOnSomeone(bot) or Fu.IsRetreating(bot))
	then
		local threat, timing = Usage.LinearThreat(item, bot, "bkb")
		if threat ~= nil then
			pcall(Usage.LogDodge, item, bot, threat.spec.why, threat.projectile, nil, nil, timing)
			castReason = "防御弹道"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
		-- #343: Spirit Breaker's charge about to land: the charge does not pierce debuff immunity (datafeed hero 71,
		-- spirit_breaker_charge_of_darkness immunity 4), so BKB keeps the bash's stun off.
		local breaker, chargeAbility, chargeTiming = Usage.ChargeThreat(item, bot)
		if breaker ~= nil then
			pcall(Usage.LogDodge, item, bot, "charge", nil, breaker, chargeAbility, chargeTiming)
			castReason = "防御冲锋"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
	end
	if
		#enemyHeroes > 0
		and not bot:IsMagicImmune()
		and not bot:IsInvulnerable()
		and not bot:HasModifier("modifier_item_lotus_orb_active")
		and not bot:HasModifier("modifier_antimage_spell_shield")
		and (Fu.IsGoingOnSomeone(bot) or Fu.IsRetreating(bot))
	then
		local closeEnemyCount = Fu.GetEnemyCount(bot, 600)
		if bot:IsRooted() then
			castReason = "解缠绕"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
		if
			bot:IsSilenced()
			and not Usage.IsDoomed(bot)
			and bot:GetMana() > 100
			and not bot:HasModifier("modifier_item_mask_of_madness_berserk")
			and closeEnemyCount >= 2
		then
			castReason = "解沉默"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
		-- (#134) by time to impact (was: any spell projectile within 350).
		if closeEnemyCount >= 1 then
			local projectile, timing =
				Usage.TimedTrackingProjectile(item, bot, Fu.FindNotAttackProjectileIncoming, 2000)
			if projectile ~= nil then
				pcall(Usage.LogDodge, item, bot, "projectile", projectile, nil, nil, timing)
				castReason = "防御弹道"
				return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
			end
		end
		if Fu.IsWillBeCastUnitTargetSpell(bot, radius) and closeEnemyCount >= 1 then
			pcall(Usage.LogDodge, item, bot, "will-cast", nil, Fu.FindWillBeCastUnitTargetSpell(bot, radius))
			castReason = "防御指向技能"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
		if Fu.IsWillBeCastPointSpell(bot, radius) and closeEnemyCount >= 1 then
			pcall(Usage.LogDodge, item, bot, "will-cast", nil, Fu.FindWillBeCastPointSpell(bot, radius))
			castReason = "防御地点技能"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
		if Fu.GetEnemyCount(bot, 800) >= 3 then
			castReason = "先开BKB切入"
			return BOT_ACTION_DESIRE_HIGH, bot, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_blade_mail"] = function(item)
	local radius = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	if Fu.IsNotAttackProjectileIncoming(bot, 366) and #enemyHeroes >= 1 then
		hEffectTarget = bot
		castReason = "反弹弹道"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	for _, enemy in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and enemy:GetAttackTarget() == bot
			and (bot:WasRecentlyDamagedByHero(enemy, 5.0) or Fu.IsAttackProjectileIncoming(bot, 1000))
		then
			hEffectTarget = enemy
			castReason = "反弹敌人伤害:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- [SHy-ITEM] blink-initiate / blink-hold (#9): the Blink onto a fight target 500-1200 away, and the times it
-- was held back (fewer allies than enemies near the target, or the fight looks lost). The next game shows
-- whether Blink carriers (Meepo, Night Stalker, ...) jump in and their stun / Poof follows. Each kind prints at
-- most once per `wait` seconds per bot.
function Usage.LogBlinkInitiate(what, wait, allyCount, enemyCount, stronger)
	local now = DotaTime()
	bot._blinkLogAt = bot._blinkLogAt or {}
	if now < (bot._blinkLogAt[what] or -999) then
		return
	end
	bot._blinkLogAt[what] = now + wait
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s %s target=%s dist=%.0f allies=%d enemies=%d stronger=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			what,
			(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
			GetUnitToUnitDistance(bot, botTarget),
			allyCount,
			enemyCount,
			tostring(stronger)
		)
	)
end
-- Blink escape before the hits, retreat-home and travel blinks (#414); the pure rules are in blink_rules.lua.
Usage.BlinkRules = require(GetScriptDirectory() .. "/lib/systems/blink_rules")
-- Area initiators open into packed enemies when allies can follow (#228, the blink-hold branch below).
Usage.AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
Usage.BLINK_ITEMS = {
	item_blink = true,
	item_overwhelming_blink = true,
	item_swift_blink = true,
	item_arcane_blink = true,
}
-- Seconds since an enemy hero damaged the bot when within the Blink damage lock (3s, datafeed item_id=1
-- blink_damage_cooldown), else nil. Roshan's damage also locks Blink; WasRecentlyDamagedByAnyHero does not see it
-- (unverified whether Blink then shows the lock as its cooldown).
function Usage.BlinkDamagedSecs()
	if not bot:WasRecentlyDamagedByAnyHero(Usage.BlinkRules.DAMAGE_LOCK) then
		return nil
	end
	local ok, secs = pcall(bot.TimeSinceDamagedByAnyHero, bot)
	if not ok or type(secs) ~= "number" or secs < 0 or secs > Usage.BlinkRules.DAMAGE_LOCK then
		return 0
	end
	return secs
end
-- Where the escape goes: our Ancient while far from home (as the old retreat branch), the fountain near it.
function Usage.BlinkHome()
	if bot:DistanceFromFountain() > 2500 then
		return GetAncient(GetTeam()):GetLocation()
	end
	return Fu.GetTeamFountain()
end
-- The retreat mode republishes its final desire every think (mode_retreat_generic.lua bot._retreatFinalDesire), so
-- a 0.98 that loses to the attack mode is gone on the next think. Latch it when seen at 0.9 or more; called first in
-- ItemUsageThink (before the gates that skip a frame while casting) and by BlinkEscapeState.
function Usage.BlinkSampleWantOut()
	local last = bot._retreatFinalDesire
	if
		last ~= nil
		and last.d ~= nil
		and last.d >= Usage.BlinkRules.ESCAPE_DESIRE
		and DotaTime() - (last.t or -999) <= 0.5
	then
		local latch = bot._blinkWantOut
		if latch == nil then
			latch = {}
			bot._blinkWantOut = latch
		end
		latch.d, latch.t = last.d, last.t
	end
end
-- What the escape rule reads (BlinkRules.EscapeWhy) and the visible enemy heroes within the Blink range
-- ({ x =, y = }), or nil when no retreat signal is on (the cheap reads first: this runs in the item think).
-- Signals: the latched retreat desire of 0.9+ (up to 1s old), the outnumbered leave hold (bot._outnumberedLeaveUntil,
-- nil where the retreat rule has none), the active retreat mode, and a live retreat desire that goes home.
function Usage.BlinkEscapeState()
	local Rules = Usage.BlinkRules
	local now = DotaTime()
	Usage.BlinkSampleWantOut()
	local last = bot._retreatFinalDesire
	local liveDesire = nil
	if last ~= nil and last.d ~= nil and now - (last.t or -999) <= Rules.MAX_AGE then
		liveDesire = last.d
	end
	local latch = bot._blinkWantOut
	local desire, age = nil, nil
	if latch ~= nil then
		desire, age = latch.d, now - latch.t
	end
	local wantOut = desire ~= nil and age <= Rules.MAX_AGE
	local leaveHold = now < (bot._outnumberedLeaveUntil or -1)
	local retreating = Fu.IsRetreating(bot)
	local activeDesire = bot:GetActiveModeDesire()
	local signal = leaveHold or retreating or wantOut or Rules.GoingHome(false, liveDesire, activeDesire)
	if not signal then
		return nil
	end
	local here = bot:GetLocation()
	local points, closing = {}, {}
	for _, enemy in pairs(bot:GetNearbyHeroes(Rules.ENEMY_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local loc = enemy:GetLocation()
			local nextLoc = enemy:GetExtrapolatedLocation(0.5)
			points[#points + 1] = { x = loc.x, y = loc.y }
			closing[#closing + 1] = {
				d = GetUnitToLocationDistance(bot, loc),
				dNext = nextLoc ~= nil and GetUnitToLocationDistance(bot, nextLoc) or nil,
			}
		end
	end
	return {
		desire = desire,
		desireAge = age,
		liveDesire = liveDesire,
		activeDesire = activeDesire,
		leaveHold = leaveHold,
		retreating = retreating,
		enemies = #points,
		closing = Rules.Closing(closing),
		hp = Fu.GetHP(bot),
		fountainDist = bot:DistanceFromFountain(),
		x = here.x,
		y = here.y,
	},
		points
end
-- [SHy-ITEM] blink-escape / blink-escape-skip / blink-travel, at most once a second per kind, and a skip line only
-- when its reason changes or every 3s.
function Usage.LogBlink(kind, key, text)
	local now = DotaTime()
	bot._blinkEscLog = bot._blinkEscLog or {}
	local entry = bot._blinkEscLog[kind]
	if entry ~= nil and now < entry.at + 1 then
		return
	end
	if entry ~= nil and kind == "skip" and key == entry.key and now < entry.at + 3 then
		return
	end
	bot._blinkEscLog[kind] = { at = now, key = key }
	pcall(
		print,
		string.format("[SHy-ITEM] t=%.0f %s %s", now, (string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")), text)
	)
end
function Usage.LogBlinkSkip(skip, escapeWhy, secs, s)
	Usage.LogBlink(
		"skip",
		skip .. escapeWhy,
		string.format(
			"blink-escape-skip why=%s for=%s secs=%.1f hp=%.2f enemies=%d mode=%d fountainDist=%d",
			skip,
			escapeWhy,
			secs or 0,
			s.hp,
			s.enemies,
			bot:GetActiveMode() or -1,
			math.floor(s.fountainDist)
		)
	)
end
-- A wanted escape Blink that can't go out (dispatcher: item not ready; the consider: rooted). Evaluated at most
-- twice a second per bot.
function Usage.BlinkSkipCheck(item, rooted)
	local now = DotaTime()
	if now < (bot._blinkSkipCheckAt or -1) then
		return
	end
	bot._blinkSkipCheckAt = now + 0.5
	local s = Usage.BlinkEscapeState()
	if s == nil then
		return
	end
	local why = Usage.BlinkRules.EscapeWhy(s)
	if why == nil then
		return
	end
	local cooldown = item ~= nil and not item:IsNull() and item:GetCooldownTimeRemaining() or 0
	local skip, secs = Usage.BlinkRules.SkipWhy({
		rooted = rooted,
		leashed = Fu.LeashWhy(bot) ~= nil,
		damagedSecs = Usage.BlinkDamagedSecs(),
		cooldown = type(cooldown) == "number" and cooldown or 0,
	})
	Usage.LogBlinkSkip(skip or "not-ready", why, secs, s)
end
-- The escape (#414): out before the hits when the retreat rule wants out and enemy heroes close in, even while
-- another mode is active (live game 7132d75, t=1696-1705: Bex at full HP, retreat desire 0.98, attack mode active,
-- no Blink, hit from t=1709 when the damage lock held it), and home when hurt and alone (t=1716: 3% HP, no enemy in
-- sight, 4751 from the fountain, walked). Returns desire, location.
function Usage.BlinkEscape(castRange)
	local Rules = Usage.BlinkRules
	local s, points = Usage.BlinkEscapeState()
	if s == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	local why = Rules.EscapeWhy(s)
	if why == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	local skip, secs = Rules.SkipWhy({
		leashed = Fu.LeashWhy(bot) ~= nil,
		damagedSecs = Usage.BlinkDamagedSecs(),
	})
	if skip ~= nil then
		Usage.LogBlinkSkip(skip, why, secs, s)
		return BOT_ACTION_DESIRE_NONE
	end
	local home = Usage.BlinkHome()
	local z = bot:GetLocation().z
	local x, y, angle, range = Rules.EscapePoint(s.x, s.y, home.x, home.y, castRange - 1, points, function(px, py)
		return IsLocationPassable(Vector(px, py, z))
	end)
	if x == nil then
		Usage.LogBlinkSkip("not-safe-point", why, 0, s)
		return BOT_ACTION_DESIRE_NONE
	end
	Usage.LogBlink(
		"escape",
		why,
		string.format(
			"blink-escape cast=yes why=%s hp=%.2f enemies=%d mode=%d desire=%.2f age=%.1f point=%d,%d angle=%d range=%d fountainDist=%d",
			why,
			s.hp,
			s.enemies,
			bot:GetActiveMode() or -1,
			s.desire or -1,
			s.desireAge ~= nil and math.min(s.desireAge, 99) or -1,
			math.floor(x),
			math.floor(y),
			angle,
			range,
			math.floor(s.fountainDist)
		)
	)
	return BOT_ACTION_DESIRE_HIGH, Vector(x, y, z)
end
-- The farthest of our T3 towers from our Ancient, kept once all three were read (the base ring), or nil.
function Usage.BlinkRingDist()
	if Usage._blinkRingDist ~= nil then
		return Usage._blinkRingDist
	end
	local ancient = GetAncient(GetTeam())
	if ancient == nil then
		return nil
	end
	local best, count = nil, 0
	for _, towerId in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3 }) do
		local tower = GetTower(GetTeam(), towerId)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local dist = GetUnitToUnitDistance(tower, ancient)
			best = math.max(best or 0, dist)
			count = count + 1
		end
	end
	if count == 3 then
		Usage._blinkRingDist = best
	end
	return best
end
-- The travel blink (#414, maintainer: "it is safe to blink when bots are in safe zone like high ground"): walking
-- home inside our base with no enemy hero seen near for 5s, blink toward the fountain so the 15s cooldown is back
-- before the next fight. Never outside the base. Returns desire, location.
function Usage.BlinkTravel(castRange)
	local Rules = Usage.BlinkRules
	local now = DotaTime()
	if now < (bot._blinkTravelAt or -999) + Rules.COOLDOWN then
		return BOT_ACTION_DESIRE_NONE
	end
	local fountainDist = bot:DistanceFromFountain()
	if fountainDist <= Rules.FOUNTAIN_MIN + Rules.TRAVEL_MIN_SAVED then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Going home: the retreat mode is active (or its live desire leads the active mode's), and moving toward the
	-- fountain.
	local last = bot._retreatFinalDesire
	local liveDesire = last ~= nil and now - (last.t or -999) <= Rules.MAX_AGE and last.d or nil
	if not Rules.GoingHome(Fu.IsRetreating(bot), liveDesire, bot:GetActiveModeDesire()) then
		return BOT_ACTION_DESIRE_NONE
	end
	local hp, mp = Fu.GetHP(bot), Fu.GetMP(bot)
	local here = bot:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local velocity = bot:GetVelocity()
	local heading = velocity ~= nil and Rules.Heading(here.x, here.y, velocity.x, velocity.y, fountain.x, fountain.y)
	local ancient = GetAncient(GetTeam())
	local ancientDist = ancient ~= nil and GetUnitToUnitDistance(bot, ancient) or 99999
	local ring = Usage.BlinkRingDist()
	local inBase = Rules.InBase(ancientDist, ring)
	if not inBase or not heading then
		return BOT_ACTION_DESIRE_NONE
	end
	local seen = Fu.GetLastSeenEnemiesNearLoc(here, Rules.TRAVEL_SEEN_RADIUS) or {}
	local dist = Rules.TravelDistance(fountainDist, castRange - 1)
	local ok = Rules.Travel({ inBase = inBase, headingHome = heading, seenNear = #seen, saved = dist })
	if not ok then
		return BOT_ACTION_DESIRE_NONE
	end
	local point = Fu.GetLocationTowardDistanceLocation(bot, fountain, dist)
	if not IsLocationPassable(point) then
		return BOT_ACTION_DESIRE_NONE
	end
	bot._blinkTravelAt = now
	Usage.LogBlink(
		"travel",
		"travel",
		string.format(
			"blink-travel dist=%d saved=%d fountainDist=%d ancientDist=%d ring=%d hp=%.2f mp=%.2f",
			math.floor(dist),
			math.floor(dist),
			math.floor(fountainDist),
			math.floor(ancientDist),
			math.floor(ring or -1),
			hp,
			mp
		)
	)
	return BOT_ACTION_DESIRE_HIGH, point
end
Usage.ConsiderItemDesire["item_blink"] = function(item)
	-- detail=blink.* (#52, game 129: Bex 316 ms per 5 min, the dearest item rule): the time of each step, up to the
	-- step that returns. Timing only.
	local perfAt = PerfParts.Clock()
	local castRange = 1200
	if item:GetName() == "item_arcane_blink" then
		castRange = 1400
	end
	castRange = castRange + castRangeBonus
	if Fu.HasItemInInventory("item_magnifying_monocle") then
		castRange = castRange + 100
	end
	if Fu.HasItemInInventory("item_enhancement_keen_eyed") then
		if DotaTime() >= (Fu.IsModeTurbo() and 7.5 * 60 or 15 * 60) then
			castRange = castRange + 125
		elseif DotaTime() >= (Fu.IsModeTurbo() and 12.5 * 60 or 25 * 60) then
			castRange = castRange + 135
		end
	end
	if Fu.HasItemInInventory("item_enhancement_mystical") then
		if DotaTime() >= (Fu.IsModeTurbo() and 17.5 * 60 or 35 * 60) then
			castRange = castRange + 100
		end
	end
	if Fu.HasItemInInventory("item_enhancement_boundless") then
		if DotaTime() >= (Fu.IsModeTurbo() and 30 * 60 or 60 * 60) then
			castRange = castRange + 350
		end
	end
	local heroName = bot:GetUnitName()
	-- #348: a leash (Dream Coil, Pounce) blocks Blink like a root: the engine refuses it "while rooted" (live game
	-- 3f2b3ab), though IsRooted() reads false (Fu.RootedOrLeashedWhy, bots/lib/systems/leash_rules.lua).
	local blockedWhy = Fu.RootedOrLeashedWhy(bot)
	if blockedWhy ~= nil or bot:HasModifier("modifier_nyx_assassin_vendetta") then
		if blockedWhy ~= nil then
			Usage.BlinkSkipCheck(item, blockedWhy == "rooted")
		end
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.IsStuck(bot) then
		local retreatLocation =
			Fu.GetLocationTowardDistanceLocation(bot, GetAncient(GetTeam()):GetLocation(), castRange)
		return BOT_ACTION_DESIRE_HIGH, retreatLocation, "ground", nil
	end
	local attackingAllies = bot:GetNearbyHeroes(800, false, BOT_MODE_ATTACK)
	-- Alchemist holding a brew (#34; bots/heroes/hero_alchemist.lua refreshes the field while brewing): a retreat blink
	-- carries it away from every target and it blows up on him (game 063, 34:20, blink at 0.7s brewed).
	local brewHold = bot._alchBrewingUntil ~= nil and DotaTime() < bot._alchBrewingUntil
	if brewHold and Fu.IsRetreating(bot) and DotaTime() >= (bot._alchBlinkHoldLogAt or -999) then
		bot._alchBlinkHoldLogAt = DotaTime() + 3
		pcall(print, string.format("[SHy-ALCHEMIST] t=%.0f concoction hold cast=item_blink why=retreat", DotaTime()))
	end
	if
		not brewHold
		and Fu.IsRetreating(bot)
		and not Fu.IsRealInvisible(bot)
		and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE
	then
		local blinkLocation = Fu.GetLocationTowardDistanceLocation(bot, GetAncient(GetTeam()):GetLocation(), castRange)
		local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
		if
			bot:DistanceFromFountain() > 900
			and IsLocationPassable(blinkLocation)
			and (#attackingAllies <= 1 or bot:GetActiveModeDesire() > BOT_MODE_DESIRE_VERYHIGH * 0.9)
			and nInRangeEnemy ~= nil
			and #nInRangeEnemy >= 1
		then
			return BOT_ACTION_DESIRE_HIGH, blinkLocation, "ground", nil
		end
	end
	perfAt = PerfParts.DetailSince("blink.retreat", perfAt)
	attackingAllies = bot:GetNearbyHeroes(1600, false, BOT_MODE_ATTACK)
	-- (#414) The escape before the hits and the retreat-home blink (any active mode), then the travel blink in base.
	if not brewHold and not Fu.IsRealInvisible(bot) then
		local escapeDesire, escapeLocation = Usage.BlinkEscape(castRange)
		if escapeDesire > 0 then
			return escapeDesire, escapeLocation, "ground", nil
		end
		local travelDesire, travelLocation = Usage.BlinkTravel(castRange)
		if travelDesire > 0 then
			return travelDesire, travelLocation, "ground", nil
		end
	end
	if
		#attackingAllies <= 1
		and (botTarget == nil or not botTarget:IsHero())
		and Fu.IsFarming(bot)
		and not bot:WasRecentlyDamagedByAnyHero(3.1)
		and not Fu.IsPushing(bot)
		and not Fu.IsDefending(bot)
	then
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, 500, 0, 0)
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(1600, true)
		local nInRangeEnemy = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, 1600)
		if
			enemyLaneCreeps ~= nil
			and #enemyLaneCreeps >= 4
			and nInRangeEnemy ~= nil
			and #nInRangeEnemy == 0
			and aoeLocation.count >= 4
		then
			local creepCenter = Fu.GetCenterOfUnits(enemyLaneCreeps)
			local creepDistance = GetUnitToLocationDistance(bot, creepCenter)
			local beyondCreepsLocation = Fu.GetLocationTowardDistanceLocation(bot, creepCenter, creepDistance + 550)
			local blinkLocation = Fu.GetLocationTowardDistanceLocation(bot, creepCenter, creepDistance - 300)
			if creepDistance > castRange then
				blinkLocation = Fu.GetLocationTowardDistanceLocation(bot, creepCenter, castRange)
			end
			if
				IsLocationPassable(blinkLocation)
				and GetUnitToLocationDistance(bot, blinkLocation) > 600
				and IsLocationVisible(beyondCreepsLocation)
				and not Fu.IsLocHaveTower(700, true, blinkLocation)
			then
				return BOT_ACTION_DESIRE_HIGH, blinkLocation, "ground", nil
			end
		end
	end
	perfAt = PerfParts.DetailSince("blink.farm", perfAt)
	-- (#134) A dangerous skillshot about to hit: Blink to the side of its line (a Blink toward base can stay on the
	-- line, the shot usually flies that way), on the side of our base, plus the part of the way home along it.
	do
		local threat, timing = Usage.LinearThreat(item, bot, "blink")
		if threat ~= nil then
			local DodgeRules = Fu.DodgeRules
			local home = GetAncient(GetTeam()):GetLocation()
			local here = bot:GetLocation()
			local sideDist = math.min(castRange - 1, 500)
			local x, y = DodgeRules.SideStep(threat.vx, threat.vy, here.x, here.y, sideDist, home.x, home.y, 600)
			local blinkLocation = Vector(x, y, here.z)
			if not IsLocationPassable(blinkLocation) then
				x, y = DodgeRules.SideStep(threat.vx, threat.vy, here.x, here.y, -sideDist, home.x, home.y, 600)
				blinkLocation = Vector(x, y, here.z)
			end
			if IsLocationPassable(blinkLocation) then
				pcall(Usage.LogDodge, item, bot, threat.spec.why, threat.projectile, nil, nil, timing)
				return BOT_ACTION_DESIRE_HIGH, blinkLocation, "ground", nil
			end
		end
	end
	-- (#134) by time to impact (was: any dodgeable spell projectile within 1200).
	if botTarget == nil or not botTarget:IsHero() or not Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 100) then
		local projectile, timing = Usage.TimedTrackingProjectile(item, bot, Fu.FindProjectileIncoming, 2000)
		if projectile ~= nil then
			pcall(Usage.LogDodge, item, bot, "projectile", projectile, nil, nil, timing)
			local retreatLocation = Fu.GetLocationTowardDistanceLocation(bot, GetAncient(GetTeam()):GetLocation(), 1199)
			return BOT_ACTION_DESIRE_HIGH, retreatLocation, "ground", nil
		end
	end
	perfAt = PerfParts.DetailSince("blink.dodge", perfAt)
	if Fu.IsGoingOnSomeone(bot) then
		if
			bot.shouldBlink ~= nil
			and bot.shouldBlink
			and (
				heroName == "npc_dota_hero_batrider"
				or heroName == "npc_dota_hero_beastmaster"
				or heroName == "npc_dota_hero_dark_seer"
				or heroName == "npc_dota_hero_earthshaker"
				or heroName == "npc_dota_hero_magnataur"
				or heroName == "npc_dota_hero_rubick"
				or heroName == "npc_dota_hero_tiny"
				or heroName == "npc_dota_hero_treant"
			)
		then
			return BOT_ACTION_DESIRE_NONE
		end
		if heroName == "npc_dota_hero_nevermore" then
			local requiem = bot:GetAbilityByName("nevermore_requiem")
			if Fu.CanCastAbility(requiem) then
				return BOT_ACTION_DESIRE_NONE
			end
		end
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.CanBeAttacked(botTarget)
			and not Fu.IsInRange(bot, botTarget, 500)
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
		then
			local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1200)
			local weAreStronger = Fu.WeAreStronger(bot, 1200)
			local enemyCountNearTarget = 0
			for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
				if IsHeroAlive(playerId) then
					local lastSeenInfo = GetHeroLastSeenInfo(playerId)
					if lastSeenInfo ~= nil then
						local lastSeen = lastSeenInfo[1]
						if
							lastSeen ~= nil
							and lastSeen.time_since_seen < 3.0
							and GetUnitToLocationDistance(botTarget, lastSeen.location) <= 1200
						then
							enemyCountNearTarget = enemyCountNearTarget + 1
						end
					end
				end
			end
			-- A hero file may veto the initiate (bot._blinkInitiateGate, #406 Bex: only with the Mass up and its gate open).
			if
				#alliesNearTarget >= enemyCountNearTarget
				and weAreStronger
				and (bot._blinkInitiateGate == nil or bot._blinkInitiateGate(botTarget))
			then
				local blinkDistance = Min(castRange, GetUnitToUnitDistance(bot, botTarget))
				local blinkLocation = Fu.GetUnitTowardDistanceLocation(bot, botTarget, blinkDistance)
					+ RandomVector(150)
				if IsLocationPassable(blinkLocation) then
					Usage.LogBlinkInitiate("blink-initiate", 3, #alliesNearTarget, enemyCountNearTarget, weAreStronger)
					return BOT_ACTION_DESIRE_HIGH, blinkLocation, "ground", nil
				end
			else
				-- (#228) An area initiator may still go in: 3+ enemy heroes in its spell's radius at the spot and 2+
				-- allies who can follow within 3.5s (AreaOpen.BlinkOpen; [SHy-AREAOPEN] open via=blink).
				local areaDesire, areaLocation = Usage.AreaOpen.BlinkOpen(bot, castRange, botTarget)
				if areaDesire > 0 then
					return areaDesire, areaLocation, "ground", nil
				end
				Usage.LogBlinkInitiate("blink-hold", 10, #alliesNearTarget, enemyCountNearTarget, weAreStronger)
			end
		end
	end
	if Fu.IsDoingTormentor(bot) and not Fu.IsRealInvisible(bot) then
		local tormentorLocation = Fu.GetTormentorLocation(GetTeam())
		if GetUnitToLocationDistance(bot, tormentorLocation) > 2000 then
			local blinkLocation = Fu.VectorTowards(bot:GetLocation(), tormentorLocation, castRange)
			local nInRangeEnemy = Fu.GetEnemiesNearLoc(blinkLocation, 1200)
			if IsLocationPassable(blinkLocation) and #nInRangeEnemy == 0 then
				return BOT_ACTION_DESIRE_HIGH, blinkLocation, "ground", nil
			end
		end
	end
	PerfParts.DetailSince("blink.initiate", perfAt)
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_overwhelming_blink"] = function(item)
	return Usage.ConsiderItemDesire["item_blink"](item)
end
Usage.ConsiderItemDesire["item_swift_blink"] = function(item)
	return Usage.ConsiderItemDesire["item_blink"](item)
end
Usage.ConsiderItemDesire["item_arcane_blink"] = function(item)
	return Usage.ConsiderItemDesire["item_blink"](item)
end
Usage.ConsiderItemDesire["item_cheese"] = function(item)
	if bot:DistanceFromFountain() < 1200 then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local missingHealth = bot:GetMaxHealth() - bot:GetHealth()
	local hpRatio = bot:GetHealth() / bot:GetMaxHealth()
	local missingMana = bot:GetMaxMana() - bot:GetMana()
	local mpRatio = Fu.GetMP(bot)
	if
		missingHealth > 2500 and missingMana > 1500
		or missingHealth > 2000 and missingHealth + missingMana > 3000
		or hpRatio < 0.4 and mpRatio < 0.4
		or hpRatio < 0.2
		or mpRatio < 0.06
	then
		if Fu.IsGoingOnSomeone(bot) then
			if
				Fu.IsValidHero(botTarget)
				and Fu.IsInRange(bot, botTarget, 2000)
				and Fu.CanCastOnMagicImmune(botTarget)
			then
				hEffectTarget = bot
				castReason = "进攻"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(4.0) then
			hEffectTarget = bot
			castReason = "撤退"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Bloodstone's Bloodpact (Valve data: spell lifesteal 20% -> 60% for 5s, no mana, 35s cooldown).
-- Worth it only when he is hurt and about to cast: HP below 60%, an enemy hero within 900, and
-- at least one spell ready with the mana for it (one that costs mana or deals damage; many
-- spells report 0 ability damage), while fighting, chasing or under fire
-- (or at Roshan / Tormentor). It used to go on every engage and team fight at any HP, and was
-- often on cooldown by the time the hero was low.
local function SpellReadyToCast()
	for slot = 0, 5 do
		local ability = bot:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() and ability:IsTrained() and not ability:IsHidden() then
			local okP, passive = pcall(function()
				return ability:IsPassive()
			end)
			local okT, toggle = pcall(function()
				return ability:IsToggle()
			end)
			if
				not (okP and passive)
				and not (okT and toggle)
				and ability:IsFullyCastable()
				and ability:GetManaCost() <= bot:GetMana()
				and (ability:GetManaCost() > 0 or (ability:GetAbilityDamage() or 0) > 0)
			then
				return true
			end
		end
	end
	return false
end
-- A damaging spell ready (mana, castable) with an enemy hero inside its reach. Damage is read
-- from the ability damage or the usual damage values (many spells report 0 ability damage);
-- reach is the cast range, or the radius for a no-target spell.
local DAMAGE_KEYS =
	{ "damage", "aoe_damage", "impale_damage", "damage_per_second", "burn_damage", "tick_damage", "max_damage" }
local function DamagingSpellOnEnemy(foes)
	for slot = 0, 5 do
		local ability = bot:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() and ability:IsTrained() and not ability:IsHidden() then
			local okP, passive = pcall(function()
				return ability:IsPassive()
			end)
			if not (okP and passive) and ability:IsFullyCastable() and ability:GetManaCost() <= bot:GetMana() then
				local dmg = ability:GetAbilityDamage() or 0
				if dmg <= 0 then
					for _, key in ipairs(DAMAGE_KEYS) do
						local okV, value = pcall(function()
							return ability:GetSpecialValueFloat(key)
						end)
						if okV and type(value) == "number" and value > 0 then
							dmg = value
							break
						end
					end
				end
				if dmg > 0 then
					local reach = ability:GetCastRange()
					if reach == nil or reach <= 0 then
						local okR, rad = pcall(function()
							return ability:GetSpecialValueInt("radius")
						end)
						reach = (okR and type(rad) == "number" and rad > 0) and rad or 300
					end
					for _, enemy in pairs(foes) do
						if Fu.IsValidHero(enemy) and GetUnitToUnitDistance(bot, enemy) <= reach + 50 then
							return true
						end
					end
				end
			end
		end
	end
	return false
end
Usage.ConsiderItemDesire["item_bloodstone"] = function(item)
	local castType = "none"
	if bot:IsSilenced() or bot:HasModifier("modifier_item_bloodstone_active") then
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.GetHP(bot) >= 0.6 then
		return BOT_ACTION_DESIRE_NONE
	end
	local objective = Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot)
	local foes = Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE) or {}
	if #foes == 0 and not objective then
		return BOT_ACTION_DESIRE_NONE
	end
	local fighting = Fu.IsInTeamFight(bot, 1200)
		or Fu.IsGoingOnSomeone(bot)
		or bot:WasRecentlyDamagedByAnyHero(2)
		or objective
	-- Running away: only with a damaging spell that can reach an enemy now. Bloodpact heals only
	-- from spell damage, so an escape that hits nothing (Leap, Blink, Sinister Gaze) wastes it.
	local spellOk
	if Fu.IsRetreating(bot) then
		spellOk = DamagingSpellOnEnemy(foes)
	else
		spellOk = SpellReadyToCast()
	end
	if fighting and spellOk then
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s bloodstone hp=%.2f foes=%d",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				Fu.GetHP(bot),
				#foes
			)
		)
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Bloodstone: spell lifesteal while low"
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_bloodthorn"] = function(item)
	return Usage.ConsiderItemDesire["item_orchid"](item)
end
Usage.ConsiderItemDesire["item_bottle"] = function(item)
	if item:GetCurrentCharges() == 0 or bot:HasModifier("modifier_bottle_regeneration") then
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.HasDamageOverTimeDebuff(bot) then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local missingMana = bot:GetMaxMana() - bot:GetMana()
	local missingHealth = bot:OriginalGetMaxHealth() - bot:OriginalGetHealth()
	if bot:HasModifier("modifier_fountain_aura") then
		hEffectTarget = bot
		castReason = "在泉水里喝"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if not bot:WasRecentlyDamagedByAnyHero(3.0) then
		if missingHealth > 150 and missingMana > 90 then
			hEffectTarget = bot
			castReason = "补血补篮"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if missingHealth > 500 and Fu.GetHP(bot) < 0.5 then
			hEffectTarget = bot
			castReason = "只补血"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if missingMana > 280 and Fu.GetMP(bot) < 0.4 then
			hEffectTarget = bot
			castReason = "只补篮"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_clarity"] = function(item)
	if bot:DistanceFromFountain() < 2000 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	if
		Fu.GetMP(bot) < 0.4
		and not bot:HasModifier("modifier_clarity_potion")
		and #enemyHeroes == 0
		and not bot:WasRecentlyDamagedByAnyHero(4.0)
	then
		hEffectTarget = bot
		castReason = "净化自己"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if #enemyHeroes == 0 then
		local allyHeroes = Fu.GetNearbyHeroes(bot, 600, false, BOT_MODE_NONE)
		local bestAlly = nil
		local lowestMana = 99999
		for _, ally in pairs(allyHeroes) do
			if
				Fu.IsValid(ally)
				and ally ~= bot
				and not ally:IsIllusion()
				and not ally:IsChanneling()
				and not ally:HasModifier("modifier_clarity_potion")
				and not ally:WasRecentlyDamagedByAnyHero(4.0)
				and ally:GetMaxMana() - ally:GetMana() > 350
			then
				if ally:GetMana() < lowestMana then
					bestAlly = ally
					lowestMana = ally:GetMana()
				end
			end
		end
		if bestAlly ~= nil then
			hEffectTarget = bestAlly
			castReason = "净化队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_crimson_guard"] = function(item)
	if bot:DistanceFromFountain() < 400 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = 1200
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetAllyList(bot, castRange)
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValid(ally)
			and ally:OriginalGetHealth() / ally:OriginalGetMaxHealth() < 0.8
			and ally:WasRecentlyDamagedByAnyHero(2.0)
			and not ally:HasModifier("modifier_item_crimson_guard_nostack")
			and #nearbyEnemies > 0
		then
			hEffectTarget = ally
			castReason = "救救队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local closeEnemies = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
	local enemyTowers = bot:GetNearbyTowers(800, true)
	if #allyHeroes >= 2 and (#closeEnemies + #enemyTowers >= 2 or #closeEnemies >= 2) then
		for _, ally in pairs(allyHeroes) do
			if
				ally:WasRecentlyDamagedByAnyHero(2.0) and not ally:HasModifier("modifier_item_crimson_guard_nostack")
			then
				hEffectTarget = ally
				castReason = "保护队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- A silence only matters when it blocks a spell the hero could use now: a learned, non-passive ability that is
-- off cooldown and affordable. The self-dispel rule (Eul's; Stormcrafter's too until 7.42 made it passive) used to
-- require an intelligence hero, so universal, strength and agility heroes never dispelled a silence (#15). Eul's
-- self-cast is a basic dispel (datafeed, item 100).
function Usage.SilenceBlocksASpell(unit)
	-- Only when a spell is needed now: retreating (escape) or engaging (disable / nuke). A silenced right-clicker
	-- in a calm moment should not Eul himself out of a fight. The silence's remaining time is not checked: it
	-- needs the silence modifier names (many), left for later (#15).
	if not unit:IsSilenced() or not (Fu.IsRetreating(unit) or Fu.IsGoingOnSomeone(unit)) then
		return false
	end
	for slot = 0, 5 do
		local ability = unit:GetAbilityInSlot(slot)
		if
			ability ~= nil
			and not ability:IsNull()
			and ability:GetLevel() > 0
			and not ability:IsPassive()
			and not ability:IsHidden()
			and ability:GetCooldownTimeRemaining() <= 0
			and ability:GetManaCost() <= unit:GetMana()
		then
			if DotaTime() >= (unit._silenceDispelLogAt or -999) then
				unit._silenceDispelLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s silence-dispel-wanted spell=%s",
						DotaTime(),
						(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
						ability:GetName()
					)
				)
			end
			return true
		end
	end
	return false
end
Usage.ConsiderItemDesire["item_cyclone"] = function(item)
	local castRange = 650 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if bot:HasModifier("modifier_nyx_assassin_vendetta") then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Doomed: a self-cyclone is 2.5s invulnerable (Valve data), so it skips ~2 Doom ticks and
	-- any other damage in that window. Used when hurt or under fire.
	if Usage.IsDoomed(bot) and (Fu.GetHP(bot) < 0.5 or bot:WasRecentlyDamagedByAnyHero(1.5)) then
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s cyclone-self why=doom hp=%.2f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				Fu.GetHP(bot)
			)
		)
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "doom"
	end
	if
		Fu.IsValid(botTarget)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Usage.IsWithoutSpellShield(botTarget)
		and Fu.IsInRange(bot, botTarget, castRange + 200)
	then
		if botName == "npc_dota_hero_invoker" and Fu.IsGoingOnSomeone(bot) then
			if Fu.IsValidHero(botTarget) and not Fu.IsSuspiciousIllusion(botTarget) and Fu.GetMP(bot) > 0.5 then
				hEffectTarget = botTarget
				castReason = "预设连招:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if
			botTarget:HasModifier("modifier_invoker_cold_snap_freeze")
			or botTarget:HasModifier("modifier_invoker_cold_snap")
			or botTarget:HasModifier("modifier_invoker_chaos_meteor_burn")
		then
			return BOT_ACTION_DESIRE_NONE
		end
		if
			botTarget:HasModifier("modifier_teleporting")
			or botTarget:HasModifier("modifier_abaddon_borrowed_time")
			or botTarget:HasModifier("modifier_ursa_enrage")
			or botTarget:HasModifier("modifier_item_satanic_unholy")
			or botTarget:IsChanneling()
		then
			hEffectTarget = botTarget
			castReason = "驱散Buff:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if Fu.GetHP(botTarget) > 0.49 and Fu.IsCastingUltimateAbility(botTarget) then
			hEffectTarget = botTarget
			castReason = "打断大招:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if Fu.IsRunning(botTarget) and botTarget:GetCurrentMovementSpeed() > 440 then
			hEffectTarget = botTarget
			castReason = "阻止逃跑:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	-- Puck's own escapes first (Phase Shift, or Jaunt to an orb in flight): game 044, 38:47, she Eul'd herself
	-- with the orb out, landed among 8 enemies and died (#15). hero_puck.lua sets bot._puckEscapeReady.
	if bot._puckEscapeReady and #nearbyEnemies > 0 and not Usage.IsDoomed(bot) and not bot:IsRooted() then
		if DotaTime() >= (bot._puckEulSkipLogAt or -999) then
			bot._puckEulSkipLogAt = DotaTime() + 10
			pcall(print, string.format("[SHy-PUCK] t=%.0f escape-order eul-skip why=own-escape-ready", DotaTime()))
		end
	elseif Fu.CanCastOnNonMagicImmune(bot) and #nearbyEnemies > 0 then
		if Fu.GetHP(bot) < 0.2 and bot:WasRecentlyDamagedByAnyHero(3.0) then
			hEffectTarget = bot
			castReason = "撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if bot:IsRooted() or Usage.SilenceBlocksASpell(bot) and not Usage.IsDoomed(bot) then
			hEffectTarget = bot
			castReason = "解缠绕:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		-- (#134) by time to impact (was: any unit-target spell projectile within 800).
		local projectile, timing = Usage.TimedTrackingProjectile(item, bot, Fu.FindUnitTargetProjectileIncoming, 2000)
		if projectile ~= nil then
			pcall(Usage.LogDodge, item, bot, "projectile", projectile, nil, nil, timing)
			hEffectTarget = bot
			castReason = "防御弹道:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	-- (#134) A dangerous skillshot about to hit: the self-cyclone is invulnerable, the projectile passes. The
	-- caster may stand outside the 1600 the block above needs (Sacred Arrow flies 3000).
	if Fu.CanCastOnNonMagicImmune(bot) then
		local threat, timing = Usage.LinearThreat(item, bot, "cyclone")
		if threat ~= nil then
			pcall(Usage.LogDodge, item, bot, threat.spec.why, threat.projectile, nil, nil, timing)
			hEffectTarget = bot
			castReason = "防御弹道:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		-- #343: Spirit Breaker's charge about to land: the self-cyclone is invulnerable when he arrives. One sample
		-- (game 104 t=1295, on the projectile path above): the charge ended at the cyclone (his charge-end-read
		-- took=0.7 targetDist=192, targetState=invulnerable) and the bash missed (result hit=false).
		local breaker, chargeAbility, chargeTiming = Usage.ChargeThreat(item, bot)
		if breaker ~= nil then
			pcall(Usage.LogDodge, item, bot, "charge", nil, breaker, chargeAbility, chargeTiming)
			hEffectTarget = bot
			castReason = "防御冲锋:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_wind_waker"] = function(item)
	return Usage.ConsiderItemDesire["item_cyclone"](item)
end
Usage.ConsiderItemDesire["item_dagon"] = function(item)
	local castRange = item:GetCastRange() + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange + 100, true, BOT_MODE_NONE)
	local damage = item:GetSpecialValueInt("damage")
	if bot:HasModifier("modifier_nyx_assassin_vendetta") then
		return BOT_ACTION_DESIRE_NONE
	end
	for _, enemy in pairs(enemyHeroes) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Usage.IsWithoutSpellShield(enemy)
			and Fu.CanKillTarget(enemy, damage, DAMAGE_TYPE_MAGICAL)
		then
			hEffectTarget = enemy
			castReason = "击杀:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_dagon_2"] = function(item)
	return Usage.ConsiderItemDesire["item_dagon"](item)
end
Usage.ConsiderItemDesire["item_dagon_3"] = function(item)
	return Usage.ConsiderItemDesire["item_dagon"](item)
end
Usage.ConsiderItemDesire["item_dagon_4"] = function(item)
	return Usage.ConsiderItemDesire["item_dagon"](item)
end
Usage.ConsiderItemDesire["item_dagon_5"] = function(item)
	return Usage.ConsiderItemDesire["item_dagon"](item)
end
Usage.ConsiderItemDesire["item_diffusal_blade"] = function(item)
	local castRange = 630 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if botMode == BOT_MODE_RETREAT then
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValid(enemy)
				and Fu.IsMoving(enemy)
				and Fu.IsInRange(enemy, bot, castRange)
				and bot:WasRecentlyDamagedByHero(enemy, 4.0)
				and enemy:GetCurrentMovementSpeed() > 200
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Usage.IsWithoutSpellShield(enemy)
				and not Fu.IsDisabled(enemy)
			then
				hEffectTarget = enemy
				castReason = "撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsMoving(botTarget)
			and botTarget:GetCurrentMovementSpeed() > 200
			and Fu.IsInRange(botTarget, bot, castRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		Fu.IsValidHero(botTarget)
		and Fu.IsInRange(botTarget, bot, castRange)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Usage.IsWithoutSpellShield(botTarget)
		and not Fu.IsDisabled(botTarget)
		and bot:GetAttackTarget() == botTarget
	then
		hEffectTarget = botTarget
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, "diffusal: in combat"
	end
	local firstEnemy = nearbyEnemies[1]
	if
		Fu.IsValidHero(firstEnemy)
		and Fu.IsInRange(bot, firstEnemy, castRange - 100)
		and Fu.CanCastOnNonMagicImmune(firstEnemy)
		and Usage.IsWithoutSpellShield(firstEnemy)
		and not Fu.IsDisabled(firstEnemy)
		and Fu.IsMoving(firstEnemy)
		and Fu.IsRunning(firstEnemy)
		and firstEnemy:GetCurrentMovementSpeed() > bot:GetCurrentMovementSpeed() * 0.8
	then
		hEffectTarget = firstEnemy
		castReason = "减速:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_enchanted_mango"] = function(item)
	-- #410: a hero without a mana pool (Huskar: GetMaxMana() is 0) has 0 mana, under the 150 below on every think, and
	-- ate each Mango at once for nothing.
	if Fu.HasNoManaPool(bot) then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	-- Game data: Mango restores 100 mana. Also eat it below 30% mana once the 100 fits, so a late-game
	-- pool (Slark, game 036) does not have to fall under 150 first.
	if bot:GetMana() < 150 or Fu.GetMP(bot) < 0.3 and bot:GetMaxMana() - bot:GetMana() >= 100 then
		hEffectTarget = bot
		castReason = "自己吃"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_ethereal_blade"] = function(item)
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
		then
			hEffectTarget = botTarget
			castReason = "进攻" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_faerie_fire"] = function(item)
	if bot:DistanceFromFountain() < 1800 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	-- Retreat (#15, game 102, 20:50): Sniper died retreating from 0.49 to 0.09 HP without it. The rule needed under 90
	-- HP (absolute), one hit from death for any hero past the early game. Faerie Fire restores 85 HP (Valve datafeed
	-- item 237, hp_restore 85, cooldown 5); used under 30% or under 300 HP while a hero hit us in the last 3s.
	-- [SHy-ITEM] t= <hero> faerie-fire use|skip why=retreat|hp hp= hpAbs= slot= : at most every 5s per bot, in a
	-- high-desire retreat when hit and under 50% (shows the item is in the bag; Greater Faerie Fire shares this rule).
	if
		botMode == BOT_MODE_RETREAT
		and bot:GetActiveModeDesire() >= BOT_MODE_DESIRE_HIGH
		and bot:WasRecentlyDamagedByAnyHero(3.0)
	then
		local use = Fu.GetHP(bot) < 0.3 or bot:OriginalGetHealth() < 300
		if (use or Fu.GetHP(bot) < 0.5) and DotaTime() >= (bot._faerieRetreatLogAt or -999) then
			bot._faerieRetreatLogAt = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s faerie-fire %s why=%s item=%s hp=%.2f hpAbs=%d slot=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					use and "use" or "skip",
					use and "retreat" or "hp",
					item:GetName(),
					Fu.GetHP(bot),
					bot:OriginalGetHealth(),
					bot:FindItemSlot(item:GetName())
				)
			)
		end
		if use then
			hEffectTarget = bot
			castReason = "撤退"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		Fu.IsGoingOnSomeone(bot)
		and Fu.GetHP(bot) < 0.3
		and Fu.IsValidHero(botTarget)
		and bot:WasRecentlyDamagedByAnyHero(3.0)
	then
		hEffectTarget = bot
		castReason = "进攻"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if
		DotaTime() > 10 * 60
		and item:GetName() == "item_faerie_fire"
		and bot:GetItemInSlot(6) ~= nil
		and bot:GetMaxHealth() - bot:OriginalGetHealth() > 200
	then
		hEffectTarget = bot
		castReason = "自己吃"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_flask"] = function(item)
	if bot:DistanceFromFountain() < 3000 then
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.HasDamageOverTimeDebuff(bot) then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = 900
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local hpRatio = Fu.GetHP(bot)
	if
		hpRatio < 0.65
		and #enemyHeroes == 0
		and not bot:WasRecentlyDamagedByAnyHero(2.2)
		and not bot:HasModifier("modifier_filler_heal")
		and not bot:HasModifier("modifier_elixer_healing")
		and not bot:HasModifier("modifier_flask_healing")
		and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
	then
		hEffectTarget = bot
		castReason = "自己吃"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), 700)
	local bestAlly = nil
	local lowestHealth = 99999
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValid(ally)
			and ally ~= bot
			and not ally:HasModifier("modifier_filler_heal")
			and not ally:HasModifier("modifier_elixer_healing")
			and not ally:HasModifier("modifier_flask_healing")
			and not ally:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not ally:WasRecentlyDamagedByAnyHero(3.0)
			and not ally:IsIllusion()
			and not ally:IsChanneling()
			and Fu.GetHP(ally) < 0.6
		then
			if ally:OriginalGetHealth() < lowestHealth then
				bestAlly = ally
				lowestHealth = ally:OriginalGetHealth()
			end
		end
	end
	if bestAlly ~= nil and #enemyHeroes == 0 then
		hEffectTarget = bestAlly
		castReason = "给队友贴:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Healing Lotus (item_famango*) — not Lotus Orb. Cannot be sold; use on self or ally (ctrl-click, ~400 range).
-- Pool pickup: supports first, cores low priority. Use: prefer ally if their HP/mana dropped, else self.
-- Late game + full bag: consume (or leave for purchase drop) to free a slot even at high HP/MP.
local function ConsiderHealingLotus(item, label, selfHp, selfMp, allyNeed, fountainDist)
	if bot:DistanceFromFountain() < fountainDist then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "unit"
	local enemies = Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE) or {}
	local hp = Fu.GetHP(bot)
	local mp = bot:GetMaxMana() > 0 and bot:GetMana() / bot:GetMaxMana() or 1
	local isSupport = Fu.GetPosition(bot) >= 4
	-- Only supports (or anyone in real emergency) share/use these liberally.
	local hpGate = isSupport and selfHp or math.max(0.32, selfHp - 0.2)
	local mpGate = isSupport and selfMp or math.max(0.22, selfMp - 0.2)
	local lateGame = (GetGameMode() == GAMEMODE_TURBO or GetGameMode() == 23) and (15 * 60) or (25 * 60)
	local bagFull = Fu.Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0

	-- Ally first when their HP/mana dropped (ctrl+click, range 400).
	local allies = Fu.GetAlliesNearLoc(bot:GetLocation(), 400) or {}
	local bestAlly = nil
	local bestScore = -1
	for _, ally in pairs(allies) do
		if
			Fu.IsValid(ally)
			and ally ~= bot
			and not ally:IsIllusion()
			and not ally:HasModifier("modifier_flask_healing")
			and not ally:HasModifier("modifier_filler_heal")
		then
			local aHp = ally:GetHealth() / math.max(1, ally:GetMaxHealth())
			local aMp = ally:GetMaxMana() > 0 and ally:GetMana() / ally:GetMaxMana() or 1
			local need = aHp < allyNeed or aMp < allyNeed
			local urgent = aHp < 0.4 or (aHp < 0.55 and aMp < 0.35)
			if need or urgent then
				-- Prefer helping even with enemies around if urgent; otherwise wait for calm.
				if urgent or #enemies == 0 then
					local score = (1 - aHp) * 1.2 + (1 - aMp) * 0.7
					if urgent then
						score = score + 0.5
					end
					-- Prefer the neediest ally (cores in a fight are fine targets).
					if Fu.IsCore(ally) then
						score = score + 0.15
					end
					if score > bestScore then
						bestScore = score
						bestAlly = ally
					end
				end
			end
		end
	end
	-- Ally in need beats self top-up (unless we're about to die).
	if bestAlly ~= nil and hp >= 0.28 then
		return BOT_ACTION_DESIRE_HIGH,
			bestAlly,
			castType,
			"Heal ally (" .. label .. "): " .. Fu.Chat.GetNormName(bestAlly)
	end

	-- Emergency self.
	if hp < 0.28 or (hp < 0.4 and mp < 0.25) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Emergency self (" .. label .. ")"
	end
	-- Self when low and no needy ally.
	if
		(hp < hpGate or mp < mpGate)
		and #enemies == 0
		and not bot:WasRecentlyDamagedByAnyHero(2.0)
		and not bot:HasModifier("modifier_flask_healing")
		and not bot:HasModifier("modifier_filler_heal")
	then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Self heal (" .. label .. ")"
	end
	-- Late game, main inventory full: consume to free a slot (cannot sell).
	-- Step 0: if greater famango can still stack (2+ piles), skip consume — purchase path merges.
	if
		DotaTime() >= lateGame
		and bagFull
		and #enemies == 0
		and not bot:WasRecentlyDamagedByAnyHero(2.0)
		and not bot:HasModifier("modifier_flask_healing")
	then
		-- Step 0: leave incomplete greater stacks alone if they can still merge (purchase merges).
		if Fu.Item.CanStackGreaterFamango(bot) then
			return BOT_ACTION_DESIRE_NONE
		end
		if item ~= nil and item:GetName() == "item_greater_famango" then
			local charges = Fu.Item.GetLotusCharges(item)
			local freeName = Fu.Item.FindLotusToFreeSlot(bot)
			-- Prefer consuming a lower-tier / full stack over an incomplete greater pile.
			if
				charges < Fu.Item.GREATER_FAMANGO_MAX_STACK
				and freeName ~= nil
				and freeName ~= "item_greater_famango"
			then
				return BOT_ACTION_DESIRE_NONE
			end
		end
		-- At full HP and mana only when an item waits in the stash or on the courier (game 048 42:00: Puck ate
		-- the lotus she had just taken at full HP and mana).
		local waiting = bot:GetStashValue() > 0 or bot:GetCourierValue() > 0
		-- Not while the backpack has room: the waiting item lands there, and the lotus keeps its heal for later.
		-- Game 058, 27:11: Hoodwink walked to the pool, took a lotus at 90% HP and ate it a second later at 98% HP
		-- and full mana (`use why=free-slot ... waiting=true`) to make room for a Dust on the courier.
		if waiting and hp >= 0.8 and mp >= 0.7 then
			local backpackFree = false
			for slot = 6, 8 do
				if bot:GetItemInSlot(slot) == nil then
					backpackFree = true
					break
				end
			end
			waiting = not backpackFree
		end
		local freeNow = hp >= 0.9 and mp >= 0.85 and waiting or hp < 0.8 or mp < 0.7
		if freeNow and DotaTime() >= (bot._lotusFreeLogAt or -999) then
			bot._lotusFreeLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-LOTUS] t=%.0f %s use why=free-slot item=%s hp=%.2f mp=%.2f waiting=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					label,
					hp,
					mp,
					tostring(waiting)
				)
			)
		end
		if hp >= 0.9 and mp >= 0.85 and waiting then
			return BOT_ACTION_DESIRE_HIGH, bot, castType, "Free slot (" .. label .. ", full)"
		end
		-- Still packed and missing some HP or mana: use it, then the slot opens.
		if hp < 0.8 or mp < 0.7 then
			return BOT_ACTION_DESIRE_MODERATE, bot, castType, "Free slot (" .. label .. ")"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_famango"] = function(item)
	return ConsiderHealingLotus(item, "lotus", 0.72, 0.55, 0.65, 2800)
end
Usage.ConsiderItemDesire["item_great_famango"] = function(item)
	return ConsiderHealingLotus(item, "great lotus", 0.65, 0.45, 0.58, 2800)
end
Usage.ConsiderItemDesire["item_greater_famango"] = function(item)
	return ConsiderHealingLotus(item, "greater lotus", 0.55, 0.35, 0.5, 1000)
end
Usage.ConsiderItemDesire["item_force_staff"] = function(item)
	local castRange = 550 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if bot:HasModifier("modifier_nyx_assassin_vendetta") then
		return BOT_ACTION_DESIRE_NONE
	end
	if bot:HasModifier("modifier_furion_sprout_damage") then
		hEffectTarget = bot
		castReason = "解开先知的树框" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), 600)
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:IsAlive() and Fu.CanCastOnNonMagicImmune(ally) then
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			if
				#enemiesNearAlly >= 1
				and not ally:IsInvisible()
				and ally:GetActiveMode() == BOT_MODE_RETREAT
				and ally:IsFacingLocation(GetAncient(team):GetLocation(), 30)
				and ally:DistanceFromFountain() > 600
				and ally:WasRecentlyDamagedByAnyHero(4.0)
			then
				hEffectTarget = ally
				castReason = "帮队友撤退" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Fu.IsGoingOnSomeone(ally) then
				local allyTarget = Fu.GetProperTarget(ally)
				if
					Fu.IsValidHero(allyTarget)
					and ally:IsFacingLocation(allyTarget:GetLocation(), 15)
					and Fu.CanCastOnNonMagicImmune(allyTarget)
					and GetUnitToUnitDistance(allyTarget, ally) > ally:GetAttackRange() + 50
					and GetUnitToUnitDistance(allyTarget, ally) < ally:GetAttackRange() + 700
					and not allyTarget:IsFacingLocation(ally:GetLocation(), 40)
					and Fu.GetEnemyCount(ally, 1600) <= 3
				then
					hEffectTarget = ally
					castReason = "帮队友进攻" .. Fu.Chat.GetNormName(hEffectTarget)
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
			if Fu.IsStuck(ally) or ally:HasModifier("modifier_furion_sprout_damage") then
				hEffectTarget = ally
				castReason = "队友卡地形了" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	for _, ally in pairs(allyHeroes) do
		if
			ally ~= nil
			and ally:IsAlive()
			and ally:GetUnitName() == "npc_dota_hero_crystal_maiden"
			and Fu.CanCastOnNonMagicImmune(ally)
			and (ally:IsInvisible() or ally:GetHealth() / ally:GetMaxHealth() > 0.8)
			and (ally:IsChanneling() and not ally:HasModifier("modifier_teleporting"))
		then
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			for _, enemy in pairs(enemiesNearAlly) do
				if
					enemy ~= nil
					and enemy:IsAlive()
					and Fu.CanCastOnNonMagicImmune(enemy)
					and GetUnitToUnitDistance(enemy, ally) > 835
					and ally:IsFacingLocation(enemy:GetLocation(), 30)
				then
					hEffectTarget = ally
					castReason = "推冰女"
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	if bot:DistanceFromFountain() < 2600 then
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnMagicImmune(enemy)
				and enemy:IsFacingLocation(GetAncient(team):GetLocation(), 40)
				and GetUnitToLocationDistance(enemy, GetAncient(team):GetLocation()) < 1200
			then
				hEffectTarget = enemy
				castReason = "推人入泉" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) and #allyHeroes >= 2 then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
		then
			local allyCenter = Fu.GetCenterOfUnits(allyHeroes)
			if botTarget:IsFacingLocation(allyCenter, 28) and GetUnitToLocationDistance(bot, allyCenter) >= 500 then
				hEffectTarget = botTarget
				castReason = "推敌人靠近自己" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_ghost"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	-- A right-click carry is on me. Ghost now, before the 500 HP line below.
	for _, enemy in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemy)
			and Fu.tRightclickMenace[enemy:GetUnitName()]
			and not Fu.IsSuspiciousIllusion(enemy)
			and enemy:GetAttackTarget() == bot
			and Fu.GetHP(bot) < 0.75
		then
			return BOT_ACTION_DESIRE_HIGH, enemy, castType, "ghost vs carry"
		end
	end
	if bot:GetAttackTarget() == nil or bot:GetHealth() < 500 then
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnMagicImmune(enemy)
				and Fu.IsInRange(bot, enemy, enemy:GetAttackRange() + 100)
				and enemy:GetAttackTarget() == bot
				and bot:WasRecentlyDamagedByHero(enemy, 2.0)
				and enemy:GetAttackDamage() > bot:GetAttackDamage()
			then
				hEffectTarget = enemy
				castReason = "撤退" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_crellas_crozier"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if bot:GetAttackTarget() == nil or bot:GetHealth() < 500 then
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnMagicImmune(enemy)
				and Fu.IsInRange(bot, enemy, enemy:GetAttackRange() + 100)
				and enemy:GetAttackTarget() == bot
				and bot:WasRecentlyDamagedByHero(enemy, 2.0)
				and enemy:GetAttackDamage() > bot:GetAttackDamage()
			then
				hEffectTarget = enemy
				castReason = "撤退" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Witch Doctor innate: cash out Gris-Gris when packed and needing space/gold.
-- item_grisgris is often IsPassive/IsHidden so CanCastAbility never lets ConsiderItemDesire fire.
Usage.ConsiderItemDesire["item_grisgris"] = function(item)
	return BOT_ACTION_DESIRE_NONE
end

local GRISGRIS_KEEP = {
	item_grisgris = true,
	item_aegis = true,
	item_rapier = true,
	item_gem = true,
	item_cheese = true,
	item_refresher_shard = true,
	item_tpscroll = true,
	item_ward_observer = true,
	item_ward_sentry = true,
	item_ward_dispenser = true,
	item_smoke_of_deceit = true,
}

local function FindGrisGrisSlot()
	for slot = 0, 16 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and item:GetName() == "item_grisgris" then
			return slot, item
		end
	end
	return -1, nil
end

local function PendingBuyName()
	local pendingName = bot.currBuyingBasicItem
	if pendingName == nil and type(bot.currBuyingBasicItemList) == "table" and #bot.currBuyingBasicItemList > 0 then
		pendingName = bot.currBuyingBasicItemList[#bot.currBuyingBasicItemList]
	end
	if pendingName == nil then
		pendingName = bot.currBuyingItemInPurchaseList
	end
	if pendingName == "item_aghanims_shard" then
		return nil
	end
	return pendingName
end

local function InventoryIsPacked()
	return Fu.Item.GetEmptyNonBackpackInventoryAmount(bot) <= 0
end

local function BackpackIsPacked()
	return Fu.Item.GetEmptyBackpackSlot(bot) < 0
end

-- Sell cheapest non-critical item in slots 0-8 so we can shuffle Gris-Gris into a main slot.
local function SellCheapestJunkForGrisGris()
	local bestItem = nil
	local bestCost = 999999
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			if not GRISGRIS_KEEP[name] and not string.find(name, "token") then
				local cost = GetItemCost(name) or 0
				if cost < bestCost then
					bestCost = cost
					bestItem = item
				end
			end
		end
	end
	if bestItem == nil then
		return false
	end
	bot:ActionImmediate_SellItem(bestItem)
	return true
end

local function FreeMainSlotForGrisGris()
	local pack = Fu.Item.GetEmptyBackpackSlot(bot)
	if pack < 0 then
		if not SellCheapestJunkForGrisGris() then
			return -1
		end
		pack = Fu.Item.GetEmptyBackpackSlot(bot)
		if pack < 0 then
			-- Sold a main-slot item; find the empty main slot.
			for main = 0, 5 do
				if bot:GetItemInSlot(main) == nil then
					return main
				end
			end
			return -1
		end
	end
	for main = 0, 5 do
		local item = bot:GetItemInSlot(main)
		if item ~= nil and item:GetName() ~= "item_grisgris" then
			bot:ActionImmediate_SwapItems(main, pack)
			return main
		end
	end
	return -1
end

local function TeamUnderPush()
	local ancient = GetAncient(GetTeam())
	if ancient ~= nil and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 3200) >= 1 then
		return true
	end
	if Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 1 then
		return true
	end
	-- High defend desire = lanes/base getting shoved.
	if Fu.IsDefending(bot) and (bot:GetActiveModeDesire() or 0) >= BOT_MODE_DESIRE_HIGH then
		return true
	end
	local maxDefend = math.max(
		GetDefendLaneDesire(LANE_TOP) or 0,
		GetDefendLaneDesire(LANE_MID) or 0,
		GetDefendLaneDesire(LANE_BOT) or 0
	)
	return maxDefend >= 0.55
end

-- Consuming Gris-Gris used to be said in all chat (a debug aid); now only the log line and the match trace.
local function LogGrisGrisConsume(reason)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s grisgris-consume why=%s gold=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(reason or "-"),
			bot:GetGold()
		)
	)
	MatchTrace.Item(bot, "item_grisgris", "consume", reason or "")
end

-- Right-click → Consume equivalent for bots is Action_UseAbility on the item handle.
-- Gris-Gris is NOT sellable (ItemSellable=0); SellItem will not cash it out.
local function DoConsumeGrisGris(gris, slot, reason)
	bot._grisGrisConsumeAt = DotaTime()
	LogGrisGrisConsume(reason)
	-- Move into a main slot when possible; consume orders from slot 16 are unreliable.
	if slot == 16 or slot >= 6 then
		local freed = FreeMainSlotForGrisGris()
		if freed >= 0 then
			local cur = FindGrisGrisSlot()
			if cur == 16 or cur >= 6 then
				bot:ActionImmediate_SwapItems(cur, freed)
			end
			slot, gris = FindGrisGrisSlot()
		end
	end
	if gris == nil then
		return false
	end
	bot:Action_ClearActions(false)
	bot:Action_UseAbility(gris)
	MatchTrace.Item(bot, "item_grisgris", "consume", string.format("%s slot=%d", reason or "", slot or -1))
	return true
end

-- Early packed bags are starting consumables, not a reason to cash Gris-Gris.
local function GrisGrisMinGameTime()
	-- ~15m normal; turbo compresses the clock (~9m).
	if GetGameMode() == GAMEMODE_TURBO or GetGameMode() == 23 then
		return 9 * 60
	end
	return 15 * 60
end

function Usage.TryConsumeGrisGris()
	if botName ~= "npc_dota_hero_witch_doctor" then
		return false
	end
	if not bot:IsAlive() or bot:IsMuted() or bot:IsHexed() or bot:IsStunned() or bot:IsChanneling() then
		return false
	end
	if DotaTime() < GrisGrisMinGameTime() then
		return false
	end
	if bot._grisGrisConsumeAt ~= nil and DotaTime() - bot._grisGrisConsumeAt < 6.0 then
		return false
	end
	local slot, gris = FindGrisGrisSlot()
	if gris == nil then
		return false
	end
	local buyName = PendingBuyName()
	local bagFull = BackpackIsPacked()
	local underPush = TeamUnderPush()
	local packed = InventoryIsPacked()
	-- 1) Team getting pushed → cash gold for buyback/items (even if inv not full).
	-- 2) Packed + pending buy / bag full → free value when stuck.
	if underPush then
		return DoConsumeGrisGris(gris, slot, "push")
	end
	if not packed then
		return false
	end
	if buyName == nil and not bagFull then
		return false
	end
	return DoConsumeGrisGris(
		gris,
		slot,
		string.format("packed buy=%s bagFull=%s", tostring(buyName), tostring(bagFull))
	)
end

-- Winter Wyvern innate (#47): consume Eldwurm's Edda once it is off cooldown. The rules and the game data are in
-- bots/lib/systems/edda_rules.lua. The order is Action_UseAbility on the item from whatever slot it is in (it is
-- UNSWAPPABLE: every swap of it was reverted in game 070). Whether that order consumes a passive item, and what
-- the engine does with the basic-ability choice, is what [SHy-ITEM] edda-result shows.
-- Edda helpers share one chunk local (the 200-local limit).
local Edda = { Rules = require(GetScriptDirectory() .. "/lib/systems/edda_rules") }
function Edda.Slot()
	for slot = 0, 16 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and item:GetName() == Edda.Rules.ITEM then
			return slot, item
		end
	end
	return -1, nil
end
function Edda.Snapshot()
	local levels = {}
	for _, name in ipairs(Edda.Rules.BASIC_ABILITIES) do
		local ability = bot:GetAbilityByName(name)
		local level, max, up = -1, -1, "-"
		if ability ~= nil and not ability:IsNull() then
			level, max = ability:GetLevel() or -1, ability:GetMaxLevel() or -1
			-- Raw value: the repo reads it as a boolean, the engine may return an enum.
			up = tostring(ability:CanAbilityBeUpgraded())
		end
		levels[#levels + 1] = { name = name, level = level, max = max, up = up }
	end
	local slot = Edda.Slot()
	return {
		at = DotaTime(),
		levels = levels,
		points = bot:GetAbilityPoints() or 0,
		int = bot:GetAttributeValue(ATTRIBUTE_INTELLECT) or 0,
		heroLevel = bot:GetLevel() or 0,
		itemPresent = slot >= 0,
		slot = slot,
	}
end
function Edda.UpgradeText(levels)
	local parts = {}
	for _, entry in ipairs(levels) do
		parts[#parts + 1] = entry.up
	end
	return table.concat(parts, "/")
end
function Edda.HeroName()
	return (string.gsub(botName, "npc_dota_hero_", ""))
end
function Edda.LogEddaState(when, slot, item)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s edda-state when=%s slot=%d passive=%s castable=%s ready=%s cd=%.0f cdLeft=%.0f",
			DotaTime(),
			Edda.HeroName(),
			when,
			slot,
			tostring(item:IsPassive()),
			tostring(item:IsFullyCastable()),
			tostring(item:IsCooldownReady()),
			item:GetCooldown() or -1,
			item:GetCooldownTimeRemaining() or -1
		)
	)
end
-- The probe after a consume order: levels, max levels, ability points, int and the item at +1s and +5s.
function Edda.FollowUp(state)
	local probe = state.probe
	if probe == nil then
		return
	end
	local step = Edda.Rules.RESULT_AFTER[probe.step]
	if step == nil then
		state.probe = nil
		return
	end
	if DotaTime() - probe.before.at < step then
		return
	end
	probe.step = probe.step + 1
	local after = Edda.Snapshot()
	local outcome, changed = Edda.Rules.Outcome(probe.before, after)
	if outcome ~= "not-consumed" then
		state.consumed = true
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s edda-result after=%.1f try=%d outcome=%s changed=%s consumed=%d levels=%s was=%s up=%s points=%d->%d int=%.0f->%.0f slot=%d",
			DotaTime(),
			Edda.HeroName(),
			DotaTime() - probe.before.at,
			state.tries,
			outcome,
			changed ~= nil and (string.gsub(changed, "^winter_wyvern_", "")) or "-",
			outcome ~= "not-consumed" and 1 or 0,
			Edda.Rules.LevelsText(after.levels),
			Edda.Rules.LevelsText(probe.before.levels),
			Edda.UpgradeText(after.levels),
			probe.before.points,
			after.points,
			probe.before.int,
			after.int,
			after.slot
		)
	)
	-- The only API call that could answer the ability choice: tried once per game, logged, nothing further.
	if not state.choiceTried and Edda.Rules.ShouldTryChoice(after, outcome) then
		state.choiceTried = true
		bot:ActionImmediate_LevelAbility(Edda.Rules.KEY_ABILITY)
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s edda-choice try=LevelAbility ability=%s outcome=%s points=%d",
				DotaTime(),
				Edda.HeroName(),
				(string.gsub(Edda.Rules.KEY_ABILITY, "^winter_wyvern_", "")),
				outcome,
				after.points
			)
		)
	end
end
function Usage.TryConsumeEdda()
	if botName ~= "npc_dota_hero_winter_wyvern" or DotaTime() <= 0 then
		return false
	end
	local state = bot._edda
	if state == nil then
		state = { tries = 0 }
		bot._edda = state
	end
	Edda.FollowUp(state)
	if state.consumed then
		return false
	end
	local slot, item = Edda.Slot()
	if item == nil then
		return false
	end
	if state.loggedSlot ~= slot then
		state.loggedSlot = slot
		Edda.LogEddaState(state.loggedFirst and "slot" or "first", slot, item)
		state.loggedFirst = true
	end
	local cooldown = item:GetCooldownTimeRemaining() or 0
	if cooldown <= 0 and not state.loggedReady then
		state.loggedReady = true
		Edda.LogEddaState("ready", slot, item)
	end
	local why = Edda.Rules.ConsumeWhy({
		cooldown = cooldown,
		tries = state.tries,
		sinceTry = state.lastTryAt ~= nil and DotaTime() - state.lastTryAt or nil,
		canAct = bot:IsAlive()
			and not bot:IsMuted()
			and not bot:IsStunned()
			and not bot:IsHexed()
			and not bot:IsChanneling(),
		inDanger = bot:WasRecentlyDamagedByAnyHero(2.0),
	})
	if why == nil then
		return false
	end
	local before = Edda.Snapshot()
	state.tries = state.tries + 1
	state.lastTryAt = DotaTime()
	state.probe = { before = before, step = 1 }
	local key = bot:GetAbilityByName(Edda.Rules.KEY_ABILITY)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s edda-consume why=%s try=%d ability=%s level=%s heroLevel=%d int=%.0f slot=%d levels=%s points=%d",
			DotaTime(),
			Edda.HeroName(),
			why,
			state.tries,
			(string.gsub(Edda.Rules.KEY_ABILITY, "^winter_wyvern_", "")),
			key ~= nil and string.format("%d/%d", key:GetLevel() or -1, key:GetMaxLevel() or -1) or "-",
			before.heroLevel,
			before.int,
			slot,
			Edda.Rules.LevelsText(before.levels),
			before.points
		)
	)
	bot:Action_UseAbility(item)
	return true
end
Usage.ConsiderItemDesire["item_glimmer_cape"] = function(item)
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if
		bot:DistanceFromFountain() > 600
		and #nearbyEnemyTowers == 0
		and not bot:HasModifier("modifier_item_dustofappearance")
		and not bot:HasModifier("modifier_slardar_amplify_damage")
		and not bot:HasModifier("modifier_item_glimmer_cape")
		and not bot:IsInvulnerable()
		and not bot:IsMagicImmune()
	then
		if bot:IsSilenced() or bot:IsRooted() or Fu.IsStunProjectileIncoming(bot, 1000) then
			hEffectTarget = bot
			castReason = "自己被缠绕或沉默了"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if
			Fu.IsRetreating(bot)
				and bot:GetActiveModeDesire() >= BOT_MODE_DESIRE_HIGH
				and not bot:HasModifier("modifier_fountain_aura")
			or botTarget == nil and #nearbyEnemies > 0 and Fu.GetHP(bot) < 0.36 + 0.09 * #nearbyEnemies
		then
			hEffectTarget = bot
			castReason = "自己撤退"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		local allyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
		for _, ally in pairs(allyHeroes) do
			if
				Fu.IsValid(ally)
				and not ally:IsIllusion()
				and not ally:IsMagicImmune()
				and not ally:IsInvulnerable()
				and not ally:IsInvisible()
				and ally:DistanceFromFountain() > 600
				and not ally:HasModifier("modifier_item_glimmer_cape")
				and not ally:HasModifier("modifier_item_dustofappearance")
				and not ally:HasModifier("modifier_slardar_amplify_damage")
				and not ally:HasModifier("modifier_arc_warden_tempest_double")
			then
				local allyNearbyEnemyTowers = ally:GetNearbyTowers(888, true)
				if #allyNearbyEnemyTowers == 0 then
					if
						Fu.GetHP(ally) < 0.35 + 0.05 * #nearbyEnemies
						and Fu.IsRetreating(ally)
						and ally:WasRecentlyDamagedByAnyHero(4.0)
					then
						hEffectTarget = ally
						castReason = "保护队友撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
						return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
					end
					if Fu.IsDisabled(ally) or Fu.IsStunProjectileIncoming(ally, 1000) then
						hEffectTarget = ally
						castReason = "保护被控队友:" .. Fu.Chat.GetNormName(hEffectTarget)
						return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_mekansm"] = function(item)
	local radius = 1200
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetAllyList(bot, radius)
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:IsAlive() and Fu.GetHP(ally) < 0.45 and #nearbyEnemies > 0 then
			hEffectTarget = ally
			castReason = "治疗队友" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local injuredAllyCount = 0
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:GetMaxHealth() - ally:GetHealth() > 400 then
			injuredAllyCount = injuredAllyCount + 1
			if injuredAllyCount >= 2 and ally:GetHealth() / ally:GetMaxHealth() < 0.55 then
				hEffectTarget = ally
				castReason = "治疗二队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if injuredAllyCount >= 3 then
				hEffectTarget = ally
				castReason = "治疗多个队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if
		not Usage.IsDoomed(bot)
		and (
			bot:GetHealth() / bot:GetMaxHealth() < 0.5
			or bot:IsSilenced()
			or bot:IsRooted()
			or bot:HasModifier("modifier_item_urn_damage")
			or bot:HasModifier("modifier_item_spirit_vessel_damage")
		)
	then
		hEffectTarget = bot
		castReason = "治疗自己:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_guardian_greaves"] = function(item)
	local radius = 1200
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetAllyList(bot, radius)
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:IsAlive() and Fu.GetHP(ally) < 0.45 and #nearbyEnemies > 0 then
			hEffectTarget = ally
			castReason = "治疗队友" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local injuredAllyCount = 0
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:GetMaxHealth() - ally:GetHealth() > 400 then
			injuredAllyCount = injuredAllyCount + 1
			if injuredAllyCount >= 2 and ally:GetHealth() / ally:GetMaxHealth() < 0.55 then
				hEffectTarget = ally
				castReason = "治疗二队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if injuredAllyCount >= 3 then
				hEffectTarget = ally
				castReason = "治疗多个队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if
		not Usage.IsDoomed(bot)
		and (
			bot:GetHealth() / bot:GetMaxHealth() < 0.5
			or bot:IsSilenced()
			or bot:IsRooted()
			or bot:HasModifier("modifier_item_urn_damage")
			or bot:HasModifier("modifier_item_spirit_vessel_damage")
		)
	then
		hEffectTarget = bot
		castReason = "治疗自己:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	local manaLackingAllyCount = 0
	for _, ally in pairs(allyHeroes) do
		if ally ~= nil and ally:GetMaxMana() - ally:GetMana() > 400 then
			manaLackingAllyCount = manaLackingAllyCount + 1
		end
		if manaLackingAllyCount >= 2 and Fu.GetMP(bot) < 0.2 then
			hEffectTarget = ally
			castReason = "回蓝二队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if manaLackingAllyCount >= 3 then
			hEffectTarget = ally
			castReason = "回蓝多个队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local allyLaneCreeps = bot:GetNearbyLaneCreeps(1200, false)
	if #allyLaneCreeps >= 9 then
		local aoeLocation = bot:FindAoELocation(false, false, bot:GetLocation(), 100, 1100, 0, 200)
		if aoeLocation.count >= 6 and GetUnitToLocationDistance(bot, aoeLocation.targetloc) <= 200 then
			hEffectTarget = bot
			castReason = "治疗小兵们:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_hand_of_midas"] = function(item)
	local castRange = 990 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if #nearbyEnemies >= 1 then
		castRange = 628
	end
	-- Game data: unit target, enemy creeps, NOT_ANCIENTS, MAGIC_IMMUNE_ENEMIES allowed, 600 range.
	-- Highest level, then highest max HP (ties used to go to whichever creep was listed first).
	local bestCreep = Fu.GetBestCreepToEat(bot:GetNearbyCreeps(castRange, true), nil, false)
	if bestCreep ~= nil then
		hEffectTarget = bestCreep
		castReason = "点金小兵:" .. hEffectTarget:GetUnitName()
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_heavens_halberd"] = function(item)
	local castRange = 750 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local hMenace = Fu.GetRightclickMenaceLock(bot, castRange, "disarm")
	if hMenace ~= nil and Usage.IsWithoutSpellShield(hMenace) then
		return BOT_ACTION_DESIRE_HIGH, hMenace, castType, "disarm carry"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local bestTarget = nil
	local bestDamage = 0
	for _, enemy in pairs(enemyHeroes) do
		if
			Fu.IsValidHero(enemy)
			and not enemy:IsDisarmed()
			and not Fu.IsDisabled(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Usage.IsWithoutSpellShield(enemy)
			and enemy:GetAttackTarget() ~= nil
			and (enemy:GetPrimaryAttribute() ~= ATTRIBUTE_INTELLECT or enemy:GetAttackDamage() > 180)
		then
			local estimatedDamage = enemy:GetEstimatedDamageToTarget(false, bot, 3.0, DAMAGE_TYPE_PHYSICAL)
			if estimatedDamage > bestDamage then
				bestDamage = estimatedDamage
				bestTarget = enemy
			end
		end
	end
	if bestTarget ~= nil then
		hEffectTarget = bestTarget
		castReason = "缴械敌人:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if bot:GetActiveMode() == BOT_MODE_ROSHAN then
		local attackTarget = bot:GetAttackTarget()
		if Fu.IsRoshan(attackTarget) and not Fu.IsDisabled(attackTarget) and not attackTarget:IsDisarmed() then
			hEffectTarget = attackTarget
			castReason = "缴械肉山"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_helm_of_the_dominator"] = function(item)
	local castRange = 1000 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS)) do
		if Fu.IsValid(creep) and creep:HasModifier("modifier_dominated") and creep:IsAncientCreep() then
			return BOT_ACTION_DESIRE_NONE, hEffectTarget, "sCastType", castReason
		end
	end
	local bestHealth = 0
	local bestCreep = nil
	local enemyCreeps = bot:GetNearbyCreeps(castRange, true)
	if #enemyCreeps >= 2 then
		for _, creep in pairs(enemyCreeps) do
			if Fu.IsValid(creep) then
				local creepHealth = creep:GetHealth()
				if
					creepHealth > bestHealth
					and creep:GetHealth() / creep:GetMaxHealth() > 0.75
					and not creep:IsAncientCreep()
					and not Fu.IsKeyWordUnit("siege", creep)
				then
					bestCreep = creep
					bestHealth = creepHealth
				end
			end
		end
	end
	if bestCreep ~= nil then
		hEffectTarget = bestCreep
		castReason = "支配:" .. hEffectTarget:GetUnitName()
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_holy_locket"] = function(item)
	return Usage.ConsiderItemDesire["item_magic_wand"](item)
end
Usage.ConsiderItemDesire["item_hurricane_pike"] = function(item)
	local castRange = 800 + castRangeBonus
	local pushRange = 450 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if botMode == BOT_MODE_RETREAT and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_HIGH then
		for _, enemy in pairs(nearbyEnemies) do
			if Fu.IsInRange(bot, enemy, pushRange) and Fu.CanCastOnNonMagicImmune(enemy) then
				hEffectTarget = enemy
				castReason = "撤退了推敌人"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if
			bot:IsFacingLocation(GetAncient(team):GetLocation(), 20)
			and bot:DistanceFromFountain() > 600
			and #nearbyEnemies >= 1
		then
			hEffectTarget = bot
			castReason = "撤退了推自己"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and GetUnitToUnitDistance(botTarget, bot) > bot:GetAttackRange() + 100
			and GetUnitToUnitDistance(botTarget, bot) < bot:GetAttackRange() + 700
			and GetUnitToUnitDistance(botTarget, bot) < GetUnitToLocationDistance(bot, Fu.GetCorrectLoc(botTarget, 1.0)) - 100
			and bot:IsFacingLocation(botTarget:GetLocation(), 20)
			and not botTarget:IsFacingLocation(bot:GetLocation(), 120)
			and Fu.GetEnemyCount(bot, 1600) <= 2
		then
			hEffectTarget = bot
			castReason = "进攻" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.HasItem(bot, "item_hurricane_pike") then
		for _, enemy in pairs(nearbyEnemies) do
			if
				enemy ~= nil
				and Fu.CanCastOnNonMagicImmune(enemy)
				and GetUnitToUnitDistance(enemy, bot) <= pushRange
				and Fu.CanCastOnNonMagicImmune(enemy)
			then
				bot:SetTarget(enemy)
				hEffectTarget = enemy
				castReason = "推开" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	local allyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	for _, ally in pairs(allyHeroes) do
		if
			ally ~= nil
			and ally:IsAlive()
			and ally:GetUnitName() == "npc_dota_hero_crystal_maiden"
			and Fu.CanCastOnNonMagicImmune(ally)
			and Usage.IsWithoutSpellShield(ally)
			and (ally:IsInvisible() or ally:GetHealth() / ally:GetMaxHealth() > 0.8)
			and (ally:IsChanneling() and not ally:HasModifier("modifier_teleporting"))
		then
			local allyEnemyHeroes = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			for _, enemy in pairs(allyEnemyHeroes) do
				if
					enemy ~= nil
					and enemy:IsAlive()
					and Fu.CanCastOnNonMagicImmune(enemy)
					and GetUnitToUnitDistance(enemy, ally) > 835
					and ally:IsFacingLocation(enemy:GetLocation(), 30)
				then
					hEffectTarget = ally
					castReason = "推CM"
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_invis_sword"] = function(item)
	if
		bot:IsInvisible()
		or #nearbyEnemyTowers > 0
		or bot:HasModifier("modifier_item_dustofappearance")
		or bot:HasModifier("modifier_slardar_amplify_damage")
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsRetreating(bot) and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE and #nearbyEnemies > 0 then
		hEffectTarget = bot
		castReason = "撤退了"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if Fu.GetHP(bot) < 0.166 and (#nearbyEnemies > 0 or bot:WasRecentlyDamagedByAnyHero(5.0)) then
		hEffectTarget = bot
		castReason = "残血了"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnMagicImmune(botTarget)
			and not Fu.IsInRange(bot, botTarget, botTarget:GetCurrentVisionRange())
			and Fu.IsInRange(bot, botTarget, 2600)
		then
			local enemyLaneCreeps = bot:GetNearbyLaneCreeps(800, true)
			if #enemyLaneCreeps == 0 and #nearbyEnemies == 0 then
				hEffectTarget = botTarget
				castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Lotus Orb's dispel on an ally: rooted, silenced or disarmed by an enemy, with an enemy hero near (a debuff with no
-- enemy around is not worth the Lotus). A state the hero put on himself is not dispelled: Largo is disarmed for as long as
-- Amphibian Rhapsody plays (game files: "He is disarmed"; live game 5282e6b 59:00: Lotus on himself, no enemy near),
-- Mask of Madness silences its user, Fate's Edict disarms. Returns why (root / silence / disarm) or nil, and logs
-- [SHy-ITEM] lotus-dispel once per cast.
Usage.LOTUS_DISPEL_ENEMY_RADIUS = 1600
function Usage.LotusDispelWhy(ally)
	local why = nil
	if ally:IsRooted() then
		why = "root"
	elseif ally:IsSilenced() and not ally:HasModifier("modifier_item_mask_of_madness_berserk") then
		why = "silence"
	elseif
		ally:IsDisarmed()
		and not ally:HasModifier("modifier_oracle_fates_edict")
		and not ally:HasModifier("modifier_largo_amphibian_rhapsody_self")
	then
		why = "disarm"
	end
	if why == nil then
		return nil
	end
	local enemies = Fu.GetNearbyHeroes(ally, Usage.LOTUS_DISPEL_ENEMY_RADIUS, true, BOT_MODE_NONE)
	if enemies == nil or #enemies == 0 then
		return nil
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s lotus-dispel on=%s why=%s enemies=%d hp=%.2f",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
			why,
			#enemies,
			Fu.GetHP(ally)
		)
	)
	return why
end
Usage.ConsiderItemDesire["item_lotus_orb"] = function(item)
	local castRange = 1000 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValid(ally)
			and not ally:IsIllusion()
			and not ally:IsMagicImmune()
			and not ally:IsInvulnerable()
			and not ally:HasModifier("modifier_item_lotus_orb_active")
			and not ally:HasModifier("modifier_antimage_spell_shield")
		then
			-- (#134) by time to impact (was: any unit-target spell projectile within 800). Skillshots: Lotus
			-- re-casts targeted spells only (Valve item text), so linear projectiles are not answered here.
			local projectile, timing =
				Usage.TimedTrackingProjectile(item, ally, Fu.FindUnitTargetProjectileIncoming, 2000)
			if projectile ~= nil then
				pcall(Usage.LogDodge, item, ally, "projectile", projectile, nil, nil, timing)
				hEffectTarget = ally
				castReason = "反弹弹道"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Usage.LotusDispelWhy(ally) ~= nil then
				hEffectTarget = ally
				castReason = "驱散队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Fu.IsWillBeCastUnitTargetSpell(ally, 1200) then
				pcall(Usage.LogDodge, item, ally, "will-cast", nil, Fu.FindWillBeCastUnitTargetSpell(ally, 1200))
				hEffectTarget = ally
				castReason = "给队友反弹技能:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_magic_stick"] = function(item)
	if item:GetCurrentCharges() <= 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
	local enemyCount = #enemyHeroes
	local hpRatio = Fu.GetHP(bot)
	local mpRatio = Fu.GetMP(bot)
	local charges = item:GetCurrentCharges()
	if hpRatio < 0.25 and charges >= 1 then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Stick: emergency"
	end
	if Fu.IsRetreating(bot) and hpRatio < 0.6 and charges >= 2 then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Stick: retreat"
	end
	if enemyCount >= 1 and charges >= 1 and (hpRatio < 0.6 or mpRatio < 0.35) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Stick: fight"
	end
	if charges >= 5 and enemyCount == 0 and (hpRatio < 0.7 or mpRatio < 0.5) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Stick: proactive heal"
	end
	if charges >= 10 and (hpRatio < 0.85 or mpRatio < 0.75) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Stick: max charges"
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_magic_wand"] = function(item)
	if item:GetCurrentCharges() <= 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	if item:GetName() == "item_holy_locket" then
		castType = "unit"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
	local enemyCount = #enemyHeroes
	local hpRatio = Fu.GetHP(bot)
	local mpRatio = Fu.GetMP(bot)
	local charges = item:GetCurrentCharges()
	local isRetreating = Fu.IsRetreating(bot)
	if hpRatio < 0.25 and charges >= 1 then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: emergency"
	end
	if isRetreating and hpRatio < 0.6 and charges >= 2 then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: retreat"
	end
	if enemyCount >= 1 and charges >= 1 and (hpRatio < 0.6 or mpRatio < 0.3) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: fight"
	end
	if charges >= 5 and enemyCount == 0 and (hpRatio < 0.75 or mpRatio < 0.5) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: proactive heal"
	end
	if charges >= 10 and (hpRatio < 0.8 or mpRatio < 0.6) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: high charges"
	end
	if charges >= 20 and (hpRatio < 0.9 or mpRatio < 0.75) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "Wand: max charges"
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_manta"] = function(item)
	local radius = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroesInRange = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
	local enemyTowers = bot:GetNearbyTowers(800, true)
	local enemyBarracks = bot:GetNearbyBarracks(600, true)
	local allyLaneCreeps = bot:GetNearbyLaneCreeps(1000, false)
	local enemyLaneCreeps = bot:GetNearbyLaneCreeps(800, true)
	if Fu.IsPushing(bot) then
		if (#enemyTowers >= 1 or #enemyBarracks >= 1) and #allyLaneCreeps >= 1 then
			hEffectTarget = bot
			castReason = "推进"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		Fu.IsGoingOnSomeone(bot)
		and Fu.IsValidHero(botTarget)
		and Fu.CanCastOnMagicImmune(botTarget)
		and Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 80)
	then
		hEffectTarget = botTarget
		castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if
		bot:IsRooted()
		or bot:IsSilenced() and not bot:HasModifier("modifier_item_mask_of_madness_berserk")
		or bot:HasModifier("modifier_item_solar_crest_armor_reduction")
		or bot:HasModifier("modifier_item_medallion_of_courage_armor_reduction")
		or bot:HasModifier("modifier_item_spirit_vessel_damage")
		or bot:HasModifier("modifier_dragonknight_breathefire_reduction")
		or bot:HasModifier("modifier_slardar_amplify_damage")
		or bot:HasModifier("modifier_item_dustofappearance")
	then
		hEffectTarget = bot
		castReason = "解Buff"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if
		not bot:IsMagicImmune()
		and not bot:HasModifier("modifier_antimage_spell_shield")
		and not bot:HasModifier("modifier_item_sphere_target")
		and not bot:HasModifier("modifier_item_lotus_orb_active")
		and Fu.IsNotAttackProjectileIncoming(bot, 70)
	then
		hEffectTarget = bot
		castReason = "躲弹道"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if Fu.IsRetreating(bot) and enemyHeroesInRange[1] ~= nil and bot:DistanceFromFountain() > 600 then
		hEffectTarget = bot
		castReason = "撤退了"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if #enemyLaneCreeps >= 8 then
		hEffectTarget = bot
		castReason = "刷小兵"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if
		bot:WasRecentlyDamagedByAnyHero(5.0)
		and bot:GetHealth() / bot:GetMaxHealth() < 0.18
		and bot:DistanceFromFountain() > 800
	then
		hEffectTarget = bot
		castReason = "残血了"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_mjollnir"] = function(item)
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetNearbyHeroes(bot, castRange + 100, false, BOT_MODE_NONE)
	if Fu.IsInTeamFight(bot, 900) then
		local bestAlly = nil
		local mostAttackers = 1
		for _, ally in pairs(allyHeroes) do
			if Fu.IsValid(ally) and not ally:IsIllusion() and not ally:HasModifier("modifier_item_mjollnir_static") then
				local attackerCount = 0
				local nEnemyHeroes = Fu.GetNearbyHeroes(ally, 1400, true, BOT_MODE_NONE)
				local allyNearbyEnemyCreeps = ally:GetNearbyCreeps(1000, true)
				for _, enemy in pairs(nEnemyHeroes) do
					if enemy ~= nil and enemy:IsAlive() and enemy:GetAttackTarget() == ally then
						attackerCount = attackerCount + 1
					end
				end
				for _, creep in pairs(allyNearbyEnemyCreeps) do
					if creep ~= nil and creep:IsAlive() and creep:GetAttackTarget() == ally then
						attackerCount = attackerCount + 1
					end
				end
				if attackerCount > mostAttackers then
					mostAttackers = attackerCount
					bestAlly = ally
				end
			end
		end
		if bestAlly ~= nil then
			hEffectTarget = bestAlly
			castReason = "团战中套电锤给队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsValidHero(botTarget) then
		local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1400)
		if Fu.IsValid(alliesNearTarget[1]) then
			local bestAlly = nil
			local closestDistance = 9999
			for _, ally in pairs(alliesNearTarget) do
				if
					Fu.IsValid(ally)
					and GetUnitToUnitDistance(bot, ally) < castRange + 200
					and GetUnitToUnitDistance(botTarget, ally) < closestDistance
					and not ally:HasModifier("modifier_item_mjollnir_static")
				then
					bestAlly = ally
					closestDistance = GetUnitToUnitDistance(botTarget, ally)
				end
			end
			if bestAlly ~= nil then
				hEffectTarget = bestAlly
				castReason = "攻击前套电锤给队友:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if nearbyEnemies[1] == nil then
		local allyLaneCreeps = bot:GetNearbyLaneCreeps(1000, false)
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		if #allyLaneCreeps >= 1 and #enemyLaneCreeps == 0 then
			local frontCreep = nil
			local farthestDistance = 0
			for _, creep in pairs(allyLaneCreeps) do
				if Fu.IsValid(creep) and Fu.GetHP(creep) > 0.6 and creep:DistanceFromFountain() > farthestDistance then
					frontCreep = creep
					farthestDistance = creep:DistanceFromFountain()
				end
			end
			if frontCreep ~= nil then
				hEffectTarget = frontCreep
				castReason = "给前排小兵套上"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsValidHero(nearbyEnemies[1]) and nearbyEnemies[1]:GetAttackTarget() == bot then
		if not bot:HasModifier("modifier_item_mjollnir_static") then
			hEffectTarget = bot
			castReason = "给自己套上"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_mask_of_madness"] = function(item)
	if botName == "npc_dota_hero_drow_ranger" then
		return BOT_ACTION_DESIRE_NONE
	end
	local attackTarget = bot:GetAttackTarget()
	local attackRange = bot:GetAttackRange() + 100
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if
		(Fu.IsValid(attackTarget) or Fu.IsValidBuilding(attackTarget))
		and Fu.CanBeAttacked(attackTarget)
		and Fu.IsInRange(bot, attackTarget, attackRange)
		and (
			not Fu.CanKillTarget(attackTarget, bot:GetAttackDamage() * 2, DAMAGE_TYPE_PHYSICAL)
			or Fu.GetAroundTargetEnemyUnitCount(bot, attackRange) >= 2
		)
	then
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
		if attackTarget:IsHero() or #enemyHeroes == 0 and not bot:WasRecentlyDamagedByAnyHero(2.0) then
			if
				#enemyHeroes == 0
				or (
					botName ~= "npc_dota_hero_sniper"
					or botName ~= "npc_dota_hero_medusa"
					or botName ~= "npc_dota_hero_faceless_void" and Fu.GetUltimateAbility(bot):GetCooldown() > 0
				)
			then
				bot:SetTarget(attackTarget)
				hEffectTarget = attackTarget
				castReason = "启动"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_medallion_of_courage"] = function(item)
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and not botTarget:HasModifier("modifier_item_solar_crest_armor_reduction")
			and not botTarget:HasModifier("modifier_item_medallion_of_courage_armor_reduction")
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not botTarget:IsAncientCreep()
			and (
				Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 150)
				or Fu.IsInRange(bot, botTarget, 1000)
					and Fu.GetAroundTargetOtherAllyHeroCount(bot, botTarget, 600) >= 1
			)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if #nearbyEnemies == 0 then
		if
			Fu.IsValid(botTarget)
			and not botTarget:HasModifier("modifier_item_solar_crest_armor_reduction")
			and not botTarget:HasModifier("modifier_item_medallion_of_courage_armor_reduction")
			and not botTarget:HasModifier("modifier_fountain_glyph")
			and not Fu.CanKillTarget(botTarget, bot:GetAttackDamage() * 2.38, DAMAGE_TYPE_PHYSICAL)
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 150)
		then
			hEffectTarget = botTarget
			castReason = "刷小兵:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local allyHeroes = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
	for _, ally in pairs(allyHeroes) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and Fu.CanCastOnNonMagicImmune(ally)
			and not ally:HasModifier("modifier_item_solar_crest_armor_addition")
			and not ally:HasModifier("modifier_item_medallion_of_courage_armor_addition")
			and not ally:HasModifier("modifier_arc_warden_tempest_double")
			and (
				Fu.IsDisabled(ally)
				or Fu.GetHP(ally) < 0.35 and #nearbyEnemies > 0 and ally:WasRecentlyDamagedByAnyHero(2.0)
				or Fu.IsValidHero(ally:GetAttackTarget())
					and GetUnitToUnitDistance(ally, ally:GetAttackTarget()) <= ally:GetAttackRange()
					and #nearbyEnemies == 0
			)
		then
			hEffectTarget = ally
			castReason = "救队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_moon_shard"] = function(item)
	if bot:GetNetWorth() < 18000 or Utils.CountBackpackEmptySpace(bot) >= 3 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if not bot:HasModifier("modifier_item_moon_shard_consumed") then
		if bot.moonSharedTime == nil then
			bot.moonSharedTime = DotaTime()
		elseif bot.moonSharedTime < DotaTime() - 2.0 then
			bot.moonSharedTime = nil
			hEffectTarget = bot
			castReason = "自己吃"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local strongestAlly = nil
	local highestDamage = 0
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local teammate = GetTeamMember(i)
		if
			teammate ~= nil
			and teammate:IsAlive()
			and teammate:GetAttackDamage() > highestDamage
			and not teammate:HasModifier("modifier_item_moon_shard_consumed")
		then
			strongestAlly = teammate
			highestDamage = teammate:GetAttackDamage()
		end
	end
	if strongestAlly ~= nil then
		if bot.moonSharedTime == nil then
			bot.moonSharedTime = DotaTime()
		elseif bot.moonSharedTime < DotaTime() - 3.0 then
			bot.moonSharedTime = nil
			hEffectTarget = strongestAlly
			castReason = "给队友"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_nullifier"] = function(item)
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange)
			and not botTarget:HasModifier("modifier_item_nullifier_mute")
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_orchid"] = function(item)
	local castRange = 900 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local hMenace = Fu.GetRightclickMenaceLock(bot, castRange, "silence")
	if hMenace ~= nil and Usage.IsWithoutSpellShield(hMenace) then
		return BOT_ACTION_DESIRE_HIGH, hMenace, castType, "silence carry"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValid(enemy) and Fu.CanCastOnNonMagicImmune(enemy) and Usage.IsWithoutSpellShield(enemy) then
			if enemy:IsChanneling() or enemy:IsCastingAbility() then
				hEffectTarget = enemy
				castReason = "打断:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Fu.IsRetreating(bot) then
				if not Fu.IsDisabled(enemy) then
					hEffectTarget = enemy
					castReason = "撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_phase_boots"] = function(item)
	local castType = "none"
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
	local actionType = bot:GetCurrentActionType()
	if
		actionType == BOT_ACTION_TYPE_MOVE_TO
		or actionType == BOT_ACTION_TYPE_MOVE_TO_DIRECTLY
		or actionType == BOT_ACTION_TYPE_ATTACKMOVE
		or Fu.IsRunning(bot)
	then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "phase: moving"
	end
	if Fu.IsGoingOnSomeone(bot) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "phase: chasing"
	end
	if Fu.IsRetreating(bot) then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "phase: retreat"
	end
	if #enemyHeroes > 0 then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, "phase: near enemy"
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_pipe"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValid(ally)
			and not ally:IsIllusion()
			and ally:GetHealth() / ally:GetMaxHealth() < 0.4
			and #nearbyEnemies > 0
		then
			hEffectTarget = ally
			castReason = "保护队友:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	local alliesAround = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
	local enemiesAround = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	local enemyTowers = bot:GetNearbyTowers(1200, true)
	if #alliesAround >= 2 and #enemiesAround >= 2 or #enemiesAround >= 2 and #alliesAround + #enemyTowers >= 2 then
		hEffectTarget = bot
		castReason = "保护团队"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_power_treads"] = function(item)
	if useDefaultItem then
		return 0
	end
	local currentStat = item:GetPowerTreadsStat()
	if currentStat == ATTRIBUTE_INTELLECT then
		currentStat = ATTRIBUTE_AGILITY
	elseif currentStat == ATTRIBUTE_AGILITY then
		currentStat = ATTRIBUTE_INTELLECT
	end
	if
		(
			bot:HasModifier("modifier_flask_healing")
			or bot:HasModifier("modifier_clarity_potion")
			or bot:HasModifier("modifier_item_urn_heal")
			or bot:HasModifier("modifier_item_spirit_vessel_heal")
			or bot:HasModifier("modifier_bottle_regeneration")
		)
		and not Fu.IsGoingOnSomeone(bot)
		and not Fu.IsRetreating(bot)
		and not bot:WasRecentlyDamagedByAnyHero(5.0)
	then
		if currentStat ~= ATTRIBUTE_AGILITY then
			lastTreadsSwitchTime = DotaTime()
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	elseif
		Fu.IsRetreating(bot)
			and not Fu.IsRealInvisible(bot)
			and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE
		or Fu.IsNotAttackProjectileIncoming(bot, 1200)
		or botMode == BOT_MODE_EVASIVE_MANEUVERS
		or bot:HasModifier("modifier_sniper_assassinate")
		or Fu.GetHP(bot) < 0.2
		or currentStat == ATTRIBUTE_STRENGTH and Fu.GetHP(bot) < 0.3
	then
		if currentStat ~= ATTRIBUTE_STRENGTH then
			lastTreadsSwitchTime = DotaTime()
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	elseif DotaTime() - (bot._ptSpellSwitchAt or -999) < 3 then
		-- Switched to Intelligence for a spell: leave it for 3s instead of switching straight back.
		return BOT_ACTION_DESIRE_NONE
	elseif Fu.IsGoingOnSomeone(bot) then
		if Fu.ShouldSwitchPTStat(bot, item) and lastTreadsSwitchTime < DotaTime() - 0.2 then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	elseif Fu.ShouldSwitchPTStat(bot, item) and lastTreadsSwitchTime < DotaTime() - 0.2 then
		return BOT_ACTION_DESIRE_HIGH, nil, "none"
	end
	return BOT_ACTION_DESIRE_NONE
end
local lastTreeCutTime = 0
Usage.ConsiderItemDesire["item_quelling_blade"] = function(item)
	local castRange = 450 + castRangeBonus
	local castType = "tree"
	local hEffectTarget = nil
	local castReason = nil
	if bot:HasModifier("modifier_furion_sprout_damage") then
		local sproutTrees = bot:GetNearbyTrees(280)
		if
			sproutTrees ~= nil
			and #sproutTrees >= 8
			and IsLocationVisible(GetTreeLocation(sproutTrees[1]))
			and IsLocationPassable(GetTreeLocation(sproutTrees[1]))
		then
			hEffectTarget = sproutTrees[1]
			castReason = "吃先知的树"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if DotaTime() < 0 and not enemyHasMonkeyKing then
		for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
			if GetSelectedHeroName(playerId) == "npc_dota_hero_monkey_king" then
				enemyHasMonkeyKing = true
			end
		end
	end
	if enemyHasMonkeyKing then
		local monkeyKing = nil
		for _, enemy in pairs(nearbyEnemies) do
			if enemy:IsAlive() and enemy:GetUnitName() == "npc_dota_hero_monkey_king" then
				monkeyKing = enemy
				break
			end
		end
		if monkeyKing ~= nil and Fu.IsInRange(bot, monkeyKing, castRange) then
			local nearbyTrees = bot:GetNearbyTrees(castRange)
			for _, tree in pairs(nearbyTrees) do
				local treeLocation = GetTreeLocation(tree)
				if GetUnitToLocationDistance(monkeyKing, treeLocation) < 30 then
					castReason = "砍大圣的树"
					return BOT_ACTION_DESIRE_HIGH, tree, castType, castReason
				end
			end
		end
	end
	if
		DotaTime() > lastTreeCutTime + 0.8 and (Fu.IsGoingOnSomeone(bot) or Fu.IsFarming(bot) or Fu.IsRetreating(bot))
	then
		lastTreeCutTime = DotaTime()
		local treeRange = 350
		local nearbyTrees = bot:GetNearbyTrees(treeRange)
		local treeCount = #nearbyTrees
		if treeCount >= 1 then
			for i = 1, treeCount do
				local tree = nearbyTrees[i]
				if bot:IsFacingLocation(GetTreeLocation(tree), 7) then
					castReason = "开视野"
					return BOT_ACTION_DESIRE_HIGH, tree, castType, castReason
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_refresher"] = function(item)
	local castRange = 1000
	local castType = "none"
	local hEffectTarget = nil
	local castReason = "刷新技能"
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local heroName = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	if BotBuild ~= nil and BotBuild.CanUseRefresherShard ~= nil then
		if BotBuild.CanUseRefresherShard() then
			Usage.LogRefresher(item, "hero-rule", heroName, -1)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		return BOT_ACTION_DESIRE_NONE
	end
	if #enemyHeroes == 0 or not (Fu.IsGoingOnSomeone(bot) or Fu.IsInTeamFight(bot)) then
		Fu.RefresherResetHold(bot)
		return BOT_ACTION_DESIRE_NONE
	end
	-- #47 (maintainer, 2026-11-21): the ultimate in its refresh window; a useful spell (learned, not passive, not a
	-- toggle, cooldown 8s+) still ready holds the refresh up to 1s so the hero casts it first; the mana gate is the
	-- refresher and the ultimate (needed=). The other useful spells on cooldown are optional (optional=, their mana):
	-- they come back too and are cast again if mana is left (maintainer, 2026-11-22: "zeus could refresher + wrath
	-- only, refreshed nimbus is optional"). Fu.RefresherPlan, bots/lib/systems/refresher_rules.lua.
	local plan = Fu.RefresherPlan(bot, item)
	if plan.step == "go" then
		Fu.RefresherResetHold(bot)
		Usage.LogRefresher(item, "ult", heroName, plan.needed, plan.othersReady, plan.combo, plan.optional)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if plan.step == "hold" and plan.holdStarted then
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s refresher-hold others-ready=%d ready=%s mana=%d needed=%d optional=%d combo=%s",
				DotaTime(),
				heroName,
				plan.othersReady,
				plan.ready,
				bot:GetMana(),
				plan.needed,
				plan.optional or 0,
				plan.combo
			)
		)
	elseif plan.step == "mana" and DotaTime() >= (bot._refresherSkipLogAt or -999) then
		-- Only the mana is short (the ultimate is in its window): say so, every 10s at most.
		bot._refresherSkipLogAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s refresher-skip why=mana item=%s mana=%d needed=%d optional=%d itemCost=%d others-ready=%d combo=%s",
				DotaTime(),
				heroName,
				item:GetName(),
				bot:GetMana(),
				plan.needed,
				plan.optional or 0,
				item:GetManaCost(),
				plan.othersReady,
				plan.combo
			)
		)
	end
	return BOT_ACTION_DESIRE_NONE
end
-- One line per refresh: which rule, the mana before it and what it needed, the useful spells still ready and the
-- combo it brings back; needed: the gate (refresher + ultimate), optional: the mana of the other spells it brings
-- back (-1 / "-": a hero file's own rule).
function Usage.LogRefresher(item, why, heroName, needed, othersReady, combo, optional)
	local ultimate = Fu.GetUltimateAbility(bot)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s refresher why=%s item=%s mana=%d needed=%d optional=%d itemCost=%d ult=%s ultCd=%.0f others-ready=%d combo=%s",
			DotaTime(),
			heroName,
			why,
			item:GetName(),
			bot:GetMana(),
			needed,
			optional or -1,
			item:GetManaCost(),
			ultimate ~= nil and ultimate:GetName() or "-",
			ultimate ~= nil and ultimate:GetCooldownTimeRemaining() or -1,
			othersReady or -1,
			combo or "-"
		)
	)
end
Usage.ConsiderItemDesire["item_refresher_shard"] = function(item)
	return Usage.ConsiderItemDesire["item_refresher"](item)
end
Usage.ConsiderItemDesire["item_ultimate_scepter_roshan"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if item:IsFullyCastable() then
		hEffectTarget = bot
		castReason = "吃A杖"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_aghanims_shard_roshan"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if item:IsFullyCastable() then
		hEffectTarget = bot
		castReason = "吃魔晶"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_rod_of_atos"] = function(item)
	local castRange = 1100 + castRangeBonus
	local castType = "unit"
	if item:GetName() == "item_gungir" then
		castType = "ground"
	end
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		if
			Fu.IsValid(enemy)
			and enemy:IsChanneling()
			and enemy:HasModifier("modifier_teleporting")
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Fu.CanCastOnTargetAdvanced(enemy)
		then
			hEffectTarget = enemy
			castReason = "打断:" .. Fu.Chat.GetNormName(hEffectTarget)
			if item:GetName() == "item_gungir" then
				hEffectTarget = hEffectTarget:GetLocation()
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		botMode == BOT_MODE_RETREAT
		and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_MODERATE
		and Fu.IsValid(enemyHeroes[1])
		and Fu.CanCastOnNonMagicImmune(enemyHeroes[1])
		and Fu.CanCastOnTargetAdvanced(enemyHeroes[1])
		and not Fu.IsDisabled(enemyHeroes[1])
	then
		hEffectTarget = enemyHeroes[1]
		castReason = "撤退了"
		if item:GetName() == "item_gungir" then
			hEffectTarget = hEffectTarget:GetLocation()
		end
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and not Fu.IsDisabled(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and GetUnitToUnitDistance(botTarget, bot) <= castRange
			and Fu.IsMoving(botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			if item:GetName() == "item_gungir" then
				hEffectTarget = hEffectTarget:GetLocation()
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_satanic"] = function(item)
	local castRange = bot:GetAttackRange() + 250
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	if
		bot:OriginalGetHealth() / bot:OriginalGetMaxHealth() < 0.62
		and #enemyHeroes > 0
		and (
			Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, castRange)
			or Fu.IsValidHero(enemyHeroes[1]) and Fu.IsInRange(bot, enemyHeroes[1], castRange)
		)
	then
		hEffectTarget = botTarget
		castReason = "进攻"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Shadow Amulet (game files: allied hero target, range 600, cooldown 18s, fade 1.25s).
-- Self: while running away from an enemy hero, or when a stun projectile is coming (invisible
-- while stunned, nothing can target it). Ally in range: stunned, about to be stunned, or running
-- away hurt. Never on a rooted hero or one already revealed (Dust, Amplify Damage), never near an
-- enemy tower. During a teleport it is cast from the top of the item think (AmuletDuringTeleport),
-- since item use is off while channelling.
local function AmuletHidden(unit)
	return unit:IsInvisible()
		or unit:HasModifier("modifier_invisible")
		or unit:HasModifier("modifier_item_glimmer_cape")
		or unit:HasModifier("modifier_item_shadow_amulet_fade")
end
local function AmuletRevealed(unit)
	return unit:IsRooted()
		or unit:HasModifier("modifier_slardar_amplify_damage")
		or unit:HasModifier("modifier_item_dustofappearance")
end
local function AmuletLog(target, why)
	if DotaTime() < (bot._amuletLogAt or -999) then
		return
	end
	bot._amuletLogAt = DotaTime() + 2
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s shadow-amulet target=%s why=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			why
		)
	)
end
Usage.ConsiderItemDesire["item_shadow_amulet"] = function(item)
	local castType = "unit"
	local range = 600 + castRangeBonus
	if not AmuletHidden(bot) and not AmuletRevealed(bot) and #(bot:GetNearbyTowers(888, true) or {}) == 0 then
		local foes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
		if Fu.IsStunProjectileIncoming(bot, 1000) then
			AmuletLog(bot, "stun-incoming")
			return BOT_ACTION_DESIRE_HIGH, bot, castType, "stun-incoming"
		end
		if #foes > 0 and (botMode == BOT_MODE_RETREAT or Fu.IsRetreating(bot)) and not Fu.IsGoingOnSomeone(bot) then
			AmuletLog(bot, "running-away")
			return BOT_ACTION_DESIRE_HIGH, bot, castType, "running-away"
		end
	end
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, range, false, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValid(ally)
			and ally ~= bot
			and not ally:IsIllusion()
			and not ally:IsMagicImmune()
			and not AmuletHidden(ally)
			and not AmuletRevealed(ally)
			and #(ally:GetNearbyTowers(888, true) or {}) == 0
		then
			local why = nil
			if ally:IsStunned() then
				why = "ally-stunned"
			elseif Fu.IsStunProjectileIncoming(ally, 1000) then
				why = "ally-stun-incoming"
			elseif
				Fu.IsRetreating(ally)
				and ally:GetHealth() / math.max(1, ally:GetMaxHealth()) < 0.5
				and #(ally:GetNearbyHeroes(900, true, BOT_MODE_NONE) or {}) > 0
			then
				why = "ally-running-away"
			end
			if why ~= nil then
				AmuletLog(ally, why)
				return BOT_ACTION_DESIRE_HIGH, ally, castType, why
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Teleporting with an enemy hero near: cast it on self during the channel. The amulet does not
-- cancel channels (DOTA_ABILITY_BEHAVIOR_IGNORE_CHANNEL in the game files), so the 1.25s fade
-- runs inside the TP. Casting it before the TP would not work: the TP is an item cast, which
-- breaks the invisibility, and item use is held while the amulet fade is on. True when cast.
function Usage.AmuletDuringTeleport()
	local slot = bot:FindItemSlot("item_shadow_amulet")
	if slot < 0 or slot > 5 then
		return false
	end
	local amulet = bot:GetItemInSlot(slot)
	if amulet == nil or not Fu.CanCastAbility(amulet) or AmuletHidden(bot) or AmuletRevealed(bot) then
		return false
	end
	if #(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) == 0 then
		return false
	end
	AmuletLog(bot, "during-teleport")
	bot:Action_UseAbilityOnEntity(amulet, bot)
	return true
end
Usage.ConsiderItemDesire["item_sheepstick"] = function(item)
	local castRange = 800 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local hMenace = Fu.GetRightclickMenaceLock(bot, castRange, "hex")
	if hMenace ~= nil and Usage.IsWithoutSpellShield(hMenace) then
		return BOT_ACTION_DESIRE_HIGH, hMenace, castType, "hex carry"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValid(enemy) and Fu.CanCastOnNonMagicImmune(enemy) and Usage.IsWithoutSpellShield(enemy) then
			if enemy:IsChanneling() or enemy:IsCastingAbility() then
				hEffectTarget = enemy
				castReason = "打断:" .. Fu.Chat.GetNormName(hEffectTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Fu.IsRetreating(bot) then
				if not Fu.IsDisabled(enemy) and not enemy:IsDisarmed() then
					hEffectTarget = enemy
					castReason = "撤退:" .. Fu.Chat.GetNormName(hEffectTarget)
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsDisabled(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Usage.IsWithoutSpellShield(botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_shivas_guard"] = function(item)
	local radius = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, radius + 50, true, BOT_MODE_NONE)
	local enemyCreeps = bot:GetNearbyCreeps(radius, true)
	if #enemyCreeps >= 6 or #enemyHeroes >= 1 then
		hEffectTarget = bot
		castReason = "启动希瓦"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_silver_edge"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if
		Fu.IsGoingOnSomeone(bot)
		and not bot:HasModifier("modifier_slardar_amplify_damage")
		and not bot:HasModifier("modifier_item_dustofappearance")
		and #nearbyEnemyTowers == 0
	then
		if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, 2400) and Fu.CanCastOnMagicImmune(botTarget) then
			local towersNearTarget = botTarget:GetNearbyTowers(888, false)
			if #towersNearTarget == 0 then
				hEffectTarget = botTarget
				castReason = "破坏被动:" .. Fu.Chat.GetNormName(botTarget)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return Usage.ConsiderItemDesire["item_invis_sword"](item)
end
Usage.ConsiderItemDesire["item_solar_crest"] = function(item)
	local castRange = 1000
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), 1000)
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValidHero(ally)
			and Fu.IsInRange(bot, ally, castRange)
			and not ally:HasModifier("modifier_legion_commander_press_the_attack")
			and not ally:IsMagicImmune()
			and not ally:IsInvulnerable()
			and ally:CanBeSeen()
		then
			if not ally:IsBot() and ally:GetAttackTarget() ~= nil and ally:GetMaxHealth() - ally:GetHealth() >= 120 then
				hEffectTarget = ally
				castReason = "Solar Crest"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if Fu.IsGoingOnSomeone(ally) then
				local allyTarget = Fu.GetProperTarget(ally)
				if
					Fu.IsValidHero(allyTarget)
					and ally:IsFacingLocation(allyTarget:GetLocation(), 20)
					and Fu.IsInRange(ally, allyTarget, ally:GetAttackRange() + 100)
				then
					hEffectTarget = ally
					castReason = "Solar Crest"
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_sphere"] = function(item)
	local castRange = 700 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	-- (#134) Incoming projectiles by time to impact (was: any unit-target spell projectile within 800). Skillshots:
	-- Linken's blocks targeted spells only (Valve item text), so linear projectiles are not answered here.
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValidHero(ally)
			and ally ~= bot
			and not ally:IsMagicImmune()
			and not ally:IsInvulnerable()
			and not ally:IsIllusion()
			and not ally:HasModifier("modifier_item_sphere_target")
			and not ally:HasModifier("modifier_antimage_spell_shield")
		then
			local projectile, timing =
				Usage.TimedTrackingProjectile(item, ally, Fu.FindUnitTargetProjectileIncoming, 2000)
			local caster, ability = nil, nil
			if projectile == nil then
				caster, ability = Fu.FindWillBeCastUnitTargetSpell(ally, 1200)
			end
			-- #343: Spirit Breaker's charge at the ally about to land. Charge of Darkness is a unit-target spell
			-- (datafeed hero 71, behavior unit target); that Linken's blocks it on contact is unverified (no game data).
			if projectile == nil and caster == nil then
				local breaker, chargeAbility, chargeTiming = Usage.ChargeThreat(item, ally)
				if breaker ~= nil then
					pcall(Usage.LogDodge, item, ally, "charge", nil, breaker, chargeAbility, chargeTiming)
					return BOT_ACTION_DESIRE_HIGH, ally, castType, "帮助队友"
				end
			end
			if projectile ~= nil or caster ~= nil or bot:GetHealth() < 150 then
				if projectile ~= nil or caster ~= nil then
					local why = projectile ~= nil and "projectile" or "will-cast"
					pcall(Usage.LogDodge, item, ally, why, projectile, caster, ability, timing)
				end
				hEffectTarget = ally
				castReason = "帮助队友"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, 2400) and not Fu.IsInRange(bot, botTarget, 800) then
		if #allyHeroes >= 2 then
			local closestAlly = nil
			local closestDistance = 9999
			for _, ally in pairs(allyHeroes) do
				if
					ally ~= bot
					and not ally:IsIllusion()
					and Fu.IsInRange(ally, botTarget, closestDistance)
					and not ally:HasModifier("modifier_item_sphere_target")
					and not ally:HasModifier("modifier_antimage_spell_shield")
				then
					closestAlly = ally
					closestDistance = GetUnitToUnitDistance(botTarget, ally)
					if Fu.IsHumanPlayer(ally) then
						break
					end
				end
			end
			if closestAlly ~= nil then
				hEffectTarget = closestAlly
				castReason = "先给前排套上"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_spirit_vessel"] = function(item)
	return Usage.ConsiderItemDesire["item_urn_of_shadows"](item)
end
-- Essence Distiller on the ground (datafeed: placed on the ground it stays dormant 15s, latches onto
-- the first enemy within 450 and gives True Sight and shared vision on it; cast range 850, items.txt
-- AbilityCastRange of item_essence_distiller, 2026-12-11: the datafeed's 1000 is not the game's). Used
-- on an enemy hero seen turning invisible in the last 4s whose last spot is within cast range and
-- still in our vision, when the bot has no Dust ready to do it. [SHy-ITEM] distiller-ground.
-- Enemy heroes seen turning invisible, kept 4s (Dust keeps its own copy with its own logs). The
-- reveal order is Dust, then a Sentry (plain or from a dispenser), then the Distiller: each one
-- holds back while one earlier in the order is ready.
-- Sentry and distiller reveal helpers share one chunk local (the 200-local limit).
local Reveal = {}
function Reveal.TrackFaders()
	local now = DotaTime()
	bot._faders = bot._faders or {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.IsUnitWillGoInvisible(enemy)
			and not Fu.HasInvisCounterBuff(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
		then
			bot._faders[enemy:GetPlayerID()] = { t = now, loc = enemy:GetLocation(), name = enemy:GetUnitName() }
		end
	end
	for playerId, fader in pairs(bot._faders) do
		if now - fader.t > 4 or not IsHeroAlive(playerId) then
			bot._faders[playerId] = nil
		end
	end
end
function Reveal.ReadyMainItem(name)
	local slot = bot:FindItemSlot(name)
	if slot < 0 or slot > 5 then
		return nil
	end
	local item = bot:GetItemInSlot(slot)
	if item ~= nil and Fu.CanCastAbility(item) then
		return item
	end
	return nil
end
function Reveal.SentryReady()
	if Reveal.ReadyMainItem("item_ward_sentry") ~= nil then
		return true
	end
	local dispenser = Reveal.ReadyMainItem("item_ward_dispenser")
	return dispenser ~= nil and (dispenser:GetSecondaryCharges() or 0) > 0
end
-- A fader out of sight whose last spot is within maxDist and still in our vision. Faders in skip
-- (playerId -> DotaTime until which he is passed over) are passed over.
function Reveal.FaderSpot(maxDist, skip)
	Reveal.TrackFaders()
	Reveal.Rules = Reveal.Rules or require(GetScriptDirectory() .. "/lib/systems/invis_counter_rules")
	local now = DotaTime()
	for playerId, fader in pairs(bot._faders) do
		local info = GetHeroLastSeenInfo(playerId)
		local lastSeen = info ~= nil and info[1] or nil
		-- In sight this frame: his handle's spot, not a last-seen spot from before a teleport (FaderPlace).
		local loc, gone = Reveal.Rules.FaderPlace(
			fader.t == now,
			fader.loc,
			lastSeen ~= nil and lastSeen.location or nil,
			lastSeen ~= nil and lastSeen.time_since_seen or nil
		)
		local skipped = skip ~= nil and (skip[playerId] or -1) > now
		if gone and not skipped and GetUnitToLocationDistance(bot, loc) <= maxDist and IsLocationVisible(loc) then
			return playerId, loc, fader.name
		end
	end
	return nil
end
function Reveal.Log(item, who, dist)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s %s-reveal on %s dist=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			item,
			(string.gsub(tostring(who), "npc_dota_hero_", "")),
			math.floor(dist)
		)
	)
end
-- Sentry spot for a fader: cast range 500, True Sight 1050 (game files). The ward goes on his
-- last spot when that is within 500, else 480 toward it.
function Reveal.SentrySpotFor(loc)
	local botLocation = bot:GetLocation()
	local dx, dy = loc.x - botLocation.x, loc.y - botLocation.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len <= 500 then
		return loc
	end
	return Vector(botLocation.x + dx / len * 480, botLocation.y + dy / len * 480, loc.z)
end
-- #612 (game 276; maintainer, 2026-12-28: "supports may plant sentry mid fights or chasing invisible enemies when
-- needed"): a sentry in a fight, not only on a hero seen fading. Supports carry a Ward Dispenser, and the fight plant
-- below was only on the plain Sentry Ward's rule, so it never ran for them (game 276: Io and Techies kept 2 sentries in
-- their dispensers most of the game). Skipped players (playerId -> DotaTime) are passed over. Returns playerId, spot,
-- hero name and why:
--   fight  the bot goes on someone and a visible enemy hero within 900 can go invisible and is not revealed (the old
--          plain-sentry rule; no Dust gate, a Dust can't reveal him before he vanishes);
--   chase  the bot goes on someone and an enemy hero who can go invisible vanished within 900 in the last 2 s at a spot
--          still in our vision (not in fog);
--   hit    as chase, but he hit the bot in the last 2 s (invis_counter_rules.lua UnseenSentryReason).
-- With a Dust ready only "fight" (the Dust rule covers a hero already gone).
function Reveal.FightSpot(skip, dustReady)
	Reveal.Rules = Reveal.Rules or require(GetScriptDirectory() .. "/lib/systems/invis_counter_rules")
	local now = DotaTime()
	local goingOn = Fu.IsGoingOnSomeone(bot)
	bot._invisCapable = bot._invisCapable or {}
	if goingOn then
		for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
			if
				Fu.IsValidHero(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
				and Fu.IsInRange(bot, enemy, 900)
				and Fu.CanCastOnMagicImmune(enemy)
				and Fu.HasInvisibilityOrItem(enemy)
				and not Fu.HasInvisCounterBuff(enemy)
			then
				local playerId = enemy:GetPlayerID()
				bot._invisCapable[playerId] = true
				if skip == nil or (skip[playerId] or -1) <= now then
					return playerId, enemy:GetLocation(), enemy:GetUnitName(), "fight"
				end
			end
		end
	end
	if dustReady or not goingOn and not bot:WasRecentlyDamagedByAnyHero(Reveal.Rules.HIT_SECONDS) then
		return nil
	end
	local okR, roles = pcall(require, GetScriptDirectory() .. "/lib/data/hero_roles_map")
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if skip == nil or (skip[playerId] or -1) <= now then
			local name = GetSelectedHeroName(playerId)
			local capable = bot._invisCapable[playerId] == true
				or okR and type(roles) == "table" and roles.InvisHeroes ~= nil and roles.InvisHeroes[name] == 1
			local info = capable and GetHeroLastSeenInfo(playerId) or nil
			local lastSeen = info ~= nil and info[1] or nil
			if lastSeen ~= nil then
				-- His spot and 300 beyond it (seen from the bot) in our vision: one who just walked out of our vision
				-- is in the fog, and a sentry gives no vision of its own (datafeed item 43: "Does not grant ground
				-- vision"). As the Dust's fog-vanish rule checks a spot behind him.
				local spot = lastSeen.location
				local myLocation = bot:GetLocation()
				local dx, dy = spot.x - myLocation.x, spot.y - myLocation.y
				local len = math.max(1, math.sqrt(dx * dx + dy * dy))
				local beyond = Vector(spot.x + dx / len * 300, spot.y + dy / len * 300, spot.z)
				local why = Reveal.Rules.UnseenSentryReason({
					alive = IsHeroAlive(playerId),
					capable = true,
					sinceSeen = lastSeen.time_since_seen,
					dist = GetUnitToLocationDistance(bot, lastSeen.location),
					spotVisible = IsLocationVisible(spot) and IsLocationVisible(beyond),
					goingOn = goingOn,
					hit = bot:WasRecentlyDamagedByPlayer(playerId, Reveal.Rules.HIT_SECONDS),
				})
				if why ~= nil then
					return playerId, lastSeen.location, name, why
				end
			end
		end
	end
	return nil
end
-- No sentry where True Sight already is (our towers, an allied sentry or Gem: Site.IsLocationHaveTrueSight),
-- and none closer than 1050 (sentry True Sight radius, game files) to an allied sentry, so the circles
-- do not overlap. User rule.
local function SentrySpotUseless(spot)
	local SENTRY_SIGHT = 1050
	if Fu.Site.IsLocationHaveTrueSight(spot) then
		return "true-sight"
	end
	for _, ward in pairs(GetUnitList(UNIT_LIST_ALLIED_WARDS) or {}) do
		if
			Fu.IsValid(ward)
			and ward:GetUnitName() == "npc_dota_sentry_wards"
			and GetUnitToLocationDistance(ward, spot) < SENTRY_SIGHT
		then
			return "sentry-near"
		end
	end
	return nil
end
Usage.SentrySpotUseless = SentrySpotUseless
function Usage.ConsiderSentryReveal(item, isDispenser)
	-- A dispenser with observers only has no sentry to plant: no fader or fight scan for it.
	if isDispenser and (item:GetSecondaryCharges() or 0) <= 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	local dustReady = Reveal.ReadyMainItem("item_dust") ~= nil
	-- Game 037: a skip cleared the fader and the next think re-added him (up to 30 lines/s). A skipped
	-- fader is now passed over for 5s, so the skip is logged once per fader per 5s.
	bot._sentrySkipUntil = bot._sentrySkipUntil or {}
	local pid, loc, who, fightWhy = nil, nil, nil, nil
	if not dustReady then
		pid, loc, who = Reveal.FaderSpot(500 + 1000, bot._sentrySkipUntil)
	end
	-- #612: no fader, then a fight or a chase (Reveal.FightSpot), for the dispenser as for the plain sentry.
	if pid == nil then
		pid, loc, who, fightWhy = Reveal.FightSpot(bot._sentrySkipUntil, dustReady)
	end
	if pid == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	do
		local why = SentrySpotUseless(loc) or SentrySpotUseless(Reveal.SentrySpotFor(loc))
		if why ~= nil then
			bot._sentrySkipUntil[pid] = DotaTime() + 5
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s sentry-skip on %s why=%s hold=5s by=%s",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					(string.gsub(tostring(who), "npc_dota_hero_", "")),
					why,
					fightWhy or "fader"
				)
			)
			return BOT_ACTION_DESIRE_NONE
		end
	end
	if isDispenser then
		if (item:GetSecondaryCharges() or 0) <= 0 then
			return BOT_ACTION_DESIRE_NONE
		end
		-- Toggle state true = observer (game 032). Switch to sentry first and cast on a later think;
		-- not with no observers in it (a sentry-only dispenser plants sentries, c428dc4), and at most
		-- one switch a second.
		local toggleOk, toggleState = pcall(function()
			return item:GetToggleState()
		end)
		if toggleOk and toggleState == true and (item:GetCurrentCharges() or 0) > 0 then
			if DotaTime() < (bot._revealToggleAt or -99) + 1 then
				return BOT_ACTION_DESIRE_NONE
			end
			bot._revealToggleAt = DotaTime()
			return BOT_ACTION_DESIRE_HIGH, bot, "unit", "dispenser-to-sentry"
		end
	end
	if fightWhy ~= nil then
		-- One plant order per hero per 2 s: a cast that does not go off is not ordered (and logged) every think.
		bot._sentrySkipUntil[pid] = DotaTime() + 2
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s sentry-fight item=%s on %s why=%s dist=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				isDispenser and "dispenser" or "sentry",
				(string.gsub(tostring(who), "npc_dota_hero_", "")),
				fightWhy,
				math.floor(GetUnitToLocationDistance(bot, loc))
			)
		)
		return BOT_ACTION_DESIRE_HIGH, Reveal.SentrySpotFor(loc), "ground", "sentry-fight"
	end
	bot._faders[pid] = nil
	Reveal.Log(isDispenser and "dispenser-sentry" or "sentry", who, GetUnitToLocationDistance(bot, loc))
	return BOT_ACTION_DESIRE_HIGH, Reveal.SentrySpotFor(loc), "ground", "sentry-reveal"
end
Usage.ConsiderItemDesire["item_ward_dispenser"] = function(item)
	return Usage.ConsiderSentryReveal(item, true)
end
local function DistillerGroundSpot()
	if Reveal.ReadyMainItem("item_dust") ~= nil or Reveal.SentryReady() then
		return nil
	end
	local UrnRules = require(GetScriptDirectory() .. "/lib/systems/urn_rules")
	local pid, loc, who = Reveal.FaderSpot(UrnRules.CastRange("item_essence_distiller") + castRangeBonus)
	if pid ~= nil then
		bot._faders[pid] = nil
		return loc, who
	end
	return nil
end
-- #15: one throttled line per Urn family cast decision (attack or heal), with the distance to the target and the
-- range used (base from game values plus Aether Lens); over = dist - range (> 0: the bot walks in first).
-- [SHy-ITEM] t= <hero> urn-cast item= kind= target= dist= range= over= (at most every 2s per bot).
function Usage.LogUrnCast(itemName, kind, target, range)
	if DotaTime() < (bot._urnCastLogAt or -999) or target == nil then
		return
	end
	bot._urnCastLogAt = DotaTime() + 2
	local dist = GetUnitToUnitDistance(bot, target) or 0
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s urn-cast item=%s kind=%s target=%s dist=%d range=%d over=%d",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			(string.gsub(tostring(itemName), "^item_", "")),
			kind,
			(string.gsub(tostring(target:GetUnitName()), "npc_dota_hero_", "")),
			math.floor(dist),
			math.floor(range),
			math.floor(dist - range)
		)
	)
end
Usage.ConsiderItemDesire["item_essence_distiller"] = function(item)
	if item:GetCurrentCharges() == 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	do
		local spot, who = DistillerGroundSpot()
		if spot ~= nil then
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s distiller-ground on %s dist=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					(string.gsub(tostring(who), "npc_dota_hero_", "")),
					math.floor(GetUnitToLocationDistance(bot, spot))
				)
			)
			return BOT_ACTION_DESIRE_HIGH, spot, "ground", "distiller-reveal"
		end
	end
	-- #15: items.txt AbilityCastRange 850 (was 950). [SHy-ITEM] urn-cast item= dist= range= over=.
	local UrnRules = require(GetScriptDirectory() .. "/lib/systems/urn_rules")
	local castRange = UrnRules.CastRange("item_essence_distiller") + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and (
				Fu.CanCastOnNonMagicImmune(botTarget)
					and Fu.IsInRange(bot, botTarget, castRange)
					and not botTarget:HasModifier("modifier_item_urn_damage")
					and not botTarget:HasModifier("modifier_item_spirit_vessel_damage")
					and not botTarget:HasModifier("modifier_item_essence_distiller_damage")
					and not botTarget:HasModifier("modifier_arc_warden_tempest_double")
					and (Fu.GetHP(botTarget) < 0.95 or Fu.IsInRange(bot, botTarget, 700))
				or botTarget:HasModifier("modifier_invoker_cold_snap_freeze")
			)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			Usage.LogUrnCast("item_essence_distiller", "attack", hEffectTarget, castRange)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if bot:GetActiveMode() ~= BOT_MODE_ROSHAN then
		local allyHeroes = Fu.GetNearbyHeroes(bot, castRange + 80, false, BOT_MODE_NONE)
		local healTarget = nil
		local lowestHealth = 99999
		for _, ally in pairs(allyHeroes) do
			if
				Fu.IsValid(ally)
				and not ally:IsIllusion()
				and ally:DistanceFromFountain() > 800
				and Fu.CanCastOnNonMagicImmune(ally)
				and not ally:WasRecentlyDamagedByAnyHero(3.1)
				and not ally:HasModifier("modifier_item_spirit_vessel_heal")
				and not ally:HasModifier("modifier_item_urn_heal")
				and not ally:HasModifier("modifier_item_essence_distiller_heal")
				and not ally:HasModifier("modifier_fountain_aura")
				and not ally:HasModifier("modifier_arc_warden_tempest_double")
				and ally:OriginalGetMaxHealth() - ally:OriginalGetHealth() > 450
				and #nearbyEnemies == 0
			then
				if ally:OriginalGetHealth() < lowestHealth then
					healTarget = ally
					lowestHealth = ally:OriginalGetHealth()
				end
			end
		end
		if healTarget ~= nil then
			hEffectTarget = healTarget
			castReason = "治疗:" .. Fu.Chat.GetNormName(hEffectTarget)
			Usage.LogUrnCast("item_essence_distiller", "heal", hEffectTarget, castRange)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_tango"] = function(item)
	if bot:DistanceFromFountain() < 3300 or bot:HasModifier("modifier_tango_heal") then
		return BOT_ACTION_DESIRE_NONE
	end
	if bot._lastTangoUseTime and DotaTime() - bot._lastTangoUseTime < 16 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local charges = item:GetCurrentCharges()
	if
		bot:GetLevel() <= 12
		and (#nearbyEnemies == 0 or botMode == BOT_MODE_LANING)
		and charges >= 1
		and DotaTime() > 10
		and DotaTime() > Fu.Role["fLastGiveTangoTime"] + 40.0
	then
		local allyHeroes = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
		for _, ally in pairs(allyHeroes) do
			if ally ~= bot then
				local tangoSlot = ally:FindItemSlot("item_tango")
				if
					tangoSlot == -1
					and not ally:IsIllusion()
					and ally:OriginalGetMaxHealth() - ally:OriginalGetHealth() > 200
					and not ally:HasModifier("modifier_tango_heal")
					and not ally:HasModifier("modifier_arc_warden_tempest_double")
					and not Fu.IsMeepoClone(bot)
					and not Fu.IsMeepoClone(ally)
					and Fu.Item.GetItemCount(ally, "item_tango_single") == 0
					and Fu.Item.GetEmptyInventoryAmount(ally) >= 4
				then
					Fu.Role["fLastGiveTangoTime"] = DotaTime()
					hEffectTarget = ally
					castReason = "分享队友吃树"
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				end
			end
		end
	end
	local tangoSingle = Fu.IsItemAvailable("item_tango_single")
	if tangoSingle ~= nil and tangoSingle:IsFullyCastable() then
		return 0
	end
	return Usage.ConsiderItemDesire["item_tango_single"](item)
end
Usage.ConsiderItemDesire["item_tango_single"] = function(item)
	if bot:DistanceFromFountain() < 3300 or bot:HasModifier("modifier_tango_heal") then
		return 0
	end
	if bot._lastTangoUseTime and DotaTime() - bot._lastTangoUseTime < 16 then
		return 0
	end
	local castType = "tree"
	local hEffectTarget = nil
	local castReason = nil
	local tangoHealAmount = item:GetName() == "item_tango" and 200 or 160
	local missingHealth = bot:OriginalGetMaxHealth() - bot:OriginalGetHealth()
	if bot:HasModifier("modifier_furion_sprout_damage") then
		local closeTrees = bot:GetNearbyTrees(280)
		if
			closeTrees ~= nil
			and #closeTrees >= 8
			and IsLocationVisible(GetTreeLocation(closeTrees[1]))
			and IsLocationPassable(GetTreeLocation(closeTrees[1]))
		then
			hEffectTarget = closeTrees[1]
			castReason = "吃先知的树"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		not bot:HasModifier("modifier_flask_healing") and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
	then
		local nearbyTrees = bot:GetNearbyTrees(800)
		local nearestTree = nearbyTrees[1]
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		local nearestEnemy = enemyHeroes[1]
		local enemyTowers = bot:GetNearbyTowers(1400, true)
		local nearestEnemyTower = enemyTowers[1]
		local hpRatio = Fu.GetHP(bot)
		if bot:GetActiveMode() == BOT_MODE_RETREAT and hpRatio > 0.35 and hpRatio < 0.95 and nearestTree ~= nil then
			local treeLocation = GetTreeLocation(nearestTree)
			if
				IsLocationVisible(treeLocation)
				and IsLocationPassable(treeLocation)
				and (#enemyTowers == 0 or GetUnitToLocationDistance(nearestEnemyTower, treeLocation) > 920)
			then
				hEffectTarget = nearestTree
				castReason = "retreat tango"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		local noEnemyClose = #enemyHeroes == 0 or nearestEnemy ~= nil and not Fu.IsInRange(bot, nearestEnemy, 400)
		if nearestTree ~= nil and missingHealth >= 350 and noEnemyClose then
			local treeLocation = GetTreeLocation(nearestTree)
			if
				IsLocationVisible(treeLocation)
				and IsLocationPassable(treeLocation)
				and (#enemyTowers == 0 or GetUnitToLocationDistance(nearestEnemyTower, treeLocation) > 920)
			then
				hEffectTarget = nearestTree
				castReason = "proactive heal"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if nearestTree ~= nil then
			local treeLocation = GetTreeLocation(nearestTree)
			if
				missingHealth > tangoHealAmount
				and IsLocationVisible(treeLocation)
				and IsLocationPassable(treeLocation)
				and (#enemyHeroes == 0 or not Fu.IsInRange(bot, nearestEnemy, 800))
				and (#enemyHeroes == 0 or GetUnitToLocationDistance(bot, treeLocation) * 1.6 < GetUnitToUnitDistance(
					bot,
					nearestEnemy
				))
				and (#enemyTowers == 0 or GetUnitToLocationDistance(nearestEnemyTower, treeLocation) > 920)
			then
				hEffectTarget = nearestTree
				castReason = "800码内的树"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		local allyTowers = bot:GetNearbyTowers(1100, false)
		if #allyTowers >= 1 and missingHealth > tangoHealAmount + 20 then
			local allyTower = allyTowers[1]
			if allyTower ~= nil then
				local treeSearchRadius = 1100 - GetUnitToUnitDistance(bot, allyTower)
				local towerTrees = bot:GetNearbyTrees(treeSearchRadius)
				local towerTree = towerTrees[1]
				if towerTree ~= nil then
					local treeLocation = GetTreeLocation(towerTree)
					if IsLocationVisible(treeLocation) and IsLocationPassable(treeLocation) then
						hEffectTarget = towerTree
						castReason = "吃塔下的树"
						return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
					end
				end
			end
		end
		local closeTrees = bot:GetNearbyTrees(280)
		if
			closeTrees[1] ~= nil
			and IsLocationVisible(GetTreeLocation(closeTrees[1]))
			and IsLocationPassable(GetTreeLocation(closeTrees[1]))
		then
			if missingHealth > tangoHealAmount then
				hEffectTarget = closeTrees[1]
				castReason = "近处的树"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if missingHealth > tangoHealAmount * 0.38 and bot:WasRecentlyDamagedByAnyHero(2.0) then
				hEffectTarget = closeTrees[1]
				castReason = "提前吃树"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if
		DotaTime() > 4 * 60 + 30
		and botTarget == nil
		and item:GetName() == "item_tango_single"
		and bot:DistanceFromFountain() > 3000
		and botMode ~= BOT_MODE_RUNE
	then
		local tangoSingleCount = Fu.Item.GetItemCount(bot, "item_tango_single")
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
		if tangoSingleCount >= 2 then
			local nearbyTrees = bot:GetNearbyTrees(1200)
			if
				nearbyTrees[1] ~= nil
				and IsLocationVisible(GetTreeLocation(nearbyTrees[1]))
				and IsLocationPassable(GetTreeLocation(nearbyTrees[1]))
				and #enemyHeroes == 0
			then
				hEffectTarget = nearbyTrees[1]
				castReason = "消耗共享吃树"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if DotaTime() > 7 * 60 + 30 then
			local nearbyTrees = bot:GetNearbyTrees(1200)
			if
				nearbyTrees[1] ~= nil
				and IsLocationVisible(GetTreeLocation(nearbyTrees[1]))
				and IsLocationPassable(GetTreeLocation(nearbyTrees[1]))
				and missingHealth > 60
				and #enemyHeroes == 0
			then
				hEffectTarget = nearbyTrees[1]
				castReason = "用掉共享吃树"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function Usage.GetLaningTPLocation(hero, tpDistance, botLocation)
	if GetGameMode() == GAMEMODE_1V1MID or GetGameMode() == GAMEMODE_MO then
		return nil, false
	end
	local lane
	local farFromLane = false
	if IsLanMode and IsLanMode() then
		local assignedLane = hero:GetAssignedLane()
		if assignedLane == LANE_TOP or assignedLane == LANE_MID or assignedLane == LANE_BOT then
			lane = assignedLane
		end
	end
	if lane == nil then
		local position = Fu.GetPosition(hero)
		if team == TEAM_RADIANT then
			if position == 1 then
				lane = LANE_BOT
			elseif position == 2 then
				lane = LANE_MID
			elseif position == 3 or position == 4 then
				lane = LANE_TOP
			elseif position == 5 then
				lane = LANE_BOT
			end
		elseif team == TEAM_DIRE then
			if position == 1 then
				lane = LANE_TOP
			elseif position == 2 then
				lane = LANE_MID
			elseif position == 3 or position == 4 then
				lane = LANE_BOT
			elseif position == 5 then
				lane = LANE_TOP
			end
		end
	end
	local laneAmount = GetAmountAlongLane(lane, botLocation)
	local laneFrontAmount = GetLaneFrontAmount(team, lane, false)
	if laneAmount.distance > tpDistance or laneAmount.amount < laneFrontAmount / 5 then
		farFromLane = true
	end
	local laneNames = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
	if farFromLane then
		pcall(
			NoLog,
			string.format(
				"[SHy-TP] diag-laning %s pos=%s assigned=%s chose=%s lan=%s",
				hero:GetUnitName(),
				tostring(Fu.GetPosition(hero)),
				tostring(laneNames[hero:GetAssignedLane()] or hero:GetAssignedLane()),
				tostring(laneNames[lane] or lane),
				tostring(IsLanMode and IsLanMode())
			)
		)
	end
	return GetLaneFrontLocation(team, lane, 100), farFromLane
end
-- Game 045, 43:55: this was our own creeps' front (GetLaneFrontLocation(team, lane, -950)), pushed deep to the
-- enemy side, so a defend TP landed at the far end of the lane while the enemy sieged our base. TP toward the
-- enemy wave instead: the TP lands at our building nearest it.
function Usage.GetDefendTPLocation(lane)
	return GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
end
function Usage.GetPushTPLocation(lane)
	local laneFront = GetLaneFrontLocation(team, lane, 0)
	local tpLocation = Fu.GetNearbyLocationToTp(laneFront)
	if Fu.GetLocationToLocationDistance(laneFront, tpLocation) < 2000 then
		return tpLocation
	end
end
function Usage.CanJuke()
	local allyTowers = bot:GetNearbyTowers(350, false)
	if
		allyTowers[1] ~= nil
		and allyTowers[1]:DistanceFromFountain() > bot:DistanceFromFountain() + 100
		and Fu.GetEnemyCount(bot, 700) == 0
	then
		return true
	end
	-- #375: a grave that outlasts the TP channel (and its margin), on a bot that leaves under it (self-cast, or
	-- retreating when it landed: Usage.LeavesUnderSave); the caster's own note counts (Usage.SaveBuffLeft).
	if Usage.SaveBuffCoversTp(3.0) and Usage.LeavesUnderSave() then
		return true
	end
	local enemyPlayers = GetTeamPlayers(GetOpposingTeam())
	local botHeightLevel = GetHeightLevel(bot:GetLocation())
	for i = 1, #enemyPlayers do
		local lastSeenInfo = GetHeroLastSeenInfo(enemyPlayers[i])
		if lastSeenInfo ~= nil then
			local lastSeen = lastSeenInfo[1]
			if lastSeen ~= nil and lastSeen.time_since_seen < 2.0 then
				if
					GetUnitToLocationDistance(bot, lastSeen.location) < 1300
					and GetHeightLevel(lastSeen.location) < botHeightLevel
				then
					return false
				end
				if GetUnitToLocationDistance(bot, lastSeen.location) < 600 then
					local enemyHeroes = Fu.GetNearbyHeroes(bot, 600, true, BOT_MODE_NONE)
					if #enemyHeroes == 0 then
						return false
					end
				end
			end
		end
	end
	local totalDamage = 0
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
	for _, enemy in pairs(enemyHeroes) do
		local damage = enemy:GetEstimatedDamageToTarget(true, bot, 4.0, DAMAGE_TYPE_ALL)
		totalDamage = totalDamage + damage
		if bot:OriginalGetHealth() <= totalDamage then
			return false
		end
	end
	return true
end
function Usage.GetNumHeroWithinRange(range)
	local enemyPlayers = GetTeamPlayers(GetOpposingTeam())
	local heroCount = 0
	for i = 1, #enemyPlayers do
		local lastSeenInfo = GetHeroLastSeenInfo(enemyPlayers[i])
		if lastSeenInfo ~= nil then
			local lastSeen = lastSeenInfo[1]
			if
				lastSeen ~= nil
				and lastSeen.time_since_seen < 2.0
				and GetUnitToLocationDistance(bot, lastSeen.location) < range
			then
				heroCount = heroCount + 1
			end
		end
	end
	return heroCount
end
function Usage.IsFarmingAlways(hero)
	local attackTarget = hero:GetAttackTarget()
	if
		Fu.IsValid(attackTarget)
		and attackTarget:GetTeam() == TEAM_NEUTRAL
		and not Fu.IsRoshan(attackTarget)
		and not Fu.IsKeyWordUnit("warlock", attackTarget)
		and Usage.GetNumEnemyNearby(GetAncient(team)) >= 2
	then
		return true
	end
	local allyHeroes = Fu.GetNearbyHeroes(hero, 800, false, BOT_MODE_NONE)
	-- Removed: an Intelligence hero hitting an ancient creep with fewer than 2 allies around was
	-- TP'd to its own Ancient, with no danger at all (game 019, 27:52: Lina from an ancient camp
	-- by the Radiant outpost to the Dire top T3). Only enemies at the base send a farmer home now.
	if Usage.GetNumEnemyNearby(GetAncient(team)) >= 4 and hero:DistanceFromFountain() >= 4800 and #allyHeroes < 2 then
		return true
	end
	return false
end
function Usage.IsBaseTowerDestroyed()
	for towerIndex = 9, 10, 1 do
		local tower = GetTower(team, towerIndex)
		if tower == nil or tower:GetHealth() / tower:GetMaxHealth() < 0.99 then
			return true
		end
	end
	return false
end
if bot.useProphetTP == nil then
	bot.useProphetTP = false
end
if bot.ProphetTPLocation == nil then
	bot.ProphetTPLocation = bot:GetLocation()
end
-- Markers inside the TP rule (#52). Game 063: item_tpscroll still took 23.8s of [SHy-PERFSUM] detail time (24.5s
-- in game 062) after the fountain check moved BaseUnderCreeps last, so the costly part is elsewhere.
-- Usage.TpTimed(name, fn, ...) calls fn(...) and adds its time to tpParts[name] ("tp:" names), printed by the
-- [SHy-TP] tp-throttle line below (not in detail=: PERFSUM lists only its top 10 there, and 16 more names would
-- push out the ones other checks read). The parts sit inside the rule's own time (rule= on that line), so their
-- sum is at most it; what is left is the rule's own code. Timing only: same calls, arguments and returns.
local tpParts = {}
local function TpTimedEnd(name, startedAt, ...)
	tpParts[name] = (tpParts[name] or 0) + (RealTime() - startedAt)
	return ...
end
function Usage.TpTimed(name, fn, ...)
	if RealTime == nil then
		return fn(...)
	end
	return TpTimedEnd(name, RealTime(), fn(...))
end
-- The TP rule's first gates (modifiers, rune mode, Roshan / Tormentor nearby), in one function so they are timed
-- together as tp:gates.
function Usage.TpGatesClosed()
	-- #348: the TP Scroll is ROOT_DISABLES (items.txt), so a leash (Dream Coil, Pounce) blocks it too.
	return botMode == BOT_MODE_RUNE
		or Fu.IsRootedOrLeashed(bot)
		or bot:HasModifier("modifier_item_armlet_unholy_strength")
		or bot:HasModifier("modifier_kunkka_x_marks_the_spot")
		or bot:HasModifier("modifier_teleporting")
		or bot:HasModifier("modifier_sniper_assassinate")
		or bot:HasModifier("modifier_viper_nethertoxin")
		or bot:HasModifier("modifier_oracle_false_promise_timer") and Fu.GetModifierTime(
			bot,
			"modifier_oracle_false_promise_timer"
		) <= 3.2
		or bot:HasModifier("modifier_jakiro_macropyre_burn") and Fu.GetModifierTime(
			bot,
			"modifier_jakiro_macropyre_burn"
		) >= 1.4
		or bot:HasModifier("modifier_arc_warden_tempest_double") and bot:GetRemainingLifespan() < 3.3
		or Fu.IsDoingRoshan(bot) and GetUnitToLocationDistance(bot, Fu.GetCurrentRoshanLocation()) <= 2800
		or bot._roshDipActive and bot:IsAlive() and GetUnitToLocationDistance(bot, Fu.GetCurrentRoshanLocation()) <= 3000
		or Fu.IsDoingTormentor(bot) and GetUnitToLocationDistance(bot, Fu.GetTormentorLocation(GetTeam())) <= 2800
end
-- The laning TP and the farm TP from the fountain (castReason 出去发育) wait while they would leave a fight (#12, game
-- 087 11:42-11:50: Zeus TP'd from mid to his bot lane with an enemy and an ally next to him, `foes=1 allies=1`, and
-- Lion and Puck ganked the maintainer at mid). Counts the visible enemy heroes within TempoRules.TP_DANGER_RADIUS of
-- the bot or of an allied hero (humans too) within that radius of it, and whether an enemy hero attacks one of our
-- towers within it; TempoRules.LaneTpBlocked decides. Logs [SHy-TP] tp-skip why=ally-in-danger at most every 5s.
-- Returns true when the TP waits.
function Usage.LaneTpBlocked(src)
	local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
	local radius = TempoRules.TP_DANGER_RADIUS
	local allies = {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			ally ~= bot
			and ally ~= nil
			and not ally:IsNull()
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(bot, ally) <= radius
		then
			allies[#allies + 1] = ally
		end
	end
	local enemyHeroes = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if enemy ~= nil and not enemy:IsNull() and enemy:IsAlive() and enemy:CanBeSeen() then
			enemyHeroes[#enemyHeroes + 1] = enemy
		end
	end
	local enemies, dangerAlly = 0, nil
	for _, enemy in ipairs(enemyHeroes) do
		local near = GetUnitToUnitDistance(bot, enemy) <= radius
		for _, ally in ipairs(allies) do
			if GetUnitToUnitDistance(ally, enemy) <= radius then
				near = true
				dangerAlly = dangerAlly or ally
			end
		end
		if near then
			enemies = enemies + 1
		end
	end
	local towerHit = false
	for _, tower in pairs(bot:GetNearbyTowers(radius, false) or {}) do
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			for _, enemy in ipairs(enemyHeroes) do
				if enemy:GetAttackTarget() == tower then
					towerHit = true
				end
			end
		end
	end
	if not TempoRules.LaneTpBlocked(enemies, towerHit) then
		return false
	end
	if DotaTime() >= (bot._laneTpSkipLogAt or -999) then
		bot._laneTpSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-skip why=ally-in-danger ally=%s enemies=%d tower=%s src=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				dangerAlly ~= nil and (string.gsub(dangerAlly:GetUnitName(), "npc_dota_hero_", "")) or "-",
				enemies,
				towerHit and "yes" or "no",
				src
			)
		)
	end
	return true
end
-- The heal trip's HP rule and its wait reasons (#325, game 251; bots/lib/systems/heal_trip_rules.lua).
Usage.HealTripRules = require(GetScriptDirectory() .. "/lib/systems/heal_trip_rules")
-- Why a due heal trip waits (#325, game 251: Bloodseeker at 31-45% HP in lane for half a minute before the trip).
-- Read in the TP rule before its retreat block, so it also sees a bot that is not retreating. The HP is read only
-- under half HP, at most every CHECK_EVERY s; the line comes after WAIT_SECONDS of due HP, every LOG_EVERY s per bot:
-- [SHy-TP] t= <hero> heal-trip-wait why=not-retreat|retreat-low|level|enemies|hero-hit|fountain-near|invisible|
-- creep-or-tower (all that hold, joined by ",") or why=open (none of them) hp= (ratio) bag= floor= mode= desire=
-- enemies= fountain= due= (s). Read only: it changes no decision. Not read when the TP rule returns before it (no
-- castable scroll, rune mode, rooted, an enemy tower within 888, another TP taken).
function Usage.HealTripWaitLog(activeMode, modeDesire, hpRatio, nearbyEnemyCount)
	local rules = Usage.HealTripRules
	if hpRatio >= rules.HP_RATIO then
		bot._healTripDueSince = nil
		return
	end
	local now = DotaTime()
	if now < (bot._healTripWaitCheckAt or -999) then
		return
	end
	-- Not read for a while (no castable scroll, another TP rule returned first): the due time starts again.
	if now > (bot._healTripWaitCheckAt or -999) + rules.CHECK_EVERY then
		bot._healTripDueSince = nil
	end
	bot._healTripWaitCheckAt = now + rules.CHECK_EVERY
	local hp = bot:GetHealth()
	local level = bot:GetLevel()
	local bagHeal = BagHeal(bot)
	if not rules.HpDue(hpRatio, hp, bot:GetMaxHealth(), bagHeal, level) then
		bot._healTripDueSince = nil
		return
	end
	bot._healTripDueSince = bot._healTripDueSince or now
	if now - bot._healTripDueSince < rules.WAIT_SECONDS or now < (bot._healTripWaitLogAt or -999) then
		return
	end
	local fountainDistance = bot:DistanceFromFountain()
	local why = rules.WaitWhy({
		retreat = activeMode == BOT_MODE_RETREAT,
		desireLow = (modeDesire or 0) < BOT_MODE_DESIRE_LOW,
		level = level,
		enemies = nearbyEnemyCount,
		heroHit = bot:WasRecentlyDamagedByAnyHero(3.0),
		fountainDistance = fountainDistance,
		invisible = bot:IsInvisible(),
		creepOrTower = bot:WasRecentlyDamagedByCreep(3.0) or bot:WasRecentlyDamagedByTower(3.0),
	})
	-- None of them holds it: the trip's own last checks do (its 1.5 s low wait, HP still falling or neutrals on him,
	-- an ally doing Roshan, or the wipe-window hold, which logs heal-trip-hold).
	why = why or "open"
	bot._healTripWaitLogAt = now + rules.LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-TP] t=%.0f %s heal-trip-wait why=%s hp=%d (%.2f) bag=%d floor=%d mode=%s desire=%.2f enemies=%d fountain=%.0f due=%.0f",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			hp,
			hpRatio,
			bagHeal,
			rules.Floor(level),
			tostring(activeMode),
			modeDesire or 0,
			nearbyEnemyCount or 0,
			fountainDistance,
			now - bot._healTripDueSince
		)
	)
end
Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
	if Usage.TpTimed("tp:gates", Usage.TpGatesClosed) then
		return BOT_ACTION_DESIRE_NONE
	end
	if bot:GetHealth() < 240 then
		local projectileDamage = Fu.GetAttackProjectileDamageByRange(bot, 1600) * 2
		if bot:GetHealth() < bot:GetActualIncomingDamage(projectileDamage, DAMAGE_TYPE_PHYSICAL) then
			return BOT_ACTION_DESIRE_NONE
		end
	end
	if bot:HasModifier("modifier_spirit_breaker_charge_of_darkness") or bot.healInBase then
		return BOT_ACTION_DESIRE_NONE
	end
	local enemyTowers = bot:GetNearbyTowers(888, true)
	if #enemyTowers > 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	local tpLocation = nil
	local castType = "ground"
	local hEffectTarget = nil
	local castReason = nil
	local tpDistance = 5500
	local activeMode = bot:GetActiveMode()
	local modeDesire = bot:GetActiveModeDesire()
	local botLocation = bot:GetLocation()
	local hpRatio = Fu.GetHP(bot)
	local mpRatio = Fu.GetMP(bot)
	local nearbyEnemyCount = Usage.TpTimed("tp:enemies", Usage.GetNumHeroWithinRange, 1600)
	local nearbyAllyCount = Usage.TpTimed("tp:allies", Fu.GetAllyCount, bot, 1600)
	local flask = Fu.IsItemAvailable("item_flask")
	if bot:GetLevel() > 12 and bot:DistanceFromFountain() < 600 then
		tpDistance = tpDistance + 600
	end
	if
		bot:DistanceFromFountain() < 1500
		and hpRatio > 0.75
		and nearbyEnemyCount == 0
		and not bot:HasModifier("modifier_teleporting")
		and DotaTime() > 15
		-- An item waits to be sold (item_purchase_generic SellMarkedItems): reach the fountain first.
		and not (bot._sellPending and bot:DistanceFromFountain() > 500)
		-- No TP out of the fountain while creeps are hitting our base: at 37:27 Tusk teleported
		-- out to farm with 3 enemy creeps at our Ancient. Walk out and defend instead. Asked last: it reads every
		-- enemy creep up to 10 times, and ran on every item think anywhere on the map (#52).
		and not Usage.TpTimed("tp:base-creeps", Fu.Utils.BaseUnderCreeps, bot)
	then
		local lane = Usage.GetLaneByPosition(bot)
		if not Fu.IsInLaningPhase() and DotaTime() > 10 * 60 then
			if activeMode == BOT_MODE_DEFEND_TOWER_TOP then
				lane = LANE_TOP
			elseif activeMode == BOT_MODE_DEFEND_TOWER_MID then
				lane = LANE_MID
			elseif activeMode == BOT_MODE_DEFEND_TOWER_BOT then
				lane = LANE_BOT
			elseif activeMode == BOT_MODE_PUSH_TOWER_TOP then
				lane = LANE_TOP
			elseif activeMode == BOT_MODE_PUSH_TOWER_MID then
				lane = LANE_MID
			elseif activeMode == BOT_MODE_PUSH_TOWER_BOT then
				lane = LANE_BOT
			elseif bot.laneToDefend ~= nil then
				lane = bot.laneToDefend
			else
				local mostEnemies = 0
				for _, candidateLane in pairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
					local laneFront = GetLaneFrontLocation(GetOpposingTeam(), candidateLane, 0)
					local enemiesNearFront = Fu.GetLastSeenEnemiesNearLoc(laneFront, 800)
					if #enemiesNearFront > mostEnemies then
						mostEnemies = #enemiesNearFront
						lane = candidateLane
					end
				end
			end
		end
		-- Enemy heroes on our high ground (seen within 3500 of our Ancient): defend on foot. A TP from
		-- the fountain to a lane front only takes the bot out of the base (game 036, 37:09: Primal
		-- Beast TP'd to top while Dire was on the bottom high ground).
		do
			local ancient = GetAncient(GetTeam())
			local enemiesOnHighGround = ancient ~= nil and Fu.GetLastSeenEnemiesNearLoc(ancient:GetLocation(), 3500)
				or {}
			if #enemiesOnHighGround >= 1 then
				if DotaTime() >= (bot._tpHgSkipLogAt or -999) then
					bot._tpHgSkipLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-TP] t=%.0f %s fountain-tp skip why=enemies-on-hg n=%d",
							DotaTime(),
							botName,
							#enemiesOnHighGround
						)
					)
				end
				return BOT_ACTION_DESIRE_NONE
			end
		end
		local laneNames = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
		-- #388 (live game 188, t=2314-2318): a bot the defend forecast sent TPs out of the fountain to the forecast lane,
		-- with the defend TP's target and reason, not to its own lane. Sniper was sent to the top T2 from the fountain and
		-- the TP out took him to the bottom T2 (his lane by position): the TP was spent (forecast-absent why=tp-spent)
		-- and the top fight had three of ours. Log [SHy-TP] fountain-tp why=forecast.
		do
			local forecastLane, byForecast =
				require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules").FountainTpLane(
					require(GetScriptDirectory() .. "/lib/systems/defend_forecast").SentLane(bot),
					lane
				)
			if byForecast then
				local defendSpot = Usage.GetDefendTPLocation(forecastLane)
				local far = defendSpot ~= nil and GetUnitToLocationDistance(bot, defendSpot) > 3500
				if DotaTime() >= (bot._fountainForecastLogAt or -999) then
					bot._fountainForecastLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-TP] t=%.0f %s fountain-tp why=forecast lane=%s own=%s act=%s",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							tostring(laneNames[forecastLane] or forecastLane),
							tostring(laneNames[lane] or lane),
							far and "tp" or "walk"
						)
					)
				end
				if far then
					bot._defendTpCandidateLane = forecastLane
					return BOT_ACTION_DESIRE_HIGH,
						defendSpot,
						castType,
						"前往守塔:tower_" .. tostring(laneNames[forecastLane] or forecastLane)
				end
				-- The forecast tower is a short walk: no TP out to another lane.
				return BOT_ACTION_DESIRE_NONE
			end
		end
		local fountainTpLocation = GetLaneFrontLocation(GetTeam(), lane, -500)
		-- Printed every think while at the fountain (6,541 lines in one game); once per 10s now.
		if DotaTime() >= (bot._diagFountainLogAt or -999) then
			bot._diagFountainLogAt = DotaTime() + 10
			pcall(
				NoLog,
				string.format(
					"[SHy-TP] diag-fountain %s pos=%s assigned=%s chose=%s mode=%s lan=%s",
					botName,
					tostring(Fu.GetPosition(bot)),
					tostring(laneNames[bot:GetAssignedLane()] or bot:GetAssignedLane()),
					tostring(laneNames[lane] or lane),
					tostring(activeMode),
					tostring(IsLanMode and IsLanMode())
				)
			)
		end
		-- Not while our base needs the bot (#294, game 245 t=2004: [SHy-TP] fountain-tp skip why=base-assigned|heroes-at-rim).
		-- The fountain TPs back to a lane (tower, front, safe front) are farm TPs too (#684, game 343 t=4160: Invoker
		-- obeyed a Tormentor order at the fountain, dist=14051, and in the same second `tpscroll why=fountain TP out`
		-- took him to the top lane; the order then walked, dist=16114, scroll on cooldown). Asked last, so it logs only a
		-- TP it stops.
		if
			fountainTpLocation ~= nil
			and GetUnitToLocationDistance(bot, fountainTpLocation) > 3500
			and not require(GetScriptDirectory() .. "/lib/systems/defend").FountainTpHold(bot, fountainTpLocation)
			and not Usage.FarmTpOrderSkip(bot, "fountain-out")
		then
			local laneLabels = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
			-- #328, game 101 (Lina t=1145, a fountain TP out into 4): heroes last seen up to 10s ago count.
			local seenAge = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules").LAST_SEEN_AGE
			local enemiesAtFront = Fu.GetLastSeenEnemiesNearLoc(fountainTpLocation, 1600, seenAge)
			local alliesAtFront = Fu.GetAlliesNearLoc(fountainTpLocation, 1600)
			-- One of our outer towers that creeps alone are hitting comes before the own lane, when nobody else goes
			-- there (WaveWatch.FountainTower, #333). Not in the laning stage.
			if not Fu.IsInLaningPhase() and DotaTime() > 10 * 60 then
				local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
				local towerLocation = WaveWatch.FountainTower(bot, lane)
				if towerLocation ~= nil then
					return BOT_ACTION_DESIRE_HIGH, towerLocation, castType, "fountain TP tower"
				end
			end
			if #enemiesAtFront <= 1 or #alliesAtFront >= #enemiesAtFront then
				return BOT_ACTION_DESIRE_HIGH, fountainTpLocation, castType, "fountain TP out"
			end
			local saferLaneFront = GetLaneFrontLocation(GetTeam(), lane, -1500)
			if GetUnitToLocationDistance(bot, saferLaneFront) > 3500 then
				-- #317, game 100 t=2902: the safe spot is counted too (TpHoldRules.FountainSafeHold); Lina landed there
				-- alone against 4 in the Dire base. A hold falls through to the TP reasons below, as a skipped spot
				-- did before.
				-- #328 item 6 (game 101 t=1406, Earth Spirit): an outnumbered front holds the safe spot too.
				local enemiesAtSafe = #Fu.GetLastSeenEnemiesNearLoc(saferLaneFront, 1600, seenAge)
				local alliesAtSafe = #Fu.GetAlliesNearLoc(saferLaneFront, 1600)
				local holdSafe = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules").FountainSafeHold(
					enemiesAtSafe,
					alliesAtSafe,
					#enemiesAtFront,
					#alliesAtFront
				)
				if
					DotaTime() >= (bot._fountainSafeLogAt or -999)
					or holdSafe ~= bot._fountainSafeLast and DotaTime() >= (bot._fountainSafeChangeLogAt or -999)
				then
					bot._fountainSafeLogAt = DotaTime() + 5
					bot._fountainSafeChangeLogAt = DotaTime() + 1
					bot._fountainSafeLast = holdSafe
					pcall(
						print,
						string.format(
							"[SHy-TP] t=%.0f %s fountain-tp-safe %s lane=%s land=%.0f,%.0f enemies=%d allies=%d front=%.0f,%.0f frontEnemies=%d frontAllies=%d",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							holdSafe and "hold" or "go",
							tostring(laneLabels[lane] or lane),
							saferLaneFront.x,
							saferLaneFront.y,
							enemiesAtSafe,
							alliesAtSafe,
							fountainTpLocation.x,
							fountainTpLocation.y,
							#enemiesAtFront,
							#alliesAtFront
						)
					)
				end
				if not holdSafe then
					return BOT_ACTION_DESIRE_HIGH, saferLaneFront, castType, "fountain TP safe"
				end
			end
		end
	end
	if activeMode == BOT_MODE_LANING and not Usage.JustTeleported() then
		local shouldTp
		hEffectTarget, shouldTp = Usage.TpTimed("tp:laning", Usage.GetLaningTPLocation, bot, tpDistance, botLocation)
		castReason = "出去发育"
		-- Not while it would leave a fight (#12, game 087): the TP waits, the rules below still run.
		if shouldTp and Usage.TpTimed("tp:lane-danger", Usage.LaneTpBlocked, "laning") then
			shouldTp = false
		end
		if shouldTp then
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		Usage.IsInvFull(bot)
		and Usage.GetNumStashItem(bot) >= 1
		and (bot:GetStashValue() >= 1200 and Usage.IsThereRecipeInStash(bot) or bot:GetStashValue() >= 2000 and bot:GetGold() > 1100)
		and not Fu.IsPushing(bot)
		and bot:GetActiveMode() ~= BOT_MODE_ATTACK
		and not Fu.IsInTeamFight(bot, 1200)
		and not Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot)
		and nearbyEnemyCount == 0
	then
		hEffectTarget = Fu.GetTeamFountain()
		castReason = "撤退:1"
		if botName == "npc_dota_hero_furion" then
			local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
			if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
				bot.useProphetTP = true
				bot.ProphetTPLocation = hEffectTarget
				return BOT_ACTION_DESIRE_NONE
			end
		end
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	if Fu.IsDoingRoshan(bot) and nearbyEnemyCount == 0 and not Fu.IsRoshanCloseToChangingSides() then
		local roshanLocation = Fu.GetCurrentRoshanLocation()
		local roshanTpLocation = Fu.GetNearbyLocationToTp(roshanLocation)
		local roshanTpDistance = GetUnitToLocationDistance(bot, roshanTpLocation)
		local roshanDistance = GetUnitToLocationDistance(bot, roshanLocation)
		if roshanTpDistance > 8000 and roshanDistance > 8000 and roshanDistance > roshanTpDistance then
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = roshanTpLocation
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, roshanTpLocation, "ground", "tp_roshan"
		end
	end
	-- Side shop / watcher mode only means Tormentor once our Tormentor mode can run (20:00,
	-- 10:00 in Turbo). Before that it is the engine's own watcher trip: at 0:10 Snapfire and
	-- earlier Phoenix TP'd to the tower nearest the Tormentor and walked back to their lane.
	if
		(bot:GetActiveMode() == BOT_MODE_SIDE_SHOP or bot:GetActiveMode() == BOT_MODE_WATCHER)
		and DotaTime() >= (Fu.IsModeTurbo() and 10 or 20) * 60
		-- Not a trip of Valve's watcher mode to a watcher (#111, bots/lib/systems/watcher_native.lua).
		and not (bot._watcherNativeVisit ~= nil and bot._watcherNativeVisit.trip == "watcher")
		and nearbyEnemyCount == 0
		-- Was "not A or not B or not C", true almost always (game 036: 7 Tormentor TPs, 0 kills).
		and not Fu.IsInTeamFight(bot, 1200)
		and not Fu.IsGoingOnSomeone(bot)
		and not Fu.IsDefending(bot)
	then
		local tormentorLocation = Fu.GetTormentorLocation(team)
		-- Only TP when 2+ other allies are coming (in Tormentor mode or at the spot) and our lanes
		-- are not under attack; every game-036 gather showed here=0/1 with the rest declined.
		local coming = 0
		for i = 1, 5 do
			local teammate = GetTeamMember(i)
			if
				teammate ~= nil
				and teammate ~= bot
				and teammate:IsAlive()
				and (Fu.IsDoingTormentor(teammate) or GetUnitToLocationDistance(teammate, tormentorLocation) <= 1600)
			then
				coming = coming + 1
			end
		end
		local threat = Fu.OurLaneThreatened()
		if (coming < 2 or threat ~= nil) and GetUnitToLocationDistance(bot, tormentorLocation) > 8000 then
			if DotaTime() >= (bot._tormentorTpSkipLogAt or -999) then
				bot._tormentorTpSkipLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s tp-skip why=%s coming=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						threat or "few-allies",
						coming
					)
				)
			end
			tormentorLocation = bot:GetLocation()
		end
		if GetUnitToLocationDistance(bot, tormentorLocation) > 8000 then
			hEffectTarget = Fu.GetNearbyLocationToTp(tormentorLocation)
			castReason = "tormentor"
			if Fu.GetLocationToLocationDistance(bot:GetLocation(), hEffectTarget) > 4400 then
				if botName == "npc_dota_hero_furion" then
					local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
					if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
						bot.useProphetTP = true
						bot.ProphetTPLocation = hEffectTarget
						return BOT_ACTION_DESIRE_NONE
					end
				end
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	-- Wave watch (#333): the farm mode holds a claimed enemy wave that is a long walk away (the claim chose the TP, its
	-- spot is our tower on that lane; mode_farm_generic.lua sets it every desire of the claim).
	if
		activeMode == BOT_MODE_FARM
		and nearbyEnemyCount == 0
		and bot._waveClaimTpTo ~= nil
		and DotaTime() - (bot._waveClaimTpAt or -999) <= 1
		and GetUnitToLocationDistance(bot, bot._waveClaimTpTo) > 3000
		and not Usage.JustTeleported()
		-- #388 (live game 188): a bot the defend forecast sent keeps its TP for the forecast tower.
		and require(GetScriptDirectory() .. "/lib/systems/defend_forecast").SentLane(bot) == nil
	then
		if DotaTime() >= (bot._waveTpLogAt or -999) then
			bot._waveTpLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s wave-claim-tp to=%.0f,%.0f dist=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot._waveClaimTpTo.x,
					bot._waveClaimTpTo.y,
					math.floor(GetUnitToLocationDistance(bot, bot._waveClaimTpTo))
				)
			)
		end
		return BOT_ACTION_DESIRE_ABSOLUTE, bot._waveClaimTpTo, castType, "wave-claim"
	end
	if Fu.IsDefending(bot) and modeDesire > BOT_MODE_DESIRE_LOW and nearbyEnemyCount == 0 then
		local defendLane, towerLabel = LANE_MID, "tower_mid"
		if activeMode == BOT_MODE_DEFEND_TOWER_TOP then
			defendLane, towerLabel = LANE_TOP, "tower_top"
		end
		if activeMode == BOT_MODE_DEFEND_TOWER_BOT then
			defendLane, towerLabel = LANE_BOT, "tower_bot"
		end
		local laneAmount = GetAmountAlongLane(defendLane, botLocation)
		local laneFrontAmount = GetLaneFrontAmount(team, defendLane, false)
		-- #294 (game 242): the lane rule never TPs a bot near the lane's path (#388), such as a pusher at the enemy T4
		-- sent back to our mid T1. The split picked the bot it sent to an open creep-only lane on an eta that counted a
		-- ready TP (DefendSplit.Eta), so that bot TPs too (the 20s repeat and base-threat blocks below still hold).
		if
			laneAmount.distance > tpDistance
			or laneAmount.amount < laneFrontAmount / 5
			or require(GetScriptDirectory() .. "/lib/systems/defend_split").SendOf(bot) == defendLane
		then
			tpLocation = Usage.GetDefendTPLocation(defendLane)
		end
		-- #388 (live game on build 38657b6, t=601-691): the rule above never TPs a bot that is near the lane's path, such
		-- as a mid laner sent to a side T1. A bot the defend forecast sent from more than 5000 TPs to the forecast tower
		-- (DefendForecast.SentTpSpot); the [SHy-TP] defend-tp-try / skip line below says src=forecast. Game 212: the lone
		-- pick for creeps at our high ground / Ancient TPs where its arrival time counted a TP (LoneTpSpot, src=lone).
		local forecastTp = false
		if tpLocation == nil then
			tpLocation = require(GetScriptDirectory() .. "/lib/systems/defend_forecast").SentTpSpot(bot, defendLane)
			forecastTp = tpLocation ~= nil and "forecast" or false
		end
		if tpLocation == nil then
			tpLocation = require(GetScriptDirectory() .. "/lib/systems/defend_forecast").LoneTpSpot(bot)
			forecastTp = tpLocation ~= nil and "lone" or false
		end
		-- #53, game 066 81:55 / 82:35: Elder Titan TP'd to mid's far end, walked 10,000 back to his high ground and TP'd
		-- out the same way again. No repeat to the same lane within 20s, and no TP away from our base while enemy creeps
		-- or heroes are at it (DefendLaneRules.DefendTpBlock). The TP target itself is #87's.
		local blockWhy = nil
		if tpLocation ~= nil and GetUnitToLocationDistance(bot, tpLocation) > tpDistance - 500 then
			local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
			local ancient = GetAncient(team)
			local botToAncient = ancient ~= nil and GetUnitToUnitDistance(bot, ancient) or 0
			local targetToAncient = ancient ~= nil
					and Fu.GetLocationToLocationDistance(tpLocation, ancient:GetLocation())
				or 0
			local baseThreat = false
			if ancient ~= nil and targetToAncient > botToAncient + 1500 then
				local creepsAtBase = 0
				for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
					if unit ~= nil and unit:IsAlive() and GetUnitToUnitDistance(unit, ancient) <= 4000 then
						creepsAtBase = creepsAtBase + 1
					end
				end
				baseThreat = creepsAtBase >= 2 or #Fu.GetLastSeenEnemiesNearLoc(ancient:GetLocation(), 4000) >= 1
			end
			blockWhy = DefendLaneRules.DefendTpBlock(
				DotaTime(),
				bot._defendTpLane,
				bot._defendTpAt,
				defendLane,
				baseThreat,
				botToAncient,
				targetToAncient
			)
			local enemyFront = GetLaneFrontLocation(GetOpposingTeam(), defendLane, 0)
			local ourFront = GetLaneFrontLocation(team, defendLane, 0)
			local logKey = blockWhy ~= nil and "_defendTpSkipLogAt" or "_defendTpLogAt"
			if DotaTime() >= (bot[logKey] or -999) then
				bot[logKey] = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s %s lane=%s to=%.0f,%.0f ourFront=%.0f,%.0f enemyFront=%.0f,%.0f botAnc=%d toAnc=%d base=%s last=%s ago=%s src=%s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						blockWhy ~= nil and ("defend-tp-skip why=" .. blockWhy) or "defend-tp-try",
						towerLabel,
						tpLocation.x,
						tpLocation.y,
						ourFront.x,
						ourFront.y,
						enemyFront.x,
						enemyFront.y,
						math.floor(botToAncient),
						math.floor(targetToAncient),
						tostring(baseThreat),
						tostring(bot._defendTpLane),
						bot._defendTpAt ~= nil and string.format("%.0f", DotaTime() - bot._defendTpAt) or "-",
						forecastTp or "lane"
					)
				)
			end
			bot._defendTpCandidateLane = defendLane
		end
		if blockWhy == nil and tpLocation ~= nil and GetUnitToLocationDistance(bot, tpLocation) > tpDistance - 500 then
			hEffectTarget = tpLocation
			castReason = "前往守塔:" .. towerLabel
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_ABSOLUTE, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsPushing(bot) and modeDesire >= BOT_MODE_DESIRE_LOW and nearbyEnemyCount == 0 then
		local pushLane, towerLabel = LANE_MID, "tower_mid"
		if activeMode == BOT_MODE_PUSH_TOWER_TOP then
			pushLane, towerLabel = LANE_TOP, "tower_top"
		end
		if activeMode == BOT_MODE_PUSH_TOWER_BOT then
			pushLane, towerLabel = LANE_BOT, "tower_bot"
		end
		local laneAmount = GetAmountAlongLane(pushLane, botLocation)
		local laneFrontAmount = GetLaneFrontAmount(team, pushLane, false)
		if
			laneAmount.amount < laneFrontAmount - 0.05
			and (laneAmount.distance > tpDistance or laneAmount.amount < laneFrontAmount / 5)
		then
			tpLocation = Usage.GetPushTPLocation(pushLane)
		end
		-- #388 (live game 131, Huskar t=2251: a 0.21 push TP'd him to the top T2 while the mid T2 fell): no push TP under
		-- TempoRules.PUSH_TP_MIN_DESIRE; the bot walks. [SHy-TP] tp-skip why=push-low, at most every 5s per bot.
		if
			tpLocation ~= nil
			and GetUnitToLocationDistance(bot, tpLocation) > tpDistance - 600
			and GetAmountAlongLane(pushLane, tpLocation).amount > laneAmount.amount
			and require(GetScriptDirectory() .. "/lib/systems/tempo_rules").PushTpLow(modeDesire)
		then
			if DotaTime() >= (bot._pushTpLowLogAt or -999) then
				bot._pushTpLowLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-skip why=push-low desire=%.2f floor=%.2f lane=%s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						modeDesire or 0,
						require(GetScriptDirectory() .. "/lib/systems/tempo_rules").PUSH_TP_MIN_DESIRE,
						towerLabel
					)
				)
			end
			tpLocation = nil
		end
		if
			tpLocation ~= nil
			and GetUnitToLocationDistance(bot, tpLocation) > tpDistance - 600
			and GetAmountAlongLane(pushLane, tpLocation).amount > laneAmount.amount
		then
			hEffectTarget = tpLocation
			castReason = "前往推塔:" .. towerLabel
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if
		activeMode == BOT_MODE_DEFEND_ALLY
		and modeDesire >= BOT_MODE_DESIRE_LOW
		and Fu.Role.CanBeSupport(botName)
		and nearbyEnemyCount == 0
	then
		local defendTarget = bot:GetTarget()
		if defendTarget ~= nil and defendTarget:IsHero() and GetUnitToUnitDistance(bot, defendTarget) > tpDistance then
			local nearestTpSpot = Fu.GetNearbyLocationToTp(defendTarget:GetLocation())
			if nearestTpSpot ~= nil and GetUnitToLocationDistance(bot, nearestTpSpot) > tpDistance - 800 then
				tpLocation = nearestTpSpot
			end
		end
		if tpLocation ~= nil then
			hEffectTarget = tpLocation
			castReason = "支援队友:" .. Fu.Chat.GetNormName(defendTarget)
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	-- #325: why a due heal trip (the block below) waits; read only, throttled.
	Usage.HealTripWaitLog(activeMode, modeDesire, hpRatio, nearbyEnemyCount)
	if
		activeMode == BOT_MODE_RETREAT
		and modeDesire >= BOT_MODE_DESIRE_LOW
		and bot:GetLevel() >= 3
		and not bot:HasModifier("modifier_arc_warden_tempest_double")
	then
		local function HasTangoToEat()
			if bot:HasModifier("modifier_tango_heal") then
				return true
			end
			for _, name in pairs({ "item_tango", "item_tango_single" }) do
				local slot = bot:FindItemSlot(name)
				if slot >= 0 and slot <= 8 then
					local tangoItem = bot:GetItemInSlot(slot)
					if tangoItem ~= nil then
						local charges = tangoItem:GetCurrentCharges()
						if charges == nil or charges > 0 then
							return true
						end
					end
				end
			end
			return false
		end
		-- Above half health, a tango refills him. A fountain TP spends the scroll for nothing.
		local tangoInstead = hpRatio > 0.5 and HasTangoToEat()
		if
			hpRatio < 0.19
			and (bot:WasRecentlyDamagedByAnyHero(8.0) or hpRatio < 0.12)
			and botName ~= "npc_dota_hero_huskar"
			and (botName ~= "npc_dota_hero_slark" or bot:GetLevel() <= 5)
			and nearbyEnemyCount == 0
			and flask == nil
			and not bot:HasModifier("modifier_tango_heal")
			and not bot:HasModifier("modifier_flask_healing")
			and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not bot:HasModifier("modifier_item_urn_heal")
			and not bot:HasModifier("modifier_item_spirit_vessel_heal")
			and bot:DistanceFromFountain() > tpDistance
			and not Usage.AegisStay(bot)
		then
			tpLocation = Fu.GetTeamFountain()
			castReason = "撤退:1"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
		end
		-- Heal trip (#12, game 045 36:06: Meepo walked ~9500 home at 36% HP with TPs in the bag). Retreating with no
		-- enemy hero within 1600, far from the fountain, and low on HP (or mana for a caster): TP home.
		-- Game 048: Puck went home at ~50% HP with 2 tangos, and heroes TP'd out of a Roshan fight. HP counts the
		-- heal in the bag, and has to be low in value too (a level-based floor), not only in percent. No trip
		-- while invisible (the walk is safe) or while an ally near is doing Roshan.
		if
			activeMode == BOT_MODE_RETREAT
			and nearbyEnemyCount == 0
			and not bot:WasRecentlyDamagedByAnyHero(3.0)
			and bot:DistanceFromFountain() > 6000
			and not bot:IsInvisible()
			-- Not while anything still hits him (game 050, 29:51: Puck channelled this TP with Roshan on her
			-- and died mid-channel; only hero damage was checked).
			and not Usage.StillTakingDamage()
		then
			local hp = bot:GetHealth()
			local bagHeal = BagHeal(bot)
			-- The HP rule (HealTripRules.HpDue: under half HP, the bag's heal counted, and under a level-based floor).
			local hpFloor = Usage.HealTripRules.Floor(bot:GetLevel())
			local lowHp = Usage.HealTripRules.HpDue(hpRatio, hp, bot:GetMaxHealth(), bagHeal, bot:GetLevel())
			-- Low for 1.5s first (game 057, 4:22: Kez's emergency Salve and his heal trip came in the same second; the
			-- trip was decided before the purchase in that frame). The purchase gets its turn, BagHeal then counts it.
			if lowHp then
				bot._healTripLowSince = bot._healTripLowSince or DotaTime()
				lowHp = DotaTime() - bot._healTripLowSince >= 1.5
			else
				bot._healTripLowSince = nil
			end
			local lowMana = bot:GetMaxMana() > 600 and mpRatio < 0.25
			local roshanNear = false
			for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_ROSHAN) or {}) do
				if Fu.IsValidHero(ally) and ally ~= bot then
					roshanNear = true
				end
			end
			if (lowHp or lowMana) and not roshanNear and Usage.HealTripHeld(bot, nearbyEnemyCount, hpRatio, lowHp) then
				return BOT_ACTION_DESIRE_NONE
			end
			if (lowHp or lowMana) and not roshanNear then
				if DotaTime() >= (bot._healTripLogAt or -999) then
					bot._healTripLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-TP] t=%.0f %s heal-trip hp=%d (%.2f) bag=%d floor=%d mana=%.2f lvl=%d",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							hp,
							hpRatio,
							bagHeal,
							hpFloor,
							mpRatio,
							bot:GetLevel()
						)
					)
				end
				tpLocation = Fu.GetTeamFountain()
				castReason = "heal-trip"
				return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
			end
		end
		local attackingAllies = Fu.GetNearbyHeroes(bot, 1500, false, BOT_MODE_ATTACK)
		-- Retreat TP home: HP under 15% + 24% per enemy hero within 1600 (two enemies: 63%). In
		-- the laning phase that sent Doom home at 3:57 (game 018) and cost the lane; there it
		-- needs HP under 35% (40% with 3+ enemies), walking back or regen covers the rest.
		local tpHpLine = 0.15 + 0.24 * nearbyEnemyCount
		if Fu.IsInLaningPhase() then
			tpHpLine = math.min(tpHpLine, nearbyEnemyCount >= 3 and 0.4 or 0.35)
		end
		-- Game 038, 8:10: Kez TP'd home at 54% HP / 83% mana against two (line 63%) and lost the lane. Cap the
		-- line at 45%, and with one of our towers within 2500 walk to it instead unless under 35%.
		tpHpLine = math.min(tpHpLine, 0.45)
		local ownTowerNear = false
		-- Only read where it changes the line (#52: every allied building on every retreat think).
		if hpRatio >= 0.35 and hpRatio < tpHpLine then
			for _, building in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
				if
					building ~= nil
					and not building:IsNull()
					and building:IsAlive()
					and building:IsTower()
					and GetUnitToUnitDistance(bot, building) < 2500
				then
					ownTowerNear = true
					break
				end
			end
		end
		if ownTowerNear and hpRatio >= 0.35 and hpRatio < tpHpLine then
			if DotaTime() >= (bot._tpWalkLogAt or -999) then
				bot._tpWalkLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-home-skip why=tower-near hp=%.2f enemies=%d line=%.2f",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						hpRatio,
						nearbyEnemyCount,
						tpHpLine
					)
				)
			end
			tpHpLine = 0.35
		end
		if
			hpRatio < tpHpLine
			and #attackingAllies == 0
			and bot:WasRecentlyDamagedByAnyHero(6.0)
			and Usage.CanJuke()
			and nearbyEnemyCount <= (hpRatio < 0.4 and 2 or 3)
			and nearbyAllyCount <= 2
			and flask == nil
			and not tangoInstead
			and not bot:HasModifier("modifier_tango_heal")
			and not bot:HasModifier("modifier_flask_healing")
			and not bot:HasModifier("modifier_item_urn_heal")
			and not bot:HasModifier("modifier_item_spirit_vessel_heal")
			and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
			and bot:DistanceFromFountain() > tpDistance - 600
			and not Usage.AegisStay(bot)
		then
			tpLocation = Fu.GetTeamFountain()
			castReason = "撤退:2"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
		end
		if
			(hpRatio < 0.34 or hpRatio + mpRatio < 0.43)
			and #attackingAllies == 0
			and bot:GetLevel() >= 9
			and Usage.CanJuke()
			and nearbyEnemyCount <= 1
			and nearbyAllyCount <= 2
			and flask == nil
			and bot:GetAttackTarget() == nil
			and botName ~= "npc_dota_hero_huskar"
			and botName ~= "npc_dota_hero_slark"
			and not bot:HasModifier("modifier_flask_healing")
			and not bot:HasModifier("modifier_clarity_potion")
			and not bot:HasModifier("modifier_filler_heal")
			and not bot:HasModifier("modifier_item_urn_heal")
			and not bot:HasModifier("modifier_item_spirit_vessel_heal")
			and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not bot:HasModifier("modifier_bottle_regeneration")
			and not bot:HasModifier("modifier_tango_heal")
			and not tangoInstead
			and bot:DistanceFromFountain() > tpDistance - 600
			and not Usage.AegisStay(bot)
			and not (hpRatio < 0.34 and Usage.RetreatTpHeld(bot, nearbyEnemyCount, hpRatio))
		then
			tpLocation = Fu.GetTeamFountain()
			castReason = "撤退:3"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
		end
	end
	if
		activeMode == BOT_MODE_FARM
		and bot:DistanceFromFountain() < 800
		and not Usage.IsBaseTowerDestroyed()
		and hpRatio > 0.9
		and mpRatio > 0.8
	then
		local farmLane, farmLaneDesire = Usage.TpTimed("tp:farm-lane", Fu.GetMostFarmLaneDesire, bot)
		if farmLaneDesire > 0.1 then
			local farmTpLoc = GetLaneFrontLocation(team, farmLane, 0)
			local nearestTpSpot = Fu.GetNearbyLocationToTp(farmTpLoc)
			if
				nearestTpSpot ~= nil
				and farmTpLoc ~= nil
				and Fu.IsLocHaveTower(2000, false, farmTpLoc)
				and GetUnitToLocationDistance(bot, nearestTpSpot) > tpDistance
			then
				tpLocation = farmTpLoc
			end
		end
		if tpLocation ~= nil and Usage.JustTeleported() then
			tpLocation = nil
		end
		-- Not while it would leave a fight at the fountain (#12, game 087; Usage.LaneTpBlocked).
		if tpLocation ~= nil and Usage.TpTimed("tp:lane-danger", Usage.LaneTpBlocked, "farm") then
			tpLocation = nil
		end
		if tpLocation ~= nil and Usage.FarmTpOrderSkip(bot, "fountain-farm") then
			tpLocation = nil
		end
		if tpLocation ~= nil then
			hEffectTarget = tpLocation
			castReason = "出去发育"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_ABSOLUTE, hEffectTarget, castType, castReason
		end
	end
	if
		bot:GetLevel() >= 10
		and activeMode ~= BOT_MODE_ROSHAN
		and not Usage.IsBaseTowerDestroyed()
		and Fu.GetAllyCount(bot, 1600) <= 2
		and Usage.TpTimed("tp:should-farm", Fu.Role.ShouldTpToFarm)
		and not Fu.Role.IsAllyHaveAegis()
		and not Fu.Role.CanBeSupport(botName)
		and not Usage.TpTimed("tp:enemy-at-ancient", Fu.IsEnemyHeroAroundLocation, GetAncient(team):GetLocation(), 3300)
		and Usage.TpTimed("tp:enemy-hg", Fu.Utils.CountEnemyHeroesOnHighGround, GetTeam()) < 1
	then
		local attackingAllies = Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_ATTACK)
		local enemyHeroes = Fu.GetNearbyHeroes(bot, 1400, true, BOT_MODE_NONE)
		local enemyCreeps = bot:GetNearbyCreeps(1600, true)
		local farmLane, farmLaneDesire = Usage.TpTimed("tp:farm-lane", Fu.GetMostFarmLaneDesire, bot)
		local hasTravelBoots = false
		if Fu.IsItemAvailable("item_travel_boots") or Fu.IsItemAvailable("item_travel_boots_2") then
			hasTravelBoots = true
		end
		if
			farmLaneDesire > (hasTravelBoots and 0.7 or 0.8)
			and #enemyHeroes == 0
			and #enemyCreeps == 0
			and #attackingAllies == 0
		then
			if hasTravelBoots then
				tpLocation = GetLaneFrontLocation(team, farmLane, -600)
				local alliesNearLane = Fu.GetAlliesNearLoc(tpLocation, 1600)
				if
					GetUnitToLocationDistance(bot, tpLocation) > tpDistance - 1500
					and #alliesNearLane == 0
					and not Usage.FarmTpWindowSkip(bot, "boots-lane")
					and not Usage.FarmTpOrderSkip(bot, "boots-lane")
				then
					Fu.Role["lastFarmTpTime"] = DotaTime()
					castReason = "飞鞋带线"
					if botName == "npc_dota_hero_furion" then
						local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
						if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
							bot.useProphetTP = true
							bot.ProphetTPLocation = tpLocation
							return BOT_ACTION_DESIRE_NONE
						end
					end
					return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
				end
			end
			tpLocation = GetLaneFrontLocation(team, farmLane, 0)
			local nearestTpSpot = Fu.GetNearbyLocationToTp(tpLocation)
			local alliesNearLane = Fu.GetAlliesNearLoc(tpLocation, 1600)
			if
				nearestTpSpot ~= nil
				and Fu.IsLocHaveTower(1850, false, tpLocation)
				and GetUnitToLocationDistance(bot, nearestTpSpot) > tpDistance - 800
				and #alliesNearLane == 0
				and not Usage.FarmTpWindowSkip(bot, "lane-farm")
				and not Usage.FarmTpOrderSkip(bot, "lane-farm")
			then
				Fu.Role["lastFarmTpTime"] = DotaTime()
				castReason = "线上打钱"
				if botName == "npc_dota_hero_furion" then
					local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
					if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
						bot.useProphetTP = true
						bot.ProphetTPLocation = nearestTpSpot
						return BOT_ACTION_DESIRE_NONE
					end
				end
				return BOT_ACTION_DESIRE_HIGH, nearestTpSpot, castType, castReason
			end
		end
	end
	if
		bot:GetLevel() > 10
		and activeMode ~= BOT_MODE_SECRET_SHOP
		and activeMode ~= BOT_MODE_ROSHAN
		and activeMode ~= BOT_MODE_ATTACK
		and (botTarget == nil or not botTarget:IsHero())
	then
		local enemyHeroes = Usage.TpTimed("tp:nearby-enemies", Fu.GetNearbyHeroes, bot, 1400, true, BOT_MODE_NONE)
		-- Looked up only with no enemy hero near, the only case that reads it (#52: it asks every ally's fight).
		local teamFightLocation = #enemyHeroes == 0 and Usage.TpTimed("tp:teamfight", Fu.GetTeamFightLocation, bot)
			or nil
		local hasTravelBoots = false
		if Fu.IsItemAvailable("item_travel_boots") or Fu.IsItemAvailable("item_travel_boots_2") then
			hasTravelBoots = true
		end
		if botName == "npc_dota_hero_spectre" then
			local shadowStep = bot:GetAbilityByName("spectre_shadow_step")
			local haunt = bot:GetAbilityByName("spectre_haunt")
			if shadowStep:IsFullyCastable() or haunt:IsTrained() and haunt:IsFullyCastable() then
				return BOT_ACTION_DESIRE_NONE
			end
		end
		if
			#enemyHeroes == 0
			and teamFightLocation ~= nil
			and GetUnitToLocationDistance(bot, teamFightLocation) > tpDistance - 1200
			-- #328 (game 105 fix), 29:33: no TP into a fight of fewer of ours than enemy heroes (Usage.TpFightLost).
			and not Usage.TpFightLost(teamFightLocation, hasTravelBoots)
		then
			if hasTravelBoots then
				castReason = "飞鞋支援团战距离:" .. GetUnitToLocationDistance(bot, teamFightLocation)
				if botName == "npc_dota_hero_furion" then
					local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
					if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
						bot.useProphetTP = true
						bot.ProphetTPLocation = teamFightLocation
						return BOT_ACTION_DESIRE_NONE
					end
				end
				return BOT_ACTION_DESIRE_HIGH, teamFightLocation, castType, castReason
			end
			local nearestTpSpot = Fu.GetNearbyLocationToTp(teamFightLocation)
			if
				nearestTpSpot ~= nil
				and Fu.GetLocationToLocationDistance(nearestTpSpot, teamFightLocation) < 1800
				and GetUnitToLocationDistance(bot, nearestTpSpot) > tpDistance - 1200
			then
				castReason = "支援团战:" .. GetUnitToLocationDistance(bot, teamFightLocation)
				if botName == "npc_dota_hero_furion" then
					local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
					if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
						bot.useProphetTP = true
						bot.ProphetTPLocation = nearestTpSpot
						return BOT_ACTION_DESIRE_NONE
					end
				end
				return BOT_ACTION_DESIRE_HIGH, nearestTpSpot, castType, castReason
			end
		end
		local ancient = GetAncient(team)
		if
			bot:GetLevel() >= 15
			and #enemyHeroes == 0
			and Usage.TpTimed("tp:should-farm", Fu.Role.ShouldTpToFarm)
			and bot:DistanceFromFountain() > 2000
			and GetUnitToUnitDistance(bot, ancient) > tpDistance - 200
			and Fu.GetAroundTargetAllyHeroCount(ancient, 1400) == 0
		then
			local laneFrontNearAncient = Fu.GetNearestLaneFrontLocation(ancient:GetLocation(), true, 400)
			if laneFrontNearAncient ~= nil and GetUnitToLocationDistance(ancient, laneFrontNearAncient) <= 1600 then
				Fu.Role["lastFarmTpTime"] = DotaTime()
				castReason = "守护遗迹"
				if botName == "npc_dota_hero_furion" then
					local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
					if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
						bot.useProphetTP = true
						bot.ProphetTPLocation = ancient:GetLocation()
						return BOT_ACTION_DESIRE_NONE
					end
				end
				return BOT_ACTION_DESIRE_HIGH, ancient:GetLocation(), castType, castReason
			end
			local baseTower1 = GetTower(team, 9)
			local baseTower2 = GetTower(team, 10)
			if baseTower1 == nil and baseTower2 == nil then
				local enemyCreeps = GetUnitList(UNIT_LIST_ENEMY_CREEPS)
				for _, creep in pairs(enemyCreeps) do
					if
						Fu.IsValid(creep)
						and GetUnitToUnitDistance(ancient, creep) <= 800
						and (creep:GetAttackTarget() == ancient or bot:GetLevel() >= 15)
					then
						Fu.Role["lastFarmTpTime"] = DotaTime()
						castReason = "保护遗迹"
						if botName == "npc_dota_hero_furion" then
							local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
							if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
								bot.useProphetTP = true
								bot.ProphetTPLocation = ancient:GetLocation()
								return BOT_ACTION_DESIRE_NONE
							end
						end
						return BOT_ACTION_DESIRE_HIGH, ancient:GetLocation(), castType, castReason
					end
				end
			end
		end
	end
	if
		(hpRatio + mpRatio < 0.3 or hpRatio < 0.2)
		and bot:GetLevel() >= 6
		and botName ~= "npc_dota_hero_huskar"
		and botName ~= "npc_dota_hero_slark"
		and not bot:HasModifier("modifier_arc_warden_tempest_double")
	then
		if
			Usage.CanJuke()
			and bot:DistanceFromFountain() > tpDistance + 200
			and nearbyEnemyCount <= 1
			and nearbyAllyCount <= 1
			and Fu.GetProperTarget(bot) == nil
			and flask == nil
			and bot:GetAttackTarget() == nil
			and not bot:HasModifier("modifier_flask_healing")
			and not bot:HasModifier("modifier_clarity_potion")
			and not bot:HasModifier("modifier_filler_heal")
			and not bot:HasModifier("modifier_item_urn_heal")
			and not bot:HasModifier("modifier_item_spirit_vessel_heal")
			and not bot:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not bot:HasModifier("modifier_bottle_regeneration")
			and not bot:HasModifier("modifier_tango_heal")
			and not Usage.HealStateTpSkip(bot, nearbyEnemyCount, hpRatio)
		then
			-- Only to the fountain (#12, game 121 t=1755): `tpLocation` could still hold a lane point from a farm, push
			-- or defend TP above that was not taken (here `tp-skip why=window reason=boots-lane`), and this TP went
			-- there instead of home.
			hEffectTarget = Fu.GetTeamFountain()
			castReason = "回复状态"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		-- The TP this used to take (game 121 t=1755): a lane point left by a TP above that was not taken.
		if tpLocation ~= nil and DotaTime() >= (bot._healStateStaleLogAt or -999) then
			bot._healStateStaleLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-skip why=stale-target reason=heal-state to=%.0f,%.0f hp=%.2f foes=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					tpLocation.x,
					tpLocation.y,
					hpRatio,
					nearbyEnemyCount
				)
			)
		end
	end
	if
		bot:HasModifier("modifier_bloodseeker_rupture")
		and nearbyEnemyCount <= 1
		and Fu.GetModifierTime(bot, "modifier_bloodseeker_rupture") >= 3.1
	then
		local nearbyAllyHeroes = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		-- Only to the fountain, like the heal-state TP above (a stale lane point in `tpLocation`, #12 game 121).
		if #nearbyAllyHeroes <= 1 and Usage.CanJuke() then
			hEffectTarget = Fu.GetTeamFountain()
			castReason = "躲血魔大"
			if botName == "npc_dota_hero_furion" then
				local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
				if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
					bot.useProphetTP = true
					bot.ProphetTPLocation = hEffectTarget
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Usage.TpTimed("tp:farming-always", Usage.IsFarmingAlways, bot) then
		tpLocation = GetAncient(team):GetLocation()
		castReason = "处理特殊情况一"
		if botName == "npc_dota_hero_furion" then
			local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
			if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
				bot.useProphetTP = true
				bot.ProphetTPLocation = tpLocation
				return BOT_ACTION_DESIRE_NONE
			end
		end
		return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
	end
	if Usage.TpTimed("tp:stuck", Fu.IsStuck, bot) then
		tpLocation = GetAncient(team):GetLocation()
		castReason = "处理特殊情况二"
		if botName == "npc_dota_hero_furion" then
			local prophetTeleport = bot:GetAbilityByName("furion_teleportation")
			if prophetTeleport:IsTrained() and prophetTeleport:IsFullyCastable() then
				bot.useProphetTP = true
				bot.ProphetTPLocation = tpLocation
				return BOT_ACTION_DESIRE_NONE
			end
		end
		return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
	end
	if Usage.TpTimed("tp:should-defend", Fu.Role.ShouldTpToDefend) and bot:DistanceFromFountain() > 3800 then
		tpLocation = GetAncient(team):GetLocation()
		castReason = "立即TP守家"
		return BOT_ACTION_DESIRE_HIGH, tpLocation, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- #228 TP cover (maintainer after game 177: "helper can TP to other lane if to cover ally core if enemy chase near our
-- tower"): when the TP rule has nothing to do, a support may teleport to the TP point nearest a core of ours that one
-- or two enemy heroes chase near our tower (bots/lib/systems/tp_cover.lua). Wrapped inside the hold / charge / no-TP
-- wrappers below, so those still apply to it. [SHy-TP] tp-cover / tp-cover-skip / tp-cover-result.
do
	local tpRuleBase = Usage.ConsiderItemDesire["item_tpscroll"]
	Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
		local TpCover = require(GetScriptDirectory() .. "/lib/systems/tp_cover")
		local desire, target, castType, castReason = tpRuleBase(item)
		if desire ~= nil and desire > 0 and target ~= nil then
			return desire, target, castType, castReason
		end
		if Usage.TpGatesClosed() or bot.healInBase or #bot:GetNearbyTowers(888, true) > 0 then
			return desire, target, castType, castReason
		end
		local ok, landing, reason = pcall(TpCover.Consider, bot, item)
		if ok and landing ~= nil then
			return BOT_ACTION_DESIRE_HIGH, landing, "ground", reason
		end
		return desire, target, castType, castReason
	end
end
-- Teleports held back (game 037, 24:09-27:28, 15-2 at our bottom lane):
-- - base siege (3+ enemy heroes at a T3, barracks, T4 or the Ancient, kept 10s: defend.lua
--   GetBaseSiege): no TP to a spot more than 5000 from our Ancient (Hoodwink t=1572 TP'd out of the
--   fountain to farm the Dire top while five Dire were at our bottom T3);
-- - group-up (defend.lua): no TP anywhere but the group point;
-- - a lone TP into 3+ enemy heroes waits until 2 allies are there or teleporting there (Night
--   Stalker t=1449 "go to the teamfight", the moment Meepo died there).
-- TPs to the fountain (retreat) are never held.
-- The lone-TP count at a TP target: enemy heroes last seen within 1800 (radius: a wider count, see
-- TpHoldRules.BASE_COUNT_RADIUS), and our heroes there or teleporting there (within 2500, or the wider radius), the bot
-- not counted.
function Usage.TpHoldCount(target, radius)
	radius = radius or 1800
	-- #328, game 101 t=1744: heroes last seen up to TpHoldRules.LAST_SEEN_AGE (10s) ago count too.
	local enemies = #Fu.GetLastSeenEnemiesNearLoc(
		target,
		radius,
		require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules").LAST_SEEN_AGE
	)
	local allies = 0
	if enemies < 3 then
		return enemies, allies
	end
	for _, ally in ipairs(Fu.GetAlliesNearLoc(target, radius)) do
		if ally ~= bot then
			allies = allies + 1
		end
	end
	for _, playerId in ipairs(Fu.Utils.GetAllyIdsInTpToLocation(target, math.max(2500, radius))) do
		if playerId ~= bot:GetPlayerID() then
			allies = allies + 1
		end
	end
	return enemies, allies
end
-- #328 (game 105 fix): the count at a team fight. Our living heroes within TpHoldRules.FIGHT_RADIUS and those
-- teleporting to within FIGHT_TP_RADIUS (the bot not counted), and enemy heroes seen within FIGHT_RADIUS in the last
-- TpHoldRules.LAST_SEEN_AGE seconds. Returns allies, enemies. (Not Usage.TpHoldCount: it counts no allies under 3
-- enemies.)
function Usage.TpFightCount(location)
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	local enemies = #Fu.GetLastSeenEnemiesNearLoc(location, TpHoldRules.FIGHT_RADIUS, TpHoldRules.LAST_SEEN_AGE)
	local allies = 0
	for _, ally in ipairs(Fu.GetAlliesNearLoc(location, TpHoldRules.FIGHT_RADIUS)) do
		if ally ~= bot then
			allies = allies + 1
		end
	end
	for _, playerId in ipairs(Fu.Utils.GetAllyIdsInTpToLocation(location, TpHoldRules.FIGHT_TP_RADIUS)) do
		if playerId ~= bot:GetPlayerID() then
			allies = allies + 1
		end
	end
	return allies, enemies
end
-- #328 (game 105 fix), 29:33: Spirit Breaker TP'd about 11200 to a fight of 2 of ours against 5 and landed into the
-- five. The team-fight TP (支援团战) does not go while fewer of ours are at the fight than enemy heroes there
-- (TpHoldRules.FightTpSkip). One that goes is stamped (bot._fightTpAt, _fightTpX/Y) for the channel watcher
-- (Usage.WatchFightTp). [SHy-TP] tp-skip why=fight-lost / tp-fight-go, at most every 3s.
function Usage.TpFightLost(location, boots)
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	local allies, enemies = Usage.TpFightCount(location)
	local lost = TpHoldRules.FightTpSkip(allies, enemies)
	local now = DotaTime()
	if now >= (bot._fightTpLogAt or -999) then
		bot._fightTpLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s %s allies=%d enemies=%d dist=%d fight=%.0f,%.0f boots=%s",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				lost and "tp-skip why=fight-lost" or "tp-fight-go",
				allies,
				enemies,
				math.floor(GetUnitToLocationDistance(bot, location)),
				location.x,
				location.y,
				tostring(boots)
			)
		)
	end
	if not lost then
		bot._fightTpAt, bot._fightTpX, bot._fightTpY = now, location.x, location.y
	end
	return lost
end
-- #328 (game 105 fix): the team-fight TP's channel. Spirit Breaker's channel ran on while Templar Assassin (29:34) and
-- Huskar (29:36) died at the fight. While the bot channels its TP to the stamped fight (its own incoming teleport lands
-- within TpHoldRules.FIGHT_TP_RADIUS of it), the fight is counted every 0.2s, and a lost fight (TpHoldRules.FightTpCancel)
-- cancels the TP with a move order toward our fountain. Runs from ItemUsageThink before its gates (the item rules are
-- off while channelling) and returns at once without a live stamp. [SHy-TP] tp-cancel why=fight-lost once per TP, then
-- tp-cancel-result stopped=yes|no 0.5s later (whether the order ended the channel: unverified for a bot's TP;
-- fightDist= tells a cancel, far from the fight, from a channel that ended by landing there). A
-- channel to the fight without the bot's own incoming teleport prints tp-watch why=no-incoming once.
function Usage.WatchFightTp()
	local stampAt = bot._fightTpAt
	if stampAt == nil then
		return
	end
	local now = DotaTime()
	if bot._fightTpCancelAt ~= nil then
		if now - bot._fightTpCancelAt >= 0.5 or now < bot._fightTpCancelAt then
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-cancel-result stopped=%s after=%.1f fightDist=%d hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot:HasModifier("modifier_teleporting") and "no" or "yes",
					now - bot._fightTpCancelAt,
					math.floor(GetUnitToLocationDistance(bot, Vector(bot._fightTpX or 0, bot._fightTpY or 0, 0))),
					Fu.GetHP(bot)
				)
			)
			bot._fightTpAt, bot._fightTpCancelAt, bot._fightTpNoIncoming = nil, nil, nil
		end
		return
	end
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	if now < stampAt or now - stampAt > TpHoldRules.FIGHT_TP_WATCH or not bot:IsAlive() then
		bot._fightTpAt, bot._fightTpNoIncoming = nil, nil
		return
	end
	if not bot:HasModifier("modifier_teleporting") or now < (bot._fightTpCheckAt or -999) then
		return
	end
	bot._fightTpCheckAt = now + 0.2
	local fight = Vector(bot._fightTpX, bot._fightTpY, 0)
	local landing = nil
	for _, teleport in ipairs(GetIncomingTeleports() or {}) do
		if teleport ~= nil and teleport.playerid == bot:GetPlayerID() then
			landing = teleport.location
			break
		end
	end
	if landing == nil then
		if not bot._fightTpNoIncoming then
			bot._fightTpNoIncoming = true
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-watch why=no-incoming age=%.1f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					now - stampAt
				)
			)
		end
		return
	end
	if Fu.GetLocationToLocationDistance(landing, fight) > TpHoldRules.FIGHT_TP_RADIUS then
		-- Another TP (not the one to the fight): nothing to watch.
		bot._fightTpAt, bot._fightTpNoIncoming = nil, nil
		return
	end
	local allies, enemies = Usage.TpFightCount(fight)
	if not TpHoldRules.FightTpCancel(allies, enemies) then
		return
	end
	local here = bot:GetLocation()
	local home = Fu.GetTeamFountain()
	bot:Action_MoveToLocation(here + (home - here):Normalized() * 300)
	bot._fightTpCancelAt = now
	pcall(
		print,
		string.format(
			"[SHy-TP] t=%.0f %s tp-cancel why=fight-lost allies=%d enemies=%d age=%.1f land=%.0f,%.0f hp=%.2f",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			allies,
			enemies,
			now - stampAt,
			landing.x,
			landing.y,
			Fu.GetHP(bot)
		)
	)
end
-- The landing of a defend TP (#328, maintainer decision, game 101): behind the lane's defended tower, away from the
-- enemy heroes seen near it, or toward our fountain (TpHoldRules.DefendAim). The click is not the lane front any more,
-- so the TP no longer lands between the tower and the wave. Returns the landing (a Vector) and the pick, or nil when
-- the lane has no tower left (the click stays). The [SHy-TP] tp-aim why=defend line is kept on the bot and printed
-- at the cast (Usage.LogDefendTpAim), once per TP.
function Usage.DefendTpAim(laneLabel, target)
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	local laneIds = { top = LANE_TOP, mid = LANE_MID, bot = LANE_BOT }
	local towerIds = {
		top = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
		mid = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
		bot = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
	}
	local towers = {}
	for index, towerId in ipairs(towerIds[laneLabel] or {}) do
		local tower = GetTower(team, towerId)
		if tower ~= nil and tower:IsAlive() then
			local location = tower:GetLocation()
			towers[#towers + 1] = { tier = index, x = location.x, y = location.y }
		end
	end
	local maxAge = TpHoldRules.LAST_SEEN_AGE
	local enemies = {}
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local info = GetHeroLastSeenInfo(playerId)
			local lastSeen = info ~= nil and info[1] or nil
			if lastSeen ~= nil and lastSeen.location ~= nil and lastSeen.time_since_seen < maxAge then
				enemies[#enemies + 1] = { x = lastSeen.location.x, y = lastSeen.location.y }
			end
		end
	end
	local laneId = laneIds[laneLabel]
	local enemyFront = laneId ~= nil and GetLaneFrontLocation(GetOpposingTeam(), laneId, 0) or nil
	local front = enemyFront ~= nil and { x = enemyFront.x, y = enemyFront.y } or nil
	local fountainLoc = Fu.GetTeamFountain()
	local fountain = { x = fountainLoc.x, y = fountainLoc.y }
	-- No lane tower left (#328, game 132 fix): behind the lane's standing barracks, the T4s once they are gone or the
	-- threat is at the T4s / the Ancient (TpHoldRules.BaseTargets; base= on the tp-aim line).
	local base = "-"
	if #towers == 0 then
		local raxIds = {
			top = { BARRACKS_TOP_MELEE, BARRACKS_TOP_RANGED },
			mid = { BARRACKS_MID_MELEE, BARRACKS_MID_RANGED },
			bot = { BARRACKS_BOT_MELEE, BARRACKS_BOT_RANGED },
		}
		local rax, t4s = {}, {}
		for _, raxId in ipairs(raxIds[laneLabel] or {}) do
			local barracks = GetBarracks(team, raxId)
			if barracks ~= nil and barracks:GetHealth() > 0 then
				local location = barracks:GetLocation()
				rax[#rax + 1] = { x = location.x, y = location.y }
			end
		end
		for _, towerId in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
			local tower = GetTower(team, towerId)
			if tower ~= nil and tower:IsAlive() then
				local location = tower:GetLocation()
				t4s[#t4s + 1] = { x = location.x, y = location.y }
			end
		end
		local ancientUnit = GetAncient(team)
		local ancient = nil
		if ancientUnit ~= nil then
			local location = ancientUnit:GetLocation()
			ancient = { x = location.x, y = location.y }
		end
		towers, base = TpHoldRules.BaseTargets(rax, t4s, fountain, ancient, front, enemies)
	end
	if #towers == 0 then
		return nil, nil
	end
	local z = target ~= nil and target.z or 0
	local pick, tried = TpHoldRules.DefendAim(towers, fountain, front, enemies, function(x, y, radius)
		local spot = Vector(x, y, z)
		local alliesThere = 0
		for _, ally in ipairs(Fu.GetAlliesNearLoc(spot, radius)) do
			if ally ~= bot then
				alliesThere = alliesThere + 1
			end
		end
		return #Fu.GetLastSeenEnemiesNearLoc(spot, radius, maxAge), alliesThere
	end)
	if pick == nil then
		return nil, nil
	end
	-- Barracks standing but their landing covered: the T4 behind them took the TP.
	if base == "rax-up" and pick.label ~= "rax" then
		base = "rax-covered"
	end
	-- front= is the landing's distance to the enemy front minus the tower's: above 0 = the landing is on the far side
	-- of the tower from the wave (the in-game check).
	bot._defendTpAimLine = string.format(
		"[SHy-TP] t=%%.0f %s tp-aim why=defend side=%s tower=%s lane=%s base=%s enemies=%d land=%.0f,%.0f landEnemies=%d landAllies=%d pick=%s front=%.0f tried=%s",
		(string.gsub(botName, "npc_dota_hero_", "")),
		pick.side,
		pick.label,
		laneLabel,
		base,
		pick.near,
		pick.landX,
		pick.landY,
		pick.enemies,
		pick.allies,
		pick.why,
		pick.towerFront >= 0 and pick.landFront - pick.towerFront or 0,
		tostring(tried)
	)
	bot._defendTpAimAt = DotaTime()
	bot._defendTpAimPending = { x = pick.landX, y = pick.landY, label = pick.label, lane = laneLabel }
	return Vector(pick.landX, pick.landY, z), pick
end
-- Prints the defend TP's tp-aim line at the cast (once per TP; ItemUsageThink's TP cast).
-- It also keeps the aim for the [SHy-TP] tp-land line (Usage.TrackTeleportJump), which says where the bot stood
-- after the channel (#328, game 132 fix: which building the engine lands a clicked point at is unverified).
function Usage.LogDefendTpAim()
	if bot._defendTpAimLine ~= nil and DotaTime() - (bot._defendTpAimAt or -999) <= 2 then
		pcall(print, string.format(bot._defendTpAimLine, DotaTime()))
		local aim = bot._defendTpAimPending
		if aim ~= nil then
			aim.at = DotaTime()
			bot._defendTpLand = aim
		end
	end
	bot._defendTpAimLine = nil
	bot._defendTpAimPending = nil
end
-- countRadius: the lone-into count's radius (nil: 1800; a base defend TP passes TpHoldRules.BASE_COUNT_RADIUS and its
-- holds read why=base-lone-into-N).
local function TpHoldReason(target, countRadius)
	local ok, targetX, targetY = pcall(function()
		return target.x, target.y
	end)
	if not ok or type(targetX) ~= "number" or type(targetY) ~= "number" then
		return nil
	end
	local now = DotaTime()
	if Fu.GetLocationToLocationDistance(target, Fu.GetTeamFountain()) <= 2500 then
		return nil
	end
	-- #317: a lone-into hold is kept for 3s on the same spot (TpHoldRules.Sticky), renewed while a fresh count there
	-- is still lone (TpHoldRules.StickyNext). The why says which: "+renew" (counted lone again) or "+kept" (not lone
	-- now, the hold runs out at its old time).
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	local holdPrefix = (countRadius or 1800) > 1800 and "base-lone-into-" or "lone-into-"
	local ancient = GetAncient(team)
	local ancientDying = ancient ~= nil
		and Fu.GetHP(ancient) < 0.4
		and Fu.GetLocationToLocationDistance(target, ancient:GetLocation()) <= 2500
	if ancientDying then
		bot._tpHoldUntil = nil
	end
	if TpHoldRules.Sticky(now, bot._tpHoldUntil, bot._tpHoldX, bot._tpHoldY, targetX, targetY) then
		local enemiesNow, alliesNow = Usage.TpHoldCount(target, countRadius)
		local renewed
		bot._tpHoldUntil, renewed =
			TpHoldRules.StickyNext(now, bot._tpHoldUntil, TpHoldRules.Lone(enemiesNow, alliesNow))
		if renewed then
			bot._tpHoldWhy = holdPrefix .. enemiesNow
		end
		return (bot._tpHoldWhy or "sticky") .. (renewed and "+renew" or "+kept"), enemiesNow, alliesNow
	end
	local states = Fu.Utils.GameStates
	local siege = states ~= nil and states.baseSiege or nil
	if
		siege ~= nil
		and now - siege.at <= 25
		and ancient ~= nil
		and Fu.GetLocationToLocationDistance(target, ancient:GetLocation()) > 5000
	then
		return "base-siege", siege.n, -1
	end
	if (bot._defendGroupUpUntil or -1) > now and bot._defendGroupUpPoint ~= nil then
		if Fu.GetLocationToLocationDistance(target, bot._defendGroupUpPoint) > 2000 then
			return "group-up", -1, -1
		end
		-- #328, game 102 t=1189: a TP near the group point skipped the lone-into count below, and Huskar (grouped=1)
		-- landed alone next to 3 enemy heroes at the bottom T3. It goes without the count only once 2 of ours stand at
		-- the point.
		local alliesAtPoint = 0
		for _, ally in ipairs(Fu.GetAlliesNearLoc(bot._defendGroupUpPoint, TpHoldRules.GROUP_UP_RADIUS)) do
			if ally ~= bot then
				alliesAtPoint = alliesAtPoint + 1
			end
		end
		if alliesAtPoint >= TpHoldRules.GROUP_UP_ALLIES then
			return nil
		end
	end
	local enemies, allies = Usage.TpHoldCount(target, countRadius)
	if enemies >= 3 then
		if TpHoldRules.Lone(enemies, allies) and not ancientDying then
			bot._tpHoldUntil, bot._tpHoldX, bot._tpHoldY = now + TpHoldRules.STICKY_SECONDS, targetX, targetY
			bot._tpHoldWhy, bot._tpHoldEnemies, bot._tpHoldAllies = holdPrefix .. enemies, enemies, allies
			return holdPrefix .. enemies, enemies, allies
		end
	end
	return nil
end
-- Live game 122: a group defend TP (defend.lua DefendTpHold, `defend-tp group`) goes in together, so it gets no
-- lone-into hold; only its own spot (the tower; this target is the enemy lane front at it), and only while defend.lua
-- keeps it fresh. A filter on TpHoldReason's answer, so the count above stays as it is.
do
	local countHold = TpHoldReason
	TpHoldReason = function(target, ...)
		local why, enemies, allies = countHold(target, ...)
		if
			why ~= nil
			and string.find(why, "lone-into-", 1, true) ~= nil
			and (bot._defendTpGroupUntil or -999) >= DotaTime()
			and bot._defendTpGroupSpot ~= nil
			and Fu.GetLocationToLocationDistance(target, bot._defendTpGroupSpot) <= 3000
		then
			return nil
		end
		return why, enemies, allies
	end
end
do
	local tpRule = Usage.ConsiderItemDesire["item_tpscroll"]
	Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
		local desire, target, castType, castReason = tpRule(item)
		if desire == nil or desire <= 0 or target == nil then
			return desire, target, castType, castReason
		end
		local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
		local defendLane = TpHoldRules.DefendLane(castReason)
		-- #328 (maintainer decision, game 101): every defend TP lands behind the defended tower, or on its side away
		-- from the enemy heroes (Usage.DefendTpAim); the holds below count that landing. Backup-ally (支援队友) and
		-- team-fight (支援团战) TPs keep their click next to the ally. A landing the bot can walk to is no TP.
		local aimTier = nil
		if defendLane ~= nil then
			local landing, aimPick = Usage.DefendTpAim(defendLane, target)
			if landing ~= nil then
				if GetUnitToLocationDistance(bot, landing) < TpHoldRules.DEFEND_WALK then
					bot._defendTpAimLine = nil
					if DotaTime() >= (bot._defendTpWalkLogAt or -999) then
						bot._defendTpWalkLogAt = DotaTime() + 5
						pcall(
							print,
							string.format(
								"[SHy-TP] t=%.0f %s tp-aim-walk why=near lane=%s land=%.0f,%.0f dist=%d",
								DotaTime(),
								(string.gsub(botName, "npc_dota_hero_", "")),
								defendLane,
								landing.x,
								landing.y,
								math.floor(GetUnitToLocationDistance(bot, landing))
							)
						)
					end
					return BOT_ACTION_DESIRE_NONE
				end
				target = landing
				aimTier = aimPick ~= nil and aimPick.tier or nil
				-- #328, game 102 t=1189: Huskar at hp 0.59 TP'd to the bottom T3 with 3 enemy heroes at it and none of
				-- ours, and died 7s later. Below TpHoldRules.DEFEND_LOW_HP the defend TP waits while 3+ enemy heroes are
				-- counted at the tower and ours are fewer with it (not when our Ancient under 40% is there).
				if aimPick ~= nil then
					local towerLoc = Vector(aimPick.x, aimPick.y, target.z or 0)
					local towerEnemies, towerAllies = Usage.TpHoldCount(towerLoc)
					local ancient = GetAncient(team)
					local ancientDying = ancient ~= nil
						and Fu.GetHP(ancient) < 0.4
						and Fu.GetLocationToLocationDistance(towerLoc, ancient:GetLocation()) <= 2500
					local hpNow = Fu.GetHP(bot)
					if not ancientDying and TpHoldRules.DefendLowHp(hpNow, towerEnemies, towerAllies) then
						bot._defendTpAimLine = nil
						if DotaTime() >= (bot._tpLowHpLogAt or -999) then
							bot._tpLowHpLogAt = DotaTime() + 3
							pcall(
								print,
								string.format(
									"[SHy-TP] t=%.0f %s tp-hold why=low-hp-defend lane=%s tower=%s hp=%.2f enemies=%d allies=%d",
									DotaTime(),
									(string.gsub(botName, "npc_dota_hero_", "")),
									defendLane,
									aimPick.label or ("t" .. tostring(aimPick.tier)),
									hpNow,
									towerEnemies,
									towerAllies
								)
							)
						end
						return BOT_ACTION_DESIRE_NONE
					end
				end
			end
		end
		-- #328 (game 103 fix), 34:49: Spirit Breaker and Huskar TP'd behind the top T4 reading 0 enemy heroes within 1800;
		-- the five Radiant heroes stood about 2400 away and reached the landing 4s later (both dead by 34:59). A defend TP
		-- behind a T3 or a T4 (the base) counts within TpHoldRules.BASE_COUNT_RADIUS: enemy heroes seen in the last 10s,
		-- and ours there or teleporting there.
		local countRadius = nil
		if defendLane ~= nil and (aimTier or 0) >= 3 then
			countRadius = TpHoldRules.BASE_COUNT_RADIUS
		end
		local why, enemies, allies = Usage.TpTimed("tp:hold", TpHoldReason, target, countRadius)
		if why == nil then
			-- Only when it saves time (#12, maintainer): a TP lands at our building nearest the target. Escapes and
			-- heal trips keep their own rules.
			local reason = tostring(castReason)
			local escape = string.find(reason, "撤退", 1, true) ~= nil or reason == "heal-trip"
			local okL, landing = pcall(Fu.GetNearbyLocationToTp, target)
			if not escape and okL and landing ~= nil then
				local speed = math.max(250, bot:GetCurrentMovementSpeed())
				local walk = GetUnitToLocationDistance(bot, target) / speed
				local tp = 3.0 + Fu.GetLocationToLocationDistance(landing, target) / speed
				if tp + 8 > walk then
					if DotaTime() >= (bot._tpWorthLogAt or -999) then
						bot._tpWorthLogAt = DotaTime() + 10
						pcall(
							print,
							string.format(
								"[SHy-TP] t=%.0f %s tp-skip why=not-worth walk=%.0fs tp=%.0fs reason=%s",
								DotaTime(),
								(string.gsub(botName, "npc_dota_hero_", "")),
								walk,
								tp,
								reason
							)
						)
					end
					return BOT_ACTION_DESIRE_NONE
				end
			end
			return desire, target, castType, castReason
		end
		-- #317: a held defend TP aims 700 behind the lane's outermost tower whose landing is clear (TpHoldRules.PickAim),
		-- the tier 3 last. Logs [SHy-TP] tp-aim, then tp-retarget.
		-- A base hold (base-lone-into) is not moved to another tower: the lane's T3 landing is the one just counted.
		if defendLane ~= nil and countRadius == nil and string.find(tostring(why), "lone-into", 1, true) ~= nil then
			local towerIds = {
				top = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
				mid = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
				bot = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
			}
			local fountainLoc = Fu.GetTeamFountain()
			local towers = {}
			for index, towerId in ipairs(towerIds[defendLane] or {}) do
				local tower = GetTower(team, towerId)
				if tower ~= nil and tower:IsAlive() then
					local location = tower:GetLocation()
					towers[#towers + 1] = { tier = index, x = location.x, y = location.y }
				end
			end
			local z = target.z or 0
			-- #328: the target is already behind a tower (Usage.DefendTpAim), so "farther out" is measured from the enemy
			-- front, not from the target (which would skip the tower it is behind).
			local laneIds = { top = LANE_TOP, mid = LANE_MID, bot = LANE_BOT }
			local enemyFront = laneIds[defendLane] ~= nil
					and GetLaneFrontLocation(GetOpposingTeam(), laneIds[defendLane], 0)
				or target
			-- #317, game 238 t=1014 (Keeper of the Light): a landing next to our outnumbered lane front is skipped, as the
			-- fountain TP judges that front (TpHoldRules.FrontSkip); logs [SHy-TP] tp-aim-skip why=front-outnumbered.
			local front = nil
			local frontLoc = laneIds[defendLane] ~= nil
				and GetLaneFrontLocation(team, laneIds[defendLane], TpHoldRules.FRONT_OFFSET)
			if frontLoc then
				local frontAllies = 0
				for _, ally in ipairs(Fu.GetAlliesNearLoc(frontLoc, TpHoldRules.FRONT_RADIUS)) do
					if ally ~= bot then
						frontAllies = frontAllies + 1
					end
				end
				for _, playerId in ipairs(Fu.Utils.GetAllyIdsInTpToLocation(frontLoc, TpHoldRules.FRONT_RADIUS)) do
					if playerId ~= bot:GetPlayerID() then
						frontAllies = frontAllies + 1
					end
				end
				front = {
					x = frontLoc.x,
					y = frontLoc.y,
					enemies = #Fu.GetLastSeenEnemiesNearLoc(
						frontLoc,
						TpHoldRules.FRONT_RADIUS,
						TpHoldRules.LAST_SEEN_AGE
					),
					allies = frontAllies,
				}
			end
			local pick, tried, frontSkipped = TpHoldRules.PickAim(
				towers,
				{ x = fountainLoc.x, y = fountainLoc.y },
				Fu.GetLocationToLocationDistance(enemyFront, fountainLoc),
				function(x, y, radius)
					local spot = Vector(x, y, z)
					local alliesThere = 0
					for _, ally in ipairs(Fu.GetAlliesNearLoc(spot, radius)) do
						if ally ~= bot then
							alliesThere = alliesThere + 1
						end
					end
					return #Fu.GetLastSeenEnemiesNearLoc(spot, radius, TpHoldRules.LAST_SEEN_AGE), alliesThere
				end,
				front
			)
			if frontSkipped ~= nil and #frontSkipped > 0 and DotaTime() >= (bot._tpAimSkipLogAt or -999) then
				bot._tpAimSkipLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-aim-skip why=front-outnumbered lane=%s tier=%s front=%.0f,%.0f frontEnemies=%d frontAllies=%d pick=%s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						defendLane,
						table.concat(frontSkipped, ","),
						front.x,
						front.y,
						front.enemies,
						front.allies,
						pick and ("t" .. pick.tier) or "hold"
					)
				)
			end
			if DotaTime() >= (bot._tpAimLogAt or -999) then
				bot._tpAimLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-aim tower=%s side=behind land=%s enemies1200=%s allies=%s pick=%s why=%s tried=%s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						pick and ("t" .. pick.tier) or "-",
						pick and string.format("%.0f,%.0f", pick.landX, pick.landY) or "-",
						pick and tostring(pick.enemies) or "-",
						pick and tostring(pick.allies) or "-",
						pick and ("t" .. pick.tier) or "hold",
						pick and pick.why or "all-covered",
						tostring(tried)
					)
				)
			end
			if pick ~= nil then
				local landing = Vector(pick.landX, pick.landY, z)
				-- Once per 3s, or when the tier changes (it printed every think).
				if DotaTime() >= (bot._tpRetargetLogAt or -999) or pick.tier ~= bot._tpRetargetTier then
					bot._tpRetargetLogAt = DotaTime() + 3
					bot._tpRetargetTier = pick.tier
					pcall(
						print,
						string.format(
							"[SHy-TP] t=%.0f %s tp-retarget why=%s reason=%s tier=%d from=%.0f,%.0f to=%.0f,%.0f enemies=%d allies=%d",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							why,
							tostring(castReason),
							pick.tier,
							target.x,
							target.y,
							landing.x,
							landing.y,
							enemies,
							allies
						)
					)
				end
				-- The held aim replaced the defend aim: its tp-aim / tp-retarget lines tell the landing.
				bot._defendTpAimLine = nil
				return desire, landing, castType, tostring(castReason) .. ":t" .. pick.tier
			end
		end
		-- Every 5s, or when the why changes (at most once a second): game 100 t=2534-2537, a hold set inside the 5s
		-- went unlogged.
		if
			DotaTime() >= (bot._tpHoldLogAt or -999)
			or why ~= bot._tpHoldLogWhy and DotaTime() >= (bot._tpHoldWhyLogAt or -999)
		then
			bot._tpHoldLogAt = DotaTime() + 5
			bot._tpHoldWhyLogAt = DotaTime() + 1
			bot._tpHoldLogWhy = why
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-hold why=%s reason=%s mode=%s enemies=%d allies=%d to=%.0f,%.0f alive=%s",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					why,
					tostring(castReason),
					tostring(bot:GetActiveMode()),
					enemies,
					allies,
					target.x,
					target.y,
					-- alive= the enemy heroes alive when a base siege holds it (#405: defend.lua clears one under 3).
					why == "base-siege"
							and Fu.Utils.GameStates ~= nil
							and Fu.Utils.GameStates.baseSiege ~= nil
							and tostring(Fu.Utils.GameStates.baseSiege.alive)
						or "-"
				)
			)
		end
		return BOT_ACTION_DESIRE_NONE
	end
end
function Usage.ChargeBlocksTp(item, castReason)
	local ok, breaker, eta, verdict = pcall(Fu.IncomingCharge, bot)
	if not ok or breaker == nil then
		return false
	end
	local okChannel, channel = pcall(item.GetChannelTime, item)
	if not okChannel or type(channel) ~= "number" or channel <= 0 then
		channel = nil
	end
	if not Fu.IncomingChargeRules.TpBlocked(eta, channel) then
		return false
	end
	if DotaTime() >= (bot._tpChargeLogAt or -999) then
		bot._tpChargeLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-skip why=charge eta=%.1f dist=%d verdict=%s reason=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				eta or -1,
				GetUnitToUnitDistance(bot, breaker),
				tostring(verdict),
				tostring(castReason)
			)
		)
	end
	return true
end
-- #343: no TP channel that an enemy Spirit Breaker's charge lands in (Fu.IncomingCharge: his charge heading at the
-- bot within 2500; IncomingChargeRules.TpBlocked: the ETA within the channel, 3s from the handle or the datafeed, plus
-- 0.3s). Every TP reason goes through here (heal trip, defend, push, retreat). Before game 103 only Dark Willow had
-- this (#203). [SHy-TP] t= <hero> tp-skip why=charge eta= dist= verdict= reason= (at most every 3s).
do
	local tpRuleCharge = Usage.ConsiderItemDesire["item_tpscroll"]
	Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
		local desire, target, castType, castReason = tpRuleCharge(item)
		if desire == nil or desire <= 0 or not Usage.ChargeBlocksTp(item, castReason) then
			return desire, target, castType, castReason
		end
		return BOT_ACTION_DESIRE_NONE
	end
end
-- A hero script's own escape comes first (Puck under Spirit Siphon, hero_puck.lua ConsiderSiphonEscape sets
-- bot._noTpUntil). A wrapper, not a line in the TP rule, so it stays apart from the TP rule's own edits (#52).
do
	local tpRuleNoTp = Usage.ConsiderItemDesire["item_tpscroll"]
	Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
		if DotaTime() < (bot._noTpUntil or -999) then
			return BOT_ACTION_DESIRE_NONE
		end
		return tpRuleNoTp(item)
	end
end
-- #328, game 102: a retreat TP to the fountain while the bot dies before the channel ends (TpHoldRules.RetreatTpDies).
-- The bot's own HP is sampled every 0.1s while the TP rule runs (ChargeRules' 0.5-1.5s loss rate; after a gap, the
-- newest sample up to 4s old). A rooted bot never
-- gets here: Usage.TpGatesClosed already closes the TP rule while rooted.
-- [SHy-TP] t= <hero> tp-skip why=dies|burst|roshan|tower reason= ttd= hp= rate= channel= [hitting= burst= regen=]
-- [roshanDist= roshanOnBot=], at most every 2s.
-- Game 185 fix: the input of TpHoldRules.ReachPlan. Enemy heroes in sight within REACH_SCAN (speed, attack range and one
-- attack's damage read from the unit, kept per player for when he goes into the fog) and those seen in the last
-- REACH_UNSEEN seconds at their last-seen spot. held: the time left of a root or stun of ours on him (REACH_DISABLES).
-- safeIn: seconds to walk to our nearest standing tower (into its 600 cover) or to an ally hero. disable: her own ready
-- root or stun (name, ability, duration from its special value, cast range, cast point), nil when none.
-- Spell ranges of the chasers are not read (spellRange 0): an enemy ability's cast range from the API is unverified.
function Usage.TpReachInput(TpHoldRules, chan)
	local scan = 3000
	local seenCache = bot._tpChaserSeen or {}
	bot._tpChaserSeen = seenCache
	local chasers, visible = {}, {}
	local disable = nil
	for name, data in pairs(TpHoldRules.REACH_DISABLES) do
		local ability = bot:GetAbilityByName(name)
		if ability ~= nil and not ability:IsNull() and ability:GetLevel() > 0 and ability:IsFullyCastable() then
			disable = {
				name = name,
				ability = ability,
				duration = ability:GetSpecialValueFloat(data.key) or 0,
				range = ability:GetCastRange() or 0,
				castPoint = ability:GetCastPoint() or 0,
			}
			break
		end
	end
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local dist = GetUnitToUnitDistance(bot, enemy)
			local name = string.gsub(enemy:GetUnitName(), "npc_dota_hero_", "")
			local entry = {
				name = name,
				speed = enemy:GetCurrentMovementSpeed(),
				range = enemy:GetAttackRange(),
				hit = enemy:GetAttackDamage(),
			}
			local okPid, pid = pcall(function()
				return enemy:GetPlayerID()
			end)
			if okPid and pid ~= nil then
				visible[pid] = true
				seenCache[pid] = entry
			end
			if dist <= scan then
				local held = 0
				for _, data in pairs(TpHoldRules.REACH_DISABLES) do
					held = math.max(held, Fu.GetModifierTime(enemy, data.modifier) or 0)
				end
				chasers[#chasers + 1] = {
					name = name,
					unit = enemy,
					dist = dist,
					speed = entry.speed,
					range = entry.range,
					hit = entry.hit,
					held = held,
					unseen = 0,
					spellRange = 0,
					canDisable = Fu.CanCastOnNonMagicImmune(enemy) and Fu.CanCastOnTargetAdvanced(enemy),
				}
			end
		end
	end
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if not visible[pid] and IsHeroAlive(pid) then
			local okInfo, info = pcall(GetHeroLastSeenInfo, pid)
			local seen = okInfo and info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil and (seen.time_since_seen or 999) <= TpHoldRules.REACH_UNSEEN then
				local dist = GetUnitToLocationDistance(bot, seen.location)
				if dist <= scan then
					local known = seenCache[pid]
					if known == nil or known.name == nil then
						-- #317: a chaser never seen in sight gets his picked hero's name, read once per player.
						local okName, selected = pcall(GetSelectedHeroName, pid)
						known = known or {}
						known.name = TpHoldRules.ChaserName(known.name, okName and selected or nil, pid)
						seenCache[pid] = known
					end
					chasers[#chasers + 1] = {
						name = known.name,
						dist = dist,
						speed = known.speed,
						range = known.range,
						hit = known.hit,
						held = 0,
						unseen = seen.time_since_seen or 0,
						spellRange = 0,
						canDisable = false,
					}
				end
			end
		end
	end
	local mySpeed = bot:GetCurrentMovementSpeed() or 0
	local safeIn = nil
	if mySpeed > 0 then
		for towerId = TOWER_TOP_1, TOWER_BASE_2 do
			local tower = GetTower(GetTeam(), towerId)
			if tower ~= nil and tower:IsAlive() then
				local walk = math.max(0, GetUnitToUnitDistance(bot, tower) - 600) / mySpeed
				if safeIn == nil or walk < safeIn then
					safeIn = walk
				end
			end
		end
		for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
			if Fu.IsValidHero(ally) and ally ~= bot and not Fu.IsSuspiciousIllusion(ally) then
				local allyDist = GetUnitToUnitDistance(bot, ally)
				if allyDist <= scan then
					local walk = math.max(0, allyDist - 300) / mySpeed
					if safeIn == nil or walk < safeIn then
						safeIn = walk
					end
				end
			end
		end
	end
	return {
		chan = chan,
		hpShare = Fu.GetHP(bot),
		hp = bot:GetHealth(),
		mySpeed = mySpeed,
		safeIn = safeIn,
		disable = disable,
		chasers = chasers,
	}
end
-- Game 185 fix: a retreat TP's channel (stamped by the TP wrapper when it lets a retreat TP go). Every 0.2s while she
-- channels, the reach plan is read again with the channel left; when a chaser can now reach her before it ends and
-- walking keeps her alive (plan=walk: as fast as him, or she gets to our tower or an ally first), the TP is cancelled
-- (Action_ClearActions, then a move toward our fountain). Otherwise the channel goes on. A move order alone did not
-- end a bot's TP in the team-fight cancel (5 of 5 `tp-cancel-result stopped=no`), so this one clears the actions
-- first; tp-cancel-result says whether it worked. [SHy-TP] tp-cancel why=reach ..., then tp-cancel-result.
function Usage.WatchRetreatTp()
	local stampAt = bot._retreatTpAt
	if stampAt == nil then
		return
	end
	local now = DotaTime()
	if bot._retreatTpCancelAt ~= nil then
		if now - bot._retreatTpCancelAt >= 0.5 or now < bot._retreatTpCancelAt then
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-cancel-result why=reach stopped=%s after=%.1f hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot:HasModifier("modifier_teleporting") and "no" or "yes",
					now - bot._retreatTpCancelAt,
					Fu.GetHP(bot)
				)
			)
			bot._retreatTpAt, bot._retreatTpCancelAt = nil, nil
		end
		return
	end
	local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
	if now < stampAt or now - stampAt > TpHoldRules.TP_CHANNEL + 2 or not bot:IsAlive() then
		bot._retreatTpAt = nil
		return
	end
	if not bot:HasModifier("modifier_teleporting") or now < (bot._retreatTpCheckAt or -999) then
		return
	end
	bot._retreatTpCheckAt = now + 0.2
	local left = Fu.GetModifierTime(bot, "modifier_teleporting") or 0
	local input = Usage.TpReachInput(TpHoldRules, left)
	local plan = TpHoldRules.ReachPlan(input)
	if plan == nil or plan.plan ~= "walk" then
		return
	end
	local here = bot:GetLocation()
	local home = Fu.GetTeamFountain()
	bot:Action_ClearActions(true)
	bot:Action_MoveToLocation(here + (home - here):Normalized() * 300)
	bot._retreatTpCancelAt = now
	pcall(
		print,
		string.format(
			"[SHy-TP] t=%.0f %s tp-cancel why=reach hero=%s dist=%.0f reach=%.1f left=%.1f speed=%.0f/%.0f walk=%s hp=%.2f",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			tostring(plan.chaser.name),
			plan.chaser.dist or -1,
			plan.reach or -1,
			left,
			plan.chaser.speed or -1,
			input.mySpeed or -1,
			tostring(plan.walk),
			Fu.GetHP(bot)
		)
	)
end
do
	local tpRuleDies = Usage.ConsiderItemDesire["item_tpscroll"]
	Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
		local ChargeRules = require(GetScriptDirectory() .. "/lib/systems/charge_rules")
		local now = DotaTime()
		local hpNow = bot:GetHealth()
		bot._tpHpSamples = bot._tpHpSamples or {}
		local samples = bot._tpHpSamples
		local last = samples[#samples]
		-- After a gap in the samples (the item think did not run: a stun, a TP on cooldown), the newest sample up to 4s
		-- old gives the rate until the 0.5-1.5s window fills again. Read before the push drops it.
		local gapRate = nil
		if last ~= nil and now - last.t >= ChargeRules.SAMPLE_MIN_AGE and now - last.t <= 4 then
			gapRate = math.max(0, (last.hp - hpNow) / (now - last.t))
		end
		if last == nil or now - last.t >= 0.1 or now < last.t then
			if last ~= nil and now < last.t then
				-- A reloaded game clock: start over.
				for i = #samples, 1, -1 do
					samples[i] = nil
				end
			end
			ChargeRules.PushSample(samples, now, hpNow)
		end
		local desire, target, castType, castReason = tpRuleDies(item)
		local TpHoldRules = require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
		if desire == nil or desire <= 0 or not TpHoldRules.RETREAT_REASONS[tostring(castReason)] then
			return desire, target, castType, castReason
		end
		-- Always the scroll's channel: travel boots have no rule of their own here, the scroll is what this rule casts.
		local channel = TpHoldRules.TP_CHANNEL
		local rate = ChargeRules.LossRate(samples, now, hpNow) or gapRate
		local dies, ttd = TpHoldRules.RetreatTpDies(hpNow, rate, channel)
		-- #328 (game 103 fix), 5:36: Huskar's regen hid the loss rate. With 2+ enemy heroes hitting and HP under
		-- TpHoldRules.BURST_HP (0.6 since game 104), the TP also needs the bot to outlive their estimated damage over the
		-- channel (TpHoldRules.RetreatTpBurstDies).
		local skipWhy = "dies"
		local burstLine = ""
		-- #317: what the burst and reach checks read, for the tp-after-skip line below.
		local burstRead, reachInput = nil, nil
		-- Game 184 fix: a dies / burst skip holds TpHoldRules.DIES_HOLD seconds (why=dies-hold), and a laning-stage TP
		-- from one enemy hero walks to our tower (why=walk-tower, TpHoldRules.WalkTower).
		if TpHoldRules.DiesHeld(now, bot._tpDiesHoldUntil) then
			dies, skipWhy, ttd = true, "dies-hold", ttd
		elseif not dies then
			local foes = 0
			for _, enemy in ipairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
				if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
					foes = foes + 1
				end
			end
			local towerDist = nil
			for towerId = TOWER_TOP_1, TOWER_BASE_2 do
				local tower = GetTower(GetTeam(), towerId)
				if tower ~= nil and tower:IsAlive() then
					local towerAt = GetUnitToUnitDistance(bot, tower)
					if towerDist == nil or towerAt < towerDist then
						towerDist = towerAt
					end
				end
			end
			if TpHoldRules.WalkTower({ time = now, enemies = foes, hp = Fu.GetHP(bot), towerDist = towerDist }) then
				dies, skipWhy = true, "walk-tower"
				burstLine = string.format(" foes=%d towerDist=%.0f", foes, towerDist or -1)
			end
		end
		-- #317 (games 114-115): the fountain TP with no enemy hero near (撤退:1) waits while Roshan or an enemy tower is
		-- on the bot (TpHoldRules.FountainTpHit; game 115 t=2301 Pudge TP'd with Roshan on him and died in the channel).
		-- Logged on the tp-skip line: why=roshan|tower plus roshanDist= roshanOnBot= (named even when the loss rate also
		-- says dies, so the line tells the attacker).
		if tostring(castReason) == "撤退:1" then
			local roshanDist, roshanOnBot = nil, false
			for _, creep in ipairs(bot:GetNearbyNeutralCreeps(TpHoldRules.ROSHAN_NEAR) or {}) do
				if Fu.IsRoshan(creep) then
					roshanDist = GetUnitToUnitDistance(bot, creep)
					roshanOnBot = creep:GetAttackTarget() == bot
					break
				end
			end
			local hitWhy = TpHoldRules.FountainTpHit(
				tostring(castReason),
				roshanDist,
				roshanOnBot,
				(rate or 0) > 0,
				bot:WasRecentlyDamagedByTower(1.5)
			)
			if hitWhy ~= nil then
				dies, skipWhy = true, hitWhy
				burstLine = string.format(" roshanDist=%.0f roshanOnBot=%s", roshanDist or -1, tostring(roshanOnBot))
			end
		end
		if not dies and Fu.GetHP(bot) < TpHoldRules.BURST_HP then
			local window = channel + TpHoldRules.DIES_MARGIN
			local hitting, burst = 0, 0
			for _, enemy in ipairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(enemy)
					and not Fu.IsSuspiciousIllusion(enemy)
					and bot:WasRecentlyDamagedByHero(enemy, 2.0)
				then
					hitting = hitting + 1
					burst = burst + (enemy:GetEstimatedDamageToTarget(true, bot, window, DAMAGE_TYPE_ALL) or 0)
				end
			end
			local regen = bot:GetHealthRegen() or 0
			local burstDies, burstTtd =
				TpHoldRules.RetreatTpBurstDies(Fu.GetHP(bot), hpNow, hitting, burst, window, regen)
			burstRead = string.format("%d/%.0f", hitting, burst)
			if burstDies then
				dies, ttd, skipWhy = true, burstTtd, "burst"
				burstLine = string.format(" hitting=%d burst=%.0f regen=%.1f", hitting, burst, regen)
			end
		end
		-- Game 185 fix (TpHoldRules.ReachPlan): no TP a chaser reaches during the channel; she walks instead, or roots him
		-- first (plan=disable-tp), and keeps the scroll when nothing helps (plan=walk-caught).
		if not dies then
			local reachChan = channel
			local okChan, itemChan = pcall(function()
				return item:GetChannelTime()
			end)
			if okChan and type(itemChan) == "number" and itemChan > 0 then
				reachChan = itemChan
			end
			local input = Usage.TpReachInput(TpHoldRules, reachChan)
			reachInput = input
			local plan = TpHoldRules.ReachPlan(input)
			if plan ~= nil then
				dies, skipWhy = true, "reach"
				local chaser = plan.chaser
				local cast = "-"
				if plan.plan == "disable-tp" and input.disable ~= nil and Fu.IsValidHero(chaser.unit) then
					bot:Action_UseAbilityOnEntity(input.disable.ability, chaser.unit)
					cast = input.disable.name
				end
				burstLine = string.format(
					" hero=%s dist=%.0f reach=%.1f chan=%.1f speed=%.0f/%.0f walk=%s plan=%s cast=%s unseen=%.1f",
					tostring(chaser.name),
					chaser.dist or -1,
					plan.reach or -1,
					reachChan,
					chaser.speed or -1,
					input.mySpeed or -1,
					tostring(plan.walk),
					plan.plan,
					cast,
					chaser.unseen or 0
				)
			end
		end
		if not dies then
			-- #317 diagnostic (games 300 and 308): a retreat TP let through within DIES_HOLD seconds of a skip (a reach
			-- skip read again, or a dies hold that ran out) prints what the gate read now, so a death in the channel
			-- after it names the input: burst= hitters/damage over the channel ("-": HP above BURST_HP, not read), and
			-- the chaser who reaches the bot first with the rule that let him out (TpHoldRules.ReachSummary). Only after
			-- a skip, at most every 2s.
			local skipAgo = now - (bot._tpLastSkipAt or -999)
			if skipAgo <= TpHoldRules.DIES_HOLD and now >= (bot._tpAfterSkipLogAt or -999) then
				bot._tpAfterSkipLogAt = now + 2
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-after-skip last=%s ago=%.1f reason=%s why=%s hp=%.2f rate=%.0f ttd=%.1f burst=%s reach=%s",
						now,
						(string.gsub(botName, "npc_dota_hero_", "")),
						tostring(bot._tpLastSkipWhy),
						skipAgo,
						tostring(castReason),
						TpHoldRules.ReasonWhy(castReason),
						Fu.GetHP(bot),
						rate or 0,
						ttd or -1,
						burstRead or "-",
						TpHoldRules.ReachSummary(reachInput)
					)
				)
			end
			bot._retreatTpAt = now
			return desire, target, castType, castReason
		end
		if skipWhy == "dies" or skipWhy == "burst" then
			bot._tpDiesHoldUntil = now + TpHoldRules.DIES_HOLD
		end
		if now >= (bot._tpDiesLogAt or -999) then
			bot._tpDiesLogAt = now + 2
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-skip why=%s reason=%s ttd=%.1f hp=%.2f rate=%.0f channel=%.1f%s",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					skipWhy,
					tostring(castReason),
					ttd,
					Fu.GetHP(bot),
					rate or 0,
					channel,
					burstLine
				)
			)
		end
		-- For the tp-after-skip diagnostic above (every skip, logged or not).
		bot._tpLastSkipAt, bot._tpLastSkipWhy = now, skipWhy
		return BOT_ACTION_DESIRE_NONE
	end
end
Usage.ConsiderItemDesire["item_urn_of_shadows"] = function(item)
	if item:GetCurrentCharges() == 0 then
		return BOT_ACTION_DESIRE_NONE
	end
	-- #15: items.txt AbilityCastRange 750 for both (was 950). [SHy-ITEM] urn-cast item= dist= range= over=.
	local UrnRules = require(GetScriptDirectory() .. "/lib/systems/urn_rules")
	local itemName = item:GetName()
	local castRange = UrnRules.CastRange(itemName) + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and (
				Fu.CanCastOnNonMagicImmune(botTarget)
					and Fu.IsInRange(bot, botTarget, castRange)
					and not botTarget:HasModifier("modifier_item_urn_damage")
					and not botTarget:HasModifier("modifier_item_spirit_vessel_damage")
					and not botTarget:HasModifier("modifier_arc_warden_tempest_double")
					and (Fu.GetHP(botTarget) < 0.95 or Fu.IsInRange(bot, botTarget, 700))
				or botTarget:HasModifier("modifier_invoker_cold_snap_freeze")
			)
		then
			Usage.LogUrnCast(itemName, "attack", botTarget, castRange)
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	-- #323: the heal goes to the lowest HP fraction, and waits for an ally under 50% who was just hit
	-- (bots/lib/systems/urn_rules.lua). [SHy-ITEM] urn-heal / urn-hold; #15: dist= and range= at the end of the line
	-- (the ally list reaches range + 80, so a heal may start up to 80 out).
	if bot:GetActiveMode() ~= BOT_MODE_ROSHAN then
		local allyHeroes = Fu.GetNearbyHeroes(bot, castRange + 80, false, BOT_MODE_NONE)
		local candidates = {}
		for _, ally in pairs(allyHeroes) do
			if
				Fu.IsValid(ally)
				and not ally:IsIllusion()
				and ally:DistanceFromFountain() > 800
				and Fu.CanCastOnNonMagicImmune(ally)
				and not ally:HasModifier("modifier_item_spirit_vessel_heal")
				and not ally:HasModifier("modifier_item_urn_heal")
				and not ally:HasModifier("modifier_fountain_aura")
				and not ally:HasModifier("modifier_arc_warden_tempest_double")
				and ally:OriginalGetMaxHealth() - ally:OriginalGetHealth() > 450
			then
				local why = nil
				if ally:WasRecentlyDamagedByAnyHero(3.1) then
					why = "hit"
				elseif #nearbyEnemies > 0 then
					why = "enemies"
				end
				candidates[#candidates + 1] = {
					unit = ally,
					name = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
					hp = ally:OriginalGetHealth() / math.max(1, ally:OriginalGetMaxHealth()),
					ok = why == nil,
					why = why,
				}
			end
		end
		local pick, pickWhy, skipped = UrnRules.PickHeal(candidates)
		if #candidates > 0 and DotaTime() >= (bot._urnLogAt or -999) then
			if pick ~= nil or string.find(pickWhy, "hold:", 1, true) ~= nil then
				bot._urnLogAt = DotaTime() + 2
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s %s why=%s target=%s hp=%.2f skipped=%s dist=%d range=%d",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						pick ~= nil and "urn-heal" or "urn-hold",
						pickWhy,
						pick ~= nil and pick.name or "-",
						pick ~= nil and pick.hp or -1,
						skipped,
						pick ~= nil and math.floor(GetUnitToUnitDistance(bot, pick.unit) or 0) or -1,
						math.floor(castRange)
					)
				)
			end
		end
		if pick ~= nil then
			hEffectTarget = pick.unit
			castReason = "治疗:" .. Fu.Chat.GetNormName(hEffectTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_veil_of_discord"] = function(item)
	-- Techies casts it himself when Blast Off lands; keep it while Blast Off is ready.
	if botName == "npc_dota_hero_techies" then
		local blast = bot:GetAbilityByName("techies_suicide")
		if blast ~= nil and blast:IsTrained() and blast:IsFullyCastable() then
			return BOT_ACTION_DESIRE_NONE
		end
	end
	local radius = 900
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, radius + 50, true, BOT_MODE_NONE)
	local enemyCreeps = bot:GetNearbyCreeps(radius, true)
	if #enemyCreeps >= 6 or #enemyHeroes >= 1 then
		hEffectTarget = bot
		castReason = "启动希瓦"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- The fight plant that was here (going on someone, a visible enemy within 900 who can go invisible) is now
-- Reveal.FightSpot "fight" inside ConsiderSentryReveal, shared with the Ward Dispenser (#612).
Usage.ConsiderItemDesire["item_ward_sentry"] = function(item)
	return Usage.ConsiderSentryReveal(item, false)
end
local ironwoodKillAssistCount = -1
Usage.ConsiderItemDesire["item_ironwood_tree"] = function(item)
	local castRange = 600
	local castType = "ground"
	local hEffectTarget = nil
	local castReason = nil
	if ironwoodKillAssistCount == -1 then
		ironwoodKillAssistCount = GetHeroKills(bot:GetPlayerID()) + GetHeroAssists(bot:GetPlayerID())
	end
	if ironwoodKillAssistCount < GetHeroKills(bot:GetPlayerID()) + GetHeroAssists(bot:GetPlayerID()) then
		ironwoodKillAssistCount = -1
		hEffectTarget = Fu.GetFaceTowardDistanceLocation(bot, castRange)
		castReason = "GG"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_essence_ring"] = function(item)
	if bot:DistanceFromFountain() < 1000 then
		return 0
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if bot:GetMaxHealth() - bot:GetHealth() > 600 and Fu.IsAllowedToSpam(bot, 200) then
		hEffectTarget = bot
		castReason = "治疗自己"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return Usage.ConsiderItemDesire["item_faerie_fire"](item)
end
-- Ash Legion Shield: a damage block for our units within block_radius (800, 6 s; items.txt 2026-12-11). Cast in a fight
-- we are in, hit by a hero in the last 2 s, with 2+ summons or illusions near (a Warlock golem counts as enough).
-- The cheap fight gate comes first (game 239: the old order walked every allied unit, creeps, wards and buildings,
-- on every item think, and Keeper's consider cost up to 587 ms per 10 s window, [SHy-PERF] detail=item_ash_legion_shield;
-- the golem return also cast it outside fights). Only units within the radius are read (GetNearbyCreeps covers
-- summons; GetNearbyHeroes the illusions and Lone Druid's bear).
Usage.ConsiderItemDesire["item_ash_legion_shield"] = function(item)
	if not Fu.IsGoingOnSomeone(bot) or not bot:WasRecentlyDamagedByAnyHero(2.0) then
		return BOT_ACTION_DESIRE_NONE
	end
	local blockRadius = math.min(item:GetSpecialValueInt("block_radius"), 1600)
	local summonCount = 0
	local illusionCount = 0
	for _, allyUnit in ipairs(bot:GetNearbyCreeps(blockRadius, false) or {}) do
		if Fu.IsValid(allyUnit) then
			local unitName = allyUnit:GetUnitName()
			if string.find(unitName, "golem") then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
			if
				-- Unit names are singular: npc_dota_broodmother_spiderling, npc_dota_invoker_forged_spirit,
				-- npc_dota_visage_familiar. The plural / "forge_spirit" spellings never matched.
				string.find(unitName, "broodmother_spider")
				or string.find(unitName, "forged_spirit")
				or string.find(unitName, "boar")
				or string.find(unitName, "furion_treant")
				or string.find(unitName, "familiar")
				or allyUnit:IsDominated()
				or allyUnit:HasModifier("modifier_chen_holy_persuasion")
			then
				summonCount = summonCount + 1
			end
		end
	end
	for _, allyHero in ipairs(bot:GetNearbyHeroes(blockRadius, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValid(allyHero) and (allyHero:IsIllusion() or string.find(allyHero:GetUnitName(), "bear")) then
			illusionCount = illusionCount + 1
		end
	end
	if summonCount >= 2 or illusionCount >= 2 then
		return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_flayers_bota"] = function(item)
	-- These three were undefined globals: the item was never used, and at Roshan the range check
	-- errored (game 034, 45:40 Death Prophet and 46:00 Dragon Knight, ItemUsageThink).
	local bAttacking = Fu.IsAttacking(bot)
	local botAttackRange = bot:GetAttackRange()
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and bAttacking
		then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, botAttackRange + 150)
			and #nEnemyHeroes == 0
			and bAttacking
		then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, botAttackRange + 150)
			and #nEnemyHeroes == 0
			and bAttacking
		then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_idol_of_screeauk"] = function(item)
	if Fu.IsGoingOnSomeone(bot) then
		if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.IsRunning(bot) then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_jidi_pollen_bag"] = function(item)
	local debuffRadius = item:GetSpecialValueInt("debuff_radius")
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(botLocation, debuffRadius)
	if Fu.IsInTeamFight(bot, 1200) then
		if #nInRangeEnemy >= 2 then
			local validEnemyCount = 0
			for _, enemy in pairs(nInRangeEnemy) do
				if
					Fu.IsValidHero(enemy)
					and Fu.CanBeAttacked(enemy)
					and Fu.CanCastOnNonMagicImmune(enemy)
					and not enemy:HasModifier("modifier_doom_bringer_doom_aura_enemy")
					and not enemy:HasModifier("modifier_necrolyte_reapers_scythe")
					and not enemy:HasModifier("modifier_ice_blast")
					and not enemy:HasModifier("modifier_item_spirit_vessel_damage")
				then
					validEnemyCount = validEnemyCount + 1
				end
			end
			if validEnemyCount >= 2 then
				return BOT_ACTION_DESIRE_HIGH, nil, "none"
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, debuffRadius)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not botTarget:HasModifier("modifier_doom_bringer_doom_aura_enemy")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_ice_blast")
			and not botTarget:HasModifier("modifier_item_spirit_vessel_damage")
		then
			return BOT_ACTION_DESIRE_HIGH, nil, "none"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_metamorphic_mandible"] = function(item)
	local duration = item:GetSpecialValueInt("duration")
	if Fu.IsGoingOnSomeone(bot) then
		if bot:WasRecentlyDamagedByAnyHero(2.0) then
			local expectedDamage = 0
			-- nEnemyHeroes was never defined here ("bad argument to pairs", game 020, Pudge).
			for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
				if
					Fu.IsValidHero(enemy)
					and not Fu.IsSuspiciousIllusion(enemy)
					and not enemy:HasModifier("modifier_necrolyte_reapers_scythe")
					and not enemy:IsChanneling()
				then
					if
						enemy:GetAttackTarget() == bot
						or Fu.IsChasingTarget(enemy, bot)
						or enemy:IsFacingLocation(bot:GetLocation(), 15)
						or bot:WasRecentlyDamagedByHero(enemy, 3.0)
					then
						expectedDamage = expectedDamage + enemy:GetAttackDamage() * enemy:GetAttackSpeed() * duration
					end
				end
			end
			if bot:GetActualIncomingDamage(expectedDamage * 1.5, DAMAGE_TYPE_PHYSICAL) < bot:GetHealth() then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_riftshadow_prism"] = function(item)
	local healthCost = item:GetSpecialValueInt("health_cost")
	if Fu.IsGoingOnSomeone(bot) then
		if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.GetHealthAfter(bot:GetHealth() * healthCost) > 0.2 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_spider_legs"] = function(item)
	return Usage.ConsiderItemDesire["item_phase_boots"](item)
end
Usage.ConsiderItemDesire["item_flicker"] = function(item)
	if bot:DistanceFromFountain() < 600 or bot:IsRooted() then
		return BOT_ACTION_DESIRE_NONE
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) and (bot:IsSilenced() or bot:IsRooted()) then
			hEffectTarget = bot
			castReason = "驱散沉默或缠绕"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(3.0) and #enemyHeroes >= 1 then
		hEffectTarget = bot
		castReason = "撤退"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_illusionsts_cape"] = function(item)
	local castRange = 800
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsValid(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
		hEffectTarget = botTarget
		castReason = "辅助攻击"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return Usage.ConsiderItemDesire["item_manta"](item)
end
Usage.ConsiderItemDesire["item_woodland_striders"] = function(item)
	if bot:DistanceFromFountain() < 600 then
		return 0
	end
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(4.0) then
		hEffectTarget = bot
		castReason = "撤退"
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_fallen_sky"] = function(item)
	local castRange = 1600
	local castType = "ground"
	local radius = 315
	local castDelay = 0.5
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
	if Fu.IsGoingOnSomeone(bot) then
		local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, radius, 2)
		if aoeLocation ~= nil then
			hEffectTarget = aoeLocation
			castReason = "Aoe"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
		then
			local predictedLocation = Fu.GetDelayCastLocation(bot, botTarget, castRange, radius, castDelay)
			if predictedLocation ~= nil then
				hEffectTarget = predictedLocation
				castReason = "进攻"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(3.0) then
		local retreatLocation = Fu.GetLocationTowardDistanceLocation(bot, GetAncient(team):GetLocation(), 1600)
		local attackingAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_ATTACK)
		if
			bot:DistanceFromFountain() > 800
			and IsLocationPassable(retreatLocation)
			and (#attackingAllies == 0 or bot:GetActiveModeDesire() > BOT_MODE_DESIRE_VERYHIGH * 0.9)
			and #enemyHeroes >= 1
		then
			hEffectTarget = retreatLocation
			castReason = "撤退"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_ex_machina"] = function(item)
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) then
			local inventorySlots = { 0, 1, 2, 3, 4, 5 }
			local totalCooldown = 0
			for _, slot in pairs(inventorySlots) do
				local slotItem = bot:GetItemInSlot(slot)
				if slotItem ~= nil and slotItem:GetName() ~= "item_refresher" then
					local cooldownRemaining = slotItem:GetCooldownTimeRemaining()
					totalCooldown = totalCooldown + cooldownRemaining
				end
			end
			if totalCooldown >= 30 then
				hEffectTarget = botTarget
				castReason = "刷新CD"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_gungir"] = function(item)
	local hEffectTarget = nil
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000)
	for _, enemy in pairs(nInRangeEnemy) do
		if
			Fu.IsValidTarget(enemy)
			and Fu.IsUnitWillGoInvisible(enemy)
			and Fu.IsClosestToDustLocation(bot, enemy:GetLocation())
			and not Fu.HasInvisCounterBuff(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
		then
			if item:GetName() == "item_gungir" then
				hEffectTarget = enemy:GetLocation()
			end
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, "unit", "Stop invis"
		end
	end
	return Usage.ConsiderItemDesire["item_rod_of_atos"](item)
end
-- Meteor Hammer (Valve data: 2s channel, 600 range, 400 radius, 0.75s stun, burn hits buildings).
-- It had no rule, so it was bought and never cast. A tower or barracks while pushing with no
-- enemy hero near, or a disabled enemy hero in range (the stun lands after the 2s channel).
Usage.ConsiderItemDesire["item_meteor_hammer"] = function(item)
	local range = 600 + castRangeBonus
	if Fu.IsPushing(bot) and #(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) == 0 then
		local buildings = {}
		for _, tower in pairs(bot:GetNearbyTowers(range, true) or {}) do
			buildings[#buildings + 1] = tower
		end
		for _, barracks in pairs(bot:GetNearbyBarracks(range, true) or {}) do
			buildings[#buildings + 1] = barracks
		end
		for _, building in ipairs(buildings) do
			if Fu.IsValidBuilding(building) and Fu.CanBeAttacked(building) then
				return BOT_ACTION_DESIRE_HIGH, building:GetLocation(), "ground", "meteor-building"
			end
		end
	end
	-- Not during OD's timed prison hammer (it lands as the prison ends), and never on an
	-- invulnerable target: game 021, 22:07, OD imprisoned an enemy and this rule cast the hammer
	-- at once on the "disabled" prisoner, which it cannot hit.
	if bot._prison ~= nil then
		return BOT_ACTION_DESIRE_NONE
	end
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, range, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemy)
			and Fu.IsDisabled(enemy)
			and not enemy:IsInvulnerable()
			and Fu.CanCastOnNonMagicImmune(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
		then
			return BOT_ACTION_DESIRE_HIGH, enemy:GetLocation(), "ground", "meteor-disabled"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_pogo_stick"] = function(item)
	local castRange = 1000
	local castType = "none"
	local hEffectTarget = nil
	local castReason = nil
	local enemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 400)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Fu.IsChasingTarget(bot, botTarget)
		then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(botTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if botMode == BOT_MODE_RETREAT and bot:GetActiveModeDesire() > BOT_MODE_DESIRE_HIGH then
		if
			bot:IsFacingLocation(GetAncient(team):GetLocation(), 20)
			and bot:DistanceFromFountain() > 600
			and #enemyHeroes >= 1
		then
			hEffectTarget = bot
			castReason = "撤退了推自己"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_paintball"] = function(item)
	local castRange = 900 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if
		Fu.IsValidHero(botTarget)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Fu.CanCastOnTargetAdvanced(botTarget)
		and Fu.IsInRange(botTarget, bot, castRange)
	then
		hEffectTarget = botTarget
		castReason = "仙灵榴弹:" .. Fu.Chat.GetNormName(hEffectTarget)
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Witchbane (item_heavy_blade, tier 4 neutral). 7.42 scripts/npc/items.txt: AbilityBehavior
-- "DOTA_ABILITY_BEHAVIOR_POINT | DOTA_ABILITY_BEHAVIOR_AOE", AbilityCastRange 700, radius 300, AbilityCooldown 24,
-- AbilityManaCost 50, SpellImmunityType SPELL_IMMUNITY_ENEMIES_NO; tooltip (abilities_english.txt): "Dispel all
-- enemies and allies in a 300 unit radius", a basic dispel. It is a point spell now, so it is cast on a location
-- (#116): the old rule ordered it on a unit. Allies first (the bot included): one with a debuff a basic dispel
-- removes, else one hurt in a fight with an enemy hero beside him; then the bot's target, when it carries a buff a
-- dispel strips or is low. One order every few seconds: a refused order would otherwise repeat on every think.
Usage.ConsiderItemDesire["item_heavy_blade"] = function(item)
	if DotaTime() < (bot._heavyBladeTriedAt or -999) + 4 then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = item:GetCastRange()
	if castRange == nil or castRange <= 0 then
		castRange = 700
	end
	castRange = castRange + castRangeBonus
	local radius = item:GetSpecialValueInt("radius")
	if radius == nil or radius <= 0 then
		radius = 300
	end
	-- The cast point for a unit: its own spot inside the cast range, else the edge of the range toward it (the unit
	-- is then at most half the radius outside the circle's centre).
	local function CastPointFor(unit)
		local unitLoc = unit:GetLocation()
		local dist = GetUnitToLocationDistance(bot, unitLoc)
		if dist <= castRange then
			return unitLoc, dist
		end
		local botLoc = bot:GetLocation()
		return botLoc + (unitLoc - botLoc) * (castRange / dist), dist
	end
	local function Cast(why, unit)
		local loc, dist = CastPointFor(unit)
		bot._heavyBladeTriedAt = DotaTime()
		print(
			string.format(
				"[SHy-NEUTRAL] t=%.0f %s use item=item_heavy_blade why=%s target=%s loc=%.0f,%.0f dist=%.0f range=%.0f",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				why,
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				loc.x,
				loc.y,
				dist,
				castRange
			)
		)
		return BOT_ACTION_DESIRE_HIGH, loc, "ground", why
	end
	local reach = castRange + radius / 2
	local fightAlly = nil
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if Fu.IsValidHero(ally) and Fu.IsInRange(bot, ally, reach) then
			if Dispel ~= nil and not Dispel.IsProtected(ally) then
				local debuffs = Dispel.AnalyzeDebuffs(ally)
				if debuffs.canBasicDispel and debuffs.score >= 4 then
					return Cast("ally-debuff", ally)
				end
			end
			if
				fightAlly == nil
				and (Fu.IsGoingOnSomeone(ally) or Fu.IsRetreating(ally))
				and ally:WasRecentlyDamagedByAnyHero(2.0)
				and Fu.GetHP(ally) < 0.85
			then
				local enemiesNearAlly = Fu.GetNearbyHeroes(ally, radius, true, BOT_MODE_NONE)
				if enemiesNearAlly ~= nil and Fu.IsValidHero(enemiesNearAlly[1]) then
					fightAlly = ally
				end
			end
		end
	end
	if fightAlly ~= nil then
		return Cast("ally-fight", fightAlly)
	end
	if
		Fu.IsGoingOnSomeone(bot)
		and Fu.IsValidHero(botTarget)
		and Fu.IsInRange(bot, botTarget, castRange)
		and Fu.CanCastOnNonMagicImmune(botTarget)
	then
		if Dispel ~= nil and Dispel.HasStrippableBuff(botTarget) then
			return Cast("enemy-buff", botTarget)
		end
		if botTarget:WasRecentlyDamagedByAnyHero(3.0) and Fu.GetHP(botTarget) < 0.7 then
			return Cast("enemy-low", botTarget)
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_boots_of_bearing"] = function(item)
	return Usage.ConsiderItemDesire["item_ancient_janggo"](item)
end
Usage.ConsiderItemDesire["item_new"] = function(item)
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) then
			hEffectTarget = botTarget
			castReason = "进攻:" .. Fu.Chat.GetNormName(botTarget)
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_soul_ring"] = function(item)
	local castType = "none"
	local hEffectTarget = bot
	local castReason = nil
	local activeMode = bot:GetActiveMode()
	local mpRatio = Fu.GetMP(bot)
	local hpRatio = bot:OriginalGetHealth() / bot:OriginalGetMaxHealth()
	-- Techies uses it in his own script, only right before a Blast Off he cannot afford.
	if botName == "npc_dota_hero_techies" then
		return BOT_ACTION_DESIRE_NONE
	end
	if (activeMode == BOT_MODE_FARM or activeMode == BOT_MODE_LANING) and hpRatio > 0.5 and mpRatio < 0.5 then
		return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_pavise"] = function(item)
	local castRange = 1000 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local allyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	local hpRatio = bot:OriginalGetHealth() / bot:OriginalGetMaxHealth()
	for _, ally in pairs(allyHeroes) do
		if
			Fu.IsValidHero(ally)
			and ally ~= bot
			and not ally:IsMagicImmune()
			and not ally:IsInvulnerable()
			and not ally:IsIllusion()
			and not ally:HasModifier("modifier_item_pavise_shield")
			and not ally:HasModifier("modifier_antimage_spell_shield")
			and (
				Fu.IsUnitTargetProjectileIncoming(ally, 800)
				or Fu.IsWillBeCastUnitTargetSpell(ally, 1200)
				or hpRatio < 0.2
			)
		then
			hEffectTarget = ally
			castReason = "帮助队友"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, 2400) and not Fu.IsInRange(bot, botTarget, 800) then
		if #allyHeroes >= 2 then
			local closestAlly = nil
			local closestDistance = 9999
			for _, ally in pairs(allyHeroes) do
				if
					ally ~= bot
					and not ally:IsIllusion()
					and Fu.IsInRange(ally, botTarget, closestDistance)
					and not ally:HasModifier("modifier_item_pavise_shield")
					and not ally:HasModifier("modifier_antimage_spell_shield")
				then
					closestAlly = ally
					closestDistance = GetUnitToUnitDistance(botTarget, ally)
					if Fu.IsHumanPlayer(ally) then
						break
					end
				end
			end
			if closestAlly ~= nil then
				hEffectTarget = closestAlly
				castReason = "先给前排套上"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_harpoon"] = function(item)
	local castRange = 700 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local attackRange = bot:GetAttackRange()
	local target = Fu.GetProperTarget(bot)
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(target)
			and Fu.IsInRange(bot, target, castRange + attackRange)
			and not Fu.IsInRange(bot, target, castRange / 2)
			and not Fu.IsSuspiciousIllusion(target)
		then
			hEffectTarget = target
			castReason = "Harpoon"
			if Fu.WeAreStronger(bot, castRange + attackRange) then
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			else
				return BOT_ACTION_DESIRE_MODERATE, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_disperser"] = function(item)
	local castRange = 600 + castRangeBonus
	local castType = "unit"
	local hEffectTarget = nil
	local castReason = nil
	local attackRange = bot:GetAttackRange()
	local target = Fu.GetProperTarget(bot)
	local nAllyHeroes = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, castRange + attackRange, true, BOT_MODE_NONE)
	if Fu.IsDisabled(bot) then
		if nEnemyHeroes ~= nil and #nEnemyHeroes >= 1 then
			hEffectTarget = bot
			castReason = "Disperser"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	for _, ally in pairs(nAllyHeroes) do
		if
			nEnemyHeroes ~= nil
			and #nEnemyHeroes >= 1
			and ally:WasRecentlyDamagedByAnyHero(2)
			and not Fu.IsSuspiciousIllusion(ally)
		then
			hEffectTarget = ally
			castReason = "Disperser"
			if Fu.IsDisabled(ally) then
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if ally:GetActiveMode() == BOT_MODE_RETREAT and Fu.GetHP(ally) < 0.42 then
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(target)
			and Fu.CanCastOnNonMagicImmune(target)
			and Fu.IsInRange(bot, target, castRange)
			and not Fu.IsSuspiciousIllusion(target)
			and not Fu.IsDisabled(target)
		then
			if
				target:GetCurrentMovementSpeed() > bot:GetCurrentMovementSpeed()
				and bot:IsFacingLocation(target:GetLocation(), 30)
				and not target:IsFacingLocation(bot:GetLocation(), 30)
			then
				hEffectTarget = RandomInt(1, 100) > 20 and target or bot
				castReason = "Disperser"
				if Fu.WeAreStronger(bot, castRange + attackRange) then
					return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
				else
					return BOT_ACTION_DESIRE_MODERATE, hEffectTarget, castType, castReason
				end
			end
		end
	end
	if Fu.IsInTeamFight(bot, castRange + attackRange) then
		local alliesNearBot = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
		if alliesNearBot ~= nil and #alliesNearBot >= 1 and nEnemyHeroes ~= nil and #nEnemyHeroes >= 2 then
			hEffectTarget = bot
			castReason = "Disperser"
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
	end
	if Fu.IsRetreating(bot) then
		if nEnemyHeroes ~= nil and #nEnemyHeroes >= 1 then
			if not Fu.WeAreStronger(bot, castRange + attackRange) or Fu.GetHP(bot) < 0.33 then
				hEffectTarget = RandomInt(1, 100) > 10 and bot or target
				castReason = "Disperser"
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_blood_grenade"] = function(item)
	local castRange = 900
	local radius = 300
	local botHealth = bot:GetHealth()
	local healthCost = 75
	local impactDamage = 50
	local damagePerSecond = 15
	local dotDuration = 5
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local totalDamage = impactDamage + damagePerSecond * dotDuration
	for _, enemy in pairs(nEnemyHeroes) do
		local canKill = Fu.CanKillTarget(enemy, totalDamage, DAMAGE_TYPE_MAGICAL)
		if Fu.IsInRange(bot, enemy, bot:GetAttackRange()) and bot:IsFacingLocation(enemy:GetLocation(), 15) then
			canKill = canKill or Fu.CanKillTarget(enemy, totalDamage + 150, DAMAGE_TYPE_MAGICAL)
		end
		if
			Fu.IsValidHero(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and canKill
			and not Fu.IsSuspiciousIllusion(enemy)
			and botHealth > healthCost * 2
		then
			local nInRangeEnemy = Fu.GetEnemiesNearLoc(enemy:GetLocation(), radius)
			if nInRangeEnemy ~= nil and #nInRangeEnemy >= 1 then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(nInRangeEnemy), "ground", "Blood Grenade"
			end
			return BOT_ACTION_DESIRE_HIGH, enemy:GetLocation(), "ground", "Blood Grenade"
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		for _, enemy in pairs(nEnemyHeroes) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.IsChasingTarget(bot, enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
				and botHealth > healthCost * 2
			then
				local alliesNearTarget = Fu.GetNearbyHeroes(enemy, 1200, true, BOT_MODE_NONE)
				local nInRangeEnemy = Fu.GetNearbyHeroes(enemy, 1200, false, BOT_MODE_NONE)
				if
					alliesNearTarget ~= nil
					and nInRangeEnemy ~= nil
					and #alliesNearTarget >= #nInRangeEnemy
					and #alliesNearTarget >= 1
					and Fu.IsGoingOnSomeone(alliesNearTarget[1])
					and alliesNearTarget[1]:GetAttackTarget() == enemy
					and Fu.IsChasingTarget(alliesNearTarget[1], enemy)
					and not alliesNearTarget[1]:IsIllusion()
					and Fu.GetTotalEstimatedDamageToTarget(alliesNearTarget, enemy) >= enemy:GetHealth()
				then
					local enemiesNearTarget = Fu.GetEnemiesNearLoc(enemy:GetLocation(), radius)
					if enemiesNearTarget ~= nil and #enemiesNearTarget >= 1 then
						return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(enemiesNearTarget), "ground", "Blood Grenade"
					end
					return BOT_ACTION_DESIRE_HIGH, enemy:GetLocation(), "ground", "Blood Grenade"
				end
			end
		end
	end
	-- An early fight item. In any fight, or from 8:00 on anywhere, throw it at an enemy hero in
	-- range instead of waiting for a kill. It otherwise sat in a slot until the game pushed it
	-- into the backpack (bot swaps do not take effect) and it was never thrown.
	local fighting = Fu.IsGoingOnSomeone(bot) or Fu.IsInTeamFight(bot, 1200)
	if (fighting or DotaTime() >= 8 * 60) and botHealth > healthCost * 2 then
		local best, bestCount = nil, 0
		for _, enemy in pairs(nEnemyHeroes) do
			if Fu.IsValidHero(enemy) and Fu.CanCastOnNonMagicImmune(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
				local group = Fu.GetEnemiesNearLoc(enemy:GetLocation(), radius) or {}
				if best == nil or #group > bestCount then
					best, bestCount = enemy, #group
				end
			end
		end
		if best ~= nil then
			local group = Fu.GetEnemiesNearLoc(best:GetLocation(), radius)
			local spot = (group ~= nil and #group >= 2) and Fu.GetCenterOfUnits(group) or best:GetLocation()
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s grenade-throw why=%s target=%s group=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					fighting and "fight" or "late",
					(string.gsub(best:GetUnitName(), "npc_dota_hero_", "")),
					bestCount
				)
			)
			return BOT_ACTION_DESIRE_HIGH, spot, "ground", "Blood Grenade"
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
local smokedRoshanKillTime = 0
-- [SHy-ITEM] smoke: every Smoke of Deceit use with its reason.
local function SmokeLog(why, allies)
	if DotaTime() < (bot._smokeLogAt or -999) then
		return
	end
	bot._smokeLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s smoke why=%s allies=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			allies or 0
		)
	)
end
-- The first enemy tower still standing in a lane, outer to inner.
local function SmokeNextEnemyTower(lane)
	local towerIds = lane == LANE_TOP and { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 }
		or lane == LANE_MID and { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 }
		or { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 }
	for _, towerId in ipairs(towerIds) do
		local tower = GetTower(GetOpposingTeam(), towerId)
		if tower ~= nil and tower:IsAlive() then
			return tower
		end
	end
	return nil
end
local function SmokeDesireRaw(item)
	local radius = 1200
	local castType = "none"
	local hEffectTarget = nil
	local castReason = "Smoke Of Deceit"
	local enemyNearby = false
	local allyHeroes = Fu.GetAllyList(bot, radius)
	local nInRangeEnemy = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	local enemyTowers = bot:GetNearbyTowers(radius, true)
	-- Not before 10:00 (no build buys Smoke before the horn since 29becd3; pos 5 buys one from
	-- 12:00), and never in a lane fight or under our own tower: at 7:00 Techies popped one in
	-- team roam beside Medusa at our T1, in a creep wave.
	if DotaTime() < 10 * 60 then
		return BOT_ACTION_DESIRE_NONE
	end
	if #(bot:GetNearbyLaneCreeps(1000, true) or {}) >= 3 or #(bot:GetNearbyTowers(1000, false) or {}) >= 1 then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Never smoke alone after horn.
	if allyHeroes == nil or #allyHeroes < 2 then
		MatchTrace.Decide(
			bot,
			"smoke_skip",
			"alone",
			string.format("allies=%d mode=%s", allyHeroes and #allyHeroes or 0, tostring(bot:GetActiveMode())),
			8
		)
		return BOT_ACTION_DESIRE_NONE
	end
	if (nInRangeEnemy ~= nil and #nInRangeEnemy == 0) or (enemyTowers ~= nil and #enemyTowers == 0) then
		for _, ally in pairs(allyHeroes) do
			if Fu.IsValidHero(ally) then
				local enemiesNearAlly = Fu.GetNearbyHeroes(ally, radius, true, BOT_MODE_NONE)
				local towersNearAlly = ally:GetNearbyTowers(radius, true)
				if
					(enemiesNearAlly ~= nil and #enemiesNearAlly >= 1)
					or (towersNearAlly ~= nil and #towersNearAlly >= 1)
				then
					enemyNearby = true
					break
				end
			end
		end
	end
	if not enemyNearby then
		local activeMode = bot:GetActiveMode()
		local timeOfDay = Fu.CheckTimeOfDay()
		hEffectTarget = bot
		-- Game 044, 15:08: Puck smoked a team roam right in front of Radiant's bottom T1 while flipping between team
		-- roam and pushing that tower (16 mode changes); walking on to the tower breaks the Smoke. Like push-group:
		-- not within 2500 of an enemy tower, and not while an ally near is in a push mode.
		local roamMode = activeMode == BOT_MODE_ROAM or activeMode == BOT_MODE_TEAM_ROAM
		local roamSkip = nil
		if roamMode then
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
				TOWER_BASE_1,
				TOWER_BASE_2,
			}) do
				local tower = GetTower(GetOpposingTeam(), towerId)
				if tower ~= nil and tower:IsAlive() and GetUnitToUnitDistance(bot, tower) < 2500 then
					roamSkip = "tower-near"
					break
				end
			end
			if roamSkip == nil then
				for _, ally in pairs(allyHeroes) do
					local allyMode = Fu.IsValidHero(ally) and ally:GetActiveMode() or nil
					if
						allyMode == BOT_MODE_PUSH_TOWER_TOP
						or allyMode == BOT_MODE_PUSH_TOWER_MID
						or allyMode == BOT_MODE_PUSH_TOWER_BOT
					then
						roamSkip = "ally-pushing"
						break
					end
				end
			end
			if roamSkip ~= nil and DotaTime() >= (bot._smokeRoamSkipLogAt or -999) then
				bot._smokeRoamSkipLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s smoke-skip why=%s",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						roamSkip
					)
				)
			end
		end
		if roamMode and roamSkip == nil then
			SmokeLog("team-roam", #allyHeroes)
			MatchTrace.Item(bot, "item_smoke_of_deceit", "team_roam", string.format("allies=%d", #allyHeroes))
			return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
		end
		-- A group walking to push a lane, still far from the tower (game 034, 16:30-17:15: four Dire
		-- heroes walked together from Radiant's mid tower to its top tower and killed Grimstroke
		-- and Riki on the way). Smoke hides the group until it reaches the wave.
		local pushLane = activeMode == BOT_MODE_PUSH_TOWER_TOP and LANE_TOP
			or activeMode == BOT_MODE_PUSH_TOWER_MID and LANE_MID
			or activeMode == BOT_MODE_PUSH_TOWER_BOT and LANE_BOT
			or nil
		-- Not with an enemy wave ahead (game 043, 13:49: Radiant smoked, hit the wave on the way and showed itself).
		local waveAhead = #(bot:GetNearbyLaneCreeps(1600, true) or {}) >= 1
		if pushLane ~= nil and #allyHeroes >= 3 and not waveAhead then
			local tower = SmokeNextEnemyTower(pushLane)
			local dist = tower ~= nil and GetUnitToUnitDistance(bot, tower) or 0
			-- Only for a rotation to a lane the group is not on yet (#12, game 091; SmokeRules.PushSmokeOk).
			local okAlong, along = pcall(GetAmountAlongLane, pushLane, bot:GetLocation())
			local laneDist = okAlong and type(along) == "table" and along.distance or nil
			local rotationOk = require(GetScriptDirectory() .. "/lib/systems/smoke_rules").PushSmokeOk(laneDist)
			if dist > 2500 and not rotationOk and DotaTime() >= (bot._smokeSameLaneLogAt or -999) then
				bot._smokeSameLaneLogAt = DotaTime() + 10
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s smoke-skip why=same-lane lane=%d dist=%d tower-dist=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						pushLane,
						math.floor(laneDist or -1),
						math.floor(dist)
					)
				)
			end
			if dist > 2500 and rotationOk then
				SmokeLog(string.format("push-group lane=%d tower-dist=%d", pushLane, math.floor(dist)), #allyHeroes)
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if
			timeOfDay == "day" and GetUnitToLocationDistance(bot, Fu.Utils.RadiantRoshanLoc) < 600
			or timeOfDay == "night" and GetUnitToLocationDistance(bot, Fu.Utils.DireRoshanLoc) < 600
		then
			if GetRoshanKillTime() > smokedRoshanKillTime then
				smokedRoshanKillTime = GetRoshanKillTime()
				SmokeLog("post-roshan", #allyHeroes)
				MatchTrace.Item(bot, "item_smoke_of_deceit", "post_roshan", string.format("allies=%d", #allyHeroes))
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
		if activeMode == BOT_MODE_ROSHAN then
			if timeOfDay == "day" and GetUnitToLocationDistance(bot, Fu.Utils.RadiantRoshanLoc) > 3000 then
				SmokeLog("to-roshan", #allyHeroes)
				MatchTrace.Item(bot, "item_smoke_of_deceit", "to_roshan", string.format("allies=%d", #allyHeroes))
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
			if timeOfDay == "night" and GetUnitToLocationDistance(bot, Fu.Utils.DireRoshanLoc) > 3000 then
				SmokeLog("to-roshan", #allyHeroes)
				MatchTrace.Item(bot, "item_smoke_of_deceit", "to_roshan", string.format("allies=%d", #allyHeroes))
				return BOT_ACTION_DESIRE_HIGH, hEffectTarget, castType, castReason
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Game 043, 13:49-13:56: Rubick smoked a mid push, the group hit a creep wave (Smoke broke), and Grimstroke smoked
-- again 7s later; Dire's Puck did the same (13:29 and 14:12). One Smoke per team per 60s, and none while this bot or
-- an ally within 1200 is still smoked. Log: [SHy-ITEM] smoke-skip why=recent|smoked.
local SMOKE_TEAM_GAP = 60
Usage.ConsiderItemDesire["item_smoke_of_deceit"] = function(item)
	local why = nil
	local lastSmoke = TeamMemory.Get(GetTeam(), "smokeAt")
	if lastSmoke ~= nil and DotaTime() - lastSmoke < SMOKE_TEAM_GAP then
		why = "recent"
	elseif bot:HasModifier("modifier_smoke_of_deceit") then
		why = "smoked"
	else
		for _, ally in pairs(Fu.GetAllyList(bot, 1200) or {}) do
			if Fu.IsValidHero(ally) and ally:HasModifier("modifier_smoke_of_deceit") then
				why = "smoked"
				break
			end
		end
	end
	if why ~= nil then
		if DotaTime() >= (bot._smokeSkipLogAt or -999) then
			bot._smokeSkipLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s smoke-skip why=%s since=%.0f",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					why,
					lastSmoke ~= nil and DotaTime() - lastSmoke or -1
				)
			)
		end
		return BOT_ACTION_DESIRE_NONE
	end
	local desire, target, castType, reason = SmokeDesireRaw(item)
	if desire ~= nil and desire > 0 then
		TeamMemory.Set(GetTeam(), "smokeAt", DotaTime())
	end
	return desire, target, castType, reason
end
local enemyPlayerIds = nil
-- Dust only from a main slot (game 036: 308 "item can't be used from stash" refusals, bursts with the
-- Dust loop on Ogre Magi). The rule below is unchanged otherwise.
local DustDesire
Usage.ConsiderItemDesire["item_dust"] = function(item)
	local dustSlot = bot:FindItemSlot("item_dust")
	if dustSlot < 0 or dustSlot > 5 then
		return BOT_ACTION_DESIRE_NONE
	end
	-- #486: UseDustNow (self-items gate) and the item loop both ask this rule on the same frame.
	-- The answer cannot change within a frame, so compute the enemy scans once and reuse it.
	local frame = GameTime()
	if bot._dustDecideFrame == frame then
		local cached = bot._dustDecideResult
		return cached[1], cached[2], cached[3], cached[4]
	end
	local desire, target, castType, castReason = DustDesire(item)
	bot._dustDecideFrame = frame
	bot._dustDecideResult = { desire, target, castType, castReason }
	return desire, target, castType, castReason
end
-- Every Dust use says why (#15, game 048 22:27: Radiant dusted the bottom lane with no Dire hero near; the
-- fog-vanish, Radiance and unseen-damage uses printed nothing).
-- dist: from the bot to the hero (or his last spot) the Dust is for, nil when it is for no one hero.
local function DustUse(why, name, dist)
	if DotaTime() >= (bot._dustUseLogAt or -999) then
		bot._dustUseLogAt = DotaTime() + 2
		pcall(
			print,
			string.format(
				"[SHy-DUST] t=%.0f %s use why=%s on=%s dist=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				name ~= nil and (string.gsub(name, "npc_dota_hero_", "")) or "-",
				dist ~= nil and string.format("%.0f", dist) or "-"
			)
		)
	end
	return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
end
-- Enemy players who can go invisible: seen with an invisibility ability or item, or an invisibility hero.
local function CanGoInvisible(playerId)
	bot._invisCapable = bot._invisCapable or {}
	if bot._invisCapable[playerId] == nil then
		local name = GetSelectedHeroName(playerId)
		local okR, roles = pcall(require, GetScriptDirectory() .. "/lib/data/hero_roles_map")
		if name ~= nil and okR and type(roles) == "table" and roles.InvisHeroes ~= nil then
			bot._invisCapable[playerId] = roles.InvisHeroes[name] == 1 or nil
		end
	end
	return bot._invisCapable[playerId] == true
end
DustDesire = function(item)
	-- #612: a core's Dust in the way of a new item away from any shop (bots/lib/systems/core_dust.lua sets this once
	-- the rules below had 10 s to use it on an enemy): used to free the slot instead of a walk to a shop to sell it.
	if bot._coreDustUseFor ~= nil then
		bot._coreDustUseFor = nil
		return DustUse("need-slot", nil)
	end
	local radius = 1050
	bot._invisCapable = bot._invisCapable or {}
	-- #486: both loops below used to fetch the same 1600-unit enemy list separately.
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1600) or {}
	for _, enemy in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			local playerId = enemy:GetPlayerID()
			if bot._invisCapable[playerId] ~= true and Fu.HasInvisibilityOrItem(enemy) then
				bot._invisCapable[playerId] = true
			end
		end
	end
	-- Game 031, 28:40: Dazzle used Glimmer Cape (datafeed: 0.5s fade, 5s invisible) and no Dust
	-- came; the rules below only catch the half-second fade, or 0.2-0.5s after he vanished within
	-- 600. An enemy hero seen fading is remembered for 4s; while he is out of sight within 900 of
	-- where he was last seen (Dust: 1050 around the caster), the closest Dust holder reveals.
	do
		local now = DotaTime()
		bot._invisSeen = bot._invisSeen or {}
		for _, enemy in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemy)
				and Fu.IsUnitWillGoInvisible(enemy)
				and not Fu.HasInvisCounterBuff(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				local playerId = enemy:GetPlayerID()
				if bot._invisSeen[playerId] == nil then
					bot._invisSeen[playerId] =
						{ t = now, loc = enemy:GetLocation(), name = enemy:GetUnitName(), logged = false }
				else
					bot._invisSeen[playerId].loc = enemy:GetLocation()
				end
				bot._invisSeen[playerId].seenAt = now
			end
		end
		for playerId, fader in pairs(bot._invisSeen) do
			if now - fader.t > 4 or not IsHeroAlive(playerId) then
				-- Game 029: 15 fades seen, Grimstroke the closest holder 553-999 away, no Dust at all.
				-- Say which condition held it back the last time it was checked.
				if fader.wasClosest and fader.why ~= nil then
					pcall(
						print,
						string.format(
							"[SHy-DUST] t=%.0f %s no-dust on %s why=%s",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							(string.gsub(fader.name, "npc_dota_hero_", "")),
							fader.why
						)
					)
				end
				bot._invisSeen[playerId] = nil
			else
				local info = GetHeroLastSeenInfo(playerId)
				local lastSeen = info ~= nil and info[1] or nil
				-- In sight this frame: his handle's spot. Game 286 t=1975: the last-seen spot lagged Io's Relocate
				-- return and this line said dist=11029 for a hero next to the bot (Reveal.Rules.FaderPlace).
				Reveal.Rules = Reveal.Rules or require(GetScriptDirectory() .. "/lib/systems/invis_counter_rules")
				local loc, gone = Reveal.Rules.FaderPlace(
					fader.seenAt == now,
					fader.loc,
					lastSeen ~= nil and lastSeen.location or nil,
					lastSeen ~= nil and lastSeen.time_since_seen or nil
				)
				local dist = GetUnitToLocationDistance(bot, loc)
				local closest = Fu.IsClosestToDustLocation(bot, loc)
				if closest then
					fader.wasClosest = true
				end
				if not gone then
					fader.why = "still-visible"
				elseif dist > 900 then
					fader.why = string.format("far(%.0f)", dist)
				elseif not closest then
					fader.why = "not-closest"
				elseif not IsLocationVisible(loc) then
					fader.why = "spot-in-fog"
				else
					fader.why = "cast-blocked"
				end
				if not fader.logged and bot:FindItemSlot("item_dust") >= 0 then
					fader.logged = true
					pcall(
						print,
						string.format(
							"[SHy-DUST] t=%.0f %s saw %s fade dist=%.0f slot=%d closest=%s",
							now,
							(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
							(string.gsub(fader.name, "npc_dota_hero_", "")),
							dist,
							bot:FindItemSlot("item_dust"),
							tostring(closest)
						)
					)
				end
				-- Only with his last spot still in our vision: a fader who walked into fog, blinked or
				-- teleported is not worth a Dust (user call).
				-- Game 036, t=895-898: the entry was cleared on the decision, so when the Dust did not go
				-- off the fader was found again next tick and both lines printed ~29 times a second. The
				-- entry now stays (it expires after 4s as before); one try per 2s, one log per entry.
				if gone and dist <= 900 and closest and IsLocationVisible(loc) and now >= (fader.dustAt or -99) + 2 then
					fader.dustAt = now
					fader.why = nil
					if not fader.dustLogged then
						fader.dustLogged = true
						pcall(
							print,
							string.format(
								"[SHy-DUST] t=%.0f %s dust on %s dist=%.0f",
								now,
								(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
								(string.gsub(fader.name, "npc_dota_hero_", "")),
								dist
							)
						)
					end
					return DustUse("faded", fader.name, dist)
				end
			end
		end
	end
	if enemyPlayerIds == nil then
		enemyPlayerIds = GetTeamPlayers(GetOpposingTeam())
	end
	local nearbyTrees = bot:GetNearbyTrees(500)
	if #nearbyTrees < 5 then
		for _, playerId in pairs(enemyPlayerIds) do
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if IsHeroAlive(playerId) and lastSeenInfo ~= nil and CanGoInvisible(playerId) then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and lastSeen.time_since_seen > 0.2
					and lastSeen.time_since_seen < 0.5
					and GetUnitToLocationDistance(bot, lastSeen.location) < radius - 450
					and Fu.IsClosestToDustLocation(bot, lastSeen.location)
				then
					local behindLoc = Fu.GetXUnitsTowardsLocation2(lastSeen.location, direFountain, 200)
					if team == TEAM_DIRE then
						behindLoc = Fu.GetXUnitsTowardsLocation2(lastSeen.location, radiantFountain, 200)
					end
					if IsLocationVisible(behindLoc) and IsLocationPassable(behindLoc) then
						return DustUse(
							"fog-vanish",
							GetSelectedHeroName(playerId),
							GetUnitToLocationDistance(bot, lastSeen.location)
						)
					end
				end
			end
		end
	end
	if
		bot:HasModifier("modifier_sandking_sand_storm_slow")
		or bot:HasModifier("modifier_sandking_sand_storm_slow_aura_thinker")
	then
		return DustUse("sand-storm", nil)
	end
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
	if nInRangeEnemy ~= nil and #nInRangeEnemy == 0 then
		if bot:HasModifier("modifier_item_radiance_debuff") then
			return DustUse("radiance", nil)
		end
		for _, playerId in pairs(enemyPlayerIds) do
			-- Only an enemy who can go invisible (game 049: 4 unseen-damage Dusts on Puck, Tinker and Weaver; Puck and
			-- Tinker have no invisibility, they were in fog).
			if IsHeroAlive(playerId) and bot:WasRecentlyDamagedByPlayer(playerId, 0.5) and CanGoInvisible(playerId) then
				local lastSeenInfo = GetHeroLastSeenInfo(playerId)
				if lastSeenInfo ~= nil then
					local lastSeen = lastSeenInfo[1]
					if lastSeen ~= nil and GetUnitToLocationDistance(bot, lastSeen.location) < radius then
						return DustUse(
							"unseen-damage",
							GetSelectedHeroName(playerId),
							GetUnitToLocationDistance(bot, lastSeen.location)
						)
					end
				end
			end
		end
	else
		for _, enemy in pairs(nInRangeEnemy) do
			if
				Fu.IsValidTarget(enemy)
				and Fu.IsUnitWillGoInvisible(enemy)
				and Fu.IsClosestToDustLocation(bot, enemy:GetLocation())
				and not Fu.HasInvisCounterBuff(enemy)
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				local towersNearEnemy = enemy:GetNearbyTowers(700, true)
				if towersNearEnemy == nil or #towersNearEnemy == 0 then
					return DustUse("about-to-fade", enemy:GetUnitName(), GetUnitToUnitDistance(bot, enemy))
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Roshan's Banner (datafeed: placed within 1200, 120s, buffs our lane creeps in a 600/900/1200
-- radius by level; can be destroyed, melee heroes hit it twice as hard). Bots had no rule for it.
-- Bots carry it in the backpack: a.BannerFromBackpack swaps it into a main slot first.
-- Pushing (user call): planted behind our wave once the wave is at an enemy tower, barracks or
-- the ancient, so the creeps fighting the building get the buff. One banner per push.
-- Pushing, with an enemy tower, barracks or the ancient within 2500: a banner in the backpack goes
-- into a main slot (an empty one, else the cheapest), early enough for any backpack cooldown to run
-- out before the wave reaches the building. Once per 5s.
function Usage.BannerFromBackpack()
	-- Game 036: GetNearbyTowers/GetNearbyBarracks at 2500 ran every tick while pushing (the 5s gate was
	-- set only when a building was found) and the engine warned "querying nearby units with a distance
	-- greater than cached (2500)" 3185 times. Now at most once per 1s, and buildings are read from the
	-- enemy building list by distance, which has no radius cache.
	local now = DotaTime()
	if now < (bot._bannerCheckAt or -999) then
		return
	end
	bot._bannerCheckAt = now + 1
	local slot = bot:FindItemSlot("item_roshans_banner")
	if slot >= 0 and slot <= 5 then
		-- In a main slot: the last swap worked.
		bot._bannerSwapPending, bot._bannerSwapFails = false, 0
	end
	if slot < 6 or slot > 8 or not Fu.IsPushing(bot) or now < (bot._bannerSwapAt or -999) or bot._bannerSwapGaveUp then
		return
	end
	-- A swap was ordered and the banner is still in the backpack: count it. Game 036: 6 swaps, none took.
	if bot._bannerSwapPending then
		bot._bannerSwapPending = false
		bot._bannerSwapFails = (bot._bannerSwapFails or 0) + 1
		if bot._bannerSwapFails >= 3 then
			bot._bannerSwapGaveUp = true
			pcall(
				print,
				string.format(
					"[SHy-BANNER] t=%.0f %s swap-failed tries=%d slot=%d, giving up",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot._bannerSwapFails,
					slot
				)
			)
			return
		end
	end
	local nearestBuilding, nearestDist = nil, 2500
	for _, enemyBuilding in pairs(GetUnitList(UNIT_LIST_ENEMY_BUILDINGS) or {}) do
		if Fu.IsValidBuilding(enemyBuilding) then
			local unitName = enemyBuilding:GetUnitName() or ""
			if enemyBuilding:IsTower() or string.find(unitName, "rax", 1, true) ~= nil then
				local dist = GetUnitToUnitDistance(bot, enemyBuilding)
				if dist <= nearestDist then
					nearestBuilding, nearestDist = enemyBuilding, dist
				end
			end
		end
	end
	local enemyAncient = GetAncient(GetOpposingTeam())
	if nearestBuilding == nil and enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) <= 2500 then
		nearestBuilding = enemyAncient
	end
	if nearestBuilding == nil then
		return
	end
	local destSlot = require(GetScriptDirectory() .. "/lib/systems/item").GetMainInvLessValItemSlot(bot)
	if destSlot == nil or destSlot < 0 then
		return
	end
	bot._bannerSwapAt = DotaTime() + 5
	local swappedOutItem = bot:GetItemInSlot(destSlot)
	-- Forced: the swap wrapper (global_overrides) refuses a swap with an enemy hero within 1000,
	-- and an enemy base always has one (game 029, 52:33-53:24: 9 tries, the banner never moved).
	bot._swapDespiteEnemies = true
	bot._swapDespiteCooldown = true
	pcall(
		print,
		string.format(
			"[SHy-BANNER] t=%.0f %s swap slot%d->%d out=%s building=%s dist=%.0f",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			slot,
			destSlot,
			swappedOutItem ~= nil and swappedOutItem:GetName() or "-",
			(string.gsub(nearestBuilding:GetUnitName(), "npc_dota_", "")),
			GetUnitToUnitDistance(bot, nearestBuilding)
		)
	)
	bot._bannerSwapPending = true
	bot:ActionImmediate_SwapItems(slot, destSlot)
end
Usage.ConsiderItemDesire["item_roshans_banner"] = function(item)
	if not Fu.IsPushing(bot) or bot:WasRecentlyDamagedByAnyHero(1.5) and Fu.GetHP(bot) < 0.4 then
		return BOT_ACTION_DESIRE_NONE
	end
	local building = nil
	local bestDist = 99999
	local candidates = {}
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		table.insert(candidates, tower)
	end
	for _, barracks in pairs(bot:GetNearbyBarracks(1600, true) or {}) do
		table.insert(candidates, barracks)
	end
	local enemyAncient = GetAncient(GetOpposingTeam())
	if enemyAncient ~= nil and GetUnitToUnitDistance(bot, enemyAncient) <= 1600 then
		table.insert(candidates, enemyAncient)
	end
	for _, candidate in ipairs(candidates) do
		if Fu.IsValidBuilding(candidate) and not candidate:IsInvulnerable() then
			local dist = GetUnitToUnitDistance(bot, candidate)
			if dist < bestDist then
				building, bestDist = candidate, dist
			end
		end
	end
	if building == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Our creeps at the building (within 900 of it).
	local wave = {}
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, building) <= 900 then
			table.insert(wave, creep)
		end
	end
	-- 5+ creeps (user call: 3 is too few to be worth it).
	if #wave < 5 then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Not on top of another of our banners.
	for _, allyUnit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		if
			allyUnit ~= nil
			and not allyUnit:IsNull()
			and allyUnit:IsAlive()
			and string.find(allyUnit:GetUnitName(), "roshans_banner")
			and GetUnitToUnitDistance(allyUnit, building) <= 1500
		then
			return BOT_ACTION_DESIRE_NONE
		end
	end
	-- Behind the wave, 250 toward our fountain from its center: the creeps stay in the radius,
	-- and the banner is not the first thing the building shoots.
	local loc = Fu.GetXUnitsTowardsLocation2(Fu.GetCenterOfUnits(wave), Fu.GetTeamFountain(), 250)
	if GetUnitToLocationDistance(bot, loc) > 1150 or not IsLocationPassable(loc) then
		return BOT_ACTION_DESIRE_NONE
	end
	pcall(
		print,
		string.format(
			"[SHy-BANNER] t=%.0f %s plant at=%.0f,%.0f building=%s dist=%.0f creeps=%d",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			loc.x,
			loc.y,
			(string.gsub(building:GetUnitName(), "npc_dota_", "")),
			bestDist,
			#wave
		)
	)
	return BOT_ACTION_DESIRE_HIGH, loc, "ground", nil
end
Usage.ConsiderItemDesire["item_trusty_shovel"] = function(item)
	if GetTeamMember(1):IsBot() then
		return BOT_ACTION_DESIRE_NONE
	end
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000)
	if nInRangeEnemy ~= nil and #nInRangeEnemy == 0 then
		return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), "ground", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_arcane_ring"] = function(item)
	return Usage.ConsiderItemDesire["item_arcane_boots"](item)
end
Usage.ConsiderItemDesire["item_unstable_wand"] = function(item)
	local radius = 1600
	local nInRangeEnemy = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	if
		nInRangeEnemy ~= nil
		and #nInRangeEnemy == 0
		and Fu.GetMP(bot) > 0.5
		and (Fu.IsRetreating(bot) or Fu.IsGoingOnSomeone(bot))
	then
		return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_seeds_of_serenity"] = function(item)
	local radius = 400
	local enemyTowers = bot:GetNearbyTowers(700, true)
	if Fu.IsFarming(bot) then
		if Fu.IsAttacking(bot) then
			local neutralCreeps = bot:GetNearbyNeutralCreeps(radius)
			if
				neutralCreeps ~= nil
				and (#neutralCreeps >= 3 or #neutralCreeps >= 2 and neutralCreeps[1]:IsAncientCreep())
			then
				return BOT_ACTION_DESIRE_HIGH, bot:GetLocation()
			end
			local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
			if laneCreeps ~= nil and #laneCreeps >= 3 then
				return BOT_ACTION_DESIRE_HIGH, bot:GetLocation()
			end
		end
	end
	if Fu.IsPushing(bot) then
		if
			enemyTowers ~= nil
			and #enemyTowers >= 1
			and Fu.IsValidBuilding(botTarget)
			and Fu.IsValidBuilding(enemyTowers[1])
			and Fu.IsAttacking(bot)
			and botTarget == enemyTowers[1]
		then
			return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), "ground", nil
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, radius) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), "ground", nil
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, radius) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), "ground", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_dagger_of_ristul"] = function(item)
	local castType = "none"
	if Fu.GetHP(bot) < 0.4 then
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidTarget(botTarget) and Fu.IsInRange(bot, botTarget, 800) and Fu.GetHP(bot) > 0.5 then
			return BOT_ACTION_DESIRE_HIGH, bot, castType, nil
		end
	end
	if Fu.IsFarming(bot) and Fu.IsAttacking(bot) and Fu.GetHP(bot) > 0.7 then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(600)
		if neutralCreeps ~= nil and #neutralCreeps >= 2 then
			return BOT_ACTION_DESIRE_HIGH, bot, castType, nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_stonefeather_satchel"] = function(item)
	local castType = "none"
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
	if
		#nEnemyHeroes >= 1
		and (Fu.IsRetreating(bot) or Fu.GetHP(bot) < 0.5)
		and not bot:HasModifier("modifier_item_stonefeather_satchel_rocks")
	then
		return BOT_ACTION_DESIRE_HIGH, bot, castType, nil
	end
	if #nEnemyHeroes == 0 and not bot:HasModifier("modifier_item_stonefeather_satchel_feathers") then
		return BOT_ACTION_DESIRE_MODERATE, bot, castType, nil
	end
	return BOT_ACTION_DESIRE_NONE
end
local royalJellyWaitStart = nil
Usage.ConsiderItemDesire["item_royal_jelly"] = function(item)
	if royalJellyWaitStart == nil then
		royalJellyWaitStart = DotaTime()
	else
		if royalJellyWaitStart < DotaTime() - 2.0 then
			local jellyTarget = nil
			for i = 1, #GetTeamPlayers(GetTeam()) do
				local teammate = GetTeamMember(i)
				if
					Fu.IsValidHero(teammate)
					and Fu.IsCore(teammate)
					and not teammate:IsIllusion()
					and not teammate:HasModifier("modifier_royal_jelly")
				then
					jellyTarget = teammate
				end
			end
			if jellyTarget ~= nil then
				royalJellyWaitStart = nil
				return BOT_ACTION_DESIRE_HIGH, jellyTarget, "unit", nil
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_bullwhip"] = function(item)
	local castRange = 850 + castRangeBonus
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "unit", nil
		end
	end
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
	for _, ally in pairs(allyHeroes) do
		if Fu.IsValidHero(ally) and Fu.CanCastOnNonMagicImmune(ally) then
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			if
				enemiesNearAlly ~= nil
				and #enemiesNearAlly >= 1
				and Fu.IsRetreating(ally)
				and ally:DistanceFromFountain() > 1200
				and not Fu.IsRealInvisible(ally)
				and not Fu.IsDisabled(ally)
			then
				return BOT_ACTION_DESIRE_HIGH, ally, "unit", nil
			end
		end
	end
	if item:IsFullyCastable() then
		return BOT_ACTION_DESIRE_HIGH, bot, "unit", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_light_collector"] = function(item)
	local radius = 325
	local nearbyTrees = bot:GetNearbyTrees(radius)
	if Fu.IsGoingOnSomeone(bot) then
		if nearbyTrees ~= nil and #nearbyTrees >= 3 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_craggy_coat"] = function(item)
	local radius = 1200
	if Fu.IsInTeamFight(bot) then
		local enemiesNearby = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
		if enemiesNearby ~= nil and #enemiesNearby >= 2 and bot:WasRecentlyDamagedByAnyHero(1.5) then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		local allyHeroes = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsAttacking(botTarget)
			and bot:WasRecentlyDamagedByAnyHero(1.3)
			and Fu.IsInRange(bot, botTarget, 600)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if allyHeroes ~= nil and targetAllies ~= nil and #allyHeroes >= #targetAllies then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, 500) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, 500) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_psychic_headband"] = function(item)
	local castRange = 600 + castRangeBonus
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), castRange)
	if Fu.IsRetreating(bot) then
		if
			Fu.IsValidHero(nInRangeEnemy[1])
			and Fu.CanCastOnNonMagicImmune(nInRangeEnemy[1])
			and Fu.IsRunning(nInRangeEnemy[1])
			and nInRangeEnemy[1]:IsFacingLocation(bot:GetLocation(), 30)
			and not Fu.IsSuspiciousIllusion(nInRangeEnemy[1])
			and not Fu.IsDisabled(nInRangeEnemy[1])
		then
			return BOT_ACTION_DESIRE_HIGH, nInRangeEnemy[1], "unit", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_ogre_seal_totem"] = function(item)
	local baseRange = 275
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), baseRange * 2)
	if Fu.IsGoingOnSomeone(bot) then
		local allyHeroes = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and bot:IsFacingLocation(botTarget:GetLocation(), 5)
			and Fu.IsInRange(bot, botTarget, baseRange * 2)
			and not Fu.IsInRange(bot, botTarget, baseRange - 75)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not bot:HasModifier("modifier_abaddon_borrowed_time")
			and not bot:HasModifier("modifier_necrolyte_reapers_scythe")
			and not Fu.IsLocationInChrono(botTarget:GetLocation())
			and not Fu.IsLocationInBlackHole(botTarget:GetLocation())
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1000, false, BOT_MODE_NONE)
			if allyHeroes ~= nil and targetAllies ~= nil and #allyHeroes >= #targetAllies then
				return BOT_ACTION_DESIRE_HIGH, bot, "unit", nil
			end
		end
	end
	if Fu.IsRetreating(bot) then
		if
			Fu.IsValidHero(nInRangeEnemy[1])
			and Fu.IsRunning(nInRangeEnemy[1])
			and bot:IsFacingLocation(Fu.GetEscapeLoc(), 15)
			and nInRangeEnemy[1]:IsFacingLocation(bot:GetLocation(), 30)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
local doubloonNextSwap = "health"
Usage.ConsiderItemDesire["item_doubloon"] = function(item)
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000)
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, 1000)
			and Fu.GetHP(bot) > 0.8
			and Fu.GetMP(bot) < 0.5
			and doubloonNextSwap == "mana"
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			doubloonNextSwap = "health"
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsRetreating(bot) then
		if
			Fu.IsValidHero(nInRangeEnemy[1])
			and Fu.IsRunning(nInRangeEnemy[1])
			and nInRangeEnemy[1]:IsFacingLocation(bot:GetLocation(), 30)
			and bot:WasRecentlyDamagedByAnyHero(1.5)
			and Fu.GetHP(bot) < 0.5
			and Fu.GetMP(bot) > 0.75
			-- #410: no mana pool, no mana to swap for health (Fu.GetMP reads 1 for such a hero).
			and not Fu.HasNoManaPool(bot)
			and doubloonNextSwap == "health"
		then
			doubloonNextSwap = "mana"
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_ninja_gear"] = function(item)
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, 2800)
			and not Fu.IsInRange(bot, botTarget, botTarget:GetCurrentVisionRange() + 200)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			local enemyLaneCreeps = bot:GetNearbyLaneCreeps(800, true)
			local enemyTowers = bot:GetNearbyTowers(700, true)
			if enemyLaneCreeps ~= nil and #enemyLaneCreeps == 0 and enemyTowers ~= nil and #enemyTowers == 0 then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	if Fu.IsDefending(bot) then
		-- Was a check of the PUSH modes inside this defend branch, so the lane was always mid.
		local lane = Fu.GetModeLane(bot:GetActiveMode()) or LANE_MID
		local laneFront = GetLaneFrontLocation(team, lane, 0)
		if GetUnitToLocationDistance(bot, laneFront) > 3200 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.CheckTimeOfDay() == "day" and GetUnitToLocationDistance(bot, Fu.Utils.RadiantRoshanLoc) > 3200 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
		if Fu.CheckTimeOfDay() == "night" and GetUnitToLocationDistance(bot, Fu.Utils.DireRoshanLoc) > 3200 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingTormentor(bot) and GetUnitToLocationDistance(bot, Fu.GetTormentorLocation(GetTeam())) > 3200 then
		return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_trickster_cloak"] = function(item)
	return Usage.ConsiderItemDesire["item_invis_sword"](item)
end
Usage.ConsiderItemDesire["item_havoc_hammer"] = function(item)
	local radius = 400
	local damage = 175 + bot:GetAttributeValue(ATTRIBUTE_STRENGTH) * 1.5
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	for _, enemy in pairs(nEnemyHeroes) do
		if
			Fu.IsValidHero(enemy)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Fu.CanKillTarget(enemy, damage, DAMAGE_TYPE_MAGICAL)
			and not Fu.IsSuspiciousIllusion(enemy)
			and not enemy:HasModifier("modifier_abaddon_borrowed_time")
			and not enemy:HasModifier("modifier_dazzle_shallow_grave")
			and not enemy:HasModifier("modifier_oracle_false_promise_timer")
			and not enemy:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000)
		if nInRangeEnemy ~= nil and #nInRangeEnemy >= 2 then
			local enemiesInRadius = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
			if
				enemiesInRadius ~= nil
				and #enemiesInRadius >= 2
				and not Fu.IsLocationInChrono(nInRangeEnemy[1]:GetLocation())
				and not Fu.IsLocationInBlackHole(nInRangeEnemy[1]:GetLocation())
			then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, radius)
			and Fu.IsRunning(botTarget)
			and bot:IsFacingLocation(botTarget:GetLocation(), 30)
			and not botTarget:IsFacingLocation(bot:GetLocation(), 90)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, radius) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, radius) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_martyrs_plate"] = function(item)
	local radius = 900
	if Fu.IsInTeamFight(bot) then
		local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
		if nInRangeEnemy ~= nil and #nInRangeEnemy >= 2 then
			if
				Fu.IsValidHero(nInRangeEnemy[1])
				and Fu.IsValidHero(nInRangeEnemy[2])
				and Fu.IsAttacking(nInRangeEnemy[1])
				and Fu.IsAttacking(nInRangeEnemy[2])
				and Fu.GetHP(bot) > 0.88
				and bot:GetHealth() >= 3800
				and not bot:WasRecentlyDamagedByAnyHero(0.8)
			then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_force_boots"] = function(item)
	local castRange = 700 + castRangeBonus
	local nInRangeEnemy = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	if Fu.IsStuck(bot) then
		return BOT_ACTION_DESIRE_HIGH, bot, "unit", nil
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, 900)
			and Usage.IsWithoutSpellShield(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not Fu.IsLocationInChrono(botTarget:GetLocation())
			and not Fu.IsLocationInBlackHole(botTarget:GetLocation())
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local allyHeroes = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if allyHeroes ~= nil and targetAllies ~= nil and #allyHeroes >= #targetAllies then
				if bot:IsFacingLocation(botTarget:GetLocation(), 15) and #allyHeroes >= #targetAllies + 1 then
					return BOT_ACTION_DESIRE_HIGH, bot, "unit", nil
				end
				local allyCenter = Fu.GetCenterOfUnits(allyHeroes)
				if botTarget:IsFacingLocation(allyCenter, 15) and GetUnitToLocationDistance(bot, allyCenter) >= 750 then
					return BOT_ACTION_DESIRE_HIGH, botTarget, "unit", nil
				end
			end
		end
	end
	if Fu.IsRetreating(bot) then
		if
			nInRangeEnemy ~= nil
			and #nInRangeEnemy >= 1
			and bot:IsFacingLocation(Fu.GetEscapeLoc(), 30)
			and bot:DistanceFromFountain() > 600
			and not Fu.IsRealInvisible(bot)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "unit", nil
		end
	end
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
	for _, ally in pairs(allyHeroes) do
		if Fu.IsValidHero(ally) and Fu.CanCastOnNonMagicImmune(ally) then
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			if
				enemiesNearAlly ~= nil
				and #enemiesNearAlly >= 1
				and Fu.IsRetreating(ally)
				and ally:IsFacingLocation(Fu.GetEscapeLoc(), 30)
				and ally:DistanceFromFountain() > 600
				and ally:WasRecentlyDamagedByAnyHero(2.2)
				and not Fu.IsRealInvisible(ally)
			then
				return BOT_ACTION_DESIRE_HIGH, ally, "unit", nil
			end
			if Fu.IsGoingOnSomeone(ally) then
				local allyTarget = Fu.GetProperTarget(ally)
				if
					Fu.IsValidHero(allyTarget)
					and Fu.CanCastOnNonMagicImmune(allyTarget)
					and ally:IsFacingLocation(allyTarget:GetLocation(), 15)
					and GetUnitToUnitDistance(ally, allyTarget) > ally:GetAttackRange() + 50
					and GetUnitToUnitDistance(ally, allyTarget) < ally:GetAttackRange() + 700
					and Fu.IsRunning(allyTarget)
					and Fu.GetEnemyCount(ally, 1600) <= 3
					and not allyTarget:IsFacingLocation(ally:GetLocation(), 40)
					and not Fu.IsSuspiciousIllusion(allyTarget)
				then
					return BOT_ACTION_DESIRE_HIGH, ally, "unit", nil
				end
			end
			if Fu.IsStuck(ally) then
				return BOT_ACTION_DESIRE_HIGH, ally, "unit", nil
			end
		end
	end
	if bot:DistanceFromFountain() < 2800 then
		for _, enemy in pairs(nInRangeEnemy) do
			if
				Fu.IsValidHero(enemy)
				and Fu.CanCastOnMagicImmune(enemy)
				and enemy:IsFacingLocation(GetAncient(team):GetLocation(), 30)
				and GetUnitToLocationDistance(enemy, GetAncient(team):GetLocation()) < 1600
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				local allyHeroes = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
				local enemyAllies = Fu.GetNearbyHeroes(enemy, 1000, false, BOT_MODE_NONE)
				if allyHeroes ~= nil and enemyAllies ~= nil and #allyHeroes >= #enemyAllies then
					return BOT_ACTION_DESIRE_HIGH, enemy, "unit", nil
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_seer_stone"] = function(item)
	local radius = 800
	if Fu.IsGoingOnSomeone(bot) then
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), 1600, radius, 0, 0)
		local nInRangeEnemy = Fu.GetEnemiesNearLoc(aoe.targetloc, radius)
		local revealTarget = nil
		for _, enemy in pairs(nInRangeEnemy) do
			if
				Fu.IsValidHero(enemy)
				and Fu.IsInRange(bot, enemy, radius)
				and Fu.CanCastOnMagicImmune(enemy)
				and Fu.HasInvisibilityOrItem(enemy)
				and not enemy:HasModifier("modifier_slardar_amplify_damage")
				and not enemy:HasModifier("modifier_item_dustofappearance")
				and not Fu.Site.IsLocationHaveTrueSight(enemy:GetLocation())
			then
				return BOT_ACTION_DESIRE_HIGH, aoe.targetloc, "ground", nil
			end
		end
	end
	local allyHeroCount = 0
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if Fu.IsValidHero(ally) and not Fu.IsSuspiciousIllusion(ally) then
			allyHeroCount = allyHeroCount + 1
		end
	end
	if Fu.IsRoshanAlive() and allyHeroCount == 0 then
		if Fu.CheckTimeOfDay() == "day" and GetUnitToLocationDistance(bot, Fu.Utils.RadiantRoshanLoc) > 1600 then
			return BOT_ACTION_DESIRE_HIGH, Fu.Utils.RadiantRoshanLoc, "ground", nil
		end
		if Fu.CheckTimeOfDay() == "night" and GetUnitToLocationDistance(bot, Fu.Utils.DireRoshanLoc) > 1600 then
			return BOT_ACTION_DESIRE_HIGH, Fu.Utils.DireRoshanLoc, "ground", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_demonicon"] = function(item)
	if Fu.IsPushing(bot) then
		local enemyTowers = bot:GetNearbyTowers(900, true)
		local allyLaneCreeps = bot:GetNearbyLaneCreeps(900, false)
		if enemyTowers ~= nil and #enemyTowers >= 1 and allyLaneCreeps ~= nil and #allyLaneCreeps >= 3 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if
		Fu.IsValidTarget(botTarget)
		and Fu.IsInRange(bot, botTarget, 1000)
		and not botTarget:HasModifier("modifier_abaddon_borrowed_time")
	then
		local targetAllies = Fu.GetNearbyHeroes(botTarget, 1000, false, BOT_MODE_NONE)
		if targetAllies ~= nil then
			if #targetAllies == 0 then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
			if #targetAllies >= 1 then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_force_field"] = function(item)
	local radius = 1200
	local nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), radius)
	for _, enemy in pairs(nInRangeEnemy) do
		if
			Fu.IsValidHero(enemy)
			and enemy:GetAttackTarget() == bot
			and (bot:WasRecentlyDamagedByHero(enemy, 5) or Fu.IsAttackProjectileIncoming(bot, 500))
			and not Fu.IsSuspiciousIllusion(enemy)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_pirate_hat"] = function(item)
	return Usage.ConsiderItemDesire["item_trusty_shovel"](item)
end
Usage.ConsiderItemDesire["item_mana_draught"] = function(item)
	local nEnemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	if
		#nEnemyHeroes == 0
		or Fu.IsValidHero(nEnemyHeroes[1])
			and not Fu.IsInRange(bot, nEnemyHeroes[1], 800)
			and not bot:WasRecentlyDamagedByAnyHero(5.0)
	then
		if Fu.GetMP(bot) < 0.5 then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return Usage.ConsiderGiveManaDraught(item)
end
-- Mana Draught given to an allied hero (#116; numbers and thresholds in bots/lib/systems/neutral_rules.lua). The
-- effect is lost when an enemy hero attacks the ally, so only an ally with no enemy hero near and not hit lately.
-- Whether the engine takes a unit order for this optional-target item is not known: the next call after a give
-- logs give-result (result=refused when the item is still ready well inside its 60 s cooldown).
function Usage.ConsiderGiveManaDraught(item)
	local NeutralRules = require(GetScriptDirectory() .. "/lib/systems/neutral_rules")
	local now = DotaTime()
	local lastGive = bot._manaDraughtGive
	if lastGive ~= nil then
		bot._manaDraughtGive = nil
		print(
			string.format(
				"[SHy-NEUTRAL] t=%.0f %s give-result item=item_mana_draught target=%s result=%s after=%.0f",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				lastGive.target,
				now - lastGive.at < 40 and "refused" or "took",
				now - lastGive.at
			)
		)
		if now - lastGive.at < 40 then
			-- Refused: wait out a cooldown's worth before ordering it on an ally again.
			bot._manaDraughtGiveBlockedUntil = now + 60
		end
	end
	if now < (bot._manaDraughtGiveBlockedUntil or -999) then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = item:GetCastRange()
	if castRange == nil or castRange <= 0 then
		castRange = 650
	end
	local restore = NeutralRules.ManaDraughtRestore(
		item:GetSpecialValueInt("mana_restore"),
		item:GetSpecialValueInt("mana_restore_pct"),
		bot:GetMaxMana()
	)
	if restore <= 0 then
		restore = NeutralRules.ManaDraughtRestore(90, 3, bot:GetMaxMana())
	end
	local myMp = Fu.GetMP(bot)
	local bestAlly, bestMp = nil, 1
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE) or {}) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and ally:GetMaxMana() > 0
			and not ally:HasModifier("modifier_mana_draught_regeneration")
			and not ally:WasRecentlyDamagedByAnyHero(3.0)
		then
			local allyMp = ally:GetMana() / ally:GetMaxMana()
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 900, true, BOT_MODE_NONE)
			if
				allyMp < bestMp
				and (enemiesNearAlly == nil or #enemiesNearAlly == 0)
				and NeutralRules.ManaDraughtGiveWorth(myMp, allyMp, ally:GetMaxMana() - ally:GetMana(), restore)
			then
				bestAlly, bestMp = ally, allyMp
			end
		end
	end
	if bestAlly == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	local allyName = (string.gsub(bestAlly:GetUnitName(), "npc_dota_hero_", ""))
	bot._manaDraughtGive = { at = now, target = allyName }
	print(
		string.format(
			"[SHy-NEUTRAL] t=%.0f %s use item=item_mana_draught why=give target=%s allyMp=%.2f myMp=%.2f restore=%.0f dist=%.0f",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			allyName,
			bestMp,
			myMp,
			restore,
			GetUnitToUnitDistance(bot, bestAlly)
		)
	)
	return BOT_ACTION_DESIRE_HIGH, bestAlly, "unit", "give"
end
Usage.ConsiderItemDesire["item_polliwog_charm"] = function(item)
	local castRange = 1000
	if bot:GetMana() < 75 + 40 then
		return BOT_ACTION_DESIRE_NONE
	end
	local nAllyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
	local healTarget = nil
	local lowestHealth = 99999
	for _, ally in pairs(nAllyHeroes) do
		if
			Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and not ally:HasModifier("modifier_abaddon_borrowed_time")
			and not ally:HasModifier("modifier_necrolyte_reapers_scythe")
			and not ally:HasModifier("modifier_filler_heal")
			and not ally:HasModifier("modifier_elixer_healing")
			and not ally:HasModifier("modifier_flask_healing")
			and not ally:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not ally:HasModifier("modifier_juggernaut_healing_ward_heal")
			and not ally:IsChanneling()
			and ally:GetMaxHealth() - ally:GetHealth() > 100
		then
			if ally:GetHealth() < lowestHealth then
				healTarget = ally
				lowestHealth = ally:GetHealth()
			end
		end
	end
	if healTarget ~= nil then
		return BOT_ACTION_DESIRE_HIGH, healTarget, "unit", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_rippers_lash"] = function(item)
	local castRange = 700
	local radius = 200
	local nAllyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
	for _, ally in pairs(nAllyHeroes) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local allyTarget = ally:GetAttackTarget()
			if Fu.IsGoingOnSomeone(ally) and Fu.IsAttacking(ally) then
				if
					Fu.IsValidHero(allyTarget)
					and Fu.CanBeAttacked(allyTarget)
					and Fu.IsInRange(ally, allyTarget, ally:GetAttackRange() + 50)
					and Fu.IsInRange(bot, allyTarget, castRange)
					and not Fu.IsSuspiciousIllusion(allyTarget)
					and not allyTarget:HasModifier("modifier_abaddon_borrowed_time")
					and not allyTarget:HasModifier("modifier_necrolyte_reapers_scythe")
					and not allyTarget:HasModifier("modifier_dazzle_shallow_grave")
				then
					local aoe = bot:FindAoELocation(true, true, allyTarget:GetLocation(), 0, radius, 0, 0)
					if aoe.count >= 2 then
						return BOT_ACTION_DESIRE_HIGH, aoe.targetloc, "point", nil
					else
						return BOT_ACTION_DESIRE_HIGH, allyTarget:GetLocation(), "point", nil
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_gale_guard"] = function(item)
	local nAllyHeroes = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	local nEnemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	if bot:HasModifier("modifier_abaddon_aphotic_shield") or not Fu.CanBeAttacked(bot) then
		return BOT_ACTION_DESIRE_NONE
	end
	if bot:IsRooted() and #nEnemyHeroes > 0 then
		return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 300)
			and (Fu.GetHP(bot) < 0.65 and bot:WasRecentlyDamagedByAnyHero(3.0))
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot) then
		for _, enemy in pairs(nEnemyHeroes) do
			if
				Fu.IsValidHero(enemy)
				and Fu.IsInRange(bot, enemy, 800)
				and Fu.IsChasingTarget(enemy, bot)
				and not Fu.IsSuspiciousIllusion(enemy)
			then
				if #nEnemyHeroes > #nAllyHeroes or Fu.GetHP(bot) < 0.55 and bot:WasRecentlyDamagedByAnyHero(3.0) then
					return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
				end
			end
		end
	end
	if Fu.IsFarming(bot) then
		local enemyCreeps = bot:GetNearbyCreeps(1600, true)
		if enemyCreeps then
			if
				Fu.IsValid(enemyCreeps[1])
				and Fu.CanBeAttacked(enemyCreeps[1])
				and Fu.GetHP(bot) < 0.25
				and Fu.IsAttacking(bot)
			then
				return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and Fu.IsAttacking(bot)
			and Fu.GetHP(bot) < 0.5
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, 400)
			and Fu.IsAttacking(bot)
			and Fu.GetHP(bot) < 0.5
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_crippling_crossbow"] = function(item)
	local castRange = Fu.GetProperCastRange(false, bot, item:GetCastRange())
	local damage = item:GetSpecialValueInt("damage")
	local nAllyHeroes = bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
	local nEnemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	for _, enemy in pairs(nEnemyHeroes) do
		if
			Fu.IsValidHero(enemy)
			and Fu.IsInRange(bot, enemy, castRange)
			and not Fu.IsInRange(bot, enemy, castRange / 2)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Fu.CanCastOnTargetAdvanced(enemy)
		then
			if
				Fu.CanKillTarget(enemy, damage, DAMAGE_TYPE_MAGICAL)
				and not enemy:HasModifier("modifier_abaddon_borrowed_time")
				and not enemy:HasModifier("modifier_dazzle_shallow_grave")
				and not enemy:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemy:HasModifier("modifier_oracle_false_promise_timer")
			then
				return BOT_ACTION_DESIRE_HIGH, enemy, "unit", nil
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsInRange(bot, botTarget, castRange / 2)
			and Fu.IsChasingTarget(bot, botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "unit", nil
		end
	end
	if Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot) then
		for _, enemy in pairs(nEnemyHeroes) do
			if
				Fu.IsValidHero(enemy)
				and Fu.IsInRange(bot, enemy, castRange)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
				and Fu.IsChasingTarget(enemy, bot)
				and not Fu.IsDisabled(enemy)
			then
				if #nEnemyHeroes > #nAllyHeroes or Fu.GetHP(bot) < 0.55 and bot:WasRecentlyDamagedByAnyHero(3.0) then
					return BOT_ACTION_DESIRE_HIGH, enemy, "unit", nil
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- 7.42 neutral items whose active had no use rule (#116): Red Ledger, Kobold Cup, Brick. Behaviour and numbers
-- are from the 7.42 game files: scripts/npc/items.txt (AbilityBehavior, AbilityValues, cooldown, cast range) and
-- resource/localization/abilities_english.txt (tooltips and notes).
do
	-- One attempt per item every few seconds. The neutral slot is ordered last in ConsiderItems, so a rule whose
	-- order the engine refuses would otherwise replace every other item order on every think. In the log, two
	-- "use" lines for one item closer together than its cooldown mean the order did not take.
	local NEUTRAL_RETRY_GAP = 4
	local lastAttemptAt = {}
	local function AttemptedLately(itemName)
		return DotaTime() < (lastAttemptAt[itemName] or -999) + NEUTRAL_RETRY_GAP
	end
	local function LogNeutralUse(itemName, why, target, detail)
		lastAttemptAt[itemName] = DotaTime()
		local targetName = "-"
		if target ~= nil and target ~= bot and not target:IsNull() then
			targetName = (string.gsub(target:GetUnitName(), "npc_dota_hero_", ""))
		end
		print(
			string.format(
				"[SHy-NEUTRAL] t=%.0f %s use item=%s why=%s target=%s %s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				itemName,
				why,
				targetName,
				detail or ""
			)
		)
	end

	-- Red Ledger (tier 1), "Most Wanted": a list of hero bounties, each worth base_gold (50) plus
	-- gold_per_level_difference (12) per level the target is above the holder; assists pay assist_gold_pct (75%).
	-- The game makes a new list by itself once every bounty is collected (tooltip Note0); the active only
	-- replaces the current list (Note1), cooldown 120 s. So it is pressed only on a list that pays nothing: no
	-- change in the open bounties or in the gold counter for RED_LEDGER_STALE seconds, and no enemy hero near
	-- (a listed hero may be about to die).
	-- Game 050: the holder (Weaver) carried two modifier_item_red_ledger_bounty while no enemy held the item
	-- (min_hit_list_size is 2), so the open bounties are read from the bot's own modifiers. If that reading is
	-- wrong the count stays 0 and the list is simply replaced every RED_LEDGER_STALE seconds.
	local RED_LEDGER_STALE = 240
	local ledgerState = nil
	local ledgerStateSince = 0
	Usage.ConsiderItemDesire["item_red_ledger"] = function(item)
		local openBounties = 0
		local goldEarned = 0
		for index = 0, bot:NumModifiers() - 1 do
			local modifierName = bot:GetModifierName(index)
			if modifierName == "modifier_item_red_ledger_bounty" then
				openBounties = openBounties + 1
			elseif modifierName == "modifier_item_red_ledger_gold" then
				goldEarned = bot:GetModifierStackCount(index) or 0
			end
		end
		local state = openBounties .. "/" .. goldEarned
		if state ~= ledgerState then
			ledgerState = state
			ledgerStateSince = DotaTime()
			return BOT_ACTION_DESIRE_NONE
		end
		local idleTime = DotaTime() - ledgerStateSince
		if
			idleTime < RED_LEDGER_STALE
			or #nearbyEnemies > 0
			or Fu.IsRetreating(bot)
			or AttemptedLately("item_red_ledger")
		then
			return BOT_ACTION_DESIRE_NONE
		end
		ledgerStateSince = DotaTime()
		LogNeutralUse(
			"item_red_ledger",
			"stale-list",
			nil,
			string.format("bounties=%d gold=%d idle=%.0f", openBounties, goldEarned, idleTime)
		)
		return BOT_ACTION_DESIRE_HIGH, bot, "none", "stale-list"
	end

	-- Kobold Cup (tier 1), "One for the Road": movespeed_pct (10%) movement speed for all allied units within
	-- buff_radius (1000) for buff_duration (8 s); cooldown 40 s, 40 mana. Used to get away, to catch a target
	-- that is out of attack range, or to help an ally beside the bot get away. Only the bot's own escape may
	-- take the last mana. No "already buffed" check: the buff is modifier_item_kobold_cup, and whether the
	-- holder carries a modifier of that name all the time is not known.
	local KOBOLD_CUP_MANA_FLOOR = 0.2
	Usage.ConsiderItemDesire["item_kobold_cup"] = function(item)
		if AttemptedLately("item_kobold_cup") or bot:IsRooted() then
			return BOT_ACTION_DESIRE_NONE
		end
		local buffRadius = item:GetSpecialValueInt("buff_radius")
		if buffRadius <= 0 then
			buffRadius = 1000
		end
		local hpRatio = Fu.GetHP(bot)
		if Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot) and bot:DistanceFromFountain() > 600 then
			for _, enemy in pairs(nearbyEnemies) do
				if
					Fu.IsValidHero(enemy)
					and not Fu.IsSuspiciousIllusion(enemy)
					and Fu.IsInRange(bot, enemy, 1200)
					and (bot:WasRecentlyDamagedByHero(enemy, 3.0) or Fu.IsChasingTarget(enemy, bot))
				then
					LogNeutralUse(
						"item_kobold_cup",
						"retreat",
						enemy,
						string.format("hp=%.2f dist=%.0f", hpRatio, GetUnitToUnitDistance(bot, enemy))
					)
					return BOT_ACTION_DESIRE_HIGH, bot, "none", "retreat"
				end
			end
		end
		if bot:GetMana() - item:GetManaCost() < bot:GetMaxMana() * KOBOLD_CUP_MANA_FLOOR then
			return BOT_ACTION_DESIRE_NONE
		end
		if
			(Fu.IsGoingOnSomeone(bot) or botMode == BOT_MODE_ATTACK)
			and Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsRunning(bot)
			and Fu.IsInRange(bot, botTarget, 1600)
			and not Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 100)
			and bot:IsFacingLocation(botTarget:GetLocation(), 30)
		then
			LogNeutralUse(
				"item_kobold_cup",
				"chase",
				botTarget,
				string.format("hp=%.2f dist=%.0f", hpRatio, GetUnitToUnitDistance(bot, botTarget))
			)
			return BOT_ACTION_DESIRE_HIGH, bot, "none", "chase"
		end
		for _, ally in pairs(Fu.GetNearbyHeroes(bot, buffRadius, false, BOT_MODE_NONE) or {}) do
			if
				ally ~= bot
				and Fu.IsValidHero(ally)
				and not ally:IsIllusion()
				and Fu.IsRetreating(ally)
				and ally:WasRecentlyDamagedByAnyHero(3.0)
				and not ally:IsRooted()
				and not ally:IsStunned()
			then
				local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1000, true, BOT_MODE_NONE)
				if enemiesNearAlly ~= nil and #enemiesNearAlly >= 1 then
					LogNeutralUse(
						"item_kobold_cup",
						"ally-escape",
						ally,
						string.format("allyHp=%.2f allyDist=%.0f", Fu.GetHP(ally), GetUnitToUnitDistance(bot, ally))
					)
					return BOT_ACTION_DESIRE_HIGH, bot, "none", "ally-escape"
				end
			end
		end
		return BOT_ACTION_DESIRE_NONE
	end

	-- Brick (tier 2): thrown at an enemy within AbilityCastRange (600): `damage` (150) physical damage, and it
	-- removes `barrier_damage` (200) from any barrier on the target; cooldown 30 s, no mana, projectile speed
	-- 1400. The item has no SpellImmunityType, so debuff-immune targets are skipped; the damage is physical, so
	-- attack-immune (ethereal) targets are skipped too (Fu.CanBeAttacked). Only targets inside the real cast
	-- range: an order that needs a walk first can be replaced before the throw, and the log line would lie.
	-- botMode is the mode ConsiderItems promotes to attack when the bot fights during a push or a defence.
	-- Barrier modifiers: the ones whose tooltip in abilities_english.txt (7.42) says they absorb a set amount of
	-- damage. Percentage reductions, block chances and Refraction's instances are left out.
	local BRICK_BARRIER_MODIFIERS = {
		"modifier_abaddon_aphotic_shield",
		"modifier_bloodseeker_blood_mist_barrier",
		"modifier_crystal_maiden_crystal_nova_barrier",
		"modifier_dazzle_nothl_boon_shield",
		"modifier_furion_teleport_shield",
		"modifier_legion_commander_overwhelming_odds_shield",
		"modifier_lina_laguna_blade_barrier",
		"modifier_marci_bodyguarded",
		"modifier_obsidian_destroyer_equilibrium_barrier",
		"modifier_oracle_diviners_deck_the_tower",
		"modifier_pangolier_shield_crash_buff",
		"modifier_skywrath_mage_shield_barrier",
		"modifier_tinker_defense_matrix",
		"modifier_void_spirit_resonant_pulse_physical_buff",
		"modifier_item_ash_legion_shield",
		"modifier_item_consecrated_wraps_auto_barrier",
		"modifier_item_pavise_shield",
		"modifier_item_pipe_barrier",
		"modifier_rune_shield",
	}
	local function BarrierOn(unit)
		for _, modifierName in ipairs(BRICK_BARRIER_MODIFIERS) do
			if unit:HasModifier(modifierName) then
				return modifierName
			end
		end
		return nil
	end
	Usage.ConsiderItemDesire["item_brick"] = function(item)
		if AttemptedLately("item_brick") then
			return BOT_ACTION_DESIRE_NONE
		end
		local castRange = item:GetCastRange()
		if castRange == nil or castRange <= 0 then
			castRange = 600
		end
		local damage = item:GetSpecialValueInt("damage")
		local function CanBrick(enemy)
			return Fu.IsValidHero(enemy)
				and Fu.IsInRange(bot, enemy, castRange)
				and Fu.CanBeAttacked(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
		end
		for _, enemy in pairs(nearbyEnemies) do
			if
				CanBrick(enemy)
				and BarrierOn(enemy) == nil
				and Fu.CanKillTarget(enemy, damage, DAMAGE_TYPE_PHYSICAL)
				and not enemy:HasModifier("modifier_abaddon_borrowed_time")
				and not enemy:HasModifier("modifier_dazzle_shallow_grave")
				and not enemy:HasModifier("modifier_oracle_false_promise_timer")
			then
				LogNeutralUse(
					"item_brick",
					"kill",
					enemy,
					string.format("hp=%d dist=%.0f", enemy:GetHealth(), GetUnitToUnitDistance(bot, enemy))
				)
				return BOT_ACTION_DESIRE_HIGH, enemy, "unit", "kill"
			end
		end
		if (Fu.IsGoingOnSomeone(bot) or botMode == BOT_MODE_ATTACK) and CanBrick(botTarget) then
			local barrierName = BarrierOn(botTarget)
			local why = barrierName ~= nil and "barrier" or "fight"
			LogNeutralUse(
				"item_brick",
				why,
				botTarget,
				string.format(
					"hp=%d dist=%.0f barrier=%s",
					botTarget:GetHealth(),
					GetUnitToUnitDistance(bot, botTarget),
					barrierName ~= nil and (string.gsub(barrierName, "^modifier_", "")) or "-"
				)
			)
			return BOT_ACTION_DESIRE_HIGH, botTarget, "unit", why
		end
		return BOT_ACTION_DESIRE_NONE
	end
end
Usage.ConsiderItemDesire["item_pyrrhic_cloak"] = function(item)
	local castRange = Fu.GetProperCastRange(false, bot, item:GetCastRange())
	local nEnemyHeroes = bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	if
		Fu.IsNotAttackProjectileIncoming(bot, 400)
		and Fu.IsValidHero(nEnemyHeroes[1])
		and Fu.IsInRange(bot, nEnemyHeroes[1], castRange)
		and Fu.CanCastOnNonMagicImmune(nEnemyHeroes[1])
		and Fu.CanCastOnTargetAdvanced(nEnemyHeroes[1])
	then
		return BOT_ACTION_DESIRE_HIGH, nEnemyHeroes[1], "unit", nil
	end
	for _, enemy in pairs(nEnemyHeroes) do
		if
			Fu.IsValidHero(enemy)
			and Fu.IsInRange(bot, enemy, castRange)
			and Fu.CanCastOnNonMagicImmune(enemy)
			and Fu.CanCastOnTargetAdvanced(enemy)
			and enemy:GetAttackTarget() == bot
			and (bot:WasRecentlyDamagedByHero(enemy, 3.0) or Fu.IsAttackProjectileIncoming(bot, 1000))
		then
			return BOT_ACTION_DESIRE_HIGH, enemy, "unit", nil
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_minotaur_horn"] = function(item)
	if
		bot:IsMagicImmune()
		or not Fu.CanBeAttacked(bot)
		-- Already protected: skip. Was "or not lotus or not spell shield", which needed BOTH buffs
		-- to get past this check, so the horn was never used.
		or bot:HasModifier("modifier_item_lotus_orb_active")
		or bot:HasModifier("modifier_antimage_spell_shield")
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local nEnemyHeroes = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
	-- Were globals; nAllyHeroes was never set at all (nil count, runtime error).
	local nInRangeEnemy
	local nAllyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
	if (Fu.IsGoingOnSomeone(bot) or Fu.IsRetreating(bot) and not Fu.IsRealInvisible(bot)) and #nEnemyHeroes > 0 then
		if bot:IsRooted() then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
		nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 600)
		if
			bot:IsSilenced()
			and #nInRangeEnemy >= 2
			and not bot:HasModifier("modifier_item_mask_of_madness_berserk")
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
		if
			Fu.IsNotAttackProjectileIncoming(bot, 300)
			or Fu.IsWillBeCastUnitTargetSpell(bot, 300)
			or Fu.IsWillBeCastPointSpell(bot, 300)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
		nInRangeEnemy = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
		if
			#nInRangeEnemy > #nAllyHeroes
			and Fu.GetHP(bot) < 0.6
			and Fu.IsValidHero(nInRangeEnemy[1])
			and (Fu.IsChasingTarget(nInRangeEnemy[1], bot) or nInRangeEnemy[1]:GetAttackTarget() == bot)
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
		end
	end
	if
		bot:HasModifier("modifier_jakiro_macropyre_burn")
		or bot:HasModifier("modifier_lich_chainfrost_slow")
		or bot:HasModifier("modifier_crystal_maiden_freezing_field_slow")
		or bot:HasModifier("modifier_puck_coiled")
		or bot:HasModifier("modifier_skywrath_mystic_flare_aura_effect")
		or bot:HasModifier("modifier_snapfire_magma_burn_slow")
		or bot:HasModifier("modifier_sand_king_epicenter_slow")
	then
		return BOT_ACTION_DESIRE_HIGH, bot, "none", nil
	end
	return BOT_ACTION_DESIRE_NONE
end
Usage.ConsiderItemDesire["item_book_of_shadows"] = function(item)
	local castRange = 700 + castRangeBonus
	local allyHeroes = Fu.GetAlliesNearLoc(bot:GetLocation(), castRange)
	for _, ally in pairs(allyHeroes) do
		if Fu.IsValidHero(ally) and Fu.CanCastOnNonMagicImmune(ally) and ally:WasRecentlyDamagedByAnyHero(3) then
			local enemiesNearAlly = Fu.GetNearbyHeroes(ally, 1200, true, BOT_MODE_NONE)
			if
				enemiesNearAlly ~= nil
				and #enemiesNearAlly >= 1
				and Fu.IsRetreating(ally)
				and not Fu.IsRealInvisible(ally)
				and not Fu.IsDisabled(ally)
				and ally:DistanceFromFountain() > 1200
			then
				return BOT_ACTION_DESIRE_HIGH, ally, "unit", nil
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function Usage.IsTargetedByEnemy(unit)
	local enemyHeroes = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	for _, enemy in pairs(enemyHeroes) do
		if Fu.IsValidHero(enemy) then
			if
				GetUnitToUnitDistance(unit, enemy) <= enemy:GetAttackRange() + 200
				and enemy:GetAttackTarget() == unit
			then
				return true
			end
		end
	end
	return false
end
-- Glyph of Fortification (#12). Only team slot 1 decides, and only when all five players are bots: every bot runs
-- this every 2s and the Glyph is one team-wide resource, so one bot decides for the team; and with a human teammate
-- the human keeps the shared Glyph for their own call (a bot spending it would take the charge from them). The rules
-- (values, 7.42 sources) are in bots/lib/systems/glyph_rules.lua. Our own charge count is only valid because of this
-- guard (no one else on the team casts).
-- lastAt: our last Glyph per building name; allyLoc: our heroes' locations at the last tick (walking in or not);
-- lastHelpLog: the last save glyph-skip line (no-help, t1-last-charge, ...) per building; lastOverlapAt: our last
-- fight-overlap Glyph (GlyphRules.FIGHT_REPEAT; nil until one).
local GlyphState =
	{ charges = nil, towerHp = {}, pending = nil, lastWaitLog = -100, lastAt = {}, allyLoc = {}, lastHelpLog = {} }
local GLYPH_TOWERS = {
	{ id = TOWER_TOP_1, name = "top_1", tier = 1 },
	{ id = TOWER_MID_1, name = "mid_1", tier = 1 },
	{ id = TOWER_BOT_1, name = "bot_1", tier = 1 },
	{ id = TOWER_TOP_2, name = "top_2", tier = 2 },
	{ id = TOWER_MID_2, name = "mid_2", tier = 2 },
	{ id = TOWER_BOT_2, name = "bot_2", tier = 2 },
	{ id = TOWER_TOP_3, name = "top_3", tier = 3 },
	{ id = TOWER_MID_3, name = "mid_3", tier = 3 },
	{ id = TOWER_BOT_3, name = "bot_3", tier = 3 },
	{ id = TOWER_BASE_1, name = "base_1", tier = 4 },
	{ id = TOWER_BASE_2, name = "base_2", tier = 4 },
}
-- Distinct enemy heroes (by player ID, no illusions or clones) within radius of the unit.
local function GlyphEnemiesNear(unit, radius)
	local found, seen = {}, {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and GetUnitToUnitDistance(unit, enemy) <= radius then
			local id = enemy:GetPlayerID()
			if not seen[id] then
				seen[id] = true
				found[#found + 1] = enemy
			end
		end
	end
	return found
end
-- Our heroes within ALLY_RADIUS of the tower that attack one of the enemies or were hit by one in the last 2s.
local function GlyphAlliesFighting(tower, enemies)
	local count, seen = 0, {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if
			Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and not seen[ally:GetPlayerID()]
			and GetUnitToUnitDistance(ally, tower) <= GlyphRules.ALLY_RADIUS
		then
			local target = ally:GetAttackTarget()
			for _, enemy in pairs(enemies) do
				if target == enemy or enemy:GetAttackTarget() == ally or ally:WasRecentlyDamagedByHero(enemy, 2) then
					seen[ally:GetPlayerID()] = true
					count = count + 1
					break
				end
			end
		end
	end
	return count
end
local function GlyphTowerAttacked(tower)
	if Usage.IsTargetedByEnemy(tower) then
		return true
	end
	for _, creep in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS)) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == tower then
			return true
		end
	end
	return false
end
-- Our heroes on the way to a building, who can help within its 7s of Glyph (#12, second save Glyph): alive, not
-- retreating, within HELP_RADIUS and 100+ closer than at the last tick (walking in), or a teleport of ours landing
-- within TP_RADIUS of it. One standing near it without fighting (game 085 t=3636: two Radiant heroes held at the
-- fountain while Dire took the T4) does not count; one fighting there is in GlyphAlliesFighting.
-- Returns the count and how many of them are teleports.
local function GlyphHelpComing(building, prevLoc)
	local count, tp, seen = 0, 0, {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() and not seen[ally:GetPlayerID()] then
			local dist = GetUnitToUnitDistance(ally, building)
			local prev = prevLoc[ally:GetPlayerID()]
			if
				dist <= GlyphRules.HELP_RADIUS
				and ally:GetActiveMode() ~= BOT_MODE_RETREAT
				and prev ~= nil
				and GetUnitToLocationDistance(building, prev) - dist >= 100
			then
				seen[ally:GetPlayerID()] = true
				count = count + 1
			end
		end
	end
	for _, teleport in ipairs(GetIncomingTeleports() or {}) do
		if
			teleport ~= nil
			and teleport.location ~= nil
			and IsTeamPlayer(teleport.playerid)
			and not seen[teleport.playerid]
			and GetUnitToLocationDistance(building, teleport.location) <= GlyphRules.TP_RADIUS
		then
			seen[teleport.playerid] = true
			count = count + 1
			tp = tp + 1
		end
	end
	return count, tp
end
-- towers: the fight's covering towers (GlyphRules.Overlap), nil for a save.
local function GlyphCast(why, building, name, enemies, allies, help, tp, rule, towers)
	bot:ActionImmediate_Glyph()
	GlyphRules.Spend(GlyphState.charges, DotaTime())
	GlyphState.pending = { building = building, name = name, why = why }
	GlyphState.lastAt[name] = DotaTime()
	if why == "fight-overlap" then
		GlyphState.lastOverlapAt = DotaTime()
	end
	print(
		string.format(
			"[SHy-GLYPH] t=%.0f %s glyph why=%s tower=%s towers=%s enemies=%d allies=%d hp=%.2f team=%d charges=%d help=%d tp=%d rule=%s alone=%s",
			DotaTime(),
			string.gsub(botName, "npc_dota_hero_", ""),
			why,
			name,
			towers ~= nil and tostring(towers) or "-",
			enemies,
			allies,
			building:GetHealth() / building:GetMaxHealth(),
			team,
			GlyphState.charges.charges,
			help,
			tp,
			rule or "none",
			(allies < 1 and help < 1) and "yes" or "no"
		)
	)
end
-- Save a dying building (#12). A repeat on the same building within 20s, or our last charge, needs one of our heroes
-- there or walking in (GlyphRules.ShouldSpendSave); a T1 tower never gets our last charge or a repeat; else keep the
-- charge and say so (at most every 10s per building). tier: the tower's tier, nil for the barracks and the Ancient.
-- true when the Glyph was cast.
local function GlyphTrySave(kind, building, name, radius, prevLoc, now, tier)
	local enemies = GlyphEnemiesNear(building, radius)
	local allies = GlyphAlliesFighting(building, enemies)
	local help, tp = GlyphHelpComing(building, prevLoc)
	local last = GlyphState.lastAt[name]
	local sinceSame = last ~= nil and now - last or nil
	-- #388: a T1 / T2 the defend forecast gave up (and does not contest) gets no save (glyph-skip why=given-up).
	local givenUp = kind == "tower" and tier ~= nil and tier <= 2
	if givenUp then
		givenUp = require(GetScriptDirectory() .. "/lib/systems/defend_forecast").GivenUpTower(building)
	end
	local ok, why, rule = GlyphRules.ShouldSpendSave({
		kind = kind,
		tier = tier,
		charges = GlyphState.charges.charges,
		sinceSame = sinceSame,
		allies = allies,
		coming = help,
		givenUp = givenUp,
	})
	if ok then
		GlyphCast("save", building, name, #enemies, allies, help, tp, rule)
		return true
	end
	if now - (GlyphState.lastHelpLog[name] or -100) >= 10 then
		GlyphState.lastHelpLog[name] = now
		print(
			string.format(
				"[SHy-GLYPH] t=%.0f %s glyph-skip why=%s rule=%s tower=%s tier=%s enemies=%d allies=%d help=%d tp=%d hp=%.2f team=%d charges=%d since=%s",
				now,
				string.gsub(botName, "npc_dota_hero_", ""),
				why,
				rule or "none",
				name,
				tier ~= nil and tostring(tier) or "-",
				#enemies,
				allies,
				help,
				tp,
				building:GetHealth() / building:GetMaxHealth(),
				team,
				GlyphState.charges.charges,
				sinceSame ~= nil and string.format("%.0f", sinceSame) or "-"
			)
		)
	end
	return false
end
local function UseGlyphIfNeeded()
	-- The team's first bot decides, also on a team with a human (maintainer, 2026-11-30: "allow bots to use glyph
	-- even with human team"; #303). Before, a human anywhere in the team meant no bot ever cast it. A Glyph the human
	-- casts shows in GetGlyphCooldown, and GlyphRules.Sync below takes that charge off our count.
	if DotaTime() < 60 or bot ~= Fu.GetFirstBotInTeam() then
		return
	end
	local now = DotaTime()
	if GlyphState.casterLogged == nil then
		GlyphState.casterLogged = true
		local humans = 0
		for i = 1, 5 do
			local member = GetTeamMember(i)
			if member ~= nil and not member:IsBot() then
				humans = humans + 1
			end
		end
		print(
			string.format(
				"[SHy-GLYPH] t=%.0f %s caster team=%d humans=%d",
				now,
				string.gsub(botName, "npc_dota_hero_", ""),
				team,
				humans
			)
		)
	end
	if GlyphState.charges == nil then
		GlyphState.charges = GlyphRules.NewCharges()
	end
	GlyphRules.Tick(GlyphState.charges, now)
	-- Correct our count from what the API says (#12, game 085: our count gave a charge back 96s early).
	local glyphCdNow = GetGlyphCooldown()
	local syncedFrom = GlyphRules.Sync(GlyphState.charges, now, glyphCdNow)
	if syncedFrom ~= nil then
		print(
			string.format(
				"[SHy-GLYPH] t=%.0f %s charge-sync charges=%d->%d cd=%.1f team=%d",
				now,
				string.gsub(botName, "npc_dota_hero_", ""),
				syncedFrom,
				GlyphState.charges.charges,
				glyphCdNow,
				team
			)
		)
	end
	-- Our heroes' locations now and at the last tick (2s ago): who is walking in to a building (GlyphHelpComing).
	local prevLoc = GlyphState.allyLoc
	local allyLoc = {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if Fu.IsValidHero(ally) and not ally:IsIllusion() then
			allyLoc[ally:GetPlayerID()] = ally:GetLocation()
		end
	end
	GlyphState.allyLoc = allyLoc
	-- One tick (2s) after a cast: did the building get the Glyph, and what does GetGlyphCooldown read with 2 charges?
	local pending = GlyphState.pending
	if pending ~= nil then
		GlyphState.pending = nil
		print(
			string.format(
				"[SHy-GLYPH] t=%.0f %s glyph-result cast=%s tower=%s fortified=%s cd=%.1f charges=%d",
				now,
				string.gsub(botName, "npc_dota_hero_", ""),
				pending.why,
				pending.name,
				tostring(
					pending.building ~= nil
						and not pending.building:IsNull()
						and pending.building:HasModifier("modifier_fountain_glyph")
				),
				GetGlyphCooldown(),
				GlyphState.charges.charges
			)
		)
	end
	-- HP samples for "its HP is falling" (taken every tick, also while the Glyph is on cooldown).
	local towerHp = {}
	for _, info in ipairs(GLYPH_TOWERS) do
		local tower = GetTower(team, info.id)
		if tower ~= nil and tower:GetHealth() > 0 then
			towerHp[info.id] = tower:GetHealth()
		end
	end
	local prevHp = GlyphState.towerHp
	GlyphState.towerHp = towerHp
	-- On cooldown: no cast, but the fight scan still runs so glyph-skip why=cooldown shows what the API reads.
	local glyphCd = glyphCdNow
	-- 1. Save a dying building (unchanged thresholds), first; a repeat or our last charge only with help (#12).
	for _, info in ipairs(GLYPH_TOWERS) do
		local tower = GetTower(team, info.id)
		if
			glyphCd <= 0
			and tower ~= nil
			and tower:GetHealth() > 0
			and tower:CanBeSeen()
			and GlyphRules.ShouldSave(
				"tower",
				tower:GetHealth() / tower:GetMaxHealth(),
				Usage.IsTargetedByEnemy(tower),
				tower:HasModifier("modifier_fountain_glyph")
			)
		then
			local radius = (tower:GetAttackRange() or GlyphRules.TOWER_RANGE) + GlyphRules.RANGE_MARGIN
			if GlyphTrySave("tower", tower, info.name, radius, prevLoc, now, info.tier) then
				return
			end
		end
	end
	local barracksList = {
		{ id = BARRACKS_TOP_MELEE, name = "rax_top" },
		{ id = BARRACKS_MID_MELEE, name = "rax_mid" },
		{ id = BARRACKS_BOT_MELEE, name = "rax_bot" },
	}
	for _, info in ipairs(barracksList) do
		local barracks = GetBarracks(team, info.id)
		if
			glyphCd <= 0
			and barracks ~= nil
			and barracks:GetHealth() > 0
			and GlyphRules.ShouldSave(
				"building",
				barracks:GetHealth() / barracks:GetMaxHealth(),
				Usage.IsTargetedByEnemy(barracks),
				barracks:HasModifier("modifier_fountain_glyph")
			)
		then
			if GlyphTrySave("barracks", barracks, info.name, 900, prevLoc, now) then
				return
			end
		end
	end
	local ancient = GetAncient(team)
	if
		glyphCd <= 0
		and ancient ~= nil
		and ancient:GetHealth() > 0
		and GlyphRules.ShouldSave(
			"building",
			ancient:GetHealth() / ancient:GetMaxHealth(),
			Usage.IsTargetedByEnemy(ancient),
			ancient:HasModifier("modifier_fountain_glyph")
		)
	then
		if GlyphTrySave("ancient", ancient, "ancient", 900, prevLoc, now) then
			return
		end
	end
	-- 2. Fight under one of our towers (T2 and higher: multishot).
	local aliveEnemies = Fu.GetNumOfAliveHeroes(true)
	local need = GlyphRules.EnemiesNeeded(aliveEnemies)
	if need == nil then
		return
	end
	-- Pass 1: the enemy heroes inside each T2+ tower's range (+ margin), and their player IDs for GlyphRules.Overlap.
	local fightTowers, fightIds = {}, {}
	for _, info in ipairs(GLYPH_TOWERS) do
		local tower = GetTower(team, info.id)
		if info.tier >= 2 and tower ~= nil and tower:GetHealth() > 0 and tower:CanBeSeen() then
			local enemies =
				GlyphEnemiesNear(tower, (tower:GetAttackRange() or GlyphRules.TOWER_RANGE) + GlyphRules.RANGE_MARGIN)
			local ids = {}
			for i, enemy in ipairs(enemies) do
				ids[i] = enemy:GetPlayerID()
			end
			fightTowers[#fightTowers + 1] = { info = info, tower = tower, enemies = enemies }
			fightIds[#fightIds + 1] = ids
		end
	end
	-- Pass 2: the fight Glyph per tower; two or more towers covering the same enemies fire it without the hit and
	-- reserve rules (GlyphRules.ShouldFight, why=fight-overlap).
	for index, entry in ipairs(fightTowers) do
		local info, tower, enemies = entry.info, entry.tower, entry.enemies
		if #enemies >= need then
			local allies = GlyphAlliesFighting(tower, enemies)
			local towers, overlapEnemies = GlyphRules.Overlap(fightIds, index, need)
			local ok, why = GlyphRules.ShouldFight({
				tier = info.tier,
				enemies = #enemies,
				aliveEnemies = aliveEnemies,
				allies = allies,
				hit = GlyphRules.HpFalling(prevHp[info.id], tower:GetHealth()) or GlyphTowerAttacked(tower),
				charges = GlyphState.charges.charges,
				fortified = tower:HasModifier("modifier_fountain_glyph"),
				towers = towers,
				overlapEnemies = overlapEnemies,
				sinceOverlap = GlyphState.lastOverlapAt ~= nil and now - GlyphState.lastOverlapAt or nil,
			})
			if ok and glyphCd <= 0 then
				local help, tp = GlyphHelpComing(tower, prevLoc)
				GlyphCast(why, tower, info.name, #enemies, allies, help, tp, nil, towers)
				return
			end
			-- A fight under the tower that did not get the Glyph: say why (at most every 10s).
			if ok then
				why = "cooldown"
			end
			if allies >= 1 and why ~= "fortified" and now - GlyphState.lastWaitLog >= 10 then
				GlyphState.lastWaitLog = now
				print(
					string.format(
						"[SHy-GLYPH] t=%.0f %s glyph-skip why=%s tower=%s towers=%d enemies=%d allies=%d hp=%.2f team=%d charges=%d cd=%.1f",
						now,
						string.gsub(botName, "npc_dota_hero_", ""),
						why,
						info.name,
						towers,
						#enemies,
						allies,
						tower:GetHealth() / tower:GetMaxHealth(),
						team,
						GlyphState.charges.charges,
						glyphCd
					)
				)
			end
		end
	end
end
-- [SHy-STUCK]: a live hero away from the fountain that has moved less than 300 in 8s while not
-- attacking, casting or channeling. Catches back-and-forth between two orders too, which the
-- idle nudge in global_overrides misses (the hero is never "idle"). At most every 10s per bot.
local STUCK_MODE_NAMES = nil
local function StuckModeName(mode)
	if STUCK_MODE_NAMES == nil then
		STUCK_MODE_NAMES = {}
		for name, id in pairs(_G) do
			if type(name) == "string" and type(id) == "number" and string.sub(name, 1, 9) == "BOT_MODE_" then
				STUCK_MODE_NAMES[id] = string.lower(string.sub(name, 10))
			end
		end
	end
	return STUCK_MODE_NAMES[mode] or tostring(mode)
end
-- [SHy-FLIP] a bot flipping between modes without getting anywhere: 6+ mode changes in 20s with
-- under 800 net movement. Game 019, 40:40-41:20: Gyrocopter by his mid T2 went roam 0.89, retreat
-- 0.29, roam 0.34, push 0.61 while walking back and forth (35 moved over a 2229 path). Lists
-- each mode with its desire at the switch. Once every 30s per bot at most.
function Usage.LogModeFlip()
	if not bot:IsAlive() then
		bot._modeHist = nil
		return
	end
	local now = DotaTime()
	local mode = bot:GetActiveMode()
	local hist = bot._modeHist or {}
	bot._modeHist = hist
	local last = hist[#hist]
	if last == nil or last.mode ~= mode then
		-- Why farm let go, when the switch is away from farm (game 039, 25:10: Rubick cycled farm 0.35 ->
		-- assemble 0.10 -> push 0.13-0.18 26 times in 20s and nothing said why farm kept dropping).
		local farmWhy = last ~= nil and last.mode == BOT_MODE_FARM and bot._farmExitReason or nil
		hist[#hist + 1] =
			{ t = now, mode = mode, des = bot:GetActiveModeDesire(), loc = bot:GetLocation(), farmWhy = farmWhy }
		-- Which team roam rule won, before and after its cap (#165): team roam latches bot._roam* while another
		-- mode runs. "(snipe,raw=1.50,cap=push)"; "(?)" when the latch is not the desire it won with.
		if mode == BOT_MODE_TEAM_ROAM then
			local okR, RoamStats = pcall(require, GetScriptDirectory() .. "/lib/systems/roam_stats")
			if okR then
				hist[#hist].roamNote =
					RoamStats.FlipNote(bot._roamWhy, bot._roamRaw, bot._roamDes, bot._roamCap, hist[#hist].des)
			end
		end
		-- What retreat still asked for when another mode took over (#165, games 306-318: attack 0.95 <> retreat
		-- 0.96 / 0.98 was the top flip pair, and 441 of the retreat-hold lines held at 0.91 / 0.93, under Valve's
		-- attack 0.95). "(retreat-left:d=0.93,hold=0.4)": retreat's final desire this think (mode_retreat_generic.lua
		-- bot._retreatFinalDesire) and how long its hold (duel_rules.lua RetreatHold) had run; hold=- with none.
		if last ~= nil and last.mode == BOT_MODE_RETREAT then
			local retreatFinal = bot._retreatFinalDesire
			local retreatHeld = bot._retreatHeldDesire
			hist[#hist].retreatNote = string.format(
				"(retreat-left:d=%s,hold=%s)",
				retreatFinal ~= nil
						and retreatFinal.d ~= nil
						and now - (retreatFinal.t or -999) <= 1
						and string.format("%.2f", retreatFinal.d)
					or "-",
				retreatHeld ~= nil
						and retreatHeld.startedAt ~= nil
						and string.format("%.1f", now - retreatHeld.startedAt)
					or "-"
			)
		end
	end
	while #hist > 0 and hist[1].t < now - 20 do
		table.remove(hist, 1)
	end
	if #hist < 7 or now < (bot._modeFlipLogAt or -999) then
		return
	end
	local moved = Fu.GetLocationToLocationDistance(hist[1].loc, bot:GetLocation())
	if moved >= 800 then
		return
	end
	bot._modeFlipLogAt = now + 30
	local parts = {}
	for _, entry in ipairs(hist) do
		parts[#parts + 1] = string.format("%s:%.2f@%.0f", StuckModeName(entry.mode), entry.des or 0, entry.t)
			.. (entry.farmWhy and ("(farm-left:" .. tostring(entry.farmWhy) .. ")") or "")
			.. (entry.roamNote or "")
			.. (entry.retreatNote or "")
	end
	local loc = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-FLIP] t=%.0f %s changes=%d moved=%d at=%.0f,%.0f hp=%.2f enemies=%d modes=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			#hist - 1,
			math.floor(moved),
			loc.x,
			loc.y,
			Fu.GetHP(bot),
			#(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}),
			table.concat(parts, ">")
		)
	)
end
function Usage.LogStuck()
	-- Laning holds position between last hits by design (239 of 855 lines in one game).
	if
		not bot:IsAlive()
		or bot:IsChanneling()
		or bot:IsCastingAbility()
		or bot:DistanceFromFountain() < 1200
		or bot:GetActiveMode() == BOT_MODE_LANING
	then
		bot._stuckTrail = nil
		return
	end
	local now = DotaTime()
	if now < (bot._stuckSampleAt or -999) then
		return
	end
	bot._stuckSampleAt = now + 1
	local trail = bot._stuckTrail or {}
	bot._stuckTrail = trail
	trail[#trail + 1] = { t = now, loc = bot:GetLocation() }
	while #trail > 0 and trail[1].t < now - 8.5 do
		table.remove(trail, 1)
	end
	if #trail < 8 or now < (bot._stuckLogAt or -999) then
		return
	end
	local attacking = bot:GetAttackTarget() ~= nil
	local moved = Fu.GetLocationToLocationDistance(trail[1].loc, bot:GetLocation())
	local path = 0
	for k = 2, #trail do
		path = path + Fu.GetLocationToLocationDistance(trail[k - 1].loc, trail[k].loc)
	end
	if moved < 300 and not attacking then
		bot._stuckLogAt = now + 10
		local loc = bot:GetLocation()
		-- Why the mode can't act (#141; game 062, 44:57-49:30: Medusa idle and Nyx Assassin "use ability" stood
		-- still through farm, team roam and defend). Fu.CanNotUseAction skips a mode's orders on any of these.
		-- casting/channel are always false here (the check above returns first); kept so the line is complete.
		local activeAbility = bot:GetCurrentActiveAbility()
		local activeName = activeAbility ~= nil and not activeAbility:IsNull() and activeAbility:GetName() or "-"
		-- The last ability or item ordered (global_overrides.lua cast wrappers): GetCurrentActiveAbility read nil in a
		-- use-ability stall (#203, game 101 t=1660 Dark Willow: action=6 using=true active=-).
		local lastCast = "-"
		local lastAbility = bot._lastCastAbility
		if lastAbility ~= nil and bot._lastCastAt ~= nil then
			local okName, lastName = pcall(function()
				return lastAbility:GetName()
			end)
			lastCast = string.format("%s@%.1f", okName and tostring(lastName) or "?", now - bot._lastCastAt)
		end
		pcall(
			print,
			string.format(
				"[SHy-STUCK] t=%.0f %s mode=%s/%.2f action=%s moved=%d path=%d at=%.0f,%.0f hp=%.2f enemies=%d"
					.. " queued=%d using=%s casting=%s channel=%s active=%s last=%s%s",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				StuckModeName(bot:GetActiveMode()),
				bot:GetActiveModeDesire(),
				tostring(bot:GetCurrentActionType()),
				math.floor(moved),
				math.floor(path),
				loc.x,
				loc.y,
				Fu.GetHP(bot),
				#(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}),
				bot:NumQueuedActions(),
				tostring(bot:IsUsingAbility()),
				tostring(bot:IsCastingAbility()),
				tostring(bot:IsChanneling()),
				activeName,
				lastCast,
				-- A camp stack (#229) runs inside the ward mode and stands still while it waits: say so.
				bot._stack ~= nil and (" stack=" .. tostring(bot._stack.phase)) or ""
			)
		)
	end
end
-- An enemy tower shooting at the bot: an attack order on an allied lane creep that stands inside the tower range makes
-- the tower switch to it. Maintainer, 2026-12-05 (PR #360): "tower deflect also works by issuing attack command to any
-- ally creep within that tower range, even if the creep is outside hero attack range". So any of our lane creeps in
-- the tower's reach except a siege creep is a candidate (LaneTowerRules.DeflectClickable, maintainer 2026-12-05 after
-- #360), at any HP and in any mode, and Usage.StopDeflectChase stops the walk to an out-of-range creep right after the
-- order. One order, then 2s before another; the mode's own next order carries on (move, chase). With only siege
-- creeps there, or none, the bot walks out of the tower's reach instead (Usage.BackOffTower).
-- Logs [SHy-AGGRO] tower-deflect, and 0.8s later one result line (Usage.WatchDeflectResult).
local function DeathCount()
	local ok, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	return ok and deaths or 0
end
-- One [SHy-AGGRO] tower-deflect result= line per attempt (#71): switched / still-on-me / left-range / died
-- (LaneTowerRules.DeflectResult). It runs with the watchers at the top of ItemUsageThink, before the early returns that
-- could skip it (the check used to sit inside DeflectTowerAggro, behind about nine of them), and is flushed before a
-- new attempt. A death since the attempt counts from GetHeroDeaths, so a check that runs late after a respawn still
-- says died. force: resolve now, even before the 0.8s.
function Usage.WatchDeflectResult(force)
	local tower = bot._deaggroTower
	local now = DotaTime()
	if tower == nil or bot._deaggroChecked or (not force and now - (bot._deaggroAt or -99) < 0.8) then
		return
	end
	bot._deaggroChecked = true
	local towerValid = Fu.IsValidBuilding(tower) and tower:IsAlive()
	local dist, reach = 0, 0
	local towerOnMe = false
	local newTarget = "none"
	if towerValid then
		local okRange, rawRange = pcall(function()
			return tower:GetAttackRange()
		end)
		reach = LaneTowerRules.Reach(okRange and rawRange or nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
		dist = GetUnitToUnitDistance(bot, tower)
		towerOnMe = tower:GetAttackTarget() == bot
		newTarget = Usage.DeflectTowerTargetKind(tower)
	end
	local died = not bot:IsAlive() or DeathCount() > (bot._deaggroDeaths or 0)
	local result = LaneTowerRules.DeflectResult(died, towerValid, dist, reach, towerOnMe)
	if result == "still-on-me" then
		bot._deaggroFailedAt = now
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect result=%s after=%.1f hp=%.2f dist=%d creepDist=%d atkRange=%d inRange=%d newTarget=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			result,
			now - (bot._deaggroAt or now),
			Fu.GetHP(bot),
			math.floor(dist),
			math.floor(bot._deaggroCreepDist or 0),
			math.floor(bot._deaggroAtkRange or 0),
			LaneTowerRules.DeflectInRange(bot._deaggroCreepDist, bot._deaggroAtkRange) and 1 or 0,
			newTarget
		)
	)
	-- Game 108 ~22:50 Viper: result=switched but he kept attacking the T3 rim (hp 0.43→0.30). Walk fully
	-- outside the tower zone once the ally wave is gone (0–1 creeps left in range); Usage.WalkAfterDeflect.
	-- Not in retreat mode: the retreat mode walks out on its own, and the walk-out's early return would block the escape
	-- items and spells (the deflect order itself still happens).
	-- A deflect ordered from a running walk-out (during=walk, Usage.DeflectDuringWalk) keeps that walk: the bot was
	-- already leaving, so a switch does not turn it into the post-switch creep wait (game 122).
	local walking = bot._deaggroDuring == "walk" and Usage.DeflectWalkRunning(now)
	if walking then
		return
	end
	if result == "switched" and towerValid and Usage.DeflectWalkRetreating() then
		Usage.EndDeflectWalk("retreat", "start", dist)
	elseif result == "switched" and towerValid then
		bot._deaggroWalk = {
			tower = tower,
			reach = reach,
			untilAt = now + 3,
			fromDist = dist,
			maxDist = dist,
			lastDist = dist,
			startedAt = now,
			waiting = true,
			-- Enemy heroes already in the fight at the deflect order; a new one near is backup (DeflectBackupCount).
			enemiesAtStart = bot._deaggroEnemies or {},
		}
		Usage.WalkAfterDeflect(true)
	end
end
-- What the tower shoots now, for the result line's newTarget= (LaneTowerRules.DeflectTargetKind): none, hero, melee,
-- ranged, siege, flag or other. A target we cannot see reads as other (its name is not asked).
function Usage.DeflectTowerTargetKind(tower)
	local okTarget, target = pcall(tower.GetAttackTarget, tower)
	if not okTarget or target == nil or target:IsNull() then
		return "none"
	end
	if not target:CanBeSeen() then
		return "other"
	end
	local okName, unitName = pcall(target.GetUnitName, target)
	local okHero, isHero = pcall(target.IsHero, target)
	return LaneTowerRules.DeflectTargetKind(okName and unitName or "", okHero and isHero == true)
end
-- Player IDs of the visible enemy heroes (no illusions) within the backup radius of the bot: a list and a set.
function Usage.DeflectEnemyIds()
	local ids, nearest = {}, nil
	for _, hero in pairs(Fu.GetNearbyHeroes(bot, LaneTowerRules.DEFLECT_BACKUP_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(hero) and not Fu.IsSuspiciousIllusion(hero) then
			local ok, id = pcall(hero.GetPlayerID, hero)
			if ok and id ~= nil then
				ids[#ids + 1] = id
				local heroDist = GetUnitToUnitDistance(bot, hero)
				if nearest == nil or heroDist < nearest then
					nearest = heroDist
				end
			end
		end
	end
	return ids, nearest
end
function Usage.DeflectEnemySet()
	local set = {}
	for _, id in ipairs((Usage.DeflectEnemyIds())) do
		set[id] = true
	end
	return set
end
-- Our lane creeps inside this tower's reach (its attack range + both radii), the deflect's candidates and the
-- walk-out's tank count alike. The search is from the bot (1600, the API's limit), never from the enemy tower.
function Usage.DeflectCreepsInTowerRange(tower)
	local okRange, rawRange = pcall(tower.GetAttackRange, tower)
	local towerRadius = tower:GetBoundingRadius()
	local creeps = {}
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) then
			local towerReach = LaneTowerRules.Reach(okRange and rawRange or nil, towerRadius, creep:GetBoundingRadius())
			if LaneTowerRules.DeflectCandidate(GetUnitToUnitDistance(tower, creep), towerReach) then
				creeps[#creeps + 1] = creep
			end
		end
	end
	return creeps
end
-- Right after a deflect order on a creep out of the bot's attack range: stop the walk to it (the order already moved
-- the tower's aggro, maintainer 2026-12-05), so a melee hero does not walk deeper under the tower. Once per order.
-- Game 111: GetAttackTarget never showed the creep during that walk (stopped=0 target=none|other every time), so the
-- cancel is by timer + creepDist vs atkRange (LaneTowerRules.DeflectStopChase), not by GetAttackTarget.
function Usage.StopDeflectChase()
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	local creep = bot._deaggroCreep
	if creep == nil then
		return false
	end
	local now = DotaTime()
	local elapsed = now - (bot._deaggroAt or now)
	if elapsed < LaneTowerRules.DEFLECT_STOP_AFTER then
		return false
	end
	bot._deaggroCreep = nil
	if not bot:IsAlive() or not Fu.IsValid(creep) then
		return false
	end
	local creepDist = GetUnitToUnitDistance(bot, creep)
	local attackRange = bot:GetAttackRange()
	local stop = LaneTowerRules.DeflectStopChase(elapsed, creepDist, attackRange)
	-- target= is diagnostic only (game 111: usually none|other while the walk is real); stopped= follows the timer
	-- and distance rule.
	local okTarget, target = pcall(bot.GetAttackTarget, bot)
	local targetName = "none"
	if okTarget and target == creep then
		targetName = "creep"
	elseif okTarget and target ~= nil then
		targetName = "other"
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect-stop stopped=%d target=%s after=%.2f creepDist=%d atkRange=%d hp=%.2f mode=%s%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			stop and 1 or 0,
			targetName,
			elapsed,
			math.floor(creepDist),
			math.floor(attackRange),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			Usage.DeflectWalkRunning(now) and " resume=walk" or ""
		)
	)
	if not stop then
		return false
	end
	-- A deflect ordered from a running walk-out (game 122): the walk-out's move goes out on this think instead of a
	-- stop (Usage.WalkAfterDeflect runs right after this). A walk-out whose 3 s ran out during the hold still stops.
	if Usage.DeflectWalkRunning(now) then
		return false
	end
	bot:Action_ClearActions(true)
	return true
end
-- A walk-out is moving the bot now (not the post-switch creep wait, and within its time).
-- The same rule holds every Lua mode Think meanwhile (OhaCastGuard, LaneTowerRules.DeflectWalkModeHold).
function Usage.DeflectWalkRunning(now)
	return LaneTowerRules.DeflectWalkActive(bot._deaggroWalk, now)
end
-- Retreat mode (or Fu.IsRetreating) for the deflect walk-out's yield, as #297's Glyph walk-out reads it.
function Usage.DeflectWalkRetreating()
	return Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT
end
-- [SHy-AGGRO] tower-deflect-walk-end why=retreat|low-hp|channel|kill|stalled|out|timeout phase=start|walk: the walk-out is not
-- started (start) or ends (walk), so the items, Last Stand and the hero's spells run on this think
-- (LaneTowerRules.DeflectWalkYield); kill: the bot kills its hero target first (Usage.DeflectKillSkip); stalled: three
-- stalled seconds; out / timeout: it got past the exit distance, or its time ran out. Once per walk-out: the hold is
-- gone after it.
function Usage.EndDeflectWalk(why, phase, dist)
	bot._deaggroWalk = nil
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect-walk-end why=%s phase=%s dist=%d hp=%.2f mode=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			phase,
			math.floor(dist or 0),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode())
		)
	)
end
-- After a successful tower-deflect switch: keep stepping past reach + margin + EXIT_STEP (#12 game 108).
-- Walk only when 0–1 ally creeps remain in tower range (maintainer, 2026-12-04); while 2+ still tank,
-- stay and hit. Game 109: fountain-offset path dipped into the tower — GlyphExitDir + dip hold.
-- force: issue the move on the first think that starts the hold (WatchDeflectResult).
function Usage.WalkAfterDeflect(force)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	local walk = bot._deaggroWalk
	if walk == nil then
		return false
	end
	local now = DotaTime()
	local tower = walk.tower
	if not bot:IsAlive() or not Fu.IsValidBuilding(tower) or not tower:IsAlive() then
		bot._deaggroWalk = nil
		return false
	end
	local dist = GetUnitToUnitDistance(bot, tower)
	-- In retreat mode or under 40% HP the hold ends here and returns false, so the items, Last Stand and the hero's
	-- spells run on this think (Force Staff, Blink, BKB, salve, escape spells); the retreat mode walks out.
	local yieldWhy = LaneTowerRules.DeflectWalkYield(Usage.DeflectWalkRetreating(), Fu.GetHP(bot), bot:IsChanneling())
	if yieldWhy ~= nil then
		Usage.EndDeflectWalk(yieldWhy, "walk", dist)
		return false
	end
	-- A sure kill on the bot's hero target ends a moving walk-out, and its mode hold with it (live game 2026-12-19,
	-- Bloodseeker on Warlock under the Dire top T2; Usage.DeflectKillSkip). The post-switch creep wait moves nothing.
	if not walk.waiting and Usage.DeflectKillSkip(tower, true) then
		Usage.EndDeflectWalk("kill", "walk", dist)
		return false
	end
	local reach = walk.reach or LaneTowerRules.Reach(nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
	-- Allied lane creeps still inside this tower's reach (same tank pool the deflect used).
	local creepList = Usage.DeflectCreepsInTowerRange(tower)
	local creeps = #creepList
	local waited = now - (walk.startedAt or now)
	-- Enemy heroes that came within DEFLECT_BACKUP_RADIUS since the switch: walk out whatever the creep count
	-- (maintainer, 2026-12-04: "especially when enemy backups are coming").
	local why, backup, heroDist = nil, 0, nil
	if walk.waiting then
		local ids
		ids, heroDist = Usage.DeflectEnemyIds()
		backup = LaneTowerRules.DeflectBackupCount(walk.enemiesAtStart, ids)
		why = LaneTowerRules.DeflectWalkWhy(creeps, waited, backup)
	end
	if walk.waiting and why == nil then
		-- Wave still tanks: do not walk, keep the pending hold, allow another deflect if aggro returns.
		walk.untilAt = math.max(walk.untilAt or now, now + 1.5)
		if force or now - (bot._deaggroWalkLogAt or -99) >= 1 then
			bot._deaggroWalkLogAt = now
			pcall(
				print,
				string.format(
					"[SHy-AGGRO] t=%.0f %s tower-deflect-walk skip why=creeps n=%d dist=%d reach=%d waited=%.1f hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					creeps,
					math.floor(dist),
					math.floor(reach),
					waited,
					Fu.GetHP(bot)
				)
			)
		end
		return false
	end
	if walk.waiting then
		walk.waiting = false
		walk.untilAt = now + 3
		walk.maxDist = dist
		walk.lastDist = dist
		walk.creepsAtStart = creeps
		walk.why = why
		if why == "backup" then
			-- One line on the switch to walking, outside the walk line's 1s throttle.
			pcall(
				print,
				string.format(
					"[SHy-AGGRO] t=%.0f %s tower-deflect-walk why=backup heroes=%d heroDist=%d dist=%d creeps=%d waited=%.1f hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					backup,
					math.floor(heroDist or 0),
					math.floor(dist),
					creeps,
					waited,
					Fu.GetHP(bot)
				)
			)
		end
	end
	-- The tower shoots the bot while it walks out: deflect onto one of our creeps in its reach and walk on (game 122).
	if Usage.DeflectDuringWalk(walk, tower, creepList, now) then
		return true
	end
	if walk.resume then
		-- The 0.15 s held for the deflect order is not a dip or a stall: measure from here.
		walk.resume = nil
		walk.lastDist = dist
		walk.progress = nil
	end
	local okOnMe, towerTarget = pcall(tower.GetAttackTarget, tower)
	local towerOnMe = okOnMe and towerTarget == bot
	local dipped = LaneTowerRules.GlyphHoldDipped(walk.lastDist or dist, dist)
	-- How far the bot came toward the tower since the last think: a dip is 25+ in one think (~750/s at 30 thinks/s),
	-- more than any walk, so a big step= is a leap, blink or knockback (game 122: Techies' Blast Off).
	local dipStep = (walk.lastDist or dist) - dist
	local underPeak = LaneTowerRules.GlyphHoldDipped(walk.maxDist, dist)
	walk.lastDist = dist
	walk.maxDist = math.max(walk.maxDist or 0, dist)
	if dipped then
		walk.dips = (walk.dips or 0) + 1
		-- A path that walks back in must not time out mid-dip while still in the zone.
		if LaneTowerRules.InZone(dist, reach) then
			walk.untilAt = math.max(walk.untilAt or now, now + 1.5)
		end
	end
	-- A walk that gains under 50 in a second re-paths (game 120 t=1477-1480: Sniper stood at 805 of 868 for 3 s while
	-- the tower hit him): a path straight away from the tower, then a move straight away with no path
	-- (LaneTowerRules.DeflectWalkMove). A stun, root or hex is not a stall: the window starts again after it.
	-- The fountain-line and lane goals (Usage.DeflectGoalPoint, below) count progress toward their point instead: a bot
	-- off to the side walks along the lane first, and its distance from the tower rises slowly there.
	local safe = LaneTowerRules.DeflectExitDistance(reach)
	-- Picked once per walk: a goal that flipped between kinds as the bot moves would reset the progress every flip.
	local laneGoal, laneGoalKind = walk.pathGoal, walk.pathGoalKind
	if laneGoal == nil then
		laneGoal, laneGoalKind = Usage.DeflectGoalPoint(tower, LaneTowerRules.DeflectGoalRadius(reach))
		walk.pathGoal, walk.pathGoalKind = laneGoal, laneGoalKind
	end
	local progressKind = laneGoalKind or "tower"
	if walk.progressKind ~= progressKind then
		walk.progress = nil
		walk.progressKind = progressKind
	end
	local progressValue = laneGoal ~= nil and -GetUnitToLocationDistance(bot, laneGoal) or dist
	local stalled = false
	if bot:IsStunned() or bot:IsRooted() or bot:IsHexed() then
		walk.progress = nil
	else
		walk.progress = walk.progress or {}
		stalled = LaneTowerRules.GlyphHoldStalled(walk.progress, progressValue, now)
	end
	if stalled then
		walk.stalls = (walk.stalls or 0) + 1
		bot._deaggroStall = { tower = tower, stalls = walk.stalls, at = now }
		-- The third stalled second ends the walk (game 206: 11 re-paths in a row under the top T2); no back-off on this
		-- tower for DEFLECT_STALL_REST, so the mode acts (Usage.BackOffTower).
		if LaneTowerRules.DeflectWalkGiveUp(walk.stalls) then
			bot._deaggroStallEnd = { tower = tower, at = now }
			Usage.EndDeflectWalk("stalled", "walk", dist)
			return false
		end
	end
	if not LaneTowerRules.DeflectWalkHold(dist, reach, now, walk.untilAt or now, walk.maxDist) then
		-- why=out: past the exit distance (exit= on the walk line); why=timeout: its time ran out first (game 206 verify
		-- item). A walk that ends on the think it started prints nothing (as before), so a re-arm each think cannot flood
		-- the log.
		if now > (walk.startedAt or now) then
			Usage.EndDeflectWalk(now > (walk.untilAt or now) and "timeout" or "out", "walk", dist)
		else
			bot._deaggroWalk = nil
		end
		return false
	end
	-- The ring goals lie one EXIT_STEP past the exit too (DeflectGoalRadius): a goal on the exit distance itself is
	-- reached without passing it, and the walk would end stalled there instead of why=out.
	local ringRadius = LaneTowerRules.DeflectGoalRadius(reach)
	local radius = math.max(dist, ringRadius)
	if dipped or underPeak then
		radius = math.max(dist + 300, ringRadius)
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	-- The spot on the enemy fountain -> tower line past the exit distance (goal=fountain-line, live game 2026-12-19), else
	-- the lane point toward our base (goal=lane), with a pathed move whatever the stalls, dips or the tower's target
	-- (maintainer, game 206: "away from enemy fountain-t2 line (along the lane path)"). The ring goals below only when
	-- neither applies (Usage.DeflectGoalPoint).
	if laneGoal ~= nil then
		walk.goalKind = laneGoalKind
		if stalled then
			Usage.LogDeflectRepath(walk, tower, dist, reach, "path", laneGoal)
		end
		Usage.LogDeflectWalk(walk, force, dipped, dipStep, dist, reach, safe, creeps, towerOnMe, "path", laneGoal)
		bot:Action_MoveToLocation(laneGoal)
		return true
	end
	-- Never aim at a fixed fountain-side point from the tower: that path crosses the tower when the bot
	-- stands on the far side (game 109). GlyphExitDir keeps the walk from coming closer.
	local fountain = Fu.GetTeamFountain()
	local dx, dy = LaneTowerRules.GlyphExitDir(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		fountain.x - towerLoc.x,
		fountain.y - towerLoc.y
	)
	local goal = Vector(towerLoc.x + dx * radius, towerLoc.y + dy * radius, botLoc.z)
	walk.goalKind = "bent"
	local move = LaneTowerRules.DeflectWalkMove(walk.stalls, walk.dips, towerOnMe)
	if (walk.stalls or 0) >= 1 or (towerOnMe and move ~= "path") then
		-- Straight away from the tower (no bend toward the fountain), always farther than the bot stands now; the
		-- bent goal only when that spot is not walkable.
		local awayRadius = math.max(dist + 300, ringRadius)
		local ax, ay = LaneTowerRules.GlyphExitDir(botLoc.x - towerLoc.x, botLoc.y - towerLoc.y, 0, 0)
		local away = Vector(towerLoc.x + ax * awayRadius, towerLoc.y + ay * awayRadius, botLoc.z)
		local okPass, passable = pcall(IsLocationPassable, away)
		if not okPass or passable ~= false then
			goal = away
			walk.goalKind = "away"
		else
			walk.goalKind = "bent"
		end
	end
	if stalled then
		Usage.LogDeflectRepath(walk, tower, dist, reach, move, goal)
	end
	Usage.LogDeflectWalk(walk, force, dipped, dipStep, dist, reach, safe, creeps, towerOnMe, move, goal)
	if move == "direct" then
		bot:Action_MoveDirectly(goal)
	else
		bot:Action_MoveToLocation(goal)
	end
	return true
end
-- The ability the bot is using now, for the walk lines (none when it uses none).
function Usage.DeflectActiveName()
	local okActive, active = pcall(bot.GetCurrentActiveAbility, bot)
	if not okActive or active == nil then
		return "none"
	end
	local okName, name = pcall(active.GetName, active)
	return okName and type(name) == "string" and name or "other"
end
-- [SHy-AGGRO] tower-deflect-walk dist= maxDist= reach= exit= dips= creeps= hp= onMe= [why=dip step= active=]
-- [why=creeps-timeout] [from=] [move= stalls=] goal=fountain-line|lane|bent|away goalAt=x,y: once a second (and on the
-- first think and every dip). goal=fountain-line is the spot on the enemy fountain -> tower line past the tower
-- (LaneTowerRules.DeflectFountainLineGoal), lane the lane point toward our base (Usage.DeflectLanePoint), bent the ring
-- spot bent toward our fountain, away the ring spot straight away from the tower.
function Usage.LogDeflectWalk(walk, force, dipped, dipStep, dist, reach, safe, creeps, towerOnMe, move, goal)
	local now = DotaTime()
	if force or dipped or now - (bot._deaggroWalkLogAt or -99) >= 1 then
		bot._deaggroWalkLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-AGGRO] t=%.0f %s tower-deflect-walk dist=%d maxDist=%d reach=%d exit=%d dips=%d creeps=%d hp=%.2f onMe=%d%s%s%s%s goal=%s goalAt=%d,%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				math.floor(dist),
				math.floor(walk.maxDist or 0),
				math.floor(reach),
				math.floor(safe),
				walk.dips or 0,
				creeps,
				Fu.GetHP(bot),
				towerOnMe and 1 or 0,
				-- A dip: the ability in use shows a leap or blink (game 122: Techies' Blast Off) apart from a walk.
				dipped and string.format(" why=dip step=%d active=%s", math.floor(dipStep), Usage.DeflectActiveName())
					or "",
				walk.why == "creeps-timeout" and " why=creeps-timeout" or "",
				-- A back-off with no deflect (Usage.BackOffTower): from=siege-only|no-creep.
				walk.from ~= nil and (" from=" .. walk.from) or "",
				-- After a stalled second (Usage.LogDeflectRepath): the move in use, and how many stalls.
				-- Or the straight-away move under fire (DeflectWalkMove towerOnMe).
				((walk.stalls or 0) >= 1 or move ~= "path")
						and string.format(" move=%s stalls=%d", move, walk.stalls or 0)
					or "",
				walk.goalKind or "bent",
				math.floor(goal.x),
				math.floor(goal.y)
			)
		)
	end
end
-- A deflect from a running walk-out (game 122 t=2016-2018, Techies: the no-creep walk-out ran 3 s with 2-4 of our
-- creeps in the tower's reach and no deflect, because the walk-out returns before Usage.DeflectTowerAggro). When the
-- tower shoots the bot and one of our non-siege lane creeps is in its reach, order the deflect (same 2 s repeat, 6 s
-- failed wait and Glyph skip as DeflectTowerAggro), hold DEFLECT_STOP_AFTER for the order to go out, then the walk-out
-- goes on (Usage.StopDeflectChase lets it resume). Logged as tower-deflect ... during=walk. True: the walk-out holds
-- this think (the order went out now, or it is DEFLECT_STOP_AFTER old or less).
function Usage.DeflectDuringWalk(walk, tower, creepList, now)
	if bot._deaggroDuring == "walk" and bot._deaggroCreep ~= nil then
		if now - (bot._deaggroAt or -99) < LaneTowerRules.DEFLECT_STOP_AFTER then
			walk.resume = true
			return true
		end
	end
	local okTarget, target = pcall(tower.GetAttackTarget, tower)
	if not okTarget or target ~= bot or tower:HasModifier("modifier_fountain_glyph") then
		return false
	end
	local gate = LaneTowerRules.DeflectGate(
		now,
		bot._deaggroAt,
		bot._deaggroFailedAt,
		bot._towerExitUntil ~= nil and now < bot._towerExitUntil
	)
	if gate ~= nil then
		return false
	end
	if Usage.OrderDeflect(tower, creepList, "walk") then
		walk.resume = true
		return true
	end
	return false
end
-- Order the deflect on the best of our lane creeps in the tower's reach (creeps: Usage.DeflectCreepsInTowerRange),
-- except a siege creep (never clicked); lower HP, then nearer (LaneTowerRules.BetterDeflectCreep). during: "walk" when
-- a walk-out is running (logged as during=walk), else nil. Returns true when the order went out, and the number of
-- siege creeps seen.
function Usage.OrderDeflect(tower, creeps, during)
	local now = DotaTime()
	local best, bestKind, bestHp, bestDist = nil, nil, nil, nil
	local siegeCount = 0
	for _, creep in ipairs(creeps) do
		local kind = LaneTowerRules.DeflectCreepKind(creep:GetUnitName())
		if kind == "siege" then
			siegeCount = siegeCount + 1
		end
		local hp = Fu.GetHP(creep)
		local dist = GetUnitToUnitDistance(bot, creep)
		if LaneTowerRules.BetterDeflectCreep(kind, hp, dist, bestKind, bestHp, bestDist) then
			best, bestKind, bestHp, bestDist = creep, kind, hp, dist
		end
	end
	if best == nil then
		return false, siegeCount
	end
	-- The previous attempt's result first, if nothing printed it yet.
	Usage.WatchDeflectResult(true)
	local attackRange = bot:GetAttackRange()
	bot._deaggroAt = now
	bot._deaggroTower = tower
	bot._deaggroChecked = false
	bot._deaggroDeaths = DeathCount()
	bot._deaggroCreep = best
	bot._deaggroCreepDist = bestDist
	bot._deaggroAtkRange = attackRange
	bot._deaggroEnemies = Usage.DeflectEnemySet()
	bot._deaggroDuring = during
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect creepHp=%.2f dist=%d creepDist=%d atkRange=%d inRange=%d kind=%s hp=%.2f mode=%s oldGate=%s%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			bestHp or Fu.GetHP(best),
			math.floor(bestDist),
			math.floor(bestDist),
			math.floor(attackRange),
			LaneTowerRules.DeflectInRange(bestDist, attackRange) and 1 or 0,
			bestKind or "melee",
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			LaneTowerRules.DeflectOldGate(Fu.GetHP(bot), bot:GetActiveMode() == BOT_MODE_RETREAT),
			during ~= nil and (" during=" .. during) or ""
		)
	)
	bot:Action_AttackUnit(best, true)
	return true, siegeCount
end
-- [SHy-AGGRO] tower-deflect-walk-repath why=stalled n= move=path|away|direct goal=fountain-line|lane|away|bent goalAt=x,y
-- dist= goalDist=
-- reach= target= active= hp= mode= from= action=: once per stalled second of a deflect walk-out (not counted while stunned, rooted or hexed). target= (the bot's attack
-- target) and active= (the ability it is using) show whether another order kept the bot in place; the walk lines after
-- it show whether dist rises.
function Usage.LogDeflectRepath(walk, tower, dist, reach, move, goal)
	local function shortName(unit)
		local okNull, isNull = pcall(function()
			return unit:IsNull()
		end)
		if unit == nil or not okNull or isNull then
			return "none"
		end
		local okName, name = pcall(unit.GetUnitName, unit)
		return okName and type(name) == "string" and (string.gsub(name, "npc_dota_", "")) or "other"
	end
	local towerLoc = tower:GetLocation()
	local okTarget, target = pcall(bot.GetAttackTarget, bot)
	local okActive, active = pcall(bot.GetCurrentActiveAbility, bot)
	local okAction, action = pcall(bot.GetCurrentActionType, bot)
	local activeName = "none"
	if okActive and active ~= nil then
		local okName, name = pcall(active.GetName, active)
		activeName = okName and type(name) == "string" and name or "other"
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect-walk-repath why=stalled n=%d move=%s goal=%s goalAt=%d,%d dist=%d goalDist=%d reach=%d target=%s active=%s hp=%.2f mode=%s from=%s action=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			walk.stalls or 0,
			move,
			walk.goalKind or "bent",
			math.floor(goal.x),
			math.floor(goal.y),
			math.floor(dist),
			math.floor(math.sqrt((goal.x - towerLoc.x) ^ 2 + (goal.y - towerLoc.y) ^ 2)),
			math.floor(reach),
			okTarget and shortName(target) or "none",
			activeName,
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			walk.from or "switch",
			-- The order the bot runs now (BOT_ACTION_TYPE_*): a move that is not the walk's shows another think's order.
			tostring(okAction and action or "?")
		)
	)
end
-- One tower attack stream per second, after armour, minus regen. Glyph multishot (tooltip
-- DOTA_Tooltip_ability_fountain_glyph, cited in glyph_rules.lua) adds 5 targets; it does not add extra hits on the
-- same unit. Whether a multishot shot equals the primary hit is unverified, so this counts one full stream: the bot
-- is treated as taking the shot, and leaves unless the target dies even sooner. nil when the attack cannot be read.
-- One table, not six top-level locals: this file's main chunk is near Lua's limit of 200 locals (game 093:
-- "main function has more than 200 local variables", every bot lost its ability script).
local GlyphLeave = {}
function GlyphLeave.TowerDamagePerSecond(tower)
	local okDamage, attackDamage = pcall(function()
		return tower:GetAttackDamage()
	end)
	-- GetAttackSpeed is a multiplier, not hits per second (docs/BOT_API_RUNTIME.md, Attack timing): the tower hits
	-- once every GetSecondsPerAttack seconds (LaneTowerRules.AttackDamagePerSecond).
	local okInterval, interval = pcall(function()
		return tower:GetSecondsPerAttack()
	end)
	local raw = okDamage
		and okInterval
		and LaneTowerRules.AttackDamagePerSecond(attackDamage, interval, LaneTowerRules.TOWER_ATTACK_INTERVAL_MIN)
	if type(raw) ~= "number" then
		return nil
	end
	local incoming = raw
	local okIncoming, reduced = pcall(function()
		return bot:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
	end)
	if okIncoming and type(reduced) == "number" and reduced > 0 then
		incoming = reduced
	end
	local regen = 0
	local okRegen, recovered = pcall(function()
		return bot:GetHealthRegen()
	end)
	if okRegen and type(recovered) == "number" and recovered > 0 then
		regen = recovered
	end
	return incoming - regen
end
-- The bot's damage per second on the target. A hero: GetEstimatedDamageToTarget(true, ...) over the kill window (its
-- contents are not documented, same note as rubick.lua; true = only what is ready now), since the bot may cast on a
-- hero. Any other unit: the right-click only, after its armour, one hit per GetSecondsPerAttack (cursor review: the
-- estimate counted spells and items the bot does not cast on a creep, so "dead within 2 s" kept it under the Glyph).
function GlyphLeave.DamagePerSecond(attacker, victim)
	if victim:IsHero() then
		local ok, dealt = pcall(function()
			return attacker:GetEstimatedDamageToTarget(true, victim, LaneTowerRules.GLYPH_KILL_WINDOW, DAMAGE_TYPE_ALL)
		end)
		if not ok or type(dealt) ~= "number" or dealt <= 0 then
			return 0
		end
		return dealt / LaneTowerRules.GLYPH_KILL_WINDOW
	end
	local okHit, hit = pcall(function()
		return victim:GetActualIncomingDamage(attacker:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	end)
	local okInterval, interval = pcall(function()
		return attacker:GetSecondsPerAttack()
	end)
	local perSecond = okHit
		and okInterval
		and LaneTowerRules.AttackDamagePerSecond(hit, interval, LaneTowerRules.HERO_ATTACK_INTERVAL_MIN)
	return type(perSecond) == "number" and perSecond or 0
end
function GlyphLeave.UnitHealth(unit)
	local ok, health = pcall(function()
		return unit:GetHealth()
	end)
	if not ok or type(health) ~= "number" then
		return nil
	end
	return health
end
-- The rule is LaneTowerRules.GlyphFinish: no Glyph on the target, no enemy hero within 1200 other than the target,
-- the target dead within the 2 s window and before the bot.
function GlyphLeave.TargetDiesFirst(tower, target)
	if target:HasModifier("modifier_fountain_glyph") then
		return false
	end
	local otherHeroes = LaneTowerRules.OtherHeroes(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE), target)
	if otherHeroes > 0 then
		return false
	end
	local targetSeconds =
		LaneTowerRules.SecondsUntilDead(GlyphLeave.UnitHealth(target), GlyphLeave.DamagePerSecond(bot, target))
	local botSeconds =
		LaneTowerRules.SecondsUntilDead(GlyphLeave.UnitHealth(bot), GlyphLeave.TowerDamagePerSecond(tower))
	return LaneTowerRules.GlyphFinish(false, otherHeroes, targetSeconds, botSeconds)
end
-- What the bot attacks under the Glyph, for the glyph-leave line: hero, creep (any other unit) or none.
function GlyphLeave.TargetKind(target)
	if target == nil then
		return "none"
	end
	local ok, isHero = pcall(function()
		return target:IsHero()
	end)
	return ok and isHero and "hero" or "creep"
end
-- A cast point or an ability in use: a move order now would cancel it (cursor review: the leave checked only
-- IsChanneling, so its move every think cancelled a cast already running).
function GlyphLeave.Casting()
	local ok, busy = pcall(function()
		return bot:IsCastingAbility() or bot:IsUsingAbility()
	end)
	return ok and busy == true
end
-- After a walk-out move: "escape" in retreat mode or under 40% HP (LaneTowerRules.GlyphLeaveEscape: the items, Last
-- Stand and the hero's spells run after the move), else true (the move stands alone). Also true while the bot is back
-- under the hold's peak (underPeak): a spell or item order after the move walked it toward the tower, so the move
-- stands alone until dist recovers. Escape also needs dist past the reach (game 111 t=2696: escape inside the reach
-- ended with maxDist still under it).
function GlyphLeave.Moved(dist, reach, underPeak)
	if underPeak then
		return true
	end
	local retreating = Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT
	if not LaneTowerRules.GlyphLeaveEscape(retreating, Fu.GetHP(bot), dist, reach) then
		return true
	end
	GlyphLeave.LogYield("escape", dist, reach)
	return "escape"
end
-- [SHy-AGGRO] glyph-leave-yield why=cast (no move: a cast is running) | escape (the move, then items and spells) |
-- retreat (a dipped walk-out at its goal hands a retreating bot back to its mode) dist= reach= hp= mode=. Once per
-- 3 s per bot, or when why changes. Own fields: GlyphLeave.Log's would print on every hold/yield change.
function GlyphLeave.LogYield(why, dist, reach)
	local now = DotaTime()
	if why == bot._glyphLeaveYieldWhy and now - (bot._glyphLeaveYieldLogAt or -99) < 3 then
		return
	end
	bot._glyphLeaveYieldWhy = why
	bot._glyphLeaveYieldLogAt = now
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave-yield why=%s dist=%d reach=%d hp=%.2f mode=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			math.floor(dist or 0),
			math.floor(reach or 0),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode())
		)
	)
end
-- The point on the tower's lane toward our base, at least `radius` from the tower (#12 game 106): the lane whose path
-- passes within 1200 of the tower, stepped along it toward the end nearer our fountain. nil when no lane passes near
-- (the base towers) or the lane ends first. from (optional, default the tower): the lane and the start point are
-- read from there instead (the bot's own spot on the lane, GlyphLeave.LaneFallback).
function GlyphLeave.LanePoint(tower, radius, from)
	local towerLoc = tower:GetLocation()
	local origin = from or towerLoc
	local lane, laneDist = nil, 1200
	for _, candidate in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local along = GetAmountAlongLane(candidate, origin)
		if along ~= nil and along.distance < laneDist then
			lane, laneDist = candidate, along.distance
		end
	end
	if lane == nil then
		return nil
	end
	local amount = GetAmountAlongLane(lane, origin).amount
	local fountain = Fu.GetTeamFountain()
	local function Dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	-- Our end of the lane: the side whose nearby point is nearer our fountain.
	local lower = GetLocationAlongLane(lane, math.max(0, amount - 0.05))
	local upper = GetLocationAlongLane(lane, math.min(1, amount + 0.05))
	local sign = Dist(lower, fountain) <= Dist(upper, fountain) and -1 or 1
	for step = 0.025, 0.5, 0.025 do
		local at = amount + sign * step
		if at < 0 or at > 1 then
			return nil
		end
		local point = GetLocationAlongLane(lane, at)
		if Dist(point, towerLoc) >= radius then
			return point
		end
	end
	return nil
end
-- The kind of the last goal StandOff / AwayPoint chose (lane | fountain | away), for the hold's lines.
GlyphLeave.goalKind = nil
-- A spot at least reach + margin + step from the tower, never closer than the bot already is
-- (LaneTowerRules.GlyphHomeGoal): the lane point toward our base when the straight walk there never comes closer to
-- the tower (game 106: the fountain direction led into the enemy jungle); otherwise away from the tower bent toward our
-- fountain (a bot beyond the tower is not sent back across it, game 100 t=700-706). Straight away from the tower when
-- that spot is not walkable. Before that bend: a clear walk away from the enemy fountain or down the lane
-- (GlyphLeave.LaneFallback, clear walks only), and the goal kept never ends nearer the enemy fountain
-- (GlyphLeave.FountainGuard; maintainer 2026-12-12).
function GlyphLeave.StandOff(tower, reach, dist)
	GlyphLeave.ResetPick()
	GlyphLeave.startEsc = nil
	local laneGoal = GlyphLeave.LaneFirst(tower, reach, dist)
	if laneGoal ~= nil then
		return laneGoal
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local radius = math.max(dist, reach + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP)
	local lanePoint = GlyphLeave.LanePoint(tower, radius)
	local fountain = Fu.GetTeamFountain()
	local gx, gy, kind = LaneTowerRules.GlyphHomeGoal(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		lanePoint ~= nil and lanePoint.x - towerLoc.x or nil,
		lanePoint ~= nil and lanePoint.y - towerLoc.y or nil,
		fountain.x - towerLoc.x,
		fountain.y - towerLoc.y,
		radius
	)
	if kind ~= "lane" then
		local clearGoal = GlyphLeave.LaneFallback(tower, reach, radius, true)
		if clearGoal ~= nil then
			return clearGoal
		end
	end
	local goal = Vector(towerLoc.x + gx, towerLoc.y + gy, botLoc.z)
	if not IsLocationPassable(goal) then
		local ax, ay = LaneTowerRules.GlyphExitDir(botLoc.x - towerLoc.x, botLoc.y - towerLoc.y, 0, 0)
		goal = Vector(towerLoc.x + ax * radius, towerLoc.y + ay * radius, botLoc.z)
		kind = "away"
	end
	GlyphLeave.goalKind = kind
	return GlyphLeave.FountainGuard(tower, goal, radius, reach)
end
-- The goal of a stalled walk-out (LaneTowerRules.GlyphHoldMove "away" and "direct"), 300 past where the bot stands
-- and at least past the reach: the lane point toward our base when the straight walk there never comes closer to the
-- tower (game 106 t=993: straight away led into the enemy jungle), otherwise straight away from the tower (no bend).
function GlyphLeave.AwayPoint(tower, reach, dist)
	local laneGoal = GlyphLeave.LaneFirst(tower, reach, dist)
	if laneGoal ~= nil then
		return laneGoal
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local radius = math.max(dist + 300, reach + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP)
	local lanePoint = GlyphLeave.LanePoint(tower, radius)
	if lanePoint ~= nil then
		local gx, gy, kind = LaneTowerRules.GlyphHomeGoal(
			botLoc.x - towerLoc.x,
			botLoc.y - towerLoc.y,
			lanePoint.x - towerLoc.x,
			lanePoint.y - towerLoc.y,
			0,
			0,
			radius
		)
		if kind == "lane" then
			GlyphLeave.goalKind = kind
			return GlyphLeave.FountainGuard(tower, Vector(towerLoc.x + gx, towerLoc.y + gy, botLoc.z), radius, reach)
		end
	end
	-- First a clear walk away from the enemy fountain or down the lane (maintainer 2026-12-12: away from the tower may
	-- lead sideways, away from the enemy fountain follows the lane).
	local clearGoal = GlyphLeave.LaneFallback(tower, reach, radius, true)
	if clearGoal ~= nil then
		return clearGoal
	end
	local ax, ay = LaneTowerRules.GlyphExitDir(botLoc.x - towerLoc.x, botLoc.y - towerLoc.y, 0, 0)
	GlyphLeave.goalKind = "away"
	local clear = GlyphLeave.ClearGoal(tower, reach, dist, radius, ax, ay)
	if clear ~= nil then
		return clear
	end
	-- Nothing clear straight out: along the lane (test game on 63eb5ea 39:45, Viper into the Dire jungle trees).
	local laneGoal = GlyphLeave.LaneFallback(tower, reach, radius)
	if laneGoal ~= nil then
		return laneGoal
	end
	return GlyphLeave.FountainGuard(
		tower,
		Vector(towerLoc.x + ax * radius, towerLoc.y + ay * radius, botLoc.z),
		radius,
		reach
	)
end
-- The straight walk from `from` to `to` is clear: every `sample` units (default GlyphLeave.WALK_SAMPLE) passable and,
-- when `level` is given, on that height level (the bot's GetHeightLevel). A goal behind a cliff edge or a building is
-- reached by a way round, which at a base tower runs past the tower (game 120 t=2417-2418: the Dire mid T3's ramp).
GlyphLeave.WALK_SAMPLE = 100
function GlyphLeave.ClearWalk(from, to, level, sample)
	local dx, dy = to.x - from.x, to.y - from.y
	local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy) / (sample or GlyphLeave.WALK_SAMPLE)))
	for i = 1, steps do
		local point = Vector(from.x + dx * i / steps, from.y + dy * i / steps, from.z)
		if not IsLocationPassable(point) or (level ~= nil and GetHeightLevel(point) ~= level) then
			return false
		end
	end
	return true
end
-- What the last goal pick adds for the hold (GlyphLeave.NoteGoal): goalPathed (move with a path), goalMinDist (the lane
-- walk's closest point to the tower) and goalExit (units walked until out of the reach), set by LaneFallback only.
GlyphLeave.goalPathed = false
GlyphLeave.goalMinDist = nil
GlyphLeave.goalExit = nil
function GlyphLeave.ResetPick()
	GlyphLeave.goalForward = false
	GlyphLeave.goalPick = nil
	GlyphLeave.goalPathed = false
	GlyphLeave.goalMinDist = nil
	GlyphLeave.goalExit = nil
end
-- The enemy fountain's offset from the tower (Fu.GetEnemyFountain), for LaneTowerRules.GlyphFountainOk.
function GlyphLeave.EnemyFountainOffset(towerLoc)
	local enemy = Fu.GetEnemyFountain()
	return enemy.x - towerLoc.x, enemy.y - towerLoc.y
end
-- The running walk-out's pathed walk led back toward the tower (LaneTowerRules.GlyphPathFell, #297 item 30): for the
-- rest of that hold no goal is walked by the engine's path (GlyphLeave.LaneFallback, FountainGuard and the stalled
-- lane walk's switch in GlyphLeave.Repath leave it out).
function GlyphLeave.PathBanned()
	local hold = bot._glyphLeaveHold
	return hold ~= nil and hold.noPath == true
end
-- The goal of a hold whose pathed walk fell back (GlyphLeave.PathBanned): the first ring goal straight away from the
-- tower (LaneTowerRules.GlyphRingGoals: farther out than the bot, a straight walk that never comes closer to the tower)
-- that is not nearer the enemy fountain (GlyphFountainOk) and whose straight walk is passable (no height level: the
-- level check already failed in GlyphLeave.ClearGoal); else the first such goal at all, moved directly anyway (a
-- blocked straight walk stands still, it does not walk back in). Sets goalPick "unpathed-<kind>". nil: every ring goal
-- ends nearer the enemy fountain (the caller holds the spot, as before). Asked only in such a hold, from ExitDirect:
-- at the drop, at a repath (at most once per second) and on each think a latched hold falls again
-- (GlyphHoldRefreshDirect re-aims it): up to 5 goals with a passable check every 50 along the walk.
function GlyphLeave.UnpathedGoal(tower, radius)
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	local goals = LaneTowerRules.GlyphRingGoals(ax, ay, ax, ay, radius, nil)
	local fallback, fallbackKind = nil, nil
	for i = 1, #goals do
		local offset = goals[i]
		if LaneTowerRules.GlyphFountainOk(ax, ay, offset.x, offset.y, ex, ey) then
			local goal = Vector(towerLoc.x + offset.x, towerLoc.y + offset.y, botLoc.z)
			if GlyphLeave.ClearWalk(botLoc, goal, nil, GlyphLeave.LANE_SAMPLE) then
				fallback, fallbackKind = goal, offset.kind
				break
			end
			if fallback == nil then
				fallback, fallbackKind = goal, offset.kind .. "-blocked"
			end
		end
	end
	if fallback == nil then
		return nil
	end
	GlyphLeave.goalPick = "unpathed-" .. fallbackKind
	GlyphLeave.goalKind = "away"
	GlyphLeave.goalPathed = false
	GlyphLeave.goalMinDist = nil
	GlyphLeave.goalExit = nil
	return fallback
end
-- The escape pick of a walk-out inside the reach (#297 Q52, LaneTowerRules.GlyphEscapeCandidates): never a hold
-- there, and a walk that stalled is not taken again from the same spot. Its state lives on the hold (hold.esc); the
-- start pick, before the hold exists, keeps it in GlyphLeave.startEsc until the hold takes it over.
--   tried  { x =, y =, dx =, dy = }: where the bot stood (offset from the tower) when a walk stalled, and its heading
--   n      escape picks so far; last: the last pick's kind; trees: the trees read at the last pick (GlyphLeave.EscapeTrees)
GlyphLeave.startEsc = nil
function GlyphLeave.EscapeState(hold)
	if hold ~= nil then
		hold.esc = hold.esc or { tried = {}, n = 0 }
		return hold.esc
	end
	GlyphLeave.startEsc = GlyphLeave.startEsc or { tried = {}, n = 0 }
	return GlyphLeave.startEsc
end
-- The trees within `radius` of the bot as world points, for LaneTowerRules.GlyphTreeOnWalk: one bot:GetNearbyTrees and
-- a GetTreeLocation per tree, only on an escape pick (start, stall, dip, path-fell, arrival: at most about once per
-- second per walk-out, under a Glyph of 5-7 s), and reused for a second while the bot stays within 150 of where they
-- were read. nil when the API gives nothing.
function GlyphLeave.EscapeTrees(esc, radius)
	local now = DotaTime()
	local here = bot:GetLocation()
	local from = esc.treesFrom
	if
		esc.trees ~= nil
		and now - (esc.treesAt or -99) < 1
		and from ~= nil
		and (here.x - from.x) ^ 2 + (here.y - from.y) ^ 2 < 150 * 150
		and radius <= (esc.treesRadius or 0)
	then
		return esc.trees
	end
	local list = {}
	local okTrees, ids = pcall(function()
		return bot:GetNearbyTrees(math.min(1600, radius))
	end)
	if okTrees and type(ids) == "table" then
		for _, id in ipairs(ids) do
			local okLoc, loc = pcall(GetTreeLocation, id)
			if okLoc and loc ~= nil then
				list[#list + 1] = { x = loc.x, y = loc.y }
			end
		end
	end
	esc.trees, esc.treesAt, esc.treesFrom, esc.treesRadius = list, now, here, radius
	return list
end
-- The bot's lane way out of a tower's reach (#297 Q52, maintainer 2026-12-29: "go forward or back, never aside of the
-- lane"; LaneTowerRules.GlyphLaneWay). The lane nearest the bot (within 1200), the bot's amount on it, the amount step
-- that leads out (dir) and the way ("back": the bot is on our side of the tower; "forward": past it). nil when no lane
-- passes near the bot.
function GlyphLeave.LaneWay(tower)
	local botLoc = bot:GetLocation()
	local lane, laneDist = nil, 1200
	for _, candidate in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local along = GetAmountAlongLane(candidate, botLoc)
		if along ~= nil and along.distance < laneDist then
			lane, laneDist = candidate, along.distance
		end
	end
	if lane == nil then
		return nil
	end
	local amount = GetAmountAlongLane(lane, botLoc).amount
	local towerAlong = GetAmountAlongLane(lane, tower:GetLocation())
	local fountain = Fu.GetTeamFountain()
	local function Dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	-- Our end of the lane: the side whose nearby point is nearer our fountain (as GlyphLeave.LanePoint).
	local lower = GetLocationAlongLane(lane, math.max(0, amount - 0.05))
	local upper = GetLocationAlongLane(lane, math.min(1, amount + 0.05))
	local ourSign = Dist(lower, fountain) <= Dist(upper, fountain) and -1 or 1
	local dir, way = LaneTowerRules.GlyphLaneWay(amount, towerAlong ~= nil and towerAlong.amount or nil, ourSign)
	if dir == nil then
		return nil
	end
	return lane, amount, dir, way
end
-- The lane points of the escape pick (#297 Q52), as offsets from the tower, best first: on the way out
-- (GlyphLeave.LaneWay) the first point at least `radius` from the tower ("<way>-out"), one 300 farther ("<way>-far"),
-- and the steps 300 and 200 along the lane from the bot's spot on it ("<way>-step300", "<way>-step200"; never nearer
-- the tower than the bot, LaneTowerRules.GlyphStepOk, item 30); then the same on
-- the other way. A forward walk from past the tower inside the reach carries forward = true (allowed toward the enemy
-- fountain). Steps
-- of 0.005 along the lane (about 80 on the map), at most 0.2 each way: up to 80 GetLocationAlongLane calls per pick.
-- nil when no lane passes near the bot. Also returns the way.
function GlyphLeave.LaneWalk(tower, radius, inside)
	local lane, amount, dir, way = GlyphLeave.LaneWay(tower)
	if lane == nil then
		return nil
	end
	local towerLoc = tower:GetLocation()
	local base = GetLocationAlongLane(lane, amount)
	local function Dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	local botLoc = bot:GetLocation()
	local botDist = Dist(botLoc, towerLoc)
	local bx, by = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local points = {}
	local function Add(point, kind, forward)
		if point ~= nil then
			points[#points + 1] = { x = point.x - towerLoc.x, y = point.y - towerLoc.y, kind = kind, forward = forward }
		end
	end
	local function Walk(stepDir, name, forward)
		local out, far, step200, step300 = nil, nil, nil, nil
		for step = 0.005, 0.2, 0.005 do
			local at = amount + stepDir * step
			if at < 0 or at > 1 then
				break
			end
			local point = GetLocationAlongLane(lane, at)
			local along, fromTower = Dist(point, base), Dist(point, towerLoc)
			if (step200 == nil or step300 == nil) and along >= 200 and fromTower >= botDist then
				-- The straight walk's closest point to the tower (item 30: a step whose walk dips is no step).
				local _, minDist = LaneTowerRules.GlyphWalkExit(bx, by, point.x - towerLoc.x, point.y - towerLoc.y, nil)
				step200 = step200
					or (LaneTowerRules.GlyphStepOk(along, 200, fromTower, minDist, botDist) and point or nil)
				step300 = step300
					or (LaneTowerRules.GlyphStepOk(along, 300, fromTower, minDist, botDist) and point or nil)
			end
			out = out or (fromTower >= radius and point or nil)
			if out ~= nil and fromTower >= radius + 300 then
				far = point
			end
			if far ~= nil and step300 ~= nil then
				break
			end
		end
		Add(out, name .. "-out", forward)
		Add(far, name .. "-far", forward)
		Add(step300, name .. "-step300", forward)
		-- Off the lane both steps can land on one lane point: one walk, not two names for it (a stalled walk would be
		-- sent again as the other kind).
		if step200 ~= step300 then
			Add(step200, name .. "-step200", forward)
		end
	end
	Walk(dir, way, way == "forward" and inside == true)
	Walk(-dir, way == "back" and "forward" or "back", false)
	return points, way
end
-- Notes the walk that just stalled (or dipped) inside the reach as tried (#297 Q52): the bot's spot and, for an
-- escape walk, its kind (hold.pick "esc-<kind>"); for a walk of the older picks, the heading to the goal it was last
-- sent to (hold.sentGoal: a dip clears the hold's goals before its re-pick). False when the bot stands at that goal
-- (an arrival, not a stall) or there is none.
function GlyphLeave.EscapeMarkTried(hold, tower)
	local goal = hold.sentGoal or hold.fallbackGoal or hold.directGoal or hold.goal
	if goal == nil or tower == nil or tower:IsNull() then
		return false
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	if GetUnitToLocationDistance(bot, goal) <= LaneTowerRules.GLYPH_GOAL_NEAR then
		return false
	end
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local dx, dy = LaneTowerRules.GlyphEscapeHeading(ax, ay, goal.x - towerLoc.x, goal.y - towerLoc.y)
	if dx == nil then
		return false
	end
	local esc = GlyphLeave.EscapeState(hold)
	local pick = hold.pick
	if type(pick) == "string" and string.sub(pick, 1, 4) == "esc-" then
		esc.tried[#esc.tried + 1] = { x = ax, y = ay, kind = string.sub(pick, 5) }
	else
		esc.tried[#esc.tried + 1] = { x = ax, y = ay, dx = dx, dy = dy }
	end
	return true
end
-- The escape goal (#297 Q52): the first candidate of LaneTowerRules.GlyphEscapeCandidates that was not tried from
-- here, by LaneTowerRules.GlyphEscapePick (clear, then a tree near the line, then blocked). All tried: the list again
-- without the last tried walk (cycle=yes). Sets goalPick "esc-<kind>" and goalKind "escape"; the walk is a direct move
-- (no engine path). nil only when there is no candidate at all (the bot on the tower's centre). why: no-way (the old
-- rules would hold the spot) | stalled | dip | path-fell | arrived | fell-in (a stay outside the reach and the bot is
-- back inside) | forward (the bot is past the tower: the forward walk first). Line: [SHy-AGGRO] glyph-leave-switch why=
-- pick= walk=clear|trees|level|blocked way=back|forward|none from= n= tried= cands= same=0|1
-- cycle= dist= reach= hp= bx= by= tx= ty= gx= gy= trees= goalGain= (the goal's tower distance minus the bot's)
-- planDip= (how much nearer the tower the straight walk comes than the bot) step=yes|no (a short lane step)
-- walks=<kind>:<walk>,... (each candidate the pick read, in order) edgeGap= out= (decision D10b, maintainer 2027-01-02:
-- when every lane walk is blocked inside the reach, the gap to its edge and the straight step's answer,
-- LaneTowerRules.GlyphStraightOut; out=taken is pick=esc-straight, a step straight out and off the lane; "-" otherwise)
-- (one per pick; picks run at the start, on a repath, at most once per second, and on an arrival).
function GlyphLeave.Escape(hold, tower, reach, dist, why)
	local esc = GlyphLeave.EscapeState(hold)
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local radius =
		math.max(dist + LaneTowerRules.EXIT_STEP, reach + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP)
	local inside = dist <= reach
	local points, way = GlyphLeave.LaneWalk(tower, radius, inside)
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	-- No lane near: straight away from the tower, the last resort (it keeps the enemy-fountain rule).
	local d = math.sqrt(ax * ax + ay * ay)
	local away = (points == nil and d > 1e-6) and { x = ax * radius / d, y = ay * radius / d } or nil
	-- Past the reach a walk must stay past it (the 12-28 rule).
	local floor = not inside and reach or nil
	local candidates = LaneTowerRules.GlyphEscapeCandidates(ax, ay, points, ex, ey, away, floor)
	if #candidates == 0 then
		return nil
	end
	-- One tree read covers every candidate's walk (the longest one, plus the clearance).
	local treeRadius = 0
	for _, candidate in ipairs(candidates) do
		treeRadius = math.max(treeRadius, math.sqrt((candidate.x - ax) ^ 2 + (candidate.y - ay) ^ 2))
	end
	treeRadius = treeRadius + LaneTowerRules.GLYPH_TREE_CLEAR
	local treeCount = -1
	local okLevel, botLevel = pcall(GetHeightLevel, botLoc)
	-- Each candidate's walk as the pick read it (walks= on the switch line, item 30: game 369 did not show why
	-- Kunkka's forward-far and forward-step300 lost to a tree-lined step200).
	local walks = {}
	local function ReadWalk(candidate)
		local goal = Vector(towerLoc.x + candidate.x, towerLoc.y + candidate.y, botLoc.z)
		if not GlyphLeave.ClearWalk(botLoc, goal, nil, GlyphLeave.LANE_SAMPLE) then
			return "blocked"
		end
		-- A goal on another height level ranks with a tree-lined walk (the way there may run round a cliff edge).
		local okGoal, goalLevel = pcall(GetHeightLevel, goal)
		if okLevel and okGoal and goalLevel ~= botLevel then
			return "level"
		end
		local trees = GlyphLeave.EscapeTrees(esc, treeRadius)
		treeCount = #trees
		if LaneTowerRules.GlyphTreeOnWalk(botLoc.x, botLoc.y, goal.x, goal.y, trees) then
			return "trees"
		end
		return "clear"
	end
	local function WalkOf(candidate)
		local walk = ReadWalk(candidate)
		walks[#walks + 1] = tostring(candidate.kind) .. ":" .. walk
		return walk
	end
	local pick, walk = LaneTowerRules.GlyphEscapePick(candidates, esc.tried, ax, ay, WalkOf)
	local cycle = false
	if pick == nil then
		-- Every candidate was tried from here: start over, leaving out only the walk that stalled last.
		cycle = true
		esc.tried = { esc.tried[#esc.tried] }
		pick, walk = LaneTowerRules.GlyphEscapePick(candidates, esc.tried, ax, ay, WalkOf)
		if pick == nil then
			pick, walk = candidates[1], WalkOf(candidates[1])
		end
	end
	-- Decision D10b (maintainer 2027-01-02): inside the reach, every lane walk blocked and the edge within 200 straight
	-- out on a clear walk: step straight out, off the lane (LaneTowerRules.GlyphStraightOut). out= on the switch line.
	local outWhy, edgeGap = nil, nil
	if walk == "blocked" and inside and points ~= nil then
		edgeGap = math.floor(reach - dist)
		local sx, sy = LaneTowerRules.GlyphStraightPoint(ax, ay, reach)
		if sx ~= nil then
			-- The fountain rule holds for every bot here, a forward one past the tower too: the decision bends the lane
			-- rule only, and the 12-29 forward exception was made for a lane walk.
			local straight = { x = sx, y = sy, kind = "straight", forward = false }
			local take
			take, outWhy = LaneTowerRules.GlyphStraightOut(
				walk,
				dist,
				reach,
				LaneTowerRules.GlyphEscapeTried(esc.tried, ax, ay, sx, sy, "straight"),
				LaneTowerRules.GlyphFountainOk(ax, ay, sx, sy, ex, ey),
				function()
					return WalkOf(straight)
				end
			)
			if take then
				pick, walk = straight, "clear"
			end
		end
	end
	local same = LaneTowerRules.GlyphEscapeTried(esc.tried, ax, ay, pick.x, pick.y, pick.kind)
	local from = hold ~= nil and hold.pick or GlyphLeave.goalPick
	esc.n = esc.n + 1
	esc.last = pick.kind
	local goal = Vector(towerLoc.x + pick.x, towerLoc.y + pick.y, botLoc.z)
	local exitLen, walkMin = LaneTowerRules.GlyphWalkExit(ax, ay, pick.x, pick.y, reach)
	GlyphLeave.goalPick = "esc-" .. pick.kind
	GlyphLeave.goalForward = pick.forward == true
	GlyphLeave.goalKind = "escape"
	GlyphLeave.goalPathed = false
	GlyphLeave.goalMinDist = math.sqrt(ax * ax + ay * ay)
	GlyphLeave.goalExit = exitLen or 0
	-- The pick's planned dip and walk, for glyph-leave-end (decision D10: a fall along the plan or off it).
	local planDip = math.floor(math.sqrt(ax * ax + ay * ay) - (walkMin or math.sqrt(ax * ax + ay * ay)) + 0.5)
	GlyphLeave.goalPlanDip, GlyphLeave.goalWalk = planDip, tostring(walk)
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave-switch why=%s pick=%s walk=%s way=%s from=%s n=%d tried=%d cands=%d same=%d cycle=%s dist=%d reach=%d hp=%.2f bx=%d by=%d tx=%d ty=%d gx=%d gy=%d trees=%d goalGain=%d planDip=%d step=%s walks=%s edgeGap=%s out=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			why or "-",
			GlyphLeave.goalPick,
			tostring(walk),
			tostring(way or "none"),
			tostring(from or "-"),
			esc.n,
			#esc.tried,
			#candidates,
			same and 1 or 0,
			cycle and "yes" or "no",
			math.floor(dist),
			math.floor(reach),
			Fu.GetHP(bot),
			math.floor(botLoc.x),
			math.floor(botLoc.y),
			math.floor(towerLoc.x),
			math.floor(towerLoc.y),
			math.floor(goal.x),
			math.floor(goal.y),
			treeCount,
			-- goalGain=: the goal's distance from the tower minus the bot's (item 30: under 0 is a walk toward it).
			math.floor(math.sqrt(pick.x * pick.x + pick.y * pick.y) - math.sqrt(ax * ax + ay * ay) + 0.5),
			-- planDip=: how much nearer the tower than the bot the straight walk comes (its closest point); step=yes
			-- for a short lane step (item 30: at most GLYPH_STEP_DIP).
			planDip,
			string.find(pick.kind or "", "-step", 1, true) ~= nil and "yes" or "no",
			#walks > 0 and table.concat(walks, ",") or "-",
			-- edgeGap= / out= (decision D10b): only when every lane walk was blocked inside the reach; the gap to the
			-- edge and the straight step's answer, taken | far | tried | fountain | unclear.
			edgeGap ~= nil and tostring(edgeGap) or "-",
			tostring(outWhy or "-")
		)
	)
	return goal
end
-- Every walk-out goes along the lane when a lane is near (#297 Q52, maintainer 2026-12-29: "go forward or back, never
-- aside of the lane"): the escape pick first, before the older picks (the bent stand-off spot, the straight-away ring
-- goals turned up to 50 degrees, the lane walk by the engine's path), which stay only for a tower with no lane within
-- 1200 of the bot. A bot past the tower inside the reach walks forward, toward the enemy fountain; on our side, back.
-- One exception (decision D10b, maintainer 2027-01-02): inside the reach with every lane walk blocked and the edge
-- within 200 straight out on a clear walk, the escape pick steps straight out, off the lane (pick=esc-straight).
-- Past the reach only a lane walk that stays past it is taken (the 12-28 rule), else the bot holds its spot
-- (pick=stay). The goal, or nil (no lane near; inside the reach also when no lane point keeps the rules). Asked by
-- StandOff, AwayPoint and ExitDirect: at the start, on a repath and when a goal is cleared.
function GlyphLeave.LaneFirst(tower, reach, dist)
	if type(reach) ~= "number" or type(dist) ~= "number" then
		return nil
	end
	if GlyphLeave.LaneWay(tower) == nil then
		return nil
	end
	local goal = GlyphLeave.Escape(bot._glyphLeaveHold, tower, reach, dist, "lane")
	if goal ~= nil or dist <= reach then
		return goal
	end
	local botLoc = bot:GetLocation()
	GlyphLeave.goalPick = "stay"
	GlyphLeave.goalKind = "stay"
	GlyphLeave.goalPathed = false
	GlyphLeave.goalMinDist = dist
	GlyphLeave.goalExit = 0
	return Vector(botLoc.x, botLoc.y, botLoc.z)
end
-- The hold is in escape mode once an escape pick ran (#297 Q52): every later re-pick is an escape pick too (past the
-- reach with the 12-28 rule: only a walk that stays past it), so the old ladder cannot send the bot down a walk that
-- already stalled.
function GlyphLeave.Escaping(hold, dist)
	return hold ~= nil and hold.esc ~= nil and (hold.esc.n or 0) > 0 and type(dist) == "number"
end
-- A goal kept from the old rules (the first stand-off spot, the lane goal of a stalled walk, the straight-away goal when
-- nothing was clear) never ends nearer the enemy fountain than the bot (LaneTowerRules.GlyphFountainOk, maintainer
-- 2026-12-12; game 106 t=993: Earth Spirit's away goal from the Dire top T2 took him nearer their fountain, dead at
-- 163,5238). When it would: the lane point toward our base by a pathed move (pick=lane-path), else the bot holds its
-- spot (pick=stay). reach (optional): a bot already past it holds its spot rather than take the pathed move
-- (LaneTowerRules.GlyphPathedOk; games 273, 283, 301: the path ran 100-200 back inside the reach).
function GlyphLeave.FountainGuard(tower, goal, radius, reach)
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	-- A hold whose pathed walk led back toward the tower (GlyphLeave.PathBanned, #297 item 30) only gets here as the
	-- last resort of ExitDirect / AwayPoint, whose goal has no clear walk: first a ring goal that never comes closer to
	-- the tower (GlyphLeave.UnpathedGoal), then that goal, and never the path (none: the spot is held, stay).
	local banned = GlyphLeave.PathBanned()
	if banned then
		local straight = GlyphLeave.UnpathedGoal(tower, radius)
		if straight ~= nil then
			return straight
		end
	end
	if LaneTowerRules.GlyphFountainOk(ax, ay, goal.x - towerLoc.x, goal.y - towerLoc.y, ex, ey) then
		return goal
	end
	local lanePoint = nil
	if not banned then
		lanePoint = GlyphLeave.LanePoint(tower, radius)
	end
	if
		lanePoint ~= nil
		and LaneTowerRules.GlyphPathedOk(math.sqrt(ax * ax + ay * ay), reach)
		and LaneTowerRules.GlyphFountainOk(ax, ay, lanePoint.x - towerLoc.x, lanePoint.y - towerLoc.y, ex, ey)
	then
		local exitLen, minDist =
			LaneTowerRules.GlyphWalkExit(ax, ay, lanePoint.x - towerLoc.x, lanePoint.y - towerLoc.y, nil)
		GlyphLeave.goalPick = "lane-path"
		GlyphLeave.goalKind = "lane-path"
		GlyphLeave.goalPathed = true
		GlyphLeave.goalMinDist = minDist
		GlyphLeave.goalExit = exitLen
		return lanePoint
	end
	-- Inside the reach the spot is never held (#297 Q52, LaneTowerRules.GlyphStayOk): the escape pick moves the bot.
	if type(reach) == "number" and not LaneTowerRules.GlyphStayOk(math.sqrt(ax * ax + ay * ay), reach) then
		local escape = GlyphLeave.Escape(bot._glyphLeaveHold, tower, reach, math.sqrt(ax * ax + ay * ay), "no-way")
		if escape ~= nil then
			return escape
		end
	end
	GlyphLeave.goalPick = "stay"
	GlyphLeave.goalKind = "stay"
	GlyphLeave.goalPathed = false
	GlyphLeave.goalMinDist = math.sqrt(ax * ax + ay * ay)
	GlyphLeave.goalExit = 0
	return Vector(botLoc.x, botLoc.y, botLoc.z)
end
-- The lane walk is sampled every 50: a tree line is narrower than the ring check's 100.
GlyphLeave.LANE_SAMPLE = 50
-- No ring goal has a clear straight walk (pick=none): walk toward our base along the lane, not straight away into the
-- trees (#12, test game on 63eb5ea 39:45 at the Dire bottom T2: Viper, Death Prophet and Winter Wyvern west of it
-- stalled 3-4 times walking into the jungle; Wyvern never got out, 0.83 -> 0.03 HP). The candidates are the points
-- on the tower's lane toward our base at `radius` and 400 farther, and the one from the bot's own spot on the lane;
-- their straight walks are checked for passable ground only (no height level: every pick=none line there was h=3/2,
-- the tower's patch is higher than the lane around it). LaneTowerRules.GlyphLaneFallback picks. Sets goalPick and
-- goalKind: "lane-fallback" (a clear straight walk: moved directly), "lane-path" (none clear: a pathed move to the lane
-- point) or "stay" (already past the reach and no walk stays past it: the bot holds its spot). nil: nothing usable,
-- the caller keeps its old goal (and the lane is not asked again for GLYPH_REPATH_SECS: the re-aim of a falling
-- walk-out runs every think). Retreating bots take the same walk: the retreat mode has no script Think (Valve's own),
-- so its goal cannot be read; a retreating bot told to stay is let go instead (Usage.LeaveGlyphedTower).
-- First candidates (maintainer 2026-12-12): the ray straight away from the enemy fountain from the bot's spot at
-- `radius` and 400 farther (LaneTowerRules.GlyphFountainAwayGoal), kept only when its straight walk is clear (into the
-- trees it loses to the lane points): pick=fountain-away, moved directly. Every candidate must not end nearer the enemy
-- fountain (LaneTowerRules.GlyphFountainOk). clearOnly: only a clear walk, and no stay or "none" (the callers' first
-- pass, before the straight ring goals). The candidates are built once per frame and radius.
GlyphLeave.laneNoneUntil = nil
GlyphLeave.laneCache = nil
function GlyphLeave.LaneCandidates(tower, radius)
	local now = GameTime()
	local cache = GlyphLeave.laneCache
	if cache ~= nil and cache.at == now and cache.tower == tower and cache.radius == radius then
		return cache.list
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	local candidates, seen = {}, {}
	local function Add(point, kind)
		if point == nil then
			return
		end
		local key = math.floor(point.x) .. ":" .. math.floor(point.y)
		if seen[key] then
			return
		end
		local clear = GlyphLeave.ClearWalk(botLoc, point, nil, GlyphLeave.LANE_SAMPLE)
		if kind == "fountain-away" and not clear then
			return
		end
		seen[key] = true
		candidates[#candidates + 1] = {
			x = point.x - towerLoc.x,
			y = point.y - towerLoc.y,
			kind = kind,
			clear = clear,
		}
	end
	for _, r in ipairs({ radius, radius + 400 }) do
		local fx, fy = LaneTowerRules.GlyphFountainAwayGoal(ax, ay, ex, ey, r)
		if fx ~= nil then
			Add(Vector(towerLoc.x + fx, towerLoc.y + fy, botLoc.z), "fountain-away")
		end
	end
	Add(GlyphLeave.LanePoint(tower, radius), "lane")
	Add(GlyphLeave.LanePoint(tower, radius + 400), "lane")
	Add(GlyphLeave.LanePoint(tower, radius, botLoc), "lane")
	GlyphLeave.laneCache = { at = now, tower = tower, radius = radius, list = candidates }
	return candidates
end
function GlyphLeave.LaneFallback(tower, reach, radius, clearOnly)
	if clearOnly ~= true and DotaTime() < (GlyphLeave.laneNoneUntil or -1) then
		return nil
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local candidates = GlyphLeave.LaneCandidates(tower, radius)
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	local pick, why = LaneTowerRules.GlyphLaneFallback(ax, ay, candidates, reach, ex, ey, clearOnly)
	-- Clear walks win, so a pick that is not clear means none was: a hold whose pathed walk fell back takes nothing
	-- here (GlyphLeave.PathBanned), and the caller goes on to its straight goals.
	if pick ~= nil and not pick.clear and GlyphLeave.PathBanned() then
		return nil
	end
	if pick == nil then
		if clearOnly == true then
			return nil
		end
		if why ~= "stay" then
			GlyphLeave.laneNoneUntil = DotaTime() + LaneTowerRules.GLYPH_REPATH_SECS
			return nil
		end
		GlyphLeave.goalPick = "stay"
		GlyphLeave.goalKind = "stay"
		GlyphLeave.goalPathed = false
		GlyphLeave.goalMinDist = math.sqrt(ax * ax + ay * ay)
		GlyphLeave.goalExit = 0
		return Vector(botLoc.x, botLoc.y, botLoc.z)
	end
	if pick.kind == "fountain-away" then
		GlyphLeave.goalPick = "fountain-away"
	else
		GlyphLeave.goalPick = pick.clear and "lane-fallback" or "lane-path"
	end
	GlyphLeave.goalKind = GlyphLeave.goalPick
	GlyphLeave.goalPathed = not pick.clear
	GlyphLeave.goalMinDist = pick.minDist
	GlyphLeave.goalExit = pick.exitLen
	return Vector(towerLoc.x + pick.x, towerLoc.y + pick.y, botLoc.z)
end
-- Copies the last pick onto the hold. A lane walk (lane-fallback, lane-path, stay) keeps its goal (hold.fallbackGoal)
-- until the next repath: it is not re-aimed on every think while dist falls on the chord.
function GlyphLeave.NoteGoal(hold, goal)
	local pick = GlyphLeave.goalPick
	hold.pick = pick
	-- An escape pick (GlyphLeave.Escape, "esc-<kind>") is kept like a lane walk: hold.fallback "escape", moved directly.
	local escape = type(pick) == "string" and string.sub(pick, 1, 4) == "esc-"
	if escape then
		-- The stall window starts over (its metric is the distance to the new goal), the hold walks directly from here
		-- on (stalls 2), and glyph-leave-end counts the switch (switches=).
		hold.progress = nil
		hold.stalls = math.max(hold.stalls or 0, 2)
		hold.escSwitches = (hold.escSwitches or 0) + 1
		hold.escPlanDip, hold.escWalk = GlyphLeave.goalPlanDip, GlyphLeave.goalWalk
		-- straight= on glyph-leave-end: the straight steps of this hold (decision D10b).
		if pick == "esc-straight" then
			hold.escStraight = (hold.escStraight or 0) + 1
		end
		-- The first pick's time and dist (escOut=short on glyph-leave-end, item 33).
		if hold.escAt == nil then
			hold.escAt = DotaTime()
			hold.escFrom = GlyphLeave.goalMinDist
		end
	end
	if escape or pick == "lane-fallback" or pick == "lane-path" or pick == "stay" or pick == "fountain-away" then
		hold.fallback = escape and "escape" or pick
		hold.fallbackGoal = goal
		hold.fallbackMin = GlyphLeave.goalMinDist
		hold.fallbackPathed = GlyphLeave.goalPathed == true
		hold.fallbackOut = nil
	else
		hold.fallback = nil
		hold.fallbackGoal = nil
		hold.fallbackMin = nil
		hold.fallbackPathed = false
	end
	-- A run of pathed picks keeps its first track (LaneTowerRules.GlyphPathFell): a re-pick from lower down after a
	-- dip must not lower the line it is judged by (game 322 Invoker: the same lane-path again at 784). Any other pick
	-- ends the run.
	if not hold.fallbackPathed then
		hold.pathTrack = nil
	end
end
-- The first goal of LaneTowerRules.GlyphRingGoals (farther out than the bot, a straight walk that never comes closer
-- to the tower) whose straight walk is clear (GlyphLeave.ClearWalk), or nil. (dx, dy): the preferred direction. Sets
-- GlyphLeave.goalPick (the goal's kind, "none" when nothing is clear) for the repath line. minRadius (ExitDirect: the
-- hold's peak): the shorter ring is at least that far, so a goal reached on it is not still under the peak.
function GlyphLeave.ClearGoal(tower, reach, dist, radius, dx, dy, minRadius)
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local level = GetHeightLevel(botLoc)
	local nearRadius = math.max(
		dist + LaneTowerRules.EXIT_STEP,
		(reach or 0) + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP,
		type(minRadius) == "number" and minRadius or 0
	)
	local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
	local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
	local goals = LaneTowerRules.GlyphRingGoals(ax, ay, dx, dy, radius, nearRadius)
	for i = 1, #goals do
		local offset = goals[i]
		local goal = Vector(towerLoc.x + offset.x, towerLoc.y + offset.y, botLoc.z)
		-- Not nearer the enemy fountain (LaneTowerRules.GlyphFountainOk, maintainer 2026-12-12).
		if
			LaneTowerRules.GlyphFountainOk(ax, ay, offset.x, offset.y, ex, ey)
			and GlyphLeave.ClearWalk(botLoc, goal, level)
		then
			GlyphLeave.goalPick = offset.kind
			return goal
		end
	end
	GlyphLeave.goalPick = "none"
	return nil
end
-- Straight away along GlyphExitDir (never closer to the tower). Used while under the peak after a dip: the lane
-- AwayPoint can chord back in (game 109 ~32:50 Sniper home=lane MoveDirectly ground dist 1142→1086). minRadius: the
-- goal is at least that far from the tower (a dip passes the hold's peak, so the goal lies past it).
function GlyphLeave.ExitDirect(tower, reach, dist, minRadius)
	local laneGoal = GlyphLeave.LaneFirst(tower, reach, dist)
	if laneGoal ~= nil then
		return laneGoal
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local radius = math.max(
		dist + 300,
		(reach or 0) + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP,
		type(minRadius) == "number" and minRadius or 0
	)
	local dx, dy = LaneTowerRules.GlyphExitDir(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		fountain.x - towerLoc.x,
		fountain.y - towerLoc.y
	)
	-- First a clear walk away from the enemy fountain or down the lane (maintainer 2026-12-12).
	local clearGoal = GlyphLeave.LaneFallback(tower, reach, radius, true)
	if clearGoal ~= nil then
		return clearGoal
	end
	GlyphLeave.goalKind = "away"
	-- A goal whose straight walk is clear (game 120: the bent goal lay below the Dire mid T3's high ground, and the way
	-- there ran down the ramp past the tower). None clear: the bent goal, as before.
	local clear = GlyphLeave.ClearGoal(tower, reach, dist, radius, dx, dy, minRadius)
	if clear ~= nil then
		return clear
	end
	-- Nothing clear straight out: along the lane, not the bent goal into the trees (test game on 63eb5ea 39:45: every
	-- pick=none line was move=direct, and the bent goal lay in the Dire jungle west of their bottom T2).
	local laneGoal = GlyphLeave.LaneFallback(tower, reach, radius)
	if laneGoal ~= nil then
		return laneGoal
	end
	return GlyphLeave.FountainGuard(
		tower,
		Vector(towerLoc.x + dx * radius, towerLoc.y + dy * radius, botLoc.z),
		radius,
		reach
	)
end
-- The deflect walk-out's lane goal (game 206, LaneTowerRules.DeflectLaneGoal): the Glyph leave's lane point toward our
-- base, at least `radius` from the tower. nil when the tower has no lane point or the bot stands beyond the tower.
-- Defined here, below GlyphLeave, and called through Usage from Usage.WalkAfterDeflect, which sits above it.
function Usage.DeflectLanePoint(tower, radius)
	local lanePoint = GlyphLeave.LanePoint(tower, radius)
	if lanePoint == nil then
		return nil
	end
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local gx, gy = LaneTowerRules.DeflectLaneGoal(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		lanePoint.x - towerLoc.x,
		lanePoint.y - towerLoc.y,
		radius
	)
	if gx == nil then
		return nil
	end
	return Vector(towerLoc.x + gx, towerLoc.y + gy, botLoc.z)
end
-- The deflect walk-out's goal and its kind (Usage.WalkAfterDeflect): the spot `radius` from the tower on the line from
-- the enemy fountain through the tower ("fountain-line", LaneTowerRules.DeflectFountainLineGoal) when it is passable;
-- else the lane point ("lane", Usage.DeflectLanePoint); nil when neither applies (the ring goals).
function Usage.DeflectGoalPoint(tower, radius)
	local towerLoc = tower:GetLocation()
	local botLoc = bot:GetLocation()
	local fountain = Fu.GetEnemyFountain()
	local gx, gy = LaneTowerRules.DeflectFountainLineGoal(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		fountain.x - towerLoc.x,
		fountain.y - towerLoc.y,
		radius
	)
	if gx ~= nil then
		local point = Vector(towerLoc.x + gx, towerLoc.y + gy, botLoc.z)
		local okPass, passable = pcall(IsLocationPassable, point)
		if not okPass or passable ~= false then
			return point, "fountain-line"
		end
	end
	local lanePoint = Usage.DeflectLanePoint(tower, radius)
	if lanePoint ~= nil then
		return lanePoint, "lane"
	end
	return nil, nil
end
-- The bot's enemy hero target when it kills it before the tower and the enemy heroes near kill the bot
-- (LaneTowerRules.DeflectSureKill), else nil. Returns target, toKill, toDie (seconds). The numbers are the laning
-- going-on rule's (lane_going_on_rules.SecondsToKill over GetEstimatedDamageToTarget's 5 s, heroes within
-- COUNT_RADIUS); toDie adds the tower's hits (GlyphLeave.TowerDamagePerSecond). The target: the attack target, else
-- the mode's target within attack range + 300 (a walk-out's move clears the attack target).
function Usage.DeflectSureKill(tower)
	local target = nil
	local okAttack, attacking = pcall(bot.GetAttackTarget, bot)
	if okAttack and Fu.IsValidHero(attacking) then
		target = attacking
	else
		local okTarget, got = pcall(bot.GetTarget, bot)
		if okTarget and Fu.IsValidHero(got) and GetUnitToUnitDistance(bot, got) <= bot:GetAttackRange() + 300 then
			target = got
		end
	end
	if target == nil or target:GetTeam() == bot:GetTeam() or Fu.IsSuspiciousIllusion(target) then
		return nil
	end
	local GoingOnRules = require(GetScriptDirectory() .. "/lib/systems/lane_going_on_rules")
	local ours = { bot }
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, GoingOnRules.COUNT_RADIUS, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot then
			ours[#ours + 1] = ally
		end
	end
	local enemies = Fu.GetNearbyHeroes(bot, GoingOnRules.COUNT_RADIUS, true, BOT_MODE_NONE) or {}
	local toKill = GoingOnRules.SecondsToKill(target:GetHealth(), Fu.GetTotalEstimatedDamageToTarget(ours, target))
	local towerPerSecond = math.max(0, GlyphLeave.TowerDamagePerSecond(tower) or 0)
	local toDie = GoingOnRules.SecondsToKill(
		bot:GetHealth(),
		Fu.GetTotalEstimatedDamageToTarget(enemies, bot) + towerPerSecond * GoingOnRules.DAMAGE_SECS
	)
	if not LaneTowerRules.DeflectSureKill(toKill, toDie) then
		return nil
	end
	return target, toKill, toDie
end
-- [SHy-AGGRO] tower-deflect-skip why=kill target= toKill= toDie= dist= hp= mode= walk=none|end: no deflect and no
-- walk-out, the bot kills its hero target first (Usage.DeflectSureKill); walk=end when a running walk-out ended for it
-- (its tower-deflect-walk-end why=kill follows). At most one line per 3 s per bot. True: skip.
function Usage.DeflectKillSkip(tower, walking)
	local okKill, target, toKill, toDie = pcall(Usage.DeflectSureKill, tower)
	if not okKill or target == nil then
		return false
	end
	local now = DotaTime()
	if now - (bot._deaggroKillLogAt or -99) >= 3 then
		bot._deaggroKillLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-AGGRO] t=%.0f %s tower-deflect-skip why=kill target=%s toKill=%.1f toDie=%.1f dist=%d hp=%.2f mode=%s walk=%s",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				toKill,
				math.min(toDie, 999),
				math.floor(GetUnitToUnitDistance(bot, tower)),
				Fu.GetHP(bot),
				StuckModeName(bot:GetActiveMode()),
				walking and "end" or "none"
			)
		)
	end
	return true
end
-- Seconds of Glyph left on the tower (modifier remaining when the API gives one), else the 7s structure duration.
-- Used to stamp hold.untilAt so a lost-sight HasModifier flicker does not end the walk-out (game 108 t=1074).
function GlyphLeave.Remaining(tower)
	local okIdx, idx = pcall(function()
		return tower:GetModifierByName("modifier_fountain_glyph")
	end)
	if okIdx and type(idx) == "number" and idx >= 0 then
		local okDur, dur = pcall(function()
			return tower:GetModifierRemainingDuration(idx)
		end)
		if okDur and type(dur) == "number" and dur >= 0 then
			return dur
		end
	end
	return LaneTowerRules.GLYPH_STRUCTURE_SECONDS
end
-- A stalled walk-out (LaneTowerRules.GlyphHoldStalled): the first stall walks a path straight away, from the second
-- the bot moves straight away with no path. Line: [SHy-AGGRO] glyph-leave-repath why=stalled|dip|push-stalled n=
-- move=away|direct dist= reach= hp= mode=, at most once per second (LaneTowerRules.GlyphHoldRepathDue; push-stalled:
-- once, at the start of a walk-out after the push's own exit stalled, LaneTowerRules.GlyphHoldSeed). The direct goal
-- is kept on the hold (hold.directGoal) until the next repath: the walk-out re-sends the same goal every think instead
-- of a new one 300 past wherever the bot stands (game 110: every jittering walk-out was move=direct).
-- goal= (the new goal's distance from the tower), pick= (GlyphLeave.ClearGoal's kind: bent, away, rot+N, near-...,
-- none when no straight walk was clear and the old goal stands; "-" for a lane goal) and h= (the bot's height level /
-- the goal's) show whether the way out was clear (game 120: Techies and Viper fell 300 on the way to a goal past the
-- Dire mid T3's high ground). A lane walk (GlyphLeave.LaneFallback: pick=lane-fallback | lane-path | stay) adds
-- exitSecs= (seconds at the bot's move speed until the walk is out of the reach) and path=direct|pathed.
function GlyphLeave.Repath(hold, tower, dist, why)
	local move = LaneTowerRules.GlyphHoldMove(hold.stalls)
	local stalledKind = why == "stalled" and not hold.fallbackPathed and hold.fallback or nil
	-- Inside the reach a walk that stalled is not tried again (#297 Q52): an escape pick that leaves that heading
	-- out (GlyphLeave.Escape), and from then on every re-pick of the hold inside the reach is one (GlyphLeave.Escaping).
	-- A dip or a dropped path in escape mode also counts its walk as tried. Not on the push's stalled seed (its walk's
	-- heading is not known).
	local escGoal = nil
	local inside = dist <= (hold.reach or 0)
	if why ~= "push-stalled" and ((inside and why == "stalled") or GlyphLeave.Escaping(hold, dist)) then
		local marked = GlyphLeave.EscapeMarkTried(hold, tower)
		if why == "stalled" and not marked and hold.fallback == "escape" then
			why = "arrived"
		end
		GlyphLeave.ResetPick()
		escGoal = GlyphLeave.Escape(hold, tower, hold.reach, dist, why)
		-- A miss only inside the reach (game 327 t=2144: Largo's dip repath at 987 counted one past the 868 reach).
		if escGoal == nil and LaneTowerRules.GlyphEscMissCounts(dist, hold.reach) then
			hold.escMissed = (hold.escMissed or 0) + 1
		end
	end
	if escGoal == nil then
		GlyphLeave.ResetPick()
	end
	local goal = nil
	if escGoal ~= nil then
		-- GlyphLeave.Escape set the pick (goalPick esc-<kind>, goalExit); NoteGoal below keeps it on the hold.
		hold.directGoal = nil
		hold.home = "escape"
		goal = escGoal
		stalledKind = nil
		move = "direct"
	elseif move == "away" then
		hold.goal = GlyphLeave.AwayPoint(tower, hold.reach, dist)
		hold.home = GlyphLeave.goalKind
		goal = hold.goal
	elseif move == "direct" then
		-- ExitDirect so home= matches the move (lane AwayPoint can chord in, game 109 Sniper).
		hold.directGoal = GlyphLeave.ExitDirect(tower, hold.reach, dist, hold.maxDist)
		hold.home = GlyphLeave.goalKind
		goal = hold.directGoal
	end
	GlyphLeave.NoteGoal(hold, goal)
	-- A straight lane walk that stalled (the passable check missed a tree line or a cliff edge) goes by the engine's
	-- path next time, not straight at the same goal again. Past the reach it holds its spot instead
	-- (LaneTowerRules.GlyphPathedOk: the engine's path is not checked, games 273, 283, 301).
	local stalledStraight = (stalledKind == "lane-fallback" or stalledKind == "fountain-away")
		and hold.fallback == stalledKind
	if stalledStraight and not LaneTowerRules.GlyphPathedOk(dist, hold.reach) then
		local here = bot:GetLocation()
		goal = Vector(here.x, here.y, here.z)
		hold.directGoal = nil
		hold.fallback = "stay"
		hold.fallbackGoal = goal
		hold.fallbackMin = dist
		hold.fallbackPathed = false
		hold.pick = "stay"
		hold.home = "stay"
		GlyphLeave.goalPick = "stay"
		GlyphLeave.goalExit = 0
	elseif stalledKind == "lane-fallback" and hold.fallback == "lane-fallback" and hold.noPath ~= true then
		-- Not after a pathed walk of this hold fell back toward the tower (GlyphLeave.PathBanned, #297 item 30).
		hold.fallback = "lane-path"
		hold.fallbackPathed = true
		hold.pick = "lane-path"
		hold.home = "lane-path"
		GlyphLeave.goalPick = "lane-path"
	elseif stalledKind == "fountain-away" and hold.fallback == "fountain-away" and hold.noPath ~= true then
		hold.fallbackPathed = true
	end
	local laneTail = ""
	if hold.fallback ~= nil then
		local okSpeed, speed = pcall(function()
			return bot:GetCurrentMovementSpeed()
		end)
		local exitSecs = -1
		if okSpeed and type(speed) == "number" and speed > 0 then
			exitSecs = (GlyphLeave.goalExit or 0) / speed
		end
		laneTail = string.format(" exitSecs=%.1f path=%s", exitSecs, hold.fallbackPathed and "pathed" or "direct")
	end
	-- fountainGain=: how much farther from the enemy fountain the goal is than the bot (maintainer 2026-12-12).
	if goal ~= nil then
		local towerLoc = tower:GetLocation()
		local botLoc = bot:GetLocation()
		local ex, ey = GlyphLeave.EnemyFountainOffset(towerLoc)
		local gain = LaneTowerRules.GlyphFountainGain(
			botLoc.x - towerLoc.x,
			botLoc.y - towerLoc.y,
			goal.x - towerLoc.x,
			goal.y - towerLoc.y,
			ex,
			ey
		)
		-- A forward walk from past the tower is the maintainer's exception to the fountain rule (2026-12-29): its gain
		-- prints as forwardGain=, so the fountainGain>=-100 check reads the walks the rule still covers.
		local gainKey = GlyphLeave.goalForward == true and "forwardGain" or "fountainGain"
		laneTail = laneTail .. string.format(" %s=%d", gainKey, math.floor(gain or 0))
	end
	-- why=path-fell: how the pathed walk fell (GlyphLeave.PathFell).
	if hold.pathFellTail ~= nil then
		laneTail = laneTail .. hold.pathFellTail
		hold.pathFellTail = nil
	end
	local goalDist, heights = 0, "-"
	if goal ~= nil then
		goalDist = GetUnitToLocationDistance(tower, goal)
		local okH, botLevel, goalLevel = pcall(function()
			return GetHeightLevel(bot:GetLocation()), GetHeightLevel(goal)
		end)
		if okH then
			heights = tostring(botLevel) .. "/" .. tostring(goalLevel)
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave-repath why=%s n=%d move=%s home=%s dist=%d reach=%d hp=%.2f mode=%s goal=%d pick=%s h=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			why or "stalled",
			hold.stalls or 0,
			move,
			tostring(hold.home),
			math.floor(dist),
			math.floor(hold.reach or 0),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			math.floor(goalDist),
			tostring(GlyphLeave.goalPick or "-"),
			heights
		)
			.. laneTail
			.. GlyphLeave.PosTail(tower)
	)
end
-- A pathed lane walk of the hold fell back toward the tower (LaneTowerRules.GlyphPathFell, #297 item 30, game 322
-- t=2157-2161: Invoker's and Magnus's lane-path from the Dire top T2 ran 815 -> 658 and 754 -> 658, and ExitDirect
-- re-picked the same path after the latching dip). The rest of the hold walks no path (hold.noPath,
-- GlyphLeave.PathBanned) and re-picks at once, not after the 1 s repath throttle, by the direct move (stalls 2):
-- glyph-leave-repath why=path-fell ... fell=deep|turn chordMin= low= peak= (once per hold). glyph-leave-end adds
-- pathFell=.
function GlyphLeave.PathFell(hold, tower, dist, fell, now)
	local track = hold.pathTrack or {}
	hold.noPath = true
	hold.pathFell = fell
	hold.pathFellTail = string.format(
		" fell=%s chordMin=%d low=%d peak=%d",
		fell,
		math.floor(track.chordMin or -1),
		math.floor(track.low or dist),
		math.floor(track.peak or dist)
	)
	hold.pathTrack = nil
	hold.fallback, hold.fallbackGoal, hold.fallbackMin = nil, nil, nil
	hold.fallbackPathed = false
	hold.directGoal = nil
	hold.progress = nil
	hold.stalls = math.max(hold.stalls or 0, 2)
	hold.repathAt = now
	GlyphLeave.Repath(hold, tower, dist, "path-fell")
end
-- The spots of the bot and the tower as " bx= by= tx= ty=" (#297 Q52: which way the walk-outs at an enemy T2 go).
-- x, y (optional): the bot's spot instead of its location now; tx, ty: the tower's when the handle is gone.
function GlyphLeave.PosTail(tower, x, y, tx, ty)
	if x == nil then
		local here = bot:GetLocation()
		x, y = here.x, here.y
	end
	if tower ~= nil and not tower:IsNull() then
		local towerLoc = tower:GetLocation()
		tx, ty = towerLoc.x, towerLoc.y
	end
	return string.format(
		" bx=%d by=%d tx=%d ty=%d",
		math.floor(x),
		math.floor(y),
		math.floor(tx or 0),
		math.floor(ty or 0)
	)
end
-- why=finish stays on the kill, why=zone walks out of the reach, why=target walks off an attack into it. target= is
-- what the bot attacks (GlyphLeave.TargetKind: hero | creep | none; "-" on a hold line). tower (optional): adds the
-- spots (GlyphLeave.PosTail).
function GlyphLeave.Log(why, dist, reach, targetKind, tower)
	local now = DotaTime()
	if why == bot._glyphLeaveWhy and now - (bot._glyphLeaveLogAt or -99) < 3 then
		return
	end
	bot._glyphLeaveWhy = why
	bot._glyphLeaveLogAt = now
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave why=%s mode=%s dist=%d reach=%d target=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			StuckModeName(bot:GetActiveMode()),
			math.floor(dist),
			math.floor(reach),
			targetKind or "-"
		) .. (tower ~= nil and GlyphLeave.PosTail(tower) or "")
	)
end
-- A return of Usage.LeaveGlyphedTower before the hold's think (invulnerable, glyph-fight, disabled): the next hold
-- think names it as the reason of a fall (LaneTowerRules.GlyphRefallWhy).
function GlyphLeave.MarkSkip(why)
	if bot._glyphLeaveHold ~= nil then
		bot._glyphLeaveHold.skipWhy = why
	end
end
-- [SHy-AGGRO] glyph-leave-skip why=taunted by=winters_curse|berserkers_call|duel dist= reach= hp= mode=: a walk-out
-- held while the bot is made to attack (LaneTowerRules.GlyphTauntBy, #297 item 28). Once per hold and taunt (a new
-- by=, or 3 s after the last taunted think).
function GlyphLeave.LogTaunted(hold, tauntBy)
	local now = DotaTime()
	local fresh = hold.tauntBy ~= tauntBy or now - (hold.tauntAt or -99) >= 3
	hold.tauntBy = tauntBy
	hold.tauntAt = now
	if not fresh then
		return
	end
	local tower = hold.tower
	local dist = hold.lastDist or 0
	if tower ~= nil and not tower:IsNull() then
		dist = GetUnitToUnitDistance(bot, tower)
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave-skip why=taunted by=%s dist=%d reach=%d hp=%.2f mode=%s tower=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			tauntBy,
			math.floor(dist),
			math.floor(hold.reach or 0),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			tostring(hold.towerName)
		)
	)
end
-- The reason the walk-out at this tower (short name, "badguys_tower2_mid") lets another decision have the bot, or nil
-- (LaneTowerRules.GlyphWalkoutYield): a tower dive there (bot._towerDive, tower_dive.lua; its Settle in the retreat
-- mode's think ends a stale one), or Io's Tether. Asked only with a walk-out held or about to start. tower / reach: the
-- walk-out's tower handle and reach. The Tether holds Io only while the tethered ally (bot.stateTetheredHero) is in the
-- reach and not walking out of this Glyph itself (its bot._glyphLeaveHold, LaneTowerRules.GlyphAllyLeaves); the end is
-- latched for the Glyph (bot._glyphTetherStop) and printed once (GlyphLeave.TetherStopLog).
function GlyphLeave.OverrideWhy(towerName, tower, reach)
	local dive = bot._towerDive
	local diveTower = dive ~= nil and dive.tower or nil
	local tethered = botName == "npc_dota_hero_wisp" and bot:HasModifier("modifier_wisp_tether")
	if not tethered then
		return LaneTowerRules.GlyphWalkoutYield(diveTower, towerName, false)
	end
	local now = DotaTime()
	local ally = bot.stateTetheredHero
	local allyOk = Fu.IsValidHero(ally)
	local allyId = allyOk and ally:GetPlayerID() or nil
	local latch = bot._glyphTetherStop
	if latch ~= nil and (latch.tower ~= towerName or latch.allyId ~= allyId or now > latch.untilAt) then
		bot._glyphTetherStop = nil
		latch = nil
	end
	local allyLeaves, allyDist = false, nil
	local towerOk = tower ~= nil and not tower:IsNull()
	if allyOk and towerOk then
		allyDist = GetUnitToUnitDistance(ally, tower)
		local hold = ally._glyphLeaveHold
		if hold ~= nil then
			allyLeaves =
				LaneTowerRules.GlyphAllyLeaves(hold.towerName, towerName, hold.liveAt, hold.yieldAt, now, hold.lastAct)
		end
	end
	local why, stop = LaneTowerRules.GlyphWalkoutYield(
		diveTower,
		towerName,
		true,
		allyLeaves,
		allyDist,
		reach,
		latch ~= nil and latch.stop or nil
	)
	if stop ~= nil and latch == nil then
		bot._glyphTetherStop = {
			tower = towerName,
			allyId = allyId,
			stop = stop,
			untilAt = now + (towerOk and GlyphLeave.Remaining(tower) or 0),
		}
		GlyphLeave.TetherStopLog(
			stop,
			towerName,
			towerOk and GetUnitToUnitDistance(bot, tower) or 0,
			reach,
			allyDist,
			ally
		)
	end
	return why, stop
end
-- [SHy-GLYPH] walkout-yield-stop why=tether stop=ally-leaves|ally-out tower= dist= reach= allyAt= hp= mode= with=
-- held=yes|no: Io's Tether no longer holds the walk-out at this Glyph (GlyphLeave.OverrideWhy). allyAt= the tethered
-- ally's distance to the tower (-1: not read). It is not named allyDist= like walkout-yield's: a verify pattern for
-- `walkout-yield why=tether` also matches this line (game 439 t=1324: the stop's allyDist=1216, an ally walking out
-- past the reach, failed the yield's allyDist<=reach check; #297 item 55). Once per Glyph and ally
-- (the latch), so at most one line per Glyph. It starts the same 10 s watch as a yield (GlyphLeave.YieldResult), named
-- why=tether-stop: walkout-yield-result says whether Io (died=) and the ally (withDied=) lived after walking out.
function GlyphLeave.TetherStopLog(stop, towerName, dist, reach, allyDist, ally)
	if bot._glyphYieldWatch == nil then
		local allyId = Fu.IsValidHero(ally) and ally:GetPlayerID() or nil
		bot._glyphYieldWatch = {
			why = "tether-stop",
			at = DotaTime(),
			tower = towerName,
			with = Fu.IsValidHero(ally) and (string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")) or "-",
			withId = allyId,
			deaths = GlyphLeave.DeathsOf(bot:GetPlayerID()),
			withDeaths = GlyphLeave.DeathsOf(allyId),
		}
	end
	pcall(
		print,
		string.format(
			"[SHy-GLYPH] t=%.0f %s walkout-yield-stop why=tether stop=%s tower=%s dist=%d reach=%d allyAt=%d hp=%.2f mode=%s with=%s held=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			stop,
			tostring(towerName),
			math.floor(dist or 0),
			math.floor(reach or 0),
			math.floor(allyDist or -1),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			Fu.IsValidHero(ally) and (string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")) or "-",
			bot._glyphLeaveHold ~= nil and "yes" or "no"
		)
	)
end
-- A player's death count (GetHeroDeaths), or nil when it cannot be read.
function GlyphLeave.DeathsOf(playerId)
	if playerId == nil then
		return nil
	end
	local ok, deaths = pcall(GetHeroDeaths, playerId)
	return ok and type(deaths) == "number" and deaths or nil
end
-- [SHy-GLYPH] walkout-yield why=dive|tether tower= dist= reach= hp= mode= with= (the dive's target, or the ally Io's
-- Tether holds; - when unknown) held=yes|no (a walk-out was running, or one was about to start): once per episode (a new
-- why, or 3 s after the last yield think). The first one starts a watch that GlyphLeave.YieldResult closes 10 s later.
-- No move is given: the mode's (or the Tether's) order stands. A running walk-out names the skip (refallWhy=dive|tether).
-- allyDist= the tethered ally's distance to the tower (why=tether; -1 for a dive or an ally that cannot be read): a
-- Tether yield needs it inside reach= (GlyphLeave.OverrideWhy).
function GlyphLeave.Yield(why, towerName, dist, reach, tower)
	local now = DotaTime()
	if bot._glyphLeaveHold ~= nil then
		bot._glyphLeaveHold.yieldAt = now
		GlyphLeave.MarkSkip(why)
	end
	-- The closest this bot came to the tower on the watched yield's thinks (minDist= / diedIn= on walkout-yield-result).
	local watching = bot._glyphYieldWatch
	if watching ~= nil and watching.why == why and type(dist) == "number" then
		watching.minDist = math.min(watching.minDist or dist, dist)
	end
	local last = bot._glyphYieldLast
	if last ~= nil and last.why == why and now - last.at < 3 then
		last.at = now
		return
	end
	bot._glyphYieldLast = { why = why, at = now }
	local withId, withName = nil, "-"
	local allyDist = -1
	if why == "dive" and bot._towerDive ~= nil then
		withId, withName = bot._towerDive.pid, bot._towerDive.name
	elseif why == "tether" and Fu.IsValidHero(bot.stateTetheredHero) then
		withId = bot.stateTetheredHero:GetPlayerID()
		withName = (string.gsub(bot.stateTetheredHero:GetUnitName(), "npc_dota_hero_", ""))
		if tower ~= nil and not tower:IsNull() then
			allyDist = GetUnitToUnitDistance(bot.stateTetheredHero, tower)
		end
	end
	if bot._glyphYieldWatch == nil then
		bot._glyphYieldWatch = {
			why = why,
			at = now,
			tower = towerName,
			with = withName,
			withId = withId,
			deaths = GlyphLeave.DeathsOf(bot:GetPlayerID()),
			withDeaths = GlyphLeave.DeathsOf(withId),
			minDist = type(dist) == "number" and dist or nil,
			reach = reach,
		}
	end
	pcall(
		print,
		string.format(
			"[SHy-GLYPH] t=%.0f %s walkout-yield why=%s tower=%s dist=%d reach=%d hp=%.2f mode=%s with=%s held=%s allyDist=%d",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			tostring(towerName),
			math.floor(dist or 0),
			math.floor(reach or 0),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			withName,
			bot._glyphLeaveHold ~= nil and "yes" or "no",
			math.floor(allyDist)
		)
	)
end
-- [SHy-GLYPH] walkout-yield-result why= at= (the yield's time) tower= died=yes|no (this bot: the diver, or Io)
-- with= withDied=yes|no|- (the dive's target: the kill; the tethered ally: the save) late= (seconds past the 10 s: the
-- item think does not run while the bot is dead, so the deaths are counted, not read alive). minDist= the closest this
-- bot came to the tower on the yield's thinks (-1: none, e.g. a tether-stop watch), reach=, diedIn=yes|no|- (a death
-- after a yield think inside the reach, LaneTowerRules.GlyphYieldDiedIn; #297 item 53). Once per watch.
function GlyphLeave.YieldResult()
	local watch = bot._glyphYieldWatch
	if watch == nil or DotaTime() - watch.at < 10 then
		return
	end
	bot._glyphYieldWatch = nil
	local function Died(before, playerId)
		local count = GlyphLeave.DeathsOf(playerId)
		if before == nil or count == nil then
			return "-"
		end
		return count > before and "yes" or "no"
	end
	local died = Died(watch.deaths, bot:GetPlayerID())
	pcall(
		print,
		string.format(
			"[SHy-GLYPH] t=%.0f %s walkout-yield-result why=%s at=%.0f tower=%s died=%s with=%s withDied=%s late=%.1f minDist=%d reach=%d diedIn=%s",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			watch.why,
			watch.at,
			tostring(watch.tower),
			died,
			watch.with,
			Died(watch.withDeaths, watch.withId),
			DotaTime() - watch.at - 10,
			math.floor(watch.minDist or -1),
			math.floor(watch.reach or 0),
			LaneTowerRules.GlyphYieldDiedIn(died, watch.minDist, watch.reach)
		)
	)
end
-- The fall back toward the tower after a latch (#297 item 25). refall= on glyph-leave-end: the deepest fall from the
-- farthest point since the latching dip (latchPeak), as before. latchMin: the closest dist once the bot has been past
-- the reach at or after the latch (latchGap= on glyph-leave-end; a latch inside the reach, game 111's dip at 461, is
-- not a walk back in until the bot got out first). Each fall from a new peak takes its reason and gap= from the think
-- it began on (renamed while it deepens, LaneTowerRules.GlyphRefallUpdate); once it passes GLYPH_REFALL_LOG, one
-- [SHy-AGGRO] glyph-leave-refall line (at most one per second) says who had the bot, and one more at every further
-- GLYPH_REFALL_STEP. Games 114-115: Phantom Lancer 61, Ogre Magi 45, Axe 144 on latch=yes ends, each still 44-300
-- outside the reach.
function GlyphLeave.TrackRefall(hold, dist, now, latching)
	local gap = hold.ranAt ~= nil and now - hold.ranAt or 0
	hold.ranAt = now
	local skipWhy = hold.skipWhy
	hold.skipWhy = nil
	-- The bot's move since the last hold think (#297 item 28, LaneTowerRules.GlyphRefallMover): from that think's
	-- spot to this one's (hold.lastX / lastY, read on this think for the end line's bx= by=). No new API call.
	local prevX, prevY = hold.refallX, hold.refallY
	hold.refallX, hold.refallY = hold.lastX, hold.lastY
	if hold.latchPeak == nil then
		if latching then
			hold.latchPeak = dist
			hold.latchSeed = dist
			if dist > (hold.reach or 0) then
				hold.latchMin = dist
			end
		end
		return
	end
	if dist > hold.latchSeed then
		hold.latchRose = true
	end
	-- While a retreat is let go (hold.retreatReleased, item 24) the retreat has the bot: its closest dist goes to relMin
	-- (relGap= on glyph-leave-end), not to latchMin (game 258 t=1076-1078: Primal Beast's released retreat, no path past
	-- the Radiant mid T1, walked 30 into the reach and the hold's latchGap read -30).
	-- lastAct "released": the stay goal let a retreating bot go on the last think (Usage.LeaveGlyphedTower).
	if hold.retreatReleased == true or hold.lastAct == "released" then
		if hold.latchMin ~= nil or dist > (hold.reach or 0) then
			hold.relMin = math.min(hold.relMin or dist, dist)
		end
	elseif hold.latchMin ~= nil or dist > (hold.reach or 0) then
		hold.latchMin = math.min(hold.latchMin or dist, dist)
	end
	-- A lane walk's own chord (GlyphLeave.LaneFallback) dips on purpose: not a fall back (LaneTowerRules.GlyphFallbackDip).
	if hold.fallback ~= nil and LaneTowerRules.GlyphFallbackDip(hold.fallbackMin, dist, hold.fallbackOut) then
		hold.latchPeak = math.max(hold.latchPeak, dist)
		return
	end
	local fall = hold.latchPeak - dist
	-- A release that starts on this think counts at once (game 258 t=1076: the refall line said released=yes why=turn,
	-- the last act still being the hold's walk).
	local lastAct = hold.retreatReleased == true and "released" or hold.lastAct
	-- What moved the bot on a fall after the hold's own walk (game 327 t=3455-3456: Sniper's hold sent him due south
	-- and he went about 520 north while the label said walk): against the straight move's heading is "override",
	-- faster than he walks is "shove". The heading test only for a straight move (an engine path may bend away from
	-- it). Read only while falling: one move-speed read per think.
	local mover, moveCos, movePace = nil, nil, nil
	if fall > 0 and lastAct == "walk" and prevX ~= nil and prevY ~= nil and hold.lastX ~= nil and hold.lastY ~= nil then
		local sent = hold.sentDirect == true and hold.sentGoal or nil
		mover, moveCos, movePace = LaneTowerRules.GlyphRefallMover({
			moveX = hold.lastX - prevX,
			moveY = hold.lastY - prevY,
			goalX = sent ~= nil and sent.x - prevX or nil,
			goalY = sent ~= nil and sent.y - prevY or nil,
			secs = gap,
			speed = bot:GetCurrentMovementSpeed(),
		})
	end
	local nowWhy = LaneTowerRules.GlyphRefallWhy(skipWhy, gap, hold.latchRose, lastAct, fall, mover)
	if fall > 0 and hold.fallFrom ~= hold.latchPeak then
		hold.fallFrom = hold.latchPeak
		hold.fallWhy = nowWhy
		hold.fallGap = gap
		hold.fallLogged = false
		hold.fallStep = 0
		hold.fallDeep = fall
	elseif fall > 0 and fall > (hold.fallDeep or 0) then
		-- The same fall going deeper: a return before the hold's think on this think names it, and a "turn" past
		-- GLYPH_REFALL_TURN takes the hold's last act (game 120: Techies' turn of 36 went on to 311).
		local skipped = skipWhy ~= nil or gap > LaneTowerRules.GLYPH_REFALL_GAP
		local why = LaneTowerRules.GlyphRefallUpdate(hold.fallWhy, nowWhy, skipped)
		if why ~= hold.fallWhy then
			hold.fallWhy = why
			hold.fallGap = gap
		end
		hold.fallDeep = fall
	end
	if fall > (hold.refall or 0) then
		hold.refall = fall
		hold.refallWhy = hold.fallWhy
	end
	-- The first line once the fall passes GLYPH_REFALL_LOG (at most one per second), then one more each time it passes
	-- another GLYPH_REFALL_STEP (game 120: the lines said 36 / 33 and stopped, the end lines said 311 / 178). act= is
	-- the bot's current action type (GetCurrentActionType), pick= the walk-out goal's kind (GlyphLeave.ClearGoal).
	local step = math.floor(fall / LaneTowerRules.GLYPH_REFALL_STEP)
	local firstLine = fall > LaneTowerRules.GLYPH_REFALL_LOG
		and not hold.fallLogged
		and now - (hold.refallLogAt or -99) >= 1
	local stepLine = hold.fallLogged == true and step > (hold.fallStep or 0)
	if firstLine or stepLine then
		hold.fallLogged = true
		hold.fallStep = step
		hold.refallLogAt = now
		local okAct, actionType = pcall(function()
			return bot:GetCurrentActionType()
		end)
		pcall(
			print,
			string.format(
				"[SHy-AGGRO] t=%.0f %s glyph-leave-refall why=%s fall=%d dist=%d peak=%d reach=%d gap=%.2f hp=%.2f mode=%s released=%s act=%s pick=%s mover=%s heading=%s pace=%s",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				tostring(hold.fallWhy),
				math.floor(fall),
				math.floor(dist),
				math.floor(hold.latchPeak),
				math.floor(hold.reach or 0),
				hold.fallGap or gap,
				Fu.GetHP(bot),
				StuckModeName(bot:GetActiveMode()),
				hold.retreatReleased == true and "yes" or "no",
				okAct and tostring(actionType) or "-",
				tostring(hold.pick or "-"),
				tostring(mover or "-"),
				moveCos ~= nil and string.format("%.2f", moveCos) or "-",
				movePace ~= nil and tostring(math.floor(movePace)) or "-"
			)
		)
	end
	hold.latchPeak = math.max(hold.latchPeak, dist)
end
-- Ends the walk-out hold (bot._glyphLeaveHold). Line: [SHy-AGGRO] glyph-leave-end why=glyph-ended|fell|far|push|death
-- held= fromDist= maxDist= backIn= (walks back inside the reach during the hold) reach= mode= (where it started)
-- home= (the last goal's kind: lane | fountain | away). On why=death, held= runs to the hold's last live think
-- (hold.liveAt), not to the respawn. A latched hold adds latchGap= (closest dist after the latch minus the reach: under
-- 0 is a walk back inside the reach) and refallWhy= (the reason of the deepest refall, LaneTowerRules.GlyphRefallWhy);
-- relGap= when a released retreat had the bot after the latch (that part is left out of latchGap=).
function GlyphLeave.EndHold(why, dist)
	local hold = bot._glyphLeaveHold
	bot._glyphLeaveHold = nil
	if hold == nil then
		return
	end
	local endAt = why == "death" and hold.liveAt or DotaTime()
	local latchGap = LaneTowerRules.GlyphLatchGap(hold.latchMin, hold.reach)
	-- refallWhy= on every latched end; latchGap= only when the bot got past the reach after the latch (a verify rule
	-- reads latchGap as a number). Game 120: Viper latched at 713, inside the reach 868, and his end line had neither.
	local latchTail = ""
	if hold.dipped == true then
		if latchGap ~= nil then
			latchTail = string.format(" latchGap=%d", math.floor(latchGap))
		end
		latchTail = latchTail .. " refallWhy=" .. tostring(hold.refallWhy or "-")
		-- relGap=: the same gap while a released retreat had the bot (GlyphLeave.TrackRefall's relMin).
		local relGap = LaneTowerRules.GlyphLatchGap(hold.relMin, hold.reach)
		if relGap ~= nil then
			latchTail = latchTail .. string.format(" relGap=%d", math.floor(relGap))
		end
	end
	-- pathFell=: a pathed walk of this hold led back toward the tower and was dropped (GlyphLeave.PathFell).
	if hold.pathFell ~= nil then
		latchTail = latchTail .. " pathFell=" .. tostring(hold.pathFell)
	end
	-- #297 Q52: stayIn= (thinks a stay held the bot inside the reach: 0 when the rule works), switches= (escape
	-- picks), escMissed= (re-picks inside the reach with no escape candidate), escOut=yes|dead|short|no (after the
	-- first escape pick the bot got past the reach, else why not: LaneTowerRules.GlyphEscOut, item 33) and the spots
	-- (bx= by=: the last live spot; tx= ty=).
	latchTail = latchTail
		.. string.format(
			" stayIn=%d switches=%d escMissed=%d",
			hold.stayIn or 0,
			hold.escSwitches or 0,
			hold.escMissed or 0
		)
	if (hold.escSwitches or 0) > 0 then
		local escOut = LaneTowerRules.GlyphEscOut(
			why,
			math.max(hold.escMax or 0, hold.escFrom or 0),
			hold.reach,
			hold.escAt ~= nil and endAt - hold.escAt or nil,
			hold.escFrom,
			why ~= "death" and bot:GetCurrentMovementSpeed() or nil
		)
		latchTail = latchTail .. " escOut=" .. escOut
		-- The last escape pick's planned dip and walk (decision D10).
		latchTail = latchTail
			.. string.format(" planDip=%d walk=%s", hold.escPlanDip or 0, tostring(hold.escWalk or "-"))
		-- straight=: the straight steps of this hold (decision D10b), only when there was one (a verify pattern
		-- selects those ends by the field).
		if (hold.escStraight or 0) > 0 then
			latchTail = latchTail .. string.format(" straight=%d", hold.escStraight)
		end
	end
	local endX, endY = hold.lastX, hold.lastY
	if why ~= "death" or endX == nil then
		local here = bot:GetLocation()
		endX, endY = here.x, here.y
	end
	latchTail = latchTail .. GlyphLeave.PosTail(hold.tower, endX, endY, hold.tx, hold.ty)
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s glyph-leave-end why=%s held=%.1f fromDist=%d dist=%d maxDist=%d backIn=%d reach=%d mode=%s stalls=%d home=%s hp=%.2f latch=%s refall=%d",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			endAt - (hold.start or endAt),
			math.floor(hold.fromDist or 0),
			math.floor(dist or hold.lastDist or 0),
			math.floor(hold.maxDist or 0),
			hold.backIn or 0,
			math.floor(hold.reach or 0),
			tostring(hold.mode),
			hold.stalls or 0,
			tostring(hold.home),
			Fu.GetHP(bot),
			hold.dipped == true and "yes" or "no",
			math.floor(hold.refall or 0)
		) .. latchTail
	)
end
-- Outside push mode, walk out of a Glyphed enemy tower (#12, game 092: tower-deflect-skip why=glyph ran in attack
-- mode and the heroes stayed; the walk-out exists only in push). Do not attack a unit standing inside that tower's
-- reach unless that unit dies before the bot (LaneTowerRules.GlyphLeave). Runs from the item think, which the engine
-- calls before the mode's Think (docs/TICK_AND_PERFORMANCE.md). One [SHy-AGGRO] glyph-leave per entry into the reach,
-- and not again for 3s. Push mode is left alone (its own Think walks out), except a walk-out it keeps
-- (LaneTowerRules.GlyphHoldKeepInPush): then push's Glyph wait yields to it (hold.moveAt, PushRules.GlyphWaitYield).
function Usage.LeaveGlyphedTower()
	GlyphLeave.YieldResult()
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	-- A hold from before a death ends as why=death (game 106: Earth Spirit died at t=996 in a walk-out, and the hold
	-- printed why=fell held=32.5 at t=1025, after his respawn). The item think does not run while the bot is dead, so
	-- the death shows as a higher death count (GetHeroDeaths) than when the hold started.
	if bot._glyphLeaveHold ~= nil then
		local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
		local startDeaths = bot._glyphLeaveHold.deaths
		if okDeaths and type(deaths) == "number" and type(startDeaths) == "number" and deaths > startDeaths then
			GlyphLeave.EndHold("death")
		end
	end
	if bot._glyphLeaveHold ~= nil and bot:IsAlive() then
		bot._glyphLeaveHold.liveAt = DotaTime()
		-- The last live spot, for glyph-leave-end bx= by= (a death line prints after the respawn).
		local liveLoc = bot:GetLocation()
		bot._glyphLeaveHold.lastX, bot._glyphLeaveHold.lastY = liveLoc.x, liveLoc.y
	end
	-- A running walk-out lets a tower dive at its tower or Io's Tether have the bot (LaneTowerRules.GlyphWalkoutYield):
	-- no move on this think. Before the push check: a diver can be in a push mode (game 278 t=1597, Sniper in
	-- push_tower_mid right after the kill), and a push think may end the hold (why=push).
	local yieldHold = bot._glyphLeaveHold
	if yieldHold ~= nil and bot:IsAlive() then
		local yieldWhy = GlyphLeave.OverrideWhy(yieldHold.towerName, yieldHold.tower, yieldHold.reach)
		if yieldWhy ~= nil then
			local yieldTower = yieldHold.tower
			local yieldDist = yieldHold.lastDist
			if yieldTower ~= nil and not yieldTower:IsNull() then
				yieldDist = GetUnitToUnitDistance(bot, yieldTower)
			end
			-- A Tether has no duration: the hold still ends with its Glyph (or its tower), not when the yield ends, so
			-- held= stays the Glyph's time.
			if yieldTower == nil or yieldTower:IsNull() or not yieldTower:IsAlive() then
				GlyphLeave.EndHold("fell", yieldDist)
			elseif DotaTime() > (yieldHold.untilAt or 0) then
				GlyphLeave.EndHold("glyph-ended", yieldDist)
			else
				GlyphLeave.Yield(yieldWhy, yieldHold.towerName, yieldDist, yieldHold.reach, yieldTower)
			end
			return false
		end
	end
	local pushing = Fu.IsPushing(bot)
	-- Push walks out on its own. Drop a leave started in another mode so the next one logs. Under 40% HP a walk-out
	-- that is running keeps going (LaneTowerRules.GlyphHoldKeepInPush, game 104 t=947 Earth Spirit). Game 111: also
	-- keep until maxDist has been past the reach, and while a latched walk-out is under its peak (refall 76-634).
	-- underPeak is from this think's dist (not the previous stamp): a fall on the same think as the push would
	-- otherwise end the hold before the walk resumes (Earth Spirit t=1154 999→813).
	if pushing then
		local keepHold = bot._glyphLeaveHold
		local underNow = false
		if keepHold ~= nil then
			local towerNow = keepHold.tower
			if towerNow ~= nil and not towerNow:IsNull() and towerNow:IsAlive() then
				underNow = LaneTowerRules.GlyphHoldDipped(keepHold.maxDist, GetUnitToUnitDistance(bot, towerNow))
			else
				underNow = keepHold.underPeak == true
			end
		end
		local keep = keepHold ~= nil
			and LaneTowerRules.GlyphHoldKeepInPush(
				Fu.GetHP(bot),
				keepHold.maxDist,
				keepHold.reach,
				underNow,
				keepHold.dipped
			)
		if keepHold == nil or not keep then
			GlyphLeave.EndHold("push")
			return false
		end
	end
	if not bot:IsAlive() then
		GlyphLeave.EndHold("death")
		return false
	end
	if bot:IsInvulnerable() then
		GlyphLeave.MarkSkip("invulnerable")
		return false
	end
	-- #322 (push.lua GlyphWaitThink glyph-fight) stamps the Glyph's time left while it fights under a tier 1.
	if (bot._glyphFightUntil or -1) > DotaTime() and Fu.GetHP(bot) >= 0.5 then
		GlyphLeave.MarkSkip("glyph-fight")
		return false
	end
	if bot:IsStunned() or bot:IsRooted() or bot:IsHexed() or bot:IsChanneling() then
		GlyphLeave.MarkSkip("disabled")
		return false
	end
	-- A forced attack (Winter's Curse on an ally, Berserker's Call, Duel) during a walk-out: the bot does not obey a move,
	-- so none is given, and the fall it makes names itself refallWhy=taunted (#297 item 28, headless 423 t=4555-4561:
	-- Underlord pulled from 939 to 630 to hit the cursed Naga Siren, counted as the walk-out's own walk). Read only
	-- with a walk-out held: three modifier reads on those thinks.
	if bot._glyphLeaveHold ~= nil then
		local tauntBy = LaneTowerRules.GlyphTauntBy(function(name)
			return bot:HasModifier(name)
		end)
		if tauntBy ~= nil then
			-- The stall window starts over: standing under the taunt is not a stalled walk (no re-pick on the first
			-- think after it).
			bot._glyphLeaveHold.progress = nil
			GlyphLeave.MarkSkip("taunted")
			GlyphLeave.LogTaunted(bot._glyphLeaveHold, tauntBy)
			return false
		end
	end
	-- A walk-out that started holds for the Glyph's duration in every mode (LaneTowerRules.GlyphLeaveHold, game 100
	-- t=703-706: farm withdraw and evasive mode walked Sniper back in): inside, the same stand-off spot; outside, the
	-- mode acts until it walks the bot back in. Game 108 t=1074-1076: a HasModifier flicker ended the hold
	-- (glyph-ended) while the Glyph was still up, then a new leave started closer in; and an "out" think fell through
	-- into a why=target leave that let dist fall (968 -> 815) before glyph-leave-end.
	local hold = bot._glyphLeaveHold
	if hold ~= nil then
		local tower = hold.tower
		if tower == nil or tower:IsNull() or not tower:IsAlive() then
			GlyphLeave.EndHold("fell")
		else
			local dist = GetUnitToUnitDistance(bot, tower)
			local now = DotaTime()
			local glyphed = tower:HasModifier("modifier_fountain_glyph")
			if glyphed then
				hold.untilAt = now + GlyphLeave.Remaining(tower)
			end
			local state = LaneTowerRules.GlyphLeaveHold(glyphed, dist, hold.reach, hold.untilAt, now)
			-- Outside the zone the mode may act, but a dip under the peak takes the walk over (game 108), and once a
			-- walk-out has dipped it keeps the walk until the Glyph ends (LaneTowerRules.GlyphHoldLatch, game 110
			-- Sniper: the laning mode walked him back in each time dist recovered). A dip counts once per episode
			-- (LaneTowerRules.GlyphHoldNewDip, game 110 Death Prophet n=2..9 in a second; game 109 Viper n=18).
			local underPeak = LaneTowerRules.GlyphHoldDipped(hold.maxDist, dist)
			local newDip =
				LaneTowerRules.GlyphHoldNewDip(hold.underPeak, hold.lastDist, hold.maxDist, dist, hold.dipPeak)
			-- A lane walk's own chord (GlyphLeave.LaneFallback) dips toward the tower at first: that is the walk, not a
			-- walk back in (LaneTowerRules.GlyphFallbackDip). A deeper dip still counts.
			if hold.fallback ~= nil and dist > (hold.reach or 0) then
				hold.fallbackOut = true
			end
			if
				newDip
				and hold.fallback ~= nil
				and LaneTowerRules.GlyphFallbackDip(hold.fallbackMin, dist, hold.fallbackOut)
			then
				newDip = false
			end
			hold.underPeak = underPeak
			-- Inside the reach the spot is never held (#297 Q52). A stay picked past the reach with the bot back
			-- inside (fell-in), or an escape step reached while still inside (arrived: the short lane steps end inside
			-- it, and a dipped bot at its goal gets no stall check): the next escape pick, at once.
			-- stayIn= on glyph-leave-end counts the thinks a stay still held inside the reach (no escape pick; a retreat
			-- drops the stay below, as before).
			if dist <= (hold.reach or 0) and not newDip then
				local escWhy = nil
				if hold.fallback == "stay" then
					if not (Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT) then
						escWhy = "fell-in"
					end
				elseif
					hold.fallback == "escape"
					and hold.fallbackGoal ~= nil
					and GetUnitToLocationDistance(bot, hold.fallbackGoal) <= LaneTowerRules.GLYPH_GOAL_NEAR
				then
					escWhy = "arrived"
				end
				if escWhy ~= nil then
					local escGoal = GlyphLeave.Escape(hold, tower, hold.reach, dist, escWhy)
					if escGoal ~= nil then
						hold.directGoal = nil
						GlyphLeave.NoteGoal(hold, escGoal)
						hold.home = "escape"
					else
						hold.escMissed = (hold.escMissed or 0) + 1
						if hold.fallback == "stay" then
							hold.stayIn = (hold.stayIn or 0) + 1
						end
					end
				end
			end
			-- After the first escape pick: the farthest the bot got (escOut= on glyph-leave-end).
			if (hold.escSwitches or 0) > 0 then
				hold.escMax = math.max(hold.escMax or 0, dist)
			end
			-- Standing at a dipped walk-out's goal (no stall check there), and the retreat let go there.
			local goalNow = hold.fallbackGoal or hold.directGoal
			local atGoal = LaneTowerRules.GlyphHoldAtGoal(
				hold.dipped,
				goalNow ~= nil and GetUnitToLocationDistance(bot, goalNow) or nil
			)
			local released = LaneTowerRules.GlyphHoldRelease(
				hold.retreatReleased,
				atGoal,
				Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT
			)
			if released and not hold.retreatReleased then
				GlyphLeave.LogYield("retreat", dist, hold.reach)
			end
			hold.retreatReleased = released
			state = LaneTowerRules.GlyphHoldLatch(state, underPeak, hold.dipped == true or newDip, released)
			GlyphLeave.TrackRefall(hold, dist, now, newDip and state == "walk")
			if state == "walk" then
				if newDip then
					hold.backIn = (hold.backIn or 0) + 1
					hold.dipPeak = hold.maxDist
					hold.dipped = true
					-- The goal moves past the peak at this dip's repath (or now, when the repath waits).
					hold.directGoal = nil
					hold.fallback, hold.fallbackGoal, hold.fallbackMin = nil, nil, nil
				elseif
					hold.fallback == nil
					and LaneTowerRules.GlyphHoldRefreshDirect(hold.dipped, underPeak, hold.lastDist, dist)
				then
					-- Latched and falling again: re-aim ExitDirect from here (game 111 home=away dips).
					hold.directGoal = nil
				end
				hold.lastDist = dist
				hold.maxDist = math.max(hold.maxDist or 0, dist)
				-- A cast point that is running gets to finish (no move order to cancel it), unless the bot is back
				-- under the hold's peak or still inside the reach after a latch: a cast that walks it toward the
				-- tower does not stop the walk-out (game 111 Huskar cast at 1095 → 461). The stall window starts
				-- over, so the cast is not read as a stalled walk.
				if
					LaneTowerRules.GlyphHoldCastYield(hold.dipped, underPeak, dist, hold.reach)
					and not underPeak
					and GlyphLeave.Casting()
				then
					hold.progress = nil
					hold.lastAct = "cast"
					GlyphLeave.LogYield("cast", dist, hold.reach)
					return "yield"
				end
				GlyphLeave.Log(pushing and "push-hold" or "hold", dist, hold.reach, nil, tower)
				-- A retreating bot told to stay (past the reach, no lane walk that stays past it) is let go to its
				-- retreat: standing still with enemies near is worse than Valve's retreat walk. When the retreat takes
				-- it back in (past the stay's own GLYPH_DIP, or inside the reach), the stay goal is dropped and the hold
				-- picks again from where the bot is.
				if hold.fallback == "stay" and (Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT) then
					if dist > hold.reach and LaneTowerRules.GlyphFallbackDip(hold.fallbackMin, dist, false) then
						hold.progress = nil
						hold.lastAct = "released"
						GlyphLeave.LogYield("retreat", dist, hold.reach)
						return false
					end
					hold.fallback, hold.fallbackGoal, hold.fallbackMin = nil, nil, nil
					hold.directGoal = nil
				end
				-- A dipped walk-out standing at its goal stays there: no stall check (standing is not a stall). A new
				-- dip clears the goal, so atGoal is false on that think.
				-- A lane walk that holds its spot (stay) has no stall check either, and a lane walk counts its progress as
				-- the distance to its goal shrinking: along the chord the distance to the tower barely moves at first.
				local stalled = false
				if (atGoal and not newDip) or hold.fallback == "stay" then
					hold.progress = nil
				else
					local metric, metricKind = dist, "tower"
					if hold.fallbackGoal ~= nil then
						metric, metricKind = -GetUnitToLocationDistance(bot, hold.fallbackGoal), "goal"
					end
					if hold.progressKind ~= metricKind then
						hold.progress = nil
					end
					hold.progressKind = metricKind
					hold.progress = hold.progress or {}
					stalled = LaneTowerRules.GlyphHoldStalled(hold.progress, metric, now)
				end
				if (stalled or newDip) and LaneTowerRules.GlyphHoldRepathDue(hold.repathAt, now) then
					hold.repathAt = now
					hold.stalls = (hold.stalls or 0) + 1
					-- A dip must leave on ExitDirect at once (lane AwayPoint can chord in, game 109 Sniper).
					if newDip and hold.stalls < 2 then
						hold.stalls = 2
					end
					GlyphLeave.Repath(hold, tower, dist, newDip and "dip" or "stalled")
				end
				-- A lane walk by the engine's path is judged by the distance it makes (the path cannot be read): one
				-- that leads back toward the tower is dropped for the rest of the hold (GlyphLeave.PathFell, #297
				-- item 30).
				if hold.fallbackPathed and hold.fallbackGoal ~= nil and hold.noPath ~= true then
					hold.pathTrack = hold.pathTrack or { chordMin = hold.fallbackMin }
					local fell = LaneTowerRules.GlyphPathFell(hold.pathTrack, dist)
					if fell ~= nil then
						GlyphLeave.PathFell(hold, tower, dist, fell, now)
					end
				end
				local direct = hold.dipped or underPeak or LaneTowerRules.GlyphHoldMove(hold.stalls) == "direct"
				-- One goal per repath (hold.directGoal), sent again every think so the mode's order does not stand; a
				-- new one only when there is none (a dip whose repath waits for the 1 s throttle, or a latched fall
				-- that cleared it above).
				if direct and hold.fallbackGoal == nil and hold.directGoal == nil then
					GlyphLeave.ResetPick()
					-- In escape mode inside the reach (a dip whose repath waits): the next escape pick, not the old
					-- ladder, which may send the bot down a walk that already stalled (#297 Q52).
					local escGoal = nil
					if GlyphLeave.Escaping(hold, dist) then
						GlyphLeave.EscapeMarkTried(hold, tower)
						escGoal = GlyphLeave.Escape(hold, tower, hold.reach, dist, "dip")
					end
					if escGoal ~= nil then
						GlyphLeave.NoteGoal(hold, escGoal)
						hold.home = "escape"
					else
						hold.directGoal = GlyphLeave.ExitDirect(tower, hold.reach, dist, hold.maxDist)
						GlyphLeave.NoteGoal(hold, hold.directGoal)
					end
				end
				if hold.fallbackGoal ~= nil then
					-- A lane walk (lane-fallback | lane-path | stay) keeps its goal until the next repath: straight
					-- there when that walk is passable, else by the engine's path.
					hold.home = hold.fallback
					hold.sentGoal = hold.fallbackGoal
					-- sentDirect: a straight move went out (the refall's heading test, LaneTowerRules.GlyphRefallMover).
					hold.sentDirect = not hold.fallbackPathed
					if hold.fallbackPathed then
						bot:Action_MoveToLocation(hold.fallbackGoal)
					else
						bot:Action_MoveDirectly(hold.fallbackGoal)
					end
				elseif direct then
					hold.home = "away"
					hold.sentGoal = hold.directGoal
					hold.sentDirect = true
					bot:Action_MoveDirectly(hold.directGoal)
				else
					hold.sentGoal = hold.goal
					hold.sentDirect = false
					bot:Action_MoveToLocation(hold.goal)
				end
				-- The walk-out moved the bot on this think: a push mode's Glyph wait, whose Think runs after this item
				-- think (docs/TICK_AND_PERFORMANCE.md), gives no move while this stamp is fresh (PushRules.GlyphWaitYield;
				-- headless 345 t=2512-2516: both steered Puck under goodguys_tower3_top, refall=288).
				hold.moveAt = now
				-- Standing at the goal, out of the reach: the items and the hero's spells get a look (as on an escape
				-- think), so a latched walk-out does not leave the hero idle for the rest of the Glyph. No attack.
				-- Only once dist is past the reach (game 111: escape inside the reach left maxDist under it).
				if atGoal and not newDip and not underPeak and dist > hold.reach then
					hold.lastAct = "escape"
					GlyphLeave.LogYield("escape", dist, hold.reach)
					return "escape"
				end
				local moved = GlyphLeave.Moved(dist, hold.reach, underPeak)
				hold.lastAct = moved == "escape" and "escape" or "walk"
				return moved
			elseif state == "out" then
				hold.lastDist = dist
				hold.maxDist = math.max(hold.maxDist or 0, dist)
				hold.underPeak = false
				hold.progress = nil
				hold.lastAct = released and "released" or "out"
				-- Do not fall through into a new leave decision: that restarted DW closer in (game 108).
				return false
			else
				GlyphLeave.EndHold(dist > LaneTowerRules.GLYPH_HOLD_FAR and "far" or "glyph-ended", dist)
			end
		end
	end
	if pushing then
		-- The kept walk-out is out of the reach or over: push's own Think acts from here. A kept hold stays (for a
		-- walk back in) until HP is 0.4 or more, when the check at the top ends it.
		return false
	end
	local towers = {}
	for _, tower in pairs(bot:GetNearbyTowers(1200, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() and tower:HasModifier("modifier_fountain_glyph") then
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local reach =
				LaneTowerRules.Reach(okRange and rawRange or nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
			towers[#towers + 1] = {
				tower = tower,
				reach = reach,
				dist = GetUnitToUnitDistance(bot, tower),
			}
		end
	end
	if #towers == 0 then
		return false
	end
	-- The attack target is the unit the shots are for. GetTarget also returns a move goal, so it
	-- counts only inside attack range + 300.
	local target = nil
	local okAttack, attacking = pcall(function()
		return bot:GetAttackTarget()
	end)
	if okAttack and Fu.IsValid(attacking) and attacking ~= bot then
		target = attacking
	end
	if target == nil then
		local okTarget, got = pcall(function()
			return bot:GetTarget()
		end)
		if
			okTarget
			and Fu.IsValid(got)
			and got ~= bot
			and GetUnitToUnitDistance(bot, got) <= bot:GetAttackRange() + 300
		then
			target = got
		end
	end
	local focus, botInZone, targetInReach, diesFirst = nil, false, false, false
	local deepest = nil
	for i = 1, #towers do
		local info = towers[i]
		if LaneTowerRules.InZone(info.dist, info.reach) then
			if deepest == nil or info.dist - info.reach < deepest.dist - deepest.reach then
				deepest = info
			end
		end
	end
	if deepest ~= nil then
		focus = deepest
		botInZone = true
		if target ~= nil and GetUnitToUnitDistance(target, deepest.tower) <= deepest.reach then
			targetInReach = true
			diesFirst = GlyphLeave.TargetDiesFirst(deepest.tower, target)
		end
	elseif target ~= nil then
		for i = 1, #towers do
			local info = towers[i]
			if GetUnitToUnitDistance(target, info.tower) <= info.reach then
				focus = info
				targetInReach = true
				diesFirst = GlyphLeave.TargetDiesFirst(info.tower, target)
				break
			end
		end
	end
	local decision = LaneTowerRules.GlyphLeave(false, botInZone, targetInReach, diesFirst)
	local why = nil
	if decision == "finish" then
		why = "finish"
	elseif decision == "leave" and botInZone then
		why = "zone"
	elseif decision == "leave" then
		why = "target"
	end
	if decision ~= "leave" or focus == nil then
		if why ~= nil and focus ~= nil then
			GlyphLeave.Log(why, focus.dist, focus.reach, GlyphLeave.TargetKind(target), focus.tower)
		end
		return false
	end
	-- A tower dive at this tower or Io's Tether: no walk-out starts (GlyphLeave.OverrideWhy), and no glyph-leave line.
	local focusName = (string.gsub(focus.tower:GetUnitName(), "npc_dota_", ""))
	local startYield = GlyphLeave.OverrideWhy(focusName, focus.tower, focus.reach)
	if startYield ~= nil then
		GlyphLeave.Yield(startYield, focusName, focus.dist, focus.reach, focus.tower)
		return false
	end
	if why ~= nil then
		GlyphLeave.Log(why, focus.dist, focus.reach, GlyphLeave.TargetKind(target), focus.tower)
	end
	-- A cast point that is running gets to finish: the walk-out starts on the next think after it.
	if GlyphLeave.Casting() then
		GlyphLeave.LogYield("cast", focus.dist, focus.reach)
		return "yield"
	end
	local goal = GlyphLeave.StandOff(focus.tower, focus.reach, focus.dist)
	-- Every leave holds for the Glyph's duration (zone or target): a target-only leave with no hold let Sniper's
	-- dist line stand alone (game 108 t=1076 dist=1096) while a later leave printed lower (t=1504 dist=963). The
	-- push's Glyph wait on this tower already stalled (#87's bot._glyphWait, when that code is in the build): this
	-- walk-out starts from its stalls, not from scratch (LaneTowerRules.GlyphHoldSeed, game 104 t=949).
	local wait = bot._glyphWait
	local seed = 0
	if type(wait) == "table" and wait.tower == focus.tower then
		seed = LaneTowerRules.GlyphHoldSeed(type(wait.exit) == "table" and wait.exit.stalled == true, wait.repaths)
	end
	local now = DotaTime()
	local newHold = {
		tower = focus.tower,
		towerName = focusName,
		reach = focus.reach,
		goal = goal,
		start = now,
		untilAt = now + GlyphLeave.Remaining(focus.tower),
		fromDist = focus.dist,
		maxDist = focus.dist,
		lastDist = focus.dist,
		mode = StuckModeName(bot:GetActiveMode()),
		stalls = seed,
		home = GlyphLeave.goalKind,
	}
	local okDeaths, deaths = pcall(GetHeroDeaths, bot:GetPlayerID())
	newHold.deaths = okDeaths and type(deaths) == "number" and deaths or nil
	-- Where the tower stands, for the lines after it falls (bx= by= tx= ty=, #297 Q52).
	local focusLoc = focus.tower:GetLocation()
	newHold.tx, newHold.ty = focusLoc.x, focusLoc.y
	-- The start pick's escape state (GlyphLeave.Escape from StandOff's FountainGuard) moves onto the hold.
	newHold.esc = GlyphLeave.startEsc
	GlyphLeave.startEsc = nil
	-- A first goal that is a lane walk (fountain-away, lane-path, stay, escape) is kept like one (GlyphLeave.NoteGoal).
	GlyphLeave.NoteGoal(newHold, goal)
	-- Every start below sends a move (push's Glyph wait reads the stamp, PushRules.GlyphWaitYield).
	newHold.moveAt = now
	bot._glyphLeaveHold = newHold
	if seed > 0 then
		newHold.repathAt = now
		GlyphLeave.Repath(newHold, focus.tower, focus.dist, "push-stalled")
		if LaneTowerRules.GlyphHoldMove(seed) == "direct" then
			-- The goal Repath kept (hold.directGoal or a lane walk's hold.fallbackGoal), the one the next thinks send.
			if newHold.fallbackGoal ~= nil and newHold.fallbackPathed then
				bot:Action_MoveToLocation(newHold.fallbackGoal)
			else
				bot:Action_MoveDirectly(newHold.fallbackGoal or newHold.directGoal)
			end
			return GlyphLeave.Moved(focus.dist, focus.reach)
		end
		goal = newHold.goal
	end
	-- An escape goal is a straight walk (#297 Q52): no engine path.
	if newHold.fallback == "escape" then
		bot:Action_MoveDirectly(goal)
	else
		bot:Action_MoveToLocation(goal)
	end
	return GlyphLeave.Moved(focus.dist, focus.reach)
end
-- Last stand: a cornered hero casts the big spells its script lists in LastStandSpells
-- ({ name, kind = "none" | "unit" | "point" }) before anything else. Running stops working
-- under heavy slows in a crowd; the spell is worth more than one more step.
-- True when it cast one.
function Usage.LastStand()
	if
		BotBuild ~= nil
		and BotBuild.LastStandSpells ~= nil
		and not Fu.IsNoAbilityIllution(bot)
		and not Fu.CanNotUseAbility(bot)
	then
		local cornered, nearest, foes = AbilityContext.IsCornered(bot)
		if cornered then
			for _, spec in ipairs(BotBuild.LastStandSpells) do
				local ability = bot:GetAbilityByName(spec.name)
				if
					ability ~= nil
					and not ability:IsNull()
					and ability:IsTrained()
					and not ability:IsHidden()
					and ability:IsFullyCastable()
				then
					pcall(
						print,
						string.format(
							"[SHy-CORNERED] t=%.0f %s last-stand %s",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							spec.name
						)
					)
					if spec.kind == "unit" and Fu.IsValidHero(nearest) then
						bot:Action_UseAbilityOnEntity(ability, nearest)
					elseif spec.kind == "point" and foes ~= nil and #foes > 0 then
						bot:Action_UseAbilityOnLocation(ability, Fu.GetCenterOfUnits(foes))
					else
						bot:Action_UseAbility(ability)
					end
					return true
				end
			end
		end
	end
	return false
end
-- After a Glyph walk-out move in retreat mode or under 40% HP (GlyphLeave.Moved "escape", cursor review: the leave
-- returned before these, so a low-HP bot walking out of the multishot used no Force Staff, Blink, BKB, salve or escape
-- spell for up to 7 s): the items, Last Stand and the hero's spells, as the item think runs them. An order they give
-- replaces the walk-out move for this think; the next think moves again (or yields while a cast runs). No channelled
-- item: the walk-out gives no order while the bot channels, so a TP (or Meteor Hammer) started under the multishot
-- would keep it standing there (the retreat TP rules do not look for an enemy tower).
GlyphLeave.CHANNEL_ITEMS = { "item_tpscroll", "item_travel_boots", "item_travel_boots_2", "item_meteor_hammer" }
function Usage.GlyphEscapeOrders()
	if not bot:IsAlive() or not bot:IsHero() or bot:IsIllusion() or not string.find(botName, "hero") then
		return
	end
	if not Fu.IsNoItemIllution(bot) then
		local saved = {}
		for _, name in ipairs(GlyphLeave.CHANNEL_ITEMS) do
			saved[name] = Usage.ConsiderItemDesire[name]
			Usage.ConsiderItemDesire[name] = nil
		end
		pcall(ConsiderItems)
		for name, rule in pairs(saved) do
			Usage.ConsiderItemDesire[name] = rule
		end
	end
	if Usage.LastStand() then
		return
	end
	if BotBuild ~= nil and not Fu.IsNoAbilityIllution(bot) then
		local ok, err = pcall(BotBuild.SkillsComplement)
		if not ok then
			MatchTrace.Event(bot, "error", "SkillsComplement: " .. tostring(err))
		end
	end
end
function Usage.DeflectTowerAggro()
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	local now = DotaTime()
	if not bot:IsAlive() or bot:IsInvulnerable() then
		return false
	end
	for _, tower in pairs(bot:GetNearbyTowers(1000, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:GetAttackTarget() == bot then
			-- A Glyphed tower (#12, game 091 t=1657: Wraith King's deflect inside the bottom T2's multishot ended
			-- still-on-me): the multishot hits 5 more targets, so moving its aggro to a creep does not take it off the
			-- bot. Push mode walks out on its own. Outside push, Usage.LeaveGlyphedTower walks out (game 092: this
			-- skip ran in attack mode and the heroes stayed). At most one line per 3s.
			if tower:HasModifier("modifier_fountain_glyph") then
				if now - (bot._deaggroGlyphLogAt or -99) >= 3 then
					bot._deaggroGlyphLogAt = now
					pcall(
						print,
						string.format(
							"[SHy-AGGRO] t=%.0f %s tower-deflect-skip why=glyph tower=%s dist=%d hp=%.2f mode=%s",
							now,
							(string.gsub(botName, "npc_dota_hero_", "")),
							(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
							GetUnitToUnitDistance(bot, tower),
							Fu.GetHP(bot),
							StuckModeName(bot:GetActiveMode())
						)
					)
				end
				return false
			end
			-- The bot is about to kill its hero target (Usage.DeflectKillSkip): neither the deflect's attack order on a
			-- creep nor a back-off walk-out pulls it off the kill (live game 2026-12-19, Bloodseeker on Warlock).
			if Usage.DeflectKillSkip(tower, false) then
				return false
			end
			-- Every other case deflects (maintainer, 2026-12-05): any HP, any mode, since the order alone moves the
			-- tower's aggro. Kept guards (LaneTowerRules.DeflectGate): 2s between orders; the laning mode's tower-exit
			-- walk is not cancelled by an attack order; and none for 6s after one that left the tower on the bot (game
			-- 034 Phoenix, re-ordered every 2s, 85% to 9% HP). A running walk-out deflects from its own think
			-- (Usage.DeflectDuringWalk, game 122).
			local why = LaneTowerRules.DeflectGate(
				now,
				bot._deaggroAt,
				bot._deaggroFailedAt,
				bot._towerExitUntil ~= nil and now < bot._towerExitUntil
			)
			local creeps = nil
			if why == nil then
				-- Candidates: every one of our lane creeps inside the tower's reach, whatever the bot's attack range,
				-- except a siege creep (never clicked); lower HP, then nearer (Usage.OrderDeflect).
				creeps = Usage.DeflectCreepsInTowerRange(tower)
				local ordered, siegeCount = Usage.OrderDeflect(tower, creeps, nil)
				if ordered then
					return true
				end
				-- Only siege creeps in the tower's reach, or none: no deflect, back off (maintainer, 2026-12-05).
				why = LaneTowerRules.DeflectSkipWhy(0, siegeCount)
				local walkWhy = Usage.BackOffTower(tower, why)
				Usage.LogDeflectSkip(tower, why, creeps, walkWhy)
				return walkWhy == "walk"
			end
			Usage.LogDeflectSkip(tower, why, creeps)
			return false
		end
	end
	return false
end
-- No creep to click while the tower shoots the bot (only siege creeps in its reach, or none): walk out of the tower's
-- reach at once, on the post-switch walk-out (Usage.WalkAfterDeflect, started with no creep wait). why: "siege-only" or
-- "no-creep", logged as from= on the walk line. Not in retreat mode, under 40% HP or while channelling
-- (LaneTowerRules.DeflectWalkYield): the retreat mode walks out on its own, and the escape items, spells and the
-- channel must run. Returns "walk" when the walk-out started, else the yield reason.
function Usage.BackOffTower(tower, why)
	-- A pending deflect result first: its post-switch walk would replace this one.
	Usage.WatchDeflectResult(true)
	local yieldWhy = LaneTowerRules.DeflectWalkYield(Usage.DeflectWalkRetreating(), Fu.GetHP(bot), bot:IsChanneling())
	if yieldWhy ~= nil then
		return yieldWhy
	end
	local now = DotaTime()
	-- A walk-out on this tower just ended stalled (LaneTowerRules.DeflectWalkGiveUp): the mode acts for
	-- DEFLECT_STALL_REST before the next one (logged walk=stalled on the skip line).
	local stallEnd = bot._deaggroStallEnd
	if stallEnd ~= nil and stallEnd.tower == tower and LaneTowerRules.DeflectStallResting(stallEnd.at, now) then
		return "stalled"
	end
	local okRange, rawRange = pcall(tower.GetAttackRange, tower)
	local reach = LaneTowerRules.Reach(okRange and rawRange or nil, tower:GetBoundingRadius(), bot:GetBoundingRadius())
	local dist = GetUnitToUnitDistance(bot, tower)
	bot._deaggroWalk = {
		tower = tower,
		reach = reach,
		untilAt = now + 3,
		fromDist = dist,
		maxDist = dist,
		lastDist = dist,
		startedAt = now,
		waiting = false,
		from = why,
		enemiesAtStart = {},
	}
	-- Re-armed on the same tower right after a stalled walk: keep its stall count, so the move stays straight away
	-- (game 120 t=1480: the 3 s walk timed out inside the reach and the next one started from a pathed move).
	local last = bot._deaggroStall
	if last ~= nil and last.tower == tower then
		bot._deaggroWalk.stalls = LaneTowerRules.DeflectStallSeed(last.stalls, last.at, now)
	end
	if Usage.WalkAfterDeflect(true) then
		return "walk"
	end
	return "none"
end
-- [SHy-AGGRO] tower-deflect-skip: the tower shoots the bot and no deflect is ordered. siege= is the nearest of our siege
-- creeps within 1600 of the bot, inside the tower's reach or not (- when none), creeps= the candidates in its reach.
-- At most one line per 3s per bot. A back-off (why=siege-only|no-creep, Usage.BackOffTower) has its own 3s stamp, so a
-- repeat/failed line does not hide it, and ends in walk=walk (the walk-out started) or the reason it did not
-- (retreat, channel, low-hp, none).
function Usage.LogDeflectSkip(tower, why, creeps, walkWhy)
	local now = DotaTime()
	local stampKey = walkWhy ~= nil and "_deaggroBackOffLogAt" or "_deaggroSkipLogAt"
	if now - (bot[stampKey] or -99) < 3 then
		return
	end
	bot[stampKey] = now
	local siegeDist = nil
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) and LaneTowerRules.DeflectCreepKind(creep:GetUnitName()) == "siege" then
			local creepDist = GetUnitToUnitDistance(bot, creep)
			if siegeDist == nil or creepDist < siegeDist then
				siegeDist = creepDist
			end
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-AGGRO] t=%.0f %s tower-deflect-skip why=%s siege=%s creeps=%d dist=%d hp=%.2f mode=%s%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			why,
			siegeDist ~= nil and tostring(math.floor(siegeDist)) or "-",
			#(creeps or Usage.DeflectCreepsInTowerRange(tower)),
			math.floor(GetUnitToUnitDistance(bot, tower)),
			Fu.GetHP(bot),
			StuckModeName(bot:GetActiveMode()),
			walkWhy ~= nil and (" walk=" .. walkWhy) or ""
		)
	)
end
-- [SHy-HOMEWALK]: a healthy bot (HP 80%+, mana 40%+) closing on its fountain for 4s+ while
-- outside it, after 10:00. Shows the mode and action behind walks home nobody asked for (game
-- 015, 52:20: Medusa walked back to the fountain at full HP after defending the high ground).
-- At most every 15s per bot.
function Usage.LogHomeWalk()
	if DotaTime() < 600 or not bot:IsAlive() then
		bot._homeWalkSince = nil
		return
	end
	local fountainDist = bot:DistanceFromFountain()
	local healthy = Fu.GetHP(bot) >= 0.8 and (bot:GetMaxMana() <= 0 or Fu.GetMP(bot) >= 0.4)
	local closing = bot._homeWalkLast ~= nil and fountainDist < bot._homeWalkLast - 5
	bot._homeWalkLast = fountainDist
	if not healthy or fountainDist < 1200 or fountainDist > 9000 or not closing or Fu.IsRetreating(bot) then
		if not closing then
			bot._homeWalkSince = nil
		end
		return
	end
	bot._homeWalkSince = bot._homeWalkSince or DotaTime()
	if DotaTime() - bot._homeWalkSince < 4 or DotaTime() < (bot._homeWalkLogAt or -999) then
		return
	end
	bot._homeWalkLogAt = DotaTime() + 15
	local loc = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-HOMEWALK] t=%.0f %s mode=%s/%.2f action=%s fountainDist=%d at=%.0f,%.0f hp=%.2f stash=%d courier=%d",
			DotaTime(),
			(string.gsub(botName, "npc_dota_hero_", "")),
			StuckModeName(bot:GetActiveMode()),
			bot:GetActiveModeDesire(),
			tostring(bot:GetCurrentActionType()),
			math.floor(fountainDist),
			loc.x,
			loc.y,
			Fu.GetHP(bot),
			bot:GetStashValue(),
			bot:GetCourierValue()
		)
	)
end
-- A teleport just landed (TP scroll, Teleportation, Boots of Travel...): 1500+ moved in under
-- 1.5s. The "go farm" TPs wait 20s after it: game 020, 6:02-6:08, Nature's Prophet used
-- Teleportation to help top (team roam 1.50), landed, and laning mode TP'd him back to his
-- bottom lane 6s later ("出去发育").
function Usage.TrackTeleportJump()
	-- A respawn moves him to the fountain too: not a teleport.
	if not bot:IsAlive() then
		bot._jumpTrack = nil
		return
	end
	local now = DotaTime()
	local here = bot:GetLocation()
	local last = bot._jumpTrack
	if last ~= nil and now - last.t <= 1.5 and Fu.GetLocationToLocationDistance(last.loc, here) >= 1500 then
		bot._jumpAt = now
		-- #328 (game 132 fix): where a defend TP put the bot against its aim (off= the distance).
		local aim = bot._defendTpLand
		if aim ~= nil and now - aim.at <= 10 then
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-land why=defend tower=%s lane=%s aim=%.0f,%.0f at=%.0f,%.0f off=%.0f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					aim.label,
					aim.lane,
					aim.x,
					aim.y,
					here.x,
					here.y,
					math.sqrt((here.x - aim.x) ^ 2 + (here.y - aim.y) ^ 2)
				)
			)
		end
		bot._defendTpLand = nil
	end
	if bot._defendTpLand ~= nil and now - bot._defendTpLand.at > 10 then
		bot._defendTpLand = nil
	end
	if last == nil or now - last.t >= 0.5 then
		bot._jumpTrack = { t = now, loc = here }
	end
end
function Usage.JustTeleported()
	return DotaTime() - (bot._jumpAt or -999) < 20
end
-- Stuck order queue: queued orders, not channelling or in a cast, and under 50 moved for 4s.
-- Game 021, 36:51-37:25: Doom stood still 12,500 from his base in defend mode with enemies at
-- his Ancient (current action idle / use-ability); the item think skips everything while
-- orders are queued, so a Forager mushroom in his bag was never eaten either. The orders are
-- cleared so modes and items work again.
function Usage.WatchStuckQueue()
	if not bot:IsAlive() or bot:NumQueuedActions() <= 0 or bot:IsChanneling() or bot:IsCastingAbility() then
		bot._qWatch = nil
		return false
	end
	local now = DotaTime()
	local here = bot:GetLocation()
	local watch = bot._qWatch
	if watch == nil or Fu.GetLocationToLocationDistance(watch.loc, here) >= 50 then
		bot._qWatch = { since = now, loc = here }
		return false
	end
	if now - watch.since < 4 then
		return false
	end
	bot._qWatch = nil
	pcall(
		print,
		string.format(
			"[SHy-STUCK] t=%.0f %s queue-cleared queued=%d action=%s mode=%d",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			bot:NumQueuedActions(),
			tostring(bot:GetCurrentActionType()),
			bot:GetActiveMode()
		)
	)
	bot:Action_ClearActions(true)
	return true
end
-- Game 031, 29:42-29:50: Doom teleported to the bottom lane and stood still while 3 enemies hit
-- him, with nothing in the log. Standing (moved under 40 in 2s) while a hero hit him in the last
-- second, not disabled, not casting: log the mode, desire, action and his debuffs, once per 8s.
function Usage.WatchStillUnderHit()
	if not bot:IsAlive() or not bot:WasRecentlyDamagedByAnyHero(1.0) then
		bot._stillWatch = nil
		return
	end
	local now = DotaTime()
	local here = bot:GetLocation()
	local watch = bot._stillWatch
	if watch == nil or Fu.GetLocationToLocationDistance(watch.loc, here) >= 40 then
		bot._stillWatch = { since = now, loc = here }
		return
	end
	if now - watch.since < 2 or now < (bot._stillLogAt or -999) then
		return
	end
	if
		bot:IsStunned()
		or bot:IsRooted()
		or bot:IsHexed()
		or bot:IsNightmared()
		or bot:IsChanneling()
		or bot:IsCastingAbility()
	then
		return
	end
	-- Attacking in place is fine (game 029, 52:22 and 52:30: Medusa and Pudge hitting a hero).
	local attackTarget = bot:GetAttackTarget()
	if
		attackTarget ~= nil
		and not attackTarget:IsNull()
		and attackTarget:IsAlive()
		and GetUnitToUnitDistance(bot, attackTarget) <= bot:GetAttackRange() + 150
	then
		return
	end
	bot._stillLogAt = now + 8
	local mods = {}
	for i = 0, math.min(bot:NumModifiers(), 24) - 1 do
		local name = bot:GetModifierName(i)
		if name ~= nil then
			table.insert(mods, (string.gsub(name, "^modifier_", "")))
		end
	end
	local target = bot:GetAttackTarget()
	pcall(
		print,
		string.format(
			"[SHy-STILL] t=%.0f %s still=%.1fs mode=%d desire=%.2f action=%s queued=%d target=%s hp=%.2f foes=%d mods=%s",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			now - watch.since,
			bot:GetActiveMode(),
			bot:GetActiveModeDesire(),
			tostring(bot:GetCurrentActionType()),
			bot:NumQueuedActions(),
			target ~= nil and not target:IsNull() and (string.gsub(target:GetUnitName(), "npc_dota_", "")) or "-",
			Fu.GetHP(bot),
			#(Fu.GetEnemiesNearLoc(here, 1200) or {}),
			#mods > 0 and table.concat(mods, ",") or "-"
		)
	)
end
-- Forager mushrooms in a main slot, eaten ahead of the item think's busy gate (queued orders,
-- casting ...). Game 032, 13:14-19:07: Medusa swapped a Vital Toadstool into a main slot every
-- 16s and never ate it; it went back to the backpack each time. Targeting from the datafeed:
-- Vital Toadstool is unit-target (cast on self), Ironwood Nut and Tomo'kan Ringcap are no-target
-- (the Ringcap was being cast on a unit). Once per 0.5s.
local FORAGE_NO_TARGET = { item_foragers_stats = true, item_foragers_mana = true }
function Usage.EatForage()
	if not bot:IsAlive() or DotaTime() < (bot._forageEatAt or -999) then
		return false
	end
	if bot:IsStunned() or bot:IsHexed() or bot:IsChanneling() or bot:IsCastingAbility() or bot:IsInvulnerable() then
		return false
	end
	local okM, muted = pcall(function()
		return bot:IsMuted()
	end)
	if okM and muted then
		return false
	end
	-- Did the last eat order consume anything? Game 039: Keeper ordered 306 eats of a Forager mushroom that was
	-- never used up (most likely another hero's: items owned by another player can't be used). After two
	-- orders that changed nothing, leave that item alone for 60s.
	bot._forageFail = bot._forageFail or {}
	local pending = bot._foragePending
	if pending ~= nil and DotaTime() >= pending.at + 1.0 then
		bot._foragePending = nil
		local item = bot:GetItemInSlot(pending.slot)
		local stillThere = item ~= nil
			and not item:IsNull()
			and item:GetName() == pending.name
			and (item:GetCurrentCharges() or 0) >= pending.charges
		if stillThere then
			local fail = bot._forageFail[pending.name] or { n = 0, untilAt = 0 }
			fail.n = fail.n + 1
			if fail.n >= 2 then
				fail.untilAt = DotaTime() + 60
				fail.n = 0
				pcall(
					print,
					string.format(
						"[SHy-FORAGE] t=%.0f %s cannot-eat %s why=not-consumed backoff=60s",
						DotaTime(),
						(string.gsub(botName, "npc_dota_hero_", "")),
						pending.name
					)
				)
				-- The 60s backoff alone kept the eat orders coming for the rest of the game (game 062: Medusa and
				-- Nyx Assassin, Nature's Prophet's mushrooms, every 60s from 29:05). Treat the mushroom as another
				-- player's: no more eats or swaps, and DropForeignItems drops it once. Its result line reads the
				-- owner off the ground and clears the mark if the mushroom turns out to be this bot's (#141).
				ForeignItems.MarkName(bot, pending.name, "unknown", "not-consumed")
			end
			bot._forageFail[pending.name] = fail
		else
			bot._forageFail[pending.name] = nil
		end
	end
	for slot = 0, 5 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local name = item:GetName()
			local backedOff = bot._forageFail[name] ~= nil and DotaTime() < bot._forageFail[name].untilAt
			if
				(FORAGE_NO_TARGET[name] or name == "item_foragers_health")
				and Fu.CanCastAbility(item)
				and not backedOff
				and bot._foragePending == nil
				and not ForeignItems.Check(bot, item)
			then
				bot._foragePending =
					{ name = name, slot = slot, charges = item:GetCurrentCharges() or 0, at = DotaTime() }
				bot._forageEatAt = DotaTime() + 0.5
				if DotaTime() >= (bot._forageLogAt or -999) then
					bot._forageLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-FORAGE] t=%.0f %s eat %s slot%d",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							name,
							slot
						)
					)
				end
				if FORAGE_NO_TARGET[name] then
					bot:Action_UseAbility(item)
				else
					bot:Action_UseAbilityOnEntity(item, bot)
				end
				return true
			end
		end
	end
	return false
end
-- Another player's item in the inventory (#141; bots/lib/systems/foreign_items.lua says how it is known): drop it,
-- once per item name, where it costs nothing (no enemy hero within 1600, not hit by a hero in 3s, not retreating
-- or fighting, no spell going). Game 062: Medusa and Nyx Assassin carried Nature's Prophet's mushrooms for 15+
-- minutes and stood still at the end (44:57-49:30) while the base was sieged. 1.5s later a result line says
-- whether it left the bag and whose the ground says it is. Checks once per second.
function Usage.DropForeignItems()
	-- Heroes only: this runs before the item think's hero gate (a bear's player ID against its owner's is unverified).
	if not bot:IsAlive() or not bot:IsHero() or bot:IsIllusion() then
		bot._foreignDropPending = nil
		return false
	end
	local now = DotaTime()
	local heroName = (string.gsub(botName, "npc_dota_hero_", ""))
	local pending = bot._foreignDropPending
	if pending ~= nil and now >= pending.at + 1.5 then
		bot._foreignDropPending = nil
		local groundOwner = "-"
		for _, drop in ipairs(ForeignItems.DropList()) do
			if drop.name == pending.name and GetUnitToLocationDistance(bot, drop.location) <= 400 then
				groundOwner = drop.ownerPid ~= nil and drop.ownerPid == bot:GetPlayerID() and "self" or drop.ownerName
				break
			end
		end
		-- The ground says it is ours (the not-consumed guess was wrong, or the list names whoever dropped it): eat
		-- that name again. The dropped one stays where it is (own-drop pick-ups skip names dropped here).
		if groundOwner == "self" and bot._foreignNames ~= nil then
			bot._foreignNames[pending.name] = nil
		end
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s drop-foreign-result item=%s inBag=%s ground=%s",
				now,
				heroName,
				pending.name,
				bot:FindItemSlot(pending.name) >= 0 and "yes" or "no",
				groundOwner
			)
		)
	end
	if now < (bot._foreignScanAt or -999) then
		return false
	end
	bot._foreignScanAt = now + 1
	-- Refreshes the owner records of items on the ground.
	ForeignItems.DropList()
	bot._foreignDropped = bot._foreignDropped or {}
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() and bot._foreignDropped[item:GetName()] == nil then
			local foreign, owner, how = ForeignItems.Check(bot, item)
			if foreign then
				local mode = bot:GetActiveMode()
				-- Not in rune or item mode: the order would replace the river hold or Valve's pick-up.
				if mode == BOT_MODE_RUNE or mode == BOT_MODE_ITEM then
					return false
				end
				local attackTarget = bot:GetAttackTarget()
				local safe = ForeignItems.SafeToDrop(
					#(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}),
					bot:WasRecentlyDamagedByAnyHero(3.0),
					mode == BOT_MODE_RETREAT or mode == BOT_MODE_EVASIVE_MANEUVERS,
					mode == BOT_MODE_ATTACK
						or (attackTarget ~= nil and not attackTarget:IsNull() and attackTarget:IsHero()),
					bot:IsChanneling() or bot:IsCastingAbility() or bot:IsUsingAbility()
				)
				if not safe then
					return false
				end
				local name = item:GetName()
				bot._foreignDropped[name] = now
				bot._foreignDropPending = { name = name, at = now }
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s drop-foreign item=%s owner=%s how=%s slot=%d mode=%s",
						now,
						heroName,
						name,
						tostring(owner),
						tostring(how),
						slot,
						StuckModeName(mode)
					)
				)
				bot:Action_DropItem(item, bot:GetLocation())
				return true
			end
		end
	end
	return false
end
-- Dust ahead of the item think's busy gate (queued orders and the like), as for the mushrooms:
-- the Dust rule decides, this only makes sure it can act. Dust is no-target (datafeed).
function Usage.UseDustNow()
	-- The Dust slot first (#52): most bots carry no Dust, and the state reads below ran on every item think for them.
	local slot = bot:FindItemSlot("item_dust")
	if slot < 0 or slot > 5 then
		return false
	end
	if not bot:IsAlive() or bot:IsStunned() or bot:IsHexed() or bot:IsChanneling() or bot:IsCastingAbility() then
		return false
	end
	local okM, muted = pcall(bot.IsMuted, bot)
	if okM and muted then
		return false
	end
	local dust = bot:GetItemInSlot(slot)
	local rule = Usage.ConsiderItemDesire["item_dust"]
	if dust == nil or rule == nil or not Fu.CanCastAbility(dust) then
		return false
	end
	local desire = rule(dust)
	if type(desire) == "number" and desire > 0 then
		bot:Action_UseAbility(dust)
		return true
	end
	return false
end
-- [SHy-COURIER] what the courier takes and delivers, and what shows up in the inventory (user ask,
-- game 031: Earthshaker's sentry was in the stash / on the courier while he kept switching a
-- dispenser with 1 observer). take: the stash items when the courier is sent for them; deliver:
-- the order with the courier's value; arrived: an item that appears in the inventory away from
-- the shop (or a dispenser whose charges change), checked once a second.
-- [SHy-API] one-time dump of the bot API this game build actually exposes (user ask: the online
-- docs are old and list no vector-target action). Radiant's first bot, once, at the first item
-- think: every global callable by name, every global table with callables (classes such as
-- CDOTA_Bot_Script) with its own and its metatable's callables, 25 names a line, sorted.
local function ApiNames(source)
	local names = {}
	local seen = {}
	local function add(tbl)
		if type(tbl) ~= "table" then
			return
		end
		for k, v in pairs(tbl) do
			if type(k) == "string" and type(v) == "function" and not seen[k] then
				seen[k] = true
				names[#names + 1] = k
			end
		end
	end
	add(source)
	local okM, metatable = pcall(getmetatable, source)
	if okM and type(metatable) == "table" then
		add(metatable)
		if type(metatable.__index) == "table" then
			add(metatable.__index)
		end
	end
	table.sort(names)
	return names
end
local function ApiPrint(label, names)
	for i = 1, #names, 25 do
		local part = {}
		for j = i, math.min(i + 24, #names) do
			part[#part + 1] = names[j]
		end
		pcall(
			print,
			string.format("[SHy-API] %s n=%d %d-%d: %s", label, #names, i, i + #part - 1, table.concat(part, ","))
		)
	end
end
-- Each bot once (#109, 7.42): the engine's own ability names in every slot (abilities, innates, talents), to
-- compare with the names the hero files use. (h) hidden, (t) talent.
function Usage.DumpHeroAbilities()
	if bot._abilitiesDumped or bot:IsIllusion() then
		return
	end
	bot._abilitiesDumped = true
	local names = {}
	for slot = 0, 35 do
		local ability = bot:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() then
			local abilityName = ability:GetName()
			if abilityName ~= nil and abilityName ~= "" and abilityName ~= "generic_hidden" then
				local tag = ""
				if ability:IsTalent() then
					tag = "(t)"
				elseif ability:IsHidden() then
					tag = "(h)"
				end
				names[#names + 1] = slot .. ":" .. abilityName .. tag
			end
		end
	end
	ApiPrint("abilities " .. string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""), names)
end
-- Each bot once at ~0:05 (#111, 7.42 diagnostic): what GetItemInSlot returns in every slot 0..25, not only the
-- 0..16 the item code uses, and every ability up to slot 63 that looks like an item or an outpost / watcher
-- action. 7.42 bots no longer capture outposts or turn watchers on, and the hero has no capture / lamp ability any
-- more: this shows whether the action moved into a hidden item. "-" empty slot, "!" the call raised an error.
-- Remove once the line has been read.
function Usage.ProbeHiddenItems()
	if bot._hiddenItemsProbed or DotaTime() < 5 or bot:IsIllusion() then
		return
	end
	bot._hiddenItemsProbed = true
	local function ProbeHiddenItemName(handle)
		if handle == nil then
			return "-"
		end
		local okNull, isNull = pcall(function()
			return handle:IsNull()
		end)
		if okNull and isNull then
			return "-"
		end
		local okName, handleName = pcall(function()
			return handle:GetName()
		end)
		if not okName or type(handleName) ~= "string" or handleName == "" then
			return "?"
		end
		return handleName
	end
	local function ProbeHiddenFlag(handle)
		local okHidden, hidden = pcall(function()
			return handle:IsHidden()
		end)
		return okHidden and hidden and "(h)" or ""
	end
	local slots = {}
	for slot = 0, 25 do
		local okItem, item = pcall(function()
			return bot:GetItemInSlot(slot)
		end)
		slots[#slots + 1] = slot .. ":" .. (okItem and ProbeHiddenItemName(item) or "!")
	end
	local extra = {}
	for slot = 0, 63 do
		local okAbility, ability = pcall(function()
			return bot:GetAbilityInSlot(slot)
		end)
		if okAbility and ability ~= nil then
			local abilityName = ProbeHiddenItemName(ability)
			if
				abilityName ~= "-"
				and (
					slot > 35
					or string.find(abilityName, "^item_")
					or string.find(abilityName, "capture")
					or string.find(abilityName, "outpost")
					or string.find(abilityName, "watcher")
					or string.find(abilityName, "lamp")
					or string.find(abilityName, "lantern")
				)
			then
				extra[#extra + 1] = slot .. ":" .. abilityName .. ProbeHiddenFlag(ability)
			end
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-API] slots %s %s extra-abilities=%d %s t=%.0f",
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			table.concat(slots, ","),
			#extra,
			#extra > 0 and table.concat(extra, ",") or "-",
			DotaTime()
		)
	)
end
function Usage.DumpBotApi()
	-- [SHy-API] hull-radius: once per team after 0:05 (#348), the engine's radius per hull type. Called here, before
	-- the Radiant-only dump gate, so both teams run it (it returns at once after its line).
	pcall(require(GetScriptDirectory() .. "/lib/systems/global_overrides").ProbeHullRadius)
	if _G.OHA_API_DUMPED or GetTeam() ~= TEAM_RADIANT then
		return
	end
	local first = GetTeamMember(1)
	if first == nil or first:GetPlayerID() ~= bot:GetPlayerID() then
		return
	end
	_G.OHA_API_DUMPED = true
	local globals, classes = {}, {}
	for k, v in pairs(_G) do
		if type(k) == "string" then
			if type(v) == "function" then
				globals[#globals + 1] = k
			elseif type(v) == "table" and k ~= "_G" and string.sub(k, 1, 1) == "C" then
				classes[#classes + 1] = k
			end
		end
	end
	table.sort(globals)
	table.sort(classes)
	ApiPrint("globals", globals)
	for _, className in ipairs(classes) do
		local names = ApiNames(_G[className])
		if #names > 0 then
			ApiPrint(className, names)
		end
	end
	-- The bot's own handle, in case its class table is not a global.
	ApiPrint("bot-handle", ApiNames(bot))
	-- Every numeric engine constant (#109, 7.42): BOT_MODE_*, ITEM_SLOT_*, RUNE_*, DAMAGE_TYPE_*, UNIT_LIST_*,
	-- SHRINE_*, ABILITY_BEHAVIOR_*, ... to compare with bots/lib/dota/enums.lua and the numbers our logs print.
	-- Then what the old healing-shrine API returns now that 7.33 replaced those shrines with lotus pools and
	-- watchers: GetShrine for every SHRINE_* id on both teams.
	local consts = {}
	for k, v in pairs(_G) do
		if type(k) == "string" and type(v) == "number" and string.find(k, "^[A-Z][A-Z0-9_]+$") then
			consts[#consts + 1] = k .. "=" .. tostring(v)
		end
	end
	table.sort(consts)
	ApiPrint("constants", consts)
	-- Every item name in our dictionary (bots/lib/data/item_names.lua) against the engine (#109): a name the
	-- engine has no cost for is unknown to it (or free: neutrals, Roshan drops). Our own placeholders are skipped.
	local okN, itemNames = pcall(require, GetScriptDirectory() .. "/lib/data/item_names")
	if okN and type(itemNames) == "table" then
		local unknown, known = {}, 0
		for _, entry in ipairs(itemNames) do
			local itemName = type(entry) == "table" and entry.sRawName or nil
			if type(itemName) == "string" and not string.find(itemName, "^item_new_") then
				local okC, cost = pcall(GetItemCost, itemName)
				if okC and type(cost) == "number" and cost > 0 then
					known = known + 1
				else
					unknown[#unknown + 1] = itemName .. "=" .. (okC and tostring(cost) or "error")
				end
			end
		end
		pcall(print, string.format("[SHy-API] item-names known=%d no-cost=%d", known, #unknown))
		ApiPrint("item-names no-cost", unknown)
	end
	-- 7.42 items (#109): does the engine know the new items and the changed recipes? Cost and components as the
	-- buy code sees them (it buys by GetItemComponents). Names from the installed 7.42 items.txt.
	for _, itemName in ipairs({
		"item_bloodslinger",
		"item_caduceus",
		"item_ristuls_devotion",
		"item_berserkers_sabatons",
		"item_skypiercer",
		"item_starforge",
		"item_horn_of_battle_greater",
		"item_skadi",
		"item_bloodthorn",
		"item_abyssal_blade",
		"item_mjollnir",
		"item_butterfly",
		"item_basher",
		"item_crimson_guard",
		"item_harpoon",
		"item_heavens_halberd",
	}) do
		local okC, cost = pcall(GetItemCost, itemName)
		local okP, parts = pcall(GetItemComponents, itemName)
		local recipes = {}
		if okP and type(parts) == "table" then
			for _, recipe in ipairs(parts) do
				if type(recipe) == "table" then
					recipes[#recipes + 1] = table.concat(recipe, "+")
				end
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-API] item %s cost=%s parts=%s",
				itemName,
				okC and tostring(cost) or "error",
				okP and (#recipes > 0 and table.concat(recipes, " | ") or "-") or "error"
			)
		)
	end
	local shrineIds = {}
	for k, v in pairs(_G) do
		if type(k) == "string" and type(v) == "number" and string.find(k, "^SHRINE_") then
			shrineIds[#shrineIds + 1] = { name = k, id = v }
		end
	end
	table.sort(shrineIds, function(lhs, rhs)
		return lhs.id < rhs.id
	end)
	if #shrineIds == 0 then
		pcall(print, "[SHy-API] shrine no SHRINE_* constants defined")
	end
	for _, shrineTeam in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
		for _, shrineEntry in ipairs(shrineIds) do
			local ok, shrine = pcall(GetShrine, shrineTeam, shrineEntry.id)
			local detail
			if not ok then
				detail = "error=" .. tostring(shrine)
			elseif shrine == nil then
				detail = "nil"
			else
				local okL, loc = pcall(function()
					return shrine:GetLocation()
				end)
				local okN, name = pcall(function()
					return shrine:GetUnitName()
				end)
				local okC, cooldown = pcall(GetShrineCooldown, shrine)
				local okH, healing = pcall(IsShrineHealing, shrine)
				detail = string.format(
					"unit=%s xy=%s cooldown=%s healing=%s",
					okN and tostring(name) or "?",
					okL and loc ~= nil and string.format("%d,%d", math.floor(loc.x), math.floor(loc.y)) or "?",
					okC and tostring(cooldown) or "error",
					okH and tostring(healing) or "error"
				)
			end
			pcall(
				print,
				string.format(
					"[SHy-API] shrine team=%s %s(%d): %s",
					shrineTeam == TEAM_RADIANT and "radiant" or "dire",
					shrineEntry.name,
					shrineEntry.id,
					detail
				)
			)
		end
	end
end
function Usage.LogCourier(kind)
	local now = DotaTime()
	bot._courierLogAt = bot._courierLogAt or {}
	if now < (bot._courierLogAt[kind] or -999) then
		return
	end
	bot._courierLogAt[kind] = now + 3
	local names = {}
	for slot = 9, 14 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			names[#names + 1] = (string.gsub(item:GetName(), "^item_", ""))
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-COURIER] t=%.0f %s %s stash=%s stashValue=%d courierValue=%d",
			now,
			(string.gsub(botName, "npc_dota_hero_", "")),
			kind,
			#names > 0 and table.concat(names, ",") or "-",
			bot:GetStashValue(),
			bot:GetCourierValue()
		)
	)
end
local function DispenserCounts(item)
	local obs = item:GetCurrentCharges() or 0
	local okS, sen = pcall(function()
		return item:GetSecondaryCharges()
	end)
	return obs, okS and type(sen) == "number" and sen or -1
end
function Usage.WatchArrivals()
	local now = DotaTime()
	if now < (bot._arrivalAt or -999) or not bot:IsAlive() then
		return
	end
	bot._arrivalAt = now + 1
	local count, disp = {}, nil
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil and not item:IsNull() then
			local itemName = item:GetName()
			count[itemName] = (count[itemName] or 0) + 1
			if itemName == "item_ward_dispenser" then
				local observers, sentries = DispenserCounts(item)
				disp = { obs = observers, sen = sentries, slot = slot }
			end
		end
	end
	local prev = bot._arrivalPrev
	bot._arrivalPrev = { count = count, disp = disp }
	if prev == nil then
		return
	end
	local atShop = bot:DistanceFromFountain() <= 1000
	for itemName, itemCount in pairs(count) do
		if itemCount > (prev.count[itemName] or 0) and not atShop then
			pcall(
				print,
				string.format(
					"[SHy-COURIER] t=%.0f %s arrived %s slot=%d",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					(string.gsub(itemName, "^item_", "")),
					bot:FindItemSlot(itemName)
				)
			)
		end
	end
	local prevDisp = prev.disp
	if disp ~= nil and (prevDisp == nil or prevDisp.obs ~= disp.obs or prevDisp.sen ~= disp.sen) then
		pcall(
			print,
			string.format(
				"[SHy-COURIER] t=%.0f %s dispenser obs=%s->%d sen=%s->%d slot=%d",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				prevDisp ~= nil and tostring(prevDisp.obs) or "-",
				disp.obs,
				prevDisp ~= nil and tostring(prevDisp.sen) or "-",
				disp.sen,
				disp.slot
			)
		)
	end
end
-- Walk out of a Serpent Ward ring through the gap (see GetSerpentWardEscapeDesire in
-- bots/lib/hero/special_units.lua): once the snake on our way out is dead, move 250 past where it
-- stood for 1.5s. Runs from the item think, which acts after the mode thinks, so no mode turns the
-- bot back into the ring. Logged once per escape.
function Usage.WalkOutOfSnakes()
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	local now = DotaTime()
	if not bot:IsAlive() then
		bot._snakeExit = nil
		bot._snakeExitWard = nil
		return false
	end
	local ward = bot._snakeExitWard
	if ward ~= nil and now - (bot._snakeExitWardAt or -999) < 6 then
		local dead = ward:IsNull() or not ward:IsAlive()
		if dead and bot._snakeExitWardLoc ~= nil then
			local from = bot:GetLocation()
			local dir = bot._snakeExitWardLoc - from
			if dir:Length2D() < 1 then
				dir = Fu.GetTeamFountain() - from
			end
			bot._snakeExit = { loc = bot._snakeExitWardLoc + dir:Normalized() * 250, untilAt = now + 1.5 }
			bot._snakeExitWard = nil
			pcall(
				print,
				string.format(
					"[SHy-SNAKE] t=%.0f %s walk-out hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					Fu.GetHP(bot)
				)
			)
		end
	elseif ward ~= nil then
		bot._snakeExitWard = nil
	end
	local exit = bot._snakeExit
	if exit == nil then
		return false
	end
	if now > exit.untilAt or GetUnitToLocationDistance(bot, exit.loc) < 60 then
		bot._snakeExit = nil
		return false
	end
	if bot:IsStunned() or bot:IsRooted() or bot:IsHexed() or bot:IsChanneling() then
		return false
	end
	bot:Action_MoveToLocation(exit.loc)
	return true
end
-- Io's Relocate save (#47, bots/heroes/hero_wisp.lua): the ally Io took to the fountain doesn't TP out or walk away
-- from Io before the return; Io decides near the return whether it comes back (tether kept) or stays home (tether
-- broken: the record is released). Io's cast writes TeamMemory "wispRelocate"; every bot runs in one Lua state.
function Usage.HoldRelocatedAlly()
	local rec = TeamMemory.Get(GetTeam(), "wispRelocate")
	if rec == nil or rec.allyId ~= bot:GetPlayerID() or not bot:IsAlive() then
		return false
	end
	local now = DotaTime()
	local io = rec.io
	local distIo = nil
	if io ~= nil and not io:IsNull() and io:IsAlive() then
		distIo = GetUnitToUnitDistance(bot, io)
	end
	local holdTp, moveBack = RelocateRules.AllyHold(rec, now, Fu.GetDistanceFromAllyFountain(bot), distIo)
	if not holdTp then
		return false
	end
	-- Renewed every think, so it ends by itself when Io lets the ally go or returns.
	bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 0.5)
	if moveBack and not bot:IsChanneling() then
		-- A short cast hold keeps the mode Thinks (OhaCastGuard) from replacing the move.
		bot._castHoldUntil = now + 0.3
		bot:Action_MoveToLocation(io:GetLocation())
	end
	if now >= (bot._relocateHoldLogAt or -999) then
		bot._relocateHoldLogAt = now + 3
		print(
			string.format(
				"[SHy-WISP] t=%.0f %s relocate-ally-hold distIo=%d move=%s left=%.1f",
				now,
				botName,
				distIo or -1,
				tostring(moveBack),
				rec.returnAt - now
			)
		)
	end
	return moveBack
end
function Usage.RunePickupLock()
	return bot:IsAlive() and bot:GetActiveMode() == BOT_MODE_RUNE and DotaTime() - (bot._runePickupAt or -999) < 0.5
end
-- Diagnostic (#15): does a bot in a cyclone (Wind Waker or Eul's, ours or an enemy's) drift? Other modes keep giving
-- move orders while it lasts, and Wind Waker's cyclone can be moved. One line when it ends: held time, distance moved
-- and how much closer to the fountain it got.
local CYCLONE_MODIFIERS = { "modifier_wind_waker", "modifier_item_wind_waker", "modifier_eul_cyclone" }
local function TrackCyclone()
	local found = nil
	for _, name in ipairs(CYCLONE_MODIFIERS) do
		if bot:HasModifier(name) then
			found = name
			break
		end
	end
	local cyclone = bot._cycloneTrack
	if found ~= nil and cyclone == nil then
		bot._cycloneTrack =
			{ name = found, at = DotaTime(), loc = bot:GetLocation(), fountain = bot:DistanceFromFountain() }
	elseif found == nil and cyclone ~= nil then
		bot._cycloneTrack = nil
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s cyclone-end mod=%s held=%.1f moved=%d toFountain=%d mode=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				cyclone.name,
				DotaTime() - cyclone.at,
				GetUnitToLocationDistance(bot, cyclone.loc),
				cyclone.fountain - bot:DistanceFromFountain(),
				bot:GetActiveMode()
			)
		)
	end
end
-- One voice per player (#8, game 046: Meepo still said "Going for Puck" / "going to mid" twice). Chat comes from many
-- files and every Meepo body runs them; on a clone (or Arc Warden's Tempest Double) the chat order becomes a no-op.
local function MuteCloneChat()
	if bot._chatGateDone then
		return
	end
	bot._chatGateDone = true
	if not (Fu.IsMeepoClone(bot) or bot:HasModifier("modifier_arc_warden_tempest_double")) then
		return
	end
	local ok = pcall(function()
		bot.ActionImmediate_Chat = function() end
	end)
	pcall(
		print,
		string.format(
			"[SHy-MEEPO] t=%.0f %s clone-chat-muted ok=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(ok)
		)
	)
end
function ItemUsageThink()
	-- [SHy-PERFSUM] parts= (#52): back-to-back laps, each ended by the next PerfParts.Lap or the end of the think.
	PerfParts.Lap("trackers")
	local _perfT0 = nil
	-- (#414) Latch a retreat desire of 0.9+ for the Blink escape, before any gate below can skip this frame.
	pcall(Usage.BlinkSampleWantOut)
	if MatchTrace.PerfEnabled and MatchTrace.PerfEnabled() and RealTime then
		_perfT0 = RealTime()
	end
	local function _perfDone()
		if _perfT0 then
			MatchTrace.PerfSample("ItemUsageThink", RealTime() - _perfT0)
		end
	end
	MatchTrace.Tick(bot)
	-- The item swap probe (#218, off unless Customize.Swap_Probe): it owns this bot's slots while it runs.
	local okProbe, probeOwns = pcall(require(GetScriptDirectory() .. "/lib/systems/swap_probe").Tick, bot)
	if okProbe and probeOwns then
		_perfDone()
		return
	end
	pcall(MuteCloneChat)
	pcall(TrackCyclone)
	-- Ability charges for every bot (the API has no ability-charge read); before any gate below.
	pcall(ChargeTracker.Tick, bot)
	-- The bot's own Aeon Disk buff turns on the hold of its pure damage spells (#47); before any gate below.
	pcall(AeonHold.Track, bot)
	local tWatch = PartStart()
	pcall(Usage.TrackTeleportJump)
	pcall(Usage.WatchStillUnderHit)
	pcall(Usage.WatchArrivals)
	pcall(Usage.DumpBotApi)
	-- [SHy-HUMAN] objective (#111, log only): what a human ally's outpost capture / watcher use looks like to the bot
	-- API. Above the watcher / outpost observers below: they return early while a bot channels.
	pcall(require(GetScriptDirectory() .. "/lib/systems/human_objective_probe").Tick, bot)
	pcall(Usage.DumpHeroAbilities)
	-- #328 (game 105 fix): a team-fight TP's channel into a lost fight is cancelled.
	pcall(Usage.WatchFightTp)
	-- Game 185 fix: a retreat TP's channel that a chaser now reaches is cancelled when walking keeps her alive.
	pcall(Usage.WatchRetreatTp)
	pcall(Usage.ProbeHiddenItems)
	-- [SHy-CURSE]: right-clicks on enemies under Winter's Curse (log only).
	pcall(CurseLog.Watch, bot)
	pcall(Usage.LogHomeWalk)
	-- Hold-and-poke (#380): the [SHy-POKE] result 2s after a poke and the release of a channelled poke when an enemy
	-- hero closes in (bots/lib/systems/hold_poke.lua). Every frame while alive; a dead bot's result comes from
	-- BuybackUsageThink (HoldPoke.WatchDead), since this think does not run while the bot is dead.
	pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/hold_poke").Watch(bot)
	end)
	-- Valve's watcher mode on trial (#111): [SHy-WATCHER] native-* logs and the stalled-visit rescue. While the bot
	-- channels in a watcher visit, no item order this frame (it would end the channel).
	local okWatcher, watcherHold = pcall(require(GetScriptDirectory() .. "/lib/systems/watcher_native").Observe, bot)
	-- Valve's lotus / wisdom modes on trial (#456): [SHy-LOTUS] / [SHy-WISDOM] native-* logs; nothing while it is off.
	pcall(require(GetScriptDirectory() .. "/lib/systems/objective_native").Observe, bot)
	-- #228 TP cover: the result line (arrival, then RESULT_AFTER s) every think, not only with the throttled TP rule.
	pcall(require(GetScriptDirectory() .. "/lib/systems/tp_cover").Tick, bot)
	-- #510 Rupture / Minefield Sign: stand still when moving costs more ([SHy-HOLDSTILL]); before the watcher return.
	pcall(require(GetScriptDirectory() .. "/lib/systems/hold_still").Tick, bot)
	if okWatcher and watcherHold then
		PartEnd("watchers", tWatch)
		_perfDone()
		return
	end
	-- Valve's outpost mode on trial (#111, Customize.Outpost_Native_Trial; nothing while it is off): [SHy-OUTPOST]
	-- native-* logs and the stalled-visit rescue. No item order while the bot channels a capture.
	local okOutpost, outpostHold = pcall(require(GetScriptDirectory() .. "/lib/systems/outpost_native").Observe, bot)
	if okOutpost and outpostHold then
		PartEnd("watchers", tWatch)
		_perfDone()
		return
	end
	pcall(Usage.WatchDodgeResults)
	pcall(Usage.WatchDeflectResult)
	PartEnd("watchers", tWatch)
	-- Last will (#48): a bot about to die casts its self-save or a disable on the attacker, before the last-hit,
	-- deflect and kite steps below can take the frame (bots/lib/systems/last_will.lua).
	do
		local okWill, willCast = pcall(require(GetScriptDirectory() .. "/lib/systems/last_will").Think, bot)
		if not okWill and not bot._lastWillErr then
			-- Once per bot: a broken hook would silently drop every last-will cast.
			bot._lastWillErr = true
			pcall(
				print,
				string.format("[SHy-CORNERED] t=%.0f %s last-will error=%s", DotaTime(), botName, tostring(willCast))
			)
		elseif okWill and willCast then
			_perfDone()
			return
		end
	end
	PerfParts.Lap("holds")
	-- Stop walking to an out-of-range deflect creep right after the order (#12, maintainer 2026-12-05).
	do
		local okStop, stopped = pcall(Usage.StopDeflectChase)
		if okStop and stopped then
			_perfDone()
			return
		end
	end
	-- After a successful deflect switch, keep walking out of the tower zone (#12 game 108).
	do
		local okWalk, walking = pcall(Usage.WalkAfterDeflect)
		if okWalk and walking then
			_perfDone()
			return
		end
	end
	local okQ, cleared = pcall(Usage.WatchStuckQueue)
	if okQ and cleared then
		return
	end
	-- Rune mode just ordered a rune pick-up: no item or spell order this frame, it would replace
	-- the pick-up. The river horn gold stopped being taken from build 043 on, the build that fixed
	-- a crash in this think (before it, this think issued no orders at all for most bots); the
	-- same Dota build (6975) and no rune-mode change in between.
	if Usage.RunePickupLock() then
		return
	end
	pcall(Usage.HoldRelocatedAlly)
	-- A hero file's own hold (Puck's Phase Shift, #36): an item order would end the channel. Game 050: a hero hit
	-- her within 1s of the cast in 12 of 24 probes, and item orders were the one thing not held.
	if bot._castHoldUntil ~= nil and DotaTime() < bot._castHoldUntil then
		-- The hero script does not run during the hold either: its own tick keeps its log and release check going.
		if BotBuild.CastHoldTick ~= nil then
			pcall(BotBuild.CastHoldTick)
		end
		_perfDone()
		return
	end
	PerfParts.Lap("self-items")
	do
		local okX, dropped = pcall(Usage.DropForeignItems)
		if okX and dropped then
			_perfDone()
			return
		end
		local okF, ate = pcall(Usage.EatForage)
		if okF and ate then
			_perfDone()
			return
		end
		local okD, dusted = pcall(Usage.UseDustNow)
		if okD and dusted then
			_perfDone()
			return
		end
		local okS, walking = pcall(Usage.WalkOutOfSnakes)
		if okS and walking then
			_perfDone()
			return
		end
		-- Retreat's tower hold (#12, game 120): Valve's retreat path must not lead through the hold tower's reach; the
		-- bot walks out first (bots/lib/systems/tower_hold_walk.lua). Items and spells still run after it.
		local okH, holdErr = pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/tower_hold_walk").Step(bot)
		end)
		if not okH and not bot._towerHoldWalkErr then
			-- Once per bot: a broken step would silently leave Valve's retreat path through the tower.
			bot._towerHoldWalkErr = true
			pcall(
				print,
				string.format(
					"[SHy-RETREAT] t=%.0f %s tower-hold-walk-error err=%s",
					DotaTime(),
					botName,
					tostring(holdErr)
				)
			)
		end
		-- Laning and retreat stop walking into an enemy Bramble Maze (#310): bots/lib/systems/maze_avoid.lua.
		local okM, mazeStep = pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/maze_avoid").Step(bot)
		end)
		if not okM and not bot._mazeAvoidErr then
			-- Once per bot: a broken step would silently leave every maze unavoided.
			bot._mazeAvoidErr = true
			pcall(
				print,
				string.format("[SHy-BRAMBLE] t=%.0f %s step-out-error err=%s", DotaTime(), botName, tostring(mazeStep))
			)
		elseif okM and mazeStep then
			_perfDone()
			return
		end
	end
	-- glyph: Techies' M.A.D. hold and the Glyphed-tower walk-out.
	PerfParts.Lap("glyph")
	-- A hero script holding for a cast it just ordered (Techies' M.A.D. plant): no item order
	-- that would replace it.
	if BotBuild ~= nil and BotBuild.MadHoldActive ~= nil then
		local okH, held = pcall(BotBuild.MadHoldActive)
		if okH and held then
			return
		end
	end
	-- A Glyphed tower outside push mode: walk out before a last hit or a deflect attack sticks under it.
	-- The last-hit return stays above the deflect. Putting the deflect first replaced last hits for every hero.
	-- "escape" (a walk-out move in retreat mode or under 40% HP): the items, Last Stand and the hero's spells get a look
	-- after the move (Usage.GlyphEscapeOrders), but no last hit, deflect or kite. "yield": a cast is running, no order.
	local okGlyph, leaving = pcall(Usage.LeaveGlyphedTower)
	if okGlyph and leaving then
		if leaving == "escape" then
			pcall(Usage.GlyphEscapeOrders)
		end
		_perfDone()
		return
	end
	-- #521 Deny our own low tower from any mode when near ([SHy-DENY], bots/lib/systems/tower_deny.lua); before the
	-- last-hit step, which would put a creep before the tower. The frame of the attack order ends here.
	do
		local okDeny, denying = pcall(require(GetScriptDirectory() .. "/lib/systems/tower_deny").Tick, bot)
		if okDeny and denying then
			_perfDone()
			return
		end
	end
	PerfParts.Lap("last-hit")
	-- Laning last hits every frame (#71): the attack on the right frame, the wind-up release / cancel. While it owns
	-- the hit, no kiting step, item or spell order replaces it. It lets go while an enemy tower hits the bot, so the
	-- tower-aggro step below still runs.
	local okLastHit, timingLastHit = pcall(LastHitTiming.Tick, bot)
	if not okLastHit and not bot._lhTimingErr then
		-- Once per bot: a broken hook would silently drop every timed last hit.
		bot._lhTimingErr = true
		pcall(print, string.format("[SHy-LH] t=%.0f %s timing error=%s", DotaTime(), botName, tostring(timingLastHit)))
	elseif okLastHit and timingLastHit then
		_perfDone()
		return
	end
	PerfParts.Lap("tower-aggro")
	-- Tower aggro: one attack order on an allied lane creep in the tower's range (Usage.StopDeflectChase cancels the walk
	-- to it), or a throttled tower-deflect-skip line saying why not.
	local okDeaggro, deaggroed = pcall(Usage.DeflectTowerAggro)
	if okDeaggro and deaggroed then
		return
	end
	PerfParts.Lap("kite")
	-- Kiting for ranged heroes in every mode: a step away from a melee hero, lane creep or neutral hitting them, between
	-- attacks (#72; the override attack mode kites from its own Think).
	local okKite, kited = pcall(SpecialUnits.TryKiteInAttack, bot)
	if okKite and kited then
		return
	end
	PerfParts.Lap("logs")
	LogHumanPing()
	pcall(Usage.LogStuck)
	pcall(Usage.LogModeFlip)
	-- A hero script can ask to keep thinking while invulnerable (Tusk inside his snowball has
	-- to launch it). Spells only, no items. The return below used to skip it entirely, so the
	-- snowball always rolled its full duration.
	if bot:IsInvulnerable() and bot:IsAlive() and BotBuild ~= nil and BotBuild.bThinkWhileInvulnerable then
		local ok, err = pcall(BotBuild.SkillsComplement)
		if not ok then
			MatchTrace.Event(bot, "error", "SkillsComplement: " .. tostring(err))
			-- Hero spell-script errors were only in the match trace, never on the console (a
			-- Techies M.A.D. rule that never ran left no trace). First 3 distinct ones per bot.
			bot._skillErrs = bot._skillErrs or {}
			local key = tostring(err)
			if not bot._skillErrs[key] and (bot._skillErrCount or 0) < 3 then
				bot._skillErrs[key] = true
				bot._skillErrCount = (bot._skillErrCount or 0) + 1
				pcall(print, string.format("[SHy-ERROR] t=%.1f %s SkillsComplement: %s", DotaTime(), botName, key))
			end
		end
		_perfDone()
		return
	end
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not string.find(botName, "hero")
		or bot:IsIllusion()
	then
		_perfDone()
		return
	end
	-- A spell or attack cancels an outpost capture. Wisdom and lotus do not care.
	-- Only while the capture is running, so a bot that gave up can still use items.
	if bot:HasModifier("modifier_watch_tower_capturing") then
		_perfDone()
		return
	end
	PerfParts.Lap("roam-hits")
	-- Team roam's last hit (snipe, or a hunt on a creep) without a mode change (#165). No return: items below may
	-- still replace the order, as they could while team roam ran as a mode.
	local okLH, errLH = pcall(LastHitOverlay.Think, bot)
	if not okLH and not bot._lhOverlayErr then
		-- Once per bot: a broken hook would silently remove every last hit.
		bot._lhOverlayErr = true
		pcall(print, string.format("[SHy-ROAM] t=%.0f %s overlay error=%s", DotaTime(), botName, tostring(errLH)))
	end
	-- A passing hit while a walk mode moves the bot (#392): attack, walk on from the attack point, attack again. No
	-- return, as the overlay above.
	do
		local okWH, errWH = pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/walk_hit").Think(bot, okLH and errLH == true)
		end)
		if not okWH and not bot._walkHitErr then
			-- Once per bot: a broken hook would silently drop every passing hit.
			bot._walkHitErr = true
			pcall(print, string.format("[SHy-ROAM] t=%.0f %s walk-hit error=%s", DotaTime(), botName, tostring(errWH)))
		end
	end
	-- Keep attack orders; only throttle expensive item/ability rescans when target is locked.
	if Usage.NoteHeavyThink(bot, ShouldThrottleHeavyThink()) then
		_perfDone()
		return
	end
	-- Hold-and-poke (#380): holding behind our tower against a bigger pushing group, a long-range area spell at the
	-- group from where the bot stands (bots/lib/systems/hold_poke.lua). A poke is this frame's one order: no item or
	-- hero spell after it.
	do
		local okPoke, poked = pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/hold_poke").Think(bot)
		end)
		if not okPoke and not bot._holdPokeErr then
			-- Once per bot: a broken hook would silently drop every poke.
			bot._holdPokeErr = true
			pcall(print, string.format("[SHy-POKE] t=%.0f %s hook-error err=%s", DotaTime(), botName, tostring(poked)))
		elseif okPoke and poked then
			_perfDone()
			return
		end
	end
	if not Fu.IsNoItemIllution(bot) then
		local tItem = _perfT0 and RealTime() or nil
		local tItems = PartStart()
		ConsiderItems()
		PartEnd("items", tItems)
		if tItem then
			MatchTrace.PerfSample("ItemUsage.bg", RealTime() - tItem)
		end
	end
	-- Last stand: a cornered hero casts the big spells its script lists (Usage.LastStand).
	if Usage.LastStand() then
		_perfDone()
		return
	end
	if BotBuild ~= nil and not Fu.IsNoAbilityIllution(bot) then
		local tSkill = _perfT0 and RealTime() or nil
		local tHero = PartStart()
		local ok, err = pcall(BotBuild.SkillsComplement)
		PartEnd("hero-abilities", tHero)
		if tSkill then
			MatchTrace.PerfSample("SkillsComplement", RealTime() - tSkill)
		end
		if not ok then
			MatchTrace.Event(bot, "error", "SkillsComplement: " .. tostring(err))
			-- Hero spell-script errors were only in the match trace, never on the console (a
			-- Techies M.A.D. rule that never ran left no trace). First 3 distinct ones per bot.
			bot._skillErrs = bot._skillErrs or {}
			local key = tostring(err)
			if not bot._skillErrs[key] and (bot._skillErrCount or 0) < 3 then
				bot._skillErrs[key] = true
				bot._skillErrCount = (bot._skillErrCount or 0) + 1
				pcall(print, string.format("[SHy-ERROR] t=%.1f %s SkillsComplement: %s", DotaTime(), botName, key))
			end
		end
	end
	if Dispel and not bot:IsChanneling() then
		local mantaSlot = Dispel.ShouldMantaDodge(bot)
		if mantaSlot >= 0 then
			local item = bot:GetItemInSlot(mantaSlot)
			if item then
				bot:Action_UseAbility(item)
				_perfDone()
				return
			end
		end
		local selfDispelSlot = Dispel.ShouldUseSelfDispelItem(bot)
		if selfDispelSlot >= 0 then
			local item = bot:GetItemInSlot(selfDispelSlot)
			if item then
				bot:Action_UseAbility(item)
				_perfDone()
				return
			end
		end
		local allyDispelSlot, dispelAlly = Dispel.ShouldUseAllyDispelItem(bot)
		if allyDispelSlot >= 0 and dispelAlly then
			local item = bot:GetItemInSlot(allyDispelSlot)
			if item then
				bot:Action_UseAbilityOnEntity(item, dispelAlly)
				_perfDone()
				return
			end
		end
	end
	for backpackSlot = 6, 8 do
		local backpackItem = bot:GetItemInSlot(backpackSlot)
		if backpackItem ~= nil then
			local itemName = backpackItem:GetName()
			if itemName == "item_famango" or itemName == "item_great_famango" or itemName == "item_greater_famango" then
				for mainSlot = 0, 5 do
					if bot:GetItemInSlot(mainSlot) == nil then
						bot:ActionImmediate_SwapItems(backpackSlot, mainSlot)
						break
					end
				end
				break
			end
		end
	end
	_perfDone()
end
function AbilityUsageThink()
	if Usage.RunePickupLock() then
		return
	end
	HandleIdleBotState(bot)
end
local saidGgLose = false
local willSayGgLose = nil
local ggLoseSayTime = 0
local saidGgWin = false
local willSayGgWin = nil
local ggWinSayTime = 0
local localizationLib = nil
local function PickChatLine(key)
	if localizationLib == nil then
		local ok, loadedLib = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
		localizationLib = ok and loadedLib or false
	end
	if localizationLib and localizationLib.Get then
		local lines = (localizationLib.GetAllChat or localizationLib.Get)(key)
		-- Once per game per bot (saidGgWin / saidGgLose): which gg list the all-chat line came from.
		print(
			string.format(
				"[SHy-CHAT] t=%.0f %s gg key=%s locale=%s neutral=%s",
				DotaTime(),
				(string.gsub(botName, "npc_dota_hero_", "")),
				key,
				tostring(localizationLib.GetLocale and localizationLib.GetLocale()),
				tostring(lines ~= nil and lines == localizationLib.NEUTRAL_GG)
			)
		)
		if lines and type(lines) == "table" and #lines > 0 then
			return lines[RandomInt(1, #lines)]
		end
		if lines and type(lines) == "string" then
			return lines
		end
	end
	if key == "say_gg_lose" then
		local ggLines = { "gg", "ggwp", "GG" }
		return ggLines[RandomInt(1, #ggLines)]
	end
	local ezLines = { "ez", "gg ez", "EZ" }
	return ezLines[RandomInt(1, #ezLines)]
end
function BuybackUsageThink()
	if CheckArdmHeroSwap() then
		return
	end
	Usage.WatchFountainPings()
	-- Hold-and-poke (#380 game 257): the item think does not run while the bot is dead, this think does. A poker that
	-- died before its [SHy-POKE] result gets it now (died=yes), not at its respawn. Before the 2 s throttle below; with
	-- no poke pending it is one field read.
	if bot._pokePending ~= nil or bot._pokeChannel ~= nil then
		pcall(function()
			return require(GetScriptDirectory() .. "/lib/systems/hold_poke").WatchDead(bot)
		end)
	end
	if bot.lastBuybackFrameProcessTime == nil then
		bot.lastBuybackFrameProcessTime = DotaTime()
	end
	if DotaTime() > 30 and DotaTime() - bot.lastBuybackFrameProcessTime < 2 then
		return
	end
	bot.lastBuybackFrameProcessTime = DotaTime()
	if not bot:IsIllusion() then
		ConsiderBuyback()
	end
	if not bot:IsIllusion() then
		UseGlyphIfNeeded()
	end
	if not saidGgLose and not bot:IsIllusion() and DotaTime() > 10 * 60 then
		local ownAncient = GetAncient(GetTeam())
		if ownAncient ~= nil and Fu.GetHP(ownAncient) < 0.2 and Fu.CanBeAttacked(ownAncient) then
			local aliveAllyCount = Fu.GetNumOfAliveHeroes(false)
			if aliveAllyCount <= 2 then
				if willSayGgLose == nil then
					willSayGgLose = RandomInt(1, 5) <= 3
					ggLoseSayTime = DotaTime() + RandomFloat(1, 5)
				end
				if willSayGgLose and DotaTime() >= ggLoseSayTime then
					bot:ActionImmediate_Chat(PickChatLine("say_gg_lose"), true)
					saidGgLose = true
				end
			end
		end
	end
	if not saidGgWin and not bot:IsIllusion() and DotaTime() > 10 * 60 then
		local enemyAncient = GetAncient(GetOpposingTeam())
		if enemyAncient ~= nil and Fu.GetHP(enemyAncient) < 0.2 and Fu.CanBeAttacked(enemyAncient) then
			local aliveAllyCount = Fu.GetNumOfAliveHeroes(false)
			if aliveAllyCount >= 3 then
				if willSayGgWin == nil then
					willSayGgWin = RandomInt(1, 5) <= 3
					ggWinSayTime = DotaTime() + RandomFloat(1, 5)
				end
				if willSayGgWin and DotaTime() >= ggWinSayTime then
					bot:ActionImmediate_Chat(PickChatLine("say_gg_win"), true)
					saidGgWin = true
				end
			end
		end
	end
end
function CourierUsageThink()
	if CheckArdmHeroSwap() then
		return
	end
	if bot.lastCourierFrameProcessTime == nil then
		bot.lastCourierFrameProcessTime = DotaTime()
	end
	if DotaTime() > 30 and DotaTime() - bot.lastCourierFrameProcessTime < 0.5 then
		return
	end
	bot.lastCourierFrameProcessTime = DotaTime()
	if not bot:IsIllusion() then
		ManageCourier()
	end
end
function AbilityLevelUpThink()
	if CheckArdmHeroSwap() then
		return
	end
	Usage.AnswerPosRequest()
	Usage.AnswerPosSwapReply()
	Usage.SayLanguageReply()
	if bot.lastLevelUpFrameProcessTime == nil then
		bot.lastLevelUpFrameProcessTime = DotaTime()
	end
	-- Once a second, except on the first call after a level-up: the [SHy-SKILL] level-up line should show the
	-- points as the game left them.
	local leveledUp = bot:GetLevel() ~= bot.ohaLevelAtThink
	bot.ohaLevelAtThink = bot:GetLevel()
	if DotaTime() > 30 and DotaTime() - bot.lastLevelUpFrameProcessTime < 1 and not leveledUp then
		return
	end
	bot.lastLevelUpFrameProcessTime = DotaTime()
	if not bot:IsIllusion() then
		LevelUpAbilities()
	end
end
function Usage.SetAbilityItemList(enableDefaultItem, levelUpList)
	useDefaultItem = enableDefaultItem
	abilityLevelUpList = levelUpList
end
Usage.AbilityLevelUpThink = AbilityLevelUpThink
Usage.BuybackUsageThink = BuybackUsageThink
-- Engine entry points report their own errors. Unwrapped, an error here showed only as
-- "Script Runtime Error: error in error handling" (every bot at -89s), with no message.
-- Up to 3 per function per bot, as [SHy-ERROR].
local OHA_ERR_COUNT = {}
local function OHA_Guard(name, fn)
	if type(fn) ~= "function" then
		return fn
	end
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then
			local errCount = (OHA_ERR_COUNT[name] or 0) + 1
			OHA_ERR_COUNT[name] = errCount
			if errCount <= 3 then
				local hero = "?"
				pcall(function()
					hero = GetBot():GetUnitName()
				end)
				pcall(print, string.format("[SHy-ERROR] t=%.1f %s %s: %s", DotaTime(), hero, name, tostring(err)))
			end
		end
	end
end
ItemUsageThink = OHA_Guard("ItemUsageThink", ItemUsageThink)
AbilityUsageThink = OHA_Guard("AbilityUsageThink", AbilityUsageThink)
BuybackUsageThink = OHA_Guard("BuybackUsageThink", BuybackUsageThink)
CourierUsageThink = OHA_Guard("CourierUsageThink", CourierUsageThink)
AbilityLevelUpThink = OHA_Guard("AbilityLevelUpThink", AbilityLevelUpThink)
Usage.AbilityUsageThink = AbilityUsageThink
Usage.ItemUsageThink = ItemUsageThink
-- #375 (game 119 11:17; the 7132d75 game 69:44): a TP home under Shallow Grave / False Promise. The buff's time left is
-- the bot's time to die (RetreatRules.SaveBuffLeft / GraveTp; durations from the game data are cited there). While it
-- covers the TP channel + 0.5s and the bot is losing HP or low, it TPs to the fountain at once, in any mode, without
-- the retreat TP's gates (enemies near, allies attacking, the HP-loss death check, the low-HP projectile check, retreat
-- mode itself): they assumed the bot could die in the channel. Only a hero that cast the save on itself or was
-- already retreating when it landed (Usage.GraveLeaving; maintainer, 2026-12-13: "huskar that is committing and being
-- graved is the good combo"): a hero fighting under an ally's grave keeps fighting (tp-skip why=grave-fight). A stun,
-- hex, root or own channel, the fountain within 2500, an incoming Spirit Breaker charge or a hero script's no-TP window
-- stop it. Placed just before the throttle, so it sits outside every other TP wrapper and decides first.
-- bot._graveTpUntil keeps retreat mode up until the channel starts (mode_retreat_generic.lua).
-- [SHy-TP] t= <hero> tp-grave left= channel= why= ttd= hp= and
-- [SHy-TP] t= <hero> tp-skip why=grave-fight|grave-short|grave-disabled|grave-home|grave-safe left= channel= ttd= hp=
-- (one of them at most every 2s, only under the buff).
function Usage.SaveBuffLeft()
	return Fu.SaveBuffLeft(bot)
end
-- Does the bot leave under its buff? selfCast: its own note (Fu.NoteSaveCast) is still running; leaving: it was
-- retreating when the buff landed (Fu.SaveLandingLeaving: the note retreat's desire takes, or taken here on the landing
-- think; game 320 t=2241 beastmaster printed `tp-skip why=grave-fight` there before the note existed).
function Usage.GraveLeaving()
	local selfCast = (bot._graveUntil or -999) > DotaTime()
	local leaving = Fu.SaveLandingLeaving(bot)
	return selfCast, leaving
end
function Usage.LeavesUnderSave()
	local selfCast, leaving = Usage.GraveLeaving()
	return selfCast or leaving
end
function Usage.SaveBuffCoversTp(channel)
	local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
	return Usage.SaveBuffLeft() >= channel + RetreatRules.GRAVE_TP_MARGIN
end
function Usage.GraveTp(item)
	local ChargeRules = require(GetScriptDirectory() .. "/lib/systems/charge_rules")
	local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
	local now = DotaTime()
	local hpNow = bot:GetHealth()
	-- The bot's HP every 0.1s while the TP rule runs (every think in danger), so the loss rate is known when the
	-- buff lands.
	local samples = bot._graveHpSamples or {}
	bot._graveHpSamples = samples
	local last = samples[#samples]
	if last ~= nil and now < last.t then
		for i = #samples, 1, -1 do
			samples[i] = nil
		end
		last = nil
	end
	if last == nil or now - last.t >= 0.1 then
		ChargeRules.PushSample(samples, now, hpNow)
	end
	local left = Usage.SaveBuffLeft()
	if left <= 0 or bot:HasModifier("modifier_teleporting") or now < (bot._noTpUntil or -999) then
		return nil
	end
	local channel = 3.0
	local okChannel, itemChannel = pcall(item.GetChannelTime, item)
	if okChannel and type(itemChannel) == "number" and itemChannel > 0 then
		channel = itemChannel
	end
	local ttd = ChargeRules.TimeToDie(hpNow, ChargeRules.LossRate(samples, now, hpNow))
	local hp = Fu.GetHP(bot)
	local disabled = bot:IsStunned() or bot:IsHexed() or bot:IsRooted() or bot:IsChanneling()
	local selfCast, leaving = Usage.GraveLeaving()
	local tp, why =
		RetreatRules.GraveTp(left, channel, ttd, hp, bot:DistanceFromFountain(), disabled, selfCast, leaving)
	if why == nil then
		return nil
	end
	local logIt = now >= (bot._graveTpLogAt or -999)
	if logIt then
		bot._graveTpLogAt = now + 2
	end
	if not tp then
		if logIt then
			pcall(
				print,
				string.format(
					"[SHy-TP] t=%.0f %s tp-skip why=%s left=%.1f channel=%.1f ttd=%.1f hp=%.2f",
					now,
					(string.gsub(botName, "npc_dota_hero_", "")),
					why,
					left,
					channel,
					ttd,
					hp
				)
			)
		end
		return nil
	end
	if Usage.ChargeBlocksTp(item, "撤退:grave") then
		return BOT_ACTION_DESIRE_NONE
	end
	if logIt then
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s tp-grave left=%.1f channel=%.1f why=%s ttd=%.1f hp=%.2f",
				now,
				(string.gsub(botName, "npc_dota_hero_", "")),
				left,
				channel,
				why,
				ttd,
				hp
			)
		)
	end
	bot._graveTpUntil = now + channel + 1
	return BOT_ACTION_DESIRE_HIGH, Fu.GetTeamFountain(), "ground", "撤退:grave"
end
do
	local tpRuleGrave = Usage.ConsiderItemDesire["item_tpscroll"]
	if tpRuleGrave ~= nil then
		Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
			local ok, desire, target, castType, castReason = pcall(Usage.GraveTp, item)
			if not ok and not bot._graveTpErr then
				-- Once per bot: a broken rule falls back to the usual TP rule.
				bot._graveTpErr = true
				pcall(
					print,
					string.format("[SHy-TP] t=%.0f %s grave-tp-error err=%s", DotaTime(), botName, tostring(desire))
				)
			elseif ok and desire ~= nil then
				return desire, target, castType, castReason
			end
			return tpRuleGrave(item)
		end
	end
end
-- TP rule throttle (#52, game 063: item_tpscroll 23.8s of detail time over the game, the biggest item rule).
-- Placed after every wrapper of the rule (hold, worth, heal trip) so it covers all of them. A "no TP" answer is
-- kept for TP_RECHECK seconds per bot: TP decisions do not need every think. The rule runs every think while
-- the bot is in danger (hit by an enemy hero in the last 2s, HP under 40%, or Rupture on it), and a "TP"
-- answer is never kept. [SHy-TP] tp-throttle prints how many calls were skipped, the rule's own time (rule=,
-- ms since the last line) and its biggest timed parts (parts=, see Usage.TpTimed), once per 120s per bot.
do
	local TP_RECHECK = 0.3
	local tpRule = Usage.ConsiderItemDesire["item_tpscroll"]
	local nextRunAt, skipped, ran, dangerRuns, logAt, ruleSeconds = -999, 0, 0, 0, nil, 0
	if tpRule ~= nil then
		Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
			local now = DotaTime()
			local danger = Fu.GetHP(bot) < 0.4
				or bot:WasRecentlyDamagedByAnyHero(2.0)
				or bot:HasModifier("modifier_bloodseeker_rupture")
			if not danger and now < nextRunAt then
				skipped = skipped + 1
				return BOT_ACTION_DESIRE_NONE
			end
			ran = ran + 1
			if danger then
				dangerRuns = dangerRuns + 1
			end
			logAt = logAt or now + 120
			if now >= logAt then
				logAt = now + 120
				local list = {}
				for name, seconds in pairs(tpParts) do
					list[#list + 1] = { name, seconds }
				end
				table.sort(list, function(a, b)
					return a[2] > b[2]
				end)
				local parts = {}
				for i = 1, math.min(8, #list) do
					parts[#parts + 1] = string.format("%s=%.0fms", list[i][1], list[i][2] * 1000)
				end
				pcall(
					print,
					string.format(
						"[SHy-TP] t=%.0f %s tp-throttle skipped=%d ran=%d danger=%d recheck=%.2f rule=%.0fms parts=%s",
						now,
						(string.gsub(botName, "npc_dota_hero_", "")),
						skipped,
						ran,
						dangerRuns,
						TP_RECHECK,
						ruleSeconds * 1000,
						#parts > 0 and table.concat(parts, ",") or "-"
					)
				)
				skipped, ran, dangerRuns, ruleSeconds = 0, 0, 0, 0
				for name in pairs(tpParts) do
					tpParts[name] = nil
				end
			end
			local startedAt = RealTime ~= nil and RealTime() or nil
			local desire, target, castType, castReason = tpRule(item)
			if startedAt ~= nil then
				ruleSeconds = ruleSeconds + (RealTime() - startedAt)
			end
			if desire == nil or desire <= 0 then
				nextRunAt = now + TP_RECHECK
			else
				nextRunAt = -999
			end
			return desire, target, castType, castReason
		end
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	ItemUsageThink = Perf.Wrap("ItemUsageThink", ItemUsageThink)
	AbilityUsageThink = Perf.Wrap("AbilityUsageThink", AbilityUsageThink)
	BuybackUsageThink = Perf.Wrap("BuybackUsageThink", BuybackUsageThink)
	CourierUsageThink = Perf.Wrap("CourierUsageThink", CourierUsageThink)
	AbilityLevelUpThink = Perf.Wrap("AbilityLevelUpThink", AbilityLevelUpThink)
	-- detail= (#52, games 048-050): "items" is the biggest part of ItemUsageThink (57-60ms of 128-160ms per 10s
	-- window) and 33-50ms is in no part at all. Time each item's use rule and the gates that run on every item
	-- think before the item loop, so the next game names the costly ones. Timing only: the rules and gates are
	-- called through these tables, with the same arguments and returns.
	for itemName in pairs(Usage.ConsiderItemDesire) do
		Perf.WrapDetailIn(Usage.ConsiderItemDesire, itemName, itemName)
	end
	for _, gateName in ipairs({
		"WatchStuckQueue",
		"RunePickupLock",
		"EatForage",
		"UseDustNow",
		"WalkOutOfSnakes",
		"DeflectTowerAggro",
		"LeaveGlyphedTower",
		"LogStuck",
		"LogModeFlip",
		"BannerFromBackpack",
	}) do
		Perf.WrapDetailIn(Usage, gateName, gateName)
	end
	Perf.WrapDetailIn(MatchTrace, "Tick", "MatchTrace.Tick")
	Perf.WrapDetailIn(ChargeTracker, "Tick", "ChargeTracker.Tick")
	Perf.WrapDetailIn(SpecialUnits, "TryKiteInAttack", "TryKiteInAttack")
	Perf.WrapDetailIn(LastHitOverlay, "Think", "LastHitOverlay")
	Perf.WrapDetailIn(AbilityContext, "IsCornered", "IsCornered")
	Perf.WrapDetailIn(Dispel, "ShouldMantaDodge", "Dispel.Manta")
	Perf.WrapDetailIn(Dispel, "ShouldUseSelfDispelItem", "Dispel.Self")
	Perf.WrapDetailIn(Dispel, "ShouldUseAllyDispelItem", "Dispel.Ally")
end
return Usage
