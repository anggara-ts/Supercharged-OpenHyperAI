-- Thinking for summoned units: familiars.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local MinionUtils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
local X = {}
local bot
local stoneFormAbility
local isAttackingCreepsOrTowers = false
-- Stone Form (#118, game data 2026-12-11: npc_dota_hero_visage.txt, npc_units.txt, abilities_english.txt):
-- - each familiar has visage_summon_familiars_stone_form: no target, immediate, 11s cooldown, stun_radius 375,
--   0.55s delay, then 6s in stone (invulnerable, +150/175/200 HP regen);
-- - Visage has visage_stone_form_self_cast: no target, immediate, no cooldown, ignores silence. It "orders the
--   Familiar closest to Visage to cast Stone Form in its current location".
-- Games 130-132 printed no familiar-stone line at all, so the hero casts the self-cast too (X.ConsiderSelfCast).
local STONE_ABILITY = "visage_summon_familiars_stone_form"
local STONE_BUFF = "modifier_visage_summon_familiars_stone_form_buff"
local STONE_RADIUS = 375
local STONE_COOLDOWN = 11
local FAMILIAR_LOW_HP = 0.35
-- One stun at a time: the stun lands 0.55s after the order and lasts 0.8-1.2s, so a second familiar waits 1.5s.
local STUN_GAP = 1.5
local lastStunOrderAt = -999
-- Orders waiting for their familiar-stone-result line (1s after the order).
local pendingResults = {}
local lastFamiliarThinkAt = -999
function X.Think(ownerBot, minion)
	bot = ownerBot
	lastFamiliarThinkAt = DotaTime()
	X.FlushStoneResults()
	X.LogStoneState(minion)
	if Fu.CanNotUseAbility(minion) then
		if not minion:HasModifier(STONE_BUFF) then
			X.LogStoneSkip(minion, "-", "busy-" .. X.BusyReason(minion))
		end
		return
	end
	stoneFormAbility = minion:GetAbilityByName(STONE_ABILITY)
	local stoneFormReason
	minion.cast_desire, stoneFormReason = X.ConsiderStoneForm(minion, stoneFormAbility)
	if minion.cast_desire > 0 then
		-- Stone Form is a no-target spell (game files 7.42: DOTA_ABILITY_BEHAVIOR_NO_TARGET | IMMEDIATE). It was
		-- ordered as a location cast, which is the wrong order type for it.
		minion:Action_UseAbility(stoneFormAbility)
		X.NoteStoneOrder(minion, stoneFormReason, "familiar", bot)
		return
	end
	minion.retreat_desire, minion.retreat_location = X.ConsiderFamiliarRetreat(minion)
	if minion.retreat_desire > 0 then
		minion:Action_MoveToLocation(minion.retreat_location + RandomVector(75))
		return
	end
	minion.attack_desire, minion.attack_target = X.ConsiderFamiliarAttack(minion)
	if minion.attack_desire > 0 then
		minion:Action_AttackUnit(minion.attack_target, true)
		return
	end
	minion.move_desire, minion.move_location = X.ConsiderFamiliarMove(minion)
	if minion.move_desire > 0 then
		minion:Action_MoveToLocation(minion.move_location + RandomVector(75))
		return
	end
end
-- Which Fu.CanNotUseAbility condition holds (for the skip line only).
function X.BusyReason(unit)
	if not unit:IsAlive() then
		return "dead"
	elseif unit:IsInvulnerable() then
		return "invulnerable"
	elseif unit:IsCastingAbility() or unit:IsUsingAbility() then
		return "casting"
	elseif unit:IsChanneling() then
		return "channel"
	elseif unit:IsSilenced() then
		return "silenced"
	elseif unit:IsStunned() then
		return "stunned"
	elseif unit:IsHexed() then
		return "hexed"
	elseif unit:IsNightmared() then
		return "nightmared"
	end
	return "other"
end
-- Why the familiar's own Stone Form cannot be ordered now, or nil.
function X.StoneAbilityBlock(ability)
	if ability == nil or ability:IsNull() then
		return "no-ability"
	elseif ability:IsHidden() then
		return "hidden"
	elseif not ability:IsTrained() then
		return "untrained"
	elseif not ability:IsActivated() then
		return "inactive"
	elseif not ability:IsCooldownReady() then
		return "cooldown"
	elseif not ability:IsFullyCastable() then
		return "not-castable"
	end
	return nil
end
function X.StoneRadius(ability)
	local radius = 0
	if ability ~= nil and not ability:IsNull() then
		radius = ability:GetSpecialValueInt("stun_radius") or 0
	end
	if radius <= 0 then
		radius = STONE_RADIUS
	end
	return radius
end
function X.IsStunWhy(why)
	return why == "retreat" or why == "channel" or why == "attack" or why == "fight"
end
-- When a familiar should turn to stone, whoever orders it (the familiar itself or Visage's self-cast):
-- retreat: an enemy hero chasing and hitting the retreating owner is in the stun radius;
-- low-hp: the familiar is under 35% HP (stone makes it invulnerable and heals it);
-- channel: a channelling enemy hero is in the stun radius;
-- attack / fight: the familiar's attack target, or the owner's target, is an enemy hero in the stun radius.
function X.StoneFormWhy(familiar, owner, radius)
	local nearbyEnemies = familiar:GetNearbyHeroes(radius, true, BOT_MODE_NONE) or {}
	if Fu.IsRetreating(owner) then
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and Fu.IsChasingTarget(enemyHero, owner)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not MinionUtils.CantMove(enemyHero)
				and owner:WasRecentlyDamagedByHero(enemyHero, 3.0)
			then
				return "retreat"
			end
		end
	end
	if Fu.GetHP(familiar) < FAMILIAR_LOW_HP then
		return "low-hp"
	end
	for _, enemyHero in pairs(nearbyEnemies) do
		if Fu.IsValidHero(enemyHero) and Fu.CanCastOnNonMagicImmune(enemyHero) and enemyHero:IsChanneling() then
			return "channel"
		end
	end
	local attackTarget = familiar:GetAttackTarget()
	if
		Fu.IsValidHero(attackTarget)
		and Fu.CanCastOnNonMagicImmune(attackTarget)
		and not Fu.IsDisabled(attackTarget)
		and GetUnitToUnitDistance(familiar, attackTarget) <= radius
	then
		return "attack"
	end
	local ownerTarget = Fu.GetProperTarget(owner)
	if
		Fu.IsValidHero(ownerTarget)
		and ownerTarget:GetTeam() ~= owner:GetTeam()
		and Fu.CanCastOnNonMagicImmune(ownerTarget)
		and not Fu.IsDisabled(ownerTarget)
		and GetUnitToUnitDistance(familiar, ownerTarget) <= radius
	then
		return "fight"
	end
	return nil
end
function X.ConsiderStoneForm(minion, ability)
	local now = DotaTime()
	if minion:HasModifier(STONE_BUFF) or now < (minion._stoneFormOrderAt or -999) + 1.5 then
		return BOT_ACTION_DESIRE_NONE
	end
	local blocked = X.StoneAbilityBlock(ability)
	if blocked == "cooldown" then
		return BOT_ACTION_DESIRE_NONE
	end
	local why = X.StoneFormWhy(minion, bot, X.StoneRadius(ability))
	if why == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	if blocked ~= nil then
		X.LogStoneSkip(minion, why, blocked)
		return BOT_ACTION_DESIRE_NONE
	end
	if X.IsStunWhy(why) and now < lastStunOrderAt + STUN_GAP then
		return BOT_ACTION_DESIRE_NONE
	end
	return BOT_ACTION_DESIRE_HIGH, why
end
-- Visage's own Stone Form button (visage_stone_form_self_cast) for the familiar closest to him. Returns desire,
-- familiar, why. Scans at most every 0.3s.
function X.ConsiderSelfCast(owner, selfCastAbility)
	X.FlushStoneResults()
	if
		selfCastAbility == nil
		or selfCastAbility:IsNull()
		or selfCastAbility:IsHidden()
		or not selfCastAbility:IsTrained()
		or not selfCastAbility:IsFullyCastable()
	then
		return BOT_ACTION_DESIRE_NONE
	end
	local now = DotaTime()
	if now < (owner._stoneSelfCastScanAt or -999) then
		return BOT_ACTION_DESIRE_NONE
	end
	owner._stoneSelfCastScanAt = now + 0.3
	local familiar, familiarCount, familiarSource = X.ClosestFamiliar(owner)
	X.LogStoneScan(owner, familiar, familiarCount, familiarSource)
	if familiar == nil or familiar:HasModifier(STONE_BUFF) or now < (familiar._stoneFormOrderAt or -999) + 1.5 then
		return BOT_ACTION_DESIRE_NONE
	end
	local why = X.StoneFormWhy(familiar, owner, X.StoneRadius(selfCastAbility))
	if why == nil or X.IsStunWhy(why) and now < lastStunOrderAt + STUN_GAP then
		return BOT_ACTION_DESIRE_NONE
	end
	-- The self-cast has no cooldown of its own; the familiar's Stone Form has 11s.
	local ability = familiar:GetAbilityByName(STONE_ABILITY)
	if ability ~= nil and not ability:IsNull() then
		if not ability:IsCooldownReady() then
			return BOT_ACTION_DESIRE_NONE
		end
	elseif now < (familiar._stoneLastAt or -999) + STONE_COOLDOWN then
		return BOT_ACTION_DESIRE_NONE
	end
	return BOT_ACTION_DESIRE_HIGH, familiar, why
end
-- The unit lists a familiar may be in. Games 133-134: UNIT_LIST_ALLIES alone never held one (stone-scan
-- familiars=0 all game while Visage kept re-summoning), so the other allied lists are scanned too and the list that
-- found them is logged (stone-scan list=, familiar-probe).
local function FamiliarLists()
	return {
		{ "allies", UNIT_LIST_ALLIES },
		{ "allied-other", UNIT_LIST_ALLIED_OTHER },
		{ "allied-creeps", UNIT_LIST_ALLIED_CREEPS },
		-- Game 141: familiars still missing from the lists above; scan everything as a fallback.
		{ "all", UNIT_LIST_ALL },
	}
end
local function UnitsOf(owner, listName, list)
	if listName == "near-creeps" then
		return owner:GetNearbyCreeps(1600, false) or {}
	end
	if list == nil then
		return {}
	end
	return GetUnitList(list) or {}
end
-- Returns the closest familiar, how many were found and the list that held them (first list with any).
function X.ClosestFamiliar(owner)
	local lists = FamiliarLists()
	lists[#lists + 1] = { "near-creeps", nil }
	for _, entry in ipairs(lists) do
		local closest, closestDist, count = nil, math.huge, 0
		for _, unit in pairs(UnitsOf(owner, entry[1], entry[2])) do
			if MinionUtils.IsValidUnit(unit) and MinionUtils.IsFamiliar(unit) then
				count = count + 1
				local dist = GetUnitToUnitDistance(owner, unit)
				if dist < closestDist then
					closest, closestDist = unit, dist
				end
			end
		end
		if count > 0 then
			return closest, count, entry[1]
		end
	end
	return nil, 0, "none"
end
-- Visage summoned: the next X.ProbeIfDue logs the unit lists once.
local summonedAt = nil
local probeLogged = false
function X.NoteSummon(owner)
	summonedAt = DotaTime()
	local _, count = X.ClosestFamiliar(owner or bot)
	if count == 0 then
		probeLogged = false
	end
end
-- [SHy-VISAGE] familiar-probe: once per game, 2s+ after the first summon: unit count of each list, how many of
-- them are familiars, and the allied non-hero units within 800 that are not lane creeps (name=dist).
function X.ProbeIfDue(owner)
	if probeLogged or summonedAt == nil or DotaTime() < summonedAt + 2 then
		return
	end
	probeLogged = true
	local counts, others = {}, {}
	local lists = FamiliarLists()
	lists[#lists + 1] = { "near-creeps", nil }
	for _, entry in ipairs(lists) do
		local total, familiars = 0, 0
		for _, unit in pairs(UnitsOf(owner, entry[1], entry[2])) do
			total = total + 1
			if unit ~= nil and not unit:IsNull() then
				local name = unit:GetUnitName()
				if MinionUtils.IsFamiliar(unit) then
					familiars = familiars + 1
				end
				if
					not unit:IsHero()
					and not string.find(name, "creep_goodguys")
					and not string.find(name, "creep_badguys")
					and GetUnitToUnitDistance(owner, unit) <= 800
					and #others < 12
				then
					others[#others + 1] = string.format("%s=%.0f", name, GetUnitToUnitDistance(owner, unit))
				end
			end
		end
		counts[#counts + 1] = string.format("%s:%d(fam %d)", entry[1], total, familiars)
	end
	pcall(
		print,
		string.format(
			"[SHy-VISAGE] t=%.0f visage familiar-probe lists=%s near=%s",
			DotaTime(),
			table.concat(counts, ","),
			#others > 0 and table.concat(others, ",") or "-"
		)
	)
end
-- [SHy-VISAGE] familiar-stone why= by=familiar|hero: the order, at most once per 3s per familiar. The result is
-- checked 1s later (X.FlushStoneResults).
function X.NoteStoneOrder(familiar, why, by, owner)
	local now = DotaTime()
	familiar._stoneFormOrderAt = now
	familiar._stoneLastAt = now
	if X.IsStunWhy(why) then
		lastStunOrderAt = now
	end
	if now < (familiar._stoneFormLogAt or -999) then
		return
	end
	familiar._stoneFormLogAt = now + 3
	if #pendingResults < 20 then
		pendingResults[#pendingResults + 1] = { unit = familiar, at = now, by = by, why = why }
	end
	pcall(
		print,
		string.format(
			"[SHy-VISAGE] t=%.0f visage familiar-stone why=%s by=%s hp=%.2f owner-dist=%.0f",
			now,
			tostring(why),
			tostring(by),
			Fu.GetHP(familiar),
			owner ~= nil and GetUnitToUnitDistance(familiar, owner) or -1
		)
	)
end
-- [SHy-VISAGE] familiar-stone-result stone=yes|no: 1s after a logged order, is the familiar in Stone Form? "no"
-- means the order did not go through (or the familiar died).
function X.FlushStoneResults()
	if #pendingResults == 0 then
		return
	end
	local now = DotaTime()
	local kept = {}
	for _, entry in ipairs(pendingResults) do
		if now < entry.at + 1 then
			kept[#kept + 1] = entry
		else
			local unit = entry.unit
			local alive = unit ~= nil and not unit:IsNull() and unit:IsAlive()
			local inStone = alive and unit:HasModifier(STONE_BUFF)
			pcall(
				print,
				string.format(
					"[SHy-VISAGE] t=%.0f visage familiar-stone-result stone=%s by=%s why=%s alive=%s",
					now,
					inStone and "yes" or "no",
					tostring(entry.by),
					tostring(entry.why),
					alive and "yes" or "no"
				)
			)
		end
	end
	pendingResults = kept
end
-- [SHy-VISAGE] stone-state: once per familiar, what its own Stone Form handle looks like.
function X.LogStoneState(minion)
	if minion._stoneStateLogged then
		return
	end
	minion._stoneStateLogged = true
	local ability = minion:GetAbilityByName(STONE_ABILITY)
	local found = ability ~= nil and not ability:IsNull()
	pcall(
		print,
		string.format(
			"[SHy-VISAGE] t=%.0f visage stone-state unit=%s ability=%s level=%d hidden=%s trained=%s castable=%s cooldown=%.1f block=%s",
			DotaTime(),
			tostring(minion:GetUnitName()),
			found and "found" or "nil",
			found and ability:GetLevel() or -1,
			tostring(found and ability:IsHidden()),
			tostring(found and ability:IsTrained()),
			tostring(found and ability:IsFullyCastable()),
			found and ability:GetCooldownTimeRemaining() or -1,
			tostring(X.StoneAbilityBlock(ability))
		)
	)
end
-- [SHy-VISAGE] stone-skip why= blocked=: a reason to stone held back by a gate, once per familiar per gate.
function X.LogStoneSkip(minion, why, blocked)
	minion._stoneSkipLogged = minion._stoneSkipLogged or {}
	if minion._stoneSkipLogged[blocked] then
		return
	end
	minion._stoneSkipLogged[blocked] = true
	pcall(
		print,
		string.format(
			"[SHy-VISAGE] t=%.0f visage stone-skip why=%s blocked=%s hp=%.2f",
			DotaTime(),
			tostring(why),
			tostring(blocked),
			Fu.GetHP(minion)
		)
	)
end
-- [SHy-VISAGE] stone-scan: every 60s from Visage, how many familiars his scan finds and how long ago a
-- familiar last ran MinionThink (minion-think-age; a large age means the engine does not run it for familiars).
function X.LogStoneScan(owner, familiar, familiarCount, familiarSource)
	local now = DotaTime()
	if now < (owner._stoneScanLogAt or -999) then
		return
	end
	owner._stoneScanLogAt = now + 60
	pcall(
		print,
		string.format(
			"[SHy-VISAGE] t=%.0f visage stone-scan familiars=%d list=%s closest-dist=%.0f minion-think-age=%.0f",
			now,
			familiarCount or 0,
			familiarSource or "none",
			familiar ~= nil and GetUnitToUnitDistance(owner, familiar) or -1,
			now - lastFamiliarThinkAt
		)
	)
end
function X.ConsiderFamiliarRetreat(minion)
	if minion:HasModifier("modifier_visage_summon_familiars_stone_form_buff") then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	if not bot:IsAlive() then
		return BOT_ACTION_DESIRE_HIGH, Fu.GetTeamFountain()
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderFamiliarAttack(minion)
	if minion:HasModifier("modifier_visage_summon_familiars_stone_form_buff") then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local ownerTarget = Fu.GetProperTarget(bot)
	if Fu.IsValidHero(ownerTarget) or Fu.IsValidBuilding(ownerTarget) then
		isAttackingCreepsOrTowers = false
		return BOT_ACTION_DESIRE_HIGH, ownerTarget
	end
	local nearbyUnits = bot:GetNearbyCreeps(700, true)
	for _, creep in pairs(nearbyUnits) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and GetUnitToUnitDistance(bot, minion) < 1600 then
			isAttackingCreepsOrTowers = true
			return BOT_ACTION_DESIRE_HIGH, creep
		end
	end
	nearbyUnits = bot:GetNearbyTowers(700, true)
	for _, tower in pairs(nearbyUnits) do
		if
			Fu.IsValidBuilding(tower)
			and Fu.CanBeAttacked(tower)
			and tower:GetAttackTarget() ~= minion
			and not minion:WasRecentlyDamagedByTower(3)
		then
			local enemiesNearby = Fu.GetEnemiesNearLoc(tower:GetLocation(), 700)
			if enemiesNearby ~= nil and #enemiesNearby == 0 and GetUnitToUnitDistance(bot, minion) < 1600 then
				isAttackingCreepsOrTowers = true
				return BOT_ACTION_DESIRE_HIGH, tower
			end
		end
	end
	isAttackingCreepsOrTowers = false
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderFamiliarMove(minion)
	if minion:HasModifier("modifier_visage_summon_familiars_stone_form_buff") or not bot:IsAlive() then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local nearbyEnemies = minion:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and enemyHero:IsChanneling()
			and not Fu.IsSuspiciousIllusion(enemyHero)
		then
			local enemyEnemies = enemyHero:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
			local enemiesNearby = enemyHero:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
			if #enemyEnemies >= #enemiesNearby then
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
			end
		end
	end
	if GetUnitToUnitDistance(minion, bot) > minion:GetAttackRange() and not isAttackingCreepsOrTowers then
		return BOT_ACTION_DESIRE_HIGH, bot:GetLocation() + RandomVector(minion:GetAttackRange())
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
-- Loaded from minion.lua every game: log human and bot summon casts (#118 g143 diagnostic).
local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
if not X._summonCastListenerInstalled then
	X._summonCastListenerInstalled = true
	EnemySpells.AddCastListener(function(cast)
		if cast.spell ~= "visage_summon_familiars" then
			return
		end
		local human = false
		if cast.caster ~= nil and not cast.caster:IsNull() then
			local okBot, isBot = pcall(function()
				return cast.caster:IsBot()
			end)
			human = okBot and not isBot
		end
		local level = -1
		if cast.ability ~= nil and type(cast.ability) ~= "string" then
			local okLevel, readLevel = pcall(function()
				return cast.ability:GetLevel()
			end)
			level = okLevel and readLevel or -1
		end
		pcall(
			print,
			string.format(
				"[SHy-VISAGE] t=%.0f visage summon-callback human=%s caster=%s ability-lvl=%d",
				DotaTime(),
				tostring(human),
				tostring(cast.heroName),
				level
			)
		)
		if cast.caster ~= nil and not cast.caster:IsNull() then
			X.NoteSummon(cast.caster)
		end
	end)
end
return X
