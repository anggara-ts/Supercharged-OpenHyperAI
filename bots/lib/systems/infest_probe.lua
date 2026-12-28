-- What the engine shows while a Life Stealer is inside a creep (#14). A bot can neither steer that creep nor come out of
-- it (docs/BOT_API_RUNTIME.md, "Inside a creep"); a player can do both. The maintainer plays him once to show it
-- (2026-12-26: "should i use lifestealer to demonstrate takeover and consume?"), so the log says which unit casts what
-- and what the creep carries meanwhile. A bot's stay prints the same lines to compare. Log only, no decision reads it.
--   [SHy-LIFESTEALER] t= life_stealer infest-probe who=human|bot host=<unit, - outside> team= pid= hero=<his spells>
--       creep=<every ability of the host> heroMods= creepMods=                       when one of these changes
--   [SHy-LIFESTEALER] t= life_stealer infest-walk who= host= secs= moved= speed= act=<action type, host/hero> target=
--       hostHp=                                                                      every WALK_EVERY seconds inside
--   [SHy-LIFESTEALER] t= life_stealer infest-cast spell= by=<unit> human=yes|no pid=  a cast of one of the three spells
-- A human is watched by human_objective_probe.lua's bot, twice a second; a bot reports from the creep's own think.
local HumanProbe = require(GetScriptDirectory() .. "/lib/systems/human_objective_probe")
local Try, AbilityState = HumanProbe.Try, HumanProbe.AbilityState

local P = {}
P.WALK_EVERY = 1
P.HOST_RANGE = 400 -- the host is looked for this close to him
P.CAST_GAP = 1 -- the callback reports one cast twice (human_objective_probe.lua)

-- life_stealer_control is in the game file (hidden, not on his ability list): does anybody get it?
local SPELLS = { "life_stealer_infest", "life_stealer_consume", "life_stealer_control" }
local castAt = {}
for _, name in ipairs(SPELLS) do
	castAt[name] = {}
end
local stays = {} -- per player ID: { host, startAt, key, walkAt, from }
local listening = false

local function Print(text, ...)
	local ok, line = pcall(string.format, "[SHy-LIFESTEALER] t=%.0f life_stealer " .. text, DotaTime(), ...)
	pcall(print, ok and line or "[SHy-LIFESTEALER] infest-probe format-error=" .. tostring(line))
end

local function Join(list)
	return #list > 0 and table.concat(list, ",") or "-"
end

local function NameOf(unit)
	return (string.gsub(tostring(Try(unit, "GetUnitName") or "-"), "^npc_dota_", ""))
end

-- The unit's modifiers, sorted; word: only those with it in their name.
local function Modifiers(unit, word)
	local list = {}
	for i = 0, (Try(unit, "NumModifiers") or 0) - 1 do
		local name = Try(unit, "GetModifierName", i)
		if type(name) == "string" and (word == nil or string.find(name, word, 1, true) ~= nil) then
			list[#list + 1] = (string.gsub(name, "^modifier_", ""))
		end
	end
	table.sort(list)
	return Join(list)
end

local function Abilities(unit)
	local list = {}
	for slot = 0, 15 do
		local ability = Try(unit, "GetAbilityInSlot", slot)
		local name = ability ~= nil and Try(ability, "GetName") or nil
		if type(name) == "string" and name ~= "" and name ~= "generic_hidden" then
			list[#list + 1] = name
				.. (Try(ability, "IsHidden") and ":hidden" or "")
				.. (Try(ability, "IsFullyCastable") and ":castable" or "")
		end
	end
	return Join(list)
end

local function Spells(hero)
	local list = {}
	for i, name in ipairs(SPELLS) do
		list[i] = string.gsub(name, "life_stealer_", "") .. ":" .. AbilityState(hero, name)
	end
	return Join(list)
end

local function Listen()
	if listening then
		return
	end
	listening = true
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		pcall(EnemySpells.AddCastListener, P.OnCast)
	end
end

-- The hero and the unit he is inside of; host nil: he is outside.
function P.Note(who, hero, host)
	Listen()
	local now = DotaTime()
	local pid = Try(hero, "GetPlayerID") or -1
	local stay = stays[pid]
	if stay == nil or stay.host ~= host then
		stay = { host = host, startAt = now, walkAt = now, from = host ~= nil and Try(host, "GetLocation") or nil }
		stays[pid] = stay
	end
	local spells, heroMods = Spells(hero), Modifiers(hero, "life_stealer")
	local abilities = host ~= nil and Abilities(host) or "-"
	local owner = host ~= nil and tostring(Try(host, "GetTeam")) .. "|" .. tostring(Try(host, "GetPlayerID")) or "-|-"
	-- Auras come and go on the host: only his own modifiers make a new line.
	local ownMods = host ~= nil and Modifiers(host, "life_stealer") or "-"
	local key = table.concat({ spells, heroMods, abilities, owner, ownMods }, "|")
	if key ~= stay.key then
		stay.key = key
		local team, ownerPid = string.match(owner, "^(.-)|(.*)$")
		Print(
			"infest-probe who=%s host=%s team=%s pid=%s hero=%s creep=%s heroMods=%s creepMods=%s",
			who,
			NameOf(host),
			team,
			ownerPid,
			spells,
			abilities,
			heroMods,
			host ~= nil and Modifiers(host) or "-"
		)
	end
	if host == nil or now - stay.walkAt < P.WALK_EVERY then
		return
	end
	local loc = Try(host, "GetLocation")
	local moved = -1
	if loc ~= nil and stay.from ~= nil then
		moved = math.sqrt((loc.x - stay.from.x) ^ 2 + (loc.y - stay.from.y) ^ 2)
	end
	Print(
		"infest-walk who=%s host=%s secs=%.0f moved=%.0f speed=%s act=%s/%s target=%s hostHp=%s",
		who,
		NameOf(host),
		now - stay.startAt,
		moved,
		tostring(Try(host, "GetCurrentMovementSpeed")),
		tostring(Try(host, "GetCurrentActionType")),
		tostring(Try(hero, "GetCurrentActionType")),
		NameOf(Try(host, "GetAttackTarget")),
		tostring(Try(host, "GetHealth"))
	)
	stay.walkAt, stay.from = now, loc
end

-- The unit a human is inside of: the last one while it is near, else a unit near him that carries an Infest modifier,
-- else the nearest creep.
local function HostOf(hero)
	local function DistTo(unit)
		local ok, dist = pcall(GetUnitToUnitDistance, hero, unit)
		return ok and type(dist) == "number" and dist or math.huge
	end
	local stay = stays[Try(hero, "GetPlayerID") or -1]
	local last = stay ~= nil and stay.host or nil
	if last ~= nil and Try(last, "IsAlive") == true and DistTo(last) <= P.HOST_RANGE then
		return last
	end
	local ok, units = pcall(GetUnitList, UNIT_LIST_ALL)
	local nearest, nearestDist = nil, math.huge
	for _, unit in pairs(ok and type(units) == "table" and units or {}) do
		local dist = unit ~= hero and Try(unit, "IsAlive") == true and DistTo(unit) or math.huge
		if dist <= P.HOST_RANGE and NameOf(unit) ~= NameOf(hero) then
			if Modifiers(unit, "infest") ~= "-" then
				return unit
			end
			if dist < nearestDist and Try(unit, "IsCreep") == true then
				nearest, nearestDist = unit, dist
			end
		end
	end
	return nearest
end

-- A human Life Stealer on this team. Inside, Consume stands in for Infest and is not hidden.
function P.Human(hero)
	if Try(hero, "IsAlive") ~= true then
		return
	end
	local isInside = AbilityState(hero, "life_stealer_consume") == "ok" or Modifiers(hero, "infest") ~= "-"
	P.Note("human", hero, isInside and HostOf(hero) or nil)
end

-- The shared cast callback: which unit of ours casts one of the three spells.
function P.OnCast(cast)
	local seen = type(cast) == "table" and castAt[cast.spell] or nil
	if seen == nil or cast.caster == nil or cast.team ~= GetTeam() then
		return
	end
	local by, now = NameOf(cast.caster), DotaTime()
	if now - (seen[by] or -999) < P.CAST_GAP then
		return
	end
	seen[by] = now
	local pid = Try(cast.caster, "GetPlayerID")
	local human = "?"
	if type(pid) == "number" and pid >= 0 then
		local ok, isBot = pcall(IsPlayerBot, pid)
		human = ok and (isBot and "no" or "yes") or "?"
	end
	Print("infest-cast spell=%s by=%s human=%s pid=%s", cast.spell, by, human, tostring(pid))
end

return P
