-- The walk out of an enemy tower during retreat's tower hold (#12, game 120). The hold (mode_retreat_generic.lua,
-- TowerHoldCheck) only makes retreat win; our retreat mode has no Think, so Valve's own retreat walks the bot, and its
-- path can lead through the hold tower's reach. Game 120, t=1481-1488: Sniper's hold on Dire's top T2 started at 812
-- (reach 868, the tower on him); Valve's retreat walked him to 487 and 433, past the tower, and he died at 1140 on the
-- far side with no enemy hero near. The rule is DiveRules.TowerHoldWalk (tested).
--
-- Runs from the item think (ability_item_usage_generic.lua, next to the Serpent Ward and Bramble Maze walk-outs), which
-- acts after the mode thinks, so its move replaces Valve's retreat order on that frame. Items and spells still run
-- after it (Force Staff, Blink, a salve): the caller does not return.
-- The goal (as the Glyph walk-out's, #12 game 106): the point on the tower's lane toward our base when the straight
-- walk there never comes closer to the tower, else away from the tower bent toward our fountain
-- (LaneTowerRules.GlyphHomeGoal). Game 106: at this same tower the fountain bend led south-east into the Dire jungle.
-- When the distance does not rise by STALL_GAIN in STALL_SECS, it moves directly (no path) to a point straight away.
-- Lines ([SHy-RETREAT]):
--   tower-hold-skip why=enemy-tower   once per walk-out: Valve's retreat path is not used inside the reach
--   tower-hold-walk-stall             when the walk switches to the direct move
--   tower-hold-walk-end why=out|hold-end|mode|fell|death|replaced|finish   closer= is how far the bot got closer to
--                                     the tower after the start (startDist - minDist): near 0 when the walk-out works;
--                                     finish: the bot hits the tower instead (TowerHoldWalk.TryFinish); jumpBlocks=:
--                                     thinks a jump toward the tower was refused (TowerHoldWalk.JumpBlocked)
--   finish-over=tower-hold            the tower falls to this bot's own hit or two (TowerHoldWalk.TryFinish)
--   tower-hold-jump-block             a jump (Puck's Jaunt) would not land farther from the tower and nearer home
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DiveRules = require(GetScriptDirectory() .. "/lib/systems/dive_rules")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")

local TowerHoldWalk = {}

-- Judgement values, as the Glyph walk-out's stall check (LaneTowerRules.GLYPH_STALL_SECS / GLYPH_STALL_GAIN).
TowerHoldWalk.STALL_SECS = 1.0
TowerHoldWalk.STALL_GAIN = 50
-- How far past the hold's exit the goal lies (an order to the exact edge stops short of it).
TowerHoldWalk.GOAL_PAST = 150

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- No order while it would cancel something: a TP or another channel, a spell in its cast point, or a disable.
local function CanMove(bot)
	return not bot:IsRooted()
		and not bot:IsStunned()
		and not bot:IsChanneling()
		and not bot:IsUsingAbility()
		and not bot:IsCastingAbility()
end

-- The point on the tower's lane toward our base, at least `radius` from the tower (the lane passing within 1200 of
-- it); nil when no lane passes near or the lane ends first. The same as the Glyph walk-out's
-- (ability_item_usage_generic.lua, GlyphLeave.LanePoint), kept here so this file needs nothing from that one.
function TowerHoldWalk.LanePoint(towerLoc, radius)
	local lane, laneDist = nil, 1200
	for _, candidate in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local along = GetAmountAlongLane(candidate, towerLoc)
		if along ~= nil and along.distance < laneDist then
			lane, laneDist = candidate, along.distance
		end
	end
	if lane == nil then
		return nil
	end
	local amount = GetAmountAlongLane(lane, towerLoc).amount
	local fountain = Fu.GetTeamFountain()
	local function Dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	local lower = GetLocationAlongLane(lane, math.max(0, amount - 0.05))
	local upper = GetLocationAlongLane(lane, math.min(1, amount + 0.05))
	local sign = Dist(lower, fountain) <= Dist(upper, fountain) and -1 or 1
	for step = 0.025, 0.5, 0.025 do
		local at = amount + sign * step
		if at < 0 or at > 1 then
			return nil
		end
		local point = GetLocationAlongLane(lane, at)
		if Dist(point, towerLoc) >= radius then
			return point
		end
	end
	return nil
end

-- The walk-out goal at `radius` from the tower and its kind (lane | fountain | away). direct: no fountain bend (the
-- stalled walk goes straight away unless the lane point is on the bot's side).
function TowerHoldWalk.Goal(bot, towerLoc, radius, direct)
	local botLoc = bot:GetLocation()
	local lanePoint = TowerHoldWalk.LanePoint(towerLoc, radius)
	local fountain = Fu.GetTeamFountain()
	local gx, gy, kind = LaneTowerRules.GlyphHomeGoal(
		botLoc.x - towerLoc.x,
		botLoc.y - towerLoc.y,
		lanePoint ~= nil and lanePoint.x - towerLoc.x or nil,
		lanePoint ~= nil and lanePoint.y - towerLoc.y or nil,
		direct and 0 or fountain.x - towerLoc.x,
		direct and 0 or fountain.y - towerLoc.y,
		radius
	)
	if direct and kind ~= "lane" then
		kind = "away"
	end
	local goal = Vector(towerLoc.x + gx, towerLoc.y + gy, botLoc.z)
	if kind ~= "lane" and not IsLocationPassable(goal) then
		local ax, ay = LaneTowerRules.GlyphExitDir(botLoc.x - towerLoc.x, botLoc.y - towerLoc.y, 0, 0)
		goal = Vector(towerLoc.x + ax * radius, towerLoc.y + ay * radius, botLoc.z)
		kind = "away"
	end
	return goal, kind
end

function TowerHoldWalk.End(bot, why, dist)
	local walk = bot._towerHoldWalk
	bot._towerHoldWalk = nil
	if walk == nil then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s tower-hold-walk-end why=%s tower=%s dist=%d startDist=%d minDist=%d closer=%d held=%.1f stalls=%d hp=%.2f jumpBlocks=%d",
			DotaTime(),
			HeroName(bot),
			why,
			tostring(walk.name),
			math.floor(dist or walk.lastDist or 0),
			math.floor(walk.startDist),
			math.floor(walk.minDist),
			math.floor(math.max(0, walk.startDist - walk.minDist)),
			DotaTime() - walk.startAt,
			walk.stalls or 0,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			walk.jumpBlocks or 0
		)
	)
end

-- A jump to a point during the walk-out (#12, game 242 t=1456: Puck's Jaunt to her Orb put her 300 nearer the tower):
-- true when it would not land the bot both farther from the hold tower and nearer our fountain
-- (DiveRules.HoldWalkJumpOk), so the caller gives no order. False with no walk-out, no hold spot or no landing point
-- (the jump is the caller's call). The check ends with the walk-out, not with the hold.
-- [SHy-RETREAT] t= <hero> tower-hold-jump-block spell= why=tower|home tower= dist= land= gain= homeGain= wanted= flags=
-- hp=, at most once per JUMP_LOG_SECONDS per bot. gain: land - dist (how much farther from the tower the landing is);
-- homeGain: how much nearer our fountain it is. One of them is 0 or less on every line. wanted: the caller's own rule
-- would have cast it (1) or not (0); flags: the caller's inputs to that rule, as text.
TowerHoldWalk.JUMP_LOG_SECONDS = 3
function TowerHoldWalk.JumpBlocked(bot, landAt, spell, wanted, flags)
	local walk = bot._towerHoldWalk
	local hold = bot._towerChaseHold
	if walk == nil or hold == nil or hold.loc == nil or landAt == nil then
		return false
	end
	local dist = GetUnitToLocationDistance(bot, hold.loc)
	local land = math.sqrt((landAt.x - hold.loc.x) ^ 2 + (landAt.y - hold.loc.y) ^ 2)
	local home = Fu.GetTeamFountain()
	local herToHome = GetUnitToLocationDistance(bot, home)
	local landToHome = math.sqrt((landAt.x - home.x) ^ 2 + (landAt.y - home.y) ^ 2)
	local ok, why = DiveRules.HoldWalkJumpOk(dist, land, herToHome, landToHome)
	if ok then
		return false
	end
	walk.jumpBlocks = (walk.jumpBlocks or 0) + 1
	local now = DotaTime()
	if now >= (bot._towerHoldJumpLogAt or -999) then
		bot._towerHoldJumpLogAt = now + TowerHoldWalk.JUMP_LOG_SECONDS
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-jump-block spell=%s why=%s tower=%s dist=%d land=%d gain=%d homeGain=%d wanted=%d flags=%s hp=%.2f",
				now,
				HeroName(bot),
				tostring(spell),
				tostring(why),
				tostring(hold.name),
				math.floor(dist),
				math.floor(land),
				math.floor(land - dist),
				math.floor(herToHome - landToHome),
				wanted and 1 or 0,
				tostring(flags or "-"),
				bot:GetHealth() / math.max(1, bot:GetMaxHealth())
			)
		)
	end
	return true
end

-- The hold's tower falls to this bot's own hit or two (DiveRules.TowerHoldFinish; #12, live game 213 22:52: Dire's mid
-- T1 at 41 HP while Bloodseeker and Primal Beast walked out): the bot attacks it instead of walking out. One try per
-- hold, at most FINISH_TRY_SECONDS long, so a hit that does less than read (the backdoor protection's reduction has no
-- value in the game data, unverified) does not keep the bot under the tower. The per-hit damage is the tower's
-- GetActualIncomingDamage of the bot's attack damage, else the Dota armor formula (as push.lua's
-- Push.TowerLastHitDamage). Returns true when it ordered the attack (or the bot already attacks the tower). Line, once
-- per 3s per bot: [SHy-RETREAT] t= <hero> finish-over=tower-hold tower= towerHp= hits= secs= hitDmg= dist= hp=
-- enemies= allies= stop=
TowerHoldWalk.FINISH_TRY_SECONDS = 4
function TowerHoldWalk.TryFinish(bot, hold, tower)
	local now = DotaTime()
	if hold.finishTryUntil ~= nil and now > hold.finishTryUntil then
		return false
	end
	if not CanMove(bot) then
		return false
	end
	local ok, s, distance = pcall(function()
		local raw = bot:GetAttackDamage() or 0
		local perHit = tower:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
		if type(perHit) ~= "number" or perHit <= 0 then
			local armor = tower:GetArmor() or 0
			perHit = raw * (1 - 0.06 * armor / (1 + 0.06 * math.abs(armor)))
		end
		local attackRange = bot:GetAttackRange() or 150
		local reach = attackRange + bot:GetBoundingRadius() + tower:GetBoundingRadius()
		local dist = GetUnitToUnitDistance(bot, tower)
		local windup = (bot:GetAttackPoint() or 0.3) / math.max(0.1, bot:GetAttackSpeed() or 1)
		local projectile = bot:GetAttackProjectileSpeed() or 0
		if attackRange > 300 and projectile > 0 then
			windup = windup + math.min(dist, reach) / projectile
		end
		local enemies, allies = 0, 1
		for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
				enemies = enemies + 1
			end
		end
		for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE) or {}) do
			if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
				allies = allies + 1
			end
		end
		-- No Glyph and no backdoor protection (its damage cut has no value in the game data, so the hit count would be
		-- wrong; the same modifiers as push.lua's Push.HasBackdoorProtect and lane_strategy.lua).
		local finish = {
			attackable = Fu.CanBeAttacked(tower)
				and not tower:HasModifier("modifier_fountain_glyph")
				and not tower:HasModifier("modifier_backdoor_protection")
				and not tower:HasModifier("modifier_backdoor_protection_in_base")
				and not tower:HasModifier("modifier_backdoor_protection_active"),
			towerHp = tower:GetHealth(),
			towerHpRatio = tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
			hitDamage = perHit,
			walkSecs = math.max(0, dist - reach) / math.max(100, bot:GetCurrentMovementSpeed() or 0),
			windup = windup,
			spa = bot:GetSecondsPerAttack(),
			hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			enemies = enemies,
			allies = allies,
		}
		return finish, dist
	end)
	if not ok or type(s) ~= "table" then
		return false
	end
	local go, _, hits, secs = DiveRules.TowerHoldFinish(s)
	if not go then
		return false
	end
	hold.finishTryUntil = hold.finishTryUntil or now + TowerHoldWalk.FINISH_TRY_SECONDS
	if bot._towerHoldWalk ~= nil then
		TowerHoldWalk.End(bot, "finish", distance)
	end
	if bot:GetAttackTarget() ~= tower then
		bot:Action_AttackUnit(tower, true)
	end
	if now >= (bot._towerHoldFinishLogAt or -999) then
		bot._towerHoldFinishLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s finish-over=tower-hold tower=%s towerHp=%d hits=%d secs=%.1f hitDmg=%d dist=%d hp=%.2f enemies=%d allies=%d stop=%s",
				now,
				HeroName(bot),
				tostring(hold.name),
				s.towerHp,
				hits,
				secs,
				math.floor(s.hitDamage),
				math.floor(distance or 0),
				s.hp,
				s.enemies,
				s.allies,
				tostring(hold.why)
			)
		)
	end
	return true
end

-- One call per item think. Returns true when it ordered the walk-out this frame.
function TowerHoldWalk.Step(bot)
	local walk = bot._towerHoldWalk
	local hold = bot._towerChaseHold
	if walk ~= nil then
		local deaths = walk.deaths
		pcall(function()
			deaths = GetHeroDeaths(bot:GetPlayerID())
		end)
		if not bot:IsAlive() or (deaths ~= nil and walk.deaths ~= nil and deaths > walk.deaths) then
			TowerHoldWalk.End(bot, "death")
			return false
		end
	end
	if hold == nil or hold.loc == nil then
		TowerHoldWalk.End(bot, "hold-end")
		return false
	end
	if bot:GetActiveMode() ~= BOT_MODE_RETREAT then
		TowerHoldWalk.End(bot, "mode")
		return false
	end
	local tower = hold.tower
	local okTower, standing = pcall(function()
		return tower ~= nil and not tower:IsNull() and tower:IsAlive()
	end)
	if not (okTower and standing) then
		TowerHoldWalk.End(bot, "fell")
		return false
	end
	if walk ~= nil and walk.name ~= hold.name then
		TowerHoldWalk.End(bot, "replaced")
		walk = nil
	end
	-- The tower falls to this bot's own hit or two (DiveRules.TowerHoldFinish, live game 213): hit it, not walk out.
	if TowerHoldWalk.TryFinish(bot, hold, tower) then
		return true
	end
	local dist = GetUnitToLocationDistance(bot, hold.loc)
	local okRadius, towerRadius = pcall(function()
		return tower:GetBoundingRadius()
	end)
	local reach = LaneTowerRules.Reach(hold.range, okRadius and towerRadius or 0, bot:GetBoundingRadius())
	local exit = hold.range + (hold.margin or DiveRules.HOLD_MARGIN) + DiveRules.HOLD_RELEASE
	local okTarget, targeted = pcall(function()
		return tower:GetAttackTarget() == bot
	end)
	targeted = okTarget and targeted == true
	if
		not DiveRules.TowerHoldWalk({
			dist = dist,
			reach = reach,
			exit = exit,
			targeted = targeted,
			walking = walk ~= nil,
		})
	then
		if walk ~= nil then
			TowerHoldWalk.End(bot, "out", dist)
		end
		return false
	end
	local now = DotaTime()
	local towerLoc = hold.loc
	local started = false
	if walk == nil then
		local deaths = nil
		pcall(function()
			deaths = GetHeroDeaths(bot:GetPlayerID())
		end)
		walk = {
			name = hold.name,
			startAt = now,
			startDist = dist,
			minDist = dist,
			best = dist,
			riseAt = now,
			deaths = deaths,
			stalls = 0,
		}
		bot._towerHoldWalk = walk
		started = true
	end
	walk.lastDist = dist
	walk.minDist = math.min(walk.minDist, dist)
	if dist >= walk.best + TowerHoldWalk.STALL_GAIN then
		walk.best, walk.riseAt = dist, now
	end
	local stalled = now - walk.riseAt > TowerHoldWalk.STALL_SECS
	local radius = math.max(exit + TowerHoldWalk.GOAL_PAST, stalled and dist + 300 or dist)
	local goal, kind = TowerHoldWalk.Goal(bot, towerLoc, radius, stalled)
	if started then
		local botLoc = bot:GetLocation()
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-skip why=enemy-tower tower=%s stop=%s dist=%d reach=%d exit=%d targeted=%d goal=%s at=%.0f,%.0f to=%.0f,%.0f hp=%.2f",
				now,
				HeroName(bot),
				tostring(hold.name),
				tostring(hold.why),
				math.floor(dist),
				math.floor(reach),
				math.floor(exit),
				targeted and 1 or 0,
				kind,
				botLoc.x,
				botLoc.y,
				goal.x,
				goal.y,
				bot:GetHealth() / math.max(1, bot:GetMaxHealth())
			)
		)
	end
	if stalled and not walk.direct then
		walk.stalls = walk.stalls + 1
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s tower-hold-walk-stall n=%d dist=%d best=%d reach=%d goal=%s",
				now,
				HeroName(bot),
				walk.stalls,
				math.floor(dist),
				math.floor(walk.best),
				math.floor(reach),
				kind
			)
		)
	end
	walk.direct = stalled
	if not CanMove(bot) then
		return false
	end
	if stalled then
		bot:Action_MoveDirectly(goal)
	else
		bot:Action_MoveToLocation(goal)
	end
	return true
end

return TowerHoldWalk
