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

T.test(
	"team board rules: a falling tower or a caught ally overrides the hold, unless the read is against us",
	function()
		local R = rules()
		local hold = R.Step(nil, spot955(R), 955)
		T.eq(hold.state, "hold")
		-- Within the hold's latch, the tower falls under 25% on an even read with four ready: go.
		local go = R.Step(hold, spot955(R, { towerHp = 0.2, power = "even" }), 957)
		T.eq(go.state, "go")
		T.eq(go.why, "tower-falling")
		-- 0.88 is against us (game 213 fix: the override no longer goes on an against read).
		local against = R.Step(hold, spot955(R, { towerHp = 0.2 }), 957)
		T.eq(against.state, "hold")
		T.eq(against.why, "tower-falling-power")
		-- Clearly losing: hold.
		local losing = R.Step(hold, spot955(R, { towerHp = 0.2, power = R.PowerTag(300, 646, 4) }), 957)
		T.eq(losing.state, "hold")
		T.eq(losing.why, "tower-falling-losing")
		-- An ally caught (disabled while heroes hit it).
		local caught = R.Step(hold, spot955(R, { caught = true, power = "even" }), 957)
		T.eq(caught.state, "go")
		T.eq(caught.why, "ally-caught")
	end
)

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
		{
			name = "sniper",
			dist = 400,
			enemyDist = 700,
			inDefend = true,
			hp = 0.9,
			fightReady = true,
			opener = "sniper_assassinate",
			listed = false,
		},
		{
			name = "largo",
			dist = 900,
			enemyDist = 900,
			inDefend = true,
			hp = 0.8,
			fightReady = true,
			opener = "largo_catchy_lick",
			listed = true,
		},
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

T.test("team board rules: a hero 1500 out is at the spot but not ready to follow (Bloodseeker at t=955)", function()
	local R = rules()
	local present, ready, best = R.Count({
		{
			name = "primal_beast",
			pid = 1,
			dist = 400,
			enemyDist = 600,
			inDefend = true,
			hp = 0.9,
			fightReady = true,
			opener = "primal_beast_onslaught",
			listed = true,
		},
		{
			name = "techies",
			pid = 2,
			dist = 1500,
			hp = 0.9,
			fightReady = true,
			opener = "techies_suicide",
			listed = true,
		},
		{ name = "bloodseeker", pid = 3, dist = 1500, hp = 0.9, fightReady = true },
	})
	T.eq(present, 3)
	T.eq(ready, 1, "the two at 1500 are not in reach")
	T.eq(best.name, "primal_beast")
	local call = R.Step(nil, {
		need = R.FollowersNeeded(3),
		present = present,
		ready = ready,
		opener = best,
		power = "even",
		towerHp = 1,
		inTower = 0,
	}, 955)
	T.eq(call.state, "ready-check")
	T.eq(call.why, "followers")
end)

T.test("team board rules: the ready-check timeout holds when too few of us are left there", function()
	local R = rules()
	local call = R.Step(nil, spot955(R, { power = "even", opener = false }), 955)
	T.eq(call.state, "ready-check")
	local short = R.Step(call, spot955(R, { power = "even", opener = false, present = 2, ready = 2 }), 959)
	T.eq(short.state, "hold")
	T.eq(short.why, "timeout-short")
end)

-- Live game 5037a70, 14:40, Radiant top T1 (tower at 23%) against Huskar, Riki and Sniper. t=872 Largo's refresh called
-- `state=go why=tower-falling ready=1/4 opener=primal_beast`; the call went `off why=small` at t=877 (two enemies) and a
-- new go came at t=878 (`ready=3/4`). Puck's `role=follower release=cast after=2.4` at t=881 counts from that new go.
-- ready = 2 here: since the game 213 fix an override goes only with ready >= need (2 against 3), so the live 1/4 holds.
local function spot872(R, over)
	local s = {
		need = R.FollowersNeeded(3),
		present = 4,
		ready = 2,
		opener = PB,
		caught = false,
		power = "for",
		towerHp = 0.23,
		inTower = 1,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	if s.opener == false then
		s.opener = nil
	end
	return s
end

T.test(
	"team board rules: a re-latched go keeps its go time; only a change into go starts a new one (t=872-881)",
	function()
		local R = rules()
		local chip = R.Step(nil, spot872(R, { power = "losing", ready = 2 }), 870)
		T.eq(chip.state, "chip", "t=870: tower-falling-losing, a hero under our tower")
		local go, changed = R.Step(chip, spot872(R), 872.3)
		T.eq(go.state, "go")
		T.eq(go.why, "tower-falling")
		T.ok(changed)
		T.eq(go.goAt, 872.3)
		-- Refreshes inside the latch and after it (the go still holds, so it re-latches): the go time stays.
		local kept = R.Step(go, spot872(R, { ready = 2 }), 874.6)
		T.eq(kept.goAt, 872.3, "inside the latch")
		kept = R.Step(kept, spot872(R, { ready = 2, towerHp = 0.5, power = "for" }), 877.4)
		T.eq(kept.state, "go")
		T.eq(kept.why, "tower-falling", "the re-latched go keeps its reason too")
		T.eq(kept.goAt, 872.3, "a re-latch is not a new go")
		T.ok(kept.latchUntil > 882, "the latch moved on")
		-- The opener's release counts from the go time it started with, and the opener goes at once.
		T.eq((R.Release(kept, 872.3, { isOpener = true })), true)
		local ok, why = R.Release(kept, 873.5, { openerAlive = true })
		T.eq(ok, true)
		T.eq(why, "timer")
		-- Off (team_board.lua drops the call under MIN_ENEMIES), then a new go at t=878: a new go time.
		local fresh = R.Step(nil, spot872(R, { ready = 3, present = 4, need = R.FollowersNeeded(4) }), 878.6)
		T.eq(fresh.state, "go")
		T.eq(fresh.goAt, 878.6)
		-- go -> hold -> go: the second go is a new go (a go of its own: Step re-latched the one above in place).
		local first = R.Step(nil, spot872(R), 872.3)
		local held = R.Step(first, spot872(R, { power = "losing", towerHp = 0.5, inTower = 0 }), 877.4)
		T.eq(held.state, "hold")
		local again = R.Step(held, spot872(R, { towerHp = 0.2 }), 879)
		T.eq(again.state, "go")
		T.eq(again.goAt, 879)
	end
)

T.test(
	"team board rules: the opener is a ready hero in reach of the enemies and in the defend Think (t=872)",
	function()
		local R = rules()
		-- Primal Beast: 400 from the tower, but out of the defend Think (another defender wrote his entry).
		local primal = {
			name = "primal_beast",
			pid = 1,
			dist = 400,
			enemyDist = 800,
			inDefend = false,
			hp = 0.4,
			fightReady = true,
			opener = "primal_beast_onslaught",
			listed = true,
		}
		-- Largo: in the defend Think, near the tower, but 1330 from the nearest enemy (Primal Beast's t=874 distance).
		local largo = {
			name = "largo",
			pid = 2,
			dist = 350,
			enemyDist = 1330,
			inDefend = true,
			hp = 0.66,
			fightReady = true,
			opener = "largo_catchy_lick",
			listed = true,
		}
		-- Techies: in the defend Think and 900 from Riki.
		local techies = {
			name = "techies",
			pid = 3,
			dist = 600,
			enemyDist = 900,
			inDefend = true,
			hp = 0.35,
			fightReady = true,
			opener = "techies_suicide",
			listed = true,
		}
		local present, ready, best, _, skipped = R.Count({ primal, largo, techies })
		T.eq(present, 3)
		T.eq(ready, 3, "all three are fight-ready at the spot")
		T.eq(best.name, "techies", "the next one in reach opens")
		T.eq(skipped, 2, "Primal Beast (not in the defend Think) and Largo (out of reach of the enemies)")
		T.ok(not R.CanOpen(primal) and not R.CanOpen(largo) and R.CanOpen(techies))
		-- Nobody in reach: no opener; the go at the override then releases its followers at once.
		techies.enemyDist = 1200
		present, ready, best, _, skipped = R.Count({ primal, largo, techies })
		T.eq(best, nil)
		T.eq(skipped, 3)
		local go = R.Step(nil, spot872(R, { ready = ready, opener = false }), 872)
		T.eq(go.state, "go")
		T.eq(go.opener, nil)
		T.eq(select(2, R.Release(go, 872, { openerAlive = true })), "no-opener")
		-- No enemy seen: the spot distance counts.
		T.ok(R.CanOpen({ opener = "x", inDefend = true, dist = 500 }))
		-- Two in reach: the nearer to the enemies.
		techies.enemyDist = 900
		primal.inDefend, primal.enemyDist = true, 700
		_, _, best = R.Count({ techies, primal })
		T.eq(best.name, "primal_beast")
	end
)

T.test("team board rules: the opener's reach is its spell's cast range + 400, else 1100", function()
	local R = rules()
	-- At the hold spot 700 behind the tower, the enemy outside the tower's range is 1450 away: a 1600-range opener opens.
	local holder = {
		name = "primal_beast",
		pid = 1,
		dist = 700,
		enemyDist = 1450,
		inDefend = true,
		hp = 0.9,
		fightReady = true,
		opener = "primal_beast_onslaught",
		listed = true,
		castRange = 1600,
	}
	T.eq(R.OpenReach(holder), 2000)
	T.ok(R.CanOpen(holder), "1450 is within 1600 + 400")
	local present, ready, best, _, skipped = R.Count({ holder })
	T.eq(present, 1)
	T.eq(ready, 1)
	T.eq(best.name, "primal_beast")
	T.eq(skipped, 0)
	-- A short-range listed opener at the same spot: Dream Coil-like 750 + 400 = 1150 does not reach 1450.
	holder.castRange = 750
	T.eq(R.OpenReach(holder), 1150)
	T.eq(R.CanOpen(holder), false)
	-- No cast range reported, or a generic (not listed) ultimate: 1100.
	holder.castRange = 0
	T.eq(R.OpenReach(holder), 1100)
	holder.castRange, holder.listed = 1600, false
	T.eq(R.OpenReach(holder), 1100, "a generic ultimate opener")
	-- Out of the defend Think: never, whatever the range.
	holder.listed, holder.inDefend = true, false
	T.eq(R.CanOpen(holder), false)
end)

T.test("team board rules: a go in reach wins over the forecast hold; hold, chip and an old go do not", function()
	local R = rules()
	local go = R.Step(nil, spot872(R), 878.6)
	T.ok(R.GoHolds(go, 880.8, 881, 351, 2), "t=881: Puck 351 from the hold spot, the go 2.4 s old, refreshed 0.2 s ago")
	T.eq(R.GoHolds(go, 880.8, 881, 2500, 2), false, "out of the call's reach")
	T.eq(R.GoHolds(go, 878.6, 881.5, 351, 2), false, "nobody refreshed the call for 2.9 s")
	T.eq(R.GoHolds(go, 878.6, go.latchUntil, 351, 6), false, "the latch ran out")
	local hold = R.Step(nil, spot872(R, { power = "losing", towerHp = 0.5, inTower = 0 }), 878.6)
	T.eq(hold.state, "hold")
	T.eq(R.GoHolds(hold, 878.6, 879, 351, 2), false, "a hold leaves the forecast its hold")
	T.eq(R.GoHolds(nil, 878.6, 879, 351, 2), false)
	-- The log reads the previous defend step and the forecast's desire lift.
	T.ok(R.OverForecast("forecast-hold", 880.5, "lane", 881))
	T.ok(R.OverForecast("lane-fight", 875, "pre-defend", 876))
	T.eq(R.OverForecast("forecast-hold", 876, "lane", 881), false, "5 s ago")
	T.eq(R.OverForecast("lane-hold", 880.5, "lane", 881), false)
	T.eq(R.OverForecast(nil, nil, nil, 881), false)
end)

-- The stub game: a tower building, our heroes and theirs placed around it.
local TOP_T2 = { x = -6200, y = -800 }
local MID_T1 = { x = -1500, y = -1200 }

local function towerUnit(name, loc)
	local unit = T.stub.newUnit({
		name = name,
		team = TEAM_RADIANT,
		loc = Vector(loc.x, loc.y, 0),
		hero = false,
		maxHp = 2500,
	})
	unit.IsBuilding = function()
		return true
	end
	return unit
end

-- One castable spell on the hero (target team enemy, ABILITY_TARGET_TEAM_ENEMY = 2).
local function castable(hero, name)
	T.stub.setSlots(hero, { { name = name } })
	local ability = hero:GetAbilityInSlot(0)
	ability.IsTrained = function()
		return true
	end
	ability.IsFullyCastable = function()
		return true
	end
	ability.GetTargetTeam = function()
		return 2
	end
	return ability
end

local function at(unit, x, y)
	unit._loc = Vector(x, y, 0)
end

local function printedMatch(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("team board: a go, the opener first and a follower 1 s later", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 955 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	castable(ours[1], "primal_beast_onslaught")
	castable(ours[2], "largo_catchy_lick")
	castable(ours[3], "bloodseeker_rupture")
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 600)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	local enemies = { theirs[1], theirs[2], theirs[3] }
	local steps = {}
	local function stepFn(unit, _, step, why, order)
		steps[#steps + 1] = { unit = unit, step = step, why = why, order = order }
	end
	local info = { tier = 2 }
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, info, stepFn), "the board gave the order")
	T.eq(steps[1].step, "lane-fight", "the opener goes")
	T.eq(steps[1].order, "attack")
	T.ok(printedMatch("%[SHy%-BOARD%].-engage spot=top2 state=go why=ready") ~= nil, "the board line")
	T.ok(printedMatch("lane%-initiate.-why=board role=opener") ~= nil, "the opener's line")
	-- The read-only getters a hero file uses (#515).
	local view = B.CallAt(TEAM_RADIANT, "top2")
	T.eq(view.state, "go")
	T.eq(view.opener, "primal_beast")
	T.eq(view.ready, 3)
	T.eq(B.CallNear(ours[2]).state, "go")
	T.eq(B.CallNear(ours[5]), nil, "a hero far from the tower sees no call")
	T.eq(B.CallAt(TEAM_DIRE, "top2"), nil, "the other team's board")
	-- Largo waits for the cast at Primal Beast's back.
	T.ok(B.LaneStep(ours[2], LANE_TOP, "top", tower, enemies, info, stepFn))
	T.eq(steps[2].step, "lane-hold")
	T.eq(steps[2].why, "board-wait")
	-- 1.1 s later, Onslaught still up (the hero file did not cast): he commits anyway.
	Stub.time = 956.1
	T.ok(B.LaneStep(ours[2], LANE_TOP, "top", tower, enemies, info, stepFn))
	T.eq(steps[3].step, "lane-fight")
	T.ok(
		printedMatch("lane%-initiate.-why=board role=follower release=timer.-waited=1%.1") ~= nil,
		"the follower's line"
	)
	-- defend.lua asks GoHere before the forecast hold: Bloodseeker is in reach of the go, the hero far away is not.
	T.ok(B.GoHere(ours[3], "top2"), "in the call's reach")
	T.eq(B.GoHere(ours[5], "top2"), false, "out of the call's reach")
	T.eq(B.GoHere(ours[3], "mid1"), false, "no call there")
	-- Nobody refreshes the call for 2.5 s (the fight goes on from other modes): Largo, committed, keeps the go;
	-- Bloodseeker, who has not committed, does not (night 12-23 fix, item 12).
	T.ok(B.GoHere(ours[2], "top2", 958.6), "committed: the go holds without a refresh")
	T.ok(printedMatch("go%-kept spot=top2 why=stale") ~= nil, "the go-kept line")
	T.eq(B.GoHere(ours[3], "top2", 958.6), false, "not committed: stale")
	T.ok(printedMatch("go%-miss spot=top2 why=stale") ~= nil, "the go-miss line")
	-- A think the go took from the forecast hold: the step says so.
	local overInfo = { tier = 2, boardOver = "forecast" }
	T.ok(B.LaneStep(ours[3], LANE_TOP, "top", tower, enemies, overInfo, stepFn))
	T.eq(steps[4].step, "lane-fight")
	T.eq(steps[4].why, "board-over-forecast")
	T.ok(overInfo.forceLog, "its own hg-step line, past DefendStep's per-step throttle")
end)

T.test("team board: a ranged defender chips a hero under the tower while the read is against us", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_sniper", team = TEAM_RADIANT, time = 955 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	bot.GetAttackRange = function()
		return 550
	end
	at(bot, TOP_T2.x, TOP_T2.y - 300)
	at(ours[2], TOP_T2.x + 100, TOP_T2.y - 600)
	at(theirs[1], TOP_T2.x, TOP_T2.y + 200)
	at(theirs[2], TOP_T2.x + 300, TOP_T2.y + 300)
	at(theirs[3], TOP_T2.x - 300, TOP_T2.y + 300)
	for i = 1, 3 do
		theirs[i].GetRawOffensivePower = function()
			return 300
		end
		theirs[i].GetAttackDamage = function()
			return 100
		end
		theirs[i].GetAttackSpeed = function()
			return 1
		end
	end
	local steps = {}
	local function stepFn(_, _, step, why, order)
		steps[#steps + 1] = { step = step, why = why, order = order }
	end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2], theirs[3] }, { tier = 2 }, stepFn))
	T.eq(steps[1].step, "lane-chip")
	T.eq(steps[1].order, "attack")
	T.ok(printedMatch("engage spot=top2 state=chip why=power") ~= nil, "the board line")
end)

T.test("team board: defend think at a T1 follows the call with 3 enemy heroes, the old rules with 1", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 900 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_RADIANT] = towerUnit("npc_dota_goodguys_fort", { x = -5500, y = -5000 })
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid1] = towerUnit("npc_dota_goodguys_tower1_mid", MID_T1)
	towers[Dota.Tower.Mid3] = towerUnit("npc_dota_goodguys_tower3_mid", { x = -4000, y = -3500 })
	towers[Dota.Tower.Top3] = towerUnit("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = towerUnit("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
	towers[Dota.Tower.Base1] = towerUnit("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = towerUnit("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	_G.GetAmountAlongLane = function(lane)
		return { amount = 0.3, distance = lane == LANE_MID and 100 or 3000 }
	end
	local theirs = Stub.teams[TEAM_DIRE]
	at(bot, MID_T1.x - 500, MID_T1.y - 500)
	-- Out of the tower's range (750), within the spot (1600): a hold, not a chip.
	for i = 1, 3 do
		at(theirs[i], MID_T1.x + 600 + 200 * i, MID_T1.y + 300)
	end
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = { "move", loc }
	end
	bot.Action_AttackMove = function(_, loc)
		orders[#orders + 1] = { "attack-move", loc }
	end
	bot.Action_AttackUnit = function(_, unit)
		orders[#orders + 1] = { "attack", unit:GetLocation(), unit }
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	Defend.DefendThink(bot, LANE_MID)
	T.eq(#orders, 1, "one order")
	T.ok(printedMatch("engage spot=mid1 state=hold why=short") ~= nil, "alone against three: hold")
	T.ok(printedMatch("hg%-step step=lane%-hold.-why=board%-hold") ~= nil, "the hold step")
	-- Two leave; after the call's latch the old lane rules decide again.
	at(theirs[2], 5000, 5000)
	at(theirs[3], 5000, 5100)
	Stub.time = 906
	Defend.DefendThink(bot, LANE_MID)
	T.eq(#orders, 2, "one order")
	T.ok(printedMatch("engage spot=mid1 state=off why=small") ~= nil, "the call is off")
end)

-- Live game 213, t=1004 (16:44), Dire mid T1: `state=chip why=power ready=3/3 power=losing enemies=4 in_tower=4`. Three of
-- ours, three needed, so the old rule (far only when present < need) held Huskar 700 behind a tower four heroes stood
-- under; he was Ruptured and died at t=1011.
T.test("team board rules: a hold or chip for power against 4+ waits at the far spot (game 213 t=1004)", function()
	local R = rules()
	local s = { enemies = 4, present = 3, need = 3, power = "losing", inTower = 4 }
	local far, why = R.FarHold("chip", "power", s)
	T.ok(far, "the game 213 inputs: far")
	T.eq(why, "power")
	T.eq(
		select(2, R.FarHold("hold", "timeout-power", { enemies = 4, present = 3, need = 3, power = "against" })),
		"power"
	)
	T.eq(select(2, R.FarHold("hold", "tower-falling-losing", s)), "power-losing", "a losing read")
	T.eq(
		select(2, R.FarHold("hold", "ally-caught-losing", { enemies = 5, present = 4, need = 4, power = "blind" })),
		"power-blind"
	)
	T.eq(
		select(2, R.FarHold("hold", "short", { enemies = 4, present = 2, need = 3, power = "even" })),
		"short",
		"the old case"
	)
	-- Near: three enemies on a read only against us, a ready-check, or a timeout on an even read with enough of us. A
	-- losing read against three is far (night 12-23 fix, item 14: game 242 t=843 mid2 `chip why=power enemies=3
	-- power=losing` held at 700 between two far holds).
	T.eq(R.FarHold("chip", "power", { enemies = 3, present = 2, need = 2, power = "against" }), false, "three enemies")
	local far3, why3 = R.FarHold("chip", "power", { enemies = 3, present = 2, need = 2, power = "losing" })
	T.eq(far3, true, "three enemies, losing")
	T.eq(why3, "read-losing")
	far3, why3 = R.FarHold("hold", "power", { enemies = 3, present = 2, need = 2, power = "blind" })
	T.eq(far3, true, "three enemies, blind")
	T.eq(why3, "read-blind")
	T.eq(R.FarHold("hold", "power", { enemies = 2, present = 2, need = 2, power = "losing" }), false, "two enemies")
	T.eq(R.FarHold("ready-check", "opener", s), false, "a ready-check stays near")
	T.eq(R.FarHold("go", "ready", s), false, "a go")
	T.eq(
		R.FarHold("hold", "timeout-unready", { enemies = 4, present = 3, need = 3, power = "even" }),
		false,
		"a timeout on an even read"
	)
	T.eq(R.FarHold("hold", "power", nil), false, "no inputs")
end)

-- Night 12-23 fix, item 14: game 242 mid2 t=841-848, the count went 3, 4, 3, 4 and Techies, Bloodseeker and Io waited
-- 700, 1500, 700, 1500 behind the tower (`hold-spot ... hold_behind=700 far=no enemies=3` / `hold_behind=1500 far=short
-- enemies=4`).
T.test("team board rules: a far hold is kept through a dip in the count (game 242 t=841-848)", function()
	local R = rules()
	local kept = nil
	local function read(t, state, why, s)
		local far, farWhy = R.FarHold(state, why, s)
		far, farWhy, kept = R.FarKeep(far, farWhy, state, s, kept, t)
		return far, farWhy
	end
	local far, why = read(841, "hold", "power", { enemies = 3, present = 2, need = 2, power = "against" })
	T.eq(far, false, "t=841: three on a read against us, no far read before: near")
	far, why = read(842, "hold", "short", { enemies = 4, present = 2, need = 3, power = "against" })
	T.eq(why, "short", "t=842: four, too few of us: far")
	far, why = read(843, "chip", "power", { enemies = 3, present = 2, need = 2, power = "losing" })
	T.eq(why, "read-losing", "t=843: three on a losing read: far on its own")
	far, why = read(845, "hold", "short", { enemies = 4, present = 2, need = 3, power = "against" })
	T.eq(why, "short")
	far, why = read(848, "chip", "power", { enemies = 3, present = 2, need = 2, power = "against" })
	T.eq(far, true, "t=848: three on a read against us, 3 s after a far read: kept far")
	T.eq(why, "kept")
	far = read(849.5, "hold", "power", { enemies = 3, present = 2, need = 2, power = "against" })
	T.eq(far, true, "still under 5 s since t=845")
	far = read(850.1, "hold", "power", { enemies = 3, present = 2, need = 2, power = "against" })
	T.eq(far, false, "5 s after the last far read: near again")
	-- The record ends at once with two enemies or fewer, or when the call is a ready-check or a go.
	kept = nil
	read(900, "hold", "short", { enemies = 4, present = 2, need = 3, power = "against" })
	T.eq(read(901, "hold", "power", { enemies = 2, present = 2, need = 2, power = "against" }), false, "two enemies")
	read(910, "hold", "short", { enemies = 4, present = 2, need = 3, power = "against" })
	T.eq(read(911, "ready-check", "opener", { enemies = 3, present = 3, need = 2, power = "for" }), false)
	T.eq(kept, nil, "a ready-check ends the record")
	T.eq(read(912, "hold", "power", { enemies = 3, present = 2, need = 2, power = "against" }), false)
end)

-- Game 251, Radiant bottom T2, t=1125-1145: five of ours, the read close (0.98 with one unseen, 0.82, 0.88), all of them
-- 1500 behind the tower while it went from full HP to 0.44. Maintainer, 2026-12-25: "let's try closer". Game 252, Radiant
-- bottom T2, t=928-960: four or five of ours at 0.60 to 0.75, 1500 behind it while it went from full HP to 0.27; the same
-- day: "let's try bots wait closer to t2, and let them chip when waiting for allies to arrive".
T.test("team board rules: four or five of ours wait near a T2 on a read that is not losing (games 251, 252)", function()
	local R = rules()
	local function read(enemies, present, power, ratio, tier)
		return {
			enemies = enemies,
			seen = enemies,
			present = present,
			need = R.FollowersNeeded(enemies),
			power = power,
			ratio = ratio,
			tier = tier or 2,
		}
	end
	local far, why = R.FarHold("hold", "power", read(4, 5, "against", 0.85), nil, 1125)
	T.eq(far, false, "t=1125: near")
	T.eq(why, "full")
	T.eq(select(2, R.FarHold("chip", "power-fog", read(4, 5, "even", 0.98), nil, 1132)), "full", "t=1132, one unseen")
	T.eq(select(2, R.FarHold("chip", "power", read(5, 5, "against", 0.82), nil, 1137)), "full", "t=1137, five of them")
	T.eq(select(2, R.FarHold("hold", "tower-falling-power", read(5, 5, "against", 0.88), nil, 1145)), "full", "falling")
	T.eq(select(2, R.FarHold("chip", "power", read(5, 4, "against", 0.71), nil, 928)), "full", "game 252 t=928, four")
	T.eq(select(2, R.FarHold("chip", "power", read(5, 4, "against", 0.6), nil, 953)), "full", "game 252 t=953")
	-- What stays far: a losing read, three of ours, a T1, nobody in sight.
	T.eq(R.FarHold("hold", "power", read(4, 5, "losing", 0.59), nil, 960), true, "0.59")
	T.eq(R.FarHold("chip", "power", read(5, 5, "losing", 0.34), nil, 1993), true, "game 251 top T2 t=1993: 0.34")
	T.eq(R.FarHold("chip", "power", read(5, 3, "against", 0.85), nil, 1986), true, "three of ours")
	T.eq(R.FarHold("hold", "power", read(4, 5, "against", 0.85, 1), nil, 900), true, "a T1")
	T.eq(R.FarHold("hold", "power", read(4, 5, "blind", 0), nil, 1125), true, "nobody in sight")
end)

T.test("team board rules: ours near their T2 go back only on a clear change", function()
	local R = rules()
	local function near(s, fullAt, now)
		s.tier = 2
		return R.FullNear(s, fullAt, now)
	end
	T.eq(near({ present = 5, power = "losing", ratio = 0.52 }, 1130, 1131), true, "0.52 a second after a near read")
	T.eq(near({ present = 3, power = "against", ratio = 0.62 }, 1130, 1131), true, "one of four died")
	T.eq(near({ present = 2, power = "against", ratio = 0.62 }, 1130, 1131), false, "two died")
	T.eq(near({ present = 5, power = "losing", ratio = 0.48 }, 1130, 1131), false, "0.48")
	T.eq(near({ present = 5, power = "blind", ratio = 0 }, 1130, 1133), true, "they stepped into the fog")
	T.eq(near({ present = 5, power = "blind", ratio = 0 }, 1130, 1136), false, "6 s with nobody in sight")
	T.eq(near({ present = 5, power = "losing", ratio = 0.52 }, 1120, 1131), false, "an old near read does not count")
	-- The 5 s of a far read (FarKeep) do not hold them back.
	local far, why, kept = R.FarKeep(false, "full", "hold", { enemies = 4 }, { at = 1124, why = "power" }, 1125)
	T.eq(far, false, "near at once")
	T.eq(why, "full")
	T.eq(kept, nil, "the far record is gone")
end)

T.test("team board: five at a T2 wait 700 behind it, and a ranged one hits the wave", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_RADIANT, time = 1125 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	-- Five of ours against four at 0.85: 5 * sqrt(46) / (4 * sqrt(100)).
	local function power(unit, damage)
		unit.GetRawOffensivePower = function()
			return 99
		end
		unit.GetAttackDamage = function()
			return damage
		end
		unit.GetAttackSpeed = function()
			return 1
		end
	end
	bot.GetAttackRange = function()
		return 600
	end
	for i = 1, 5 do
		at(ours[i], TOP_T2.x - 200 + 100 * i, TOP_T2.y - 700)
		power(ours[i], 46)
	end
	local enemies = {}
	for i = 1, 4 do
		at(theirs[i], TOP_T2.x - 300 + 150 * i, TOP_T2.y + 1000)
		power(theirs[i], 100)
		enemies[i] = theirs[i]
	end
	at(theirs[5], 6000, 6000)
	local creep = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee",
		team = TEAM_DIRE,
		loc = Vector(TOP_T2.x, TOP_T2.y + 200, 0),
		hero = false,
	})
	local creeps = {}
	bot.GetNearbyLaneCreeps = function()
		return creeps
	end
	local steps = {}
	local function stepFn(_, _, step, why, order, target)
		steps[#steps + 1] = { step = step, why = why, order = order, target = target }
	end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	local line = printedMatch("hold%-spot spot=top2")
	T.ok(line ~= nil and string.find(line, "hold_behind=700 far=no", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "near=full r=0.85 tier=2", 1, true) ~= nil, tostring(line))
	T.eq(steps[1].step, "lane-hold", "no creep there: the hold")
	T.eq(bot._boardHoldAt, 1125, "the hold's stamp, for hold_poke.lua")
	local d = math.sqrt((steps[1].target.x - TOP_T2.x) ^ 2 + (steps[1].target.y - TOP_T2.y) ^ 2)
	T.ok(d >= 500 and d <= 900, "700 behind the tower (got " .. d .. ")")
	-- A creep hits the tower and no enemy hero reaches the spot 550 behind it: walk there, then hit it.
	creeps = { creep }
	Stub.time = 1125.1
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	T.eq(steps[2].step, "lane-chip")
	T.eq(steps[2].why, "board-wave")
	T.eq(steps[2].order, "move", "900 away: into range first")
	at(bot, TOP_T2.x, TOP_T2.y - 350)
	Stub.time = 1125.2
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	T.eq(steps[3].order, "attack", "in range")
	T.eq(steps[3].target, creep)
	-- An enemy hero whose attack reaches that spot: back to the hold.
	at(theirs[1], TOP_T2.x, TOP_T2.y - 150)
	Stub.time = 1125.3
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	T.eq(steps[4].step, "lane-hold", "not into his reach")
end)

T.test("team board: a ranged defender out of chip range holds 1500 back against 4 on a losing read", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_RADIANT, time = 1004 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	bot.GetAttackRange = function()
		return 400
	end
	at(bot, TOP_T2.x, TOP_T2.y - 400)
	at(ours[2], TOP_T2.x + 100, TOP_T2.y - 600)
	at(ours[3], TOP_T2.x - 100, TOP_T2.y - 600)
	at(ours[4], 5000, 5000)
	at(ours[5], 5000, 5200)
	local enemies = {}
	for i = 1, 4 do
		at(theirs[i], TOP_T2.x - 300 + 150 * i, TOP_T2.y + 300)
		theirs[i].GetRawOffensivePower = function()
			return 100000
		end
		theirs[i].GetAttackDamage = function()
			return 500
		end
		theirs[i].GetAttackSpeed = function()
			return 2
		end
		enemies[i] = theirs[i]
	end
	local steps = {}
	local function stepFn(_, _, step, why, order, target)
		steps[#steps + 1] = { step = step, why = why, order = order, target = target }
	end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	T.ok(printedMatch("engage spot=top2 state=chip why=power") ~= nil, "the board line: chip for power")
	T.eq(steps[1].step, "lane-hold", "no walk in to chip on the far hold")
	local d = math.sqrt((steps[1].target.x - TOP_T2.x) ^ 2 + (steps[1].target.y - TOP_T2.y) ^ 2)
	T.ok(d >= 1300 and d <= 1700, "the far hold spot, 1500 behind the tower (got " .. d .. ")")
	local line = printedMatch("hold%-spot spot=top2")
	T.ok(line ~= nil, "the hold-spot line")
	T.ok(string.find(line, "order=hold hold_behind=1500 far=power", 1, true) ~= nil, line)
end)

-- Game 213 fix round (F1): the spot counts the enemies as the lane read does (in sight, fog, forecast).
-- Two return values against two expected ones.
local function same2(e1, e2, what, a1, a2)
	T.eq(a1, e1, what)
	T.eq(a2, e2, what)
end

T.test("team board rules: the spot count is the most of seen, fog and forecast, and names its source", function()
	local R = rules()
	same2(4, "fog", "t=1436: 3 in sight, fog=4 forecast=4", R.SpotCount(3, 4, 4))
	same2(5, "fog", "t=2069 top T1: fog=5 forecast=5", R.SpotCount(2, 5, 5))
	same2(3, "forecast", "t=1108 (item 5): seen=1 fog=1 forecast=3", R.SpotCount(1, 1, 3))
	same2(3, "seen", "a tie goes to seen", R.SpotCount(3, 2, 3))
	same2(0, "seen", nil, R.SpotCount(nil, nil, nil))
	-- The forecast count: last seen within 2500 of the tower in the last 10 s.
	local enemies = {
		{ x = 100, y = 0, unseen = 0 },
		{ x = 2400, y = 0, unseen = 9 },
		{ x = 2600, y = 0, unseen = 0 },
		{ x = 500, y = 0, unseen = 11 },
	}
	T.eq(R.ForecastCount(enemies, 0, 0), 2, "in sight at 100, and 9 s ago at 2400")
	T.eq(R.ForecastCount(nil, 0, 0), 0)
end)

T.test("team board rules: an even read against 4+ with some unseen is against us (game 213 t=1436)", function()
	local R = rules()
	-- The board's numbers at t=1436: ally 715, three in sight with 516, four counted.
	local enemy = R.EnemyPower(516, 3, 4)
	T.near(enemy, 688, 1)
	local power, ratio = R.PowerTag(715, enemy, 3)
	T.eq(power, "even")
	T.near(ratio, 1.04, 0.01)
	same2(true, "power-fog", nil, R.Against({ power = power, enemies = 4, seen = 3 }))
	T.eq((R.Against({ power = "even", enemies = 4, seen = 4 })), false, "all four in sight: an even read stands")
	T.eq((R.Against({ power = "even", enemies = 3, seen = 2 })), false, "against three the head count decides")
	T.eq((R.Against({ power = "for", enemies = 5, seen = 1 })), false)
	same2(true, "power", nil, R.Against({ power = "blind", enemies = 3, seen = 0 }))
	-- The t=1436 call: four of ours, three ready, Puck's opener up, a hero under the tower: chip, not go. Four of them on a
	-- read this close wait near their T2 (FullNear, 2026-12-25); three would wait far back.
	local s = {
		need = R.FollowersNeeded(4),
		present = 4,
		ready = 3,
		opener = PB,
		power = power,
		ratio = ratio,
		enemies = 4,
		seen = 3,
		tier = 2,
		towerHp = 0.42,
		inTower = 1,
	}
	local call = R.Step(nil, s, 1436)
	T.eq(call.state, "chip", "the old call: go why=ready")
	T.eq(call.why, "power-fog")
	same2(false, "full", nil, R.FarHold(call.state, call.why, s))
	s.present = 3
	same2(true, "power", nil, R.FarHold(call.state, call.why, s))
	-- t=1051: counted as the forecast's 4, the even 0.94 read turns against (503 vs 535 * 4 / 3).
	local power1051 = R.PowerTag(503, R.EnemyPower(535, 3, 4), 3)
	T.eq(power1051, "against")
	local hold = R.Step(nil, {
		need = R.FollowersNeeded(4),
		present = 3,
		ready = 3,
		opener = PB,
		power = power1051,
		enemies = 4,
		seen = 3,
		tier = 2,
		towerHp = 0.66,
		inTower = 0,
	}, 1051)
	T.eq(hold.state, "hold", "the old call: go why=ready ready=3/3")
	T.eq(hold.why, "power")
end)

T.test("team board rules: the override goes only with enough ready and the read not against us (game 213)", function()
	local R = rules()
	-- t=916, mid T2: an ally caught, one of four ready, no opener.
	local s916 = {
		need = R.FollowersNeeded(3),
		present = 4,
		ready = 1,
		caught = true,
		power = "for",
		enemies = 3,
		seen = 2,
		tier = 2,
		towerHp = 1,
		inTower = 0,
	}
	local held = R.Step(nil, s916, 916)
	T.eq(held.state, "hold", "the old call: go why=ally-caught ready=1/4")
	T.eq(held.why, "ally-caught-short")
	s916.ready = 2
	T.eq(R.Step(nil, s916, 916).state, "go", "two ready against three: go")
	-- One needed (a test value) still needs GO_MIN_READY.
	T.eq(R.Step(nil, { need = 1, present = 1, ready = 1, caught = true, power = "for" }, 916).why, "ally-caught-short")
	-- t=2069, top T1 at 22%: five counted, two of four ready, the read for us on the three in sight.
	local s2069 = {
		need = R.FollowersNeeded(5),
		present = 4,
		ready = 2,
		caught = true,
		power = "for",
		enemies = 5,
		seen = 3,
		tier = 1,
		towerHp = 0.22,
		inTower = 0,
	}
	local t1 = R.Step(nil, s2069, 2069)
	T.eq(t1.state, "hold", "the old call: go why=tower-falling ready=2/4")
	T.eq(t1.why, "tower-falling-outnumbered")
	same2(true, "override", "and it waits far back", R.FarHold(t1.state, t1.why, s2069))
	-- Counted as five, the read itself is against us (853 vs 683 * 5 / 3): that reason first.
	s2069.power = R.PowerTag(853, R.EnemyPower(683, 3, 5), 3)
	T.eq(R.Step(nil, s2069, 2069).why, "tower-falling-power")
	-- The same at a T2 with four ready and the read for us: go.
	local t2 = R.Step(
		nil,
		{ need = 4, present = 4, ready = 4, power = "for", enemies = 5, seen = 5, tier = 2, towerHp = 0.2 },
		2069
	)
	T.eq(t2.state, "go")
	T.eq(t2.why, "tower-falling")
	-- Three enemies: an override hold stays near.
	T.eq(R.FarHold("hold", "ally-caught-short", { enemies = 3, present = 4, need = 2, power = "for" }), false)
end)

T.test("team board rules: why a go does not hold for a bot (item 12's go-miss line)", function()
	local R = rules()
	local go = R.Step(nil, spot872(R), 878.6)
	T.eq(R.GoMiss(go, 880.8, 881, 351, 2), nil, "it holds")
	T.eq(R.GoMiss(go, 880.8, 881, 1700, 2), "reach")
	T.eq(R.GoMiss(go, 878.6, 881.5, 351, 2), "stale")
	T.eq(R.GoMiss(go, 878.6, go.latchUntil, 351, 6), "latch")
	T.eq(R.GoMiss({ state = "hold" }, 880, 881, 351, 2), nil, "not a go")
	T.eq(R.GoMiss(nil, 880, 881, 351, 2), nil)
end)

-- Night 12-23 fix, item 12: game 242 t=718, the t=716 go at mid1 (latched to t=721): Primal Beast, Puck and Bloodseeker
-- `go-miss why=stale committed=true read_age=2.0-2.3`, then `forecast-hold` 987-1318 from the spot; t=715 Primal Beast
-- `go-miss why=latch committed=true read_age=0.3` a second before the read that kept the go.
T.test("team board rules: a go holds without a refresh for a bot that committed to it (game 242 t=718)", function()
	local R = rules()
	local go = { state = "go", goAt = 710.6, latchUntil = 721 }
	T.eq(R.GoMiss(go, 715.9, 718, 1318, 2, false), "stale", "not committed: stale after 2 s")
	T.eq(R.GoMiss(go, 715.9, 718, 1318, 2, true), nil, "committed: it holds")
	T.ok(R.GoHolds(go, 715.9, 718, 1318, 2, true))
	T.eq(R.GoKept(go, 715.9, 718, 1318, 2), "stale", "the go-kept line's why")
	T.eq(R.GoHolds(go, 715.9, 718, 1700, 2, true), false, "out of reach even so")
	-- t=715: the latch ran out at 715.0 and the last read (714.7) came before it: the next read decides.
	local early = { state = "go", goAt = 710, latchUntil = 715 }
	T.eq(R.GoMiss(early, 714.7, 715.1, 1085, 2, false), "latch")
	T.ok(R.GoHolds(early, 714.7, 715.1, 1085, 2, true), "committed: until the next read")
	T.eq(R.GoKept(early, 714.7, 715.1, 1085, 2), "latch-end")
	T.eq(R.GoMiss(early, 715.2, 715.3, 1085, 2, true), "latch", "a read after the latch ended it")
	T.eq(R.GoMiss(early, 714.7, 717.5, 1085, 2, true), "latch", "no read for 2.5 s past the latch")
	T.eq(R.GoKept(early, 714.7, 717.5, 1085, 2), nil)
	T.eq(R.GoKept(go, 717.5, 718, 351, 2), nil, "a fresh go holds for anyone: no go-kept line")
end)

T.test("team board: the spot counts an enemy outside the list as the lane read does (game 213 F1, item 5)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 1108 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_mid", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	at(ours[1], TOP_T2.x - 100, TOP_T2.y - 600)
	at(ours[2], TOP_T2.x - 200, TOP_T2.y - 600)
	-- One in sight at the tower, two more 2000 out (outside the 1600 spot, inside the fog and forecast reads).
	at(theirs[1], TOP_T2.x + 200, TOP_T2.y + 300)
	at(theirs[2], TOP_T2.x + 2000, TOP_T2.y)
	at(theirs[3], TOP_T2.x, TOP_T2.y + 2000)
	local steps = {}
	local function stepFn(_, _, step, why)
		steps[#steps + 1] = { step = step, why = why }
	end
	T.ok(
		B.LaneStep(bot, LANE_MID, "mid", tower, { theirs[1] }, { tier = 2 }, stepFn),
		"three counted: the board decides, not the old lane rules"
	)
	local line = printedMatch("engage spot=mid2")
	T.ok(line ~= nil, "the board line")
	T.ok(string.find(line, "enemies=3 seen=1", 1, true) ~= nil, line)
	T.ok(string.find(line, "src=fog fog=3 forecast=3 tier=2", 1, true) ~= nil, line)
	T.eq(steps[1].step, "lane-hold", "nobody fight-ready: the call waits (hold or ready-check)")
end)

T.test("team board rules: a go already on is not ended by the override's ready count after its latch", function()
	local R = rules()
	-- A go at a T2 with three of four ready against three.
	local s = { need = 2, present = 4, ready = 3, power = "for", enemies = 3, seen = 3, tier = 2, towerHp = 0.22 }
	local go = R.Step(nil, s, 1000)
	T.eq(go.state, "go")
	-- 5.5 s later the tower is still under 25%, the spells are used: one ready, four still there, the read for us.
	local kept, changed = R.Step(
		go,
		{ need = 2, present = 4, ready = 1, power = "for", enemies = 3, seen = 3, tier = 2, towerHp = 0.2 },
		1005.5
	)
	T.eq(kept.state, "go", "the fight goes on")
	T.eq(changed, false)
	-- The same with an ally caught on a healthy tower.
	kept = R.Step(go, {
		need = 2,
		present = 4,
		ready = 0,
		caught = true,
		power = "for",
		enemies = 3,
		seen = 3,
		tier = 2,
		towerHp = 0.8,
	}, 1011)
	T.eq(kept.state, "go")
	-- Too few of us left there, or the read turned against us: it ends.
	local short = R.Step(
		go,
		{ need = 2, present = 1, ready = 1, power = "for", enemies = 3, seen = 3, tier = 2, towerHp = 0.2 },
		1017
	)
	T.eq(short.state, "hold")
	T.eq(short.why, "tower-falling-short")
	local against = R.Step(
		go,
		{ need = 2, present = 4, ready = 1, power = "against", enemies = 3, seen = 3, tier = 2, towerHp = 0.2 },
		1017
	)
	T.eq(against.why, "tower-falling-power")
end)

-- Game 216 fix (find216a finding 1). Live game 216 t=2113, Radiant top T2: `engage state=go why=ready ready=4/4
-- opener=puck power=for r=1.38 ally=1022 enemy=740 enemies=3 seen=2` while the team was behind nwLead=-0.28
-- lvlLead=-2.6 (the strength push's line), with an invisible Riki no count placed; five of ours died for one. t=1470:
-- `go power=for r=1.32 ally=936 enemy=711 enemies=4 seen=4` at nwLead=-0.27 lvlLead=-1.4, three for one. t=948 (even
-- net worth, r=2.28) won the fight.
T.test("team board rules: the deficit raises the power bars; an even read while behind holds (game 216)", function()
	local R = rules()
	T.near(R.Deficit(-0.28, -2.6), 0.28, 1e-9, "the larger of the net worth and the level parts")
	T.near(R.Deficit(nil, -3), 0.3, 1e-9, "unknown net worth: the levels count")
	T.eq(R.Deficit(-0.18, -1.2), 0, "under both bars: not behind")
	T.eq(R.Deficit(0.3, 2), 0, "ahead")
	T.eq(R.Deficit(-3, nil), R.DEFICIT_MAX, "capped")
	local tag, ratio, raw = R.PowerTag(1022, 740, 2, R.Deficit(-0.28, -2.6))
	T.eq(tag, "even")
	T.near(raw, 1022 / 740, 1e-9)
	T.near(ratio, raw / 1.28, 1e-9)
	T.eq((R.PowerTag(1022, 740, 2)), "for", "the game's read, no deficit")
	local function s2113(power, deficit)
		return {
			need = 2,
			present = 4,
			ready = 4,
			opener = PB,
			power = power,
			deficit = deficit,
			enemies = 3,
			seen = 2,
			tier = 2,
			towerHp = 0.82,
			inTower = 0,
		}
	end
	local call = R.Step(nil, s2113(tag, R.Deficit(-0.28, -2.6)), 2113)
	T.eq(call.state, "hold", "t=2113: behind, the even read holds")
	T.eq(call.why, "power-behind")
	T.eq(R.Step(nil, s2113("for", 0), 2113).state, "go", "the game's go without the deficit")
	-- t=1470: four seen, 0.27 behind: 1.32 / 1.27 is even, a hold.
	local d1470 = R.Deficit(-0.27, -1.4)
	local tag1470 = R.PowerTag(936, 711, 4, d1470)
	T.eq(tag1470, "even")
	local s1470 = s2113(tag1470, d1470)
	s1470.enemies, s1470.seen, s1470.need = 4, 4, 3
	T.eq(R.Step(nil, s1470, 1470).state, "hold")
	-- t=948: not behind, r=2.28 is for: the go stays.
	T.eq((R.PowerTag(856, 376, 3, R.Deficit(-0.02, 0))), "for")
	-- Far enough ahead of the deficit's bar, behind still goes: 1.6 / 1.28 = 1.25.
	T.eq((R.PowerTag(1.6, 1, 2, 0.28)), "for")
end)

T.test("team board rules: an enemy may be at the spot by its last-seen spot and the time since", function()
	local R = rules()
	T.ok(R.MayBeAt(nil, nil), "never seen: anywhere")
	T.ok(R.MayBeAt(1500, 0), "in sight at the spot")
	T.eq(R.MayBeAt(2000, 0), false, "in sight elsewhere")
	T.eq(R.MayBeAt(4000, 3), false, "seen 3 s ago 4000 away: 1600 + 1050")
	T.ok(R.MayBeAt(4000, 15), "seen 15 s ago 4000 away: 1600 + 5250")
	T.eq(R.MayBeAt(12000, 20), false, "seen 20 s ago across the map")
	-- The power read's count (powerEnemies) makes an even read against 4+ with some unseen a hold, as the fog count did.
	local against, why = R.Against({ power = "even", enemies = 3, powerEnemies = 4, seen = 2 })
	T.ok(against)
	T.eq(why, "power-fog")
	T.eq((R.Against({ power = "even", enemies = 3, powerEnemies = 3, seen = 2 })), false)
end)

T.test("team board rules: a blind bot is never the opener (game 216 t=2113, Puck power=blind)", function()
	local R = rules()
	local blind =
		{ opener = "puck_dream_coil", listed = true, inDefend = true, dist = 300, enemyDist = 135, blind = true }
	T.eq(R.CanOpen(blind), false)
	local entries = {
		{
			alive = true,
			dist = 300,
			enemyDist = 135,
			hp = 1,
			fightReady = true,
			opener = "puck_dream_coil",
			listed = true,
			inDefend = true,
			blind = true,
			name = "puck",
			pid = 1,
		},
		{
			alive = true,
			dist = 400,
			enemyDist = 600,
			hp = 1,
			fightReady = true,
			opener = "primal_beast_onslaught",
			listed = true,
			castRange = 2000,
			inDefend = true,
			name = "primal_beast",
			pid = 2,
		},
	}
	local present, ready, opener, _, skipped = R.Count(entries)
	T.eq(present, 2)
	T.eq(ready, 2, "a blind hero still counts as ready to follow")
	T.eq(opener.name, "primal_beast")
	T.eq(skipped, 1)
end)

-- Game 364 t=1191, Radiant top T2 (PR #514 item 11): Viper's hard retreat (`hard-retreat healthy-outnumbered leave=true`)
-- came before the go that named him (`engage state=go why=ready ready=4/4 opener=viper power=even r=0.91 enemies=5`); his
-- defend stamp was under DEFEND_FRESH old, so CanOpen passed, and he opened 2.9 s after the go.
T.test("team board rules: a retreating bot is not named the opener; the next one is (game 364 t=1191)", function()
	local R = rules()
	-- The retreat read: the mode, the outnumbered leave hold, the hard hold; a hold that ended is none.
	T.eq(select(2, R.Retreating(true, nil, nil, 1191)), "mode")
	local retreating, src = R.Retreating(false, 1193, 1194, 1191)
	T.ok(retreating)
	T.eq(src, "leave", "t=1191: Viper's leave hold (3 s) and hard hold (2 s) both on")
	T.eq(select(2, R.Retreating(false, 1193, nil, 1192)), "hold")
	T.eq(R.Retreating(false, 1193, 1194, 1194), false, "t=1194: leave-hold-end, not retreating")
	T.eq(R.Retreating(false, nil, nil, 1191), false)
	T.eq(R.Retreating(nil, 1193, 1194, nil), false, "no time: only the mode counts")
	local function viper()
		return {
			alive = true,
			dist = 746,
			enemyDist = 931,
			hp = 1,
			fightReady = true,
			opener = "viper_viper_strike",
			listed = false,
			inDefend = true,
			retreating = true,
			retreatSrc = "leave",
			name = "viper",
			pid = 1,
		}
	end
	local kunkka = {
		alive = true,
		dist = 740,
		enemyDist = 1000,
		hp = 1,
		fightReady = true,
		opener = "kunkka_ghostship",
		listed = false,
		inDefend = true,
		name = "kunkka",
		pid = 2,
	}
	local follower = { alive = true, dist = 860, hp = 1, fightReady = true, inDefend = true, name = "phantom_assassin" }
	local v = viper()
	T.eq(R.CanOpen(v), false, "retreating: never the opener")
	v.retreating = false
	T.ok(R.CanOpen(v), "the same entry, not retreating, opens")
	v.retreating = true
	-- Viper is nearer the enemies (931 against 1000), yet Kunkka is named; Viper still counts as ready to follow.
	local present, ready, opener, _, skipped, retreatSkips = R.Count({ v, kunkka, follower })
	T.eq(present, 3)
	T.eq(ready, 3, "a retreating hero still counts as ready")
	T.eq(opener.name, "kunkka", "the next ready candidate")
	T.eq(skipped, 1)
	T.eq(#retreatSkips, 1)
	T.eq(retreatSkips[1].name, "viper", "the skip line names Viper")
	-- Not retreating: the nearer one opens, no skip.
	v.retreating = false
	present, ready, opener, _, skipped, retreatSkips = R.Count({ v, kunkka, follower })
	T.eq(opener.name, "viper")
	T.eq(retreatSkips, nil)
	-- A bot refused for another reason too (out of the defend Think) is not a retreat skip.
	v.retreating, v.inDefend = true, false
	_, _, _, _, skipped, retreatSkips = R.Count({ v, follower })
	T.eq(skipped, 1)
	T.eq(retreatSkips, nil, "out of the defend Think: not listed as a retreat skip")
	-- Viper the only candidate: no opener, so the t=1191 read is a ready-check for one, not a go named Viper.
	local only = viper()
	present, ready, opener, _, skipped, retreatSkips = R.Count({ only, follower, follower, follower })
	T.eq(opener, nil)
	T.eq(#retreatSkips, 1)
	local s = {
		need = 4,
		present = 4,
		ready = ready,
		opener = opener,
		power = "even",
		ratio = 0.91,
		enemies = 5,
		seen = 5,
		powerEnemies = 5,
		deficit = 0,
		tier = 2,
		towerHp = 1,
		inTower = 3,
		disabled = 0,
	}
	local hold = { state = "hold", why = "power", since = 1180, latchUntil = 1183 }
	local call = R.Step(hold, s, 1191)
	T.eq(call.state, "ready-check")
	T.eq(call.why, "opener", "waits for an opener")
	-- Viper out of his hold a second later: named, the go at once.
	only.retreating = false
	_, ready, opener = R.Count({ only, follower, follower, follower })
	s.ready, s.opener = ready, opener
	local go = R.Step(call, s, 1192)
	T.eq(go.state, "go")
	T.eq(go.opener, "viper")
	-- Still retreating at the ready-check's timeout: the timeout go, with no opener named (followers go at once).
	s.opener = nil
	local timeout = R.Step(call, s, 1191 + R.READY_CHECK_MAX)
	T.eq(timeout.state, "go")
	T.eq(timeout.why, "timeout")
	T.eq(timeout.opener, nil)
	-- The wiring: the board reads the retreat mode and both holds of each opener candidate, and prints the skip line.
	local src = T.read("bots/lib/systems/team_board.lua")
	T.ok(src:find("member._hardRetreatUntil", 1, true) ~= nil, "the hard hold")
	T.ok(src:find("member._outnumberedLeaveUntil", 1, true) ~= nil, "the leave hold")
	T.ok(src:find("opener-skip why=retreat src=", 1, true) ~= nil, "the skip line")
	local retreat = T.read("bots/mode_retreat_generic.lua")
	T.ok(retreat:find("bot._hardRetreatUntil = now", 1, true) ~= nil, "the retreat mode still writes the hard hold")
	T.ok(retreat:find("bot._outnumberedLeaveUntil = now", 1, true) ~= nil, "and the leave hold")
end)

-- Game 244, Radiant top T2: with one of the four in sight the read said enemy=2307 (his 577 four times, t=2681), five
-- seconds later, all four in sight, 1010. Maintainer, 2026-12-25: "let's try using average last known strength".
T.test("team board rules: an unseen enemy counts with the average last known power (game 244 t=2681)", function()
	local R = rules()
	T.near(R.EnemyPower(576.75, 1, 4), 2307, 0.1, "nothing known: the one in sight, four times")
	T.near(R.EnemyPower(576.75, 1, 4, 433.25, 3), 1010, 0.1, "the other three as last seen")
	T.near(R.EnemyPower(500, 1, 4, 300, 2), 1300, 0.1, "one of the three never seen: as the one in sight")
	T.near(R.EnemyPower(500, 2, 3, 600, 2), 800, 0.1, "two may be the one who is missing: their average")
	T.near(R.EnemyPower(500, 3, 3, 600, 2), 500, 0.1, "all counted are in sight")
	T.eq(R.EnemyPower(0, 0, 4, 900, 4), 0, "nobody in sight: a blind read, as before")
	-- His HP when last seen counts for 20 s, then he is healed.
	T.near(R.LastKnownPower(400, 0.25, 5), 200, 0.1)
	T.near(R.LastKnownPower(400, 0.25, 21), 400, 0.1)
	T.near(R.LastKnownPower(400, nil, 5), 400, 0.1, "back from a death: full HP")
	T.eq(R.LastKnownPower(nil, 1, 5), nil, "never seen")
end)

T.test("team board: the power read counts an enemy that may be there, not one seen elsewhere (game 216)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 2113 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	at(ours[1], TOP_T2.x - 100, TOP_T2.y - 600)
	at(ours[2], TOP_T2.x - 200, TOP_T2.y - 600)
	at(theirs[1], TOP_T2.x + 200, TOP_T2.y + 300)
	at(theirs[2], TOP_T2.x + 300, TOP_T2.y + 300)
	-- In sight across the map: not at the spot.
	at(theirs[4], 5000, 5000)
	at(theirs[5], 5000, 5100)
	at(theirs[3], 5000, 5200)
	-- Two strong ones in sight (103 each), the two that may be there weaker when last seen (62 each).
	for i = 1, 4 do
		theirs[i].GetRawOffensivePower = function()
			return 99
		end
		theirs[i].GetAttackDamage = function()
			return i <= 2 and 100 or 36
		end
		theirs[i].GetAttackSpeed = function()
			return 1
		end
	end
	local original = GetHeroLastSeenInfo
	_G.GetHeroLastSeenInfo = function(pid)
		if pid == theirs[3]:GetPlayerID() then
			-- Seen 3 s ago at the tower: the fog count's third.
			return { { location = Vector(TOP_T2.x + 500, TOP_T2.y + 900, 0), time_since_seen = 3 } }
		elseif pid == theirs[4]:GetPlayerID() then
			-- Unseen 15 s, last 4000 away: may be there (the invisible Riki).
			return { { location = Vector(TOP_T2.x + 4000, TOP_T2.y, 0), time_since_seen = 15 } }
		end
		return original(pid)
	end
	local steps = {}
	local function stepFn(_, _, step, why)
		steps[#steps + 1] = { step = step, why = why }
	end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2] }, { tier = 2 }, stepFn))
	local line = printedMatch("engage spot=top2")
	T.ok(line ~= nil, "the board line")
	T.ok(string.find(line, "enemies=3 seen=2", 1, true) ~= nil, line)
	T.ok(string.find(line, "may=4 ", 1, true) ~= nil, line)
	T.ok(string.find(line, "need=2 ", 1, true) ~= nil, "the head count stays on the placed three: " .. line)
	T.ok(string.find(line, "enemy=329 ", 1, true) ~= nil, "2 x 103 in sight and 2 x 62 as last seen: " .. line)
	T.ok(string.find(line, "known=2 enemy_sight=411", 1, true) ~= nil, "the old read, four times 103: " .. line)
end)

-- Game 252, Dire bottom T1: Bloodseeker went home at 0.10 HP and stayed in the count until t=855.
T.test("team board rules: an enemy who left nearly dead is not counted (game 252 t=845)", function()
	local R = rules()
	T.ok(R.LeftHurt(0.10, 3), "last seen at 0.10 HP 3 s ago")
	T.eq(R.LeftHurt(0.10, 0), false, "in sight: weighed by his HP, not left out")
	T.eq(R.LeftHurt(0.25, 3), false, "0.25 HP: still a fighter")
	T.eq(R.LeftHurt(0.10, 21), false, "after 20 s he may be back, healed")
	T.eq(R.LeftHurt(nil, 3), false, "HP never seen: counts")
	T.eq(R.LeftHurt(0.10, nil), false, "never seen: counts")
	-- The danger map's five entries at t=845; the leaver was 2100 from the tower when he vanished.
	local all = {
		{ x = 0, y = 0, unseen = 0, hp = 0.8 },
		{ x = 2100, y = 0, unseen = 1, hp = 0.10 },
		{ x = 500, y = 0, unseen = 0, hp = 0.9 },
		{ x = 900, y = 0, unseen = 2 },
	}
	T.eq(R.ForecastCount(all, 0, 0), 4)
	local kept = R.StillFighting(all)
	T.eq(#kept, 3)
	T.eq(R.ForecastCount(kept, 0, 0), 3)
	T.eq(#all, 4, "the danger map's own list is not changed")
	T.ok(R.StillFighting(kept) == kept, "nobody left: the same table")
	-- The call: ready-check since t=836 (ready=3/3 opener=-), ally=462, the two in sight worth 242.5 together.
	local function read(counted)
		local power, ratio = R.PowerTag(462, R.EnemyPower(242.5, 2, counted), 2)
		local call = { state = "ready-check", why = "opener", at = 836, checkSince = 836, latchUntil = 841 }
		local s = {
			need = R.FollowersNeeded(counted),
			present = 3,
			ready = 3,
			power = power,
			ratio = ratio,
			enemies = counted,
			powerEnemies = counted,
			seen = 2,
			towerHp = 0.85,
			inTower = 0,
			tier = 1,
		}
		return R.Step(call, s, 845), power, ratio
	end
	local call, power, ratio = read(4)
	T.eq(power, "even", "as played: r=0.95")
	T.near(ratio, 0.95, 0.01)
	T.eq(call.state .. " " .. call.why, "hold timeout-power")
	call, power, ratio = read(3)
	T.eq(power, "for", "without him: r=1.27")
	T.near(ratio, 1.27, 0.01)
	T.eq(call.state .. " " .. call.why, "go timeout")
end)

T.test("team board: the spot's count leaves out an enemy who went home at 0.10 HP (game 252)", function()
	local Stub = T.stub
	local function engageLine(hpShare)
		local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 845 })
		local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
		B.Reset()
		local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
		local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
		at(ours[1], TOP_T2.x - 100, TOP_T2.y - 600)
		at(ours[2], TOP_T2.x - 200, TOP_T2.y - 600)
		for i = 1, 3 do
			at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
		end
		at(theirs[5], 5000, 5000)
		theirs[4]._hp = theirs[4]:GetMaxHealth() * hpShare
		local original = GetHeroLastSeenInfo
		_G.GetHeroLastSeenInfo = function(pid)
			if pid == theirs[4]:GetPlayerID() then
				return { { location = Vector(TOP_T2.x + 2100, TOP_T2.y, 0), time_since_seen = 3 } }
			end
			return original(pid)
		end
		B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2], theirs[3] }, { tier = 2 }, function() end)
		_G.GetHeroLastSeenInfo = original
		return printedMatch("engage spot=top2") or "no board line"
	end
	local hurt = engageLine(0.10)
	T.ok(string.find(hurt, "enemies=3 seen=3", 1, true) ~= nil, hurt)
	T.ok(string.find(hurt, "may=3 ", 1, true) ~= nil, hurt)
	T.ok(string.find(hurt, "left_hurt=1", 1, true) ~= nil, hurt)
	local healthy = engageLine(0.60)
	T.ok(string.find(healthy, "enemies=4 seen=3", 1, true) ~= nil, healthy)
	T.ok(string.find(healthy, "may=4 ", 1, true) ~= nil, healthy)
	T.ok(string.find(healthy, "left_hurt=0", 1, true) ~= nil, healthy)
end)

T.test("team board: with no call the count is redone each think and a third enemy calls at once (t=2112)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 2112 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	at(ours[1], TOP_T2.x - 100, TOP_T2.y - 600)
	at(ours[2], TOP_T2.x - 200, TOP_T2.y - 600)
	at(theirs[1], TOP_T2.x + 200, TOP_T2.y + 300)
	at(theirs[2], TOP_T2.x + 300, TOP_T2.y + 300)
	for i = 3, 5 do
		at(theirs[i], 5000, 5000 + 100 * i)
	end
	local function stepFn() end
	T.eq(
		B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2] }, { tier = 2 }, stepFn),
		false,
		"two at the tower: no call, the lane rules decide"
	)
	-- 0.2 s later (inside the read's half second) a third steps in.
	Stub.time = 2112.2
	at(theirs[3], TOP_T2.x + 400, TOP_T2.y + 300)
	T.ok(
		B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2], theirs[3] }, { tier = 2 }, stepFn),
		"the board calls before the lane rules can initiate"
	)
	T.ok(printedMatch("early%-call spot=top2 state=%S+ why=%S+ enemies=3 cached=2") ~= nil, "the early-call line")
end)

T.test("team board rules: a cast opener turns the call to go for the others (live game 236, t=834)", function()
	local R = rules()
	-- Primal Beast's Onslaught at mid T2 while the call read ready-check why=opener ready=0/3 opener=-.
	-- The caster's reach to the nearest enemy hero and its limit (game 237 fix: the read carries them).
	local cast = { name = "primal_beast", spell = "primal_beast_onslaught", reach = 300, limit = R.CastReach(0) }
	local check = R.Step(nil, spot955(R, { opener = false, ready = 0, present = 3, power = "for" }), 832)
	T.eq(check.state, "ready-check")
	local call, changed =
		R.Step(check, spot955(R, { opener = false, ready = 0, present = 3, power = "for", openerCast = cast }), 834)
	T.eq(call.state, "go")
	T.eq(call.why, "opener-cast")
	T.ok(changed)
	T.eq(call.opener, "primal_beast")
	-- A follower commits at once: the fight is already open.
	local ok, why = R.Release(call, 834.2, { isOpener = false, openerCast = false, openerAlive = true })
	T.eq(ok, true)
	T.eq(why, "cast")
	-- Against us follows only with a disable landed (night 12-23 fix); a losing or blind read holds, and so does a caster
	-- alone at the spot.
	T.ok(R.Step(nil, spot955(R, { power = "against", openerCast = cast }), 900).why ~= "opener-cast")
	T.eq(R.Step(nil, spot955(R, { power = "against", disabled = 1, openerCast = cast }), 900).why, "opener-cast")
	T.ok(R.Step(nil, spot955(R, { power = "losing", openerCast = cast }), 900).why ~= "opener-cast")
	T.ok(R.Step(nil, spot955(R, { power = "blind", openerCast = cast }), 900).why ~= "opener-cast")
	T.ok(R.Step(nil, spot955(R, { present = 1, openerCast = cast }), 900).why ~= "opener-cast")
	T.eq(call.openerReach, 300, "the go keeps the caster's reach for the board line")
end)

-- Game 253, 39:12-39:13, Dire's top T1: the reads one second apart, before and after Earthshaker's Echo Slam.
local function spot2353(R, over)
	local s = {
		need = R.FollowersNeeded(4),
		present = 3,
		ready = 0,
		power = "for",
		ratio = 1.29,
		enemies = 4,
		seen = 4,
		powerEnemies = 5,
		tier = 1,
		towerHp = 0.38,
		inTower = 3,
		disabled = 3,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("team board rules: two or more of theirs disabled at once is a go for everybody (game 253 t=2353)", function()
	local R = rules()
	local before = R.Step(nil, spot2353(R, { power = "against", ratio = 0.75, ready = 2, disabled = 0 }), 2347)
	T.eq(before.state, "chip", "before the slam")
	local call, changed = R.Step(before, spot2353(R), 2353)
	T.eq(call.state, "go", "it was ready-check why=opener")
	T.eq(call.why, "disabled")
	T.ok(changed)
	T.eq(call.opener, nil)
	local ok, why = R.Release(call, 2353, { isOpener = false, openerCast = false, openerAlive = true })
	T.eq(ok, true, "nobody waits")
	T.eq(why, "no-opener")
	-- They wake up and the read turns: the go is kept for its latch.
	T.eq(R.Step(call, spot2353(R, { power = "against", disabled = 0 }), 2355).state, "go")
	-- Somebody else's ready opener is not waited for either.
	T.eq(R.Step(before, spot2353(R, { opener = PB }), 2353).opener, nil)
	-- One disabled, too few of us, or a read against us: as before.
	T.eq(R.Step(before, spot2353(R, { disabled = 1 }), 2353).state, "ready-check")
	T.eq(R.Step(nil, spot2353(R, { present = 2 }), 2353).state, "chip")
	T.eq(R.Step(nil, spot2353(R, { power = "against", ratio = 0.8 }), 2353).state, "chip")
	T.eq(R.Step(nil, spot2353(R, { power = "even" }), 2353).state, "chip", "even, and one of them is unseen (Against)")
	-- A falling T1 against four was given up; with three of the four stunned it is not.
	T.eq(R.Step(nil, spot2353(R, { towerHp = 0.2, disabled = 0 }), 2353).why, "tower-falling-outnumbered")
	T.eq(R.Step(nil, spot2353(R, { towerHp = 0.2 }), 2353).why, "disabled")
end)

T.test("team board: two stunned enemies at the tower: the defenders go in without an opener (game 253)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_lion", team = TEAM_RADIANT, time = 2352 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 600)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	local enemies = { theirs[1], theirs[2], theirs[3] }
	local steps = {}
	local function stepFn(_, _, step, why)
		steps[#steps + 1] = step .. "/" .. tostring(why)
	end
	local info = { tier = 2 }
	B.LaneStep(bot, LANE_TOP, "top", tower, enemies, info, stepFn)
	T.ok(string.find(steps[1] or "", "lane-fight", 1, true) == nil, "nobody opened: " .. tostring(steps[1]))
	for i = 1, 2 do
		theirs[i].IsStunned = function()
			return true
		end
	end
	Stub.time = 2352.6
	B.LaneStep(bot, LANE_TOP, "top", tower, enemies, info, stepFn)
	T.ok(printedMatch("engage spot=top2 state=go why=disabled ") ~= nil, "the board line")
	T.ok(string.find(steps[2] or "", "lane-fight", 1, true) ~= nil, tostring(steps[2]))
	T.ok(printedMatch("lane%-initiate.-why=board role=follower") ~= nil, "a follower's line")
	-- Three seconds later nobody was named as the opener, so the go does not end for one who held.
	Stub.time = 2355.8
	B.LaneStep(bot, LANE_TOP, "top", tower, enemies, info, stepFn)
	T.eq(B.CallAt(TEAM_RADIANT, "top2").state, "go")
end)

T.test("team board rules: a cast is not followed with too few of us or out of reach (game 237)", function()
	local R = rules()
	T.eq(R.CastReach(0), R.READY_REACH, "no cast range: READY_REACH")
	T.eq(R.CastReach(200), 200 + R.OPEN_WALK, "Pulverize: its 200 cast range + the walk")
	T.eq(R.CastReach(1950), R.READY_REACH, "Illusory Orb's 1950: capped at READY_REACH")
	local function castBy(name, spell, reach)
		return {
			name = name,
			spell = spell,
			reach = reach,
			limit = R.CastReach(spell == "puck_illusory_orb" and 1950 or 0),
		}
	end
	-- t=1182 mid T2: `go why=opener-cast ready=2/3 need=4 power=against` after Puck's Orb; Io died 0 v 4, Puck 1 v 5.
	local orb = castBy("puck", "puck_illusory_orb", 700)
	local s1182 = spot955(R, { present = 3, ready = 2, need = 4, power = "against", opener = false, openerCast = orb })
	local ok, why = R.OpenerCastGate(s1182)
	T.eq(ok, false)
	T.eq(why, "short")
	T.ok(R.Step(nil, s1182, 1182).why ~= "opener-cast", "t=1182: not followed")
	-- t=1325: `ready=3/5 need=4 power=against` after Techies' Blast Off; Techies died alone at t=1326.
	local blast = castBy("techies", "techies_suicide", 600)
	local s1325 =
		spot955(R, { present = 5, ready = 3, need = 4, power = "against", opener = false, openerCast = blast })
	ok, why = R.OpenerCastGate(s1325)
	T.eq(ok, false)
	T.eq(why, "unready")
	T.ok(R.Step(nil, s1325, 1325).why ~= "opener-cast", "t=1325: not followed")
	-- t=1235 (`power=against r=0.72`, 2 kills) followed on enough ready for the need; since the night 12-23 fix a read
	-- against us needs a disable landed too (game 242 t=1114, the same inputs, lost 2 for 0). t=1380 still follows.
	local rupture = castBy("bloodseeker", "bloodseeker_rupture", 650)
	local s1235 =
		spot955(R, { present = 4, ready = 3, need = 2, power = "against", ratio = 0.72, openerCast = rupture })
	ok, why = R.OpenerCastGate(s1235)
	T.eq(ok, false)
	T.eq(why, "against", "t=1235: no disable landed")
	s1235.disabled = 1
	T.eq(R.Step(nil, s1235, 1235).why, "opener-cast", "t=1235 with an enemy stunned: followed")
	T.eq(
		R.Step(nil, spot955(R, { present = 4, ready = 4, need = 3, power = "for", openerCast = rupture }), 1380).why,
		"opener-cast",
		"t=1380"
	)
	-- An even or "for" read follows on the head count (live game 236 t=834: ready=0/3 need=2 power=for).
	T.eq(
		R.Step(nil, spot955(R, { present = 3, ready = 0, need = 2, power = "for", openerCast = rupture }), 834).why,
		"opener-cast",
		"236 t=834"
	)
	-- The caster's reach: unknown (no enemy hero seen) or past its limit does not follow.
	ok, why = R.OpenerCastGate(spot955(R, { power = "for", openerCast = castBy("puck", "puck_illusory_orb", nil) }))
	T.eq(ok, false)
	T.eq(why, "reach-unknown")
	ok, why = R.OpenerCastGate(spot955(R, { power = "for", openerCast = castBy("puck", "puck_illusory_orb", 1200) }))
	T.eq(ok, false)
	T.eq(why, "far")
	local pulverize = { name = "primal_beast", spell = "primal_beast_pulverize", reach = 700, limit = R.CastReach(200) }
	ok, why = R.OpenerCastGate(spot955(R, { power = "for", openerCast = pulverize }))
	T.eq(why, "far", "Pulverize from 700: farther than its 600")
	local src = T.read("bots/lib/systems/team_board.lua")
	T.ok(src:find("opener-cast-skip spot=", 1, true) ~= nil, "the skip line")
end)

T.test("team board rules: a spell cast while retreating is refused with why=retreat (game 236-237)", function()
	local R = rules()
	-- The game 236 t=834 follow case shape: Primal Beast's Onslaught while the call read ready-check.
	local cast = { name = "primal_beast", spell = "primal_beast_onslaught", reach = 300, limit = R.CastReach(0) }
	local s = spot955(R, { opener = false, ready = 0, present = 3, power = "for", openerCast = cast })
	T.eq(R.Step(nil, s, 834).why, "opener-cast", "not retreating: the cast still follows")
	cast.retreating = true
	local ok, why = R.OpenerCastGate(s)
	T.eq(ok, false)
	T.eq(why, "retreat")
	local call = R.Step(nil, s, 834)
	T.ok(call == nil or call.why ~= "opener-cast", "a retreating cast is not followed")
	cast.retreating = nil
	T.eq(R.Step(nil, s, 834).why, "opener-cast", "the same cast without retreating still follows")
end)

-- Night 12-23 fix, items 7 and 24: game 242, the opener-cast gos at power=against (t=1114 4/4 r=0.69, t=1171 3/3
-- r=0.64, t=1259 5/5 r=0.73, t=1698 4/5 r=0.77) lost 7 of ours for 0 kills. At t=1259 and t=1698 the caster had printed
-- `duel-leave ... lift=0.96` a second before and cast in the cast override's mode, not retreat.
T.test("team board rules: a cast after a retreat is an escape; against us needs a disable (game 242)", function()
	local R = rules()
	T.eq(R.CastAgo(true, 13, 0), 0, "in its cast point")
	T.eq(R.CastAgo(false, 13, 12.5), 0.5)
	T.eq(R.CastAgo(false, nil, 3), nil)
	T.ok(R.EscapeCast(1698, 1697), "t=1698: a retreat 1 s before the Orb")
	T.ok(R.EscapeCast(1698, 1698.4), "a retreat after the cast")
	T.ok(R.EscapeCast(1698, 1696), "2 s before")
	T.eq(R.EscapeCast(1698, 1695.5), false, "2.5 s before: an opener")
	T.eq(R.EscapeCast(1698, nil), false, "no retreat seen")
	local cast = { name = "puck", spell = "puck_illusory_orb", reach = 947, limit = R.CastReach(1950) }
	-- t=1698: `go why=opener-cast ready=4/5 need=3 power=against r=0.77` (Puck's Orb, an escape).
	local s1698 = spot955(
		R,
		{ present = 5, ready = 4, need = 3, power = "against", ratio = 0.77, opener = false, openerCast = cast }
	)
	local ok, why = R.OpenerCastGate(s1698)
	T.eq(ok, false)
	T.eq(why, "against", "no disable landed, r under 0.95")
	cast.retreating = true
	T.eq(select(2, R.OpenerCastGate(s1698)), "retreat", "the escape is the first reason")
	cast.retreating = nil
	-- t=1114 / t=1171 / t=1259: the same shape, each against us with no disable.
	for _, r in ipairs({ 0.69, 0.64, 0.73 }) do
		s1698.ratio = r
		T.ok(R.Step(nil, s1698, 1114).why ~= "opener-cast", "r=" .. r .. ": not followed")
	end
	-- A disable landed: followed.
	s1698.ratio, s1698.disabled = 0.77, 1
	T.eq(R.Step(nil, s1698, 1698).why, "opener-cast", "an enemy stunned at the spot")
	-- An even read held only for the deficit (`power-behind`) with r at least 0.95: followed; under it: not.
	local behind = spot955(R, {
		present = 4,
		ready = 4,
		need = 3,
		power = "even",
		ratio = 0.97,
		deficit = 0.3,
		opener = false,
		openerCast = cast,
	})
	T.ok(R.Against(behind), "even while behind is against us")
	T.eq(R.Step(nil, behind, 1700).why, "opener-cast", "r=0.97")
	behind.ratio = 0.92
	T.eq(select(2, R.OpenerCastGate(behind)), "against", "r=0.92")
	-- A read not against us follows as before (live game 236 t=834).
	T.eq(R.Step(nil, spot955(R, { power = "for", opener = false, openerCast = cast }), 834).why, "opener-cast")
end)

T.test("team board: a cast a second after a retreat is skipped why=retreat, kept for the cast (game 242)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_bloodseeker", team = TEAM_RADIANT, time = 1698 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_bot", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 300)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	local puck = ours[2]
	local orb = puck:GetAbilityByName("puck_illusory_orb")
	orb.GetLevel = function()
		return 1
	end
	orb.GetCooldown = function()
		return 13
	end
	orb.GetCooldownTimeRemaining = function()
		return 12.5 - (Stub.time - 1698)
	end
	orb.GetCastRange = function()
		return 1950
	end
	-- The retreat desire was 0.96 a second before the Orb (duel-leave lift); the mode now is not retreat.
	puck._retreatHighAt = 1696.5
	local enemies = { theirs[1], theirs[2], theirs[3] }
	local function stepFn() end
	B.LaneStep(bot, LANE_BOT, "bot", tower, enemies, { tier = 2 }, stepFn)
	local skip = printedMatch("opener%-cast%-skip spot=bot2")
	T.ok(skip ~= nil and string.find(skip, "why=retreat", 1, true) ~= nil, tostring(skip))
	T.ok(skip ~= nil and string.find(skip, "cast_ago=0.5 retreat_ago=1.5", 1, true) ~= nil, tostring(skip))
	T.eq(printedMatch("engage spot=bot2 state=go why=opener%-cast"), nil, "not followed")
	-- 0.6 s later the retreat stamp is gone (another read of the unit): the same cast stays an escape.
	puck._retreatHighAt = nil
	Stub.time = 1698.6
	B.LaneStep(bot, LANE_BOT, "bot", tower, enemies, { tier = 2 }, stepFn)
	T.eq(printedMatch("engage spot=bot2 state=go why=opener%-cast"), nil, "still not followed")
	T.ok(puck._boardCastRead ~= nil and puck._boardCastRead.escape == true, "kept per cast")
end)

T.test("team board rules: OpenerCastNow reads the cast point and the first seconds of the cooldown", function()
	local R = rules()
	T.eq(R.OpenerCastNow(true, 0, 0), true, "in its cast point")
	T.eq(R.OpenerCastNow(false, 22, 20.5), true, "1.5 s into a 22 s cooldown")
	T.eq(R.OpenerCastNow(false, 22, 18), false, "4 s in")
	T.eq(R.OpenerCastNow(false, 22, 0), false, "ready")
	T.eq(R.OpenerCastNow(false, nil, 5), false, "no cooldown read")
	local src = T.read("bots/lib/systems/team_board.lua")
	T.ok(src:find("openerCast = openerCast,", 1, true) ~= nil, "the read passes it to Step")
end)

-- Game 242, 12:29-13:55, Radiant mid T1 (the tower at -1234,-1232: `[SHy-PUSH] hit-target ... to=-1234,-1232`). All five
-- waited at the far hold spot and the hold-spot line read present=2-3: three of them stood 1625-1720 from the tower
-- (`[SHy-STUCK]` t=811-816), outside the 1600 spot count. Counted in (since the game 245 fix),
-- the call still held far (the falling-T1 override against 4-5 from t=786).
T.test("team board rules: HoldOut counts ours at their hold point past 1600 (game 242 t=811-816)", function()
	local R = rules()
	-- Puck 1445, Bloodseeker 1380, Primal Beast 1625, Techies 1710, Io 1720 from the tower, each near its hold point.
	local members = {
		{ towerDist = 1445, holdDist = 120 },
		{ towerDist = 1380, holdDist = 40 },
		{ towerDist = 1625, holdDist = 90 },
		{ towerDist = 1710, holdDist = 150 },
		{ towerDist = 1720, holdDist = 200 },
	}
	T.eq(R.HoldOut(members), 3)
	local entries = {}
	for i, member in ipairs(members) do
		entries[i] = { alive = true, dist = member.towerDist }
	end
	T.eq((R.Count(entries)), 2, "the spot count leaves the three out")
	T.eq(R.HoldOut({ { towerDist = 1800, holdDist = 900 } }), 0, "on its way, not at its hold point")
	T.eq(R.HoldOut({ { towerDist = 1800, holdDist = 100, alive = false } }), 0, "dead")
	T.eq(R.HoldOut(nil), 0)
end)

T.test("team board rules: counted in, the game 242 t=812 hold stays far (the falling-T1 override)", function()
	local R = rules()
	-- t=812: tower at 0.22, four enemies (three in sight), all five of ours there instead of the three counted.
	local s = {
		need = 3,
		present = 5,
		ready = 0,
		power = "for",
		enemies = 4,
		seen = 3,
		tier = 1,
		towerHp = 0.22,
		inTower = 0,
	}
	local call = R.Step(nil, s, 812)
	T.eq(call.state, "hold")
	T.eq(call.why, "tower-falling-outnumbered")
	local far, why = R.FarHold(call.state, call.why, s)
	T.ok(far, "far")
	T.eq(why, "override")
end)

T.test("team board rules: FreshCall, the call a read makes on its own (out_call=)", function()
	local R = rules()
	local function read(s)
		s.power, s.ratio, s.rawRatio = R.PowerTag(s.ally, s.enemy, s.seen, s.deficit)
		return R.FreshCall(s, 819)
	end
	-- Game 242 t=819 with the two at the far spot counted: "for", and the falling-T1 override still holds far.
	local state, why, far = read({
		need = 3,
		present = 4,
		ready = 0,
		ally = 662,
		enemy = 551,
		seen = 3,
		enemies = 4,
		tier = 1,
		towerHp = 0.22,
	})
	T.eq(state, "hold")
	T.eq(why, "tower-falling-outnumbered")
	T.eq(far, true)
	-- Four of ours against five in sight on an even read, a healthy tower: a ready-check at the near spot.
	state, why, far = read({
		need = 4,
		present = 4,
		ready = 0,
		ally = 561,
		enemy = 599,
		seen = 5,
		enemies = 5,
		tier = 1,
		towerHp = 0.52,
	})
	T.eq(state, "ready-check")
	T.eq(why, "opener")
	T.eq(far, false)
	-- Game 245 top T2 (t=958-973), all four counted: held for power, near the tower since 2026-12-25 (r=0.7, FullNear).
	state, why, far = read({
		need = 4,
		present = 4,
		ready = 0,
		ally = 700,
		enemy = 1000,
		seen = 5,
		enemies = 5,
		tier = 2,
		towerHp = 0.9,
		inTower = 1,
	})
	T.eq(state, "chip")
	T.eq(why, "power")
	T.eq(far, false)
end)

local function countMatch(pattern)
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			count = count + 1
		end
	end
	return count
end

local function shortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

T.test("team board: the call counts ours at the far spot outside the 1600 count (game 245)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_RADIANT, time = 812 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	bot.GetAttackRange = function()
		return 400
	end
	at(bot, TOP_T2.x, TOP_T2.y - 400)
	at(ours[2], TOP_T2.x + 100, TOP_T2.y - 600)
	at(ours[3], TOP_T2.x - 100, TOP_T2.y - 600)
	-- Ours[4] waits 250 past the far spot's centre (1500 behind the tower): ~1750 out, within 400 of its own hold point.
	local base = Fu.AdjustLocationWithOffsetTowardsFountain(Vector(TOP_T2.x, TOP_T2.y, 0), B.FAR_HOLD_BEHIND)
	local dx, dy = base.x - TOP_T2.x, base.y - TOP_T2.y
	local len = math.sqrt(dx * dx + dy * dy)
	at(ours[4], base.x + dx / len * 250, base.y + dy / len * 250)
	at(ours[5], 5000, 5200)
	-- The stub's heroes have no offensive power; this one has some (far under the enemies' 500 damage each).
	ours[4].GetRawOffensivePower = function()
		return 100
	end
	ours[4].GetAttackDamage = function()
		return 20
	end
	ours[4].GetAttackSpeed = function()
		return 1
	end
	local enemies = {}
	for i = 1, 4 do
		at(theirs[i], TOP_T2.x - 300 + 150 * i, TOP_T2.y + 300)
		theirs[i].GetRawOffensivePower = function()
			return 100000
		end
		theirs[i].GetAttackDamage = function()
			return 500
		end
		theirs[i].GetAttackSpeed = function()
			return 2
		end
		enemies[i] = theirs[i]
	end
	local function stepFn() end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, enemies, { tier = 2 }, stepFn))
	local line = printedMatch("hold%-spot spot=top2")
	T.ok(line ~= nil, "the hold-spot line")
	T.ok(line ~= nil and string.find(line, "hold_behind=1500 far=power", 1, true) ~= nil, tostring(line))
	T.ok(
		line ~= nil and string.find(line, "present=4 ", 1, true) ~= nil,
		"the three near the tower and the one at the far spot: " .. tostring(line)
	)
	T.ok(
		line ~= nil and string.find(line, " hold_out=1", 1, true) ~= nil,
		"the one at the far spot: " .. tostring(line)
	)
	-- Counted in, four of ours against four on a losing read: still the far chip for power.
	T.ok(
		line ~= nil and string.find(line, " out_call=chip:power:far:losing", 1, true) ~= nil,
		"the call counted in: " .. tostring(line)
	)
	local rec = B.Board(TEAM_RADIANT).calls["top2"]
	local withFar = rec.inputs.ally
	-- The one at the far spot leaves: the count and the power read drop.
	at(ours[4], 5000, 5400)
	B.EngageCall(bot, "top2", tower, enemies, 813, 2)
	T.eq(rec.inputs.present, 3)
	T.eq(rec.inputs.holdOut, 0)
	T.ok(withFar > rec.inputs.ally, "its power counted too")
	-- Back there while the call is a go: a go is kept on the heroes at the fight only.
	at(ours[4], base.x + dx / len * 250, base.y + dy / len * 250)
	rec.call.state = "go"
	B.EngageCall(bot, "top2", tower, enemies, 814, 2)
	T.eq(rec.inputs.present, 3, "not in a go")
end)

-- Game 245 t=832, top T1: four of ours against four, one of ours outside 1600 on the far hold; the three alone read
-- short of a fight and held far, the four are a ready-check at the near spot.
T.test("team board: a team waiting on the far hold is a ready-check, not a far hold (game 245 t=832)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_techies", team = TEAM_RADIANT, time = 832 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower1_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	local base = Fu.AdjustLocationWithOffsetTowardsFountain(Vector(TOP_T2.x, TOP_T2.y, 0), B.FAR_HOLD_BEHIND)
	local dx, dy = base.x - TOP_T2.x, base.y - TOP_T2.y
	local len = math.sqrt(dx * dx + dy * dy)
	local function out(unit, extra)
		at(unit, base.x + dx / len * extra, base.y + dy / len * extra)
	end
	-- Two inside 1600, two past it: the spot count alone is short of need=3.
	out(ours[1], -50)
	out(ours[2], -50)
	out(ours[3], 250)
	out(ours[4], 250)
	at(ours[5], 5000, 5200)
	local enemies = {}
	for i = 1, 5 do
		at(theirs[i], 5000, 5000 + 100 * i)
	end
	for i = 1, 4 do
		at(theirs[i], TOP_T2.x - 300 + 150 * i, TOP_T2.y + 900)
		theirs[i].GetRawOffensivePower = function()
			return 1
		end
		theirs[i].GetAttackDamage = function()
			return 1
		end
		enemies[i] = theirs[i]
	end
	local rec = B.EngageCall(bot, "top1", tower, enemies, 832, 1)
	T.eq(rec.inputs.holdOut, 2)
	T.eq(rec.inputs.present, 4)
	T.eq(rec.call.state, "ready-check")
	T.eq(rec.far, false)
	local line = printedMatch("engage spot=top1")
	T.ok(line ~= nil and string.find(line, " hold_out=2", 1, true) ~= nil, tostring(line))
end)

-- Night 12-23 fix, item 11: game 238 Techies `role=opener after=8.4 ready=1/3 power=against`, the named opener away from
-- the defend Think for 8 s while the others went in by the 1 s timer.
T.test("team board rules: a go whose named opener is held 3 s drops to a hold; a cast go does not", function()
	local R = rules()
	local s = spot955(R, { power = "for", present = 4, ready = 4 })
	local go = R.Step(nil, s, 955)
	T.eq(go.state, "go")
	s.openerHeld = 2.9
	local kept = R.Step(go, s, 957.9)
	T.eq(kept.state, "go", "2.9 s: kept")
	s.openerHeld = 3
	local dropped, changed = R.Step(kept, s, 958)
	T.eq(dropped.state, "hold", "3 s: dropped, through the latch")
	T.eq(dropped.why, "opener-held")
	T.ok(changed)
	s.inTower = 2
	T.eq(R.Step(kept, s, 958).state, "chip", "a chip with heroes under the tower")
	-- A go that followed a cast is not dropped: its opener cast already. Its call names the caster's player id.
	local cast =
		{ name = "puck", pid = 7, spell = "puck_illusory_orb", reach = 300, limit = R.CastReach(1950), unit = {} }
	local castGo = R.Step(nil, spot955(R, { power = "for", opener = false, openerCast = cast }), 1029)
	T.eq(castGo.why, "opener-cast")
	T.eq(castGo.openerPid, 7, "the caster's player id (role=opener on its line)")
	local after = spot955(R, { power = "for", opener = false, openerHeld = 5 })
	T.eq(R.Step(castGo, after, 1031).state, "go", "a cast go is not held")
	local src = T.read("bots/lib/systems/team_board.lua")
	T.ok(src:find("s.openerHeld = OpenerHeld(rec.call, now)", 1, true) ~= nil, "the read passes it to Step")
end)

-- Night 12-23 fix, items 3 and 11: game 242 t=1029, the go after Puck's Orb at mid2. Bloodseeker and Techies fought
-- Windrunner from attack mode (duel-take t=1033, Windrunner dead t=1035) and printed `role=follower after=6.8-7.3` when
-- they came back to the defend Think; Puck, the caster, printed `role=follower after=7.9`.
T.test("team board: the caster and a bot fighting at the spot commit on the go's read (game 242 t=1029)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 1029 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_mid", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 300)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	at(ours[4], TOP_T2.x + 50, TOP_T2.y - 100)
	local puck, fighter = ours[2], ours[4]
	local orb = puck:GetAbilityByName("puck_illusory_orb")
	orb.GetLevel = function()
		return 1
	end
	orb.GetCooldown = function()
		return 13
	end
	orb.GetCooldownTimeRemaining = function()
		return 12.6
	end
	orb.GetCastRange = function()
		return 1950
	end
	-- ours[4] hits Windrunner from attack mode.
	fighter.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	fighter.GetAttackTarget = function()
		return theirs[1]
	end
	local enemies = { theirs[1], theirs[2], theirs[3] }
	local function stepFn() end
	T.ok(B.LaneStep(bot, LANE_MID, "mid", tower, enemies, { tier = 2 }, stepFn))
	T.ok(printedMatch("engage spot=mid2 state=go why=opener%-cast") ~= nil, "the go follows the Orb")
	local casterLine = printedMatch(shortName(puck) .. " lane%-initiate")
	T.ok(
		casterLine ~= nil and string.find(casterLine, "role=opener release=cast after=0.0", 1, true) ~= nil,
		tostring(casterLine)
	)
	local fightLine = printedMatch(shortName(fighter) .. " lane%-initiate")
	T.ok(fightLine ~= nil and string.find(fightLine, "release=fight after=0.0", 1, true) ~= nil, tostring(fightLine))
	T.eq(countMatch("commit%-error"), 0)
	-- Back in the defend Think later, neither prints a late line; the caster keeps the go without a refresh.
	Stub.time = 1029.3
	T.ok(B.LaneStep(puck, LANE_MID, "mid", tower, enemies, { tier = 2 }, stepFn))
	T.eq(countMatch(shortName(puck) .. " lane%-initiate"), 1, "one line for the caster")
	T.ok(B.GoHere(puck, "mid2", 1031.6), "committed")
end)

T.test("team board rules: a ready-check or go next to the bot holds a creep snipe (games 244, 286)", function()
	local R = rules()
	-- Game 244 t=1651: Windrunner, the named opener, 151 from the mid T2 spot as the call went go.
	T.ok(R.SnipeHeld("go", 1651, 1651.2, 151, 2), "the go")
	T.ok(R.SnipeHeld("ready-check", 1650, 1650.5, 862, 2), "the ready-check before it")
	T.ok(not R.SnipeHeld("hold", 1650, 1650.5, 151, 2), "a hold may farm")
	T.ok(not R.SnipeHeld("chip", 1650, 1650.5, 151, 2), "a chip may farm")
	T.ok(not R.SnipeHeld("go", 1648, 1651, 151, 2), "a go nobody refreshed for 3 s")
	T.ok(not R.SnipeHeld("go", 1651, 1651, R.PRESENT_RADIUS + 1, 2), "a bot past the spot's radius")
end)

T.test("team board: SnipeHeld reads the live go near the bot (game 286 t=1918)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_necrolyte", team = TEAM_RADIANT, time = 1918 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	at(bot, TOP_T2.x + 100, TOP_T2.y)
	local calls = B.Board(TEAM_RADIANT).calls
	calls.top2 =
		{ spot = "top2", loc = Vector(TOP_T2.x, TOP_T2.y, 0), readAt = 1918, call = { state = "go", goAt = 1918 } }
	T.eq(B.SnipeHeld(bot, 1918.5), "go")
	calls.top2.call.state = "hold"
	T.eq(B.SnipeHeld(bot, 1918.5), nil, "a hold")
	calls.top2.call.state = "ready-check"
	T.eq(B.SnipeHeld(bot, 1921), nil, "stale")
	at(bot, TOP_T2.x + 2000, TOP_T2.y)
	T.eq(B.SnipeHeld(bot, 1918.5), nil, "too far")
end)

-- Game 314 t=2994-2997 (item 3): the bot T2's go read at t=2994 (opener Techies, the followers 0.4-0.5 s later). Io
-- saw no enemy hero at the tower on its next think and took the lane rules' `wave-hold why=not-winning`; nobody
-- refreshed the call (the others fought from attack mode), so at t=2996 it read `go-miss why=stale committed=false` and
-- committed 3 s late (`release=cast waited=2.8`). Now an uncommitted bot takes the go's step with no hero in sight.
T.test("team board: a follower with no enemy hero in sight waits for the go and commits on time (game 314)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 955 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	castable(ours[1], "primal_beast_onslaught")
	castable(ours[2], "largo_catchy_lick")
	castable(ours[3], "bloodseeker_rupture")
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 600)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	local steps = {}
	local function stepFn(unit, _, step, why, order)
		steps[#steps + 1] = { unit = unit, step = step, why = why, order = order }
	end
	local info = { tier = 2 }
	-- No call yet: the lane rules decide.
	T.eq(B.GoStep(ours[2], LANE_TOP, "top", tower, info, stepFn), false, "no call: the lane rules")
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2], theirs[3] }, info, stepFn))
	T.ok(printedMatch("engage spot=top2 state=go") ~= nil, "the go")
	T.eq(B.GoStep(ours[1], LANE_TOP, "top", tower, info, stepFn), false, "the opener committed: the lane rules")
	-- 0.3 s later Largo sees no hero at the tower: he waits for the opener instead of the wave-hold.
	Stub.time = 955.3
	local n = #steps
	T.ok(B.GoStep(ours[2], LANE_TOP, "top", tower, info, stepFn), "the go's step")
	T.eq(steps[n + 1].step, "lane-hold")
	T.eq(steps[n + 1].why, "board-no-hero-wait")
	T.ok(printedMatch("go%-no%-hero spot=top2 state=wait role=follower release=wait") ~= nil, "the wait line")
	-- 1.1 s after the go, still no hero in sight: he commits on the timer, a follower within about a second.
	Stub.time = 956.1
	T.ok(B.GoStep(ours[2], LANE_TOP, "top", tower, info, stepFn))
	T.eq(steps[n + 2].step, "lane-defend", "no hero to hit: to the spot")
	T.eq(steps[n + 2].why, "board-no-hero")
	T.ok(
		printedMatch("lane%-initiate.-why=board role=follower release=timer after=1%.1 waited=0%.8") ~= nil,
		"the follower's line"
	)
	T.ok(printedMatch("go%-no%-hero spot=top2 state=commit role=follower release=timer") ~= nil, "the commit line")
	-- Committed: the next think with no hero is the lane rules' again (the creeps there, as before).
	T.eq(B.GoStep(ours[2], LANE_TOP, "top", tower, info, stepFn), false, "committed: the lane rules")
	-- Bloodseeker, not committed, 2.5 s after the go's last read: the go is stale, the lane rules decide.
	Stub.time = 957.6
	T.eq(B.GoStep(ours[3], LANE_TOP, "top", tower, info, stepFn), false, "stale: the lane rules")
	-- Another spot, a T3 and a human's order never take it.
	Stub.time = 955.5
	T.eq(B.GoStep(ours[3], LANE_TOP, "top", tower, { tier = 3 }, stepFn), false, "a T3")
	ours[3]._defendWhy = "order"
	T.eq(B.GoStep(ours[3], LANE_TOP, "top", tower, info, stepFn), false, "a defend order")
	ours[3]._defendWhy = nil
	T.eq(B.GoStep(ours[3], LANE_MID, "mid", tower, { tier = 1 }, stepFn), false, "no call at mid1")
end)

-- PR #514 items 3 and 60 (games 376-432): the followers read the go, then attack mode or team roam took them 0.5-1 s
-- later and they fought the heroes at the tower from there (casts, `help-core-keep`, `duel-take`), while no bot in the
-- defend Think read the call (`go-miss why=stale`). Their lane-initiate lines came 1.6-9.4 s after the go (game 410
-- t=3059-3061 Grimstroke and Centaur `help-core-keep target=undying`, `waited=1.6/1.7`; game 402 t=1188 three at 9.4).
T.test("team board rules: a go is watched in every mode for a follower or a bot that read it (PR #514)", function()
	local R = rules()
	T.ok(R.FightMode(BOT_MODE_ATTACK), "attack mode")
	T.ok(R.FightMode(BOT_MODE_TEAM_ROAM), "team roam (help-core, gank)")
	T.ok(not R.FightMode(BOT_MODE_RETREAT), "retreat is no fight")
	T.ok(not R.FightMode(BOT_MODE_DEFEND_TOWER_TOP), "the defend Think commits its own bots")
	T.ok(not R.FightMode(BOT_MODE_FARM), "farm")
	T.ok(R.GoWatch(3059, nil, true, nil, 3060), "a follower, 1 s after the go")
	T.ok(R.GoWatch(3059, nil, false, 3059, 3060), "a bot that read the go")
	T.ok(not R.GoWatch(3059, nil, false, nil, 3060), "neither: a later joiner is the defend Think's")
	T.ok(not R.GoWatch(3059, 3059, true, 3059, 3060), "committed already")
	T.ok(R.GoWatch(3059, 3000, true, nil, 3060), "committed to an older go only")
	T.ok(R.GoWatch(3059, nil, true, nil, 3059 + R.WATCH_GO_SECONDS), "the last second of the watch")
	T.ok(not R.GoWatch(3059, nil, true, nil, 3059.1 + R.WATCH_GO_SECONDS), "past it")
	T.ok(not R.GoWatch(nil, nil, true, nil, 3060), "no go")
	T.ok(not R.GoAway(3059, 3060.4, true), "1.4 s: not yet")
	T.ok(R.GoAway(3059, 3059 + R.GO_AWAY_AFTER, true), "at the bound")
	T.ok(not R.GoAway(3059, 3062, false), "only a follower")
end)

T.test("team board: a follower fighting at the tower from team roam commits at once (PR #514, game 410)", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 955 })
	local B = require(GetScriptDirectory() .. "/lib/systems/team_board")
	B.Reset()
	local tower = towerUnit("npc_dota_goodguys_tower2_top", TOP_T2)
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	castable(ours[1], "primal_beast_onslaught")
	castable(ours[2], "largo_catchy_lick")
	castable(ours[3], "bloodseeker_rupture")
	for i = 1, 3 do
		at(ours[i], TOP_T2.x - 100 * i, TOP_T2.y - 600)
		at(theirs[i], TOP_T2.x + 100 * i, TOP_T2.y + 300)
	end
	-- No go: nothing is watched.
	B.WatchGo(ours[2], 955)
	T.eq(countMatch("lane%-initiate"), 0, "no go yet")
	local function stepFn() end
	T.ok(B.LaneStep(bot, LANE_TOP, "top", tower, { theirs[1], theirs[2], theirs[3] }, { tier = 2 }, stepFn))
	T.ok(printedMatch("engage spot=top2 state=go") ~= nil, "the go")
	-- 0.5 s later team roam has Largo on a hero at the tower (help-core): he is in the go, with no read of the call.
	ours[2].GetActiveMode = function()
		return BOT_MODE_TEAM_ROAM
	end
	ours[2].GetAttackTarget = function()
		return theirs[1]
	end
	B.WatchGo(ours[2], 955.5)
	local line = printedMatch(shortName(ours[2]) .. " lane%-initiate")
	T.ok(
		line ~= nil
			and string.find(
					line,
					"lane=top tier=2 why=board role=follower release=mode-fight after=0.5 waited=0.0",
					1,
					true
				)
				~= nil,
		tostring(line)
	)
	T.ok(B.GoHere(ours[2], "top2", 957.6), "committed: he keeps the go without a refresh")
	B.WatchGo(ours[2], 955.6)
	T.eq(countMatch(shortName(ours[2]) .. " lane%-initiate"), 1, "one line per go")
	-- Bloodseeker farms elsewhere: from 1.5 s after the go his go-away line says where he is, once.
	ours[3].GetActiveMode = function()
		return BOT_MODE_FARM
	end
	B.WatchGo(ours[3], 956.4)
	T.eq(countMatch("go%-away"), 0, "1.4 s: not yet")
	B.WatchGo(ours[3], 956.6)
	B.WatchGo(ours[3], 956.8)
	-- mode= is RoamStats.ModeName's ("farm" in the game; the stub's BOT_MODE_* globals are not in pairs(_G), so a number).
	T.eq(countMatch(shortName(ours[3]) .. " go%-away spot=top2 role=follower mode=%S+ go_age=1%.6 seen=false"), 1)
	-- In retreat, hitting a hero at the tower is no commit.
	ours[3].GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	ours[3].GetAttackTarget = function()
		return theirs[2]
	end
	B.WatchGo(ours[3], 957)
	T.eq(countMatch(shortName(ours[3]) .. " lane%-initiate"), 0, "retreat")
	-- Back in attack mode on that hero: he commits.
	ours[3].GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	B.WatchGo(ours[3], 957.2)
	T.ok(printedMatch(shortName(ours[3]) .. " lane%-initiate.-role=follower release=mode%-fight after=2%.2") ~= nil)
	-- The hook: every tick in ItemUsageThink, before its gates.
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(src:find("pcall(Usage.WatchBoardGo)", 1, true) ~= nil, "called from ItemUsageThink")
end)
