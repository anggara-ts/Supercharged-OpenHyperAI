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

T.test("hold-back: the follower is pos 5, then pos 4, else the slowest", function()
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
		2,
		"the slowest"
	)
	T.eq(R.PickFollower({}), nil, "nobody")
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
	-- Released: seen casting, a fight, dead, or 10s with no threat.
	local _, e1, w1 = R.HoldStep(kept, with({ now = 606, castSeenAt = 606 }))
	T.eq(e1 .. ":" .. w1, "end:seen-cast", "the caster seen casting")
	local _, e2, w2 = R.HoldStep(kept, with({ now = 606, fight = true }))
	T.eq(e2 .. ":" .. w2, "end:fight", "a fight starts")
	local _, e3, w3 = R.HoldStep(kept, with({ now = 606, vsAlive = false }))
	T.eq(e3 .. ":" .. w3, "end:dead", "the caster died")
	local _, e4 = R.HoldStep(kept, with({ now = 614, threat = NONE }))
	T.eq(e4, nil, "9s with no threat: still held")
	local _, e5, w5 = R.HoldStep(kept, with({ now = 615, threat = NONE }))
	T.eq(e5 .. ":" .. w5, "end:quiet", "10s with no threat")
	local _, e6 = R.HoldStep(kept, with({ now = 606, castSeenAt = 590 }))
	T.eq(e6, nil, "a cast seen before the hold started does not release it")
end)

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
	T.ok(not R.IsDefendWait("lane-fight", "heroes-at-building", "attack"), "lane fight")
	T.ok(not R.IsDefendWait("hg-wait", "lone-wave", "attack-move"), "hg-wait walks to the spot itself")
	T.ok(not R.IsDefendWait("ancient-heroes", "hold", "attack-move"), "heroes at the Ancient")
	T.ok(R.IsDefendWait("hg-spot", "rim", "attack-move"), "rim spot")
end)
