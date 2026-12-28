-- Pure rules for the laning wait spot's distance behind our lane front (mode_laning_generic.lua LaneStandOff). No API
-- calls, so tests/test_lane_standoff_rules.lua can check them.
-- The stand-off was max(attack range, 250, the farthest enemy laner's attack range): a ranged laner waited at the very
-- edge of its own range from our front creep. Maintainer, live game 173: "sniper still standing too far from the
-- front-most ally creep when laning, less likely to deny". Game 173 (Sniper vs Sniper, range 550 at levels 1-2 and 710
-- later): 7 Sniper denies skipped walk-late before 9:10, from 645-808 away.
-- Now a ranged laner (attack range above LaneTowerRules.SHORT_RANGE, 425; short-range laners keep CloseStandOff) at
-- CLOSER_HP or more waits INSIDE its range from the front: max(attack range - INSIDE, MIN), so the front creep is in
-- range for a deny. This trades some harass exposure (the enemy laner's range is no longer kept) for denies, by the
-- maintainer's request. Under CLOSER_HP the old stand-off stays.
local StandOffRules = {}

StandOffRules.RANGED_FROM = 425 -- LaneTowerRules.SHORT_RANGE: at or below it the short-range rules apply
StandOffRules.CLOSER_HP = 0.6
StandOffRules.INSIDE = 150
StandOffRules.MIN = 400

-- The closer stand-off for this laner, or nil (keep the old one). attackRange: the bot's; hp: its HP ratio.
function StandOffRules.Ranged(attackRange, hp)
	if (attackRange or 0) <= StandOffRules.RANGED_FROM then
		return nil
	end
	if (hp or 0) < StandOffRules.CLOSER_HP then
		return nil
	end
	return math.max(attackRange - StandOffRules.INSIDE, StandOffRules.MIN)
end

return StandOffRules
