-- #538: Customize.Debug_Log, the [SHy-*] console switch in bots/lib/systems/global_overrides.lua's print wrapper.
local T = ...

local function load(forced)
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	rawset(_G, "OHA_DEBUG_LOG", forced)
	return require(GetScriptDirectory() .. "/lib/systems/global_overrides")
end

local function count(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) ~= nil then
			n = n + 1
		end
	end
	return n
end

local function printAll()
	print("[SHy-PUSH] t=600 lina push-start lane=1")
	print("[SHy-BUILD] version=2026.12.21-abc commit=abc branch=main dirty=false")
	print("[SHy-MATCH] lina team=2 t=0.0 version=v0.15")
	print("[SHy-ERROR] t=600.0 lina SkillsComplement: boom")
	print("a line of the game's own")
end

T.test("debug log: off prints only the build, match and error lines", function()
	local GlobalOverrides = load(false)
	T.eq(GlobalOverrides.DebugLogOn(), false, "switch")
	printAll()
	T.eq(count("[SHy-PUSH]"), 0, "a decision line is dropped")
	T.eq(count("[SHy-BUILD]"), 1, "build line")
	T.eq(count("[SHy-MATCH]"), 1, "match line")
	T.eq(count("[SHy-ERROR]"), 1, "error line")
	T.eq(count("a line of the game's own"), 1, "a line without the [SHy- prefix is not touched")
end)

T.test("debug log: on prints every line", function()
	local GlobalOverrides = load(true)
	T.eq(GlobalOverrides.DebugLogOn(), true, "switch")
	printAll()
	T.eq(count("[SHy-PUSH]"), 1, "decision line")
	T.eq(count("[SHy-ERROR]"), 1, "error line")
end)

T.test("debug log: the shipped general.lua turns it off (Workshop copy)", function()
	local GlobalOverrides = load(nil)
	T.eq(GlobalOverrides.DebugLogOn(), false, "Customize.Debug_Log = false in bots/customize/general.lua")
	printAll()
	T.eq(count("[SHy-PUSH]"), 0, "decision line dropped")
	local src = T.read("bots/customize/general.lua")
	T.ok(src:find("\nCustomize.Debug_Log = false\n", 1, true) ~= nil, "the shipped default is false")
end)

T.test("debug log: unset, it follows the build (on with build_info.lua, off without)", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	T.ok(src:find("version.commit ~= nil", 1, true) ~= nil, "the fallback reads the commit build_info.lua gives")
	T.ok(src:find("settings.Enable ~= false", 1, true) ~= nil, "Customize.Enable = false ignores the switch")
end)
