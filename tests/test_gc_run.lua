-- bots/lib/systems/gc_run.lua (#543): the test switch that lets the script run the Lua collector. Off unless
-- Customize.Gc_Run is set (a test-only line in an exported copy). All tests share one process, so a fake collector
-- stands in for the real one and the real function comes back after every test.
local T = ...
local Stub = T.stub

local MODULE = "/lib/systems/gc_run"
local HOOK = 'pcall(require(GetScriptDirectory() .. "/lib/systems/gc_run").Tick)'

local function lines(pattern)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

local function has(line, text)
	return string.find(line or "", text, 1, true) ~= nil
end

-- opts.team, opts.settings (Customize.Gc_Run), opts.kb (Lua memory), opts.grow (kb a frame), opts.stepFrees (kb a
-- step), opts.cycleSteps (every n-th step ends a cycle), opts.live (kb left by a collect).
local function scene(opts)
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 0, team = opts.team })
	local s = { bot = bot, kb = opts.kb or 30 * 1024, grow = opts.grow or 0, calls = {}, count = {} }
	s.stepFrees, s.cycleSteps, s.live = opts.stepFrees or 0, opts.cycleSteps or 5, opts.live
	s.real = collectgarbage
	collectgarbage = function(option, value)
		option = option or "collect"
		if option == "count" then
			return s.kb
		end
		s.calls[#s.calls + 1] = option .. (value ~= nil and "=" .. tostring(value) or "")
		s.count[option] = (s.count[option] or 0) + 1
		if option == "stop" or option == "restart" then
			return 0
		elseif option == "step" then
			if s.stepError then
				error("no step here")
			end
			s.kb = s.kb - s.stepFrees
			return s.count.step % s.cycleSteps == 0
		elseif option == "collect" then
			s.kb = s.live or s.kb
			return 0
		end
		error("the switch asks the collector for " .. tostring(option))
	end
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	s.settings, s.was = settings, settings.Gc_Run
	settings.Gc_Run = opts.settings
	s.Run = require(GetScriptDirectory() .. MODULE)
	s.probes = s.Run.PROBES
	s.Run.Reset()
	return s
end

local function done(s)
	collectgarbage = s.real
	s.settings.Gc_Run = s.was
	s.Run.PROBES = s.probes
	s.Run.Reset()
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

-- Game frames for this many seconds: memory grows, then one bot's item think ticks the switch. With s.timed, two
-- timed calls of that many seconds end in every frame.
local function run(s, seconds)
	for _ = 1, math.floor(seconds * 30 + 0.5) do
		Stub.time = Stub.time + 1 / 30
		s.kb = s.kb + s.grow
		s.Run.Tick()
		if s.timed then
			s.Run.Timed(s.timed)
			s.Run.Timed(s.timed)
		end
	end
end

T.test("gc run: off by default, the collector is never asked (#543)", function()
	with({ settings = nil }, function(s)
		T.eq(s.Run.Config(), nil, "no settings, no switch")
		run(s, 2)
		T.eq(#s.calls, 0, "no call of collectgarbage: " .. table.concat(s.calls, " "))
		T.eq(#lines("[SHy-GCRUN]"), 0, "no line")
	end)
	with({ settings = { dire = { { mode = "stock" } } }, team = TEAM_RADIANT }, function(s)
		run(s, 1)
		T.eq(#s.calls, 0, "a team without a plan is not touched")
	end)
	local text = T.read("bots/customize/general.lua")
	T.eq(string.find(text, "Gc_Run", 1, true), nil, "the shipped settings do not hold the switch")
end)

T.test("gc run: the three calls are tried once, and the plan's arms follow each other (#543)", function()
	local plan = { { mode = "stock", secs = 10 }, { mode = "step", n = 64, pause = 110, secs = 10 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT, kb = 1000, grow = 100 }, function(s)
		run(s, 21)
		local init = lines(" radiant init ")
		T.eq(#init, 1, "one init line")
		T.ok(has(init[1], "init stop=ok:0 step=ok:false restart=ok:0 "), init[1])
		T.ok(has(init[1], " plan=2 total=20s ceiling=200MB"), init[1])
		T.ok(has(lines(" arm i=1 ")[1], "arm i=1 mode=stock - secs=10 "), "the first arm is the stock one")
		T.ok(has(lines(" arm-end i=1 ")[1], "arm-end i=1 mode=stock - secs=10 "), "and it ends after its 10 s")
		T.ok(has(lines(" arm i=2 ")[1], "arm i=2 mode=step n=64 pause=110 secs=10 "), lines(" arm i=2 ")[1])
		local ended = lines(" arm-end i=2 ")[1]
		T.ok(has(ended, "arm-end i=2 mode=step n=64 pause=110 "), ended)
		T.ok(has(ended, " drops=0 "), "no fall of memory that we did not cause: " .. tostring(ended))
		T.ok(#lines(" cycle i=2 mode=step ") >= 2, "the cycles of the arm are printed")
		T.ok(has(lines(" arm i=3 ")[1], "arm i=3 mode=stock "), "after the last arm the plan starts again")
		-- One step from the init line, then at most one a frame; after a cycle the arm waits for memory to grow by a tenth.
		local steps = s.count.step - 1
		T.ok(steps > 10 and steps < 280, "a cycle is followed by a wait: " .. steps .. " steps in 300 frames")
		T.ok(s.count.stop >= steps, "the collector is stopped again after every step")
		T.eq(s.calls[#s.calls], "restart", "the engine has the collector back when the arm ends")
	end)
end)

T.test("gc run: a step arm without restop stops only once (#543)", function()
	local plan = { { mode = "step", n = 8, restop = false, secs = 10 } }
	with({ settings = { dire = plan }, team = TEAM_DIRE }, function(s)
		run(s, 5)
		T.eq(s.count.stop, 2, "the init line's stop and the one at the arm's start")
		T.eq(s.count.step, 151, "one step a frame, and the init line's")
		T.ok(has(lines(" dire arm i=1 ")[1], "mode=step n=8 restop=false secs=10"), lines(" arm i=1 ")[1])
	end)
end)

T.test("gc run: a hold stops for its seconds, reports the rise and probes the engine calls once (#543)", function()
	local plan = { { mode = "hold", stop = 2, period = 20, secs = 40 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT, grow = 10 }, function(s)
		s.Run.PROBES = {
			{
				"table",
				function()
					return { 1, 2, 3 }
				end,
			},
			{
				"broken",
				function()
					error("not in this build")
				end,
			},
		}
		run(s, 9)
		T.eq(s.count.stop, 1, "before the lead time only the init line stopped the collector")
		run(s, 4)
		local hold = lines(" hold i=1 ")[1]
		T.ok(has(hold, "hold i=1 stop=2 secs=2.0"), hold)
		T.ok(has(hold, " rate=300 drops=0 dropKb=0 probe=yes"), hold)
		T.eq(s.count.stop, 2, "stopped once for the hold")
		T.eq(s.count.restart, 2, "and handed back after it")
		local probe = lines(" probe ")
		T.eq(#probe, 1, "one probe line")
		T.ok(has(probe[1], "probe hero=lich calls=200 line=1/1 list=table=0/3,broken=err"), probe[1])
		run(s, 20)
		local second = lines(" hold i=1 ")[2]
		T.ok(has(second, " probe=no"), "the second hold of the arm does not probe again: " .. tostring(second))
		T.eq(#lines(" probe "), 1)
		local catch = lines(" catch i=1 ")
		T.eq(#catch, 1, "the ticks after the first restart are reported when the next hold starts")
		T.ok(has(catch[1], "catch i=1 stop=2 secs=1"), catch[1])
		T.ok(has(catch[1], " ticks=0/0.00/0.00/0.00/0/0 maxAfter="), catch[1])
	end)
end)

T.test("gc run: a cycle arm runs the smallest steps and names the longest one (#543)", function()
	local plan = { { mode = "cycle", budget = 8, pause = 100, secs = 10 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT, grow = 100, stepFrees = 10 }, function(s)
		run(s, 1)
		local cycles = lines(" cycle i=1 mode=cycle ")
		-- The stub's clock stands still inside a frame, so a frame runs a whole cycle: 5 steps, the first one 4
		-- (the init line took a step).
		T.ok(has(cycles[1], "first=yes ticks=1 steps=4 "), cycles[1])
		T.ok(has(cycles[2], "first=no ticks=1 steps=5 "), cycles[2])
		T.ok(has(cycles[2], " sweepAt=1 markMs=0.00 "), cycles[2])
		T.eq(s.calls[#s.calls], "stop", "the collector is stopped again after the frame's steps")
	end)
end)

T.test("gc run: a full arm collects twice in a row once per period (#543)", function()
	local plan = { { mode = "full", period = 20, secs = 20 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT, live = 20000 }, function(s)
		run(s, 9)
		T.eq(s.count.collect, nil, "not before the lead time")
		run(s, 3)
		T.eq(s.count.collect, 2, "two collects")
		local full = lines(" full i=1 ")
		T.eq(#full, 1, "one line")
		T.ok(has(full[1], " kb0=30720 kb1=20000 again=0.00 kb2=20000"), full[1])
	end)
end)

T.test("gc run: above the memory ceiling the collector is restarted and the arm only watches (#543)", function()
	local plan = { { mode = "step", n = 8, secs = 20 } }
	with({ settings = { radiant = plan, ceiling = 40 }, team = TEAM_RADIANT }, function(s)
		run(s, 1)
		T.eq(#lines(" ceiling "), 0, "under the ceiling nothing happens")
		s.kb = 41 * 1024
		run(s, 1)
		local ceiling = lines(" ceiling ")
		T.eq(#ceiling, 1, "one line")
		T.ok(has(ceiling[1], "ceiling i=1 mode=step mem=41 ceiling=40"), ceiling[1])
		local steps, stops = s.count.step, s.count.stop
		T.eq(s.calls[#s.calls], "restart", "the engine has the collector back")
		run(s, 2)
		T.eq(s.count.step, steps, "no step after it")
		T.eq(s.count.stop, stops, "and no stop")
	end)
end)

T.test("gc run: a fall of memory between two readings is counted as a collection we did not run (#543)", function()
	local plan = { { mode = "stock", secs = 10 }, { mode = "stock", secs = 10 } }
	with({ settings = { dire = plan }, team = TEAM_DIRE, grow = 1 }, function(s)
		run(s, 2)
		s.kb = s.kb - 500
		run(s, 9)
		local ended = lines(" dire arm-end i=1 ")[1]
		T.ok(has(ended, " drops=1 dropKb=499 "), ended)
		T.eq(s.count.restart, 1, "a stock arm does not restart the collector: only the init line did")
	end)
end)

T.test("gc run: the team's script time per tick is summed for the arm (#543)", function()
	local plan = { { mode = "stock", secs = 10 }, { mode = "stock", secs = 10 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT }, function(s)
		s.timed = 0.002
		run(s, 5)
		s.Run.Timed(0.02)
		run(s, 6)
		local ended = lines(" radiant arm-end i=1 ")[1] or ""
		local ticks, _, _, longest, over8, over15 =
			string.match(ended, " ticks=(%d+)/([%d.]+)/([%d.]+)/([%d.]+)/(%d+)/(%d+) ")
		T.ok(ticks ~= nil, ended)
		T.ok(tonumber(ticks) >= 295 and tonumber(ticks) <= 301, "about 300 ticks in 10 s: " .. tostring(ticks))
		T.eq(longest, "24.00", "two calls of 2 ms and one of 20 ms in one tick")
		T.eq(over8, "1", "one tick of 8 ms and more")
		T.eq(over15, "1", "and of 15 ms and more")
		T.ok(has(ended, " held=0/0.00/0.00/0.00/0/0"), ended)
	end)
	T.eq(require(GetScriptDirectory() .. MODULE).Timed(0.002), nil, "with the switch off a timed call is not summed")
end)

T.test("gc run: a refused call ends the switch before any arm (#543)", function()
	local plan = { { mode = "step", n = 8, secs = 20 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT }, function(s)
		s.stepError = true
		run(s, 1)
		T.ok(has(lines(" init ")[1], " step=refused:"), lines(" init ")[1])
		T.eq(#lines(" arm "), 0, "no arm")
		T.eq(s.calls[#s.calls], "restart", "the last call hands the collector back")
	end)
end)

T.test("gc run: an error inside an arm is printed once and the collector is handed back (#543)", function()
	local plan = { { mode = "step", n = 8, secs = 20 } }
	with({ settings = { radiant = plan }, team = TEAM_RADIANT }, function(s)
		run(s, 0.5)
		s.stepError = true
		run(s, 1)
		local errors = lines(" radiant error ")
		T.eq(#errors, 1, "one error line")
		T.ok(has(errors[1], "no step here"), errors[1])
		T.eq(s.calls[#s.calls], "restart", "the engine has the collector back")
		local calls = #s.calls
		run(s, 1)
		T.eq(#s.calls, calls, "the switch is off for the rest of the game")
	end)
end)

T.test("gc run: the item think calls it before any of its gates (#543)", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local think = string.find(src, "\nfunction ItemUsageThink()", 1, true)
	local hook = string.find(src, HOOK, 1, true)
	T.ok(think ~= nil and hook ~= nil and hook > think, "ItemUsageThink ticks the switch")
	T.eq(string.find(string.sub(src, think, hook), "\n\t\treturn\n", 1, true), nil, "no return before the hook")
end)
