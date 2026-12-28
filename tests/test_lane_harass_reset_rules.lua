-- bots/lib/systems/lane_harass_reset_rules.lua: where a harass ends (#386): which side of our creep front the bot is
-- on, where the walk back goes, who gets one, how long it walks and when it is done.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_harass_reset_rules")
end

-- #386 sparring game vs mudbot: the reset stepped 350 toward the fountain from wherever the bot stood (reset-end
-- moved=295-613) and plain harasses (why=-, Death Prophet t=49, Sniper t=307) had no step back. A lane along x: our
-- creep front at x=200, the line 200 behind it at x=0.
T.test("harass reset: which side of our creep front the bot is on", function()
	local R = rules()
	local line, front = { x = 0, y = 0 }, { x = 200, y = 0 }
	T.eq(R.ResetSide({ x = 500, y = 0 }, line, front), "theirs", "300 past our front")
	T.eq(R.ResetSide({ x = 240, y = 80 }, line, front), "theirs", "at the front")
	T.eq(R.ResetSide({ x = 40, y = 0 }, line, front), "ours", "within 50 past the line")
	T.eq(R.ResetSide({ x = -300, y = 0 }, line, front), "ours", "behind the line")
	T.eq(R.ResetSide({ x = 500, y = 0 }, line, line), "ours", "no lane direction: no walk")
end)

T.test("harass reset: the walk back goes to the wait spot behind the line, else the line", function()
	local R = rules()
	local line, front = { x = 0, y = 0 }, { x = 200, y = 0 }
	-- Sniper (stand-off 550): the wait spot at x=-350 lies behind the line.
	T.eq(R.ResetGoal({ x = 500, y = 0 }, line, front, { x = -350, y = 0 }), "wait")
	T.eq(R.ResetGoal({ x = 500, y = 0 }, line, front, { x = 100, y = 0 }), "line", "a wait spot past the line")
	T.eq(R.ResetGoal({ x = 500, y = 0 }, line, front, nil), "line")
	T.eq(R.ResetGoal({ x = -100, y = 0 }, line, front, { x = -350, y = 0 }), "back", "already on our side: old step")
end)

T.test("harass reset: who gets one, how long it walks, when it is done", function()
	local R = rules()
	T.eq(R.ResetNeeded("aggro", "ours"), true, "the creep-aggro reset always steps")
	T.eq(R.ResetNeeded("plain", "ours"), false, "a plain harass from our side: no walk")
	T.eq(R.ResetNeeded("plain", "theirs"), true, "Sniper t=307 from their side")
	T.eq(R.ResetNeeded("offside", "theirs"), true)
	T.eq(R.ResetNeeded("after", "theirs"), true)
	-- moved=613 at a move speed of 285: 2.15 s + 0.5.
	T.near(R.ResetWalkTime(613, 285), 2.65, 0.01)
	T.eq(R.ResetWalkTime(2000, 300), 4, "at most 4 s")
	T.eq(R.ResetDone("wait", "ours", 500), true, "on our side: done")
	T.eq(R.ResetDone("wait", "theirs", 80), true, "at the goal")
	T.eq(R.ResetDone("line", "theirs", 500), false)
	T.eq(R.ResetDone("back", "ours", 0), false, "the old step runs its time")
end)
