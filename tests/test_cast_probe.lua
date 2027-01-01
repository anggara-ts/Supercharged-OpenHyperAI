-- bots/lib/systems/cast_probe.lua (#47): the ready line once per spell, the cast line at most every 3 s per spell.
local T = ...

local function count(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("cast probe: one ready line per spell, cast lines throttled", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_mars", time = 600 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/cast_probe"] = nil
	local Probe = require(GetScriptDirectory() .. "/lib/systems/cast_probe")
	Probe.Ready(bot, "MARS", "bulwark", nil)
	Probe.Ready(bot, "MARS", "bulwark", nil)
	T.eq(count("[SHy-MARS] t=600 mars bulwark-ready"), 1, "one ready line")
	Probe.Cast(bot, "MARS", "bulwark", "on=false")
	Probe.Cast(bot, "MARS", "bulwark", "on=false")
	T.eq(count("mars bulwark-cast on=false"), 1, "a second cast in the same second is not printed")
	Probe.Cast(bot, "MARS", "spear", "x")
	T.eq(count("mars spear-cast x"), 1, "another spell has its own clock")
	T.stub.time = 604
	Probe.Cast(bot, "MARS", "bulwark", "on=true")
	T.eq(count("mars bulwark-cast on=true"), 1, "printed again after 3 s")
end)
