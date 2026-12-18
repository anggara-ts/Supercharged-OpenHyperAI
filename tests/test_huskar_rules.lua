-- Huskar stays or leaves on absolute HP (#410, game 126): bots/lib/systems/huskar_rules.lua (pure), the wrap around
-- the retreat desire in bots/lib/systems/huskar_fight.lua on the stub, and Fu.GetMP for a hero without a mana pool.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/huskar_rules")
end

-- In a test's "extra" table: take the key out of the input.
local NONE = {}
local function with(input, extra)
	for key, value in pairs(extra or {}) do
		if value == NONE then
			input[key] = nil
		else
			input[key] = value
		end
	end
	return input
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
	-- Game 128: the walk-out estimate alone is no reason to stop walking.
	read = two(400, true)
	T.eq(read.verdict, "leave", "400 HP is under the 423 the walk out costs: he walks anyway")
	T.eq(read.why, "no-exit", "why at 400 HP")
	-- The 60% line is a laning-stage trial: later only the absolute floor decides.
	T.eq(two(1500, true, 3000).why, "early-two", "50% of 3000 in the laning stage")
	T.eq(two(1500, false, 3000).verdict, "trade", "50% of 3000 after the laning stage")
	-- One of the two is not on him and not within 900: he is not counted.
	local function oneOn(nearHeroes)
		return R.FightRead({
			health = 470,
			maxHealth = 790,
			regen = 5,
			moveSpeed = 300,
			laning = true,
			enemies = { laner(75), laner(75, false) },
			nearHeroes = nearHeroes,
		})
	end
	read = oneOn(1)
	T.eq(read.verdict, "trade", "59.5% with one hero near")
	T.eq(read.onUs, 1, "onUs")
	-- Game 128: the line asked for two heroes already hitting him and fired 3 times (at 50%, 24% and 54%). Two
	-- heroes within 900 are enough, on him or not.
	read = oneOn(2)
	T.eq(read.verdict, "leave", "59.5% with one on him and a second within 900")
	T.eq(read.why, "early-two", "why")
	T.eq(read.nearHeroes, 2, "nearHeroes")
	T.near(read.floor, 306.25, 1e-4, "the floor still counts only the one on him")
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
	T.eq(one(60, true).verdict, "leave", "60 HP is under the 70 the walk costs: still a leave")
	T.eq(one(60, true).why, "no-exit", "why")
end)

T.test("huskar_rules: measured loss, a slow enemy, Break, a kill, a tower", function()
	local R = rules()
	-- Game 126 t=1283: 44% of about 1300 HP, losing 0.56 of his max HP in one second.
	local function burst(targetInRange)
		return R.FightRead({
			health = 572,
			maxHealth = 1300,
			regen = 32,
			moveSpeed = 300,
			enemies = {
				{ dps = 70, dist = 300, reach = 550, moveSpeed = 300, onUs = true },
				{ dps = 70, dist = 300, reach = 550, moveSpeed = 300, onUs = true },
			},
			measuredLoss = 730,
			targetInRange = targetInRange,
		})
	end
	local read = burst(true)
	T.eq(read.verdict, "stand", "t=1283: dead in 0.8 s with a hero in range, he fights")
	T.eq(read.why, "last-will", "why")
	T.near(read.net, 730, 1e-9, "the measured loss is the net damage")
	T.near(read.runDmg, 730 * 400 / 120, 1e-6, "runDmg on the measured loss")
	read = burst(false)
	T.eq(read.verdict, "leave", "nobody in range: he keeps walking")
	T.eq(read.why, "no-exit", "why")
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
	local function quick(targetInRange)
		return R.FightRead({
			health = 300,
			maxHealth = 1300,
			moveSpeed = 100,
			enemies = { laner(100) },
			toKill = 2,
			targetInRange = targetInRange,
		})
	end
	T.eq(quick(true).verdict, "kill", "toKill 2 against toDie 3")
	-- Game 129 (t=2124 `kill why=wins ... inRange=false`): a kill needs that hero inside his attack range.
	T.eq(quick(false).verdict, "leave", "the same read with that hero a step out of range: no kill verdict")
	local function slowed(toKill, targetInRange, rooted)
		return R.FightRead({
			health = 300,
			maxHealth = 1300,
			moveSpeed = 100,
			enemies = { laner(100) },
			toKill = toKill,
			targetInRange = targetInRange,
			rooted = rooted,
		})
	end
	read = slowed(2.5, true)
	T.eq(read.verdict, "stand", "toKill 2.5 is over 0.75 x toDie 3, but he takes that hero with him")
	T.eq(read.why, "takes-one", "why")
	read = slowed(2.5, false)
	T.eq(read.verdict, "leave", "the same read with that hero out of range")
	T.eq(read.why, "no-exit", "why")
	-- Game 129: at move speed 100 there is no walk out. Until then this read was a leave.
	read = slowed(5, true)
	T.eq(read.verdict, "stand", "toKill 5 against toDie 3 at move speed 100, a hero in range")
	T.eq(read.why, "slowed", "why")
	read = slowed(5, true, true)
	T.eq(read.verdict, "stand", "rooted with a hero in range")
	T.eq(read.why, "cornered", "why")
	T.eq(slowed(5, false, true).verdict, "leave", "rooted with nobody in range: no stand")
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

T.test("huskar_rules: a leave is kept until he is healthy, alone or 8 s in; a stand only under the walk-out", function()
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
			R.Settle(standing, 20, { verdict = "stand", why = "takes-one", floor = 900, health = 200 }, 2),
			"stand",
			"stand"
		)
		return standing
	end
	-- Kept against a read that still has him under the walk-out damage (the target one step out of range).
	local noExit = { verdict = "leave", why = "no-exit", floor = 900, health = 200, toKill = 3 }
	verdict, why = R.Settle(standState(), 21, noExit, 2)
	T.eq(verdict, "stand", "a stand is not turned around 1 s later")
	T.eq(why, "held", "kept")
	verdict, why = R.Settle(standState(), 22.5, noExit, 2)
	T.eq(verdict, "leave", "2.5 s later the leave read counts")
	T.eq(why, "no-exit", "its why")
	-- Nobody left in his reach (no toKill): he walks, with the leave's 0.98.
	state = standState()
	verdict, why = R.Settle(state, 21, { verdict = "leave", why = "no-exit", floor = 900, health = 200 }, 2)
	T.eq(verdict, "leave", "a stand with nobody left to hit is not held")
	T.eq(why, "no-exit", "its why")
	T.eq(state.standAt, nil, "the stand is over")
	-- Any read that lets him walk out ends it at once (game 128 t=1718: a held stand at 59% HP with runDmg 249
	-- turned a hard retreat off, dead at 1720).
	local leave = { verdict = "leave", why = "floor", floor = 300, health = 280 }
	state = standState()
	T.eq(R.Settle(state, 21, leave, 2), "leave", "a leave on the floor ends the stand")
	T.eq(state.standAt, nil, "the stand is over")
	T.eq(state.leave.start, 21, "the leave began")
	state = standState()
	verdict, why = R.Settle(state, 21, { verdict = "trade", why = "above-floor", floor = 373, health = 1161 }, 4)
	T.eq(verdict, "trade", "t=1718: a trade read ends the stand")
	T.eq(why, "above-floor", "not held")
	T.eq(R.RetreatDesire(verdict, 201, 0.98), 0.98, "t=1718: and the hard retreat keeps its say")
	T.eq(R.Settle(standState(), 21, { verdict = "clear", why = "nobody", health = 200 }, 0), "clear", "nobody left")
	T.eq(R.Settle(standState(), 21, { verdict = "kill", why = "wins", health = 200 }, 1), "kill", "a kill read")
	state = standState()
	T.eq(R.Settle(state, 21, { verdict = "generic", why = "break", health = 200 }, 1), "generic", "Break")
	T.eq(state.standAt, nil, "Break ends the stand")
	T.eq(R.Stand, nil, "no stand is started from outside the read (the last will)")
end)

T.test("huskar_rules: which retreat rules the read overrules", function()
	local R = rules()
	local desire, rule = R.RetreatDesire("leave", 533, 0.3)
	T.eq(desire, R.LEAVE_DESIRE, "a leave is 0.98")
	T.eq(rule, nil, "no rule skipped")
	T.eq(R.RetreatDesire("leave", 383, 1.1), 1.1, "a higher desire stays")
	for tag, name in pairs({
		[144] = "over-evasive",
		[201] = "hard-retreat",
		[202] = "hard-retreat",
		[340] = "creep-low",
	}) do
		desire, rule = R.RetreatDesire("stand", tag, 0.98)
		T.eq(desire, 0, "stand: tag " .. tag)
		T.eq(rule, name, "stand: rule of tag " .. tag)
	end
	T.eq(R.RetreatDesire("stand", 383, 1.1), 1.1, "stand: the enemy-base run rule is no HP rule")
	T.eq(R.RetreatDesire("stand", 145, 1.25), 1.25, "stand: the tower escape is no HP rule")
	desire, rule = R.RetreatDesire("stand", 142, 0.96)
	T.eq(desire, 0, "stand: a desire lifted over 'none'")
	T.eq(rule, "hold", "its name")
	-- Game 128: a trade turned the hard retreat off 3 times (t=948 at 57% HP, tag 202, dead at 953). In a trade it
	-- keeps its say at any HP; only a stand or a kill (every hero near counted) overrules it.
	desire, rule = R.RetreatDesire("trade", 202, 0.98)
	T.eq(desire, 0.98, "t=948: trade, the hard retreat stays")
	T.eq(rule, nil, "nothing skipped")
	T.eq(R.RetreatDesire("trade", 201, 0.98), 0.98, "trade: the healthy-outnumbered arm too")
	desire, rule = R.RetreatDesire("kill", 202, 0.98)
	T.eq(desire, 0, "kill: the hard retreat gives no retreat")
	T.eq(rule, "hard-retreat", "its name")
	desire, rule = R.RetreatDesire("trade", 350, 0.75)
	T.eq(desire, 0, "trade: the fountain line")
	T.eq(rule, "fountain-low", "its name")
	T.eq(R.RetreatDesire("kill", 533, 0.6), 0, "kill: the HP formula")
	T.eq(R.RetreatDesire("trade", 533, 0.6), 0, "trade: the HP formula")
	T.eq(R.RetreatDesire("trade", 144, 1.25), 0, "trade: over-evasive")
	desire, rule = R.RetreatDesire("trade", 369, 0.75)
	T.eq(desire, 0, "trade: the creep-aggro run (the creeps are in the read)")
	T.eq(rule, "creep-aggro", "its name")
	T.eq(R.RetreatDesire("trade", 184, 0.9), 0.9, "trade: the summons rule is no HP rule")
	T.eq(R.RetreatDesire("clear", 201, 0.98), 0.98, "clear: no opinion")
	T.eq(R.RetreatDesire("generic", 144, 1.25), 1.25, "Break: the shared rules")
	T.eq(R.RetreatDesire("stand", 201, 0), 0, "no desire, nothing skipped")
end)

T.test("huskar_rules: HP-cost gates (Inner Fire, Life Break)", function()
	local R = rules()
	T.eq(R.CostGate({ verdict = "stand", health = 200, cost = 150 }), true, "stand: the cost does not kill him")
	T.eq(R.CostGate({ verdict = "stand", health = 150, cost = 150 }), false, "the cost would kill him")
	T.eq(R.CostGate({ verdict = "leave", health = 500, cost = 100, runDmg = 350 }), true, "leave: outlives the walk")
	local ok, why = R.CostGate({ verdict = "leave", health = 500, cost = 100, runDmg = 420 })
	T.eq(ok, false, "leave: the cost is the walk out")
	T.eq(why, "run", "why")
	-- Game 128 t=3101 and t=1509: already under the walk-out damage (those reads were stands, which paid). The
	-- disarm is what gets him out.
	ok, why = R.CostGate({ verdict = "leave", health = 2020, cost = 150, runDmg = 3292 })
	T.eq(ok, true, "t=3101: a leave under the walk-out damage pays for the disarm")
	T.eq(why, "no-exit", "why")
	T.eq(R.CostGate({ verdict = "leave", health = 707, cost = 150, runDmg = 2150 }), true, "t=1509")
	T.eq(R.CostGate({ verdict = "leave", health = 120, cost = 150, runDmg = 300 }), false, "not when it kills him")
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
	-- Game 129: in a stand the jump always goes (until then only one that killed): the cost is a share of his
	-- current HP and cannot kill him, and a stand is a fight to the death.
	ok, why = R.EntryGate({ verdict = "stand", health = 300, cost = 96, entryDps = 400, toKill = 2 })
	T.eq(ok, true, "a stand: the jump goes")
	T.eq(why, "stand", "why")
	ok, why = R.EntryGate({ verdict = "stand", health = 3000, cost = 96, entryDps = 10, toKill = 5 })
	T.eq(ok, true, "a stand without a fast kill")
	T.eq(why, "stand", "why")
	ok, why = R.EntryGate({ verdict = "stand", health = 300, cost = 96, entryDps = 900, enemies = 5, ours = 1 })
	T.eq(ok, true, "a stand against five")
	T.eq(why, "stand", "why")
	ok, why = R.EntryGate({ verdict = "leave", health = 3000, cost = 96, entryDps = 10, toKill = 5 })
	T.eq(ok, false, "leaving: no jump back in")
	T.eq(why, "leaving", "why")
	-- Game 128 t=2798: a jump from 2200 HP on Techies with five enemy heroes there and three of ours. The gate read
	-- entryDps=24 (only the hero on him, shared by three) and cast; he was dead at 2800.
	ok, why = R.EntryGate({ verdict = "clear", health = 2200, cost = 968, entryDps = 24, enemies = 5, ours = 3 })
	T.eq(ok, false, "t=2798: five against three is no jump")
	T.eq(why, "outnumbered", "why")
	ok, why = R.EntryGate({ health = 2200, cost = 968, entryDps = 24, enemies = 5, ours = 3, toKill = 2 })
	T.eq(ok, false, "outnumbered: not for a fast kill either")
	T.eq(why, "outnumbered", "why")
	T.eq(R.EntryGate({ health = 2200, cost = 968, entryDps = 24, enemies = 4, ours = 3 }), true, "four against three")
	-- Four heroes there at the 215 a second of the one that was on him, his regen 160: floor 1.5 x 2.5 x 700.
	local entryDps
	ok, why, floor, hpAfter, entryDps =
		R.EntryGate({ health = 2200, cost = 968, entryDps = 860, regen = 160, enemies = 4, ours = 3, toKill = 3.7 })
	T.eq(ok, false, "four heroes' damage in full: 1232 after the cost is under the floor")
	T.eq(why, "floor", "why")
	T.near(floor, 2625, 1e-9, "floor")
	T.near(entryDps, 860, 1e-9, "not shared with our heroes")
	-- Game 128 t=800: Life Break on Sniper under his tier-1 tower from 864 HP. The gate read entryDps=74 (floor 235)
	-- and cast; a second later 181 a second was on him (two heroes' 107, the tower's 74: shot=61 every=0.82), dead
	-- at 807.
	ok, why, floor =
		R.EntryGate({ verdict = "trade", health = 864, cost = 277, entryDps = 74, regen = 10, enemies = 2, ours = 2 })
	T.eq(ok, true, "t=800 as the game read it: a cast")
	T.near(floor, 240, 1e-9, "its floor")
	ok, why, floor, hpAfter, entryDps = R.EntryGate({
		verdict = "trade",
		health = 864,
		cost = 277,
		entryDps = 107,
		towerDps = 74,
		regen = 10,
		enemies = 2,
		ours = 2,
		toKill = 7.1,
	})
	T.eq(ok, false, "t=800 with both heroes and the tower: no jump")
	T.eq(why, "floor", "why")
	T.near(entryDps, 181, 1e-9, "the tower is in the entry damage")
	T.near(floor, 641.25, 1e-9, "floor: 1.5 x 2.5 s of 171")
	T.near(hpAfter, 587, 1e-9, "HP after the cost")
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
	-- t=306: 43% to 25% in a second (the log's rate=123). The walk out costs more than he has left; with no hero in
	-- his attack range he walks anyway (game 128: that estimate alone made 251 stands of under a second).
	local dying = read(190, true, 123)
	T.eq(dying.verdict, "leave", "t=306: no hero in range, he walks")
	T.eq(dying.why, "no-exit", "why")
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
	T.eq(after(430).verdict, "leave", "the bug: his own Life Break read as a burst he has to run from")
	T.eq(after(430).why, "no-exit", "why")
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

T.test("huskar_rules: game 128, a burst read is a leave and a stand needs a hero in range", function()
	local R = rules()
	-- Enemy heroes on him with `total` damage a second between them, all inside their reach.
	local function onHim(count, total, enemySpeed)
		local list = {}
		for i = 1, count do
			list[i] = { dps = total / count, dist = 250, reach = 600, moveSpeed = enemySpeed or 300, onUs = true }
		end
		return list
	end
	-- t=3101: 69% HP (2020 of 2927), three heroes' estimate 1097 a second, measured 646, toKill 4.7. The old read:
	-- `stand why=no-exit` (hp 2020 against runDmg 3292), the hard retreat skipped, no attack for 2.4 s, dead at 3103.
	local read = R.FightRead({
		health = 2020,
		maxHealth = 2927,
		regen = 36,
		moveSpeed = 314,
		enemies = onHim(3, 1097),
		measuredLoss = 646,
		toKill = 4.7,
		heroHit = true,
		nearHeroes = 4,
		nearDps = 1097,
		targetInRange = true,
	})
	T.ok(read.health <= read.runDmg, "t=3101: under the walk-out estimate at 69% HP (runDmg " .. read.runDmg .. ")")
	T.eq(read.verdict, "leave", "t=3101: a leave, not a stand")
	T.eq(read.why, "no-exit", "why")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98), 0.98, "t=3101: the retreat runs at 0.98")
	T.eq(R.HitsBack(read.verdict, 0, 0), false, "t=3101: no attack order of his own while he leaves")
	-- t=3103: 565 HP left, losing 739 a second: under a second to live with a hero in range. That is the last will.
	local function last(targetInRange)
		return R.FightRead({
			health = 565,
			maxHealth = 2927,
			regen = 36,
			moveSpeed = 100,
			enemies = onHim(3, 1215),
			measuredLoss = 739,
			toKill = 3,
			heroHit = true,
			targetInRange = targetInRange,
		})
	end
	T.eq(last(true).verdict, "stand", "t=3103: 0.76 s to live with a hero in range")
	T.eq(last(true).why, "last-will", "why")
	T.eq(last(false).verdict, "leave", "t=3103: nobody in range, he keeps running")
	-- t=1509: a trade at 68% a second before; now 37% (707 of 1911), slowed to 150, five heroes' 838 a second on
	-- him, measured 330, toKill 3.7. Old read: stand (on the estimate alone). Game 128 made it a leave (2.1 s to live
	-- by the measured loss); game 129 makes it a stand again, for another reason: at move speed 150 he cannot walk.
	read = R.FightRead({
		health = 707,
		maxHealth = 1911,
		regen = 47,
		moveSpeed = 150,
		enemies = onHim(5, 838),
		measuredLoss = 330,
		toKill = 3.7,
		heroHit = true,
		nearHeroes = 5,
		nearDps = 838,
		targetInRange = true,
	})
	T.near(read.runSecs, R.RUN_CAP, 1e-9, "t=1509: slowed, the 4 s cap")
	T.eq(read.verdict, "stand", "t=1509: slowed to 150 with a hero in range")
	T.eq(read.why, "slowed", "why")
	-- t=173 (lane): 182 HP of 910, slowed to 116, two heroes' 83 a second, measured 68, toKill 11.
	local function lane173(health, measuredLoss, estimate, moveSpeed)
		return R.FightRead({
			health = health,
			maxHealth = 910,
			regen = 10,
			moveSpeed = moveSpeed or 116,
			laning = true,
			enemies = onHim(2, estimate),
			measuredLoss = measuredLoss,
			toKill = 11,
			heroHit = true,
			nearHeroes = 2,
			nearDps = estimate,
			targetInRange = true,
		})
	end
	read = lane173(182, 68, 83, 200)
	T.near(read.runDmg, 292, 1e-9, "t=173: runDmg (the log's 288)")
	T.eq(read.verdict, "leave", "t=173 at move speed 200: 2.7 s to live, no stand")
	T.eq(read.why, "no-exit", "why")
	-- Game 129: at the log's move speed 116 he cannot walk, and a hero is in range.
	read = lane173(182, 68, 83)
	T.eq(read.verdict, "stand", "t=173 at move speed 116")
	T.eq(read.why, "slowed", "why")
	-- t=175: 46 HP, losing 88 a second: half a second to live.
	read = lane173(46, 88, 111)
	T.eq(read.verdict, "stand", "t=175: the last half second is a stand")
	T.eq(read.why, "last-will", "why")
	-- t=173-174: the verdict went stand / leave / clear five times a second, because a think that saw no attacker
	-- read "clear". A hero that hit him in the last 2 s keeps the read and the leave.
	local state = {}
	T.eq(R.Settle(state, 173.0, lane173(182, 68, 83, 200), 2), "leave", "t=173.0: the leave")
	local function unseen(health, heroHit)
		return R.FightRead({
			health = health,
			maxHealth = 910,
			regen = 10,
			moveSpeed = 116,
			laning = true,
			enemies = {},
			heroHit = heroHit,
		})
	end
	T.eq(unseen(400, false).verdict, "clear", "nobody seen and no hero hit him: clear")
	read = unseen(400, true)
	T.eq(read.verdict, "trade", "nobody seen, but a hero hit him in the last 2 s: not clear")
	local verdict, why = R.Settle(state, 173.2, read, 1)
	T.eq(verdict, "leave", "t=173.2: the leave is kept")
	T.eq(why, "held", "held")
	T.eq(unseen(145, true).verdict, "leave", "t=174: 145 HP under the lane floor is a leave of its own")
	T.eq(R.Settle({}, 173.2, read, 1), "trade", "without a leave before it: a trade")
end)

T.test("huskar_rules: game 128, kill counts every hero within 900, idle time is clipped to the episode", function()
	local R = rules()
	-- t=2799: full HP (2695), one hero's 215 a second on him from outside its reach, regen 160: toDie=49.1 against
	-- toKill=9.5 read `kill why=wins` with five enemy heroes near, and the hard retreat was skipped at 45% HP.
	local function jumpedIn(nearHeroes, nearDps)
		return R.FightRead({
			health = 2695,
			maxHealth = 2695,
			regen = 160,
			moveSpeed = 300,
			enemies = { { dps = 215, dist = 900, reach = 150, moveSpeed = 300, onUs = true } },
			toKill = 9.5,
			heroHit = true,
			nearHeroes = nearHeroes,
			nearDps = nearDps,
			targetInRange = true,
		})
	end
	local read = jumpedIn(nil, nil)
	T.eq(read.verdict, "kill", "t=2799 as the game read it: only the hero on him")
	T.near(read.toDie, 49, 1e-9, "toDie=49")
	T.near(read.floor, 322.5, 1e-9, "the log's floor=322")
	-- Five heroes at that hero's 215 a second each.
	read = jumpedIn(5, 1075)
	T.near(read.toDieAll, 2695 / 915, 1e-9, "toDieAll counts the five")
	T.near(read.toDie, 49, 1e-9, "toDie still counts the one on him")
	T.eq(read.verdict, "trade", "t=2799: no kill verdict against five")
	T.near(read.floor, 322.5, 1e-9, "the floor does not count heroes that are not on him")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98), 0.98, "t=2799: the hard retreat is kept")
	-- t=950: 624 HP, toKill 4.6 against toDie 21.2 from the one on him (35 a second) read "kill"; three heroes'
	-- 511 a second were on him a second later.
	local function chased(nearDps)
		return R.FightRead({
			health = 624,
			maxHealth = 1486,
			regen = 6,
			moveSpeed = 300,
			enemies = { { dps = 35, dist = 500, reach = 600, moveSpeed = 300, onUs = true } },
			toKill = 4.6,
			heroHit = true,
			nearHeroes = 3,
			nearDps = nearDps,
			targetInRange = true,
		})
	end
	T.eq(chased(nil).verdict, "kill", "t=950 as the game read it")
	T.eq(chased(511).verdict, "trade", "t=950 with the three counted: no kill verdict")
	-- A real kill stays a kill: one hero near, his target dies in 2 s.
	read = R.FightRead({
		health = 900,
		maxHealth = 1500,
		moveSpeed = 300,
		enemies = { laner(150) },
		toKill = 2,
		nearHeroes = 1,
		nearDps = 150,
		targetInRange = true,
	})
	T.eq(read.verdict, "kill", "one against one, toKill 2 against toDie 6")
	-- The wider count is not in the floor: at full HP with three heroes within 900 and one on him he does not
	-- leave, in the laning stage or after it.
	for _, laning in ipairs({ true, false }) do
		read = R.FightRead({
			health = 2000,
			maxHealth = 2000,
			regen = 20,
			moveSpeed = 300,
			laning = laning,
			enemies = { laner(150), laner(150, false), laner(150, false) },
			toKill = 8,
			nearHeroes = 3,
			nearDps = 450,
		})
		T.eq(read.verdict, "trade", "full HP, three heroes near, laning=" .. tostring(laning))
	end
	-- t=259: a 2.4 s stand reported idleMax=89.9 (his last attack was long before the stand).
	T.near(R.IdleIn(89.9, 261.4, 259), 2.4, 1e-9, "t=259: no longer than the stand itself")
	T.near(R.IdleIn(0.4, 261.4, 259), 0.4, 1e-9, "a shorter idle time is kept")
	T.eq(R.IdleIn(nil, 5, 3), 0, "no idle time")
	T.eq(R.IdleIn(3, 2, 5), 0, "never negative")
end)

T.test("huskar_fight: the wrap around the retreat desire (leave, stand, trade, other heroes)", function()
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
	-- His own 3 s estimate on the enemy (1000 HP): 30 is 100 s to kill it.
	local own = 30
	bot.GetEstimatedDamageToTarget = function()
		return own
	end
	local inner = 0.98
	local wrapped = Fight.WrapRetreat(function()
		return inner
	end)
	-- Game 128: 300 HP against runDmg 1200 was a stand that turned the hard retreat off. It is a leave.
	bot._hp = 300
	bot._retreatLineNow = 201
	T.eq(wrapped(), 0.98, "under the walk-out estimate: the hard retreat stays")
	T.eq(bot._huskarReadErr, nil, "the read ran without an error")
	T.eq(bot._huskarRead.verdict, "leave", "verdict at 300 HP against 300 a second")
	T.eq(bot._huskarRead.why, "no-exit", "why")
	T.eq(bot._huskarRead.targetInRange, true, "the enemy stands in his attack range")
	T.eq(bot._huskarRead.nearHeroes, 1, "one enemy hero near")
	T.eq(Fight.Stays(bot), false, "Stays")
	-- He kills the hero in range before he dies (1100 a second on 1000 HP against 1 s to live): a stand.
	Stub.time = 700.5
	own = 3300
	T.eq(wrapped(), 0, "stand: the hard retreat gives no retreat")
	T.eq(bot._huskarRead.verdict, "stand", "verdict")
	T.eq(bot._huskarRead.why, "takes-one", "why")
	bot._retreatLineNow = 383
	inner = 1.1
	T.eq(wrapped(), 1.1, "stand: the enemy-base run rule stays")
	-- The next read is the leave again: the stand is kept for its 2 s.
	Stub.time = 701
	own = 30
	bot._retreatLineNow = 201
	inner = 0.98
	T.eq(wrapped(), 0, "the stand is kept against the same leave read")
	T.eq(bot._huskarRead.verdict, "stand", "verdict")
	T.eq(bot._huskarRead.why, "held", "held")
	-- 100 a second: runDmg 400, floor 600. 500 HP is a leave on the floor, which ends the stand at once.
	Stub.time = 702
	estimate = 300
	bot._hp = 500
	bot._retreatLineNow = 533
	inner = 0.3
	T.eq(wrapped(), 0.98, "leave: lifted to 0.98")
	T.eq(bot._huskarRead.verdict, "leave", "verdict at 500 HP against 100 a second")
	T.eq(bot._huskarRead.why, "floor", "why")
	-- Full HP 9 s after the leave began: a trade. The hard retreat stays, over-evasive does not.
	Stub.time = 712
	bot._hp = 1000
	bot._retreatLineNow = 201
	inner = 0.98
	T.eq(wrapped(), 0.98, "trade at full HP: the hard retreat stays")
	T.eq(bot._huskarRead.verdict, "trade", "verdict at 1000 HP")
	bot._retreatLineNow = 144
	inner = 1.25
	T.eq(wrapped(), 0, "trade: over-evasive gives no retreat")
	T.eq(Fight.Stays(bot), true, "Stays")
	-- Game 128 t=948: a trade at 57% HP (50 a second on him: floor 300) and the under-60% hard retreat, tag 202.
	Stub.time = 713
	estimate = 150
	bot._hp = 570
	bot._retreatLineNow = 202
	inner = 0.98
	T.eq(wrapped(), 0.98, "t=948: a trade at 57% keeps the hard retreat")
	T.eq(bot._huskarRead.verdict, "trade", "verdict at 570 HP")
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

T.test("huskar_rules: build 77ed2d5, Life Break against one hero (the solo rule)", function()
	local R = rules()
	-- t=2654: `life-break skip why=floor target=death_prophet hp=1420 hpAfter=880 floor=2325 entryDps=657 toKill=4.9
	-- verdict=clear ours=2 enemies=1 tower=0`. Level 2 Life Break costs 38% of his current HP (datafeed hero_id=59).
	local function at2654(extra)
		local input = {
			verdict = "clear",
			health = 1420,
			cost = 1420 * 0.38,
			entryDps = 657,
			regen = 37,
			enemies = 1,
			ours = 2,
			toKill = 4.9,
		}
		return R.EntryGate(with(input, extra))
	end
	local ok, why, floor, hpAfter, entryDps, solo = at2654()
	T.eq(ok, false, "t=2654 as the game read it: no jump")
	T.eq(why, "floor", "why")
	T.near(floor, 2325, 1e-9, "the log's floor=2325")
	T.near(hpAfter, 880.4, 1e-9, "the log's hpAfter=880")
	T.near(entryDps, 657, 1e-9, "entryDps")
	T.eq(solo, "early", "no time and no Armlet given")
	-- Max HP about 2790: a full-HP jump leaves 1730, so that floor could not be met at any HP.
	T.ok(2790 * (1 - 0.38) < floor, "the floor was out of reach")
	ok, why, floor, hpAfter, entryDps, solo = at2654({ late = true })
	T.eq(ok, true, "t=2654 (44:14): against one hero he must use it")
	T.eq(why, "solo", "why")
	T.eq(solo, "yes", "solo")
	ok, why = at2654({ armlet = true })
	T.eq(ok, true, "before 15:00 with an Armlet")
	T.eq(why, "solo", "why")
	T.eq(at2654({ late = false, armlet = false }), false, "before 15:00 without an Armlet: the floor decides")
	-- The verdict does not hold it: the read's leave came from the same estimate.
	ok, why = at2654({ late = true, verdict = "leave" })
	T.eq(ok, true, "solo in a leave read")
	T.eq(why, "solo", "why")
	ok, why = at2654({ late = true, verdict = "stand" })
	T.eq(why, "stand", "a stand has its own reason")
	-- Not solo: a second hero at the target or near him, a tower on the target.
	for name, extra in pairs({
		enemies = { late = true, enemies = 2 },
		others = { late = true, others = 1 },
		tower = { late = true, towerDps = 74 },
	}) do
		ok, why, floor, hpAfter, entryDps, solo = at2654(extra)
		T.eq(ok, false, "not solo: " .. name)
		T.eq(why, "floor", "why: " .. name)
		T.eq(solo, name, "solo=" .. name)
	end
	-- Break on him, or a measured loss that kills him before the target dies: named, so a `why=floor` against one
	-- hero with no tower can only come from before 15:00 without an Armlet.
	ok, why, floor, hpAfter, entryDps, solo = at2654({ late = true, broken = true })
	T.eq(ok, false, "under Break the solo rule is off")
	T.eq(why, "solo-break", "why")
	T.eq(solo, "break", "solo")
	-- t=2659: `skip why=floor hp=1708 hpAfter=1058 floor=2068 entryDps=595 toKill=5.2`, and the read a moment later
	-- had dpsMeas=100.
	local function at2659(measured)
		return R.EntryGate({
			verdict = "clear",
			health = 1708,
			cost = 1708 * 0.38,
			entryDps = 595,
			regen = 43.5,
			enemies = 1,
			ours = 2,
			toKill = 5.2,
			late = true,
			measured = measured,
		})
	end
	ok, why, floor = at2659(100)
	T.eq(ok, true, "t=2659: measured 100 a second, 10.6 s to live after the cost against 5.2 s to kill")
	T.eq(why, "solo", "why")
	T.near(floor, 2068.125, 1e-9, "the log's floor=2068")
	ok, why, floor, hpAfter, entryDps, solo = at2659(400)
	T.eq(ok, false, "measured 400 a second: 2.6 s to live, he dies first")
	T.eq(why, "solo-dies-first", "why")
	T.eq(solo, "dies-first", "solo")
	T.eq(at2659(nil), true, "no measurement: the estimate alone does not hold it")
end)

T.test("huskar_rules: build 77ed2d5, a floor he can reach in an even fight", function()
	local R = rules()
	-- t=2374: `skip why=floor target=sniper hp=2332 hpAfter=1445 floor=3308 entryDps=1024 toKill=6.2 ours=3 enemies=3`.
	local function at2374(ours, health, extra)
		local input = {
			verdict = "clear",
			health = health or 2332,
			maxHealth = 2790,
			cost = (health or 2332) * 0.38,
			share = 0.38,
			entryDps = 1024,
			regen = 142,
			enemies = 3,
			ours = ours,
			toKill = 6.2,
			late = true,
		}
		return R.EntryGate(with(input, extra))
	end
	-- Three against three at 84% HP: the floor is capped at 0.8 of what a full-HP jump leaves (0.8 x 2790 x 0.62).
	local ok, why, floor, hpAfter, entryDps, solo = at2374(3)
	T.eq(ok, true, "t=2374: an even fight from 84% HP")
	T.eq(why, "above-floor", "why")
	T.near(floor, 1383.84, 1e-9, "the capped floor")
	T.near(hpAfter, 2332 * 0.62, 1e-9, "hpAfter")
	T.eq(solo, "enemies", "not the solo rule")
	-- Two against three: no cap, the estimate's floor (the log's 3308) stays.
	ok, why, floor = at2374(2)
	T.eq(ok, false, "one hero short: the full floor")
	T.eq(why, "floor", "why")
	T.near(floor, 3307.5, 1e-9, "floor")
	-- Under 80% HP the capped floor still holds him (t=2185: hp=1730 into two).
	ok, why, floor = at2374(3, 1730)
	T.eq(ok, false, "62% HP: under the capped floor")
	T.near(floor, 1383.84, 1e-9, "floor")
	-- A tower on the target: no cap.
	ok, why, floor = at2374(3, 2332, { towerDps = 74 })
	T.eq(ok, false, "a tower covers the target")
	T.near(floor, 1.5 * 2.5 * (1098 - 142), 1e-9, "the full floor with the tower")
	-- Three against him alone is still no jump, whatever his HP.
	ok, why = at2374(1, 2790)
	T.eq(ok, false, "outnumbered")
	T.eq(why, "outnumbered", "three against him alone")
end)

T.test("huskar_rules: build 77ed2d5, the commit after a solo Life Break and the measured loss", function()
	local R = rules()
	-- t=2659: `fight-read verdict=leave why=no-exit hp=1452 hpr=0.52 floor=3256 runDmg=2171 runSecs=4.0 dps=595
	-- dpsMeas=100 regen=53 toDie=2.7 toKill=4.9 on=1 enemies=1 ms=100`: one hero, the engine's estimate six times
	-- his measured loss.
	local function at2659(extra)
		local input = {
			health = 1452,
			maxHealth = 2790,
			regen = 52.25,
			moveSpeed = 100,
			enemies = { { dps = 595, dist = 300, reach = 600, moveSpeed = 300, onUs = true } },
			measuredLoss = 100,
			toKill = 4.9,
			heroHit = true,
			nearHeroes = 1,
			nearDps = 595,
			targetInRange = true,
		}
		return R.FightRead(with(input, extra))
	end
	local read = at2659()
	T.near(read.runDmg, 2171, 1e-9, "the log's runDmg=2171")
	T.near(read.floor, 3256.5, 1e-9, "the log's floor=3256")
	T.ok(read.health <= read.runDmg, "under the walk-out estimate, as the game read it (leave why=no-exit)")
	T.eq(read.solo, false, "not the solo read")
	-- Game 129: slowed to 100 with her in range that read is a stand now; at a speed he can walk at it is the leave.
	T.eq(read.verdict, "stand", "t=2659 without the solo rule, at move speed 100")
	T.eq(read.why, "slowed", "why")
	read = at2659({ moveSpeed = 300 })
	T.eq(read.verdict, "leave", "the same estimate at move speed 300")
	T.eq(read.why, "no-exit", "why")
	-- The solo read: his measured loss decides. 14.5 s to die against 4.9 s to kill.
	read = at2659({ solo = true })
	T.eq(read.verdict, "kill", "t=2659 against one hero: he wins it")
	T.eq(read.why, "wins", "why")
	T.eq(read.solo, true, "the solo read")
	T.near(read.runDmg, 400, 1e-9, "runDmg on the measured loss")
	T.near(read.floor, 600, 1e-9, "floor on the measured loss")
	T.near(read.toDieAll, 14.52, 1e-9, "toDieAll on the measured loss")
	T.near(read.dps, 595, 1e-9, "dps= still shows the estimate")
	read = at2659({ solo = true, toKill = NONE })
	T.eq(read.verdict, "trade", "nobody in reach: a trade, not a leave")
	-- t=2656: she was in Eul's (nobody to hit). The solo read is no "nothing to hit" trade: the duel rules' 0.96
	-- leave, built on the same estimate, stays overruled.
	T.eq(read.noTarget, false, "the solo read is not handed to the shared rules")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.96, read.noTarget), 0, "t=2656: no retreat from a lone hero")
	-- Without the solo rule the estimate's floor is 3052 (1.5 x the 2035 the walk out costs): above it, a trade.
	read = at2659({ toKill = NONE, moveSpeed = 300, health = 3100, maxHealth = 3200 })
	T.eq(read.verdict, "trade", "without the solo rule, above the estimate's floor")
	T.eq(read.noTarget, true, "nothing to hit: the shared rules decide")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.96, read.noTarget), 0.96, "and the 0.96 retreat runs")
	-- Measured damage can still send him out: 500 a second is 2.9 s to live (at a speed he can walk at).
	read = at2659({ solo = true, measuredLoss = 500, moveSpeed = 300 })
	T.eq(read.verdict, "leave", "a measured 500 a second: he leaves")
	T.eq(read.why, "no-exit", "why")
	T.near(read.runDmg, 500 * 3.75, 1e-9, "runDmg on the measured loss: 3.75 s in her reach")
	-- No measurement yet, or a tower shooting him: the estimate as before.
	T.eq(at2659({ solo = true, measuredLoss = NONE, moveSpeed = 300 }).verdict, "leave", "solo without a measurement")
	T.eq(at2659({ solo = true, towerDps = 74, towerSecs = 1, moveSpeed = 300 }).verdict, "leave", "solo under a tower")
	-- The commit: kill on that target whatever the estimate says, and the retreat rules give no retreat.
	read = at2659({ commit = true })
	T.eq(read.verdict, "kill", "the commit")
	T.eq(read.why, "commit", "why")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98), 0, "the commit overrules the hard retreat")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.6), 0, "and the HP formula")
	T.eq(R.RetreatDesire(read.verdict, 145, 1.25), 1.25, "not the tower escape")
	T.eq(at2659({ commit = true, enemies = {}, heroHit = false, measuredLoss = NONE }).verdict, "kill", "chasing")
	T.eq(at2659({ commit = true, broken = true }).verdict, "generic", "Break wins over the commit")
	-- Game 129: so does a two-hero deficit (three enemy heroes around him alone; a second hero ends the commit before).
	read = at2659({ commit = true, foes = 3, ours = 1 })
	T.ok(read.verdict ~= "kill", "outnumbered: no commit verdict")
	T.eq(read.outnumbered, true, "outnumbered")
	T.eq(at2659({ commit = true, foes = 3, ours = 2 }).why, "commit", "three against two is no two-hero deficit")
	-- Inner Fire and the spears inside the commit: the floor (3256 here) does not hold them.
	local ok, why = R.CostGate({ verdict = "kill", commit = true, health = 1452, cost = 125, floor = 3256.5 })
	T.eq(ok, true, "Inner Fire in the commit")
	T.eq(why, "commit", "why")
	T.eq(R.CostGate({ verdict = "kill", health = 1452, cost = 125, floor = 3256.5 }), false, "not without it")
	T.eq(R.CostGate({ verdict = "kill", commit = true, health = 120, cost = 125 }), false, "never a lethal cost")
	-- When the commit ends.
	local function commit(extra)
		local input = {
			now = 2659,
			start = 2654.2,
			targetAlive = true,
			targetDist = 300,
			others = 0,
			health = 1452,
			measured = 100,
			toKill = 4.9,
		}
		return R.CommitEnd(with(input, extra))
	end
	local why, toDie = commit()
	T.eq(why, nil, "t=2659: it runs (4.9 s to kill)")
	T.near(toDie, (1452 - 150) / 100, 1e-9, "13.0 s to die above a 150 HP floor (1.5 s of 100 a second)")
	-- Live game 7132d75 (maintainer, 2026-12-13: "don't consider commit based on enemy hit"): a second hero near is
	-- no end by itself; the damage he takes is.
	T.eq(commit({ others = 1 }), nil, "a second enemy hero arrives: it runs")
	why, toDie = commit({ measured = 400 })
	T.eq(why, "damage", "measured 400 a second: 2.1 s to his floor against 4.9 + 1 s to kill")
	T.near(toDie, (1452 - 600) / 400, 1e-9, "toDie above the 600 HP floor")
	T.eq(commit({ measured = 180 }), nil, "180 a second: 6.6 s to his floor, more than 4.9 + 1")
	T.eq(commit({ measured = 210 }), "damage", "210 a second: 5.4 s, under 4.9 + 1")
	T.eq(commit({ measured = NONE }), nil, "no measurement is no reason to end it")
	T.eq(commit({ measured = 400, toKill = NONE }), nil, "no time to kill either")
	T.eq(commit({ outnumbered = true }), "outnumbered", "three enemy heroes on him alone")
	T.eq(commit({ targetAlive = false }), "target-dead", "the target died")
	T.eq(commit({ targetDist = NONE }), "out-of-reach", "the target is out of sight")
	T.eq(commit({ targetDist = 950 }), "out-of-reach", "the target is 950 away")
	T.eq(commit({ broken = true, measured = 400 }), "break", "Break first")
	T.eq(commit({ now = 2665 }), "timeout", "over 10 s")
	-- The measured loss: kept 2 s while none can be made, less the Armlet's 45 a second (datafeed item_id=151).
	local loss, last, lastAt = R.Measured(100, 10, nil, nil, false)
	T.eq(loss, 100, "a new measurement")
	T.eq(last, 100, "kept")
	T.eq(lastAt, 10, "its time")
	loss, last, lastAt = R.Measured(nil, 11, 100, 10, false)
	T.eq(loss, 100, "none now: the last one, 1 s old")
	T.eq(lastAt, 10, "its time stays")
	loss, last, lastAt = R.Measured(nil, 12.5, 100, 10, false)
	T.eq(loss, nil, "2.5 s old: none")
	T.eq(last, nil, "dropped")
	T.eq(R.Measured(nil, 5, 100, 10, false), nil, "the clock went back")
	loss, last = R.Measured(100, 10, nil, nil, true)
	T.eq(loss, 55, "Armlet on: its 45 a second is not enemy damage")
	T.eq(last, 100, "the raw value is kept")
	T.eq(R.Measured(30, 10, nil, nil, true), 0, "never negative")
	T.eq(R.Measured(nil, 11, 100, 10, true), 55, "a kept one too")
end)

T.test("huskar_fight: a solo Life Break, its commit and its result line (build 77ed2d5 t=2654-2659)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 2654 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	bot._maxHp, bot._hp = 2790, 1420
	bot.GetHealthRegen = function()
		return 37
	end
	-- Death Prophet alone: 657 a second by the engine's estimate, not on him yet. He kills her in 4.9 s.
	local enemies = Stub.teams[GetOpposingTeam()]
	local enemy = enemies[1]
	local far = enemy._loc
	enemy._loc = bot._loc
	local estimate = 657 * 3
	enemy.GetEstimatedDamageToTarget = function()
		return estimate
	end
	bot.GetEstimatedDamageToTarget = function()
		return 3 * 1000 / 4.9
	end
	-- He and one ally (ours=2 on the log line).
	local allies = Stub.teams[GetTeam()]
	for slot = 3, 5 do
		allies[slot]._loc = far
	end
	-- Life Break at level 2, ready.
	local cooldown = 0
	local lifeBreak = bot:GetAbilityByName("huskar_life_break")
	lifeBreak.IsTrained = function()
		return true
	end
	lifeBreak.GetLevel = function()
		return 2
	end
	lifeBreak.GetCooldownTimeRemaining = function()
		return cooldown
	end
	T.eq(Fight.LifeBreakGate(bot, enemy, lifeBreak), true, "t=2654: he uses it on a lone hero")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	T.eq(bot._huskarReadErr, nil, "no read error")
	T.ok(printed("huskar life-break cast why=solo target="), "the cast line")
	T.ok(printed("hp=1420 hpAfter=880 "), "the log's hp and hpAfter")
	T.ok(printed("verdict=clear ours=2 enemies=1 tower=0 others=0 solo=yes aegis=no"), "its counts")
	T.eq(bot._huskarBreak, nil, "a yes is not a cast yet")
	-- The cooldown starts: the cast. The commit runs: verdict kill.
	Stub.time = 2654.2
	cooldown = 13
	T.eq(Fight.Read(bot).verdict, "kill", "the commit")
	T.eq(Fight.Read(bot).why, "commit", "why")
	T.eq(bot._huskarBreak.why, "solo", "the open cast")
	-- She turns on him: 595 a second by the estimate, 100 a second measured (1552, 1502, 1452 HP), slowed to 100.
	enemy.GetAttackTarget = function()
		return bot
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	bot.WasRecentlyDamagedByHero = function()
		return true
	end
	bot.GetCurrentMovementSpeed = function()
		return 100
	end
	estimate = 595 * 3
	for _, step in ipairs({ { 2658, 1552 }, { 2658.5, 1502 }, { 2659, 1452 } }) do
		Stub.time, bot._hp = step[1], step[2]
		T.eq(Fight.Read(bot).verdict, "kill", "the commit at t=" .. step[1])
	end
	local read = Fight.Read(bot)
	T.eq(read.why, "commit", "t=2659: still the commit")
	T.near(read.dps, 595, 1e-6, "the estimate that read as leave why=no-exit in the game")
	T.near(read.measured, 100, 1e-6, "his measured loss")
	local inner, tag = 0.98, 202
	local wrapped = Fight.WrapRetreat(function()
		bot._retreatLineNow = tag
		return inner
	end)
	T.eq(wrapped(), 0, "the commit overrules the hard retreat")
	T.eq(Fight.InnerFireGate(bot, 125, 500), true, "Inner Fire is paid in the commit")
	-- A second enemy hero arrives (two against his two). Live game 7132d75 (maintainer, 2026-12-13: "don't consider
	-- commit based on enemy hit. i think huskar can solo or 1v2"): the commit runs on while the damage allows it,
	-- 100 a second measured (1552 -> 1352 in 2 s): 12.0 s to his floor against 4.9 s to kill.
	Stub.time, bot._hp = 2660, 1352
	bot.GetCurrentMovementSpeed = function()
		return 300
	end
	enemies[2]._loc = bot._loc
	read = Fight.Read(bot)
	T.eq(read.verdict, "kill", "a second hero: the commit runs")
	T.eq(read.why, "commit", "why")
	T.ok(not printed("huskar commit-end"), "no commit-end line")
	T.eq(wrapped(), 0, "and no hard retreat")
	-- A burst: 1502 -> 700 HP in 2 s, 401 a second. 0.25 s to his 601 HP floor against 4.9 s to kill: the damage
	-- ends the commit, and the read decides again (the slow has worn off: at move speed 100 with a hero in range it
	-- would be a stand, game 129).
	Stub.time, bot._hp = 2660.5, 700
	read = Fight.Read(bot)
	T.ok(printed("huskar commit-end why=damage target="), "the commit-end line")
	T.ok(printed("toDie=0.2 dmgTaken=401 window=2.0"), "its damage read")
	T.eq(read.verdict, "leave", "the read leaves")
	T.eq(wrapped(), 0.98, "and the retreat runs")
	-- She dies: the result line.
	Stub.time = 2662
	enemy._alive = false
	Fight.Read(bot)
	T.ok(printed("huskar life-break-result why=solo target="), "the result line")
	T.ok(printed("killed=yes died=no secs=7.8 aegis=no armlet=none commit=damage"), "its fields")
	T.eq(bot._huskarBreak, nil, "the cast is closed")
	T.eq(bot._huskarBreakErr, nil, "no tracker error")
	T.eq(bot._huskarReadErr, nil, "no read error at the end")
end)

T.test("huskar_rules: live game 7132d75 40:00, a Life Break into two commits and the damage read decides", function()
	local R = rules()
	-- Maintainer: "huskar ulti on earthspirit and silenced ES. but huskar did not commit to hit him continuously". t=2397
	-- `life-break cast why=above-floor target=earth_spirit hp=1731 hpAfter=1073 floor=742 entryDps=211 toKill=4.7
	-- verdict=clear ours=1 enemies=2 tower=0 others=0 solo=enemies`: no commit then (solo only).
	local function group(extra)
		return R.GroupCommit(
			with({ why = "above-floor", enemies = 2, others = 0, toKill = 4.7, slow = 5, late = true }, extra)
		)
	end
	local ok, why = group()
	T.eq(ok, true, "t=2397: two enemy heroes, 4.7 s to kill inside the 5 s slow + 2: the commit starts")
	T.eq(why, "yes", "why")
	T.eq(R.LifeBreakSlow(0, 1), 3, "slow_duration_tooltip 3 / 4 / 5 (datafeed hero_id=59): level 1")
	T.eq(R.LifeBreakSlow(0, 2), 4, "level 2")
	T.eq(R.LifeBreakSlow(0, 3), 5, "level 3")
	T.eq(R.LifeBreakSlow(4.5, 3), 4.5, "the special value when it reads")
	T.eq(group({ slow = 3 }), true, "level 1: 4.7 < 3 + 2")
	ok, why = group({ toKill = 7.5 })
	T.eq(ok, false, "7.5 s to kill is past the slow + 2")
	T.eq(why, "slow", "why")
	T.eq(select(2, group({ toKill = NONE })), "slow", "no time to kill: none")
	ok, why = group({ enemies = 1 })
	T.eq(ok, false, "one enemy hero: that is the solo rule's commit")
	T.eq(why, "alone", "why")
	T.eq(group({ why = "kill", enemies = 1, others = 1, toKill = 2 }), true, "a second one near him, not at the target")
	T.eq(select(2, group({ why = "stand" })), "gate", "a stand: no")
	T.eq(select(2, group({ why = "floor" })), "gate", "no cast: no")
	-- Like the solo rule: from 15:00 or with an Armlet, and never in the laning stage (two heroes there are the early
	-- leave of maintainer decision 1).
	T.eq(select(2, group({ late = false })), "early", "before 15:00 without an Armlet: no")
	T.eq(group({ late = false, armlet = true }), true, "with an Armlet: yes")
	T.eq(select(2, group({ late = false, armlet = true, laning = true })), "lane", "in lane: no")
	-- t=2398 `fight-read verdict=trade hp=1507 toKill=5.9 dpsMeas=0 inRange=true`: nothing measured, so the damage read
	-- has no answer and the shared hard retreat keeps its say in a trade (the commit above is what keeps him in).
	local outTrades, toDie = R.OutTrades({ health = 1507, measured = 0, toKill = 5.9, inRange = true, foes = 2 })
	T.eq(outTrades, nil, "t=2398: no measured loss, no answer")
	T.eq(toDie, 99, "toDie")
	T.eq(R.RetreatDesire("trade", 201, 0.98, false, outTrades), 0.98, "a trade with no answer: the hard retreat runs")
	-- 40 a second measured: 36.2 s above his 60 HP floor against 5.9 s to kill. He out-trades Earth Spirit.
	outTrades = R.OutTrades({ health = 1507, measured = 40, toKill = 5.9, inRange = true, foes = 2 })
	T.eq(outTrades, true, "measured: he out-trades")
	local desire, rule = R.RetreatDesire("trade", 201, 0.98, false, outTrades)
	T.eq(desire, 0, "no hard-retreat over-attack in that trade")
	T.eq(rule, "hard-retreat", "its name")
	T.eq(R.OutTrades({ health = 1507, measured = 40, toKill = 5.9, inRange = true, foes = 3 }), nil, "three near: no")
	-- t=2399 `fight-read verdict=kill why=wins hp=1441 toKill=5.3` with `hard-retreat over-attack hp=0.60`.
	outTrades = R.OutTrades({ health = 1441, measured = 0, toKill = 5.3, inRange = true, foes = 1 })
	T.eq(R.RetreatDesire("kill", 201, 0.98, false, outTrades), 0, "t=2399: the kill read skips it")
	-- t=2400 `verdict=trade hp=1320 toKill=-1.0 inRange=false mode=4`: Earth Spirit out of his reach, so without a
	-- commit the hard retreat runs (it did: retreat mode at t=2400). The commit's read is a kill.
	outTrades = R.OutTrades({ health = 1320, measured = 3, inRange = false, foes = 1 })
	T.eq(outTrades, nil, "t=2400: nobody in his attack range")
	T.eq(R.RetreatDesire("trade", 202, 0.98, false, outTrades), 0.98, "without a commit the hard retreat runs")
	outTrades = R.OutTrades({ health = 1320, measured = 3, inRange = false, commit = true })
	T.eq(R.RetreatDesire("kill", 202, 0.98, false, outTrades), 0, "in the commit it gives no retreat")
	-- Maintainer, 2026-12-13: "don't consider commit based on enemy hit. i think huskar can solo or 1v2. maybe retreat
	-- commitment based on the damage dealt to huskar?" One against two, Earth Spirit hitting him lightly (40 a second
	-- measured): 31.5 s to his 60 HP floor against 4.2 s to kill. The commit runs.
	local function commit(extra)
		return R.CommitEnd(with({
			now = 2400,
			start = 2397.2,
			targetAlive = true,
			targetDist = 400,
			health = 1320,
			measured = 40,
			toKill = 4.2,
		}, extra))
	end
	why, toDie = commit()
	T.eq(why, nil, "1v2, one hero hitting him lightly: the commit runs")
	T.near(toDie, (1320 - 60) / 40, 1e-9, "toDie 31.5")
	-- A burst: 450 a second measured is 1.4 s to his 675 HP floor against 4.2 + 1 s to kill. He leaves.
	why, toDie = commit({ measured = 450 })
	T.eq(why, "damage", "the burst outpaces the kill: the commit ends")
	T.near(toDie, (1320 - 675) / 450, 1e-9, "toDie 1.4")
	outTrades = R.OutTrades({ health = 1320, measured = 450, toKill = 4.2, inRange = true, foes = 2 })
	T.eq(outTrades, false, "the damage read says he loses the trade")
	T.eq(R.RetreatDesire("trade", 201, 0.98, false, outTrades), 0.98, "the hard retreat runs")
	T.eq(R.RetreatDesire("kill", 201, 0.98, false, outTrades), 0.98, "under a kill read too")
	T.eq(R.RetreatDesire("stand", 201, 0.98, false, outTrades), 0, "a stand still overrules it")
	-- Outnumbered (three on him alone) the damage read gives no out-trade.
	outTrades = R.OutTrades({ health = 1320, measured = 40, toKill = 4.2, inRange = true, outnumbered = true })
	T.eq(outTrades, false, "outnumbered: no out-trade")
	-- Laning stage: the floor is at least 250 HP.
	T.eq(R.DamageRead(400, 50, true), 3, "lane: 150 HP above the 250 floor at 50 a second")
	-- The duel rules' leave lift (`duel-leave why=loses ... lift=0.96`, PR #330) on a tag that is no HP rule: it
	-- defers like the hard retreat.
	desire, rule = R.RetreatDesire("trade", 338, 0.96, false, true, 0)
	T.eq(desire, 0, "a lift over the rules' 0, he out-trades: no retreat")
	T.eq(rule, "lift", "its name")
	T.eq(R.RetreatDesire("trade", 338, 0.96, false, false, 0), 0.96, "he loses the trade: the lift runs")
	T.eq(R.RetreatDesire("trade", 338, 0.96, false, nil, 0), 0.96, "no damage read: the lift runs")
	T.eq(R.RetreatDesire("kill", 145, 1.25, false, true, 1.25), 1.25, "no lift: the tower escape runs")
	T.eq(R.RetreatDesire("kill", 145, 1.25, false, true, 0.9), 0.9, "only the lift over it is dropped")
	-- Game 129 t=2124 (`verdict=trade ... toKill=3.6 inRange=false`, dead at 2127): the target out of his attack range,
	-- so no out-trade, and the hard retreat keeps its say.
	outTrades = R.OutTrades({ health = 1590, measured = 232.67, toKill = 3.6, inRange = false })
	T.eq(R.RetreatDesire("trade", 202, 0.98, false, outTrades), 0.98, "game 129 t=2124: the hard retreat runs")
	-- Live game 7132d75, 59:43 (maintainer: "huskar went home after ulti solo enemy, shoud have commited. his hp is
	-- relatively high at that moment and he has armlet"). t=3574 `life-break cast why=above-floor target=visage hp=1115
	-- hpAfter=624 floor=384 entryDps=191 toKill=4.4 verdict=trade ours=1 enemies=2 solo=enemies` (level 3: 5 s slow),
	-- then `fight-read verdict=kill hp=1141 floor=135 dpsMeas=0 toKill=8.5`, `hp=851 floor=90 dpsMeas=60 toKill=6.6`,
	-- and t=3576 `duel-leave why=meas-loses targetHp=0.77 toKill=7.6 toDie=4.1 teamDpsMeas=292 lift=0.96` against his own
	-- `hp=820 floor=67 dpsMeas=22 toDie=36.5`. Visage died at 3580 while he walked home.
	ok, why = group({ toKill = 4.4, late = true, armlet = true })
	T.eq(ok, true, "t=3574: the jump at Visage with a second enemy hero starts the commit")
	for _, at in ipairs({ { 3574.5, 1141, 0, 8.5 }, { 3575, 851, 60, 6.6 }, { 3576, 820, 22, 7.6 } }) do
		why, toDie = R.CommitEnd({
			now = at[1],
			start = 3574.2,
			targetAlive = true,
			targetDist = 300,
			health = at[2],
			measured = at[3],
			toKill = at[4],
		})
		T.eq(why, nil, "t=" .. at[1] .. ": the commit runs (" .. at[2] .. " HP, " .. at[3] .. " a second)")
		T.ok(toDie > at[4] + R.COMMIT_MARGIN, "his time to die is past the kill at t=" .. at[1])
	end
	T.near(select(2, R.DamageRead(820, 22, false)), 33, 1e-9, "the floor on 22 a second: 33 HP")
	-- In the commit the read is a kill: the duel leave's 0.96 lift and the HP formula give no retreat.
	outTrades = R.OutTrades({ health = 820, measured = 22, inRange = false, commit = true })
	desire, rule = R.RetreatDesire("kill", 338, 0.96, false, outTrades, 0)
	T.eq(desire, 0, "t=3576: no duel-leave lift in the commit")
	T.eq(rule, "lift", "its name")
	T.eq(R.RetreatDesire("kill", 533, 0.96, false, outTrades, 0.5), 0, "nor the HP formula at 25% HP")
	T.eq(R.RetreatDesire("kill", 202, 0.98, false, outTrades, 0.98), 0, "nor the hard retreat")
end)

T.test("huskar_fight: a Life Break into two commits, a burst ends it (live game 7132d75 t=2397-2400)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 2397 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	bot._maxHp, bot._hp = 2600, 1731
	bot.GetHealthRegen = function()
		return 13
	end
	-- Earth Spirit at him (211 a second by the engine's estimate, not on him yet) and a second enemy hero 800 away. He
	-- kills Earth Spirit in 4.7 s.
	local enemies = Stub.teams[GetOpposingTeam()]
	local target, second = enemies[1], enemies[2]
	local far = target._loc
	target._loc = bot._loc
	second._loc = Stub.Vector(bot._loc.x + 800, bot._loc.y, 0)
	target.GetEstimatedDamageToTarget = function()
		return 211 * 3
	end
	bot.GetEstimatedDamageToTarget = function()
		return 3 * 1000 / 4.7
	end
	-- No hero of ours near (ours=1 on the live line).
	local allies = Stub.teams[GetTeam()]
	for slot = 2, 5 do
		allies[slot]._loc = far
	end
	-- Life Break at level 2 (38% of 1731: 1073 left), ready.
	local cooldown = 0
	local lifeBreak = bot:GetAbilityByName("huskar_life_break")
	lifeBreak.IsTrained = function()
		return true
	end
	lifeBreak.GetLevel = function()
		return 2
	end
	lifeBreak.GetCooldownTimeRemaining = function()
		return cooldown
	end
	T.eq(Fight.LifeBreakGate(bot, target, lifeBreak), true, "t=2397: the jump goes")
	T.ok(printed("huskar life-break cast why=above-floor target="), "the cast line")
	T.ok(printed("hp=1731 hpAfter=1073 floor=742 entryDps=211 toKill=4.7 "), "the live line's numbers")
	T.ok(printed("verdict=clear ours=1 enemies=2 tower=0 others=0 solo=enemies"), "its counts")
	-- The cooldown starts: the cast, and the commit (4.7 s to kill inside the level-2 slow of 4 s + 2).
	Stub.time = 2397.2
	cooldown = 11
	T.eq(Fight.Read(bot).verdict, "kill", "the commit after a jump into two")
	T.eq(Fight.Read(bot).why, "commit", "why")
	T.ok(printed("huskar commit-start why=lb-group target="), "the commit-start line")
	T.ok(printed("others=1 othersDist=800 toKill=4.7 slow=4.0"), "its fields")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	-- The cost lands (his own HP, not damage), then the second hero hits him lightly: 1073 -> 1013 in 1.8 s.
	Stub.time, bot._hp = 2397.6, 1073
	T.eq(Fight.Read(bot).why, "commit", "his own cost does not end it")
	second.GetAttackTarget = function()
		return bot
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	bot.WasRecentlyDamagedByHero = function(_, unit)
		return unit == second
	end
	for _, step in ipairs({ { 2398.2, 1060 }, { 2398.8, 1040 }, { 2399.4, 1013 } }) do
		Stub.time, bot._hp = step[1], step[2]
		T.eq(Fight.Read(bot).why, "commit", "1v2, the second hero hitting him lightly: the commit at t=" .. step[1])
	end
	T.near(Fight.Read(bot).measured, 60 / 1.8, 1e-6, "33 a second measured")
	local wrapped = Fight.WrapRetreat(function()
		bot._retreatLineNow = 201
		return 0.98
	end)
	T.eq(wrapped(), 0, "t=2399: no hard-retreat over-attack in the commit")
	T.ok(printed("huskar hard-retreat-skip why=huskar-read verdict=kill read=commit"), "the skip line")
	-- The duel rules' leave lift (PR #330) on a rule that is no HP rule: the retreat rules gave 0 this think
	-- (mode_retreat_generic.lua's bot._retreatDesireNow), the lift 0.96.
	local lifted = Fight.WrapRetreat(function()
		bot._retreatLineNow, bot._retreatDesireNow, bot._retreatDesireAt = 338, 0, DotaTime()
		return 0.96
	end)
	T.eq(lifted(), 0, "t=2399: the duel leave's lift gives no retreat in the commit")
	-- A burst: 1060 -> 500 in 1.8 s, 311 a second. 0.1 s to his 467 HP floor against 4.7 s to kill: he leaves.
	Stub.time, bot._hp = 2400, 500
	local read = Fight.Read(bot)
	T.ok(printed("huskar commit-end why=damage target="), "the commit-end line")
	T.ok(printed("toKill=4.7 toDie=0.1 dmgTaken=311 window=1.8"), "its damage read (over 1.8 s of samples)")
	T.eq(read.verdict, "trade", "above his floor: a trade")
	T.eq(wrapped(), 0.98, "the damage read says he loses it: the hard retreat runs")
	T.ok(printed("huskar hard-retreat-keep why=huskar-read verdict=trade"), "the keep line")
	T.eq(lifted(), 0.96, "and the duel leave's lift runs")
	T.eq(bot._huskarReadErr, nil, "no read error")
	T.eq(bot._huskarBreakErr, nil, "no tracker error")
end)

T.test("huskar_rules: live game 132, a spear on a hero holds his orders until the swing is out", function()
	local R = rules()
	-- t=232 `spear why=harass target=muerta dist=696`: AttackRange 400, MovementSpeed 290, AttackAnimationPoint 0.3
	-- (npc_dota_hero_huskar.txt). He walks 296 in 1.02 s, then swings: 1.32 s, plus the margin.
	T.near(R.SpearWalkSeconds(696, 400, 290), 296 / 290, 1e-6, "the walk from 696")
	T.near(R.SpearWalkSeconds(696, 400, 290) + R.SPEAR_ATTACK_POINT, 1.32, 0.01, "walk + attack point")
	T.near(R.SpearHoldSeconds(696, 400, 290), 1.32 + R.SPEAR_HOLD_MARGIN, 0.01, "the hold")
	T.ok(R.SpearHoldSeconds(696, 400, 290) <= R.SPEAR_HOLD_CAP, "under the cap")
	T.eq(R.SpearWalkSeconds(258, 400, 290), 0, "t=238: 258 away, already in range: no walk")
	T.near(R.SpearHoldSeconds(258, 400, 290), R.SPEAR_ATTACK_POINT + R.SPEAR_HOLD_MARGIN, 1e-6, "the swing only")
	T.eq(R.SpearHoldSeconds(1000, 400, 290), R.SPEAR_HOLD_CAP, "600 to walk: capped, no long chase")
	T.eq(R.SpearHoldSeconds(696, 400, 0), R.SPEAR_HOLD_CAP, "no move speed read: capped, no division by zero")
	-- The result is read after the hold and the projectile's flight (ProjectileSpeed 1400 over 400: 0.29 s), so the
	-- far spears this is about are not read as misses before they land; never before 1.2 s.
	local hold = R.SpearHoldSeconds(696, 400, 290)
	T.near(R.SpearResultSeconds(hold, 400), hold + 400 / 1400 + R.SPEAR_RESULT_MARGIN, 1e-6, "far: after the flight")
	T.eq(R.SpearResultSeconds(0.4, 400), R.SPEAR_RESULT_MIN, "near: 1.2 s")

	-- A hit: a new burn, one more stack, a refreshed burn or an HP drop. A burn already on him is not one.
	local function hit(extra)
		return R.SpearHit(with({ has0 = false, stacks0 = 0, left0 = 0, hp0 = 600, hp = 600, swingOut = true }, extra))
	end
	T.near(R.SpearSwingSeconds(hold), 1.32, 0.01, "his swing can be out 1.32 s after the order from 696")
	T.eq(hit({ hp = 560, swingOut = false }), nil, "an HP drop while he still walks is someone else's hit")
	T.eq(hit({ has = true, stacks = 1, left = 8, swingOut = false }), "debuff", "a new burn counts at any time")
	T.eq(hit({ has = true, stacks = 1, left = 8 }), "debuff", "a new burn")
	T.eq(hit({ has0 = true, stacks0 = 1, left0 = 5, has = true, stacks = 2, left = 5 }), "debuff", "one more stack")
	T.eq(hit({ has0 = true, stacks0 = 0, left0 = 5, has = true, stacks = 0, left = 8 }), "debuff", "a refreshed burn")
	T.eq(
		hit({ has0 = true, stacks0 = 1, left0 = 5, has = true, stacks = 1, left = 4 }),
		nil,
		"the old burn ticking down"
	)
	T.eq(hit({ hp = 560 }), "hp", "HP dropped")
	T.eq(hit({ hp = 597 }), nil, "3 HP is noise")
	-- t=232-244: Muerta 0.76 to 0.81, the spear never landed.
	T.eq(hit({ hp = 640 }), nil, "HP went up: no hit")

	-- When the hold ends.
	local function ends(extra)
		return R.SpearHoldEnd(with({ now = 10, holdUntil = 11, verdict = "trade" }, extra))
	end
	T.eq(ends(), nil, "walking up in a trade: held")
	T.eq(ends({ now = 11 }), "time", "time up")
	T.eq(ends({ hit = true }), "hit", "it landed")
	T.eq(ends({ gone = true }), "dead", "the target died")
	T.eq(ends({ unseen = true }), "unseen", "out of sight")
	-- t=250: `fight-read verdict=leave why=early-two ... on=2`: his own leave walk and Inner Fire need the think back.
	T.eq(ends({ verdict = "leave" }), "leave", "the read says leave")
	T.eq(ends({ retreating = true }), "retreat", "the retreat mode runs (its Think is not paused)")

	-- A harass spear held back: a leave, or 2 s after a spear on the same hero timed out.
	T.eq(R.SpearHarassSkip("leave", false, 10, nil), "leave", "leave")
	T.eq(R.SpearHarassSkip("trade", true, 11, 10), "missed", "1 s after a miss on him")
	T.eq(R.SpearHarassSkip("trade", true, 12, 10), nil, "2 s after: again")
	T.eq(R.SpearHarassSkip("trade", false, 11, 10), nil, "another hero: yes")
	T.eq(R.SpearHarassSkip("trade", false, 11, nil), nil, "no miss: yes")
end)

T.test("huskar_fight: live game 132, a spear from 696 holds, is read once and is not ordered twice", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 232 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function count(text)
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				n = n + 1
			end
		end
		return n
	end
	-- The read is not what this checks: a trade (no leave), so the hold is set.
	local realRead = Fight.Read
	local verdict = "trade"
	Fight.Read = function()
		return { verdict = verdict }
	end
	bot.GetAttackRange = function()
		return 400
	end
	bot.GetCurrentMovementSpeed = function()
		return 290
	end
	local lastAttack = 100
	bot.GetLastAttackTime = function()
		return lastAttack
	end
	local muerta = Stub.teams[GetOpposingTeam()][1]
	muerta._loc = bot._loc + Vector(696, 0, 0)
	muerta._hp = 600
	local name = string.gsub(muerta:GetUnitName(), "npc_dota_hero_", "")

	-- t=232 `spear why=harass target=muerta dist=696`: held 1.42 s (walk 1.02 + swing 0.3 + 0.1).
	Fight.SpearOrdered(bot, muerta, "harass")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	T.near(bot._castHoldUntil, 232 + 296 / 290 + 0.4, 1e-6, "the hold")
	T.eq(Fight.SpearPending(bot, muerta), true, "the spear is watched")
	-- A creep hits her while he walks: not his spear.
	Stub.time, muerta._hp = 232.5, 560
	Fight.SpearTick(bot)
	T.ok(bot._castHoldUntil ~= nil, "still held")
	T.eq(count("spear-result"), 0, "no result yet")
	-- His swing can be out (1.32 s): her HP then is the base.
	Stub.time = 233.35
	Fight.SpearTick(bot)
	T.eq(count("spear-result"), 0, "the creep's hit is not read as his")
	-- The hold is over (1.42 s), the projectile is not in yet (read at 1.91 s): no line, no miss, no second order.
	Stub.time = 233.5
	Fight.SpearTick(bot)
	T.eq(bot._castHoldUntil, nil, "the hold ended")
	T.eq(count("spear-result"), 0, "no result line before the flight is over")
	T.eq(Fight.SpearPending(bot, muerta), true, "still watched: hero_huskar.lua orders no second spear on her")
	T.eq(Fight.SpearHarassSkip(bot, muerta), nil, "no miss")
	-- It lands.
	Stub.time, muerta._hp, lastAttack = 233.7, 500, 233.4
	Fight.SpearTick(bot)
	T.eq(count("huskar spear-result target=" .. name .. " hit=yes by=hp why=harass dist0=696 "), 1, "one hit line")
	T.eq(count("end=time swing=yes hp0=600 hp=500"), 1, "its end, swing and HP")
	T.eq(Fight.SpearPending(bot, muerta), false, "read: the next spear may go")
	Fight.SpearTick(bot)
	T.eq(count("spear-result"), 1, "once per spear")

	-- A spear that never lands (she walks off): read at 1.91 s as a miss, and no harass spear on her for 2 s.
	Stub.time = 240
	Fight.SpearOrdered(bot, muerta, "harass")
	Stub.time = 241.5
	Fight.SpearTick(bot)
	Stub.time = 242
	Fight.SpearTick(bot)
	T.eq(count("huskar spear-result target=" .. name .. " hit=no by=- why=harass"), 1, "the miss line")
	T.eq(count("end=time swing=no"), 1, "no swing")
	Stub.time = 243
	T.eq(Fight.SpearHarassSkip(bot, muerta), "missed", "1 s after the miss")
	Stub.time = 244.1
	T.eq(Fight.SpearHarassSkip(bot, muerta), nil, "2 s after: again")

	-- The retreat mode takes over: the hold ends at once (its Think is not paused, his spells are).
	Stub.time = 250
	Fight.SpearOrdered(bot, muerta, "harass")
	T.ok(bot._castHoldUntil ~= nil, "held")
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	Stub.time = 250.1
	Fight.SpearTick(bot)
	T.eq(bot._castHoldUntil, nil, "released on the retreat")
	-- A leave read at the order: no hold.
	bot.GetActiveMode = function()
		return BOT_MODE_NONE
	end
	Stub.time, verdict = 260, "leave"
	Fight.SpearOrdered(bot, muerta, "harass")
	T.eq(bot._castHoldUntil, nil, "no hold while leaving")
	T.eq(count("end=retreat"), 1, "the retreat spear was read when the next one went out")
	T.eq(Fight.SpearHarassSkip(bot, muerta), "leave", "and no harass spear")
	T.eq(bot._huskarHookErr, nil, "no hook error at the end")
	Fight.Read = realRead
end)

T.test("huskar_rules: game 129, a kill needs range and even numbers", function()
	local R = rules()
	-- t=2120: `fight-read verdict=kill why=wins hp=2119 hpr=0.95 floor=733 runDmg=0 runSecs=2.0 dps=489 regen=19
	-- toDie=4.5 toKill=1.5 on=1 enemies=4 creeps=1 near=3 toDieAll=2.5 inRange=true`, then `rule-skip
	-- rule=hard-retreat verdict=kill desire=0.98 hp=0.95 tag=202`. His Life Break gate at 2122: `ours=3 enemies=5`.
	-- Dead at 2127.
	local function at2120(extra)
		return R.FightRead(with({
			health = 2119,
			maxHealth = 2230,
			regen = 19,
			moveSpeed = 335,
			enemies = { { dps = 470, dist = 900, reach = 150, moveSpeed = 300, onUs = true } },
			creepDps = 19,
			creeps = 1,
			toKill = 1.5,
			heroHit = true,
			nearHeroes = 3,
			nearDps = 848,
			targetInRange = true,
		}, extra))
	end
	local read = at2120()
	T.eq(read.verdict, "kill", "t=2120 as the game read it")
	T.near(read.floor, 733.5, 1e-9, "the log's floor=733")
	T.near(read.toDie, 2119 / 470, 1e-9, "the log's toDie=4.5")
	T.near(read.toDieAll, 2119 / 848, 1e-9, "the log's toDieAll=2.5")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98, read.noTarget), 0, "and the hard retreat was skipped")
	-- Five enemy heroes around him and three of ours: no kill verdict, the hard retreat keeps its say, and the floor
	-- counts all of them (1.5 s of 867 a second).
	read = at2120({ foes = 5, ours = 3 })
	T.eq(read.outnumbered, true, "five against three")
	T.eq(read.verdict, "trade", "t=2120 outnumbered: no kill verdict")
	T.near(read.floor, 1300.5, 1e-9, "the floor counts every hero near")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98, read.noTarget), 0.98, "the hard retreat runs")
	T.eq(R.RetreatDesire(read.verdict, 201, 1.0, read.noTarget), 1.0, "its healthy-outnumbered arm too")
	-- One hero short is not outnumbered.
	read = at2120({ foes = 5, ours = 4 })
	T.eq(read.outnumbered, false, "five against four")
	T.eq(read.verdict, "kill", "five against four: the kill read stays")
	T.near(read.floor, 733.5, 1e-9, "and the floor is the one of the heroes on him")
	-- Outnumbered and under that floor: a leave.
	read = at2120({ foes = 5, ours = 3, health = 1200 })
	T.eq(read.verdict, "leave", "1200 HP against five: under the floor")
	T.eq(read.why, "floor", "why")
	-- t=2124: `verdict=kill why=wins hp=1590 hpr=0.71 floor=349 runDmg=0 dps=162 dpsMeas=232 regen=26 toDie=6.8
	-- toKill=3.6 on=1 enemies=4 near=2 toDieAll=6.0 inRange=false`, and the hard retreat skipped again.
	local function at2124(targetInRange)
		return R.FightRead({
			health = 1590,
			maxHealth = 2240,
			regen = 26,
			moveSpeed = 368,
			enemies = { { dps = 162, dist = 900, reach = 150, moveSpeed = 300, onUs = true } },
			measuredLoss = 232.67,
			toKill = 3.6,
			heroHit = true,
			nearHeroes = 2,
			nearDps = 291,
			targetInRange = targetInRange,
		})
	end
	read = at2124(true)
	T.eq(read.verdict, "kill", "t=2124 with the target in range: 3.6 s against 0.75 x 6.0 s")
	T.near(read.toDieAll, 6.0, 1e-9, "the log's toDieAll=6.0")
	read = at2124(false)
	T.eq(read.verdict, "trade", "t=2124 as it was, the target out of range: no kill verdict")
	T.near(read.floor, 349.005, 1e-9, "the log's floor=349")
	T.eq(read.noTarget, false, "a hero is in his reach")
	T.eq(R.RetreatDesire(read.verdict, 202, 0.98, read.noTarget), 0.98, "t=2124: the hard retreat runs")
end)

T.test("huskar_rules: game 129, a trade needs something to hit; outnumbered, the floor counts every hero", function()
	local R = rules()
	-- t=1805: `fight-read verdict=trade why=above-floor hp=645 hpr=0.42 floor=142 runDmg=0 dps=94 dpsMeas=2 regen=35
	-- toDie=10.8 toKill=-1.0 on=1 enemies=5 idle=0.5 near=1 toDieAll=10.8 inRange=false`, then `rule-skip
	-- rule=hp-formula verdict=trade desire=0.70 hp=0.42 tag=533`. Dead at 1808.
	local function at1805(extra)
		return R.FightRead(with({
			health = 645,
			maxHealth = 1536,
			regen = 35,
			moveSpeed = 338,
			enemies = { { dps = 94.67, dist = 900, reach = 150, moveSpeed = 300, onUs = true } },
			measuredLoss = 2,
			heroHit = true,
			nearHeroes = 1,
			nearDps = 94.67,
		}, extra))
	end
	local read = at1805()
	T.eq(read.verdict, "trade", "t=1805 as the game read it")
	T.near(read.floor, 142.005, 1e-9, "the log's floor=142")
	T.near(read.toDie, 645 / 59.67, 1e-9, "the log's toDie=10.8")
	T.eq(read.noTarget, true, "nobody in his reach (the log's toKill=-1.0)")
	-- The game skipped the HP formula here. A hero hits him and he hits nobody: the shared rules decide.
	local desire, rule = R.RetreatDesire(read.verdict, 533, 0.70, read.noTarget)
	T.eq(desire, 0.70, "t=1805: the HP formula keeps its say")
	T.eq(rule, nil, "nothing skipped")
	T.eq(R.RetreatDesire("trade", 144, 1.25, true), 1.25, "over-evasive too")
	desire, rule = R.RetreatDesire("trade", 533, 0.70, false)
	T.eq(desire, 0, "with a hero in his reach the trade overrules it, as before")
	T.eq(rule, "hp-formula", "its name")
	T.eq(R.RetreatDesire("kill", 533, 0.70, true), 0, "the flag is the trade's only")
	-- A hero in his reach, or a lane creep on him: something to hit.
	T.eq(at1805({ toKill = 9 }).noTarget, false, "a hero in his reach")
	T.eq(at1805({ creeps = 1, creepDps = 18 }).noTarget, false, "a creep on him")
	-- The five heroes the log saw, at 120 a second each, around him alone: the floor is 1.5 s of all of them.
	read = at1805({ foes = 5, ours = 1, nearHeroes = 5, nearDps = 600 })
	T.eq(read.outnumbered, true, "five against him")
	T.near(read.floor, 900, 1e-9, "the floor counts the five")
	T.eq(read.verdict, "leave", "t=1805 against five: a leave")
	T.eq(read.why, "floor", "why")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.70, read.noTarget), R.LEAVE_DESIRE, "at 0.98")
	-- With three of ours beside him five are no two-hero deficit: the floor stays on the hero that hits him.
	read = at1805({ foes = 5, ours = 4, nearHeroes = 5, nearDps = 600 })
	T.eq(read.outnumbered, false, "five against four")
	T.near(read.floor, 142.005, 1e-9, "the floor of an even fight")
	T.eq(read.verdict, "trade", "no leave in an even fight")
	-- t=608: `trade why=above-floor hp=556 hpr=0.49 floor=218 runDmg=145 runSecs=2.8 dps=63 dpsMeas=25 regen=11
	-- toDie=10.7 toKill=-1.0 on=1 enemies=1 idle=13.8 near=1` with `rule-skip rule=hp-formula desire=0.96` (the
	-- duel rules' leave); 413 HP at t=611, dead at 614. One hero, so no count helps: nothing to hit does.
	read = R.FightRead({
		health = 556,
		maxHealth = 1128,
		regen = 11,
		moveSpeed = 284,
		enemies = { { dps = 63, dist = 459, reach = 600, moveSpeed = 300, onUs = true } },
		measuredLoss = 25,
		heroHit = true,
		nearHeroes = 1,
		nearDps = 63,
	})
	T.eq(read.verdict, "trade", "t=608 as the game read it")
	T.near(read.runDmg, 145.5, 0.1, "the log's runDmg=145")
	T.near(read.floor, 218.25, 0.2, "the log's floor=218")
	T.eq(read.noTarget, true, "nobody in his reach")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.96, read.noTarget), 0.96, "t=608: the 0.96 retreat runs")
end)

T.test("huskar_rules: game 129, slowed to the minimum a no-exit read with a hero in range is a stand", function()
	local R = rules()
	-- t=2298: `fight-read verdict=leave why=floor hp=1394 hpr=0.60 floor=1534 runDmg=1022 runSecs=4.0 dps=183
	-- dpsMeas=255 regen=34 toDie=5.5 toKill=-1.0 on=1 enemies=4 ms=100 near=1 inRange=false`; dead at 2302.
	local function at2298(extra)
		return R.FightRead(with({
			health = 1394,
			maxHealth = 2323,
			regen = 34,
			moveSpeed = 100,
			enemies = { { dps = 183, dist = 600, reach = 700, moveSpeed = 300, onUs = true } },
			measuredLoss = 255.6,
			heroHit = true,
			nearHeroes = 1,
			nearDps = 183,
		}, extra))
	end
	local read = at2298()
	T.near(read.runDmg, 1022.4, 1e-9, "the log's runDmg=1022")
	T.near(read.floor, 1533.6, 1e-9, "the log's floor=1534")
	-- Nobody was in his reach in that read (nor at t=2394): a stand has nobody to hit, so it stays a leave.
	T.eq(read.verdict, "leave", "t=2298: a leave, nobody in his reach")
	T.eq(read.why, "floor", "why")
	-- t=2300: 23% HP, `target=techies inRange=false`: still nobody in his attack range.
	read = at2298({ health = 534, toKill = 6 })
	T.eq(read.verdict, "leave", "t=2300: a hero in reach but not in range")
	T.eq(read.why, "no-exit", "why")
	-- The same read with that hero in his attack range: he cannot walk at 100, he fights.
	read = at2298({ health = 534, toKill = 6, targetInRange = true })
	T.eq(read.verdict, "stand", "slowed to 100 with a hero in range")
	T.eq(read.why, "slowed", "why")
	T.eq(R.RetreatDesire(read.verdict, 533, 0.9), 0, "no HP retreat in it")
	T.eq(R.HitsBack(read.verdict, 0, 0), true, "he attacks")
	-- Above the walk-out damage it is not a stand, slowed or not.
	read = at2298({ toKill = 6, targetInRange = true })
	T.eq(read.verdict, "leave", "60% HP, above the walk-out damage: the floor's leave")
	T.eq(read.why, "floor", "why")
	-- 150 is the line.
	T.eq(at2298({ health = 534, toKill = 6, targetInRange = true, moveSpeed = 150 }).why, "slowed", "at 150")
	read = at2298({ health = 534, toKill = 6, targetInRange = true, moveSpeed = 151 })
	T.eq(read.verdict, "leave", "at 151 he walks")
	T.eq(read.why, "no-exit", "why")
	-- Rooted keeps its own name.
	T.eq(at2298({ health = 534, toKill = 6, targetInRange = true, rooted = true }).why, "cornered", "rooted")
end)

T.test("huskar_rules: game 129, the lane against two heroes", function()
	local R = rules()
	-- t=167: `fight-read verdict=trade why=above-floor hp=451 hpr=0.54 floor=250 runDmg=0 dps=44 dpsMeas=16 regen=13
	-- toDie=14.1 toKill=-1.0 on=1 enemies=2 ms=211 lane=true near=1`: under the 60% line with two heroes there, the
	-- second one past 900.
	local function at167(nearHeroes)
		return R.FightRead({
			health = 451,
			maxHealth = 836,
			regen = 13,
			moveSpeed = 211,
			laning = true,
			enemies = { { dps = 45, dist = 900, reach = 150, moveSpeed = 300, onUs = true } },
			measuredLoss = 16,
			heroHit = true,
			nearHeroes = nearHeroes,
			nearDps = 45,
		})
	end
	local read = at167(1)
	T.eq(read.verdict, "trade", "t=167 as the game read it: one hero within 900")
	T.near(read.toDie, 451 / 32, 1e-9, "the log's toDie=14.1")
	T.eq(R.NEAR_RADIUS, 1200, "the count reaches 1200 now")
	read = at167(2)
	T.eq(read.verdict, "leave", "t=167 with the second hero counted")
	T.eq(read.why, "early-two", "why")
	T.eq(read.laning, true, "the read says it is the laning stage")
	-- t=173: `verdict=trade hp=527 hpr=0.63 floor=250 ... near=2`: back over the line he walked in again, and was
	-- at 40% a second later. After an early leave he stays out under 75% while the two are near.
	local function at173(health, nearHeroes)
		return R.FightRead({
			health = health,
			maxHealth = 836,
			regen = 12,
			moveSpeed = 290,
			laning = true,
			enemies = { { dps = 47, dist = 500, reach = 550, moveSpeed = 300, onUs = true } },
			toKill = 17.1,
			heroHit = true,
			nearHeroes = nearHeroes or 2,
			nearDps = 88,
		})
	end
	T.eq(at173(527).verdict, "trade", "t=173 as the game read it")
	local state = {}
	T.eq(R.Settle(state, 167, at167(2), 2), "leave", "t=167: the early leave")
	T.eq(state.leave.early, true, "marked as an early leave")
	local verdict, why = R.Settle(state, 173, at173(527), 2)
	T.eq(verdict, "leave", "t=173: 63% with both still near, he stays out")
	T.eq(why, "held", "held")
	-- For 20 s at most.
	state = {}
	R.Settle(state, 167, at167(2), 2)
	T.eq(R.Settle(state, 187, at173(527), 2), "trade", "20 s after the early leave began it is over")
	-- A leave on the floor has no such bar: 6 s later, above twice its floor, it is over.
	T.eq(R.Settle({ leave = { start = 167, at = 167, floor = 250 } }, 173, at173(527), 2), "trade", "a floor leave")
	-- At 80%, or with one of the two gone, the early leave is over.
	state = {}
	R.Settle(state, 167, at167(2), 2)
	T.eq(R.Settle(state, 173, at173(669), 2), "trade", "80%: back in")
	T.eq(state.leave, nil, "the leave is over")
	state = {}
	R.Settle(state, 167, at167(2), 2)
	T.eq(R.Settle(state, 173, at173(527, 1), 1), "trade", "one hero left near")
	-- t=436-438: `hit-back verdict=trade target=creep_goodguys_ranged kind=creep spear=yes hp=767 floor=342 creeps=5
	-- allyCreeps=0` with two heroes 680 away; 96% to 59% in two seconds, dead at 444.
	local function at437(extra)
		return R.FightRead(with({
			health = 767,
			maxHealth = 1066,
			regen = 7,
			moveSpeed = 335,
			laning = true,
			enemies = { laner(60, false), laner(60, false) },
			creepDps = 90,
			creeps = 5,
			allyCreeps = 0,
			heroHit = true,
			nearHeroes = 2,
			nearDps = 120,
		}, extra))
	end
	read = at437()
	T.eq(read.verdict, "leave", "t=437: two heroes and their wave on him, no wave of ours")
	T.eq(read.why, "lane-wave", "why")
	T.eq(R.HitsBack(read.verdict, 5, 0), false, "no hit-back on the creeps")
	state = {}
	R.Settle(state, 437, read, 2)
	T.eq(state.leave.early, true, "an early leave too")
	-- With a wave of ours, or against one hero, he lanes and hits the creeps back as before (game df7ed7d).
	read = at437({ allyCreeps = 3 })
	T.eq(read.verdict, "trade", "a wave of ours is there")
	read = at437({ allyCreeps = NONE })
	T.eq(read.verdict, "trade", "our creeps not counted: no lane-wave leave")
	read = at437({ enemies = { laner(60, false) }, nearHeroes = 1, nearDps = 60 })
	T.eq(read.verdict, "trade", "one hero and the wave")
	T.eq(R.HitsBack(read.verdict, 5, 0), true, "he hits the creeps back")
	T.eq(at437({ laning = false }).verdict, "trade", "after the laning stage")
	-- t=436: `enemies=0 near=0 creeps=1`: no hero in sight, both seen a moment before (foes).
	read = at437({ enemies = {}, heroHit = false, nearHeroes = 0, nearDps = 0, foes = 2, creeps = 1, creepDps = 18 })
	T.eq(read.verdict, "leave", "t=436: two heroes just out of sight and a creep on him")
	T.eq(read.why, "lane-wave", "why")
	T.eq(at437({ enemies = {}, heroHit = false, nearHeroes = 0, nearDps = 0, foes = 1 }).verdict, "trade", "one")
end)

T.test("huskar_rules: game 130, a fast loss to two heroes in lane is a leave before the 60% line", function()
	local R = rules()
	-- t=402: `fight-read verdict=trade why=above-floor hp=844 hpr=0.79 floor=250 runDmg=0 runSecs=0.0 dps=94 dpsMeas=8
	-- regen=6 toKill=-1.0 on=1 enemies=1 ms=290 lane=true near=1 ours=1 foes=2 noTarget=true`: Shadow Demon on him from
	-- outside his reach, Muerta just out of sight. 54% two seconds later (t=404 `leave why=early-two`), dead at 408.
	local function at402(extra)
		return R.FightRead(with({
			health = 844,
			maxHealth = 1068,
			regen = 6,
			moveSpeed = 290,
			laning = true,
			enemies = { { dps = 94, dist = 700, reach = 500, moveSpeed = 300, onUs = true } },
			measuredLoss = 8,
			heroHit = true,
			nearHeroes = 1,
			nearDps = 94,
			ours = 1,
			foes = 2,
		}, extra))
	end
	local read = at402()
	T.eq(read.verdict, "leave", "t=402: 79% with the 60% line 2.3 s of his loss away")
	T.eq(read.why, "early-fast", "why")
	T.near(read.net, 88, 1e-9, "net: 94 less 6 regen")
	T.near(read.runDmg, 0, 1e-9, "the log's runDmg=0: she hits him from outside her reach")
	T.near(read.floor, 250, 1e-9, "the log's floor=250")
	-- What it needs: two heroes around, one on him, none in his reach, a fast loss, the laning stage.
	T.eq(at402({ foes = 1 }).verdict, "trade", "one hero around")
	T.eq(at402({ toKill = 10 }).verdict, "trade", "a hero in his reach: a trade")
	T.eq(at402({ laning = false }).verdict, "trade", "after the laning stage")
	T.eq(at402({ health = 1068 }).verdict, "trade", "full HP: 804 after 3 s is over the line")
	local slow = at402({ enemies = { { dps = 46, dist = 700, reach = 500, moveSpeed = 300, onUs = true } } })
	T.eq(slow.verdict, "trade", "40 a second is under 5% of his max HP a second")
	local notOn = at402({ enemies = { { dps = 94, dist = 700, reach = 500, moveSpeed = 300, onUs = false } } })
	T.eq(notOn.verdict, "trade", "nobody on him yet (t=398: on=0)")
	-- t=399: `hp=859 hpr=0.80 dps=94 dpsMeas=8 regen=5 on=1 enemies=2 near=2 foes=2`: the first read it fires on.
	read = at402({ health = 859, maxHealth = 1074, regen = 5, nearHeroes = 2, nearDps = 188 })
	T.eq(read.why, "early-fast", "t=399 at 80%")
	-- An early leave: he stays out under 75% while both are near (game 129 t=173), at most 20 s.
	local state = {}
	T.eq(R.Settle(state, 402, at402(), 2), "leave", "t=402: the leave")
	T.eq(state.leave.early, true, "an early leave")
	local quiet = at402({ health = 750, enemies = { { dps = 94, dist = 900, reach = 500, onUs = false } } })
	T.eq(quiet.verdict, "trade", "t=406 read alone: nobody on him")
	local verdict, why = R.Settle(state, 406, quiet, 2)
	T.eq(verdict, "leave", "t=406: 70% with both near, he stays out")
	T.eq(why, "held", "held")
	-- The rules before it keep their names: under 60% it is early-two.
	T.eq(at402({ health = 600 }).why, "early-two", "56%")
end)

T.test("huskar_rules: game 130, a leave that does not walk", function()
	local R = rules()
	-- t=493-502: `[SHy-STUCK] t=500 huskar mode=retreat/0.98 action=2 moved=66 path=68` (over 8 s), the same xy 3.5 s
	-- before his death, 818 from the enemy tower.
	T.eq(R.LeaveStuck("leave", 66 / 8, 1.0, false), true, "8 units in a second of a leave")
	T.eq(R.LeaveStuck("leave", 290, 1.0, false), false, "walking")
	T.eq(R.LeaveStuck("leave", 0, 1.0, true), false, "rooted or stunned: an order cannot walk him")
	T.eq(R.LeaveStuck("trade", 0, 1.0, false), false, "not a leave, not retreating")
	T.eq(R.LeaveStuck("leave", 0, 0.5, false), false, "too short to tell")
	-- t=494-499: the retreat mode ran from 96% HP in a trade read (`fight-read verdict=trade ... mode=4`), the leave
	-- began at 49%. The retreat mode with something on him is watched too.
	T.eq(R.LeaveStuck("trade", 0, 1.0, false, true), true, "t=494: a trade in retreat mode, standing still")
	T.eq(R.LeaveStuck("kill", 0, 1.0, false, true), true, "any read with something on him")
	T.eq(R.LeaveStuck("clear", 0, 1.0, false, true), false, "nothing on him (at the fountain): no walk")
	T.eq(R.LeaveStuck("stand", 0, 1.0, false, true), false, "a stand fights")
	T.eq(R.LeaveWatched(nil, true), false, "no read")
end)

T.test("huskar_rules: game 130, no solo Life Break alone into two hidden heroes (t=3478)", function()
	local R = rules()
	-- t=3478: `life-break cast why=solo target=lina hp=2680 hpAfter=1500 floor=1136 entryDps=325 toKill=7.2
	-- verdict=clear ours=1 enemies=1 tower=0 others=0 solo=yes`, `commit-end why=second-hero` the same second and
	-- `[SHy-DANGER] t=3480 huskar death alone=yes enemies=3 missing=2`: Lina blinked in (`blink-initiate target=huskar
	-- allies=2`), Visage and Muerta came out of the fog. Level 3 Life Break costs 44% of his HP (datafeed hero_id=59).
	local function at3478(extra)
		return R.EntryGate(with({
			verdict = "clear",
			health = 2680,
			cost = 2680 * 0.44,
			entryDps = 325,
			regen = 22,
			enemies = 1,
			ours = 1,
			others = 0,
			toKill = 7.2,
			late = true,
			armlet = true,
		}, extra))
	end
	local ok, why, floor, hpAfter, _, solo = at3478()
	T.eq(ok, true, "as the game read it")
	T.eq(why, "solo", "why")
	T.near(floor, 1136.25, 1e-9, "the log's floor=1136")
	T.near(hpAfter, 1500.8, 1e-9, "the log's hpAfter=1500")
	ok, why, floor, hpAfter, _, solo = at3478({ hidden = 2, alliesNear = 0 })
	T.eq(ok, false, "two hidden heroes that could be there and none of ours: no jump")
	T.eq(why, "solo-hidden", "why")
	T.eq(solo, "hidden", "solo")
	-- hpAfter is over the floor: a no to the solo rule alone would have jumped on the floor (`why=above-floor`).
	T.ok(hpAfter > floor, "the floor alone would have let it go")
	-- The maintainer's rule stands against a real solo target (2026-12-13: "i think huskar can solo or 1v2").
	T.eq(select(2, at3478({ hidden = 1, alliesNear = 0 })), "solo", "one more out of sight: 1v2")
	T.eq(select(2, at3478({ hidden = 2, alliesNear = 1 })), "solo", "an ally near (t=3137: ours=2)")
	T.eq(select(2, at3478({ hidden = 2, alliesNear = 0, toKill = 2 })), "kill", "a kill within 2.5 s still goes")
	T.eq(select(2, at3478({ hidden = 2, alliesNear = 0, verdict = "stand" })), "stand", "a stand still jumps")
	-- t=3752: `cast why=solo target=lina hp=2896 hpAfter=1621 floor=921 toKill=5.8 ours=1 enemies=1`, a second hero 3.1 s
	-- later and no kill: the same no with two hidden.
	ok, why = R.EntryGate({
		verdict = "kill",
		health = 2896,
		cost = 2896 * 0.44,
		entryDps = 272,
		enemies = 1,
		ours = 1,
		toKill = 5.8,
		late = true,
		armlet = true,
		hidden = 2,
		alliesNear = 0,
	})
	T.eq(ok, false, "t=3752 alone with two hidden")
	T.eq(why, "solo-hidden", "why")
	-- Before 15:00 without an Armlet the solo rule is off, and the floor decides as before.
	T.eq(select(2, at3478({ late = false, armlet = false, hidden = 2, alliesNear = 0 })), "above-floor", "early")
end)

T.test("huskar_fight: game 130, the gate counts the heroes in the fog, a stuck leave walks", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 3478 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	bot._maxHp, bot._hp = 4000, 2680
	bot.GetHealthRegen = function()
		return 22
	end
	bot.GetEstimatedDamageToTarget = function()
		return 300
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	local lina = enemies[1]
	local far = lina._loc
	lina._loc = bot._loc
	lina._maxHp, lina._hp = 1500, 1500
	lina.GetEstimatedDamageToTarget = function()
		return 325 * 3
	end
	local allies = Stub.teams[GetTeam()]
	for slot = 2, 5 do
		allies[slot]._loc = far
	end
	-- Visage and Muerta (enemies 2 and 3) are out of sight; they were seen 6 s ago 800 from him.
	local spot = Vector(bot._loc.x + 800, bot._loc.y, 0)
	local hiddenIds = { [enemies[2]:GetPlayerID()] = true, [enemies[3]:GetPlayerID()] = true }
	local lastSeen = GetHeroLastSeenInfo
	GetHeroLastSeenInfo = function(pid)
		if hiddenIds[pid] then
			return { { location = spot, time_since_seen = 6 } }
		end
		return lastSeen(pid)
	end
	local lifeBreak = bot:GetAbilityByName("huskar_life_break")
	lifeBreak.IsTrained = function()
		return true
	end
	lifeBreak.GetLevel = function()
		return 3
	end
	T.eq(Fight.LifeBreakGate(bot, lina, lifeBreak), false, "t=3478: alone, two heroes in the fog")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	T.eq(bot._huskarReadErr, nil, "no read error")
	T.ok(printed("huskar life-break skip why=solo-hidden target="), "the skip line")
	T.ok(printed("ours=1 enemies=1 tower=0 others=0 solo=hidden aegis=no hidden=2 alliesNear=0"), "its counts")
	-- An ally comes: the solo rule goes.
	Stub.time = 3479
	allies[2]._loc = bot._loc
	T.eq(Fight.LifeBreakGate(bot, lina, lifeBreak), true, "an ally near")
	T.ok(printed("huskar life-break cast why=solo target="), "the cast line")
	T.ok(printed("solo=yes aegis=no hidden=2 alliesNear=1"), "its counts")
	-- Alone again, one of the two seen far away a moment ago: 1v2, the solo rule goes.
	Stub.time = 3480
	allies[2]._loc = far
	hiddenIds[enemies[3]:GetPlayerID()] = nil
	T.eq(Fight.LifeBreakGate(bot, lina, lifeBreak), true, "one hidden")
	T.ok(printed("solo=yes aegis=no hidden=1 alliesNear=0"), "its counts")
	T.eq(bot._huskarHookErr, nil, "no hook error at the end")
	-- Game 130 t=493-502: a leave that does not walk. Laning stage, 200 HP under the 250 lane floor, a hero on him
	-- from 700 (outside his reach): a leave on the floor.
	bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 500 })
	Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	bot._maxHp, bot._hp = 1000, 200
	local shadowDemon = Stub.teams[GetOpposingTeam()][1]
	shadowDemon._loc = Vector(bot._loc.x + 700, bot._loc.y, 0)
	shadowDemon.GetAttackTarget = function()
		return bot
	end
	shadowDemon.GetEstimatedDamageToTarget = function()
		return 300
	end
	local moveTo = nil
	bot.Action_MoveToLocation = function(_, loc)
		moveTo = loc
	end
	T.eq(Fight.LeaveWalk(bot), false, "t=500: the leave starts, nothing to tell yet")
	T.eq(bot._huskarRead.verdict, "leave", "the read leaves")
	Stub.time = 501
	T.eq(Fight.LeaveWalk(bot), true, "t=501: a second without a step: his own walk")
	T.eq(moveTo, Fu.GetTeamFountain(), "to the fountain")
	T.ok(printed("[SHy-HUSKAR] t=501 huskar leave-stuck moved=0 secs=1.0 hp=200 verdict=leave why=floor"), "the line")
	Stub.time = 501.5
	moveTo = nil
	T.eq(Fight.LeaveWalk(bot), true, "the walk runs 1.5 s")
	T.eq(moveTo, Fu.GetTeamFountain(), "ordered again")
	Stub.time = 502.6
	bot._loc = Vector(bot._loc.x - 300, bot._loc.y, 0)
	T.eq(Fight.LeaveWalk(bot), false, "the walk is over")
	T.ok(printed("[SHy-HUSKAR] t=503 huskar leave-walk-result moved=300 secs=1.6 hp=200 verdict=leave"), "its result")
	Stub.time = 503.7
	bot._loc = Vector(bot._loc.x - 300, bot._loc.y, 0)
	T.eq(Fight.LeaveWalk(bot), false, "walking now: no order")
	T.eq(bot._huskarHookErr, nil, "no hook error in the walk")
	-- t=494-499: retreat mode (an enemy tower rule) at 95% HP, a trade read with an enemy creep on him and no hero near,
	-- standing still: his own walk starts a second in, not when the leave began at 49%.
	bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 494 })
	Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	bot._maxHp, bot._hp = 1070, 1018
	bot.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	local creep = Stub.newUnit({ name = "npc_dota_creep_lane", team = GetOpposingTeam(), loc = bot._loc, maxHp = 550 })
	creep.GetAttackDamage = function()
		return 20
	end
	creep.GetAttackTarget = function()
		return bot
	end
	local creepsOn = { creep }
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and creepsOn or {}
	end
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	moveTo = nil
	bot.Action_MoveToLocation = function(_, loc)
		moveTo = loc
	end
	T.eq(Fight.LeaveWalk(bot), false, "t=494: watched from here")
	T.eq(bot._huskarRead.verdict, "trade", "a trade read")
	Stub.time = 495
	T.eq(Fight.LeaveWalk(bot), true, "t=495: a second in retreat mode without a step")
	T.ok(printed("[SHy-HUSKAR] t=495 huskar leave-stuck moved=0 secs=1.0 hp=1018 verdict=trade"), "the line")
	T.ok(moveTo ~= nil, "his own walk")
	-- Nothing on him any more (the creep is gone, no hero near): no walk of his own, the watch is over.
	Stub.time = 496
	creepsOn = {}
	moveTo = nil
	T.eq(Fight.LeaveWalk(bot), false, "nothing on him")
	T.eq(bot._huskarRead.verdict, "clear", "clear")
	T.eq(moveTo, nil, "no order")
	T.eq(bot._huskarWalk, nil, "the watch is over")
	T.eq(bot._huskarHookErr, nil, "no hook error at the end")
end)

T.test("huskar_fight: game 129, the read's numbers, a trade with nothing to hit, the jump in a stand", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 1805 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	bot._maxHp, bot._hp = 1536, 645
	local enemies = Stub.teams[GetOpposingTeam()]
	local allies = Stub.teams[GetTeam()]
	local far = enemies[1]._loc
	local beside = allies[2]._loc
	for slot = 2, 5 do
		allies[slot]._loc = far
	end
	-- t=1805: alone, one enemy hero 1000 away hits him (284 over the engine's 3 s), outside his reach.
	local estimates = { 284, 600, 600, 600, 0 }
	for slot, enemy in ipairs(enemies) do
		enemy.GetEstimatedDamageToTarget = function()
			return estimates[slot]
		end
	end
	local enemy = enemies[1]
	enemy._loc = bot._loc + Vector(1000, 0, 0)
	enemy.GetAttackTarget = function()
		return bot
	end
	local inner = 0.70
	local wrapped = Fight.WrapRetreat(function()
		bot._retreatLineNow = 533
		return inner
	end)
	T.eq(wrapped(), 0.70, "t=1805: hit by a hero he cannot reach, the HP formula keeps its say")
	T.eq(bot._huskarReadErr, nil, "the read ran without an error")
	T.eq(bot._huskarRead.verdict, "trade", "verdict")
	T.eq(bot._huskarRead.noTarget, true, "nothing to hit")
	T.ok(printed("huskar fight-read verdict=trade why=above-floor hp=645 hpr=0.42 floor=142 "), "the log's line")
	T.ok(printed("ours=1 foes=1 noTarget=true"), "its new fields")
	T.ok(not printed("huskar rule-skip"), "no rule was skipped")
	-- The same hero in his reach: a trade that overrules the HP formula, as before.
	Stub.time = 1806
	enemy._loc = bot._loc
	T.eq(wrapped(), 0, "a hero in his reach: the trade overrules the HP formula")
	T.eq(bot._huskarRead.noTarget, false, "something to hit")
	T.ok(printed("huskar rule-skip rule=hp-formula verdict=trade"), "the rule-skip line")
	-- Three more enemy heroes 1000 away, 200 a second each: four around him alone. The floor counts them all
	-- (1.5 s of 694 a second) and 645 HP is under it.
	Stub.time = 1807
	for slot = 2, 4 do
		enemies[slot]._loc = bot._loc + Vector(1000, 0, 0)
	end
	T.eq(wrapped(), 0.98, "four against him alone: a leave")
	T.eq(bot._huskarRead.verdict, "leave", "verdict")
	T.eq(bot._huskarRead.why, "floor", "why")
	T.eq(bot._huskarRead.outnumbered, true, "outnumbered")
	T.eq(bot._huskarRead.nearHeroes, 4, "four enemy heroes within 1200")
	T.ok(printed("ours=1 foes=4 noTarget=false"), "its counts")
	-- Two of ours beside him: four against three is no two-hero deficit, and the floor is the one hero's again
	-- (10 s later: the leave is no longer held).
	Stub.time = 1817
	allies[2]._loc = beside
	allies[3]._loc = beside
	T.eq(wrapped(), 0, "four against three: a trade")
	T.eq(bot._huskarRead.verdict, "trade", "verdict")
	T.eq(bot._huskarRead.outnumbered, false, "not outnumbered")
	T.ok(printed("ours=3 foes=4 noTarget=false"), "its counts")
	T.eq(Fight.StandTarget(bot), nil, "no stand: no stand target")
	-- Slowed to 100 with 1000 a second on him from the hero in his range: a stand, and the jump goes in it.
	Stub.time = 1820
	estimates[1] = 3000
	bot.GetCurrentMovementSpeed = function()
		return 100
	end
	T.eq(wrapped(), 0, "the stand gives no HP retreat")
	T.eq(bot._huskarRead.verdict, "stand", "verdict")
	T.eq(bot._huskarRead.why, "slowed", "why")
	T.eq(Fight.StandTarget(bot), enemy, "the stand's hero")
	local lifeBreak = Stub.newAbility("huskar_life_break", bot, true)
	T.eq(Fight.LifeBreakGate(bot, enemy, lifeBreak), true, "Life Break goes in a stand, four against three")
	T.ok(printed("huskar life-break cast why=stand target="), "the cast line")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	T.eq(bot._huskarReadErr, nil, "no read error at the end")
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

T.test("huskar_fight: he hits the creeps back, the last will reports the read's stand", function()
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
	-- The last will does not start a stand (game 128 t=891, 1441, 2799: it fired at 44-49% HP in a trade or a
	-- kill read, on raw HP samples that hold his Life Break cost, and the stand it forced turned retreats off).
	Stub.time = 302
	T.eq(Fight.LastWill(bot, { ttd = 1.02 }), true, "the last will is still his own line")
	T.eq(bot._huskarRead.verdict, "trade", "the read is not changed")
	T.ok(printed("[SHy-CORNERED] t=302 huskar last-will-skip why=trade ttd=1.02"), "the last-will-skip line")
	T.eq(Fight.HitBack(bot), false, "no stand: no order of his own with a wave of ours")
	T.eq(ordered, nil, "no order")
	-- A stand comes from the read: a hero in his attack range that dies before he does (2000 a second on its
	-- 1000 HP against 600 HP under 1000 a second).
	Stub.time = 306
	local enemy = Stub.teams[GetOpposingTeam()][1]
	local far = enemy._loc
	enemy._loc = bot._loc
	enemy.GetAttackTarget = function()
		return bot
	end
	enemy.GetEstimatedDamageToTarget = function()
		return 3000
	end
	bot.GetEstimatedDamageToTarget = function()
		return 6000
	end
	-- His last attack was 56 s ago.
	bot.GetLastAttackTime = function()
		return 340
	end
	T.eq(Fight.LastWill(bot, { ttd = 0.4 }), true, "the last will in a stand")
	T.eq(bot._huskarRead.verdict, "stand", "the read's stand")
	T.eq(bot._huskarRead.why, "takes-one", "its why")
	T.ok(printed("[SHy-CORNERED] t=306 huskar last-will-stand why=takes-one ttd=0.40"), "the last-will-stand line")
	T.eq(Fight.HitBack(bot), true, "he hits back in the stand")
	T.eq(ordered, enemy, "the hero he kills, not the creep")
	T.ok(printed("huskar hit-back verdict=stand"), "the stand's hit-back line")
	Stub.time = 307.5
	T.eq(Fight.Read(bot).verdict, "stand", "still a stand")
	-- The hero is gone: the stand is over at once, and its result line has the idle time inside the stand (game
	-- 128 t=259: idleMax=89.9 for a 2.4 s stand).
	Stub.time = 308
	enemy._loc = far
	T.eq(Fight.Read(bot).verdict, "trade", "over when nobody is in range")
	T.ok(
		printed(
			"huskar fight-read-result verdict=stand secs=2.0 hpStart=600 hpEnd=600 died=no kills=0 idleMax=1.5 why=takes-one"
		),
		"the stand's result line, idleMax clipped to the stand"
	)
	T.eq(bot._huskarReadErr, nil, "no read error at the end")
	-- Under Break his passive is off: no stand, and a line of its own (the shared rules run him).
	Stub.time = 310
	bot.HasModifier = function(_, name)
		return name == "modifier_viper_viper_strike_slow"
	end
	T.eq(Fight.LastWill(bot, { ttd = 0.9 }), true, "under Break the last will is still his own line")
	T.eq(bot._huskarRead.verdict, "generic", "no stand under Break")
	T.ok(printed("t=310 huskar last-will-skip why=break"), "the last-will-skip line")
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

T.test("huskar_fight: the Life Break gate counts every hero at the target (game 128 t=2798)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", time = 2798 })
	local Fight = require(GetScriptDirectory() .. "/lib/systems/huskar_fight")
	local function printed(text)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				return true
			end
		end
		return false
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	local far = enemies[1]._loc
	local estimate = 0
	for _, enemy in ipairs(enemies) do
		enemy._loc = bot._loc
		enemy.GetEstimatedDamageToTarget = function()
			return estimate
		end
	end
	-- Two of ours are elsewhere: he and two allies against five.
	local allies = Stub.teams[GetTeam()]
	allies[4]._loc = far
	allies[5]._loc = far
	local lifeBreak = Stub.newAbility("huskar_life_break", bot, true)
	T.eq(Fight.LifeBreakGate(bot, enemies[1], lifeBreak), false, "five enemy heroes at the target, three of ours")
	T.eq(bot._huskarHookErr, nil, "no hook error")
	T.eq(bot._huskarReadErr, nil, "no read error")
	T.ok(printed("huskar life-break skip why=outnumbered"), "the skip line")
	T.ok(printed("verdict=clear ours=3 enemies=5 tower=0"), "its counts: nobody was on him yet")
	-- Three against two, each enemy hero worth 100 a second: 300 in full is a floor of 1125, and 680 HP after the
	-- cost is under it (shared by three as before game 128, the floor was 375 and he jumped).
	Stub.time = 2802
	enemies[4]._loc = far
	enemies[5]._loc = far
	allies[3]._loc = far
	estimate = 300
	T.eq(Fight.LifeBreakGate(bot, enemies[1], lifeBreak), false, "three heroes' damage in full, one hero short")
	T.ok(printed("huskar life-break skip why=floor"), "the skip line")
	T.ok(printed("hpAfter=680 floor=1125 entryDps=300"), "the full entry damage")
	T.ok(printed("ours=2 enemies=3 tower=0 others=0 solo=enemies aegis=no"), "its counts")
	-- Three against three from full HP (build 77ed2d5): the floor is capped at 0.8 of what a full-HP jump leaves
	-- (0.8 x 1000 x 0.68), so an even fight is a jump.
	Stub.time = 2806
	allies[3]._loc = allies[2]._loc
	T.eq(Fight.LifeBreakGate(bot, enemies[1], lifeBreak), true, "an even fight from full HP")
	T.ok(printed("huskar life-break cast why=above-floor"), "the cast line")
	T.ok(
		printed("hpAfter=680 floor=544 entryDps=300") or printed("hpAfter=680 floor=543 entryDps=300"),
		"the capped floor (544, less a rounding)"
	)
	-- One of the three is hitting a creep: it counts with its plain attacks (none in the stub), not its estimate.
	-- Three against two at 80 a second each: 240 is a floor of 900 (no jump), 160 is one of 600 (a jump).
	Stub.time = 2808
	allies[3]._loc = far
	estimate = 240
	local creep = Stub.newUnit({ name = "npc_dota_creep_lane", team = GetTeam(), loc = bot._loc, maxHp = 550 })
	creep.IsCreep = function()
		return true
	end
	enemies[3].GetAttackTarget = function()
		return creep
	end
	T.eq(Fight.LifeBreakGate(bot, enemies[1], lifeBreak), true, "the hero at the creep is not in the estimate")
	T.ok(printed("hpAfter=680 floor=600 entryDps=160"), "two heroes' 160 a second")
	enemies[3].GetAttackTarget = nil
	allies[3]._loc = allies[2]._loc
	-- Nothing to fear from them: the jump goes.
	Stub.time = 2810
	estimate = 0
	T.eq(Fight.LifeBreakGate(bot, enemies[1], lifeBreak), true, "three against three with no damage waiting")
	T.ok(printed("huskar life-break cast why=above-floor"), "the cast line")
	T.eq(bot._huskarHookErr, nil, "no hook error at the end")
end)
