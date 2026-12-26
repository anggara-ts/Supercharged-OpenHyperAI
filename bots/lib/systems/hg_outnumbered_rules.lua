-- Pure rule: hold the high-ground outnumbered cut (#294, PR #548; maintainer 2026-12-24: "yes to both"). No API calls:
-- defend.lua (Defend.GetDefendDesireHelper) passes the raw reading and the game time, so
-- tests/test_hg_outnumbered_rules.lua can check it.
-- The cut: with enemy heroes on our high ground, 2+ enemy heroes last seen within 2000 of the bot, as many or more
-- than its allies within 1600 and the fight not ours (Fu.WeAreStronger), the bot's defend desire drops to a tenth or a
-- fifth of its maximum (`mid=0.06(hg-outnumbered)`). It was read fresh on every think, and at the edge of those counts it
-- flipped. Game 242, t=2770-2776: Io at full HP, two allies near, two or three enemy heroes on the high ground; its
-- defend desire on its assigned lane (mid) went 0.55 (t=2770) / cut (2771-2773: a 0.17 retreat won, 0.06 at 2772) /
-- 0.55 (2774) / cut (2775) / 0.55 (2776). It turned back and forth instead of either defending or leaving, and the
-- base siege had five enemy heroes at t=2781 (Io hit alone at 51% HP at t=2784).
-- Now a cut that fired stays until HOLD seconds have passed with no cut reading. The hold keeps the safe side, like
-- DefendLaneRules.LaneStayBack at the T1s (stay back until even for LANE_EVEN_SECONDS = 3): the low desire only lets
-- the other modes win, so it never holds a bot in place, and the retreat and survival rules win as they did under the
-- cut itself (no early release is needed for them). The last stand (no cut there) ends the hold at once (End).
local HgOutnumberedRules = {}

-- Seconds with no cut reading before the plain desire comes back. A choice: game 242's clear reads inside the flip
-- lasted 1 s (t=2774, t=2776), and the T1 lane-back uses 3 s for the same kind of flip (game 069).
HgOutnumberedRules.HOLD = 3

-- One reading for one bot.
--   state  { at = the last cut reading, since = when this cut started } ({} when none; changed in place)
--   fired  the cut's own conditions hold now
--   now    game time
-- Returns cut (true: give the cut desire), held (true: the cut's conditions are clear now and only the hold cuts),
-- left (seconds the hold has left, 0 when not held) and ended (nil, or { why = "clear", secs = how long the cut
-- lasted } on the reading that ends it).
function HgOutnumberedRules.Step(state, fired, now)
	if fired then
		if state.at == nil then
			state.since = now
		end
		state.at = now
		return true, false, 0, nil
	end
	if state.at == nil then
		return false, false, 0, nil
	end
	local age = now - state.at
	if age >= 0 and age < HgOutnumberedRules.HOLD then
		return true, true, HgOutnumberedRules.HOLD - age, nil
	end
	return false, false, 0, HgOutnumberedRules.End(state, "clear", now)
end

-- The cut cannot apply any more (why: "last-stand", or "no-hg": no enemy hero on our high ground). Returns nil when no
-- cut was on, else { why, secs } and clears the state.
function HgOutnumberedRules.End(state, why, now)
	if state.at == nil then
		return nil
	end
	local stop = math.min(now, state.at + HgOutnumberedRules.HOLD)
	local ended = { why = why, secs = math.max(0, stop - (state.since or state.at)) }
	state.at, state.since = nil, nil
	return ended
end

return HgOutnumberedRules
