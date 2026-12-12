-- Valve's own outpost mode, on trial behind a switch (#111; maintainer's 2026-11-21 item "Test whether Valve's own
-- outpost mode still captures"). Since 7.42 no bot hero has ability_capture, so our mode_outpost_generic.lua never
-- captures ([SHy-OUTPOST] capture-off). Valve's watcher mode lights watchers by itself: the hidden ability_lamp_use
-- shows up only during its own visit (#370, game 118). The same test for outposts: with
-- Customize.Outpost_Native_Trial = true, mode_outpost_generic.lua defines no mode callbacks, so BOT_MODE_OUTPOST (26)
-- is the engine's, and this file only watches it and rescues a stalled visit. With the switch off it does nothing.
--
-- Observe (every item think, ability_item_usage_generic.lua, next to the watcher observer):
--   [SHy-OUTPOST] native-enter        a visit starts (mode 26 became active): desire, GetTarget(), the outpost it is
--                                     about (src=target|scan|spot|none), its team, distance, capture ability;
--   [SHy-OUTPOST] native-channel      a channel starts in mode 26 or within NEAR of a known outpost (ability name,
--                                     expected ability_capture); native-cast: the same for a cast / use start;
--   [SHy-OUTPOST] native-channel-end  that channel ended: ability, secs (a capture is 6s), the outpost's team;
--   [SHy-OUTPOST] native-exit         the visit ended (out of mode 26 for GRACE, a rescue, death): secs, moved,
--                                     minDist, channel, channelSecs, flips, the capture ability read on the way in,
--                                     the outpost's team at the start and at the end, capture= (read now) and
--                                     captureMax= (the best read in the visit: nil < hidden < ok; - = never read);
--   [SHy-OUTPOST] native-wait         once per second while the bot stands within WAIT_RADIUS (200) of the outpost,
--                                     for its first WAIT_SECS (8) there (watcher_rules.lua R.OUTPOST: no rescue fires
--                                     in that window, the skip included, so Valve's mode gets time to capture): secs,
--                                     dist, capture= / lamp= (nil | hidden | ok, human_objective_probe.lua
--                                     AbilityState), active=, channel=, owner=, held= (the rescue it holds, or -);
--   [SHy-OUTPOST] native-wait-end     that window closed: why=time | left | low-hp (a safety exit: the held rescue
--                                     goes at once), secs, dist, captureMax, held; why=enemy (an enemy hero within
--                                     WAIT_ENEMY, once per approach) only pauses it: no hold while the enemy is near,
--                                     then the window holds again on its own clock;
--   [SHy-OUTPOST] rescue              a stalled visit is taken over (why=no-progress|too-long|skip|low-hp); the
--                                     walk's end is [SHy-OUTPOST] rescue-end (watcher_native.lua RescueDesire);
--   [SHy-OUTPOST] owner               per team: an outpost unit's team changed (first read: was=-);
--   [SHy-OUTPOST] owner-signals       per team, when the number of outpost units found changes: what is read;
--   [SHy-OUTPOST] state capture=      once per bot after the horn: does the bot have ability_capture.
-- The rescue reuses the watcher's (watcher_native.lua BeginRescue: team roam walks the bot to its lane front, or to
-- our nearest safe tower of that lane when enemy heroes were seen near the front, and
-- the outpost is skipped for SKIP_SECS) with the outpost limits of watcher_rules.lua (R.OUTPOST: a capture channel
-- is never cut).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local Rules = require(GetScriptDirectory() .. "/lib/systems/watcher_rules")
local WatcherNative = require(GetScriptDirectory() .. "/lib/systems/watcher_native")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local Probe = require(GetScriptDirectory() .. "/lib/systems/human_objective_probe")

local M = {}

local LIMITS = Rules.OUTPOST
local OUTPOST_MODE = BOT_MODE_OUTPOST or 26
local OWNER_EVERY = 3 -- outpost team reads, per team
local SCAN_EVERY = 30 -- the unit list is searched for outposts again this often while fewer than two are known
local CAPTURE_READ_FROM = 900 -- read ability_capture on the way in from this close, every 100 closer
-- Where our own capture code (before 7.42) found the two outposts (capture-giveup at=, games 018-028). Only a guess
-- on 7.42: used to name the outpost when neither GetTarget() nor the unit list gives it.
local SPOTS = { { x = -4096, y = -448 }, { x = 3392, y = -448 } }

-- Per team (a module may be shared by both teams' bots): the outpost units found and their last read team.
local teams = {}

-- The switch: Customize.Outpost_Native_Trial (bots/customize/general.lua), off unless exactly true.
function M.TrialOn()
	return CustomLoader ~= nil and CustomLoader.Enable ~= false and CustomLoader.Outpost_Native_Trial == true
end
local trialOn = M.TrialOn()

local function Hero(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Log(fmt, ...)
	local ok, line = pcall(string.format, fmt, ...)
	if ok then
		pcall(print, line)
	end
end

local function Xy(x, y)
	return string.format("%d,%d", math.floor(x), math.floor(y))
end

local function CaptureState(bot)
	local ok, capture = pcall(bot.GetAbilityByName, bot, "ability_capture")
	if not ok or capture == nil or capture:IsNull() then
		return "nil"
	end
	local okC, castable = pcall(capture.IsFullyCastable, capture)
	return "ok/castable=" .. tostring(okC and castable)
end

-- The best capture read of a visit: nil < (a failed read) < hidden < ok.
local CAPTURE_RANK = { ["nil"] = 1, hidden = 3, ok = 4 }

-- ability_capture as nil | hidden | ok (human_objective_probe.lua AbilityState); keeps visit.captureMax.
local function ReadCapture(bot, visit)
	local state = Probe.AbilityState(bot, "ability_capture")
	if visit ~= nil then
		local rank = CAPTURE_RANK[state] or 2
		if visit.captureMax == nil or rank > (CAPTURE_RANK[visit.captureMax] or 2) then
			visit.captureMax = state
		end
	end
	return state
end

local function IsOutpostName(name)
	local lower = string.lower(tostring(name or ""))
	-- Outposts: class npc_dota_watch_tower, unit name #DOTA_OutpostName_North / _South (games 018-028).
	return string.find(lower, "outpost", 1, true) ~= nil or string.find(lower, "watch_tower", 1, true) ~= nil
end

local function UnitTeam(unit)
	local ok, team = pcall(function()
		return not unit:IsNull() and unit:GetTeam() or nil
	end)
	return ok and team or nil
end

local function Team(bot)
	local team = bot:GetTeam()
	local state = teams[team]
	if state == nil then
		state = { at = -999, scanAt = -999, outposts = {}, loggedCount = -1 }
		teams[team] = state
	end
	return state
end

local function Scan(bot, state, now)
	state.scanAt = now
	local found = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
		if unit ~= nil and not unit:IsNull() and not unit:IsHero() and IsOutpostName(unit:GetUnitName()) then
			local loc = unit:GetLocation()
			found[#found + 1] = { unit = unit, name = unit:GetUnitName(), key = Xy(loc.x, loc.y), x = loc.x, y = loc.y }
		end
	end
	if #found > #state.outposts then
		state.outposts = found
	end
	if #state.outposts ~= state.loggedCount then
		state.loggedCount = #state.outposts
		local names = {}
		for _, outpost in ipairs(state.outposts) do
			names[#names + 1] = outpost.name .. "@" .. outpost.key
		end
		Log(
			"[SHy-OUTPOST] t=%.0f %s owner-signals team=%d found=%d units=%s signal=GetUnitList(ALL)-name-outpost:GetTeam() every=%ds",
			now,
			Hero(bot),
			bot:GetTeam(),
			#state.outposts,
			#names > 0 and table.concat(names, ",") or "-",
			OWNER_EVERY
		)
	end
end

-- Per team, every OWNER_EVERY: the team of each outpost unit found.
local function OwnerState(bot, now)
	local state = Team(bot)
	if now - state.at < OWNER_EVERY then
		return
	end
	state.at = now
	if #state.outposts < #SPOTS and now - state.scanAt >= SCAN_EVERY then
		Scan(bot, state, now)
	end
	for i = #state.outposts, 1, -1 do
		local outpost = state.outposts[i]
		local team = UnitTeam(outpost.unit)
		if team == nil then
			table.remove(state.outposts, i)
		elseif team ~= outpost.team then
			Log(
				"[SHy-OUTPOST] t=%.0f %s owner outpost=%s at=%s team=%d was=%s myTeam=%d",
				now,
				Hero(bot),
				outpost.name,
				outpost.key,
				team,
				outpost.team ~= nil and tostring(outpost.team) or "-",
				bot:GetTeam()
			)
			outpost.team = team
		end
	end
end

-- GetTarget() when it is an outpost: the unit and its name; else nil and the name (or "-").
local function TargetOutpost(bot)
	local ok, target = pcall(bot.GetTarget, bot)
	if not ok or target == nil or type(target) ~= "table" and type(target) ~= "userdata" then
		return nil, "-"
	end
	local okN, name = pcall(function()
		return target:IsNull() and nil or target:GetUnitName()
	end)
	if not okN or name == nil then
		return nil, "-"
	end
	if IsOutpostName(name) then
		return target, name
	end
	return nil, name
end

-- The outpost nearest to x,y: x, y, unit (nil for a guessed spot), src.
local function NearestOutpost(bot, x, y)
	local best, bestDist = nil, math.huge
	for _, outpost in ipairs(Team(bot).outposts) do
		local d = Rules.Dist(x, y, outpost.x, outpost.y)
		if d < bestDist then
			best, bestDist = outpost, d
		end
	end
	if best ~= nil then
		return best.x, best.y, best.unit, "scan"
	end
	for _, spot in ipairs(SPOTS) do
		local d = Rules.Dist(x, y, spot.x, spot.y)
		if d < bestDist then
			best, bestDist = spot, d
		end
	end
	return best.x, best.y, nil, "spot"
end

-- Distance to the visit's outpost: progress only against the outpost GetTarget() named; near: the target or an
-- outpost unit found in the unit list (not a guessed spot).
local function VisitDist(bot, visit)
	if visit.lx == nil or visit.src == "spot" then
		return nil, nil
	end
	local dist = GetUnitToLocationDistance(bot, Vector(visit.lx, visit.ly, 0))
	return visit.src == "target" and dist or nil, dist
end

local function TeamText(unit)
	if unit == nil then
		return "-"
	end
	local team = UnitTeam(unit)
	return team ~= nil and tostring(team) or "?"
end

local function EndVisit(bot, visit, now, why)
	bot._outpostNativeVisit = nil
	local here = bot:GetLocation()
	local capture = ReadCapture(bot, visit)
	Log(
		"[SHy-OUTPOST] t=%.0f %s native-exit why=%s secs=%.1f moved=%d minDist=%s channel=%s channelSecs=%.1f flips=%d src=%s captureNear=%s owner=%s->%s capture=%s captureMax=%s",
		now,
		Hero(bot),
		why,
		(visit.lastIn or now) - visit.startAt,
		math.floor(Rules.Dist(here.x, here.y, visit.x0, visit.y0)),
		visit.minDist < math.huge and tostring(math.floor(visit.minDist)) or "-",
		visit.channelSeen and "yes" or "no",
		(visit.channelSecs or 0) + (visit.chanAt ~= nil and now - visit.chanAt or 0),
		visit.flips,
		visit.src,
		visit.captureNear or "-",
		visit.ownerAtStart or "-",
		TeamText(visit.unit),
		capture,
		visit.captureMax or "-"
	)
end

local function StartRescue(bot, visit, why, now)
	local here = bot:GetLocation()
	local sx, sy = visit.lx or here.x, visit.ly or here.y
	bot._outpostNativeSkips = bot._outpostNativeSkips or {}
	local rescue = WatcherNative.BeginRescue(bot, why, sx, sy, now, "OUTPOST", bot._outpostNativeSkips, LIMITS)
	if rescue == nil then
		return
	end
	Log(
		"[SHy-OUTPOST] t=%.0f %s rescue why=%s secs=%.1f near=%s dist=%s channel=%s desire=%.2f outpost=%s src=%s goal=%s "
			.. "goalKind=%s goalWhy=%s enemiesSeen=%d",
		now,
		Hero(bot),
		why,
		now - visit.startAt,
		visit.nearAt ~= nil and string.format("%.1f", now - visit.nearAt) or "-",
		visit.lx ~= nil and tostring(math.floor(Rules.Dist(here.x, here.y, visit.lx, visit.ly))) or "-",
		visit.channelSeen and "yes" or "no",
		rescue.desire,
		Xy(sx, sy),
		visit.src,
		Xy(rescue.goal.x, rescue.goal.y),
		rescue.goalKind,
		rescue.goalWhy,
		rescue.enemiesSeen
	)
	EndVisit(bot, visit, now, "rescue")
end

-- The wait (watcher_rules.lua R.OUTPOST WAIT_*): once per second while the window is open. capture: this think's read.
local function WaitLine(bot, visit, now, secs, nearDist, channeling, held, capture)
	if now - (visit.waitLogAt or -999) < 1 then
		return
	end
	visit.waitLogAt = now
	Log(
		"[SHy-OUTPOST] t=%.0f %s native-wait secs=%.1f dist=%d capture=%s lamp=%s active=%s channel=%s owner=%s held=%s",
		now,
		Hero(bot),
		secs,
		math.floor(nearDist),
		capture or ReadCapture(bot, visit),
		Probe.AbilityState(bot, "ability_lamp_use"),
		Probe.ActiveName(bot),
		channeling and "yes" or "no",
		TeamText(visit.unit),
		held or "-"
	)
end

local function WaitEndLine(bot, visit, now, why, nearDist, held)
	Log(
		"[SHy-OUTPOST] t=%.0f %s native-wait-end why=%s secs=%.1f dist=%s captureMax=%s held=%s",
		now,
		Hero(bot),
		why,
		visit.waitAt ~= nil and now - visit.waitAt or (visit.waitSecs or 0),
		nearDist ~= nil and tostring(math.floor(nearDist)) or "-",
		visit.captureMax or "-",
		held or "-"
	)
end

-- A safety exit of the wait: "enemy", "low-hp" or nil.
local function WaitSafety(bot)
	local okE, enemies = pcall(bot.GetNearbyHeroes, bot, LIMITS.WAIT_ENEMY, true, BOT_MODE_NONE)
	local okH, hpRatio = pcall(function()
		return bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	end)
	return Rules.WaitSafety(okE and type(enemies) == "table" and #enemies or 0, okH and hpRatio or nil, LIMITS)
end

local function StartVisit(bot, now)
	local here = bot:GetLocation()
	local visit = Rules.NewVisit(now, here.x, here.y)
	visit.x0, visit.y0 = here.x, here.y
	local target, targetName = TargetOutpost(bot)
	if target ~= nil then
		local loc = target:GetLocation()
		visit.lx, visit.ly, visit.unit, visit.src = loc.x, loc.y, target, "target"
	else
		visit.lx, visit.ly, visit.unit, visit.src = NearestOutpost(bot, here.x, here.y)
	end
	visit.ownerAtStart = TeamText(visit.unit)
	local okD, modeDesire = pcall(bot.GetActiveModeDesire, bot)
	Log(
		"[SHy-OUTPOST] t=%.0f %s native-enter desire=%.2f target=%s src=%s outpost=%s owner=%s myTeam=%d dist=%d capture=%s at=%s",
		now,
		Hero(bot),
		okD and modeDesire or -1,
		targetName,
		visit.src,
		visit.lx ~= nil and Xy(visit.lx, visit.ly) or "-",
		visit.ownerAtStart,
		bot:GetTeam(),
		visit.lx ~= nil and math.floor(Rules.Dist(here.x, here.y, visit.lx, visit.ly)) or -1,
		CaptureState(bot),
		Xy(here.x, here.y)
	)
	return visit
end

-- Channel / cast edges in mode 26 or near a known outpost. Returns channeling, and the active ability's name while
-- channelling.
local function WatchChannel(bot, now, inOutpost, visit)
	local channeling = bot:IsChanneling()
	local casting = not channeling and (bot:IsCastingAbility() or bot:IsUsingAbility())
	local kind = channeling and "channel" or casting and "cast" or nil
	local busy = bot._outpostNativeBusy
	if kind == nil then
		if busy ~= nil then
			bot._outpostNativeBusy = nil
			if busy.kind == "channel" and busy.logged then
				Log(
					"[SHy-OUTPOST] t=%.0f %s native-channel-end ability=%s secs=%.1f owner=%s mode=%s",
					now,
					Hero(bot),
					busy.name,
					now - busy.at,
					TeamText(visit ~= nil and visit.unit or nil),
					RoamStats.ModeName(bot:GetActiveMode())
				)
			end
		end
		return false, nil
	end
	local okA, name = pcall(function()
		local active = bot:GetCurrentActiveAbility()
		return active ~= nil and not active:IsNull() and active:GetName() or "nil"
	end)
	name = okA and tostring(name) or "?"
	if busy ~= nil and busy.kind == kind and busy.name == name then
		return channeling, channeling and name or nil
	end
	busy = { kind = kind, name = name, at = now, logged = false }
	bot._outpostNativeBusy = busy
	local here = bot:GetLocation()
	local ox, oy = NearestOutpost(bot, here.x, here.y)
	local dist = Rules.Dist(here.x, here.y, ox, oy)
	if visit ~= nil and visit.lx ~= nil then
		dist = math.min(dist, Rules.Dist(here.x, here.y, visit.lx, visit.ly))
	end
	if not inOutpost and dist > LIMITS.NEAR and name ~= "ability_capture" then
		return channeling, channeling and name or nil
	end
	busy.logged = true
	Log(
		"[SHy-OUTPOST] t=%.0f %s native-%s ability=%s action=%s mode=%s dist=%d capture=%s",
		now,
		Hero(bot),
		kind,
		name,
		tostring(bot:GetCurrentActionType()),
		RoamStats.ModeName(bot:GetActiveMode()),
		math.floor(dist),
		CaptureState(bot)
	)
	return channeling, channeling and name or nil
end

-- Every item think. True while the bot channels in an outpost visit (or channels ability_capture in any mode): no
-- item order this frame (it would end the 6s capture).
function M.Observe(bot)
	if not trialOn or bot == nil or not bot:IsHero() or bot:IsIllusion() then
		return false
	end
	local now = DotaTime()
	local visit = bot._outpostNativeVisit
	if not bot:IsAlive() then
		if visit ~= nil then
			EndVisit(bot, visit, now, "dead")
		end
		return false
	end
	if not bot._outpostNativeStateLogged and now > 0 then
		bot._outpostNativeStateLogged = true
		Log("[SHy-OUTPOST] t=%.0f %s state capture=%s", now, Hero(bot), CaptureState(bot))
	end
	OwnerState(bot, now)
	local inOutpost = bot:GetActiveMode() == OUTPOST_MODE
	local channeling, channelName = WatchChannel(bot, now, inOutpost, visit)
	local hold = channeling and (inOutpost or channelName == "ability_capture")
	if bot._watcherNativeRescue ~= nil then
		-- A rescue walk runs (team roam); a visit starts again only after it let go.
		return hold
	end
	if not inOutpost then
		if visit ~= nil then
			if visit.inLast then
				visit.inLast = false
				visit.flips = visit.flips + 1
			end
			if now - visit.lastIn > Rules.GRACE and not hold then
				EndVisit(bot, visit, now, RoamStats.ModeName(bot:GetActiveMode()))
			end
		end
		return hold
	end
	if visit == nil then
		visit = StartVisit(bot, now)
		bot._outpostNativeVisit = visit
	end
	visit.lastIn, visit.inLast = now, true
	local target = TargetOutpost(bot)
	if target ~= nil and visit.src ~= "target" then
		-- GetTarget() named the outpost: measure against it from here on.
		local loc = target:GetLocation()
		visit.lx, visit.ly, visit.unit, visit.src = loc.x, loc.y, target, "target"
		Rules.Retarget(visit, now)
	end
	local here = bot:GetLocation()
	local sx, sy = visit.lx or here.x, visit.ly or here.y
	local dist, nearDist = VisitDist(bot, visit)
	if nearDist ~= nil and nearDist <= CAPTURE_READ_FROM and nearDist < (visit.captureReadAt or math.huge) - 100 then
		-- The lamp ability showed up only ~200 from the watcher (game 118): read the capture one on the way in.
		visit.captureReadAt = nearDist
		visit.captureNear = string.format("%s@%d", CaptureState(bot), math.floor(nearDist))
		ReadCapture(bot, visit)
	end
	-- A skipped outpost (a rescue took the bot away from it less than SKIP_SECS ago) is rescued again; game 120 cut
	-- every return at secs=0.0 this way. Within WAIT_RADIUS it waits for the window below like every other rescue.
	local why = nil
	if not visit.channelSeen and not channeling and Rules.Skipped(bot._outpostNativeSkips or {}, sx, sy, now) then
		why = "skip"
	end
	local stepWhy = Rules.Step(visit, {
		now = now,
		dist = dist,
		nearDist = nearDist,
		x = here.x,
		y = here.y,
		channeling = channeling,
		turbo = Fu.IsModeTurbo(),
		limits = LIMITS,
	})
	why = why or stepWhy
	-- The wait (R.OUTPOST WAIT_*; maintainer 2026-12-13 "go"): standing within WAIT_RADIUS, no rescue for WAIT_SECS
	-- unless a safety exit says so.
	-- The capture ability may show only while Valve's mode has the bot at the outpost (as the lamp at a watcher): read
	-- it on every think there or while channelling, in the wait and after it, for native-exit's captureMax.
	local capture = nil
	if channeling or nearDist ~= nil and nearDist <= LIMITS.WAIT_RADIUS then
		capture = ReadCapture(bot, visit)
	end
	local waitSecs, waitEnd = Rules.WaitWindow(visit, now, nearDist, LIMITS)
	local held = why or visit.waitHeld
	if waitSecs ~= nil and why ~= nil then
		local safety = WaitSafety(bot)
		if safety == "low-hp" then
			-- The rescue goes now, named after the exit; the wait is over for this visit.
			visit.waitDone, waitEnd, waitSecs, why = safety, safety, nil, safety
		elseif safety == "enemy" then
			-- Not held while an enemy hero is near (logged once per approach). watcher_native.lua BeginRescue starts
			-- no rescue next to an enemy hero either (retreat / fights own it); once it is gone, the wait holds again
			-- on its own clock.
			if not visit.waitEnemy then
				visit.waitEnemy = true
				WaitEndLine(bot, visit, now, safety, nearDist, held)
			end
			waitSecs = nil
		else
			visit.waitEnemy = nil
		end
	end
	if waitEnd ~= nil then
		WaitEndLine(bot, visit, now, waitEnd, nearDist, held)
		visit.waitHeld = nil
	end
	if waitSecs ~= nil then
		visit.waitSecs, visit.waitHeld = waitSecs, held
		WaitLine(bot, visit, now, waitSecs, nearDist, channeling, why, capture)
		return hold
	end
	if why ~= nil then
		StartRescue(bot, visit, why, now)
		return false
	end
	return hold
end

return M
