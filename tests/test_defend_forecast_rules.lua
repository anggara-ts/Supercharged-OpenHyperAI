-- bots/lib/systems/defend_forecast_rules.lua (#388): forecast the next pushed tower, the base-race trade, who goes.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")
end

T.test("forecast: a lane's next tower after its T1 fell with the group still there", function()
	local R = rules()
	-- Game 122, Dire's side: Radiant's five took the bottom T1 at t=855 and stayed; the T2 is next.
	T.eq(R.LaneWhy({ enemies = 5, fellAgo = 0 }), "tower-fell")
	T.eq(R.LaneWhy({ enemies = 5, fellAgo = 60 }), "tower-fell")
	T.eq(R.LaneWhy({ enemies = 5, fellAgo = 61 }), "group-near", "an old fall: still a group near")
	T.eq(R.LaneWhy({ enemies = 3 }), "group-near", "a T1 has no tower before it")
	T.eq(R.LaneWhy({ enemies = 2, fellAgo = 5 }), nil, "two heroes are not a push group")
	T.eq(R.LaneWhy({ enemies = 0, frontPast = true, frontHeroes = 2 }), "wave")
	T.eq(R.LaneWhy({ enemies = 0, frontPast = false, frontHeroes = 4 }), nil, "their wave on their half")
	T.eq(R.LaneWhy({ enemies = 1, frontPast = true, frontHeroes = 1 }), nil, "one hero with the wave")
end)

T.test("forecast: the lane with the most heroes, kept a few seconds when they drop out of sight", function()
	local R = rules()
	local lanes = {
		{ lane = 1, why = "group-near", enemies = 3, tier = 1 },
		{ lane = 3, why = "tower-fell", enemies = 5, tier = 2 },
		{ lane = 2, why = nil, enemies = 1, tier = 1 },
	}
	local forecast = R.PickLane(lanes, nil, 855)
	T.eq(forecast.lane, 3)
	T.eq(forecast.since, 855)
	forecast = R.PickLane(lanes, forecast, 860)
	T.eq(forecast.since, 855, "same lane: the start is kept")
	-- Out of sight: held for HOLD seconds, then gone.
	local held = R.PickLane({}, forecast, 860 + R.HOLD)
	T.eq(held.lane, 3)
	T.eq(held.held, true)
	T.eq(R.PickLane({}, forecast, 860 + R.HOLD + 1), nil)
	-- Game 251 t=3382-3388: a wave with Bloodseeker and Phantom Lancer, both dead while the forecast was held.
	local dead = {}
	local function isAlive(id)
		return not dead[id]
	end
	forecast =
		R.PickLane({ { lane = 3, why = "wave", enemies = 3, tier = 2, ids = { 11, 12, 13 } } }, nil, 3382, isAlive)
	T.eq(R.PickLane({}, forecast, 3384, isAlive).enemies, 3, "all three live")
	dead[11] = true
	held = R.PickLane({}, forecast, 3386, isAlive)
	T.eq(held.enemies, 2, "one died: the other two still count")
	dead[12] = true
	local none, why = R.PickLane({}, held, 3388, isAlive)
	T.eq(none, nil, "one left is no forecast")
	T.eq(why, "dead")
	-- Equal heroes: the fallen tower's lane wins.
	local tie = R.PickLane({
		{ lane = 1, why = "group-near", enemies = 3, tier = 2 },
		{ lane = 2, why = "tower-fell", enemies = 3, tier = 2 },
	}, nil, 0)
	T.eq(tie.lane, 2)
end)

T.test("trade: game 122, our five finish the mid T1 first, then defend the bottom T2", function()
	local R = rules()
	-- Tower HP here are test inputs (the hero datafeed has no building HP). Dire's five at the Radiant mid T1 with 900
	-- HP left, at the tower; Radiant's five 2500 from Dire's full bottom T2 (2500 HP).
	local ours = R.TakeTime(900, 5, 0, 300)
	local theirs = R.TakeTime(2500, 5, 2500 - 700)
	T.near(ours, 3, 1e-6)
	T.near(theirs, 6 + 2500 / 300, 1e-6)
	T.eq(R.Trade(ours, theirs, nil), "keep-push", "our tower falls first: a base-race trade")
	-- t=891 the mid T1 fell: no push target, the next read is pre-defend (no latch keeps keep-push).
	T.eq(R.Trade(nil, theirs, "keep-push"), "pre-defend")
	T.eq(R.Trade(math.huge, theirs, "keep-push"), "pre-defend", "no pusher left")
	-- A close race: TRADE_MARGIN to start trading, then kept while ours is still faster.
	T.eq(R.Trade(9, 10, nil), "pre-defend")
	T.eq(R.Trade(9, 10, "keep-push"), "keep-push")
	T.eq(R.Trade(10, 10, "keep-push"), "pre-defend")
	T.eq(R.TakeTime(1000, 0, 0), math.huge, "no heroes never take it")
end)

T.test(
	"trade hysteresis: game 130's 2-6s flips stay one decision until a side wins by 3s or the situation changes",
	function()
		local R = rules()
		local function held(over)
			local s = { last = "keep-push", since = 10 }
			for k, v in pairs(over) do
				s[k] = v
			end
			return R.TradeHeld(s)
		end
		-- Radiant t=821 keep-push (ourTake=13 theirTake=15), t=823 the read swapped to 15/13: kept (min-time, 2s in).
		T.eq(select(1, held({ ourTake = 15, theirTake = 13, since = 2 })), "keep-push")
		T.eq(select(2, held({ ourTake = 15, theirTake = 13, since = 2 })), "min-time")
		-- After TRADE_MIN: kept while theirs is not 3s faster (15/13 is 2s).
		local decision, why = held({ ourTake = 15, theirTake = 13 })
		T.eq(decision, "keep-push")
		T.eq(why, "margin")
		T.eq((held({ ourTake = 16, theirTake = 13 })), "pre-defend", "theirs 3s faster: switch")
		-- Back from pre-defend: ours must be 3s faster. Dire t=825 pre-defend, t=828 keep-push 10/16 is 6s: switch.
		T.eq((held({ last = "pre-defend", ourTake = 13, theirTake = 15 })), "pre-defend")
		T.eq((held({ last = "pre-defend", ourTake = 10, theirTake = 16 })), "keep-push")
		-- Dire t=825: push=- pushers=0 for a second while the pushers' modes changed: kept through a gap of PUSH_GAP.
		decision, why = held({ ourTake = nil, theirTake = 17, pushGap = 3 })
		T.eq(decision, "keep-push")
		T.eq(why, "gap")
		T.eq((held({ ourTake = nil, theirTake = 17, pushGap = R.PUSH_GAP + 1 })), "pre-defend", "the push ended")
		T.eq((held({ ourTake = nil, theirTake = 17 })), "pre-defend", "no push and none seen lately")
		-- A new situation (our target fell, a hero died, the forecast tower changed): the fresh read, margin 2.
		T.eq((held({ ourTake = 15, theirTake = 13, since = 1, reset = true })), "pre-defend")
		T.eq((held({ last = "pre-defend", ourTake = 9, theirTake = 12, since = 1, reset = true })), "keep-push")
		-- No decision yet: the fresh read.
		T.eq((R.TradeHeld({ ourTake = 13, theirTake = 15 })), "pre-defend", "2s apart is not enough to start trading")
		T.eq((R.TradeHeld({ ourTake = 12, theirTake = 15 })), "keep-push")
		T.eq((R.TradeHeld({ ourTake = 14, theirTake = 15 })), "pre-defend")
		-- Our push on the forecast lane: pre-defend after the minimum time, no margin needed.
		T.eq((held({ ourTake = 5, theirTake = 20, sameLane = true, since = 2 })), "keep-push", "min-time first")
		T.eq((held({ ourTake = 5, theirTake = 20, sameLane = true })), "pre-defend")
	end
)

T.test(
	"plan: a sent bot keeps its job 8s through its TP channel; refused, retreating or late bots are not sent",
	function()
		local R = rules()
		-- Visage t=2314: sent with a TP ready (eta=3), dropped at t=2315 while channelling it (not free), eta now 25.
		local bots = {
			{ id = "visage", eta = 25, free = false, sentFor = 1, reach = true },
			{ id = "es", eta = 4, free = true, reach = true },
			{ id = "lina", eta = 5, free = true, reach = true },
		}
		local acts = R.Plan({
			enemies = 2,
			decision = "pre-defend",
			theirTake = 33,
			bots = bots,
			previous = { visage = "pre-defend" },
		})
		T.eq(acts.visage.act, "pre-defend", "kept through its own TP")
		T.eq(acts.visage.pick, "min-time")
		T.eq(acts.es.act, "pre-defend")
		T.eq(acts.lina.act, "pre-defend", "need 3: two new picks")
		-- After SENT_MIN it stays sent while it does not have to leave, free or not (game 132 fix: a bot at the tower
		-- with an enemy hero near, in a fight there or in its TP channel is not free, and was dropped at sentFor 8-9).
		bots[1].sentFor = R.SENT_MIN
		acts = R.Plan({
			enemies = 2,
			decision = "pre-defend",
			theirTake = 33,
			bots = bots,
			previous = { visage = "pre-defend" },
		})
		T.eq(acts.visage.act, "pre-defend")
		T.eq(acts.visage.pick, "kept")
		-- Released at once: its defend mode refused the lift (forecast-skip), a retreat, a fight away from the tower.
		bots[1].sentFor, bots[1].release = 1, true
		acts = R.Plan({
			enemies = 2,
			decision = "pre-defend",
			theirTake = 33,
			bots = bots,
			previous = { visage = "pre-defend" },
		})
		T.eq(acts.visage.act, "keep-farm")
		T.eq(acts.visage.drop, "release", "forecast-act drop=release")
		bots[1].sentFor = R.SENT_MIN + 5
		T.eq(
			R.Plan({
				enemies = 2,
				decision = "pre-defend",
				theirTake = 33,
				bots = bots,
				previous = { visage = "pre-defend" },
			}).visage.drop,
			"release",
			"also after SENT_MIN"
		)
		-- The trade turns to keep-push (need 2) with three sent 3s ago: all three stay for the minimum time.
		local three = {
			{ id = "a", eta = 3, free = true, sentFor = 3 },
			{ id = "b", eta = 4, free = true, sentFor = 3 },
			{ id = "c", eta = 5, free = true, sentFor = 3, pusher = true },
		}
		local prev = { a = "pre-defend", b = "pre-defend", c = "pre-defend" }
		acts = R.Plan({ enemies = 2, decision = "keep-push", theirTake = 20, bots = three, previous = prev })
		T.eq(acts.a.act, "split")
		T.eq(acts.b.act, "split")
		T.eq(acts.c.act, "split", "a pusher sent 3s ago stays sent")
		T.eq(acts.c.pick, "min-time")
		-- New picks only: no TP and a walk over REACH_WALK (game 130: 123 of 155 forecast-skip why=tower-low-or-no-tp),
		-- or an arrival far over the enemy's take time (radiant t=2212: earth_spirit eta=30, theirTake=15).
		local cands = {
			{ id = "es", eta = 30, free = true, reach = true },
			{ id = "sd", eta = 19, free = true, reach = true },
			{ id = "lina", eta = 14, free = true, reach = false },
		}
		acts = R.Plan({ enemies = 4, decision = "pre-defend", theirTake = 15, bots = cands })
		T.eq(acts.es.act, "keep-farm")
		T.eq(acts.es.late, true)
		T.eq(acts.sd.act, "pre-defend", "19 <= 15 + LATE_SLACK")
		T.eq(acts.lina.act, "keep-farm", "would be refused: no TP, walk over 11s")
		T.eq(acts.lina.late, true)
		T.eq(R.Late({ eta = 21 }, 15), true)
		T.eq(R.Late({ eta = 21 }, nil), false, "no take time: not late")
		T.eq(R.Late({ eta = 21 }, math.huge), false)
		-- The tower is low with enemies at it: the defend mode refuses everyone, nobody new is sent.
		acts = R.Plan({ enemies = 4, decision = "pre-defend", theirTake = 15, towerLow = true, bots = cands })
		T.eq(acts.sd.act, "keep-farm")
	end
)

T.test("plan (game 132 fix): bots at the tower stay sent past SENT_MIN; the count needed falls, they stay", function()
	local R = rules()
	-- Dire mid T2 t=1749-1772 (churn=4, trade=pre-defend all along): Templar Assassin at the tower (eta=1) with an
	-- enemy hero near, Huskar in his TP channel (t=1759 channel=true), both sent 8-9s before: not free, but not released.
	local bots = {
		{ id = "ta", eta = 1, free = false, sentFor = 9, reach = true },
		{ id = "huskar", eta = 15, free = false, sentFor = 9, reach = true },
		{ id = "bex", eta = 2, free = true, reach = true },
		{ id = "kotl", eta = 1, free = false, release = true, sentFor = 9, reach = true },
	}
	local previous = { ta = "pre-defend", huskar = "pre-defend", kotl = "pre-defend" }
	local acts = R.Plan({ enemies = 5, decision = "pre-defend", theirTake = 19, bots = bots, previous = previous })
	T.eq(acts.ta.act, "pre-defend", "at the tower, an enemy near: stays")
	T.eq(acts.ta.pick, "kept")
	T.eq(acts.huskar.act, "pre-defend", "its own TP channel: stays")
	T.eq(acts.kotl.act, "keep-farm", "Keeper in retreat (t=1754): released")
	T.eq(acts.kotl.drop, "release")
	T.eq(acts.bex.act, "pre-defend", "a free bot fills the slot")
	-- t=1770: the enemies seen fell to 2 (need 3), three sent: all stay (dropping a bot at the tower saves nothing).
	previous.bex = "pre-defend"
	bots[3].sentFor = 9
	acts = R.Plan({ enemies = 2, decision = "pre-defend", theirTake = 21, bots = bots, previous = previous })
	T.eq(acts.ta.act, "pre-defend")
	T.eq(acts.huskar.act, "pre-defend")
	T.eq(acts.bex.act, "pre-defend")
	-- Played second by second with the same inputs: no sent / not-sent change for the sent bots.
	local changes = {}
	local last = previous
	for second = 1, 10 do
		bots[1].free = second % 2 == 0 -- the enemy near it flickers
		for _, b in ipairs(bots) do
			b.sentFor = (b.sentFor or 0) + 1
		end
		local plan = R.Plan({
			enemies = 2 + second % 3,
			decision = "pre-defend",
			theirTake = 20,
			bots = bots,
			previous = last,
		})
		last = {}
		for id, act in pairs(plan) do
			last[id] = act.act
			if R.IsSent(act.act) ~= R.IsSent(previous[id]) then
				changes[id] = (changes[id] or 0) + 1
			end
		end
		previous = last
	end
	T.eq(changes.ta, nil, "Templar Assassin never flips")
	T.eq(changes.huskar, nil)
	T.eq(changes.bex, nil)
	-- While we trade, sent bots past SENT_MIN stay up to SPLIT_MAX; the rest are dropped with drop=need.
	local three = {
		{ id = "a", eta = 3, free = true, sentFor = 9 },
		{ id = "b", eta = 4, free = true, sentFor = 9 },
		{ id = "c", eta = 5, free = true, sentFor = 9 },
	}
	acts = R.Plan({
		enemies = 2,
		decision = "keep-push",
		theirTake = 20,
		bots = three,
		previous = { a = "split", b = "split", c = "split" },
	})
	local split, dropped = 0, 0
	for _, act in pairs(acts) do
		if act.act == "split" then
			split = split + 1
		elseif act.drop == "need" then
			dropped = dropped + 1
		end
	end
	T.eq(split, R.SPLIT_MAX)
	T.eq(dropped, 1)
end)

T.test("forecast-absent (game 132 fix): why a sent bot is not at its tower 10s after it was sent", function()
	local R = rules()
	-- Dire top T1 t=773: sent at eta=3 (a TP ready), never teleported, walked in the defend mode.
	T.eq(R.AbsentWhy({ defending = true, tpAtSend = true, tpNow = true }), "tp-unused")
	-- Bex took a rune on the way (rune mode, des=0.97).
	T.eq(R.AbsentWhy({ defending = false, tpAtSend = true, tpNow = true }), "mode")
	-- Dire mid T1 t=1576: Bex's TP went to the bottom T1 (fountain TP out); the TP is spent and Bex is still far.
	T.eq(R.AbsentWhy({ defending = true, tpAtSend = true, tpNow = false }), "tp-spent")
	-- Huskar t=1570, eta=11 with no TP: still walking.
	T.eq(R.AbsentWhy({ defending = true, tpAtSend = false, tpNow = false }), "walk")
	T.eq(R.AbsentWhy({ channeling = true, defending = false, tpAtSend = true }), "channel", "its TP is on the way")
	T.eq(R.ABSENT_AFTER, 10)
	T.eq(R.ABSENT_DIST, 1600, "the forecast-check radius")
end)

T.test("churn and lone pick: game 130's changes counted per 10s; the lone pick stays within 5s of the best", function()
	local R = rules()
	-- Visage t=2314-2318: five changes in five seconds.
	T.eq(R.Churn({ 2314, 2315, 2316, 2317, 2318 }), 5)
	T.eq(R.Churn({ 100, 111, 122 }), 1)
	T.eq(R.Churn({ 100, 105, 110, 121 }), 3)
	T.eq(R.Churn({}), 0)
	-- Trade switches over 20s: four 6s apart (the minimum time) count 4; the fifth second's window drops the first.
	T.eq(R.Churn({ 100, 106, 112, 118 }, R.TRADE_CHURN_WINDOW), 4)
	T.eq(R.Churn({ 100, 106, 121 }, R.TRADE_CHURN_WINDOW), 2)
	-- Games 260, 266, 272: send, release, send again after the old 6 s hold, release: churn=4 (over the bound of 3).
	T.eq(R.Churn({ 1129, 1130, 1136, 1138 }), 4, "game 266 Bloodseeker under the old hold")
	-- The hold now covers the window: the earliest re-send after a release one second after the send, and its own
	-- release, count 2 in any 10 s.
	T.ok(R.RELEASE_HOLD >= R.CHURN_WINDOW, "the release hold covers the churn window")
	T.eq(R.Churn({ 1129, 1130, 1130 + R.RELEASE_HOLD, 1131 + R.RELEASE_HOLD }), 2)
	-- Radiant t=2377-2384: earth_spirit (27) then visage (20) then earth_spirit again: visage stays within 5s.
	T.eq(R.KeepLone(20, 17), true)
	T.eq(R.KeepLone(27, 20), false, "7s behind: the new best goes")
	T.eq(R.KeepLone(nil, 20), false)
end)

T.test(
	"lone pick (game 132 fix): the pick stays LONE_MIN seconds unless it dies or leaves; a stale pick is none",
	function()
		local R = rules()
		local function hold(over)
			local s = { pickedFor = 2, readAgo = 1, present = true, keptEta = 31, bestEta = 24 }
			for k, v in pairs(over) do
				s[k] = v
			end
			return R.LoneHold(s)
		end
		-- Radiant spot -6592,-3408: Lina picked at t=2833 (eta 24); at t=2835 she is in a fight (busy=4) and Muerta (31)
		-- is the only one free: Lina stays, 2s after her pick.
		local keep, why = hold({ busy = true, keptEta = 24, bestEta = 31 })
		T.eq(keep, true)
		T.eq(why, "min-time")
		-- A better bot within LONE_MIN: kept anyway (Muerta, 7s behind Lina, at t=2838 under the old 5s rule flipped).
		T.eq((hold({})), true)
		-- After LONE_MIN: the old rule (within LONE_KEEP of the best, not in a fight).
		keep, why = hold({ pickedFor = R.LONE_MIN, keptEta = 27, bestEta = 24 })
		T.eq(keep, true)
		T.eq(why, "kept")
		T.eq((hold({ pickedFor = R.LONE_MIN })), false, "7s behind after LONE_MIN: the best goes")
		T.eq(
			(hold({ pickedFor = R.LONE_MIN, busy = true, keptEta = 24, bestEta = 24 })),
			false,
			"in a fight after LONE_MIN"
		)
		-- It died or leaves (retreat, Roshan): never kept.
		T.eq((hold({ present = false })), false)
		T.eq((hold({ released = true })), false)
		-- t=2832 kept Muerta from a pick read long before (t=3608 kept Lina from t=2838): a stale pick is no pick.
		T.eq((hold({ readAgo = R.LONE_STALE + 1 })), false)
		-- (nil fields cannot go through hold(): pairs skips them)
		T.eq((R.LoneHold({ pickedFor = 2, present = true, keptEta = 24, bestEta = 24 })), false, "never read")
		T.eq((R.LoneHold({ readAgo = 1, present = true, keptEta = 24, bestEta = 24 })), false, "no previous pick")
		-- The t=2832-2838 sequence, one read a second: one change, not three.
		local picks, pick, pickedAt = {}, nil, nil
		local reads = {
			{ t = 2832, best = "lina", etas = { lina = 24, muerta = 30 } },
			{ t = 2833, best = "lina", etas = { lina = 24, muerta = 30 } },
			{ t = 2835, best = "muerta", etas = { lina = 24, muerta = 31 }, fight = { lina = true } },
			{ t = 2838, best = "lina", etas = { lina = 24, muerta = 31 } },
		}
		for _, r in ipairs(reads) do
			local chosen = r.best
			if pick ~= nil and pick ~= chosen then
				local stays = R.LoneHold({
					pickedFor = r.t - pickedAt,
					readAgo = 1,
					present = true,
					busy = r.fight ~= nil and r.fight[pick] == true,
					keptEta = r.etas[pick],
					bestEta = r.etas[chosen],
				})
				if stays then
					chosen = pick
				end
			end
			if chosen ~= pick then
				pick, pickedAt = chosen, r.t
				picks[#picks + 1] = chosen
			end
		end
		T.eq(#picks, 1, "Lina only")
		T.eq(picks[1], "lina")
	end
)

T.test("free bots: not hurt, not channelling, not busy, not in a fight, not finishing a push", function()
	local R = rules()
	local base = { alive = true, hp = 0.8, level = 12, enemyNear = 0 }
	local function with(k, v)
		local s = {}
		for key, value in pairs(base) do
			s[key] = value
		end
		s[k] = v
		return s
	end
	T.eq(R.Free(base), true)
	T.eq(R.Free(with("hp", 0.3)), false)
	T.eq(R.Free(with("level", 5)), false)
	T.eq(R.Free(with("channeling", true)), false)
	T.eq(R.Free(with("laning", true)), false)
	T.eq(R.Free(with("busy", true)), false)
	T.eq(R.Free(with("enemyNear", 1)), false)
	T.eq(R.Free(with("finishing", true)), false)
	T.eq(R.Free(with("alive", false)), false)
end)

T.test("defender value: a clearer within 6s of the nearest goes instead; without arrival times the nearest", function()
	local R = rules()
	local free = {
		{ id = "cm", eta = 5 },
		{ id = "lina", eta = 9, value = { clear = true } },
		{ id = "sven", eta = 12, value = { disable = true } },
	}
	local index, pick = R.ValuePick(free, 1, "clear")
	T.eq(free[index].id, "lina")
	T.eq(pick, "clear")
	index, pick = R.ValuePick(free, 1, "disable")
	T.eq(free[index].id, "cm", "sven is 7s behind")
	T.eq(pick, "nearest")
	-- The nearest has the value itself.
	free[1].value = { clear = true }
	index, pick = R.ValuePick(free, 1, "clear")
	T.eq(free[index].id, "cm")
	T.eq(pick, "clear")
	-- Old callers (no eta / value): the nearest, unchanged.
	index, pick = R.ValuePick({ { id = "a" }, { id = "b" } }, 2, "clear")
	T.eq(index, 2)
	T.eq(pick, "nearest")
	-- Per-rim arrival times.
	index = R.ValuePick(
		{ { id = "a", eta = { top = 4 } }, { id = "b", eta = { top = 8 }, value = { clear = true } } },
		1,
		"clear",
		"top"
	)
	T.eq(index, 2)
	local picked = R.PickDefenders({
		{ id = "a", eta = 3 },
		{ id = "b", eta = 6, value = { disable = true } },
		{ id = "c", eta = 4 },
	}, 2, "disable")
	T.eq(picked[1].id, "b", "the disabler first: 3s behind the nearest")
	T.eq(picked[1].pick, "disable")
	T.eq(picked[2].id, "a")
	T.eq(picked[2].pick, "nearest")
end)

T.test("plan: trade lost, the nearest enemies+1 free bots pre-defend, the rest keep on", function()
	-- (a pusher that is not picked keeps pushing; a free bot not picked keeps farming)
	local R = rules()
	local bots = {
		{ id = "a", eta = 20, free = true, pusher = true },
		{ id = "b", eta = 22, free = true, pusher = true },
		{ id = "c", eta = 8, free = true },
		{ id = "d", eta = 40, free = true },
		{ id = "e", eta = 5, free = false },
	}
	-- Two heroes with their wave ("wave"): three of ours, nearest first; the pushers count (the trade is lost).
	local acts = R.Plan({ enemies = 2, decision = "pre-defend", bots = bots })
	T.eq(acts.c.act, "pre-defend")
	T.eq(acts.c.pick, "nearest")
	T.eq(acts.a.act, "pre-defend")
	T.eq(acts.b.act, "pre-defend")
	T.eq(acts.d.act, "keep-farm", "the fourth free bot is not needed")
	T.eq(acts.e.act, "keep-farm", "busy")
	T.eq(acts.c.holdOnly, false)
	-- Five heroes: everyone free goes (need 5, four free).
	acts = R.Plan({ enemies = 5, decision = "pre-defend", bots = bots })
	T.eq(acts.d.act, "pre-defend")
	T.eq(acts.e.act, "keep-farm")
end)

T.test("plan: trade won, pushers keep pushing and the two nearest others split to hold", function()
	local R = rules()
	local bots = {
		{ id = "a", eta = 20, free = true, pusher = true },
		{ id = "b", eta = 22, free = true, pusher = true },
		{ id = "c", eta = 8, free = true },
		{ id = "d", eta = 40, free = true },
		{ id = "e", eta = 12, free = true },
	}
	local acts = R.Plan({ enemies = 5, decision = "keep-push", bots = bots })
	T.eq(acts.a.act, "keep-push")
	T.eq(acts.b.act, "keep-push")
	T.eq(acts.c.act, "split")
	T.eq(acts.e.act, "split")
	T.eq(acts.d.act, "keep-farm")
	T.eq(acts.c.holdOnly, true, "two of ours against five: hold and poke only")
	-- Next second d is nearer, but c and e stay picked (no flip between bots).
	bots[4].eta = 1
	local again = R.Plan({ enemies = 5, decision = "keep-push", bots = bots, previous = { c = "split", e = "split" } })
	T.eq(again.c.act, "split")
	T.eq(again.e.act, "split")
	T.eq(again.d.act, "keep-farm")
	-- Two enemies only: the split pair may fight (lane-defence rules).
	T.eq(R.Plan({ enemies = 2, decision = "keep-push", bots = bots }).c.holdOnly, false)
end)

T.test("desire: a sent bot is lifted only over the 'nobody there yet' cuts; push capped except a kill push", function()
	local R = rules()
	local sent = { act = "pre-defend" }
	local d, lifted = R.SentDesire(sent, 0, "no-heroes")
	T.eq(d, R.SENT_DESIRE)
	T.eq(lifted, true)
	T.eq((R.SentDesire(sent, 0, "push-group")), R.SENT_DESIRE, "the trade decides the push-group cut")
	for _, why in ipairs({ "order", "level", "laning", "roshan-tormentor", "tower-low-or-no-tp", "outnumbered" }) do
		T.eq((R.SentDesire(sent, 0.1, why)), 0.1, why .. " is not lifted")
	end
	T.eq((R.SentDesire(sent, 0.85, "lane")), 0.85, "never lowered")
	T.eq((R.SentDesire({ act = "keep-farm" }, 0, "no-heroes")), 0)
	T.eq((R.SentDesire(nil, 0.2, "lane")), 0.2)
	T.eq(R.PushCap(sent, 0.65), R.PUSH_CAP)
	T.eq(R.PushCap({ act = "split" }, 0.78), R.PUSH_CAP)
	T.eq(R.PushCap(sent, 0.99), 0.99, "a kill push is left alone")
	T.eq(R.PushCap({ act = "keep-push" }, 0.65), 0.65)
	T.eq(R.PushCap(nil, 0.65), 0.65)
	-- Game 130, shadow_demon t=3206: sent with a push desire of 0; the cap left it at 0 and the strength floor raised
	-- it to 0.78 (strength-join was=0.00). The second value tells the caller the bot is held off the push.
	local desire, heldOff = R.PushCap(sent, 0)
	T.eq(desire, 0)
	T.eq(heldOff, true)
	T.eq(select(2, R.PushCap({ act = "keep-farm" }, 0)), false)
	T.eq(select(2, R.PushCap(sent, 0.95)), false, "a kill push")
end)

T.test("given up: game 131, the mid T2 under 25% with 4 enemies at it", function()
	local R = rules()
	-- Dire t=2230-2232: the mid T2 at 0.45, 0.30, 0.26 with 3-4 enemies at it (seen now: heroAge 0); the defend mode
	-- refused it under 0.25 (forecast-skip why=tower-low-or-no-tp from t=2232). No Glyph ready (glyphReady false).
	T.eq(R.GivenUp(0.45, 0, false), false)
	T.eq(R.GivenUp(0.26, 0, false), false)
	T.eq(R.GivenUp(0.24, 0, false), true, "the defend mode refuses it to every bot")
	T.eq(R.GivenUp(0.24, nil, false), false, "no hero at it: a bot may still defend it")
	T.eq(R.GivenUp(nil, 0, false), false)
	-- Game 132 fix: radiant mid T2 given up at t=2301 (hp=0.15); at t=2304 its heroes were out of the given-up read
	-- (last seen 5s before) but the forecast still counted them (why=wave, seenAge=5) and sent Lina, Visage and Muerta.
	-- It stays given up while they were at it within GIVE_UP_HOLD.
	T.eq(R.GivenUpHeld(0.15, 0, false, false), true, "t=2301")
	T.eq(R.GivenUpHeld(0.15, 5, true, false), true, "t=2304: still given up, their heroes 5s in the fog")
	T.eq(R.GivenUpHeld(0.15, 5, false, false), false, "never given up: a bot may still defend it")
	local held, why = R.GivenUpHeld(0.25, 0, true, false)
	T.eq(held, false, "back at 25% HP: no longer given up")
	T.eq(why, "hp")
	T.eq((R.GivenUpHeld(nil, 0, true, false)), false)
end)

-- Maintainer, live game 137 (2026-12-13): "giving up tower <10% hp only when the tower is pushed by enemy heroes. if
-- only creep, defend it", then "10% tower HP threshold is too small to defend. if the team decide to defend and wait
-- for other to defend, that time the tower might already down if we don't have glyph".
T.test("given up (live game 137): a hero push under 25%, under 10% with the Glyph ready; creeps alone never", function()
	local R = rules()
	T.eq(R.GIVE_UP_HP, 0.25)
	T.eq(R.GIVE_UP_RADIUS, 1200)
	T.eq(R.GIVE_UP_SEEN, 5, "Fu.GetLastSeenEnemiesNearLoc's own window")
	T.eq(R.GIVE_UP_HOLD, R.SEEN_AGE, "the latch runs out with the forecast's hero read")
	T.eq(R.GiveUpFloor(false), 0.25)
	T.eq(R.GiveUpFloor(true), R.CONTEST_MIN_HP, "the Glyph floor is the contest floor")
	-- GetGlyphCooldown(): 0 with a charge ready, 5 two seconds after a cast (the 7s between uses), 342 with no charge
	-- left (game 084, docs/BOT_API_RUNTIME.md).
	T.eq(R.GlyphCounts(0), true, "a charge ready")
	T.eq(R.GlyphCounts(5), true, "just cast: the save must not flip the floor back")
	T.eq(R.GlyphCounts(342), false, "no charge left")
	T.eq(R.GlyphCounts(nil), false)
	T.eq(R.GivenUp(0.20, 0, false), true, "hero push at 20%, no Glyph: given up")
	T.eq(R.GivenUp(0.20, 0, true), false, "hero push at 20%, Glyph ready: defended")
	T.eq(R.GivenUp(0.05, 0, true), true, "hero push at 5%, Glyph ready: given up")
	T.eq(R.GivenUp(0.05, nil, false), false, "creeps alone at 5%: defended")
	T.eq(R.GivenUp(0.05, nil, true), false, "creeps alone at 5%, Glyph ready: defended")
	T.eq(R.GivenUp(0.05, 6, false), false, "a hero last seen at it 6s ago is not a hero there now")
	T.eq(R.GivenUp(0.05, 4, false), true, "4s ago is")
	-- The latch: given up at 5% against heroes; they go into the fog at the tower.
	T.eq((R.GivenUpHeld(0.05, 9, true, false)), true, "9s in the fog: still given up")
	T.eq((R.GivenUpHeld(0.05, 10, true, false)), true, "10s: still")
	local held, why = R.GivenUpHeld(0.05, nil, true, false)
	T.eq(held, false, "no hero at it for the window: defended again")
	T.eq(why, "creeps-only")
	held, why = R.GivenUpHeld(0.05, 11, true, false)
	T.eq(held, false)
	T.eq(why, "creeps-only")
	-- Given up at 20% with no Glyph; the Glyph comes ready while their heroes are still there: defended.
	held, why = R.GivenUpHeld(0.20, 0, true, true)
	T.eq(held, false, "the Glyph is ready: 20% is defended")
	T.eq(why, "glyph")
	T.eq((R.GivenUpHeld(0.08, 0, true, true)), true, "under 10% with heroes there: still given up")
	held, why = R.GivenUpHeld(0.30, 0, true, false)
	T.eq(held, false)
	T.eq(why, "hp")
	T.eq(select(2, R.GivenUpHeld(0.05, nil, false, false)), nil, "never given up: no release")
end)

T.test("team pre-defend: game 131, the mid T2", function()
	local R = rules()
	local mid = 2
	-- t=2245: trade=pre-defend theirTake=3, but every sent bot was refused (no lift): the team is not held.
	local forecast = { lane = mid, decision = "pre-defend", age = 0 }
	T.eq(R.TeamPreDefend(forecast), false, "no sent bot holds a lift: the strength push may go")
	forecast.liftLane, forecast.liftAge = mid, 1
	T.eq(R.TeamPreDefend(forecast), true, "a sent bot holds its lift on that lane")
	forecast.liftAge = 3
	T.eq(R.TeamPreDefend(forecast), false, "the lift is stale")
	forecast.liftAge, forecast.liftLane = 0, 1
	T.eq(R.TeamPreDefend(forecast), false, "the lift was for another lane")
	T.eq(
		R.TeamPreDefend({ lane = mid, decision = "keep-push", age = 0, liftLane = mid, liftAge = 0 }),
		false,
		"a split under a keep-push trade does not hold the team"
	)
	T.eq(
		R.TeamPreDefend({ lane = mid, decision = "pre-defend", age = 5, liftLane = mid, liftAge = 0 }),
		false,
		"nobody ticked the forecast"
	)
	T.eq(R.TeamPreDefend(nil), false)
end)

-- Maintainer after game 131: "when both team have same number of heroes alive and available to defend, then try to
-- defend." Rules.Contest lifts the given-up cut for such a tower.
T.test("contest (game 131 fix): replay of Dire's mid T2, t=2225-2255", function()
	local R = rules()
	-- t=2225: three of Dire dead (Huskar respawned at t=2224, Keeper at t=2231); one bot could come, three enemies.
	local on, why = R.Contest({ ours = 1, theirs = 3, hp = 0.68 })
	T.eq(on, false, "one bot against three: no contest")
	T.eq(why, "alone")
	-- t=2231-2232: Templar Assassin, Keeper and Dazzle at eta=3 (TP ready) and Huskar, four against 3-4 at the tower.
	on, why = R.Contest({ ours = 4, theirs = 4, hp = 0.26 })
	T.eq(on, true, "four against four: contested")
	T.eq(why, "even")
	T.eq((R.Contest({ ours = 4, theirs = 3, hp = 0.20 })), true, "four against three at 20% HP")
	-- t=2255: all five of theirs at it, our five alive: still on.
	on, why = R.Contest({ ours = 5, theirs = 5, hp = 0.18, on = true, onFor = 24 })
	T.eq(on, true, "5v5 keeps it")
	T.eq(why, "kept")
end)

T.test("contest (game 132 fix): it drops the second they are more than we are", function()
	local R = rules()
	-- Radiant top T2: contest-on t=2120 ours=2 theirs=1.
	local on, why = R.Contest({ ours = 2, theirs = 1, hp = 0.25 })
	T.eq(on, true)
	T.eq(why, "even")
	-- t=2125, 5s in: four of Dire at the tower (hg-step lane-fight heroes=4 allies=2). The old rule kept it until
	-- t=2130 (min-time, dur=10); Visage died at t=2127.
	on, why = R.Contest({ ours = 2, theirs = 4, hp = 0.22, on = true, onFor = 5 })
	T.eq(on, false, "outnumbered 5s in: drops at once")
	T.eq(why, "outnumbered")
	T.eq((R.Contest({ ours = 2, theirs = 3, hp = 0.22, on = true, onFor = 1 })), false, "one behind, 1s in: drops")
	T.eq((R.Contest({ ours = 3, theirs = 3, hp = 0.22, on = true, onFor = 1 })), true, "even: kept")
	T.eq((R.Contest({ ours = 4, theirs = 3, hp = 0.22, on = true, onFor = 30 })), true, "ahead: kept")
	T.eq(R.CONTEST_MIN, nil, "no minimum time against being outnumbered")
	T.eq(R.CONTEST_DROP, nil)
end)

T.test("contest (game 131 fix): the floor, the drop and the wait before a new contest", function()
	local R = rules()
	-- Not on at one of ours, nor outnumbered.
	T.eq(select(2, R.Contest({ ours = 1, theirs = 1, hp = 0.2 })), "alone", "two of ours at least")
	T.eq(select(2, R.Contest({ ours = 2, theirs = 3, hp = 0.2 })), "outnumbered")
	T.eq((R.Contest({ ours = 2, theirs = 2, hp = 0.2 })), true, "2v2")
	T.eq((R.Contest({ ours = 3, theirs = 0, hp = 0.2 })), true)
	-- The floor (decided by the maintainer, live game 131: "tower under 10% hp can be given up"): under 10% it stays
	-- given up, also while on.
	T.eq(R.CONTEST_MIN_HP, 0.10)
	T.eq(select(2, R.Contest({ ours = 5, theirs = 1, hp = 0.09 })), "hp")
	T.eq(select(2, R.Contest({ ours = 5, theirs = 1, hp = 0.09, on = true, onFor = 2 })), "hp", "drops at once")
	T.eq((R.Contest({ ours = 5, theirs = 1, hp = 0.10 })), true, "at 10% exactly")
	-- On: one hero behind drops (game 132 fix; it was kept 10s, then until two behind).
	local on, why = R.Contest({ ours = 3, theirs = 4, hp = 0.2, on = true, onFor = 12 })
	T.eq(on, false, "one behind: drops")
	T.eq(why, "outnumbered")
	T.eq((R.Contest({ ours = 3, theirs = 3, hp = 0.2, on = true, onFor = 12 })), true, "even: kept")
	-- One of ours left: a lone defender is not sent in.
	on, why = R.Contest({ ours = 1, theirs = 1, hp = 0.2, on = true, onFor = 3 })
	T.eq(on, false)
	T.eq(why, "alone")
	-- After a drop: no new contest for CONTEST_RETRY seconds.
	on, why = R.Contest({ ours = 5, theirs = 3, hp = 0.2, offAgo = 4 })
	T.eq(on, false)
	T.eq(why, "retry")
	T.eq((R.Contest({ ours = 5, theirs = 3, hp = 0.2, offAgo = R.CONTEST_RETRY })), true, "after the wait")
	-- The peak of their count over CONTEST_PEAK seconds (vision flickers): older samples are dropped.
	local samples = { { at = 100, n = 5 }, { at = 103, n = 2 }, { at = 104, n = 3 } }
	T.eq(R.Peak(samples, 104), 5)
	T.eq(R.Peak(samples, 106), 3, "the 5 is 6s old")
	T.eq(#samples, 2)
	T.eq(R.Peak({}, 1), 0)
end)

T.test("contest (game 131 fix): the plan sends to a contested tower and nobody only holds", function()
	local R = rules()
	local function bots()
		return {
			{ id = 1, eta = 3, free = true, reach = true },
			{ id = 2, eta = 3, free = true, reach = true },
			{ id = 3, eta = 12, free = true, reach = true },
			{ id = 4, eta = 20, free = true, reach = true },
		}
	end
	-- Given up (towerLow): no new pick.
	local acts = R.Plan({ enemies = 4, decision = "pre-defend", theirTake = 3, towerLow = true, bots = bots() })
	T.eq(acts[1].act, "keep-farm")
	-- Contested: theirTake is the fixed CONTEST_ETA (game 131 read 2-3s), so eta 12 is not late; eta 20 still is.
	acts = R.Plan({
		enemies = 4,
		decision = "pre-defend",
		theirTake = R.CONTEST_ETA,
		contested = true,
		bots = bots(),
	})
	T.eq(acts[1].act, "pre-defend")
	T.eq(acts[2].act, "pre-defend")
	T.eq(acts[3].act, "pre-defend", "eta 12 within CONTEST_ETA + LATE_SLACK")
	T.eq(acts[4].act, "keep-farm")
	T.eq(acts[4].late, true)
	T.eq(acts[1].holdOnly, false, "a contest is a fight, not a hold")
	-- Without the contest, two against four only hold.
	acts = R.Plan({ enemies = 4, decision = "pre-defend", theirTake = 30, bots = { bots()[1], bots()[2] } })
	T.eq(acts[1].holdOnly, true)
end)

T.test("forecast farm: a sent bot farms a camp near the hold spot while the enemy is far, recalled in time", function()
	local R = rules()
	-- Live game on build 77ed2d5, t=1973-2002: 3-4 Radiant heroes at mid (theirTake=6..19), Dire's four stood at the mid
	-- T2 (forecast-hold why=wait) for ~20s. A camp 900 from the hold spot at speed 300: 3s back.
	local camp = { dist = 900, ours = true, towardEnemy = false }
	local function start(over)
		local s = {
			wait = true,
			enemyNear = 0,
			hp = 0.8,
			atHold = true,
			camp = camp,
			campBack = 900 / 300,
			back = 0,
		}
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return R.Farm(s)
	end
	for _, theirTake in ipairs({ 6, 9, 19 }) do
		T.eq((start({ theirTake = theirTake })), true, "theirTake=" .. theirTake .. ": 3s back + 2 fits")
	end
	T.eq(select(2, start({ theirTake = 5 })), "recall", "3s back + 2 does not fit in 5")
	T.eq(select(2, start({ theirTake = nil })), "recall", "no forecast time: no farm")
	T.eq(select(2, start({ theirTake = 19, hp = 0.49 })), "hp")
	T.eq(select(2, start({ theirTake = 19, enemyNear = 1 })), "enemy")
	T.eq(select(2, start({ theirTake = 19, wait = false })), "ended", "a hero or creep at the tower: a real defend")
	T.eq(select(2, start({ theirTake = 19, stayer = true })), "stayer")
	T.eq(select(2, start({ theirTake = 19, atHold = false })), "walking", "it reaches the hold spot first")
	T.eq(select(2, start({ theirTake = 19, sinceEnd = 3 })), "retry")
	T.eq((start({ theirTake = 19, sinceEnd = 5 })), true)
	local noCamp = select(2, R.Farm({ wait = true, enemyNear = 0, hp = 0.8, atHold = true, theirTake = 19, back = 0 }))
	T.eq(noCamp, "recall", "no camp: no walk time to check, no farm")
	T.eq(select(2, start({ theirTake = 19, camp = { dist = 950, ours = true }, campBack = 1 })), "camp", "too far")
	T.eq(select(2, start({ theirTake = 19, camp = { dist = 600, ours = false }, campBack = 2 })), "camp", "their camp")
	T.eq(
		select(2, start({ theirTake = 19, camp = { dist = 600, ours = true, towardEnemy = true }, campBack = 2 })),
		"camp",
		"toward the enemy group"
	)
	-- Farming: checked on the walk back from where it stands, so it does not turn back halfway out.
	local function farming(over)
		local s = { farming = true, wait = true, enemyNear = 0, hp = 0.8, theirTake = 9, back = 3 }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return R.Farm(s)
	end
	T.eq((farming()), true)
	T.eq(select(2, farming({ theirTake = 5 })), "recall", "t=1993 theirTake=9 drops to 5: back in time")
	T.eq(select(2, farming({ enemyNear = 1 })), "enemy", "an enemy within 1600 of the bot or the tower")
	T.eq(select(2, farming({ wait = false })), "ended")
	T.eq(select(2, farming({ cleared = true })), "cleared")
	T.eq(select(2, farming({ hp = 0.3 })), "hp")
	-- Toward the enemy: the camp nearer to the last-seen group than the hold spot.
	T.eq(R.CampTowardEnemy(1500, 2000), true)
	T.eq(R.CampTowardEnemy(2500, 2000), false)
	T.eq(R.CampTowardEnemy(nil, 2000), false, "no sighting: any side")
end)

T.test("forecast farm: with 3+ sent the lowest farm priority already at the tower stays there", function()
	local R = rules()
	-- t=1993: four sent (bex, huskar, keeper_of_the_light, templar_assassin). Positions are test inputs.
	local sent = {
		{ id = "ta", position = 1, towerDist = 64 },
		{ id = "huskar", position = 3, towerDist = 59 },
		{ id = "keeper", position = 4, towerDist = 0 },
		{ id = "bex", position = 5, towerDist = 0 },
	}
	T.eq(R.FarmStayer(sent, nil), "bex", "the position 5 stays, the cores farm")
	T.eq(R.FarmStayer(sent, "keeper"), "bex", "a lower farm priority at the tower takes over (keeper may farm)")
	T.eq(R.FarmStayer({ sent[1], sent[2], sent[3] }, "bex"), "keeper", "bex no longer sent: the next stays")
	T.eq(R.FarmStayer({ sent[1], sent[2] }, nil), nil, "two sent: both may farm")
	-- t=1973: templar_assassin was sent from eta=18. A far pos 5 is never the stayer, or the ones there all leave.
	local far = {
		{ id = "ta", position = 1, towerDist = 64 },
		{ id = "huskar", position = 3, towerDist = 59 },
		{ id = "bex", position = 5, towerDist = 6000 },
	}
	T.eq(R.FarmStayer(far, nil), "huskar", "bex is 6000 away: huskar, the lowest priority at the tower, stays")
	T.eq(R.FarmStayer(far, "bex"), "huskar")
	T.eq(R.FarmStayer({ { id = "a", position = 5, towerDist = 5000 }, far[3], { id = "c", towerDist = 900 } }), nil)
	local tie = {
		{ id = "a", position = 5, towerDist = 800 },
		{ id = "b", position = 5, towerDist = 200 },
		{ id = "c", position = 1, towerDist = 0 },
	}
	T.eq(R.FarmStayer(tie, nil), "b", "same position: the nearer to the tower")
	T.eq(R.FarmStayer(tie, "a"), "a", "same position: the previous one is kept")
end)

T.test("base split (#388): a wave clearer within 6s goes instead of the nearest and fills a small rim alone", function()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	local L = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
	local bots = {
		{ id = "cm", dist = { top = 1000 }, eta = { top = 4 } },
		{ id = "jugg", dist = { top = 1500 }, eta = { top = 5 } },
		{
			id = "lina",
			dist = { top = 2500 },
			eta = { top = 8 },
			value = { clear = true, clearSpell = "lina_dragon_slave" },
		},
	}
	local rims = { { lane = "top", why = "wave", need = 2, alive = true } }
	local assign, count, keep, _, _, picks = L.AssignRims(rims, bots, {})
	T.eq(assign.lina, "top")
	T.eq(picks.lina.pick, "clear")
	T.eq(picks.lina.eta, 8)
	T.eq(picks.lina.spell, "lina_dragon_slave")
	T.eq(count.top, 1, "one clearer instead of two right-clickers")
	T.eq(assign.cm, nil)
	-- Next second the kept clearer still fills the rim.
	assign, count = L.AssignRims(rims, bots, keep)
	T.eq(count.top, 1)
	T.eq(assign.lina, "top")
	-- A bigger wave (need 3): the clearer and the two nearest.
	rims[1].need = 3
	assign, count = L.AssignRims(rims, bots, {})
	T.eq(count.top, 3)
	-- The clearer 8s behind the nearest: the nearest goes.
	rims[1].need = 1
	bots[3].eta.top = 12
	assign, count, _, _, _, picks = L.AssignRims(rims, bots, {})
	T.eq(assign.cm, "top")
	T.eq(picks.cm.pick, "nearest")
	T.eq(count.top, 1)
	-- Old callers (no eta / value): the nearest, as before.
	assign = L.AssignRims(rims, { { id = "a", dist = { top = 900 } }, { id = "b", dist = { top = 300 } } }, {})
	T.eq(assign.b, "top")
	T.eq(assign.a, nil)
end)

T.test("forecast: a walk within the enemy's take time reaches the tower (live game 188, Lion t=2311)", function()
	local R = rules()
	-- Lion's TP was used 49s before (fountain TP out, t=2262): eta=16 by walk against theirTake=18 (t=2311).
	T.eq(R.WalkReach(16, 18), true, "16s walk, 18s take + 5s slack")
	T.eq(R.WalkReach(16, 26), true, "t=2283: 26s take")
	T.eq(R.WalkReach(10, nil), true, "within REACH_WALK without a take time")
	T.eq(R.WalkReach(16, nil), false, "no take time: the 11s cut")
	T.eq(R.WalkReach(16, math.huge), false, "an unknown take time: the 11s cut")
	T.eq(R.WalkReach(30, 15), false, "game 130 earth_spirit: eta=30 against theirTake=15 stays late")
	T.eq(R.WalkReach(nil, 18), false)
	-- In the plan: Lion is a candidate now, not late.
	local acts = R.Plan({
		enemies = 3,
		decision = "pre-defend",
		theirTake = 18,
		bots = {
			{ id = 1, eta = 3, free = false, sentFor = 30 }, -- crystal_maiden, kept
			{ id = 2, eta = 2, free = false, sentFor = 30 }, -- mars, kept
			{ id = 3, eta = 1, free = false, sentFor = 30 }, -- skeleton_king, kept
			{ id = 4, eta = 16, free = true, reach = R.WalkReach(16, 18), value = { disable = true } }, -- lion
		},
		previous = { [1] = "pre-defend", [2] = "pre-defend", [3] = "pre-defend" },
	})
	T.eq(acts[4].act, "pre-defend", "need = enemies + 1 = 4: Lion is the fourth")
	T.eq(acts[4].late, nil)
end)

T.test("forecast: a sent bot's fountain TP goes to the forecast lane (live game 188, Sniper t=2318)", function()
	local R = rules()
	local lane, byForecast = R.FountainTpLane(1, 3)
	T.eq(lane, 1, "sent to top, own lane bottom: top")
	T.eq(byForecast, true)
	lane, byForecast = R.FountainTpLane(nil, 3)
	T.eq(lane, 3, "not sent: its own lane")
	T.eq(byForecast, false)
end)

T.test("forecast: a sent bot's Roshan peek stays under the defend lift (live game 188, Lion t=2317)", function()
	local R = rules()
	local desire, capped = R.SentRoshDesire(true, false, 0.88)
	T.eq(capped, true, "Lion's peek at 0.88 while sent")
	T.ok(desire < R.SENT_DESIRE, "under the 0.75 defend lift")
	desire, capped = R.SentRoshDesire(true, true, 0.88)
	T.eq(desire, 0.88, "a committed take is kept")
	T.eq(capped, false)
	desire, capped = R.SentRoshDesire(false, false, 0.88)
	T.eq(desire, 0.88, "not sent: unchanged")
	desire, capped = R.SentRoshDesire(true, false, 0.4)
	T.eq(desire, 0.4, "already under the cap")
	T.eq(capped, false)
end)

T.test("lone pick (game 212 fix): Roshan drops the pick only for a free bot; retreat always does", function()
	local R = rules()
	local base = { pickedFor = 2, readAgo = 1, present = true, keptEta = 18, bestEta = 18 }
	local function hold(over)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		for k, v in pairs(over) do
			s[k] = v
		end
		return R.LoneHold(s)
	end
	-- Radiant t=1928-1937, busy=5: the pick at Roshan and every other bot at Roshan or in a fight too: kept.
	local keep, why = hold({ released = true, bestBusy = true })
	T.eq(keep, true)
	T.eq(why, "min-time")
	T.eq((hold({ released = true, bestBusy = false })), false, "at Roshan with a free bot to come: the free one")
	T.eq((hold({ retreat = true, released = true, bestBusy = true })), false, "retreat always drops it")
	T.eq((hold({ present = false, bestBusy = true })), false, "dead")
	T.eq((hold({ pickedFor = R.LONE_MIN, released = true, bestBusy = true })), false, "after LONE_MIN: no Roshan keep")
	-- A gap in the reads shorter than the minimum time is the same pick (LONE_STALE = LONE_MIN).
	T.eq(R.LONE_STALE >= R.LONE_MIN, true)
	T.eq((hold({ readAgo = 4 })), true, "a 4s gap in the reads (t=1928 -> 1932)")
	-- The t=1928-1937 replay, every bot busy: techies, then the nearest each read is another Roshan bot.
	local reads = {
		{ t = 1928, best = "techies" },
		{ t = 1932, best = "primal_beast" },
		{ t = 1934, best = "largo" },
		{ t = 1936, best = "techies" },
		{ t = 1937, best = "largo" },
	}
	local pick, pickedAt, lastRead, changes, changedAt = nil, nil, nil, 0, nil
	for _, r in ipairs(reads) do
		local chosen = r.best
		if pick ~= nil and pick ~= chosen then
			local stays = R.LoneHold({
				pickedFor = r.t - pickedAt,
				readAgo = r.t - lastRead,
				present = true,
				released = true,
				bestBusy = true,
				keptEta = 20,
				bestEta = 18,
			})
			if stays then
				chosen = pick
			end
		end
		if chosen ~= pick then
			if pick ~= nil then
				changes, changedAt = changes + 1, r.t
			end
			pick, pickedAt = chosen, r.t
		end
		lastRead = r.t
	end
	-- Four changes in 9s before; now one, at t=1937, once techies' LONE_MIN is over.
	T.eq(changes, 1, "one change")
	T.eq(changedAt, 1937)
	T.ok(changedAt - 1928 >= R.LONE_MIN, "not before LONE_MIN")
	T.eq(pick, "largo")
end)

T.test("lone pick (game 212 fix): a TP counts only where it is cast, and an unused one stops counting", function()
	local R = rules()
	-- Dire t=4258: Pudge 6435 from the Ancient with a TP ready: counted (the defend TP rule casts it past 5000).
	T.eq(R.LoneTpCounts(true, 6435, nil), true)
	T.eq(R.LoneTpCounts(true, 4000, nil), false, "near: it walks")
	T.eq(R.LoneTpCounts(false, 9000, nil), false, "no TP")
	T.eq(R.LoneTpCounts(true, 9000, 5), false, "a TP went unused 5s ago")
	T.eq(R.LoneTpCounts(true, 9000, R.LONE_TP_RETRY + 1), true)
	-- Unused: still ready and not channelling LONE_TP_GRACE seconds after the TP was counted.
	T.eq(R.LoneTpUnused({ via = "tp", pickedFor = R.LONE_TP_GRACE, tpReady = true, channeling = false }), true)
	T.eq(R.LoneTpUnused({ via = "tp", pickedFor = 1, tpReady = true, channeling = false }), false, "too soon")
	T.eq(R.LoneTpUnused({ via = "tp", pickedFor = 5, tpReady = true, channeling = true }), false, "channelling it")
	T.eq(R.LoneTpUnused({ via = "tp", pickedFor = 5, tpReady = false, channeling = false }), false, "cast")
	T.eq(R.LoneTpUnused({ via = "walk", pickedFor = 5, tpReady = true, channeling = false }), false, "walk")
end)

T.test("lone pick (game 276 fix): bots at a team objective, and one re-pick per spot after an unused TP", function()
	local R = rules()
	local function ids(pool)
		local list = {}
		for _, entry in ipairs(pool) do
			list[#list + 1] = entry.id
		end
		return table.concat(list, ",")
	end
	-- Radiant t=2914: all five in the Roshan call (busy=5). Nobody may be named.
	local five = {}
	for _, name in ipairs({ "techies", "wisp", "sniper", "invoker", "magnataur" }) do
		five[#five + 1] = { id = name, committed = true, objective = true, eta = 3 }
	end
	local pool, skipped = R.LoneObjectivePool(five)
	T.eq(#pool, 0, "every bot in the call")
	T.eq(skipped, 5)
	-- t=2920: Wisp's call dropped (ward mode): only he.
	five[2].committed, five[2].objective = false, false
	pool, skipped = R.LoneObjectivePool(five)
	T.eq(ids(pool), "wisp")
	T.eq(skipped, 4)
	-- At the Roshan / Tormentor mode without a call: left out while another bot arrives within LONE_OBJECTIVE_ETA.
	pool = R.LoneObjectivePool({
		{ id = "lion", objective = true, eta = 3 },
		{ id = "lina", eta = R.LONE_OBJECTIVE_ETA },
	})
	T.eq(ids(pool), "lina")
	pool = R.LoneObjectivePool({
		{ id = "lion", objective = true, eta = 3 },
		{ id = "lina", eta = R.LONE_OBJECTIVE_ETA + 1 },
	})
	T.eq(ids(pool), "lion,lina", "nobody else within 20 s: the objective bot may come")
	pool = R.LoneObjectivePool({
		{ id = "lion", objective = true, eta = 3 },
		{ id = "lina", retreat = true, eta = 2 },
	})
	T.eq(ids(pool), "lion,lina", "a retreating bot is no answer")
	pool = R.LoneObjectivePool({ { id = "lion", committed = true, eta = 1 }, { id = "lina", eta = 60 } })
	T.eq(ids(pool), "lina", "a committed bot never, however near")
	T.eq(R.LONE_COMMIT_DESIRE <= 0.96, true, "the team call (0.96) commits")
	T.eq(R.LONE_COMMIT_DESIRE > 0.85, true, "above the severe hg-creeps desire")
	-- The re-pick after an unused TP: the first at once, then not again within LONE_REPICK_EVERY.
	T.eq(R.LoneRepick(nil), true)
	T.eq(R.LoneRepick(3), false)
	T.eq(R.LoneRepick(R.LONE_REPICK_EVERY), true)
end)

T.test("lone pick (night 12-23 fix): only bots the base assignment and the forecast let come", function()
	local R = rules()
	local function ids(pool)
		local list = {}
		for _, entry in ipairs(pool) do
			list[#list + 1] = entry.id
		end
		return table.concat(list, ",")
	end
	-- Game 242 t=1626, radiant mid T3 creeps: the assignment gave the mid rim (lane 2) to Bloodseeker; Primal Beast and
	-- Wisp had no rim. The rim's own bot answers (pick=rim).
	local pool, kind, skipped = R.LonePool({
		{ id = "bloodseeker", rim = 2, hp = 1 },
		{ id = "primal_beast", hp = 1 },
		{ id = "wisp", hp = 1 },
	}, 2, true)
	T.eq(kind, "rim")
	T.eq(ids(pool), "bloodseeker")
	T.eq(skipped.assigned + skipped.sent + skipped.hurt, 0)
	-- t=2266-2273, bottom T3 creeps: Bloodseeker, Primal Beast and Wisp held on the top rim (lane 1), Techies sent to a
	-- T2 by the forecast, Puck hurt: nobody may be named.
	pool, kind, skipped = R.LonePool({
		{ id = "bloodseeker", rim = 1, hp = 1 },
		{ id = "primal_beast", rim = 1, hp = 1 },
		{ id = "wisp", rim = 1, hp = 1 },
		{ id = "techies", sentLane = 1, hp = 1 },
		{ id = "puck", hp = 0.2 },
	}, 3, true)
	T.eq(kind, "free")
	T.eq(#pool, 0, "nobody free")
	T.eq(skipped.assigned, 3)
	T.eq(skipped.sent, 1)
	T.eq(skipped.hurt, 1)
	-- A bot on the base rim is held at the Ancient: not free for a lane's high ground. One with no rim is.
	pool, kind = R.LonePool({ { id = "lion", rim = "base", hp = 1 }, { id = "lina", hp = 0.9 } }, 3, true)
	T.eq(kind, "free")
	T.eq(ids(pool), "lina")
	-- At the Ancient (rimKey "base") the base rim's bot answers.
	pool, kind = R.LonePool({ { id = "lion", rim = "base", hp = 1 }, { id = "lina", hp = 0.9 } }, "base", true)
	T.eq(kind, "rim")
	T.eq(ids(pool), "lion")
	-- No base assignment: every bot not sent elsewhere, hurt or not (the old pool).
	pool, kind, skipped = R.LonePool({ { id = "lion", hp = 0.1 }, { id = "lina", sentLane = 2 } }, 3, false)
	T.eq(kind, "all")
	T.eq(ids(pool), "lion")
	T.eq(skipped.sent, 1)
	T.eq(skipped.hurt, 0)
	-- A send to the spot's own lane is no send elsewhere.
	pool = R.LonePool({ { id = "lina", sentLane = 3, hp = 1 } }, 3, true)
	T.eq(ids(pool), "lina")
	T.eq(R.LONE_FREE_HP, 0.3, "the base assignment's own HP cut")
	-- One ally at the spot: defend.lua reads the pick only for a bot with nobody else there, so only that ally
	-- (there=0) may be named, not a far bot that would never take it (there=1).
	pool, kind, skipped =
		R.LonePool({ { id = "sniper", hp = 1, there = 0 }, { id = "lion", hp = 1, there = 1 } }, 3, true)
	T.eq(kind, "free")
	T.eq(ids(pool), "sniper")
	T.eq(skipped.there, 1)
	-- Two at the spot: every bot has someone else there, nobody is named (they answer as the near ones).
	pool, kind, skipped =
		R.LonePool({ { id = "sniper", hp = 1, there = 1 }, { id = "lion", hp = 1, there = 1 } }, 3, true)
	T.eq(#pool, 0)
	T.eq(skipped.there, 2)
	-- No base assignment: there= is not read (the old pool).
	pool = R.LonePool({ { id = "lion", there = 2 } }, 3, false)
	T.eq(ids(pool), "lion")
	-- Game 283 t=3492-3494: Techies ended outnumbered and yields to his retreat; Magnus is free. Only Magnus.
	pool, kind, skipped = R.LonePool({
		{ id = "techies", hp = 1, there = 0, yielding = true },
		{ id = "magnataur", hp = 1, there = 0 },
	}, 3, true)
	T.eq(kind, "free")
	T.eq(ids(pool), "magnataur")
	T.eq(skipped.yield, 1)
	-- Both yield: nobody (pick=none), not the old swap between the two.
	pool, kind, skipped = R.LonePool({
		{ id = "techies", hp = 1, yielding = true },
		{ id = "magnataur", hp = 1, yielding = true },
	}, 3, false)
	T.eq(kind, "all")
	T.eq(#pool, 0)
	T.eq(skipped.yield, 2)
	-- A rim's own bot stays named while it yields: the assignment holds it.
	pool, kind = R.LonePool({ { id = "techies", rim = 3, hp = 1, yielding = true } }, 3, true)
	T.eq(kind, "rim")
	T.eq(ids(pool), "techies")
end)

T.test("hold-only spot (game 212 fix): out of the group's reach from the send on", function()
	local R = rules()
	-- Not hold-only: the old wait at HOLD_BEHIND, and the defence once heroes or creeps are at the tower.
	local why, far = R.HoldKind({ holdOnly = false, heroes = 0, creeps = 0 })
	T.eq(why, "wait")
	T.eq(far, false)
	T.eq((R.HoldKind({ holdOnly = false, heroes = 2 })), nil)
	T.eq((R.HoldKind({ holdOnly = false, creeps = 3 })), nil)
	-- Warlock, dire bot T2, t=1634-1640: hold-only, the group of five in the fog (heroes=0) about 2 walks away.
	why, far = R.HoldKind({ holdOnly = true, heroes = 0, creeps = 0, groupDist = 4500 })
	T.eq(why, "wait", "the group 12.7s out: it may farm")
	T.eq(far, true, "but at the far spot")
	why, far = R.HoldKind({ holdOnly = true, heroes = 0, creeps = 2, groupDist = 3000 })
	T.eq(why, "hold-only", "creeps at the tower with the group 7.7s out: it does not walk in (t=1634 lane-fog)")
	T.eq(far, true)
	T.eq((R.HoldKind({ holdOnly = true, heroes = 0, creeps = 2, groupDist = 6000 })), nil, "creeps alone, group far")
	why, far = R.HoldKind({ holdOnly = true, heroes = 3, creeps = 0 })
	T.eq(why, "hold-only")
	T.eq(far, true)
	T.near(R.GroupEta(R.HOLD_GROUP_REACH + 300 * 8), 8, 0.01)
	T.eq(R.GroupEta(nil), nil)
	-- The spot: the first one 1400+ from the group, else the farthest.
	local spots = { Vector(0, 1200, 0), Vector(0, 1600, 0), Vector(0, 2000, 0) }
	T.eq(R.HoldOnlyPick(spots, nil), spots[1])
	T.eq(R.HoldOnlyPick(spots, Vector(0, -800, 0)), spots[1], "the group at the tower's far side")
	T.eq(R.HoldOnlyPick(spots, Vector(0, 100, 0)), spots[2], "the group past the tower")
	T.eq(R.HoldOnlyPick(spots, Vector(0, 1500, 0)), spots[3], "the group on the spots: the farthest")
	T.eq(R.HoldOnlyPick({}, nil), nil)
	-- The walk back along a straight lane (amount 0 at our base): one spot per distance, all behind the tower.
	local tower = Vector(6000, 0, 0)
	local function point(a)
		return Vector(-6000 + 12000 * a, 0, 0)
	end
	local function dist(p)
		return math.abs(p.x - tower.x)
	end
	local walked = R.HoldOnlyWalk(1, -1, point, dist, function()
		return true
	end)
	T.eq(#walked, #R.HOLD_ONLY_BEHIND)
	for i, spot in ipairs(walked) do
		T.ok(dist(spot) >= R.HOLD_ONLY_BEHIND[i], "spot " .. i .. " back " .. dist(spot))
		T.ok(dist(spot) < R.HOLD_ONLY_BEHIND[i] + 100, "spot " .. i .. " not much farther")
		T.ok(spot.x < tower.x, "toward our base")
	end
	-- A point that is not passable is skipped for the next one.
	local skipped = R.HoldOnlyWalk(1, -1, point, dist, function(p)
		return dist(p) > 1300 or dist(p) < 1200
	end)
	T.ok(dist(skipped[1]) > 1300, "past the blocked stretch")
end)

T.test(
	"push yield and commit gate (game 212 fix): a sent bot leaves a one-kill push; Valve's lane pick lets it go",
	function()
		local R = rules()
		local sent = { act = "pre-defend" }
		-- Radiant t=2164-2167: the top push read 0.91 (push.lua's one-kill floor): capped now.
		T.eq(R.PushCap(sent, 0.91), R.PUSH_CAP)
		T.eq(R.PushCap(sent, 0.99), 0.99, "two kills: left alone")
		-- t=2151-2162: defend.lua's commit gate zeroed the mid lane (committed-other / other-lane).
		T.eq(R.SentGatePass(2, 2, "committed-other", nil), true)
		T.eq(R.SentGatePass(2, 2, "other-lane", nil), true)
		T.eq(R.SentGatePass(2, 2, "other-lane", 1), false, "a base-lane assignment keeps its rim")
		T.eq(R.SentGatePass(1, 2, "other-lane", nil), false, "sent to another lane")
		T.eq(R.SentGatePass(nil, 2, "other-lane", nil), false, "not sent")
		T.eq(R.SentGatePass(2, 2, "defending-other", nil), false, "another gate")
	end
)

T.test(
	"lone pick (game 257 fix): a free pick holds while its wave stands and the heroes near do not outnumber ours",
	function()
		local R = rules()
		local function hold(over)
			-- Dire mid T3, t=2473: Primal Beast alone (ours=1) on a 2-creep wave, picked 9 s before, the last creep-only
			-- read 2 s before.
			local s = { creeps = 2, enemies = 1, ours = 1, hp = 1, since = 2 }
			for k, v in pairs(over) do
				s[k] = v
			end
			return R.LoneHeroesHold(s)
		end
		-- t=2473: one hero (Techies) against him: the pick holds (the old read cut it, base-not-needed).
		local keep, why = hold({})
		T.eq(keep, true)
		T.eq(why, "even")
		keep, why = hold({ enemies = 0 })
		T.eq(keep, true)
		T.eq(why, "creeps")
		-- t=2476: two heroes against one (rim-verdict act=fall-back allies=1 enemies=2): the pick ends.
		keep, why = hold({ enemies = 2 })
		T.eq(keep, false)
		T.eq(why, "outnumbered")
		T.eq((hold({ enemies = 2, ours = 2 })), true, "two of ours against two")
		T.eq((hold({ enemies = 2, ours = 0 })), false, "the bot itself counts at least once")
		T.eq(select(2, hold({ readOutnumbered = true, enemies = 0 })), "outnumbered", "the lane read's own cut")
		-- The wave is gone: the pick ends.
		T.eq(select(2, hold({ creeps = R.LONE_WAVE_MIN - 1 })), "wave-gone")
		T.eq(select(2, hold({ creeps = 0 })), "wave-gone")
		-- The assignment or the forecast takes the bot: the pick ends, they rule.
		T.eq(select(2, hold({ rim = true })), "got-rim")
		T.eq(select(2, hold({ sent = true })), "sent")
		T.eq(select(2, hold({ hp = R.LONE_FREE_HP - 0.01 })), "hurt")
		T.eq((hold({ hp = R.LONE_FREE_HP })), true)
		-- A pick not read on the creep-only path for LONE_HEROES_MAX seconds is over.
		T.eq((hold({ since = R.LONE_HEROES_MAX })), true)
		T.eq(select(2, hold({ since = R.LONE_HEROES_MAX + 1 })), "timeout")
	end
)

T.test(
	"lone pick (2026-12-27 decision): the bot's own fight read ends it as outnumbered, and that end yields to the retreat",
	function()
		local R = rules()
		local function hold(over)
			local s = { creeps = 2, enemies = 1, ours = 1, hp = 1, since = 2 }
			for k, v in pairs(over) do
				s[k] = v
			end
			return R.LoneHeroesHold(s)
		end
		-- Game 257 t=2474: the tower count read one hero (even), the fight read left (duel-leave why=fog-outnumbered).
		local keep, why, src = hold({ fightOutnumbered = true })
		T.eq(keep, false)
		T.eq(why, "outnumbered")
		T.eq(src, "fight")
		T.eq(select(3, hold({ enemies = 2 })), "tower")
		T.eq(select(3, hold({ readOutnumbered = true })), "read")
		-- The fight read outranks the hurt cut, so a hurt outnumbered pick still yields.
		T.eq(select(2, hold({ fightOutnumbered = true, hp = 0.1 })), "outnumbered")
		-- Only an outnumbered end yields.
		T.eq(R.LoneYieldSeconds("outnumbered"), R.LONE_YIELD_SECONDS)
		T.ok(R.LONE_YIELD_SECONDS > 0)
		for _, endWhy in ipairs({ "wave-gone", "no-desire", "got-rim", "sent", "hurt", "timeout", "repicked" }) do
			T.eq(R.LoneYieldSeconds(endWhy), 0, endWhy)
		end
		-- The fight read: t=2474 Techies in sight, Magnus seen in the fog, Primal Beast alone.
		T.eq(R.LoneFightOutnumbered(1, 2, 1, nil), true, "one seen, two in the fog, one of ours")
		T.eq(R.LoneFightOutnumbered(1, 1, 1, nil), false, "one against one")
		T.eq(R.LoneFightOutnumbered(2, 2, 2, nil), false, "two against two")
		T.eq(R.LoneFightOutnumbered(2, 0, 0, nil), true, "the bot itself counts once")
		T.eq(R.LoneFightOutnumbered(0, 0, 1, "fog-outnumbered"), true, "the duel read's leave")
		T.eq(R.LoneFightOutnumbered(0, 0, 1, "outnumbered"), true)
		T.eq(R.LoneFightOutnumbered(0, 0, 1, "loses"), false, "a leave for another reason is not a count")
	end
)

T.test("lone pick (2026-12-27 decision): a pick whose read stands at 0 ends (headless games 260 / 261)", function()
	local R = rules()
	local function hold(over)
		local s = { creeps = 2, enemies = 0, ours = 1, hp = 1, since = 2 }
		for k, v in pairs(over) do
			s[k] = v
		end
		return R.LoneHeroesHold(s)
	end
	-- Game 261 t=1832: enemies=0 creeps=0 desire=0.00 for=199: the wave is gone, the pick ends at once.
	T.eq(select(2, hold({ creeps = 0, zeroFor = 0 })), "wave-gone")
	-- The wave stands but the read is at 0: a short 0 waits, a long one ends.
	local keep, why = hold({ zeroFor = 0 })
	T.eq(keep, true)
	T.eq(why, "wait")
	T.eq(select(2, hold({ zeroFor = R.LONE_ZERO_GRACE - 0.1 })), "wait")
	keep, why = hold({ zeroFor = R.LONE_ZERO_GRACE })
	T.eq(keep, false)
	T.eq(why, "no-desire")
	-- A read above 0 (zeroFor nil) is the old rule.
	T.eq(select(2, hold({})), "creeps")
end)

T.test(
	"objective hold (2026-12-28, Q18 / Q25): creep kinds, the wave's time to a building, the take's kill time",
	function()
		local R = rules()
		T.eq(R.CreepKind("npc_dota_creep_badguys_melee"), "melee")
		T.eq(R.CreepKind("npc_dota_creep_goodguys_ranged"), "ranged")
		T.eq(R.CreepKind("npc_dota_badguys_siege"), "siege")
		T.eq(R.CreepKind("npc_dota_creep_badguys_melee_upgraded"), "super")
		T.eq(R.CreepKind("npc_dota_creep_badguys_melee_upgraded_mega"), "mega")
		-- No tower: the walk, then the building's HP at the wave's damage.
		T.near(
			R.WaveCostTime({ walk = 2, creepHp = 3000, buildingDps = 100, rawDps = 200, buildingHp = 1000 }),
			12,
			0.01
		)
		-- A tower that clears the wave before it does the building's HP (100 * 15 s / 2 = 750 < 1000): never.
		T.eq(R.WaveCostTime({ creepHp = 3000, buildingDps = 100, buildingHp = 1000, towerDps = 200 }), math.huge)
		-- A slower tower: the damage falls as the creeps die; 30 s to clear, 1000 HP gone after 30 * (1 - sqrt(1/3)) s.
		T.near(
			R.WaveCostTime({ creepHp = 3000, buildingDps = 100, buildingHp = 1000, towerDps = 100 }),
			30 * (1 - math.sqrt(1 / 3)),
			0.01
		)
		-- Our creeps take the first hits: 4 s of 800 HP at 200 per second, the wave loses 600 HP to the tower and half of
		-- our creeps' damage; the rest (2400 HP, 80 per second on the building) does 960 at most.
		local ours = { creepHp = 3000, buildingDps = 100, rawDps = 200, towerDps = 100, oursHp = 800, oursDps = 100 }
		ours.buildingHp = 1000
		T.eq(R.WaveCostTime(ours), math.huge, "our creeps make the difference")
		ours.buildingHp = 900
		T.near(R.WaveCostTime(ours), 4 + 18, 0.01)
		T.eq(R.WaveCostTime({ creepHp = 0, buildingDps = 100, buildingHp = 100 }), math.huge, "no wave")
		-- The kill time: the Tormentor's 4000 shield, 20 per second back (npc_abilities.txt miniboss_unyielding_shield).
		T.near(R.ObjectiveKillTime(4000, 20, { { eta = 0, dps = 220 } }), 20, 0.01)
		T.near(R.ObjectiveKillTime(4000, 20, { { eta = 0, dps = 120 }, { eta = 10, dps = 300 } }), 17.5, 0.01)
		T.eq(R.ObjectiveKillTime(4000, 20, { { eta = 0, dps = 10 } }), math.huge, "under the shield's regeneration")
		-- The shield grows back while the first hitter alone is too weak, never above its full value.
		T.near(R.ObjectiveKillTime(1000, 20, { { eta = 0, dps = 10 }, { eta = 5, dps = 110 } }), 15, 0.01)
		T.eq(R.ObjectiveKillTime(0, 20, {}), 0)
		T.eq(R.ObjectiveKillTime(4000, 20, {}), math.huge, "nobody hits")
	end
)

T.test("objective hold (game 279 t=2224): stay on the take when it ends before the wave takes a building", function()
	local R = rules()
	local hold, why = R.ObjectiveHold({ creeps = 10, heroes = 0, kill = 15, cost = 30 })
	T.eq(hold, true)
	T.eq(why, "hold")
	T.eq(
		select(2, R.ObjectiveHold({ creeps = 10, heroes = 1, kill = 15, cost = 30 })),
		"heroes",
		"an enemy hero with the wave"
	)
	T.eq(select(2, R.ObjectiveHold({ creeps = 10, heroes = 0, kill = nil, cost = 30 })), "unknown")
	T.eq(
		select(2, R.ObjectiveHold({ creeps = 10, heroes = 0, kill = R.OBJECTIVE_HOLD_MAX + 1, cost = math.huge })),
		"slow-take"
	)
	T.eq(
		(R.ObjectiveHold({ creeps = 10, heroes = 0, kill = 20, cost = math.huge })),
		true,
		"a wave that never takes it"
	)
	-- Inside the margin a fresh read pulls, a held one keeps holding until the kill time passes the cost.
	T.eq(select(2, R.ObjectiveHold({ creeps = 0, heroes = 0, kill = 5, cost = math.huge })), "no-wave", "no creep read")
	local close = { creeps = 10, heroes = 0, kill = 27, cost = 30 }
	T.eq(select(2, R.ObjectiveHold(close)), "wave-first")
	close.held = true
	T.eq((R.ObjectiveHold(close)), true)
	close.kill = 31
	T.eq(select(2, R.ObjectiveHold(close)), "wave-first")
	-- The Tormentor's pool reads full every second (its shield left is not readable): a held take keeps the finish time
	-- it was held with, so it is not dropped halfway while the wave's cost counts down.
	local function step(now, cost, last, hitters)
		local kill, finishAt = R.HoldKill(15, hitters or 4, now, last)
		local hold = R.ObjectiveHold({ creeps = 10, heroes = 0, kill = kill, cost = cost, held = last ~= nil })
		return hold, hold and { finishAt = finishAt, hitters = hitters or 4 } or nil, kill
	end
	local hold0, last0 = step(100, 30, nil)
	T.eq(hold0, true, "15 + 5 <= 30")
	T.eq(last0.finishAt, 115)
	local hold1, last1, kill1 = step(110, 20, last0)
	T.eq(hold1, true)
	T.eq(kill1, 5, "counts down from the stamp, not the fresh 15")
	local hold2, _, kill2 = step(116, 14, last1)
	T.eq(hold2, true, "a fresh 15 > 14 would have dropped it at 16 s")
	T.eq(kill2, 0)
	-- A hitter less, or long overdue: the fresh read again.
	T.eq(select(3, step(110, 20, last0, 3)), 15)
	T.eq(select(3, step(115 + R.OBJECTIVE_OVERDUE + 1, 20, last0)), 15)
	T.eq((R.HoldKill(nil, 4, 100, last0)), nil, "unknown stays unknown")
	-- The lone pick: a held objective's bot is left out even when nobody else can come within 20 s.
	local function ids(pool)
		local list = {}
		for _, entry in ipairs(pool) do
			list[#list + 1] = entry.id
		end
		return table.concat(list, ",")
	end
	local entries = {
		{ id = "magnataur", objective = true, objectiveKind = "tormentor", eta = 3 },
		{ id = "lina", eta = R.LONE_OBJECTIVE_ETA + 10 },
	}
	T.eq(ids((R.LoneObjectivePool(entries))), "magnataur,lina", "not held: as before")
	T.eq(ids((R.LoneObjectivePool(entries, { roshan = true }))), "magnataur,lina", "another objective held")
	local pool, skipped = R.LoneObjectivePool(entries, { tormentor = true })
	T.eq(ids(pool), "lina")
	T.eq(skipped, 1)
end)
