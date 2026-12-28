-- bots/lib/systems/invis_counter_rules.lua (#612, game 276): core Dust and the sentry in a fight or a chase.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset()
	return require(GetScriptDirectory() .. "/lib/systems/invis_counter_rules")
end

local function buy(over)
	local o = {
		isCore = true,
		invisEnemy = true,
		level = 8,
		hasBoots = true,
		dustHeld = false,
		courierBusy = false,
		mainFree = 1,
		stashCount = 0,
		packCost = 0,
		gold = 500,
		cost = 80,
		now = 900,
		holdUntil = nil,
	}
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return o
end

T.test("core dust buy: a free main slot nothing in the stash takes, while an enemy can go invisible", function()
	local R = rules()
	T.eq(R.CoreDustBuy(buy()), true, "free main slot, invisible enemy")
	T.eq(select(2, R.CoreDustBuy(buy({ isCore = false }))), "not-core")
	T.eq(select(2, R.CoreDustBuy(buy({ invisEnemy = false }))), "no-invis-enemy")
	T.eq(select(2, R.CoreDustBuy(buy({ dustHeld = true }))), "has-dust")
	T.eq(select(2, R.CoreDustBuy(buy({ level = 4 }))), "early")
	T.eq(select(2, R.CoreDustBuy(buy({ hasBoots = false }))), "early")
	T.eq(select(2, R.CoreDustBuy(buy({ courierBusy = true }))), "courier")
	T.eq(select(2, R.CoreDustBuy(buy({ mainFree = 0 }))), "main-full")
	T.eq(select(2, R.CoreDustBuy(buy({ mainFree = 1, stashCount = 1 }))), "main-full", "the stash item takes the slot")
	T.eq(select(2, R.CoreDustBuy(buy({ gold = 50 }))), "gold")
	T.eq(select(2, R.CoreDustBuy(buy({ holdUntil = 1000 }))), "hold", "just sold or used one")
	T.eq(R.CoreDustBuy(buy({ holdUntil = 800 })), true, "hold over")
end)

T.test("core dust buy: a new item already waits in the backpack needs one more free slot", function()
	local R = rules()
	T.eq(select(2, R.CoreDustBuy(buy({ mainFree = 1, packCost = 2000 }))), "main-full")
	T.eq(R.CoreDustBuy(buy({ mainFree = 2, packCost = 2000 })), true)
	T.eq(R.CoreDustBuy(buy({ mainFree = 1, packCost = 450 })), true, "a parked Magic Wand is not a new item")
end)

T.test("core dust in the way: backpack dust, or main full with a 1000+ item in the backpack", function()
	local R = rules()
	T.eq(R.NeedSlot(0, 7, 0), "backpack")
	T.eq(R.NeedSlot(0, 3, 2500), "new-item")
	T.eq(R.NeedSlot(1, 3, 2500), nil, "a free main slot takes the new item")
	T.eq(R.NeedSlot(0, 3, 500), nil, "a cheap parked item is no new item")
	T.eq(R.NeedSlot(0, 10, 2500), nil, "in the stash: it comes out later")
	T.eq(R.NeedSlot(0, -1, 2500), nil, "no dust")
end)

T.test("core dust in the way: sold at a shop it is at, used after 10 s away from one, never a walk", function()
	local R = rules()
	T.eq(R.FreeSlotAction(nil, true, 0), nil)
	T.eq(R.FreeSlotAction("new-item", true, 0), "sell")
	T.eq(R.FreeSlotAction("backpack", true, 0), "sell")
	T.eq(R.FreeSlotAction("new-item", false, 5), "wait", "the Dust rule gets 10 s first")
	T.eq(R.FreeSlotAction("new-item", false, 10), "use")
	T.eq(R.FreeSlotAction("backpack", false, 60), "wait", "a backpack Dust can't be cast")
end)

local function unseen(over)
	local o = {
		alive = true,
		capable = true,
		sinceSeen = 0.8,
		dist = 600,
		spotVisible = true,
		goingOn = true,
		hit = false,
	}
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return o
end

T.test("sentry on a hero who vanished in a chase or after hitting the bot", function()
	local R = rules()
	T.eq(R.UnseenSentryReason(unseen()), "chase")
	T.eq(R.UnseenSentryReason(unseen({ goingOn = false, hit = true })), "hit")
	T.eq(R.UnseenSentryReason(unseen({ hit = true })), "hit", "hit wins the name")
	T.eq(R.UnseenSentryReason(unseen({ goingOn = false })), nil, "not in a fight")
	T.eq(R.UnseenSentryReason(unseen({ sinceSeen = 0.05 })), nil, "still seen")
	T.eq(R.UnseenSentryReason(unseen({ sinceSeen = 2.5 })), nil, "gone too long")
	T.eq(R.UnseenSentryReason(unseen({ dist = 1000 })), nil, "too far")
	T.eq(R.UnseenSentryReason(unseen({ spotVisible = false })), nil, "walked into the fog (game 049)")
	T.eq(R.UnseenSentryReason(unseen({ capable = false })), nil, "can't go invisible")
	T.eq(R.UnseenSentryReason(unseen({ alive = false })), nil, "dead")
	local neverSeen = unseen()
	neverSeen.sinceSeen = nil
	T.eq(R.UnseenSentryReason(neverSeen), nil, "never seen")
end)

T.test("fader place: a hero in sight this frame is at his handle's spot, whatever the last-seen info says", function()
	local R = rules()
	local here, fountain = { x = 3800, y = -6500 }, { x = -7172, y = -6652 }
	-- Game 286 t=1975: Io back from Relocate next to the bot, last-seen still the fountain (11029 away).
	local loc, gone = R.FaderPlace(true, here, fountain, 10)
	T.eq(loc, here, "handle spot")
	T.eq(gone, false, "in sight")
	loc, gone = R.FaderPlace(false, here, fountain, 0.5)
	T.eq(loc, fountain, "out of sight: last-seen spot")
	T.eq(gone, true, "gone after 0.1 s")
	loc, gone = R.FaderPlace(false, here, fountain, 0.05)
	T.eq(loc, fountain)
	T.eq(gone, false, "seen 0.05 s ago is not gone yet")
	loc, gone = R.FaderPlace(false, here, nil, nil)
	T.eq(loc, here, "no last-seen info: the handle spot kept")
	T.eq(gone, true)
end)
