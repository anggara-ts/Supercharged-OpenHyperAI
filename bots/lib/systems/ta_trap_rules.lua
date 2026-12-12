-- Pure rules for Templar Assassin's Psionic Traps (#390, maintainer, live game 122: "make lanaya to put her ulti like
-- mines ... on lanes to trap enemy escape path. the trap is more potent 3.5 seconds after put down. but i suggest she
-- spare 1 trap to use it immediately when needed"). No API calls: bots/heroes/hero_templar_assassin.lua passes plain
-- tables, so tests/test_ta_trap_rules.lua can check them.
--
-- Game data (Valve datafeed hero_id=46, templar_assassin_psionic_trap, 7.42): max_traps 5/8/11, cast range
-- 1600/1800/2000, trap_radius 400, slow 20% rising to 50% and damage 200/300/400 after trap_max_charge_duration 3.5 s,
-- trap_fade_time 2 s. Psionic Projection detonates a trap "as if it was fully charged", so the charge belongs to the
-- trap: the time since it was put down. Whether a trap beyond max_traps removes the oldest one is not in the datafeed
-- (unverified): these rules never place a lane or vision trap past max_traps - RESERVE (2).
local Rules = {}

Rules.TRAP_RADIUS = 400
-- An enemy hero counts as inside when within the radius less this (the old trap think used 400 - 12).
Rules.INSIDE_PAD = 12
Rules.CHARGE_TIME = 3.5
Rules.MAX_TRAPS = { 5, 8, 11 }
-- Lane mines: at most this far past the lane front toward the enemy's next tower, never within that tower's attack
-- range (700, scripts/npc/npc_units.txt "AttackRange", as in danger_map_rules.lua) plus TOWER_PAD.
Rules.AHEAD = 600
Rules.TOWER_RANGE = 700
Rules.TOWER_PAD = 250
-- Spacing (maintainer, live game ~12:00: "TA put traps too close to previous one, she could save for chasing or spread
-- the coverage"). A trap covers a circle of trap_radius 400 (datafeed hero_id=46), so two traps 700 apart overlap by
-- less than a third and 900 apart barely touch. Lane mines and vision traps keep SPACING (900) from every live trap, so
-- they spread over escape paths, runes, camps and lanes. A fight, chase or retreat trap (at a running enemy hero) may
-- sit closer than 700 to a live trap, but only when no live trap already covers its spot (within trap_radius 400).
-- A lane's mine is stale once its lane front is STALE_FRONT from it.
Rules.SPACING = 900
-- Lane and vision traps leave this many charges free (max_traps minus live) for fights and chases (max_traps 5/8/11,
-- cooldown 11/8/5: a chase trap has to be ready while the lane traps are still on cooldown).
Rules.RESERVE = 2
Rules.STALE_FRONT = 1500
-- An enemy is fleeing when one of our heroes is within FLEE_RANGE of it and it gets FLEE_MIN farther from that hero in
-- the look-ahead (the trap think runs every 0.3 s, so the hero file looks 0.5 s ahead).
Rules.FLEE_RANGE = 1200
Rules.FLEE_MIN = 25

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
Rules.Dist = dist

-- max_traps from the ability (special) when it gives one, else the datafeed values by level; 0 before level 1.
function Rules.MaxTraps(level, special)
	if special ~= nil and special > 0 then
		return special
	end
	if level == nil or level < 1 then
		return 0
	end
	return Rules.MAX_TRAPS[math.min(level, #Rules.MAX_TRAPS)]
end

-- A lane or vision trap may go down only while RESERVE traps stay spare after it: live + 1 <= max - RESERVE.
function Rules.CanPlace(live, maxTraps)
	return (live or 0) + 1 <= (maxTraps or 0) - Rules.RESERVE
end

-- Distance from spot to the nearest of traps ({ x, y } each); math.huge with none.
function Rules.NearestTrap(spot, traps)
	local nearest = math.huge
	for _, trap in ipairs(traps or {}) do
		local d = dist(spot, trap)
		if d < nearest then
			nearest = d
		end
	end
	return nearest
end

-- May a trap of this kind go at spot? kind "fight" (a chase or retreat trap at a running enemy hero): yes unless a live
-- trap covers the spot (nearest <= TRAP_RADIUS). Any other kind (mine, vision): nearest >= SPACING. Returns ok, nearest.
function Rules.SpotOk(kind, spot, traps)
	local nearest = Rules.NearestTrap(spot, traps)
	if kind == "fight" then
		return nearest > Rules.TRAP_RADIUS, nearest
	end
	return nearest >= Rules.SPACING, nearest
end

-- The mine spot of one lane: from the lane front toward the enemy's next tower, AHEAD at most, and never closer to that
-- tower than TOWER_RANGE + TOWER_PAD. front and tower are { x, y }. Returns the spot, or nil and why (no-tower: the lane
-- has no enemy tower left; tower: the front already stands in that tower's reach).
function Rules.MineSpot(front, tower)
	if front == nil or tower == nil then
		return nil, "no-tower"
	end
	local d = dist(front, tower)
	local room = d - (Rules.TOWER_RANGE + Rules.TOWER_PAD)
	if room <= 0 then
		return nil, "tower"
	end
	local ahead = math.min(Rules.AHEAD, room)
	return { x = front.x + (tower.x - front.x) / d * ahead, y = front.y + (tower.y - front.y) / d * ahead }
end

-- s: {
--   ta         { x, y } Templar Assassin, castRange her trap's cast range
--   lanes      { { lane, front = { x, y }, tower = { x, y } or nil } } for each lane
--   traps      { { x, y, kind = "mine" | "vision" | "fight", lane, key } } every live trap (and a trap just ordered)
--   live       live traps (the ordered one included), maxTraps
--   passable   optional function(spot) -> bool
-- }
-- Returns { act = "place", spot, lane } (a new mine), { act = "retire", key, lane } (the budget is full: spring this
-- stale mine of the lane first), or { act = nil, why } with why: none (no lane wants a mine), spare (the budget is full).
function Rules.ChooseMine(s)
	local best, bestDist
	for _, lane in ipairs(s.lanes or {}) do
		local covered = false
		for _, trap in ipairs(s.traps or {}) do
			if trap.kind == "mine" and trap.lane == lane.lane and dist(trap, lane.front) <= Rules.STALE_FRONT then
				covered = true
				break
			end
		end
		local spot = not covered and Rules.MineSpot(lane.front, lane.tower) or nil
		if spot ~= nil then
			local d = dist(s.ta, spot)
			local ok = d <= (s.castRange or 0) and (s.passable == nil or s.passable(spot))
			if ok then
				for _, trap in ipairs(s.traps or {}) do
					if dist(trap, spot) < Rules.SPACING then
						ok = false
						break
					end
				end
			end
			if ok and (bestDist == nil or d < bestDist) then
				best, bestDist = { spot = spot, lane = lane.lane }, d
			end
		end
	end
	if best == nil then
		return { why = "none" }
	end
	if Rules.CanPlace(s.live, s.maxTraps) then
		return { act = "place", spot = best.spot, lane = best.lane }
	end
	for _, trap in ipairs(s.traps or {}) do
		if trap.kind == "mine" and trap.lane == best.lane then
			return { act = "retire", key = trap.key, lane = best.lane }
		end
	end
	return { why = "spare" }
end

-- A fight trap took the spare (live >= max_traps). With no enemy hero near (the caller's condition), the trap to spring
-- so one is free again: the oldest fight trap, else the oldest trap. traps: { { key, kind, first, retire } }. Returns
-- its key, or nil when a trap is spare already or one is already on its way out.
function Rules.RestoreSpare(traps, live, maxTraps)
	local retiring = 0
	for _, trap in ipairs(traps or {}) do
		if trap.retire then
			retiring = retiring + 1
		end
	end
	if (maxTraps or 0) <= 0 or (live or 0) - retiring < maxTraps then
		return nil
	end
	local function rank(trap)
		return trap.kind == "fight" and 0 or 1
	end
	local best
	for _, trap in ipairs(traps or {}) do
		if trap.key ~= nil then
			if
				best == nil
				or rank(trap) < rank(best)
				or rank(trap) == rank(best) and (trap.first or 0) < (best.first or 0)
			then
				best = trap
			end
		end
	end
	return best ~= nil and best.key or nil
end

-- s: {
--   age        seconds since the trap was put down, chargeTime (CHARGE_TIME when nil)
--   kind       "mine" | "vision" | "fight"
--   enemies    { { dist, distSoon (to the trap now and in the look-ahead), ourDist, ourDistSoon (to the nearest of our
--              heroes now and in the look-ahead, nil when none), chased (an ally attacks or chases it), low (low HP or
--              regenerating) } } enemy heroes near the trap
--   taNear     Templar Assassin within 1200 of the trap, allyNear another of our heroes within 800. A lane mine ignores
--              both: Templar laning stands within 1200 of her lane's mine, and an enemy laner stepping back onto it is
--              not running away. Only a fleeing, chased or low enemy sets a mine off.
--   dying      the trap is hurt or under attack (trap_health 2: one more hit kills it)
--   creepWave  4+ enemy lane creeps with a ranged one on the trap and none of our heroes near
--   retire     spring this trap (a stale lane mine, or the oldest trap to free the spare)
-- }
-- Returns spring (bool), why, enemy (index in enemies or nil), charged (bool). why when spring: dying, flee, chase, low,
-- near, leaving (an uncharged trap whose enemy is about to walk out), kill (uncharged, a low enemy with us there), stale,
-- creeps. why when not: charging (an enemy inside, wait for full charge), hold (an enemy inside, nobody to follow up),
-- none.
function Rules.Spring(s)
	local charged = (s.age or 0) >= (s.chargeTime or Rules.CHARGE_TIME)
	if s.dying then
		return true, "dying", nil, charged
	end
	local inside = Rules.TRAP_RADIUS - Rules.INSIDE_PAD
	local near = (s.taNear or s.allyNear) and s.kind ~= "mine"
	local waitWhy, waitIndex
	for index, enemy in ipairs(s.enemies or {}) do
		if (enemy.dist or math.huge) <= inside then
			local flee = enemy.ourDist ~= nil
				and enemy.ourDist <= Rules.FLEE_RANGE
				and (enemy.ourDistSoon or 0) > enemy.ourDist + Rules.FLEE_MIN
			local leaving = (enemy.distSoon or 0) > Rules.TRAP_RADIUS
			local follow = near or enemy.chased
			if charged then
				if flee then
					return true, "flee", index, charged
				elseif enemy.chased then
					return true, "chase", index, charged
				elseif enemy.low then
					return true, "low", index, charged
				elseif near then
					return true, "near", index, charged
				end
				waitWhy, waitIndex = waitWhy or "hold", waitIndex or index
			else
				if leaving and (follow or flee or enemy.low) then
					return true, "leaving", index, charged
				elseif enemy.low and follow then
					return true, "kill", index, charged
				end
				waitWhy, waitIndex = "charging", index
			end
		end
	end
	if waitWhy ~= nil then
		return false, waitWhy, waitIndex, charged
	end
	if s.retire then
		return true, "stale", nil, charged
	end
	if charged and s.creepWave and s.kind ~= "mine" then
		return true, "creeps", nil, charged
	end
	return false, "none", nil, charged
end

return Rules
