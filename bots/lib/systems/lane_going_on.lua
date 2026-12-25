-- The laning mode's "going-on" hand-over to the attack mode (#469; rules and evidence: lane_going_on_rules.lua). Called
-- from the laning GetDesire's going-on branch: X.Allow(bot, target) says whether laning may drop to 0.1 for the attack.
-- Log:
-- [SHy-LANE] t= <hero> going-on-skip why=hp|count|duel|tower enemy= hp= enemyHp= ours= theirs= toKill= toDie=
--   laning keeps its desire; at most every LOG_GAP s per bot
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_going_on_rules")
local TowerDive = require(GetScriptDirectory() .. "/lib/systems/tower_dive")

local X = {}

local function shortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and (string.gsub(tostring(name), "npc_dota_hero_", "")) or "?"
end

-- Our living heroes within COUNT_RADIUS of the bot (the bot included), and the visible enemy heroes there.
local function heroesNear(bot)
	local ours, theirs = {}, {}
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			Fu.IsValidHero(ally)
			and not Fu.IsSuspiciousIllusion(ally)
			and GetUnitToUnitDistance(bot, ally) <= Rules.COUNT_RADIUS
		then
			ours[#ours + 1] = ally
		end
	end
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and enemy:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(bot, enemy) <= Rules.COUNT_RADIUS
		then
			theirs[#theirs + 1] = enemy
		end
	end
	return ours, theirs
end

local function nearEnemyTower(bot, target)
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and GetUnitToUnitDistance(tower, target) <= Rules.TOWER_RADIUS then
			return true
		end
	end
	return false
end

local function decide(bot, target)
	local ours, theirs = heroesNear(bot)
	local s = {
		hp = Fu.GetHP(bot),
		targetHp = Fu.GetHP(target),
		ours = math.max(1, #ours),
		theirs = #theirs,
		ourDamage = Fu.GetTotalEstimatedDamageToTarget(ours, target),
		theirDamage = Fu.GetTotalEstimatedDamageToTarget(theirs, bot),
		targetHealth = target:GetHealth(),
		health = bot:GetHealth(),
		-- A tower is no stop for a healthy bot on a nearly dead lone hero (#12, tower_dive.lua).
		targetNearTower = nearEnemyTower(bot, target) and not TowerDive.Allows(bot, target, nil, "going-on"),
	}
	local allow, why, toKill, toDie = Rules.Decide(s)
	return allow, why, s, toKill, toDie
end

-- True when the laning mode may hand the bot to the attack mode for `target`. An error keeps the old behaviour (true).
function X.Allow(bot, target)
	local ok, allow, why, s, toKill, toDie = pcall(decide, bot, target)
	if not ok then
		return true
	end
	if allow then
		return true
	end
	local now = DotaTime()
	if now - (bot._goingOnSkipLogAt or -999) >= Rules.LOG_GAP then
		bot._goingOnSkipLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s going-on-skip why=%s enemy=%s hp=%.2f enemyHp=%.2f ours=%d theirs=%d toKill=%.1f toDie=%.1f",
				now,
				shortName(bot),
				tostring(why),
				shortName(target),
				s.hp,
				s.targetHp,
				s.ours,
				s.theirs,
				math.min(toKill, 999),
				math.min(toDie, 999)
			)
		)
	end
	return false
end

return X
