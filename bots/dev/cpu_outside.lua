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
-- #507 (the order-repeat test, bots/dev/order_dedupe.lua): #499's 3 ms test load is taken out, and the windows are cut
--   on game-time boundaries ([SHy-CPU] at :00 and :30, [SHy-CPUGAP] at every full minute), so each line covers one arm
--   of the odd/even-minute switch. Both lines end with dedupe=on|off, the arm of the window they close.
--
-- Cost: two RealTime(), one GameTime(), one GetBot() and two collectgarbage("count") per timed call, plus the lists
-- once a minute.
local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")

local CpuOutside = {}

CpuOutside.WINDOW = 30
CpuOutside.UNITS_WINDOW = 60
CpuOutside.LATE_MS = 40
CpuOutside.GAP_WINDOW = 60
CpuOutside.GAP_TOP = 8

-- The order-repeat switch of the window that starts at game time `since` (bots/dev/order_dedupe.lua), "-" without it.
local dedupeOk, OrderDedupe = pcall(function()
	return require(GetScriptDirectory() .. "/dev/order_dedupe")
end)
function CpuOutside.Arm(since)
	if not dedupeOk or type(OrderDedupe) ~= "table" or OrderDedupe.IsOn == nil or since == nil then
		return "-"
	end
	return OrderDedupe.IsOn(since) and "on" or "off"
end

-- Has game time moved from `since` into the next window of `seconds`? Windows start at multiples of `seconds`.
function CpuOutside.NewWindow(since, now, seconds)
	return math.floor(now / seconds) ~= math.floor(since / seconds)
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
	}
end

-- Gap totals: pair -> { ms = seconds summed, n = gaps }.
local G = nil
local function newGaps(now)
	return { since = now, frames = 0, pairs = {} }
end

local lastName, lastBot = nil, nil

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
		"[SHy-CPU] t=%.0f %s team=%s frames=%d tickMs=%.1f tickMax=%.0f late=%d spanMs=%.2f timedMs=%.2f betweenMs=%.2f outFreedKb=%.0f outAllocKb=%.0f kb=%.0f dedupe=%s",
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
		CpuOutside.Arm(w.since)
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
		"[SHy-CPUGAP] t=%.0f %s team=%s frames=%d gapMs=%.2f botGapMs=%.2f pairs=%d top=%s dedupe=%s",
		now,
		heroName,
		team,
		g.frames,
		total / frames * 1000,
		botTotal / frames * 1000,
		#list,
		#top > 0 and table.concat(top, ",") or "-",
		CpuOutside.Arm(g.since)
	)
end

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
	local printGaps = G ~= nil and CpuOutside.NewWindow(G.since, now, CpuOutside.GAP_WINDOW)
	local printWindow = CpuOutside.NewWindow(W.since, now, CpuOutside.WINDOW)
	if not printWindow and not printUnits and not printGaps then
		return
	end
	local bot = GetBot()
	local heroName = bot ~= nil and string.gsub(bot:GetUnitName(), "npc_dota_hero_", "") or "?"
	local team = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	if printWindow then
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
			"[SHy-CPU] t=%.0f installed window=%ds gapWindow=%ds aligned=1",
			DotaTime(),
			CpuOutside.WINDOW,
			CpuOutside.GAP_WINDOW
		)
	)
	return true
end

return CpuOutside
