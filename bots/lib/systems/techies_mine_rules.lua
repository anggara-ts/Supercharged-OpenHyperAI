-- Pure rules for where Techies plants a Proximity Mine (#376): plain numbers in, so tests/test_techies_mine_rules.lua
-- can check them without the bot API. Game files (local/game-data/2026-12-11/scripts/npc/heroes/
-- npc_dota_hero_techies.txt, techies_land_mines): AbilityCastRange 450, AbilityCastPoint 0.0, AbilityCooldown 0.25
-- (between two mines), AbilityCharges 3 (+1 talent), AbilityChargeRestoreTime 14/13/12, placement_radius 350.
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

-- One target spot per mine order (game 133 t=2290-2299 and game 134 t=2606-2614: the fight branch re-aimed at a
-- moving enemy every think and sent 4 to 6 orders to spots 55-100 apart with the charges unchanged, so the walk
-- restarted each time and no mine went down). o: has (an order is out), chargesThen (charges when it was sent),
-- charges (now), age (seconds since it was sent). Returns "new" (no order out, or its charge was spent: a new spot
-- may be picked), "keep" (same spot, no new log) or "drop" (PLAN_SECONDS without a plant: log it, pick anew).
function TechiesMineRules.OrderPlan(o)
	if not o.has or (o.charges or 0) < (o.chargesThen or 0) then
		return "new"
	end
	if (o.age or 0) >= TechiesMineRules.PLAN_SECONDS then
		return "drop"
	end
	return "keep"
end
-- A kept order that something replaced is sent again after this many seconds.
TechiesMineRules.RESEND_GAP = 0.3

-- The fight branch's aimed mine: a point on the line from Techies (bx, by) to the enemy (ex, ey), at most
-- range - INSIDE_MARGIN from Techies (the mine's real cast range 450, not the 800 of the attack-range rule), so the
-- cast starts at once. Returns x, y.
TechiesMineRules.INSIDE_MARGIN = 50
function TechiesMineRules.InsideSpot(bx, by, ex, ey, range)
	local dx, dy = ex - bx, ey - by
	local len = math.sqrt(dx * dx + dy * dy)
	local reach = range - TechiesMineRules.INSIDE_MARGIN
	if len <= reach or len < 1 then
		return ex, ey
	end
	return bx + dx / len * reach, by + dy / len * reach
end

-- The game numbers (game files above). COOLDOWN is the wait between two mines; a charge comes back every
-- RESTORE[level] seconds.
TechiesMineRules.COOLDOWN = 0.25
TechiesMineRules.CHARGES = 3
TechiesMineRules.RESTORE = { 14, 13, 12 }

-- One gate for every mine order (maintainer, 2026-12-13: "techies mine now has 0.25s cooldown. have we adjust to
-- it?"): no order while the ability's cooldown runs (cdLeft > 0) or with no charge left. An order sent during the
-- 0.25 s is refused by the game. GetCooldownTimeRemaining reads only that short cooldown on a charge ability (old
-- [SHy-CHARGES] probes: Lich Frost Shield and Shadow Demon Disruption read cd=0.2-0.3, Techies' mines cd=0.0 with
-- no charge left). Returns ok and why (cd | charges).
function TechiesMineRules.CanOrder(cdLeft, charges)
	if (cdLeft or 0) > 0 then
		return false, "cd"
	end
	if (charges or 0) <= 0 then
		return false, "charges"
	end
	return true, nil
end

-- A post-blast or triangle plan: one mine per think, the next spot only once the cooldown is over and the previous
-- mine went down (its cast was seen). The old code queued all three behind each other in one think, with no wait for
-- the 0.25 s, and counted three charges spent whatever happened.
-- How long a plan runs, and how long an order may stay unseen before it is sent again.
TechiesMineRules.PLAN_SECONDS = 2
TechiesMineRules.RESEND_AFTER = 0.5
-- Tries per spot (first order + resends) before the spot is given up (refused: tree, mine too close, ...).
TechiesMineRules.TRIES = 2
-- A cooldown read longer than this is not the 0.25 s between mines (none seen yet): the plan stops (why=cd).
TechiesMineRules.LONG_CD = 1

-- o: i (the step, 1..), n (mines in the plan), now, untilTime, ordered (step i's order is out and its cast not seen
-- yet), orderAge, tries (orders sent for step i), sinceCast (seconds since the order of the last mine seen going down,
-- nil before the first), cdLeft, charges. The next mine waits COOLDOWN after the last one even when the cooldown
-- reads 0 (whether the mines' 0.25 s reads in GetCooldownTimeRemaining is unverified). Returns an action and why:
-- "end" (done | timeout | cd | charges), "wait" (landing | cd), "resend", "skip" (give up this spot), "plant".
function TechiesMineRules.PlanStep(o)
	if o.i > o.n then
		return "end", "done"
	end
	if o.now >= o.untilTime then
		return "end", "timeout"
	end
	if o.ordered then
		if (o.orderAge or 0) < TechiesMineRules.RESEND_AFTER then
			return "wait", "landing"
		end
		if (o.tries or 1) < TechiesMineRules.TRIES then
			return "resend", "unseen"
		end
		return "skip", "unseen"
	end
	if o.sinceCast ~= nil and o.sinceCast < TechiesMineRules.COOLDOWN then
		return "wait", "cd"
	end
	local ok, why = TechiesMineRules.CanOrder(o.cdLeft, o.charges)
	if not ok then
		if why == "cd" and o.cdLeft <= TechiesMineRules.LONG_CD then
			return "wait", "cd"
		end
		return "end", why
	end
	return "plant", nil
end

return TechiesMineRules
