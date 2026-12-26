-- A defence that counts the enemy heroes it cannot see (#294, game 243; the rules, their numbers and the evidence
-- are in bots/lib/systems/defend_outnumbered_rules.lua). bots/lib/systems/defend.lua calls it at two points:
--   DefendOutnumbered.LaneWaveSkip  LaneDefendThink (T1 / T2) with no enemy hero in sight: outnumbered by the heroes
--                                   seen near the tower, the bot waits behind the tower instead of walking to the wave.
--   DefendOutnumbered.RimStep       the high-ground step at a lane rim: outnumbered, hg-fight becomes hg-back.
-- Both read one verdict per spot and team (game 244), counted around the spot and held (Rules.LaneWait,
-- Rules.RimVerdict), so every defender there gets the same answer.
-- Logs (the per-bot lines when a run starts or its reason changes, at most once a second, else every 5s per bot):
--   [SHy-DEFEND] lane-wave-skip why=fog-outnumbered|fog-held lane= tier= seen= fog= ours= tp= margin= act=back|hold|hit
--     target= toHold=
--   [SHy-DEFEND] hg-fight-leash lane= act=fall-back why=outnumbered|held enemies= seen= allies= tp= margin=
--     heroesAtRim= toSpot=
--   [SHy-DEFEND] <team> rim-verdict rim= act=fall-back|free why= allies= enemies= seen= tp= margin= until= (when the
--     team's verdict at a rim changes)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
local NativeOperators = require(GetScriptDirectory() .. "/lib/vendor/native_operators")
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered_rules")

local DefendOutnumbered = { Rules = Rules }
local vectorAdd = NativeOperators.add
-- A line again after LOG_EVERY seconds of the same run; a run ends after RUN_GAP seconds without the rule. A new key
-- prints at once, but at most once per MIN_GAP seconds (a count at an edge can change the reason every think).
local LOG_EVERY = 5
local RUN_GAP = 2
local MIN_GAP = 1
-- The team verdicts: [team][spot key] = the last verdict there. Both teams' bots run in one Lua state (as
-- DangerMap.byTeam), so the team is part of the key.
local verdicts = {}

local function HeroName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- Should the line print? When a run starts, when its key changes (at most every MIN_GAP seconds), then every
-- LOG_EVERY seconds. state: the bot's table for this line.
local function ShouldLog(state, key, now)
	local due = key ~= state.key and now - (state.logAt or -999) >= MIN_GAP
		or now - (state.lastAt or -999) > RUN_GAP
		or now - (state.logAt or -999) >= LOG_EVERY
	state.lastAt = now
	if due then
		state.key, state.logAt = key, now
	end
	return due
end

-- The team's verdicts, by spot.
local function TeamVerdicts()
	local team = GetTeam()
	verdicts[team] = verdicts[team] or {}
	return verdicts[team]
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

-- Our heroes at loc for the team's verdict there: the heroes of allies (a unit list of those near loc) and the allies
-- TPing there, at least one (Rules.TeamOurs). Returns the count and the TPs in it.
local function TeamOurs(allies, loc)
	local nearIds = {}
	for _, ally in ipairs(allies or {}) do
		if ally ~= nil and not ally:IsIllusion() then
			nearIds[#nearIds + 1] = ally:GetPlayerID()
		end
	end
	return Rules.TeamOurs(nearIds, Fu.Utils.GetAllyIdsInTpToLocation(loc, Rules.TP_RADIUS))
end

-- The team's wait at this T1 / T2, read once per frame (Rules.LaneWait). allies: LaneDefendThink's list of our heroes
-- near the tower (the same for every bot of the team).
local function LaneWaitRead(laneName, tier, towerLoc, allies, now)
	local store = TeamVerdicts()
	local key = "lane:" .. tostring(laneName) .. ":" .. tostring(tier)
	local wait = store[key]
	if wait ~= nil and wait.readAt == now then
		return wait
	end
	local seen, fog = EnemyCounts(towerLoc)
	local ours, tp = TeamOurs(allies, towerLoc)
	wait = Rules.LaneWait(wait, fog, ours, now)
	wait.seen, wait.fog, wait.ours, wait.tp = seen, fog, ours, tp
	store[key] = wait
	return wait
end

-- The team's verdict at this lane rim, read once per frame (Rules.RimVerdict). rimHeroes: the rim's own hero count
-- (defend.lua heroesAtRim, the same for every bot of the team). Logs rim-verdict when the act changes.
local function RimVerdictRead(laneName, rim, rimHeroes, now)
	local store = TeamVerdicts()
	local key = "rim:" .. tostring(laneName)
	local verdict = store[key]
	if verdict ~= nil and verdict.readAt == now then
		return verdict
	end
	local seen, fog = EnemyCounts(rim)
	local enemies = math.max(fog, rimHeroes or 0)
	local near = Fu.GetAlliesNearLoc(rim, Rules.RIM_ALLY_RADIUS)
	local ancient = laneName == "zone" and GetAncient(GetTeam()) or nil
	if ancient ~= nil then
		-- The spot where their heroes stand moves, and can be further from the Ancient than a lane rim: ours who fell
		-- back there still count, or five of them would wait there for two (game 249 t=2775: two of ours 1015 and 1218
		-- from the Ancient were 2670 to 2780 from the spot).
		for _, ally in ipairs(Fu.GetAlliesNearLoc(ancient:GetLocation(), DefendLaneRules.BASE_RADIUS)) do
			near[#near + 1] = ally
		end
	end
	local allies, tp = TeamOurs(near, rim)
	verdict = Rules.RimVerdict(verdict, enemies, allies, now)
	verdict.seen, verdict.enemies, verdict.allies, verdict.tp = seen, enemies, allies, tp
	store[key] = verdict
	if verdict.changed then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s rim-verdict rim=%s act=%s why=%s allies=%d enemies=%d seen=%d tp=%d margin=%d until=%s",
				now,
				GetTeam() == TEAM_DIRE and "dire" or "radiant",
				tostring(laneName),
				verdict.act,
				verdict.why,
				allies,
				enemies,
				seen,
				tp,
				verdict.margin,
				verdict.untilAt ~= nil and string.format("%.0f", verdict.untilAt) or "-"
			)
		)
	end
	return verdict
end

-- LaneDefendThink (defend.lua) with no enemy hero in sight within 1600 of the tower: the heroes seen near it in the
-- last FOG_SEEN seconds count. While the team's wait at the tower is on (Rules.LaneWait: they are LANE_MARGIN more than
-- ours, or were in the last LANE_WAIT_HOLD seconds), the bot walks to HOLD_BACK behind the tower and waits there; from
-- the spot it hits only an enemy lane creep already in its attack range (the weakest), so it never steps toward the
-- wave. allies: LaneDefendThink's list of our heroes near the tower; offset: its StableOffset; defendStep: its
-- DefendStep (logs the hg-step line and gives the order). Returns true when it gave this think's order.
function DefendOutnumbered.LaneWaveSkip(bot, lane, laneName, building, allies, offset, info, defendStep)
	local towerLoc = building:GetLocation()
	local now = DotaTime()
	local wait = LaneWaitRead(laneName, info.tier, towerLoc, allies, now)
	if not wait.on then
		return false
	end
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
	if ShouldLog(bot._laneFogSkipLog, wait.why, now) then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s lane-wave-skip why=%s lane=%s tier=%d seen=%d fog=%d ours=%d tp=%d margin=%d act=%s target=%s toHold=%d",
				now,
				HeroName(bot),
				wait.why,
				tostring(laneName),
				info.tier or 0,
				wait.seen,
				wait.fog,
				wait.ours,
				wait.tp,
				wait.margin,
				act,
				target ~= nil and (string.gsub(target:GetUnitName() or "?", "^npc_dota_", "")) or "-",
				math.floor(toHold)
			)
		)
	end
	info.heroes, info.allies, info.spotLoc = wait.fog, wait.ours, holdSpot
	if target ~= nil then
		defendStep(bot, lane, "lane-back", wait.why, "attack", target, info)
	else
		defendStep(bot, lane, "lane-back", wait.why, "move", holdSpot, info)
	end
	return true
end

-- The high-ground step at a lane rim (defend.lua, right after DefendLaneRules.HighGroundStep): while the team's
-- verdict at the rim is fall-back (Rules.RimVerdict: the enemies counted near the rim RIM_MARGIN more than our heroes
-- within RIM_ALLY_RADIUS of it, held FALL_BACK_HOLD), an hg-fight becomes hg-back, which walks behind the T3 (to the
-- Ancient once the T3 is down). laneName: the rim's lane name, "zone" for the spot in our base where their heroes stand
-- (defend.lua, the heroes state), nil for the base rim (the Ancient keeps its own rules) or any other spot.
-- info.heroes: the rim's own hero count. Returns the step to use.
function DefendOutnumbered.RimStep(bot, step, laneName, rim, info)
	if step ~= "hg-fight" or laneName == nil or rim == nil then
		return step
	end
	local now = DotaTime()
	local verdict = RimVerdictRead(laneName, rim, info.heroes, now)
	if verdict.act ~= "fall-back" then
		return step
	end
	-- The team's verdict goes before the bot's own step hold (DefendLaneRules.HoldHighGroundStep, next in defend.lua):
	-- a bot that entered hg-fight less than HG_STEP_HOLD ago goes back with the rest, not 3 s after them (game 244
	-- t=2848-2866: the act=fall-back-wait lines). The verdict's own hold keeps the step from flipping. The hg-step
	-- line's since= was read before this think (defend.lua info.hgSince), so it still reads the real time.
	if bot._hgFightBackStep == "hg-fight" and now - (bot._hgFightBackAt or -999) < DefendLaneRules.HG_STEP_HOLD then
		bot._hgFightBackAt = now - DefendLaneRules.HG_STEP_HOLD
	end
	bot._rimFallBackLog = bot._rimFallBackLog or {}
	if ShouldLog(bot._rimFallBackLog, verdict.why, now) then
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s hg-fight-leash lane=%s act=fall-back why=%s enemies=%d seen=%d allies=%d tp=%d margin=%d heroesAtRim=%d toSpot=%d",
				now,
				HeroName(bot),
				tostring(laneName),
				verdict.why,
				verdict.enemies,
				verdict.seen,
				verdict.allies,
				verdict.tp,
				verdict.margin,
				info.heroes or 0,
				math.floor(GetUnitToLocationDistance(bot, rim))
			)
		)
	end
	return "hg-back"
end

return DefendOutnumbered
