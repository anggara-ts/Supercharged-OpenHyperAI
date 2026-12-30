-- The laning-phase flag and the laning desire's early returns (#352). Pure rules: callers pass plain numbers and
-- strings, so tests/test_lane_phase_rules.lua can check them. bots/lib/systems/lane_phase.lua reads the towers and keeps
-- the answer per bot. LanePhaseRules.LogZero is the one function that prints: it decides through ZeroLogDue.
local LanePhaseRules = {}

-- The laning phase, per bot (maintainer decision 2026-12-29 on #352, Q16): from the horn until a T1 of the bot's own
-- lane falls, ours or theirs (the lane is broken, the waves stop meeting in the middle), and at most to BACKSTOP. No
-- level rule and no net-worth rule, for every hero (the override laning list's 9:00 / 12:00 / 15:00 level rules are
-- gone too). Evidence (games 306-313, the 7 finished or long ones): the first T1 fell at 11:03, 13:11, 13:39, 14:02,
-- 14:51, 15:12 and 15:17, and every core (pos 1-3) reached level 12 (`[SHy-SKILL] ranks-12`) only after that game's
-- first T1 fell (19:41 to 33:48), so a level rule would never decide. The 15:00 backstop is about the latest first-T1
-- fall: in 5 of those 7 games one lane kept both T1s past 21:00. Before #352 the phase was the clock alone (to 10:00).
-- Before the horn it stays false, as it always was.
LanePhaseRules.BACKSTOP = 15 * 60
-- The towers are read at most once per this many seconds per bot (lane_phase.lua); a phase that ended stays ended.
LanePhaseRules.RECHECK = 1

-- time: DotaTime(). ourT1Up / theirT1Up: our / their T1 of the bot's lane stands (true when the bot has no lane: then
-- only the backstop ends it). Returns on and why ("pre-horn" | "on" | "t1-fell" | "backstop") and, for t1-fell,
-- which T1 is down ("ours" | "theirs" | "both").
function LanePhaseRules.Phase(time, ourT1Up, theirT1Up)
	if (time or 0) < 0 then
		return false, "pre-horn"
	end
	if not ourT1Up or not theirT1Up then
		local side = (not ourT1Up and not theirT1Up) and "both" or (not ourT1Up and "ours" or "theirs")
		return false, "t1-fell", side
	end
	if time > LanePhaseRules.BACKSTOP then
		return false, "backstop"
	end
	return true, "on"
end

-- For a rule that took the clock's 10:00 before #352: the bot's own flag when the caller has it (true / false), else
-- the old clock rule (callers without a bot, and the older tests). clockOn: that old rule's answer.
function LanePhaseRules.Or(flag, clockOn)
	if flag ~= nil then
		return flag == true
	end
	return clockOn == true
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
