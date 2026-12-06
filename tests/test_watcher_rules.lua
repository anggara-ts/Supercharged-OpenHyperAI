-- bots/lib/systems/watcher_rules.lua (#111): the stalled-visit rescue for Valve's own watcher mode, on trial.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/watcher_rules")
end

local function step(R, visit, now, dist, over)
	local o = { now = now, dist = dist, x = 0, y = 0, channeling = false, turbo = false }
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return R.Step(visit, o)
end

T.test("watcher rules: a walk that gets closer is never cut for progress", function()
	local R = load()
	local visit = R.NewVisit(0, 0, 0)
	for i = 0, 10 do
		T.eq(step(R, visit, i, 3000 - i * 280), nil, "closing in at 280/s, t=" .. i)
	end
end)

T.test("watcher rules: the game 049 freeze (standing at the watcher) is rescued", function()
	local R = load()
	-- Game 049: Lich stood ~70 from the watcher at 1032,-4260, moved=0, in watcher mode 0.48 for ~35s.
	local visit = R.NewVisit(5, 0, 0)
	T.eq(step(R, visit, 5, 70), nil, "arrives")
	T.eq(step(R, visit, 8, 70), nil, "3s without a channel: not yet")
	T.eq(step(R, visit, 5 + R.STALL_SECS, 70), "no-progress", "3.5s standing, not channelling")
	local turbo = R.NewVisit(5, 0, 0)
	step(R, turbo, 5, 70, { turbo = true })
	T.eq(step(R, turbo, 5 + R.STALL_SECS_TURBO, 70, { turbo = true }), "no-progress", "2.5s in Turbo")
end)

T.test("watcher rules: a channel under its time is never cut, its end hands over", function()
	local R = load()
	local visit = R.NewVisit(0, 0, 0)
	T.eq(step(R, visit, 0, 150), nil, "at the watcher")
	T.eq(step(R, visit, 3, 150, { channeling = true }), nil, "channel starts at 3s")
	T.eq(step(R, visit, 3.9, 150, { channeling = true }), nil, "0.9s into the 1s channel")
	T.eq(step(R, visit, 4.2, 150, { channeling = true }), nil, "past 1s, still inside the slack")
	T.eq(step(R, visit, 4.4, 150), "channel-done", "the channel ended")
	-- A stall in the channel's first second does not cut it either.
	local late = R.NewVisit(0, 0, 0)
	step(R, late, 0, 150)
	T.eq(step(R, late, 3.4, 150, { channeling = true }), nil, "stall clock at 3.4s, channelling")
	T.eq(step(R, late, 4.0, 150, { channeling = true }), nil, "3.5s+ but the channel is 0.6s old")
end)

T.test("watcher rules: the visit is bounded", function()
	local R = load()
	local visit = R.NewVisit(0, 0, 0)
	-- Keeps getting closer, never channels: the whole-visit cap ends it.
	local why
	for i = 0, R.VISIT_SECS do
		why = step(R, visit, i, 6000 - i * 300)
		if why ~= nil then
			T.eq(i, R.VISIT_SECS, "ends at VISIT_SECS")
			break
		end
	end
	T.eq(why, "too-long", "why=too-long")
	-- At the watcher, shuffling closer in 60-unit steps: NEAR_SECS ends it.
	local near = R.NewVisit(0, 0, 0)
	local whyNear
	for i = 0, 20 do
		whyNear = step(R, near, i, 290 - i * 60 + 1000 * (i % 2))
		if whyNear ~= nil then
			break
		end
	end
	T.ok(whyNear ~= nil, "a visit at the watcher ends")
	T.ok(whyNear == "too-long" or whyNear == "no-progress", "too-long or no-progress, got " .. tostring(whyNear))
end)

T.test("watcher rules: with no known watcher, progress is movement", function()
	local R = load()
	local visit = R.NewVisit(0, 0, 0)
	T.eq(step(R, visit, 1, nil, { x = 300, y = 0 }), nil, "walking")
	T.eq(step(R, visit, 4, nil, { x = 1200, y = 0 }), nil, "still walking")
	T.eq(step(R, visit, 7, nil, { x = 1210, y = 0 }), nil, "stopped 3s ago")
	T.eq(step(R, visit, 7.6, nil, { x = 1220, y = 0 }), "no-progress", "stopped 3.6s")
end)

T.test("watcher rules: a verified spot only names 'at the watcher', progress is movement", function()
	local R = load()
	-- Walking past a verified spot toward another watcher: farther from the spot, but moving, so no rescue.
	local past = R.NewVisit(0, 0, 0)
	for i = 0, 6 do
		T.eq(step(R, past, i, nil, { nearDist = 400 + i * 300, x = i * 300, y = 0 }), nil, "walking on, t=" .. i)
	end
	-- Standing at the spot (game 049): no movement for 3.5s.
	local still = R.NewVisit(0, 0, 0)
	T.eq(step(R, still, 0, nil, { nearDist = 70 }), nil, "at the spot")
	T.eq(still.nearAt, 0, "at the watcher from t=0")
	T.eq(step(R, still, 3.6, nil, { nearDist = 70 }), "no-progress", "stood 3.6s")
	-- Shuffling at the spot: the 8s cap at the watcher.
	local shuffle = R.NewVisit(0, 0, 0)
	local why
	for i = 0, 10 do
		why = step(R, shuffle, i, nil, { nearDist = 100, x = (i % 2) * 200, y = 0 })
		if why ~= nil then
			T.eq(i, R.NEAR_SECS, "ends at NEAR_SECS")
			break
		end
	end
	T.eq(why, "too-long", "why=too-long")
end)

T.test("watcher rules: trip kind (watcher before 20:00, Tormentor after it near a pit)", function()
	local R = load()
	T.eq(R.TripKind(300, false, nil, 2000, 99999), "watcher", "before 20:00 mode 28 is the watcher trip")
	T.eq(R.TripKind(300, true, nil, 2000, 99999), "watcher", "before 10:00 in Turbo")
	T.eq(R.TripKind(1500, false, nil, 2000, 400), "tormentor", "after 20:00 close to a pit")
	T.eq(R.TripKind(700, true, nil, 2000, 400), "tormentor", "after 10:00 in Turbo close to a pit")
	T.eq(R.TripKind(1500, false, nil, 6000, 400), "watcher", "after 20:00 at a watcher spot, far from the pits")
	T.eq(R.TripKind(1500, false, nil, 6000, 4000), "unknown", "after 20:00 far from both")
	T.eq(R.TripKind(1500, false, "lantern", 2000, 4000), "watcher", "GetTarget() names the watcher")
	T.eq(R.TripKind(300, false, "tormentor", 9000, 100), "tormentor", "GetTarget() names the Tormentor")
	T.eq(R.TormentorDist(7714, -6016), 0, "the day pit")
	local spot, d = R.NearestSpot(1091, -4300, true)
	T.eq(spot.x, 1032, "Lich's game 049 spot is the verified 1032,-4260 watcher")
	T.ok(d < 100, "within 100")
end)

T.test("watcher rules: rescue desire and end", function()
	local R = load()
	T.near(R.RescueDesire(0.48), 0.58, 1e-9, "game 049's 0.48 plus 0.1")
	T.eq(R.RescueDesire(0.1), R.DESIRE_MIN, "floor")
	T.eq(R.RescueDesire(2), R.DESIRE_MAX, "cap: never an override desire")
	T.near(R.RescueDesire(0.48, nil), 0.58, 1e-9, "no limits: the watcher's rule")
	-- test/next 89c48ce: Valve's outpost mode held bots at 0.95, above the watcher's cap 0.85; a rescue latched at
	-- 0.60 lost once that desire rose.
	T.ok(R.RescueDesire(0.95, R.OUTPOST) > 0.95, "outpost: above Valve's outpost mode at the outpost")
	T.ok(R.RescueDesire(0.5, R.OUTPOST) > 0.95, "outpost: latched low, still above its later 0.95")
	T.eq(R.RescueDesire(2, R.OUTPOST), R.OUTPOST.DESIRE_MAX, "outpost: capped")
	T.ok(R.OUTPOST.DESIRE_MAX < 1, "outpost: never an override desire")
	T.eq(R.RescueEndWhy(1, 0, 900, false, true), nil, "running")
	T.eq(R.RescueEndWhy(1, 0, 100, false, true), nil, "at the goal but under RESCUE_SECS")
	T.eq(R.RescueEndWhy(4.1, 300, 100, false, true), "arrived", "at the goal")
	T.eq(R.RescueEndWhy(4.1, 1100, 900, false, true), "away", "4s and 1000 away")
	T.eq(R.RescueEndWhy(4.1, 500, 900, false, true), nil, "4s but still near the watcher")
	T.eq(R.RescueEndWhy(R.RESCUE_MAX, 500, 900, false, true), "time", "bounded")
	T.eq(R.RescueEndWhy(1, 0, 900, true, true), "danger", "an enemy hero")
	T.eq(R.RescueEndWhy(1, 0, 900, false, false), "dead", "dead")
end)

T.test("watcher rules: a rescued watcher is skipped for 120s", function()
	local R = load()
	local skips = {}
	R.AddSkip(skips, 1032, -4260, 100)
	T.eq(R.Skipped(skips, 1032, -4260, 150), true, "same watcher 50s later")
	T.eq(R.Skipped(skips, 1500, -4000, 150), true, "within SKIP_RADIUS")
	T.eq(R.Skipped(skips, 2718, -657, 150), false, "another watcher")
	T.eq(R.Skipped(skips, 1032, -4260, 100 + R.SKIP_SECS), false, "after 120s")
	T.eq(#skips, 0, "expired skips are dropped")
end)

-- The outpost limits (R.OUTPOST, Valve's outpost mode on trial, #111): the 6s capture is never cut.
local function ostep(R, visit, now, dist, over)
	local o = { now = now, dist = dist, x = 0, y = 0, channeling = false, turbo = false, limits = R.OUTPOST }
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return R.Step(visit, o)
end

T.test("watcher rules (outpost): a 6s capture channel is never cut", function()
	local R = load()
	T.eq(R.OUTPOST.CHANNEL_TIME, 6.0, "game files: ability_capture base_capture_time")
	local visit = R.NewVisit(0, 0, 0)
	T.eq(ostep(R, visit, 0, 2000), nil, "walking in")
	T.eq(ostep(R, visit, 5, 250), nil, "at the outpost")
	-- Channel from 6s to 12.5s, standing still: past STALL_SECS, NEAR_SECS and the watcher's 1.5s channel guard.
	for t = 6, 12.5, 0.5 do
		T.eq(ostep(R, visit, t, 250, { channeling = true }), nil, "channelling at " .. t)
	end
	-- Even a channel that runs past the whole-visit cap is not cut.
	T.eq(ostep(R, visit, R.OUTPOST.VISIT_SECS + 1, 250, { channeling = true }), nil, "channelling past VISIT_SECS")
end)

T.test("watcher rules (outpost): a channel's end restarts the clocks, no channel-done", function()
	local R = load()
	local visit = R.NewVisit(0, 0, 0)
	ostep(R, visit, 0, 250)
	T.eq(ostep(R, visit, 1, 250, { channeling = true }), nil, "channel starts")
	T.eq(ostep(R, visit, 3, 250), nil, "cut after 2s: no channel-done")
	T.near(visit.channelSecs, 2, 1e-9, "channel time added up")
	T.eq(ostep(R, visit, 6, 250), nil, "3s after the cut: the stall clock restarted at 3s")
	T.eq(ostep(R, visit, 3 + R.OUTPOST.STALL_SECS, 250), "no-progress", "standing still without a channel")
end)

T.test("watcher rules (outpost): stalls and long visits are rescued, a long walk that closes in is not", function()
	local R = load()
	-- Closing in at 300/s from 7000 away: 23s of walking, no rescue.
	local walk = R.NewVisit(0, 0, 0)
	for i = 0, 22 do
		T.eq(ostep(R, walk, i, 7000 - i * 300), nil, "closing in, t=" .. i)
	end
	-- Standing still on the way, not channelling.
	local still = R.NewVisit(0, 0, 0)
	T.eq(ostep(R, still, 0, 3000), nil, "start")
	T.eq(ostep(R, still, R.OUTPOST.STALL_SECS, 3000), "no-progress", "no progress for STALL_SECS")
	-- Shuffling at the outpost with no channel: NEAR_SECS ends it.
	local shuffle = R.NewVisit(0, 0, 0)
	local why
	for i = 0, 20 do
		why = ostep(R, shuffle, i, nil, { nearDist = 300, x = (i % 2) * 200, y = 0 })
		if why ~= nil then
			T.eq(i, R.OUTPOST.NEAR_SECS, "ends at NEAR_SECS")
			break
		end
	end
	T.eq(why, "too-long", "why=too-long")
	-- The watcher defaults are untouched by the outpost limits.
	local watcher = R.NewVisit(0, 0, 0)
	step(R, watcher, 0, 150)
	step(R, watcher, 1, 150, { channeling = true })
	T.eq(step(R, watcher, 2, 150), "channel-done", "a watcher channel's end still hands over")
end)
