-- bots/lib/systems/push_rules.lua: a pushing bot that meets the enemy wave at our own base hits it instead of the hurt
-- wait (PushRules.GatherAct ownBase, PushRules.GatherOwnBase; #12, live game on build 38657b6 t=3344-3354).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(act, why)
	return tostring(act) .. "/" .. tostring(why)
end

T.test("gather act at our own base: Huskar hits the wave at HP 0.31 (live game 38657b6 t=3345)", function()
	local R = rules()
	-- t=3345: one Radiant creep on him, HP 0.31, toDie 73.1, no enemy hero, no enemy tower, at 3674,2939 in front of
	-- Dire's mid barracks. Was `act=wait why=low`.
	local s = { heroesNear = 0, creepsOnMe = 1, underTower = false, hp = 0.31, toDie = 73.1, ownBase = true }
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "own base: hit the wave whatever the HP ratio")
	-- t=3346 / t=3348: nothing on him any more, the wait's hold (1.2s) and then its spot (2.3s) ran: was why=hold / spot.
	s.creepsOnMe, s.toDie, s.hp, s.waitAge = 0, 99, 0.32, 1.2
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "no 2s hold at our own base")
	s.waitAge, s.spotHolding = 2.3, true
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "no step-out spot at our own base")
	-- The latch below GATHER_CREEP_MIN_HP: kept at our own base.
	s.waitAge, s.spotHolding, s.latched = nil, false, true
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "the latched creep stays the target")
end)

T.test("gather act at our own base: the old rules where they still apply", function()
	local R = rules()
	-- Same numbers away from our base: the hurt wait as before.
	local s = { heroesNear = 0, creepsOnMe = 1, underTower = false, hp = 0.31, toDie = 73.1, ownBase = false }
	T.eq(pair(R.GatherAct(s)), "wait/low", "not our base: too hurt to trade")
	s.creepsOnMe, s.toDie, s.waitAge = 0, 99, 1.2
	T.eq(pair(R.GatherAct(s)), "wait/hold", "not our base: the hold runs")
	-- An enemy hero within 1000: the push's hero rules first, even at our base.
	s = { heroesNear = 1, creepsOnMe = 1, hp = 0.31, toDie = 73.1, ownBase = true }
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "a hero near: the push's hero rules")
	-- The creeps kill the bot within GATHER_OWN_BASE_MIN_SECONDS: the hurt wait still steps out.
	s = { heroesNear = 0, creepsOnMe = 6, hp = 0.1, toDie = R.GATHER_OWN_BASE_MIN_SECONDS - 0.5, ownBase = true }
	T.eq(pair(R.GatherAct(s)), "wait/low", "dies to the wave: steps out")
	s.toDie = R.GATHER_OWN_BASE_MIN_SECONDS
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "at the floor: hits")
end)

T.test("own base: a creep or the bot near our T3 / barracks / T4 / Ancient, no hero or enemy tower", function()
	local R = rules()
	local range = R.GATHER_OWN_BASE_RANGE
	-- Huskar at 3674,2939 is about 1260 from the base-assign rim point 4450,3935 (Dire mid T3 / barracks).
	T.ok(R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, creepDist = 1500, botDist = 1262 }), "Huskar's spot")
	T.ok(
		R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, creepDist = range, botDist = 2000 }),
		"the creep at the edge"
	)
	T.ok(R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, creepDist = 2000, botDist = range }), "the bot at the edge")
	T.ok(
		not R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, creepDist = range + 1, botDist = range + 1 }),
		"out in a lane"
	)
	T.ok(not R.GatherOwnBase({ heroesNear = 1, enemyTowers = 0, creepDist = 500, botDist = 500 }), "a hero within 1600")
	T.ok(
		not R.GatherOwnBase({ heroesNear = 0, enemyTowers = 1, creepDist = 500, botDist = 500 }),
		"an enemy tower near"
	)
	T.ok(not R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0 }), "no building read")
end)
