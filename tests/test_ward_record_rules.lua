-- bots/lib/systems/ward_record_rules.lua (#523): `!wardrec` ward spot recording from human pings.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/ward_record_rules")
end

T.test("wardrec: the command, any case and spaces, nothing else", function()
	local R = rules()
	T.eq(R.IsCommand("!wardrec"), true, "!wardrec")
	T.eq(R.IsCommand("  !WardRec "), true, "case and spaces")
	T.eq(R.IsCommand("!wardrec on"), false, "extra words")
	T.eq(R.IsCommand("!ward"), false, "other command")
	T.eq(R.IsCommand(nil), false, "nil")
	-- The order parser leaves it alone (human_orders.lua catches it before Rules.ParseChat).
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
	T.eq(Orders.ParseChat("!wardrec"), nil, "no order command")
	T.eq(Orders.IsRefusalKey("wardrec"), false, "its replies are no refusal")
end)

T.test("wardrec: normal ping = observer, danger ping = sentry", function()
	local R = rules()
	T.eq(R.Kind(true), "observer", "normal ping")
	T.eq(R.Kind(false), "sentry", "danger ping")
	T.eq(R.Kind(nil), "observer", "no ping type: observer")
	T.eq(R.SpotReply(3, "observer"), "spot 3 (obs)", "obs reply")
	T.eq(R.SpotReply(4, "sentry"), "spot 4 (sentry)", "sentry reply")
end)

T.test("wardrec: map half and own / enemy side", function()
	local R = rules()
	-- ward.lua's own spots: Radiant's safe mid spot, Dire's safe mid spot, the cliffs.
	T.eq(R.Half(-1386, -171), "radiant", "radiant mid bank")
	T.eq(R.Half(632, -281), "dire", "dire mid bank")
	T.eq(R.Half(1015, 3593), "dire", "dire cliff")
	T.eq(R.Half(-1287, -4329), "radiant", "radiant cliff")
	T.eq(R.Side("radiant", "radiant"), "own", "own half")
	T.eq(R.Side("dire", "radiant"), "enemy", "enemy half: still recorded, no mirroring")
end)

T.test("wardrec: nearest known spot", function()
	local R = rules()
	local spots = { { label = "uber1", x = 1015, y = 3593 }, { label = "direEarly2", x = 12, y = 257 } }
	local label, dist = R.Nearest(spots, 100, 300)
	T.eq(label, "direEarly2", "nearest label")
	T.near(dist, math.sqrt(88 * 88 + 43 * 43), 0.01, "distance")
	T.eq(R.Nearest({}, 0, 0), nil, "no spots")
end)

T.test("wardrec: the same spot clicked again is not recorded twice", function()
	local R = rules()
	local prev = { time = 100, x = 0, y = 0, kind = "observer" }
	T.eq(R.IsDuplicate(nil, prev), false, "first spot")
	T.eq(R.IsDuplicate(prev, { time = 101, x = 100, y = 0, kind = "observer" }), true, "100 away, 1s later")
	T.eq(R.IsDuplicate(prev, { time = 101, x = 200, y = 0, kind = "observer" }), false, "200 away: a new spot")
	T.eq(R.IsDuplicate(prev, { time = 104, x = 0, y = 0, kind = "observer" }), false, "4s later: a new spot")
	T.eq(R.IsDuplicate(prev, { time = 101, x = 0, y = 0, kind = "sentry" }), false, "other kind: a sentry there")
end)

T.test("wardrec: the spot line tools/ward-spots.js reads", function()
	local R = rules()
	local line = R.SpotLine({
		t = 125.4,
		hero = "lion",
		n = 2,
		by = "juggernaut",
		kind = "sentry",
		x = -1386.4,
		y = -171,
		z = 128,
		near = "radiantEarly1",
		nearDist = 12.2,
		half = "radiant",
		side = "own",
		team = "radiant",
	})
	T.eq(
		line,
		"[SHy-WARDREC] t=125 lion spot n=2 by=juggernaut kind=sentry at=-1386,-171,128 near=radiantEarly1:12"
			.. " half=radiant side=own team=radiant",
		"line"
	)
	T.ok(R.ToggleReply(true, 0):find("ON", 1, true) ~= nil, "on reply")
	T.eq(R.ToggleReply(false, 5), "wardrec OFF (5 spots).", "off reply")
end)

T.test("wardrec: a chat line becomes a spot note, commands and empty lines do not", function()
	local R = rules()
	T.eq(R.NoteText("  dire side, after 10:00  "), "dire side, after 10:00", "trimmed")
	T.eq(R.NoteText("line\none"), "line one", "control characters")
	T.eq(R.NoteText("!wardrec"), nil, "a command is no note")
	T.eq(R.NoteText("   "), nil, "empty")
	T.eq(R.NoteText(nil), nil, "nil")
	T.eq(#R.NoteText(string.rep("a", 300)), 200, "capped at 200")
end)
