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
