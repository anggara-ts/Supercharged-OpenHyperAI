-- Customize.Outpost_Native_Trial (#111): with the switch on, bots/mode_outpost_generic.lua defines no mode callbacks
-- (the engine then runs Valve's own outpost mode); off (the shipped default), the file is ours as before.
local T = ...
local Stub = T.stub

local function printed(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			return true
		end
	end
	return false
end

-- Loads the outpost mode file with the switch set to on (true / false / nil); returns the four callbacks.
local function loadWith(on)
	Stub.reset({ hero = "npc_dota_hero_lich", time = -90 })
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	local was = settings.Outpost_Native_Trial
	settings.Outpost_Native_Trial = on
	GetDesire, Think, OnStart, OnEnd = nil, nil, nil, nil
	local ok, err = Stub.load("mode_outpost_generic")
	local callbacks = { GetDesire = GetDesire, Think = Think, OnStart = OnStart, OnEnd = OnEnd }
	settings.Outpost_Native_Trial = was
	if not ok then
		error(tostring(err), 0)
	end
	return callbacks
end

T.test("outpost trial: the shipped setting is off", function()
	local text = T.read("bots/customize/general.lua")
	T.ok(string.find(text, "Customize.Outpost_Native_Trial = false", 1, true) ~= nil, "general.lua ships false")
end)

T.test("outpost trial: on, the file defines no mode callbacks", function()
	local callbacks = loadWith(true)
	T.eq(callbacks.GetDesire, nil, "GetDesire")
	T.eq(callbacks.Think, nil, "Think")
	T.eq(callbacks.OnStart, nil, "OnStart")
	T.eq(callbacks.OnEnd, nil, "OnEnd")
	T.ok(printed("[SHy-OUTPOST]") and printed("native-trial=on"), "native-trial=on is logged")
end)

T.test("outpost trial: off (or unset), our outpost mode as before", function()
	for _, value in ipairs({ false, "nil" }) do
		local callbacks = loadWith(value ~= "nil" and value or nil)
		T.eq(type(callbacks.GetDesire), "function", "GetDesire, setting " .. tostring(value))
		T.eq(type(callbacks.Think), "function", "Think, setting " .. tostring(value))
		T.ok(printed("native-trial=off"), "native-trial=off is logged, setting " .. tostring(value))
	end
end)

T.test("outpost trial: the observer does nothing while the switch is off", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 120 })
	local Native = require(GetScriptDirectory() .. "/lib/systems/outpost_native")
	Stub.printed = {}
	T.eq(Native.TrialOn(), false, "off by default")
	T.eq(Native.Observe(bot), false, "no hold")
	T.eq(#Stub.printed, 0, "no line")
end)

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			return tostring(line)
		end
	end
	return nil
end

local function countPrinted(pattern)
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			n = n + 1
		end
	end
	return n
end

-- The trial's wait (R.OUTPOST WAIT_*; maintainer 2026-12-13 "go"): runs fn(Native, bot, outpost, set) with the switch
-- on and the bot in Valve's outpost mode, standing at `at` (default: 139 from the north outpost, where Valve's mode
-- stood the bots in game 120). set.capture(ability or nil) sets what GetAbilityByName("ability_capture") returns.
local function withWaitingBot(at, fn)
	local bot = Stub.reset({ hero = "npc_dota_hero_techies", time = 1500 })
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	local was = settings.Outpost_Native_Trial
	settings.Outpost_Native_Trial = true
	local ok, err = pcall(function()
		local Native = require(GetScriptDirectory() .. "/lib/systems/outpost_native")
		local outpost = { _team = bot:GetTeam() == (TEAM_RADIANT or 2) and (TEAM_DIRE or 3) or (TEAM_RADIANT or 2) }
		function outpost.IsNull()
			return false
		end
		function outpost.GetUnitName()
			return "#DOTA_OutpostName_North"
		end
		function outpost.GetLocation()
			return Vector(3392, -449, 0)
		end
		function outpost.GetTeam(self)
			return self._team
		end
		local capture = nil
		bot.GetAbilityByName = function(_, name)
			return name == "ability_capture" and capture or nil
		end
		bot.GetActiveMode = function()
			return BOT_MODE_OUTPOST or 26
		end
		bot.GetActiveModeDesire = function()
			return 0.95
		end
		bot.GetTarget = function()
			return outpost
		end
		bot._loc = at or Vector(3392 + 139, -449, 0)
		Stub.printed = {}
		fn(Native, bot, outpost, {
			capture = function(ability)
				capture = ability
			end,
		})
	end)
	settings.Outpost_Native_Trial = was
	if not ok then
		error(tostring(err), 0)
	end
end

T.test("outpost trial wait: a skipped outpost is not rescued in the first 8s at it, then it is", function()
	withWaitingBot(nil, function(Native, bot, _, set)
		-- Game 120: an earlier rescue skipped the outpost, then every return was cut at secs=0.0 (why=skip).
		bot._outpostNativeSkips = { { x = 3392, y = -449, untilAt = 1500 + 100 } }
		for _, t in ipairs({ 1500, 1501, 1503, 1505.5, 1507, 1507.9 }) do
			Stub.time = t
			if t == 1503 then
				-- Shown and castable for a moment: captureMax keeps it.
				set.capture(Stub.newAbility("ability_capture", bot, false))
			elseif t == 1505.5 then
				set.capture(nil)
			end
			Native.Observe(bot)
			T.eq(printedLine("rescue why="), nil, "no rescue at t=" .. t)
		end
		local wait = printedLine("native-wait secs=0.0")
		T.ok(wait ~= nil, "native-wait from the first second")
		T.ok(
			wait ~= nil and string.find(wait, "dist=139 capture=nil lamp=nil active=- channel=no", 1, true) ~= nil,
			"the native-wait reads: " .. tostring(wait)
		)
		T.ok(wait ~= nil and string.find(wait, "held=skip", 1, true) ~= nil, "it holds the skip: " .. tostring(wait))
		T.ok(countPrinted("native-wait secs=") <= 8, "at most once per second")
		Stub.time = 1508.1
		Native.Observe(bot)
		local waitEnd = printedLine("native-wait-end")
		T.ok(
			waitEnd ~= nil and string.find(waitEnd, "why=time", 1, true) ~= nil,
			"the wait ends: " .. tostring(waitEnd)
		)
		T.ok(printedLine("rescue why=skip") ~= nil, "then the skip rescue goes")
		local exit = printedLine("native-exit why=rescue")
		T.ok(exit ~= nil and string.find(exit, "captureMax=ok", 1, true) ~= nil, "native-exit: " .. tostring(exit))
	end)
end)

T.test("outpost trial wait: capture= reads hidden / ok, and native-exit keeps the best (captureMax)", function()
	withWaitingBot(nil, function(Native, bot, _, set)
		Stub.time = 1500
		Native.Observe(bot)
		local hidden = Stub.newAbility("ability_capture", bot, false)
		hidden._hidden = true
		set.capture(hidden)
		Stub.time = 1502
		Native.Observe(bot)
		local wait = printedLine("native-wait secs=2.0")
		T.ok(wait ~= nil and string.find(wait, "capture=hidden", 1, true) ~= nil, "hidden: " .. tostring(wait))
		set.capture(nil)
		Stub.time = 1508.5
		Native.Observe(bot)
		local exit = printedLine("native-exit")
		T.ok(exit ~= nil and string.find(exit, "capture=nil captureMax=hidden", 1, true) ~= nil, tostring(exit))
	end)
end)

T.test("outpost trial wait: a skipped outpost 1000 away is rescued at once (no wait out of 200)", function()
	withWaitingBot(Vector(3392 + 1000, -449, 0), function(Native, bot)
		bot._outpostNativeSkips = { { x = 3392, y = -449, untilAt = 1500 + 100 } }
		Stub.time = 1500
		Native.Observe(bot)
		T.ok(printedLine("rescue why=skip") ~= nil, "rescued at once")
		T.eq(printedLine("native-wait"), nil, "no wait line")
	end)
end)

T.test("outpost trial wait: HP under 50% ends the wait, an enemy hero within 1200 pauses it", function()
	withWaitingBot(nil, function(Native, bot)
		Stub.time = 1500
		Native.Observe(bot)
		Stub.time = 1504
		Native.Observe(bot)
		T.eq(printedLine("rescue why="), nil, "no-progress is held while HP is fine")
		local wait = printedLine("held=no-progress")
		T.ok(wait ~= nil, "the native-wait line names the held rescue")
		bot._hp = bot:GetMaxHealth() * 0.4
		Stub.time = 1505
		Native.Observe(bot)
		local waitEnd = printedLine("native-wait-end")
		T.ok(waitEnd ~= nil and string.find(waitEnd, "why=low-hp", 1, true) ~= nil, "low-hp: " .. tostring(waitEnd))
		T.ok(printedLine("rescue why=low-hp") ~= nil, "the rescue goes at once")
	end)
	withWaitingBot(nil, function(Native, bot)
		Stub.time = 1500
		Native.Observe(bot)
		Stub.time = 1504
		Native.Observe(bot)
		for _, hero in ipairs(Stub.heroes) do
			if hero:GetTeam() ~= bot:GetTeam() then
				hero._loc = Vector(3392 + 139 + 800, -449, 0)
				break
			end
		end
		local enemy = nil
		for _, hero in ipairs(Stub.heroes) do
			if hero:GetTeam() ~= bot:GetTeam() then
				enemy = hero
				break
			end
		end
		local enemyWas = enemy._loc
		enemy._loc = Vector(3392 + 139 + 800, -449, 0)
		Stub.time = 1505
		Native.Observe(bot)
		Stub.time = 1505.5
		Native.Observe(bot)
		local waitEnd = printedLine("native-wait-end")
		T.ok(waitEnd ~= nil and string.find(waitEnd, "why=enemy", 1, true) ~= nil, "enemy: " .. tostring(waitEnd))
		T.ok(
			waitEnd ~= nil and string.find(waitEnd, "held=no-progress", 1, true) ~= nil,
			"names the rescue it held: " .. tostring(waitEnd)
		)
		T.eq(countPrinted("native-wait-end"), 1, "once per approach")
		-- The enemy leaves: the wait holds again on its own clock, then lets the rescue go after 8s at the outpost.
		enemy._loc = enemyWas
		local near = {}
		for _, hero in ipairs(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) do
			near[#near + 1] = hero:GetUnitName() .. "@" .. math.floor(hero._loc.x) .. "," .. math.floor(hero._loc.y)
		end
		T.eq(table.concat(near, " "), "", "no enemy near once it left")
		for _, t in ipairs({ 1506, 1507, 1507.9 }) do
			Stub.time = t
			Native.Observe(bot)
			T.eq(printedLine("rescue why="), nil, "held again at t=" .. t)
		end
		Stub.time = 1508.2
		Native.Observe(bot)
		local outpostLines = {}
		for _, line in ipairs(Stub.printed) do
			if string.find(tostring(line), "[SHy-OUTPOST]", 1, true) then
				outpostLines[#outpostLines + 1] = tostring(line)
			end
		end
		T.ok(
			printedLine("rescue why=no-progress") ~= nil,
			"the held rescue after 8s; rescue running="
				.. tostring(bot._watcherNativeRescue ~= nil)
				.. " lines:\n"
				.. table.concat(outpostLines, "\n")
		)
	end)
end)

T.test("outpost trial: on, a visit of Valve's outpost mode is logged from enter to exit", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 120 })
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	local was = settings.Outpost_Native_Trial
	settings.Outpost_Native_Trial = true
	local ok, err = pcall(function()
		local Native = require(GetScriptDirectory() .. "/lib/systems/outpost_native")
		T.eq(Native.TrialOn(), true, "the switch is read")
		-- The north outpost (unit name as logged before 7.42), neutral until captured.
		local outpost = { _team = TEAM_NEUTRAL or 4 }
		function outpost.IsNull()
			return false
		end
		function outpost.GetUnitName()
			return "#DOTA_OutpostName_North"
		end
		function outpost.GetLocation()
			return Vector(3392, -448, 0)
		end
		function outpost.GetTeam(self)
			return self._team
		end
		local mode, channeling = BOT_MODE_OUTPOST or 26, false
		local capture = {
			GetName = function()
				return "ability_capture"
			end,
			IsNull = function()
				return false
			end,
		}
		bot.GetActiveMode = function()
			return mode
		end
		bot.GetActiveModeDesire = function()
			return 0.4
		end
		bot.GetTarget = function()
			return outpost
		end
		bot.IsChanneling = function()
			return channeling
		end
		bot.IsCastingAbility = function()
			return false
		end
		bot.IsUsingAbility = function()
			return false
		end
		bot.GetCurrentActiveAbility = function()
			return channeling and capture or nil
		end
		bot.GetCurrentActionType = function()
			return channeling and 12 or 1
		end
		bot._loc = Vector(2000, -448, 0)
		Stub.printed = {}
		T.eq(Native.Observe(bot), false, "walking: no hold")
		local enter = printedLine("native-enter")
		T.ok(enter ~= nil, "native-enter")
		T.ok(enter ~= nil and string.find(enter, "src=target", 1, true) ~= nil, "the outpost from GetTarget()")
		Stub.time = 121
		bot._loc = Vector(3150, -448, 0)
		Native.Observe(bot)
		Stub.time = 122
		channeling = true
		T.eq(Native.Observe(bot), true, "a capture channel holds item orders")
		local channel = printedLine("native-channel ability=")
		T.ok(channel ~= nil and string.find(channel, "ability=ability_capture", 1, true) ~= nil, "native-channel")
		-- 6s later: still no rescue during the channel.
		Stub.time = 127.9
		T.eq(Native.Observe(bot), true, "still channelling")
		T.eq(printedLine("rescue why="), nil, "the channel is never cut")
		Stub.time = 128.1
		channeling = false
		outpost._team = bot:GetTeam()
		Native.Observe(bot)
		local channelEnd = printedLine("native-channel-end")
		T.ok(channelEnd ~= nil and string.find(channelEnd, "secs=6.1", 1, true) ~= nil, "native-channel-end secs=6.1")
		Stub.time = 129
		mode = BOT_MODE_LANING
		Native.Observe(bot)
		T.eq(printedLine("native-exit"), nil, "a short flip keeps the visit")
		Stub.time = 131.5
		Native.Observe(bot)
		local exit = printedLine("native-exit")
		T.ok(exit ~= nil, "native-exit after GRACE")
		T.ok(exit ~= nil and string.find(exit, "channel=yes", 1, true) ~= nil, "channel=yes")
		T.ok(
			exit ~= nil and string.find(exit, "owner=4->" .. tostring(bot:GetTeam()), 1, true) ~= nil,
			"owner before and after: " .. tostring(exit)
		)
	end)
	settings.Outpost_Native_Trial = was
	if not ok then
		error(tostring(err), 0)
	end
end)
