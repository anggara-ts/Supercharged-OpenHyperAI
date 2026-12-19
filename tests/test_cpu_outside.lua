-- bots/dev/cpu_outside.lua ([SHy-CPU], #486, #507): the measurement build's line carries the averages per frame.
-- MEASUREMENT BUILD ONLY (#507): goes with bots/dev/cpu_outside.lua when PR #508's measurement comes out.
local T = ...

T.test("[SHy-CPU] Format: per-frame averages, the time between our calls and the window's arm", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	local w = {
		since = 90,
		frames = 900,
		ticks = 900,
		tickSum = 900 * 0.034,
		tickMax = 0.081,
		late = 12,
		spanSum = 900 * 0.006,
		timedSum = 900 * 0.004,
		freedKb = 3000,
		allocKb = 600,
	}
	local line = CpuOutside.Format(120, "lion", "radiant", w, 40000)
	T.ok(string.find(line, "frames=900 tickMs=34.0 tickMax=81 late=12", 1, true) ~= nil, line)
	T.ok(string.find(line, "spanMs=6.00 timedMs=4.00 betweenMs=2.00", 1, true) ~= nil, line)
	T.ok(string.find(line, "outFreedKb=100 outAllocKb=20 kb=40000 dedupe=on", 1, true) ~= nil, line)
	w.since = 120
	local off = CpuOutside.Format(150, "lion", "radiant", w, 40000)
	T.ok(string.find(off, " dedupe=off", 1, true) ~= nil, off)
end)

T.test("[SHy-CPUGAP] FormatGaps: per-frame gap by call pair, bot changes apart, largest first", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	local g = {
		since = 60,
		frames = 100,
		pairs = {
			["+ItemUsageThink>farm.GetDesire"] = { ms = 0.2, n = 400 },
			["retreat.GetDesire>farm.GetDesire"] = { ms = 0.05, n = 100 },
		},
	}
	local line = CpuOutside.FormatGaps(120, "lion", "dire", g)
	T.ok(string.find(line, "frames=100 gapMs=2.50 botGapMs=2.00 pairs=2", 1, true) ~= nil, line)
	T.ok(
		string.find(
			line,
			"top=+ItemUsageThink>farm.GetDesire=2.00/4.0,retreat.GetDesire>farm.GetDesire=0.50/1.0 dedupe=on",
			1,
			true
		) ~= nil,
		line
	)
	local empty = CpuOutside.FormatGaps(130, "lion", "dire", { since = 120, frames = 0, pairs = {} })
	T.ok(string.find(empty, "gapMs=0.00 botGapMs=0.00 pairs=0 top=- dedupe=off", 1, true) ~= nil, empty)
end)

T.test("[SHy-CPU] windows are cut on game-time boundaries, one arm each", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	T.eq(CpuOutside.NewWindow(60.1, 89.9, 30), false, "60-90 is one window")
	T.eq(CpuOutside.NewWindow(60.1, 90.0, 30), true, "90 starts the next")
	T.eq(CpuOutside.NewWindow(75, 100, 30), true, "a window started mid-way still ends at 90")
	T.eq(CpuOutside.NewWindow(61, 119, 60), false, "gap windows: one minute")
	T.eq(CpuOutside.NewWindow(61, 120, 60), true, "gap windows end at the full minute")
	T.eq(CpuOutside.Arm(-30), "off", "pregame")
	T.eq(CpuOutside.Arm(30), "off", "0:30")
	T.eq(CpuOutside.Arm(60), "on", "1:00")
	T.eq(CpuOutside.Arm(150), "off", "2:30")
end)
