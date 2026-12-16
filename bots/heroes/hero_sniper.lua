-- Sniper: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local ChargeTracker = require(GetScriptDirectory() .. "/lib/systems/charge_tracker")
local LaneShrapnelRules = require(GetScriptDirectory() .. "/lib/systems/sniper_lane_shrapnel_rules")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } }
local tAllAbilityBuildList = { { 1, 2, 1, 3, 1, 6, 1, 2, 2, 2, 6, 3, 3, 3, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- Stratz 7.42, week of 19 Nov 2026: pos 1, 51,071 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_slippers",
	"item_circlet",
	"item_double_branches",
	"item_faerie_fire",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_mjollnir",
	"item_hurricane_pike",
	"item_lesser_crit",
	"item_aghanims_shard",
	"item_monkey_king_bar",
	"item_greater_crit",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_desolator",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 2, 243,494 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_slippers",
	"item_circlet",
	"item_double_branches",
	"item_faerie_fire",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_maelstrom",
	"item_ultimate_scepter",
	"item_hurricane_pike",
	"item_mjollnir",
	"item_lesser_crit",
	"item_aghanims_shard",
	"item_greater_crit",
	"item_satanic",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_moon_shard",
	"item_desolator",
	"item_travel_boots_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 50,471 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_phylactery",
	"item_ultimate_scepter",
	"item_force_staff",
	"item_greater_crit",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hurricane_pike",
	"item_mask_of_madness",
	"item_moon_shard",
	"item_soul_booster",
	"item_octarine_core",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5, 21,105 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_circlet",
	"item_slippers",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_dragon_lance",
	"item_ultimate_scepter",
	"item_force_staff",
	"item_invis_sword",
	"item_greater_crit",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hurricane_pike",
	"item_silver_edge",
	"item_mask_of_madness",
	"item_moon_shard",
	"item_soul_booster",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 3, 12,534 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_slippers",
	"item_circlet",
	"item_branches",
	"item_faerie_fire",
	"item_wraith_band",
	"item_magic_wand",
	"item_power_treads",
	"item_maelstrom",
	"item_ultimate_scepter",
	"item_invis_sword",
	"item_mjollnir",
	"item_greater_crit",
	"item_silver_edge",
	"item_moon_shard",
	"item_travel_boots",
	"item_ultimate_scepter_2",
	"item_hurricane_pike",
	"item_mask_of_madness",
	"item_aghanims_shard",
	"item_travel_boots_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_mjollnir", "item_magic_wand", "item_greater_crit", "item_hand_of_midas" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mid" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minion)
	Minion.MinionThink(minion)
end
local shrapnelAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "sniper")
local takeAimAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[3]), "sAbilityList[3]", "sniper")
-- Shard: Concussive Grenade (#184), by name: the slot list only lines up while the granted spell sits in slot 3.
local concussiveGrenadeAbility =
	SafeAbility(bot:GetAbilityByName("sniper_concussive_grenade"), "sniper_concussive_grenade", "sniper")
local assassinateAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "sniper")
local shrapnelDesire, shrapnelLocation
local takeAimDesire
local assassinateDesire, assassinateTarget
local concussiveGrenadeDesire, concussiveGrenadeLocation
local retainMana, botLevel, nearbyEnemies
local lastShrapnelTime = 0
local lastShrapnelLocation = Vector(0, 0)
local botTarget
function X.SkillsComplement()
	X.ConsiderTarget()
	Fu.ConsiderForMkbDisassembleMask(bot)
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	local context = AbilityContext.Build(bot)
	retainMana = 280
	botLevel = context.level
	botTarget = context.target
	nearbyEnemies = context.enemies
	assassinateDesire, assassinateTarget = X.ConsiderR()
	if assassinateDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(assassinateAbility, assassinateTarget)
		return
	end
	takeAimDesire = X.ConsiderE()
	if takeAimDesire > 0 then
		bot:Action_ClearActions(false)
		bot:ActionQueue_UseAbility(takeAimAbility)
		return
	end
	shrapnelDesire, shrapnelLocation = X.ConsiderQ()
	if shrapnelDesire > 0 then
		pcall(ChargeTracker.Issued, bot, shrapnelAbility)
		Fu.SetQueuePtToINT(bot, false)
		bot:ActionQueue_UseAbilityOnLocation(shrapnelAbility, shrapnelLocation)
		lastShrapnelTime = DotaTime()
		lastShrapnelLocation = shrapnelLocation
		return
	end
	local grenadeWhy
	concussiveGrenadeDesire, concussiveGrenadeLocation, grenadeWhy = X.ConsiderAS()
	if concussiveGrenadeDesire > 0 then
		-- [SHy-GRANTED] the order, at most once per 3 s (a refused order repeats every think); the retreat branch
		-- also prints [SHy-SNIPER].
		if DotaTime() >= (bot._grantedLogAt or -999) then
			bot._grantedLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-GRANTED] t=%.0f sniper cast=sniper_concussive_grenade why=%s dist=%d hp=%.2f",
					DotaTime(),
					grenadeWhy or "-",
					math.floor(GetUnitToLocationDistance(bot, concussiveGrenadeLocation)),
					Fu.GetHP(bot)
				)
			)
		end
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(concussiveGrenadeAbility, concussiveGrenadeLocation)
		return
	end
end
function X.ConsiderTarget()
	if not Fu.IsRunning(bot) or bot:HasModifier("modifier_item_hurricane_pike_range") then
		return
	end
	local attackRange = bot:GetAttackRange() + 60
	if attackRange > 1600 then
		attackRange = 1600
	end
	local weakestUnit = Fu.GetAttackableWeakestUnit(bot, attackRange, true, true)
	local newTarget = nil
	if
		Fu.IsValidHero(botTarget)
		and GetUnitToUnitDistance(botTarget, bot) > attackRange
		and Fu.IsValidHero(weakestUnit)
	then
		newTarget = weakestUnit
		bot:SetTarget(newTarget)
		return
	end
end
function X.ConsiderQ()
	if not shrapnelAbility:IsFullyCastable() or DotaTime() - lastShrapnelTime < 1.5 then
		return 0
	end
	local castRange = 1600
	local abilityLevel = shrapnelAbility:GetLevel()
	local damage = (15 + 20 * (abilityLevel - 1)) * 11
	local radius = shrapnelAbility:GetAOERadius()
	local castPoint = shrapnelAbility:GetCastPoint()
	-- Lane Shrapnel while our wave wins next to the enemy laner (#71, maintainer live game 173).
	local okLane, laneDesire, laneLocation = pcall(X.ConsiderLaneQ, radius)
	if okLane and laneDesire ~= nil and laneDesire > 0 then
		return laneDesire, laneLocation
	end
	local botLocation = bot:GetLocation()
	local laneCreeps = bot:GetNearbyLaneCreeps(1600, true)
	local enemyHeroes = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	local creepAoe = bot:FindAoELocation(true, false, botLocation, castRange, radius, 0.8, 0)
	local creepAoeCount = creepAoe.count
	if creepAoe == nil or Fu.GetInLocLaneCreepCount(bot, 1600, radius, creepAoe.targetloc) <= 2 then
		creepAoeCount = 0
	end
	local heroAoe = bot:FindAoELocation(true, true, botLocation, castRange, radius - 30, 0.8, 0)
	-- Typo fix: the field is .count (FindAoELocation); .cout was always nil, so this 2+ hero Shrapnel never fired.
	if
		#enemyHeroes >= 2
		and (heroAoe.count ~= nil and heroAoe.count >= 2)
		and bot:GetActiveMode() ~= BOT_MODE_LANING
		and (bot:GetActiveMode() ~= BOT_MODE_RETREAT or bot:GetActiveMode() == BOT_MODE_RETREAT and bot:GetActiveModeDesire() < 0.6)
		and not X.IsAbiltyQCastedHere(heroAoe.targetloc, radius)
	then
		X.LogFightShrapnel(nil, "aoe2", heroAoe.targetloc)
		return BOT_ACTION_DESIRE_HIGH, heroAoe.targetloc
	end
	if
		Fu.IsValidHero(botTarget)
		and not botTarget:HasModifier("modifier_sniper_shrapnel_slow")
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Fu.IsInRange(botTarget, bot, castRange + 300)
		and (abilityLevel >= 3 or bot:GetMana() >= retainMana)
		and not X.IsAbiltyQCastedHere(botTarget:GetLocation(), radius)
		and not Fu.IsSuspiciousIllusion(botTarget)
		and not X.FightRecastBlocked(botTarget, radius)
	then
		if
			botTarget:IsFacingLocation(Fu.GetEnemyFountain(), 30)
			and Fu.GetHP(botTarget) < 0.4
			and Fu.IsRunning(botTarget)
		then
			for offset = 0, 800, 200 do
				local aheadLocation =
					Fu.GetLocationTowardDistanceLocation(botTarget, Fu.GetEnemyFountain(), radius + 800 - offset)
				if GetUnitToLocationDistance(bot, aheadLocation) <= castRange + 200 then
					X.LogFightShrapnel(botTarget, "ahead", aheadLocation)
					return BOT_ACTION_DESIRE_HIGH, aheadLocation
				end
			end
		end
		-- Fleeing toward his fountain (live game 184): the escape side, plus his walk during the cast and the delay.
		if botTarget:IsFacingLocation(Fu.GetEnemyFountain(), 45) and Fu.IsMoving(botTarget) then
			local escapeSpot, escapeAim = X.EscapeSpot(botTarget, radius, LaneShrapnelRules.LEAD)
			if not X.IsAbiltyQCastedHere(escapeSpot, radius) then
				X.LogFightShrapnel(botTarget, escapeAim, escapeSpot)
				return BOT_ACTION_DESIRE_HIGH, escapeSpot
			end
		end
		local predictedLocation = Fu.GetCorrectLoc(botTarget, castPoint + 1.8)
		if
			Fu.GetLocationToLocationDistance(botTarget:GetLocation(), predictedLocation) > 300
			and botTarget:GetMovementDirectionStability() > 0.4
		then
			X.LogFightShrapnel(botTarget, "predict", predictedLocation)
			return BOT_ACTION_DESIRE_HIGH, predictedLocation
		end
		local distance = GetUnitToUnitDistance(bot, botTarget)
		if botTarget:IsFacingLocation(botLocation, 30) and Fu.IsMoving(botTarget) then
			if distance > 400 then
				distance = distance - 200
			end
			local towardSpot = Fu.GetUnitTowardDistanceLocation(bot, botTarget, distance)
			X.LogFightShrapnel(botTarget, "toward", towardSpot)
			return BOT_ACTION_DESIRE_HIGH, towardSpot
		end
		if bot:IsFacingLocation(botTarget:GetLocation(), 30) then
			if distance <= castRange - 200 then
				distance = distance + 400
			else
				distance = castRange + 300
			end
			local beyondSpot = Fu.GetUnitTowardDistanceLocation(bot, botTarget, distance)
			X.LogFightShrapnel(botTarget, "beyond", beyondSpot)
			return BOT_ACTION_DESIRE_HIGH, beyondSpot
		end
		local escapeSideSpot = Fu.GetLocationTowardDistanceLocation(botTarget, Fu.GetEnemyFountain(), radius / 2)
		X.LogFightShrapnel(botTarget, "escape", escapeSideSpot)
		return BOT_ACTION_DESIRE_HIGH, escapeSideSpot
	end
	if Fu.IsRetreating(bot) and not bot:IsInvisible() then
		local retreatAoe = bot:FindAoELocation(true, true, botLocation, castRange - 400, radius, 1.5, 0)
		if retreatAoe.count >= 2 and not X.IsAbiltyQCastedHere(retreatAoe.targetloc, radius) then
			X.LogFightShrapnel(nil, "retreat-aoe", retreatAoe.targetloc)
			return BOT_ACTION_DESIRE_HIGH, retreatAoe.targetloc
		end
		if bot:GetActiveModeDesire() > 0.8 then
			local closeEnemies = Fu.GetNearbyHeroes(bot, 800, true, BOT_MODE_NONE)
			for _, enemyHero in pairs(closeEnemies) do
				if
					Fu.IsValid(enemyHero)
					and bot:WasRecentlyDamagedByHero(enemyHero, 2.0)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
				then
					local midpoint = (botLocation + enemyHero:GetLocation()) / 2
					if not X.IsAbiltyQCastedHere(midpoint, radius) and not X.FightRecastBlocked(enemyHero, radius) then
						X.LogFightShrapnel(enemyHero, "retreat-mid", midpoint)
						return BOT_ACTION_DESIRE_HIGH, midpoint
					end
				end
			end
		end
	end
	if
		#nearbyEnemies == 0
		and abilityLevel >= 3
		and bot:GetActiveMode() ~= BOT_MODE_ATTACK
		and bot:GetActiveMode() ~= BOT_MODE_LANING
		and bot:GetMana() >= retainMana
		and #laneCreeps >= 2
		and creepAoeCount >= 5
		and (botLevel < 25 or creepAoeCount >= 7)
		and (botLevel < 20 or GetUnitToLocationDistance(bot, creepAoe.targetloc) >= 1100)
		and not X.IsAbiltyQCastedHere(creepAoe.targetloc, radius)
	then
		return BOT_ACTION_DESIRE_HIGH, creepAoe.targetloc
	end
	if Fu.IsFarming(bot) and bot:GetMana() >= retainMana then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(800)
		if
			#neutralCreeps >= 4
			and Fu.IsValid(botTarget)
			and not Fu.CanKillTarget(botTarget, bot:GetAttackDamage() * 3.88, DAMAGE_TYPE_PHYSICAL)
		then
			local neutralAoe = bot:FindAoELocation(true, false, botLocation, castRange, radius, 0.8, 0)
			if neutralAoe.count >= 5 then
				return BOT_ACTION_DESIRE_HIGH, neutralAoe.targetloc
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		local attackTarget = bot:GetAttackTarget()
		if
			Fu.IsValid(attackTarget)
			and Fu.IsRoshan(attackTarget)
			and Fu.IsInRange(attackTarget, bot, castRange)
			and Fu.GetManaAfter(shrapnelAbility:GetManaCost()) > 0.4
			and not attackTarget:HasModifier("modifier_sniper_shrapnel_slow")
			and not X.IsAbiltyQCastedHere(attackTarget:GetLocation(), radius)
		then
			return BOT_ACTION_DESIRE_HIGH, attackTarget:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(botTarget, bot, radius)
			and Fu.IsAttacking(bot)
			and not botTarget:HasModifier("modifier_sniper_shrapnel_slow")
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if
		Fu.IsFarming(bot)
		and #nearbyEnemies == 0
		and Fu.GetManaAfter(shrapnelAbility:GetManaCost()) > 0.4
		and (ChargeTracker.Count(bot, shrapnelAbility) or 0) >= 2
	then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(castRange)
		if #neutralCreeps >= 3 then
			local neutralAoe = bot:FindAoELocation(true, false, botLocation, castRange, radius, 0.8, 0)
			if neutralAoe.count >= 3 and not X.IsAbiltyQCastedHere(neutralAoe.targetloc, radius) then
				return BOT_ACTION_DESIRE_HIGH, neutralAoe.targetloc
			end
		end
	end
	return 0
end
function X.ConsiderE()
	if not takeAimAbility:IsFullyCastable() or bot:IsDisarmed() then
		return 0
	end
	local attackRange = bot:GetAttackRange()
	local abilityLevel = takeAimAbility:GetLevel()
	local attackDamage = bot:GetAttackDamage()
	local attackTarget = bot:GetAttackTarget()
	if
		Fu.IsValidHero(attackTarget)
		and not attackTarget:IsAttackImmune()
		and Fu.IsInRange(bot, attackTarget, attackRange)
	then
		if GetHeightLevel(bot:GetLocation()) < GetHeightLevel(attackTarget:GetLocation()) then
			return BOT_ACTION_DESIRE_HIGH
		end
		if Fu.IsInRange(bot, attackTarget, attackRange - 100) and Fu.IsAttacking(bot) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderR()
	if not assassinateAbility:IsFullyCastable() then
		return 0
	end
	local castRange = assassinateAbility:GetCastRange()
	local castPoint = assassinateAbility:GetCastPoint()
	local attackRange = bot:GetAttackRange()
	if attackRange > 1550 then
		attackRange = 1550
	end
	local damage = assassinateAbility:GetSpecialValueInt("damage")
	local projectileSpeed = assassinateAbility:GetSpecialValueInt("projectile_speed")
	local damageType = DAMAGE_TYPE_MAGICAL
	local enemyHeroes = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	local enemiesInAttackRange = Fu.GetNearbyHeroes(bot, math.min(attackRange + 50, 1600), true, BOT_MODE_NONE)
	local attackTarget = enemiesInAttackRange[1]
	if Fu.IsValidHero(botTarget) and Fu.IsInRange(bot, botTarget, attackRange + 50) then
		attackTarget = botTarget
	end
	local weakestEnemy = X.GetWeakestUnitInRangeExRadius(enemyHeroes, castRange, attackRange - 300, bot)
	local channelingEnemy = X.GetChannelingUnitInRange(enemyHeroes, castRange, bot)
	local target = nil
	for _, enemyHero in pairs(enemyHeroes) do
		local hitDelay = castPoint
		if projectileSpeed > 0 then
			hitDelay = GetUnitToUnitDistance(bot, enemyHero) / projectileSpeed + castPoint
		end
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and not Fu.IsInRange(bot, enemyHero, attackRange)
			and Fu.WillMagicKillTarget(bot, enemyHero, damage, hitDelay)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
		then
			return BOT_ACTION_DESIRE_HIGH, enemyHero
		end
	end
	if Fu.IsValid(weakestEnemy) then
		local hitDelay = castPoint
		if projectileSpeed > 0 then
			hitDelay = GetUnitToUnitDistance(bot, weakestEnemy) / projectileSpeed + castPoint
		end
		if
			Fu.WillMagicKillTarget(bot, weakestEnemy, damage, hitDelay)
			or X.ShouldUseR(attackTarget, weakestEnemy, damage)
				and (bot:GetMana() > retainMana * 1.28 or bot:HasScepter())
		then
			target = weakestEnemy
			return BOT_ACTION_DESIRE_HIGH, target
		end
	end
	if Fu.IsValid(channelingEnemy) and not bot:IsInvisible() and not Fu.IsRetreating(bot) then
		target = channelingEnemy
		return BOT_ACTION_DESIRE_HIGH, target
	end
	return 0
end
function X.GetWeakestUnitInRangeExRadius(units, range, excludeRadius, bot)
	if units[1] == nil then
		return nil
	end
	local attackRange = bot:GetAttackRange()
	local attackDamage = bot:GetAttackDamage()
	local weakestUnit = nil
	local lowestHealth = 9999
	for _, unit in pairs(units) do
		if
			Fu.IsInRange(unit, bot, range)
			and not Fu.IsInRange(unit, bot, excludeRadius)
			and Fu.CanCastOnNonMagicImmune(unit)
			and not Fu.IsOtherAllyCanKillTarget(bot, unit)
			and unit:GetHealth() < lowestHealth
			and not unit:HasModifier("modifier_teleporting")
			and not (
				Fu.IsInRange(unit, bot, attackRange) and Fu.CanKillTarget(unit, attackDamage, DAMAGE_TYPE_PHYSICAL)
			)
		then
			weakestUnit = unit
			lowestHealth = unit:GetHealth()
		end
	end
	return weakestUnit
end
function X.GetChannelingUnitInRange(units, range, bot)
	if units[1] == nil then
		return nil
	end
	local channelingUnit = nil
	for _, unit in pairs(units) do
		if
			Fu.IsInRange(unit, bot, range)
			and not unit:IsMagicImmune()
			and unit:IsChanneling()
			and not (
				unit:HasModifier("modifier_teleporting")
				and X.GetCastPoint(bot, unit) > Fu.GetModifierTime(unit, "modifier_teleporting")
			)
		then
			channelingUnit = unit
			break
		end
	end
	return channelingUnit
end
function X.GetCastPoint(bot, target)
	local castPoint = assassinateAbility:GetCastPoint()
	local distance = GetUnitToUnitDistance(bot, target)
	local travelTime = distance / 2500
	return castPoint + travelTime
end
-- Lane Shrapnel (#71, maintainer live game 173: "never use sharpnel when ally creep wave is winning"); the rules and
-- the game-file values are in sniper_lane_shrapnel_rules.lua.
-- [SHy-SNIPER] t= sniper lane-shrapnel target= ours= theirs= charges= mana= targetHp= dist=    each cast
-- [SHy-SNIPER] t= sniper lane-shrapnel-skip why=range|charges|mana|spot target= ours= theirs= charges= mana=
--   our wave wins but no cast, at most every 10 s
local function isLaneCreep(unit)
	local name = unit:GetUnitName() or ""
	return string.find(name, "npc_dota_creep_", 1, true) ~= nil or string.find(name, "_siege", 1, true) ~= nil
end
local function laneCreepsNear(list, target, radius)
	local count = 0
	for _, creep in pairs(list or {}) do
		if Fu.IsValid(creep) and isLaneCreep(creep) and GetUnitToUnitDistance(creep, target) <= radius then
			count = count + 1
		end
	end
	return count
end
function X.ConsiderLaneQ(radius)
	if bot:GetActiveMode() ~= BOT_MODE_LANING or DotaTime() >= LaneShrapnelRules.LANE_END then
		return 0
	end
	local target, targetDist = nil, nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not enemyHero:HasModifier("modifier_sniper_shrapnel_slow")
		then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if target == nil or dist < targetDist then
				target, targetDist = enemyHero, dist
			end
		end
	end
	if target == nil then
		return 0
	end
	local ours = laneCreepsNear(GetUnitList(UNIT_LIST_ALLIED_CREEPS), target, LaneShrapnelRules.NEAR)
	local theirs = laneCreepsNear(GetUnitList(UNIT_LIST_ENEMY_CREEPS), target, LaneShrapnelRules.NEAR)
	-- Always on his escape side (live game 184: aim=lead put it on him), plus his walk toward his fountain if any.
	local spot, aim, shift = X.EscapeSpot(target, radius, LaneShrapnelRules.LEAD)
	local charges = ChargeTracker.Count(bot, shrapnelAbility)
	local manaAfter = Fu.GetManaAfter(shrapnelAbility:GetManaCost())
	local why = LaneShrapnelRules.Block({
		time = DotaTime(),
		laning = true,
		ours = ours,
		theirs = theirs,
		dist = targetDist,
		charges = charges,
		manaAfter = manaAfter,
		targetHp = Fu.GetHP(target),
		castHere = X.IsAbiltyQCastedHere(spot, radius),
		sinceCast = DotaTime() - lastShrapnelTime,
	})
	local targetName = string.gsub(target:GetUnitName(), "npc_dota_hero_", "")
	if why == nil then
		pcall(
			print,
			string.format(
				"[SHy-SNIPER] t=%.0f sniper lane-shrapnel target=%s ours=%d theirs=%d charges=%s mana=%.2f targetHp=%.2f dist=%d aim=%s shift=%d",
				DotaTime(),
				targetName,
				ours,
				theirs,
				tostring(charges),
				manaAfter,
				Fu.GetHP(target),
				math.floor(targetDist),
				aim,
				math.floor(shift)
			)
		)
		return BOT_ACTION_DESIRE_HIGH, spot
	end
	if why ~= "wave" and DotaTime() >= (bot._laneShrapnelSkipAt or -999) then
		bot._laneShrapnelSkipAt = DotaTime() + 10
		pcall(
			print,
			string.format(
				"[SHy-SNIPER] t=%.0f sniper lane-shrapnel-skip why=%s target=%s ours=%d theirs=%d charges=%s mana=%.2f",
				DotaTime(),
				why,
				targetName,
				ours,
				theirs,
				tostring(charges),
				manaAfter
			)
		)
	end
	return 0
end
-- The escape-side centre for a Shrapnel on target (LaneShrapnelRules.EscapeAim): spot, aim, shift. leadTime: seconds of
-- his walk to count (cast point + damage delay). Without a fountain read: his own spot, aim "self".
function X.EscapeSpot(target, radius, leadTime)
	local enemyFountain = Fu.GetEnemyFountain()
	if enemyFountain == nil then
		return target:GetLocation(), "self", 0
	end
	local here = target:GetLocation()
	local ahead = Fu.GetCorrectLoc(target, leadTime)
	local toFountain = Fu.GetLocationToLocationDistance(here, enemyFountain)
	local leadAlong = 0
	if toFountain > 1 then
		-- How much nearer his fountain the predicted spot is.
		leadAlong = toFountain - Fu.GetLocationToLocationDistance(ahead, enemyFountain)
	end
	local shift, aim = LaneShrapnelRules.EscapeAim(radius, leadAlong)
	return Fu.GetLocationTowardDistanceLocation(target, enemyFountain, shift), aim, shift
end
-- [SHy-SNIPER] fight-shrapnel target= aim= shift= (shift: centre to target; -1 for a spot not aimed at one hero), at most
-- every 2 s (the fight casts had no line: promised in #452).
function X.LogFightShrapnel(target, aim, spot)
	-- The cast on this target, for the per-target gap (X.FightRecastBlocked).
	if Fu.IsValidHero(target) then
		bot._fightShrapnelTarget, bot._fightShrapnelAt, bot._fightShrapnelSpot = target, DotaTime(), spot
	end
	if DotaTime() < (bot._fightShrapnelLogAt or -999) then
		return
	end
	bot._fightShrapnelLogAt = DotaTime() + 2
	local name, shift = "-", -1
	if Fu.IsValidHero(target) then
		name = string.gsub(target:GetUnitName(), "npc_dota_hero_", "")
		shift = math.floor(Fu.GetLocationToLocationDistance(target:GetLocation(), spot))
	end
	pcall(
		print,
		string.format(
			"[SHy-SNIPER] t=%.0f sniper fight-shrapnel target=%s aim=%s shift=%d charges=%s mode=%d",
			DotaTime(),
			name,
			aim,
			shift,
			tostring(ChargeTracker.Count(bot, shrapnelAbility)),
			bot:GetActiveMode()
		)
	)
end
-- One fight Shrapnel per target per LaneShrapnelRules.FIGHT_GAP s, unless he left the earlier circle toward his
-- fountain (live game 184, 10:25: three casts in 3.2 s on one walking hero). Prints fight-shrapnel-skip why=recent.
function X.FightRecastBlocked(target, radius)
	if target == nil or bot._fightShrapnelTarget ~= target or bot._fightShrapnelSpot == nil then
		return false
	end
	local since = DotaTime() - (bot._fightShrapnelAt or -999)
	local leftToEscape = false
	local enemyFountain = Fu.GetEnemyFountain()
	if enemyFountain ~= nil then
		local here = target:GetLocation()
		leftToEscape = Fu.GetLocationToLocationDistance(here, bot._fightShrapnelSpot) > radius
			and Fu.GetLocationToLocationDistance(here, enemyFountain)
				< Fu.GetLocationToLocationDistance(bot._fightShrapnelSpot, enemyFountain)
	end
	local blocked = LaneShrapnelRules.FightRecastBlocked(since, leftToEscape)
	if blocked and DotaTime() >= (bot._fightShrapnelSkipAt or -999) then
		bot._fightShrapnelSkipAt = DotaTime() + 2
		pcall(
			print,
			string.format(
				"[SHy-SNIPER] t=%.0f sniper fight-shrapnel-skip why=recent target=%s since=%.1f",
				DotaTime(),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				since
			)
		)
	end
	return blocked
end
function X.IsAbiltyQCastedHere(location, radius)
	if Fu.GetLocationToLocationDistance(lastShrapnelLocation, location) > radius * 1.14 then
		return false
	end
	return true
end
function X.ShouldUseR(attackTarget, target, damage)
	if
		Fu.IsRetreating(bot)
		or Fu.IsValidHero(attackTarget)
			and Fu.CanBeAttacked(attackTarget)
			and (GetUnitToUnitDistance(bot, attackTarget) <= bot:GetAttackRange() - 300 or Fu.CanKillTarget(
				attackTarget,
				bot:GetAttackDamage(),
				DAMAGE_TYPE_PHYSICAL
			))
	then
		return false
	end
	if Fu.IsValid(target) then
		local teamPlayers = GetTeamPlayers(GetTeam())
		for i = 1, #teamPlayers do
			local teammate = GetTeamMember(i)
			if
				Fu.IsValid(teammate)
				and teammate ~= bot
				and GetUnitToUnitDistance(teammate, target) <= 600
				and (
					teammate:IsFacingLocation(target:GetLocation(), 20)
					or not (
						Fu.IsValidHero(attackTarget)
						and GetUnitToUnitDistance(bot, attackTarget) <= bot:GetAttackRange()
					)
				)
			then
				return true
			end
			if
				Fu.IsValid(teammate)
				and teammate:GetUnitName() == "npc_dota_hero_zuus"
				and not Fu.CanNotUseAbility(teammate)
			then
				local thundergodsWrathAbility = teammate:GetAbilityByName("zuus_thundergods_wrath")
				if thundergodsWrathAbility:IsFullyCastable() then
					local wrathDamage = thundergodsWrathAbility:GetAbilityDamage()
					if
						target:GetHealth() + 66
						< target:GetActualIncomingDamage(wrathDamage + damage, DAMAGE_TYPE_MAGICAL)
					then
						return true
					end
				end
			end
		end
	end
	return false
end
function X.ConsiderAS()
	if not concussiveGrenadeAbility:IsTrained() or not concussiveGrenadeAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local radius = 375
	local castRange = concussiveGrenadeAbility:GetCastRange()
	local castPoint = concussiveGrenadeAbility:GetCastPoint()
	local manaCost = concussiveGrenadeAbility:GetManaCost()
	if Fu.IsRetreating(bot) then
		local closeEnemies = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
		local nearestEnemy = closeEnemies[1]
		if
			Fu.IsValidHero(nearestEnemy)
			and Fu.CanCastOnNonMagicImmune(nearestEnemy)
			and not nearestEnemy:IsDisarmed()
		then
			-- Review fix: the grenade landed on Sniper's own spot, so no knockback direction was defined
			-- for the attacker on top of him. Land it 150 toward the attacker so the attacker is pushed
			-- away from Sniper. Unverified: which way Sniper himself (self_push 1) is pushed.
			if DotaTime() - (X.lastGrenadeLog or -99) > 10 then
				X.lastGrenadeLog = DotaTime()
				pcall(
					print,
					string.format(
						"[SHy-SNIPER] t=%.0f grenade-retreat enemy=%s dist=%d",
						DotaTime(),
						nearestEnemy:GetUnitName(),
						GetUnitToUnitDistance(bot, nearestEnemy)
					)
				)
			end
			return BOT_ACTION_DESIRE_HIGH,
				Fu.GetUnitTowardDistanceLocation(
					bot,
					nearestEnemy,
					math.min(150, GetUnitToUnitDistance(bot, nearestEnemy))
				),
				"retreat"
		end
	end
	if Fu.IsInTeamFight(bot, 1400) then
		local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, radius, 2)
		if aoeLocation ~= nil then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation, "teamfight"
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation(), "engage"
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
return X
