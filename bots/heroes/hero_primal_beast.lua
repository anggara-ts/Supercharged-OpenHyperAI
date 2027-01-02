-- Primal Beast: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local InterruptRules = require(GetScriptDirectory() .. "/lib/systems/interrupt_rules")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	{ ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } },
	{ ["t25"] = { 10, 0 }, ["t20"] = { 10, 0 }, ["t15"] = { 0, 10 }, ["t10"] = { 10, 0 } },
}
local tAllAbilityBuildList =
	{ { 2, 3, 1, 2, 1, 6, 2, 2, 1, 1, 6, 3, 3, 3, 6 }, { 1, 2, 2, 3, 2, 6, 2, 3, 3, 3, 6, 1, 1, 1, 6 } }
local nAbilityBuildList
local nTalentBuildList
if sRole == "pos_2" then
	nAbilityBuildList = tAllAbilityBuildList[1]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
else
	nAbilityBuildList = tAllAbilityBuildList[2]
	nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 26,142 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_quelling_blade",
	"item_gauntlets",
	"item_magic_wand",
	"item_phase_boots",
	"item_soul_ring",
	"item_blink",
	"item_black_king_bar",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_berserkers_sabatons",
	"item_ultimate_scepter_2",
	"item_overwhelming_blink",
	"item_bloodstone",
	"item_kaya_and_sange",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 55,060 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_double_branches",
	"item_quelling_blade",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_blink",
	"item_black_king_bar",
	"item_ultimate_scepter",
	"item_shivas_guard",
	"item_berserkers_sabatons",
	"item_ultimate_scepter_2",
	"item_overwhelming_blink",
	"item_bloodstone",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1 has 304 matches, built from pos 3 (55,060) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_3"]
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 1,729 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_double_branches",
	"item_quelling_blade",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_heart",
	"item_blade_mail",
	"item_armlet",
	"item_berserkers_sabatons",
	"item_veil_of_discord",
	"item_bloodstone",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5 has 577 matches, built from pos 4 (1,729) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_double_gauntlets",
	"item_double_branches",
	"item_quelling_blade",
	"item_magic_wand",
	"item_soul_ring",
	"item_phase_boots",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_heart",
	"item_blade_mail",
	"item_armlet",
	"item_berserkers_sabatons",
	"item_veil_of_discord",
	"item_bloodstone",
	"item_glimmer_cape",
	"item_moon_shard",
	"item_ultimate_scepter_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_vanguard", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mid" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local onslaughtAbility =
	SafeAbility(bot:GetAbilityByName("primal_beast_onslaught"), "primal_beast_onslaught", "primal_beast")
local trampleAbility = SafeAbility(bot:GetAbilityByName("primal_beast_trample"), "primal_beast_trample", "primal_beast")
local uproarAbility = SafeAbility(bot:GetAbilityByName("primal_beast_uproar"), "primal_beast_uproar", "primal_beast")
local rockThrowAbility =
	SafeAbility(bot:GetAbilityByName("primal_beast_rock_throw"), "primal_beast_rock_throw", "primal_beast")
local pulverizeAbility =
	SafeAbility(bot:GetAbilityByName("primal_beast_pulverize"), "primal_beast_pulverize", "primal_beast")
local onslaughtReleaseAbility = SafeAbility(
	bot:GetAbilityByName("primal_beast_onslaught_release"),
	"primal_beast_onslaught_release",
	"primal_beast"
)
local botTarget, nearbyEnemies, nearbyAllies
local onslaughtDesire, onslaughtLocation
local onslaughtReleaseDesire
local trampleDesire
local uproarDesire
local rockThrowDesire, rockThrowLocation
local pulverizeDesire, pulverizeTarget
local onslaughtCastTime = 0
local onslaughtChargeTime = 0
-- Why the last ConsiderOnslaught said cast (engage, teleport, retreat, farm), for the onslaught-cast line.
local onslaughtCastInfo
local ENEMY_TOWER_IDS = {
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
}
local isGoingOnSomeone
local isRetreating
local isAttacking
local hpRatio
function X.SkillsComplement()
	isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	isRetreating = Fu.IsRetreating(bot)
	isAttacking = Fu.IsAttacking(bot)
	hpRatio = Fu.GetHP(bot)
	onslaughtAbility =
		SafeAbility(bot:GetAbilityByName("primal_beast_onslaught"), "primal_beast_onslaught", "primal_beast")
	trampleAbility = SafeAbility(bot:GetAbilityByName("primal_beast_trample"), "primal_beast_trample", "primal_beast")
	uproarAbility = SafeAbility(bot:GetAbilityByName("primal_beast_uproar"), "primal_beast_uproar", "primal_beast")
	rockThrowAbility =
		SafeAbility(bot:GetAbilityByName("primal_beast_rock_throw"), "primal_beast_rock_throw", "primal_beast")
	pulverizeAbility =
		SafeAbility(bot:GetAbilityByName("primal_beast_pulverize"), "primal_beast_pulverize", "primal_beast")
	onslaughtReleaseAbility = SafeAbility(
		bot:GetAbilityByName("primal_beast_onslaught_release"),
		"primal_beast_onslaught_release",
		"primal_beast"
	)
	botTarget = Fu.GetProperTarget(bot)
	nearbyEnemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
	nearbyAllies = Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE)
	if not bot:HasModifier("modifier_primal_beast_trample") then
		bot.trample_status = { "", 0, nil }
	end
	-- Uproar (no target, IMMEDIATE, ignores channel) does not break Trample's walk, but the busy check
	-- below blocked it for Trample's whole 5.5s; let it through during Trample only.
	if
		bot:HasModifier("modifier_primal_beast_trample")
		and not Fu.CanNotUseAbility(bot)
		and not bot:HasModifier("modifier_primal_beast_pulverize_self")
	then
		-- No Pulverize during Trample, except to stop an enemy's teleport or channel (#48, maintainer 2026-11-21).
		-- mode_outpost_generic.lua holds its Trample move orders until the Pulverize cast starts.
		local interruptTarget = X.ConsiderPulverizeInTrample()
		if interruptTarget ~= nil then
			bot._pulverizeHoldUntil = DotaTime() + 0.6
			bot:Action_UseAbilityOnEntity(pulverizeAbility, interruptTarget)
			return
		end
		if X.ConsiderUproar() > 0 then
			if DotaTime() >= (bot._uproarTrampleLogAt or -999) then
				bot._uproarTrampleLogAt = DotaTime() + 5
				pcall(
					print,
					string.format("[SHy-PRIMAL_BEAST] t=%.0f uproar during trample hp=%.2f", DotaTime(), hpRatio)
				)
			end
			bot:Action_UseAbility(uproarAbility)
			return
		end
	end
	if
		Fu.CanNotUseAbility(bot)
		or bot:HasModifier("modifier_prevent_taunts")
		or bot:HasModifier("modifier_primal_beast_onslaught_movement_adjustable")
		or bot:HasModifier("modifier_primal_beast_trample")
		or bot:HasModifier("modifier_primal_beast_pulverize_self")
	then
		return
	end
	uproarDesire = X.ConsiderUproar()
	if uproarDesire > 0 then
		bot:Action_UseAbility(uproarAbility)
		return
	end
	pulverizeDesire, pulverizeTarget = X.ConsiderPulverize()
	if pulverizeDesire > 0 then
		if Fu.CanBlackKingBar(bot) and bot.BlackKingBar ~= nil then
			bot:Action_ClearActions(false)
			bot:ActionQueue_UseAbility(bot.BlackKingBar)
			bot:ActionQueue_UseAbilityOnEntity(pulverizeAbility, pulverizeTarget)
			return
		end
		bot:Action_UseAbilityOnEntity(pulverizeAbility, pulverizeTarget)
		return
	end
	trampleDesire = X.ConsiderTrample()
	if trampleDesire > 0 then
		bot:Action_UseAbility(trampleAbility)
		return
	end
	onslaughtReleaseDesire = X.ConsiderBeginOnslaughtDesire()
	if onslaughtReleaseDesire > 0 then
		bot:Action_UseAbility(onslaughtReleaseAbility)
		onslaughtChargeTime = 0
		return
	end
	onslaughtCastInfo = nil
	onslaughtDesire, onslaughtLocation = X.ConsiderOnslaught()
	if onslaughtDesire > 0 then
		bot:Action_UseAbilityOnLocation(onslaughtAbility, onslaughtLocation)
		bot.onslaught_location = onslaughtLocation
		onslaughtCastTime = DotaTime()
		X.LogOnslaughtCast(onslaughtCastInfo)
		return
	end
	rockThrowDesire, rockThrowLocation = X.ConsiderRockThrow()
	if rockThrowDesire > 0 then
		bot:Action_UseAbilityOnLocation(rockThrowAbility, rockThrowLocation)
		return
	end
end
function X.ConsiderOnslaught()
	if not Fu.CanCastAbility(onslaughtAbility) or bot:IsRooted() or bot:HasModifier("modifier_bloodseeker_rupture") then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local maxDistance = onslaughtAbility:GetSpecialValueInt("max_distance")
	local knockbackDistance = onslaughtAbility:GetSpecialValueInt("knockback_distance")
	local chargeupTime = onslaughtAbility:GetSpecialValueFloat("chargeup_time")
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, 600)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
		then
			local alliesNearEnemy = Fu.GetAlliesNearLoc(enemyHero:GetLocation(), 1200)
			local enemiesNearEnemy = Fu.GetEnemiesNearLoc(enemyHero:GetLocation(), 1200)
			if #alliesNearEnemy >= #enemiesNearEnemy and enemyHero:HasModifier("modifier_teleporting") then
				local distance = GetUnitToUnitDistance(bot, enemyHero)
				local chargeTime = RemapValClamped(distance, 100, maxDistance, 0.3, chargeupTime)
				local castInfo = X.OnslaughtGlyphCheck("teleport", enemyHero, enemyHero:GetLocation(), chargeTime)
				if castInfo ~= nil then
					onslaughtChargeTime = chargeTime
					-- The charge is steered at status[2] (mode_outpost_generic.lua): the hero that teleports, not
					-- botTarget, which may be nil or another hero.
					bot.onslaught_status = { "engage", enemyHero }
					onslaughtCastInfo = castInfo
					return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
				end
			end
		end
	end
	-- Keep Onslaught for the escape when low (#48): game 044, none of his 4 deaths was saved by it.
	if isGoingOnSomeone and hpRatio >= 0.35 then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, maxDistance)
			and not Fu.IsEnemyBlackHoleInLocation(botTarget:GetLocation())
			and not Fu.IsEnemyChronosphereInLocation(botTarget:GetLocation())
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 1200)
			local enemiesNearTarget = Fu.GetEnemiesNearLoc(botTarget:GetLocation(), 1200)
			if #alliesNearTarget >= #enemiesNearTarget then
				local distance = GetUnitToUnitDistance(bot, botTarget)
				local chargeTime = RemapValClamped(distance, 100, maxDistance, 0.3, chargeupTime)
				local castInfo = X.OnslaughtGlyphCheck("engage", botTarget, botTarget:GetLocation(), chargeTime)
				if castInfo ~= nil then
					onslaughtChargeTime = chargeTime
					bot.onslaught_status = { "engage", botTarget }
					onslaughtCastInfo = castInfo
					return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
				end
			end
		end
	end
	-- Game 044: the escape charge started at 10-17% HP (t=326 hp=0.17 died while charging; t=1575 hp=0.10) and stood
	-- 1.3-1.5s charging while hit. Start earlier when chased (under 45% HP with a chaser, at retreat desire 0.5+),
	-- and with an enemy within 300 release after a short charge: game files chargeup_time 2.2 for max_distance 2000.
	local chasers = 0
	for _, enemyHero in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemyHero) and Fu.IsChasingTarget(enemyHero, bot) then
			chasers = chasers + 1
		end
	end
	local earlyEscape = hpRatio < 0.45 and chasers >= 1 and bot:GetActiveModeDesire() >= 0.5
	-- Game 045: 4 of 9 escape charges were followed by death within 3s: he stands charging (1.3s+) while hit. With an
	-- enemy hero within 600 the charge-up costs more than it gains; he just runs (logged once per 5s).
	local nearestEnemy = math.huge
	for _, enemyHero in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemyHero) then
			nearestEnemy = math.min(nearestEnemy, GetUnitToUnitDistance(bot, enemyHero))
		end
	end
	local tooClose = nearestEnemy <= 600
	if tooClose and isRetreating and DotaTime() >= (bot._onslaughtSkipLogAt or -999) then
		bot._onslaughtSkipLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-PRIMAL_BEAST] t=%.0f onslaught escape-skip why=too-close dist=%d hp=%.2f",
				DotaTime(),
				math.floor(nearestEnemy),
				hpRatio
			)
		)
	end
	if
		isRetreating
		and not Fu.IsRealInvisible(bot)
		and bot:WasRecentlyDamagedByAnyHero(4)
		and (bot:GetActiveModeDesire() > 0.7 or earlyEscape)
		and not tooClose
	then
		if
			Fu.IsValidHero(nearbyEnemies[1])
			and (not Fu.WeAreStronger(bot, 1200) and hpRatio < 0.75 or Fu.IsChasingTarget(nearbyEnemies[1], bot))
		then
			-- chargeTime is already a charge TIME (0.6-1.0 x chargeup_time); remapping it again as a distance
			-- (100..max_distance) always gave the 0.3s floor, so the escape charge went only a few hundred units.
			local chargeTime = RemapValClamped(
				GetUnitToUnitDistance(bot, nearbyEnemies[1]),
				600,
				1200,
				chargeupTime * 0.6,
				chargeupTime
			)
			onslaughtChargeTime = chargeTime
			X.LogOnslaughtRetreat(onslaughtChargeTime, chasers)
			bot.onslaught_status = { "retreat", Fu.GetTeamFountain() }
			-- The escape charge is not checked against Glyphed towers: refusing it could leave him to die.
			onslaughtCastInfo = { why = "retreat", target = nearbyEnemies[1], charge = chargeTime }
			return BOT_ACTION_DESIRE_HIGH, Fu.GetTeamFountain()
		end
	end
	if Fu.IsFarming(bot) or Fu.IsPushing(bot) and #nearbyAllies <= 1 or Fu.IsDefending(bot) and #nearbyEnemies == 0 then
		local manaCost = onslaughtAbility:GetManaCost()
		local nearbyCreeps = bot:GetNearbyCreeps(800, true)
		if
			Fu.IsValid(nearbyCreeps[1])
			and Fu.GetMP(bot) > 0.5
			and Fu.GetManaAfter(manaCost) > 0.3
			and not Fu.IsRunning(nearbyCreeps[1])
			and Fu.CanBeAttacked(nearbyCreeps[1])
			and isAttacking
		then
			local aoeLocation =
				bot:FindAoELocation(true, false, nearbyCreeps[1]:GetLocation(), 0, knockbackDistance, 0, 0)
			if
				#nearbyCreeps >= 4 and aoeLocation.count >= 4 and not Fu.HasItem(bot, "item_radiance")
				or #nearbyCreeps >= 2 and aoeLocation.count >= 2 and nearbyCreeps[1]:IsAncientCreep()
			then
				local distance = GetUnitToLocationDistance(bot, aoeLocation.targetloc)
				local chargeTime = RemapValClamped(distance, 100, maxDistance, 0.3, chargeupTime)
				local castInfo = X.OnslaughtGlyphCheck("farm", nearbyCreeps[1], aoeLocation.targetloc, chargeTime)
				if castInfo ~= nil then
					onslaughtChargeTime = chargeTime
					bot.onslaught_status = { "farm", aoeLocation.targetloc }
					onslaughtCastInfo = castInfo
					return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- [SHy-PRIMAL_BEAST] retreat onslaught charge time, at most once per 5s.
function X.LogOnslaughtRetreat(chargeTime, chasers)
	if DotaTime() < (bot._onslaughtLogAt or -999) then
		return
	end
	bot._onslaughtLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PRIMAL_BEAST] t=%.0f onslaught retreat charge=%.2fs hp=%.2f chasers=%d",
			DotaTime(),
			chargeTime,
			hpRatio,
			chasers or 0
		)
	)
end
-- A unit's name for the log lines; also a tower (Fu.IsValid is false for every building).
function X.UnitLabel(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	local name = unit:GetUnitName() or "-"
	name = string.gsub(name, "npc_dota_hero_", "")
	name = string.gsub(name, "npc_dota_", "")
	return name
end
-- #297 item 28 (game 240 t=4460, game 215 t=4432): the engage Onslaught started during the enemy's Glyph, and the
-- charge carried Primal Beast from 1513 to 810 and from 948 to 498 of the Glyphed tower (reach 868). The Glyph keeps
-- the tower from taking damage and gives a T2+ tower 5 more targets for 7 s. No Onslaught whose line ends in or runs
-- through a Glyphed enemy tower's reach (LaneTowerRules.GlyphChargeBlock); the line runs from here toward castLoc for
-- the charge's length (LaneTowerRules.ChargeLength). Decision D5 (goodnight 2027-01-02, #657 item 2, game 332 t=950:
-- the engage charge at Techies carried him from 1145 to 514 of the Radiant top T1 while the retreat's tower hold
-- ran and the tower-dive read said reckless): an engage charge into any live enemy tower's reach is refused while
-- that hold runs, and otherwise unless TowerDive.Allows. Returns the cast info, or nil when it is refused.
function X.OnslaughtGlyphCheck(why, target, castLoc, chargeTime)
	local info = { why = why, target = target, charge = chargeTime }
	if castLoc == nil then
		return info
	end
	local botLoc = bot:GetLocation()
	local dist = GetUnitToLocationDistance(bot, castLoc)
	local len = LaneTowerRules.ChargeLength(
		dist,
		chargeTime,
		onslaughtAbility:GetSpecialValueInt("max_distance"),
		onslaughtAbility:GetSpecialValueFloat("max_charge_time")
	)
	local endX, endY = botLoc.x, botLoc.y
	if dist > 1 then
		endX = botLoc.x + (castLoc.x - botLoc.x) / dist * len
		endY = botLoc.y + (castLoc.y - botLoc.y) / dist * len
	end
	info.dist, info.len = dist, len
	local hold = bot._glyphLeaveHold
	local now = DotaTime()
	local enemyTeam = GetOpposingTeam()
	for _, id in ipairs(ENEMY_TOWER_IDS) do
		local tower = GetTower(enemyTeam, id)
		-- Not Fu.IsValidBuilding: it also asks CanBeSeen and not IsInvulnerable, and a Glyphed tower out of sight
		-- must still count through the walk-out's hold below.
		if
			tower ~= nil
			and not tower:IsNull()
			and tower:IsAlive()
			and GetUnitToUnitDistance(bot, tower) <= len + 1200
		then
			-- The walk-out's own hold counts while its Glyph time runs: HasModifier can flicker on lost sight (game 108).
			local glyphed = tower:HasModifier("modifier_fountain_glyph")
				or type(hold) == "table" and hold.tower == tower and (hold.untilAt or 0) > now
			-- Decision D5: only the engage charge is checked against a tower that is not Glyphed; the escape and
			-- teleport-interrupt charges never are (the escape does not come here), nor the farm charge.
			local engage = why == "engage"
			local towerHeld = engage
				and LaneTowerRules.TowerHoldOn(bot._towerChaseHold, tower, now, tower:GetUnitName())
			if glyphed or engage then
				local okRange, rawRange = pcall(tower.GetAttackRange, tower)
				local reach = LaneTowerRules.Reach(
					okRange and rawRange or nil,
					tower:GetBoundingRadius(),
					bot:GetBoundingRadius()
				)
				local towerLoc = tower:GetLocation()
				local ax, ay = botLoc.x - towerLoc.x, botLoc.y - towerLoc.y
				local startDist = math.sqrt(ax * ax + ay * ay)
				local block, lineDist =
					LaneTowerRules.GlyphChargeBlock(ax, ay, endX - towerLoc.x, endY - towerLoc.y, reach)
				if block ~= nil and glyphed then
					X.LogOnslaughtSkip(block, info, tower, startDist, lineDist, reach)
					return nil
				end
				-- Decision D5 (goodnight 2027-01-02, #657 item 2): an engage charge into a tower that is not Glyphed.
				-- Refused while the retreat's tower hold runs for it (hold=1); else refused unless the tower-dive read
				-- lets him chase this target under it (dive=: TowerDive.Allows's why).
				if block ~= nil then
					local towerBlock = (string.gsub(block, "^glyph%-", "tower-"))
					if towerHeld then
						X.LogOnslaughtSkip(towerBlock, info, tower, startDist, lineDist, reach, " hold=1 dive=-")
						return nil
					end
					local go, diveWhy = X.TowerDiveAllows(target, tower)
					if not go then
						X.LogOnslaughtSkip(
							towerBlock,
							info,
							tower,
							startDist,
							lineDist,
							reach,
							" hold=0 dive=" .. tostring(diveWhy or "-")
						)
						return nil
					end
				end
				-- glyphGap= on the cast line: how far outside the reach the line stays from a Glyphed tower it closes in on.
				if glyphed and lineDist < startDist - LaneTowerRules.CHARGE_CLOSER_PAD then
					local gap = lineDist - reach
					if info.glyphGap == nil or gap < info.glyphGap then
						info.glyphGap, info.glyphTower = gap, tower
					end
				end
			end
		end
	end
	return info
end
-- May he chase this target under this enemy tower (decision D5)? The tower-dive read behind attack mode's
-- `dive-skip why=reckless` (tower_dive.lua). Returns go and why. On X so a test can answer it.
function X.TowerDiveAllows(target, tower)
	return require(GetScriptDirectory() .. "/lib/systems/tower_dive").Allows(bot, target, tower, "onslaught")
end
-- [SHy-PRIMAL_BEAST] onslaught-skip: an Onslaught refused by the Glyph check (why=glyph-end|glyph-through) or by the
-- tower check of decision D5 (why=tower-end|tower-through, with tail " hold=0|1 dive=<TowerDive why>"), at most every
-- 3 s for the same reason, cast kind and tower (and at most once a second in all).
function X.LogOnslaughtSkip(block, info, tower, startDist, lineDist, reach, tail)
	local now = DotaTime()
	local key = block .. info.why .. X.UnitLabel(tower)
	if now < (bot._onslaughtGlyphSkipAnyAt or -999) then
		return
	end
	if key == bot._onslaughtGlyphSkipKey and now < (bot._onslaughtGlyphSkipAt or -999) then
		return
	end
	bot._onslaughtGlyphSkipKey = key
	bot._onslaughtGlyphSkipAt = now + 3
	bot._onslaughtGlyphSkipAnyAt = now + 1
	pcall(
		print,
		string.format(
			"[SHy-PRIMAL_BEAST] t=%.0f primal_beast onslaught-skip why=%s from=%s tower=%s target=%s dist=%d len=%d towerDist=%d lineDist=%d reach=%d hp=%.2f",
			now,
			block,
			info.why,
			X.UnitLabel(tower),
			X.UnitLabel(info.target),
			math.floor(info.dist or -1),
			math.floor(info.len or -1),
			math.floor(startDist or -1),
			math.floor(lineDist or -1),
			math.floor(reach or -1),
			hpRatio or -1
		) .. (tail or "")
	)
end
-- [SHy-PRIMAL_BEAST] onslaught-cast: why the Onslaught went out (engage, teleport, retreat, farm; #297 item 28: games
-- 240 and 215 did not say), at most every 3 s unless the reason changes. glyphGap= only when the line closes in on a
-- Glyphed enemy tower: how far outside its reach the line's closest point stays. dist=/len= are -1 for the escape.
function X.LogOnslaughtCast(info)
	if info == nil then
		return
	end
	local now = DotaTime()
	if info.why == bot._onslaughtCastLogWhy and now < (bot._onslaughtCastLogAt or -999) then
		return
	end
	bot._onslaughtCastLogWhy = info.why
	bot._onslaughtCastLogAt = now + 3
	local glyph = ""
	if info.glyphGap ~= nil then
		glyph = string.format(" glyphGap=%d glyphTower=%s", math.floor(info.glyphGap), X.UnitLabel(info.glyphTower))
	end
	pcall(
		print,
		string.format(
			"[SHy-PRIMAL_BEAST] t=%.0f primal_beast onslaught-cast why=%s target=%s dist=%d len=%d charge=%.2f hp=%.2f mode=%d%s",
			now,
			info.why,
			X.UnitLabel(info.target),
			math.floor(info.dist or -1),
			math.floor(info.len or -1),
			info.charge or -1,
			hpRatio or -1,
			bot:GetActiveMode() or -1,
			glyph
		)
	)
end
function X.ConsiderBeginOnslaughtDesire()
	if not Fu.CanCastAbility(onslaughtReleaseAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	if DotaTime() >= onslaughtCastTime + onslaughtChargeTime then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderTrample()
	if not trampleAbility:IsFullyCastable() or bot:IsRooted() then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = trampleAbility:GetSpecialValueInt("effect_radius")
	local duration = trampleAbility:GetSpecialValueFloat("duration")
	local baseDamage = trampleAbility:GetSpecialValueInt("base_damage")
	local nearbyTowers = bot:GetNearbyTowers(1600, true)
	if isGoingOnSomeone then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanBeAttacked(botTarget)
			and Fu.IsInRange(bot, botTarget, radius)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_item_blade_mail_reflect")
		then
			bot.trample_status = { "engaging", botTarget:GetLocation(), botTarget }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if isRetreating and not Fu.IsRealInvisible(bot) and bot:WasRecentlyDamagedByAnyHero(3) then
		if
			Fu.IsValidHero(nearbyEnemies[1])
			and Fu.CanBeAttacked(nearbyEnemies[1])
			and Fu.IsInRange(bot, nearbyEnemies[1], radius)
			and not nearbyEnemies[1]:HasModifier("modifier_item_blade_mail_reflect")
		then
			bot.trample_status = { "retreating", Fu.GetTeamFountain(), nil }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	local nearbyCreeps = bot:GetNearbyCreeps(800, true)
	local alliesNearBot = Fu.GetAlliesNearLoc(bot:GetLocation(), 800)
	if
		(Fu.IsFarming(bot) or Fu.IsPushing(bot) and #alliesNearBot <= 1 or Fu.IsDefending(bot))
		and Fu.GetManaAfter(trampleAbility:GetManaCost()) > 0.35
	then
		if
			Fu.IsValid(nearbyCreeps[1])
			and (#nearbyCreeps >= 3 and not Fu.HasItem(bot, "item_radiance") or #nearbyCreeps >= 2 and nearbyCreeps[1]:IsAncientCreep())
			and not Fu.IsRunning(nearbyCreeps[1])
			and Fu.CanBeAttacked(nearbyCreeps[1])
			and isAttacking
		then
			bot.trample_status = { "farming", 0, nil }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsLaning(bot) and #nearbyEnemies == 0 then
		if
			#nearbyCreeps >= 3
			and Fu.IsValid(nearbyCreeps[1])
			and not Fu.IsRunning(nearbyCreeps[1])
			and Fu.CanBeAttacked(nearbyCreeps[1])
			and isAttacking
		then
			if
				#nearbyTowers == 0
				or Fu.IsValidBuilding(nearbyTowers[1])
					and GetUnitToUnitDistance(nearbyCreeps[1], nearbyTowers[1]) > 900
			then
				bot.trample_status = { "laning", 0, nil }
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and not enemyHero:IsInvulnerable()
			and Fu.IsInRange(bot, enemyHero, radius)
			-- datafeed: Trample deals magical damage (base + a share of his attack damage).
			and Fu.CanKillTarget(enemyHero, baseDamage * duration, DAMAGE_TYPE_MAGICAL)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_item_blade_mail_reflect")
		then
			bot.trample_status = { "engaging", enemyHero:GetLocation(), enemyHero }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and not botTarget:IsAttackImmune()
			and Fu.IsInRange(bot, botTarget, radius)
			and isAttacking
		then
			bot.trample_status = { "miniboss", botTarget:GetLocation(), botTarget }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, radius) and isAttacking then
			bot.trample_status = { "miniboss", botTarget:GetLocation(), botTarget }
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderUproar()
	if not Fu.CanCastAbility(uproarAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	local radius = uproarAbility:GetSpecialValueInt("radius")
	local uproarStacks = Fu.GetModifierCount(bot, "modifier_primal_beast_uproar")
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, radius)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if
				uproarStacks >= 4
				or Fu.IsChasingTarget(bot, botTarget) and uproarStacks >= 2
				or hpRatio < 0.5 and uproarStacks >= 3
				or hpRatio < 0.25 and uproarStacks >= 1
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if isRetreating and not Fu.IsRealInvisible(bot) and bot:WasRecentlyDamagedByAnyHero(3) then
		if
			Fu.IsValidTarget(nearbyEnemies[1])
			and Fu.IsInRange(bot, nearbyEnemies[1], radius)
			and (Fu.IsChasingTarget(nearbyEnemies[1], bot) or hpRatio < 0.5)
			and not Fu.IsDisabled(nearbyEnemies[1])
			and uproarStacks >= 2
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderRockThrow()
	if not Fu.CanCastAbility(rockThrowAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, rockThrowAbility:GetCastRange())
	local castPoint = rockThrowAbility:GetCastPoint()
	local radius = rockThrowAbility:GetSpecialValueInt("impact_radius")
	local maxTravelTime = rockThrowAbility:GetSpecialValueFloat("max_travel_time")
	local minRange = rockThrowAbility:GetSpecialValueInt("min_range")
	local damage = rockThrowAbility:GetSpecialValueInt("base_damage")
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not Fu.IsInRange(bot, enemyHero, minRange)
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			if enemyHero:IsChanneling() then
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
			end
			if
				Fu.WillKillTarget(enemyHero, damage, DAMAGE_TYPE_PHYSICAL, castPoint + maxTravelTime)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, castPoint + maxTravelTime)
			end
		end
	end
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		if #enemiesInRadius >= 2 then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	-- Game data: 325 damage, 1.4s stun in 225, min range 550, travel 0.65-1.75s (taken as growing with
	-- distance over 550-1800). Was never thrown to start a fight or to stop a chaser.
	local function Flight(unit)
		local distance = Clamp(GetUnitToUnitDistance(bot, unit), minRange, 1800)
		return castPoint
			+ rockThrowAbility:GetSpecialValueFloat("min_travel_time")
			+ (distance - minRange)
				/ math.max(1800 - minRange, 1)
				* (maxTravelTime - rockThrowAbility:GetSpecialValueFloat("min_travel_time"))
	end
	local function Usable(unit)
		return Fu.IsValidHero(unit)
			and Fu.CanCastOnNonMagicImmune(unit)
			and not Fu.IsSuspiciousIllusion(unit)
			and not Fu.IsInRange(bot, unit, minRange)
			and Fu.IsInRange(bot, unit, castRange)
	end
	if isGoingOnSomeone and Usable(botTarget) and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe") then
		print(
			string.format(
				"[SHy-PRIMAL_BEAST] rock-throw why=engage target=%s dist=%d",
				botTarget:GetUnitName(),
				GetUnitToUnitDistance(bot, botTarget)
			)
		)
		return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(botTarget, Flight(botTarget))
	end
	if isRetreating then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Usable(enemyHero)
				and Fu.IsInRange(bot, enemyHero, 1200)
				and (bot:WasRecentlyDamagedByHero(enemyHero, 2.0) or Fu.IsChasingTarget(enemyHero, bot))
			then
				print(
					string.format(
						"[SHy-PRIMAL_BEAST] rock-throw why=retreat target=%s dist=%d",
						enemyHero:GetUnitName(),
						GetUnitToUnitDistance(bot, enemyHero)
					)
				)
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, Flight(enemyHero))
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderPulverize()
	if not Fu.CanCastAbility(pulverizeAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, pulverizeAbility:GetCastRange())
	local bonusDamagePerHit = pulverizeAbility:GetSpecialValueInt("bonus_damage_per_hit")
	local damage = pulverizeAbility:GetSpecialValueInt("damage") + bonusDamagePerHit * 3
	local channelTime = pulverizeAbility:GetSpecialValueFloat("channel_time")
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange * 2)
			and Fu.CanCastOnMagicImmune(enemyHero)
			and Fu.CanCastOnTargetAdvanced(enemyHero)
		then
			if enemyHero:IsChanneling() and not Fu.IsInLaningPhase() then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
			if
				Fu.CanKillTarget(enemyHero, damage * channelTime, DAMAGE_TYPE_MAGICAL)
				and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
				and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
				and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
				and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
		end
	end
	if isGoingOnSomeone then
		if
			Fu.IsValidTarget(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange * 2)
			and Fu.CanCastOnMagicImmune(botTarget)
			and Fu.CanCastOnTargetAdvanced(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if Fu.IsInLaningPhase() and not Fu.IsInTeamFight(bot, 1600) then
				local alliesNearTarget = Fu.GetAlliesNearLoc(botTarget:GetLocation(), 800)
				if botTarget:GetHealth() <= Fu.GetTotalEstimatedDamageToTarget(alliesNearTarget, botTarget) then
					return BOT_ACTION_DESIRE_HIGH, botTarget
				end
			else
				return BOT_ACTION_DESIRE_HIGH, botTarget
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- During Trample only an interrupt: an enemy hero in cast range that teleports, channels or is casting a
-- channelled ultimate. Datafeed (hero 137): Pulverize cast point 0.25, cast range 200, a 2.3s channel; Trample lasts 5.5s.
-- A TP (3.0s, 7.42 items.txt) must have more than cast point + 0.1s left. Not when the Trample walk turns home
-- (the same rules as mode_outpost_generic.lua's TrampleToBase: outnumbered, or hurt and weaker): he would stand
-- 2.3s in a losing fight. [SHy-PRIMAL_BEAST] pulverize why=interrupt-in-trample target= channel= left=
function X.ConsiderPulverizeInTrample()
	if not Fu.CanCastAbility(pulverizeAbility) or isRetreating then
		return nil
	end
	-- A Trample cast to escape always walks home (mode_outpost_generic.lua).
	if type(bot.trample_status) == "table" and bot.trample_status[1] == "retreating" then
		return nil
	end
	local allies = Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
	local enemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
	if #enemies > #allies + 1 or not Fu.WeAreStronger(bot, 800) and hpRatio < 0.55 or hpRatio < 0.3 then
		return nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, pulverizeAbility:GetCastRange())
	local castPoint = pulverizeAbility:GetCastPoint()
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and Fu.CanCastOnMagicImmune(enemyHero)
			and Fu.CanCastOnTargetAdvanced(enemyHero)
		then
			local teleporting = enemyHero:HasModifier("modifier_teleporting")
			-- An ultimate in its cast point counts only when it is a channelled one (Black Hole, Death Ward, ...).
			local channelledUltimate = false
			if Fu.IsCastingUltimateAbility(enemyHero) then
				local active = enemyHero:GetCurrentActiveAbility()
				channelledUltimate = active ~= nil and not active:IsNull() and (active:GetChannelTime() or 0) > 0
			end
			if teleporting or enemyHero:IsChanneling() or channelledUltimate then
				local left = -1
				local inTime = true
				if teleporting then
					left = Fu.GetModifierTime(enemyHero, "modifier_teleporting")
					inTime = InterruptRules.LandsBeforeChannelEnds(InterruptRules.ArrivalTime(castPoint, 0), left)
				end
				if inTime then
					local channel = "tp"
					if not teleporting then
						local active = enemyHero:GetCurrentActiveAbility()
						channel = active ~= nil and not active:IsNull() and active:GetName() or "unknown"
					end
					if DotaTime() >= (bot._pulverizeTrampleLogAt or -999) then
						bot._pulverizeTrampleLogAt = DotaTime() + 3
						pcall(
							print,
							string.format(
								"[SHy-PRIMAL_BEAST] t=%.0f pulverize why=interrupt-in-trample target=%s channel=%s left=%.2f dist=%d",
								DotaTime(),
								enemyHero:GetUnitName(),
								channel,
								left,
								GetUnitToUnitDistance(bot, enemyHero)
							)
						)
					end
					return enemyHero
				end
			end
		end
	end
	return nil
end
-- The fields of the charge-at-heroes lines (#515; read: AreaOpen.Charge's, a read not made prints "-"). enemies= the
-- enemy heroes the verdict counts at the landing (in sight + fog), fog= the fogged ones, allies= ours near the landing
-- (the charger too), followers= allies who reach it within limit= seconds (the charge time), eta= the nearest of them,
-- need= the followers the verdict asks for (Rules.ChargeFollowersNeeded of enemies=; "-" before the enemy read).
function X.OnslaughtFields(read, target, distance)
	local Rules = AreaOpen.Rules
	local enemies = nil
	if read.seen ~= nil then
		enemies = read.seen + (read.fogged or 0)
	end
	return string.format(
		"target=%s followers=%s eta=%s limit=%.1f hp=%.2f enemies=%s fog=%s allies=%s dist=%d fogBy=%s need=%s",
		(string.gsub(target:GetUnitName() or "?", "npc_dota_hero_", "")),
		Rules.CountText(read.followers),
		Rules.EtaText(read.eta),
		read.limit or 0,
		read.hp or 0,
		Rules.CountText(enemies),
		Rules.CountText(read.fogged),
		Rules.CountText(read.allies),
		math.floor(distance or 0),
		read.fogHeroes or "-",
		enemies ~= nil and Rules.CountText(Rules.ChargeFollowersNeeded(enemies)) or "-"
	)
end
-- [SHy-PRIMAL_BEAST] t= primal_beast onslaught why=engage ...: the charge at heroes goes (at most once per 3 s).
function X.LogOnslaughtEngage(read, target, distance)
	if DotaTime() < (bot._onslaughtEngageLogAt or -999) then
		return
	end
	bot._onslaughtEngageLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-PRIMAL_BEAST] t=%.0f primal_beast onslaught why=engage %s",
			DotaTime(),
			X.OnslaughtFields(read, target, distance)
		)
	)
end
-- [SHy-PRIMAL_BEAST] t= primal_beast onslaught-skip why=hp|count|fog|followers ...: the charge at heroes is held (at
-- most once per 5 s; the caller makes every read when this line is due).
function X.LogOnslaughtEngageSkip(read, target, distance)
	bot._onslaughtEngageSkipLogAt = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PRIMAL_BEAST] t=%.0f primal_beast onslaught-skip why=%s %s",
			DotaTime(),
			read.why or "?",
			X.OnslaughtFields(read, target, distance)
		)
	)
end
-- The charge at heroes (#515; maintainer, 2026-12-30: "go" on the plan) goes through the area-open follower read as a
-- charge path (AreaOpen.Charge, area_open_rules.lua ChargeVerdict): HP 50%+ (game 253 charged at 38-43% and died 6-8 s
-- later), ours near the target against the enemies there in sight and in the fog (last-seen info), and allies who
-- reach the landing within the charge time (1 when 1-2 enemy heroes are at the landing, 2 for 3+; maintainer
-- 2026-12-31) (wind-up + travel at charge_speed, heroes/npc_dota_hero_primal_beast.txt:
-- 1200). Games 211 and 212: 8 deaths each within 4 s of his own charge or Trample. It wraps X.ConsiderOnslaught and
-- reads only the engage branch's answer (status "engage" on botTarget, aimed at botTarget), so the teleport-interrupt,
-- escape and farm charges pass as they are; the wrapper sits apart from that function's lines (PR #297 changes them).
-- A held charge prints X.LogOnslaughtEngageSkip and is read again after AreaOpen.Rules.CHARGE_RECHECK (the fog and
-- follower reads are not run on every think of a hold); a charge that goes always comes from a fresh read.
-- Is this ConsiderOnslaught answer the engage branch's charge at botTarget?
function X.IsEngageCharge(location)
	local status = bot.onslaught_status
	if not isGoingOnSomeone or type(status) ~= "table" or status[1] ~= "engage" or status[2] ~= botTarget then
		return false
	end
	if not Fu.IsValidHero(botTarget) or location == nil or type(location) == "number" then
		return false
	end
	if (location - botTarget:GetLocation()):Length2D() > 1 then
		return false
	end
	-- A teleporting target within 600 is the teleport-interrupt charge's (it comes first): not gated.
	return not (botTarget:HasModifier("modifier_teleporting") and GetUnitToUnitDistance(bot, botTarget) <= 600)
end
X.ConsiderOnslaughtBase = X.ConsiderOnslaught
function X.ConsiderOnslaught()
	local desire, location = X.ConsiderOnslaughtBase()
	if desire <= 0 or not X.IsEngageCharge(location) then
		return desire, location
	end
	if DotaTime() < (bot._onslaughtEngageRecheckAt or -999) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local distance = GetUnitToUnitDistance(bot, botTarget)
	local maxDistance = onslaughtAbility:GetSpecialValueInt("max_distance")
	local chargeupTime = onslaughtAbility:GetSpecialValueFloat("chargeup_time")
	-- The wind-up the release timer waits (the engage branch's own remap), then the travel.
	local windup = RemapValClamped(distance, 100, maxDistance, 0.3, chargeupTime)
	local chargeSeconds =
		AreaOpen.Rules.ChargeSeconds(windup, distance, onslaughtAbility:GetSpecialValueInt("charge_speed"))
	local skipLogDue = DotaTime() >= (bot._onslaughtEngageSkipLogAt or -999)
	local ok, read = AreaOpen.Charge(bot, botTarget:GetLocation(), chargeSeconds, skipLogDue)
	if ok then
		X.LogOnslaughtEngage(read, botTarget, distance)
		return desire, location
	end
	bot._onslaughtEngageRecheckAt = DotaTime() + AreaOpen.Rules.CHARGE_RECHECK
	if skipLogDue then
		X.LogOnslaughtEngageSkip(read, botTarget, distance)
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
return X
