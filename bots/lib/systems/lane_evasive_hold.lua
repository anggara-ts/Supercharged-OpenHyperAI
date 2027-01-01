-- API side of lane_evasive_hold_rules.lua (#71): next to our own tower, a last hit or deny our next hit makes keeps the
-- laning desire above Valve's evasive maneuvers for that one swing.
--
-- [SHy-LANE] t= <hero> evasive-hold creep= kind=lh|deny creep-hp= hit= tower= dist= hp= heroes= raw= des= mode=
--   once per creep, when the hold starts (mode= is the active mode then; 19 = evasive maneuvers).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_evasive_hold_rules")
local TowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")

local X = {}

local function shortName(unit)
	return (string.gsub(unit:GetUnitName() or "", "npc_dota_hero_", ""))
end

-- Our tower within its reach + TOWER_PAD (or its aura on us), and the tower itself (nil when only the aura says so).
local function OurTower(bot)
	local towers = bot:GetNearbyTowers(1000, false) or {}
	for _, tower in ipairs(towers) do
		if Fu.IsValid(tower) and tower:IsAlive() then
			local reach = TowerRules.Reach(tower:GetAttackRange(), tower:GetBoundingRadius(), bot:GetBoundingRadius())
			if GetUnitToUnitDistance(bot, tower) <= reach + Rules.TOWER_PAD then
				return true, tower
			end
		end
	end
	return bot:HasModifier("modifier_tower_aura_bonus"), nil
end

-- The ready creep in reach with the lowest HP, its kind, our hit and the tower's shot on it.
local function ReadyCreep(bot, tower, ctx)
	local damage = math.max(0, (ctx.attackDamage or bot:GetAttackDamage()) - 3)
	local reachLimit = (ctx.attackRange or bot:GetAttackRange()) + Rules.WALK
	local towerTarget = tower ~= nil and tower:GetAttackTarget() or nil
	local best, bestKind, bestHit, bestTower = nil, nil, 0, 0
	local function consider(creep, kind)
		if not Fu.IsValid(creep) or not creep:IsAlive() then
			return
		end
		if kind == "deny" and Fu.GetHP(creep) >= 0.5 then
			return
		end
		local dist = GetUnitToUnitDistance(bot, creep)
		if dist > reachLimit + bot:GetBoundingRadius() + creep:GetBoundingRadius() then
			return
		end
		local hit = creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL)
		local towerHit = 0
		if towerTarget ~= nil and towerTarget == creep then
			towerHit = creep:GetActualIncomingDamage(Fu.TowerValues.Damage(tower) or 0, DAMAGE_TYPE_PHYSICAL)
		end
		if Rules.Ready(creep:GetHealth(), hit, towerHit) then
			if best == nil or creep:GetHealth() < best:GetHealth() then
				best, bestKind, bestHit, bestTower = creep, kind, hit, towerHit
			end
		end
	end
	for _, creep in ipairs(ctx.enemyLaneCreeps or {}) do
		consider(creep, "lh")
	end
	for _, creep in ipairs(ctx.allyLaneCreeps or {}) do
		consider(creep, "deny")
	end
	return best, bestKind, bestHit, bestTower
end

local function HeroesNear(bot, enemies)
	local count, inReach = 0, false
	for _, enemy in ipairs(enemies or {}) do
		if
			Fu.IsValidHero(enemy)
			and enemy:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(bot, enemy) <= Rules.HERO_RADIUS
		then
			count = count + 1
			if GetUnitToUnitDistance(bot, enemy) <= enemy:GetAttackRange() + Rules.REACH_PAD then
				inReach = true
			end
		end
	end
	return count, inReach
end

-- raw: the laning desire so far. ctx: the laning mode's own reads of this think (attackRange, attackDamage,
-- enemyLaneCreeps, allyLaneCreeps, nearbyEnemies). Returns the desire to use.
function X.Desire(bot, raw, ctx)
	if type(raw) ~= "number" or raw >= Rules.HOLD_DESIRE or raw < Rules.MIN_RAW then
		return raw
	end
	local now = DotaTime()
	-- The bot's own laning phase (#352: until a T1 of its lane falls, at most 15:00; was 10:00).
	local lanePhase = bot.isInLanePhase
	if lanePhase == false or lanePhase == nil and now > Rules.LANE_END then
		return raw
	end
	local inTower, tower = OurTower(bot)
	if not inTower then
		return raw
	end
	ctx = ctx or {}
	local creep, kind, hit, towerHit = ReadyCreep(bot, tower, ctx)
	local hold = bot._evasiveHold
	local holdAge = nil
	if creep ~= nil and hold ~= nil and hold.creep == creep then
		holdAge = now - hold.at
	end
	local heroes, inHeroReach = HeroesNear(bot, ctx.nearbyEnemies)
	local desire = Rules.Lift({
		raw = raw,
		time = now,
		lanePhase = lanePhase,
		hp = Fu.GetHP(bot),
		heroes = heroes,
		inHeroReach = inHeroReach,
		position = Fu.GetPosition(bot),
		inTower = inTower,
		ready = creep ~= nil,
		retreating = Fu.IsRetreating(bot),
		burstBack = bot._burstBack ~= nil,
		holdAge = holdAge,
	})
	if desire == nil then
		return raw
	end
	if holdAge == nil then
		bot._evasiveHold = { creep = creep, at = now }
		print(
			string.format(
				"[SHy-LANE] t=%.0f %s evasive-hold creep=%s kind=%s creep-hp=%d hit=%d tower=%d dist=%d hp=%.2f heroes=%d raw=%.2f des=%.2f mode=%d",
				now,
				shortName(bot),
				(string.gsub(creep:GetUnitName() or "", "npc_dota_", "")),
				kind,
				math.floor(creep:GetHealth()),
				math.floor(hit),
				math.floor(towerHit),
				math.floor(GetUnitToUnitDistance(bot, creep)),
				Fu.GetHP(bot),
				HeroesNear(bot, ctx.nearbyEnemies),
				raw,
				desire,
				bot:GetActiveMode()
			)
		)
	end
	return desire
end

return X
