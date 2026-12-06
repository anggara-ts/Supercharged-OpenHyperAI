-- bots/lib/systems/wave_watch_rules.lua (#333): which enemy wave a hero goes to, who goes, walk or TP, when the claim
-- ends, and the farm's lane-over-camp choice for a core.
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
T.test("PickClaimer: no bot out of a team push (#333, games 101 and 120)", function()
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
	-- Game 120 t=1355: Dazzle, a support of a 4-bot push, left it for a TP to his top T2 and died alone; t=819 Techies
	-- left a 5-bot push the same way. No bot of the group goes, a support neither, whatever the group's size.
	local five = {
		{ core = true, inPush = true, secs = 6 },
		{ core = true, inPush = true, secs = 5 },
		{ core = false, free = true, inPush = true, secs = 9 },
		{ core = true, farming = true, inPush = true, secs = 4 },
		{ core = false, free = true, inPush = true, secs = 7 },
	}
	T.eq(select(2, R.PickClaimer(five, 5, push)), "nobody", "5 pushing: nobody leaves")
	T.eq(select(2, R.PickClaimer(five, 5, { active = true, size = 4 })), "nobody", "4 pushing: nobody leaves")
	-- Without a team push (under Rules.PUSH_GROUP) the free support is picked as usual.
	i, kind = R.PickClaimer(five, 5, { active = false, size = 2 })
	T.eq(kind, "core", "no team push: the farming core")
	T.eq(i, 4)
	T.eq(R.PUSH_SPARE_DESIRE, nil, "no push-spare desire left")
	T.eq(string.find(T.read("bots/mode_farm_generic.lua"), "_pushSpareClaimAt", 1, true), nil, "no spare stamp")
	T.eq(string.find(T.read("bots/lib/systems/strength_push.lua"), "why=wave-claim", 1, true), nil, "no push yield")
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
	T.eq(R.PickClaimer(four, 2, { active = true, size = 4 }), nil, "outside a base window nobody of the group goes")
	T.eq(R.PickClaimer(four, 2, { active = true, size = 4, base = true }), nil, "in the base window neither")
	-- A farming core outside the group may still take it.
	local withFarmer = { four[1], four[2], { core = true, farming = true, inPush = false, secs = 5 } }
	local i, kind = R.PickClaimer(withFarmer, 2, { active = true, size = 4, base = true })
	T.eq(i, 3, "the core outside the push group")
	T.eq(kind, "core")
	-- A held claim whose bot joined the group ends; one by a bot outside it, or at our own T3, stays.
	T.eq(R.BaseWindowDrops({ base = true, inGroup = true, towerTier = 1 }), true, "joined the group")
	T.eq(R.BaseWindowDrops({ base = true, inGroup = false, towerTier = 2 }), false, "a farmer outside")
	T.eq(R.BaseWindowDrops({ base = true, inGroup = true, towerTier = 3 }), false, "our own T3")
	T.eq(R.BaseWindowDrops({ base = false, inGroup = true, towerTier = 2 }), false, "no base window")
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

-- #333, games 103 and 120: no bot of an active push group is picked, and in a base window a claim whose bot joined the
-- group ends (the window read, the held claim's end).
T.test("WaveWatch: no claim from the push group, and a base window ends a claim it joined with (stub)", function()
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
	local teamMode = BOT_MODE_PUSH_TOWER_MID
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-1700 - 100 * i, -1300, 0)
		unit.assignedRole = i
		unit.GetActiveMode = function()
			return teamMode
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
		-- The window ends, the push goes on: still nobody of the group (game 120: no kind=push pick).
		window = nil
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		T.eq(state.claims[LANE_MID], nil, "no window: nobody of the group goes either")
		T.eq(printedWith("kind=push"), nil, "no push pick printed")
		-- The push ends and the bots farm: a farming core takes the wave.
		teamMode = BOT_MODE_FARM
		T.stub.time = T.stub.time + 1.1
		WaveWatch.Update()
		local claim = state.claims[LANE_MID]
		T.ok(claim ~= nil, "claimed by a farmer: " .. table.concat(T.stub.printed, " | "))
		T.eq(claim.kind, "core")
		-- Everyone (the claimer too) joins a push again and a base window opens: the claim ends.
		teamMode = BOT_MODE_PUSH_TOWER_MID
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
	T.ok(string.find(src, "Rules.WalkersOnly(candidates)", 1, true) ~= nil, "the pick refuses a TP claim")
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
