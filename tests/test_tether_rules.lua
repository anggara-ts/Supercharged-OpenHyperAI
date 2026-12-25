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

-- An ally's facts in lane: full HP and mana, no fight, Io with spare mana.
local function idle(over)
	local o = {
		ioLow = false,
		allyRetreating = false,
		allyHp = 1,
		allyMp = 1,
		allyFighting = false,
		allyHeroFight = false,
		ioMp = 0.95,
		ioHealing = false,
		laning = true,
	}
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return o
end

T.test("tether: in lane spare mana alone is no reason (live note 2026-12-24)", function()
	local R = load()
	T.eq(R.CastReason(idle()), nil, "full ally, Io with spare mana")
	T.eq(R.CastReason(idle({ allyHp = 0.85 })), "mana", "the ally can use the HP")
	T.eq(R.CastReason(idle({ allyMp = 0.5 })), "mana", "the ally can use the mana")
	local noPool = idle()
	noPool.allyMp = nil
	T.eq(R.CastReason(noPool), nil, "no mana pool, full HP")
	noPool.allyHp = 0.85
	T.eq(R.CastReason(noPool), "mana", "no mana pool, the HP counts")
	T.eq(R.CastReason(idle({ ioMp = 0.5, allyHp = 0.85 })), nil, "Io without spare mana")
	-- Outside the laning stage the old reason stays.
	T.eq(R.CastReason(idle({ laning = false })), "mana")
end)

T.test("tether: in lane a fight means heroes, not creeps", function()
	local R = load()
	-- The old test counted an ally hitting creeps (3+ enemy creeps within 200) as a fight.
	T.eq(R.CastReason(idle({ ioMp = 0.5, allyFighting = true })), nil, "a core farming the wave")
	T.eq(R.CastReason(idle({ ioMp = 0.5, allyFighting = true, allyHeroFight = true })), "fight")
	T.eq(R.CastReason(idle({ ioMp = 0.5, allyFighting = true, laning = false })), "fight", "after the laning stage")
end)

T.test("tether: hurt, healing and retreat reasons are kept", function()
	local R = load()
	T.eq(R.CastReason(idle({ allyHp = 0.6 })), "hurt")
	T.eq(R.CastReason(idle({ ioMp = 0.5, ioHealing = true })), "healing")
	T.eq(R.CastReason(idle({ ioLow = true, allyRetreating = true })), "retreat")
	T.eq(R.CastReason(idle({ ioLow = true, allyHp = 0.3 })), nil, "a low Io tethers only an ally that runs too")
end)

T.test("tether: a lane tether is kept while a reason holds, then let go after 10s", function()
	local R = load()
	T.eq(R.KeepReason(idle()), nil)
	T.eq(R.KeepReason(idle({ allyHp = 0.8 })), "hurt", "cast under 0.75, kept to 0.9")
	T.eq(R.KeepReason(idle({ allyMp = 0.6 })), "mana")
	T.eq(R.KeepReason(idle({ allyHeroFight = true })), "fight")
	T.eq(R.KeepReason(idle({ ioHealing = true })), "healing")
	T.eq(R.KeepReason(idle({ ioLow = true, allyRetreating = true })), "retreat")
	-- Every cast reason in lane keeps the tether at the moment of the cast.
	for _, over in ipairs({ { allyHp = 0.6 }, { allyHp = 0.85 }, { allyMp = 0.5 }, { allyHeroFight = true } }) do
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
