-- [SHy-OUTPOST] t= <hero> laning-take why=<branch> des= laning=<laning desire or -> mode= modeDes= hp= enemies=
-- (#71, game 175). Our outpost mode also carries the roaming rules (mode_outpost_generic.lua GetDesireHelper and
-- ConsiderGeneralRoamingInConditions). Game 175: Wraith King flipped between laning 0.30 and outpost 0.60 every 1-3 s
-- from 0:49 to 2:21 (17 such flips before 10:00), and no line named the branch. Each branch that returns 0.5 or more
-- puts its name on bot._outpostWhy; this prints it during the laning phase, at most every Rules.GAP s per bot or when
-- the branch changes. laning= is the laning desire only when laning is the active mode (the API gives no other mode's
-- desire), else "-".
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/outpost_laning_log_rules")

local X = {}

function X.Note(bot, desire)
	if bot == nil or type(desire) ~= "number" or desire < Rules.MIN_DESIRE then
		return
	end
	local now = DotaTime()
	local why = bot._outpostWhy or "-"
	bot._outpostLaningLog = bot._outpostLaningLog or {}
	local state = bot._outpostLaningLog
	if not Rules.ShouldLog(state, now, why, desire, Fu.IsInLaningPhase()) then
		return
	end
	state.why, state.at = why, now
	local enemies = 0
	for _, enemy in ipairs(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and enemy:CanBeSeen() then
			enemies = enemies + 1
		end
	end
	local mode = bot:GetActiveMode()
	local modeDesire = bot:GetActiveModeDesire() or 0
	local laning = mode == BOT_MODE_LANING and string.format("%.2f", modeDesire) or "-"
	print(
		string.format(
			"[SHy-OUTPOST] t=%.0f %s laning-take why=%s des=%.2f laning=%s mode=%d modeDes=%.2f hp=%.2f enemies=%d",
			now,
			(string.gsub(bot:GetUnitName() or "", "npc_dota_hero_", "")),
			why,
			desire,
			laning,
			mode or -1,
			modeDesire,
			Fu.GetHP(bot),
			enemies
		)
	)
end

return X
