-- bots/lib/systems/tether_rules.lua (#47): when a tethered Io follows its ally, and how a tether ended.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/tether_rules")
end

T.test("tether: the radius and the follow point come from the game file", function()
	local R = load()
	-- npc_dota_hero_wisp.txt wisp_tether radius 1000 (MAX TETHER DISTANCE).
	T.eq(R.RADIUS, 1000)
	T.eq(R.FOLLOW_AT, 800)
	local Relocate = require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
	T.ok(R.FOLLOW_AT <= Relocate.TETHER_SAFE, "Io stays where the Relocate save can still be cast")
end)

T.test("tether: no follow inside the limit, so the mode's attack runs (live note 2026-12-24)", function()
	local R = load()
	-- The live game: Io hovered at 650-663 from Bloodseeker, walked back on every think, and never hit.
	for _, dist in ipairs({ 300, 651, 663, 760 }) do
		local action, why = R.FollowDecision({ dist = dist, soon = dist })
		T.eq(action, "stay", "dist " .. dist)
		T.eq(why, "room", "dist " .. dist)
	end
end)

T.test("tether: follow at the break risk", function()
	local R = load()
	local action, why, limit = R.FollowDecision({ dist = 800, soon = 800 })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
	T.eq(limit, 800)
	action, why = R.FollowDecision({ dist = 950, soon = 900 })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
end)

T.test("tether: an ally walking away is followed before the gap reaches the limit", function()
	local R = load()
	-- Io at 650 attacking; the ally walks off at 400 move speed: 200 farther in the 0.5s lookahead.
	local action, why = R.FollowDecision({ dist = 650, soon = 850 })
	T.eq(action, "follow")
	T.eq(why, "moving-away")
	-- The ally standing still (hitting creeps): no follow at the same gap.
	action = R.FollowDecision({ dist = 650, soon = 650 })
	T.eq(action, "stay")
	-- The ally coming back toward Io: no follow either.
	action = R.FollowDecision({ dist = 780, soon = 600 })
	T.eq(action, "stay")
	-- No lookahead known: the distance alone decides.
	action = R.FollowDecision({ dist = 700 })
	T.eq(action, "stay")
end)

T.test("tether: a Relocate under way keeps the old 650", function()
	local R = load()
	local action, why, limit = R.FollowDecision({ dist = 700, soon = 700, relocating = true })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
	T.eq(limit, 650)
	action = R.FollowDecision({ dist = 600, soon = 600, relocating = true })
	T.eq(action, "stay")
end)

T.test("tether: past the radius is the latch or a dropping tether, not a chase", function()
	local R = load()
	-- The live game: follow lines at 1203-1551 right after casts from range (latch_distance 700 pulls Io in) and at
	-- 9368-13165 (the ally far away, the tether about to drop).
	for _, dist in ipairs({ 1001, 1543, 9368, 13165 }) do
		local action, why = R.FollowDecision({ dist = dist, soon = dist })
		T.eq(action, "stay", "dist " .. dist)
		T.eq(why, "beyond", "dist " .. dist)
	end
end)

T.test("tether: how a tether ended", function()
	local R = load()
	T.eq(R.EndWhy({ own = true, ioAlive = true, allyAlive = true, dist = 950 }), "own")
	T.eq(R.EndWhy({ unseen = true, ioAlive = true, allyAlive = true, dist = 500 }), "unseen")
	T.eq(R.EndWhy({ ioAlive = false, allyAlive = true, dist = 500 }), "io-dead")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = false, dist = 500 }), "ally-dead")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = true, dist = 990 }), "range")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = true, dist = 400 }), "other")
end)

T.test("tether: on a support trip with no fight Io is not walked back (live note 2026-12-24)", function()
	local R = load()
	-- The live game, t=119-149: Io's pull walk was held at 655-660 from Bloodseeker (result why=late).
	for _, task in ipairs({ "pull", "stack", "ward", "lotus", "rune" }) do
		local action, why = R.FollowDecision({ dist = 660, soon = 660, task = task })
		T.eq(action, "stay", task)
		T.eq(why, "task", task)
	end
	-- It would break anyway: Io breaks it, under the outpost mode's 800 tether hold.
	local action, why, limit = R.FollowDecision({ dist = 760, soon = 760, task = "pull" })
	T.eq(action, "release")
	T.eq(why, "pull")
	T.eq(limit, 750)
	T.ok(limit < 800, "before the outpost mode's tether hold walks Io back")
	action = R.FollowDecision({ dist = 600, soon = 780, task = "ward" })
	T.eq(action, "release", "the ally walking off counts too")
	-- A fight keeps the tether play; a Relocate keeps its tether.
	action, why = R.FollowDecision({ dist = 820, soon = 820, task = "pull", fight = true })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
	action = R.FollowDecision({ dist = 700, soon = 700, task = "rune", relocating = true })
	T.eq(action, "follow")
end)

-- A healthy lane pair with nothing going on; over: the fields that differ.
local function idle(over)
	local o = {
		dist = 400,
		ioLow = false,
		ioHp = 0.9,
		ioMp = 0.95,
		ioHit = false,
		ioHealing = false,
		allyRetreating = false,
		allyHp = 1,
		allyHit = false,
		allyFighting = false,
		allyHeroFight = false,
		laning = true,
	}
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return o
end

T.test("tether: in lane only to save, engage, heal or run together (game 251)", function()
	local R = load()
	T.eq(R.CastReason(idle()), nil, "spare mana alone")
	T.eq(R.CastReason(idle({ allyHp = 0.85 })), nil, "a topped-up ally")
	T.eq(R.CastReason(idle({ allyHp = 0.45 })), nil, "hurt, nobody on him")
	T.eq(R.CastReason(idle({ allyHp = 0.8, allyHit = true, allyHeroFight = true })), nil, "one harass hit")
	T.eq(R.CastReason(idle({ allyFighting = true })), nil, "a core farming the wave")
	T.eq(R.CastReason(idle({ allyHp = 0.45, allyHit = true })), "save", "low and just hit")
	T.eq(R.CastReason(idle({ allyHp = 0.8, allyHit = true, allyTtd = 5 })), "save", "he dies in 5 s")
	T.eq(R.CastReason(idle({ allyHp = 0.8, allyHit = true, allyTtd = 9 })), nil)
	T.eq(R.CastReason(idle({ preyHp = 0.5 })), "engage", "he goes on a hurt hero")
	T.eq(R.CastReason(idle({ preyHp = 0.9 })), nil, "a trade with a full hero")
	T.eq(R.CastReason(idle({ preyHp = 0.5, ioHp = 0.3 })), nil, "Io too hurt to come along")
	T.eq(R.CastReason(idle({ ioHealing = true })), nil, "a full ally needs no share of her salve")
	T.eq(R.CastReason(idle({ ioHealing = true, allyHp = 0.4 })), "healing")
	T.eq(R.CastReason(idle({ ioLow = true, allyRetreating = true })), nil, "both walk back, nobody hits them")
	T.eq(R.CastReason(idle({ ioLow = true, allyRetreating = true, ioHit = true })), "retreat")
	T.eq(R.CastReason(idle({ ioLow = true, allyHp = 0.3, allyHit = true })), nil, "a low Io saves nobody")
end)

T.test("tether: after the laning stage the old reasons stay", function()
	local R = load()
	T.eq(R.CastReason(idle({ laning = false })), "mana")
	T.eq(R.CastReason(idle({ laning = false, ioMp = 0.5 })), nil)
	T.eq(R.CastReason(idle({ laning = false, ioMp = 0.5, allyHp = 0.6 })), "hurt")
	T.eq(R.CastReason(idle({ laning = false, ioMp = 0.5, allyFighting = true })), "fight")
	T.eq(R.CastReason(idle({ laning = false, ioMp = 0.5, ioHealing = true })), "healing")
	T.eq(R.CastReason(idle({ laning = false, ioLow = true, allyRetreating = true })), "retreat")
end)

T.test("tether: a retreating Io is not pulled to a far ally (game 251, 2:15)", function()
	local R = load()
	-- Io at 51% HP, retreating; Phantom Lancer, retreating too, 1549 away with a Dire hero 205 from him.
	for _, laning in ipairs({ true, false }) do
		T.eq(
			R.CastReason(idle({ laning = laning, ioLow = true, allyRetreating = true, ioHit = true, dist = 1549 })),
			nil
		)
		T.eq(
			R.CastReason(idle({ laning = laning, ioLow = true, allyRetreating = true, ioHit = true, dist = 699 })),
			"retreat"
		)
	end
end)

T.test("tether: a hurt Io is not pulled next to an enemy (game 251, 27:54)", function()
	local R = load()
	T.eq(R.PullOk({ dist = 1289, ioHp = 0.44, landNear = 300 }), false)
	T.eq(R.PullOk({ dist = 1289, ioHp = 0.44, landNear = 900 }), true, "nobody near the spot")
	T.eq(R.PullOk({ dist = 1289, ioHp = 0.44 }), true, "no enemy seen")
	T.eq(R.PullOk({ dist = 1289, ioHp = 0.8, landNear = 300 }), true, "a healthy Io joins the fight")
	T.eq(R.PullOk({ dist = 500, ioHp = 0.3, landNear = 300 }), true, "no pull at this distance")
end)

T.test("tether: a lane tether is kept while a reason holds, then let go after 10s", function()
	local R = load()
	T.eq(R.KeepReason(idle()), nil)
	T.eq(R.KeepReason(idle({ allyHp = 0.7 })), "hurt", "cast under 0.5, kept to 0.75")
	T.eq(R.KeepReason(idle({ allyHp = 0.8 })), nil)
	T.eq(R.KeepReason(idle({ allyHeroFight = true })), "fight")
	T.eq(R.KeepReason(idle({ ioHealing = true, allyHp = 0.8 })), "healing")
	T.eq(R.KeepReason(idle({ ioLow = true, allyRetreating = true })), "retreat")
	-- Every cast reason in lane keeps the tether at the moment of the cast (an ally that was hit or goes on a hero is in
	-- a hero fight).
	for _, over in ipairs({
		{ allyHp = 0.45, allyHit = true, allyHeroFight = true },
		{ allyHp = 0.8, allyHit = true, allyTtd = 5, allyHeroFight = true },
		{ preyHp = 0.5, allyHeroFight = true },
		{ ioHealing = true, allyHp = 0.4 },
		{ ioLow = true, allyRetreating = true, ioHit = true },
	}) do
		local facts = idle(over)
		T.ok(R.CastReason(facts) ~= nil and R.KeepReason(facts) ~= nil, "cast and kept")
	end
	local release, idleFor = R.IdleRelease(nil, 100)
	T.eq(release, false)
	T.eq(idleFor, 0)
	release = R.IdleRelease(95, 100)
	T.eq(release, false, "5s idle: a lull between trades")
	release, idleFor = R.IdleRelease(90, 100)
	T.eq(release, true)
	T.eq(idleFor, 10)
end)

T.test("tether: when Io needs the escape", function()
	local R = load()
	T.eq(R.Chased({ enemyDist = 500, hp = 0.4, retreating = true, hit = true }), true)
	T.eq(R.Chased({ enemyDist = 500, hp = 0.8, retreating = true, hit = true }), false, "one harass hit")
	T.eq(R.Chased({ enemyDist = 500, hp = 0.8, retreating = true, hit = true, ttd = 3.5 }), true, "she loses it fast")
	T.eq(R.Chased({ enemyDist = 600, hp = 0.4, retreating = true }), true, "low, and he is close behind")
	T.eq(R.Chased({ enemyDist = 1000, hp = 0.4, retreating = true }), false, "low, and he is far")
	T.eq(R.Chased({ enemyDist = 500, hp = 0.4 }), false, "she fights on")
	T.eq(R.Chased({ enemyDist = 500, hp = 0.55, ttd = 2 }), true, "dying in a fight, whatever the mode")
	T.eq(R.Chased({ hp = 0.1, retreating = true, hit = true }), false, "nobody in sight")
end)

T.test("tether: the escape goes to a unit on her way home", function()
	local R = load()
	local me, home = { x = 0, y = 0 }, { x = -8000, y = 0 }
	local behind = { { x = 400, y = 0 } }
	-- A creep 1200 toward home: she lands 300 short of it, 900 away from where she stood.
	local pick, spot = R.EscapePick(me, { { x = -1200, y = 0 } }, behind, home)
	T.eq(pick, 1)
	T.near(spot.was, 400, 0.01)
	T.near(spot.near, 1300, 0.01)
	T.near(spot.home, 900, 0.01)
	T.eq(R.EscapePick(me, { { x = -600, y = 0 } }, behind, home), nil, "no pull under 700")
	T.eq(R.EscapePick(me, { { x = -1700, y = 0 } }, behind, home), nil, "out of cast range")
	T.eq(R.EscapePick(me, { { x = 1300, y = 0 } }, behind, home), nil, "past the enemy, away from home")
	T.eq(
		R.EscapePick(me, { { x = -1200, y = 0 } }, { { x = 400, y = 0 }, { x = -1100, y = 0 } }, home),
		nil,
		"one waits there"
	)
	T.eq(R.EscapePick(me, { { x = -1200, y = 0 } }, {}, home), nil, "no enemy known")
	-- The farthest one that helps; at about the same spot the hero.
	T.eq(R.EscapePick(me, { { x = -800, y = 0 }, { x = -1500, y = 0 } }, behind, home), 2)
	T.eq(R.EscapePick(me, { { x = -1250, y = 0 }, { x = -1200, y = 0, hero = true } }, behind, home), 2)
end)

T.test("tether: she breaks a tether only when the next one can go out", function()
	local R = load()
	T.eq(R.EscapeStep({ tethered = false, cooldown = 0, mana = 100, cost = 40 }), "cast")
	T.eq(R.EscapeStep({ tethered = true, breakReady = true, cooldown = 0, mana = 100, cost = 40 }), "break")
	T.eq(R.EscapeStep({ tethered = true, breakReady = false, cooldown = 0, mana = 100, cost = 40 }), nil)
	T.eq(R.EscapeStep({ tethered = true, breakReady = true, cooldown = 3, mana = 100, cost = 40 }), nil, "on cooldown")
	T.eq(R.EscapeStep({ tethered = true, breakReady = true, cooldown = 0, mana = 30, cost = 40 }), nil, "no mana")
end)

T.test("tether: after the pull a slow unit is let go", function()
	local R = load()
	T.eq(R.EscapeRelease({ hero = false, speed = 330, speedBefore = 400, running = true }), "slow")
	T.eq(
		R.EscapeRelease({ hero = false, speed = 420, speedBefore = 400, running = true }),
		nil,
		"it does not hold her back"
	)
	T.eq(R.EscapeRelease({ hero = false, speed = 420, speedBefore = 400, running = false }), "done")
	T.eq(
		R.EscapeRelease({ hero = true, speed = 420, speedBefore = 400, running = false }),
		nil,
		"a hero stays tethered"
	)
end)

T.test("tether: on a trip only an ally in trouble counts as a fight", function()
	local R = load()
	-- Hurt and in a hero fight: the trip gives way (tether it, follow it, keep a Relocate save possible).
	T.eq(R.AllyInTrouble(0.5, true), true)
	-- One harass hit on a healthy lane core: the pull goes on.
	T.eq(R.AllyInTrouble(0.95, true), false)
	-- Hurt but no hero near: the trip goes on (a tether from 700+ would latch Io off its camp).
	T.eq(R.AllyInTrouble(0.5, false), false)
	T.eq(R.AllyInTrouble(nil, true), false)
end)
