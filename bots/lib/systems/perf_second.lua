-- One game second at a time (#543): what the server tick cost, next to what was on the map in that second.
-- [SHy-PERF] prints a bot's 10 s window only when it is over budget and [SHy-PERFSUM] every 5 minutes, so a fight of
-- a few seconds cannot be read from them, and a headless game's tick time was only known per console time stamp
-- (whole wall seconds, about 9 for 30 game seconds). This probe keeps, for every game second, per team (one Lua state
-- per team):
--   wallMs   wall time (RealTime) per game second. A headless server runs as fast as the CPU allows, so wallMs / 30 is
--            the time of one server tick: engine and both teams' scripts. In a lobby it is about 1000 and says nothing
--            (a pause shows as one very long second).
--   ms       this team's timed script time in that second (every Perf.Wrap call, none left out), calls= how many,
--            peakMs= the longest one, gc= how many ended with less Lua memory than they started with
--   alive    own heroes alive at the end of the second
--   atk ret  own bots in attack or defend-ally mode / in retreat mode
--   push def lane farm  own bots in a push-tower mode / a defend-tower mode / laning mode / farm mode
--   hit      own heroes an enemy hero damaged within the last second
--   near     own heroes with an enemy hero within NEAR of them (what the bot API lets the team see)
--   eHeroes  enemy heroes alive in the team's unit list: those it sees, though an invisible one can stay listed
--            (docs/BOT_API_RUNTIME.md)
--   eUnits   every enemy unit in the team's unit list (heroes, creeps, summons, wards, buildings), not walked
--   probeMs  what reading that state cost. It runs after the timed call has ended, so it is in wallMs and not in
--            ms, [SHy-PERF] or [SHy-PERFSUM]: this field is the only place the probe's own cost shows.
-- Line, every WINDOW game seconds, one comma list per field with one value per second:
-- [SHy-PERFSEC] t=<end> <hero> team= from=<first game second> n=<seconds> span=<game s> wall=<RealTime at the start>
-- wallMs= ms= calls= peakMs= gc= probeMs= alive= atk= ret= push= def= lane= farm= hit= near= eHeroes= eUnits=
-- A value of -1 means the state could not be read in that second. `node tools/perf-seconds.js <log>` reads the lines.
-- Installed only while the [SHy-*] console lines are on (global_overrides.lua DebugLogOn), so a Workshop copy pays one
-- test per timed call and nothing else.
local PerfSecond = { active = false }

PerfSecond.WINDOW = 10 -- game seconds per line
PerfSecond.NEAR = 1600 -- the farthest GetNearbyHeroes looks
PerfSecond.HIT_WINDOW = 1.0 -- seconds back for hit=

local STATE_KEYS = { "alive", "atk", "ret", "push", "def", "lane", "farm", "hit", "near", "eHeroes", "eUnits" }

-- Active mode -> the field it is counted in. The mode names are engine globals; one the engine does not have is
-- left out.
local MODE_FIELD = {}
for name, field in pairs({
	BOT_MODE_ATTACK = "atk",
	BOT_MODE_DEFEND_ALLY = "atk",
	BOT_MODE_RETREAT = "ret",
	BOT_MODE_PUSH_TOWER_TOP = "push",
	BOT_MODE_PUSH_TOWER_MID = "push",
	BOT_MODE_PUSH_TOWER_BOT = "push",
	BOT_MODE_DEFEND_TOWER_TOP = "def",
	BOT_MODE_DEFEND_TOWER_MID = "def",
	BOT_MODE_DEFEND_TOWER_BOT = "def",
	BOT_MODE_LANING = "lane",
	BOT_MODE_FARM = "farm",
}) do
	local ok, mode = pcall(function()
		return _G[name]
	end)
	if ok and mode ~= nil then
		MODE_FIELD[mode] = field
	end
end

local rows = {}
local second = nil -- the game second being summed (math.floor(DotaTime()))
local startWall, startGame = nil, nil -- RealTime() and DotaTime() at the first timed call of that second
local lineWall, lineGame, lineFrom = nil, nil, nil -- the same for the first second of the running line
local scriptSeconds, calls, peak, sweeps = 0, 0, 0, 0

function PerfSecond.Install()
	if RealTime == nil then
		return false
	end
	PerfSecond.active = true
	return true
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- The team's state right now. Raises when the engine refuses a call: the caller keeps -1 for that second.
local function Sample()
	local state = { alive = 0, atk = 0, ret = 0, push = 0, def = 0, lane = 0, farm = 0, hit = 0, near = 0, eHeroes = 0 }
	state.eUnits = 0
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() then
			state.alive = state.alive + 1
			if member:IsBot() then
				local field = MODE_FIELD[member:GetActiveMode()]
				if field ~= nil then
					state[field] = state[field] + 1
				end
			end
			if member:WasRecentlyDamagedByAnyHero(PerfSecond.HIT_WINDOW) then
				state.hit = state.hit + 1
			end
			local enemies = member:GetNearbyHeroes(PerfSecond.NEAR, true, BOT_MODE_NONE)
			if type(enemies) == "table" and #enemies > 0 then
				state.near = state.near + 1
			end
		end
	end
	local enemyHeroes = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	if type(enemyHeroes) == "table" then
		for _, enemy in pairs(enemyHeroes) do
			if enemy ~= nil and not enemy:IsNull() and enemy:IsAlive() then
				state.eHeroes = state.eHeroes + 1
			end
		end
	end
	local enemyUnits = GetUnitList(UNIT_LIST_ENEMIES)
	if type(enemyUnits) == "table" then
		state.eUnits = #enemyUnits
	end
	return state
end

local function Join(key, format)
	local out = {}
	for i = 1, #rows do
		out[i] = string.format(format, rows[i][key])
	end
	return table.concat(out, ",")
end

-- The line of the seconds kept so far. Pure apart from reading `rows`: tests read it.
function PerfSecond.Format(now, heroName, team)
	return string.format(
		"[SHy-PERFSEC] t=%.0f %s team=%d from=%d n=%d span=%.1f wall=%.3f wallMs=%s ms=%s calls=%s peakMs=%s gc=%s"
			.. " probeMs=%s alive=%s atk=%s ret=%s push=%s def=%s lane=%s farm=%s hit=%s near=%s eHeroes=%s eUnits=%s",
		now,
		heroName,
		team,
		lineFrom or 0,
		#rows,
		now - (lineGame or now),
		lineWall or 0,
		Join("wallMs", "%.0f"),
		Join("ms", "%.1f"),
		Join("calls", "%d"),
		Join("peakMs", "%.1f"),
		Join("gc", "%d"),
		Join("probeMs", "%.2f"),
		Join("alive", "%d"),
		Join("atk", "%d"),
		Join("ret", "%d"),
		Join("push", "%d"),
		Join("def", "%d"),
		Join("lane", "%d"),
		Join("farm", "%d"),
		Join("hit", "%d"),
		Join("near", "%d"),
		Join("eHeroes", "%d"),
		Join("eUnits", "%d")
	)
end

-- Ends the second that was being summed: its wall time, its script time and the team's state go into one row.
local function Close(now, bot)
	local wall = RealTime()
	if second ~= nil then
		local gameSpan = now - startGame
		local row = {
			wallMs = gameSpan > 0 and 1000 * (wall - startWall) / gameSpan or 0,
			ms = scriptSeconds * 1000,
			calls = calls,
			peakMs = peak * 1000,
			gc = sweeps,
		}
		local ok, state = pcall(Sample)
		row.probeMs = (RealTime() - wall) * 1000
		for i = 1, #STATE_KEYS do
			local key = STATE_KEYS[i]
			row[key] = ok and type(state) == "table" and state[key] or -1
		end
		if #rows == 0 then
			lineWall, lineGame, lineFrom = startWall, startGame, second
		end
		rows[#rows + 1] = row
		if #rows >= PerfSecond.WINDOW then
			if bot ~= nil then
				pcall(print, PerfSecond.Format(now, ShortName(bot), GetTeam()))
			end
			rows = {}
		end
	end
	startWall, startGame = wall, now
	scriptSeconds, calls, peak, sweeps = 0, 0, 0, 0
end

-- Called from every timed call (perf.lua Record) with DotaTime(), the call's seconds and whether a collection ran
-- inside it. Returns true when this call closed a second (the state was read, so Lua memory moved).
function PerfSecond.Add(now, seconds, swept, bot)
	if not PerfSecond.active then
		return false
	end
	local closed = false
	local key = math.floor(now)
	if key ~= second then
		Close(now, bot)
		second = key
		closed = true
	end
	scriptSeconds = scriptSeconds + seconds
	calls = calls + 1
	if seconds > peak then
		peak = seconds
	end
	if swept then
		sweeps = sweeps + 1
	end
	return closed
end

return PerfSecond
