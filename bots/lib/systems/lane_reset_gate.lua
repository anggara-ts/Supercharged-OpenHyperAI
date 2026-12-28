-- The harass "reset" hit's position gate (#469; rules and evidence: lane_reset_gate_rules.lua). Called from the laning
-- harass code before a reset hit: X.Block(bot, lane, allyCreeps) returns nil (the reset may go) or why.
-- Log:
-- [SHy-HARASS] t= <hero> reset-skip why=ahead|heroes covering= heroes= hp=   at most every LOG_GAP s per bot
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_reset_gate_rules")
local CoverCount = require(GetScriptDirectory() .. "/lib/systems/lane_cover_count")

local X = {}

local function heroesNear(bot)
	local count = 0
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and enemy:CanBeSeen()
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(bot, enemy) <= Rules.HERO_RADIUS
		then
			count = count + 1
		end
	end
	return count
end

local function decide(bot, lane, allyCreeps)
	local covering, _, ahead = CoverCount.Count(bot, allyCreeps, lane)
	local s = { ahead = ahead, covering = covering, heroes = heroesNear(bot), hp = Fu.GetHP(bot) }
	return Rules.Block(s), s
end

function X.Block(bot, lane, allyCreeps)
	local ok, why, s = pcall(decide, bot, lane, allyCreeps)
	if not ok or why == nil then
		return nil
	end
	local now = DotaTime()
	if now - (bot._resetSkipLogAt or -999) >= Rules.LOG_GAP then
		bot._resetSkipLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-HARASS] t=%.0f %s reset-skip why=%s covering=%d heroes=%d hp=%.2f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				s.covering or 0,
				s.heroes or 0,
				s.hp or 0
			)
		)
	end
	return why
end

return X
