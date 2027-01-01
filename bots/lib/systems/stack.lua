-- Shared bot system: supports (pos 4/5) stack a safe camp in our jungle on the minute (#229). The rules are in
-- bots/lib/systems/stack_rules.lua; this file reads the game and acts. It runs inside the ward mode
-- (bots/mode_ward_generic.lua: pos 4/5 only, and a mode the stuck watch lets stand still): Stack.Desire is asked
-- first, and while a stack runs the ward Think hands over to Stack.Think.
--
-- Steps: pick a camp between :15 and :50 and leave so the bot arrives at :47-:50 (walk ...), stop WAIT_DIST from the
-- camp (arrive ..., wait ...; a camp out of sight there is stepped in on until it is in sight), give the attack
-- order so the hit lands at the camp's pull second (pull ...), walk back out to where the bot was EXIT_DIST from the
-- camp on its way in (leave ...), then after the spawn step back in until the camp is in sight and count it
-- (check ...).
-- [SHy-STACK] start / arrive / wait / step-in / in-sight / pull / result lines show each stack; skip says why a
-- support in its pick window did not go.
local Stack = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/stack_rules")
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- Above the support's laning (0.30) and roam desires, below the ward trips (0.6), retreat and fights.
local STACK_DESIRE = 0.55
-- Camp creeps are counted within this radius of the camp, if this camp is the nearest spawner to them.
local COUNT_RADIUS = 1400
-- A stack that the ward mode has not run for this long (another mode won) is dropped.
local LOST_MODE_SECONDS = 3

-- One stack per camp per minute, for the whole team (bots of a team share this module).
local claims = {}
local spawnerKeysLogged = {}
-- Stacks left uncounted (maintainer, 2026-12-19: "support don't have to back to check the camp and ping when stacking.
-- they can get back to the lane to backup their core"). The camp is counted the first time one of our units sees it
-- (IsLocationVisible) before WATCH_SECONDS after the spawn: [SHy-STACK] result ... why=passive, or why=passive-unseen
-- when nobody looked. Keyed by team and camp (both teams share one state in a test).
local watches = {}
local WATCH_SECONDS = 50
local watchCheckAt = {}

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end
local function CampKey(loc)
	return string.format("%.0f,%.0f", loc.x, loc.y)
end
local function ClockText(dotaTime)
	local sec, minute = Rules.Clock(dotaTime)
	return string.format("%d:%04.1f", minute, sec)
end
local function Log(fmt, ...)
	pcall(print, string.format(fmt, ...))
end

local function Spawners()
	local list = {}
	for _, spawner in pairs(GetNeutralSpawners() or {}) do
		if spawner ~= nil and spawner.location ~= nil then
			list[#list + 1] = spawner
		end
	end
	return list
end

-- Once per team: the fields a spawner has (whether the API exposes the camp box or a speed).
local function LogSpawnerKeys(bot, spawners)
	local team = GetTeam()
	if spawnerKeysLogged[team] or spawners[1] == nil then
		return
	end
	spawnerKeysLogged[team] = true
	local keys = {}
	for key, value in pairs(spawners[1]) do
		keys[#keys + 1] = tostring(key) .. ":" .. type(value)
	end
	table.sort(keys)
	Log("[SHy-STACK] t=%.0f %s spawner-keys keys=%s", DotaTime(), HeroName(bot), table.concat(keys, ","))
end

local function EnemyHeroNear(loc, radius)
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToLocationDistance(enemy, loc) <= radius
		then
			return true
		end
	end
	return false
end
local function EnemyHeroesNearUnit(unit, radius)
	local n = 0
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if
			Fu.IsValidHero(enemy)
			and not Fu.IsSuspiciousIllusion(enemy)
			and GetUnitToUnitDistance(enemy, unit) <= radius
		then
			n = n + 1
		end
	end
	return n
end

-- Visible neutral creeps of this camp: within COUNT_RADIUS of it and nearer to it than to any other spawner.
-- Returns the count and the creep nearest to `from`. out (optional): a list the creeps are appended to (the lane pull,
-- lane_pull.lua, reads their attack targets).
local function CampCreeps(campLoc, spawners, from, out)
	local n, nearest, nearestDist = 0, nil, math.huge
	for _, creep in pairs(GetUnitList(UNIT_LIST_NEUTRAL_CREEPS) or {}) do
		if
			creep ~= nil
			and not creep:IsNull()
			and creep:IsAlive()
			and not Fu.IsRoshan(creep)
			and not Fu.IsTormentor(creep)
		then
			local dist = GetUnitToLocationDistance(creep, campLoc)
			if dist <= COUNT_RADIUS then
				local ours = true
				for _, spawner in ipairs(spawners) do
					if GetUnitToLocationDistance(creep, spawner.location) < dist - 1 then
						ours = false
						break
					end
				end
				if ours then
					n = n + 1
					if out ~= nil then
						out[#out + 1] = creep
					end
					local d = from ~= nil and GetUnitToUnitDistance(from, creep) or dist
					if d < nearestDist then
						nearest, nearestDist = creep, d
					end
				end
			end
		end
	end
	return n, nearest, nearestDist
end

-- The lane the laning mode gives this position (mode_laning_generic.lua, outside LAN mode).
local function PositionLane(pos)
	if pos == 2 then
		return LANE_MID
	end
	local safe = pos == 1 or pos == 5
	if GetTeam() == TEAM_RADIANT then
		return safe and LANE_BOT or LANE_TOP
	end
	return safe and LANE_TOP or LANE_BOT
end

-- Whether the lane core this support plays with is under threat (Rules.PartnerThreat), then the core, his HP share,
-- the enemy heroes near him and whether a hero hit him (for the abort line).
local function PartnerThreat(pos)
	local partnerPos = Rules.PartnerPosition(pos)
	if partnerPos == nil then
		return false
	end
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsHero() and Fu.GetPosition(member) == partnerPos then
			local alive = member:IsAlive()
			local hp = alive and Fu.GetHP(member) or 0
			local hit = alive and member:WasRecentlyDamagedByAnyHero(3.0)
			local enemies = alive and EnemyHeroesNearUnit(member, 1600) or 0
			return Rules.PartnerThreat(alive, hp, hit, enemies), member, hp, enemies, hit
		end
	end
	return false
end

local function LaneBehind(pos)
	local states = Fu.Utils.GameStates
	local lane = PositionLane(pos)
	local untilAt = states ~= nil and states.enemyHalfOff ~= nil and states.enemyHalfOff[lane] or nil
	return untilAt ~= nil and untilAt > DotaTime()
end

-- High push desire alone must not block stacks (game 108: deep safe push -> skip why=group-up). See Rules.IsGroupUp.
local function GroupUp(bot)
	local defend = math.max(GetDefendLaneDesire(LANE_TOP), GetDefendLaneDesire(LANE_MID), GetDefendLaneDesire(LANE_BOT))
	return Rules.IsGroupUp(defend > 0.5, Fu.IsInTeamFight(bot, 1500))
end

local function OtherMode(bot)
	local mode = bot:GetActiveMode()
	return Fu.IsRetreating(bot)
		or Fu.IsGoingOnSomeone(bot)
		or Fu.IsDefending(bot)
		or mode == BOT_MODE_RUNE
		or mode == BOT_MODE_ROSHAN
		or mode == BOT_MODE_DEFEND_ALLY
		or bot:WasRecentlyDamagedByAnyHero(4.0)
end

-- One skip line per bot per minute, only for reasons that say something (not the clock or the position).
local function LogSkip(bot, minute, why, extra)
	if bot._stackSkipMinute == minute then
		return
	end
	bot._stackSkipMinute = minute
	Log("[SHy-STACK] t=%.0f %s skip why=%s%s", DotaTime(), HeroName(bot), why, extra or "")
end

-- visible: whether the camp centre was in sight when it was counted (nil: not counted, printed "-"). sightDist:
-- how far from the camp centre the bot was when it came in sight (tunes WAIT_DIST and EXIT_DIST).
local function Finish(bot, stacked, why, before, after, visible, sightDist)
	local s = bot._stack
	if s == nil then
		return
	end
	bot._stack = nil
	Log(
		"[SHy-STACK] t=%.0f %s result camp=%s type=%s stacked=%s creeps=%d before=%d visible=%s why=%s sight=%s",
		DotaTime(),
		HeroName(bot),
		s.key,
		s.type,
		stacked,
		after or -1,
		before or s.before or -1,
		visible == nil and "-" or (visible and "1" or "0"),
		why,
		sightDist ~= nil and tostring(math.floor(sightDist)) or "-"
	)
end

-- One line per phase change, so a stack that stands still (waiting at the camp, out at the exit point) is
-- explained next to a [SHy-STUCK] line (which also prints stack=<phase>).
local function LogPhase(bot, s, what, dist, extra)
	local loc = bot:GetLocation()
	Log(
		"[SHy-STACK] t=%.0f %s %s camp=%s dist=%d at=%.0f,%.0f%s",
		DotaTime(),
		HeroName(bot),
		what,
		s.key,
		math.floor(dist or -1),
		loc.x,
		loc.y,
		extra or ""
	)
end

-- Try to start a stack (the ward mode has nothing to plant). Returns the desire (0: no stack).
local function TryStart(bot, wardWanted)
	local now = DotaTime()
	local pos = Fu.GetPosition(bot)
	-- Cheap outs first: position, clock, the pick window, at most one try per second. No stack while the bot pulls a
	-- camp into its lane (lane_pull.lua, #408).
	if pos ~= 4 and pos ~= 5 or now < Rules.START_TIME or now >= Rules.END_TIME or bot._lanePull ~= nil then
		return 0
	end
	local sec, minute = Rules.Clock(now)
	if sec < Rules.PICK_FROM or sec >= Rules.PICK_UNTIL or now < (bot._stackTryAt or -1) then
		return 0
	end
	bot._stackTryAt = now + 1
	-- The bot's own laning phase (#352: until a T1 of its lane falls, at most 15:00; was 10:00).
	local lanePhase = LanePhaseRules.Or(bot.isInLanePhase, now < Rules.LANE_PHASE_END)
	local ok, why = Rules.CanStart({
		pos = pos,
		time = now,
		lanePhase = lanePhase,
		lastStackAt = bot._stackLastAt,
		hp = Fu.GetHP(bot),
		partnerThreat = lanePhase and PartnerThreat(pos),
		laneBehind = LaneBehind(pos),
		groupUp = GroupUp(bot),
		enemyNear = EnemyHeroNear(bot:GetLocation(), Rules.ENEMY_RADIUS),
		otherMode = OtherMode(bot),
		wardWanted = wardWanted,
	})
	if not ok then
		if why ~= "laning-gap" then
			LogSkip(bot, minute, why)
		end
		return 0
	end
	local spawners = Spawners()
	LogSpawnerKeys(bot, spawners)
	local ourSide = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
	local speed = bot:GetCurrentMovementSpeed()
	local camps = {}
	for _, spawner in ipairs(spawners) do
		local side, _, by = Fu.Site.CampSide(spawner)
		local key = CampKey(spawner.location)
		local claim = claims[key]
		camps[#camps + 1] = {
			spawner = spawner,
			key = key,
			ourSide = side == ourSide and by == "position",
			type = spawner.type,
			time = now,
			lanePhase = lanePhase,
			dist = GetUnitToLocationDistance(bot, spawner.location),
			speed = speed,
			claimed = claim ~= nil and claim.minute == minute and claim.bot ~= bot,
		}
	end
	-- The enemy checks only for the camps that pass the rest, nearest first.
	local camp = Rules.PickCamp(camps, function(c)
		return EnemyHeroNear(c.spawner.location, Rules.ENEMY_RADIUS)
			or Fu.Site.IsCampDangerous(bot, { cattr = c.spawner })
	end)
	if camp == nil then
		-- A camp that only waits for its departure second is taken a second later: no skip line for it.
		if Rules.AnyEarly(camps) then
			return 0
		end
		-- Why the camps on our side were left out (the other side's camps are not counted).
		local counts, order = {}, {}
		for _, c in ipairs(camps) do
			if c.ourSide then
				if counts[c.why] == nil then
					counts[c.why] = 0
					order[#order + 1] = c.why
				end
				counts[c.why] = counts[c.why] + 1
			end
		end
		local parts = {}
		for _, w in ipairs(order) do
			parts[#parts + 1] = w .. ":" .. counts[w]
		end
		LogSkip(bot, minute, "no-camp", " camps=" .. table.concat(parts, ","))
		return 0
	end
	claims[camp.key] = { minute = minute, bot = bot }
	local loc = camp.spawner.location
	bot._stackLastAt = now
	bot._stack = {
		phase = "walk",
		key = camp.key,
		type = tostring(camp.type),
		loc = loc,
		minute = minute,
		spawnAt = (minute + 1) * 60,
		startAt = now,
		startLoc = bot:GetLocation(),
		eta = camp.eta or 0,
		plannedSec = sec + (camp.eta or 0),
		speed = speed,
		startDist = camp.dist,
		modeSeenAt = now,
	}
	Log(
		"[SHy-STACK] t=%.0f %s start camp=%s type=%s at=%s dist=%d pos=%d minute=%d",
		now,
		HeroName(bot),
		camp.key,
		tostring(camp.type),
		ClockText(minute * 60 + (Rules.PULL_SECOND[camp.type] or Rules.PULL_SECOND_DEFAULT)),
		math.floor(camp.dist),
		pos,
		minute
	)
	return STACK_DESIRE
end

-- A running stack: drop it when it is no longer safe or another mode took the bot. Returns the desire.
local function ActiveDesire(bot)
	local s = bot._stack
	if s == nil then
		return 0
	end
	local now = DotaTime()
	if not bot:IsAlive() then
		Finish(bot, "no", "dead")
		return 0
	end
	if bot:GetActiveMode() == BOT_MODE_WARD then
		s.modeSeenAt = now
	elseif now - s.modeSeenAt > LOST_MODE_SECONDS then
		local dropped = s.phase == "leave" and "unknown" or "no"
		Finish(bot, dropped, "mode-" .. tostring(bot:GetActiveMode()))
		return 0
	end
	if now - s.startAt > 75 then
		Finish(bot, "no", "timeout")
		return 0
	end
	-- Dropped after the hit landed: the camp may well be stacked, but nobody counts it.
	local dropped = s.phase == "leave" and "unknown" or "no"
	if Fu.GetHP(bot) < 0.5 or bot:WasRecentlyDamagedByAnyHero(2.0) then
		Finish(bot, dropped, "hit")
		return 0
	end
	if EnemyHeroNear(bot:GetLocation(), 1200) or s.phase == "walk" and EnemyHeroNear(s.loc, Rules.ENEMY_RADIUS) then
		Finish(bot, dropped, "enemy")
		return 0
	end
	-- #293, game 102 8:31: Spirit Breaker started a large-camp stack 4400 from Huskar; Huskar fought Dark Willow and
	-- Sniper alone from 8:54 and died at 9:04. The lane core's threat was checked only when the stack started: it is
	-- checked again twice a second while the stack runs in the lane phase, and the stack ends (the laning mode takes
	-- the bot back to the lane).
	-- Game 103: only real danger (Rules.AbortForPartner: the core under 0.6 HP or 2+ enemy heroes near him), and the
	-- support then holds the lane for Rules.ABORT_HOLD s (Stack.AbortHold).
	if now >= (s.partnerCheckAt or -1) then
		s.partnerCheckAt = now + 0.5
		local abort, partner, partnerHp, partnerEnemies, partnerHit = false, nil, 0, 0, false
		local lanePhase = LanePhaseRules.Or(bot.isInLanePhase, now < Rules.LANE_PHASE_END)
		if lanePhase then
			local _
			_, partner, partnerHp, partnerEnemies, partnerHit = PartnerThreat(Fu.GetPosition(bot))
			abort =
				Rules.AbortForPartner(now, partner ~= nil and partner:IsAlive(), partnerHp, partnerEnemies, lanePhase)
		end
		if abort then
			bot._stackAbortAt = now
			bot._stackAbortHoldLogged = nil
			Log(
				"[SHy-STACK] t=%.0f %s abort why=partner camp=%s phase=%s partner=%s partnerHp=%.2f enemies=%d hit=%s partnerDist=%d hold=%d",
				now,
				HeroName(bot),
				s.key,
				s.phase,
				partner ~= nil and HeroName(partner) or "-",
				partnerHp or 0,
				partnerEnemies or 0,
				partnerHit and "yes" or "no",
				partner ~= nil and math.floor(GetUnitToUnitDistance(bot, partner)) or -1,
				Rules.ABORT_HOLD
			)
			Finish(bot, dropped, "partner")
			return 0
		end
	end
	return STACK_DESIRE
end

-- The passive count of a team's uncounted stacks, at most twice a second per team: the first time the camp is in
-- sight, its creeps are counted against the count at the pull (StackRules.Result).
local function WatchCamps(bot)
	local team = bot:GetTeam()
	local now = DotaTime()
	if now < (watchCheckAt[team] or -math.huge) then
		return
	end
	watchCheckAt[team] = now + 0.5
	for id, w in pairs(watches) do
		if w.team == team then
			if now > w.untilAt then
				watches[id] = nil
				Log(
					"[SHy-STACK] t=%.0f %s result camp=%s type=%s stacked=unknown creeps=-1 before=%d visible=0 why=passive-unseen sight=-",
					now,
					w.by,
					w.key,
					w.type,
					w.before or -1
				)
			elseif IsLocationVisible(w.loc) then
				watches[id] = nil
				local count = CampCreeps(w.loc, Spawners(), nil)
				Log(
					"[SHy-STACK] t=%.0f %s result camp=%s type=%s stacked=%s creeps=%d before=%d visible=1 why=passive sight=-",
					now,
					w.by,
					w.key,
					w.type,
					Rules.Result(w.before, count, true),
					count or -1,
					w.before or -1
				)
			end
		end
	end
end

-- Called first by the ward mode's GetDesire. wardWanted: the ward mode itself has a ward to plant (asked only
-- when no stack runs). Returns the stack desire, 0 when there is no stack.
function Stack.Desire(bot, wardWanted)
	WatchCamps(bot)
	if bot._stack ~= nil then
		return ActiveDesire(bot)
	end
	if wardWanted then
		return 0
	end
	return TryStart(bot, false)
end

function Stack.IsActive(bot)
	return bot._stack ~= nil
end

-- True for Rules.ABORT_HOLD s after a partner abort: the ward mode stays off (no ward trip, no new stack), so the
-- laning mode takes the support back to its core. [SHy-STACK] abort-hold once per abort, when it first holds.
function Stack.AbortHold(bot)
	local now = DotaTime()
	if not Rules.AbortHold(now, bot._stackAbortAt) then
		return false
	end
	if not bot._stackAbortHoldLogged then
		bot._stackAbortHoldLogged = true
		Log(
			"[SHy-STACK] t=%.0f %s abort-hold left=%.1f mode=%d",
			now,
			HeroName(bot),
			Rules.ABORT_HOLD - (now - bot._stackAbortAt),
			bot:GetActiveMode()
		)
	end
	return true
end

-- The ward mode's Think while a stack runs.
function Stack.Think(bot)
	local s = bot._stack
	if s == nil then
		return
	end
	local now = DotaTime()
	local sec, minute = Rules.Clock(now)
	local dist = GetUnitToLocationDistance(bot, s.loc)
	if s.phase == "walk" then
		if now >= s.spawnAt - 60 + Rules.LATEST_HIT then
			Finish(bot, "no", "late")
			return
		end
		-- The exit point is a point the bot walked: where it was EXIT_DIST from the camp on its way in.
		if s.exitLoc == nil and dist <= Rules.EXIT_DIST then
			if GetUnitToLocationDistance(bot, s.startLoc) > 300 then
				s.exitLoc = bot:GetLocation()
			else
				-- Started inside EXIT_DIST: straight out from the camp past the bot, or the start point.
				local here = bot:GetLocation()
				local x, y = Rules.PointFromCamp(s.loc.x, s.loc.y, here.x, here.y, Rules.EXIT_DIST)
				local point = Vector(x, y, here.z)
				s.exitLoc = IsLocationPassable(point) and point or s.startLoc
			end
		end
		if dist <= Rules.WAIT_DIST then
			s.phase = "wait"
			s.waitLoc = bot:GetLocation()
			s.exitLoc = s.exitLoc or s.startLoc
			s.arriveAt = now
			-- Once per stack: the real walk against the estimate, to tune PATH_FACTOR (game 132 fix).
			Log(
				"[SHy-STACK] t=%.0f %s arrive camp=%s type=%s sec=%.1f planned=%.1f walk=%.1f est=%.1f speed=%d startDist=%d",
				now,
				HeroName(bot),
				s.key,
				s.type,
				sec,
				s.plannedSec or -1,
				now - s.startAt,
				s.eta or -1,
				math.floor(s.speed or 0),
				math.floor(s.startDist or -1)
			)
			LogPhase(bot, s, "wait", dist, " visible=" .. (IsLocationVisible(s.loc) and "1" or "0"))
		else
			bot:Action_MoveToLocation(s.loc)
			return
		end
	end
	if s.phase == "wait" then
		-- The camp is counted every 0.4s, not every think (28 spawner distances per creep). The highest count seen
		-- while waiting is the `before` of the result (a creep standing at the far edge may be out of sight once).
		local cache = s.waitCount
		if
			cache == nil
			or now - cache.at >= 0.4
			or cache.creep ~= nil and (cache.creep:IsNull() or not cache.creep:IsAlive())
		then
			local n, nearest, nearestDist = CampCreeps(s.loc, Spawners(), bot)
			cache = { at = now, count = n, creep = nearest, dist = nearestDist, visible = IsLocationVisible(s.loc) }
			s.waitCount = cache
			s.maxCount = math.max(s.maxCount or 0, n)
		end
		local count, creep, creepDist = s.maxCount or cache.count, cache.creep, cache.dist
		-- Stepped in because the camp was out of sight: it (or a creep) is in sight now, so wait here.
		if s.stepping and (creep ~= nil or cache.visible) then
			s.stepping = nil
			s.waitLoc = bot:GetLocation()
			LogPhase(bot, s, "in-sight", dist, " phase=wait creeps=" .. cache.count)
		end
		if creep == nil then
			-- No creep seen: an empty camp only when the camp is in sight; out of sight, step in (#229, game 087).
			local action = Rules.NoCreepAction(cache.visible, dist, sec, minute > s.minute, now - (s.arriveAt or now))
			if action == "empty" then
				Finish(bot, "no", "empty", 0, 0, true, dist)
			elseif action == "unseen" then
				Finish(bot, "unknown", "unseen", count, nil, false)
			elseif action == "step" then
				if not s.stepping then
					s.stepping = true
					LogPhase(bot, s, "step-in", dist, " phase=wait why=unseen")
				end
				bot:Action_MoveToLocation(s.loc)
			else
				if s.stepping then
					-- Stepped in as far as STEP_MIN and still out of sight: stay here, not back out at WAIT_DIST.
					s.waitLoc = bot:GetLocation()
				end
				bot:Action_MoveToLocation(s.waitLoc)
			end
			return
		end
		local orderSec = Rules.OrderSecond(s.type, creepDist, bot:GetAttackRange(), bot:GetCurrentMovementSpeed())
		if minute > s.minute or sec >= Rules.LATEST_HIT then
			Finish(bot, "no", "late", count)
			return
		end
		if sec < orderSec then
			bot:Action_MoveToLocation(s.waitLoc)
			return
		end
		s.phase = "pull"
		s.before = count
		s.creep = creep
		s.creepDist = creepDist
		s.orderAt = now
		s.orderedAt = now
		s.lastAttack = bot:GetLastAttackTime()
		bot:Action_AttackUnit(creep, true)
		return
	end
	if s.phase == "pull" then
		local landed = bot:GetLastAttackTime() > s.lastAttack
		local deadline = minute > s.minute or sec >= Rules.LATEST_HIT
		if landed or deadline then
			s.phase = "leave"
			Log(
				"[SHy-STACK] t=%.0f %s pull camp=%s type=%s order=%s hit=%s landed=%s dist=%d range=%d creeps=%d",
				now,
				HeroName(bot),
				s.key,
				s.type,
				ClockText(s.orderAt),
				landed and ClockText(now) or "-",
				landed and "yes" or "no",
				math.floor(s.creepDist or -1),
				math.floor(bot:GetAttackRange()),
				s.before or -1
			)
			bot:Action_MoveToLocation(s.exitLoc)
			return
		end
		-- The creep died or went out of sight: the next one. Otherwise repeat the order only when the bot is not
		-- attacking (an order lost to something else), at most every 0.7s: a repeated attack order restarts the
		-- attack animation.
		if s.creep == nil or s.creep:IsNull() or not s.creep:IsAlive() or not s.creep:CanBeSeen() then
			local _, creep = CampCreeps(s.loc, Spawners(), bot)
			if creep == nil then
				Finish(bot, "no", "creep-gone", s.before)
				return
			end
			s.creep = creep
			s.orderedAt = -math.huge
		end
		local newCreep = s.orderedAt == -math.huge
		if newCreep or now - s.orderedAt >= 0.7 and bot:GetCurrentActionType() ~= BOT_ACTION_TYPE_ATTACK then
			s.orderedAt = now
			bot:Action_AttackUnit(s.creep, true)
		end
		return
	end
	if s.phase == "leave" then
		-- Out of the box until the spawn has happened (a hero in the box blocks it), then back to the lane: the count is
		-- left to the passive watch (Stack.Desire).
		if now < s.spawnAt + 0.5 then
			bot:Action_MoveToLocation(s.exitLoc)
			return
		end
		watches[tostring(bot:GetTeam()) .. ":" .. s.key] = {
			team = bot:GetTeam(),
			key = s.key,
			type = s.type,
			loc = s.loc,
			before = s.before,
			by = HeroName(bot),
			untilAt = s.spawnAt + WATCH_SECONDS,
		}
		Finish(bot, "unchecked", "back-to-lane", s.before)
		return
	end
end

-- Shared with the lane pull (lane_pull.lua, #408): the camp list, the camp's creeps, the enemy and lane-core checks.
Stack.Spawners = Spawners
Stack.CampCreeps = CampCreeps
Stack.CampKey = CampKey
Stack.EnemyHeroNear = EnemyHeroNear
Stack.PartnerThreat = PartnerThreat
Stack.PositionLane = PositionLane
-- Whether a bot of ours other than `bot` stacks this camp this minute.
function Stack.IsClaimed(key, bot)
	local claim = claims[key]
	return claim ~= nil and claim.minute == math.floor(DotaTime() / 60) and claim.bot ~= bot
end

return Stack
