-- Game 184 fix: a badly lost lane duel (DuelRules.LaneEdge, set on bot._laneEdge by the duel read) keeps the laner
-- out of the enemy hero's attack range + DuelRules.EDGE_PAD. Called from the laning Think before its last hits; a creep
-- in range that our next hit kills (a sure last hit or deny) is left to the laning Think.
-- [SHy-FIGHT] t= <hero> duel-edge-step target= dist= reach= hp= (at most every 3s per bot).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DuelRules = require(GetScriptDirectory() .. "/lib/systems/duel_rules")

local X = {}

local function SureCreepInRange(bot)
	local damage = bot:GetAttackDamage()
	local reach = bot:GetAttackRange() + 50
	for _, enemies in ipairs({ true, false }) do
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(1600, reach + 100), enemies) or {}) do
			if
				Fu.IsValid(creep)
				and GetUnitToUnitDistance(bot, creep) <= reach
				and creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL) >= creep:GetHealth()
				and (enemies or creep:GetHealth() / math.max(1, creep:GetMaxHealth()) < 0.5)
			then
				return true
			end
		end
	end
	return false
end

-- Returns true when it ordered the step out (the laning Think then ends for this frame).
function X.Apply(bot)
	local edge = bot._laneEdge
	if edge == nil or DotaTime() - edge.at > DuelRules.EDGE_KEEP then
		return false
	end
	local target = edge.target
	if not Fu.IsValidHero(target) or not target:CanBeSeen() then
		return false
	end
	local reach = target:GetAttackRange() + target:GetBoundingRadius() + bot:GetBoundingRadius() + DuelRules.EDGE_PAD
	local dist = GetUnitToUnitDistance(bot, target)
	if dist >= reach or SureCreepInRange(bot) then
		return false
	end
	local from = target:GetLocation()
	local away = bot:GetLocation() - from
	local length = math.max(1, math.sqrt(away.x * away.x + away.y * away.y))
	local spot = from + Vector(away.x / length, away.y / length, 0) * (reach + 50)
	bot:Action_MoveToLocation(spot)
	if DotaTime() >= (bot._duelEdgeLogAt or -999) then
		bot._duelEdgeLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-edge-step target=%s dist=%d reach=%d hp=%.2f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
				dist,
				reach,
				Fu.GetHP(bot)
			)
		)
	end
	return true
end

return X
