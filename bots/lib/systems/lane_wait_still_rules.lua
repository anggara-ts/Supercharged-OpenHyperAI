-- Pure rules for standing still at the laning wait spot (#386 item 3, maintainer live game 122). No API calls: the API
-- side (lane_wait_still.lua) passes plain numbers, so tests/test_lane_wait_still_rules.lua can check them.
-- The wait spot at the end of the laning Think re-ordered a move to the spot + a random 100 every 0.3-0.9 s, so a waiting
-- laner never stood still. Standing still is worth something: Templar Assassin's innate Inner Peace (Valve datafeed
-- hero_id=46, templar_assassin_inner_peace: after time_until_meditation 0.2 s stationary and not taking damage, up to
-- max_hp_regen 2.7 HP/s and max_mana_regen 2.2 mana/s, reached after time_until_max_bonus 1.85 s) and Meld
-- (templar_assassin_meld: "invisible as long as she remains still").
local StillRules = {}

-- Within this of where the last move was going (or of the spot): stand still, no new order.
StillRules.ARRIVE = 100
-- While standing still: a new move only when the spot moved more than this from the held one, or the bot was pushed
-- more than PUSHED from where it stopped.
StillRules.SPOT_SHIFT = 150
StillRules.PUSHED = 150

-- s: { meld (the bot has modifier_templar_assassin_meld), attacking (its current order is an attack another laning rule
-- gave, e.g. a harass hit: the old wait move replaced it within 0.9 s, so does this one), holding (it stands still at a
-- held spot), shift (held spot to the new spot), moved (the bot to where it stopped), toDest (the bot to where its last
-- move was going, or to the spot) }. Returns act ("still" | "move" | "meld": no order, Meld keeps her invisible only
-- while still) and why for a move ("attack" | "shift" | "pushed" | "walk").
function StillRules.Decide(s)
	if s.meld then
		return "meld"
	end
	if s.attacking then
		return "move", "attack"
	end
	if s.holding then
		if (s.shift or 0) > StillRules.SPOT_SHIFT then
			return "move", "shift"
		end
		if (s.moved or 0) > StillRules.PUSHED then
			return "move", "pushed"
		end
		return "still"
	end
	if (s.toDest or math.huge) <= StillRules.ARRIVE then
		return "still"
	end
	return "move", "walk"
end

-- The wait-still line when a still wait ends: only one of at least MIN_SECS, at most every LOG_GAP s per bot.
StillRules.MIN_SECS = 1
StillRules.LOG_GAP = 5
function StillRules.ShouldLog(secs, now, nextAt)
	return (secs or 0) >= StillRules.MIN_SECS and now >= (nextAt or -math.huge)
end

return StillRules
