-- bots/lib/systems/human_order_rules.lua (#306): a forced order outnumbered on the way backs off out of reach, and a
-- forced Roshan order out of the enemy base regroups at one waypoint, spread, before the pit.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_chaos_knight" })
	return require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
end

-- Game 254, t=2623: Chaos Knight under a force-all Roshan order, 96% HP, retreat 0.70, about 5000 from the pit; the
-- lane rule counted 3 of ours against 4 of theirs within 1200 (the rule here counts within 1600, where his three
-- allies near him made it even). Maintainer, 2026-12-26: "sure the bots can retreat than feed the enemies".
T.test("human orders: a forced order outnumbered on the way lets go of the bot", function()
	local R = rules()
	T.eq(R.OutnumberedOnWay("rosh", "force-all", 4993, 4, 3), true, "4 against 3, far from the pit")
	T.near(R.OrderDesire("force-all", 0.96, 0.70, true), 0, 1e-9, "the order lets go (the back-off takes the bot)")
	T.near(R.OrderDesire("force-all", 1, nil, true), 0, 1e-9, "also with no retreat desire known")
	T.near(R.OrderDesire("force-all", 1, 0.70, false), 0.97, 1e-9, "not outnumbered: the order as before")
	T.near(R.OrderDesire("ask", 1, 0.5, true), 0.75, 1e-9, "a request is not changed by it")
	-- At the spot nothing changes (the game 078 rule).
	T.eq(R.OutnumberedOnWay("rosh", "force-all", R.ON_WAY_ARRIVE, 5, 2), false, "at the spot: no yield")
	T.ok(R.ON_WAY_ARRIVE >= R.ON_WAY_RADIUS, "enemy heroes at the spot do not count against a bot already there")
	T.eq(R.OutnumberedOnWay("rosh", "force-all", 5000, 3, 3), false, "even numbers: the order holds")
	T.eq(R.OutnumberedOnWay("rosh", "force-all", 5000, 1, 1), false, "one enemy hero never counts as outnumbered")
	T.eq(R.OutnumberedOnWay("rosh", "force-all", 5000, 2, 1), true, "two against the bot alone")
	T.eq(R.OutnumberedOnWay("rosh", "ask", 5000, 4, 1), false, "a request already fades and leaves")
	T.eq(R.OutnumberedOnWay("focus", "force-near", 5000, 4, 1), false, "a hero order is the fight itself")
	for _, kind in ipairs({ "push", "defend", "farm", "move", "group" }) do
		T.eq(R.OutnumberedOnWay(kind, "force-near", 5000, 3, 2), true, kind .. ": a fixed spot gives way too")
	end
	-- The existing rules stay as they were.
	T.near(R.OrderDesire("force-near", 1, 0.9), 0.88, 1e-9, "a 0.9 retreat rule still wins")
	T.near(R.OrderDesire("force-near", 1, 0.5), 0.97, 1e-9, "a mild retreat still does not cut it")
end)

T.test("human orders: the outnumbered yield holds until the bot has left, arriving ends it", function()
	local R = rules()
	local far = R.ON_WAY_BACK_DIST
	local yield, held = R.OnWayYield(true, nil, 100, false, 0)
	T.eq(yield, true, "outnumbered: yields")
	T.near(held, 100 + R.ON_WAY_HOLD_SECONDS, 1e-9, "held for ON_WAY_HOLD_SECONDS")
	T.eq(R.OnWayYield(false, held, 101, false, far), true, "still held a second later, even far away")
	T.eq(R.OnWayYield(false, held, 100 + R.ON_WAY_HOLD_SECONDS, false, far), false, "held out and left: goes on")
	T.eq(R.OnWayYield(false, held, 100 + R.ON_WAY_HOLD_SECONDS, false, far - 1), true, "not far enough: still yields")
	T.eq(R.OnWayYield(false, held, 100 + R.ON_WAY_HOLD_SECONDS, false, nil), true, "distance unknown: still yields")
	T.eq(R.OnWayYield(false, nil, 200, false, 0), false, "never yielded: nothing to hold")
	T.eq(R.OnWayYield(true, held, 101, true, 0), false, "arrived at the spot: no yield")
	T.eq(select(2, R.OnWayYield(false, held, 101, true, 0)), nil, "and no hold left")
end)

-- Game 256, t=5828-5845 (a forced push into Radiant's base, 5 enemy heroes against 2-4 of ours): the old yield only
-- dropped the order (retreat=0.00 order=0.00), the attack mode (0.95) and the farm mode kept the bots in the fight, and
-- one read of fewer enemies resumed it at the same spot (Life Stealer, under Rupture, t=5836 held=7.8 dist=2878, then
-- yielded again t=5837 at dist=2878). Naga died t=5839, Necrophos t=5845.
T.test("human orders: the on-way yield walks the bot out and resumes only once it left", function()
	local R = rules()
	-- Life Stealer: outnumbered at t=5828, the enemy heroes drop out of the count at t=5836 while he stands.
	local yield, held = R.OnWayYield(true, nil, 5828, false, 0)
	T.eq(yield, true, "t=5828 yields")
	yield, held = R.OnWayYield(true, held, 5832, false, 0)
	yield, held = R.OnWayYield(false, held, 5836, false, 30)
	T.eq(yield, true, "t=5836, held out but still where he was: no resume")
	-- Dazzle: yields t=5832 at dist 3017, the count drops t=5836 after a short walk, then he has walked out.
	yield, held = R.OnWayYield(true, nil, 5832, false, 0)
	T.eq(R.OnWayYield(false, held, 5836, false, 400), true, "t=5836, 400 from the anchor: still backing off")
	T.eq(R.OnWayYield(false, held, 5840, false, R.ON_WAY_BACK_DIST + 100), false, "t=5840, out of reach: goes on")
	-- The back-off outbids the attack mode that held Necrophos (0.95 at t=5839) and stays under a strong retreat.
	T.near(R.OnWayBackDesire(0, nil), R.FORCED_DESIRE, 1e-9, "no retreat: a forced order's desire")
	T.ok(R.OnWayBackDesire(0, nil) > 0.95, "above the 0.95 attack")
	local latch = R.DangerLatch(nil, "attack", 1.22)
	T.near(R.OnWayBackDesire(0.3, latch), 1.24, 1e-9, "a 1.22 attack seen holding it is outbid")
	T.near(R.OnWayBackDesire(0.98, latch), 0.96, 1e-9, "a 0.98 retreat keeps its mode (Naga t=5831)")
	T.near(R.OnWayBackDesire(nil, nil), R.FORCED_DESIRE, 1e-9, "no retreat known")
	-- The step: away from the enemy heroes, toward our fountain.
	local x, y = R.OnWayBackStep(0, 0, 1000, 0, -5000, 0)
	T.near(x, -R.ON_WAY_STEP, 1e-6, "enemies east, home west: straight west")
	T.near(y, 0, 1e-6, "no sideways drift")
	x, y = R.OnWayBackStep(0, 0, 0, 1000, -5000, 0)
	local len = math.sqrt(x * x + y * y)
	T.near(len, R.ON_WAY_STEP, 1e-6, "one step long")
	T.ok(x < 0 and y < 0, "enemies north, home west: south-west")
	x, y = R.OnWayBackStep(0, 0, nil, nil, 0, -5000)
	T.near(x, 0, 1e-6, "no enemy known: toward home")
	T.near(y, -R.ON_WAY_STEP, 1e-6, "toward home, one step")
	x, y = R.OnWayBackStep(0, 0, 0, 0, 0, 0)
	T.eq(x == 0 and y == 0, true, "no direction at all: the fountain itself")
	-- In our own base the base's modes decide (a forced push elsewhere while the enemy sieges us).
	T.eq(R.OnWayBackWanted(R.ON_WAY_HOME_RADIUS), false, "in our base: no back-off")
	T.eq(R.OnWayBackWanted(R.ON_WAY_HOME_RADIUS + 1), true, "out of it: back off")
	T.eq(R.OnWayBackWanted(nil), true, "no Ancient known: back off")
end)

-- Game 254, 43:39: Dire at Radiant's mid barracks when the order came; each bot walked alone. Maintainer, 2026-12-26:
-- "be careful when walking together could caught by group damager".
T.test("human orders: a forced Roshan order from the enemy base regroups, spread", function()
	local R = rules()
	T.eq(R.RegroupWanted("rosh", "force-all", true, 5), true, "in the enemy base, five alive")
	T.eq(R.RegroupWanted("rosh", "force-near", true, 3), true, "three alive")
	T.eq(R.RegroupWanted("rosh", "force-all", true, 2), false, "two alive: straight to the pit")
	T.eq(R.RegroupWanted("rosh", "force-all", false, 5), false, "not in the enemy base")
	T.eq(R.RegroupWanted("rosh", "ask", true, 5), false, "a request")
	T.eq(R.RegroupWanted("push", "force-all", true, 5), false, "a push order")
	-- Slots: a few hundred apart, so one area spell does not catch them all.
	local slots = R.RegroupSlots(5, 0, 1)
	T.eq(#slots, 5, "one slot per walker")
	T.near(slots[1].y, 0, 1e-9, "the first at the waypoint, along the way")
	local closest = math.huge
	for i = 1, #slots do
		for j = i + 1, #slots do
			local dx, dy = slots[i].x - slots[j].x, slots[i].y - slots[j].y
			closest = math.min(closest, math.sqrt(dx * dx + dy * dy))
		end
	end
	T.ok(closest >= 400, "every two walkers at least 400 apart (" .. string.format("%.0f", closest) .. ")")
	T.ok(slots[3].y < slots[2].y, "later slots farther back the way they come")
	T.eq(#R.RegroupSlots(0, 1, 0), 0, "no walkers, no slots")
	-- Steps.
	T.eq(R.RegroupStep(nil, 10, 5, 2), "waypoint", "walking to its slot")
	T.eq(R.RegroupStep(nil, 40, R.REGROUP_WALK_SECONDS, 2), "go", "a walk that takes too long goes on")
	T.eq(R.RegroupStep(10, 12, 12, 2), "wait", "at its slot, others still coming")
	T.eq(R.RegroupStep(10, 12, 12, 0), "go", "everyone there: go")
	T.eq(R.RegroupStep(10, 10 + R.REGROUP_WAIT_SECONDS, 20, 1), "go", "the wait is capped")
	-- A walker already out past the waypoint (it retreated, TP'd or respawned) does not walk back in.
	T.eq(R.RegroupStep(nil, 10, 5, 2, true), "go", "out past the waypoint: go")
	T.eq(R.RegroupPassed(R.REGROUP_OUT_DIST), false, "at the waypoint's distance: not past it")
	T.eq(R.RegroupPassed(R.REGROUP_OUT_DIST + R.REGROUP_JOIN), true, "well past it")
	T.eq(R.RegroupPassed(nil), false, "no distance: not past")
	-- A repeated ping (game 254: orders 39 and 40 one second apart) keeps a young plan.
	T.eq(R.RegroupFresh(1), true, "a plan a second old is kept")
	T.eq(R.RegroupFresh(R.REGROUP_WALK_SECONDS + R.REGROUP_WAIT_SECONDS), false, "an old plan is made again")
	T.eq(R.RegroupFresh(nil), false, "no plan")
end)
