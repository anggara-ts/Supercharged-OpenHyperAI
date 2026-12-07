-- bots/lib/systems/lane_harass_rules.lua: when a ranged laner may hit an enemy hero and step back with fresh enemy
-- creeps near (#71). Arguments: attack range, HP ratio, fresh creeps, creeps hitting us, target safe (not by the
-- enemy T1), reset cooldown over.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
end

T.test("harass reset: every ranged hero, not only range 400+", function()
	local R = rules()
	-- Game 059, Zeus t=113 / t=139 / t=336: range 365, HP 94% / 88% / 73%, one fresh creep, none hitting.
	T.eq(R.ResetBlock(365, 0.94, 1, 0, true, true), nil, "Zeus t=113")
	T.eq(R.ResetBlock(365, 0.73, 3, 0, true, true), "fresh", "Zeus t=336 had 3 fresh creeps")
	-- Weaver t=82 (range 425, 96%, 2 fresh) reset in game 059; still does.
	T.eq(R.ResetBlock(425, 0.96, 2, 0, true, true), nil, "Weaver t=82")
	-- Luna 330 is ranged; Templar Assassin's 250 is not counted as ranged here.
	T.eq(R.ResetBlock(330, 0.9, 1, 0, true, true), nil, "Luna")
	T.eq(R.ResetBlock(250, 0.9, 1, 0, true, true), "melee", "range 250")
end)

T.test("harass reset: the gates that still stop it", function()
	local R = rules()
	T.eq(R.ResetBlock(150, 1.0, 1, 0, true, true), "melee", "melee")
	T.eq(R.ResetBlock(600, 0.6, 1, 0, true, true), "hp", "60% HP is not over 60%")
	T.eq(R.ResetBlock(600, 0.9, 3, 0, true, true), "fresh", "three fresh creeps")
	T.eq(R.ResetBlock(600, 0.9, 1, 1, true, true), "hitting", "a creep already on us")
	T.eq(R.ResetBlock(600, 0.9, 1, 0, false, true), "tower", "target by the enemy T1")
	T.eq(R.ResetBlock(600, 0.9, 1, 0, true, false), "cooldown", "a reset less than 6s ago")
end)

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
