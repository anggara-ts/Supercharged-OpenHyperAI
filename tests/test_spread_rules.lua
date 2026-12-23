-- bots/lib/systems/spread_rules.lua: slots across the lane, the hold-back against big area spells, the death tag (#517).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/spread_rules")
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

T.test("slots: five bots at one spot stand 250 apart across the lane, none nearer the enemy", function()
	local R = rules()
	-- The lane axis toward the enemy: diagonal, (1, 1) / sqrt(2). All five stand on the spot (game 211: spread=54).
	local ax, ay = R.Axis(0, 0, 1000, 1000)
	T.near(ax, math.sqrt(0.5), 1e-6, "axis x")
	local members = {}
	for id = 1, 5 do
		members[#members + 1] = { id = id, x = 2000 + id, y = 3000 - id }
	end
	local slots = R.Assign(members, 2000, 3000, ax, ay)
	local spots = {}
	for id = 1, 5 do
		local slot = slots[id]
		T.ok(slot ~= nil, "bot " .. id .. " has a slot")
		T.eq(slot.n, 5, "five in the group")
		-- Along the lane axis the slot spot is where the spot was: no step toward the enemy.
		T.near(slot.dx * ax + slot.dy * ay, 0, 1e-6, "no offset along the axis, bot " .. id)
		spots[slot.k] = { 2000 + slot.dx, 3000 + slot.dy }
	end
	for k = 1, 4 do
		T.near(dist(spots[k][1], spots[k][2], spots[k + 1][1], spots[k + 1][2]), 250, 1e-6, "neighbours 250 apart")
	end
	-- Centred: the middle slot is the spot, the ends 500 either side.
	T.near(dist(spots[3][1], spots[3][2], 2000, 3000), 0, 1e-6, "slot 3 on the spot")
	T.near(dist(spots[1][1], spots[1][2], 2000, 3000), 500, 1e-6, "slot 1 500 to the side")
	T.near(R.SlotLateral(1, 2), -125, 1e-6, "two bots: 125 either side")
end)

T.test("slots: ranked by where the bots stand across the lane, so nobody crosses a neighbour", function()
	local R = rules()
	-- Axis +x (toward the enemy); across the lane is +y. Bot 7 stands at +y, bot 3 at -y.
	local slots = R.Assign({ { id = 7, x = 0, y = 90 }, { id = 3, x = 0, y = -90 } }, 0, 0, 1, 0)
	T.eq(slots[3].k, 1, "the bot on the -y side takes the -y slot")
	T.eq(slots[7].k, 2, "the bot on the +y side takes the +y slot")
	T.near(slots[7].dy, 125, 1e-6, "+125 across")
	T.near(slots[7].dx, 0, 1e-6, "nothing along the lane")
end)

-- PlaceSlots entries for slots of one spot at (0, 0).
local function placing(slots)
	local entries = {}
	for id, slot in pairs(slots) do
		entries[#entries + 1] = { id = id, sx = 0, sy = 0, slot = slot }
	end
	table.sort(entries, function(a, b)
		return a.id < b.id
	end)
	return entries
end

-- The smallest distance between two placed slots of entries.
local function minPairGap(entries)
	local best = math.huge
	for i = 1, #entries do
		for j = i + 1, #entries do
			local a, b = entries[i].slot, entries[j].slot
			best = math.min(best, dist(a.dx, a.dy, b.dx, b.dy))
		end
	end
	return best
end

-- Five bots on one spot, axis +x toward the enemy (across the lane is +y): ids 1..5 take k 1..5.
local function fiveSlots(R)
	local members = {}
	for id = 1, 5 do
		members[#members + 1] = { id = id, x = 0, y = (id - 3) * 10 }
	end
	return R.Assign(members, 0, 0, 1, 0)
end

T.test("slots not walkable (game 242): a tower spot in a narrow lane steps back, nobody stacks", function()
	local R = rules()
	-- The spot is the tower (radius 150, not walkable) and the lane is 800 wide (|y| > 400: cliffs). The old fallback
	-- put k=3 on the tower and k=1 / k=5 on the k=2 / k=4 slots (half of 500 is 250).
	local function passable(x, y)
		return math.abs(y) <= 400 and x * x + y * y >= 150 * 150
	end
	local entries = placing(fiveSlots(R))
	R.PlaceSlots(entries, 1, 0, passable)
	local shrink = {}
	for _, entry in ipairs(entries) do
		shrink[entry.id] = entry.slot.shrink
		T.ok(passable(entry.slot.dx, entry.slot.dy), "walkable, bot " .. entry.id)
		T.ok(entry.slot.dx <= 1e-6, "never nearer the enemy, bot " .. entry.id)
		T.ok(entry.slot.clear >= R.SLOT_CLEAR, "clear= at least SLOT_CLEAR, bot " .. entry.id)
	end
	T.eq(shrink[2] .. "," .. shrink[4], "no,no", "the two walkable slots stay")
	T.eq(shrink[3], "step", "the tower slot steps 250 back along the lane")
	T.near(entries[3].slot.dx, -250, 1e-6, "250 behind the tower")
	T.eq(shrink[1] .. "," .. shrink[5], "half-step,half-step", "the ends go half in and a step back")
	T.near(entries[1].slot.dy, -250, 1e-6, "k=1 behind k=2")
	T.near(minPairGap(entries), 250, 1e-6, "every pair 250 apart or more")
end)

T.test("slots not walkable (game 242 t=1318, mid rim): +-250 blocked does not halve onto the middle slot", function()
	local R = rules()
	-- A strip at +-250 across the lane is not walkable; +-500 and 0 are. The old fallback halved k=2 / k=4 to +-125, 125
	-- from the middle slot (`wait=settled gap=100-111` at t=1318 and t=2429).
	local function passable(_, y)
		return math.abs(math.abs(y) - 250) >= 60
	end
	local entries = placing(fiveSlots(R))
	R.PlaceSlots(entries, 1, 0, passable)
	T.eq(entries[2].slot.shrink, "half-step", "k=2: half in and a step back")
	T.eq(entries[4].slot.shrink, "half-step", "k=4: half in and a step back")
	T.near(entries[2].slot.back, 250, 1e-6, "back= the step")
	T.ok(minPairGap(entries) >= R.SLOT_CLEAR, "no two slots within SLOT_CLEAR")
	for _, entry in ipairs(entries) do
		T.ok(passable(entry.slot.dx, entry.slot.dy), "walkable, bot " .. entry.id)
	end
end)

T.test("slots not walkable: nothing free keeps the old fallback (centre; a back-row slot on the spot)", function()
	local R = rules()
	-- Only the front line within 300 of the spot is walkable: k=1 and k=5 find no free spot.
	local entries = placing(fiveSlots(R))
	R.PlaceSlots(entries, 1, 0, function(x, y)
		return math.abs(x) < 1 and math.abs(y) <= 300
	end)
	T.eq(entries[1].slot.shrink, "centre", "k=1: centre")
	T.eq(entries[5].slot.shrink, "centre", "k=5: centre")
	T.near(entries[5].slot.dy, 0, 1e-6, "on the spot")
	T.eq(entries[3].slot.clear, 0, "clear= shows the stack")
	-- Rows, one front and one back, nothing behind the spot walkable: the back slot stands on the spot (shrink=spot).
	local rows =
		R.AssignRows({ { id = 1, x = 0, y = 0, front = true }, { id = 2, x = 0, y = 0, front = false } }, 0, 0, 1, 0)
	local rowEntries = placing(rows)
	R.PlaceSlots(rowEntries, 1, 0, function(x)
		return x >= -100
	end)
	T.eq(rowEntries[1].slot.shrink, "no", "the front slot stays")
	T.eq(rowEntries[2].slot.shrink, "spot", "the back slot: spot")
	T.near(rowEntries[2].slot.dx, 0, 1e-6, "dx 0")
	T.near(rowEntries[2].slot.back, 0, 1e-6, "back 0")
end)

T.test("slots not walkable: a moved slot keeps clear of the follower's spot; past the other end of the line", function()
	local R = rules()
	-- Two bots (+-125); +y on the spot's line is not walkable. The follower stands at (-250, 100), so the step back
	-- (-250, 125) and the half-step (-250, 62) are taken; the half (0, 62) is 187 from k=1; +375 is not walkable.
	local slots = R.Assign({ { id = 1, x = 0, y = -10 }, { id = 2, x = 0, y = 10 } }, 0, 0, 1, 0)
	local entries = placing(slots)
	R.PlaceSlots(entries, 1, 0, function(x, y)
		return not (math.abs(x) < 1 and y > 0)
	end, { { x = -250, y = 100 } })
	T.eq(entries[2].slot.shrink, "other-end", "k=2 goes past the other end")
	T.near(entries[2].slot.lateral, -375, 1e-6, "one GAP past k=1")
	T.near(entries[2].slot.clear, 250, 1e-6, "250 from k=1")
end)

T.test("groups: waits of one kind and lane near one spot share a group", function()
	local R = rules()
	local groups = R.Groups({
		{ id = 1, kind = "glyph", lane = 1, sx = 0, sy = 0 },
		{ id = 2, kind = "glyph", lane = 1, sx = 300, sy = 0 },
		{ id = 3, kind = "glyph", lane = 2, sx = 100, sy = 0 },
		{ id = 4, kind = "defend", lane = 1, sx = 0, sy = 100 },
		{ id = 5, kind = "glyph", lane = 1, sx = 2000, sy = 0 },
	})
	T.eq(#groups, 4, "glyph top (2 bots), glyph mid, defend top, a far glyph wait")
	T.eq(#groups[1].members, 2, "the two near glyph waits on lane 1")
	T.near(groups[1].cx, 150, 1e-6, "centre: the mean spot")
end)

T.test("hold-back: the follower is pos 5, then pos 4, else nobody (#517 decision)", function()
	local R = rules()
	T.eq(
		R.PickFollower({
			{ id = 1, pos = 1, speed = 300 },
			{ id = 2, pos = 4, speed = 310 },
			{ id = 3, pos = 5, speed = 330 },
		}),
		3,
		"pos 5"
	)
	T.eq(
		R.PickFollower({
			{ id = 1, pos = 1, speed = 300 },
			{ id = 2, pos = 4, speed = 310 },
			{ id = 3, pos = 2, speed = 280 },
		}),
		2,
		"pos 4"
	)
	T.eq(
		R.PickFollower({
			{ id = 1, pos = 1, speed = 300 },
			{ id = 2, pos = 3, speed = 290 },
			{ id = 3, pos = 2, speed = 315 },
		}),
		nil,
		"cores only: nobody (no core is held back)"
	)
	T.eq(
		R.PickFollower({
			{ id = 1, pos = 4, speed = 330 },
			{ id = 2, pos = 4, speed = 290 },
		}),
		2,
		"two pos 4: the slower"
	)
	T.eq(R.PickFollower({}), nil, "nobody")
end)

T.test(
	"hold-back: who fits by support style (maintainer 2026-12-23: melee supports go in, nobody when none fits)",
	function()
		local R = rules()
		local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
		-- Largo (7.42 npc_dota_hero_largo.txt): AttackCapabilities DOTA_UNIT_CAP_MELEE_ATTACK, AttackRange 150.
		local largoRange, largoMelee = GameValues.HeroAttack("npc_dota_hero_largo")
		T.eq(largoRange, 150, "Largo AttackRange 150")
		T.eq(largoMelee, true, "Largo is melee")
		T.eq(select(2, GameValues.HeroAttack("npc_dota_hero_lion")), false, "Lion is ranged")
		T.eq(GameValues.HeroAttack("npc_dota_hero_nobody"), nil, "unknown hero")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_wisp", pos = 5 }), "io", "Io by name, tethered or not")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_wisp", pos = 5, tethered = true }), "io", "Io tethered: io")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_rubick", pos = 4, tethered = true }), "tether", "stolen Tether")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_puck", pos = 2 }), "core", "a core is never held")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_largo", pos = 5, melee = true }), "melee", "Largo goes in")
		T.eq(R.FollowerSkip({ name = "npc_dota_hero_lion", pos = 5 }), nil, "a ranged support, no ally spell: fits")
		-- Echo Slam 700: Frost Shield (800) holds at 800, not 900; Bloodlust (650) cannot reach the group from outside
		-- 700 + COVER_CLEAR 100, so it stays just outside, at 800 (covers=no).
		local dist, covers = R.FollowerDist(R.HoldDistance(700), 800, 700)
		T.eq(dist, 800, "held within Frost Shield's reach")
		T.eq(covers, true, "Frost Shield covers")
		dist, covers = R.FollowerDist(R.HoldDistance(700), 650, 700)
		T.eq(dist, 800, "Bloodlust: just outside Echo Slam (700 + 100)")
		T.eq(covers, false, "Bloodlust does not reach")
		dist, covers = R.FollowerDist(R.HoldDistance(420), 600, 420)
		T.eq(dist, 600, "Black Hole: 700 trimmed to a 600 reach (still past 420 + 100)")
		T.eq(covers, true, "covers")
		T.eq(R.FollowerDist(R.HoldDistance(420), 900, 420), 700, "Black Hole: 700, already within a 900 reach")
		T.eq(R.FollowerDist(R.HoldDistance(700), nil, 700), 900, "no ally spell: the usual 900")
		T.eq(R.FollowerDist(R.HoldDistance(800), 500, 800), 900, "Overgrowth: never nearer than the usual 900")
		T.eq(R.FollowerSkip({ pos = 5 }), nil, "no name read: by position")
		-- Game 234 draft: Io pos 5, Techies pos 4, Puck and Primal Beast cores.
		local id, skipped = R.PickFollower({
			{ id = 1, pos = 2, speed = 300, skip = "core" },
			{ id = 2, pos = 3, speed = 310, skip = "core" },
			{ id = 3, pos = 4, speed = 330 },
			{ id = 4, pos = 5, speed = 320, skip = "io" },
		})
		T.eq(id, 3, "the pos 4 instead of Io")
		T.ok(skipped ~= nil and skipped.id == 4 and skipped.skip == "io", "the skipped Io is returned for the log")
		-- A melee pos 5 (Largo) and a ranged pos 4: the pos 4.
		id, skipped = R.PickFollower({
			{ id = 1, pos = 1, speed = 300, skip = "core" },
			{ id = 3, pos = 4, speed = 330 },
			{ id = 4, pos = 5, speed = 290, skip = "melee" },
		})
		T.eq(id, 3, "the ranged pos 4")
		T.eq(skipped.skip, "melee", "Largo skipped")
		-- Io the only support: nobody (the decision; it was the slowest core before).
		id, skipped = R.PickFollower({
			{ id = 1, pos = 2, speed = 300, skip = "core" },
			{ id = 2, pos = 3, speed = 290, skip = "core" },
			{ id = 4, pos = 5, speed = 320, skip = "io" },
		})
		T.eq(id, nil, "nobody held")
		T.eq(skipped.id, 4, "Io skipped")
		-- No support at all: nobody, the slowest core named for the skip line (why=core).
		id, skipped = R.PickFollower({
			{ id = 1, pos = 2, speed = 300, skip = "core" },
			{ id = 2, pos = 3, speed = 290, skip = "core" },
		})
		T.eq(id, nil, "nobody")
		T.eq(skipped.skip, "core", "why=core")
		-- The skipped hero would not have been the pick anyway: no skip reported.
		id, skipped = R.PickFollower({
			{ id = 3, pos = 5, speed = 330 },
			{ id = 4, pos = 2, speed = 320, skip = "core" },
		})
		T.eq(id, 3, "the pos 5")
		T.eq(skipped, nil, "nothing skipped that mattered")
	end
)

T.test("hold-back: a support's reach is its longest ally spell (heals, saves, buffs, Lick)", function()
	local R = rules()
	-- Bits: target team friendly 1, enemy 2 (both 3); behaviour passive 2, no target 4, unit target 8, point 16.
	T.eq(R.Reach({}), nil, "no spell")
	T.eq(R.Reach({ { name = "lion_impale", team = 2, behavior = 16, range = 625 } }), nil, "an enemy spell")
	local reach, by = R.Reach({
		{ name = "lion_impale", team = 2, behavior = 16, range = 625 },
		{ name = "largo_catchy_lick", team = 3, behavior = 8, range = 700 },
		{ name = "lich_frost_shield", team = 1, behavior = 8, range = 800 },
		{ name = "some_aura", team = 1, behavior = 2 + 4, radius = 1200 },
	})
	T.eq(reach, 800, "Frost Shield 800 beats Catchy Lick 700; the passive aura does not count")
	T.eq(by, "lich_frost_shield", "named")
	T.eq(
		R.Reach({ { name = "witch_doctor_voodoo_restoration", team = 1, behavior = 4, radius = 650 } }),
		650,
		"a no-target heal: its radius"
	)
	T.eq(R.Reach({ { name = "x", team = 1, behavior = 8, range = 0 } }), nil, "a range of 0 does not count")
end)

T.test("hold-back: starts against an unseen listed hero past 6:00 with 3+ waiting, and releases", function()
	local R = rules()
	local threat = { vs = "enigma", spell = "enigma_black_hole", radius = 420 }
	local base = { now = 600, gameTime = 600, rearmAt = -1, threat = threat, groupN = 3, follower = 9, vsAlive = true }
	-- NONE in changes clears a field (a nil in a table literal would not).
	local NONE = {}
	local function with(changes)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		for k, v in pairs(changes) do
			if v == NONE then
				s[k] = nil
			else
				s[k] = v
			end
		end
		return s
	end
	local hold, event, why = R.HoldStep(nil, base)
	T.eq(event, "start", "starts")
	T.eq(why, "unseen", "why=unseen")
	T.eq(hold.follower, 9, "the picked follower")
	T.eq(R.HoldDistance(hold.radius), 700, "Black Hole 420 + 200, at least 700")
	T.eq(R.HoldDistance(700), 900, "Echo Slam 700 + 200 = 900")
	T.eq(R.HoldDistance(800), 900, "Overgrowth: at most 900")
	T.eq(select(2, R.HoldStep(nil, with({ gameTime = 300, now = 300 }))), nil, "not before 6:00")
	T.eq(select(2, R.HoldStep(nil, with({ groupN = 2 }))), nil, "not for two waiting bots")
	T.eq(select(2, R.HoldStep(nil, with({ threat = NONE }))), nil, "no threat: no hold")
	T.eq(select(2, R.HoldStep(nil, with({ rearmAt = 605 }))), nil, "not inside the re-arm time")
	T.eq(select(2, R.HoldStep(nil, with({ fight = true }))), nil, "not in a fight")

	-- Kept while the threat stays.
	local kept, keptEvent = R.HoldStep(hold, with({ now = 605 }))
	T.eq(keptEvent, nil, "kept")
	T.eq(kept.lastThreat, 605, "threat refreshed")
	-- Released: the listed spell cast (seen or not), a fight, dead, or 10s with no threat.
	local _, e1, w1 = R.HoldStep(kept, with({ now = 606, castAt = 606 }))
	T.eq(e1 .. ":" .. w1, "end:cast", "the listed spell cast")
	local _, e2, w2 = R.HoldStep(kept, with({ now = 606, fight = true }))
	T.eq(e2 .. ":" .. w2, "end:fight", "a fight starts")
	local _, e3, w3 = R.HoldStep(kept, with({ now = 606, vsAlive = false }))
	T.eq(e3 .. ":" .. w3, "end:dead", "the caster died")
	local _, e4 = R.HoldStep(kept, with({ now = 614, threat = NONE }))
	T.eq(e4, nil, "9s with no threat: still held")
	local _, e5, w5 = R.HoldStep(kept, with({ now = 615, threat = NONE }))
	T.eq(e5 .. ":" .. w5, "end:quiet", "10s with no threat")
	local _, e6 = R.HoldStep(kept, with({ now = 606, castAt = 590 }))
	T.eq(e6, nil, "a cast before the hold started does not release it")
	-- #517 (game 231, maintainer 2026-12-21 on #478): no hold while the spell is known on cooldown.
	local down = { vs = "enigma", spell = "enigma_black_hole", radius = 420, ult = "cooldown" }
	T.eq(select(2, R.HoldStep(nil, with({ threat = down }))), nil, "known on cooldown: no hold")
	local unknown = { vs = "enigma", spell = "enigma_black_hole", radius = 420, ult = "unknown" }
	T.eq(select(2, R.HoldStep(nil, with({ threat = unknown }))), "start", "unknown: hold")
	local ready = { vs = "enigma", spell = "enigma_black_hole", radius = 420, ult = "ready" }
	T.eq(select(2, R.HoldStep(nil, with({ threat = ready }))), "start", "ready: hold")
end)

T.test("hold-back: ends why=left when its follower has no hold-back spot for 3s (games 239-241)", function()
	local R = rules()
	local threat = { vs = "earthshaker", spell = "earthshaker_echo_slam", radius = 700 }
	local s = { now = 600, gameTime = 600, rearmAt = -1, threat = threat, groupN = 3, follower = 9, vsAlive = true }
	local hold = R.HoldStep(nil, s)
	T.ok(hold ~= nil, "started")
	s.now, s.followerOut = 601, true
	local kept, event = R.HoldStep(hold, s)
	T.eq(event, nil, "out now: kept")
	s.now = 603
	kept, event = R.HoldStep(kept, s)
	T.eq(event, nil, "out for 2s: kept")
	s.now, s.followerOut = 604, false
	kept, event = R.HoldStep(kept, s)
	T.eq(event, nil, "back in its wait")
	T.eq(kept.outSince, nil, "the clock restarts")
	s.now, s.followerOut = 605, true
	kept = R.HoldStep(kept, s)
	s.now = 607
	kept, event = R.HoldStep(kept, s)
	T.eq(event, nil, "out for 2s again: kept")
	s.now = 608
	local _, endEvent, why = R.HoldStep(kept, s)
	T.eq(endEvent .. ":" .. tostring(why), "end:left", "3s without a hold-back spot")
	-- A fight is read first.
	s.now, s.fight = 609, true
	local _, fightEvent, fightWhy = R.HoldStep(kept, s)
	T.eq(fightEvent .. ":" .. tostring(fightWhy), "end:fight", "a fight still ends it as a fight")
end)

T.test(
	"ult state: unknown with no cast, cooldown for 3/4 of the game-data cooldown, ready after or after a Refresher",
	function()
		local R = rules()
		T.eq(R.UltState(nil, 165, 1000), "unknown", "no cast reported")
		T.eq(R.UltState(900, nil, 1000), "unknown", "no cooldown known")
		-- Rain of Chaos 165 (npc_dota_hero_warlock.txt): on cooldown for 165 * 0.75 = 123.75s.
		T.eq(R.UltState(1000, 165, 1100), "cooldown", "100s after the cast")
		T.eq(R.UltState(1000, 165, 1124), "ready", "124s after: may be ready (cooldown reduction not known)")
		T.eq(R.UltState(1000, 165, 1010, 1005), "ready", "a Refresher after the cast")
		T.eq(R.UltState(1000, 165, 1010, 990), "cooldown", "a Refresher before the cast does not count")
	end
)

T.test("hold-back list: game data names; Ravage only for the death tag", function()
	local R = rules()
	T.eq(R.THREAT_BY_HERO.npc_dota_hero_earthshaker.spell, "earthshaker_echo_slam", "Echo Slam")
	T.eq(R.THREAT_BY_HERO.npc_dota_hero_magnataur.radius, 430, "Reverse Polarity pull_radius")
	T.eq(R.THREAT_BY_HERO.npc_dota_hero_warlock.spell, "warlock_rain_of_chaos", "Chaotic Offering")
	T.eq(R.THREAT_BY_HERO.npc_dota_hero_tidehunter, nil, "Ravage 1250: no hold-back")
	T.eq(R.AREA.tidehunter_ravage.radius, 1250, "Ravage kept for the death tag")
end)

T.test("death tag: the latest listed cast within its radius just before the death", function()
	local R = rules()
	local casts = {
		{ spell = "enigma_black_hole", at = 100, x = 0, y = 0, radius = 420, caught = 4 },
		{ spell = "earthshaker_echo_slam", at = 99, x = 0, y = 0, radius = 700, caught = 5 },
	}
	T.eq(R.CastNearDeath(casts, 300, 0, 102).spell, "enigma_black_hole", "the later cast")
	T.eq(R.CastNearDeath(casts, 650, 0, 102).spell, "earthshaker_echo_slam", "outside Black Hole, inside Echo Slam")
	T.eq(R.CastNearDeath(casts, 300, 0, 110), nil, "too long after")
	T.eq(R.CastNearDeath(casts, 2000, 0, 102), nil, "too far")
end)

T.test("pack read: allies within 430 and 700, closest", function()
	local R = rules()
	local members = { { x = 0, y = 0 }, { x = 54, y = 0 }, { x = 400, y = 0 }, { x = 650, y = 0 }, { x = 2000, y = 0 } }
	local near, far, closest = R.Pack(members, 1)
	T.eq(near, 2, "two within 430")
	T.eq(far, 3, "three within 700")
	T.near(closest, 54, 1e-6, "closest 54")
	T.eq(select(3, R.Pack({ { x = 0, y = 0 } }, 1)), -1, "alone")
end)

T.test("defend waits: holds and their walks, not fights", function()
	local R = rules()
	T.ok(R.IsDefendWait("lane-defend", "hold", "attack-move"), "lane hold")
	T.ok(R.IsDefendWait("lane-defend", "walk", "move"), "lane walk (aims at spot + offset)")
	T.ok(not R.IsDefendWait("lane-defend", "heroes-at-building", "move"), "walk into heroes at the building")
	T.ok(R.IsDefendWait("lane-back", "outnumbered", "move"), "step back")
	T.ok(R.IsDefendWait("group-up", "hold", "attack-move"), "group-up hold")
	T.ok(not R.IsDefendWait("group-up", "enemy-in-reach", "attack"), "group-up fight")
	T.ok(R.IsDefendWait("group-up", "walk", "move"), "group-up direct walk (aims at point + offset)")
	T.ok(not R.IsDefendWait("group-up", "walk-around", "move"), "group-up walk around: a route point, not the spot")
	T.ok(R.IsDefendWait("lane-hold", "hold", "move"), "#303 lane hold (its spot adds StableOffset)")
	T.ok(not R.IsDefendWait("lane-fight", "heroes-at-building", "attack"), "lane fight")
	T.ok(not R.IsDefendWait("hg-wait", "lone-wave", "attack-move"), "hg-wait walks to the spot itself")
	T.ok(not R.IsDefendWait("ancient-heroes", "hold", "attack-move"), "heroes at the Ancient")
	T.ok(R.IsDefendWait("hg-spot", "rim", "attack-move"), "rim spot")
end)

-- bots/lib/systems/spread.lua: the team pass in the stub (four Radiant bots, or opts.count, hold one defend spot on the
-- mid lane).
local function spreadGame(opts)
	opts = opts or {}
	local Stub = T.stub
	Stub.reset({ team = TEAM_RADIANT, time = opts.time or 600 })
	if opts.unseen then
		_G.GetHeroLastSeenInfo = function()
			return { { location = Vector(5000, 5000, 0), time_since_seen = 10 } }
		end
	end
	local Spread = require(GetScriptDirectory() .. "/lib/systems/spread")
	local team = Stub.teams[TEAM_RADIANT]
	local spot = Vector(0, 0, 0)
	local bots = {}
	for i = 1, opts.count or 4 do
		local unit = team[i]
		unit._loc = Vector(0, -75 + (i - 1) * 50, 0)
		unit.GetActiveMode = function()
			return BOT_MODE_DEFEND_TOWER_MID
		end
		bots[i] = unit
	end
	local function hold(targets)
		for i, unit in ipairs(bots) do
			local target = targets and targets[i] or spot
			Spread.NoteDefendStep(unit, LANE_MID, "lane-defend", "hold", "attack-move", spot, target)
		end
	end
	local function printed(...)
		local words = { ... }
		local count = 0
		for _, line in ipairs(Stub.printed) do
			local all = true
			for _, word in ipairs(words) do
				if not string.find(line, word, 1, true) then
					all = false
				end
			end
			if all then
				count = count + 1
			end
		end
		return count
	end
	return { Stub = Stub, Spread = Spread, bots = bots, spot = spot, hold = hold, printed = printed }
end

T.test("spread pass: four bots holding one defend spot get slots 250 apart across the lane, then settle", function()
	local g = spreadGame()
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	-- The stub's mid lane runs along x (GetLocationAlongLane), so across the lane is y.
	local offsets = {}
	for i, unit in ipairs(g.bots) do
		local offset = g.Spread.DefendOffset(unit, T.stub.time)
		T.ok(offset ~= nil, "bot " .. i .. " has a slot")
		T.near(offset.x, 0, 1e-6, "nothing along the lane, bot " .. i)
		offsets[i] = offset
	end
	T.near(offsets[1].y, -375, 1e-6, "the bot at y=-75 takes the -y end")
	T.near(offsets[4].y, 375, 1e-6, "the bot at y=+75 takes the +y end")
	T.near(offsets[2].y - offsets[1].y, 250, 1e-6, "250 apart")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "n=4"), 4, "a slot line per bot")
	T.eq(g.printed("[SHy-SPREAD]", "pack", "wait=walk"), 4, "pack lines while they walk to the slots")
	-- They walk to their slots; 6s later the pack line reads settled and gap=250.
	local targets = {}
	for i, unit in ipairs(g.bots) do
		targets[i] = Vector(offsets[i].x, offsets[i].y, 0)
		unit._loc = targets[i]
	end
	T.stub.time = T.stub.time + 6
	g.hold(targets)
	g.Spread.Tick(g.bots[1])
	-- The two middle bots still have 3 allies within 700 and print, settled, 250 from the nearest; the two ends have only
	-- two allies within 700 now (500 and 750 away), so they no longer count as packed.
	T.eq(g.printed("[SHy-SPREAD]", "pack", "wait=settled", "gap=250", "allies430=2", "allies700=3"), 2, "middle bots")
	T.eq(g.printed("[SHy-SPREAD]", "pack", "wait=settled"), 2, "the ends print no pack line")
	-- A bot that stops holding (a fight step) drops its slot at once.
	g.Spread.NoteDefendStep(g.bots[1], LANE_MID, "lane-fight", "heroes-at-building", "attack", g.spot, nil)
	T.eq(g.Spread.DefendOffset(g.bots[1], T.stub.time), nil, "no slot in a fight")
end)

T.test("spread pass: hold-back against an unseen Earthshaker, released when he dies", function()
	local g = spreadGame({ unseen = true })
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback", "vs=earthshaker", "why=unseen", "dist=900"), 1, "hold-back line")
	local followers, slotted = 0, 0
	for _, unit in ipairs(g.bots) do
		local offset = g.Spread.DefendOffset(unit, T.stub.time)
		T.ok(offset ~= nil, "every bot has a spot")
		if offset.x < -800 then
			followers = followers + 1
			T.near(offset.x, -900, 1e-6, "900 behind the centre (Echo Slam 700 + 200)")
		else
			slotted = slotted + 1
		end
	end
	T.eq(followers, 1, "one follower")
	T.eq(slotted, 3, "three in slots")
	-- Earthshaker dies: the hold-back ends.
	_G.IsHeroAlive = function(pid)
		return pid ~= T.stub.PLAYER_IDS[TEAM_DIRE][4]
	end
	T.stub.time = T.stub.time + 1
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end", "vs=earthshaker", "why=dead"), 1, "released: dead")
end)

-- Gives the stub's pos 4 (Rubick, bot 4) one learned ally spell (target team friendly, unit target).
local function giveAllySpell(unit, name)
	T.stub.setSlots(unit, { { name = name, behavior = DOTA_ABILITY_BEHAVIOR_UNIT_TARGET } })
	local ability = unit:GetAbilityInSlot(0)
	ability.GetTargetTeam = function()
		return DOTA_UNIT_TARGET_TEAM_FRIENDLY
	end
	ability.GetLevel = function()
		return 1
	end
end

T.test("spread pass: the held support stays within its ally spell's reach (Frost Shield 800 vs Echo Slam)", function()
	local g = spreadGame({ unseen = true })
	giveAllySpell(g.bots[4], "lich_frost_shield")
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	-- 7.42 lich_frost_shield AbilityCastRange 800: Echo Slam's 900 is capped to 800 (still past 700 + 100).
	T.eq(
		g.printed(
			"[SHy-SPREAD]",
			"holdback ",
			"vs=earthshaker",
			"dist=800",
			"pos=4",
			"reach=800",
			"reachBy=lich_frost_shield",
			"covers=yes"
		),
		1,
		"held at the spell's reach"
	)
	local offset = g.Spread.DefendOffset(g.bots[4], T.stub.time)
	T.ok(offset ~= nil, "the follower has a spot")
	T.near(offset.x, -800, 1e-6, "800 behind the centre")
end)

T.test("spread pass: a short-reach support still stands outside the spell (Bloodlust 650 vs Echo Slam)", function()
	local g = spreadGame({ unseen = true })
	-- 7.42 ogre_magi_bloodlust AbilityCastRange 650 < Echo Slam 700 + 100: held at 800, covers=no.
	giveAllySpell(g.bots[4], "ogre_magi_bloodlust")
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback ", "dist=800", "reach=650", "reachBy=ogre_magi_bloodlust", "covers=no"),
		1,
		"held just outside"
	)
	T.near(g.Spread.DefendOffset(g.bots[4], T.stub.time).x, -800, 1e-6, "800 behind the centre")
	-- Earthshaker dies: the end line gives the distance it was sent back.
	_G.IsHeroAlive = function(pid)
		return pid ~= T.stub.PLAYER_IDS[TEAM_DIRE][4]
	end
	T.stub.time = T.stub.time + 1
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end", "why=dead", "dist=800"), 1, "end line with dist=")
end)

-- An enemy cast as the cast callback reports it (enemy_spell_tracker.lua listeners), Earthshaker in the fog.
local function earthshakerCast(Spread, spell)
	Spread.OnCast({
		spell = spell,
		team = TEAM_DIRE,
		heroName = "npc_dota_hero_earthshaker",
		caster = {
			CanBeSeen = function()
				return false
			end,
			GetLocation = function()
				return Vector(5000, 5000, 0)
			end,
		},
		location = Vector(0, 0, 0),
	})
end

T.test("spread pass: only Echo Slam ends the hold-back, and no new hold while it is on cooldown", function()
	local g = spreadGame({ unseen = true })
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback ", "vs=earthshaker", "ult=unknown"), 1, "held: Echo Slam not seen yet")
	-- Fissure (game 231 t=1566: Fatal Bonds) keeps the hold.
	T.stub.time = T.stub.time + 1
	earthshakerCast(g.Spread, "earthshaker_fissure")
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end"), 0, "another spell does not end it")
	-- Echo Slam in the fog ends it, and the end line names the spell.
	T.stub.time = T.stub.time + 1
	earthshakerCast(g.Spread, "earthshaker_echo_slam")
	T.eq(
		g.printed("[SHy-SPREAD]", "area-cast", "spell=earthshaker_echo_slam", "cd=105", "hold=on", "out=yes"),
		1,
		"area-cast line: the follower out"
	)
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback-end", "why=cast", "spell=earthshaker_echo_slam", "ult=cooldown"),
		1,
		"ended by Echo Slam"
	)
	-- Past the re-arm time but Echo Slam is down (105 * 0.75 = 78.75s, level not seen: the shortest cooldown).
	T.stub.time = T.stub.time + 20
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback ", "vs=earthshaker"), 1, "no new hold while on cooldown")
	-- Ready again: held again.
	T.stub.time = T.stub.time + 60
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback ", "vs=earthshaker", "ult=ready"), 1, "held again once it may be ready")
end)

-- Team positions for the stub bots: bot i is pos positions[i] (Fu.GetPosition, restored by the caller).
local function setPositions(g, positions)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local getPosition = Fu.GetPosition
	Fu.GetPosition = function(hero)
		for i, unit in ipairs(g.bots) do
			if unit == hero then
				return positions[i]
			end
		end
		return 1
	end
	return function()
		Fu.GetPosition = getPosition
	end
end

T.test("spread pass: at the Roshan pit only cores hitting: nobody is held back", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 3, 3 })
	local pit = Vector(-2000, 1500, 0)
	for _, unit in ipairs(g.bots) do
		unit._loc = Vector(pit.x, pit.y, 0)
		g.Spread.RoshanHold(unit, pit)
	end
	g.Spread.Tick(g.bots[1])
	restore()
	T.eq(g.printed("[SHy-SPREAD]", "holdback "), 0, "no pos 4 / 5 in the group: no hold-back")
end)

T.test("spread pass: at the Roshan pit one support waits at the rally point, the hitters get no slot", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 3, 4 })
	local pit = Vector(-2000, 1500, 0)
	for _, unit in ipairs(g.bots) do
		unit._loc = Vector(pit.x, pit.y, 0)
	end
	local function report()
		local spots = {}
		for i, unit in ipairs(g.bots) do
			spots[i] = g.Spread.RoshanHold(unit, pit)
		end
		return spots
	end
	local first = report()
	for i = 1, 4 do
		T.eq(first[i], nil, "no spot before the team pass, bot " .. i)
	end
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback ", "kind=roshan", "dist=900"), 1, "hold-back at the pit")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=roshan"), 0, "no side slots at Roshan")
	local spots = report()
	local followers = 0
	local fountain = Vector(-7000, -6500, 0) -- the stub's Radiant fountain (tests/stub_api.lua)
	for i = 1, 4 do
		if spots[i] ~= nil then
			followers = followers + 1
			local dx, dy = spots[i].x - pit.x, spots[i].y - pit.y
			T.near(math.sqrt(dx * dx + dy * dy), 900, 1e-6, "900 from the pit")
			T.ok((fountain.x - pit.x) * dx + (fountain.y - pit.y) * dy > 0, "toward our fountain")
		end
	end
	T.eq(followers, 1, "one follower outside the pit")
	T.ok(spots[4] ~= nil, "the follower is the pos 4")
	restore()
end)

T.test("spread pass: no hold-back before 6:00 or while Earthshaker is seen", function()
	local early = spreadGame({ unseen = true, time = 300 })
	early.hold()
	early.Spread.Tick(early.bots[1])
	T.eq(early.printed("[SHy-SPREAD]", "holdback"), 0, "5:00: none")
	local seen = spreadGame({ time = 600 })
	seen.hold()
	seen.Spread.Tick(seen.bots[1])
	T.eq(seen.printed("[SHy-SPREAD]", "holdback"), 0, "seen: none")
end)

T.test("spread pass: Io is not held back, the pos 4 is, and the skip prints once per hold (game 234)", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 4, 5 })
	-- The pos 4 is a ranged support (the stub's Tidehunter is melee and would go in with the group).
	g.bots[3]._name = "npc_dota_hero_lion"
	g.bots[4]._name = "npc_dota_hero_wisp"
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback-skip", "hero=wisp", "why=io", "next=lion", "vs=earthshaker"),
		1,
		"skip line names Io and the pos 4 picked instead"
	)
	T.eq(g.printed("[SHy-SPREAD]", "holdback hero=lion", "why=unseen"), 1, "the pos 4 is held back")
	T.eq(g.printed("[SHy-SPREAD]", "holdback hero=wisp"), 0, "Io is not")
	T.ok(g.Spread.DefendOffset(g.bots[3], T.stub.time).x < -800, "the pos 4 stands back")
	T.ok(g.Spread.DefendOffset(g.bots[4], T.stub.time).x > -800, "Io keeps a slot with the group")
	-- The hold runs on: no pick, no new skip line.
	for _ = 1, 3 do
		T.stub.time = T.stub.time + 1
		g.hold()
		g.Spread.Tick(g.bots[1])
	end
	restore()
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip"), 1, "one skip line for the hold")
end)

T.test("spread pass: a melee pos 5 (Largo) goes in with the group; no other support: nobody is held", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 3, 5 })
	g.bots[4]._name = "npc_dota_hero_largo"
	g.hold()
	g.Spread.Tick(g.bots[1])
	restore()
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback "), 0, "no hold-back (no core is held either)")
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip", "hero=largo", "why=melee", "next=-"), 1, "the skip line")
	T.ok(g.Spread.DefendOffset(g.bots[4], T.stub.time).x > -1, "Largo keeps a slot with the group")
end)

T.test("spread pass: at the Roshan pit a tethered pos 5 is the only support: no hold, the skip every 10s", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 3, 5 })
	-- Rubick with a stolen Tether.
	g.bots[4].HasModifier = function(_, name)
		return name == "modifier_wisp_tether"
	end
	local pit = Vector(-2000, 1500, 0)
	local function tick()
		for _, unit in ipairs(g.bots) do
			unit._loc = Vector(pit.x, pit.y, 0)
			g.Spread.RoshanHold(unit, pit)
		end
		g.Spread.Tick(g.bots[1])
		T.stub.time = T.stub.time + 1
	end
	for _ = 1, 3 do
		tick()
	end
	T.eq(g.printed("[SHy-SPREAD]", "holdback "), 0, "no hold-back")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback-skip", "hero=rubick", "why=tether", "next=-", "kind=roshan"),
		1,
		"one skip line in 3s"
	)
	T.stub.time = T.stub.time + 8
	tick()
	restore()
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip"), 2, "again after 10s")
end)

T.test("spread pass: slots past the lane's edge step back and in, not onto a neighbour; the lines say so", function()
	local g = spreadGame()
	-- A lane 600 wide (|y| > 300 not walkable): the end slots of four (+-375) cannot stand there. The old fallback halved
	-- them to +-187, 62 from the +-125 slots.
	_G.IsLocationPassable = function(location)
		return math.abs(location.y) <= 300
	end
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "shrink=half-step", "back=250", "clear=257"), 2, "the two ends")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "shrink=no", "back=0"), 2, "the two middle slots stay")
	local offsets = {}
	for i, unit in ipairs(g.bots) do
		offsets[i] = g.Spread.DefendOffset(unit, T.stub.time)
	end
	T.near(offsets[1].x, -250, 1e-6, "k=1 a step back")
	T.near(offsets[1].y, -187.5, 1e-6, "k=1 half in")
	T.near(offsets[4].y, 187.5, 1e-6, "k=4 half in")
	-- They stand on their slots: settled, with off=0, the nearest settled bot 250 away.
	local targets = {}
	for i, unit in ipairs(g.bots) do
		targets[i] = Vector(offsets[i].x, offsets[i].y, 0)
		unit._loc = targets[i]
	end
	T.stub.time = T.stub.time + 6
	g.hold(targets)
	g.Spread.Tick(g.bots[1])
	T.ok(g.printed("[SHy-SPREAD]", "pack", "wait=settled", "gap=250", "off=0") >= 1, "settled 250 apart, off=0")
	T.eq(g.printed("[SHy-SPREAD]", "pack", "wait=settled", "gap=62"), 0, "no stack")
end)

-- Puts every bot on its slot's spot plus jitter[i] ({ dx, dy }), runs passes more team passes, and checks that each bot
-- keeps its slot and that no slot line prints again (a moved slot must not swap two bots on arrival).
local function keepsSlots(g, jitter, passes, label)
	local before = {}
	for i, unit in ipairs(g.bots) do
		before[i] = g.Spread.DefendOffset(unit, T.stub.time)
		local j = jitter[i] or { 0, 0 }
		unit._loc = Vector(before[i].x + j[1], before[i].y + j[2], 0)
	end
	local lines = g.printed("[SHy-SPREAD]", "slot kind=defend")
	for _ = 1, passes do
		T.stub.time = T.stub.time + 1
		local targets = {}
		for i = 1, #g.bots do
			targets[i] = Vector(before[i].x, before[i].y, 0)
		end
		g.hold(targets)
		g.Spread.Tick(g.bots[1])
	end
	for i, unit in ipairs(g.bots) do
		local now = g.Spread.DefendOffset(unit, T.stub.time)
		T.near(now.x, before[i].x, 1e-6, label .. ": bot " .. i .. " keeps its slot (x)")
		T.near(now.y, before[i].y, 1e-6, label .. ": bot " .. i .. " keeps its slot (y)")
	end
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend"), lines, label .. ": no slot line after arrival")
end

T.test("spread pass: a slot moved past a neighbour's does not swap the two bots when they arrive", function()
	local g = spreadGame()
	-- +y of the lane is not walkable: k=3 (+125) goes past the other end (-625), k=4 (+375) finds no free spot (centre).
	-- Ranked by where they stand, the k=3 bot would take k=1 on the next pass and every bot would move again.
	_G.IsLocationPassable = function(location)
		return location.y <= 0
	end
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "k=3", "shrink=other-end"), 1, "k=3 past the other end")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "k=4", "shrink=centre"), 1, "k=4: no free spot")
	keepsSlots(g, { { 0, 3 }, { 0, 3 }, { 0, 3 }, { 0, 3 } }, 4, "other-end")
end)

T.test("spread pass: an end slot halved onto the next one's lateral keeps its rank (five at a tower)", function()
	local g = spreadGame({ count = 5 })
	-- The tower on the spot (radius 150) in a lane 800 wide: k=1 and k=5 go half in and a step back, to the lateral of
	-- k=2 / k=4 (-250, +250); k=3 steps back. A bot a unit nearer the middle than its neighbour would swap without the
	-- rank by the slot before the move.
	_G.IsLocationPassable = function(location)
		return math.abs(location.y) <= 400 and location.x * location.x + location.y * location.y >= 150 * 150
	end
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "n=5", "shrink=half-step"), 2, "the two ends")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "k=3", "shrink=step"), 1, "the middle steps back")
	keepsSlots(g, { { 0, 1 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, -1 } }, 4, "half-step")
end)

T.test(
	"spread pass: the hold-back ends why=left 3s after its follower leaves the wait; minToSpot= on the end",
	function()
		local g = spreadGame({ unseen = true })
		local restore = setPositions(g, { 1, 2, 3, 4 })
		g.hold()
		g.Spread.Tick(g.bots[1])
		T.eq(g.printed("[SHy-SPREAD]", "holdback hero=rubick", "why=unseen"), 1, "the pos 4 is held back")
		-- Rubick walks to his spot, 900 behind the centre.
		local spot = g.Spread.DefendOffset(g.bots[4], T.stub.time)
		g.bots[4]._loc = Vector(spot.x, spot.y, 0)
		T.stub.time = T.stub.time + 1
		g.hold()
		g.Spread.Tick(g.bots[1])
		-- He hits creeps (a step that is not a wait) while the other three keep holding.
		local function tick()
			T.stub.time = T.stub.time + 1
			for i = 1, 3 do
				g.Spread.NoteDefendStep(g.bots[i], LANE_MID, "lane-defend", "hold", "attack-move", g.spot, g.spot)
			end
			g.Spread.NoteDefendStep(g.bots[4], LANE_MID, "lane-creep", "creeps-near", "attack", g.spot, nil)
			g.Spread.Tick(g.bots[1])
		end
		for _ = 1, 3 do
			tick()
		end
		T.eq(g.printed("[SHy-SPREAD]", "holdback-end"), 0, "out for 2s: still held")
		tick()
		restore()
		T.eq(
			g.printed(
				"[SHy-SPREAD]",
				"holdback-end",
				"hero=rubick",
				"why=left",
				"maxBack=900",
				"minToSpot=0",
				"group=0"
			),
			1,
			"ended why=left; he had stood at his spot"
		)
	end
)

-- The formation switch (maintainer 2026-12-23 on #517: "track it first and let's run a few games with same lineup to
-- compare between formations").
T.test("formation: Customize.Spread_Formation names line, rows or off; unset or unknown is line", function()
	local R = rules()
	T.eq(select(1, R.Formation(nil)), "line", "unset: line")
	T.eq(select(2, R.Formation(nil)), "default", "unset: default")
	T.eq(select(1, R.Formation("rows")), "rows", "rows")
	T.eq(select(2, R.Formation("rows")), "customize", "set: customize")
	T.eq(select(1, R.Formation("Off")), "off", "any case")
	T.eq(select(1, R.Formation("diamond")), "line", "unknown: line")
	T.eq(select(2, R.Formation("diamond")), "default", "unknown: default")
	T.eq(select(1, R.Formation(2)), "line", "not a name: line")
	T.ok(R.FrontRow(1, false), "a ranged core in front")
	T.ok(R.FrontRow(5, true), "a melee support in front")
	T.ok(not R.FrontRow(4, false), "a ranged pos 4 behind")
	T.ok(R.FrontRow(nil, false), "no position known: in front")
end)

-- The nearest front-row lateral to a back-row slot's lateral.
local function nearestFront(slots, lateral)
	local best = nil
	for _, slot in pairs(slots) do
		if slot.row == "front" then
			local d = math.abs(slot.lateral - lateral)
			if best == nil or d < best then
				best = d
			end
		end
	end
	return best
end

T.test("rows: cores and melee in front at the spot 350 apart, ranged supports 450 behind between them", function()
	local R = rules()
	-- Axis +x toward the enemy, across the lane is +y. Three front, two back (row sizes of odd difference: centred).
	local members = {
		{ id = 1, x = 0, y = -200, front = true },
		{ id = 2, x = 0, y = 0, front = true },
		{ id = 3, x = 0, y = 200, front = true },
		{ id = 4, x = 0, y = -100, front = false },
		{ id = 5, x = 0, y = 100, front = false },
	}
	local slots = R.AssignRows(members, 0, 0, 1, 0)
	T.near(slots[1].lateral, -350, 1e-6, "front k=1")
	T.near(slots[2].lateral, 0, 1e-6, "front k=2 on the spot")
	T.near(slots[3].lateral, 350, 1e-6, "front k=3")
	T.eq(slots[1].row, "front", "row front")
	T.eq(slots[3].n, 3, "n within the row")
	T.eq(slots[4].row, "back", "row back")
	T.near(slots[4].lateral, -175, 1e-6, "back k=1 between the front slots")
	T.near(slots[5].lateral, 175, 1e-6, "back k=2 between the front slots")
	for id = 1, 5 do
		local slot = slots[id]
		-- Along the axis: 0 in front, -450 behind; never toward the enemy.
		T.ok(slot.dx * 1 + slot.dy * 0 <= 1e-6, "no slot nearer the enemy, bot " .. id)
		if slot.row == "back" then
			T.near(slot.dx, -450, 1e-6, "450 behind the spot")
			T.near(nearestFront(slots, slot.lateral), 175, 1e-6, "half a gap from the nearest front slot")
		else
			T.near(slot.dx, 0, 1e-6, "front at the spot")
		end
	end
	-- Two and two (same parity): the back row moves half a gap across, so it does not stand behind a front slot.
	local even = R.AssignRows({
		{ id = 1, x = 0, y = -100, front = true },
		{ id = 2, x = 0, y = 100, front = true },
		{ id = 3, x = 0, y = -50, front = false },
		{ id = 4, x = 0, y = 50, front = false },
	}, 0, 0, 1, 0)
	for id = 3, 4 do
		T.near(nearestFront(even, even[id].lateral), 175, 1e-6, "2+2: back slot " .. id .. " between the front ones")
		T.near(even[id].dx, -450, 1e-6, "2+2: behind")
	end
	-- One front, one back: the back stands half a gap to the side.
	local pair =
		R.AssignRows({ { id = 1, x = 0, y = 0, front = true }, { id = 2, x = 0, y = 0, front = false } }, 0, 0, 1, 0)
	T.near(pair[2].lateral - pair[1].lateral, 175, 1e-6, "1+1: half a gap across")
	-- A diagonal axis: the back row is 450 behind along it.
	local ax, ay = R.Axis(0, 0, 1000, 1000)
	local diag =
		R.AssignRows({ { id = 1, x = 0, y = 0, front = true }, { id = 2, x = 0, y = 0, front = false } }, 0, 0, ax, ay)
	T.near(diag[2].dx * ax + diag[2].dy * ay, -450, 1e-6, "diagonal: 450 behind along the axis")
end)

T.test("rows: with one row empty everybody stands in one line at the spot, 350 apart", function()
	local R = rules()
	local cores = R.AssignRows({
		{ id = 1, x = 0, y = -10, front = true },
		{ id = 2, x = 0, y = 0, front = true },
		{ id = 3, x = 0, y = 10, front = true },
	}, 0, 0, 1, 0)
	for id = 1, 3 do
		T.eq(cores[id].row, "line", "cores only: one line")
		T.near(cores[id].dx, 0, 1e-6, "at the spot")
	end
	T.near(cores[3].lateral - cores[2].lateral, 350, 1e-6, "350 apart")
	local supports = R.AssignRows(
		{ { id = 4, x = 0, y = -10, front = false }, { id = 5, x = 0, y = 10, front = false } },
		0,
		0,
		1,
		0
	)
	T.eq(supports[4].row, "line", "supports only: one line")
	T.near(supports[4].dx, 0, 1e-6, "supports only: at the spot, not behind")
	T.near(supports[5].lateral, 175, 1e-6, "supports only: 350 apart, centred")
	T.near(R.MeanSpread({}), 0, 1e-6, "no points: 0")
	T.near(R.MeanSpread({ { x = 0, y = 0 } }), 0, 1e-6, "one point: 0")
	T.near(R.MeanSpread({ { x = 0, y = 0 }, { x = 300, y = 400 } }), 500, 1e-6, "two points: their distance")
end)

-- An Enigma Black Hole on (10, 0), where the stub's four bots hold.
local function blackHole(Spread)
	Spread.OnCast({
		spell = "enigma_black_hole",
		team = TEAM_DIRE,
		heroName = "npc_dota_hero_enigma",
		caster = {
			CanBeSeen = function()
				return false
			end,
			GetLocation = function()
				return Vector(600, 0, 0)
			end,
		},
		location = Vector(10, 0, 0),
	})
end

T.test(
	"spread pass: formation=rows puts the ranged pos 5 450 behind, the cores and the melee pos 4 in front",
	function()
		local g = spreadGame()
		g.Spread.Formation = "rows"
		-- Juggernaut pos 1, Lina pos 2, Tidehunter pos 4 (melee: front), Rubick pos 5 (ranged: back).
		local restore = setPositions(g, { 1, 2, 4, 5 })
		g.hold()
		g.Spread.Tick(g.bots[1])
		restore()
		T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
		T.eq(g.printed("[SHy-SPREAD]", "formation=rows"), 5, "the start line and four pack lines name it")
		-- Three front (-350, 0, 350 across), one back: half a gap across (175) and 450 behind (the stub lane runs along x).
		local offsets = {}
		for i, unit in ipairs(g.bots) do
			offsets[i] = g.Spread.DefendOffset(unit, T.stub.time)
			T.ok(offsets[i] ~= nil, "bot " .. i .. " has a slot")
			T.ok(offsets[i].x <= 1e-6, "never nearer the enemy, bot " .. i)
		end
		T.near(offsets[1].y, -350, 1e-6, "Juggernaut front left")
		T.near(offsets[2].y, 0, 1e-6, "Lina front centre")
		T.near(offsets[3].y, 350, 1e-6, "Tidehunter (melee) front right")
		T.near(offsets[4].x, -450, 1e-6, "Rubick 450 behind")
		T.near(offsets[4].y, 175, 1e-6, "Rubick between the front slots")
		T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "row=front"), 3, "three front slot lines")
		T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "row=back"), 1, "one back slot line")
		-- A Black Hole on the group: the comparison fields.
		blackHole(g.Spread)
		T.eq(
			g.printed(
				"[SHy-SPREAD]",
				"area-cast",
				"caught=4",
				"formation=rows",
				"slotted=4",
				"caughtSpread=83",
				"near=4"
			),
			1,
			"area-cast: four caught, all slotted, 83 apart on average (they had not walked yet)"
		)
	end
)

T.test("spread pass: formation=off gives no slots; the start line and the area-cast line say off", function()
	local g = spreadGame()
	g.Spread.Formation = "off"
	g.Spread.FormationSource = "customize"
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "formation=off", "source=customize"), 1, "the start line")
	for i, unit in ipairs(g.bots) do
		T.eq(g.Spread.DefendOffset(unit, T.stub.time), nil, "no slot, bot " .. i)
	end
	T.eq(g.printed("[SHy-SPREAD]", "slot kind="), 0, "no slot line")
	-- The start line prints once.
	T.stub.time = T.stub.time + 1
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "source="), 1, "the start line prints once")
	blackHole(g.Spread)
	T.eq(g.printed("[SHy-SPREAD]", "area-cast", "caught=4", "formation=off", "slotted=0", "near=4"), 1, "area-cast")
end)

T.test("spread pass: unset Customize reads line (default); a set one is read at load", function()
	local g = spreadGame()
	T.eq(g.Spread.Formation, "line", "the shipped default")
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "formation=line", "source=default"), 1, "the start line")
	T.eq(g.printed("[SHy-SPREAD]", "slot kind=defend", "row=line"), 4, "line slots say row=line")
	T.stub.reset({ team = TEAM_RADIANT, time = 600 })
	local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	local saved = CustomLoader.Spread_Formation
	CustomLoader.Spread_Formation = "rows"
	local Spread = require(GetScriptDirectory() .. "/lib/systems/spread")
	CustomLoader.Spread_Formation = saved
	T.eq(Spread.Formation, "rows", "read from Customize")
	T.eq(Spread.FormationSource, "customize", "source=customize")
end)
