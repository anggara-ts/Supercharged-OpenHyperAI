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
local TowerReach = require(GetScriptDirectory() .. "/lib/systems/lane_tower_reach")
-- The team's record of enemy escape casts (Weaver's Shukuchi, ...): a lane Cold Snap waits for the escape to be on
-- cooldown (X.SnapEscape). The record needs the cast callback, installed here as Rubick does.
local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
EnemySpells.InstallCastProbe({})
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
-- #592: no Meteor Hammer here either (the bot cannot time its 2 s channel; headless game 437, a pos 3 Invoker bought it
-- from this list). Hand-edited; the pin in tools/item-builds/pins.json forbids it in every position.
sRoleItemsBuyList["pos_3"] = {
	"item_tango",
	"item_double_branches",
	"item_circlet",
	"item_mantle",
	"item_faerie_fire",
	"item_null_talisman",
	"item_magic_wand",
	"item_boots",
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
-- PR #593 round 4 (maintainer, 2026-12-27, "agree to both"): against an enemy hero that heals or regenerates a lot
-- (bots/lib/data/healer_heroes.lua) a pos 1/2 Invoker upgrades his Urn to Spirit Vessel right after the Bloodthorn
-- (PlayRules.AddVessel). The Vessel then takes the Urn's place in the sell list: once he holds the Refresher Orb, it is
-- sold at the next shop visit (item_purchase_generic.lua SellMarkedItems), as the Urn was; it is the seventh late item
-- and the cheapest, so the buyer would keep it in the backpack anyway. Decided once, when
-- the file loads (t=-90 in game: the enemy draft is known then, [SHy-TEAMITEMS] enemy=). The team-item plan keeps the
-- Vessel in his list as his Urn's upgrade and strips it from every other ally's (item_strategy.lua CLAIMS, ApplyPlan).
-- [SHy-BUY] t= invoker vessel-plan why=healer heroes=<names> | vessel-skip why=no-healer enemies=<known names>, once.
if sRole == "pos_1" or sRole == "pos_2" then
	local enemyNames = {}
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		enemyNames[#enemyNames + 1] = GetSelectedHeroName(playerId)
	end
	local healers, known =
		PlayRules.VesselHealers(enemyNames, require(GetScriptDirectory() .. "/lib/data/healer_heroes"))
	local vesselLine = nil
	if #healers > 0 then
		local withVessel, added = PlayRules.AddVessel(X["sBuyList"])
		if added then
			X["sBuyList"] = withVessel
			X["sSellList"][#X["sSellList"] + 1] = "item_refresher"
			X["sSellList"][#X["sSellList"] + 1] = "item_spirit_vessel"
			vesselLine = string.format("vessel-plan why=healer heroes=%s", table.concat(healers, ","))
		end
	else
		vesselLine = string.format("vessel-skip why=no-healer enemies=%d", known)
	end
	if vesselLine ~= nil and bot._shyVesselLine ~= vesselLine then
		bot._shyVesselLine = vesselLine
		print(string.format("[SHy-BUY] t=%.0f invoker %s", DotaTime(), vesselLine))
	end
end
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
-- Invoker's hero target for the spirits: the hero his last Cold Snap is on while it lasts (#592 round 3: each spirit hit
-- is a freeze), else his own hero target; within 1600 of him, and not under an enemy tower near him unless it is nearly
-- dead (the old rule's tower guard).
function X.SpiritHeroTarget()
	local target = X.SnappedTarget() or Fu.GetProperTarget(bot)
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
	-- Shared on the bot handle: bot_generic.lua and ability_item_usage_generic.lua each load their own copy of this
	-- file (dofile), and the spirits think in the first while the Cold Snap count runs in the second.
	bot._invokerSpirits = bot._invokerSpirits or {}
	bot._invokerSpirits[spirit] = now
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
-- His living Forged Spirits: the ones whose think ran in the last second (X.SpiritThink every 0.3 s; bot._invokerSpirits
-- is the copy shared between the two loads of this file).
function X.LiveSpirits()
	local now, out = DotaTime(), {}
	local seen = bot._invokerSpirits or {}
	for unit, at in pairs(seen) do
		if now - at > 5 then
			seen[unit] = nil
		elseif now - at <= 1 and not unit:IsNull() and unit:IsAlive() then
			out[#out + 1] = unit
		end
	end
	return out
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
local escapeOrbPending = false
-- The last idle-orb press (X.ConsiderPreInvoke): { orb, why, at, action }, until X.LogIdleOrbEffect sees it land or not.
local idleOrbPending = nil
local lastEscapeLogTime = {}
-- Ghost Walk casts as the game shows them (X.GhostWalkEffect): the cooldown's rising edge is the cast, whoever ordered
-- it. orderSrc / orderAt: the last Ghost Walk order (escape, lane, legacy, hunt); over: the last lane rule's gap.
local gw = { cdWas = 0, castAt = nil, src = "-", seen = false, orderSrc = "-", orderAt = -100, over = nil }
-- Cold Snap in lane (#592 round 3): plan (the last cast decision, for the cast line), track (the snap in flight, for
-- the end line), eval (this frame's lane verdict), skipAt (the skip line's throttle), values (the values line's key).
local snap = { plan = nil, track = nil, eval = nil, skipAt = -100, values = nil }
function X.SkillsComplement()
	CheckAbilityUsage()
	-- Effects first: an order in flight makes CanNotUseAbility true, and the Ghost Walk and Cold Snap lines must still
	-- see the cast land (live game on test/next 089efa0: no ghost-walk-on after the t=371 cast).
	X.TickEffects()
	X.StandbySwapTick()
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
	if X.InvisHold() then
		-- No spell, item or Invoke while invisible in Ghost Walk (maintainer, 2026-12-27). The orbs carry
		-- DOTA_ABILITY_BEHAVIOR_IGNORE_INVISIBLE (npc_dota_hero_invoker.txt): the Wex presses of a run stay.
		if isRunning then
			X.ConsiderEscapeOrbs()
		end
		-- The hunt still keeps its state (open / drop lines); it casts nothing while he is invisible.
		X.ConsiderHunt()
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
	tornadoLiftDuration = X.TornadoLift()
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
		-- Slot 4's castable spell re-invoked to slot 3 (a re-invoke of a held spell swaps the two). Not while a standby
		-- swap runs (X.StandbySwapPending: until both pair spells are on the slots): the two would undo each other (game 284
		-- t=277: Cold Snap on cooldown moved up, Tornado moved straight back).
		if
			firstSpellSlot ~= nil
			and secondSpellSlot ~= nil
			and not firstSpellSlot:IsFullyCastable()
			and secondSpellSlot:IsFullyCastable()
			and invokeAbility:IsFullyCastable()
			and not X.StandbySwapPending()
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
		-- Idle orbs (PlayRules.IdleOrb), pressed with ActionPush: an orb press has no target, no cast point and no
		-- cooldown, so it never waits for a move or an attack to finish. ActionQueue put the three presses behind the
		-- current order: a move or attack that did not end (blocked at a shrine, an attack held on a creep) kept them
		-- queued, every mode and item think stood still behind the queue, and only the 4 s stuck-queue watch freed him
		-- ([SHy-STUCK] queue-cleared queued=3: 625 lines in games 250-305, #592). Nothing is pressed while an order still
		-- waits (an Invoke pushed this think needs its own orbs).
		if not escapeOwnsOrbs then
			local orb, why = PlayRules.IdleOrb({
				hp = hpRatio,
				retreating = isRetreating,
				q = quasAbility:IsTrained() and quasAbility:GetLevel() or 0,
				w = wexAbility:IsTrained() and wexAbility:GetLevel() or 0,
				e = exortAbility:IsTrained() and exortAbility:GetLevel() or 0,
				quas = bot:HasModifier("modifier_invoker_quas_instance"),
				wex = bot:HasModifier("modifier_invoker_wex_instance"),
				exort = bot:HasModifier("modifier_invoker_exort_instance"),
				pending = bot:NumQueuedActions() > 0,
			})
			local orbAbility = orb == "wex" and wexAbility
				or orb == "quas" and quasAbility
				or orb == "exort" and exortAbility
			if orbAbility then
				X.PressElements(orbAbility, orbAbility, orbAbility)
				-- A press of the same orb that has not landed yet keeps its first time (tries counts the presses), so a press
				-- wiped every second still ends in a landed=no line.
				if idleOrbPending ~= nil and idleOrbPending.orb == orb then
					idleOrbPending.tries = idleOrbPending.tries + 1
				else
					idleOrbPending =
						{ orb = orb, why = why, at = DotaTime(), action = bot:GetCurrentActionType(), tries = 1 }
				end
			end
		end
		lastPreInvokeTime = DotaTime()
	end
end
-- The standby pair (maintainer, 2026-12-27: "since the `Invoke` now has longer cooldown on early game, we must prepare
-- the 2 skill slots to standby for combo (eg: forge spirit and cold snap)"). Invoke: cd 7 minus 0.3 per orb level
-- (npc_dota_hero_invoker.txt, 2026-12-11). With no enemy hero within PlayRules.STANDBY_CLEAR_RADIUS, not hit by a hero
-- (an escape Ghost Walk may need the Invoke), not casting and Invoke ready, he invokes the one missing spell of
-- PlayRules.StandbyPair. A spell cast or invoked in the last PlayRules.STANDBY_KEEP_SECS is not pushed off. When the
-- pair's held spell sits on slot 4 (the one the next Invoke drops), it is invoked again first (why=swap: it moves to
-- slot 3) and the missing one follows on a later think (PlayRules.StandbyNext; X.StandbySwapTick logs the swap).
local standbyAbility = {
	ColdSnap = coldSnapAbility,
	ForgeSpirit = forgeSpiritAbility,
	Tornado = tornadoAbility,
	ChaosMeteor = chaosMeteorAbility,
	Alacrity = alacrityAbility,
}
local lastInvokeTime = {}
-- sig / at: the standby line's throttle; swap: the running swap episode (PlayRules.StandbySwapOrder).
local standbyLog = { sig = nil, at = -100, swap = nil }
function X.SlotKey(slot)
	local ability = bot:GetAbilityInSlot(slot)
	if ability == nil or ability:IsNull() then
		return nil
	end
	return spellKeyByAbilityName[ability:GetName()]
end
-- The lane exception (#592 round 3): in a 1v1 lane an enemy hero is almost always within 1600, so the pair was rarely
-- held. Invoke takes 7 - 0.3 per orb level (6.4 s at level 2, longer than a Cold Snap), so both spells of a trade must
-- be on the slots first. In the laning stage he invokes with an enemy hero near while his HP is at least
-- PlayRules.STANDBY_LANE_HP (the hero hit check still holds: not hit by a hero for 3 s).
function X.StandbyInLane()
	return isLaningPhase == true and (hpRatio or 0) >= PlayRules.STANDBY_LANE_HP
end
function X.ConsiderStandby()
	if
		not invokeAbility:IsFullyCastable()
		or isRunning
		or (nearbyEnemies ~= nil and #nearbyEnemies > 0 and not X.StandbyInLane())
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
	local slot3Recent = slot3 ~= nil
		and (
			now - (lastCastTime[slot3] or -100) <= PlayRules.STANDBY_KEEP_SECS
			or now - (lastInvokeTime[slot3] or -100) <= PlayRules.STANDBY_KEEP_SECS
		)
	local nextKey, why = PlayRules.StandbyNext({
		pair = pair,
		slot3 = slot3,
		slot4 = slot4,
		slot4Key = slot4,
		slot4Recent = slot4Recent,
		slot3Recent = slot3Recent,
	})
	local ability = nextKey ~= nil and standbyAbility[nextKey] or nil
	if ability ~= nil and not X.HaveElementsTrainedToInvokeAbility(ability) then
		ability = nil
	end
	if ability ~= nil and why == "swap" then
		-- One episode per swap (PlayRules.StandbySwapOrder): a swap that has not shown yet is ordered again (tries=),
		-- one given up waits. The held spell moves to slot 3; X.StandbySwapTick prints the line once it shows or
		-- is given up, and holds the older slot swap until both pair spells are on the slots. The missing spell's
		-- Invoke (why=missing) does not end the hold: game 284 t=277, it did not land and the older swap undid this.
		local act
		standbyLog.swap, act = PlayRules.StandbySwapOrder(standbyLog.swap, nextKey, now)
		if act == "wait" then
			ability, why = nil, "swap-wait"
		end
	end
	if ability ~= nil then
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
-- The older slot swap (X.ConsiderPreInvoke) waits while a standby swap runs: until both pair spells are on the slots,
-- the swap is given up, or PlayRules.STANDBY_SWAP_HOLD passes (PlayRules.StandbySwapHolds).
function X.StandbySwapPending()
	return PlayRules.StandbySwapHolds(standbyLog.swap, DotaTime())
end
-- Invoker's orbs in modifier order (Q / W / E per orb instance; "-" for none), for the swap line's cut reads.
X.ORB_LETTER = {
	modifier_invoker_quas_instance = "Q",
	modifier_invoker_wex_instance = "W",
	modifier_invoker_exort_instance = "E",
}
function X.OrbString()
	local letters = {}
	for i = 0, (bot:NumModifiers() or 0) - 1 do
		local letter = X.ORB_LETTER[bot:GetModifierName(i) or ""]
		if letter ~= nil then
			letters[#letters + 1] = letter
		end
	end
	return #letters > 0 and table.concat(letters) or "-"
end
-- The swap's line (maintainer, 2026-12-28: "... Invoke will not go cooldown"; from memory, unverified in the game
-- files; headless games 284/285: every moved=yes read invokeCdLeft=0.0 ready=true). One line per swap episode
-- (PlayRules.StandbySwapStep): when the re-invoked spell shows on slot 3 (moved=yes why=landed), or when it was given
-- up after PlayRules.STANDBY_SWAP_LAND (moved=no why=cap). tries= counts the orders of the episode; cuts= has one read
-- per order that did not show (orbs in modifier order / the current action type / queued actions), taken once the
-- order left the queue: orbs unchanged = the whole order was dropped or wiped, the orbs of the spell = only the Invoke
-- was lost, others = an orb press was lost and the Invoke made another spell.
-- [SHy-INVOKER] t= invoker standby swap spell= moved=yes|no why=landed|cap tries= slot3= slot4= invokeCdLeft= invokeCd=
-- ready= dt= orbs= cuts=
function X.StandbySwapTick()
	local ep = standbyLog.swap
	if ep == nil or ep.ended then
		return
	end
	local now = DotaTime()
	local slot3, slot4 = X.SlotKey(3), X.SlotKey(4)
	if
		not ep.moved
		and slot3 ~= ep.key
		and ep.readTry ~= ep.tries
		and now - (ep.orderAt or now) >= 0.2
		and not X.IsBusyWithAbility()
	then
		ep.readTry = ep.tries
		local read = X.OrbString()
			.. "/"
			.. tostring(bot:GetCurrentActionType())
			.. "/"
			.. tostring(bot:NumQueuedActions())
		ep.cuts = ep.cuts == nil and read or (ep.cuts .. "," .. read)
	end
	local pairHeld = false
	if ep.moved then
		local pair = PlayRules.StandbyPair(quasAbility:GetLevel(), wexAbility:GetLevel(), exortAbility:GetLevel())
		pairHeld = #pair > 0
		for _, key in ipairs(pair) do
			if key ~= slot3 and key ~= slot4 then
				pairHeld = false
			end
		end
	end
	local event = PlayRules.StandbySwapStep(ep, now, slot3, slot4, pairHeld)
	if event == "moved" or event == "cap" then
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker standby swap spell=%s moved=%s why=%s tries=%d slot3=%s slot4=%s invokeCdLeft=%.1f invokeCd=%.1f ready=%s dt=%.1f orbs=%s cuts=%s",
				now,
				ep.key,
				event == "moved" and "yes" or "no",
				event == "moved" and "landed" or "cap",
				ep.tries or 1,
				tostring(slot3),
				tostring(slot4),
				invokeAbility:GetCooldownTimeRemaining() or -1,
				invokeAbility:GetCooldown() or -1,
				tostring(invokeAbility:IsFullyCastable()),
				now - ep.startAt,
				X.OrbString(),
				ep.cuts or "-"
			)
		)
	end
end
-- Three orb presses in front of the current order (it resumes after them; see X.ConsiderPreInvoke).
function X.PressElements(element1, element2, element3)
	bot:ActionPush_UseAbility(element1)
	bot:ActionPush_UseAbility(element2)
	bot:ActionPush_UseAbility(element3)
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
		if ability == ghostWalkAbility then
			-- The order goes out now: the cooldown edge that follows is this order's (X.GhostWalkEffect).
			gw.orderAt = DotaTime()
		elseif ability == coldSnapAbility then
			X.SnapCastOut(target)
		end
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
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			-- A channel is interrupted in any stage.
			if enemyHero:IsChanneling() then
				return X.SnapGo("channel", enemyHero)
			end
			local burning = enemyHero:HasModifier("modifier_item_urn_damage")
				or enemyHero:HasModifier("modifier_item_spirit_vessel_damage")
				or enemyHero:HasModifier("modifier_invoker_chaos_meteor_burn")
			if not isLaningPhase and (burning or Fu.IsChasingTarget(bot, enemyHero)) then
				return X.SnapGo("fight", enemyHero)
			end
			-- In lane a damage over time is a follow-up (each tick a freeze), the chase is not (#592 round 3: the t=141
			-- cast from about 950 was likely this chase branch): the lane rule counts the ticks.
			if isLaningPhase and burning and X.SnapLaneOk(enemyHero) then
				return X.SnapGo(snap.eval.src, enemyHero)
			end
		end
	end
	if isEngaging then
		if
			Fu.IsValidHero(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, castRange - rangeBuffer)
			and not Fu.IsSuspiciousIllusion(botTarget)
		then
			if isLaningPhase then
				if X.SnapLaneOk(botTarget) then
					return X.SnapGo(snap.eval.src, botTarget)
				end
			else
				return X.SnapGo("fight", botTarget)
			end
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
			and Fu.IsInRange(bot, enemyHero, castRange - rangeBuffer)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and X.SnapLaneOk(enemyHero)
		then
			return X.SnapGo(snap.eval.src, enemyHero)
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
				return X.SnapGo("retreat", enemyHero)
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
			return X.SnapGo("rosh", botTarget)
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil
end
-- A Cold Snap decision: keeps what the cast line prints (X.SnapCastOut) and returns the desire and target. A lane
-- decision's plan is the lane rule's (X.SnapLaneOk); another source's count is made once, when the order goes out.
function X.SnapGo(src, target)
	local eval = snap.eval
	if eval ~= nil and (eval.target ~= target or eval.at ~= DotaTime()) then
		eval = nil
	end
	snap.plan = { src = src, target = target, eval = eval, at = DotaTime() }
	return BOT_ACTION_DESIRE_HIGH, target
end
-- The facts PlayRules.SnapHits counts for a Cold Snap on target now, and its verdict. Cached for the frame.
function X.SnapEval(target)
	local now = DotaTime()
	local duration, freezeCd, freezeDamage = X.SnapValues()
	local dist = GetUnitToUnitDistance(bot, target)
	local attackRange = bot:GetAttackRange()
	-- He may step after the target: healthy, few fresh enemy creeps on him, no tower, not outnumbered.
	local freshCreeps = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(500, true) or {}) do
		if Fu.IsValid(creep) and Fu.GetHP(creep) > 0.5 then
			freshCreeps = freshCreeps + 1
		end
	end
	local towerBlocked = TowerReach.HeroAttackBlocked(bot, target, attackRange) == true
	local chase = hpRatio >= 0.6 and freshCreeps <= 2 and not towerBlocked and #nearbyEnemies <= #nearbyAllies
	local spirits = {}
	for _, spirit in ipairs(X.LiveSpirits()) do
		spirits[#spirits + 1] = GetUnitToUnitDistance(spirit, target)
	end
	local allies = 0
	for _, allyHero in pairs(nearbyAllies or {}) do
		if allyHero ~= bot and Fu.IsValidHero(allyHero) and allyHero:GetAttackTarget() == target then
			allies = allies + 1
		end
	end
	-- Our melee creeps hitting him for more than Cold Snap's damage_trigger after his armour.
	local trigger = GameValues.Get("invoker_cold_snap", "damage_trigger") or 10
	local creeps = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(1200, false) or {}) do
		if
			Fu.IsValid(creep)
			and creep:GetAttackRange() < 300
			and creep:GetAttackTarget() == target
			and target:GetActualIncomingDamage(creep:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL) > trigger
		then
			creeps = creeps + 1
		end
	end
	local dots = 0
	for _, name in ipairs({
		"modifier_item_urn_damage",
		"modifier_item_spirit_vessel_damage",
		"modifier_invoker_chaos_meteor_burn",
	}) do
		if target:HasModifier(name) then
			dots = dots + 1
		end
	end
	local spiritUnit = GameValues.Unit.npc_dota_invoker_forged_spirit
	local procs, own, spiritHits, allyHits, creepHits = PlayRules.SnapHits({
		duration = duration,
		freezeCd = freezeCd,
		dist = dist,
		attackRange = attackRange,
		windUp = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed()),
		interval = bot:GetSecondsPerAttack(),
		projectile = bot:GetAttackProjectileSpeed(),
		targetSpeed = target:GetCurrentMovementSpeed(),
		ownSpeed = bot:GetCurrentMovementSpeed(),
		chase = chase,
		noDrift = Fu.IsAttacking(target) or target:IsFacingLocation(bot:GetLocation(), 30),
		spirits = spirits,
		spiritRange = X.OrbValue("invoker_forge_spirit", "spirit_attack_range", quasAbility),
		spiritMove = spiritUnit.MovementSpeed,
		spiritRate = spiritUnit.AttackRate,
		spiritPoint = spiritUnit.AttackAnimationPoint,
		allies = allies,
		creeps = creeps,
		dots = dots,
	})
	local damage = target:GetActualIncomingDamage(procs * freezeDamage, DAMAGE_TYPE_MAGICAL)
		+ own * target:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	local go, why = PlayRules.SnapCast({
		procs = procs,
		kills = damage >= target:GetHealth(),
		mana = bot:GetMana(),
		cost = coldSnapAbility:GetManaCost(),
		reserve = PlayRules.SnapReserve(
			wexAbility:IsTrained(),
			ghostWalkAbility:GetManaCost(),
			coldSnapAbility:GetManaCost()
		),
		lastHitting = X.IsLastHitting(),
		escape = X.SnapEscape(target, duration) ~= nil,
		towerBlocked = towerBlocked,
	})
	snap.eval = {
		target = target,
		at = now,
		go = go,
		why = why,
		src = why == "kill" and "kill" or "lane",
		dist = dist,
		procs = procs,
		own = own,
		spirits = #spirits,
		spiritHits = spiritHits,
		allyHits = allyHits,
		creepHits = creepHits,
		chase = chase,
		duration = duration,
	}
	return snap.eval
end
-- The lane rule's verdict on a Cold Snap at target this frame; a skip prints at most every 10 s.
function X.SnapLaneOk(target)
	-- Not while Cold Snap needs an Invoke that is cooling down (the desire would hold every think and starve the rest).
	if not X.OnSlotOrInvokable(coldSnapAbility) then
		return false
	end
	local eval = snap.eval
	local now = DotaTime()
	-- The same frame's verdict, or a no-go of the last 0.3 s for the same target (the count scans creeps and towers;
	-- the bot printed [SHy-PERF] over-budget in the live game).
	if eval == nil or eval.target ~= target or (eval.at ~= now and (eval.go or now - eval.at > 0.3)) then
		eval = X.SnapEval(target)
	end
	if not eval.go and DotaTime() - snap.skipAt >= 10 then
		snap.skipAt = DotaTime()
		local why = eval.why
		if why == "escape" then
			why = "escape:" .. tostring(X.SnapEscape(target, eval.duration))
		end
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker snap act=skip why=%s target=%s dist=%.0f procs=%d self=%d spirits=%d chase=%s mana=%.0f",
				DotaTime(),
				why,
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				eval.dist,
				eval.procs,
				eval.own,
				eval.spirits,
				tostring(eval.chase),
				bot:GetMana()
			)
		)
	end
	return eval.go
end
-- A timed last hit or deny is his now (mode_laning_generic.lua's pick and attempt, read nil-safe).
function X.IsLastHitting()
	local pick = bot._lhPick
	if type(pick) == "table" and Fu.IsValid(pick.creep) and pick.creep:IsAlive() then
		return true
	end
	local attempt = bot._lhAttempt
	return type(attempt) == "table" and DotaTime() - (attempt.at or -100) <= 2
end
-- The target is in an escape (EnemySpells.EscapeActive), or has a hero escape spell that may be ready inside the Cold
-- Snap: not seen cast ("unknown") or its cooldown ends within duration. Returns the state ("active", "unknown",
-- "ready", "short") or nil. Escape spells: EnemySpells.MODIFIERS (Weaver's Shukuchi, Puck's Phase Shift, ...).
local escapeSpellsByHero = {}
function X.SnapEscape(target, duration)
	local name, now = target:GetUnitName(), DotaTime()
	if EnemySpells.EscapeActive(target, name, now) ~= nil then
		return "active"
	end
	local spells = escapeSpellsByHero[name]
	if spells == nil then
		spells = {}
		for _, spell in pairs(EnemySpells.MODIFIERS) do
			if string.find(spell, "^item_") == nil and target:GetAbilityByName(spell) ~= nil then
				spells[#spells + 1] = spell
			end
		end
		escapeSpellsByHero[name] = spells
	end
	for _, spell in ipairs(spells) do
		local ability = target:GetAbilityByName(spell)
		if ability ~= nil and not ability:IsNull() and ability:GetLevel() > 0 then
			local state, entry = EnemySpells.State(name, spell, now)
			if state ~= "cooldown" then
				return state
			end
			if entry ~= nil and (entry.at or 0) + (entry.cooldown or 0) - now < (duration or 0) then
				return "short"
			end
		end
	end
	return nil
end
-- The Cold Snap order goes out (X.CastInvokerSpell): the cast line, and the snap is tracked for the end line. Once per
-- target per second (the order repeats until the cast lands).
function X.SnapCastOut(target)
	local now = DotaTime()
	local track = snap.track
	if track ~= nil and track.target == target and now - track.at < 1 then
		return
	end
	local plan = snap.plan
	if plan == nil or plan.target ~= target or now - plan.at > 1 then
		plan = { src = "other", target = target }
	end
	if plan.eval == nil and Fu.IsValidHero(target) then
		plan.eval = X.SnapEval(target)
	end
	local eval = plan.eval or {}
	local name = Fu.IsValid(target) and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-"
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker snap act=cast src=%s target=%s dist=%.0f procs=%d self=%d spirits=%d allies=%d creeps=%d chase=%s mana=%.0f maxMana=%.0f",
			now,
			plan.src,
			name,
			eval.dist or -1,
			eval.procs or -1,
			eval.own or -1,
			eval.spirits or -1,
			eval.allyHits or -1,
			eval.creepHits or -1,
			tostring(eval.chase),
			bot:GetMana(),
			bot:GetMaxMana()
		)
	)
	snap.track = {
		target = target,
		name = name,
		src = plan.src,
		at = now,
		hp0 = Fu.IsValid(target) and target:GetHealth() or 0,
		hpLast = Fu.IsValid(target) and target:GetHealth() or 0,
		freezes = 0,
		frozen = false,
		seen = false,
		ownHits = 0,
		lastAttack = bot:GetLastAttackTime(),
		duration = eval.duration or (X.SnapValues()),
		-- Live game 314 fix: the last think it ran and the last one the debuff read on (the end line's dur=), the
		-- longest gap between thinks, the freeze rise times from the cast (freezeAt=), the current freeze's rise and
		-- last frozen read (a span longer than one freeze: long=), and the first think the Urn or Vessel damage read on
		-- the target (urnAt=, afterUrn=: the freezes that came with it on).
		lastTick = now,
		seenAt = nil,
		lastHasAt = nil,
		maxGap = 0,
		freezeAt = {},
		riseAt = nil,
		lastFrozenAt = nil,
		long = 0,
		urnAt = nil,
		afterUrn = 0,
	}
	if (snap.track.duration or 0) <= 0 then
		-- No value read: the longest Cold Snap (the generated table's last level) as the cap.
		snap.track.duration = GameValues.Get("invoker_cold_snap", "duration") or 0
	end
	bot._invokerSnap = { target = target, at = now }
	-- A lane Cold Snap opens the trade window once its debuff reads on the target (X.SnapTick): an attack order before
	-- that would replace the queued cast.
	snap.track.trade = isLaningPhase == true and (plan.src == "lane" or plan.src == "kill")
	snap.track.chase = eval.chase == true
end
-- The hero his Cold Snap is on now (nil: none): the spirits hit it first. bot._invokerSnap is shared between the two
-- loads of this file (the spirits think in bot_generic.lua's copy).
function X.SnappedTarget()
	local shared = bot._invokerSnap
	local target = type(shared) == "table" and shared.target or nil
	if Fu.IsValidHero(target) and target:HasModifier(modifierColdSnap) then
		return target
	end
	return nil
end
-- Every think: the snap in flight. freezes counts the freezes' rising edges (a stun while the snap is on, inside its
-- duration), ownHits his attacks released at the target. [SHy-INVOKER] snap act=end src= target= dur= freezes= ownHits=
-- hpLost= why= gap= long= freezeAt= urnAt= afterUrn= when the debuff ends (or never came: why=no-debuff; or his think
-- came back after the snap was over: why=think-gap). Per think while a snap is tracked (at most its duration + 0.3 s):
-- dur= runs from the debuff's first read. Per think while a snap is tracked: three modifier reads, IsStunned, the health and the last attack; two more for the Urn until it reads on.
function X.SnapTick()
	local track = snap.track
	if track == nil then
		return
	end
	local now = DotaTime()
	local target = track.target
	local gap = now - (track.lastTick or now)
	if gap > track.maxGap then
		track.maxGap = gap
	end
	local inWindow = PlayRules.SnapInWindow(now, track.seenAt or track.at, track.duration)
	local alive = Fu.IsValid(target) and target:IsAlive()
	local has = false
	-- After a gap past the snap's end (he was dead) the target read now is not this snap's: no reads.
	local stale = gap > PlayRules.SNAP_THINK_GAP and not inWindow
	if alive and not stale then
		has = target:HasModifier(modifierColdSnap)
		if has then
			track.lastHasAt = now
			if track.seenAt == nil then
				-- The snap's time runs from here: the debuff lands after the cast order (PlayRules.SnapInWindow).
				track.seenAt = now
				inWindow = true
			end
		end
		-- The freeze reads as modifier_stunned while the Cold Snap is on (PlayRules.SNAP_FREEZE_MODIFIER, game 276 fix);
		-- IsStunned() as well, in case the enemy-side modifier read differs. Only inside the snap's duration.
		local stunned = inWindow and (target:HasModifier(PlayRules.SNAP_FREEZE_MODIFIER) or target:IsStunned())
		if inWindow and track.urnAt == nil then
			-- Item 8 of PR #593: whether the Urn's (or Vessel's) damage ticks bring more freezes. Names:
			-- abilities_english.txt 2026-12-11, DOTA_Tooltip_modifier_item_urn_damage / _spirit_vessel_damage.
			if
				target:HasModifier("modifier_item_urn_damage")
				or target:HasModifier("modifier_item_spirit_vessel_damage")
			then
				track.urnAt = now
			end
		end
		local frozen, freezeStarted = PlayRules.SnapFreezeEdge(track.frozen, has, stunned)
		if freezeStarted then
			track.freezes = track.freezes + 1
			if #track.freezeAt < 12 then
				track.freezeAt[#track.freezeAt + 1] = string.format("%.1f", now - track.at)
			end
			if track.urnAt ~= nil then
				track.afterUrn = track.afterUrn + 1
			end
			track.riseAt = now
		end
		if frozen then
			track.lastFrozenAt = now
		elseif track.riseAt ~= nil then
			X.SnapCloseFreeze(track)
		end
		track.frozen = frozen
		track.hpLast = target:GetHealth()
		local lastAttack = bot:GetLastAttackTime()
		if lastAttack ~= track.lastAttack then
			track.lastAttack = lastAttack
			if bot:GetAttackTarget() == target then
				track.ownHits = track.ownHits + 1
			end
		end
		if has and not track.seen then
			track.seen = true
			-- The laning mode's trade window (lane_trade_window.lua; maintainer, 2026-12-27: "yes agree for cold snap"):
			-- AttackUnit on the target until the debuff ends, no last hit or harass reset in between.
			if track.trade and Fu.IsValidHero(target) then
				bot._laneTrade = {
					target = target,
					untilTime = track.at + (track.duration or 0) + PlayRules.SNAP_END_SLACK,
					modifier = modifierColdSnap,
					chase = track.chase,
					src = "invoker-snap-" .. track.src,
				}
			end
		end
	end
	local why = PlayRules.SnapEnd({
		now = now,
		at = track.at,
		seenAt = track.seenAt,
		lastTick = track.lastTick,
		duration = track.duration,
		alive = alive,
		seen = track.seen,
		has = has,
	})
	track.lastTick = now
	if why == nil then
		return
	end
	if track.riseAt ~= nil then
		X.SnapCloseFreeze(track)
	end
	snap.track = nil
	bot._invokerSnap = nil
	local trade = bot._laneTrade
	if type(trade) == "table" and trade.openedAt == nil and trade.target == target then
		-- The laning Think never ran for it (another mode held the bot): no window lines for a trade that did not run.
		bot._laneTrade = nil
	end
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker snap act=end src=%s target=%s dur=%.1f freezes=%d ownHits=%d hpLost=%.0f why=%s gap=%.1f long=%d freezeAt=%s urnAt=%s afterUrn=%d",
			now,
			track.src,
			track.name,
			PlayRules.SnapDuration(track.seenAt or track.at, track.lastHasAt, track.duration),
			track.freezes,
			track.ownHits,
			track.hp0 - track.hpLast,
			why,
			track.maxGap,
			track.long,
			#track.freezeAt > 0 and table.concat(track.freezeAt, ",") or "-",
			track.urnAt ~= nil and string.format("%.1f", track.urnAt - track.at) or "-",
			track.afterUrn
		)
	)
end
-- A freeze span closes (the stun read off, or the tracker ends): one seen on for longer than one freeze counts in long=
-- (another stun inside the snap, so freezes= may read one high).
function X.SnapCloseFreeze(track)
	if
		PlayRules.SnapLongStun(
			track.riseAt,
			track.lastFrozenAt or track.riseAt,
			GameValues.Get("invoker_cold_snap", "freeze_duration")
		)
	then
		track.long = track.long + 1
	end
	track.riseAt = nil
	track.lastFrozenAt = nil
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
-- Every think, before the early return for an order in flight: the values line, the Ghost Walk cast effect, the Cold
-- Snap in flight, the Wex orbs' effect.
function X.TickEffects()
	X.LogValues()
	X.GhostWalkEffect()
	X.SnapTick()
	X.LogEscapeEffect()
	X.LogIdleOrbEffect()
end
-- Invoker's orb-keyed values (#592 round 3): the generated table at the orb's level (tools/game-values.js
-- MANIFEST.ability.keys, from npc_dota_hero_invoker.txt). The bot API reads them at level 1 (live game on test/next
-- 089efa0: enemySlow=-20 at quas=2 and quas=3). An untrained orb reads level 1.
function X.OrbValue(abilityName, key, orb)
	return GameValues.Get(abilityName, key, math.max(1, orb:GetLevel()))
end
-- Ghost Walk's own speed change (Wex) and the slow on enemies in its aura (Quas), percent.
function X.GhostWalkSlows()
	return X.OrbValue("invoker_ghost_walk", "self_slow", wexAbility),
		X.OrbValue("invoker_ghost_walk", "enemy_slow", quasAbility)
end
function X.SunStrikeDamage()
	return X.OrbValue("invoker_sun_strike", "damage", exortAbility) or 0
end
function X.TornadoLift()
	return X.OrbValue("invoker_tornado", "lift_duration", quasAbility) or 0
end
-- Cold Snap's duration, freeze cooldown and freeze damage at his Quas level.
function X.SnapValues()
	return X.OrbValue("invoker_cold_snap", "duration", quasAbility) or 0,
		X.OrbValue("invoker_cold_snap", "freeze_cooldown", quasAbility) or 1,
		X.OrbValue("invoker_cold_snap", "freeze_damage", quasAbility) or 0
end
-- [SHy-INVOKER] values line, once per orb level change: the table's values next to the API's reads (whether the API
-- follows the levelkey).
function X.LogValues()
	local q, w, e = quasAbility:GetLevel(), wexAbility:GetLevel(), exortAbility:GetLevel()
	local key = q * 100 + w * 10 + e
	if snap.values == key then
		return
	end
	snap.values = key
	local snapDur = X.SnapValues()
	local selfSlow, enemySlow = X.GhostWalkSlows()
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker values q=%d w=%d e=%d snapDur=%s apiSnapDur=%s selfSlow=%s apiSelfSlow=%s enemySlow=%s apiEnemySlow=%s ssDmg=%s apiSsDmg=%s",
			DotaTime(),
			q,
			w,
			e,
			tostring(snapDur),
			tostring(coldSnapAbility:GetSpecialValueFloat("duration")),
			tostring(selfSlow),
			tostring(ghostWalkAbility:GetSpecialValueFloat("self_slow")),
			tostring(enemySlow),
			tostring(ghostWalkAbility:GetSpecialValueFloat("enemy_slow")),
			tostring(X.SunStrikeDamage()),
			tostring(sunstrikeAbility:GetSpecialValueInt("damage"))
		)
	)
end
-- Ghost Walk is on him: its modifier, or invisible within its duration of a cast this file saw (the modifier read is
-- in doubt: no ghost-walk-on line after the t=371 cast on test/next 089efa0). Dust of Appearance cancels it.
function X.IsGhostWalking()
	return X.GhostWalkRaw() and X.RevealedBy() == nil
end
-- In Ghost Walk, revealed or not.
function X.GhostWalkRaw()
	if bot:HasModifier(modifierGhostWalkSelf) then
		return true
	end
	local duration = GameValues.Get("invoker_ghost_walk", "duration") or 0
	return gw.castAt ~= nil and DotaTime() - gw.castAt <= duration and bot:IsInvisible()
end
-- What reveals him: Dust of Appearance (modifier_item_dustofappearance) or true sight from a Sentry, a Gem or a tower
-- (modifier_truesight); the names are the game's tooltip keys (resource/localization/abilities_english.txt,
-- DOTA_Tooltip_modifier_item_dustofappearance and DOTA_Tooltip_modifier_truesight, 2026-12-11). Whether the bot API
-- shows modifier_truesight on the bot itself is unverified. Returns the name or nil.
function X.RevealedBy()
	if bot:HasModifier("modifier_item_dustofappearance") then
		return "dust"
	end
	if bot:HasModifier("modifier_truesight") then
		return "truesight"
	end
	return nil
end
-- The invisible hold (maintainer, 2026-12-27: "don't cast anything when invisible, unless dusted"): in Ghost Walk and
-- not revealed, no spell, no item and no Invoke (the escape, the hunt and any walk alike); the hero file still presses
-- Wex orbs on a run. [SHy-INVOKER] invis-hold act=hold|revealed spell= why= at most once per 3 s per act.
local invisHoldLogAt = { hold = -100, revealed = -100 }
function X.InvisHold()
	if not X.GhostWalkRaw() then
		return false
	end
	local revealed = X.RevealedBy()
	local act = revealed ~= nil and "revealed" or "hold"
	local now = DotaTime()
	if now - invisHoldLogAt[act] >= 3 then
		invisHoldLogAt[act] = now
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker invis-hold act=%s spell=%s+%s why=%s mode=%s",
				now,
				act,
				tostring(X.SlotKey(3)),
				tostring(X.SlotKey(4)),
				revealed or (X.HuntWalking() and "hunt" or isRunning and "running" or "walk"),
				tostring(bot:GetActiveMode())
			)
		)
	end
	return revealed == nil
end
-- For ability_item_usage_generic.lua: true while the hold is on, so no item is used this frame either.
function X.HoldCasts()
	return X.GhostWalkRaw() and X.RevealedBy() == nil
end
-- A Ghost Walk order (src: escape, lane, legacy-*, hunt): the cast that follows is named after it.
function X.NoteGhostWalkOrder(src)
	gw.orderSrc, gw.orderAt = src, DotaTime()
end
-- The Ghost Walk cast as the game shows it: the cooldown's rising edge is the cast, whatever ordered it. Then
-- act=ghost-walk-on (modifier or invisible within 1 s, mod= / invis= say which read it), act=ghost-walk-lost (neither),
-- and act=ghost-walk-end when it ends before its duration (after=, attackAgo=: an attack breaks it; the maintainer's
-- "6:20 invoker ghost walk then appear").
function X.GhostWalkEffect()
	local now = DotaTime()
	local cd = ghostWalkAbility:GetCooldownTimeRemaining() or 0
	if cd > gw.cdWas + 1 then
		gw.castAt, gw.seen = now, false
		gw.src = now - gw.orderAt <= 5 and gw.orderSrc or "other"
	end
	gw.cdWas = cd
	if gw.castAt == nil then
		return
	end
	local mod, invis = bot:HasModifier(modifierGhostWalkSelf), bot:IsInvisible()
	local extra = string.format(
		"src=%s mod=%s invis=%s after=%.1f attackAgo=%.1f",
		gw.src,
		tostring(mod),
		tostring(invis),
		now - gw.castAt,
		GameTime() - (bot:GetLastAttackTime() or -100)
	)
	if not gw.seen then
		if mod or invis then
			gw.seen = true
			X.LogEscape("ghost-walk-on", mod and "modifier" or "invisible", nil, nil, extra)
		elseif now - gw.castAt > 1 then
			gw.castAt = nil
			X.LogEscape("ghost-walk-lost", "no-modifier", nil, nil, extra)
		end
	elseif not mod and not invis then
		gw.castAt = nil
		X.LogEscape("ghost-walk-end", "visible", nil, nil, extra)
	elseif now - gw.castAt > (GameValues.Get("invoker_ghost_walk", "duration") or 0) + 1 then
		gw.castAt = nil
	end
end
-- The Wex orbs' effect: act=wex-on when all three orbs are Wex within 3 s of a push, act=wex-lost when not (a later
-- order, such as a cast's Action_ClearActions, can wipe what was pushed).
function X.LogEscapeEffect()
	local now = DotaTime()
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
-- The idle orbs' effect, one line per press (presses come only when the wanted orb changes):
-- [SHy-INVOKER] t= invoker idle-orbs orb= why= landed=yes|no dt= tries= action= (action: the order the first presses
-- went in front of, BOT_ACTION_TYPE_*; tries: presses of that orb). landed=yes when all three orbs are the pressed one
-- within 2 s of the first press.
function X.LogIdleOrbEffect()
	if idleOrbPending == nil then
		return
	end
	local now = DotaTime()
	local dt = now - idleOrbPending.at
	local landed = bot:HasModifier("modifier_invoker_" .. idleOrbPending.orb .. "_instance")
	for _, orb in ipairs({ "quas", "wex", "exort" }) do
		if orb ~= idleOrbPending.orb and bot:HasModifier("modifier_invoker_" .. orb .. "_instance") then
			landed = false
		end
	end
	if landed or dt > 2 then
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker idle-orbs orb=%s why=%s landed=%s dt=%.1f tries=%d action=%s",
				now,
				idleOrbPending.orb,
				idleOrbPending.why,
				landed and "yes" or "no",
				dt,
				idleOrbPending.tries,
				tostring(idleOrbPending.action)
			)
		)
		idleOrbPending = nil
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
-- [SHy-INVOKER] escape line, at most once per 3 s per act. selfSlow / enemySlow: the table's values at his orb levels;
-- laning= and over= (the lane rule's gap: the closest hitter's distance minus its reach) and extra at the end.
function X.LogEscape(act, why, chaser, dist, extra)
	local now = DotaTime()
	if now - (lastEscapeLogTime[act] or -100) < 3 then
		return
	end
	lastEscapeLogTime[act] = now
	local chaserName = "-"
	if chaser ~= nil then
		chaserName = string.gsub(chaser:GetUnitName(), "npc_dota_hero_", "")
	end
	local selfSlow, enemySlow = X.GhostWalkSlows()
	print(
		string.format(
			"[SHy-INVOKER] t=%.0f invoker escape act=%s why=%s hp=%.2f enemies=%d allies=%d chaser=%s dist=%.0f wex=%d quas=%d selfSlow=%s enemySlow=%s mode=%s desire=%.2f laning=%s over=%s %s",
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
			tostring(selfSlow),
			tostring(enemySlow),
			tostring(bot:GetActiveMode()),
			bot:GetActiveModeDesire() or -1,
			tostring(isLaningPhase == true),
			gw.over ~= nil and string.format("%.0f", gw.over) or "-",
			extra or ""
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
-- Enemy heroes that hit him in the last EscapeRules.HIT_SECS ({ dist, range }) and the count within the lane gank radius,
-- for EscapeRules.LaneGhostWalk.
function X.LaneGhostWalkFacts()
	local hitters, near = {}, 0
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if dist <= EscapeRules.LANE_GANK_RADIUS then
				near = near + 1
			end
			if bot:WasRecentlyDamagedByHero(enemyHero, EscapeRules.HIT_SECS) then
				hitters[#hitters + 1] = { dist = dist, range = enemyHero:GetAttackRange() }
			end
		end
	end
	return {
		hp = hpRatio,
		enemiesNear = near,
		hitters = hitters,
		selfSlow = (X.GhostWalkSlows()),
		aura = GameValues.Get("invoker_ghost_walk", "area_of_effect"),
	}
end
-- The older Ghost Walk triggers (kept from before #593): a retreat with a hero chasing or in reach, a stun projectile,
-- or outnumbered by heroes his level. Returns the trigger's name or nil.
function X.LegacyGhostWalkTrigger()
	if isRetreating or hpRatio <= 0.4 and #nearbyEnemies >= #nearbyAllies then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and (Fu.IsChasingTarget(enemyHero, bot) or GetUnitToUnitDistance(enemyHero, bot) < enemyHero:GetAttackRange() + 100)
				and (isLaningPhase and bot:WasRecentlyDamagedByAnyHero(2) and hpRatio < 0.7 or not isLaningPhase)
				and not isAttacking
			then
				return "legacy-retreat"
			end
		end
	end
	if Fu.IsStunProjectileIncoming(bot, 1200) then
		return "legacy-stun"
	end
	if
		#nearbyEnemies >= 2
		and #nearbyEnemies > #nearbyAllies
		and Fu.IsValidHero(nearbyEnemies[1])
		and nearbyEnemies[1]:GetLevel() >= bot:GetLevel() - 2
	then
		return "legacy-outnumbered"
	end
	return nil
end
function X.ConsiderGhostWalk()
	-- Escape (live game on test/next 1207f6c, 50:30): running, or hurt and outnumbered, and an enemy hero within 1200
	-- hit him in the last 2 s. An attack swing no longer stops it (EscapeRules.EscapeGhostWalk). In the laning stage
	-- EscapeRules.LaneGhostWalk decides (#592 round 3).
	local laneFacts = nil
	if (isRetreatOrLeave or hpRatio <= EscapeRules.HURT_HP) and not X.IsGhostWalking() then
		local chaser, chaserDist = X.GetEscapeChaser(true)
		if chaser ~= nil then
			local selfSlow, enemySlow = X.GhostWalkSlows()
			laneFacts = isLaningPhase and X.LaneGhostWalkFacts() or nil
			local go, why, over = EscapeRules.EscapeGhostWalk({
				running = isRetreatOrLeave,
				hp = hpRatio,
				outnumbered = #nearbyEnemies >= #nearbyAllies,
				hitDist = chaserDist,
				laning = isLaningPhase,
				lane = laneFacts,
				selfSlow = selfSlow,
				enemySlow = enemySlow,
			})
			gw.over = over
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
					X.NoteGhostWalkOrder(isLaningPhase and "lane" or "escape")
					return BOT_ACTION_DESIRE_HIGH
				end
			elseif why == "self-slow" or why == "lane-safe" then
				X.LogEscape("ghost-walk-skip", why, chaser, chaserDist)
			end
		end
	end
	if not X.CanAbilityPossiblyBeCasted(ghostWalkAbility) or X.IsGhostWalking() then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local trigger = X.LegacyGhostWalkTrigger()
	if trigger == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	if isLaningPhase then
		-- The older triggers had no HP or laning gate (a stun projectile, two heroes near): the lane rule decides.
		local go, why, over = EscapeRules.LaneGhostWalk(laneFacts or X.LaneGhostWalkFacts())
		gw.over = over
		local chaser, chaserDist = X.GetEscapeChaser(false)
		if not go then
			X.LogEscape("ghost-walk-skip", why, chaser, chaserDist, "trigger=" .. trigger)
			return BOT_ACTION_DESIRE_NONE
		end
		X.LogEscape("ghost-walk", why, chaser, chaserDist, "trigger=" .. trigger)
	end
	X.NoteGhostWalkOrder(trigger)
	return BOT_ACTION_DESIRE_HIGH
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
	local invisible = X.IsGhostWalking()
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
				X.NoteGhostWalkOrder("hunt")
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
	local selfSlow = X.GhostWalkSlows()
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
		X.NoteGhostWalkOrder("hunt")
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
-- A hunt walk under Ghost Walk is on (for the invis-hold line).
function X.HuntWalking()
	return hunt.castAt ~= nil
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
			tostring((X.GhostWalkSlows())),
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
	-- In the laning stage (#592 round 3): on himself after his own Cold Snap when he lands two hits or more in it and
	-- Exort or Wex is 3 (X.SnapAlacrity), and on a creep swing only with 70% mana or more.
	if isLaningPhase and Fu.IsLaning(bot) and X.SnapAlacrity() then
		return BOT_ACTION_DESIRE_HIGH, bot
	end
	if Fu.IsLaning(bot) and bot:GetMana() - alacrityAbility:GetManaCost() >= laningManaReserve then
		local nearbyLaneCreeps = bot:GetNearbyLaneCreeps(700, true)
		if
			nearbyLaneCreeps ~= nil
			and #nearbyLaneCreeps >= 2
			and isAttacking
			and (not isLaningPhase or mpRatio >= PlayRules.LANE_SWING_MANA)
		then
			return BOT_ACTION_DESIRE_HIGH, bot
		end
		if isLaningPhase then
			return BOT_ACTION_DESIRE_NONE, nil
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
	local travelDistance = X.OrbValue("invoker_chaos_meteor", "travel_distance", wexAbility)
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
	local damage = X.SunStrikeDamage()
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
	local damage = X.SunStrikeDamage()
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
			-- Not in the laning stage: there Sun Strike is a finisher only (the kill branch above; #592 round 3).
			if
				not isLaningPhase
				and #Fu.GetHeroesNearLocation(false, enemyHero:GetLocation(), 600) >= 1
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
-- Forge Spirit in the laning stage (#592 round 3): the trade opener (no spirit alive, his lane enemy within
-- PlayRules.FORGE_OPEN_RANGE and not under her tower, HP at least PlayRules.STANDBY_LANE_HP, Cold Snap castable and
-- mana for both spells plus the snap's reserve), then the Cold Snap counts the spirits. A creep swing only with
-- PlayRules.LANE_SWING_MANA mana or more and the old 280 kept. [SHy-INVOKER] forge act=open target= dist= mana=.
function X.LaneForgeSpirit()
	local target = nearbyEnemies ~= nil and nearbyEnemies[1] or nil
	if
		Fu.IsValidHero(target)
		and not Fu.IsSuspiciousIllusion(target)
		and #X.LiveSpirits() == 0
		and GetUnitToUnitDistance(bot, target) <= PlayRules.FORGE_OPEN_RANGE
		and hpRatio >= PlayRules.STANDBY_LANE_HP
		and not X.IsLastHitting()
		-- Both on the slots (the standby pair): an opener that needs an Invoke would wait on its cooldown every think,
		-- starve the spells below it and push Cold Snap off.
		and X.IsAbilityAvailableOnSlots(forgeSpiritAbility)
		and X.IsAbilityAvailableOnSlots(coldSnapAbility)
		and X.CanAbilityPossiblyBeCasted(coldSnapAbility)
		and TowerReach.HeroAttackBlocked(bot, target, bot:GetAttackRange()) ~= true
		and bot:GetMana()
			>= forgeSpiritAbility:GetManaCost() + coldSnapAbility:GetManaCost() + PlayRules.SnapReserve(
				wexAbility:IsTrained(),
				ghostWalkAbility:GetManaCost(),
				coldSnapAbility:GetManaCost()
			)
	then
		if DotaTime() - (snap.forgeLogAt or -100) < 5 then
			return true
		end
		snap.forgeLogAt = DotaTime()
		print(
			string.format(
				"[SHy-INVOKER] t=%.0f invoker forge act=open target=%s dist=%.0f mana=%.0f",
				DotaTime(),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				GetUnitToUnitDistance(bot, target),
				bot:GetMana()
			)
		)
		return true
	end
	return isAttacking
		and mpRatio >= PlayRules.LANE_SWING_MANA
		and bot:GetMana() - forgeSpiritAbility:GetManaCost() >= laningManaReserve
		and X.OnSlotOrInvokable(forgeSpiritAbility)
end
-- On a slot, or Invoke ready to put it there: a lane rule that returns a desire for a spell he cannot reach would hold
-- every think while Invoke cools down.
function X.OnSlotOrInvokable(ability)
	return X.IsAbilityAvailableOnSlots(ability) or invokeAbility:IsFullyCastable()
end
-- Alacrity on himself inside his own lane Cold Snap: the snap is on its target, the count gave him two hits or more,
-- Exort or Wex is 3 or more, and the snap's mana reserve stays.
function X.SnapAlacrity()
	local track, plan = snap.track, snap.plan
	if track == nil or not track.seen or X.SnappedTarget() == nil then
		return false
	end
	local eval = plan ~= nil and plan.target == track.target and plan.eval or nil
	if eval == nil or (eval.own or 0) < PlayRules.ALACRITY_MIN_OWN_HITS then
		return false
	end
	if
		math.max(exortAbility:GetLevel(), wexAbility:GetLevel()) < PlayRules.ALACRITY_ORB_LEVEL
		or not X.OnSlotOrInvokable(alacrityAbility)
	then
		return false
	end
	return bot:GetMana() - alacrityAbility:GetManaCost()
		>= PlayRules.SnapReserve(wexAbility:IsTrained(), ghostWalkAbility:GetManaCost(), coldSnapAbility:GetManaCost())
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
	if isLaningPhase and Fu.IsLaning(bot) then
		-- #592 round 3: the trade opener, and a creep swing only with mana to spare (X.LaneForgeSpirit).
		if X.LaneForgeSpirit() then
			return BOT_ACTION_DESIRE_HIGH
		end
	elseif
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
	local damage = X.OrbValue("invoker_deafening_blast", "damage", exortAbility)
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
