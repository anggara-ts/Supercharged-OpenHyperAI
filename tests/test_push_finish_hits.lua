-- bots/lib/systems/push_rules.lua: a finish the group ends at once waits for its real hits (PushRules.FinishHitsWait),
-- and the last-hit override outlives its window while the measured loss takes the tower (PushRules.FinishRealKills).
-- #12, live game 213 (22:35 and 30:00).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("finish hold: a quick finish waits for real hits (live game 213 30:00, Dire's bottom T1)", function()
	local R = rules()
	-- t=1791 Bloodseeker: `finish-hold-skip why=no-real-hits held=2 allies=4 dmg5s=2491 towerHp=407 real=86 hitting=3`.
	local s = { towerAlive = true, allies = 4, enemiesNear = 0, damage5s = 2491, towerHp = 407, hp = 1.0, age = 2 }
	s.real5s, s.hitting = 86, 3
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "no wait read: dropped as before (86 / 5 * 13 = 224 < 407)")
	s.sinceGo, s.hitFor = 2, 0.5
	T.eq(pair(R.FinishHold(s)), "true/ok", "2491 >= 3 * 407 and our heroes hit it for 0.5s: kept")
	T.ok(select(2, R.FinishNoRealHits(s)) == true, "the check says the wait kept it (the finish-over line)")
	s.hitFor = 3
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "3s of hits: the measured loss decides again")
	s.hitFor, s.damage5s = 0.5, 900
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "900 < 3 * 407: no quick finish, no wait")
	-- t=1799 Puck, the Glyph just over: `held=9 dmg5s=2462 towerHp=321 real=- hitting=0` (age 9 - 7 Glyph = 2).
	s = { towerAlive = true, allies = 3, enemiesNear = 0, damage5s = 2462, towerHp = 321, hp = 0.9, age = 2 }
	s.hitting, s.sinceGo, s.hitFor = 0, 0.1, 0
	T.eq(pair(R.FinishHold(s)), "true/ok", "the Glyph's end restarts the wait")
	s.sinceGo = 6
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "nobody hit it in 6s: dropped")
	T.ok(not R.FinishHitsWait({ glyphed = true, sinceGo = 1, damage5s = 3000, towerHp = 100 }), "no wait while Glyphed")
	T.ok(not R.FinishHitsWait({ sinceGo = 1, damage5s = 3000, towerHp = 0 }), "no wait on a fallen tower")
end)

T.test("finish hold: game 131's Huskar still drops with the wait read", function()
	local R = rules()
	-- Game 131 t=863: `dmg5s=1932 towerHp=267 allies=2 real=110`, hitting for 6s, the tower on Huskar.
	local s = { towerAlive = true, allies = 2, enemiesNear = 0, damage5s = 1932, towerHp = 267, hp = 0.82, age = 6 }
	s.tanking, s.real5s, s.hitting, s.selfHitting = true, 110, 0, false
	s.sinceGo, s.hitFor = 6, 6
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "tanking alone drops before the real-hits check")
	s.tanking, s.hitting = false, 1
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "6s since it could be hit: the wait is over")
	s.sinceGo, s.hitFor = 4, 4
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "4s of hits: the measured loss decides")
end)

T.test("finish hold: the last-hit override stays while the measured loss takes the tower (game 213 t=1350)", function()
	local R = rules()
	-- t=1350 Bloodseeker: `finish-drop why=stronger held=4 allies=5 enemies=2 dmg5s=2968 towerHp=41 hp=0.92 coming=2
	-- nwLead=-4160 enemyDmg5s=537 real=453 ourHits1s=208 hitting=2`; health about 1400 (1520 at hp 1.00, t=1348).
	local s = {
		towerAlive = true,
		allies = 5,
		enemiesNear = 2,
		damage5s = 2968,
		towerHp = 41,
		hp = 0.92,
		age = 4,
		enemiesComing = 2,
		nwLead = -4160,
		enemyDamage5s = 537,
		health = 1400,
		real5s = 453,
		ourHits = 208,
		glyphLeft = 0,
		hitting = 2,
		lastHitExpired = true,
	}
	local keep, why, overrode = R.FinishHold(s)
	T.eq(keep, true, "kept")
	T.eq(why, "last-hit", "453 / 5 * 1.5 = 136 >= 41: it falls in the window")
	T.eq(overrode, "stronger", "the drop it skipped")
	s.real5s = 30
	T.eq(select(2, R.FinishHold(s)), "stronger", "30 / 5 * 1.5 = 9 < 41: the expiry comes back")
	s.real5s = nil
	T.eq(select(2, R.FinishHold(s)), "stronger", "no samples: expired as before")
	T.ok(R.FinishRealKills({ real5s = 453, towerHp = 41 }), "falls")
	T.ok(not R.FinishRealKills({ real5s = 453, towerHp = 0 }), "no tower")
	T.ok(not R.FinishRealKills({ towerHp = 41 }), "no samples")
end)
