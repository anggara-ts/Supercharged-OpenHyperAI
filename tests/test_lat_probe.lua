-- bots/lib/systems/lat_probe.lua (PROBE, remove after the measurement): pairs a bot's wind-up start with the change of
-- GetLastAttackTime, and sums the samples into the [SHy-KITE] lat-probe line.
local T = ...

local function probe()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lat_probe")
end

local FRAME = 1 / 30
local ATTACK = 1503
local IDLE = 1500

-- Feeds frames from t0: the swing starts at start, the last-attack value becomes lat when seen at changeSeen.
local function swing(P, st, t0, start, changeSeen, lat, windup)
	local samples = {}
	local t = t0
	local last = -10
	while t <= changeSeen + 0.2 do
		local activity = t >= start and ATTACK or IDLE
		if t >= changeSeen then
			last = lat
		end
		local gap, latGap, w = P.Observe(st, t, activity, 0, last, windup)
		if gap ~= nil then
			samples[#samples + 1] = { gap, latGap, w }
		end
		t = t + FRAME
	end
	return samples
end

T.test("lat probe: a change at the release reads one wind-up", function()
	local P = probe()
	local st = {}
	-- Seed the last-attack value so the first change counts.
	P.Observe(st, 0, IDLE, 0, -10, 0.3)
	local s = swing(P, st, FRAME, 1.0, 1.3, 1.3, 0.3)
	T.eq(#s, 1, "one sample")
	T.near(s[1][1], 0.3, 0.04, "gap = wind-up")
	T.near(s[1][2], 0.3, 0.04, "lat value - start")
	T.eq(s[1][3], 0.3, "expected wind-up")
end)

T.test("lat probe: a change at the start reads about 0, also when seen a frame early", function()
	local P = probe()
	local st = {}
	P.Observe(st, 0, IDLE, 0, -10, 0.3)
	local s = swing(P, st, FRAME, 1.0, 1.0, 1.0, 0.3)
	T.eq(#s, 1, "same frame")
	T.near(s[1][1], 0, 0.04, "gap 0")
	st = {}
	P.Observe(st, 0, IDLE, 0, -10, 0.3)
	s = swing(P, st, FRAME, 1.0, 1.0 - FRAME, 1.0 - FRAME, 0.3)
	T.eq(#s, 1, "value moved a frame before the activity")
	T.ok(s[1][1] <= 0 and s[1][1] > -0.1, "gap just under 0: " .. tostring(s[1][1]))
end)

T.test("lat probe: a cancelled swing and a skipped frame give no sample", function()
	local P = probe()
	local st = {}
	P.Observe(st, 0, IDLE, 0, -10, 0.3)
	-- Swing at 1.0, no change for a second (cancelled), then a change at 2.5 without a new swing.
	local t = FRAME
	local samples = 0
	while t < 2.6 do
		local activity = (t >= 1.0 and t < 1.2) and ATTACK or IDLE
		local last = t >= 2.5 and 2.5 or -10
		if P.Observe(st, t, activity, 0, last, 0.3) ~= nil then
			samples = samples + 1
		end
		t = t + FRAME
	end
	T.eq(samples, 0, "cancelled swing")
	-- The frame before the start is 0.5s old: the start is not timed.
	st = {}
	P.Observe(st, 0, IDLE, 0, -10, 0.3)
	P.Observe(st, 0.5, ATTACK, 0, -10, 0.3)
	T.eq(P.Observe(st, 0.8, ATTACK, 0.5, 0.8, 0.3), nil, "no sample after a skipped frame")
end)

T.test("lat probe: back-to-back swings count when the cycle restarts", function()
	local P = probe()
	local st = {}
	P.Observe(st, 0, ATTACK, 0.9, -10, 0.3)
	P.Observe(st, FRAME, ATTACK, 0.95, -10, 0.3)
	-- The cycle falls back: a new swing in the same activity.
	P.Observe(st, 2 * FRAME, ATTACK, 0.05, -10, 0.3)
	local gap = P.Observe(st, 2 * FRAME + 0.3, ATTACK, 0.4, 5, 0.3)
	-- Frames skipped after the start are fine: the change is still paired with it.
	T.near(gap, 0.3, 1e-9, "gap from the cycle restart")
end)

T.test("lat probe: summary at 20 and 60 samples", function()
	local P = probe()
	local acc = {}
	local summary
	for i = 1, 19 do
		T.eq(P.Add(acc, 0.3, 0.3, 0.3), nil, "no line at " .. i)
	end
	summary = P.Add(acc, 0.3, 0.3, 0.3)
	T.eq(summary.n, 20, "line at 20")
	T.near(summary.ratio, 1, 1e-9, "release: ratio 1")
	for _ = 21, 59 do
		T.eq(P.Add(acc, 0, 0, 0.3), nil, "no line between")
	end
	summary = P.Add(acc, 0, 0, 0.3)
	T.eq(summary.n, 60, "line at 60")
	T.near(summary.gapAvg, 0.1, 1e-9, "20 x 0.3 over 60")
	T.near(summary.ratio, 1 / 3, 1e-9, "ratio")
	T.eq(summary.gapMin, 0, "min")
	T.eq(summary.gapMax, 0.3, "max")
end)
