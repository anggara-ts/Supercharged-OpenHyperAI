-- bots/lib/systems/lane_tower_rules.lua: the tower-deflect walk-out re-path (#371, game 120). Its own file so it
-- does not collide with other branches appending to tests/test_lane_tower_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

T.test("deflect walk: a walk-out that gains nothing re-paths away, then direct (game 120 t=1477-1480)", function()
	local R = rules()
	-- Sniper's no-creep walk under the Dire top T2: dist 804, 805, 805, 806 of reach 868 while HP fell 0.79 -> 0.56.
	local progress, stalls = {}, 0
	for _, sample in ipairs({ { 1477.0, 804 }, { 1477.5, 805 }, { 1478.0, 805 }, { 1478.5, 805 }, { 1479.0, 806 } }) do
		if R.GlyphHoldStalled(progress, sample[2], sample[1]) then
			stalls = stalls + 1
		end
	end
	T.eq(stalls, 2, "two stalled seconds")
	T.eq(R.DeflectWalkMove(0, 0), "path", "a fresh walk: the pathed stand-off spot")
	T.eq(R.DeflectWalkMove(1, 0), "away", "first stall: a path straight away from the tower")
	T.eq(R.DeflectWalkMove(stalls, 0), "direct", "second stall: straight away, no path")
	T.eq(R.DeflectWalkMove(0, 2), "direct", "two dips: direct, as before")
	T.eq(R.DeflectWalkMove(nil, nil), "path", "no counts")
	-- The 3 s walk timed out at t=1480 inside the reach and was re-armed at once on the same tower.
	T.eq(R.DeflectStallSeed(2, 1479.0, 1480.0), 2, "re-armed 1 s later: keeps the direct move")
	T.eq(R.DeflectStallSeed(2, 1470.0, 1480.0), 0, "10 s later: a new walk")
	T.eq(R.DeflectStallSeed(nil, nil, 1480.0), 0, "no earlier walk")
end)
