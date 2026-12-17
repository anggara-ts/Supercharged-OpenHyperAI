-- A contested early start (#71, games 186-188; rules: LastHitRules.EarlyContested and LastHitRules.ContestAct). The API
-- side of the last-hit pick (mode_laning_generic.lua GetBestLastHitCreep): the visible enemy ranged heroes' gaps to a
-- creep, and one log line. Denies stopped using it in game 188 (deny_timing.lua).
--   [SHy-LH] t= <hero> lh-skip why=contested|prepos kind=lh act=skip|sure-only|move|hold hp= hits= enemy= gap=
--     why=contested act=skip: an early pick dropped, no move; act=sure-only: a sure pick timed with no early swing.
--     why=prepos (game 188): an early pick at LastHitRules.PREPOS_HITS+ of our hits; act=move: the bot walks to its
--     attack spot (range - 50, away from the enemies) for the later sure hit; act=hold: already in range, no swing.
--     hits= the creep's HP in our hits; enemy= the nearest contesting hero; gap= its distance to the creep less its
--     attack range. At most every 3 s per bot.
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

-- why: "contested" (default) or "prepos".
function X.Log(bot, kind, act, creep, ourHit, name, gap, why)
	local now = DotaTime()
	if now < (bot._lhContestLogAt or -99) then
		return
	end
	bot._lhContestLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s lh-skip why=%s kind=%s act=%s hp=%d hits=%.2f enemy=%s gap=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why or "contested",
			kind,
			act,
			creep:GetHealth(),
			creep:GetHealth() / math.max(1, ourHit or 1),
			name or "-",
			gap or -1
		)
	)
end

-- The pick's pre-position candidate (#71, game 188), kept for this frame only (GameTime): Think reads it when no last
-- hit or deny was ordered. Among several, the one closest to a sure read (fewest of our hits) wins.
function X.NotePrepos(bot, candidate)
	bot._lhPrepos = candidate
	if candidate ~= nil then
		candidate.at = GameTime()
	end
end

-- This frame's candidate, or nil. maxWalk: no pre-position walk longer than this past the attack range.
function X.Prepos(bot, attackRange, maxWalk)
	local prepos = bot._lhPrepos
	if prepos == nil or prepos.at ~= GameTime() or not Fu.IsValid(prepos.creep) or not prepos.creep:IsAlive() then
		return nil
	end
	if GetUnitToUnitDistance(bot, prepos.creep) > attackRange + (maxWalk or 600) then
		return nil
	end
	return prepos
end

return X
