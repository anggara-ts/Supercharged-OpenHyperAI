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
-- Mines off the creep path (maintainer, live game 121 ~11:30-13:00: "she would put a trap on lane and spring it when
-- enemy creep is passing rather to trap heroes"). A new trap is visible until its invisibility fades in over
-- trap_fade_time 2 s, and creeps deal 25% damage to traps (datafeed hero_id=46 notes), so a mine dropped on the wave's
-- path was hit and sprung on creeps at age 0.6 and 1.6 (game 121, -6298,3139 and -6312,2806). The mine now goes
-- MINE_OFFSET to the side of the lane path (GetLocationAlongLane): 300 keeps it off the line creeps walk, while its
-- trap_radius 400 still reaches 100 across that line, where laning heroes stand and walk. A spot nearer than
-- MIN_CREEP_DIST (250) to the path (a lane bend) is refused.
Rules.MINE_OFFSET = 300
Rules.MIN_CREEP_DIST = 250
-- Enemy creeps: a creep acquires a visible unit within its acquisition range (scripts/npc/npc_units.txt, as in
-- LaneTowerRules.AGGRO_ACQUIRE: melee 500, ranged 600, siege 800) and walks at 325. No mine goes within a creep's
-- acquisition range (+ ACQUIRE_PAD), within WAVE_NEAR (800, the siege creep's reach) of a creep walking toward it, or
-- where a walking creep's next WAVE_PATH_TIME (10 s, far more than the 0.3 s cast point + 2 s fade-in) comes within its
-- acquisition range.
Rules.CREEP_ACQUIRE = { melee = 500, ranged = 600, siege = 800 }
Rules.ACQUIRE_PAD = 50
Rules.WAVE_NEAR = 800
Rules.CREEP_SPEED = 325
Rules.WAVE_PATH_TIME = 10
-- A mine lost to creeps blocks new mines within LOST_RADIUS of it for LOST_TIME seconds (live game 121: the second mine
-- went 333 from the first, 28 s later, and died the same way).
Rules.LOST_RADIUS = 800
Rules.LOST_TIME = 30
-- Creep springs: only while Templar pushes or farms by the trap, with RESERVE traps free, and PUSH_CREEPS or more enemy
-- creeps inside the radius (the slow and the charged damage then help the push).
Rules.PUSH_CREEPS = 3

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
Rules.Dist = dist

-- Distance from spot to a polyline path ({ { x, y } ... }, at least two points). Returns the distance, the nearest point
-- on the path ({ x, y }) and that segment's unit direction (ux, uy); math.huge with no path.
function Rules.PathDist(spot, path)
	local best, bestPoint, bestUx, bestUy = math.huge, nil, 0, 0
	for i = 1, #(path or {}) - 1 do
		local a, b = path[i], path[i + 1]
		local sx, sy = b.x - a.x, b.y - a.y
		local len2 = sx * sx + sy * sy
		if len2 > 1e-9 then
			local t = ((spot.x - a.x) * sx + (spot.y - a.y) * sy) / len2
			t = math.max(0, math.min(1, t))
			local point = { x = a.x + sx * t, y = a.y + sy * t }
			local d = dist(spot, point)
			if d < best then
				local len = math.sqrt(len2)
				best, bestPoint, bestUx, bestUy = d, point, sx / len, sy / len
			end
		end
	end
	return best, bestPoint, bestUx, bestUy
end

-- The two off-path spots beside base: MINE_OFFSET to each side of the lane path's nearest point, the side facing
-- centre (the map centre { 0, 0 } when nil: the jungle and river side, where heroes come into the lane) first.
-- Returns { { spot, side = "centre" | "edge", creepDist } ... }, or {} without a path.
function Rules.OffPathSpots(base, path, centre)
	local _, point, ux, uy = Rules.PathDist(base, path)
	if point == nil then
		return {}
	end
	centre = centre or { x = 0, y = 0 }
	local nx, ny = -uy, ux
	if (centre.x - point.x) * nx + (centre.y - point.y) * ny < 0 then
		nx, ny = -nx, -ny
	end
	local spots = {}
	for _, side in ipairs({ { 1, "centre" }, { -1, "edge" } }) do
		local spot = { x = point.x + nx * side[1] * Rules.MINE_OFFSET, y = point.y + ny * side[1] * Rules.MINE_OFFSET }
		spots[#spots + 1] = { spot = spot, side = side[2], creepDist = (Rules.PathDist(spot, path)) }
	end
	return spots
end

-- May a mine go at spot with these enemy creeps around? creeps: { { x, y, vx, vy (units per second, 0 when still),
-- acquire (acquisition range, CREEP_ACQUIRE.ranged when nil) } }. Returns ok, why (creep-near: a creep can acquire it
-- now; creep-coming: a creep walks toward it within WAVE_NEAR; creep-path: a walking creep passes within its acquisition
-- range in the next WAVE_PATH_TIME), and the distance to the nearest creep (math.huge with none).
function Rules.WaveClear(spot, creeps)
	local nearest, why = math.huge, nil
	for _, creep in ipairs(creeps or {}) do
		local d = dist(spot, creep)
		nearest = math.min(nearest, d)
		local acquire = (creep.acquire or Rules.CREEP_ACQUIRE.ranged) + Rules.ACQUIRE_PAD
		local speed = math.sqrt((creep.vx or 0) ^ 2 + (creep.vy or 0) ^ 2)
		local blocked
		if d <= acquire then
			blocked = "creep-near"
		elseif speed > 1 then
			local ux, uy = creep.vx / speed, creep.vy / speed
			local along = (spot.x - creep.x) * ux + (spot.y - creep.y) * uy
			if along > 0 then
				local side = math.abs((spot.x - creep.x) * uy - (spot.y - creep.y) * ux)
				if d <= Rules.WAVE_NEAR then
					blocked = "creep-coming"
				elseif along <= Rules.CREEP_SPEED * Rules.WAVE_PATH_TIME and side <= acquire then
					blocked = "creep-path"
				end
			end
		end
		if blocked ~= nil and why == nil then
			why = blocked
		end
	end
	return why == nil, why, nearest
end

-- Is spot within LOST_RADIUS of a mine lost (to creeps) less than LOST_TIME ago? lost: { { x, y, t } }.
function Rules.LostBlocked(spot, lost, now)
	for _, entry in ipairs(lost or {}) do
		if (now or 0) - (entry.t or -math.huge) < Rules.LOST_TIME and dist(spot, entry) <= Rules.LOST_RADIUS then
			return true
		end
	end
	return false
end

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

-- Chase and retreat traps on the escape path (#390, maintainer, live game 132, 13:21: "TA seems to cast trap on enemy
-- instead of behind them where they may escape path"). Game data (npc_dota_hero_templar_assassin.txt, 2026-12-11):
-- AbilityCastPoint 0.3, trap_radius 400, instant_trap_damage 0, slow movement_speed_min 20 rising to movement_speed_max
-- 50 and trap_bonus_damage 200/300/400 over trap_max_charge_duration 3.5. A trap put on the enemy is sprung `leaving` as
-- it walks out, under a second old: 20% slow, no damage (game 131: 11 of 35 chase traps sprung so under 1.5 s). On the
-- path ahead, the trap charges while the enemy walks to it.
-- Lead: Spring sets an uncharged trap off as "leaving" once the enemy's spot SPRING_EARLY ahead (the hero file's 0.5 s
-- look-ahead, plus half of the 0.3 s trap think) is out of the radius. A runner going straight through is still
-- inside at full charge when ahead + TRAP_RADIUS >= speed * (cast point + CHARGE_TIME + SPRING_EARLY), so lead
-- (seconds of its speed, cast point added on top) = CHARGE_TIME + SPRING_EARLY - TRAP_RADIUS / speed, between
-- ESCAPE_LEAD_MIN and ESCAPE_LEAD_MAX (250 speed: 2.55 s, 713 ahead; 300: 2.82 s, 935 ahead). ahead stays between
-- ESCAPE_AHEAD_MIN and ESCAPE_AHEAD_MAX (a faster enemy gets a trap about 90% charged); nearer than ESCAPE_AHEAD_MIN
-- (cast range or terrain) there is no escape trap.
Rules.SPRING_EARLY = 0.65
Rules.ESCAPE_LEAD_MIN = 1.5
Rules.ESCAPE_LEAD_MAX = 3.0
Rules.ESCAPE_AHEAD_MIN = 400
Rules.ESCAPE_AHEAD_MAX = 1000
Rules.ESCAPE_STEP = 50
-- An enemy this slow (a 50% trap slow or more on a 300-350 hero) or rooted / stunned cannot walk out of a trap put on it.
Rules.PINNED_SPEED = 250

-- The lead in seconds (cast point not included) for an enemy moving at speed.
function Rules.EscapeLead(speed)
	if speed == nil or speed <= 0 then
		return Rules.ESCAPE_LEAD_MIN
	end
	return math.max(
		Rules.ESCAPE_LEAD_MIN,
		math.min(Rules.ESCAPE_LEAD_MAX, Rules.CHARGE_TIME + Rules.SPRING_EARLY - Rules.TRAP_RADIUS / speed)
	)
end

-- Where a chased enemy runs when it is not moving steadily: of homes ({ { x, y } ... }: its living towers, then its
-- Ancient or fountain), the nearest one that does not lie past our chaser (chaser { x, y } or nil: the direction to it
-- points away from the chaser); the nearest one when every home lies past the chaser. nil without homes.
function Rules.EscapeHome(enemyPos, homes, chaserPos)
	local best, bestDist, any, anyDist
	for _, home in ipairs(homes or {}) do
		local d = dist(enemyPos, home)
		if anyDist == nil or d < anyDist then
			any, anyDist = home, d
		end
		local away = true
		if chaserPos ~= nil then
			local hx, hy = home.x - enemyPos.x, home.y - enemyPos.y
			away = hx * (enemyPos.x - chaserPos.x) + hy * (enemyPos.y - chaserPos.y) > 0
		end
		if away and (bestDist == nil or d < bestDist) then
			best, bestDist = home, d
		end
	end
	return best or any
end

-- The trap spot on the enemy's escape path.
--   enemyPos   { x, y } the enemy now; dirOrNil { x, y } its movement direction when steady (any length), else nil
--   homePos    { x, y } where it runs when not moving steadily (EscapeHome; for a retreat trap: Templar herself)
--   speed      its movement speed; lead seconds of it ahead (EscapeLead when nil); castPoint added (0.3 when nil)
--   castRange, myPos  the trap's cast range and Templar; passable optional function(spot) -> bool
-- The spot goes lead + castPoint of speed ahead (ESCAPE_AHEAD_MIN..MAX), and steps back toward the enemy by ESCAPE_STEP
-- until it is in cast range and passable. Returns spot, ahead (its distance from the enemy), lead; or nil, why: no-dir
-- (neither a direction nor a home), range (no spot ESCAPE_AHEAD_MIN or more ahead in cast range), blocked (none
-- passable).
function Rules.EscapeSpot(enemyPos, dirOrNil, homePos, speed, lead, castRange, myPos, passable, castPoint)
	local dx, dy
	if dirOrNil ~= nil then
		dx, dy = dirOrNil.x, dirOrNil.y
	elseif homePos ~= nil then
		dx, dy = homePos.x - enemyPos.x, homePos.y - enemyPos.y
	end
	local len = dx ~= nil and math.sqrt(dx * dx + dy * dy) or 0
	if len < 1 then
		return nil, "no-dir"
	end
	dx, dy = dx / len, dy / len
	lead = lead or Rules.EscapeLead(speed)
	local ahead = (speed or 0) * (lead + (castPoint or 0.3))
	ahead = math.max(Rules.ESCAPE_AHEAD_MIN, math.min(Rules.ESCAPE_AHEAD_MAX, ahead))
	local why = "range"
	while ahead >= Rules.ESCAPE_AHEAD_MIN do
		local spot = { x = enemyPos.x + dx * ahead, y = enemyPos.y + dy * ahead }
		if dist(spot, myPos) <= (castRange or 0) then
			if passable == nil or passable(spot) then
				return spot, ahead, lead
			end
			why = "blocked"
		end
		ahead = ahead - Rules.ESCAPE_STEP
	end
	return nil, why
end

-- May a chase trap go on the enemy itself? Only when it cannot walk out before the trap charges: rooted, stunned or
-- slower than PINNED_SPEED, or low (it dies to the uncharged spring's slow plus our hits: Spring's kill reason).
-- s: { rooted, stunned, speed, low }. Returns ok, why (rooted | stunned | slow | low).
function Rules.OnTarget(s)
	if s.rooted then
		return true, "rooted"
	elseif s.stunned then
		return true, "stunned"
	elseif s.speed ~= nil and s.speed < Rules.PINNED_SPEED then
		return true, "slow"
	elseif s.low then
		return true, "low"
	end
	return false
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
--   lanes      { { lane, front = { x, y }, tower = { x, y } or nil, path = { { x, y } ... } (the lane's creep path) } }
--   traps      { { x, y, kind = "mine" | "vision" | "fight", lane, key } } every live trap (and a trap just ordered)
--   live       live traps (the ordered one included), maxTraps
--   passable   optional function(spot) -> bool
--   creeps     enemy creeps for WaveClear, lost / now: mines lost to creeps for LostBlocked, centre for OffPathSpots
-- }
-- Each lane's spot is one of OffPathSpots(MineSpot(front, tower)), the centre side first, that is creepDist >=
-- MIN_CREEP_DIST from the path, in cast range, passable, SPACING from every trap, not LostBlocked and WaveClear.
-- Returns { act = "place", spot, lane, side, creepDist } (a new mine), { act = "retire", key, lane } (live is at
-- max_traps - RESERVE: spring the most useless trap via PickUselessTrap so the new mine can go down), or { act = nil,
-- why } with why: none (no lane wants a mine), spare (the budget is full and nothing to retire). skips lists the lanes
-- in cast range whose spots were refused by the path, the creeps or a lost mine: { { lane, spot, creepDist, why =
-- on-path | lost | creep-near | creep-coming | creep-path, creep } } (the centre side's reason).
function Rules.ChooseMine(s)
	local best, bestDist
	local skips = {}
	for _, lane in ipairs(s.lanes or {}) do
		local covered = false
		for _, trap in ipairs(s.traps or {}) do
			if trap.kind == "mine" and trap.lane == lane.lane and dist(trap, lane.front) <= Rules.STALE_FRONT then
				covered = true
				break
			end
		end
		local base = not covered and Rules.MineSpot(lane.front, lane.tower) or nil
		local skip
		for _, candidate in ipairs(base ~= nil and Rules.OffPathSpots(base, lane.path, s.centre) or {}) do
			local spot = candidate.spot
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
			if ok then
				local why, creep
				if candidate.creepDist < Rules.MIN_CREEP_DIST then
					why = "on-path"
				elseif Rules.LostBlocked(spot, s.lost, s.now) then
					why = "lost"
				else
					local clear, waveWhy, nearest = Rules.WaveClear(spot, s.creeps)
					if not clear then
						why, creep = waveWhy, nearest
					end
				end
				if why == nil then
					if bestDist == nil or d < bestDist then
						best, bestDist =
							{
								spot = spot,
								lane = lane.lane,
								side = candidate.side,
								creepDist = candidate.creepDist,
							}, d
					end
					skip = nil
					break
				end
				skip = skip
					or { lane = lane.lane, spot = spot, creepDist = candidate.creepDist, why = why, creep = creep }
			end
		end
		if skip ~= nil then
			skips[#skips + 1] = skip
		end
	end
	if best == nil then
		return { why = "none", skips = skips }
	end
	if Rules.CanPlace(s.live, s.maxTraps) then
		return {
			act = "place",
			spot = best.spot,
			lane = best.lane,
			side = best.side,
			creepDist = best.creepDist,
			skips = skips,
		}
	end
	-- live >= max_traps - RESERVE: free the most useless trap (no time-expire while under that count).
	local fronts = {}
	for _, lane in ipairs(s.lanes or {}) do
		fronts[lane.lane] = lane.front
	end
	for _, trap in ipairs(s.traps or {}) do
		if trap.kind == "mine" and trap.lane ~= nil and fronts[trap.lane] ~= nil then
			trap.frontDist = dist(trap, fronts[trap.lane])
		end
	end
	local key = Rules.PickUselessTrap(s.traps)
	if key ~= nil then
		return { act = "retire", key = key, lane = best.lane }
	end
	return { why = "spare", skips = skips }
end

-- When the live count sits at max_traps - RESERVE and a new place needs a slot (ChooseMine), or a fight filled every
-- slot (RestoreSpare), spring the most useless trap. Ranking (lower = retire first); no time-expire while under that
-- count (maintainer, live match 9142687804: "expire after 8 second does not make sense. the trap should be spread over
-- the map... if we want to put expiration, then expire the most useless trap when count of traps = max trap - 2"):
--   0  never-entered escape (spot == "escape" and not entered): a chase/retreat path trap nobody walked into
--   1  stale lane mine (kind == "mine", frontDist > STALE_FRONT when known)
--   2  other traps (fight / vision / fresh mine)
--   3  anchor (last: Psionic Projection landing)
-- Within one rank, older first (smaller first). traps: { { key, kind, first, retire, spot, entered, frontDist } }.
-- Returns the key, or nil when every trap is already retiring or the list is empty.
function Rules.PickUselessTrap(traps)
	local function rank(trap)
		if trap.kind == "anchor" then
			return 3
		end
		if trap.spot == "escape" and not trap.entered then
			return 0
		end
		if trap.kind == "mine" and (trap.frontDist or 0) > Rules.STALE_FRONT then
			return 1
		end
		return 2
	end
	local best
	for _, trap in ipairs(traps or {}) do
		if trap.key ~= nil and not trap.retire then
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

-- A fight trap took the spare (live >= max_traps). With no enemy hero near (the caller's condition), the trap to spring
-- so one is free again: PickUselessTrap. traps: { { key, kind, first, retire, spot, entered, frontDist } }. Returns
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
	return Rules.PickUselessTrap(traps)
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
--   heroHit    an enemy hero attacks the hurt trap, so it is not creeps alone that hit it
--   creeps     enemy lane creeps inside the trap radius
--   push       Templar pushes or farms within 1200 of the trap; spare: RESERVE traps are free (max_traps - live)
--   retire     spring this trap (a stale lane mine, or the oldest trap to free the spare)
-- }
-- enemies may hold heroes beyond the radius: only dist (inside) or, for a dying trap, distSoon <= TRAP_RADIUS count.
-- Returns spring (bool), why, enemy (index in enemies or nil), charged (bool). why when spring: dying (an enemy hero is
-- in or walking into the radius), push-creeps (a dying trap among PUSH_CREEPS+ creeps while Templar pushes with spare
-- traps), flee, chase, low, near, leaving (an uncharged trap whose enemy is about to walk out), kill (uncharged, a low
-- enemy with us there), stale, creeps (charged, not a lane mine, PUSH_CREEPS+ creeps while she pushes with spare traps).
-- An anchor springs like a lane mine. A hurt trap (one more hit kills it) with an enemy hero in reach goes off at once, whatever its kind; one marked retire
-- still goes off as stale. why when not: no-target (dying, no enemy hero in reach and no creep near the trap),
-- creeps-only (dying, no enemy hero in reach but creeps inside: live game 121, both lane mines went off on creeps
-- alone), hero-out (dying from a hero outside the radius: the slow would catch nobody), charging (an enemy inside,
-- wait for full charge), hold (an enemy inside, nobody to follow up), none.
function Rules.Spring(s)
	local charged = (s.age or 0) >= (s.chargeTime or Rules.CHARGE_TIME)
	local pushCreeps = s.push and s.spare and (s.creeps or 0) >= Rules.PUSH_CREEPS
	if s.dying then
		for index, enemy in ipairs(s.enemies or {}) do
			if (enemy.dist or math.huge) <= Rules.TRAP_RADIUS or (enemy.distSoon or math.huge) <= Rules.TRAP_RADIUS then
				return true, "dying", index, charged
			end
		end
		if pushCreeps then
			return true, "push-creeps", nil, charged
		end
		-- A hurt trap stays hurt (trap_health 2): a stale or spare-freeing retire must still go through, or the budget
		-- jams on it.
		if s.retire then
			return true, "stale", nil, charged
		end
		local stopWhy = "no-target"
		if s.heroHit then
			stopWhy = "hero-out"
		elseif (s.creeps or 0) > 0 then
			stopWhy = "creeps-only"
		end
		return false, stopWhy, nil, charged
	end
	local inside = Rules.TRAP_RADIUS - Rules.INSIDE_PAD
	-- A lane mine or an anchor ignores our heroes standing near (an anchor is kept as a Psionic Projection landing).
	local still = s.kind == "mine" or s.kind == "anchor"
	local near = (s.taNear or s.allyNear) and not still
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
	if charged and pushCreeps and not still then
		return true, "creeps", nil, charged
	end
	return false, "none", nil, charged
end

-- Psionic Projection (Scepter, templar_assassin_trap_teleport; game files 2026-12-11,
-- scripts/npc/heroes/npc_dota_hero_templar_assassin.txt): a point order, AbilityCastPoint 0.2, AbilityChannelTime 2,
-- AbilityCooldown 10, AbilityManaCost 50; she lands on a Psionic Trap and it detonates "as if fully charged".
-- Defend travel (#390, maintainer, live game 7132d75, 74:30: "TA walk back to defend so far instead of TP or use psionic
-- projection to teleport to her trap"): defending a lane, a live trap within PROJECTION_TRAP_RADIUS of a point she
-- defends, she farther than PROJECTION_MIN_DIST from that point (the landing saves at least 1800 of walking, about 4 s,
-- against the 2.2 s cast), and no enemy hero within PROJECTION_SAFE_RADIUS of her (a stun or silence cuts the 2 s
-- channel; #192's escape projection uses the same 900).
Rules.PROJECTION_TRAP_RADIUS = 1200
Rules.PROJECTION_MIN_DIST = 3000
Rules.PROJECTION_SAFE_RADIUS = 900
-- A ready TP wins only when its landing is this much nearer the point than the trap (map-scale choice: a TP's 3 s
-- channel against the projection's 2.2 s is about 300 of walking).
Rules.PROJECTION_TP_MARGIN = 300
-- Anchors: one trap ANCHOR_BACK behind each of our T3 spots toward our Ancient (the high-ground side, away from the
-- creeps that attack the T3), as a Psionic Projection landing for the base defence.
Rules.ANCHOR_BACK = 500

-- s: {
--   ta         { x, y } Templar Assassin
--   points     { { x, y, name, tpLand = { x, y } or nil } } the spots she defends (the lane's rim, its enemy front, our
--              outer tower); tpLand: where a ready TP toward that point would land (nil: no TP ready)
--   traps      { { x, y, key, kind, enemies, allies } } live traps; enemies / allies: enemy heroes seen and our heroes
--              within PROJECTION_TRAP_RADIUS of the trap
--   enemyNear  enemy heroes within PROJECTION_SAFE_RADIUS of her
-- }
-- Returns { act = "cast", why = "defend", trap, point, dist (her distance to the point), trapDist (trap to point) } for
-- the trap nearest its point, or { why } with why: enemy-near, no-trap (no live trap near any point), close (she is
-- within PROJECTION_MIN_DIST of the point already), outnumbered (at every such trap the enemy heroes outnumber ours by
-- two or more: she would land alone into them), tp-closer (a ready TP lands PROJECTION_TP_MARGIN nearer the point).
function Rules.DefendProjection(s)
	if (s.enemyNear or 0) > 0 then
		return { why = "enemy-near" }
	end
	local best
	local why = "no-trap"
	for _, point in ipairs(s.points or {}) do
		local far = dist(s.ta, point)
		for _, trap in ipairs(s.traps or {}) do
			local trapDist = dist(trap, point)
			if trapDist <= Rules.PROJECTION_TRAP_RADIUS then
				if far <= Rules.PROJECTION_MIN_DIST then
					why = "close"
				elseif (trap.enemies or 0) > (trap.allies or 0) + 1 then
					why = why == "close" and why or "outnumbered"
				elseif best == nil or trapDist < best.trapDist then
					best = { trap = trap, point = point, dist = far, trapDist = trapDist }
				end
			end
		end
	end
	if best == nil then
		return { why = why }
	end
	local tpLand = best.point.tpLand
	if tpLand ~= nil and dist(tpLand, best.point) + Rules.PROJECTION_TP_MARGIN < best.trapDist then
		return { why = "tp-closer", trap = best.trap, point = best.point, dist = best.dist, trapDist = best.trapDist }
	end
	best.act, best.why = "cast", "defend"
	return best
end

-- When the spot ANCHOR_BACK behind a T3 is not passable (a barracks, a tree), these other distances behind it are tried.
Rules.ANCHOR_BACKS = { Rules.ANCHOR_BACK, 800, 250 }

-- The anchor spot of a rim (our T3 spot, { x, y }): back (ANCHOR_BACK when nil) from it toward our Ancient
-- ({ x, y }); the rim itself when the Ancient is unknown.
function Rules.AnchorSpot(rim, ancient, back)
	local d = ancient ~= nil and dist(rim, ancient) or 0
	if d < 1 then
		return { x = rim.x, y = rim.y }
	end
	back = math.min(back or Rules.ANCHOR_BACK, d)
	return { x = rim.x + (ancient.x - rim.x) / d * back, y = rim.y + (ancient.y - rim.y) / d * back }
end

-- s: {
--   ta, castRange   Templar Assassin and her trap's cast range
--   rims            { { lane, x, y } } our T3 spots (remembered after a T3 falls); ancient { x, y }
--   traps           { { x, y, kind } } every live trap (and a trap just ordered)
--   live, maxTraps  as for CanPlace (an anchor counts in the budget and keeps the RESERVE spare)
--   passable        optional function(spot) -> bool; creeps for WaveClear (no anchor where a creep sees it fade in)
-- }
-- A rim is covered while an anchor trap stands within PROJECTION_TRAP_RADIUS of it. An uncovered rim tries its spots
-- ANCHOR_BACKS behind the T3 in turn, the first passable one: { act = "place", spot, lane } (the nearest such spot in
-- cast range), else { why, lane } with why: none (every rim covered or out of range), spare (the budget is full),
-- too-close (another trap within SPACING of the spot; it is the landing meanwhile), blocked (no spot passable),
-- creep-near / creep-coming / creep-path (WaveClear).
function Rules.ChooseAnchor(s)
	local best, bestDist, skip
	for _, rim in ipairs(s.rims or {}) do
		local covered = false
		for _, trap in ipairs(s.traps or {}) do
			if trap.kind == "anchor" and dist(trap, rim) <= Rules.PROJECTION_TRAP_RADIUS then
				covered = true
				break
			end
		end
		local spot = nil
		if not covered then
			for _, back in ipairs(Rules.ANCHOR_BACKS) do
				local candidate = Rules.AnchorSpot(rim, s.ancient, back)
				if spot == nil or s.passable == nil or s.passable(candidate) then
					spot = candidate
					if s.passable == nil or s.passable(candidate) then
						break
					end
				end
			end
		end
		local d = spot ~= nil and dist(s.ta, spot) or math.huge
		if d <= (s.castRange or 0) then
			local why
			if Rules.NearestTrap(spot, s.traps) < Rules.SPACING then
				why = "too-close"
			elseif s.passable ~= nil and not s.passable(spot) then
				why = "blocked"
			else
				local clear, waveWhy = Rules.WaveClear(spot, s.creeps)
				if not clear then
					why = waveWhy
				end
			end
			if why == nil then
				if bestDist == nil or d < bestDist then
					best, bestDist = { spot = spot, lane = rim.lane }, d
				end
			else
				skip = skip or { why = why, lane = rim.lane }
			end
		end
	end
	if best == nil then
		return skip or { why = "none" }
	end
	if not Rules.CanPlace(s.live, s.maxTraps) then
		return { why = "spare", lane = best.lane }
	end
	return { act = "place", spot = best.spot, lane = best.lane }
end

return Rules
