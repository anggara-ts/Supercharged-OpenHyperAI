-- bots/lib/systems/lane_tower_rules.lua: no idle stand and no hero attack inside an enemy tower's range (#71, live game
-- 187). Its own file so it doesn't touch the end of test_lane_tower_rules.lua, which other PRs extend.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

-- Live game 187 (maintainer, 2:15: "he's standing under tower attack range ... it's better to attack the tower, or walk
-- back outside tower range for safety, not standing still inside"). t=132: in-enemy-tower towerOnMe=false hp=0.83
-- holders=1, no enemy hero near (ExitReason nil: he stayed).
T.test("lane: no idle stand inside an enemy tower's range (live game 187)", function()
	local R = rules()
	T.eq(R.ExitReason(false, true, 0.83, nil), nil, "t=132: the old rule let him stay")
	local act, why = R.IdleAct(nil, false, false, true, 1, false)
	T.eq(act, "exit", "t=132: one creep holds the tower, nothing to do: walk out")
	T.eq(why, "holders", "why=holders")
	act, why = R.IdleAct(nil, false, false, true, 3, false)
	T.eq(act, "hit", "3 of our creeps tank the tower: hit the tower")
	T.eq(why, "holders", "why=holders")
	act, why = R.IdleAct(nil, false, false, true, 3, true)
	T.eq(act, "exit", "its creep dies to the next shot: the tower turns next")
	T.eq(why, "idle", "why=idle")
	act, why = R.IdleAct(nil, false, false, false, 3, false)
	T.eq(act, "exit", "the tower shoots nothing: walk out")
	act, why = R.IdleAct(nil, false, true, true, 1, false)
	T.eq(act, nil, "a timed last hit under way goes on")
	T.eq(why, "busy", "why=busy")
	act, why = R.IdleAct(nil, true, true, true, 3, false)
	T.eq(act, "exit", "the tower on the bot: out, even with a last hit under way")
	T.eq(why, "tower-on-me", "why=tower-on-me")
	act, why = R.IdleAct("hp", false, false, true, 3, false)
	T.eq(act, "exit", "ExitReason's own reasons first")
	T.eq(why, "hp", "why=hp")
end)

-- The kill exception: he dies to our next 2 hits and we survive 2 tower shots plus 2 of his hits.
T.test("lane: kill exception to no hero attack inside a tower's range (live game 187)", function()
	local R = rules()
	-- Sniper about 50 after armor, enemy Sniper at 90 HP; tower about 140 after armor, his hit about 40; our HP 400.
	T.eq(R.TowerKillOk(90, 50, 400, 140, 40), true, "dies to 2 hits, 400 > 2*140 + 2*40")
	T.eq(R.TowerKillOk(110, 50, 400, 140, 40), false, "needs 3 hits")
	T.eq(R.TowerKillOk(90, 50, 350, 140, 40), false, "350 is not over 360: two tower shots and his hits kill us")
	T.eq(R.TowerKillOk(90, 0, 400, 140, 40), false, "no damage read")
end)
