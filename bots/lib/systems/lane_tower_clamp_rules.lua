-- Pure rules for keeping the laning wait spots out of the enemy tower's reach (#71). No API calls, so
-- tests/test_lane_tower_clamp_rules.lua can check them. The runtime part is bots/lib/systems/lane_tower_clamp.lua.
--
-- Live game 179, 7:40 (maintainer: "sniper back and forth at dire mid t1, sometimes getting hit by the tower"): the
-- wait spot is GetLaneFrontLocation(our team, lane, -stand-off). Our front was at the Dire mid T1 and the ranged
-- stand-off is 560 for Sniper (lane_standoff_rules.lua), so the spot sat inside the tower's 700 range with none of our
-- creeps holding the tower. Each tower hit gave retreat / tower-escape (0.70), each release gave laning (0.56) back:
-- `[SHy-FLIP] sniper changes=7 ... laning:0.56>team_roam:0.70(tower-escape)>laning:0.56>...`, `in-enemy-tower
-- towerOnMe=true holders=0`.
local Rules = {}

-- Tower attack range 700 (npc_units.txt, the tower units' AttackRange; game 7.42).
Rules.TOWER_RANGE = 700
-- A wait spot closer than this to the enemy tower is pulled back to it (range + 150).
Rules.CLAMP = 850
-- After the tower hit the bot (seconds), laning keeps it at least RECENT_CLAMP from that tower.
Rules.RECENT_SECS = 4
Rules.RECENT_CLAMP = 900
-- Our lane creeps inside the tower's range that make the plain spot safe while the tower shoots a creep.
Rules.HOLDERS = 2

-- How far from the tower the spot must be, and why; nil when the spot may stay.
--   dist          the spot's distance to the enemy tower
--   recentHit     the tower hit the bot in the last RECENT_SECS
--   holders       our lane creeps inside TOWER_RANGE of the tower
--   towerOnCreep  the tower is attacking a creep now
function Rules.Need(dist, recentHit, holders, towerOnCreep)
	dist = dist or math.huge
	if recentHit then
		if dist < Rules.RECENT_CLAMP then
			return Rules.RECENT_CLAMP, "recent-hit"
		end
		return nil
	end
	if towerOnCreep and (holders or 0) >= Rules.HOLDERS then
		return nil
	end
	if dist < Rules.CLAMP then
		return Rules.CLAMP, "range"
	end
	return nil
end

-- The point `need` from the tower toward the spot (tower and spot: { x =, y = }). A spot on the tower itself goes
-- toward `away` (our fountain). Returns x, y.
function Rules.PullBack(tower, spot, need, away)
	local dx, dy = spot.x - tower.x, spot.y - tower.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		dx, dy = away.x - tower.x, away.y - tower.y
		len = math.sqrt(dx * dx + dy * dy)
		if len < 1 then
			return spot.x, spot.y
		end
	end
	return tower.x + dx / len * need, tower.y + dy / len * need
end

return Rules
