-- bots/lib/systems/rune_rules.lua (#32): the leftover-rune hold and the capped pick-up retries of mode_rune_generic.lua.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_clinkz" })
	return require(GetScriptDirectory() .. "/lib/systems/rune_rules")
end

T.test("rune rules: what counts as a leftover rune", function()
	local R = load()
	-- Game 063, 30:29: the bottom river spot read available, type -1, in vision, 29s into its cycle.
	T.eq(R.IsLeftover(true, -1, nil, true, 29), true, "available, no type, seen")
	T.eq(R.IsLeftover(true, 9, 9, true, 29), true, "RUNE_INVALID counts as no type")
	T.eq(R.IsLeftover(true, 5, nil, true, 29), false, "a typed rune (bounty) is a normal rune")
	T.eq(R.IsLeftover(false, -1, nil, true, 29), false, "missing")
	T.eq(R.IsLeftover(true, -1, nil, false, 29), false, "spot not in vision: the status is stale")
	-- Game 017: just after a spawn the type reads -1 before the rune shows.
	T.eq(R.IsLeftover(true, -1, nil, true, 3), false, "first 10s of the cycle")
end)

T.test("rune rules: passing grab leaves a rune to a closer ally only while it goes for it", function()
	local R = load()
	T.eq(R.PassingYield(false, false, false, 0), false, "no closer ally: take it")
	T.eq(R.PassingYield(true, true, false, 5), true, "a closer human always has it")
	T.eq(R.PassingYield(true, false, true, 5), true, "a closer bot in the rune mode has it")
	T.eq(R.PassingYield(true, false, false, 0.4), true, "a closer bot gets a second to switch to the rune mode")
	-- Game 066, 78:01: the closer allies kept chasing and nobody took the invisibility rune 357 away.
	T.eq(R.PassingYield(true, false, false, 1.2), false, "a closer bot still not in the rune mode after 1s gave it up")
end)

T.test("rune rules: leftover hold steps", function()
	local R = load()
	local hold = { t0 = 100 }
	T.eq(R.LeftoverStep(hold, 100.5, 80, true, false, false), "try", "the one pick-up order has its time")
	T.eq(R.LeftoverStep(hold, 102, 120, true, false, false), "walk", "then onto the spot")
	T.eq(R.LeftoverStep(hold, 102.5, 30, true, false, false), "hold", "on the spot")
	T.eq(R.HeldFor(hold, 104), 1.5, "held 1.5s")
	local phase, why = R.LeftoverStep(hold, 105.6, 30, true, false, false)
	T.eq(phase, "end", "3s on the spot ends it")
	T.eq(why, "held", "why=held")
	local _, gone = R.LeftoverStep({ t0 = 100 }, 101, 80, false, false, false)
	T.eq(gone, "taken", "the rune went (the order or the item mode took it)")
	local _, typed = R.LeftoverStep({ t0 = 100 }, 101, 80, true, true, false)
	T.eq(typed, "typed", "the type showed up: back to the normal pick-up")
	local _, fight = R.LeftoverStep({ t0 = 100 }, 101, 80, true, false, true)
	T.eq(fight, "fight", "enemy heroes at the spot")
	-- Never stuck: a bot that can't get onto the spot ends after GIVE_UP.
	local late, timeout = R.LeftoverStep({ t0 = 100 }, 100 + R.GIVE_UP + 0.1, 500, true, false, false)
	T.eq(late, "end", "timeout ends it")
	T.eq(timeout, "timeout", "why=timeout")
	-- Walking off the spot restarts the on-spot clock.
	local moved = { t0 = 100 }
	R.LeftoverStep(moved, 102, 30, true, false, false)
	R.LeftoverStep(moved, 103, 200, true, false, false)
	T.eq(moved.onSpotAt, nil, "off the spot: clock reset")
end)

T.test("rune rules: pick-up retries capped at 3, 1s apart", function()
	local R = load()
	local try = { n = 0 }
	local orders = 0
	-- Game 063: 19 orders in 3s at distance 0. Thinks every 0.1s for 5s.
	local failedAt
	for i = 0, 50 do
		local now = i * 0.1
		local step = R.PickupStep(try, now)
		if step == "order" then
			orders = orders + 1
			try.n = try.n + 1
			try.last = now
		elseif step == "fail" then
			failedAt = now
			break
		end
	end
	T.eq(orders, 3, "three orders")
	T.ok(
		failedAt ~= nil and failedAt >= 2.9 and failedAt <= 3.1,
		"fails 1s after the third order: " .. tostring(failedAt)
	)
end)

T.test("rune rules: the spawn hold window at a river spot", function()
	local R = load()
	-- Game 064, 2:00: Puck 475 from the top spot at the spawn.
	T.eq(R.SpawnHold(0.1, 475), true, "475 away at the spawn")
	T.eq(R.SpawnHold(-2, 590), true, "2s before the spawn, 590 away")
	T.eq(R.SpawnHold(-2.5, 300), false, "earlier: the normal walk desire")
	T.eq(R.SpawnHold(3, 500), true, "3s after the spawn")
	T.eq(R.SpawnHold(3.2, 500), false, "the hold ends 3s after the spawn")
	T.eq(R.SpawnHold(1, 700), false, "farther than 600")
	T.ok(R.SPAWN_HOLD_DESIRE > 0.56, "above laning's 0.54-0.56 in game 064")
end)

T.test("rune mode: a bot 475 from a river spot at the 2:00 spawn holds above laning (game 064)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	local ok, err = T.stub.load("mode_rune_generic")
	T.ok(ok, tostring(err))
	local bot = GetBot()
	local spot = bot:GetLocation() + Vector(475, 0, 0)
	bot._waterWalk = { id = 0, loc = spot, t0 = 120 }
	T.stub.time = 120.1
	local desire = GetDesire()
	T.near(desire, 0.6, 1e-9, "spawn hold desire")
	local started, ended = nil, nil
	T.stub.time = 121
	bot._loc = spot + Vector(250, 0, 0)
	GetDesire()
	for _, line in ipairs(T.stub.printed) do
		started = started or (string.find(line, "river%-spawn%-hold spot=0 dist=475 since=0%.1") and line)
		ended = ended or (string.find(line, "river%-spawn%-hold%-end why=on%-spot spot=0 dist=250 held=0%.9") and line)
	end
	T.ok(started ~= nil, "start line")
	T.ok(ended ~= nil, "end line: the on-spot stay takes over")
end)

T.test("rune rules: the water-rune walk desire by distance to the spot (game 065)", function()
	local R = load()
	-- Game 065, t=112.7: Puck 2188 from the top spot, the team's closest hero, walked at 0.53 and laning (0.56) won.
	T.eq(R.RiverWalkDesire(2188, 1, 0.525), 0.6, "closest on the team: 0.6 at any distance")
	T.eq(R.RiverWalkDesire(1846, 2, 0.525), 0.6, "within 2000: 0.6 even with an ally closer")
	T.eq(R.RiverWalkDesire(2100, 2, 0.525), 0.525, "farther and not the closest: the old desire")
	T.eq(R.RiverWalkDesire(2211, 1, 0.35), 0.6, "after the spawn (t=120.3, 2211 away): 0.6 too")
	T.eq(R.RiverWalkDesire(500, 3, 0.75), 0.75, "never lowers a higher desire")
	T.ok(R.RIVER_WALK_DESIRE > 0.56, "above laning's 0.56 in game 065")
end)

T.test("rune mode: the water walk before the spawn beats laning near the spot (game 065)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	local ok, err = T.stub.load("mode_rune_generic")
	T.ok(ok, tostring(err))
	local bot = GetBot()
	-- Every ally 1800-2000 from the spot (stub slots stand side by side): rank > 1, but within 2000.
	local spot = bot:GetLocation() + Vector(1900, 0, 0)
	bot._waterWalk = { id = 0, loc = spot, t0 = 120 }
	T.stub.time = 113
	T.near(GetDesire(), 0.6, 1e-9, "1900 away, 7s before the spawn")
	local line
	for _, printed in ipairs(T.stub.printed) do
		line = line or (string.find(printed, "river%-walk%-near spot=0 dist=1900 rank=%d des=0%.60") and printed)
	end
	T.ok(line ~= nil, "river-walk-near line")
	-- 2100 away with allies closer: the old pre-spawn desire.
	bot._waterWalk = { id = 0, loc = bot:GetLocation() + Vector(2100, 0, 0), t0 = 120 }
	T.ok(GetDesire() < 0.6, "2100 away, not the closest: below 0.6")
end)

T.test("rune rules: wisdom shrine trip and stand", function()
	local R = load()
	-- 7.42 game data: ability_xp_fountain radius 300; the shrine's RingRadius 100 stops a hero at ~140.
	T.ok(R.WISDOM_STAND < R.WISDOM_RADIUS and R.WISDOM_STAND > 140, "stand distance reachable and inside the radius")
	-- Game 068 t=428: Vengeful Spirit at dist=140, travel 0.4s, eta -8 read cant-arrive.
	-- Games 082-085: four bots reached the shrine at 139-140 as the window closed (`give-up why=window late=8`). On the
	-- shrine the window runs WISDOM_LATE_STAND longer, so the stand runs out.
	T.eq(R.WisdomTrip(140, 0.4, -8), "go", "on the shrine at the window end: stay for the stand")
	T.eq(R.WisdomTrip(140, 0.4, -5), "go", "on the shrine with 3s left: stay")
	T.eq(R.WisdomTrip(140, 0.4, -12), "go", "on the shrine 12s after the mark: still standing")
	T.eq(R.WisdomTrip(140, 0.4, -12.6), "window", "past the late stand: window")
	T.eq(R.WisdomTrip(300, 1, -8), "window", "not on the shrine at the window end: window")
	T.eq(R.WisdomStayAfter(140), R.WISDOM_STAY + R.WISDOM_LATE_STAND, "on the shrine: the longer window")
	T.eq(R.WisdomStayAfter(2000), R.WISDOM_STAY, "elsewhere: the 8s window")
	T.ok(R.WISDOM_LATE_STAND > R.WISDOM_COVER, "the late stand fits a whole stand")
	-- The mark a stand is for: the next one from 40s before it (games 083-085: `taken ... late=419` before the mark).
	T.eq(R.WisdomStandMark(836, 420), 840, "4s before the 14:00 mark: that mark")
	T.eq(R.WisdomStandMark(844, 420), 840, "after the mark: that mark")
	T.eq(R.WisdomStandMark(852, 420), 840, "12s after: still that mark")
	T.eq(R.WisdomStandMark(700, 420), 420, "far from the next mark: the last one")
	-- Phoenix, game 085: on the shrine from 835.5; the clock runs before the mark but nothing is done before it (the
	-- caller needs now >= mark), and at the mark it restarts.
	local mark = R.WisdomStandMark(835.5, 420)
	T.ok(835.5 < mark, "before the mark: the stand waits for it")
	T.eq(R.WisdomStandFrom(835.5, mark, 840.1), 840, "the mark passed: the stand counts from it")
	T.eq(R.WisdomTrip(7225, 24, 8), "cant-arrive", "24s walk with 16s left")
	T.eq(R.WisdomTrip(2000, 6, -7.5), "window", "under 1s left: the window, not the walk")
	T.eq(R.WisdomTrip(2679, 7, 12), "go", "7s walk with 20s left")
	-- The stand clock starts at the mark.
	T.eq(R.WisdomStandFrom(nil, 0, 412), 412, "first think on the shrine")
	T.eq(R.WisdomStandFrom(412, 0, 415), 412, "before the mark the clock keeps running")
	T.eq(R.WisdomStandFrom(412, 420, 420.1), 420, "the mark passed while standing: counts from the mark")
	T.eq(R.WisdomStandFrom(420, 420, 423), 420, "after the mark it stays")
end)

T.test("rune rules: a takeover claims the rune for the team", function()
	local R = load()
	-- Game 069 40:18-40:22: Vengeful Spirit, then Puck, then Zeus took the same rune over from each other.
	local claim = R.NextClaim(nil, "vengefulspirit", 2418, false)
	T.eq(R.ClaimedByOther(claim, "puck", 2419), true, "Puck leaves it to Vengeful Spirit")
	T.eq(R.ClaimedByOther(claim, "vengefulspirit", 2419), false, "not for the holder")
	claim = R.NextClaim(claim, "vengefulspirit", 2418.8, false)
	T.eq(claim.untilAt, 2418.8 + R.PASS_TAKE_FOR, "renewed within PASS_WAIT of the claim")
	claim = R.NextClaim(claim, "vengefulspirit", 2420, false)
	T.eq(claim.untilAt, 2418.8 + R.PASS_TAKE_FOR, "not in the rune mode after 1s: not renewed")
	T.eq(R.ClaimedByOther(claim, "zuus", 2422), false, "lapsed after 3s: Zeus may take it")
	claim = R.NextClaim(claim, "zuus", 2422, true)
	T.eq(claim.holder, "zuus", "a new holder once it lapsed")
	claim = R.NextClaim(claim, "zuus", 2424, true)
	T.eq(claim.untilAt, 2424 + R.PASS_TAKE_FOR, "renewed while in the rune mode")
end)

T.test(
	"rune rules: a Roshan-call skip hands the claim only to an ally who will take it (cursor review #190)",
	function()
		local R = load()
		-- Game 092, 28:14: Shadow Fiend 139 from the rune in the Roshan call takes it (the near take).
		T.eq(R.RoshanClaimHandOver(139, false, true), true, "within ROSHAN_NEAR: the near take")
		T.eq(R.RoshanClaimHandOver(R.ROSHAN_NEAR, false, true), true, "at ROSHAN_NEAR")
		T.eq(R.RoshanClaimHandOver(800, true, false), true, "in the rune mode: he is going")
		T.eq(
			R.RoshanClaimHandOver(800, false, true),
			false,
			"in the call beyond 300: he never takes it, no claim for him"
		)
		T.eq(R.RoshanClaimHandOver(139, false, false), false, "a bounty next to him in the call: he leaves it too")
		T.eq(R.RoshanClaimHandOver(nil, false, true), false, "no distance")
		-- Without the hand-over the old claim lapses and a third bot is free to take the rune.
		local claim = R.NextClaim(nil, "furion", 1694, false)
		T.eq(R.ClaimedByOther(claim, "lion", 1694 + R.PASS_TAKE_FOR + 0.1), false, "lapsed: Lion may take it")
	end
)

T.test("rune rules: XP gained from the XP still needed and the level", function()
	local R = load()
	local gain, leveled = R.XpGain(800, 10, 500, 10)
	T.eq(gain, 300, "same level: the drop")
	T.eq(leveled, false, "no level up")
	gain, leveled = R.XpGain(200, 10, 900, 11)
	T.eq(gain, 200, "level up: at least what was still needed")
	T.eq(leveled, true, "level up")
	T.eq((R.XpGain(500, 10, 500, 10)), 0, "nothing")
	T.eq((R.XpGain(nil, 10, 500, 10)), 0, "unknown start")
end)

T.test("rune rules: a shrine stand runs the countdown out", function()
	local R = load()
	-- Live game 2026-11-23: largo t=423 xp=+1 stood=0.3, winter_wyvern t=428 xp=+1 stood=1.2 left as "taken".
	T.eq(R.WisdomStandDone(0.3, 1, false), false, "0.3s with +1 XP: keep standing")
	T.eq(R.WisdomStandDone(1.2, 400, false), false, "a big gain before the 3s countdown is not the shrine's")
	local done, label = R.WisdomStandDone(3.6, 1, false)
	T.eq(done, true, "the countdown ran out")
	T.eq(label, "covered", "+1 XP: covered")
	done, label = R.WisdomStandDone(3.6, R.WISDOM_BIG_XP, false)
	T.eq(label, "taken", "a big gain: taken")
	done, label = R.WisdomStandDone(3.6, 20, true)
	T.eq(label, "taken", "a level up: taken")
end)

T.test("rune rules: the lotus stand ends a second after the lotus is taken", function()
	local R = load()
	local state = { base = 0 }
	T.eq(R.LotusTakeStep(state, 0, 180), "wait", "no lotus yet")
	T.eq(R.LotusTakeStep(state, 1, 181.5), "wait", "just taken: a second one may come 0.45s later")
	T.eq(R.LotusTakeStep(state, 2, 182), "wait", "a second one came")
	local step, after, gap = R.LotusTakeStep(state, 2, 183)
	T.eq(step, "leave", "nothing for 1s: leave")
	T.eq(after, 1.5, "1.5s after the first lotus")
	T.eq(gap, 1, "1s after the last one")
	-- Game 084 t=2706, Lone Druid's bear took five lotuses' worth in a row: after= counts from the first, gap= from the
	-- last.
	local bear = { base = 0 }
	local t = 2701.6
	for value = 1, 5 do
		T.eq(R.LotusTakeStep(bear, value, t), "wait", "lotus " .. value .. " taken: wait for another")
		t = t + 0.45
	end
	local bstep, bafter, bgap
	repeat
		t = t + 0.1
		bstep, bafter, bgap = R.LotusTakeStep(bear, 5, t)
	until bstep == "leave"
	T.ok(bafter > 2, "after= over 2 for five lotuses")
	T.ok(bgap < 1.2, "gap= about 1s")
	local eaten = { base = 2 }
	T.eq(R.LotusTakeStep(eaten, 1, 190), "wait", "one eaten while standing is no lotus taken")
	T.eq(eaten.base, 1, "the base follows it down")
end)

T.test("rune rules: a lotus taken in an earlier spawn is not read as just taken", function()
	-- Game 128: Keeper took the 6:00 lotus at 366.8 and his trip ended at 367 (why=room) before the take step's second
	-- ran out; on the walk-in for the 9:00 spawn (t=536) the old state read `taken-leave gap=169.2 value=0`.
	local R = load()
	local pool = { x = 7504, y = -4405 }
	T.eq(R.LotusSpawnKey(366.8, 180), 360, "the 6:00 spawn")
	T.eq(R.LotusSpawnKey(536, 180), 540, "the walk-in at 8:56 is for the 9:00 spawn")
	local take, new = R.LotusTakeFor(nil, R.LotusSpawnKey(365, 180), pool, 0)
	T.ok(new, "a new state at the first think")
	R.LotusTakeStep(take, 0, 365)
	T.eq(R.LotusTakeStep(take, 1, 366.8), "wait", "the 6:00 lotus taken")
	-- the trip ends here (why=room); the state is left behind
	take, new = R.LotusTakeFor(take, R.LotusSpawnKey(536, 180), pool, 0)
	T.ok(new, "the 9:00 walk-in starts a new state")
	T.eq(R.LotusTakeStep(take, 0, 536), "wait", "no leave before the spawn")
	T.eq(R.LotusTakeStep(take, 0, 540), "wait", "still none at the spawn")
	T.eq(R.LotusTakeStep(take, 1, 544.1), "wait", "the 9:00 lotus taken")
	local step, _, gap = R.LotusTakeStep(take, 1, 545.1)
	T.eq(step, "leave", "leaves a second later")
	T.near(gap, 1, 1e-6, "gap=1")
	-- A hold paused for retreat and resumed in the same spawn keeps its state: it still leaves on time.
	local same, again = R.LotusTakeFor(take, R.LotusSpawnKey(546, 180), pool, 1)
	T.ok(same == take and not again, "same spawn and pool: the same state")
	-- Another pool is a new state.
	local other, fresh = R.LotusTakeFor(take, R.LotusSpawnKey(546, 180), { x = -7548, y = 4209 }, 1)
	T.ok(other ~= take and fresh, "another pool: a new state")
end)

T.test("rune rules: a new lotus trip in the same spawn does not read the last trip's lotus (game 129)", function()
	-- Game 129: Keeper took the 9:00 lotus at 539.5, the trip ended at 540 (why=room) and she ate it; the trip that
	-- opened at 543 printed `taken-leave after=5.5 gap=5.5 value=0` at 545.0.
	local R = load()
	local pool = { x = 7504, y = -4405 }
	local take = R.LotusTakeFor(nil, R.LotusSpawnKey(538.3, 180), pool, 0)
	R.LotusTakeStep(take, 0, 538.3)
	T.eq(R.LotusTakeStep(take, 1, 539.5), "wait", "the 9:00 lotus taken")
	-- the desire ends the trip at 540 (why=room): the state is not kept
	T.eq(R.LotusTakeKeep("room", false), false, "a finished trip drops its state")
	take = nil
	local new
	take, new = R.LotusTakeFor(take, R.LotusSpawnKey(545, 180), pool, 0)
	T.ok(new, "the trip from 543 starts a new state, same spawn and pool")
	T.eq(R.LotusTakeStep(take, 0, 545), "wait", "no leave at 545 with the lotus eaten")
	T.eq(R.LotusTakeStep(take, 0, 547), "wait", "nor later without a new lotus")
	-- A retreat pause keeps the state: the resumed hold leaves a second after its lotus.
	T.eq(R.LotusTakeKeep("retreat-yield", true), true, "the pause itself")
	T.eq(R.LotusTakeKeep("low-hp", true), true, "another reason while the pause of this spawn is on")
	T.eq(R.LotusTakeKeep("skip", false), false, "skip after the take")
	local held = R.LotusTakeFor(nil, R.LotusSpawnKey(538, 180), pool, 0)
	R.LotusTakeStep(held, 1, 539.5)
	local kept = R.LotusTakeFor(held, R.LotusSpawnKey(541, 180), pool, 1)
	T.ok(kept == held, "kept through the pause")
	T.eq(R.LotusTakeStep(kept, 1, 541), "leave", "and the resumed hold leaves")
end)

T.test("rune rules: an ally's lotus take empties the pool for the team (live game 131)", function()
	-- Live game 131, 6:00: Templar Assassin took the top lotus (`stand-result result=taken` at 361.7, `taken-leave
	-- after=1.0` at 362.7); Dazzle walked on and read `stand-result result=gone late=23.3` at 383.3.
	local R = load()
	local top = { x = -7548, y = 4209 }
	local bottom = { x = 7504, y = -4405 }
	T.eq(R.LotusPoolSide(top), "top", "top pool")
	T.eq(R.LotusPoolSide(bottom), "bot", "bottom pool")
	local records = {}
	-- No record: the spawns since the game start (an upper bound: enemy takes are not seen).
	T.eq(R.LotusStock(nil, R.LotusSpawnKey(170, 180), 180), 1, "3:00 spawn, nobody took one: 1")
	T.eq(R.LotusStock(nil, R.LotusSpawnKey(140, 180), 180), 0, "before the walk window of 3:00: nothing yet")
	-- Dazzle took the 3:00 lotus in game 131 (181.7) and left at 182.8: the record's mark is the last spawn, 180.
	local mark3 = math.floor(182.8 / 180) * 180
	R.LotusNoteEmptied(records, top, mark3, 1, "dazzle", 182.8)
	T.eq(R.LotusStock(records.top, R.LotusSpawnKey(350, 180), 180), 1, "6:00: one since Dazzle's take")
	-- TA's take at 6:00: emptied at 360.
	local mark6 = math.floor(362.7 / 180) * 180
	T.eq(mark6, 360, "the record mark is the 6:00 spawn")
	local rec = R.LotusNoteEmptied(records, top, mark6, 1, "templar_assassin", 362.7)
	T.eq(rec.by, "templar_assassin", "TA's record")
	for _, t in ipairs({ 362.7, 366, 379, 383.3 }) do
		local key = R.LotusSpawnKey(t, 180)
		T.eq(R.LotusStock(records.top, key, 180), 0, "stock 0 at t=" .. t)
		T.ok(R.LotusAllyTook(records.top, key, 180), "Dazzle drops the trip at t=" .. t)
	end
	-- The walk-in for the 9:00 spawn (t=530: key 540) is not dropped: one lotus by then.
	T.eq(R.LotusSpawnKey(530, 180), 540, "t=530 is for 9:00")
	T.eq(R.LotusStock(records.top, R.LotusSpawnKey(530, 180), 180), 1, "9:00: one")
	T.ok(not R.LotusAllyTook(records.top, R.LotusSpawnKey(530, 180), 180), "the 9:00 trip goes")
	-- Dazzle's own stand that found nothing at 383.3 keeps TA's take record for the same spawn.
	T.ok(R.LotusNoteEmptied(records, top, 360, 0, nil, 383.3) == rec, "a gone at the same mark keeps the take")
	-- An older record never replaces a newer one.
	T.ok(R.LotusNoteEmptied(records, top, 180, 1, "dazzle", 400) == rec, "older mark ignored")
	-- A stand that found nothing (no by=) is a stock baseline, not an ally take: no ally-took skip.
	local gone = R.LotusNoteEmptied(records, bottom, 360, 0, nil, 362.7)
	T.eq(R.LotusStock(gone, R.LotusSpawnKey(363, 180), 180), 0, "bottom empty at 6:00")
	T.ok(not R.LotusAllyTook(gone, R.LotusSpawnKey(363, 180), 180), "the failed-stand skip stays the fallback")
	T.eq(R.LotusStock(gone, R.LotusSpawnKey(530, 180), 180), 1, "and 9:00 counts one, not three")
	-- A leftover lotus taken just before a spawn does not empty that spawn: the mark is floor(now), not the key.
	local early = {}
	local leftover = R.LotusNoteEmptied(early, top, math.floor(352 / 180) * 180, 1, "dazzle", 352)
	T.eq(R.LotusSpawnKey(352, 180), 360, "t=352 is the 6:00 walk window")
	T.eq(R.LotusStock(leftover, 360, 180), 1, "the 6:00 lotus is still to come")
	-- A record newer than the key (another test or game) is ignored.
	T.eq(R.LotusStock({ mark = 900, by = "x" }, 360, 180), 2, "a stale future record is ignored")
end)

T.test("rune rules: a pool missed at 3:00 holds 2 at 6:00 and the taker stays for both (live game 131)", function()
	local R = load()
	T.eq(R.LotusStock(nil, 360, 180), 2, "nobody took the 3:00 lotus: 2 at 6:00")
	T.eq(R.LotusStock(nil, 1800, 180), R.LOTUS_STOCK_CAP, "capped (the pool's maximum is unverified)")
	local stock = R.LotusStock(nil, 360, 180)
	local take = { base = 0 }
	T.eq(R.LotusTakeStep(take, 0, 358, stock), "wait", "in the pool before the first lotus")
	T.eq(R.LotusTakeStep(take, 1, 361.5, stock), "wait", "first lotus (first_lotus_pickup_time 1.5)")
	-- 1.0s with no second lotus would end a one-lotus stand; with 2 estimated it still waits.
	T.eq(R.LotusTakeStep(take, 1, 362.6, stock), "wait", "no taken-leave after the first while one more remains")
	T.eq(R.LotusTakeStep(take, 2, 362.8, stock), "wait", "the second lotus")
	T.eq(take.taken, 2, "two taken")
	local step = R.LotusTakeStep(take, 2, 363.9, stock)
	T.eq(step, "leave", "both taken: leaves a second after the last")
	-- The estimate is an upper bound: if an enemy took one, the stand still ends on the longer timer.
	local short = { base = 0 }
	R.LotusTakeStep(short, 1, 361.5, 2)
	T.eq(R.LotusTakeStep(short, 1, 362.6, 2), "wait", "waits past 1s")
	T.eq(R.LotusTakeStep(short, 1, 361.5 + R.LOTUS_STOCK_WAIT, 2), "leave", "and leaves after LOTUS_STOCK_WAIT")
	-- A merge into a Great Healing Lotus (value 2 -> 3) still counts one.
	local merge = { base = 2 }
	R.LotusTakeStep(merge, 3, 400, 1)
	T.eq(merge.taken, 1, "a merge counts one lotus")
end)

T.test("path fight: a lane creep with no location is skipped, not a crash (game 129)", function()
	-- Game 129, 6:03: `[SHy-ERROR] ... winter_wyvern RUNE_Think: map_objectives.lua:783: attempt to index local 'cpos'
	-- (a nil value)`: a lane creep that IsAlive returned no location on the walk to the shrine.
	T.stub.reset({ hero = "npc_dota_hero_winter_wyvern", time = 363 })
	local MapObjectives = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
	local bot = GetBot()
	local ghost = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee" })
	ghost.GetLocation = function()
		return nil
	end
	local gone = T.stub.newUnit({ name = "npc_dota_creep_badguys_ranged" })
	gone.IsNull = function()
		return true
	end
	bot.GetNearbyLaneCreeps = function()
		return { ghost, gone }
	end
	local loc = bot:GetLocation() + Vector(2000, 0, 0)
	local ok, result = pcall(MapObjectives.PathFight, bot, loc, "wisdom", 2000)
	T.ok(ok, "no error: " .. tostring(result))
	T.eq(result, false, "nothing to fight: the walk goes on")
end)

T.test("rune rules: lotus value counts the tiers, so a merging pickup still rises", function()
	local R = load()
	T.eq(R.LotusValue({}), 0, "no lotus")
	T.eq(R.LotusValue({ { name = "item_famango", charges = 2 } }), 2, "two Healing Lotuses")
	-- A third lotus merges three Healing Lotuses into one Great (the recipe consumes the charges): 2 -> 3, not 2 -> 1.
	T.eq(R.LotusValue({ { name = "item_great_famango", charges = 1 } }), 3, "one Great Healing Lotus")
	T.eq(
		R.LotusValue({ { name = "item_greater_famango", charges = 1 }, { name = "item_tango", charges = 3 } }),
		6,
		"other items don't count"
	)
end)

-- Runs a stand from 'from' to 'to' in 0.1s thinks at one distance; returns the first result that isn't "wait" (or
-- "wait"), the time it came, and stood / held.
local function standRun(R, stand, from, to, value, dist, contested, speed)
	local t = from
	local result, stood, held, walked = R.LotusStandStep(stand, t, value, dist, contested, speed)
	while result == "wait" and t < to - 1e-6 do
		t = t + 0.1
		result, stood, held, walked = R.LotusStandStep(stand, t, value, dist, contested, speed)
	end
	return result, t, stood, held, walked
end

T.test("rune rules: the lotus stand reads taken or gone from the bot's own lotuses (game 074)", function()
	local R = load()
	-- Game 074, 6:00: Winter Wyvern in the pool (132) from 357.5, the lotus came at 361.4.
	local stand = R.NewLotusStand(360, 0)
	T.eq(R.LotusStandStep(stand, 357.5, 0, 132, false), "wait", "before the spawn")
	T.eq(standRun(R, stand, 360, 361.3, 0, 132, false), "wait", "1.3s stood, no lotus yet")
	local result, stood = R.LotusStandStep(stand, 361.4, 1, 132, false)
	T.eq(result, "taken", "a lotus came")
	T.ok(stood < R.LOTUS_STAND_WAIT, "taken before the wait ran out")
	T.eq(R.LotusStandStep(stand, 361.5, 0, 132, false), "taken", "the result stays (eaten right after)")

	-- Game 074, 3:00: in the pool from 176.9, someone else took the spawn. The stand now ends 2.5s after the mark
	-- instead of the 45s window (she stood and fought there until she died at 199).
	local gone = R.NewLotusStand(180, 0)
	R.LotusStandStep(gone, 176.9, 0, 132, false)
	local res, at = standRun(R, gone, 180, 190, 0, 132, false)
	T.eq(res, "gone", "no lotus: gone")
	T.near(at, 180 + R.LOTUS_STAND_WAIT, 0.15, "gone 2.5s after the spawn")
	local contested = R.NewLotusStand(180, 0)
	res, at = standRun(R, contested, 180, 190, 0, 132, true)
	T.eq(res, "gone", "contested: gone too")
	T.near(at, 180 + R.LOTUS_STAND_WAIT_CONTESTED, 0.15, "an enemy hero in the pool: 3.5s")
	-- An eaten lotus is no pickup.
	local eaten = R.NewLotusStand(180, 2)
	T.eq(R.LotusStandStep(eaten, 180, 1, 132, false), "wait", "ate one")
	T.eq(R.LotusStandStep(eaten, 180.1, 2, 132, false), "taken", "and picked one: taken")
end)

T.test("rune rules: lotus stand time counts in the pluck ring only, keeps across a push-out, and has a cap", function()
	local R = load()
	-- Game 074 3:00: pushed out to 456 at t=186, back in the pool later.
	local stand = R.NewLotusStand(180, 0)
	standRun(R, stand, 180, 181, 0, 132, false) -- 1s in the ring
	standRun(R, stand, 181.1, 183, 0, 456, false) -- pushed out: not counted
	standRun(R, stand, 183.1, 184, 0, 250, false) -- fighting in the area but outside the ring: not counted
	local result, _, stood = standRun(R, stand, 184.1, 184.5, 0, 132, false)
	T.eq(result, "wait", "1.5s stood in the ring")
	T.near(stood, 1.5, 0.05, "time out of the ring doesn't count, the count keeps across it")
	-- A long gap (another mode won) adds nothing.
	local gap = R.NewLotusStand(180, 0)
	R.LotusStandStep(gap, 180, 0, 132, false)
	local _, _, gapStood, gapHeld = standRun(R, gap, 185, 185, 0, 132, false)
	T.eq(gapStood, 0, "a 5s gap (another mode, a retreat pause) is not standing")
	T.eq(gapHeld, 5, "held is wall time (the cap)")
	-- Never arriving: the walk's own limit ends it ((500 - 200) / 300 + 3 = 4 s of walking within 800; game 187 fix).
	local away = R.NewLotusStand(180, 0)
	T.eq(standRun(R, away, 185, 186, 0, 1300, false), "wait", "walking, not near yet")
	local capped, at, _, held, walked = standRun(R, away, 186.1, 200, 0, 500, false)
	T.eq(capped, "cap", "4s walking within 800 without arriving: cap")
	T.near(at, 190.1, 0.15, "the walk limit, 4s after it came within 800")
	T.eq(held, 0, "never arrived: no stand time")
	T.near(walked, 4, 0.15, "walked= is the walk limit")
	-- Taken but never leaving (the take step missed it): the cap still ends it.
	local taken = R.NewLotusStand(180, 0)
	T.eq(R.LotusStandStep(taken, 180, 1, 132, false), "taken", "taken at once")
	local after, t = "taken", 180
	while after == "taken" and t < 195 do
		t = t + 0.1
		after = R.LotusStandStep(taken, t, 1, 320, false)
	end
	T.eq(after, "cap", "held 10s more after taken: cap")
	T.near(t, 190, 0.15, "10s after the stand began")
end)

-- Game 187, t=274.6: Bex came within 800 of the top pool at 264.5 (575 away), the wave and the laning mode took her back
-- to 1661, and she walked in again from 272. The old cap (10 s of wall time from 264.5) ended the stand at 437 before she
-- ever stood in the pool (`stand-result result=cap stood=0.0 held=10.1 dist=437`). Now the walk has its own limit, restarted
-- on the second walk in, and the stand cap counts from the arrival.
T.test("rune rules: the lotus stand cap counts from the arrival, the walk has its own limit (game 187)", function()
	local R = load()
	local stand = R.NewLotusStand(180, 0)
	T.eq(standRun(R, stand, 264.5, 265, 0, 575, false, 300), "wait", "first walk in")
	T.eq(standRun(R, stand, 265.1, 273.9, 0, 1661, false, 300), "wait", "taken back to the lane: no walk time")
	-- Walking in again from 700 at 300 move speed (30 a 0.1 s think): (700 - 200) / 300 + 3 = 4.7 s allowed. The old cap
	-- (10 s of wall time from 264.5) would have ended it at 274.5, half way in.
	local t = 274
	local walked = 0
	for dist = 700, 210, -30 do
		local result, _, _, w = R.LotusStandStep(stand, t, 0, dist, false, 300)
		walked = w
		T.eq(result, "wait", "walking in at " .. dist)
		t = t + 0.1
	end
	T.ok(t > 275.5, "walked past the old cap time: " .. t)
	local res, at, stood = standRun(R, stand, t, t + 5, 0, 132, false, 300)
	T.eq(res, "gone", "she stood in the pool and nothing came: gone, not cap")
	T.near(stood, R.LOTUS_STAND_WAIT, 0.15, "stood the wait")
	T.ok(at > 274.6, "ended after the old cap")
	T.ok(walked < 4.7, "the second walk stayed inside its limit: " .. walked)
end)

-- Game 242, t=541.8: Bloodseeker's `stand-result result=taken value=0->1 walked=0.3 stood=0.9 held=1.1 dist=131 stock=3`,
-- then at 543 `lane-busy=true why=wave:3/2` and `lane-busy defer`: the lane hold returned no desire and he left the pool
-- after one lotus, with no taken-leave line. A live stand now lets him finish (MapObjectives.LotusStandHoldsLane).
T.test("rune rules: a bot mid-stand in the pool is live for the lane-busy hold (game 242)", function()
	local R = load()
	local stand = R.NewLotusStand(540, 0)
	T.eq(R.LotusSpawnKey(536.1, 180), 540, "the walk-in at 536 is for the 9:00 spawn")
	T.eq(R.LotusStandStep(stand, 536.1, 0, 183, false, 300), "wait", "in the pool before the spawn")
	T.ok(not R.LotusStandLive(stand, 540, 536.1, 183), "not arrived before the spawn: no exemption")
	T.eq(R.LotusStandStep(stand, 540.4, 0, 400, false, 300), "wait", "walking back in after the spawn")
	T.eq(R.LotusStandStep(stand, 540.7, 0, 180, false, 300), "wait", "arrived")
	T.eq(standRun(R, stand, 540.8, 541.7, 0, 131, false, 300), "wait", "standing, no lotus yet")
	T.eq(R.LotusStandStep(stand, 541.8, 1, 131, false, 300), "taken", "the first lotus")
	-- t=543: the lane reads busy. Same spawn key, in the pool, the cap not out: live.
	local key = R.LotusSpawnKey(543, 180)
	T.eq(key, 540, "t=543 is still the 9:00 spawn")
	T.ok(R.LotusStandLive(stand, key, 543, 131), "taken, waiting for the next lotus: the lane hold lets him stay")
	T.ok(not R.LotusStandLive(stand, key, 543, 450), "out of the pool area: the lane hold applies")
	T.ok(not R.LotusStandLive(stand, key, 550.8, 131), "the cap ran out 10 s after the arrival: the hold applies")
	T.ok(not R.LotusStandLive(stand, 720, 700, 131), "another spawn's key: not live")
	local gone = R.NewLotusStand(540, 0)
	R.LotusStandStep(gone, 540, 0, 132, false)
	standRun(R, gone, 540.1, 545, 0, 132, false)
	T.eq(gone.result, "gone", "stood and nothing came")
	T.ok(not R.LotusStandLive(gone, 540, 543, 132), "a stand that read gone is over")
	T.ok(not R.LotusStandLive(nil, 540, 543, 132), "no stand")
end)

-- Game 241: Primal Beast held the top pool for the 12:00 spawn (arrived 720.1, stood=1.0), the lane hold took him off at
-- 721, he teleported to the bottom lane at 734, and on a pass-by at 805.7 (the spawn key reads 720 until 868) the old
-- stand gave `stand-result result=cap stood=1.0 held=85.6 dist=792`. Game 239: Techies arrived at 582.8, stood 2.4 s, the
-- 45 s window closed at 585, and his pass-by at 651.7 read `held=68.9`.
T.test("rune rules: a stand walked off is left, a later visit starts a new one (games 239, 241)", function()
	local R = load()
	local function primal()
		local stand = R.NewLotusStand(720, 0)
		T.eq(R.LotusStandStep(stand, 719.5, 0, 132, false, 300), "wait", "do=hold before the spawn")
		T.eq(standRun(R, stand, 720.1, 721.0, 0, 132, false, 300), "wait", "stood about a second")
		T.near(stand.arrivedAt, 720.1, 1e-6, "arrived at 720.1")
		return stand
	end
	-- The old reading, for the record: the same stand at 805.7 caps with the old arrival.
	local old = primal()
	local result, _, held = R.LotusStandStep(old, 805.7, 0, 792, false, 300)
	T.eq(result, "cap", "the old stand caps on the pass-by")
	T.near(held, 85.6, 1e-6, "with held=85.6")
	-- Now: checks while he is in the pool keep it; the desire's check after he left drops it.
	local stand = primal()
	T.eq(R.LotusStandLeft(stand, 720.5, 132, false), false, "in the pool")
	T.eq(R.LotusStandLeft(stand, 721.0, 132, false), false, "in the pool at 721")
	T.eq(R.LotusStandLeft(stand, 722.9, 1400, false), false, "1.9 s out: not yet")
	local left, usedCap = R.LotusStandLeft(stand, 737, 8775, false)
	T.eq(left, true, "16 s since he was last seen in the pool: left")
	T.eq(usedCap, false, "he left before its cap: a later visit may come")
	-- No check ran while he was away (the rune desire returned early): the stand is still left when it is next read,
	-- from where he is now, in the pool or not.
	local unseen = primal()
	R.LotusStandLeft(unseen, 721.0, 132, false)
	T.eq(R.LotusStandLeft(unseen, 805.7, 792, false), true, "read again at 805.7, 792 away: left")
	local inPool = primal()
	R.LotusStandLeft(inPool, 721.0, 132, false)
	T.eq(R.LotusStandLeft(inPool, 805.7, 132, false), true, "read again only once he is back in the pool: left too")
	-- The new stand of the pass-by: its own walk and arrival, so its result reads held= under the cap.
	local again = R.NewLotusStand(R.LotusSpawnKey(805.7, 180), 0)
	T.eq(again.mark, 720, "the same spawn")
	T.eq(R.LotusStandStep(again, 805.7, 0, 792, false, 300), "wait", "walking in")
	local t = 805.8
	for dist = 762, 202, -30 do
		R.LotusStandStep(again, t, 0, dist, false, 300)
		t = t + 0.1
	end
	local res, _, _, newHeld = standRun(R, again, t, t + 12, 0, 132, false, 300)
	T.eq(res, "gone", "he stood in the pool and nothing came")
	T.ok(newHeld <= R.LOTUS_HOLD_CAP + 0.5, "held= counts from this visit's arrival: " .. newHeld)
	-- Techies (game 239): arrived at 582.8, stood 2.4 s, the window closed; out of the pool by 588. In game the check runs
	-- before every stand think (MapObjectives.LotusStandThink), as here.
	local techies = R.NewLotusStand(540, 0)
	local tt = 582.8
	while tt <= 585.2 + 1e-6 do
		T.eq(R.LotusStandLeft(techies, tt, 132, false), false, "standing in the pool at " .. tt)
		R.LotusStandStep(techies, tt, 0, 132, false, 300)
		tt = tt + 0.1
	end
	T.ok(techies.result == nil and techies.stood < R.LOTUS_STAND_WAIT, "2.4 s stood, under the 2.5 s wait")
	T.eq(R.LotusStandLeft(techies, 586.5, 600, false), false, "1.3 s out")
	left, usedCap = R.LotusStandLeft(techies, 588, 1200, false)
	T.eq(left, true, "2.8 s out of the pool: left")
	T.eq(usedCap, false, "before its cap")
end)

T.test("rune rules: a short step out, a retreat pause and a stood-out cap do not start a new stand", function()
	local R = load()
	local function arrived(at)
		local stand = R.NewLotusStand(180, 0)
		R.LotusStandStep(stand, at, 0, 132, false, 300)
		return stand
	end
	-- Chasing a creep out of the area for under 2 s keeps the stand (and its arrival clock).
	local step = arrived(180.2)
	T.eq(R.LotusStandLeft(step, 181.0, 132, false), false, "in the pool")
	T.eq(R.LotusStandLeft(step, 181.5, 450, false), false, "stepped out")
	T.eq(R.LotusStandLeft(step, 182.9, 450, false), false, "1.9 s out")
	T.eq(R.LotusStandLeft(step, 183.0, 132, false), false, "back in")
	T.eq(R.LotusStandLeft(step, 184.9, 450, false), false, "out again, 1.9 s from the last time in")
	-- A retreat pause keeps it however far and long (LotusYieldStep decides the pause).
	local paused = arrived(180.2)
	for t = 181, 195 do
		T.eq(R.LotusStandLeft(paused, t, 1500, true), false, "paused for retreat at " .. t)
	end
	T.eq(R.LotusStandLeft(paused, 196, 132, false), false, "the resumed hold keeps the stand")
	T.near(paused.arrivedAt, 180.2, 1e-6, "and its arrival (the cap still counts from it)")
	-- It stood its whole cap near the pool in another mode, then walked off: left, and the spawn is skipped.
	local outlasted = arrived(180.2)
	for t = 180.5, 191, 0.5 do
		R.LotusStandLeft(outlasted, t, 132, false)
	end
	local left, usedCap = R.LotusStandLeft(outlasted, 193.5, 1200, false)
	T.eq(left, true, "walked off after the cap")
	T.eq(usedCap, true, "it had stood the cap out: skip the spawn")
	-- A result of its own is kept (gone / cap are the spawn's skip); no arrival, nothing to leave.
	local gone = arrived(180)
	gone.result = "gone"
	T.eq(R.LotusStandLeft(gone, 200, 3000, false), false, "gone stays")
	T.eq(R.LotusStandLeft(R.NewLotusStand(180, 0), 200, 3000, false), false, "never arrived")
	T.eq(R.LotusStandLeft(nil, 200, 3000, false), false, "no stand")
	-- Dead (no distance): left once 2 s have passed.
	local dead = arrived(180.2)
	R.LotusStandLeft(dead, 181, 132, false)
	T.eq(R.LotusStandLeft(dead, 182, nil, false), false, "just died")
	T.eq(R.LotusStandLeft(dead, 183.5, nil, false), true, "dead for over 2 s: left")
end)

local function countPrinted(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("lotus stand: the lane hold lets a bot in the pool finish; a stand walked off is dropped (game 242)", function()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 541.8 })
	local MapObjectives = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
	local R = require(GetScriptDirectory() .. "/lib/systems/rune_rules")
	local bot = GetBot()
	local pool = bot:GetLocation() + Vector(131, 0, 0)
	-- Game 242 t=541.8: in the pool, the first lotus of stock=3 taken (the stand think saw him there last at 541.8).
	local stand = R.NewLotusStand(540, 0)
	stand.pool = pool
	stand.arrivedAt = 540.7
	stand.nearAt = 541.8
	stand.result = "taken"
	bot._lotusStand = stand
	bot._lotusTake = { key = 540, pool = pool, base = 1, taken = 1, lastRise = 541.8, first = 541.8 }
	T.stub.printed = {}
	T.stub.time = 543
	T.ok(MapObjectives.LotusStandHoldsLane(bot), "t=543, in the pool after one lotus: the lane hold lets him stay")
	T.stub.time = 543.1
	T.ok(MapObjectives.LotusStandHoldsLane(bot), "and on the next think")
	T.eq(countPrinted("lane-busy-stay result=taken"), 1, "one lane-busy-stay line per stand")
	-- His own take ended (taken-leave sets the skip): the lane hold applies again.
	bot._lotusSkipMark = 540
	T.ok(not MapObjectives.LotusStandHoldsLane(bot), "the take is over: the lane hold applies")
	bot._lotusSkipMark = nil
	-- Another mode takes him off: 2 s after he was last seen in the pool, the stand and its take state go.
	bot._loc = pool + Vector(1500, 0, 0)
	T.stub.time = 544
	T.ok(not MapObjectives.LotusStandHoldsLane(bot), "out of the pool: the lane hold applies")
	T.ok(not MapObjectives.LotusStandLeftCheck(bot), "0.9 s out: the stand is kept")
	T.ok(bot._lotusStand == stand, "still there")
	T.stub.time = 545.5
	T.ok(MapObjectives.LotusStandLeftCheck(bot), "2.4 s out: left")
	T.eq(bot._lotusStand, nil, "the stand is dropped")
	T.eq(bot._lotusTake, nil, "and the take state of its spawn")
	T.eq(bot._lotusSkipMark, nil, "left before its cap: no skip, a later visit may come")
	T.eq(countPrinted("stand-end why=left end=open result=taken"), 1, "one stand-end why=left line")
	T.ok(not MapObjectives.LotusStandLeftCheck(bot), "nothing left to drop")
end)

T.test("rune rules: the lotus hold gives way when retreat asks (game 074)", function()
	local R = load()
	-- Game 074 retreat desires while Leshrac hit Winter Wyvern at the pool: 0.30 (t=184), 0.34, 0.40 (t=193), 0.61.
	T.eq(R.LotusHoldYields(0.297), true, "0.30 as printed: yield")
	T.eq(R.LotusHoldYields(0.34), true, "0.34: yield")
	T.eq(R.LotusHoldYields(0.40), true, "0.40: yield")
	T.eq(R.LotusHoldYields(0.61), true, "0.61: yield")
	T.eq(R.LotusHoldYields(0.18), false, "a healthy bot with an enemy near: hold")
	T.eq(R.LotusHoldYields(nil), false, "no fresh retreat desire: hold")
end)

T.test("rune rules: the lotus hold pauses for retreat and resumes while the spawn is open (game 074)", function()
	local R = load()
	-- Game 074, Winter Wyvern at the bottom pool: retreat 0.30 at t=184, 0.34, then (assumed) back under the line,
	-- 0.40 at t=193 and 0.61 at t=196.
	local state = {}
	T.eq(R.LotusYieldStep(state, 0.297, true, false), "yield-start", "t=184 retreat 0.30: pause the hold")
	T.eq(R.LotusYieldStep(state, 0.34, true, false), "yield", "0.34: still paused")
	T.eq(R.LotusYieldStep(state, 0.18, true, false), "resume", "retreat back under the line: hold again")
	T.eq(R.LotusYieldStep(state, 0.18, true, false), "hold", "holding")
	T.eq(R.LotusYieldStep(state, 0.40, true, false), "yield-start", "t=193 retreat 0.40: pause again")
	T.eq(R.LotusYieldStep(state, 0.61, true, false), "yield", "t=196 retreat 0.61: paused")
	T.eq(R.LotusYieldStep(state, 0.61, true, true), "drop", "the cap ran out while paused: the spawn is dropped")
	local window = { yielding = true }
	T.eq(R.LotusYieldStep(window, 0.5, false, false), "drop", "the window closed while paused: dropped")
	T.eq(R.LotusYieldStep({}, 0.18, true, true), "hold", "cap while holding: the stand's own cap result ends it")
	T.eq(R.LotusYieldStep({}, nil, true, false), "hold", "no fresh retreat desire: hold")
	-- Game 083 t=180-199, Zeus: yield, resume from 463 / 1074 away, and the cap only at held=18.4. A resumed hold is
	-- dropped on the cap, the window end or beyond LOTUS_RESUME_DIST, like a paused one.
	local zeus = {}
	T.eq(R.LotusYieldStep(zeus, 0.36, true, false, false), "yield-start", "t=180 retreat 0.36")
	T.eq(R.LotusYieldStep(zeus, 0.21, true, false, false), "resume", "t=180.8 back under the line")
	T.eq(R.LotusYieldStep(zeus, 0.21, true, false, false), "hold", "resumed: holding")
	T.eq(R.LotusYieldStep(zeus, 0.21, true, true, false), "drop", "the cap ran out after the resume: dropped")
	T.eq(zeus.resumed, false, "the state is cleared")
	local resumedClosed = { resumed = true }
	T.eq(R.LotusYieldStep(resumedClosed, 0.1, false, false, false), "drop", "the window closed after a resume")
	local pugna = { yielding = true }
	T.eq(R.LotusYieldStep(pugna, 0, true, false, true), "drop", "game 084 t=395: 10562 away, no resume")
	T.eq(R.LotusYieldStep({}, 0.1, true, false, true), "hold", "never paused: far doesn't matter (beside is 800)")
	-- Game 099 t=184: Earth Spirit resumed from 1569 toward two enemy heroes at the pool. Resume only within 800, and
	-- not while enemy heroes are at the pool (now or in the last LOTUS_POOL_FOES_MEMORY seconds).
	T.eq(R.LOTUS_RESUME_DIST, 800, "resume only from 800")
	local es = {}
	T.eq(R.LotusYieldStep(es, 0.31, true, false, false, true), "yield-start", "t=180.3 retreat 0.31")
	T.eq(
		R.LotusYieldStep(es, 0.11, true, false, false, true),
		"yield",
		"t=184.4 retreat 0.11, foes at the pool: no resume"
	)
	T.eq(R.LotusYieldStep(es, 0.11, true, false, false, false), "resume", "the pool clears: resume")
	local esFar = { yielding = true }
	T.eq(R.LotusYieldStep(esFar, 0.11, true, false, 1569 > R.LOTUS_RESUME_DIST, false), "drop", "1569 away: dropped")
	local closing = { yielding = true }
	T.eq(R.LotusYieldStep(closing, 0.11, false, false, false, true), "drop", "foes and the window closed: dropped")
	T.eq(R.LotusYieldStep({}, 0.11, true, false, false, true), "hold", "never paused: foes are the hold's fight")
	-- A pause belongs to its spawn: game 083 Winter Wyvern resumed at 182 and read gone at 188; at the next spawn the
	-- old state must not read resumed (a far bot would drop the new spawn as end=far).
	local old = { mark = 180, resumed = true }
	T.eq(R.LotusYieldFor(old, 360), nil, "the next spawn: no pause state")
	T.eq(R.LotusYieldFor(old, 180), old, "the same spawn: kept")
	T.eq(R.LotusYieldFor(nil, 360), nil, "none")

	-- The ring clock pauses while yielding: 1s stood, a pause 181-184, back in the ring at 184: gone at 1.5s more.
	local stand = R.NewLotusStand(180, 0)
	standRun(R, stand, 180, 181, 0, 132, false)
	stand.lastAt = nil -- the pause (map_objectives sets this on yield)
	local res, at, stood, held = standRun(R, stand, 184, 190, 0, 132, false)
	T.eq(res, "gone", "no lotus after the pause either: gone")
	T.near(at, 185.5, 0.15, "the pause didn't count as standing")
	T.near(stood, R.LOTUS_STAND_WAIT, 0.15, "stood= is ring time only")
	T.near(held, 5.5, 0.15, "held= counts the pause (wall time for the cap)")
end)

T.test("rune rules: the team's own river spot first", function()
	local R = load()
	-- Game 078, 0:00: both mids went to the top spot; Radiant tries top first, Dire bottom first.
	local top, bottom = 0, 1
	T.eq(R.RiverSpotOrder(false, top, bottom)[1], top, "Radiant: top first")
	T.eq(R.RiverSpotOrder(false, top, bottom)[2], bottom, "Radiant: then bottom")
	T.eq(R.RiverSpotOrder(true, top, bottom)[1], bottom, "Dire: bottom first")
	T.eq(R.RiverSpotOrder(true, top, bottom)[2], top, "Dire: then top")
end)

T.test("rune rules: the horn river walk only to the own spot and not on a ward trip (game 102)", function()
	local R = load()
	-- Game 102, -0:08: Zeus (Dire), in ward mode, was picked for Radiant's top spot (own=0).
	local ok, why = R.RiverWalkAllowed(0, false, true)
	T.eq(ok, false, "horn, the other team's spot")
	T.eq(why, "not-own")
	ok, why = R.RiverWalkAllowed(0, true, true)
	T.eq(ok, false, "horn, own spot, ward trip running")
	T.eq(why, "ward-trip")
	T.eq(R.RiverWalkAllowed(0, true, false), true, "horn, own spot")
	-- The 2:00 / 4:00 water runes keep both spots, ward trip or not.
	T.eq(R.RiverWalkAllowed(120, false, false), true, "2:00, the other spot")
	T.eq(R.RiverWalkAllowed(240, false, true), true, "4:00, the other spot on a ward trip")
end)

T.test("rune rules: a failed river pick-up lets go of the spot (game 080)", function()
	local R = load()
	-- Game 080, 0:01.7: Winter Wyvern on the bottom spot (dist 0), `river-pickup-try id=1 worked=no`, rune still up.
	T.eq(R.ReleaseStarts("no", 0, true), true, "worked=no on the spot with the rune up")
	T.eq(R.ReleaseStarts("unsure", 0, true), false, "unsure: the water stay holds")
	T.eq(R.ReleaseStarts("yes", 0, false), false, "worked")
	T.eq(R.ReleaseStarts("no", 0, false), false, "already gone")
	T.eq(R.ReleaseStarts("no", R.RELEASE_RADIUS + 1, true), false, "not on the spot")
	T.eq(R.ReleaseStarts("no", nil, true), false, "no distance")
	local release = { t0 = 1.7 }
	T.eq(R.ReleaseStep(release, 2.0, true), "hold", "lets go while the rune is up")
	local step, taken = R.ReleaseStep(release, 3.0, false)
	T.eq(step, "end", "the rune went")
	T.eq(taken, true, "taken=yes")
	step, taken = R.ReleaseStep(release, 1.7 + R.RELEASE_FOR, true)
	T.eq(step, "end", "ends after RELEASE_FOR")
	T.eq(taken, false, "taken=no")
end)

T.test("rune rules: no pick-up order where it never worked; let go at once (games 075-085)", function()
	local R = load()
	local top, bottom, bounty, water = 0, 1, 5, 7
	-- `river-pickup-try`: water at the top spot worked (yes 9, unsure 2); nothing at the bottom spot (no 14 of 14);
	-- bounties and type -1 never.
	T.eq(R.RiverOrderWorks(top, water, top, water), true, "water rune, top spot: the order works")
	T.eq(R.RiverOrderWorks(bottom, water, top, water), false, "water rune, bottom spot: never worked")
	T.eq(R.RiverOrderWorks(top, bounty, top, water), false, "river bounty: never worked")
	T.eq(R.RiverOrderWorks(top, -1, top, water), false, "unknown type: never worked")
	T.eq(R.RiverOrderWorks(top, water, top, nil), false, "no RUNE_WATER in the API: no order")
	-- The plan on a spot with the rune up.
	T.eq(R.RiverTryPlan(true, false, false), "order", "top water rune: the order")
	T.eq(R.RiverTryPlan(false, false, false), "yield", "horn bounty: let go at once")
	T.eq(R.RiverTryPlan(false, false, true), "order", "let go and still up: the order once, then the old release")
	T.eq(R.RiverTryPlan(true, true, false), "yield", "the order failed for this type before: let go instead")
	T.eq(R.RiverTryPlan(true, true, true), "none", "stopped and already let go: the old stay")
	-- The no-order release is short; the old one keeps RELEASE_FOR.
	local yield = { t0 = 0.2, duration = R.YIELD_FOR }
	T.eq(R.ReleaseStep(yield, 0.6, true, 0), "hold", "0.4s in")
	local step, taken = R.ReleaseStep(yield, 0.2 + R.YIELD_FOR, true, 0)
	T.eq(step, "end", "ends after YIELD_FOR")
	T.eq(taken, false, "not taken")
	T.ok(R.YIELD_FOR < R.RELEASE_FOR, "shorter than the release after a failed order")
	-- Games 081-084: releases that began 167-287 off the spot never got the rune. A release off the spot steps back
	-- onto it first; its let-go clock starts there.
	local tusk = { t0 = 1.8, step = true }
	T.eq(R.ReleaseStep(tusk, 1.8, true, 196), "step", "084 Tusk at 196: walk back onto the spot")
	T.eq(R.ReleaseStep(tusk, 2.3, true, 60), "hold", "on the spot: let go")
	T.near(tusk.t0, 2.3, 0.001, "the let-go clock starts on the spot")
	T.near(tusk.stepped, 0.5, 0.001, "stepped= the walk back")
	T.eq(R.ReleaseStep(tusk, 2.3 + R.RELEASE_FOR - 0.1, true, 0), "hold", "the full release from there")
	local blocked = { t0 = 0, step = true }
	T.eq(R.ReleaseStep(blocked, 0, true, 250), "step", "can't get closer yet")
	T.eq(R.ReleaseStep(blocked, R.RELEASE_STEP_FOR, true, 250), "hold", "after RELEASE_STEP_FOR it lets go anyway")
	local gone = { t0 = 0, step = true }
	local gstep, gtaken = R.ReleaseStep(gone, 0.5, false, 250)
	T.eq(gstep, "end", "taken while stepping back")
	T.eq(gtaken, true, "taken=yes")
	T.ok(R.RELEASE_STEP_DESIRE < 0.90, "the step stays under Valve's item mode (0.90)")
end)

T.test("rune rules: a river pick-up order's samples (game 310 Invoker: idle at 179, never walked)", function()
	local R = load()
	-- Game 310 t=124.8: never read the pick-up action, stood at 179.
	local lost = {}
	T.eq(R.PickupSample(lost, 0.03, "idle", 181), false, "a tick after the order: too early to call it left")
	T.eq(lost.leftAt, nil, "not left yet")
	T.eq(R.PickupSample(lost, 0.3, "idle", 179), true, "the first sample off the pick-up action is the snapshot")
	T.eq(R.PickupSample(lost, 1.2, "idle", 179), false, "only once")
	T.eq(lost.sawPickup, nil, "order=never")
	T.eq(lost.leftAct, "idle", "left=idle")
	T.near(lost.leftAt, 0.3, 0.001, "left at 0.3s")
	T.eq(lost.minDist, 179, "minDist=179")
	-- Game 314 t=240.4 Bloodseeker: read pickup from 187, walked in to 143, then idle once the rune was his.
	local worked = {}
	T.eq(R.PickupSample(worked, 0.1, "pickup", 187), false, "pick-up action: no snapshot")
	T.eq(R.PickupSample(worked, 0.4, "idle", 143), true, "then idle: the snapshot")
	T.eq(worked.sawPickup, true, "order=seen")
	T.eq(worked.minDist, 143, "minDist=143")
	T.eq(worked.leftAct, "idle", "left=idle")
	-- No distance: the closest stays as it was.
	T.eq(R.PickupSample(worked, 0.5, "idle", nil), false, "nil distance is fine")
	T.eq(worked.minDist, 143, "minDist kept")
end)

T.test(
	"passing grab (game 091): a closer ally walking to the rune keeps it, a much closer bot takes a claim over",
	function()
		local R = load()
		-- 32:35-32:37: Largo walked from 885 to 407 on the push (not in the rune mode); Lion, 962 away, waited 2.4 s.
		T.eq(R.AllyApproaching(885, 407), true, "Largo walked 478 toward it")
		T.eq(R.AllyApproaching(885, 800), false, "85 is not an approach")
		T.eq(R.AllyApproaching(nil, 407), false, "no start distance")
		T.eq(R.PassingYield(true, false, false, 2.4, true), true, "Lion leaves it to the approaching Largo")
		T.eq(R.PassingYield(true, false, false, 2.4, false), false, "a closer bot that stands still gave it up")
		-- Lion's claim from 962 against Largo at 407: Largo takes it over.
		T.eq(R.ClaimTakeover(407, 962), true, "407 against 962")
		T.eq(R.ClaimTakeover(600, 962), false, "not within 500 of the rune")
		T.eq(R.ClaimTakeover(407, 600), false, "the holder is only 193 farther")
		T.eq(R.ClaimTakeover(nil, 962), false)
	end
)

T.test("rune rules: a power rune within 300 is taken during a Roshan call (game 092)", function()
	local R = load()
	-- 28:14: Shadow Fiend stood 139 from a power rune in Roshan mode; Furion skipped why=roshan at 828.
	T.eq(R.ROSHAN_NEAR, 300, "about a second of walking")
	T.ok(R.ROSHAN_NEAR_DESIRE > R.PASS_DESIRE, "above the 0.97 that lost to the Roshan call")
	T.eq(R.TakeDuringRoshan(139, true), true, "139 away: take it")
	T.eq(R.TakeDuringRoshan(300, true), true, "the edge")
	T.eq(R.TakeDuringRoshan(301, true), false, "farther: the call wins and the claim passes on")
	T.eq(R.TakeDuringRoshan(828, true), false, "Furion at 828 gives the claim up")
	T.eq(R.TakeDuringRoshan(139, false), false, "a bounty or water rune still waits")
	T.eq(R.TakeDuringRoshan(nil, true), false, "no distance")
	local desire, latch = R.RoshanNearTake(true, true, nil, 1, 10)
	T.ok(desire > 0.96, "the Roshan take starts above the call")
	T.eq(select(1, R.RoshanNearTake(false, true, latch, 1, 11)), desire, "still above 0.96 once the mode is rune")
end)

T.test("rune rules: the Roshan near take lasts until the pick-up, capped (game 099)", function()
	local R = load()
	local desire, latch = R.RoshanNearTake(true, true, nil, 0, 100)
	T.ok(desire > 0.96, "granted in Roshan mode")
	-- The old latch ran out 2s after the mode became rune.
	T.eq(select(1, R.RoshanNearTake(false, true, latch, 0, 103)), desire, "3s later in rune mode: kept")
	local again, latch2 = R.RoshanNearTake(true, true, latch, 0, 104)
	T.eq(again, desire, "a flip back to Roshan mode keeps it")
	T.eq(latch2.untilAt, latch.untilAt, "and does not restart the cap")
	T.eq(select(1, R.RoshanNearTake(false, true, latch, 0, 100 + R.ROSHAN_NEAR_HOLD)), nil, "the cap ends it")
	T.eq(select(1, R.RoshanNearTake(false, true, latch, 1, 101)), nil, "another rune: no latch")
	T.eq(select(1, R.RoshanNearTake(false, false, latch, 0, 101)), nil, "pushed beyond 300: no latch")
	T.eq(R.NearLatchLive(latch, 0, 101), true, "the leftover hold reads the latch")
	T.eq(R.NearLatchLive(nil, 0, 101), false, "none")
end)

T.test("rune rules: an untyped rune on a river spot counts as power for the Roshan take (game 099)", function()
	local R = load()
	-- 30:34: the top spot read `type=-1 status=1` while a power rune was up; Death Prophet stood 260 from it.
	T.eq(R.PowerForRoshan(false, true, true, false), true, "type -1, available, river spot: power")
	T.eq(R.TakeDuringRoshan(260, R.PowerForRoshan(false, true, true, false)), true, "so Death Prophet takes it")
	T.eq(R.PowerForRoshan(true, true, true, false), true, "typed power rune")
	T.eq(R.PowerForRoshan(false, true, true, true), false, "a bounty or water rune on the river spot: not power")
	T.eq(R.PowerForRoshan(false, false, true, false), false, "a jungle bounty spot: not power")
	T.eq(R.PowerForRoshan(false, true, false, false), false, "not available: not power")
end)

T.test("rune rules: the passing grab's desire holds inside the underfoot range (game 099)", function()
	local R = load()
	local underfoot = 0.72 -- BOT_MODE_DESIRE_ABSOLUTE + 0.02 on the rescaled steps
	local call = 0.96
	-- 44:02: Spirit Breaker, a jungle bounty: passing gives 0.97 over 400, underfoot 0.72 inside it.
	local hold = R.GrantTake(nil, 2, R.PASS_DESIRE, 2642)
	local at401 = R.PASS_DESIRE
	local at399 = math.max(underfoot, R.HeldTake(hold, 2, 2642.5) or 0)
	T.ok(at399 >= at401, "399 away is not below 401 away")
	T.ok(at399 > call, "and still above the Roshan call")
	T.eq(R.HeldTake(hold, 3, 2642.5), nil, "another rune: nothing held")
	T.eq(R.HeldTake(hold, 2, 2642 + R.TAKE_HOLD_FOR), nil, "runs out TAKE_HOLD_FOR after the last grant")
	-- Renewed by every grant, but not past the cap from the first (a grant after the cap starts a new hold).
	for t = 2643, 2649 do
		hold = R.GrantTake(hold, 2, R.PASS_DESIRE, t)
		T.ok(hold.untilAt <= 2642 + R.TAKE_HOLD_CAP, "capped at " .. t)
	end
	T.eq(R.HeldTake(hold, 2, 2642 + R.TAKE_HOLD_CAP), nil, "the cap ends it")
	-- A later grant with an enemy near (lower desire) lowers the hold.
	local low = R.GrantTake(nil, 0, R.PASS_DESIRE, 10)
	low = R.GrantTake(low, 0, 0.6, 11)
	T.eq(R.HeldTake(low, 0, 11.5), 0.6, "the latest grant counts")
	-- After the cap a new grant starts a new hold.
	local fresh = R.GrantTake(hold, 2, R.PASS_DESIRE, 2700)
	T.eq(fresh.at, 2700, "new hold")
end)

T.test("lotus route (game 095, #32): no long walk into the enemy half, past enemies, or after a withdraw", function()
	local R = load()
	-- t=1966: Dire's Viper, 3982 from Radiant's top pool, nobody of ours near it.
	local viper = { dist = 3982, enemyHalf = true, sideOurs = false, pathFoes = 0, withBot = 1 }
	T.eq(R.LotusRouteBlock(viper), "enemy-half", "3982 into their half with our side away")
	viper.sideOurs = true
	T.eq(R.LotusRouteBlock(viper), nil, "our creeps or a hero at the pool: the walk is fine")
	T.eq(R.LotusRouteBlock({ dist = 1800, enemyHalf = true, withBot = 1 }), nil, "under 2000: still fine")
	T.eq(R.LotusRouteBlock({ dist = 3982, enemyHalf = true, contester = true, withBot = 1 }), nil, "the lane bot")
	T.eq(R.LotusRouteBlock({ dist = 3982, enemyHalf = false, withBot = 1 }), nil, "our half")
	-- t=1979: one enemy beside him on the way, 1890 from the pool.
	T.eq(R.LotusRouteBlock({ dist = 1890, enemyHalf = true, sideOurs = true, pathFoes = 1, withBot = 1 }), "path-foes")
	T.eq(R.LotusRouteBlock({ dist = 1890, enemyHalf = false, pathFoes = 1, withBot = 1 }), nil, "our half, 1 on 1")
	T.eq(R.LotusRouteBlock({ dist = 1890, enemyHalf = false, pathFoes = 2, withBot = 1 }), "path-foes", "outnumbered")
	T.eq(R.LotusRouteBlock({ dist = 200, enemyHalf = true, sideOurs = true, pathFoes = 1, withBot = 1 }), nil, "pool")
	-- t=1978 pool-foes, t=1979 the enemy left the circle: still off for 5s.
	T.eq(R.LotusRouteBlock({ dist = 1890, poolFoesAgo = 1, withBot = 1 }), "pool-foes")
	T.eq(R.LotusRouteBlock({ dist = 1890, poolFoesAgo = 5.5, withBot = 1 }), nil, "5s later")
	-- t=1981 enemy-half-withdraw: the farm side's withdraw ends the trip (_farmWithdrawUntil is now + 1).
	T.eq(R.LotusRouteBlock({ dist = 1500, withdrawAgo = -1, withBot = 1 }), "withdraw")
	T.eq(R.LotusRouteBlock({ dist = 1500, withdrawAgo = 4, withBot = 1 }), "withdraw", "within 5s of the last one")
	T.eq(R.LotusRouteBlock({ dist = 1500, withdrawAgo = 6, withBot = 1 }), nil)
end)

T.test("rune rules: path-fight on the walk to the shrine or the pool", function()
	local R = load()
	-- The segment helper: a creep beside the middle of the walk is ahead, one behind the bot is not.
	local toPath, ahead = R.PathPlace(0, 0, 1000, 0, 500, 300)
	T.near(toPath, 300, 0.01, "300 off the line")
	T.eq(ahead, true, "between the bot and the objective")
	toPath, ahead = R.PathPlace(0, 0, 1000, 0, -400, 0)
	T.near(toPath, 400, 0.01, "behind: distance to the bot")
	T.eq(ahead, false, "behind the bot")
	-- The window left after the walk: the trip gate's numbers (WisdomTrip: travel > eta + WISDOM_STAY ends it).
	T.eq(R.PathFightSlack("wisdom", 20, 10), 20 + R.WISDOM_STAY - 10)
	T.eq(R.PathFightSlack("lotus", 20, 10), 20 + R.LOTUS_PATH_STAY - 10)
	T.eq(R.PathFightSlack("wisdom", nil, 10), nil, "no eta: unknown")
	-- A lotus trip past its walk window (beside hold, pass-by) reads the next spawn's eta: a flat window, not 150s.
	T.eq(R.PathFightSlack("lotus", 150, 10), R.LOTUS_PATH_LATE_SLACK, "late lotus trip: flat window")
	T.eq(R.PathFightSlack("lotus", 30, 10), 30 + R.LOTUS_PATH_STAY - 10, "walk-in window: the mark's window")
	local function wave(n, hp, onMeCount)
		local creeps = {}
		for i = 1, n do
			creeps[i] = {
				hp = hp,
				toMe = 300 + 50 * i,
				toPath = 100,
				ahead = true,
				home = true,
				onMe = i <= (onMeCount or 0),
			}
		end
		return creeps
	end
	-- A 1500 HP hero at 95%, 150 damage per second; each creep on it deals 20 per second (incoming).
	local function state(slack, creeps)
		local onMe = 0
		for _, c in ipairs(creeps) do
			if c.onMe then
				onMe = onMe + 1
			end
		end
		return {
			foes = 0,
			hpNow = 1425,
			maxHp = 1500,
			incoming = 20 * onMe,
			slack = slack,
			dps = 150,
			range = 150,
			speed = 320,
			creeps = creeps,
		}
	end
	-- Early trip, 4 creeps (550 HP) ahead on our side: 2200 / 150 = 14.7s + the walk-in fits 18s - 2.
	local index, why, cost, misses = R.PathFightPick(state(18, wave(4, 550)))
	T.eq(why, "clear", "a wave ahead: clear it")
	T.eq(index, 1, "nearest first")
	T.near(cost, 2200 / 150 + 200 / 320, 0.01, "the fight's cost")
	T.eq(misses, false, "and the shrine is still made")
	-- The fight comes before the objective (maintainer, 2026-12-07, PR #190): the same wave with 8s left is still
	-- cleared, and the pick says it costs the window (the trip then gives up why=fight, not a late walk-on).
	index, why, cost, misses = R.PathFightPick(state(8, wave(4, 550, 1)))
	T.eq(why, "clear", "no time for the wave: clear it anyway")
	T.eq(misses, true, "the window is lost")
	-- Only 2 creeps ahead and none on the bot: nothing (a passing hit is the last-hit overlay's, #393).
	T.eq(select(2, R.PathFightPick(state(18, wave(2, 550)))), "none")
	-- 2 creeps, one on the bot: hit it back.
	index, why = R.PathFightPick(state(18, wave(2, 550, 1)))
	T.eq(why, "hit-me")
	T.eq(index, 1)
	-- The wave in the enemy half: no clear, only a creep on the bot.
	local theirs = wave(4, 550)
	for _, c in ipairs(theirs) do
		c.home = false
	end
	T.eq(select(2, R.PathFightPick(state(18, theirs))), "none", "not on our side")
	theirs[2].onMe = true
	index, why = R.PathFightPick(state(18, theirs))
	T.eq(why, "hit-me", "their half: hit back the one on the bot")
	T.eq(index, 2)
	-- Game 122, 27:58: Templar Assassin's rune-mode trip at t=1678, dist=4142 (~13s at 320), mark t=1680 (eta 2):
	-- window left 2 + 8 - 13 = -3. Two creeps on her (`snipe-skip why=creep-aggro attackers=2 hp=0.90`), four in the wave
	-- at our bottom high ground: she clears it now and the shrine trip ends.
	local slack = R.PathFightSlack("wisdom", 2, 4142 / 320)
	T.ok(slack < R.PATH_FIGHT_SPARE, "game 122: no window to spare")
	index, why, cost, misses = R.PathFightPick(state(slack, wave(4, 550, 2)))
	T.eq(why, "clear", "game 122: clear the wave")
	T.eq(misses, true, "game 122: the trip gives up the shrine for it")
	-- Never into heroes or a tower.
	local s = state(18, wave(4, 550, 1))
	s.foes = 1
	T.eq(select(2, R.PathFightPick(s)), "foes")
	s.foes, s.enemyTower = 0, true
	T.eq(select(2, R.PathFightPick(s)), "tower")
	-- Losing to the creeps on it: under the HP floor, or they take it under the floor before it kills them.
	s.enemyTower, s.hpNow = false, 0.4 * 1500
	T.eq(select(2, R.PathFightPick(s)), "losing", "under the floor with a creep on it")
	s = state(18, wave(4, 550))
	s.hpNow = 0.4 * 1500
	T.eq(select(2, R.PathFightPick(s)), "hp", "under the floor, nothing on it: no fight")
	s = state(18, wave(4, 550, 4))
	s.incoming = 200
	-- Margin (0.95 - 0.45) * 1500 = 750 HP at 200 a second is 3.75s; killing the four takes 14.7s.
	T.eq(select(2, R.PathFightPick(s)), "losing", "hit faster than it kills")
	s.incoming = 40
	T.eq(select(2, R.PathFightPick(s)), "clear", "750 HP at 40 a second outlasts the 14.7s")
	T.eq(R.PathFightLosing(1000, 2000, 0, 10), false, "above the floor, no damage")
	T.eq(R.PathFightLosing(800, 2000, 0, 10), true, "under the floor")
	T.eq(R.PathFightLosing(1500, 2000, 100, 5), false, "600 HP margin at 100/s: 6s > 5s")
	T.eq(R.PathFightLosing(1500, 2000, 100, 7), true, "6s < 7s")
	-- The creep fought last think is kept while it still qualifies.
	s = state(18, wave(4, 550))
	s.prev = 3
	T.eq(R.PathFightPick(s), 3, "clear: keeps its target")
	s = state(8, wave(2, 550, 2))
	s.creeps[2].hp = 100
	T.eq(R.PathFightPick(s), 2, "hit-me: the lowest HP on the bot")
	s.prev = 1
	T.eq(R.PathFightPick(s), 1, "hit-me: keeps its target")
end)

T.test("rune rules: a laning core leaves its wave for a river rune only when it is safe (game 189)", function()
	local R = load()
	-- Game 189, t=112-116: mid wave 4/4 at the river. The front there is within 1600 of their mid T1 (the old
	-- "pushed" read that sent Sniper to the 2:00 rune), but no closer to it than to ours.
	local ok, why = R.WaveSafeToLeave(4, 4, 1400, 1600)
	T.eq(ok, false, "even wave at the river: stay")
	T.eq(why, "wave-even")
	-- Really pushed: the front by their T1, our creeps at least as many.
	ok, why = R.WaveSafeToLeave(3, 4, 700, 2300)
	T.eq(ok, true, "front by their T1")
	T.eq(why, "pushed")
	T.eq((R.WaveSafeToLeave(4, 3, 700, 2300)), false, "by their T1 but outnumbered: still even")
	ok, why = R.WaveSafeToLeave(0, 3, 1400, 1600)
	T.eq(ok, true)
	T.eq(why, "no-wave")
	ok, why = R.WaveSafeToLeave(1, 4, 1400, 1600)
	T.eq(ok, true, "one enemy creep left against four")
	T.eq(why, "winning")
	T.eq((R.WaveSafeToLeave(2, 4, 1400, 1600)), false, "two left: games 159/166, the wave was not cleared")
	T.eq((R.WaveSafeToLeave(3, 4, 1400, nil)), true, "our T1 gone: the distance to their T1 alone decides")
	T.eq((R.WaveSafeToLeave(3, 4, 1700, nil)), false, "our T1 gone, front 1700 from theirs: even")
end)

T.test("rune rules: a free lane read counts after it held 2 s (game 189 t=112 -> 116)", function()
	local R = load()
	T.eq(R.FreeConfirmed(nil, 116), false, "busy")
	T.eq(R.FreeConfirmed(116, 116), false, "first free read: not yet")
	T.eq(R.FreeConfirmed(116, 117.9), false)
	T.eq(R.FreeConfirmed(116, 118), true, "held 2 s")
end)

T.test("rune rules: an enemy hero closer to the rune spot takes it first", function()
	local R = load()
	T.eq(R.EnemyCloser(2198, { 1500 }), true, "the enemy mid at the river is closer")
	T.eq(R.EnemyCloser(825, { 1500, 3000 }), false)
	T.eq(R.EnemyCloser(825, {}), false, "no enemy seen")
end)

T.test("rune rules: the walk back from a river rune goes around the enemy laner (game 189)", function()
	local R = load()
	-- Game 189: the Dire Sniper stood at the mid river (133,163) with his creeps; our Sniper came back from a river
	-- spot straight to the front through them.
	local bot, front = { x = 1150, y = -1750 }, { x = 0, y = 0 }
	T.eq(R.ReturnRoute(bot, front, { { x = 133, y = 163, range = 550 } }, {}), "detour", "enemy Sniper by the way")
	T.eq(
		R.ReturnRoute(bot, front, {}, { { x = 300, y = -400 }, { x = 350, y = -300 } }),
		"detour",
		"two enemy lane creeps on the way"
	)
	T.eq(R.ReturnRoute(bot, front, {}, { { x = 300, y = -400 } }), "direct", "one creep only")
	T.eq(R.ReturnRoute(bot, front, { { x = 3000, y = 3000, range = 550 } }, {}), "direct", "enemy far off the way")
end)

T.test("rune mode: the lane-return walk and the wave gate are wired (game 189)", function()
	local src = T.read("bots/mode_rune_generic.lua")
	T.ok(src:find("rune-prepush", 1, true) ~= nil, "prepush log")
	T.ok(src:find("rune-return route=", 1, true) ~= nil, "return log")
	T.ok(src:find('"wave-even"', 1, true) ~= nil and src:find('"enemy-closer"', 1, true) ~= nil, "skip reasons")
	T.ok(src:find("RuneRules.WaveSafeToLeave", 1, true) ~= nil, "LaneBusyNow uses the shared rule")
	T.ok(src:find("RuneRules.FreeConfirmed", 1, true) ~= nil, "free read confirmed")
	T.ok(src:find('doing("lane-return")', 1, true) ~= nil, "Think walks the detour")
end)

T.test("rune rules: a hit does not make a spot contested while our side is ahead there (game 213)", function()
	local R = load()
	-- Game 213, 0:01: Riki on the bottom horn bounty with Pudge and Sniper, Io hit him once.
	T.eq(R.SpotContested(1, 3, true), false, "3v1 and hit: not contested")
	T.eq(R.SpotContested(1, 1, true), true, "1v1 and hit: contested")
	T.eq(R.SpotContested(2, 2, true), true, "even and hit: contested")
	T.eq(R.SpotContested(1, 1, false), false, "even, no hit: not contested")
	T.eq(R.SpotContested(2, 1, false), true, "more enemies: contested")
	T.eq(R.SpotContested(0, 1, true), false, "hit with no enemy hero at the spot")
end)

T.test("rune rules: the team's rune check record (game 213)", function()
	local R = load()
	local checks = {}
	local function note(...)
		local changed, found = R.NoteCheck(...)
		return tostring(changed) .. ":" .. tostring(found)
	end
	-- 5:05: Puck reaches the top spot (cycle 240) and the water rune is there.
	T.eq(note(checks, "2:0", 240, 305, true, "puck"), "true:up", "first check: up, logged")
	T.eq(note(checks, "2:0", 240, 305.25, true, "puck"), "false:up", "same finding: no new line")
	T.eq(note(checks, "2:0", 240, 306, false, "puck"), "true:taken", "up, then missing: taken")
	T.eq(R.CheckThisCycle(checks, "2:0", 240).by, "puck", "who checked")
	T.eq(R.CheckThisCycle(checks, "2:0", 360), nil, "a new cycle has no check yet")
	T.eq(R.CheckedEmpty(R.CheckThisCycle(checks, "2:0", 240)), true, "taken counts as checked empty")
	-- A new cycle: a missing read in its first second is not noted (the rune may not show yet).
	T.eq(note(checks, "2:0", 360, 360.4, false, "puck"), "false:nil", "settling")
	T.eq(note(checks, "2:0", 360, 361.5, false, "puck"), "true:empty", "then empty")
	T.eq(note(checks, "2:0", 360, 362, true, "sniper"), "true:up", "a rune shows later")
	T.eq(R.CheckedEmpty(nil), false, "no check")
	T.eq(R.CheckedEmpty({ found = "up" }), false, "found up")
end)

T.test("rune rules: a missing read on the way to an unchecked river spot is checked on the spot (game 213)", function()
	local R = load()
	-- 5:08: Puck 844 from the top water rune, the read turned missing, nobody had checked it this cycle.
	T.eq(R.KeepWalkOnMissing(true, true, 844, nil), true, "walk on to the spot")
	T.eq(R.KeepWalkOnMissing(true, true, 120, nil), false, "on the spot: the read counts")
	T.eq(R.KeepWalkOnMissing(true, true, 844, { found = "empty" }), false, "an ally found it empty")
	T.eq(R.KeepWalkOnMissing(true, true, 844, { found = "up" }), true, "an ally saw it up there")
	T.eq(R.KeepWalkOnMissing(false, true, 844, nil), false, "jungle spots keep the API read")
	T.eq(R.KeepWalkOnMissing(true, false, 844, nil), false, "not missing")
end)

T.test("rune rules: the team remembers a river rune it left up until a check finds it gone (game 213)", function()
	local R = load()
	local memory = {}
	-- Seen up at the horn, then the team walks off to chase.
	T.eq(R.RiverLeftUp(memory, "3:1", 0, true, true, false), true, "in vision and up")
	T.eq(R.RiverLeftUp(memory, "3:1", 0, false, false, false), true, "unseen: still remembered")
	T.eq(R.RiverLeftUp(memory, "3:1", 0, true, false, false), true, "a missing read from afar is not trusted")
	T.eq(R.RiverLeftUp(memory, "3:1", 120, false, false, false), false, "a later spawn is not remembered")
	T.eq(R.RiverLeftUp(memory, "2:1", 0, false, false, false), false, "the other team's memory is its own")
	-- A check on the spot found it empty or taken: forgotten.
	T.eq(R.RiverLeftUp(memory, "3:1", 0, true, true, true), false, "checked empty wins over a read")
	T.eq(R.RiverLeftUp(memory, "3:1", 0, false, false, false), false, "forgotten")
end)

T.test("rune rules: the mid's power-rune check window from the 6:00 spawn (game 213)", function()
	local R = load()
	T.eq(R.PowerCheckSpawn(115), nil, "2:00 is the water walk's")
	T.eq(R.PowerCheckSpawn(236), nil, "4:00 is the water walk's")
	T.eq(R.PowerCheckSpawn(354), nil, "before 5:55")
	T.eq(R.PowerCheckSpawn(355), 360, "5:55")
	T.eq(R.PowerCheckSpawn(363), 360, "6:03 (game 213: both spots unknown)")
	T.eq(R.PowerCheckSpawn(365), 360, "6:05")
	T.eq(R.PowerCheckSpawn(366), nil, "after 6:05")
	T.eq(R.PowerCheckSpawn(420), nil, "7:00: no spawn")
	T.eq(R.PowerCheckSpawn(476), 480, "7:56")
	T.eq(R.PowerCheckSpawn(483), 480, "8:03")
end)

T.test("rune rules: a running power-rune check ends on a check of the spot, in danger, or late", function()
	local R = load()
	T.eq(R.PowerCheckStep(-4, 1800, nil, false, "puck"), "go", "before the spawn")
	T.eq(R.PowerCheckStep(2, 1500, nil, false, "puck"), "go", "nobody checked it: keep walking")
	T.eq(R.PowerCheckStep(2, 0, { found = "up", by = "puck" }, false, "puck"), "go", "on it and up: take it")
	T.eq(select(2, R.PowerCheckStep(2, 0, { found = "empty", by = "puck" }, false, "puck")), "empty", "seen empty")
	T.eq(select(2, R.PowerCheckStep(3, 0, { found = "taken", by = "puck" }, false, "puck")), "taken", "picked up")
	T.eq(
		select(2, R.PowerCheckStep(2, 900, { found = "up", by = "lion" }, false, "puck")),
		"ally-on-it",
		"an ally stands on it"
	)
	T.eq(select(2, R.PowerCheckStep(2, 900, nil, true, "puck")), "danger", "outnumbered or low")
	T.eq(select(2, R.PowerCheckStep(16, 900, nil, false, "puck")), "timeout", "15s after the spawn")
	T.eq(select(2, R.PowerCheckStep(5, 3600, nil, false, "puck")), "far", "dragged off")
end)

T.test("rune mode: the contest rule, the river memory and the power check are wired (game 213)", function()
	local src = T.read("bots/mode_rune_generic.lua")
	local _, contested = src:gsub("RuneRules%.SpotContested%(", "")
	T.eq(contested, 2, "the water walk and RiverSpotContested use the shared rule")
	T.ok(src:find("water-skip why=contested enemies=%d allies=%d margin=%d", 1, true) ~= nil, "margin field")
	T.ok(src:find("RuneRules.RiverLeftUp(", 1, true) ~= nil, "river return reads the team memory")
	T.ok(src:find("try=%d from=%s", 1, true) ~= nil, "the return line says vision or memory")
	T.ok(src:find("power-window spot=%d spawn=%d", 1, true) ~= nil, "power check start log")
	T.ok(src:find("power-window-end why=%s", 1, true) ~= nil, "power check end log")
	T.ok(src:find("rune-check spot=%d cycle=%d found=%s by=%s", 1, true) ~= nil, "check record log")
	T.ok(src:find("rune-check-skip spot=%d why=checked-by=%s", 1, true) ~= nil, "checked-by skip log")
	T.ok(src:find("rune-check-walk spot=%d", 1, true) ~= nil, "walk-on-missing log")
	T.ok(src:find('doing("spot-check")', 1, true) ~= nil, "Think walks the spot check")
	T.ok(src:find('doing("spot-check-hold")', 1, true) ~= nil, "Think stands on the spot for the item mode")
	T.ok(src:find("RuneRules.SPOT_CHECK_HOLD_DESIRE", 1, true) ~= nil, "the hold desire")
	T.ok(src:find("or powerCheckHere)", 1, true) ~= nil, "Think walks onto the spot during a power check")
	T.ok(src:find("river-memory spot=%d", 1, true) ~= nil, "river memory log")
	local checkAt = src:find("pcall(RuneMode.PowerCheckDesire)", 1, true)
	local deferAt = src:find("local laneBusy = RuneMode.LaneBusy()", 1, true)
	T.ok(checkAt ~= nil and deferAt ~= nil and checkAt < deferAt, "the check runs before the lane-busy defer")
end)

T.test("rune rules: the mid walks on to the other power-rune spot only with a pushing wave and a safe way", function()
	local R = load()
	-- Maintainer, game 213: only during laning and while our wave pushes; check the route.
	T.eq(R.PowerFarDecision(true, 6, false, true, true), "go", "laning, pushing, safe")
	T.eq(select(2, R.PowerFarDecision(false, 6, false, true, true)), "late", "laning over")
	T.eq(select(2, R.PowerFarDecision(true, 21, false, true, true)), "late", "too long after the spawn")
	T.eq(select(2, R.PowerFarDecision(true, 6, true, true, true)), "checked", "an ally checked it this cycle")
	T.eq(select(2, R.PowerFarDecision(true, 6, false, false, true)), "wave", "our wave is not pushing")
	T.eq(select(2, R.PowerFarDecision(true, 6, false, true, false)), "route", "the way is not safe")
	-- WavePushing: theirs, ours, front to their T1, front to our T1.
	T.eq(R.WavePushing(3, 4, 1200, 4000), true, "pushed to their T1")
	T.eq(R.WavePushing(1, 4, 3000, 3000), true, "winning")
	T.eq(R.WavePushing(4, 4, 3000, 3000), false, "even at the river")
	T.eq(R.WavePushing(0, 3, 3000, 3000), true, "no enemy creep, ours there")
	T.eq(R.WavePushing(0, 0, 3000, 3000), false, "nothing at the front")
	-- FarRouteSafe: from mid to the top spot.
	local from, to = { x = 0, y = 0 }, { x = -1650, y = 1100 }
	T.eq(R.FarRouteSafe(from, to, {}, 0, 1), true, "nobody seen")
	T.eq(R.FarRouteSafe(from, to, { { x = -900, y = 1300 } }, 0, 1), false, "an enemy seen beside the way")
	T.eq(R.FarRouteSafe(from, to, { { x = 3000, y = -3000 } }, 0, 1), true, "an enemy far off")
	T.eq(R.FarRouteSafe(from, to, {}, 2, 1), false, "more enemies at the spot")
	-- The far leg has its own limits.
	T.eq(R.PowerCheckStep(20, 3700, nil, false, "puck", true), "go", "far leg: 3700 away 20s after the spawn")
	T.eq(select(2, R.PowerCheckStep(31, 900, nil, false, "puck", true)), "timeout", "far leg: 30s cap")
end)

T.test("rune mode: the far power-rune spot is wired (game 213)", function()
	local src = T.read("bots/mode_rune_generic.lua")
	T.ok(src:find("power-window-far spot=%d %s why=%s", 1, true) ~= nil, "far decision log")
	T.ok(src:find("RuneRules.PowerFarDecision(", 1, true) ~= nil, "uses the rule")
	T.ok(src:find('"far-wave"', 1, true) ~= nil and src:find('"far-route"', 1, true) ~= nil, "drop reasons")
end)

T.test("wisdom stand: the stand step claims a shrine the engine paid while the bot could not act (game 284)", function()
	-- Game 284: Invoker stood on the shrine from about t=1687 with three queued orders (no mode Think ran until
	-- `[SHy-STUCK] queue-cleared` at t=1691); the engine paid him 800 XP at about t=1690 and he reached level 14. The
	-- trip's desire now runs the stand step while he can't act, so the clock and the baseline start before the payout.
	T.stub.reset({ hero = "npc_dota_hero_invoker", time = 1687 })
	local MapObjectives = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
	local bot = GetBot()
	local needed, level = 600, 13
	bot.GetXPNeededToLevel = function()
		return needed
	end
	bot.GetLevel = function()
		return level
	end
	T.stub.printed = {}
	MapObjectives.WisdomStandStep(bot)
	T.eq(bot._wisdomStandSince, 1687, "t=1687: the stand clock starts")
	T.stub.time = 1690
	needed, level = 1000, 14
	MapObjectives.WisdomStandStep(bot)
	T.eq(countPrinted(" taken xp="), 0, "t=1690: paid, but the 3.5s stand is not out yet")
	T.stub.time = 1690.6
	MapObjectives.WisdomStandStep(bot)
	T.eq(countPrinted(" taken xp=+600"), 1, "t=1690.6: taken, the level-up counts")
	T.eq(bot._wisdomClaimedMark, 1680, "the 28:00 mark is claimed: no give-up line for it")
	T.eq(bot._wisdomStandSince, nil, "the stand is over")
end)
