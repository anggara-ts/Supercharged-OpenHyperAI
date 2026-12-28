-- Pure rule for an enemy hero near the Roshan gather's rally (mode_roshan_generic.lua Think, RallyThreat). No bot API.
local RoshanRallyRules = {}

-- s = { enemyNear (an enemy hero within 1200 of the bot), seenNear (one seen within 1400 in the last 2.5 s), hit (a
-- hero hit the bot within 2 s), run (more of them than us near, or we are not stronger there) }. Returns act, restart:
--   "none"    nothing near: the gather goes on;
--   "run"     step away from them toward our fountain (restarts the gather's clock);
--   "fight"   attack the enemy within 1200 (restarts the clock);
--   "back"    hit by a hero we can't see: 400 toward our fountain (restarts the clock);
--   "walk-on" a hero only seen 1200 to 1400 away who is no threat (run is false): the walker goes on and the clock
--             keeps running. #404 (game 253, 34:24-34:41): Radiant's five stood 3350 from the pit under Smoke for 13 s,
--             and such a sighting sent a walker 400 back and restarted the gather 39 times in that game.
function RoshanRallyRules.Act(s)
	if s == nil or not (s.enemyNear or s.seenNear or s.hit) then
		return "none", false
	end
	if s.run then
		return "run", true
	end
	if s.enemyNear then
		return "fight", true
	end
	if s.hit then
		return "back", true
	end
	return "walk-on", false
end

return RoshanRallyRules
