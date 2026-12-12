-- Lone Druid Bear: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local loneDruid = Utils.GetLoneDruid(bot)
if loneDruid then
	if loneDruid.bear == nil or not loneDruid.bear:IsAlive() then
		loneDruid.bear = bot
	end
	if loneDruid.hero and loneDruid.hero.assignedRole then
		bot.assignedRole = loneDruid.hero.assignedRole
	else
		bot.assignedRole = 1
	end
end
bot.isBear = true
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 0 }, ["t20"] = { 0, 0 }, ["t15"] = { 0, 0 }, ["t10"] = { 0, 0 } }
local tAllAbilityBuildList = { {} }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
sRoleItemsBuyList["pos_1"] = {}
sRoleItemsBuyList["pos_2"] = sRoleItemsBuyList["pos_1"]
sRoleItemsBuyList["pos_3"] = sRoleItemsBuyList["pos_1"]
sRoleItemsBuyList["pos_4"] = sRoleItemsBuyList["pos_1"]
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_1"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X.BearItemsList = {
	"item_orb_of_venom",
	"item_phase_boots",
	"item_diffusal_blade",
	"item_desolator",
	"item_assault",
	"item_monkey_king_bar",
	"item_ultimate_scepter",
	"item_ultimate_scepter_2",
	"item_moon_shard",
}
X.BearItemsMap = {}
for _, itemName in ipairs(X.BearItemsList) do
	X.BearItemsMap[itemName] = true
end
Utils.GetLoneDruid(bot).bearItemsMap = X.BearItemsMap
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	Minion.MinionThink(hMinionUnit)
end
local returnAbility = bot:GetAbilityByName(sAbilityList[1])
local savageRoarAbility = bot:GetAbilityByName("lone_druid_savage_roar_bear")
local returnDesire
local savageRoarDesire
local mpRatio, hpRatio, botTarget, distanceFromHero
local function logCast(what, detail)
	-- A cast decision can repeat for the few frames between the order and the cooldown starting.
	if DotaTime() < (bot.ldCastLogAt or -999) then
		return
	end
	bot.ldCastLogAt = DotaTime() + 3
	local name = (string.gsub(bot:GetUnitName(), "npc_dota_", ""))
	print(string.format("[SHy-LD] t=%.0f %s %s %s", DotaTime(), name, what, detail or ""))
end
function X.SkillsComplement()
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	botTarget = Fu.GetProperTarget(Utils.GetLoneDruid(bot).hero)
	if botTarget ~= nil then
		bot:SetTarget(botTarget)
	end
	botTarget = Fu.GetProperTarget(bot)
	distanceFromHero = GetUnitToUnitDistance(Utils.GetLoneDruid(bot).hero, bot)
	returnDesire = X.ConsiderQ()
	if returnDesire > 0 then
		bot:Action_UseAbility(returnAbility)
		return
	end
	savageRoarDesire = X.ConsiderSavageRoar()
	if savageRoarDesire > 0 then
		bot:Action_UseAbility(savageRoarAbility)
		return
	end
end
-- Game file `lone_druid_spirit_bear_return`: DOTA_ABILITY_BEHAVIOR_CHANNELLED, AbilityChannelTime 3.0,
-- cooldown 30. Any damage interrupts the channel, so start it only when no enemy hero is near the bear and
-- the bear was not just hit by one (#341).
function X.IsSafeToChannel()
	if bot:WasRecentlyDamagedByAnyHero(1.5) then
		return false
	end
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 900, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			return false
		end
	end
	return true
end
function X.ConsiderQ()
	if not returnAbility:IsFullyCastable() then
		return 0
	end
	if not Utils.GetLoneDruid(bot).hero:IsAlive() then
		return 0
	end
	if Fu.GetHP(bot) < 0.9 and bot:DistanceFromFountain() < 450 then
		return 0
	end
	if
		distanceFromHero > 3000
		and Fu.GetHP(bot) > 0.25
		and not Fu.IsRetreating(bot)
		and not Fu.Item.HasItem(bot, "item_ultimate_scepter")
		and X.IsSafeToChannel()
	then
		logCast("return", string.format("why=far distance=%.0f", distanceFromHero))
		return BOT_ACTION_DESIRE_HIGH
	end
	if
		Utils.GetLoneDruid(bot).hero:WasRecentlyDamagedByAnyHero(2)
		and Fu.GetHP(Utils.GetLoneDruid(bot).hero) < 0.9
		and Fu.GetHP(bot) > 0.25
		and not Fu.IsRetreating(bot)
		and distanceFromHero > 3000
		and X.IsSafeToChannel()
	then
		local nearbyEnemies = Fu.GetNearbyHeroes(Utils.GetLoneDruid(bot).hero, 1000, true, BOT_MODE_NONE)
		if #nearbyEnemies >= 1 then
			logCast("return", string.format("why=help-druid distance=%.0f", distanceFromHero))
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Game file `lone_druid_savage_roar_bear`: radius 375, fear 1.1/1.4/1.7/2.0, cooldown 38/32/26/20,
-- `only_affects_player_units 1`, no Shard upgrade. The fear sends its target toward its base, so it is cast
-- only on an enemy that is already on the bear or the druid (or chasing either, channeling, casting), never
-- on the bear's own chase target (#341).
function X.ConsiderSavageRoar()
	if not savageRoarAbility:IsFullyCastable() then
		return 0
	end
	local druid = Utils.GetLoneDruid(bot).hero
	local radius = savageRoarAbility:GetSpecialValueInt("radius")
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, radius, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		local onUs = Fu.IsValidHero(enemyHero)
			and (enemyHero:GetAttackTarget() == bot or (druid ~= nil and enemyHero:GetAttackTarget() == druid))
		-- Safe on an invalid handle: IsChasingTarget checks the unit itself.
		local attackingUs = onUs
			or Fu.IsChasingTarget(enemyHero, bot)
			or (druid ~= nil and Fu.IsChasingTarget(enemyHero, druid))
		if
			Fu.IsValidTarget(enemyHero)
			and (attackingUs or enemyHero:IsChanneling() or enemyHero:IsUsingAbility())
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not Fu.IsDisabled(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanCastOnTargetAdvanced(enemyHero)
		then
			logCast("roar", string.format("why=fear target=%s", enemyHero:GetUnitName()))
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
return X
