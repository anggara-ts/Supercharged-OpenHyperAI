-- Laning: engage an enemy laner when our wave has won (#71, maintainer game 103: "when laning, can bot engage when ally
-- creeps won the wave and many remaining near enemy heroes?"). Before, the laning harass only hit a hero already in
-- attack range, and nothing walked in because our creeps had killed theirs.
-- The API side only; the gates are LaneHarassRules.WaveWonBlock / EngageBlock / EngageStop / EngageOldStops /
-- HoldDesire (lane_harass_rules.lua, tests/test_lane_harass_rules.lua). The laning Think calls X.Think in two places:
-- early when bot._waveEngage is set (game 109: otherwise last-hit / deny / creep-aggro / tower-exit stole every
-- Action_AttackUnit and engages ended hit=no, e.g. SB 6.4s at dist=378), and later after last hit / deny / tower
-- punish to *start* a new engage (a pending last hit still goes first on the start). GetDesire calls X.Watch (before
-- its dead return), which ends an engage the laning Think no longer runs, and X.HoldDesire, which holds the laning
-- desire while an engage runs (maintainer 2026-12-03: "hold engage until it kill a hero or retreat (when chasing under
-- tower or enemy got backup)").
-- [SHy-HARASS] engage why=wave-won allyCreeps= covering= enemyCreeps= target= hp= targetHp= dist= allies= enemies= targetCreeps=
--   nearBot= nearTarget= enemiesNear=
--   walk=
--   once per start; walk= how far the target stood past our attack range (game 110 fix: ENGAGE_MAX_WALK 300);
--   enemyCreeps= within 800 of the bot (the start gate), targetCreeps= within 800 of the target (the
--   wave read's start count); nearBot=a/b nearTarget=c/d: our / their lane creeps within 800 of the bot and of the
--   target (maintainer 2026-12-03: which count predicts a won trade); enemiesNear= the enemy heroes near the bot or
--   the target (the backup end's start count)
-- [SHy-HARASS] engage-hold target= raw= held=
--   once per engage, the first time the hold lifts the laning desire (raw: the laning mode's own desire)
-- [SHy-HARASS] engage-end why= target= dur= hp= targetHp= traded= hit= hits= enemyCreeps= start= low= ownCreeps= src=
--   mode= enemiesNear= enemiesStart= hold= would= nearBot= nearTarget= nearBot0= nearTarget0= lost= back=
--   once per end. why= is one of the maintainer's ends: kill (the target died), retreat (HP under 45%, or the retreat
--   mode won), tower (the chase reached the enemy tower), backup (another enemy hero came, or theirs outnumber ours);
--   tower and backup wait for a hit on him or ENGAGE_HIT_GRACE (game 108: otherwise the walk into the T1 margin ended
--   the engage in under 1 s with hit=no). Else attack (the attack mode took over: a duel-take, the fight goes on there,
--   so traded= is only its start), target (alive but out of sight), death (the bot died), mode (another mode won over
--   the hold: mode= names it), time (the 20 s guard).
--   Game 186: trade-lost (the bot lost 0.15 more HP ratio than the target) and hp (under 50% with two enemy heroes
--   by the bot); LaneHarassRules.EngageStop.
--   Live game 187: pushed-out (the pushed-lane outing holds the core) and tower (the target or our attack spot in an
--   enemy tower's zone, no grace: a hero hit from there draws the tower; kill exception in lane_tower_reach.lua), both
--   read by Watch (LaneHarassRules.EngageWatchStop), so they hold while another step owns the laning Think.
-- [SHy-HARASS] engage-idle target= dist= range= since= hits=
--   once per engage: the target in reach and no attack order from the engage for 1.5 s (live game 187).
--   enemyCreeps= start= low=: the enemy lane creeps within 800 of the target at the last look / the start / the fewest
--   since; ownCreeps= src=: our lane creeps within 700 of the target or of the bot at the last look and where they
--   stood (target / bot / split / none). would=: the old stops that would have ended it and when (creeps@1.2,wave@3.0;
--   - for none): only read since the maintainer's decision. nearBot0= nearTarget0=: the counts at the start.
--   traded= the target's HP ratio lost (from his last seen HP; all of it when he died) minus ours (above 0: we won the
--   trade); hits= our attacks released on the target (GetAttackTarget() was him), hit= yes when 1 or more.
--   lost= how often the target went out of sight (or not attackable) and the bot walked to his last-seen spot; back=
--   how often he was seen again within ENGAGE_FOG_WALK (game 110 fix: why=target now comes after that walk).
-- [SHy-HARASS] engage-fog target= dist= hits=
--   each time the target goes out of sight after a hit on him: the bot walks to where he was last seen (dist= from
--   there) for ENGAGE_FOG_WALK seconds, then the engage ends why=target unless he is seen again (game 110 fix). Game
--   111 fix: with hits=0 the engage ends why=target at once (no walk); a fog walk also ends why=retreat when HP has
--   fallen by ENGAGE_FOG_HP_DROP from the start (Zeus t=499 fog-walk hits=0 → death t=504).
-- [SHy-HARASS] engage-skip why= target= allyCreeps= covering= enemyCreeps= hp= targetHp= partnerHp= pairTheirs= pairOurs=
--   targetWave=
--   our wave won next to a hero but a gate stopped the engage; every 10s at most. why=pair / why=target-wave are the
--   game 107 fix's start gates (LaneHarassRules.PairBlocks, ENGAGE_TARGET_WAVE_CREEPS); partnerHp=- when no other enemy
--   hero stands within 900 of the target. The engage line prints the same reads (targetWave= pairTheirs= pairOurs=).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LaneHarassRules = require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local EngageDisable = require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable")
local CoverCount = require(GetScriptDirectory() .. "/lib/systems/lane_cover_count")
-- Live game 187: no hero attack that would draw an enemy tower (lane_tower_reach.lua, with its kill exception).
local TowerReach = require(GetScriptDirectory() .. "/lib/systems/lane_tower_reach")

local X = {}

-- Enemy lane creeps are counted within this of the bot (the laning mode's enemyLaneCreeps radius), heroes within 1600
-- (its nearbyEnemies radius).
local ENEMY_CREEP_RADIUS = 800
local HERO_RADIUS = 1600
-- The lane creep lists the reads take, so a target 1000+ from the bot still has his creeps counted (the API's largest
-- nearby radius).
local READ_LIST_RADIUS = 1600
-- An enemy hero this close to the target counts as near for the backup end, even when he is out of the bot's 1600.
local BACKUP_TARGET_RADIUS = 1200
-- A hero this close to one of our towers counts as under it (the tower's attack range plus this margin).
local OWN_TOWER_MARGIN = 100
local SKIP_LOG_GAP = 10
-- Live game 187: the engage's tower read runs this often (seconds) from Watch.
local TOWER_LOOK = 0.2

local function isLaneCreep(unit)
	local name = unit:GetUnitName() or ""
	return string.find(name, "npc_dota_creep_", 1, true) ~= nil or string.find(name, "_siege", 1, true) ~= nil
end

-- The target-wave read (game 107 fix): enemy lane creeps within ENGAGE_TARGET_WAVE_RADIUS of the target, from every
-- enemy creep we see (GetUnitList, asked once per think: enemyCreepList). His next wave comes from beyond him, 1800-2400
-- from the bot, out of the bot's 1600 creep list. A creep in fog is not counted.
local function targetWaveCount(enemyCreepList, target)
	local radius = LaneHarassRules.ENGAGE_TARGET_WAVE_RADIUS
	local count = 0
	for _, creep in pairs(enemyCreepList or {}) do
		if Fu.IsValid(creep) and isLaneCreep(creep) and GetUnitToUnitDistance(creep, target) <= radius then
			count = count + 1
		end
	end
	return count
end

-- The pair read (game 107 fix): the highest HP ratio of the other enemy heroes within ENGAGE_PAIR_RADIUS of the target
-- (nil when none; one we do not see reads 1, healthy), the enemy heroes there (the target included) and our heroes
-- within ENGAGE_PAIR_ALLY_RADIUS of him (the bot always counted).
local function pairReads(bot, target)
	local targetPid = target:GetPlayerID()
	local partnerHp, theirs = nil, 1
	for _, enemyHero in pairs(Fu.GetEnemiesNearLoc(target:GetLocation(), LaneHarassRules.ENGAGE_PAIR_RADIUS)) do
		if enemyHero:GetPlayerID() ~= targetPid then
			theirs = theirs + 1
			local hp = enemyHero:CanBeSeen() and Fu.GetHP(enemyHero) or 1
			if partnerHp == nil or hp > partnerHp then
				partnerHp = hp
			end
		end
	end
	local botPid = bot:GetPlayerID()
	local ours = 1
	for _, ally in pairs(Fu.GetAlliesNearLoc(target:GetLocation(), LaneHarassRules.ENGAGE_PAIR_ALLY_RADIUS)) do
		if ally:GetPlayerID() ~= botPid then
			ours = ours + 1
		end
	end
	return partnerHp, theirs, ours
end
local OLD_STOP_NAMES = { "creeps", "wave", "far" }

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

-- Our lane creeps for the creeps read (game 106 fix): within ENGAGE_CREEP_RADIUS of the target or of the bot, each
-- creep once. Returns that count and src= (LaneHarassRules.EngageCreepSource: which side holds it).
local function ownCreepsForRead(allyLaneCreeps, bot, target)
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

-- The creep reads around the bot and the target, from the 1600 lists: our / their lane creeps within
-- ENGAGE_READ_RADIUS of each ("a/b" strings for nearBot= / nearTarget=), and their creeps within ENGAGE_WAVE_RADIUS of
-- the target (the wave read).
local function creepReads(bot, target)
	local ours = bot:GetNearbyLaneCreeps(READ_LIST_RADIUS, false)
	local theirs = bot:GetNearbyLaneCreeps(READ_LIST_RADIUS, true)
	local radius = LaneHarassRules.ENGAGE_READ_RADIUS
	local nearBot = string.format("%d/%d", countNear(ours, bot, radius), countNear(theirs, bot, radius))
	local nearTarget = string.format("%d/%d", countNear(ours, target, radius), countNear(theirs, target, radius))
	return nearBot, nearTarget, countNear(theirs, target, LaneHarassRules.ENGAGE_WAVE_RADIUS)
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

-- The enemy heroes near the bot (its 1600 list) or within BACKUP_TARGET_RADIUS of the target, each once (by player
-- ID; illusions are left out by both lists). The backup end compares it with the count at the start.
local function enemiesNear(nearbyEnemies, target)
	local seen, count = {}, 0
	local function add(enemyHero)
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local key = enemyHero:GetPlayerID()
			if not seen[key] then
				seen[key] = true
				count = count + 1
			end
		end
	end
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		add(enemyHero)
	end
	if Fu.IsValidHero(target) then
		for _, enemyHero in pairs(Fu.GetEnemiesNearLoc(target:GetLocation(), BACKUP_TARGET_RADIUS)) do
			add(enemyHero)
		end
	end
	return count
end

-- The target out of sight comes back with a new handle (docs/BOT_API_RUNTIME.md: an enemy handle can read null out of
-- vision while he lives): the visible, attackable hero with his player ID (not an illusion), else nil.
local function refindTarget(nearbyEnemies, targetPid)
	if targetPid == nil or targetPid < 0 then
		return nil
	end
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and enemyHero:GetPlayerID() == targetPid
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and Fu.CanBeAttacked(enemyHero)
		then
			return enemyHero
		end
	end
	return nil
end

-- The target died: IsHeroAlive on his player ID (an enemy handle can read null out of vision while he lives,
-- docs/BOT_API_RUNTIME.md), else a live handle that reads dead.
local function targetDead(engage)
	if engage.targetPid ~= nil and engage.targetPid >= 0 then
		local ok, alive = pcall(IsHeroAlive, engage.targetPid)
		if ok and alive ~= nil then
			return not alive
		end
	end
	local target = engage.target
	return target ~= nil and not target:IsNull() and not target:IsAlive()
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

-- The first time each old stop would have ended the engage (seconds since the start), for would=.
local function noteOldStops(engage, reads, elapsed)
	for _, name in ipairs(reads) do
		if engage.wouldAt[name] == nil then
			engage.wouldAt[name] = elapsed
		end
	end
end

local function wouldText(engage)
	local parts = {}
	for _, name in ipairs(OLD_STOP_NAMES) do
		if engage.wouldAt[name] ~= nil then
			parts[#parts + 1] = string.format("%s@%.1f", name, engage.wouldAt[name])
		end
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- One engage ends: the line with its effect, and the cooldown before the next.
local function finish(bot, why)
	local engage = bot._waveEngage
	if engage ~= nil and bot:IsAlive() then
		noteHit(bot, engage)
	end
	bot._waveEngage = nil
	-- The 20s guard is only a re-check: an engage that is still good may start again at once.
	bot._waveEngageNextAt = DotaTime() + (why == "time" and 0 or LaneHarassRules.ENGAGE_COOLDOWN)
	if engage == nil then
		return
	end
	-- The target's HP as last seen (an enemy handle reads null out of vision while he lives), 0 once he died.
	local targetHp = engage.targetHpLast
	if why == "kill" or targetDead(engage) then
		targetHp = 0
	end
	local hp = Fu.GetHP(bot)
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s engage-end why=%s target=%s dur=%.1f hp=%.2f targetHp=%.2f traded=%.2f hit=%s hits=%d enemyCreeps=%d start=%d low=%d ownCreeps=%d src=%s mode=%d enemiesNear=%d enemiesStart=%d hold=%s would=%s nearBot=%s nearTarget=%s nearBot0=%s nearTarget0=%s lost=%d back=%d",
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
			engage.ownCreepsSrc or "-",
			bot:GetActiveMode() or -1,
			engage.enemiesNow or -1,
			engage.enemiesStart or -1,
			engage.holdLogged and "yes" or "no",
			wouldText(engage),
			engage.nearBot or "-",
			engage.nearTarget or "-",
			engage.nearBot0 or "-",
			engage.nearTarget0 or "-",
			engage.lost or 0,
			engage.back or 0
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
		if not targetOk and not targetDead(engage) then
			local refound = refindTarget(nearbyEnemies, engage.targetPid)
			if refound ~= nil then
				engage.target, target, targetOk = refound, refound, true
			end
		end
		if not targetOk and Fu.IsValidHero(target) then
			-- Seen but not attackable (invulnerable, ethereal): walk to where he stands now.
			engage.lastLoc = target:GetLocation()
		end
		local elapsed = now - engage.at
		if targetOk then
			if engage.inFog then
				engage.back = (engage.back or 0) + 1
			end
			engage.inFog = nil
			engage.lostAt = nil
			engage.lastLoc = target:GetLocation()
			engage.nearBot, engage.nearTarget, engage.targetCreepsNow = creepReads(bot, target)
			engage.targetCreepsLow = math.min(engage.targetCreepsLow, engage.targetCreepsNow)
			engage.ownCreeps, engage.ownCreepsSrc = ownCreepsForRead(allyLaneCreeps, bot, target)
			engage.enemiesNow = enemiesNear(nearbyEnemies, target)
			noteOldStops(
				engage,
				LaneHarassRules.EngageOldStops({
					allyCreeps = engage.ownCreeps,
					hits = engage.hits,
					elapsed = elapsed,
					enemyCreeps = engage.targetCreepsNow,
					enemyCreepsLow = engage.targetCreepsLow,
					walk = math.max(0, GetUnitToUnitDistance(bot, target) - attackRange),
				}),
				elapsed
			)
		end
		local dead = targetDead(engage)
		-- Fog walk only after a hit (game 111: Zeus hits=0 fog-walk fed). hits=0 skips the walk log and ends below.
		if not targetOk and not dead and engage.hits >= 1 and not engage.inFog then
			-- Out of sight after a hit: walk to where he was last seen for ENGAGE_FOG_WALK (game 110 fix). Watch may
			-- have seen it first (it runs every frame): its lostAt stays.
			engage.inFog = true
			engage.lostAt = engage.lostAt or now
			engage.lost = (engage.lost or 0) + 1
			print(
				string.format(
					"[SHy-HARASS] t=%.0f %s engage-fog target=%s dist=%d hits=%d",
					now,
					shortName(bot),
					engage.targetName,
					engage.lastLoc ~= nil and GetUnitToLocationDistance(bot, engage.lastLoc) or -1,
					engage.hits
				)
			)
		end
		local why = LaneHarassRules.EngageStop({
			targetDead = dead,
			targetOk = targetOk,
			lostFor = engage.lostAt ~= nil and now - engage.lostAt or 0,
			hp = Fu.GetHP(bot),
			hp0 = engage.hp0,
			targetHp0 = targetOk and engage.targetHp0 or nil,
			targetHp = targetOk and Fu.GetHP(target) or nil,
			safeTarget = targetOk and safeToHarass(target),
			enemies = engage.enemiesNow or engage.enemiesStart,
			enemiesStart = engage.enemiesStart,
			enemiesByBot = enemies,
			allies = allies,
			elapsed = elapsed,
			hits = engage.hits,
		})
		if why ~= nil then
			finish(bot, why)
			return false
		end
		if not targetOk then
			if engage.lastLoc ~= nil then
				bot:Action_MoveToLocation(engage.lastLoc)
			end
			return true
		end
		engage.targetHpLast = Fu.GetHP(target)
		-- One disable on him first (maintainer, game 171; lane_engage_disable.lua): while it winds up, no attack order.
		local okDisable, casting = pcall(EngageDisable.Think, bot, engage, target)
		if okDisable and casting then
			engage.orderAt = now
			return true
		end
		if not okDisable and not engage.disableErr then
			engage.disableErr = true
			print(
				string.format(
					"[SHy-HARASS] t=%.0f %s engage-disable-error error=%s",
					now,
					shortName(bot),
					tostring(casting)
				)
			)
		end
		bot:Action_AttackUnit(target, true)
		engage.orderAt = now
		return true
	end
	local best, bestState, skipWhy, skipTarget, skipState = nil, nil, nil, nil, nil
	local timedHit = Fu.IsValid(LastHitTiming.TimedHit(bot))
	local cooldownReady = now >= (bot._waveEngageNextAt or -999)
	-- Every enemy creep we see, asked once and only when a hero passes the wave part (the target-wave read).
	local enemyCreepList = nil
	-- Our creeps level with the bot or ahead of it (#71, maintainer after game 177): creeps behind the bot don't cover an
	-- engage. lane_cover_count.lua; the skip / engage lines print covering= next to allyCreeps= (now the covering ones).
	local coverCreeps = CoverCount.Filter(bot, allyLaneCreeps)
	for _, enemyHero in pairs(nearbyEnemies or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and Fu.CanBeAttacked(enemyHero) then
			local allyCreeps = countNear(coverCreeps, enemyHero, LaneHarassRules.ENGAGE_CREEP_RADIUS)
			local allyCreepsAll = countNear(allyLaneCreeps, enemyHero, LaneHarassRules.ENGAGE_CREEP_RADIUS)
			-- The wave part first: the tower reads below only for a hero our wave has won next to.
			local waveBlock = LaneHarassRules.WaveWonBlock(now, allyCreeps, enemyCreeps)
			if
				waveBlock ~= nil
				and skipWhy == nil
				and LaneHarassRules.WaveWonBlock(now, allyCreepsAll, enemyCreeps) == nil
			then
				-- Won by the plain count, not by the creeps that cover the bot: they stand behind it.
				skipWhy, skipTarget = "covering", enemyHero
				skipState = {
					allyCreeps = allyCreeps,
					allyCreepsAll = allyCreepsAll,
					enemyCreeps = enemyCreeps,
					hp = Fu.GetHP(bot),
					targetHp = Fu.GetHP(enemyHero),
					pairTheirs = 0,
					pairOurs = 0,
					targetWave = -1,
				}
			end
			if waveBlock == nil then
				enemyCreepList = enemyCreepList or GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}
				local partnerHp, pairTheirs, pairOurs = pairReads(bot, enemyHero)
				local state = {
					time = now,
					allyCreeps = allyCreeps,
					allyCreepsAll = allyCreepsAll,
					enemyCreeps = enemyCreeps,
					hp = Fu.GetHP(bot),
					enemies = enemies,
					allies = allies,
					safeTarget = safeToHarass(enemyHero),
					towerNear = (TowerReach.HeroAttackBlocked(bot, enemyHero, attackRange)),
					underOurTower = underOurTower(bot, enemyHero),
					walk = math.max(0, GetUnitToUnitDistance(bot, enemyHero) - attackRange),
					timedHit = timedHit,
					cooldownReady = cooldownReady,
					targetHp = Fu.GetHP(enemyHero),
					partnerHp = partnerHp,
					pairTheirs = pairTheirs,
					pairOurs = pairOurs,
					targetWave = targetWaveCount(enemyCreepList, enemyHero),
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
					"[SHy-HARASS] t=%.0f %s engage-skip why=%s target=%s allyCreeps=%d covering=%d enemyCreeps=%d hp=%.2f targetHp=%.2f partnerHp=%s pairTheirs=%d pairOurs=%d targetWave=%d",
					now,
					shortName(bot),
					skipWhy,
					shortName(skipTarget),
					skipState.allyCreepsAll or skipState.allyCreeps,
					skipState.allyCreeps,
					skipState.enemyCreeps,
					skipState.hp,
					skipState.targetHp,
					skipState.partnerHp ~= nil and string.format("%.2f", skipState.partnerHp) or "-",
					skipState.pairTheirs,
					skipState.pairOurs,
					skipState.targetWave
				)
			)
		end
		return false
	end
	local nearBot, nearTarget, targetCreeps = creepReads(bot, best)
	local enemiesStart = enemiesNear(nearbyEnemies, best)
	bot._waveEngage = {
		target = best,
		targetName = shortName(best),
		targetPid = best:GetPlayerID(),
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
		enemiesStart = enemiesStart,
		enemiesNow = enemiesStart,
		nearBot0 = nearBot,
		nearTarget0 = nearTarget,
		nearBot = nearBot,
		nearTarget = nearTarget,
		wouldAt = {},
		lastLoc = best:GetLocation(),
		lost = 0,
		back = 0,
		orderAt = now,
	}
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s engage why=wave-won allyCreeps=%d covering=%d enemyCreeps=%d target=%s hp=%.2f targetHp=%.2f dist=%d allies=%d enemies=%d targetCreeps=%d nearBot=%s nearTarget=%s enemiesNear=%d targetWave=%d pairTheirs=%d pairOurs=%d walk=%d",
			now,
			shortName(bot),
			bestState.allyCreepsAll or bestState.allyCreeps,
			bestState.allyCreeps,
			bestState.enemyCreeps,
			shortName(best),
			bestState.hp,
			Fu.GetHP(best),
			GetUnitToUnitDistance(bot, best),
			bestState.allies,
			bestState.enemies,
			targetCreeps,
			nearBot,
			nearTarget,
			enemiesStart,
			bestState.targetWave,
			bestState.pairTheirs,
			bestState.pairOurs,
			bestState.walk
		)
	)
	bot:Action_AttackUnit(best, true)
	return true
end

-- From GetDesire (every mode), before its dead return: an engage the laning Think no longer runs ends here. why=death
-- when the bot died, why=attack when the attack mode took over (a duel-take: the fight goes on there), why=retreat when
-- the retreat mode won or HP fell under ENGAGE_END_HP, why=mode when another mode won over the hold (mode= on the
-- line), why=time past the guard (last hits kept the Think busy), why=kill when the target died,
-- why=target when he has been out of sight for ENGAGE_FOG_WALK (game 110 fix).
function X.Watch(bot)
	local engage = bot._waveEngage
	if engage == nil then
		return
	end
	if not bot:IsAlive() then
		finish(bot, "death")
		return
	end
	noteHit(bot, engage)
	local mode = bot:GetActiveMode()
	if mode ~= BOT_MODE_LANING then
		finish(bot, mode == BOT_MODE_ATTACK and "attack" or mode == BOT_MODE_RETREAT and "retreat" or "mode")
	elseif Fu.GetHP(bot) < LaneHarassRules.ENGAGE_END_HP then
		finish(bot, "retreat")
	elseif DotaTime() - engage.at > LaneHarassRules.ENGAGE_MAX_TIME + 1 then
		finish(bot, "time")
	elseif targetDead(engage) then
		finish(bot, "kill")
	elseif not Fu.IsValidHero(engage.target) then
		-- Out of sight: no fog walk without a hit (game 111); else Think walks to his last-seen spot and the end
		-- comes after ENGAGE_FOG_WALK (game 110).
		if (engage.hits or 0) < 1 then
			finish(bot, "target")
		else
			engage.lostAt = engage.lostAt or DotaTime()
			local hp = Fu.GetHP(bot)
			if hp < LaneHarassRules.ENGAGE_END_HP then
				finish(bot, "retreat")
			elseif (engage.hp0 - hp) >= LaneHarassRules.ENGAGE_FOG_HP_DROP then
				finish(bot, "retreat")
			elseif DotaTime() - engage.lostAt >= LaneHarassRules.ENGAGE_FOG_WALK then
				finish(bot, "target")
			end
		end
	else
		X.WatchInSight(bot, engage)
	end
end

-- Live game 187: the frame stops while the target is in sight (LaneHarassRules.EngageWatchStop), run from Watch, so they
-- hold even when another step owns the laning Think (lane_pushed's outing ran before it at t=126-137 and the engage's
-- own stops never ran). Also the engage-idle line: the target in reach and no attack order from the engage.
--   [SHy-HARASS] t= <hero> engage-idle target= dist= range= since= hits=   once per engage
function X.WatchInSight(bot, engage)
	local now = DotaTime()
	local target = engage.target
	local attackRange = bot:GetAttackRange() or 0
	local dist = GetUnitToUnitDistance(bot, target)
	local pushed = bot._lanePushed
	-- The tower read (several tower handles and damage reads) at most every TOWER_LOOK seconds; the frames between keep
	-- the last answer.
	if now >= (engage.towerLookAt or -999) then
		engage.towerLookAt = now + TOWER_LOOK
		engage.towerNear = (TowerReach.HeroAttackBlocked(bot, target, attackRange))
	end
	local why = LaneHarassRules.EngageWatchStop({
		pushedOut = pushed ~= nil and now - (pushed.seenAt or -999) <= 2,
		towerNear = engage.towerNear,
	})
	if why ~= nil then
		finish(bot, why)
		return
	end
	if not engage.idleLogged and LaneHarassRules.EngageIdle(dist, attackRange, now - (engage.orderAt or engage.at)) then
		engage.idleLogged = true
		print(
			string.format(
				"[SHy-HARASS] t=%.0f %s engage-idle target=%s dist=%d range=%d since=%.1f hits=%d",
				now,
				shortName(bot),
				engage.targetName,
				dist,
				attackRange,
				now - (engage.orderAt or engage.at),
				engage.hits
			)
		)
	end
end

-- From GetDesire, after the laning mode's own desire (raw): the desire to return while an engage runs, or nil to keep
-- raw (LaneHarassRules.HoldDesire). The first lift of an engage prints engage-hold.
function X.HoldDesire(bot, raw)
	local engage = bot._waveEngage
	if engage == nil then
		return nil
	end
	local held = LaneHarassRules.HoldDesire(raw, DotaTime(), Fu.GetHP(bot), bot.isInLanePhase)
	if held ~= nil and not engage.holdLogged then
		engage.holdLogged = true
		print(
			string.format(
				"[SHy-HARASS] t=%.0f %s engage-hold target=%s raw=%.2f held=%.2f",
				DotaTime(),
				shortName(bot),
				engage.targetName,
				raw,
				held
			)
		)
	end
	return held
end

return X
