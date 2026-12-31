-- Human objective probe (#111, maintainer 2026-12-12: "sure", to watching what a human does when capturing an
-- outpost). Since 7.42 no bot hero has ability_capture (docs/BOT_API_RUNTIME.md, "No map abilities on heroes"), and
-- a bot has ability_lamp_use only from its first Valve watcher visit on (games 306-314). Does a HUMAN hero carry
-- ability_capture / ability_lamp_use (always, only near the objective, only during the channel), and what does its
-- channel look like from the bot API? Games 215 and 314: a human reads nil until its first capture / lamp cast and
-- hidden after it. Log only, no decision reads it.
--
-- Who is human: the player IDs of GetTeamPlayers(GetTeam()) whose IsPlayerBot reads false (role.lua's read, which the
-- human's chat commands rely on), each matched to its hero by GetPlayerID (a team slot, else the allied hero list;
-- docs/BOT_API_RUNTIME.md: on Dire with a human the GetTeamPlayers order is not the slot order); a slot whose IsBot()
-- reads false is the fallback. The prober is told apart by its player ID, not by its handle.
-- One bot per team (the first living bot slot) checks the team's human heroes every EVERY seconds. A human within
-- NEAR of an outpost (unit list, name like outpost_native.lua's) or a watcher (a lantern unit, else
-- watcher_rules.lua SPOTS) opens a window; it closes past EXIT, on death, or when another objective is nearer:
--   [SHy-HUMAN] t= <human> objective kind=outpost|watcher at= edge=enter|change dist= active= channel= casting=
--               capture= lamp= by=<probing bot> botCapture= botLamp= botDist= owner=
--               on entry and whenever active / channel / casting / capture / lamp change (at most once per LOG_GAP
--               per human; a held change prints at the next check). capture / lamp: nil | ok | hidden | ? (read
--               failed); owner: the outpost's team (- for a watcher spot).
--   [SHy-HUMAN] t= <human> objective-end kind= at= why=left|dead|other|no-read secs= channelSecs= maxActive=<names seen>
--               captureSeen= lampSeen= owner-before= owner-after=   (owner flip = a capture happened)
--   [SHy-HUMAN] t= <human> objective-cast spell= loc= kind= dist=   a human ally's cast whose name holds "capture" or
--               "lamp" (the shared cast callback, enemy_spell_tracker.lua AddCastListener); a cast whose location
--               is 0,0 (no location) is left out
--   [SHy-HUMAN] t= <bot> objective-probe by= humans= outposts= watchers=   when the prober or the humans change
--   [SHy-HUMAN] t= <bot> objective-probe-scan team= players=<pid:IsPlayerBot,...> members=<slot:name:IsBot:pid,...>
--               humans=<n> found= prober= readError= extraArg=   once per team after the horn, also with no human:
--               what each read returned (? = the read failed). extraArg: IsBot() called with one extra nil argument,
--               as the first version of Try did (ok:<value read> | error:<message>).
-- Every read on a handle is pcall'd and prints ? on failure; an error in the probe itself prints
-- `objective-probe error=` once and stops the probe.
local Rules = require(GetScriptDirectory() .. "/lib/systems/watcher_rules")

local P = {}

P.NEAR = 600 -- a window opens this close to an objective
P.EXIT = 700 -- and closes past this (no flapping at the edge)
P.EVERY = 0.5 -- seconds between checks, per team
P.LOG_GAP = 1 -- at most one objective line per human this often
P.REFRESH = 5 -- who is human, who probes
P.SCAN_EVERY = 30 -- the unit list is searched again while fewer than two outposts are known
P.CAST_GAP = 1
-- Where our own capture code (before 7.42) found the two outposts (outpost_native.lua SPOTS): used while the unit
-- list gives none.
P.OUTPOST_SPOTS = { { x = -4096, y = -448 }, { x = 3392, y = -448 } }

local teams = {} -- per team: humans, prober, objectives, windows
local stopped = false
local formatErrorLogged = false
local firstReadError = nil -- the first failed handle read, for the scan line

local function Short(name)
	return (string.gsub(tostring(name or "?"), "npc_dota_hero_", ""))
end

local function Print(fmt, ...)
	local ok, line = pcall(string.format, fmt, ...)
	if ok then
		pcall(print, line)
	elseif not formatErrorLogged then
		formatErrorLogged = true
		pcall(print, "[SHy-HUMAN] objective-probe format-error=" .. tostring(line) .. " fmt=" .. tostring(fmt))
	end
end

-- An error message as one key=value token.
local function Clip(text)
	return (string.gsub(string.sub(tostring(text), 1, 80), "%s", "_"))
end

-- A method call on a handle with exactly the arguments given: value, true; or nil, false, the error. The first
-- version always passed one argument more (an explicit nil); in the test game on 63eb5ea (a human Ogre Magi on Dire)
-- it found no human at all, while a direct GetTeamMember(i):IsBot() read the human in the same game
-- ([SHy-GLYPH] humans=1, [SHy-LH] ally=ogre_magi human=1). The same console had "IsPlayerBot parameter 1: expected
-- integer but got void." 10 times every 5 s (2 teams x 5 slots per refresh): IsBot and GetPlayerID both failed with
-- the extra argument, so IsHuman fell through to IsPlayerBot(nil). objective-probe-scan prints extraArg= to show it.
local function Try(unit, method, ...)
	if unit == nil then
		return nil, false, "nil handle"
	end
	local okGet, fn = pcall(function()
		return unit[method]
	end)
	local ok, value
	if okGet and fn ~= nil then
		ok, value = pcall(fn, unit, ...)
	else
		ok, value = false, okGet and ("no " .. tostring(method)) or fn
	end
	if not ok then
		firstReadError = firstReadError or (tostring(method) .. ":" .. Clip(value))
		return nil, false, value
	end
	return value, true
end
P.Try = Try

local function PidOf(unit)
	local pid, ok = Try(unit, "GetPlayerID")
	return ok and type(pid) == "number" and pid or nil
end

local function NameOf(unit)
	local name = Try(unit, "GetUnitName")
	return Short(name)
end

local function Xy(x, y)
	return string.format("%d,%d", math.floor(x), math.floor(y))
end

local function Dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- nil | ok | hidden | ? for an ability by name.
local function AbilityState(unit, name)
	local ability, ok = Try(unit, "GetAbilityByName", name)
	if not ok then
		return "?"
	end
	if ability == nil then
		return "nil"
	end
	local isNull, okNull = Try(ability, "IsNull")
	if okNull and isNull then
		return "nil"
	end
	local hidden, okHidden = Try(ability, "IsHidden")
	if not okHidden then
		return "ok/hidden=?"
	end
	return hidden and "hidden" or "ok"
end

local function ActiveName(unit)
	local active, ok = Try(unit, "GetCurrentActiveAbility")
	if not ok then
		return "?"
	end
	if active == nil then
		return "-"
	end
	local isNull = Try(active, "IsNull")
	if isNull then
		return "-"
	end
	local name, okName = Try(active, "GetName")
	return okName and tostring(name) or "?"
end

-- Shared with outpost_native.lua (its native-wait line reads a bot the same way).
P.AbilityState = AbilityState
P.ActiveName = ActiveName

local function BoolText(unit, method)
	local value, ok = Try(unit, method)
	if not ok then
		return "?"
	end
	return tostring(value == true)
end

local function IsOutpostName(name)
	local lower = string.lower(tostring(name or ""))
	-- class npc_dota_watch_tower, unit name #DOTA_OutpostName_North / _South (outpost_native.lua owner-signals)
	return string.find(lower, "outpost", 1, true) ~= nil or string.find(lower, "watch_tower", 1, true) ~= nil
end

local function IsLanternName(name)
	return string.find(string.lower(tostring(name or "")), "lantern", 1, true) ~= nil
end

local function State(team)
	local state = teams[team]
	if state == nil then
		state = {
			refreshAt = -999,
			checkAt = -999,
			scanAt = -999,
			humans = {},
			humanPids = {},
			prober = nil,
			proberPid = nil,
			outposts = {},
			lanterns = {},
			windows = {},
			castAt = {},
			key = nil,
		}
		teams[team] = state
	end
	return state
end

-- IsBot() strictly false (else IsPlayerBot of its player ID, as role.lua reads it): a human. A failed read counts as
-- a bot (it traces nobody).
local function IsHuman(member)
	local isBot, ok = Try(member, "IsBot")
	if ok and isBot ~= nil then
		return isBot == false
	end
	-- Only a number: IsPlayerBot(nil) prints an engine warning and does not read false.
	local playerId = PidOf(member)
	if playerId == nil then
		return false
	end
	local okPlayer, playerBot = pcall(IsPlayerBot, playerId)
	return okPlayer and playerBot == false
end

-- The team's player IDs whose IsPlayerBot reads false.
local function HumanPids(team)
	local okList, ids = pcall(GetTeamPlayers, team)
	local pids = {}
	for _, pid in ipairs(okList and type(ids) == "table" and ids or {}) do
		local okBot, isBot = pcall(IsPlayerBot, pid)
		if okBot and isBot == false then
			pids[#pids + 1] = pid
		end
	end
	return pids
end

-- The hero of a player ID: the team slot whose hero has that GetPlayerID, else an allied hero (not an illusion) with
-- it. Slots first: a Meepo clone or a Tempest Double in the hero list shares the player ID. unit, slot (nil when found
-- in the list); nil when neither has it.
local function HeroOf(pid)
	for slot = 1, 5 do
		local okMember, member = pcall(GetTeamMember, slot)
		if okMember and member ~= nil and Try(member, "IsNull") ~= true and PidOf(member) == pid then
			return member, slot
		end
	end
	local okList, units = pcall(GetUnitList, UNIT_LIST_ALLIED_HEROES)
	for _, unit in ipairs(okList and type(units) == "table" and units or {}) do
		if
			Try(unit, "IsNull") ~= true
			and Try(unit, "IsHero") == true
			and Try(unit, "IsIllusion") ~= true
			and PidOf(unit) == pid
		then
			return unit, nil
		end
	end
	return nil, nil
end

local function Scan(state, now)
	state.scanAt = now
	local okList, units = pcall(GetUnitList, UNIT_LIST_ALL)
	local outposts, lanterns = {}, {}
	for _, unit in pairs(okList and units or {}) do
		local isNull = Try(unit, "IsNull")
		local isHero = Try(unit, "IsHero")
		if unit ~= nil and isNull == false and isHero ~= true then
			local name = Try(unit, "GetUnitName")
			local outpost, lantern = IsOutpostName(name), IsLanternName(name)
			local loc = (outpost or lantern) and Try(unit, "GetLocation") or nil
			if loc ~= nil then
				local kind = outpost and "outpost" or "watcher"
				local entry = { unit = unit, kind = kind, x = loc.x, y = loc.y, key = kind .. "@" .. Xy(loc.x, loc.y) }
				if outpost then
					outposts[#outposts + 1] = entry
				else
					lanterns[#lanterns + 1] = entry
				end
			end
		end
	end
	if #outposts >= #state.outposts then
		state.outposts = outposts
	end
	if #lanterns >= #state.lanterns then
		state.lanterns = lanterns
	end
	state.objectives = nil
end

local function Spot(kind, x, y)
	return { kind = kind, x = x, y = y, key = kind .. "@" .. Xy(x, y) }
end

-- Every objective: outposts (units, else the two spots), lantern units, then the watcher spots not next to one.
-- Built once per scan, so a window keeps the same objective.
local function Objectives(state)
	if state.objectives ~= nil then
		return state.objectives
	end
	local list = {}
	if #state.outposts > 0 then
		for _, outpost in ipairs(state.outposts) do
			list[#list + 1] = outpost
		end
	else
		for _, spot in ipairs(P.OUTPOST_SPOTS) do
			list[#list + 1] = Spot("outpost", spot.x, spot.y)
		end
	end
	for _, lantern in ipairs(state.lanterns) do
		list[#list + 1] = lantern
	end
	for _, spot in ipairs(Rules.SPOTS) do
		local covered = false
		for _, lantern in ipairs(state.lanterns) do
			covered = covered or Dist(spot.x, spot.y, lantern.x, lantern.y) < 300
		end
		if not covered then
			list[#list + 1] = Spot("watcher", spot.x, spot.y)
		end
	end
	state.objectives = list
	return list
end

local function OwnerText(objective)
	if objective == nil or objective.unit == nil then
		return "-"
	end
	local team, ok = Try(objective.unit, "GetTeam")
	return ok and team ~= nil and tostring(team) or "?"
end

-- Once per team after the horn, also with no human found: what each read returned.
local function ScanLine(state, bot, now, names)
	local players = {}
	local okList, ids = pcall(GetTeamPlayers, GetTeam())
	for _, pid in ipairs(okList and type(ids) == "table" and ids or {}) do
		local okBot, isBot = pcall(IsPlayerBot, pid)
		players[#players + 1] = tostring(pid) .. ":" .. (okBot and tostring(isBot) or "?")
	end
	local members, extraArg = {}, "-"
	for slot = 1, 5 do
		local okMember, member = pcall(GetTeamMember, slot)
		if not okMember then
			members[#members + 1] = slot .. ":?"
		elseif member == nil then
			members[#members + 1] = slot .. ":nil"
		else
			local isBot, okIsBot = Try(member, "IsBot")
			local pid, okPid = Try(member, "GetPlayerID")
			members[#members + 1] = slot
				.. ":"
				.. NameOf(member)
				.. ":"
				.. (okIsBot and tostring(isBot) or "?")
				.. ":"
				.. (okPid and tostring(pid) or "?")
			if extraArg == "-" then
				-- The first version's read: IsBot with one explicit nil argument more.
				local okExtra, extraValue = pcall(function()
					return member.IsBot(member, nil)
				end)
				extraArg = okExtra and ("ok:" .. tostring(extraValue)) or ("error:" .. Clip(extraValue))
			end
		end
	end
	Print(
		"[SHy-HUMAN] t=%.0f %s objective-probe-scan team=%s players=%s members=%s humans=%d found=%s prober=%s "
			.. "readError=%s extraArg=%s",
		now,
		NameOf(bot),
		tostring(GetTeam()),
		#players > 0 and table.concat(players, ",") or (okList and "-" or "?"),
		table.concat(members, ","),
		#state.humans,
		#names > 0 and table.concat(names, ",") or "-",
		tostring(state.proberPid),
		firstReadError or "-",
		extraArg
	)
end

local function Refresh(state, bot, now)
	state.refreshAt = now
	local humans, names, humanPids = {}, {}, {}
	local prober, proberSlot, firstBot, firstBotSlot = nil, nil, nil, nil
	local function AddHuman(unit, pid, slot, via)
		if pid ~= nil and humanPids[pid] then
			return
		end
		local key = pid ~= nil and ("pid" .. pid) or ("slot" .. tostring(slot))
		if pid ~= nil then
			humanPids[pid] = true
		end
		humans[#humans + 1] = { unit = unit, pid = pid, slot = slot, key = key }
		names[#names + 1] = key .. (slot ~= nil and "@slot" .. slot or "") .. ":" .. NameOf(unit) .. ":" .. via
	end
	-- By player ID (IsPlayerBot false), each matched to its hero by GetPlayerID.
	for _, pid in ipairs(HumanPids(GetTeam())) do
		local unit, slot = HeroOf(pid)
		if unit ~= nil then
			AddHuman(unit, pid, slot, "pid")
		end
	end
	-- The team slots: the IsBot() fallback, and the prober (the first living bot slot).
	for slot = 1, 5 do
		local okMember, member = pcall(GetTeamMember, slot)
		member = okMember and member or nil
		if member ~= nil and Try(member, "IsNull") ~= true then
			local pid = PidOf(member)
			local human = pid ~= nil and humanPids[pid] == true
			if not human and IsHuman(member) then
				AddHuman(member, pid, slot, "isbot")
				human = true
			end
			if not human then
				if firstBot == nil then
					firstBot, firstBotSlot = member, slot
				end
				if prober == nil and Try(member, "IsAlive") == true then
					prober, proberSlot = member, slot
				end
			end
		end
	end
	state.humans = humans
	state.humanPids = humanPids
	state.prober = prober or firstBot
	state.proberPid = state.prober ~= nil and PidOf(state.prober) or nil
	proberSlot = proberSlot or firstBotSlot
	if now >= 0 and not state.scanLogged then
		state.scanLogged = true
		ScanLine(state, bot, now, names)
	end
	if #humans > 0 and not state.listening then
		state.listening = true
		local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
		if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
			pcall(EnemySpells.AddCastListener, P.OnCast)
		end
	end
	if #humans > 0 and #state.outposts < #P.OUTPOST_SPOTS and now - state.scanAt >= P.SCAN_EVERY then
		Scan(state, now)
	end
	local key = tostring(proberSlot) .. "|" .. table.concat(names, ",")
	if #humans > 0 and key ~= state.key and state.prober ~= nil then
		state.key = key
		local watchers = 0
		for _, objective in ipairs(Objectives(state)) do
			watchers = watchers + (objective.kind == "watcher" and 1 or 0)
		end
		Print(
			"[SHy-HUMAN] t=%.0f %s objective-probe by=slot%s humans=%s outposts=%d outpostSrc=%s watchers=%d",
			now,
			NameOf(state.prober),
			tostring(proberSlot),
			table.concat(names, ","),
			#state.outposts > 0 and #state.outposts or #P.OUTPOST_SPOTS,
			#state.outposts > 0 and "units" or "spots",
			watchers
		)
	end
end

local function NearestObjective(state, x, y)
	local best, bestDist = nil, math.huge
	for _, objective in ipairs(Objectives(state)) do
		local d = Dist(x, y, objective.x, objective.y)
		if d < bestDist then
			best, bestDist = objective, d
		end
	end
	return best, bestDist
end

local function SeenList(set)
	local names = {}
	for name in pairs(set) do
		names[#names + 1] = name
	end
	table.sort(names)
	return #names > 0 and table.concat(names, ",") or "-"
end

local function EndWindow(state, key, window, now, why)
	state.windows[key] = nil
	local channelSecs = window.channelSecs + (window.chanAt ~= nil and now - window.chanAt or 0)
	Print(
		"[SHy-HUMAN] t=%.0f %s objective-end kind=%s at=%s why=%s secs=%.1f channelSecs=%.1f maxActive=%s "
			.. "captureSeen=%s lampSeen=%s owner-before=%s owner-after=%s",
		now,
		window.hero,
		window.objective.kind,
		Xy(window.objective.x, window.objective.y),
		why,
		now - window.startAt,
		channelSecs,
		SeenList(window.activeSeen),
		SeenList(window.captureSeen),
		SeenList(window.lampSeen),
		window.ownerBefore,
		OwnerText(window.objective)
	)
end

local function Sample(state, bot, human, now)
	local unit, key = human.unit, human.key
	local window = state.windows[key]
	local alive = Try(unit, "IsAlive")
	local loc = alive and Try(unit, "GetLocation") or nil
	if loc == nil then
		if window ~= nil then
			EndWindow(state, key, window, now, alive == false and "dead" or "no-read")
		end
		return
	end
	local objective, dist = NearestObjective(state, loc.x, loc.y)
	if window ~= nil then
		local current = Dist(loc.x, loc.y, window.objective.x, window.objective.y)
		if current > P.EXIT then
			EndWindow(state, key, window, now, "left")
			window = nil
		elseif objective ~= nil and objective.key ~= window.objective.key and dist <= P.NEAR then
			EndWindow(state, key, window, now, "other")
			window = nil
		else
			objective, dist = window.objective, current
		end
	end
	if window == nil then
		if objective == nil or dist > P.NEAR then
			return
		end
		window = {
			objective = objective,
			hero = NameOf(unit),
			startAt = now,
			ownerBefore = OwnerText(objective),
			channelSecs = 0,
			activeSeen = {},
			captureSeen = {},
			lampSeen = {},
			loggedAt = -999,
		}
		state.windows[key] = window
	end
	local active = ActiveName(unit)
	local channel = BoolText(unit, "IsChanneling")
	local casting = BoolText(unit, "IsCastingAbility")
	local capture = AbilityState(unit, "ability_capture")
	local lamp = AbilityState(unit, "ability_lamp_use")
	if active ~= "-" then
		window.activeSeen[active] = true
	end
	window.captureSeen[capture] = true
	window.lampSeen[lamp] = true
	if channel == "true" and window.chanAt == nil then
		window.chanAt = now
	elseif channel ~= "true" and window.chanAt ~= nil then
		window.channelSecs = window.channelSecs + now - window.chanAt
		window.chanAt = nil
	end
	local readKey = table.concat({ active, channel, casting, capture, lamp }, "|")
	if readKey == window.lastKey or now - window.loggedAt < P.LOG_GAP then
		return
	end
	local edge = window.lastKey == nil and "enter" or "change"
	window.lastKey, window.loggedAt = readKey, now
	local botLoc = Try(bot, "GetLocation")
	Print(
		"[SHy-HUMAN] t=%.0f %s objective kind=%s at=%s edge=%s dist=%d active=%s channel=%s casting=%s capture=%s "
			.. "lamp=%s by=%s botCapture=%s botLamp=%s botDist=%s owner=%s",
		now,
		window.hero,
		objective.kind,
		Xy(objective.x, objective.y),
		edge,
		math.floor(dist),
		active,
		channel,
		casting,
		capture,
		lamp,
		NameOf(bot),
		AbilityState(bot, "ability_capture"),
		AbilityState(bot, "ability_lamp_use"),
		botLoc ~= nil and tostring(math.floor(Dist(botLoc.x, botLoc.y, objective.x, objective.y))) or "?",
		OwnerText(objective)
	)
end

local function Tick(bot)
	local now = DotaTime()
	local state = State(GetTeam())
	if now - state.refreshAt >= P.REFRESH or (now >= 0 and not state.scanLogged) then
		Refresh(state, bot, now)
	end
	-- The prober by player ID: GetBot() and GetTeamMember() may hand out different handles for one hero.
	if #state.humans == 0 or now - state.checkAt < P.EVERY then
		return
	end
	if state.proberPid ~= nil then
		if PidOf(bot) ~= state.proberPid then
			return
		end
	elseif bot ~= state.prober then
		return
	end
	state.checkAt = now
	for _, human in ipairs(state.humans) do
		Sample(state, bot, human, now)
		if NameOf(human.unit) == "life_stealer" then
			-- What a player's Infest looks like from here (#14).
			pcall(require(GetScriptDirectory() .. "/lib/systems/infest_probe").Human, human.unit)
		end
	end
end

-- Every item think of every bot (ability_item_usage_generic.lua). Cheap unless the team has a human.
function P.Tick(bot)
	if stopped or bot == nil then
		return
	end
	local ok, err = pcall(Tick, bot)
	if not ok then
		stopped = true
		Print("[SHy-HUMAN] t=%.0f objective-probe error=%s (probe stopped)", DotaTime(), tostring(err))
	end
end

-- The shared cast callback: a human ally's cast whose name holds "capture" or "lamp", with where it happened.
function P.OnCast(cast)
	if stopped or type(cast) ~= "table" or type(cast.spell) ~= "string" then
		return
	end
	local lower = string.lower(cast.spell)
	if string.find(lower, "capture", 1, true) == nil and string.find(lower, "lamp", 1, true) == nil then
		return
	end
	local team = GetTeam()
	if cast.team ~= team or cast.caster == nil then
		return
	end
	local state = State(team)
	local casterPid = PidOf(cast.caster)
	local human = casterPid ~= nil and state.humanPids[casterPid] == true or IsHuman(cast.caster)
	if not human then
		return
	end
	local loc = cast.location
	if loc ~= nil and (type(loc) == "table" or type(loc) == "userdata") then
		-- A second callback with location 0,0 follows every real cast (live game on 77ed2d5: loc=0,0 matched to the
		-- nearest watcher, 1-6s after each real cast): no location, so no line, and it does not use up the throttle.
		local okXy, zero = pcall(function()
			return math.abs(loc.x) < 1 and math.abs(loc.y) < 1
		end)
		if okXy and zero then
			return
		end
	end
	local now = DotaTime()
	local hero = Short(cast.heroName or NameOf(cast.caster))
	local throttleKey = hero .. "|" .. cast.spell
	if now - (state.castAt[throttleKey] or -999) < P.CAST_GAP then
		return
	end
	state.castAt[throttleKey] = now
	if loc == nil or type(loc) ~= "table" and type(loc) ~= "userdata" then
		loc = Try(cast.caster, "GetLocation")
	end
	local objective, dist = nil, nil
	if loc ~= nil then
		objective, dist = NearestObjective(state, loc.x, loc.y)
	end
	Print(
		"[SHy-HUMAN] t=%.0f %s objective-cast spell=%s loc=%s kind=%s at=%s dist=%s",
		now,
		hero,
		cast.spell,
		loc ~= nil and Xy(loc.x, loc.y) or "-",
		objective ~= nil and objective.kind or "-",
		objective ~= nil and Xy(objective.x, objective.y) or "-",
		dist ~= nil and tostring(math.floor(dist)) or "-"
	)
end

-- Tests: forget every team's state.
function P.Reset()
	teams = {}
	stopped = false
	formatErrorLogged = false
	firstReadError = nil
end

return P
