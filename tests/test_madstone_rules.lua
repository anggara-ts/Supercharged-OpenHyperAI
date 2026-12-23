-- bots/lib/systems/madstone_rules.lua (#116): the Madstone estimate, the open tier, the camp bonus and the lane slack;
-- and the neutral tables of bots/lib/data/game_values.lua it reads.
local T = ...

local function load()
	T.stub.reset()
	return require(GetScriptDirectory() .. "/lib/systems/madstone_rules"),
		require(GetScriptDirectory() .. "/lib/data/game_values")
end

T.test("madstone: game values hold the neutral tiers", function()
	local _, GameValues = load()
	local tiers = GameValues.NeutralTier
	-- 7.42 neutral_items.txt (2026-12-11): 0:00 / 15:00 / 30:00 / 50:00, craft 6 / 10 / 10 / 14, recraft 6 at tier 4.
	T.eq(tiers[1].start_time, 0, "tier 1 at 0:00")
	T.eq(tiers[1].craft_cost, 6, "tier 1 costs 6")
	T.eq(tiers[2].start_time, 900, "tier 2 at 15:00")
	T.eq(tiers[3].start_time, 1800, "tier 3 at 30:00")
	T.eq(tiers[4].craft_cost, 14, "tier 4 costs 14")
	T.eq(tiers[4].recraft_cost, 6, "tier 4 recraft 6")
	T.eq(GameValues.NeutralItemTier.item_polliwog_charm, 1, "Polliwog Charm is tier 1")
	T.eq(GameValues.NeutralItemTier.item_brick, 2, "Brick is tier 2")
	T.eq(GameValues.MadstoneNoLimitTime, 3900, "no limit after 65:00")
end)

T.test("madstone: open tier, need, clear and craft", function()
	local R, GameValues = load()
	local tiers = GameValues.NeutralTier
	T.eq(R.OpenTier(-30, tiers), 0, "before the horn")
	T.eq(R.OpenTier(0, tiers), 1, "tier 1 from 0:00")
	T.eq(R.OpenTier(899, tiers), 1, "still tier 1 at 14:59")
	T.eq(R.OpenTier(900, tiers), 2, "tier 2 at 15:00")
	T.eq(R.OpenTier(4000, tiers), 4, "tier 4 late")
	local need, open, cost = R.Need(600, 0, 2, tiers)
	T.eq(need, 4, "6 - 2")
	T.eq(open, 1, "tier 1 open")
	T.eq(cost, 6, "tier 1 cost")
	need, _, cost = R.Need(600, 1, 0, tiers)
	T.eq(need, 0, "holds the open tier")
	T.eq(cost, nil, "no cost when nothing is needed")
	T.eq(R.Need(1000, 1, 3, tiers), 7, "tier 2 open, holds tier 1: 10 - 3")
	T.eq(R.Need(600, 0, 9, tiers), 0, "never below 0")
	T.eq(R.AfterClear(0, "small"), 2, "a small camp gives 2")
	T.eq(R.AfterClear(2, "ancient"), 5, "an ancient camp gives 3")
	T.eq(R.AfterClear(0, nil), 2, "unknown type gives 2")
	T.eq(R.AfterCraft(7, 1, tiers), 1, "tier 1 spends 6")
	T.eq(R.AfterCraft(3, 2, tiers), 0, "never below 0 (the unseen ally shares)")
end)

T.test("madstone: camp bonus lifts quick camps, capped, and only while needed", function()
	local R = load()
	T.eq(R.CampBonus({ score = 5, walk = 5, kill = 5, type = "small", need = 0, cost = 6 }), 0, "nothing needed")
	T.eq(R.CampBonus({ score = 5, walk = 5, kill = 5, type = "small", need = 4, cost = nil }), 0, "no cost")
	-- Small camp: 10 * 2 / 10 s = 2 per second, capped at 30% of 5 = 1.5, times 6/6.
	T.near(R.CampBonus({ score = 5, walk = 5, kill = 5, type = "small", need = 6, cost = 6 }), 1.5, 1e-9, "cap")
	-- Half the cost missing: half the bonus.
	T.near(R.CampBonus({ score = 5, walk = 5, kill = 5, type = "small", need = 3, cost = 6 }), 0.75, 1e-9, "share")
	-- Ancient camp, long kill: 10 * 3 / 30 s = 1, under its 30% cap of 4.5.
	T.near(R.CampBonus({ score = 15, walk = 10, kill = 20, type = "ancient", need = 6, cost = 6 }), 1, 1e-9, "raw")
	-- Only the Madstone still needed counts: 1 needed, a camp gives 2 -> 10 * 1 / 10.
	T.near(R.CampBonus({ score = 50, walk = 5, kill = 5, type = "small", need = 1, cost = 6 }), 1 / 6, 1e-9, "useful")
	local small = 5 + R.CampBonus({ score = 5, walk = 5, kill = 5, type = "small", need = 6, cost = 6 })
	local ancient = 5.2 + R.CampBonus({ score = 5.2, walk = 10, kill = 20, type = "ancient", need = 6, cost = 6 })
	T.ok(small > ancient, "the quick small camp moves above a slightly better ancient camp")
end)

T.test("madstone: lane slack shrinks with the need, a near wave still wins", function()
	local R = load()
	T.eq(R.LaneSlack(1500, 0, nil), 1500, "nothing needed: plain slack")
	T.eq(R.LaneSlack(1500, 6, 6), 0, "all missing: no slack")
	T.eq(R.LaneSlack(1500, 3, 6), 750, "half missing: half")
	T.stub.reset()
	local W = require(GetScriptDirectory() .. "/lib/systems/wave_watch_rules")
	local far = { creeps = 4, waveDist = 5500, campDist = 4500 }
	T.eq(W.PreferLaneOverCamp(far), true, "plain: a wave a bit farther than the camp wins")
	far.slack = R.LaneSlack(W.LANE_SLACK, 6, 6)
	T.eq(W.PreferLaneOverCamp(far), false, "Madstone needed: the camp wins")
	local near = { creeps = 4, waveDist = 3000, campDist = 1000, slack = 0 }
	T.eq(W.PreferLaneOverCamp(near), true, "a wave within LANE_NEAR wins whatever the need")
end)
