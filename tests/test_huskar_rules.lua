-- Huskar stays or leaves on absolute HP (#410, game 126): bots/lib/systems/huskar_rules.lua (pure), the wrap around
-- the retreat desire in bots/lib/systems/huskar_fight.lua on the stub, and Fu.GetMP for a hero without a mana pool.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/huskar_rules")
end

-- An enemy hero on him: 400 away with a 600 reach, both at 300 move speed.
local function laner(dps, onUs)
	return { dps = dps, dist = 400, reach = 600, moveSpeed = 300, onUs = onUs ~= false }
end

T.test("huskar_rules: seconds in an enemy's reach while walking out", function()
	local R = rules()
	T.eq(R.RunSeconds(900, 550, 300, 300, nil), 0, "outside its reach")
	-- 550 + 150 - 400 = 300 to walk, gaining 300 - 0.6 * 300 = 120 a second
	T.near(R.RunSeconds(400, 550, 300, 300, nil), 2.5, 1e-9, "a ranged hero at his own range")
	-- slowed to 100: the gain is the 30 minimum, 10 s, capped
	T.eq(R.RunSeconds(400, 550, 300, 100, nil), R.RUN_CAP, "slowed: the cap")
	T.near(R.RunSeconds(400, 550, 300, 300, 1.0), 1.0, 1e-9, "his own tower is nearer than the walk out")
	T.eq(R.RunSeconds(400, 550, 300, 300, 0), 0, "under his own tower")
end)

T.test("huskar_rules: the lane reads of game 126 (t=414): trade against one, leave near 60% against two", function()
	local R = rules()
	-- One laner, 75 damage a second: 350 / 120 s in reach, runDmg 218.75 - 5 * 2.9167 = 204.17, floor 306.25
	local read = R.FightRead({
		health = 640,
		maxHealth = 790,
		regen = 5,
		moveSpeed = 300,
		laning = true,
		enemies = { laner(75) },
		toKill = 19.5,
	})
	T.eq(read.verdict, "trade", "one laner at 81%")
	T.near(read.runDmg, 204.1666667, 1e-4, "runDmg")
	T.near(read.floor, 306.25, 1e-4, "floor")
	T.near(read.toDie, 640 / 70, 1e-6, "toDie on the net damage")
	-- Two laners: runDmg 437.5 - 14.58 = 422.92, floor 634.375
	local function two(health, laning, maxHealth)
		return R.FightRead({
			health = health,
			maxHealth = maxHealth or 790,
			regen = 5,
			moveSpeed = 300,
			laning = laning,
			enemies = { laner(75), laner(75) },
			toKill = 19.5,
		})
	end
	read = two(640, true)
	T.eq(read.verdict, "trade", "two laners at 81%: above the floor")
	T.near(read.floor, 634.375, 1e-4, "floor against two")
	read = two(500, true)
	T.eq(read.verdict, "leave", "63%: under the floor")
	T.eq(read.why, "floor", "why at 63%")
	read = two(470, true)
	T.eq(read.verdict, "leave", "59.5% with two on him in the laning stage")
	T.eq(read.why, "early-two", "why at 59.5%")
	read = two(400, true)
	T.eq(read.verdict, "stand", "400 HP is under the 423 the walk out costs")
	T.eq(read.why, "no-exit", "why at 400 HP")
	-- The 60% line is a laning-stage trial: later only the absolute floor decides.
	T.eq(two(1500, true, 3000).why, "early-two", "50% of 3000 in the laning stage")
	T.eq(two(1500, false, 3000).verdict, "trade", "50% of 3000 after the laning stage")
	-- One of the two is not on him: he is not counted.
	read = R.FightRead({
		health = 470,
		maxHealth = 790,
		regen = 5,
		moveSpeed = 300,
		laning = true,
		enemies = { laner(75), laner(75, false) },
	})
	T.eq(read.verdict, "trade", "59.5% with one on him")
	T.eq(read.onUs, 1, "onUs")
end)

T.test("huskar_rules: the laning-stage floor and his own tower", function()
	local R = rules()
	local function one(health, laning)
		return R.FightRead({
			health = health,
			maxHealth = 790,
			regen = 5,
			moveSpeed = 300,
			laning = laning,
			enemies = { laner(75) },
			safetySecs = 1.0,
		})
	end
	-- 1 s to his tower: runDmg 75 - 5 = 70, floor max(105, 112.5, 250)
	T.near(one(300, true).runDmg, 70, 1e-9, "runDmg capped by the walk to the tower")
	T.eq(one(300, true).verdict, "trade", "300 HP, lane floor 250")
	T.eq(one(240, true).verdict, "leave", "240 HP is under the lane floor")
	T.eq(one(240, false).verdict, "trade", "no lane floor later: 240 > 112.5")
	T.eq(one(60, true).verdict, "stand", "60 HP is under the 70 the walk costs")
end)

T.test("huskar_rules: measured loss, a slow enemy, Break, a kill, a tower", function()
	local R = rules()
	-- Game 126 t=1283: 44% of about 1300 HP, losing 0.56 of his max HP in one second.
	local read = R.FightRead({
		health = 572,
		maxHealth = 1300,
		regen = 32,
		moveSpeed = 300,
		enemies = {
			{ dps = 70, dist = 300, reach = 550, moveSpeed = 300, onUs = true },
			{ dps = 70, dist = 300, reach = 550, moveSpeed = 300, onUs = true },
		},
		measuredLoss = 730,
	})
	T.eq(read.verdict, "stand", "t=1283: he cannot get out")
	T.near(read.net, 730, 1e-9, "the measured loss is the net damage")
	T.near(read.runDmg, 730 * 400 / 120, 1e-6, "runDmg on the measured loss")
	-- 30% of 3000 against one slower melee hero: a percentage rule left, the floor does not.
	read = R.FightRead({
		health = 900,
		maxHealth = 3000,
		regen = 40,
		moveSpeed = 320,
		enemies = { { dps = 120, dist = 150, reach = 150, moveSpeed = 280, onUs = true } },
		toKill = 12,
	})
	T.eq(read.verdict, "trade", "900 HP against one melee hero")
	T.near(read.floor, 180, 1e-9, "floor: 1.5 s of 120")
	-- Break: Berserker's Blood is off, the shared rules decide.
	read = R.FightRead({ health = 300, maxHealth = 1300, moveSpeed = 300, broken = true, enemies = { laner(100) } })
	T.eq(read.verdict, "generic", "broken")
	-- A kill well before his death stays, even under the walk-out damage (slowed: 4 s of 100).
	read = R.FightRead({ health = 300, maxHealth = 1300, moveSpeed = 100, enemies = { laner(100) }, toKill = 2 })
	T.eq(read.verdict, "kill", "toKill 2 against toDie 3")
	read = R.FightRead({ health = 300, maxHealth = 1300, moveSpeed = 100, enemies = { laner(100) }, toKill = 2.5 })
	T.eq(read.verdict, "stand", "toKill 2.5 is over 0.75 x toDie 3")
	-- Nobody on him.
	T.eq(
		R.FightRead({ health = 300, maxHealth = 1300, enemies = { laner(500, false) } }).verdict,
		"clear",
		"not on him"
	)
	T.eq(R.FightRead({ health = 300, maxHealth = 1300 }).verdict, "clear", "no enemy")
	-- A tower that shoots him counts.
	read = R.FightRead({ health = 1000, maxHealth = 1300, moveSpeed = 300, towerDps = 100, towerSecs = 2 })
	T.eq(read.verdict, "trade", "a tower alone at 1000 HP")
	T.near(read.dps, 100, 1e-9, "tower dps")
	T.near(read.floor, 300, 1e-9, "floor: 1.5 x the 200 the walk out costs")
end)

T.test("huskar_rules: a leave is kept until he is healthy, alone or 8 s in; a stand for 2 s", function()
	local R = rules()
	local function leaveState()
		local state = {}
		local verdict, why = R.Settle(state, 10, { verdict = "leave", why = "floor", floor = 300, health = 280 }, 2)
		T.eq(verdict, "leave", "the leave read")
		T.eq(why, "floor", "its why")
		return state
	end
	local function trade(health)
		return { verdict = "trade", why = "above-floor", floor = 100, health = health }
	end
	local verdict, why = R.Settle(leaveState(), 11, trade(320), 2)
	T.eq(verdict, "leave", "1 s after the leave read")
	T.eq(why, "held", "kept")
	T.eq(R.Settle(leaveState(), 13, trade(500), 2), "leave", "3 s in, HP under twice the leave's floor")
	T.eq(R.Settle(leaveState(), 13, trade(700), 2), "trade", "3 s in, HP over twice the leave's floor")
	T.eq(R.Settle(leaveState(), 11, trade(320), 0), "trade", "no enemy hero near")
	T.eq(R.Settle(leaveState(), 19, trade(500), 2), "trade", "9 s after the leave began")
	-- A new leave read keeps the largest floor.
	local state = leaveState()
	R.Settle(state, 11, { verdict = "leave", why = "floor", floor = 450, health = 280 }, 2)
	T.eq(state.leave.floor, 450, "the larger floor")
	T.eq(state.leave.start, 10, "the first start")
	-- Stand.
	local function standState()
		local standing = {}
		T.eq(
			R.Settle(standing, 20, { verdict = "stand", why = "no-exit", floor = 900, health = 200 }, 2),
			"stand",
			"stand"
		)
		return standing
	end
	local leave = { verdict = "leave", why = "floor", floor = 300, health = 280 }
	verdict, why = R.Settle(standState(), 21, leave, 2)
	T.eq(verdict, "stand", "a stand is not turned around 1 s later")
	T.eq(why, "held", "kept")
	T.eq(R.Settle(standState(), 22.5, leave, 2), "leave", "2.5 s later the leave read counts")
	T.eq(R.Settle(standState(), 21, { verdict = "clear", why = "nobody", health = 200 }, 0), "clear", "nobody left")
	T.eq(R.Settle(standState(), 21, { verdict = "kill", why = "wins", health = 200 }, 1), "kill", "a kill read")
	state = standState()
	T.eq(R.Settle(state, 21, { verdict = "generic", why = "break", health = 200 }, 1), "generic", "Break")
	T.eq(state.standAt, nil, "Break ends the stand")
	-- The last will starts a stand from outside the read.
	state = {}
	R.Stand(state, 30, "last-will")
	verdict, why = R.Settle(state, 30.5, leave, 2)
	T.eq(verdict, "stand", "the last will's stand")
	T.eq(why, "last-will", "its why")
	T.eq(R.Settle(state, 33, leave, 2), "leave", "3 s later the read decides again")
	T.eq(state.standWhy, nil, "the why is gone with the stand")
end)

T.test("huskar_rules: which retreat rules the read overrules", function()
	local R = rules()
	local desire, rule = R.RetreatDesire("leave", 533, 0.3, 0.5)
	T.eq(desire, R.LEAVE_DESIRE, "a leave is 0.98")
	T.eq(rule, nil, "no rule skipped")
	T.eq(R.RetreatDesire("leave", 383, 1.1, 0.5), 1.1, "a higher desire stays")
	for tag, name in pairs({
		[144] = "over-evasive",
		[201] = "hard-retreat",
		[202] = "hard-retreat",
		[340] = "creep-low",
	}) do
		desire, rule = R.RetreatDesire("stand", tag, 0.98, 0.3)
		T.eq(desire, 0, "stand: tag " .. tag)
		T.eq(rule, name, "stand: rule of tag " .. tag)
	end
	T.eq(R.RetreatDesire("stand", 201, 0.98, 0.9), 0, "stand: the healthy hard retreat too")
	T.eq(R.RetreatDesire("stand", 383, 1.1, 0.3), 1.1, "stand: the enemy-base run rule is no HP rule")
	T.eq(R.RetreatDesire("stand", 145, 1.25, 0.3), 1.25, "stand: the tower escape is no HP rule")
	desire, rule = R.RetreatDesire("stand", 142, 0.96, 0.3)
	T.eq(desire, 0, "stand: a desire lifted over 'none'")
	T.eq(rule, "hold", "its name")
	T.eq(R.RetreatDesire("trade", 201, 0.98, 0.45), 0, "trade: the under-60% hard retreat")
	T.eq(R.RetreatDesire("trade", 201, 0.98, 0.7), 0.98, "trade: the healthy hard retreat stays")
	desire, rule = R.RetreatDesire("trade", 350, 0.75, 0.3)
	T.eq(desire, 0, "trade: the fountain line")
	T.eq(rule, "fountain-low", "its name")
	T.eq(R.RetreatDesire("kill", 533, 0.6, 0.3), 0, "kill: the HP formula")
	desire, rule = R.RetreatDesire("trade", 369, 0.75, 0.45)
	T.eq(desire, 0, "trade: the creep-aggro run (the creeps are in the read)")
	T.eq(rule, "creep-aggro", "its name")
	T.eq(R.RetreatDesire("trade", 184, 0.9, 0.45), 0.9, "trade: the summons rule is no HP rule")
	T.eq(R.RetreatDesire("clear", 201, 0.98, 0.3), 0.98, "clear: no opinion")
	T.eq(R.RetreatDesire("generic", 144, 1.25, 0.3), 1.25, "Break: the shared rules")
	T.eq(R.RetreatDesire("stand", 201, 0, 0.3), 0, "no desire, nothing skipped")
end)

T.test("huskar_rules: HP-cost gates (Inner Fire, Life Break)", function()
	local R = rules()
	T.eq(R.CostGate({ verdict = "stand", health = 200, cost = 150 }), true, "stand: the cost does not kill him")
	T.eq(R.CostGate({ verdict = "stand", health = 150, cost = 150 }), false, "the cost would kill him")
	T.eq(R.CostGate({ verdict = "leave", health = 500, cost = 100, runDmg = 350 }), true, "leave: outlives the walk")
	local ok, why = R.CostGate({ verdict = "leave", health = 500, cost = 100, runDmg = 420 })
	T.eq(ok, false, "leave: the cost is the walk out")
	T.eq(why, "run", "why")
	ok, why = R.CostGate({ verdict = "trade", health = 500, cost = 100, floor = 450 })
	T.eq(ok, false, "trade: 400 after the cost is under the 450 floor")
	T.eq(why, "floor", "why")
	T.eq(R.CostGate({ verdict = "trade", health = 500, cost = 100, floor = 300 }), true, "trade: above the floor")
	T.eq(R.CostGate({ verdict = "clear", health = 500, cost = 100, floor = 0 }), true, "nobody near")
	T.eq(R.SpamGate(1000, 1000, 150), true, "85% left")
	T.eq(R.SpamGate(500, 1000, 150), false, "35% left")
	T.near(R.LifeBreakShare(0.38, 1), 0.38, 1e-9, "the special value")
	T.near(R.LifeBreakShare(0, 2), 0.38, 1e-9, "level 2 from the table")
	T.near(R.LifeBreakShare(nil, 3), 0.44, 1e-9, "level 3 from the table")
	T.near(R.LifeBreakShare(38, 1), 0.32, 1e-9, "a percent value is not a share")
	T.near(R.LifeBreakShare(nil, 9), 0.44, 1e-9, "level clamp")
	-- Game 126 t=1419: about 1300 HP, 32% cost, three enemy heroes at the target shared with one ally.
	local floor, hpAfter
	ok, why, floor, hpAfter =
		R.EntryGate({ verdict = "trade", health = 1300, cost = 416, entryDps = 350, regen = 40, toKill = 6 })
	T.eq(ok, false, "t=1419: no Life Break")
	T.eq(why, "floor", "why")
	T.near(floor, 1162.5, 1e-9, "floor at the target")
	T.near(hpAfter, 884, 1e-9, "HP after the cost")
	T.eq(
		R.EntryGate({ health = 2500, cost = 1100, entryDps = 250, regen = 50, toKill = 6 }),
		true,
		"a shared late fight"
	)
	ok, why = R.EntryGate({ verdict = "stand", health = 300, cost = 96, entryDps = 400, toKill = 2 })
	T.eq(ok, true, "a kill goes, in a stand too")
	T.eq(why, "kill", "why")
	ok, why = R.EntryGate({ verdict = "stand", health = 3000, cost = 96, entryDps = 10, toKill = 5 })
	T.eq(ok, false, "stand: only a kill")
	T.eq(why, "stand-no-kill", "why")
	ok, why = R.EntryGate({ verdict = "leave", health = 3000, cost = 96, entryDps = 10, toKill = 5 })
	T.eq(ok, false, "leaving: no jump back in")
	T.eq(why, "leaving", "why")
	T.eq(R.EntryGate({ health = 700, cost = 224, entryDps = 0, laning = true }), true, "lane, nobody there: 476 > 250")
	T.eq(R.EntryGate({ health = 350, cost = 112, entryDps = 0, laning = true }), false, "lane: 238 is under 250")
	T.eq(
		R.StandTarget({ { toKill = 5, dist = 300 }, { toKill = 2, dist = 900 }, { toKill = 3, dist = 500 } }, 400),
		3,
		"the fastest kill within range + 150"
	)
	T.eq(R.StandTarget({ { toKill = 2, dist = 900 } }, 400), nil, "no chase")
end)

T.test("huskar_rules: enemy lane creeps on him count (live game df7ed7d t=301-309)", function()
	local R = rules()
	-- Level 3, about 760 max HP, three lane creeps on him (54 damage a second), no creep of ours near.
	local function read(health, sniperOn, measuredLoss)
		return R.FightRead({
			health = health,
			maxHealth = 760,
			regen = 8,
			moveSpeed = 295,
			laning = true,
			enemies = { { dps = 44, dist = 381, reach = 550, moveSpeed = 290, onUs = sniperOn } },
			creepDps = 54,
			creeps = 3,
			measuredLoss = measuredLoss,
			toKill = 18.2,
		})
	end
	-- t=301, 48%: the creeps alone. 2 s of them is 108, minus 16 regen; the lane floor decides.
	local creepsOnly = read(365, false)
	T.eq(creepsOnly.verdict, "trade", "t=301: creeps alone at 48% are no reason to run")
	T.eq(creepsOnly.creeps, 3, "creeps")
	T.near(creepsOnly.dps, 54, 1e-9, "the creeps are the dps")
	T.near(creepsOnly.runDmg, 92, 1e-9, "runDmg from the creeps")
	T.near(creepsOnly.floor, 250, 1e-9, "the lane floor")
	T.eq(R.HitsBack(creepsOnly.verdict, 3, 0), true, "he hits back: no creep of ours near")
	T.eq(R.HitsBack(creepsOnly.verdict, 3, 2), false, "with a wave of ours he lanes as before")
	T.eq(R.HitsBack("trade", 0, 0), false, "no creep on him: no order of his own")
	T.eq(R.HitsBack("stand", 0, 4), true, "a stand always hits")
	T.eq(R.HitsBack("leave", 3, 0), false, "a leave walks")
	T.eq(R.HitsBack("clear", 3, 0), false, "clear")
	-- t=304-305, 45% and 43%: Sniper on him too. 319 units of his reach to leave at a gain of 121 a second.
	local both = read(342, true)
	T.eq(both.verdict, "trade", "t=304: above the floor")
	T.near(both.dps, 98, 1e-9, "Sniper plus the creeps")
	T.near(both.runSecs, 319 / 121, 1e-9, "seconds in Sniper's reach")
	-- runDmg: Sniper's 44 for those seconds, the creeps' 54 for 2 s, minus 8 regen a second
	T.near(both.runDmg, 36 * 319 / 121 + 108, 1e-6, "runDmg")
	T.near(both.floor, 1.5 * (36 * 319 / 121 + 108), 1e-6, "floor")
	T.eq(read(327, true).verdict, "trade", "t=305: 43% is still above the floor")
	T.eq(read(300, true).verdict, "leave", "300 HP is under it: the leave he never got")
	-- t=306: 43% to 25% in a second (the log's rate=123). The walk out costs more than he has left: he stands.
	local dying = read(190, true, 123)
	T.eq(dying.verdict, "stand", "t=306: no way out, he fights")
	T.near(dying.runDmg, 123 * 319 / 121, 1e-6, "runDmg on the measured loss")
	-- Creeps alone under the floor: a leave, not "clear".
	T.eq(read(200, false).verdict, "leave", "creeps alone, under the lane floor")
	-- Under his own tower the creeps cost nothing more.
	local safe =
		R.FightRead({ health = 365, maxHealth = 760, laning = true, creepDps = 54, creeps = 3, safetySecs = 0 })
	T.near(safe.runDmg, 0, 1e-9, "at his tower")
end)

T.test("huskar_rules: his own HP costs are not enemy damage", function()
	local R = rules()
	-- Life Break from 1300 HP at t=0.4: 416 HP at once, then 14 HP of real damage.
	local samples
	for _, sample in ipairs({ { 0, 1300 }, { 0.25, 1300 }, { 0.5, 884 }, { 0.75, 880 }, { 1.0, 870 } }) do
		samples = R.HpSample(samples, sample[1], sample[2])
	end
	local costs = R.CostNote(nil, 0.4, 416)
	T.near(R.LossRate(samples, 1.0, 870), 430, 1e-9, "without the cost it reads as a burst")
	T.near(R.LossRate(samples, 1.0, 870, costs), 14, 1e-9, "with it: the real loss")
	local function after(measuredLoss)
		return R.FightRead({
			health = 870,
			maxHealth = 1300,
			regen = 30,
			moveSpeed = 300,
			enemies = { { dps = 80, dist = 300, reach = 550, moveSpeed = 300, onUs = true } },
			measuredLoss = measuredLoss,
		})
	end
	T.eq(after(430).verdict, "stand", "the bug: his own Life Break read as a burst he cannot walk out of")
	T.eq(after(14).verdict, "trade", "after Life Break he stays in the fight he jumped into")
	-- A cost before the first sample is not taken out; old costs are dropped.
	T.near(R.LossRate(samples, 1.0, 870, { { t = -1, hp = 400 } }), 430, 1e-9, "a cost before the samples")
	costs = R.CostNote(costs, 1.0, 100)
	T.eq(#costs, 2, "two costs")
	costs = R.CostNote(costs, 2.5, nil)
	T.eq(#costs, 1, "the cost of t=0.4 is older than the window")
	T.eq(#R.CostNote(costs, 0.5, nil), 0, "the clock went back")
	T.eq(R.LossRate(samples, 1.0, 870, { { t = 0.5, hp = 2000 } }), 0, "never negative")
	-- Life Break pays at the end of the leap: cast at t=0, the 416 HP gone at t=0.5, then 10 HP a second of damage.
	-- The cost is noted on the think his HP drops, so no read up to 2.4 s later takes it for damage.
	local pending = { at = 0, share = 0.32 }
	local prev = 1300
	local noted = nil
	samples, costs = nil, nil
	for step = 0, 24 do
		local t = step * 0.1
		local hp = step < 5 and 1300 or 884 - (step - 5)
		samples = R.HpSample(samples, t, hp)
		local landed, awaited = R.LandedCost(pending, t, prev, hp)
		if landed ~= nil then
			costs = R.CostNote(costs, t, landed)
			noted = t
		end
		if not awaited then
			pending = nil
		end
		costs = R.CostNote(costs, t, nil)
		prev = hp
		if step >= 8 then
			local loss = R.LossRate(samples, t, hp, costs)
			T.ok(
				loss ~= nil and loss <= 15,
				"t=" .. t .. ": the late cost is not damage (loss " .. tostring(loss) .. ")"
			)
		end
	end
	T.near(noted, 0.5, 1e-9, "noted when it landed")
	T.eq(pending, nil, "no longer awaited")
	-- A cost that never lands is dropped after COST_WAIT.
	local landed, awaited = R.LandedCost({ at = 0, share = 0.32 }, 1, 1300, 1290)
	T.eq(landed, nil, "a small loss is not the cost")
	T.eq(awaited, true, "still awaited after 1 s")
	landed, awaited = R.LandedCost({ at = 0, share = 0.32 }, 3.5, 1300, 1290)
	T.eq(awaited, false, "given up after 3 s")
	T.eq(R.LandedCost(nil, 1, 1300, 800), nil, "nothing pending")
end)

T.test("huskar_rules: the measured HP loss", function()
	local R = rules()
	local samples
	local function hpAt(t)
		return 1000 - 500 * t
	end
	for _, t in ipairs({ 0, 0.25, 0.5 }) do
		samples = R.HpSample(samples, t, hpAt(t))
	end
	T.eq(R.LossRate(samples, 0.5, hpAt(0.5)), nil, "0.5 s of samples is too short")
	for _, t in ipairs({ 0.75, 1.0 }) do
		samples = R.HpSample(samples, t, hpAt(t))
	end
	T.near(R.LossRate(samples, 1.0, hpAt(1.0)), 500, 1e-9, "500 HP a second")
	samples = R.HpSample(samples, 1.1, 450)
	T.eq(#samples, 5, "no sample 0.1 s after the last")
	for _, t in ipairs({ 1.25, 1.5, 1.75, 2.0, 2.25, 2.5, 2.75, 3.0 }) do
		samples = R.HpSample(samples, t, 400)
	end
	T.near(samples[1].t, 1.0, 1e-9, "samples older than 2 s are dropped")
	T.near(R.LossRate(samples, 3.0, 400), 50, 1e-9, "500 at t=1 to 400 at t=3")
	T.eq(R.LossRate(samples, 3.0, 900), 0, "a gain is no loss")
	samples = R.HpSample(samples, 0.5, 800)
	T.eq(#samples, 1, "the clock went back: start over")
	T.eq(R.LossRate(nil, 1, 500), nil, "no samples")
end)

T.test("huskar_fight: the wrap around the retreat desire (stand, leave, healthy hard retreat, other heroes)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 700 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = bot._loc
	enemy.GetAttackTarget = function()
		return bot
	end
	enemy.GetAttackRange = function()
		return 550
	end
	-- 900 over the engine's 3 s estimate: 300 a second, for the 4 s cap ((550 + 150) / 120 s): runDmg 1200.
	local estimate = 900
	enemy.GetEstimatedDamageToTarget = function()
		return estimate
	end
	bot.GetEstimatedDamageToTarget = function()
		return 30
	end
	local inner = 0.98
	local wrapped = Fight.WrapRetreat(function()
		return inner
	end)
	bot._hp = 300
	bot._retreatLineNow = 201
	T.eq(wrapped(), 0, "stand: the hard retreat gives no retreat")
	T.eq(bot._huskarReadErr, nil, "the read ran without an error")
	T.eq(bot._huskarRead.verdict, "stand", "verdict at 300 HP against 300 a second")
	bot._retreatLineNow = 383
	inner = 1.1
	T.eq(wrapped(), 1.1, "stand: the enemy-base run rule stays")
	-- 100 a second: runDmg 400, floor 600. 500 HP is a leave once the stand's 2 s are over.
	Stub.time = 703
	estimate = 300
	bot._hp = 500
	bot._retreatLineNow = 533
	inner = 0.3
	T.eq(wrapped(), 0.98, "leave: lifted to 0.98")
	T.eq(bot._huskarRead.verdict, "leave", "verdict at 500 HP against 100 a second")
	-- Full HP 9 s after the leave began: a trade. The healthy hard retreat stays, over-evasive does not.
	Stub.time = 712
	bot._hp = 1000
	bot._retreatLineNow = 201
	inner = 0.98
	T.eq(wrapped(), 0.98, "trade at full HP: the healthy hard retreat stays")
	T.eq(bot._huskarRead.verdict, "trade", "verdict at 1000 HP")
	bot._retreatLineNow = 144
	inner = 1.25
	T.eq(wrapped(), 0, "trade: over-evasive gives no retreat")
	T.eq(Fight.Stays(bot), true, "Stays")
	T.eq(bot._huskarReadErr, nil, "no read error at the end")
	-- Another hero passes through.
	local lich = Stub.reset({ hero = "npc_dota_hero_lich", time = 700 })
	Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	lich._retreatLineNow = 201
	T.eq(
		Fight.WrapRetreat(function()
			return 0.98
		end)(),
		0.98,
		"not Huskar: unchanged"
	)
	T.eq(Fight.Read(lich), nil, "no read for another hero")
end)

T.test("math_helper: a hero without a mana pool never lacks mana (#410)", function()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local bot = GetBot()
	bot._hp, bot._maxHp = 200, 1000
	bot._mana, bot._maxMana = 0, 0
	T.eq(Fu.HasNoManaPool(bot), true, "HasNoManaPool")
	T.eq(Fu.GetMP(bot), 1, "GetMP is not his HP share any more")
	T.eq(Fu.GetManaAfter(100), 1, "GetManaAfter")
	T.eq(Fu.IsAllowedToSpam(bot, 100), true, "IsAllowedToSpam: mana does not limit him")
	-- Huskar's pool is 0 whatever the engine says (global_overrides.lua pins his GetMana / GetMaxMana to 0).
	bot._mana, bot._maxMana = 300, 500
	T.eq(Fu.HasNoManaPool(bot), true, "Huskar: pinned to no pool")
	local ally = GetTeamMember(2)
	ally._mana, ally._maxMana = 300, 500
	T.eq(Fu.HasNoManaPool(ally), false, "a hero with a pool")
	T.near(Fu.GetMP(ally), 0.6, 1e-9, "GetMP with a pool")
	ally._mana, ally._maxMana = 0, 0
	Stub.time = Stub.time + 1
	T.eq(Fu.GetMP(ally), 1, "any unit without a pool, not Huskar by name")
end)

T.test("huskar_fight: he hits the creeps back, the last will is a stand", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 300 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	bot._hp = 600
	bot.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	local function creepAt(team)
		local creep = Stub.newUnit({ name = "npc_dota_creep_lane", team = team, loc = bot._loc, maxHp = 550 })
		creep.GetAttackDamage = function()
			return 20
		end
		return creep
	end
	local creep = creepAt(GetOpposingTeam())
	creep.GetAttackTarget = function()
		return bot
	end
	local ours = {}
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and { creep } or ours
	end
	local ordered = nil
	bot.Action_AttackUnit = function(_, unit)
		ordered = unit
	end
	bot.Action_UseAbilityOnEntity = function(_, _, unit)
		ordered = unit
	end
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	T.eq(Fight.HitBack(bot), true, "a trade with a creep on him and no creep of ours: he hits back")
	T.eq(bot._huskarReadErr, nil, "the read ran without an error")
	T.eq(bot._huskarRead.verdict, "trade", "verdict")
	T.eq(bot._huskarRead.creeps, 1, "creeps in the read")
	T.eq(ordered, creep, "the order is on the creep")
	T.ok(printed("huskar hit-back verdict=trade target=creep_lane kind=creep"), "the hit-back line")
	T.ok(printed("huskar fight-read verdict=trade"), "the fight-read line")
	T.ok(printed("creeps=1 allyCreeps=0"), "creeps= in the fight-read line")
	-- A retreat that is already running (a tower escape, the enemy-base run) is not stopped by the order.
	Stub.time = 300.5
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	ordered = nil
	T.eq(Fight.HitBack(bot), false, "in retreat mode a trade gives no order")
	T.eq(ordered, nil, "no order while retreating")
	bot.GetActiveMode = nil
	-- A wave of ours is there: the laning mode keeps the frame.
	Stub.time = 301
	ours = { creepAt(GetTeam()) }
	ordered = nil
	T.eq(Fight.HitBack(bot), false, "with a creep of ours near: no order of his own")
	T.eq(ordered, nil, "no order")
	-- The last will: a stand, also with a wave of ours.
	Stub.time = 302
	T.eq(Fight.LastWill(bot, { ttd = 0.9 }), true, "the last will starts a stand")
	T.eq(bot._huskarRead.verdict, "stand", "this frame's read is a stand")
	T.ok(printed("[SHy-CORNERED] t=302 huskar last-will-stand ttd=0.90"), "the last-will-stand line")
	T.eq(Fight.HitBack(bot), true, "he hits back in the stand")
	T.eq(ordered, creep, "the creep that hits him")
	Stub.time = 303
	T.eq(Fight.Read(bot).verdict, "stand", "kept the next second")
	T.eq(Fight.Read(bot).why, "last-will", "its why")
	Stub.time = 306
	T.eq(Fight.Read(bot).verdict, "trade", "over after the hold")
	T.ok(printed("huskar fight-read-result verdict=stand"), "the stand's result line")
	T.eq(bot._huskarReadErr, nil, "no read error at the end")
	-- Under Break his passive is off: no stand, and a line of its own (the shared rules run him).
	Stub.time = 310
	bot.HasModifier = function(_, name)
		return name == "modifier_viper_viper_strike_slow"
	end
	T.eq(Fight.LastWill(bot, { ttd = 0.9 }), true, "under Break the last will is still his own line")
	T.eq(bot._huskarRead.verdict, "generic", "no stand under Break")
	T.ok(printed("huskar last-will-skip why=break"), "the last-will-skip line")
	T.eq(Fight.HitBack(bot), false, "no hit-back order under Break")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	-- A broken hook prints once and gives its fallback.
	bot.GetUnitName = function()
		error("boom")
	end
	T.eq(Fight.HitBack(bot), false, "a broken hit-back gives no order")
	T.eq(Fight.LifeBreakGate(bot, nil, nil), true, "a broken Life Break gate does not hold the cast")
	T.ok(printed("huskar hit-back error="), "the hook error line")
	-- Another hero: no stand, no order.
	local lich = Stub.reset({ hero = "npc_dota_hero_lich", time = 300 })
	Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	T.eq(Fight.LastWill(lich, { ttd = 0.9 }), false, "another hero: no stand")
	T.eq(Fight.HitBack(lich), false, "another hero: no hit-back")
end)
