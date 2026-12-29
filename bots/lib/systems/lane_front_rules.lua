-- Pure rules for a pinned lane front (#448, Q48). No API calls: lane_front.lua is the API side
-- (tests/test_lane_front_rules.lua).
-- Game 321 (headless, Radiant bottom lane, 5:49-8:42): the engine's lane front, GetLaneFrontLocation(our team, bot, 0),
-- stayed on one point, about 6330,2370 on the lane path past the Dire bottom T1 (every `wait-still at= front=` line of
-- Io and Sniper from t=367 to t=562 solves to y = 2369-2371), while the fresh waves met on our side. What held it there
-- is unverified; just before it one of our lane creeps had walked off the lane past their T1 (Sniper `follow-front
-- front=8311,-1741` at t=244, `front=7249,2312` at t=265). While it was pinned, Io logged 19 `prep-drop why=behind`
-- lines (behind=2400-7900) and Sniper 20 (behind=2600-5100): every creep that did not die within 3 s was dropped as "far
-- behind our front", and Sniper's wait spot came from the pinned point too (`tower-clamp ... from=6331,1820`).
-- Now (maintainer, 2026-12-29, Q48): when the engine's front is more than PIN_DIST from every one of our lane creeps
-- near the bot, the front rules use the front-most of those creeps (farthest from our fountain) instead.
local Rules = {}

-- The engine's front is pinned when it is farther than this from every one of our lane creeps near the bot (the
-- maintainer's 3000, Q48). A lane creep walks about 325 a second, so a real front is never this far from every creep
-- of a wave that is near the bot.
Rules.PIN_DIST = 3000
-- Our creeps near the bot are the laning mode's list (GetNearbyLaneCreeps(1200, false)): with the bot within this of
-- the engine's front every creep of that list is within PIN_DIST of it, so the creeps need no look (the normal case).
Rules.SCAN_RADIUS = 1200
-- The front-most creep must lie within this of the lane path (lane_tower_clamp.lua's nearest-lane distance): a bot with
-- another lane's creeps (a TP away) is not on a pinned front of its own lane.
Rules.ON_LANE = 1200

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- True when the bot is close enough to the engine's front that no creep near it can be PIN_DIST away.
function Rules.Near(botToFront)
	return (botToFront or 0) + Rules.SCAN_RADIUS <= Rules.PIN_DIST
end

-- front: the engine's front { x, y }; creeps: { { x, y } } our lane creeps near the bot (alive); fountain: our fountain
-- { x, y }. Returns the index of the front-most creep (farthest from our fountain) when the front is pinned (more than
-- PIN_DIST from every creep), else nil; and the smallest creep-to-front distance (nil with no creep). No creep: not
-- pinned (nothing to tell it by).
function Rules.Pinned(front, creeps, fountain)
	local gap, best, bestDist = nil, nil, -1
	for index, creep in ipairs(creeps or {}) do
		local d = dist(creep, front)
		if gap == nil or d < gap then
			gap = d
		end
		local out = dist(creep, fountain)
		if out > bestDist then
			best, bestDist = index, out
		end
	end
	if gap == nil or gap <= Rules.PIN_DIST then
		return nil, gap
	end
	return best, gap
end

-- The waves met by the bot (maintainer, 2026-12-29, on #448): a pin also needs at least this many enemy lane creeps
-- near the bot. A laner walking out from base with a fresh wave, while the real front fights more than PIN_DIST up the
-- lane, has our creeps near it, all far from the engine's front and on the lane path, but no enemy creep: that is a
-- real front, not a pin. In game 321 the waves met on our side, so the pin there had enemy creeps near the bot.
Rules.MIN_ENEMY = 1

-- enemyCount: their live lane creeps near the bot.
function Rules.WavesMet(enemyCount)
	return (enemyCount or 0) >= Rules.MIN_ENEMY
end

-- laneDist: the front-most creep's distance from the lane path (GetAmountAlongLane(...).distance; nil: no answer).
function Rules.OnLane(laneDist)
	return laneDist ~= nil and laneDist <= Rules.ON_LANE
end

-- The wait spot reads the nearer of the two fronts to our fountain (the enemy front when it has pushed past ours). With
-- a pinned front of ours that is the creep front or the enemy front, by distance to our fountain (the engine's amounts
-- of the two teams are not compared: which end each counts from is not settled, lane_pull.lua Front).
function Rules.UseEnemyFront(creepFrontToFountain, enemyFrontToFountain)
	return enemyFrontToFountain ~= nil and creepFrontToFountain ~= nil and enemyFrontToFountain < creepFrontToFountain
end

-- The pinned-state log: "start" on a new pin, "hold" every HOLD_LOG s while it holds, "end" once when it ends.
Rules.HOLD_LOG = 15
-- A pin not seen for this long is over (the bot left laning, or the front came back while no front rule ran). The front
-- is read only on thinks with no last-hit or deny order, so a run of last hits must not restart it.
Rules.STALE = 6

-- state: { since, seenAt, logAt } or nil; pinned: this think's answer; now: game seconds. Returns the log act or nil,
-- and the new state.
function Rules.Track(state, pinned, now)
	if state ~= nil and now - state.seenAt > Rules.STALE then
		state = nil
	end
	if pinned then
		if state == nil then
			return "start", { since = now, seenAt = now, logAt = now }
		end
		state.seenAt = now
		if now - state.logAt >= Rules.HOLD_LOG then
			state.logAt = now
			return "hold", state
		end
		return nil, state
	end
	if state ~= nil then
		return "end", nil
	end
	return nil, nil
end

return Rules
