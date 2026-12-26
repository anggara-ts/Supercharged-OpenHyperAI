-- bots/lib/systems/tower_hold_rules.lua (PR #327, game 242): the out / hold band the push's tower holds share, the creep
-- skip while a bot is held out of a tower, and Push's helpers for both on the stub.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_shadow_demon" })
	return require(GetScriptDirectory() .. "/lib/systems/tower_hold_rules")
end

-- Game 242 t=761-763: Shadow Demon at -419,-636, about 1010 from the Radiant mid T1 (-1234,-1232) of reach 868, printed
-- `tower-no-creep-hold act=out` / `act=hold` about 9 times in 3 s across the old line at the reach + 150 (1018).
T.test("tower hold band: no flicker across the old reach + 150 line (game 242 t=761)", function()
	local R = rules()
	local reach = 868
	T.eq(R.Band({ dist = 1010, reach = reach }), "hold", "142 past the reach, no act yet: hold")
	T.eq(R.Band({ dist = 1010, reach = reach, prev = "hold", prevAge = 2 }), "hold", "holding: stays")
	T.eq(
		R.Band({ dist = 1010, reach = reach, prev = "out", prevAge = 2 }),
		"out",
		"stepping out: on to the reach + 250"
	)
	T.eq(R.Band({ dist = 1130, reach = reach, prev = "out", prevAge = 2 }), "hold", "past the reach + 250: hold")
	T.eq(R.Band({ dist = 950, reach = reach, prev = "hold", prevAge = 2 }), "out", "nearer than the reach + 100: out")
	local act, turn = R.Band({ dist = 950, reach = reach, prev = "hold", prevAge = 0.5 })
	T.eq(act, "hold", "a hold younger than 1.5 s stays")
	T.eq(turn, "dwell")
	act = R.Band({ dist = 1200, reach = reach, prev = "out", prevAge = 0.5 })
	T.eq(act, "out", "an out younger than 1.5 s stays")
	act, turn = R.Band({ dist = 850, reach = reach, prev = "hold", prevAge = 0.2 })
	T.eq(act, "out", "inside the reach itself: out at once")
	T.eq(turn, "in-reach")
	T.ok(R.BAND_TO > R.BAND_OUT, "the step goes past the band's end, so the out ends")
end)

T.test("held out of a tower: no creep within the reach + 150 (game 242 t=764)", function()
	local R = rules()
	-- The melee creep Shadow Demon walked to (-1658,-1380) stood about 449 from the tower (-1234,-1232).
	T.ok(R.CreepUnderTower(449, 868), "next to the tower")
	T.ok(R.CreepUnderTower(1000, 868), "inside the reach + 150")
	T.ok(not R.CreepUnderTower(1030, 868), "past it: a target")
end)

T.test("held out of a tower: own step-out, the team's, or a tower hold in the last second", function()
	local R = rules()
	T.eq(R.HeldWhy({ ownSince = 3 }), "step-out")
	T.eq(R.HeldWhy({ ownSince = 9 }), nil, "8 s after the step-out")
	-- Shadow Demon t=764: the team's step-out at the mid T1 at t=760 (`front-hold why=group-step-out towerDist=856`).
	T.eq(R.HeldWhy({ groupSince = 4, groupTowerDist = 856 }), "group-step-out")
	T.eq(R.HeldWhy({ groupSince = 4, groupTowerDist = 2500 }), nil, "the team's step-out at a tower far from him")
	T.eq(R.HeldWhy({ holdSince = 0.5 }), "tower-hold", "the no-creep hold ran half a second ago")
	T.eq(R.HeldWhy({ holdSince = 1.5 }), nil)
	T.eq(R.HeldWhy({}), nil)
	T.ok(R.WaveAtTower(400), "our wave at the tower")
	T.ok(not R.WaveAtTower(2908), "game 242 t=761: front=2908")
end)

-- The Radiant mid T1 is the stub's tower at 3000,0 of attack range 700 (reach 748 with both 24 hulls); our lane front
-- (the stub's mid front) is at 0,0, 3000 from it.
local function pushSetup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_shadow_demon", time = 764 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemyTeam = GetOpposingTeam()
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = enemyTeam,
		loc = Vector(3000, 0, 0),
		hero = false,
	})
	tower.GetAttackRange = function()
		return 700
	end
	local near = T.stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = enemyTeam,
		loc = Vector(3100, 0, 0),
		hero = false,
	})
	local far = T.stub.newUnit({
		name = "npc_dota_creep_goodguys_ranged",
		team = enemyTeam,
		loc = Vector(1900, 0, 0),
		hero = false,
	})
	bot._loc = Vector(2000, 0, 0)
	bot._stepOutFrontHold = nil
	bot._towerHoldBand = nil
	return Push, bot, tower, near, far
end

T.test("Push.StepOutCreepSkip on the stub: a creep by the tower is skipped after a step-out", function()
	local Push, bot, tower, near, far = pushSetup()
	T.ok(not Push.StepOutCreepSkip(bot, LANE_MID, near), "no step-out: the creep is a target")
	bot._stepOutFrontHold = { at = 762, lane = LANE_MID, tower = tower, x = 2000, y = 0 }
	T.stub.time = 764.1
	T.ok(Push.StepOutCreepSkip(bot, LANE_MID, near), "2 s after the step-out: the creep by the tower is skipped")
	T.ok(not Push.StepOutCreepSkip(bot, LANE_MID, far), "a creep 1100 from the tower is still a target")
	T.stub.time = 771
	T.ok(not Push.StepOutCreepSkip(bot, LANE_MID, near), "9 s after: the hold is over")
end)

T.test("Push.TowerHoldBand on the stub: the act holds 1.5 s, and a fresh hold skips creeps by the tower", function()
	local Push, bot, tower, near = pushSetup()
	local act = Push.TowerHoldBand(bot, tower, 748, 900)
	T.eq(act, "hold", "152 past the reach")
	T.stub.time = 764.8
	act = Push.TowerHoldBand(bot, tower, 748, 800)
	T.eq(act, "hold", "52 past, but the hold is 0.8 s old")
	T.stub.time = 765.6
	local turn, changedAge
	act, turn, changedAge = Push.TowerHoldBand(bot, tower, 748, 800)
	T.eq(act, "out", "52 past after 1.5 s: out")
	T.eq(turn, "band")
	T.near(changedAge, 1.6, 0.01, "the hold lasted 1.6 s")
	T.ok(Push.StepOutCreepSkip(bot, LANE_MID, near), "a tower hold this second: no creep by the tower")
end)

-- Game 244 t=1508: Bloodseeker 6777 from the Dire mid T2 (reach 868) stood still in the no-creep hold.
T.test("no-creep hold only near the tower (game 244 t=1508)", function()
	local R = rules()
	local tooFar, farBy = R.TooFar({ dist = 6777, reach = 868 })
	T.ok(tooFar, "6777 from a tower of reach 868: too far to hold")
	T.eq(farBy, 6777 - 868 - 1500, "farBy is the distance past the reach + 1500")
	T.ok(not R.TooFar({ dist = 2200, reach = 868 }), "walking in: holds within the reach + 1400")
	T.ok(R.TooFar({ dist = 2300, reach = 868 }), "walking in: 2300 is past the reach + 1400")
	T.ok(not R.TooFar({ dist = 2300, reach = 868, held = true }), "held: stays held up to the reach + 1500")
	T.ok(R.TooFar({ dist = 2400, reach = 868, held = true }), "held: past the reach + 1500, the push walks")
end)

T.test("Push.NoCreepHoldTooFar on the stub: a fresh hold at this tower keeps the wider line", function()
	local Push, bot, tower = pushSetup()
	T.ok(Push.NoCreepHoldTooFar(bot, tower, 748, 2200), "no hold yet: 2200 is past the reach + 1400")
	Push.TowerHoldBand(bot, tower, 748, 2100)
	T.ok(not Push.NoCreepHoldTooFar(bot, tower, 748, 2200), "a hold this second: up to the reach + 1500")
	T.stub.time = T.stub.time + 2
	T.ok(Push.NoCreepHoldTooFar(bot, tower, 748, 2200), "the hold is 2 s old: the walking-in line again")
end)
