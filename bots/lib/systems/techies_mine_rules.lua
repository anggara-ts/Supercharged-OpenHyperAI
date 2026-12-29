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
-- Game 138 fix (log only): 48 `mine-order-drop why=no-plant` lines, 35 of them with age 15-143 s: the order was only
-- judged at the next mine order, a charge had come back by then (one every 14/13/12 s) and hid the plant. Now o.planted
-- (a charge drop or the 0.25 s cooldown seen on a think after the order, X.WatchMineOrder) is "new", and an order older
-- than o.refill (the charge restore time) is "expire": cleared without a no-plant line, since it can't be judged.
function TechiesMineRules.OrderPlan(o)
	if not o.has or o.planted or (o.charges or 0) < (o.chargesThen or 0) then
		return "new"
	end
	if o.refill ~= nil and (o.age or 0) >= o.refill then
		return "expire"
	end
	if (o.age or 0) >= TechiesMineRules.PLAN_SECONDS then
		return "drop"
	end
	return "keep"
end
-- The order went down when a charge was spent or the 0.25 s cooldown between mines runs (no order is sent while it
-- runs: TechiesMineRules.CanOrder). o: chargesThen, charges, cdLeft.
function TechiesMineRules.OrderPlanted(o)
	return (o.charges or 0) < (o.chargesThen or 0) or (o.cdLeft or 0) > 0
end

-- The tower, Roshan and Tormentor mines keep mana for one Blast Off and one Reactive Tazer (game 138 t=2309-2333:
-- Roshan-pit mines, then `tazer-skip mp=267 reserve=235 spare=-28`). Valve datafeed hero_id=105 (7.42): techies_land_mines
-- mana 125/175/225, techies_suicide 100/125/150/175, techies_reactive_tazer 60. o: mana, mineCost, blastCost (0 when
-- Blast Off is not learned), tazerCost (0 when not learned). Returns ok, spare (mana after the mine beyond the reserve),
-- reserve.
function TechiesMineRules.ObjectiveManaOk(o)
	local reserve = (o.blastCost or 0) + (o.tazerCost or 0)
	local spare = (o.mana or 0) - (o.mineCost or 0) - reserve
	return spare >= 0, spare, reserve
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

-- The triangle's vertex angles (degrees) around (cx, cy): the first faces (fx, fy) (StartAngle), the others 120 and
-- 240 further. skipFirst: that first vertex already has a mine (the mid-air one; (fx, fy) is then that mine), so only
-- the other two.
function TechiesMineRules.TriangleAngles(cx, cy, fx, fy, skipFirst)
	local start = TechiesMineRules.StartAngle(cx, cy, fx, fy)
	if skipFirst then
		return { start + 120, start + 240 }
	end
	return { start, start + 120, start + 240 }
end

-- Two mines closer than this cannot both stand (techies_land_mines placement_radius 350, game files 2026-12-11).
TechiesMineRules.PLACEMENT = 350

-- The spots tried for one triangle vertex at baseDeg (degrees) around (cx, cy), in order: first the old nine (radius,
-- radius - 50, radius + 40, each turned 0, +20, -20), then turned up to 60 degrees and out to radius + 70 (game 212
-- t=1561, 1756, 2329: `mine-plan-end planted=1 of=1` with 3 charges; the old nine move a spot 40-80, less than the
-- 120 a tree keeps clear, and around a mid-air mine most of them sit under the 350 spacing from it). The mine's radius
-- is 500 (game files), so a mine radius + 70 out still covers the middle. Each: { x, y, first } (first: the nominal
-- spot, for the reject line's first=).
function TechiesMineRules.SpotCandidates(cx, cy, baseDeg, radius)
	local out, seen = {}, {}
	local function add(r, turn)
		local key = r .. "/" .. turn
		if seen[key] then
			return
		end
		seen[key] = true
		local angle = math.rad(baseDeg + turn)
		out[#out + 1] = { x = cx + math.cos(angle) * r, y = cy + math.sin(angle) * r, first = #out == 0 }
	end
	for _, r in ipairs({ radius, radius - 50, radius + 40 }) do
		for _, turn in ipairs({ 0, 20, -20 }) do
			add(r, turn)
		end
	end
	for _, r in ipairs({ radius, radius + 40, radius + 70 }) do
		for _, turn in ipairs({ 0, 20, -20, 40, -40, 60, -60 }) do
			add(r, turn)
		end
	end
	return out
end

-- The spots of a triangle. o: cx, cy (the middle), angles (TriangleAngles), radius, done ({ x, y } of the mine that
-- already stands at the first vertex, or nil), spotOk (function(x, y) returning nil when a mine can go there, else
-- a reason: impassable | mine | tree | building). A spot keeps PLACEMENT from done and from the spots chosen before it
-- (why=spacing). Returns the spots ({ x, y } per vertex that found one, in vertex order) and info: rejects (reason ->
-- count over every spot tried), missing (vertices with no spot), first (the nominal spot's reason of the first
-- missing vertex, or nil).
function TechiesMineRules.TriangleSpots(o)
	local spots, chosen = {}, {}
	local info = { rejects = {}, missing = 0, first = nil }
	if o.done ~= nil then
		chosen[1] = o.done
	end
	local limit = TechiesMineRules.PLACEMENT * TechiesMineRules.PLACEMENT
	for _, base in ipairs(o.angles or {}) do
		local got, firstWhy = nil, nil
		for _, cand in ipairs(TechiesMineRules.SpotCandidates(o.cx, o.cy, base, o.radius)) do
			local why = nil
			for _, other in ipairs(chosen) do
				if (other.x - cand.x) ^ 2 + (other.y - cand.y) ^ 2 < limit then
					why = "spacing"
					break
				end
			end
			if why == nil then
				why = o.spotOk(cand.x, cand.y)
			end
			if why == nil then
				got = cand
				break
			end
			info.rejects[why] = (info.rejects[why] or 0) + 1
			if cand.first then
				firstWhy = why
			end
		end
		if got ~= nil then
			spots[#spots + 1] = { x = got.x, y = got.y }
			chosen[#chosen + 1] = got
		else
			info.missing = info.missing + 1
			info.first = info.first or firstWhy
		end
	end
	return spots, info
end

-- The reject counts as one sorted field, e.g. "spacing:4,tree:9" ("-" when none).
function TechiesMineRules.RejectText(rejects)
	local keys = {}
	for why in pairs(rejects or {}) do
		keys[#keys + 1] = why
	end
	table.sort(keys)
	local parts = {}
	for i, why in ipairs(keys) do
		parts[i] = why .. ":" .. rejects[why]
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- The mid-air mine (#376). Maintainer, 2026-12-13: "techies can plant mine when he is mid air blast off. so for the
-- triangle let's try to start plant one in the direction where blast off start to plant early even before landing.
-- then plant the rest 2". Game files (techies_suicide): AbilityCastPoint 1.0, then the flight, duration 0.75, cast
-- range 1000, radius 400. He flies on the line from where he cast to the landing spot, so the vertex on the start side
-- (radius from the landing toward the start) comes within the mine's 450 cast range during the flight.
-- One result line at the landing, at least this long after the order.
TechiesMineRules.AIR_RESULT_AFTER = 0.3
-- Failed mid-air mines (not placed) before it is switched off (planting after landing only, AIR_OFF_SECONDS).
TechiesMineRules.AIR_FAILS_OFF = 2
-- Kept inside the cast range: there is no walking in the air.
TechiesMineRules.AIR_RANGE_MARGIN = 25
-- A mine of his this close to the vertex is the mid-air one: a vertex keeps PLACEMENT (350) from every mine that stood
-- before. It was 120, and 33 of the 185 mid-air mines cast in games 213 to 251 read as not placed: they lay farther off
-- (the landing plan then refused that corner because a mine of his stood by it: `first=mine`, games 213 and 216).
TechiesMineRules.AIR_MINE_NEAR = 300
-- A normal landing ends this close to the landing spot (games 191-212: toLand=15-50 at the result line).
TechiesMineRules.AIR_FLIGHT_CUT = 150
-- Farther than this at the landing time, with the mine really cast, the mid-air order cut the flight short. Game 212
-- t=2052: toLand=163 with no mine cast (charges=4 chargesAt=4 cd=no) read as a cut and switched the air mine off for
-- the remaining 40 minutes; a real cut stops him where he cast it, about one cast range (450) short.
TechiesMineRules.AIR_FLIGHT_CUT_FAR = 2 * TechiesMineRules.AIR_FLIGHT_CUT
-- Once switched off, the air mine comes back after this long, or on the next level of Proximity Mines.
TechiesMineRules.AIR_OFF_SECONDS = 180

-- The mid-air mine's result. o: placed (one of his mines stands at the vertex), cdSeen (the mines' cooldown ran after
-- the order), chargeUsed (the charge count dropped), toLand (his distance from the landing spot at the landing time),
-- nearLand (the closest he came to the landing spot from the order to this read; nil: toLand), fails (failed mid-air
-- mines so far). A mine that stands, a cooldown or a charge drop is a cast. A flight cut needs a cast, toLand past
-- AIR_FLIGHT_CUT_FAR and nearLand past AIR_FLIGHT_CUT: a cut stops him where he cast it, so he never comes near the
-- landing spot. Cast, far at the read but once within AIR_FLIGHT_CUT of the spot, he landed and something moved him
-- after (game 321 t=1917: `toLand=352 orderDist=89 near=36 dis=no`, with Beastmaster casting Primal Roar on him the
-- second before; what moved him is not proven. It read as a cut and switched the air mine off for 306 s with fails=0):
-- verdict moved, no fail and no switch-off. A mine never cast is a fail, and AIR_FAILS_OFF fails switch it off. A cast
-- whose mine was not found is no fail (19 of the 39 switch-offs in games 213 to 251 counted one, and Techies then
-- planted nothing in the air for 180 s: game 251 t=1005 and t=1615).
-- An ok verdict takes one fail off the count (game 284 fix): a fail used to stay for the whole game, so one fail at
-- t=1895 and another 20 minutes and six good mid-air mines later would have switched it off.
-- Returns the verdict (ok | moved | fail | flight-cut), the new fails count and offWhy (flight-cut | refused | nil).
function TechiesMineRules.AirVerdict(o)
	local fails = o.fails or 0
	local cast = o.placed or o.cdSeen or o.chargeUsed
	if cast and (o.toLand or 0) > TechiesMineRules.AIR_FLIGHT_CUT_FAR then
		local nearLand = o.nearLand or o.toLand
		if nearLand > TechiesMineRules.AIR_FLIGHT_CUT then
			return "flight-cut", fails, "flight-cut"
		end
		return "moved", fails, nil
	end
	if cast then
		return "ok", math.max(0, fails - 1), nil
	end
	fails = fails + 1
	if fails >= TechiesMineRules.AIR_FAILS_OFF then
		return "fail", fails, "refused"
	end
	return "fail", fails, nil
end

-- A result read this long after the landing time is no longer about that flight: toLand= is where he walked to since.
-- A normal read is on the first think at the landing (age=0.50-0.77 on the game 246 result lines, the flight left at
-- the order plus a think), and at 300+ movement speed one second is already the whole AIR_FLIGHT_CUT_FAR.
TechiesMineRules.AIR_RESULT_LATE = 1.0

-- Whether a mid-air result is dropped: no verdict, no fail count, no switch-off (game 245 fix, #376). His spell think
-- does not run while he is dead, so after a death in the blast the result is read at the respawn, at the fountain.
-- Game 245: he died at t=1643 in the blast; at t=1678 `mine-air-result placed=no charges=4 chargesAt=4 cd=seen ...
-- toLand=3118 queued=0 age=34.37 verdict=flight-cut fails=1`, then `mine-air-off why=flight-cut ... for=180`.
-- o: alive (now), deaths / deathsAt (his death count now and at the mid-air order; a buyback is back within a
-- second, so the time alone does not show a death; nil when the count could not be read: then only the time says),
-- sinceLand (seconds past the landing time).
-- Returns why it is dropped (died | late), or nil: judge it (AirVerdict).
function TechiesMineRules.AirResultDrop(o)
	if o.alive == false or (o.deaths ~= nil and o.deathsAt ~= nil and o.deaths > o.deathsAt) then
		return "died"
	end
	if (o.sinceLand or 0) > TechiesMineRules.AIR_RESULT_LATE then
		return "late"
	end
	return nil
end

-- Whether the switched-off air mine stays off. o: off, offAt, offLevel (Proximity Mines' level then), now, level.
-- Returns true while off, else false and why it came back (level | time; nil when it was never off).
function TechiesMineRules.AirOffActive(o)
	if not o.off then
		return false, nil
	end
	if (o.level or 0) > (o.offLevel or 0) then
		return false, "level"
	end
	if o.now - (o.offAt or o.now) >= TechiesMineRules.AIR_OFF_SECONDS then
		return false, "time"
	end
	return true, nil
end

-- Radius of the two corners planted around a mid-air mine (games 191-192). At 210 the corners sit 364 from the mid-air
-- mine, only 14 over the 350 placement spacing (techies_land_mines placement_radius 350, game files), so a mine a few
-- units off its spot, a tree or a turned fallback left one or both out (game 192 t=1122: `mine-plan-end why=spots
-- spots=0`; game 191 t=991, 1056, 1112, 1189: one corner of two). At 230 they sit about 381 from a mine at 210 and 398
-- from each other.
TechiesMineRules.AIR_REST_RADIUS = 230

-- Whether he is really flying (game 284 fix). Blast Off's flight has no modifier the bot API shows: the guessed
-- modifier_techies_suicide_leap read no on all 23 mid-air orders of game 284 (22 of them placed and landed), and the
-- 75 `mine-air-mods` dumps of games 201-285, printed on a flight's first think, hold no Blast Off modifier at all. The
-- cooldown alone does not show it either: game 240 t=3430 ordered the air mine 527 from the landing on the flight's
-- first think and was 524 from it at the landing time (`cd=no`): no flight, or one that stopped at once (that build
-- printed no landDist=, so which is not known). So the flight is read from how far he came: he flies the whole
-- distance in the flight time, far faster than he walks. Back-test on the mid-air order lines up to game 287 that
-- follow a blast line with landDist= (startDist from it): of the 412 flights that landed, none reads no at its order
-- think (248 yes, 1 unknown, and 163 ordered under 0.1 s in, which now wait).
-- From AIR_FLIGHT_CHECK after the flight's first think, he must have closed at least AIR_FLIGHT_SHARE of the distance
-- a flight at that pace covers (the first think lags the real start, so a real flight is ahead of it). A short Blast
-- Off whose expected distance is under AIR_FLIGHT_MIN_MOVE cannot be told from standing: it counts as unknown and the
-- order may go. o: startDist (to the landing on the flight's first think), dist (now), elapsed (since that think),
-- flight (the flight's duration). Returns "yes", "unknown" (short), "wait" (too early to tell) or "no".
TechiesMineRules.AIR_FLIGHT_CHECK = 0.1
TechiesMineRules.AIR_FLIGHT_SHARE = 0.5
TechiesMineRules.AIR_FLIGHT_MIN_MOVE = 40
function TechiesMineRules.AirFlying(o)
	if (o.elapsed or 0) < TechiesMineRules.AIR_FLIGHT_CHECK then
		return "wait"
	end
	local flight = (o.flight or 0) > 0 and o.flight or 0.75
	local expected = (o.startDist or 0) * math.min(1, o.elapsed / flight)
	if expected < TechiesMineRules.AIR_FLIGHT_MIN_MOVE then
		return "unknown"
	end
	if (o.startDist or 0) - (o.dist or 0) < expected * TechiesMineRules.AIR_FLIGHT_SHARE then
		return "no"
	end
	return "yes"
end

-- One think of the mid-air mine. o: now, castEnd (the first think that saw Blast Off's cooldown running outside its
-- cast phase: the flight began; nil before), land (castEnd + flight), off (switched off for the game), ordered (sent
-- for this Blast Off), disabled (silenced, stunned, hexed), spotOk (a vertex was found), enemyNear (an enemy hero the
-- blast can stun is near the landing), dist (Techies now to the vertex), range (the mine's cast range), cdLeft,
-- charges, sinceLast (seconds since his last mine order), flying (AirFlying; nil: not checked). Never during the cast
-- point: an order then would cancel Blast Off. No order once his position shows no flight (skip no-flight), and none
-- before that can be told (wait flight-check). Returns "order", "wait" (not yet; why says what is missing) or "skip"
-- (not this Blast Off), and why.
function TechiesMineRules.AirStep(o)
	if o.off then
		return "skip", "off"
	end
	if o.ordered then
		return "skip", "ordered"
	end
	if o.castEnd == nil or o.now < o.castEnd then
		return "wait", "cast-point"
	end
	if o.now >= o.land then
		return "skip", "landed"
	end
	if o.flying == "no" then
		return "skip", "no-flight"
	end
	if o.flying == "wait" then
		return "wait", "flight-check"
	end
	if o.disabled then
		return "wait", "disabled"
	end
	if not o.spotOk then
		return "wait", "spot"
	end
	if not o.enemyNear then
		return "wait", "no-hero"
	end
	if (o.sinceLast or 99) < TechiesMineRules.COOLDOWN then
		return "wait", "cd"
	end
	local ok, why = TechiesMineRules.CanOrder(o.cdLeft, o.charges)
	if not ok then
		return "wait", why
	end
	if o.dist > o.range - TechiesMineRules.AIR_RANGE_MARGIN then
		return "wait", "far"
	end
	return "order", nil
end

return TechiesMineRules
