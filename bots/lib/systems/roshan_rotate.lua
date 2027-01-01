-- Roshan take: rotate a hurt hitter instead of leaving the take (#404, game 132). The rules and the game-132 numbers
-- are in roshan_rotate_rules.lua; this is the game glue.
--   RoshanRotate.Stay      Fu.ShouldLeaveRoshanFight asks it for a hero below the leave line while Roshan is above
--                          50%: true keeps the hero in the take (no leave, no 60% hold-out).
--   RoshanRotate.IsOut     the hero is stepped out of Roshan's reach (unit._roshRotateUntil, also read by other
--                          branches' modes: a rotating hero is still in the take).
--   RoshanRotate.Spot      where it stands meanwhile.
--   RoshanRotate.KeepTake  Roshan unseen but last seen low (<= 50% within 15s) with our team at the pit: the take goes on.
--   RoshanRotate.SteppedOut  allies outside the pit ring who still count as hitters (RoshanRotateRules.CountsInTake).
--   RoshanRotate.TakeTurns  take turns tanking (#591): a stepped-out hitter goes back when Roshan hits a healthy ally;
--                          the team leaves when nobody in the take is healthy.
-- Logs (throttled per hero):
--   [SHy-ROSH] t= <team> <hero> rosh-rotate hero= hp= roshHp= ttk= foes= out=yes|no   (rotate starts or steps out)
--   [SHy-ROSH] t= <team> <hero> rosh-leave why= hp= roshHp= ttk= foes=                 (the take is left, and why)
--   [SHy-ROSH] t= <team> <hero> rosh-turn back hp= out= tank= tankHp=                  (a stepped-out hitter goes back)
--   [SHy-ROSH] t= <team> <hero> rosh-turn wait why= hp= out= tank=                     (it stays out, and why)
--   [SHy-ROSH] t= <team> <hero> rosh-team-leave why=nobody-healthy hitters= roshHp= ttk= list=hero:hp/need,... urgent=
--              (yes: Roshan's target was dying, the leave started on the first such reading)
--   [SHy-ROSH] t= <team> <hero> rosh-leave why=nobody-healthy hp= until=               (once per hero per team leave)
--   [SHy-ROSH] t= <team> <hero> rosh-leave-walk step=start|walk|out|cap secs= moved= dist= mode= desire= action=
--              queued= speed= stun= root= using= casting= channel= roshOn= hp= last=   (each second until out of reach)
--   [SHy-ROSH] t= <team> <hero> rosh-leave-no-tp dist= src=seen|pit hp= roshOn= channel=   (its TP is held within
--              1450 of Roshan, or of his pit while he is out of sight, during the leave; once per hero per team leave)
--   [SHy-ROSH] t= <team> <hero> rosh-wait-tank start|hold tank= dist= tankHp=hp/need secs= hitters= roshHp= list=
--              desire= last=   (the tank's Roshan desire and its distance at the reading before, -1: none)
--   [SHy-ROSH] t= <team> <hero> rosh-wait-tank skip tank= why=desire0|leaving dist= last= desire= hitters=
--              (the take would leave; the nearest ally in Roshan mode in the band is not a coming tank, and why)
--   [SHy-ROSH] t= <team> <hero> rosh-take-off why=desire0 last= dist= out=yes|no   (in Roshan mode at desire 0 near
--              him: out of the take's readings even when stepped out, once per 10s per hero; games 294, 306)
--   [SHy-ROSH] t= <team> <hero> rosh-wait-tank end why=healthy|finishing|decoy|no-tank|foes|cap|no-reading secs=
--   [SHy-ROSH] t= <team> <hero> rosh-wait-tank out hp= need= dist= (a hurt hitter stands out, once per hero per wait)
local RoshanRotate = {}
local Rules = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate_rules")

-- Roshan HP samples per team (RoshanRotateRules.NoteHp).
local tracks = {}
-- Roshan's last seen HP per team: { at =, ratio = } (RoshanRotate.KeepTake).
local lastSeen = {}
-- The same hero logs the same verdict at most this often (seconds).
local LOG_EVERY = 5
-- A coming tank wait per team (RoshanRotateRules.WaitForTank): { active =, since =, at = (the reading time), logAt = }.
local teamWait = {}

-- The team waits for a coming tank (#591, goodnight question 11): the last team reading, at most 2s old, said so.
function RoshanRotate.WaitingForTank(team, now)
	local wait = teamWait[team]
	return wait ~= nil and wait.active == true and (now or DotaTime()) - (wait.at or -999) <= 2
end

local function TtkText(ttk)
	if ttk == nil then
		return "-"
	end
	if ttk == math.huge then
		return "inf"
	end
	return string.format("%.0f", ttk)
end

local function Log(unit, fmt, ...)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s " .. fmt,
			DotaTime(),
			unit:GetTeam() == TEAM_DIRE and "dire" or "radiant",
			(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
			...
		)
	)
end

local function FoesNear(Fu, unit, pit)
	local atPit = #(Fu.GetLastSeenEnemiesNearLoc(pit, Rules.FOE_RADIUS) or {})
	local atHero = #(Fu.GetLastSeenEnemiesNearLoc(unit:GetLocation(), Rules.FOE_RADIUS) or {})
	return math.max(atPit, atHero)
end

function RoshanRotate.IsOut(unit, now)
	return unit ~= nil and (now or DotaTime()) < (unit._roshRotateUntil or -999)
end

-- Stepped out (rotate, or another branch's `_roshStepOutUntil`) now or within RoshanRotateRules.GRACE seconds.
function RoshanRotate.RecentlyOut(unit, now)
	if unit == nil then
		return false
	end
	local outUntil = math.max(unit._roshRotateUntil or -999, unit._roshStepOutUntil or -999)
	return outUntil > -999 and (now or DotaTime()) <= outUntil + Rules.GRACE
end

-- Where a rotating hero stands: ROTATE_OFFSET from Roshan (or the pit) toward the fountain.
function RoshanRotate.Spot(Fu, roshanLocation, roshanHandle)
	local from = roshanLocation
	if Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen() then
		from = roshanHandle:GetLocation()
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(from, Rules.ROTATE_OFFSET)
end

-- Called by Fu.ShouldLeaveRoshanFight after its Roshan-HP read, while Roshan is above 50% (or unseen). Notes Roshan's
-- HP for the team's damage rate on every call it is seen; for a hero below the leave line (0.45, or held out below
-- 0.6) decides rotate or leave. Returns true when the hero stays in the take.
function RoshanRotate.Stay(Fu, unit, hpRatio, roshanHpRatio, roshanHandle)
	local now = DotaTime()
	local team = unit:GetTeam()
	local seen = Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen()
	if seen then
		tracks[team] = Rules.NoteHp(tracks[team], now, roshanHpRatio)
	end
	if not (hpRatio < 0.45 or unit._roshHoldOut and hpRatio < 0.6) then
		return false
	end
	-- Roshan himself when seen (the take follows him; the clock pit can be the other lair around the day / night
	-- change), else the clock pit.
	local pit = seen and roshanHandle:GetLocation() or Fu.GetCurrentRoshanLocation()
	if pit == nil or GetUnitToLocationDistance(unit, pit) > Rules.TAKE_RANGE then
		return false
	end
	local track = tracks[team]
	local roshHp = seen and roshanHpRatio or Rules.LastHp(track, now)
	local ttk = Rules.TimeToKill(roshHp, Rules.DropRate(track, now))
	local foes = FoesNear(Fu, unit, pit)
	local verdict, why = Rules.Verdict(hpRatio, roshHp, ttk, foes)
	-- While the team waits for a coming tank nobody hits Roshan, so the time to kill reads slow or unknown: the hitter
	-- stays out of his reach instead of leaving (game 265 t=1815-1817: Techies and Io left as `why=slow ttk=inf`).
	-- Danger (low HP) and foes still leave.
	if verdict == "leave" and (why == "slow" or why == "no-ttk") and RoshanRotate.WaitingForTank(team, now) then
		verdict = "rotate"
	end
	if verdict == "rotate" then
		local tanked = seen and roshanHandle:GetAttackTarget() == unit
		local wasOut = RoshanRotate.IsOut(unit, now)
		if tanked then
			unit._roshRotateUntil = now + Rules.ROTATE_SECONDS
		end
		local out = tanked or wasOut
		-- On the first rotate verdict, on each step-out, else every LOG_EVERY seconds.
		if unit._roshRotateLogged ~= true or tanked and not wasOut or now >= (unit._roshRotateLogAt or -999) then
			unit._roshRotateLogged = true
			unit._roshRotateLogAt = now + LOG_EVERY
			Log(
				unit,
				"rosh-rotate hero=%s hp=%.2f roshHp=%.2f ttk=%s foes=%d out=%s",
				(string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")),
				hpRatio,
				roshHp or -1,
				TtkText(ttk),
				foes,
				out and "yes" or "no"
			)
		end
		unit._roshRotateLeaveWhy = nil
		return true
	end
	unit._roshRotateLogged = nil
	unit._roshRotateUntil = nil
	if why ~= unit._roshRotateLeaveWhy or now >= (unit._roshRotateLeaveLogAt or -999) then
		unit._roshRotateLeaveWhy = why
		unit._roshRotateLeaveLogAt = now + LOG_EVERY
		Log(
			unit,
			"rosh-leave why=%s hp=%.2f roshHp=%.2f ttk=%s foes=%d",
			why,
			hpRatio,
			roshHp or -1,
			TtkText(ttk),
			foes
		)
	end
	return false
end

-- Roshan unseen (every hitter stepped out of his reach) but last seen at or below 50% within 15s, our team at the pit:
-- the take is finishing, not a new take to fit-check (game 135 t=1990). Notes Roshan's HP whenever he is seen.
-- Returns keep (bool), last seen ratio, age. Logs `keep why=last-seen-low` when the ratio changes, else every 10s.
function RoshanRotate.KeepTake(Fu, unit, roshanHandle, roshanLocation)
	local now = DotaTime()
	local team = unit:GetTeam()
	if Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen() then
		lastSeen[team] = { at = now, ratio = roshanHandle:GetHealth() / math.max(1, roshanHandle:GetMaxHealth()) }
		return false
	end
	local seen = lastSeen[team]
	if seen == nil or roshanLocation == nil then
		return false
	end
	local age = now - seen.at
	if not Rules.KeepLastSeen(seen.ratio, age) then
		return false
	end
	-- He died after that reading (a kill is not a Roshan to finish), or the team is not at the pit.
	if Fu.GetRoshanKillTime() > seen.at or not Fu.IsRoshanAlive() then
		return false
	end
	local atPit = false
	for _, ally in pairs(Fu.GetAlliesNearLoc(roshanLocation, Rules.GRACE_RANGE) or {}) do
		if Fu.IsValidHero(ally) and ally:IsAlive() and not ally:IsIllusion() then
			atPit = true
			break
		end
	end
	if not atPit then
		return false
	end
	if unit._roshKeepRatio ~= seen.ratio or now >= (unit._roshKeepLogAt or -999) then
		unit._roshKeepRatio = seen.ratio
		unit._roshKeepLogAt = now + LOG_EVERY * 2
		Log(unit, "keep why=last-seen-low roshHp=%.2f age=%.0f", seen.ratio, age)
	end
	return true, seen.ratio, age
end

-- Allies outside the pit ring that still count as hitters (stepped out: a rotate stamp, or another branch's
-- `_roshStepOutUntil`, within RoshanRotateRules.GRACE seconds and GRACE_RANGE of the pit). The pit ring itself is
-- counted by the caller.
function RoshanRotate.SteppedOut(Fu, roshanLocation)
	local now = DotaTime()
	local count = 0
	for _, ally in pairs(Fu.GetAlliesNearLoc(roshanLocation, Rules.GRACE_RANGE) or {}) do
		if Fu.IsValidHero(ally) and ally:IsAlive() and not ally:IsIllusion() then
			local dist = GetUnitToLocationDistance(ally, roshanLocation)
			local outUntil = math.max(ally._roshRotateUntil or -999, ally._roshStepOutUntil or -999)
			if dist > Rules.PIT_RING and outUntil > -999 and Rules.CountsInTake(now, dist, outUntil) then
				count = count + 1
			end
		end
	end
	return count
end

-- Roshan's damage to unit over 3s: the engine's estimate, else his attack damage over 3s (the step-out's formula,
-- mode_roshan_generic.lua). nil when it can't be read.
function RoshanRotate.RoshDamage3s(roshanHandle, unit)
	local okD, estimate = pcall(function()
		return roshanHandle:GetEstimatedDamageToTarget(true, unit, 3.0, DAMAGE_TYPE_PHYSICAL)
	end)
	if okD and type(estimate) == "number" and estimate > 0 then
		return estimate
	end
	local okA, damage = pcall(function()
		local secondsPerAttack = roshanHandle:GetSecondsPerAttack() or 1
		return (roshanHandle:GetAttackDamage() or 0) * 3 / math.max(0.5, secondsPerAttack)
	end)
	if okA and type(damage) == "number" and damage > 0 then
		return damage
	end
	return nil
end

-- Is unit stepped out of Roshan's hits right now: a rotate stamp, a step-out stamp, or a step-out hold that may renew
-- it (another branch's `_roshStepOutNeed` / `_roshStepOutCapAt`)?
local function OutNow(unit, now)
	return now < (unit._roshRotateUntil or -999)
		or now < (unit._roshStepOutUntil or -999)
		or unit._roshStepOutNeed ~= nil and now < (unit._roshStepOutCapAt or -999)
end

-- Ends this unit's step-out: the stamps, the hold's margin and cap, the team's one-out slot when it is this unit's.
local function EndStepOut(Fu, unit)
	unit._roshRotateUntil = nil
	unit._roshStepOutUntil = nil
	unit._roshStepOutNeed = nil
	unit._roshStepOutCapAt = nil
	unit._roshHoldOut = false
	local states = Fu.Utils.GameStates
	local out = states and states.roshStepOutTeam and states.roshStepOutTeam[unit:GetTeam()]
	if out ~= nil and out.unit == unit then
		states.roshStepOutTeam[unit:GetTeam()] = nil
	end
end

-- Team leave states (RoshanRotateRules.TeamLeaveStep) and the last reading time per team.
local teamLeave = {}
local teamReadAt = {}
-- The team's hitters are read at most this often (seconds).
local TEAM_READ_EVERY = 0.5

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- An allied illusion or summon (not a real hero) that Roshan is hitting: it tanks for the team whatever its HP.
local function IsDecoy(Fu, target, team)
	return Fu.IsUnitValid(target)
		and target:IsAlive()
		and target:GetTeam() == team
		and (not target:IsHero() or target:IsIllusion())
end

-- One team reading: the allies in the take (in Roshan mode, hitting him, or stepped out, within TAKE_RANGE of him; no
-- illusion, no Huskar), each with Roshan's 3s damage to it. Returns the NobodyHealthy verdict and a text list.
local function ReadTeam(Fu, team, roshanHandle, now)
	local hitters = {}
	local names = {}
	local roshLoc = roshanHandle:GetLocation()
	local roshTarget = roshanHandle:GetAttackTarget()
	local decoy = IsDecoy(Fu, roshTarget, team)
	-- Roshan's target is a hitter about to die (RoshanRotateRules.Urgent): a nobody-healthy leave starts at once.
	local urgent = false
	-- Coming tanks (RoshanRotateRules.IsComingTank); the nearest one is named in the wait line.
	local coming = { n = 0 }
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if
			Fu.IsValidHero(ally)
			and ally:IsAlive()
			and not ally:IsIllusion()
			and ally:GetUnitName() ~= "npc_dota_hero_huskar"
		then
			local dist = GetUnitToLocationDistance(ally, roshLoc)
			-- A Roshan mode that dropped still runs at desire 0 (game 294 t=4994-5000): only a live answer counts.
			local roshanMode = ally:GetActiveMode() == BOT_MODE_ROSHAN
			local desire = roshanMode and (ally:GetActiveModeDesire() or 0) or 0
			-- This ally's distance at the previous reading (RoshanRotateRules.IsComingTank's trend; one older than
			-- COMING_TREND_AGE, e.g. from an earlier take, is none), then this one.
			local lastDist, lastAt = ally._roshReadDist, ally._roshReadAt
			if lastAt == nil or now - lastAt > Rules.COMING_TREND_AGE then
				lastDist, lastAt = nil, nil
			end
			if dist <= Rules.COMING_RANGE then
				ally._roshReadDist, ally._roshReadAt = dist, now
			end
			if
				dist <= Rules.TAKE_RANGE
				and (
					Rules.LiveAnswer(roshanMode, desire)
					or not Rules.Dropped(roshanMode, desire)
						and (ally:GetAttackTarget() == roshanHandle or RoshanRotate.RecentlyOut(ally, now))
				)
			then
				local dmg = RoshanRotate.RoshDamage3s(roshanHandle, ally)
				hitters[#hitters + 1] = { hp = ally:GetHealth(), dmg3s = dmg }
				if ally == roshTarget and Rules.Urgent(ally:GetHealth(), dmg) then
					urgent = true
				end
				names[#names + 1] = string.format(
					"%s:%d/%d",
					ShortName(ally),
					ally:GetHealth(),
					math.floor((dmg or 0) * Rules.HEALTHY_FACTOR)
				)
			elseif dist <= Rules.COMING_RANGE and roshanMode then
				local dmg = RoshanRotate.RoshDamage3s(roshanHandle, ally)
				local isComing, comingWhy = Rules.IsComingTank(
					dist,
					true,
					ally:GetHealth(),
					dmg,
					desire,
					lastDist,
					lastAt ~= nil and now - lastAt or nil
				)
				if isComing then
					coming.n = coming.n + 1
					if coming.dist == nil or dist < coming.dist then
						coming.name, coming.dist = ShortName(ally), dist
						coming.hp, coming.need = ally:GetHealth(), math.floor(dmg * Rules.HEALTHY_FACTOR)
						coming.desire, coming.last = desire, lastDist
					end
				elseif
					(comingWhy == "desire0" or comingWhy == "leaving")
					and (coming.skip == nil or dist < coming.skip.dist)
				then
					coming.skip =
						{ name = ShortName(ally), why = comingWhy, dist = dist, last = lastDist, desire = desire }
				end
			end
		end
	end
	local roshHp = roshanHandle:GetHealth() / math.max(1, roshanHandle:GetMaxHealth())
	-- Stay notes his HP only while he is above 50% (Fu.ShouldLeaveRoshanFight returns before it below that).
	tracks[team] = Rules.NoteHp(tracks[team], now, roshHp)
	local ttk = Rules.TimeToKill(roshHp, Rules.DropRate(tracks[team], now))
	local leave, why = Rules.NobodyHealthy(hitters, roshHp, ttk, decoy)
	return leave, why, #hitters, table.concat(names, ","), roshHp, ttk, coming, urgent
end

-- The walk out of Roshan's reach after a team leave (RoshanRotateRules.LeaveWalkStep; game 261 t=1459: Io stood ~100
-- from where she was told to leave until Roshan killed her). What the bot does each second: moved= since the last line,
-- its mode (id) and desire, the engine's action type and queue, its speed, a stun or root, a cast or channel, the last
-- ability it ordered (global_overrides.lua's cast wrappers) and whether Roshan hits it. TakeTurns calls it every think
-- through the Roshan mode's GetDesire (the retreat GetDesire returns before it when Roshan hits a bot out of Roshan
-- mode, tag 185).
-- No TP within Roshan's reach of a TP channel during a team leave (RoshanRotateRules.LeaveHoldsTp; headless game 304
-- t=2697). dist: to a seen Roshan, or to his pit (src=pit) while he is out of sight (game 299 t=1913: the pit hid him
-- 519 away). The TP wrapper in ability_item_usage_generic.lua reads bot._noTpUntil; renewed every think through the
-- Roshan mode's GetDesire, so it lapses 0.5s after the leave ends or the hero gets far enough.
local function LeaveTpHold(Fu, unit, dist, src, roshOn, leaveId, now)
	if not Rules.LeaveHoldsTp(dist) then
		return
	end
	unit._noTpUntil = math.max(unit._noTpUntil or -999, now + 0.5)
	if unit._roshNoTpLogged ~= leaveId then
		unit._roshNoTpLogged = leaveId
		Log(
			unit,
			"rosh-leave-no-tp dist=%d src=%s hp=%.2f roshOn=%s channel=%s",
			math.floor(dist),
			src,
			Fu.GetHP(unit),
			tostring(roshOn),
			tostring(unit:IsChanneling())
		)
	end
end

local function LeaveWalk(Fu, unit, roshanHandle, leaveId, now)
	local dist = GetUnitToUnitDistance(unit, roshanHandle)
	LeaveTpHold(Fu, unit, dist, "seen", roshanHandle:GetAttackTarget() == unit, leaveId, now)
	local walk, step = Rules.LeaveWalkStep(unit._roshLeaveWalk, leaveId, now, dist)
	unit._roshLeaveWalk = walk
	if step == nil then
		return
	end
	local loc = unit:GetLocation()
	local moved = walk.loc ~= nil and Fu.GetLocationToLocationDistance(walk.loc, loc) or 0
	walk.loc = loc
	local lastCast = "-"
	local lastAbility = unit._lastCastAbility
	if lastAbility ~= nil and unit._lastCastAt ~= nil then
		local okName, lastName = pcall(function()
			return lastAbility:GetName()
		end)
		lastCast = string.format("%s@%.1f", okName and tostring(lastName) or "?", now - unit._lastCastAt)
	end
	Log(
		unit,
		"rosh-leave-walk step=%s secs=%.1f moved=%d dist=%d mode=%d desire=%.2f action=%s queued=%d speed=%d "
			.. "stun=%s root=%s using=%s casting=%s channel=%s roshOn=%s hp=%.2f last=%s",
		step,
		now - (walk.startAt or now),
		math.floor(moved),
		math.floor(dist),
		unit:GetActiveMode() or -1,
		unit:GetActiveModeDesire() or 0,
		tostring(unit:GetCurrentActionType()),
		unit:NumQueuedActions() or 0,
		math.floor(unit:GetCurrentMovementSpeed() or 0),
		tostring(unit:IsStunned()),
		tostring(unit:IsRooted()),
		tostring(unit:IsUsingAbility()),
		tostring(unit:IsCastingAbility()),
		tostring(unit:IsChanneling()),
		tostring(roshanHandle:GetAttackTarget() == unit),
		Fu.GetHP(unit),
		lastCast
	)
end

-- Take turns tanking (#591), called first by Fu.ShouldLeaveRoshanFight for every hero but Huskar.
--   A stepped-out hitter goes back to hit after TURN_MIN_OUT seconds when Roshan hits a healthy ally
--   (RoshanRotateRules.TurnBack): its stamps and hold end ([SHy-ROSH] rosh-turn back).
--   When nobody in the take is healthy for LEAVE_CONFIRM seconds and Roshan is not about to die
--   (RoshanRotateRules.NobodyHealthy), the whole team leaves Roshan for LEAVE_SECONDS ([SHy-ROSH] rosh-team-leave, then
--   rosh-leave why=nobody-healthy per hero): returns true, which sends the hero out of the pit and toward home.
function RoshanRotate.TakeTurns(Fu, unit)
	local now = DotaTime()
	local team = unit:GetTeam()
	local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
	local seen = Fu.IsUnitValid(roshanHandle) and roshanHandle:IsAlive() and roshanHandle:CanBeSeen()
	local out = OutNow(unit, now)
	-- A Roshan mode at desire 0 (a drop: its Think walks the hero out) is not in the take (game 294 t=4994-5000), not
	-- even while stepped out (RoshanRotateRules.Dropped; headless game 306 t=2925).
	local roshanMode = unit:GetActiveMode() == BOT_MODE_ROSHAN
	local modeDesire = unit:GetActiveModeDesire()
	local inTake = out and not Rules.Dropped(roshanMode, modeDesire) or Rules.LiveAnswer(roshanMode, modeDesire)
	if
		not inTake
		and seen
		and roshanMode
		and now >= (unit._roshTakeOffLogAt or -999)
		and GetUnitToUnitDistance(unit, roshanHandle) <= Rules.TAKE_RANGE
	then
		unit._roshTakeOffLogAt = now + LOG_EVERY * 2
		Log(
			unit,
			"rosh-take-off why=desire0 last=%s dist=%d out=%s",
			tostring(unit._roshWhy),
			math.floor(GetUnitToUnitDistance(unit, roshanHandle)),
			out and "yes" or "no"
		)
	end
	-- A coming-tank wait with no team reading for 2s (Roshan out of sight: every hitter stood out, game 135 t=1990) is
	-- over (WaitingForTank reads it stale); say so once. Its start time is kept, so the 15s cap still counts.
	local waitState = teamWait[team]
	if waitState ~= nil and waitState.active and not RoshanRotate.WaitingForTank(team, now) then
		waitState.active = false
		Log(unit, "rosh-wait-tank end why=no-reading secs=%.0f", now - (waitState.since or now))
	end
	-- The team reading, at most every TEAM_READ_EVERY seconds per team, only while this hero is in a take.
	if seen and inTake and now >= (teamReadAt[team] or -999) then
		teamReadAt[team] = now + TEAM_READ_EVERY
		local leave, why, n, list, roshHp, ttk, coming, urgent = ReadTeam(Fu, team, roshanHandle, now)
		-- A healthy ally in Roshan mode on his way (#591, goodnight question 11): the hurt hitters wait for him instead
		-- of leaving, unless an enemy hero is near the pit.
		local wait = teamWait[team] or {}
		teamWait[team] = wait
		local foes = #(Fu.GetLastSeenEnemiesNearLoc(roshanHandle:GetLocation(), Rules.FOE_RADIUS) or {})
		local waiting, waitWhy, since = Rules.WaitForTank(leave, coming.n, foes, wait.since, now)
		local wasWaiting = RoshanRotate.WaitingForTank(team, now)
		if waiting and (not wasWaiting or now >= (wait.logAt or -999)) then
			wait.logAt = now + LOG_EVERY
			Log(
				unit,
				"rosh-wait-tank %s tank=%s dist=%d tankHp=%d/%d secs=%.0f hitters=%d roshHp=%.2f list=%s"
					.. " desire=%.2f last=%d",
				wasWaiting and "hold" or "start",
				coming.name or "-",
				math.floor(coming.dist or -1),
				coming.hp or -1,
				coming.need or -1,
				now - since,
				n,
				roshHp,
				list,
				coming.desire or -1,
				math.floor(coming.last or -1)
			)
		elseif wasWaiting and not waiting then
			Log(
				unit,
				"rosh-wait-tank end why=%s secs=%.0f",
				waitWhy == "take-ok" and why or waitWhy,
				now - (wait.since or now)
			)
		end
		-- The take would leave and an ally in Roshan mode in the band is not a coming tank: say why, on a change or
		-- every LOG_EVERY seconds per team.
		local skip = coming.skip
		if
			leave
			and not waiting
			and skip ~= nil
			and coming.n == 0
			and (skip.why ~= wait.skipWhy or now >= (wait.skipLogAt or -999))
		then
			wait.skipWhy, wait.skipLogAt = skip.why, now + LOG_EVERY
			Log(
				unit,
				"rosh-wait-tank skip tank=%s why=%s dist=%d last=%d desire=%.2f hitters=%d",
				skip.name,
				skip.why,
				math.floor(skip.dist),
				math.floor(skip.last or -1),
				skip.desire or 0,
				n
			)
		end
		wait.active, wait.since, wait.at = waiting, since, now
		local state, _, started = Rules.TeamLeaveStep(teamLeave[team], now, leave and not waiting, urgent)
		teamLeave[team] = state
		if started then
			Log(
				unit,
				"rosh-team-leave why=%s hitters=%d roshHp=%.2f ttk=%s list=%s urgent=%s",
				why,
				n,
				roshHp,
				TtkText(ttk),
				list,
				urgent and "yes" or "no"
			)
		end
	end
	local state = teamLeave[team]
	if state ~= nil and state.untilAt ~= nil and now < state.untilAt then
		if out then
			EndStepOut(Fu, unit)
		end
		if unit._roshTeamLeaveLogged ~= state.untilAt then
			unit._roshTeamLeaveLogged = state.untilAt
			Log(unit, "rosh-leave why=nobody-healthy hp=%.2f until=%.0f", Fu.GetHP(unit), state.untilAt)
		end
		if seen then
			LeaveWalk(Fu, unit, roshanHandle, state.untilAt, now)
		else
			local pit = Fu.GetCurrentRoshanLocation()
			if pit ~= nil then
				LeaveTpHold(Fu, unit, GetUnitToLocationDistance(unit, pit), "pit", false, state.untilAt, now)
			end
		end
		return true
	end
	-- Waiting for a coming tank: a hurt hitter in the take stands out of Roshan's reach (the rotate stamp: the Roshan
	-- mode's Think walks it to RoshanRotate.Spot), renewed until the wait ends.
	if
		seen
		and (inTake or RoshanRotate.RecentlyOut(unit, now) or unit._roshHoldOut)
		and RoshanRotate.WaitingForTank(team, now)
		and now >= (unit._roshRotateUntil or -999) - 1
		and GetUnitToUnitDistance(unit, roshanHandle) <= Rules.TAKE_RANGE
	then
		local dmg = RoshanRotate.RoshDamage3s(roshanHandle, unit)
		if Rules.Healthy(unit:GetHealth(), dmg) == false then
			unit._roshRotateUntil = now + Rules.ROTATE_SECONDS
			out = true
			local since = teamWait[team].since
			if unit._roshWaitLogged ~= since then
				unit._roshWaitLogged = since
				Log(
					unit,
					"rosh-wait-tank out hp=%d need=%d dist=%d",
					unit:GetHealth(),
					math.floor(dmg * Rules.HEALTHY_FACTOR),
					math.floor(GetUnitToUnitDistance(unit, roshanHandle))
				)
			end
		end
	end
	if not out then
		unit._roshTurnOutAt = nil
		return false
	end
	unit._roshTurnOutAt = unit._roshTurnOutAt or now
	-- A cast while out (Fu.IsHittingRoshan, the Roshan spell rules): one line per 3s per hero.
	if unit:IsCastingAbility() and now >= (unit._roshOutCastLogAt or -999) then
		unit._roshOutCastLogAt = now + 3
		local active = unit:GetCurrentActiveAbility()
		Log(
			unit,
			"rosh-out-cast ability=%s dist=%d hp=%d",
			active ~= nil and active:GetName() or "-",
			seen and GetUnitToUnitDistance(unit, roshanHandle) or -1,
			unit:GetHealth()
		)
	end
	if not seen or now < (unit._roshTurnReadAt or -999) then
		return false
	end
	unit._roshTurnReadAt = now + 0.2
	local tank = roshanHandle:GetAttackTarget()
	local tankAlly = Fu.IsUnitValid(tank) and tank ~= unit and tank:GetTeam() == team and tank:IsAlive()
	local back, why = Rules.TurnBack({
		outFor = now - unit._roshTurnOutAt,
		tankDecoy = tankAlly and IsDecoy(Fu, tank, team),
		hp = unit:GetHealth(),
		dmg3s = RoshanRotate.RoshDamage3s(roshanHandle, unit),
		tankAlly = tankAlly,
		tankHp = tankAlly and tank:GetHealth() or nil,
		tankDmg3s = tankAlly and RoshanRotate.RoshDamage3s(roshanHandle, tank) or nil,
		foes = FoesNear(Fu, unit, roshanHandle:GetLocation()),
	})
	local tankName = tankAlly and (string.gsub(tank:GetUnitName(), "npc_dota_hero_", "")) or "-"
	if back then
		Log(
			unit,
			"rosh-turn back hp=%d out=%.1f tank=%s tankHp=%d",
			unit:GetHealth(),
			now - unit._roshTurnOutAt,
			tankName,
			tank:GetHealth()
		)
		EndStepOut(Fu, unit)
		unit._roshTurnOutAt = nil
		return false
	end
	if why ~= "short" and (why ~= unit._roshTurnWhy or now >= (unit._roshTurnLogAt or -999)) then
		unit._roshTurnWhy = why
		unit._roshTurnLogAt = now + LOG_EVERY
		Log(
			unit,
			"rosh-turn wait why=%s hp=%d out=%.1f tank=%s",
			why,
			unit:GetHealth(),
			now - unit._roshTurnOutAt,
			tankName
		)
	end
	return false
end

return RoshanRotate
