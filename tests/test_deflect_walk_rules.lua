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

T.test("deflect walk: a running walk-out no longer blocks a deflect (game 122 t=2016-2018)", function()
	local R = rules()
	-- Techies' no-creep walk-out under the Dire top T3 ran 3 s with 2-4 of our creeps in the tower's reach and no
	-- deflect. The gate has no walk-out reason any more; its other guards still hold during a walk-out.
	T.eq(R.DeflectGate(2016, nil, nil, false), nil, "walk-out running, never deflected: deflect")
	T.eq(R.DeflectGate(2017, 2016, nil, false), "repeat", "1 s after the walk-out's deflect")
	T.eq(R.DeflectGate(2020, 2018, 2019, false), "failed", "a still-on-me 1 s ago")
	T.eq(R.DeflectGate(2016, nil, nil, true), "tower-exit", "the laning tower-exit walk still wins")
end)

T.test("deflect walk: no pathed walk back toward a tower that shoots the bot (game 122 t=2016-2017)", function()
	local R = rules()
	-- Techies: dist 621 -> 595 -> 570 -> 413 while the tower shot him (dips=1, then 2).
	T.eq(R.DeflectWalkMove(0, 0, true), "away", "tower on the bot: straight away, no bent spot")
	T.eq(R.DeflectWalkMove(0, 1, true), "direct", "one dip under fire: straight away, no path")
	T.eq(R.DeflectWalkMove(1, 0, true), "away", "a stall under fire: away, as before")
	T.eq(R.DeflectWalkMove(2, 0, true), "direct", "two stalls: direct, as before")
	T.eq(R.DeflectWalkMove(0, 1, false), "path", "tower off the bot: one dip keeps the pathed walk")
	T.eq(R.DeflectWalkMove(0, 2, false), "direct", "tower off the bot: two dips, direct as before")
	T.eq(R.DeflectWalkMove(0, 0, nil), "path", "unknown target: as before")
end)
