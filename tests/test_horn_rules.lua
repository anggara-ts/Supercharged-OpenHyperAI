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

-- bots/lib/systems/horn_of_battle.lua on the stub: the team check, the claim, the pickup and the holder's cast.
local function hornSetup()
	local bot = T.stub.reset({ time = 600 })
	local Horn = require(GetScriptDirectory() .. "/lib/systems/horn_of_battle")
	return bot, Horn
end

local function printedWith(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

local function countPrinted(word)
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			count = count + 1
		end
	end
	return count
end

-- A horn on the ground 50 from slot 1 (the stub's Radiant slot 1 stands at -4900,-4950).
local function dropHorn()
	local horn = T.stub.newAbility("item_horn_of_battle_greater", nil)
	local at = T.stub.Vector(-4850, -4950, 0)
	GetDroppedItemList = function()
		return { { item = horn, location = at } }
	end
	return horn
end

-- A unit whose FindItemSlot reads its stub slots.
local function realSlots(unit)
	unit.FindItemSlot = function(self, name)
		for slot = 0, 16 do
			local item = self._items[slot]
			if item ~= nil and item:GetName() == name then
				return slot
			end
		end
		return -1
	end
end

T.test("horn: a horn on the ground is logged, claimed by the nearest bot and picked up", function()
	local bot, Horn = hornSetup()
	local horn = dropHorn()
	Horn.TeamTick()
	local seen = printedWith("horn-seen where=ground")
	T.ok(seen, "the ground horn is logged")
	T.ok(string.find(seen, "name=horn_of_battle_greater", 1, true), "with its name")
	T.eq(Horn.PickupDesire(bot), 0.97, "slot 1 is nearest: team roam's desire")
	T.eq(Horn.PickupDesire(T.stub.teams[bot._team][2]), 0, "the others leave it")
	local picked = nil
	bot.Action_PickUpItem = function(_, item)
		picked = item
	end
	T.eq(Horn.TryPickup(bot), true, "an order")
	T.eq(picked, horn, "the pick-up order names the horn")
	T.ok(printedWith("horn-pickup hero="), "the pickup is logged")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)

T.test("horn: a human near the drop gets 5 s before the bots go", function()
	local bot, Horn = hornSetup()
	T.stub.teams[bot._team][2].IsBot = function()
		return false
	end
	dropHorn()
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0, "the human's turn")
	T.ok(printedWith("horn-pickup-skip why=human-wait"), "the wait is logged")
	T.stub.time = T.stub.time + 5
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0.97, "then the nearest bot")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)

T.test("horn: a held horn is blown from the backpack at the 90 s deadline", function()
	local bot, Horn = hornSetup()
	realSlots(bot)
	local horn = T.stub.newAbility("item_horn_of_battle_greater", bot)
	bot._items[6] = horn
	local cast = nil
	bot.Action_UseAbility = function(_, item)
		cast = item
	end
	Horn.TeamTick()
	T.ok(printedWith("horn-seen where=inventory"), "the held horn is logged")
	T.eq(Horn.HolderThink(bot), nil, "no push, no defence, not 90 s yet")
	T.eq(cast, nil, "not blown")
	T.stub.time = 690
	T.eq(Horn.HolderThink(bot), true, "90 s held: an order")
	T.eq(cast, horn, "the horn is blown")
	bot._items[6] = nil
	T.stub.time = 691.1
	Horn.HolderThink(bot)
	local line = printedWith("horn-cast why=deadline")
	T.ok(line, "the cast is logged")
	T.ok(string.find(line, "used=yes", 1, true), "it was used")
	T.ok(string.find(line, "held=90", 1, true), "held 90 s")
	T.ok(string.find(line, "slot=6", 1, true), "from the backpack")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)

T.test("horn: three backpack casts that did not take move the horn to a main slot", function()
	local bot, Horn = hornSetup()
	realSlots(bot)
	local horn = T.stub.newAbility("item_horn_of_battle_greater", bot)
	bot._items[6] = horn
	local dropped = nil
	bot.Action_DropItem = function(_, item)
		dropped = item
	end
	Horn.HolderThink(bot)
	T.stub.time = 690
	for _ = 1, 3 do
		T.eq(Horn.HolderThink(bot), true, "a cast")
		T.stub.time = T.stub.time + 1.1
		Horn.HolderThink(bot)
		T.stub.time = T.stub.time + 1.1
	end
	T.eq(countPrinted("used=no"), 3, "three casts, none taken")
	T.ok(string.find(printedWith("try=3"), "held=90", 1, true), "held stays the trigger's value on every try")
	T.eq(Horn.HolderThink(bot), true, "the move gives an order")
	T.eq(dropped, horn, "the horn is put down to be picked up into a main slot")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)

-- Headless 420-425 fix (goodnight 2027-01-02): a horn out of sight stays a target, and each horn has its own pickup
-- state.
T.test("horn: gone only when its spot is seen without it", function()
	local R = load()
	T.eq(R.GroundGone(1, true, 0), false, "unseen 1 s: not yet")
	T.eq(R.GroundGone(100, false, 5000), false, "out of sight: still there")
	T.eq(R.GroundGone(3, true, 5000), true, "the spot is in vision and it is not listed")
	T.eq(R.GroundGone(3, false, 200), true, "an ally stands on the spot")
	T.eq(R.WalkedTooLong(R.PICKUP_TIMEOUT), false, "60 s of walking: not yet")
	T.eq(R.WalkedTooLong(R.PICKUP_TIMEOUT + 1), true, "more than 60 s")
	T.eq(R.WalkedTooLong(nil), false, "never walked")
end)

T.test("horn: a horn out of sight stays the claimer's target; time in other modes does not count", function()
	local bot, Horn = hornSetup()
	dropHorn()
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0.97, "claimed")
	-- Everyone walks off (game 425: Tiny was held by a 1.50 outpost desire), the horn leaves the list.
	for i, member in ipairs(T.stub.teams[bot._team]) do
		member._loc = T.stub.Vector(-1000 - (6 - i) * 100, -4950, 0)
	end
	GetDroppedItemList = function()
		return {}
	end
	IsLocationVisible = function()
		return false
	end
	T.stub.time = 700
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0.97, "100 s unseen: still the target")
	local moved = nil
	bot.Action_MoveToLocation = function(_, location)
		moved = location
	end
	T.eq(Horn.TryPickup(bot), true, "a walk order")
	T.ok(moved ~= nil and math.abs(moved.x + 4850) < 1, "towards the horn's last spot")
	T.stub.time = 800
	Horn.TeamTick()
	T.eq(Horn.TryPickup(bot), true, "100 s in another mode did not time the claim out")
	T.eq(printedWith("why=timeout"), nil, "no timeout")
	-- The spot comes into vision without the horn: it is gone.
	IsLocationVisible = function()
		return true
	end
	T.stub.time = 803
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0, "forgotten once the spot is seen empty")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)

T.test("horn: the next kill's horn gets a fresh pickup state", function()
	local bot, Horn = hornSetup()
	dropHorn()
	Horn.TeamTick()
	local key = require(GetScriptDirectory() .. "/lib/systems/horn_rules").GroundKey(
		"item_horn_of_battle_greater",
		-4850,
		-4950
	)
	Horn.FailRound(key, "failed", bot, "item_horn_of_battle_greater", 600)
	Horn.FailRound(key, "timeout", bot, "item_horn_of_battle_greater", 600)
	T.ok(printedWith("left=until-next-kill"), "given up after two rounds")
	T.stub.time = 650
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0, "left alone")
	-- Game 424 t=4939: the next Tormentor kill drops a horn at the same spot.
	T.stub.teams[bot._team][3].tormentor_kill_time = 700
	T.stub.time = 700
	Horn.TeamTick()
	T.eq(Horn.PickupDesire(bot), 0.97, "the new horn is claimed")
	T.eq(countPrinted("horn-seen where=ground"), 2, "and logged as a new sighting")
	T.eq(printedWith("[SHy-ERROR]"), nil, "no error")
end)
