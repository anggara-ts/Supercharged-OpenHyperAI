-- Push the bottom lane towers.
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
	-- After the strength floor (#12, game 314 13:22): no dive into five unseen enemies, no such push for a hurt bot
	-- (bots/lib/systems/push_dive.lua).
	return require(GetScriptDirectory() .. "/lib/systems/push_dive").DiveDesire(
		bot,
		LANE_BOT,
		StrengthPush.LaneDesire(bot, LANE_BOT, Push.GetPushDesire(bot, LANE_BOT))
	)
end
function Think()
	if ShouldSkipBotThink(bot) then
		return
	end
	-- A lone hurt enemy hero this bot kills first is chased before the push steps (#333, game 314 37:40;
	-- bots/lib/systems/push_dive.lua).
	if require(GetScriptDirectory() .. "/lib/systems/push_dive").ChaseThink(bot, LANE_BOT) then
		return
	end
	Push.PushThink(bot, LANE_BOT)
end
if SafeCall then
	local originalGetDesire = GetDesire
	local originalThink = Think
	if originalGetDesire then
		GetDesire = SafeCall(originalGetDesire, 0, "PUSH_TOWER_BOT_GetDesire")
	end
	if originalThink then
		Think = SafeCall(originalThink, nil, "PUSH_TOWER_BOT_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("push_tower_bot.GetDesire", GetDesire)
	Think = Perf.Wrap("push_tower_bot.Think", Think)
end
