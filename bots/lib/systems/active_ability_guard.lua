-- #348: GetCurrentActiveAbility on a unit that is not a bot. The engine refuses it and prints a console warning for
-- each call ("'CDOTA_Bot_Script::GetCurrentActiveAbility' called on an entity (npc_dota_roshan ...) that isn't a bot!").
-- Headless consoles of 2026-12-28/29 (30 of them): 708 such warnings, 4 to 65 a game, all on non-hero units of the
-- neutral team that cast spells: Roshan 541, mud golem 89, ogre seal 19, ogre mauler 18, black dragon 18, ancient frog
-- mage 16, radigull 4, ice shaman 3. Heroes read fine, a human's hero too (the [SHy-HUMAN] objective lines print its
-- active spell). #348 measured such warnings costing the engine about 6 ms a frame when they came many times a second
-- (bots/lib/systems/ability_guard.lua).
-- Install() wraps the method of the unit class (CDOTA_Bot_Script):
--   * a hero (ours or theirs, illusions too) goes to the engine as before;
--   * a unit that is not a hero and not on our team (Roshan, a neutral creep, an enemy summon) answers nil without
--     asking the engine: "no active ability", which every caller already handles (activeAbility ~= nil and ...). The
--     first refused read at each of the first PROBE_SITES call sites still asks the engine once and prints its answer
--     (engine=), so a game shows what the refused read gave;
--   * a non-hero on our team (a summon, a dominated creep) goes to the engine as before (no refusal seen on one).
-- While the [SHy-*] lines print (opts.log), each call site prints once:
--   [SHy-APIGUARD] t= <hero> GetCurrentActiveAbility refused-read unit= at=<file:line> engine=<probe answer or ->
-- and, while refusals happen, a summary at most every 300 game seconds when the count changed:
--   [SHy-APIGUARD] t= <hero> GetCurrentActiveAbility summary refused= sites= probes= probeNonNil=
-- Install prints once: [SHy-APIGUARD] t= active-guard installed=yes|no team= method= (why= when no).
-- Cost: whether a handle is a hero is kept in a weak table, so a hero's read (nearly all of them: bot:...) costs one
-- table read; a non-hero read (only while it casts, a few dozen a game) also reads its team. Only a refused read with
-- the log on looks up its call site.
-- The call-site lookup is the one of bots/lib/systems/unit_read_guard.lua (#627, PR #631); the two can share it once
-- both are on main.
local ActiveAbilityGuard = {}

ActiveAbilityGuard.METHOD = "GetCurrentActiveAbility"
ActiveAbilityGuard.PROBE_SITES = 10
ActiveAbilityGuard.SUMMARY_INTERVAL = 300
ActiveAbilityGuard.count = 0

local heroes = setmetatable({}, { __mode = "k" })
local logged = {}
local sites, probes, probeNonNil = 0, 0, 0
local nextSummaryAt = -math.huge
local summaryCount = 0

-- Is the unit a hero? Kept per handle (a unit never stops being one). A failed read counts as a hero (the old call goes
-- ahead) and is not kept.
local function IsHeroUnit(unit)
	local cached = heroes[unit]
	if cached ~= nil then
		return cached
	end
	local ok, value = pcall(unit.IsHero, unit)
	if not ok then
		return true
	end
	value = value == true
	heroes[unit] = value
	return value
end

-- Should the read be answered here (a non-hero not on our team)? Its team is read each time: a dominated creep changes
-- team. Unknown (a team read failed) goes to the engine.
function ActiveAbilityGuard.Refuses(unit, team)
	if IsHeroUnit(unit) then
		return false
	end
	local okUnit, unitTeam = pcall(unit.GetTeam, unit)
	local ourTeam = team
	if ourTeam == nil then
		local okOurs, value = pcall(GetTeam)
		ourTeam = okOurs and value or nil
	end
	if not okUnit or unitTeam == nil or ourTeam == nil then
		return false
	end
	return unitTeam ~= ourTeam
end

-- The first calling line outside this file, as path:line below bots/. The game's bot VM has no debug library
-- (game 136), so the line comes from the position error() adds to its message (as in unit_read_guard.lua, #627).
function ActiveAbilityGuard.CallSite()
	for level = 2, 10 do
		local _, where = pcall(error, "", level)
		-- The file name with its separator, so a caller named test_active_ability_guard.lua is not skipped.
		if type(where) == "string" and where ~= "" and string.find(where, "[/\\]active_ability_guard%.lua:") == nil then
			where = string.gsub(where, ":%s*$", "")
			where = string.gsub(where, "^.*[/\\]bots[/\\]", "")
			where = string.gsub(where, "^bots[/\\]", "")
			return where
		end
	end
	return "?"
end

local function ShortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	if not ok or name == nil then
		return "?"
	end
	return (string.gsub(tostring(name), "^npc_dota_hero_", ""))
end

local function BotName()
	local ok, bot = pcall(GetBot)
	if not ok or bot == nil then
		return "?"
	end
	return ShortName(bot)
end

local function MaybeSummary(botName)
	local now = DotaTime()
	if now < nextSummaryAt or ActiveAbilityGuard.count == summaryCount then
		return
	end
	nextSummaryAt = now + ActiveAbilityGuard.SUMMARY_INTERVAL
	summaryCount = ActiveAbilityGuard.count
	pcall(
		print,
		string.format(
			"[SHy-APIGUARD] t=%.0f %s %s summary refused=%d sites=%d probes=%d probeNonNil=%d",
			now,
			botName,
			ActiveAbilityGuard.METHOD,
			ActiveAbilityGuard.count,
			sites,
			probes,
			probeNonNil
		)
	)
end

local function ProbeText(ok, value)
	if not ok then
		return "error"
	end
	if value == nil then
		return "nil"
	end
	local okName, name = pcall(function()
		return value:GetName()
	end)
	return okName and tostring(name) or tostring(value)
end

local function Refused(unit, original)
	local at = ActiveAbilityGuard.CallSite()
	local botName = BotName()
	-- No line number: one line per bot instead of one for the whole team.
	local key = at
	if at == "?" then
		key = "?@" .. botName
	end
	if not logged[key] then
		logged[key] = true
		sites = sites + 1
		local engine = "-"
		if probes < ActiveAbilityGuard.PROBE_SITES then
			probes = probes + 1
			local ok, value = pcall(original, unit)
			engine = ProbeText(ok, value)
			if ok and value ~= nil then
				probeNonNil = probeNonNil + 1
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-APIGUARD] t=%.0f %s %s refused-read unit=%s at=%s engine=%s",
				DotaTime(),
				botName,
				ActiveAbilityGuard.METHOD,
				ShortName(unit),
				at,
				engine
			)
		)
	end
	MaybeSummary(botName)
end

-- Wraps the unit class once. opts.team: ours (nil: GetTeam() at each non-hero read); opts.log: print the refused-read
-- lines and probe the engine (global_overrides.lua passes DebugLogOn()).
function ActiveAbilityGuard.Install(UnitClass, opts)
	opts = opts or {}
	local method = ActiveAbilityGuard.METHOD
	if UnitClass == nil or UnitClass[method] == nil then
		pcall(
			print,
			string.format("[SHy-APIGUARD] t=%.0f active-guard installed=no why=no-method method=%s", DotaTime(), method)
		)
		return false
	end
	if UnitClass._activeAbilityGuardInstalled then
		return false
	end
	UnitClass._activeAbilityGuardInstalled = true
	local original = UnitClass[method]
	local team = opts.team
	local log = opts.log ~= false
	UnitClass[method] = function(self, ...)
		if self == nil or not ActiveAbilityGuard.Refuses(self, team) then
			return original(self, ...)
		end
		ActiveAbilityGuard.count = ActiveAbilityGuard.count + 1
		if log then
			Refused(self, original)
		end
		return nil
	end
	local logTeam = team
	if logTeam == nil then
		local ok, value = pcall(GetTeam)
		logTeam = ok and value or 0
	end
	pcall(
		print,
		string.format(
			"[SHy-APIGUARD] t=%.0f active-guard installed=yes team=%d method=%s",
			DotaTime(),
			logTeam or 0,
			method
		)
	)
	return true
end

-- Tests.
function ActiveAbilityGuard.Reset()
	heroes = setmetatable({}, { __mode = "k" })
	logged = {}
	sites, probes, probeNonNil = 0, 0, 0
	nextSummaryAt = -math.huge
	summaryCount = 0
	ActiveAbilityGuard.count = 0
end

return ActiveAbilityGuard
