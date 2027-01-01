-- Shared bot system (#47, game 253 item "the log can't show whether a hero ever used an item"): counts every spell and
-- item cast of our own team's heroes from the shared cast callback (EnemySpells.AddCastListener, both teams' casts;
-- our own are always in sight), and prints the running count once every EVERY seconds of game time, one line per hero:
--   [SHy-CASTS] t= <hero> n=<casts so far> spells=<spell>:<count>,... (most cast first)
-- A hero's line prints only when its count changed since its last line. Log only: nothing reads the counts.
-- One table per team's Lua state (require caches the module), shared by every bot of the team.
local CastCensus = {}

CastCensus.EVERY = 300

local installed = false
local ourTeam = nil
local counts = {}
local printedTotal = {}
local nextPrintAt = nil

-- Pure: "<spell>:<count>,..." for one hero's counts, most cast first, then by name. Returns the text and the total.
function CastCensus.Format(spells)
	local list = {}
	local total = 0
	for name, count in pairs(spells or {}) do
		list[#list + 1] = { name = name, count = count }
		total = total + count
	end
	table.sort(list, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.name < b.name
	end)
	local parts = {}
	for _, entry in ipairs(list) do
		parts[#parts + 1] = entry.name .. ":" .. entry.count
	end
	return table.concat(parts, ","), total
end

-- Pure: the short hero name of a cast, or nil when the caster is not a hero.
function CastCensus.HeroOf(heroName)
	if type(heroName) ~= "string" then
		return nil
	end
	return string.match(heroName, "^npc_dota_hero_(.+)$")
end

function CastCensus.OnCast(cast)
	if ourTeam == nil or cast == nil or cast.team ~= ourTeam or type(cast.spell) ~= "string" then
		return
	end
	local hero = CastCensus.HeroOf(cast.heroName)
	if hero == nil then
		return
	end
	local spells = counts[hero]
	if spells == nil then
		spells = {}
		counts[hero] = spells
	end
	spells[cast.spell] = (spells[cast.spell] or 0) + 1
end

-- Installs the listener once per team's Lua state; called from a bot's think (our team read there).
function CastCensus.Ensure()
	if installed then
		return
	end
	installed = true
	ourTeam = GetTeam()
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		pcall(EnemySpells.AddCastListener, CastCensus.OnCast)
	end
end

function CastCensus.Tick()
	CastCensus.Ensure()
	local now = DotaTime()
	if nextPrintAt == nil then
		nextPrintAt = now + CastCensus.EVERY
		return
	end
	if now < nextPrintAt then
		return
	end
	nextPrintAt = now + CastCensus.EVERY
	for hero, spells in pairs(counts) do
		local text, total = CastCensus.Format(spells)
		if total ~= printedTotal[hero] then
			printedTotal[hero] = total
			pcall(print, string.format("[SHy-CASTS] t=%.0f %s n=%d spells=%s", now, hero, total, text))
		end
	end
end

return CastCensus
