-- #528: bots/lib/systems/ward_recorded.lua, the maintainer's recorded observer spots (game 215) and their rules.
local T = ...

local function rec()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/ward_recorded")
end

local function byN(R, n)
	for _, spot in ipairs(R.Spots) do
		if spot.n == n then
			return spot
		end
	end
	return nil
end

local function ctx(extra)
	local c = {
		team = "radiant",
		now = 30 * 60,
		scale = 1,
		early = false,
		defending = false,
		t1Down = { radiant = {}, dire = {} },
	}
	for key, value in pairs(extra or {}) do
		c[key] = value
	end
	return c
end

T.test("ward recorded: 28 spots with a bare label, a team, a half by x + y and a location", function()
	local R = rec()
	T.eq(#R.Spots, 28, "34 recorded, minus the four eye cliffs (already there) and spots 21 and 33")
	local labels = {}
	for _, spot in ipairs(R.Spots) do
		T.ok(type(spot.label) == "string" and spot.label:match("^rec%d%d%-[%w%-]+$") ~= nil, "bare label " .. spot.n)
		T.ok(labels[spot.label] == nil, "unique label " .. spot.label)
		labels[spot.label] = true
		T.ok(spot.team == "radiant" or spot.team == "dire" or spot.team == "both", "team " .. spot.n)
		T.eq(spot.half, spot.x + spot.y > 0 and "dire" or "radiant", "half " .. spot.n)
		T.eq(spot.side, spot.half, "side is the half, as ward.lua reads it " .. spot.n)
		T.ok(spot.location ~= nil and spot.location.x == spot.x and spot.location.y == spot.y, "location " .. spot.n)
		T.ok(spot.recorded == true and spot.plant_time_obs == 0, "fresh recorded spot " .. spot.n)
	end
	for _, n in ipairs({ 16, 17, 18, 19, 21, 33 }) do
		T.eq(byN(R, n), nil, "spot " .. n .. " left out")
	end
end)

T.test("ward recorded: the note's team (20 is in Dire's jungle for Radiant, 22 a hunt spot for Dire)", function()
	local R = rec()
	T.eq(byN(R, 20).half, "dire", "20 on Dire's half")
	T.eq(byN(R, 20).team, "radiant", "20 for radiant")
	T.eq(byN(R, 22).team, "dire", "22 hunts the Radiant jungle")
	T.eq(byN(R, 7).team, "both", "bottom lotus, both side")
	T.eq(byN(R, 8).team, "dire", "top lotus for dire")
	T.eq(byN(R, 9).team, "radiant", "top lotus for radiant")
	T.eq(byN(R, 1).team, "dire", "a bank: the team of its half")
	T.eq(byN(R, 12).team, "radiant", "a Roshan bank: the team of its half")
	T.eq(R.Check(byN(R, 20), ctx({ team = "dire" })), "team", "not for the other team")
end)

T.test("ward recorded: roles of ward.lua per group", function()
	local R = rec()
	T.eq(byN(R, 1).role, "early", "bank")
	T.eq(byN(R, 7).role, "contest", "lotus")
	T.eq(byN(R, 10).role, "contest", "anti-gank")
	T.eq(byN(R, 13).role, "contest", "Roshan bank")
	T.eq(byN(R, 20).role, "hunt", "hunt")
	T.eq(byN(R, 23).role, "push", "push (not lane: the lane-front rules stay off it)")
	T.eq(byN(R, 23).lane, "bot", "push lane")
end)

T.test("ward recorded: phases (banks in the laning phase, lotus from 8:00, hunt from 18:00)", function()
	local R = rec()
	local bank = byN(R, 2)
	T.eq(R.Check(bank, ctx({ now = -60, early = true })), nil, "bank before the horn")
	T.eq(R.Check(bank, ctx({ now = 15 * 60, early = false })), "late", "bank after the laning phase")
	local lotus = byN(R, 9)
	T.eq(R.Check(lotus, ctx({ now = 7 * 60 + 59, early = true })), "before", "lotus at 7:59")
	T.eq(R.Check(lotus, ctx({ now = 8 * 60, early = true })), nil, "lotus at 8:00")
	local hunt = byN(R, 29)
	T.eq(R.Check(hunt, ctx({ now = 17 * 60 })), "before", "hunt at 17:00")
	T.eq(R.Check(hunt, ctx({ now = 18 * 60 })), nil, "hunt at 18:00")
	T.eq(R.Check(hunt, ctx({ now = 11 * 60, scale = R.TURBO_SCALE })), nil, "turbo: 18:00 * 0.6")
	T.eq(R.Check(hunt, ctx({ defending = true })), "defending", "no enemy-half ward while defending")
	T.eq(R.Check(byN(R, 14), ctx({ defending = true })), nil, "own Roshan bank while defending")
end)

T.test("ward recorded: push spots open with the tier-1 of their lane", function()
	local R = rec()
	-- 25: Dire's bottom T2 / outpost, for Radiant (enemy half): Dire's bottom T1 must be gone.
	local t2 = byN(R, 25)
	T.eq(R.Check(t2, ctx()), "t1-up", "Dire bottom T1 up")
	T.eq(R.Check(t2, ctx({ t1Down = { radiant = { bot = true }, dire = {} } })), "t1-up", "our T1 down is not enough")
	T.eq(R.Check(t2, ctx({ t1Down = { radiant = {}, dire = { bot = true } } })), nil, "Dire bottom T1 down")
	-- 27: top lane push, both sides, on Radiant's half: for Radiant (own half) our top T1 down opens it.
	local lane = byN(R, 27)
	T.eq(R.Check(lane, ctx()), "own-t1-up", "both top T1s up")
	T.eq(R.Check(lane, ctx({ t1Down = { radiant = {}, dire = { top = true } } })), "own-t1-up", "only Dire's down")
	T.eq(R.Check(lane, ctx({ t1Down = { radiant = { top = true }, dire = {} } })), nil, "our top T1 down")
	T.eq(R.Check(lane, ctx({ team = "dire", t1Down = { radiant = {}, dire = { top = true } } })), "t1-up", "for Dire")
	T.eq(R.Check(lane, ctx({ team = "dire", t1Down = { radiant = { top = true }, dire = {} } })), nil, "Dire pushes")
	T.eq(R.Check(lane, ctx({ now = 21 * 60, t1Down = { radiant = { top = true } } })), "before", "lane push at 21:00")
end)

T.test("ward recorded: cover on the enemy half, except the banks", function()
	local R = rec()
	T.ok(R.NeedsCover(byN(R, 7), "radiant"), "bottom lotus is on Dire's half")
	T.ok(not R.NeedsCover(byN(R, 7), "dire"), "own half")
	T.ok(not R.NeedsCover(byN(R, 2), "radiant"), "a bank")
end)

T.test("ward recorded: an old spot within 400 of an offered recorded one leaves the list", function()
	local R = rec()
	local recorded = { recorded = true, location = { x = 7015, y = -4617 } }
	local near = { location = { x = 7309, y = -4419 } } -- the old bottom lotus spot, 354 away
	local far = { location = { x = 6206, y = -6958 } }
	local kept, dropped = R.DropReplaced({ near, far, recorded })
	T.eq(dropped, 1, "one dropped")
	T.eq(#kept, 2, "far and recorded kept")
	T.ok(kept[1] == far and kept[2] == recorded, "order kept")
	local alone, none = R.DropReplaced({ near, far })
	T.eq(none, 0, "no recorded spot: nothing dropped")
	T.eq(#alone, 2, "list unchanged")
	local other = { recorded = true, location = { x = 7100, y = -4600 } }
	local both, zero = R.DropReplaced({ recorded, other })
	T.eq(zero, 0, "recorded spots never replace each other")
	T.eq(#both, 2, "both kept")
end)

T.test("ward recorded: a blocked recorded spot still replaces the old spot next to it (game 216)", function()
	local R = rec()
	-- t=1511: rec14 (-3387,728) skipped as blocked; t=1523 Techies planted the old spot (-3379,743), 17 away.
	local blocked = { recorded = true, location = { x = -3387, y = 728 } }
	local old = { location = { x = -3379, y = 743 } }
	local far = { location = { x = 6206, y = -6958 } }
	local kept, dropped = R.DropReplaced({ old, far }, nil, { blocked })
	T.eq(dropped, 1, "the old spot leaves")
	T.ok(#kept == 1 and kept[1] == far, "only the far spot stays, the blocked one is not added")
	local same, none = R.DropReplaced({ old, far }, nil, {})
	T.eq(none, 0, "no blocked spot: nothing dropped")
	T.eq(#same, 2, "list unchanged")
	local noLoc, zero = R.DropReplaced({ old }, nil, { { label = "dead-top" } })
	T.eq(zero, 0, "a skipped spot without a location replaces nothing")
	T.eq(#noLoc, 1, "old kept")
end)

T.test("ward recorded: danger / easy-to-deward banks wait for the other mid spots", function()
	local R = rec()
	local danger = byN(R, 3)
	local good = byN(R, 2)
	T.ok(danger.low and byN(R, 5).low, "3 and 5 come last")
	local kept = R.DropLowOrder({ danger, good })
	T.eq(#kept, 1, "the danger bank waits")
	T.ok(kept[1] == good, "the other bank stays")
	local only = R.DropLowOrder({ danger, { role = "contest" } })
	T.eq(#only, 2, "no other early spot: offered")
	local sideLane = R.DropLowOrder({ danger, { role = "early" } })
	T.eq(#sideLane, 2, "a side-lane early spot (not safe) is no mid bank")
	local oldMid = R.DropLowOrder({ danger, { role = "early", safe = true } })
	T.eq(#oldMid, 1, "an old safe mid spot is")
end)

T.test("ward recorded: the log text", function()
	local R = rec()
	local text, sig = R.Summary({ byN(R, 2) }, { { spot = byN(R, 9), why = "before" } }, 1)
	T.eq(text, "offer=rec02-rad-mid-top-bank skip=9:before replaced=1", "text")
	T.eq(sig, "rec02-rad-mid-top-bank|9:before", "sig")
	local empty = R.Summary({}, {}, 0)
	T.eq(empty, "offer=- skip=- replaced=0", "empty")
end)

-- Dead enemy towers as push spots (#528, maintainer: reuse a destroyed T1 / T2 position while pushing past it).
T.test("ward recorded: the deepest dead tower behind our lane front, only while pushing that lane", function()
	local R = rec()
	local home = { x = -7000, y = -6500 }
	local towers = {
		{ tier = 1, dead = true, x = 6150, y = -2300 },
		{ tier = 2, dead = true, x = 6400, y = 200 },
	}
	local farFront = { x = 6500, y = 1500 }
	T.eq(select(2, R.DeadTowerPick(towers, farFront, home, false)), "not-pushing", "no push mode on the lane")
	T.eq(R.DeadTowerPick(towers, farFront, home, true).tier, 2, "the T2 when our wave is past it")
	local midFront = { x = 6300, y = -1000 }
	T.eq(R.DeadTowerPick(towers, midFront, home, true).tier, 1, "the T1 while the wave is between them")
	local pick, why = R.DeadTowerPick(towers, { x = 5000, y = -5000 }, home, true)
	T.eq(pick, nil, "front behind both")
	T.eq(why, "ahead-of-front", "why")
	local alive = { { tier = 1, dead = false, x = 6150, y = -2300 }, { tier = 2, dead = true } }
	T.eq(select(2, R.DeadTowerPick(alive, farFront, home, true)), "none", "living T1, T2 never read")
end)

T.test("ward recorded: a dead tower spot is the tower's place or the nearest passable point around it", function()
	local R = rec()
	local p = R.PassablePoint(100, 200, function()
		return true
	end)
	T.eq(p[1], 100, "own spot x")
	T.eq(p[2], 200, "own spot y")
	local ring = R.PassablePoint(0, 0, function(x, y)
		return math.sqrt(x * x + y * y) > 100
	end)
	T.near(ring[1], 150, 1e-6, "first ring, east")
	T.near(ring[2], 0, 1e-6, "first ring, y")
	T.eq(
		R.PassablePoint(0, 0, function()
			return false
		end),
		nil,
		"no ground"
	)
	local spot = R.DeadTowerSpot("mid", 2, 2550, 1350, "radiant")
	T.eq(spot.label, "deadT2-mid", "label")
	T.eq(spot.role, "push", "push role")
	T.eq(spot.half, "dire", "half")
	T.eq(R.Check(spot, ctx({ t1Down = { radiant = {}, dire = { mid = true } } })), nil, "offered past their dead T1")
	local text = R.Summary({ spot }, { { spot = { label = "dead-top" }, why = "not-pushing" } }, 0)
	T.eq(text, "offer=deadT2-mid skip=dead-top:not-pushing replaced=0", "log text")
end)
