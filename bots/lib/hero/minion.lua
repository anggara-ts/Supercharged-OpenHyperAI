-- Hero-specific helper: minion.
local X = {}
local bot = GetBot()
if bot == nil or bot:IsInvulnerable() or not bot:IsHero() or not string.find(bot:GetUnitName(), "hero") then
	return
end
local MinionUtils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
local AttackingWards = require(GetScriptDirectory() .. "/lib/hero/minion_lib/attacking_wards")
local PrimalSplit = require(GetScriptDirectory() .. "/lib/hero/minion_lib/primal_split")
local Familiars = require(GetScriptDirectory() .. "/lib/hero/minion_lib/familiars")
local Illusions = require(GetScriptDirectory() .. "/lib/hero/minion_lib/illusions")
local MinionWithSkill = require(GetScriptDirectory() .. "/lib/hero/minion_lib/minion_with_skill")
local VengefulSpirit = require(GetScriptDirectory() .. "/lib/hero/minion_lib/vengeful_spirit")
local Jugg = require(GetScriptDirectory() .. "/lib/hero/minion_lib/jugg")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local fastThinkInterval = 0.3
local mediumThinkInterval = 0.5
local slowThinkInterval = 0.7
local simpleAttackInterval = 1.0
local function GetThinkInterval(minion)
	if MinionUtils.IsPrimalSplit(minion) then
		return fastThinkInterval
	end
	if minion:IsHero() and minion:IsIllusion() and minion:GetUnitName() == "npc_dota_hero_vengefulspirit" then
		return fastThinkInterval
	end
	if MinionUtils.IsFamiliar(minion) then
		return mediumThinkInterval
	end
	if MinionUtils.IsAttackingWard(minion) then
		return mediumThinkInterval
	end
	if MinionUtils.IsMinionWithSkill(minion) then
		return mediumThinkInterval
	end
	if minion:IsHero() and minion:IsIllusion() then
		return slowThinkInterval
	end
	if MinionUtils.IsMinionWithNoSkill(minion) then
		return slowThinkInterval
	end
	return simpleAttackInterval
end
local function IsAttackable(unit)
	return unit ~= nil
		and not unit:IsNull()
		and unit:IsAlive()
		and not unit:IsInvulnerable()
		and not unit:IsAttackImmune()
end
-- [SHy-MINION] t= <owner> skip-immobile unit= why=name|speed0 : once per unit handle, a summon that can neither move
-- nor attack (why=name, MinionUtils.IsImmobileSummon) gets no orders, or one with base move speed 0 no move order.
local function LogSkipImmobile(bot, minion, why)
	if minion._shyImmobileLogged then
		return
	end
	minion._shyImmobileLogged = true
	print(
		string.format(
			"[SHy-MINION] t=%.0f %s skip-immobile unit=%s why=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			minion:GetUnitName(),
			why
		)
	)
end
local function SimpleAttackThink(bot, minion)
	local currentTarget = minion:GetAttackTarget()
	if
		IsAttackable(currentTarget)
		and currentTarget:IsHero()
		and GetUnitToUnitDistance(minion, currentTarget) < 1200
	then
		return
	end
	local nearbyEnemyHeroes = minion:GetNearbyHeroes(1000, true, BOT_MODE_NONE)
	if nearbyEnemyHeroes then
		for i = 1, #nearbyEnemyHeroes do
			if IsAttackable(nearbyEnemyHeroes[i]) then
				if currentTarget ~= nearbyEnemyHeroes[i] then
					minion:Action_AttackUnit(nearbyEnemyHeroes[i], false)
				end
				return
			end
		end
	end
	local botTarget = bot:GetAttackTarget()
	if IsAttackable(botTarget) and GetUnitToUnitDistance(minion, botTarget) < 1200 then
		if currentTarget ~= botTarget then
			minion:Action_AttackUnit(botTarget, false)
		end
		return
	end
	local nearbyEnemyCreeps = minion:GetNearbyCreeps(800, true)
	if nearbyEnemyCreeps then
		for i = 1, #nearbyEnemyCreeps do
			if IsAttackable(nearbyEnemyCreeps[i]) then
				if currentTarget ~= nearbyEnemyCreeps[i] then
					minion:Action_AttackUnit(nearbyEnemyCreeps[i], false)
				end
				return
			end
		end
	end
	-- A unit that cannot move (base move speed 0: an immobile summon not in the name lists, e.g. an attacking
	-- turret) gets no move order: the engine refuses it and keeps retrying the standing move every server tick.
	-- GetBaseMovementSpeed() being 0 for such units is from the game files ("MovementSpeed" 0), unverified at runtime.
	local baseSpeed = minion:GetBaseMovementSpeed()
	if baseSpeed ~= nil and baseSpeed <= 0 then
		LogSkipImmobile(bot, minion, "speed0")
		return
	end
	minion:Action_MoveToLocation(bot:GetLocation())
end
-- #348 (headless games 317-320): Summon Raptor's hawks take no orders. Every move order to one was refused
-- ("'CDOTA_Bot_Script::Action_MoveToLocation' called on an entity (npc_dota_beastmaster_hawk ...) that isn't the
-- currently running bot, its minions, or the courier!", 24 / 195 / 4 / 63 a game), although the hawk reaches
-- Beastmaster's MinionThink (the only code that ordered one). Game data 2026-12-11 (npc_dota_hero_beastmaster.txt
-- beastmaster_summon_raptor, npc_units.txt npc_dota_beastmaster_hawk): the hawks circle Beastmaster by themselves
-- (roaming_radius 280, roaming_seconds_per_rotation 4) and attack on their own clock (hawk_base_attack_interval 4,
-- attack_radius 500); the unit is a WARD-class summon. The old scouting think (walk 1500 toward the enemy Ancient)
-- never moved a hawk, so it is gone. One line per summon shows the think saw it: `[SHy-BEASTMASTER] hawk-free unit=
-- dist=` (dist: from Beastmaster, about the roaming radius while the hawk circles him).
local hawkFreeLogAt = {}
local function NoteHawkFree(owner, hawk)
	local now = DotaTime()
	if hawk._hawkFreeLogged then
		return
	end
	hawk._hawkFreeLogged = true
	-- Also at most one line per owner per 2 s, in case the engine hands out a fresh handle table each think.
	local key = owner:GetUnitName()
	if now - (hawkFreeLogAt[key] or -999) < 2 then
		return
	end
	hawkFreeLogAt[key] = now
	print(
		string.format(
			"[SHy-BEASTMASTER] t=%.0f %s hawk-free unit=%s dist=%.0f",
			now,
			(string.gsub(owner:GetUnitName(), "npc_dota_hero_", "")),
			hawk:GetUnitName(),
			GetUnitToUnitDistance(owner, hawk)
		)
	)
end
function X.IllusionThink(minion)
	return X.MinionThink(minion)
end
function X.IsValidUnit(minion)
	return MinionUtils.IsValidUnit(minion)
end
function X.HealingWardThink(ward)
	Jugg.HealingWardThink(ward)
end
function X.MinionThink(minion)
	if not minion or minion:IsNull() or not minion:IsAlive() then
		return
	end
	-- A hawk roams by itself and refuses orders (#348, above): no order, and no fall-through to the attack think.
	if MinionUtils.IsHawk(minion) then
		local owner = GetBot()
		if owner ~= nil then
			NoteHawkFree(owner, minion)
		end
		return
	end
	local thinkInterval = minion._minionTier
	if thinkInterval == nil then
		thinkInterval = GetThinkInterval(minion)
		minion._minionTier = thinkInterval
		minion._minionThinkTime = 0
	end
	local lastThinkTime = minion._minionThinkTime or 0
	local scaledInterval = thinkInterval * (1 + (CustomLoader.ThinkLess or 0))
	local elapsed = DotaTime() - lastThinkTime
	if elapsed < scaledInterval then
		local attackTarget = minion:GetAttackTarget()
		local needsNewTarget = attackTarget == nil
			or attackTarget:IsNull()
			or not attackTarget:IsAlive()
			or attackTarget:IsInvulnerable()
			or attackTarget:IsAttackImmune()
			or GetUnitToUnitDistance(minion, attackTarget) > 1600
		if not needsNewTarget or elapsed < 0.2 then
			return
		end
	end
	minion._minionThinkTime = DotaTime()
	local bot = GetBot()
	if bot == nil then
		return
	end
	if not MinionUtils.IsValidUnit(minion) then
		return
	end
	if MinionUtils.CantBeControlled(minion) or MinionUtils.IsShamanFowlPlayChicken(minion) then
		return
	end
	if MinionUtils.IsImmobileSummon(minion) then
		LogSkipImmobile(bot, minion, "name")
		return
	end
	if thinkInterval >= simpleAttackInterval then
		SimpleAttackThink(bot, minion)
		return
	end
	if
		minion:IsHero() and minion:IsIllusion() and minion:GetUnitName() ~= "npc_dota_hero_vengefulspirit"
		or MinionUtils.IsMinionWithNoSkill(minion)
	then
		Illusions.Think(bot, minion)
		return
	end
	if minion:IsHero() and minion:IsIllusion() and minion:GetUnitName() == "npc_dota_hero_vengefulspirit" then
		VengefulSpirit.Think(bot, minion)
		return
	end
	if MinionUtils.IsAttackingWard(minion) then
		AttackingWards.Think(bot, minion)
		return
	end
	if MinionUtils.IsPrimalSplit(minion) then
		PrimalSplit.MinionThink(bot, minion)
		return
	end
	if MinionUtils.IsFamiliar(minion) then
		Familiars.Think(bot, minion)
		return
	end
	MinionWithSkill.Think(bot, minion)
end
return X
