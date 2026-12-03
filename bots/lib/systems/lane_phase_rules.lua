-- The laning-phase flag and the laning desire's early returns (#352). Pure rules: callers pass plain numbers and
-- strings (and one function for a value that is costly to read), so tests/test_lane_phase_rules.lua can check them.
-- LanePhaseRules.LogZero is the one function that prints: it decides through ZeroLogDue.
local LanePhaseRules = {}

-- The laning phase ends at 10:00: the flag's old end (mode_laning_generic.lua set it only in its branches up to
-- 10:00; its 10:00-12:00 branch for level 11 or lower ran the desire at 0.2 with the flag off). It is a fact about the
-- game clock, not about which branch the laning desire took: game 107 (0:20-1:16) an early return (laning desire 0)
-- also cleared the flag for all five Dire bots, and the farm mode's idle fallback walked them away from their lanes.
-- Not extended to 12:00 at level 11 or lower: in game 106 all ten bots were level 4-8 at 10:00-11:00, so that would
-- keep every reader's laning rules (push, defend, farm, spells) two minutes longer for everyone. Before the horn it
-- stays false, as it always was (the laning desire returned before setting it).
LanePhaseRules.PHASE_END = 10 * 60
function LanePhaseRules.InLanePhase(time)
	return time >= 0 and time <= LanePhaseRules.PHASE_END
end

-- The heroes on the override laning list (Utils.BuggyHeroesDueToValveTooLazy, override_generic/mode_laning_generic.lua)
-- keep that file's thresholds: to 12:00 at level 11 or lower, to 15:00 at level 15 or lower while the cores' average
-- net worth is under 12000. time is already scaled for turbo by the caller (x1.65, as that file does).
-- coresNetworth: a function, read only when the 15:00 rule needs it.
function LanePhaseRules.InOverrideLanePhase(time, level, coresNetworth)
	if time < 0 then
		return false
	end
	if time <= 10 or time <= 9 * 60 and level <= 7 or time <= 12 * 60 and level <= 11 then
		return true
	end
	return time <= 15 * 60 and level <= 15 and coresNetworth ~= nil and coresNetworth() < 12000
end

-- Enemy units that are no threat to our Ancient, left out of Fu.GetEnemiesAroundLoc's threat score. Earth Spirit's
-- Stone Remnant is a unit of his team that lasts 60s (Valve datafeed, hero_id=107: earth_spirit_stone_caller
-- "duration" 60). Game 107: Dire's laning desire was 0 for all five bots from about 0:20 to 1:16, right after Earth
-- Spirit chased Zeus past the Dire mid T2 at 0:14-0:17, and at 0:30 a Dire bot's unit survey listed two enemy
-- npc_dota_earth_spirit_stone units ([SHy-WATCHER] unit-survey list=enemy-other); the zero ended 60s later.
LanePhaseRules.HARMLESS_UNITS = { "earth_spirit_stone" }
function LanePhaseRules.IsHarmlessNearAncient(unitName)
	if unitName == nil then
		return false
	end
	for _, part in ipairs(LanePhaseRules.HARMLESS_UNITS) do
		if string.find(unitName, part, 1, true) then
			return true
		end
	end
	return false
end

-- [SHy-LANE] desire-zero: print when the reason differs from the last printed one (why = nil: the normal branches,
-- printed as desire-back), at most once every ZERO_LOG_GAP seconds per bot, so a reason that flaps (low HP, a hit)
-- never prints every think. state: { why = last printed reason or nil, at = when }.
LanePhaseRules.ZERO_LOG_GAP = 4
function LanePhaseRules.ZeroLogDue(state, why, now)
	if state.why == why then
		return false
	end
	return state.at == nil or now - state.at >= LanePhaseRules.ZERO_LOG_GAP
end

-- Notes the laning desire's reason on the bot (why = nil for the normal branches) and prints when ZeroLogDue says so.
-- detail: nil, or a function returning " key=value ..." (built only when the line prints). Returns des.
-- Only in the laning phase (bot.isInLanePhase) and its one phase-end line: after it the laning desire is 0 anyway, and
-- a late-game reason that comes and goes (enemies at our Ancient) would only add noise.
function LanePhaseRules.LogZero(bot, why, des, detail)
	if not bot.isInLanePhase and why ~= "phase-end" then
		return des
	end
	local state = bot._laneZeroLog
	if state == nil then
		state = { why = nil, at = nil }
		bot._laneZeroLog = state
	end
	local now = DotaTime()
	if not LanePhaseRules.ZeroLogDue(state, why, now) then
		return des
	end
	local hero = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	local after = state.at ~= nil and now - state.at or 0
	if why == nil then
		print(
			string.format("[SHy-LANE] t=%.0f %s desire-back prev=%s after=%.0f", now, hero, tostring(state.why), after)
		)
	else
		local extra = ""
		if detail ~= nil then
			local ok, text = pcall(detail)
			extra = ok and text or (" detail-error=" .. tostring(text))
		end
		print(
			string.format(
				"[SHy-LANE] t=%.0f %s desire-zero why=%s des=%.2f prev=%s after=%.0f%s",
				now,
				hero,
				why,
				des or 0,
				tostring(state.why or "-"),
				after,
				extra
			)
		)
	end
	state.why, state.at = why, now
	return des
end

return LanePhaseRules
