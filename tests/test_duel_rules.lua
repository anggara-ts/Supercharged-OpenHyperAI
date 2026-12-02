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

T.test("duel: a verdict is kept 2s unless HP fell 20%", function()
	local R = rules()
	local held = { verdict = "take", at = 100, hp = 0.6, target = "dis" }
	T.eq(R.Keep(held, 101, 0.55, "leave", "dis"), "take", "kept inside 2s")
	T.eq(R.Keep(held, 102.5, 0.55, "leave", "dis"), "leave", "after 2s")
	T.eq(R.Keep(held, 101, 0.35, "leave", "dis"), "leave", "HP fell 25%: revisit")
	T.eq(R.Keep(held, 101, 0.55, nil, "other"), nil, "another hero: new read")
	-- Game 101: a held take does not mask a team read that dies in under 2s.
	T.eq(R.Keep(held, 101, 0.55, "leave", "dis", "team-dying"), "leave", "team-dying replaces a held take")
	local leaveHeld = { verdict = "leave", at = 100, hp = 0.6, target = "dis" }
	T.eq(select(2, R.Keep(leaveHeld, 101, 0.55, "leave", "dis", "team-dying")), true, "a held leave stays held")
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

T.test("duel: a leave lasts 3s, not in lane trades at 60%+, over attack under 40% (game 098 flips)", function()
	local R = rules()
	local d, untilAt = R.LeaveLift({ verdict = "leave", now = 1100, hp = 0.67 })
	T.eq(d, 0.75, "death_prophet t=1100: lifted")
	T.eq(untilAt, 1103)
	d, untilAt = R.LeaveLift({ verdict = nil, now = 1101.5, untilAt = untilAt, hp = 0.6 })
	T.eq(d, 0.75, "no read a second later (not hit): still leaving")
	T.eq(select(1, R.LeaveLift({ verdict = nil, now = 1103.1, untilAt = 1103, hp = 0.6 })), nil, "after 3s")
	T.eq(select(1, R.LeaveLift({ verdict = "take", now = 1101, untilAt = 1103, hp = 0.6 })), nil, "a take ends it")
	T.eq(select(1, R.LeaveLift({ verdict = "leave", now = 123, hp = 0.65 })), nil, "earth_spirit t=123 at 65%: laning")
	T.eq(select(1, R.LeaveLift({ verdict = "leave", now = 123, hp = 0.5 })), 0.75, "laning at 50%: lifted")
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
