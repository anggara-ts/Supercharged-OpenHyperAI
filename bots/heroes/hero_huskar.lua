-- Huskar: skill build, item build, and ability use for this hero.
-- Accidental globals made file-local (#13): every bot shares one Lua state, so these were shared.
local botTarget
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local CastRules = require(GetScriptDirectory() .. "/lib/systems/hero_cast_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 10, 0 }, ["t15"] = { 0, 10 }, ["t10"] = { 0, 10 } }
-- Life Break moved to entry 11 (level 12); it sat at entry 12 (level 13), a level late.
local tAllAbilityBuildList = { { 1, 3, 2, 2, 3, 6, 3, 3, 2, 2, 6, 1, 1, 1, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- #330 (game 110 review): Boots of Speed before the Armlet in every position (tools/item-builds/pins.json); with the
-- Armlet first Huskar's first boots came at 20-26 min (games 106-110: t=1589, 1266, 1522, 1330, 1244).
-- Stratz 7.42, week of 19 Nov 2026: pos 2, 51,751 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_faerie_fire",
	"item_branches",
	"item_bracer",
	"item_boots",
	"item_armlet",
	"item_blink",
	"item_phase_boots",
	"item_heavens_halberd",
	"item_black_king_bar",
	"item_satanic",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 1, 2,656 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_faerie_fire",
	"item_branches",
	"item_bracer",
	"item_boots",
	"item_armlet",
	"item_phase_boots",
	"item_blink",
	"item_black_king_bar",
	"item_ultimate_scepter",
	"item_satanic",
	"item_ultimate_scepter_2",
	"item_heart",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 4,833 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_gauntlets",
	"item_faerie_fire",
	"item_bracer",
	"item_boots",
	"item_armlet",
	"item_phase_boots",
	"item_blink",
	"item_black_king_bar",
	"item_dragon_lance",
	"item_sange_and_yasha",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5, 3,838 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_gauntlets",
	"item_faerie_fire",
	"item_branches",
	"item_bracer",
	"item_boots",
	"item_armlet",
	"item_phase_boots",
	"item_blink",
	"item_ultimate_scepter",
	"item_glimmer_cape",
	"item_force_staff",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 3, 20,521 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_faerie_fire",
	"item_branches",
	"item_bracer",
	"item_boots",
	"item_armlet",
	"item_phase_boots",
	"item_blink",
	"item_heavens_halberd",
	"item_black_king_bar",
	"item_satanic",
	"item_aghanims_shard",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_huskar" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(minionUnit)
	Minion.MinionThink(minionUnit)
end
local innerFireAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[1]), "sAbilityList[1]", "huskar")
local burningSpearAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[2]), "sAbilityList[2]", "huskar")
local berserkersBloodAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[3]), "sAbilityList[3]", "huskar")
local lifeBreakAbility = SafeAbility(bot:GetAbilityByName(sAbilityList[6]), "sAbilityList[6]", "huskar")
local talent6 = SafeAbility(bot:GetAbilityByName(sTalentList[6]), "sTalentList[6]", "huskar")
local hurricanePike = nil
local innerFireDesire
local burningSpearDesire, burningSpearTarget
local lifeBreakDesire, lifeBreakTarget
local pikeSpearDesire, pikeSpearTarget
local aetherRange = 0
local bonusCastRange = 0
local botLevel, hpRatio, nearbyEnemies, nearbyAllies
-- #410: stay or leave on absolute HP (bots/lib/systems/huskar_rules.lua). The retreat mode asks the same read, so a
-- Life Break or an Inner Fire and the stay / leave decision no longer disagree about his HP.
local HuskarFight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
local innerFireCost = 0
function X.SkillsComplement()
	-- Live game 132: the result of a spear on a hero, and the end of its hold (huskar_fight.lua SpearTick).
	HuskarFight.SpearTick(bot)
	-- #410 (maintainer, 2026-12-12: "make huskar's last will is to fight to death instead of running"): in a stand
	-- he hits the hero he kills fastest in reach, and in a trade he hits the enemy creeps back when no creep of ours
	-- is near. Before the ability guard below: the order is an attack. [SHy-HUSKAR] hit-back.
	HuskarFight.HitBack(bot)
	-- #410 (game 130 t=493-502): a leave, or the retreat mode with something on him, that does not walk gets his own
	-- walk to the fountain. His spells below may still take the frame (Inner Fire's knockback and disarm help the
	-- walk). [SHy-HUSKAR] leave-stuck, leave-walk-result.
	HuskarFight.LeaveWalk(bot)
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	local context = AbilityContext.Build(bot)
	aetherRange = context.aetherRange
	bonusCastRange = 0
	botLevel = context.level
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
	hurricanePike = Fu.IsItemAvailable("item_hurricane_pike")
	X.CheckCauterizeTook()
	local cauterizeDesire, cauterizeWhy = X.ConsiderCauterize()
	if cauterizeDesire > 0 then
		X.LogCauterize(cauterizeWhy)
		bot:Action_UseAbility(berserkersBloodAbility)
		return
	end
	pikeSpearDesire, pikeSpearTarget = X.ConsiderHW()
	if pikeSpearDesire > 0 then
		bot:Action_ClearActions(true)
		bot:ActionQueue_UseAbilityOnEntity(hurricanePike, pikeSpearTarget)
		bot:ActionQueue_UseAbilityOnEntity(burningSpearAbility, pikeSpearTarget)
		bot:ActionQueue_UseAbilityOnEntity(burningSpearAbility, pikeSpearTarget)
		bot:ActionQueue_UseAbilityOnEntity(burningSpearAbility, pikeSpearTarget)
		bot:ActionQueue_UseAbilityOnEntity(burningSpearAbility, pikeSpearTarget)
		bot:SetTarget(pikeSpearTarget)
		return
	end
	local innerFireReason
	innerFireDesire, innerFireReason = X.ConsiderQ()
	if innerFireDesire > 0 then
		HuskarFight.LogInnerFire(bot, innerFireCost, innerFireReason)
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbility(innerFireAbility)
		return
	end
	lifeBreakDesire, lifeBreakTarget = X.ConsiderR()
	if lifeBreakDesire > 0 then
		bot:Action_ClearActions(true)
		bot:ActionQueue_UseAbilityOnEntity(lifeBreakAbility, lifeBreakTarget)
		return
	end
	local spearWhy
	burningSpearDesire, burningSpearTarget, spearWhy = X.ConsiderW()
	if burningSpearDesire > 0 then
		local spearName = X.SpearWhy(spearWhy)
		-- Live game 132: the spear on this hero is still in the air or its swing a frame late: no new order (its clear
		-- would cut the swing), the result line reads it first.
		if HuskarFight.SpearPending(bot, burningSpearTarget) then
			return
		end
		-- Live game 132: no harass spear while the fight read says leave (the spear walk replaced the walk out), nor
		-- for 2 s on a hero whose last spear timed out without a hit (no chase). [SHy-HUSKAR] spear-skip why=leave|missed.
		if spearName == "harass" and Fu.IsValidHero(burningSpearTarget) then
			local skipWhy = HuskarFight.SpearHarassSkip(bot, burningSpearTarget)
			if skipWhy ~= nil then
				X.LogSpearSkip(skipWhy, #bot:GetNearbyCreeps(500, false), burningSpearTarget)
				return
			end
		end
		X.LogSpear(burningSpearTarget, spearWhy)
		bot:Action_ClearActions(true)
		bot:ActionQueue_UseAbilityOnEntity(burningSpearAbility, burningSpearTarget)
		-- On a hero: hold his other orders until the swing is out, and read whether it landed (live game 132).
		-- [SHy-HUSKAR] spear-result.
		HuskarFight.SpearOrdered(bot, burningSpearTarget, spearName)
		return
	end
end
-- While the spear hold is on (bot._castHoldUntil) the item think runs only this, not SkillsComplement: the hold's
-- release checks and the spear's result line (huskar_fight.lua SpearTick).
function X.CastHoldTick()
	HuskarFight.SpearTick(bot)
end
function X.ConsiderHW()
	if
		hurricanePike == nil
		or not hurricanePike:IsFullyCastable()
		or not burningSpearAbility:IsFullyCastable()
		or bot:IsDisarmed()
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local pikeRange = 400 + aetherRange + 50
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, pikeRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.GetHP(botTarget) > 0.25
			and not botTarget:IsAttackImmune()
		then
			return BOT_ACTION_DESIRE_HIGH,
				botTarget,
				"force-staff:" .. (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderQ()
	if not innerFireAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = innerFireAbility:GetLevel()
	local castPoint = innerFireAbility:GetCastPoint()
	local manaCost = innerFireAbility:GetManaCost()
	local damage = innerFireAbility:GetSpecialValueInt("damage")
	local radius = innerFireAbility:GetSpecialValueInt("radius")
	local damageType = DAMAGE_TYPE_MAGICAL
	-- #410: Inner Fire costs HP, not mana (datafeed hero_id=59: health_cost 75 / 100 / 125 / 150, mana cost 0). It is
	-- cast only when his HP after the cost stays above the fight read's floor (maintainer, 2026-12-12: "make mana
	-- always full but we must gate low HP rule"); in a stand it goes on a hero that is hitting him (the disarm).
	innerFireCost = innerFireAbility:GetSpecialValueInt("health_cost") or 0
	local canPay, standCast = HuskarFight.InnerFireGate(bot, innerFireCost, radius)
	if not canPay then
		return BOT_ACTION_DESIRE_NONE
	end
	if standCast then
		return BOT_ACTION_DESIRE_HIGH, "stand"
	end
	local enemyHeroes = Fu.GetNearbyHeroes(bot, radius - 32, true, BOT_MODE_NONE)
	local enemyCount = 0
	for _, enemyHero in pairs(enemyHeroes) do
		if Fu.IsValidHero(enemyHero) and Fu.CanCastOnNonMagicImmune(enemyHero) then
			enemyCount = enemyCount + 1
			if enemyCount >= 2 then
				return BOT_ACTION_DESIRE_HIGH,
					"q-disarm-two:" .. (string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
			end
			if Fu.WillMagicKillTarget(bot, enemyHero, damage, castPoint) then
				return BOT_ACTION_DESIRE_HIGH, "q-kill:" .. (string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
			end
			if Fu.IsRetreating(bot) and not Fu.IsDisabled(enemyHero) and not enemyHero:IsDisarmed() then
				return BOT_ACTION_DESIRE_HIGH,
					"q-retreat:" .. (string.gsub(enemyHero:GetUnitName(), "npc_dota_hero_", ""))
			end
		end
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, radius - 32)
			and (not Fu.IsInRange(bot, botTarget, 200) or Fu.IsAttacking(botTarget) or botTarget:GetAttackTarget() ~= nil)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:IsDisarmed()
		then
			return BOT_ACTION_DESIRE_HIGH, "q-attack:" .. (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
		end
	end
	if Fu.IsLaning(bot) then
		local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
		local killableCount = 0
		for _, creep in pairs(laneCreeps) do
			if
				Fu.IsValid(creep)
				and not creep:HasModifier("modifier_fountain_glyph")
				and Fu.WillKillTarget(creep, damage, damageType, castPoint)
			then
				killableCount = killableCount + 1
			end
		end
		if killableCount >= 2 then
			return BOT_ACTION_DESIRE_HIGH, "q-lane-lasthit:" .. killableCount
		end
	end
	-- #410: the creep casts below asked the mana spam rule, which never passed for a hero without a mana pool
	-- (0 / 0); they ask for the HP share left after the cost instead (HuskarRules.SpamGate).
	if Fu.IsFarming(bot) and botLevel >= 8 and HuskarFight.CanSpam(bot, innerFireCost) then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(radius)
		local firstNeutral = neutralCreeps[1]
		if
			#neutralCreeps >= 2
			and Fu.IsValid(firstNeutral)
			and not Fu.CanKillTarget(firstNeutral, bot:GetAttackDamage() * 2.2, DAMAGE_TYPE_PHYSICAL)
		then
			return BOT_ACTION_DESIRE_HIGH, "q-farm:" .. #neutralCreeps
		end
	end
	if
		#nearbyEnemies == 0
		and #nearbyAllies <= 2
		and abilityLevel >= 3
		and botLevel >= 8
		and HuskarFight.CanSpam(bot, innerFireCost)
		and (Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
	then
		local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
		local killableCount = 0
		local creepCount = 0
		for _, creep in pairs(laneCreeps) do
			if Fu.IsValid(creep) and not creep:HasModifier("modifier_fountain_glyph") then
				creepCount = creepCount + 1
				if Fu.WillKillTarget(creep, damage, damageType, castPoint) then
					killableCount = killableCount + 1
				end
			end
		end
		if killableCount >= 2 then
			return BOT_ACTION_DESIRE_HIGH, "q-push-lasthit:" .. killableCount
		end
		if creepCount >= 4 then
			return BOT_ACTION_DESIRE_HIGH, "q-push-clear:" .. creepCount
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.IsInRange(bot, botTarget, radius)
			and Fu.GetHP(botTarget) > 0.3
			and Fu.GetHP(bot) > 0.45
			and Fu.IsHittingRoshan(bot)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if
			Fu.IsTormentor(botTarget)
			and Fu.IsInRange(bot, botTarget, radius)
			and Fu.GetHP(bot) > 0.45
			and Fu.IsAttacking(bot)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Burning Spear casts by hand (before level 7 and the rules below; autocast attacks are not orders and do not show):
-- [SHy-HUSKAR] t= huskar spear why=harass|lasthit|fight|retarget|jungle|push|other target= hp= targetHp= dist=, when the
-- why or the target changes, else at most every 5s (maintainer, game 103: "did huskar do the harass?" - no line
-- told).
local SPEAR_WHY = {
	["w-lane-harass"] = "harass",
	["w-lane-lasthit"] = "lasthit",
	["w-retarget"] = "retarget",
	["w-jungle-buff"] = "jungle",
	["w-jungle-harass"] = "jungle",
	["w-push"] = "push",
}
-- The reason name of a spear (the log's why=): a cast without a reason string is a fight spear.
function X.SpearWhy(reason)
	if type(reason) ~= "string" then
		return "fight"
	end
	for prefix, name in pairs(SPEAR_WHY) do
		-- a plain find, not a prefix: the last-hit reason starts with the hit damage ("123w-lane-lasthit:45")
		if reason:find(prefix, 1, true) ~= nil then
			return name
		end
	end
	return "other"
end
function X.LogSpear(target, reason)
	local why = X.SpearWhy(reason)
	local now = DotaTime()
	local log = X._spearLog
	-- One line per cast (game 105: each harass spear also printed why=fight in the same second, at 4:25, 4:28, 6:15
	-- and 6:19): the same target again within one attack cycle is the same spear ordered on the next think, whatever
	-- branch gave it; the same why and target is printed at most every 5s.
	if
		log ~= nil
		and log.target == target
		and (now < log.at + math.max(1, bot:GetSecondsPerAttack()) or log.why == why and now < log.at + 5)
	then
		return
	end
	X._spearLog = { why = why, target = target, at = now }
	local name, targetHp, dist = "-", -1, -1
	if Fu.IsValid(target) then
		name = string.gsub(target:GetUnitName(), "npc_dota_hero_", "")
		targetHp = Fu.GetHP(target)
		dist = GetUnitToUnitDistance(bot, target)
	end
	print(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar spear why=%s target=%s hp=%.2f targetHp=%.2f dist=%d",
			now,
			why,
			name,
			Fu.GetHP(bot),
			targetHp,
			dist
		)
	)
end
-- Lane harass spear held back (game 104: only 3 harass spears in lane, and no line told which gate held them):
-- [SHy-HUSKAR] t= huskar spear-skip why=hp|tower|creep-hit|no-ally-creep|no-target|leave|missed hp= allyCreeps= enemy=
-- enemyDist= (leave / missed: live game 132, HuskarRules.SpearHarassSkip),
-- when the why changes (at most every 1s), else at most every 8s. Only while laning (level 6 or less) with an enemy
-- hero near. enemyDist: the nearest enemy hero (-1: none), so a no-target skip shows how far past the harass radius
-- the enemy stood.
function X.LogSpearSkip(why, allyCreeps, harassTarget)
	local now = DotaTime()
	local log = X._spearSkipLog
	if log ~= nil and (now < log.at + 1 or (log.why == why and now < log.at + 8)) then
		return
	end
	X._spearSkipLog = { why = why, at = now }
	local enemyName = "-"
	if Fu.IsValid(harassTarget) then
		enemyName = string.gsub(harassTarget:GetUnitName(), "npc_dota_hero_", "")
	end
	local enemyDist = -1
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if enemyDist < 0 or dist < enemyDist then
				enemyDist = dist
			end
		end
	end
	print(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar spear-skip why=%s hp=%.2f allyCreeps=%d enemy=%s enemyDist=%d",
			now,
			why,
			Fu.GetHP(bot),
			allyCreeps,
			enemyName,
			enemyDist
		)
	)
end
local lastAutoCastOnTime = 0
-- Huskar's attack range: 400 (Valve datafeed herodata hero_id=59, attack_range, read 2026-12-03). The lane harass
-- looks for an enemy hero within his attack range + SPEAR_HARASS_REACH (game 105: 25 of 27 lane harass skips were
-- no-target with the old fixed 600). SPEAR_HARASS_REACH is a judgement value: he walks up to 300 to land the spear.
local HUSKAR_ATTACK_RANGE = 400
local SPEAR_HARASS_REACH = 300
function X.ConsiderW()
	if not burningSpearAbility:IsFullyCastable() or bot:IsDisarmed() then
		return 0
	end
	local abilityLevel = burningSpearAbility:GetLevel()
	local attackRange = bot:GetAttackRange() + 50
	local castPoint = burningSpearAbility:GetCastPoint()
	local manaCost = burningSpearAbility:GetManaCost()
	local damage = burningSpearAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	local attackDamage = bot:GetAttackDamage()
	local enemyTowers = bot:GetNearbyTowers(800, true)
	local weakestUnit = Fu.GetAttackableWeakestUnit(bot, attackRange, true, true)
	if botLevel >= 7 then
		if
			(nearbyEnemies[1] ~= nil or botLevel >= 15 and hpRatio > 0.38)
			and not burningSpearAbility:GetAutoCastState()
		then
			lastAutoCastOnTime = DotaTime()
			burningSpearAbility:ToggleAutoCast()
		elseif
			nearbyEnemies[1] == nil
			and lastAutoCastOnTime < DotaTime() - 3.0
			and burningSpearAbility:GetAutoCastState()
		then
			burningSpearAbility:ToggleAutoCast()
		end
	else
		if burningSpearAbility:GetAutoCastState() then
			burningSpearAbility:ToggleAutoCast()
		end
	end
	if
		botLevel <= 6
		and not burningSpearAbility:GetAutoCastState()
		and Fu.IsValidHero(botTarget)
		and Fu.IsInRange(bot, botTarget, attackRange + 99)
		and (not Fu.IsRunning(bot) or Fu.IsInRange(bot, botTarget, attackRange + 39))
		and not botTarget:IsMagicImmune()
		and not botTarget:IsAttackImmune()
	then
		-- In the lane this is the harass spear again (the harass branch below set the target): labelled as such, so the
		-- log shows one reason per cast (game 105: harass and fight lines alternated on the same spear).
		if Fu.IsLaning(bot) then
			return BOT_ACTION_DESIRE_HIGH,
				botTarget,
				"w-lane-harass:" .. (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
		end
		return BOT_ACTION_DESIRE_HIGH, botTarget
	end
	local laneHarassWatch = Fu.IsLaning(bot) and botLevel <= 6 and nearbyEnemies[1] ~= nil
	if laneHarassWatch and #enemyTowers > 0 then
		X.LogSpearSkip("tower", #bot:GetNearbyCreeps(500, false), nil)
	elseif laneHarassWatch and hpRatio <= 0.5 then
		X.LogSpearSkip("hp", #bot:GetNearbyCreeps(500, false), nil)
	end
	if Fu.IsLaning(bot) and #enemyTowers == 0 and hpRatio > 0.5 then
		if Fu.IsWithoutTarget(bot) and not Fu.IsAttacking(bot) then
			local laneCreeps = bot:GetNearbyLaneCreeps(666, true)
			for _, creep in pairs(laneCreeps) do
				if
					Fu.IsValid(creep)
					and not creep:HasModifier("modifier_fountain_glyph")
					and creep:GetHealth() < attackDamage * 2.8
					and not Fu.IsAllysTarget(creep)
				then
					local attackDelay = Fu.GetAttackProDelayTime(bot, creep) * 1.12 + 0.05
					local hitDamage = attackDamage * 1.0
					if Fu.WillKillTarget(creep, hitDamage, DAMAGE_TYPE_PHYSICAL, attackDelay) then
						return BOT_ACTION_DESIRE_HIGH, creep, hitDamage .. "w-lane-lasthit:" .. creep:GetHealth()
					end
				end
			end
		end
		local harassRadius = math.max(bot:GetAttackRange(), HUSKAR_ATTACK_RANGE) + SPEAR_HARASS_REACH
		local harassTarget = Fu.GetAttackableWeakestUnit(bot, harassRadius, true, true)
		local allyCreepsNear = bot:GetNearbyCreeps(500, false)
		local allyCreepsFar = bot:GetNearbyCreeps(800, false)
		if
			harassTarget ~= nil
			and #allyCreepsNear >= 1
			and #allyCreepsFar - #allyCreepsNear <= 4
			and not harassTarget:IsMagicImmune()
			and not bot:WasRecentlyDamagedByCreep(1.5)
		then
			return BOT_ACTION_DESIRE_HIGH,
				harassTarget,
				"w-lane-harass:" .. (string.gsub(harassTarget:GetUnitName(), "npc_dota_hero_", ""))
		end
		if laneHarassWatch then
			local skipWhy = "no-target"
			if harassTarget ~= nil and not harassTarget:IsMagicImmune() then
				if #allyCreepsNear < 1 or #allyCreepsFar - #allyCreepsNear > 4 then
					skipWhy = "no-ally-creep"
				else
					skipWhy = "creep-hit"
				end
			end
			X.LogSpearSkip(skipWhy, #allyCreepsNear, harassTarget)
		end
	end
	if
		botTarget ~= nil
		and botTarget:IsHero()
		and not Fu.IsInRange(bot, botTarget, attackRange + 120)
		and Fu.IsValid(weakestUnit)
		and not weakestUnit:IsAttackImmune()
		and not weakestUnit:IsMagicImmune()
	then
		bot:SetTarget(weakestUnit)
		return BOT_ACTION_DESIRE_HIGH, weakestUnit, "w-retarget"
	end
	if Fu.IsGoingOnSomeone(bot) and not burningSpearAbility:GetAutoCastState() then
		if
			Fu.IsValidHero(botTarget)
			and not botTarget:IsAttackImmune()
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, attackRange + 80)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsFarming(bot) and botLevel >= 7 and not burningSpearAbility:GetAutoCastState() then
		local neutralCreeps = bot:GetNearbyNeutralCreeps(attackRange + 80)
		local mostHpCreep = Fu.GetMostHpUnit(neutralCreeps)
		local bestCreep = nil
		local bestHealth = 0
		for _, creep in pairs(neutralCreeps) do
			if
				Fu.IsValid(creep)
				and not creep:HasModifier("modifier_huskar_burning_spear_debuff")
				and creep:GetHealth() > bestHealth
			then
				bestCreep = creep
				bestHealth = creep:GetHealth()
			end
		end
		if bestCreep ~= nil then
			return BOT_ACTION_DESIRE_HIGH, bestCreep, "w-jungle-buff"
		end
		if mostHpCreep ~= nil and not Fu.CanKillTarget(mostHpCreep, attackDamage * 2.6, DAMAGE_TYPE_PHYSICAL) then
			return BOT_ACTION_DESIRE_HIGH, mostHpCreep, "w-jungle-harass"
		end
	end
	if
		(Fu.IsPushing(bot) or Fu.IsDefending(bot) or Fu.IsFarming(bot))
		and botLevel > 9
		and #nearbyEnemies <= 1
		and not burningSpearAbility:GetAutoCastState()
	then
		local enemyLaneCreeps = bot:GetNearbyLaneCreeps(attackRange + 80, true)
		local allyLaneCreeps = bot:GetNearbyLaneCreeps(1200, false)
		local weakestAllyUnit = Fu.GetAttackableWeakestUnit(bot, attackRange + 200, false, true)
		if
			(
				#allyLaneCreeps == 0
				or weakestAllyUnit ~= nil and weakestAllyUnit:GetHealth() > bot:GetAttackDamage() + 88
			) and #enemyLaneCreeps >= 2
		then
			local bestCreep = nil
			local bestHealth = 0
			for _, creep in pairs(enemyLaneCreeps) do
				if
					Fu.IsValid(creep)
					and not Fu.IsKeyWordUnit("siege", creep)
					and not creep:HasModifier("modifier_huskar_burning_spear_debuff")
					and not Fu.CanKillTarget(creep, attackDamage * 1.68, DAMAGE_TYPE_PHYSICAL)
					and creep:GetHealth() > bestHealth
				then
					bestCreep = creep
					bestHealth = creep:GetHealth()
				end
			end
			if bestCreep ~= nil then
				return BOT_ACTION_DESIRE_HIGH, bestCreep, "w-push"
			end
		end
	end
	if Fu.IsDoingRoshan(bot) and not burningSpearAbility:GetAutoCastState() then
		if Fu.IsRoshan(bot:GetAttackTarget()) and Fu.IsInRange(bot, botTarget, attackRange - 40) then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "w-roshan"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderR()
	if not lifeBreakAbility:IsFullyCastable() then
		return 0
	end
	local abilityLevel = lifeBreakAbility:GetLevel()
	local castRange = lifeBreakAbility:GetCastRange() + bonusCastRange + aetherRange
	local castPoint = lifeBreakAbility:GetCastPoint()
	local manaCost = lifeBreakAbility:GetManaCost()
	local damage = lifeBreakAbility:GetAbilityDamage()
	local damageType = DAMAGE_TYPE_MAGICAL
	-- #410 (game 129): in a stand (he cannot walk out and fights to the death) the jump is part of the fight. A
	-- stand is no attack mode, so it is asked here ([SHy-HUSKAR] life-break cast why=stand).
	local standTarget = HuskarFight.StandTarget(bot)
	if
		standTarget ~= nil
		and Fu.CanCastOnMagicImmune(standTarget)
		and Fu.IsInRange(bot, standTarget, castRange)
		and HuskarFight.LifeBreakGate(bot, standTarget, lifeBreakAbility)
	then
		return BOT_ACTION_DESIRE_HIGH,
			standTarget,
			"r-last-stand:" .. (string.gsub(standTarget:GetUnitName(), "npc_dota_hero_", ""))
	end
	if Fu.IsGoingOnSomeone(bot) then
		if
			Fu.IsValidHero(botTarget)
			-- Life Break pierces spell immunity (game files: SPELL_IMMUNITY_ENEMIES_YES and
			-- FLAG_MAGIC_IMMUNE_ENEMIES); it was held whenever the target popped BKB.
			and Fu.CanCastOnMagicImmune(botTarget)
			and (Fu.IsInRange(bot, botTarget, castRange + 88) or Fu.IsInRange(bot, botTarget, bot:GetAttackRange() + 99))
			-- #410: Life Break costs 32 / 38 / 44% of his current HP (datafeed hero_id=59). It had no fight read:
			-- from full HP it left him on or under the 60% line of the hard retreat, which then sent him out of the
			-- fight he had just jumped into. Now it goes only when his HP after the cost stays above the floor he
			-- will have at the target, or when it kills ([SHy-HUSKAR] life-break cast|skip).
			and HuskarFight.LifeBreakGate(bot, botTarget, lifeBreakAbility)
		then
			return BOT_ACTION_DESIRE_HIGH,
				botTarget,
				"r-attack:" .. (string.gsub(botTarget:GetUnitName(), "npc_dota_hero_", ""))
		end
	end
	if
		botLevel >= 12
		and #nearbyEnemies == 0
		and hpRatio > 0.38
		and #nearbyAllies < 3
		and castRange > bot:GetAttackRange() + 58
	then
		if
			Fu.IsValid(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsInRange(bot, botTarget, castRange - 80)
			and Fu.GetHP(botTarget) > 0.9
			and not botTarget:IsHero()
			and not Fu.IsRoshan(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget, "r-leap"
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Berserker's Blood with Aghanim's Shard can be activated (7.42 npc_dota_hero_huskar.txt: activatable +1,
-- activation_healthcost_pct 30, activation_cooldown 20, activation_delay 3, activation_heal_pct_per_debuff 3;
-- basic dispel). It was never cast (#47). Cast it in a fight to drop a root or a damage-over-time debuff
-- (CastRules.HuskarCauterize). The ability is PASSIVE in the game file and becomes castable only with the
-- Shard, so Fu.CanCastAbility (which rejects IsPassive) is not used; whether the bot API accepts the cast is
-- unverified, so the next think logs whether the cooldown started (took=).
function X.ConsiderCauterize()
	if
		berserkersBloodAbility == nil
		or not berserkersBloodAbility:IsTrained()
		or not Fu.HasAghanimsShard(bot)
		or not berserkersBloodAbility:IsCooldownReady()
		or berserkersBloodAbility:IsHidden()
		-- If the API refuses the cast, retry at most every 3s rather than every think.
		or DotaTime() < (bot._ohaCauterizeTryAt or -999) + 3
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local rooted = bot:IsRooted()
	local damageOverTime = X.HasDispellableDot()
	local enemiesNear = Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE) or {}
	if CastRules.HuskarCauterize(hpRatio, rooted, damageOverTime, bot:WasRecentlyDamagedByAnyHero(2), #enemiesNear) then
		return BOT_ACTION_DESIRE_HIGH, rooted and "root" or "dot"
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Damage-over-time debuffs a basic dispel removes (7.42 SpellDispellableType YES for viper_poison_attack,
-- viper_corrosive_skin, venomancer_poison_sting, venomancer_venomous_gale, jakiro_liquid_fire,
-- queenofpain_shadow_strike, ogre_magi_ignite, batrider_sticky_napalm). The shared Fu.HasDamageOverTimeDebuff
-- list also holds undispellable ones (Ice Blast, Scorched Earth, Rot, Radiance), which would waste the HP cost.
local dispellableDots = {
	"modifier_viper_corrosive_skin_slow",
	"modifier_viper_poison_attack_slow",
	"modifier_venomancer_poison_sting_debuff",
	"modifier_venomancer_venomous_gale",
	"modifier_jakiro_liquid_fire_burn",
	"modifier_queenofpain_shadow_strike",
	"modifier_ogre_magi_ignite",
	"modifier_batrider_napalm",
}
function X.HasDispellableDot()
	for _, modifierName in ipairs(dispellableDots) do
		if bot:HasModifier(modifierName) then
			return true
		end
	end
	return false
end
-- One line per cast, then one line ~1s later saying whether the cooldown started.
function X.LogCauterize(why)
	pcall(
		print,
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar berserkers-blood cast why=%s hp=%.2f",
			DotaTime(),
			tostring(why),
			hpRatio or -1
		)
	)
	bot._ohaCauterizeCheckAt = DotaTime() + 1
	bot._ohaCauterizeTryAt = DotaTime()
end
function X.CheckCauterizeTook()
	if bot._ohaCauterizeCheckAt == nil or DotaTime() < bot._ohaCauterizeCheckAt then
		return
	end
	bot._ohaCauterizeCheckAt = nil
	pcall(
		print,
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar berserkers-blood took=%d passive=%s hp=%.2f",
			DotaTime(),
			berserkersBloodAbility:IsCooldownReady() and 0 or 1,
			tostring(berserkersBloodAbility:IsPassive()),
			Fu.GetHP(bot)
		)
	)
end
return X
