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
	T.ok(string.find(line, "outFreedKb=100 outAllocKb=20 kb=40000", 1, true) ~= nil, line)
end)
