-- The laning phase of one bot (#352; the rule and its evidence: lane_phase_rules.lua LanePhaseRules.Phase). The laning
-- mode's desire (mode_laning_generic.lua GetDesireRaw) asks LanePhase.On every think and stores the answer on
-- bot.isInLanePhase, which Fu.IsInLaningPhase() and every other reader of the phase read.
--
-- Cost: two GetTower calls per bot at most once per LanePhaseRules.RECHECK (1) second; between them, and for good once
-- the phase ended, one table read. No unit scan.
--
-- Log (once per bot per game, when its phase ends):
--   [SHy-LANE] t= <hero> laning-end why=t1-fell|backstop lane=top|mid|bot|none t1=ours|theirs|both|up lvl=
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

local X = {}

local LANE_NAMES = { [LANE_TOP] = "top", [LANE_MID] = "mid", [LANE_BOT] = "bot" }
local T1_OF_LANE = { [LANE_TOP] = TOWER_TOP_1, [LANE_MID] = TOWER_MID_1, [LANE_BOT] = TOWER_BOT_1 }

local function TowerUp(team, towerId)
	local tower = GetTower(team, towerId)
	return tower ~= nil and tower:IsAlive()
end

-- lane: the bot's laning lane (the laning mode's botLane: supports share their core's lane by position). nil: the lane
-- the laning mode stored last (lane_cover_count.lua SetLane), else the engine's assigned lane. Returns true while the
-- bot's laning phase lasts.
function X.On(bot, lane)
	local state = bot._lanePhase
	if state == nil then
		state = {}
		bot._lanePhase = state
	end
	if state.over then
		return false
	end
	local now = DotaTime()
	if state.at ~= nil and now >= state.at and now - state.at < Rules.RECHECK then
		return state.on
	end
	lane = lane or bot._coverLane or bot:GetAssignedLane()
	local towerId = T1_OF_LANE[lane]
	local ourUp, theirUp = true, true
	if towerId ~= nil then
		local team = bot:GetTeam()
		ourUp = TowerUp(team, towerId)
		theirUp = TowerUp(team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT, towerId)
	end
	local on, why, side = Rules.Phase(now, ourUp, theirUp)
	state.at, state.on = now, on
	if not on and why ~= "pre-horn" then
		state.over = true
		print(
			string.format(
				"[SHy-LANE] t=%.0f %s laning-end why=%s lane=%s t1=%s lvl=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				why,
				LANE_NAMES[lane] or "none",
				side or "up",
				bot:GetLevel()
			)
		)
	end
	return on
end

return X
