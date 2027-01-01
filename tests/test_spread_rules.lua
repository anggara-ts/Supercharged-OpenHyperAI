-- bots/lib/systems/spread_rules.lua and spread.lua: the hold-back against big area spells, the death tag (#517).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/spread_rules")
end

T.test("axis: the unit vector along the lane toward the enemy", function()
	local R = rules()
	local ax, ay = R.Axis(0, 0, 1000, 1000)
	T.near(ax, math.sqrt(0.5), 1e-6, "axis x")
	T.near(ay, math.sqrt(0.5), 1e-6, "axis y")
	T.eq(R.Axis(5, 5, 5, 5), nil, "the same point: none")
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
	-- Game 252 t=1160: Earthshaker in sight 3500 away with Echo Slam ready; it caught all five 7 s after the quiet end.
	local seen = R.HoldStep(hold, with({ now = 700, threat = NONE, casterNear = true }))
	T.eq(seen and seen.lastThreat, 700, "in sight near the group: still a threat")
	T.eq(select(2, R.HoldStep(seen, with({ now = 709, threat = NONE }))), nil, "9 s after he left: held")
	T.eq(select(3, R.HoldStep(seen, with({ now = 710, threat = NONE }))), "quiet", "10 s after he left: ends")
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

T.test("hold-back: a support far from the group is not picked; the far one is named (game 243 review)", function()
	local R = rules()
	T.eq(R.FOLLOWER_NEAR, 1200, "1200 from the group's centre")
	T.eq(R.FollowerSkip({ name = "npc_dota_hero_techies", pos = 4, toGroup = 3757 }), "far", "t=3741: 3757 away")
	T.eq(R.FollowerSkip({ name = "npc_dota_hero_techies", pos = 4, toGroup = 1200 }), nil, "1200: fits")
	T.eq(R.FollowerSkip({ name = "npc_dota_hero_techies", pos = 4 }), nil, "not measured: fits")
	T.eq(R.FollowerSkip({ name = "npc_dota_hero_puck", pos = 2, toGroup = 5000 }), "core", "a far core reads core")
	-- Game 243's draft: Io pos 5 (io), Techies pos 4 far, Puck and Primal Beast cores. Nobody; Io is the skipped one and
	-- the far Techies is the third value, for its own skip line.
	local id, skipped, far = R.PickFollower({
		{ id = 1, pos = 2, speed = 300, skip = "core" },
		{ id = 2, pos = 1, speed = 310, skip = "core" },
		{ id = 3, pos = 4, speed = 330, skip = "far" },
		{ id = 4, pos = 5, speed = 320, skip = "io" },
	})
	T.eq(id, nil, "nobody held")
	T.eq(skipped.id, 4, "Io is the skipped one, as before")
	T.ok(far ~= nil and far.id == 3, "the far Techies is named")
	-- Techies the top candidate: the skipped one is him, no third value (one line, not two).
	id, skipped, far = R.PickFollower({
		{ id = 1, pos = 2, speed = 300, skip = "core" },
		{ id = 3, pos = 4, speed = 330, skip = "far" },
	})
	T.eq(id, nil, "nobody held")
	T.eq(skipped.skip, "far", "why=far")
	T.eq(far, nil, "no second line")
	-- A far pos 5 and a near pos 4: the pos 4 is held, the far pos 5 is the skipped one.
	id, skipped, far = R.PickFollower({
		{ id = 3, pos = 4, speed = 330 },
		{ id = 4, pos = 5, speed = 320, skip = "far" },
	})
	T.eq(id, 3, "the near pos 4")
	T.eq(skipped.id, 4, "the far pos 5 skipped")
	T.eq(far, nil, "named once")
	-- A far pos 4 behind a near pos 5: not worth a line (the pos 5 would be picked anyway).
	id, skipped, far = R.PickFollower({
		{ id = 3, pos = 4, speed = 330, skip = "far" },
		{ id = 4, pos = 5, speed = 320 },
	})
	T.eq(id, 4, "the pos 5")
	T.eq(skipped, nil, "nothing skipped that mattered")
	T.eq(far, nil, "no far line")
end)

T.test("hold-back: ends why=joined at once when its follower walks into a fight (game 243 t=2757)", function()
	local R = rules()
	local threat = { vs = "earthshaker", spell = "earthshaker_echo_slam", radius = 700 }
	local s = { now = 2756, gameTime = 2756, rearmAt = -1, threat = threat, groupN = 3, follower = 9, vsAlive = true }
	local hold = R.HoldStep(nil, s)
	T.ok(hold ~= nil, "started")
	s.now, s.followerJoined, s.followerOut = 2757, true, true
	local _, event, why = R.HoldStep(hold, s)
	T.eq(event .. ":" .. tostring(why), "end:joined", "ended at once, not 3s later (why=left)")
	s.fight = true
	local _, fightEvent, fightWhy = R.HoldStep(hold, s)
	T.eq(fightEvent .. ":" .. tostring(fightWhy), "end:fight", "a fight at the group is read first")
	-- The defend steps that walk into a fight, and those that do not.
	T.ok(R.IsDefendFight("hg-fight", "base-assigned", "move", false), "hg-fight, the leash's walk back (t=2757)")
	T.ok(R.IsDefendFight("hg-fight", "base-assigned", "attack-move", false), "hg-fight attack-move")
	T.ok(R.IsDefendFight("lane-fight", "heroes-at-building", "attack", true), "the fight at the building")
	T.ok(R.IsDefendFight("lane-defend", "heroes-at-building", "move", false), "the walk to heroes at the building")
	T.ok(R.IsDefendFight("ancient-heroes", "fight", "attack", true), "an attack on a hero at the Ancient")
	T.ok(R.IsDefendFight("group-up", "enemy-in-reach", "attack", true), "the group-up fight")
	T.ok(not R.IsDefendFight("lane-creep", "creeps-near", "attack", false), "a creep hit: not a fight")
	T.ok(not R.IsDefendFight("hg-wave", "base-assigned", "attack", false), "the wave at the rim: not a fight")
	T.ok(not R.IsDefendFight("ancient-hit", "base-rim", "attack-move", false), "the Ancient being hit: not one")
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

T.test("spread pass: four bots holding one defend spot get no slots (the formation is dropped); pack lines", function()
	local g = spreadGame()
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	-- Maintainer 2026-12-24 on #518: no line / rows formation; with no hold-back each bot keeps its mode's own offset.
	for i, unit in ipairs(g.bots) do
		T.eq(g.Spread.DefendOffset(unit, T.stub.time), nil, "no slot, bot " .. i)
	end
	T.eq(g.printed("[SHy-SPREAD]", "slot kind="), 0, "no slot line")
	-- All four stand within 150 of each other: three allies within 430 and 700 each.
	T.eq(g.printed("[SHy-SPREAD]", "pack", "allies430=3", "allies700=3", "spot=defend", "slot=-"), 4, "pack lines")
	-- The pack line prints at most every 5s per bot.
	T.stub.time = T.stub.time + 1
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "pack"), 4, "no new pack line 1s later")
	-- A bot that stops holding (a fight step) leaves its wait at once.
	g.Spread.NoteDefendStep(g.bots[1], LANE_MID, "lane-fight", "heroes-at-building", "attack", g.spot, nil)
	T.eq(g.Spread.State(GetTeam()).waits[g.bots[1]:GetPlayerID()], nil, "no wait in a fight")
end)

T.test("spread pass: hold-back against an unseen Earthshaker, released when he dies", function()
	local g = spreadGame({ unseen = true })
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback", "vs=earthshaker", "why=unseen", "dist=900"), 1, "hold-back line")
	local followers, without = 0, 0
	for _, unit in ipairs(g.bots) do
		local offset = g.Spread.DefendOffset(unit, T.stub.time)
		if offset ~= nil then
			followers = followers + 1
			T.near(offset.x, -900, 1e-6, "900 behind the centre (Echo Slam 700 + 200)")
		else
			without = without + 1
		end
	end
	T.eq(followers, 1, "one follower")
	T.eq(without, 3, "the others get no spot (no formation)")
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
	-- The stub bots stand still in the group: the follower never reached its spot 900 back (settled=no), the hold 2s old.
	T.eq(
		g.printed("[SHy-SPREAD]", "area-cast", "hold=on", "settled=no", "holdAge=2.0 ", "fromCast="),
		1,
		"area-cast line: not settled yet, the hold's age"
	)
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback-end", "why=cast", "spell=earthshaker_echo_slam", "ult=cooldown"),
		1,
		"ended by Echo Slam"
	)
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end", "why=cast", "short="), 1, "end line with short=")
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
	T.eq(g.Spread.DefendOffset(g.bots[4], T.stub.time), nil, "Io stays with the group (no spot)")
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
	T.eq(g.Spread.DefendOffset(g.bots[4], T.stub.time), nil, "Largo stays with the group (no spot)")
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

T.test("spread pass: a support far from the group is not held back until it comes near (game 243 t=3741)", function()
	local g = spreadGame({ unseen = true })
	-- Game 243's draft: Io pos 5, a ranged pos 4 (the stub's Lion), two cores. The pos 4 walks in, 3757 away.
	local restore = setPositions(g, { 1, 2, 4, 5 })
	g.bots[3]._name = "npc_dota_hero_lion"
	g.bots[4]._name = "npc_dota_hero_wisp"
	g.bots[3]._loc = Vector(-3757, 0, 0)
	g.hold()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback "), 0, "no hold-back while the only support that fits is far")
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip", "hero=wisp", "why=io", "next=-"), 1, "Io's skip line, as before")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback-skip", "hero=lion", "why=far", "next=-", "kind=defend", "dist=3757"),
		1,
		"the far pos 4 gets its own skip line"
	)
	T.eq(g.Spread.DefendOffset(g.bots[3], T.stub.time), nil, "no spot for him")
	-- He comes within 1200: the next pass holds him back, and the start line gives how far he stood.
	T.stub.time = T.stub.time + 1
	g.bots[3]._loc = Vector(-1000, 0, 0)
	g.hold()
	g.Spread.Tick(g.bots[1])
	restore()
	T.eq(g.printed("[SHy-SPREAD]", "holdback hero=lion", "why=unseen", "toGroup=1000"), 1, "held once near")
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip", "hero=wisp", "why=io", "next=lion"), 1, "the start's skip line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback-skip", "why=far"), 1, "no new far line")
	T.ok(g.Spread.DefendOffset(g.bots[3], T.stub.time) ~= nil, "he gets his spot")
end)

T.test("spread pass: the hold-back ends why=joined on the pass after its follower walks into a fight", function()
	for _, case in ipairs({ "hg-fight", "attack-mode" }) do
		local g = spreadGame({ unseen = true })
		local restore = setPositions(g, { 1, 2, 3, 4 })
		g.hold()
		g.Spread.Tick(g.bots[1])
		T.eq(g.printed("[SHy-SPREAD]", "holdback hero=rubick", "why=unseen"), 1, case .. ": the pos 4 is held back")
		T.stub.time = T.stub.time + 1
		if case == "hg-fight" then
			-- Game 243 t=2757: the leash's walk back to the rim (step=hg-fight why=leash-back order=move).
			for i = 1, 3 do
				g.Spread.NoteDefendStep(g.bots[i], LANE_MID, "lane-defend", "hold", "attack-move", g.spot, g.spot)
			end
			g.Spread.NoteDefendStep(g.bots[4], LANE_MID, "hg-fight", "base-assigned", "move", g.spot, g.spot)
		else
			-- Still in its wait, but the attack mode took it.
			g.bots[4].GetActiveMode = function()
				return BOT_MODE_ATTACK
			end
			g.hold()
		end
		g.Spread.Tick(g.bots[1])
		restore()
		T.eq(g.printed("[SHy-SPREAD]", "error"), 0, case .. ": no error line")
		T.eq(
			g.printed("[SHy-SPREAD]", "holdback-end", "hero=rubick", "why=joined", "held=1", "joinStep=" .. case),
			1,
			case .. ": ended on the next pass (not 3s later), naming the step"
		)
		T.eq(g.Spread.DefendOffset(g.bots[4], T.stub.time), nil, case .. ": no spot after the end")
	end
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

T.test("mean spread: the mean distance over every pair of points (area-cast caughtSpread=)", function()
	local R = rules()
	T.near(R.MeanSpread({}), 0, 1e-6, "no points: 0")
	T.near(R.MeanSpread({ { x = 0, y = 0 } }), 0, 1e-6, "one point: 0")
	T.near(R.MeanSpread({ { x = 0, y = 0 }, { x = 300, y = 400 } }), 500, 1e-6, "two points: their distance")
end)

T.test("spread pass: an area cast on the group prints caught=, caughtSpread= and near=, no formation field", function()
	local g = spreadGame()
	g.hold()
	g.Spread.Tick(g.bots[1])
	blackHole(g.Spread)
	-- The four bots stand at y = -75, -25, 25 and 75: the mean of the six pair distances is 500 / 6 = 83.
	T.eq(
		g.printed("[SHy-SPREAD]", "area-cast", "spell=enigma_black_hole", "caught=4", "caughtSpread=83", "near=4"),
		1,
		"area-cast line"
	)
	T.eq(g.printed("[SHy-SPREAD]", "formation="), 0, "no formation start line or field (2026-12-24 decision)")
	T.eq(g.printed("[SHy-SPREAD]", "slotted="), 0, "no slotted= field")
end)

-- #518 push (maintainer 2026-12-27: "#518 also cover push"). The pure rules first.
T.test("push hold-back rules: group size, centre, wait range, cast reach (#518)", function()
	local R = rules()
	T.eq(R.MinGroup("push"), 4, "a push needs 4")
	T.eq(R.MinGroup("defend"), 3, "a defend wait needs 3")
	T.eq(R.MinGroup(nil), 3, "no kind: 3")
	-- Maintainer 2026-12-28: from 2800 (Blink 1200 + Echo Slam 700 + 900), about 3200 if under 80% of the push casts read
	-- settled=yes. Headless 345-349: 3 of 9, so 3200. Game 271: the pushers 3010 from the T2 five seconds before the slam.
	T.eq(R.PUSH_START, 1200 + 700 + 900 + 400, "blink_range + echo_slam_damage_range + HOLD_MAX, 400 earlier")
	T.ok(R.PushWait(1500, false), "a pusher 1500 from the building reports")
	T.ok(R.PushWait(2700, false), "2700 away: a pusher walking up reports")
	T.ok(R.PushWait(3010, false), "game 271's 3010: reports since 3200")
	T.ok(not R.PushWait(3300, false), "3300 away: not yet")
	T.ok(R.PushWait(4300, true), "the follower behind the last pusher still reports")
	T.ok(not R.PushWait(4500, true), "past 3200 + 900 + 300: not even the follower")
	T.ok(not R.PushWait(nil, true), "no distance: no wait")
	-- The group: pushers within 1600 of the leading one (the follower always).
	local span = R.PushSpan(
		{ { id = 1, d = 600 }, { id = 2, d = 2100 }, { id = 3, d = 2300 }, { id = 4, d = 700 }, { id = 5, d = 3600 } },
		5
	)
	local keptIds = {}
	for _, point in ipairs(span) do
		keptIds[#keptIds + 1] = point.id
	end
	T.eq(table.concat(keptIds, ","), "1,2,4,5", "2300 is 1700 behind the lead: not with the group; the follower kept")
	T.eq(select(2, R.PushSpan({ { id = 5, d = 900 } }, 5)), nil, "only the follower: no lead")
	-- The last pusher along the lane (+x toward the enemy), as an offset from the centre; the follower left out.
	local line = {
		{ id = 1, x = 1100, y = 0 },
		{ id = 2, x = 900, y = 0 },
		{ id = 3, x = 600, y = 0 },
		{ id = 5, x = 0, y = 0 },
	}
	T.near(R.PushRear(line, 5, 866, 0, 1, 0), -266, 1e-6, "the last pusher 266 behind the centre")
	T.eq(R.PushRear({ { id = 1, x = 1000, y = 0 } }, 5, 1000, 0, 1, 0), 0, "packed: the centre")
	local points = { { id = 1, x = 0, y = 0 }, { id = 2, x = 100, y = 0 }, { id = 3, x = -900, y = 0 } }
	local cx, cy = R.PushCentre(points, 3)
	T.near(cx, 50, 1e-6, "the follower is left out of the centre")
	T.near(cy, 0, 1e-6)
	T.eq(R.PushCentre({ { id = 3, x = 0, y = 0 } }, 3), nil, "nobody left: nil")
	-- Game 257 t=1835: three Dire bots in push mode, Naga and Invoker farming beside them.
	T.eq(R.PushSize(3, { { x = 200, y = 0 }, { x = 0, y = 650 }, { x = 3000, y = 0 } }, 0, 0), 5, "two heroes beside")
	T.eq(R.PushSize(3, {}, 0, 0), 3, "three pushers alone")
	-- Cast reach: the longest ally spell, or the longest unit / point spell of any target team.
	local spells = {
		{ name = "lion_impale", team = 2, behavior = 16, range = 650 },
		{ name = "lion_voodoo", team = 2, behavior = 8, range = 575 },
		{ name = "lion_passive", team = 2, behavior = 2 + 8, range = 2000 },
	}
	local reach, by = R.CastReach(spells)
	T.eq(reach, 650, "Earth Spike's 650")
	T.eq(by, "lion_impale")
	T.eq(R.Reach(spells), nil, "no ally spell")
	T.eq(R.CastReach({ { name = "lich_frost_shield", team = 1, behavior = 8, range = 800 } }), 800, "an ally spell")
	T.eq(R.CastReach({}), nil, "none")
	-- Push hold distance against Reverse Polarity (430): HoldDistance 700, Earth Spike 650 in reach.
	local dist, covers = R.FollowerDist(R.HoldDistance(430), 650, 430)
	T.eq(dist, 650, "held at Earth Spike's reach")
	T.eq(covers, true)
	-- The start reads why=push and keeps its kind; a push of 3 does not start.
	local s = { now = 900, gameTime = 900, threat = { vs = "magnataur", spell = "x", radius = 430 }, follower = 5 }
	s.groupN, s.kind = 3, "push"
	T.eq(R.HoldStep(nil, s), nil, "3 pushers: no hold")
	s.groupN = 4
	local hold, event, why = R.HoldStep(nil, s)
	T.eq(event, "start")
	T.eq(why, "push", "its own why")
	T.eq(hold.kind, "push", "the hold keeps its kind")
	s.groupN, s.kind = 3, "defend"
	T.eq(select(3, R.HoldStep(nil, s)), "unseen", "a defend wait of 3 starts why=unseen")
end)

-- The after-cast decision (maintainer 2026-12-28), with the counts of headless games 270-284 (hb/after.js).
T.test("after-cast: leave when most caught allies are dead or the enemy has more alive, else join", function()
	local R = rules()
	-- Game 280 t=3383 (Roshan): Echo Slam caught 5 with Techies; the 4 others died.
	T.eq(table.concat({ R.AfterCast(4, 4, 1, 5) }, " "), "leave caught-dead", "all 4 caught dead")
	-- Game 284 t=2282: caught 2, Techies out; both died (Techies too, 3 s later).
	T.eq(table.concat({ R.AfterCast(2, 2, 3, 5) }, " "), "leave caught-dead", "both caught dead")
	-- Game 270 t=1143: caught 2, no ally died.
	T.eq(table.concat({ R.AfterCast(2, 0, 5, 5) }, " "), "join even", "nobody dead, five a side")
	T.eq(table.concat({ R.AfterCast(2, 1, 5, 5) }, " "), "join even", "half dead is not most")
	T.eq(table.concat({ R.AfterCast(2, 1, 4, 5) }, " "), "leave outnumbered", "one down, they have more")
	T.eq(table.concat({ R.AfterCast(0, 0, 5, -1) }, " "), "join even", "no enemy count read: join")
end)

-- The team pass with five pushers at a building on the mid lane, the stub's Lion (bot 5) the pos 5.
local function pushGame(opts)
	opts = opts or {}
	local g = spreadGame({ unseen = opts.unseen, count = 5, time = opts.time })
	g.restore = setPositions(g, { 1, 2, 3, 4, 5 })
	g.building = Vector(1500, 0, 0)
	for i, unit in ipairs(g.bots) do
		unit._loc = Vector(1000, -100 + (i - 1) * 50, 0)
		local pushing = i <= (opts.pushers or 5)
		unit.GetActiveMode = function()
			return pushing and BOT_MODE_PUSH_TOWER_MID or BOT_MODE_FARM
		end
		-- No learned spells: the follower's reach is the usual distance.
		T.stub.setSlots(unit, {})
	end
	if opts.enemy ~= nil then
		T.stub.teams[TEAM_DIRE][4]._name = opts.enemy
	end
	g.push = function()
		local spots = {}
		for i, unit in ipairs(g.bots) do
			if i <= (opts.pushers or 5) then
				spots[i] = g.Spread.PushHold(unit, LANE_MID, g.building)
			end
		end
		return spots
	end
	return g
end

T.test("spread pass: five pushers against an unseen Earthshaker hold the pos 5 back, in reach (#518)", function()
	local g = pushGame({ unseen = true })
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback hero=lion", "why=push", "kind=push", "group=5", "dist=900", "pos=5"),
		1,
		"the push hold-back line"
	)
	local spots = g.push()
	for i = 1, 4 do
		T.eq(spots[i], nil, "pusher " .. i .. " pushes on")
	end
	T.ok(spots[5] ~= nil, "the pos 5 gets a spot")
	-- 900 behind the other four pushers' centre (x = 1000) along the lane (the stub's axis is +x).
	T.near(spots[5].x, 100, 1e-6, "900 behind the pushers")
	-- It walks there: the spot stays (the follower is not in the centre), and the hold runs on.
	g.bots[5]._loc = Vector(spots[5].x, spots[5].y, 0)
	for _ = 1, 3 do
		T.stub.time = T.stub.time + 1
		spots = g.push()
		g.Spread.Tick(g.bots[1])
	end
	spots = g.push()
	T.near(spots[5].x, 100, 1e-6, "the same spot with the follower standing on it")
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end"), 0, "no end (no why=left)")
	T.eq(g.printed("[SHy-SPREAD]", "pack", "spot=push", "slot=back"), 1, "the follower's pack line")
	g.restore()
end)

-- #518 item 27 (game 328 t=1861): the push-hold-tick line says whether the follower's push think asked for its spot.
T.test("spread pass: the push-hold-tick line counts the follower's PushHold asks (#518, game 328)", function()
	local g = pushGame({ unseen = true })
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	-- The hold starts in this pass: no ask yet, but the pass gave it a spot.
	T.eq(
		g.printed("[SHy-SPREAD]", "push-hold-tick", "follower=lion", "mode=push_mid", "asks=0", "spots=0", "slot=yes"),
		1,
		"the first line"
	)
	T.stub.time = T.stub.time + 1
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "push-hold-tick", "asks=1", "spots=1", "why=-", "slot=yes"), 1, "asked and got it")
	-- Too far from the building to keep its wait (5000, past 3200 + 900 + 300): the ask returns none (why=far).
	g.bots[5]._loc = Vector(-3500, 100, 0)
	T.stub.time = T.stub.time + 1
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "push-hold-tick", "asks=1", "spots=0", "why=far"), 1, "asked, got none")
	T.eq(g.printed("[SHy-SPREAD]", "push-hold-tick"), 3, "one line a pass")
	g.restore()
end)

-- #518 (headless 347 t=2025-2029): a Tormentor call took the four pushers and the follower out of the push mode at the
-- building; the group's waits ran out (n=4 -> 0) and the follower had no spot until Echo Slam. push-hold-left names the
-- mode that took it, once on the change.
T.test(
	"spread pass: push-hold-left names the mode that took the follower out of its push (#518, headless 347)",
	function()
		local g = pushGame({ unseen = true })
		g.push()
		g.Spread.Tick(g.bots[1])
		T.stub.time = T.stub.time + 1
		g.push()
		g.Spread.Tick(g.bots[1])
		T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
		T.eq(g.printed("[SHy-SPREAD]", "push-hold-left"), 0, "still asking: no line")
		local tormentorMode = BOT_MODE_ASSEMBLE_WITH_HUMANS or 15
		for _, unit in ipairs(g.bots) do
			unit.GetActiveMode = function()
				return tormentorMode
			end
		end
		g.bots[5].tormentor_state = true
		-- Nobody's push think runs now (no PushHold ask).
		T.stub.time = T.stub.time + 1
		g.Spread.Tick(g.bots[1])
		local to = BOT_MODE_ASSEMBLE_WITH_HUMANS ~= nil and "to=assemble_with_humans" or "to=15"
		T.eq(
			g.printed("[SHy-SPREAD]", "push-hold-left", "follower=lion", to, "tormentor=yes", "nWas=5"),
			1,
			"the line on the change"
		)
		T.stub.time = T.stub.time + 1
		g.Spread.Tick(g.bots[1])
		T.eq(g.printed("[SHy-SPREAD]", "push-hold-left"), 1, "once: not again while it stays out")
		T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "still no error line")
		g.bots[5].tormentor_state = nil
		g.restore()
	end
)

-- #518 item 27 (game 330 t=1332-1337): Techies closed toSpot 1041 -> 1090 -> 623 -> 319, then at holdAge 4.0 the pass
-- measured a spot about 1450 to the side (toSpot=1765 with back 638 -> 569) and Echo Slam caught it settled=no.
T.test(
	"push anchor: the hold's spot stays across the lane; it moves only with the rear along the lane (#518)",
	function()
		local R = rules()
		-- The Radiant pushers below the Dire top T1 (game 330: Io -5968,4972, Sniper -5788,4918), Techies (5) follows.
		local points = {
			{ id = 1, x = -5968, y = 4972 },
			{ id = 2, x = -5788, y = 4918 },
			{ id = 3, x = -5737, y = 5244 },
			{ id = 4, x = -5850, y = 5100 },
			{ id = 5, x = -5800, y = 4300 },
		}
		local cx, cy = R.PushCentre(points, 5)
		local anchor, why, advance = R.PushAnchor(nil, points, 5, cx, cy, 0, 1)
		T.eq(why, "new", "latched at the first spot")
		T.eq(advance, 0)
		T.near(anchor.ry, 4918, 1e-6, "the last pusher along the lane")
		local spotX, spotY = anchor.rx, anchor.ry - 900
		-- Four passes later: the pass's own axis turned at the bend (now +x) and the centre moved 1450 across the lane.
		local moved = {}
		for i, p in ipairs(points) do
			moved[i] = { id = p.id, x = p.id == 5 and p.x or p.x + 1450, y = p.y }
		end
		local mx, my = R.PushCentre(moved, 5)
		local fresh = R.PushRear(moved, 5, mx, my, 1, 0)
		local freshX, freshY = mx + fresh - 900, my
		T.ok(math.sqrt((freshX - spotX) ^ 2 + (freshY - spotY) ^ 2) > 1000, "measured afresh: the spot jumps (the bug)")
		local kept, keptWhy = R.PushAnchor(anchor, moved, 5, mx, my, 1, 0)
		T.eq(keptWhy, nil, "kept")
		T.eq(kept, anchor, "the same anchor")
		T.near(kept.ax, 0, 1e-6, "the latched axis")
		T.near(kept.ay, 1, 1e-6)
		-- The pushers 300 farther up the lane: under PUSH_REANCHOR, kept.
		local up = {}
		for i, p in ipairs(points) do
			up[i] = { id = p.id, x = p.x, y = p.id == 5 and p.y or p.y + 300 }
		end
		local ux, uy = R.PushCentre(up, 5)
		T.eq(select(2, R.PushAnchor(anchor, up, 5, ux, uy, 0, 1)), nil, "300 up the lane: kept")
		-- 1000 up the lane (the group walked on): the rear point moves 1000 along the latched axis, not across it.
		for i, p in ipairs(points) do
			up[i] = { id = p.id, x = p.x + 200, y = p.id == 5 and p.y or p.y + 1000 }
		end
		ux, uy = R.PushCentre(up, 5)
		local walked, walkedWhy, walkedBy = R.PushAnchor(anchor, up, 5, ux, uy, 1, 0)
		T.eq(walkedWhy, "moved", "re-anchored")
		T.near(walkedBy, 1000, 1e-6, "by the rear's move along the lane")
		T.near(walked.rx, anchor.rx, 1e-6, "not across the lane")
		T.near(walked.ry, anchor.ry + 1000, 1e-6)
		T.near(walked.ay, 1, 1e-6, "the latched axis kept")
	end
)

T.test(
	"spread pass: a push hold's spot does not jump when the pushers shift across the lane (#518, game 330)",
	function()
		local g = pushGame({ unseen = true })
		g.push()
		g.Spread.Tick(g.bots[1])
		local spot = g.push()[5]
		T.near(spot.x, 100, 1e-6, "900 behind the pushers")
		-- The pass that starts the hold measures the centre with the follower in it (y 0, then -25 without it).
		local spotY = spot.y
		g.bots[5]._loc = Vector(spot.x, spot.y, 0)
		-- The other four 1450 to the side of the lane: the spot stays.
		for i = 1, 4 do
			local loc = g.bots[i]._loc
			g.bots[i]._loc = Vector(loc.x, loc.y + 1450, 0)
		end
		T.stub.time = T.stub.time + 1
		g.push()
		g.Spread.Tick(g.bots[1])
		spot = g.push()[5]
		T.near(spot.x, 100, 1e-6, "the same spot")
		T.near(spot.y, spotY, 1e-6, "not moved across the lane")
		T.eq(g.printed("[SHy-SPREAD]", "push-hold-tick", "toSpot=0", "drift=1425", "turn=0", "n=5"), 1, "drift read")
		T.eq(g.printed("[SHy-SPREAD]", "push-hold-reanchor"), 0, "no re-anchor")
		-- They walk 400 up the lane (x + 400): the spot follows along it.
		for i = 1, 4 do
			local loc = g.bots[i]._loc
			g.bots[i]._loc = Vector(loc.x + 400, loc.y, 0)
		end
		T.stub.time = T.stub.time + 1
		g.push()
		g.Spread.Tick(g.bots[1])
		spot = g.push()[5]
		T.near(spot.x, 500, 1e-6, "400 up the lane")
		T.near(spot.y, spotY, 1e-6, "still on the latched line")
		T.eq(g.printed("[SHy-SPREAD]", "push-hold-reanchor follower=lion", "why=moved", "advance=400"), 1, "the line")
		T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
		g.restore()
	end
)

T.test("spread pass: a push of 3 is unchanged; 3 pushers with 2 heroes beside them hold one back (#518)", function()
	local alone = pushGame({ unseen = true, pushers = 3 })
	for _, unit in ipairs({ alone.bots[4], alone.bots[5] }) do
		unit._loc = Vector(-3000, 0, 0)
	end
	alone.push()
	alone.Spread.Tick(alone.bots[1])
	T.eq(alone.printed("[SHy-SPREAD]", "holdback"), 0, "3 pushers alone: no hold-back and no skip line")
	alone.restore()
	-- Game 257 t=1835: the pushers include the pos 5; the two cores farm beside them.
	local g = pushGame({ unseen = true, pushers = 3 })
	g.restore()
	g.restore = setPositions(g, { 5, 4, 3, 1, 2 })
	g.bots[1]._name = "npc_dota_hero_lion"
	g.bots[2]._name = "npc_dota_hero_rubick"
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(
		g.printed("[SHy-SPREAD]", "holdback hero=lion", "why=push", "group=5"),
		1,
		"held: five bodies, a pusher picked"
	)
	g.restore()
end)

T.test("spread pass: a push with no listed hero, or Earthshaker seen far, holds nobody (#518)", function()
	local none = pushGame({ unseen = true, enemy = "npc_dota_hero_lina" })
	none.push()
	none.Spread.Tick(none.bots[1])
	T.eq(none.printed("[SHy-SPREAD]", "holdback"), 0, "no listed hero: nothing")
	none.restore()
	local far = pushGame()
	_G.GetHeroLastSeenInfo = function()
		return { { location = Vector(7000, 6000, 0), time_since_seen = 0 } }
	end
	far.push()
	far.Spread.Tick(far.bots[1])
	T.eq(far.printed("[SHy-SPREAD]", "holdback"), 0, "seen 8000 away: nothing")
	far.restore()
	-- Seen 2000 from the pushers (within 4000): a push hold.
	local near = pushGame()
	_G.GetHeroLastSeenInfo = function()
		return { { location = Vector(3000, 0, 0), time_since_seen = 0 } }
	end
	near.push()
	near.Spread.Tick(near.bots[1])
	T.eq(near.printed("[SHy-SPREAD]", "holdback ", "why=push"), 1, "seen near: held")
	near.restore()
	-- A defend wait with Earthshaker in sight still starts none (unchanged).
	local defend = spreadGame()
	_G.GetHeroLastSeenInfo = function()
		return { { location = Vector(3000, 0, 0), time_since_seen = 0 } }
	end
	defend.hold()
	defend.Spread.Tick(defend.bots[1])
	T.eq(defend.printed("[SHy-SPREAD]", "holdback"), 0, "defend: seen, none")
end)

T.test("spread pass: Reverse Polarity on a push hold: the follower is out, the hold ends why=cast (#518)", function()
	local g = pushGame({ unseen = true, enemy = "npc_dota_hero_magnataur" })
	g.push()
	g.Spread.Tick(g.bots[1])
	-- Reverse Polarity's 430 + 200 is under HOLD_MIN: 700 behind the pushers' centre.
	T.eq(g.printed("[SHy-SPREAD]", "holdback hero=lion", "vs=magnataur", "why=push", "dist=700"), 1, "held at 700")
	local spot = g.push()[5]
	g.bots[5]._loc = Vector(spot.x, spot.y, 0)
	T.stub.time = T.stub.time + 1
	g.Spread.OnCast({
		spell = "magnataur_reverse_polarity",
		team = TEAM_DIRE,
		heroName = "npc_dota_hero_magnataur",
		caster = {
			CanBeSeen = function()
				return false
			end,
			GetLocation = function()
				return Vector(1000, 0, 0)
			end,
		},
	})
	T.eq(
		g.printed("[SHy-SPREAD]", "area-cast", "caught=4", "hold=on", "follower=lion", "out=yes", "kind=push"),
		1,
		"the area-cast line: four caught, the follower out"
	)
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end", "why=cast", "kind=push"), 1, "ended by the cast")
	g.restore()
end)

T.test("spread pass: a push walking up from 3200 holds the pos 5 behind the last pusher (#518, 2026-12-28)", function()
	local g = pushGame({ unseen = true })
	-- Strung out along the lane, 2600-3100 from the building (1600 started no hold here; 2800 not all of them, headless
	-- 345-349 moved the start to 3200).
	g.building = Vector(3700, 0, 0)
	for i, x in ipairs({ 1100, 900, 700, 600, 800 }) do
		g.bots[i]._loc = Vector(x, 0, 0)
	end
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.printed("[SHy-SPREAD]", "holdback hero=lion", "why=push", "group=5", "dist=900"), 1, "held on the walk-up")
	local spots = g.push()
	-- The other four's centre is x = 825, the last of them at 600: 900 behind it, not behind the centre (-75).
	T.near(spots[5].x, -300, 1e-6, "900 behind the last pusher")
	-- At its spot (4000 from the building, within 3200 + 900 + 300) it keeps its wait: no why=left.
	g.bots[5]._loc = Vector(spots[5].x, 0, 0)
	for _ = 1, 4 do
		T.stub.time = T.stub.time + 1
		g.push()
		g.Spread.Tick(g.bots[1])
	end
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end"), 0, "no end at 4000 (no why=left)")
	-- A slam on the line: the follower is out, and short= reads it at its distance.
	g.Spread.OnCast({
		spell = "earthshaker_echo_slam",
		team = TEAM_DIRE,
		heroName = "npc_dota_hero_earthshaker",
		caster = {
			CanBeSeen = function()
				return false
			end,
			GetLocation = function()
				return Vector(850, 0, 0)
			end,
		},
	})
	T.eq(
		g.printed("[SHy-SPREAD]", "area-cast", "caught=4", "hold=on", "out=yes", "settled=yes", "short=0"),
		1,
		"settled at the cast"
	)
	g.restore()
end)

T.test(
	"spread pass: after a slam the held support joins, or leaves when most caught died (#518, 2026-12-28)",
	function()
		local function slam(g)
			g.Spread.OnCast({
				spell = "earthshaker_echo_slam",
				team = TEAM_DIRE,
				heroName = "npc_dota_hero_earthshaker",
				caster = {
					CanBeSeen = function()
						return false
					end,
					GetLocation = function()
						return Vector(1000, 0, 0)
					end,
				},
			})
		end
		local function held()
			local g = pushGame({ unseen = true })
			g.push()
			g.Spread.Tick(g.bots[1])
			local spot = g.push()[5]
			g.bots[5]._loc = Vector(spot.x, spot.y, 0)
			T.stub.time = T.stub.time + 1
			slam(g)
			return g
		end
		-- Nobody dead 2 s later, five a side: it rejoins.
		local join = held()
		T.stub.time = T.stub.time + 1
		join.push()
		join.Spread.Tick(join.bots[1])
		T.eq(join.printed("[SHy-SPREAD]", "after-cast"), 0, "no decision 1 s after")
		T.stub.time = T.stub.time + 1
		join.Spread.Tick(join.bots[1])
		T.eq(
			join.printed(
				"[SHy-SPREAD]",
				"lion after-cast act=join",
				"why=even",
				"caught=4",
				"caughtDead=0",
				"ours=5",
				"theirs=5"
			),
			1,
			"join"
		)
		T.eq(join.bots[5]._spreadLeaveUntil, nil, "no leave")
		T.stub.time = T.stub.time + 10
		join.Spread.Tick(join.bots[1])
		T.eq(
			join.printed("[SHy-SPREAD]", "lion after-cast-result act=join", "follower=alive", "caster=alive"),
			1,
			"result"
		)
		join.restore()
		-- Three of the four caught pushers dead 2 s later: it leaves at once.
		local leave = held()
		for i = 1, 3 do
			leave.bots[i]._alive = false
		end
		T.stub.time = T.stub.time + 2
		leave.Spread.Tick(leave.bots[1])
		T.eq(
			leave.printed("[SHy-SPREAD]", "lion after-cast act=leave", "why=caught-dead", "caughtDead=3", "ours=2"),
			1,
			"leave"
		)
		T.ok((leave.bots[5]._spreadLeaveUntil or 0) > T.stub.time, "the retreat mode's leave window is on")
		_G.IsHeroAlive = function(pid)
			return pid ~= T.stub.PLAYER_IDS[TEAM_DIRE][4]
				and pid ~= T.stub.PLAYER_IDS[TEAM_RADIANT][1]
				and pid ~= T.stub.PLAYER_IDS[TEAM_RADIANT][2]
				and pid ~= T.stub.PLAYER_IDS[TEAM_RADIANT][3]
		end
		T.stub.time = T.stub.time + 10
		leave.Spread.Tick(leave.bots[1])
		T.eq(leave.printed("[SHy-SPREAD]", "after-cast-result act=leave", "follower=alive", "caster=dead"), 1, "result")
		leave.restore()
	end
)

T.test("Roshan hold-back marker: set while the follower holds at the pit (#518, 2026-12-27)", function()
	local g = spreadGame({ unseen = true })
	local restore = setPositions(g, { 1, 2, 3, 4 })
	local pit = Vector(-2000, 1500, 0)
	for _, unit in ipairs(g.bots) do
		unit._loc = Vector(pit.x, pit.y, 0)
		g.Spread.RoshanHold(unit, pit)
	end
	g.Spread.Tick(g.bots[1])
	for _, unit in ipairs(g.bots) do
		g.Spread.RoshanHold(unit, pit)
	end
	T.near(g.bots[4]._roshHoldbackUntil or -1, T.stub.time + 1, 1e-6, "the follower carries the marker")
	for i = 1, 3 do
		T.eq(g.bots[i]._roshHoldbackUntil, nil, "the hitters do not, bot " .. i)
	end
	-- Earthshaker dies: the hold ends and the marker is cleared.
	_G.IsHeroAlive = function(pid)
		return pid ~= T.stub.PLAYER_IDS[TEAM_DIRE][4]
	end
	T.stub.time = T.stub.time + 1
	for _, unit in ipairs(g.bots) do
		g.Spread.RoshanHold(unit, pit)
	end
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "holdback-end", "why=dead", "kind=roshan"), 1, "ended")
	T.eq(g.bots[4]._roshHoldbackUntil, nil, "the marker is cleared")
	restore()
end)

-- The Roshan take's held member (maintainer 2026-12-27 on #518: "since the support no longer be able to hit roshan
-- from outside pit, do you need to adjust the strength calculation to start roshan?").
T.test("Roshan take: the member the hold-back would keep out, seen or not (#518)", function()
	local g = spreadGame({ count = 5 })
	local restore = setPositions(g, { 1, 2, 3, 4, 5 })
	-- Earthshaker in sight (the default stub): the take still counts him as a threat.
	local id, name = g.Spread.RoshanHeld(g.bots)
	T.eq(id, g.bots[5]:GetPlayerID(), "the pos 5 is held")
	T.eq(name, "lion")
	-- Two members: no hold-back group, nobody held.
	T.eq(g.Spread.RoshanHeld({ g.bots[1], g.bots[5] }), nil, "fewer than 3: nobody")
	-- The same members within a second: the kept answer, even when a read would change.
	T.eq(g.Spread.RoshanHeld(g.bots), g.bots[5]:GetPlayerID(), "read again for these members")
	local humanId = g.bots[5]:GetPlayerID()
	_G.IsPlayerBot = function(pid)
		return pid ~= humanId
	end
	T.eq(g.Spread.RoshanHeld(g.bots), humanId, "kept for a second")
	-- A human pos 5 is never held (he reports no wait at the pit): the bot pos 4 is.
	T.stub.time = T.stub.time + 1
	T.eq(g.Spread.RoshanHeld(g.bots), g.bots[4]:GetPlayerID(), "a human is not held, the pos 4 is")
	restore()
	local early = spreadGame({ count = 5, time = 300 })
	T.eq(early.Spread.RoshanHeld(early.bots), nil, "before 6:00: nobody")
	local R = rules()
	T.eq(R.TakeThreat({ { alive = false, ult = "ready" }, { alive = true, ult = "cooldown" } }), nil, "none")
	T.eq(R.TakeThreat({ { vs = "a", alive = true, ult = "unknown" } }).vs, "a", "alive, not on cooldown")
	T.eq(R.HeldForTake({ ult = "cooldown" }, 900, { {}, {}, {} }), nil, "on cooldown: nobody")
end)

T.test("Roshan take: the held member counts its spell damage only (game 257 t=1438 numbers, #518)", function()
	local R = rules()
	-- Game 257 t=1438 commit: fit=group(tank=20,half=17,avg=0.99,n=5,low=3,dps=886,hit=262,spellDps=61)
	-- members=terrorblade:0.96,bloodseeker:1.00,magnataur:1.00,techies:1.00,wisp:1.00. The line gives totals only:
	-- each member's right-click dps, spell dps, HP and Roshan's damage on him below are an assumption that adds up to
	-- them (Techies 60 of the 886 and 20 of the 61).
	local members = {
		{ id = 1, name = "terrorblade", dps = 330, spellDps = 0, hp = 2300, maxHp = 2400, roshDps = 170 },
		{ id = 2, name = "bloodseeker", dps = 260, spellDps = 21, hp = 2000, maxHp = 2000, roshDps = 170 },
		{ id = 3, name = "magnataur", dps = 136, spellDps = 20, hp = 2200, maxHp = 2200, roshDps = 170 },
		{ id = 4, name = "techies", dps = 60, spellDps = 20, hp = 1500, maxHp = 1500, roshDps = 170 },
		{ id = 5, name = "wisp", dps = 100, spellDps = 0, hp = 1700, maxHp = 1700, roshDps = 170 },
	}
	local all, allDps, allSpell, none = R.SplitHeld(members, nil)
	T.eq(#all, 5, "nobody held: five members")
	T.near(allDps, 886, 1e-6, "dps=886")
	T.near(allSpell, 61, 1e-6, "spellDps=61")
	T.eq(none, nil)
	local kept, keptDps, keptSpell, held = R.SplitHeld(members, 4)
	T.eq(#kept, 4, "Techies held: four tank and hit")
	T.near(keptDps, 826, 1e-6, "his right-click leaves the dps")
	T.near(keptSpell, 61, 1e-6, "his spells still count")
	T.eq(held.name, "techies")
	-- The fit itself (#87's RoshanRules.GroupFit), when this build has it: four tank less and hit less than five.
	local ok, RoshanRules = pcall(require, GetScriptDirectory() .. "/lib/systems/roshan_rules")
	if ok and type(RoshanRules) == "table" and type(RoshanRules.GroupFit) == "function" then
		local roshMax = 6000 + 130 * 1438 / 60
		local _, _, five = RoshanRules.GroupFit({
			members = all,
			groupDps = allDps,
			spellDps = allSpell,
			roshHp = roshMax,
			roshMax = roshMax,
		})
		local _, why, four = RoshanRules.GroupFit({
			members = kept,
			groupDps = keptDps,
			spellDps = keptSpell,
			roshHp = roshMax,
			roshMax = roshMax,
		})
		T.ok(string.find(why, "n=4", 1, true) ~= nil, "the fit reads n=4")
		T.ok(four.tank < five.tank, "less tanking time without him")
		T.ok(four.half > five.half, "a longer time to half HP")
	end
end)

-- Live game 2026-12-28 (build 3f2b3ab): `DotaTime() < (bot._spreadLeaveUntil or -1)` was true before the horn
-- (DotaTime() is negative), so every bot sat in the fountain at retreat 0.98 (`[SHy-RETREAT] ... line=147`) until 0:00.
T.test("after-cast leave: no leave without a set leave time (pre-horn DotaTime is negative)", function()
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(src, "bot._spreadLeaveUntil ~= nil and DotaTime() < bot._spreadLeaveUntil", 1, true) ~= nil,
		"nil-guarded"
	)
	T.ok(string.find(src, "_spreadLeaveUntil or -1", 1, true) == nil, "no -1 default")
end)

-- Maintainer 2027-01-01 on #518: "a bot standing in a push group of 4 or more at an enemy building skips the Tormentor
-- call until the push finishes or breaks". Headless 347 t=2025: the call took the four pushers from under the T2.
T.test("Tormentor call: waits for a push group of 4+, PUSH_CALL_GRACE after it ends (#518, 2027-01-01)", function()
	local R = rules()
	T.eq(R.PushCallGroup({ { kind = "push", size = 3 }, { kind = "defend", size = 5 } }), nil, "a push of 3: none")
	local four = { kind = "push", size = 4 }
	local five = { kind = "push", size = 5 }
	T.eq(R.PushCallGroup({ four, { kind = "defend", size = 5 }, five }), five, "the largest push group of 4+")
	T.eq(R.PushCallGroup(nil), nil, "no groups")
	local rec = { at = 2024, ids = { [3] = true } }
	local skip, member = R.PushCallSkip(rec, 3, 2024)
	T.eq(skip, true, "a pusher of it: waits")
	T.eq(member, true, "a pusher of it")
	skip, member = R.PushCallSkip(rec, 4, 2025)
	T.eq(skip, true, "the team's call waits, an outsider's too")
	T.eq(member, false, "not a pusher")
	T.eq(R.PushCallSkip(rec, 3, 2024 + R.PUSH_CALL_GRACE), true, "within the grace")
	T.eq(R.PushCallSkip(rec, 3, 2024 + R.PUSH_CALL_GRACE + 0.1), false, "past the grace: the call may take him")
	T.eq(R.PushCallSkip(nil, 3, 2024), false, "no push group")
	T.eq(R.PushCallSkip(rec, 3, 2023), false, "a read from the future (a test reset): none")
	T.eq(R.PushGroupBusy(rec, 3, 2025, "top"), "pushgroup-top", "a pusher's human-order state")
	T.eq(R.PushGroupBusy(rec, 4, 2025, "top"), nil, "an outsider is not busy with it")
	T.eq(R.PushGroupBusy(rec, 3, 2030, "top"), nil, "the push is over")
end)

T.test("Tormentor call: the spread pass's push group holds the call; skip and skip-end lines (#518)", function()
	local g = pushGame({ unseen = true, pushers = 4 })
	g.bots[5]._loc = Vector(-6000, 0, 0)
	g.push()
	g.Spread.Tick(g.bots[1])
	T.eq(g.printed("[SHy-SPREAD]", "error"), 0, "no error line")
	T.eq(g.Spread.TormentorSkip(g.bots[1], false), true, "a pusher: the call waits")
	T.eq(g.printed("[SHy-TORMENTOR]", "skip why=push-group"), 0, "no line while the Tormentor is not due")
	T.eq(g.Spread.TormentorSkip(g.bots[1], true), true, "still waits")
	T.eq(
		g.printed("[SHy-TORMENTOR]", "skip why=push-group", "n=4", "lane=mid", "in=yes", "building=1500,0"),
		1,
		"the skip line once the call is due"
	)
	g.Spread.TormentorSkip(g.bots[1], true)
	T.eq(g.printed("[SHy-TORMENTOR]", "skip why=push-group"), 1, "once per wait")
	T.eq(g.Spread.TormentorSkip(g.bots[5], true), true, "the farmer far away: the team's call waits too")
	T.eq(g.printed("[SHy-TORMENTOR]", "skip why=push-group", "in=no"), 1, "his line says he is not a pusher")
	T.eq(g.Spread.PushGroupBusy(g.bots[2]), "pushgroup-mid", "a pusher's human-order state")
	T.eq(g.Spread.PushGroupBusy(g.bots[5]), nil, "the farmer's: none")
	-- The push breaks: the pushers leave push mode (no wait), one pass reads no group, and the grace runs out.
	T.stub.time = T.stub.time + 2
	g.Spread.Tick(g.bots[1])
	T.eq(g.Spread.TormentorSkip(g.bots[1], true), true, "2 s after the last group: still the grace")
	T.stub.time = T.stub.time + 2
	g.Spread.Tick(g.bots[1])
	T.eq(g.Spread.TormentorSkip(g.bots[1], true), false, "past the grace: the call may take him")
	T.eq(g.printed("[SHy-TORMENTOR]", "skip-end why=push-group", "secs=4"), 1, "the end line")
	T.eq(g.Spread.TormentorSkip(g.bots[1], true), false, "stays off")
	T.eq(g.printed("[SHy-TORMENTOR]", "skip-end"), 1, "one end line")
	g.restore()
	-- A push of 3 with nobody beside them does not hold the call.
	local three = pushGame({ unseen = true, pushers = 3 })
	for _, unit in ipairs({ three.bots[4], three.bots[5] }) do
		unit._loc = Vector(-6000, 0, 0)
	end
	three.push()
	three.Spread.Tick(three.bots[1])
	T.eq(three.Spread.TormentorSkip(three.bots[1], true), false, "three pushers: the call goes on")
	three.restore()
end)

T.test("Tormentor call: the mode waits before its scout and take, the human order reads the group (#518)", function()
	local mode = T.read("bots/mode_assemble_with_humans_generic.lua")
	local stay = string.find(mode, "X.Rules.StayWhy(", 1, true)
	local gate = string.find(mode, "X.Spread.TormentorSkip(", 1, true)
	local scout = string.find(mode, '"scout_go"', 1, true)
	T.ok(stay ~= nil and gate ~= nil and scout ~= nil, "the stay gates, the push-group gate and the scout")
	T.ok(stay < gate and gate < scout, "after the stay gates, before the scout and the take")
	local orders = T.read("bots/lib/systems/human_orders.lua")
	T.ok(string.find(orders, "Spread.PushGroupBusy(member)", 1, true) ~= nil, "the request's state reads the group")
	T.ok(
		string.find(orders, 'Rules.Answer("tormentor", BotState(member, nil, true))', 1, true) ~= nil,
		"the order's rejoin reads it too"
	)
end)
