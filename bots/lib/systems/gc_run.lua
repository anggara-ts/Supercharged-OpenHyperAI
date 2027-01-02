-- A test switch that lets the script run the Lua collector (#543; maintainer, 2027-01-02: "run the facts round for
-- the script-run collector"). Off unless the settings hold Customize.Gc_Run: a test-only line in an exported copy's
-- bots/customize/general.lua, never committed. Headless games only: it is a facts round, not a fix.
--
-- Why: a tick that holds a collection costs 50 to 100% more than one without (docs/TICK_AND_PERFORMANCE.md), and no
-- setting of the engine's own pacing made ticks more even (pause, step multiplier: tested, none taken). What is left
-- is the script deciding when the collector works. This switch finds out what the bot VM allows and what it costs.
--
--   Customize.Gc_Run = {
--       radiant = {                                      -- this team's plan: one arm after the other, then again
--           { mode = "stock", secs = 75 },                -- the engine's own pacing, only watched
--           { mode = "hold", stop = 5, period = 50 },     -- stop for 5 s every 50 s, then hand back ("restart")
--           { mode = "step", n = 128, pause = 200 },      -- stopped; one step(n) a tick; a new cycle at pause %
--           { mode = "step", n = 128, restop = false },   -- the same without a stop after each step
--           { mode = "cycle", budget = 8, pause = 200 },  -- stopped; step(0) until 8 ms of the tick are used
--           { mode = "full", period = 50 },               -- the engine's pacing plus one "collect" every 50 s
--       },
--       dire = { ... },
--       ceiling = 200,                                    -- MB per team; above it the arm ends (default R.CEILING_MB)
--       from = 0,                                         -- game second the plan starts at
--   }
-- Each team has its own Lua state, so each has its own collector and its own plan.
--
--   [SHy-GCRUN] t= <side> init stop=<ok:returned> step= restart= lua= jit= mem=<kb> plan=<arms> total=<s> ceiling=<MB>
--   [SHy-GCRUN] t= <side> arm i=<running number> mode= <its values> secs= mem=<kb>
--   [SHy-GCRUN] t= <side> hold i= stop=<asked> secs=<game s> real=<s> kb0= kb1= rate=<kb per game s> drops= dropKb=
--               probe=<yes|no: the engine-call probe ran right after the stop, before kb0 was read>
--   [SHy-GCRUN] t= <side> catch i= stop= secs=<game s since the restart> ticks=<the team's ticks in them, see below>
--               maxAfter=<game s after the restart of the longest tick>
--   [SHy-GCRUN] t= <side> probe hero= calls= line=i/n list=<engine call>=<bytes a call>/<length of its answer>,...
--   [SHy-GCRUN] t= <side> cycle i= mode= first=<yes: the engine had begun it> ticks= steps= ms= longest=<ms of one
--               step> longestFreed=<kb> longestAt=<step number> second=<ms> over1=<steps of 1 ms and more>
--               sweepAt=<first step that freed memory> markMs=<ms before it> kb0= kb1= secs=<game s>
--   [SHy-GCRUN] t= <side> full i= ms= kb0= kb1= again=<ms of a second collect at once> kb2=
--   [SHy-GCRUN] t= <side> ceiling i= mode= mem= ceiling=            the collector is restarted, the arm only watches
--   [SHy-GCRUN] t= <side> arm-end i= mode= secs= frames= kbMin= kbMax= kbEnd= drops=<times memory fell between two of
--               our readings: a collection we did not run> dropKb= calls=<our collector calls> ms=<their sum>
--               mean= max= hist=<calls under 0.25/0.5/1/2/4/8/16 ms and above> freedKb= cycles= holds= ceiling=
--               ticks=<the arm's ticks> held=<those with the collector stopped by a hold>
-- A ticks= value is <ticks>/<mean ms>/<standard deviation>/<longest>/<of 8 ms and more>/<of 15 ms and more>: the
-- team's timed script time per tick (every Perf.Wrap call with one DotaTime() value), our collector calls included.
--   [SHy-GCRUN] t= <side> error ...                                 once; the collector is restarted, the switch is off
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")

local R = {}
R.ARM_SECS = 150
R.STOCK_SECS = 75
R.CEILING_MB = 200
-- Seconds into a hold's or a full collect's period before it happens: the collector settles after the arm starts.
R.LEAD = 10
R.PROBE_CALLS = 200
-- A fall of Lua memory between two of our readings counts as a collection from this size (kb). A table that shrinks
-- frees memory without the collector, in smaller pieces.
R.DROP_KB = 1
R.BUCKETS = { 0.25, 0.5, 1, 2, 4, 8, 16 }
R.STEP_CAP = 500000
-- Game seconds after a hold's restart whose ticks are reported as the catching up.
R.CATCH_SECS = 30

-- The shared helpers, for the probe (loaded long before the first probe runs).
local function Helpers()
	return require(GetScriptDirectory() .. "/lib/func_utils")
end

local enemyId = nil
local function EnemyId()
	if enemyId == nil then
		enemyId = GetTeamPlayers(GetOpposingTeam())[1]
	end
	return enemyId
end

-- What one engine call allocates: the name, and the call (it gets the bot and the bot's location, read once).
-- The Fu.* entries are shared helpers that hand back a new list: what a caller pays on top of the engine's list. Read with the collector stopped, so nothing is freed
-- between the two memory readings. The two projectile lists are left out on purpose: the tracking one leaks in the
-- engine (docs/TICK_AND_PERFORMANCE.md), and a probe must not add to it.
R.PROBES = {
	{
		"empty",
		function() end,
	},
	{
		"table",
		function()
			return {}
		end,
	},
	{
		"DotaTime",
		function()
			return DotaTime()
		end,
	},
	{
		"GetLocation",
		function(bot)
			return bot:GetLocation()
		end,
	},
	{
		"GetHealth",
		function(bot)
			return bot:GetHealth()
		end,
	},
	{
		"GetUnitName",
		function(bot)
			return bot:GetUnitName()
		end,
	},
	{
		"GetActiveMode",
		function(bot)
			return bot:GetActiveMode()
		end,
	},
	{
		"HasModifier",
		function(bot)
			return bot:HasModifier("modifier_stunned")
		end,
	},
	{
		"GetAttackTarget",
		function(bot)
			return bot:GetAttackTarget()
		end,
	},
	{
		"GetAbilityInSlot",
		function(bot)
			return bot:GetAbilityInSlot(0)
		end,
	},
	{
		"GetItemInSlot",
		function(bot)
			return bot:GetItemInSlot(0)
		end,
	},
	{
		"GetTeamMember",
		function()
			return GetTeamMember(1)
		end,
	},
	{
		"GetUnitToUnitDistance",
		function(bot)
			return GetUnitToUnitDistance(bot, bot)
		end,
	},
	{
		"GetLaneFrontLocation",
		function()
			return GetLaneFrontLocation(GetTeam(), LANE_MID, 0)
		end,
	},
	{
		"GetTeamPlayers",
		function()
			return GetTeamPlayers(GetTeam())
		end,
	},
	{
		"GetNearbyHeroes.enemy",
		function(bot)
			return bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
		end,
	},
	{
		"GetNearbyHeroes.ally",
		function(bot)
			return bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
		end,
	},
	{
		"GetNearbyLaneCreeps",
		function(bot)
			return bot:GetNearbyLaneCreeps(1600, true)
		end,
	},
	{
		"GetNearbyCreeps",
		function(bot)
			return bot:GetNearbyCreeps(1600, true)
		end,
	},
	{
		"GetNearbyTowers",
		function(bot)
			return bot:GetNearbyTowers(1600, true)
		end,
	},
	{
		"GetNearbyTrees",
		function(bot)
			return bot:GetNearbyTrees(600)
		end,
	},
	{
		"GetUnitList.alliedHeroes",
		function()
			return GetUnitList(UNIT_LIST_ALLIED_HEROES)
		end,
	},
	{
		"GetUnitList.allies",
		function()
			return GetUnitList(UNIT_LIST_ALLIES)
		end,
	},
	{
		"GetUnitList.enemies",
		function()
			return GetUnitList(UNIT_LIST_ENEMIES)
		end,
	},
	{
		"GetHeroLastSeenInfo",
		function()
			return GetHeroLastSeenInfo(EnemyId())
		end,
	},
	{
		"GetTower",
		function()
			return GetTower(GetTeam(), TOWER_MID_1)
		end,
	},
	{
		"Vector",
		function()
			return Vector(0, 0, 0)
		end,
	},
	{
		"Fu.GetNearbyHeroes.enemy",
		function(bot)
			return Helpers().GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
		end,
	},
	{
		"Fu.GetAlliesNearLoc",
		function(_, spot)
			return Helpers().GetAlliesNearLoc(spot, 1600)
		end,
	},
	{
		"Fu.GetEnemiesNearLoc",
		function(_, spot)
			return Helpers().GetEnemiesNearLoc(spot, 1600)
		end,
	},
	{
		"Fu.GetLastSeenEnemiesNearLoc",
		function(_, spot)
			return Helpers().GetLastSeenEnemiesNearLoc(spot, 1600)
		end,
	},
	{
		"GetAvoidanceZones",
		function()
			return GetAvoidanceZones()
		end,
	},
}

local state = nil -- nil: not looked yet; false: off; a table while the team's plan runs
local MODES = {}

local watching = false
local tickAt, tickMs = nil, 0

function R.Reset()
	state = nil
	tickAt, tickMs = nil, 0
	if watching then
		watching = false
		Perf.Watch(nil, nil)
	end
end

local function NewBucket()
	return { n = 0, ms = 0, sq = 0, max = 0, maxAt = 0, over8 = 0, over15 = 0 }
end

local function Add(bucket, ms, at)
	bucket.n = bucket.n + 1
	bucket.ms = bucket.ms + ms
	bucket.sq = bucket.sq + ms * ms
	if ms > bucket.max then
		bucket.max, bucket.maxAt = ms, at
	end
	if ms >= 8 then
		bucket.over8 = bucket.over8 + 1
	end
	if ms >= 15 then
		bucket.over15 = bucket.over15 + 1
	end
end

local function BucketText(bucket)
	local mean = bucket.n > 0 and bucket.ms / bucket.n or 0
	local variance = bucket.n > 0 and bucket.sq / bucket.n - mean * mean or 0
	return string.format(
		"%d/%.2f/%.2f/%.2f/%d/%d",
		bucket.n,
		mean,
		math.sqrt(math.max(variance, 0)),
		bucket.max,
		bucket.over8,
		bucket.over15
	)
end

-- Every timed call of the team ends here (Perf.Watch): its time is added to the tick it belongs to, and a finished
-- tick goes to the arm, to the hold that has the collector stopped and to the catching up after one.
function R.Timed(seconds)
	if type(state) ~= "table" then
		return
	end
	local now = DotaTime()
	if now ~= tickAt then
		local s = state.s
		if tickAt ~= nil and s ~= nil then
			Add(s.all, tickMs, tickAt)
			if s.hold ~= nil then
				Add(s.held, tickMs, tickAt)
			end
			if s.catch ~= nil then
				Add(s.catch.bucket, tickMs, tickAt)
			end
		end
		tickAt, tickMs = now, 0
	end
	tickMs = tickMs + seconds * 1000
end

local function After(seconds)
	R.Timed(seconds)
end

local function Kb()
	return collectgarbage("count")
end

local function Print(text, ...)
	local ok, line = pcall(string.format, "[SHy-GCRUN] t=%.0f %s " .. text, DotaTime(), state.side, ...)
	pcall(print, ok and line or "[SHy-GCRUN] format-error=" .. tostring(line))
end

-- The team's plan with every arm's length filled in, its side, the ceiling (MB) and the start; nil when the switch
-- is off for the team.
function R.Config()
	if CustomLoader == nil or CustomLoader.Enable == false then
		return nil
	end
	local all = CustomLoader.Gc_Run
	if type(all) ~= "table" then
		return nil
	end
	local side = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	if type(all[side]) ~= "table" then
		return nil
	end
	local plan = {}
	for _, entry in ipairs(all[side]) do
		if type(entry) == "table" and (entry.mode == "stock" or MODES[entry.mode] ~= nil) then
			local arm = {}
			for key, value in pairs(entry) do
				arm[key] = value
			end
			if type(arm.secs) ~= "number" or arm.secs <= 0 then
				arm.secs = arm.mode == "stock" and R.STOCK_SECS or R.ARM_SECS
			end
			plan[#plan + 1] = arm
		end
	end
	if #plan == 0 then
		return nil
	end
	local ceiling = type(all.ceiling) == "number" and all.ceiling > 0 and all.ceiling or R.CEILING_MB
	local from = type(all.from) == "number" and all.from or 0
	return plan, side, ceiling, from
end

local function Stop()
	collectgarbage("stop")
end

local function Restart()
	collectgarbage("restart")
end

local function Shown(ok, value)
	return (ok and "ok" or "refused") .. ":" .. tostring(value)
end

-- Are the three calls taken at all? Returns false when one is refused: the plan then does not run.
local function Init()
	local okStop, stopped = pcall(collectgarbage, "stop")
	local okStep, stepped = pcall(collectgarbage, "step", 0)
	local okRestart, restarted = pcall(collectgarbage, "restart")
	local jitText = "none"
	if type(jit) == "table" then
		local okStatus, on = pcall(jit.status)
		jitText = tostring(jit.version) .. "/" .. (okStatus and tostring(on) or "?")
	end
	Print(
		"init stop=%s step=%s restart=%s lua=%s jit=%s mem=%.0f plan=%d total=%ds ceiling=%dMB",
		Shown(okStop, stopped),
		Shown(okStep, stepped),
		Shown(okRestart, restarted),
		tostring(_VERSION),
		string.gsub(jitText, " ", "_"),
		Kb(),
		#state.plan,
		state.total,
		state.ceilingKb / 1024
	)
	return okStop and okStep and okRestart
end

-- The arm of the plan at this game second: its running number, the arm, when it started and when it ends.
local function Schedule(now)
	local since = now - state.from
	if since < 0 then
		return 0, nil, 0, 0
	end
	local round = math.floor(since / state.total)
	local at = since - round * state.total
	local passed = 0
	for i, entry in ipairs(state.plan) do
		if at < passed + entry.secs then
			local startsAt = state.from + round * state.total + passed
			return round * #state.plan + i, entry, startsAt, startsAt + entry.secs
		end
		passed = passed + entry.secs
	end
	return 0, nil, 0, 0
end

local function Params(entry)
	local parts = {}
	for _, key in ipairs({ "stop", "period", "n", "restop", "budget", "grain", "pause" }) do
		if entry[key] ~= nil then
			parts[#parts + 1] = key .. "=" .. tostring(entry[key])
		end
	end
	return #parts > 0 and table.concat(parts, " ") or "-"
end

-- One of our collector calls (or one tick's worth of them): its time and what it freed.
local function Note(s, ms, freedKb)
	s.calls = s.calls + 1
	s.ms = s.ms + ms
	if ms > s.maxMs then
		s.maxMs = ms
	end
	if freedKb > 0 then
		s.freedKb = s.freedKb + freedKb
	end
	local slot = #R.BUCKETS + 1
	for i, limit in ipairs(R.BUCKETS) do
		if ms < limit then
			slot = i
			break
		end
	end
	s.hist[slot] = s.hist[slot] + 1
end

local function NewCycle(s, now, kb)
	return {
		first = s.cycles == 0,
		t0 = now,
		kb0 = kb,
		ticks = 0,
		steps = 0,
		ms = 0,
		longest = 0,
		longestFreed = 0,
		longestAt = 0,
		second = 0,
		over1 = 0,
		sweepAt = nil,
		markMs = nil,
	}
end

-- One step of a cycle we run: the longest one, the second longest, and the first that freed memory.
local function StepNote(c, ms, freedKb)
	c.steps = c.steps + 1
	if c.sweepAt == nil and freedKb > R.DROP_KB then
		c.sweepAt, c.markMs = c.steps, c.ms
	end
	c.ms = c.ms + ms
	if ms > c.longest then
		c.second = c.longest
		c.longest, c.longestFreed, c.longestAt = ms, freedKb, c.steps
	elseif ms > c.second then
		c.second = ms
	end
	if ms >= 1 then
		c.over1 = c.over1 + 1
	end
end

local function EndCycle(entry, s, now, kbAfter)
	local c = s.cyc
	s.cyc = nil
	s.cycles = s.cycles + 1
	Print(
		"cycle i=%d mode=%s first=%s ticks=%d steps=%d ms=%.2f longest=%.3f longestFreed=%.0f longestAt=%d second=%.3f"
			.. " over1=%d sweepAt=%s markMs=%s kb0=%.0f kb1=%.0f secs=%.1f",
		state.armNo,
		entry.mode,
		c.first and "yes" or "no",
		c.ticks,
		c.steps,
		c.ms,
		c.longest,
		c.longestFreed,
		c.longestAt,
		c.second,
		c.over1,
		c.sweepAt ~= nil and tostring(c.sweepAt) or "-",
		c.markMs ~= nil and string.format("%.2f", c.markMs) or "-",
		c.kb0,
		kbAfter,
		now - c.t0
	)
	-- The engine starts a new cycle when memory reaches pause % of what the last one left; so do we.
	if entry.restop ~= false and type(entry.pause) == "number" then
		s.waiting = true
		s.targetKb = kbAfter * entry.pause / 100
	end
end

local function Waits(s, kb)
	if s.waiting then
		if kb < s.targetKb then
			return true
		end
		s.waiting = false
	end
	return false
end

-- The engine calls, PROBE_CALLS times each, with the memory read before and after.
local function Probe()
	local bot = GetBot()
	local spot = bot:GetLocation()
	local found = {}
	for _, probe in ipairs(R.PROBES) do
		local name, call = probe[1], probe[2]
		local okFirst, answer = pcall(call, bot, spot)
		local text = "err"
		if okFirst then
			local before = Kb()
			for _ = 1, R.PROBE_CALLS do
				call(bot, spot)
			end
			local bytes = (Kb() - before) * 1024 / R.PROBE_CALLS
			text = string.format("%.0f/%s", bytes, type(answer) == "table" and tostring(#answer) or "-")
		end
		found[#found + 1] = name .. "=" .. text
	end
	local PER_LINE = 9
	local lineCount = math.ceil(#found / PER_LINE)
	for i = 1, lineCount do
		local from = (i - 1) * PER_LINE + 1
		Print(
			"probe hero=%s calls=%d line=%d/%d list=%s",
			string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""),
			R.PROBE_CALLS,
			i,
			lineCount,
			table.concat(found, ",", from, math.min(#found, from + PER_LINE - 1))
		)
	end
end

-- The ticks since a hold's restart: what handing the collector back cost.
local function EndCatch(s, now)
	local c = s.catch
	if c == nil then
		return
	end
	s.catch = nil
	Print(
		"catch i=%d stop=%s secs=%.1f ticks=%s maxAfter=%.1f",
		state.armNo,
		tostring(c.stop),
		now - c.t0,
		BucketText(c.bucket),
		c.bucket.maxAt - c.t0
	)
end

-- Stop for entry.stop seconds once per period, then hand back to the engine. Memory should rise in a line and no
-- reading should be lower than the one before it.
MODES.hold = function(entry, s, now, kb)
	local stop = entry.stop or 5
	local h = s.hold
	if h == nil then
		local phase = (now - state.armStart) % (entry.period or 50)
		local fresh = s.holdAt == nil or now - s.holdAt > stop + 1
		if fresh and phase >= R.LEAD and phase < R.LEAD + 1 and now + stop < state.armEnd then
			EndCatch(s, now)
			Stop()
			-- The engine-call probe needs the collector stopped; it runs before kb0 is read, so the rise and the
			-- catching up are the game's own.
			local probes = not s.probed
			if probes then
				s.probed = true
				Probe()
			end
			s.holdAt = now
			s.hold = {
				t0 = now,
				real0 = RealTime(),
				kb0 = Kb(),
				drops0 = s.drops,
				dropKb0 = s.dropKb,
				probes = probes,
			}
		elseif s.catch ~= nil and now - s.catch.t0 >= R.CATCH_SECS then
			EndCatch(s, now)
		end
		return
	end
	if now - h.t0 < stop then
		return
	end
	local secs = now - h.t0
	Print(
		"hold i=%d stop=%s secs=%.2f real=%.2f kb0=%.0f kb1=%.0f rate=%.0f drops=%d dropKb=%.0f probe=%s",
		state.armNo,
		tostring(stop),
		secs,
		RealTime() - h.real0,
		h.kb0,
		kb,
		(kb - h.kb0) / secs,
		s.drops - h.drops0,
		s.dropKb - h.dropKb0,
		h.probes and "yes" or "no"
	)
	Restart()
	s.hold = nil
	s.holds = s.holds + 1
	s.catch = { t0 = now, stop = stop, bucket = NewBucket() }
end

-- One step(n) a tick. With restop (the default) the collector is stopped again after it, and a new cycle starts
-- only at pause % of what the last one left. Without it: does the engine collect by itself again after our step?
MODES.step = function(entry, s, now, kb)
	local restop = entry.restop ~= false
	if restop and Waits(s, kb) then
		return
	end
	local c = s.cyc or NewCycle(s, now, kb)
	s.cyc = c
	local t0 = RealTime()
	local done = collectgarbage("step", entry.n or 0)
	local ms = (RealTime() - t0) * 1000
	local after = Kb()
	if restop then
		Stop()
	end
	Note(s, ms, kb - after)
	c.ticks = c.ticks + 1
	StepNote(c, ms, kb - after)
	if done == true then
		EndCycle(entry, s, now, after)
	end
end

-- A whole cycle in the smallest steps the collector has, as many as fit into entry.budget ms of a tick. The longest
-- single step is the part of a cycle that cannot be split.
MODES.cycle = function(entry, s, now, kb)
	if Waits(s, kb) then
		return
	end
	local c = s.cyc or NewCycle(s, now, kb)
	s.cyc = c
	local budget = (entry.budget or 8) / 1000
	local grain = entry.grain or 0
	local t0 = RealTime()
	local prev, before = t0, kb
	local done = false
	local steps = 0
	repeat
		done = collectgarbage("step", grain)
		local t = RealTime()
		local after = collectgarbage("count")
		StepNote(c, (t - prev) * 1000, before - after)
		prev, before = t, after
		steps = steps + 1
	until done == true or prev - t0 >= budget or steps >= R.STEP_CAP
	Stop()
	Note(s, (prev - t0) * 1000, kb - before)
	c.ticks = c.ticks + 1
	if done == true then
		EndCycle(entry, s, now, before)
	end
end

-- The engine's own pacing, plus one whole collection in one call per period, and a second one right after it: the
-- first is what a cycle costs in one piece, the second what it costs when there is nothing left to free.
MODES.full = function(entry, s, now, kb)
	local phase = (now - state.armStart) % (entry.period or 50)
	local fresh = s.fullAt == nil or now - s.fullAt > 2
	if not (fresh and phase >= R.LEAD and phase < R.LEAD + 1) then
		return
	end
	s.fullAt = now
	local t0 = RealTime()
	collectgarbage("collect")
	local t1 = RealTime()
	local after = Kb()
	collectgarbage("collect")
	local t2 = RealTime()
	local again = Kb()
	Print(
		"full i=%d ms=%.2f kb0=%.0f kb1=%.0f again=%.2f kb2=%.0f",
		state.armNo,
		(t1 - t0) * 1000,
		kb,
		after,
		(t2 - t1) * 1000,
		again
	)
	Note(s, (t2 - t0) * 1000, kb - again)
	s.holds = s.holds + 1
end

local function EndArm(now, kb)
	local s, entry = state.s, state.arm
	if s == nil or entry == nil then
		return
	end
	if entry.mode ~= "stock" then
		Restart()
	end
	EndCatch(s, now)
	Print(
		"arm-end i=%d mode=%s %s secs=%.0f frames=%d kbMin=%.0f kbMax=%.0f kbEnd=%.0f drops=%d dropKb=%.0f calls=%d"
			.. " ms=%.1f mean=%.3f max=%.2f hist=%s freedKb=%.0f cycles=%d holds=%d ceiling=%s ticks=%s held=%s",
		state.armNo,
		entry.mode,
		Params(entry),
		now - state.armStart,
		s.frames,
		s.kbMin,
		s.kbMax,
		kb,
		s.drops,
		s.dropKb,
		s.calls,
		s.ms,
		s.calls > 0 and s.ms / s.calls or 0,
		s.maxMs,
		table.concat(s.hist, "/"),
		s.freedKb,
		s.cycles,
		s.holds,
		s.ceiling and "yes" or "no",
		BucketText(s.all),
		BucketText(s.held)
	)
end

local function BeginArm(armNo, entry, startsAt, endsAt, kb)
	state.armNo, state.arm, state.armStart, state.armEnd = armNo, entry, startsAt, endsAt
	state.s = nil
	if entry == nil then
		return
	end
	local hist = {}
	for i = 1, #R.BUCKETS + 1 do
		hist[i] = 0
	end
	state.s = {
		frames = 0,
		kbMin = kb,
		kbMax = kb,
		drops = 0,
		dropKb = 0,
		calls = 0,
		ms = 0,
		maxMs = 0,
		hist = hist,
		freedKb = 0,
		cycles = 0,
		holds = 0,
		ceiling = false,
		waiting = false,
		all = NewBucket(),
		held = NewBucket(),
	}
	Print("arm i=%d mode=%s %s secs=%d mem=%.0f", armNo, entry.mode, Params(entry), entry.secs, kb)
	if entry.mode == "step" or entry.mode == "cycle" then
		Stop()
	end
end

local function Body()
	local now = DotaTime()
	if state == nil then
		local plan, side, ceiling, from = R.Config()
		if plan == nil then
			state = false
			return
		end
		local total = 0
		for _, entry in ipairs(plan) do
			total = total + entry.secs
		end
		state = { plan = plan, side = side, ceilingKb = ceiling * 1024, from = from, total = total, armNo = 0 }
		if not Init() then
			state = false
			return
		end
		watching = true
		Perf.Watch(nil, After)
	end
	local kb = Kb()
	local s = state.s
	if s ~= nil and state.lastKb ~= nil and kb < state.lastKb - R.DROP_KB then
		s.drops = s.drops + 1
		s.dropKb = s.dropKb + state.lastKb - kb
	end
	local armNo, entry, startsAt, endsAt = Schedule(now)
	if armNo ~= state.armNo then
		EndArm(now, kb)
		BeginArm(armNo, entry, startsAt, endsAt, kb)
		s = state.s
	end
	if s ~= nil then
		if kb < s.kbMin then
			s.kbMin = kb
		end
		if kb > s.kbMax then
			s.kbMax = kb
		end
		-- The ceiling is checked on every call and before any stepping: it must not depend on the code under test.
		if entry.mode ~= "stock" and not s.ceiling and kb > state.ceilingKb then
			Restart()
			s.ceiling = true
			Print(
				"ceiling i=%d mode=%s mem=%.0f ceiling=%.0f",
				state.armNo,
				entry.mode,
				kb / 1024,
				state.ceilingKb / 1024
			)
		end
		local frame = GameTime()
		if frame ~= state.frame then
			state.frame = frame
			s.frames = s.frames + 1
			local act = MODES[entry.mode]
			if act ~= nil and not s.ceiling then
				act(entry, s, now, kb)
			end
		end
	end
	state.lastKb = Kb()
end

-- Every bot's item think calls this; with the switch off it returns at once. An error ends the switch for the game
-- and hands the collector back to the engine.
function R.Tick()
	if state == false then
		return
	end
	local ok, problem = pcall(Body)
	if not ok then
		pcall(collectgarbage, "restart")
		if watching then
			watching = false
			pcall(Perf.Watch, nil, nil)
		end
		local side = type(state) == "table" and state.side or "?"
		pcall(print, string.format("[SHy-GCRUN] t=%.0f %s error %s", DotaTime(), side, tostring(problem)))
		state = false
	end
end

return R
