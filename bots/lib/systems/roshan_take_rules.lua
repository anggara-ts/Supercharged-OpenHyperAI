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

-- A committed take under 80% Roshan HP keeps its own call while its group holds a clear pit (#658 failed item 2,
-- headless game 325 t=1909-1964). The finish ramp (0.9 at 80% Roshan HP up to 1.0 at 0) answered 0.90 at 79%, under
-- the 0.96 the committed take answered above 80% (the gather call, GetDesire's `final = 0.96`): team roam's
-- special-unit rule at 0.95 took Invoker, Magnus and Io out of the pit (t=1920-1922, `called-elsewhere mode=16
-- modeDesire=0.95 desire=0.90 why=finishing`), and the two-hitter counts then dropped the take as few-hitters
-- (t=1924-1925) and finish-no-dps (t=1928-1951) with no enemy hero at the pit, Roshan from 1.00 to 0.50, no kill. The
-- second take (t=2056) dropped few-hitters at 67% while the committed group (dist 473-1503) was still walking in.
-- While the commit holds (CommitGroupHolds: 3+ of ours within the ring, no enemy hero at the pit) and this bot stands
-- within the ring, the finish answer is at least COMMIT_CALL, and the few-hitters / finish-no-dps counts do not drop it.
-- What already beat the committed take above 80% (a rune at 0.97, a human's order, a hard retreat, an attack above
-- 0.96, a ward in hitting range at 1.1-1.25) still beats it; the step-out and leave-hp cuts still apply after it.
RoshanTakeRules.COMMIT_CALL = 0.96

-- committed / group / enemiesInPit: as CommitGroupHolds. botDist: this bot's distance to the take location.
-- finishDesire: the finish ramp's answer. Returns true and the desire when the committed finish goes on, else false.
function RoshanTakeRules.CommitFinishKeeps(committed, group, enemiesInPit, botDist, finishDesire)
	if not RoshanTakeRules.CommitGroupHolds(committed, group, enemiesInPit) then
		return false, nil
	end
	if type(botDist) ~= "number" or botDist > RoshanTakeRules.COMMIT_HOLD_RING then
		return false, nil
	end
	return true, math.max(finishDesire or 0, RoshanTakeRules.COMMIT_CALL)
end

-- The commit timer of a take under way (goodnight 2027-01-02 decision D3, #658 items 2 and 7, #594 item 12). A commit
-- lasts 25 s (mode_roshan_generic.lua Think, roshan_team_commit.lua COMMIT_FOR), and its renewal in GetDesire runs only
-- above 80% Roshan HP (it sits after the finish branch, and needs 3 within 1600 and 2 hitting). So a take under 80%
-- lost its commit mid-take, and the finish checks then dropped it on their counts with no enemy hero at the pit:
--   game 329: `commit` for all five at t=1984; at t=2009 (25 s later) four bots 189-283 from Roshan at 37% dropped
--   `finish-unsafe(pit=1 foes=0)`, then `finish-no-dps>step-out` at 27-20%, the team leave at 19% (ttk=16), no kill.
--   game 321 t=1795: five bots 195-318 from Roshan at 59%, the same drop.
-- The renewal: the safety check runs as a finish (finishing), the commit hold passes (CommitGroupHolds: 3+ of ours in
-- the ring, no enemy hero seen at the pit), under EXTEND_LEFT seconds of the commit are left, Roshan is seen now or was
-- seen by the team within EXTEND_SEEN seconds (a group standing at a pit he has left stops renewing), and 1 or more of
-- ours hits him or stepped out of his reach in the last few seconds (RoshanRotate.RecentlyOut). No healthy count: the
-- step-out and leave-hp cuts, the team-drop commit-end and the nobody-healthy team leave still end a take nobody tanks.
RoshanTakeRules.EXTEND_LEFT = 8
RoshanTakeRules.EXTEND_FOR = 10
RoshanTakeRules.EXTEND_SEEN = 5

-- finishing: the safety check's finishing argument. holds: CommitGroupHolds' answer. left: seconds of the commit left.
-- seenAge: seconds since the team last saw Roshan (0: seen now; nil: no reading). hitting: ours hitting him or stepped
-- out lately. Returns extend (bool), why ("extend" | "not-finishing" | "no-hold" | "time-left" | "unseen" | "no-hitter").
function RoshanTakeRules.CommitExtendLow(finishing, holds, left, seenAge, hitting)
	if finishing ~= true then
		return false, "not-finishing"
	end
	if holds ~= true then
		return false, "no-hold"
	end
	if type(left) ~= "number" or left >= RoshanTakeRules.EXTEND_LEFT then
		return false, "time-left"
	end
	if type(seenAge) ~= "number" or seenAge > RoshanTakeRules.EXTEND_SEEN then
		return false, "unseen"
	end
	if (hitting or 0) < 1 then
		return false, "no-hitter"
	end
	return true, "extend"
end

-- Team roam's special-unit rule yields to that take (game 325: Invoker's `pack mode=team_roam spot=roshan` at t=1919
-- came in the same second Roshan read 0.85-0.79, so the pull may have started above 80% too, where the floor above
-- does not reach once team roam holds the active mode). While the Roshan mode stamped this bot in the ring of a
-- committed take on a clear pit within the last CLEAR_PIT_FRESH seconds (bot._roshClearPitAt, set by the commit hold),
-- a special unit answered under 1.0 is left: that is every ward out of hitting range (the deward rule: 0.95 beyond
-- attack range + 350, special_units.lua DewardJudge) and the other units' even-fight answers. A ward in hitting range
-- (1.1 / 1.25) and the Shadow Shaman ward escape stay.
RoshanTakeRules.CLEAR_PIT_FRESH = 1
RoshanTakeRules.SPECIAL_UNIT_KEEP = 1.0

-- clearPitAt: bot._roshClearPitAt. now: DotaTime(). desire / why: the special-unit answer and its bot._specialUnitWhy.
function RoshanTakeRules.SpecialUnitYields(clearPitAt, now, desire, why)
	if type(clearPitAt) ~= "number" or type(now) ~= "number" or now - clearPitAt > RoshanTakeRules.CLEAR_PIT_FRESH then
		return false
	end
	if type(desire) ~= "number" or desire <= 0 or desire >= RoshanTakeRules.SPECIAL_UNIT_KEEP then
		return false
	end
	return why ~= "serpent-escape"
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
