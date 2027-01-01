-- #543: bots/lib/systems/perf_tick.lua keeps a team's script time per tick, with the desire rounds and heavy item
-- thinks of that tick, and prints a window line every 300 game seconds and every 15th game second tick by tick.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/perf_tick"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/perf_tick")
end

local function lines(word)
	local found = {}
	for _, text in ipairs(T.stub.printed) do
		if string.find(text, "[SHy-PERFTICK]", 1, true) and string.find(text, " " .. word .. " ", 1, true) then
			found[#found + 1] = text
		end
	end
	return found
end

-- The bot itself and another hero of its team.
local function twoBots()
	local bot = GetBot()
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and member ~= bot then
			return bot, member
		end
	end
	error("no second team member in the stub")
end

local function field(text, key)
	return text and string.match(text, " " .. key .. "=([^ ]+)")
end

-- One tick at game time `at`: each entry of `calls` is { bot, name, ms [, swept] }.
local function tick(PerfTick, at, calls)
	T.stub.time = at
	local printed = false
	for _, call in ipairs(calls) do
		printed = PerfTick.Add(at, call[2], call[3] / 1000, call[4] == true, call[1]) or printed
	end
	return printed
end

T.test("perf tick: inactive until installed", function()
	local PerfTick = load()
	local bot = GetBot()
	T.eq(PerfTick.Add(600, "farm.GetDesire", 0.001, false, bot), false)
	T.eq(PerfTick.Add(1000, "farm.GetDesire", 0.001, false, bot), false)
	T.eq(#lines("window"), 0)
end)

T.test("perf tick: a tick's time, its desire rounds, its heavy item thinks and its collection (#543)", function()
	local PerfTick = load()
	T.eq(PerfTick.Install(), true)
	local lina, axe = twoBots()
	-- Tick 1: two bots' desire rounds (two modes each: still one round per bot), 5 ms in all, a collection.
	tick(PerfTick, 600, {
		{ lina, "farm.GetDesire", 1 },
		{ lina, "retreat.GetDesire", 1, true },
		{ axe, "farm.GetDesire", 2 },
		{ axe, "ItemUsageThink", 1 },
	})
	-- Tick 2: no round; lina's item think ran its heavy part, axe's waited. 10 ms.
	lina._heavyThinkRanAt = 600 + 1 / 30
	axe._heavyThinkRanAt = 600
	tick(PerfTick, 600 + 1 / 30, {
		{ lina, "ItemUsageThink", 8 },
		{ axe, "ItemUsageThink", 1 },
		{ axe, "farm.Think", 1 },
	})
	-- Tick 3: nothing special, 1 ms. The window ends with the first call after 300 s, which closes tick 3.
	tick(PerfTick, 600 + 2 / 30, { { lina, "farm.Think", 1 } })
	T.eq(#lines("window"), 0, "no line inside the window")
	T.eq(tick(PerfTick, 900.4, { { lina, "farm.Think", 1 } }), true, "the closing call says a line was printed")
	local window = lines("window")
	T.eq(#window, 1)
	local text = window[1]
	T.ok(string.find(text, "[SHy-PERFTICK] t=900 lina team=" .. GetTeam() .. " window span=300 ", 1, true) ~= nil, text)
	T.eq(field(text, "frames"), "3")
	T.eq(field(text, "ms"), "5.333")
	T.eq(field(text, "sd"), "3.682") -- 5, 10 and 1 ms
	T.eq(field(text, "desireMs"), "1.333") -- 4 ms of desire calls over three ticks
	T.eq(field(text, "gc"), "1/5.00")
	T.eq(field(text, "over4"), "2/7.50/1.00/0.50/1", "the 5 ms and the 10 ms tick: mean rounds 1, mean heavy 0.5")
	T.eq(field(text, "over8"), "1/10.00/0.00/1.00/0")
	T.eq(field(text, "cells"), "0.0:1:1.00,0.1:1:10.00,2.0:1:5.00")

	-- The next window starts empty.
	tick(PerfTick, 900.4 + 1 / 30, { { lina, "farm.Think", 2 } })
	tick(PerfTick, 1201, { { lina, "farm.Think", 2 } })
	window = lines("window")
	T.eq(#window, 2)
	T.eq(field(window[2], "frames"), "2")
	T.eq(field(window[2], "cells"), "0.0:2:1.50")
end)

T.test("perf tick: every 15th game second is printed tick by tick, with the same keys for both teams (#543)", function()
	local PerfTick = load()
	PerfTick.Install()
	local lina = GetBot()
	-- Second 599 is not sampled; second 600 is (600 % 15 == 0); second 601 is not.
	tick(PerfTick, 599.9, { { lina, "farm.Think", 1 } })
	tick(PerfTick, 600, { { lina, "farm.GetDesire", 2 } })
	tick(PerfTick, 600 + 1 / 30, { { lina, "farm.Think", 3, true } })
	tick(PerfTick, 600 + 2 / 30, { { lina, "farm.Think", 4 } })
	T.eq(#lines("sample"), 0, "the second is still running")
	tick(PerfTick, 601, { { lina, "farm.Think", 5 } })
	T.eq(#lines("sample"), 0, "its last tick closes with the next tick's first call")
	T.eq(tick(PerfTick, 601 + 1 / 30, { { lina, "farm.Think", 5 } }), true)
	local sample = lines("sample")
	T.eq(#sample, 1)
	T.eq(field(sample[1], "sec"), "600")
	T.eq(field(sample[1], "n"), "3")
	T.eq(field(sample[1], "at"), "0,33,67")
	T.eq(field(sample[1], "ms"), "2.00,3.00,4.00")
	T.eq(field(sample[1], "rounds"), "1,0,0")
	T.eq(field(sample[1], "heavy"), "0,0,0")
	T.eq(field(sample[1], "gc"), "0,1,0")
	tick(PerfTick, 602, { { lina, "farm.Think", 5 } })
	tick(PerfTick, 603, { { lina, "farm.Think", 5 } })
	T.eq(#lines("sample"), 1, "no line for a second that is not sampled")
end)

T.test("perf tick: the clock stepping back starts the window again (#543)", function()
	local PerfTick = load()
	PerfTick.Install()
	local lina = GetBot()
	tick(PerfTick, 600, { { lina, "farm.Think", 1 } })
	tick(PerfTick, 601, { { lina, "farm.Think", 1 } })
	-- The pre-game starts: the clock goes to -90. Nothing is printed for the time before.
	tick(PerfTick, -90, { { lina, "farm.Think", 7 } })
	tick(PerfTick, -89, { { lina, "farm.Think", 7 } })
	T.eq(#lines("window"), 0)
	tick(PerfTick, 211, { { lina, "farm.Think", 7 } })
	local window = lines("window")
	T.eq(#window, 1)
	T.eq(field(window[1], "frames"), "2", "only the ticks after the step back")
	T.eq(field(window[1], "ms"), "7.000")
end)

T.test("perf tick: the timer feeds it, and the item think stamps the tick its heavy part ran in (#543)", function()
	local perf = T.read("bots/lib/systems/perf.lua")
	T.ok(string.find(perf, "PerfTick.Add(now, name, seconds, swept, bot)", 1, true) ~= nil)
	local overrides = T.read("bots/lib/systems/global_overrides.lua")
	T.ok(string.find(overrides, '/lib/systems/perf_tick").Install()', 1, true) ~= nil)
	local usage = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(usage, "unit._heavyThinkRanAt = now", 1, true) ~= nil)
end)
