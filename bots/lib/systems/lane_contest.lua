-- A contested early start (#71, games 186-187; rule: LastHitRules.EarlyContested). The API side shared by the last-hit
-- pick (mode_laning_generic.lua GetBestLastHitCreep) and the deny pick (deny_timing.lua X.Pick): the visible enemy
-- ranged heroes' gaps to a creep, and one log line.
--   [SHy-LH] t= <hero> lh-skip why=contested kind=lh|deny act=skip|sure-only hp= hits= enemy= gap=
--     act=skip: an early pick dropped; act=sure-only: a sure pick timed with no early swing. hits= the creep's HP in
--     our hits; enemy= the nearest contesting hero; gap= its distance to the creep less its attack range. At most
--     every 3 s per bot.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")

local X = {}

-- enemies: the visible enemy heroes near the bot (Fu.GetNearbyHeroes). Returns the gaps list, and the nearest
-- contesting hero's name and gap (nil when none).
function X.HeroGaps(enemies, creep)
	local gaps, nearName, nearGap = {}, nil, nil
	for _, hero in pairs(enemies or {}) do
		if Fu.IsValidHero(hero) and not hero:IsIllusion() then
			local range = hero:GetAttackRange() or 0
			if range > LastHitRules.CONTEST_MIN_RANGE then
				local gap = GetUnitToUnitDistance(hero, creep) - range
				gaps[#gaps + 1] = gap
				if nearGap == nil or gap < nearGap then
					nearGap = gap
					nearName = string.gsub(hero:GetUnitName(), "npc_dota_hero_", "")
				end
			end
		end
	end
	return gaps, nearName, nearGap
end

-- True (and the nearest hero's name and gap) when an early swing on creep is contested.
function X.Contested(enemies, creep, ourHit)
	if not Fu.IsValid(creep) or (ourHit or 0) <= 0 then
		return false
	end
	if creep:GetHealth() <= ourHit * LastHitRules.CONTEST_HITS then
		return false
	end
	local gaps, name, gap = X.HeroGaps(enemies, creep)
	return LastHitRules.EarlyContested(creep:GetHealth(), ourHit, gaps), name, gap
end

function X.Log(bot, kind, act, creep, ourHit, name, gap)
	local now = DotaTime()
	if now < (bot._lhContestLogAt or -99) then
		return
	end
	bot._lhContestLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s lh-skip why=contested kind=%s act=%s hp=%d hits=%.2f enemy=%s gap=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			kind,
			act,
			creep:GetHealth(),
			creep:GetHealth() / math.max(1, ourHit or 1),
			name or "-",
			gap or -1
		)
	)
end

return X
