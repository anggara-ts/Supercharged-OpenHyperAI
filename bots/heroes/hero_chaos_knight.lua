-- Chaos Knight: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 10, 0 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } }
local tAllAbilityBuildList = { { 1, 2, 3, 3, 3, 6, 3, 2, 2, 2, 6, 1, 1, 1, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 11,023 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_quelling_blade",
	"item_branches",
	"item_gauntlets",
	"item_magic_stick",
	"item_bracer",
	"item_magic_wand",
	"item_power_treads",
	"item_armlet",
	"item_echo_sabre",
	"item_aghanims_shard",
	"item_black_king_bar",
	"item_heart",
	"item_berserkers_sabatons",
	"item_sange_and_yasha",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 1,833 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_quelling_blade",
	"item_gauntlets",
	"item_double_branches",
	"item_circlet",
	"item_bracer",
	"item_magic_wand",
	"item_power_treads",
	"item_armlet",
	"item_echo_sabre",
	"item_manta",
	"item_aghanims_shard",
	"item_heart",
	"item_abyssal_blade",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 29,651 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_quelling_blade",
	"item_gauntlets",
	"item_branches",
	"item_magic_stick",
	"item_bracer",
	"item_magic_wand",
	"item_power_treads",
	"item_armlet",
	"item_echo_sabre",
	"item_aghanims_shard",
	"item_black_king_bar",
	"item_heart",
	"item_sange_and_yasha",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 1,355 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_magic_stick",
	"item_gauntlets",
	"item_quelling_blade",
	"item_branches",
	"item_magic_wand",
	"item_bracer",
	"item_power_treads",
	"item_echo_sabre",
	"item_yasha",
	"item_aghanims_shard",
	"item_manta",
	"item_heart",
	"item_basher",
	"item_harpoon",
	"item_ultimate_scepter",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5 has 995 matches, built from pos 4 (1,355) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_4"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_power_treads", "item_quelling_blade", "item_travel_boots", "item_armlet" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_tank" }, { "item_power_treads", "item_quelling_blade" }
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local chaosBoltAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "chaos_knight")
local realityRiftAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "chaos_knight")
local phantasmAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "chaos_knight")
local talent6 = SafeAbility(bot:GetAbilityByName(sTalentList[6]), "sTalentList[6]", "chaos_knight")
local armageddonAbility =
	SafeAbility(bot:GetAbilityByName("chaos_knight_armageddon"), "chaos_knight_armageddon", "chaos_knight")
local armletItem = nil
local chaosBoltDesire, chaosBoltTarget = 0
local realityRiftDesire, realityRiftTarget = 0
local phantasmDesire = 0
local botTarget
local hpRatio, nearbyEnemies
function X.SkillsComplement()
	X.LogArmageddonResult()
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	local context = AbilityContext.Build(bot)
	botTarget = context.target
	hpRatio = context.hp
	nearbyEnemies = context.enemies
	armletItem = Fu.IsItemAvailable("item_armlet")
	phantasmDesire = X.ConsiderR()
	if phantasmDesire > 0 then
		if armletItem ~= nil and armletItem:IsFullyCastable() and armletItem:GetToggleState() == false then
			bot:ActionQueue_UseAbility(armletItem)
		end
		bot:ActionQueue_UseAbility(phantasmAbility)
		return
	end
	realityRiftDesire, realityRiftTarget = X.ConsiderW()
	if realityRiftDesire > 0 then
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnEntity(realityRiftAbility, realityRiftTarget)
		return
	end
	chaosBoltDesire, chaosBoltTarget = X.ConsiderQ()
	if chaosBoltDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(chaosBoltAbility, chaosBoltTarget)
		return
	end
	local armageddonWhy, armageddonLocation, armageddonTarget = X.ConsiderArmageddon()
	if armageddonWhy ~= nil then
		X.NoteArmageddonCast(armageddonWhy, armageddonLocation, armageddonTarget)
		bot:Action_UseAbilityOnLocation(armageddonAbility, armageddonLocation)
		return
	end
end
-- Ahead, Armageddon (7.42 innate, #47 static check 2027-01-01: never activated). 7052 game files,
-- npc_dota_hero_chaos_knight.txt chaos_knight_armageddon: point, directional, ROOT_DISABLES, AbilityCastPoint 0.4,
-- AbilityCooldown 30, AbilityManaCost 50, charge_speed_multiplier 2, max_charge_time 1.0 (the windup),
-- illusion_radius 1300; abilities_english.txt: "While at least one of Chaos Knight's phantasms is alive, Ahead,
-- Armageddon can be activated to charge over terrain ... Chaos Knight and the illusions will attack units they
-- charge over. Can only be activated once per cast of Phantasm"; stunned, hexed, feared, taunted or rooted during the
-- windup cancels it. The files give no charge length, so CHARGE_REACH is a guess (unverified), and whether a bot's
-- point order runs the windup and the release is unverified too: [SHy-CK] armageddon-result, ~2 s after the cast,
-- prints the cooldown left (cd= above 0: the engine took the cast), how far he moved (moved=) and, for a chase, the
-- distance left to the target (gap=).
-- Used while a Phantasm illusion of his is alive within illusion_radius:
--   chase   the target runs (Fu.IsChasingTarget), is out of reach of his attack and within CHARGE_REACH, and the
--           fight there is not lost (as many of ours as theirs near the target);
--   escape  retreating under 50% HP with an enemy hero within 700 chasing him, hit by a hero in the last 2 s: he
--           charges toward our fountain.
-- [SHy-CK] t= chaos_knight armageddon-cast why=chase|escape target= dist= illusions= (one per cast; the cooldown is
-- 30 s).
X.ARMAGEDDON_CHARGE_REACH = 1400
X.ARMAGEDDON_LOCK = 5
function X.PhantasmIllusionsNear()
	local count = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			unit ~= nil
			and not unit:IsNull()
			and unit:IsAlive()
			and unit:IsIllusion()
			and unit:GetUnitName() == "npc_dota_hero_chaos_knight"
			and GetUnitToUnitDistance(bot, unit) <= 1300
		then
			count = count + 1
		end
	end
	return count
end
function X.ConsiderArmageddon()
	if not Fu.CanCastAbility(armageddonAbility) or bot:IsRooted() then
		return nil
	end
	-- One order per ARMAGEDDON_LOCK seconds: an order the engine does not take is not sent every think (the result
	-- line's cd= tells whether it took it).
	if DotaTime() < (bot._armageddonLockUntil or -99) then
		return nil
	end
	if X.PhantasmIllusionsNear() == 0 then
		return nil
	end
	if Fu.IsGoingOnSomeone(bot) and Fu.IsValidHero(botTarget) and not Fu.IsSuspiciousIllusion(botTarget) then
		local dist = GetUnitToUnitDistance(bot, botTarget)
		if
			dist > bot:GetAttackRange() + 250
			and dist <= X.ARMAGEDDON_CHARGE_REACH
			and Fu.IsChasingTarget(bot, botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			local oursNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			local theirsNearTarget = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if #oursNearTarget >= #theirsNearTarget then
				return "chase", botTarget:GetExtrapolatedLocation(armageddonAbility:GetCastPoint() + 0.5), botTarget
			end
		end
	end
	if Fu.IsRetreating(bot) and hpRatio < 0.5 and bot:WasRecentlyDamagedByAnyHero(2) then
		for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 700, true, BOT_MODE_NONE)) do
			if
				Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
			then
				return "escape",
					Fu.Site.GetXUnitsTowardsLocation(bot, Fu.GetTeamFountain(), X.ARMAGEDDON_CHARGE_REACH),
					enemyHero
			end
		end
	end
	return nil
end
function X.NoteArmageddonCast(why, location, target)
	bot._armageddonLockUntil = DotaTime() + X.ARMAGEDDON_LOCK
	bot._armageddonCast = {
		t = DotaTime(),
		why = why,
		from = bot:GetLocation(),
		target = target,
	}
	print(
		string.format(
			"[SHy-CK] t=%.0f chaos_knight armageddon-cast why=%s target=%s dist=%.0f aim=%.0f illusions=%d",
			DotaTime(),
			why,
			target ~= nil and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-",
			target ~= nil and GetUnitToUnitDistance(bot, target) or -1,
			GetUnitToLocationDistance(bot, location),
			X.PhantasmIllusionsNear()
		)
	)
end
function X.LogArmageddonResult()
	local cast = bot._armageddonCast
	if cast == nil or DotaTime() < cast.t + 2 then
		return
	end
	bot._armageddonCast = nil
	local target = cast.target
	local targetOk = target ~= nil and not target:IsNull() and target:IsAlive() and target:CanBeSeen()
	print(
		string.format(
			"[SHy-CK] t=%.0f chaos_knight armageddon-result why=%s moved=%.0f gap=%s cd=%.0f alive=%s",
			DotaTime(),
			cast.why,
			GetUnitToLocationDistance(bot, cast.from),
			targetOk and string.format("%.0f", GetUnitToUnitDistance(bot, target)) or "-",
			armageddonAbility:GetCooldownTimeRemaining(),
			tostring(bot:IsAlive())
		)
	)
end
function X.ConsiderQ()
	if not chaosBoltAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = chaosBoltAbility:GetCastRange()
	local castPoint = chaosBoltAbility:GetCastPoint()
	local abilityLevel = chaosBoltAbility:GetLevel()
	-- datafeed: damage is random between damage_min (90/120/150/180) and damage_max; a sure kill needs the
	-- minimum (the old hard-coded formula ran above it)
	local damage = chaosBoltAbility:GetSpecialValueInt("damage_min")
	local enemiesInCastRange = Fu.GetNearbyHeroes(bot, castRange + 99, true, BOT_MODE_NONE)
	local enemiesNearby = Fu.GetNearbyHeroes(bot, 880, true, BOT_MODE_NONE)
	if #enemiesInCastRange > 0 then
		for i = 1, #enemiesInCastRange do
			if
				Fu.IsValid(enemiesInCastRange[i])
				and Fu.CanCastOnNonMagicImmune(enemiesInCastRange[i])
				and Fu.CanCastOnTargetAdvanced(enemiesInCastRange[i])
				and enemiesInCastRange[i]:GetHealth() < enemiesInCastRange[i]:GetActualIncomingDamage(
					damage,
					DAMAGE_TYPE_MAGICAL
				)
				and GetUnitToUnitDistance(enemiesInCastRange[i], bot) > bot:GetAttackRange() + 60
				and not Fu.IsDisabled(enemiesInCastRange[i])
			then
				return BOT_ACTION_DESIRE_HIGH, enemiesInCastRange[i]
			end
		end
	end
	if #enemiesNearby > 0 then
		for i = 1, #enemiesNearby do
			if
				Fu.IsValid(enemiesNearby[i])
				and Fu.CanCastOnNonMagicImmune(enemiesNearby[i])
				and Fu.CanCastOnTargetAdvanced(enemiesNearby[i])
				and enemiesNearby[i]:IsChanneling()
			then
				return BOT_ACTION_DESIRE_HIGH, enemiesNearby[i]
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) and DotaTime() > 4 * 60 then
		local strongestEnemy = nil
		local maxDamage = 0
		for _, enemy in pairs(enemiesInCastRange) do
			if
				Fu.IsValid(enemy)
				and Fu.CanCastOnNonMagicImmune(enemy)
				and Fu.CanCastOnTargetAdvanced(enemy)
				and not Fu.IsDisabled(enemy)
				and not enemy:IsDisarmed()
			then
				local estimatedDamage = enemy:GetEstimatedDamageToTarget(false, bot, 3.0, DAMAGE_TYPE_ALL)
				if estimatedDamage > maxDamage then
					maxDamage = estimatedDamage
					strongestEnemy = enemy
				end
			end
		end
		if strongestEnemy ~= nil then
			return BOT_ACTION_DESIRE_HIGH, strongestEnemy
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:IsDisarmed()
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsRetreating(bot) then
		if
			Fu.IsValid(enemiesInCastRange[1])
			and Fu.CanCastOnNonMagicImmune(enemiesInCastRange[1])
			and Fu.CanCastOnTargetAdvanced(enemiesInCastRange[1])
			and not Fu.IsDisabled(enemiesInCastRange[1])
			and not enemiesInCastRange[1]:IsDisarmed()
			and GetUnitToUnitDistance(bot, enemiesInCastRange[1]) <= castRange - 60
		then
			return BOT_ACTION_DESIRE_HIGH, enemiesInCastRange[1]
		end
	end
	if bot:GetActiveMode() == BOT_MODE_ROSHAN and bot:GetMana() > 400 then
		local attackTarget = bot:GetAttackTarget()
		if
			attackTarget ~= nil
			and attackTarget:IsAlive()
			and Fu.GetHP(attackTarget) > 0.2
			and not Fu.IsDisabled(attackTarget)
			and not attackTarget:IsDisarmed()
		then
			return BOT_ACTION_DESIRE_LOW, attackTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderW()
	if not realityRiftAbility:IsFullyCastable() or bot:IsRooted() then
		return BOT_ACTION_DESIRE_NONE
	end
	local castRange = realityRiftAbility:GetCastRange()
	local castPoint = realityRiftAbility:GetCastPoint()
	local abilityLevel = realityRiftAbility:GetLevel()
	local damage = 0
	local hasTalent6 = talent6:IsTrained()
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(botTarget, bot, castRange + 50)
			and (not Fu.IsInRange(bot, botTarget, 200) or not botTarget:HasModifier(
				"modifier_chaos_knight_reality_rift"
			))
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsRetreating(bot) then
		local retreatEnemies = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
		local laneCreepsInRange = bot:GetNearbyLaneCreeps(castRange, true)
		if retreatEnemies[1] ~= nil and laneCreepsInRange[1] ~= nil then
			for _, creep in pairs(laneCreepsInRange) do
				if
					retreatEnemies[1]:IsFacingLocation(bot:GetLocation(), 30)
					and bot:IsFacingLocation(creep:GetLocation(), 30)
					and GetUnitToUnitDistance(bot, creep) >= 650
				then
					return BOT_ACTION_DESIRE_LOW, creep
				end
			end
		end
	end
	if nearbyEnemies[1] == nil and bot:GetAttackDamage() >= 150 then
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(1000, true)
		for i = 1, #enemyLaneCreeps do
			local creep = enemyLaneCreeps[#enemyLaneCreeps - i + 1]
			if
				Fu.IsValid(creep)
				and not creep:HasModifier("modifier_fountain_glyph")
				and Fu.IsKeyWordUnit("ranged", creep)
				and GetUnitToUnitDistance(bot, creep) >= 350
			then
				return BOT_ACTION_DESIRE_LOW, creep
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, 800)
			and Fu.CanBeAttacked(botTarget)
			and Fu.GetHP(botTarget) > 0.5
			and Fu.IsAttacking(bot)
			and (Fu.IsEarlyGame() or Fu.IsMidGame())
			and Fu.GetManaAfter(phantasmAbility:GetManaCost()) > 0.35
		then
			-- fix: Reality Rift is unit-target (behavior 8); this returned no target
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, 800)
			and Fu.CanBeAttacked(botTarget)
			and Fu.GetHP(botTarget) > 0.5
			and Fu.IsAttacking(bot)
			and (Fu.IsEarlyGame() or Fu.IsMidGame())
		then
			-- fix: Reality Rift is unit-target (behavior 8); this returned no target
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderR()
	if not phantasmAbility:IsFullyCastable() or bot:DistanceFromFountain() < 500 then
		return BOT_ACTION_DESIRE_NONE
	end
	local nearbyEnemyList = Fu.GetEnemyList(bot, 1600)
	local nearbyTowers = bot:GetNearbyTowers(700, true)
	local nearbyBarracks = bot:GetNearbyBarracks(400, true)
	local allyLaneCreeps = bot:GetNearbyLaneCreeps(1000, false)
	local engageRange = realityRiftAbility:IsFullyCastable() and 1200 or 900
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, engageRange)
			and Fu.CanCastOnMagicImmune(botTarget)
			and (Fu.GetHP(botTarget) > 0.5 or hpRatio < 0.7 or #nearbyEnemyList >= 2)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		if #nearbyEnemyList >= 2 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsPushing(bot) and DotaTime() > 8 * 30 then
		if (#nearbyTowers >= 1 or #nearbyBarracks >= 1) and #allyLaneCreeps >= 2 then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if
		bot:GetActiveMode() == BOT_MODE_RETREAT
		and hpRatio >= 0.5
		and Fu.IsValidHero(nearbyEnemyList[1])
		and GetUnitToUnitDistance(bot, nearbyEnemyList[1]) <= 700
	then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
