-- Bex & Bogg (#406, new in client 7029, 2026-12-11): skill build, item build, and ability use for this hero.
-- Game data: client 7029 scripts/npc/heroes/npc_dota_hero_bex.txt (local/game-data/2026-12-11) and the Valve datafeed
-- (https://www.dota2.com/datafeed/herodata?language=english&hero_id=150, read 2026-12-12). The decisions that need no
-- bot API are in bots/lib/systems/bex_rules.lua (tests/test_bex.lua). What the files cannot settle is marked
-- "unverified" and kept conservative; every cast decision prints a throttled [SHy-BEX] line so a game shows it.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local BexRules = require(GetScriptDirectory() .. "/lib/systems/bex_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
-- Maintainer trial (2026-12-12, #406): mid is her main role. "bex is more suitable for mid i think. 3rd skill is
-- channeling and damaging area in her direction ... it is the main damage dealer." The draft gives her pos 2 first
-- (hero_pos_weights.lua); pos 4 and 5 keep the support builds below.
local isCore = sRole == "pos_1" or sRole == "pos_2" or sRole == "pos_3"
-- Talents (Ability10-17 of the game file, two per tier): level 10 Cosmic Horrors cooldown -2 or Eldritch Grasp radius
-- +50; level 15 Cosmic Horror health +175 or The Howling Mass cooldown -15; level 20 Madness magic resistance -0.2%
-- per stack or Engorge barrier per hero; level 25 Cosmic Horror haste or Madness duration +1s. Fu.Skill.GetTalentBuild
-- takes a tier's first talent (in slot order) for { 0, 10 } and its second for { 10, 0 }. No match data for the hero
-- yet. Support: Horrors cooldown, Mass cooldown, Madness resistance, Madness duration. Mid (trial): Grasp radius at 10
-- instead (tentacle_range and latch_range +50: the Grasp-Horrors-Shriek combo catches more heroes), the rest the same
-- (the Madness magic-resistance talent feeds Shriek's magic damage).
local tTalentTreeList = { ["t25"] = { 10, 0 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } }
if isCore then
	tTalentTreeList["t10"] = { 10, 0 }
end
-- Support: Cosmic Horrors first (root_duration 1.0 / 1.5 / 2.0 / 2.5 and impact_damage 50-125 grow, AbilityCooldown 16
-- flat), Eldritch Grasp second (AbilityCooldown 26 / 22 / 18 / 14), one point of Shriek early, the ultimate at 6 / 12 /
-- 18. Mid (trial): Shriek maxed first (damage_per_second_tooltip 50 / 100 / 150 / 200 for AbilityChannelTime 4.0, the
-- damage dealer), one point each of Cosmic Horrors (level 1) and Eldritch Grasp (level 3) for the combo, then Horrors
-- (the root grows), then Grasp.
local tAllAbilityBuildList = { { 1, 2, 1, 3, 1, 6, 1, 2, 2, 2, 6, 3, 3, 3, 6 } }
if isCore then
	tAllAbilityBuildList = { { 1, 3, 2, 3, 3, 6, 3, 1, 1, 1, 6, 2, 2, 2, 6 } }
end
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sRoleItemsBuyList = {}
-- No match data for a hero this new (Stratz / Dotabuff had none on 2026-12-12): a hand list for a support caster with
-- point spells, built like the pos 4/5 lists of Warlock and Lion. Aether Lens for the 700 range of Eldritch Grasp and
-- the 900 of Cosmic Horrors; the Scepter grants Tendril from Beyond (IsGrantedByScepter), the Shard makes Cosmic Horrors
-- split and The Howling Mass release horrors (HasShardUpgrade).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_magic_wand",
	"item_arcane_boots",
	"item_glimmer_cape",
	"item_aether_lens",
	"item_force_staff",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_ultimate_scepter_2",
	"item_sheepstick",
	"item_moon_shard",
}
sRoleItemsBuyList["pos_5"] = {
	"item_tango",
	"item_blood_grenade",
	"item_magic_stick",
	"item_branches",
	"item_clarity",
	"item_magic_wand",
	"item_arcane_boots",
	"item_glimmer_cape",
	"item_aether_lens",
	"item_force_staff",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_ultimate_scepter_2",
	"item_lotus_orb",
	"item_moon_shard",
}
-- Mid (maintainer trial, 2026-12-12): a channel caster that stands still and disarmed for 4s (Shriek), built like the
-- pos 2 casters Lina and Pugna. Stratz and Dotabuff had no Bex data on 2026-12-12, so this is a hand list. Null
-- Talisman and Bottle for the lane; Arcane Boots and Kaya for the mana of three spells in a row (the combo costs 270 to
-- 390); Black King Bar so a stun does not break the channel; Blink to start the combo from the fog; Shard and Scepter as for the supports;
-- Octarine Core for the cooldowns of the three spells.
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_circlet",
	"item_mantle",
	"item_null_talisman",
	"item_bottle",
	"item_magic_wand",
	"item_arcane_boots",
	"item_kaya",
	"item_black_king_bar",
	"item_blink",
	"item_aghanims_shard",
	"item_ultimate_scepter",
	"item_octarine_core",
	"item_ultimate_scepter_2",
	"item_moon_shard",
}
-- A safe or off lane slot (a forced test pick) gets the mid list.
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_2"]
sRoleItemsBuyList["pos_3"] = sRoleItemsBuyList["pos_2"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_priest" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
X["bDefaultItem"] = true
-- Cosmic Horrors and the Tendril are uncontrollable (minion_lib CantBeControlled leaves them alone).
function X.MinionThink(minion)
	Minion.MinionThink(minion)
end
local cosmicHorrorsAbility = SafeAbility(bot:GetAbilityByName("bex_cosmic_horrors"), "bex_cosmic_horrors", "bex")
local eldritchGraspAbility = SafeAbility(bot:GetAbilityByName("bex_eldritch_grasp"), "bex_eldritch_grasp", "bex")
local shriekAbility = SafeAbility(bot:GetAbilityByName("bex_shriek"), "bex_shriek", "bex")
local shriekStopAbility = SafeAbility(bot:GetAbilityByName("bex_shriek_stop"), "bex_shriek_stop", "bex")
local howlingMassAbility = SafeAbility(bot:GetAbilityByName("bex_howling_mass"), "bex_howling_mass", "bex")
-- Engorge is The Howling Mass's sub-ability and Tendril comes with the Scepter: both are hidden until then
-- (Fu.CanCastAbility checks IsHidden).
local engorgeAbility = SafeAbility(bot:GetAbilityByName("bex_engorge"), "bex_engorge", "bex")
local tendrilAbility = SafeAbility(bot:GetAbilityByName("bex_tendril"), "bex_tendril", "bex")
-- Modifier names from abilities_english.txt (DOTA_Tooltip_modifier_bex_howling_mass): Bex while The Howling Mass is up.
local MASS_MODIFIER = "modifier_bex_howling_mass"
local cosmicHorrorsDesire, cosmicHorrorsLocation, cosmicHorrorsWhy
local eldritchGraspDesire, eldritchGraspTarget
local shriekDesire, shriekLocation, shriekWhy
local howlingMassDesire, howlingMassWhy
local engorgeDesire, engorgeWhy
local tendrilDesire, tendrilLocation
local context
local hpRatio
local botTarget
local nearbyEnemies, nearbyAllies
local aetherRange = 0
-- Shriek channel (bot._bexShriek) and Howling Mass (bot._bexMass) state and the log throttle live on the bot: one Lua
-- state for every bot.
bot._bexLogAt = bot._bexLogAt or {}

-- [SHy-BEX] t= bex <what> ...: at most one line per key every `gap` seconds.
function X.Log(key, gap, what, ...)
	local now = DotaTime()
	if now < (bot._bexLogAt[key] or -999) then
		return
	end
	bot._bexLogAt[key] = now + gap
	local ok, text = pcall(string.format, what, ...)
	pcall(print, string.format("[SHy-BEX] t=%.0f %s %s", now, "bex", ok and text or what))
end

local function Short(unit)
	if unit == nil then
		return "none"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- Enemy heroes a spell can hit: valid, real, visible, not spell immune (every Bex spell is SPELL_IMMUNITY_ENEMIES_NO).
local function Hittable(enemy)
	return Fu.IsValidHero(enemy) and Fu.CanCastOnNonMagicImmune(enemy) and not Fu.IsSuspiciousIllusion(enemy)
end

local function HittableHeroesNear(location, radius)
	local heroes = {}
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(location, radius) or {}) do
		if Hittable(enemy) then
			heroes[#heroes + 1] = enemy
		end
	end
	return heroes
end

function X.SkillsComplement()
	X.TrackShriek()
	X.TrackMass()
	X.CheckGraspSelfProbe()
	if bot:IsChanneling() then
		-- Fu.CanNotUseAbility is true for the whole channel, so the stop is checked first (as Keeper's Illuminate End).
		X.ConsiderShriekStop()
		return
	end
	if Fu.CanNotUseAbility(bot) or bot:IsInvisible() then
		return
	end
	context = AbilityContext.Build(bot)
	aetherRange = context.aetherRange
	hpRatio = context.hp
	botTarget = context.target
	nearbyEnemies = context.enemies
	nearbyAllies = context.allies
	howlingMassDesire, howlingMassWhy = X.ConsiderHowlingMass()
	if howlingMassDesire > 0 then
		X.Log("mass", 5, "howling-mass why=%s heroes=%d hp=%.2f", howlingMassWhy, #nearbyEnemies, hpRatio)
		bot._bexMass = { start = DotaTime(), loc = bot:GetLocation(), why = howlingMassWhy }
		bot:Action_UseAbility(howlingMassAbility)
		return
	end
	engorgeDesire, engorgeWhy = X.ConsiderEngorge()
	if engorgeDesire > 0 then
		X.Log("engorge", 3, "engorge why=%s", engorgeWhy)
		bot:Action_UseAbility(engorgeAbility)
		return
	end
	cosmicHorrorsDesire, cosmicHorrorsLocation, cosmicHorrorsWhy = X.ConsiderCosmicHorrors()
	if cosmicHorrorsDesire > 0 then
		X.Log(
			"horrors",
			3,
			"cosmic-horrors why=%s heroes=%d dist=%.0f",
			cosmicHorrorsWhy,
			#HittableHeroesNear(cosmicHorrorsLocation, 275),
			GetUnitToLocationDistance(bot, cosmicHorrorsLocation)
		)
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(cosmicHorrorsAbility, cosmicHorrorsLocation)
		return
	end
	eldritchGraspDesire, eldritchGraspTarget = X.ConsiderEldritchGrasp()
	if eldritchGraspDesire > 0 then
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnEntity(eldritchGraspAbility, eldritchGraspTarget)
		return
	end
	tendrilDesire, tendrilLocation = X.ConsiderTendril()
	if tendrilDesire > 0 then
		X.Log("tendril", 5, "tendril dist=%.0f", GetUnitToLocationDistance(bot, tendrilLocation))
		Fu.SetQueuePtToINT(bot, true)
		bot:ActionQueue_UseAbilityOnLocation(tendrilAbility, tendrilLocation)
		return
	end
	shriekDesire, shriekLocation, shriekWhy = X.ConsiderShriek()
	if shriekDesire > 0 then
		X.CastShriek(shriekLocation, shriekWhy)
		return
	end
end

-- Cosmic Horrors (bex_cosmic_horrors): POINT | AOE, AbilityCastRange 900, AbilityCastPoint 0.3, projectile_travel_time
-- 0.75, impact_radius 275, root_duration 1.0-2.5, impact_damage 50-125 magical; a Cosmic Horror spawns for each enemy
-- hit and attacks it. The glob lands 1.05s after the order: the aim is where the target will be then.
function X.ConsiderCosmicHorrors()
	if not Fu.CanCastAbility(cosmicHorrorsAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local castRange = cosmicHorrorsAbility:GetCastRange() + aetherRange
	local radius = cosmicHorrorsAbility:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local delay = cosmicHorrorsAbility:GetCastPoint() + 0.75
	if context.isTeamFight then
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, delay, 0)
		if aoe.count >= 2 and #HittableHeroesNear(aoe.targetloc, radius) >= 2 then
			return BOT_ACTION_DESIRE_HIGH, aoe.targetloc, "group"
		end
	end
	if context.isEngaging and Hittable(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
		if not Fu.IsDisabled(botTarget) or Fu.GetRemainStunTime(botTarget) < delay then
			return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(botTarget, delay), "engage"
		end
	end
	if context.isRetreating and bot:WasRecentlyDamagedByAnyHero(2.0) then
		for _, enemy in pairs(nearbyEnemies) do
			if Hittable(enemy) and Fu.IsInRange(bot, enemy, math.min(castRange, 700)) and not Fu.IsDisabled(enemy) then
				return BOT_ACTION_DESIRE_HIGH, Fu.GetCorrectLoc(enemy, delay), "retreat"
			end
		end
	end
	-- Lane harass: the damage, the root and a horror that hits the hero (madness_on_hit 4) are worth 90-150 mana only
	-- with mana to spare.
	if Fu.IsLaning(bot) and context.mp >= 0.65 then
		for _, enemy in pairs(nearbyEnemies) do
			if
				Hittable(enemy)
				and Fu.IsInRange(bot, enemy, castRange - 100)
				and enemy:GetAttackTarget() ~= nil
				and not Fu.IsDisabled(enemy)
			then
				return BOT_ACTION_DESIRE_MODERATE, Fu.GetCorrectLoc(enemy, delay), "lane"
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end

-- Eldritch Grasp (bex_eldritch_grasp): UNIT_TARGET | AOE on an ALLIED unit or building (AbilityUnitTargetTeam
-- DOTA_UNIT_TARGET_TEAM_FRIENDLY), AbilityCastRange 700, AbilityCastPoint 0.0; enemies within tentacle_range 425-575 of
-- that ally are slowed (slow_pct 25-40) and after duration 3.0 pulled to it (pull_damage 60-150). Whether Bex can cast
-- it on herself is unverified: the first self cast is a probe (X.CheckGraspSelfProbe), and no Grasp goes out while it
-- is open, so the cooldown 1.5s later belongs to that cast.
function X.ConsiderEldritchGrasp()
	if not Fu.CanCastAbility(eldritchGraspAbility) or bot._bexGraspSelfAt ~= nil then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = eldritchGraspAbility:GetCastRange() + aetherRange
	local tentacleRange = eldritchGraspAbility:GetSpecialValueInt("tentacle_range")
	if tentacleRange <= 0 then
		tentacleRange = 425
	end
	local fighting = context.isEngaging or context.isTeamFight
	local best, bestScore, bestKind, bestHeroes = nil, 0, nil, 0
	local function consider(unit, kind)
		local heroes = HittableHeroesNear(unit:GetLocation(), tentacleRange)
		local targetIn = false
		for _, enemy in ipairs(heroes) do
			if enemy == botTarget then
				targetIn = true
			end
		end
		local score = BexRules.GraspScore({
			kind = kind,
			heroes = #heroes,
			targetIn = targetIn,
			allyHp = Fu.GetHP(unit),
			allyRetreating = kind == "hero" and Fu.IsRetreating(unit),
		})
		if score > bestScore then
			best, bestScore, bestKind, bestHeroes = unit, score, kind, #heroes
		end
	end
	-- An allied tower: enemies near it are pulled under its fire, in a fight or not.
	for _, tower in pairs(bot:GetNearbyTowers(castRange, false) or {}) do
		if Fu.IsValidBuilding(tower) then
			consider(tower, "tower")
		end
	end
	if fighting then
		for _, ally in pairs(nearbyAllies) do
			if
				ally ~= bot
				and Fu.IsValidHero(ally)
				and not ally:IsIllusion()
				and Fu.IsInRange(bot, ally, castRange)
			then
				consider(ally, "hero")
			end
		end
		if best == nil then
			for _, creep in pairs(bot:GetNearbyLaneCreeps(castRange, false) or {}) do
				if Fu.IsValid(creep) then
					consider(creep, "creep")
				end
			end
		end
		if best == nil and not bot._bexGraspSelfRefused then
			consider(bot, "self")
		end
	end
	if best ~= nil then
		X.Log(
			"grasp",
			3,
			"eldritch-grasp anchor=%s kind=%s heroes=%d score=%d",
			Short(best),
			bestKind,
			bestHeroes,
			bestScore
		)
		if bestKind == "self" and not bot._bexGraspSelfOk then
			bot._bexGraspSelfAt = DotaTime()
		end
		return BOT_ACTION_DESIRE_HIGH, best
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- The self-cast probe, every think: 1.5s after the first self cast of Eldritch Grasp, a cooldown means the game took
-- it (self casts go on without a probe); no cooldown means it was refused (or something cancelled the order), and
-- Bex stops trying. Either answer is logged once as evidence for the open question.
function X.CheckGraspSelfProbe()
	local at = bot._bexGraspSelfAt
	if at == nil or DotaTime() - at < 1.5 then
		return
	end
	bot._bexGraspSelfAt = nil
	local cooldown = eldritchGraspAbility:GetCooldownTimeRemaining()
	if cooldown > 0 then
		bot._bexGraspSelfOk = true
		X.Log("grasp-self", 60, "grasp-self-ok cd=%.1f", cooldown)
	else
		bot._bexGraspSelfRefused = true
		X.Log("grasp-self", 60, "grasp-self-refused cd=0 (1.5s after a self cast)")
	end
end

-- Shriek of Shuggoth (bex_shriek): POINT | AOE channel, AbilityChannelTime 4.0, AbilityCastRange 1100, a cone of 20
-- projectiles 80 wide at Bex and 300 at the end; damage_per_second_tooltip 50 / 100 / 150 / 200 magical. Bex is disarmed
-- while channelling. In The Howling Mass it is No Target, radial_blast_radius 550 around her.
function X.ConsiderShriek()
	if not Fu.CanCastAbility(shriekAbility) then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if bot:HasModifier(MASS_MODIFIER) then
		local radius = shriekAbility:GetSpecialValueInt("radial_blast_radius")
		if radius <= 0 then
			radius = 550
		end
		if #HittableHeroesNear(bot:GetLocation(), radius - 50) >= 1 then
			return BOT_ACTION_DESIRE_HIGH, nil, "mass"
		end
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if context.isRetreating or hpRatio < 0.45 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	-- Not with two enemy heroes on top of her: she would stand still, disarmed, for 4s.
	if #HittableHeroesNear(bot:GetLocation(), 350) >= 2 and hpRatio < 0.7 then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	local length = math.min(shriekAbility:GetCastRange(), BexRules.SHRIEK_LENGTH)
	local origin = bot:GetLocation()
	local best, bestCount, targetIn = nil, 0, false
	for _, aim in pairs(nearbyEnemies) do
		if Hittable(aim) and Fu.IsInRange(bot, aim, length - 150) then
			local aimLoc = aim:GetLocation()
			local count, hasTarget = 0, false
			for _, enemy in pairs(nearbyEnemies) do
				if Hittable(enemy) then
					local loc = enemy:GetLocation()
					if BexRules.InCone(origin.x, origin.y, aimLoc.x, aimLoc.y, loc.x, loc.y, length, nil, nil, 30) then
						count = count + 1
						hasTarget = hasTarget or enemy == botTarget
					end
				end
			end
			if count > bestCount or count == bestCount and hasTarget and not targetIn then
				best, bestCount, targetIn = aimLoc, count, hasTarget
			end
		end
	end
	if best == nil then
		return BOT_ACTION_DESIRE_NONE, nil, nil
	end
	if context.isTeamFight and bestCount >= 2 then
		return BOT_ACTION_DESIRE_HIGH, best, "group"
	end
	-- One hero: only the fight target, and only one that cannot walk out of the cone at once (rooted, stunned, slowed by
	-- Eldritch Grasp) or is close.
	if context.isEngaging and targetIn and Hittable(botTarget) then
		if Fu.IsDisabled(botTarget) or botTarget:HasModifier("modifier_bex_eldritch_grasp_latch") then
			return BOT_ACTION_DESIRE_HIGH, best, "held"
		end
		if Fu.IsInRange(bot, botTarget, 600) then
			return BOT_ACTION_DESIRE_MODERATE, best, "close"
		end
	end
	return BOT_ACTION_DESIRE_NONE, nil, nil
end

-- In The Howling Mass Shriek is No Target (tooltip); whether the bot API's point order still works then is unverified,
-- so the order follows the ability's behavior at the time, or the Mass modifier.
function X.CastShriek(location, why)
	local behavior = shriekAbility:GetBehavior() or 0
	local noTarget = bit.band(behavior, DOTA_ABILITY_BEHAVIOR_NO_TARGET or 4) ~= 0 or bot:HasModifier(MASS_MODIFIER)
	X.Log(
		"shriek",
		4,
		"shriek-cast why=%s order=%s dist=%.0f hp=%.2f",
		why,
		noTarget and "no-target" or "point",
		location and GetUnitToLocationDistance(bot, location) or 0,
		hpRatio
	)
	bot._bexShriek = { start = DotaTime(), lastHit = DotaTime(), why = why, mass = noTarget, started = false }
	if noTarget or location == nil then
		bot:Action_UseAbility(shriekAbility)
	else
		bot:Action_UseAbilityOnLocation(shriekAbility, location)
	end
end

-- While channelling Shriek: the cone follows Bex's facing; stop it (bex_shriek_stop) when no enemy hero is in it for a
-- moment, or when she is low and being hit.
function X.ConsiderShriekStop()
	local state = bot._bexShriek
	local active = bot:GetCurrentActiveAbility()
	if state == nil or active == nil or active:GetName() ~= "bex_shriek" then
		return
	end
	state.started = true
	local now = DotaTime()
	local inMass = state.mass or bot:HasModifier(MASS_MODIFIER)
	local origin = bot:GetLocation()
	local facing = math.rad(bot:GetFacing())
	local aimX, aimY = origin.x + math.cos(facing) * 100, origin.y + math.sin(facing) * 100
	local count = 0
	for _, enemy in pairs(Fu.GetEnemiesNearLoc(origin, BexRules.SHRIEK_LENGTH + 100) or {}) do
		if Hittable(enemy) then
			local loc = enemy:GetLocation()
			if BexRules.InCone(origin.x, origin.y, aimX, aimY, loc.x, loc.y, nil, nil, nil, 30) then
				count = count + 1
			end
		end
	end
	if count > 0 then
		state.lastHit = now
	end
	state.maxHeroes = math.max(state.maxHeroes or 0, count)
	local stop, why = BexRules.ShriekStop({
		emptyFor = now - state.lastHit,
		hp = Fu.GetHP(bot),
		hurtByHero = bot:WasRecentlyDamagedByAnyHero(1.0),
		inMass = inMass,
	})
	if not stop then
		return
	end
	if not Fu.CanCastAbility(shriekStopAbility) then
		X.Log("shriek-stop-na", 20, "shriek-stop unavailable why=%s", why)
		return
	end
	state.stopWhy = why
	bot:Action_UseAbility(shriekStopAbility)
end

-- The end of a Shriek channel: how long it ran, the most heroes in the cone, and how it ended (stop / ended).
function X.TrackShriek()
	local state = bot._bexShriek
	if state == nil then
		return
	end
	local now = DotaTime()
	if bot:IsChanneling() then
		return
	end
	if not state.started and now - state.start < 1.0 then
		return
	end
	bot._bexShriek = nil
	if not state.started then
		X.Log("shriek-end", 1, "shriek-end secs=0 how=never-started why=%s", state.why)
		return
	end
	X.Log(
		"shriek-end",
		1,
		"shriek-end secs=%.1f heroesMax=%d how=%s why=%s",
		now - state.start,
		state.maxHeroes or 0,
		state.stopWhy or "ended",
		state.why
	)
end

-- The Howling Mass (bex_howling_mass): NO_TARGET ultimate, AbilityCastPoint 1.0, barrier shield_base 600-1800,
-- duration 12-14, damage_radius 250. Rules in BexRules.HowlingMass.
function X.ConsiderHowlingMass()
	if not Fu.CanCastAbility(howlingMassAbility) or bot:HasModifier(MASS_MODIFIER) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local heroesNear = #HittableHeroesNear(bot:GetLocation(), 600)
	local alliesNear = 0
	for _, ally in pairs(nearbyAllies) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and Fu.IsInRange(bot, ally, 1200) then
			alliesNear = alliesNear + 1
		end
	end
	local cast, why = BexRules.HowlingMass({
		heroesNear = heroesNear,
		alliesNear = alliesNear,
		hp = hpRatio,
		hurtByHero = bot:WasRecentlyDamagedByAnyHero(2.0),
		teamFight = context.isTeamFight,
		engaging = context.isEngaging,
		targetNear = Hittable(botTarget) and Fu.IsInRange(bot, botTarget, 400),
	})
	if cast then
		return BOT_ACTION_DESIRE_HIGH, why
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- Engorge (bex_engorge, only in The Howling Mass): NO_TARGET, radius 350, enemies swallowed for engorge_duration 2.0
-- and invulnerable meanwhile. Rules in BexRules.Engorge.
function X.ConsiderEngorge()
	if not Fu.CanCastAbility(engorgeAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local radius = engorgeAbility:GetSpecialValueInt("radius")
	if radius <= 0 then
		radius = 350
	end
	local heroes = HittableHeroesNear(bot:GetLocation(), radius - 25)
	local alliesNearThem = 0
	if #heroes == 1 then
		for _, ally in pairs(Fu.GetAlliesNearLoc(heroes[1]:GetLocation(), 800) or {}) do
			if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
				alliesNearThem = alliesNearThem + 1
			end
		end
	end
	local cast, why = BexRules.Engorge({ heroesIn = #heroes, alliesNearThem = alliesNearThem })
	if cast then
		return BOT_ACTION_DESIRE_HIGH, why
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- Tendril from Beyond (bex_tendril, Scepter): POINT, AbilityCastRange 900, AbilityDuration 22, attack_range 800, damage
-- 350 per slam on the enemy with the most Madness. Put between Bex and the fight.
function X.ConsiderTendril()
	if not Fu.CanCastAbility(tendrilAbility) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if not (context.isEngaging or context.isTeamFight) or not Hittable(botTarget) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local castRange = tendrilAbility:GetCastRange() + aetherRange
	if not Fu.IsInRange(bot, botTarget, castRange + 500) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local from, to = bot:GetLocation(), botTarget:GetLocation()
	local x, y = BexRules.TendrilPoint(from.x, from.y, to.x, to.y, castRange, 0.6)
	return BOT_ACTION_DESIRE_HIGH, Vector(x, y, from.z)
end

-- The Howling Mass: when it ends, how far Bex moved in it (does the bot steer the ball with move orders? unverified).
function X.TrackMass()
	local state = bot._bexMass
	if state == nil then
		return
	end
	if bot:HasModifier(MASS_MODIFIER) then
		state.up = true
		return
	end
	if not state.up and DotaTime() - state.start < 2.0 then
		return
	end
	bot._bexMass = nil
	if not state.up then
		-- The order went out but the Mass never came up (stunned in the 1.0s cast point, or the order was replaced).
		X.Log("mass-end", 1, "howling-mass-missed why=%s hp=%.2f", state.why, Fu.GetHP(bot))
		return
	end
	X.Log(
		"mass-end",
		1,
		"howling-mass-end secs=%.1f moved=%.0f why=%s hp=%.2f",
		DotaTime() - state.start,
		GetUnitToLocationDistance(bot, state.loc),
		state.why,
		Fu.GetHP(bot)
	)
end

return X
