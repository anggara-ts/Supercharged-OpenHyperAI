-- Pure rules for where a pusher waits out an enemy Glyph (#402): on the lane, back toward our side, not on an arc
-- around the tower. Plain values in, so tests/test_glyph_lane_rules.lua checks them without the bot API.
--
-- Maintainer, sparring game 27:00 (Radiant at Dire's top T2, Glyphed): "the bots often stuck between trees near that
-- tower or not far enough still inside tower attack range. they should back off to the left (according to lane
-- direction, away from dire base and the tower line) instead of southwest into the trees". The log (t=1616-1623,
-- reach=868): the arc slots stood up to 0.8 rad off the lane (about 700 to the side at the edge), slots 4 and 5
-- printed `glyph-wait-slot why=spot-blocked`, and Winter Wyvern (slot 5) started 0.56 rad on the other side of the
-- lane (`arc=1.36` is the radians left to walk, across the lane). `[SHy-STUCK]` named four of them walking
-- back and forth (moved 85-297 of 1332-1754 in 8 s).
--
-- The lane frame: `path` is a list of { x =, y = } points on the lane path (GetLocationAlongLane), from the tower's own
-- spot on the lane toward our side. A spot is named by `along` (its straight distance from the tower, what the tower's
-- reach measures) and `lat` (signed distance to the side of the path; + is to the left of the walk from the tower
-- toward our side).
local GlyphLaneRules = {}

-- The corridor: a waiting bot stays at most this far either side of the lane path.
GlyphLaneRules.LATERAL_MAX = 150
-- The slots of the wait (#87, maintainer, 2026-12-20, after game 211: "whichever that dont make them stuck or stumbled
-- upon each other an creep wave"): a fixed dice-five inside the corridor, no wider strip (the trees beside the lane are
-- what got bots stuck). Game 211 t=1757-1758: the old side-steps wanted 300 between bots (PushRules.GLYPH_SPREAD) in a
-- strip 300 wide, so every step fell back to the farthest-from-nearest spot, the bots paced in and out, and glyph-end
-- read spread=54, 73 and 80. Each slot is { lat, depth }: depth is how far back toward our side from the wait line,
-- which stands WAIT_LINE past the tower's reach. Fewer bots take the first N in this order: the front row (-150, then
-- +150), the middle, the back row (-150, then +150); 1-2 bots stand in the front row only. The closest pair is a corner
-- and the middle, sqrt(150^2 + 120^2), about 192. The back row is at reach + 390, inside the wait's clamp line
-- (reach + 450).
GlyphLaneRules.WAIT_LINE = 150
GlyphLaneRules.DICE = {
	{ -150, 0 },
	{ 150, 0 },
	{ 0, 120 },
	{ -150, 240 },
	{ 150, 240 },
}
GlyphLaneRules.MIDDLE = 3
-- Our creeps walk the lane's centre line. When one of them is within CREEP_NEAR of the middle slot at the pick, the
-- middle moves MIDDLE_SHIFT to the side with fewer of our creeps within CREEP_SIDE of it. That puts it about 141 from
-- the two corners on that side (sqrt(75^2 + 120^2)), under the 190 of the plain pattern.
GlyphLaneRules.CREEP_NEAR = 200
GlyphLaneRules.CREEP_SIDE = 300
GlyphLaneRules.MIDDLE_SHIFT = 75
-- An unwalkable slot moves toward the centre line in steps of this, then toward the wait line, to a spot at least
-- MIN_APART from the slots placed before it (the shifted middle's 141 still fits); none: the slot has no spot.
GlyphLaneRules.FALLBACK_STEP = 50
GlyphLaneRules.MIN_APART = 135
-- A bot walks to within ARRIVE of its slot, then holds there while it stays within HOLD: no move order, so no jitter
-- (a bot that stopped at HOLD would stand short on its walk line, nearer the bot in front).
GlyphLaneRules.ARRIVE = 25
GlyphLaneRules.HOLD = 60

local function Clamp(value, low, high)
	if value < low then
		return low
	end
	if value > high then
		return high
	end
	return value
end

local function Distance(ax, ay, bx, by)
	return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

-- Where the lane path first gets `along` from the tower (tx, ty): x, y and the unit direction of the path there
-- (from the tower toward our side). nil when the path never gets that far (or has fewer than two points).
function GlyphLaneRules.PathPoint(path, tx, ty, along)
	if path == nil or #path < 2 then
		return nil
	end
	for i = 1, #path - 1 do
		local a, b = path[i], path[i + 1]
		local da, db = Distance(a.x, a.y, tx, ty), Distance(b.x, b.y, tx, ty)
		local length = Distance(a.x, a.y, b.x, b.y)
		if length >= 1 and db >= along then
			local ux, uy = (b.x - a.x) / length, (b.y - a.y) / length
			if da >= along then
				return a.x, a.y, ux, uy
			end
			-- Bisection on the segment for the point `along` from the tower (da < along <= db).
			local low, high = 0, 1
			for _ = 1, 16 do
				local mid = (low + high) / 2
				if Distance(a.x + (b.x - a.x) * mid, a.y + (b.y - a.y) * mid, tx, ty) < along then
					low = mid
				else
					high = mid
				end
			end
			return a.x + (b.x - a.x) * high, a.y + (b.y - a.y) * high, ux, uy
		end
	end
	return nil
end

-- The spot `along` from the tower on the lane path, moved `lat` to its side (+ left of the walk toward our side).
-- Returns x, y, or nil (PathPoint).
function GlyphLaneRules.Spot(path, tx, ty, along, lat)
	local x, y, ux, uy = GlyphLaneRules.PathPoint(path, tx, ty, along)
	if x == nil then
		return nil
	end
	lat = lat or 0
	return x - uy * lat, y + ux * lat
end

-- The signed distance of (x, y) from the lane path (its nearest segment; + left of the walk toward our side), or nil
-- with fewer than two points.
function GlyphLaneRules.Lateral(path, x, y)
	if path == nil or #path < 2 then
		return nil
	end
	local best, bestLat = nil, nil
	for i = 1, #path - 1 do
		local a, b = path[i], path[i + 1]
		local dx, dy = b.x - a.x, b.y - a.y
		local lengthSq = dx * dx + dy * dy
		if lengthSq >= 1 then
			local t = Clamp(((x - a.x) * dx + (y - a.y) * dy) / lengthSq, 0, 1)
			local cx, cy = a.x + dx * t, a.y + dy * t
			local distance = Distance(x, y, cx, cy)
			if best == nil or distance < best then
				local cross = dx * (y - a.y) - dy * (x - a.x)
				best, bestLat = distance, cross >= 0 and distance or -distance
			end
		end
	end
	return bestLat
end

-- The exits out of the tower's reach on the lane (push.lua's PushRules.GlyphExitPoints list, { x =, y =, kind = }
-- each), filtered to the corridor: a point other than the lane point whose lateral (s.lateralOf(x, y), nil: unknown)
-- is more than s.maxLat (LATERAL_MAX) off the lane path is left out (the arc's "side" ends are 0.8 rad off, about 700
-- to the side at the edge; "own" can be 0.35 rad off). While the tower hits the bot (s.towerHit) the lane point goes
-- first: straight back along the lane path, no own or side exit before it. Keeps the input order otherwise. Never
-- empty: returns the input when nothing is left.
function GlyphLaneRules.CorridorExits(points, s)
	local maxLat = s.maxLat or GlyphLaneRules.LATERAL_MAX
	local lanePoint, kept = nil, {}
	for _, point in ipairs(points or {}) do
		if point.kind == "lane" then
			lanePoint = point
		else
			local lat = s.lateralOf ~= nil and s.lateralOf(point.x, point.y) or nil
			if lat == nil or math.abs(lat) <= maxLat then
				kept[#kept + 1] = point
			end
		end
	end
	local result = {}
	if lanePoint ~= nil and s.towerHit then
		result[1] = lanePoint
	end
	for _, point in ipairs(points or {}) do
		if point == lanePoint then
			if not s.towerHit then
				result[#result + 1] = point
			end
		else
			for _, keptPoint in ipairs(kept) do
				if keptPoint == point then
					result[#result + 1] = point
					break
				end
			end
		end
	end
	if #result == 0 then
		return points
	end
	return result
end

-- The first walkable spot for a slot at (lat, depth): toward the centre line in FALLBACK_STEP steps, then the same
-- one step nearer the wait line, down to the wait line itself; a spot under MIN_APART from a slot in `placed` is
-- skipped (two bots on one spot). Returns lat, depth, x, y, or nil when there is none.
local function WalkableSlot(s, lat, depth, placed)
	local step = GlyphLaneRules.FALLBACK_STEP
	local function apart(x, y)
		for _, slot in ipairs(placed) do
			if slot.x ~= nil and Distance(x, y, slot.x, slot.y) < GlyphLaneRules.MIN_APART then
				return false
			end
		end
		return true
	end
	local tryDepth = depth
	while true do
		local tryLat = lat
		while true do
			local x, y = s.spot(tryLat, tryDepth)
			if x ~= nil and apart(x, y) and (s.passable == nil or s.passable(x, y)) then
				return tryLat, tryDepth, x, y
			end
			if tryLat == 0 then
				break
			end
			tryLat = tryLat > 0 and math.max(0, tryLat - step) or math.min(0, tryLat + step)
		end
		if tryDepth <= 0 then
			return nil
		end
		tryDepth = math.max(0, tryDepth - step)
	end
end

-- How many of `creeps` ({ x =, y = }) stand within `radius` of (x, y), and the nearest one's distance.
local function CreepsNear(creeps, x, y, radius)
	local count, nearest = 0, math.huge
	for _, creep in ipairs(creeps or {}) do
		local distance = Distance(x, y, creep.x, creep.y)
		if distance <= radius then
			count = count + 1
		end
		if distance < nearest then
			nearest = distance
		end
	end
	return count, nearest
end

-- The middle slot's creep shift: 0, or +-MIDDLE_SHIFT toward the side with fewer of our creeps within CREEP_SIDE
-- (a tie: the side whose nearest creep is farther, then +). Only when one of them is within CREEP_NEAR of the middle.
local function MiddleShift(s, lat, depth)
	local x, y = s.spot(lat, depth)
	if x == nil or CreepsNear(s.creeps, x, y, GlyphLaneRules.CREEP_NEAR) == 0 then
		return 0
	end
	local shift = GlyphLaneRules.MIDDLE_SHIFT
	local function side(sx, sy)
		if sx == nil then
			return math.huge, 0
		end
		return CreepsNear(s.creeps, sx, sy, GlyphLaneRules.CREEP_SIDE)
	end
	local plusCount, plusNearest = side(s.spot(lat + shift, depth))
	local minusCount, minusNearest = side(s.spot(lat - shift, depth))
	if plusCount == math.huge and minusCount == math.huge then
		return 0
	end
	if plusCount < minusCount or (plusCount == minusCount and plusNearest >= minusNearest) then
		return shift
	end
	return -shift
end

-- The five slot spots of one Glyph wait, worked out once (by the first bot to pick a slot). s: spot (function(lat,
-- depth) -> x, y, or nil past the lane path's end), passable (optional function(x, y) -> bool), creeps ({ x =, y = }
-- of our creeps). Returns a list of 5 { lat =, depth =, x =, y =, shift = (the middle's creep shift: 0, 75 or -75),
-- moved = (an unwalkable spot was moved), blocked = (nothing walkable and apart: no x, y; no bot takes it) }.
function GlyphLaneRules.DiceSlots(s)
	local slots = {}
	for index, layout in ipairs(GlyphLaneRules.DICE) do
		local lat, depth = layout[1], layout[2]
		local shift = index == GlyphLaneRules.MIDDLE and MiddleShift(s, lat, depth) or 0
		lat = lat + shift
		local slot = { lat = lat, depth = depth, shift = shift, moved = false, blocked = false }
		local fitLat, fitDepth, x, y = WalkableSlot(s, lat, depth, slots)
		if fitLat ~= nil then
			slot.moved = fitLat ~= lat or fitDepth ~= depth
			slot.lat, slot.depth, slot.x, slot.y = fitLat, fitDepth, x, y
		else
			slot.blocked = true
		end
		slots[index] = slot
	end
	return slots
end

-- Which slot each newly waiting bot takes. s: slots (DiceSlots), taken ({ [index] = true }: slots other bots of this
-- wait already hold; nobody gives one up while the wait lasts), bots ({ lat =, along = } of each bot with no slot yet:
-- its lateral and its distance from the tower now). The new bots take the lowest free slots (the first N of the
-- order; a slot with no spot is skipped). They keep their order by lateral: the i-th bot by lat takes the i-th of those
-- slots by lat, and in a column of slots with one lat the bot nearer the tower takes the front one, so no bot walks
-- across a neighbour. (A greedy "nearest free slot" does cross: bots at lat 100 and 140, the first takes +150 and the
-- second is sent to -150.) A lone bot takes the free slot of the lowest free row nearest its own lat, so it stays on
-- its side. Returns a list parallel to s.bots: the slot index, or nil when no slot is free (a sixth waiter).
function GlyphLaneRules.AssignSlots(s)
	local bots, slots, taken = s.bots or {}, s.slots or {}, s.taken or {}
	local chosen = {}
	for index = 1, #slots do
		if #chosen >= #bots then
			break
		end
		if not taken[index] and slots[index].x ~= nil then
			chosen[#chosen + 1] = index
		end
	end
	if #bots == 1 and #chosen == 1 then
		local row, best = slots[chosen[1]].depth, chosen[1]
		local botLat = bots[1].lat or 0
		for index = 1, #slots do
			local slot = slots[index]
			if
				not taken[index]
				and slot.x ~= nil
				and slot.depth == row
				and math.abs(slot.lat - botLat) < math.abs(slots[best].lat - botLat)
			then
				best = index
			end
		end
		return { best }
	end
	local function nearerTower(a, b)
		local alongA, alongB = bots[a].along or 0, bots[b].along or 0
		if alongA ~= alongB then
			return alongA < alongB
		end
		return a < b
	end
	local order = {}
	for i = 1, #bots do
		order[i] = i
	end
	table.sort(order, function(a, b)
		local latA, latB = bots[a].lat or 0, bots[b].lat or 0
		if latA ~= latB then
			return latA < latB
		end
		return nearerTower(a, b)
	end)
	table.sort(chosen, function(a, b)
		if slots[a].lat ~= slots[b].lat then
			return slots[a].lat < slots[b].lat
		end
		if slots[a].depth ~= slots[b].depth then
			return slots[a].depth < slots[b].depth
		end
		return a < b
	end)
	local result = {}
	local first = 1
	while first <= #chosen do
		local last = first
		while last < #chosen and math.abs(slots[chosen[last + 1]].lat - slots[chosen[first]].lat) < 1 do
			last = last + 1
		end
		local column = {}
		for k = first, last do
			column[#column + 1] = order[k]
		end
		table.sort(column, nearerTower)
		for k = first, last do
			result[column[k - first + 1]] = chosen[k]
		end
		first = last + 1
	end
	return result
end

-- The distance from slot `index` to the nearest other slot in `held` ({ [index] = true }), or nil when no other one
-- is held (or a spot is unknown).
function GlyphLaneRules.SlotGap(slots, index, held)
	local own = slots[index]
	if own == nil or own.x == nil then
		return nil
	end
	local gap = nil
	for other in pairs(held or {}) do
		local slot = slots[other]
		if other ~= index and slot ~= nil and slot.x ~= nil then
			local distance = Distance(own.x, own.y, slot.x, slot.y)
			if gap == nil or distance < gap then
				gap = distance
			end
		end
	end
	return gap
end

return GlyphLaneRules
