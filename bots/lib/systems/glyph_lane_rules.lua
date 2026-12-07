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
-- The slot spots stand this far to the side of the lane path (the corners) or on it (the centre).
GlyphLaneRules.SLOT_LATERAL = 150
-- The slots fill a box on the lane: from reach + SLOT_FIRST to reach + SLOT_LAST from the tower, inside the wait's cap
-- (reach + 500; it turns a bot back from reach + 450 on). Team slots 1 and 2 take the near corners, 4 and 5 the far
-- ones, 3 the centre: four bots stand 240+ apart, five at least about 190 (the arc spread them about 380, games 078 /
-- 092; a 300-wide corridor can't hold five bots that far apart). The issue asked for one slot per 150 along the lane
-- (reach + 150, + 300, ...): slot 5 would then stand at reach + 750, past the cap and close to the 1600 at which the
-- wait drops the tower.
GlyphLaneRules.SLOT_FIRST = 150
GlyphLaneRules.SLOT_LAST = 390
-- Per team slot: the share of the box's depth (0 near, 1 far) and the side (+1 left of the path, -1 right, 0 on it).
GlyphLaneRules.SLOT_LAYOUT = {
	{ 0, 1 },
	{ 0, -1 },
	{ 0.5, 0 },
	{ 1, 1 },
	{ 1, -1 },
}
-- A bot this close to its slot spot has arrived.
GlyphLaneRules.ARRIVE = 75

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

-- Team slot 1..5 (others count as 3) -> the slot's along (from the tower) and lat (SLOT_LAYOUT): slots 1 and 2 at
-- reach + 150, 3 at reach + 270 on the path, 4 and 5 at reach + 390; 1 and 4 left of the path, 2 and 5 right.
function GlyphLaneRules.SlotSpot(slot, reach)
	local index = Clamp(math.floor(slot or 3), 1, 5)
	local layout = GlyphLaneRules.SLOT_LAYOUT[index]
	local depth = GlyphLaneRules.SLOT_LAST - GlyphLaneRules.SLOT_FIRST
	local along = (reach or 0) + GlyphLaneRules.SLOT_FIRST + layout[1] * depth
	return along, layout[2] * GlyphLaneRules.SLOT_LATERAL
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

-- The next "never stand still" step of a bot waiting on the lane with nothing to hit (game 078 rule: no standing
-- still), inside the corridor. s: along, lat (the bot in the lane frame), x, y (the bot), step (one step's length),
-- side (1 or -1: out along the lane or in; the caller flips it after every step), minAlong, maxAlong (the band to stay
-- in), maxLat, spot (function(along, lat) -> x, y or nil), allies ({ x =, y = } where the other waiting bots stand or
-- walk to), minGap (spread), passable (optional function(x, y) -> bool). Candidates: one step out or in on the bot's
-- lateral, then the same on the other side of the path, then across the path where it is; a candidate within a third of
-- a step of the bot, off the path's end or not walkable is skipped. The first one minGap+ from every ally wins, else
-- the one farthest from its nearest ally; none: the path itself at the band's nearest along. Returns x, y, the side
-- taken, the nearest ally's distance (nil: no ally).
function GlyphLaneRules.Step(s)
	local maxLat = s.maxLat or GlyphLaneRules.LATERAL_MAX
	local lat = Clamp(s.lat or 0, -maxLat, maxLat)
	local side = (s.side or 1) >= 0 and 1 or -1
	local step = s.step or 250
	local along = s.along or s.minAlong
	local function band(value)
		return Clamp(value, s.minAlong, s.maxAlong)
	end
	-- The other side of the path: at least a third of SLOT_LATERAL across, so a bot on the path line still moves.
	local otherLat = -lat
	if math.abs(otherLat) < GlyphLaneRules.SLOT_LATERAL / 3 then
		otherLat = lat >= 0 and -GlyphLaneRules.SLOT_LATERAL or GlyphLaneRules.SLOT_LATERAL
	end
	otherLat = Clamp(otherLat, -maxLat, maxLat)
	local tries = {
		{ band(along + side * step), lat, side },
		{ band(along - side * step), lat, -side },
		{ band(along + side * step), otherLat, side },
		{ band(along - side * step), otherLat, -side },
		{ band(along), otherLat, side },
	}
	local best, bestGap = nil, -1
	for _, try in ipairs(tries) do
		local cx, cy = s.spot(try[1], try[2])
		if cx ~= nil and Distance(cx, cy, s.x, s.y) >= step / 3 and (s.passable == nil or s.passable(cx, cy)) then
			local gap = nil
			for _, ally in ipairs(s.allies or {}) do
				local distance = Distance(cx, cy, ally.x, ally.y)
				if gap == nil or distance < gap then
					gap = distance
				end
			end
			if gap == nil or gap >= (s.minGap or 0) then
				return cx, cy, try[3], gap
			end
			if gap > bestGap then
				best, bestGap = { cx, cy, try[3] }, gap
			end
		end
	end
	if best == nil then
		local cx, cy = s.spot(band(along), 0)
		return cx, cy, -side, nil
	end
	return best[1], best[2], best[3], bestGap
end

return GlyphLaneRules
