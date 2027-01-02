-- Valve's own watcher mode, on trial (#111; maintainer, 2026-12-05: "lets try on the next game"). We have no
-- mode_watcher_generic.lua any more, so BOT_MODE_WATCHER (28) is the engine's: does it light a watcher by itself on
-- 7.42, where no bot hero has ability_lamp_use? This file only watches it and rescues a stalled visit.
--
-- Observe (every item think, ability_item_usage_generic.lua, whatever the mode):
--   [SHy-WATCHER] native-enter    a visit starts (mode 28 became active): desire, GetTarget(), the watcher it is
--                                 about (src=target|spot|guess|none), distance, lamp ability, lanterns in the unit list;
--   [SHy-WATCHER] native-channel  a channel starts in mode 28 or within NEAR of a known spot: the active ability's
--                                 name (expected ability_lamp_use), action type, lamp ability; native-cast: the same
--                                 for a cast / use start (a spell of the hero's own is not the watcher's answer);
--   [SHy-WATCHER] native-exit     the visit ended (out of mode 28 for GRACE, a rescue, death): secs, moved, minDist,
--                                 channel=yes|no, flips, lamp ability read at the closest approach (lampNear) and
--                                 at the exit (lampExit);
--   [SHy-WATCHER] rescue          a stalled visit is taken over (why=no-progress|channel-done|too-long|skip);
--   [SHy-WATCHER] rescue-end      the rescue let go (why=away|arrived|time|danger|dead);
--   [SHy-WATCHER] lantern-state   per team: a spot's vision flipped with no allied hero near it (a lit watcher shows
--                                 the area to its team), or a lantern handle's team / hp / invulnerable / modifiers;
--   [SHy-WATCHER] lantern-signals once per team: which signals the lantern-state lines read;
--   [SHy-WATCHER] state lamp=     per bot, the first read after the horn (the patch check: nil since 7.42) and every
--                                 change between nil and a handle after it (read every Rules.LAMP_EVERY): was=, the
--                                 mode, the nearest watcher spot (games 306-314: a bot has the lamp from its first
--                                 visit on);
--   [SHy-WATCHER] other-trip      mode 28 read as a Tormentor (or unknown) trip after 20:00: no rescue, no visit logs.
-- The rescue: mode_team_roam_generic.lua returns RescueDesire (above the watcher mode's latched desire) and its Think
-- walks the bot to its lane front (with 2+ enemy heroes seen near the front in the last 8s: our nearest standing tower
-- of that lane with none there, else the ancient; game 122), for RESCUE_SECS and until it is RESCUE_AWAY from the
-- watcher (at most
-- RESCUE_MAX). That watcher is then skipped for SKIP_SECS: a new visit to it is rescued at once (why=skip).
-- The rules are pure in watcher_rules.lua (tests/test_watcher_rules.lua).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/watcher_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local M = {}

local LANTERN = "npc_dota_lantern"
local VISION_CLEAR = 1600 -- no allied hero this close to a spot when its vision is read (at least) ...
local VISION_MARGIN = 300 -- ... nor within its own GetCurrentVisionRange() plus this
local STATE_EVERY = 3 -- lantern-state reads, per team
local MOVE_EVERY = 0.5 -- rescue walk orders

-- Per team (a module may be shared by both teams' bots): spot vision, lantern handles seen through GetTarget().
local teams = {}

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

local function LampState(bot)
	local ok, lamp = pcall(bot.GetAbilityByName, bot, "ability_lamp_use")
	if not ok or lamp == nil or lamp:IsNull() then
		return "nil"
	end
	local okC, castable = pcall(lamp.IsFullyCastable, lamp)
	return "ok/castable=" .. tostring(okC and castable)
end

-- GetTarget(): "lantern", "tormentor" or nil, the unit, its name.
local function TargetKind(bot)
	local ok, target = pcall(bot.GetTarget, bot)
	if not ok or target == nil or type(target) ~= "table" and type(target) ~= "userdata" then
		return nil, nil, "-"
	end
	local okN, name = pcall(function()
		return target:IsNull() and nil or target:GetUnitName()
	end)
	if not okN or name == nil then
		return nil, nil, "-"
	end
	if name == LANTERN then
		return "lantern", target, name
	end
	if string.find(name, "miniboss", 1, true) then
		return "tormentor", target, name
	end
	return nil, target, name
end

local function LanternsListed()
	local n = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
		if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == LANTERN then
			n = n + 1
		end
	end
	return n
end

local function Team(bot)
	local team = bot:GetTeam()
	local state = teams[team]
	if state == nil then
		state = { at = -999, vision = {}, handles = {}, handleSig = {} }
		teams[team] = state
	end
	return state
end

-- Where the visit's watcher is: x, y, src. GetTarget() first, then a verified spot, then a guessed one (within
-- SPOT_RADIUS); none: progress is plain movement.
local function Locate(bot, targetKind, target)
	if targetKind == "lantern" then
		local loc = target:GetLocation()
		return loc.x, loc.y, "target"
	end
	local here = bot:GetLocation()
	local spot, dist = Rules.NearestSpot(here.x, here.y, true)
	if spot ~= nil and dist <= Rules.SPOT_RADIUS then
		return spot.x, spot.y, "spot"
	end
	spot, dist = Rules.NearestSpot(here.x, here.y, false)
	if spot ~= nil and dist <= Rules.SPOT_RADIUS then
		return spot.x, spot.y, "guess"
	end
	return nil, nil, "none"
end

-- Distance to the visit's watcher: progress only against the watcher GetTarget() named (a verified spot may not be
-- the one the engine is heading for: movement counts there); near: the target or a verified spot.
local function VisitDist(bot, visit)
	if visit.lx == nil or visit.src == "guess" then
		return nil, nil
	end
	local dist = GetUnitToLocationDistance(bot, Vector(visit.lx, visit.ly, 0))
	return visit.src == "target" and dist or nil, dist
end

local function Trip(bot, now, targetKind)
	local here = bot:GetLocation()
	local _, spotDist = Rules.NearestSpot(here.x, here.y, false)
	return Rules.TripKind(now, Fu.IsModeTurbo(), targetKind, Rules.TormentorDist(here.x, here.y), spotDist)
end

local function EndVisit(bot, visit, now, why)
	bot._watcherNativeVisit = nil
	if visit.trip ~= "watcher" then
		return
	end
	local here = bot:GetLocation()
	Log(
		"[SHy-WATCHER] t=%.0f %s native-exit why=%s secs=%.1f moved=%d minDist=%s channel=%s flips=%d src=%s lampNear=%s "
			.. "lampExit=%s",
		now,
		Hero(bot),
		why,
		(visit.lastIn or now) - visit.startAt,
		math.floor(Rules.Dist(here.x, here.y, visit.x0, visit.y0)),
		visit.minDist < math.huge and tostring(math.floor(visit.minDist)) or "-",
		visit.channelSeen and "yes" or "no",
		visit.flips,
		visit.src,
		visit.lampNear or "-",
		LampState(bot)
	)
end

-- Our standing towers of a lane, { x, y } (the guard of danger_map.lua LivingTowers).
local function LaneTowers(team, lane)
	local ids
	if lane == LANE_TOP then
		ids = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 }
	elseif lane == LANE_BOT then
		ids = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 }
	else
		ids = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 }
	end
	local list = {}
	for _, id in ipairs(ids) do
		local tower = id ~= nil and GetTower(team, id) or nil
		if tower ~= nil and tower:IsAlive() then
			local loc = tower:GetLocation()
			list[#list + 1] = { x = loc.x, y = loc.y }
		end
	end
	return list
end

-- Every living enemy hero's last-seen spot, { x, y, ago } (the guard of danger_map.lua Rebuild). The enemy team is
-- read from the bot (this module may serve both teams' bots).
local function SeenEnemies(team)
	local list = {}
	for _, pid in ipairs(GetTeamPlayers(team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT) or {}) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local seen = info ~= nil and info[1] or nil
			if seen ~= nil and seen.location ~= nil and seen.time_since_seen ~= nil then
				list[#list + 1] = { x = seen.location.x, y = seen.location.y, ago = seen.time_since_seen }
			end
		end
	end
	return list
end

-- The rescue's goal (watcher_rules.lua RescueGoal): the lane front, or, with enemies seen near it, our nearest
-- standing tower of that lane, else the ancient. Goal vector (nil: none), kind, enemies seen near the front (-1: the
-- last-seen read failed, so the goal is the lane front unchecked).
local function RescueGoal(bot)
	local team = bot:GetTeam()
	local lane = bot:GetAssignedLane()
	if lane ~= LANE_TOP and lane ~= LANE_MID and lane ~= LANE_BOT then
		lane = LANE_MID
	end
	local frontLoc = GetLaneFrontLocation(team, lane, -300)
	local ancient = GetAncient(team)
	local ancientLoc = ancient ~= nil and ancient:GetLocation() or nil
	local okE, enemies = pcall(SeenEnemies, team)
	local okT, towers = pcall(LaneTowers, team, lane)
	local here = bot:GetLocation()
	local x, y, kind, frontSeen = Rules.RescueGoal({
		bx = here.x,
		by = here.y,
		front = frontLoc ~= nil and { x = frontLoc.x, y = frontLoc.y } or nil,
		towers = okT and towers or {},
		base = ancientLoc ~= nil and { x = ancientLoc.x, y = ancientLoc.y } or nil,
		enemies = okE and enemies or {},
	})
	if not okE then
		frontSeen = -1 -- the last-seen read failed: logged as enemiesSeen=-1
	end
	if x == nil then
		return nil, nil, frontSeen
	end
	return Vector(x, y, 0), kind, frontSeen
end

-- An enemy hero close, or a hit from one: no rescue starts, and a running one lets go (retreat / fights own it).
local function InDanger(bot)
	local enemies = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
	return #enemies > 0 or bot:WasRecentlyDamagedByAnyHero(1.5)
end

-- Starts a rescue walk to RescueGoal (the lane front, or our nearest safe tower of that lane when enemy heroes were
-- seen near the front; team roam runs it, RescueDesire / RescueThink) away from sx,sy, which is
-- then skipped for SKIP_SECS (not for why=skip) in skips (default: the watcher's list). Also used for Valve's
-- outpost mode (outpost_native.lua: tag "OUTPOST" for its rescue-end line, its own skip list, because two watchers
-- stand within SKIP_RADIUS of the outposts; limits = Rules.OUTPOST for its desire, above Valve's outpost mode). Nil
-- when the bot is in danger or has no goal; else the rescue.
function M.BeginRescue(bot, why, sx, sy, now, tag, skips, limits)
	if InDanger(bot) then
		return nil
	end
	local goal, goalKind, enemiesSeen = RescueGoal(bot)
	if goal == nil then
		return nil
	end
	local okD, modeDesire = pcall(bot.GetActiveModeDesire, bot)
	local rescue = {
		startAt = now,
		why = why,
		goal = goal,
		goalKind = goalKind,
		-- goalWhy: why the goal is not the lane front ("-": it is).
		goalWhy = goalKind == "front" and "-" or enemiesSeen >= Rules.SEEN_MIN and "enemies-seen" or "no-front",
		enemiesSeen = enemiesSeen,
		desire = Rules.RescueDesire(okD and modeDesire or 0, limits),
		sx = sx,
		sy = sy,
		moveAt = -999,
		tag = tag or "WATCHER",
	}
	bot._watcherNativeRescue = rescue
	if skips == nil then
		bot._watcherNativeSkips = bot._watcherNativeSkips or {}
		skips = bot._watcherNativeSkips
	end
	if why ~= "skip" then
		Rules.AddSkip(skips, sx, sy, now)
	end
	return rescue
end

local function StartRescue(bot, visit, why, now)
	local here = bot:GetLocation()
	local sx, sy = visit.lx or here.x, visit.ly or here.y
	local rescue = M.BeginRescue(bot, why, sx, sy, now)
	if rescue == nil then
		return
	end
	local goal, desire = rescue.goal, rescue.desire
	Log(
		"[SHy-WATCHER] t=%.0f %s rescue why=%s secs=%.1f near=%s dist=%s channel=%s desire=%.2f watcher=%s src=%s goal=%s "
			.. "goalKind=%s goalWhy=%s enemiesSeen=%d",
		now,
		Hero(bot),
		why,
		now - visit.startAt,
		visit.nearAt ~= nil and string.format("%.1f", now - visit.nearAt) or "-",
		visit.lx ~= nil and tostring(math.floor(Rules.Dist(here.x, here.y, visit.lx, visit.ly))) or "-",
		visit.channelSeen and "yes" or "no",
		desire,
		Xy(sx, sy),
		visit.src,
		Xy(goal.x, goal.y),
		rescue.goalKind,
		rescue.goalWhy,
		rescue.enemiesSeen
	)
	EndVisit(bot, visit, now, "rescue")
end

local function StartVisit(bot, now)
	local here = bot:GetLocation()
	local visit = Rules.NewVisit(now, here.x, here.y)
	visit.x0, visit.y0 = here.x, here.y
	local targetKind, target, targetName = TargetKind(bot)
	visit.trip = Trip(bot, now, targetKind)
	visit.lx, visit.ly, visit.src = Locate(bot, targetKind, target)
	if targetKind == "lantern" then
		Team(bot).handles[Xy(visit.lx, visit.ly)] = target
	end
	local okD, modeDesire = pcall(bot.GetActiveModeDesire, bot)
	if visit.trip ~= "watcher" then
		Log(
			"[SHy-WATCHER] t=%.0f %s other-trip kind=%s desire=%.2f target=%s at=%s tormentorDist=%d",
			now,
			Hero(bot),
			visit.trip,
			okD and modeDesire or -1,
			targetName,
			Xy(here.x, here.y),
			math.floor(Rules.TormentorDist(here.x, here.y))
		)
		return visit
	end
	local okL, listed = pcall(LanternsListed)
	local lanternDist = visit.lx ~= nil and GetUnitToLocationDistance(bot, Vector(visit.lx, visit.ly, 0)) or nil
	Log(
		"[SHy-WATCHER] t=%.0f %s native-enter desire=%.2f target=%s src=%s watcher=%s dist=%s lamp=%s listed=%s at=%s",
		now,
		Hero(bot),
		okD and modeDesire or -1,
		targetName,
		visit.src,
		visit.lx ~= nil and Xy(visit.lx, visit.ly) or "-",
		lanternDist ~= nil and tostring(math.floor(lanternDist)) or "-",
		LampState(bot),
		okL and tostring(listed) or "?",
		Xy(here.x, here.y)
	)
	return visit
end

-- A channel / cast that starts in mode 28 or at a known spot (the engine may finish a lamp cast in another mode).
local function WatchChannel(bot, now, inWatcher, visit)
	local channeling = bot:IsChanneling()
	local casting = not channeling and (bot:IsCastingAbility() or bot:IsUsingAbility())
	-- Edges: a channel start (or, while channelling, a new ability name) logs native-channel; a cast / use start
	-- logs native-cast, so a spell of the hero's own never reads as the watcher's answer.
	local kind = channeling and "channel" or casting and "cast" or nil
	if kind == nil then
		bot._watcherNativeBusy = nil
		return channeling
	end
	local okA, name = pcall(function()
		local active = bot:GetCurrentActiveAbility()
		return active ~= nil and not active:IsNull() and active:GetName() or "nil"
	end)
	name = okA and tostring(name) or "?"
	local key = kind .. ":" .. name
	if bot._watcherNativeBusy == key then
		return channeling
	end
	bot._watcherNativeBusy = key
	local here = bot:GetLocation()
	local spot, spotDist = Rules.NearestSpot(here.x, here.y, false)
	local visitDist = visit ~= nil and visit.lx ~= nil and Rules.Dist(here.x, here.y, visit.lx, visit.ly) or math.huge
	if not inWatcher and spotDist > Rules.NEAR and visitDist > Rules.NEAR then
		return channeling
	end
	Log(
		"[SHy-WATCHER] t=%.0f %s native-%s ability=%s action=%s mode=%s dist=%d spot=%s lamp=%s",
		now,
		Hero(bot),
		kind,
		name,
		tostring(bot:GetCurrentActionType()),
		RoamStats.ModeName(bot:GetActiveMode()),
		math.floor(math.min(spotDist, visitDist)),
		spot ~= nil and Xy(spot.x, spot.y) or "-",
		LampState(bot)
	)
	return channeling
end

-- Per team, every STATE_EVERY: the vision at each known spot with no allied hero near it, and the handles seen.
local function LanternState(bot, now)
	local state = Team(bot)
	if now - state.at < STATE_EVERY then
		return
	end
	state.at = now
	if not state.signalsLogged and now > 0 then
		state.signalsLogged = true
		local okL, listed = pcall(LanternsListed)
		Log(
			"[SHy-WATCHER] t=%.0f %s lantern-signals team=%d spots=%d verified=2 vision=IsLocationVisible(no-ally-hero<max(%d,sight+300)) "
				.. "handle=GetTarget()-lantern:team,hp,invuln,modifiers listed=%s",
			now,
			Hero(bot),
			bot:GetTeam(),
			#Rules.SPOTS,
			VISION_CLEAR,
			okL and tostring(listed) or "?"
		)
	end
	local allies = GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}
	for _, spot in ipairs(Rules.SPOTS) do
		local clear = true
		for _, ally in pairs(allies) do
			if ally ~= nil and not ally:IsNull() and ally:IsAlive() then
				local loc = ally:GetLocation()
				-- The ally's own sight (day 1800 for most heroes) plus a margin, never less than VISION_CLEAR.
				local okV, sight = pcall(ally.GetCurrentVisionRange, ally)
				local clearance = math.max(VISION_CLEAR, (okV and tonumber(sight) or 0) + VISION_MARGIN)
				if Rules.Dist(loc.x, loc.y, spot.x, spot.y) < clearance then
					clear = false
					break
				end
			end
		end
		if clear then
			local key = Xy(spot.x, spot.y)
			local visible = IsLocationVisible(Vector(spot.x, spot.y, 0)) and true or false
			if state.vision[key] ~= visible then
				Log(
					"[SHy-WATCHER] t=%.0f %s lantern-state signal=vision team=%d spot=%s verified=%s visible=%s was=%s",
					now,
					Hero(bot),
					bot:GetTeam(),
					key,
					spot.verified and "1" or "0",
					tostring(visible),
					state.vision[key] == nil and "-" or tostring(state.vision[key])
				)
				state.vision[key] = visible
			end
		end
	end
	for key, unit in pairs(state.handles) do
		local okS, sig = pcall(function()
			if unit:IsNull() then
				return "gone"
			end
			if not unit:CanBeSeen() then
				return nil
			end
			local mods = {}
			for i = 0, math.min(unit:NumModifiers(), 8) - 1 do
				mods[#mods + 1] = tostring(unit:GetModifierName(i))
			end
			return string.format(
				"team=%d hp=%d/%d invuln=%s alive=%s mods=%s",
				unit:GetTeam(),
				unit:GetHealth(),
				unit:GetMaxHealth(),
				tostring(unit:IsInvulnerable()),
				tostring(unit:IsAlive()),
				#mods > 0 and table.concat(mods, ",") or "-"
			)
		end)
		if not okS then
			sig = "error"
		end
		if sig ~= nil and sig ~= state.handleSig[key] then
			Log(
				"[SHy-WATCHER] t=%.0f %s lantern-state signal=handle team=%d watcher=%s %s was=%s",
				now,
				Hero(bot),
				bot:GetTeam(),
				key,
				sig,
				state.handleSig[key] or "-"
			)
			state.handleSig[key] = sig
		end
		if sig == "gone" or sig == "error" then
			state.handles[key] = nil
		end
	end
end

-- Every item think. True while the bot channels in a watcher visit: no item order this frame (it would end the
-- channel).
function M.Observe(bot)
	if bot == nil or not bot:IsHero() or bot:IsIllusion() then
		return false
	end
	local now = DotaTime()
	local visit = bot._watcherNativeVisit
	if not bot:IsAlive() then
		if visit ~= nil then
			EndVisit(bot, visit, now, "dead")
		end
		return false
	end
	local lampTrack = bot._watcherNativeLamp
	if lampTrack == nil then
		lampTrack = {}
		bot._watcherNativeLamp = lampTrack
	end
	if Rules.LampDue(lampTrack, now) then
		-- Every LAMP_EVERY: the first read, then each change between nil and a handle (castable flips are not logged).
		local lamp = LampState(bot)
		local changed, was = Rules.LampChanged(lampTrack, now, lamp == "nil" and "nil" or "ok")
		if changed then
			local here = bot:GetLocation()
			local _, spotDist = Rules.NearestSpot(here.x, here.y, false)
			Log(
				"[SHy-WATCHER] t=%.0f %s state lamp=%s was=%s mode=%s spotDist=%d",
				now,
				Hero(bot),
				lamp,
				was,
				RoamStats.ModeName(bot:GetActiveMode()),
				math.floor(spotDist)
			)
		end
	end
	LanternState(bot, now)
	local inWatcher = bot:GetActiveMode() == BOT_MODE_WATCHER
	local channeling = WatchChannel(bot, now, inWatcher, visit)
	if bot._watcherNativeRescue ~= nil then
		-- The rescue's own mode runs; a visit starts again only after it let go.
		return false
	end
	if not inWatcher then
		if visit ~= nil then
			if visit.inLast then
				visit.inLast = false
				visit.flips = visit.flips + 1
			end
			if now - visit.lastIn > Rules.GRACE then
				EndVisit(bot, visit, now, RoamStats.ModeName(bot:GetActiveMode()))
			end
		end
		return false
	end
	if visit == nil then
		visit = StartVisit(bot, now)
		bot._watcherNativeVisit = visit
	end
	visit.lastIn, visit.inLast = now, true
	local targetKind, target = TargetKind(bot)
	if visit.trip ~= "watcher" then
		-- Re-read: a trip far from everything may reach a watcher spot.
		if Trip(bot, now, targetKind) ~= "watcher" then
			return false
		end
		EndVisit(bot, visit, now, "retrip")
		visit = StartVisit(bot, now)
		bot._watcherNativeVisit = visit
		visit.lastIn, visit.inLast = now, true
	end
	if targetKind == "lantern" and visit.src ~= "target" then
		-- GetTarget() named the watcher: measure against it from here on.
		local loc = target:GetLocation()
		visit.lx, visit.ly, visit.src = loc.x, loc.y, "target"
		Team(bot).handles[Xy(loc.x, loc.y)] = target
		Rules.Retarget(visit, now)
	end
	local here = bot:GetLocation()
	bot._watcherNativeSkips = bot._watcherNativeSkips or {}
	local sx, sy = visit.lx or here.x, visit.ly or here.y
	if not visit.channelSeen and not channeling and Rules.Skipped(bot._watcherNativeSkips, sx, sy, now) then
		StartRescue(bot, visit, "skip", now)
		return false
	end
	local dist, nearDist = VisitDist(bot, visit)
	if nearDist ~= nil and nearDist <= 700 and nearDist < (visit.lampReadAt or math.huge) - 100 then
		-- The game 074 human got ability_lamp_use ~500 from the watcher: read it on the way in, every 100 closer.
		visit.lampReadAt = nearDist
		visit.lampNear = string.format("%s@%d", LampState(bot), math.floor(nearDist))
	end
	local why = Rules.Step(visit, {
		now = now,
		dist = dist,
		nearDist = nearDist,
		x = here.x,
		y = here.y,
		channeling = channeling,
		turbo = Fu.IsModeTurbo(),
	})
	if why ~= nil then
		StartRescue(bot, visit, why, now)
		return false
	end
	return channeling
end

-- mode_team_roam_generic.lua GetDesire: the latched rescue desire while a rescue runs, else 0. Second value: true on
-- the think a rescue let go (team roam must not bridge that drop).
function M.RescueDesire(bot)
	local rescue = bot._watcherNativeRescue
	if rescue == nil then
		return 0, false
	end
	local now = DotaTime()
	local alive = bot:IsAlive()
	local danger = false
	local awayDist, goalDist = 0, nil
	if alive then
		danger = InDanger(bot)
		local here = bot:GetLocation()
		awayDist = Rules.Dist(here.x, here.y, rescue.sx, rescue.sy)
		goalDist = GetUnitToLocationDistance(bot, rescue.goal)
	end
	local why = Rules.RescueEndWhy(now - rescue.startAt, awayDist, goalDist, danger, alive)
	if why == nil then
		return rescue.desire, false
	end
	bot._watcherNativeRescue = nil
	Log(
		"[SHy-%s] t=%.0f %s rescue-end why=%s secs=%.1f away=%d from=%s",
		rescue.tag or "WATCHER",
		now,
		Hero(bot),
		why,
		now - rescue.startAt,
		math.floor(awayDist),
		rescue.why
	)
	return 0, true
end

-- mode_team_roam_generic.lua Think: walk to the rescue's goal while a rescue runs. True when it gave the order.
function M.RescueThink(bot)
	local rescue = bot._watcherNativeRescue
	if rescue == nil then
		return false
	end
	local now = DotaTime()
	if now - rescue.moveAt >= MOVE_EVERY then
		rescue.moveAt = now
		bot:Action_MoveToLocation(rescue.goal)
	end
	return true
end

return M
