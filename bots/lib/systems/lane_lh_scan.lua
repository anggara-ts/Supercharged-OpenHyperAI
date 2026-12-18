-- The enemy lane creeps the laning mode's last-hit pick looks at (#71, live game 184; rules and the why:
-- lane_lh_scan_rules.lua). The other users of mode_laning_generic.lua's enemyLaneCreeps (wave engage, cover count,
-- tower checks) keep its 800 list; only GetBestLastHitCreep gets the wider one.
-- [SHy-LANE] t= <hero> lh-scan radius= far= picked-far=   once a minute per bot: far = the most candidates beyond 800
-- in one scan that minute, picked-far = picks that switched to a creep beyond 800.
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_lh_scan_rules")

local X = {}

local function Stats(bot)
	local stats = bot._lhScanStats
	if stats == nil then
		stats = { radius = 0, far = 0, pickedFar = 0, logAt = DotaTime() + 60 }
		bot._lhScanStats = stats
	end
	return stats
end

local function MaybeLog(bot, stats)
	if DotaTime() < stats.logAt then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s lh-scan radius=%d far=%d picked-far=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			stats.radius,
			stats.far,
			stats.pickedFar
		)
	)
	stats.logAt = DotaTime() + 60
	stats.far, stats.pickedFar = 0, 0
end

-- The candidates: near (the 800 list) when the radius is the old one, else the enemy lane creeps within the radius.
function X.Creeps(bot, attackRange, near)
	local radius = Rules.Radius(attackRange)
	local stats = Stats(bot)
	stats.radius = radius
	if radius <= Rules.BASE then
		MaybeLog(bot, stats)
		return near
	end
	local creeps = bot:GetNearbyLaneCreeps(radius, true) or near or {}
	local dists = {}
	for _, creep in pairs(creeps) do
		if creep ~= nil and not creep:IsNull() then
			dists[#dists + 1] = GetUnitToUnitDistance(bot, creep)
		end
	end
	local far = Rules.FarCount(dists)
	if far > stats.far then
		stats.far = far
	end
	MaybeLog(bot, stats)
	return creeps
end

-- After the pick: counts a switch to a creep beyond 800.
function X.NotePick(bot, creep)
	if creep == nil or creep:IsNull() or not creep:IsAlive() then
		return
	end
	if bot._lhScanLast ~= creep then
		bot._lhScanLast = creep
		if GetUnitToUnitDistance(bot, creep) > Rules.BASE then
			Stats(bot).pickedFar = Stats(bot).pickedFar + 1
		end
	end
end

return X
