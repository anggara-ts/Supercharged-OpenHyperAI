-- Roshan take: two pure rules for mode_roshan_generic.lua (#404, maintainer decisions Q41 / Q42 of 2026-12-29). No bot
-- API calls, so tests/test_roshan_take_rules.lua runs them with the game's numbers.
local RoshanTakeRules = {}

-- Q41: a committed take goes on while its group holds a clear pit. The group is counted within the gather's grouped
-- ring (GatherCampRules.GROUP_RING, 2100), not the 1600 pit ring: game 314 t=2495, Dire committed 4 of 4 and dropped
-- the take as `even(4v5)` in the same second, with the group standing 1316-1687 from the pit at the rally (an enemy
-- had just respawned). The fresh-take numbers rule is not asked again; an enemy hero seen at the pit still ends it
-- (the contested check runs before this rule, and this rule needs the pit empty of enemy heroes).
RoshanTakeRules.COMMIT_HOLD_RING = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules").GROUP_RING
-- The group a committed take needs to go on: the same 3 as the committed in-pit rule it widens.
RoshanTakeRules.COMMIT_HOLD_GROUP = 3

-- committed: this bot's take is committed. group: our heroes within COMMIT_HOLD_RING of the pit. enemiesInPit: enemy
-- heroes seen within 1600 of the pit in the last few seconds. Returns true when the take goes on.
function RoshanTakeRules.CommitGroupHolds(committed, group, enemiesInPit)
	return committed == true and (group or 0) >= RoshanTakeRules.COMMIT_HOLD_GROUP and (enemiesInPit or 0) == 0
end

-- Q42: the gather's minimum group. 4 in the early game, 3 in the mid game, 2 in the late game; in the late game with
-- every enemy alive, as many as they have alive, at most 4 (game 131: every 2-man late take with all five enemies
-- alive was contested). phase: "early" | "mid" | "late". enemiesAlive / enemyCount: their living heroes / their team
-- size. Returns the minimum and true when the every-enemy-alive rule raised it.
RoshanTakeRules.LATE_MIN = 2
RoshanTakeRules.ALL_ALIVE_MAX = 4
function RoshanTakeRules.GatherMinimum(phase, enemiesAlive, enemyCount)
	if phase == "late" then
		local alive, count = enemiesAlive or 0, enemyCount or 0
		if count > 0 and alive >= count then
			local raised = math.min(RoshanTakeRules.ALL_ALIVE_MAX, alive)
			if raised > RoshanTakeRules.LATE_MIN then
				return raised, true
			end
		end
		return RoshanTakeRules.LATE_MIN, false
	elseif phase == "mid" then
		return 3, false
	end
	return 4, false
end

return RoshanTakeRules
