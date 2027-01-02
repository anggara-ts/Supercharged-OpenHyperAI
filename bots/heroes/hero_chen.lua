-- Chen: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local CastRules = require(GetScriptDirectory() .. "/lib/systems/hero_cast_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } },
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } },
}
local tAllAbilityBuildList =
	{ { 2, 1, 2, 1, 2, 6, 2, 3, 3, 3, 6, 3, 1, 1, 6 }, { 1, 2, 2, 3, 2, 6, 2, 1, 1, 3, 6, 3, 3, 1, 6 } }
local nAbilityBuildList
local nTalentBuildList
if sRole == "pos_4" then
	nAbilityBuildList = tAllAbilityBuildList[1]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
else
	nAbilityBuildList = tAllAbilityBuildList[2]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
local sRoleItemsBuyList = {}
sRoleItemsBuyList["pos_3"] = {
	"item_mage_outfit",
	"item_ancient_janggo",
	"item_glimmer_cape",
	"item_boots_of_bearing",
	"item_rod_of_atos",
	"item_gungir",
	"item_aghanims_shard",
	"item_cyclone",
	"item_shivas_guard",
	"item_sheepstick",
	"item_wind_waker",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 3,833 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_orb_of_frost",
	"item_magic_wand",
	"item_ring_of_basilius",
	"item_headdress",
	"item_arcane_boots",
	"item_ancient_janggo",
	"item_vladmir",
	"item_aghanims_shard",
	"item_guardian_greaves",
	"item_solar_crest",
	"item_glimmer_cape",
	"item_force_staff",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 11,843 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_orb_of_frost",
	"item_magic_wand",
	"item_ring_of_basilius",
	"item_headdress",
	"item_arcane_boots",
	"item_ancient_janggo",
	"item_vladmir",
	"item_aghanims_shard",
	"item_guardian_greaves",
	"item_ultimate_scepter",
	"item_glimmer_cape",
	"item_force_staff",
	"item_ultimate_scepter_2",
}
-- Maintainer (2026-11-21): Chen pos 1 and pos 2 follow the pos 4 support list. Stratz has 58 / 126 matches
-- there, and they build Basilius, Headdress, Mekansm and Drum, not the old Dagon / Octarine list (#9).
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_4"]
sRoleItemsBuyList["pos_2"] = sRoleItemsBuyList["pos_4"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_shivas_guard", "item_magic_wand", "item_sheepstick", "item_magic_wand" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
local zealotAbility = SafeAbility(bot:GetAbilityByName("chen_zealot"), "chen_zealot", "chen")
function X.MinionThink(minionUnit)
	if X.ConsiderAnoint(minionUnit) then
		return
	end
	Minion.MinionThink(minionUnit)
end
-- Zealot (7.42 innate, #47 sweep game 379: 0 casts at level 20). 7052 game files, npc_dota_hero_chen.txt:
--   chen_anoint   on each creep Holy Persuasion takes ("granted to creeps persuaded by Holy Persuasion"): no target,
--                 immediate, no cooldown or mana; abilities_english.txt: "Make this creep Chen's Anointed Zealot ...
--                 the previous Anointed becomes a regular controlled creep". The Anointed gets bonus base damage and
--                 chen_martyrdom (chen_zealot's text), and "Only 1 Zealot may exist at a time".
--   chen_zealot   on Chen: no target, AbilityCastPoint 0.3, AbilityCooldown 60 (-1 per hero level), no mana;
--                 "Activating this ability will respawn his current Anointed Zealot".
-- Chen starts with a melee lane creep as his Anointed. Once he holds a stronger creep (by max health), that creep
-- casts its own chen_anoint. The Anointed is told apart by its chen_martyrdom (unverified: the game text says the
-- Anointed gets it; whether a bot sees it on the creep is what [SHy-CHEN] zealot-scan shows). Once an Anointed was seen
-- and none is alive, Chen casts chen_zealot to bring it back.
-- [SHy-CHEN] t= chen anoint-cast unit= maxHp= prev= prevHp= (each order, at most one per ANOINT_LOCK s),
-- zealot-scan creeps= withAnoint= castable= anointed= (at most every 60 s while he holds creeps) and
-- zealot-respawn creeps= (each cast, at most one per RESPAWN_EVERY s).
X.ANOINT_BETTER = 1.2
X.ANOINT_LOCK = 45
X.RESPAWN_EVERY = 20
function X.IsAnointed(unit)
	local martyrdom = unit:GetAbilityByName("chen_martyrdom")
	return martyrdom ~= nil and not martyrdom:IsHidden()
end
-- Once a second: Chen's controlled creeps, the Anointed among them, and the creep that should be the Anointed.
function X.AnointScan()
	local now = DotaTime()
	local scan = bot._chenAnointScan
	if scan ~= nil and now < scan.t + 1 then
		return scan
	end
	scan = { t = now, creeps = 0, withAnoint = 0, castable = 0 }
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES) or {}) do
		-- The starting Zealot (npc_dota_chen_zealot_*, abilities_english.txt) may not carry the Holy Persuasion
		-- modifier: it counts by its name too.
		if
			Fu.IsValid(unit)
			and not unit:IsHero()
			and (
				unit:HasModifier("modifier_chen_holy_persuasion")
				or string.find(unit:GetUnitName(), "chen_zealot", 1, true) ~= nil
			)
		then
			scan.creeps = scan.creeps + 1
			local maxHp = unit:GetMaxHealth()
			if X.IsAnointed(unit) then
				if scan.anointed == nil or maxHp > scan.anointedHp then
					scan.anointed, scan.anointedHp = unit, maxHp
				end
			else
				local anoint = unit:GetAbilityByName("chen_anoint")
				if anoint ~= nil then
					scan.withAnoint = scan.withAnoint + 1
					if Fu.CanCastAbility(anoint) then
						scan.castable = scan.castable + 1
						if scan.best == nil or maxHp > scan.bestHp then
							scan.best, scan.bestHp = unit, maxHp
						end
					end
				end
			end
		end
	end
	if scan.creeps > 0 and now >= (bot._chenAnointScanLogAt or -999) then
		bot._chenAnointScanLogAt = now + 60
		print(
			string.format(
				"[SHy-CHEN] t=%.0f chen zealot-scan creeps=%d withAnoint=%d castable=%d anointed=%s",
				now,
				scan.creeps,
				scan.withAnoint,
				scan.castable,
				scan.anointed ~= nil and scan.anointed:GetUnitName() or "none"
			)
		)
	end
	if scan.anointed ~= nil then
		bot._chenAnointedSeen = true
	end
	bot._chenAnointScan = scan
	return scan
end
-- The same unit: the handle, or (in case the engine hands out a fresh handle table) the same name on the same spot.
function X.SameUnit(a, b)
	return a == b or a ~= nil and b ~= nil and a:GetUnitName() == b:GetUnitName() and GetUnitToUnitDistance(a, b) < 5
end
function X.ConsiderAnoint(minionUnit)
	if not Fu.IsValid(minionUnit) or minionUnit:IsHero() then
		return false
	end
	local now = DotaTime()
	-- One anoint per ANOINT_LOCK seconds for Chen: if the Anointed is never recognised, two creeps do not keep taking
	-- it from each other.
	if now < (bot._chenAnointLockUntil or -999) then
		return false
	end
	local scan = X.AnointScan()
	if scan.best == nil or not X.SameUnit(scan.best, minionUnit) then
		return false
	end
	if scan.anointed ~= nil and scan.bestHp < scan.anointedHp * X.ANOINT_BETTER then
		return false
	end
	local anoint = minionUnit:GetAbilityByName("chen_anoint")
	if anoint == nil or not Fu.CanCastAbility(anoint) then
		return false
	end
	bot._chenAnointLockUntil = now + X.ANOINT_LOCK
	bot._chenAnointScan = nil
	print(
		string.format(
			"[SHy-CHEN] t=%.0f chen anoint-cast unit=%s maxHp=%.0f prev=%s prevHp=%.0f",
			now,
			minionUnit:GetUnitName(),
			scan.bestHp,
			scan.anointed ~= nil and scan.anointed:GetUnitName() or "none",
			scan.anointedHp or 0
		)
	)
	minionUnit:Action_UseAbility(anoint)
	return true
end
-- Only after an Anointed was seen and is gone (the chen_martyrdom read is unverified: a Chen that never sees one does
-- not cast Zealot every cooldown), and one try per RESPAWN_EVERY seconds.
function X.ConsiderZealotRespawn()
	if not Fu.CanCastAbility(zealotAbility) or Fu.IsRetreating(bot) then
		return false
	end
	local now = DotaTime()
	if not bot._chenAnointedSeen or now < (bot._chenZealotTryAt or -999) then
		return false
	end
	local scan = X.AnointScan()
	if scan.anointed ~= nil then
		return false
	end
	bot._chenZealotTryAt = now + X.RESPAWN_EVERY
	return true, scan.creeps
end
local penitenceAbility = SafeAbility(bot:GetAbilityByName("chen_penitence"), "chen_penitence", "chen")
local holyPersuasionAbility = SafeAbility(bot:GetAbilityByName("chen_holy_persuasion"), "chen_holy_persuasion", "chen")
local divineFavorAbility = SafeAbility(bot:GetAbilityByName("chen_divine_favor"), "chen_divine_favor", "chen")
local handOfGodAbility = SafeAbility(bot:GetAbilityByName("chen_hand_of_god"), "chen_hand_of_god", "chen")
local penitenceDesire, penitenceTarget
local holyPersuasionDesire, holyPersuasionTarget
local divineFavorDesire, divineFavorTarget
local zealotDesire
local handOfGodDesire
local controlledCreeps = {}
local botTarget
local isAttacking
function X.SkillsComplement()
	if Fu.CanNotUseAbility(bot) then
		return
	end
	local context = AbilityContext.Build(bot)
	isAttacking = Fu.IsAttacking(bot)
	botTarget = context.target
	handOfGodDesire = X.ConsiderHandOfGod()
	if handOfGodDesire > 0 then
		bot:Action_UseAbility(handOfGodAbility)
		return
	end
	penitenceDesire, penitenceTarget = X.ConsiderPenitence()
	if penitenceDesire > 0 then
		bot:Action_UseAbilityOnEntity(penitenceAbility, penitenceTarget)
		return
	end
	zealotDesire = X.ConsiderGatherCreeps()
	if zealotDesire > 0 then
		-- 7.42 (Valve patch notes + datafeed): Zealot is a no-target resurrect now. The teleport of all
		-- controlled creeps moved to Holy Persuasion: cast it on Chen himself (teleport_delay 6/5/4/3s).
		if DotaTime() >= (bot._chenGatherLogAt or -999) then
			bot._chenGatherLogAt = DotaTime() + 5
			pcall(print, string.format("[SHy-CHEN] t=%.0f gather creeps=%d", DotaTime(), #(controlledCreeps or {})))
		end
		bot:Action_UseAbilityOnEntity(holyPersuasionAbility, bot)
		return
	end
	holyPersuasionDesire, holyPersuasionTarget = X.ConsiderHolyPersuasion()
	if holyPersuasionDesire > 0 then
		bot:Action_UseAbilityOnEntity(holyPersuasionAbility, holyPersuasionTarget)
		return
	end
	divineFavorDesire, divineFavorTarget = X.ConsiderDivineFavor()
	if divineFavorDesire > 0 then
		bot:Action_UseAbilityOnEntity(divineFavorAbility, divineFavorTarget)
		return
	end
	local respawnZealot, creepCount = X.ConsiderZealotRespawn()
	if respawnZealot then
		print(string.format("[SHy-CHEN] t=%.0f chen zealot-respawn creeps=%d", DotaTime(), creepCount or 0))
		bot:Action_UseAbility(zealotAbility)
		return
	end
end
function X.ConsiderPenitence()
	if not penitenceAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, penitenceAbility:GetCastRange())
	local attackRange = bot:GetAttackRange()
	local nearbyAllies = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	for _, allyHero in pairs(nearbyAllies) do
		local enemiesNearAlly = Fu.GetNearbyHeroes(allyHero, 1200, true, BOT_MODE_NONE)
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsRetreating(allyHero)
			and allyHero:WasRecentlyDamagedByAnyHero(1.5)
			and not allyHero:IsIllusion()
		then
			if
				enemiesNearAlly ~= nil
				and #enemiesNearAlly >= 1
				and Fu.IsValidHero(enemiesNearAlly[1])
				and Fu.IsInRange(bot, enemiesNearAlly[1], castRange)
				and Fu.IsChasingTarget(enemiesNearAlly[1], allyHero)
				and allyHero:GetCurrentMovementSpeed() < enemiesNearAlly[1]:GetCurrentMovementSpeed()
				and not Fu.IsDisabled(enemiesNearAlly[1])
				and not Fu.IsTaunted(enemiesNearAlly[1])
				and not Fu.IsSuspiciousIllusion(enemiesNearAlly[1])
				and not enemiesNearAlly[1]:HasModifier("modifier_necrolyte_reapers_scythe")
			then
				return BOT_ACTION_DESIRE_HIGH, enemiesNearAlly[1]
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			local enemiesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if alliesNearTarget ~= nil and enemiesNearTarget ~= nil and #alliesNearTarget >= #enemiesNearTarget then
				if
					Fu.IsChasingTarget(bot, botTarget)
					and bot:GetCurrentMovementSpeed() < botTarget:GetCurrentMovementSpeed()
				then
					return BOT_ACTION_DESIRE_HIGH, botTarget
				end
				alliesNearTarget = Fu.GetAlliesNearLoc(bot:GetLocation(), 1600)
				if
					Fu.IsInRange(bot, botTarget, attackRange)
					and isAttacking
					and Fu.GetHeroCountAttackingTarget(alliesNearTarget, botTarget) >= 2
				then
					return BOT_ACTION_DESIRE_HIGH, botTarget
				end
			end
		end
	end
	if Fu.IsRetreating(bot) then
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
			then
				local alliesNearChaser = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearChaser = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearChaser ~= nil
					and enemiesNearChaser ~= nil
					and (#enemiesNearChaser > #alliesNearChaser or bot:WasRecentlyDamagedByAnyHero(1.5))
					and bot:GetCurrentMovementSpeed() < enemyHero:GetCurrentMovementSpeed()
				then
					return BOT_ACTION_DESIRE_HIGH, enemyHero
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot) then
		local nearbyAllies = Fu.GetAlliesNearLoc(bot:GetLocation(), 800)
		if
			(Fu.IsRoshan(botTarget) or Fu.IsTormentor(botTarget))
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
			and nearbyAllies ~= nil
			and #nearbyAllies >= 1
			and Fu.GetHeroCountAttackingTarget(nearbyAllies, botTarget) >= 2
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderHolyPersuasion()
	if not holyPersuasionAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = holyPersuasionAbility:GetCastRange()
	local maxUnits = holyPersuasionAbility:GetSpecialValueInt("max_units")
	local levelReq = holyPersuasionAbility:GetSpecialValueInt("level_req")
	local nearbyNeutrals = bot:GetNearbyNeutralCreeps(castRange)
	local persuadedCreeps = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIES)) do
		if string.find(unit:GetUnitName(), "neutral") and unit:HasModifier("modifier_chen_holy_persuasion") then
			table.insert(persuadedCreeps, unit)
		end
	end
	controlledCreeps = persuadedCreeps
	local preferredCreepNames = {
		"npc_dota_neutral_alpha_wolf",
		"npc_dota_neutral_centaur_khan",
		"npc_dota_neutral_polar_furbolg_ursa_warrior",
		"npc_dota_neutral_dark_troll_warlord",
		"npc_dota_neutral_satyr_hellcaller",
		"npc_dota_neutral_enraged_wildkin",
		"npc_dota_neutral_warpine_raider",
	}
	if levelReq < 5 then
		-- Low levels: this took any neutral in range. A creep above level_req cannot be converted
		-- (datafeed level_req 3/4), ancients need the shard, and past max_units each cast just swaps
		-- a creep, so Chen kept re-casting (and returning before Divine Favor). Same limits as below.
		for _, creep in pairs(nearbyNeutrals) do
			if
				Fu.IsValid(creep)
				and controlledCreeps ~= nil
				and #controlledCreeps < maxUnits
				and creep:GetLevel() <= levelReq
				and not creep:IsAncientCreep()
			then
				return BOT_ACTION_DESIRE_HIGH, creep
			end
		end
	else
		if controlledCreeps ~= nil and #controlledCreeps < maxUnits then
			for _, creep in pairs(nearbyNeutrals) do
				if Fu.IsValid(creep) and creep:GetLevel() <= levelReq then
					for _, creepName in pairs(preferredCreepNames) do
						if creep:GetUnitName() == creepName then
							return BOT_ACTION_DESIRE_HIGH, creep
						end
					end
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderDivineFavor()
	if not divineFavorAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, divineFavorAbility:GetCastRange())
	local nearbyAllies = Fu.GetNearbyHeroes(bot, castRange, false, BOT_MODE_NONE)
	for _, allyHero in pairs(nearbyAllies) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsInRange(bot, allyHero, castRange)
			and not allyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not allyHero:HasModifier("modifier_legion_commander_press_the_attack")
			and not allyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not allyHero:HasModifier("modifier_chen_penitence_attack_speed_buff")
			and not allyHero:HasModifier("modifier_chen_divine_favor_armor_buff")
			and not allyHero:IsIllusion()
			and not allyHero:IsInvulnerable()
		then
			if Fu.IsGoingOnSomeone(allyHero) then
				local allyTarget = Fu.GetProperTarget(allyHero)
				if
					Fu.IsValidTarget(allyTarget)
					and Fu.IsCore(allyHero)
					and Fu.IsInRange(allyHero, allyTarget, allyHero:GetCurrentVisionRange())
					and not Fu.IsSuspiciousIllusion(allyTarget)
				then
					return BOT_ACTION_DESIRE_HIGH, allyHero
				end
			end
			local enemiesNearAlly = Fu.GetNearbyHeroes(allyHero, 1200, true, BOT_MODE_NONE)
			if Fu.IsRetreating(allyHero) and allyHero:WasRecentlyDamagedByAnyHero(1.5) then
				if
					enemiesNearAlly ~= nil
					and #enemiesNearAlly >= 1
					and Fu.IsValidHero(enemiesNearAlly[1])
					and Fu.IsInRange(bot, enemiesNearAlly[1], castRange)
					and Fu.IsChasingTarget(enemiesNearAlly[1], allyHero)
					and not Fu.IsDisabled(enemiesNearAlly[1])
					and not Fu.IsTaunted(enemiesNearAlly[1])
					and not Fu.IsSuspiciousIllusion(enemiesNearAlly[1])
					and not enemiesNearAlly[1]:HasModifier("modifier_necrolyte_reapers_scythe")
				then
					-- datafeed: Divine Favor targets allies only (target_team 1); buff the retreating ally, not the chaser
					return BOT_ACTION_DESIRE_HIGH, allyHero
				end
			end
		end
	end
	if Fu.IsDoingRoshan(bot) or Fu.IsDoingTormentor(bot) then
		if
			(Fu.IsRoshan(botTarget) or Fu.IsTormentor(botTarget))
			and Fu.IsInRange(bot, botTarget, castRange)
			and isAttacking
		then
			local weakestUnit = Fu.GetAttackableWeakestUnit(bot, castRange, true, false)
			if weakestUnit ~= nil then
				return BOT_ACTION_DESIRE_HIGH, weakestUnit
			end
		end
	end
	if Fu.IsRetreating(bot) then
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
			then
				local alliesNearChaser = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
				local enemiesNearChaser = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)
				if
					alliesNearChaser ~= nil
					and enemiesNearChaser ~= nil
					and (
						#enemiesNearChaser > #alliesNearChaser and #alliesNearChaser <= 1
						or bot:WasRecentlyDamagedByAnyHero(2)
					)
				then
					-- datafeed: Divine Favor targets allies only; self-cast also buffs all units Chen controls
					return BOT_ACTION_DESIRE_HIGH, bot
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderGatherCreeps()
	if not holyPersuasionAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local totalDistance = 0
		for _, creep in pairs(controlledCreeps) do
			if Fu.IsValid(creep) then
				totalDistance = totalDistance + GetUnitToUnitDistance(bot, creep)
			end
		end
		if controlledCreeps ~= nil and #controlledCreeps > 0 then
			if totalDistance / #controlledCreeps > 1200 then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Hand of God heals every allied hero on the map. It went out only for a core under 50% HP; a support (or
-- Chen) about to die never counted (#47). Supports count under 35% (CastRules.HandOfGodWorth).
local function HandOfGodCandidate(allyHero)
	return Fu.IsValidHero(allyHero)
		and not allyHero:IsIllusion()
		and not allyHero:IsAttackImmune()
		and not allyHero:IsInvulnerable()
		and not allyHero:HasModifier("modifier_necrolyte_reapers_scythe")
		and not allyHero:HasModifier("modifier_oracle_false_promise_timer")
end
local function LogHandOfGod(allyHero, why)
	if DotaTime() >= (bot._ohaHandOfGodLogAt or -999) then
		bot._ohaHandOfGodLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-CHEN] t=%.0f chen hand-of-god ally=%s hp=%.2f core=%s why=%s",
				DotaTime(),
				(string.gsub(allyHero:GetUnitName(), "npc_dota_hero_", "")),
				Fu.GetHP(allyHero),
				tostring(Fu.IsCore(allyHero)),
				why
			)
		)
	end
end
function X.ConsiderHandOfGod()
	if not handOfGodAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local teamFightLocation = Fu.GetTeamFightLocation(bot)
	if teamFightLocation ~= nil then
		local alliesNearFight = Fu.GetAlliesNearLoc(teamFightLocation, 1600)
		for _, allyHero in pairs(alliesNearFight) do
			if
				HandOfGodCandidate(allyHero)
				and CastRules.HandOfGodWorth(Fu.GetHP(allyHero), Fu.IsCore(allyHero), true)
			then
				LogHandOfGod(allyHero, "teamfight")
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if
			HandOfGodCandidate(allyHero)
			and Fu.IsRetreating(allyHero)
			and allyHero:GetActiveModeDesire() >= 0.65
			and allyHero:WasRecentlyDamagedByAnyHero(1)
			and CastRules.HandOfGodWorth(Fu.GetHP(allyHero), Fu.IsCore(allyHero), true)
		then
			local enemiesNearAlly = Fu.GetNearbyHeroes(allyHero, 1200, true, BOT_MODE_NONE)
			if
				enemiesNearAlly ~= nil
				and #enemiesNearAlly >= 1
				and Fu.IsValidHero(enemiesNearAlly[1])
				and Fu.IsChasingTarget(enemiesNearAlly[1], allyHero)
				and not Fu.IsSuspiciousIllusion(enemiesNearAlly[1])
			then
				LogHandOfGod(allyHero, "chased")
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
