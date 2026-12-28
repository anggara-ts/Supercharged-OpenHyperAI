-- bots/lib/systems/unit_read_guard.lua (#627): WasRecentlyDamagedByAnyHero on a hero not on our team is answered false
-- without the engine (which refuses it with a console warning per call, headless game 313: 139 warnings), a unit that is
-- not a hero still gets nil, and our own heroes ask the engine. The first refused read at a call site prints one
-- [SHy-APIGUARD] refused-read line naming the line, and probes the engine once (engine=).
local T = ...

local GUARD = "/lib/systems/unit_read_guard"

-- Puts a counting engine method on the class before global_overrides.lua wraps it.
local function load(engineAnswer)
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 1600 })
	local calls = { n = 0 }
	CDOTA_Bot_Script.WasRecentlyDamagedByAnyHero = function()
		calls.n = calls.n + 1
		return engineAnswer
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	return calls, require(GetScriptDirectory() .. GUARD)
end

local function lines(text)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("recent hero damage: our heroes ask the engine, an enemy hero gets false, a non-hero nil (#627)", function()
	local calls, Guard = load(true)
	Guard.PROBE_SITES = 1
	local bot = GetBot()
	local ally = GetTeamMember(2)
	local enemy = T.stub.teams[GetOpposingTeam()][1]
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = GetOpposingTeam() })
	T.eq(bot:WasRecentlyDamagedByAnyHero(2), true, "our own hero: the engine's answer")
	T.eq(ally:WasRecentlyDamagedByAnyHero(2), true, "a teammate: the engine's answer")
	T.eq(calls.n, 2)
	T.eq(creep:WasRecentlyDamagedByAnyHero(2), nil, "not a hero: nil, as before #627")
	T.eq(calls.n, 2, "no engine call for a creep")
	T.eq(#lines("refused-read"), 0, "nothing refused yet")

	local function site(unit)
		local value = unit:WasRecentlyDamagedByAnyHero(3) -- not a tail call: the frame must stay
		return value
	end
	T.eq(site(enemy), false, "an enemy hero: false, not the engine's true")
	T.eq(calls.n, 3, "the first refused read at a call site probes the engine once")
	local refused = lines("WasRecentlyDamagedByAnyHero refused-read")
	T.eq(#refused, 1)
	T.ok(
		string.find(refused[1], "unit=" .. string.gsub(enemy:GetUnitName(), "npc_dota_hero_", ""), 1, true),
		refused[1]
	)
	T.ok(string.find(refused[1], "test_recent_damage_guard%.lua:%d+ engine=true$") ~= nil, refused[1])
	T.ok(
		string.find(refused[1], " lina WasRecentlyDamagedByAnyHero", 1, true) ~= nil,
		"the calling bot: " .. refused[1]
	)
	for _ = 1, 3 do
		site(enemy)
	end
	T.eq(calls.n, 3, "no engine call after the probe")
	T.eq(#lines("refused-read"), 1, "no repeat from the same call site")

	local other = T.stub.teams[GetOpposingTeam()][2]
	local value = other:WasRecentlyDamagedByAnyHero(1) -- a second call site
	T.eq(value, false)
	T.eq(#lines("refused-read"), 2, "a new call site prints once")
	T.eq(calls.n, 3, "the probe budget (PROBE_SITES = 1) is spent: engine=-")
	T.ok(string.find(lines("refused-read")[2], "engine=%-$") ~= nil, lines("refused-read")[2])
	T.eq(Guard.count, 5)
	T.eq(#lines("WasRecentlyDamagedByAnyHero summary refused=1 sites=1 probes=1 probeTrue=1"), 1, "first summary")

	T.eq(bot:WasRecentlyDamagedByAnyHero(2), true, "our hero still asks after the refusals")
	T.eq(calls.n, 4)
	T.eq(#lines("unit-guard installed=yes"), 1, "installed once")
end)

T.test("recent hero damage: with the [SHy-*] lines off an enemy read prints nothing and never probes (#627)", function()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 60 })
	local Guard = require(GetScriptDirectory() .. GUARD)
	Guard.Reset()
	local calls = 0
	local Class = {}
	Class.__index = Class
	function Class.WasRecentlyDamagedByAnyHero()
		calls = calls + 1
		return true
	end
	function Class.IsHero()
		return true
	end
	function Class:GetTeam()
		return self.team
	end
	function Class.GetUnitName()
		return "npc_dota_hero_sniper"
	end
	T.eq(Guard.Install(Class, { team = 2, log = false }), true)
	T.eq(Guard.Install(Class, { team = 2, log = false }), false, "once")
	local mine = setmetatable({ team = 2 }, Class)
	local theirs = setmetatable({ team = 3 }, Class)
	T.eq(mine:WasRecentlyDamagedByAnyHero(1), true)
	T.eq(theirs:WasRecentlyDamagedByAnyHero(1), false)
	T.eq(theirs:WasRecentlyDamagedByAnyHero(1), false)
	T.eq(calls, 1, "only our hero reached the engine")
	T.eq(#lines("refused-read"), 0)
	T.eq(Guard.count, 2)
	-- A hero whose team does not read: the old call goes ahead.
	local unknown = setmetatable({}, Class)
	T.eq(unknown:WasRecentlyDamagedByAnyHero(1), true)
	T.eq(calls, 2)
end)

T.test("recent hero damage: global_overrides installs the guard (#627)", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	T.ok(src:find('lib/systems/unit_read_guard").Install(CDOTA_Bot_Script, { log = DebugLogOn() })', 1, true) ~= nil)
end)
