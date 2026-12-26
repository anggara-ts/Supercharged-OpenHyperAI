-- bots/lib/systems/human_order_rules.lua (#306): a forced order gives way to retreat on the way when outnumbered, and a
-- forced Roshan order out of the enemy base regroups at one waypoint, spread, before the pit.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_chaos_knight" })
	return require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
end

-- Game 254, t=2623: Chaos Knight under a force-all Roshan order, 96% HP, retreat 0.70, about 5000 from the pit; the
-- lane rule counted 3 of ours against 4 of theirs within 1200 (the rule here counts within 1600, where his three
-- allies near him made it even). Maintainer, 2026-12-26: "sure the bots can retreat than feed the enemies".
T.test("human orders: a forced order outnumbered on the way stays under the bot's retreat", function()
	local R = rules()
	T.eq(R.OutnumberedOnWay("rosh", "force-all", 4993, 4, 3), true, "4 against 3, far from the pit")
	T.near(R.OrderDesire("force-all", 0.96, 0.70, true), 0.68, 1e-9, "the order stays under a 0.70 retreat")
	T.ok(R.OrderDesire("force-all", 0.96, 0.70, true) < 0.70, "so the retreat mode wins")
	T.near(R.OrderDesire("force-all", 1, 0.70, false), 0.97, 1e-9, "not outnumbered: the order as before")
	T.near(R.OrderDesire("force-all", 1, 0.01, true), 0, 1e-9, "never under 0")
	T.near(R.OrderDesire("force-all", 1, nil, true), 0.97, 1e-9, "no retreat desire known: not cut")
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

T.test("human orders: the outnumbered yield holds a few seconds, arriving ends it", function()
	local R = rules()
	local yield, held = R.OnWayYield(true, nil, 100, false)
	T.eq(yield, true, "outnumbered: yields")
	T.near(held, 100 + R.ON_WAY_HOLD_SECONDS, 1e-9, "held for ON_WAY_HOLD_SECONDS")
	T.eq(R.OnWayYield(false, held, 101, false), true, "still held a second later")
	T.eq(R.OnWayYield(false, held, 100 + R.ON_WAY_HOLD_SECONDS, false), false, "the hold ends")
	T.eq(R.OnWayYield(true, held, 101, true), false, "arrived at the spot: no yield")
	T.eq(select(2, R.OnWayYield(false, held, 101, true)), nil, "and no hold left")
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
