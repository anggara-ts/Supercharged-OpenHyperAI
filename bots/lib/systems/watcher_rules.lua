-- Pure rules for Valve's own watcher mode, on trial (#111): plain values in, so tests/test_watcher_rules.lua can check
-- them without the bot API. bots/lib/systems/watcher_native.lua reads the game and calls these.
--
-- Since 7.42 no bot hero starts the game with ability_lamp_use (docs/BOT_API_RUNTIME.md, "No map abilities on
-- heroes"), so our own watcher mode could never light a watcher. The mode is Valve's again (#370): the engine
-- channels the lamp by itself on its visits. The rescue below keeps the game 049 river freeze from coming back
-- (Valve's mode held Lich still at the watcher at 1091,-4300 for ~35s at desire 0.48).
--
-- Game files (7.42, scripts/npc): a watcher is the neutral unit npc_dota_lantern; ability_lamp_use is a unit-target
-- ability with AbilityCastRange 200 and AbilityChannelTime 1.0.
local R = {}

R.CAST_RANGE = 200 -- game files: ability_lamp_use AbilityCastRange
R.CHANNEL_TIME = 1.0 -- game files: ability_lamp_use AbilityChannelTime
R.CHANNEL_SLACK = 0.5 -- a channel is never cut before CHANNEL_TIME + this
R.PROGRESS = 50 -- "got closer" (or, with no known watcher, "moved") by at least this much
R.STALL_SECS = 3.5 -- no progress this long, not channelling: the visit stalled
R.STALL_SECS_TURBO = 2.5
R.NEAR = 300 -- at the watcher
R.NEAR_SECS = 8 -- at the watcher this long: the visit is over
R.VISIT_SECS = 15 -- the whole visit, the walk included
R.GRACE = 2 -- a visit survives a flip to another mode this short (Valve's mode alternates with laning)
R.RESCUE_SECS = 4 -- a rescue runs at least this long ...
R.RESCUE_AWAY = 1000 -- ... and until the bot is this far from the watcher it left
R.RESCUE_MAX = 8 -- never longer than this
R.RESCUE_ARRIVED = 200 -- at the walk's goal (RescueGoal: the lane front, a tower or the ancient)
R.SKIP_SECS = 120 -- a rescued watcher is left alone this long
R.SKIP_RADIUS = 800 -- the same watcher: a visit this close to a skipped one
R.SPOT_RADIUS = 1500 -- a known spot this close is the watcher the visit is about
R.TORMENTOR_FROM = 20 * 60 -- before this (Turbo: TORMENTOR_FROM_TURBO) mode 28 is the engine's watcher trip
R.TORMENTOR_FROM_TURBO = 10 * 60
R.TORMENTOR_RADIUS = 3000 -- after it, mode 28 this close to a Tormentor pit counts as a Tormentor trip
R.DESIRE_MIN = 0.55
R.DESIRE_MAX = 0.85
R.DESIRE_OVER = 0.1

-- The lamp check ([SHy-WATCHER] state lamp=, watcher_native.lua): each bot reads its ability_lamp_use every
-- LAMP_EVERY seconds after the horn and logs the first read and every change between nil and a handle. Games
-- 306-314: every bot read lamp=nil on its first native-enter and ok on every later one; a human hero read nil until
-- its first lamp cast and hidden after it (game 215: nil to t=4013, cast at t=4154, hidden from t=4179). So the engine
-- seems to give the ability at the first use and keep it; these reads show whether a bot keeps it everywhere and
-- after a death. Judgement value: one GetAbilityByName per bot per 10s.
R.LAMP_EVERY = 10

-- track: a bot's { at, value }. True when the lamp is due to be read.
function R.LampDue(track, now)
	return now > 0 and now - (track.at or -math.huge) >= R.LAMP_EVERY
end

-- Records a read (value: "nil" or "ok"). True when it is to be logged (the first read, or a change); second value:
-- the value before ("-" for the first read).
function R.LampChanged(track, now, value)
	local was = track.value
	track.at, track.value = now, value
	return was ~= value, was or "-"
end

-- The same visit rules for Valve's own outpost mode, on trial behind Customize.Outpost_Native_Trial (#111,
-- bots/lib/systems/outpost_native.lua; pass as Step's o.limits). Game files (7.42, scripts/npc/npc_abilities.txt):
-- ability_capture is a channelled unit-target ability, AbilityCastRange 300, base_capture_time 6.0 (it has no
-- AbilityChannelTime key). A capture channel is never cut, and its end does not end the visit (a cut channel may be
-- started again): the rescue only takes a bot that stands still without channelling, or a visit that runs too long.
R.OUTPOST = {
	CAST_RANGE = 300, -- game files: ability_capture AbilityCastRange
	CHANNEL_TIME = 6.0, -- game files: ability_capture base_capture_time
	CHANNEL_SLACK = 0.5,
	NEVER_CUT_CHANNEL = true,
	CHANNEL_DONE = false,
	PROGRESS = 50,
	STALL_SECS = 3.5,
	STALL_SECS_TURBO = 2.5,
	-- At the outpost: our own capture code (before 7.42) cast the capture from within 600 and gave up after 10s there
	-- with no capture started (mode_outpost_generic.lua capture-giveup).
	NEAR = 600,
	NEAR_SECS = 10,
	-- Outposts sit in the jungle, farther from the lanes than the river watchers: a walk from the far side of the map
	-- at 300-350 move speed takes up to ~25s, and progress (closer to GetTarget(), or moving) is checked on its own.
	-- Judgement value.
	VISIT_SECS = 30,
	-- The rescue's desire (RescueDesire's limits): a fixed 0.97, above every desire Valve's outpost mode showed
	-- (test/next 89c48ce, [SHy-OUTPOST] native-enter desire= 0.50 / 0.75 / 0.90 / 0.95; 0.95 once the bot stands at
	-- the outpost). The watcher's cap 0.85 lost to it: `rescue why=skip ... desire=0.85` then `rescue-end why=time
	-- secs=8.0 away=139`, 66 times, Death Prophet, Techies and Dark Willow ~150s each at 3392,-449. A floor too, not
	-- only a cap: the desire is latched at the start, and a rescue latched at 0.60 (Death Prophet t=1770, dist=2401)
	-- was walked back to the outpost (rescue-end why=time away=141) when Valve's desire rose to 0.95.
	DESIRE_MIN = 0.97,
	DESIRE_MAX = 0.97,
	-- The trial's wait (maintainer, 2026-12-13: "go", to make the trial a fair test): a bot standing within WAIT_RADIUS
	-- of the outpost is not rescued before it stood there WAIT_SECS, so Valve's mode has time to give it the hidden
	-- ability_capture and channel it, as its watcher mode does with ability_lamp_use. Game 120: Valve's mode stood the
	-- bots at 139-140 from the outpost, and the rescue cut every visit after 3.5s (no-progress) or at once (skip,
	-- secs=0.0). A human's capture channel ran ~7s ([SHy-HUMAN] objective-end channelSecs=7.0, test/next 77ed2d5).
	-- Safety exits: HP under WAIT_HP ends the wait at once; an enemy hero within WAIT_ENEMY pauses it while the enemy
	-- is near. Judgement values; the radius sits inside the 300 cast range, where Valve's mode stood.
	WAIT_RADIUS = 200,
	WAIT_SECS = 8,
	WAIT_ENEMY = 1200,
	WAIT_HP = 0.5,
}

-- Watcher spots. Watchers are in no unit list in 7.42 ([SHy-WATCHER] lanterns=0, games 051-074), so the spots are
-- fixed. Verified: where a human cast ability_lamp_use in game 074 (#220 human trace). Guessed, not verified: the two
-- mirrors through the map centre, and where Valve's mode held Ringmaster in game 049 (-1564,3953).
R.SPOTS = {
	{ x = 1032, y = -4260, verified = true },
	{ x = 2718, y = -657, verified = true },
	{ x = -1032, y = 4260, verified = false },
	{ x = -2718, y = 657, verified = false },
	{ x = -1564, y = 3953, verified = false },
}
-- Tormentor pits, both (bots/lib/general_utils/map_info.lua tormentorDayLocation / tormentorNightLocation).
R.TORMENTORS = { { x = 7714, y = -6016 }, { x = -7678, y = 6337 } }

local function Dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end
R.Dist = Dist

-- The known spot nearest to x,y: spot, distance. verifiedOnly: only the verified spots.
function R.NearestSpot(x, y, verifiedOnly)
	local best, bestDist = nil, math.huge
	for _, spot in ipairs(R.SPOTS) do
		if spot.verified or not verifiedOnly then
			local d = Dist(x, y, spot.x, spot.y)
			if d < bestDist then
				best, bestDist = spot, d
			end
		end
	end
	return best, bestDist
end

function R.TormentorDist(x, y)
	local best = math.huge
	for _, pit in ipairs(R.TORMENTORS) do
		best = math.min(best, Dist(x, y, pit.x, pit.y))
	end
	return best
end

-- What a mode-28 trip is: "watcher", "tormentor" or "unknown". targetKind: "lantern" / "tormentor" / nil (what
-- GetTarget() holds). spotDist: distance to the nearest known spot (verified or guessed). Before 20:00 (10:00 Turbo)
-- it is always the watcher trip (ability_item_usage_generic.lua only reads it as Tormentor from then on).
function R.TripKind(now, turbo, targetKind, tormentorDist, spotDist)
	if targetKind == "lantern" then
		return "watcher"
	end
	if targetKind == "tormentor" then
		return "tormentor"
	end
	if now < (turbo and R.TORMENTOR_FROM_TURBO or R.TORMENTOR_FROM) then
		return "watcher"
	end
	if tormentorDist <= R.TORMENTOR_RADIUS then
		return "tormentor"
	end
	if spotDist <= R.SPOT_RADIUS then
		return "watcher"
	end
	return "unknown"
end

-- A new visit at time now, the bot at x,y.
function R.NewVisit(now, x, y)
	return { startAt = now, bestAt = now, ax = x, ay = y, minDist = math.huge, flips = 0 }
end

-- The watcher this visit is about changed (another source or spot): progress counts from here.
function R.Retarget(visit, now)
	visit.best, visit.bestAt, visit.nearAt = nil, now, nil
end

-- One step of a visit while the bot is in Valve's watcher mode (or, with o.limits = R.OUTPOST, its outpost mode).
-- o = { now, dist (to the watcher the engine targets, nil when unknown: then progress is plain movement), nearDist,
-- x, y, channeling, turbo, limits (default: this table's watcher values) }. Returns the rescue reason or nil:
--   channel-done  a channel ran in this visit and has ended (not with limits.CHANNEL_DONE == false: there a channel's
--                 end restarts the stall and near clocks instead);
--   too-long      the visit passed VISIT_SECS, or NEAR_SECS at the watcher;
--   no-progress   not closer (or, with no known watcher, not moved) by PROGRESS for STALL_SECS, not channelling.
-- A channel younger than CHANNEL_TIME + CHANNEL_SLACK is never cut (with limits.NEVER_CUT_CHANNEL, no channel is).
-- visit.channelSecs adds up the channel time seen.
function R.Step(visit, o)
	local L = o.limits or R
	-- nearDist (optional): the distance to a watcher that only names "at the watcher" (a verified spot the engine may
	-- not be heading for), not progress.
	local nearDist = o.nearDist or o.dist
	if nearDist ~= nil then
		visit.minDist = math.min(visit.minDist or math.huge, nearDist)
		if nearDist <= L.NEAR and visit.nearAt == nil then
			visit.nearAt = o.now
		end
	end
	if o.dist ~= nil then
		if visit.best == nil or o.dist < visit.best - L.PROGRESS then
			visit.best, visit.bestAt = o.dist, o.now
		end
	elseif visit.ax == nil or Dist(o.x, o.y, visit.ax, visit.ay) > L.PROGRESS then
		visit.ax, visit.ay, visit.bestAt = o.x, o.y, o.now
	end
	if o.channeling then
		visit.chanAt = visit.chanAt or o.now
		visit.channelSeen = true
		if L.NEVER_CUT_CHANNEL or o.now - visit.chanAt < L.CHANNEL_TIME + L.CHANNEL_SLACK then
			return nil
		end
	else
		if visit.chanAt ~= nil then
			visit.channelSecs = (visit.channelSecs or 0) + (o.now - visit.chanAt)
			if L.CHANNEL_DONE == false then
				-- The channel ended (a capture, or a cut one): the engine gets a fresh stall and near window to start
				-- the next one or to leave.
				visit.bestAt = o.now
				visit.nearAt = visit.nearAt ~= nil and o.now or nil
			end
		end
		visit.chanAt = nil
		if visit.channelSeen and L.CHANNEL_DONE ~= false then
			return "channel-done"
		end
	end
	if o.now - visit.startAt >= L.VISIT_SECS then
		return "too-long"
	end
	if visit.nearAt ~= nil and o.now - visit.nearAt >= L.NEAR_SECS then
		return "too-long"
	end
	if not o.channeling and o.now - visit.bestAt >= (o.turbo and L.STALL_SECS_TURBO or L.STALL_SECS) then
		return "no-progress"
	end
	return nil
end

-- The outpost trial's wait (limits.WAIT_SECS, see R.OUTPOST): one step. nearDist: the distance to the visit's outpost
-- (nil: unknown). Keeps visit.waitAt (since when the bot stands within WAIT_RADIUS) and visit.waitDone (the window is
-- over for this visit). Returns secs (the window is open: standing there this long) or nil, and why the window closed
-- on this step or nil: "time" (WAIT_SECS passed; done for the visit) or "left" (out of WAIT_RADIUS; a new window
-- opens when the bot comes back).
function R.WaitWindow(visit, now, nearDist, limits)
	local L = limits or R
	if L.WAIT_SECS == nil or visit.waitDone ~= nil then
		return nil, nil
	end
	if nearDist == nil or nearDist > L.WAIT_RADIUS then
		if visit.waitAt ~= nil then
			visit.waitAt = nil
			return nil, "left"
		end
		return nil, nil
	end
	visit.waitAt = visit.waitAt or now
	local secs = now - visit.waitAt
	if secs >= L.WAIT_SECS then
		visit.waitDone = "time"
		return nil, "time"
	end
	return secs, nil
end

-- The wait's safety exits: "enemy" (enemyCount enemy heroes within WAIT_ENEMY), "low-hp" (hpRatio under WAIT_HP) or
-- nil (the wait may hold the rescue).
function R.WaitSafety(enemyCount, hpRatio, limits)
	local L = limits or R
	if (enemyCount or 0) > 0 then
		return "enemy"
	end
	if hpRatio ~= nil and L.WAIT_HP ~= nil and hpRatio < L.WAIT_HP then
		return "low-hp"
	end
	return nil
end

-- The rescue's desire: above the watcher mode's own (game 049: 0.48), latched when the rescue starts. limits
-- (optional, e.g. R.OUTPOST): its DESIRE_MIN / DESIRE_MAX / DESIRE_OVER replace this table's where set.
function R.RescueDesire(watcherDesire, limits)
	local L = limits or R
	local d = (tonumber(watcherDesire) or 0) + (L.DESIRE_OVER or R.DESIRE_OVER)
	return math.max(L.DESIRE_MIN or R.DESIRE_MIN, math.min(L.DESIRE_MAX or R.DESIRE_MAX, d))
end

-- Why a running rescue ends now, or nil. elapsed: seconds since it started; awayDist: from the watcher it left;
-- goalDist: from the lane-front goal; danger: an enemy hero close or a hit from one.
function R.RescueEndWhy(elapsed, awayDist, goalDist, danger, alive)
	if not alive then
		return "dead"
	end
	if danger then
		return "danger"
	end
	-- Never shorter than RESCUE_SECS otherwise: a goal next to the watcher would end it at once, and the next visit
	-- would start the next rescue on the following frame.
	if elapsed < R.RESCUE_SECS then
		return nil
	end
	if goalDist ~= nil and goalDist <= R.RESCUE_ARRIVED then
		return "arrived"
	end
	if awayDist >= R.RESCUE_AWAY then
		return "away"
	end
	if elapsed >= R.RESCUE_MAX then
		return "time"
	end
	return nil
end

-- The rescue's goal (#111, game 122 t=1887-1893): the lane front, unless enemy heroes were seen near it. Dazzle's
-- watcher rescue (why=channel-done, goal=-2903,5556, Dire's top lane front) walked him from the watcher at
-- -671,7129 into Radiant's five pushing top: rescue-end why=away at t=1891 with 4 enemies within 1200, dead at
-- t=1893, the first death of a 0-for-6 fight. Seven seconds before the rescue, at t=1880, Dire's lane-front gate
-- read 2 visible enemies within 2200 of the top lane front (`[SHy-PUSH] push-gate why=lane-front-enemies ...
-- lane=1 enemies=2 visible=2`), and Techies was seen ~1100 from the goal (`[SHy-WARD] lane-obs ... at=-4028,5520
-- enemy=techies`). SEEN_RADIUS is the lane-front gate's radius (push.lua LANE_FRONT_RADIUS 2200), not the ~1500 of
-- the plan: no line puts the second enemy closer than 2200. SEEN_SECS: judgement value (an enemy seen this recently
-- is still about there).
R.SEEN_SECS = 8
R.SEEN_RADIUS = 2200
R.SEEN_MIN = 2 -- this many seen near the front: no rescue walks there
R.TOWER_BACK = 300 -- a tower goal stands this far behind the tower, toward our ancient

-- enemies: list of { x, y, ago } (ago: seconds since GetHeroLastSeenInfo saw that hero). How many were seen within
-- SEEN_SECS and SEEN_RADIUS of x,y.
function R.CountSeen(enemies, x, y)
	local n = 0
	for _, enemy in ipairs(enemies or {}) do
		if enemy.ago ~= nil and enemy.ago <= R.SEEN_SECS and Dist(enemy.x, enemy.y, x, y) <= R.SEEN_RADIUS then
			n = n + 1
		end
	end
	return n
end

-- The point d from x,y toward tx,ty (the target itself when closer).
function R.Toward(x, y, tx, ty, d)
	local len = Dist(x, y, tx, ty)
	if len <= d or len == 0 then
		return tx, ty
	end
	return x + (tx - x) * d / len, y + (ty - y) * d / len
end

-- Where a rescue walks. o: bx, by (the bot); front ({ x, y } or nil: the lane front); towers (our standing towers of
-- the bot's lane, { x, y }); base ({ x, y } or nil: our ancient); enemies (CountSeen's list). Returns x, y, kind and
-- frontSeen (enemies seen near the front). kind: "front" (fewer than SEEN_MIN seen there), else "tower" (the
-- standing lane tower nearest the bot with fewer than SEEN_MIN seen near it, TOWER_BACK behind it), else "ancient";
-- no front: the ancient, as before. Nil x when there is no goal at all.
function R.RescueGoal(o)
	local front, base, enemies = o.front, o.base, o.enemies
	if front == nil then
		if base ~= nil then
			return base.x, base.y, "ancient", 0
		end
		return nil, nil, nil, 0
	end
	local frontSeen = R.CountSeen(enemies, front.x, front.y)
	if frontSeen < R.SEEN_MIN then
		return front.x, front.y, "front", frontSeen
	end
	local best, bestDist = nil, math.huge
	for _, tower in ipairs(o.towers or {}) do
		if R.CountSeen(enemies, tower.x, tower.y) < R.SEEN_MIN then
			local d = Dist(o.bx, o.by, tower.x, tower.y)
			if d < bestDist then
				best, bestDist = tower, d
			end
		end
	end
	if best ~= nil then
		if base ~= nil then
			local x, y = R.Toward(best.x, best.y, base.x, base.y, R.TOWER_BACK)
			return x, y, "tower", frontSeen
		end
		return best.x, best.y, "tower", frontSeen
	end
	if base ~= nil then
		return base.x, base.y, "ancient", frontSeen
	end
	return front.x, front.y, "front", frontSeen
end

-- skips: list of { x, y, untilAt }. Drops the expired ones; true when x,y is within SKIP_RADIUS of a live one.
function R.Skipped(skips, x, y, now)
	local hit = false
	for i = #skips, 1, -1 do
		local skip = skips[i]
		if now >= skip.untilAt then
			table.remove(skips, i)
		elseif Dist(x, y, skip.x, skip.y) <= R.SKIP_RADIUS then
			hit = true
		end
	end
	return hit
end

function R.AddSkip(skips, x, y, now)
	skips[#skips + 1] = { x = x, y = y, untilAt = now + R.SKIP_SECS }
end

return R
