-- #627: WasRecentlyDamagedByAnyHero on a hero that is not our teammate. The engine refuses it and prints a console
-- warning for each call ("'CDOTA_Bot_Script::WasRecentlyDamagedByAnyHero' called on an entity (npc_dota_hero_sniper
-- ...) that is not a teammate!"): headless game 313 printed it 139 times (Sniper, Magnus, Invoker, Io), and 19
-- headless consoles since game 258 had it, up to 259 a game, on heroes of either team. #348 measured such warnings
-- costing the engine about 6 ms a frame when they came many times a second (bots/lib/systems/ability_guard.lua).
-- Install() wraps the method of the unit class (CDOTA_Bot_Script):
--   * a unit that is not a hero answers nil, as the wrapper in global_overrides.lua did before (a summon, ward or
--     building; docs/BOT_API_RUNTIME.md);
--   * a hero on another team answers false without asking the engine. Its answer to the refused read is not known;
--     WasRecentlyDamagedByHero on an enemy handle never read true (33 of 33 reads in game 069), so false is taken as
--     what the engine gave. The first refused read at each of the first PROBE_SITES call sites still asks the engine
--     once and prints the answer (engine=), so a game settles it. Callers read the value as a boolean (not x, x and,
--     x == true), so false and nil decide the same;
--   * our own heroes go to the engine as before.
-- While the [SHy-*] lines print (opts.log), each call site prints once:
--   [SHy-APIGUARD] t= <hero> WasRecentlyDamagedByAnyHero refused-read unit= at=<file:line> engine=<probe answer or ->
-- and, while refusals happen, a summary at most every 300 game seconds when the count changed:
--   [SHy-APIGUARD] t= <hero> WasRecentlyDamagedByAnyHero summary refused= sites= probes= probeTrue=
-- Install prints once: [SHy-APIGUARD] t= unit-guard installed=yes|no team= method= (why= when no).
-- Cost: our hero handles keep their teammate answer in a weak table, so a read costs one table read on top of the old
-- IsHero check; only a refused read with the log on looks up its call site.
local UnitReadGuard = {}

UnitReadGuard.METHOD = "WasRecentlyDamagedByAnyHero"
UnitReadGuard.ANSWER = false
UnitReadGuard.PROBE_SITES = 10
UnitReadGuard.SUMMARY_INTERVAL = 300
UnitReadGuard.count = 0

local mates = setmetatable({}, { __mode = "k" })
local logged = {}
local sites, probes, probeTrue = 0, 0, 0
local nextSummaryAt = -math.huge
local summaryCount = 0

-- Is the hero on our team? Unknown (a team read failed) counts as ours, so the old call goes ahead, and is not kept.
function UnitReadGuard.IsTeammate(unit, team)
	local cached = mates[unit]
	if cached ~= nil then
		return cached
	end
	local okUnit, unitTeam = pcall(unit.GetTeam, unit)
	local ourTeam = team
	if ourTeam == nil then
		local okOurs, value = pcall(GetTeam)
		ourTeam = okOurs and value or nil
	end
	if not okUnit or unitTeam == nil or ourTeam == nil then
		return true
	end
	local result = unitTeam == ourTeam
	mates[unit] = result
	return result
end

-- The first calling line outside this file, as path:line below bots/. The game's bot VM has no debug library (game 136;
-- every unseen-read line says from=?), so the line comes from the position error() adds to its message.
function UnitReadGuard.CallSite()
	for level = 2, 10 do
		local _, where = pcall(error, "", level)
		if type(where) == "string" and where ~= "" and string.find(where, "unit_read_guard", 1, true) == nil then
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
	if now < nextSummaryAt or UnitReadGuard.count == summaryCount then
		return
	end
	nextSummaryAt = now + UnitReadGuard.SUMMARY_INTERVAL
	summaryCount = UnitReadGuard.count
	pcall(
		print,
		string.format(
			"[SHy-APIGUARD] t=%.0f %s %s summary refused=%d sites=%d probes=%d probeTrue=%d",
			now,
			botName,
			UnitReadGuard.METHOD,
			UnitReadGuard.count,
			sites,
			probes,
			probeTrue
		)
	)
end

local function Refused(unit, original, interval)
	local at = UnitReadGuard.CallSite()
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
		if probes < UnitReadGuard.PROBE_SITES then
			probes = probes + 1
			local ok, value = pcall(original, unit, interval)
			engine = ok and tostring(value) or "error"
			if ok and value == true then
				probeTrue = probeTrue + 1
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-APIGUARD] t=%.0f %s %s refused-read unit=%s at=%s engine=%s",
				DotaTime(),
				botName,
				UnitReadGuard.METHOD,
				ShortName(unit),
				at,
				engine
			)
		)
	end
	MaybeSummary(botName)
end

-- Wraps the unit class once. opts.team: ours (nil: GetTeam() at the first read of each hero); opts.log: print the
-- refused-read lines and probe the engine (global_overrides.lua passes DebugLogOn()).
function UnitReadGuard.Install(UnitClass, opts)
	opts = opts or {}
	local method = UnitReadGuard.METHOD
	if UnitClass == nil or UnitClass[method] == nil then
		pcall(
			print,
			string.format("[SHy-APIGUARD] t=%.0f unit-guard installed=no why=no-method method=%s", DotaTime(), method)
		)
		return false
	end
	if UnitClass._unitReadGuardInstalled then
		return false
	end
	UnitClass._unitReadGuardInstalled = true
	local original = UnitClass[method]
	local team = opts.team
	local log = opts.log ~= false
	UnitClass[method] = function(self, interval)
		if not self:IsHero() then
			return nil
		end
		if UnitReadGuard.IsTeammate(self, team) then
			return original(self, interval)
		end
		UnitReadGuard.count = UnitReadGuard.count + 1
		if log then
			Refused(self, original, interval)
		end
		return UnitReadGuard.ANSWER
	end
	local logTeam = team
	if logTeam == nil then
		local ok, value = pcall(GetTeam)
		logTeam = ok and value or 0
	end
	pcall(
		print,
		string.format(
			"[SHy-APIGUARD] t=%.0f unit-guard installed=yes team=%d method=%s",
			DotaTime(),
			logTeam or 0,
			method
		)
	)
	return true
end

-- Tests.
function UnitReadGuard.Reset()
	mates = setmetatable({}, { __mode = "k" })
	logged = {}
	sites, probes, probeTrue = 0, 0, 0
	nextSummaryAt = -math.huge
	summaryCount = 0
	UnitReadGuard.count = 0
end

return UnitReadGuard
