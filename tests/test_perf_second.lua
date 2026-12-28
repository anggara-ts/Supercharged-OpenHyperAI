-- #543: bots/lib/systems/perf_second.lua keeps the tick's wall time, our script time and the team's state per game
-- second, and prints one line per team every 10 game seconds.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/perf_second"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/perf_second")
end

local function line()
	for i = #T.stub.printed, 1, -1 do
		if string.find(T.stub.printed[i], "[SHy-PERFSEC]", 1, true) then
			return T.stub.printed[i]
		end
	end
	return nil
end

local function field(text, key)
	return text and string.match(text, " " .. key .. "=([^ ]+)")
end

local function repeated(value, n)
	local out = {}
	for i = 1, n do
		out[i] = value
	end
	return table.concat(out, ",")
end

-- Thirty timed calls of 1 ms in each game second from..to, the first of each ending in a collection.
local function play(PerfSecond, bot, from, to)
	for sec = from, to do
		for k = 0, 29 do
			T.stub.time = sec + k / 30
			PerfSecond.Add(T.stub.time, 0.001, k == 0, bot)
		end
	end
end

T.test("perf second: inactive until installed", function()
	local PerfSecond = load()
	local bot = GetBot()
	T.eq(PerfSecond.Add(600, 0.001, false, bot), false, "not installed: nothing kept")
	play(PerfSecond, bot, 600, 612)
	T.eq(line(), nil, "not installed: no line")
end)

T.test("perf second: one line per ten game seconds, one value per second", function()
	local PerfSecond = load()
	-- A server that plays four game seconds per wall second, as a headless game does.
	rawset(_G, "RealTime", function()
		return T.stub.time / 4
	end)
	T.eq(PerfSecond.Install(), true, "installed")
	local bot = GetBot()
	GetTeamMember(3)._alive = false
	GetTeamMember(2).GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	GetTeamMember(4).GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	GetTeamMember(5).GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	GetTeamMember(5).WasRecentlyDamagedByAnyHero = function()
		return true
	end
	-- One enemy hero stands on our bot: every living teammate is within 1600 of it.
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	enemies[1]._loc = bot._loc
	enemies[2]._alive = false
	play(PerfSecond, bot, 600, 609)
	T.eq(line(), nil, "the tenth second is still running: no line yet")
	T.stub.time = 610
	T.eq(PerfSecond.Add(610, 0.001, false, bot), true, "the first call of a new second closes the last one")
	local text = line()
	T.ok(text ~= nil, "a line after ten seconds")
	T.ok(string.find(text, " lina ", 1, true) ~= nil, "names the hero")
	T.eq(field(text, "t"), "610")
	T.eq(field(text, "from"), "600", "the first game second of the line")
	T.eq(field(text, "n"), "10")
	T.eq(field(text, "span"), "10.0")
	T.eq(field(text, "wall"), "150.000", "RealTime at the line's start")
	T.eq(field(text, "wallMs"), repeated("250", 10), "250 ms of wall time per game second")
	T.eq(field(text, "ms"), repeated("30.0", 10), "30 calls of 1 ms")
	T.eq(field(text, "calls"), repeated("30", 10))
	T.eq(field(text, "peakMs"), repeated("1.0", 10))
	T.eq(field(text, "gc"), repeated("1", 10))
	T.eq(field(text, "probeMs"), repeated("0.00", 10), "the stub's clock stands still inside a call")
	T.eq(field(text, "alive"), repeated("4", 10), "one of five is dead")
	T.eq(field(text, "atk"), repeated("1", 10))
	T.eq(field(text, "ret"), repeated("1", 10))
	T.eq(field(text, "push"), repeated("1", 10), "one bot in a push-tower mode")
	T.eq(field(text, "def"), repeated("0", 10))
	T.eq(field(text, "lane"), repeated("0", 10))
	T.eq(field(text, "farm"), repeated("0", 10))
	T.eq(field(text, "hit"), repeated("1", 10))
	T.eq(field(text, "near"), repeated("4", 10), "the four living heroes have an enemy hero near")
	T.eq(field(text, "eHeroes"), repeated("4", 10), "a dead enemy hero is not counted")
	T.eq(field(text, "eUnits"), repeated("5", 10), "the unit list as it is")
	T.ok(#text < 900, "under the console's line cut")
	local printedBefore = #T.stub.printed
	play(PerfSecond, bot, 610, 618)
	T.eq(#T.stub.printed, printedBefore, "nine more seconds: no second line yet")
end)

T.test("perf second: a state the engine refuses reads -1, the times stay", function()
	local PerfSecond = load()
	PerfSecond.Install()
	local bot = GetBot()
	rawset(_G, "GetTeamMember", function()
		error("refused")
	end)
	play(PerfSecond, bot, 600, 609)
	T.stub.time = 610
	PerfSecond.Add(610, 0.001, false, bot)
	local text = line()
	T.ok(text ~= nil, "the line still prints")
	T.eq(field(text, "alive"), repeated("-1", 10))
	T.eq(field(text, "eUnits"), repeated("-1", 10))
	T.eq(field(text, "ms"), repeated("30.0", 10))
	T.eq(field(text, "wallMs"), repeated("1000", 10), "the stub's clock runs at game speed")
end)

T.test("perf second: installed only while the [SHy-*] lines print, fed by every timed call", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	local at = src:find('/lib/systems/perf_second").Install()', 1, true)
	T.ok(at ~= nil, "installed from global_overrides")
	T.ok(src:sub(at - 500, at):find("if DebugLogOn() then", 1, true) ~= nil, "behind DebugLogOn")
	local perf = T.read("bots/lib/systems/perf.lua")
	T.ok(perf:find("PerfSecond.Add(now, seconds, swept, bot)", 1, true) ~= nil, "fed from perf.lua Record")
end)
