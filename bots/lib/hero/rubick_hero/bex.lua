-- How Rubick plays after stealing a spell from Bex & Bogg (#406, client 7029). Values and rules as in
-- bots/heroes/hero_bex.lua (game file npc_dota_hero_bex.txt, datafeed hero_id 150); the decisions are BexRules.
-- Not cast by Rubick (held, so SmartCast does not take them either):
--   * bex_shriek: a 4 s channel that disarms him; Bex ends it early with the linked bex_shriek_stop, and whether a
--     stolen Shriek brings its stop along is unverified, so a stolen one could only run its full 4 s.
--   * bex_shriek_stop, bex_engorge, bex_tendril: sub-abilities (the stop, The Howling Mass's Engorge, the Scepter's
--     Tendril). Spell Steal takes "the last spell the hero cast"; whether these come with it is unverified.
local bot = GetBot()
local X = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local BexRules = require(GetScriptDirectory() .. "/lib/systems/bex_rules")
local botTarget, hpRatio, nearbyEnemies, nearbyAllies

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

function X.ConsiderStolenSpell(ability)
	bot = GetBot()
	if Fu.CanNotUseAbility(bot) then
		return
	end
	botTarget = Fu.GetProperTarget(bot)
	hpRatio = Fu.GetHP(bot)
	nearbyEnemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
	nearbyAllies = Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}
	local abilityName = ability:GetName()
	if abilityName == "bex_cosmic_horrors" then
		local location = X.ConsiderCosmicHorrors(ability)
		if location ~= nil then
			bot:Action_UseAbilityOnLocation(ability, location)
			return "cast", location
		end
		return true
	end
	if abilityName == "bex_eldritch_grasp" then
		local anchor = X.ConsiderEldritchGrasp(ability)
		if anchor ~= nil then
			bot:Action_UseAbilityOnEntity(ability, anchor)
			return "cast", anchor
		end
		return true
	end
	if abilityName == "bex_howling_mass" then
		if X.ConsiderHowlingMass() then
			bot:Action_UseAbility(ability)
			return "cast"
		end
		return true
	end
	-- Held, never cast (see the top of the file).
	if
		abilityName == "bex_shriek"
		or abilityName == "bex_shriek_stop"
		or abilityName == "bex_engorge"
		or abilityName == "bex_tendril"
	then
		return true
	end
end

-- Cosmic Horrors: AbilityCastRange 900, impact_radius 275, lands 0.3 + 0.75 s after the order; roots.
function X.ConsiderCosmicHorrors(ability)
	if not ability:IsFullyCastable() then
		return nil
	end
	local castRange = ability:GetCastRange()
	local radius = ability:GetSpecialValueInt("impact_radius")
	if radius <= 0 then
		radius = 275
	end
	local delay = ability:GetCastPoint() + 0.75
	if Fu.IsInTeamFight(bot, 1200) then
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, delay, 0)
		if aoe.count >= 2 and #HittableHeroesNear(aoe.targetloc, radius) >= 2 then
			return aoe.targetloc
		end
	end
	if Fu.IsGoingOnSomeone(bot) and Hittable(botTarget) and Fu.IsInRange(bot, botTarget, castRange) then
		if not Fu.IsDisabled(botTarget) then
			return Fu.GetCorrectLoc(botTarget, delay)
		end
	end
	if Fu.IsRetreating(bot) and bot:WasRecentlyDamagedByAnyHero(2.0) then
		for _, enemy in pairs(nearbyEnemies) do
			if Hittable(enemy) and Fu.IsInRange(bot, enemy, math.min(castRange, 700)) and not Fu.IsDisabled(enemy) then
				return Fu.GetCorrectLoc(enemy, delay)
			end
		end
	end
	return nil
end

-- Eldritch Grasp: on an allied unit (never Rubick himself: unverified for Bex, and he has no reason to pull enemies
-- onto himself), the anchor with the most enemy heroes within tentacle_range; an allied tower first.
function X.ConsiderEldritchGrasp(ability)
	if not ability:IsFullyCastable() then
		return nil
	end
	local castRange = ability:GetCastRange()
	local tentacleRange = ability:GetSpecialValueInt("tentacle_range")
	if tentacleRange <= 0 then
		tentacleRange = 425
	end
	local best, bestScore = nil, 0
	local function consider(unit, kind)
		local heroes = HittableHeroesNear(unit:GetLocation(), tentacleRange)
		local targetIn = false
		for _, enemy in ipairs(heroes) do
			targetIn = targetIn or enemy == botTarget
		end
		local score = BexRules.GraspScore({
			kind = kind,
			heroes = #heroes,
			targetIn = targetIn,
			allyHp = Fu.GetHP(unit),
			allyRetreating = kind == "hero" and Fu.IsRetreating(unit),
		})
		if score > bestScore then
			best, bestScore = unit, score
		end
	end
	for _, tower in pairs(bot:GetNearbyTowers(castRange, false) or {}) do
		if Fu.IsValidBuilding(tower) then
			consider(tower, "tower")
		end
	end
	if Fu.IsGoingOnSomeone(bot) or Fu.IsInTeamFight(bot, 1200) then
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
	end
	return best
end

-- The Howling Mass: BexRules.HowlingMass (save, team fight, engage with an ally).
function X.ConsiderHowlingMass()
	local alliesNear = 0
	for _, ally in pairs(nearbyAllies) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and Fu.IsInRange(bot, ally, 1200) then
			alliesNear = alliesNear + 1
		end
	end
	return (
		BexRules.HowlingMass({
			heroesNear = #HittableHeroesNear(bot:GetLocation(), 600),
			alliesNear = alliesNear,
			hp = hpRatio,
			hurtByHero = bot:WasRecentlyDamagedByAnyHero(2.0),
			teamFight = Fu.IsInTeamFight(bot, 1200),
			engaging = Fu.IsGoingOnSomeone(bot),
			targetNear = Hittable(botTarget) and Fu.IsInRange(bot, botTarget, 400),
		})
	)
end

return X
