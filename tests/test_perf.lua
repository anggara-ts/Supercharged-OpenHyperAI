-- bots/lib/systems/perf.lua: the [SHy-PERF] timing wrapper must not change what it wraps.
local T = ...

local function perf()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/perf")
end

T.test("Perf.Wrap passes arguments and every return value through", function()
	local Perf = perf()
	local wrapped = Perf.Wrap("test.fn", function(a, b)
		return a + b, "second", nil, "fourth"
	end)
	local one, two, three, four = wrapped(2, 3)
	T.eq(one, 5, "first return")
	T.eq(two, "second", "second return")
	T.eq(three, nil, "nil in the middle")
	T.eq(four, "fourth", "value after a nil")
end)

T.test("Perf.Wrap leaves a missing entry point missing", function()
	local Perf = perf()
	-- Retreat and attack have no Think of their own: wrapping must not create one (Valve's would be replaced).
	T.eq(Perf.Wrap("retreat.Think", nil), nil, "nil stays nil")
end)

T.test("Perf.Part adds to a part without touching the totals", function()
	local Perf = perf()
	local bot = GetBot()
	bot._perf = { since = DotaTime(), total = 0.5, sum = {}, calls = 3 }
	Perf.Part("items", 0.01)
	Perf.Part("items", 0.02)
	Perf.Part("hero-abilities", 0.04)
	T.near(bot._perf.parts.items, 0.03, 1e-9, "items summed")
	T.near(bot._perf.parts["hero-abilities"], 0.04, 1e-9, "hero part")
	T.eq(bot._perf.total, 0.5, "total unchanged")
	T.eq(bot._perf.calls, 3, "calls unchanged")
end)

T.test("Perf.Part before the first timed call does nothing", function()
	local Perf = perf()
	local bot = GetBot()
	bot._perf = nil
	Perf.Part("items", 0.01)
	T.eq(bot._perf, nil, "no window yet")
end)

-- The lines below are what the next game is read from (#52): call counts, the unsplit rest of ItemUsageThink,
-- detail= for named helpers, slow calls, and the 5-minute [SHy-PERFSUM] line.
local function printedWith(word)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("Perf.Format: call counts, unsplit rest, detail and slow calls", function()
	local Perf = perf()
	local window = {
		total = 0.3,
		calls = 420,
		sum = { ItemUsageThink = 0.21, ["retreat.GetDesire"] = 0.06, ["farm.GetDesire"] = 0.03 },
		count = { ItemUsageThink = 300, ["retreat.GetDesire"] = 60, ["farm.GetDesire"] = 60 },
		parts = { items = 0.09, ["hero-abilities"] = 0.05, watchers = 0.01 },
		detail = { item_tpscroll = 0.04, EatForage = 0.002 },
		slow = { ["retreat.GetDesire"] = 2, ItemUsageThink = 5 },
		slowCalls = 7,
		slowGc = 3,
		gcCalls = 4,
		allocKb = 1500,
		peak = 0.0091,
		peakName = "retreat.GetDesire",
	}
	local limits = { top = 2, parts = 5, detail = 6, slow = 3 }
	local line = Perf.Format("SHy-PERF", 1230, "lich", "over-budget", window, 10, limits)
	T.eq(
		line,
		"[SHy-PERF] t=1230 lich why=over-budget ms/s=30.0 calls=420 window=10s"
			.. " top=ItemUsageThink=210ms/300,retreat.GetDesire=60ms/60"
			.. " parts=items=90ms,unsplit=60ms,hero-abilities=50ms,watchers=10ms"
			.. " detail=item_tpscroll=40ms,EatForage=2ms"
			.. " slow=7 slowGc=3 slowTop=ItemUsageThink=5,retreat.GetDesire=2"
			.. " peak=retreat.GetDesire=9.1ms kb/s=150 gc=4",
		"line"
	)
end)

T.test("Perf.Format: an empty window still gives a full line", function()
	local Perf = perf()
	local line = Perf.Format(
		"SHy-PERFSUM",
		300,
		"lich",
		"total",
		{ total = 0, calls = 0, sum = {} },
		300,
		{ top = 3, parts = 3, detail = 3, slow = 3 }
	)
	T.eq(
		line,
		"[SHy-PERFSUM] t=300 lich why=total ms/s=0.0 calls=0 window=300s top=- parts=- detail=- slow=0 slowGc=0"
			.. " slowTop=- peak=-=0.0ms kb/s=0 gc=0",
		"line"
	)
end)

T.test("Perf.WrapDetail passes everything through and times only the outer helper", function()
	local Perf = perf()
	local bot = GetBot()
	local rules = {}
	rules.base = function(a)
		T.stub.time = T.stub.time + 0.004
		return a * 2, nil, "third"
	end
	-- An alias rule calls the base rule through the table, as item_bfury does with item_quelling_blade.
	rules.alias = function(a)
		return rules.base(a)
	end
	Perf.WrapDetailIn(rules, "base", "base")
	Perf.WrapDetailIn(rules, "alias", "alias")
	local entry = Perf.Wrap("test.entry", function()
		return rules.alias(21)
	end)
	-- The first timed call opens the bot's window; helper times before it are dropped, like the parts.
	Perf.Wrap("test.first", function() end)()
	local one, two, three = entry()
	T.eq(one, 42, "first return")
	T.eq(two, nil, "nil in the middle")
	T.eq(three, "third", "value after a nil")
	T.near(bot._perf.detail.alias, 0.004, 1e-9, "alias timed")
	T.eq(bot._perf.detail.base, nil, "base inside alias not counted twice")
	rules.base(1)
	T.near(bot._perf.detail.base, 0.004, 1e-9, "base timed when called directly")
	T.near(bot._perf.sum["test.entry"], 0.004, 1e-9, "the entry point's own time")
	T.eq(bot._perf.slow["test.entry"], 1, "4ms is a slow call (the engine warns from 2ms)")
end)

T.test("Perf.WrapDetailIn wraps a shared function once, and skips what is missing", function()
	local Perf = perf()
	local shared = { Tick = function() end }
	Perf.WrapDetailIn(shared, "Tick", "Tick")
	local wrappedOnce = shared.Tick
	Perf.WrapDetailIn(shared, "Tick", "Tick")
	T.eq(shared.Tick, wrappedOnce, "second bot's load does not wrap again")
	Perf.WrapDetailIn(shared, "Missing", "Missing")
	T.eq(shared.Missing, nil, "a missing helper stays missing")
	Perf.WrapDetailIn(nil, "Tick", "Tick")
end)

T.test("Perf: a helper that raises an error is timed, raises it unchanged and leaves the next one timed", function()
	local Perf = perf()
	local bot = GetBot()
	local helpers = {
		Bad = function()
			T.stub.time = T.stub.time + 0.002
			error("boom", 0)
		end,
		Good = function()
			T.stub.time = T.stub.time + 0.001
		end,
	}
	Perf.WrapDetailIn(helpers, "Bad", "Bad")
	Perf.WrapDetailIn(helpers, "Good", "Good")
	local ok, err
	local entry = Perf.Wrap("test.entry", function()
		ok, err = pcall(helpers.Bad)
		helpers.Good()
	end)
	Perf.Wrap("test.first", function() end)()
	entry()
	T.eq(ok, false, "the error still reaches the caller")
	T.eq(err, "boom", "with its own message")
	T.near(bot._perf.detail.Bad, 0.002, 1e-9, "the failing helper's time")
	T.near(bot._perf.detail.Good, 0.001, 1e-9, "the helper after it")
end)

T.test("Perf: quiet under budget, but [SHy-PERFSUM] prints every 5 minutes", function()
	local Perf = perf()
	local cheap = Perf.Wrap("test.cheap", function()
		T.stub.time = T.stub.time + 0.0005
	end)
	-- One call a second for 320s: 0.5 ms/s, far under the 20 ms/s budget.
	for _ = 1, 320 do
		cheap()
		T.stub.time = T.stub.time + 1
	end
	local short = printedWith("[SHy-PERF]")
	T.eq(#short, 1, "only the baseline line")
	T.ok(string.find(short[1], "why=baseline", 1, true), "baseline: " .. short[1])
	local sums = printedWith("[SHy-PERFSUM]")
	T.eq(#sums, 1, "one 5-minute line")
	T.ok(string.find(sums[1], "why=total ms/s=0.5 ", 1, true), "whole-window average: " .. sums[1])
	T.ok(string.find(sums[1], "top=test.cheap=", 1, true), "top function: " .. sums[1])
	T.ok(string.find(sums[1], " slow=0 ", 1, true), "no slow call: " .. sums[1])
	-- #543: the same 5 minutes with every entry point; no named helper ran, so no kind=detail line.
	local all = printedWith("[SHy-PERFALL]")
	T.eq(#all, 1, "one full list")
	T.ok(string.find(all[1], " kind=fn window=", 1, true), "entry points: " .. all[1])
	T.ok(string.find(all[1], " line=1/1 ", 1, true), "one line: " .. all[1])
	T.ok(string.find(all[1], "list=test.cheap=", 1, true), "the entry point: " .. all[1])
end)

T.test("Perf.FormatAll: every name, biggest first, in lines the console keeps whole", function()
	local Perf = perf()
	local map, counts = {}, {}
	for i = 1, 60 do
		local name = string.format("mode_number_%02d.GetDesire", i)
		map[name] = i / 1000
		counts[name] = i * 10
	end
	map["tiny.Think"] = 0.00001
	counts["tiny.Think"] = 1
	local lines = Perf.FormatAll(600, "lich", "fn", map, counts, 300)
	T.ok(#lines >= 2, "more than one line: " .. #lines)
	local seen = 0
	for i, line in ipairs(lines) do
		T.ok(#line < 1000, "under the console's cut: " .. #line)
		T.ok(string.find(line, "[SHy-PERFALL] t=600 lich kind=fn window=300s ", 1, true), "head: " .. line)
		T.ok(string.find(line, string.format(" line=%d/%d ", i, #lines), 1, true), "numbered: " .. line)
		T.ok(string.find(line, " total=1830ms ", 1, true), "the total, with what the list leaves out: " .. line)
		for _ in string.gmatch(line, "mode_number_%d%d%.GetDesire=") do
			seen = seen + 1
		end
	end
	T.eq(seen, 60, "every name once")
	local first = "list=mode_number_60.GetDesire=60.0ms/600,mode_number_59.GetDesire=59.0ms/590,"
	T.ok(string.find(lines[1], first, 1, true), "biggest first, with call counts: " .. lines[1])
	T.ok(not string.find(table.concat(lines, " "), "tiny.Think", 1, true), "an entry under 0.05 ms is left out")
	local helpers = Perf.FormatAll(600, "lich", "detail", { EatForage = 0.0123, item_tango = 0.004 }, nil, 300)
	T.eq(#helpers, 1, "one line of helpers")
	T.ok(string.find(helpers[1], "list=EatForage=12.3ms,item_tango=4.0ms", 1, true), "no call counts: " .. helpers[1])
	T.eq(#Perf.FormatAll(600, "lich", "detail", nil, nil, 300), 0, "nothing to list, no line")
end)

T.test("the item think still runs end to end with its item rules and gates timed", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	local Usage = dofile("bots/ability_item_usage_generic.lua")
	local bot = GetBot()
	T.ok(type(Usage.ConsiderItemDesire.item_tpscroll) == "function", "the TP rule is still a function")
	-- The first think opens the timing window; the second one's helpers are recorded in it. The stub's bot is in a
	-- calm frame (no enemy hero near), so the second think comes after the heavy part's wait (#543).
	ItemUsageThink()
	T.stub.time = T.stub.time + 0.1
	ItemUsageThink()
	T.eq(bot._perf.count.ItemUsageThink, 2, "both thinks counted")
	local detail = bot._perf.detail or {}
	for _, name in ipairs({ "EatForage", "DeflectTowerAggro", "BannerFromBackpack", "Dispel.Self", "MatchTrace.Tick" }) do
		T.ok(detail[name] ~= nil, name .. " timed")
	end
end)

T.test("Perf.FormatMemory: the Lua memory line, with peak, growth and the first reading", function()
	local Perf = perf()
	T.eq(
		Perf.FormatMemory(600, "meepo", 51234.4, 50000, 52000, 30000),
		"[SHy-MEM] t=600 meepo kb=51234 peak=52000 grew=1234 start=30000",
		"a later line"
	)
	T.eq(
		Perf.FormatMemory(-80, "lich", 30000, nil, 30000, nil),
		"[SHy-MEM] t=-80 lich kb=30000 peak=30000 grew=0 start=30000",
		"the first line"
	)
end)

-- A RealTime() that moves 1 ms on every reading, so every lap and timed call takes time.
local function steppingClock()
	local clock = { now = 0 }
	RealTime = function()
		clock.now = clock.now + 0.001
		return clock.now
	end
	return clock
end

T.test("Perf.Lap: back-to-back parts, the last one ended by the timed call, none outside it", function()
	local Perf = perf()
	steppingClock()
	local bot = GetBot()
	local think = Perf.Wrap("ItemUsageThink", function()
		Perf.Lap("first")
		local startedAt = Perf.Lap(nil)
		Perf.PartSince("timed", startedAt, "after")
		Perf.Lap("last")
	end)
	think()
	local parts = bot._perf.parts or {}
	for _, name in ipairs({ "first", "timed", "after", "last" }) do
		T.ok((parts[name] or 0) > 0, name .. " timed: " .. tostring(parts[name]))
	end
	local split = 0
	for _, seconds in pairs(parts) do
		split = split + seconds
	end
	T.ok(split <= bot._perf.sum.ItemUsageThink + 1e-9, "the parts fit inside the call")
	-- A call that starts no lap adds no part: the last lap ended with the call before.
	local other = Perf.Wrap("retreat.GetDesire", function() end)
	local before = parts.last
	other()
	T.eq((bot._perf.parts or {}).last, before, "nothing added outside ItemUsageThink")
end)

T.test("Perf.DetailSince: steps of a helper go to detail=, nil without a clock reading", function()
	local Perf = perf()
	steppingClock()
	local bot = GetBot()
	local rule = Perf.Wrap("ItemUsageThink", function()
		local at = Perf.Clock()
		at = Perf.DetailSince("blink.retreat", at)
		Perf.DetailSince("blink.farm", at)
		T.eq(Perf.DetailSince("blink.none", nil), nil, "nil in, nil out")
	end)
	rule()
	local detail = bot._perf.detail or {}
	T.ok((detail["blink.retreat"] or 0) > 0, "first step")
	T.ok((detail["blink.farm"] or 0) > 0, "second step")
	T.eq(detail["blink.none"], nil, "no reading, no step")
end)

T.test("Perf.Step: back-to-back steps of a desire go to detail=, the last one ended by the timed call", function()
	local Perf = perf()
	steppingClock()
	local bot = GetBot()
	local early = true
	local desire = Perf.Wrap("team_roam.GetDesire", function()
		Perf.Step("roam.start")
		Perf.Step("roam.help")
		if early then
			return 0.4 -- an early return inside a step: the timed call ends it
		end
		Perf.Step("roam.hunt")
		return 0.9
	end)
	T.eq(desire(), 0.4, "the desire passes through")
	local detail = bot._perf.detail or {}
	T.ok((detail["roam.start"] or 0) > 0, "first step")
	T.ok((detail["roam.help"] or 0) > 0, "the step open at the early return")
	T.eq(detail["roam.hunt"], nil, "a step never reached is not listed")
	early = false
	T.eq(desire(), 0.9)
	detail = bot._perf.detail or {}
	T.ok((detail["roam.hunt"] or 0) > 0, "the last step, ended by the call")
	local split = 0
	for _, seconds in pairs(detail) do
		split = split + seconds
	end
	T.ok(split <= bot._perf.sum["team_roam.GetDesire"] + 1e-9, "the steps fit inside the calls")
	-- A call that starts no step adds none: the last step ended with the call before.
	local other = Perf.Wrap("laning.GetDesire", function() end)
	local before = detail["roam.hunt"]
	other()
	T.eq((bot._perf.detail or {})["roam.hunt"], before, "nothing added outside the desire")
	-- Perf.Step(nil) ends the running step without starting one.
	local stopped = Perf.Wrap("farm.GetDesire", function()
		Perf.Step("farm.scan")
		Perf.Step(nil)
	end)
	stopped()
	local scan = (bot._perf.detail or {})["farm.scan"]
	T.ok((scan or 0) > 0, "the ended step is kept")
	other()
	T.eq((bot._perf.detail or {})["farm.scan"], scan, "and does not grow afterwards")
	-- A step started outside a timed call is dropped when the next timed call starts.
	Perf.Step("stray.step")
	other()
	T.eq((bot._perf.detail or {})["stray.step"], nil, "not added to the next call")
end)

T.test("Perf.Format: unsplit stays on the line when the parts are cut to the top few", function()
	local Perf = perf()
	local window = {
		total = 0.3,
		calls = 10,
		sum = { ItemUsageThink = 0.3 },
		count = { ItemUsageThink = 10 },
		parts = { items = 0.1, ["hero-abilities"] = 0.09, watchers = 0.08, trackers = 0.02 },
	}
	local limits = { top = 1, parts = 2, detail = 1, slow = 1 }
	local line = Perf.Format("SHy-PERF", 60, "lich", "over-budget", window, 10, limits)
	T.ok(string.find(line, " parts=items=100ms,hero-abilities=90ms,unsplit=10ms ", 1, true), line)
end)

T.test("ItemUsageThink: the named parts cover the think, unsplit is the rest", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	steppingClock()
	dofile("bots/ability_item_usage_generic.lua")
	local bot = GetBot()
	ItemUsageThink()
	T.stub.time = T.stub.time + 1 / 30
	ItemUsageThink()
	local parts = bot._perf.parts or {}
	local split = 0
	for _, seconds in pairs(parts) do
		split = split + seconds
	end
	T.ok(split <= bot._perf.sum.ItemUsageThink + 1e-9, "the parts fit inside the think")
	for _, name in ipairs({ "trackers", "watchers", "last-will", "holds" }) do
		T.ok((parts[name] or 0) > 0, name .. " timed")
	end
end)
