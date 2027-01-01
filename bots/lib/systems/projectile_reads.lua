-- #543: GetIncomingTrackingProjectiles leaks Lua memory in the engine (ValveSoftware/Dota2-Gameplay#38539, reproduced
-- on game version 7052 in four headless games of 2026-12-31): every projectile entry the call returns stays in the
-- team's Lua state, about 320 bytes, and no collection frees it. A call that returns nothing does not leak. With the
-- real call a team's highest heap reading rose from 43 to 60 MB in 50 minutes and the collector's long step from 5.5
-- to 11 ms; with an empty answer both stayed flat (docs/TICK_AND_PERFORMANCE.md, "The Lua collector").
--
-- Nothing frees that memory, so the only help is to have fewer projectiles returned. Install() wraps the method of
-- the unit class (CDOTA_Bot_Script): the first ask for a unit in a game frame (one GameTime() value) goes to the
-- engine, and every later ask for that unit in the same frame gets the same list back. The last-hit timing, the deny
-- timing and the HP timeline all ask about the same creep on the same frame, and lane partners ask about the same
-- creeps; each team's bots run in one Lua state, so the team shares the answers. Nothing in the game moves between two
-- think calls of one frame, so the kept list is the one a new call would give: no decision changes. Nothing here
-- outlives the frame.
--
-- The answer is passed on exactly as the engine gave it: nil stays nil (bots/lib/systems/dispel.lua tests for it), and
-- an engine error is raised to the caller and not kept. No caller changes the list or its entries (checked
-- 2026-12-31: every call site only reads it); a caller that did would change it for the frame's later readers.
--
-- A projectile in flight is still returned once on every frame somebody asks about its target. This file does not
-- cut that; the count line says how much is left.
--
-- Self-check: every CHECK_EVERY-th kept answer is asked from the engine again and the number of projectiles compared.
-- When MIN_MISMATCHES or more differ and they are 1 in MISMATCH_SHARE of a window's checks, the engine does not hold
-- still within a frame: the reuse turns itself off for the rest of the game (on=false) and every call goes to the
-- engine, as before.
--
-- While the [SHy-*] lines print (opts.log), each team prints every REPORT_WINDOW game seconds:
--   [SHy-PROJ] t= <hero> counts window= team= calls= engine= kept= returned= creepReturned= saved= creepSaved=
--              checked= mismatch= on=
--     calls: asks from our scripts; engine: of them, sent to the engine; kept: answered from the frame's list;
--     returned: projectile entries the engine returned (each one leaks); saved: entries a kept answer did not have
--     returned again (the leak avoided); creep...: the part of each for a creep.
--   [SHy-PROJ] t= <hero> sites window= sampled= list=<file:line>=<entries>,...
--     where the returned entries were asked from: every SITE_EVERY-th engine answer with a projectile is looked up.
--   [SHy-PROJ] t= <hero> chain-frost-check=on|off team= players= hero=<lich|rubick|morphling|->
--     once per team, when the hero names of both teams are known: whether the outpost mode's Chain Frost check (the
--     second largest source of returned entries in game 343) runs in this game. See ChainFrostPossible below.
--   [SHy-PROJ] t= <radiant|dire> chain-frost-cast caster= team=<enemy|unknown> loc=<x,y|-> nearest=<our hero
--              nearest to loc> dist= level=<the caster's level, ? when unreadable> unlimited=<yes|no|?: whether the
--              caster has trained special_bonus_unique_lich_5, ? when the talent could not be read>
--     the cast callback reported a Chain Frost of the other team (log only, see ChainFrostListen below).
--   [SHy-PROJ] t= <radiant|dire> chain-frost-result cast=<its game time> heroes=<our heroes that carried the slow>
--              maxHeroes=<most at once> heroSeconds=<hero seconds of slow> maxCreeps= frostbound=<samples with a
--              Frostbound carrier> lasted=<s from the cast to the last carrier seen> samples=
--     what that Chain Frost did to the team, from the modifiers alone: the measure a new rule is compared by.
--   [SHy-PROJ] t= <hero> chain-frost-own-cast cooldown=
--     this bot's own Chain Frost went on cooldown: counts the casts without the callback.
-- Install prints nothing: a line printed while the scripts load does not reach the console (game 343: neither this
-- module's install line nor unit_read_guard's was in the log). The first counts line shows the wrapper runs.
local ProjectileReads = {}

ProjectileReads.METHOD = "GetIncomingTrackingProjectiles"
ProjectileReads.CHECK_EVERY = 64
ProjectileReads.MIN_MISMATCHES = 3
ProjectileReads.MISMATCH_SHARE = 50
ProjectileReads.REPORT_WINDOW = 300
ProjectileReads.SITE_EVERY = 16
ProjectileReads.SITES_LISTED = 8

-- Stands for "the engine answered nil" in the frame's table (a nil value would read as "not asked yet").
local NIL_ANSWER = {}

local engineRead = nil -- the engine's method, set by Install
local logOn = false
local reuse = true -- false once the self-check turned the reuse off
local frameAt = nil -- GameTime() of the frame the kept answers belong to
local kept = {} -- unit handle -> the engine's list of this frame, or NIL_ANSWER
local hitsSinceCheck = 0
local windowStart = nil
local sitesSinceSample = 0

local function NewStats()
	return {
		calls = 0,
		engine = 0,
		kept = 0,
		returned = 0,
		creepReturned = 0,
		saved = 0,
		creepSaved = 0,
		checked = 0,
		mismatch = 0,
		sampled = 0,
		sites = {},
	}
end
local stats = NewStats()

local function HeroName()
	local name = "-"
	pcall(function()
		name = string.gsub(GetBot():GetUnitName(), "npc_dota_hero_", "")
	end)
	return name
end

local function OurTeam()
	local ok, team = pcall(GetTeam)
	return ok and team or -1
end

local function IsCreepUnit(unit)
	local ok, isCreep = pcall(unit.IsCreep, unit)
	return ok and isCreep == true
end

-- The first calling line outside this file, as path:line below bots/. The game's bot VM has no debug library, so the
-- line comes from the position error() adds to its message (as bots/lib/systems/unit_read_guard.lua does).
function ProjectileReads.CallSite()
	for level = 2, 12 do
		local _, where = pcall(error, "", level)
		if type(where) == "string" and where ~= "" and string.find(where, "projectile_reads", 1, true) == nil then
			where = string.gsub(where, ":%s*$", "")
			where = string.gsub(where, "^.*[/\\]bots[/\\]", "")
			where = string.gsub(where, "^bots[/\\]", "")
			return where
		end
	end
	return "?"
end

-- The counts line. Pure: tests read it.
function ProjectileReads.FormatCounts(now, heroName, span, team, counts, on)
	return string.format(
		"[SHy-PROJ] t=%.0f %s counts window=%.0fs team=%d calls=%d engine=%d kept=%d returned=%d creepReturned=%d"
			.. " saved=%d creepSaved=%d checked=%d mismatch=%d on=%s",
		now,
		heroName,
		span,
		team,
		counts.calls,
		counts.engine,
		counts.kept,
		counts.returned,
		counts.creepReturned,
		counts.saved,
		counts.creepSaved,
		counts.checked,
		counts.mismatch,
		tostring(on)
	)
end

-- The call-site line: the sites with the most returned entries first. Pure: tests read it.
function ProjectileReads.FormatSites(now, heroName, span, sampled, sites, listed)
	local names = {}
	for site in pairs(sites) do
		names[#names + 1] = site
	end
	table.sort(names, function(a, b)
		if sites[a] ~= sites[b] then
			return sites[a] > sites[b]
		end
		return a < b
	end)
	local parts = {}
	for index = 1, math.min(#names, listed) do
		parts[#parts + 1] = names[index] .. "=" .. sites[names[index]]
	end
	return string.format(
		"[SHy-PROJ] t=%.0f %s sites window=%.0fs sampled=%d list=%s",
		now,
		heroName,
		span,
		sampled,
		#parts > 0 and table.concat(parts, ",") or "-"
	)
end

local function MaybeReport(now)
	if windowStart == nil or now < windowStart then
		windowStart = now
		return
	end
	local span = now - windowStart
	if span < ProjectileReads.REPORT_WINDOW then
		return
	end
	if logOn and stats.calls > 0 then
		local heroName = HeroName()
		print(ProjectileReads.FormatCounts(DotaTime(), heroName, span, OurTeam(), stats, reuse))
		if stats.sampled > 0 then
			print(
				ProjectileReads.FormatSites(
					DotaTime(),
					heroName,
					span,
					stats.sampled,
					stats.sites,
					ProjectileReads.SITES_LISTED
				)
			)
		end
	end
	-- Off for the rest of the game when the checked answers of this window say the engine moves within a frame.
	if
		reuse
		and stats.mismatch >= ProjectileReads.MIN_MISMATCHES
		and stats.mismatch * ProjectileReads.MISMATCH_SHARE >= stats.checked
	then
		reuse = false
	end
	stats = NewStats()
	windowStart = now
end

-- An engine answer: count it, and now and then note where it was asked from.
local function CountEngineAnswer(unit, list)
	stats.engine = stats.engine + 1
	local count = type(list) == "table" and #list or 0
	if count == 0 then
		return count
	end
	stats.returned = stats.returned + count
	if IsCreepUnit(unit) then
		stats.creepReturned = stats.creepReturned + count
	end
	if logOn then
		sitesSinceSample = sitesSinceSample + 1
		if sitesSinceSample >= ProjectileReads.SITE_EVERY then
			sitesSinceSample = 0
			local site = ProjectileReads.CallSite()
			stats.sampled = stats.sampled + 1
			stats.sites[site] = (stats.sites[site] or 0) + count
		end
	end
	return count
end

-- The method put on the class: unit:GetIncomingTrackingProjectiles().
function ProjectileReads.Read(unit)
	local now = GameTime()
	if now ~= frameAt then
		frameAt = now
		for handle in pairs(kept) do
			kept[handle] = nil
		end
		MaybeReport(now)
	end
	stats.calls = stats.calls + 1
	local answer = reuse and kept[unit] or nil
	if answer ~= nil then
		local list = answer ~= NIL_ANSWER and answer or nil
		local count = list ~= nil and #list or 0
		hitsSinceCheck = hitsSinceCheck + 1
		if hitsSinceCheck >= ProjectileReads.CHECK_EVERY then
			-- Self-check: ask again, compare the number of projectiles, and go on with the new answer.
			hitsSinceCheck = 0
			local fresh = engineRead(unit)
			stats.checked = stats.checked + 1
			if CountEngineAnswer(unit, fresh) ~= count then
				stats.mismatch = stats.mismatch + 1
			end
			kept[unit] = fresh == nil and NIL_ANSWER or fresh
			return fresh
		end
		stats.kept = stats.kept + 1
		if count > 0 then
			stats.saved = stats.saved + count
			if IsCreepUnit(unit) then
				stats.creepSaved = stats.creepSaved + count
			end
		end
		return list
	end
	local list = engineRead(unit)
	CountEngineAnswer(unit, list)
	if reuse then
		kept[unit] = list == nil and NIL_ANSWER or list
	end
	return list
end

-- Off: every call goes to the engine, as before this file (the counts go on).
function ProjectileReads.SetEnabled(on)
	reuse = on and true or false
end
function ProjectileReads.IsEnabled()
	return reuse
end

-- This window's counts so far. Tests read them.
function ProjectileReads.Stats()
	return stats
end

-- Wraps class.GetIncomingTrackingProjectiles. opts.log: print the [SHy-PROJ] lines. Returns true when installed.
function ProjectileReads.Install(class, opts)
	logOn = opts ~= nil and opts.log == true
	local method = type(class) == "table" and class[ProjectileReads.METHOD] or nil
	local why = nil
	if type(method) ~= "function" then
		why = "no-method"
	elseif method == ProjectileReads.Read then
		why = "already"
	end
	if why == nil then
		engineRead = method
		class[ProjectileReads.METHOD] = ProjectileReads.Read
	end
	return why == nil or why == "already"
end

-- Can a Chain Frost fly at one of our heroes in this game? (#543; maintainer, 2027-01-01: the outpost mode's check
-- "only against Lich, Rubick or Morphling".) The outpost mode asks for the projectiles of every allied hero within
-- 700 on each desire call to find one, and every projectile the engine returns leaks (above): 31% of the entries
-- still returned in game 343, 45% after minute 25, in a game without a Lich.
-- Only Lich has the spell: in the game files (scripts/npc, extracted 2026-12-11) lich_chain_frost is defined in
-- heroes/npc_dota_hero_lich.txt alone, a unit-targeted spell on an enemy. Rubick casts it after stealing it and
-- Morphling after morphing into a Lich, and a reflected cast of our own Lich flies at our heroes too, so the check
-- stays on when any hero of either team is one of the three. That is wider than "the enemy has one of them", on
-- purpose. Ability Draft, where any hero can hold the spell, is not a mode these scripts play.
ProjectileReads.CHAIN_FROST_HEROES = {
	npc_dota_hero_lich = true,
	npc_dota_hero_rubick = true,
	npc_dota_hero_morphling = true,
}

local chainFrostPossible = nil -- nil until every hero name of both teams is known

-- Pure: tests read it. names[1..players] are the selected hero names of both teams' players. Returns true or false
-- and the hero that keeps the check on; nil while a name is missing (not picked yet) or nobody is listed.
function ProjectileReads.ChainFrostFromNames(names, players)
	if players < 1 then
		return nil
	end
	local found = nil
	for index = 1, players do
		local name = names[index]
		if type(name) ~= "string" or name == "" then
			return nil
		end
		if found == nil and ProjectileReads.CHAIN_FROST_HEROES[name] then
			found = name
		end
	end
	return found ~= nil, found
end

-- The line printed when the answer is known. Pure: tests read it.
function ProjectileReads.FormatChainFrost(now, heroName, team, players, possible, found)
	return string.format(
		"[SHy-PROJ] t=%.0f %s chain-frost-check=%s team=%d players=%d hero=%s",
		now,
		heroName,
		possible and "on" or "off",
		team,
		players,
		found ~= nil and (string.gsub(found, "npc_dota_hero_", "")) or "-"
	)
end

-- True while the answer is not known (a name is missing, or the engine refused a read): the check then runs as before.
-- Heroes do not change during a game, so the answer is kept for the team once it is known.
function ProjectileReads.ChainFrostPossible()
	if chainFrostPossible ~= nil then
		return chainFrostPossible
	end
	local names, players = {}, 0
	local ok = pcall(function()
		for _, team in ipairs({ GetTeam(), GetOpposingTeam() }) do
			for _, playerId in ipairs(GetTeamPlayers(team) or {}) do
				players = players + 1
				names[players] = GetSelectedHeroName(playerId)
			end
		end
	end)
	if not ok then
		return true
	end
	local possible, found = ProjectileReads.ChainFrostFromNames(names, players)
	if possible == nil then
		return true
	end
	chainFrostPossible = possible
	if logOn then
		print(ProjectileReads.FormatChainFrost(DotaTime(), HeroName(), OurTeam(), players, possible, found))
	end
	return possible
end

-- What the cast callback knows of a Chain Frost (#543; maintainer, 2027-01-01: "can we instead detect if enemy is
-- casting chain frost whichever the target"). Log only for now: it answers whether the callback comes before every
-- Chain Frost the projectile read finds, how long before, and whether its location is the target's spot. The outpost
-- mode's chain-frost-spread line prints sinceCast= from it. If it does, the leaking projectile read can be replaced
-- by the callback and the two modifiers a hit leaves (modifier_lich_chainfrost_slow, and
-- modifier_lich_chainfrost_frostbound on the last unit hit; resource/localization/abilities_english.txt of the
-- extraction of 2026-12-11).
ProjectileReads.CHAIN_FROST_SPELL = "lich_chain_frost"
ProjectileReads.CHAIN_FROST_CAST_KEPT = 30 -- seconds a cast is remembered for sinceCast=

local chainFrostCastAt = nil
local chainFrostListening = false

-- Pure: tests read it. `cast` is what EnemySpells.AddCastListener hands over. Returns { x, y, caster, side } for a
-- Chain Frost that is not our own team's (x and y nil when the callback gave no location), nil for anything else.
-- side is "enemy", or "unknown" when the callback could not read the caster's team: such a cast is kept and printed
-- too, so a missing line means the callback did not fire, not that the team was unreadable.
function ProjectileReads.ChainFrostCastOf(cast, ourTeam)
	if type(cast) ~= "table" or cast.spell ~= ProjectileReads.CHAIN_FROST_SPELL then
		return nil
	end
	if cast.team ~= nil and cast.team == ourTeam then
		return nil
	end
	local x, y = nil, nil
	local location = cast.location
	if location ~= nil then
		local ok = pcall(function()
			x, y = location.x, location.y
		end)
		if not ok or type(x) ~= "number" or type(y) ~= "number" then
			x, y = nil, nil
		end
	end
	local caster = "?"
	if type(cast.heroName) == "string" then
		caster = (string.gsub(cast.heroName, "npc_dota_hero_", ""))
	end
	return { x = x, y = y, caster = caster, side = cast.team ~= nil and "enemy" or "unknown" }
end

-- Pure: tests read it. level and unlimited are what the caster's handle gave (nil: could not be read).
function ProjectileReads.FormatChainFrostCast(now, teamName, found, nearest, nearestDist, level, unlimited)
	local talent = "?"
	if unlimited ~= nil then
		talent = unlimited and "yes" or "no"
	end
	return string.format(
		"[SHy-PROJ] t=%.1f %s chain-frost-cast caster=%s team=%s loc=%s nearest=%s dist=%d level=%s unlimited=%s",
		now,
		teamName,
		found.caster,
		found.side or "unknown",
		found.x ~= nil and string.format("%d,%d", math.floor(found.x), math.floor(found.y)) or "-",
		nearest or "-",
		nearestDist or -1,
		type(level) == "number" and string.format("%d", level) or "?",
		talent
	)
end

-- The two modifiers a Chain Frost leaves (resource/localization/abilities_english.txt): the slow on every unit it
-- hits, and Frostbound on the last unit hit while no next target is in range (the orb waits there for 2 s,
-- frostbound_duration; live in the current patch: maintainer, 2027-01-01).
ProjectileReads.CHAIN_FROST_SLOW = "modifier_lich_chainfrost_slow"
ProjectileReads.CHAIN_FROST_BOUND = "modifier_lich_chainfrost_frostbound"
-- The level 25 talent that removes the bounce limit (scripts/npc/heroes/npc_dota_hero_lich.txt).
ProjectileReads.CHAIN_FROST_UNLIMITED = "special_bonus_unique_lich_5"

-- Pure: tests read it. How many living units of `units` that `near(unit)` accepts carry the slow, and how many
-- Frostbound. A unit that cannot be read is skipped. `names` (optional) gets the unit name of every slowed one.
function ProjectileReads.CountChainFrostMarks(units, near, names)
	local slowed, bound = 0, 0
	for _, unit in pairs(units or {}) do
		pcall(function()
			if unit ~= nil and not unit:IsNull() and unit:IsAlive() and near(unit) then
				if unit:HasModifier(ProjectileReads.CHAIN_FROST_SLOW) then
					slowed = slowed + 1
					if names ~= nil then
						names[unit:GetUnitName()] = true
					end
				end
				if unit:HasModifier(ProjectileReads.CHAIN_FROST_BOUND) then
					bound = bound + 1
				end
			end
		end)
	end
	return slowed, bound
end

-- The marks around a bot, for the outpost mode's chain-frost-spread line: allied heroes (the bot included) and
-- allied creeps and other units (lane creeps, summons, illusions are in the hero list) within `range` of it.
function ProjectileReads.ChainFrostMarksNear(bot, range)
	local function near(unit)
		return unit == bot or GetUnitToUnitDistance(bot, unit) <= range
	end
	local heroSlowed, heroBound = ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_HEROES), near)
	local creepSlowed, creepBound = ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_CREEPS), near)
	local otherSlowed, otherBound = ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_OTHER), near)
	return heroSlowed, heroBound, creepSlowed + otherSlowed, creepBound + otherBound
end

-- What a Chain Frost did to the team (#543), from the modifiers alone, so a rule that answers it differently can be
-- compared with this one: the heroes that carried the slow, the most at once, the hero seconds of slow, and how
-- long after the cast a unit still carried the slow or Frostbound. Followed from the cast the callback reported,
-- sampled at most every 0.1 s by whichever bot's outpost desire runs (ChainFrostTrack), closed once no unit has
-- carried a mark for CHAIN_FROST_RESULT_AFTER seconds.
ProjectileReads.CHAIN_FROST_RESULT_AFTER = 4

local chainFrostResult = nil

-- Pure: tests read it.
function ProjectileReads.FormatChainFrostResult(now, teamName, result)
	local heroes = 0
	for _ in pairs(result.names) do
		heroes = heroes + 1
	end
	return string.format(
		"[SHy-PROJ] t=%.1f %s chain-frost-result cast=%.1f heroes=%d maxHeroes=%d heroSeconds=%.1f maxCreeps=%d"
			.. " frostbound=%d lasted=%.1f samples=%d",
		now,
		teamName,
		result.castAt,
		heroes,
		result.maxHeroes,
		result.heroSeconds,
		result.maxCreeps,
		result.bound,
		(result.carrierAt or result.castAt) - result.castAt,
		result.samples
	)
end

local function CloseChainFrostResult(now, team)
	if chainFrostResult == nil then
		return
	end
	local result = chainFrostResult
	chainFrostResult = nil
	pcall(function()
		print(ProjectileReads.FormatChainFrostResult(now, team == TEAM_RADIANT and "radiant" or "dire", result))
	end)
end

local function Always()
	return true
end

-- This bot's own Chain Frost going on cooldown: a count of casts that does not come from the cast callback, to
-- compare the other team's chain-frost-cast lines with.
local function WatchOwnChainFrost(bot, now)
	if bot._chainFrostOwnAsked == nil then
		bot._chainFrostOwnAsked = true
		pcall(function()
			bot._chainFrostOwn = bot:GetAbilityByName(ProjectileReads.CHAIN_FROST_SPELL)
		end)
	end
	local ability = bot._chainFrostOwn
	if ability == nil then
		return
	end
	pcall(function()
		local cooldown = ability:GetCooldownTimeRemaining()
		local last = bot._chainFrostOwnCooldown or 0
		bot._chainFrostOwnCooldown = cooldown
		if cooldown > last + 1 then
			print(string.format("[SHy-PROJ] t=%.1f %s chain-frost-own-cast cooldown=%.1f", now, HeroName(), cooldown))
		end
	end)
end

-- Called from the outpost mode's desire of every living bot (log only).
function ProjectileReads.ChainFrostTrack(bot)
	if not logOn then
		return
	end
	local now = DotaTime()
	WatchOwnChainFrost(bot, now)
	local result = chainFrostResult
	if result == nil or now - result.lastAt < 0.1 then
		return
	end
	local step = math.min(now - result.lastAt, 0.5)
	result.lastAt = now
	result.samples = result.samples + 1
	local heroes, heroBound =
		ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_HEROES), Always, result.names)
	local creeps, creepBound = ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_CREEPS), Always)
	local others, otherBound = ProjectileReads.CountChainFrostMarks(GetUnitList(UNIT_LIST_ALLIED_OTHER), Always)
	creeps = creeps + others
	local bound = heroBound + creepBound + otherBound
	result.heroSeconds = result.heroSeconds + heroes * step
	result.maxHeroes = math.max(result.maxHeroes, heroes)
	result.maxCreeps = math.max(result.maxCreeps, creeps)
	if bound > 0 then
		result.bound = result.bound + 1
	end
	if heroes + creeps + bound > 0 then
		result.carrierAt = now
	end
	if now - (result.carrierAt or result.castAt) >= ProjectileReads.CHAIN_FROST_RESULT_AFTER then
		CloseChainFrostResult(now, OurTeam())
	end
end

local function OnChainFrostCast(cast)
	local team = OurTeam()
	local found = ProjectileReads.ChainFrostCastOf(cast, team)
	if found == nil then
		return
	end
	local now = DotaTime()
	chainFrostCastAt = now
	if not logOn then
		return
	end
	-- A cast still being followed ends here: its result prints before the new one starts.
	CloseChainFrostResult(now, team)
	chainFrostResult = { castAt = now, lastAt = now, names = {}, maxHeroes = 0, heroSeconds = 0, maxCreeps = 0 }
	chainFrostResult.bound, chainFrostResult.samples = 0, 0
	local nearest, nearestDist = nil, nil
	if found.x ~= nil then
		pcall(function()
			local spot = Vector(found.x, found.y, 0)
			for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if ally ~= nil and not ally:IsNull() and ally:IsAlive() then
					local dist = GetUnitToLocationDistance(ally, spot)
					if nearestDist == nil or dist < nearestDist then
						nearest, nearestDist = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")), math.floor(dist)
					end
				end
			end
		end)
	end
	-- Can a bot read the caster's level and the unlimited-bounce talent? The rule decided on #543 leaves the bounce
	-- range against a Lich of level 25, and would rather know the talent itself.
	local level, unlimited = nil, nil
	pcall(function()
		level = cast.caster:GetLevel()
	end)
	pcall(function()
		local talent = cast.caster:GetAbilityByName(ProjectileReads.CHAIN_FROST_UNLIMITED)
		if talent ~= nil then
			unlimited = talent:IsTrained() == true
		end
	end)
	print(
		ProjectileReads.FormatChainFrostCast(
			now,
			team == TEAM_RADIANT and "radiant" or "dire",
			found,
			nearest,
			nearestDist,
			level,
			unlimited
		)
	)
end

-- Adds the listener once per team's Lua state (the shared cast callback of enemy_spell_tracker.lua). Called from the
-- outpost mode once its Chain Frost check is known to run in this game.
function ProjectileReads.ChainFrostListen()
	if chainFrostListening then
		return
	end
	chainFrostListening = true
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and type(EnemySpells) == "table" and EnemySpells.AddCastListener ~= nil then
		pcall(EnemySpells.AddCastListener, OnChainFrostCast)
	end
end

-- Seconds since the last Chain Frost the callback reported, nil when there was none in CHAIN_FROST_CAST_KEPT seconds.
function ProjectileReads.ChainFrostSinceCast(now)
	if chainFrostCastAt == nil or now - chainFrostCastAt > ProjectileReads.CHAIN_FROST_CAST_KEPT then
		return nil
	end
	return now - chainFrostCastAt
end

return ProjectileReads
