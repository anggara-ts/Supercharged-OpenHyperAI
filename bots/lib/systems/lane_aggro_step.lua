-- Laning: drop creep aggro (#71, game 100 4:00-4:26). While enemy lane creeps hit the bot (LastHitOverlay.CreepAggro,
-- RoamRules.CreepAggroWhy: 2+ on it, or one taking more than 15% of its HP in 3s), the laning Think steps it out of
-- their acquisition range (LaneTowerRules.AggroStepSpot) for LaneTowerRules.AGGRO_STEP_TIME seconds, then the wait
-- spot brings it back. Not while the bot took the aggro on purpose (harass-and-reset, melee aggro pull): those step
-- back on their own. The API side only; the rules are in lane_tower_rules.lua (tests/test_lane_tower_rules.lua).
-- [SHy-LANE] creep-aggro-step attackers= hp= to= step= src= cleared= safe= closing= gap= ... idle= gate=  once per step
--   start (idle= s since the bot's last attack, gate=idle: a core let through by the idle rule, game 103)
-- [SHy-LANE] creep-aggro-end attackers= hp= lost= to=                              once per step end (did it drop?)
-- [SHy-LANE] creep-aggro-skip why=hp|gap|last-hit pos= hp= loss= since= lhIn= attackers= phase= idle=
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

local X = {}

-- Radius for the attackers and hazards around the bot (LastHitOverlay's AGGRO_RADIUS; enemy heroes as the laning mode).
local ATTACKER_RADIUS = 900
local HAZARD_RADIUS = 1600

-- A step whose end was not seen within this many seconds (the bot left laning mode or died meanwhile) ends silently:
-- its lost= would cover an unknown time.
local STALE_END = 0.5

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

local function startStep(bot, ourT1, aggro, gate)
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
		return false
	end
	local hazards = {}
	for _, enemyHero in ipairs(bot:GetNearbyHeroes(HAZARD_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local loc = enemyHero:GetLocation()
			hazards[#hazards + 1] = { x = loc.x, y = loc.y, range = enemyHero:GetAttackRange() }
		end
	end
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
	local home = homeOf(bot, ourT1)
	local spot = LaneTowerRules.AggroStepSpot(
		{ x = botLoc.x, y = botLoc.y },
		{ x = home.x, y = home.y },
		attackers,
		hazards
	)
	if spot == nil then
		return false
	end
	local now = DotaTime()
	bot._creepAggroLastStepAt = now
	bot._creepAggroStep = {
		untilTime = now + LaneTowerRules.AGGRO_STEP_TIME,
		to = spot.to,
		spot = Vector(spot.x, spot.y, botLoc.z),
		hp = Fu.GetHP(bot),
	}
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-aggro-step attackers=%d hp=%.2f to=%s step=%d src=%s cleared=%s safe=%s closing=%s gap=%s pos=%d loss=%.2f since=%.1f idle=%.1f gate=%s",
			now,
			shortName(bot),
			#attackers,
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
			gate.why or "-"
		)
	)
	return true
end

-- From the laning Think, after the tower exit and before the deny / last hit. ourT1: our lane T1 (may be nil or dead).
-- Returns true when it gave the order this think (the Think returns).
function X.Think(bot, ourT1)
	local now = DotaTime()
	local loss = creepLoss(bot, GameTime())
	local step = bot._creepAggroStep
	if step ~= nil and now >= step.untilTime + STALE_END then
		bot._creepAggroStep = nil
		step = nil
	elseif step ~= nil and now >= step.untilTime then
		bot._creepAggroStep = nil
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s creep-aggro-end attackers=%d hp=%.2f lost=%.2f to=%s",
				now,
				shortName(bot),
				creepsOn(bot),
				Fu.GetHP(bot),
				step.hp - Fu.GetHP(bot),
				step.to
			)
		)
		step = nil
	end
	if step == nil then
		local deliberate = bot._harassReset ~= nil or (bot._aggroBackUntil ~= nil and now < bot._aggroBackUntil)
		local aggro = LastHitOverlay.CreepAggro(bot)
		if not LaneTowerRules.AggroStepStart(aggro.why, deliberate) then
			return false
		end
		-- A core's own last-hit swing going out holds the step, once per creep (LaneTowerRules.AggroLhGrace).
		local swingCreep, swingId = swingGoingOut(bot)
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
		}
		local pass, gateWhy = LaneTowerRules.AggroStepCoreGate(gate)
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
	return true
end

return X
