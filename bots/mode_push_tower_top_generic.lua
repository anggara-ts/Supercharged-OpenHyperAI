-- Push the top lane towers.
local Push = require(GetScriptDirectory() .. "/lib/systems/push")
-- Strength push (#12): the lane's desire is raised while our team is clearly ahead (bots/lib/systems/strength_push.lua).
local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
local bot = GetBot()
if bot.PushLaneDesire == nil then
	bot.PushLaneDesire = { 0, 0, 0 }
end
function GetDesire()
	if ShouldSkipBotThink(bot) then
		return 0
	end
	return StrengthPush.LaneDesire(bot, LANE_TOP, Push.GetPushDesire(bot, LANE_TOP))
end
function Think()
	if ShouldSkipBotThink(bot) then
		return
	end
	Push.PushThink(bot, LANE_TOP)
end
if SafeCall then
	local getDesire = GetDesire
	local think = Think
	if getDesire then
		GetDesire = SafeCall(getDesire, 0, "PUSH_TOWER_TOP_GetDesire")
	end
	if think then
		Think = SafeCall(think, nil, "PUSH_TOWER_TOP_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("push_tower_top.GetDesire", GetDesire)
	Think = Perf.Wrap("push_tower_top.Think", Think)
end
-- [SHy-MTRACE] Meepo call trace (#139): bots/lib/systems/meepo_trace.lua. Off unless Customize.Debug_Meepo_Trace;
-- last, so it is the outermost wrapper and its lines bracket everything the engine calls.
do
	local MeepoTrace = require(GetScriptDirectory() .. "/lib/systems/meepo_trace")
	GetDesire = MeepoTrace.Wrap("push_tower_top.GetDesire", GetDesire)
	Think = MeepoTrace.Wrap("push_tower_top.Think", Think)
	OnStart = MeepoTrace.Wrap("push_tower_top.OnStart", OnStart)
	OnEnd = MeepoTrace.Wrap("push_tower_top.OnEnd", OnEnd)
end
