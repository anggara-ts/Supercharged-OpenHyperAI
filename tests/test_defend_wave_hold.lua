-- bots/lib/systems/defend_lane_rules.lua: the T1 / T2 wave hold (#462). A defender attacks only what the tower also
-- reaches while our wave there is even or losing. The defend think tests for it are in test_defend_think.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_mars" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

T.test("wave at the tower (#462): even or losing holds, winning does not, no enemy creep holds nothing", function()
	local R = rules()
	T.eq(R.WaveNotWinning(0, 8), true, "game 177: no creep of ours, 8 of theirs")
	T.eq(R.WaveNotWinning(2, 2), true, "even")
	T.eq(R.WaveNotWinning(3, 1), false, "ours wins")
	T.eq(R.WaveNotWinning(0, 0), false, "no wave there")
	T.eq(R.InTowerReach(650), true, "inside the 700 attack range")
	T.eq(R.InTowerReach(1000), false, "in front of the tower")
	T.eq(R.InTowerReach(nil), false)
end)
