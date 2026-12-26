-- bots/lib/systems/wave_watch_rules.lua (#333): which enemy wave a hero goes to, who goes, walk or TP, when the claim
-- ends, and the farm's lane-over-camp choice (any role after the laning stage, the wave nearest our base).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/wave_watch_rules")
end

T.test("Eta: distance past the tower range over the creep speed", function()
	local R = rules()
	T.near(R.Eta(700 + 3250, 325), 10, 0.001, "3250 past the range at 325")
	T.near(R.Eta(500, 325), 0, 0.001, "already in range")
	T.near(R.Eta(700 + 650, nil), 2, 0.001, "default speed")
end)

-- Game 099: Radiant mid T2 hit at t=1203 by `creeps=9 heroes=0`, nobody came until the tower was hit.
T.test("WaveThreat: a big lone wave near the tower with nobody on it", function()
	local R = rules()
	local ok, why = R.WaveThreat({ creeps = 9, own = 0, eta = 8, allies = 0, seen = 0 })
	T.eq(ok, true, "game 099 mid T2 wave")
	T.eq(why, nil, "no reason")
	T.eq(select(2, R.WaveThreat({ creeps = 3, own = 0, eta = 5 })), "small", "3 creeps")
	T.eq(R.WaveThreat({ creeps = 1, siege = true, own = 0, eta = 5 }), true, "a siege creep alone")
	T.eq(select(2, R.WaveThreat({ creeps = 5, own = 3, eta = 5 })), "held", "our wave fights it")
	T.eq(R.WaveThreat({ creeps = 6, own = 2, eta = 5 }), true, "our wave loses")
	T.eq(select(2, R.WaveThreat({ creeps = 6, own = 0, eta = 20 })), "far", "20s away")
	T.eq(select(2, R.WaveThreat({ creeps = 6, own = 0, eta = 5, allies = 1 })), "ally", "an ally is there")
	T.eq(select(2, R.WaveThreat({ creeps = 6, own = 0, eta = 5, seen = 1 })), "heroes", "an enemy hero seen there")
	T.eq(select(2, R.WaveThreat({ creeps = 6, own = 0, eta = 12, farSide = true })), "far-side", "past the river")
	T.eq(select(2, R.WaveThreat({ creeps = 6, own = 0, eta = 5, danger = "danger" })), "danger", "the farm skips it")
end)

T.test("Travel: walk, or TP when the walk is long and the TP is ready", function()
	local R = rules()
	local secs, how = R.Travel(3000, 300, true, 500)
	T.eq(how, "walk", "10s walk")
	T.near(secs, 10, 0.001, "walk seconds")
	secs, how = R.Travel(9000, 300, true, 600)
	T.eq(how, "tp", "30s walk with a TP")
	T.near(secs, R.TP_SECONDS + 2, 0.001, "TP plus the walk from the tower")
	T.eq(select(2, R.Travel(9000, 300, false, 600)), "walk", "no TP: walk")
	T.eq(select(2, R.Travel(9000, 300, true, 8000)), "walk", "the tower is as far as the bot: walk")
end)

T.test("PickClaimer: nearest farming core, else a free support", function()
	local R = rules()
	local i, kind = R.PickClaimer({
		{ core = true, farming = true, secs = 20 },
		{ core = false, free = true, secs = 5 },
		{ core = true, farming = true, secs = 12 },
		{ core = true, farming = false, secs = 3 },
	})
	T.eq(i, 3, "the nearer farming core, not the support or the busy core")
	T.eq(kind, "core", "a core")
	i, kind = R.PickClaimer({
		{ core = true, farming = false, secs = 3 },
		{ core = false, free = false, secs = 2 },
		{ core = false, free = true, secs = 9 },
	})
	T.eq(i, 3, "no farming core: the free support")
	T.eq(kind, "support", "a support")
	T.eq(R.PickClaimer({ { core = true, farming = false, secs = 1 } }), nil, "nobody")
	T.eq(R.PickClaimer({}), nil, "no candidates")
end)

-- Game 100: Death Prophet (t=797, eta=8, dist=12726) and Lina (t=916, eta=3, dist=12251) were picked with the TP on
-- cooldown and walked about 40s while the bottom T1 was hit.
T.test("PickClaimer: nobody who cannot arrive within the eta plus the slack (#333, game 100)", function()
	local R = rules()
	local walk = R.Travel(12726, 310, false, 800)
	T.ok(walk > 8 + R.ARRIVE_SLACK, "Death Prophet's walk: " .. walk)
	local i, why = R.PickClaimer({ { core = true, farming = true, secs = walk } }, 8)
	T.eq(i, nil, "not picked")
	T.eq(why, "nobody-in-time", "the skip says why")
	-- The far core is skipped, a nearer support in time takes it.
	local kind
	i, kind = R.PickClaimer({
		{ core = true, farming = true, secs = 40 },
		{ core = false, free = true, secs = 9 },
	}, 3)
	T.eq(i, 2, "the support in time")
	T.eq(kind, "support")
	T.eq(select(2, R.PickClaimer({ { core = true, farming = false, secs = 1 } }, 3)), "nobody", "no candidate role")
	T.eq(R.PickClaimer({ { core = true, farming = true, secs = 40 } }), 1, "no eta: no time limit")
end)

-- Live note 2026-12-24 (build e2219b5), t=1336: five Dire creeps and no hero at our top T1 (26%), the wave at the tower
-- (eta=0). Io farmed 16s away (a free support), Techies warded (not free). The eta limit (eta + 10) skipped it as
-- nobody-in-time, the defend mode cut the creep-only push (`cut-no-heroes`), and nobody came.
T.test("PickClaimer: a wave at the tower waits TOWER_WAIT for a free bot (#333, 2026-12-24 live t=1336)", function()
	local R = rules()
	local candidates = {
		{ core = false, free = false, secs = 14 }, -- Techies, warding
		{ core = false, free = true, secs = 16 }, -- Io, farming
	}
	T.eq(select(2, R.PickClaimer(candidates, 0)), "nobody-in-time", "the eta limit alone: the t=1336 skip")
	local wait = R.TowerWait(0, false, 0.26)
	T.eq(wait, R.TOWER_WAIT, "a 26% T1 with the wave at it")
	local i, kind, blocked, inTime = R.PickClaimer(candidates, 0, nil, wait)
	T.eq(i, 2, "Io")
	T.eq(kind, "support")
	T.eq(blocked, nil)
	T.eq(inTime, "tower", "in time by the tower's wait")
	T.eq(select(4, R.PickClaimer({ { core = false, free = true, secs = 6 } }, 0, nil, wait)), "eta", "a near bot")
	-- The old picks stay: a support in time beats a farming core that is late; with both late the core goes first.
	T.eq(
		R.PickClaimer(
			{ { core = true, farming = true, secs = 25 }, { core = false, free = true, secs = 8 } },
			0,
			nil,
			wait
		),
		2
	)
	i, kind = R.PickClaimer(
		{ { core = true, farming = true, secs = 25 }, { core = false, free = true, secs = 16 } },
		0,
		nil,
		wait
	)
	T.eq(i, 1, "both late: the core")
	T.eq(kind, "core")
	T.eq(select(2, R.PickClaimer({ { core = false, free = true, secs = 31 } }, 0, nil, wait)), "nobody-in-time", "31s")
	-- A bot with a team job keeps the eta limit: a Roshan gather bot, a support of the push group.
	T.eq(select(2, R.PickClaimer({ { core = false, gather = true, secs = 16 } }, 0, nil, wait)), "nobody-in-time")
	local push = { active = true, size = 5 }
	T.eq(select(2, R.PickClaimer({ { core = false, inPush = true, secs = 16 } }, 0, push, wait)), "nobody-in-time")
	i, kind = R.PickClaimer(
		{ { core = false, inPush = true, secs = 16 }, { core = false, free = true, secs = 20 } },
		0,
		push,
		wait
	)
	T.eq(i, 2, "the free support out of the push group goes")
	-- When the wait applies.
	T.eq(R.TowerWait(0, true, 0.1), nil, "a T1 at 10%: the eta limit")
	T.eq(R.TowerWait(0, false, 0.12), R.TOWER_WAIT, "12%: still waits")
	T.eq(R.TowerWait(5, false, 1), nil, "eta 5: walking in, the eta limit (game 100's cases)")
	T.eq(R.TowerWait(5, true, 0.5), R.TOWER_WAIT, "the tower lost HP this scan: the wave is at it")
	T.eq(R.TowerWait(nil, true, 0.5), nil, "no eta")
	T.ok(R.TowerWait(0, false, 0.26) > 0 + R.ARRIVE_SLACK, "longer than the eta limit")
end)

-- The tower's HP rate for the logs (towerSecs=): t=1324-1336 the T1 lost 0.40 -> 0.26 of 1800 HP, 21 a second, so the
-- estimate at t=1336 was 468 / 21 = 22s. The tower stood until t=1432 (it killed the wave), so it is only logged.
T.test("TowerRate: HP lost per second over the last RATE_WINDOW seconds (#333, 2026-12-24 live)", function()
	local R = rules()
	local samples = {}
	T.eq(R.TowerRate(samples, 720, 1324), nil, "one read: no rate")
	local rate
	for t = 1325, 1336 do
		rate = R.TowerRate(samples, 720 - 21 * (t - 1324), t)
	end
	T.near(rate, 21, 0.001, "21 HP a second")
	T.near(468 / rate, 22.3, 0.1, "the t=1336 estimate")
	T.ok(#samples <= R.RATE_WINDOW + 2, "old reads dropped: " .. #samples)
	T.near(1336 - samples[1].at, R.RATE_WINDOW, 0.001, "the window")
	T.eq(R.TowerRate({ { hp = 500, at = 10 } }, 600, 11), 0, "HP up: no loss")
end)

-- A refused TP at a wave at the tower (#333, 2026-12-24 live): Dire's top T1 at t=1370 (50%, eta=0) had 5 candidates;
-- Earthshaker's TP was refused (`wave-claim-skip why=fog`, a T1 with 2+ enemies missing) and the walkers-only list
-- left 1 (`why=nobody-in-time ... n=1`). With walkTp a bot 16s away whose TP is refused comes back as a 16s walker for
-- the tower's wait.
T.test("WalkersOnly: a refused TP bot walks in to a wave at the tower (#333, 2026-12-24 live)", function()
	local R = rules()
	local candidates = {
		{ core = false, free = true, how = "tp", secs = 6, walkSecs = 16 },
		{ core = false, free = false, how = "walk", secs = 14 },
	}
	T.eq(#R.WalkersOnly(candidates), 1, "no walkTp: the TP bot is left out")
	local walkers = R.WalkersOnly(candidates, true)
	T.eq(#walkers, 2, "walkTp: kept as a walker")
	T.eq(walkers[1].how, "walk")
	T.eq(walkers[1].secs, 16, "its walk seconds")
	T.eq(candidates[1].how, "tp", "the candidate itself is not changed")
	local i, kind, _, inTime = R.PickClaimer(walkers, 0, nil, R.TowerWait(0, false, 0.26))
	T.eq(i, 1, "Io walks")
	T.eq(kind, "support")
	T.eq(inTime, "tower")
	T.eq(#R.WalkersOnly({ { how = "tp", secs = 6 } }, true), 0, "no walk seconds: left out")
end)

T.test("Travel: a walk past the limit takes a ready TP even under WALK_TP (#333, game 100)", function()
	local R = rules()
	-- 15s walk (under WALK_TP), 3s eta: the TP (4s + 2s from the tower) arrives in time.
	local secs, how = R.Travel(4500, 300, true, 600, 3 + R.ARRIVE_SLACK)
	T.eq(how, "tp", "the TP")
	T.near(secs, R.TP_SECONDS + 2, 0.001, "TP seconds")
	T.eq(select(2, R.Travel(4500, 300, true, 600, 30)), "walk", "time enough: walk")
	T.eq(select(2, R.Travel(4500, 300, false, 600, 3)), "walk", "no TP: walk")
end)

-- Game 100 t=1564-1571: five Radiant bots gathered for Roshan (min=4) while the top T2 wave walked in.
T.test("RoshanSpare: one bot out of a gather that has not started the take (#333, game 100)", function()
	local R = rules()
	T.eq(R.RoshanSpare({ inRoshan = 5, grouped = 2, min = 4, atPit = false, hit = false }), true, "5 gathering, min 4")
	T.eq(R.RoshanSpare({ inRoshan = 4, grouped = 2, min = 4, atPit = false, hit = false }), false, "4 left: none spare")
	T.eq(R.RoshanSpare({ inRoshan = 5, grouped = 4, min = 4, atPit = false, hit = false }), false, "the group is in")
	T.eq(R.RoshanSpare({ inRoshan = 5, grouped = 2, min = 4, atPit = true, hit = false }), false, "this bot is in")
	T.eq(R.RoshanSpare({ inRoshan = 5, grouped = 0, min = 4, atPit = false, hit = true }), false, "Roshan is hit")
	-- PickClaimer takes a spare gather bot only when no farming core or free support arrives in time.
	local i, kind = R.PickClaimer({
		{ core = true, farming = false, gather = true, secs = 8 },
		{ core = false, free = true, secs = 30 },
	}, 5)
	T.eq(i, 1, "the gather bot")
	T.eq(kind, "gather")
	i, kind = R.PickClaimer({
		{ core = true, farming = false, gather = true, secs = 8 },
		{ core = false, free = true, secs = 12 },
	}, 5)
	T.eq(i, 2, "a free support in time first")
	T.eq(kind, "support")
end)

-- Game 101 t=1596-1613: Earth Spirit was spared from a 5-bot gather (min 4); the four left logged `drop
-- why=commit-fit tank-short(tank=20,half=32,...,n=4)` and the team held 20s.
T.test("RoshanSpare: nobody leaves when the others fail the take's fit (#333, game 101)", function()
	local R = rules()
	local g = { inRoshan = 5, grouped = 0, min = 4, atPit = false, hit = false }
	T.eq(R.RoshanSpare(g), true, "the count alone lets one go")
	g.fitWithout = false
	T.eq(R.RoshanSpare(g), false, "the four fail the fit: nobody leaves")
	g.fitWithout = true
	T.eq(R.RoshanSpare(g), true, "the four still fit")
	-- The fit itself (#87's RoshanRules.GroupFit), when this build has it: the game 101 numbers without Earth Spirit.
	local ok, RoshanRules = pcall(require, GetScriptDirectory() .. "/lib/systems/roshan_rules")
	if ok and type(RoshanRules) == "table" and RoshanRules.TankCovers ~= nil then
		T.eq(RoshanRules.TankCovers(20, 32), false, "tank=20 against half=32: short")
	end
end)

-- Game 101: t=773 radiant `tower-undefended lane=bot tier=1 creeps=5 heroes=0 why=cut-push-group:4` (all five in
-- push_tower_mid); t=1755 the bottom T1 at hp 0.10 with all five in push_tower_top. Lina t=965 (advantage push) and
-- Death Prophet t=1128 (in farm mode, 3s before the strength push) were taken out of the push for a top T1 wave.
T.test("PickClaimer: no core out of a team push, one support may go (#333, game 101)", function()
	local R = rules()
	local push = { active = true, size = 5 }
	-- t=965: Lina farming but raised into the advantage push (inPush); a far support outside the push is late.
	local i, kind = R.PickClaimer({
		{ core = true, farming = true, inPush = true, secs = 8 },
		{ core = false, free = true, inPush = false, secs = 9 },
	}, 3, push)
	T.eq(i, 2, "the support outside the push, not Lina")
	T.eq(kind, "support")
	-- No push: Lina, the farming core, as before.
	T.eq(
		R.PickClaimer({
			{ core = true, farming = true, inPush = true, secs = 8 },
			{ core = false, free = true, secs = 9 },
		}, 3, nil),
		1,
		"no team push: the farming core"
	)
	-- t=773: all five push mid; a support of the group goes, never a core.
	local five = {
		{ core = true, inPush = true, secs = 6 }, -- lina
		{ core = true, inPush = true, secs = 5 }, -- sniper
		{ core = false, inPush = true, secs = 9 }, -- dark willow
		{ core = true, inPush = true, secs = 4 }, -- death prophet
		{ core = false, inPush = true, secs = 7 }, -- earth spirit
	}
	i, kind = R.PickClaimer(five, 5, push)
	T.eq(i, 5, "the nearer support of the group")
	T.eq(kind, "push")
	-- A group of 3 cannot spare one.
	T.eq(select(2, R.PickClaimer(five, 5, { active = true, size = 3 })), "nobody", "3 pushing: nobody leaves")
	-- 4 pushing (t=773: 4 in the push group, Lina cut no-heroes): still one support.
	T.eq(select(2, R.PickClaimer(five, 5, { active = true, size = 4 })), "push", "4 pushing: one support goes")
	-- A support too far is not picked either.
	T.eq(select(2, R.PickClaimer({ { core = false, inPush = true, secs = 30 } }, 5, push)), "nobody-in-time")
	-- The spare leaves: its farm desire skips the push scaling and the push yields under it.
	T.ok(R.PUSH_SPARE_YIELD < R.PUSH_SPARE_DESIRE - 0.1, "the push yields under the claim")
	T.ok(string.find(T.read("bots/mode_farm_generic.lua"), "bot._pushSpareClaimAt = DotaTime()", 1, true) ~= nil)
	T.ok(string.find(T.read("bots/lib/systems/strength_push.lua"), "push-yield why=wave-claim", 1, true) ~= nil)
end)

T.test("BaseWindow: no push-group bot leaves a window at the enemy base for a wave (#333, game 103)", function()
	local R = rules()
	-- t=2109: dead3+Aegis window at the enemy T4 (the lane's T3 down: pushTier 4).
	T.eq(R.BaseWindow({ active = true, window = "adv:dead3", pushTier = 4 }), true, "window at the T4")
	T.eq(R.BaseWindow({ active = true, window = "adv:wipe", pushTier = 3 }), true, "window at a T3")
	T.eq(R.BaseWindow({ active = true, window = "adv:aegis", pushTier = 2, baseTarget = true }), true, "#87 target")
	T.eq(R.BaseWindow({ active = true, window = "adv:dead2", pushTier = 2 }), false, "window at a T2")
	T.eq(R.BaseWindow({ active = true, window = nil, pushTier = 4 }), false, "no window")
	T.eq(R.BaseWindow({ active = false, window = "aegis", pushTier = 4 }), false, "no team push")
	T.eq(R.BaseWindow(nil), false)
	-- The pick: Dark Willow (t=2109) and Earth Spirit (t=2330) were the push group's supports (kind=push, push=4).
	local four = {
		{ core = true, inPush = true, secs = 6 },
		{ core = false, inPush = true, secs = 3 }, -- dark willow, TP
		{ core = true, inPush = true, secs = 5 },
		{ core = false, inPush = true, secs = 4 }, -- earth spirit
	}
	local i, kind = R.PickClaimer(four, 2, { active = true, size = 4 })
	T.eq(kind, "push", "outside a base window a support still goes")
	T.eq(i, 2)
	local why, blocked
	i, why, blocked = R.PickClaimer(four, 2, { active = true, size = 4, base = true })
	T.eq(i, nil, "in the base window nobody of the group goes")
	T.eq(why, "base-window")
	T.eq(blocked, 2, "the support the push tier would have sent")
	-- A farming core outside the group may still take it.
	local withFarmer = { four[1], four[2], { core = true, farming = true, inPush = false, secs = 5 } }
	i, kind = R.PickClaimer(withFarmer, 2, { active = true, size = 4, base = true })
	T.eq(i, 3, "the core outside the push group")
	T.eq(kind, "core")
	-- A held claim from the group ends; one by a bot outside it, or at our own T3, stays.
	T.eq(R.BaseWindowDrops({ base = true, kind = "push", inGroup = false, towerTier = 2 }), true, "kind=push")
	T.eq(R.BaseWindowDrops({ base = true, kind = "core", inGroup = true, towerTier = 1 }), true, "joined the group")
	T.eq(R.BaseWindowDrops({ base = true, kind = "core", inGroup = false, towerTier = 2 }), false, "a farmer outside")
	T.eq(R.BaseWindowDrops({ base = true, kind = "push", inGroup = true, towerTier = 3 }), false, "our own T3")
	T.eq(R.BaseWindowDrops({ base = false, kind = "push", inGroup = true, towerTier = 2 }), false, "no base window")
end)

T.test("NearPushGroup: a bot standing with 2+ of the push group is in it (#333, game 101 t=2000)", function()
	local R = rules()
	local group = { { x = 5000, y = -4000 }, { x = 5400, y = -4200 }, { x = 9000, y = 0 } }
	T.eq(R.NearPushGroup(5200, -3900, group), true, "farming next to two pushers")
	T.eq(R.NearPushGroup(5200, -3900, { group[1] }), false, "next to one only")
	T.eq(R.NearPushGroup(-6000, 1800, group), false, "far away at the top T1")
	T.eq(R.NearPushGroup(0, 0, {}), false, "no group")
end)

T.test("PushDeepSkip: a healthy T1 keeps its wave while the team pushes a T3 or deeper (#333, game 101)", function()
	local R = rules()
	T.eq(R.PushDeepSkip(1, 0.9, 3), true, "T1 at 90%, push on a T3")
	T.eq(R.PushDeepSkip(1, 0.9, 4), true, "T1 at 90%, push on the base")
	T.eq(R.PushDeepSkip(1, 0.4, 3), false, "T1 under half: claim it")
	T.eq(R.PushDeepSkip(1, 0.9, 2), false, "push on a T2 (t=1755): claim it")
	T.eq(R.PushDeepSkip(2, 0.9, 3), false, "our T2: claim it")
	T.eq(R.PushDeepSkip(1, 0.9, nil), false, "no team push")
end)

T.test("ClaimEnd: cleared, ack, busy, heroes, late, timeout", function()
	local R = rules()
	local base = function(over)
		local s = {
			age = 5,
			acked = true,
			alive = true,
			onJob = true,
			busyFor = 0,
			atWave = 3000,
			creepsLeft = 4,
			towerAlive = true,
			visible = true,
			seen = 0,
		}
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	T.eq(R.ClaimEnd(base()), nil, "on the way")
	T.eq(R.ClaimEnd(base({ creepsLeft = 0 })), "cleared", "wave gone")
	T.eq(R.ClaimEnd(base({ creepsLeft = 0, visible = false })), nil, "out of vision: not gone, only unseen")
	T.eq(R.ClaimEnd(base({ creepsLeft = 0, visible = false, atWave = 800 })), "cleared", "claimer at the spot")
	T.eq(R.ClaimEnd(base({ alive = false })), "dead", "claimer died")
	T.eq(R.ClaimEnd(base({ towerAlive = false })), "tower-lost", "tower fell")
	T.eq(R.ClaimEnd(base({ acked = false, age = 1 })), nil, "not taken yet, still waiting")
	T.eq(R.ClaimEnd(base({ acked = false, age = 3 })), "no-ack", "never taken")
	T.eq(R.ClaimEnd(base({ acked = false, age = 1, creepsLeft = 0 })), nil, "not taken: no cleared yet")
	-- Game 101 item 2: a short other mode keeps the claim (10s, was 6s).
	T.eq(R.ClaimEnd(base({ onJob = false, busyFor = 7 })), nil, "7s in another mode: still its claim")
	T.eq(R.ClaimEnd(base({ onJob = false, busyFor = 11 })), "busy", "doing something else")
	T.eq(R.ClaimEnd(base({ onJob = false, busyFor = 11, atWave = 800 })), nil, "at the wave: still on it")
	T.eq(R.ClaimEnd(base({ seen = 1 })), "heroes", "enemy heroes came, claimer far")
	T.eq(R.ClaimEnd(base({ seen = 1, atWave = 500 })), nil, "enemy heroes came, claimer already there")
	T.eq(R.ClaimEnd(base({ age = 41, arrivedFor = 41 })), "timeout", "40s at the wave")
	T.eq(R.ClaimEnd(base({ age = 41 })), "late", "never got there, no travel limit given: 40s")
end)

-- Game 102: 5 claims timed out after 40s, every one with towerHit=0; Earth Spirit t=929 TP'd only at t=946, t=1625
-- walked 4236, Keeper of the Light t=696 walked 7459. The 40s now start on arrival; before that the travel limit runs.
T.test("ClaimEnd: the time limit starts on arrival, a travel limit before it (#333, game 102)", function()
	local R = rules()
	local function s(age, arrivedFor, travelLimit)
		return {
			age = age,
			arrivedFor = arrivedFor,
			travelLimit = travelLimit,
			acked = true,
			alive = true,
			onJob = true,
			busyFor = 0,
			atWave = arrivedFor ~= nil and 800 or 3000,
			creepsLeft = 4,
			towerAlive = true,
			visible = true,
			seen = 0,
		}
	end
	-- Keeper t=696: a 7459 walk at about 300 is 25s; the travel limit is 45s.
	local limit = R.TravelLimit(7459 / 300)
	T.near(limit, 7459 / 300 + R.TRAVEL_SLACK, 0.001)
	T.eq(R.ClaimEnd(s(40, nil, limit)), nil, "40s on the way, under the travel limit: goes on")
	T.eq(R.ClaimEnd(s(46, nil, limit)), "late", "past the travel limit without arriving")
	-- Arrived at 30s: 40s at the wave from there.
	T.eq(R.ClaimEnd(s(60, 30, limit)), nil, "30s at the wave")
	T.eq(R.ClaimEnd(s(71, 41, limit)), "timeout", "41s at the wave")
	-- An arrived claimer is not ended by the travel limit.
	T.eq(R.ClaimEnd(s(80, 10, 30)), nil, "past the travel limit but at the wave")
end)

-- Game 102: a support left the push for 8 waves; only the one at eta=0 (Spirit Breaker t=1084, top T2) cost the
-- tower HP (661). The 7 at eta 3-12 cost nothing, and the timeouts (t=929, 1173, 1355) never reached the tower.
T.test("PushPickWorth: a push support only for a wave that hurts the tower now (#333, game 102)", function()
	local R = rules()
	T.eq(R.PushPickWorth(0, false), true, "t=1084: at the tower")
	T.eq(R.PushPickWorth(2, false), true, "in range within 2s")
	T.eq(R.PushPickWorth(10, false), false, "t=929: 10s away, the tower not hit")
	T.eq(R.PushPickWorth(12, true), true, "the tower is being hit already")
	T.eq(R.PushPickWorth(nil, false), false, "no eta")
	local src = T.read("bots/lib/systems/wave_watch.lua")
	T.ok(string.find(src, '"push-no-hit"', 1, true) ~= nil, "the wave-skip reason")
end)

T.test("PreferLaneOverCamp: a real wave nobody farms, within reach", function()
	local R = rules()
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 3000, campDist = 1000 }), true, "near wave")
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 5500, campDist = 4500 }), true, "a bit farther than the camp")
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 5500, campDist = 1500 }), false, "far wave, camp close")
	T.eq(R.PreferLaneOverCamp({ creeps = 1, waveDist = 1000, campDist = 3000 }), false, "no real wave: jungle")
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 1000, allyOn = true }), false, "an ally farms it")
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 1000, finishing = true }), false, "finishing a camp")
	T.eq(R.PreferLaneOverCamp({ creeps = 4, waveDist = 5800 }), true, "no camp")
end)

-- #333, maintainer 2026-12-24 after game 243 ("radiant could have push lanes instead of jungling. pick lanes that are
-- closer to the base, that also help defending the lane"): Radiant's bots made 138 camp-pick choices after 60:00
-- against 15 lane-over-camp ones, and Techies (pos 4) and Io (pos 5) never ran the lane check.
T.test("LaneRoleOk: every role after the laning stage, only a core before (#333, 2026-12-24)", function()
	local R = rules()
	T.eq(R.LaneRoleOk(false, false), true, "a support after the laning stage")
	T.eq(R.LaneRoleOk(false, true), false, "a support in the laning stage")
	T.eq(R.LaneRoleOk(true, true), true, "a core in the laning stage")
	T.eq(R.LaneRoleOk(true, false), true, "a core after it")
	local src = T.read("bots/mode_farm_generic.lua")
	local _, gates = string.gsub(src, "Rules%.LaneRoleOk%(Fu%.IsCore%(bot%), Fu%.IsInLaningPhase%(%)%)", "")
	T.eq(gates, 2, "the lane pick and FarmMode.LaneOverCamp both use it")
end)

-- Depths from game 243's TP landings at Radiant towers: our bottom T1 about 10400 from our Ancient, our bottom T2 4900,
-- our top T1 6500, our top T2 3800.
T.test("BaseBonus, LaneReach, BaseSlack: more slack and reach nearer our Ancient (#333, 2026-12-24)", function()
	local R = rules()
	T.eq(R.BaseBonus(nil), 0, "no depth")
	T.eq(R.BaseBonus(10400), 0, "our bottom T1: none")
	T.eq(R.BaseBonus(R.BASE_FAR), 0, "at BASE_FAR")
	T.near(R.BaseBonus(7000), R.BASE_BONUS / 2, 0.001, "half way")
	T.eq(R.BaseBonus(4900), R.BASE_BONUS, "our bottom T2: all of it")
	T.eq(R.BaseBonus(1000), R.BASE_BONUS, "our T3: all of it")
	T.eq(R.LaneReach(nil), R.LANE_REACH, "no real wave: the old 6000")
	T.eq(R.LaneReach(4900), 9000, "a wave at our T2: 9000")
	T.eq(R.BaseSlack(10400, false, nil), R.LANE_SLACK, "an outer wave: the plain slack")
	T.eq(R.BaseSlack(4900, false, nil), 4500, "a wave at our T2: 4500")
	T.near(R.BaseSlack(7000, false, 0.5), (R.LANE_SLACK + R.BASE_BONUS / 2) * 0.5, 0.001, "Madstone shrink before T2")
	T.eq(R.BaseSlack(4900, true, 0), 4500, "no Madstone shrink on a deep wave")
	T.eq(R.BaseApplies(10400, false), false, "outer wave: the plain rule")
	T.eq(R.BaseApplies(10400, true), true, "an outer wave hitting our T1")
	T.eq(R.BaseApplies(nil, true), false, "no depth")
	T.eq(R.BaseApplies(6500, false), true, "our top T1's depth has a bonus")
end)

T.test("WaveDeep: past our T2, or hitting a tower (#333, 2026-12-24)", function()
	local R = rules()
	T.eq(select(2, R.WaveDeep(6500, 3800, true)), "tower", "in our top T1's range")
	T.eq(select(2, R.WaveDeep(3000, 3800, false)), "t2", "past our top T2")
	T.eq(R.WaveDeep(4500, 3800, false), false, "between our top T1 and T2")
	T.eq(select(2, R.WaveDeep(4900, nil, false)), "t2", "a T2 the scan never saw: BASE_NEAR")
	T.eq(R.WaveDeep(nil, 3800, false), false, "no depth")
end)

T.test("PreferBaseWave: a wave at our T2 beats a nearer camp, Madstone only before T2 (#333, 2026-12-24)", function()
	local R = rules()
	local b = { creeps = 5, waveDist = 6000, campDist = 2000, depth = 4900, deep = true }
	T.eq(R.PreferLaneOverCamp(b), false, "the plain rule keeps the camp")
	local take, slack = R.PreferBaseWave(b)
	T.eq(take, true, "a wave past our bottom T2 6000 away over a camp 2000 away")
	T.eq(slack, 4500, "with 4500 of slack")
	b.campDist = 1000
	T.eq(R.PreferBaseWave(b), false, "a camp 1000 away is on the way: it goes first")
	b.campDist = nil
	T.eq(R.PreferBaseWave(b), true, "no camp")
	T.eq(R.PreferBaseWave({ creeps = 5, waveDist = 3000, campDist = 500, depth = 4900 }), true, "within LANE_NEAR")
	T.eq(R.PreferBaseWave({ creeps = 1, waveDist = 3000, depth = 4900 }), false, "no real wave")
	T.eq(R.PreferBaseWave({ creeps = 5, waveDist = 3000, depth = 4900, allyOn = true }), false, "an ally farms it")
	T.eq(R.PreferBaseWave({ creeps = 5, waveDist = 3000, depth = 4900, finishing = true }), false, "finishing a camp")
	T.eq(R.PreferBaseWave({ creeps = 5, waveDist = 6000, campDist = 2000, depth = 10400 }), nil, "outer: plain rule")
	-- At our top T1's depth (6500): bonus 1875, slack 3375.
	local before = { creeps = 5, waveDist = 5800, campDist = 2500, depth = 6500, deep = false }
	T.eq(R.PreferBaseWave(before), true, "5800 <= 2500 + 3375")
	before.shrink = 0.5
	T.eq(R.PreferBaseWave(before), false, "the Madstone need halves it before our T2")
	before.deep = true
	T.eq(R.PreferBaseWave(before), true, "hitting our top T1: no shrink")
	-- An outer wave hitting our bottom T1: the plain slack, but no Madstone shrink.
	local outer = { creeps = 5, waveDist = 6000, campDist = 4600, depth = 10400, deep = true, shrink = 0 }
	T.eq(R.PreferBaseWave(outer), true, "6000 <= 4600 + 1500, shrink ignored")
end)

T.test("PickBaseWave: the wave nearest our base, the flip guard and the margin (#333, 2026-12-24)", function()
	local R = rules()
	local waves = {
		{ lane = 2, dist = 2000, depth = 5500, inReach = true }, -- at our mid T1, near the bot
		{ lane = 3, dist = 5000, depth = 4900, inReach = true }, -- at our bottom T2
		{ lane = 1, dist = 4000, depth = 3000, inReach = false }, -- past our top T2, out of reach
	}
	local lane, nearest, why = R.PickBaseWave(waves, nil)
	T.eq(lane, 3, "the bottom wave, nearer our Ancient")
	T.eq(nearest, 2, "over the mid wave nearer the bot")
	T.eq(why, "nearest-base", "why")
	waves[2].depth = 5200
	lane, nearest, why = R.PickBaseWave(waves, nil)
	T.eq(lane, 2, "only 300 deeper: the nearer wave keeps it")
	T.eq(why, "nearest", "within DEPTH_MARGIN")
	waves[2].depth = 4900
	T.eq(select(3, R.PickBaseWave(waves, 2)), "held", "the flip guard keeps a fresh choice")
	T.eq(R.PickBaseWave(waves, 1), 3, "a held lane out of reach is not kept")
	T.eq(R.PickBaseWave({ { lane = 1, dist = 100, depth = 100, inReach = false } }, nil), nil, "nothing in reach")
	T.eq(R.PickBaseWave({}, nil), nil, "no waves")
	T.eq(
		R.PickBaseWave({ { lane = 1, dist = 900, inReach = true }, { lane = 2, dist = 500, inReach = true } }),
		2,
		"no depth: nearest"
	)
end)

-- bots/lib/systems/wave_watch.lua under the stub: the depth of a lane wave from the team's scan of our Ancient and
-- towers, and the team's note of who took a lane's wave. The stub's Radiant Ancient stands at -5500,-5000.
T.test("WaveWatch.BaseDepth and the lane note (stub, #333, 2026-12-24)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 3600 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = TEAM_RADIANT,
		loc = Vector(-1600, -1800, 0),
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_MID_2] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_mid",
		team = TEAM_RADIANT,
		loc = Vector(-3500, -3250, 0),
		maxHp = 2500,
		hero = false,
	})
	T.eq(WaveWatch.BaseDepth(Vector(-2500, -2500, 0), LANE_MID), nil, "no scan yet")
	WaveWatch.Update()
	local depth, deep = WaveWatch.BaseDepth(Vector(-2500, -2500, 0), LANE_MID)
	T.near(depth, math.sqrt(3000 * 3000 + 2500 * 2500), 1, "the distance to our Ancient")
	T.eq(deep, false, "between our mid T1 and T2")
	T.eq(select(3, WaveWatch.BaseDepth(Vector(-4000, -3800, 0), LANE_MID)), "t2", "past our mid T2")
	T.eq(select(3, WaveWatch.BaseDepth(Vector(-1800, -1500, 0), LANE_MID)), "tower", "in our mid T1's range")
	T.eq(select(3, WaveWatch.BaseDepth(Vector(-4000, -3800, 0), 0)), "t2", "lane 0: the lane of the nearest tower")
	-- The T1 falls: its spot is kept, and a wave there no longer hits a tower.
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = nil
	T.stub.time = T.stub.time + 1.1
	WaveWatch.Update()
	T.eq(select(2, WaveWatch.BaseDepth(Vector(-1800, -1500, 0), LANE_MID)), false, "a fallen T1 is not hit")
	local state = WaveWatch.byTeam[GetTeam()]
	T.eq(state.towers[LANE_MID][1].alive, false, "the fallen T1's spot is kept")
	local me, other = T.stub.teams[TEAM_RADIANT][1], T.stub.teams[TEAM_RADIANT][2]
	-- Farm's desire runs in every mode: a bot that pushes must not hold the lane.
	other.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_BOT
	end
	WaveWatch.NoteLaneFarm(other, LANE_BOT)
	T.eq(WaveWatch.LaneFarmBy(LANE_BOT, me), nil, "a bot in another mode writes no note")
	other.GetActiveMode = function()
		return BOT_MODE_FARM
	end
	WaveWatch.NoteLaneFarm(other, LANE_BOT)
	T.eq(WaveWatch.LaneFarmBy(LANE_BOT, me), other:GetUnitName(), "another bot took the bottom wave")
	WaveWatch.NoteLaneFarm(other, 0)
	T.eq(WaveWatch.LaneFarmBy(0, me), nil, "no note for the wave next to the bot (lane 0)")
	T.eq(WaveWatch.LaneFarmBy(LANE_BOT, other), nil, "not for the bot that took it")
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, me), nil, "another lane")
	T.stub.time = T.stub.time + WaveWatch.Rules.LANE_GOING + 0.1
	T.eq(WaveWatch.LaneFarmBy(LANE_BOT, me), nil, "the note expired")
end)

-- bots/lib/systems/wave_watch.lua under the stub: 5 Dire creeps at the mid lane front (0,0 in the stub) walk to our mid
-- T1, no hero of either team near. With our five 5600+ away (19s+ for a 5s eta) nobody is sent (#333, game 100:
-- wave-skip why=nobody-in-time). Once they are 3500-4000 away, a free support is picked (no core is in farm mode),
-- takes the claim, and the claim ends cleared when the creeps are gone.
T.test("WaveWatch: claim, take and clear a lone wave (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 1200 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = TEAM_RADIANT,
		loc = Vector(-1500, -1500, 0),
		maxHp = 1800,
		hero = false,
	})
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-4000 - 100 * i, -4000, 0)
		unit.assignedRole = i -- slot = position: 1-3 cores, 4-5 supports
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local creeps = {}
	for i = 1, 5 do
		creeps[i] =
			T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(50 * i, 0, 0) })
	end
	local stubList = GetUnitList
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local ok, err = pcall(function()
		local function printedWith(text)
			for _, line in ipairs(T.stub.printed) do
				if string.find(line, text, 1, true) then
					return line
				end
			end
			return nil
		end
		WaveWatch.Update()
		T.eq(printedWith("wave-watch-error"), nil, "no error: " .. tostring(printedWith("wave-watch-error")))
		local state = WaveWatch.byTeam[GetTeam()]
		T.eq(state.claims[LANE_MID], nil, "too far: nobody claims it")
		T.ok(printedWith("wave-skip lane=mid tier=1 eta=5 why=nobody-in-time") ~= nil, "nobody-in-time printed")
		for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
			unit._loc = Vector(-2500 - 100 * i, -2500, 0)
		end
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		local claim = state.claims[LANE_MID]
		T.ok(claim ~= nil, "mid wave claimed; printed: " .. table.concat(T.stub.printed, " | "))
		T.eq(claim.kind, "support", "no core farms: a support goes")
		T.eq(claim.how, "walk", "a short walk")
		T.eq(WaveWatch.ClaimFor(claim.unit), claim, "the picked bot takes it")
		T.ok(printedWith("wave-claim lane=mid tier=1") ~= nil, "wave-claim printed")
		-- #333, game 120: the TP read on the line; -1 for a walk claim.
		T.ok(
			string.find(printedWith("wave-claim lane=mid tier=1"), "tpDanger=-1 tpMissing=-1", 1, true),
			"walk: no TP read"
		)
		creeps = {}
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.eq(state.claims[LANE_MID], nil, "claim ended")
		T.ok(printedWith("wave-result lane=mid tier=1 cleared=yes towerHit=0") ~= nil, "cleared, tower not hit")
	end)
	GetUnitList = stubList
	if not ok then
		error(err, 0)
	end
end)

-- Live note 2026-12-24, t=1336 (#333): the wave already at our tower (eta=0) and our five about 20s away. A T1 at 9%
-- keeps the eta limit (nobody-in-time); at 26% a free support is picked under Rules.TowerWait and the lines say so.
T.test("WaveWatch: a wave at the tower is claimed by a bot 20s away (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 1336 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = TEAM_RADIANT,
		loc = Vector(-400, -300, 0),
		hp = 162,
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = tower
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-4000 - 100 * i, -4000, 0)
		unit.assignedRole = i
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local creeps = {}
	for i = 1, 5 do
		creeps[i] =
			T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(50 * i, 0, 0) })
	end
	local stubList = GetUnitList
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local ok, err = pcall(function()
		local function printedWith(text)
			for _, line in ipairs(T.stub.printed) do
				if string.find(line, text, 1, true) then
					return line
				end
			end
			return nil
		end
		WaveWatch.Update()
		T.eq(printedWith("wave-watch-error"), nil, "no error: " .. tostring(printedWith("wave-watch-error")))
		local state = WaveWatch.byTeam[GetTeam()]
		T.eq(state.claims[LANE_MID], nil, "a T1 at 9%: nobody")
		local skip = printedWith("wave-skip lane=mid tier=1 eta=0 why=nobody-in-time")
		T.ok(skip ~= nil, "skip printed: " .. table.concat(T.stub.printed, " | "))
		T.ok(string.find(skip, "towerHp=0.09", 1, true) and string.find(skip, "wait=-1", 1, true), skip)
		tower._hp = 468
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		local claim = state.claims[LANE_MID]
		T.ok(claim ~= nil, "a 26% T1: claimed; printed: " .. table.concat(T.stub.printed, " | "))
		T.eq(claim.kind, "support")
		T.eq(claim.how, "walk")
		T.eq(claim.inTime, "tower")
		T.ok(
			claim.secs > WaveWatch.Rules.ARRIVE_SLACK and claim.secs <= WaveWatch.Rules.TOWER_WAIT,
			tostring(claim.secs)
		)
		T.eq(WaveWatch.ClaimFor(claim.unit), claim)
		local line = printedWith("wave-claim lane=mid tier=1")
		T.ok(line ~= nil and string.find(line, "inTime=tower limit=30 secs=", 1, true), tostring(line))
		creeps = {}
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.ok(printedWith("wave-result lane=mid tier=1 cleared=yes") ~= nil, "cleared")
		T.ok(string.find(printedWith("wave-result lane=mid tier=1"), "inTime=tower", 1, true), "the result says so")
	end)
	GetUnitList = stubList
	if not ok then
		error(err, 0)
	end
end)

-- #333, game 103: the base-window wiring in WaveWatch.Update (the window read, the pick skip, the held claim's end).
T.test("WaveWatch: a base window keeps the push group's support, and ends a claim it held (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 1900 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	-- Our mid T1 is down and the wave walks to the T2, as in game 103 (a healthy T1 keeps its own wave in a deep push,
	-- Rules.PushDeepSkip).
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = nil
	T.stub.towers[TEAM_RADIANT][TOWER_MID_2] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_mid",
		team = TEAM_RADIANT,
		loc = Vector(-500, -500, 0),
		maxHp = 1800,
		hero = false,
	})
	-- All five push mid (the enemy mid towers are gone in the stub: the push is at the base, pushTier 4). They stand
	-- 2300-2700 from the wave: outside the ally radius, a walk inside the eta plus the slack.
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-1700 - 100 * i, -1300, 0)
		unit.assignedRole = i
		unit.GetActiveMode = function()
			return BOT_MODE_PUSH_TOWER_MID
		end
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local creeps = {}
	for i = 1, 5 do
		creeps[i] =
			T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(50 * i, 0, 0) })
	end
	-- #87's window, as Push.AdvantageWindow answers it: why, seconds left, dead enemies, target is a T4 or the Ancient.
	local pushKey = GetScriptDirectory() .. "/lib/systems/push"
	local window = nil
	package.loaded[pushKey] = {
		AdvantageWindow = function()
			if window == nil then
				return nil
			end
			return window, 20, 3, true
		end,
	}
	local stubList = GetUnitList
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local ok, err = pcall(function()
		local function printedWith(text)
			for _, line in ipairs(T.stub.printed) do
				if string.find(line, text, 1, true) then
					return line
				end
			end
			return nil
		end
		window = "dead3"
		WaveWatch.Update()
		T.eq(printedWith("wave-watch-error"), nil, "no error: " .. tostring(printedWith("wave-watch-error")))
		local state = WaveWatch.byTeam[GetTeam()]
		T.eq(state.claims[LANE_MID], nil, "in the window nobody of the group goes")
		local line = printedWith("wave-claim-skip why=base-window")
		T.ok(line ~= nil, "skip printed: " .. table.concat(T.stub.printed, " | "))
		T.ok(string.find(line, "held=0", 1, true) and string.find(line, "window=adv:dead3", 1, true), line)
		-- The window ends: a support of the group takes the wave (kind=push).
		window = nil
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		local claim = state.claims[LANE_MID]
		T.ok(claim ~= nil, "claimed without the window: " .. table.concat(T.stub.printed, " | "))
		T.eq(claim.kind, "push")
		-- A new window: the claim ends.
		window = "aegis"
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.eq(state.claims[LANE_MID], nil, "the held claim ended")
		T.ok(printedWith("held=1") ~= nil, "held=1 printed")
	end)
	GetUnitList = stubList
	package.loaded[pushKey] = nil
	if not ok then
		error(err, 0)
	end
end)

-- #333, game 120: a TP claim reads the danger at its target first (Techies t=819 to our bottom T1 with four Dire in
-- the fog, dead t=834; Dazzle t=1355 to his top T2, dead t=1381 to three: `danger=4 missing=2`).
T.test("TpClaimCheck: no lone TP into missing or nearby enemies (#333, game 120)", function()
	local R = rules()
	T.eq(R.RiverSide(1, false), true, "a T1 stands at the river")
	T.eq(R.RiverSide(2, false), false, "a T2 is inside our half")
	T.eq(R.RiverSide(2, true), true, "a wave past the river")
	local ok, why = R.TpClaimCheck({ missing = 4, riverSide = true, danger = 0, strength = 1 })
	T.eq(ok, false, "t=819: four missing, our T1")
	T.eq(why, "fog")
	T.eq(R.TpClaimCheck({ missing = 4, riverSide = false, danger = 0, strength = 1 }), true, "a T2 with nobody near")
	ok, why = R.TpClaimCheck({ missing = 2, riverSide = false, danger = 4, strength = 1 })
	T.eq(ok, false, "t=1355: four could reach the T2")
	T.eq(why, "danger")
	T.eq(select(2, R.TpClaimCheck({ missing = 0, riverSide = false, danger = 1, strength = 1 })), "danger", "one")
	T.eq(R.TpClaimCheck({ missing = 0, riverSide = false, danger = 1, strength = 2 }), true, "an ally is there too")
	T.eq(R.TpClaimCheck({ missing = 1, riverSide = true, danger = 0, strength = 1 }), true, "one missing only")
	T.eq(R.TpClaimCheck({ missing = 5, riverSide = true, danger = 5, strictness = 0 }), true, "danger map off")
	local walkers = R.WalkersOnly({ { how = "tp", secs = 6 }, { how = "walk", secs = 9 }, { secs = 4 } })
	T.eq(#walkers, 2, "the TP candidate is left out")
	T.eq(walkers[1].secs, 9)
	local src = T.read("bots/lib/systems/wave_watch.lua")
	T.ok(string.find(src, "Rules.WalkersOnly(candidates, towerWait ~= nil)", 1, true) ~= nil, "the pick refuses a TP")
	T.ok(string.find(T.read("bots/mode_farm_generic.lua"), "FarmMode.WaveWatch.TpStillSafe(bot, waveClaim)", 1, true))
end)

T.test("WaveWatch.TpStillSafe: a held TP claim ends when enemies could reach its tower (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_dazzle", time = 1355 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_top",
		team = TEAM_RADIANT,
		loc = Vector(-6000, -900, 0),
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_TOP_2] = tower
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(2000 + 100 * i, -2000, 0)
	end
	-- The enemies far away first: the TP goes.
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local bot = T.stub.teams[TEAM_RADIANT][1]
	local function newClaim()
		return {
			lane = LANE_TOP,
			tier = 2,
			tower = tower,
			towerHp = 1800,
			loc = Vector(-6000, 1000, 0),
			unit = bot,
			unitName = bot:GetUnitName(),
			byName = "dazzle",
			kind = "support",
			how = "tp",
			secs = 8,
			tpTo = tower:GetLocation(),
			at = DotaTime(),
			acked = true,
		}
	end
	local state = { claims = {}, skip = {}, skipLogAt = {}, enemyCreeps = {}, at = DotaTime() }
	WaveWatch.byTeam[GetTeam()] = state
	local claim = newClaim()
	state.claims[LANE_TOP] = claim
	T.eq(WaveWatch.TpStillSafe(bot, claim), true, "nobody near: the TP goes")
	T.eq(state.claims[LANE_TOP], claim, "the claim stays")
	-- Three Dire walk up next to the tower (seen now): the claim ends at the cast.
	for i = 1, 3 do
		T.stub.teams[TEAM_DIRE][i]._loc = Vector(-5600 + 100 * i, -400, 0)
	end
	T.stub.time = T.stub.time + 1
	T.eq(WaveWatch.TpStillSafe(bot, claim), false, "three could reach the tower")
	T.eq(state.claims[LANE_TOP], nil, "the claim ended")
	local skipLine, resultLine = nil, nil
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "wave-claim-skip why=danger", 1, true) then
			skipLine = line
		elseif string.find(line, "wave-result", 1, true) then
			resultLine = line
		end
	end
	T.ok(skipLine ~= nil and string.find(skipLine, "at=cast", 1, true), "skip printed: " .. tostring(skipLine))
	T.ok(string.find(skipLine, "danger=3", 1, true) ~= nil, skipLine)
	T.ok(resultLine ~= nil and string.find(resultLine, "why=danger", 1, true), "result: " .. tostring(resultLine))
	T.ok(state.skip[LANE_TOP][bot:GetUnitName()] ~= nil, "not picked for that lane again at once")
end)

-- #333, 2026-12-24 live (build 36f2112) t=1870: Techies' TP to our bottom T1 was refused with `why=fog missing=4
-- riverSide=true danger=1 dangerTower=1 dangerWave=1 strength=1`. Who was missing and since when, from Radiant's `[SHy-FOGCAST] lastSeen=` ages in that log: Windrunner seen t=1824 at -6524,2292 (`lastSeen=0.5`),
-- Earthshaker t=1824 (`lastSeen=63.4` at t=1887) and Shadow Demon t=1823 (`lastSeen=85.1` at t=1908), all in our top
-- lane; Death Prophet t=1852 (`lastSeen=51.5` at t=1903) in the Dire bottom lane, at 6114,-1669 by her own
-- [SHy-STUCK] line at t=1851. Keeper of the Light was seen at t=1867 (`lastSeen=33.4` at t=1900: its TP channel).
-- The ES and SD spots and the wave spot are SYNTHETIC (next to Windrunner's; 1700 up the lane from the tower). The TP
-- spot is our bottom T1 (the t=346 TP to it landed at 4908,-6167).
local FOG_T1 = { x = 4908, y = -6167 }
local FOG_WAVE = { x = 6400, y = -5600 }
local function fogEnemies(topUnseen, dpUnseen)
	return {
		{ x = -6524, y = 2292, unseen = topUnseen, speed = 300 }, -- Windrunner
		{ x = -6404, y = 2377, unseen = topUnseen, speed = 300 }, -- Earthshaker
		{ x = -6300, y = 2100, unseen = topUnseen + 1, speed = 300 }, -- Shadow Demon
		{ x = 6114, y = -1669, unseen = dpUnseen, speed = 300 }, -- Death Prophet
		{ x = -3079, y = 1088, unseen = 3.4, speed = 300 }, -- Keeper of the Light (seen)
	}
end

T.test(
	"MissingNear: t=1870 as it was: every missing enemy could reach our bottom T1 (#333, 2026-12-24 live)",
	function()
		local R = rules()
		local points = { FOG_T1, FOG_WAVE }
		-- The real ages: the top three unseen ~46s (FOG_ANYWHERE), Death Prophet 18.5s and ~4660 from the tower.
		local enemies = fogEnemies(46, 18.5)
		T.eq(R.MissingNear(enemies, points), 4, "all four missing count")
		local ok, why = R.TpClaimCheck({ missing = 4, missingNear = 4, riverSide = true, danger = 1, strength = 1 })
		T.eq(ok, false, "the TP is still refused")
		T.eq(why, "fog")
		T.eq(R.TpFogPass({ missing = 4, missingNear = 4, riverSide = true, danger = 1, strength = 1 }), false)
		-- Below FOG_ANYWHERE (20s) the walk decides: Windrunner's spot is 14,222 from the tower, and 350 x (19 + 8) =
		-- 9450 does not reach it. From 20s she counts anywhere (maintainer: "the hero could have changed lane").
		T.eq(R.FOG_ANYWHERE, 20)
		T.eq(R.MissingNear({ { x = -6524, y = 2292, unseen = 19, speed = 300 } }, points), 0, "19s: too far to walk")
		T.eq(R.MissingNear({ { x = -6524, y = 2292, unseen = 20, speed = 300 } }, points), 1, "20s: anywhere")
		T.eq(R.MissingNear({ { x = -6524, y = 2292, unseen = 40, speed = 300 } }, {}), 1, "40s: anywhere")
	end
)

T.test("MissingNear: the missing far from the TP target don't refuse it (#333, 2026-12-24 live)", function()
	local R = rules()
	local points = { FOG_T1, FOG_WAVE }
	-- SYNTHETIC ages: four missing, all last seen in our top lane 12-15s ago. The TP to our bottom T1 passes the fog rule.
	local top = fogEnemies(15, 2)
	top[4] = { x = -5800, y = 3000, unseen = 12, speed = 300 }
	T.eq(R.MissingNear(top, points), 0, "nobody near")
	local read = { missing = 4, missingNear = 0, riverSide = true, danger = 0, strength = 1 }
	T.eq(R.TpClaimCheck(read), true, "the TP goes")
	T.eq(R.TpFogPass(read), true, "and the log says the near count let it through")
	-- The old read (no near count) refuses it.
	T.eq(select(2, R.TpClaimCheck({ missing = 4, riverSide = true, danger = 0, strength = 1 })), "fog")
	-- The top three 15s (SYNTHETIC) with Death Prophet as she was (18.5s, ~4660 from the tower): one near, the fog
	-- rule passes, and the danger read (she could reach the tower) refuses a lone TP. With an ally there it goes.
	local withDp = fogEnemies(15, 18.5)
	T.eq(R.MissingNear(withDp, points), 1, "only Death Prophet")
	read = { missing = 4, missingNear = 1, riverSide = true, danger = 1, strength = 1 }
	T.eq(select(2, R.TpClaimCheck(read)), "danger", "Death Prophet 15s away")
	T.eq(R.TpFogPass(read), false, "no fog-pass line for a refused TP")
	read.strength = 2
	T.eq(R.TpClaimCheck(read), true, "an ally at the tower")
	T.eq(R.TpFogPass(read), true)
end)

T.test("MissingNear: two missing last seen near the TP target still refuse it (#333, 2026-12-24 live)", function()
	local R = rules()
	local points = { FOG_T1, FOG_WAVE }
	local enemies = {
		{ x = 6300, y = -1841, unseen = 12, speed = 300 }, -- at the Dire bottom T1, ~4540 from ours
		{ x = 6200, y = -2400, unseen = 14, speed = 300 },
		{ x = -6524, y = 2292, unseen = 15, speed = 300 }, -- top
		{ x = -6404, y = 2377, unseen = 15, speed = 300 },
	}
	T.eq(R.MissingNear(enemies, points), 2)
	local ok, why = R.TpClaimCheck({ missing = 4, missingNear = 2, riverSide = true, danger = 0, strength = 1 })
	T.eq(ok, false)
	T.eq(why, "fog")
	T.eq(R.TpClaimCheck({ missing = 4, missingNear = 2, riverSide = false, danger = 0, strength = 1 }), true, "a T2")
	T.eq(R.TpFogPass({ missing = 4, missingNear = 0, riverSide = true, strictness = 0 }), false, "danger map off")
	-- Edges: seen within FOG_UNSEEN is the danger read's job; a never-seen enemy reads at its fountain, unseen since
	-- the horn; an enemy last seen moving faster walks farther; the wave spot counts as well as the tower.
	T.eq(R.MissingNear({ { x = 5000, y = -6000, unseen = 9, speed = 300 } }, points), 0, "seen 9s ago")
	T.eq(R.MissingNear({ { x = 7023, y = 6450, unseen = 600, speed = 300 } }, points), 1, "never seen")
	local north = { x = 4908, y = 3833, unseen = 15, speed = 300 } -- 10,000 north of the tower
	T.eq(R.MissingNear({ north }, { FOG_T1 }), 0, "350 x 23 = 8050")
	north.speed = 550
	T.eq(R.MissingNear({ north }, { FOG_T1 }), 1, "550 x 23 = 12,650")
	local byWave = { x = 6400, y = 3000, unseen = 17, speed = 300 } -- 8600 from the wave, 9288 from the tower
	T.eq(R.MissingNear({ byWave }, { FOG_T1 }), 0, "the tower alone")
	T.eq(R.MissingNear({ byWave }, points), 1, "the wave too")
	local DangerRules = require(GetScriptDirectory() .. "/lib/systems/danger_map_rules")
	T.eq(R.FOG_UNSEEN, DangerRules.MISSING_AFTER, "missing means the same as DangerMap.Missing")
	-- The split defence asks the same rule with the same read.
	local split = T.read("bots/lib/systems/defend_split.lua")
	T.ok(string.find(split, "missingNear = WaveRules.MissingNear(DangerMap.Enemies(team), { loc })", 1, true))
	T.ok(string.find(split, "WaveRules.TpClaimCheck(read)", 1, true))
	local watch = T.read("bots/lib/systems/wave_watch.lua")
	T.ok(string.find(watch, "missingNear = Rules.MissingNear(DangerMap.Enemies(), { towerLoc, waveLoc })", 1, true))
end)

T.test("WaveWatch.TpStillSafe: missing enemies far away let the TP go, with tp-fog-pass (stub, #333)", function()
	T.stub.reset({ hero = "npc_dota_hero_techies", time = 1870 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = {}
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = TEAM_RADIANT,
		loc = Vector(FOG_T1.x, FOG_T1.y, 0),
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = tower
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-6000 + 100 * i, 5000, 0) -- our team pushes top
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(-6500 + 100 * i, 2300, 0) -- last seen in our top lane
	end
	local stubSeen = GetHeroLastSeenInfo
	GetHeroLastSeenInfo = function(pid)
		local info = stubSeen(pid)
		info[1].time_since_seen = 15 -- missing (10s+), below FOG_ANYWHERE (20s): the walk decides
		return info
	end
	local ok, err = pcall(function()
		local function printedWith(text)
			local found = nil
			for _, line in ipairs(T.stub.printed) do
				if string.find(line, text, 1, true) then
					found = line
				end
			end
			return found
		end
		local bot = T.stub.teams[TEAM_RADIANT][1]
		local claim = {
			lane = LANE_BOT,
			tier = 1,
			tower = tower,
			towerHp = 1800,
			loc = Vector(FOG_WAVE.x, FOG_WAVE.y, 0),
			unit = bot,
			unitName = bot:GetUnitName(),
			byName = "techies",
			kind = "push",
			how = "tp",
			secs = 9,
			tpTo = tower:GetLocation(),
			at = DotaTime(),
			acked = true,
		}
		local state = { claims = { [LANE_BOT] = claim }, skip = {}, skipLogAt = {}, enemyCreeps = {}, at = DotaTime() }
		WaveWatch.byTeam[GetTeam()] = state
		T.eq(WaveWatch.TpStillSafe(bot, claim), true, "five missing, all far: the TP goes")
		local pass = printedWith("tp-fog-pass")
		T.ok(pass ~= nil and string.find(pass, "lane=bot tier=1 missing=5 missingNear=0", 1, true), tostring(pass))
		local lines = #T.stub.printed
		T.stub.time = T.stub.time + 1
		T.eq(WaveWatch.TpStillSafe(bot, claim), true)
		T.eq(#T.stub.printed, lines, "once per 10s per bot")
		-- Two of them were last seen at the Dire bottom T1 instead: the fog rule refuses, missingNear on the line.
		T.stub.teams[TEAM_DIRE][1]._loc = Vector(6300, -1841, 0)
		T.stub.teams[TEAM_DIRE][2]._loc = Vector(6200, -2400, 0)
		T.stub.time = T.stub.time + 1
		T.eq(WaveWatch.TpStillSafe(bot, claim), false, "two missing near our bottom T1")
		local skip = printedWith("wave-claim-skip why=fog")
		T.ok(skip ~= nil and string.find(skip, "missing=5 missingNear=2", 1, true), tostring(skip))
		T.eq(state.claims[LANE_BOT], nil, "the claim ended")
	end)
	GetHeroLastSeenInfo = stubSeen
	if not ok then
		error(err, 0)
	end
end)

-- Game 245, t=2292 and t=2381 (#333): Puck (3414 / 4680 away) and Primal Beast (1604 / 1832 away) printed the same lane
-- pick in one second. Both were in the top push, not farming.
T.test("LaneNoteHolds: the nearer of two bots that pick a lane wave together keeps it (#333, game 245)", function()
	local R = rules()
	local puck = { name = "puck", dist = 3414, farming = false, at = 2292, since = 2292 }
	local beast = { name = "beast", dist = 1604, farming = false, at = 2292, since = 2292 }
	T.eq(R.LaneNoteHolds(nil, puck, 2292), false, "no note")
	T.eq(R.LaneNoteHolds(puck, puck, 2292), false, "its own note")
	T.eq(R.LaneNoteHolds(beast, puck, 2292), true, "the nearer one keeps it")
	T.eq(R.LaneNoteHolds(puck, beast, 2292), false, "the nearer one takes it over")
	T.eq(R.LaneNoteHolds(beast, { name = "x", dist = 1604, farming = false }, 2292), true, "a tie: the holder")
	T.eq(R.LaneNoteHolds(beast, { name = "x", farming = false }, 2292), true, "no distance: the farthest")
	-- After LANE_CONTEST the holder keeps it: no change of hands while it walks.
	puck.at = 2294
	T.eq(R.LaneNoteHolds(puck, beast, 2294), true, "taken 2s ago")
	T.eq(R.LaneNoteHolds(puck, beast, 2294 + R.LANE_GOING + 0.1), false, "not renewed: expired")
	-- A pick from another mode never holds a farming bot, and a farming bot's always holds the others.
	local farmer = { name = "farmer", dist = 5000, farming = true, at = 2292, since = 2292 }
	T.eq(R.LaneNoteHolds(beast, farmer, 2292), false)
	T.eq(R.LaneNoteHolds(farmer, beast, 2292), true)
	-- A wave claim's note.
	local claimer = { name = "claimer", dist = 9000, farming = true, claim = true, at = 2292, since = 2292 }
	T.eq(R.LaneNoteHolds(claimer, farmer, 2292), true)
	T.eq(R.LaneNoteHolds(farmer, claimer, 2292), false)
end)

T.test("WaveWatch: two bots pick one lane wave in the same frame, the nearer keeps it (stub, game 245)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", time = 2292 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	WaveWatch.byTeam = { [GetTeam()] = { claims = {}, skip = {}, skipLogAt = {}, enemyCreeps = {}, at = 2292 } }
	local far, near = T.stub.teams[TEAM_RADIANT][1], T.stub.teams[TEAM_RADIANT][2]
	local mode = BOT_MODE_PUSH_TOWER_TOP
	local function active()
		return mode
	end
	far.GetActiveMode, near.GetActiveMode = active, active
	WaveWatch.PickLaneFarm(far, LANE_TOP, 3414)
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, near, 1604), nil, "the nearer one may take it")
	WaveWatch.PickLaneFarm(near, LANE_TOP, 1604)
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, far, 3414), near:GetUnitName(), "the other one skips it")
	WaveWatch.PickLaneFarm(far, LANE_TOP, 3414)
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, near, 1604), nil, "a farther pick does not overwrite it")
	-- The farther one in farm mode: a pushing bot's pick does not hold it.
	mode = BOT_MODE_FARM
	near.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_TOP
	end
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, far, 3414), nil)
	WaveWatch.NoteLaneFarm(far, LANE_TOP, 3414)
	T.eq(WaveWatch.LaneFarmBy(LANE_TOP, near, 1604), far:GetUnitName())
end)

-- Game 245, t=1162-1186 (#333): Techies' walk claim (inTime=tower) to our bottom T1, its TP refused at the pick.
T.test("ClaimWalks and TpRecheckDue: a walk claim for a wave at the tower (#333, game 245)", function()
	local R = rules()
	local claim = { inTime = "tower", acked = true, how = "walk", tpRefused = true, at = 1162 }
	T.eq(R.ClaimWalks(claim), true)
	T.eq(R.ClaimWalks(nil), false)
	T.eq(R.ClaimWalks({ inTime = "eta", acked = true }), false, "a claim within the eta limit is as before")
	T.eq(R.ClaimWalks({ inTime = "tower" }), false, "not taken yet")
	T.eq(R.TpRecheckDue(claim, 1163), false, "too soon")
	T.eq(R.TpRecheckDue(claim, 1165), true)
	claim.tpRecheckAt = 1168
	T.eq(R.TpRecheckDue(claim, 1167), false)
	T.eq(R.TpRecheckDue(claim, 1168), true)
	T.eq(R.TpRecheckDue({ how = "walk", at = 1162 }, 1170), false, "no refused TP")
	T.eq(R.TpRecheckDue({ how = "tp", tpRefused = true, at = 1162 }, 1170), false, "the TP is allowed already")
	claim.arrivedAt = 1180
	T.eq(R.ClaimWalks(claim), false, "at the wave: the farm's own code")
	T.eq(R.TpRecheckDue(claim, 1190), false)
	T.eq(R.WalkersOnly({ { how = "tp", secs = 6, walkSecs = 29 } }, true)[1].tpRefused, true, "marked at the pick")
	-- The TP rule casts a claim's TP from farther than TP_MIN_DIST only.
	T.eq(R.TP_MIN_DIST, 3000)
	local items = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(items, "GetUnitToLocationDistance(bot, bot._waveClaimTpTo) > 3000", 1, true))
end)

T.test(
	"WaveWatch.RecheckTp: the refused TP goes out once it is safe, else the bot walks on (stub, game 245)",
	function()
		T.stub.reset({ hero = "npc_dota_hero_techies", time = 1162 })
		local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
		local tower = T.stub.newUnit({
			name = "npc_dota_goodguys_tower1_bot",
			team = TEAM_RADIANT,
			loc = Vector(FOG_T1.x, FOG_T1.y, 0),
			maxHp = 1800,
			hero = false,
		})
		T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = tower
		for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
			unit._loc = Vector(-6000 + 100 * i, 5000, 0)
		end
		local bot = T.stub.teams[TEAM_RADIANT][1]
		local claim = {
			lane = LANE_BOT,
			tier = 1,
			tower = tower,
			towerHp = 1800,
			loc = Vector(FOG_WAVE.x, FOG_WAVE.y, 0),
			unit = bot,
			unitName = bot:GetUnitName(),
			byName = "techies",
			kind = "support",
			how = "walk",
			inTime = "tower",
			tpRefused = true,
			secs = 29,
			at = DotaTime(),
			acked = true,
		}
		local state = { claims = { [LANE_BOT] = claim }, skip = {}, skipLogAt = {}, enemyCreeps = {}, at = DotaTime() }
		WaveWatch.byTeam = { [GetTeam()] = state }
		local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		local danger = 1
		local kept = { DangerMap.Danger, DangerMap.Missing, DangerMap.Enemies, Fu.Utils.GetItemFromFullInventory }
		DangerMap.Danger = function()
			return danger
		end
		DangerMap.Missing = function()
			return 0
		end
		DangerMap.Enemies = function()
			return {}
		end
		Fu.Utils.GetItemFromFullInventory = function()
			return {
				IsFullyCastable = function()
					return true
				end,
			}
		end
		local ok, err = pcall(function()
			local function printed(text)
				for _, line in ipairs(T.stub.printed) do
					if string.find(line, text, 1, true) then
						return true
					end
				end
				return false
			end
			local held, dist = WaveWatch.WalkClaim(bot)
			T.eq(held, claim, "the claim keeps it walking")
			T.ok(dist > WaveWatch.Rules.AT_WAVE)
			T.eq(WaveWatch.RecheckTp(bot, claim), false, "not in the first seconds")
			T.stub.time = 1165
			T.eq(WaveWatch.RecheckTp(bot, claim), false, "danger 1 against 1: refused again")
			T.eq(claim.how, "walk")
			T.ok(printed("wave-claim-skip why=danger lane=bot tier=1 how=tp at=recheck"), "the refusal is printed")
			danger = 0
			T.eq(WaveWatch.RecheckTp(bot, claim), false, "asked again after TP_RECHECK only")
			T.stub.time = 1168
			T.eq(WaveWatch.RecheckTp(bot, claim), true, "safe now")
			T.eq(claim.how, "tp")
			T.ok(claim.tpTo ~= nil, "the TP spot for the item rule")
			T.ok(printed("wave-claim-tp-recheck lane=bot tier=1"), "printed")
			-- Refused before the cast: a claim that began as a walk walks on.
			danger = 1
			T.eq(WaveWatch.TpStillSafe(bot, claim), true, "the claim goes on")
			T.eq(claim.how, "walk")
			T.eq(claim.tpTo, nil)
			T.eq(state.claims[LANE_BOT], claim)
			bot._loc = Vector(FOG_WAVE.x + 500, FOG_WAVE.y, 0)
			T.eq(WaveWatch.WalkClaim(bot), nil, "at the wave: the farm's own code")
		end)
		DangerMap.Danger, DangerMap.Missing, DangerMap.Enemies, Fu.Utils.GetItemFromFullInventory = unpack(kept)
		if not ok then
			error(err, 0)
		end
	end
)

-- Source checks: the farm walks the claim before its camp finish, push follow and lane creeps; the rune mode yields.
T.test("the claim's walk comes before the farm's other targets, and runes yield (#333, game 245)", function()
	local farm = T.read("bots/mode_farm_generic.lua")
	local think = string.find(farm, "\nfunction Think()", 1, true)
	local step = string.find(farm, "if FarmMode.ClaimWalkStep() then", 1, true)
	local follow = string.find(farm, "if #pushingAllies >= 3 and not FarmMode.FinishHolds() then", 1, true)
	T.ok(think ~= nil and step ~= nil and follow ~= nil and think < step and step < follow)
	local rune = T.read("bots/mode_rune_generic.lua")
	T.ok(string.find(rune, "RuneMode.ClaimYield(GetDesireRaw())", 1, true))
end)

-- Game 245, t=2191-2193 (#333): Windrunner was sent to our top T1 by the split defence, then the wave watch claimed the
-- same creeps for Keeper of the Light.
T.test("WaveWatch: no claim on a lane the split defence sent a bot to (stub, game 245)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 2191 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
	WaveWatch.byTeam = {}
	T.eq(DefendSplit.SentTo(GetTeam(), LANE_MID), nil, "nobody sent")
	T.stub.towers[TEAM_RADIANT][TOWER_MID_1] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = TEAM_RADIANT,
		loc = Vector(-1500, -1500, 0),
		maxHp = 1800,
		hero = false,
	})
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-2500 - 100 * i, -2500, 0)
		unit.assignedRole = i
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local creeps = {}
	for i = 1, 5 do
		creeps[i] =
			T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(50 * i, 0, 0) })
	end
	local stubList, sentTo = GetUnitList, DefendSplit.SentTo
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local sent = "windrunner"
	DefendSplit.SentTo = function(_, lane)
		return lane == LANE_MID and sent or nil
	end
	local ok, err = pcall(function()
		WaveWatch.Update()
		local state = WaveWatch.byTeam[GetTeam()]
		T.eq(state.claims[LANE_MID], nil, "the sent bot has the lane")
		local printed = table.concat(T.stub.printed, " | ")
		T.ok(string.find(printed, "wave-skip lane=mid tier=1 eta=5 why=split-send by=windrunner", 1, true), printed)
		sent = nil
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.ok(state.claims[LANE_MID] ~= nil, "released: the wave watch claims it")
	end)
	GetUnitList, DefendSplit.SentTo = stubList, sentTo
	if not ok then
		error(err, 0)
	end
end)

-- Live game c8b4b8f, t=1054 (maintainer: "min 18 dire won't defend bottom lane"): Chaos Knight came back to life and
-- teleported to a camp at the top while three creeps were hitting Dire's bottom T1.
T.test("FountainTower: a TP out of the fountain lands at the tower that creeps alone are hitting (#333)", function()
	local R = rules()
	local function why(changes)
		local t = { hitAgo = 1, creeps = 3, own = 0, taken = false, allies = 0, seen = 0, tpOk = true, towerHp = 0.81 }
		for key, value in pairs(changes) do
			t[key] = value
		end
		return R.FountainTowerWhy(t)
	end
	T.eq(why({}), nil, "t=1054, the bottom T1")
	T.eq(why({ hitAgo = 6 }), "no-hit", "not hit any more")
	T.eq(why({ creeps = 1 }), "no-hit", "one creep")
	T.eq(why({ own = 3 }), "held", "our wave is there")
	T.eq(why({ own = 2 }), nil, "our wave loses")
	T.eq(why({ taken = true }), "taken", "another bot goes there")
	T.eq(why({ allies = 1 }), "ally")
	T.eq(why({ seen = 1 }), "enemy", "an enemy hero near it: not alone")
	T.eq(why({ tpOk = false }), "danger")
	local function tower(towerHp, seen)
		return { hitAgo = 1, creeps = 3, allies = 0, seen = seen or 0, tpOk = true, towerHp = towerHp }
	end
	T.eq(R.FountainTower({ tower(0.6), tower(0.3), tower(0.5) }), 2, "the lowest one")
	T.eq(R.FountainTower({ tower(0.6), tower(0.3, 2) }), 1, "not the one with enemy heroes")
	T.eq(R.FountainTower({ tower(0.3, 2) }), nil)
	T.eq(R.FountainTower({}), nil)
end)

T.test("WaveWatch.FountainTower: the tower that lost health to creeps, for a bot without a team job (stub)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_chaos_knight", time = 1052 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
	local where = Vector(6000, -6000, 0)
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = TEAM_RADIANT,
		loc = where,
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = tower
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-6500 - 50 * i, -6000, 0)
	end
	local creeps = {}
	for i = 1, 3 do
		creeps[i] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = where + Vector(100 * i, 0, 0),
		})
	end
	local stubList = GetUnitList
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local seen, tpDanger = {}, 0
	DangerMap.Danger = function()
		return tpDanger
	end
	DangerMap.Enemies = function()
		return {}
	end
	require(GetScriptDirectory() .. "/lib/func_utils").GetLastSeenEnemiesNearLoc = function()
		return seen
	end
	WaveWatch.byTeam = {}
	WaveWatch.Update()
	T.eq(WaveWatch.FountainTower(bot, LANE_TOP), nil, "not hit yet")
	tower._hp = 1500
	T.stub.time = 1054
	local loc = WaveWatch.FountainTower(bot, LANE_TOP)
	T.ok(loc ~= nil and loc.x == where.x and loc.y == where.y, "the bottom T1")
	T.ok(
		string.find(
			table.concat(T.stub.printed, " | "),
			"chaos_knight fountain-tower lane=bot own=top tier=1 towerHp=0.83 creeps=3 hitAgo=0",
			1,
			true
		),
		"the line"
	)
	-- Somebody else goes there, or he has the claim himself.
	local state = WaveWatch.byTeam[GetTeam()]
	state.claims[LANE_BOT] = { lane = LANE_BOT, unitName = "npc_dota_hero_lich" }
	T.eq(WaveWatch.FountainTower(bot, LANE_TOP), nil, "Lich has the claim")
	state.claims[LANE_BOT] = { lane = LANE_BOT, unitName = bot:GetUnitName() }
	T.ok(WaveWatch.FountainTower(bot, LANE_TOP) ~= nil, "his own claim")
	state.claims[LANE_BOT] = nil
	seen = { T.stub.teams[TEAM_DIRE][1] }
	T.eq(WaveWatch.FountainTower(bot, LANE_TOP), nil, "an enemy hero near the tower")
	seen, tpDanger = {}, 5
	T.eq(WaveWatch.FountainTower(bot, LANE_TOP), nil, "the TP check refuses")
	tpDanger = 0
	bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	T.eq(WaveWatch.FountainTower(bot, LANE_MID), nil, "he defends mid")
	bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_TOP
	end
	T.eq(WaveWatch.FountainTower(bot, LANE_TOP), nil, "he pushes top")
end)

-- #333, game 257 t=1967-1979: Techies teleported out of the fountain to our top T2 (fountain-tower creeps=7), then a
-- camp pick and the defend forecast took him away while three creeps went on hitting it. The fountain TP's claim ends
-- when an enemy group comes to the wave, and after FOUNTAIN_MAX seconds there.
T.test("ClaimEnd: a fountain claim ends on an enemy group or FOUNTAIN_MAX (#333, game 257)", function()
	local R = rules()
	local function why(over)
		local s = {
			age = 5,
			acked = true,
			alive = true,
			onJob = true,
			busyFor = 0,
			atWave = 400,
			arrivedFor = 3,
			creepsLeft = 3,
			towerAlive = true,
			visible = true,
			seen = 0,
			fountainSeen = 0,
			fountain = true,
		}
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return R.ClaimEnd(s)
	end
	T.eq(why(), nil, "at the wave: he holds it")
	T.eq(why({ onJob = false, busyFor = 30 }), nil, "another mode at the wave: still there")
	T.eq(why({ seen = 1, fountainSeen = 1 }), nil, "one enemy hero: the retreat mode decides")
	T.eq(why({ seen = 2, fountainSeen = 1 }), nil, "one hero, counted twice by the danger read: still one")
	T.eq(why({ seen = 2, fountainSeen = R.FOUNTAIN_GROUP }), "heroes", "an enemy group at the wave")
	T.eq(
		why({ seen = 2, fountainSeen = R.FOUNTAIN_GROUP, fountain = false }),
		nil,
		"an ordinary claim at the wave: unchanged"
	)
	T.eq(why({ arrivedFor = R.FOUNTAIN_MAX }), "timeout", "the hold's limit")
	T.eq(why({ arrivedFor = R.FOUNTAIN_MAX, fountain = false }), nil, "an ordinary claim: CLAIM_MAX")
	T.eq(why({ creepsLeft = 0 }), "cleared")
	T.eq(why({ onJob = false, busyFor = 10, atWave = 5000 }), "busy", "walked away")
end)

T.test("WaveWatch.FountainTower: the TP's wave claim holds the bot at the wave (stub, game 257)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_chaos_knight", time = 1052 })
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
	local where = Vector(6000, -6000, 0)
	local fountain = Vector(-6600, -6000, 0)
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = TEAM_RADIANT,
		loc = where,
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = tower
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-6500 - 50 * i, -6000, 0)
	end
	bot._loc = fountain
	local creeps = {}
	local function wave()
		creeps = {}
		for i = 1, 3 do
			creeps[i] = T.stub.newUnit({
				name = "npc_dota_creep_badguys_melee",
				team = TEAM_DIRE,
				loc = where + Vector(100 * i, 0, 0),
			})
		end
	end
	wave()
	local stubList = GetUnitList
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return stubList(listType)
	end
	local seen = {}
	DangerMap.Danger = function()
		return 0
	end
	DangerMap.Enemies = function()
		return {}
	end
	require(GetScriptDirectory() .. "/lib/func_utils").GetLastSeenEnemiesNearLoc = function()
		return seen
	end
	local function printedWith(text)
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, text, 1, true) then
				return line
			end
		end
		return nil
	end
	local ok, err = pcall(function()
		WaveWatch.byTeam = {}
		WaveWatch.Update()
		tower._hp = 1500
		T.stub.time = 1054
		T.ok(WaveWatch.FountainTower(bot, LANE_TOP) ~= nil, "the bottom T1")
		T.ok(printedWith("chaos_knight fountain-tower lane=bot own=top") ~= nil, "the line")
		T.ok(string.find(printedWith("fountain-tower lane=bot"), "hold=new", 1, true), "the hold starts")
		local state = WaveWatch.byTeam[GetTeam()]
		local claim = state.claims[LANE_BOT]
		T.ok(claim ~= nil and claim.unitName == bot:GetUnitName(), "his claim on the lane")
		T.eq(claim.kind, "fountain")
		T.eq(claim.how, "tp")
		T.ok(claim.tpTo ~= nil and claim.tpTo.x == where.x, "the TP goes to the tower")
		T.eq(claim.creeps, 3)
		T.eq(WaveWatch.FountainTower(bot, LANE_TOP) ~= nil, true, "asked again: the same tower")
		T.eq(state.claims[LANE_BOT], claim, "not made again")
		-- The farm desire takes it (FarmMode.WaveClaimDesire).
		T.eq(WaveWatch.ClaimFor(bot), claim)
		T.eq(printedWith("wave-watch-error"), nil, "no error: " .. tostring(printedWith("wave-watch-error")))
		T.ok(printedWith("wave-claim lane=bot tier=1 eta=0 by=chaos_knight how=tp creeps=3") ~= nil, "wave-claim")
		T.ok(string.find(printedWith("wave-claim lane=bot"), "kind=fountain", 1, true), "kind=fountain")
		-- He lands; one enemy hero near does not end the hold.
		bot._loc = where
		seen = { T.stub.teams[TEAM_DIRE][1] }
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.eq(printedWith("wave-watch-error"), nil, "no error: " .. tostring(printedWith("wave-watch-error")))
		T.eq(state.claims[LANE_BOT], claim, "held at the wave")
		T.ok(claim.arrivedAt ~= nil, "arrived")
		-- The wave is gone.
		seen = {}
		creeps = {}
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.eq(state.claims[LANE_BOT], nil, "the hold ended")
		local result = printedWith("chaos_knight wave-result lane=bot tier=1")
		T.ok(result ~= nil and string.find(result, "why=cleared", 1, true), "cleared: " .. tostring(result))
		T.ok(string.find(result, "kind=fountain", 1, true), "kind=fountain")
		-- Again, and an enemy group comes to the wave.
		bot._loc = fountain
		wave()
		tower._hp = 1300
		T.stub.time = T.stub.time + 1.1
		T.ok(WaveWatch.FountainTower(bot, LANE_TOP) ~= nil, "hit again")
		claim = state.claims[LANE_BOT]
		T.ok(claim ~= nil and claim.kind == "fountain", "a new hold")
		WaveWatch.ClaimFor(bot)
		bot._loc = where
		seen = { T.stub.teams[TEAM_DIRE][1], T.stub.teams[TEAM_DIRE][2] }
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.ok(state.claims[LANE_BOT] ~= claim, "the hold ended")
		local heroes = nil
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, "wave-result lane=bot", 1, true) and string.find(line, "why=heroes", 1, true) then
				heroes = line
			end
		end
		T.ok(heroes ~= nil and string.find(heroes, "kind=fountain", 1, true), "why=heroes: " .. tostring(heroes))
	end)
	GetUnitList = stubList
	if not ok then
		error(err, 0)
	end
end)
