-- #348: cooldown reads on an ability or item that is not our team's. The engine refuses them with a console warning
-- ("'CDOTABaseAbility_BotScript::GetCooldownTimeRemaining' called on an ability that is not a teammate!", the same for
-- GetCooldown, game 107) and the read gives 0 (GetCooldownTimeRemaining, game 067) or nothing (GetCooldown, game 068).
-- Live game 236: the warnings came many times a second whenever enemy heroes were in sight, and the CPU per frame went
-- up about 6 ms from minute 10 while our own timed script time stayed flat (the warnings cost the engine, not us).
-- Install() wraps both methods of the ability class: for a handle whose caster is not on our team it answers 0
-- without asking the engine, and prints once per calling line (only while the [SHy-*] lines print):
--   [SHy-APIGUARD] t= <method> refused-read spell= caster= at=<file:line>
-- Install prints once whether it wrapped anything:
--   [SHy-APIGUARD] t= installed=yes team= methods=
--   [SHy-APIGUARD] t= installed=no why=
-- While refusals happen it prints a summary at most every 300 game seconds when the count changed:
--   [SHy-APIGUARD] t= summary refused= sites=
-- The caster's team is cached per handle (weak keys), so the guard costs one table read per call after the first.
local AbilityGuard = {}

-- The methods whose read the engine refuses on a handle that is not our team's, and the answer that read gave.
AbilityGuard.METHODS = { GetCooldownTimeRemaining = 0, GetCooldown = 0 }

local SUMMARY_INTERVAL = 300
local ours = setmetatable({}, { __mode = "k" })
local logged = {}
local sites = 0
local nextSummaryAt = -math.huge
local summaryCount = 0
AbilityGuard.count = 0

-- Is the handle our team's (its caster on our team)? Unknown (no caster read) counts as ours: the old call goes ahead.
function AbilityGuard.IsOurs(ability, team)
	team = team or GetTeam()
	local cached = ours[ability]
	if cached ~= nil then
		return cached
	end
	local ok, caster = pcall(ability.GetCaster, ability)
	local result = true
	if ok and caster ~= nil then
		local okTeam, casterTeam = pcall(caster.GetTeam, caster)
		if okTeam and casterTeam ~= nil and casterTeam ~= team then
			result = false
		end
	end
	ours[ability] = result
	return result
end

-- The first calling line outside this file (and outside C functions), as path:line below bots/.
local function CallSite()
	if debug == nil or debug.getinfo == nil then
		return "?"
	end
	for level = 2, 12 do
		local ok, info = pcall(debug.getinfo, level, "Sl")
		if not ok or info == nil then
			break
		end
		local src = tostring(info.short_src or info.source or "?")
		if info.what ~= "C" and string.find(src, "ability_guard", 1, true) == nil then
			src = string.gsub(src, "^.*[/\\]bots[/\\]", "")
			return src .. ":" .. tostring(info.currentline or "?")
		end
	end
	return "?"
end

local function Refused(method, ability)
	AbilityGuard.count = AbilityGuard.count + 1
	local at = CallSite()
	local key = method .. "@" .. at
	if logged[key] then
		return
	end
	logged[key] = true
	sites = sites + 1
	local okName, name = pcall(ability.GetName, ability)
	local caster = "?"
	pcall(function()
		caster = string.gsub(ability:GetCaster():GetUnitName(), "npc_dota_hero_", "")
	end)
	pcall(
		print,
		string.format(
			"[SHy-APIGUARD] t=%.0f %s refused-read spell=%s caster=%s at=%s",
			DotaTime(),
			method,
			okName and tostring(name) or "?",
			tostring(caster),
			at
		)
	)
end

-- Called on a refused read only (no extra engine call on the reads that go through): at most once per 300 game
-- seconds, when the count changed since the last summary.
local function MaybeSummary()
	local now = DotaTime()
	if now < nextSummaryAt or AbilityGuard.count == summaryCount then
		return
	end
	nextSummaryAt = now + SUMMARY_INTERVAL
	summaryCount = AbilityGuard.count
	pcall(print, string.format("[SHy-APIGUARD] t=%.0f summary refused=%d sites=%d", now, AbilityGuard.count, sites))
end

-- Wraps the ability class (CDOTABaseAbility_BotScript) once. team: ours (nil: GetTeam() at each read).
function AbilityGuard.Install(AbilityClass, team)
	if AbilityClass == nil then
		pcall(print, string.format("[SHy-APIGUARD] t=%.0f installed=no why=no-class", DotaTime()))
		return false
	end
	if AbilityClass._abilityGuardInstalled then
		return false
	end
	local missing = nil
	for method in pairs(AbilityGuard.METHODS) do
		if AbilityClass[method] == nil then
			missing = method
			break
		end
	end
	if missing ~= nil then
		pcall(print, string.format("[SHy-APIGUARD] t=%.0f installed=no why=missing-%s", DotaTime(), missing))
		return false
	end
	AbilityClass._abilityGuardInstalled = true
	local wrapped = 0
	for method, answer in pairs(AbilityGuard.METHODS) do
		local original = AbilityClass[method]
		AbilityClass[method] = function(self, ...)
			if self ~= nil and not AbilityGuard.IsOurs(self, team) then
				Refused(method, self)
				MaybeSummary()
				return answer
			end
			return original(self, ...)
		end
		wrapped = wrapped + 1
	end
	if wrapped == 0 then
		pcall(print, string.format("[SHy-APIGUARD] t=%.0f installed=no why=no-methods", DotaTime()))
		return false
	end
	local logTeam = team
	if logTeam == nil then
		local ok, value = pcall(GetTeam)
		logTeam = ok and value or 0
	end
	pcall(print, string.format("[SHy-APIGUARD] t=%.0f installed=yes team=%d methods=%d", DotaTime(), logTeam, wrapped))
	return true
end

-- Tests.
function AbilityGuard.Reset()
	ours = setmetatable({}, { __mode = "k" })
	logged = {}
	sites = 0
	nextSummaryAt = -math.huge
	summaryCount = 0
	AbilityGuard.count = 0
end

return AbilityGuard
