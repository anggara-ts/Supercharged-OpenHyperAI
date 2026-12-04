-- Pure rules for a free enemy wave in the laning mode (#71, live game on build 56070de, 0:38-2:00). No API calls: the
-- API side (lane_free_wave.lua) passes plain tables, so tests/test_lane_free_wave_rules.lua can check them.
-- Dire's Huskar and Spirit Breaker pulled the Radiant bottom wave's aggro (#356), so the Dire wave had no creeps to
-- fight and walked to the Radiant T1 ([SHy-LANE] lh-tower at t=53 and t=99). Dark Willow and Sniper only waited for
-- last hits ([SHy-LH] deny-skip why=walk-late, cancel why=survives): with nothing else hitting those creeps the
-- last-hit timing held a swing that never became sure. A wave like that is free damage: hit it.
local FreeWaveRules = {}

-- Enemy lane creeps within the bot's attack range plus this count as in front of it.
FreeWaveRules.REACH_PAD = 200
-- Our wave is back when one of our lane creeps is within this of one of those creeps.
FreeWaveRules.OURS_RADIUS = 700
-- An enemy hero within his attack range plus this of the bot is set to punish a hit on the creeps.
FreeWaveRules.HERO_PAD = 300
-- A support with a core next to it leaves the kills to the core: it hits only creeps above this many of its hits.
FreeWaveRules.LEAVE_HITS = 2

-- s: {
--   creeps    { hp, dist (to the bot), onBot (its attack target is the bot), ours (our lane creeps within OURS_RADIUS
--             of it), inTower (within our tower's attack range), blocked (by an enemy tower, the tower-exit zone or a
--             deep tower: never a target) } for each enemy lane creep near
--   range     the bot's attack range
--   damage    the bot's attack damage
--   towerFights  our tower shoots a creep of this wave: the last-hit timing predicts its shots, so not free
--   botBlocked  the bot stands in an enemy tower's reach (the laning rules walk it out)
--   threat    an enemy hero is within his attack range + HERO_PAD of the bot
--   allies    allied heroes near (the bot included), enemies: enemy heroes near
--   busy      the bot is on a deliberate aggro (harass-and-reset, aggro pull) that steps back on its own
--   swingOut  a last-hit swing of the per-frame timing is going out now (a wind-up or a decided release), or team
--             roam's last-hit overlay owns a hit
--   leaveKills a support with a core next to it
--   towerNear our tower stands close enough to walk the creeps under it; atTower: the bot is at the spot by it
--   prev      the index (in creeps) of the creep hit last think, or nil
-- }
-- Returns a table { free, act, target, why, creeps, ours }:
--   free    the wave in front is free (no creep of ours with it, no enemy hero set to punish): the state the log's
--           start / stop follow
--   act     "hit" (attack creeps[target]), "tower" (walk to the spot by our tower first), or nil (the other laning
--           rules decide this think)
--   why     why act is nil: none (no enemy creep in reach), ours (our wave is back), tower-fights (our tower shoots
--           them: the last hits are timed with its shots), enemy-tower (the bot is in an enemy tower's reach), hero (an
--           enemy hero set to punish), busy, blocked (every creep by an enemy tower), swing (a last hit going out wins), kills (only
--           kills left, and a support leaves them), no-tower (creeps on the bot and no tower to walk them under)
--   creeps  enemy creeps in reach, ours: our lane creeps with them (the sum over those creeps)
function FreeWaveRules.Decide(s)
	local reach = (s.range or 0) + FreeWaveRules.REACH_PAD
	local inReach, ours = {}, 0
	for index, creep in ipairs(s.creeps or {}) do
		if (creep.hp or 0) > 0 and (creep.dist or math.huge) <= reach then
			inReach[#inReach + 1] = index
			ours = ours + (creep.ours or 0)
		end
	end
	local result = { free = false, creeps = #inReach, ours = ours }
	if #inReach == 0 then
		result.why = "none"
		return result
	end
	if ours > 0 then
		result.why = "ours"
		return result
	end
	-- Our tower shooting them (the live game's lh-tower lines at t=53 and t=99): another source of damage, so the
	-- last-hit timing's holds end and its tower-shot prediction should time the hits.
	if s.towerFights then
		result.why = "tower-fights"
		return result
	end
	if s.botBlocked then
		result.why = "enemy-tower"
		return result
	end
	if s.threat and (s.allies or 1) <= (s.enemies or 0) then
		result.why = "hero"
		return result
	end
	result.free = true
	if s.busy then
		result.why = "busy"
		return result
	end
	if s.swingOut then
		result.why = "swing"
		return result
	end
	-- Creeps on the bot from outside our tower's range: walk them under it first (the tower takes them).
	local onBot, outside = 0, 0
	for _, index in ipairs(inReach) do
		local creep = s.creeps[index]
		if creep.onBot then
			onBot = onBot + 1
			if not creep.inTower then
				outside = outside + 1
			end
		end
	end
	if outside > 0 then
		if s.towerNear and not s.atTower then
			result.act = "tower"
			return result
		end
		if not s.towerNear then
			result.why = "no-tower"
			return result
		end
	end
	-- Lowest HP first (a kill when our hit is enough). A support with a core next to it hits only creeps above
	-- LEAVE_HITS of its hits. The creep hit last think stays the target while it still qualifies and is not more than
	-- one hit above the lowest (no switching every think between two creeps of about the same HP).
	local killHp = s.leaveKills and (s.damage or 0) * FreeWaveRules.LEAVE_HITS or nil
	local best, blocked = nil, 0
	for _, index in ipairs(inReach) do
		local creep = s.creeps[index]
		if creep.blocked then
			blocked = blocked + 1
		elseif killHp == nil or creep.hp > killHp then
			if best == nil or creep.hp < s.creeps[best].hp then
				best = index
			end
		end
	end
	if best == nil then
		result.why = blocked == #inReach and "blocked" or "kills"
		return result
	end
	local prev = s.prev ~= nil and s.creeps[s.prev] or nil
	if
		prev ~= nil
		and s.prev ~= best
		and (prev.hp or 0) > 0
		and (prev.dist or math.huge) <= reach
		and not prev.blocked
		and (killHp == nil or prev.hp > killHp)
		and prev.hp <= s.creeps[best].hp + (s.damage or 0)
	then
		best = s.prev
	end
	result.act = "hit"
	result.target = best
	return result
end

-- The log's state for a decision: "hit" / "tower" while it acts, "stop" once the wave is no longer free, and nil
-- while the wave is still free but another rule has this think (a last hit going out, a deliberate aggro): the state
-- before it stays.
function FreeWaveRules.LogState(result)
	if result.act ~= nil then
		return result.act
	end
	if not result.free then
		return "stop"
	end
	return nil
end

-- Print a log line for state now? last: the state of the last line printed (nil: none yet, which counts as "stop":
-- no line for a wave that was never free), nextAt: when the next line may print (5 s after the last).
FreeWaveRules.LOG_GAP = 5
function FreeWaveRules.ShouldLog(state, last, now, nextAt)
	if state == nil or state == (last or "stop") then
		return false
	end
	return now >= (nextAt or -math.huge)
end

return FreeWaveRules
