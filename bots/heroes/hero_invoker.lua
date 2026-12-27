-- Invoker: skill build, item build, and ability use for this hero.
-- Accidental globals made file-local (#13): every bot shares one Lua state, so these were shared.
local botTarget, CataclysmDesire, ConsiderFirstSpell, CheckAbilityUsage
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local EscapeRules = require(GetScriptDirectory() .. "/lib/systems/invoker_escape_rules")
local PlayRules = require(GetScriptDirectory() .. "/lib/systems/invoker_play_rules")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = {
	-- 7.41b replaced +1 Orb Levels (right) with Forged Spirit armor reduction; take +Chaos Meteors (left).
	{ ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } },
	{ ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 10, 0 } },
}
-- 8 levels per orb: 7.41b's extra points at levels 6, 12 and 18 fund the 8th orb level.
local tAllAbilityBuildList = {
	{ 2, 1, 2, 1, 3, 1, 2, 1, 2, 2, 3, 3, 3, 3, 3, 3, 2, 2, 1, 1, 1, 2, 1, 3 },
	{ 3, 1, 3, 1, 2, 3, 1, 3, 1, 3, 2, 3, 2, 3, 2, 2, 2, 2, 1, 1, 1, 3, 1, 2 },
}
local nAbilityBuildList = tAllAbilityBuildList[1]
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
local sRoleItemsBuyList = {}
-- 7.41: Invoker's Aghanim's Scepter and Shard stay inert until he activates them and picks one
-- of three upgrades. Tested (games 016 and 017): bought, they sit in the inventory as castable
-- items with no buff; cast by the bot, nothing changes (same abilities, still inert). The bot API
-- cannot make the pick, so he does not buy them.
-- #592 (maintainer, 2026-12-27): "mid invoker do not build boot of travel early game. aim for power thread instead.
-- then bloodthorn / early items -> null tallisman -> basic shoe -> power thread -> urn -> orchid -> bloodthorn". Pos 1
-- and 2 buy Power Treads (Boots of Speed first, item.lua), Orchid and Bloodthorn, and Boots of Travel only after the
-- Bloodthorn; the team-item plan puts the team's Urn of Shadows in right after the Treads (item_strategy.lua CLAIMS).
-- No Meteor Hammer: the bot cannot time its 2 s channel. Hand-edited (the generator's cache holds another week);
-- tools/item-builds/pins.json keeps the decision for the next regeneration.
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 145,329 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_mantle",
	"item_circlet",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_orchid",
	"item_bloodthorn",
	"item_travel_boots",
	"item_octarine_core",
	"item_black_king_bar",
	"item_sheepstick",
	"item_refresher",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2_qe, 145,329 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2_qe"] = {
	"item_tango",
	"item_double_branches",
	"item_mantle",
	"item_circlet",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_orchid",
	"item_bloodthorn",
	"item_travel_boots",
	"item_octarine_core",
	"item_black_king_bar",
	"item_sheepstick",
	"item_refresher",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1, 1,102 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_power_treads",
	"item_orchid",
	"item_bloodthorn",
	"item_witch_blade",
	"item_travel_boots",
	"item_soul_booster",
	"item_black_king_bar",
	"item_octarine_core",
	"item_refresher",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 3, 2,697 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_boots",
	"item_meteor_hammer",
	"item_travel_boots",
	"item_blink",
	"item_soul_booster",
	"item_black_king_bar",
	"item_octarine_core",
	"item_refresher",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 4, 35,690 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_mantle",
	"item_circlet",
	"item_null_talisman",
	"item_magic_wand",
	"item_boots",
	"item_spirit_vessel",
	"item_blink",
	"item_travel_boots",
	"item_octarine_core",
	"item_rod_of_atos",
	"item_black_king_bar",
	"item_gungir",
	"item_moon_shard",
	"item_travel_boots_2",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 5, 20,346 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_branches",
	"item_mantle",
	"item_circlet",
	"item_null_talisman",
	"item_magic_wand",
	"item_boots",
	"item_spirit_vessel",
	"item_force_staff",
	"item_blink",
	"item_travel_boots",
	"item_sheepstick",
	"item_rod_of_atos",
	"item_gungir",
	"item_moon_shard",
	"item_travel_boots_2",
}
X["sBuyList"] = sRoleItemsBuyList[sRole]
if Utils["GameStates"]["invoker"] == nil then
	if (sRole == "pos_2" or sRole == "pos_1") and RandomInt(1, 9) >= 3 then
		Utils["GameStates"]["invoker"] = { roleType = "pos_2_qe" }
	else
		Utils["GameStates"]["invoker"] = { roleType = "pos_2" }
	end
else
	if Utils["GameStates"]["invoker"].roleType == "pos_2_qe" then
		X["sBuyList"] = sRoleItemsBuyList["pos_2_qe"]
		nAbilityBuildList = tAllAbilityBuildList[2]
		nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
	end
end
-- #592: a mid Invoker owns the team's Urn of Shadows (item_strategy.lua CLAIMS) and sells it for the Refresher Orb's
-- slot (the seventh item of the pos 1/2 lists).
X["sSellList"] = {
	"item_black_king_bar",
	"item_quelling_blade",
	"item_sheepstick",
	"item_hand_of_midas",
	"item_octarine_core",
	"item_null_talisman",
	"item_refresher",
	"item_urn_of_shadows",
}
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_antimage" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = false
function X.MinionThink(hMinionUnit)
	if Utils.IsUnitWithName(hMinionUnit, "forged_spirit") and bot:IsAlive() then
		X.SpiritThink(hMinionUnit)
	else
		Minion.MinionThink(hMinionUnit)
	end
end
-- Forged Spirits (maintainer, 2026-12-27: "forge spirit not auto attacking creeps to push when no hero to focus, the
-- spirits also don't retreat when low HP"). Before, with no target of Invoker's they stood idle, and they walked to the
-- fountain only under 50% HP inside his target's attack range. Now: (a) Invoker's hero target, (b) else the nearest
-- enemy lane creep within PlayRules.SPIRIT_CREEP_RADIUS of him (or the creep he hits himself), not under an enemy tower
-- our creeps do not tank, (c) else such a tower, (d) else stay near him. Hurt (PlayRules.SpiritBack) a spirit steps
-- behind him. MinionThink runs every 0.3 s per spirit (bot_generic.lua); an attack order goes out only for a new target.
function X.SpiritThink(spirit)
	local now = DotaTime()
	local health = spirit:GetHealth()
	if spirit._shyLastHp ~= nil and health < spirit._shyLastHp then
		spirit._shyHitAt = now
	end
	spirit._shyLastHp = health
	local hpShare = Fu.GetHP(spirit)
	local back = PlayRules.SpiritBack({
		hp = hpShare,
		hitAgo = spirit._shyHitAt ~= nil and now - spirit._shyHitAt or nil,
		backing = spirit._shyBack == true,
	})
	if back and spirit._shyBack ~= true then
		spirit._shyBackDir, spirit._shyBackSpot = X.SpiritBackDir(spirit), nil
	end
	spirit._shyBack = back
	local heroTarget, creep, tower = nil, nil, nil
	if not back then
		heroTarget = X.SpiritHeroTarget()
		if heroTarget == nil then
			creep, tower = X.SpiritCreepOrTower()
		end
	end
	local act = PlayRules.SpiritAct({
		back = back,
		hero = heroTarget ~= nil,
		creep = creep ~= nil,
		tower = tower ~= nil,
		far = GetUnitToUnitDistance(spirit, bot) > PlayRules.SPIRIT_FOLLOW_RANGE,
	})
	local target = heroTarget or creep or tower
	if act == "back" then
		local dir = spirit._shyBackDir or X.SpiritBackDir(spirit)
		local botLoc = bot:GetLocation()
		local spot = Vector(botLoc.x + dir.x * 250, botLoc.y + dir.y * 250, botLoc.z)
		local last = spirit._shyBackSpot
		if last == nil or Fu.GetLocationToLocationDistance(last, spot) >= 100 then
			spirit._shyBackSpot = spot
			spirit:Action_MoveToLocation(spot)
		end
	elseif target ~= nil then
		if spirit:GetAttackTarget() ~= target then
			spirit:Action_AttackUnit(target, false)
		end
	elseif act == "follow" then
		spirit:Action_MoveToLocation(bot:GetLocation() + RandomVector(200))
	end
	X.LogSpirits(spirit, act, hpShare, target)
end
-- Invoker's hero target for the spirits: within 1600 of him, and not under an enemy tower near him unless it is nearly
-- dead (the old rule's tower guard).
function X.SpiritHeroTarget()
	local target = Fu.GetProperTarget(bot)
	if not Fu.IsValidHero(target) or target:GetTeam() == GetTeam() or GetUnitToUnitDistance(bot, target) > 1600 then
		return nil
	end
	local enemyTowers = bot:GetNearbyTowers(700, true)
	if enemyTowers ~= nil and #enemyTowers >= 1 and Fu.GetHP(target) >= 0.2 then
		return nil
	end
	return target
end
-- True when an enemy tower near Invoker covers loc and none of our lane creeps stand in its range (the tower would hit
-- the spirits). Tower range: GameValues.Tower[1].AttackRange (700, npc_units.txt; every tier alike).
function X.SpiritTowerUntanked(loc, enemyTowers, allyCreeps)
	local towerRange = GameValues.Tower[1].AttackRange
	for _, tower in ipairs(enemyTowers) do
		if Fu.IsValidBuilding(tower) and GetUnitToLocationDistance(tower, loc) <= towerRange + 50 then
			local tanked = false
			for _, creep in ipairs(allyCreeps) do
				if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= towerRange then
					tanked = true
					break
				end
			end
			if not tanked then
				return true
			end
		end
	end
	return false
end
-- The nearest enemy lane creep within PlayRules.SPIRIT_CREEP_RADIUS of Invoker (else the creep he hits himself, a
-- neutral in the jungle), and else an enemy tower there that our creeps tank. Returns creep, tower (one or both nil).
function X.SpiritCreepOrTower()
	local radius = PlayRules.SPIRIT_CREEP_RADIUS
	local enemyTowers = bot:GetNearbyTowers(1600, true) or {}
	local allyCreeps = bot:GetNearbyLaneCreeps(1600, false) or {}
	local best, bestDist = nil, nil
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(radius, true) or {}) do
		if Fu.IsValid(creep) and not creep:IsInvulnerable() then
			local dist = GetUnitToUnitDistance(bot, creep)
			if
				(bestDist == nil or dist < bestDist)
				and not X.SpiritTowerUntanked(creep:GetLocation(), enemyTowers, allyCreeps)
			then
				best, bestDist = creep, dist
			end
		end
	end
	if best == nil then
		local own = bot:GetAttackTarget()
		if
			Fu.IsValid(own)
			and own:IsCreep()
			and own:GetTeam() ~= GetTeam()
			and GetUnitToUnitDistance(bot, own) <= radius
			and not X.SpiritTowerUntanked(own:GetLocation(), enemyTowers, allyCreeps)
		then
			best = own
		end
	end
	if best ~= nil then
		return best, nil
	end
	local towerRange = GameValues.Tower[1].AttackRange
	for _, tower in ipairs(enemyTowers) do
		if Fu.IsValidBuilding(tower) and not tower:IsInvulnerable() and GetUnitToUnitDistance(bot, tower) <= radius then
			for _, creep in ipairs(allyCreeps) do
				if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= towerRange then
					return nil, tower
				end
			end
		end
	end
	return nil, nil
end
-- The way to step back, fixed when the step back starts (so the spot does not flip sides once the spirit passes
-- Invoker): from what the spirit was hitting (else the spirit itself) through Invoker; toward our fountain when that is
-- on top of him. Returns a unit vector { x, y }.
function X.SpiritBackDir(spirit)
	local botLoc = bot:GetLocation()
	local from = spirit:GetLocation()
	local attackTarget = spirit:GetAttackTarget()
	if attackTarget ~= nil and not attackTarget:IsNull() and attackTarget:IsAlive() then
		from = attackTarget:GetLocation()
	end
	local dx, dy = botLoc.x - from.x, botLoc.y - from.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 50 then
		local fountain = Fu.GetTeamFountain()
		dx, dy = fountain.x - botLoc.x, fountain.y - botLoc.y
		len = math.max(1, math.sqrt(dx * dx + dy * dy))
	end
	return { x = dx / len, y = dy / len }
end
-- [SHy-INVOKER] spirits line: when the act changes, at most once per 3 s per act. n: spirits that thought in the last
-- second.
local spiritLog = { act = nil, at = {}, seen = {} }
function X.LogSpirits(spirit, act, hpShare, target)
	local now = DotaTime()
	spiritLog.seen[spirit] = now
	if act == spiritLog.act or now - (spiritLog.at[act] or -100) < 3 then
		return
	end
	local n = 0
	for unit, at in pairs(spiritLog.seen) do
		if now - at <= 1 then
			n = n + 1
		else
			spiritLog.seen[unit] = nil
		end
	end
	spiritLog.act, spiritLog.at[act] = act, now
	local targetName = "-"
	if target ~= nil and not target:IsNull() then
		targetName = string.gsub((string.gsub(target:GetUnitName(), "npc_dota_hero_", "")), "npc_dota_", "")
	end
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker spirits act=%s n=%d hp=%.2f target=%s dist=%.0f",
			now,
			act,
			n,
			hpShare or -1,
			targetName,
			GetUnitToUnitDistance(spirit, bot)
		)
	)
end
local quasAbility = SafeAbility(bot:GetAbilityByName("invoker_quas"), "invoker_quas", "invoker")
local wexAbility = SafeAbility(bot:GetAbilityByName("invoker_wex"), "invoker_wex", "invoker")
local exortAbility = SafeAbility(bot:GetAbilityByName("invoker_exort"), "invoker_exort", "invoker")
local invokeAbility = SafeAbility(bot:GetAbilityByName("invoker_invoke"), "invoker_invoke", "invoker")
local coldSnapAbility = SafeAbility(bot:GetAbilityByName("invoker_cold_snap"), "invoker_cold_snap", "invoker")
local ghostWalkAbility = SafeAbility(bot:GetAbilityByName("invoker_ghost_walk"), "invoker_ghost_walk", "invoker")
local tornadoAbility = SafeAbility(bot:GetAbilityByName("invoker_tornado"), "invoker_tornado", "invoker")
local empAbility = SafeAbility(bot:GetAbilityByName("invoker_emp"), "invoker_emp", "invoker")
local alacrityAbility = SafeAbility(bot:GetAbilityByName("invoker_alacrity"), "invoker_alacrity", "invoker")
local chaosMeteorAbility = SafeAbility(bot:GetAbilityByName("invoker_chaos_meteor"), "invoker_chaos_meteor", "invoker")
local sunstrikeAbility = SafeAbility(bot:GetAbilityByName("invoker_sun_strike"), "invoker_sun_strike", "invoker")
local forgeSpiritAbility = SafeAbility(bot:GetAbilityByName("invoker_forge_spirit"), "invoker_forge_spirit", "invoker")
local iceWallAbility = SafeAbility(bot:GetAbilityByName("invoker_ice_wall"), "invoker_ice_wall", "invoker")
local deafeningBlastAbility =
	SafeAbility(bot:GetAbilityByName("invoker_deafening_blast"), "invoker_deafening_blast", "invoker")
local cataclysmName = "Cataclysm"
local modifierWindWaker = "modifier_wind_waker"
local modifierItemWindWaker = "modifier_item_wind_waker"
local modifierItemCyclone = "modifier_item_cyclone"
local modifierEulCyclone = "modifier_eul_cyclone"
local modifierColdSnap = "modifier_invoker_cold_snap"
local modifierColdSnapFreeze = "modifier_invoker_cold_snap_freeze"
local modifierGhostWalkSelf = "modifier_invoker_ghost_walk_self"
local modifierGhostWalkEnemy = "modifier_invoker_ghost_walk_enemy"
local modifierTornado = "modifier_invoker_tornado"
local modifierEmp = "modifier_invoker_emp"
local modifierEmpPullThinker = "modifier_invoker_emp_pull_thinker"
local modifierEmpPull = "modifier_invoker_emp_pull"
local modifierAlacrity = "modifier_invoker_alacrity"
local modifierChaosMeteorLand = "modifier_invoker_chaos_meteor_land"
local modifierChaosMeteorBurn = "modifier_invoker_chaos_meteor_burn"
local modifierIceWallThinker = "modifier_invoker_ice_wall_thinker"
local modifierIceWallSlowAura = "modifier_invoker_ice_wall_slow_aura"
local modifierDeafeningBlastDisarm = "modifier_invoker_deafening_blast_disarm"
local modifierAttackVisuals = "modifier_invoker_attack_visuals"
local airborneModifiers = {
	modifierTornado,
	"modifier_item_cyclone",
	"modifier_eul_cyclone",
	"modifier_wind_waker",
	"modifier_item_wind_waker",
	"modifier_brewmaster_storm_cyclone",
}
local coldSnapDesire, coldSnapTarget
local ghostWalkDesire
local tornadoDesire, tornadoLocation
local empDesire, empLocation
local alacrityDesire, alacrityTarget
local chaosMeteorDesire, chaosMeteorLocation
local sunstrikeDesire, sunstrikeLocation
local forgeSpiritDesire
local iceWallDesire
local deafeningBlastDesire, deafeningBlastLocation
local unusedSpellWeights = {
	ColdSnap = 20,
	GhostWalk = 35,
	Tornado = 30,
	EMP = 30,
	Alacrity = 17,
	ChaosMeteor = 55,
	Sunstrike = 25,
	ForgeSpirit = 30,
	IceWall = 25,
	DeafeningBlast = 40,
	Cataclysm = 100,
	Verified = {},
}
local lastCastTime = {
	ColdSnap = -100,
	GhostWalk = -100,
	Tornado = -100,
	EMP = -100,
	Alacrity = -100,
	ChaosMeteor = -100,
	Sunstrike = -100,
	ForgeSpirit = -100,
	IceWall = -100,
	DeafeningBlast = -100,
	Cataclysm = -100,
}
local spellKeyByAbilityName = {
	invoker_cold_snap = "ColdSnap",
	invoker_ghost_walk = "GhostWalk",
	invoker_tornado = "Tornado",
	invoker_emp = "EMP",
	invoker_alacrity = "Alacrity",
	invoker_chaos_meteor = "ChaosMeteor",
	invoker_sun_strike = "Sunstrike",
	invoker_forge_spirit = "ForgeSpirit",
	invoker_ice_wall = "IceWall",
	invoker_deafening_blast = "DeafeningBlast",
}
local comboRightClick = { "Right Click Combo", true }
local comboCycloneMeteorBlast = { "Eul/Cyclone, Meteor & Blast Combo", true }
local comboTornadoMeteorBlast = { "Tornado, Meteor & Blast Combo", true }
local comboDot = { "DoT Combo", true }
local comboTornadoEmp = { "Tornado & emp", true }
local comboCycloneColdSnap = { "Eul/Cyclone, Cold Snap Combo", true }
local comboColdSnap = { "Cold Snap Combo", true }
local comboFixedPosition = { "Fixed Position Combo", true }
local comboSlowed = { "Slowed Combo", true }
local optionInstanceHelper = { "Instance Helper", true }
local optionKillSteal = { "Kill Steal", true }
local optionLinkenBreaker = { "Linken Breaker", true }
local optionInterrupt = { "Interrupt", true }
local optionSpellProtection = { "Spell Protection", true }
local optionDefend = { "Defend", true }
local optionIceWallHelper = { "Ice Wall Helper", true }
local comboTornadoSunstrike = { "Tornado & Sunstrike/Cataclysm", true }
local empDelay
local tornadoLiftDuration
local botTarget
local laningManaReserve = 280
local lastMana = -1
local nearbyEnemies, nearbyAllies, isLaningPhase
local isEngaging
local isRetreating
local isAttacking
local hpRatio
local mpRatio
local isTeamFight
local isRunning
local isRetreatOrLeave
local lastEscapeOrbTime = -100
local escapeGhostWalkAt = -100
local escapeOrbPending = false
local lastEscapeLogTime = {}
function X.SkillsComplement()
	CheckAbilityUsage()
	if Fu.CanNotUseAbility(bot) then
		return
	end
	local context = AbilityContext.Build(bot)
	isEngaging = context.isEngaging
	isRetreating = context.isRetreating
	isAttacking = Fu.IsAttacking(bot)
	hpRatio = context.hp
	mpRatio = context.mp
	isTeamFight = context.isTeamFight
	nearbyEnemies = Fu.GetNearbyHeroes(bot, 1600, true)
	nearbyAllies = Fu.GetNearbyHeroes(bot, 1600, false)
	isLaningPhase = Fu.IsInLaningPhase(bot)
	isRunning, isRetreatOrLeave = X.IsRunning()
	X.LogEscapeEffect()
	if
		bot:HasModifier(modifierGhostWalkSelf)
		and not bot:HasModifier("modifier_item_dustofappearance")
		and isRunning
	then
		-- The orbs and Invoke carry DOTA_ABILITY_BEHAVIOR_IGNORE_INVISIBLE (npc_dota_hero_invoker.txt): Wex orbs do
		-- not break the Ghost Walk.
		X.ConsiderEscapeOrbs()
		return
	end
	-- A walk to a lone enemy hero under Ghost Walk (X.ConsiderHunt): no spell breaks it before he is close.
	local huntAct = X.ConsiderHunt()
	if huntAct == "cast" then
		X.CastInvokerSpell(ghostWalkAbility)
		return
	elseif huntAct == "hold" then
		return
	end
	botTarget = context.target
	tornadoLiftDuration = tornadoAbility:GetSpecialValueFloat("lift_duration")
	ConsiderFirstSpell()
	X.ConsiderClearActions()
	X.ConsiderPreInvoke()
	CataclysmDesire = X.ConsiderCataclysm()
	if CataclysmDesire > 0 then
		X.CastInvokerSpell(cataclysmName)
		return
	end
	sunstrikeDesire, sunstrikeLocation = X.ConsiderSunstrike()
	if sunstrikeDesire > 0 then
		X.CastInvokerSpell(sunstrikeAbility, sunstrikeLocation)
		return
	end
	ghostWalkDesire = X.ConsiderGhostWalk()
	if ghostWalkDesire > 0 then
		X.CastInvokerSpell(ghostWalkAbility)
		return
	end
	local comboWindow = 2
	if wexAbility:GetLevel() >= 4 then
		tornadoDesire, tornadoLocation = X.ConsiderTornado()
		if tornadoDesire > 0 then
			X.CastInvokerSpell(tornadoAbility, tornadoLocation)
			return
		end
		empDesire, empLocation = X.ConsiderEMP()
		if empDesire > 0 then
			X.CastInvokerSpell(empAbility, empLocation)
			return
		end
	end
	if exortAbility:GetLevel() >= 4 then
		chaosMeteorDesire, chaosMeteorLocation = X.ConsiderChaosMeteor()
		if chaosMeteorDesire > 0 then
			X.CastInvokerSpell(chaosMeteorAbility, chaosMeteorLocation)
			return
		end
		deafeningBlastDesire, deafeningBlastLocation = X.ConsiderDeafeningBlast()
		if deafeningBlastDesire > 0 then
			X.CastInvokerSpell(deafeningBlastAbility, deafeningBlastLocation)
			return
		end
	end
	if DotaTime() - lastCastTime["Tornado"] <= comboWindow then
		empDesire, empLocation = X.ConsiderEMP()
		if empDesire > 0 then
			X.CastInvokerSpell(empAbility, empLocation)
			return
		end
		chaosMeteorDesire, chaosMeteorLocation = X.ConsiderChaosMeteor()
		if chaosMeteorDesire > 0 then
			X.CastInvokerSpell(chaosMeteorAbility, chaosMeteorLocation)
			return
		end
	end
	if DotaTime() - lastCastTime["ChaosMeteor"] <= comboWindow then
		deafeningBlastDesire, deafeningBlastLocation = X.ConsiderDeafeningBlast()
		if deafeningBlastDesire > 0 then
			X.CastInvokerSpell(deafeningBlastAbility, deafeningBlastLocation)
			return
		end
		CataclysmDesire = X.ConsiderCataclysm()
		if CataclysmDesire > 0 then
			X.CastInvokerSpell(cataclysmName)
			return
		end
		coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
		if coldSnapDesire > 0 then
			X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
			return
		end
	end
	if DotaTime() - lastCastTime["ColdSnap"] <= comboWindow then
		alacrityDesire, alacrityTarget = X.ConsiderAlacrity()
		if alacrityDesire > 0 then
			X.CastInvokerSpell(alacrityAbility, alacrityTarget)
			return
		end
		chaosMeteorDesire, chaosMeteorLocation = X.ConsiderChaosMeteor()
		if chaosMeteorDesire > 0 then
			X.CastInvokerSpell(chaosMeteorAbility, chaosMeteorLocation)
			return
		end
		tornadoDesire, tornadoLocation = X.ConsiderTornado()
		if tornadoDesire > 0 then
			X.CastInvokerSpell(tornadoAbility, tornadoLocation)
			return
		end
	end
	if DotaTime() - lastCastTime["Alacrity"] <= comboWindow then
		coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
		if coldSnapDesire > 0 then
			X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
			return
		end
		forgeSpiritDesire = X.ConsiderForgeSpirit()
		if forgeSpiritDesire > 0 then
			X.CastInvokerSpell(forgeSpiritAbility)
			return
		end
	end
	if DotaTime() - lastCastTime["ForgeSpirit"] <= comboWindow then
		coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
		if coldSnapDesire > 0 then
			X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
			return
		end
		alacrityDesire, alacrityTarget = X.ConsiderAlacrity()
		if alacrityDesire > 0 then
			X.CastInvokerSpell(alacrityAbility, alacrityTarget)
			return
		end
	end
	if DotaTime() - lastCastTime["IceWall"] <= comboWindow then
		coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
		if coldSnapDesire > 0 then
			X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
			return
		end
		chaosMeteorDesire, chaosMeteorLocation = X.ConsiderChaosMeteor()
		if chaosMeteorDesire > 0 then
			X.CastInvokerSpell(chaosMeteorAbility, chaosMeteorLocation)
			return
		end
		empDesire, empLocation = X.ConsiderEMP()
		if empDesire > 0 then
			X.CastInvokerSpell(empAbility, empLocation)
			return
		end
	end
	if DotaTime() - lastCastTime["DeafeningBlast"] <= comboWindow then
		sunstrikeDesire, sunstrikeLocation = X.ConsiderSunstrike()
		if sunstrikeDesire > 0 then
			X.CastInvokerSpell(sunstrikeAbility, sunstrikeLocation)
			return
		end
		coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
		if coldSnapDesire > 0 then
			X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
			return
		end
	end
	forgeSpiritDesire = X.ConsiderForgeSpirit()
	if forgeSpiritDesire > 0 then
		X.CastInvokerSpell(forgeSpiritAbility)
		return
	end
	coldSnapDesire, coldSnapTarget = X.ConsiderColdSnap()
	if coldSnapDesire > 0 then
		X.CastInvokerSpell(coldSnapAbility, coldSnapTarget)
		return
	end
	alacrityDesire, alacrityTarget = X.ConsiderAlacrity()
	if alacrityDesire > 0 then
		X.CastInvokerSpell(alacrityAbility, alacrityTarget)
		return
	end
	tornadoDesire, tornadoLocation = X.ConsiderTornado()
	if tornadoDesire > 0 then
		X.CastInvokerSpell(tornadoAbility, tornadoLocation)
		return
	end
	empDesire, empLocation = X.ConsiderEMP()
	if empDesire > 0 then
		X.CastInvokerSpell(empAbility, empLocation)
		return
	end
	iceWallDesire = X.ConsiderIceWall()
	if iceWallDesire > 0 then
		X.CastInvokerSpell(iceWallAbility)
		return
	end
	if
		isLaningPhase
		and bot:GetLevel() >= 2
		and bot:GetLevel() <= 12
		and hpRatio > 0.75
		and #nearbyEnemies <= #nearbyAllies
		and not isRetreating
		and not isEngaging
		and not isTeamFight
	then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(300, true)
		local enemyTowers = bot:GetNearbyTowers(700, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps > 3 and enemyTowers ~= nil and #enemyTowers >= 1 then
			return
		end
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and hpRatio >= Fu.GetHP(enemyHero)
				and bot:GetAttackTarget() ~= enemyHero
				and (
					bot:HasModifier(modifierAlacrity)
					or enemyHero:HasModifier(modifierColdSnapFreeze)
					or enemyHero:HasModifier(modifierChaosMeteorBurn)
				)
			then
				bot:ActionQueue_AttackUnit(enemyHero, true)
				return
			end
		end
	end
end
function X.ConsiderInvoke()
	if not invokeAbility:IsFullyCastable() then
		return
	end
end
local lastPreInvokeTime = 0
function X.ConsiderPreInvoke()
	local escapeOwnsOrbs = X.ConsiderEscapeOrbs()
	local swapped = false
	if quasAbility:IsTrained() and wexAbility:IsTrained() and exortAbility:IsTrained() then
		local firstSpellSlot = bot:GetAbilityInSlot(3)
		local secondSpellSlot = bot:GetAbilityInSlot(4)
		if
			firstSpellSlot ~= nil
			and secondSpellSlot ~= nil
			and not firstSpellSlot:IsFullyCastable()
			and secondSpellSlot:IsFullyCastable()
			and invokeAbility:IsFullyCastable()
		then
			swapped = true
			if secondSpellSlot == coldSnapAbility then
				X.InvokeActualSpell(coldSnapAbility)
			elseif secondSpellSlot == tornadoAbility then
				X.InvokeActualSpell(tornadoAbility)
			elseif secondSpellSlot == ghostWalkAbility then
				X.InvokeActualSpell(ghostWalkAbility)
			elseif secondSpellSlot == iceWallAbility then
				X.InvokeActualSpell(iceWallAbility)
			elseif secondSpellSlot == empAbility then
				X.InvokeActualSpell(empAbility)
			elseif secondSpellSlot == alacrityAbility then
				X.InvokeActualSpell(alacrityAbility)
			elseif secondSpellSlot == sunstrikeAbility then
				X.InvokeActualSpell(sunstrikeAbility)
			elseif secondSpellSlot == forgeSpiritAbility then
				X.InvokeActualSpell(forgeSpiritAbility)
			elseif secondSpellSlot == chaosMeteorAbility then
				X.InvokeActualSpell(chaosMeteorAbility)
			elseif secondSpellSlot == deafeningBlastAbility then
				X.InvokeActualSpell(deafeningBlastAbility)
			end
		end
	end
	if DotaTime() - lastPreInvokeTime > 1 then
		-- Between fights slots 3 and 4 hold the pair his orbs make best (X.ConsiderStandby; it replaces the old idle
		-- Tornado + Cold Snap while engaging).
		if not escapeOwnsOrbs and not swapped then
			X.ConsiderStandby()
		end
		-- Running from an enemy hero: three Wex first (X.ConsiderEscapeOrbs, pushed so the retreat's move orders do
		-- not wipe them); the Quas / Exort choice below waits until the run ends.
		if escapeOwnsOrbs then
			-- the escape holds the orbs
		elseif hpRatio < 0.6 then
			if
				wexAbility:IsTrained()
				and isRetreating
				and (
					bot:HasModifier("modifier_invoker_quas_instance")
					or bot:HasModifier("modifier_invoker_exort_instance")
				)
			then
				X.QueueElements(wexAbility, wexAbility, wexAbility)
			elseif
				quasAbility:IsTrained()
				and (
					bot:HasModifier("modifier_invoker_wex_instance")
					or bot:HasModifier("modifier_invoker_exort_instance")
				)
			then
				X.QueueElements(quasAbility, quasAbility, quasAbility)
			end
		else
			if wexAbility:IsTrained() then
				if
					(not exortAbility:IsTrained() or wexAbility:GetLevel() >= exortAbility:GetLevel())
					and (
						bot:HasModifier("modifier_invoker_quas_instance")
						or bot:HasModifier("modifier_invoker_exort_instance")
					)
				then
					X.QueueElements(wexAbility, wexAbility, wexAbility)
				elseif
					bot:HasModifier("modifier_invoker_quas_instance")
					or bot:HasModifier("modifier_invoker_wex_instance")
				then
					X.QueueElements(exortAbility, exortAbility, exortAbility)
				end
			elseif
				exortAbility:IsTrained()
				and (
					bot:HasModifier("modifier_invoker_quas_instance")
					or bot:HasModifier("modifier_invoker_wex_instance")
				)
			then
				X.QueueElements(exortAbility, exortAbility, exortAbility)
			end
		end
		lastPreInvokeTime = DotaTime()
	end
end
-- The standby pair (maintainer, 2026-12-27: "since the `Invoke` now has longer cooldown on early game, we must prepare
-- the 2 skill slots to standby for combo (eg: forge spirit and cold snap)"). Invoke: cd 7 minus 0.3 per orb level
-- (npc_dota_hero_invoker.txt, 2026-12-11). With no enemy hero within PlayRules.STANDBY_CLEAR_RADIUS, not hit by a hero
-- (an escape Ghost Walk may need the Invoke), not casting and Invoke ready, he invokes the one missing spell of
-- PlayRules.StandbyPair. A spell cast or invoked in the last PlayRules.STANDBY_KEEP_SECS is not pushed off.
local standbyAbility = {
	ColdSnap = coldSnapAbility,
	ForgeSpirit = forgeSpiritAbility,
	Tornado = tornadoAbility,
	ChaosMeteor = chaosMeteorAbility,
}
local lastInvokeTime = {}
local standbyLog = { sig = nil, at = -100 }
function X.SlotKey(slot)
	local ability = bot:GetAbilityInSlot(slot)
	if ability == nil or ability:IsNull() then
		return nil
	end
	return spellKeyByAbilityName[ability:GetName()]
end
function X.ConsiderStandby()
	if
		not invokeAbility:IsFullyCastable()
		or isRunning
		or (nearbyEnemies ~= nil and #nearbyEnemies > 0)
		or bot:WasRecentlyDamagedByAnyHero(3)
		or X.IsBusyWithAbility()
	then
		return
	end
	local pair = PlayRules.StandbyPair(quasAbility:GetLevel(), wexAbility:GetLevel(), exortAbility:GetLevel())
	local slot3, slot4 = X.SlotKey(3), X.SlotKey(4)
	local now = DotaTime()
	local slot4Recent = slot4 ~= nil
		and (
			now - (lastCastTime[slot4] or -100) <= PlayRules.STANDBY_KEEP_SECS
			or now - (lastInvokeTime[slot4] or -100) <= PlayRules.STANDBY_KEEP_SECS
		)
	local nextKey, why = PlayRules.StandbyNext({
		pair = pair,
		slot3 = slot3,
		slot4 = slot4,
		slot4Key = slot4,
		slot4Recent = slot4Recent,
	})
	local ability = nextKey ~= nil and standbyAbility[nextKey] or nil
	if ability ~= nil and X.HaveElementsTrainedToInvokeAbility(ability) then
		X.InvokeActualSpell(ability)
	else
		nextKey = nil
	end
	local sig = table.concat(pair, "+") .. "|" .. tostring(slot3) .. "|" .. tostring(slot4) .. "|" .. why
	if sig ~= standbyLog.sig and now - standbyLog.at >= 1 then
		standbyLog.sig, standbyLog.at = sig, now
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker standby pair=%s slot3=%s slot4=%s invoked=%s why=%s q=%d w=%d e=%d invokeCd=%.1f",
				now,
				table.concat(pair, "+"),
				tostring(slot3),
				tostring(slot4),
				tostring(nextKey),
				why,
				quasAbility:GetLevel(),
				wexAbility:GetLevel(),
				exortAbility:GetLevel(),
				invokeAbility:GetCooldown() or -1
			)
		)
	end
end
function X.InvokeElements(element1, element2, element3)
	bot:ActionPush_UseAbility(element1)
	bot:ActionPush_UseAbility(element2)
	bot:ActionPush_UseAbility(element3)
end
function X.QueueElements(element1, element2, element3)
	bot:ActionQueue_UseAbility(element1)
	bot:ActionQueue_UseAbility(element2)
	bot:ActionQueue_UseAbility(element3)
end
function X.CanUseRefresherShard()
	local chaosMeteorManaCost = chaosMeteorAbility:GetManaCost()
	local sunstrikeManaCost = sunstrikeAbility:GetManaCost()
	-- The refresher's own mana (Orb 325, Shard 200 in 7.42) plus one more cast of the spell (#47).
	local refresher = Fu.GetRefresherItem(bot)
	local refresherCost = refresher ~= nil and refresher:GetManaCost() or 0
	if
		sunstrikeAbility:GetCooldownTimeRemaining() >= 10
		and (sunstrikeAbility:GetCooldownTimeRemaining() / sunstrikeAbility:GetCooldown() <= 0.7 or X.CanAbilityPossiblyBeCasted(
			cataclysmName
		))
		and X.IsAbilityAvailableOnSlots(sunstrikeAbility)
		and bot:GetMana() >= refresherCost + sunstrikeManaCost
	then
		local cataclysmDesire, _ = X.GoodTimeToUseCataclysmGlobally()
		if cataclysmDesire > 0 then
			return true
		end
	end
	if
		chaosMeteorAbility:GetCooldownTimeRemaining() >= 10
		and chaosMeteorAbility:GetCooldownTimeRemaining() / chaosMeteorAbility:GetCooldown() <= 0.7
		and X.IsAbilityAvailableOnSlots(chaosMeteorAbility)
		and #nearbyEnemies > 0
		and (isEngaging or Fu.IsInTeamFight(bot))
		and bot:GetMana() >= refresherCost + chaosMeteorManaCost
	then
		return true
	end
	return false
end
function X.ConsiderClearActions()
	if DotaTime() <= 10 then
		return
	end
	local queuedActionCount = bot:NumQueuedActions()
	if queuedActionCount > 0 then
		if queuedActionCount >= 6 then
			log("Clear Invokers queued actions")
			bot:Action_ClearActions(false)
			return
		end
		for i = 1, queuedActionCount do
			local actionType = bot:GetQueuedActionType(i)
			log("Enqueued actions i=%s, type=%s", i, actionType)
			if actionType == -1 then
				log("Invokers has queued invalid action (-1). Clear action queue.")
				bot:Action_ClearActions(false)
				return
			end
		end
	end
end
function X.CastInvokerSpell(ability, target)
	local abilityName
	if type(ability) == "string" and ability == "Cataclysm" then
		abilityName = ability
		ability = sunstrikeAbility
	else
		abilityName = ability:GetName()
	end
	log("%s - Invoker checking to cast %s", DotaTime(), abilityName)
	if X.IsAbilityReadyForInvoke(ability) then
		X.InvokeActualSpell(ability)
	end
	if X.IsAbilityReadyForCast(ability) then
		log("%s - Invoker has it on slot, going to cast %s", DotaTime(), abilityName)
		bot:Action_ClearActions(false)
		if abilityName == cataclysmName then
			bot:ActionQueue_UseAbilityOnEntity(ability, bot)
		elseif ability == forgeSpiritAbility or ability == iceWallAbility or ability == ghostWalkAbility then
			bot:ActionQueue_UseAbility(ability)
		-- Radial (no-target) Deafening Blast only with its talent, special_bonus_unique_invoker_2 (datafeed),
		-- not at any level 25: the default talent build takes the other level-25 talent, and a no-target
		-- order for the point-cast blast does nothing.
		elseif
			ability == deafeningBlastAbility
			and (function()
				local radialBlastTalent = bot:GetAbilityByName("special_bonus_unique_invoker_2")
				return radialBlastTalent ~= nil and radialBlastTalent:IsTrained()
			end)()
		then
			bot:ActionQueue_UseAbility(ability)
		elseif
			ability == deafeningBlastAbility
			or ability == sunstrikeAbility
			or ability == chaosMeteorAbility
			or ability == empAbility
			or ability == tornadoAbility
		then
			bot:ActionQueue_UseAbilityOnLocation(ability, target)
		elseif ability == alacrityAbility or ability == coldSnapAbility then
			bot:ActionQueue_UseAbilityOnEntity(ability, target)
		else
			log("%s - [ERROR] Tried to cast unsupported spell: %s", DotaTime(), abilityName)
			log("Stack Trace:", debug ~= nil and debug.traceback ~= nil and debug.traceback() or "-")
		end
		log("%s - Invoker tried to cast %s", DotaTime(), abilityName)
	else
	end
end
function X.ConsiderColdSnap()
	if not X.CanAbilityPossiblyBeCasted(coldSnapAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local rangeBuffer = 60
	local castRange = Fu.GetProperCastRange(false, bot, coldSnapAbility:GetCastRange())
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange - rangeBuffer)
			and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(coldSnapAbility:GetManaCost()) > 0.5 or Fu.GetHP(
				enemyHero
			) < 0.5)
			and (enemyHero:IsChanneling() or enemyHero:HasModifier("modifier_item_urn_damage") or enemyHero:HasModifier(
				"modifier_item_spirit_vessel_damage"
			) or enemyHero:HasModifier("modifier_invoker_chaos_meteor_burn") or Fu.IsChasingTarget(bot, enemyHero))
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			return BOT_ACTION_DESIRE_HIGH, enemyHero
		end
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange - rangeBuffer)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and (
				not isLaningPhase
				or isLaningPhase and Fu.GetManaAfter(coldSnapAbility:GetManaCost()) > 0.5 and isAttacking
				or isLaningPhase and mpRatio > 0.5 and Fu.IsAttacking(botTarget)
				or Fu.GetHP(botTarget) < 0.5
			)
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	if Fu.IsLaning(bot) then
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies >= 1 then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, nil
		end
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, bot:GetAttackRange() - rangeBuffer)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and bot:GetMana() - coldSnapAbility:GetManaCost() >= laningManaReserve
			and (
				Fu.GetManaAfter(coldSnapAbility:GetManaCost()) > 0.4 and isAttacking
				or mpRatio > 0.5 and Fu.IsAttacking(enemyHero)
			)
		then
			return BOT_ACTION_DESIRE_HIGH, enemyHero, "对线消耗:" .. Fu.Chat.GetNormName(enemyHero)
		end
	end
	if isRetreating then
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies >= 1 then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, nil
		end
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsChasingTarget(enemyHero, bot)
			and GetUnitToUnitDistance(enemyHero, bot) > enemyHero:GetAttackRange() - 200
			and Fu.IsInRange(bot, enemyHero, castRange - rangeBuffer)
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			if bot:WasRecentlyDamagedByAnyHero(2) then
				return BOT_ACTION_DESIRE_HIGH, enemyHero
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- Returns running (the Wex orbs and the Ghost Walk hold: the retreat mode at any desire, Fu.IsRetreating, or a fresh
-- duel leave) and retreatOrLeave (the escape Ghost Walk: Fu.IsRetreating, desire over moderate, or a fresh duel leave;
-- a brief low retreat flip in a fight does not spend its 40 s cooldown). bot._duelHeld is the duel read's held leave
-- (duel_rules.lua, #325) when the build has it; read nil-safe like defend_forecast.lua does.
function X.IsRunning()
	local held = bot._duelHeld
	local leaving = type(held) == "table" and held.verdict == "leave" and DotaTime() - (held.at or -999) <= 3
	local retreatOrLeave = isRetreating or leaving
	return retreatOrLeave or bot:GetActiveMode() == BOT_MODE_RETREAT, retreatOrLeave
end
-- The effect of an escape order: act=ghost-walk-on when the Ghost Walk modifier appears within 3 s of an escape
-- desire; act=wex-on when all three orbs are Wex within 3 s of a push, act=wex-lost when not (a later order, such as
-- a cast's Action_ClearActions, can wipe what was pushed).
function X.LogEscapeEffect()
	local now = DotaTime()
	if now - escapeGhostWalkAt <= 3 and bot:HasModifier(modifierGhostWalkSelf) then
		escapeGhostWalkAt = -100
		X.LogEscape("ghost-walk-on", "modifier", X.GetEscapeChaser(false))
	end
	if escapeOrbPending then
		if
			bot:HasModifier("modifier_invoker_wex_instance")
			and not bot:HasModifier("modifier_invoker_quas_instance")
			and not bot:HasModifier("modifier_invoker_exort_instance")
		then
			escapeOrbPending = false
			X.LogEscape("wex-on", "all-wex", X.GetEscapeChaser(false))
		elseif now - lastEscapeOrbTime > 3 then
			escapeOrbPending = false
			X.LogEscape("wex-lost", "not-all-wex", X.GetEscapeChaser(false))
		end
	end
end
-- The nearest enemy hero within EscapeRules.HIT_RADIUS; with hitOnly, only one that hit Invoker in the last
-- EscapeRules.HIT_SECS. Returns the hero and its distance (nil, nil: none).
function X.GetEscapeChaser(hitOnly)
	local best, bestDist = nil, nil
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if
				dist <= EscapeRules.HIT_RADIUS
				and (bestDist == nil or dist < bestDist)
				and (not hitOnly or bot:WasRecentlyDamagedByHero(enemyHero, EscapeRules.HIT_SECS))
			then
				best, bestDist = enemyHero, dist
			end
		end
	end
	return best, bestDist
end
-- An ability order is running or waiting: an Invoke in progress needs its orbs, so no Wex is pushed in front of it.
function X.IsBusyWithAbility()
	if bot:IsCastingAbility() or bot:IsUsingAbility() or bot:IsChanneling() then
		return true
	end
	if bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY then
		return true
	end
	for i = 1, bot:NumQueuedActions() do
		if bot:GetQueuedActionType(i) == BOT_ACTION_TYPE_USE_ABILITY then
			return true
		end
	end
	return false
end
-- [SHy-INVOKER] escape line, at most once per 3 s per act.
function X.LogEscape(act, why, chaser, dist)
	local now = DotaTime()
	if now - (lastEscapeLogTime[act] or -100) < 3 then
		return
	end
	lastEscapeLogTime[act] = now
	local chaserName = "-"
	if chaser ~= nil then
		chaserName = string.gsub(chaser:GetUnitName(), "npc_dota_hero_", "")
	end
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker escape act=%s why=%s hp=%.2f enemies=%d allies=%d chaser=%s dist=%.0f wex=%d quas=%d selfSlow=%s enemySlow=%s mode=%s desire=%.2f",
			now,
			act,
			tostring(why),
			hpRatio or -1,
			nearbyEnemies ~= nil and #nearbyEnemies or -1,
			nearbyAllies ~= nil and #nearbyAllies or -1,
			chaserName,
			dist or -1,
			wexAbility:GetLevel(),
			quasAbility:GetLevel(),
			tostring(ghostWalkAbility:GetSpecialValueFloat("self_slow")),
			tostring(ghostWalkAbility:GetSpecialValueFloat("enemy_slow")),
			tostring(bot:GetActiveMode()),
			bot:GetActiveModeDesire() or -1
		)
	)
end
-- Three Wex orbs while running from an enemy hero (Wex move_speed_per_instance 0.6-5.4% per orb by Wex level, datafeed
-- hero 74). Each orb cast is instant with no cooldown; pushed (not queued) so the retreat's move orders keep them.
-- Returns true while the escape owns the orbs (ConsiderPreInvoke's Quas / Exort choice waits).
function X.ConsiderEscapeOrbs()
	local chaser, dist = X.GetEscapeChaser(false)
	local own, go, why = EscapeRules.EscapeWexOrbs({
		running = isRunning,
		threat = chaser ~= nil or bot:WasRecentlyDamagedByAnyHero(3),
		wexTrained = wexAbility:IsTrained(),
		busy = X.IsBusyWithAbility(),
		nonWex = bot:HasModifier("modifier_invoker_quas_instance")
			or bot:HasModifier("modifier_invoker_exort_instance"),
	})
	if go and DotaTime() - lastEscapeOrbTime >= EscapeRules.ORB_EVERY then
		lastEscapeOrbTime = DotaTime()
		bot:ActionPush_UseAbility(wexAbility)
		bot:ActionPush_UseAbility(wexAbility)
		bot:ActionPush_UseAbility(wexAbility)
		escapeOrbPending = true
		X.LogEscape("wex-orbs", why, chaser, dist)
	end
	return own
end
function X.ConsiderGhostWalk()
	-- Escape (live game on test/next 1207f6c, 50:30): running, or hurt and outnumbered, and an enemy hero within 1200
	-- hit him in the last 2 s. An attack swing no longer stops it (EscapeRules.EscapeGhostWalk).
	if (isRetreatOrLeave or hpRatio <= EscapeRules.HURT_HP) and not bot:HasModifier(modifierGhostWalkSelf) then
		local chaser, chaserDist = X.GetEscapeChaser(true)
		if chaser ~= nil then
			local go, why = EscapeRules.EscapeGhostWalk({
				running = isRetreatOrLeave,
				hp = hpRatio,
				outnumbered = #nearbyEnemies >= #nearbyAllies,
				hitDist = chaserDist,
				laning = isLaningPhase,
				selfSlow = ghostWalkAbility:GetSpecialValueFloat("self_slow"),
				enemySlow = ghostWalkAbility:GetSpecialValueFloat("enemy_slow"),
			})
			if go then
				if not X.CanAbilityPossiblyBeCasted(ghostWalkAbility) then
					X.LogEscape(
						"ghost-walk-skip",
						not X.HaveElementsTrainedToInvokeAbility(ghostWalkAbility) and "untrained"
							or not ghostWalkAbility:IsCooldownReady() and "cd"
							or "mana",
						chaser,
						chaserDist
					)
				elseif not X.IsAbilityAvailableOnSlots(ghostWalkAbility) and not invokeAbility:IsFullyCastable() then
					X.LogEscape("ghost-walk-skip", "invoke-cd", chaser, chaserDist)
				else
					X.LogEscape("ghost-walk", why, chaser, chaserDist)
					escapeGhostWalkAt = DotaTime()
					return BOT_ACTION_DESIRE_HIGH
				end
			elseif why == "self-slow" then
				X.LogEscape("ghost-walk-skip", why, chaser, chaserDist)
			end
		end
	end
	if not X.CanAbilityPossiblyBeCasted(ghostWalkAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if isRetreating or hpRatio <= 0.4 and #nearbyEnemies >= #nearbyAllies then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and (Fu.IsChasingTarget(enemyHero, bot) or GetUnitToUnitDistance(enemyHero, bot) < enemyHero:GetAttackRange() + 100)
				and (isLaningPhase and bot:WasRecentlyDamagedByAnyHero(2) and hpRatio < 0.7 or not isLaningPhase)
				and not isAttacking
			then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if Fu.IsStunProjectileIncoming(bot, 1200) then
		return BOT_ACTION_DESIRE_HIGH
	end
	if
		#nearbyEnemies >= 2
		and #nearbyEnemies > #nearbyAllies
		and Fu.IsValidHero(nearbyEnemies[1])
		and nearbyEnemies[1]:GetLevel() >= bot:GetLevel() - 2
	then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
-- Solo hunt under Ghost Walk (#350's item: "invoker to hunt solo hero like clinks. he can roam over map using full ghost
-- walk"; maintainer, 2026-12-27). The walk is the team roam mode's (a pick-off or a hero hunt: bot._roamHeroTarget,
-- set by mode_team_roam_generic.lua in the builds that have it, read nil-safe); this only casts Ghost Walk for it and
-- keeps every spell off until he is within PlayRules.HUNT_OPEN_DIST (PlayRules.HuntStart / HuntKeep). The mode's own
-- attack order can still break it at attack range. Game file (npc_dota_hero_invoker.txt, 2026-12-11): Ghost Walk mana
-- 175, duration 50, self_slow by Wex level.
local hunt = { pid = nil, startAt = -100, castAt = nil, name = "-", skipAt = -100, lostAt = nil }
function X.HuntTarget(pid)
	local mode = bot:GetActiveMode()
	if mode == BOT_MODE_ATTACK and pid ~= nil then
		-- The walk turned into the attack mode on the same hero.
		local attackTarget = bot:GetTarget()
		if Fu.IsValidHero(attackTarget) and attackTarget:GetPlayerID() == pid then
			return attackTarget
		end
		return nil
	end
	if mode ~= BOT_MODE_TEAM_ROAM then
		return nil
	end
	-- Not an and/or: in team roam a nil target stays nil (the engine target can be a stale hero). A pick-off (#350)
	-- sets no _roamHeroTarget: its hero is the bot's target with the run's player ID (bot._pickOffRun).
	local target = bot._roamHeroTarget
	local run = bot._pickOffRun
	if target == nil and type(run) == "table" and run.pid ~= nil then
		local roamTarget = bot:GetTarget()
		if Fu.IsValidHero(roamTarget) and roamTarget:GetPlayerID() == run.pid then
			target = roamTarget
		end
	end
	if Fu.IsValidHero(target) and target:GetTeam() ~= GetTeam() and not Fu.IsSuspiciousIllusion(target) then
		return target
	end
	return nil
end
-- Other visible enemy heroes near the target, and an enemy tower covering him.
function X.HuntPlace(target)
	local targetLoc = target:GetLocation()
	local others = math.max(0, #Fu.GetEnemiesNearLoc(targetLoc, PlayRules.HUNT_ALLY_RADIUS) - 1)
	return others, Fu.IsLocHaveTower(GameValues.Tower[1].AttackRange, true, targetLoc)
end
-- Returns "cast" (order Ghost Walk now), "hold" (walking under it: no spell) or nil (the usual spells).
function X.ConsiderHunt()
	local now = DotaTime()
	local target = X.HuntTarget(hunt.pid)
	local invisible = bot:HasModifier(modifierGhostWalkSelf) and not bot:HasModifier("modifier_item_dustofappearance")
	if hunt.pid ~= nil then
		if target == nil or target:GetPlayerID() ~= hunt.pid then
			-- A frame of another mode or the target out of sight: hold for 1.5 s before it counts as lost.
			hunt.lostAt = hunt.lostAt or now
			if now - hunt.lostAt > 1.5 or not invisible then
				X.EndHunt("drop", "lost", nil, -1)
				return nil
			end
			return invisible and hunt.castAt ~= nil and "hold" or nil
		end
		hunt.lostAt = nil
		local dist = GetUnitToUnitDistance(bot, target)
		if hunt.castAt == nil then
			if invisible then
				hunt.castAt = now
			elseif now - hunt.startAt > 3 then
				X.EndHunt("drop", "no-cast", target, dist)
				return nil
			else
				return "cast"
			end
		end
		local others, atTower = X.HuntPlace(target)
		local act, why = PlayRules.HuntKeep({
			dist = dist,
			targetAllies = others,
			targetAtTower = atTower,
			timeLeft = ghostWalkAbility:GetSpecialValueFloat("duration") - (now - hunt.castAt),
			speed = bot:GetCurrentMovementSpeed(),
			invisible = invisible,
		})
		if act == "hold" then
			return "hold"
		end
		X.EndHunt(act, why, target, dist)
		return nil
	end
	if target == nil or invisible then
		return nil
	end
	local dist = GetUnitToUnitDistance(bot, target)
	local selfSlow = ghostWalkAbility:GetSpecialValueFloat("self_slow")
	if now < PlayRules.HUNT_FROM or dist <= PlayRules.HUNT_MIN_DIST then
		-- The cheap gates first (no enemy list, no tower scan); no line for these.
		return nil
	end
	local pair = PlayRules.StandbyPair(quasAbility:GetLevel(), wexAbility:GetLevel(), exortAbility:GetLevel())
	local second = forgeSpiritAbility
	for _, key in ipairs(pair) do
		if key ~= "ColdSnap" and standbyAbility[key] ~= nil then
			second = standbyAbility[key]
			break
		end
	end
	local manaNeed = ghostWalkAbility:GetManaCost() + coldSnapAbility:GetManaCost() + second:GetManaCost()
	local others, atTower = X.HuntPlace(target)
	local vision = target:GetCurrentVisionRange()
	local go, why = PlayRules.HuntStart({
		now = now,
		targetAllies = others,
		targetAtTower = atTower,
		selfSlow = selfSlow,
		mana = bot:GetMana(),
		manaNeed = manaNeed,
		dist = dist,
		targetVision = vision,
		speed = bot:GetCurrentMovementSpeed() * (1 + (selfSlow or 0) / 100),
		duration = ghostWalkAbility:GetSpecialValueFloat("duration"),
		gwReady = X.CanAbilityPossiblyBeCasted(ghostWalkAbility)
			and (X.IsAbilityAvailableOnSlots(ghostWalkAbility) or invokeAbility:IsFullyCastable()),
	})
	if go then
		hunt.pid, hunt.startAt, hunt.castAt = target:GetPlayerID(), now, nil
		hunt.name = string.gsub(target:GetUnitName(), "npc_dota_hero_", "")
		X.LogHunt("start", why, hunt.name, dist, string.format("need=%.0f vision=%.0f", manaNeed, vision or -1))
		return "cast"
	end
	if why ~= "early" and now - hunt.skipAt >= 10 then
		hunt.skipAt = now
		X.LogHunt(
			"skip",
			why,
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			dist,
			string.format("need=%.0f vision=%.0f others=%d tower=%s", manaNeed, vision or -1, others, tostring(atTower))
		)
	end
	return nil
end
function X.EndHunt(act, why, target, dist)
	X.LogHunt(
		act,
		why,
		hunt.name,
		dist,
		string.format("lasted=%.1f walked=%s", DotaTime() - hunt.startAt, tostring(hunt.castAt ~= nil))
	)
	hunt.pid, hunt.castAt, hunt.lostAt = nil, nil, nil
end
-- [SHy-INVOKER] hunt line: start, open and drop once per hunt, skip at most every 10 s.
function X.LogHunt(act, why, targetName, dist, extra)
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker hunt act=%s target=%s dist=%.0f wex=%d mana=%.0f selfSlow=%s why=%s %s",
			DotaTime(),
			act,
			tostring(targetName),
			dist or -1,
			wexAbility:GetLevel(),
			bot:GetMana(),
			tostring(ghostWalkAbility:GetSpecialValueFloat("self_slow")),
			tostring(why),
			extra or ""
		)
	)
end
function X.ConsiderTornado()
	local comboWindow = 4
	if
		not X.CanAbilityPossiblyBeCasted(tornadoAbility)
		or (
			DotaTime() - lastCastTime["ChaosMeteor"] <= comboWindow
			or DotaTime() - lastCastTime["DeafeningBlast"] <= comboWindow
			or DotaTime() - lastCastTime["Sunstrike"] <= comboWindow
			or DotaTime() - lastCastTime["Cataclysm"] <= comboWindow
		)
	then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, tornadoAbility:GetCastRange())
	local castPoint = tornadoAbility:GetCastPoint()
	local radius = tornadoAbility:GetSpecialValueInt("area_of_effect")
	local travelSpeed = tornadoAbility:GetSpecialValueInt("travel_speed")
	if isTeamFight then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		local alliesInRadius = Fu.GetAlliesNearLoc(aoeLocation.targetloc, radius)
		local enemyCenter = Fu.GetCenterOfUnits(enemiesInRadius)
		local distanceToCenter = GetUnitToLocationDistance(bot, enemyCenter)
		if
			#enemiesInRadius >= 2
			and #alliesInRadius < #enemiesInRadius
			and not Fu.IsLocationInChrono(enemyCenter)
			and not Fu.IsLocationInBlackHole(enemyCenter)
			and distanceToCenter <= castRange
			and distanceToCenter > bot:GetAttackRange()
		then
			return BOT_ACTION_DESIRE_HIGH, enemyCenter
		end
	end
	if
		botTarget ~= nil
		and botTarget:IsChanneling()
		and Fu.IsValidHero(botTarget)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Fu.IsInRange(bot, botTarget, castRange)
	then
		return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(tornadoAbility:GetManaCost()) > 0.5 or Fu.GetHP(
				botTarget
			) < 0.5)
			and not Fu.IsInRange(bot, botTarget, bot:GetAttackRange())
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not Fu.IsDisabled(botTarget)
			and not botTarget:HasModifier("modifier_brewmaster_storm_cyclone")
			and not botTarget:HasModifier("modifier_enigma_black_hole_pull")
			and not botTarget:HasModifier("modifier_eul_cyclone")
			and not botTarget:HasModifier("modifier_faceless_void_chronosphere_freeze")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_invoker_chaos_meteor_burn")
			and not botTarget:HasModifier("modifier_invoker_deafening_blast_disarm")
		then
			if Fu.IsRunning(botTarget) then
				local delay = GetUnitToUnitDistance(bot, botTarget) / travelSpeed + castPoint
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(botTarget, delay)
			else
				return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
			end
		end
	end
	if Fu.IsLaning(bot) and bot:GetMana() - tornadoAbility:GetManaCost() >= laningManaReserve then
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies <= 2 and nearbyEnemies[1] ~= nil then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, nil
		end
		if enemyHero ~= nil and mpRatio > 0.7 then
			local delay = GetUnitToUnitDistance(bot, enemyHero) / travelSpeed + castPoint
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, delay), "对线消耗"
		end
	end
	if isRetreating then
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies >= 1 and nearbyEnemies[1] ~= nil then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, 0
		end
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsChasingTarget(enemyHero, bot)
			and Fu.IsInRange(bot, enemyHero, castRange - 200)
			and (not isLaningPhase or isLaningPhase and hpRatio < 0.7)
		then
			if bot:WasRecentlyDamagedByAnyHero(3) then
				local enemiesNearTarget = Fu.GetEnemiesNearLoc(enemyHero:GetLocation(), radius)
				if enemiesNearTarget ~= nil and #enemiesNearTarget >= 1 then
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCenterOfUnits(enemiesNearTarget)
				else
					local delay = GetUnitToUnitDistance(bot, enemyHero) / travelSpeed + castPoint
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, delay)
				end
			end
		end
	end
	if Fu.IsDefending(bot) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		if
			enemiesInRadius ~= nil
			and #enemiesInRadius >= 1
			and not Fu.IsLocationInChrono(aoeLocation.targetloc)
			and not Fu.IsLocationInBlackHole(aoeLocation.targetloc)
		then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderEMP()
	if not X.CanAbilityPossiblyBeCasted(empAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	empDelay = empAbility:GetSpecialValueFloat("delay")
	local castRange = empAbility:GetCastRange()
	local castPoint = empAbility:GetCastPoint()
	local radius = empAbility:GetSpecialValueInt("area_of_effect")
	local delay = empDelay + castPoint
	if Fu.IsInTeamFight(bot, 1300) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, delay, 0)
		if aoeLocation.count >= 2 and GetUnitToLocationDistance(bot, aoeLocation.targetloc) <= castRange then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(empAbility:GetManaCost()) > 0.5 or Fu.GetHP(
				botTarget
			) < 0.5)
			and Fu.IsInRange(bot, botTarget, castRange)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_brewmaster_storm_cyclone")
			and not botTarget:HasModifier("modifier_eul_cyclone")
		then
			local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, delay, 0)
			if aoeLocation.count >= 1 and GetUnitToLocationDistance(bot, aoeLocation.targetloc) <= castRange then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
		end
	end
	if
		Fu.IsValidHero(botTarget)
		and Fu.CanCastOnNonMagicImmune(botTarget)
		and Fu.IsInRange(bot, botTarget, castRange)
		and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(empAbility:GetManaCost()) > 0.5 or Fu.GetHP(
			botTarget
		) < 0.5)
		and botTarget:HasModifier(modifierTornado)
	then
		return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(botTarget, delay)
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderAlacrity()
	if not X.CanAbilityPossiblyBeCasted(alacrityAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = Fu.GetProperCastRange(false, bot, alacrityAbility:GetCastRange())
	local bestAlly = bot
	local bestAttackDamage = 0
	local alliesInRange = Fu.GetNearbyHeroes(bot, castRange, false)
	for _, allyHero in pairs(alliesInRange) do
		if
			Fu.IsValidHero(allyHero)
			and Fu.IsAttacking(allyHero)
			and not allyHero:IsIllusion()
			and not Fu.IsDisabled(allyHero)
			and not Fu.IsWithoutTarget(allyHero)
			and not allyHero:HasModifier("modifier_invoker_alacrity")
			and allyHero:GetAttackDamage() > bestAttackDamage
		then
			bestAlly = allyHero
			bestAttackDamage = allyHero:GetAttackDamage()
		end
	end
	if isEngaging then
		if
			Fu.IsValidTarget(botTarget)
			and isAttacking
			and Fu.CanBeAttacked(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(alacrityAbility:GetManaCost()) > 0.5 or Fu.GetHP(
				botTarget
			) < 0.5)
			and not botTarget:HasModifier("modifier_abaddon_borrowed_time")
			and not botTarget:HasModifier("modifier_brewmaster_storm_cyclone")
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
		then
			if
				Fu.IsInRange(bestAlly, botTarget, castRange)
				and (
					nearbyEnemies ~= nil
						and #nearbyEnemies >= 2
						and not X.CanAbilityPossiblyBeCasted(chaosMeteorAbility)
					or nearbyEnemies ~= nil and #nearbyEnemies == 1
				)
			then
				return BOT_ACTION_DESIRE_HIGH, bestAlly
			end
		end
	end
	if Fu.IsPushing(bot) then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(700, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 2 then
			return BOT_ACTION_DESIRE_HIGH, bot
		end
		local enemyTowers = bot:GetNearbyTowers(700, true)
		if enemyTowers ~= nil and #enemyTowers >= 1 and bestAlly ~= nil then
			local allyAttackTarget = bestAlly:GetAttackTarget()
			if
				Fu.IsValidBuilding(allyAttackTarget)
				and Fu.IsAttacking(bestAlly)
				and not bestAlly:HasModifier("modifier_invoker_alacrity")
			then
				return BOT_ACTION_DESIRE_HIGH, bestAlly
			end
		end
	end
	if Fu.IsLaning(bot) and bot:GetMana() - alacrityAbility:GetManaCost() >= laningManaReserve then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(700, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 2 and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, bot
		end
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies <= 2 and nearbyEnemies[1] ~= nil then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, nil
		end
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and isAttacking
			and botTarget == enemyHero
		then
			return BOT_ACTION_DESIRE_HIGH, bot, "对线消耗:" .. Fu.Chat.GetNormName(enemyHero)
		end
	end
	if Fu.IsFarming(bot) then
		if isAttacking then
			return BOT_ACTION_DESIRE_HIGH, bot
		end
	end
	if Fu.IsDoingRoshan(bot) and bestAlly ~= nil then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bestAlly, botTarget, 1000) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, bestAlly
		end
	end
	if Fu.IsDoingTormentor(bot) and bestAlly ~= nil then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bestAlly, botTarget, 1000) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, bestAlly
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
function X.ConsiderCmToTarget(target, delay, travelDistance, radius)
	if
		(
			Fu.IsValidHero(target)
			or Fu.IsValidTarget(target)
				and (Fu.Utils.IsUnitWithName(target, "roshan") or Fu.Utils.IsUnitWithName(target, "boss"))
		)
		and Fu.CanCastOnNonMagicImmune(target)
		and not Fu.IsSuspiciousIllusion(target)
		and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(chaosMeteorAbility:GetManaCost()) > 0.5 or Fu.GetHP(
			target
		) < 0.5)
		and not target:HasModifier("modifier_abaddon_borrowed_time")
		-- Steady movement is an alternative to the HP window only. It used to be OR'ed with the
		-- whole condition, so any enemy walking straight got a Meteor, magic immune, an
		-- illusion or with laning mana under half included.
		and (Fu.GetHP(target) <= 0.9 and Fu.GetHP(target) > 0.15 or target:GetMovementDirectionStability() >= 0.75)
	then
		if target:HasModifier(modifierTornado) then
			if DotaTime() >= lastCastTime["Tornado"] + tornadoLiftDuration - delay then
				return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(target:GetLocation(), target)
			end
		elseif X.CheckTempModifiers(airborneModifiers, target, delay) > 0 then
			return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(target:GetLocation(), target)
		end
		if
			target:IsStunned()
			or target:IsRooted()
			or target:IsHexed()
			or target:IsChanneling()
			or X.IsUnderLongDurationStun(target)
		then
			if Fu.IsRunning(target) then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(target, delay)
			end
		end
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), travelDistance, radius, delay, 0)
		if aoeLocation.count >= 2 then
			return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(aoeLocation.targetloc, target)
		end
		return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(Fu.GetCorrectLoc(target, delay), target)
	end
	return 0, nil
end
function X.ConsiderChaosMeteor()
	if not X.CanAbilityPossiblyBeCasted(chaosMeteorAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, chaosMeteorAbility:GetCastRange())
	local landTime = chaosMeteorAbility:GetSpecialValueFloat("land_time")
	local radius = chaosMeteorAbility:GetSpecialValueInt("area_of_effect")
	local travelDistance = chaosMeteorAbility:GetSpecialValueInt("travel_distance")
	local delay = landTime
	if DotaTime() - lastCastTime["Tornado"] <= tornadoLiftDuration - landTime then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if isTeamFight then
		local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, radius, 2)
		if
			aoeLocation ~= nil
			and GetUnitToLocationDistance(bot, aoeLocation) <= castRange
			and Fu.GetEnemiesAroundLoc(aoeLocation, radius) >= 2
		then
			return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(aoeLocation, nil)
		end
	end
	if not isRetreating then
		for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
			if Fu.IsInRange(bot, enemyHero, castRange) then
				local desire, target = X.ConsiderCmToTarget(enemyHero, delay, travelDistance, radius)
				if desire > 0 then
					return desire, target
				end
			end
		end
	end
	if isEngaging and Fu.IsValidTarget(botTarget) and isAttacking and Fu.IsInRange(bot, botTarget, castRange) then
		local desire, target = X.ConsiderCmToTarget(botTarget, delay, travelDistance, radius)
		if desire > 0 then
			return desire, target
		end
	end
	if Fu.IsLaning(bot) then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(1400, true)
		if nearbyLaneCreeps ~= nil and #nearbyLaneCreeps >= 5 then
			local creepAoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, 0, 500)
			if creepAoeLocation.count >= 3 then
				return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(creepAoeLocation.targetloc, nil)
			end
		end
		local enemyHero
		if nearbyEnemies ~= nil and #nearbyEnemies <= 2 and nearbyEnemies[1] ~= nil then
			enemyHero = nearbyEnemies[1]
		else
			return BOT_ACTION_DESIRE_NONE, nil
		end
		if
			Fu.IsValidHero(enemyHero)
			and isAttacking
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.IsInRange(bot, enemyHero, castRange)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.GetHP(enemyHero) <= 0.8
		then
			if Fu.IsRunning(enemyHero) then
				return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(Fu.GetCorrectLoc(enemyHero, delay), enemyHero)
			else
				return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(enemyHero:GetLocation(), enemyHero)
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, castRange) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(botTarget:GetLocation(), botTarget)
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, 700) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, X.AdjustCMLocation(botTarget:GetLocation(), botTarget)
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.AdjustCMLocation(location, target)
	if target == nil or Fu.IsChasingTarget(bot, target) then
		return location
	end
	local offsetDistance = 250
	local distanceToTarget = GetUnitToUnitDistance(bot, target)
	if
		target:IsFacingLocation(bot:GetLocation(), 20)
		and Fu.IsRunning(target)
		and distanceToTarget < offsetDistance
	then
		return Utils.GetOffsetLocationTowardsTargetLocation(
			target:GetLocation(),
			bot:GetLocation(),
			distanceToTarget + 120
		)
	end
	if distanceToTarget < offsetDistance + 50 then
		return location
	end
	return Utils.GetOffsetLocationTowardsTargetLocation(location, bot:GetLocation(), offsetDistance)
end
function X.CheckTempModifiers(modifierList, target, delay)
	local modifierCount = 0
	if target == nil then
		return BOT_ACTION_DESIRE_NONE, modifierCount
	end
	for _, modifierName in pairs(modifierList) do
		if target:HasModifier(modifierName) then
			modifierCount = modifierCount + 1
			local remainingTime = Fu.GetModifierTime(target, modifierName)
			log(
				"%s - Target has modifier %s, the remaining time: %s seconds, delay: %s",
				DotaTime(),
				modifierName,
				remainingTime,
				delay
			)
			if remainingTime > 0 and remainingTime <= delay then
				return BOT_ACTION_DESIRE_HIGH
			end
		end
	end
	if modifierCount == 0 then
		return BOT_ACTION_DESIRE_HIGH
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderCataclysm()
	-- Cataclysm (Sun Strike cast on himself) is an Aghanim's Scepter upgrade, and he no longer
	-- buys Scepter. Without it this rule, first in his spell order, would spend Sun Strike on his
	-- own spot (or an invalid order).
	if not bot:HasScepter() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if not X.CanAbilityPossiblyBeCasted(cataclysmName) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local desire, _ = X.GoodTimeToUseCataclysmGlobally()
	if desire > 0 then
		return BOT_ACTION_DESIRE_HIGH, 0
	end
	local castPoint = sunstrikeAbility:GetCastPoint()
	local delay = sunstrikeAbility:GetSpecialValueFloat("delay") + castPoint
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.GetHP(botTarget) <= 0.85
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_abaddon_borrowed_time")
			and not botTarget:HasModifier("modifier_brewmaster_storm_cyclone")
			and not botTarget:HasModifier("modifier_eul_cyclone")
			and not botTarget:HasModifier(modifierTornado)
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
			and not botTarget:HasModifier("modifier_item_aeon_disk_buff")
			and (X.IsUnderLongDurationStun(botTarget) or botTarget:IsStunned() or botTarget:IsRooted())
		then
			return BOT_ACTION_DESIRE_HIGH, 0
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.GoodTimeToUseCataclysmGlobally()
	local damage = sunstrikeAbility:GetSpecialValueInt("damage")
	local castPoint = sunstrikeAbility:GetCastPoint()
	local delay = sunstrikeAbility:GetSpecialValueFloat("delay") + castPoint
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		if
			Fu.IsValidHero(enemyHero)
			and damage * 2 > enemyHero:GetHealth()
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and (X.IsUnderLongDurationStun(enemyHero) or enemyHero:IsStunned() or enemyHero:IsRooted())
		then
			return BOT_ACTION_DESIRE_HIGH, 0
		end
		if
			Fu.IsValidHero(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_brewmaster_storm_cyclone")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_eul_cyclone")
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
			and not enemyHero:HasModifier("modifier_item_aeon_disk_buff")
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and (X.IsUnderLongDurationStun(enemyHero) or enemyHero:IsStunned() or enemyHero:IsRooted())
		then
			return BOT_ACTION_DESIRE_HIGH, 0
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.IsUnderLongDurationStun(enemyHero)
	return enemyHero:HasModifier("modifier_bane_fiends_grip")
		or enemyHero:HasModifier("modifier_legion_commander_duel")
		or enemyHero:HasModifier("modifier_enigma_black_hole_pull")
		or enemyHero:HasModifier("modifier_faceless_void_chronosphere_freeze")
		or enemyHero:HasModifier("modifier_magnataur_reverse_polarity")
		or enemyHero:HasModifier("modifier_tidehunter_ravage")
end
function X.ConsiderSunstrike()
	if not X.CanAbilityPossiblyBeCasted(sunstrikeAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if DotaTime() - (lastCastTime["Tornado"] or 0) <= (tornadoLiftDuration or 0) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local delay = sunstrikeAbility:GetSpecialValueFloat("delay")
	local damage = sunstrikeAbility:GetSpecialValueInt("damage")
	local attackRange = bot:GetAttackRange()
	local enemyHeroes = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	for _, enemyHero in pairs(enemyHeroes) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_brewmaster_storm_cyclone")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_eul_cyclone")
			and not enemyHero:HasModifier(modifierTornado)
			and not enemyHero:HasModifier("modifier_necrolyte_reapers_scythe")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
			and not enemyHero:HasModifier("modifier_item_aeon_disk_buff")
		then
			local directionStability = enemyHero:GetMovementDirectionStability()
			local predictionDelay = RemapValClamped(directionStability, 0.0, 1.0, 0.0, delay)
			local unusedDelay = predictionDelay
			if enemyHero:HasModifier("modifier_teleporting") then
				local remainingTime = Fu.GetModifierTime(enemyHero, "modifier_teleporting")
				if remainingTime ~= nil and remainingTime > delay + 0.05 then
					if damage > enemyHero:GetHealth() then
						return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
					end
				else
					if damage > enemyHero:GetHealth() then
						return BOT_ACTION_DESIRE_HIGH, Utils.GetEnemyFountainTpPoint()
					end
				end
			end
			if damage > enemyHero:GetHealth() and GetUnitToUnitDistance(bot, enemyHero) > attackRange + 50 then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, delay)
			end
			if
				#Fu.GetHeroesNearLocation(false, enemyHero:GetLocation(), 600) >= 1
				and GetUnitToUnitDistance(bot, enemyHero) > attackRange + 50
				and Fu.GetHP(enemyHero) < 0.4
			then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, delay)
			end
		end
	end
	if Fu.IsDoingRoshan(bot) and Fu.IsRoshan(botTarget) and isAttacking then
		return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
	end
	if Fu.IsDoingTormentor(bot) and Fu.IsTormentor(botTarget) and isAttacking then
		return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderForgeSpirit()
	if not X.CanAbilityPossiblyBeCasted(forgeSpiritAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	if isEngaging then
		if Fu.IsValidTarget(botTarget) and Fu.IsInRange(bot, botTarget, 1200) then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if
		(Fu.IsLaning(bot) or Fu.IsFarming(bot))
		and isAttacking
		and bot:GetMana() - forgeSpiritAbility:GetManaCost() >= laningManaReserve
	then
		return BOT_ACTION_DESIRE_HIGH
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		if isAttacking then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderIceWall()
	if not X.CanAbilityPossiblyBeCasted(iceWallAbility) then
		return BOT_ACTION_DESIRE_NONE
	end
	local wallPlaceDistance = iceWallAbility:GetSpecialValueInt("wall_place_distance")
	local engageRange = 300
	local castRange = 300
	local radius = 1000
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.IsInRange(bot, botTarget, engageRange)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsRunning(botTarget)
			and (not isLaningPhase or isLaningPhase and mpRatio > 0.7 or Fu.GetHP(botTarget) < 0.3)
			and bot:IsFacingLocation(botTarget:GetLocation(), 30)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not Fu.IsDisabled(botTarget)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
		if
			nearbyEnemies ~= nil
			and #nearbyEnemies >= 1
			and Fu.IsValidHero(nearbyEnemies[1])
			and X.CheckTempModifiers(airborneModifiers, nearbyEnemies[1], 1) > 0
			and Fu.IsInRange(bot, nearbyEnemies[1], engageRange)
			and (not isLaningPhase or isLaningPhase and mpRatio > 0.7 or Fu.GetHP(nearbyEnemies[1]) < 0.3)
			and Fu.CanCastOnNonMagicImmune(nearbyEnemies[1])
			and bot:IsFacingLocation(nearbyEnemies[1]:GetLocation(), 30)
		then
			return BOT_ACTION_DESIRE_HIGH, nearbyEnemies[1]:GetLocation()
		end
	end
	if isTeamFight then
		local aoeLocation = Fu.GetAoeEnemyHeroLocation(bot, castRange, radius, 2)
		if aoeLocation ~= nil then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation
		end
		if nearbyEnemies ~= nil then
			for _, enemyHero in pairs(nearbyEnemies) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and Fu.IsInRange(bot, enemyHero, engageRange)
				then
					return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, 0.5)
				end
				if
					X.CheckTempModifiers(airborneModifiers, enemyHero, 1) > 0
					and Fu.IsInRange(bot, enemyHero, engageRange)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and bot:IsFacingLocation(enemyHero:GetLocation(), 30)
				then
					return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
				end
			end
		end
	end
	if isRetreating then
		if
			nearbyEnemies ~= nil
			and #nearbyEnemies >= 1
			and Fu.IsValidHero(nearbyEnemies[1])
			and Fu.IsInRange(bot, nearbyEnemies[1], engageRange)
			and Fu.CanCastOnNonMagicImmune(nearbyEnemies[1])
			and Fu.IsChasingTarget(nearbyEnemies[1], bot)
			and bot:WasRecentlyDamagedByAnyHero(2)
			and not Fu.IsSuspiciousIllusion(nearbyEnemies[1])
			and not Fu.IsDisabled(nearbyEnemies[1])
			and (hpRatio < 0.6 or Fu.GetTotalEstimatedDamageToTarget(nearbyEnemies, bot) > bot:GetHealth())
			and not isLaningPhase
			and bot:IsFacingLocation(Fu.GetTeamFountain(), 30)
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
function X.ConsiderDeafeningBlast()
	if not X.CanAbilityPossiblyBeCasted(deafeningBlastAbility) then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, deafeningBlastAbility:GetCastRange())
	local castPoint = deafeningBlastAbility:GetCastPoint()
	local damage = deafeningBlastAbility:GetSpecialValueInt("damage")
	local radius = deafeningBlastAbility:GetSpecialValueInt("radius_end")
	local travelSpeed = deafeningBlastAbility:GetSpecialValueInt("travel_speed")
	if travelSpeed == nil then
		travelSpeed = 1000
	end
	local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
	if Fu.IsInTeamFight(bot, 1500) then
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		local enemyCenter = Fu.GetCenterOfUnits(enemiesInRadius)
		if
			enemiesInRadius ~= nil
			and #enemiesInRadius >= 2
			and not Fu.IsLocationInChrono(enemyCenter)
			and GetUnitToLocationDistance(bot, enemyCenter) <= castRange
		then
			return BOT_ACTION_DESIRE_HIGH, enemyCenter
		end
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange)
			and (not isLaningPhase or isLaningPhase and Fu.GetManaAfter(deafeningBlastAbility:GetManaCost()) > 0.5 or Fu.GetHP(
				botTarget
			) < 0.5)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_brewmaster_storm_cyclone")
			and not botTarget:HasModifier("modifier_eul_cyclone")
			and (
				botTarget:HasModifier("modifier_invoker_chaos_meteor_burn")
				or bot:IsFacingLocation(botTarget:GetLocation(), 30) and #nearbyAllies >= #nearbyEnemies
			)
		then
			local delay = GetUnitToUnitDistance(bot, botTarget) / travelSpeed + castPoint
			if botTarget:HasModifier(modifierTornado) then
				if DotaTime() >= lastCastTime["Tornado"] + tornadoLiftDuration - delay then
					return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
				end
			elseif X.CheckTempModifiers(airborneModifiers, botTarget, delay) > 0 then
				return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
			end
			if Fu.IsRunning(botTarget) then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(botTarget, delay)
			end
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if
		isRetreating
		and Fu.IsValidHero(nearbyEnemies[1])
		and Fu.IsChasingTarget(nearbyEnemies[1], bot)
		and bot:WasRecentlyDamagedByAnyHero(2)
		and Fu.IsInRange(bot, nearbyEnemies[1], castRange - 300)
	then
		return BOT_ACTION_DESIRE_HIGH, nearbyEnemies[1]:GetLocation()
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.Utils.IsWithoutSpellShield(enemyHero)
			and Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
		then
			local delay = GetUnitToUnitDistance(bot, enemyHero) / travelSpeed + castPoint
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemyHero, delay)
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function ConsiderFirstSpell()
	if bot:GetLevel() == 1 then
		if quasAbility:IsTrained() and not X.IsAbilityAvailableOnSlots(coldSnapAbility) then
			X.InvokeSpell(quasAbility, quasAbility, quasAbility)
		elseif wexAbility:IsTrained() and not X.IsAbilityAvailableOnSlots(empAbility) then
			X.InvokeSpell(wexAbility, wexAbility, wexAbility)
		elseif exortAbility:IsTrained() and not X.IsAbilityAvailableOnSlots(sunstrikeAbility) then
			X.InvokeSpell(exortAbility, exortAbility, exortAbility)
		end
		return
	end
end
function X.InvokeActualSpell(ability)
	local abilityName
	if type(ability) == "string" and ability == "Cataclysm" then
		abilityName = ability
	else
		abilityName = ability:GetName()
	end
	log("%s - Invoker going to invoke %s", DotaTime(), abilityName)
	local invokedKey = abilityName == cataclysmName and "Sunstrike" or spellKeyByAbilityName[abilityName]
	if invokedKey ~= nil then
		lastInvokeTime[invokedKey] = DotaTime()
	end
	if abilityName == cataclysmName or ability == sunstrikeAbility then
		X.InvokeSpell(exortAbility, exortAbility, exortAbility)
	elseif ability == deafeningBlastAbility then
		X.InvokeSpell(quasAbility, wexAbility, exortAbility)
	elseif ability == chaosMeteorAbility then
		X.InvokeSpell(exortAbility, exortAbility, wexAbility)
	elseif ability == forgeSpiritAbility then
		X.InvokeSpell(exortAbility, exortAbility, quasAbility)
	elseif ability == alacrityAbility then
		X.InvokeSpell(wexAbility, wexAbility, exortAbility)
	elseif ability == empAbility then
		X.InvokeSpell(wexAbility, wexAbility, wexAbility)
	elseif ability == iceWallAbility then
		X.InvokeSpell(quasAbility, quasAbility, exortAbility)
	elseif ability == ghostWalkAbility then
		X.InvokeSpell(quasAbility, quasAbility, wexAbility)
	elseif ability == tornadoAbility then
		X.InvokeSpell(wexAbility, wexAbility, quasAbility)
	elseif ability == coldSnapAbility then
		X.InvokeSpell(quasAbility, quasAbility, quasAbility)
	else
		log("[ERROR] Tried to invoke unsupported ability: %s", abilityName)
		log("Stack Trace:", debug ~= nil and debug.traceback ~= nil and debug.traceback() or "-")
	end
	log("%s - Invoker tried to invoke %s", DotaTime(), abilityName)
end
function X.InvokeSpell(element1, element2, element3)
	bot:ActionPush_UseAbility(invokeAbility)
	bot:ActionPush_UseAbility(element1)
	bot:ActionPush_UseAbility(element2)
	bot:ActionPush_UseAbility(element3)
end
function X.IsAbilityReadyForInvoke(ability)
	return not X.IsAbilityAvailableOnSlots(ability)
		and X.CanAbilityPossiblyBeCasted(ability)
		and invokeAbility:IsFullyCastable()
end
function X.IsAbilityReadyForCast(ability)
	return X.IsAbilityAvailableOnSlots(ability) and ability:IsFullyCastable()
end
function X.CanAbilityPossiblyBeCasted(ability)
	local castAbility
	if type(ability) == "string" and ability == "Cataclysm" then
		castAbility = sunstrikeAbility
	else
		castAbility = ability
	end
	if not X.HaveElementsTrainedToInvokeAbility(ability) then
		return false
	end
	return castAbility:IsFullyCastable()
end
function X.HaveElementsTrainedToInvokeAbility(ability)
	if type(ability) == "string" and ability == cataclysmName then
		return bot:HasScepter() and X.HaveElementsTrainedToInvokeAbility(sunstrikeAbility)
	elseif ability == deafeningBlastAbility then
		return quasAbility:IsTrained() and wexAbility:IsTrained() and exortAbility:IsTrained()
	elseif ability == chaosMeteorAbility then
		return wexAbility:IsTrained() and exortAbility:IsTrained()
	elseif ability == forgeSpiritAbility then
		return quasAbility:IsTrained() and exortAbility:IsTrained()
	elseif ability == sunstrikeAbility then
		return exortAbility:IsTrained()
	elseif ability == alacrityAbility then
		return wexAbility:IsTrained() and exortAbility:IsTrained()
	elseif ability == empAbility then
		return wexAbility:IsTrained()
	elseif ability == iceWallAbility then
		return quasAbility:IsTrained() and exortAbility:IsTrained()
	elseif ability == ghostWalkAbility then
		return quasAbility:IsTrained() and wexAbility:IsTrained()
	elseif ability == tornadoAbility then
		return quasAbility:IsTrained() and wexAbility:IsTrained()
	elseif ability == coldSnapAbility then
		return quasAbility:IsTrained()
	else
		log("[ERROR] Checks invokability on an unsupported ability")
		log("Stack Trace:", debug ~= nil and debug.traceback ~= nil and debug.traceback() or "-")
	end
	return nil
end
function X.IsAbilityAvailableOnSlots(ability)
	return not ability:IsHidden()
end
function CheckAbilityUsage()
	local spellSlots = { bot:GetAbilityInSlot(3), bot:GetAbilityInSlot(4) }
	for _, ability in pairs(spellSlots) do
		local cooldownRatio = ability:GetCooldownTimeRemaining() / ability:GetCooldown()
		local cooldownThreshold = 0.9
		if
			X.IsAbilityAvailableOnSlots(ability)
			and not ability:IsCooldownReady()
			and cooldownRatio >= cooldownThreshold
		then
			local abilityName = spellKeyByAbilityName[ability:GetName()]
			local timeSinceCast = DotaTime() - lastCastTime[abilityName]
			if
				DotaTime() - lastCastTime[abilityName] <= 1
				or timeSinceCast >= ability:GetCooldown() * 0.5
				or lastCastTime[abilityName] == -100
			then
				local expectedMana = lastMana - ability:GetManaCost()
				local manaTolerance = 20
				if bot:GetMana() <= expectedMana + manaTolerance and bot:GetMana() >= expectedMana - manaTolerance then
					if ability == sunstrikeAbility and ability:GetCooldownTimeRemaining() > 50 then
						abilityName = "Cataclysm"
					end
					log("%s - Invoker just used ability %s, reset the cooldown tracking time.", DotaTime(), abilityName)
					lastCastTime[abilityName] = DotaTime()
				end
			end
		end
	end
	lastMana = bot:GetMana()
end
return X
