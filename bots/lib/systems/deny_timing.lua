-- Deny timing (#71, game 102; rules in deny_rules.lua). The laning mode picks a deny (X.Pick) and orders it (X.Order);
-- the order arms the per-frame last-hit timing (LastHitTiming.Arm), which then times the deny like a last hit: it
-- predicts the creep's HP when our hit lands (enemy creeps and towers mid-swing, attacks in flight, the enemy tower's
-- next shot), starts the swing early (the creep within 1.5 of our hits), and cancels it at the last look before the
-- attack point when it would not kill. The order stays as before: supports deny first, cores after a last hit.
-- Logs (X.Track, once per attempt when the creep dies):
--   [SHy-LH] deny got|missed|cancelled|dropped expect= took= creep-hp= dmg= launch= walk= early= cancels= kind= pos=
--     killer= phase= drop= hero= hero-hit=
--     expect= when our hit was planned to land (s from the order), took= when the creep died (s from the order),
--     launch= s from the order to our first attack (-1: none). "deny got expect=" never contains the last-hit line's
--     "got creep-hp=". killer= (game 105 fix) who most likely killed it: inferred at the last look while it lived, as
--     the source of the hit that the hits in flight and the units attacking it would land first to kill it (creep,
--     tower, hero = an enemy hero, ally; our own hits are left out, self only on got; none = no other hitter;
--     a spell is not seen). phase= the last-hit timing's phase on this creep at that look (walk, attack, windup, hold,
--     decided, released; off: not timing it; mode: the bot was not laning). drop= the skip that gave the walk-in up
--     (dropped), else -. hero= (game 106 fix) beat: an in-range deny taken against an enemy hero's killing hit that
--     lands after ours can (DenyRules.InRangeHero), else -. hero-hit= the most enemy-hero damage not yet released that
--     the per-frame timing counted on it (an in-range deny, at the last look of a wind-up or in classifyNow; 0: none).
--     Game 109: enemy heroes that threaten the creep (GetAttackTarget==creep or in-range attack anim) count in the
--     in-range pick and in hero-hit=; a last-look cancel next to a beat or a hero chip can release why=hero-close.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")
local HpTimeline = require(GetScriptDirectory() .. "/lib/systems/hp_timeline")

local X = {}

-- An attempt whose creep lives this long after the order is given up without a line (the bot went elsewhere).
local ATTEMPT_MAX_AGE = 4

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- Who a hit comes from, for the death estimate and killer=: self, tower, hero (an enemy hero), ally (an allied hero)
-- or creep.
local function hitterKind(bot, unit)
	if unit == bot then
		return "self"
	end
	if unit:IsTower() then
		return "tower"
	end
	if unit:IsHero() then
		return unit:GetTeam() == bot:GetTeam() and "ally" or "hero"
	end
	return "creep"
end

-- An enemy hero contests our creep for an in-range deny (#71 game 109: 27 of 32 walk=0 killer=hero misses had
-- hero=- / hero-hit=0; only GetAttackTarget==creep was counted, so a hero who turned onto the creep after our cancel
-- took it while phase=off). True when it is already attacking the creep, or when it is in attack range (plus a small
-- margin) and winding up (attack anim): the target read can lag the anim. Idle heroes and heroes last-hitting the
-- enemy wave are left out (game 104: a broad in-range skip killed deny counts).
local HERO_ATTACK_ACTIVITY = 1503
local HERO_REACH_MARGIN = 50
function X.HeroThreatensCreep(hero, creep)
	if not Fu.IsValidHero(hero) or creep == nil or creep:IsNull() then
		return false
	end
	if hero:GetAttackTarget() == creep then
		return true
	end
	local distance = GetUnitToUnitDistance(hero, creep)
	local range = hero:GetAttackRange() + creep:GetBoundingRadius() + HERO_REACH_MARGIN
	if distance > range then
		return false
	end
	return hero:GetAnimActivity() == HERO_ATTACK_ACTIVITY
end

-- An enemy hero's next hit on the creep, read for an in-range deny (#71 game 106 fix): s until it lands, its hit after
-- armour and its s per attack. Its release: when its wind-up ends if it is seen winding up on it (GetAnimActivity /
-- GetAnimCycle, LastHitRules.SwingRemaining; on an enemy hero unverified, a non-number falls back), else a full
-- wind-up from now at the earliest, and not before its attack cooldown ends (GetLastAttackTime + seconds per attack),
-- after its walk into attack range; plus a ranged hit's flight. unitHitter's early end (release now) is right for
-- opening a walk-in, but in range it would give up denies the bot wins.
function X.HeroNextHit(creep, hero, now)
	local attackSpeed = math.max(0.1, hero:GetAttackSpeed() or 1)
	local attackPoint = hero:GetAttackPoint() or 0
	local point = attackPoint / attackSpeed
	local interval = hero:GetSecondsPerAttack()
	local lastAttack = hero:GetLastAttackTime()
	local since = type(lastAttack) == "number" and now - lastAttack or nil
	local hasInterval = type(interval) == "number" and interval > 0
	local distance = GetUnitToUnitDistance(hero, creep)
	local range = hero:GetAttackRange()
	local walk = math.max(0, distance - range - creep:GetBoundingRadius())
		/ math.max(100, hero:GetCurrentMovementSpeed())
	local release = nil
	if walk <= 0 and hero:GetAnimActivity() == HERO_ATTACK_ACTIVITY then
		local cycle = hero:GetAnimCycle()
		local remaining = type(cycle) == "number"
				and LastHitRules.SwingRemaining(attackPoint, attackSpeed, cycle, since, hasInterval and interval or nil)
			or nil
		if remaining ~= nil then
			release = now + remaining
		end
	end
	if release == nil then
		release = now + walk + point
		if since ~= nil and hasInterval then
			release = math.max(release, lastAttack + interval)
		end
	end
	local flight = 0
	local speed = hero:GetAttackProjectileSpeed()
	if range > 320 and type(speed) == "number" and speed > 0 then
		flight = math.min(distance, range) / speed
	end
	return release - now + flight,
		creep:GetActualIncomingDamage(hero:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL),
		hasInterval and interval or nil
end

-- A unit attacking the creep as a hitter for DenyRules.DeathTime: its hit after armour, when its next hit lands
-- (its next release, GetLastAttackTime + seconds per attack and at the earliest now, plus a ranged unit's flight) and
-- its seconds per attack. A unit that has not attacked for a full attack (it just turned to the creep) is read as
-- releasing now: the early end, so a walk-in is not opened on it. precise (in-range denies, game 106 fix): an enemy
-- hero is read by X.HeroNextHit instead.
local function unitHitter(bot, creep, unit, now, precise)
	if precise and unit:IsHero() and unit:GetTeam() ~= bot:GetTeam() then
		local first, hit, perAttack = X.HeroNextHit(creep, unit, now)
		return { hit = hit, first = first, interval = perAttack, kind = "hero" }
	end
	-- A tower's interval and damage from the game files (#348); a creep's or hero's from the engine.
	local interval = Fu.TowerValues.UnitSecondsPerAttack(unit)
	local release = now
	local lastAttack = unit:GetLastAttackTime()
	if type(lastAttack) == "number" and type(interval) == "number" and interval > 0 then
		release = math.max(now, lastAttack + interval)
	end
	local flight = 0
	local speed = unit:GetAttackProjectileSpeed()
	if (unit:IsTower() or unit:GetAttackRange() > 320) and type(speed) == "number" and speed > 0 then
		flight = GetUnitToUnitDistance(unit, creep) / speed
	end
	return {
		hit = creep:GetActualIncomingDamage(Fu.TowerValues.UnitDamage(unit), DAMAGE_TYPE_PHYSICAL),
		first = release - now + flight,
		interval = interval,
		kind = hitterKind(bot, unit),
	}
end

-- Everything about to hit our creep (#71 game 105 fix): the attacks in flight (one hit each, landing at their distance
-- / speed), the enemy lane creeps and towers attacking it, and the heroes in heroes (a list; nil: none) attacking it.
-- withSelf: the bot's own attacks too (killer=); the pick leaves them out. Returns the hitters (DenyRules.DeathTime),
-- the enemy creeps' and towers' damage per second (as before: the early-swing gate and DenyRules.HeroFirst) and the
-- damage in flight from others than the bot. precise: enemy heroes read by X.HeroNextHit (in-range denies).
function X.Hitters(bot, creep, heroes, withSelf, precise)
	local now = GameTime()
	local hitters = {}
	local dps = 0
	local inFlight = 0
	for _, projectile in pairs(creep:GetIncomingTrackingProjectiles() or {}) do
		local caster = projectile.caster
		if
			projectile.is_attack
			and caster ~= nil
			and not caster:IsNull()
			and (withSelf or caster ~= bot)
			and projectile.location ~= nil
		then
			local hit = creep:GetActualIncomingDamage(Fu.TowerValues.UnitDamage(caster), DAMAGE_TYPE_PHYSICAL)
			local speed = caster:GetAttackProjectileSpeed()
			hitters[#hitters + 1] = {
				hit = hit,
				first = (type(speed) == "number" and speed > 0)
						and GetUnitToLocationDistance(creep, projectile.location) / speed
					or 0,
				kind = hitterKind(bot, caster),
			}
			if caster ~= bot then
				inFlight = inFlight + hit
			end
		end
	end
	local function add(unit, countDps)
		if Fu.IsValid(unit) and unit:GetAttackTarget() == creep and (withSelf or unit ~= bot) then
			local hitter = unitHitter(bot, creep, unit, now, precise)
			hitters[#hitters + 1] = hitter
			if countDps then
				dps = dps + hitter.hit / math.max(0.1, hitter.interval or 1)
			end
		end
	end
	for _, unit in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		add(unit, true)
	end
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		add(tower, true)
	end
	for _, hero in pairs(heroes or {}) do
		if Fu.IsValidHero(hero) then
			-- In-range (precise): enemy heroes that threaten the creep, not only GetAttackTarget==creep (game 109).
			if precise and hero:GetTeam() ~= bot:GetTeam() then
				if X.HeroThreatensCreep(hero, creep) then
					hitters[#hitters + 1] = unitHitter(bot, creep, hero, now, true)
				end
			else
				add(hero, false)
			end
		end
	end
	if withSelf and bot:GetAttackTarget() == creep then
		add(bot, false)
	end
	return hitters, dps, inFlight
end

-- When the creep dies to the other hitters (X.Hitters with heroes; our own hits not counted) and the kind of the
-- killing hit, plus the enemy creeps' and towers' damage per second and the damage in flight. Before (game 105): the
-- enemy creeps' and towers' damage per second spread evenly (LastHitRules.DeathEta), heroes left out. precise: as
-- X.Hitters. Fifth value: the creep's HP just before the killing hit (DenyRules.DeathTime).
function X.DeathEta(bot, creep, heroes, precise)
	local hitters, dps, inFlight = X.Hitters(bot, creep, heroes, false, precise)
	local death, kind, hpBefore = DenyRules.DeathTime(creep:GetHealth(), hitters)
	return death, dps, kind, inFlight, hpBefore
end

-- The damage of the enemy heroes' hits on creep that are not released yet and land within delay s (#71 game 106 fix;
-- X.HeroNextHit: its next hit, then one every s per attack). Hits already in flight are left out: the last-hit
-- prediction counts them (Fu.GetTotalAttackWillRealDamage). Read by the per-frame deny timing (info.heroHits on
-- LastHitTiming.Arm) and by the in-range pick on a creep an enemy hero kills after our hit can land.
function X.HeroHitsBefore(bot, creep, delay)
	if creep == nil or creep:IsNull() or type(delay) ~= "number" then
		return 0
	end
	local now = GameTime()
	local total = 0
	for _, hero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		-- Only a hero whose attack target is this creep, as the last-hit forecast reads allied swings (X.AllySwings).
		-- Game 188 (#71): the in-range attack-anim read (X.HeroThreatensCreep, game 109) counted the enemy Sniper's hit
		-- on denies he never hit: Sniper's hit-landed kind=deny alive=yes at t=206 / 333 / 365 forecast 5 / 48 / 15 HP
		-- before our hit, the creep had 56 / 108 / 74 (err=51 / 60 / 59, hero-hit=55 / 63 counted, killer=creep, hero=-).
		-- The anim read still decides who contests the creep (hero-first, beat); it no longer lowers the HP forecast.
		if Fu.IsValidHero(hero) and hero:GetAttackTarget() == creep then
			local first, hit, interval = X.HeroNextHit(creep, hero, now)
			if type(hit) == "number" and hit > 0 and first < delay then
				local hits = 1
				if interval ~= nil then
					hits = 1 + math.floor((delay - first) / math.max(0.1, interval))
				end
				total = total + hits * hit
			end
		end
	end
	return total
end

-- True when any visible enemy hero stands within its attack range of the creep (plus the reach margin). Used at a
-- deny's last look (game 109): a cancel then switches to a last hit and the nearby hero takes the creep (phase=off,
-- hero=-). HeroCloseRelease no longer takes it (live game 173: near-only releases mostly missed); kept for diagnostics.
function X.EnemyHeroNearCreep(bot, creep)
	if creep == nil or creep:IsNull() then
		return false
	end
	for _, hero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(hero) then
			local distance = GetUnitToUnitDistance(hero, creep)
			local range = hero:GetAttackRange() + creep:GetBoundingRadius() + HERO_REACH_MARGIN
			if distance <= range then
				return true
			end
		end
	end
	return false
end

-- Whether a visible enemy hero takes the creep before our walk-in lands (DenyRules.HeroFirst: its hits kill the creep
-- by our landing while it attacks it, or its hit lands before expect and kills the creep). enemies: the bot's visible
-- enemy heroes within 1600; dps: the enemy creeps' and towers' damage per second on the creep (X.DeathEta); inFlight:
-- the damage of the attacks in flight to it. Second value: the fastest such hero's time (nil when none was read).
function X.EnemyHeroFirst(enemies, creep, expect, dps, inFlight)
	local fastest = nil
	local bot = GetBot()
	local now = GameTime()
	for _, enemy in pairs(enemies) do
		if Fu.IsValidHero(enemy) then
			local distance = GetUnitToUnitDistance(enemy, creep)
			local range = enemy:GetAttackRange()
			-- A ranged hit's flight from where it stands in range (melee: none; same 320 cut as
			-- Fu.GetAttackProDelayTime).
			local flight = 0
			local projectileSpeed = enemy:GetAttackProjectileSpeed()
			if range > 320 and type(projectileSpeed) == "number" and projectileSpeed > 0 then
				flight = math.min(distance, range) / projectileSpeed
			end
			local attacking = enemy:GetAttackTarget() == creep
			local hitter = attacking and unitHitter(bot, creep, enemy, now) or nil
			local first, eta = DenyRules.HeroFirst({
				attacking = attacking,
				distance = distance,
				range = range,
				speed = enemy:GetCurrentMovementSpeed(),
				windup = enemy:GetAttackPoint() / math.max(0.1, enemy:GetAttackSpeed()),
				flight = flight,
				hit = creep:GetActualIncomingDamage(enemy:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL),
				hp = creep:GetHealth() - (inFlight or 0),
				dps = dps,
				first = hitter ~= nil and hitter.first or nil,
				interval = hitter ~= nil and hitter.interval or nil,
			}, expect)
			if first then
				return true, eta
			end
			if eta ~= nil and (fastest == nil or eta < fastest) then
				fastest = eta
			end
		end
	end
	return false, fastest
end

-- Creeps a deny was given up on until they die (#71 game 104): why "harassed" (a walk-in skipped under hero harass:
-- t=74 Zeus and t=372 Templar Assassin walked in on the same creep 0.5 s later, once the 2 s harass read ran out) or
-- "cancels" (DenyRules.CancelCapped: a sure deny only). A list, not a table keyed by the handle: handles compare
-- with ==.
function X.Remember(bot, creep, why)
	local list = bot._denyGivenUp or {}
	bot._denyGivenUp = list
	for _, entry in ipairs(list) do
		if entry.creep == creep then
			entry.why = why
			return
		end
	end
	list[#list + 1] = { creep = creep, why = why }
end

-- Why the deny on creep was given up (X.Remember), or nil. Drops the entries of dead creeps.
function X.Remembered(bot, creep)
	local list = bot._denyGivenUp
	if list == nil then
		return nil
	end
	local found = nil
	for i = #list, 1, -1 do
		local entry = list[i]
		if entry.creep == nil or entry.creep:IsNull() or not entry.creep:IsAlive() then
			table.remove(list, i)
		elseif entry.creep == creep then
			found = entry.why
		end
	end
	return found
end

-- Stopped swings on this deny so far: the attempt's count and the timing's (bot._lhTiming), whichever is higher.
function X.Cancels(bot, creep)
	local cancels = 0
	local attempt = bot._denyAttempt
	if attempt ~= nil and attempt.creep == creep then
		cancels = attempt.cancels or 0
	end
	local st = bot._lhTiming
	if st ~= nil and st.creep == creep then
		cancels = math.max(cancels, st.cancels or 0)
	end
	return cancels
end

-- [SHy-LH] deny-skip why=walk-late|harassed|hero-near|kept-harassed|cancels|hero-first: a deny not opened (once per
-- 3 s per bot). hero-eta= the fastest enemy hero's time to hit the creep (-1: none read; hero-first, game 106 fix: the
-- time of the enemy hero's killing hit on an in-range creep, DenyRules.InRangeHero); underway=1: a walk-in under way
-- given up (DenyRules.WalkOnSkip; its attempt ends as deny dropped).
function X.LogSkip(bot, why, creep, expect, death, heroEta, underway)
	local now = DotaTime()
	if now < (bot._denySkipLogAt or -99) then
		return
	end
	bot._denySkipLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny-skip why=%s creep-hp=%d expect=%.2f death=%.2f dist=%d pos=%d hero-eta=%.2f underway=%d",
			now,
			heroName(bot),
			why,
			creep:GetHealth(),
			expect,
			math.min(death, 99),
			GetUnitToUnitDistance(bot, creep),
			Fu.GetPosition(bot),
			heroEta or -1,
			underway and 1 or 0
		)
	)
end

-- Our swing on creep is winding up, or its release is decided (the per-frame timing owns it).
function X.SwingingOn(bot, creep)
	local st = bot._lhTiming
	return st ~= nil and st.creep == creep and (st.phase == "windup" or st.phase == "decided")
end

-- [SHy-LH] deny-hero-beat (game 106 fix): an in-range deny taken against an enemy hero's killing hit that lands after
-- ours can (DenyRules.InRangeHero "beat"), once per 3 s per bot. class= sure|early; expect= our landing if we swing
-- now; death= the hero's killing hit; hp-before= the creep's HP just before it; hit= ours.
function X.LogHeroBeat(bot, creep, class, expect, death, hpBefore, ourHit)
	local now = DotaTime()
	if now < (bot._denyHeroBeatLogAt or -99) then
		return
	end
	bot._denyHeroBeatLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny-hero-beat class=%s creep-hp=%d expect=%.2f death=%.2f hp-before=%.0f hit=%.0f pos=%d",
			now,
			heroName(bot),
			class,
			creep:GetHealth(),
			expect,
			math.min(death, 99),
			hpBefore or -1,
			ourHit or 0,
			Fu.GetPosition(bot)
		)
	)
end

-- A walk-in under way on creep that the pick gave up (game 105 fix): the attempt ends as "deny dropped" (not missed),
-- and the per-frame timing stops walking to it (a swing already ordered or winding up is left alone).
function X.DropWalk(bot, creep, why)
	local attempt = bot._denyAttempt
	if attempt ~= nil and attempt.creep == creep and attempt.dropped == nil then
		attempt.dropped = why
	end
	local st = bot._lhTiming
	if st ~= nil and st.creep == creep and st.phase == "walk" then
		LastHitTiming.Clear(bot)
	end
end

-- A walk-in to creep is under way: its attempt started as a walk-in, no attack of ours went out yet and no skip gave it
-- up.
function X.WalkUnderWay(bot, creep)
	local attempt = bot._denyAttempt
	return attempt ~= nil
		and attempt.creep == creep
		and attempt.walk
		and attempt.launchAt == nil
		and attempt.dropped == nil
end

-- The best deny among creeps (allied lane creeps), or nil. damage: the bot's hit (attack damage, Quelling Blade
-- included); attackRange: its attack range. Like the last-hit pick: every creep is classified for the moment our hit
-- would land (turn, walk, wind-up, flight): sure beats early, then the creep's value less a walk-in penalty, then the
-- hit that lands first (LastHitRules.PickScore). A walk-in that lands less than 0.3 s before the creep dies to the
-- other hitters (enemy creeps, towers and heroes, X.DeathEta), by a bot an enemy hero hit in the last 2 s (that creep
-- is given up until it dies, X.Remember), or to a creep an enemy hero takes first is left out (DenyRules.WalkInSkip).
-- A walk-in already under way is judged by DenyRules.WalkOnSkip only, and one it gives up ends as deny dropped
-- (X.DropWalk). After DenyRules.CANCEL_CAP stopped swings a creep is taken only as a sure deny. Before: only creeps
-- already within one hit, in range first, by value. In range (game 106 fix) an enemy hero attacking the creep counts
-- (DenyRules.InRangeHero): a creep its hit takes first is skipped (deny-skip why=hero-first), and one whose killing
-- hit lands after ours can is taken with its hits counted and an early swing allowed (deny-hero-beat). The pick is
-- kept on bot._denyPick for X.Order.
function X.Pick(bot, creeps, damage, attackRange)
	damage = damage - LastHitTiming.LowRoll(bot)
	local allowEarly = LastHitTiming.EarlyAllowed(bot)
	-- The heroes near the bot: read on the first deniable creep; the harass read on the first walk-in only.
	local harassed, harassRead, heroes, enemies = false, false, nil, nil
	local best = nil
	for _, creep in pairs(creeps or {}) do
		if
			Fu.IsValid(creep)
			and Fu.GetHP(creep) < DenyRules.DENY_HP
			and Fu.CanBeAttacked(creep)
			and Fu.IsDeniableLaneCreep(creep)
		then
			local distance = GetUnitToUnitDistance(bot, creep)
			local walk = distance > attackRange
			local delay = Fu.GetAttackProDelayTime(bot, creep)
			if walk then
				-- Our own walk, wind-up and flight (DenyRules.WalkExpect; game 105: Sniper's walk was not counted).
				local projectileSpeed = bot:GetAttackProjectileSpeed()
				delay = DenyRules.WalkExpect(
					delay,
					distance - attackRange,
					bot:GetCurrentMovementSpeed(),
					bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed()),
					(attackRange > 320 and type(projectileSpeed) == "number" and projectileSpeed > 0)
							and attackRange / projectileSpeed
						or 0
				)
				if not harassRead then
					harassRead = true
					harassed = bot:WasRecentlyDamagedByAnyHero(DenyRules.HARASS_SECONDS)
				end
			end
			if heroes == nil then
				enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
				heroes = {}
				for _, hero in pairs(enemies) do
					heroes[#heroes + 1] = hero
				end
				for _, hero in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
					if hero ~= bot then
						heroes[#heroes + 1] = hero
					end
				end
			end
			local predictedHp, ourHit, incomingKills =
				LastHitTiming.Predict(creep, damage, delay, LastHitTiming.TowerShotBefore(bot, creep, delay))
			-- Heroes (enemies and allies attacking it) in the death estimate. In range (game 106 fix; before: no heroes,
			-- the in-range deny was left to the per-frame timing) an enemy hero's next hit is read by X.HeroNextHit.
			local death, dps, killKind, inFlight, hpBefore = X.DeathEta(bot, creep, heroes, not walk)
			local earlyDps = dps
			-- In range, an enemy hero's hit that kills the creep (DenyRules.InRangeHero, game 106 fix): "beat" (ours can
			-- land first, with a moment when it kills): an early swing is allowed with no creep or tower on it;
			-- "hero-first": skipped below. Enemy-hero damage before ours always lowers predictedHp (game 108: only
			-- subtracting on beat left chip damage out when a creep/tower was the killing kind).
			local heroCase = nil
			if not walk then
				-- sureHit: Predict without the hero chip (InRangeHero keeps a sure read unless the hero lands first).
				local sureHit = not incomingKills and ourHit > predictedHp
				local heroDmg = X.HeroHitsBefore(bot, creep, delay)
				if heroDmg > 0 then
					predictedHp = predictedHp - heroDmg
				end
				heroCase = DenyRules.InRangeHero(delay, death, killKind, hpBefore, ourHit, sureHit)
				if heroCase == "beat" then
					earlyDps = math.max(dps, 1)
				end
			end
			local class = DenyRules.Classify(predictedHp, ourHit, incomingKills, allowEarly, earlyDps)
			if class ~= nil and heroCase == "beat" then
				X.LogHeroBeat(bot, creep, class, delay, death, hpBefore, ourHit)
			elseif class ~= nil and heroCase == "hero-first" and not X.SwingingOn(bot, creep) then
				-- A swing of ours already winding up on it (or its release decided) is left to the per-frame timing.
				class = nil
				X.LogSkip(bot, "hero-first", creep, delay, death, death, false)
			end
			-- A melee core's walk-in waits while an ally laner trades with 2+ enemy heroes (#71, game 189 0:40;
			-- DenyRules.AllyTradeSkip, lane_ally_trade.lua). A walk under way is dropped too.
			if
				class ~= nil
				and walk
				and require(GetScriptDirectory() .. "/lib/systems/lane_ally_trade").Skip(bot, creep, "pick")
			then
				class = nil
				if X.WalkUnderWay(bot, creep) then
					X.DropWalk(bot, creep, "ally-trade")
				end
			end
			-- No contested-deny gate (#71, game 188). Games 186-187 dropped an early deny (and timed a sure one with no
			-- early swing) when an enemy ranged hero could reach the creep; game 188 then had 7 denies before 10:00
			-- (16 missed, 21 deny-skip why=contested) against 13-15 in games 171-172. A deny exists to beat the enemy's
			-- last hit, so it swings early again; the hero-first skip above still drops a deny the hero lands first.
			local givenUp = X.Remembered(bot, creep)
			-- A walk-in that lands too close to the creep's death, under hero harass, or that an enemy hero beats
			-- (DenyRules.WalkInSkip, games 103-104): not opened ([SHy-LH] deny-skip). A creep skipped under harass
			-- stays skipped until it dies (why=kept-harassed). A walk-in under way goes on unless it is lost or the bot
			-- is harassed (DenyRules.WalkOnSkip, game 105).
			local underWay = walk and X.WalkUnderWay(bot, creep)
			if class ~= nil and walk and givenUp == "harassed" then
				class = nil
				X.LogSkip(bot, "kept-harassed", creep, delay, death, nil, underWay)
				if underWay then
					X.DropWalk(bot, creep, "kept-harassed")
				end
			elseif class ~= nil and walk and not LastHitTiming.SureAttack(bot, creep) then
				-- A walk-in whose attack the per-frame timing already ordered on a sure read is not skipped or dropped
				-- here (LastHitTiming.SureAttack; game 157: 21 of 22 dropped that way were lost).
				local why, heroEta = nil, nil
				if underWay then
					why = DenyRules.WalkOnSkip(delay, death, harassed)
				else
					local heroFirst
					heroFirst, heroEta = X.EnemyHeroFirst(enemies, creep, delay, dps, inFlight)
					why = DenyRules.WalkInSkip(delay, death, harassed, heroFirst)
				end
				if why ~= nil then
					class = nil
					if why == "harassed" then
						X.Remember(bot, creep, "harassed")
					end
					X.LogSkip(bot, why, creep, delay, death, heroEta, underWay)
					-- The one-timeline check (hp_timeline.lua, [SHy-LH] eta-check kind=deny at=skip): logs only.
					pcall(HpTimeline.Note, bot, creep, {
						kind = "deny",
						at = "skip",
						T = delay,
						damage = damage,
						old = why,
						oldDeath = death,
						walk = true,
					})
					if underWay then
						X.DropWalk(bot, creep, why)
					end
				end
			end
			-- Stopped CANCEL_CAP times (game 104 t=275, Sniper cancels=4 with no creep aggro): a sure deny only.
			local capped = givenUp == "cancels" or DenyRules.CancelCapped(X.Cancels(bot, creep))
			if capped and givenUp ~= "cancels" then
				X.Remember(bot, creep, "cancels")
			end
			if class == "early" and capped then
				class = nil
				X.LogSkip(bot, "cancels", creep, delay, death)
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
						allowEarly = allowEarly and not capped,
						heroBeat = heroCase == "beat",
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
	-- A walk-in given up (X.DropWalk) and ordered again starts a new attempt.
	if attempt ~= nil and attempt.creep == creep and attempt.dropped == nil then
		-- A later pick that beats an enemy hero's hit marks the attempt (game 107 fix: 2 of 20 deny-hero-beat picks
		-- printed hero=beat, the beat came after the first order on the creep).
		attempt.heroBeat = attempt.heroBeat or (pick ~= nil and pick.heroBeat) or false
		return
	end
	bot._denyAttempt = {
		creep = creep,
		at = DotaTime(),
		orderAt = GameTime(),
		hp = creep:GetHealth(),
		damage = pick ~= nil and pick.damage or bot:GetAttackDamage() - LastHitTiming.LowRoll(bot),
		delay = pick ~= nil and pick.delay or Fu.GetAttackProDelayTime(bot, creep),
		denies = bot:GetDenies(),
		walk = walk,
		early = pick ~= nil and pick.early or false,
		kind = pick ~= nil and pick.kind or LastHitRules.CreepKind(creep:GetUnitName()),
		heroBeat = pick ~= nil and pick.heroBeat or false,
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
-- Returns false (no order) for a walk-in to a creep given up under harass (X.Remember): the laning Think goes on.
function X.Order(bot, creep, attackRange)
	local pick = bot._denyPick
	if pick ~= nil and pick.creep ~= creep then
		pick = nil
	end
	local givenUp = X.Remembered(bot, creep)
	local info = {
		damage = pick ~= nil and pick.damage or bot:GetAttackDamage() - LastHitTiming.LowRoll(bot),
		allowEarly = pick ~= nil and pick.allowEarly and givenUp ~= "cancels" or false,
		walk = false,
		kind = "deny",
	}
	local distance = GetUnitToUnitDistance(bot, creep)
	-- In range (game 106 fix): the enemy heroes' coming hits on it, counted by the per-frame prediction. A walk-in
	-- keeps the old read; the next arm once in range switches it on.
	if distance <= attackRange then
		info.heroHits = X.HeroHitsBefore
	end
	if distance > attackRange and givenUp == "harassed" and not LastHitTiming.Holding(bot, creep) then
		return false
	end
	noteAttempt(bot, creep, pick, distance > attackRange)
	-- The one-timeline check (hp_timeline.lua, [SHy-LH] eta-check kind=deny at=order): logs only.
	pcall(HpTimeline.Note, bot, creep, {
		kind = "deny",
		at = "order",
		T = pick ~= nil and pick.delay or Fu.GetAttackProDelayTime(bot, creep),
		damage = info.damage,
		old = pick ~= nil and (pick.early and "early" or "sure") or "-",
		walk = distance > attackRange,
	})
	if LastHitTiming.Holding(bot, creep) then
		LastHitTiming.Arm(bot, creep, info)
		return true
	end
	if distance > attackRange then
		info.walk = true
		LastHitTiming.Arm(bot, creep, info)
		-- A ranged laner stops at range - 50, away from the enemies (#71, live game 186; lane_walk_spot.lua).
		bot:Action_MoveDirectly(
			require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot").Location(
				bot,
				creep,
				attackRange,
				"deny",
				true
			)
		)
		return true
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
		return true
	end
	LastHitTiming.Arm(bot, creep, info)
	bot:SetTarget(creep)
	bot:Action_AttackUnit(creep, true)
	return true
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
		attempt.heroHit = math.max(attempt.heroHit or 0, st.heroHitCounted or 0)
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
			return
		end
		-- killer= and phase= (game 105 fix): read at the last look while the creep lives, at most every 0.1 s.
		if now >= (attempt.killerLookAt or -99) then
			attempt.killerLookAt = now + 0.1
			local heroes = {}
			for _, enemy in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
				heroes[#heroes + 1] = enemy
			end
			for _, ally in pairs(Fu.GetNearbyHeroes(bot, 1600, false, BOT_MODE_NONE) or {}) do
				if ally ~= bot then
					heroes[#heroes + 1] = ally
				end
			end
			-- Without the bot's own hits: a got prints self, and on a miss our ordered swing would read as the killer.
			local hitters = X.Hitters(bot, creep, heroes, false)
			local _, kind = DenyRules.DeathTime(creep:GetHealth(), hitters)
			attempt.killer = kind or "none"
			if bot:GetActiveMode() ~= BOT_MODE_LANING then
				attempt.phase = "mode"
			else
				attempt.phase = (st ~= nil and st.creep == creep) and (st.phase or "off") or "off"
			end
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
	local got = bot:GetDenies() > attempt.denies
	local result = DenyRules.Result(got, attempt.cancels, attempt.dropped ~= nil)
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s deny %s expect=%.2f took=%.2f creep-hp=%d dmg=%d launch=%.2f walk=%d early=%s cancels=%d kind=%s pos=%d killer=%s phase=%s drop=%s hero=%s hero-hit=%.0f",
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
			Fu.GetPosition(bot),
			got and "self" or (attempt.killer or "none"),
			attempt.phase or "off",
			attempt.dropped or "-",
			attempt.heroBeat and "beat" or "-",
			attempt.heroHit or 0
		)
	)
end

return X
