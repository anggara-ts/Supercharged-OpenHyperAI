-- Roshan take: rotate a hurt hitter instead of leaving the take (#404, game 132). The rules and the game-132 numbers
-- are in roshan_rotate_rules.lua; this is the game glue.
--   RoshanRotate.Stay      Fu.ShouldLeaveRoshanFight asks it for a hero below the leave line while Roshan is above
--                          50%: true keeps the hero in the take (no leave, no 60% hold-out).
--   RoshanRotate.IsOut     the hero is stepped out of Roshan's reach (unit._roshRotateUntil, also read by other
--                          branches' modes: a rotating hero is still in the take).
--   RoshanRotate.Spot      where it stands meanwhile.
--   RoshanRotate.KeepTake  Roshan unseen but last seen low (<= 50% within 15s) with our team at the pit: the take goes on.
--   RoshanRotate.SteppedOut  allies outside the pit ring who still count as hitters (RoshanRotateRules.CountsInTake).
-- Logs (throttled per hero):
--   [SHy-ROSH] t= <team> <hero> rosh-rotate hero= hp= roshHp= ttk= foes= out=yes|no   (rotate starts or steps out)
--   [SHy-ROSH] t= <team> <hero> rosh-leave why= hp= roshHp= ttk= foes=                 (the take is left, and why)
local RoshanRotate = {}
local Rules = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate_rules")

-- Roshan HP samples per team (RoshanRotateRules.NoteHp).
local tracks = {}
-- Roshan's last seen HP per team: { at =, ratio = } (RoshanRotate.KeepTake).
local lastSeen = {}
-- The same hero logs the same verdict at most this often (seconds).
local LOG_EVERY = 5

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

return RoshanRotate
