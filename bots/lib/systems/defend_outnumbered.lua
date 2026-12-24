-- A defence that counts the enemy heroes it cannot see (#294, game 243; the rules, their numbers and the evidence
-- are in bots/lib/systems/defend_outnumbered_rules.lua). bots/lib/systems/defend.lua calls it at two points:
--   DefendOutnumbered.LaneWaveSkip  LaneDefendThink (T1 / T2) with no enemy hero in sight: outnumbered by the heroes
--                                   seen near the tower, the bot waits behind the tower instead of walking to the wave.
--   DefendOutnumbered.RimStep       the high-ground step at a lane rim: outnumbered, hg-fight becomes hg-back.
-- Logs (each when a run starts, then at most every 5s per bot):
--   [SHy-DEFEND] lane-wave-skip why=fog-outnumbered lane= tier= seen= fog= ours= tp= margin= act=back|hold|hit target=
--   [SHy-DEFEND] hg-fight-leash lane= act=fall-back|fall-back-wait why=outnumbered|held enemies= seen= allies= tp=
--     margin= heroesAtRim= toSpot=
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
local NativeOperators = require(GetScriptDirectory() .. "/lib/vendor/native_operators")
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered_rules")

local DefendOutnumbered = { Rules = Rules }
local vectorAdd = NativeOperators.add
-- A line again after LOG_EVERY seconds of the same run; a run ends after RUN_GAP seconds without the rule.
local LOG_EVERY = 5
local RUN_GAP = 2

local function HeroName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- Should the line print? Once when a run starts or its key changes, then every LOG_EVERY seconds. state: the bot's
-- table for this line.
local function ShouldLog(state, key, now)
	local due = key ~= state.key or now - (state.lastAt or -999) > RUN_GAP or now - (state.logAt or -999) >= LOG_EVERY
	state.key, state.lastAt = key, now
	if due then
		state.logAt = now
	end
	return due
end

-- The enemies counted at loc: seen near it in the last SEEN_RECENT seconds (seen, for the log) and in the last FOG_SEEN
-- seconds (fog, the count the rules use). 0, 0 before the team's first danger map snapshot.
local function EnemyCounts(loc)
	local snap = DangerMap.Snapshot()
	if snap == nil or snap.enemies == nil or loc == nil then
		return 0, 0
	end
	return Rules.Count(snap.enemies, loc.x, loc.y, Rules.FOG_RADIUS, DangerMap.Rules.SEEN_RECENT),
		Rules.Count(snap.enemies, loc.x, loc.y, Rules.FOG_RADIUS, Rules.FOG_SEEN)
end

-- Our heroes at loc: the heroes of allies (a unit list), the bot, and the allies TPing there. Returns the count and the
-- TPs in it.
local function OurCount(bot, allies, loc)
	local nearIds = {}
	for _, ally in ipairs(allies or {}) do
		if ally ~= nil and not ally:IsIllusion() then
			nearIds[#nearIds + 1] = ally:GetPlayerID()
		end
	end
	return Rules.Ours(nearIds, Fu.Utils.GetAllyIdsInTpToLocation(loc, Rules.TP_RADIUS), bot:GetPlayerID())
end

-- LaneDefendThink (defend.lua) with no enemy hero in sight within 1600 of the tower: the heroes seen near it in the
-- last FOG_SEEN seconds count. When they are LANE_MARGIN more than ours, the bot walks to HOLD_BACK behind the tower
-- and waits there; from the spot it hits only an enemy lane creep already in its attack range (the weakest), so it
-- never steps toward the wave. allies: LaneDefendThink's list of our heroes near the tower; offset: its StableOffset;
-- defendStep: its DefendStep (logs the hg-step line and gives the order). Returns true when it gave this think's order.
function DefendOutnumbered.LaneWaveSkip(bot, lane, laneName, building, allies, offset, info, defendStep)
	local towerLoc = building:GetLocation()
	local seen, fog = EnemyCounts(towerLoc)
	-- Ours is at least the bot.
	if fog < 1 + Rules.LANE_MARGIN then
		return false
	end
	local ours, tp = OurCount(bot, allies, towerLoc)
	local skip, margin = Rules.LaneWaveSkip(fog, ours)
	if not skip then
		return false
	end
	local now = DotaTime()
	local holdSpot = vectorAdd(Fu.AdjustLocationWithOffsetTowardsFountain(towerLoc, Rules.HOLD_BACK), offset)
	local toHold = GetUnitToLocationDistance(bot, holdSpot)
	local target, act = nil, "back"
	if toHold <= Rules.HOLD_ARRIVE then
		act = "hold"
		local lowest = math.huge
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(math.min(bot:GetAttackRange(), 1600), true) or {}) do
			if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) and creep:GetHealth() < lowest then
				target, lowest, act = creep, creep:GetHealth(), "hit"
			end
		end
	end
	bot._laneFogSkipLog = bot._laneFogSkipLog or {}
	if ShouldLog(bot._laneFogSkipLog, "skip", now) then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s lane-wave-skip why=fog-outnumbered lane=%s tier=%d seen=%d fog=%d ours=%d tp=%d margin=%d act=%s target=%s toHold=%d",
				now,
				HeroName(bot),
				tostring(laneName),
				info.tier or 0,
				seen,
				fog,
				ours,
				tp,
				margin,
				act,
				target ~= nil and (string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")) or "-",
				math.floor(toHold)
			)
		)
	end
	info.heroes, info.allies, info.spotLoc = fog, ours, holdSpot
	if target ~= nil then
		defendStep(bot, lane, "lane-back", "fog-outnumbered", "attack", target, info)
	else
		defendStep(bot, lane, "lane-back", "fog-outnumbered", "move", holdSpot, info)
	end
	return true
end

-- The high-ground step at a lane rim (defend.lua, right after DefendLaneRules.HighGroundStep): an hg-fight while the
-- enemies counted near the rim are RIM_MARGIN more than our heroes at it becomes hg-back, which walks behind the T3 (to
-- the Ancient once the T3 is down), and stays so FALL_BACK_HOLD seconds after the last such count. laneName: the rim's
-- lane name, nil for the base rim (the Ancient keeps its own rules) or any other spot. info.heroes: the rim's own hero
-- count. Returns the step to use.
function DefendOutnumbered.RimStep(bot, step, laneName, rim, info)
	if step ~= "hg-fight" or laneName == nil or rim == nil then
		return step
	end
	local now = DotaTime()
	local seen, fog = EnemyCounts(rim)
	local enemies = math.max(fog, info.heroes or 0)
	-- Ours: at the rim, and with the bot (a group that fell back to the Ancient goes up together; RIM_GROUP_RADIUS).
	local group = Fu.GetAlliesNearLoc(rim, Rules.RIM_ALLY_RADIUS)
	for _, ally in ipairs(Fu.GetAlliesNearLoc(bot:GetLocation(), Rules.RIM_GROUP_RADIUS)) do
		group[#group + 1] = ally
	end
	local allies, tp = OurCount(bot, group, rim)
	local heldUntil = bot._rimFallBackLane == laneName and bot._rimFallBackUntil or nil
	local fallBack, why, margin, untilAt = Rules.RimFallBack(enemies, allies, heldUntil, now)
	bot._rimFallBackUntil, bot._rimFallBackLane = untilAt, laneName
	if not fallBack then
		return step
	end
	-- DefendLaneRules.HoldHighGroundStep (next in defend.lua) still keeps an hg-fight the bot entered less than
	-- HG_STEP_HOLD seconds ago: the line says act=fall-back-wait then.
	local kept = DefendLaneRules.HoldHighGroundStep("hg-back", bot._hgFightBackStep, now - (bot._hgFightBackAt or -999))
		~= "hg-back"
	local act = kept and "fall-back-wait" or "fall-back"
	bot._rimFallBackLog = bot._rimFallBackLog or {}
	if ShouldLog(bot._rimFallBackLog, act .. "|" .. why, now) then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-fight-leash lane=%s act=%s why=%s enemies=%d seen=%d allies=%d tp=%d margin=%d heroesAtRim=%d toSpot=%d",
				now,
				HeroName(bot),
				tostring(laneName),
				act,
				why,
				enemies,
				seen,
				allies,
				tp,
				margin,
				info.heroes or 0,
				math.floor(GetUnitToLocationDistance(bot, rim))
			)
		)
	end
	return "hg-back"
end

return DefendOutnumbered
