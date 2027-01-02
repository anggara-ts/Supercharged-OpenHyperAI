-- Shared bot system: [SHy-PERF] timing of our engine entry points (#52).
-- Game 040, 29:33-30:30: the server tick took 115-145ms (~8 FPS) for 30s during and after a big fight, but the
-- engine only prints "Script function ... took Nms" above its own threshold, so small calls that add up were
-- invisible. Perf.Wrap times a function with RealTime(); every 10s, a bot whose total is over the budget prints
-- its total and top 3 functions. Quiet in normal play.
--
-- Games 048-050 (#52): the cost does not follow fights (per minute, over-budget time against deaths: r=-0.10,
-- -0.34, -0.06). In 048 and 050 it grows with game time (r=0.77 and 0.73); 049 was high from the start (47 ms/s at
-- t=400) and flat. ItemUsageThink is on top of every line, about a quarter of it in no part, and the over-budget
-- count swings 7x between two games with the same ten heroes (1971 in 049, 283 in 050), because it only counts
-- windows above the budget. So the lines also carry:
--   top=<fn>=<ms>/<calls>  the call count, to tell many cheap calls from a few dear ones;
--   parts=...,unsplit=<ms> ItemUsageThink's time outside its timed parts;
--   detail=<name>=<ms>     time inside named helpers (each item's use rule, the gates before the item loop);
--   slow=<n> slowTop=      calls of 2ms or more, by function. The engine's warning says only "GetDesire";
--   slowGc=<n> gc=<n>      how many of those slow calls / of all calls ended with less Lua memory than they
--                          started with (a garbage-collection sweep ran inside the call);
--   peak=<fn>=<ms>         the longest single call;
--   kb/s=                  Lua memory allocated by this bot's calls per game second (lower bound).
-- and [SHy-PERFSUM] prints the same for every bot every 5 minutes, over budget or not: the sum of those lines is
-- the whole game's script time, comparable between builds.
-- [SHy-PERFALL] (#543) follows each [SHy-PERFSUM] line with the same 5 minutes in full: kind=fn lists every timed
-- entry point and kind=detail every named helper. top=6 named 74 to 75% of a bot's script time (nine headless games
-- of 2026-12-28, two games of 2026-12-29), so a quarter of it had no name.
-- [SHy-PERFALLOC] (#543) follows them: the same 5 minutes as Lua memory, kind=fn by timed entry point (what kb/s= adds
-- up, by name; no extra memory read). Perf.AllocParts(true) adds kind=part and kind=detail (a memory read per
-- boundary, so it is off; see there).
local Perf = {}
-- #543: the once-a-minute count of engine work outside these timed calls (orders, callbacks, heap, units).
local PerfEngine = require(GetScriptDirectory() .. "/lib/systems/perf_engine")
-- #543: the same script time per game second, next to the team's state in that second ([SHy-PERFSEC]).
local PerfSecond = require(GetScriptDirectory() .. "/lib/systems/perf_second")
-- #543: the same script time per tick, with the desire rounds and heavy item thinks of that tick ([SHy-PERFTICK]).
local PerfTick = require(GetScriptDirectory() .. "/lib/systems/perf_tick")
local WINDOW = 10 -- seconds of game time per report
local BUDGET = 0.020 -- seconds of our code per second of game time, per bot, before it prints
local SUM_WINDOW = 300 -- seconds of game time per [SHy-PERFSUM] line
-- The engine's "Script function '<name>' on bot <hero> took N ms" warnings start at 2.0ms (smallest values in the
-- console logs of games 048, 049 and 050: 2.001, 2.000, 2.001).
local SLOW_CALL = 0.002
local SHORT_LIMITS = { top = 3, parts = 5, detail = 6, slow = 3 }
-- The console cuts a line at about 1024 characters (longest script lines in game 050: 1050 with the time stamp).
-- parts=16 (#52, game 129): ItemUsageThink has 15 named parts and unsplit. The longest [SHy-PERFSUM] line of game 129
-- was 736 characters with 4 parts; 11 more of about 17 characters each stay under the cut.
local SUM_LIMITS = { top = 6, parts = 16, detail = 10, slow = 4 }

-- collectgarbage("count") is in the game's Lua (docs/BOT_API_RUNTIME.md lists the global); checked once.
local memoryKb = nil
do
	local ok, kb = pcall(function()
		return collectgarbage("count")
	end)
	if ok and type(kb) == "number" then
		memoryKb = function()
			return collectgarbage("count")
		end
	end
end

local function NewWindow(now)
	return {
		since = now,
		total = 0,
		calls = 0,
		sum = {},
		count = {},
		slow = {},
		slowCalls = 0,
		slowGc = 0,
		gcCalls = 0,
		allocKb = 0,
		alloc = {},
		swept = {},
		peak = 0,
	}
end

local function AddInto(target, source)
	for key, value in pairs(source or {}) do
		target[key] = (target[key] or 0) + value
	end
	return target
end

-- Adds a finished 10s window to the bot's 5-minute sum.
local function Merge(long, perf)
	long.total = long.total + perf.total
	long.calls = long.calls + perf.calls
	long.slowCalls = long.slowCalls + (perf.slowCalls or 0)
	long.slowGc = long.slowGc + (perf.slowGc or 0)
	long.gcCalls = long.gcCalls + (perf.gcCalls or 0)
	long.allocKb = long.allocKb + (perf.allocKb or 0)
	AddInto(long.sum, perf.sum)
	AddInto(long.count, perf.count)
	AddInto(long.slow, perf.slow)
	AddInto(long.alloc, perf.alloc)
	AddInto(long.swept, perf.swept)
	if perf.partsKb ~= nil then
		long.partsKb = AddInto(long.partsKb or {}, perf.partsKb)
	end
	if perf.detailKb ~= nil then
		long.detailKb = AddInto(long.detailKb or {}, perf.detailKb)
	end
	if perf.parts ~= nil then
		long.parts = AddInto(long.parts or {}, perf.parts)
	end
	if perf.detail ~= nil then
		long.detail = AddInto(long.detail or {}, perf.detail)
	end
	if (perf.peak or 0) > long.peak then
		long.peak = perf.peak
		long.peakName = perf.peakName
	end
end

local function Sorted(map)
	local list = {}
	for key, value in pairs(map or {}) do
		list[#list + 1] = { key, value }
	end
	table.sort(list, function(a, b)
		return a[2] > b[2]
	end)
	return list
end

-- "name=12ms,other=3ms" for the biggest `limit` entries of a seconds map, "-" when empty.
local function TopMs(map, limit)
	local list = Sorted(map)
	local out = {}
	for i = 1, math.min(limit, #list) do
		out[#out + 1] = string.format("%s=%.0fms", list[i][1], list[i][2] * 1000)
	end
	return #out > 0 and table.concat(out, ",") or "-"
end

-- parts= as TopMs, with unsplit always in it: a line without it cannot say how much of ItemUsageThink is named (#52).
local function PartsMs(parts, limit)
	local text = TopMs(parts, limit)
	if parts ~= nil and parts.unsplit ~= nil and not string.find(text, "unsplit=", 1, true) then
		text = text .. string.format(",unsplit=%.0fms", parts.unsplit * 1000)
	end
	return text
end

-- Characters of list per [SHy-PERFALL] line: the console cuts a line at about 1024 (see SUM_LIMITS).
local ALL_LINE = 800

-- "a,b,c" lists of entries, each list short enough for one console line.
local function Chunks(entries)
	local chunks, current, length = {}, {}, 0
	for i = 1, #entries do
		local entry = entries[i]
		if length > 0 and length + #entry + 1 > ALL_LINE then
			chunks[#chunks + 1] = table.concat(current, ",")
			current, length = {}, 0
		end
		current[#current + 1] = entry
		length = length + #entry + 1
	end
	if #current > 0 then
		chunks[#chunks + 1] = table.concat(current, ",")
	end
	return chunks
end

-- One map in full, biggest first, as many lines as it needs:
-- [SHy-PERFALL] t=<now> <hero> kind=<kind> window=<s>s line=<i>/<n> total=<ms>ms list=<name>=<ms>ms/<calls>,...
-- (no "/<calls>" without counts). An entry under 0.05 ms is left out of the list; total= has it. No line for an
-- empty map. Pure: tests read it.
function Perf.FormatAll(now, heroName, kind, map, counts, span)
	local names = Sorted(map)
	local entries, total = {}, 0
	for i = 1, #names do
		local name, seconds = names[i][1], names[i][2]
		total = total + seconds
		if seconds * 1000 >= 0.05 then
			local entry = string.format("%s=%.1fms", name, seconds * 1000)
			if counts ~= nil then
				entry = entry .. string.format("/%d", counts[name] or 0)
			end
			entries[#entries + 1] = entry
		end
	end
	local chunks = Chunks(entries)
	local lines = {}
	for i = 1, #chunks do
		lines[i] = string.format(
			"[SHy-PERFALL] t=%.0f %s kind=%s window=%.0fs line=%d/%d total=%.0fms list=%s",
			now,
			heroName,
			kind,
			span,
			i,
			#chunks,
			total * 1000,
			chunks[i]
		)
	end
	return lines
end

-- Which code allocates (#543): the Lua memory a name's calls ended higher by, biggest first, in as many lines as it
-- needs. Fewer cycles of the collector come from less of this.
-- [SHy-PERFALLOC] t=<now> <hero> kind=<fn|part|detail> window=<s>s line=<i>/<n> total=<kb>kb list=<name>=<kb>kb/<n>,...
--   kind=fn      every timed entry point; /<n> = its calls that ended with less memory than they started with (a
--                collection freed inside them, so what they allocated is not known and not in the sum)
--   kind=part    the parts of ItemUsageThink, kind=detail the steps of a desire (Perf.Step): only with
--                Perf.AllocParts(true), no /<n>. A boundary that reads less memory than the one before adds nothing.
-- An entry under 1 kb is left out of the list; total= has it. No line for an empty map. Pure: tests read it.
function Perf.FormatAlloc(now, heroName, kind, map, counts, span)
	local names = Sorted(map)
	local entries, total = {}, 0
	for i = 1, #names do
		local name, kb = names[i][1], names[i][2]
		total = total + kb
		if kb >= 1 then
			local entry = string.format("%s=%.0fkb", name, kb)
			if counts ~= nil then
				entry = entry .. string.format("/%d", counts[name] or 0)
			end
			entries[#entries + 1] = entry
		end
	end
	local chunks = Chunks(entries)
	local lines = {}
	for i = 1, #chunks do
		lines[i] = string.format(
			"[SHy-PERFALLOC] t=%.0f %s kind=%s window=%.0fs line=%d/%d total=%.0fkb list=%s",
			now,
			heroName,
			kind,
			span,
			i,
			#chunks,
			total,
			chunks[i]
		)
	end
	return lines
end

-- One report line. Pure: tests read it.
function Perf.Format(tag, now, heroName, why, perf, span, limits)
	span = math.max(span, 0.001)
	local names = Sorted(perf.sum)
	local top = {}
	for i = 1, math.min(limits.top, #names) do
		local name = names[i][1]
		top[#top + 1] = string.format("%s=%.0fms/%d", name, names[i][2] * 1000, perf.count and perf.count[name] or 0)
	end
	-- Every part is a stretch of ItemUsageThink, so what is left of it is the code between the parts.
	local parts = nil
	if perf.parts ~= nil then
		parts = {}
		local split = 0
		for key, value in pairs(perf.parts) do
			parts[key] = value
			split = split + value
		end
		if perf.sum.ItemUsageThink ~= nil then
			parts.unsplit = math.max(0, perf.sum.ItemUsageThink - split)
		end
	end
	local slowList = Sorted(perf.slow)
	local slowTop = {}
	for i = 1, math.min(limits.slow, #slowList) do
		slowTop[#slowTop + 1] = string.format("%s=%d", slowList[i][1], slowList[i][2])
	end
	return string.format(
		"[%s] t=%.0f %s why=%s ms/s=%.1f calls=%d window=%.0fs top=%s parts=%s detail=%s slow=%d slowGc=%d slowTop=%s"
			.. " peak=%s=%.1fms kb/s=%.0f gc=%d",
		tag,
		now,
		heroName,
		why,
		perf.total / span * 1000,
		perf.calls,
		span,
		#top > 0 and table.concat(top, ",") or "-",
		PartsMs(parts, limits.parts),
		TopMs(perf.detail, limits.detail),
		perf.slowCalls or 0,
		perf.slowGc or 0,
		#slowTop > 0 and table.concat(slowTop, ",") or "-",
		perf.peakName or "-",
		(perf.peak or 0) * 1000,
		(perf.allocKb or 0) / span,
		perf.gcCalls or 0
	)
end

-- [SHy-MEM] once per game minute (maintainer, 2026-11-20: two games froze with Dota at 8.2 GB; is it our scripts?).
-- collectgarbage("count") is the memory of the Lua state this code runs in, shared by the bots that run in it, so
-- the line is per state, not per bot: kb= now, peak= the highest seen, grew= the change since the last line, start=
-- the first reading. A leak shows as kb= climbing line after line; a flat kb= puts the memory in the game client.
local MEMORY_WINDOW = 60
local memoryNextAt = nil
local memoryStart, memoryLast, memoryPeak = nil, nil, 0
function Perf.FormatMemory(now, heroName, kb, last, peak, start)
	return string.format(
		"[SHy-MEM] t=%.0f %s kb=%.0f peak=%.0f grew=%.0f start=%.0f",
		now,
		heroName,
		kb,
		peak,
		last ~= nil and kb - last or 0,
		start or kb
	)
end
local function TrackMemory(bot, now)
	if memoryKb == nil or (memoryNextAt ~= nil and now < memoryNextAt) then
		return
	end
	memoryNextAt = now + MEMORY_WINDOW
	local kb = memoryKb()
	memoryStart = memoryStart or kb
	memoryPeak = math.max(memoryPeak, kb)
	local heroName = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	pcall(print, Perf.FormatMemory(now, heroName, kb, memoryLast, memoryPeak, memoryStart))
	memoryLast = kb
end

-- Laps (#52): Perf.Lap cuts ItemUsageThink into back-to-back parts, one clock reading per boundary. Lap and
-- Perf.DetailSince times wait here until the timed call ends (Record), so a boundary costs no GetBot(). One Lua state
-- runs one bot's call at a time, so what waits belongs to the call that is running.
local pendingParts, pendingDetail = {}, {}
local pendingAny = false
local lapName, lapAt = nil, 0
-- Perf.Step: the running step of a timed call (a mode's GetDesire) and when it started.
local stepName, stepAt = nil, 0

local function AddPending(map, name, seconds)
	map[name] = (map[name] or 0) + seconds
	pendingAny = true
end

-- Memory by part and by step (#543, [SHy-PERFALLOC] kind=part / kind=detail): off, so a boundary stays one clock
-- read. Perf.AllocParts(true) makes every Perf.Lap, Perf.PartSince and Perf.Step boundary read the Lua memory too
-- (for a measurement game: a TEST-ONLY line at the end of this file in the exported copy). What a stretch ended
-- higher by goes to its name; a stretch a collection freed in adds nothing.
local allocParts = false
local pendingPartsKb, pendingDetailKb = {}, {}
local lapKb, stepKb = nil, nil

local function AddPendingKb(map, name, fromKb, nowKb)
	if fromKb ~= nil and nowKb > fromKb then
		map[name] = (map[name] or 0) + (nowKb - fromKb)
		pendingAny = true
	end
end

-- Returns what is in effect: false without collectgarbage("count").
function Perf.AllocParts(on)
	allocParts = on == true and memoryKb ~= nil
	lapKb, stepKb = nil, nil
	return allocParts
end

-- Moves what waits into the bot's window, as Perf.Part / Perf.Detail add to it.
local function MergePending(perf)
	for name, seconds in pairs(pendingParts) do
		if seconds > 0 then
			perf.parts = perf.parts or {}
			perf.parts[name] = (perf.parts[name] or 0) + seconds
			pendingParts[name] = 0
		end
	end
	for name, seconds in pairs(pendingDetail) do
		if seconds > 0 then
			perf.detail = perf.detail or {}
			perf.detail[name] = (perf.detail[name] or 0) + seconds
			pendingDetail[name] = 0
		end
	end
	for name, kb in pairs(pendingPartsKb) do
		if kb > 0 then
			perf.partsKb = perf.partsKb or {}
			perf.partsKb[name] = (perf.partsKb[name] or 0) + kb
			pendingPartsKb[name] = 0
		end
	end
	for name, kb in pairs(pendingDetailKb) do
		if kb > 0 then
			perf.detailKb = perf.detailKb or {}
			perf.detailKb[name] = (perf.detailKb[name] or 0) + kb
			pendingDetailKb[name] = 0
		end
	end
	pendingAny = false
end

-- Lua memory at the end of the last timed call (#543): the next call's start compares with it, so a collection that
-- ran between our calls (in the engine's own time, outside every Perf.Wrap) shows as a drop.
local lastEndKb = nil

local function Record(name, seconds, kbDelta)
	local bot = GetBot()
	if bot == nil then
		return
	end
	local perf = bot._perf
	local now = DotaTime()
	TrackMemory(bot, now)
	PerfEngine.Tick(now, bot)
	if perf == nil then
		perf = NewWindow(now)
		bot._perf = perf
	end
	if pendingAny then
		MergePending(perf)
	end
	perf.total = perf.total + seconds
	perf.calls = perf.calls + 1
	perf.sum[name] = (perf.sum[name] or 0) + seconds
	perf.count[name] = (perf.count[name] or 0) + 1
	if seconds > perf.peak then
		perf.peak = seconds
		perf.peakName = name
	end
	-- Memory can only be read before and after: a call that ends lower had a collection sweep inside it (what it
	-- allocated itself is then unknown, so kb/s is a lower bound).
	local swept = kbDelta ~= nil and kbDelta < 0
	-- The per-second probe reads the team's state when a second ends. That allocates unit lists, so the memory
	-- reading the next call compares with is taken again: [SHy-PERFENG] allocOutKb stays what the engine allocated.
	-- The per-tick probe allocates only when it prints a line (a window or a sampled second ended).
	local closedSecond = PerfSecond.Add(now, seconds, swept, bot)
	local printedTick = PerfTick.Add(now, name, seconds, swept, bot)
	if (closedSecond or printedTick) and memoryKb ~= nil then
		lastEndKb = memoryKb()
	end
	if swept then
		perf.gcCalls = perf.gcCalls + 1
		perf.swept[name] = (perf.swept[name] or 0) + 1
	elseif kbDelta ~= nil then
		perf.allocKb = perf.allocKb + kbDelta
		perf.alloc[name] = (perf.alloc[name] or 0) + kbDelta
	end
	if seconds >= SLOW_CALL then
		perf.slowCalls = perf.slowCalls + 1
		perf.slow[name] = (perf.slow[name] or 0) + 1
		if swept then
			perf.slowGc = perf.slowGc + 1
		end
	end
	local span = now - perf.since
	if span < WINDOW then
		return
	end
	local heroName = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	-- The first window of each bot always prints (why=baseline), so a quiet log means "under budget" and not "the
	-- clock did not advance".
	local baseline = not bot._perfBaselineDone
	bot._perfBaselineDone = true
	if baseline or perf.total / span > BUDGET then
		pcall(
			print,
			Perf.Format("SHy-PERF", now, heroName, baseline and "baseline" or "over-budget", perf, span, SHORT_LIMITS)
		)
	end
	-- Every window goes into the 5-minute sum, printed over budget or not.
	local long = bot._perfSum
	if long == nil then
		long = NewWindow(perf.since)
		bot._perfSum = long
	end
	Merge(long, perf)
	if now - long.since >= SUM_WINDOW then
		local sumSpan = now - long.since
		pcall(print, Perf.Format("SHy-PERFSUM", now, heroName, "total", long, sumSpan, SUM_LIMITS))
		for _, line in ipairs(Perf.FormatAll(now, heroName, "fn", long.sum, long.count, sumSpan)) do
			pcall(print, line)
		end
		for _, line in ipairs(Perf.FormatAll(now, heroName, "detail", long.detail, nil, sumSpan)) do
			pcall(print, line)
		end
		for _, line in ipairs(Perf.FormatAlloc(now, heroName, "fn", long.alloc, long.swept, sumSpan)) do
			pcall(print, line)
		end
		for _, line in ipairs(Perf.FormatAlloc(now, heroName, "part", long.partsKb, nil, sumSpan)) do
			pcall(print, line)
		end
		for _, line in ipairs(Perf.FormatAlloc(now, heroName, "detail", long.detailKb, nil, sumSpan)) do
			pcall(print, line)
		end
		-- The lines above allocate after the timed call ended: read the memory again, as after the per-second
		-- probe, so [SHy-PERFENG] allocOutKb stays what the engine allocated.
		if memoryKb ~= nil then
			lastEndKb = memoryKb()
		end
		bot._perfSum = NewWindow(now)
	end
	bot._perf = NewWindow(now)
end

-- A helper timed by Perf.WrapDetail is running: helpers it calls are part of it, not timed again (an alias rule
-- such as item_bfury calls item_quelling_blade's rule through the same table).
local detailRunning = false

-- A watcher of the timed calls (#268): bots/dev/perf_ab.lua sets one while a PR's A/B measurement runs. nil
-- otherwise, and then a timed call pays the two tests below and nothing else.
local watchBefore, watchAfter = nil, nil

local function Finish(name, startedAt, kbBefore, ...)
	local endedAt = RealTime()
	local seconds = endedAt - startedAt
	local kbAfter = kbBefore ~= nil and memoryKb() or nil
	-- A lap still running when the call returns (every early return of ItemUsageThink) ends with it.
	if lapName ~= nil then
		AddPending(pendingParts, lapName, endedAt - lapAt)
		if allocParts and kbAfter ~= nil then
			AddPendingKb(pendingPartsKb, lapName, lapKb, kbAfter)
		end
		lapName = nil
	end
	-- A step still running ends with the call too (every early return of a desire function).
	if stepName ~= nil then
		AddPending(pendingDetail, stepName, endedAt - stepAt)
		if allocParts and kbAfter ~= nil then
			AddPendingKb(pendingDetailKb, stepName, stepKb, kbAfter)
		end
		stepName = nil
	end
	lapKb, stepKb = nil, nil
	local kbDelta = kbAfter ~= nil and (kbAfter - kbBefore) or nil
	lastEndKb = kbAfter
	if watchAfter ~= nil then
		watchAfter(seconds, kbDelta)
	end
	Record(name, seconds, kbDelta)
	return ...
end

-- before() runs ahead of every timed call and of its clock; after(seconds, kbDelta) gets what the totals get (kbDelta
-- is nil when Lua memory cannot be read). Both must not raise an error: they run inside every think. nil, nil ends it.
function Perf.Watch(before, after)
	watchBefore, watchAfter = before, after
end

-- Time spent in one part of a wrapped function (e.g. ItemUsageThink's item checks vs the hero's ability code).
-- Kept apart from the totals, which already include it; the report lists the top parts (#52, game 043: every
-- over-budget line had ItemUsageThink on top, and it runs both the items and the hero's SkillsComplement).
function Perf.Part(name, seconds)
	local bot = GetBot()
	if bot == nil or bot._perf == nil or seconds == nil then
		return
	end
	bot._perf.parts = bot._perf.parts or {}
	bot._perf.parts[name] = (bot._perf.parts[name] or 0) + seconds
end

-- Ends the running lap (its time goes to the part it was started as) and starts the part `name` (nil: none). Returns
-- the clock reading, nil without RealTime. One clock read per boundary; a lap running when the timed call returns
-- ends there (Finish). Parts must not overlap: unsplit is the timed call less all its parts.
function Perf.Lap(name)
	if RealTime == nil then
		return nil
	end
	local now = RealTime()
	if lapName ~= nil then
		AddPending(pendingParts, lapName, now - lapAt)
	end
	if allocParts then
		local kb = memoryKb()
		if lapName ~= nil then
			AddPendingKb(pendingPartsKb, lapName, lapKb, kb)
		end
		lapKb = kb
	end
	lapName, lapAt = name, now
	return now
end

-- The stretch from startedAt (a Perf.Lap reading) to now is the part `name`; then the lap `nextName` starts (nil:
-- none). For a part timed by a start and an end, such as ItemUsageThink's items and hero spells.
function Perf.PartSince(name, startedAt, nextName)
	if startedAt == nil or RealTime == nil then
		return
	end
	local now = RealTime()
	AddPending(pendingParts, name, now - startedAt)
	-- startedAt is the reading of the Perf.Lap(nil) that ended the lap before this part: lapKb is from there too.
	if allocParts then
		local kb = memoryKb()
		AddPendingKb(pendingPartsKb, name, lapKb, kb)
		lapKb = kb
	end
	lapName, lapAt = nextName, now
end

-- The clock reading for Perf.DetailSince (nil without RealTime).
function Perf.Clock()
	return RealTime ~= nil and RealTime() or nil
end

-- Adds the time since startedAt to detail `name` and returns the clock reading, so the next step starts from it:
--   local at = Perf.Clock(); <step 1>; at = Perf.DetailSince("blink.retreat", at); <step 2>; ...
-- Works inside a helper timed by Perf.WrapDetail (the Blink rule's steps, #52). nil in, nil out.
function Perf.DetailSince(name, startedAt)
	if startedAt == nil or RealTime == nil then
		return nil
	end
	local now = RealTime()
	AddPending(pendingDetail, name, now - startedAt)
	return now
end

-- Back-to-back steps of one timed call, listed with the named helpers (detail=, [SHy-PERFALL] kind=detail): ends the
-- running step and starts the step `name` (nil: none). One clock read per boundary, no GetBot(). A step running when
-- the timed call returns ends there (Finish), so a function with many early returns needs a Perf.Step only where a
-- step begins (#543: which rule of a mode's GetDesire costs the time). Steps must not overlap each other; a helper
-- under Perf.WrapDetail that runs inside a step is counted in both. A step started outside a timed call is dropped
-- when the next timed call starts.
function Perf.Step(name)
	if RealTime == nil then
		return
	end
	local now = RealTime()
	if stepName ~= nil then
		AddPending(pendingDetail, stepName, now - stepAt)
	end
	if allocParts then
		local kb = memoryKb()
		if stepName ~= nil then
			AddPendingKb(pendingDetailKb, stepName, stepKb, kb)
		end
		stepKb = kb
	end
	stepName, stepAt = name, now
end

-- Time spent inside one named helper, wherever it is called from. Like the parts, apart from the totals.
function Perf.Detail(name, seconds)
	local bot = GetBot()
	if bot == nil or bot._perf == nil or seconds == nil then
		return
	end
	bot._perf.detail = bot._perf.detail or {}
	bot._perf.detail[name] = (bot._perf.detail[name] or 0) + seconds
end

-- The helper runs under pcall so that one that raises an error is still timed and clears the flag (the item think
-- calls its gates under pcall: a gate failing on every think would otherwise leave every later helper untimed).
-- The error is raised again unchanged for the caller.
local function FinishDetail(name, startedAt, ok, ...)
	detailRunning = false
	Perf.Detail(name, RealTime() - startedAt)
	if not ok then
		error((...), 0)
	end
	return ...
end

-- Returns fn wrapped so its time shows under detail= (fn unchanged when nil or when RealTime is missing).
function Perf.WrapDetail(name, fn)
	if type(fn) ~= "function" or RealTime == nil then
		return fn
	end
	return function(...)
		if detailRunning then
			return fn(...)
		end
		detailRunning = true
		return FinishDetail(name, RealTime(), pcall(fn, ...))
	end
end

-- Replaces owner[key] with its Perf.WrapDetail version, once per table: bots/lib modules are shared by every bot
-- of a team, and the file that asks for the wrap runs once per bot.
local wrappedIn = setmetatable({}, { __mode = "k" })
function Perf.WrapDetailIn(owner, key, name)
	if type(owner) ~= "table" or type(owner[key]) ~= "function" then
		return
	end
	local done = wrappedIn[owner]
	if done == nil then
		done = {}
		wrappedIn[owner] = done
	end
	if done[key] then
		return
	end
	done[key] = true
	owner[key] = Perf.WrapDetail(name or key, owner[key])
end

-- Returns fn wrapped with timing (fn unchanged when nil or when RealTime is missing).
function Perf.Wrap(name, fn)
	if type(fn) ~= "function" or RealTime == nil then
		return fn
	end
	return function(...)
		if watchBefore ~= nil then
			watchBefore()
		end
		local kbBefore = memoryKb ~= nil and memoryKb() or nil
		if kbBefore ~= nil and lastEndKb ~= nil then
			PerfEngine.Between(kbBefore - lastEndKb)
		end
		-- A step started outside a timed call (nothing ended it) is dropped, not added to this call.
		stepName = nil
		lapKb, stepKb = kbBefore, kbBefore
		return Finish(name, RealTime(), kbBefore, fn(...))
	end
end

return Perf
