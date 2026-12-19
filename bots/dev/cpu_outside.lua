-- Where does the CPU go that our timers do not see? (#486, #52). A development-only diagnostic: no decision changes,
-- never in a Workshop copy (bots/dev/), required only by the measurement PR that adds it.
--
-- Why: in games 202-205 the CPU per frame (CapFrameX) climbs from about 17 ms to 25-28 ms and the FPS halves, while
-- our timed script time ([SHy-PERFSUM]), the orders per second (#489) and the log lines per second all stay flat. Valve's
-- default bots on the same PC stay at about 16 ms for 42 minutes. So something our bots cause grows outside the Lua
-- timers. This module reads three candidates from the same timed calls (Perf.Watch, the hook the A/B harness uses):
--
-- [SHy-CPU] once per WINDOW game seconds per team (one Lua state per team, docs/BOT_API_RUNTIME.md):
--   frames=     game frames in the window that ran at least one of this team's timed calls
--   tickMs=     average wall time from one frame's first timed call to the next frame's (about 33 when the server
--               keeps its 30 ticks a second); tickMax= the longest; late= frames whose tick took over LATE_MS
--   spanMs=     average wall time from a frame's first timed call to its last (this team's bots)
--   timedMs=    average of our timed time in a frame (what [SHy-PERF] counts)
--   betweenMs=  spanMs - timedMs: engine work between this team's bot calls within the frame (Valve's own bot code
--               per bot, the engine side of our calls' setup, and the other team's calls if they interleave)
--   outFreedKb= Lua memory freed outside our timed calls per game second (a collection the game runs between calls);
--   outAllocKb= Lua memory allocated outside our timed calls per game second (untimed entry points, callbacks)
--   kb=         Lua memory of this state now
-- [SHy-UNITS] once per UNITS_WINDOW game seconds per team: units this team can see, by list, plus the dropped items,
--   the linear projectiles and the avoidance zones. A count that climbs with the CPU names the suspect.
--
-- [SHy-CPUGAP] once per GAP_WINDOW game seconds per team (game 206 follow-up): the time between two of this team's
--   timed calls in one frame, summed by the pair of calls around it (prev>next; a leading + when the bot changed
--   between them, so the gap holds the engine's work for a bot). gapMs= all gaps per frame, botGapMs= the + gaps,
--   top= the largest pairs as pair=ms per frame/calls per frame. Game 206: Dire's window wrapped Radiant's (Dire span
--   = Radiant span + Dire timed + 0.6 ms on all 108 pairs), so one large Dire gap is Radiant's turn.
-- Test load (game 206 follow-up): is a millisecond of bot work per server tick a millisecond of frame time? Radiant's
--   state burns BURN_MS of busy Lua at its first timed call of each frame in every odd game minute from 1:00
--   (burn=on), none in the even ones. Compare the CapFrameX frame time of the on and off minutes: the same-thread
--   reading of game 206 predicts about 0.9 ms of frame time per ms burnt. [SHy-CPU] burn=on|off marks each switch,
--   and the [SHy-CPU] window line ends with burnMs= (the burn per frame, which is in neither spanMs nor timedMs).
--
-- Cost: two RealTime(), one GameTime(), one GetBot() and two collectgarbage("count") per timed call, plus the lists
-- once a minute, plus the burn.
local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")

local CpuOutside = {}

CpuOutside.WINDOW = 30
CpuOutside.UNITS_WINDOW = 60
CpuOutside.LATE_MS = 40
CpuOutside.GAP_WINDOW = 60
CpuOutside.GAP_TOP = 8
CpuOutside.BURN_MS = 3
CpuOutside.BURN_PERIOD = 60

-- Is the test load on at game time `now` for `team`? Radiant only, odd periods from BURN_PERIOD on.
function CpuOutside.BurnOn(now, team)
	if team ~= TEAM_RADIANT or now == nil or now < CpuOutside.BURN_PERIOD then
		return false
	end
	return math.floor(now / CpuOutside.BURN_PERIOD) % 2 == 1
end

local function readKb()
	return collectgarbage("count")
end

-- Window totals.
local W = nil
local function newWindow(now)
	return {
		since = now,
		frames = 0,
		ticks = 0,
		tickSum = 0,
		tickMax = 0,
		late = 0,
		spanSum = 0,
		timedSum = 0,
		freedKb = 0,
		allocKb = 0,
		burnSum = 0,
	}
end

-- Gap totals: pair -> { ms = seconds summed, n = gaps }.
local G = nil
local function newGaps(now)
	return { since = now, frames = 0, pairs = {} }
end

local lastName, lastBot = nil, nil
local burnState = nil

-- The frame that is running.
local frameGt, frameFirst, frameLast, frameTimed = nil, nil, nil, 0
local lastEndKb = nil
local unitsNextAt = nil

local function closeFrame()
	if frameGt == nil or W == nil then
		return
	end
	W.frames = W.frames + 1
	W.spanSum = W.spanSum + (frameLast - frameFirst)
	W.timedSum = W.timedSum + frameTimed
end

function CpuOutside.Format(now, heroName, team, w, kb)
	local frames = math.max(w.frames, 1)
	local ticks = math.max(w.ticks, 1)
	local secs = math.max(now - w.since, 1)
	local spanMs = w.spanSum / frames * 1000
	local timedMs = w.timedSum / frames * 1000
	return string.format(
		"[SHy-CPU] t=%.0f %s team=%s frames=%d tickMs=%.1f tickMax=%.0f late=%d spanMs=%.2f timedMs=%.2f betweenMs=%.2f outFreedKb=%.0f outAllocKb=%.0f kb=%.0f burnMs=%.2f",
		now,
		heroName,
		team,
		w.frames,
		w.tickSum / ticks * 1000,
		w.tickMax * 1000,
		w.late,
		spanMs,
		timedMs,
		spanMs - timedMs,
		w.freedKb / secs,
		w.allocKb / secs,
		kb,
		(w.burnSum or 0) / frames * 1000
	)
end

-- g: { frames, pairs = { [pair] = { ms, n } } }. Pairs sorted by time, the largest GAP_TOP listed.
function CpuOutside.FormatGaps(now, heroName, team, g)
	local frames = math.max(g.frames, 1)
	local list, total, botTotal = {}, 0, 0
	for pair, v in pairs(g.pairs) do
		list[#list + 1] = { pair = pair, ms = v.ms, n = v.n }
		total = total + v.ms
		if string.sub(pair, 1, 1) == "+" then
			botTotal = botTotal + v.ms
		end
	end
	table.sort(list, function(a, b)
		if a.ms ~= b.ms then
			return a.ms > b.ms
		end
		return a.pair < b.pair
	end)
	local top = {}
	for i = 1, math.min(#list, CpuOutside.GAP_TOP) do
		top[#top + 1] = string.format("%s=%.2f/%.1f", list[i].pair, list[i].ms / frames * 1000, list[i].n / frames)
	end
	return string.format(
		"[SHy-CPUGAP] t=%.0f %s team=%s frames=%d gapMs=%.2f botGapMs=%.2f pairs=%d top=%s",
		now,
		heroName,
		team,
		g.frames,
		total / frames * 1000,
		botTotal / frames * 1000,
		#list,
		#top > 0 and table.concat(top, ",") or "-"
	)
end

-- Busy Lua until the clock has moved ms on, and at most BURN_SPIN_MAX reads, so it can never hang a think. Game
-- 207: an early stop "after 1000 reads with no move" ended every burn at ~0.2 ms (burnMs=0.16-0.36 against 3):
-- RealTime() moves in steps coarser than 1000 reads, so only the read cap guards a clock that never moves (the
-- tests' stub). 200000 reads are ~40 ms at the measured ~0.2 us a read, once, on a clock that is stuck.
CpuOutside.BURN_SPIN_MAX = 200000
local function burn(ms)
	local start = RealTime()
	local stop = start + ms / 1000
	local spin = 0
	while true do
		local now = RealTime()
		if now >= stop or spin >= CpuOutside.BURN_SPIN_MAX then
			break
		end
		spin = spin + 1
	end
	return RealTime() - start
end

-- For the tests: the burn returns on a clock that does not move.
CpuOutside.Burn = burn

local function count(list)
	return type(list) == "table" and #list or -1
end

local function logUnits(now, heroName, team)
	local function units(kind)
		local ok, list = pcall(GetUnitList, kind)
		return ok and count(list) or -1
	end
	local okD, drops = pcall(GetDroppedItemList)
	local okP, projectiles = pcall(GetLinearProjectiles)
	local okZ, zones = pcall(GetAvoidanceZones)
	print(
		string.format(
			"[SHy-UNITS] t=%.0f %s team=%s all=%d allyHeroes=%d enemyHeroes=%d allyCreeps=%d enemyCreeps=%d neutrals=%d allyWards=%d enemyWards=%d allyOther=%d enemyOther=%d thinkers=%d drops=%d projectiles=%d zones=%d",
			now,
			heroName,
			team,
			units(UNIT_LIST_ALL),
			units(UNIT_LIST_ALLIED_HEROES),
			units(UNIT_LIST_ENEMY_HEROES),
			units(UNIT_LIST_ALLIED_CREEPS),
			units(UNIT_LIST_ENEMY_CREEPS),
			units(UNIT_LIST_NEUTRAL_CREEPS),
			units(UNIT_LIST_ALLIED_WARDS),
			units(UNIT_LIST_ENEMY_WARDS),
			units(UNIT_LIST_ALLIED_OTHER),
			units(UNIT_LIST_ENEMY_OTHER),
			units(UNIT_LIST_THINKERS),
			okD and count(drops) or -1,
			okP and count(projectiles) or -1,
			okZ and count(zones) or -1
		)
	)
end

-- The bot whose think runs (a player ID: a handle need not be the same table on every call).
local function botId()
	local bot = GetBot()
	return bot ~= nil and bot:GetPlayerID() or -1
end

-- The time since the last timed call of this frame, under the pair of calls around it.
local function addGap(now, name)
	if G == nil or lastName == nil then
		return
	end
	local pair = (botId() ~= lastBot and "+" or "") .. lastName .. ">" .. (name or "?")
	local v = G.pairs[pair]
	if v == nil then
		v = { ms = 0, n = 0 }
		G.pairs[pair] = v
	end
	v.ms = v.ms + (now - frameLast)
	v.n = v.n + 1
end

-- The test load, at this team's first timed call of a frame (before the frame's span starts).
local function testLoad()
	local team = GetTeam()
	local on = CpuOutside.BurnOn(DotaTime(), team)
	if on ~= burnState then
		burnState = on
		if team == TEAM_RADIANT then
			print(string.format("[SHy-CPU] t=%.0f burn=%s ms=%d", DotaTime(), on and "on" or "off", CpuOutside.BURN_MS))
		end
	end
	if on and W ~= nil then
		W.burnSum = W.burnSum + burn(CpuOutside.BURN_MS)
		return true
	end
	return false
end

local function before(name)
	local now = RealTime()
	local gt = GameTime()
	local kb = readKb()
	if lastEndKb ~= nil and W ~= nil then
		local d = kb - lastEndKb
		if d < 0 then
			W.freedKb = W.freedKb - d
		else
			W.allocKb = W.allocKb + d
		end
	end
	if gt ~= frameGt then
		if frameFirst ~= nil and W ~= nil then
			closeFrame()
			local tick = now - frameFirst
			W.ticks = W.ticks + 1
			W.tickSum = W.tickSum + tick
			if tick > W.tickMax then
				W.tickMax = tick
			end
			if tick * 1000 > CpuOutside.LATE_MS then
				W.late = W.late + 1
			end
		end
		if testLoad() then
			now = RealTime()
		end
		frameGt, frameFirst, frameLast, frameTimed = gt, now, now, 0
		lastName = nil
		if G ~= nil then
			G.frames = G.frames + 1
		end
	else
		addGap(now, name)
	end
end

local function after(seconds, _, name)
	frameLast = RealTime()
	frameTimed = frameTimed + (seconds or 0)
	lastEndKb = readKb()
	lastName, lastBot = name or "?", botId()
	local now = DotaTime()
	if W == nil then
		W = newWindow(now)
		G = newGaps(now)
		return
	end
	local printUnits = unitsNextAt == nil or now >= unitsNextAt
	local printGaps = G ~= nil and now - G.since >= CpuOutside.GAP_WINDOW
	if now - W.since < CpuOutside.WINDOW and not printUnits and not printGaps then
		return
	end
	local bot = GetBot()
	local heroName = bot ~= nil and string.gsub(bot:GetUnitName(), "npc_dota_hero_", "") or "?"
	local team = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	if now - W.since >= CpuOutside.WINDOW then
		print(CpuOutside.Format(now, heroName, team, W, lastEndKb))
		W = newWindow(now)
	end
	if printGaps then
		print(CpuOutside.FormatGaps(now, heroName, team, G))
		G = newGaps(now)
	end
	if printUnits then
		unitsNextAt = now + CpuOutside.UNITS_WINDOW
		logUnits(now, heroName, team)
	end
end

-- Both hooks run inside every timed call and must never raise (Perf.Watch).
function CpuOutside.Install()
	if CpuOutside.installed then
		return true
	end
	if RealTime == nil or GameTime == nil then
		return false
	end
	local okKb = pcall(readKb)
	if not okKb then
		return false
	end
	Perf.Watch(function(name)
		pcall(before, name)
	end, function(seconds, kbDelta, name)
		pcall(after, seconds, kbDelta, name)
	end)
	CpuOutside.installed = true
	print(
		string.format(
			"[SHy-CPU] t=%.0f installed window=%ds gapWindow=%ds burnMs=%d",
			DotaTime(),
			CpuOutside.WINDOW,
			CpuOutside.GAP_WINDOW,
			CpuOutside.BURN_MS
		)
	)
	return true
end

return CpuOutside
