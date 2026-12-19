-- bots/dev/cpu_outside.lua ([SHy-CPU], #486): the measurement build's line carries the averages per frame.
local T = ...

T.test("[SHy-CPU] Format: per-frame averages and the time between our calls", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	local w = {
		since = 100,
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
	local line = CpuOutside.Format(130, "lion", "radiant", w, 40000)
	T.ok(string.find(line, "frames=900 tickMs=34.0 tickMax=81 late=12", 1, true) ~= nil, line)
	T.ok(string.find(line, "spanMs=6.00 timedMs=4.00 betweenMs=2.00", 1, true) ~= nil, line)
	T.ok(string.find(line, "outFreedKb=100 outAllocKb=20 kb=40000 burnMs=0.00", 1, true) ~= nil, line)
end)

T.test("[SHy-CPUGAP] FormatGaps: per-frame gap by call pair, bot changes apart, largest first", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	local g = {
		frames = 100,
		pairs = {
			["+ItemUsageThink>farm.GetDesire"] = { ms = 0.2, n = 400 },
			["retreat.GetDesire>farm.GetDesire"] = { ms = 0.05, n = 100 },
		},
	}
	local line = CpuOutside.FormatGaps(130, "lion", "dire", g)
	T.ok(string.find(line, "frames=100 gapMs=2.50 botGapMs=2.00 pairs=2", 1, true) ~= nil, line)
	T.ok(
		string.find(
			line,
			"top=+ItemUsageThink>farm.GetDesire=2.00/4.0,retreat.GetDesire>farm.GetDesire=0.50/1.0",
			1,
			true
		) ~= nil,
		line
	)
	local empty = CpuOutside.FormatGaps(130, "lion", "dire", { frames = 0, pairs = {} })
	T.ok(string.find(empty, "gapMs=0.00 botGapMs=0.00 pairs=0 top=-", 1, true) ~= nil, empty)
end)

T.test("[SHy-CPU] test load: Radiant only, odd minutes from 1:00", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	T.eq(CpuOutside.BurnOn(-30, TEAM_RADIANT), false)
	T.eq(CpuOutside.BurnOn(30, TEAM_RADIANT), false)
	T.eq(CpuOutside.BurnOn(60, TEAM_RADIANT), true)
	T.eq(CpuOutside.BurnOn(119, TEAM_RADIANT), true)
	T.eq(CpuOutside.BurnOn(120, TEAM_RADIANT), false)
	T.eq(CpuOutside.BurnOn(185, TEAM_RADIANT), true)
	T.eq(CpuOutside.BurnOn(185, TEAM_DIRE), false)
end)

T.test("[SHy-CPU] test load: the burn returns on a clock that does not move", function()
	T.stub.reset({ hero = "npc_dota_hero_lion", time = 130 })
	local CpuOutside = require(GetScriptDirectory() .. "/dev/cpu_outside")
	T.eq(CpuOutside.Burn(3), 0)
end)
