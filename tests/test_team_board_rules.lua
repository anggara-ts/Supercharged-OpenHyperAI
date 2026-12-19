-- bots/lib/systems/team_board_rules.lua and team_board.lua (#466): the team blackboard's entries and the defend engage
-- call. The case: live game a725c4a, 16:10, Radiant top T2 against four heroes (Huskar, Sniper, Warlock, Riki). At t=955
-- four of ours were there, three grouped, and the 2500 power read was against us (`allyRaw=570 enemyRaw=646`), yet
-- Primal Beast went in on head count (`lane-initiate why=allies-grouped`), Largo on a 1600 read that saw one enemy
-- (`why=stronger allyRaw=373 enemyRaw=125`) while Bloodseeker still waited; Largo died at t=966, Bloodseeker at t=969.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_primal_beast" })
	return require(GetScriptDirectory() .. "/lib/systems/team_board_rules")
end

local PB = { name = "primal_beast", pid = 1, opener = "primal_beast_onslaught", listed = true }

-- The t=955 spot: four enemies there, four of ours, every one fight-ready, Primal Beast's Onslaught up.
local function spot955(R, over)
	local power = R.PowerTag(570, 646, 4)
	local s = {
		need = R.FollowersNeeded(4),
		present = 4,
		ready = 4,
		opener = PB,
		caught = false,
		power = power,
		towerHp = 0.89,
		inTower = 0,
	}
	-- opener = false in over: no opener (a nil in a table constructor would not override).
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	if s.opener == false then
		s.opener = nil
	end
	return s
end

T.test("team board rules: head count needs 2 against 3, 3 against 4, 4 against 5", function()
	local R = rules()
	T.eq(R.FollowersNeeded(3), 2)
	T.eq(R.FollowersNeeded(4), 3)
	T.eq(R.FollowersNeeded(5), 4)
end)

T.test("team board rules: the power read of the t=955 case is against us, the one-enemy 1600 read too", function()
	local R = rules()
	local tag, ratio = R.PowerTag(570, 646, 4)
	T.eq(tag, "against")
	T.near(ratio, 0.88, 0.01)
	-- Largo's read saw one of the four: the three in the fog count at that one's power, and the read is against us.
	local enemy = R.EnemyPower(125, 1, 4)
	T.eq(enemy, 500)
	T.eq((R.PowerTag(373, enemy, 1)), "against")
	T.eq((R.PowerTag(373, 125, 1)), "for", "the old read: one enemy counted")
	T.eq((R.PowerTag(500, 0, 0)), "blind", "no enemy hero in sight")
	T.eq((R.PowerTag(300, 646, 4)), "losing")
	T.eq((R.PowerTag(646, 646, 4)), "even")
end)

T.test("team board rules: hold on head count when the power read is against us (t=955)", function()
	local R = rules()
	local call, changed = R.Step(nil, spot955(R), 955)
	T.eq(call.state, "hold", "four of ours grouped, but the read is against us")
	T.eq(call.why, "power")
	T.ok(changed, "a new call")
	-- The same with enemies inside our tower's range: hit from outside their reach.
	local chip = R.Step(nil, spot955(R, { inTower = 2 }), 955)
	T.eq(chip.state, "chip")
	-- Too few of us there: hold on the count.
	local short = R.Step(nil, spot955(R, { present = 2, ready = 2, power = "even" }), 955)
	T.eq(short.state, "hold")
	T.eq(short.why, "short")
end)

T.test("team board rules: grouped and the read not against us: ready-check, then go when the opener is up", function()
	local R = rules()
	local s = spot955(R, { power = "even", opener = false })
	local call = R.Step(nil, s, 955)
	T.eq(call.state, "ready-check")
	T.eq(call.why, "opener")
	s.opener = PB
	local go, changed = R.Step(call, s, 956.5)
	T.eq(go.state, "go")
	T.eq(go.why, "ready")
	T.ok(changed)
	T.eq(go.opener, "primal_beast")
	T.eq(go.goAt, 956.5)
	-- Ready at once: straight to go.
	T.eq(R.Step(nil, spot955(R, { power = "even" }), 955).state, "go")
end)

T.test("team board rules: the ready-check waits at most 4 s", function()
	local R = rules()
	local s = spot955(R, { power = "even", opener = false, ready = 3 })
	local call = R.Step(nil, s, 955)
	T.eq(call.state, "ready-check")
	call = R.Step(call, s, 958)
	T.eq(call.state, "ready-check", "3 s in: still waiting")
	local go = R.Step(call, s, 959)
	T.eq(go.state, "go", "4 s: go with who is ready")
	T.eq(go.why, "timeout")
	T.eq(go.opener, nil)
	-- At the timeout with the read against us: hold.
	local held = R.Step(call, spot955(R, { opener = false }), 959)
	T.eq(held.state, "hold")
	T.eq(held.why, "timeout-power")
	-- At the timeout with one hero ready: hold.
	local unready = R.Step(call, spot955(R, { power = "even", opener = false, ready = 1 }), 959)
	T.eq(unready.state, "hold")
	T.eq(unready.why, "timeout-unready")
	-- A power flip against us inside the 4 s does not end the ready-check.
	T.eq(R.Step(call, spot955(R, { opener = false }), 957).state, "ready-check")
end)

T.test("team board rules: a falling tower or a caught ally overrides the hold, unless clearly losing", function()
	local R = rules()
	local hold = R.Step(nil, spot955(R), 955)
	T.eq(hold.state, "hold")
	-- Within the hold's latch, the tower falls under 25%: go with who is ready (0.88 is against us, not losing).
	local go = R.Step(hold, spot955(R, { towerHp = 0.2 }), 957)
	T.eq(go.state, "go")
	T.eq(go.why, "tower-falling")
	-- Clearly losing: hold.
	local losing = R.Step(hold, spot955(R, { towerHp = 0.2, power = R.PowerTag(300, 646, 4) }), 957)
	T.eq(losing.state, "hold")
	T.eq(losing.why, "tower-falling-losing")
	-- An ally caught (disabled while heroes hit it).
	local caught = R.Step(hold, spot955(R, { caught = true }), 957)
	T.eq(caught.state, "go")
	T.eq(caught.why, "ally-caught")
end)

T.test("team board rules: a call is latched about 5 s", function()
	local R = rules()
	-- A hold stays a hold for 5 s, though the read turns even.
	local hold = R.Step(nil, spot955(R), 955)
	local s = spot955(R, { power = "even", opener = false })
	T.eq(R.Step(hold, s, 957).state, "hold", "2 s in: latched")
	T.eq(R.Step(hold, s, 960.1).state, "ready-check", "after 5 s")
	-- hold <-> chip is free, and keeps the latch's clock.
	local chip, changed = R.Step(hold, spot955(R, { inTower = 1 }), 956)
	T.eq(chip.state, "chip")
	T.ok(changed)
	T.eq(chip.latchUntil, hold.latchUntil, "the latch did not restart")
	-- A go stays a go for 5 s, though the read turns against us.
	local go = R.Step(nil, spot955(R, { power = "even" }), 955)
	T.eq(go.state, "go")
	T.eq(R.Step(go, spot955(R), 957).state, "go", "2 s in: latched")
	local after = R.Step(go, spot955(R), 960.1)
	T.eq(after.state, "hold", "after 5 s")
	T.eq(after.why, "power")
	-- A go that still holds re-latches.
	local kept = R.Step(nil, spot955(R, { power = "even" }), 955)
	R.Step(kept, spot955(R, { power = "even" }), 960.1)
	T.eq(R.Step(kept, spot955(R), 963).state, "go", "3 s after the read that kept it")
end)

T.test("team board rules: followers commit when the opener cast, or 1 s after the go", function()
	local R = rules()
	local go = R.Step(nil, spot955(R, { power = "even" }), 955)
	T.eq((R.Release(go, 955, { isOpener = true })), true, "the opener goes at once")
	local ok, why = R.Release(go, 955.5, { openerAlive = true })
	T.eq(ok, false)
	T.eq(why, "wait")
	ok, why = R.Release(go, 955.5, { openerCast = true, openerAlive = true })
	T.eq(ok, true)
	T.eq(why, "cast")
	ok, why = R.Release(go, 956, { openerAlive = true })
	T.eq(ok, true)
	T.eq(why, "timer")
	ok, why = R.Release(go, 955.2, { openerAlive = false })
	T.eq(why, "opener-dead")
	local noOpener = R.Step(nil, spot955(R, { power = "even", opener = false, ready = 3 }), 955)
	noOpener = R.Step(noOpener, spot955(R, { power = "even", opener = false, ready = 3 }), 959)
	T.eq(noOpener.state, "go")
	ok, why = R.Release(noOpener, 959, {})
	T.eq(why, "no-opener")
	T.eq((R.Release({ state = "hold" }, 959, {})), false)
end)

T.test("team board rules: readiness from the spells, and the count at the spot", function()
	local R = rules()
	-- Bloodseeker: Rupture (an ultimate on the opener list) ready.
	local fight, opener, listed = R.Readiness({
		{ name = "bloodseeker_bloodrage", castable = true, ult = false, enemy = true },
		{ name = "bloodseeker_rupture", castable = true, ult = true, enemy = true },
	})
	T.ok(fight)
	T.eq(opener, "bloodseeker_rupture")
	T.ok(listed)
	-- An enemy ultimate not on the list is an opener by the generic rule.
	fight, opener, listed = R.Readiness({ { name = "sniper_assassinate", castable = true, ult = true, enemy = true } })
	T.eq(opener, "sniper_assassinate")
	T.eq(listed, false)
	-- Nothing castable: not fight-ready, no opener.
	fight, opener = R.Readiness({ { name = "largo_catchy_lick", castable = false, ult = false, enemy = true } })
	T.eq(fight, false)
	T.eq(opener, nil)
	T.ok(R.TargetsEnemy(2) and R.TargetsEnemy(3) and not R.TargetsEnemy(1) and not R.TargetsEnemy(nil))
	local present, ready, best, caught = R.Count({
		{ name = "sniper", dist = 400, hp = 0.9, fightReady = true, opener = "sniper_assassinate", listed = false },
		{ name = "largo", dist = 900, hp = 0.8, fightReady = true, opener = "largo_catchy_lick", listed = true },
		{ name = "techies", dist = 500, hp = 0.2, fightReady = true, opener = "techies_suicide", listed = true },
		{ name = "lion", dist = 600, hp = 0.9, fightReady = true, caught = true },
		{ name = "far", dist = 2500, hp = 1, fightReady = true },
	})
	T.eq(present, 4, "the far one is not at the spot")
	T.eq(ready, 2, "low HP and caught are not ready")
	T.eq(best.name, "largo", "a listed opener before a generic one")
	T.ok(caught)
end)

T.test("team board: the module loads; entries expire and each team keeps its own", function()
	T.stub.reset({ hero = "npc_dota_hero_largo" })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	T.ok(B.Rules ~= nil and type(B.LaneStep) == "function" and type(B.EngageCall) == "function")
	local entry = B.Write(2, "ready", 7, { writer = "largo" }, 2, 100)
	T.eq(entry.kind, "ready")
	T.eq(entry.expires, 102)
	T.ok(B.Read(2, "ready", 7, 101) == entry)
	T.eq(B.Read(3, "ready", 7, 101), nil, "the other team's board")
	T.eq(#B.List(2, "ready", 101), 1)
	T.eq(B.Read(2, "ready", 7, 102), nil, "expired")
	T.eq(#B.List(2, "ready", 102), 0)
end)
