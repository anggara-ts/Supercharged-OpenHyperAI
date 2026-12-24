-- bots/lib/systems/push_rules.lua: the no-real-hits grace counts from the bot's attack reach on the tower
-- (PushRules.FinishGraceAge), and a lone tank keeps its finish while two allies walk in (PushRules.FinishTankAlone,
-- PushRules.FinishWalkInSecs). #87 item 149, game 242 t=794-799 (Radiant's mid T1 at 393 HP, fell at t=836).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("finish hold: the no-real-hits grace counts from attack range (game 242 t=794-796, Windranger)", function()
	local R = rules()
	-- t=796: `finish-hold-skip why=no-real-hits held=2 allies=3 dmg5s=1054 towerHp=393 hp=0.40 real=0 hitting=0`,
	-- armed at t=794 from 1154 away.
	local s = { towerAlive = true, allies = 3, enemiesNear = 0, damage5s = 1054, towerHp = 393, hp = 0.40, age = 2 }
	s.real5s, s.hitting = 0, 0
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "reach not read: the grace counts from the arm, as before")
	s.reachAge = false
	T.eq(pair(R.FinishHold(s)), "true/ok", "still walking in: the grace has not started")
	T.eq(select(3, R.FinishNoRealHits(s)), true, "the check says the walk-in kept it")
	T.eq(R.FinishKeepWhy(s, "ok"), "walk-in", "the finish-hold-keep line")
	s.age, s.reachAge = 3, 1
	T.eq(pair(R.FinishHold(s)), "true/ok", "1s at its reach: still in the grace")
	s.age, s.reachAge = 4, 2
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "2s at its reach and no real hits: dropped")
	T.eq(R.FinishKeepWhy(s, "ok"), nil, "no keep line")
	s.age, s.reachAge = 6, false
	T.eq(pair(R.FinishHold(s)), "true/ok", "never there: the grace starts 5s into the hold")
	s.age = 7
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "never there, 2s past the walk-in cap: dropped")
	s.age, s.reachAge, s.real5s = 4, 2, 300
	T.eq(pair(R.FinishHold(s)), "true/ok", "300 / 5 * 11 = 660 >= 393: the measured loss keeps it")
	T.eq(R.FinishKeepWhy(s, "ok"), nil, "a plain keep: no keep line")
	T.eq(R.FinishGraceAge({ age = 3 }), 3, "nil: the age")
	T.eq(R.FinishGraceAge({ age = 3, reachAge = false }), -2, "false: the walk-in cap")
	T.eq(R.FinishGraceAge({ age = 8, reachAge = 1 }), 3, "late at its reach: the cap's start")
	T.eq(R.FinishGraceAge({ age = 4, reachAge = 1.5 }), 1.5, "from its reach")
end)

T.test("finish hold: the quick-finish wait goes first, the walk-in does not change it (live game 213)", function()
	local R = rules()
	local s = { towerAlive = true, allies = 4, enemiesNear = 0, damage5s = 2491, towerHp = 407, hp = 1.0, age = 2 }
	s.real5s, s.hitting, s.sinceGo, s.hitFor, s.reachAge = 86, 3, 2, 0.5, false
	T.eq(pair(R.FinishHold(s)), "true/ok", "kept")
	T.eq(select(2, R.FinishNoRealHits(s)), true, "by the quick wait (the finish-over line)")
	T.eq(select(3, R.FinishNoRealHits(s)), nil, "not by the walk-in")
	T.eq(R.FinishKeepWhy(s, "ok"), nil, "no keep line")
end)

T.test("finish hold: a lone tank is kept while two allies walk in (game 242 t=797-799, Shadow Demon)", function()
	local R = rules()
	-- t=797: `finish-hold-skip why=tank-alone held=1 allies=3 dmg5s=1054 towerHp=393 hp=0.56 real=0 hitting=0`;
	-- Earthshaker and Death Prophet reached the tower at t=798 and t=799. Health about 620 at 0.56.
	local s = { towerAlive = true, allies = 3, enemiesNear = 0, damage5s = 1054, towerHp = 393, hp = 0.56, age = 1 }
	s.tanking, s.real5s, s.hitting, s.selfHitting = true, 0, 0, false
	s.health, s.towerDamage5s = 620, 430
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "nobody walking in: dropped, as in the game")
	s.alliesWalkingIn, s.walkInSecs = 2, 1.5
	T.eq(pair(R.FinishHold(s)), "true/ok", "620 - 430 / 5 * 1.5 = 491 >= 0.4 * 1107: kept")
	T.eq(R.FinishTankAlone(s), "kept", "kept")
	T.eq(R.FinishKeepWhy(s, "ok"), "allies-coming", "the finish-hold-keep line")
	s.alliesWalkingIn = 1
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "one walking in: dropped")
	s.alliesWalkingIn, s.tankKeptFor = 2, 3.9
	T.eq(pair(R.FinishHold(s)), "true/ok", "3.9s of keep: kept")
	s.tankKeptFor = 4
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "4s and still alone: dropped")
	s.tankKeptFor, s.walkInSecs, s.towerDamage5s = nil, 3, 1000
	T.eq(
		select(2, R.FinishHold(s)),
		"tank-alone",
		"a tier 2's 1000 in 5s: 620 - 600 = 20, it would not outlive the walk"
	)
	s.walkInSecs, s.towerDamage5s, s.glyphed = 1.5, 430, true
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "glyphed (multishot): dropped")
	s.glyphed, s.health = nil, nil
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "no health read: dropped")
	s.health, s.hitting = 620, 1
	T.eq(
		select(2, R.FinishHold(s)),
		"tanking",
		"another of ours hits it: the old tanking drop (the tower's shots rotate)"
	)
	s.hitting = nil
	T.eq(select(2, R.FinishHold(s)), "tanking", "hitting not read: the old tanking drop")
	s.hitting, s.age, s.reachAge = 0, 3, 2.5
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "the keep does not skip the real-hits check")
end)

T.test("finish hold: who walks in on the tower (PushRules.FinishWalkInSecs)", function()
	local R = rules()
	local a = { alive = true, retreating = false, gap = 450, speed = 300, vx = 300, vy = 0, tx = 1000, ty = 0 }
	T.near(R.FinishWalkInSecs(a), 1.5, 1e-6, "straight at it: 450 / 300")
	a.speed = nil
	T.near(R.FinishWalkInSecs(a), 1.5, 1e-6, "no move speed read: its velocity")
	a.speed, a.gap = 300, 1200
	T.eq(R.FinishWalkInSecs(a), nil, "4s away: too far")
	a.gap = 0
	T.eq(R.FinishWalkInSecs(a), nil, "already at its reach: not walking in")
	a.gap, a.vx = 450, -300
	T.eq(R.FinishWalkInSecs(a), nil, "walking away")
	a.vx, a.vy = 0, 300
	T.eq(R.FinishWalkInSecs(a), nil, "walking across")
	a.vx, a.vy = 100, 0
	T.eq(R.FinishWalkInSecs(a), nil, "barely moving")
	a.vx, a.retreating = 300, true
	T.eq(R.FinishWalkInSecs(a), nil, "retreating")
	a.retreating, a.alive = false, false
	T.eq(R.FinishWalkInSecs(a), nil, "dead")
	a.alive, a.speed = true, 50
	T.eq(R.FinishWalkInSecs(a), nil, "slowed to 50: 450 / 100 = 4.5s")
	local n, secs = R.FinishWalkInCount({ 2.5, 1, 3 })
	T.eq(n, 3, "three walk in")
	T.eq(secs, 2.5, "the second fastest")
	n, secs = R.FinishWalkInCount({ 1 })
	T.eq(pair(n, secs), "1/nil", "one: no second")
	n, secs = R.FinishWalkInCount({})
	T.eq(pair(n, secs), "0/nil", "none")
end)

T.test("finish hold: an ally in her reach whose first hit is pending walks in with 0s (game 244 t=1230)", function()
	local R = rules()
	-- Death Prophet at Radiant's mid T1 (423 HP): her own hold reached it at t=1230 (`reach=0.0 hitting=0`), standing.
	local a = { alive = true, retreating = false, gap = -40, speed = 300, vx = 0, vy = 0, tx = 600, ty = 0 }
	T.eq(R.FinishWalkInSecs(a), nil, "no hold of hers on the tower: not on her way, as before")
	a.inReachFor = 0
	T.eq(R.FinishWalkInSecs(a), 0, "her hold just reached it: walking in with 0s")
	a.inReachFor = R.FINISH_PENDING_SECONDS
	T.eq(R.FinishWalkInSecs(a), 0, "2s in her reach: still pending")
	a.inReachFor = R.FINISH_PENDING_SECONDS + 0.5
	T.eq(R.FinishWalkInSecs(a), nil, "longer there and not hitting: not on her way")
	a.inReachFor, a.otherTarget = 0.5, true
	T.eq(R.FinishWalkInSecs(a), nil, "attacking something else")
	a.otherTarget, a.retreating = false, true
	T.eq(R.FinishWalkInSecs(a), nil, "retreating")
	a.retreating, a.alive = false, false
	T.eq(R.FinishWalkInSecs(a), nil, "dead")
	a.alive = true
	-- Earthshaker at t=1230: `finish-hold-skip why=tank-alone held=2 allies=3 hitting=0 walkIn=1` (Shadow Demon
	-- walking in from 799). With Death Prophet counted, two walk in.
	local n, secs = R.FinishWalkInCount({ 1.2, R.FinishWalkInSecs(a) })
	T.eq(pair(n, secs), "2/1.2", "Death Prophet counted: two walk in, the second at 1.2s")
	-- Health about 1000 at 0.93, the tower's 430 in 5s on him.
	local s = { towerAlive = true, allies = 3, enemiesNear = 0, damage5s = 1492, towerHp = 423, hp = 0.93, age = 2 }
	s.tanking, s.real5s, s.hitting, s.selfHitting = true, 0, 0, false
	s.health, s.towerDamage5s, s.reachAge = 1000, 430, false
	s.alliesWalkingIn, s.walkInSecs = n, secs
	T.eq(pair(R.FinishHold(s)), "true/ok", "kept for the two walking in")
	T.eq(R.FinishKeepWhy(s, "ok"), "allies-coming", "the finish-hold-keep line")
	-- Radiant's Glyph went up in the same second (Death Prophet's drop: glyphLeft=6.7): still a drop.
	s.glyphed = true
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "glyphed: dropped, as in the game")
end)
