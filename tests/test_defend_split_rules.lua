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

T.test("defend_split: a hero push counts, and an open creep lane does for the Roshan call", function()
	local R = rules()
	-- No openGoesOn (the Roshan call): an open creep-only lane still counts, as before game 242.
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

T.test("defend_split: an open creep-only T1 / T2 lane does not end the strength push (game 242)", function()
	local R = rules()
	-- Game 242 t=2528: `lanes=mid:open/0.80/h0/d0`, then `t=2530 dire strength-end why=defend ... target=goodguys_tower4
	-- front=5/2`: the push on the Radiant T4 ended for creeps at the Dire mid T1.
	local desire, covered, states =
		R.TeamDefendDesire({ { lane = 2, desire = 0.8, heroes = 0, defenders = 0, outer = true } }, 0.4, true)
	T.eq(states[2], "open")
	T.eq(covered, 0)
	T.eq(desire, 0)
	-- The Roshan call (openGoesOn unset) still counts it.
	local callDesire = R.TeamDefendDesire({ { lane = 2, desire = 0.8, heroes = 0, defenders = 0, outer = true } }, 0.4)
	T.near(callDesire, 0.8, 1e-9)
	-- The lane the split sent a bot to is left out for both.
	local sentDesire, sentCovered, sentStates = R.TeamDefendDesire(
		{ { lane = 2, desire = 0.8, heroes = 0, defenders = 0, outer = true, sent = "earthshaker" } },
		0.4
	)
	T.eq(sentStates[2], "sent")
	T.eq(sentCovered, 1)
	T.eq(sentDesire, 0)
	-- An open lane at our T3 or deeper (outer = false) is the base assignment's: it still ends the push.
	local baseDesire =
		R.TeamDefendDesire({ { lane = 3, desire = 0.6, heroes = 0, defenders = 0, outer = false } }, 0.4, true)
	T.near(baseDesire, 0.6, 1e-9)
	-- A hero lane still ends it, sent or not.
	local heroDesire, _, heroStates = R.TeamDefendDesire(
		{ { lane = 1, desire = 0.5, heroes = 1, defenders = 0, outer = true, sent = "earthshaker" } },
		0.4,
		true
	)
	T.eq(heroStates[1], "heroes")
	T.near(heroDesire, 0.5, 1e-9)
	T.eq(R.CountsForPush("open", true, true), false)
	T.eq(R.CountsForPush("open", true, false), true)
	T.eq(R.CountsForPush("open", nil, true), true)
	T.eq(R.CountsForPush("heroes", true, true), true)
	T.eq(R.CountsForPush("sent", true, false), false)
end)

T.test("defend_split: the open-lane send picks the nearest bot that gets there, a ready TP counted", function()
	local R = rules()
	-- Game 242 t=2528: all five Dire at the Radiant T4, their mid T1 under creeps.
	local pick, why = R.PickSender({
		{ inPush = true, pushLeft = 5, hp = 0.9, eta = 50 }, -- walks back across the map: the push keeps it
		{ inPush = true, pushLeft = 5, hp = 0.8, eta = 5, fight = true }, -- a TP, but an enemy hero next to it
		{ inPush = true, pushLeft = 5, hp = 0.7, eta = 6 }, -- a TP
		{ inPush = true, pushLeft = 5, hp = 0.9, eta = 5.5 }, -- a TP, the nearest free one
		{ inPush = false, hp = 1, eta = 3, human = true }, -- a player is never sent
	})
	T.eq(pick, 4)
	T.eq(why, "nearest")
	-- Nobody can go (all pushing, none with a TP, or too hurt): nobody is sent and the push goes on.
	local none, noneWhy = R.PickSender({
		{ inPush = true, pushLeft = 5, hp = 1, eta = 45 },
		{ inPush = true, pushLeft = 5, hp = 1, eta = 60 },
		{ inPush = true, pushLeft = 5, hp = 0.3, eta = 5 },
	})
	T.eq(none, nil)
	T.eq(noneWhy, "push-far:2,hp:1")
	-- The push group keeps three: with three pushing, none of them goes (a bot out of the push still may).
	T.eq(select(2, R.SendCandidate({ inPush = true, pushLeft = 3, hp = 1, eta = 5 })), "push-keep")
	T.eq(R.SendCandidate({ inPush = true, pushLeft = 4, hp = 1, eta = 5 }), true)
	-- A TP the danger read at the tower refused (enemies in the fog at a river T1).
	T.eq(select(2, R.SendCandidate({ inPush = true, pushLeft = 5, hp = 1, eta = 5, tpRisk = "fog" })), "tp-fog")
	T.eq(select(2, R.PickSender({})), "no-bots")
	-- A bot out of the push may walk further; a busy, laning or lately released bot is not sent.
	T.eq(R.SendCandidate({ hp = 1, eta = 30 }), true)
	T.eq(R.SendCandidate({ hp = 1, eta = 30, inPush = true, pushLeft = 5 }), false)
	local ok, skip = R.SendCandidate({ hp = 1, eta = 45 })
	T.eq(ok, false)
	T.eq(skip, "far")
	T.eq(select(2, R.SendCandidate({ hp = 1, eta = 5, busy = true })), "busy")
	T.eq(select(2, R.SendCandidate({ hp = 1, eta = 5, laning = true })), "laning")
	T.eq(select(2, R.SendCandidate({ hp = 1, eta = 5, skipped = true })), "skipped")
end)

T.test("defend_split: the sent bot stays until the wave is gone, a hero comes or the time is up", function()
	local R = rules()
	T.eq(R.KeepSender({ alive = true, heroes = 0, outer = true, quietFor = 0, heldFor = 10 }), true)
	T.eq(select(2, R.KeepSender({ alive = false })), "dead")
	T.eq(select(2, R.KeepSender({ alive = true, heroes = 1 })), "heroes")
	T.eq(select(2, R.KeepSender({ alive = true, outer = false })), "base")
	-- Not read this second (the lane's desire fell under 0.1): not a base lane, the quiet clock runs.
	T.eq(R.KeepSender({ alive = true, outer = nil, quietFor = 1 }), true)
	T.eq(select(2, R.KeepSender({ alive = true, quietFor = R.QUIET_SECONDS })), "cleared")
	T.eq(select(2, R.KeepSender({ alive = true, heldFor = R.SEND_MAX })), "timeout")
	-- Only while the team pushes or takes Roshan.
	T.eq(R.TeamBusy(3, 0), true)
	T.eq(R.TeamBusy(2, 2), true)
	T.eq(R.TeamBusy(2, 1), false)
	-- Its defend floor beats the strength floor (0.78) once its push desire is capped under it.
	local d, did = R.DefenderCap(0.78, R.SEND_DESIRE)
	T.ok(d * 1.1 < R.SEND_DESIRE, "also as the running mode, read at 1.1 times: " .. d)
	T.eq(did, true)
	T.ok(R.SEND_DESIRE >= R.DEFENDER_MIN, "the send floor must reach the push cap's minimum")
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
	-- The strength floor 0.78 against the 0.70 rim floor. The running mode is read at 1.1 times its desire: 0.65 read 0.71
	-- and kept the bot in the push (game 254 t=1014).
	local d, did = R.DefenderCap(0.78, 0.7)
	T.near(d, 0.6164, 1e-4)
	T.ok(d * 1.1 < 0.7, "the running push loses")
	T.eq(did, true)
	-- A Roshan take at 0.95 against the 0.85 floor of a big wave.
	d, did = R.DefenderCap(0.95, 0.85)
	T.near(d, 0.7527, 1e-4)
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
	T.eq(DefendSplit.DefendDesire(0.4, nil, true), 0)
	-- Nobody sent: no open-lane lane for the bot, and its defend desire passes through.
	T.eq(DefendSplit.SendOf(bot), nil)
	T.eq(DefendSplit.SendDesire(bot, 2, 0.1), 0.1)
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
