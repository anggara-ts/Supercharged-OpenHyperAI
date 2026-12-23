-- bots/lib/systems/defend_split_rules.lua (#294 split defence while pushing or taking Roshan) and a smoke run of
-- bots/lib/systems/defend_split.lua on the stub API.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_split_rules")
end

T.test("defend_split: a creep-only lane with a defender does not end the push", function()
	local R = rules()
	-- Game 208 t=2493: Dire pushed the Radiant Ancient (48%) with all five Radiant heroes dead and the window ended
	-- `why=defend` on a creep wave at a Dire tower. With one Dire hero on that wave the window goes on.
	local desire, covered, states = R.TeamDefendDesire({
		{ lane = 1, desire = 0.45, heroes = 0, defenders = 1 },
		{ lane = 2, desire = 0.05, heroes = 0, defenders = 0 },
		{ lane = 3, desire = 0.2, heroes = 0, defenders = 0 },
	}, 0.4)
	T.eq(states[1], "covered")
	T.eq(states[2], nil)
	T.eq(covered, 1)
	T.ok(desire < 0.4, "the covered lane is left out: " .. tostring(desire))
	T.near(desire, 0.2, 1e-9)
end)

T.test("defend_split: a hero push and an open creep lane still count", function()
	local R = rules()
	local desire, covered, states = R.TeamDefendDesire({
		{ lane = 1, desire = 0.6, heroes = 2, defenders = 3 },
		{ lane = 3, desire = 0.5, heroes = 0, defenders = 0 },
	}, 0.4)
	T.eq(states[1], "heroes")
	T.eq(states[3], "open")
	T.eq(covered, 0)
	T.near(desire, 0.6, 1e-9)
	-- One lane per defender: two creep lanes need one each (maintainer: "multi lane pushes assign each lane defender").
	local d2, c2, s2 = R.TeamDefendDesire({
		{ lane = 1, desire = 0.5, heroes = 0, defenders = 1 },
		{ lane = 3, desire = 0.55, heroes = 0, defenders = 0 },
	}, 0.4)
	T.eq(s2[1], "covered")
	T.eq(s2[3], "open")
	T.eq(c2, 1)
	T.near(d2, 0.55, 1e-9)
end)

T.test("defend_split: base creeps are covered when every threatened rim has its bot and no hero", function()
	local R = rules()
	local ok, why = R.BaseCovered({
		{ lane = 2, why = "wave", heroes = 0, assigned = 1 },
		{ lane = "base", why = nil, heroes = 0, assigned = 0 },
		{ lane = 3, why = "early", heroes = 0, assigned = 1 },
	})
	T.eq(ok, true)
	T.eq(why, "covered")
	ok, why = R.BaseCovered({ { lane = 2, why = "wave", heroes = 0, assigned = 0 } })
	T.eq(ok, false)
	T.eq(why, "open")
	ok, why = R.BaseCovered({ { lane = 2, why = "wave", heroes = 1, assigned = 2 } })
	T.eq(ok, false)
	T.eq(why, "heroes")
	ok, why = R.BaseCovered({ { lane = 2, why = nil, heroes = 0, assigned = 0 } })
	T.eq(ok, false)
	T.eq(why, "no-rim")
end)

T.test("defend_split: a rim defender's push / Roshan desire stays under its defend desire", function()
	local R = rules()
	-- The strength floor 0.78 against the 0.70 rim floor: capped to 0.65.
	local d, did = R.DefenderCap(0.78, 0.7)
	T.near(d, 0.65, 1e-9)
	T.eq(did, true)
	-- A Roshan take at 0.95 against the 0.85 floor of a big wave.
	d, did = R.DefenderCap(0.95, 0.85)
	T.near(d, 0.8, 1e-9)
	T.eq(did, true)
	-- Already under it, or the floor does not apply yet (an early rim the bot need not walk to now).
	d, did = R.DefenderCap(0.5, 0.7)
	T.eq(d, 0.5)
	T.eq(did, false)
	d, did = R.DefenderCap(0.9, 0.3)
	T.eq(d, 0.9)
	T.eq(did, false)
end)

T.test("defend_split: the defender pick counts a ready TP", function()
	local R = rules()
	-- 6000 away at 300 speed is 20s walking; a TP (3s channel + 1s + 1200 / 300 from the tower) is 8s: ranks as 2400.
	local dist, how = R.PickDist(6000, 300, 8, "tp")
	T.near(dist, 2400, 1e-9)
	T.eq(how, "tp")
	-- No TP: the plain distance, as before.
	dist, how = R.PickDist(6000, 300, 20, "walk")
	T.eq(dist, 6000)
	T.eq(how, "walk")
	-- A TP that is not faster never makes the bot look farther.
	dist, how = R.PickDist(1000, 300, 8, "tp")
	T.eq(dist, 1000)
	T.eq(how, "walk")
	-- The others-closer check: 2s faster or more.
	T.eq(R.CloserByEta(10, 7), true)
	T.eq(R.CloserByEta(10, 9), false)
	T.eq(R.CloserByEta(nil, 1), false)
end)

T.test("defend_split: Roshan is dropped for heroes at our base only when he can't be killed in time", function()
	local R = rules()
	local drop, why = R.RoshanBaseDrop({ heroes = 0, killLeft = 60 })
	T.eq(drop, false)
	T.eq(why, "no-heroes")
	-- The T3 has 20s left at its loss rate, the way back is 5s: 15s to finish Roshan.
	local budget
	drop, why, budget = R.RoshanBaseDrop({ heroes = 2, killLeft = 30, returnSecs = 5, buildingLeft = 20 })
	T.eq(drop, true)
	T.eq(why, "no-time")
	T.near(budget, 15, 1e-9)
	drop, why = R.RoshanBaseDrop({ heroes = 2, killLeft = 6, returnSecs = 5, buildingLeft = 20 })
	T.eq(drop, false)
	T.eq(why, "fits")
	-- Not losing HP yet: HOLD_SECONDS.
	drop, why, budget = R.RoshanBaseDrop({ heroes = 1, killLeft = 10, returnSecs = 4 })
	T.eq(drop, false)
	T.near(budget, R.HOLD_SECONDS - 4, 1e-9)
	drop, why = R.RoshanBaseDrop({ heroes = 1, killLeft = nil, returnSecs = 4 })
	T.eq(drop, true)
	T.eq(why, "kill-unknown")
end)

T.test("defend_split: kill time and loss rate", function()
	local R = rules()
	T.near(R.KillLeft(3000, 200, 100), 15, 1e-9)
	T.near(R.KillLeft(3000, nil, 100), 30, 1e-9)
	T.near(R.KillLeft(3000, 0, 150), 20, 1e-9)
	T.eq(R.KillLeft(3000, 0, 0), nil)
	T.eq(R.KillLeft(0, nil, nil), 0)
	local samples = { { t = 10, hp = 3000 }, { t = 11, hp = 2900 }, { t = 13, hp = 2600 } }
	T.near(R.LossRate(samples, 13, 5, 2), 400 / 3, 1e-9)
	T.eq(R.LossRate(samples, 13, 1, 2), nil)
	T.eq(R.LossRate({ { t = 10, hp = 3000 } }, 10, 5, 2), nil)
end)

T.test("defend_split: smoke run on the stub API", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 1800 })
	local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
	local desire, baseCovered = DefendSplit.DefendDesire(0.4)
	T.eq(desire, 0)
	T.eq(baseCovered, false)
	local dist, how = DefendSplit.PickDist(bot, { lane = 2, loc = Vector(bot._loc.x + 600, bot._loc.y, 0) })
	T.near(dist, 600, 1e-6)
	T.eq(how, "walk")
	-- No enemy hero at our base rims and no rim: no Roshan yield, and the push desire passes through.
	T.eq(DefendSplit.RoshanYield(bot, true), nil)
	T.eq(DefendSplit.RoshanYield(bot, false), nil)
	local pushDesire, capped, defender = DefendSplit.PushDesire(bot, 0.6, 2)
	T.eq(pushDesire, 0.6)
	T.eq(capped, false)
	T.eq(defender, false)
	T.eq(type(DefendSplit.Defenders()), "table")
end)

T.test("defend_split: a rim defender leaves Roshan unless he dies within a few seconds", function()
	local R = rules()
	T.eq(R.DefenderLeavesRoshan(0.7, 30), true)
	T.eq(R.DefenderLeavesRoshan(0.7, nil), true)
	T.eq(R.DefenderLeavesRoshan(0.7, 3), false)
	T.eq(R.DefenderLeavesRoshan(0.3, 30), false)
	T.eq(R.DefenderLeavesRoshan(nil, 30), false)
end)

T.test("defend_split: covered base creeps neither block nor end a strength window", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut" })
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local i = {
		laning = false,
		baseThreat = true,
		baseCreepsCovered = false,
		defendPing = false,
		defendDesire = 0,
		aliveUs = 5,
		aliveThem = 3,
		ourNw = 60000,
		theirNw = 40000,
		ourLvl = 20,
		theirLvl = 17,
		ultsReady = 3,
		ultsTotal = 3,
	}
	local ok, why = S.Decide(i)
	T.eq(ok, false)
	T.eq(why, "base")
	i.baseCreepsCovered = true
	local _, coveredWhy = S.Decide(i)
	T.ok(coveredWhy ~= "base", "covered base creeps still block: " .. tostring(coveredWhy))
	local state = { startedAt = 100, arrivedAt = 110, aliveAtStart = 5 }
	i.targetAlive = true
	i.factor = S.DEFAULTS.endFactor
	local endWhy = S.EndWhy(state, 115, i)
	T.ok(endWhy ~= "base", "covered base creeps still end the window")
	i.baseCreepsCovered = false
	T.eq(S.EndWhy(state, 115, i), "base")
end)
