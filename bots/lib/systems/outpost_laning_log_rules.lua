-- Pure rule for [SHy-OUTPOST] laning-take (outpost_laning_log.lua, #71). No API calls: tests/test_outpost_laning_log_rules.lua
-- checks it.
local Rules = {}

-- Only desires that can beat the laning mode (laning reads 0.30 after any hero hit, 0.45-0.79 otherwise).
Rules.MIN_DESIRE = 0.5
-- At most one line per this many seconds per bot while the branch stays the same.
Rules.GAP = 5

-- state: { why, at } of the last line for this bot. Returns true when a line is due.
function Rules.ShouldLog(state, now, why, desire, inLanePhase)
	-- inLanePhase: the bot's own laning phase (#352: until a T1 of its lane falls, at most 15:00; was also cut at 10:00).
	if not inLanePhase or (now or 0) < 0 or (desire or 0) < Rules.MIN_DESIRE then
		return false
	end
	state = state or {}
	if state.why ~= why then
		return true
	end
	return (now or 0) >= (state.at or -math.huge) + Rules.GAP
end

return Rules
