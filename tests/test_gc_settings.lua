-- bots/lib/systems/gc_settings.lua (#543): the test switch for the Lua collector's pause and step multiplier.
-- Off unless Customize.Gc_Settings is set (a test-only line in an exported copy). All tests share one process, so a
-- fake collector stands in for the real one and the real function comes back after every test.
local T = ...
local Stub = T.stub

local MODULE = "/lib/systems/gc_settings"

local function lines(pattern)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- opts.team, opts.settings (Customize.Gc_Settings), opts.pause / opts.stepmul (the engine's own values), opts.kb.
local function scene(opts)
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = -60, team = opts.team })
	local s = { bot = bot, pause = opts.pause or 200, stepmul = opts.stepmul or 200, kb = opts.kb or 30 * 1024 }
	s.calls = {}
	s.real = collectgarbage
	collectgarbage = function(option, value)
		s.calls[#s.calls + 1] = tostring(option) .. "=" .. tostring(value)
		if option == "count" then
			return s.kb
		elseif option == "setpause" then
			local before = s.pause
			s.pause = value
			return before
		elseif option == "setstepmul" then
			local before = s.stepmul
			s.stepmul = value
			return before
		end
		error("the switch asks the collector for " .. tostring(option))
	end
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	s.settings, s.was = settings, settings.Gc_Settings
	settings.Gc_Settings = opts.settings
	s.Gc = require(GetScriptDirectory() .. MODULE)
	s.Gc.Reset()
	return s
end

local function done(s)
	collectgarbage = s.real
	s.settings.Gc_Settings = s.was
	s.Gc.Reset()
end

-- Runs fn and always puts the real collector back, also when a check fails.
local function with(opts, fn)
	local s = scene(opts)
	local ok, problem = pcall(fn, s)
	done(s)
	if not ok then
		error(problem, 0)
	end
end

T.test("gc settings: off by default, the collector is never asked (#543)", function()
	with({ settings = nil }, function(s)
		T.eq(s.Gc.Config(), nil, "no settings, no switch")
		for _ = 1, 5 do
			s.Gc.Tick()
			Stub.time = Stub.time + 400
		end
		T.eq(#s.calls, 0, "no call of collectgarbage: " .. table.concat(s.calls, " "))
		T.eq(#lines("[SHy-GC]"), 0, "no line")
	end)
	local text = T.read("bots/customize/general.lua")
	T.eq(string.find(text, "Gc_Settings", 1, true), nil, "the shipped settings do not hold the switch")
end)

T.test("gc settings: a team's values are set, read back and printed; the other team is left alone (#543)", function()
	local settings = { radiant = { pause = 300, stepmul = 120 } }
	with({ settings = settings, team = TEAM_RADIANT }, function(s)
		s.Gc.Tick()
		T.eq(s.pause, 300, "the pause is set")
		T.eq(s.stepmul, 120, "the step multiplier is set")
		local apply = lines(" radiant apply ")[1] or ""
		T.ok(
			string.find(
				apply,
				"apply pause=300 stepmul=120 stockPause=200 stockStepmul=200 reads=300/120 rejected=- ",
				1,
				true
			) ~= nil,
			apply
		)
		T.ok(string.find(apply, " mem=30.0", 1, true) ~= nil, apply)
		s.Gc.Tick()
		T.eq(#lines(" apply "), 1, "applied once")
	end)
	with({ settings = settings, team = TEAM_DIRE }, function(s)
		s.Gc.Tick()
		T.eq(#s.calls, 0, "a team without a table is not touched")
		T.eq(#lines("[SHy-GC]"), 0, "and prints nothing")
	end)
end)

T.test("gc settings: an empty table reports the engine's own values and sets nothing (#543)", function()
	with({ settings = { dire = {} }, team = TEAM_DIRE, pause = 180, stepmul = 250 }, function(s)
		s.Gc.Tick()
		T.eq(s.pause, 180, "the pause is as the engine had it")
		T.eq(s.stepmul, 250, "and the step multiplier")
		local apply = lines(" dire apply ")[1] or ""
		T.ok(
			string.find(
				apply,
				"apply pause=- stepmul=- stockPause=180 stockStepmul=250 reads=180/250 rejected=- ",
				1,
				true
			) ~= nil,
			apply
		)
		Stub.time = Stub.time + s.Gc.WINDOW + 1
		s.kb = 45 * 1024
		s.Gc.Tick()
		local window = lines(" dire window ")[1] or ""
		T.ok(
			string.find(window, "window pause=180 stepmul=250 want=-/- reset=no live=no mem=45.0 peak=45.0", 1, true)
				~= nil,
			window
		)
	end)
end)

T.test("gc settings: a value out of range is refused and named (#543)", function()
	with({ settings = { radiant = { pause = 50, stepmul = 99.5 } }, team = TEAM_RADIANT }, function(s)
		s.Gc.Tick()
		T.eq(s.pause, 200, "a pause below 100 is not set")
		T.eq(s.stepmul, 200, "nor a step multiplier that is no whole number")
		local apply = lines(" apply ")[1] or ""
		T.ok(string.find(apply, "apply pause=- stepmul=- ", 1, true) ~= nil, apply)
		T.ok(string.find(apply, " rejected=pause,stepmul ", 1, true) ~= nil, apply)
	end)
end)

T.test("gc settings: the window line shows a value the engine put back, and sets it again (#543)", function()
	with({ settings = { radiant = { pause = 400 } }, team = TEAM_RADIANT }, function(s)
		s.Gc.Tick()
		T.eq(s.pause, 400)
		s.pause = 200 -- the engine resets it
		s.kb = 60 * 1024
		Stub.time = Stub.time + s.Gc.WINDOW + 1
		s.Gc.Tick()
		local window = lines(" window ")[1] or ""
		T.ok(
			string.find(
				window,
				"window pause=200 stepmul=200 want=400/- reset=yes live=yes mem=60.0 peak=60.0",
				1,
				true
			) ~= nil,
			window
		)
		T.eq(s.pause, 400, "the wanted value is set again")
		Stub.time = Stub.time + s.Gc.WINDOW + 1
		s.Gc.Tick()
		local second = lines(" window ")[2] or ""
		T.ok(string.find(second, "window pause=400 stepmul=200 want=400/- reset=no live=yes", 1, true) ~= nil, second)
	end)
end)

T.test("gc settings: above the memory ceiling the stock values come back and stay (#543)", function()
	local settings = { radiant = { pause = 400, stepmul = 110 }, ceiling = 100 }
	with({ settings = settings, team = TEAM_RADIANT }, function(s)
		s.Gc.Tick()
		T.eq(s.pause, 400)
		s.kb = 90 * 1024
		Stub.time = Stub.time + 2
		s.Gc.Tick()
		T.eq(#lines(" restore "), 0, "under the ceiling nothing happens")
		s.kb = 101 * 1024
		Stub.time = Stub.time + 2
		s.Gc.Tick()
		local restore = lines(" restore ")[1] or ""
		T.ok(
			string.find(restore, "restore why=ceiling mem=101.0 ceiling=100 pause=200 stepmul=200", 1, true) ~= nil,
			restore
		)
		T.eq(s.pause, 200, "the engine's pause is back")
		T.eq(s.stepmul, 200, "and its step multiplier")
		s.pause = 200
		Stub.time = Stub.time + s.Gc.WINDOW + 1
		s.Gc.Tick()
		T.eq(s.pause, 200, "a later window does not set the test value again")
		local window = lines(" window ")[1] or ""
		T.ok(string.find(window, " reset=no live=no ", 1, true) ~= nil, window)
		T.eq(#lines(" restore "), 1, "restored once")
	end)
end)

T.test("gc settings: the item think calls it (#543)", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(src, 'pcall(require(GetScriptDirectory() .. "/lib/systems/gc_settings").Tick)', 1, true) ~= nil,
		"ItemUsageThink ticks the switch"
	)
end)
