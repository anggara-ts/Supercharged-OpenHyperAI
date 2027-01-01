-- bots/lib/systems/horn_rules.lua (#696): the Horn of Battle pickup claim, the use trigger and the cast follow-up.
local T = ...

local function load()
	T.stub.reset()
	return require(GetScriptDirectory() .. "/lib/systems/horn_rules")
end

T.test("horn: both horns are named", function()
	local R = load()
	T.ok(R.NAMES.item_horn_of_battle_greater, "greater horn")
	T.ok(R.NAMES.item_horn_of_battle, "lesser horn")
	T.ok(not R.NAMES.item_aegis, "not the Aegis")
end)

T.test("horn: both horns are shareable, never foreign", function()
	T.stub.reset()
	local ForeignItems = require(GetScriptDirectory() .. "/lib/systems/foreign_items")
	T.ok(ForeignItems.SHAREABLE.item_horn_of_battle_greater, "greater horn shareable")
	T.ok(ForeignItems.SHAREABLE.item_horn_of_battle, "lesser horn shareable")
	T.eq(ForeignItems.IsForeignOwner("item_horn_of_battle_greater", 3, 7), false, "another owner is not foreign")
end)

T.test("horn: the nearest bot with room claims it", function()
	local R = load()
	local bots = {
		{ id = "lion", dist = 900, free = 2 },
		{ id = "sven", dist = 400, free = 0 },
		{ id = "lina", dist = 600, free = 1 },
	}
	local winner, why, dist = R.Claimer(bots, nil, 0, 0, 3)
	T.eq(winner, "lina", "sven's bag is full, lina is next nearest")
	T.eq(why, nil, "no skip reason")
	T.eq(dist, 600, "lina's distance")
	winner = R.Claimer({ { id = "b", dist = 500, free = 1 }, { id = "a", dist = 500, free = 1 } }, nil, 0, 0, 2)
	T.eq(winner, "a", "a tie goes to the lower id")
end)

T.test("horn: nobody with room, far, or no bots", function()
	local R = load()
	local winner, why = R.Claimer({ { id = "a", dist = 100, free = 0 } }, nil, 0, 0, 1)
	T.eq(winner, nil, "no winner")
	T.eq(why, "bag-full", "all bags full")
	winner, why = R.Claimer({ { id = "a", dist = R.PICKUP_RANGE + 1, free = 3 } }, nil, 0, 0, 1)
	T.eq(winner, nil, "too far")
	T.eq(why, "far", "beyond the pickup range")
	winner, why = R.Claimer({}, nil, 0, 0, 0)
	T.eq(why, "nobody", "no living real bot")
end)

T.test("horn: a human near the drop gets 5 s first", function()
	local R = load()
	local bots = { { id = "a", dist = 300, free = 1 } }
	local winner, why = R.Claimer(bots, 800, 2, 0, 2)
	T.eq(winner, nil, "the human's turn")
	T.eq(why, "human-wait", "waiting for the human")
	winner = R.Claimer(bots, 800, R.HUMAN_WAIT, 0, 2)
	T.eq(winner, "a", "after 5 s the bot goes")
	winner = R.Claimer(bots, R.HUMAN_RADIUS + 1, 0, 0, 2)
	T.eq(winner, "a", "a human farther away does not hold it")
end)

T.test("horn: not while they outnumber us at the drop", function()
	local R = load()
	local bots = { { id = "a", dist = 300, free = 1 } }
	local winner, why = R.Claimer(bots, nil, 10, 3, 2)
	T.eq(winner, nil, "no pickup")
	T.eq(why, "enemies", "outnumbered at the drop")
	winner = R.Claimer(bots, nil, 10, 2, 2)
	T.eq(winner, "a", "even numbers go")
end)

T.test("horn: the push lane needs three in one lane", function()
	local R = load()
	local lanes = { 1, 2, 3 }
	T.eq(R.PushLane({ [1] = 2, [2] = 2 }, lanes), nil, "two and two is no group push")
	T.eq(R.PushLane({ [3] = 3 }, lanes), 3, "three in bot")
	T.eq(R.PushLane({ [1] = 3, [2] = 4 }, lanes), 2, "the bigger group")
	T.eq(R.PushLane(nil, lanes), nil, "no counts")
end)

T.test("horn: use order push, defend, deadline", function()
	local R = load()
	local why, lane = R.UseWhy(2, 1, 100)
	T.eq(why, "push", "push first")
	T.eq(lane, 2, "the pushed lane")
	why, lane = R.UseWhy(nil, 1, 100)
	T.eq(why, "defend", "then defend")
	T.eq(lane, 1, "the attacked lane")
	why, lane = R.UseWhy(nil, nil, R.DEADLINE)
	T.eq(why, "deadline", "90 s after it was first held")
	T.eq(lane, nil, "the caller picks mid")
	T.eq(R.UseWhy(nil, nil, R.DEADLINE - 1), nil, "held 89 s: not yet")
end)

T.test("horn: ready in a main slot and in the backpack", function()
	local R = load()
	T.eq(R.Ready(0, true, 0), true, "main, castable")
	T.eq(R.Ready(5, false, 0), false, "main, not castable")
	T.eq(R.Ready(6, false, 0), true, "backpack: the cooldown decides")
	T.eq(R.Ready(8, true, 12), false, "backpack on cooldown")
	T.eq(R.Ready(16, true, 0), false, "never the neutral slot")
	T.eq(R.Ready(-1, true, 0), false, "not held")
end)

T.test("horn: after a cast", function()
	local R = load()
	T.eq(R.AfterCast(true, 1, 6, false), "done", "gone: done")
	T.eq(R.AfterCast(false, 1, 6, true), "retry", "first miss: cast again")
	T.eq(R.AfterCast(false, R.CAST_TRIES, 7, true), "move", "backpack misses with a free main slot: move it")
	T.eq(R.AfterCast(false, R.CAST_TRIES, 7, false), "main-full", "backpack misses, main full")
	T.eq(R.AfterCast(false, R.CAST_TRIES, 2, true), "give-up", "main slot misses: give up for a while")
end)

T.test("horn: ground key rounds the location", function()
	local R = load()
	T.eq(
		R.GroundKey("item_horn_of_battle_greater", 1000, -2010),
		R.GroundKey("item_horn_of_battle_greater", 1010, -2000)
	)
	T.ok(R.GroundKey("item_horn_of_battle", 0, 0) ~= R.GroundKey("item_horn_of_battle_greater", 0, 0), "by name")
end)
