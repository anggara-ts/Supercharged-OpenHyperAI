-- Pure rules for the farm mode's enemy-half withdraw walk (#12): the walk home must not go through enemy heroes on the
-- way. No API calls, so tests/test_withdraw_route_rules.lua can check them; the runtime part is withdraw_route.lua.
--
-- Live game 187, 21:01-21:16: Bex walked home alone from the Dire bot T2 push (`[SHy-FARM] enemy-half-withdraw
-- why=fewer-alive at=5091,126 to=-1524,-1507`). At t=1266 Lion (2861,-1226), Crystal Maiden (2186,-1435) and Sniper
-- (1502,-1369) stood on her straight line home; she kept walking it (t=1272 at 2854,-1131) and died at t=1276 at
-- 2468,-1517 (`alone=yes enemies=3`). The walk went straight at the nearest tower whoever stood on the way.
local Rules = {}

-- An enemy hero this close to the straight walk ahead of the bot blocks it.
Rules.PATH_NEAR = 600
-- A detour keeps at least this far from every such enemy hero.
Rules.KEEP = 900
-- The side points around a blocking hero lie this far beside the line, at his spot along it.
Rules.SIDE = Rules.KEEP + 250
-- Only enemies ahead of the bot (along the walk past this share) block it; one behind is chasing, not on the way.
Rules.AHEAD = 0.02

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
Rules.Dist = Dist

-- Distance from p to the segment a-b, and where along it the nearest point lies (0 at a, 1 at b; unclamped).
function Rules.SegmentDist(p, a, b)
	local vx, vy = b.x - a.x, b.y - a.y
	local len2 = vx * vx + vy * vy
	if len2 <= 0 then
		return Dist(p, a), 0
	end
	local t = ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2
	local tc = math.max(0, math.min(1, t))
	return Dist(p, { x = a.x + vx * tc, y = a.y + vy * tc }), t
end

-- The enemy hero nearest to the walk from -> to among those ahead within PATH_NEAR, or nil.
function Rules.Blocker(from, to, enemies)
	local best, bestDist = nil, math.huge
	for _, enemy in ipairs(enemies or {}) do
		local dist, t = Rules.SegmentDist(enemy, from, to)
		if t > Rules.AHEAD and dist <= Rules.PATH_NEAR and dist < bestDist then
			best, bestDist = enemy, dist
		end
	end
	return best, bestDist
end

-- How close the walk from -> to comes to any enemy hero.
local function Clearance(from, to, enemies)
	local closest = math.huge
	for _, enemy in ipairs(enemies or {}) do
		closest = math.min(closest, (Rules.SegmentDist(enemy, from, to)))
	end
	return closest
end
Rules.Clearance = Clearance

-- Where the withdraw walks now.
--   from, to   the bot and the walk's goal (our tower), points { x =, y = }
--   enemies    enemy heroes visible or seen in the last few seconds, { x =, y =, name = }
--   allies     our heroes and towers the bot could walk to instead, { x =, y =, kind = "hero"|"tower", name = }
-- Returns via (a point, or nil to walk straight to the goal), why ("clear" / "detour" / "ally" / "none"), the blocking
-- enemy (or nil) and the kind of the via ("side" / "hero" / "tower").
--   clear    no enemy hero ahead within PATH_NEAR of the straight walk
--   detour   a via whose first leg keeps KEEP from every enemy hero, the shortest such walk to the goal
--   ally     no such via: the nearest of our heroes (the retreat mode takes over from there if it must)
--   none     no via and no ally hero: the straight walk stays
function Rules.Route(from, to, enemies, allies)
	local blocker = Rules.Blocker(from, to, enemies)
	if blocker == nil then
		return nil, "clear", nil, nil
	end
	local candidates = {}
	for _, ally in ipairs(allies or {}) do
		candidates[#candidates + 1] = { x = ally.x, y = ally.y, kind = ally.kind or "hero" }
	end
	-- Side points beside each hero on the way, at SIDE and 2x SIDE (game 187: three heroes in a row; one SIDE beside the
	-- nearest still passed Lion at 842).
	local vx, vy = to.x - from.x, to.y - from.y
	local len = math.sqrt(vx * vx + vy * vy)
	if len > 0 then
		local nx, ny = -vy / len, vx / len
		for _, enemy in ipairs(enemies or {}) do
			local dist, t = Rules.SegmentDist(enemy, from, to)
			if t > Rules.AHEAD and dist <= Rules.PATH_NEAR then
				t = math.min(1, t)
				local px, py = from.x + vx * t, from.y + vy * t
				for _, side in ipairs({ 1, -1 }) do
					for _, scale in ipairs({ 1, 2 }) do
						local off = Rules.SIDE * side * scale
						candidates[#candidates + 1] = { x = px + nx * off, y = py + ny * off, kind = "side" }
					end
				end
			end
		end
	end
	local best, bestCost = nil, math.huge
	for _, via in ipairs(candidates) do
		if Clearance(from, via, enemies) >= Rules.KEEP then
			local cost = Dist(from, via) + Dist(via, to)
			if cost < bestCost then
				best, bestCost = via, cost
			end
		end
	end
	if best ~= nil then
		return { x = best.x, y = best.y }, "detour", blocker, best.kind
	end
	local nearest, nearestDist = nil, math.huge
	for _, ally in ipairs(allies or {}) do
		if (ally.kind or "hero") == "hero" and Dist(from, ally) < nearestDist then
			nearest, nearestDist = ally, Dist(from, ally)
		end
	end
	if nearest ~= nil then
		return { x = nearest.x, y = nearest.y }, "ally", blocker, "hero"
	end
	return nil, "none", blocker, nil
end

return Rules
