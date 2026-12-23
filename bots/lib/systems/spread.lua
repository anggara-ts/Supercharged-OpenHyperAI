-- Standing apart while the team waits at one spot (#517). The rules are spread_rules.lua
-- (tests/test_spread_rules.lua); this file feeds them from the game.
--
-- Cost (maintainer, live game 5037a70: "hopefully won't add too much complexity to drop fps"):
--   * The work runs once a second per team (Spread.Tick, from MatchTrace.Tick): one Lua state per team
--     (docs/BOT_API_RUNTIME.md), so the module table is the team's. It reads the five team members (GetTeamMember),
--     one IsLocationPassable per slot (up to seven for a slot that is not walkable: SpreadRules.PlaceSlots tries
--     five other spots and the old fallback) and two lane points per new wait group; the enemy draft once; per
--     second IsHeroAlive / GetHeroLastSeenInfo only for the listed area-spell heroes in it, and their spell's state from
--     enemy_spell_tracker.lua (a table read). No unit list scan.
--   * When a hold could start: the supports' ability slots (SupportReach), at most every REACH_TTL per bot.
--   * A waiting bot's think only writes its wait (Spread.WaitGoal, Spread.NoteDefendStep) and reads its slot.
--   * The death tag, the cast release and the spell's state come from the cast callback the team already has installed
--     (enemy_spell_tracker.lua AddCastListener; bramble_probe.lua installs it for every bot): a name lookup per cast.
--     A listed hero's listed spell is recorded in the tracker (EnemySpells.Record, the game-data cooldown) by this
--     listener: the tracker records on its own only in a team with an Alchemist, Dark Willow or Rubick.
--
-- Where it applies (hooks):
--   push.lua PushThink: main's Glyph wait (`glyph`), WaitGoal. (#87's Glyph lane wait, GlyphWaitThink, runs before it in
--   a build with #87 and is not hooked here.)
--   defend.lua: DefendStep reports the step (NoteDefendStep), StableOffset gives the slot (DefendOffset) for the lane
--   hold, the step back, the group-up and the rim spot, and #303's lane-hold / lane-fog holds, which add StableOffset
--   too (SpreadRules.IsDefendWait).
--   mode_roshan_generic.lua Think: a bot about to hit Roshan (the join and the go-in) reports a wait at the pit
--   (RoshanHold, kind "roshan"); only the hold-back follower gets a spot, ROSHAN_BACK from the pit toward our fountain
--   (the gather's rally point).
-- Nothing changes while a bot walks into a fight, hits something, or is in another mode.
--
-- The formation (maintainer 2026-12-23 on #517: "track it first and let's run a few games with same lineup to compare
-- between formations"): Customize.Spread_Formation = "line" | "rows" | "off" in bots/customize/general.lua, read once at
-- load (SpreadRules.Formation; unset or unknown: "line", the shipped behaviour). line: side by side across the lane
-- (SpreadRules.Assign); rows: cores and melee heroes in front at the spot, ranged supports ROWS_BACK behind
-- (SpreadRules.AssignRows; each bot's position and melee read at most every ROLE_TTL, only in rows); off: no slots, the
-- hold-back stays.
--
-- Logs:
--   [SHy-SPREAD] t= <hero> formation= source= (customize | default): the formation, once per team at the first pass.
--   [SHy-SPREAD] t= <hero> pack formation= mode= allies430= allies700= closest= spot= slot= wait= gap= off= : a bot in a
--     push, defend or team-roam mode with 3+ allies within 700, at most every 5s per bot. spot= the kind of wait it is
--     slotted in (-: none), slot= k/n or back (the hold-back follower), wait=settled once the slot is 3s old, the bot is
--     within 100 of its slot's spot (its own spot plus the slot; off= that distance, -1: no slot) and another bot of its
--     group is at its own (wait=arrived: none is yet), gap= the distance to the nearest such bot (-1: none).
--   [SHy-SPREAD] t= <hero> error where=tick err= : the team pass failed (at most every 30s).
--   [SHy-SPREAD] t= <hero> slot kind= lane= k= n= lateral= shrink= row= (line | front | back) back= clear= : the bot's slot
--     changed (at most every 3s per bot). k / n are within the row; shrink=no, or where a slot that is not walkable went
--     (SpreadRules.PlaceSlots): step (back along the lane) | half-step | half | end (past its row's end) | other-end,
--     else centre (| spot: a back-row slot whose spot behind is not walkable either stands on the spot); back= the
--     distance behind the spot along the lane, clear= the distance to the nearest other slot of its group or the
--     follower's spot (-1: none).
--   [SHy-SPREAD] t= holdback hero= vs= why=unseen spell= dist= group= kind= ult= (ready | unknown) pos= (the follower's
--     team position) reach= reachBy= (its longest ally spell and that spell, SpreadRules.Reach; -1 / -: none, held at the
--     usual distance) covers= (yes: dist= is within reach; no: the spell reaches less than radius + COVER_CLEAR, so it
--     stands just outside) / holdback-end hero=
--     vs= why= (dead | cast | fight | left: the follower had no hold-back spot for LEFT_AFTER | quiet) held= back= maxBack=
--     (the follower's distance behind the group's centre along the lane, at the end and the most seen) spell= (the held
--     hero's last reported cast during the hold, -: none) ult= (its listed spell's state now) dist= (the distance it was
--     sent back) minToSpot= (the closest it came to its hold-back spot, -1: never measured) group= (the size of the
--     follower's wait group at the end; 0: it has no wait. why=left with group=0: it left its wait; 1-2: the others left)
--   [SHy-SPREAD] t= holdback-skip hero= why= (io | tether | core | melee: SpreadRules.FollowerSkip) next= (the
--     follower picked instead, -: nobody) vs= kind= : the hero the pick passed over, when a hold starts, or every
--     SKIP_LOG_EVERY while it left nobody (why=core: no support in the group).
--   [SHy-SPREAD] t= <caster> area-cast spell= caught= radius= cd= hold= (on | ended: within 10s of a hold's end | off)
--     follower= out= (the follower stood outside the radius: yes | no | -) endWhy= endAgo= : a listed enemy area
--     spell, with our heroes within its radius; cd= the cooldown it was recorded with (-1: not recorded). The
--     formation comparison: formation=, slotted= (the caught heroes that had a formation slot within SLOTTED_WITHIN; the
--     hold-back follower's spot does not count, so formation=off reads 0), caughtSpread= (the mean distance between
--     the caught heroes, 0 with fewer than two), near= (our heroes within the radius + NEAR_MARGIN of the cast point).
--   [SHy-DEATH] ... aoe=<spell> caught= ago= : the death came within 4s of a listed cast that reached the bot.
local Spread = {}

local SpreadRules = require(GetScriptDirectory() .. "/lib/systems/spread_rules")
Spread.Rules = SpreadRules

-- How often the team pass runs (seconds).
Spread.TICK = 1
-- The pack line, per bot (seconds); the slot line, per bot.
Spread.PACK_LOG_EVERY = 5
Spread.SLOT_LOG_EVERY = 3
-- A slot this old (seconds), with the bot within ARRIVE (units) of the goal it was sent to, is settled on the pack line.
Spread.SETTLED_AFTER = 3
Spread.ARRIVE = 100
-- Listed casts kept for the death tag (seconds: a death prints at the respawn, up to about 100s later), at most CAST_KEEP.
Spread.CAST_TTL = 150
Spread.CAST_KEEP = 20
-- The hold-back's fight read: an ally this close to the group's centre hit by a hero within FIGHT_WINDOW seconds.
Spread.FIGHT_RADIUS = 1200
Spread.FIGHT_WINDOW = 1.5
-- The Roshan follower's distance from the pit toward our fountain: mode_roshan_generic.lua's rallyOffset (900), where
-- the gather already stands. It clears Rain of Chaos (600) + HOLD_MARGIN.
Spread.ROSHAN_BACK = 900
-- The holdback-skip line when the skip leaves no follower, at most this often (seconds).
Spread.SKIP_LOG_EVERY = 10
-- An area cast this soon after a hold ended (seconds) prints hold=ended with the follower and the end's why.
Spread.END_RECENT = 10
-- Refresher (items.txt): it ends every cooldown, so the held hero's listed spell reads ready again.
Spread.REFRESH = { item_refresher = true, item_refresher_shard = true }
-- Rows: a bot's position and melee are read again after this long (seconds).
Spread.ROLE_TTL = 30
-- The area-cast line: a caught hero counts as slotted when it had a formation slot this recently (seconds), and near=
-- counts our heroes within the spell's radius + NEAR_MARGIN.
Spread.SLOTTED_WITHIN = 2
Spread.NEAR_MARGIN = 300

-- The formation (SpreadRules.Formation), from Customize.Spread_Formation, read once at load.
local function ReadFormation()
	local ok, settings = pcall(require, GetScriptDirectory() .. "/lib/systems/custom_loader")
	local value = nil
	if ok and type(settings) == "table" and settings.Enable ~= false then
		value = settings.Spread_Formation
	end
	return SpreadRules.Formation(value)
end
Spread.Formation, Spread.FormationSource = ReadFormation()

local states = {}

local function State(team)
	local state = states[team]
	if state == nil then
		state = {
			nextTick = -999,
			waits = {},
			slots = {},
			axes = {},
			axisCount = 0,
			packLogAt = {},
			slotLogAt = {},
			casts = {},
			lastCast = {},
			refreshAt = {},
			hold = nil,
			lastEnd = nil,
			rearmAt = -1,
			skipLogAt = -999,
			reach = {},
			draft = nil,
			roles = {},
			slotAt = {},
			formationLogged = false,
		}
		states[team] = state
	end
	return state
end
Spread.State = State

-- Clears every team's state (tests).
function Spread.Reset()
	states = {}
end

local function ShortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and type(name) == "string" and (string.gsub(name, "npc_dota_hero_", "")) or "?"
end

local modeNames = nil
local function ModeName(mode)
	if modeNames == nil then
		modeNames = {
			[BOT_MODE_PUSH_TOWER_TOP] = "push_top",
			[BOT_MODE_PUSH_TOWER_MID] = "push_mid",
			[BOT_MODE_PUSH_TOWER_BOT] = "push_bot",
			[BOT_MODE_DEFEND_TOWER_TOP] = "defend_top",
			[BOT_MODE_DEFEND_TOWER_MID] = "defend_mid",
			[BOT_MODE_DEFEND_TOWER_BOT] = "defend_bot",
			[BOT_MODE_TEAM_ROAM] = "team_roam",
		}
	end
	return modeNames[mode]
end

-- A wait at `spot` this think (push: "glyph"): returns the spot plus the bot's slot offset once the team
-- pass gave it one for this kind of wait, else the spot plus RandomVector(noise) as before (noise 0 or nil: the spot).
function Spread.WaitGoal(bot, spot, lane, kind, noise)
	local id = bot:GetPlayerID()
	local state = State(GetTeam())
	local wait = state.waits[id] or {}
	wait.id, wait.at, wait.kind, wait.lane, wait.sx, wait.sy = id, DotaTime(), kind, lane, spot.x, spot.y
	state.waits[id] = wait
	local slot = state.slots[id]
	local goal = spot
	if slot ~= nil and slot.kind == kind then
		goal = Vector(spot.x + slot.dx, spot.y + slot.dy, spot.z)
	elseif noise ~= nil and noise > 0 then
		local v = RandomVector(noise)
		goal = Vector(spot.x + v.x, spot.y + v.y, spot.z)
	end
	wait.gx, wait.gy = goal.x, goal.y
	return goal
end

-- defend.lua DefendStep: this think's step. A wait step (SpreadRules.IsDefendWait) keeps the bot's defend wait at
-- spotLoc (the building, group point or rim the step is about); any other step ends it at once. target: the step's
-- move / attack-move point (where the bot is sent: the pack line's wait=settled reads it).
function Spread.NoteDefendStep(bot, lane, step, why, order, spotLoc, target)
	local id = bot:GetPlayerID()
	local state = State(GetTeam())
	if spotLoc == nil or not SpreadRules.IsDefendWait(step, why, order) then
		local old = state.waits[id]
		if old ~= nil and old.kind == "defend" then
			state.waits[id] = nil
		end
		return
	end
	local wait = state.waits[id] or {}
	wait.id, wait.at, wait.kind, wait.lane, wait.sx, wait.sy = id, DotaTime(), "defend", lane, spotLoc.x, spotLoc.y
	if type(target) == "table" or type(target) == "userdata" then
		wait.gx, wait.gy = target.x, target.y
	else
		wait.gx, wait.gy = nil, nil
	end
	state.waits[id] = wait
end

-- defend.lua StableOffset: the bot's slot offset while it is in a defend wait, else nil (the old random offset).
function Spread.DefendOffset(bot, now)
	local id = bot:GetPlayerID()
	local state = State(GetTeam())
	local wait = state.waits[id]
	if wait == nil or wait.kind ~= "defend" or now - wait.at > SpreadRules.WAIT_TTL then
		return nil
	end
	local slot = state.slots[id]
	if slot == nil or slot.kind ~= "defend" then
		return nil
	end
	return Vector(slot.dx, slot.dy, 0)
end

-- The lane axis toward the enemy at (x, y): the lane points 3% either way, the one farther from our fountain ahead.
-- Kept per lane and 400-unit cell (the lane does not move); falls back to our fountain -> spot.
local function LaneAxis(state, lane, x, y, z)
	local key = tostring(lane) .. ":" .. math.floor(x / 400) .. ":" .. math.floor(y / 400)
	local cached = state.axes[key]
	if cached ~= nil then
		return cached[1], cached[2]
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local fountain = Fu.GetTeamFountain()
	local ax, ay = nil, nil
	if type(lane) == "number" then
		local ok, before, after = pcall(function()
			local amount = GetAmountAlongLane(lane, Vector(x, y, z)).amount
			return GetLocationAlongLane(lane, math.max(0, amount - 0.03)),
				GetLocationAlongLane(lane, math.min(1, amount + 0.03))
		end)
		if ok and before ~= nil and after ~= nil then
			local db = (before.x - fountain.x) ^ 2 + (before.y - fountain.y) ^ 2
			local da = (after.x - fountain.x) ^ 2 + (after.y - fountain.y) ^ 2
			if da >= db then
				ax, ay = SpreadRules.Axis(before.x, before.y, after.x, after.y)
			else
				ax, ay = SpreadRules.Axis(after.x, after.y, before.x, before.y)
			end
		end
	end
	if ax == nil then
		ax, ay = SpreadRules.Axis(fountain.x, fountain.y, x, y)
	end
	if ax == nil then
		ax, ay = 1, 0
	end
	if state.axisCount >= 64 then
		state.axes, state.axisCount = {}, 0
	end
	state.axes[key] = { ax, ay }
	state.axisCount = state.axisCount + 1
	return ax, ay
end

local function Passable(x, y, z)
	local ok, passable = pcall(IsLocationPassable, Vector(x, y, z))
	return not ok or passable ~= false
end

-- Hero ability slots read for a support's ally spells (talents, hidden and unlearned slots are passed over).
Spread.ABILITY_SLOTS = 15
-- A support's reach is read again after this long (seconds): levels and items change slowly.
Spread.REACH_TTL = 10

-- A support's longest ally-spell reach (SpreadRules.Reach) and that spell's name, or nil, nil. Our own hero only, read
-- when a hold could start. Target team and behaviour come from the engine (GetTargetTeam / GetBehavior); the cast range
-- and radius from the game files (GameValues, base values: Aether Lens and talents not in them), the engine's
-- GetCastRange when the files list none. Items do not count (SpreadRules.Reach).
local function SupportReach(unit)
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	local spells = {}
	local function add(ability)
		if ability == nil then
			return
		end
		local ok, spell = pcall(function()
			if ability:IsNull() or ability:IsPassive() or ability:IsTalent() or ability:IsHidden() then
				return nil
			end
			local level = ability:GetLevel()
			if level < 1 then
				return nil
			end
			local name = ability:GetName()
			local range = GameValues.CastRange(name, level)
			if range == nil then
				range = ability:GetCastRange()
			end
			return {
				name = name,
				team = ability:GetTargetTeam(),
				behavior = ability:GetBehavior(),
				range = range,
				radius = GameValues.Get(name, "radius", level),
			}
		end)
		if ok and spell ~= nil then
			spells[#spells + 1] = spell
		end
	end
	for slot = 0, Spread.ABILITY_SLOTS do
		local ok, ability = pcall(function()
			return unit:GetAbilityInSlot(slot)
		end)
		add(ok and ability or nil)
	end
	return SpreadRules.Reach(spells)
end

-- enemy_spell_tracker.lua (required once; nil when it does not load).
local tracker = nil
local function Tracker()
	if tracker == nil then
		local ok, module = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
		tracker = ok and module or false
	end
	return tracker or nil
end

-- The listed spell of a draft entry: its state (SpreadRules.UltState) and when it was last reported cast (nil: never).
local function UltOf(state, entry, now)
	local EnemySpells = Tracker()
	local castAt, cooldown = nil, nil
	if EnemySpells ~= nil then
		local ok, _, record = pcall(EnemySpells.State, entry.hero, entry.spell, now)
		if ok and record ~= nil then
			castAt, cooldown = record.at, record.cooldown
		end
	end
	return SpreadRules.UltState(castAt, cooldown, now, state.refreshAt[entry.hero]), castAt
end

-- The enemy draft's listed area-spell heroes (read once), each { pid =, hero =, vs =, spell =, radius =, alive =,
-- ult = }; refreshes alive and ult, and returns the first alive one out of sight whose spell is not known on cooldown
-- (a second listed hero still gets a hold while the first one's spell is down), or nil.
local function ReadThreat(state, now)
	if state.draft == nil then
		local draft = {}
		local ok = pcall(function()
			for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
				local hero = GetSelectedHeroName(pid)
				local threat = hero ~= nil and SpreadRules.THREAT_BY_HERO[hero] or nil
				if threat ~= nil then
					draft[#draft + 1] = {
						pid = pid,
						hero = hero,
						vs = (string.gsub(hero, "npc_dota_hero_", "")),
						spell = threat.spell,
						radius = threat.radius,
						alive = true,
					}
				end
			end
		end)
		if not ok then
			return nil
		end
		state.draft = draft
	end
	local first = nil
	for _, entry in ipairs(state.draft) do
		local okAlive, alive = pcall(IsHeroAlive, entry.pid)
		entry.alive = not okAlive or alive ~= false
		entry.ult = UltOf(state, entry, now)
		if entry.alive and first == nil and entry.ult ~= "cooldown" then
			local okSeen, info = pcall(GetHeroLastSeenInfo, entry.pid)
			local last = okSeen and type(info) == "table" and info[1] or nil
			local unseen = last == nil or (last.time_since_seen or 999) > SpreadRules.UNSEEN_AFTER
			if unseen then
				first = entry
			end
		end
	end
	return first
end

local function DraftEntry(state, vs)
	for _, entry in ipairs(state.draft or {}) do
		if entry.vs == vs then
			return entry
		end
	end
	return nil
end

-- Rows: whether a waiting bot stands in the front row (SpreadRules.FrontRow), its position and melee kept per bot for
-- ROLE_TTL.
local function FrontRowOf(state, member, now)
	local known = state.roles[member.id]
	if known == nil or now - known.at >= Spread.ROLE_TTL then
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
		local okPos, pos = pcall(Fu.GetPosition, member.unit)
		local okName, name = pcall(function()
			return member.unit:GetUnitName()
		end)
		local melee = okName and name ~= nil and select(2, GameValues.HeroAttack(name)) == true
		known = { at = now, front = SpreadRules.FrontRow(okPos and pos or nil, melee) }
		state.roles[member.id] = known
	end
	return known.front
end

local function FightAt(members, cx, cy)
	for _, member in ipairs(members) do
		local dx, dy = member.x - cx, member.y - cy
		if dx * dx + dy * dy <= Spread.FIGHT_RADIUS * Spread.FIGHT_RADIUS then
			local ok, hit = pcall(function()
				return member.unit:WasRecentlyDamagedByAnyHero(Spread.FIGHT_WINDOW)
			end)
			if ok and hit then
				return true
			end
		end
	end
	return false
end

local function LogHold(now, hold, event, why, byId, extra)
	local follower = byId[hold.follower]
	local name = follower ~= nil and ShortName(follower.unit) or tostring(hold.follower)
	if event == "start" then
		pcall(
			print,
			string.format(
				"[SHy-SPREAD] t=%.0f holdback hero=%s vs=%s why=%s spell=%s dist=%d group=%d kind=%s ult=%s pos=%s reach=%d reachBy=%s covers=%s",
				now,
				name,
				hold.vs,
				why,
				hold.spell,
				math.floor(hold.dist or -1),
				extra.groupN or 0,
				tostring(extra.kind),
				tostring(extra.ult),
				tostring(extra.pos),
				math.floor(hold.reach or -1),
				tostring(extra.reachBy or "-"),
				extra.covers == false and "no" or "yes"
			)
		)
	else
		-- spell=: the listed spell for why=cast (another cast in the same second must not show as the one that ended
		-- it), else the held hero's last reported cast since the hold started (-: none).
		local last = extra.lastCast
		local spell = why == "cast" and hold.spell or (last ~= nil and last.at >= hold.since and last.spell or "-")
		pcall(
			print,
			string.format(
				"[SHy-SPREAD] t=%.0f holdback-end hero=%s vs=%s why=%s held=%.0f back=%d maxBack=%d spell=%s ult=%s dist=%d minToSpot=%d group=%d",
				now,
				name,
				hold.vs,
				why,
				now - hold.since,
				math.floor(hold.back or -1),
				math.floor(hold.maxBack or -1),
				spell,
				tostring(extra.ult),
				math.floor(hold.dist or -1),
				math.floor(hold.minToSpot or -1),
				extra.groupN or 0
			)
		)
	end
end

-- The team pass: groups the waits, steps the hold-back, gives slots, prints the pack lines. Every bot's think calls it
-- (MatchTrace.Tick); it runs once a second per team.
local InstallListener
local TickTeam
local errorLogAt = -999
function Spread.Tick(bot)
	local now = DotaTime()
	local state = State(GetTeam())
	if now < state.nextTick then
		return
	end
	state.nextTick = now + Spread.TICK
	if not state.formationLogged then
		state.formationLogged = true
		pcall(
			print,
			string.format(
				"[SHy-SPREAD] t=%.0f %s formation=%s source=%s",
				now,
				ShortName(bot),
				tostring(Spread.Formation),
				tostring(Spread.FormationSource)
			)
		)
	end
	local ok, err = pcall(TickTeam, state, now)
	if not ok and now >= errorLogAt then
		errorLogAt = now + 30
		pcall(
			print,
			string.format("[SHy-SPREAD] t=%.0f %s error where=tick err=%s", now, ShortName(bot), tostring(err))
		)
	end
end
TickTeam = function(state, now)
	InstallListener()
	local members, byId = {}, {}
	for i = 1, 5 do
		local unit = GetTeamMember(i)
		if unit ~= nil and unit:IsAlive() then
			local loc = unit:GetLocation()
			local member = { unit = unit, id = unit:GetPlayerID(), x = loc.x, y = loc.y, z = loc.z }
			members[#members + 1] = member
			byId[member.id] = member
		end
	end
	local waits = {}
	for id, wait in pairs(state.waits) do
		if now - wait.at > SpreadRules.WAIT_TTL or byId[id] == nil then
			state.waits[id] = nil
		else
			waits[#waits + 1] = wait
		end
	end
	table.sort(waits, function(a, b)
		return a.id < b.id
	end)
	local groups = SpreadRules.Groups(waits)
	local biggest = nil
	for _, group in ipairs(groups) do
		if biggest == nil or #group.members > #biggest.members then
			biggest = group
		end
	end
	local groupN = biggest ~= nil and #biggest.members or 0
	-- Whether the running hold's follower gets no hold-back spot this pass (no wait in a group of HOLD_MIN_GROUP+):
	-- after LEFT_AFTER of it the hold ends why=left (HoldStep). followerGroupN: the size of the follower's wait group
	-- (0: it has no wait), printed on the end line (group=0: it left; 1-2: the others left it).
	local followerOut, followerGroupN = false, 0
	if state.hold ~= nil then
		for _, group in ipairs(groups) do
			for _, wait in ipairs(group.members) do
				if wait.id == state.hold.follower then
					followerGroupN = #group.members
				end
			end
		end
		followerOut = followerGroupN < SpreadRules.HOLD_MIN_GROUP
	end

	-- The hold-back: only read the enemy draft while a hold runs or a group could get one.
	if state.hold ~= nil or (now >= SpreadRules.HOLD_AFTER and groupN >= SpreadRules.HOLD_MIN_GROUP) then
		local threat = ReadThreat(state, now)
		local follower, skipped, picked = nil, nil, nil
		if
			state.hold == nil
			and threat ~= nil
			and threat.ult ~= "cooldown"
			and now >= state.rearmAt
			and biggest ~= nil
		then
			local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
			local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
			local candidates = {}
			for _, wait in ipairs(biggest.members) do
				local member = byId[wait.id]
				local okPos, pos = pcall(Fu.GetPosition, member.unit)
				local okSpeed, speed = pcall(function()
					return member.unit:GetCurrentMovementSpeed()
				end)
				pos = okPos and pos or 3
				local okName, name = pcall(function()
					return member.unit:GetUnitName()
				end)
				name = okName and name or nil
				local okTether, tethered = pcall(function()
					return member.unit:HasModifier("modifier_wisp_tether")
				end)
				local c = {
					id = wait.id,
					name = name,
					pos = pos,
					speed = okSpeed and speed or 300,
					tethered = okTether and tethered == true,
					melee = name ~= nil and select(2, GameValues.HeroAttack(name)) == true,
					unit = member.unit,
				}
				-- The ally-spell reach only for a support that can still fit (a few engine reads, at a hold's start).
				c.skip = SpreadRules.FollowerSkip(c)
				if c.skip == nil then
					local known = state.reach[wait.id]
					if known == nil or now - known.at >= Spread.REACH_TTL then
						local reach, by = SupportReach(member.unit)
						known = { at = now, reach = reach, by = by }
						state.reach[wait.id] = known
					end
					c.reach, c.reachBy = known.reach, known.by
				end
				candidates[#candidates + 1] = c
			end
			follower, skipped = SpreadRules.PickFollower(candidates)
			for _, c in ipairs(candidates) do
				if c.id == follower then
					picked = c
				end
			end
		end
		local followerDist, covers = nil, nil
		if picked ~= nil then
			local base = biggest.kind == "roshan" and Spread.ROSHAN_BACK or SpreadRules.HoldDistance(threat.radius)
			followerDist, covers = SpreadRules.FollowerDist(base, picked.reach, threat.radius)
		end
		local held = state.hold
		local entry = held ~= nil and DraftEntry(state, held.vs) or nil
		local castAt = nil
		if entry ~= nil then
			entry.ult, castAt = UltOf(state, entry, now)
		end
		local hold, event, why = SpreadRules.HoldStep(state.hold, {
			now = now,
			gameTime = now,
			rearmAt = state.rearmAt,
			threat = threat,
			groupN = groupN,
			follower = follower,
			followerDist = followerDist,
			followerReach = picked ~= nil and picked.reach or nil,
			vsAlive = entry == nil or entry.alive,
			castAt = castAt,
			fight = biggest ~= nil and FightAt(members, biggest.cx, biggest.cy) or false,
			followerOut = followerOut,
		})
		-- The skip line: when a hold starts with another follower, or (at most every SKIP_LOG_EVERY) when the skip left no
		-- follower (e.g. at Roshan with Io the only pos 4 / 5 there).
		if skipped ~= nil and (event == "start" or (follower == nil and now >= state.skipLogAt)) then
			state.skipLogAt = now + Spread.SKIP_LOG_EVERY
			local nextName = event == "start" and byId[hold.follower] ~= nil and ShortName(byId[hold.follower].unit)
				or "-"
			pcall(
				print,
				string.format(
					"[SHy-SPREAD] t=%.0f holdback-skip hero=%s why=%s next=%s vs=%s kind=%s",
					now,
					ShortName(skipped.unit),
					tostring(skipped.skip),
					nextName,
					threat ~= nil and threat.vs or "-",
					tostring(biggest and biggest.kind)
				)
			)
		end
		if event == "start" then
			LogHold(now, hold, event, why, byId, {
				groupN = groupN,
				kind = biggest and biggest.kind,
				ult = threat and threat.ult,
				pos = picked and picked.pos,
				reachBy = picked and picked.reachBy,
				covers = covers,
			})
		elseif event == "end" then
			LogHold(now, held, event, why, byId, {
				lastCast = entry ~= nil and state.lastCast[entry.hero] or nil,
				ult = entry ~= nil and entry.ult or nil,
				groupN = followerGroupN,
			})
			state.rearmAt = now + SpreadRules.REARM
			state.lastEnd = { why = why, at = now, follower = held.follower }
		end
		state.hold = hold
	end

	-- Slots per group (the follower of a hold-back in its group stands behind the centre instead).
	local slots = {}
	local hold = state.hold
	for _, group in ipairs(groups) do
		local cz = byId[group.members[1].id].z
		local ax, ay = nil, nil
		local others = {}
		local fixed = nil
		for _, wait in ipairs(group.members) do
			if hold ~= nil and wait.id == hold.follower and #group.members >= SpreadRules.HOLD_MIN_GROUP then
				ax, ay = LaneAxis(state, group.lane, group.cx, group.cy, cz)
				local base = group.kind == "roshan" and Spread.ROSHAN_BACK or SpreadRules.HoldDistance(hold.radius)
				local back = hold.dist or base
				local gx, gy = group.cx - ax * back, group.cy - ay * back
				if not Passable(gx, gy, cz) then
					back = math.min(SpreadRules.HOLD_MIN, back)
					gx, gy = group.cx - ax * back, group.cy - ay * back
				end
				fixed = { { x = gx, y = gy } }
				local member = byId[wait.id]
				local behindNow = (group.cx - member.x) * ax + (group.cy - member.y) * ay
				hold.back = behindNow
				hold.maxBack = math.max(hold.maxBack or behindNow, behindNow)
				-- The closest the follower came to its hold-back spot (holdback-end minToSpot=): a follower that walked
				-- toward the group from far away reads a large back= without ever standing there.
				local toSpot = math.sqrt((member.x - gx) ^ 2 + (member.y - gy) ^ 2)
				hold.minToSpot = math.min(hold.minToSpot or toSpot, toSpot)
				slots[wait.id] = {
					kind = group.kind,
					follower = true,
					dx = gx - wait.sx,
					dy = gy - wait.sy,
					k = 0,
					n = #group.members,
					lateral = 0,
				}
			else
				local member = byId[wait.id]
				others[#others + 1] = { id = wait.id, x = member.x, y = member.y, sx = wait.sx, sy = wait.sy }
				if Spread.Formation == "rows" then
					others[#others].front = FrontRowOf(state, member, now)
				end
			end
		end
		if
			Spread.Formation ~= "off"
			and #others >= SpreadRules.MIN_SLOTTED
			and not SpreadRules.FOLLOWER_ONLY[group.kind]
		then
			if ax == nil then
				ax, ay = LaneAxis(state, group.lane, group.cx, group.cy, cz)
			end
			-- A bot whose slot was moved last pass (PlaceSlots: baseLateral) ranks where that slot was before the move,
			-- not where it stands: a moved slot can stand past a neighbour's (other-end, or an end slot halved onto the
			-- next one's lateral), and ranking by position would swap the two on every arrival. Same kind and group size
			-- only; otherwise all rank by where they stand.
			local rx, ry = -ay, ax
			for _, other in ipairs(others) do
				local old = state.slots[other.id]
				if
					old ~= nil
					and not old.follower
					and old.kind == group.kind
					and old.baseLateral ~= nil
					and old.groupN == #others
				then
					other.x, other.y = group.cx + rx * old.baseLateral, group.cy + ry * old.baseLateral
				end
			end
			local assigned
			if Spread.Formation == "rows" then
				assigned = SpreadRules.AssignRows(others, group.cx, group.cy, ax, ay)
			else
				assigned = SpreadRules.Assign(others, group.cx, group.cy, ax, ay)
			end
			-- A slot that is not walkable moves back along the lane or past its row's end, clear of the other slots and
			-- the follower's spot (SpreadRules.PlaceSlots; game 242: the old half-across fallback stacked bots).
			local placing = {}
			for _, other in ipairs(others) do
				local slot = assigned[other.id]
				slot.kind, slot.lane, slot.groupN = group.kind, group.lane, #others
				slot.row = slot.row or "line"
				placing[#placing + 1] = { id = other.id, sx = other.sx, sy = other.sy, slot = slot }
			end
			SpreadRules.PlaceSlots(placing, ax, ay, function(x, y)
				return Passable(x, y, cz)
			end, fixed)
			for _, entry in ipairs(placing) do
				slots[entry.id] = entry.slot
			end
		end
	end
	for id, slot in pairs(slots) do
		local old = state.slots[id]
		if
			old ~= nil
			and old.kind == slot.kind
			and old.k == slot.k
			and old.n == slot.n
			and old.follower == slot.follower
			and old.row == slot.row
			and old.shrink == slot.shrink
		then
			slot.since = old.since
		else
			slot.since = now
			local member = byId[id]
			if member ~= nil and not slot.follower and now >= (state.slotLogAt[id] or -999) then
				state.slotLogAt[id] = now + Spread.SLOT_LOG_EVERY
				pcall(
					print,
					string.format(
						"[SHy-SPREAD] t=%.0f %s slot kind=%s lane=%s k=%d n=%d lateral=%d shrink=%s row=%s back=%d clear=%d",
						now,
						ShortName(member.unit),
						tostring(slot.kind),
						tostring(slot.lane),
						slot.k,
						slot.n,
						math.floor(slot.lateral),
						tostring(slot.shrink),
						tostring(slot.row),
						math.floor(slot.back or 0),
						math.floor(slot.clear or -1)
					)
				)
			end
		end
		if not slot.follower then
			state.slotAt[id] = now
		end
	end
	state.slots = slots

	-- The pack lines. A waiting bot with a slot has arrived within ARRIVE of its slot's spot (its own spot plus the
	-- slot; off= is that distance), one without a slot within ARRIVE of the goal it was last sent to; gap= is its
	-- distance to the nearest bot of its wait group that has arrived too (-1: none). Game 242 t=1231: a lane-hold step
	-- walks to a route point, so Techies read settled 128 from Primal Beast while 1650 behind the spot.
	local groupOf, arrived, offOf = {}, {}, {}
	for _, group in ipairs(groups) do
		for _, wait in ipairs(group.members) do
			groupOf[wait.id] = group
			local member = byId[wait.id]
			local slot = slots[wait.id]
			if slot ~= nil then
				local ox, oy = wait.sx + slot.dx, wait.sy + slot.dy
				offOf[wait.id] = math.sqrt((member.x - ox) ^ 2 + (member.y - oy) ^ 2)
				arrived[wait.id] = offOf[wait.id] <= Spread.ARRIVE
			else
				arrived[wait.id] = wait.gx ~= nil
					and (member.x - wait.gx) ^ 2 + (member.y - wait.gy) ^ 2 <= Spread.ARRIVE * Spread.ARRIVE
			end
		end
	end
	local function Gap(id)
		local group = groupOf[id]
		if group == nil or not arrived[id] then
			return -1
		end
		local me, best = byId[id], nil
		for _, wait in ipairs(group.members) do
			if wait.id ~= id and arrived[wait.id] then
				local other = byId[wait.id]
				local d = math.sqrt((me.x - other.x) ^ 2 + (me.y - other.y) ^ 2)
				if best == nil or d < best then
					best = d
				end
			end
		end
		return best or -1
	end
	for i, member in ipairs(members) do
		if now >= (state.packLogAt[member.id] or -999) then
			local okMode, mode = pcall(function()
				return member.unit:GetActiveMode()
			end)
			local modeName = okMode and ModeName(mode) or nil
			local okBot, isBot = pcall(IsPlayerBot, member.id)
			if modeName ~= nil and (not okBot or isBot) then
				local near, far, closest = SpreadRules.Pack(members, i)
				if far >= SpreadRules.PACK_MIN then
					state.packLogAt[member.id] = now + Spread.PACK_LOG_EVERY
					local slot = slots[member.id]
					-- settled: the slot is SETTLED_AFTER old, the bot is at its goal and so is another bot of its group
					-- (arrived: no other one is yet, so there is no gap to read).
					local gap = Gap(member.id)
					local waitText = "-"
					if slot ~= nil then
						waitText = "walk"
						if now - slot.since >= Spread.SETTLED_AFTER and arrived[member.id] then
							waitText = gap >= 0 and "settled" or "arrived"
						end
					end
					pcall(
						print,
						string.format(
							"[SHy-SPREAD] t=%.0f %s pack formation=%s mode=%s allies430=%d allies700=%d closest=%d spot=%s slot=%s wait=%s gap=%d off=%d",
							now,
							ShortName(member.unit),
							tostring(Spread.Formation),
							modeName,
							near,
							far,
							math.floor(closest),
							slot ~= nil and tostring(slot.kind) or "-",
							slot == nil and "-" or slot.follower and "back" or (slot.k .. "/" .. slot.n),
							waitText,
							math.floor(gap),
							math.floor(offOf[member.id] or -1)
						)
					)
				end
			end
		end
	end
end

-- The level of the cast ability when the caster is in sight (nil otherwise: GetLevel on an unseen enemy's ability is
-- refused, #348; the tracker then uses the last sighting's level, else the shortest cooldown).
local function CastLevel(cast)
	if cast.caster == nil or cast.ability == nil or type(cast.ability) == "string" then
		return nil
	end
	local ok, level = pcall(function()
		if not cast.caster:CanBeSeen() then
			return nil
		end
		return cast.ability:GetLevel()
	end)
	return ok and type(level) == "number" and level > 0 and level or nil
end

-- The cast listener (enemy_spell_tracker.lua, both teams' casts). A listed enemy hero's cast, seen or in the fog:
-- noted as his last cast (holdback-end spell=); a Refresher makes his listed spell ready; his listed spell is recorded
-- in the tracker (its state, and it ends a hold-back on him). A listed area spell is kept for the death tag, with our
-- heroes within its radius.
function Spread.OnCast(cast)
	if type(cast) ~= "table" or cast.spell == nil or cast.team == nil then
		return
	end
	local team = GetTeam()
	if cast.team == team then
		return
	end
	local area = SpreadRules.AREA[cast.spell]
	local threat = cast.heroName ~= nil and SpreadRules.THREAT_BY_HERO[cast.heroName] or nil
	if area == nil and threat == nil then
		return
	end
	local state = State(team)
	local now = DotaTime()
	local caster = cast.caster
	local cooldown = -1
	if threat ~= nil then
		state.lastCast[cast.heroName] = { spell = cast.spell, at = now }
		if Spread.REFRESH[cast.spell] then
			state.refreshAt[cast.heroName] = now
		end
		local EnemySpells = cast.spell == threat.spell and Tracker() or nil
		if EnemySpells ~= nil then
			pcall(EnemySpells.Record, cast.heroName, cast.spell, now, CastLevel(cast), nil, "callback")
			local okState, _, record = pcall(EnemySpells.State, cast.heroName, cast.spell, now)
			cooldown = okState and record ~= nil and record.cooldown or -1
		end
	end
	if area == nil then
		return
	end
	local location = nil
	if not area.aroundCaster and cast.location ~= nil and (cast.location.x ~= 0 or cast.location.y ~= 0) then
		location = cast.location
	elseif caster ~= nil then
		local okLoc, loc = pcall(function()
			return caster:GetLocation()
		end)
		location = okLoc and loc or nil
	end
	if location == nil then
		return
	end
	-- The hold-back at the cast: running (on), ended within END_RECENT (ended), or none (off); out= whether its
	-- follower stood outside the radius.
	local hold, lastEnd = state.hold, state.lastEnd
	local holdText, followerId, endWhy, endAgo = "off", nil, "-", -1
	if hold ~= nil then
		holdText, followerId = "on", hold.follower
	elseif lastEnd ~= nil and now - lastEnd.at <= Spread.END_RECENT then
		holdText, followerId, endWhy, endAgo = "ended", lastEnd.follower, lastEnd.why, now - lastEnd.at
	end
	local followerName, out = "-", "-"
	local caught, slotted, near = 0, 0, 0
	local caughtAt = {}
	local nearRadius = area.radius + Spread.NEAR_MARGIN
	for i = 1, 5 do
		local unit = GetTeamMember(i)
		if unit ~= nil and unit:IsAlive() then
			local loc = unit:GetLocation()
			local distSq = (loc.x - location.x) ^ 2 + (loc.y - location.y) ^ 2
			local inside = distSq <= area.radius * area.radius
			if distSq <= nearRadius * nearRadius then
				near = near + 1
			end
			if inside then
				caught = caught + 1
				caughtAt[#caughtAt + 1] = { x = loc.x, y = loc.y }
				local slotAt = state.slotAt[unit:GetPlayerID()]
				if slotAt ~= nil and now - slotAt <= Spread.SLOTTED_WITHIN then
					slotted = slotted + 1
				end
			end
			if followerId ~= nil and unit:GetPlayerID() == followerId then
				followerName, out = ShortName(unit), inside and "no" or "yes"
			end
		end
	end
	local kept = {}
	for _, old in ipairs(state.casts) do
		if now - old.at <= Spread.CAST_TTL then
			kept[#kept + 1] = old
		end
	end
	if #kept >= Spread.CAST_KEEP then
		table.remove(kept, 1)
	end
	kept[#kept + 1] = {
		spell = cast.spell,
		at = now,
		x = location.x,
		y = location.y,
		radius = area.radius,
		caught = caught,
	}
	state.casts = kept
	pcall(
		print,
		string.format(
			"[SHy-SPREAD] t=%.0f %s area-cast spell=%s caught=%d radius=%d cd=%.0f hold=%s follower=%s out=%s endWhy=%s endAgo=%.0f formation=%s slotted=%d caughtSpread=%.0f near=%d",
			now,
			(string.gsub(tostring(cast.heroName), "npc_dota_hero_", "")),
			cast.spell,
			caught,
			area.radius,
			cooldown,
			holdText,
			followerName,
			out,
			endWhy,
			endAgo,
			tostring(Spread.Formation),
			slotted,
			SpreadRules.MeanSpread(caughtAt),
			near
		)
	)
end

local listenerInstalled = false
InstallListener = function()
	if listenerInstalled then
		return
	end
	listenerInstalled = true
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		EnemySpells.AddCastListener(Spread.OnCast)
	end
end

-- mode_roshan_generic.lua: a bot about to hit Roshan at pit reports a "roshan" wait there. Returns the spot to stand
-- on when it is the hold-back follower (ROSHAN_BACK from the pit toward our fountain), else nil (go on hitting).
function Spread.RoshanHold(bot, pit)
	if pit == nil then
		return nil
	end
	local goal = Spread.WaitGoal(bot, pit, "roshan", "roshan", 0)
	local slot = State(GetTeam()).slots[bot:GetPlayerID()]
	if slot ~= nil and slot.follower and slot.kind == "roshan" then
		return goal
	end
	return nil
end

-- The [SHy-DEATH] tag for a death at diedAt with the last snapshot snap ({ x =, y = }): " aoe=<spell> caught=<n>
-- ago=<s>" when a listed area spell was cast near the bot just before (SpreadRules.CastNearDeath), else "".
function Spread.DeathTag(snap, diedAt)
	-- Never throws: the death line must print once (DeathWatch would print it again on the next think).
	local ok, tag = pcall(function()
		if snap == nil then
			return ""
		end
		local cast = SpreadRules.CastNearDeath(State(GetTeam()).casts, snap.x, snap.y, diedAt)
		if cast == nil then
			return ""
		end
		return string.format(" aoe=%s caught=%d ago=%.1f", cast.spell, cast.caught, diedAt - cast.at)
	end)
	return ok and tag or ""
end

return Spread
