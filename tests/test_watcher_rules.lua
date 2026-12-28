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

-- Game 122, t=1887: Dazzle (Dire) left the watcher at -671,7129 from -597,6234 toward Dire's top lane front
-- -2903,5556 while Radiant's five pushed top; at t=1880 Dire's lane-front gate read 2 visible enemies within 2200 of
-- that front, Techies at -4028,5520. Dire's top T2 at -129,6016 (lane_tower_rules.lua, game 106) still stood; the
-- top T3 and the ancient positions below are illustrative.
local G122 = {
	bot = { x = -597, y = 6234 },
	front = { x = -2903, y = 5556 },
	t2 = { x = -129, y = 6016 },
	t3 = { x = 3500, y = 5800 },
	ancient = { x = 5500, y = 5000 },
}

T.test("watcher rules: the game 122 rescue walks to our top T2, not into the five at the lane front", function()
	local R = load()
	local enemies = {
		{ x = -4028, y = 5520, ago = 2 }, -- Techies, seen near the ward spot
		{ x = -3600, y = 4700, ago = 7 }, -- the second enemy of the t=1880 gate (within 2200 of the front)
		{ x = -5500, y = 2000, ago = 30 }, -- seen long ago: not counted
	}
	T.eq(R.CountSeen(enemies, G122.front.x, G122.front.y), 2, "two seen recently near the front")
	local x, y, kind, frontSeen = R.RescueGoal({
		bx = G122.bot.x,
		by = G122.bot.y,
		front = G122.front,
		towers = { G122.t2, G122.t3 },
		base = G122.ancient,
		enemies = enemies,
	})
	T.eq(kind, "tower", "goal kind")
	T.eq(frontSeen, 2, "frontSeen")
	T.near(R.Dist(x, y, G122.t2.x, G122.t2.y), R.TOWER_BACK, 1, "behind the T2, the nearest tower")
	T.ok(
		R.Dist(x, y, G122.ancient.x, G122.ancient.y) < R.Dist(G122.t2.x, G122.t2.y, G122.ancient.x, G122.ancient.y),
		"on our side of it"
	)
end)

T.test("watcher rules: rescue goal stays the lane front with fewer than two enemies seen there", function()
	local R = load()
	local opts = {
		bx = G122.bot.x,
		by = G122.bot.y,
		front = G122.front,
		towers = { G122.t2, G122.t3 },
		base = G122.ancient,
		enemies = { { x = -4028, y = 5520, ago = 2 }, { x = -3600, y = 4700, ago = 9 } },
	}
	local x, y, kind, frontSeen = R.RescueGoal(opts)
	T.eq(kind, "front", "one seen within SEEN_SECS: the front")
	T.eq(frontSeen, 1, "frontSeen")
	T.eq(x, G122.front.x, "x")
	T.eq(y, G122.front.y, "y")
	opts.enemies = {}
	T.eq(select(3, R.RescueGoal(opts)), "front", "none seen: the front")
end)

T.test("watcher rules: rescue goal skips a tower with enemies near it, then the ancient", function()
	local R = load()
	local opts = {
		bx = G122.bot.x,
		by = G122.bot.y,
		front = G122.front,
		towers = { G122.t2, G122.t3 },
		base = G122.ancient,
		enemies = {
			{ x = -2000, y = 5600, ago = 1 },
			{ x = -1000, y = 5800, ago = 1 },
		},
	}
	-- Both within 2200 of the front and of the T2: the T3.
	local x, y, kind = R.RescueGoal(opts)
	T.eq(kind, "tower", "kind")
	T.near(R.Dist(x, y, G122.t3.x, G122.t3.y), R.TOWER_BACK, 1, "behind the T3")
	-- No tower left (or none safe): the ancient.
	opts.towers = {}
	x, y, kind = R.RescueGoal(opts)
	T.eq(kind, "ancient", "no towers")
	T.eq(x, G122.ancient.x, "ancient x")
	T.eq(y, G122.ancient.y, "ancient y")
	-- No lane front: the ancient, as before the change.
	opts.front = nil
	opts.towers = { G122.t2 }
	T.eq(select(3, R.RescueGoal(opts)), "ancient", "no front")
	opts.base = nil
	T.eq(R.RescueGoal(opts), nil, "no goal at all")
end)

T.test("watcher rules: the lamp check logs the first read and every change", function()
	local R = load()
	local track = {}
	T.eq(R.LampDue(track, -5), false, "not before the horn")
	T.eq(R.LampDue(track, 0.1), true, "the first read after the horn")
	local changed, was = R.LampChanged(track, 0.1, "nil")
	T.eq(changed, true, "the first read is logged (the patch check)")
	T.eq(was, "-", "nothing before it")
	T.eq(R.LampDue(track, 0.1 + R.LAMP_EVERY / 2), false, "not again within LAMP_EVERY")
	T.eq(R.LampDue(track, 0.1 + R.LAMP_EVERY), true, "due after LAMP_EVERY")
	T.eq((R.LampChanged(track, 10.1, "nil")), false, "the same value: no line")
	-- Games 306-314: the lamp shows up at the bot's first watcher visit.
	changed, was = R.LampChanged(track, 20.1, "ok")
	T.eq(changed, true, "nil to a handle is logged")
	T.eq(was, "nil", "was=nil")
	T.eq((R.LampChanged(track, 30.1, "ok")), false, "kept: no line")
	changed, was = R.LampChanged(track, 40.1, "nil")
	T.eq(changed, true, "a lost lamp (e.g. after a death) is logged")
	T.eq(was, "ok", "was=ok")
end)
