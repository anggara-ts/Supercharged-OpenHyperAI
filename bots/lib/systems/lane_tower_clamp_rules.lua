-- Pure rules for keeping the laning wait spots out of the enemy tower's reach (#71). No API calls, so
-- tests/test_lane_tower_clamp_rules.lua can check them. The runtime part is bots/lib/systems/lane_tower_clamp.lua.
--
-- Live game 179, 7:40 (maintainer: "sniper back and forth at dire mid t1, sometimes getting hit by the tower"): the
-- wait spot is GetLaneFrontLocation(our team, lane, -stand-off). Our front was at the Dire mid T1 and the ranged
-- stand-off is 560 for Sniper (lane_standoff_rules.lua), so the spot sat inside the tower's 700 range with none of our
-- creeps holding the tower. Each tower hit gave retreat / tower-escape (0.70), each release gave laning (0.56) back:
-- `[SHy-FLIP] sniper changes=7 ... laning:0.56>team_roam:0.70(tower-escape)>laning:0.56>...`, `in-enemy-tower
-- towerOnMe=true holders=0`.
--
-- Live game 180, 5:04 (maintainer: "sniper still wait at the dire t1 rim, not getting back. the front ally creep was
-- pulled up to dire t2 by the enemy"): the pull-back went out along the tower -> spot line, so a spot past the tower
-- (our front chased toward their T2) was pushed farther into their side: `tower-clamp spot=1412,226 from=957,713
-- towerDist=184` and `spot=1615,1176 from=1512,1133 towerDist=738`, then Sniper walked to 2346,1713 and 3016,2282. A
-- spot past the tower (farther from our fountain than the tower) is now always clamped, and the clamped point is on
-- the lane, on our side of the tower (LaneBack), whichever side the spot was on.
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

-- "past" when the spot is farther from our fountain than the enemy tower is (behind it, on their side), else "front".
function Rules.Side(towerToFountain, spotToFountain)
	if (spotToFountain or 0) > (towerToFountain or 0) then
		return "past"
	end
	return "front"
end

-- How far from the tower the spot must be, and why; nil when the spot may stay.
--   dist          the spot's distance to the enemy tower
--   recentHit     the tower hit the bot in the last RECENT_SECS
--   holders       our lane creeps inside TOWER_RANGE of the tower
--   towerOnCreep  the tower is attacking a creep now
--   side          Rules.Side: a "past" spot is always clamped (two creeps tanking the tower do not make their side safe)
function Rules.Need(dist, recentHit, holders, towerOnCreep, side)
	dist = dist or math.huge
	if side == "past" then
		if recentHit then
			return Rules.RECENT_CLAMP, "recent-hit"
		end
		return Rules.CLAMP, "range"
	end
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

-- Which way along the lane our base lies from the tower: -1 when the lane point just below the tower's amount is
-- nearer our fountain than the one just above it, else 1 (the lane amount's direction is not documented for the bot
-- API, so it is read from the map; GlyphLeave.LanePoint in ability_item_usage_generic.lua does the same).
function Rules.OurSign(lowerToFountain, upperToFountain)
	if (lowerToFountain or math.huge) <= (upperToFountain or math.huge) then
		return -1
	end
	return 1
end

-- Lane amount step for LaneBack (mid lane ~15000 long: ~150 per step).
Rules.LANE_STEP = 0.01

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- The lane point on our side of the tower, `need` from it: walks from the tower's lane amount toward our base (sign
-- from OurSign) and interpolates between the last point inside and the first point out. locAt(amount) gives the lane
-- point { x =, y = }. Returns x, y, or nil when the lane ends first.
function Rules.LaneBack(tower, towerAmount, sign, need, locAt)
	local prev = locAt(towerAmount)
	local prevDist = Dist(prev, tower)
	if prevDist >= need then
		return prev.x, prev.y
	end
	for i = 1, math.floor(1 / Rules.LANE_STEP) do
		local at = towerAmount + sign * i * Rules.LANE_STEP
		if at < 0 or at > 1 then
			return nil
		end
		local point = locAt(at)
		local d = Dist(point, tower)
		if d >= need then
			local share = d > prevDist and (need - prevDist) / (d - prevDist) or 1
			return prev.x + (point.x - prev.x) * share, prev.y + (point.y - prev.y) * share
		end
		prev, prevDist = point, d
	end
	return nil
end

return Rules
