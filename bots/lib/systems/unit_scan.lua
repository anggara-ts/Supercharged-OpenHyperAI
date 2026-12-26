-- Shared bot system: hero lists in place of GetUnitList(UNIT_LIST_ALL) where only heroes count (#486). A MEASUREMENT:
-- the switches below run it against the old code inside one game (docs/MEASURING_PERFORMANCE.md) and come out, with
-- UnitScan.Tick, before the PR merges.
--
-- UNIT_LIST_ALL holds about 126 units (median of 17 games), some 6 of them heroes. Three hot places walk all of it:
--   druid      farm's GetDesire looks for Lone Druid and his bear; only the bear itself reads the answer
--   stronger   Fu.WeAreStronger counts heroes only
--   retreat    RefreshNearby (mode_retreat_generic.lua) needs heroes, and three summons: Warlock's golem, Undying's
--              Tombstone, Phoenix's Supernova. With one of those heroes in the game it keeps the full list.
-- A fourth switch, `summons`, is in retreat's GetUnitDesire: it walked the whole map once per illusion, golem,
-- spiderling or eidolon near the bot, with the same answer for every unit of one name. On, it does so once per name,
-- and asks whom a unit chases only for the three kinds whose rule reads it.
-- The hero lists cover the whole map. GetNearbyHeroes does not fit: it ends at 1600, and defend asks WeAreStronger
-- about 2500.
--
-- "[SHy-UNITS]" lines, per team:
--   source         once the ten heroes are known: what `retreat` walks (heroes / all)
--   parity         every 5 minutes: how often the hero lists were compared with the full list, and what differed
--   parity-failed  a hero or a summon the narrow list does not have: the old code runs from then on
--   bench          every 5 minutes: <call>=<microseconds per call>/<units it gave>, totals of the game so far;
--                  when=fight is with 2 or more enemy heroes within 1600 of the bot that asked
--   steps          every 5 minutes: where retreat's GetDesire spends its time, in microseconds per call, in the
--                  frames of the old code (arm=off) and with every switch on (arm=all). total= is without check=,
--                  the time of the check and the timing themselves. A call that returns early skips the later steps
local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
local UnitScan = {}

UnitScan.switch = PerfAb.Define({
	name = "units",
	variants = {
		{ name = "druid", on = { "druid" } },
		{ name = "stronger", on = { "stronger" } },
		{ name = "retreat", on = { "retreat" } },
		{ name = "summons", on = { "summons" } },
		{ name = "all", on = { "druid", "stronger", "retreat", "summons" } },
	},
})

local STEP_EVERY = 2 -- seconds of game time between two checks or timings, per team
local REPORT_WINDOW = 300
local SUMMONERS = {
	npc_dota_hero_warlock = true,
	npc_dota_hero_undying = true,
	npc_dota_hero_phoenix = true,
}
local SUMMONS = { "warlock_golem", "tombstone", "npc_dota_phoenix_sun" }

-- False once the check found a hero, or a summon, that the narrow list does not have.
local heroesOk, summonsOk = true, true
-- Whether a summoner plays in this game; nil until all heroes are known.
local summonerInGame = nil
local heroes, heroesAt = nil, nil

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function ReadHeroes()
	local units = {}
	for _, listType in ipairs({ UNIT_LIST_ALLIED_HEROES, UNIT_LIST_ENEMY_HEROES }) do
		for _, unit in pairs(GetUnitList(listType) or {}) do
			units[#units + 1] = unit
		end
	end
	return units
end

-- Every hero the team sees, on the whole map, asked once per frame. Callers must not change the table.
function UnitScan.Heroes()
	local now = GameTime()
	if heroes == nil or heroesAt ~= now then
		heroes, heroesAt = ReadHeroes(), now
	end
	return heroes
end

-- The units Fu.WeAreStronger walks.
function UnitScan.ForFight()
	if UnitScan.switch.stronger and heroesOk then
		return UnitScan.Heroes()
	end
	return GetUnitList(UNIT_LIST_ALL)
end

-- The units retreat's RefreshNearby walks.
function UnitScan.ForRetreat()
	if UnitScan.switch.retreat and heroesOk and summonsOk and summonerInGame == false then
		return UnitScan.Heroes()
	end
	return GetUnitList(UNIT_LIST_ALL)
end

-- Whether farm can leave out the search for Lone Druid and his bear.
function UnitScan.SkipLoneDruid(bot)
	return UnitScan.switch.druid and bot:GetUnitName() ~= "npc_dota_hero_lone_druid_bear" or false
end

local function FindSummoner()
	local found = false
	for _, team in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
		for _, playerId in pairs(GetTeamPlayers(team)) do
			local name = GetSelectedHeroName(playerId)
			if name == nil or name == "" then
				return nil
			end
			found = found or SUMMONERS[name] == true
		end
	end
	return found
end

local parity = { checks = 0, heroes = 0, missing = 0, surplus = 0, order = 0, summons = 0 }

local function Failed(bot, what, unit)
	print(
		string.format(
			"[SHy-UNITS] t=%.0f %s parity-failed what=%s unit=%s team=%s",
			DotaTime(),
			HeroName(bot),
			what,
			tostring(unit:GetUnitName()),
			tostring(unit:GetTeam())
		)
	)
end

-- A unit that is no hero but counts in RefreshNearby.
local function CountsInRetreat(unit)
	local name = unit:GetUnitName()
	for _, part in ipairs(SUMMONS) do
		if string.find(name, part, 1, true) then
			return true
		end
	end
	return string.find(name, "tower", 1, true) ~= nil and unit:GetAttackDamage() > 0
end

-- Compares the hero lists with the heroes of the full list.
local function CheckParity(Fu, bot)
	parity.checks = parity.checks + 1
	local own, other = GetTeam(), GetOpposingTeam()
	local function IsCounted(unit)
		return Fu.IsValidHero(unit) and (unit:GetTeam() == own or unit:GetTeam() == other)
	end
	local listed, place = {}, { [own] = {}, [other] = {} }
	for _, unit in ipairs(ReadHeroes()) do
		if IsCounted(unit) then
			listed[unit] = true
			table.insert(place[unit:GetTeam()], unit)
		end
	end
	local seen, sameOrder = { [own] = 0, [other] = 0 }, true
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL)) do
		if IsCounted(unit) then
			local team = unit:GetTeam()
			parity.heroes = parity.heroes + 1
			seen[team] = seen[team] + 1
			sameOrder = sameOrder and place[team][seen[team]] == unit
			if listed[unit] then
				listed[unit] = nil
			else
				parity.missing = parity.missing + 1
				if heroesOk then
					heroesOk = false
					Failed(bot, "hero-missing", unit)
				end
			end
		elseif
			summonerInGame == false
			and Fu.IsValid(unit)
			and (unit:GetTeam() == own or unit:GetTeam() == other)
			and CountsInRetreat(unit)
		then
			parity.summons = parity.summons + 1
			if summonsOk then
				summonsOk = false
				Failed(bot, "summon-missing", unit)
			end
		end
	end
	for unit in pairs(listed) do
		parity.surplus = parity.surplus + 1
		if heroesOk then
			heroesOk = false
			Failed(bot, "hero-surplus", unit)
		end
	end
	if not sameOrder then
		parity.order = parity.order + 1
	end
end

-- The calls timed against each other. `calls` in a row make a batch longer than one step of the clock (0.015 ms).
local BENCH = {
	{
		name = "all",
		calls = 10,
		run = function()
			return GetUnitList(UNIT_LIST_ALL)
		end,
	},
	{
		-- The list, and the two tests RefreshNearby makes on each unit first.
		name = "allLoop",
		calls = 10,
		run = function(Fu, bot)
			local near = {}
			for _, unit in pairs(GetUnitList(UNIT_LIST_ALL)) do
				if Fu.IsValid(unit) and GetUnitToUnitDistance(bot, unit) <= 1600 then
					near[#near + 1] = unit
				end
			end
			return near
		end,
	},
	{ name = "heroes", calls = 20, run = ReadHeroes },
	{
		name = "nearEnemies",
		calls = 50,
		run = function(_, bot)
			return bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE)
		end,
	},
	{
		name = "nearAllies",
		calls = 50,
		run = function(_, bot)
			return bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE)
		end,
	},
	{
		name = "nearCreeps",
		calls = 50,
		run = function(_, bot)
			return bot:GetNearbyCreeps(1600, true)
		end,
	},
	{
		name = "nearTowers",
		calls = 50,
		run = function(_, bot)
			return bot:GetNearbyTowers(1200, true)
		end,
	},
}
local benchTotals = { fight = {}, quiet = {} }
local benchNext = 1

local function TimeOne(Fu, bot)
	if RealTime == nil then
		return
	end
	local op = BENCH[benchNext]
	benchNext = benchNext % #BENCH + 1
	local when = #(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) >= 2 and "fight" or "quiet"
	local list = nil
	local startedAt = RealTime()
	for _ = 1, op.calls do
		list = op.run(Fu, bot)
	end
	local seconds = RealTime() - startedAt
	local total = benchTotals[when][op.name]
	if total == nil then
		total = { seconds = 0, calls = 0, units = 0, batches = 0 }
		benchTotals[when][op.name] = total
	end
	total.seconds = total.seconds + seconds
	total.calls = total.calls + op.calls
	total.units = total.units + #(list or {})
	total.batches = total.batches + 1
end

-- The steps of retreat's GetDesire: Lap(name) ends the running step and starts `name`.
local STEPS = {
	"entry",
	"exits",
	"check",
	"near",
	"strength",
	"holds",
	"summons",
	"hard",
	"roshan",
	"status",
	"creepLow",
	"run",
	"score",
	"after",
}
local STEP_ARMS = { off = "off", off2 = "off", ["units.all"] = "all" }
-- `other` is not printed. Its arms are timed all the same: the clock reads must cost every arm alike.
local stepTotals = { off = { polls = 0 }, all = { polls = 0 }, other = { polls = 0 } }
local pollTotals, stepName, stepAt = nil, nil, nil

function UnitScan.Lap(name)
	if pollTotals == nil then
		return
	end
	local now = RealTime()
	if stepName ~= nil then
		pollTotals[stepName] = (pollTotals[stepName] or 0) + now - stepAt
	end
	stepName, stepAt = name, now
end

local function EndPoll(...)
	UnitScan.Lap(nil)
	pollTotals = nil
	return ...
end

-- Returns retreat's GetDesire with its steps timed.
function UnitScan.TimePoll(getDesire)
	if RealTime == nil then
		return getDesire
	end
	return function(...)
		pollTotals, stepName = stepTotals[STEP_ARMS[PerfAb.Arm()] or "other"], nil
		pollTotals.polls = pollTotals.polls + 1
		UnitScan.Lap("entry")
		return EndPoll(getDesire(...))
	end
end

local function Report(bot)
	local now, name = DotaTime(), HeroName(bot)
	print(
		string.format(
			"[SHy-UNITS] t=%.0f %s parity checks=%d heroes=%d missing=%d surplus=%d order=%d summons=%d heroesOk=%s"
				.. " summonsOk=%s",
			now,
			name,
			parity.checks,
			parity.heroes,
			parity.missing,
			parity.surplus,
			parity.order,
			parity.summons,
			tostring(heroesOk),
			tostring(summonsOk)
		)
	)
	for _, when in ipairs({ "fight", "quiet" }) do
		local parts, batches = {}, 0
		for _, op in ipairs(BENCH) do
			local total = benchTotals[when][op.name]
			if total ~= nil then
				batches = batches + total.batches
				parts[#parts + 1] = string.format(
					"%s=%.2f/%.1f",
					op.name,
					total.seconds * 1000000 / total.calls,
					total.units / total.batches
				)
			end
		end
		if batches > 0 then
			print(
				string.format(
					"[SHy-UNITS] t=%.0f %s bench when=%s batches=%d %s",
					now,
					name,
					when,
					batches,
					table.concat(parts, " ")
				)
			)
		end
	end
	for _, arm in ipairs({ "off", "all" }) do
		local totals = stepTotals[arm]
		if totals.polls > 0 then
			local parts, sum = {}, 0
			for _, step in ipairs(STEPS) do
				local each = (totals[step] or 0) * 1000000 / totals.polls
				sum = sum + (step == "check" and 0 or each)
				parts[#parts + 1] = string.format("%s=%.1f", step, each)
			end
			print(
				string.format(
					"[SHy-UNITS] t=%.0f %s steps arm=%s polls=%d total=%.1f %s",
					now,
					name,
					arm,
					totals.polls,
					sum,
					table.concat(parts, " ")
				)
			)
		end
	end
end

local nextAt, reportAt, checkNext, broken = nil, nil, true, false

local function Step(Fu, bot)
	local now = GameTime()
	if nextAt ~= nil and now < nextAt then
		return
	end
	nextAt = now + STEP_EVERY
	if summonerInGame == nil then
		summonerInGame = FindSummoner()
		if summonerInGame ~= nil then
			print(
				string.format(
					"[SHy-UNITS] t=%.0f %s source retreat=%s",
					DotaTime(),
					HeroName(bot),
					summonerInGame and "all" or "heroes"
				)
			)
		end
	end
	if checkNext then
		CheckParity(Fu, bot)
	else
		TimeOne(Fu, bot)
	end
	checkNext = not checkNext
	reportAt = reportAt or now + REPORT_WINDOW
	if now >= reportAt then
		reportAt = now + REPORT_WINDOW
		Report(bot)
	end
end

-- The check and the timing, a step every 2 seconds per team, in whatever arm the frame has. An error ends them.
function UnitScan.Tick(Fu, bot)
	if broken then
		return
	end
	local ok, problem = pcall(Step, Fu, bot)
	if not ok then
		broken = true
		heroesOk = false
		pcall(print, string.format("[SHy-ERROR] t=%.0f - unit_scan stopped: %s", DotaTime(), tostring(problem)))
	end
end

return UnitScan
