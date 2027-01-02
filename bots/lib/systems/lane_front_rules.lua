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
-- A pin that has started holds until the gap is under this (hysteresis; maintainer, 2027-01-02, goodnight question 2 on
-- #663: "apply the default answers"); a new pin still needs more than PIN_DIST. Games 325-395: 18 pin ends were on the
-- gap, 13 of them at 2400-3000 (game 383 t=803: Ursa's pin ended on gap=2968, and t=809 printed `prep-drop why=behind
-- behind=3015 pinned=0`), and 11 of the 18 had such a drop within 10 s after.
Rules.HOLD_DIST = 2400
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

-- True when the bot is close enough to the engine's front that no creep near it can be limit away (limit: GapLimit,
-- nil: PIN_DIST). A started pin (HOLD_DIST) takes the shortcut only within 1200, so its gap is read out to 2400.
function Rules.Near(botToFront, limit)
	return (botToFront or 0) + Rules.SCAN_RADIUS <= (limit or Rules.PIN_DIST)
end

-- front: the engine's front { x, y }; creeps: { { x, y } } our lane creeps near the bot (alive); fountain: our fountain
-- { x, y }; limit: GapLimit (nil: PIN_DIST). Returns the index of the front-most creep (farthest from our fountain)
-- when the front is pinned (more than limit from every creep), else nil; and the smallest creep-to-front distance (nil
-- with no creep). No creep: not pinned (nothing to tell it by).
function Rules.Pinned(front, creeps, fountain, limit)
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
	if gap == nil or gap <= (limit or Rules.PIN_DIST) then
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

-- A started pin keeps holding with no enemy creep near for this long since the last think that counted one (decision
-- D7, goodnight 2027-01-02, on #663). When the last enemy creep by the bot dies, the next one is often a second or two
-- away: games 325-395 had 21 pins that ended and started again within 3 s, 17 of them on an `enemy=0` end (game 383
-- t=798, Ursa: end after 0.3 s, start again), and for that moment the front rules read the engine's far point again.
-- The log's t= is whole seconds, so 3 s covers the 1.5-2.5 s bucket too. A start still needs an enemy creep. Under
-- STALE.
Rules.EnemyGrace = 3

-- Whether this think holds a pin. why: nil when the front-most creep is a pin candidate (the bot is far from the
-- engine's front, our creeps near, the gap over GapLimit and the creep on the lane path), else what failed: "near",
-- "creeps", "gap" or "lane". state: the pin's state (Track) or nil; enemyCount: their live lane creeps near the bot
-- (counted for a candidate only). Returns pinned, the reason it is not ("enemy" or the why given), and grace: seconds
-- since the last think that counted an enemy creep (nil with no pin state).
function Rules.Holds(state, why, enemyCount, now)
	local grace = state ~= nil and state.enemyAt ~= nil and now - state.enemyAt or nil
	if why ~= nil then
		return false, why, grace
	end
	if Rules.WavesMet(enemyCount) then
		return true, nil, 0
	end
	if grace ~= nil and grace <= Rules.EnemyGrace then
		return true, nil, grace
	end
	return false, "enemy", grace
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

-- Whether state (Track's) is a pin still running at now: seen within STALE s. An older one is over, and Track starts a
-- new pin from it.
function Rules.Started(state, now)
	return state ~= nil and now - state.seenAt <= Rules.STALE
end

-- The gap a pin needs on this think: HOLD_DIST for a started pin, PIN_DIST for a new one (a stale state is no pin).
function Rules.GapLimit(state, now)
	return Rules.Started(state, now) and Rules.HOLD_DIST or Rules.PIN_DIST
end

-- state: { since, seenAt, logAt, enemyAt } or nil; pinned: this think's answer; now: game seconds; enemySeen: this
-- think counted an enemy lane creep (a start always has one: Holds). enemyAt: the last think that did (EnemyGrace).
-- Returns the log act or nil, and the new state.
function Rules.Track(state, pinned, now, enemySeen)
	if not Rules.Started(state, now) then
		state = nil
	end
	if pinned then
		if state == nil then
			return "start", { since = now, seenAt = now, logAt = now, enemyAt = now }
		end
		state.seenAt = now
		if enemySeen then
			state.enemyAt = now
		end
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
