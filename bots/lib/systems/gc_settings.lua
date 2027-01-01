-- A test switch for the Lua collector's settings (#543; maintainer, 2027-01-02: "can you change how lua garbage
-- collection setting? what need to change to improve the smoothness?", "go"). Off unless the settings hold
-- Customize.Gc_Settings: a test-only line in an exported copy's bots/customize/general.lua, never committed.
--
-- Why: a team allocates about 3 MB a second, so the collector starts a cycle every 7 to 12 s. A tick inside a cycle
-- costs 50 to 100% more than the same tick outside one, and 69% of a team's ticks at 8 ms and more hold a
-- collection (issue 543, round 6; docs/TICK_AND_PERFORMANCE.md). Two settings decide the pacing: the pause (how far
-- memory grows before a new cycle starts, in percent of what the last cycle left) and the step multiplier (how much
-- the collector does per allocation, in percent).
--
--   Customize.Gc_Settings = {
--       radiant = { pause = 300 },           -- a team with a table is reported; pause / stepmul are set when given
--       dire = {},                           -- reported with the engine's own values: the stock team of a comparison
--       ceiling = 150,                       -- MB per team; above it the stock values come back (default G.CEILING_MB)
--   }
-- Each team has its own Lua state, so each has its own collector: one game holds a stock team and a changed one.
-- The A/B harness cannot compare settings (its arms share one collector).
--
--   [SHy-GC] t= <radiant|dire> apply pause=<set|-> stepmul=<set|-> stockPause= stockStepmul= reads=<pause>/<stepmul>
--            rejected=<names|-> mem=<MB>                        once, on the team's first item think
--   [SHy-GC] t= <radiant|dire> window pause= stepmul=<read back> want=<pause>/<stepmul> reset=<yes|no: the engine
--            put other values back, and they were set again> live=<yes|no> mem= peak=<MB, since the last line>
--                                                               every G.WINDOW game seconds
--   [SHy-GC] t= <radiant|dire> restore why=ceiling mem= ceiling= pause= stepmul=<the stock values, set back>
-- A value is read by setting it and setting the returned one back: the collector has no plain read.
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")

local G = {}
G.WINDOW = 300
G.CHECK_EVERY = 1
G.CEILING_MB = 200
-- The Lua manual: a step multiplier below 100 makes the collector too slow to finish a cycle; a pause below 100
-- means it does not wait at all.
G.MIN, G.MAX = 100, 1000

local state = nil -- nil: not looked yet; false: nothing to do; a table while the team is reported

function G.Reset()
	state = nil
end

-- This team's table of Customize.Gc_Settings, its side and the ceiling; nil when the switch is off for the team.
function G.Config()
	if CustomLoader == nil or CustomLoader.Enable == false then
		return nil
	end
	local all = CustomLoader.Gc_Settings
	if type(all) ~= "table" then
		return nil
	end
	local side = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	if type(all[side]) ~= "table" then
		return nil
	end
	local ceiling = type(all.ceiling) == "number" and all.ceiling > 0 and all.ceiling or G.CEILING_MB
	return all[side], side, ceiling
end

local function Valid(value)
	return type(value) == "number" and value >= G.MIN and value <= G.MAX and value == math.floor(value)
end

-- Sets the value and returns the one before it; nil when the engine refuses the call.
local function Set(option, value)
	local ok, before = pcall(collectgarbage, option, value)
	if ok and type(before) == "number" then
		return before
	end
	return nil
end

local function Read(option)
	local now = Set(option, 200)
	if now ~= nil then
		Set(option, now)
	end
	return now
end

local function MemoryMb()
	local ok, kb = pcall(collectgarbage, "count")
	return ok and type(kb) == "number" and kb / 1024 or -1
end

local function Text(value)
	return value ~= nil and tostring(value) or "?"
end

local function Print(text, ...)
	local ok, line = pcall(string.format, "[SHy-GC] t=%.0f %s " .. text, DotaTime(), state.side, ...)
	pcall(print, ok and line or "[SHy-GC] format-error=" .. tostring(line))
end

local function Apply(config)
	state.stockPause, state.stockStepmul = Read("setpause"), Read("setstepmul")
	local rejected = {}
	for _, entry in ipairs({ { "pause", "setpause" }, { "stepmul", "setstepmul" } }) do
		local name, option = entry[1], entry[2]
		local value = config[name]
		if Valid(value) and Set(option, value) ~= nil then
			state.want[name] = value
			state.live = true
		elseif value ~= nil then
			rejected[#rejected + 1] = name
		end
	end
	Print(
		"apply pause=%s stepmul=%s stockPause=%s stockStepmul=%s reads=%s/%s rejected=%s mem=%.1f",
		state.want.pause or "-",
		state.want.stepmul or "-",
		Text(state.stockPause),
		Text(state.stockStepmul),
		Text(Read("setpause")),
		Text(Read("setstepmul")),
		#rejected > 0 and table.concat(rejected, ",") or "-",
		MemoryMb()
	)
end

local function Restore(memory)
	state.live = false
	if state.stockPause ~= nil then
		Set("setpause", state.stockPause)
	end
	if state.stockStepmul ~= nil then
		Set("setstepmul", state.stockStepmul)
	end
	Print(
		"restore why=ceiling mem=%.1f ceiling=%.0f pause=%s stepmul=%s",
		memory,
		state.ceiling,
		Text(Read("setpause")),
		Text(Read("setstepmul"))
	)
end

local function Window(memory)
	local pause, stepmul = Read("setpause"), Read("setstepmul")
	local reset = false
	if state.live then
		if state.want.pause ~= nil and pause ~= state.want.pause then
			reset = true
			Set("setpause", state.want.pause)
		end
		if state.want.stepmul ~= nil and stepmul ~= state.want.stepmul then
			reset = true
			Set("setstepmul", state.want.stepmul)
		end
	end
	Print(
		"window pause=%s stepmul=%s want=%s/%s reset=%s live=%s mem=%.1f peak=%.1f",
		Text(pause),
		Text(stepmul),
		state.want.pause or "-",
		state.want.stepmul or "-",
		reset and "yes" or "no",
		state.live and "yes" or "no",
		memory,
		state.peak
	)
	state.peak = memory
end

-- Every bot's item think calls this; with the switch off it returns at once.
function G.Tick()
	if state == false then
		return
	end
	local now = DotaTime()
	if state == nil then
		local config, side, ceiling = G.Config()
		if config == nil then
			state = false
			return
		end
		state = { side = side, ceiling = ceiling, want = {}, live = false, checkAt = now, windowAt = now, peak = 0 }
		Apply(config)
	end
	if now < state.checkAt and now > state.checkAt - 2 * G.CHECK_EVERY then
		return
	end
	state.checkAt = now + G.CHECK_EVERY
	local memory = MemoryMb()
	state.peak = math.max(state.peak, memory)
	if state.live and memory > state.ceiling then
		Restore(memory)
	end
	if now - state.windowAt >= G.WINDOW or now < state.windowAt then
		state.windowAt = now
		Window(memory)
	end
end

return G
