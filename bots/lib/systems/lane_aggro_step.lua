-- Laning: drop creep aggro (#71, game 100 4:00-4:26). While enemy lane creeps hit the bot (LastHitOverlay.CreepAggro,
-- RoamRules.CreepAggroWhy: 2+ on it, or one taking more than 15% of its HP in 3s), the laning Think steps it out of
-- their acquisition range (LaneTowerRules.AggroStepSpot) for LaneTowerRules.AGGRO_STEP_TIME seconds, then the wait
-- spot brings it back. Not while the bot took the aggro on purpose (harass-and-reset, melee aggro pull): those step
-- back on their own. The API side only; the rules are in lane_tower_rules.lua (tests/test_lane_tower_rules.lua).
-- [SHy-LANE] creep-aggro-step attackers= hp= to= step= src= cleared= safe= closing= gap=  once per step start
-- [SHy-LANE] creep-aggro-end attackers= hp= lost= to=                              once per step end (did it drop?)
--   attackers= at the end: enemy lane creeps within 900 whose attack target is still the bot (also one that chases
--   and has not hit yet), so 0 means they let it go.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local LastHitOverlay = require(GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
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

local function startStep(bot, ourT1, aggro)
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
	bot._creepAggroStep = {
		untilTime = now + LaneTowerRules.AGGRO_STEP_TIME,
		to = spot.to,
		spot = Vector(spot.x, spot.y, botLoc.z),
		hp = Fu.GetHP(bot),
	}
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s creep-aggro-step attackers=%d hp=%.2f to=%s step=%d src=%s cleared=%s safe=%s closing=%s gap=%s",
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
			spot.gap ~= nil and tostring(math.floor(spot.gap)) or "-"
		)
	)
	return true
end

-- From the laning Think, after the tower exit and before the deny / last hit. ourT1: our lane T1 (may be nil or dead).
-- Returns true when it gave the order this think (the Think returns).
function X.Think(bot, ourT1)
	local now = DotaTime()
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
		if not LaneTowerRules.AggroStepStart(aggro.why, deliberate) or not startStep(bot, ourT1, aggro) then
			return false
		end
		step = bot._creepAggroStep
	end
	LastHitTiming.Clear(bot)
	bot:Action_MoveToLocation(step.spot)
	return true
end

return X
