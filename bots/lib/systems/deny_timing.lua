-- Deny timing (#71, game 102; rules in deny_rules.lua). The laning mode picks a deny (X.Pick) and orders it (X.Order);
-- the order arms the per-frame last-hit timing (LastHitTiming.Arm), which then times the deny like a last hit: it
-- predicts the creep's HP when our hit lands (enemy creeps and towers mid-swing, attacks in flight, the enemy tower's
-- next shot), starts the swing early (the creep within 1.5 of our hits), and cancels it at the last look before the
-- attack point when it would not kill. The order stays as before: supports deny first, cores after a last hit.
-- Logs (X.Track, once per attempt when the creep dies):
--   [SHy-LH] deny got|missed|cancelled expect= took= creep-hp= dmg= launch= walk= early= cancels= kind= pos=
--     expect= when our hit was planned to land (s from the order), took= when the creep died (s from the order),
--     launch= s from the order to our first attack (-1: none). "deny got expect=" never contains the last-hit line's
--     "got creep-hp=".
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")

local X = {}

-- An attempt whose creep lives this long after the order is given up without a line (the bot went elsewhere).
local ATTEMPT_MAX_AGE = 4

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- The enemy lane creeps and towers hitting our creep: seconds until it dies to them (our hit not counted,
-- LastHitRules.DeathEta) and their damage per second. LastHitTiming.DeathEta reads our side (for last hits).
function X.DeathEta(bot, creep)
	local dps = 0
	local function add(unit)
		if Fu.IsValid(unit) and unit:GetAttackTarget() == creep then
			local hit = creep:GetActualIncomingDamage(unit:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
			dps = dps + hit / math.max(0.1, unit:GetSecondsPerAttack())
		end
	end
	for _, unit in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		add(unit)
	end
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		add(tower)
	end
	local hp = creep:GetHealth() - Fu.GetCreepAttackProjectileWillRealDamage(creep, 1.0)
	return LastHitRules.DeathEta(hp, dps), dps
end

-- Whether a visible enemy hero stands within its attack range plus DenyRules.HERO_REACH_MARGIN of the creep (it can
-- take it before our walk-in lands). enemies: the bot's visible enemy heroes within 1600.
function X.EnemyHeroNear(enemies, creep)
	for _, enemy in pairs(enemies) do
		if
			Fu.IsValidHero(enemy)
			and GetUnitToUnitDistance(enemy, creep) <= enemy:GetAttackRange() + DenyRules.HERO_REACH_MARGIN
		then
			return true
		end
	end
	return false
end

-- [SHy-LH] deny-skip why=walk-late|harassed|hero-near: a walk-in deny not opened (once per 3 s per bot).
function X.LogSkip(bot, why, creep, expect, death)
	local now = DotaTime()
	if now < (bot._denySkipLogAt or -99) then
		return
	end
	bot._denySkipLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny-skip why=%s creep-hp=%d expect=%.2f death=%.2f dist=%d pos=%d",
			now,
			heroName(bot),
			why,
			creep:GetHealth(),
			expect,
			death,
			GetUnitToUnitDistance(bot, creep),
			Fu.GetPosition(bot)
		)
	)
end

-- The best deny among creeps (allied lane creeps), or nil. damage: the bot's hit (attack damage, Quelling Blade
-- included); attackRange: its attack range. Like the last-hit pick: every creep is classified for the moment our hit
-- would land (turn, walk, wind-up, flight): sure beats early, then the creep's value less a walk-in penalty, then the
-- hit that lands first (LastHitRules.PickScore). A walk-in that lands less than 0.3 s before the creep dies, by a bot
-- an enemy hero hit in the last 2 s, or to a creep next to an enemy hero is left out (DenyRules.WalkInSkip). Before:
-- only creeps already within one hit, in range first, by value. The pick is kept on bot._denyPick for X.Order.
function X.Pick(bot, creeps, damage, attackRange)
	damage = damage - 3
	local allowEarly = LastHitTiming.EarlyAllowed(bot)
	-- Read on the first walk-in only.
	local harassed, enemies = false, nil
	local best = nil
	for _, creep in pairs(creeps or {}) do
		if
			Fu.IsValid(creep)
			and Fu.GetHP(creep) < DenyRules.DENY_HP
			and Fu.CanBeAttacked(creep)
			and Fu.IsDeniableLaneCreep(creep)
		then
			local delay = Fu.GetAttackProDelayTime(bot, creep)
			local predictedHp, ourHit, incomingKills =
				LastHitTiming.Predict(creep, damage, delay, LastHitTiming.TowerShotBefore(bot, creep, delay))
			local death, dps = X.DeathEta(bot, creep)
			local class = DenyRules.Classify(predictedHp, ourHit, incomingKills, allowEarly, dps)
			local walk = GetUnitToUnitDistance(bot, creep) > attackRange
			-- A walk-in that lands too close to the creep's death, under hero harass, or next to an enemy hero
			-- (DenyRules.WalkInSkip, game 103): not opened ([SHy-LH] deny-skip).
			if class ~= nil and walk then
				if enemies == nil then
					harassed = bot:WasRecentlyDamagedByAnyHero(DenyRules.HARASS_SECONDS)
					enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
				end
				local why = DenyRules.WalkInSkip(delay, death, harassed, X.EnemyHeroNear(enemies, creep))
				if why ~= nil then
					class = nil
					X.LogSkip(bot, why, creep, delay, death)
				end
			end
			-- A creep the timing dropped under creep aggro after repeated cancels (#223's LastHitTiming.Dropped, read
			-- only when that function exists): a sure deny only, as for last hits.
			if class == "early" and LastHitTiming.Dropped ~= nil and LastHitTiming.Dropped(bot, creep) then
				class = nil
			end
			if class ~= nil then
				local kind = LastHitRules.CreepKind(creep:GetUnitName())
				local score = LastHitRules.PickScore(kind, class == "sure", walk)
				if best == nil or LastHitRules.BetterPick(score, delay, best.score, best.delay) then
					best = {
						creep = creep,
						damage = damage,
						delay = delay,
						score = score,
						kind = kind,
						early = class == "early",
						allowEarly = allowEarly,
					}
				end
			end
		end
	end
	bot._denyPick = best
	return best ~= nil and best.creep or nil
end

-- The first order on a creep starts the attempt X.Track ends.
local function noteAttempt(bot, creep, pick, walk)
	local attempt = bot._denyAttempt
	if attempt ~= nil and attempt.creep == creep then
		return
	end
	bot._denyAttempt = {
		creep = creep,
		at = DotaTime(),
		orderAt = GameTime(),
		hp = creep:GetHealth(),
		damage = pick ~= nil and pick.damage or bot:GetAttackDamage() - 3,
		delay = pick ~= nil and pick.delay or Fu.GetAttackProDelayTime(bot, creep),
		denies = bot:GetDenies(),
		walk = walk,
		early = pick ~= nil and pick.early or false,
		kind = pick ~= nil and pick.kind or LastHitRules.CreepKind(creep:GetUnitName()),
		cancels = 0,
	}
end

-- The laning Think denies creep (X.Pick's pick, or another allied creep). Arms the per-frame timing and gives the
-- order the timing does not give itself, as the last-hit order does:
--   the timing already owns it (wind-up watched, holding after a cancel, attack ordered): re-arm, no order;
--   out of range: walk in (the timing attacks once the hit is sure, or early once in range);
--   an early start this hero's wind-up is too short to check (LastHitRules.CanTimeWindup): stand, the timing attacks
--   when the hit is sure;
--   else: attack now.
function X.Order(bot, creep, attackRange)
	local pick = bot._denyPick
	if pick ~= nil and pick.creep ~= creep then
		pick = nil
	end
	local info = {
		damage = pick ~= nil and pick.damage or bot:GetAttackDamage() - 3,
		allowEarly = pick ~= nil and pick.allowEarly or false,
		walk = false,
	}
	local distance = GetUnitToUnitDistance(bot, creep)
	noteAttempt(bot, creep, pick, distance > attackRange)
	if LastHitTiming.Holding(bot, creep) then
		LastHitTiming.Arm(bot, creep, info)
		return
	end
	if distance > attackRange then
		info.walk = true
		LastHitTiming.Arm(bot, creep, info)
		bot:Action_MoveDirectly(
			Fu.GetXUnitsTowardsLocation2(
				creep:GetLocation(),
				bot:GetLocation(),
				attackRange - creep:GetBoundingRadius()
			)
		)
		return
	end
	if
		pick ~= nil
		and pick.early
		and not LastHitRules.CanTimeWindup(
			bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed()),
			LastHitTiming.FrameGap(bot)
		)
	then
		info.walk = true
		LastHitTiming.Arm(bot, creep, info)
		return
	end
	LastHitTiming.Arm(bot, creep, info)
	bot:SetTarget(creep)
	bot:Action_AttackUnit(creep, true)
end

-- From the laning mode's GetDesire and Think: ends the deny attempt when its creep died ([SHy-LH] deny ...).
function X.Track(bot)
	local attempt = bot._denyAttempt
	if attempt == nil then
		return
	end
	local now = DotaTime()
	local lastLook = attempt.lookAt or now
	attempt.lookAt = now
	local creep = attempt.creep
	local dead = creep == nil or creep:IsNull() or not creep:IsAlive()
	local st = bot._lhTiming
	if st ~= nil and st.creep == creep then
		attempt.cancels = math.max(attempt.cancels, st.cancels or 0)
	end
	if attempt.deadAt == nil and attempt.launchAt == nil then
		local lastAttack = bot:GetLastAttackTime()
		if lastAttack ~= nil and lastAttack >= attempt.orderAt then
			attempt.launchAt = lastAttack
		end
	end
	if not dead then
		if now - attempt.at > ATTEMPT_MAX_AGE then
			bot._denyAttempt = nil
		end
		return
	end
	if attempt.deadAt == nil then
		-- Not looked at for a while (dead bot, another mode): when the creep died is unknown, no line.
		if now - attempt.at > ATTEMPT_MAX_AGE or now - lastLook > 1 then
			bot._denyAttempt = nil
			return
		end
		attempt.deadAt = now
	end
	-- The deny count can update a moment after the death.
	if now - attempt.deadAt < 0.3 then
		return
	end
	bot._denyAttempt = nil
	local result = DenyRules.Result(bot:GetDenies() > attempt.denies, attempt.cancels)
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny %s expect=%.2f took=%.2f creep-hp=%d dmg=%d launch=%.2f walk=%d early=%s cancels=%d kind=%s pos=%d",
			now,
			heroName(bot),
			result,
			attempt.delay,
			attempt.deadAt - attempt.at,
			attempt.hp,
			attempt.damage,
			attempt.launchAt ~= nil and attempt.launchAt - attempt.orderAt or -1,
			attempt.walk and 1 or 0,
			attempt.early and "yes" or "no",
			attempt.cancels,
			attempt.kind,
			Fu.GetPosition(bot)
		)
	)
end

return X
