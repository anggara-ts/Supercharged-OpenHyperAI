-- #543: which code allocates. [SHy-PERFALLOC] lists the Lua memory each timed entry point's calls ended higher by,
-- and with Perf.AllocParts(true) the parts of ItemUsageThink and the steps of a desire.
local T = ...

local function printedWith(word)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- "a=12kb/3,b=5kb" -> { a = { kb = 12, n = 3 }, b = { kb = 5 } }, over every line given.
local function listOf(lines)
	local out = {}
	for _, line in ipairs(lines) do
		local list = string.match(line, " list=(%S+)")
		for entry in string.gmatch(list or "", "[^,]+") do
			local name, kb, n = string.match(entry, "^(.+)=(%d+)kb/?(%d*)$")
			if name ~= nil then
				out[name] = { kb = tonumber(kb), n = tonumber(n) }
			end
		end
	end
	return out
end

-- Runs fn(grow) with a Lua memory reading the test moves: grow(kb) adds to it (negative: a collection freed).
local function withMemory(fn)
	-- reset() restores the globals, so the reading is replaced after it and before the module loads.
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	local real = collectgarbage
	local kb = 1000
	collectgarbage = function(what, ...)
		if what == "count" then
			return kb
		end
		return real(what, ...)
	end
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	local ok, err = pcall(fn, Perf, function(delta)
		kb = kb + delta
	end)
	pcall(Perf.AllocParts, false)
	collectgarbage = real
	if not ok then
		error(err, 0)
	end
end

T.test("Perf.FormatAlloc: every name in kb, biggest first, in lines the console keeps whole", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	local map, swept = {}, {}
	for i = 1, 60 do
		local name = string.format("mode_number_%02d.GetDesire", i)
		map[name] = i * 100
		swept[name] = i
	end
	map["tiny.Think"] = 0.4
	local lines = Perf.FormatAlloc(600, "lich", "fn", map, swept, 300)
	T.ok(#lines >= 2, "more than one line: " .. #lines)
	for i, line in ipairs(lines) do
		T.ok(#line < 1000, "under the console's cut: " .. #line)
		T.ok(string.find(line, "[SHy-PERFALLOC] t=600 lich kind=fn window=300s ", 1, true), "head: " .. line)
		T.ok(string.find(line, string.format(" line=%d/%d ", i, #lines), 1, true), "numbered: " .. line)
		T.ok(string.find(line, " total=183000kb ", 1, true), "the total: " .. line)
	end
	local first = "list=mode_number_60.GetDesire=6000kb/60,mode_number_59.GetDesire=5900kb/59,"
	T.ok(string.find(lines[1], first, 1, true), "biggest first, with the calls left out: " .. lines[1])
	local all = listOf(lines)
	T.eq(all["mode_number_01.GetDesire"].kb, 100, "the smallest is there")
	T.eq(all["tiny.Think"], nil, "an entry under 1 kb is left out")
	local parts = Perf.FormatAlloc(600, "lich", "part", { trackers = 12.4, ["self-items"] = 40 }, nil, 300)
	T.eq(#parts, 1, "one line of parts")
	T.ok(string.find(parts[1], "list=self-items=40kb,trackers=12kb", 1, true), "no counts: " .. parts[1])
	T.eq(#Perf.FormatAlloc(600, "lich", "part", nil, nil, 300), 0, "nothing to list, no line")
	-- The ms lists are not read as kb and the other way round: the tags differ to the closing bracket.
	T.ok(not string.find(parts[1], "[SHy-PERFALL]", 1, true), "its own tag: " .. parts[1])
end)

T.test(
	"Perf: [SHy-PERFALLOC] kind=fn sums what each entry point's calls allocated, and counts the swept ones",
	function()
		withMemory(function(Perf, grow)
			local calls = 0
			local steady = Perf.Wrap("test.steady", function()
				grow(10)
				T.stub.time = T.stub.time + 0.0005
			end)
			local mixed = Perf.Wrap("test.mixed", function()
				calls = calls + 1
				-- Every fifth call a collection frees more than the call allocated.
				grow(calls % 5 == 0 and -50 or 4)
				-- Long enough to be listed in [SHy-PERFALL], where the test reads its call count.
				T.stub.time = T.stub.time + 0.0005
			end)
			local flat = Perf.Wrap("test.flat", function() end)
			for _ = 1, 320 do
				steady()
				mixed()
				flat()
				T.stub.time = T.stub.time + 1
			end
			local lines = printedWith("[SHy-PERFALLOC]")
			T.eq(#lines, 1, "one list for the 5 minutes, no part or step list while the switch is off")
			T.ok(string.find(lines[1], " kind=fn ", 1, true), "by entry point: " .. lines[1])
			local kb = listOf(lines)
			-- The call counts of the same 5 minutes are in [SHy-PERFALL] kind=fn.
			local counts = {}
			for _, line in ipairs(printedWith("[SHy-PERFALL]")) do
				for name, n in string.gmatch(line, "(test%.%a+)=[%d.]+ms/(%d+)") do
					counts[name] = tonumber(n)
				end
			end
			T.ok((counts["test.steady"] or 0) >= 290, "the window's calls: " .. tostring(counts["test.steady"]))
			T.eq(kb["test.steady"].kb, 10 * counts["test.steady"], "10 kb a call")
			T.eq(kb["test.steady"].n, 0, "no call of it was swept")
			local sweptCalls = kb["test.mixed"].n
			T.ok(sweptCalls >= 55 and sweptCalls <= 65, "every fifth call was swept: " .. sweptCalls)
			T.eq(kb["test.mixed"].kb, 4 * (counts["test.mixed"] - sweptCalls), "the swept calls add nothing")
			T.eq(kb["test.flat"], nil, "a call that allocates nothing is not listed")
			-- The per-bot figure of [SHy-PERFSUM] is the same sum.
			local sum = printedWith("[SHy-PERFSUM]")[1]
			local total = tonumber(string.match(lines[1], " total=(%d+)kb "))
			T.eq(total, kb["test.steady"].kb + kb["test.mixed"].kb, "total= is the list added up")
			local perSecond = tonumber(string.match(sum, " kb/s=(%d+) "))
			local span = tonumber(string.match(sum, " window=(%d+)s "))
			T.ok(math.abs(perSecond - total / span) <= 1, "kb/s= of the sum line is the same memory: " .. sum)
		end)
	end
)

T.test("Perf.AllocParts: memory by part of ItemUsageThink and by step, only when switched on", function()
	withMemory(function(Perf, grow)
		T.eq(Perf.AllocParts(true), true, "on")
		local think = Perf.Wrap("ItemUsageThink", function()
			grow(1) -- before the first part: in the call's sum, in no part
			Perf.Lap("trackers")
			grow(3)
			Perf.Lap("self-items")
			grow(5)
			local at = Perf.Lap(nil)
			grow(7) -- a part timed by its start and its end
			Perf.PartSince("items", at, "logs")
			grow(2) -- the lap that is running when the call returns
			T.stub.time = T.stub.time + 0.0005
		end)
		local desire = Perf.Wrap("retreat.GetDesire", function()
			Perf.Step("retreat.read")
			grow(4)
			Perf.Step("retreat.rule")
			grow(-30) -- a collection freed in this step
			Perf.Step("retreat.tail")
			grow(1)
		end)
		for _ = 1, 320 do
			think()
			desire()
			T.stub.time = T.stub.time + 1
		end
		local fn, part, step = {}, {}, {}
		for _, line in ipairs(printedWith("[SHy-PERFALLOC]")) do
			local kind = string.match(line, " kind=(%a+) ")
			local into = kind == "fn" and fn or kind == "part" and part or step
			into[#into + 1] = line
		end
		T.eq(#fn, 1, "entry points")
		T.eq(#part, 1, "parts")
		T.eq(#step, 1, "steps")
		local parts = listOf(part)
		local n = parts.trackers.kb / 3
		T.ok(n >= 290, "the window's thinks: " .. n)
		T.eq(parts["self-items"].kb, 5 * n, "a lap ended by the next lap")
		T.eq(parts.items.kb, 7 * n, "a part timed by PartSince")
		T.eq(parts.logs.kb, 2 * n, "the lap still running at the return")
		T.eq(listOf(fn).ItemUsageThink.kb, 18 * n, "the call holds its parts and what no part holds")
		-- The desire runs after the think, so the 5 minutes a think closes hold one desire call fewer.
		local steps = listOf(step)
		local desires = steps["retreat.tail"].kb
		T.ok(desires >= 290 and desires <= n, "the step still running at the return, 1 kb a call: " .. desires)
		T.eq(steps["retreat.read"].kb, 4 * desires, "a step ended by the next step")
		T.eq(steps["retreat.rule"], nil, "a step a collection freed in adds nothing")
		T.eq(listOf(fn)["retreat.GetDesire"], nil, "and the call it was in is counted as swept, not summed")
		T.eq(Perf.AllocParts(false), false, "off again")
	end)
end)
