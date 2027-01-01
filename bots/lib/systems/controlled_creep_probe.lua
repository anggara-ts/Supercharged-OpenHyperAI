-- What a bot can read on a creep another hero controls (#14; maintainer, 2027-01-01: "what about creeps controlled by
-- lifestealer or enchantress?", "yes those should have same rule"). The special-unit rule hits an enemy's controlled
-- creep only when the creep carries modifier_dominated or modifier_chen_holy_persuasion
-- (bots/lib/hero/special_units.lua). Not known: what an enemy bot reads on a creep under Enchantress's Enchant (the
-- game files name modifier_enchantress_enchant, "Under control of Enchantress"), on Life Stealer's host (its own
-- team reads no modifier of his on it; an enemy or neutral creep he takes changes team and gets his player ID, games
-- 255 and 314) and, for that matter, on a creep under Helm of the Dominator or Holy Persuasion (no log has shown
-- either modifier on an enemy's unit). This probe prints it. Log only, no decision reads it.
--
-- Off unless the settings say Customize.Controlled_Creep_Probe = true: a test-only line in the exported copy's
-- bots/customize/general.lua, never committed. On, one bot of the team looks every P.EVERY seconds.
--   [SHy-CTRLCREEP] t= <bot> probe=on
--   [SHy-CTRLCREEP] t= <caster> cast spell= side=own|enemy|unknown at=<x>,<y>
--       one of P.CAST_SPELLS was cast (the shared cast callback reports both teams). For P.WATCH_FOR seconds every
--       unit within P.WATCH_RADIUS of that spot is printed, whatever its fields say: a creep the bot cannot tell from
--       any other still gets its line, so "nothing readable" does not look like "did not happen".
--   [SHy-CTRLCREEP] t= <bot> unit why=cast:<spell>|flag|summon list=enemy|ally|neutral name= team= pid= owner=<the
--       hero of that player ID> dominated=<IsDominated()> has=<the P.CANDIDATES the unit answers HasModifier for>
--       consume= control=<has life_stealer_consume / life_stealer_control> creep= ancient= hp= at= dist= mods=<every
--       modifier the bot can list on it>
--       why=flag: a unit with a player ID, IsDominated(), a candidate modifier or one of his two abilities.
--       why=summon: a named summon, to compare: if the player ID is the only handle, a summon has it too.
--       list=ally lines are the owner's side of the same creep (each team has its own Lua state): join the two teams'
--       lines by time, name and place. A field the engine refuses reads "?".
-- The same content prints P.SAME_LINES times at most (per cast for why=cast), P.MAX_LINES lines per team and game.
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")

local P = {}
P.EVERY = 0.5
P.WATCH_FOR = 6
P.WATCH_FOR_INFEST = 12 -- he stays inside for a while
P.WATCH_RADIUS = 400
P.SAME_LINES = 3
P.SAME_GAP = 2
P.MAX_LINES = 1500
-- Names from the game files (abilities_english.txt, extraction 2026-12-11) and the two the rule asks today.
P.CANDIDATES = {
	"modifier_dominated",
	"modifier_chen_holy_persuasion",
	"modifier_enchantress_enchant",
	"modifier_life_stealer_infest",
}
-- npc_dota_hero_enchantress.txt, npc_dota_hero_chen.txt, npc_dota_hero_life_stealer.txt, items.txt.
P.CAST_SPELLS = {
	enchantress_enchant = true,
	chen_holy_persuasion = true,
	life_stealer_infest = true,
	life_stealer_consume = true,
	item_helm_of_the_dominator = true,
	item_helm_of_the_overlord = true,
}
-- Summons the special-unit rule names (bots/lib/hero/special_units.lua), for the comparison.
P.SUMMONS = {
	"lycan_wolf",
	"furion_treant",
	"beastmaster_boar",
	"eidolon",
	"spiderling",
	"visage_familiar",
	"lone_druid_bear",
	"warlock_golem",
	"forged_spirit",
}

local lastAt = nil
local watches = {}
local watchCount = 0
local printed = {} -- content key -> { count, at }
local lines = 0
local listening = false
local announced = false
local capped = false

function P.Reset()
	lastAt, watches, watchCount, printed, lines = nil, {}, 0, {}, 0
	announced, capped = false, false
end

function P.On()
	return CustomLoader ~= nil and CustomLoader.Enable ~= false and CustomLoader.Controlled_Creep_Probe == true
end

-- The method's answer, and false when the engine refused the call (or the unit has no such method).
local function Try(unit, method, ...)
	if unit == nil then
		return nil, false
	end
	local ok, value = pcall(function(...)
		return unit[method](unit, ...)
	end, ...)
	if ok then
		return value, true
	end
	return nil, false
end

local function YesNo(value, ok)
	if not ok then
		return "?"
	end
	return value and "yes" or "no"
end

local function Short(name)
	if type(name) ~= "string" or name == "" then
		return "-"
	end
	return (string.gsub(string.gsub(name, "^npc_dota_hero_", ""), "^npc_dota_", ""))
end

local function Print(text, ...)
	if lines >= P.MAX_LINES then
		if not capped then
			capped = true
			pcall(print, string.format("[SHy-CTRLCREEP] t=%.1f probe=stopped why=line-cap lines=%d", DotaTime(), lines))
		end
		return
	end
	local ok, line = pcall(string.format, "[SHy-CTRLCREEP] t=%.1f " .. text, DotaTime(), ...)
	lines = lines + 1
	pcall(print, ok and line or "[SHy-CTRLCREEP] format-error=" .. tostring(line))
end

-- Heroes (illusions too), buildings, couriers and wards are not looked at.
local function Skip(unit)
	if unit == nil or Try(unit, "IsNull") then
		return true
	end
	if not Try(unit, "IsAlive") then
		return true
	end
	if Try(unit, "IsHero") or Try(unit, "IsBuilding") or Try(unit, "IsCourier") then
		return true
	end
	local name = Try(unit, "GetUnitName")
	return type(name) ~= "string" or string.find(name, "_wards", 1, true) ~= nil
end

-- The fields a rule could tell a controlled creep by.
local function Handles(unit)
	local h = { name = Short(Try(unit, "GetUnitName")) }
	local pid, okPid = Try(unit, "GetPlayerID")
	h.pidNumber = okPid and type(pid) == "number" and pid or nil
	h.pid = h.pidNumber ~= nil and tostring(h.pidNumber) or "?"
	local team, okTeam = Try(unit, "GetTeam")
	h.team = okTeam and tostring(team) or "?"
	local dominated, okDominated = Try(unit, "IsDominated")
	h.isDominated = okDominated and dominated == true
	h.dominated = YesNo(dominated, okDominated)
	local has = {}
	for _, modifier in ipairs(P.CANDIDATES) do
		if Try(unit, "HasModifier", modifier) then
			has[#has + 1] = (string.gsub(modifier, "^modifier_", ""))
		end
	end
	h.has = #has > 0 and table.concat(has, ",") or "-"
	local consume, okConsume = Try(unit, "GetAbilityByName", "life_stealer_consume")
	local control, okControl = Try(unit, "GetAbilityByName", "life_stealer_control")
	h.hasAbility = consume ~= nil or control ~= nil
	h.consume = YesNo(consume ~= nil, okConsume)
	h.control = YesNo(control ~= nil, okControl)
	return h
end

local function IsSummon(name)
	for _, part in ipairs(P.SUMMONS) do
		if string.find(name, part, 1, true) then
			return true
		end
	end
	return false
end

-- "flag", "summon" or nil: is this unit worth a line without a cast near it?
function P.Kind(h)
	if IsSummon(h.name) then
		return "summon"
	end
	if h.isDominated or h.has ~= "-" or h.hasAbility or (h.pidNumber ~= nil and h.pidNumber >= 0) then
		return "flag"
	end
	return nil
end

local function Modifiers(unit)
	local count, ok = Try(unit, "NumModifiers")
	if not ok or type(count) ~= "number" then
		return "?"
	end
	local list = {}
	for index = 0, count - 1 do
		local name = Try(unit, "GetModifierName", index)
		if type(name) == "string" then
			list[#list + 1] = (string.gsub(name, "^modifier_", ""))
		end
	end
	table.sort(list)
	return #list > 0 and table.concat(list, ",") or "-"
end

local function Emit(bot, why, list, unit, h, loc, watchId)
	local now = DotaTime()
	local key = table.concat(
		{ why, tostring(watchId), list, h.name, h.team, h.pid, h.dominated, h.has, h.consume, h.control },
		"|"
	)
	local entry = printed[key]
	if entry ~= nil and (entry.count >= P.SAME_LINES or (now >= entry.at and now - entry.at < P.SAME_GAP)) then
		return
	end
	if entry == nil then
		entry = { count = 0 }
		printed[key] = entry
	end
	entry.count, entry.at = entry.count + 1, now
	local owner = "-"
	if h.pidNumber ~= nil and h.pidNumber >= 0 then
		local okOwner, ownerName = pcall(GetSelectedHeroName, h.pidNumber)
		owner = okOwner and Short(ownerName) or "?"
	end
	local creep, okCreep = Try(unit, "IsCreep")
	local ancient, okAncient = Try(unit, "IsAncientCreep")
	local okDist, dist = pcall(GetUnitToUnitDistance, bot, unit)
	Print(
		"%s unit why=%s list=%s name=%s team=%s pid=%s owner=%s dominated=%s has=%s consume=%s control=%s creep=%s "
			.. "ancient=%s hp=%.0f/%.0f at=%.0f,%.0f dist=%.0f mods=%s",
		Short(Try(bot, "GetUnitName")),
		why,
		list,
		h.name,
		h.team,
		h.pid,
		owner,
		h.dominated,
		h.has,
		h.consume,
		h.control,
		YesNo(creep, okCreep),
		YesNo(ancient, okAncient),
		Try(unit, "GetHealth") or -1,
		Try(unit, "GetMaxHealth") or -1,
		loc ~= nil and loc.x or 0,
		loc ~= nil and loc.y or 0,
		okDist and type(dist) == "number" and dist or -1,
		Modifiers(unit)
	)
end

-- The running watch whose spot the place is near, nil when none.
local function WatchAt(loc, now)
	if loc == nil then
		return nil
	end
	for _, watch in ipairs(watches) do
		if now <= watch.untilAt then
			local dx, dy = loc.x - watch.x, loc.y - watch.y
			if dx * dx + dy * dy <= P.WATCH_RADIUS * P.WATCH_RADIUS then
				return watch
			end
		end
	end
	return nil
end

-- The shared cast callback: every cast of either team.
function P.OnCast(cast)
	if not P.On() or type(cast) ~= "table" or type(cast.spell) ~= "string" or not P.CAST_SPELLS[cast.spell] then
		return
	end
	local loc = cast.location
	if loc == nil and cast.caster ~= nil then
		loc = Try(cast.caster, "GetLocation")
	end
	local side = "unknown"
	if cast.team ~= nil then
		side = cast.team == GetTeam() and "own" or "enemy"
	end
	local now = DotaTime()
	Print(
		"%s cast spell=%s side=%s at=%.0f,%.0f",
		Short(cast.heroName or (cast.caster ~= nil and Try(cast.caster, "GetUnitName")) or "-"),
		cast.spell,
		side,
		loc ~= nil and loc.x or 0,
		loc ~= nil and loc.y or 0
	)
	if loc == nil then
		return
	end
	-- Ended watches go; the list stays short.
	local kept = {}
	for _, watch in ipairs(watches) do
		if now <= watch.untilAt and now >= watch.startAt then
			kept[#kept + 1] = watch
		end
	end
	watchCount = watchCount + 1
	kept[#kept + 1] = {
		id = watchCount,
		spell = cast.spell,
		x = loc.x,
		y = loc.y,
		startAt = now,
		untilAt = now + (cast.spell == "life_stealer_infest" and P.WATCH_FOR_INFEST or P.WATCH_FOR),
	}
	watches = kept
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
-- For a test: the listener is registered without a Tick.
P.Listen = Listen

local LISTS = {
	{ name = "enemy", list = UNIT_LIST_ENEMIES, flags = true },
	{ name = "ally", list = UNIT_LIST_ALLIES, flags = true },
	-- A neutral camp is printed only next to a cast.
	{ name = "neutral", list = UNIT_LIST_NEUTRAL_CREEPS, flags = false },
}

local function Look(bot)
	local now = DotaTime()
	for _, entry in ipairs(LISTS) do
		local okList, units = pcall(GetUnitList, entry.list)
		if okList and type(units) == "table" then
			for _, unit in pairs(units) do
				if not Skip(unit) then
					local loc = Try(unit, "GetLocation")
					local watch = WatchAt(loc, now)
					if watch ~= nil then
						Emit(bot, "cast:" .. watch.spell, entry.name, unit, Handles(unit), loc, watch.id)
					elseif entry.flags then
						local h = Handles(unit)
						local why = P.Kind(h)
						if why ~= nil then
							Emit(bot, why, entry.name, unit, h, loc, 0)
						end
					end
				end
			end
		end
	end
end

-- Any bot of the team calls this on every think; one look per P.EVERY seconds for the whole team.
function P.Tick(bot)
	if bot == nil or not P.On() then
		return
	end
	Listen()
	local now = DotaTime()
	if lastAt ~= nil and now >= lastAt and now - lastAt < P.EVERY then
		return
	end
	lastAt = now
	if not announced then
		announced = true
		Print("%s probe=on", Short(Try(bot, "GetUnitName")))
	end
	local ok, problem = pcall(Look, bot)
	if not ok then
		Print("%s probe-error=%s", Short(Try(bot, "GetUnitName")), tostring(problem))
	end
end

return P
