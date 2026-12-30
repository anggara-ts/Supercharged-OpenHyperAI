-- Laning: our wave is gone (#386, maintainer live game 122). With no lane creep of ours left with the enemy wave in
-- front of the bot (or only one about to die: at most 2 enemy creep hits left), the bot used to stand at the lane front
-- and tank the enemy creeps until creep-aggro-step reacted, and the wait spot then walked it back in. Now it walks out of
-- their acquisition range toward our lane T1 (LaneTowerRules.AggroStepSpot, the creep-aggro step's spot with a wider
-- pad) before the hits, and holds there until our wave is back with theirs. Inside our tower's reach it stops (the tower
-- takes the wave) and the wait spot keeps it there (X.TowerHold). Not while the bot took the aggro on purpose
-- (harass-and-reset, aggro pull), while its own last-hit swing goes out, or while the last creep of ours is its deny
-- pick. Not with no visible enemy hero near: the free wave (lane_free_wave.lua) hits that wave instead. The API side only; the rules are in lane_no_wave_rules.lua (tests/test_lane_no_wave_rules.lua).
-- [SHy-LANE] t= <hero> no-wave-back wave=none|dying|losing ours= lastHp= enemies= dist= to= hp= heroes=      once per back-off start
--   (ours: our creeps with their wave, lastHp: the last one's HP or -1, enemies: their creeps near, dist: the nearest
--   one, to: the step's direction or hold); a start within 3 s of the last printed one is quiet, and so is its end
-- [SHy-LANE] t= <hero> no-wave-end why=wave-back|tower|no-enemy|free [act=fight] secs= hits= lost= hp=          once per back-off end
-- [SHy-LANE] t= <hero> no-wave-hold spot=near-creep|hug-tower|behind-tower dist= allyCreeps= why=tower|switch
--   hold=near|hug|lh-tower|behind tgt=tower|hitter|low|- toCreep= range=   (tgt: the creep the spot is aimed at, our
--   tower's own target first since #386 item 40; toCreep: the spot to it, -1 none)
--   a back-off reached our tower: the wait spot is by our lane T1 (Rules.Hold; game 176). hug-tower: no enemy hero
--   seen within 1200 for 3 s, next to the tower on its lane side, a ranged bot within reach of the creep our tower
--   shoots, else of the nearest one hitting it (hold=lh-tower; Rules.HugSpot, live game 179). An enemy hero seen:
--   near-creep, on our side of the creep the bot would hit, in range and outside every visible enemy hero's attack
--   range + 100 (Rules.NearCreepSpot, live game 180), else hug-tower when that is out of their reach, else
--   behind-tower: 300 behind it. A start within 3 s of the last printed one is quiet; why=switch: the spot kind changed
--   during the hold (at most every 3 s)
-- [SHy-LANE] t= <hero> tower-shot ...   our tower's shots during the hold against the predicted time (towerShot below)
-- [SHy-LANE] t= <hero> no-wave-hold-end why=wave|creep|time|tower secs= allyCreeps=     its end (quiet with a quiet start)
--   (hits: creep hits taken while backing, counted as HP drops seen with a creep hit in the last 0.5 s and none from a
--   hero or tower, so two hits between thinks count once; lost: share of max HP lost that way)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local WaveRules = require(GetScriptDirectory() .. "/lib/systems/lane_creep_wave_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave_rules")

local X = {}

-- Our lane creeps are looked for this far from the bot: one within OURS_RADIUS of an enemy creep up to HOLD_RADIUS away.
local OURS_SCAN = 1600
-- Enemy heroes and towers whose range the back spot avoids (lane_aggro_step.lua's HAZARD_RADIUS).
local HAZARD_RADIUS = 1600
-- Enemy heroes within this count for the walk to our tower (Rules.TOWER_HEROES).
local HEROES_RADIUS = 1200
-- Our towers within this are checked for "the bot is inside its reach".
local TOWER_SCAN = 1200
-- A back-off not seen for this many seconds (the bot left laning mode or died) is dropped without an end line.
local STALE_AFTER = 2
-- LastHitTiming phases in which the bot's own last-hit swing is going out (lane_aggro_step.lua's SWING_PHASES).
local SWING_PHASES = { windup = true, decided = true }

local function shortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function attackRangeOf(unit)
	local ok, range = pcall(function()
		return unit:GetAttackRange()
	end)
	if ok and type(range) == "number" and range > 0 then
		return range
	end
	return nil
end

-- "Back": our lane T1 while it is still between the bot and our fountain, else our fountain (lane_aggro_step.lua).
local function homeOf(bot, ourT1)
	local fountain = Fu.GetTeamFountain()
	if
		ourT1 ~= nil
		and Fu.IsValidBuilding(ourT1)
		and ourT1:IsAlive()
		and GetUnitToLocationDistance(bot, fountain) > GetUnitToLocationDistance(ourT1, fountain) + 300
	then
		return ourT1:GetLocation()
	end
	return fountain
end

local function underOurTower(bot)
	for _, tower in ipairs(bot:GetNearbyTowers(TOWER_SCAN, false) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local reach = LaneTowerRules.Reach(attackRangeOf(tower), tower:GetBoundingRadius(), bot:GetBoundingRadius())
			if GetUnitToUnitDistance(bot, tower) <= reach then
				return true
			end
		end
	end
	return false
end

local function hazardsOf(bot)
	local hazards = {}
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(HAZARD_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local loc = enemyHero:GetLocation()
			hazards[#hazards + 1] = { x = loc.x, y = loc.y, range = enemyHero:GetAttackRange() }
		end
	end
	for _, tower in ipairs(bot:GetNearbyTowers(HAZARD_RADIUS, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local loc = tower:GetLocation()
			hazards[#hazards + 1] = {
				x = loc.x,
				y = loc.y,
				range = LaneTowerRules.Reach(attackRangeOf(tower), tower:GetBoundingRadius(), bot:GetBoundingRadius()),
			}
		end
	end
	return hazards
end

-- Creep hits taken while backing (see the header): HP drops with a creep hit and no hero / tower hit.
local function countHits(bot, record)
	local health = bot:GetHealth()
	if
		health < record.health
		and bot:WasRecentlyDamagedByCreep(0.5)
		and not bot:WasRecentlyDamagedByAnyHero(0.5)
		and not bot:WasRecentlyDamagedByTower(0.5)
	then
		record.hits = record.hits + 1
		record.lost = record.lost + (record.health - health)
	end
	record.health = health
end

local function finish(bot, now, why)
	local record = bot._noWave
	bot._noWave = nil
	if record ~= nil then
		-- The creep-wave rule fights the creeps that follow the bot in for a few seconds after an end at our tower or
		-- with our wave back (LaneCreepWaveRules.AfterBack, #386 item 26); quiet ends count too.
		bot._noWaveEnd = { at = now, why = why, hp = Fu.GetHP(bot) }
	end
	if why == "free" then
		why = "free act=fight"
	end
	if record == nil or record.quiet then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s no-wave-end why=%s secs=%.1f hits=%d lost=%.2f hp=%.2f",
			now,
			shortName(bot),
			why,
			now - record.at,
			record.hits,
			record.lost / math.max(1, bot:GetMaxHealth()),
			Fu.GetHP(bot)
		)
	)
end

-- The hold behind our tower (Rules.Hold): started or kept from X.Think's Decide result, read by X.TowerHold.
local function holdEnd(bot, now, why, fresh)
	local hold = bot._noWaveHold
	bot._noWaveHold = nil
	if hold == nil or hold.quiet then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s no-wave-hold-end why=%s secs=%.1f allyCreeps=%d",
			now,
			shortName(bot),
			why,
			now - hold.at,
			fresh or 0
		)
	)
end

local function freshAllies(bot)
	local count = 0
	for _, ally in ipairs(bot:GetNearbyLaneCreeps(Rules.HOLD_WAVE_RADIUS, false) or {}) do
		if
			Fu.IsValid(ally)
			and ally:IsAlive()
			and ally:GetHealth() >= Rules.HOLD_FRESH_HP * math.max(1, ally:GetMaxHealth())
		then
			count = count + 1
		end
	end
	return count
end

-- The enemy lane creep our tower is shooting (#386 item 40): ourT1's attack target when it is one of enemyUnits (the
-- enemy lane creeps near the bot), else nil.
local function towerTarget(ourT1, enemyUnits)
	local okTarget, target = pcall(function()
		return ourT1:GetAttackTarget()
	end)
	if not okTarget or target == nil then
		return nil
	end
	for _, unit in ipairs(enemyUnits or {}) do
		if unit == target and Fu.IsValid(unit) and unit:IsAlive() then
			return unit
		end
	end
	return nil
end

-- The creep a bot holding by our tower would hit: the one our tower shoots (#386 item 40), else the enemy creep hitting
-- our tower nearest the bot, else the lowest-HP enemy creep within NEAR_TOWER of the tower. { x, y } or nil, and which
-- one it is ("tower" | "hitter" | "low" | "-").
local NEAR_TOWER = 1000
local function holdCreep(bot, ourT1, enemyUnits)
	local shot = towerTarget(ourT1, enemyUnits)
	if shot ~= nil then
		local loc = shot:GetLocation()
		return { x = loc.x, y = loc.y }, "tower"
	end
	local creep, best = nil, nil
	for _, unit in ipairs(enemyUnits or {}) do
		if Fu.IsValid(unit) and unit:IsAlive() and unit:GetAttackTarget() == ourT1 then
			local d = GetUnitToUnitDistance(bot, unit)
			if best == nil or d < best then
				local loc = unit:GetLocation()
				best, creep = d, { x = loc.x, y = loc.y }
			end
		end
	end
	if creep ~= nil then
		return creep, "hitter"
	end
	local lowest = nil
	for _, unit in ipairs(enemyUnits or {}) do
		if Fu.IsValid(unit) and unit:IsAlive() and GetUnitToUnitDistance(unit, ourT1) <= NEAR_TOWER then
			local hp = unit:GetHealth()
			if lowest == nil or hp < lowest then
				local loc = unit:GetLocation()
				lowest, creep = hp, { x = loc.x, y = loc.y }
			end
		end
	end
	return creep, creep ~= nil and "low" or "-"
end

-- The hold's spot this think: the hug spot (Rules.HugSpot) with no enemy hero seen near for HUG_HERO_MEMORY s; with one
-- seen, the near-creep spot (Rules.NearCreepSpot, live game 180), else the hug spot out of their reach, else behind the
-- tower. Returns the spot (Vector), its kind ("near-creep" | "hug-tower" | "behind-tower"), the hold note ("near" |
-- "hug" | "lh-tower" | "behind"), the creep the spot was aimed at ("tower": our tower's target, "hitter", "low", "-")
-- and the spot's distance to it (nil: none).
local function holdSpot(bot, now, ourT1, enemyUnits)
	local towerLoc = ourT1:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local towerPoint, fountainPoint = { x = towerLoc.x, y = towerLoc.y }, { x = fountain.x, y = fountain.y }
	local heroes = {}
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(Rules.HUG_HERO_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			bot._noWaveHeroAt = now
			local loc = enemyHero:GetLocation()
			heroes[#heroes + 1] = { x = loc.x, y = loc.y, range = attackRangeOf(enemyHero) or 0 }
		end
	end
	local range = attackRangeOf(bot) or 0
	local reach = range > Rules.RANGED_MIN and range - Rules.HUG_REACH_PAD or nil
	if bot._noWaveHeroAt ~= nil and now - bot._noWaveHeroAt < Rules.HUG_HERO_MEMORY then
		local aim, aimWhy = holdCreep(bot, ourT1, enemyUnits)
		local near = Rules.NearCreepSpot(aim, fountainPoint, reach, heroes)
		if near ~= nil then
			local toAim = math.sqrt((near.x - aim.x) ^ 2 + (near.y - aim.y) ^ 2)
			return Vector(near.x, near.y, towerLoc.z), "near-creep", "near", aimWhy, toAim
		end
		local hug = Rules.HugSpot(towerPoint, fountainPoint, nil, nil)
		if Rules.OutOfReach(hug.x, hug.y, heroes) then
			return Vector(hug.x, hug.y, towerLoc.z), "hug-tower", "hug"
		end
		local spot = Rules.BehindTower(towerPoint, fountainPoint)
		return Vector(spot.x, spot.y, towerLoc.z), "behind-tower", "behind"
	end
	-- A ranged bot stands within reach of the creep our tower shoots (#386 item 40), else of the nearest enemy creep
	-- hitting the tower (tgt=tower | hitter).
	local creep, tgt, maxFront = nil, "-", nil
	if reach ~= nil then
		local shot = towerTarget(ourT1, enemyUnits)
		if shot ~= nil then
			local loc = shot:GetLocation()
			creep, tgt, maxFront = { x = loc.x, y = loc.y }, "tower", Rules.LH_TOWER_MAX_FRONT
		else
			local best = nil
			for _, unit in ipairs(enemyUnits or {}) do
				if Fu.IsValid(unit) and unit:IsAlive() and unit:GetAttackTarget() == ourT1 then
					local d = GetUnitToUnitDistance(bot, unit)
					if best == nil or d < best then
						local loc = unit:GetLocation()
						best, creep, tgt = d, { x = loc.x, y = loc.y }, "hitter"
					end
				end
			end
		end
	end
	local spot, kind = Rules.HugSpot(towerPoint, fountainPoint, creep, reach, maxFront)
	local toCreep = creep ~= nil and math.sqrt((spot.x - creep.x) ^ 2 + (spot.y - creep.y) ^ 2) or nil
	return Vector(spot.x, spot.y, towerLoc.z), "hug-tower", kind, tgt, toCreep
end

-- tgt= the creep the spot is aimed at (tower: our tower's target, hitter, low, -), toCreep= the spot's distance to it
-- (-1: none), range= the bot's attack range (#386 item 40).
local function holdLine(bot, now, hold, fresh, why)
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s no-wave-hold spot=%s dist=%d allyCreeps=%d why=%s hold=%s tgt=%s toCreep=%d range=%d",
			now,
			shortName(bot),
			hold.kind,
			math.floor(GetUnitToLocationDistance(bot, hold.spot)),
			fresh,
			why,
			hold.note,
			hold.tgt or "-",
			hold.toCreep ~= nil and math.floor(hold.toCreep) or -1,
			math.floor(attackRangeOf(bot) or 0)
		)
	)
end

-- Our tower's shots during a hold (#386 item 40: predicted against actual tower-shot time). The last-hit timing puts
-- the tower's next shot at its last attack + GetSecondsPerAttack (LastHitTiming.TowerShotBefore). A new shot (a change
-- of ourT1:GetLastAttackTime()) at an enemy lane creep is compared with that:
-- [SHy-LANE] t= <hero> tower-shot target= hp= dmg= spa= gap= err= idle= travel= dist= range= inrange= hold=
--   at most every TOWER_SHOT_LOG s per bot. spa: the seconds per attack read before the shot; gap: the seconds since the
--   shot before (the actual); err: gap - spa (above 0: later than predicted); idle=1: no shot for 2 spa before (a new
--   target: err says nothing); travel: tower to creep over the projectile speed (the shot lands that long after);
--   dist / inrange: the bot to the creep and within its attack range (hp=, dmg=: the creep's HP now, one shot's damage).
local TOWER_SHOT_LOG = 2
local function towerShot(bot, ourT1, hold, enemyUnits)
	if ourT1 == nil or not Fu.IsValidBuilding(ourT1) or not ourT1:IsAlive() then
		return
	end
	local last = ourT1:GetLastAttackTime()
	if type(last) ~= "number" then
		return
	end
	local prev = hold.shot
	hold.shot = { last = last, spa = ourT1:GetSecondsPerAttack() }
	if prev == nil or last <= prev.last + 0.01 then
		return
	end
	local target = towerTarget(ourT1, enemyUnits)
	local now = DotaTime()
	if target == nil or now < (bot._towerShotLogAt or -999) then
		return
	end
	bot._towerShotLogAt = now + TOWER_SHOT_LOG
	local spa = type(prev.spa) == "number" and prev.spa or 0
	local gap = last - prev.last
	local range = attackRangeOf(bot) or 0
	local dist = GetUnitToUnitDistance(bot, target)
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s tower-shot target=%s hp=%d dmg=%d spa=%.2f gap=%.2f err=%.2f idle=%d travel=%.2f dist=%d range=%d inrange=%d hold=%s",
			now,
			shortName(bot),
			LastHitRules.CreepKind(target:GetUnitName()),
			target:GetHealth(),
			math.floor(target:GetActualIncomingDamage(ourT1:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL) or 0),
			spa,
			gap,
			gap - spa,
			gap > 2 * spa and 1 or 0,
			GetUnitToUnitDistance(ourT1, target) / math.max(1, ourT1:GetAttackProjectileSpeed() or 0),
			math.floor(dist),
			math.floor(range),
			dist <= range + (target:GetBoundingRadius() or 0) and 1 or 0,
			tostring(hold.note)
		)
	)
end

local function updateHold(bot, now, ourT1, result, enemyUnits)
	local hold = bot._noWaveHold
	if hold ~= nil and now - (hold.seenAt or -999) > STALE_AFTER then
		-- Left laning (or died) meanwhile: dropped without an end line.
		bot._noWaveHold = nil
		hold = nil
	end
	local start = result.gone == true and result.why == "tower"
	if hold == nil and not start then
		return
	end
	local towerUp = ourT1 ~= nil and Fu.IsValidBuilding(ourT1) and ourT1:IsAlive()
	local fresh = freshAllies(bot)
	local act, why = Rules.Hold({
		active = hold ~= nil,
		since = hold ~= nil and now - hold.at or nil,
		start = start,
		fresh = fresh,
		waveBack = result.why == "wave-back",
		towerUp = towerUp,
		time = now,
		lanePhase = bot.isInLanePhase,
	})
	if act == "end" then
		holdEnd(bot, now, why, fresh)
		return
	end
	local spot, kind, note, tgt, toCreep = holdSpot(bot, now, ourT1, enemyUnits)
	if act == "start" then
		local quiet = not Rules.ShouldLogStart(now, bot._noWaveHoldLogAt)
		hold = { at = now, spot = spot, kind = kind, note = note, quiet = quiet, tgt = tgt, toCreep = toCreep }
		bot._noWaveHold = hold
		if not quiet then
			bot._noWaveHoldLogAt = now
			holdLine(bot, now, hold, fresh, why)
		end
	elseif hold ~= nil then
		local changed = hold.kind ~= kind or hold.note ~= note
		hold.spot, hold.kind, hold.note, hold.tgt, hold.toCreep = spot, kind, note, tgt, toCreep
		if changed and not hold.quiet and Rules.ShouldLogStart(now, bot._noWaveHoldLogAt) then
			bot._noWaveHoldLogAt = now
			holdLine(bot, now, hold, fresh, "switch")
		end
	end
	if hold ~= nil then
		hold.seenAt = now
		pcall(towerShot, bot, ourT1, hold, enemyUnits)
	end
end

-- From the laning Think, right after the free wave (which hits an enemy wave no enemy hero guards) and before the deny
-- and last hits. ctx: { ourT1 (our lane T1, may be nil), inExitZone (function: is this location back inside the enemy
-- tower the bot just walked out of), exitSpot (function: that zone's exit spot), denyPick (function: the deny pick or
-- nil) }. Returns true when it gave the order this think (the Think returns).
function X.Think(bot, ctx)
	local now = DotaTime()
	if bot._noWave ~= nil and now - (bot._noWaveSeenAt or -999) > STALE_AFTER then
		bot._noWave = nil
	end
	bot._noWaveSeenAt = now
	local record = bot._noWave
	if record ~= nil then
		countHits(bot, record)
	end
	-- Enemy creeps first: with none near, nothing else is looked up.
	local enemyUnits, enemies, enemyHit = {}, {}, 0
	local hps, attacks = {}, {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(Rules.HOLD_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			enemyUnits[#enemyUnits + 1] = creep
			enemies[#enemies + 1] = {
				dist = GetUnitToUnitDistance(bot, creep),
				acquire = LaneTowerRules.AggroAcquire(LastHitRules.CreepKind(creep:GetUnitName())),
			}
			enemyHit = math.max(enemyHit, creep:GetAttackDamage() or 0)
			hps[#hps + 1] = creep:GetHealth()
			attacks[#attacks + 1] = {
				damage = creep:GetAttackDamage() or 0,
				secondsPerAttack = creep:GetSecondsPerAttack() or 1,
			}
		end
	end
	local s = { enemies = enemies, ours = {}, enemyHit = enemyHit, active = record ~= nil }
	if #enemyUnits > 0 then
		local radius = s.active and Rules.HOLD_RADIUS or Rules.START_RADIUS
		local lastOurs = nil
		for _, ally in ipairs(bot:GetNearbyLaneCreeps(OURS_SCAN, false) or {}) do
			if Fu.IsValid(ally) and ally:IsAlive() then
				for index, creep in ipairs(enemyUnits) do
					if enemies[index].dist <= radius and GetUnitToUnitDistance(ally, creep) <= Rules.OURS_RADIUS then
						s.ours[#s.ours + 1] = { hp = ally:GetHealth() }
						lastOurs = ally
						break
					end
				end
			end
		end
		-- A visible enemy hero near; its last-hit damage moves the dying line of our creeps.
		s.heroHit = 0
		s.heroes = 0
		for _, enemyHero in ipairs(bot:GetNearbyHeroes(HAZARD_RADIUS, true, BOT_MODE_NONE) or {}) do
			if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
				s.guarded = true
				s.heroHit = math.max(s.heroHit, enemyHero:GetAttackDamage() or 0)
				if GetUnitToUnitDistance(bot, enemyHero) <= HEROES_RADIUS then
					s.heroes = s.heroes + 1
				end
			end
		end
		local hit = math.max(enemyHit, s.heroHit)
		local theirsNear = 0
		for index = 1, #enemyUnits do
			if enemies[index].dist <= radius then
				theirsNear = theirsNear + 1
			end
		end
		-- A creep of ours above the dying line: how long it has been there (a running back-off ends on a real wave).
		-- A losing wave (Rules.Losing) counts as gone here too.
		local goneNow = Rules.WaveGone(s.ours, hit) or Rules.Losing(#s.ours, theirsNear, s.guarded)
		if goneNow then
			if record ~= nil then
				record.realAt = nil
			end
		elseif record ~= nil then
			record.realAt = record.realAt or now
			s.realFor = now - record.realAt
		end
		-- No enemy hero near: does the laner win against this wave (the creep-wave rule's fight answer)?
		if not s.guarded and goneNow then
			local nearHps, nearAttacks = {}, {}
			for index = 1, #enemyUnits do
				if enemies[index].dist <= radius then
					nearHps[#nearHps + 1] = hps[index]
					nearAttacks[#nearAttacks + 1] = attacks[index]
				end
			end
			local act = WaveRules.Decide({
				pos = 1,
				hp = Fu.GetHP(bot),
				attackers = #nearHps,
				heroNear = false,
				inReach = true,
				killSecs = WaveRules.KillSecs(nearHps, bot:GetAttackDamage() or 0, bot:GetSecondsPerAttack() or 1.7),
				dieSecs = WaveRules.DieSecs(bot:GetHealth(), nearAttacks, bot:GetArmor() or 0),
			}, nil, now)
			s.wins = act == "fight"
		end
		s.underTower = goneNow and underOurTower(bot)
		s.deliberate = bot._harassReset ~= nil or (bot._aggroBackUntil ~= nil and now < bot._aggroBackUntil)
		local timing = bot._lhTiming
		s.swingOut = bot._lhOwn ~= nil
			or (timing ~= nil and SWING_PHASES[timing.phase] == true and Fu.IsValid(timing.creep))
		-- The deny pick only for a last creep that counts as dying (the pick times the deny and logs: not every think).
		if #s.ours == 1 and ctx.denyPick ~= nil and Rules.WaveGone(s.ours, math.max(enemyHit, s.heroHit or 0)) then
			local pick = ctx.denyPick()
			s.denyLast = pick ~= nil
				and pick == lastOurs
				and not (ctx.inExitZone ~= nil and ctx.inExitZone(pick:GetLocation()))
		end
	end
	local result = Rules.Decide(s)
	pcall(updateHold, bot, now, ctx.ourT1, result, enemyUnits)
	bot._noWaveTowerAt = nil
	if result.act == nil then
		if result.gone and result.why == "tower" then
			-- Under our tower with no wave of ours: the wait spot holds the bot here (X.TowerHold).
			bot._noWaveTowerAt = now
		end
		if record ~= nil then
			finish(bot, now, result.why or "-")
		end
		return false
	end
	if result.act == "pause" then
		-- Another rule orders this think: the next hold stops the bot again.
		if record ~= nil then
			record.stopped = false
		end
		return false
	end
	local botLoc = bot:GetLocation()
	local to, spot = "hold", botLoc
	if result.act == "back" then
		local attackers = {}
		for index, creep in ipairs(enemyUnits) do
			if enemies[index].dist <= Rules.HOLD_RADIUS then
				local loc = creep:GetLocation()
				attackers[#attackers + 1] = { x = loc.x, y = loc.y, acquire = enemies[index].acquire + Rules.BACK_PAD }
			end
		end
		local home = homeOf(bot, ctx.ourT1)
		local option = LaneTowerRules.AggroStepSpot(
			{ x = botLoc.x, y = botLoc.y },
			{ x = home.x, y = home.y },
			attackers,
			hazardsOf(bot)
		)
		if result.toTower then
			-- Two enemy heroes near a gone or losing wave: all the way back under our tower (it ends with why=tower).
			to, spot = "tower", home
		elseif option ~= nil then
			to, spot = option.to, Vector(option.x, option.y, botLoc.z)
		else
			to, spot = "home", home
		end
		if ctx.inExitZone ~= nil and ctx.inExitZone(spot) and ctx.exitSpot ~= nil then
			to, spot = "tower-exit", ctx.exitSpot()
		end
	end
	if record == nil then
		local quiet = not Rules.ShouldLogStart(now, bot._noWaveLogAt)
		record = { at = now, health = bot:GetHealth(), hits = 0, lost = 0, quiet = quiet }
		bot._noWave = record
		bot._noWaveEnd = nil
		if not quiet then
			bot._noWaveLogAt = now
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s no-wave-back wave=%s ours=%d lastHp=%d enemies=%d dist=%d to=%s hp=%.2f heroes=%d",
					now,
					shortName(bot),
					tostring(result.wave),
					#s.ours,
					result.lastHp ~= nil and math.floor(result.lastHp) or -1,
					result.near,
					math.floor(result.nearest or -1),
					to,
					Fu.GetHP(bot),
					s.heroes or 0
				)
			)
		end
	end
	-- A hold stops the bot once and then gives no order (#386 item 3: standing still keeps Inner Peace and Meld); a step
	-- back orders the move every think (the enemy wave marches).
	if result.act == "back" then
		record.stopped = false
		LastHitTiming.Clear(bot)
		bot:Action_MoveToLocation(spot)
	elseif not record.stopped then
		record.stopped = true
		LastHitTiming.Clear(bot)
		bot:Action_MoveToLocation(spot)
	end
	return true
end

-- The wait spot at the end of the laning Think while our wave is gone and the bot stands under our tower: its own
-- place (else the lane front walks it back out to the enemy wave, and the back-off starts again). nil otherwise.
-- The second value is the hold's note ("near" | "hug" | "lh-tower" | "behind"; nil without a hold): lane_wait_still.lua
-- gives the last-hit spots (near, lh-tower) no random offset (#386 item 40).
function X.TowerHold(bot)
	-- After a back-off reached our tower: by our lane T1 until our next wave is there (Rules.Hold, game 176; the hug
	-- spot, live game 179).
	local hold = bot._noWaveHold
	if hold ~= nil and hold.spot ~= nil and hold.seenAt == DotaTime() then
		return hold.spot, hold.note
	end
	if bot._noWaveTowerAt ~= nil and bot._noWaveTowerAt == DotaTime() then
		return bot:GetLocation(), nil
	end
	return nil, nil
end

-- A creep fight or creep-aggro step (lane_aggro_step.lua) gave the order this think, so the laning Think returned before
-- X.Think: a running tower hold is kept, not dropped as stale after STALE_AFTER s. The fight right after a back-off at
-- our tower (#386 item 26, LaneCreepWaveRules.AfterBack) runs up to 5 s there; the next X.Think looks at the hold again.
function X.KeepHold(bot)
	local hold = bot._noWaveHold
	local now = DotaTime()
	if hold ~= nil and now - (hold.seenAt or -999) <= STALE_AFTER then
		hold.seenAt = now
	end
end

return X
