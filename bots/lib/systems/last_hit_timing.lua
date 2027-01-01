-- Last-hit timing every frame (#71, game 063: 105 got / 103 missed; 71 misses had no attack launched before the creep
-- died, 58 of them on a walk-in). The laning mode's Think runs only about 3 times a second (game 063 [SHy-PERF]: mode
-- GetDesire ~32 calls per 10s, ItemUsageThink 300), so its hit orders can be up to ~0.3s late. The laning Think still
-- picks the creep and walks in (Arm); this module, called every frame from ability_item_usage_generic.lua's
-- ItemUsageThink, then:
--   walk / hold  attacks on the frame the hit becomes sure (or early, see below) instead of at the next mode think;
--   wind-up      re-predicts the creep's HP at the moment our hit lands (attacks in flight, creeps and towers mid-swing,
--                our tower's next shot), lets the hit go when it kills, and cancels a hit that started early (the
--                creep was within 1.5 of our hits) and would not kill, just before the attack point; then holds and
--                attacks again at the right moment. Never cancels a hit that was sure when its wind-up started, a
--                deny or a harass hit (those never arm this), except to yield the creep to an ally winding up on it
--                (LastHitRules.WindupYield, [SHy-LH] yield ... at=windup) or, for a backup, to its core.
-- Under creep aggro (game 102, #223) a creep whose swing was cancelled LastHitRules.CANCEL_DROP times is dropped: the
-- timing lets it go and the pick takes it again only as a sure hit (X.Dropped, [SHy-LH] cancel-drop why=aggro).
-- The pure decisions are in last_hit_rules.lua. Logs: [SHy-LH] release / cancel / cancel-result and the per-minute
-- [SHy-LH] minute summary. Other per-frame code (kiting #72, team roam's overlay #165) can ask X.IsTiming(bot) to keep
-- its hands off while a last hit is being timed.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")
local HpTimeline = require(GetScriptDirectory() .. "/lib/systems/hp_timeline")

local X = {}

local ATTACK_ACTIVITY = 1503
-- A state not re-armed by the laning Think for this long is stale (the Think runs ~3 times a second).
local ARM_MAX_AGE = 1.0
local LOG_EVERY = 3

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- Seconds between frames of this bot's ItemUsageThink (smoothed), 0.02..0.4.
local function noteFrame(bot, now)
	local last = bot._lhtFrameAt
	bot._lhtFrameAt = now
	if last ~= nil and now > last and now - last < 1 then
		bot._lhtGap = (bot._lhtGap or 0.05) * 0.8 + (now - last) * 0.2
	end
end
function X.FrameGap(bot)
	return math.min(0.4, math.max(0.02, bot._lhtGap or 0.1))
end

local function isRangedAttacker(bot)
	return bot:GetAttackRange() > 320 or bot:GetUnitName() == "npc_dota_hero_templar_assassin"
end

-- Projectile flight from bot to creep (0 for melee), as Fu.GetAttackProDelayTime counts it.
function X.TravelTime(bot, creep)
	if not isRangedAttacker(bot) then
		return 0
	end
	local offset = bot:GetPrimaryAttribute() == ATTRIBUTE_INTELLECT and 59 or 39
	local distance = math.min(GetUnitToUnitDistance(bot, creep) - offset, bot:GetAttackRange())
	return math.max(0, distance) / math.max(1, bot:GetAttackProjectileSpeed())
end

-- Our tower's shots on a creep (#71, game 045): when an allied tower is attacking this creep, the damage of its shots
-- that land before our hit (hitDelay seconds from now), else 0. On a deny (our own creep, #71 game 102,
-- deny_timing.lua) the enemy tower's shots. Every shot in the window since game 183 (LastHitRules.TowerShotsBefore),
-- before only the next one.
function X.TowerShotBefore(bot, creep, hitDelay)
	-- An unreachable hit (delay inf, game 046: a melee bot far from the creep) has no timing to plan.
	if hitDelay == nil or hitDelay ~= hitDelay or hitDelay > 3 then
		return 0
	end
	for _, tower in pairs(bot:GetNearbyTowers(1000, creep:GetTeam() == bot:GetTeam()) or {}) do
		if Fu.IsValidBuilding(tower) and tower:GetAttackTarget() == creep then
			local now = GameTime()
			local spa = tower:GetSecondsPerAttack()
			local nextShot = math.max(now, tower:GetLastAttackTime() + spa)
			local travel = GetUnitToUnitDistance(tower, creep) / math.max(1, tower:GetAttackProjectileSpeed())
			local shots = Rules.TowerShotsBefore(nextShot + travel - now, spa, hitDelay)
			if shots > 0 then
				return shots * creep:GetActualIncomingDamage(tower:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
			end
		end
	end
	return 0
end

-- Allied heroes (bot or human; not bot, not exclude) winding up on creep now (#71, maintainer 2026-11-23,
-- LastHitRules.SwingRemaining): a list of { ally, eta (seconds until the hit lands: rest of the wind-up + flight),
-- damage (GetAttackDamage, the average, after armour: crits and Quelling Blade not counted), cycle, since }. Team
-- slots 1-5 cover humans; illusions are not team members. Game 074's [SHy-HUMAN] state lines read GetAttackTarget,
-- GetAnimActivity and GetAnimCycle on a human hero; GetLastAttackTime on one is unverified (a non-number or wrong
-- value only drops the backswing test).
function X.AllySwings(bot, creep, exclude)
	local list = {}
	local now = GameTime()
	for slot = 1, 5 do
		local ally = GetTeamMember(slot)
		if
			ally ~= nil
			and ally ~= bot
			and ally ~= exclude
			and Fu.IsValidHero(ally)
			and ally:GetAttackTarget() == creep
			and ally:GetAnimActivity() == ATTACK_ACTIVITY
			and GetUnitToUnitDistance(ally, creep) <= Rules.ALLY_SWING_RANGE
		then
			local lastAttack = ally:GetLastAttackTime()
			local since = type(lastAttack) == "number" and now - lastAttack or nil
			local cycle = ally:GetAnimCycle()
			local remaining = Rules.SwingRemaining(
				ally:GetAttackPoint(),
				ally:GetAttackSpeed(),
				cycle,
				since,
				ally:GetSecondsPerAttack()
			)
			if remaining ~= nil then
				list[#list + 1] = {
					ally = ally,
					eta = remaining + X.TravelTime(ally, creep),
					damage = creep:GetActualIncomingDamage(ally:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL),
					cycle = cycle,
					since = since,
				}
			end
		end
	end
	return list
end

-- The creep's HP when our hit lands in delay seconds: predictedHp, ourHit (our damage on it after armour),
-- incomingKills (the other hits alone kill it first), swingKill (the allied swing that made incomingKills true, or
-- nil), swings (X.AllySwings: every allied hero winding up on it, also those landing after ours). Same sums as
-- Fu.WillKillTarget, with the tower shot as a hit that lands first and the allied heroes' swings landing before ours
-- (exclude: a hero left out, e.g. the core whose own hit BackupFacts adds). pickPos: at the pick, the bot's position;
-- wind-ups of allies with a higher position number are not counted (LastHitRules.PickCountsSwing, #309), and the 6th
-- value is the first such swing that would have killed it first (the old yield, logged as yield-skip), else nil.
function X.Predict(creep, damage, delay, towerShot, exclude, pickPos)
	towerShot = towerShot or 0
	local effectiveHealth = creep:GetHealth() + creep:GetHealthRegen() * delay + 0.8
	local incoming = Fu.GetTotalAttackWillRealDamage(creep, delay)
	local ourHit = creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL)
	local swings = X.AllySwings(GetBot(), creep, exclude)
	local counted, skipped = swings, false
	if pickPos ~= nil and #swings > 0 then
		counted = {}
		for _, swing in ipairs(swings) do
			if Rules.PickCountsSwing(pickPos, Fu.GetPosition(swing.ally)) then
				counted[#counted + 1] = swing
			else
				skipped = true
			end
		end
	end
	local swingDamage, firstSwing = Rules.SwingDamage(counted, delay)
	local othersKill, bySwing = Rules.OthersKill(effectiveHealth, incoming, swingDamage)
	local towerKills = towerShot > 0 and towerShot >= creep:GetHealth()
	local swingKill = bySwing and not towerKills and firstSwing or nil
	local skippedKill = nil
	if skipped and not othersKill and not towerKills then
		local allDamage, allFirst = Rules.SwingDamage(swings, delay)
		if Rules.OthersKill(effectiveHealth, incoming, allDamage) then
			skippedKill = allFirst
		end
	end
	return effectiveHealth - incoming - swingDamage - towerShot,
		ourHit,
		othersKill or towerKills,
		swingKill,
		swings,
		skippedKill
end

-- [SHy-LH] yield: once per creep, reason and stage (at = "pick": no swing of ours started; "windup": our swing is
-- stopped for the ally), at most every second per bot and stage.
-- what: "yield" (default) or "yield-skip" (#309: the pick no longer yields to a higher position's swing).
local function logYield(bot, creep, why, swing, myDelay, at, what)
	at = at or "pick"
	what = what or "yield"
	local key = what == "yield" and at or at .. "-skip"
	bot._lhtYieldSeen = bot._lhtYieldSeen or {}
	bot._lhtYieldLogAt = bot._lhtYieldLogAt or {}
	local seen = bot._lhtYieldSeen[key]
	if seen ~= nil and seen.creep == creep and seen.why == why then
		return
	end
	if DotaTime() < (bot._lhtYieldLogAt[key] or -99) then
		return
	end
	bot._lhtYieldSeen[key] = { creep = creep, why = why }
	bot._lhtYieldLogAt[key] = DotaTime() + 1
	local ally = swing.ally
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s %s why=%s at=%s ally=%s human=%d pos=%d creep-hp=%d allyHit=%.0f allyEta=%.2f myEta=%.2f cycle=%.2f since=%.2f",
			DotaTime(),
			heroName(bot),
			what,
			why,
			at,
			heroName(ally),
			ally:IsBot() and 0 or 1,
			Fu.GetPosition(ally),
			creep:GetHealth(),
			swing.damage,
			swing.eta,
			myDelay,
			swing.cycle,
			swing.since ~= nil and math.min(99, swing.since) or -1
		)
	)
end

-- Our own swing on creep is winding up or its release is decided (the wind-up watch owns it then).
local function ownSwing(bot, creep)
	local st = bot._lhTiming
	return st ~= nil and st.creep == creep and (st.phase == "windup" or st.phase == "decided")
end

-- An allied core (position 1-3, bot or human) winding up on creep: the swing, else nil.
local function coreSwing(bot, creep)
	for _, swing in ipairs(X.AllySwings(bot, creep)) do
		if Fu.GetPosition(swing.ally) <= 3 then
			return swing
		end
	end
	return nil
end

-- Yield a creep to an ally's swing (LastHitRules.YieldReason): returns class, or nil when the bot leaves the creep to
-- the ally (logged [SHy-LH] yield why=ally-swing / core-swing). class: Classify's result for our hit; swingKill:
-- X.Predict's 4th value; myDelay: when our hit would land. Re-checked at every pick and frame: a human may cancel.
-- skippedKill: X.Predict's 6th value (a higher position's swing the pick no longer yields to): logged, class kept.
function X.Yield(bot, creep, class, swingKill, myDelay, skippedKill)
	if skippedKill ~= nil and swingKill == nil and class ~= nil then
		logYield(bot, creep, "support-swing", skippedKill, myDelay, "pick", "yield-skip")
	end
	local support = Fu.GetPosition(bot) >= 4
	local own = ownSwing(bot, creep)
	-- The ally scan only where it can decide something.
	local core = swingKill == nil and class ~= nil and support and not own and coreSwing(bot, creep) or nil
	local why = Rules.YieldReason({
		class = class,
		swingKill = swingKill ~= nil,
		support = support,
		coreSwing = core ~= nil,
		ownSwing = own,
	})
	if why == nil then
		return class
	end
	logYield(bot, creep, why, swingKill or core, myDelay)
	return nil
end

-- Our own swing winds up on creep (or its release is decided) while allied heroes wind up on it too (swings:
-- X.Predict's 5th value; swingKill its 4th; myDelay: when our hit lands): the ally the bot stops its swing for
-- (LastHitRules.WindupYield: a lower position number only), and why, else nil. No scan of its own: the swings are the
-- ones the prediction read.
local function windupYield(bot, swings, swingKill, myDelay)
	if swings == nil or #swings == 0 then
		return nil, nil
	end
	local myPos = Fu.GetPosition(bot)
	local why, yieldTo = nil, nil
	for _, swing in ipairs(swings) do
		local reason = Rules.WindupYield(myPos, Fu.GetPosition(swing.ally), swingKill ~= nil and swing.eta < myDelay)
		if reason == "ally-swing" then
			return reason, swing
		end
		if reason ~= nil and why == nil then
			why, yieldTo = reason, swing
		end
	end
	return why, yieldTo
end

-- A backup hit (the support behind its core): the core-swing yield before BackupDecision may say go. True when the
-- bot leaves the creep now (logged).
function X.YieldBackup(bot, creep, myDelay)
	return X.Yield(bot, creep, "backup", nil, myDelay) == nil
end

-- Seconds until an enemy lane creep dies to our lane creeps and towers hitting it, our own hit not counted
-- (LastHitRules.DeathEta), and that damage per second. Heroes are left out: their hits on lane creeps come and go (a
-- support's backup hit, a core's last hit), the creeps and towers keep swinging.
function X.DeathEta(bot, creep)
	local dps = 0
	local function add(unit)
		if Fu.IsValid(unit) and unit:GetAttackTarget() == creep then
			local hit = creep:GetActualIncomingDamage(unit:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
			dps = dps + hit / math.max(0.1, unit:GetSecondsPerAttack())
		end
	end
	for _, unit in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		add(unit)
	end
	for _, tower in pairs(bot:GetNearbyTowers(1600, false) or {}) do
		add(tower)
	end
	local hp = creep:GetHealth() - Fu.GetCreepAttackProjectileWillRealDamage(creep, 1.0)
	return Rules.DeathEta(hp, dps), dps
end

-- The core's hit on creep: pending (attacking it and not in the previous attack's backswing / cooldown, so a hit is
-- still to come) and cooling (in the backswing / cooldown: its last hit already went out).
local function coreHitState(core, creep)
	local point = core:GetAttackPoint() / math.max(0.1, core:GetAttackSpeed())
	local cooling = GameTime() - core:GetLastAttackTime() < core:GetSecondsPerAttack() - point - 0.05
	return core:GetAttackTarget() == creep and not cooling, cooling
end

-- The core's own hold on a unit: team roam's overlay (core._lhOwn, #171) or its last-hit timing (core._lhTiming: a
-- walk-in, an attack it ordered, a wind-up, a hold after a cancel, a decided release). "same" when it is this creep,
-- "other" when another unit, nil when none (a human core has neither). The overlay clears _lhTiming while it owns a
-- hit, so both are read.
local CORE_HOLD_PHASES = { walk = true, attack = true, windup = true, hold = true, decided = true }
local function coreHold(core, creep)
	local own = core._lhOwn
	if own ~= nil and own.unit ~= nil then
		return own.unit == creep and "same" or "other"
	end
	local st = core._lhTiming
	if st ~= nil and CORE_HOLD_PHASES[st.phase] and st.creep ~= nil then
		return st.creep == creep and "same" or "other"
	end
	return nil
end

-- The core's hit already on its way to creep (#71, game 087 t=318): its attack projectile in flight, or its swing
-- winding up on it (LastHitRules.SwingRemaining, plus the flight). Seconds until the first of them lands, or nil. A
-- projectile's eta is distance / speed, the window Fu.GetCreepAttackProjectileWillRealDamage does not count it in yet
-- (it needs speed * window * 0.95 > distance * 1.02), so X.Predict at that eta leaves the core's own hit out.
local function coreHitOnWay(core, creep)
	local eta = nil
	local speed = math.max(1, core:GetAttackProjectileSpeed())
	for _, projectile in pairs(creep:GetIncomingTrackingProjectiles() or {}) do
		if projectile.is_attack and projectile.caster == core and projectile.location ~= nil then
			local flight = GetUnitToLocationDistance(creep, projectile.location) / speed
			if eta == nil or flight < eta then
				eta = flight
			end
		end
	end
	if core:GetAttackTarget() == creep and core:GetAnimActivity() == ATTACK_ACTIVITY then
		local lastAttack = core:GetLastAttackTime()
		local remaining = Rules.SwingRemaining(
			core:GetAttackPoint(),
			core:GetAttackSpeed(),
			core:GetAnimCycle(),
			type(lastAttack) == "number" and GameTime() - lastAttack or nil,
			core:GetSecondsPerAttack()
		)
		if remaining ~= nil then
			local swingEta = remaining + X.TravelTime(core, creep)
			if eta == nil or swingEta < eta then
				eta = swingEta
			end
		end
	end
	return eta
end

-- A support's backup hit behind its core (#71, games 064 / 065). Returns the facts for LastHitRules.BackupDecision /
-- BackupCoreNext, with coreEta / myDelay / deathEta for the log. myDelay: our hit's landing (default: an attack
-- started now; the wind-up passes the rest of the swing). The core's pending hit counts as landing first when it
-- lands before ours; its projectile in flight is already in Fu.GetTotalAttackWillRealDamage. coreEta
-- (Fu.GetAttackProDelayTime) counts the core's walk, turn and attack cooldown. The core is left out of X.Predict's
-- allied swings (exclude) in both predictions: its pending hit is the term below, and its own hit is not "others".
function X.BackupFacts(bot, core, creep, damage, myDelay)
	myDelay = myDelay or Fu.GetAttackProDelayTime(bot, creep)
	local coreEta = Fu.GetAttackProDelayTime(core, creep)
	local pending = coreHitState(core, creep)
	local predictedHp, ourHit, incomingKills =
		X.Predict(creep, damage, myDelay, X.TowerShotBefore(bot, creep, myDelay), core)
	if pending and coreEta < myDelay then
		predictedHp = predictedHp - creep:GetActualIncomingDamage(core:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		incomingKills = incomingKills or predictedHp <= 0
	end
	-- Game 065: a core walking in, holding after a cancel or held by the overlay read as "not attacking", and the
	-- support went first. Its hold counts as attacking now (before the mode check: the overlay runs in team roam).
	local hold = coreHold(core, creep)
	local coreTarget = core:GetAttackTarget()
	local coreState
	if pending or hold == "same" then
		coreState = "attacking"
	elseif hold == "other" then
		coreState = "elsewhere"
	elseif
		core:IsBot() and core:GetActiveMode() ~= BOT_MODE_LANING
		or coreTarget ~= nil and not coreTarget:IsNull() and coreTarget:IsHero()
	then
		coreState = "busy"
	elseif GetUnitToUnitDistance(core, creep) > Rules.BACKUP_CORE_NEAR then
		coreState = "far"
	else
		coreState = "free"
	end
	local corePredicted, coreHit, coreOthersKill =
		X.Predict(creep, core:GetAttackDamage(), coreEta, X.TowerShotBefore(bot, creep, coreEta), core)
	-- The core's hit already on its way (game 087 t=318): when it kills, the support waits for it, whatever the
	-- death estimate says (that estimate counted the core's own projectile).
	local onWayEta = coreHitOnWay(core, creep)
	local coreOnWay = false
	if onWayEta ~= nil then
		local wayPredicted, wayHit, wayOthersKill =
			X.Predict(creep, core:GetAttackDamage(), onWayEta, X.TowerShotBefore(bot, creep, onWayEta), core)
		coreOnWay = Rules.CoreOnWayKills(wayHit, wayPredicted, wayOthersKill)
	end
	-- The core (a bot) stopped its swing on this creep and holds to swing again (games 081 / 083 / 085).
	local coreTiming = core._lhTiming
	local coreHolding = core._lhOwn == nil
		and coreTiming ~= nil
		and coreTiming.phase == "hold"
		and coreTiming.creep == creep
	-- The death estimate (two unit scans) only where it decides something: a core that can take the creep.
	local deathEta = not coreOnWay and Rules.CORE_MAY_TAKE[coreState] and X.DeathEta(bot, creep) or math.huge
	return {
		coreKillsFirst = incomingKills,
		coreState = coreState,
		coreHold = hold or "-",
		coreOnWay = coreOnWay,
		coreOnWayEta = onWayEta,
		coreHolding = coreHolding,
		coreTooLate = Rules.CoreTooLate(coreOthersKill, deathEta, coreEta, coreOnWay),
		coreCanKill = coreOnWay or not coreOthersKill and coreHit > corePredicted,
		myDelay = myDelay,
		coreEta = coreEta,
		deathEta = deathEta,
		predictedHp = predictedHp,
		ourHit = ourHit,
		ourKills = not incomingKills and ourHit > predictedHp,
	}
end

local function backupCoreOf(st)
	local core = st.backupCore
	if core == nil or core:IsNull() or not core:IsAlive() then
		return nil
	end
	return core
end

-- A deny's enemy-hero hits not released yet that land before ours (#71 game 106 fix: st.heroHits, deny_timing.lua
-- X.HeroHitsBefore via Arm's info.heroHits; nil for a last hit): lower the predicted HP, and kill it first when they
-- take the rest. Hits already in flight are in X.Predict. st.heroHitCounted: the most counted on this creep (the deny
-- result line's hero-hit=).
local function withHeroHits(bot, st, delay, predictedHp, incomingKills)
	if st.heroHits == nil then
		return predictedHp, incomingKills
	end
	local extra = st.heroHits(bot, st.creep, delay)
	if type(extra) ~= "number" or extra <= 0 then
		return predictedHp, incomingKills
	end
	st.heroHitCounted = math.max(st.heroHitCounted or 0, extra)
	predictedHp = predictedHp - extra
	return predictedHp, incomingKills or predictedHp <= 1
end

-- Classify the hit if the bot attacked now (fresh attack: turn, walk, wind-up, flight).
local function classifyNow(bot, st)
	local delay = Fu.GetAttackProDelayTime(bot, st.creep)
	local predictedHp, ourHit, incomingKills, swingKill, _, skippedKill =
		X.Predict(st.creep, st.damage, delay, X.TowerShotBefore(bot, st.creep, delay), nil, Fu.GetPosition(bot))
	predictedHp, incomingKills = withHeroHits(bot, st, delay, predictedHp, incomingKills)
	local class = X.Yield(
		bot,
		st.creep,
		Rules.Classify(predictedHp, ourHit, incomingKills, st.allowEarly),
		swingKill,
		delay,
		skippedKill
	)
	return class, predictedHp, ourHit, delay
end

-- Per-minute counts for the [SHy-LH] minute summary.
function X.Stats(bot)
	local stats = bot._lhtStats
	if stats == nil then
		stats = {
			since = DotaTime(),
			got = 0,
			missed = 0,
			late = 0,
			early = 0,
			cancelled = 0,
			denyCancelled = 0,
			cancelLost = 0,
			released = 0,
			sureShort = 0,
			stopOk = 0,
			stopFail = 0,
			backup = 0,
			backupGot = 0,
			backupCore = 0,
			walkSkip = 0,
			walkSkipped = {},
			swingKept = 0,
		}
		bot._lhtStats = stats
	end
	return stats
end

-- From the laning mode's attempt tracker when an attempt ends. backupResult: nil (not a backup), "took" (the support
-- got it), "core-took" (the core got it: not a miss for the support) or "lost".
function X.NoteResult(bot, got, launch, early, cancels, backupResult)
	local stats = X.Stats(bot)
	if backupResult ~= nil then
		stats.backup = stats.backup + 1
		if backupResult == "took" then
			stats.backupGot = stats.backupGot + 1
		elseif backupResult == "core-took" then
			stats.backupCore = stats.backupCore + 1
			return
		end
	end
	if got then
		stats.got = stats.got + 1
	else
		stats.missed = stats.missed + 1
		if launch < 0 then
			stats.late = stats.late + 1
		end
		if (cancels or 0) > 0 then
			stats.cancelLost = stats.cancelLost + 1
		end
	end
	if early then
		stats.early = stats.early + 1
	end
end

-- One line per bot per minute with any attempt. cancelled= counts stopped last-hit swings, deny-cancelled= stopped
-- deny swings (game 103).
function X.LogMinute(bot)
	local stats = bot._lhtStats
	if stats == nil or DotaTime() - stats.since < 60 then
		return
	end
	bot._lhtStats = nil
	if stats.got + stats.missed + stats.cancelled + stats.denyCancelled + stats.backup + stats.walkSkip == 0 then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s minute got=%d missed=%d late=%d early=%d cancelled=%d cancel-lost=%d released=%d sure-short=%d stop-ok=%d stop-fail=%d backup=%d backupGot=%d backupCore=%d walk-skip=%d deny-cancelled=%d swing-kept=%d",
			DotaTime(),
			heroName(bot),
			stats.got,
			stats.missed,
			stats.late,
			stats.early,
			stats.cancelled,
			stats.cancelLost,
			stats.released,
			stats.sureShort,
			stats.stopOk,
			stats.stopFail,
			stats.backup,
			stats.backupGot,
			stats.backupCore,
			stats.walkSkip,
			stats.denyCancelled,
			stats.swingKept
		)
	)
end

local function throttledLog(bot, key, fmt, ...)
	bot._lhtLogAt = bot._lhtLogAt or {}
	if DotaTime() < (bot._lhtLogAt[key] or -99) then
		return
	end
	bot._lhtLogAt[key] = DotaTime() + LOG_EVERY
	pcall(print, string.format(fmt, ...))
end

-- The walk clock of a walk-in (#71, game 183; DenyRules.WalkSample): set when the walk is first armed. walkExpect is
-- the turn plus the straight walk to WalkReach at move speed, without the bias (a sample measures the raw error).
local function startWalkClock(bot, st)
	local creep = st.creep
	local reach = DenyRules.WalkReach(bot:GetAttackRange(), bot:GetBoundingRadius(), creep:GetBoundingRadius())
	local speed = math.max(100, bot:GetCurrentMovementSpeed())
	st.walkReach = reach
	-- A ranged walk-in to its side spot (lane_walk_spot.lua, #71 live game 186): the walk along that path.
	local ok, walk = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").WalkToReach(bot, creep, reach)
	end)
	if not ok or walk == nil then
		walk = math.max(0, GetUnitToUnitDistance(bot, creep) - reach)
	end
	st.walkExpect = Fu.GetTurnTime(bot, creep) + walk / speed
end

-- The walk-in reached the creep (#71, game 183): the walk's own error (arrival - walkExpect) feeds the bot's walk bias
-- (bot._lhWalkBias, read by Fu.GetAttackProDelayTime's walk terms). Last hits and denies share the timing state, so
-- both are measured here. Before: took - expect of every walk-in outcome (took: the creep's death), which counted holds,
-- cancels and other units' kills as a slow walk and pinned the bias at its cap.
-- [SHy-LH] t= <hero> walk-arrive kind= took= expect= sample= bias= n=   at most every LOG_EVERY s per bot.
local function noteArrive(bot, st, now)
	if GetUnitToUnitDistance(bot, st.creep) > st.walkReach then
		return
	end
	st.walkArrived = true
	local took = now - st.walkAt
	local sample = DenyRules.WalkSample(took, st.walkExpect)
	if sample ~= nil then
		bot._lhWalkSamples = DenyRules.WalkBiasAdd(bot._lhWalkSamples, sample)
		bot._lhWalkBias = DenyRules.WalkBias(bot._lhWalkSamples)
	end
	throttledLog(
		bot,
		"walkArrive",
		"[SHy-LH] t=%.0f %s walk-arrive kind=%s took=%.2f expect=%.2f sample=%s bias=%.2f n=%d",
		DotaTime(),
		heroName(bot),
		st.kind or "lh",
		took,
		st.walkExpect,
		sample ~= nil and string.format("%.2f", sample) or "-",
		bot._lhWalkBias or 0,
		#(bot._lhWalkSamples or {})
	)
end

-- A sure walk-in still on its way that can no longer land before the creep dies (#71, live game 181: Wraith King's
-- walk-ins that never launched): the keep ends and the pick looks again, which skips it (walk-skip why=too-late).
local function sureWalkLost(bot, st)
	local creep = st.creep
	if st.windupAt ~= nil or not Fu.IsValid(creep) then
		return false
	end
	local walk = GetUnitToUnitDistance(bot, creep) - bot:GetAttackRange() - (creep:GetBoundingRadius() or 0)
	if walk <= 0 then
		return false
	end
	-- The side spot's detour (lane_walk_spot.lua, #71 live game 186).
	local kept = bot._lhWalkSpot
	if kept ~= nil and kept.id == creep and GameTime() - (kept.at or -math.huge) < 1 then
		walk = walk + (kept.extra or 0)
	end
	local ok, death = pcall(X.DeathEta, bot, creep)
	if not ok then
		return false
	end
	local windup = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
	return DenyRules.WalkLost(walk, bot:GetCurrentMovementSpeed(), bot._lhWalkBias, windup, death)
end
X.SureWalkLost = sureWalkLost

-- A walk-in left out because it lands after the creep's death (counted once per creep per minute), with a throttled
-- [SHy-LH] walk-skip line.
function X.NoteWalkSkip(bot, creep, expect, death, dps, backup)
	bot._lhtLastSkip = { creep = creep, at = GameTime() }
	local stats = X.Stats(bot)
	if not stats.walkSkipped[creep] then
		stats.walkSkipped[creep] = true
		stats.walkSkip = stats.walkSkip + 1
	end
	bot._lhtLogAt = bot._lhtLogAt or {}
	if DotaTime() < (bot._lhtLogAt.walkSkip or -99) then
		return
	end
	bot._lhtLogAt.walkSkip = DotaTime() + LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s walk-skip why=too-late creep-hp=%d expect=%.2f death=%.2f dps=%.0f dist=%d backup=%d",
			DotaTime(),
			heroName(bot),
			creep:GetHealth(),
			expect,
			death,
			dps,
			GetUnitToUnitDistance(bot, creep),
			backup and 1 or 0
		)
	)
end

-- The core's hit on its way (seconds until it lands), or "-".
local function onWayText(facts)
	return facts.coreOnWayEta ~= nil and string.format("%.2f", facts.coreOnWayEta) or "-"
end

-- [SHy-LH] backup go: why the support attacks behind its core now (BackupDecision's why, the core's state, lead =
-- myEta - coreEta: 0.15 or more when it waited behind the core; onway= the core's hit on its way that does not kill,
-- or -). Throttled per bot.
local function logBackupGo(bot, facts, why, from)
	throttledLog(
		bot,
		"backupgo",
		"[SHy-LH] t=%.0f %s backup go why=%s state=%s hold=%s from=%s coreEta=%.2f myEta=%.2f lead=%.2f death=%.2f onway=%s",
		DotaTime(),
		heroName(bot),
		why,
		facts.coreState,
		facts.coreHold,
		from,
		facts.coreEta,
		facts.myDelay,
		facts.myDelay - facts.coreEta,
		math.min(99, facts.deathEta),
		onWayText(facts)
	)
end

-- [SHy-LH] backup wait: the support waits for its core's hit on its way (why=on-way, onway= when it lands) or for a
-- core holding the creep after stopping its swing (why=core-hold). Other waits are not logged. Throttled per bot.
local function logBackupWait(bot, creep, facts, why, from)
	if why ~= "on-way" and why ~= "core-hold" then
		return
	end
	throttledLog(
		bot,
		"backupwait",
		"[SHy-LH] t=%.0f %s backup wait why=%s from=%s state=%s creep-hp=%d onway=%s coreEta=%.2f myEta=%.2f",
		DotaTime(),
		heroName(bot),
		why,
		from,
		facts.coreState,
		creep:GetHealth(),
		onWayText(facts),
		facts.coreEta,
		facts.myDelay
	)
end

-- The laning Think starts: a state it does not re-arm in this think is dropped by the next Tick.
function X.BeginThink(bot)
	local st = bot._lhTiming
	if st ~= nil then
		st.thinkAt = GameTime()
	end
end

-- Why the laning Think did not re-arm a walk-in (walk-end why=rethink-*): the creep was just skipped as too late, the
-- pick chose another creep, or it chose none.
local function rethinkWhy(bot, st)
	local skip = bot._lhtLastSkip
	if skip ~= nil and skip.creep == st.creep and GameTime() - skip.at < ARM_MAX_AGE then
		return "too-late"
	end
	local pick = st.kind == "deny" and bot._denyPick or bot._lhPick
	if pick == nil then
		return "rethink-none"
	end
	if pick.creep ~= st.creep then
		return "rethink-other"
	end
	return "rethink-same"
end

-- [SHy-LH] walk-end (plan step 2 of docs/LANING_LH_DENY_IMPROVEMENT.md): a walk-in whose timing ends before our attack
-- was released (83 core walk-in misses in games 138-140 never released one). Once per creep, laning phase only.
-- why: mode | tower | rethink-* / too-late | age | dead | switch (another creep armed) | overlay | clear;
-- phase: walk (never reached the swing) or attack / windup / hold / decided; last: the walk's last per-frame read
-- (sure, early-far: early but not yet in reach, wait, backup-wait, -: no read).
local function walkEndLog(bot, st, why)
	if st == nil or not st.walked or st.walkEndLogged or st.released or not Fu.IsInLaningPhase() then
		return
	end
	-- Our attack went out on the frame the creep died (a melee hit kills at the release): Tick drops the timing as
	-- "dead" before it sees the release, so the release is read here (game 157: 68 of 77 why=dead phase=decided were
	-- our own last hits and denies).
	if bot:GetLastAttackTime() > (st.lastAttackSeen or -99) then
		return
	end
	st.walkEndLogged = true
	local creep = st.creep
	local alive = creep ~= nil and not creep:IsNull() and creep:IsAlive()
	if why == "rethink" then
		why = rethinkWhy(bot, st)
	end
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s walk-end why=%s kind=%s phase=%s last=%s looks=%d walked=%.2f dist=%d range=%d creep-hp=%d",
			DotaTime(),
			heroName(bot),
			why,
			st.kind or "lh",
			st.phase or "-",
			st.walkLast or "-",
			st.walkLooks or 0,
			GameTime() - (st.walkAt or GameTime()),
			alive and GetUnitToUnitDistance(bot, creep) or -1,
			bot:GetAttackRange(),
			alive and creep:GetHealth() or 0
		)
	)
end
-- A log only: an error in it never stops the timing.
local function walkEnd(bot, st, why)
	pcall(walkEndLog, bot, st, why)
end

-- Team roam's last-hit overlay (#171, bots/lib/systems/last_hit_overlay.lua, not on main yet) owns a hit while
-- bot._lhOwn is set: from its attack order until the attack is released, the unit dies or 1s passes. It runs after
-- this module in ItemUsageThink, so an order from here would replace its swing. While it owns one: no arm, no order;
-- on the same creep the overlay times it. A plain field read, so this works with or without #171.
-- [SHy-LH] skip why=overlay-owns once per hold (and at most every 3s).
local function overlayOwns(bot)
	local own = bot._lhOwn
	if own == nil then
		bot._lhtOverlaySeen = nil
		return false
	end
	if bot._lhtOverlaySeen ~= own then
		bot._lhtOverlaySeen = own
		local st = bot._lhTiming
		local unit = own.unit
		throttledLog(
			bot,
			"overlay",
			"[SHy-LH] t=%.0f %s skip why=overlay-owns ours=%s same=%s phase=%s",
			DotaTime(),
			heroName(bot),
			st ~= nil and "yes" or "no",
			(st ~= nil and st.creep == unit) and "yes" or "no",
			st ~= nil and st.phase or "-"
		)
	end
	walkEnd(bot, bot._lhTiming, "overlay")
	bot._lhTiming = nil
	return true
end
X.OverlayOwns = overlayOwns

-- The laning Think orders (or keeps) a last hit on creep. info = { damage, allowEarly, walk, backupCore, heroHits (a
-- deny: deny_timing.lua X.HeroHitsBefore) }. Returns the state.
function X.Arm(bot, creep, info)
	if overlayOwns(bot) then
		return nil
	end
	local now = GameTime()
	local st = bot._lhTiming
	if st == nil or st.creep ~= creep then
		walkEnd(bot, st, "switch")
		-- The creep's cancels so far, kept over a re-arm (game 102: Sniper cancelled 15 times in a minute; a state
		-- dropped and re-armed between two thinks started again at 0, so MAX_EARLY_RESTARTS could restart too).
		st = {
			creep = creep,
			cancels = X.CreepMemory(bot, "_lhtCreepCancels", creep) or 0,
			lastAttackSeen = bot:GetLastAttackTime(),
		}
		bot._lhTiming = st
	end
	st.armedAt = now
	st.kind = info.kind or "lh"
	st.damage = info.damage
	st.allowEarly = info.allowEarly and X.EarlyAllowed(bot)
	st.backupCore = info.backupCore
	st.heroHits = info.heroHits
	-- "decided": the release is decided and the swing still plays; it stays until the release is seen.
	if
		st.phase == "hold"
		or st.phase == "windup"
		or st.phase == "decided"
		or st.phase == "attack" and not info.walk
	then
		return st
	end
	st.phase = info.walk and "walk" or "attack"
	if info.walk then
		st.walked = true
		if st.walkAt == nil then
			st.walkAt = now
			pcall(startWalkClock, bot, st)
		end
	end
	return st
end

-- True while the frame code owns this creep's hit (wind-up being watched, holding after a cancel, or an attack it
-- ordered): the laning Think then re-arms and issues no order of its own.
function X.Holding(bot, creep)
	local st = bot._lhTiming
	if st == nil or st.creep ~= creep then
		return false
	end
	-- An attack order counts only while the engine still has it (another order may have replaced it).
	return st.phase == "hold"
		or st.phase == "windup"
		or st.phase == "decided"
		or st.phase == "attack" and bot:GetAttackTarget() == creep
end

-- Early swings for this bot: off after the stop orders failed again and again (every early swing would then land
-- on a creep that survives).
local EARLY_OFF_AFTER = 4
function X.EarlyAllowed(bot)
	return not bot._lhtNoEarly
end

-- For other per-frame code: a last hit is being timed now (do not move or re-target the bot).
function X.IsTiming(bot)
	local st = bot._lhTiming
	return st ~= nil and (st.phase == "hold" or st.phase == "windup" or st.phase == "decided")
end

-- For a spell cast: the timed swing is winding up or its release is decided, so a cast order now would cancel it (#36,
-- Puck's lane Orb). A "hold" (waiting for the creep's HP) is not a swing.
function X.Swinging(bot)
	local st = bot._lhTiming
	return st ~= nil and (st.phase == "windup" or st.phase == "decided")
end

-- A swing whose release is decided ([SHy-LH] release) and has not launched yet (#71, game 110 fix): TA 4:21 and Sniper
-- 6:03 printed release, then the next laning Think's pick no longer returned that creep (walk-skip why=too-late: the
-- pick counts a fresh walk and wind-up), so nothing re-armed it, Tick dropped the state and the wave-won engage's
-- attack order replaced the swing (missed launch=-1.00). The laning Think keeps such a swing (X.KeepTimed) and gives
-- no order. Until the launch (Tick moves "decided" to "released") or the attack point + SWING_LAUNCH_SLACK seconds,
-- whichever comes first; a swing that stops moves it back to "attack".
local SWING_LAUNCH_SLACK = 0.1
function X.SwingDecided(bot)
	local st = bot._lhTiming
	if st == nil or st.phase ~= "decided" then
		return false
	end
	if st.windupAt == nil then
		return true
	end
	local pointTime = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
	return GameTime() <= st.windupAt + pointTime + SWING_LAUNCH_SLACK
end

-- The laning Think's step for X.SwingDecided and X.SureAttack: keeps the swing or the sure attack armed and returns
-- true (the Think then gives no order). Counted once per swing in the minute line's swing-kept=.
function X.KeepDecided(bot)
	local sure = not X.SwingDecided(bot) and X.SureAttack(bot)
	if sure and sureWalkLost(bot, bot._lhTiming) then
		local st = bot._lhTiming
		st.sureUntil = GameTime() - 1
		local okDeath, death, dps = pcall(X.DeathEta, bot, st.creep)
		pcall(X.NoteWalkSkip, bot, st.creep, -1, okDeath and death or -1, okDeath and dps or 0, false)
		sure = false
	end
	-- A kept sure deny that still needs a walk, by a melee core while an ally laner trades with 2+ enemy heroes
	-- (#71, game 189 0:40: Wraith King's keep-sure-held kind=deny at t=41 while Crystal Maiden traded): dropped.
	if sure then
		local st = bot._lhTiming
		if
			st.kind == "deny"
			and GetUnitToUnitDistance(bot, st.creep) > bot:GetAttackRange()
			and require(GetScriptDirectory() .. "/lib/systems/lane_ally_trade").Skip(bot, st.creep, "keep")
		then
			st.sureUntil = GameTime() - 1
			local attempt = bot._denyAttempt
			if attempt ~= nil and attempt.creep == st.creep and attempt.dropped == nil then
				attempt.dropped = "ally-trade"
			end
			if st.phase == "walk" then
				X.Clear(bot)
			end
			sure = false
		end
	end
	if not sure and not X.SwingDecided(bot) then
		return false
	end
	local st = bot._lhTiming
	st.armedAt = GameTime()
	-- The keep of a sure attack applied (not only noted): once per hit, with the target the engine reports.
	if sure and not st.sureHeldLogged then
		st.sureHeldLogged = true
		throttledLog(
			bot,
			"keepSureHeld",
			"[SHy-LH] t=%.0f %s keep-sure-held kind=%s creep-hp=%d left=%.2f target=%s dist=%d",
			DotaTime(),
			heroName(bot),
			st.kind or "lh",
			st.creep:GetHealth(),
			st.sureUntil - GameTime(),
			bot:GetAttackTarget() == st.creep and "creep" or "none",
			GetUnitToUnitDistance(bot, st.creep)
		)
	end
	if not st.keptCounted then
		st.keptCounted = true
		local stats = X.Stats(bot)
		stats.swingKept = stats.swingKept + 1
	end
	return true
end

-- An attack this timing ordered on a sure read (watchWalk: the walk-in's hit became sure), for SURE_KEEP_SLACK s past
-- its predicted landing (game 157: 21 of 22 deny walk-ins whose sure attack the next laning Think dropped were lost,
-- [SHy-LH] walk-end why=rethink-none phase=attack last=sure; the deny pick's walk-late rule had dropped them: 30 deny
-- dropped drop=walk-late in game 157, 31 in game 158). The laning Think keeps it (X.KeepDecided) and the deny pick does
-- not skip or drop it (deny_timing.lua X.Pick) until the wind-up starts (then the wind-up watch decides), the creep
-- dies, or the time is up.
local SURE_KEEP_SLACK = 0.3
function X.NoteSure(bot, st, delay)
	-- Set once per armed hit: a later sure read does not move the window (the keep always ends).
	if st.sureUntil ~= nil then
		return
	end
	st.sureAt = GameTime()
	st.sureUntil = st.sureAt + (type(delay) == "number" and delay or 0.5) + SURE_KEEP_SLACK
	throttledLog(
		bot,
		"keepSure",
		"[SHy-LH] t=%.0f %s keep-sure kind=%s creep-hp=%d eta=%.2f dist=%d",
		DotaTime(),
		heroName(bot),
		st.kind or "lh",
		st.creep:GetHealth(),
		type(delay) == "number" and delay or -1,
		GetUnitToUnitDistance(bot, st.creep)
	)
end

-- True while the bot's attack ordered on a sure read (X.NoteSure) is still on its way: the wind-up has not started,
-- the creep lives and the bot attacks nothing else (whether GetAttackTarget names the creep during the walk, before
-- the wind-up, is unverified: nil is accepted). creep: only for this creep (nil: any).
function X.SureAttack(bot, creep)
	local st = bot._lhTiming
	if
		st == nil
		or st.sureUntil == nil
		or st.phase ~= "attack"
		or GameTime() > st.sureUntil
		or (creep ~= nil and st.creep ~= creep)
		or not Fu.IsValid(st.creep)
	then
		return false
	end
	local target = bot:GetAttackTarget()
	return target == nil or target == st.creep
end

-- The creep (and backup core) of the hit being timed now (X.IsTiming, or a sure attack on its way), else nil.
function X.TimedHit(bot)
	if not X.IsTiming(bot) and not X.SureAttack(bot) then
		return nil, nil
	end
	local st = bot._lhTiming
	return st.creep, st.backupCore
end

-- The laning Think keeps the hit being timed this think without changing it (a deny passed over for it).
function X.KeepTimed(bot)
	local st = bot._lhTiming
	if st ~= nil then
		st.armedAt = GameTime()
	end
end

function X.Clear(bot)
	walkEnd(bot, bot._lhTiming, "clear")
	bot._lhTiming = nil
end

-- Per-creep memory on the bot (#223, game 102): field -> { [creep] = { value, at } }, one entry per creep so two creeps
-- do not reset each other. An entry older than CREEP_MEMORY seconds is gone (a lane creep dies long before); expired
-- and removed handles are pruned on every write.
local CREEP_MEMORY = 20
function X.CreepMemory(bot, field, creep)
	local memory = bot[field]
	local entry = memory ~= nil and creep ~= nil and memory[creep] or nil
	if entry == nil or GameTime() - entry.at > CREEP_MEMORY then
		return nil
	end
	return entry.value
end
local function rememberCreep(bot, field, creep, value)
	local now = GameTime()
	local memory = bot[field] or {}
	for unit, entry in pairs(memory) do
		if now - entry.at > CREEP_MEMORY or unit:IsNull() then
			memory[unit] = nil
		end
	end
	memory[creep] = { value = value, at = now }
	bot[field] = memory
end

-- The creep was dropped under creep aggro (#223, game 102): the pick takes it again only as a sure hit, no early swing.
function X.Dropped(bot, creep)
	return X.CreepMemory(bot, "_lhtDropped", creep) == true
end

-- The creep's early restarts are used up (#71, game 188: LastHitRules.MAX_EARLY_RESTARTS, one cancel per creep): the
-- laning pick takes it again only as a sure hit, so a re-arm cannot open a second early swing that is cancelled again.
function X.EarlySpent(bot, creep)
	return (X.CreepMemory(bot, "_lhtCreepCancels", creep) or 0) >= Rules.MAX_EARLY_RESTARTS
end

-- Enemy lane creeps attacking the bot now (0 unless a creep hit it in the last 1.5s; the radius is
-- LastHitOverlay.CreepAggro's).
local function creepsOnBot(bot)
	if not bot:WasRecentlyDamagedByCreep(1.5) then
		return 0
	end
	local count = 0
	for _, unit in ipairs(bot:GetNearbyLaneCreeps(900, true) or {}) do
		if Fu.IsValid(unit) and unit:GetAttackTarget() == bot then
			count = count + 1
		end
	end
	return count
end

-- Holding after a cancel under creep aggro (#223, game 102, 7:28-7:38): Sniper's timing cancelled the same last hit
-- for 10s (since=10.20 why=survives, cancelled=15 in that minute) while 4 Dire creeps hit him. After
-- LastHitRules.CANCEL_DROP cancels on the creep while creeps hit the bot, the timing lets the creep go (the creep-aggro
-- step can then run) and the pick takes it again only as a sure hit. True when dropped. [SHy-LH] cancel-drop why=aggro,
-- every 3s per bot at most.
local function dropUnderAggro(bot, st)
	-- The creep scan only once the cancels can drop it (a hold runs every frame). Not a support's backup hit: its
	-- path never reads X.Dropped, and its own step out of aggro has no gate.
	if st.backupCore ~= nil or not Rules.CancelDrop(st.cancels, 1) then
		return false
	end
	local attackers = creepsOnBot(bot)
	if not Rules.CancelDrop(st.cancels, attackers) then
		return false
	end
	rememberCreep(bot, "_lhtDropped", st.creep, true)
	bot._lhTiming = nil
	throttledLog(
		bot,
		"canceldrop",
		"[SHy-LH] t=%.0f %s cancel-drop why=aggro creep-hp=%d cancels=%d attackers=%d hp=%.2f pos=%d",
		DotaTime(),
		heroName(bot),
		st.creep:GetHealth(),
		st.cancels,
		attackers,
		bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
		Fu.GetPosition(bot)
	)
	return true
end

local function cancelSwing(bot, st, now, pointAt, predictedHp, ourHit, remaining, why)
	-- Which order stops a wind-up is not documented for the bot API: Action_ClearActions(true) first; after two stops
	-- that did not hold (the attack released anyway) and none that did, a move order to where the bot stands.
	local method = "clear"
	if (bot._lhtStopFail or 0) >= 2 and (bot._lhtStopOk or 0) == 0 then
		method = "move"
		bot:Action_MoveToLocation(bot:GetLocation())
	else
		bot:Action_ClearActions(true)
	end
	st.cancels = st.cancels + 1
	rememberCreep(bot, "_lhtCreepCancels", st.creep, st.cancels)
	st.phase = "hold"
	st.cancelAt = now
	st.cancelPointAt = pointAt
	st.stopPending = method
	st.windupAt = nil
	local stats = X.Stats(bot)
	-- A deny (our own creep, timed since #340) is counted apart (game 103: Sniper's cancelled=17 and 21 mixed both).
	if st.creep:GetTeam() == bot:GetTeam() then
		stats.denyCancelled = stats.denyCancelled + 1
	else
		stats.cancelled = stats.cancelled + 1
	end
	local attempt = bot._lhAttempt
	if attempt ~= nil and attempt.creep == st.creep then
		attempt.cancels = (attempt.cancels or 0) + 1
	end
	throttledLog(
		bot,
		"cancel",
		"[SHy-LH] t=%.0f %s cancel creep-hp=%d predicted=%.0f hit=%.0f remaining=%.2f cycle=%.3f since=%.2f n=%d method=%s why=%s",
		DotaTime(),
		heroName(bot),
		st.creep:GetHealth(),
		predictedHp,
		ourHit,
		remaining,
		bot:GetAnimCycle(),
		now - bot:GetLastAttackTime(),
		st.cancels,
		method,
		why
	)
end

-- recheck: the release was decided at an earlier look ("decided"); this look may only stop it (RECHECK_CANCEL).
local function watchWindup(bot, st, now, recheck)
	local pointTime = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
	if st.windupAt == nil then
		-- Seen this frame, so it started at most one frame ago.
		st.windupAt = now - X.FrameGap(bot) * 0.5
		st.early = nil
	end
	local remaining = st.windupAt + pointTime - now
	local delay = math.max(0, remaining) + X.TravelTime(bot, st.creep)
	local predictedHp, ourHit, incomingKills, swingKill, swings =
		X.Predict(st.creep, st.damage, delay, X.TowerShotBefore(bot, st.creep, delay))
	-- A deny's enemy-hero hits: at the last look always (so a hero only targeting the creep cannot make an early look
	-- a sure one that is never cancelled). On a beat pick (game 108 fix: the hero's killing hit is known) also on
	-- earlier looks, so the swing releases as soon as their chip brings it within our hit instead of cancelling at
	-- the last look and losing the restart to the hero.
	local lastLook = Rules.LastLook(remaining, X.FrameGap(bot))
	local denyAttempt = bot._denyAttempt
	local heroBeat = st.heroHits ~= nil
		and denyAttempt ~= nil
		and denyAttempt.heroBeat
		and denyAttempt.creep == st.creep
	if lastLook or heroBeat then
		predictedHp, incomingKills = withHeroHits(bot, st, delay, predictedHp, incomingKills)
	end
	-- An ally winding up on it that the bot leaves it to (#71, LastHitRules.WindupYield): stopped at the last look.
	local yieldWhy, yieldTo = windupYield(bot, swings, swingKill, delay)
	local core = backupCoreOf(st)
	local facts, nextWhy = nil, nil
	if core ~= nil then
		-- A backup swing: the core's hit still to come and landing before ours counts too, and a core that can still
		-- take it first (its hold, walking in, free next to it) stops ours (LastHitRules.BackupCoreNext).
		facts = X.BackupFacts(bot, core, st.creep, st.damage, delay)
		predictedHp, ourHit, incomingKills = facts.predictedHp, facts.ourHit, facts.coreKillsFirst
		nextWhy = Rules.BackupNextWhy(facts)
	end
	if st.early == nil then
		-- Sure when the swing started: never cancelled. Beat denies already counted hero hits above; others have not,
		-- so a hero that never hits cannot lock a sure swing.
		st.early = Rules.Classify(predictedHp, ourHit, incomingKills, false) ~= "sure"
	end
	local decision, why = Rules.WindupDecision({
		predictedHp = predictedHp,
		ourHit = ourHit,
		incomingKills = incomingKills,
		remaining = remaining,
		frameGap = X.FrameGap(bot),
		early = st.early,
		backup = core ~= nil,
		coreNext = nextWhy ~= nil,
		coreNextWhy = nextWhy,
		yield = yieldWhy,
	})
	-- Game 108: a last-look cancel that was within a sliver of killing after hero damage lost the restart to the hero
	-- (hero-hit>0 got 2 vs miss/cancel 4). Game 109: why=hero-close never fired (hero-hit=0 / hero=-); beat cancels
	-- lost with launch=-1. Release instead (DenyRules.HeroCloseRelease: chip or beat). The "near" release (an enemy
	-- hero merely in reach of the creep) is gone: live game 173, Sniper's near releases mostly missed.
	if decision == "cancel" and why == "survives" and lastLook and st.heroHits ~= nil then
		if DenyRules.HeroCloseRelease(predictedHp, ourHit, st.heroHitCounted, heroBeat) then
			decision, why = "release", "hero-close"
		end
	end
	-- A cancel no restart can pay off (#71, game 188, LastHitRules.CommitDecision): the other hits kill the creep before
	-- a fresh swing ordered now would land (order lag + wind-up + flight + a frame), so the swing is kept.
	if decision == "cancel" and why == "survives" then
		local restartDelay = Rules.ORDER_LAG + pointTime + X.TravelTime(bot, st.creep) + X.FrameGap(bot)
		local restartHp, _, restartKills =
			X.Predict(st.creep, st.damage, restartDelay, X.TowerShotBefore(bot, st.creep, restartDelay))
		restartHp, restartKills = withHeroHits(bot, st, restartDelay, restartHp, restartKills)
		local committed, commitWhy = Rules.CommitDecision(decision, why, restartKills)
		if committed ~= nil then
			throttledLog(
				bot,
				"commit",
				"[SHy-LH] t=%.0f %s cancel-skip why=commit creep-hp=%d predicted=%.0f hit=%.0f restart=%.2f restart-hp=%.0f n=%d",
				DotaTime(),
				heroName(bot),
				st.creep:GetHealth(),
				predictedHp,
				ourHit,
				restartDelay,
				restartHp,
				st.cancels
			)
			decision, why = committed, commitWhy
		end
	end
	if recheck and not (decision == "cancel" and Rules.RECHECK_CANCEL[why]) then
		return
	end
	if decision == "cancel" and yieldTo ~= nil and why == yieldWhy then
		logYield(bot, st.creep, why, yieldTo, delay, "windup")
	end
	if facts ~= nil and (decision == "cancel" or decision == "release") then
		-- state= the core's state, hold= its own hold (same creep, other unit, -), late= its hit too late (1), coreKill= its
		-- hit kills when it lands (1), onway= its hit on its way (seconds, or -). Releases and cancels are throttled apart:
		-- a cancel at the last look often comes 0.3s after the release line.
		throttledLog(
			bot,
			decision == "cancel" and "backupcancel" or "backup",
			"[SHy-LH] t=%.0f %s backup creep-hp=%d coreEta=%.2f myEta=%.2f lead=%.2f result=%s why=%s state=%s hold=%s late=%d coreKill=%d onway=%s",
			DotaTime(),
			heroName(bot),
			st.creep:GetHealth(),
			facts.coreEta,
			delay,
			delay - facts.coreEta,
			decision,
			why,
			facts.coreState,
			facts.coreHold,
			facts.coreTooLate and 1 or 0,
			facts.coreCanKill and 1 or 0,
			onWayText(facts)
		)
	end
	if decision == "cancel" then
		cancelSwing(bot, st, now, st.windupAt + pointTime, predictedHp, ourHit, remaining, why)
		return
	end
	if decision == "release" then
		st.phase = "decided"
		st.keptCounted = nil
		-- For [SHy-LH] hit-landed: what this release expected when our hit lands.
		st.relPredicted, st.relHit, st.relHp = predictedHp, ourHit, st.creep:GetHealth()
		local stats = X.Stats(bot)
		stats.released = stats.released + 1
		if why == "sure" then
			stats.sureShort = stats.sureShort + 1
		end
		throttledLog(
			bot,
			"release",
			"[SHy-LH] t=%.0f %s release creep-hp=%d predicted=%.0f hit=%.0f remaining=%.2f elapsed=%.2f cycle=%.3f early=%s why=%s",
			DotaTime(),
			heroName(bot),
			st.creep:GetHealth(),
			predictedHp,
			ourHit,
			remaining,
			now - st.windupAt,
			bot:GetAnimCycle(),
			st.early and "yes" or "no",
			why
		)
	end
end

-- After a cancel: did the stop hold, then attack again at the right moment.
local function watchHold(bot, st, now)
	if st.stopPending ~= nil then
		if now <= st.cancelPointAt + 0.1 then
			return
		end
		-- The attack point passed without a release (a release moves the state to "released" in Tick).
		bot._lhtStopOk = (bot._lhtStopOk or 0) + 1
		local stats = X.Stats(bot)
		stats.stopOk = stats.stopOk + 1
		throttledLog(
			bot,
			"stop",
			"[SHy-LH] t=%.0f %s cancel-result stopped=yes method=%s",
			DotaTime(),
			heroName(bot),
			st.stopPending
		)
		st.stopPending = nil
	end
	if dropUnderAggro(bot, st) then
		return
	end
	local core = backupCoreOf(st)
	local restart
	if core ~= nil then
		local facts = X.BackupFacts(bot, core, st.creep, st.damage)
		local decision, why = Rules.BackupDecision(facts)
		-- An allied core winding up on it (core-swing): wait until its hit is out (#71, maintainer 2026-11-23).
		if decision == "go" and X.YieldBackup(bot, st.creep, facts.myDelay) then
			decision = "wait"
		end
		restart = decision == "go" and "sure" or "hold"
		if decision == "go" then
			logBackupGo(bot, facts, why, "hold")
		else
			logBackupWait(bot, st.creep, facts, why, "hold")
		end
	else
		restart = Rules.RestartDecision(classifyNow(bot, st), st.cancels)
	end
	if restart ~= "hold" then
		bot:Action_AttackUnit(st.creep, true)
		st.phase = "attack"
		return
	end
	-- Standing idle, the engine may auto-attack another unit: stop it.
	local target = bot:GetAttackTarget()
	if target ~= nil and target ~= st.creep and bot:GetAnimActivity() == ATTACK_ACTIVITY then
		bot:Action_ClearActions(true)
	end
end

-- Walking in: attack on the frame the hit becomes sure, or early once in range.
local function watchWalk(bot, st)
	st.walkLooks = (st.walkLooks or 0) + 1
	local core = backupCoreOf(st)
	if core ~= nil then
		-- A backup hit: only once the core's hit is due to land first (or the core cannot take it).
		local facts = X.BackupFacts(bot, core, st.creep, st.damage)
		local decision, why = Rules.BackupDecision(facts)
		if decision == "go" and not X.YieldBackup(bot, st.creep, facts.myDelay) then
			logBackupGo(bot, facts, why, "walk")
			bot:Action_AttackUnit(st.creep, true)
			st.phase = "attack"
			return true
		end
		logBackupWait(bot, st.creep, facts, why, "walk")
		st.walkLast = "backup-wait"
		return false
	end
	local kind, _, _, delay = classifyNow(bot, st)
	st.walkLast = kind == "early" and "early-far" or kind or "wait"
	if kind == "sure" then
		bot:Action_AttackUnit(st.creep, true)
		st.phase = "attack"
		X.NoteSure(bot, st, delay)
		return true
	end
	if
		kind == "early"
		and GetUnitToUnitDistance(bot, st.creep) <= bot:GetAttackRange() + st.creep:GetBoundingRadius()
		and Rules.CanTimeWindup(bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed()), X.FrameGap(bot))
	then
		bot:Action_AttackUnit(st.creep, true)
		st.phase = "attack"
		return true
	end
	return false
end

-- [SHy-LH] t= <hero> hit-landed kind=lh|deny alive=yes|no hp-at-release= predicted= hit= hp-after= err=
--   one frame after our released hit should have landed (#71, live game 173: misses could not tell our damage from the
--   others' forecast). predicted: the HP the wind-up expected just before our hit; hit: our hit after armour; hp-after:
--   the creep's HP then (-1 dead). With alive=yes, err = hp-after + hit - predicted: above 0, the creep had more HP than
--   forecast (the others hit it less) or our hit did less than read. At most one line every LAND_LOG_GAP s per bot.
local LAND_LOG_GAP = 1.5
local function checkLanded(bot, now)
	local land = bot._lhLand
	if land == nil or now < land.at then
		return
	end
	bot._lhLand = nil
	if DotaTime() < (bot._lhLandLogAt or -99) then
		return
	end
	bot._lhLandLogAt = DotaTime() + LAND_LOG_GAP
	local creep = land.creep
	local alive = creep ~= nil and not creep:IsNull() and creep:IsAlive()
	local hpAfter = alive and creep:GetHealth() or -1
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s hit-landed kind=%s alive=%s hp-at-release=%d predicted=%.0f hit=%.0f hp-after=%d err=%s",
			DotaTime(),
			heroName(bot),
			land.kind,
			alive and "yes" or "no",
			land.hpAtRelease or -1,
			land.predicted or -1,
			land.hit or -1,
			hpAfter,
			alive and string.format("%.0f", hpAfter + (land.hit or 0) - (land.predicted or 0)) or "-"
		)
	)
end

-- [SHy-LH] t= <hero> dmg-read attack= base= variance= low=   once per bot (the first low-roll read): the API reads
-- behind LastHitRules.LowRoll, to check in the next game what GetAttackDamage / GetBaseDamageVariance return.
-- The amount taken off GetAttackDamage() for our hit's low roll (LastHitRules.LowRoll).
function X.LowRoll(bot)
	local attack = bot:GetAttackDamage()
	local variance = bot:GetBaseDamageVariance()
	local low = Rules.LowRoll(attack, variance)
	if not bot._lhDmgRead then
		bot._lhDmgRead = true
		pcall(
			print,
			string.format(
				"[SHy-LH] t=%.0f %s dmg-read attack=%s base=%s variance=%s low=%s",
				DotaTime(),
				heroName(bot),
				tostring(attack),
				tostring(bot:GetBaseDamage()),
				tostring(variance),
				tostring(low)
			)
		)
	end
	return low
end

-- Every frame (ItemUsageThink). Returns true while it owns the bot's order this frame (the caller then issues none).
function X.Tick(bot)
	local now = GameTime()
	noteFrame(bot, now)
	pcall(checkLanded, bot, now)
	-- The eta-check probes (hp_timeline.lua): their own list, read every frame whatever the timing below does.
	pcall(HpTimeline.Tick, bot)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	if overlayOwns(bot) then
		return false
	end
	local st = bot._lhTiming
	if st == nil then
		return false
	end
	local creep = st.creep
	-- The timing ends (the checks in their old order; why= only names it for walk-end).
	local ended = nil
	if bot:GetActiveMode() ~= BOT_MODE_LANING then
		ended = "mode"
	elseif bot:WasRecentlyDamagedByTower(1.0) then
		-- An enemy tower on us: the tower-aggro step after this hook comes first.
		ended = "tower"
	elseif st.thinkAt ~= nil and st.thinkAt > (st.armedAt or -99) then
		-- The last laning Think did not re-arm it (it gave another order: a deny, a harass hit). Before: only when that
		-- Think ran in this same frame, so a Think that ran after the frame's Tick left the walk / attack armed for up to
		-- ARM_MAX_AGE, and the next Tick could replace the Think's deny with the old last-hit attack.
		ended = "rethink"
	elseif now - (st.armedAt or -99) > ARM_MAX_AGE then
		ended = "age"
	elseif creep == nil or creep:IsNull() or not creep:IsAlive() then
		ended = "dead"
	end
	if ended ~= nil then
		walkEnd(bot, st, ended)
		bot._lhTiming = nil
		return false
	end
	if st.walkExpect ~= nil and not st.walkArrived then
		pcall(noteArrive, bot, st, now)
	end
	-- Our attack released (GetLastAttackTime moves at the release: game 063's probe read 5-200s since the last attack
	-- while the swing was winding up).
	local lastAttack = bot:GetLastAttackTime()
	if lastAttack > (st.lastAttackSeen or -99) then
		st.lastAttackSeen = lastAttack
		if st.stopPending ~= nil then
			bot._lhtStopFail = (bot._lhtStopFail or 0) + 1
			local stats = X.Stats(bot)
			stats.stopFail = stats.stopFail + 1
			throttledLog(
				bot,
				"stop",
				"[SHy-LH] t=%.0f %s cancel-result stopped=no method=%s",
				DotaTime(),
				heroName(bot),
				st.stopPending
			)
			st.stopPending = nil
			if bot._lhtStopFail >= EARLY_OFF_AFTER and (bot._lhtStopOk or 0) == 0 and not bot._lhtNoEarly then
				bot._lhtNoEarly = true
				pcall(
					print,
					string.format(
						"[SHy-LH] t=%.0f %s early-off stop-fail=%d stop-ok=0",
						DotaTime(),
						heroName(bot),
						bot._lhtStopFail
					)
				)
			end
		end
		st.phase = "released"
		st.released = true
		st.windupAt = nil
		if st.relPredicted ~= nil and creep ~= nil and not creep:IsNull() then
			bot._lhLand = {
				creep = creep,
				at = now + X.TravelTime(bot, creep) + X.FrameGap(bot),
				predicted = st.relPredicted,
				hit = st.relHit,
				hpAtRelease = st.relHp,
				kind = creep:GetTeam() == bot:GetTeam() and "deny" or "lh",
			}
			st.relPredicted = nil
		end
		return false
	end
	local phase = st.phase
	local swinging = bot:GetAnimActivity() == ATTACK_ACTIVITY and bot:GetAttackTarget() == creep
	if phase == "decided" then
		if swinging then
			-- Looked at again only at the last look before the attack point: an ally or the backup's core may have
			-- started a swing since the release was decided (games 083-085).
			local pointTime = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
			local remaining = st.windupAt ~= nil and st.windupAt + pointTime - now or -1
			if remaining > -X.FrameGap(bot) and Rules.LastLook(remaining, X.FrameGap(bot)) then
				watchWindup(bot, st, now, true)
			end
			return true
		end
		-- The swing stopped before the release (another order, a disable): wait for the next one.
		st.phase = "attack"
		return false
	end
	if phase == "attack" or phase == "windup" then
		-- A new wind-up only once the previous attack's backswing is over: activity 1503 also covers the backswing
		-- (GetLastAttackTime is the release; the next swing can start at release + seconds per attack - wind-up).
		local pointTime = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
		local cooledDown = now - lastAttack >= bot:GetSecondsPerAttack() - pointTime - 0.05
		if swinging and (phase == "windup" or cooledDown) then
			st.phase = "windup"
			watchWindup(bot, st, now)
			return st.phase == "windup" or st.phase == "hold" or st.phase == "decided"
		end
		if phase == "windup" then
			-- The swing stopped without a release (another order, a disable): wait for the next one.
			st.phase = "attack"
			st.windupAt = nil
		end
		return false
	end
	if phase == "hold" then
		watchHold(bot, st, now)
		return true
	end
	if phase == "walk" then
		return watchWalk(bot, st)
	end
	return false
end

return X
