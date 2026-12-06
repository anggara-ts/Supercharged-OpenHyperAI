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
	T.ok(printed("[SHy-OUTPOST]") and printed("native-trial on"), "native-trial on is logged")
end)

T.test("outpost trial: off (or unset), our outpost mode as before", function()
	for _, value in ipairs({ false, "nil" }) do
		local callbacks = loadWith(value ~= "nil" and value or nil)
		T.eq(type(callbacks.GetDesire), "function", "GetDesire, setting " .. tostring(value))
		T.eq(type(callbacks.Think), "function", "Think, setting " .. tostring(value))
		T.ok(printed("native-trial off"), "native-trial off is logged, setting " .. tostring(value))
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
