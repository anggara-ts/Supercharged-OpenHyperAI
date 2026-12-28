-- Shared bot system: pure Blink Dagger escape and travel rules (#414), no bot API calls, so they are tested with the
-- numbers of the game that showed the problem. Used by Usage.BlinkEscape / Usage.BlinkTravel in
-- ability_item_usage_generic.lua (item_blink and its three upgrades).
local BlinkRules = {}

-- Valve datafeed, item_id=1 (Blink Dagger, read 2026-12-13): cooldown 15, blink_range 1200, blink_range_clamp 960
-- (a cast past the range lands 960 away), blink_damage_cooldown 3 ("cannot be used for 3 seconds after taking damage
-- from an enemy hero or Roshan").
BlinkRules.COOLDOWN = 15
BlinkRules.RANGE = 1200
BlinkRules.CLAMP = 960
BlinkRules.DAMAGE_LOCK = 3

-- The escape: the retreat mode wants out at this desire or more (the hard retreat's 0.98, the creep-low 0.98),
-- kept up to MAX_AGE seconds after it was last seen at or above it (the retreat mode republishes its desire every
-- think, so the item think latches the peak: game 7132d75, t=1676 and t=1696, Bex's retreat desire 0.98 lost to
-- the attack mode within a think, and the leave hold ended 0.3-0.6s later).
BlinkRules.ESCAPE_DESIRE = 0.9
BlinkRules.MAX_AGE = 1.0
-- Enemy heroes counted for the escape: within the Blink range.
BlinkRules.ENEMY_RADIUS = 1200
-- An enemy this close counts as closing in whatever way it moves; farther, only when its position 0.5s ahead
-- (GetExtrapolatedLocation) is CLOSING_STEP nearer than now (an estimate, not game data).
BlinkRules.CLOSE_RADIUS = 700
BlinkRules.CLOSING_STEP = 25
-- No Blink this close to the fountain (the old retreat branch's 900).
BlinkRules.FOUNTAIN_MIN = 900

-- Retreat-home (maintainer, 2026-12-13): a hurt bot walking home blinks toward the fountain anywhere on the map once
-- the damage lock is over and no enemy hero is in sight within the Blink range.
BlinkRules.HOME_HP = 0.5
BlinkRules.HOME_MIN_FOUNTAIN = 1500
-- Going home without the retreat mode active: its live desire at least this, and at least the active mode's (no
-- blink home from a bot that defends or pushes with a mid retreat desire).
BlinkRules.HOME_DESIRE = 0.5

-- Travel blink inside our base (maintainer's idea, issue #414): no enemy hero seen within TRAVEL_SEEN_RADIUS for
-- TRAVEL_SEEN_SECS (Fu.GetLastSeenEnemiesNearLoc's 5s window), and the Blink saves at least TRAVEL_MIN_SAVED of walking.
BlinkRules.TRAVEL_SEEN_RADIUS = 1600
BlinkRules.TRAVEL_SEEN_SECS = 5
BlinkRules.TRAVEL_MIN_SAVED = 600
-- The base area: within the ring of our three T3 towers around our Ancient, plus this margin. Measured from the
-- towers standing when the ring is first read; RING_FALLBACK when none stands (an estimate from the map's
-- Radiant Ancient (-5860,-5328) and its T3 spots, about 1700-2100 away; not game data).
BlinkRules.RING_MARGIN = 300
BlinkRules.RING_FALLBACK = 2400
-- Heading home: moving at least this fast, with the velocity within ~37 degrees of the fountain direction.
BlinkRules.HEADING_SPEED = 150
BlinkRules.HEADING_COS = 0.8

-- Escape points: straight home, then 30 and 60 degrees to either side, each at the full range, then the same at
-- SHORT_RANGE.
BlinkRules.ANGLES = { 0, 30, -30, 60, -60 }
BlinkRules.SHORT_RANGE = 800

local function Dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

-- Why the bot wants out now, or nil. s:
--   desire, desireAge   the retreat mode's latched peak desire (>= ESCAPE_DESIRE) and its age in seconds (nil: none)
--   liveDesire          the retreat mode's desire this think (nil: none)
--   activeDesire        the active mode's desire
--   leaveHold           the retreat rule's outnumbered leave hold is on (bot._outnumberedLeaveUntil)
--   retreating          the active mode is retreat (Fu.IsRetreating)
--   enemies             visible enemy heroes within ENEMY_RADIUS
--   closing             one of them is closing in (BlinkRules.Closing)
--   hp                  health ratio
--   fountainDist        distance from our fountain
-- Returns why ("hard-retreat", "retreat-desire", "retreat", "retreat-home") or nil.
function BlinkRules.EscapeWhy(s)
	local fountainDist = s.fountainDist or 0
	if fountainDist <= BlinkRules.FOUNTAIN_MIN then
		return nil
	end
	local fresh = s.desire ~= nil and (s.desireAge or 999) <= BlinkRules.MAX_AGE
	local wantsOut = fresh and s.desire >= BlinkRules.ESCAPE_DESIRE
	local enemies = s.enemies or 0
	if enemies >= 1 and s.closing then
		if s.leaveHold then
			return "hard-retreat"
		elseif wantsOut then
			return "retreat-desire"
		elseif s.retreating then
			return "retreat"
		end
	end
	local goingHome = BlinkRules.GoingHome(s.retreating, s.liveDesire, s.activeDesire)
	if
		enemies == 0
		and goingHome
		and (s.hp or 1) < BlinkRules.HOME_HP
		and fountainDist > BlinkRules.HOME_MIN_FOUNTAIN
	then
		return "retreat-home"
	end
	return nil
end

-- Going home: the retreat mode is active, or its live desire is at least HOME_DESIRE and at least the active mode's.
function BlinkRules.GoingHome(retreating, liveDesire, activeDesire)
	if retreating then
		return true
	end
	return liveDesire ~= nil and liveDesire >= BlinkRules.HOME_DESIRE and liveDesire >= (activeDesire or 1)
end

-- Whether an enemy is closing in: list of { d = distance now, dNext = distance 0.5s ahead }.
function BlinkRules.Closing(list)
	for _, e in ipairs(list or {}) do
		if e.d <= BlinkRules.CLOSE_RADIUS then
			return true
		end
		if e.dNext ~= nil and e.dNext < e.d - BlinkRules.CLOSING_STEP then
			return true
		end
	end
	return false
end

-- Why a wanted Blink can't go out, or nil. s: rooted, leashed, damagedSecs (seconds since the last enemy hero damage,
-- nil: none known), cooldown (seconds left on the item).
-- Returns why ("rooted", "leashed", "damage-lock", "cd") and the seconds it lasts (lock / cooldown left, else 0).
function BlinkRules.SkipWhy(s)
	if s.rooted then
		return "rooted", 0
	end
	if s.leashed then
		return "leashed", 0
	end
	local cooldown = s.cooldown or 0
	if s.damagedSecs ~= nil and s.damagedSecs < BlinkRules.DAMAGE_LOCK then
		return "damage-lock", math.max(BlinkRules.DAMAGE_LOCK - s.damagedSecs, cooldown)
	end
	if cooldown > 0 then
		return "cd", cooldown
	end
	return nil, 0
end

-- The escape point: from (hx, hy) toward (homeX, homeY), the first of ANGLES at range, then at SHORT_RANGE, that is
-- passable (passable(x, y)) and ends farther from every enemy ({ x =, y = }) than the bot is now.
-- Returns x, y, angle, range, or nil.
function BlinkRules.EscapePoint(hx, hy, homeX, homeY, range, enemies, passable)
	local dx, dy = homeX - hx, homeY - hy
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return nil
	end
	dx, dy = dx / len, dy / len
	local ranges = { range }
	if range > BlinkRules.SHORT_RANGE then
		ranges[2] = BlinkRules.SHORT_RANGE
	end
	for _, r in ipairs(ranges) do
		for _, deg in ipairs(BlinkRules.ANGLES) do
			local a = math.rad(deg)
			local c, sn = math.cos(a), math.sin(a)
			local x = hx + (dx * c - dy * sn) * r
			local y = hy + (dx * sn + dy * c) * r
			local away = true
			for _, e in ipairs(enemies or {}) do
				if Dist(x, y, e.x, e.y) <= Dist(hx, hy, e.x, e.y) then
					away = false
					break
				end
			end
			if away and passable(x, y) then
				return x, y, deg, r
			end
		end
	end
	return nil
end

-- Inside our base area: the distance to our Ancient within the T3 ring (the farthest T3 tower's distance to the
-- Ancient, nil: none known) plus RING_MARGIN.
function BlinkRules.InBase(ancientDist, ringDist)
	local ring = ringDist ~= nil and ringDist + BlinkRules.RING_MARGIN or BlinkRules.RING_FALLBACK
	return ancientDist <= ring
end

-- Heading toward (tx, ty): moving at HEADING_SPEED or more, within acos(HEADING_COS) of the direction.
function BlinkRules.Heading(hx, hy, vx, vy, tx, ty)
	local speed = math.sqrt(vx * vx + vy * vy)
	local dist = Dist(hx, hy, tx, ty)
	if speed < BlinkRules.HEADING_SPEED or dist < 1 then
		return false
	end
	return (vx * (tx - hx) + vy * (ty - hy)) / (speed * dist) >= BlinkRules.HEADING_COS
end

-- The travel blink inside our base: s.inBase, s.seenNear (enemy heroes seen within TRAVEL_SEEN_RADIUS in the last
-- TRAVEL_SEEN_SECS), s.headingHome, s.saved (walking the Blink saves). Returns true or false, and why not.
function BlinkRules.Travel(s)
	if not s.inBase then
		return false, "outside-base"
	end
	if not s.headingHome then
		return false, "not-home"
	end
	if (s.seenNear or 0) > 0 then
		return false, "enemy-seen"
	end
	if (s.saved or 0) < BlinkRules.TRAVEL_MIN_SAVED then
		return false, "short"
	end
	return true, nil
end

-- How far toward the fountain to blink: the range, but not past STOP_SHORT of it (no Blink onto the fountain).
BlinkRules.STOP_SHORT = 300
function BlinkRules.TravelDistance(fountainDist, range)
	return math.max(0, math.min(range, fountainDist - BlinkRules.STOP_SHORT))
end

return BlinkRules
