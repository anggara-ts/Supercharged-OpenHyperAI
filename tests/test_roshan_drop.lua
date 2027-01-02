-- Making room for a Roshan item (#15): Item.TryPickupRoshanDrop / Item.RoshanDropDesire.
-- Game 051: one Banner cost Keeper three items, because every think dropped another item until the first
-- drop order landed, and only the last one was remembered.
local T = ...
local Stub = T.stub

local COSTS = {
	item_boots = 500,
	item_magic_wand = 450,
	item_ogre_axe = 1000,
	item_force_staff = 2200,
	item_glimmer_cape = 2150,
	item_ultimate_scepter = 4200,
	item_ward_observer = 0,
	item_ward_sentry = 0,
	item_clarity = 50,
	item_wraith_band = 505,
	item_quarterstaff = 900,
	item_gem = 900,
	item_cheese = 1000,
	item_refresher_shard = 1000,
}

-- A hero with a bag, and a ground the drop / pick-up orders act on only when the test says so (land()).
local function scene(mainItems, backpackItems)
	local unit = Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local world = { bag = {}, ground = {}, orders = {}, pending = nil }
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	for index, name in ipairs(mainItems) do
		world.bag[index - 1] = newItem(name)
	end
	for index, name in ipairs(backpackItems) do
		world.bag[5 + index] = newItem(name)
	end
	unit.GetItemInSlot = function(_, slot)
		return world.bag[slot]
	end
	unit.FindItemSlot = function(_, name)
		for slot = 0, 8 do
			if world.bag[slot] ~= nil and world.bag[slot]:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.Action_DropItem = function(_, item)
		world.orders[#world.orders + 1] = "drop " .. item:GetName()
		world.pending = { kind = "drop", item = item }
	end
	unit.Action_PickUpItem = function(_, item)
		world.orders[#world.orders + 1] = "pick " .. item:GetName()
		world.pending = { kind = "pick", item = item }
	end
	unit.Action_MoveToLocation = function()
		world.orders[#world.orders + 1] = "move"
	end
	_G.GetItemCost = function(name)
		return COSTS[name] or 0
	end
	_G.GetDroppedItemList = function()
		return world.ground
	end
	Item.ShouldClaimRoshanDrop = function()
		return true
	end
	-- offset: that far east of the hero (default: at its feet).
	function world.putOnGround(name, offset)
		local at = unit:GetLocation()
		world.ground[#world.ground + 1] = { item = newItem(name), location = Vector(at.x + (offset or 0), at.y, at.z) }
	end
	-- The last order takes effect.
	function world.land()
		local order = world.pending
		world.pending = nil
		if order == nil then
			return
		end
		if order.kind == "drop" then
			for slot = 0, 8 do
				if world.bag[slot] == order.item then
					world.bag[slot] = nil
				end
			end
			world.ground[#world.ground + 1] = { item = order.item, location = unit:GetLocation() }
		else
			for index, drop in ipairs(world.ground) do
				if drop.item == order.item then
					table.remove(world.ground, index)
					break
				end
			end
			for _, slot in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8 }) do
				if world.bag[slot] == nil then
					world.bag[slot] = order.item
					break
				end
			end
		end
	end
	function world.printed(pattern)
		local count = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern) then
				count = count + 1
			end
		end
		return count
	end
	return unit, Item, world
end

local FULL_MAIN = {
	"item_boots",
	"item_magic_wand",
	"item_ogre_axe",
	"item_force_staff",
	"item_glimmer_cape",
	"item_ultimate_scepter",
}

T.test("roshan drop: one item is dropped for the Aegis, however often the think runs", function()
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_aegis")
	Stub.time = 2294
	for _ = 1, 6 do
		T.ok(Item.TryPickupRoshanDrop(unit), "busy with the Aegis")
		Stub.time = Stub.time + 0.1
	end
	T.eq(table.concat(world.orders, ","), "drop item_magic_wand", "one drop order, the cheapest main item")
	T.eq(world.printed("room dropped magic_wand for=aegis cost=450 backpack%-free=2"), 1, "the drop is logged")
	world.land()
	T.ok(Item.TryPickupRoshanDrop(unit), "takes the Aegis")
	T.eq(world.orders[#world.orders], "pick item_aegis", "into the freed slot")
	world.land()
	Stub.time = Stub.time + 1.5
	T.eq(Item.RoshanDropDesire(unit), 1.02, "the desire stays up for the dropped item, above retreat")
	T.ok((unit._noTpUntil or -999) > Stub.time, "and no TP before it is back (game 084)")
	T.eq(world.printed("tp%-hold why=room%-return"), 1, "the hold is logged")
	T.ok(Item.TryPickupRoshanDrop(unit), "fetches the dropped item")
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "the Magic Wand again")
	world.land()
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	T.eq(world.printed("room picked%-up magic_wand"), 1, "the pick-up is logged")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to do")
	T.eq(unit:FindItemSlot("item_magic_wand"), 7, "it came back into the backpack")
end)

T.test("roshan drop: the Banner goes into the backpack and nothing is dropped for it", function()
	-- 7.42: the Banner is used from the backpack (game file: AllowedInBackpack 1).
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_roshans_banner")
	Stub.time = 2294
	T.ok(Item.TryPickupRoshanDrop(unit), "takes the Banner")
	T.eq(table.concat(world.orders, ","), "pick item_roshans_banner", "picked up, no drop order")
	world.land()
	T.eq(unit:FindItemSlot("item_roshans_banner"), 7, "it sits in the backpack")
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	T.eq(world.printed("room dropped"), 0, "nothing was dropped")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to do")
end)

T.test("roshan drop: a full backpack leaves the Banner alone but still makes room for the Aegis", function()
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer", "item_ward_observer", "item_ward_observer" })
	world.putOnGround("item_roshans_banner")
	Stub.time = 2294
	T.ok(not Item.TryPickupRoshanDrop(unit), "no room: the Banner is left")
	T.eq(#world.orders, 0, "nothing is dropped")
	T.eq(world.printed("room skip roshans_banner why=bag%-full"), 1, "the skip is logged")
	T.eq(Item.RoshanDropDesire(unit), 0, "and the bot does not stand at it")
	world.ground = {}
	world.putOnGround("item_aegis")
	Stub.time = Stub.time + 31
	T.ok(Item.TryPickupRoshanDrop(unit), "the Aegis is worth an item")
	T.eq(table.concat(world.orders, ","), "drop item_magic_wand", "one drop")
end)

T.test("roshan drop: an item not fetched in 30 s is remembered and fetched when it is safe", function()
	-- Maintainer, 2026-12-23: items dropped in the pit were never taken back after a fight, nor bought again.
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_aegis")
	Stub.time = 3757
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Stub.time = Stub.time + 31
	T.ok(not Item.TryPickupRoshanDrop(unit), "the 30 s return window ends")
	T.eq(world.printed("room lost magic_wand why=timeout keep=yes"), 1, "the loss is logged, the item kept in mind")
	T.eq(#(unit._roshLost or {}), 1, "remembered with its spot")
	Stub.time = Stub.time + 1
	T.eq(Item.RoshanDropDesire(unit), Item.ROSH_LOST_FETCH_DESIRE, "team roam walks back for it")
	T.eq(world.printed("room fetch magic_wand"), 1, "the fetch line")
	T.ok(not Item.TryPickupRoshanDrop(unit), "no walk from another mode's think")
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	T.ok(Item.TryPickupRoshanDrop(unit), "fetches it in team roam")
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "pick order")
	world.land()
	Stub.time = Stub.time + 1
	Item.RoshanDropDesire(unit)
	T.eq(world.printed("room picked%-up magic_wand why=fetched"), 1, "back in the bag")
	T.eq(unit._roshLost, nil, "nothing left to remember")
	T.eq(Item.RoshanDropDesire(unit), 0, "the desire drops")
end)

T.test("roshan drop: a remembered item is not fetched with an enemy hero near", function()
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_magic_wand", 50)
	unit._roshLost = {
		{ name = "item_magic_wand", location = world.ground[1].location, countBefore = 1, at = Stub.time },
	}
	local enemy = Stub.teams[unit:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	enemy._loc = Vector(unit._loc.x + 500, unit._loc.y, 0)
	T.eq(Item.RoshanDropDesire(unit), 0, "no walk back with an enemy hero 500 away")
	T.eq(#unit._roshLost, 1, "still remembered")
end)

T.test("roshan drop: a walk back that does not get the item is given up for a while", function()
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_quarterstaff", 50)
	unit._roshLost = {
		{ name = "item_quarterstaff", location = world.ground[1].location, countBefore = 1, at = Stub.time },
	}
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	local start = Stub.time
	while Stub.time < start + 22 do
		Stub.time = Stub.time + 1
		Item.RoshanDropDesire(unit)
		Item.TryPickupRoshanDrop(unit)
		world.pending = nil -- the pick-up never lands
	end
	T.eq(world.printed("room fetch%-giveup quarterstaff tries=1"), 1, "given up once after 20 s")
	Stub.time = Stub.time + 1
	T.eq(Item.RoshanDropDesire(unit), 0, "no walk while it backs off")
	T.eq(#unit._roshLost, 1, "still remembered")
end)

T.test("roshan drop: a remembered item seen gone is bought again, an unseen one is not", function()
	local unit, Item, world = scene(FULL_MAIN, {})
	local spot = Vector(unit._loc.x + 2000, unit._loc.y, 0)
	-- A Quarterstaff (the bag holds a Magic Wand, which would read as back).
	unit._roshLost = { { name = "item_quarterstaff", location = spot, countBefore = 1, at = Stub.time } }
	unit.purchaseListInReverseOrder = { "item_butterfly", "item_black_king_bar" }
	unit.currBuyingItemInPurchaseList = "item_black_king_bar"
	local visible = false
	local originalVisible = _G.IsLocationVisible
	_G.IsLocationVisible = function()
		return visible
	end
	Stub.time = Stub.time + 1
	Item.RoshanDropDesire(unit)
	Stub.time = Stub.time + 5
	Item.RoshanDropDesire(unit)
	T.eq(world.printed("room rebuy"), 0, "the spot is in the fog: no guess")
	T.eq(#unit._roshLost, 1, "still remembered")
	visible = true
	Stub.time = Stub.time + 1
	Item.RoshanDropDesire(unit)
	visible = false
	Stub.time = Stub.time + 5
	Item.RoshanDropDesire(unit)
	T.eq(world.printed("room rebuy"), 0, "seen missing: waits (it may come back)")
	Stub.time = Stub.time + 11
	Item.RoshanDropDesire(unit)
	T.eq(world.printed("room lost quarterstaff why=gone keep=no"), 1, "gone")
	T.eq(world.printed("room rebuy quarterstaff why=gone rebuy=yes"), 1, "bought again")
	T.eq(unit._roshLost, nil, "forgotten")
	local list = unit.purchaseListInReverseOrder
	T.eq(list[#list], "item_black_king_bar", "the item being bought stays on top (it is popped when bought)")
	T.eq(list[#list - 1], "item_quarterstaff", "the Quarterstaff is bought next")
	_G.IsLocationVisible = originalVisible
end)

T.test("roshan drop: a backpack item goes into a free main slot by a drop and a pick-up", function()
	-- #218: bot swaps never take effect; the maintainer (2026-12-23): "use item drop instead".
	local main = { "item_boots", "item_magic_wand", "item_ogre_axe", "item_force_staff", "item_glimmer_cape" }
	local unit, Item, world = scene(main, { "item_ward_observer", "item_gem" })
	T.eq(Item.RoshanDropDesire(unit), 0, "not with allies next to him (their item mode)")
	for _, ally in ipairs(Stub.teams[unit:GetTeam()]) do
		if ally ~= unit then
			ally._loc = Vector(ally._loc.x + 3000, ally._loc.y, 0)
		end
	end
	-- #119 item 40: not while a TP scroll channels (games 349, 372, 385: the drop did not land) or a cast hold is on.
	unit.IsChanneling = function()
		return true
	end
	T.eq(Item.RoshanDropDesire(unit), 0, "not during a TP channel")
	T.eq(world.printed("backpack%-move%-skip why=channel item=gem from=7"), 1, "the skip line")
	unit.IsChanneling = nil
	unit._castHoldUntil = Stub.time + 1
	T.eq(Item.RoshanDropDesire(unit), 0, "not during a hero's cast hold")
	unit._castHoldUntil = nil
	T.eq(Item.RoshanDropDesire(unit), 0.97, "team roam for the move")
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	T.ok(Item.TryPickupRoshanDrop(unit), "puts it down")
	T.eq(world.orders[#world.orders], "drop item_gem", "the Gem first (main-only), not the cheaper ward")
	T.eq(world.printed("backpack%-move item=gem from=7"), 1, "the move line")
	T.ok(
		(unit._noTpUntil or -999) > Stub.time,
		"no TP in the same instant (game 252 t=769: Lion's lotus stayed behind)"
	)
	T.eq(world.printed("tp%-hold why=room%-drop"), 1, "the hold line")
	world.land()
	T.ok(Item.TryPickupRoshanDrop(unit), "picks it up")
	T.eq(world.orders[#world.orders], "pick item_gem", "pick order")
	world.land()
	Stub.time = Stub.time + 1.5
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	T.ok(unit:FindItemSlot("item_gem") <= 5, "in a main slot")
	T.eq(world.printed("backpack%-move%-result item=gem result=main"), 1, "the result line")
end)

T.test("roshan drop: the item put aside for the Aegis comes back, is not sold, and goes back to a main slot", function()
	-- Maintainer, 2026-11-23: put even a high-value item aside for the Aegis, "but do not mark the item to sell".
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_aegis")
	Stub.time = 2294
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Stub.time = Stub.time + 1.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "fetches the Magic Wand")
	world.land()
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	T.eq(world.printed("aegis%-room item=magic_wand how=drop pickedBack=yes"), 1, "the result line")
	unit:ActionImmediate_SellItem(unit:GetItemInSlot(unit:FindItemSlot("item_magic_wand")))
	T.eq(world.printed("sell%-skip item=magic_wand why=aegis%-aside"), 1, "the sale is refused")
	-- The Aegis is used: its slot is free, the Magic Wand waits in the backpack.
	for slot = 0, 5 do
		if world.bag[slot] ~= nil and world.bag[slot]:GetName() == "item_aegis" then
			world.bag[slot] = nil
		end
	end
	Stub.time = Stub.time + 60
	T.eq(Item.RoshanDropDesire(unit), 0, "not with allies next to him (their item mode)")
	for _, ally in ipairs(Stub.teams[unit:GetTeam()]) do
		if ally ~= unit then
			ally._loc = Vector(ally._loc.x + 3000, ally._loc.y, 0)
		end
	end
	T.ok(Item.RoshanDropDesire(unit) > 0, "team roam brings it back")
	T.ok(not Item.TryPickupRoshanDrop(unit), "only from team roam's Think")
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	T.ok(Item.TryPickupRoshanDrop(unit), "puts it down")
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "drop order")
	world.land()
	T.ok(Item.TryPickupRoshanDrop(unit), "picks it up")
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "pick order")
	world.land()
	Stub.time = Stub.time + 1.5
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	T.ok(unit:FindItemSlot("item_magic_wand") <= 5, "back in a main slot")
	T.eq(world.printed("aegis%-restore item=magic_wand how=drop pickedBack=yes"), 1, "the restore line")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to do")
end)

T.test("roshan drop: with the whole bag full a cheaper backpack item is left for the item put aside", function()
	local unit, Item, world = scene(FULL_MAIN, { "item_clarity", "item_ward_observer", "item_ward_sentry" })
	world.putOnGround("item_aegis")
	Stub.time = 2294
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the Aegis is worth an item, even with a full backpack")
	world.land()
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Stub.time = Stub.time + 1.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_clarity", "the Clarity makes room for the Magic Wand")
	T.eq(world.printed("room left clarity for=magic_wand cost=50"), 1, "logged")
	world.land()
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "then the Magic Wand")
	world.land()
	Stub.time = Stub.time + 1.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("aegis%-room item=magic_wand how=drop pickedBack=yes"), 1, "it came back")
	T.eq(world.printed("room dropped"), 1, "one item dropped for the Aegis itself")
end)

T.test("roshan drop: a full bag leaves its cheapest item behind at once, not a pick-up order every think", function()
	-- Game 128, 44:09-44:49: Sniper took the Aegis with all nine slots full; the refill chain put four items down,
	-- three came back, and for the Magic Wand he sent 193 pick-up orders ("no room") and stood still until the
	-- 30 s timeout. Here the cheapest one (Clarity) goes down second, so fetching in drop order would leave the
	-- Quarterstaff instead.
	local unit, Item, world = scene(FULL_MAIN, { "item_clarity", "item_wraith_band", "item_quarterstaff" })
	world.putOnGround("item_aegis")
	Stub.time = 2649
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the item put aside for the Aegis")
	world.land()
	-- the engine moves each backpack item into the freed slot 1, and each goes down in turn
	for backpackSlot = 6, 8 do
		world.bag[1], world.bag[backpackSlot] = world.bag[backpackSlot], nil
		Stub.time = Stub.time + 3.5
		Item.TryPickupRoshanDrop(unit)
		world.land()
	end
	T.eq(world.printed("room drop%-again .* why=refilled"), 3, "the refill chain put the backpack down")
	Stub.time = Stub.time + 3.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_aegis", "the Aegis into the freed slot")
	world.land()
	T.ok(Item.TryPickupRoshanDrop(unit), "fetches what fits")
	T.eq(world.printed("room lost clarity why=no%-room"), 1, "the cheapest is let go at once")
	T.eq(world.printed("aegis%-room item=clarity how=drop pickedBack=no why=no%-room"), 1, "with its result line")
	T.eq(world.orders[#world.orders], "pick item_quarterstaff", "the dearest first")
	world.land()
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_wraith_band", "then the next")
	world.land()
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "then the Magic Wand")
	world.land()
	Stub.time = Stub.time + 1.5
	T.ok(not Item.TryPickupRoshanDrop(unit), "done")
	local clarityPicks = 0
	for _, order in ipairs(world.orders) do
		if order == "pick item_clarity" then
			clarityPicks = clarityPicks + 1
		end
	end
	T.eq(clarityPicks, 0, "no pick-up order for an item with no room")
	T.eq(world.printed("room lost"), 1, "one item left behind")
	-- Games 279 and 280: a refill that came back kept its 600 s sale lock (sell-skip why=aegis-aside); the first item,
	-- put aside for the Aegis, keeps its lock until the Aegis ends.
	local keep = unit._roshKeep or {}
	T.eq(keep["item_quarterstaff"], nil, "a refill back in the bag can be sold again")
	T.eq(keep["item_wraith_band"], nil, "every refill back in the bag")
	T.ok(keep["item_magic_wand"] ~= nil, "the item put aside for the Aegis stays locked")
	T.eq(world.printed("room keep%-end quarterstaff why=refill%-back first="), 1, "logged once per refill")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to stand there for")
	Stub.time = Stub.time + 1.1
	T.ok((unit._noTpUntil or -999) < Stub.time, "and the TP hold has lapsed")
end)

T.test("roshan drop: nothing is put down for the Aegis until the bot stands at it", function()
	-- Game 084, 35:01: Lina put her Null Talisman down 2s after the claim, on her way, and teleported home.
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_aegis", 500)
	Stub.time = 2099
	T.ok(Item.TryPickupRoshanDrop(unit), "walks to the Aegis")
	T.eq(table.concat(world.orders, ","), "move", "no drop order from 500 away")
	local at = unit:GetLocation()
	unit._loc = Vector(at.x + 250, at.y, at.z)
	Stub.time = 2100
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "250 away: the item goes down")
	T.eq(world.printed("room dropped magic_wand for=aegis .* dist=250 hp=1.00"), 1, "the line says how far")
end)

T.test("roshan drop: nothing is put down while retreating", function()
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_aegis")
	unit.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	Stub.time = 2101
	T.ok(not Item.TryPickupRoshanDrop(unit), "leaves it")
	T.eq(#world.orders, 0, "no drop order")
	T.eq(world.printed("room skip aegis why=retreat"), 1, "logged")
end)

T.test("roshan drop: a drop that didn't go through is repeated with the same item, not a second one", function()
	-- Game 084, 50:27: Weaver dropped a Wraith Band and 3s later a Magic Wand for one Aegis.
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_aegis")
	Stub.time = 3027
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the first drop")
	world.pending = nil -- the order is lost
	Stub.time = 3030.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the same item again")
	T.eq(world.printed("room drop%-again magic_wand slot="), 1, "logged")
	T.eq(world.printed("room dropped"), 1, "one item put aside")
end)

T.test("roshan drop: a failed Aegis drop is not cleared as picked-up before the Aegis is held", function()
	-- Match 9142687804 ~43:25: staff_of_wizardry still in main (slot=4); room picked-up why=gone then
	-- aegis-restore already-main hadAegis=no; aegis-taken lost=yes. The Aegis left the drop list for a second
	-- while the claim was still open.
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	Stub.time = 2605
	world.putOnGround("item_aegis")
	local loc = world.ground[1].location
	local team = Stub.teams[unit:GetTeam()]
	local kills = {}
	for _, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = ally == unit and 99 or 0
		ally._loc = loc
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	T.eq(Item.AegisClaim(loc), unit, "this bot is the claimer")
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "drop ordered")
	world.pending = nil
	world.ground = {}
	-- Within 3s of lastSeen so AegisTakenCheck has not yet printed lost=yes (match: clear at t=2606).
	Stub.time = 2606.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("room picked%-up"), 0, "not counted as picked up while the claim is open")
	T.eq(world.printed("aegis%-restore"), 0, "aside not cleared")
	T.eq(world.printed("aegis%-aside%-clear"), 0, "aside not cleared")
	T.ok(unit._roshAside ~= nil, "aside kept")
	T.ok(unit._roshReturn ~= nil and #unit._roshReturn > 0, "return entry kept for drop-again")
	world.putOnGround("item_aegis")
	Stub.time = 2609
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "drop-again once the Aegis is visible again")
	T.eq(world.printed("room drop%-again magic_wand .* why=still%-held"), 1, "logged")
	world.land()
	Stub.time = 2613
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_aegis", "Aegis after the slot is free")
end)

T.test("roshan drop: with enemy heroes at our Ancient only Roshan items close by count", function()
	-- Game 085, 59:00: team roam's ancient-threat gate skipped the whole Roshan drop desire (maxRange now).
	local unit, Item, world = scene(FULL_MAIN, {})
	world.putOnGround("item_aegis", 2000)
	Stub.time = 3540
	T.eq(Item.RoshanDropDesire(unit), 1.02, "the claimer walks 2000 for it")
	T.eq(Item.RoshanDropDesire(unit, 1500), 0, "not while the base is under attack")
	world.ground = {}
	world.putOnGround("item_aegis", 400)
	T.eq(Item.RoshanDropDesire(unit, 1500), 1.02, "but takes it from 400")
end)

-- A team with the Aegis lying next to slot 1, and kills per team slot.
local function claimScene(killsBySlot)
	local unit = Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local team = Stub.teams[unit:GetTeam()]
	local kills = {}
	for slot, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = killsBySlot[slot] or 0
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	local aegis = {
		GetName = function()
			return "item_aegis"
		end,
		IsNull = function()
			return false
		end,
	}
	local loc = team[1]:GetLocation()
	_G.GetDroppedItemList = function()
		return { { item = aegis, location = loc } }
	end
	local function printed(pattern)
		local count = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern) then
				count = count + 1
			end
		end
		return count
	end
	local function short(slot)
		return (string.gsub(team[slot]:GetUnitName(), "npc_dota_hero_", ""))
	end
	return unit, Item, team, loc, printed, short
end

T.test("aegis claim: one claimer for the team (best KDA of one rank), one line", function()
	local _, Item, team, loc, printed, short = claimScene({ 1, 2, 9, 0, 3 })
	for step = 0, 3 do
		Stub.time = 1869 + step
		for slot = 1, 5 do
			T.eq(Item.ShouldClaimRoshanDrop(team[slot], loc, "item_aegis"), slot == 3, "slot " .. slot)
		end
	end
	T.eq(
		printed("aegis%-claim hero=" .. short(3) .. " kda=9.00 why=[%a%-]+ .* kills=9 nw=.* passed=%-"),
		1,
		"one claim line"
	)
	T.eq(printed("aegis%-claim"), 1, "and no other")
	T.eq(printed("aegis%-claim .* enemy=%S+ skip=%-"), 1, "no underfarmed hand-over skipped: skip=-")
	-- The claimer takes it: the Aegis leaves the ground and turns up in his bag.
	_G.GetDroppedItemList = function()
		return {}
	end
	local aegisSlot = {
		GetName = function()
			return "item_aegis"
		end,
	}
	team[3].FindItemSlot = function(_, name)
		return name == "item_aegis" and 2 or -1
	end
	team[3]._items[2] = aegisSlot
	Stub.time = 1873
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken hero=" .. short(3) .. " claimer=" .. short(3) .. " match=yes"), 1, "the result line")
	Stub.time = 1880
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken"), 1, "once")
end)

T.test("aegis claim: a human who takes the Aegis late is no mismatch", function()
	-- Game 252 t=1946-1954 and t=2959-2966: the human's 5 s ran out, the claim went to a bot 2683 and 2119 away, and the
	-- human picked the Aegis up 3 s and 2 s later: `aegis-taken hero=sniper claimer=earthshaker match=no`.
	local _, Item, team, loc, printed, short = claimScene({ 1, 2, 9, 0, 3 })
	Stub.time = 1951
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "a bot has the claim")
	team[2].IsBot = function()
		return false
	end
	_G.GetDroppedItemList = function()
		return {}
	end
	team[2].FindItemSlot = function(_, name)
		return name == "item_aegis" and 2 or -1
	end
	team[2]._items[2] = {
		GetName = function()
			return "item_aegis"
		end,
	}
	Stub.time = 1954
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken hero=" .. short(2) .. " claimer=" .. short(3) .. " match=human"), 1, "match=human")
end)

T.test("aegis claim: a claimer that makes no progress is released to the next best KDA", function()
	local _, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 1869
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "slot 3 first")
	for step = 1, 6 do
		Stub.time = 1869 + step * 2
		Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis")
	end
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "slot 2 next")
	T.ok(not Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "slot 3 is out")
	T.eq(printed("aegis%-claim hero=" .. short(2) .. ".*released=" .. short(3) .. ":stuck"), 1, "the release")
end)

T.test("aegis claim: no TP while it holds the claim; when it has to leave, the claim passes on at once", function()
	-- Game 084, 35:01: the claimer Lina teleported home for a heal; Lone Druid stood 207 from the Aegis.
	local _, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 1869
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "slot 3 first")
	T.ok((team[3]._noTpUntil or -999) > Stub.time, "no TP while it holds the claim")
	T.eq(printed("tp%-hold why=claimer"), 1, "logged")
	team[3].GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	Stub.time = 1870
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "slot 2 takes over in the next think")
	T.eq(
		printed("aegis%-claim hero=" .. short(2) .. " .*why=handover .*released=" .. short(3) .. ":retreat hp=1%.00"),
		1,
		"the handover line"
	)
	team[3].GetActiveMode = function()
		return BOT_MODE_NONE
	end
	Stub.time = 1871
	T.ok(not Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "and doesn't get it back")
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "slot 2 keeps it")
end)

T.test("aegis claim: a human near gets the first 5 s, then a bot takes it", function()
	-- Maintainer decision (2026-12-25, #119): the Aegis wait goes from 15 s to 5 s, the wait of a Cheese, Shard or
	-- Banner. Game 246, t=1589-1591: the human Sniper was the claimer (`why=human dist=191`) and took it after 2 s.
	local _, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	team[2].IsBot = function()
		return false
	end
	Stub.time = 1589
	for _, slot in ipairs({ 1, 3, 4, 5 }) do
		T.ok(not Item.ShouldClaimRoshanDrop(team[slot], loc, "item_aegis"), "the human's first go: slot " .. slot)
	end
	T.eq(printed("aegis%-claim hero=" .. short(2) .. " .*why=human "), 1, "the human's claim line")
	Stub.time = 1593.9
	T.ok(not Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "still the human's at 4.9 s")
	Stub.time = 1594
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "5 s on: the bot with the most kills")
	T.eq(printed("aegis%-claim hero=" .. short(3) .. " "), 1, "the bot's claim line")
	T.eq(printed("aegis%-claim"), 2, "two lines: the human's go, then the bot's claim")
	T.eq(
		printed("human%-wait%-end aegis human=" .. short(2) .. " after=5 taker=" .. short(3)),
		1,
		"the end of the human's go, as for a Cheese, Shard or Banner"
	)
	Stub.time = 1596
	Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis")
	T.eq(printed("human%-wait%-end"), 1, "once per Aegis")
end)

T.test("aegis claim: an Aegis out of sight keeps its claim and the human's first 5 s (b1e1ed2)", function()
	-- `aegis-claim hero=largo why=human dist=421` at t=2066, the team lost sight of the pit at about t=2068,
	-- `aegis-taken hero=none claimer=largo lost=yes` at t=2071 with the Aegis still there, and at t=2078 a second
	-- `aegis-claim hero=largo why=human dist=341`: a new 5 s first go. Invoker took it at t=2089.
	local _, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	team[2].IsBot = function()
		return false
	end
	local inSight = _G.GetDroppedItemList
	Stub.time = 2066
	T.ok(not Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the human's first go")
	T.eq(printed("aegis%-claim hero=" .. short(2) .. " .*why=human "), 1, "the human's claim line")
	-- Out of the team's sight: not in the dropped list, its spot in the fog.
	_G.GetDroppedItemList = function()
		return {}
	end
	_G.IsLocationVisible = function()
		return false
	end
	for step = 0, 6 do
		Stub.time = 2067 + step
		Item.RoshanDropDesire(team[1])
	end
	T.eq(printed("aegis%-taken"), 0, "no lost=yes for an Aegis out of sight")
	T.eq(printed("aegis%-unseen claimer=" .. short(2) .. " since=3"), 1, "the wait is logged once")
	-- Back in sight at t=2078 (the human walked back in): the claim is the same one, his 5 s are over.
	_G.GetDroppedItemList = inSight
	_G.IsLocationVisible = function()
		return true
	end
	Stub.time = 2078
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the bot with the most kills takes it now")
	T.eq(printed("why=human"), 1, "no second first go for the human")
	T.eq(
		printed("human%-wait%-end aegis human=" .. short(2) .. " after=12 taker=" .. short(3)),
		1,
		"the end of the human's go"
	)
	-- Gone from a spot in sight, and nobody of the team has it: lost=yes as before.
	_G.GetDroppedItemList = function()
		return {}
	end
	Stub.time = 2082
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken hero=none claimer=" .. short(3) .. " lost=yes"), 1, "spot in sight, Aegis gone")
end)

T.test("aegis claim: an Aegis unseen for over a minute ends with lost=unseen", function()
	local _, Item, team, loc, printed = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 1000
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "a bot claims it")
	_G.GetDroppedItemList = function()
		return {}
	end
	_G.IsLocationVisible = function()
		return false
	end
	Stub.time = 1030
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken"), 0, "30 s out of sight: still waiting")
	Stub.time = 1061
	Item.RoshanDropDesire(team[1])
	T.eq(printed("aegis%-taken hero=none .* lost=unseen"), 1, "over a minute: the result line")
end)

T.test("aegis claim: a claimer is not released as stuck for the time the Aegis was out of sight", function()
	local _, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 1000
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "slot 3 claims it")
	-- Out of sight for 12 s (more than the 10 s no-progress release), then seen again at the same spot.
	Stub.time = 1012
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "still slot 3's")
	T.eq(printed("released=" .. short(3) .. ":stuck"), 0, "no stuck release")
	T.eq(printed("aegis%-claim"), 1, "one claim line")
end)

T.test("aegis claim: while a human holds the claim the next taker waits at the Aegis, then takes it", function()
	-- Live game b1e1ed2, t=2067-2068: Invoker (next=invoker) stepped out with `aegis-guard ... dist=117` and picked a
	-- camp at t=2068; the Aegis went to him 23 s after the kill, from 2218 away.
	local unit, Item, team, loc, printed, short = claimScene({ 0, 0, 0, 0, 0 })
	local mySlot, humanSlot = nil, nil
	for slot, ally in ipairs(team) do
		if ally == unit then
			mySlot = slot
		end
	end
	humanSlot = mySlot == 2 and 3 or 2
	-- The bot is the mid (pos 2), the others supports: it is the next taker by every rule.
	require(GetScriptDirectory() .. "/lib/systems/role").GetPosition = function(hero)
		return hero == unit and 2 or 5
	end
	local kills = {}
	for slot, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = slot == mySlot and 9 or 1
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	team[humanSlot].IsBot = function()
		return false
	end
	unit._loc = Vector(loc.x + 300, loc.y, loc.z)
	local moved, stopped = nil, 0
	unit.Action_MoveToLocation = function(_, where)
		moved = where
	end
	unit.Action_ClearActions = function()
		stopped = stopped + 1
	end
	Stub.time = 2066
	T.ok(not Item.ShouldClaimRoshanDrop(unit, loc, "item_aegis"), "the human's first go")
	T.eq(printed("aegis%-claim hero=" .. short(humanSlot) .. " .*why=human .*next=" .. short(mySlot)), 1, "next=")
	T.eq(Item.RoshanDropDesire(unit), 1.02, "the wait holds team roam above Valve's item mode")
	T.ok(Item.TryGuardRoshanDrop(unit), "waits")
	T.eq(moved, nil, "does not step out of the pit")
	T.eq(stopped, 1, "stops where it is")
	T.eq(printed("aegis%-wait human=" .. short(humanSlot) .. " dist=300 .* seen=yes act=stand .*next=yes"), 1, "logged")
	T.eq(printed("aegis%-guard"), 0, "no guard step")
	Stub.time = 2068
	Item.TryGuardRoshanDrop(unit)
	T.eq(stopped, 1, "one stop per wait")
	-- Walked out to 1500 (another mode): it comes back to 450 from the Aegis.
	unit._loc = Vector(loc.x + 1500, loc.y, loc.z)
	Stub.time = 2069
	T.ok(Item.TryGuardRoshanDrop(unit), "still waits from 1500")
	T.ok(moved ~= nil and math.abs(moved.x - (loc.x + 450)) < 1, "walks back to 450 from it")
	-- The human's 5 s are over: the bot that waited takes it.
	unit._loc = Vector(loc.x + 300, loc.y, loc.z)
	Stub.time = 2071
	T.ok(Item.ShouldClaimRoshanDrop(unit, loc, "item_aegis"), "the claim is the bot's")
	T.ok(not Item.TryGuardRoshanDrop(unit), "no wait, no guard: it picks the Aegis up")
	T.eq(printed("human%-wait%-end aegis human=" .. short(humanSlot) .. " after=5 taker=" .. short(mySlot)), 1, "end")
end)

-- The contest (maintainer, 2026-12-25, #15): "when an enemy hero is seen within about 1200 of the Aegis, or the claimer
-- is disabled, the nearest ally with a free slot takes it at once (the claim rule keeps deciding when nobody contests
-- it)". In claimScene the Aegis lies under slot 1; slots 2 to 5 stand 112, 224, 335 and 447 from it.
-- The first enemy hero, put `dist` from the Aegis: returns it and its name as the claim line prints it.
local function enemyAtAegis(unit, loc, dist)
	local enemy = Stub.teams[unit:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	enemy._loc = Vector(loc.x + dist, loc.y, loc.z)
	return enemy, (string.gsub(enemy:GetUnitName(), "npc_dota_hero_", ""))
end

T.test("aegis contest: an enemy hero seen at the Aegis moves the claim to the nearest ally", function()
	local unit, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 2257
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "nobody contests it: the most kills, 224 away")
	T.eq(printed("aegis%-claim hero=" .. short(3) .. " .* enemy=%-"), 1, "the claim line: no enemy hero seen")
	local enemy, enemyName = enemyAtAegis(unit, loc, 600)
	Stub.time = 2259
	T.ok(Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"), "an enemy hero 600 from it: the ally standing on it")
	T.ok(not Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the claimer so far lost it")
	T.eq(
		printed(
			"aegis%-claim hero="
				.. short(1)
				.. " .*why=contest .*dist=0 .*released="
				.. short(3)
				.. ":contest .* enemy="
				.. enemyName
				.. ":600"
		),
		1,
		"the take-over line: its own why, the claimer before, the enemy hero and its distance"
	)
	-- The enemy hero leaves: the claim stays where it is, during the 3 s it still counts and after them.
	enemy._loc = Vector(loc.x + 9000, loc.y, loc.z)
	for _, at in ipairs({ 2260, 2262, 2263, 2266 }) do
		Stub.time = at
		T.ok(Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"), "kept at t=" .. at)
	end
	T.eq(printed("aegis%-claim"), 2, "two lines for this Aegis: the claim and the take-over")
end)

T.test("aegis contest: an enemy hero seen at the Aegis counts for 3 s", function()
	for _, case in ipairs({ { freeAt = 2260, taken = true }, { freeAt = 2262, taken = false } }) do
		local unit, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
		-- The two allies nearest to the Aegis are retreating at first: the claimer (224 away) is the nearest taker.
		local retreating = true
		for _, slot in ipairs({ 1, 2 }) do
			team[slot].GetActiveMode = function()
				return retreating and BOT_MODE_RETREAT or BOT_MODE_NONE
			end
		end
		Stub.time = 2257
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the claim")
		local enemy, enemyName = enemyAtAegis(unit, loc, 600)
		Stub.time = 2258
		T.ok(
			Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"),
			"an enemy hero is seen: the claimer is the nearest"
		)
		enemy._loc = Vector(loc.x + 9000, loc.y, loc.z)
		Stub.time = 2259
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the enemy hero is gone again")
		retreating = false
		Stub.time = case.freeAt
		local what = string.format("an ally on the Aegis is free at t=%d, last sighting t=2258", case.freeAt)
		T.eq(Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"), case.taken, what)
		T.eq(
			printed("aegis%-claim hero=" .. short(1) .. " .*why=contest .* enemy=" .. enemyName .. ":600"),
			case.taken and 1 or 0,
			what .. ": the take-over line"
		)
	end
end)

T.test("aegis contest: a dead or unseen enemy hero, an illusion or one further than 1200 is no contest", function()
	local unit, Item, team, loc, printed = claimScene({ 1, 5, 9, 0, 3 })
	Stub.time = 2257
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the claim")
	local enemy = enemyAtAegis(unit, loc, 600)
	local function still(at, what)
		Stub.time = at
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), what .. ": the claimer keeps it")
	end
	enemy._alive = false
	still(2258, "dead")
	enemy._alive = true
	enemy.CanBeSeen = function()
		return false
	end
	still(2259, "not in sight")
	enemy.CanBeSeen = nil
	enemy.IsIllusion = function()
		return true
	end
	still(2260, "an illusion")
	enemy.IsIllusion = nil
	enemy.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	still(2261, "an illusion by its modifier")
	enemy.HasModifier = nil
	enemy._loc = Vector(loc.x + 1300, loc.y, loc.z)
	still(2262, "1300 from the Aegis")
	T.eq(printed("aegis%-claim"), 1, "one claim line so far")
	enemy._loc = Vector(loc.x + 1150, loc.y, loc.z)
	Stub.time = 2263
	T.ok(Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"), "1150 from it, alive and in sight: the nearest ally")
	T.eq(printed("aegis%-claim hero=.* why=contest .* enemy=[%a_]+:1150"), 1, "the take-over line")
end)

-- The claimer (slot 3) stands on the Aegis, slot 2 is 900 from it and the others further.
local function claimerOnAegis()
	local unit, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	for slot, dist in ipairs({ 1300, 900, 0, 1500, 1700 }) do
		team[slot]._loc = Vector(loc.x + dist, loc.y, loc.z)
	end
	return unit, Item, team, loc, printed, short
end

T.test("aegis contest: a disabled claimer loses the claim, and has it back when it is free and nearer", function()
	local _, Item, team, loc, printed, short = claimerOnAegis()
	Stub.time = 2257
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the claimer stands on the Aegis")
	local stunned = true
	team[3].IsStunned = function()
		return stunned
	end
	Stub.time = 2258
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "stunned: the nearest ally that can act, 900 away")
	T.eq(
		printed(
			"aegis%-claim hero="
				.. short(2)
				.. " .*why=disabled .*dist=900 .*released="
				.. short(3)
				.. ":stun .* enemy=%-"
		),
		1,
		"the take-over line: what holds the claimer, and no enemy hero is needed"
	)
	stunned = false
	Stub.time = 2259
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "free again and 900 nearer: it has the claim back")
	T.eq(
		printed("aegis%-claim hero=" .. short(3) .. " .*why=contest .*released=" .. short(2) .. ":contest .* enemy=%-"),
		1,
		"the line"
	)
	T.eq(printed("aegis%-claim"), 3, "three lines")
end)

T.test("aegis contest: a claimer disabled for longer than 3 s does not get the claim back", function()
	local _, Item, team, loc, printed = claimerOnAegis()
	Stub.time = 2257
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "the claimer stands on the Aegis")
	local stunned = true
	team[3].IsStunned = function()
		return stunned
	end
	Stub.time = 2258
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "stunned: the nearest ally takes the claim")
	Stub.time = 2260
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), "still stunned")
	stunned = false
	Stub.time = 2262
	T.ok(
		Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"),
		"free 4 s after the take-over: the ally keeps the claim"
	)
	T.eq(printed("aegis%-claim"), 2, "two lines")
end)

T.test("aegis contest: a cyclone, stun, hex, root and sleep disable the claimer; a silence does not", function()
	local function always()
		return true
	end
	local function modifier(wanted)
		return function(_, name)
			return name == wanted
		end
	end
	for _, case in ipairs({
		-- Eul's Scepter and Wind Waker: the two names on the game's cyclone-end lines (RoshanDropRules.CYCLONE_MODIFIERS).
		{ "cyclone", "HasModifier", modifier("modifier_eul_cyclone") },
		{ "cyclone", "HasModifier", modifier("modifier_wind_waker") },
		{ "stun", "IsStunned", always },
		{ "hex", "IsHexed", always },
		{ "root", "IsRooted", always },
		{ "sleep", "IsNightmared", always },
	}) do
		local _, Item, team, loc, printed, short = claimerOnAegis()
		Stub.time = 2257
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), case[1] .. ": the claim first")
		team[3][case[2]] = case[3]
		Stub.time = 2258
		T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_aegis"), case[1] .. ": the nearest ally takes the claim")
		T.eq(
			printed(
				"aegis%-claim hero=" .. short(2) .. " .*why=disabled .*released=" .. short(3) .. ":" .. case[1] .. " "
			),
			1,
			case[1] .. ": the line names it"
		)
	end
	-- A silence stops neither the walk nor the pick-up. "modifier_item_wind_waker" (the third name the item script's
	-- cyclone tracker asks) does not count either: no cyclone-end line of games 240-246 named it.
	for _, case in ipairs({
		{ "silenced", "IsSilenced", always },
		{ "modifier_item_wind_waker", "HasModifier", modifier("modifier_item_wind_waker") },
	}) do
		local _, Item, team, loc, printed = claimerOnAegis()
		Stub.time = 2257
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), case[1] .. ": the claim")
		team[3][case[2]] = case[3]
		Stub.time = 2258
		T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), case[1] .. ": still the claimer")
		T.eq(printed("aegis%-claim"), 1, case[1] .. ": one line")
	end
end)

T.test("aegis contest: a human claimer keeps its first 5 s with an enemy hero at the Aegis", function()
	-- The decision does not cover a human claimer (asked, with this default). Game 246, t=1589-1591: the human Sniper
	-- was the claimer (`why=human dist=191`) and took it after 2 s.
	local unit, Item, team, loc, printed, short = claimScene({ 1, 5, 9, 0, 3 })
	team[2].IsBot = function()
		return false
	end
	local _, enemyName = enemyAtAegis(unit, loc, 600)
	Stub.time = 1589
	T.ok(
		not Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"),
		"the bot standing on the Aegis leaves it to the human"
	)
	T.eq(
		printed("aegis%-claim hero=" .. short(2) .. " .*why=human .* enemy=" .. enemyName .. ":600"),
		1,
		"the human's claim line names the enemy hero"
	)
	Stub.time = 1593
	T.ok(not Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"), "still the human's go after 4 s")
	Stub.time = 1594
	T.ok(
		Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"),
		"5 s on: the nearest bot, not the one with the most kills"
	)
	T.eq(
		printed("aegis%-claim hero=" .. short(1) .. " .*why=contest .*released=%- .* enemy=" .. enemyName .. ":600"),
		1,
		"the bot's line"
	)
end)

T.test("aegis contest: game 245 as the rule would have played it", function()
	-- Game 245, t=2257 (Dire killed Roshan): `aegis-claim hero=death_prophet ... why=most-kills ... dist=447`, while
	-- Earthshaker (193), Windrunner (204) and Keeper of the Light (274) stood closer and stepped away as guards. No enemy
	-- hero was near then (`rosh-leave ... foes=0`). Puck blinked in at t=2259, 445 from the Aegis, and had it at t=2262.
	-- Here slot 3 plays Death Prophet (the most kills), slot 2 Earthshaker, slot 1 Windrunner, slot 4 Keeper.
	local function scene()
		local unit, Item, team, loc, printed, short = claimScene({ 1, 0, 3, 0, 0 })
		local function place(dists)
			for slot, dist in pairs(dists) do
				team[slot]._loc = Vector(loc.x + dist, loc.y, loc.z)
			end
		end
		place({ 204, 193, 447, 274, 700 })
		return unit, Item, team, loc, printed, short, place
	end
	local unit, Item, team, loc, printed, short, place = scene()
	Stub.time = 2257
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "t=2257: nobody contests it, the claim as in the game")
	-- t=2259: the guards had walked away for two seconds (Windrunner about 380 from the Aegis and Keeper about 490, from
	-- their `[SHy-FLIP] ... at=` positions; an estimate, give or take 50), Death Prophet stood about 440 from it and
	-- Earthshaker (27% HP) was retreating.
	place({ 380, 193, 440, 490 })
	team[2].GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	enemyAtAegis(unit, loc, 445)
	Stub.time = 2259
	T.ok(
		Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"),
		"t=2259: the nearest ally is only 60 nearer, no take-over"
	)
	T.eq(printed("aegis%-claim"), 1, "one claim line: the contest rule would not have moved the claim in that game")
	-- Had the enemy hero been seen while the allies still stood at the Aegis, the nearest that stays would have had it.
	unit, Item, team, loc, printed, short = scene()
	team[2].GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	local _, enemyName = enemyAtAegis(unit, loc, 445)
	Stub.time = 2257
	T.ok(
		Item.ShouldClaimRoshanDrop(team[1], loc, "item_aegis"),
		"seen at the kill: the ally 204 from it, not the one at 447"
	)
	T.eq(
		printed(
			"aegis%-claim hero="
				.. short(1)
				.. " .*why=contest .*dist=204 .*released=%- .* enemy="
				.. enemyName
				.. ":445"
		),
		1,
		"a first claim in a contest"
	)
end)

-- No Eul's on itself for the Aegis claimer (maintainer, 2026-12-25, #15). Game 245, t=2259-2262: the claimer Death
-- Prophet, 447 from the Aegis, cast Eul's on herself against a silence (`silence-dispel-wanted`, then `cyclone-end
-- mod=modifier_eul_cyclone held=2.5 ... own=true`) and Puck took the Aegis while she hung in it.
-- The bot (slot 1) is the only ally alive, 447 from the Aegis, and holds the claim; the item script is loaded.
local function claimerWithEuls()
	local unit, Item, team, loc, printed, short = claimScene({ 3, 0, 0, 0, 0 })
	local ok, Usage = Stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	for slot = 2, 5 do
		team[slot]._alive = false
	end
	unit._loc = Vector(loc.x + 447, loc.y, loc.z)
	Stub.time = 2259
	T.ok(Item.ShouldClaimRoshanDrop(unit, loc, "item_aegis"), "the bot holds the Aegis claim")
	return unit, Usage, printed, short(1)
end

T.test("aegis claimer: no Eul's or Wind Waker on itself on the way to the Aegis", function()
	local unit, Usage, printed, name = claimerWithEuls()
	-- Doomed and hurt: without the Aegis the rule casts Eul's on itself (2.5 s out of the Doom ticks).
	unit.HasModifier = function(_, modifier)
		return modifier == "modifier_doom_bringer_doom"
	end
	unit._hp = 0.4 * unit._maxHp
	local euls = Stub.newAbility("item_cyclone", unit, false)
	local rule = Usage.ConsiderItemDesire["item_cyclone"]
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "the claimer keeps walking: no Eul's on itself")
	T.eq(
		printed(
			"%[SHy%-ITEM%] t=2259 "
				.. name
				.. " cyclone%-skip why=aegis%-claimer for=doom item=cyclone dist=447 hp=0%.40 mode="
		),
		1,
		"the skip line"
	)
	T.eq(printed("cyclone%-self why=doom"), 0, "and no self-cast line")
	Stub.time = 2261
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "2 s later: still skipped")
	T.eq(printed("cyclone%-skip"), 1, "one line per 3 s")
	-- Wind Waker runs the same rule.
	Stub.time = 2262.5
	local waker = Stub.newAbility("item_wind_waker", unit, false)
	T.eq((Usage.ConsiderItemDesire["item_wind_waker"](waker)), BOT_ACTION_DESIRE_NONE, "Wind Waker: skipped too")
	T.eq(printed("cyclone%-skip why=aegis%-claimer for=doom item=wind_waker "), 1, "its line")
	-- In retreat mode it is not walking to the Aegis: the self-cast is back.
	unit.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	local desire, target = rule(euls)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "retreating: Eul's on itself")
	T.eq(target, unit, "on itself")
	unit.GetActiveMode = nil
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "walking to the Aegis again: skipped")
	-- The Aegis is gone (taken, or timed out): the self-cast is back.
	_G.GetDroppedItemList = function()
		return {}
	end
	desire, target = rule(euls)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "no Aegis on the ground: Eul's on itself")
	T.eq(target, unit, "on itself")
end)

T.test("aegis claimer: the self-casts with an enemy hero near are skipped too (root, silence, low HP)", function()
	local unit, Usage, printed = claimerWithEuls()
	-- An enemy hero within 1600: one item think fills the rule's list of enemies near.
	local enemy = Stub.teams[unit:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	enemy._loc = Vector(unit._loc.x + 1500, unit._loc.y, unit._loc.z)
	Usage.ItemUsageThink()
	local euls = Stub.newAbility("item_cyclone", unit, false)
	local rule = Usage.ConsiderItemDesire["item_cyclone"]
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "nothing to answer: no cast")
	T.eq(printed("cyclone%-skip"), 0, "and no skip line without a cast to skip")
	-- Rooted (the branch `IsRooted() or SilenceBlocksASpell() and not IsDoomed()`).
	unit.IsRooted = function()
		return true
	end
	local ground = _G.GetDroppedItemList
	_G.GetDroppedItemList = function()
		return {}
	end
	local desire, target = rule(euls)
	T.eq(
		desire,
		BOT_ACTION_DESIRE_HIGH,
		"rooted with no Aegis on the ground: Eul's on itself (the think saw the enemy)"
	)
	T.eq(target, unit, "on itself")
	_G.GetDroppedItemList = ground
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "rooted, the Aegis on the ground: no Eul's on itself")
	T.eq(printed("cyclone%-skip why=aegis%-claimer for=root item=cyclone "), 1, "the skip line names the root")
	-- Silenced with a spell ready, in team roam: the cast of game 245.
	unit.IsRooted = nil
	unit.IsSilenced = function()
		return true
	end
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	unit:GetAbilityInSlot(0).GetLevel = function()
		return 1
	end
	Stub.time = 2263
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "silenced with a spell ready: no Eul's on itself")
	T.eq(printed("silence%-dispel%-wanted"), 1, "a silence the rule would have answered")
	T.eq(printed("cyclone%-skip why=aegis%-claimer for=silence item=cyclone .* mode=16"), 1, "the skip line names it")
	-- Under 20% HP and hit by a hero.
	unit.IsSilenced = nil
	unit._hp = 0.15 * unit._maxHp
	unit.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	Stub.time = 2267
	T.eq((rule(euls)), BOT_ACTION_DESIRE_NONE, "low and hit: it goes for the Aegis, not into a cyclone")
	T.eq(printed("cyclone%-skip why=aegis%-claimer for=low%-hp item=cyclone .* hp=0%.15 "), 1, "the skip line")
end)

T.test("aegis claimer: an ally that does not hold the claim still casts Eul's on itself", function()
	local unit, Item, team, loc, printed = claimScene({ 1, 5, 9, 0, 3 })
	local ok, Usage = Stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	Stub.time = 2259
	T.ok(Item.ShouldClaimRoshanDrop(team[3], loc, "item_aegis"), "slot 3 holds the claim")
	unit.HasModifier = function(_, modifier)
		return modifier == "modifier_doom_bringer_doom"
	end
	unit._hp = 0.4 * unit._maxHp
	local desire, target = Usage.ConsiderItemDesire["item_cyclone"](Stub.newAbility("item_cyclone", unit, false))
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "not the claimer: Eul's on itself as before")
	T.eq(target, unit, "on itself")
	T.eq(printed("cyclone%-skip"), 0, "no skip line")
end)

T.test("aegis claimer: the self-dispel does not use Eul's on the way to the Aegis either", function()
	local unit, Usage, printed = claimerWithEuls()
	-- The second self-cast path: Dispel.ShouldUseSelfDispelItem answers with the Eul's slot at the end of the item think.
	local Dispel = require(GetScriptDirectory() .. "/lib/systems/dispel")
	Dispel.ShouldUseSelfDispelItem = function()
		return 0
	end
	local euls = Stub.newAbility("item_cyclone", unit, false)
	unit._items[0] = euls
	local used = nil
	unit.Action_UseAbility = function(_, item)
		used = item
	end
	Usage.ItemUsageThink()
	T.eq(used, nil, "the claimer: the self-dispel's Eul's is not cast")
	T.eq(printed("cyclone%-skip why=aegis%-claimer for=dispel item=cyclone "), 1, "the skip line")
	_G.GetDroppedItemList = function()
		return {}
	end
	Stub.time = 2260
	Usage.ItemUsageThink()
	T.eq(used, euls, "no Aegis on the ground: the self-dispel uses it as before")
end)

T.test("aegis guard: an ally that is not the claimer keeps away from the Aegis", function()
	local unit, Item, team, loc, printed = claimScene({ 0, 0, 0, 0, 0 })
	local mySlot = nil
	for slot, ally in ipairs(team) do
		if ally == unit then
			mySlot = slot
		end
	end
	local kills = {}
	for slot, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = slot == mySlot and 0 or slot
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	unit._loc = loc
	local moved = nil
	unit.Action_MoveToLocation = function(_, where)
		moved = where
	end
	Stub.time = 1869
	T.eq(Item.RoshanDropDesire(unit), 1.02, "above Valve's item mode (1.00 at Roshan drops)")
	T.ok(Item.TryGuardRoshanDrop(unit), "steps away")
	T.ok(moved ~= nil and GetUnitToLocationDistance(unit, loc) < 1, "was at the Aegis")
	T.ok(math.abs(moved.x - loc.x) + math.abs(moved.y - loc.y) > 1000, "moves out of reach")
	T.eq(printed("aegis%-guard what=aegis owner="), 1, "logged")
end)

-- #119 item 9, game 374, t=2213-2214: an enemy hero about 1300 from the Aegis (past the contest's 1200) kept every ally
-- at the pit from stepping out, and Valve's item mode gave the Aegis to one of them. The guard that is off for an enemy
-- now turns the contest on, so the claim goes to the nearest ally that can take it.
T.test("aegis guard: an enemy hero in sight of an ally at the Aegis turns the contest on", function()
	local unit, Item, team, loc, printed, short = claimScene({ 0, 0, 0, 0, 0 })
	local mySlot = nil
	for slot, ally in ipairs(team) do
		if ally == unit then
			mySlot = slot
		end
	end
	local kills = {}
	for slot, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = slot == mySlot and 0 or slot
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	unit._loc = loc
	local enemy, enemyName = enemyAtAegis(unit, loc, 9000)
	Stub.time = 1869
	local claimer = nil
	for slot = 1, 5 do
		if Item.ShouldClaimRoshanDrop(team[slot], loc, "item_aegis") then
			claimer = slot
		end
	end
	T.ok(claimer ~= nil and claimer ~= mySlot, "another ally has the claim")
	-- The claimer 600 from the Aegis (as Riki, still putting items aside), an enemy hero 1300 from it (past 1200).
	team[claimer]._loc = Vector(loc.x - 600, loc.y, loc.z)
	enemy._loc = Vector(loc.x + 1300, loc.y, loc.z)
	-- Decision D11a (2027-01-02): only an unguarded ally with a free main slot turns the contest on. First with six full
	-- main slots: the engine could not hand it the Aegis, so the most-kills claim stands.
	local originalSlot = unit.GetItemInSlot
	local branch = {
		GetName = function()
			return "item_branches"
		end,
		IsNull = function()
			return false
		end,
	}
	unit.GetItemInSlot = function(self, slot)
		if slot >= 0 and slot <= 5 then
			return branch
		end
		return originalSlot(self, slot)
	end
	Stub.time = 1870
	T.ok(Item.ShouldClaimRoshanDrop(team[claimer], loc, "item_aegis"), "1300 from the Aegis is no contest: kept")
	T.ok(Item.RoshanDropDesire(unit) < 1, "an enemy hero 1300 away: no guard desire")
	T.ok(not Item.TryGuardRoshanDrop(unit), "and no step out")
	T.eq(
		printed(
			"aegis%-unguarded why=enemy enemy="
				.. enemyName
				.. " enemyDist=1300 aegisDist=1300 dist=0 claimer="
				.. short(claimer)
				.. " free=no contest=off"
		),
		1,
		"logged: no free main slot, no contest"
	)
	Stub.time = 1871
	T.ok(Item.ShouldClaimRoshanDrop(team[claimer], loc, "item_aegis"), "no free main slot: the claimer keeps it")
	-- A main slot frees: the line prints again, and the contest turns on.
	unit.GetItemInSlot = originalSlot
	Stub.time = 1872
	Item.RoshanDropDesire(unit)
	T.eq(printed("aegis%-unguarded .* free=yes contest=on"), 1, "logged again for the free slot")
	Item.RoshanDropDesire(unit)
	T.eq(printed("aegis%-unguarded"), 2, "once per bot, per Aegis and per free= value")
	Stub.time = 1873
	T.ok(not Item.ShouldClaimRoshanDrop(team[claimer], loc, "item_aegis"), "the contest is on: the claimer loses it")
	T.eq(
		printed("aegis%-claim hero=.* why=contest .*released=" .. short(claimer) .. ":contest .* enemy=" .. enemyName),
		1,
		"the take-over line names the enemy hero"
	)
	-- The enemy hero leaves: no new sighting, the contest ends after 3 s and the claim stays where it went.
	enemy._loc = Vector(loc.x + 9000, loc.y, loc.z)
	Stub.time = 1877
	T.ok(not Item.ShouldClaimRoshanDrop(team[claimer], loc, "item_aegis"), "no way back after the contest")
end)

-- Decision D11 (2027-01-02, Fable finding 1), game 383 t=3784-3786: Axe put two items down for a Refresher Shard 254
-- from the Aegis Ursa claimed, and the Aegis landed in the freed main slot. A bot that is not the Aegis claimer makes
-- no room for a Cheese or Shard while the Aegis lies within 1000 of it.
T.test("roshan drop: no room for a Cheese or Shard next to an Aegis another ally claims", function()
	local unit, Item, team, loc, printed, short = claimScene({ 0, 0, 0, 0, 0 })
	local mySlot = nil
	for slot, ally in ipairs(team) do
		if ally == unit then
			mySlot = slot
		end
	end
	local kills = {}
	for slot, ally in ipairs(team) do
		kills[ally:GetPlayerID()] = slot == mySlot and 0 or slot
	end
	_G.GetHeroKills = function(pid)
		return kills[pid] or 0
	end
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local aegisList = GetDroppedItemList()
	local shardLoc = Vector(loc.x + 250, loc.y, loc.z)
	_G.GetDroppedItemList = function()
		return { aegisList[1], { item = newItem("item_refresher_shard"), location = shardLoc } }
	end
	Stub.time = 3784
	local claimer = nil
	for slot = 1, 5 do
		if Item.ShouldClaimRoshanDrop(team[slot], loc, "item_aegis") then
			claimer = slot
		end
	end
	T.ok(claimer ~= nil and claimer ~= mySlot, "another ally has the Aegis claim")
	-- Six full main slots: a claim for the Shard would put a main item down, so none now.
	local originalSlot = unit.GetItemInSlot
	local branch = newItem("item_branches")
	unit.GetItemInSlot = function(self, slot)
		if slot >= 0 and slot <= 5 then
			return branch
		end
		return originalSlot(self, slot)
	end
	unit._loc = Vector(loc.x + 254, loc.y, loc.z)
	T.ok(not Item.ShouldClaimRoshanDrop(unit, shardLoc, "item_refresher_shard"), "254 from the Aegis: no room made")
	T.eq(
		printed("room skip refresher_shard why=aegis%-near aegisDist=254 claimer=" .. short(claimer)),
		1,
		"the skip line"
	)
	Item.ShouldClaimRoshanDrop(unit, shardLoc, "item_refresher_shard")
	T.eq(printed("why=aegis%-near"), 1, "every 5 s per bot")
	-- Further than 1000 from the Aegis, or with a free main slot, the claim rule decides as before (no skip line).
	Stub.time = 3790
	unit._loc = Vector(loc.x + 1100, loc.y, loc.z)
	Item.ShouldClaimRoshanDrop(unit, shardLoc, "item_refresher_shard")
	unit.GetItemInSlot = originalSlot
	unit._loc = Vector(loc.x + 254, loc.y, loc.z)
	Item.ShouldClaimRoshanDrop(unit, shardLoc, "item_refresher_shard")
	T.eq(printed("why=aegis%-near"), 1, "no new skip line")
end)

T.test("roshan drop: a backpack item moved into the freed slot goes down next, not a main item", function()
	-- Game 100, 51:13-51:16: Dark Willow put her Tranquil Boots down for the Aegis, a backpack item took the slot,
	-- and 3s later she put her Blink down too.
	local unit, Item, world = scene(FULL_MAIN, { "item_clarity" })
	world.putOnGround("item_aegis")
	Stub.time = 3073
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the first drop, from slot 1")
	world.land()
	-- the engine moves the backpack Clarity into the freed slot 1
	world.bag[1], world.bag[6] = world.bag[6], nil
	Stub.time = 3076.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_clarity", "the item now in the freed slot")
	T.eq(world.printed("room drop%-again clarity slot=1 why=refilled first=magic_wand"), 1, "logged")
	T.eq(world.printed("room dropped"), 1, "no second main item put aside")
	world.land()
	T.ok(Item.TryPickupRoshanDrop(unit), "takes the Aegis")
	T.eq(world.orders[#world.orders], "pick item_aegis", "into the freed slot")
end)

T.test("roshan drop: the TP hold logs each reason on its own timer", function()
	-- Game 100, t=3073-3077: claimer and room-return in turn, about 57 lines in 5s.
	local _, Item, team, loc, printed = claimScene({ 1, 5, 9, 0, 3 })
	local claimer = team[3]
	claimer._loc = loc
	claimer._roshReturn = { { name = "item_boots", at = 3073, location = loc } }
	Stub.time = 3073
	for _ = 1, 30 do
		Item.TryPickupRoshanDrop(claimer)
		Stub.time = Stub.time + 0.1
	end
	T.eq(printed("tp%-hold why=claimer"), 1, "the claimer hold once")
	T.eq(printed("tp%-hold why=room%-return"), 1, "the room-return hold once")
end)

T.test("roshan drop: an ally with no room is left out of the Banner claim", function()
	-- Game 099, 44:08: Earth Spirit's bag was full (room skip why=bag-full) but kept the claim; nobody took it.
	local _, Item, team, loc, printed = claimScene({ 0, 0, 0, 0, 0 })
	local filler = {
		GetName = function()
			return "item_branches"
		end,
		IsNull = function()
			return false
		end,
	}
	for slot = 1, 4 do
		for bagSlot = 0, 8 do
			team[slot]._items[bagSlot] = filler
		end
	end
	Stub.time = 2648
	for slot = 1, 4 do
		T.ok(not Item.ShouldClaimRoshanDrop(team[slot], loc, "item_roshans_banner"), "slot " .. slot .. ": bag full")
	end
	T.ok(Item.ShouldClaimRoshanDrop(team[5], loc, "item_roshans_banner"), "the one ally with room takes it")
	T.eq(printed("room pass roshans_banner why=bag%-full"), 4, "each full bag says it passed, once")
	Stub.time = Stub.time + 1
	Item.ShouldClaimRoshanDrop(team[1], loc, "item_roshans_banner")
	T.eq(printed("room pass roshans_banner why=bag%-full"), 4, "not again within 30s")
	-- a free backpack slot is room: the Banner goes there
	team[1]._items[8] = nil
	T.eq(Item.RoshanHasRoom(team[1]), true, "slot 8 free")
end)

T.test("roshan drop: another player's item of the same name at the pit is not fetched", function()
	-- Game 215, 77:04-77:15: Techies and Bloodseeker each put a Magic Wand down at the pit; Techies' fetch matched
	-- by name and place, took Bloodseeker's too, and Bloodseeker lost his (`room lost magic_wand why=no-room`).
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_aegis")
	Stub.time = 2294
	Item.TryPickupRoshanDrop(unit)
	world.land()
	Item.TryPickupRoshanDrop(unit)
	world.land()
	T.eq(unit:FindItemSlot("item_aegis") >= 0, true, "the Aegis is in the bag")
	-- An ally's Wand lands next to ours, listed first.
	local ally = { _pid = 7 }
	function ally:GetPlayerID()
		return self._pid
	end
	function ally:GetUnitName()
		return "npc_dota_hero_bloodseeker"
	end
	local foreign = {
		GetName = function()
			return "item_magic_wand"
		end,
		IsNull = function()
			return false
		end,
	}
	table.insert(world.ground, 1, { item = foreign, owner = ally, location = unit:GetLocation() })
	Stub.time = Stub.time + 1.5
	for _ = 1, 3 do
		Item.TryPickupRoshanDrop(unit)
		Stub.time = Stub.time + 0.1
	end
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "picks up a Wand")
	T.ok(world.pending ~= nil and world.pending.item ~= foreign, "its own, not the ally's")
	T.eq(world.printed("room skip%-other magic_wand owner=bloodseeker"), 1, "the skip is logged once")
	world.land()
	Stub.time = Stub.time + 1.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("room picked%-up magic_wand why=gone"), 1, "and it is back")
	T.eq(world.ground[1].item, foreign, "the ally's Wand stays on the ground")
end)

T.test("roshan drop: a Cheese claim stays with the bot that put an item down for it", function()
	-- Live game 2026-12-24, t=3837-3847: Techies put his Wand down for a Cheese / Shard, then read as busy while his
	-- main row still read full; Puck (a full row, about 3900 away) took the claim, Techies took the Wand back and put
	-- it down again 3 s later, four times.
	local _, Item, team, loc = claimScene({ 0, 0, 0, 0, 0 })
	local filler = {
		GetName = function()
			return "item_branches"
		end,
		IsNull = function()
			return false
		end,
	}
	for slot = 1, 5 do
		for bagSlot = 0, 5 do
			team[slot]._items[bagSlot] = filler
		end
		team[slot]._alive = slot <= 2
	end
	local maker, rival = team[1], team[2]
	maker._loc = loc
	rival._loc = Vector(loc.x + 3900, loc.y, loc.z)
	Stub.time = 3837
	T.ok(Item.ShouldClaimRoshanDrop(maker, loc, "item_cheese"), "the bot at the item claims it")
	maker._roshReturn = { { name = "item_magic_wand", at = 3837, location = loc, forItem = "item_cheese" } }
	-- the rival walks in closer than the bot that made room
	maker._loc = Vector(loc.x + 266, loc.y, loc.z)
	rival._loc = Vector(loc.x + 100, loc.y, loc.z)
	Stub.time = 3838
	T.ok(Item.ShouldClaimRoshanDrop(maker, loc, "item_cheese"), "the claim stays with the bot that made room")
	T.ok(not Item.ShouldClaimRoshanDrop(rival, loc, "item_cheese"), "the rival does not take it over")
	-- an item put down for the Aegis still makes the bot busy for a Cheese
	maker._roshReturn[1].forItem = "item_aegis"
	T.ok(Item.ShouldClaimRoshanDrop(rival, loc, "item_cheese"), "busy for another item: the rival takes it")
end)

T.test("roshan drop: a Cheese drop that never lands is given up after two tries", function()
	-- Live game 2026-12-24, t=4070-4175: Primal Beast put his Splintmail down for one Cheese 36 times, 3 s apart.
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_cheese")
	Stub.time = 4070
	T.ok(Item.TryPickupRoshanDrop(unit), "makes room")
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the cheapest main item")
	T.eq(world.printed("room dropped magic_wand for=consumable .* item=cheese"), 1, "the line names the Cheese")
	world.pending = nil -- the order does not land
	Stub.time = 4073.5
	T.ok(Item.TryPickupRoshanDrop(unit), "tries again")
	T.eq(world.printed("room drop%-again magic_wand slot=1 why=still%-held item=cheese"), 1, "the same item again")
	world.pending = nil
	Stub.time = 4077
	T.ok(not Item.TryPickupRoshanDrop(unit), "given up")
	T.eq(#world.orders, 2, "no third drop")
	T.eq(world.printed("room give%-up cheese why=loop tries=2 item=magic_wand slot=1 left=no"), 1, "the give-up line")
	Stub.time = 4077.5
	T.ok(not Item.TryPickupRoshanDrop(unit), "nothing left to do")
	T.eq(world.printed("room picked%-up magic_wand why=still%-held"), 1, "never left the bag: still-held, not gone")
	T.eq(Item.RoshanDropDesire(unit), 0, "team roam lets the bot go")
	T.eq(#world.orders, 2, "and it does not start over")
end)

T.test("roshan drop: no drop or fetch next to a live Roshan; after the kill the Cheese is taken", function()
	-- Live game 2026-12-24, t=3837-3847: Techies saw Roshan alive, stayed in the pit for a Cheese / Shard and died
	-- there (team roam's 1.02 for the item he had put down outbid retreat's roshan-aggro 0.96).
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_cheese")
	Stub.time = 3837
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "room made before Roshan shows up")
	world.land()
	local at = unit:GetLocation()
	local roshan = Stub.newUnit({ name = "npc_dota_roshan", loc = Vector(at.x + 300, at.y, at.z), hero = false })
	unit.GetNearbyNeutralCreeps = function()
		return { roshan }
	end
	Stub.time = 3838
	T.ok(not Item.TryPickupRoshanDrop(unit), "no claim and no fetch")
	T.eq(#world.orders, 1, "no pick-up, no walk")
	T.eq(world.printed("room skip cheese why=roshan%-alive by=near for=claim"), 1, "the claim skip line")
	T.eq(world.printed("room skip magic_wand why=roshan%-alive by=near for=return"), 1, "the return skip line")
	T.eq(Item.RoshanDropDesire(unit), 0, "team roam does not hold the bot in the pit")
	T.eq(world.printed("tp%-hold why=room%-drop"), 1, "the drop's own TP hold, before Roshan showed up")
	T.eq(world.printed("tp%-hold"), 1, "and no TP hold next to him")
	T.eq(world.printed("room skip cheese why=roshan%-alive"), 1, "the skip line is not repeated within 10 s")
	-- Roshan dies: the kill time moves, the sighting no longer counts
	unit.GetNearbyNeutralCreeps = function()
		return {}
	end
	_G.GetRoshanKillTime = function()
		return 3840
	end
	Stub.time = 3841
	T.ok(Item.TryPickupRoshanDrop(unit), "takes the Cheese")
	T.eq(world.orders[#world.orders], "pick item_cheese", "into the freed slot")
	world.land()
	Stub.time = 3842
	T.ok(Item.TryPickupRoshanDrop(unit), "then fetches the Wand")
	T.eq(world.printed("room taken cheese kind=consumable drops=1 after=5"), 1, "the effect line")
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "the Wand comes back")
end)

T.test("roshan drop: with a Cheese and a Shard at the pit the freed slot goes to the item it was made for", function()
	-- Live game 2026-12-24, t=3281: a Cheese and a Refresher Shard lay at the pit together. Found by reading the code,
	-- not in the log: the nearer Shard would take the slot made for the Cheese, and the Cheese claim would start over.
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_cheese", 250)
	Stub.time = 4000
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "room for the Cheese")
	world.land()
	world.putOnGround("item_refresher_shard")
	Stub.time = 4001
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "move", "to the Cheese, not the nearer Shard")
	local at = unit:GetLocation()
	unit._loc = Vector(at.x + 250, at.y, at.z)
	Stub.time = 4002
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_cheese", "the Cheese into the freed slot")
	world.land()
	Stub.time = 4003.2
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("room taken cheese kind=consumable drops=1 after=3"), 1, "taken")
	-- (the Cheese and the Shard are sCanNotSwitchItems: never a refill drop, never the cheapest item)
	T.eq(world.printed("room drop%-again cheese"), 0, "the Cheese in the freed slot is not put down as a refill")
	T.eq(world.orders[#world.orders], "drop item_boots", "a Shard claim of its own puts down another item")
end)

T.test("roshan drop: the Cheese and the Refresher Shard are not sold for room", function()
	-- Game 243, t=4767: Primal Beast sold the Refresher Shard he took at t=4181 (`[SHy-BUY] sell-full refresher_shard`).
	local _, Item = scene(FULL_MAIN, {})
	for _, name in ipairs(Item["tEarlyItem"]) do
		T.ok(name ~= "item_cheese" and name ~= "item_refresher_shard", name .. " may be sold for room")
	end
	T.ok(Item.IsNotSellItem("item_cheese") and Item.IsNotSellItem("item_refresher_shard"), "both are keep items")
end)

T.test("roshan drop: after a room drop for a Shard the pick-up holds above attack, under a strong retreat", function()
	-- Game 244, t=3146: Bloodseeker put his Wraith Band down at dist=0 for the Refresher Shard and was 1,400 away in
	-- Valve's attack mode (`mode=attack/1.35`) within 6 s; the Shard lay in the pit for 129 s.
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_refresher_shard")
	local at = unit:GetLocation()
	Stub.teams[TEAM_DIRE][1]._loc = Vector(at.x + 800, at.y, at.z)
	Stub.time = 3146
	T.ok(Item.TryPickupRoshanDrop(unit), "makes room")
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the cheapest main item")
	world.land()
	T.near(Item.RoshanDropDesire(unit), 1.02, 1e-9, "an enemy hero near: 0.97 before, the hold's 1.02 now")
	unit.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	unit.GetActiveModeDesire = function()
		return 1.35
	end
	Stub.time = 3146.2
	T.near(Item.RoshanDropDesire(unit), 1.40, 1e-9, "Valve's attack mode took over at 1.35: the hold bids above it")
	T.eq(world.printed("room hold refresher_shard desire=1.40 over=attack:1.35 normal=0.97"), 1, "logged")
	-- team roam is the active mode now: its own desire is not read as another mode's
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	unit.GetActiveModeDesire = function()
		return 1.40
	end
	Stub.time = 3146.4
	T.near(Item.RoshanDropDesire(unit), 1.40, 1e-9, "kept, not raised")
	T.ok(Item.TryPickupRoshanDrop(unit), "takes the Shard")
	T.eq(world.orders[#world.orders], "pick item_refresher_shard", "into the freed slot")
	world.land()
	Stub.time = 3146.6
	T.near(Item.RoshanDropDesire(unit), 1.40, 1e-9, "still held for the Wand on the ground")
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "the Wand back")
	world.land()
	Stub.time = 3147.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("room picked%-up magic_wand why=gone"), 1, "back in the bag")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to hold for")
	T.eq(world.printed("room hold%-end refresher_shard why=done took=yes"), 1, "the end line")
end)

T.test("roshan drop: the pick-up hold gives way to a strong retreat and ends after a few seconds", function()
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_cheese")
	local at = unit:GetLocation()
	Stub.teams[TEAM_DIRE][1]._loc = Vector(at.x + 800, at.y, at.z)
	Stub.time = 3000
	Item.TryPickupRoshanDrop(unit)
	world.land()
	T.near(Item.RoshanDropDesire(unit), 1.02, 1e-9, "held")
	unit._retreatFinalDesire = { d = 1.10, t = Stub.time }
	T.near(Item.RoshanDropDesire(unit), 0.97, 1e-9, "retreat at 1.10 wins as before")
	T.eq(world.printed("room hold%-end cheese why=retreat"), 1, "the end line")
	unit._retreatFinalDesire = nil
	Stub.time = 3003.5
	T.near(Item.RoshanDropDesire(unit), 0.97, 1e-9, "3 s after the drop: no hold")
end)

T.test("roshan drop: a replaced room drop goes down again; walking off ends the hold as far", function()
	-- Headless game 305, t=3369-3371: Bloodseeker put his Blade Mail down for the Cheese (dist=74) in team roam; attack
	-- mode (1.14) won one think and its chase replaced the drop. The hold then bid 1.19, but the 3 s wait issued no
	-- order, so he walked on: `room hold-end cheese why=done took=no after=1.3`, `room picked-up blade_mail
	-- why=still-held`, and the Cheese lay in the pit until t=3909.
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer" })
	world.putOnGround("item_cheese")
	local at = unit:GetLocation()
	Stub.teams[TEAM_DIRE][1]._loc = Vector(at.x + 800, at.y, at.z)
	local mode, modeDesire = BOT_MODE_TEAM_ROAM, 1.02
	unit.GetActiveMode = function()
		return mode
	end
	unit.GetActiveModeDesire = function()
		return modeDesire
	end
	Stub.time = 3369
	T.ok(Item.TryPickupRoshanDrop(unit), "makes room")
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the cheapest main item")
	-- attack mode wins one think; its order replaces the drop (no world.land)
	mode, modeDesire = BOT_MODE_ATTACK, 1.14
	Stub.time = 3369.1
	T.near(Item.RoshanDropDesire(unit), 1.19, 1e-9, "the hold bids above attack's 1.14")
	mode, modeDesire = BOT_MODE_TEAM_ROAM, 1.19
	unit._loc = Vector(at.x + 40, at.y, at.z)
	Stub.time = 3369.2
	local orders = #world.orders
	T.ok(Item.TryPickupRoshanDrop(unit), "still on it")
	T.eq(#world.orders, orders, "40 from the drop spot: the drop order may still be on its way, no new order")
	unit._loc = Vector(at.x + 150, at.y, at.z)
	Stub.time = 3369.4
	T.ok(Item.TryPickupRoshanDrop(unit), "still on it")
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "walked off the drop spot: the same item goes down again")
	T.eq(world.printed("room drop%-again magic_wand slot=1 why=still%-held item=cheese cut=moved:150"), 1, "logged")
	Stub.time = 3369.5
	T.near(Item.RoshanDropDesire(unit), 1.19, 1e-9, "the hold keeps the attack desire it saw")
	T.eq(world.printed("room hold%-end"), 0, "and goes on through the drop-again")
	-- this one is replaced too and he walks off the Cheese: the hold ends, and says why
	unit._loc = Vector(at.x + 400, at.y, at.z)
	Stub.time = 3370.4
	T.near(Item.RoshanDropDesire(unit), 0.97, 1e-9, "nothing within 300: the claim's own desire")
	T.eq(world.printed("room hold%-end cheese why=far took=no after=1%.3 dist=400 mode=16"), 1, "why=far, not done")
end)

T.test("roshan drop: a backpack item the engine moves into the freed slot goes down at once for a Cheese", function()
	-- Game 244, Techies t=3268-3275: dropped, drop-again why=refilled, dropped, taken: a 3 s wait before each step.
	local unit, Item, world = scene(FULL_MAIN, { "item_clarity" })
	world.putOnGround("item_cheese")
	Stub.time = 3268
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the first drop")
	Stub.time = 3268.2
	T.ok(Item.TryPickupRoshanDrop(unit), "busy")
	T.eq(#world.orders, 1, "the drop not seen landing yet: no second order")
	world.land()
	-- the engine moves the backpack Clarity into the freed slot 1
	world.bag[1], world.bag[6] = world.bag[6], nil
	Stub.time = 3268.4
	T.ok(Item.TryPickupRoshanDrop(unit), "busy")
	T.eq(world.orders[#world.orders], "drop item_clarity", "the refill goes down at once")
	T.eq(world.printed("room drop%-again clarity slot=1 why=refilled first=magic_wand item=cheese"), 1, "logged")
	world.land()
	Stub.time = 3268.6
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_cheese", "then the Cheese")
end)

T.test("roshan drop: a full bag names who takes the Shard, and makes room itself when nobody does", function()
	-- Game 244, t=3200: Techies `room pass refresher_shard why=bag-full dist=3939`; nobody took it for 75 s.
	local _, Item, team, loc, printed, short = claimScene({ 0, 0, 0, 0, 0 })
	_G.GetItemCost = function(name)
		return name == "item_clarity" and 50 or 2000
	end
	local function item(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local passer = team[1]
	for bagSlot = 0, 8 do
		passer._items[bagSlot] = item(bagSlot == 7 and "item_clarity" or "item_branches")
	end
	_G.GetDroppedItemList = function()
		return { { item = item("item_refresher_shard"), location = loc } }
	end
	for slot = 3, 5 do
		team[slot]._alive = false
	end
	Stub.time = 3200
	T.ok(not Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "an ally with room near takes it")
	T.eq(
		printed(
			"room pass refresher_shard why=bag%-full dist=0 taker="
				.. short(2)
				.. " takerDist=%d+ self=no spare=clarity"
		),
		1,
		"the line names it"
	)
	T.ok(Item.ShouldClaimRoshanDrop(team[2], loc, "item_refresher_shard"), "and it claims it")
	team[2]._alive = false
	Stub.time = 3201
	T.ok(Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "nobody else: the passer makes room itself")
	T.eq(
		printed("room pass refresher_shard why=bag%-full dist=0 taker=none takerDist=%-1 self=yes spare=clarity"),
		1,
		"printed at once on the change"
	)
	passer._items[7] = item("item_branches")
	Stub.time = 3202
	T.ok(not Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "only keep items left: nothing to leave")
end)

T.test("roshan drop: a human taker gets the first 5 s, then a full bag makes room itself", function()
	-- Maintainer (2026-12-24, #119): "lower the timeout from 15s to 5s to prevent snatching".
	local _, Item, team, loc, printed, short = claimScene({ 0, 0, 0, 0, 0 })
	_G.GetItemCost = function(name)
		return name == "item_clarity" and 50 or 2000
	end
	local function item(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local passer = team[1]
	for bagSlot = 0, 8 do
		passer._items[bagSlot] = item(bagSlot == 7 and "item_clarity" or "item_branches")
	end
	team[2].IsBot = function()
		return false
	end
	_G.GetDroppedItemList = function()
		return { { item = item("item_refresher_shard"), location = loc } }
	end
	for slot = 3, 5 do
		team[slot]._alive = false
	end
	Stub.time = 3200
	T.ok(not Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "the human near gets the first go")
	T.eq(
		printed("room pass refresher_shard why=bag%-full dist=0 taker=" .. short(2) .. " takerDist=%d+ self=no"),
		1,
		"named as the taker"
	)
	Stub.time = 3204.9
	T.ok(not Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "still within 5 s")
	T.eq(printed("human%-wait%-end"), 0, "no end line yet")
	Stub.time = 3205
	T.ok(Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "5 s on: the passer makes room itself")
	T.eq(
		printed("room pass refresher_shard why=bag%-full dist=0 taker=none takerDist=%-1 self=yes spare=clarity"),
		1,
		"printed at once on the change"
	)
	T.eq(
		printed("human%-wait%-end refresher_shard human=" .. short(2) .. " after=5 taker=none"),
		1,
		"the end of the human's go"
	)
	Stub.time = 3206
	Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard")
	T.eq(printed("human%-wait%-end"), 1, "once per item")
end)

T.test("roshan drop: making room itself, a full bag leaves its cheap spare first, then the usual drop", function()
	local unit, Item, world = scene(FULL_MAIN, { "item_ward_observer", "item_clarity", "item_ward_sentry" })
	world.putOnGround("item_refresher_shard")
	Stub.time = 3270
	unit._roshSelfRoom = { item_refresher_shard = Stub.time }
	T.ok(Item.TryPickupRoshanDrop(unit), "busy")
	T.eq(table.concat(world.orders, ","), "drop item_clarity", "the spare first, no main item yet")
	T.eq(world.printed("room left clarity for=refresher_shard cost=50 why=self%-room"), 1, "logged")
	T.eq(world.printed("room lost clarity why=self%-room keep=yes"), 1, "and remembered")
	T.eq(world.printed("room skip"), 0, "no bag-full skip")
	world.land()
	Stub.time = 3270.3
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "then room as usual")
	world.land()
	Stub.time = 3270.6
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_refresher_shard", "the Shard into the freed slot")
	world.land()
	Stub.time = 3270.9
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_magic_wand", "and the Wand into the spare's slot")
end)

T.test("roshan drop: a full bag next to a Banner and a Shard says each pass once, not every think", function()
	-- The pass line's throttle is per item: one shared value flipped between self=no (Banner) and self=yes (Shard).
	local _, Item, team, loc, printed = claimScene({ 0, 0, 0, 0, 0 })
	_G.GetItemCost = function(name)
		return name == "item_clarity" and 50 or 2000
	end
	local function item(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
		}
	end
	local passer = team[1]
	for bagSlot = 0, 8 do
		passer._items[bagSlot] = item(bagSlot == 7 and "item_clarity" or "item_branches")
	end
	for slot = 2, 5 do
		team[slot]._alive = false
	end
	for step = 1, 30 do
		Stub.time = 3200 + step * 0.1
		T.ok(not Item.ShouldClaimRoshanDrop(passer, loc, "item_roshans_banner"), "no Banner without room")
		T.ok(Item.ShouldClaimRoshanDrop(passer, loc, "item_refresher_shard"), "makes room for the Shard")
	end
	T.eq(printed("room pass roshans_banner why=bag%-full .* self=no"), 1, "the Banner pass once")
	T.eq(printed("room pass refresher_shard why=bag%-full .* self=yes"), 1, "the Shard pass once")
	T.eq(printed("room pass"), 2, "two lines in 3 s")
end)

T.test("roshan drop: two items put aside for one Aegis each come back with their own line", function()
	-- Game 256, t=4926: Naga put her Travel Boots down for the Aegis, the engine moved a backpack item that may not go
	-- down (here a Refresher Shard) into the freed slot, and she put her Manta down too. The one aside record kept only
	-- the Manta: it got aegis-restore at t=4961, the Travel Boots got no line and stayed in the backpack. Game 264,
	-- t=2487: the same with Quelling Blade and Power Treads.
	local unit, Item, world = scene(FULL_MAIN, { "item_refresher_shard" })
	world.putOnGround("item_aegis")
	Stub.time = 2294
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "drop item_magic_wand", "the first item put aside")
	world.land()
	-- the engine moves the Refresher Shard into the freed slot; it is not a refill drop (it may not go down)
	world.bag[1], world.bag[6] = world.bag[6], nil
	Stub.time = Stub.time + 3.5
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.printed("room dropped .* for=aegis"), 2, "a second fresh drop for the same Aegis")
	T.eq(world.printed("room drop%-again"), 0, "not a drop-again")
	T.eq(world.orders[#world.orders], "drop item_boots", "the second item put aside")
	world.land()
	T.eq(#unit._roshAside, 2, "two aside records")
	Item.TryPickupRoshanDrop(unit)
	T.eq(world.orders[#world.orders], "pick item_aegis", "the Aegis into the freed slot")
	world.land()
	for _ = 1, 6 do
		Stub.time = Stub.time + 1.5
		Item.TryPickupRoshanDrop(unit)
		world.land()
	end
	T.eq(world.printed("aegis%-room item=magic_wand how=drop pickedBack=yes"), 1, "the Magic Wand came back")
	T.eq(world.printed("aegis%-room item=boots how=drop pickedBack=yes"), 1, "the boots came back")
	T.ok(unit:FindItemSlot("item_magic_wand") >= 6, "the Magic Wand waits in the backpack")
	T.ok(unit:FindItemSlot("item_boots") >= 6, "the boots wait in the backpack")
	-- The Aegis is used and the Shard eaten: two main slots are free.
	for slot = 0, 5 do
		local name = world.bag[slot] ~= nil and world.bag[slot]:GetName() or nil
		if name == "item_aegis" or name == "item_refresher_shard" then
			world.bag[slot] = nil
		end
	end
	Stub.time = Stub.time + 60
	for _, ally in ipairs(Stub.teams[unit:GetTeam()]) do
		if ally ~= unit then
			ally._loc = Vector(ally._loc.x + 3000, ally._loc.y, 0)
		end
	end
	unit.GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	for _ = 1, 8 do
		Item.TryPickupRoshanDrop(unit)
		world.land()
		Stub.time = Stub.time + 1.5
	end
	T.eq(world.printed("aegis%-restore item=boots how=drop pickedBack=yes"), 1, "the boots' restore line")
	T.eq(world.printed("aegis%-restore item=magic_wand how=drop pickedBack=yes"), 1, "the Magic Wand's restore line")
	T.ok(unit:FindItemSlot("item_boots") <= 5, "the boots back in a main slot")
	T.ok(unit:FindItemSlot("item_magic_wand") <= 5, "the Magic Wand back in a main slot")
	T.eq(world.printed("aegis%-aside%-clear"), 0, "no item ended without its restore")
	T.eq(unit._roshAside, nil, "no aside record left")
	T.eq(Item.RoshanDropDesire(unit), 0, "nothing left to do")
end)
