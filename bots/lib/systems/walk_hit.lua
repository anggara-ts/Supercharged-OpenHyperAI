-- Passing hits while walking (#392, maintainer, live game 122: "can she attack kiting (attack then walk while waiting
-- for next attack backswing) while walking to the shrine? it applies to all heroes"). Game 122, 27:58-28:08: Templar
-- Assassin walked through four Radiant creeps to the wisdom shrine taking hits and hit back only at the shrine.
-- While a walk mode (WalkHitRules.MODES) moves the bot and its attack is ready, this hook (ItemUsageThink, after the
-- mode's Think and the last-hit overlay) attacks one enemy lane creep in attack range and in front of the walk, and
-- holds the mode's Think (OhaCastGuard in global_overrides.lua, and the wisdom shrine / lotus pool Thinks) only until
-- the attack point: GetLastAttackTime moves at the release (last_hit_timing.lua), so the mode's move order goes on
-- during the backswing and the cooldown: attack, walk, attack. Rules: bots/lib/systems/walk_hit_rules.lua.
-- [SHy-ROAM] walk-hit (one per hit, throttled), walk-hit-skip (a target found but a hero, tower or deadline rule said
-- no), walk-hit-stat (a minute's totals).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/walk_hit_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local X = {}

-- Location samples for the walk direction: a new one every SAMPLE_GAP seconds, the direction over the last two.
local SAMPLE_GAP = 0.25
-- A kill counts when the bot's last hits go up this soon after the release (a projectile still in flight).
local KILL_WINDOW = 1.5
-- Log throttles (seconds per bot).
local HIT_LOG_GAP = 3
local SKIP_LOG_GAP = 10

local function shortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- The walk modes' names (WalkHitRules.MODES) from the BOT_MODE_* constants, listed by hand: RoamStats.ModeName scans
-- _G, which misses constants a stub serves through a metatable. Any other mode: RoamStats.ModeName (for the logs).
local WALK_MODE_NAMES = nil
local function modeName(bot)
	if WALK_MODE_NAMES == nil then
		WALK_MODE_NAMES = {}
		for _, pair in ipairs({
			{ BOT_MODE_RUNE, "rune" },
			{ BOT_MODE_WISDOM_SHRINE, "wisdom_shrine" },
			{ BOT_MODE_LOTUS_POOL, "lotus_pool" },
			{ BOT_MODE_WARD, "ward" },
			{ BOT_MODE_ASSEMBLE, "assemble" },
			{ BOT_MODE_SECRET_SHOP, "secret_shop" },
			{ BOT_MODE_FARM, "farm" },
			{ BOT_MODE_TEAM_ROAM, "team_roam" },
			{ BOT_MODE_DEFEND_TOWER_TOP, "defend_tower_top" },
			{ BOT_MODE_DEFEND_TOWER_MID, "defend_tower_mid" },
			{ BOT_MODE_DEFEND_TOWER_BOT, "defend_tower_bot" },
			{ BOT_MODE_PUSH_TOWER_TOP, "push_tower_top" },
			{ BOT_MODE_PUSH_TOWER_MID, "push_tower_mid" },
			{ BOT_MODE_PUSH_TOWER_BOT, "push_tower_bot" },
		}) do
			if pair[1] ~= nil then
				WALK_MODE_NAMES[pair[1]] = pair[2]
			end
		end
	end
	local mode = bot:GetActiveMode()
	return WALK_MODE_NAMES[mode] or RoamStats.ModeName(mode)
end

local function stats(bot)
	local s = bot._walkHitStats
	if s == nil then
		s = { hits = 0, kills = 0, lost = 0, statAt = nil, pending = nil }
		bot._walkHitStats = s
	end
	return s
end

local function sample(bot, now)
	local cur = bot._walkHitCur
	if cur ~= nil and now - cur.t < SAMPLE_GAP then
		return
	end
	local loc = bot:GetLocation()
	bot._walkHitPrev = cur
	bot._walkHitCur = { t = now, x = loc.x, y = loc.y }
end

local function walkDir(bot)
	local prev, cur = bot._walkHitPrev, bot._walkHitCur
	if prev == nil or cur == nil then
		return nil
	end
	return Rules.WalkDir(prev.x, prev.y, prev.t, cur.x, cur.y, cur.t)
end

local function targetUsable(unit)
	return unit ~= nil
		and not unit:IsNull()
		and unit:IsAlive()
		and unit:CanBeSeen()
		and not unit:IsInvulnerable()
		and not unit:IsAttackImmune()
end

local function reachOf(bot, unit)
	return bot:GetAttackRange() + unit:GetBoundingRadius()
end

-- [SHy-ROAM] walk-hit: a hit that went out (every HIT_LOG_GAP per bot; the counts are in walk-hit-stat).
-- [SHy-ROAM] walk-hit-end: a hold that ended without a swing, why= dead, mode, chase, cap, other-hold (the last-hit
-- overlay or #190's path-fight took the bot), with its own throttle.
local function finish(bot, why)
	local own = bot._walkHit
	bot._walkHit = nil
	if own == nil then
		return
	end
	local now = GameTime()
	local lost = now - own.t
	if Rules.Stale(lost) then
		-- Left over (the bot died during the hold): no stats, no line.
		return
	end
	local s = stats(bot)
	s.lost = s.lost + lost
	if why == "hit" then
		s.hits = s.hits + 1
		s.pending = { lh = own.lh, untilT = now + KILL_WINDOW }
	end
	if Rules.NeedsCooldown(why) then
		bot._walkHitRetryAt = now + Rules.RETRY_COOLDOWN
	end
	local key = why == "hit" and "hit" or "end"
	bot._walkHitLogAt = bot._walkHitLogAt or {}
	if DotaTime() >= (bot._walkHitLogAt[key] or -99) then
		bot._walkHitLogAt[key] = DotaTime() + HIT_LOG_GAP
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s %s mode=%s target=%s kill=%s turn=%.0f lost=%.2f why=%s hp=%d",
				DotaTime(),
				shortName(bot),
				key == "hit" and "walk-hit" or "walk-hit-end",
				own.mode,
				own.name,
				own.kill and "yes" or "no",
				own.turn,
				lost,
				why,
				own.hp
			)
		)
	end
end

local function holdWhy(bot, own)
	local unit = own.unit
	local alive = unit ~= nil and not unit:IsNull() and unit:IsAlive()
	return Rules.HoldWhy({
		alive = alive,
		modeOk = Rules.MODES[modeName(bot)] == true,
		lastAttack = bot:GetLastAttackTime(),
		ownAttack = own.ownAttack,
		inRange = alive and GetUnitToUnitDistance(bot, unit) <= reachOf(bot, unit) + 50,
		now = GameTime(),
		since = own.t,
		cap = own.cap,
	})
end

-- True while a walk-hit owns the bot; ends the hold when its time is up.
function X.Owns(bot)
	local own = bot._walkHit
	if own == nil then
		return false
	end
	local why = holdWhy(bot, own)
	if why ~= nil then
		finish(bot, why)
		return false
	end
	return true
end

-- OhaCastGuard (global_overrides.lua) and the wisdom shrine / lotus pool Thinks: true = skip the mode's Think.
function X.HoldModeThink(bot)
	if bot == nil or bot._walkHit == nil then
		return false
	end
	return X.Owns(bot)
end

-- A kill of the last released hit, and the walk-hit-stat line once a minute.
local function bookkeeping(bot, now)
	local s = bot._walkHitStats
	if s == nil then
		return
	end
	local pending = s.pending
	if pending ~= nil then
		if bot:GetLastHits() > pending.lh then
			s.kills = s.kills + 1
			s.pending = nil
		elseif now > pending.untilT then
			s.pending = nil
		end
	end
	if Rules.StatDue(DotaTime(), s.statAt, s.hits) then
		s.statAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-ROAM] t=%.0f %s walk-hit-stat hits=%d kills=%d lost=%.1f",
				DotaTime(),
				shortName(bot),
				s.hits,
				s.kills,
				s.lost
			)
		)
	end
end

-- The cheap state for WalkHitRules.SkipWhy.
local function busy(bot)
	return bot:IsChanneling()
		or bot:IsCastingAbility()
		or bot:IsUsingAbility()
		or bot:NumQueuedActions() > 0
		or bot:IsDisarmed()
		or bot:IsHexed()
		or Fu.CanNotUseAction(bot)
end

local function moving(bot)
	-- BOT_ACTION_TYPE_MOVE_TO = 2, MOVE_TO_DIRECTLY = 3 (docs/BOT_API_RUNTIME.md) when a constant is missing.
	local action = bot:GetCurrentActionType()
	if action ~= (BOT_ACTION_TYPE_MOVE_TO or 2) and action ~= (BOT_ACTION_TYPE_MOVE_TO_DIRECTLY or 3) then
		return false
	end
	local target = bot:GetAttackTarget()
	return target == nil or target:IsNull() or not target:IsAlive()
end

local function logSkip(bot, why, mode, unit, detail)
	bot._walkHitSkipAt = bot._walkHitSkipAt or {}
	if DotaTime() < (bot._walkHitSkipAt[why] or -99) then
		return
	end
	bot._walkHitSkipAt[why] = DotaTime() + SKIP_LOG_GAP
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s walk-hit-skip why=%s mode=%s target=%s%s",
			DotaTime(),
			shortName(bot),
			why,
			mode,
			unit:GetUnitName(),
			detail ~= nil and (" " .. detail) or ""
		)
	)
end

local function inTowerRange(towers, loc)
	for _, tower in ipairs(towers) do
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local dx, dy = loc.x - tower:GetLocation().x, loc.y - tower:GetLocation().y
			local reach = Rules.TOWER_RANGE + Rules.TOWER_SLACK
			if dx * dx + dy * dy <= reach * reach then
				return true
			end
		end
	end
	return false
end

-- The defended lane's front allied tower (defend modes), or nil.
local DEFEND_TOWERS = nil
local function defendTower(bot, mode)
	if DEFEND_TOWERS == nil then
		DEFEND_TOWERS = {
			defend_tower_top = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
			defend_tower_mid = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
			defend_tower_bot = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
		}
	end
	for _, id in ipairs(DEFEND_TOWERS[mode] or {}) do
		local tower = GetTower(bot:GetTeam(), id)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			return tower
		end
	end
	return nil
end

-- The defended tower's last HP read per tower name (Rules.TowerHpHit).
local towerHpSeen = {}

-- The trip's deadline (WalkHitRules.MarkSkip / RuneSkip / DefendSkip): a detail string for the skip line, or nil.
local function deadlineWhy(bot, mode, cost)
	local speed = math.max(250, bot:GetCurrentMovementSpeed())
	if mode == "wisdom_shrine" or mode == "lotus_pool" then
		local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
		local interval, loc, dist, stayAfter
		if mode == "wisdom_shrine" then
			interval, stayAfter = MapObj.WisdomInterval(), 8
			loc, dist = MapObj.PickWisdomForBot(bot, (MapObj.GetWisdomShrineLocations()))
		else
			interval, stayAfter = MapObj.LotusInterval(), 6
			loc, dist = MapObj.PickClosestLocation(bot, (MapObj.GetLotusPoolLocations()))
		end
		if loc == nil then
			return nil
		end
		local toNext = MapObj.SecondsToNextMark(interval)
		local travel = dist / speed
		if Rules.MarkSkip(toNext, interval, stayAfter, travel, cost) then
			return string.format("toNext=%.0f travel=%.0f", toNext, travel)
		end
		return nil
	end
	if mode == "rune" then
		if Rules.RuneSkip(DotaTime()) then
			return string.format("rune=%.0f", DotaTime() % Rules.RUNE_INTERVAL)
		end
		return nil
	end
	if string.sub(mode, 1, 13) ~= "defend_tower_" then
		return nil
	end
	local tower = defendTower(bot, mode)
	if tower ~= nil then
		local eta = GetUnitToUnitDistance(bot, tower) / speed
		local key = tower:GetUnitName()
		local seen, hit = Rules.TowerHpHit(towerHpSeen[key], tower:GetHealth(), DotaTime())
		towerHpSeen[key] = seen
		if Rules.DefendSkip(eta, hit) then
			return string.format("eta=%.1f", eta)
		end
	end
	return nil
end

-- #190's shrine / lotus path-fight owns an attack this frame: it stamps bot._pathFightAt (DotaTime) on every order
-- (bot._standFightTarget is never cleared, so it is not a signal). Nil (a build without #190): no path-fight.
local PATH_FIGHT_FRESH = 0.1
local function pathFighting(bot)
	local at = bot._pathFightAt
	return type(at) == "number" and DotaTime() - at <= PATH_FIGHT_FRESH
end

-- ItemUsageThink, every think, right after the last-hit overlay (overlayOrdered: it ordered a hit this frame).
-- Returns true when it ordered (or re-ordered) the attack.
function X.Think(bot, overlayOrdered)
	local now = GameTime()
	sample(bot, now)
	bookkeeping(bot, now)
	if bot._walkHit ~= nil then
		if overlayOrdered or bot._lhOwn ~= nil or pathFighting(bot) then
			finish(bot, "other-hold")
			return false
		end
		if not X.Owns(bot) then
			return false
		end
		-- The mode's Think was held this frame; an item order in the same think may still replace this one.
		bot:Action_AttackUnit(bot._walkHit.unit, true)
		return true
	end
	if overlayOrdered or bot._lhOwn ~= nil then
		return false
	end
	local mode = modeName(bot)
	if not Rules.MODES[mode] then
		return false
	end
	-- The cheapest gates first (this runs every frame for every walking bot): no walk direction, the attack not ready.
	local ux, uy = walkDir(bot)
	if ux == nil then
		return false
	end
	local windup = Rules.Windup(bot:GetAttackPoint(), bot:GetAttackSpeed())
	local ready = Rules.AttackReady(now, bot:GetLastAttackTime(), bot:GetSecondsPerAttack(), windup)
	if not ready then
		return false
	end
	local skip = Rules.SkipWhy({
		mode = mode,
		hold = bot._castHoldUntil ~= nil and DotaTime() < bot._castHoldUntil or pathFighting(bot),
		busy = busy(bot),
		invisible = bot:IsInvisible(),
		moving = moving(bot),
		ready = ready,
		cooldownUntil = bot._walkHitRetryAt,
		now = now,
	})
	if skip ~= nil then
		return false
	end
	local range = bot:GetAttackRange()
	local creeps = bot:GetNearbyLaneCreeps(math.min(1600, range + 150), true) or {}
	if #creeps == 0 then
		return false
	end
	local botLoc = bot:GetLocation()
	local towers = bot:GetNearbyTowers(1600, true) or {}
	if inTowerRange(towers, botLoc) then
		return false
	end
	local units, candidates = {}, {}
	local damage = bot:GetAttackDamage()
	for _, creep in ipairs(creeps) do
		if targetUsable(creep) then
			local loc = creep:GetLocation()
			units[#units + 1] = creep
			candidates[#candidates + 1] = {
				dx = loc.x - botLoc.x,
				dy = loc.y - botLoc.y,
				reach = reachOf(bot, creep),
				hp = creep:GetHealth(),
				hit = creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL),
				tower = inTowerRange(towers, loc),
			}
		end
	end
	local index, turn, kill = Rules.Pick(ux, uy, candidates, range <= Rules.MELEE_RANGE)
	if index == nil then
		return false
	end
	local target = units[index]
	local enemies = Fu.GetNearbyHeroes(bot, Rules.HERO_RADIUS, true, BOT_MODE_NONE) or {}
	for _, enemy in ipairs(enemies) do
		if Fu.IsValid(enemy) then
			logSkip(bot, "hero", mode, target, "enemy=" .. shortName(enemy))
			return false
		end
	end
	local deadline = deadlineWhy(bot, mode, windup + 0.1)
	if deadline ~= nil then
		logSkip(bot, "deadline", mode, target, deadline)
		return false
	end
	bot._walkHit = {
		unit = target,
		name = target:GetUnitName(),
		t = now,
		ownAttack = bot:GetLastAttackTime(),
		cap = Rules.HoldCap(windup),
		mode = mode,
		turn = turn,
		kill = kill,
		hp = target:GetHealth(),
		lh = bot:GetLastHits(),
	}
	bot:Action_AttackUnit(target, true)
	return true
end

return X
