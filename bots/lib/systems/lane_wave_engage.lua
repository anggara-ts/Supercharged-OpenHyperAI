-- Laning: engage an enemy laner when our wave has won (#71, maintainer game 103: "when laning, can bot engage when ally
-- creeps won the wave and many remaining near enemy heroes?"). Before, the laning harass only hit a hero already in
-- attack range, and nothing walked in because our creeps had killed theirs.
-- The API side only; the gates are LaneHarassRules.WaveWonBlock / EngageBlock / EngageStop (lane_harass_rules.lua,
-- tests/test_lane_harass_rules.lua). The laning Think calls X.Think after its last hit, deny and tower-punish orders,
-- so a pending last hit always goes first; GetDesire calls X.Watch, which ends an engage the laning Think no longer
-- runs (another mode took over, or the last hits kept it busy past the time limit).
-- [SHy-HARASS] engage why=wave-won allyCreeps= enemyCreeps= target= hp= targetHp= dist= allies= enemies= targetCreeps=
--   once per start; enemyCreeps= within 800 of the bot (the start gate), targetCreeps= within 800 of the target (the
--   wave stop's start count, game 105 fix)
-- [SHy-HARASS] engage-end why= target= dur= hp= targetHp= traded= hit= hits= enemyCreeps= start= low= ownCreeps= src=
--   once per end
--   enemyCreeps= the enemy lane creeps within 800 of the target at the last look, start= at the start, low= the
--   fewest since (why=wave: enemyCreeps - low reached LaneHarassRules.ENGAGE_WAVE_RISE)
--   ownCreeps= our lane creeps within 700 of the target or of the bot at the last look (why=creeps: under 2, after our
--   first attack on him or 2 s; game 106 fix), src= where they stood: target / bot / split / none (- before a look)
--   traded= the target's HP ratio lost (from his last seen HP; all of it when he died) minus ours (above 0: we won the
--   trade); hits= our attacks released on the target (GetAttackTarget() was him), hit= yes when 1 or more.
--   why=attack: the attack mode took over (a duel-take); a hand-off, not an engage that failed, so traded= there is
--   only the start of a longer fight.
-- [SHy-HARASS] engage-skip why= target= allyCreeps= enemyCreeps= hp=
--   our wave won next to a hero but a gate stopped the engage; every 10s at most
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LaneHarassRules = require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")

local X = {}

-- Enemy lane creeps are counted within this of the bot (the laning mode's enemyLaneCreeps radius), heroes within 1600
-- (its nearbyEnemies radius).
local ENEMY_CREEP_RADIUS = 800
local HERO_RADIUS = 1600
-- A hero this close to one of our towers counts as under it (the tower's attack range plus this margin).
local OWN_TOWER_MARGIN = 100
local SKIP_LOG_GAP = 10

local function shortName(unit)
	return (string.gsub(unit:GetUnitName() or "-", "npc_dota_hero_", ""))
end

local function countNear(units, unit, radius)
	local count = 0
	for _, other in pairs(units or {}) do
		if Fu.IsValid(other) and GetUnitToUnitDistance(other, unit) <= radius then
			count = count + 1
		end
	end
	return count
end

-- Enemy lane creeps around the engage target (the wave stop, game 105 fix). The laning mode's list reaches only 800
-- from the bot and the target can stand 1300 away, so this reads its own 1600 list.
local function enemyCreepsNearTarget(bot, target)
	return countNear(bot:GetNearbyLaneCreeps(1600, true), target, LaneHarassRules.ENGAGE_WAVE_RADIUS)
end

-- Our lane creeps that keep a running engage going (game 106 fix): within ENGAGE_CREEP_RADIUS of the target or of the
-- bot, each creep once. Before, only those by the target counted, so his step back out of their reach ended it. Returns
-- that count and src= (LaneHarassRules.EngageCreepSource: which side holds it).
local function ownCreepsForStop(allyLaneCreeps, bot, target)
	local radius = LaneHarassRules.ENGAGE_CREEP_RADIUS
	local nearTarget, nearBot, either = 0, 0, 0
	for _, creep in pairs(allyLaneCreeps or {}) do
		if Fu.IsValid(creep) then
			local byTarget = GetUnitToUnitDistance(creep, target) <= radius
			local byBot = GetUnitToUnitDistance(creep, bot) <= radius
			if byTarget then
				nearTarget = nearTarget + 1
			end
			if byBot then
				nearBot = nearBot + 1
			end
			if byTarget or byBot then
				either = either + 1
			end
		end
	end
	return either, LaneHarassRules.EngageCreepSource(nearTarget, nearBot, either)
end

local function realEnemies(nearbyEnemies)
	local count = 0
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			count = count + 1
		end
	end
	return count
end

local function underOurTower(bot, hero)
	for _, tower in pairs(bot:GetNearbyTowers(1600, false) or {}) do
		if
			Fu.IsValidBuilding(tower)
			and GetUnitToUnitDistance(hero, tower) <= (tower:GetAttackRange() or 700) + OWN_TOWER_MARGIN
		then
			return true
		end
	end
	return false
end

-- Counts an attack the bot released on the engage target. GetLastAttackTime() moves at the release (game 104
-- lat-probe: ratio 1.02-1.12 for every ranged hero, #72), so a new value read while GetAttackTarget() is the target
-- is one hit on him; a creep the bot hit during the engage does not count. Called every frame (Watch runs in
-- GetDesire).
local function noteHit(bot, engage)
	local lastAttack = bot:GetLastAttackTime()
	if lastAttack ~= nil and lastAttack > engage.lastAttack then
		engage.lastAttack = lastAttack
		if engage.target ~= nil and bot:GetAttackTarget() == engage.target then
			engage.hits = engage.hits + 1
		end
	end
end

-- One engage ends: the line with its effect, and the cooldown before the next.
local function finish(bot, why)
	local engage = bot._waveEngage
	if engage ~= nil then
		noteHit(bot, engage)
	end
	bot._waveEngage = nil
	-- The 10s cap is only a re-check: an engage that is still good may start again at once.
	bot._waveEngageNextAt = DotaTime() + (why == "time" and 0 or LaneHarassRules.ENGAGE_COOLDOWN)
	if engage == nil then
		return
	end
	-- The target's HP as last seen (an enemy handle reads null out of vision while he lives), 0 once he died.
	local target = engage.target
	local targetHp = engage.targetHpLast
	if target ~= nil and not target:IsNull() and not target:IsAlive() then
		targetHp = 0
	end
	local hp = Fu.GetHP(bot)
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s engage-end why=%s target=%s dur=%.1f hp=%.2f targetHp=%.2f traded=%.2f hit=%s hits=%d enemyCreeps=%d start=%d low=%d ownCreeps=%d src=%s",
			DotaTime(),
			shortName(bot),
			why,
			engage.targetName,
			DotaTime() - engage.at,
			hp,
			targetHp,
			(engage.targetHp0 - targetHp) - (engage.hp0 - hp),
			engage.hits > 0 and "yes" or "no",
			engage.hits,
			engage.targetCreepsNow or -1,
			engage.targetCreepsStart or -1,
			engage.targetCreepsLow or -1,
			engage.ownCreeps or -1,
			engage.ownCreepsSrc or "-"
		)
	)
end

-- The laning Think's step: true when it ordered the attack (the Think returns). safeToHarass is the harass's own
-- SafeToHarassHero (enemy T1 and, once #284 merges, deep-tower reach).
function X.Think(bot, allyLaneCreeps, enemyLaneCreeps, nearbyEnemies, attackRange, safeToHarass)
	local now = DotaTime()
	local enemyCreeps = countNear(enemyLaneCreeps, bot, ENEMY_CREEP_RADIUS)
	local allies = #Fu.GetAlliesNearLoc(bot:GetLocation(), HERO_RADIUS)
	local enemies = realEnemies(nearbyEnemies)
	local engage = bot._waveEngage
	if engage ~= nil then
		noteHit(bot, engage)
		local target = engage.target
		local targetOk = Fu.IsValidHero(target) and Fu.CanBeAttacked(target)
		-- The wave stop counts around the target, against the fewest seen since the start (game 105 fix).
		if targetOk then
			engage.targetCreepsNow = enemyCreepsNearTarget(bot, target)
			engage.targetCreepsLow = math.min(engage.targetCreepsLow, engage.targetCreepsNow)
			engage.ownCreeps, engage.ownCreepsSrc = ownCreepsForStop(allyLaneCreeps, bot, target)
		end
		local why = LaneHarassRules.EngageStop({
			targetOk = targetOk,
			hp = Fu.GetHP(bot),
			allyCreeps = targetOk and engage.ownCreeps or 0,
			hits = engage.hits,
			enemyCreeps = engage.targetCreepsNow,
			enemyCreepsLow = engage.targetCreepsLow,
			enemies = enemies,
			allies = allies,
			safeTarget = targetOk and safeToHarass(target),
			walk = targetOk and math.max(0, GetUnitToUnitDistance(bot, target) - attackRange) or 0,
			elapsed = now - engage.at,
		})
		if why ~= nil then
			finish(bot, why)
			return false
		end
		engage.targetHpLast = Fu.GetHP(target)
		bot:Action_AttackUnit(target, true)
		return true
	end
	local best, bestState, skipWhy, skipTarget, skipState = nil, nil, nil, nil, nil
	local timedHit = Fu.IsValid(LastHitTiming.TimedHit(bot))
	local cooldownReady = now >= (bot._waveEngageNextAt or -999)
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and Fu.CanBeAttacked(enemyHero) then
			local allyCreeps = countNear(allyLaneCreeps, enemyHero, LaneHarassRules.ENGAGE_CREEP_RADIUS)
			-- The wave part first: the tower reads below only for a hero our wave has won next to.
			if LaneHarassRules.WaveWonBlock(now, allyCreeps, enemyCreeps) == nil then
				local state = {
					time = now,
					allyCreeps = allyCreeps,
					enemyCreeps = enemyCreeps,
					hp = Fu.GetHP(bot),
					enemies = enemies,
					allies = allies,
					safeTarget = safeToHarass(enemyHero),
					underOurTower = underOurTower(bot, enemyHero),
					walk = math.max(0, GetUnitToUnitDistance(bot, enemyHero) - attackRange),
					timedHit = timedHit,
					cooldownReady = cooldownReady,
				}
				local why = LaneHarassRules.EngageBlock(state)
				if why == nil then
					-- The most hurt one.
					if best == nil or Fu.GetHP(enemyHero) < Fu.GetHP(best) then
						best, bestState = enemyHero, state
					end
				elseif skipWhy == nil then
					skipWhy, skipTarget, skipState = why, enemyHero, state
				end
			end
		end
	end
	if best == nil then
		if skipWhy ~= nil and skipWhy ~= "cooldown" and now >= (bot._waveEngageSkipLogAt or -999) then
			bot._waveEngageSkipLogAt = now + SKIP_LOG_GAP
			print(
				string.format(
					"[SHy-HARASS] t=%.0f %s engage-skip why=%s target=%s allyCreeps=%d enemyCreeps=%d hp=%.2f",
					now,
					shortName(bot),
					skipWhy,
					shortName(skipTarget),
					skipState.allyCreeps,
					skipState.enemyCreeps,
					skipState.hp
				)
			)
		end
		return false
	end
	local targetCreeps = enemyCreepsNearTarget(bot, best)
	bot._waveEngage = {
		target = best,
		targetName = shortName(best),
		at = now,
		-- Attacks released before the engage (a creep hit) do not count.
		lastAttack = bot:GetLastAttackTime() or 0,
		hits = 0,
		hp0 = bestState.hp,
		targetHp0 = Fu.GetHP(best),
		targetHpLast = Fu.GetHP(best),
		targetCreepsStart = targetCreeps,
		targetCreepsLow = targetCreeps,
		targetCreepsNow = targetCreeps,
	}
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s engage why=wave-won allyCreeps=%d enemyCreeps=%d target=%s hp=%.2f targetHp=%.2f dist=%d allies=%d enemies=%d targetCreeps=%d",
			now,
			shortName(bot),
			bestState.allyCreeps,
			bestState.enemyCreeps,
			shortName(best),
			bestState.hp,
			Fu.GetHP(best),
			GetUnitToUnitDistance(bot, best),
			bestState.allies,
			bestState.enemies,
			targetCreeps
		)
	)
	bot:Action_AttackUnit(best, true)
	return true
end

-- From GetDesire (every mode): an engage the laning Think no longer runs ends here, with why=attack when the attack
-- mode took over (a duel-take: the fight goes on there), why=mode when another mode is active, why=time past the time
-- limit (last hits kept the Think busy), why=target when the target is gone.
function X.Watch(bot)
	local engage = bot._waveEngage
	if engage == nil then
		return
	end
	noteHit(bot, engage)
	local mode = bot:GetActiveMode()
	if mode ~= BOT_MODE_LANING then
		finish(bot, mode == BOT_MODE_ATTACK and "attack" or "mode")
	elseif DotaTime() - engage.at > LaneHarassRules.ENGAGE_MAX_TIME + 1 then
		finish(bot, "time")
	elseif not Fu.IsValidHero(engage.target) then
		finish(bot, "target")
	end
end

return X
