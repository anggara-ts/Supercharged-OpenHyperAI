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
end)

T.test("duel: a dropped retreat is kept 2s while a hero still hits us (game 097 PL / TA flips)", function()
	local R = rules()
	local held = { d = 1.10, at = 531 }
	local d, holding = R.RetreatHold(held, 532, 0.2, true)
	T.eq(holding, true, "anti-dive 1.10 dropped to 0.2 one second later: kept")
	T.ok(math.abs(d - 1.045) < 1e-6, "95% of the held desire")
	T.eq(select(2, R.RetreatHold(held, 534, 0.2, true)), false, "after 2s")
	T.eq(select(2, R.RetreatHold(held, 532, 0.2, false)), false, "nobody hits us: let go")
	T.eq(select(2, R.RetreatHold(held, 532, 1.0, true)), false, "no drop")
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
