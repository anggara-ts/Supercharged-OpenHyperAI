-- bots/lib/systems/active_ability_guard.lua (#348): GetCurrentActiveAbility on a non-hero that is not on our team
-- (Roshan, a neutral creep) is answered nil without the engine, which refuses it with a console warning per call
-- ("isn't a bot", headless consoles: 708 in 30 games). Heroes of either team and our own non-heroes still ask the
-- engine.
-- The first refused read at a call site prints one [SHy-APIGUARD] refused-read line naming the line, and probes the
-- engine once (engine=).
local T = ...

local GUARD = "/lib/systems/active_ability_guard"

-- Puts a counting engine method on the class before global_overrides.lua wraps it.
local function load(engineAnswer)
	T.stub.reset({ hero = "npc_dota_hero_necrolyte", time = 1600 })
	local calls = { n = 0 }
	CDOTA_Bot_Script.GetCurrentActiveAbility = function()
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

T.test("active ability: heroes and our non-heroes ask the engine, Roshan and neutrals get nil (#348)", function()
	local spell = {
		GetName = function()
			return "roshan_slam"
		end,
	}
	local calls, Guard = load(spell)
	Guard.PROBE_SITES = 1
	local bot = GetBot()
	local enemy = T.stub.teams[GetOpposingTeam()][1]
	local ourCreep = T.stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = GetTeam() })
	local roshan = T.stub.newUnit({ name = "npc_dota_roshan", team = TEAM_NEUTRAL })
	local golem = T.stub.newUnit({ name = "npc_dota_neutral_mud_golem", team = TEAM_NEUTRAL })
	T.eq(bot:GetCurrentActiveAbility(), spell, "our own hero: the engine's answer")
	T.eq(enemy:GetCurrentActiveAbility(), spell, "an enemy hero: the engine's answer (heroes are not refused)")
	T.eq(ourCreep:GetCurrentActiveAbility(), spell, "our own non-hero: the engine's answer")
	T.eq(calls.n, 3)
	T.eq(#lines("refused-read"), 0, "nothing refused yet")

	local function site(unit)
		local value = unit:GetCurrentActiveAbility() -- not a tail call: the frame must stay
		return value
	end
	T.eq(site(roshan), nil, "Roshan: nil, not the engine's answer")
	T.eq(calls.n, 4, "the first refused read at a call site probes the engine once")
	local refused = lines("GetCurrentActiveAbility refused-read")
	T.eq(#refused, 1)
	T.ok(string.find(refused[1], "unit=npc_dota_roshan", 1, true) ~= nil, refused[1])
	T.ok(string.find(refused[1], "test_active_ability_guard%.lua:%d+ engine=roshan_slam$") ~= nil, refused[1])
	local byBot = string.find(refused[1], " necrolyte GetCurrentActiveAbility", 1, true) ~= nil
	T.ok(byBot, "the calling bot: " .. refused[1])
	for _ = 1, 3 do
		site(golem)
	end
	T.eq(calls.n, 4, "no engine call after the probe")
	T.eq(#lines("refused-read"), 1, "no repeat from the same call site")

	local value = golem:GetCurrentActiveAbility() -- a second call site
	T.eq(value, nil)
	T.eq(#lines("refused-read"), 2, "a new call site prints once")
	T.eq(calls.n, 4, "the probe budget (PROBE_SITES = 1) is spent: engine=-")
	T.ok(string.find(lines("refused-read")[2], "engine=%-$") ~= nil, lines("refused-read")[2])
	T.eq(Guard.count, 5)
	T.eq(#lines("GetCurrentActiveAbility summary refused=1 sites=1 probes=1 probeNonNil=1"), 1, "first summary")

	T.eq(bot:GetCurrentActiveAbility(), spell, "our hero still asks after the refusals")
	T.eq(calls.n, 5)
	T.eq(#lines("active-guard installed=yes"), 1, "installed once")
end)

T.test("active ability: with the [SHy-*] lines off a refused read prints nothing and never probes (#348)", function()
	T.stub.reset({ hero = "npc_dota_hero_necrolyte", time = 60 })
	local Guard = require(GetScriptDirectory() .. GUARD)
	Guard.Reset()
	local calls = 0
	local Class = {}
	Class.__index = Class
	function Class.GetCurrentActiveAbility()
		calls = calls + 1
		return "spell"
	end
	function Class:IsHero()
		return self.hero
	end
	function Class:GetTeam()
		return self.team
	end
	function Class.GetUnitName()
		return "npc_dota_roshan"
	end
	T.eq(Guard.Install(Class, { team = 2, log = false }), true)
	T.eq(Guard.Install(Class, { team = 2, log = false }), false, "once")
	local ourHero = setmetatable({ team = 2, hero = true }, Class)
	local theirHero = setmetatable({ team = 3, hero = true }, Class)
	local roshan = setmetatable({ team = 4, hero = false }, Class)
	T.eq(ourHero:GetCurrentActiveAbility(), "spell")
	T.eq(theirHero:GetCurrentActiveAbility(), "spell")
	T.eq(roshan:GetCurrentActiveAbility(), nil)
	T.eq(roshan:GetCurrentActiveAbility(), nil)
	T.eq(calls, 2, "only the heroes reached the engine")
	T.eq(#lines("refused-read"), 0)
	T.eq(Guard.count, 2)
	-- A dominated creep joins our team: its team is read at each read, so it asks the engine then.
	roshan.team = 2
	T.eq(roshan:GetCurrentActiveAbility(), "spell")
	-- A non-hero whose team does not read: the old call goes ahead.
	local unknown = setmetatable({ hero = false }, Class)
	T.eq(unknown:GetCurrentActiveAbility(), "spell")
	T.eq(calls, 4)
end)

T.test("active ability: global_overrides installs the guard (#348)", function()
	local src = T.read("bots/lib/systems/global_overrides.lua")
	T.ok(src:find('require(GetScriptDirectory() .. "/lib/systems/active_ability_guard")', 1, true) ~= nil)
	T.ok(src:find("ActiveAbilityGuard.Install(CDOTA_Bot_Script, { log = DebugLogOn() })", 1, true) ~= nil)
end)
