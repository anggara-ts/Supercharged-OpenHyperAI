-- One server tick at a time (#543): how evenly a team's script time falls over the ticks, and what the dear ticks hold.
-- Game 356 (ten of our bots, the heroes of a game with Valve's bots): at the same median our tick frames were more
-- uneven (standard deviation 2.9 against 2.3 ms of CPU time; 5.3% against 1.9% of them 5 ms or more above the median).
-- [SHy-PERFSEC] sums a game second and [SHy-PERFSUM] five minutes, so neither shows a single tick. The engine asks a
-- bot's modes for their desires about 3.2 times a second, all modes of one bot on one tick, and the item think's heavy
-- part waits two ticks in three while a bot is calm: both are lumps, and ticks that carry several of them are the
-- candidates for the uneven frames. This probe keeps, per team (one Lua state per team) and per tick (all timed calls
-- with one DotaTime() value):
--   ms       the team's timed script time in that tick (every Perf.Wrap call)
--   rounds   bots whose modes were asked for a desire in that tick (a call whose name ends in GetDesire)
--   heavy    bots whose item think ran its heavy part in that tick (ability_item_usage_generic.lua stamps
--            bot._heavyThinkRanAt; see Usage.NoteHeavyThink)
--   gc       whether a timed call of that tick ended with less Lua memory than it started with (a collection ran)
-- Lines, both from the last bot of the team to be timed when the window or the second ends:
-- [SHy-PERFTICK] t= <hero> team= window span=<game s> frames=<ticks> ms=<mean per tick> sd=<its standard deviation>
--   desireMs=<mean per tick inside GetDesire calls> gc=<ticks with a collection>/<their mean ms>
--   over4= over8=<ticks of 4 / 8 ms and more>/<their mean ms>/<mean rounds>/<mean heavy>/<of them with a collection>
--   cells=<rounds>.<heavy>:<ticks>:<mean ms>,...   every pair that occurred; counts above 5 are kept as 5
--   every WINDOW game seconds.
-- [SHy-PERFTICK] t= <hero> team= sample sec=<game second> n=<ticks> at=<ms into the second> ms= rounds= heavy= gc=
--   one value per tick of every SAMPLE_EVERY-th game second. Both teams print the same seconds with the same at=
--   values, so the two teams' script time can be added up tick by tick.
-- `node tools/perf-ticks.js <log>` reads them. Installed only while the [SHy-*] console lines are on
-- (global_overrides.lua DebugLogOn), so a Workshop copy pays one test per timed call and nothing else.
local PerfTick = { active = false }

PerfTick.WINDOW = 300 -- game seconds per window line
PerfTick.SAMPLE_EVERY = 15 -- every such game second is printed tick by tick
PerfTick.MAX = 5 -- rounds and heavy counts above it are kept as this (a team has five bots; clones think too)
PerfTick.OVER = { 4, 8 } -- ms: the ticks at or above each are described in over<N>=

local isDesire = {} -- timed name -> whether it is a GetDesire
local tickAt = nil -- DotaTime() of the tick being summed
local tickSeconds, tickDesire, tickRounds, tickHeavy, tickSwept = 0, 0, 0, 0, false
local window = nil
local sample = { sec = nil, at = {}, ms = {}, rounds = {}, heavy = {}, gc = {} }

function PerfTick.Install()
	PerfTick.active = true
	return true
end

local function NewWindow(now)
	local over = {}
	for i = 1, #PerfTick.OVER do
		over[i] = { n = 0, ms = 0, rounds = 0, heavy = 0, gc = 0 }
	end
	return { since = now, frames = 0, sum = 0, sumSq = 0, desire = 0, gcN = 0, gcMs = 0, over = over, n = {}, ms = {} }
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function Mean(sum, n)
	return n > 0 and sum / n or 0
end

-- The window line. Pure apart from reading `window`: tests read it.
function PerfTick.FormatWindow(now, heroName, team)
	local w = window
	local mean = Mean(w.sum, w.frames)
	local variance = w.frames > 0 and math.max(0, w.sumSq / w.frames - mean * mean) or 0
	local overs = {}
	for i = 1, #PerfTick.OVER do
		local o = w.over[i]
		overs[i] = string.format(
			"over%d=%d/%.2f/%.2f/%.2f/%d",
			PerfTick.OVER[i],
			o.n,
			Mean(o.ms, o.n),
			Mean(o.rounds, o.n),
			Mean(o.heavy, o.n),
			o.gc
		)
	end
	local cells = {}
	local side = PerfTick.MAX + 1
	for rounds = 0, PerfTick.MAX do
		for heavy = 0, PerfTick.MAX do
			local cell = rounds * side + heavy + 1
			local count = w.n[cell]
			if count ~= nil then
				cells[#cells + 1] = string.format("%d.%d:%d:%.2f", rounds, heavy, count, w.ms[cell] / count)
			end
		end
	end
	return string.format(
		"[SHy-PERFTICK] t=%.0f %s team=%d window span=%.0f frames=%d ms=%.3f sd=%.3f desireMs=%.3f gc=%d/%.2f %s cells=%s",
		now,
		heroName,
		team,
		now - w.since,
		w.frames,
		mean,
		math.sqrt(variance),
		Mean(w.desire, w.frames),
		w.gcN,
		Mean(w.gcMs, w.gcN),
		table.concat(overs, " "),
		#cells > 0 and table.concat(cells, ",") or "-"
	)
end

-- The sample line of the second kept in `sample`. Pure apart from reading it: tests read it.
function PerfTick.FormatSample(now, heroName, team)
	local function join(list, format)
		local out = {}
		for i = 1, #list do
			out[i] = string.format(format, list[i])
		end
		return table.concat(out, ",")
	end
	return string.format(
		"[SHy-PERFTICK] t=%.0f %s team=%d sample sec=%d n=%d at=%s ms=%s rounds=%s heavy=%s gc=%s",
		now,
		heroName,
		team,
		sample.sec,
		#sample.at,
		join(sample.at, "%d"),
		join(sample.ms, "%.2f"),
		join(sample.rounds, "%d"),
		join(sample.heavy, "%d"),
		join(sample.gc, "%d")
	)
end

-- Ends the tick that was being summed. Returns true when a line was printed (Lua memory moved).
local function CloseTick(now, bot)
	local printed = false
	local ms = tickSeconds * 1000
	local w = window
	w.frames = w.frames + 1
	w.sum = w.sum + ms
	w.sumSq = w.sumSq + ms * ms
	w.desire = w.desire + tickDesire * 1000
	if tickSwept then
		w.gcN = w.gcN + 1
		w.gcMs = w.gcMs + ms
	end
	for i = 1, #PerfTick.OVER do
		if ms >= PerfTick.OVER[i] then
			local o = w.over[i]
			o.n = o.n + 1
			o.ms = o.ms + ms
			o.rounds = o.rounds + tickRounds
			o.heavy = o.heavy + tickHeavy
			if tickSwept then
				o.gc = o.gc + 1
			end
		end
	end
	local cell = math.min(tickRounds, PerfTick.MAX) * (PerfTick.MAX + 1) + math.min(tickHeavy, PerfTick.MAX) + 1
	w.n[cell] = (w.n[cell] or 0) + 1
	w.ms[cell] = (w.ms[cell] or 0) + ms

	-- The tick by tick sample: the ticks of one game second in SAMPLE_EVERY, printed when the second is over.
	local sec = math.floor(tickAt)
	if sample.sec ~= nil and sec ~= sample.sec then
		if #sample.at > 0 then
			pcall(function()
				print(PerfTick.FormatSample(now, ShortName(bot), GetTeam()))
			end)
			printed = true
		end
		sample = { sec = nil, at = {}, ms = {}, rounds = {}, heavy = {}, gc = {} }
	end
	if sec % PerfTick.SAMPLE_EVERY == 0 then
		sample.sec = sec
		local i = #sample.at + 1
		sample.at[i] = math.floor((tickAt - sec) * 1000 + 0.5)
		sample.ms[i] = ms
		sample.rounds[i] = tickRounds
		sample.heavy[i] = tickHeavy
		sample.gc[i] = tickSwept and 1 or 0
	end

	if now - w.since >= PerfTick.WINDOW then
		pcall(function()
			print(PerfTick.FormatWindow(now, ShortName(bot), GetTeam()))
		end)
		window = NewWindow(now)
		printed = true
	end
	return printed
end

-- Called from every timed call (perf.lua Record) with DotaTime(), the call's name and seconds and whether a collection
-- ran inside it. Returns true when it printed a line (so Lua memory moved outside the timed call).
function PerfTick.Add(now, name, seconds, swept, bot)
	if not PerfTick.active then
		return false
	end
	local printed = false
	if now ~= tickAt then
		-- The clock steps back when the pre-game starts: the window starts again, the open tick is dropped.
		if window == nil or now < window.since then
			window = NewWindow(now)
			sample = { sec = nil, at = {}, ms = {}, rounds = {}, heavy = {}, gc = {} }
		elseif tickAt ~= nil then
			printed = CloseTick(now, bot)
		end
		tickAt = now
		tickSeconds, tickDesire, tickRounds, tickHeavy, tickSwept = 0, 0, 0, 0, false
	end
	tickSeconds = tickSeconds + seconds
	if swept then
		tickSwept = true
	end
	local desire = isDesire[name]
	if desire == nil then
		desire = string.sub(name, -9) == "GetDesire"
		isDesire[name] = desire
	end
	if desire then
		tickDesire = tickDesire + seconds
		if bot._perfTickRoundAt ~= now then
			bot._perfTickRoundAt = now
			tickRounds = tickRounds + 1
		end
	elseif name == "ItemUsageThink" and bot._heavyThinkRanAt == now then
		tickHeavy = tickHeavy + 1
	end
	return printed
end

return PerfTick
