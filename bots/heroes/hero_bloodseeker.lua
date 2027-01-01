-- Bloodseeker: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local CastRules = require(GetScriptDirectory() .. "/lib/systems/hero_cast_rules")
local BloodRite = require(GetScriptDirectory() .. "/lib/systems/blood_rite")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } },
	{ ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } },
}
local tAllAbilityBuildList =
	{ { 2, 3, 2, 1, 2, 6, 2, 1, 1, 1, 6, 3, 3, 3, 6 }, { 2, 3, 2, 1, 2, 6, 2, 1, 1, 1, 6, 3, 3, 3, 6 } }
local nAbilityBuildList = tAllAbilityBuildList[2]
if sRole == "pos_1" then
	nAbilityBuildList = tAllAbilityBuildList[1]
end
if sRole == "pos_2" then
	nAbilityBuildList = tAllAbilityBuildList[1]
end
if sRole == "pos_3" then
	nAbilityBuildList = tAllAbilityBuildList[2]
end
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
if sRole == "pos_1" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
end
if sRole == "pos_2" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
end
if sRole == "pos_3" then
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
local sUtility = "item_team_aura"
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 32,601 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_phase_boots",
	"item_mjollnir",
	"item_sange_and_yasha",
	"item_black_king_bar",
	"item_basher",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_blade_mail",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 9,329 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_phase_boots",
	"item_blade_mail",
	"item_mjollnir",
	"item_black_king_bar",
	"item_basher",
	"item_ultimate_scepter",
	"item_aghanims_shard",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_butterfly",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 8,023 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_quelling_blade",
	"item_double_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_phase_boots",
	"item_blade_mail",
	"item_black_king_bar",
	sUtility,
	"item_basher",
	"item_ultimate_scepter",
	"item_aghanims_shard",
	"item_abyssal_blade",
	"item_ultimate_scepter_2",
	"item_butterfly",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 1,451 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_branches",
	"item_quelling_blade",
	"item_magic_stick",
	"item_magic_wand",
	"item_phase_boots",
	"item_blade_mail",
	"item_ultimate_scepter",
	sUtility,
	"item_ultimate_scepter_2",
	"item_abyssal_blade",
	"item_rod_of_atos",
	"item_butterfly",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5 has 914 matches, built from pos 4 (1,451) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_4"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_power_treads", "item_quelling_blade", "item_abyssal_blade", "item_magic_wand" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_melee_carry" }, { "item_power_treads", "item_quelling_blade" }
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local bloodrageAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "bloodseeker")
local bloodRiteAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "bloodseeker")
local ruptureAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "bloodseeker")
local bloodrageDesire = 0
local bloodRiteDesire, bloodRiteLocation, bloodRiteFacts = 0
local ruptureDesire, ruptureTarget = 0
local botTarget
local isAttacking
function X.SkillsComplement()
	BloodRite.Watch(bot, bloodRiteAbility)
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	isAttacking = Fu.IsAttacking(bot)
	local context = AbilityContext.Build(bot)
	botTarget = context.target
	ruptureDesire, ruptureTarget = X.ConsiderR()
	if ruptureDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnEntity(ruptureAbility, ruptureTarget)
		return
	end
	bloodrageDesire = X.ConsiderQ()
	if bloodrageDesire > 0 then
		bot:Action_ClearActions(false)
		bot:ActionQueue_UseAbility(bloodrageAbility)
		return
	end
	bloodRiteDesire, bloodRiteLocation, bloodRiteFacts = X.ConsiderW()
	if bloodRiteDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnLocation(bloodRiteAbility, bloodRiteLocation)
		if bloodRiteFacts ~= nil then
			BloodRite.Ordered(bot, bloodRiteLocation, bloodRiteFacts)
		end
		return
	end
end
function X.ConsiderQ()
	if not bloodrageAbility:IsFullyCastable() then
		return 0
	end
	if bot:HasModifier("modifier_bloodseeker_bloodrage") then
		return 0
	end
	local attackDamage = bot:GetAttackDamage()
	if Fu.IsInTeamFight(bot, 1200) or Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		local nearbyEnemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE)
		if #nearbyEnemies >= 1 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if Fu.IsValidHero(botTarget) and Fu.CanCastOnMagicImmune(botTarget) and Fu.IsInRange(botTarget, bot, 600) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsValid(botTarget) and botTarget:GetTeam() == TEAM_NEUTRAL then
		local nearbyCreeps = bot:GetNearbyCreeps(1000, true)
		for _, creep in pairs(nearbyCreeps) do
			if Fu.IsValid(creep) and not Fu.CanKillTarget(creep, attackDamage, DAMAGE_TYPE_PHYSICAL) then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, bot:GetAttackRange())
			and Fu.IsHittingRoshan(bot)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, bot:GetAttackRange()) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if X.ConsiderBloodrageClear(attackDamage) then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Bloodrage on a wave or a camp at level 3+ (#47, maintainer 2026-12-23; values: CastRules.BloodrageClear, datafeed
-- hero_id=4). Only while attacking, so the 8 s of attack speed go into the creeps.
local bloodrageClearLogAt = -math.huge
function X.ConsiderBloodrageClear(attackDamage)
	local level = bloodrageAbility:GetLevel()
	if level < CastRules.BLOODRAGE_CLEAR_LEVEL or not isAttacking then
		return false
	end
	local farming, pushing, defending = Fu.IsFarming(bot), Fu.IsPushing(bot), Fu.IsDefending(bot)
	if not (farming or pushing or defending) then
		return false
	end
	local creeps, creepHp = 0, 0
	for _, creep in ipairs(bot:GetNearbyCreeps(bot:GetAttackRange() + 300, true) or {}) do
		if Fu.IsValid(creep) and creep:CanBeSeen() then
			creeps = creeps + 1
			creepHp = creepHp + creep:GetHealth()
		end
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
	local hp = Fu.GetHP(bot)
	local cast = CastRules.BloodrageClear({
		level = level,
		laning = Fu.IsInLaningPhase(),
		farming = farming,
		pushing = pushing,
		defending = defending,
		enemyHeroes = #enemyHeroes,
		creeps = creeps,
		creepHp = creepHp,
		attackDamage = attackDamage,
		hp = hp,
	})
	if cast and DotaTime() - bloodrageClearLogAt >= 10 then
		bloodrageClearLogAt = DotaTime()
		print(string.format(
			"[SHy-BLOODSEEKER] t=%.0f bloodseeker bloodrage-clear creeps=%d creepHp=%d hp=%.2f mode=%s level=%d cost=%.1f",
			DotaTime(),
			creeps,
			creepHp,
			hp,
			farming and "farm" or pushing and "push" or "defend",
			level,
			-- damage_pct: % of max HP lost per second (datafeed hero_id=4: 1.2).
			bloodrageAbility:GetSpecialValueFloat("damage_pct")
		))
	end
	return cast
end
-- Desire, location and, for a ring on enemy heroes, the facts for its log lines (bots/lib/systems/blood_rite.lua, which
-- also aims it).
function X.ConsiderW()
	if not bloodRiteAbility:IsFullyCastable() then
		return 0
	end
	local radius = 600
	local castRange = bloodRiteAbility:GetCastRange()
	local castPoint = bloodRiteAbility:GetCastPoint()
	local manaCost = bloodRiteAbility:GetManaCost()
	local damage = bloodRiteAbility:GetSpecialValueInt("damage")
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	local nearbyAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValid(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_PURE)
		then
			local castLocation, facts = BloodRite.Aim(bot, enemyHero, bloodRiteAbility, "kill")
			if castLocation ~= nil then
				return BOT_ACTION_DESIRE_HIGH, castLocation, facts
			end
		end
	end
	if bot:GetActiveMode() == BOT_MODE_LANING and Fu.IsAllowedToSpam(bot, manaCost) then
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), 1000, radius / 2, castPoint, damage)
		if aoeLocation.count >= 4 then
			return BOT_ACTION_DESIRE_MODERATE, aoeLocation.targetloc
		end
	end
	-- Parenthesised: without them "or" let this fire with no push/defend at all whenever no enemy hero was near.
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot))
		and Fu.IsAllowedToSpam(bot, manaCost)
		and (nearbyEnemies == nil or #nearbyEnemies == 0)
		and #nearbyAllies <= 2
	then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), 1000, radius / 2, castPoint, damage)
		if aoeLocation.count >= 4 and #nearbyLaneCreeps >= 4 then
			return BOT_ACTION_DESIRE_MODERATE, aoeLocation.targetloc
		end
	end
	if Fu.IsRetreating(bot) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValid(enemyHero)
				and bot:WasRecentlyDamagedByHero(enemyHero, 1.0)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
			then
				return BOT_ACTION_DESIRE_HIGH, bot:GetLocation(), { why = "retreat" }
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation =
			bot:FindAoELocation(true, true, bot:GetLocation(), castRange - 200, radius / 2, castPoint, 0)
		if aoeLocation.count >= 2 then
			local castableEnemyCount = Fu.GetInvUnitInLocCount(bot, castRange, radius / 2, aoeLocation.targetloc, false)
			if castableEnemyCount >= aoeLocation.count then
				return BOT_ACTION_DESIRE_MODERATE, aoeLocation.targetloc, { why = "fight" }
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange + radius)
		then
			local castLocation, facts = BloodRite.Aim(bot, botTarget, bloodRiteAbility, "chase")
			if castLocation ~= nil then
				return BOT_ACTION_DESIRE_HIGH, castLocation, facts
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and Fu.IsHittingRoshan(bot) then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderR()
	if not ruptureAbility:IsFullyCastable() then
		return 0
	end
	local castRange = ruptureAbility:GetCastRange()
	local castPoint = ruptureAbility:GetCastPoint()
	local manaCost = ruptureAbility:GetManaCost()
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange + 200, true, BOT_MODE_NONE)
	-- fix: Rupture has DOTA_UNIT_TARGET_FLAG_MAGIC_IMMUNE_ENEMIES / SPELL_IMMUNITY_ENEMIES_YES (game data),
	-- so the three target checks below now accept BKB heroes (was CanCastOnNonMagicImmune).
	if Fu.IsRetreating(bot) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				bot:WasRecentlyDamagedByHero(enemyHero, 1.0)
				and Fu.CanCastOnMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and not enemyHero:HasModifier("modifier_bloodseeker_bloodrage")
				and not enemyHero:HasModifier("modifier_bloodseeker_rupture")
			then
				return BOT_ACTION_DESIRE_MODERATE, enemyHero
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.CanCastOnMagicImmune(enemyHero)
				and Fu.CanCastOnTargetAdvanced(enemyHero)
				and Fu.Role.IsCarry(enemyHero:GetUnitName())
				and not enemyHero:HasModifier("modifier_bloodseeker_bloodrage")
				and not enemyHero:HasModifier("modifier_bloodseeker_rupture")
				and not Fu.IsDisabled(enemyHero)
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange + 100)
			and not botTarget:HasModifier("modifier_bloodseeker_bloodrage")
			and not botTarget:HasModifier("modifier_bloodseeker_rupture")
			and not Fu.IsDisabled(botTarget)
		then
			local alliesNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			if alliesNearTarget ~= nil and #alliesNearTarget >= 2 then
				return BOT_ACTION_DESIRE_HIGH, botTarget
			end
			-- fix: a0 counts Bloodseeker himself, so ">= 2" meant a solo gank never ruptured. Alone,
			-- rupture a target already below half HP (it cannot run without bleeding), or one running from him at
			-- any HP: Rupture deals 45/50/55% of the distance moved for 7/9/11 s (datafeed hero_id=4), so a fleeing
			-- hero either bleeds or stops for his hits (live game 236, 10:45-11:15: he chased Windranger from 93% to
			-- 37% HP before the first Rupture).
			local fleeing = Fu.IsChasingTarget(bot, botTarget)
			if (Fu.GetHP(botTarget) < 0.5 or fleeing) and not Fu.IsSuspiciousIllusion(botTarget) then
				if DotaTime() >= (bot._bsRuptureLogAt or -999) then
					bot._bsRuptureLogAt = DotaTime() + 10
					pcall(
						print,
						string.format(
							"[SHy-BLOODSEEKER] t=%.0f rupture solo %s hp=%.2f fleeing=%s",
							DotaTime(),
							(string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", "")),
							Fu.GetHP(botTarget),
							tostring(fleeing)
						)
					)
				end
				return BOT_ACTION_DESIRE_HIGH, botTarget
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
return X
