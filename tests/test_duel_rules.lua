-- bots/lib/systems/duel_rules.lua (#325, #305): fight or leave one enemy hero, and keep the choice 2s.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/duel_rules")
end

T.test("duel: take a hero we kill well first, leave one that kills us first", function()
	local R = rules()
	local s = { enemiesNear = 1, myHealth = 1200, enemyHealth = 900, myDps = 300, enemyDps = 120 }
	T.eq((R.Verdict(s)), "take", "3s to kill, 10s to die")
	s.myDps, s.enemyDps = 60, 200
	T.eq((R.Verdict(s)), "leave", "15s to kill, 6s to die")
	s.myDps, s.enemyDps = 100, 110
	T.eq(select(2, R.Verdict(s)), "even", "close: no change")
	s.enemiesNear = 2
	T.eq(select(2, R.Verdict(s)), "not-1v1", "two heroes: not a duel")
	s.enemiesNear, s.towerOnUs = 1, true
	T.eq(select(2, R.Verdict(s)), "tower", "under their tower: not a duel")
end)

T.test("duel: the lane creep cap reads the kill time of the newest agreeing read", function()
	-- Live game 71cae08 t=526-529: Bloodseeker's take on Sniper, 3 creeps on him.
	local R = rules()
	local held = { verdict = "take", at = 526, hp = 0.93, target = "sniper", toKill = 3.2, toDie = 20 }
	local function cap(toKill)
		return (R.LaneCreepCap({ now = 528, inLane = true, fightMode = true, creepHitters = 3, takeToKill = toKill }))
	end
	T.eq(cap(held.toKill), 0.96, "the first read's 3.2 s: he turns away")
	T.eq(R.Keep(held, 528, 0.83, "take", "sniper", "wins", 2.1, 18), "take")
	T.eq(held.killNow, 2.1, "the newest read")
	T.eq(cap(held.killNow), nil, "the kill is 2.1 s away: he goes on")
	T.eq(held.toKill, 3.2, "what the hold compares with stays the first read")
	R.Keep(held, 528.5, 0.83, "leave", "sniper", "loses", 9, 18)
	T.eq(held.killNow, 2.1, "a read that disagrees does not set it")
end)

T.test("duel: a verdict is kept 3s unless HP fell 20%", function()
	local R = rules()
	local held = { verdict = "take", at = 100, hp = 0.6, target = "dis" }
	T.eq(R.Keep(held, 101, 0.55, "leave", "dis"), "take", "kept inside 3s")
	T.eq(R.Keep(held, 102.5, 0.55, "leave", "dis"), "take", "still kept at 2.5s (game 102: was 2s)")
	T.eq(R.Keep(held, 103.5, 0.55, "leave", "dis"), "leave", "after 3s")
	T.eq(select(3, R.Keep(held, 103.5, 0.55, "leave", "dis")), "expired")
	T.eq(R.Keep(held, 101, 0.35, "leave", "dis"), "leave", "HP fell 25%: revisit")
	T.eq(R.Keep(held, 101, 0.55, nil, "other"), nil, "another hero: new read")
	-- Game 101: a held take does not mask a team read that dies in under 2s.
	T.eq(R.Keep(held, 101, 0.55, "leave", "dis", "team-dying"), "leave", "team-dying replaces a held take")
	local leaveHeld = { verdict = "leave", at = 100, hp = 0.6, target = "dis" }
	T.eq(select(2, R.Keep(leaveHeld, 101, 0.55, "leave", "dis", "team-dying")), true, "a held leave stays held")
	T.eq(R.RetreatHold ~= nil and R.HOLD_SECONDS, 2, "the retreat hold keeps its 2s")
end)

-- Game 102: the reads that flipped. toDie stayed flat and toKill jumped (spells spent, an ally back in its lane mode).
T.test("duel: a held verdict ignores a toKill jump and gives way when the danger rises 30% (game 102)", function()
	local R = rules()
	-- zuus t=137 take (toKill 8.9, toDie 14.0, allies 2) > t=139 read leave (19.1, 13.9, allies 1).
	local zuus = { verdict = "take", at = 137, hp = 0.71, target = "dp", toKill = 8.9, toDie = 14.0 }
	local kept, wasHeld = R.Keep(zuus, 139, 0.71, "leave", "dp", "loses", 19.1, 13.9)
	T.eq(kept, "take", "zuus t=139: the take holds")
	T.eq(wasHeld, true)
	-- keeper t=1220 take (2.4, 4.6) > t=1222 read leave (19.9, 5.1) at 96% HP.
	local keeper = { verdict = "take", at = 1220, hp = 0.86, target = "lina", toKill = 2.4, toDie = 4.6 }
	T.eq(R.Keep(keeper, 1222, 0.96, "leave", "lina", "loses", 19.9, 5.1), "take", "keeper t=1222: the take holds")
	-- The same read 3s+ later: the hold is over, the new read stands.
	T.eq(R.Keep(keeper, 1223.5, 0.96, "leave", "lina", "loses", 19.9, 5.1), "leave", "after 3s")
	-- A real rise in danger ends a take inside the hold: toDie 4.6 > 3.0 (-35%).
	local verdict, held, revisit = R.Keep(keeper, 1221, 0.84, "leave", "lina", "loses", 6.0, 3.0)
	T.eq(verdict, "leave", "danger up 35%")
	T.eq(held, false)
	T.eq(revisit, "danger")
	T.eq(R.Keep(keeper, 1221, 0.84, "leave", "lina", "loses", 6.0, 3.5), "take", "danger up 24%: still held")
	-- A held leave gives way when the kill came 30% nearer (toKill 19.1 > 4.3, zuus t=144), not on toDie alone.
	local leave = { verdict = "leave", at = 139, hp = 0.71, target = "dp", toKill = 19.1, toDie = 13.9 }
	T.eq(select(3, R.Keep(leave, 141, 0.72, "take", "dp", "team-wins", 4.3, 14.2)), "kill-near", "zuus t=144 read")
	T.eq(R.Keep(leave, 141, 0.72, nil, "dp", "even", 15, 30), "leave", "toDie up only: the leave holds")
	-- An agreeing read restarts the 3s: a different read must last 3s after the last agreeing one.
	local fight = { verdict = "take", at = 100, hp = 0.8, target = "lina", toKill = 2.4, toDie = 4.6 }
	T.eq(R.Keep(fight, 102, 0.8, "take", "lina", "wins", 2.6, 4.6), "take", "agreeing read at 102")
	T.eq(fight.at, 102, "the hold restarts")
	T.eq(fight.toKill, 2.4, "the baseline stays the first read's")
	T.eq(R.Keep(fight, 104.5, 0.8, "leave", "lina", "loses", 19.9, 5.1), "take", "2.5s after the agreeing read")
	T.eq(R.Keep(fight, 105.5, 0.8, "leave", "lina", "loses", 19.9, 5.1), "leave", "3.5s after it")
	-- No read (unseen target): a held take is kept, no move check.
	T.eq(R.Keep(keeper, 1221, 0.9, nil, "lina"), "take", "no read")
	-- A held verdict from before this change (no toKill / toDie stored) holds as before.
	T.eq(
		R.Keep({ verdict = "take", at = 100, hp = 0.6, target = "dis" }, 101, 0.6, "leave", "dis", "loses", 9, 1),
		"take"
	)
end)

T.test("duel: a dropped retreat is kept 2s from the drop, hit or leave to start it (games 097, 100)", function()
	local R = rules()
	local held = { d = 1.10, at = 531 }
	local d, holding = R.RetreatHold(held, 532, 0.2, true)
	T.eq(holding, true, "anti-dive 1.10 dropped to 0.2 one second later: kept")
	T.ok(math.abs(d - 1.045) < 1e-6, "95% of the held desire")
	T.eq(select(2, R.RetreatHold(held, 533, 0.2, false)), true, "started: kept with no hit")
	T.eq(select(2, R.RetreatHold(held, 534, 0.2, true)), true, "2s after the start")
	T.eq(select(2, R.RetreatHold(held, 534.1, 0.2, true)), false, "over 2s after the start")
	T.eq(select(2, R.RetreatHold({ d = 1.10, at = 531 }, 532, 0.2, false)), false, "no hit, no leave: no start")
	T.eq(select(2, R.RetreatHold({ d = 1.10, at = 531 }, 534, 0.2, true)), false, "a drop 3s after: no start")
	T.eq(select(2, R.RetreatHold({ d = 1.10, at = 531 }, 532, 1.0, true)), false, "no drop")
	-- Game 100, death_prophet t=145: duel-leave, hold held=1.04; a second later no hero hit in the last 1.5s and
	-- attack 0.95 won back. A leave starts the hold with no hit, and it lasts the 2s.
	held = { d = 1.04, at = 145 }
	T.eq(select(2, R.RetreatHold(held, 145.2, 0.2, false, true)), true, "leave starts it")
	d, holding = R.RetreatHold(held, 146.5, 0.2, false, false)
	T.eq(holding, true, "t=146.5: still held, no hit")
	T.ok(d > 0.95, "over attack 0.95")
	-- A desire back over 80% of the held one ends it.
	T.eq(select(2, R.RetreatHold(held, 146.6, 0.9, false)), false, "back up: no hold")
	T.eq(held.startedAt, nil, "hold ended")
end)

T.test("duel: a held hard retreat stays over attack 0.95 while hit or leaving (#165 Q39, games 306-318)", function()
	local R = rules()
	-- Hard retreat 0.98 dropped to 0 the next think, a hero still hits: 0.96, not 95% = 0.931 (under attack 0.95).
	local held = { d = 0.98, at = 500 }
	local d, holding, floored = R.RetreatHold(held, 500.5, 0, true, false)
	T.eq(holding, true, "the hold starts")
	T.eq(floored, true, "the floor set it")
	T.near(d, 0.96, 1e-6, "0.96 while hit")
	-- Started: no hit and no leave on a later think keeps the hold at 95%.
	d, holding, floored = R.RetreatHold(held, 501, 0, false, false)
	T.eq(holding, true, "still held")
	T.eq(floored, false, "no floor without a hit or a leave")
	T.near(d, 0.931, 1e-6, "95% of 0.98")
	-- Hit again inside the 2 s: back to 0.96.
	T.near((R.RetreatHold(held, 502, 0, true, false)), 0.96, 1e-6, "hit again")
	T.eq(select(2, R.RetreatHold(held, 502.6, 0, true, false)), false, "over 2 s after the start: no hold")
	-- A 0.96 retreat (tag 185) with the duel read saying leave: 0.96.
	d, holding, floored = R.RetreatHold({ d = 0.96, at = 600 }, 600.2, 0.1, false, true)
	T.eq(floored, true, "0.96 held, leave")
	T.near(d, 0.96, 1e-6, "0.96")
	-- Under HARD_HOLD_FROM: the 95% as before.
	d, holding, floored = R.RetreatHold({ d = 0.94, at = 700 }, 700.2, 0, true, false)
	T.eq(holding, true, "0.94 held")
	T.eq(floored, false, "no floor under 0.95")
	T.near(d, 0.893, 1e-6, "95% of 0.94")
	-- A higher 95% keeps its value (the anti-dive 1.10 of game 097).
	d, _, floored = R.RetreatHold({ d = 1.10, at = 531 }, 532, 0.2, true, false)
	T.near(d, 1.045, 1e-6, "1.10 keeps 1.045")
	T.eq(floored, false, "1.045 is over the floor")
	-- The hard retreat chose to stay this think (a kill in reach): no floor, 95% under attack as before.
	d, holding, floored = R.RetreatHold({ d = 0.98, at = 800 }, 800.3, 0, true, false, true)
	T.eq(holding, true, "the hold still runs")
	T.eq(floored, false, "a stay: no floor")
	T.near(d, 0.931, 1e-6, "95% of 0.98")
	T.ok(R.HARD_HOLD_DESIRE > 0.95 and R.HARD_HOLD_DESIRE < 0.98, "over attack, under the 0.98 retreats")
	T.ok(R.HARD_HOLD_DESIRE < 1, "under the engine's 1.0")
end)

T.test("duel: the retreat mode's stay exits mark the think for the hold (#165 Q39)", function()
	local src = T.read("bots/mode_retreat_generic.lua")
	for _, tag in ipairs({ 142, 232, 243, 246, 254, 261, 272, 277 }) do
		T.ok(string.find(src, "[" .. tag .. "] = true", 1, true) ~= nil, "stay tag " .. tag)
	end
	local _, marks = string.gsub(src, "bot%._retreatStayAt = ", "")
	-- RetreatTag (the stay tags), FinishKillExempt, the last stand, the duel-take leave end, the clear take, a kill in
	-- reach (an Aegis fight too), the not-leave return.
	T.eq(marks, 7, "every stay exit marks the think")
	local duel = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(duel, "bot._retreatStayAt == now", 1, true) ~= nil, "WrapRetreat reads the stay")
	T.ok(string.find(duel, "hard-hold-floor desire=", 1, true) ~= nil, "floor log")
	T.ok(string.find(duel, '"hard-hold-attack"', 1, true) ~= nil, "attack takeover log")
	T.ok(string.find(duel, "hard-hold-lost mode=", 1, true) ~= nil, "other mode log")
end)

T.test("duel: no lift and no hold while rooted (game 100, TA t=2683, KotL t=2117)", function()
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "if bot:IsRooted() then", 1, true) ~= nil, "rooted guard in WrapRetreat")
	T.ok(string.find(src, "retreat-hold-skip why=rooted", 1, true) ~= nil, "rooted log")
end)

T.test("duel: allies near the target make it a team fight, not a duel (game 100, t=1717)", function()
	local R = rules()
	-- One bot loses its own read (15s to kill, 6s to die); three of ours near Keeper of the Light.
	local s = { enemiesNear = 1, myHealth = 1200, enemyHealth = 900, myDps = 60, enemyDps = 200, hp = 0.8 }
	T.eq((R.Verdict(s)), "leave", "alone: leave")
	s.allies, s.teamDps = 3, 120
	local verdict, why = R.Verdict(s)
	T.eq(verdict, nil, "three of us: no leave")
	T.eq(why, "team", "why=team")
	s.teamDps = 600
	verdict, why = R.Verdict(s)
	T.eq(verdict, "take", "1.5s to kill with the team: take")
	T.eq(why, "team-wins")
	-- Under 20% HP the bot still leaves on its own read.
	s.hp, s.teamDps = 0.15, 120
	T.eq((R.Verdict(s)), "leave", "15% HP: leave")
end)

T.test("duel: a leave lasts 3s, not lifted in the laning stage, over attack under 40% (game 098 flips)", function()
	local R = rules()
	local d, untilAt = R.LeaveLift({ verdict = "leave", now = 1100, hp = 0.67 })
	T.eq(d, 0.75, "death_prophet t=1100: lifted")
	T.eq(untilAt, 1103)
	d, untilAt = R.LeaveLift({ verdict = nil, now = 1101.5, untilAt = untilAt, hp = 0.6 })
	T.eq(d, 0.75, "no read a second later (not hit): still leaving")
	T.eq(select(1, R.LeaveLift({ verdict = nil, now = 1103.1, untilAt = 1103, hp = 0.6 })), nil, "after 3s")
	T.eq(select(1, R.LeaveLift({ verdict = "take", now = 1101, untilAt = 1103, hp = 0.6 })), nil, "a take ends it")
	T.eq(select(1, R.LeaveLift({ verdict = "leave", now = 123, hp = 0.65 })), nil, "earth_spirit t=123 at 65%: laning")
	-- Game 106 decision: a leave in the laning stage that is no lane danger leave is not lifted at any HP.
	T.eq(select(1, R.LeaveLift({ verdict = "leave", now = 123, hp = 0.5 })), nil, "laning at 50%: not lifted")
	T.eq(select(1, R.LeaveLift({ verdict = "leave", now = 1164, hp = 0.2 })), 0.96, "huskar t=1164 at 20%: over 0.95")
end)

T.test("duel: a team read that dies in under 2s is a leave, lifted over attack (game 101, KotL t=650)", function()
	local R = rules()
	-- Keeper of the Light t=650 at 28%: toDie=0.8 with 2 fighting allies (toKill 3.6 here).
	local s = { enemiesNear = 1, myHealth = 160, enemyHealth = 900, myDps = 60, enemyDps = 200, hp = 0.28 }
	s.allies, s.teamDps = 2, 250
	local verdict, why = R.Verdict(s)
	T.eq(verdict, "leave", "dies first in 0.8s: leave")
	T.eq(why, "team-dying")
	-- toDie 3s: still the team's call.
	s.myHealth = 600
	T.eq(select(2, R.Verdict(s)), "team", "3s to die: no verdict")
	-- The lift: 0.96 at any HP and before 10:00, for the whole 3s.
	local d, untilAt, highUntil = R.LeaveLift({ verdict = "leave", why = "team-dying", now = 300, hp = 0.9 })
	T.eq(d, 0.96, "over attack 0.95 at 90% in the laning stage")
	T.eq(untilAt, 303)
	d = R.LeaveLift({ verdict = nil, now = 302, untilAt = untilAt, highUntil = highUntil, hp = 0.9 })
	T.eq(d, 0.96, "still 0.96 two seconds later with no read")
	T.eq((R.LeaveLift({ verdict = "leave", why = "loses", now = 1100, hp = 0.67 })), 0.75, "a plain leave keeps 0.75")
end)

T.test("duel: a leave under 50% HP that dies first is lifted over attack for 3s (game 106, Huskar t=494)", function()
	local R = rules()
	-- Huskar t=494: duel-leave why=loses hp=0.46 toKill=16.8 toDie=7.1; attack 0.95 beat retreat 0.75 twice by t=495.
	-- That read was in the laning stage: the game 106 decision makes it no leave there (see the laning test below), so
	-- the same read 10 minutes later (t=1094) shows the lift.
	local d, untilAt, highUntil =
		R.LeaveLift({ verdict = "leave", why = "loses", now = 1094, hp = 0.46, toKill = 16.8, toDie = 7.1 })
	T.eq(d, 0.96, "over attack 0.95")
	T.eq(untilAt, 1097)
	T.eq(highUntil, 1097)
	d = R.LeaveLift({ verdict = nil, now = 1096, untilAt = untilAt, highUntil = highUntil, hp = 0.47 })
	T.eq(d, 0.96, "kept two seconds later with no read")
	T.eq((R.LeaveLift({ verdict = nil, now = 1097.1, untilAt = untilAt, highUntil = highUntil, hp = 0.47 })), nil)
	T.eq(
		(R.LeaveLift({ verdict = "leave", why = "loses", now = 494, hp = 0.46, toKill = 16.8, toDie = 7.1 })),
		nil,
		"the t=494 read itself, in the laning stage: no lift"
	)
	-- At 50% or more, or without the read's numbers, it stays 0.75.
	T.eq(
		(R.LeaveLift({ verdict = "leave", why = "loses", now = 1100, hp = 0.5, toKill = 16.8, toDie = 7.1 })),
		0.75,
		"at 50%"
	)
	T.eq((R.LeaveLift({ verdict = "leave", why = "loses", now = 1100, hp = 0.46 })), 0.75, "no toKill / toDie")
end)

T.test("duel: a leave that dies first in under 4s is lifted at any HP (game 122, TA t=2695)", function()
	local R = rules()
	-- Templar Assassin t=2695: duel-leave why=loses hp=1.00 toKill=9.5 toDie=2.5 lift=0.75; attack 0.88 kept her in
	-- the fight to 14% HP and she died at t=2704.
	local function lift(now, hp, toKill, toDie)
		return (R.LeaveLift({ verdict = "leave", why = "loses", now = now, hp = hp, toKill = toKill, toDie = toDie }))
	end
	local d, untilAt, highUntil =
		R.LeaveLift({ verdict = "leave", why = "loses", now = 2695, hp = 1.00, toKill = 9.5, toDie = 2.5 })
	T.eq(d, 0.96, "over attack 0.88 / 0.95 at full HP")
	T.eq(untilAt, 2698)
	T.eq(highUntil, 2698)
	d = R.LeaveLift({ verdict = nil, now = 2697, untilAt = untilAt, highUntil = highUntil, hp = 0.94 })
	T.eq(d, 0.96, "kept two seconds later with no read")
	T.eq(lift(2697, 0.94, 20.0, 2.3), 0.96, "t=2697: hp=0.94 toKill=20.0 toDie=2.3")
	-- toDie 4s or more at high HP, or toDie not under toKill: still 0.75.
	T.eq(lift(2695, 1.00, 9.5, 4.0), 0.75, "toDie 4s")
	T.eq(lift(2695, 1.00, 2.0, 2.5), 0.75, "kills first")
	-- In the laning stage a plain leave is still not lifted (game 106 decision).
	T.eq(lift(300, 1.00, 9.5, 2.5), nil, "laning")
end)

T.test("duel: in the laning stage a lost read is a leave only in real danger (game 106 decision, Huskar)", function()
	local R = rules()
	-- A read with toKill and toDie in seconds (both sides 100 damage per second).
	local function laneRead(hp, toKill, toDie, laning)
		return R.Verdict({
			enemiesNear = 1,
			myHealth = toDie * 100,
			enemyHealth = toKill * 100,
			myDps = 100,
			enemyDps = 100,
			hp = hp,
			laning = laning,
		})
	end
	-- Game 106 Huskar leaves before 10:00 that the maintainer called lane trades: no verdict now.
	for _, read in ipairs({
		{ 372, 0.90, 32.5, 19.2 },
		{ 440, 0.91, 32.9, 22.6 },
		{ 214, 0.42, 16.1, 11.0 },
	}) do
		local verdict, why = laneRead(read[2], read[3], read[4], true)
		T.eq(verdict, nil, "t=" .. read[1] .. ": no leave in lane")
		T.eq(why, "lane-trade", "t=" .. read[1])
	end
	-- Game 188 fix (lane-loses): the t=494 read at 46% HP dies in 7.1 s against 16.8 s, a leave now.
	T.eq(select(2, laneRead(0.46, 16.8, 7.1, true)), "lane-loses", "t=494: lane-loses since game 188")
	-- t=466: hp=0.21 toKill=12.3 toDie=3.9 still leaves, dies in under 6s.
	local verdict, why = laneRead(0.21, 12.3, 3.9, true)
	T.eq(verdict, "leave", "t=466: leave")
	T.eq(why, "lane-dying")
	-- Under 30% HP while hit, with a longer toDie: a leave too.
	verdict, why = laneRead(0.25, 30, 9, true)
	T.eq(verdict, "leave", "25% HP: leave")
	T.eq(why, "lane-low")
	-- Outside the laning stage the t=372 read is a plain leave as before.
	T.eq(select(2, laneRead(0.90, 32.5, 19.2, false)), "loses", "after the laning stage: why=loses")
	T.eq(select(2, laneRead(0.90, 32.5, 19.2, nil)), "loses", "no laning flag: as before")
	-- A take is not touched by the laning stage.
	T.eq((laneRead(0.9, 3, 20, true)), "take", "a won read is still a take in lane")
	-- The laning stage: before 10:00, or in the laning mode.
	T.eq(R.InLane(372, BOT_MODE_ATTACK), "time")
	T.eq(R.InLane(700, BOT_MODE_LANING), "mode")
	T.eq(R.InLane(700, BOT_MODE_ATTACK), nil)
	T.eq(R.InLane(700, nil), nil)
	-- A lane danger leave is lifted over Valve's attack 0.95 for its whole 3s, at any HP.
	local d, untilAt, highUntil = R.LeaveLift({ verdict = "leave", why = "lane-dying", now = 466, hp = 0.65 })
	T.eq(d, 0.96, "lane-dying at 65%: over attack")
	d = R.LeaveLift({ verdict = nil, now = 468, untilAt = untilAt, highUntil = highUntil, hp = 0.6 })
	T.eq(d, 0.96, "kept two seconds later")
	T.eq((R.LeaveLift({ verdict = "leave", why = "lane-low", now = 300, hp = 0.25 })), 0.96, "lane-low")
	-- Any other leave in the laning stage is not lifted (a guard: the read gives none).
	T.eq((R.LeaveLift({ verdict = "leave", why = "loses", now = 372, hp = 0.9, toKill = 32.5, toDie = 19.2 })), nil)
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "duel-lane-stay target=%s", 1, true) ~= nil, "logged")
	T.ok(string.find(src, "laning = laneBy ~= nil", 1, true) ~= nil, "Read passes the laning stage")
end)

T.test("duel: a lost lane read under half HP with a second enemy hero within 1600 is a leave (game 110)", function()
	local R = rules()
	local function laneRead(hp, toKill, toDie, others)
		return R.Verdict({
			enemiesNear = 1,
			myHealth = toDie * 100,
			enemyHealth = toKill * 100,
			myDps = 100,
			enemyDps = 100,
			hp = hp,
			laning = true,
			laneOthers = others,
		})
	end
	-- Game 110 Huskar: t=354 (Dark Willow 1549 away, dead at 5:58) and t=495 (dead at 8:18).
	for _, read in ipairs({ { 354, 0.40, 15.8, 8.2 }, { 495, 0.49, 18.9, 10.4 } }) do
		local verdict, why = laneRead(read[2], read[3], read[4], 1)
		T.eq(verdict, "leave", "t=" .. read[1] .. ": leave with a second enemy hero near")
		T.eq(why, "lane-outnumbered", "t=" .. read[1])
		-- The same read with no second hero near stays a lane trade (game 106 decision), unless it is lane-loses
		-- (game 189: toDie 9 s or less and under 0.6 of toKill; t=354 died 4 s later).
		local alone = read[4] <= 9 and "lane-loses" or "lane-trade"
		T.eq(select(2, laneRead(read[2], read[3], read[4], 0)), alone, "t=" .. read[1] .. " alone")
		T.eq(select(2, laneRead(read[2], read[3], read[4], nil)), alone, "t=" .. read[1] .. " not counted")
	end
	-- At half HP or more a second hero near is still a lane trade.
	T.eq(select(2, laneRead(0.55, 18.9, 10.4, 2)), "lane-trade", "55% HP")
	-- A won read is not touched.
	T.eq((laneRead(0.45, 3, 20, 1)), "take", "a won read is a take")
	-- The older dangers come first.
	T.eq(R.LaneDanger(0.45, 4, 1), "lane-dying")
	T.eq(R.LaneDanger(0.25, 9, 1), "lane-low")
	T.eq(R.LaneDanger(0.45, 9, 1), "lane-outnumbered")
	T.eq(R.LaneDanger(0.45, 9, 0), nil)
	-- Lifted over Valve's attack 0.95 for its whole 3s, like the other lane dangers.
	local d, untilAt, highUntil = R.LeaveLift({ verdict = "leave", why = "lane-outnumbered", now = 354, hp = 0.40 })
	T.eq(d, 0.96, "lane-outnumbered: over attack")
	d = R.LeaveLift({ verdict = nil, now = 356, untilAt = untilAt, highUntil = highUntil, hp = 0.45 })
	T.eq(d, 0.96, "kept two seconds later")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "laneOthers = laneOthers", 1, true) ~= nil, "Read passes the count")
	T.ok(string.find(src, "kept=%s others=%d", 1, true) ~= nil, "lane-stay line logs others=")
end)

T.test("duel: only fighting allies count (game 101, Sniper last-hitting at t=137)", function()
	local R = rules()
	T.eq(R.AllyFights(BOT_MODE_LANING, false), false, "laning, not hitting the target")
	T.eq(R.AllyFights(BOT_MODE_FARM, false), false, "farming")
	T.eq(R.AllyFights(BOT_MODE_ATTACK, false), true, "attack mode")
	T.eq(R.AllyFights(BOT_MODE_TEAM_ROAM, false), true, "team fight")
	T.eq(R.AllyFights(BOT_MODE_DEFEND_ALLY, false), true, "defend ally")
	T.eq(R.AllyFights(BOT_MODE_RETREAT, true), true, "retreat but hitting the target")
	T.eq(R.AllyFights(nil, true), true, "a human hitting the target")
	T.eq(R.AllyFights(nil, false), false, "a human not hitting it")
end)

T.test("duel: no read of an unseen target or max HP of 1 or less (game 101, DW t=139 targetHp=666)", function()
	local R = rules()
	T.eq(R.SkipRead(false, 1800), "unseen")
	T.eq(R.SkipRead(true, 1), "max-hp")
	T.eq(R.SkipRead(true, 0), "max-hp")
	T.eq(R.SkipRead(true, 1800), nil)
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "duel-skip why=%s", 1, true) ~= nil, "skip log")
end)

T.test("duel: the take order only in reach (game 101, Huskar t=1001-1011)", function()
	local R = rules()
	T.eq(R.TakeInReach(600, 400), true, "Huskar 400 range, 600 away")
	T.eq(R.TakeInReach(800, 400), false, "800 away: walked off")
	T.eq(R.TakeInReach(nil, 400), false)
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(string.find(src, "duel-take-skip why=range", 1, true) ~= nil, "skip log in the defend Think")
end)

T.test(
	"duel: a gap frame keeps the held verdict until it runs out or the target changes (game 103, Keeper 19:48)",
	function()
		local R = rules()
		-- Keeper t=1187 take on Lina; a frame with a second enemy hero near: paused, not cleared.
		local held = { verdict = "take", at = 1187, hp = 0.97, target = "lina", toKill = 2.6, toDie = 9.5 }
		local verdict, clear, why = R.GapKeep(held, 1188, 0.94, 2, true)
		T.eq(verdict, nil, "no take handed back with two enemy heroes near")
		T.eq(clear, false, "the hold stays")
		T.eq(why, "outnumbered")
		-- The next 1-v-1 read (leave, toDie 7.1 against the held 9.5) is then measured against the held take: kept.
		T.eq(R.Keep(held, 1188.2, 0.94, "leave", "lina", "loses", 23.8, 7.1), "take", "the hold keeps the take")
		-- No hero hit in 2s, the held hero still the one near: the held verdict.
		T.eq(R.GapKeep(held, 1189, 0.94, 1, true), "take", "no-hit gap: kept")
		-- A held leave is returned with two near.
		local leaveHeld = { verdict = "leave", at = 100, hp = 0.5, target = "lina" }
		T.eq(R.GapKeep(leaveHeld, 101, 0.5, 2, true), "leave", "leave kept when outnumbered")
		-- Nobody near: no verdict, the hold stays.
		local none, noneClear, noneWhy = R.GapKeep(held, 1188, 0.94, 0, false)
		T.eq(none, nil)
		T.eq(noneClear, false, "paused")
		T.eq(noneWhy, "none-near")
		-- Another hero: cleared.
		T.eq(select(2, R.GapKeep(held, 1188, 0.94, 1, false)), true, "target changed: cleared")
		T.eq(select(3, R.GapKeep(held, 1188, 0.94, 1, false)), "target")
		-- Run out (a gap does not renew held.at) or HP fell 20%: cleared.
		T.eq(select(3, R.GapKeep(held, 1190.5, 0.94, 1, true)), "expired")
		T.eq(select(2, R.GapKeep(held, 1190.5, 0.94, 1, true)), true)
		T.eq(select(3, R.GapKeep(held, 1188, 0.70, 1, true)), "hp")
		T.eq(R.GapKeep(nil, 1188, 0.9, 1, true), nil, "nothing held")
		local src = T.read("bots/lib/systems/duel_rules.lua")
		T.ok(string.find(src, "duel-gap held=%s kept=%s why=%s", 1, true) ~= nil, "logged")
		T.ok(string.find(src, "DuelRules.GapKeep(held, now, hp, #enemies, heldNear)", 1, true) ~= nil, "Read asks")
	end
)

-- Games 114-115 (build 100b45d): the estimates read team-wins against a lone hero who killed the team.
T.test("duel: measured HP loss caps toDie and the team's damage (games 114-115, Bristleback t=2268-2274)", function()
	local R = rules()
	-- Spirit Breaker t=2272: toKill=3.8 toDie=3.3 allies=4 hp=0.58 printed duel-team-stay; he died at t=2274. His HP went
	-- 0.86 -> 0.58 in 2s (about 4.1s to die at that rate), Bristleback's 0.94 -> 0.67 in 4s (about 10s to kill, 193 HP/s).
	local s = {
		enemiesNear = 1,
		myHealth = 1276,
		enemyHealth = 1903,
		myDps = 120,
		enemyDps = 387,
		allies = 4,
		teamDps = 500,
		hp = 0.58,
	}
	T.eq(select(2, R.Verdict(s)), "team", "the estimate alone: no verdict, as logged")
	s.toDieMeas, s.teamDpsMeas = 4.1, 193
	local verdict, why, toKill, toDie = R.Verdict(s)
	T.eq(verdict, "leave", "measured: he loses")
	T.eq(why, "meas-loses")
	T.near(toKill, 1903 / 193, 0.01, "toKill from the measured team damage")
	T.near(toDie, 1276 / 387, 0.01, "toDie: the shorter of the two")
	-- Measured under 3s: meas-dying, even without a team measure.
	s.toDieMeas, s.teamDpsMeas = 2.5, nil
	T.eq(select(2, R.Verdict(s)), "meas-dying")
	-- The fight start (Outworld Destroyer t=2268: toKill=4.6 toDie=7.3 allies=5): nothing measured yet, still a take.
	local start = {
		enemiesNear = 1,
		myHealth = 2190,
		enemyHealth = 2760,
		myDps = 150,
		enemyDps = 300,
		allies = 5,
		teamDps = 600,
		hp = 0.95,
	}
	T.eq(select(2, R.Verdict(start)), "team-wins", "no samples yet: take on the estimate")
	-- The team really hitting it (measured close to the estimate): still a take.
	start.teamDpsMeas, start.toDieMeas = 550, 12
	T.eq((R.Verdict(start)), "take", "measured agrees: take")
	-- A slow loss on both sides is still the team's call (no leave over 5s).
	s.toDieMeas, s.teamDpsMeas, s.enemyDps, s.myHealth = 8, 100, 100, 1600
	T.eq(select(2, R.Verdict(s)), "team", "8s to die measured: no leave")
	-- Game 115 Riki t=1715 (toKill=13.0 toDie=11.2 hp=0.99, no HP lost yet): not covered, nothing measured.
	local riki = {
		enemiesNear = 1,
		myHealth = 1120,
		enemyHealth = 1300,
		myDps = 50,
		enemyDps = 100,
		allies = 2,
		teamDps = 100,
		hp = 0.99,
	}
	T.eq(select(2, R.Verdict(riki)), "team", "Riki t=1715: no verdict (nothing measured)")
end)

T.test(
	"duel: the measured values are not used in the laning stage above 75% HP (game 106 decision, game 186)",
	function()
		local R = rules()
		-- The Huskar lane trades of game 106 at 90% HP, with a nuke in the last 2s (measured toDie 1.5s): still lane
		-- trades. Game 186 fix: under LANE_MEAS_HP (0.75) the measured time counts (DuelRules.LaneLeave why=lane-meas), so
		-- the t=494 read at 46% HP is a leave now.
		local t494 = R.Verdict({
			enemiesNear = 1,
			myHealth = 710,
			enemyHealth = 1680,
			myDps = 100,
			enemyDps = 100,
			hp = 0.46,
			laning = true,
			toDieMeas = 1.5,
			teamDpsMeas = 10,
		})
		T.eq(t494, "leave", "t=494 at 46% HP: a leave since game 186")
		for _, read in ipairs({ { 372, 0.90, 32.5, 19.2 }, { 440, 0.91, 32.9, 22.6 } }) do
			local verdict, why = R.Verdict({
				enemiesNear = 1,
				myHealth = read[4] * 100,
				enemyHealth = read[3] * 100,
				myDps = 100,
				enemyDps = 100,
				hp = read[2],
				laning = true,
				toDieMeas = 1.5,
				teamDpsMeas = 10,
			})
			T.eq(verdict, nil, "t=" .. read[1] .. ": no leave in lane")
			T.eq(why, "lane-trade", "t=" .. read[1])
		end
	end
)

T.test("duel: a measured leave ends a held take and is lifted over attack (games 114-115)", function()
	local R = rules()
	local held = { verdict = "take", at = 2268, hp = 0.97, target = "bb", toKill = 5.6, toDie = 9.3 }
	local verdict, wasHeld, revisit = R.Keep(held, 2269, 0.86, "leave", "bb", "meas-loses", 12.2, 3.3)
	T.eq(verdict, "leave", "replaces the held take at once")
	T.eq(wasHeld, false)
	T.eq(revisit, "meas-loses")
	T.eq(select(3, R.Keep(held, 2269, 0.86, "leave", "bb", "meas-dying", 12.2, 2.5)), "meas-dying")
	local d, untilAt, highUntil = R.LeaveLift({ verdict = "leave", why = "meas-loses", now = 2272, hp = 0.58 })
	T.eq(d, 0.96, "over attack 0.95 at 58%")
	T.eq(untilAt, 2275)
	T.eq(highUntil, 2275)
	T.eq((R.LeaveLift({ verdict = "leave", why = "meas-dying", now = 2273, hp = 0.7 })), 0.96, "meas-dying")
end)

T.test(
	"duel: a gap frame that keeps a take while the bot dies fast is a leave (game 114, duel-gap hit=false)",
	function()
		local R = rules()
		T.eq(R.GapDying("take", "kept", 2.5, false), true, "dies in 2.5s: leave")
		T.eq(R.GapDying("take", "kept", 3.5, false), false, "3.5s: kept")
		T.eq(R.GapDying("take", "kept", nil, false), false, "nothing measured")
		T.eq(R.GapDying("take", "kept", 2.5, true), false, "the laning stage")
		T.eq(R.GapDying("leave", "kept", 2.5, false), false, "already a leave")
		T.eq(R.GapDying(nil, "outnumbered", 2.5, false), false, "two heroes near: not a duel read")
		local src = T.read("bots/lib/systems/duel_rules.lua")
		T.ok(string.find(src, "duel-leave why=meas-dying", 1, true) ~= nil, "the gap leave is logged")
		T.ok(string.find(src, "toDieMeas=%.1f teamDpsMeas=%.0f", 1, true) ~= nil, "the measured values are logged")
	end
)

T.test("duel: the measured HP loss per second (games 114-115)", function()
	local R = rules()
	local samples = { { t = 100.0, hp = 2000 }, { t = 100.6, hp = 1900 } }
	T.eq(R.MeasuredLoss(samples, 100.6, 1900, 1.5), nil, "0.6s of samples: not yet for the team measure")
	T.near(R.MeasuredLoss(samples, 101.0, 1900), 100, 0.01, "1s: over the default minimum span")
	T.near(R.MeasuredLoss(samples, 101.6, 1700, 1.5), 300 / 1.6, 0.01, "300 HP in 1.6s")
	T.eq(R.MeasuredLoss(samples, 101.6, 2100, 1.5), 0, "healed: 0, not negative")
	T.eq(R.MeasuredLoss(samples, 103.0, 1700, 1.5), nil, "a gap: no rate")
	T.eq(R.MeasuredLoss(nil, 101, 1700), nil, "no samples")
end)

-- The spell burst counts once (#330, games 114-115; the flaw #351 found in its pick-off read). The numbers below are
-- illustrative: the old lines logged no estimate or attack rate (game 115 Leshrac t=631 toKill=5.0, t=632 47.0).
T.test("duel: our ready spells count once, the rest goes at attack speed (game 115, Leshrac t=631-632)", function()
	local R = rules()
	local toKill, burst = R.ToKill(900, 900, nil)
	T.near(toKill, 3.0, 0.001, "attack rate unknown: the old read, health / (estimate / 3)")
	T.eq(burst, nil, "no burst without an attack rate")
	toKill, burst = R.ToKill(800, 900, 50)
	T.near(toKill, 800 / 300, 0.001, "the estimate kills inside the 3s: as before")
	T.near(burst, 750, 0.001)
	toKill, burst = R.ToKill(1200, 720, 50)
	T.near(toKill, 12.6, 0.001, "burst 720 - 150 = 570 once, then (1200 - 570) / 50")
	T.near(burst, 570, 0.001)
	toKill, burst = R.ToKill(1200, 300, 150)
	T.near(toKill, 12.0, 0.001, "attack rate above the estimate's: no burst, the estimate's rate")
	T.eq(burst, 0)
	-- The verdict: the old read (240 per second) took the fight at toKill 5.0; with the burst counted once it is no
	-- take (12.6 against toDie 15.0 x 0.75), and a leave when the enemy kills us in 12.
	local s = { enemiesNear = 1, myHealth = 1200, enemyHealth = 1200, myDps = 240, enemyDps = 80, hp = 1 }
	local verdict, why, k = R.Verdict(s)
	T.eq(verdict, "take", "no attack rate: the old read")
	T.near(k, 5.0, 0.001)
	s.myAtk = 50
	local v2, why2, k2, d2, b2, a2 = R.Verdict(s)
	T.eq(v2, nil, "no take on a burst")
	T.eq(why2, "even")
	T.near(k2, 12.6, 0.001)
	T.near(d2, 15.0, 0.001, "toDie is not split")
	T.near(b2, 570, 0.001, "the burst is returned for the log")
	T.eq(a2, 50, "and the attack rate")
	s.enemyDps = 100
	T.eq((R.Verdict(s)), "leave", "dies in 12s, kills in 12.6s")
	T.eq(why, "wins")
end)

T.test("duel: the team's burst and attack rates, capped by the target's measured HP loss", function()
	local R = rules()
	local s = {
		enemiesNear = 1,
		myHealth = 1000,
		enemyHealth = 1500,
		myDps = 100,
		enemyDps = 100,
		allies = 3,
		teamDps = 400,
		myAtk = 40,
		teamAtk = 150,
		hp = 0.8,
	}
	-- Team estimate 1200 over 3s: burst 1200 - 450 = 750, then (1500 - 750) / 150 = 5.0 against toDie 10.
	local verdict, why, toKill, toDie, burst, atk = R.Verdict(s)
	T.eq(verdict, "take")
	T.eq(why, "team-wins")
	T.near(toKill, 5.0, 0.001)
	T.near(toDie, 10.0, 0.001)
	T.near(burst, 750, 0.001)
	T.eq(atk, 150, "the team's attack rate")
	-- The target loses 120 HP per second: toKill at least 1500 / 120 = 12.5, a lost team read with no verdict.
	s.teamDpsMeas = 120
	verdict, why, toKill = R.Verdict(s)
	T.eq(verdict, nil)
	T.eq(why, "team")
	T.near(toKill, 12.5, 0.001)
	-- One ally's attack rate unknown: the team reads as before (1500 / 400).
	s.teamDpsMeas, s.teamAtk = nil, nil
	verdict, why, toKill, toDie, burst = R.Verdict(s)
	T.near(toKill, 3.75, 0.001)
	T.eq(burst, nil)
	-- Under LEAVE_ALONE_HP the bot reads alone: 300 - 120 = 180 once, then (1500 - 180) / 40 = 33.
	s.hp, s.teamAtk = 0.15, 150
	verdict, why, toKill, toDie, burst, atk = R.Verdict(s)
	T.near(toKill, 33.0, 0.001)
	T.eq(atk, 40, "the bot's own attack rate")
	T.eq(verdict, "leave")
end)

T.test("duel: the attack rate read after armour, nil when it fails", function()
	local R = rules()
	local from = {
		GetAttackDamage = function()
			return 100
		end,
		GetSecondsPerAttack = function()
			return 1.25
		end,
	}
	local to = {
		GetActualIncomingDamage = function(_, damage)
			return damage * 0.8
		end,
	}
	T.near(R.AttackDps(from, to), 64, 0.001, "80 after armour every 1.25s")
	T.eq(R.AttackDps({}, to), nil, "a failed read")
	from.GetAttackDamage = function()
		return 0
	end
	T.eq(R.AttackDps(from, to), nil, "0 reads as unknown, not as a fight that never ends")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	local _, logged = string.gsub(src, "teamDpsMeas=%%.0f burst=%%.0f atk=%%.0f", "")
	T.eq(logged, 3, "take / leave, team-stay and lane-stay lines")
	T.ok(string.find(src, "allies=%d burst=%.0f atk=%.0f", 1, true) ~= nil, "the duel-hold line")
	T.ok(string.find(src, "teamDpsMeas=-1 burst=-1 atk=-1", 1, true) ~= nil, "the gap leave line")
end)

-- #330 item 54 (game 121): Huskar t=1812 `duel-leave why=meas-loses targetHp=1.00 teamDpsMeas=0` as Death Prophet's
-- self-Eul's ended (her HP rose 0.82 -> 1.00 inside the cyclone). An invulnerable or cycloned target pauses the read.
T.test(
	"duel: an invulnerable or cycloned target pauses the measure and the verdict (game 121, Huskar t=1812)",
	function()
		local R = rules()
		T.eq(R.MeasPause(false, nil), nil, "a normal target")
		T.eq(R.MeasPause(true, nil), "invuln", "IsInvulnerable")
		T.eq(R.MeasPause(false, "modifier_eul_cyclone"), "invuln", "cycloned")

		local state = { hp = 2000, invulnerable = false, modifiers = {} }
		local target = {
			GetPlayerID = function()
				return 7
			end,
			GetHealth = function()
				return state.hp
			end,
			IsInvulnerable = function()
				return state.invulnerable
			end,
			HasModifier = function(_, name)
				return state.modifiers[name] == true
			end,
		}
		T.eq(R.TargetMeasPause(target), nil, "no pause")
		state.modifiers.modifier_eul_cyclone = true
		local why, modifier = R.TargetMeasPause(target)
		T.eq(why, "invuln")
		T.eq(modifier, "modifier_eul_cyclone")
		state.modifiers.modifier_eul_cyclone = nil
		state.invulnerable = true
		why, modifier = R.TargetMeasPause(target)
		T.eq(why, "invuln")
		T.eq(modifier, "-", "IsInvulnerable only")
		T.eq(R.TargetMeasPause({}), nil, "a failed read does not pause")
		state.invulnerable = false

		-- Before the cyclone the team hits her: a rate once the samples span MEAS_TEAM_SPAN.
		local bot = {}
		local now = 100
		local meas
		local function Measure()
			return select(2, R.SampleTarget(bot, target, now, R.TargetMeasPause(target) ~= nil))
		end
		for _ = 1, 9 do
			meas = Measure()
			now = now + 0.2
			state.hp = state.hp - 40
		end
		T.ok(meas ~= nil and meas > 150, "the hits are measured: " .. tostring(meas))
		-- Cycloned: she heals and no damage lands. No sample, no rate, the samples dropped.
		state.modifiers.modifier_eul_cyclone = true
		for _ = 1, 12 do
			state.hp = state.hp + 30
			meas = Measure()
			T.eq(meas, nil, "no measure while cycloned")
			now = now + 0.2
		end
		T.eq(bot._duelMeasTargetSamples, nil, "samples dropped")
		-- After it: nothing until MEAS_TEAM_SPAN, and never the 0 the heal inside the cyclone read in game 121.
		state.modifiers.modifier_eul_cyclone = nil
		local start = now
		while now - start < R.MEAS_TEAM_SPAN - 0.05 do
			meas = Measure()
			T.eq(meas, nil, "too soon after the cyclone")
			now = now + 0.2
			state.hp = state.hp - 60
		end
		meas = Measure()
		T.ok(meas ~= nil and meas > 0, "measured again after the span: " .. tostring(meas))

		local src = T.read("bots/lib/systems/duel_rules.lua")
		T.ok(string.find(src, "[SHy-DUEL] t=%.0f %s meas-pause why=%s target=%s", 1, true) ~= nil, "logged")
		T.ok(
			string.find(src, "local pauseWhy, pauseModifier = DuelRules.TargetMeasPause(target)", 1, true) ~= nil,
			"Read"
		)
		T.ok(
			string.find(
				src,
				"SampleTarget(bot, heldHandle, now, DuelRules.TargetMeasPause(heldHandle) ~= nil)",
				1,
				true
			) ~= nil,
			"the gap samples pause too"
		)
	end
)

T.test("duel: a badly lost lane trade keeps the laner at the edge (game 184 fix, 2:42 Sniper)", function()
	local R = rules()
	T.eq(R.EDGE_RATIO, 0.5)
	-- 2:42 mid: toKill 23-83s, toDie 10-17s: edge.
	T.eq(R.LaneEdge(false, "lane-trade", 30, 12, 0.7), true, "toDie under half of toKill")
	T.eq(R.LaneEdge(false, "lane-trade", 20, 12, 0.7), false, "a close trade stays a trade")
	T.eq(R.LaneEdge(false, "wins", 5, 12, 0.7), false, "a won read")
	T.eq(R.LaneEdge(false, "lane-trade", nil, 12, 0.7), false, "no read")
	-- Held until the HP share is back to 0.6 or the read turns.
	T.eq(R.LaneEdge(true, "lane-trade", 20, 12, 0.5), true, "held under 0.6")
	T.eq(R.LaneEdge(true, "lane-trade", 20, 12, 0.65), false, "HP back")
	T.eq(R.LaneEdge(true, "wins", 5, 12, 0.5), false, "the read turned")
	T.eq(R.LaneEdge(true, "even", 12, 12, 0.5), false, "even")
	local src = T.read("bots/mode_laning_generic.lua")
	T.ok(string.find(src, '"/lib/systems/lane_duel_edge").Apply, bot)', 1, true) ~= nil, "the laning Think asks")
end)

T.test("duel: game 186 lane leaves: measured time, no wave, burst, tower (Sniper 8:19, Bex 5:21)", function()
	local R = rules()
	-- A lost lane read with toKill and toDie in seconds (both sides 100 damage per second), plus the game 186 fields.
	local function laneRead(hp, toKill, toDie, extra)
		local s = {
			enemiesNear = 1,
			myHealth = toDie * 100,
			enemyHealth = toKill * 100,
			myDps = 100,
			enemyDps = 100,
			hp = hp,
			laning = true,
			laneOthers = 0,
			ourCreeps = 3,
		}
		for key, value in pairs(extra or {}) do
			s[key] = value
		end
		return R.Verdict(s)
	end
	-- A plain lost trade still stays (game 106 decision).
	T.eq(select(2, laneRead(0.73, 28.8, 12.3)), "lane-trade", "Bex t=313 read alone")
	-- Sniper t=496: hp=0.42 toDie=7.2 toDieMeas=3.1: the measured time leaves.
	local verdict, why, _, toDie = laneRead(0.42, 20, 7.2, { toDieMeas = 3.1 })
	T.eq(verdict, "leave", "Sniper t=496")
	T.eq(why, "lane-meas")
	T.near(toDie, 3.1, 0.01, "the measured time is read out")
	-- A short measured burst at high HP stays a trade (LANE_MEAS_HP).
	T.eq(select(2, laneRead(0.9, 20, 12, { toDieMeas = 5 })), "lane-trade", "90% HP")
	-- A measured time over the estimate changes nothing (Bex: 20.4 against 12.3).
	T.eq(select(2, laneRead(0.73, 28.8, 12.3, { toDieMeas = 20.4 })), "lane-trade", "Bex meas 20.4")
	-- Sniper t=493: our wave gone.
	T.eq(select(2, laneRead(0.72, 20, 10, { ourCreeps = 0 })), "lane-no-wave", "no creep of ours")
	T.eq(select(2, laneRead(0.72, 20, 10, { ourCreeps = nil })), "lane-trade", "not counted")
	-- Game 252 t=-36: no lane creep exists before the horn, and the first wave needs its walk.
	T.eq(R.LaneLeave({ hp = 0.72, ourCreeps = R.LaneWave(-36, 0) }), nil, "before the horn")
	T.eq(R.LaneLeave({ hp = 0.72, ourCreeps = R.LaneWave(10, 0) }), nil, "the first wave is on its way")
	T.eq(R.LaneLeave({ hp = 0.72, ourCreeps = R.LaneWave(493, 0) }), "lane-no-wave", "later it counts")
	T.eq(R.LaneLeave({ hp = 0.72, ourCreeps = R.LaneWave(493, 3) }), nil, "our wave is there")
	-- Bex t=313-315: 0.73 -> 0.32 in 2 s: a burst.
	T.eq(select(2, laneRead(0.32, 24.6, 9, { hpDrop = 0.41 })), "lane-burst", "Bex HP fell 0.41")
	T.eq(
		select(2, laneRead(0.6, 24.6, 9.5, { hpDrop = 0.2 })),
		"lane-trade",
		"0.2 is no burst (9.5 s: over the game 189 lane-loses cap)"
	)
	T.eq(select(2, laneRead(0.7, 24.6, 9, { stunnedWithAlly = true })), "lane-burst", "stunned, the target's ally near")
	-- Bex t=312: 926 from the Dire top T1 (range 700 + 300): a lost read there leaves.
	T.eq(select(2, laneRead(0.73, 28.8, 12.3, { towerNear = true })), "lane-tower", "near their tower")
	T.eq(select(2, laneRead(0.73, 28.8, 12.3, { towerOnUs = true })), "lane-tower", "under their tower")
	-- A won or even read under their tower in lane is still no verdict, and outside the lane as before.
	T.eq(select(2, laneRead(0.9, 5, 12, { towerOnUs = true })), "tower", "won read under the tower")
	T.eq(
		select(
			2,
			R.Verdict({
				enemiesNear = 1,
				towerOnUs = true,
				myHealth = 500,
				enemyHealth = 2000,
				myDps = 100,
				enemyDps = 100,
			})
		),
		"tower",
		"after the lane"
	)
	-- The new leaves are lifted like the other lane dangers.
	for _, leaveWhy in ipairs({ "lane-meas", "lane-no-wave", "lane-burst", "lane-tower" }) do
		T.eq((R.LeaveLift({ verdict = "leave", why = leaveWhy, now = 300, hp = 0.5 })), 0.96, leaveWhy .. " lifted")
	end
end)

T.test("duel: game 186 HP drop over the last 3 s", function()
	local R = rules()
	local samples = {}
	T.near(R.SampleHpDrop(samples, 313, 0.73), 0, 0.001, "first sample")
	T.near(R.SampleHpDrop(samples, 314, 0.55), 0.18, 0.001)
	T.near(R.SampleHpDrop(samples, 315, 0.32), 0.41, 0.001, "Bex 0.73 -> 0.32")
	T.near(R.SampleHpDrop(samples, 316.5, 0.30), 0.25, 0.001, "the 313 sample is gone")
	T.ok(#samples <= 4, "old samples dropped")
	T.near(R.SampleHpDrop(samples, 316.6, 0.30), 0.25, 0.001, "no sample inside 0.25 s")
end)

T.test("duel: game 186 edge spot never inside their tower range", function()
	local src = T.read("bots/lib/systems/lane_duel_edge.lua")
	T.ok(string.find(src, "X.SpotNearEnemyTower(bot, spot)", 1, true) ~= nil, "the edge step checks the tower")
	T.ok(string.find(src, "DuelRules.LANE_TOWER_PAD", 1, true) ~= nil, "same pad as the leave")
	local R = rules()
	T.eq(R.LaneEdge(true, "lane-burst", 20, 12, 0.5), true, "a held edge stays through a lane leave read")
end)

T.test("hero hit: no hit with 2+ enemy creeps near, unless it kills or our creeps hold them (live game 187)", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/hero_hit_aggro_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/hero_hit_aggro_rules")
	-- Live game 187 at 1:23: Sniper by MudBot's Sniper at full HP (~700), 4 enemy creeps around him, his hit ~45.
	T.eq(R.HitDrawsAggro(4, 1, 700, 45), true, "4 enemy creeps, full-HP target: no hit")
	T.eq(R.HitDrawsAggro(1, 0, 700, 45), false, "one enemy creep: the hit is fine")
	T.eq(R.HitDrawsAggro(0, 0, 700, 45), false, "no creeps")
	T.eq(R.HitDrawsAggro(3, 0, 80, 45), false, "dies to two hits: take it")
	T.eq(R.HitDrawsAggro(3, 0, 100, 45), true, "needs three hits: no")
	T.eq(R.HitDrawsAggro(2, 5, 700, 45), false, "our creeps outnumber theirs by 3: they keep the aggro")
	T.eq(R.HitDrawsAggro(2, 4, 700, 45), true, "outnumber by 2 only: no")
end)

T.test("duel: game 188 lane leaves: badly lost, creep aggro, a hero out of sight (Lion 7:57)", function()
	local R = rules()
	local function laneRead(hp, toKill, toDie, extra)
		local s = {
			enemiesNear = 1,
			myHealth = toDie * 100,
			enemyHealth = toKill * 100,
			myDps = 100,
			enemyDps = 100,
			hp = hp,
			laning = true,
			laneOthers = 0,
			ourCreeps = 3,
		}
		for key, value in pairs(extra or {}) do
			s[key] = value
		end
		return R.Verdict(s)
	end
	-- Lion t=475: `duel-lane-stay hp=0.64 toKill=16.0 toDie=7.6 act=edge`, dead at t=477.
	local verdict, why = laneRead(0.64, 16.0, 7.6)
	T.eq(verdict, "leave", "Lion t=475: no edge stay")
	T.eq(why, "lane-loses")
	-- The game 106 / 186 reads with toDie over 9 s stay lane trades (game 189: the cap went from 8 to 9 s).
	T.eq(select(2, laneRead(0.90, 32.5, 19.2)), "lane-trade", "Huskar game 106 t=372")
	T.eq(select(2, laneRead(0.40, 15.8, 8.2)), "lane-loses", "Huskar game 110 t=354 alone (dead 4 s later)")
	T.eq(select(2, laneRead(0.6, 24.6, 9.5)), "lane-trade", "Bex 9.5 s")
	-- 6 enemy creeps on him (`creep-aggro-hold start creeps=6`), in a closer read: lane-creeps.
	T.eq(select(2, laneRead(0.79, 16.0, 12, { creepHitters = 6 })), "lane-creeps", "6 creeps on us")
	T.eq(select(2, laneRead(0.79, 16.0, 12, { creepHitters = 2 })), "lane-trade", "2 creeps: a trade")
	-- An enemy hero out of sight (`death ... missing=1`) under 75% HP: lane-missing.
	T.eq(select(2, laneRead(0.70, 16.0, 12, { laneMissing = 1 })), "lane-missing", "missing at 70%")
	T.eq(select(2, laneRead(0.80, 16.0, 12, { laneMissing = 1 })), "lane-trade", "missing at 80%: a trade")
	-- Not counted (nil) changes nothing.
	T.eq(select(2, laneRead(0.70, 16.0, 12, { laneMissing = nil, creepHitters = nil })), "lane-trade", "not counted")
	-- A won read is untouched.
	T.eq((laneRead(0.6, 3, 12, { creepHitters = 6, laneMissing = 1 })), "take", "a won read")
	-- The new leaves are lifted like the other lane dangers, and logged.
	for _, leaveWhy in ipairs({ "lane-loses", "lane-creeps", "lane-missing" }) do
		T.eq((R.LeaveLift({ verdict = "leave", why = leaveWhy, now = 475, hp = 0.64 })), 0.96, leaveWhy .. " lifted")
		T.eq(R.LANE_LEAVE_LOGGED[string.sub(leaveWhy, 6)], true, leaveWhy .. " logged")
	end
	-- The edge does not apply to a leave read (game 184: only a lane trade starts it).
	T.eq(R.LaneEdge(false, "lane-loses", 16.0, 7.6, 0.64), false, "no new edge on a leave")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "ecreeps=%s missing=%s", 1, true) ~= nil, "duel-lane-leave prints ecreeps= / missing=")
	T.ok(string.find(src, "creepHitters = creepHitters,", 1, true) ~= nil, "Read passes the creep hitters")
	T.ok(string.find(src, "laneMissing = laneMissing,", 1, true) ~= nil, "Read passes the missing heroes")
end)

T.test("duel: game 188/189 a lane retreat is held until HP, gone or its cap, then laning gets its turn", function()
	local R = rules()
	local function step(held, now, desire, active, hp, extra)
		local s = {
			now = now,
			desire = desire,
			retreatActive = active,
			hp = hp,
			enemyNear = true,
			inLane = true,
		}
		for key, value in pairs(extra or {}) do
			s[key] = value
		end
		return R.LaneRetreatHold(held, s)
	end
	-- Game 188, CM t=200: retreat 0.41 wins at 29% HP; t=201 it dropped under laning (0.30).
	local out, held, why = step(nil, 200, 0.41, true, 0.29)
	T.near(out, 0.41, 0.001, "t=200: retreat as is")
	T.ok(held ~= nil and held.d ~= nil, "t=200: held")
	out, held, why = step(held, 201, 0.28, true, 0.29)
	T.near(out, 0.41, 0.001, "t=201: kept over laning 0.30")
	T.eq(why, "hold")
	-- Under half HP the old 3 s timer is gone: still held at t=206.
	out, held, why = step(held, 206, 0.28, true, 0.30)
	T.near(out, 0.41, 0.001, "t=206: still kept (under 50%, cap 15 s)")
	out, held, why = step(held, 216, 0.28, true, 0.30)
	T.eq(why, "cap", "t=216: 15 s cap under half HP")
	-- HP back 5% above the lowest of the retreat (a salve): let go.
	out, held = step(nil, 200, 0.41, true, 0.29)
	out, held, why = step(held, 201, 0.28, true, 0.34)
	T.near(out, 0.28, 0.001, "HP back: let go")
	T.eq(why, "hp")
	-- Game 189, Mars t=254-261 at 71-78% HP: retreat 0.33, then 0.00 for 2.5 s; the 3 s timer let laning in at
	-- t=257 and retreat won again at t=261. Now: held to the 5 s cap, then a light retreat stays under laning 4 s.
	out, held = step(nil, 254.4, 0.33, true, 0.71)
	out, held, why = step(held, 257.0, 0.00, true, 0.74)
	T.near(out, 0.33, 0.001, "t=257: still held (was expired)")
	T.eq(why, "hold")
	out, held, why = step(held, 259.5, 0.00, false, 0.75)
	T.eq(why, "cap", "t=259.5: 5 s cap at 71%+")
	out, held, why = step(held, 261.0, 0.33, false, 0.78)
	T.near(out, 0.15, 0.001, "t=261: the light retreat stays under laning 0.30")
	T.eq(why, "reenter")
	out, held, why = step(held, 262.0, 0.60, false, 0.78)
	T.near(out, 0.60, 0.001, "a real retreat (0.5+) is not kept down")
	out, held, why = step(held, 264.0, 0.33, false, 0.78)
	T.near(out, 0.33, 0.001, "4 s after the end: no re-entry cap")
	-- Count the flips of the game's sequence: Mars t=254-270, retreat raw 0.33 at t=254-255 and again at t=261-262,
	-- 0.00 between, laning 0.28. Game 189 (3 s timer): retreat, laning at 257, retreat at 261, laning at 264 = 4
	-- changes; now at most 2 (into the retreat, back to laning).
	local function flips(stepper)
		local h, mode, changes = nil, "laning", 0
		for i = 0, 32 do
			local now = 254 + i * 0.5
			local raw = ((now <= 255) or (now >= 261 and now <= 262)) and 0.33 or 0.0
			local d
			d, h = stepper(h, now, raw, mode == "retreat", 0.72)
			local nextMode = (d > 0.28) and "retreat" or "laning"
			if nextMode ~= mode then
				changes = changes + 1
			end
			mode = nextMode
		end
		return changes
	end
	T.ok(flips(step) <= 2, "game-like sequence: at most 2 mode changes (" .. flips(step) .. ")")
	-- Lion t=157-163: retreat 0.31 against laning 0.26.
	out, held = step(nil, 160, 0.31, true, 0.62)
	out = step(held, 160.5, 0.24, true, 0.62)
	T.near(out, 0.31, 0.001, "Lion: kept")
	-- No enemy hero near at 50%+ HP: let go. Under 50% (CM t=327 at 34%, enemies=0) it holds.
	out, held = step(nil, 200, 0.41, true, 0.62)
	out, held, why = step(held, 201, 0.28, true, 0.62, { enemyNear = false })
	T.near(out, 0.28, 0.001, "no enemy near at 62%")
	T.eq(why, "gone")
	out, held = step(nil, 310, 0.39, true, 0.34, { enemyNear = false })
	T.ok(held ~= nil and held.d ~= nil, "CM t=310: held with no enemy at 34%")
	out, held, why = step(held, 313, 0.25, true, 0.34, { enemyNear = false })
	T.near(out, 0.39, 0.001, "CM t=313: kept over laning 0.30")
	out, held = step(nil, 700, 0.41, true, 0.29, { inLane = false })
	T.eq(held, nil, "outside the laning stage: nothing held")
	-- A retreat under 0.25, or one that is not the active mode, starts no hold.
	out, held = step(nil, 200, 0.2, true, 0.29)
	T.eq(held, nil, "under 0.25")
	out, held = step(nil, 200, 0.41, false, 0.29)
	T.eq(held, nil, "not active")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "lane-retreat-hold desire=%.2f", 1, true) ~= nil, "logged")
	T.ok(string.find(src, "lane-retreat-reenter desire=%.2f", 1, true) ~= nil, "re-entry logged")
	T.ok(string.find(src, "lane-retreat-hold-end why=take", 1, true) ~= nil, "a take end is logged")
	T.ok(string.find(src, "DuelRules.LaneRetreatHold(bot._laneRetreatHold", 1, true) ~= nil, "WrapRetreat asks")
end)

T.test("duel: game 189 Lion's lane deaths: lane-loses at 8.2 s, creeps, and the creep cap on fight modes", function()
	local R = rules()
	local function laneRead(hp, toKill, toDie, extra)
		local s = {
			enemiesNear = 1,
			myHealth = toDie * 100,
			enemyHealth = toKill * 100,
			myDps = 100,
			enemyDps = 100,
			hp = hp,
			laning = true,
			laneOthers = 0,
			ourCreeps = 3,
		}
		for key, value in pairs(extra or {}) do
			s[key] = value
		end
		return R.Verdict(s)
	end
	-- Lion t=49: `duel-lane-stay act=edge toKill=20.0 toDie=8.2`, dead at t=62.
	local verdict, why = laneRead(0.70, 20.0, 8.2)
	T.eq(verdict, "leave", "t=49: no edge stay")
	T.eq(why, "lane-loses")
	-- Over 9 s, the ratio alone with 2 enemy creeps on us.
	T.eq(select(2, laneRead(0.70, 20.0, 11.0, { creepHitters = 2 })), "lane-loses", "11 s with 2 creeps")
	T.eq(select(2, laneRead(0.70, 20.0, 11.0, { creepHitters = 1 })), "lane-trade", "11 s with 1 creep")
	T.eq(select(2, laneRead(0.70, 16.0, 11.0, { creepHitters = 2 })), "lane-trade", "11 against 16: not under 0.6")
	-- The creep cap: Lion t=566 attack 0.91 at 74% HP with 6 creeps; t=430 team roam 0.64 with 7.
	local d, untilAt = R.LaneCreepCap({ now = 566, inLane = true, fightMode = true, creepHitters = 6 })
	T.eq(d, 0.96, "t=566: retreat over attack 0.95")
	d = R.LaneCreepCap({ now = 568, inLane = true, fightMode = false, creepHitters = 0, untilAt = untilAt })
	T.eq(d, 0.96, "kept 3 s while retreating")
	d = R.LaneCreepCap({ now = 569.5, inLane = true, fightMode = false, creepHitters = 0, untilAt = untilAt })
	T.eq(d, nil, "ends after 3 s")
	T.eq((R.LaneCreepCap({ now = 430, inLane = true, fightMode = true, creepHitters = 2 })), nil, "2 creeps: no cap")
	T.eq((R.LaneCreepCap({ now = 430, inLane = true, fightMode = false, creepHitters = 7 })), nil, "laning: no cap")
	T.eq((R.LaneCreepCap({ now = 700, inLane = false, fightMode = true, creepHitters = 7 })), nil, "after laning")
	T.eq(
		(R.LaneCreepCap({ now = 430, inLane = true, fightMode = true, creepHitters = 7, takeToKill = 2.5 })),
		nil,
		"a take that kills in 2.5 s goes on"
	)
	-- Mars t=414-415: a take one second after a lane leave does not end the lift in the laning stage.
	local lift, u, h = R.LeaveLift({ verdict = "leave", why = "lane-missing", now = 414, hp = 0.61 })
	T.eq(lift, 0.96, "t=414: lane-missing lifted")
	lift = R.LeaveLift({ verdict = "take", now = 415, untilAt = u, highUntil = h, hp = 0.62 })
	T.eq(lift, 0.96, "t=415: the take does not end it")
	lift = R.LeaveLift({ verdict = "take", now = 417.5, untilAt = u, highUntil = h, hp = 0.62 })
	T.eq(lift, nil, "after its 3 s the take wins")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "lane-creep-cap mode=%s desire=%.2f creeps=%d", 1, true) ~= nil, "cap logged")
end)

-- #503 (live game 5282e6b, 70:25): Bloodseeker held the Aegis and printed `duel-leave why=loses target=huskar hp=0.44
-- targetHp=0.40 toKill=4.0 toDie=3.7 allies=1`. With the Aegis (time to die 3.7 x 2 + 5 = 12.4) the duel goes on.
T.test("duel: the Aegis carrier keeps a near-even lost duel (Bloodseeker 70:25)", function()
	local R = rules()
	local s = { enemiesNear = 1, myHealth = 740, enemyHealth = 800, myDps = 200, enemyDps = 200, hp = 0.44, allies = 1 }
	local verdict, why, toKill, toDie = R.Verdict(s)
	T.eq(verdict, "leave", "the read without the Aegis")
	T.eq(why, "loses")
	T.near(toKill, 4.0, 1e-9, "toKill")
	T.near(toDie, 3.7, 1e-9, "toDie")
	local aegisVerdict, aegisWhy, toDieAegis = R.AegisLeave(verdict, why, true, toKill, toDie, 1, 1)
	T.eq(aegisVerdict, nil, "with the Aegis: no leave")
	T.eq(aegisWhy, "aegis-fight")
	T.near(toDieAegis, 12.4, 1e-9, "Aegis time to die")
	T.eq((R.AegisLeave(verdict, why, false, toKill, toDie, 1, 1)), "leave", "without the Aegis: leaves")
	-- Lost even with the second life: 30s to kill against 12.4.
	T.eq((R.AegisLeave("leave", "loses", true, 30, 3.7, 1, 1)), "leave", "lost anyway")
	-- Other leaves are unchanged, and a take stays a take.
	T.eq((R.AegisLeave("leave", "team-dying", true, 4.0, 1.5, 2, 1)), "leave", "team-dying unchanged")
	T.eq((R.AegisLeave("take", "wins", true, 2.0, 9.0, 1, 1)), "take", "take unchanged")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	local aegisAt = string.find(src, 'DuelRules.AegisLeave(verdict, why, bot:FindItemSlot("item_aegis") >= 0', 1, true)
	local keepAt = string.find(src, "DuelRules.Keep(prevHeld, now, hp, verdict, target, why, toKill, toDie)", 1, true)
	T.ok(aegisAt ~= nil and keepAt ~= nil and aegisAt < keepAt, "Read asks before the hold")
end)

-- #330 game 213/215 fix: the fog count (fog_fight_rules.lua). Enemy heroes known near the target but not in the
-- bot's duel list end a team stay and a take.
T.test("duel: game 213 Sniper t=1733, 3 of us and 2 more enemies last seen near: no team stay, no team take", function()
	local R = rules()
	-- Sniper on Bloodseeker: toKill 9.6, toDie 4.7 with 3 allies (the logged duel-team-stay).
	local s = {
		enemiesNear = 1,
		myHealth = 470,
		enemyDps = 100,
		enemyHealth = 960,
		myDps = 50,
		allies = 3,
		teamDps = 100,
		hp = 0.98,
	}
	local verdict, why = R.Verdict(s)
	T.eq(verdict, nil, "without the fog count: the logged team stay")
	T.eq(why, "team")
	-- Wisp and Puck last seen near 3s ago: 3 of us against 3.
	s.fogOthers = 2
	verdict, why = R.Verdict(s)
	T.eq(verdict, "leave", "3 against 3, lost read: leave")
	T.eq(why, "fog-loses")
	-- Techies in sight farther out too: 3 against 4.
	s.fogOthers = 3
	verdict, why = R.Verdict(s)
	T.eq(verdict, "leave")
	T.eq(why, "fog-outnumbered")
	-- A winning read one short (3 against 4): no take, no leave; two short (3 against 5): leave.
	s.teamDps = 300
	T.eq(select(2, R.Verdict(s)), "fog-even", "3 against 4, winning read: no verdict")
	s.fogOthers = 4
	T.eq(select(2, R.Verdict(s)), "fog-outnumbered", "3 against 5: leave")
	s.teamDps = 100
	-- A won team read with 3 against 3: no take.
	s.fogOthers, s.teamDps = 2, 300
	verdict, why = R.Verdict(s)
	T.eq(verdict, nil, "3 against 3: no take")
	T.eq(why, "fog-even")
	s.fogOthers = nil
	T.eq(select(2, R.Verdict(s)), "team-wins", "without the fog count: the take as before")
	-- A target that dies within FOG_KILL_SECONDS is still taken.
	s.fogOthers, s.enemyHealth, s.teamDps = 3, 100, 600
	T.eq(select(2, R.Verdict(s)), "team-wins", "a kill in under 2s: take")
	-- In the laning stage the fog count is not used (the lane has its own lane-missing read).
	s.enemyHealth, s.teamDps, s.laning = 960, 100, true
	T.ok(select(2, R.Verdict(s)) ~= "fog-loses" and select(2, R.Verdict(s)) ~= "fog-outnumbered", "lane: no fog")
end)

T.test("duel: game 215 Pudge t=4582, 2 of us beside Radiant's five: leave, lifted over the push", function()
	local R = rules()
	-- duel-take why=team-wins target=wisp toKill=11.5 toDie=39.7 allies=2.
	local s = {
		enemiesNear = 1,
		myHealth = 3970,
		enemyDps = 100,
		enemyHealth = 1150,
		myDps = 50,
		allies = 2,
		teamDps = 100,
		hp = 1.0,
	}
	T.eq(select(2, R.Verdict(s)), "team-wins", "as logged")
	s.fogOthers = 4
	local verdict, why = R.Verdict(s)
	T.eq(verdict, "leave")
	T.eq(why, "fog-outnumbered")
	-- The leave replaces a held take at once, and is lifted over push_bot 0.86.
	local held = { verdict = "take", at = 4582, hp = 1.0, target = "wisp", toKill = 11.5, toDie = 39.7 }
	T.eq(R.Keep(held, 4582.5, 1.0, "leave", "wisp", "fog-outnumbered", 11.5, 39.7), "leave", "held take replaced")
	local lift =
		R.LeaveLift({ verdict = "leave", why = "fog-outnumbered", now = 4582, hp = 1.0, toKill = 11.5, toDie = 39.7 })
	T.ok(lift ~= nil and lift > 0.86, "lifted over push 0.86")
	-- A fog-even read ends a held take too.
	T.eq(R.Keep(held, 4582.5, 1.0, nil, "wisp", "fog-even", 11.5, 39.7), nil, "fog-even: the held take ends")
end)

T.test("duel: the duel lines carry the fog count, the read installs the fogged-cast probe", function()
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "duel-team-stay target=%s", 1, true) ~= nil)
	local _, n = string.gsub(src, "unseen=%%d seen=%%d src=%%s fog=%%s unplaced=%%d far=%%d", "")
	T.eq(n, 3, "duel-team-stay, duel-take/leave and duel-fog-skip")
	T.ok(string.find(src, "pcall(FogFight.Tick)", 1, true) ~= nil, "the probe is installed from the read")
	local fog = T.read("bots/lib/systems/fog_fight.lua")
	T.ok(string.find(fog, "[SHy-FOGCAST]", 1, true) ~= nil)
	T.ok(string.find(fog, "skipped=%d range=%s", 1, true) ~= nil, "the cast range is logged")
	T.ok(string.find(fog, "AddCastListener", 1, true) ~= nil, "the shared cast callback")
	T.ok(string.find(fog, "InstallCastCallback", 1, true) == nil, "no second cast callback")
end)

T.test("duel: an ally that has just left the same target still counts (game 216 fix, t=1168)", function()
	local R = rules()
	local pudge = "pudge" -- the same handle compares equal (SameHero: a == b)
	local held = { verdict = "leave", at = 1168, since = 1168, target = pudge, why = "fog-outnumbered" }
	T.eq(R.AllyLeaving(held, 1168.5, pudge), true, "0.5 s into Puck's leave on Pudge")
	T.eq(R.AllyLeaving(held, 1169, pudge), false, "held 1 s: no longer")
	-- An agreeing read renews held.at, not since.
	held.at = 1168.9
	T.eq(R.AllyLeaving(held, 1169.2, pudge), false, "since, not the renewed at")
	-- Without since (a hold made elsewhere): at.
	T.eq(R.AllyLeaving({ verdict = "leave", at = 1168, target = pudge }, 1168.4, pudge), true)
	T.eq(
		R.AllyLeaving({ verdict = "leave", at = 1168, since = 1168, target = "riki" }, 1168.4, pudge),
		false,
		"another target"
	)
	T.eq(R.AllyLeaving({ verdict = "take", at = 1168, since = 1168, target = pudge }, 1168.4, pudge), false, "a take")
	T.eq(R.AllyLeaving(nil, 1168.4, pudge), false, "a human ally")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(
		string.find(src, "DuelRules.AllyLeaving(ally._duelHeld, now, target)", 1, true) ~= nil,
		"read in the ally count"
	)
	T.ok(string.find(src, "since = now,", 1, true) ~= nil, "a new hold records since")
	local _, n = string.gsub(src, "far=%%d dropped=%%s leaving=%%d", "")
	T.eq(n, 3, "the duel lines carry dropped= and leaving=")
end)

-- Two or more enemy heroes on a laner. Maintainer, 2026-12-25: "agree for the lane fights, leave if the hero would die
-- sooner".
T.test("duel: a laner leaves two enemy heroes when he dies first (game 251 t=55)", function()
	local R = rules()
	local function gang(hp, toKill, toDie, toDieMeas)
		local verdict, why = R.LaneGang({ hp = hp, toKill = toKill, toDie = toDie, toDieMeas = toDieMeas })
		return verdict, why
	end
	-- Game 251 t=55, Io against two at 40%: `burst-would ttd=3.5 attackers=2 dmg=243`; he died seconds later.
	T.eq((gang(0.40, 20, 3.5)), "leave")
	T.eq(select(2, gang(0.40, 20, 3.5)), "lane-gang")
	T.eq(select(2, gang(0.40, 2, 3.5)), "kill", "his kill comes first: he stays")
	T.eq((gang(0.45, 9, 12, 5)), "leave", "the HP he really loses is the shorter time")
	T.eq(select(2, gang(0.45, 9)), "trade", "none of them reaches him and nothing is lost")
	-- Above half HP the estimate (every ready spell of two heroes) does not count, only what he really loses.
	T.eq(select(2, gang(0.90, 13, 4)), "trade", "a lane trade (game 106 decision)")
	T.eq((gang(0.65, 13, 4, 3.1)), "leave", "0.65 and dead in 3.1 s at this rate")
	T.eq(select(2, gang(0.65, 13, 4, 8)), "trade", "8 s is no danger")
	T.eq(select(2, gang(0.65, 2.5, 4, 3.1)), "kill")
	local lift = R.LeaveLift({ verdict = "leave", why = "lane-gang", now = 55, hp = 0.40, toKill = 20, toDie = 3.5 })
	T.eq(lift, 0.96, "over Valve's attack 0.95")
end)

T.test("duel: the two-hero lane read lifts the retreat for 3 s, and only in lane", function()
	local Stub = T.stub
	local function scene(time)
		local bot = Stub.reset({ hero = "npc_dota_hero_wisp", team = TEAM_RADIANT, time = time })
		package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
		local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
		local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
		for i = 1, 5 do
			ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
			theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
		end
		bot._loc, bot._hp, bot._maxHp = Vector(0, 0, 0), 240, 600
		theirs[1]._loc, theirs[2]._loc = Vector(200, 0, 0), Vector(300, 100, 0)
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		bot.GetEstimatedDamageToTarget = function()
			return 60
		end
		for i = 1, 2 do
			theirs[i]._hp, theirs[i]._maxHp = 700, 700
			theirs[i].GetEstimatedDamageToTarget = function()
				return 105
			end
		end
		local desire = R.WrapRetreat(function()
			return 0.2
		end)
		return bot, R, theirs, desire
	end
	local bot, R, theirs, desire = scene(55)
	local verdict, _, why = R.Read(bot)
	T.eq(verdict, "leave", "240 HP against 70 a second, 700 HP at 20 a second")
	T.eq(why, "lane-gang")
	T.near(desire(), 0.96, 0.001, "the retreat is lifted")
	local found = false
	for _, line in ipairs(Stub.printed) do
		found = found or string.find(line, "lane-gang act=leave why=lane-gang", 1, true) ~= nil
	end
	T.ok(found, "the log line")
	-- They go: the lift runs out 3 s after the last read.
	theirs[1]._loc, theirs[2]._loc = Vector(5000, 0, 0), Vector(5000, 100, 0)
	bot.WasRecentlyDamagedByAnyHero = function()
		return false
	end
	Stub.time = 57
	T.near(desire(), 0.96, 0.001)
	Stub.time = 58.5
	T.near(desire(), 0.2, 0.001, "over")
	-- After the laning stage two enemy heroes are the retreat mode's own business, as before.
	bot, R = scene(900)
	T.eq((R.Read(bot)), nil, "15:00")
end)

T.test("duel: the fog count by HP (maintainer, 2026-12-27; live game bebd18b t=1768)", function()
	local R = rules()
	-- Terrorblade (55%) on Dazzle (45%): toKill 2.1 (525 HP at 250 a second), toDie 15.4 (1540 HP at 100 a second),
	-- alone, with Earthshaker (seen, 0.77) and Naga Siren (lastseen) as the fog count's others.
	local s =
		{ enemiesNear = 1, myHealth = 1540, enemyDps = 100, enemyHealth = 525, myDps = 250, allies = 1, hp = 0.55 }
	s.fogOthers = 2
	local verdict, why, toKill, toDie = R.Verdict(s)
	T.eq(why, "fog-outnumbered", "by heads: the logged leave")
	T.near(toKill, 2.1, 1e-6)
	T.near(toDie, 15.4, 1e-6)
	-- Her own sample (0.09): dropped as low by the fog count, one other at 0.77. A clear take: take.
	s.fogOthers, s.fogWeight = 1, 0.77
	verdict, why = R.Verdict(s)
	T.eq(verdict, "take", "1 against Dazzle and a 77% Earthshaker, 2.1 s to kill")
	T.eq(why, "wins")
	-- Counted at her sample's HP: 0.77 + 0.09, still under one hero.
	s.fogOthers, s.fogWeight = 2, 0.86
	T.eq((R.Verdict(s)), "take", "0.86: a take")
	T.ok(R.FogClearTake(2.1, 15.4, 0.86, 1), "the clear take")
	-- Naga unread (a whole hero): 1.77 rounds to 2 others, the leave as before.
	s.fogWeight = 1.77
	T.eq(select(2, R.Verdict(s)), "fog-outnumbered", "unread HP counts full")
	-- Full-HP others count fully: one full other is not under one hero (fog-even, as by heads), two leave.
	s.fogOthers, s.fogWeight = 1, 1
	T.eq(select(2, R.Verdict(s)), "fog-even", "one full other: no take")
	s.fogOthers, s.fogWeight = 2, 2
	T.eq(select(2, R.Verdict(s)), "fog-outnumbered", "two full others: leave")
	-- Not a clear take (a slow kill): the others count as whole heroes from the weight.
	s.enemyHealth = 1500 -- 6 s to kill
	s.fogOthers, s.fogWeight = 2, 0.86
	T.eq(select(2, R.Verdict(s)), "fog-even", "0.86 -> one hero: 1 against 2 with a winning read")
	s.fogOthers, s.fogWeight = 2, 0.5
	T.eq(select(2, R.Verdict(s)), "fog-even", "0.5 -> one hero")
	s.fogOthers, s.fogWeight = 2, 0.3
	T.eq((R.Verdict(s)), "take", "0.3 -> no hero: the plain read")
	s.fogOthers, s.fogWeight = 3, 2.5
	T.eq(select(2, R.Verdict(s)), "fog-outnumbered", "2.5 -> 3 heroes")
	-- A lost read with a light other: the plain read (leave, loses), not a fog leave.
	s.enemyHealth, s.enemyDps = 1500, 400
	s.fogOthers, s.fogWeight = 1, 0.2
	T.eq(select(2, R.Verdict(s)), "loses", "the bot dies first: still a leave")
	-- The clear take's numbers.
	T.ok(not R.FogClearTake(3.5, 20, 0.2, 1), "over 3 s to kill: not clear")
	T.ok(not R.FogClearTake(2, 5, 0.2, 1), "toDie under 3 times toKill: not clear")
	T.ok(not R.FogClearTake(2, 15, 1, 1), "others weigh one of ours")
	T.ok(R.FogClearTake(2, 15, 1.9, 2), "two of ours against others under two")
	-- Full-HP others count as the head count did: two of ours against the target and one full other stay fog-even.
	T.ok(not R.FogClearTake(2, 15, 1, 2, 1), "one full other against two of ours: no clear take")
	T.ok(not R.FogClearTake(2, 15, 0.95, 2, 1), "0.95: as good as full")
	T.ok(R.FogClearTake(2, 15, 0.85, 2, 1), "a hurt other")
	local even = { enemiesNear = 1, myHealth = 1540, enemyDps = 100, enemyHealth = 525, myDps = 250, allies = 2 }
	even.hp, even.teamDps = 0.55, 250
	even.fogOthers, even.fogWeight = 1, 1
	T.eq(select(2, R.Verdict(even)), "fog-even", "2 against 2 at full HP: no take, as by heads")
	even.fogOthers, even.fogWeight = 2, 2
	T.eq(select(2, R.Verdict(even)), "fog-even", "2 against 3 at full HP, winning read: as by heads")
	even.fogOthers, even.fogWeight = 1, 0.5
	T.eq((R.Verdict(even)), "take", "2 against the target and a half-HP other: a take")
	T.ok(not R.FogClearTake(2, 15, nil, 1), "no weight")
	-- The duel line carries the weight, and the weight read has its own line.
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "dropped=%s leaving=%d fogw=%.2f hps=%s", 1, true) ~= nil, "fogw= hps= on the duel lines")
	T.ok(string.find(src, "duel-fog-weight clear=%s", 1, true) ~= nil, "duel-fog-weight")
end)

T.test("duel: the why=loses leave logs whether the measured HP loss backs the estimate (#325, Naga 30:00)", function()
	local R = rules()
	-- Live game 089efa0 t=1803: `duel-leave why=loses ... toDie=3.3 ... toDieMeas=88.8`.
	T.eq(R.LosesRead(3.3, 88.8), "est-off", "27x the estimate")
	T.eq(R.LosesRead(3.3, 9.9), "est-off", "3x: off")
	T.eq(R.LosesRead(3.3, 6), "meas-agrees", "under 3x")
	T.eq(R.LosesRead(3.3, nil), "est", "nothing measured")
	T.eq(R.LosesRead(3.3, -1), "est", "the -1 of the log")
	-- The verdict itself is unchanged: the estimate still decides the leave.
	local s = { enemiesNear = 1, myHealth = 1700, enemyHealth = 1000, myDps = 150, enemyDps = 515, toDieMeas = 88.8 }
	T.eq((R.Verdict(s)), "leave", "the leave stays (a decision for the maintainer)")
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(src:find("duel-loses-read read=%s", 1, true) ~= nil, "the read line")
end)
