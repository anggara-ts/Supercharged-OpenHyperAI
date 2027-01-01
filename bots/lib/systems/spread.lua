-- The team's waits at one spot against big area spells (#517): one support held back, the packing and the casts
-- measured. The rules are spread_rules.lua (tests/test_spread_rules.lua); this file feeds them from the game.
-- The formation (side-by-side slots or two rows for every waiting bot) was dropped (maintainer 2026-12-24 on #518,
-- spread_rules.lua's header): only the hold-back follower gets a spot; the others stand where their mode puts them.
--
-- Cost (maintainer, live game 5037a70: "hopefully won't add too much complexity to drop fps"):
--   * The work runs once a second per team (Spread.Tick, from MatchTrace.Tick): one Lua state per team
--     (docs/BOT_API_RUNTIME.md), so the module table is the team's. It reads the five team members (GetTeamMember);
--     while a hold-back runs, one IsLocationPassable for the follower's spot and two lane points per new lane cell
--     (LaneAxis); the enemy draft once; per second IsHeroAlive / GetHeroLastSeenInfo only for the listed area-spell
--     heroes in it, and their spell's state from enemy_spell_tracker.lua (a table read). No unit list scan (the
--     Tormentor skip line's building name scans the enemy buildings once, when that line prints).
--   * When a hold could start: the supports' ability slots (SupportReach), at most every REACH_TTL per bot.
--   * A waiting bot's think only writes its wait (Spread.WaitGoal, Spread.NoteDefendStep, Spread.PushHold) and reads
--     its spot.
--   * Spread.RoshanHeld (#87's Roshan fit, several calls per think): its answer is kept per team for Spread.TICK for
--     the same members; a fresh read is the enemy draft's state and a FollowerCandidate per member.
--   * The death tag, the cast release and the spell's state come from the cast callback the team already has installed
--     (enemy_spell_tracker.lua AddCastListener; bramble_probe.lua installs it for every bot): a name lookup per cast.
--     A listed hero's listed spell is recorded in the tracker (EnemySpells.Record, the game-data cooldown) by this
--     listener: the tracker records on its own only in a team with an Alchemist, Dark Willow or Rubick.
--
-- Where it applies (hooks):
--   push.lua PushThink: main's Glyph wait (`glyph`), WaitGoal. (#87's Glyph lane wait, GlyphWaitThink, runs before it in
--   a build with #87 and is not hooked here.)
--   defend.lua: DefendStep reports the step (NoteDefendStep), StableOffset gives the follower's spot (DefendOffset) for
--   the lane hold, the step back, the group-up and the rim spot, and #303's lane-hold / lane-fog holds, which add
--   StableOffset too (SpreadRules.IsDefendWait).
--   mode_roshan_generic.lua Think: a bot about to hit Roshan (the join and the go-in) reports a wait at the pit
--   (RoshanHold, kind "roshan"); the hold-back follower gets a spot ROSHAN_BACK from the pit toward our fountain
--   (the gather's rally point). While it holds, the follower carries `_roshHoldbackUntil` (DotaTime() + 1, refreshed
--   every think; read on other branches by #594's Fu.IsSteppedOutOfRoshan and #396's Techies Sticky Bomb rule).
--   push.lua PushThink (#518, maintainer 2026-12-27: "#518 also cover push"): a bot in push mode within
--   SpreadRules.PUSH_START of the lane's target tower or barracks reports a push wait at it (PushHold, kind "push"); a
--   group of SpreadRules.PUSH_MIN_GROUP (its pushers within PUSH_NEAR of the leading one, PushSpan, plus our heroes of
--   any mode beside them, PushSize) against a listed hero alive with his spell not known on cooldown, unseen or seen
--   within SEEN_NEAR, holds one pusher back behind the last other pusher (PushRear), no farther than its longest spell
--   reaches (CastReach). Called after TryDenyAllyHero, before the rest of PushThink (also #87's version).
--   After a listed area spell lands with a hold-back follower (the hold on, or ended within END_RECENT; maintainer
--   2026-12-28): AFTER_DECIDE later the follower leaves at once (bot._spreadLeaveUntil, read by mode_retreat_generic.lua)
--   when most of the caught allies are dead or the enemy has more heroes alive, else it rejoins (SpreadRules.AfterCast).
--   The Tormentor call (maintainer 2027-01-01): mode_assemble_with_humans_generic.lua waits while a push group of
--   PUSH_MIN_GROUP or more is on (Spread.TormentorSkip, SpreadRules.PushCallSkip), and a human's Tormentor request
--   leaves that group's pushers out with "Pushing <lane>" (human_orders.lua BotState, Spread.PushGroupBusy).
--   mode_roshan_generic.lua's group fit (#87's branch): Spread.RoshanHeld names the member the Roshan hold-back would
--   keep out, and SpreadRules.SplitHeld counts it with its spell damage only.
-- Nothing else changes while a bot walks into a fight, hits something, or is in another mode.
--
-- Logs:
--   [SHy-SPREAD] t= <hero> pack mode= allies430= allies700= closest= spot= slot= : a bot in a push, defend or team-roam
--     mode with 3+ allies within 700, at most every 5s per bot. spot= the kind of wait it reports (defend, glyph, roshan,
--     push; -: none), slot= back
--     (it is the hold-back follower) or -.
--   [SHy-SPREAD] t= <hero> error where=tick err= : the team pass failed (at most every 30s).
--   [SHy-SPREAD] t= holdback hero= vs= why=unseen (kind=push: why=push) spell= dist= group= kind= ult= (ready |
--     unknown) pos= (the follower's team position) reach= reachBy= (its longest ally spell and that spell,
--     SpreadRules.Reach; a push: its longest spell of any kind, CastReach; -1 / -: none, held at the usual distance)
--     covers= (yes: dist= is within reach; no: the spell reaches less than radius + COVER_CLEAR, so it stands just
--     outside) toGroup= (the follower's distance to the group's centre when picked: FOLLOWER_NEAR at most)
--     / holdback-end hero=
--     vs= why= (dead | cast | fight | joined: the follower walked into a fight, joinStep= | left: the follower had no
--     hold-back spot for LEFT_AFTER | quiet) held= back= maxBack=
--     (the follower's distance behind the group's centre along the lane, a push's behind its last other pusher, at the
--     end and the most seen) spell= (the held
--     hero's last reported cast during the hold, -: none) ult= (its listed spell's state now) dist= (the distance it was
--     sent back) minToSpot= (the closest it came to its hold-back spot, -1: never measured) group= (the size of the
--     follower's wait group at the end; 0: it has no wait. why=left with group=0: it left its wait; 1-2: the others left)
--     joinStep= (why=joined: the defend step that took it in, SpreadRules.IsDefendFight, or attack-mode; else -)
--     kind= (the hold's kind: defend, glyph, roshan or push) short= (dist= - maxBack=: how far short of its distance the
--     follower stood at its farthest back; 9999: never measured)
--   [SHy-SPREAD] t= holdback-skip hero= why= (io | tether | core | melee | far: SpreadRules.FollowerSkip) next= (the
--     follower picked instead, -: nobody) vs= kind= dist= (the hero's distance to the group's centre) : the hero the pick
--     passed over, when a hold starts, or every SKIP_LOG_EVERY while it left nobody (why=core: no support in the group).
--     A support passed over only for why=far gets its own line too when another hero is the one above (Io as pos 5).
--   [SHy-SPREAD] t= <caster> area-cast spell= caught= radius= cd= hold= (on | ended: within 10s of a hold's end | off)
--     follower= out= (the follower stood outside the radius: yes | no | -) endWhy= endAgo= : a listed enemy area
--     spell, with our heroes within its radius; cd= the cooldown it was recorded with (-1: not recorded);
--     caughtSpread= (the mean distance between the caught heroes, 0 with fewer than two), near= (our heroes within the
--     radius + NEAR_MARGIN of the cast point), kind= (the running or just-ended hold's kind: defend, glyph, roshan, push; -),
--     settled= (yes: the hold's follower had come within SETTLED of its hold-back spot before the cast; no: not yet, e.g.
--     a hold that started a second before the cast; -: no hold) holdAge= (seconds since the running hold started; -1:
--     none) fromCast= (the follower's distance to the cast point; -1: no follower) short= (the hold's dist= minus how far
--     the follower stood behind its group at the cast; 9999: no running hold measured).
--   [SHy-SPREAD] t= push-hold-tick follower= mode= (ModeName, else the mode number) desire= (its active mode's) action=
--     (GetCurrentActionType, BOT_ACTION_TYPE_*) asks= (its PushHold calls since the last line; 0: its push think did not
--     run or stopped before PushHold) spots= (how many of them returned its hold-back spot) why= (the last ask that got
--     none: no-building | far | no-slot; -: none) slot= (yes: this pass gave it a spot) toSpot= (its distance to that
--     spot; -1: no spot) back= (how far it stands behind the last other pusher; -1: no spot) holdAge= : once a pass
--     (Spread.TICK) while a push hold runs (#518 item 27, game 328 t=1861: Techies stood 932 from its spot for 3 s).
--     drift= (this pass's own spot's distance from the latched one used, SpreadRules.PushAnchor; -1: none) turn= (the
--     lane axis's turn since the latch, degrees) n= (pushers in the follower's group) spot= (x,y of the spot used; -).
--   [SHy-SPREAD] t= push-hold-reanchor follower= why=moved advance= (the rear's move along the latched axis) holdAge= :
--     the push hold's spot moved with the pushers (SpreadRules.PUSH_REANCHOR or more along the lane).
--   [SHy-SPREAD] t= push-hold-left follower= to= (the mode it is in now, else the mode number) desire= action=
--     tormentor= (yes: its tormentor_state is set, the Tormentor call) nWas= n= (pushers in its group the pass before
--     and now) holdAge= toSpot= hp= : once, on the pass the follower's push think stops asking for its spot (asks= from
--     above 0 to 0). A diagnostic (headless 347 t=2025-2029: a Tormentor call took the four pushers and Techies out of
--     the push mode at the Dire T2, n=4 -> 0, and Echo Slam caught three of them 4 s later with Techies not out).
--   [SHy-SPREAD] t= <follower> after-cast act= (leave | join | none: the follower is dead) why= (caught-dead |
--     outnumbered | even | dead) caught= (our heroes the spell caught, the follower left out) caughtDead= ours= theirs=
--     (heroes alive on each side) spell= kind= hold= : the one decision, AFTER_DECIDE after the area-cast line.
--   [SHy-SPREAD] t= <follower> after-cast-result act= follower= (alive | dead) caster= (alive | dead) ours= theirs=
--     spell= kind= : AFTER_RESULT after the cast.
--   [SHy-DEATH] ... aoe=<spell> caught= ago= : the death came within 4s of a listed cast that reached the bot.
local Spread = {}

local SpreadRules = require(GetScriptDirectory() .. "/lib/systems/spread_rules")
Spread.Rules = SpreadRules

-- How often the team pass runs (seconds).
Spread.TICK = 1
-- The pack line, per bot (seconds).
Spread.PACK_LOG_EVERY = 5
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
-- The area-cast line: near= counts our heroes within the spell's radius + NEAR_MARGIN.
Spread.NEAR_MARGIN = 300
-- The area-cast line's settled=yes: the follower came this close to its hold-back spot (the bound of the holdback-end
-- minToSpot= check). Games 261-305: 9 of the 10 push casts with out=no came 0-2 s after the hold started, the follower
-- still in the group.
Spread.SETTLED = 300
-- After a listed area spell with a hold-back follower: its decision this long after the cast (seconds; "about 2 s
-- later", maintainer 2026-12-28), the result line this long after it, and a leave keeps the retreat mode this long
-- (then the retreat mode's own rules decide).
Spread.AFTER_DECIDE = 2
Spread.AFTER_RESULT = 12
Spread.LEAVE_FOR = 5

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
			casts = {},
			lastCast = {},
			refreshAt = {},
			hold = nil,
			lastEnd = nil,
			rearmAt = -1,
			skipLogAt = -999,
			reach = {},
			pushAsks = {},
			draft = nil,
		}
		states[team] = state
	end
	return state
end
Spread.State = State

-- Clears every team's state (tests).
-- Whether the [SHy-*] console lines print (global_overrides.lua DebugLogOn, read once). The pack lines need it.
local logsOn = nil
function Spread.LogsOn()
	if logsOn == nil then
		local ok, overrides = pcall(require, GetScriptDirectory() .. "/lib/systems/global_overrides")
		logsOn = not (ok and type(overrides) == "table" and type(overrides.DebugLogOn) == "function")
			or overrides.DebugLogOn() == true
	end
	return logsOn
end

function Spread.Reset()
	states = {}
	logsOn = nil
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

-- Every mode's name for the push-hold-left line (ModeName above names only the modes with a wait: it gates the pack
-- line). A constant the API lacks is left out (the line prints the number).
local modeLabels = nil
local function ModeLabel(mode)
	if modeLabels == nil then
		modeLabels = {}
		local function add(value, name)
			if value ~= nil then
				modeLabels[value] = name
			end
		end
		add(BOT_MODE_NONE, "none")
		add(BOT_MODE_LANING, "laning")
		add(BOT_MODE_ATTACK, "attack")
		add(BOT_MODE_ROAM, "roam")
		add(BOT_MODE_RETREAT, "retreat")
		add(BOT_MODE_SECRET_SHOP, "secret_shop")
		add(BOT_MODE_SIDE_SHOP, "side_shop")
		add(BOT_MODE_RUNE, "rune")
		add(BOT_MODE_ASSEMBLE, "assemble")
		-- mode_assemble_with_humans_generic.lua is our Tormentor mode (the line's tormentor= field).
		add(BOT_MODE_ASSEMBLE_WITH_HUMANS, "assemble_with_humans")
		add(BOT_MODE_FARM, "farm")
		add(BOT_MODE_DEFEND_ALLY, "defend_ally")
		add(BOT_MODE_EVASIVE_MANEUVERS, "evasive_maneuvers")
		add(BOT_MODE_ROSHAN, "roshan")
		add(BOT_MODE_ITEM, "item")
		add(BOT_MODE_WARD, "ward")
	end
	return ModeName(mode) or modeLabels[mode] or tostring(mode)
end

-- A wait at `spot` this think (push: "glyph"): returns the bot's hold-back spot once the team pass made it the
-- follower of this kind of wait, else the spot plus RandomVector(noise) as before (noise 0 or nil: the spot).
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
	return goal
end

-- defend.lua DefendStep: this think's step. A wait step (SpreadRules.IsDefendWait) keeps the bot's defend wait at
-- spotLoc (the building, group point or rim the step is about); any other step ends it at once. target: the step's
-- move / attack-move point, or its attack target (read only for the hold-back's follower: a fight step ends the hold,
-- SpreadRules.IsDefendFight).
function Spread.NoteDefendStep(bot, lane, step, why, order, spotLoc, target)
	local id = bot:GetPlayerID()
	local state = State(GetTeam())
	if spotLoc == nil or not SpreadRules.IsDefendWait(step, why, order) then
		local old = state.waits[id]
		if old ~= nil and old.kind == "defend" then
			state.waits[id] = nil
		end
		local hold = state.hold
		if hold ~= nil and hold.follower == id and hold.joinStep == nil then
			local heroTarget = false
			if order == "attack" and target ~= nil then
				local ok, isHero = pcall(function()
					return target:IsHero()
				end)
				heroTarget = ok and isHero == true
			end
			if SpreadRules.IsDefendFight(step, why, order, heroTarget) then
				hold.joinStep = step
			end
		end
		return
	end
	local wait = state.waits[id] or {}
	wait.id, wait.at, wait.kind, wait.lane, wait.sx, wait.sy = id, DotaTime(), "defend", lane, spotLoc.x, spotLoc.y
	state.waits[id] = wait
end

-- defend.lua StableOffset: the hold-back follower's offset to its spot while it is in a defend wait, else nil (the old
-- random offset).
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
	local reach, by = SpreadRules.Reach(spells)
	local castReach, castBy = SpreadRules.CastReach(spells)
	return reach, by, castReach, castBy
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

-- Whether a draft entry's hero is in sight within SpreadRules.SEEN_NEAR of (x, y).
local function SeenNear(entry, x, y)
	local okSeen, info = pcall(GetHeroLastSeenInfo, entry.pid)
	local last = okSeen and type(info) == "table" and info[1] or nil
	if last == nil or last.location == nil or (last.time_since_seen or 999) > SpreadRules.UNSEEN_AFTER then
		return false
	end
	local dx, dy = last.location.x - x, last.location.y - y
	return dx * dx + dy * dy <= SpreadRules.SEEN_NEAR * SpreadRules.SEEN_NEAR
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
-- (a second listed hero still gets a hold while the first one's spell is down), or nil. near ({ x =, y = }, a push
-- group's centre; nil for the other kinds): a hero in sight within SEEN_NEAR of it counts too (#518 push).
local function ReadThreat(state, now, near)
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
			if unseen or (near ~= nil and SeenNear(entry, near.x, near.y)) then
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

-- A hold-back candidate for SpreadRules.PickFollower: our hero unit with player id, toGroup its distance to the wait
-- group's centre (nil: not measured, the far rule is not used), and its FollowerSkip why (skip, nil: it fits). The
-- hold-back's pick (TickTeam) and the Roshan take's prediction (Spread.RoshanHeld) both build theirs here.
local function FollowerCandidate(unit, id, toGroup)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	local okPos, pos = pcall(Fu.GetPosition, unit)
	local okSpeed, speed = pcall(function()
		return unit:GetCurrentMovementSpeed()
	end)
	local okName, name = pcall(function()
		return unit:GetUnitName()
	end)
	name = okName and name or nil
	local okTether, tethered = pcall(function()
		return unit:HasModifier("modifier_wisp_tether")
	end)
	local c = {
		id = id,
		name = name,
		pos = okPos and pos or 3,
		speed = okSpeed and speed or 300,
		tethered = okTether and tethered == true,
		melee = name ~= nil and select(2, GameValues.HeroAttack(name)) == true,
		toGroup = toGroup,
		unit = unit,
	}
	c.skip = SpreadRules.FollowerSkip(c)
	return c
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
				"[SHy-SPREAD] t=%.0f holdback hero=%s vs=%s why=%s spell=%s dist=%d group=%d kind=%s ult=%s pos=%s reach=%d reachBy=%s covers=%s toGroup=%d",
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
				extra.covers == false and "no" or "yes",
				math.floor(extra.toGroup or -1)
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
				"[SHy-SPREAD] t=%.0f holdback-end hero=%s vs=%s why=%s held=%.0f back=%d maxBack=%d spell=%s ult=%s dist=%d minToSpot=%d group=%d joinStep=%s kind=%s short=%d",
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
				extra.groupN or 0,
				why == "joined" and tostring(hold.joinStep) or "-",
				tostring(hold.kind),
				hold.maxBack ~= nil and math.floor((hold.dist or 0) - hold.maxBack) or 9999
			)
		)
	end
end

-- The enemy heroes alive (IsHeroAlive per enemy player), or -1 when the read fails. Read once per after-cast decision.
local function EnemiesAlive()
	local alive = 0
	local ok = pcall(function()
		for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
			if IsHeroAlive(pid) then
				alive = alive + 1
			end
		end
	end)
	return ok and alive or -1
end

-- The after-cast decision and its result (Spread.OnCast keeps state.afterCast), once a second from the team pass.
-- byId: our living heroes; ours: their count.
local function AfterCastStep(state, now, byId, ours)
	local after = state.afterCast
	if after == nil then
		return
	end
	if byId[after.follower] == nil then
		after.followerDied = true
	end
	if after.casterPid ~= nil then
		local okAlive, alive = pcall(IsHeroAlive, after.casterPid)
		if okAlive and alive == false then
			after.casterDied = true
		end
	end
	if after.act == nil then
		if now < after.at + Spread.AFTER_DECIDE then
			return
		end
		local theirs = EnemiesAlive()
		local dead = 0
		for _, id in ipairs(after.caught) do
			if byId[id] == nil then
				dead = dead + 1
			end
		end
		if after.followerDied then
			after.act, after.why = "none", "dead"
		else
			after.act, after.why = SpreadRules.AfterCast(#after.caught, dead, ours, theirs)
			if after.act == "leave" then
				byId[after.follower].unit._spreadLeaveUntil = now + Spread.LEAVE_FOR
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-SPREAD] t=%.0f %s after-cast act=%s why=%s caught=%d caughtDead=%d ours=%d theirs=%d spell=%s kind=%s hold=%s",
				now,
				after.name,
				after.act,
				after.why,
				#after.caught,
				dead,
				ours,
				theirs,
				after.spell,
				after.kind,
				after.hold
			)
		)
		if after.act == "none" then
			state.afterCast = nil
		end
		return
	end
	if now >= after.at + Spread.AFTER_RESULT then
		pcall(
			print,
			string.format(
				"[SHy-SPREAD] t=%.0f %s after-cast-result act=%s follower=%s caster=%s ours=%d theirs=%d spell=%s kind=%s",
				now,
				after.name,
				after.act,
				after.followerDied and "dead" or "alive",
				after.casterPid == nil and "-" or (after.casterDied and "dead" or "alive"),
				ours,
				EnemiesAlive(),
				after.spell,
				after.kind
			)
		)
		state.afterCast = nil
	end
end

-- The team pass: groups the waits, steps the hold-back, gives the follower its spot, prints the pack lines. Every
-- bot's think calls it (MatchTrace.Tick); it runs once a second per team.
local InstallListener
local TickTeam
local errorLogAt = -999
-- The push-hold-tick line (header): the running push hold's follower's mode, action and PushHold asks since the last
-- line (its counters are cleared here), and its distance to the spot this pass gave it.
local function LogPushHoldTick(state, now, hold, byId, slots, groups)
	local ask = state.pushAsks[hold.follower] or { asks = 0, spots = 0, why = "-" }
	state.pushAsks = {}
	local member = byId[hold.follower]
	if member == nil then
		return
	end
	local unit = member.unit
	local okMode, mode, desire = pcall(function()
		return unit:GetActiveMode(), unit:GetActiveModeDesire()
	end)
	local okAction, action = pcall(function()
		return unit:GetCurrentActionType()
	end)
	local slot = slots[hold.follower]
	local toSpot, back = -1, -1
	-- drift= / turn= / n= / spot= (#518 item 27, game 330): this pass's own spot's distance from the latched one, the
	-- lane axis's turn since the latch (degrees), the pushers in the group, the spot used.
	local nPoints, spot = 0, "-"
	for _, group in ipairs(groups or {}) do
		for _, wait in ipairs(group.members) do
			if wait.id == hold.follower and group.points ~= nil then
				nPoints = #group.points
			end
		end
	end
	if slot ~= nil and slot.gx ~= nil then
		spot = string.format("%d,%d", math.floor(slot.gx), math.floor(slot.gy))
		toSpot = math.sqrt((member.x - slot.gx) ^ 2 + (member.y - slot.gy) ^ 2)
		back = hold.back or -1
	end
	print(
		string.format(
			"[SHy-SPREAD] t=%.0f push-hold-tick follower=%s mode=%s desire=%.2f action=%s asks=%d spots=%d why=%s slot=%s toSpot=%d back=%d holdAge=%.1f drift=%d turn=%d n=%d spot=%s",
			now,
			ShortName(unit),
			okMode and (ModeName(mode) or tostring(mode)) or "?",
			okMode and tonumber(desire) or -1,
			okAction and tostring(action) or "?",
			ask.asks,
			ask.spots,
			ask.why,
			slot ~= nil and "yes" or "no",
			math.floor(toSpot),
			math.floor(back),
			now - (hold.since or now),
			math.floor(hold.drift or -1),
			math.floor(hold.turn or -1),
			nPoints,
			spot
		)
	)
	-- push-hold-left (headless 347 t=2025-2029): the follower's push think stopped asking for its spot (asks >0, now 0):
	-- which mode took it, and whether the other pushers went with it (nWas= -> n=).
	if ask.asks == 0 and (hold.lastAsks or 0) > 0 then
		print(
			string.format(
				"[SHy-SPREAD] t=%.0f push-hold-left follower=%s to=%s desire=%.2f action=%s tormentor=%s nWas=%d n=%d holdAge=%.1f toSpot=%d hp=%.2f",
				now,
				ShortName(unit),
				okMode and ModeLabel(mode) or "?",
				okMode and tonumber(desire) or -1,
				okAction and tostring(action) or "?",
				unit.tormentor_state == true and "yes" or "no",
				hold.lastN or 0,
				nPoints,
				now - (hold.since or now),
				math.floor(toSpot),
				member.unit:GetHealth() / math.max(1, member.unit:GetMaxHealth())
			)
		)
	end
	hold.lastAsks, hold.lastN = ask.asks, nPoints
end

function Spread.Tick(bot)
	local now = DotaTime()
	local state = State(GetTeam())
	if now < state.nextTick then
		return
	end
	state.nextTick = now + Spread.TICK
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
	AfterCastStep(state, now, byId, #members)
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
	-- A group's size is its waiting bots. A push group (every pusher's wait is at the building) is centred on the pushers
	-- themselves, the running hold's follower left out (SpreadRules.PushCentre), and its size also counts our living
	-- heroes of any mode standing within PUSH_BODIES of that centre (SpreadRules.PushSize; game 257 t=1835: three Dire
	-- bots in push mode, two farming the camp beside them, all five within 430 of Earthshaker).
	-- From PUSH_START the pushers walk up in a line: only those within PUSH_NEAR of the leading one are the group
	-- (SpreadRules.PushSpan; the running hold's follower always).
	local holdFollower = state.hold ~= nil and state.hold.follower or nil
	for _, group in ipairs(groups) do
		if group.kind == "push" then
			local points = {}
			for _, wait in ipairs(group.members) do
				local member = byId[wait.id]
				points[#points + 1] = {
					id = wait.id,
					wait = wait,
					d = math.sqrt((member.x - wait.sx) ^ 2 + (member.y - wait.sy) ^ 2),
				}
			end
			local kept = SpreadRules.PushSpan(points, holdFollower)
			group.members = {}
			for _, point in ipairs(kept) do
				group.members[#group.members + 1] = point.wait
			end
		end
		group.size = #group.members
		if group.kind == "push" then
			local points, reporting = {}, {}
			for _, wait in ipairs(group.members) do
				local member = byId[wait.id]
				points[#points + 1] = { id = wait.id, x = member.x, y = member.y }
				reporting[wait.id] = true
			end
			group.points = points
			local cx, cy = SpreadRules.PushCentre(points, holdFollower)
			if cx ~= nil then
				group.cx, group.cy = cx, cy
				local others = {}
				for _, member in ipairs(members) do
					if not reporting[member.id] then
						others[#others + 1] = member
					end
				end
				group.size = SpreadRules.PushSize(#group.members, others, cx, cy)
			end
		end
	end
	-- The push group the Tormentor call waits for (SpreadRules.PushCallGroup; Spread.TormentorSkip reads it).
	local callGroup = SpreadRules.PushCallGroup(groups)
	if callGroup ~= nil then
		local ids, first = {}, callGroup.members[1]
		for _, wait in ipairs(callGroup.members) do
			ids[wait.id] = true
		end
		state.pushCall = {
			at = now,
			ids = ids,
			n = callGroup.size,
			lane = first ~= nil and first.lane or nil,
			sx = first ~= nil and first.sx or nil,
			sy = first ~= nil and first.sy or nil,
		}
	end
	-- The largest group that is big enough for its kind (a push of 3 does not hide a defend wait of 3), else the largest.
	local biggest, biggestFits = nil, false
	for _, group in ipairs(groups) do
		local fits = group.size >= SpreadRules.MinGroup(group.kind)
		if biggest == nil or (fits and not biggestFits) or (fits == biggestFits and group.size > biggest.size) then
			biggest, biggestFits = group, fits
		end
	end
	local groupN = biggest ~= nil and biggest.size or 0
	-- Whether the running hold's follower gets no hold-back spot this pass (no wait in a group of its kind's MinGroup):
	-- after LEFT_AFTER of it the hold ends why=left (HoldStep). followerGroupN: the size of the follower's wait group
	-- (0: it has no wait), printed on the end line (group=0: it left; 1-2: the others left it).
	local followerOut, followerGroupN = false, 0
	if state.hold ~= nil then
		local followerKind = state.hold.kind
		for _, group in ipairs(groups) do
			for _, wait in ipairs(group.members) do
				if wait.id == state.hold.follower then
					followerGroupN, followerKind = group.size, group.kind
				end
			end
		end
		followerOut = followerGroupN < SpreadRules.MinGroup(followerKind)
	end

	-- The hold-back: only read the enemy draft while a hold runs or a group could get one.
	if
		state.hold ~= nil
		or (now >= SpreadRules.HOLD_AFTER and biggest ~= nil and groupN >= SpreadRules.MinGroup(biggest.kind))
	then
		local pushNear = biggest ~= nil and biggest.kind == "push" and { x = biggest.cx, y = biggest.cy } or nil
		local threat = ReadThreat(state, now, pushNear)
		local follower, skipped, farSkipped, picked = nil, nil, nil, nil
		if
			state.hold == nil
			and threat ~= nil
			and threat.ult ~= "cooldown"
			and now >= state.rearmAt
			and biggest ~= nil
		then
			local candidates = {}
			for _, wait in ipairs(biggest.members) do
				local member = byId[wait.id]
				-- Its distance to the group's centre: a support still walking in from far is not picked (far).
				local c = FollowerCandidate(
					member.unit,
					wait.id,
					math.sqrt((member.x - biggest.cx) ^ 2 + (member.y - biggest.cy) ^ 2)
				)
				-- The ally-spell reach only for a support that can still fit (a few engine reads, at a hold's start).
				if c.skip == nil then
					local known = state.reach[wait.id]
					if known == nil or now - known.at >= Spread.REACH_TTL then
						local reach, by, castReach, castBy = SupportReach(member.unit)
						known = { at = now, reach = reach, by = by, castReach = castReach, castBy = castBy }
						state.reach[wait.id] = known
					end
					-- A push: its longest spell of any kind (SpreadRules.CastReach), so it stays in cast range of the fight.
					if biggest.kind == "push" then
						c.reach, c.reachBy = known.castReach, known.castBy
					else
						c.reach, c.reachBy = known.reach, known.by
					end
				end
				candidates[#candidates + 1] = c
			end
			follower, skipped, farSkipped = SpreadRules.PickFollower(candidates)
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
		-- The held hero in sight near the group with his spell ready (SpreadRules.SEEN_NEAR).
		local casterNear = false
		if entry ~= nil and entry.ult ~= "cooldown" and biggest ~= nil then
			casterNear = SeenNear(entry, biggest.cx, biggest.cy)
		end
		-- The follower walked into a fight: a defend fight step (NoteDefendStep set joinStep) or the attack mode.
		if held ~= nil and held.joinStep == nil and byId[held.follower] ~= nil then
			local okMode, mode = pcall(function()
				return byId[held.follower].unit:GetActiveMode()
			end)
			if okMode and mode == BOT_MODE_ATTACK then
				held.joinStep = "attack-mode"
			end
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
			followerJoined = held ~= nil and held.joinStep ~= nil,
			casterNear = casterNear,
			followerOut = followerOut,
			kind = biggest ~= nil and biggest.kind or nil,
		})
		-- The skip line: when a hold starts with another follower, or (at most every SKIP_LOG_EVERY) when the skip left no
		-- follower (e.g. at Roshan with Io the only pos 4 / 5 there). A support skipped only for standing far gets its
		-- own line when the first one names another hero (game 243: Io, then a far Techies).
		if skipped ~= nil or farSkipped ~= nil then
			if event == "start" or (follower == nil and now >= state.skipLogAt) then
				state.skipLogAt = now + Spread.SKIP_LOG_EVERY
				local nextName = event == "start" and byId[hold.follower] ~= nil and ShortName(byId[hold.follower].unit)
					or "-"
				local skips = {}
				if skipped ~= nil then
					skips[#skips + 1] = skipped
				end
				if farSkipped ~= nil then
					skips[#skips + 1] = farSkipped
				end
				for _, c in ipairs(skips) do
					pcall(
						print,
						string.format(
							"[SHy-SPREAD] t=%.0f holdback-skip hero=%s why=%s next=%s vs=%s kind=%s dist=%d",
							now,
							ShortName(c.unit),
							tostring(c.skip),
							nextName,
							threat ~= nil and threat.vs or "-",
							tostring(biggest and biggest.kind),
							math.floor(c.toGroup or -1)
						)
					)
				end
			end
		end
		if event == "start" then
			LogHold(now, hold, event, why, byId, {
				groupN = groupN,
				kind = biggest and biggest.kind,
				ult = threat and threat.ult,
				pos = picked and picked.pos,
				reachBy = picked and picked.reachBy,
				covers = covers,
				toGroup = picked and picked.toGroup,
			})
		elseif event == "end" then
			LogHold(now, held, event, why, byId, {
				lastCast = entry ~= nil and state.lastCast[entry.hero] or nil,
				ult = entry ~= nil and entry.ult or nil,
				groupN = followerGroupN,
			})
			state.rearmAt = now + SpreadRules.REARM
			state.lastEnd =
				{ why = why, at = now, follower = held.follower, kind = held.kind, minToSpot = held.minToSpot }
			-- The Roshan hold-back's marker ends with the hold (Spread.RoshanHold).
			local endedFollower = byId[held.follower]
			if endedFollower ~= nil then
				endedFollower.unit._roshHoldbackUntil = nil
			end
		end
		state.hold = hold
	end

	-- The hold-back follower's spot behind its group's centre (the only spot given: the others stand where their mode
	-- puts them).
	local slots = {}
	local hold = state.hold
	for _, group in ipairs(groups) do
		local cz = byId[group.members[1].id].z
		for _, wait in ipairs(group.members) do
			if hold ~= nil and wait.id == hold.follower and group.size >= SpreadRules.MinGroup(group.kind) then
				local ax, ay = LaneAxis(state, group.lane, group.cx, group.cy, cz)
				local base = group.kind == "roshan" and Spread.ROSHAN_BACK or SpreadRules.HoldDistance(hold.radius)
				local back = hold.dist or base
				-- A push: measured from the last other pusher along the lane (SpreadRules.PushRear), so on a walk-up in a
				-- line the follower stands behind all of them; the other kinds from the group's centre.
				local rx, ry = group.cx, group.cy
				if group.kind == "push" then
					-- This pass's own spot (the drift= of the push-hold-tick line), then the latched anchor's
					-- (SpreadRules.PushAnchor: the spot no longer jumps with the lane axis or the centre).
					local rear = SpreadRules.PushRear(group.points, hold.follower, group.cx, group.cy, ax, ay)
					local freshX, freshY = group.cx + ax * rear - ax * back, group.cy + ay * rear - ay * back
					local anchor, anchorWhy, advance =
						SpreadRules.PushAnchor(hold.anchor, group.points, hold.follower, group.cx, group.cy, ax, ay)
					if anchorWhy == "moved" and Spread.LogsOn() then
						local member = byId[wait.id]
						pcall(
							print,
							string.format(
								"[SHy-SPREAD] t=%.0f push-hold-reanchor follower=%s why=moved advance=%d holdAge=%.1f",
								now,
								ShortName(member.unit),
								math.floor(advance),
								now - (hold.since or now)
							)
						)
					end
					hold.anchor = anchor
					-- The turn of the lane axis since the latch, and the fresh spot's distance from the one used.
					local cosTurn = math.max(-1, math.min(1, ax * anchor.ax + ay * anchor.ay))
					hold.turn = math.deg(math.acos(cosTurn))
					rx, ry, ax, ay = anchor.rx, anchor.ry, anchor.ax, anchor.ay
					hold.drift = math.sqrt((freshX - (rx - ax * back)) ^ 2 + (freshY - (ry - ay * back)) ^ 2)
				end
				local gx, gy = rx - ax * back, ry - ay * back
				if not Passable(gx, gy, cz) then
					back = math.min(SpreadRules.HOLD_MIN, back)
					gx, gy = rx - ax * back, ry - ay * back
				end
				-- For the area-cast line's short=: the point and axis the follower's distance back is measured from.
				hold.rx, hold.ry, hold.ax, hold.ay = rx, ry, ax, ay
				local member = byId[wait.id]
				local behindNow = (rx - member.x) * ax + (ry - member.y) * ay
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
					gx = gx,
					gy = gy,
				}
			end
		end
	end
	state.slots = slots
	-- The push hold's follower, once a pass (a diagnostic of #518 item 27: why a follower did not walk back).
	if hold ~= nil and hold.kind == "push" and Spread.LogsOn() then
		pcall(LogPushHoldTick, state, now, hold, byId, slots, groups)
	end

	-- The pack lines: spot= the kind of wait the bot reports (its wait group's), slot=back for the hold-back follower.
	-- They only measure (no formation since 2026-12-24), so with the console lines off (a Workshop copy, #538) none of
	-- this runs (maintainer, 2026-12-27: "use minimum effort to save cpu usage for no formation").
	if not Spread.LogsOn() then
		return
	end
	local groupOf = {}
	for _, group in ipairs(groups) do
		for _, wait in ipairs(group.members) do
			groupOf[wait.id] = group
		end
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
					local group = groupOf[member.id]
					pcall(
						print,
						string.format(
							"[SHy-SPREAD] t=%.0f %s pack mode=%s allies430=%d allies700=%d closest=%d spot=%s slot=%s",
							now,
							ShortName(member.unit),
							modeName,
							near,
							far,
							math.floor(closest),
							group ~= nil and tostring(group.kind) or "-",
							slot ~= nil and "back" or "-"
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
	local holdText, followerId, endWhy, endAgo, holdKind = "off", nil, "-", -1, "-"
	-- settled= / holdAge=: whether the follower had reached its spot before the cast, and the running hold's age.
	local toSpot, holdAge = nil, -1
	if hold ~= nil then
		holdText, followerId, holdKind = "on", hold.follower, tostring(hold.kind)
		toSpot, holdAge = hold.minToSpot, now - hold.since
	elseif lastEnd ~= nil and now - lastEnd.at <= Spread.END_RECENT then
		holdText, followerId, endWhy, endAgo = "ended", lastEnd.follower, lastEnd.why, now - lastEnd.at
		holdKind = tostring(lastEnd.kind)
		toSpot = lastEnd.minToSpot
	end
	local settled = followerId == nil and "-" or (toSpot ~= nil and toSpot <= Spread.SETTLED and "yes" or "no")
	local followerName, out, fromCast, short = "-", "-", -1, 9999
	local caught, near = 0, 0
	local caughtAt, caughtIds = {}, {}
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
				if unit:GetPlayerID() ~= followerId then
					caughtIds[#caughtIds + 1] = unit:GetPlayerID()
				end
			end
			if followerId ~= nil and unit:GetPlayerID() == followerId then
				followerName, out = ShortName(unit), inside and "no" or "yes"
				fromCast = math.sqrt(distSq)
				-- short=: how far short of its distance the follower stands behind its group now (a running hold).
				if hold ~= nil and hold.rx ~= nil and hold.dist ~= nil then
					short = hold.dist - ((hold.rx - loc.x) * hold.ax + (hold.ry - loc.y) * hold.ay)
				end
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
	-- The after-cast decision (AfterCastStep), one at a time: for a living follower, AFTER_DECIDE from now.
	if followerName ~= "-" and state.afterCast == nil then
		local casterPid = nil
		for _, entry in ipairs(state.draft or {}) do
			if entry.hero == cast.heroName then
				casterPid = entry.pid
			end
		end
		state.afterCast = {
			at = now,
			follower = followerId,
			name = followerName,
			caught = caughtIds,
			casterPid = casterPid,
			spell = cast.spell,
			kind = holdKind,
			hold = holdText,
		}
	end
	pcall(
		print,
		string.format(
			"[SHy-SPREAD] t=%.0f %s area-cast spell=%s caught=%d radius=%d cd=%.0f hold=%s follower=%s out=%s endWhy=%s endAgo=%.0f caughtSpread=%.0f near=%d kind=%s settled=%s holdAge=%.1f fromCast=%.0f short=%.0f",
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
			SpreadRules.MeanSpread(caughtAt),
			near,
			holdKind,
			settled,
			holdAge,
			fromCast,
			short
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
		-- The Roshan hold-back marker (maintainer 2026-12-27 on #518, asked "Should a support held back at Roshan by #518
		-- cast its spells at Roshan from where it stands?": "ok"; game 257 t=2248-2275: Techies stood about 950 from
		-- Roshan for 27 s casting nothing). Refreshed every think while it holds, cleared at holdback-end (TickTeam); it
		-- runs out 1 s after the last think in any case. Readers on other branches treat it like a step-out (spells
		-- only, no walking in, no attack): #594's Fu.IsSteppedOutOfRoshan and #396's Techies Sticky Bomb rule.
		bot._roshHoldbackUntil = DotaTime() + 1
		return goal
	end
	return nil
end

-- The Roshan take's held member (maintainer 2026-12-27 on #518: "since the support no longer be able to hit roshan from
-- outside pit, do you need to adjust the strength calculation to start roshan?"): of units (our heroes the take
-- counts), the one the Roshan hold-back keeps out of the pit: the running kind=roshan hold's follower, else the one it
-- would pick (SpreadRules.HeldForTake: the same pick and the same enemy-spell read, with the caster seen or not).
-- Returns its player id and short name, or nil. Its caller (#87's group fit, mode_roshan_generic.lua) counts that
-- member with its spell damage only (SpreadRules.SplitHeld). Only bots: a human never reports a wait at the pit, so
-- the hold-back never holds one. The answer is kept per team for Spread.TICK for the same members (the fit is read
-- several times per think). Never throws.
function Spread.RoshanHeld(units)
	local ok, id, name = pcall(function()
		local now = DotaTime()
		local state = State(GetTeam())
		local ids = {}
		for _, unit in ipairs(units or {}) do
			ids[#ids + 1] = tostring(unit:GetPlayerID())
		end
		local key = table.concat(ids, ",")
		local cached = state.heldCache
		if cached ~= nil and cached.key == key and now >= cached.at and now - cached.at < Spread.TICK then
			return cached.id, cached.name
		end
		local heldId, heldName = Spread.RoshanHeldNow(state, now, units)
		state.heldCache = { key = key, at = now, id = heldId, name = heldName }
		return heldId, heldName
	end)
	if not ok then
		return nil, nil
	end
	return id, name
end

-- Spread.RoshanHeld's read (not kept).
function Spread.RoshanHeldNow(state, now, units)
	local hold = state.hold
	if hold ~= nil and hold.kind == "roshan" then
		for _, unit in ipairs(units or {}) do
			if unit:GetPlayerID() == hold.follower then
				return hold.follower, ShortName(unit)
			end
		end
		return nil, nil
	end
	ReadThreat(state, now)
	local threat = SpreadRules.TakeThreat(state.draft)
	local candidates = {}
	for _, unit in ipairs(units or {}) do
		local pid = unit:GetPlayerID()
		local okBot, isBot = pcall(IsPlayerBot, pid)
		if not okBot or isBot then
			candidates[#candidates + 1] = FollowerCandidate(unit, pid, nil)
		end
	end
	local heldId = SpreadRules.HeldForTake(threat, now, candidates)
	for _, c in ipairs(candidates) do
		if c.id == heldId then
			return heldId, ShortName(c.unit)
		end
	end
	return nil, nil
end

-- The push-hold-tick line's counters for the running push hold's follower: one PushHold call, whether it returned
-- the spot, and why not (no-building | far | no-slot). Two table writes per follower think, none for the other pushers.
local function NoteAsk(state, id, gotSpot, why)
	local ask = state.pushAsks[id]
	if ask == nil then
		ask = { asks = 0, spots = 0, why = "-" }
		state.pushAsks[id] = ask
	end
	ask.asks = ask.asks + 1
	if gotSpot then
		ask.spots = ask.spots + 1
	else
		ask.why = why
	end
end

-- push.lua PushThink (#518, maintainer 2026-12-27: "#518 also cover push"): a bot pushing the lane's target tower or
-- barracks at buildingLoc reports a "push" wait there while it stands near it (SpreadRules.PushWait). Returns the spot
-- to stand on when it is the push hold-back's follower (behind the other pushers, in cast range of the fight), else
-- nil (push on as before).
function Spread.PushHold(bot, lane, buildingLoc)
	local id = bot:GetPlayerID()
	local state = State(GetTeam())
	local hold = state.hold
	local follower = hold ~= nil and hold.follower == id and hold.kind == "push"
	if buildingLoc == nil then
		if follower then
			NoteAsk(state, id, false, "no-building")
		end
		return nil
	end
	if not SpreadRules.PushWait(GetUnitToLocationDistance(bot, buildingLoc), follower) then
		if follower then
			NoteAsk(state, id, false, "far")
		end
		return nil
	end
	local goal = Spread.WaitGoal(bot, buildingLoc, lane, "push", 0)
	local slot = state.slots[id]
	if slot ~= nil and slot.follower and slot.kind == "push" then
		if follower then
			NoteAsk(state, id, true, nil)
		end
		return goal
	end
	if follower then
		NoteAsk(state, id, false, "no-slot")
	end
	return nil
end

-- Lane names for the Tormentor skip line and the human-order state (Spread.PushGroupBusy).
Spread.LANE_NAMES = { [LANE_TOP or 1] = "top", [LANE_MID or 2] = "mid", [LANE_BOT or 3] = "bot" }

-- The enemy tower or barracks at (x, y) (a push wait's spot is the building's location), for the skip line only.
local function BuildingAt(x, y)
	local best, bestDist = nil, 300
	for _, building in pairs(GetUnitList(UNIT_LIST_ENEMY_BUILDINGS) or {}) do
		if building ~= nil and not building:IsNull() then
			local loc = building:GetLocation()
			local dist = math.sqrt((loc.x - x) ^ 2 + (loc.y - y) ^ 2)
			if dist < bestDist then
				best, bestDist = building, dist
			end
		end
	end
	if best == nil then
		return string.format("%.0f,%.0f", x, y)
	end
	return (string.gsub(best:GetUnitName(), "npc_dota_", ""))
end

-- The Tormentor call waits while the team has a push group of PUSH_MIN_GROUP or more (SpreadRules.PushCallSkip;
-- maintainer 2027-01-01 on #518). mode_assemble_with_humans_generic.lua GetDesireHelper asks it every frame before the
-- call's scout and take: true means no Tormentor desire this frame. A table read: the team pass writes the group once
-- a second (state.pushCall, TickTeam). callDue: the Tormentor is up by the clock or the call is on (the line prints
-- only then). Logs once per wait per bot while the call is due:
--   [SHy-TORMENTOR] t= <hero> skip why=push-group n= building= lane= in=yes|no (one of the pushers) state=on|off
-- and when that wait ends: [SHy-TORMENTOR] t= <hero> skip-end why=push-group secs= state=on|off
function Spread.TormentorSkip(bot, callDue)
	local now = DotaTime()
	local rec = State(GetTeam()).pushCall
	local skip, member = SpreadRules.PushCallSkip(rec, bot:GetPlayerID(), now)
	if not skip then
		if bot._tormentorPushSkipAt ~= nil then
			if bot._tormentorPushSkipLogged then
				pcall(
					print,
					string.format(
						"[SHy-TORMENTOR] t=%.0f %s skip-end why=push-group secs=%.0f state=%s",
						now,
						ShortName(bot),
						now - bot._tormentorPushSkipAt,
						bot.tormentor_state == true and "on" or "off"
					)
				)
			end
			bot._tormentorPushSkipAt, bot._tormentorPushSkipLogged = nil, nil
		end
		return false
	end
	bot._tormentorPushSkipAt = bot._tormentorPushSkipAt or now
	if callDue and not bot._tormentorPushSkipLogged then
		bot._tormentorPushSkipLogged = true
		-- One building scan per pass's record, only when a line prints (the bots of one wait print in the same pass).
		if rec.name == nil then
			local okName, building = pcall(BuildingAt, rec.sx or 0, rec.sy or 0)
			rec.name = okName and tostring(building) or "-"
		end
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s skip why=push-group n=%d building=%s lane=%s in=%s state=%s",
				now,
				ShortName(bot),
				rec.n or 0,
				rec.name,
				Spread.LANE_NAMES[rec.lane or -1] or tostring(rec.lane),
				member and "yes" or "no",
				bot.tormentor_state == true and "on" or "off"
			)
		)
	end
	return true
end

-- A human's Tormentor request (human_orders.lua BotState): "pushgroup-<lane>" for a pusher of the group the call waits
-- for (SpreadRules.PushGroupBusy), else nil.
function Spread.PushGroupBusy(unit)
	local rec = State(GetTeam()).pushCall
	return SpreadRules.PushGroupBusy(
		rec,
		unit:GetPlayerID(),
		DotaTime(),
		rec ~= nil and Spread.LANE_NAMES[rec.lane or -1] or nil
	)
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
