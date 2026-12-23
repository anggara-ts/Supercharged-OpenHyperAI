-- Laning: drop creep aggro (#71, game 100 4:00-4:26). While enemy lane creeps hit the bot (LastHitOverlay.CreepAggro,
-- RoamRules.CreepAggroWhy: 2+ on it, or one taking more than 15% of its HP in 3s), the laning Think steps it out of
-- their acquisition range (LaneTowerRules.AggroStepSpot) for LaneTowerRules.AGGRO_STEP_TIME seconds, then the wait
-- spot brings it back. Not while the bot took the aggro on purpose (harass-and-reset, melee aggro pull): those step
-- back on their own. The API side only; the rules are in lane_tower_rules.lua (tests/test_lane_tower_rules.lua).
-- [SHy-LANE] creep-aggro-step attackers= hp= to= step= src= cleared= safe= closing= gap= ... idle= gate= lane=  once per step
--   start (idle= s since the bot's last attack, gate=idle: a core let through by the idle rule, game 103)
-- [SHy-LANE] creep-aggro-end attackers= hp= lost= to= ext= secs=                    once per step end (did it drop?)
--   ext= times the step went on because a creep still hit the bot (#386, AggroStepExtend), secs= the whole step
-- [SHy-LANE] creep-hit-back act=start target= creepHp= hits= attackers= hp= pos= role=core|support why= coreDist=  once per hit-back (#386)
-- [SHy-LANE] creep-hit-back act=end why=slower|hero|hp|reach|hold|deliberate secs= attackers= hp= lost=
-- [SHy-LANE] creep-wave act=fight|leave why= back= backSecs= creeps= killSecs= dieSecs= hp= role=core|support   on each change
--   of the choice (#386); why=after-back|risky: within 5 s of a no-wave-end why=tower|wave-back (back=, backSecs=)
-- [SHy-LANE] support-farm act=start|end why= coreDist= ...   a support alone in the lane plays it like a core (#386, on change)
-- [SHy-LANE] creep-wave-end act= secs= lost= killed=    killed= the creeps on the bot at the start minus those now
--   One owner for a hit laner: lane_creep_wave_rules.lua decides fight or leave and holds it 2s; a leave is never
--   skipped by the core gate (no idle gap while creeps hit it). bot._creepWave = { act, at, ... } is that state.
-- [SHy-LANE] creep-aggro-skip why=hp|gap|last-hit|overridden-<why> pos= hp= loss= since= lhIn= attackers= phase= idle=
--   a core's step not taken, every 3s (phase= the last-hit timing's phase, - when none)
--   attackers= at the end: enemy lane creeps within 900 whose attack target is still the bot (also one that chases
--   and has not hit yet), so 0 means they let it go.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitOverlay = require(GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
-- LastHitTiming phases in which the bot's own last-hit swing is going out (game 102, #223): a wind-up being watched
-- or a release decided. Not "hold" (standing after a cancel), "walk" or "attack" (no swing yet).
local SWING_PHASES = { windup = true, decided = true }
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local FreeWaveRules = require(GetScriptDirectory() .. "/lib/systems/lane_free_wave_rules")
local WaveRules = require(GetScriptDirectory() .. "/lib/systems/lane_creep_wave_rules")
local NoWave = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave")

local X = {}

-- Radius for the attackers and hazards around the bot (LastHitOverlay's AGGRO_RADIUS; enemy heroes as the laning mode).
local ATTACKER_RADIUS = 900
local HAZARD_RADIUS = 1600

-- A step whose end was not seen within this many seconds (the bot left laning mode or died meanwhile) ends silently:
-- its lost= would cover an unknown time.
local STALE_END = 0.5
-- A hit-back creep this far past the bot's attack range is out of reach (the attack order would walk into the wave).
local HITBACK_REACH_PAD = 150
-- A hit-back not seen for this many seconds (the bot left laning mode or died) ends silently.
local HITBACK_STALE = 1
-- The fight / leave choice (creep-wave) ends this many seconds after the last creep was on the bot, or when the laning
-- Think did not run for WAVE_STALE seconds (the bot was in another mode).
local WAVE_END_GAP = 1.5
local WAVE_STALE = 3
-- A support alone in the lane (#386, live game on build 7132d75, LaneCreepWaveRules.SupportFarm): looked at again at most every
-- SUPPORT_LOOK seconds (two hero scans per support; a core walking back in is seen within this).
local SUPPORT_LOOK = 0.25
-- Its creep-aggro step goes back along its lane (LaneTowerRules.AggroStepSpot laneOnly) toward a point this far behind
-- where it stands on the lane path, while no enemy hero is a hazard; not when it is more than LANE_FAR from the path.
local LANE_HOME_DIST = 1000
local LANE_FAR = 2500
local LANES = {}
if LANE_TOP ~= nil then
	LANES[LANE_TOP], LANES[LANE_MID], LANES[LANE_BOT] = true, true, true
end

local function shortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function creepsOn(bot)
	local count = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(ATTACKER_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			count = count + 1
		end
	end
	return count
end

-- "Back": our lane T1 while it is still between the bot and our fountain, else our fountain.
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

-- HP samples for the creeps' damage over LaneTowerRules.AGGRO_LOSS_WINDOW (reset by a hero or tower hit, so only
-- creep damage counts).
local function creepLoss(bot, now)
	local samples = bot._aggroStepHp
	if samples == nil or bot:WasRecentlyDamagedByAnyHero(1.0) or bot:WasRecentlyDamagedByTower(1.0) then
		samples = {}
		bot._aggroStepHp = samples
	end
	samples[#samples + 1] = { t = now, hp = bot:GetHealth() }
	while #samples > 1 and now - samples[1].t > LaneTowerRules.AGGRO_LOSS_WINDOW + 0.2 do
		table.remove(samples, 1)
	end
	if not bot:WasRecentlyDamagedByCreep(LaneTowerRules.AGGRO_LOSS_WINDOW) then
		return 0
	end
	return LaneTowerRules.AggroLoss(samples, now, bot:GetMaxHealth())
end

-- The bot's last-hit swing going out now (#223, game 102: only a wind-up or a decided release, never a hold after a
-- cancel): its creep and the swing's id (its wind-up start), else nil. The state is the previous frame's.
local function swingGoingOut(bot)
	local st = bot._lhTiming
	if st == nil or not SWING_PHASES[st.phase] or not Fu.IsValid(st.creep) then
		return nil, nil
	end
	return st.creep, st.windupAt or GameTime()
end

local function logSkip(bot, now, why, gate)
	if now < (bot._creepAggroSkipLogAt or -999) then
		return
	end
	bot._creepAggroSkipLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-aggro-skip why=%s pos=%d hp=%.2f loss=%.2f since=%.1f lhIn=%.1f attackers=%d phase=%s idle=%.1f",
			now,
			shortName(bot),
			why,
			gate.pos or -1,
			gate.hp or -1,
			gate.loss or 0,
			gate.sinceStep or -1,
			gate.lastHitIn ~= nil and math.min(gate.lastHitIn, 99) or -1,
			gate.attackers or 0,
			bot._lhTiming ~= nil and tostring(bot._lhTiming.phase) or "-",
			math.min(gate.sinceAttack or -1, 99)
		)
	)
end

local function attackRangeOf(unit, default)
	local ok, range = pcall(function()
		return unit:GetAttackRange()
	end)
	if ok and type(range) == "number" and range > 0 then
		return range
	end
	return default
end

-- A unit's number from a method (pcall-guarded), else default.
local function numberOf(unit, method, default)
	local ok, value = pcall(function()
		return unit[method](unit)
	end)
	if ok and type(value) == "number" then
		return value
	end
	return default
end

local function flatDist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- A point on the bot's lane path LANE_HOME_DIST behind where it stands (toward our fountain's end of the lane, as
-- GlyphLeave.LanePoint in ability_item_usage_generic.lua), else nil and why ("no-lane" | "far").
local function laneHome(bot)
	-- The laning mode's lane (mode_laning_generic.lua botLane: by position, the assigned lane only in LAN mode).
	local lane = Fu.GetExpectedLane(bot)
	if not LANES[lane] then
		return nil, "no-lane"
	end
	local along = GetAmountAlongLane(lane, bot:GetLocation())
	if along == nil or type(along.amount) ~= "number" then
		return nil, "no-lane"
	end
	if (along.distance or 0) > LANE_FAR then
		return nil, "far"
	end
	local fountain = Fu.GetTeamFountain()
	local here = GetLocationAlongLane(lane, along.amount)
	local lower = GetLocationAlongLane(lane, math.max(0, along.amount - 0.05))
	local upper = GetLocationAlongLane(lane, math.min(1, along.amount + 0.05))
	local sign = flatDist(lower, fountain) <= flatDist(upper, fountain) and -1 or 1
	local point = here
	for step = 0.01, 0.3, 0.01 do
		local at = math.max(0, math.min(1, along.amount + sign * step))
		point = GetLocationAlongLane(lane, at)
		if at <= 0 or at >= 1 or flatDist(point, here) >= LANE_HOME_DIST then
			break
		end
	end
	return point, nil
end

-- A support alone in the lane plays it like a core (#386, LaneCreepWaveRules.SupportFarm): bot._supportFarm = { on,
-- at, why, coreDist, lookAt, lh, dn, heroAt }. One line on each change:
-- [SHy-LANE] support-farm act=start why=no-core coreDist= hp= pos=
-- [SHy-LANE] support-farm act=end why=core|hero|hp coreDist= heroDist= secs= lh= dn= hp=   (lh= / dn= gained meanwhile)
local function supportFarm(bot, now)
	local pos = Fu.GetPosition(bot)
	if pos <= 3 then
		return nil
	end
	local st = bot._supportFarm
	if st == nil then
		st = { on = false, lookAt = -999 }
		bot._supportFarm = st
	end
	if now < st.lookAt then
		return st
	end
	st.lookAt = now + SUPPORT_LOOK
	local coreDist = nil
	for _, ally in ipairs(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and ally ~= bot and not ally:IsIllusion() and Fu.IsCore(ally) then
			local d = GetUnitToUnitDistance(bot, ally)
			if coreDist == nil or d < coreDist then
				coreDist = d
			end
		end
	end
	local heroDist = nil
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(WaveRules.SUPPORT_HERO_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local d = GetUnitToUnitDistance(bot, enemyHero)
			if heroDist == nil or d < heroDist then
				heroDist = d
			end
		end
	end
	if heroDist ~= nil then
		st.heroAt = now
	end
	local on, why = WaveRules.SupportFarm({
		pos = pos,
		hp = Fu.GetHP(bot),
		coreDist = coreDist,
		heroDist = heroDist,
		heroSeenAgo = st.heroAt ~= nil and now - st.heroAt or nil,
		on = st.on,
	})
	st.coreDist = coreDist
	if on ~= st.on then
		if on then
			st.at, st.lh, st.dn = now, bot:GetLastHits(), bot:GetDenies()
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s support-farm act=start why=%s coreDist=%d hp=%.2f pos=%d",
					now,
					shortName(bot),
					why,
					coreDist ~= nil and math.floor(coreDist) or -1,
					Fu.GetHP(bot),
					pos
				)
			)
		else
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s support-farm act=end why=%s coreDist=%d heroDist=%d secs=%.1f lh=%d dn=%d hp=%.2f",
					now,
					shortName(bot),
					why,
					coreDist ~= nil and math.floor(coreDist) or -1,
					heroDist ~= nil and math.floor(heroDist) or -1,
					now - (st.at or now),
					bot:GetLastHits() - (st.lh or bot:GetLastHits()),
					bot:GetDenies() - (st.dn or bot:GetDenies()),
					Fu.GetHP(bot)
				)
			)
		end
		st.on = on
	end
	st.why = why
	return st
end

local function supportFarmOn(bot)
	return bot._supportFarm ~= nil and bot._supportFarm.on == true
end

-- The step spot from where the bot stands now (LaneTowerRules.AggroStepSpot), or nil (no creep on it). A support
-- (pos 4-5) with no enemy hero among the hazards steps back along its lane (laneOnly, #386 live game on build 7132d75).
local function stepSpot(bot, ourT1)
	local attackers = {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(ATTACKER_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			local loc = creep:GetLocation()
			attackers[#attackers + 1] = {
				x = loc.x,
				y = loc.y,
				acquire = LaneTowerRules.AggroAcquire(LastHitRules.CreepKind(creep:GetUnitName())),
			}
		end
	end
	if #attackers == 0 then
		return nil, 0
	end
	local hazards = {}
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(HAZARD_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local loc = enemyHero:GetLocation()
			hazards[#hazards + 1] = { x = loc.x, y = loc.y, range = enemyHero:GetAttackRange() }
		end
	end
	local home, laneOnly, laneWhy = nil, false, "-"
	-- Only enemy heroes are in hazards yet (the towers come below): a tower in reach makes the lane step "unsafe" instead.
	if #hazards == 0 and Fu.GetPosition(bot) >= 4 then
		home, laneWhy = laneHome(bot)
		laneOnly = home ~= nil
		laneWhy = laneWhy or "-"
	end
	home = home or homeOf(bot, ourT1)
	for _, tower in ipairs(bot:GetNearbyTowers(HAZARD_RADIUS, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okRange, rawRange = pcall(function()
				return tower:GetAttackRange()
			end)
			local loc = tower:GetLocation()
			hazards[#hazards + 1] = {
				x = loc.x,
				y = loc.y,
				range = LaneTowerRules.Reach(
					okRange and rawRange or nil,
					tower:GetBoundingRadius(),
					bot:GetBoundingRadius()
				),
			}
		end
	end
	local botLoc = bot:GetLocation()
	local spot = LaneTowerRules.AggroStepSpot(
		{ x = botLoc.x, y = botLoc.y },
		{ x = home.x, y = home.y },
		attackers,
		hazards,
		laneOnly
	)
	if spot ~= nil and spot.lane == nil then
		-- Why the lane-bound step was not tried: "-" (a core, or an enemy hero among the hazards), "no-lane", "far".
		spot.lane = laneWhy
	end
	return spot, #attackers
end

local function startStep(bot, ourT1, aggro, gate)
	local spot, count = stepSpot(bot, ourT1)
	if spot == nil then
		return false
	end
	local botLoc = bot:GetLocation()
	local now = DotaTime()
	bot._creepAggroLastStepAt = now
	bot._creepHitBackSinceStep = false
	bot._creepAggroStep = {
		startAt = now,
		untilTime = now + LaneTowerRules.AGGRO_STEP_TIME,
		to = spot.to,
		spot = Vector(spot.x, spot.y, botLoc.z),
		hp = Fu.GetHP(bot),
		ext = 0,
	}
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-aggro-step attackers=%d hp=%.2f to=%s step=%d src=%s cleared=%s safe=%s closing=%s gap=%s pos=%d loss=%.2f since=%.1f idle=%.1f gate=%s lane=%s",
			now,
			shortName(bot),
			count,
			Fu.GetHP(bot),
			spot.to,
			spot.step,
			tostring(aggro.why),
			tostring(spot.cleared),
			tostring(spot.safe),
			tostring(spot.closing),
			spot.gap ~= nil and tostring(math.floor(spot.gap)) or "-",
			gate.pos or -1,
			gate.loss or 0,
			gate.sinceStep or -1,
			math.min(gate.sinceAttack or -1, 99),
			gate.why or "-",
			tostring(spot.lane or "-")
		)
	)
	return true
end

-- Hit back (#386, LaneCreepWaveRules.Decide): the rule's input and the creep to hit (the lowest-HP one on the bot
-- within its attack range + HITBACK_REACH_PAD).
local function hitBackState(bot)
	local count, target, targetHp = 0, nil, nil
	local hps, attacks = {}, {}
	local reach = attackRangeOf(bot, 150) + HITBACK_REACH_PAD
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(ATTACKER_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			count = count + 1
			hps[#hps + 1] = creep:GetHealth()
			attacks[#attacks + 1] = {
				damage = numberOf(creep, "GetAttackDamage", 20),
				secondsPerAttack = numberOf(creep, "GetSecondsPerAttack", 1),
			}
			if
				Fu.CanBeAttacked(creep)
				and GetUnitToUnitDistance(bot, creep) <= reach
				and (targetHp == nil or creep:GetHealth() < targetHp)
			then
				target, targetHp = creep, creep:GetHealth()
			end
		end
	end
	-- "Set to punish": lane_free_wave.lua's threat (an enemy hero within his attack range + HERO_PAD of the bot).
	local heroNear = false
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(HAZARD_RADIUS, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and GetUnitToUnitDistance(bot, enemyHero) <= attackRangeOf(enemyHero, 150) + FreeWaveRules.HERO_PAD
		then
			heroNear = true
			break
		end
	end
	return {
		pos = Fu.GetPosition(bot),
		hp = Fu.GetHP(bot),
		attackers = count,
		heroNear = heroNear,
		inReach = target ~= nil,
		lowestHits = targetHp ~= nil and targetHp / math.max(1, bot:GetAttackDamage()) or nil,
		killSecs = WaveRules.KillSecs(
			hps,
			numberOf(bot, "GetAttackDamage", 0),
			numberOf(bot, "GetSecondsPerAttack", 1.7)
		),
		dieSecs = WaveRules.DieSecs(bot:GetHealth(), attacks, numberOf(bot, "GetArmor", 0)),
		supportFarm = supportFarmOn(bot),
		-- A no-wave back-off just ended at our tower or with our wave back (#386 item 26, LaneCreepWaveRules.AfterBack).
		afterBack = WaveRules.AfterBack(bot._noWaveEnd, DotaTime(), Fu.GetHP(bot)),
	},
		target
end

-- The held fight / leave choice and its log (one line per change; creep-wave-end when the creeps are off the bot).
local function endWave(bot, now, s)
	local wave = bot._creepWave
	bot._creepWave = nil
	if wave == nil then
		return
	end
	local on = s ~= nil and s.attackers or creepsOn(bot)
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-wave-end act=%s secs=%.1f lost=%.2f killed=%d",
			now,
			shortName(bot),
			wave.act,
			now - wave.startAt,
			wave.hp - Fu.GetHP(bot),
			math.max(0, wave.creeps - on)
		)
	)
end

local function logWave(bot, now, act, why, s)
	local wave = bot._creepWave
	if act == nil then
		return
	end
	if wave ~= nil and wave.act == act then
		wave.seenAt = now
		return
	end
	if wave == nil then
		wave = { startAt = now, hp = Fu.GetHP(bot), creeps = s.attackers }
		bot._creepWave = wave
	end
	wave.act, wave.at, wave.seenAt = act, now, now
	-- back= / backSecs=: the bot's last no-wave back-off end (why, seconds ago), - / 99 when none (#386 item 26).
	local back = bot._noWaveEnd
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-wave act=%s why=%s back=%s backSecs=%.1f creeps=%d killSecs=%.1f dieSecs=%.1f hp=%.2f role=%s",
			now,
			shortName(bot),
			act,
			why,
			back ~= nil and tostring(back.why) or "-",
			back ~= nil and math.min(99, now - (back.at or now)) or 99,
			s.attackers,
			math.min(s.killSecs, 99),
			math.min(s.dieSecs, 99),
			Fu.GetHP(bot),
			s.supportFarm and "support" or "core"
		)
	)
end

local function endHitBack(bot, now, why, s)
	local active = bot._creepHitBack
	bot._creepHitBack = nil
	if active == nil then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-hit-back act=end why=%s secs=%.1f attackers=%d hp=%.2f lost=%.2f",
			now,
			shortName(bot),
			why,
			now - active.at,
			s ~= nil and s.attackers or creepsOn(bot),
			Fu.GetHP(bot),
			active.hp - Fu.GetHP(bot)
		)
	)
end

-- Returns true when it gave the attack order this think. aggro: LastHitOverlay.CreepAggro; deliberate: the bot took
-- the aggro on purpose; swing: a last-hit swing of the bot's own is going out (it goes on, the hit-back waits).
local function hitBack(bot, now, aggro, deliberate, swing)
	local active = bot._creepHitBack
	if active ~= nil and now - active.seenAt > HITBACK_STALE then
		bot._creepHitBack = nil
		active = nil
	end
	if aggro.why == nil and active == nil then
		return false
	end
	if deliberate then
		endHitBack(bot, now, "deliberate")
		endWave(bot, now)
		return false
	end
	local s, target = hitBackState(bot)
	local act, why = WaveRules.Decide(s, bot._creepWave, now)
	logWave(bot, now, act, why, s)
	if act ~= "fight" then
		endHitBack(bot, now, why, s)
		return false
	end
	if swing then
		if active ~= nil then
			active.seenAt = now
		end
		return false
	end
	if active == nil then
		active = { at = now, hp = Fu.GetHP(bot) }
		bot._creepHitBack = active
		-- role=support why=no-core: a support alone in the lane (#386 live game on build 7132d75); coreDist= its nearest core (-1: none).
		local farm = s.supportFarm and bot._supportFarm or nil
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s creep-hit-back act=start target=%s creepHp=%d hits=%.1f attackers=%d hp=%.2f pos=%d role=%s why=%s coreDist=%d",
				now,
				shortName(bot),
				(string.gsub(target:GetUnitName(), "npc_dota_", "")),
				target:GetHealth(),
				s.lowestHits,
				s.attackers,
				s.hp,
				s.pos or -1,
				farm ~= nil and "support" or "core",
				farm ~= nil and tostring(farm.why) or "-",
				farm ~= nil and farm.coreDist ~= nil and math.floor(farm.coreDist) or -1
			)
		)
	end
	active.seenAt = now
	bot._creepHitBackSinceStep = true
	LastHitTiming.Clear(bot)
	bot:Action_AttackUnit(target, true)
	return true
end

-- From the laning Think, after the tower exit and before the deny / last hit. ourT1: our lane T1 (may be nil or dead).
-- Returns true when it gave the order this think (the Think returns).
function X.Think(bot, ourT1)
	local now = DotaTime()
	local loss = creepLoss(bot, GameTime())
	supportFarm(bot, now)
	local step = bot._creepAggroStep
	local wave = bot._creepWave
	if wave ~= nil then
		-- The choice ends when no creep has been on the bot for WAVE_END_GAP s, or this was not called for a while.
		local onBot = creepsOn(bot)
		if onBot > 0 then
			wave.lastOn = now
		end
		if now - wave.seenAt > WAVE_STALE or now - (wave.lastOn or wave.startAt) > WAVE_END_GAP then
			endWave(bot, now, { attackers = onBot })
		else
			wave.seenAt = now
		end
	end
	if step ~= nil and now >= step.untilTime + STALE_END then
		bot._creepAggroStep = nil
		step = nil
	elseif step ~= nil and now >= step.untilTime then
		-- Still hit: the step goes on from a new spot (#386, LaneTowerRules.AggroStepExtend), else it ends.
		local onBot = creepsOn(bot)
		local spot = nil
		if LaneTowerRules.AggroStepExtend(onBot, now - (step.startAt or now)) then
			spot = stepSpot(bot, ourT1)
		end
		if spot ~= nil then
			step.untilTime = math.min(
				now + LaneTowerRules.AGGRO_STEP_TIME,
				(step.startAt or now) + LaneTowerRules.AGGRO_STEP_MAX_TIME
			)
			step.spot = Vector(spot.x, spot.y, bot:GetLocation().z)
			step.to = spot.to
			step.ext = (step.ext or 0) + 1
		else
			bot._creepAggroStep = nil
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s creep-aggro-end attackers=%d hp=%.2f lost=%.2f to=%s ext=%d secs=%.1f",
					now,
					shortName(bot),
					onBot,
					Fu.GetHP(bot),
					step.hp - Fu.GetHP(bot),
					step.to,
					step.ext or 0,
					now - (step.startAt or now)
				)
			)
			step = nil
		end
	end
	if step == nil then
		local deliberate = bot._harassReset ~= nil or (bot._aggroBackUntil ~= nil and now < bot._aggroBackUntil)
		local aggro = LastHitOverlay.CreepAggro(bot)
		local swingCreep, swingId = swingGoingOut(bot)
		-- A core (or a support alone in the lane, supportFarm) hit by enemy lane creeps with no enemy hero set to punish hits
		-- back when it kills them clearly faster (#386, LaneCreepWaveRules.Decide).
		if hitBack(bot, now, aggro, deliberate, swingCreep ~= nil) then
			-- The laning Think returns before the no-wave rule: keep its tower hold (#386 item 26).
			NoWave.KeepHold(bot)
			return true
		end
		if not LaneTowerRules.AggroStepStart(aggro.why, deliberate) then
			return false
		end
		-- The choice is "leave": the step is never skipped by the core gate (no idle gap with creeps on the bot).
		local leaving = bot._creepWave ~= nil and bot._creepWave.act == "leave"
		-- A core's own last-hit swing going out holds the step, once per creep (LaneTowerRules.AggroLhGrace).
		local exempt, grace = LaneTowerRules.AggroLhGrace(bot._creepAggroLhGrace, swingCreep, swingId)
		bot._creepAggroLhGrace = grace
		local gate = {
			pos = Fu.GetPosition(bot),
			hp = Fu.GetHP(bot),
			loss = loss,
			attackers = aggro.attackers,
			sinceStep = bot._creepAggroLastStepAt ~= nil and now - bot._creepAggroLastStepAt or nil,
			lastHitIn = exempt and 0 or nil,
			sinceAttack = GameTime() - bot:GetLastAttackTime(),
			hitBack = bot._creepHitBackSinceStep == true,
			supportFarm = supportFarmOn(bot),
		}
		local pass, gateWhy = LaneTowerRules.AggroStepCoreGate(gate)
		if not pass and leaving then
			pass, gateWhy = true, "wave"
			logSkip(bot, now, "overridden-" .. tostring(select(2, LaneTowerRules.AggroStepCoreGate(gate))), gate)
		end
		if not pass then
			logSkip(bot, now, gateWhy, gate)
			return false
		end
		gate.why = gateWhy
		if not startStep(bot, ourT1, aggro, gate) then
			return false
		end
		step = bot._creepAggroStep
	end
	LastHitTiming.Clear(bot)
	bot:Action_MoveToLocation(step.spot)
	NoWave.KeepHold(bot)
	return true
end

return X
