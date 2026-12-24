-- Pure rules for holding a bot out of an enemy tower's reach during a push (PR #327, #324; no bot API calls, so
-- tests/test_tower_hold_rules.lua feeds them plain numbers). bots/lib/systems/push.lua reads the game and calls them
-- from the no-creep hold (Push.TowerNoCreepHoldThink), the hold after a step-out (Push.FrontWalkHoldThink) and the
-- push's creep pick (Push.StepOutCreepSkip).
local TowerHoldRules = {}

-- The out / hold band (game 242: the no-creep hold's act flickered out/hold about 9 times in 3 s for Shadow Demon at
-- t=761-763 and for Earthshaker at t=759-763, both about 990-1010 from the Radiant mid T1 of reach 868, then
-- `[SHy-STUCK] t=762 moved=45 path=1818`; Death Prophet the same at t=1281 and 2239). The old switch was one line at the
-- reach + 150, so a bot nudged across it flipped every think. Now a holding bot steps out only when nearer than the
-- reach + BAND_IN, a stepping-out bot keeps going until past the reach + BAND_OUT, it steps to the reach + BAND_TO
-- (past BAND_OUT, so the step ends), and an act stays DWELL seconds before the distance is read again. Inside the
-- reach itself a holding bot steps out at once. Choices, not game data.
TowerHoldRules.BAND_IN = 100
TowerHoldRules.BAND_OUT = 250
TowerHoldRules.BAND_TO = 300
TowerHoldRules.DWELL = 1.5

-- s: dist (bot to tower), reach (the tower's reach for this bot: attack range plus both hulls), prev ("out" | "hold",
-- nil: no hold at this tower in the last second), prevAge (seconds since prev started). Returns act ("out" | "hold")
-- and turn: "in-reach" (inside the reach: out at once), "dwell" (prev kept, too young to change), "band".
function TowerHoldRules.Band(s)
	local dist, reach = s.dist or math.huge, s.reach or 0
	if dist < reach then
		return "out", "in-reach"
	end
	if s.prev ~= nil and (s.prevAge or 0) < TowerHoldRules.DWELL then
		return s.prev, "dwell"
	end
	if dist < reach + TowerHoldRules.BAND_IN then
		return "out", "band"
	end
	if s.prev == "out" and dist < reach + TowerHoldRules.BAND_OUT then
		return "out", "band"
	end
	return "hold", "band"
end

-- A creep the push may not walk to while a bot is held out of a tower (#324 item 14, game 242 t=763-764: Earthshaker and
-- Shadow Demon, held out of the Radiant mid T1 after the team's step-out at t=760 (`front-hold why=group-step-out`),
-- took `step=hit-unit` on a melee creep next to the tower 1465 away and walked from 856 to 597 of it). A creep within
-- the tower's reach + CREEP_MARGIN is no target (Push.HELD_TOWER_MARGIN, the hold's own margin).
TowerHoldRules.CREEP_MARGIN = 150
function TowerHoldRules.CreepUnderTower(creepDist, reach)
	return (creepDist or math.huge) < (reach or 0) + TowerHoldRules.CREEP_MARGIN
end

-- Is the bot held out of a tower right now, and why? s: ownSince (seconds since this bot's own step-out at a tower of
-- this lane, nil: none), groupSince / groupTowerDist (the team's last step-out on this lane and the bot's distance to
-- its tower), holdSince (seconds since a tower hold, Push's out/hold band, last ran for this bot: the no-creep hold or
-- the hold after a step-out), holdSeconds (PushRules.FRONT_HOLD_SECONDS), holdRange (PushRules.FRONT_HOLD_RANGE).
-- Returns "step-out", "group-step-out", "tower-hold" or nil. The caller then lets a held bot go when our wave is at
-- that tower (WaveAtTower).
TowerHoldRules.HOLD_FRESH = 1
function TowerHoldRules.HeldWhy(s)
	local seconds = s.holdSeconds or 8
	if s.ownSince ~= nil and s.ownSince <= seconds then
		return "step-out"
	end
	if
		s.groupSince ~= nil
		and s.groupSince <= seconds
		and s.groupTowerDist ~= nil
		and s.groupTowerDist <= (s.holdRange or 2000)
	then
		return "group-step-out"
	end
	if s.holdSince ~= nil and s.holdSince <= TowerHoldRules.HOLD_FRESH then
		return "tower-hold"
	end
	return nil
end

-- Our wave is at the tower (the lane front within WAVE_AT_TOWER of it, PushRules.TOWER_NO_CREEP_FRONT_RANGE): the
-- tower has our creeps to shoot, so a held bot may hit creeps there again.
TowerHoldRules.WAVE_AT_TOWER = 600
function TowerHoldRules.WaveAtTower(frontToTower)
	return (frontToTower or math.huge) <= TowerHoldRules.WAVE_AT_TOWER
end

-- How near the tower the no-creep hold runs (PR #327, game 244 t=1508-1520: Bloodseeker, Techies and Io stood 6382-6971
-- from the Dire mid T2 of reach 868 at push desire 0.99 for 12 s, `tower-no-creep-hold act=hold past=5514-6103`, and all
-- three printed [SHy-STUCK] at t=1516: the hold had no distance limit, so it stood a bot wherever the push found it).
-- The hold runs within the reach + NEAR; farther, the push's own walk to the tower runs (act=far). A bot walking in
-- starts the hold only within the reach + NEAR - NEAR_IN, so a bot standing at the line does not flip between the two.
-- Choices, not game data.
TowerHoldRules.NEAR = 1500
TowerHoldRules.NEAR_IN = 100
-- s: dist (bot to tower), reach (the tower's reach for this bot), held (this bot's hold ran at this tower within
-- HOLD_FRESH). Returns tooFar, and farBy (dist - (reach + NEAR): above 0 is past the hold's range).
function TowerHoldRules.TooFar(s)
	local edge = (s.reach or 0) + TowerHoldRules.NEAR
	local limit = s.held and edge or edge - TowerHoldRules.NEAR_IN
	local dist = s.dist or math.huge
	return dist > limit, dist - edge
end

return TowerHoldRules
