-- #348: cooldown reads on an ability or item that is not our team's. The engine refuses them with a console warning
-- ("'CDOTABaseAbility_BotScript::GetCooldownTimeRemaining' called on an ability that is not a teammate!", the same for
-- GetCooldown, game 107) and the read gives 0 (GetCooldownTimeRemaining, game 067) or nothing (GetCooldown, game 068).
-- Live game 236: the warnings came many times a second whenever enemy heroes were in sight, and the CPU per frame went
-- up about 6 ms from minute 10 while our own timed script time stayed flat (the warnings cost the engine, not us).
-- Install() wraps both methods of the ability class: for a handle whose caster is not on our team it answers 0
-- without asking the engine, and prints once per calling line (only while the [SHy-*] lines print):
--   [SHy-APIGUARD] t= <method> refused-read spell= caster= at=<file:line>
-- The caster's team is cached per handle (weak keys), so the guard costs one table read per call after the first.
local AbilityGuard = {}

-- The methods whose read the engine refuses on a handle that is not our team's, and the answer that read gave.
AbilityGuard.METHODS = { GetCooldownTimeRemaining = 0, GetCooldown = 0 }

local ours = setmetatable({}, { __mode = "k" })
local logged = {}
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

-- Wraps the ability class (CDOTABaseAbility_BotScript) once. team: ours (nil: GetTeam() at each read).
function AbilityGuard.Install(AbilityClass, team)
	if AbilityClass == nil or AbilityClass._abilityGuardInstalled then
		return false
	end
	AbilityClass._abilityGuardInstalled = true
	for method, answer in pairs(AbilityGuard.METHODS) do
		local original = AbilityClass[method]
		if original ~= nil then
			AbilityClass[method] = function(self, ...)
				if self ~= nil and not AbilityGuard.IsOurs(self, team) then
					Refused(method, self)
					return answer
				end
				return original(self, ...)
			end
		end
	end
	return true
end

-- Tests.
function AbilityGuard.Reset()
	ours = setmetatable({}, { __mode = "k" })
	logged = {}
	AbilityGuard.count = 0
end

return AbilityGuard
