-- #543: bots/lib/systems/perf_engine.lua counts our orders and times our callbacks, one line per team per minute.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/perf_engine"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/perf_engine")
end

local function fakeClass(log)
	local class = {}
	function class:Action_MoveToLocation(loc)
		log[#log + 1] = { "move", loc }
	end
	function class:Action_AttackUnit(target)
		log[#log + 1] = { "attack", target }
	end
	function class:ActionQueue_AttackMove(loc)
		log[#log + 1] = { "queue", loc }
	end
	return class
end

local function line()
	for i = #T.stub.printed, 1, -1 do
		if string.find(T.stub.printed[i], "[SHy-PERFENG]", 1, true) then
			return T.stub.printed[i]
		end
	end
	return nil
end

local function field(text, key)
	return text and string.match(text, " " .. key .. "=([^ ]+)")
end

T.test("perf engine: inactive until installed, then one line a minute with the order rates", function()
	local PerfEngine = load()
	local bot = GetBot()
	PerfEngine.Tick(600, bot)
	PerfEngine.Tick(700, bot)
	T.eq(line(), nil, "not installed: no line")
	local log = {}
	local class = fakeClass(log)
	T.eq(PerfEngine.Install(class), 3, "three order methods wrapped")
	T.eq(PerfEngine.Install(class), 0, "once per class")
	local unit = setmetatable({}, { __index = class })
	PerfEngine.Tick(600, bot) -- starts the window
	unit:Action_MoveToLocation({ x = 100, y = 100 })
	unit:Action_MoveToLocation({ x = 120, y = 100 }) -- 20 away: a repeat
	unit:Action_MoveToLocation({ x = 900, y = 100 }) -- a new point
	unit:Action_AttackUnit("creep")
	unit:ActionQueue_AttackMove({ x = 0, y = 0 })
	T.eq(#log, 5, "every order still reaches the engine")
	T.eq(log[2][2].x, 120, "with its own argument")
	PerfEngine.Tick(630, bot)
	T.eq(line(), nil, "half a minute: no line yet")
	PerfEngine.Tick(660, bot)
	local text = line()
	T.ok(text ~= nil, "a line after the minute")
	T.eq(field(text, "span"), "60")
	T.eq(field(text, "orders"), string.format("%.1f", 5 / 60), "5 orders in 60 s")
	T.eq(field(text, "move"), string.format("%.1f", 3 / 60))
	T.eq(field(text, "same"), string.format("%.2f", 1 / 4), "1 repeat of 4 point orders")
	T.ok(field(text, "heap") ~= nil and field(text, "units") ~= nil, "heap and units fields")
end)

T.test("perf engine: a callback passed to InstallCastCallback is timed and still runs", function()
	local PerfEngine = load()
	local installed = nil
	rawset(_G, "InstallCastCallback", function(id, fn)
		installed = { id = id, fn = fn }
	end)
	PerfEngine.Install({})
	local calls = 0
	InstallCastCallback(-1, function(info)
		calls = calls + (info and 1 or 0)
	end)
	T.eq(installed.id, -1, "the player id is passed on")
	installed.fn({ ability = "x" })
	installed.fn({ ability = "y" })
	T.eq(calls, 2, "the callback runs")
	local bot = GetBot()
	PerfEngine.Tick(600, bot)
	PerfEngine.Tick(660, bot)
	T.ok(field(line(), "cbCalls") ~= nil, "cbCalls field")
end)

T.test("perf engine: global_overrides installs it only while the [SHy-*] lines print", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	local at = src:find('/lib/systems/perf_engine").Install(CDOTA_Bot_Script)', 1, true)
	T.ok(at ~= nil, "installed from global_overrides")
	T.ok(src:sub(at - 200, at):find("if DebugLogOn() then", 1, true) ~= nil, "behind DebugLogOn")
	T.ok(src:find('order_restrict").Install', 1, true) < at, "after the other order wrappers (outermost)")
	local perf = T.read("bots/lib/systems/perf.lua")
	T.ok(perf:find("PerfEngine.Tick(now, bot)", 1, true) ~= nil, "ticked from the timed calls")
end)

T.test("perf engine: a memory drop between two timed calls is a collection outside our calls", function()
	local PerfEngine = load()
	PerfEngine.Between(-500)
	PerfEngine.Install({})
	local bot = GetBot()
	PerfEngine.Tick(600, bot)
	PerfEngine.Between(-800)
	PerfEngine.Between(-200)
	PerfEngine.Between(300)
	PerfEngine.Tick(660, bot)
	local text = line()
	T.eq(field(text, "gcOut"), "2", "two drops (the one before the install is not counted)")
	T.eq(field(text, "freedOutKb"), "1000")
	T.eq(field(text, "allocOutKb"), "300")
	local perf = T.read("bots/lib/systems/perf.lua")
	T.ok(
		perf:find("PerfEngine.Between(kbBefore - lastEndKb)", 1, true) ~= nil,
		"perf.lua compares with the last call's end"
	)
end)
