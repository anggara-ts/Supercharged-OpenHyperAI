-- Pure rules for where Techies plants a Proximity Mine (#376): plain numbers in, so tests/test_techies_mine_rules.lua
-- can check them without the bot API. Valve datafeed hero_id=105 (7.42): techies_land_mines cast range 450, cooldown
-- 0.25 (charges: the game log shows 3, one back every ~15 s).
local TechiesMineRules = {}

-- A spot this much past the cast range is a short step, not a walk across the fight.
TechiesMineRules.NEAR_SLACK = 150
-- The engage branch's spot (Techies.GetGoodPlaceForMiningNear): skip it past cast range + this.
TechiesMineRules.ENGAGE_SLACK = 200

-- The angle (degrees) of the triangle's first vertex: toward Techies (fx, fy) from the center (cx, cy), so the
-- first mine is the near one. 90 (map north) when he stands on the center. The old triangle always started at 90:
-- with Techies south of a tower he walked past it to plant the far mine first (sparring game t=943, dist=979).
function TechiesMineRules.StartAngle(cx, cy, fx, fy)
	local dx, dy = fx - cx, fy - cy
	if dx * dx + dy * dy < 1 then
		return 90
	end
	return math.deg(math.atan2(dy, dx))
end

-- The spots ({ x, y, ... }) sorted nearest to (fx, fy) first. A new table; ties keep their order.
function TechiesMineRules.SortNearest(spots, fx, fy)
	local keyed = {}
	for i, spot in ipairs(spots) do
		local dx, dy = spot.x - fx, spot.y - fy
		keyed[i] = { spot = spot, d = dx * dx + dy * dy, i = i }
	end
	table.sort(keyed, function(a, b)
		if a.d ~= b.d then
			return a.d < b.d
		end
		return a.i < b.i
	end)
	local out = {}
	for i, entry in ipairs(keyed) do
		out[i] = entry.spot
	end
	return out
end

-- Which spot of a triangle to plant now. o: dists (distance from Techies to each spot, nearest first), charges,
-- range (the mine's cast range). With charges for every spot left, the nearest one, wherever it is. With fewer
-- charges than the triangle needs (or one charge), only a spot within range + NEAR_SLACK: he does not walk ~1000 to
-- plant a lone mine (sparring game t=958-997: charges=1 at dist 974, 885, 1322). Returns the index or nil, and why
-- (all | near | far | none).
function TechiesMineRules.PickTriangleSpot(o)
	local dists = o.dists or {}
	if #dists == 0 then
		return nil, "none"
	end
	if o.charges >= #dists and o.charges > 1 then
		return 1, "all"
	end
	if dists[1] <= o.range + TechiesMineRules.NEAR_SLACK then
		return 1, "near"
	end
	return nil, "far"
end

-- Any mine order with one charge left: only within range + NEAR_SLACK.
function TechiesMineRules.LastChargeOk(dist, charges, range)
	return charges > 1 or dist <= range + TechiesMineRules.NEAR_SLACK
end

-- The engage branch's spot: within range + ENGAGE_SLACK, else none.
function TechiesMineRules.EngageSpotOk(dist, range)
	return dist <= range + TechiesMineRules.ENGAGE_SLACK
end

-- The same spot ordered again within this many seconds is one order (game 119 t=1776-1779 and the sparring game
-- t=2022-2025: ~35 identical mine-order lines for one spot in 3 s).
TechiesMineRules.REORDER_WINDOW = 1.0
-- Spots closer than this are the same spot.
TechiesMineRules.SAME_SPOT = 50

-- One mine order per spot. o: sameSpot (the last order went within SAME_SPOT of this one), age (seconds since it),
-- underWay (he is still on that cast order: walking to it or in its cast). Returns "hold" (do nothing, the order is
-- running), "resend" (order again, no log: it was replaced by another order) or "new" (log and order).
function TechiesMineRules.OrderStep(o)
	if not o.sameSpot or o.age == nil or o.age >= TechiesMineRules.REORDER_WINDOW then
		return "new"
	end
	if o.underWay then
		return "hold"
	end
	return "resend"
end

return TechiesMineRules
