-- When each bot of a team picks its hero (#619). Pure functions for bots/hero_selection.lua.
--
-- The draft used to space a team's picks 6 s (Radiant) or 9 s (Dire) apart plus 1-3 s of jitter, starting 3 s after
-- the last human picked: headless game 282 took 35 s of game time from the first bot pick to the last. Maintainer
-- (2026-12-28): "if the human has picked a hero, can we make the remaining bots pick hero instantly? a game with all 10
-- bots should pick instantly. this may save our game time".
-- Now, once no human is still picking, the picks come GAP apart, the two teams in turn (Dire DIRE_OFFSET after
-- Radiant), so each pick still sees every pick made before it (the random pool scores against the enemy picks and
-- with the ally picks). A pick the engine did not take is tried again after 1 s (hero_selection.lua).
local PickTiming = {}

PickTiming.SETTLE = 0.5
PickTiming.GAP = 0.4
PickTiming.DIRE_OFFSET = 0.2

-- Pick times for slots 1..count of a team, from now. isDire: the team is Dire. Returns a list of times.
function PickTiming.Times(now, isDire, count)
	local times = {}
	local offset = isDire and PickTiming.DIRE_OFFSET or 0
	for slot = 1, count do
		times[slot] = now + PickTiming.SETTLE + (slot - 1) * PickTiming.GAP + offset
	end
	return times
end

return PickTiming
