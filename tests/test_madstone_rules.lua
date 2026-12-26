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

T.test("madstone: game values hold the bundle's die_time", function()
	local _, GameValues = load()
	-- 7.42 items.txt (2026-12-11) item_madstone_bundle die_time 20.
	T.eq(GameValues.Item.item_madstone_bundle.die_time, 20, "a bundle lies 20 s")
end)

T.test("madstone: a bundle's camp is the nearest camp within the radius", function()
	local R = load()
	-- Game 242 survey spots: small camp 27 at about -3880,4840, ancient camp 4 near -4870,-451.
	local camps = {
		{ x = -3880, y = 4840, type = "small" },
		{ x = -4500, y = -300, type = "ancient" },
		{ x = -3200, y = 5900, type = "large" },
	}
	T.eq(R.CampTypeAt(camps, -3842, 4767), "small", "next to the small camp")
	T.eq(R.CampTypeAt(camps, -4870, -451), "ancient", "the ancient camp 400 away")
	T.eq(R.CampTypeAt(camps, 0, 0), nil, "no camp within the radius")
	T.eq(R.CampTypeAt({}, 0, 0), nil, "no camps")
	T.eq(R.Gain(R.CampTypeAt(camps, 0, 0)), 2, "unknown camp: the default gain")
	T.eq(R.Gain(R.CampTypeAt(camps, -4870, -451)), 3, "ancient: 3")
end)

T.test("madstone: which gone bundles count as taken by this bot (game 242 cases)", function()
	local R, GameValues = load()
	local die = GameValues.Item.item_madstone_bundle.die_time
	T.eq(R.BundleFate(1, die), "taken", "went after 1 s")
	T.eq(R.BundleFate(18, die), "taken", "18 s: still taken by age")
	T.eq(R.BundleFate(19, die), "expired", "19 s: lay its die_time (1 s scan)")
	T.eq(R.TakenBySelf("taken", true, 137), true, "Windrunner t=902: nearest at 137")
	T.eq(R.TakenBySelf("taken", true, 493), true, "Keeper t=927: nearest at 493")
	T.eq(R.TakenBySelf("taken", true, 667), false, "Windrunner t=169: 667 away, the bundle came back")
	T.eq(R.TakenBySelf("taken", true, 1152), false, "Keeper t=539: 1152 away at age 18")
	T.eq(R.TakenBySelf("taken", false, 200), false, "another hero was nearest")
	T.eq(R.TakenBySelf("expired", true, 100), false, "expired")
	T.eq(R.TakenBySelf("taken", true, nil), false, "no distance read")
end)

T.test("madstone: a farm clear and its bundle count once, either way round", function()
	local R = load()
	-- Bundle first, then the farm clear 2 s later: the clear adds nothing.
	local s = { est = 0 }
	T.eq(R.Credit(s, "bundle", 100, "small"), 2, "the bundle counts")
	T.eq(R.Credit(s, "clear", 102, "small"), 0, "the clear of the same camp does not")
	T.eq(s.est, 2, "one camp, 2 Madstone")
	-- Clear first, then the bundle 3 s later: the bundle adds nothing.
	s = { est = 0 }
	T.eq(R.Credit(s, "clear", 100, "ancient"), 3, "the clear counts")
	T.eq(R.Credit(s, "bundle", 103, "ancient"), 0, "its bundle does not")
	T.eq(s.est, 3, "one ancient camp, 3 Madstone")
	-- A pair is used up: a second bundle right after is another camp.
	T.eq(R.Credit(s, "bundle", 104, "small"), 2, "a second bundle counts")
	T.eq(s.est, 5, "two camps")
	-- Outside the window both count.
	s = { est = 0 }
	T.eq(R.Credit(s, "bundle", 100, "small"), 2, "bundle")
	T.eq(R.Credit(s, "clear", 100 + R.MERGE_SECONDS + 1, "small"), 2, "a clear 6 s later is another camp")
	T.eq(s.est, 4, "two camps")
	-- Two bundles in a row are two camps.
	s = { est = 0 }
	R.Credit(s, "bundle", 100, "small")
	T.eq(R.Credit(s, "bundle", 101, "medium"), 2, "bundle after bundle")
	T.eq(s.est, 4, "two camps")
end)

T.test("madstone: a counted bundle that comes back is taken back", function()
	local R = load()
	local s = { est = 2 }
	local gain = R.Credit(s, "bundle", 169, "small")
	T.eq(s.est, 4, "counted")
	R.Uncredit(s, gain, 169)
	T.eq(s.est, 2, "came back at t=170: taken back")
	T.eq(s.bundleAt, nil, "it no longer pairs with a clear")
	T.eq(R.Credit(s, "clear", 171, "small"), 2, "a farm clear right after still counts")
	R.Uncredit(s, 0, nil)
	T.eq(s.est, 4, "a merged (0) bundle coming back changes nothing")
	local low = { est = 1 }
	R.Uncredit(low, 2, 5)
	T.eq(low.est, 0, "never below 0")
end)

T.test("madstone: a craft is settled after the bundle that paid for it, whichever is read first", function()
	local R, GameValues = load()
	local tiers = GameValues.NeutralTier
	-- Bundle read first, then the slot.
	local a = { est = 4 }
	R.Credit(a, "bundle", 1391, "large")
	R.NoteCraft(a, 1)
	local before, cost = R.SettleCraft(a, tiers)
	T.eq(before, 6, "estBefore 6")
	T.eq(cost, 6, "tier 1 cost")
	T.eq(a.est, 0, "spent")
	-- Slot read first (the item is in the slot on the scan that sees the bundle go), then the bundle.
	local b = { est = 4 }
	R.NoteCraft(b, 1)
	R.Credit(b, "bundle", 1391, "large")
	before = R.SettleCraft(b, tiers)
	T.eq(before, 6, "estBefore 6 either way")
	T.eq(b.est, 0, "no Madstone left over either way")
	T.eq(R.SettleCraft(b, tiers), nil, "nothing held after the settle")
end)

-- The bundle watcher in bots/item_purchase_generic.lua (ItemPurchaseThink): a bundle this bot took feeds the estimate.
T.test("madstone: the bundle watcher feeds the estimate, once per bundle (#116, game 242)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_weaver", slot = 1, time = 300 })
	local bundle = {
		GetName = function()
			return "item_madstone_bundle"
		end,
		IsNull = function()
			return false
		end,
	}
	local ground = nil
	_G.GetDroppedItemList = function()
		if ground == nil then
			return {}
		end
		return { { item = bundle, location = bot:GetLocation() + ground } }
	end
	for _, team in pairs(Stub.teams) do
		for _, hero in pairs(team) do
			if hero ~= bot then
				hero._loc = Vector(7000, 7000, 0)
			end
		end
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	local function think(from, to, groundAt)
		for step = from, to do
			Stub.time = 300 + step
			ground = groundAt(step)
			pcall(_G.ItemPurchaseThink)
		end
	end
	local function lines(what)
		local found = {}
		for _, line in ipairs(Stub.printed) do
			if string.find(line, what, 1, true) then
				found[#found + 1] = line
			end
		end
		return found
	end
	-- 400 away: on the ground at 1-3, out of the list at 4, back at 5-6 (game 242: a bundle that left the list for a
	-- scan), gone for good at 7.
	local near = Vector(400, 0, 0)
	think(1, 12, function(step)
		return (step <= 3 or step == 5 or step == 6) and near or nil
	end)
	T.eq(#lines("why=bundle camp=none"), 2, "counted when it went, twice")
	T.eq(#lines("madstone-bundle back"), 1, "the comeback is logged")
	T.eq(#lines("why=back gain=2"), 1, "and its count taken back")
	T.eq(bot._madstone.est, 2, "one bundle, 2 Madstone")
	T.eq(bot._madstoneStats.own, 1, "own counts it once")
	T.eq(bot._madstoneStats.taken, 1, "taken counts it once")
	-- 700 away when it went: too far for this bot to have taken it.
	local far = Vector(700, 0, 0)
	think(13, 16, function(step)
		return step <= 14 and far or nil
	end)
	T.eq(#lines("why=bundle camp=none"), 2, "the far bundle is not counted")
	T.eq(bot._madstone.est, 2, "still 2")
	T.eq(bot._madstoneStats.own, 1, "own does not count it either")
	-- The engine hands out a tier 1 item: the scan takes its cost off.
	bot._items[16] = Stub.newAbility("item_kobold_cup", bot)
	think(17, 18, function()
		return nil
	end)
	local craft = lines("why=craft")
	T.eq(#craft, 1, "one craft line")
	T.ok(craft[1] ~= nil and string.find(craft[1], "estBefore=2 cost=6", 1, true), "craft: " .. tostring(craft[1]))
	T.eq(bot._madstone.est, 0, "spent")
end)
