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
