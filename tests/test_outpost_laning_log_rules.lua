-- bots/lib/systems/outpost_laning_log_rules.lua: [SHy-OUTPOST] laning-take names the outpost-mode branch that beats
-- laning (#71, game 175).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_skeleton_king" })
	return require(GetScriptDirectory() .. "/lib/systems/outpost_laning_log_rules")
end

T.test("outpost laning-take: only in the laning phase, only a desire that can beat laning", function()
	local R = rules()
	-- Game 175 t=51: Wraith King, outpost 0.60 against laning 0.30.
	T.eq(R.ShouldLog({}, 51, "tower-retreat", 0.6, true), true)
	T.eq(R.ShouldLog({}, 51, "tower-retreat", 0.4, true), false, "below MIN_DESIRE")
	T.eq(R.ShouldLog({}, 51, "tower-retreat", 0.6, false), false, "not laning")
	T.eq(R.ShouldLog({}, 700, "tower-retreat", 0.6, false), false, "after the laning phase (the bot's flag, #352)")
end)

T.test("outpost laning-take: once per GAP while the branch stays, at once on a new branch", function()
	local R = rules()
	local state = { why = "tower-retreat", at = 51 }
	T.eq(R.ShouldLog(state, 53, "tower-retreat", 0.6, true), false, "same branch inside GAP")
	T.eq(R.ShouldLog(state, 51 + R.GAP, "tower-retreat", 0.6, true), true, "same branch after GAP")
	T.eq(R.ShouldLog(state, 53, "flask", 0.6, true), true, "a new branch")
end)
