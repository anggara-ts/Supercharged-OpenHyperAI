-- bots/lib/systems/push_rules.lua: advantage window, the all-alive push cap, Roshan over push, respawn estimate;
-- and bots/lib/systems/kill_window.lua learning respawn times from our own deaths (#12).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test("advantage: Aegis and dead enemies open the window, a base threat closes it", function()
	local R = rules()
	-- Game 066 21:44: Dire held the Aegis, 5 alive each.
	local desire, why = R.Advantage({ aegis = true, alliesAlive = 5, enemiesAlive = 5, dead = 0, deadLong = 0 })
	T.eq(desire, 0.8, "aegis desire")
	T.eq(why, "aegis", "aegis why")
	-- Aegis with only 3 alive: no window.
	T.eq(R.Advantage({ aegis = true, alliesAlive = 3, enemiesAlive = 5, dead = 0, deadLong = 0 }), nil, "aegis 3 alive")
	-- Three dead for 20s+: 0.9.
	desire, why = R.Advantage({ alliesAlive = 4, enemiesAlive = 2, dead = 3, deadLong = 3 })
	T.eq(desire, 0.9, "dead3 desire")
	T.eq(why, "dead3", "dead3 why")
	-- Two dead with 4-5 of ours alive: 0.8; with 3 of ours alive: no window.
	T.eq(R.Advantage({ alliesAlive = 4, enemiesAlive = 3, dead = 2, deadLong = 0 }), 0.8, "dead2 with 4")
	T.eq(R.Advantage({ alliesAlive = 3, enemiesAlive = 3, dead = 2, deadLong = 2 }), nil, "dead2 with 3")
	-- Every enemy dead (#87's wipe push).
	T.eq(select(2, R.Advantage({ alliesAlive = 2, enemiesAlive = 0, dead = 5, deadLong = 5 })), "wipe", "wipe")
	-- Aegis on top of a dead window.
	desire, why = R.Advantage({ aegis = true, alliesAlive = 5, enemiesAlive = 3, dead = 2, deadLong = 1 })
	T.eq(desire, 0.85, "dead2+aegis desire")
	T.eq(why, "dead2+aegis", "dead2+aegis why")
	-- Our base is being hit: nothing.
	T.eq(
		R.Advantage({ aegis = true, alliesAlive = 5, enemiesAlive = 0, dead = 5, deadLong = 5, baseThreat = true }),
		nil,
		"base threat"
	)
end)

T.test("advantage: no wipe window before the horn or without enemy heroes (game 088 t=-88)", function()
	local R = rules()
	-- Game 088 t=-88: `radiant advantage-start why=wipe dead=0 alive=1/0` (the enemy heroes were not in the game yet).
	local desire, why =
		R.Advantage({ alliesAlive = 1, enemiesAlive = 0, dead = 0, deadLong = 0, now = -88, enemyHeroes = 5 })
	T.eq(desire, nil, "pre-horn desire")
	T.eq(why, "pre-horn", "pre-horn why")
	desire, why = R.Advantage({ alliesAlive = 5, enemiesAlive = 0, dead = 0, deadLong = 0, now = 30, enemyHeroes = 0 })
	T.eq(desire, nil, "no enemy heroes desire")
	T.eq(why, "no-enemy-heroes", "no enemy heroes why")
	-- A real wipe after the horn: every enemy hero dead, five on their team.
	desire, why =
		R.Advantage({ alliesAlive = 4, enemiesAlive = 0, dead = 5, deadLong = 5, now = 1376, enemyHeroes = 5 })
	T.eq(desire, 0.9, "wipe desire")
	T.eq(why, "wipe", "wipe why")
end)

T.test("five-alive cap: 0.41 for an even game (a T1/T2 too, #333), joiners when ahead", function()
	local R = rules()
	-- Game 067 33:00: Radiant mid T1 (tier 1), 5 alive each, about even.
	local cap, joiners, why =
		R.FiveAliveCap({ enemiesAlive = 5, alliesAlive = 5, nwLead = -500, levelLead = 0.2, tier = 1 })
	-- #333 (game 099): an even game at a T1/T2 splits (the even cap), no 3-bot group push.
	T.eq(cap, 0.41, "outer, even: the even cap")
	T.eq(joiners, 2, "outer, even: the even joiners")
	T.eq(why, "outer-split", "outer-split why")
	cap, joiners = R.FiveAliveCap({ enemiesAlive = 5, alliesAlive = 5, nwLead = 2500, levelLead = 0, tier = 2 })
	T.eq(cap, 0.75, "ahead+outer cap")
	T.eq(joiners, 4, "ahead+outer joiners")
	cap, joiners = R.FiveAliveCap({ enemiesAlive = 5, alliesAlive = 5, nwLead = 0, levelLead = 1.2, tier = 3 })
	T.eq(cap, 0.7, "ahead at the high ground")
	T.eq(joiners, 3, "ahead at the high ground joiners")
	cap, joiners, why = R.FiveAliveCap({ enemiesAlive = 5, alliesAlive = 5, nwLead = 0, levelLead = 0, tier = 3 })
	T.eq(cap, 0.41, "even high ground cap")
	T.eq(joiners, 2, "even high ground joiners")
	T.eq(why, "even", "even why")
	-- An enemy dead: the cap is off.
	T.eq(R.FiveAliveCap({ enemiesAlive = 4, alliesAlive = 5, tier = 3 }), nil, "4 alive")
end)

T.test("Roshan over push: a live call wins unless the tower is about to fall", function()
	local R = rules()
	-- Game 067 32:11: 0.99 kill push, the call now goes in at 0.96.
	local desire, yielded = R.PushUnderRosh(0.99, 0.96, 0.1, false)
	T.near(desire, 0.91, 1e-9, "push under the call")
	T.eq(yielded, true, "yielded")
	T.eq(select(2, R.PushUnderRosh(0.99, 0.96, 0.1, true)), false, "finishing a tower")
	T.eq(select(2, R.PushUnderRosh(0.99, 0.96, 3.0, false)), false, "stale Roshan desire")
	T.eq(select(2, R.PushUnderRosh(0.99, 0.3, 0.1, false)), false, "call off")
	-- A plain 0.60 call (held back on the high ground, or a timer call) does not cut a 0.99 push.
	T.eq(select(2, R.PushUnderRosh(0.99, 0.60, 0.1, false)), false, "0.60 call")
	T.eq(R.PushUnderRosh(0.4, 0.6, 0.1, false), 0.4, "push already lower")
end)

T.test("lock branch with every enemy dead: the wipe push goes at 0.9 through the lock", function()
	local R = rules()
	-- Game 067 t=1376: Dire bots in the mid lock, all five Radiant dead, `lock-capped why=cap desire=0.25 alive=4/0`
	-- and no wipe push. Now the own-HP cap starts at 30% in a wipe, and the lock raises to the window.
	T.eq(R.OwnHpCapBelow(true), 0.3, "wipe HP floor")
	T.eq(R.OwnHpCapBelow(false), 0.5, "normal HP floor")
	local wipe = R.Advantage({ alliesAlive = 4, enemiesAlive = 0, dead = 5, deadLong = 5 })
	local desire, cap, raised = R.LockDesire({
		base = 0.55,
		advantage = wipe,
		maxPush = wipe,
		alliesNear = 2,
		enemiesNear = 0,
		enemiesAlive = 0,
		tier = 3,
		nearAncient = true,
		groupHurt = true,
	})
	T.eq(desire, 0.9, "wipe desire in the lock")
	T.eq(cap, nil, "no cap: group-hurt and fewer-than-alive skipped")
	T.eq(raised, "advantage", "raised")
	-- The same bot under 30%: maxPush holds the 0.25 cap.
	desire, cap = R.LockDesire({ base = 0.55, advantage = wipe, maxPush = 0.25, alliesNear = 2, enemiesAlive = 0 })
	T.eq(desire, 0.25, "low HP still capped")
	T.eq(cap, "cap", "cap reason")
end)

T.test("lock branch: the old caps still hold without a window", function()
	local R = rules()
	-- 5 alive each, 3 bots at a T2 within 6000 of the Ancient, no window: fewer-than-alive 0.4.
	local desire, cap = R.LockDesire({
		base = 0.55,
		maxPush = 0.41,
		alliesNear = 3,
		enemiesNear = 0,
		enemiesAlive = 5,
		tier = 2,
		nearAncient = true,
	})
	T.eq(desire, 0.4, "fewer-than-alive")
	T.eq(cap, "fewer-than-alive", "reason")
	-- A joiner (ahead, T2) is past it below the high ground.
	desire, cap = R.LockDesire({
		base = 0.55,
		joinCap = 0.75,
		maxPush = 0.75,
		alliesNear = 3,
		enemiesAlive = 5,
		tier = 2,
		nearAncient = true,
	})
	T.eq(desire, 0.75, "joiner at a T2")
	T.eq(cap, nil, "joiner no cap")
	-- Alone against two, and a hurt group with enemies alive.
	T.eq(
		R.LockDesire({ base = 0.55, advantage = 0.9, maxPush = 0.9, alliesNear = 1, enemiesNear = 2 }),
		0.2,
		"alone-vs-2"
	)
	T.eq(
		R.LockDesire({ base = 0.55, maxPush = 0.65, alliesNear = 3, enemiesAlive = 2, groupHurt = true }),
		0.15,
		"group-hurt"
	)
end)

T.test("respawn estimate: nearest learned level, else the default", function()
	local R = rules()
	T.eq(R.RespawnEstimate({}, 14, 30), 30, "nothing learned")
	T.eq(R.RespawnEstimate({ [12] = 44, [20] = 70 }, nil, 30), 30, "no level")
	T.eq(R.RespawnEstimate({ [12] = 44, [20] = 70 }, 13, 30), 44, "nearest below")
	T.eq(R.RespawnEstimate({ [12] = 44, [20] = 70 }, 18, 30), 70, "nearest above")
	T.eq(R.RespawnEstimate({ [12] = 44, [14] = 52 }, 13, 30), 52, "tie takes the higher level")
	-- Only an early sample (level 3, 14s) for a level-20 enemy: not under the 30s default.
	T.eq(R.RespawnEstimate({ [3] = 14 }, 20, 30), 30, "lower sample floored")
	T.eq(R.RespawnEstimate({ [25] = 20 }, 20, 30), 20, "higher sample as is")
	local seconds, source, level = R.RespawnEstimate({ [25] = 100 }, 25, 30)
	T.eq(seconds, 100, "exact")
	T.eq(source, "learned", "source")
	T.eq(level, 25, "level used")
end)

-- #87 game 433 t=3064: Sand King died at level 17 (t=3017) with 16 (52 s) and 18 (65 s) learned; RespawnEstimate's
-- tie went up to 65 s and he was back in 54 s, so the Roshan wait read 19 s left against an 11 s take.
T.test("respawn lower bound: a learned level at or just below his, else nil (game 433 t=3064)", function()
	local R = rules()
	local learned = { [16] = 52, [18] = 65 }
	T.eq(R.RespawnEstimate(learned, 17, 30), 65, "the estimate's tie goes up")
	local seconds, level = R.RespawnLowerBound(learned, 17)
	T.eq(seconds, 52, "level 16's 52 s")
	T.eq(level, 16)
	T.eq(R.RespawnLowerBound({ [17] = 54, [16] = 52 }, 17), 54, "his own level first")
	T.eq(R.RespawnLowerBound({ [18] = 65 }, 17), nil, "only higher levels: no lower bound")
	T.eq(R.RespawnLowerBound({ [14] = 48 }, 17), nil, "3 levels below is too far")
	T.eq(R.RespawnLowerBound({ [15] = 50 }, 17), 50, "2 levels below")
	T.eq(R.RespawnLowerBound(learned, nil), nil, "no level")
	T.eq(R.RespawnLowerBound(nil, 17), nil, "nothing learned")
	-- The t=3064 read with the lower bound: 3017 + 52 - 3064 = 5 s left against the 11 s take ends the wait.
	local wait, why = R.RoshanWaitsForTarget({ dist = 900, respawnLeft = 3017 + 52 - 3064, take = 11 })
	T.eq(tostring(wait) .. "/" .. why, "false/short")
end)

T.test("kill window: the Roshan wait's clock reads the lower bound, the window keeps the estimate", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 2300 })
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	KillWindow.Tick()
	-- Our slot 2 dies at level 16 (52 s), slot 3 at level 18 (65 s).
	local function ownDeath(slot, level, seconds, time)
		local ally = GetTeamMember(slot)
		ally._level = level
		ally.GetRespawnTime = function()
			return seconds
		end
		ally._alive = false
		T.stub.time = time
		KillWindow.Tick()
	end
	ownDeath(2, 16, 52, 2309)
	ownDeath(3, 18, 65, 2400)
	-- Sand King dies at level 17 at t=3017 (no API answer on enemies).
	local enemy = T.stub.teams[GetOpposingTeam()][1]
	enemy._level = 17
	enemy._alive = false
	T.stub.time = 3017
	KillWindow.Tick()
	T.stub.time = 3064
	local dead, _, minLeft = KillWindow.DeadCounts()
	T.eq(dead, 1)
	T.near(minLeft, 3017 + 65 - 3064, 0.01, "the window keeps the 65 s estimate")
	local all, first, _, rests, lows = KillWindow.FirstBack()
	T.eq(all, 1)
	T.near(first, 3017 + 52 - 3064, 0.01, "the wait's clock: 52 s")
	T.eq(#rests, 1)
	T.eq(lows, 1, "one clock from the lower bound")
	T.eq((KillWindow.LastBack(rests[1].name)), nil, "still dead")
	-- He is back at 3071 (54 s): LastBack names the death's length and the clock it read.
	enemy._alive = true
	T.stub.time = 3071
	KillWindow.Tick()
	T.stub.time = 3072
	local backAgo, deadFor, clock = KillWindow.LastBack(rests[1].name)
	T.near(backAgo, 1, 0.01)
	T.near(deadFor, 54, 0.01)
	T.eq(clock, 52)
end)

T.test("kill window: an enemy death uses the respawn time our own death at that level showed", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 1800 })
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	KillWindow.Tick()
	-- Our slot 2 dies at level 14; GetRespawnTime() says 52.
	local ally = GetTeamMember(2)
	ally._level = 14
	ally.GetRespawnTime = function()
		return 52
	end
	ally._alive = false
	T.stub.time = 1810
	KillWindow.Tick()
	-- An enemy at level 14 dies: no API answer on enemies, so 52 from what we learned.
	local enemy = T.stub.teams[GetOpposingTeam()][1]
	enemy._level = 14
	enemy._alive = false
	T.stub.time = 1900
	KillWindow.Tick()
	local dead, deadLong, minLeft = KillWindow.DeadCounts()
	T.eq(dead, 1, "one dead")
	T.eq(deadLong, 1, "20s+ left")
	T.near(minLeft, 52, 0.01, "left")
	T.stub.time = 1940
	dead, deadLong = KillWindow.DeadCounts()
	T.eq(dead, 1, "still dead at 40s")
	T.eq(deadLong, 0, "under 20s left")
	local logged = false
	for _, line in ipairs(T.stub.printed) do
		if string.find(tostring(line), "src=learned", 1, true) then
			logged = true
		end
	end
	T.ok(logged, "death line names the learned source")
end)

T.test("fewer-than-alive: an open Ancient and a lead count the enemies seen near (game 068 50:33)", function()
	local R = rules()
	-- Game 068 t=3033-3061: four Dire at Radiant's open Ancient, 18k ahead, no Radiant hero near, five alive.
	local inputs = {
		base = 0.55,
		joinCap = 0.7,
		maxPush = 0.7,
		alliesNear = 4,
		enemiesNear = 0,
		enemiesAlive = 5,
		tier = 4,
		nearAncient = true,
	}
	local desire, cap = R.LockDesire(inputs)
	T.eq(cap, "fewer-than-alive", "T4s up or even: still capped")
	T.eq(desire, 0.4, "capped desire")
	inputs.ancientOpen, inputs.ahead = true, true
	desire, cap = R.LockDesire(inputs)
	T.eq(cap, nil, "open Ancient + lead: no cap")
	T.eq(desire, 0.7, "joiner desire")
	-- Open Ancient but not ahead: the enemies alive count.
	inputs.ahead = false
	T.eq(select(2, R.LockDesire(inputs)), "fewer-than-alive", "open, not ahead")
	-- Open and ahead, but 5 enemies seen near: capped.
	inputs.ahead, inputs.enemiesNear = true, 5
	T.eq(select(2, R.LockDesire(inputs)), "fewer-than-alive", "enemies seen near")
	T.eq(R.FewerThanAliveCount(true, true, 5, 1), 1, "count: seen near")
	T.eq(R.FewerThanAliveCount(true, false, 5, 1), 5, "count: alive")
end)

T.test("high-ground gather: an allowed group waits below the high ground, then goes up (game 068 52:33)", function()
	local R = rules()
	-- Game 068 t=3153: Undying, joiner 1 of 3, alone near Radiant's open base, 5v5 alive.
	local s = {
		nearEnemyFountain = true,
		enemiesAlive = 5,
		alliesAlive = 5,
		alliesNear = 1,
		atSpot = 1,
		need = 3,
		groupAllowed = true,
	}
	T.eq(R.HgGather(s), "gather", "joiner alone: gather")
	s.atSpot = 3
	T.eq(R.HgGather(s), "go", "3 at the spot: go")
	s.atSpot, s.alliesNear = 1, 3
	T.eq(R.HgGather(s), "go", "3 near the bot: go")
	s.alliesNear, s.released = 1, true
	T.eq(R.HgGather(s), "go", "latched release while walking up")
	s.released = nil
	s.groupAllowed = false
	T.eq(R.HgGather(s), "cap", "not an allowed group: the 0.15 cap")
	s.groupAllowed, s.gatherAge = true, 50
	T.eq(R.HgGather(s), "cap", "gave up after 45s")
	s.gatherAge, s.coolDown = 0, true
	T.eq(R.HgGather(s), "cap", "cooling down")
	s.coolDown, s.atSpot = nil, nil
	T.eq(R.HgGather(s), "cap", "no spot found")
	s.atSpot, s.alliesAlive = 1, 4
	T.eq(R.HgGather(s), "cap", "fewer alive than them")
	s.enemiesAlive = 0
	T.eq(R.HgGather(s), "none", "every enemy dead: no high-ground cap")
	T.eq(R.HgGather({ nearEnemyFountain = false }), "none", "not near their fountain")
end)

T.test(
	"high-ground gather: a group already at the front goes, the other-lane cap comes after (game 085 50:43)",
	function()
		local R = rules()
		-- Game 085 t=3043: Shadow Fiend, Sniper and Phoenix at the mid T3 (allies=3, need 2, alive 4/2) while the team's
		-- gather lane was bot: they were capped to 0.15.
		local s = {
			nearEnemyFountain = true,
			enemiesAlive = 2,
			alliesAlive = 4,
			alliesNear = 3,
			atSpot = 0,
			need = 2,
			groupAllowed = true,
			atFront = 3,
			otherLane = true,
		}
		T.eq(R.HgGather(s), "go", "3 near the bot: go even when the team gathers on another lane")
		-- A fourth bot arriving alone at the spot while the three stand at the T3: it walks up instead of waiting.
		s.alliesNear, s.atSpot = 1, 1
		T.eq(R.HgGather(s), "go", "3 at the front against 2 alive: go")
		s.enemiesAlive, s.alliesAlive = 4, 5
		T.eq(R.HgGather(s), "cap", "3 at the front against 4 alive, team gathers elsewhere: cap")
		s.otherLane = false
		T.eq(R.HgGather(s), "gather", "3 at the front against 4 alive on the team's lane: gather")
		s.released, s.otherLane = true, true
		T.eq(R.HgGather(s), "go", "a latched release beats the other-lane cap")
	end
)

T.test("high-ground gather lane: most allies at a front, then the advantage lane, the same for every bot", function()
	local R = rules()
	-- Game 085 t=3039: nobody near bot, three at mid; Ringmaster (far, no count anywhere) asked for bot first.
	local lane, why = R.HgGatherLane({ counts = { 0, 3, 0 }, hgLanes = { true, true, true } })
	T.eq(lane, 2, "mid has the allies")
	T.eq(why, "most-allies", "why")
	-- A kept lane holds on a tie, loses to a lane with strictly more.
	lane, why = R.HgGatherLane({ counts = { 2, 2, 0 }, kept = 1, advLane = 2 })
	T.eq(lane, 1, "kept on a tie")
	T.eq(why, "kept", "kept why")
	lane = R.HgGatherLane({ counts = { 1, 3, 0 }, kept = 1 })
	T.eq(lane, 2, "a lane with more allies takes over")
	-- Ties without a kept lane: the advantage lane, else the lowest tied lane (the smoke test's identical fronts).
	lane, why = R.HgGatherLane({ counts = { 1, 1, 1 }, advLane = 3 })
	T.eq(lane, 3, "tie: the advantage lane")
	T.eq(why, "adv-lane", "tie why")
	T.eq(R.HgGatherLane({ counts = { 1, 1, 1 } }), 1, "tie, no advantage lane: the lowest")
	T.eq(R.HgGatherLane({ counts = { 0, 2, 2 } }), 2, "tie between mid and bot: mid")
	-- Nobody at any front (every bot far): one lane for all of them, never each asker's own lane (game 069 45:57).
	local counts = { 0, 0, 0 }
	lane, why = R.HgGatherLane({ counts = counts, hgLanes = { false, true, true } })
	T.eq(lane, 2, "nobody near: the lowest high-ground lane")
	T.eq(why, "first-hg", "nobody near why")
	T.eq(R.HgGatherLane({ counts = counts, advLane = 3, hgLanes = { true, true, true } }), 3, "nobody near: adv lane")
	T.eq(R.HgGatherLane({ counts = counts, kept = 3, advLane = 1 }), 3, "nobody near: the kept lane")
	T.eq(R.HgGatherLane({ counts = counts }), 1, "nothing known: lane 1")
end)

T.test("alone gate: walk to this lane's push group instead of dropping (game 085 35:17-35:56)", function()
	local R = rules()
	-- Game 085 t=2147: Phoenix alone (allies=1) on the top push while Sniper, Brewmaster and Shadow Fiend pushed it.
	local s = { alliesNear = 1, enemiesAlive = 3, enemiesNear = 0, group = 3, joinAge = 0 }
	local gate, why = R.AloneGate(s)
	T.eq(gate, "join", "a group on the lane: join")
	T.eq(why, "alone-join", "join why")
	s.group = 1
	gate, why = R.AloneGate(s)
	T.eq(gate, "drop", "one ally on the lane is no group")
	T.eq(why, "alone", "drop why")
	s.group, s.enemiesNear = 3, 1
	T.eq(R.AloneGate(s), "drop", "an enemy hero near the lone bot: drop")
	s.enemiesNear, s.joinAge = 0, R.ALONE_JOIN_MAX_SECONDS + 1
	gate, why = R.AloneGate(s)
	T.eq(gate, "drop", "walking to the group for too long: drop")
	T.eq(why, "join-timeout", "timeout why")
	s.joinAge, s.group, s.window = 0, 0, true
	T.eq(R.AloneGate(s), "window", "advantage window: comes alone as before")
	s.window, s.alliesNear = nil, 2
	T.eq(R.AloneGate(s), "pass", "an ally near: not alone")
	s.alliesNear, s.enemiesAlive = 1, 2
	T.eq(R.AloneGate(s), "pass", "2 enemies alive: no alone gate")
end)

T.test("own-HP cap: 40% in a dead-enemies window with no enemy near, 5% hysteresis (game 068 2331-2376)", function()
	local R = rules()
	T.eq(R.OwnHpCap({}), 0.5, "normal")
	T.eq(R.OwnHpCap({ wipe = true }), 0.3, "wipe")
	T.eq(R.OwnHpCap({ deadWindow = true, enemiesNear = 0 }), 0.4, "dead window, nobody near")
	T.eq(R.OwnHpCap({ deadWindow = true, enemiesNear = 1 }), 0.5, "dead window, an enemy near")
	T.near(R.OwnHpCap({ wasCapped = true }), 0.55, 1e-9, "capped lets go at 55%")
	T.near(R.OwnHpCap({ deadWindow = true, enemiesNear = 0, wasCapped = true }), 0.45, 1e-9, "dead window capped")
end)

T.test("creep pressure: tier 3+ lanes with our wave at the target, +0.1 per lane up to +0.2", function()
	local R = rules()
	T.ok(R.LaneUnderPressure(3, 900, 4), "wave at their T3")
	T.ok(not R.LaneUnderPressure(2, 500, 4), "T2 still up")
	T.ok(not R.LaneUnderPressure(3, 2500, 4), "wave far from the T3")
	T.ok(not R.LaneUnderPressure(4, 800, 1), "one creep is no wave")
	T.eq(R.CreepPressureBonus(0), 0, "no lane")
	T.near(R.CreepPressureBonus(1), 0.1, 1e-9, "one lane")
	T.near(R.CreepPressureBonus(3), 0.2, 1e-9, "capped at 0.2")
end)

T.test("Roshan first: every enemy alive, their base open, Roshan up, no window (maintainer 2026-11-22)", function()
	local R = rules()
	local s = {
		enemiesAlive = 5,
		enemyPlayers = 5,
		alliesAlive = 5,
		baseOpen = true,
		roshAlive = true,
		ahead = true,
	}
	local on, why = R.RoshanFirst(s)
	T.ok(on, "game 068 52:50: Roshan first")
	T.eq(why, "ahead", "why")
	s.advantage = true
	T.eq(select(2, R.RoshanFirst(s)), "advantage", "an open window still pushes first")
	s.advantage, s.baseThreat = nil, true
	T.eq(select(2, R.RoshanFirst(s)), "base-threat", "never with our base hit")
	s.baseThreat, s.ourAegis = nil, true
	T.eq(select(2, R.RoshanFirst(s)), "have-aegis", "Aegis taken: push")
	s.ourAegis, s.roshAlive = nil, false
	T.eq(select(2, R.RoshanFirst(s)), "rosh-dead", "Roshan down: push (hg-gather)")
	s.roshAlive, s.enemiesAlive = true, 4
	-- Game 191, 25:29: one enemy dead, no window open, 28% ahead: Roshan stays first (it was off with why=enemy-dead).
	on, why = R.RoshanFirst(s)
	T.ok(on, "an enemy dead and no window: Roshan still first")
	T.eq(why, "ahead", "why")
	s.advantage = true
	T.eq(select(2, R.RoshanFirst(s)), "advantage", "an enemy dead with a window open: the window pushes")
	s.advantage, s.enemiesAlive, s.baseOpen = nil, 5, false
	T.eq(select(2, R.RoshanFirst(s)), "base-closed", "base closed")
	s.baseOpen, s.ahead = true, false
	T.eq(select(2, R.RoshanFirst(s)), "even", "even, no pressure")
	s.pressureLanes = 1
	T.eq(select(2, R.RoshanFirst(s)), "pressure", "even with creep pressure")
	s.alliesAlive = 3
	T.eq(select(2, R.RoshanFirst(s)), "few-alive", "3 of ours alive")
end)

T.test("hit-hero: a hero the enemy tower covers is skipped (game 068 16:52)", function()
	local R = rules()
	-- Game 068 t=1010-1012: Clinkz 323 from Radiant's mid T2, Alchemist behind it, 1006 from Clinkz.
	local s = { targetToTower = 690, towerRange = 700, botToTarget = 1006, botToTower = 323, towerHp = 0.8 }
	local skip, why = R.HitHeroBehindTower(s)
	T.ok(skip, "behind the tower: skip")
	T.eq(why, "behind-tower", "why")
	s.botToTarget = 250
	T.ok(not R.HitHeroBehindTower(s), "the hero is in front of the tower")
	s.botToTarget, s.towerHp, s.killTime, s.surviveTime = 1006, 0.2, 3, 6
	T.eq(select(2, R.HitHeroBehindTower(s)), "tower-low", "tower nearly dead and the target dies first")
	s.surviveTime = 2
	T.ok(R.HitHeroBehindTower(s), "tower nearly dead, but we die first (game 099 14:52)")
	s.towerHp, s.creepsTanking, s.fightOurs, s.surviveTime = 0.8, true, true, 6
	s.responders, s.chasers = 2, 3
	T.eq(select(2, R.HitHeroBehindTower(s)), "creeps-tank", "creeps tank it, the fight is ours, fewer defenders")
	s.fightOurs = false
	s.responders, s.chasers, s.killTime = 4, 2, 7
	T.ok(R.HitHeroBehindTower(s), "creeps tank it but the fight is even")
end)

T.test("hit-hero: creeps tanking is no chase into more defenders or a slow kill (game 099 16:20)", function()
	local R = rules()
	-- Game 099 t=980-986: Zeus under Dire's full-HP mid T2, our creeps tanking, responders=4 chasers=4, kill 4.3-5.1;
	-- survive 5.5-8.3 counted the tower only. Dark Willow, Death Prophet and Lina died.
	local s = {
		targetToTower = 500,
		towerRange = 700,
		botToTarget = 900,
		botToTower = 400,
		towerHp = 1,
		creepsTanking = true,
		fightOurs = true,
		responders = 4,
		chasers = 4,
		killTime = 4.3,
		surviveTime = 3.4,
	}
	T.eq(select(2, R.HitHeroBehindTower(s)), "slow-kill", "even numbers: the heroes near the target kill us first")
	s.chasers = 5
	T.eq(select(2, R.HitHeroBehindTower(s)), "slow-kill", "more chasers, but we still die first")
	s.surviveTime = 8.3
	T.eq(select(2, R.HitHeroBehindTower(s)), "creeps-tank", "more chasers and the target dies first")
	s.chasers = 4
	T.eq(select(2, R.HitHeroBehindTower(s)), "numbers", "even numbers fall to the numbers check")
	s.responders, s.chasers, s.killTime = 5, 3, 6
	T.ok(R.HitHeroBehindTower(s), "more defenders and a slow kill: skipped")
	T.ok(
		not R.HitHeroBehindTower({ targetToTower = 1200, towerRange = 700, botToTarget = 1500, botToTower = 300 }),
		"far from the tower"
	)
end)

T.test("hit-hero: the numbers come before a quick kill (#305 / #325, game 272, Terrorblade)", function()
	local R = rules()
	-- Game 272 t=1168: Terrorblade 280 from Radiant's bottom T2 (full HP), Naga Siren behind it; 5 can respond to 4.
	local s = {
		targetToTower = 600,
		towerRange = 700,
		botToTarget = 900,
		botToTower = 300,
		towerHp = 1,
		responders = 5,
		chasers = 4,
		killTime = 4.9,
		surviveTime = 7.5,
	}
	local skip, why = R.HitHeroBehindTower(s)
	T.ok(skip, "5 against 4: skipped")
	T.eq(why, "outnumbered", "why")
	s.chasers = 5
	T.eq(select(2, R.HitHeroBehindTower(s)), "numbers", "5 against 5 and the target dies first: taken")
	s.chasers, s.killTime = 4, 9
	T.eq(select(2, R.HitHeroBehindTower(s)), "outnumbered", "a slow kill when outnumbered: skipped, as outnumbered")
	-- The skip line prints the rule's why with the counts.
	local src = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(src, "hit-hero-skip why=%s", 1, true) ~= nil, "skip line")
end)

T.test(
	"hit-hero: the path past the tower counts; numbers, a window or a quick kill keep a good chase (game 069)",
	function()
		local R = rules()
		-- Game 069 t=1368: Dire's mid T2 at (2593,2170); Alchemist at (2896,2571) goes for Undying at (3437,2818), 1064
		-- from the tower (outside range + 150), past it. 1 Dire dead: 4 can respond to 2 chasers.
		local tower, bot, target = { 2593, 2170 }, { 2896, 2571 }, { 3437, 2818 }
		local function dist(a, b)
			return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
		end
		local path = R.PointToSegment(tower[1], tower[2], bot[1], bot[2], target[1], target[2])
		T.ok(path <= 850, "the path passes within range + 150 (" .. path .. ")")
		local s = {
			targetToTower = dist(target, tower),
			pathToTower = path,
			towerRange = 700,
			botToTarget = dist(bot, target),
			botToTower = dist(bot, tower),
			towerHp = 0.83,
			responders = 4,
			chasers = 2,
			killTime = 9,
			surviveTime = 6,
		}
		T.ok(s.targetToTower > 850, "Undying outside range + 150")
		local skip, why = R.HitHeroBehindTower(s)
		T.ok(skip, "22:48: blocked")
		T.eq(why, "outnumbered", "why: 4 can respond to 2")
		-- Game 069 t=2013-2022: a dead2 window, 3 Dire alive and near against 3 of ours: the chase that paid off.
		s.advantage = true
		s.killTime, s.surviveTime = 4.9, 4.7
		T.eq(select(2, R.HitHeroBehindTower(s)), "slow-kill", "game 092: a window, but the tower kills us first")
		s.killTime, s.surviveTime = 3, 6
		T.eq(select(2, R.HitHeroBehindTower(s)), "advantage", "33:30: an open window and the target dies first")
		s.advantage, s.responders, s.chasers = nil, 3, 3
		s.killTime, s.surviveTime = 4.1, 3.6
		T.eq(select(2, R.HitHeroBehindTower(s)), "slow-kill", "game 092: even numbers, but the tower kills us first")
		s.killTime, s.surviveTime = 3, 6
		T.eq(select(2, R.HitHeroBehindTower(s)), "numbers", "33:30: 3 against 3 and the target dies first")
		s.responders, s.chasers, s.killTime, s.surviveTime = 4, 2, 3, 6
		T.eq(select(2, R.HitHeroBehindTower(s)), "outnumbered", "4 against 2: no take, though the target dies first")
		s.responders, s.chasers = nil, nil
		T.eq(select(2, R.HitHeroBehindTower(s)), "kill-first", "counts unknown: the target dies first")
		s.killTime, s.surviveTime = 3, 2
		T.ok(R.HitHeroBehindTower(s), "the tower kills us first")
		s.responders, s.chasers = 4, 2
		-- A hero sideways, the path clear of the tower: taken.
		T.eq(
			select(
				2,
				R.HitHeroBehindTower({ targetToTower = 1500, pathToTower = 1200, botToTarget = 900, botToTower = 1300 })
			),
			"clear",
			"clear"
		)
		T.near(R.PointToSegment(0, 5, -10, 0, 10, 0), 5, 1e-9, "point above the segment")
		T.near(R.PointToSegment(20, 0, -10, 0, 10, 0), 10, 1e-9, "past the end")
	end
)

T.test("own-HP cap in an Aegis window: 40% with nobody near, the holder 30% (game 069 1543-1640)", function()
	local R = rules()
	-- Puck at 0.46-0.53 in the Aegis window, no enemy near: not capped any more.
	T.eq(R.OwnHpCap({ window = true, enemiesNear = 0 }), 0.4, "Aegis window, nobody near")
	T.eq(R.OwnHpCap({ window = true, enemiesNear = 2 }), 0.5, "Aegis window, enemies near")
	T.eq(R.OwnHpCap({ window = true, aegisHolder = true, enemiesNear = 2 }), 0.3, "the holder")
end)

T.test("front walk: a lane with no building left stays on its target (game 071 47:20)", function()
	local R = rules()
	-- Game 071 t=2855-2859: Dire's top lane gone, target Dire's mid melee barracks, the top front 2000+ away.
	T.eq(R.FrontWalk({ distanceToFront = 2300, laneTier = 4, hasTarget = true }), "lane-done", "stay on the barracks")
	T.eq(R.FrontWalk({ distanceToFront = 2300, laneTier = 4, hasTarget = false }), "walk", "nothing in reach: walk")
	T.eq(
		R.FrontWalk({ distanceToFront = 2300, laneTier = 3, hasTarget = true }),
		"walk",
		"the lane still has buildings"
	)
	T.eq(R.FrontWalk({ distanceToFront = 1500, laneTier = 4, hasTarget = true }), "stay", "near the front")
	T.eq(R.FrontWalk({ distanceToFront = 2300, recentlyHit = true }), "stay", "hit by a hero")
end)

T.test("lane-done episode ends: target fell, died, left push, 20s cap", function()
	local R = rules()
	local s = { targetAlive = true, botAlive = true, gap = 0.1, outOfPush = 0, age = 5 }
	T.eq(R.LaneDoneEpisodeEnd(s), nil, "running")
	s.age = 20
	T.eq(R.LaneDoneEpisodeEnd(s), "cap", "20s")
	s.age, s.outOfPush = 5, 2.5
	T.eq(R.LaneDoneEpisodeEnd(s), "left-push", "out of push 2s+")
	s.outOfPush, s.gap = 0, 4
	T.eq(R.LaneDoneEpisodeEnd(s), "died", "no think for 3s+")
	s.gap, s.targetAlive = 0.1, false
	T.eq(R.LaneDoneEpisodeEnd(s), "fell", "target dead")
end)

T.test("finish hold: keeps a finishable tower through the gates, drops with a reason (game 072 10:27)", function()
	local R = rules()
	-- Game 072 t=627: Undying + Winter Wyvern at Radiant's bottom T1, 970 HP, 1006 damage in 5s, nobody defending.
	local s = { towerAlive = true, allies = 2, enemiesNear = 0, damage5s = 1006, towerHp = 970, hp = 0.77, age = 1 }
	local keep, why = R.FinishHold(s)
	T.ok(keep, "hold")
	T.eq(why, "ok", "why")
	local function dropWhy(changes)
		local copy = {}
		for k, v in pairs(s) do
			copy[k] = v
		end
		for k, v in pairs(changes) do
			copy[k] = v
		end
		local kept, reason = R.FinishHold(copy)
		T.ok(not kept, reason)
		return reason
	end
	T.eq(dropWhy({ towerAlive = false }), "fell", "tower down")
	T.eq(dropWhy({ allies = 1 }), "alone", "one left")
	T.eq(dropWhy({ enemiesNear = 2 }), "enemies", "defenders came")
	T.eq(dropWhy({ damage5s = 600 }), "slow", "damage no longer enough")
	T.eq(dropWhy({ hp = 0.2 }), "low-hp", "low HP")
	T.eq(dropWhy({ age = 16 }), "timeout", "15s cap")
	T.eq(dropWhy({ baseThreat = true }), "base", "our base hit")
	-- Game 095 t=544 (#305): the tower shoots this bot, no allied creep under it.
	T.eq(dropWhy({ tanking = true }), "tanking", "tanking the tower")
	T.eq(dropWhy({ tanking = true, glyphed = true }), "tanking", "tanking a Glyphed tower")
end)

-- Two return values as "a/b" (T.eq compares with ~=, so not tables).
local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("finish hold: a Glyph pauses it instead of dropping it (game 074 t=1308-1325)", function()
	local R = rules()
	-- Game 074 t=1323: Alchemist, Largo (+1) at Dire's bottom T1, 106 HP, 3405 damage in 5s, no defender, Glyph on.
	local s = { towerAlive = true, glyphed = true, allies = 3, enemiesNear = 0, damage5s = 3405, towerHp = 106, hp = 1 }
	local keep, why = R.FinishHold(s)
	T.ok(keep, "kept through the Glyph")
	T.eq(why, "glyph", "why")
	-- The damage and 15s checks wait for the Glyph to end.
	s.damage5s, s.age = 0, 30
	keep, why = R.FinishHold(s)
	T.ok(keep and why == "glyph", "no slow / timeout drop while glyphed")
	-- Outnumbered, alone or low HP still drop it.
	s.enemiesNear = 3
	T.eq(select(2, R.FinishHold(s)), "enemies", "defenders came")
	s.enemiesNear, s.hp = 0, 0.2
	T.eq(select(2, R.FinishHold(s)), "low-hp", "low HP")
	s.hp, s.allies = 1, 1
	T.eq(select(2, R.FinishHold(s)), "alone", "one left")
	-- Game 099 t=1600: a standing tower out of sight is "unseen", not "fell" (it stood until 1618).
	s.allies, s.towerSeen = 3, false
	T.eq(select(2, R.FinishHold(s)), "unseen", "standing, unseen")
	s.towerAlive = false
	T.eq(select(2, R.FinishHold(s)), "fell", "fallen")
	s.towerAlive, s.towerSeen = true, true
	T.eq(select(2, R.FinishHold(s)), "glyph", "seen and Glyphed: kept")
end)

T.test("glyph wait: edge at every tier without a bigger wave (game 078), back when outnumbered or low", function()
	local R = rules()
	-- Game 074's case: a glyphed T1, our creeps under it, 3 of ours and no enemy hero. Game 078 (maintainer): wait at
	-- the edge, not under the tower. #87: a stay needs our wave bigger than theirs (waveBigger), not given here.
	local s = { tier = 1, hp = 1, allies = 3, enemies = 0, creeps = 3 }
	T.eq(pair(R.GlyphWait(s)), "edge/tier1", "T1 with creeps, waves not compared: edge")
	s.creeps = 0
	T.eq(pair(R.GlyphWait(s)), "edge/no-creeps", "T1 without creeps: just outside its range")
	s.creeps, s.tier = 3, 2
	T.eq(pair(R.GlyphWait(s)), "edge/multishot", "T2: multishot hits 5 more, creeps don't cover us")
	s.tier, s.enemies = 1, 4
	T.eq(pair(R.GlyphWait(s)), "back/outnumbered", "more enemy heroes than ours")
	s.enemies = 3
	T.eq(R.GlyphWait(s), "edge", "even numbers wait at the edge")
	s.hp = 0.25
	T.eq(pair(R.GlyphWait(s)), "back/low-hp", "low HP")
end)

-- #322 (game 097, 11:32): five of ours waited at the edge of a glyphed T1 while Templar Assassin stood alone in reach.
T.test("glyph fight: a hero under a glyphed T1 is taken when we outnumber them", function()
	local R = rules()
	local s = { tier = 1, hp = 0.99, allies = 5, enemies = 2, targetDist = 370 }
	T.eq(pair(R.GlyphFight(s)), "true/outnumber", "game 097: 5 against 2, Templar Assassin at 370")
	s.allies = 3
	T.eq(pair(R.GlyphFight(s)), "false/not-outnumbering", "3 against 2: wait")
	s.allies, s.tier = 5, 2
	T.eq(pair(R.GlyphFight(s)), "false/multishot", "T2+: the multishot, wait at the edge")
	s.tier, s.hp = 1, 0.4
	T.eq(pair(R.GlyphFight(s)), "false/low-hp", "low HP")
	s.hp, s.targetDist = 1, 1300
	T.eq(pair(R.GlyphFight(s)), "false/far", "too far")
	s.targetDist = nil
	T.eq(pair(R.GlyphFight(s)), "false/no-hero", "no hero")
end)

-- #87 (maintainer, live game 2026-12-19): "3 creeps is still to few, lets compare creep count with enemies'. if our
-- wave is bigger we can stay".
T.test("glyph stay: our wave against theirs, by summed HP, count on a tie", function()
	local R = rules()
	T.eq(R.GlyphWaveBigger({ hp = 2400, n = 5 }, { hp = 1800, n = 4 }), true, "more HP: bigger")
	T.eq(R.GlyphWaveBigger({ hp = 1200, n = 3 }, { hp = 1800, n = 2 }), false, "more creeps, less HP: not bigger")
	-- A siege creep counts by its HP: one catapult and two melee against four melee.
	T.eq(R.GlyphWaveBigger({ hp = 935 + 2 * 550, n = 3 }, { hp = 4 * 480, n = 4 }), true, "siege counts by its HP")
	T.eq(R.GlyphWaveBigger({ hp = 1000, n = 3 }, { hp = 1000, n = 2 }), true, "equal HP: more creeps")
	T.eq(R.GlyphWaveBigger({ hp = 1000, n = 2 }, { hp = 1000, n = 2 }), false, "equal: not bigger")
	T.eq(R.GlyphWaveBigger({ hp = 0, n = 0 }, { hp = 0, n = 0 }), false, "no creeps of ours")
	T.eq(R.GlyphWaveBigger({ hp = 300, n = 1 }, nil), true, "theirs gone")
end)

T.test("glyph stay: only a T1 with a bigger wave, HP 50%+, not outnumbered, tower not on us", function()
	local R = rules()
	local s = { tier = 1, hp = 0.9, allies = 2, enemies = 1, creeps = 3, waveBigger = true }
	T.eq(pair(R.GlyphWait(s)), "stay/bigger-wave", "T1, bigger wave")
	s.tier = 2
	T.eq(pair(R.GlyphWait(s)), "edge/multishot", "T2: the multishot, never a stay")
	s.tier, s.waveBigger = 1, false
	T.eq(pair(R.GlyphWait(s)), "edge/tier1", "their wave is as big")
	T.eq(R.GlyphStayBlock(s), "wave", "block why: wave")
	s.waveBigger, s.hp = true, 0.45
	T.eq(pair(R.GlyphWait(s)), "edge/tier1", "under 50% HP")
	T.eq(R.GlyphStayBlock(s), "low-hp", "block why: low-hp")
	s.hp, s.hpLost = 0.9, 0.25
	T.eq(R.GlyphStayBlock(s), "hp-lost", "a quarter of max HP lost in the stay")
	s.hpLost, s.towerOnMe = 0.1, true
	T.eq(R.GlyphStayBlock(s), "tower-on-me", "the tower stayed on us")
	s.towerOnMe, s.deflectWalk = false, true
	T.eq(R.GlyphStayBlock(s), "deflect-walk", "the deflect's walk-out runs")
	s.deflectWalk, s.heroNear = false, true
	T.eq(R.GlyphStayBlock(s), nil, "a hero near while we outnumber them: stay (and fight)")
	s.allies = 1
	T.eq(R.GlyphStayBlock(s), "hero-near", "a hero near at even numbers: no stay")
	s.allies, s.heroNear, s.stayOff = 2, false, true
	T.eq(R.GlyphStayBlock(s), "off", "a wait that left the stay does not come back")
	s.stayOff, s.creeps = false, 0
	T.eq(pair(R.GlyphWait(s)), "edge/no-creeps", "none of ours in the tower's range")
	s.creeps, s.enemies = 3, 3
	T.eq(pair(R.GlyphWait(s)), "back/outnumbered", "outnumbered: back, as before")
end)

T.test("glyph stay: a hero is fought when we outnumber them and kill it before the tower kills us", function()
	local R = rules()
	local s = { hp = 0.8, allies = 3, enemies = 2, targetDist = 500, underTower = false }
	T.eq(pair(R.GlyphStayFight(s)), "true/outnumber", "3 against 2, outside the tower's reach")
	s.underTower, s.killSeconds, s.dieSeconds = true, 2.5, 6
	T.eq(pair(R.GlyphStayFight(s)), "true/kills-first", "under the tower, we kill first")
	s.killSeconds = 8
	T.eq(pair(R.GlyphStayFight(s)), "false/dies-first", "under the tower, it kills us first")
	s.killSeconds, s.dieSeconds = nil, nil
	T.eq(pair(R.GlyphStayFight(s)), "false/unknown", "unknown times, one more hero only")
	s.allies = 4
	T.eq(pair(R.GlyphStayFight(s)), "true/outnumber-unknown", "unknown times, two more heroes")
	s.allies = 2
	T.eq(pair(R.GlyphStayFight(s)), "false/not-outnumbering", "even numbers")
	s.allies, s.hp = 3, 0.4
	T.eq(pair(R.GlyphStayFight(s)), "false/low-hp", "low HP")
	s.hp, s.targetDist = 0.8, 1000
	T.eq(pair(R.GlyphStayFight(s)), "false/far", "too far")
	s.targetDist = nil
	T.eq(pair(R.GlyphStayFight(s)), "false/no-hero", "no hero")
end)

T.test("glyph stay: each think attacks something, else re-positions; never stands still", function()
	local R = rules()
	T.eq(R.GlyphStayStep({ fight = true, creep = true, secs = 1, tower = true }), "hero", "a hero we fight first")
	-- Glyphed creeps are targetable (no damage for 3s): attacked from the start.
	T.eq(R.GlyphStayStep({ creep = true, secs = 0.5, tower = true }), "creeps", "0-3s: the creeps")
	T.eq(R.GlyphStayStep({ creep = true, secs = 4, tower = true }), "creeps", "3-7s: the creeps")
	T.eq(R.GlyphStayStep({ creep = false, secs = 4, tower = true }), "hold", "3-7s, no creep: re-position")
	T.eq(R.GlyphStayStep({ creep = false, secs = 7, tower = true }), "tower", "from 7s: the tower")
	T.eq(R.GlyphStayStep({ creep = false, secs = 7, tower = false }), "hold", "a tower it can't attack: re-position")
end)

T.test("glyph stay: the hold spot is behind our creeps, never closer to the tower", function()
	local R = rules()
	-- Tower at the origin, our side straight down (b = 0,-1), our creeps' centre at (0, -500).
	local x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 0)
	T.near(x, 0, 1e-6, "straight behind: x")
	T.near(y, -700, 1e-6, "straight behind: y")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 150)
	T.ok(math.sqrt(x * x + y * y) >= 700 - 1e-6, "to the side: still centre + back from the tower")
	T.ok(math.abs(x) > 100, "to the side: moved sideways")
	-- A centre on the tower's far side of the axis: pulled out to centre + back from the tower.
	x, y = R.GlyphStayHoldPoint(0, 0, 0, 300, 0, -1, 200, 0)
	T.near(math.sqrt(x * x + y * y), 500, 1e-6, "past the tower: out to centre + back")
end)

T.test("glyph wait: edge point stays on the arc toward our fountain", function()
	local R = rules()
	-- Tower at the origin, our fountain straight down (b = 0,-1), radius 1000, arc 0.8 rad.
	local x, y = R.GlyphEdgePoint(0, 0, 0, -400, 0, -1, 1000, 0.8)
	T.near(x, 0, 0.01, "on the line: x")
	T.near(y, -1000, 0.01, "on the line: pushed out to the radius")
	-- A bot on the far side of the tower is put on the arc's end on its side (x > 0), not behind the tower.
	x, y = R.GlyphEdgePoint(0, 0, 500, 500, 0, -1, 1000, 0.8)
	T.near(x, 1000 * math.sin(0.8), 0.01, "arc end x")
	T.near(y, -1000 * math.cos(0.8), 0.01, "arc end y")
	x = R.GlyphEdgePoint(0, 0, -500, 500, 0, -1, 1000, 0.8)
	T.ok(x < 0, "the other side's end")
	-- The bot on the tower itself: straight toward our fountain.
	x, y = R.GlyphEdgePoint(0, 0, 0, 0, 0, -1, 1000, 0.8)
	T.near(y, -1000, 0.01, "zero vector")
	T.eq(R.NearestDistance(0, 0, {}), nil, "no allies")
	T.near(R.NearestDistance(0, 0, { { x = 300, y = 400 }, { x = 0, y = 100 } }), 100, 0.01, "nearest ally")
end)

T.test("glyph wait: side-steps alternate along the edge and keep 300 from waiting allies", function()
	local R = rules()
	local s = { tx = 0, ty = 0, x = 0, y = -1000, bx = 0, by = -1, radius = 1000, step = 250, side = 1, maxAngle = 0.8 }
	-- Side 1 at the bottom of the tower: the tangent (-uy, ux) = (1, 0), so x grows; it stays on the edge.
	local x, y, side, gap = R.GlyphSideStep(s)
	T.ok(x > 200, "stepped along the edge: " .. x)
	T.near(math.sqrt(x * x + y * y), 1000, 0.01, "on the edge")
	T.eq(side, 1, "the way asked")
	T.eq(gap, nil, "no ally")
	-- The next step (caller flips the side) comes back the other way.
	s.x, s.y, s.side = x, y, -side
	local x2 = R.GlyphSideStep(s)
	T.ok(x2 < x - 200, "alternates: " .. x2)
	-- An ally waiting where the step would go: the bot steps the other way.
	s.x, s.y, s.side = 0, -1000, 1
	s.allies = { { x = 250, y = -970 } }
	x, y, side, gap = R.GlyphSideStep(s)
	T.ok(x < 0 and side == -1, "away from the ally: " .. x)
	T.ok(gap >= 300, "300+ from it: " .. gap)
	-- At the arc's end the step that way is no move: it goes back along the arc.
	s.allies = nil
	s.x, s.y = 1000 * math.sin(0.8), -1000 * math.cos(0.8)
	s.side = 1
	x, y, side = R.GlyphSideStep(s)
	T.ok(x < s.x - 100 and side == -1, "turns at the arc's end: " .. x)
	-- Crowded on both sides: the candidate farthest from its nearest ally.
	s.x, s.y, s.side = 0, -1000, 1
	s.allies = { { x = 0, y = -1000 } }
	x, y, side, gap = R.GlyphSideStep(s)
	T.ok(gap ~= nil and gap >= 300 and math.abs(x) > 300, "two steps out when one is too close: " .. x)
	-- Ground that can't be walked (trees, a cliff) is skipped: the step goes the other way.
	s.allies = nil
	s.passable = function(px)
		return px <= 0
	end
	x, y, side = R.GlyphSideStep(s)
	T.ok(x < 0 and side == -1, "around the blocked side: " .. x .. "," .. y)
end)

T.test("glyph wait: exit points keep to walkable ground near the lane (#12, games 089 and 091)", function()
	local R = rules()
	-- Game 091 t=1657 shape: the lane runs back toward +x (b = 1,0), the bot stands north-east of the tower at about
	-- 268 (45 degrees off the lane), trees north of the lane (y >= 300), the edge at 950.
	local s = { tx = 0, ty = 0, x = 190, y = 190, bx = 1, by = 0, radius = 950, lane = { x = 1100, y = -40 } }
	local points = R.GlyphExitPoints(s)
	local kinds = {}
	for i, point in ipairs(points) do
		kinds[i] = point.kind
	end
	T.eq(table.concat(kinds, ","), "own,back,lane,side,side", "not hit: own bearing first, then back along the lane")
	T.near(
		math.atan2(points[1].y, points[1].x),
		R.GLYPH_EXIT_ARC,
		0.001,
		"own bearing kept within 0.35 rad of the lane"
	)
	T.near(math.sqrt(points[1].x ^ 2 + points[1].y ^ 2), 950, 0.01, "on the edge")
	T.near(points[2].x, 950, 0.01, "back: straight along the lane")
	T.ok(points[4].y > 0 and points[5].y < 0, "the arc end on the bot's side first")
	-- The trees beside the lane: the own-bearing point and the arc end there are left out.
	s.passable = function(_, y)
		return y < 300
	end
	points = R.GlyphExitPoints(s)
	kinds = {}
	for i, point in ipairs(points) do
		kinds[i] = point.kind
	end
	T.eq(table.concat(kinds, ","), "back,lane,side", "blocked ground skipped")
	T.ok(points[3].y < 0, "the walkable arc end")
	-- The tower hits the bot (multishot): straight back along the lane first.
	s.passable = nil
	s.towerHit = true
	points = R.GlyphExitPoints(s)
	T.eq(points[1].kind .. "," .. points[2].kind .. "," .. points[3].kind, "back,lane,own", "tower hit: back first")
	-- A bot already on the lane line: its own bearing is the back point, listed once.
	points = R.GlyphExitPoints({ tx = 0, ty = 0, x = 300, y = 10, bx = 1, by = 0, radius = 950 })
	T.eq(points[1].kind, "back", "own = back: no duplicate")
	-- Nothing walkable and no lane point: still somewhere to go (back), and a lane point is always kept.
	points = R.GlyphExitPoints({
		tx = 0,
		ty = 0,
		x = 190,
		y = 190,
		bx = 1,
		by = 0,
		radius = 950,
		passable = function()
			return false
		end,
	})
	T.eq(#points, 1, "one fallback")
	T.eq(points[1].kind, "back", "fallback back")
	s.passable = function()
		return false
	end
	s.towerHit = false
	points = R.GlyphExitPoints(s)
	T.eq(#points, 1, "only the lane point")
	T.eq(points[1].kind, "lane", "the lane is walkable")
end)

T.test("glyph wait: re-path when the walk out gains nothing for 1s", function()
	local R = rules()
	-- Game 091: Wraith King walked from 268 to about 300 and stood against the trees.
	local p = {}
	T.eq(R.GlyphExitStalled(p, 268, 0), false, "start")
	T.eq(R.GlyphExitStalled(p, 300, 0.5), false, "0.5s: too early to tell")
	T.eq(R.GlyphExitStalled(p, 310, 1.0), true, "1s and under 50 gained: next exit point")
	T.eq(R.GlyphExitStalled(p, 320, 1.5), false, "the clock starts again for the next point")
	-- A bot that walks out keeps its point.
	local q = {}
	R.GlyphExitStalled(q, 268, 0)
	T.eq(R.GlyphExitStalled(q, 400, 0.6), false, "gaining")
	T.eq(R.GlyphExitStalled(q, 430, 1.4), false, "0.8s since the last 50 gained")
	T.eq(R.GlyphExitStalled(q, 440, 1.7), true, "stopped gaining for 1.1s")
	-- Game 099 23:12: Earth Spirit slowed to 100 of 300 move speed: 3s to gain, not 1s.
	local slow = {}
	R.GlyphExitStalled(slow, 800, 0, 1 / 3)
	T.eq(R.GlyphExitStalled(slow, 830, 0.5, 1 / 3), false, "slowed: 0.5s")
	T.eq(R.GlyphExitStalled(slow, 835, 1.0, 1 / 3), false, "slowed: 1s")
	T.eq(R.GlyphExitStalled(slow, 838, 1.5, 1 / 3), false, "slowed: 1.5s is no stall")
	T.eq(R.GlyphExitStalled(slow, 840, 2.0, 1 / 3), false, "slowed: 2s")
	T.eq(R.GlyphExitStalled(slow, 840, 2.5, 1 / 3), false, "slowed: 2.5s")
	T.eq(R.GlyphExitStalled(slow, 840, 3.1, 1 / 3), true, "slowed: 3.1s without 50 gained")
	-- Rooted or stunned: the clock starts again; so does a think gap (the push Think did not run).
	local held = {}
	R.GlyphExitStalled(held, 500, 0)
	T.eq(R.GlyphExitStalled(held, 500, 0.5, 0), false, "rooted")
	T.eq(R.GlyphExitStalled(held, 500, 1.2, 0), false, "still rooted at 1.2s")
	T.eq(R.GlyphExitStalled(held, 500, 1.8), false, "free again: 0.6s since the root")
	T.eq(R.GlyphExitStalled(held, 500, 2.3), true, "1.1s without gain after the root")
	local gap = {}
	R.GlyphExitStalled(gap, 500, 0)
	T.eq(R.GlyphExitStalled(gap, 500, 2), false, "2s gap: a stun, not a stall")
	T.eq(R.GlyphExitStalled(gap, 500, 2.5), false, "0.5s after the gap")
end)

T.test("glyph exit: after a stall only a point whose walk keeps the bot as far from the tower (game 099)", function()
	local R = rules()
	-- Tower at 0,0; the bot at 835 along +x (just inside reach + 50). Points on the edge at 950.
	local s = { tx = 0, ty = 0, x = 835, y = 0, distance = 835 }
	T.ok(R.GlyphExitAway(0, 0, 835, 0, 950, 0, 835), "straight out")
	T.ok(R.GlyphExitAway(0, 0, 835, 0, 900, 360, 835), "out and to the side")
	T.ok(not R.GlyphExitAway(0, 0, 835, 0, 0, 950, 835), "across the tower's front: passes closer")
	T.ok(not R.GlyphExitAway(0, 0, 835, 0, -950, 0, 835), "the far side: through the tower")
	local points = {
		{ x = 950, y = 0, kind = "back" },
		{ x = 0, y = 950, kind = "lane" },
		{ x = 900, y = 300, kind = "own" },
	}
	T.eq(R.GlyphExitNext(points, 1, s), 3, "lane skipped, own taken")
	T.eq(R.GlyphExitNext(points, 3, s), 1, "wraps to back")
	T.eq(R.GlyphExitNext({ points[1], points[2] }, 1, s), nil, "none: step straight away")
	local ax, ay = R.GlyphAwayPoint(0, 0, 300, 400, 1, 0, 950)
	T.near(ax, 570, 1e-6, "away x")
	T.near(ay, 760, 1e-6, "away y")
	ax, ay = R.GlyphAwayPoint(0, 0, 0, 0, 0, -1, 950)
	T.near(ay, -950, 1e-6, "on the centre: along the lane")
end)

T.test("glyph helpers: tower tier, time left, fight factor", function()
	local R = rules()
	T.eq(R.TowerTier("npc_dota_badguys_tower1_bot"), 1, "T1")
	T.eq(R.TowerTier("npc_dota_goodguys_tower4"), 4, "T4")
	T.eq(R.TowerTier("npc_dota_goodguys_melee_rax_mid"), nil, "not a tower")
	T.eq(pair(R.GlyphLeft(4.5, 2)), "4.5/modifier", "modifier time read")
	T.eq(pair(R.GlyphLeft(nil, 2)), "5/timer", "7s from first seen")
	T.eq(pair(R.GlyphLeft(nil, 9)), "0/timer", "never negative")
	-- 7.42 tooltip: no multishot for tier 1, so no multiplier (was 2).
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower1_bot", true, 3), 1, "T1 glyphed")
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower2_mid", false, 3), 1, "no Glyph")
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower2_mid", true, 1), 1, "T2, one hero in reach: same damage")
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower3_top", true, 3), 3, "T3, three heroes: each hit")
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower2_mid", true, 9), 6, "at most 6 targets")
	T.eq(R.GlyphTowerFactor("npc_dota_badguys_tower2_mid", true, 0), 1, "at least 1")
end)

T.test(
	"T4 window: through a lane whose T3 is down, ended by base-first's no (live game 56070de 32:57-33:45)",
	function()
		local R = rules()
		-- Dire's top T3 spot, the T4 the bots hit (to=4944,4776) and the live mid T3 (about 229 from Viper at 4150,3883;
		-- approximate) and bottom T3.
		local topSpot = { x = 3087, y = 5690 }
		local t4 = { x = 4944, y = 4776 }
		local midT3 = { x = 4000, y = 3700, reach = 700, lane = 2 }
		local botT3 = { x = 6354, y = 2606, reach = 700, lane = 3 }
		local lanes = {
			{ t3Down = true, spot = topSpot },
			{ t3Down = false, spot = { x = midT3.x, y = midT3.y } },
			{ t3Down = false, spot = { x = botT3.x, y = botT3.y } },
		}
		local s = { lane = 2, lanes = lanes, t4 = t4, liveT3s = { midT3, botT3 } }
		-- The window had picked mid (its T3 at full HP): the route takes top, whose T3 fell.
		T.eq(pair(R.T4WindowRoute(s)), "1/broken-lane", "mid's T3 stands: through top")
		s.lane = 1
		T.eq(pair(R.T4WindowRoute(s)), "1/ok", "the window's lane is the broken one")
		-- No lane with its T3 down: no T4 window.
		lanes[1].t3Down = false
		T.eq(pair(R.T4WindowRoute(s)), "nil/live-t3", "every T3 stands")
		lanes[1].t3Down = true
		-- A live T3 covering the walk from the broken lane's spot to the T4: that lane's barracks first.
		s.liveT3s = { midT3, botT3, { x = 4015, y = 5233, reach = 700 } }
		T.eq(pair(R.T4WindowRoute(s)), "1/barracks", "the walk is covered: barracks first")
		-- Two broken lanes: the window's own first, else the nearest.
		s.liveT3s = { botT3 }
		lanes[2] = { t3Down = true, spot = { x = midT3.x, y = midT3.y }, dist = 3000 }
		lanes[1].dist = 500
		s.lane = 3
		T.eq(pair(R.T4WindowRoute(s)), "1/broken-lane", "the nearest broken lane")
		-- Reach: Viper at 4150,3883 stood inside the mid T3's reach + 200; the T4 itself is outside it.
		T.ok(R.InTowerReach(4150, 3883, { midT3 }, R.T4_ROUTE_MARGIN) ~= nil, "Viper under the mid T3")
		T.eq(R.InTowerReach(t4.x, t4.y, { midT3 }, R.T4_ROUTE_MARGIN), nil, "the T4 is out of the mid T3's reach")
		-- The approach 600 from the T4 toward the top T3 spot is clear of the mid T3; the old one toward our fountain is not.
		local ax, ay = R.PointToward(t4.x, t4.y, topSpot.x, topSpot.y, 600)
		T.eq(R.InTowerReach(ax, ay, { midT3 }, R.T4_ROUTE_MARGIN), nil, "approach from the top spot: clear")
		local fx, fy = R.PointToward(t4.x, t4.y, -7000, -6500, 600)
		T.ok(
			R.InTowerReach(fx, fy, { midT3 }, R.T4_ROUTE_MARGIN) ~= nil,
			"approach toward our fountain: under the mid T3"
		)
		-- The end: base-first's no (33:18 `fits=false why=short need=24 window=7`), or no broken lane; a raw read does not.
		T.eq(R.T4WindowEnd({ fits = false, why = "short" }, "broken-lane"), "short", "short ends it")
		T.eq(R.T4WindowEnd({ fits = false, why = "raw" }, "ok"), nil, "a raw read does not")
		T.eq(R.T4WindowEnd({ fits = true, why = "fits" }, "ok"), nil, "fits: the window runs")
		T.eq(R.T4WindowEnd(nil, "live-t3"), "live-t3", "no broken lane")
		T.eq(R.T4WindowEnd(nil, "ok"), nil, "no base-first in the build")
		-- The pull-out: deeper than the spot, not there yet, within the pull time.
		T.ok(R.T4PullOut({ age = 2, toSpot = 1500, toT4 = 300, spotToT4 = 2070 }), "under the T4: pull out")
		T.ok(not R.T4PullOut({ age = 2, toSpot = 300, toT4 = 1900, spotToT4 = 2070 }), "at the spot")
		T.ok(not R.T4PullOut({ age = 2, toSpot = 1500, toT4 = 2500, spotToT4 = 2070 }), "not deeper than the spot")
		T.ok(not R.T4PullOut({ age = 9, toSpot = 1500, toT4 = 300, spotToT4 = 2070 }), "the pull time is over")
	end
)

T.test("glyph edge: the slot picks a spot on the lane's arc, it does not turn the arc (cursor review A.1)", function()
	local R = rules()
	-- Tower at the origin, our side along +x (the lane axis), edge 970, the bot at the lane exit point.
	local radius = 970
	local function angleOf(x, y)
		return math.atan2(y, x)
	end
	for slot = 1, 5 do
		local x, y = R.GlyphSlotGoal(0, 0, radius, 0, 1, 0, slot, radius, 0)
		T.ok(x ~= nil, "slot " .. slot .. " has a spot")
		T.near(math.sqrt(x * x + y * y), radius, 1e-6, "slot " .. slot .. " on the edge")
		T.near(angleOf(x, y), R.GlyphSlotAngle(slot), 1e-9, "slot " .. slot .. " at its angle off the lane")
		T.ok(math.abs(angleOf(x, y)) <= R.GLYPH_EDGE_ARC + 1e-9, "slot " .. slot .. " inside the lane's arc")
		-- The spot is already inside the arc: the edge clamp keeps it, so the side-step starts from it.
		local ex, ey = R.GlyphEdgePoint(0, 0, x, y, 1, 0, radius, R.GLYPH_EDGE_ARC)
		T.near(ex, x, 1e-6, "slot " .. slot .. " kept by the edge clamp (x)")
		T.near(ey, y, 1e-6, "slot " .. slot .. " kept by the edge clamp (y)")
	end
	-- The arc around the unturned lane axis: a bot far to one side is clamped at 0.8 rad, never 1.6 (c489a972 turned
	-- the axis by the slot angle, so slot 5's arc end sat 0.8 + 0.8 rad off the lane, beside the tower).
	local cx, cy = R.GlyphEdgePoint(0, 0, 0, 970, 1, 0, radius, R.GLYPH_EDGE_ARC)
	T.near(angleOf(cx, cy), R.GLYPH_EDGE_ARC, 1e-9, "arc end at 0.8 rad off the lane")
	-- The back exit is straight back along the lane for every slot.
	local points = R.GlyphExitPoints({ tx = 0, ty = 0, x = 300, y = 0, bx = 1, by = 0, radius = 968, towerHit = true })
	T.eq(points[1].kind, "back", "tower hit: back first")
	T.near(points[1].y, 0, 1e-9, "back is on the lane axis")
	-- Slots 2 and 4 (0.4 rad either side) are further apart than the spread at this edge.
	local x2, y2 = R.GlyphSlotGoal(0, 0, radius, 0, 1, 0, 2, radius, 0)
	local x4, y4 = R.GlyphSlotGoal(0, 0, radius, 0, 1, 0, 4, radius, 0)
	T.ok(math.sqrt((x2 - x4) ^ 2 + (y2 - y4) ^ 2) > R.GLYPH_SPREAD, "slots 2 and 4 spread")
	-- A walk from one end of the arc to the other dips back into the reach (reach 868: edge 968, chord 1.6 rad comes
	-- within 968 * cos(0.8) = 674 of the tower): no slot spot then.
	local fromX, fromY = 968 * math.cos(-0.8), 968 * math.sin(-0.8)
	T.eq(R.GlyphSlotGoal(0, 0, fromX, fromY, 1, 0, 5, 968, 868 + 50), nil, "walk across the arc: no slot spot")
	-- A short walk to the neighbouring slot stays out: 0.4 rad chord, 968 * cos(0.2) = 949 from the tower.
	local nearX = R.GlyphSlotGoal(0, 0, fromX, fromY, 1, 0, 2, 968, 868 + 50)
	T.ok(nearX ~= nil, "walk to the next slot: a spot")
	-- The real start: the bot leaves the exit branch at reach + 50 (918, reach 868), on a bearing within the exit arc
	-- (0, +-0.35). A straight walk to slots 1 and 5 from there cuts into the reach, so the walk goes along the edge in
	-- steps (GlyphSlotStep): each step stays out past reach + 25, inside the arc, and every slot is reached.
	local reach = 868
	for _, start in ipairs({ 0, 0.35, -0.35 }) do
		for slot = 1, 5 do
			local x, y = (reach + 55) * math.cos(start), (reach + 55) * math.sin(start)
			local done, steps = false, 0
			while not done and steps < 10 do
				local gx, gy, arrived = R.GlyphSlotStep(0, 0, x, y, 1, 0, slot, reach + 100)
				done = arrived
				if not arrived then
					local label = string.format("start %.2f slot %d step %d", start, slot, steps + 1)
					T.ok(
						R.PointToSegment(0, 0, x, y, gx, gy) >= reach + 25,
						label .. ": the walk stays out of the reach"
					)
					T.ok(
						math.abs(R.GlyphBearing(0, 0, gx, gy, 1, 0)) <= R.GLYPH_EDGE_ARC + 1e-9,
						label .. ": in the arc"
					)
					x, y = gx, gy
				end
				steps = steps + 1
			end
			T.ok(done, string.format("start %.2f slot %d: reached in %d steps", start, slot, steps))
			T.near(R.GlyphBearing(0, 0, x, y, 1, 0), R.GlyphSlotAngle(slot), 0.05, "at the slot's angle")
		end
	end
	-- The straight walk from the same start to slot 5 would dip into the reach: the reason for the steps.
	T.eq(
		R.GlyphSlotGoal(0, 0, reach + 55, 0, 1, 0, 5, reach + 100, reach + 25),
		nil,
		"straight to slot 5: in the reach"
	)
end)

T.test("glyph edge: each team slot stands on its own angle (game 092 spread=54)", function()
	local R = rules()
	T.near(R.GlyphSlotAngle(1), -0.8, 1e-9, "slot 1")
	T.near(R.GlyphSlotAngle(3), 0, 1e-9, "slot 3, the lane")
	T.near(R.GlyphSlotAngle(5), 0.8, 1e-9, "slot 5")
	T.near(R.GlyphSlotAngle(2) - R.GlyphSlotAngle(1), 0.4, 1e-9, "neighbours differ")
	-- At an edge of about 970, 0.4 rad is about 380, past the 300 spread.
	T.ok(970 * (R.GlyphSlotAngle(2) - R.GlyphSlotAngle(1)) > R.GLYPH_SPREAD, "further apart than the spread")
end)

-- #324 (game 097, 25:53-26:05): a bottom-lane base push chased under a T4 and stepped out of the mid T3 into mid.
T.test("base push: no chase under a T4 or another lane's T3, and step out toward our lane", function()
	local R = rules()
	local s = {
		towerTier = 4,
		targetToTower = 300,
		pathToTower = 300,
		towerRange = 700,
		botToTarget = 900,
		botToTower = 600,
		towerHp = 1,
		advantage = true,
		killTime = 6,
		surviveTime = 20,
	}
	T.eq(pair(R.HitHeroBehindTower(s)), "true/t4", "game 097: Zeus under a T4, 6s to kill")
	s.killTime = 2
	T.eq(pair(R.HitHeroBehindTower(s)), "false/advantage", "a quick kill is still taken")
	s.towerTier, s.otherLane, s.killTime = 3, true, 6
	T.eq(pair(R.HitHeroBehindTower(s)), "true/other-lane-tower", "another lane's T3")
	s.otherLane = false
	T.eq(pair(R.HitHeroBehindTower(s)), "false/advantage", "the pushed lane's own T3: as before")
	s.towerHp = 0.2
	T.eq(pair(R.HitHeroBehindTower(s)), "false/tower-low", "a tower under 25%, the kill first")
	s.killTime, s.surviveTime = 10.6, 7.6
	T.eq(pair(R.HitHeroBehindTower(s)), "true/slow-kill", "game 098 t=1445: Zeus, kill 10.6 against survive 7.6")
	s.towerHp, s.killTime, s.surviveTime = 1, 6, 20
	-- Step out of the Dire mid T3 (4276,3324 area) toward our bottom lane front, away from the bottom T3.
	local tower = { x = 4000, y = 3500 }
	local x, y, why = R.StepOutPoint(
		tower,
		900,
		{ x = 4276, y = 3324 },
		{ x = 5500, y = 1000 },
		{ x = -7000, y = -6500 },
		{}
	)
	T.eq(why, "lane", "toward the lane front")
	T.ok(y < 3500 and x > 4000, "down and right, toward the bottom lane")
	-- The lane point inside another tower's reach: the next candidate.
	local others = { { x = 4400, y = 2700, reach = 700 } }
	x, y, why = R.StepOutPoint(
		tower,
		900,
		{ x = 3300, y = 3900 },
		{ x = 5500, y = 1000 },
		{ x = -7000, y = -6500 },
		others
	)
	T.eq(why, "radial", "lane point covered: straight out from the bot's side")
	x, y, why = R.StepOutPoint(
		tower,
		900,
		{ x = 4500, y = 4300 },
		{ x = 5500, y = 1000 },
		{ x = -7000, y = -6500 },
		others
	)
	T.eq(why, "fountain", "the bot past the tower: its side is not ours")
	local all = { { x = 0, y = 0, reach = 99999 } }
	x, y, why = R.StepOutPoint(tower, 900, { x = 4500, y = 4300 }, { x = 5500, y = 1000 }, nil, all)
	T.eq(why, "lane-covered", "all covered: the lane point anyway")
	-- Game 098 t=1446: Dire's lane front at the Radiant bottom T2 (-250,-6050); the lane point went south, past it.
	local t2 = { x = -250, y = -6050 }
	local direFountain = { x = 7000, y = 6400 }
	x, y, why = R.StepOutPoint(t2, 900, { x = -181, y = -6194 }, { x = -300, y = -6900 }, direFountain, {})
	T.eq(why, "fountain", "lane and radial points past the tower: toward our fountain")
	T.ok(x > -250 and y > -6050, "up and right, Dire's side")
	x, y, why = R.StepOutPoint(t2, 900, { x = 200, y = -5800 }, { x = -300, y = -6900 }, direFountain, {})
	T.eq(why, "radial", "the bot's own side is ours")
end)

T.test("step-out: a ring point, then the fountain line, when all three are covered (#324, game 110 33:18)", function()
	local R = rules()
	-- Game 110 t=1998: Earth Spirit at 4705,4637 under the Dire T4 at 4944,4776; the lane point 4291,4157 stood in
	-- another tower's reach. The other T4 and the mid T3 places here are approximate (not read from game data).
	local t4 = { x = 4944, y = 4776 }
	local others = { { x = 5280, y = 4432, reach = 700 }, { x = 4262, y = 3779, reach = 700 } }
	local bot = { x = 4705, y = 4637 }
	local x, y, why = R.StepOutPoint(t4, 900, bot, { x = 2985, y = 2919 }, { x = -7000, y = -6500 }, others)
	T.eq(why, "ring", "lane, radial and fountain points covered: the ring")
	for _, other in ipairs(others) do
		local dx, dy = x - other.x, y - other.y
		T.ok(dx * dx + dy * dy > 900 * 900, "the ring point is outside every other tower's reach + 200")
	end
	T.near(math.sqrt((x - t4.x) ^ 2 + (y - t4.y) ^ 2), 900, 1, "at the safe distance")
	T.ok((x - t4.x) * (-7000 - t4.x) + (y - t4.y) * (-6500 - t4.y) > 0, "on our side of the tower")
	-- Every ring covered: along the fountain line until clear.
	x, y, why = R.StepOutPoint(
		{ x = 0, y = 0 },
		900,
		{ x = 100, y = 0 },
		nil,
		{ x = -10000, y = 0 },
		{ { x = 0, y = 0, reach = 1500 } }
	)
	T.eq(why, "fountain-walk", "the ring is covered")
	local _, _, blockedWhy = R.StepOutPoint(
		t4,
		900,
		bot,
		{ x = 2985, y = 2919 },
		{ x = -7000, y = -6500 },
		others,
		function()
			return false
		end
	)
	T.eq(blockedWhy, "lane-covered", "no walkable ring or line point: the first covered point as before")
	T.near(x, -1800, 1, "the first clear step past 1700")
	T.near(y, 0, 1, "on the fountain line")
end)

T.test("gather act: hit the wave on a waiting bot, farm a camp at the gather, else wait (game 099 21:18)", function()
	local R = rules()
	-- Game 099 t=1292-1313: Templar Assassin at 0.90-0.54 HP, 2-3 Radiant creeps on her, no enemy hero, no tower.
	local s = { heroesNear = 0, creepsOnMe = 3, underTower = false, hp = 0.9, toDie = 30 }
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "the wave on her: hit it")
	s.hp = 0.3
	T.eq(pair(R.GatherAct(s)), "wait/low", "too hurt to trade")
	s.hp, s.toDie = 0.9, 4
	T.eq(pair(R.GatherAct(s)), "wait/low", "the creeps kill her in 4s")
	s.toDie, s.underTower = 30, true
	T.eq(pair(R.GatherAct(s)), "wait/tower", "under their tower: step out")
	s.underTower, s.heroesNear = false, 1
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "an enemy hero near: the push's hero rules")
	-- Nothing on it.
	s.heroesNear, s.creepsOnMe = 0, 0
	T.eq(pair(R.GatherAct(s)), "nil/none", "a push with nothing on it: its usual step")
	s.gathering, s.camp = true, true
	T.eq(pair(R.GatherAct(s)), "camp/camp", "at the gather with a camp near: farm it")
	s.camp = false
	T.eq(pair(R.GatherAct(s)), "nil/none", "no camp: wait at the spot")
end)

T.test("gather act: a wait holds 2s and resumes the creeps only above 9s (game 100 t=2804-2816)", function()
	local R = rules()
	-- Spirit Breaker: toDie 5.5 (wait), then 7.6 with fewer creeps on him (was creeps: the walk back in).
	local s = { heroesNear = 0, creepsOnMe = 6, underTower = false, hp = 0.92, toDie = 5.5 }
	T.eq(pair(R.GatherAct(s)), "wait/low", "the first wait")
	s.creepsOnMe, s.toDie, s.waitAge = 4, 7.6, 0.5
	T.eq(pair(R.GatherAct(s)), "wait/low", "7.6s is not enough to go back in while waiting")
	s.toDie = 11.5
	T.eq(pair(R.GatherAct(s)), "wait/hold", "safe again, but the hold runs 2s")
	s.waitAge = 2.5
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "after the hold, above 9s: hit the wave")
	-- Out of the creeps' range during the hold: stand there.
	s.creepsOnMe, s.waitAge = 0, 1
	T.eq(pair(R.GatherAct(s)), "wait/hold", "nothing on it, hold running: no walk back in")
	s.waitAge = 2.5
	T.eq(pair(R.GatherAct(s)), "nil/none", "hold over: the push's usual step")
	-- Not waiting: the 6s line as before.
	s.creepsOnMe, s.toDie, s.waitAge = 3, 7.6, nil
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "not waiting: 7.6s is enough")
	s.underTower, s.waitAge = true, 0.5
	T.eq(pair(R.GatherAct(s)), "wait/tower", "under a tower first")
end)

T.test("window lane: a barracks lane costs half; Aegis grace; our-deaths end label (#324, game 100)", function()
	local R = rules()
	T.eq(R.LaneTargetFactor("npc_dota_badguys_melee_rax_mid"), 0.5, "melee barracks")
	T.eq(R.LaneTargetFactor("npc_dota_badguys_range_rax_bot"), 0.5, "ranged barracks")
	T.eq(R.LaneTargetFactor("npc_dota_badguys_tower3_top"), 1, "a T3")
	T.eq(R.LaneTargetFactor(nil), 1, "no target")
	-- t=3112-3115: the read flickered while Dark Willow reincarnated.
	T.ok(R.AegisHeld(true, 3112, nil), "seen now")
	T.ok(R.AegisHeld(false, 3115, 3111), "4s after the last sighting: still held")
	T.ok(not R.AegisHeld(false, 3118, 3111), "7s after: gone")
	T.ok(not R.AegisHeld(false, 3112, nil), "never seen")
	-- t=1732: the Aegis window ended with alive=3/2 (dead=3 deadLong=2).
	local s = { aegis = true, alliesAlive = 3, enemiesAlive = 2, dead = 3, deadLong = 2, now = 1732, enemyHeroes = 5 }
	T.eq(R.Advantage(s), nil, "no window with 3 of ours alive")
	T.ok(R.AdvantageLostToOurDeaths(s, 5), "our deaths ended it")
	-- t=2046: a dead2 window that ended when one of theirs came back (dead=1, all of ours alive).
	s = { alliesAlive = 5, enemiesAlive = 3, dead = 1, deadLong = 0, now = 2046, enemyHeroes = 5 }
	T.ok(not R.AdvantageLostToOurDeaths(s, 5), "their respawn")
	s.alliesAlive = 4
	T.ok(not R.AdvantageLostToOurDeaths(s, 5), "dead=1 opens no window even with 5 alive: still a respawn")
	s.baseThreat, s.dead = true, 3
	T.ok(not R.AdvantageLostToOurDeaths(s, 5), "base threat is its own label")
end)

T.test("long window: the heroes on their high ground keep the lane (#324, live game 7132d75 64:25-64:55)", function()
	local R = rules()
	T.ok(R.IsLongWindow(1, 76), "one alive, 76s to the first respawn: long")
	T.ok(not R.IsLongWindow(2, 76), "two alive: not long")
	T.ok(not R.IsLongWindow(1, 30), "30s left: not long")
	T.ok(not R.IsLongWindow(nil, 76), "no read")
	-- t=3870: Templar Assassin 1649 from Radiant's T4 (`base-first ... dist=1649 need=31 window=76`), alive 5/1; Dazzle
	-- dying beside her (t=3862 `dazzle ... at=-4056,-3881 hp=0.00`), the rest of Dire across the map.
	local members = {
		{ x = 1649, y = 0, speed = 400, hp = 1.0 },
		{ x = 1500, y = 300, speed = 300, hp = 0.01 },
		{ x = 9000, y = 3000, speed = 300, hp = 0.4 },
		{ x = 9500, y = 2500, speed = 300, hp = 0.9 },
		{ x = 9200, y = 2800, speed = 300, hp = 0.8 },
	}
	local here = R.HereGroup(members, 0, 0)
	T.eq(here.n, 2, "TA and Dazzle are there")
	T.eq(here.ready.n, 1, "only TA is ready")
	T.near(here.ready.avgHp, 1.0, 1e-9, "her HP")
	T.near(here.ready.eta, (1649 - 700) / 400, 1e-6, "her walk")
	T.eq(R.HereGroup({}, 0, 0).n, 0, "nobody")
	local gate = {
		why = "dead3",
		targetHg = true,
		alive = 5,
		avgHp = 0.62,
		minHp = 0.01,
		far = 5,
		eta = 30,
		respawnLeft = 98,
		here = here,
		need = 31,
		enemiesAlive = 1,
		firstLeft = 76,
	}
	T.eq(select(2, R.DeadWindowTarget(gate)), "here", "long window: judged by TA (Dazzle goes home), 2s + 31s fit 76s")
	-- t=3865: the same gate at alive 5/2 (dead2, not long): the whole team is judged, as before (the swap to bot).
	gate.why, gate.enemiesAlive = "dead2", 2
	T.eq(select(2, R.DeadWindowTarget(gate)), "hg-not-ready", "not long, no restart: the team-wide gate")
	-- A restart on her lane, not long: every hero there is judged (Dazzle too), and only with as many there as alive.
	gate.restartKept = true
	T.eq(select(2, R.DeadWindowTarget(gate)), "hg-not-ready", "restart: Dazzle at 0.01 there holds it")
	local alone = R.HereGroup({ members[1] }, 0, 0)
	gate.here = alone
	T.eq(select(2, R.DeadWindowTarget(gate)), "hg-not-ready", "restart: one of ours there, two of theirs alive")
	gate.enemiesAlive, gate.firstLeft = 1, 30
	T.eq(select(2, R.DeadWindowTarget(gate)), "here", "restart: TA there, one alive, 2s + 31s fit the 98s")
	gate.here, gate.restartKept, gate.why, gate.firstLeft = here, nil, "dead3", 76
	gate.need = 75
	T.eq(select(2, R.DeadWindowTarget(gate)), "hg-not-ready", "75s to fall + her 2s walk do not fit 76s")
	gate.need = nil
	T.eq(select(2, R.DeadWindowTarget(gate)), "here", "unknown fall time: the 10s tower time")
	members[1].hp = 0.2
	gate.here = R.HereGroup(members, 0, 0)
	T.eq(select(2, R.DeadWindowTarget(gate)), "hg-not-ready", "nobody ready there: the team-wide gate")
	gate.targetHg = false
	T.eq(select(2, R.DeadWindowTarget(gate)), "outer", "an outer tower is not gated")
	-- The lane: mid (TA there, its target passed "here") over the bot T2 at 22% with a 36s walk.
	local lanes = {
		[2] = { why = "here", here = 1, eta = 30 },
		[3] = { why = "outer", here = 0, eta = 36 },
	}
	T.eq(R.LongWindowLane({ lanes = lanes, current = 2 }), 2, "mid kept")
	local lane, why = R.LongWindowLane({ lanes = lanes, current = 3 })
	T.eq(lane, 2, "the window swapped to bot goes back to mid")
	T.eq(why, "long-window", "why")
	lanes[3].here, lanes[3].eta = 3, 5
	T.eq(select(2, R.LongWindowLane({ lanes = lanes, current = 3 })), "group-there", "three of ours at the T2, 5s")
	lanes[3].eta = 20
	T.eq(R.LongWindowLane({ lanes = lanes, current = 3 }), 2, "the same three 20s away: mid")
	T.eq(R.LongWindowLane({ lanes = { [3] = lanes[3] }, current = 3 }), nil, "no lane with heroes on the high ground")
	-- The restart at t=3863-3865 (end, start 2s later) and the game 100 Aegis flicker.
	T.eq(R.WindowRestart({ lastLane = 2, ago = 2, standing = true, here = 1 }), "restart-kept", "2s, TA there")
	T.eq(R.WindowRestart({ lastLane = 2, ago = 10, standing = true, here = 1 }), "restart-kept", "10s, TA there")
	T.eq(R.WindowRestart({ lastLane = 2, ago = 10, standing = true, here = 0 }), "restart-repick", "10s, nobody")
	T.eq(R.WindowRestart({ lastLane = 2, ago = 3, standing = true, here = 0 }), "restart-kept", "within 5s")
	T.eq(R.WindowRestart({ lastLane = 2, ago = 3, standing = false, here = 1 }), "restart-repick", "target fell")
	T.eq(R.WindowRestart({ lastLane = 2, ago = 20, standing = true, here = 1 }), nil, "too old: a new window")
	T.eq(R.WindowRestart({ ago = 2, standing = true }), nil, "no old lane")
	-- hg-gather's need: one in a long window.
	local need = { window = true, dead = 3, why = "dead3", enemiesAlive = 1, firstLeft = 74 }
	T.eq(R.HgGatherNeed(need), 1, "long window: one hero goes up")
	need.enemiesAlive = 2
	T.eq(R.HgGatherNeed(need), 2, "two alive: two")
	need.enemiesAlive, need.firstLeft = 1, 30
	T.eq(R.HgGatherNeed(need), 2, "30s left: two")
	T.eq(R.HgGatherNeed({ window = true, dead = 0, why = "keep", enemiesAlive = 3 }), 2, "a kept window: two")
	T.eq(R.HgGatherNeed({ window = true, dead = 0, why = "aegis", enemiesAlive = 5 }), 3, "Aegis only: three")
	T.eq(R.HgGatherNeed({ window = false, enemiesAlive = 1, firstLeft = 74 }), 3, "no window: three")
	T.near(R.FallSeconds(1029, 1029), 5, 1e-9, "its own HP in 5s")
	T.eq(R.FallSeconds(2600, 0), nil, "no damage read")
end)

T.test("glyph stall: straight away only inside the reach while hit (game 100 t=1389)", function()
	local R = rules()
	T.ok(R.GlyphStallAway(726, 868, true), "Keeper of the Light: stalled at 726, hit")
	T.ok(not R.GlyphStallAway(726, 868, false), "not hit: the next exit point")
	T.ok(not R.GlyphStallAway(900, 868, true), "outside the reach: the next exit point")
	T.ok(not R.GlyphStallAway(nil, 868, true), "no distance")
end)

T.test("game 101: finish block, T4 window, gather lane margin, pull-out, push step hold", function()
	local R = rules()
	-- Finish block (game 101 t=953-955: Earth Spirit re-latched 2s after a drop for enemies).
	T.eq(R.FinishBlockSeconds("enemies"), 5, "a drop for enemies blocks 5s")
	T.eq(R.FinishBlockSeconds("low-hp"), 5, "a drop at low HP blocks 5s")
	T.eq(R.FinishBlockSeconds("slow"), 0, "a slow drop does not block")
	T.eq(R.FinishBlockSeconds("fell"), 0, "a fallen tower does not block")
	-- T4 window targets (game 101 t=1499: lane-done to badguys_tower3_bot in a T4 window).
	T.ok(R.T4WindowAllows("npc_dota_badguys_tower4", 1), "a T4")
	T.ok(R.T4WindowAllows("npc_dota_badguys_fort", 1), "the Ancient")
	T.ok(R.T4WindowAllows("npc_dota_badguys_melee_rax_bot", 0.8), "a barracks that took hits")
	T.ok(not R.T4WindowAllows("npc_dota_badguys_melee_rax_bot", 1), "a full barracks: no")
	T.ok(not R.T4WindowAllows("npc_dota_badguys_tower3_bot", 0.5), "another lane's T3: no")
	T.ok(not R.T4WindowAllows("npc_dota_badguys_tower2_top", 0.2), "an outer tower: no")
	T.ok(R.IsT4Name("npc_dota_goodguys_tower4") and not R.IsT4Name("npc_dota_goodguys_tower3_mid"), "T4 names")
	-- An advantage chase in a T4 window only near a T4 (game 101 t=1496-1498, Spirit Breaker).
	local s = {
		targetToTower = 500,
		towerRange = 700,
		botToTarget = 900,
		botToTower = 400,
		towerHp = 1,
		advantage = true,
		killTime = 3,
		surviveTime = 5,
	}
	T.eq(select(2, R.HitHeroBehindTower(s)), "advantage", "no T4 window: the advantage take")
	s.t4WindowDist = 900
	local skip, why = R.HitHeroBehindTower(s)
	T.ok(skip, "T4 window, the hero 900 from the T4: skip")
	T.eq(why, "t4-window", "why")
	s.t4WindowDist = 500
	T.eq(select(2, R.HitHeroBehindTower(s)), "advantage", "within 600 of the T4: taken")
	-- Gather lane: the window lane and the kept lane hold unless another lane has 2 more (game 101 t=1878-1916).
	local lane, laneWhy = R.HgGatherLane({ counts = { 1, 2, 0 }, advLane = 1 })
	T.eq(lane, 1, "one more ally elsewhere: the window lane stays")
	T.eq(laneWhy, "adv-lane", "adv-lane")
	T.eq(R.HgGatherLane({ counts = { 1, 3, 0 }, advLane = 1 }), 2, "two more: the lane with the allies")
	T.eq(R.HgGatherLane({ counts = { 2, 1, 0 }, kept = 2, advLane = 1 }), 2, "the kept pick holds against one more")
	T.eq(R.HgGatherLane({ counts = { 3, 1, 0 }, kept = 2, advLane = 1 }), 1, "the kept pick loses to two more")
	-- Pull-out of a lone bot (game 101 t=1916: Death Prophet alone at the spot when the window ended).
	local function pull(over)
		local p = {
			alliesNear = 1,
			spotDist = 339,
			windowOn = false,
			windowWasOn = true,
			enemiesAlive = 3,
			enemiesAliveAtStart = 2,
		}
		for k, v in pairs(over or {}) do
			p[k] = v
		end
		return { R.HgPullOut(p) }
	end
	T.eq(pull()[2], "window-end", "alone, the window ended: pull out")
	T.eq(pull({ windowOn = true })[2], "respawn", "window on, an enemy back alive: pull out")
	T.eq(pull({ windowOn = true, enemiesAlive = 2 })[1], false, "window on, same enemies: stay")
	T.eq(pull({ alliesNear = 2 })[1], false, "an ally with it: no pull")
	T.eq(pull({ spotDist = 5000 })[1], false, "far from the spot: no pull")
	T.eq(pull({ windowOn = true, enemiesAlive = 2, gaveUp = true })[2], "gave-up", "the gather gave up: pull out")
	T.eq(pull({ windowWasOn = false, enemiesAlive = 2 })[1], false, "no window when it gathered (all-alive push): stay")
	T.eq(pull({ windowWasOn = false })[2], "respawn", "no window, but an enemy back alive: pull out")
	-- Push step hold (game 101 t=1109-1120: steps alternated every few seconds at the T4 with no enemy near).
	local function hold(over)
		local h = { age = 0.5, order = "move" }
		for k, v in pairs(over or {}) do
			h[k] = v
		end
		return select(2, R.StepHold(h))
	end
	T.eq(hold(), "hold", "0.5s in, nothing changed: hold")
	T.eq(hold({ age = 2 }), "done", "2s: done")
	T.eq(hold({ heroNear = true }), "hero", "an enemy hero near")
	T.eq(hold({ hit = true }), "hit", "hit by a hero or tower")
	T.eq(hold({ hpDrop = 0.1 }), "hp", "HP dropped")
	T.eq(hold({ targetGone = true }), "target", "the push target fell")
	T.eq(hold({ unitOk = false, order = "attack" }), "unit", "the attacked unit is gone")
	T.eq(hold({ reached = true }), "reached", "the move arrived")
	T.eq(hold({ creepHit = true }), "creeps", "creeps hit a walking bot")
	T.eq(hold({ creepHit = true, order = "attack", unitOk = true }), "hold", "an attack holds under creep hits")
end)

T.test("game 102: fort window takes only the Ancient, a kept window at their Ancient", function()
	local R = rules()
	-- t=1827: the window target became badguys_fort and the pushers went for badguys_tower3_top 1700 away.
	local function allows(s)
		return select(2, R.FortWindowAllows(s))
	end
	T.eq(allows({ name = "npc_dota_badguys_fort", ancientOpen = true }), "fort", "the Ancient")
	T.eq(allows({ name = "npc_dota_badguys_tower3_top", ancientOpen = true }), "skip", "a T3 out of the way: no")
	T.eq(allows({ name = "npc_dota_badguys_fillers", ancientOpen = true }), "skip", "a filler: no")
	T.eq(allows({ name = "npc_dota_badguys_tower3_top", ancientOpen = false }), "backdoor", "Ancient protected: yes")
	T.eq(
		allows({ name = "npc_dota_badguys_tower3_top", ancientOpen = true, blocksPath = true }),
		"blocks",
		"in the way"
	)
	T.ok(R.IsFortName("npc_dota_goodguys_fort") and not R.IsFortName("npc_dota_goodguys_tower4"), "fort names")
	-- Rounded positions: the Ancient at 5500,4900; Lina stood at 4368,4231 at t=1827 with the top T3 behind her.
	T.ok(not R.BlocksPath(4368, 4231, 5500, 4900, 3000, 5700, 700), "a T3 behind the hero does not block")
	T.ok(R.BlocksPath(2000, 5800, 5500, 4900, 3000, 5700, 700), "a T3 on the walk from the top lane blocks")
	T.ok(not R.BlocksPath(2000, 5800, 5500, 4900, 3000, 3500, 700), "a tower 2000 off the walk does not")
	T.ok(not R.BlocksPath(4000, 4000, 4000, 4000, 4100, 4100, 700), "already at the Ancient: nothing blocks")
	-- t=1835: advantage-end why=respawn with alive=5/2 (dead=1: KillWindow leaves out the ones 5s from respawn).
	local s = {
		wasOpen = true,
		alliesAlive = 5,
		enemiesAlive = 2,
		ancientOpen = true,
		alliesNearAncient = 3,
	}
	T.ok(R.AdvantageKeep(s), "5/2 at the open Ancient: kept")
	s.enemiesAlive = 3
	T.ok(R.AdvantageKeep(s), "5/3: kept")
	s.enemiesAlive = 4
	T.ok(not R.AdvantageKeep(s), "5/4 (t=1840): ends")
	s.enemiesAlive = 2
	s.wasOpen = false
	T.ok(not R.AdvantageKeep(s), "no window open: never opens one")
	s.wasOpen = true
	s.baseThreat = true
	T.ok(not R.AdvantageKeep(s), "our base threatened: ends")
	s.baseThreat = nil
	s.ancientOpen = false
	T.ok(not R.AdvantageKeep(s), "Ancient invulnerable: ends")
	s.ancientOpen = true
	s.alliesNearAncient = 1
	T.ok(not R.AdvantageKeep(s), "one hero at the Ancient: ends")
end)

T.test("heal-trip hold: wipe and dead3 windows keep the bot at the push (game 102 t=1805)", function()
	local R = rules()
	-- t=1805: `heal-trip hp=0.29 foes=0 allies=3` in a wipe window with 20s of respawn left.
	local s = { why = "wipe", left = 20, enemiesNear = 0, alliesNear = 3 }
	local hold, why = R.HealTripHold(s)
	T.ok(hold, "wipe, 20s left, allies near: held")
	T.eq(why, "wipe", "why wipe")
	T.eq(select(2, R.HealTripHold({ why = "dead3+aegis", left = 30, enemiesNear = 0, alliesNear = 1 })), "dead3")
	T.eq(select(2, R.HealTripHold({ why = "wipe+aegis", left = nil, enemiesNear = 0, alliesNear = 1 })), "wipe")
	T.ok(not R.HealTripHold({ why = "dead2", left = 30, enemiesNear = 0, alliesNear = 3 }), "dead2: the trip goes")
	T.ok(not R.HealTripHold({ why = "aegis", left = 30, enemiesNear = 0, alliesNear = 3 }), "aegis: the trip goes")
	T.ok(not R.HealTripHold({ why = "keep", left = 30, enemiesNear = 0, alliesNear = 3 }), "kept window: the trip goes")
	T.ok(not R.HealTripHold({ why = nil, left = 30, enemiesNear = 0, alliesNear = 3 }), "no window")
	T.ok(not R.HealTripHold({ why = "wipe", left = 5, enemiesNear = 0, alliesNear = 3 }), "window about to end")
	T.ok(not R.HealTripHold({ why = "wipe", left = 20, enemiesNear = 1, alliesNear = 3 }), "an enemy near")
	T.ok(not R.HealTripHold({ why = "wipe", left = 20, enemiesNear = 0, alliesNear = 0 }), "alone")
	T.ok(not R.HealTripHold(nil), "nil input")
end)

T.test("retreat TP hold: a low-HP TP home waits in a wipe, dead3 or base window (game 105 t=1933)", function()
	local R = rules()
	-- t=1933: Death Prophet `tpscroll why=撤退:3 hp=0.20 foes=0 allies=0`, the window on their last T4 (dead3).
	local hold, why = R.RetreatTpHold({ why = "dead3", dead = 4, baseTarget = true, enemiesNear = 0, hp = 0.20 })
	T.ok(hold, "dead3, nobody near, 20%: held")
	T.eq(why, "dead3", "why")
	T.eq(select(2, R.RetreatTpHold({ why = "wipe+aegis", enemiesNear = 0, hp = 0.3 })), "wipe", "wipe")
	T.eq(select(2, R.RetreatTpHold({ why = "dead2", dead = 2, baseTarget = true, enemiesNear = 0, hp = 0.3 })), "base")
	T.eq(select(2, R.RetreatTpHold({ why = "dead2", dead = 2, enemiesNear = 0, hp = 0.3 })), "window-dead2")
	T.eq(select(2, R.RetreatTpHold({ why = "dead3", enemiesNear = 1, hp = 0.3 })), "enemy-near", "an enemy within 1600")
	T.eq(select(2, R.RetreatTpHold({ why = "dead3", enemiesNear = 0, hp = 0.14 })), "hp", "under 15%: the TP goes")
	T.eq(select(2, R.RetreatTpHold(nil)), "no-window", "no window")
end)

T.test("T4 direct hit: in reach with no enemy hero near (game 102 t=1803-1812)", function()
	local R = rules()
	-- Dark Willow t=1807: approach-target badguys_tower4 dist=970, attack range 600 (unverified number, a test value).
	local s = {
		window = true,
		alliesNear = 3,
		gatherWait = false,
		enemiesNear = 0,
		isT4 = true,
		attackable = true,
		distance = 850,
		attackRange = 600,
		towerOnMe = false,
		hp = 0.85,
		creepHit = false,
	}
	local hit, why = R.T4DirectHit(s)
	T.ok(hit, "in range + 300: hit")
	T.eq(why, "hit", "why hit")
	s.window = false
	T.eq(select(2, R.T4DirectHit(s)), "no-window", "enemies alive and no window: the push's usual steps")
	s.window = true
	s.alliesNear = 0
	T.eq(select(2, R.T4DirectHit(s)), "alone", "a lone bot keeps the lone-bot rules near their Ancient")
	s.alliesNear = 3
	s.gatherWait = true
	T.eq(select(2, R.T4DirectHit(s)), "wait", "a creep wait holds (Lina t=1808 act=wait why=hold)")
	s.gatherWait = false
	s.distance = 970
	T.eq(select(2, R.T4DirectHit(s)), "far", "970 against 600 + 300: walk first")
	s.distance = 850
	s.towerOnMe = true
	T.eq(select(2, R.T4DirectHit(s)), "tower-on-me", "the T4 shoots the bot: the step-out decides")
	s.towerOnMe = false
	s.enemiesNear = 1
	T.eq(select(2, R.T4DirectHit(s)), "enemy-near", "an enemy hero near")
	s.enemiesNear = 0
	s.attackable = false
	T.eq(select(2, R.T4DirectHit(s)), "closed", "Glyph or backdoor")
	s.attackable = true
	s.isT4 = false
	T.eq(select(2, R.T4DirectHit(s)), "not-t4", "a barracks target is not this rule's")
	s.isT4 = true
	s.hp = 0.2
	T.eq(select(2, R.T4DirectHit(s)), "hp", "too hurt")
	s.hp = 0.42
	s.creepHit = true
	T.eq(select(2, R.T4DirectHit(s)), "creeps", "Lina t=1807 at 0.42 with creeps on her: the creep step first")
	s.hp = 0.8
	T.ok(R.T4DirectHit(s), "healthy with creeps on: hit the T4")
end)

T.test("heal-trip hold: the dead count, a base target or the Aegis hold too (game 103 t=1927)", function()
	local R = rules()
	-- t=1927: the why read dead2 (one respawn under 20s) with three dead; Sniper's trip went at 0.42.
	local hold, why = R.HealTripHold({ why = "dead2", left = 20, enemiesNear = 0, alliesNear = 2, dead = 3 })
	T.ok(hold, "three dead: held whatever the why")
	T.eq(why, "dead3")
	T.eq(
		select(2, R.HealTripHold({ why = "dead2", left = 20, enemiesNear = 0, alliesNear = 2, dead = 2 })),
		"window-dead2"
	)
	T.eq(
		select(
			2,
			R.HealTripHold({ why = "dead2", left = 20, enemiesNear = 0, alliesNear = 2, dead = 2, baseTarget = true })
		),
		"base",
		"the window targets a T4: held"
	)
	T.eq(
		select(2, R.HealTripHold({ why = "aegis", left = nil, enemiesNear = 0, alliesNear = 1, aegisHolder = true })),
		"aegis",
		"the Aegis holder: held"
	)
	T.eq(
		select(2, R.HealTripHold({ why = "dead2", left = 5, enemiesNear = 0, alliesNear = 2, dead = 3 })),
		"window-short",
		"the window ends in 5s: the trip goes"
	)
	T.eq(
		select(2, R.HealTripHold({ why = "dead2", left = 20, enemiesNear = 1, alliesNear = 2, dead = 3 })),
		"enemy-near"
	)
end)

T.test("own-HP cap: none for the Aegis holder in a window (game 103 35:12-35:23)", function()
	local R = rules()
	T.eq(R.OwnHpCap({ window = true, aegisHolder = true, aegisStay = true, enemiesNear = 0 }), 0, "Aegis holder")
	T.eq(R.OwnHpCap({ window = true, aegisHolder = true, enemiesNear = 0 }), 0.3, "old floor without aegisStay")
	T.eq(R.OwnHpCap({ window = true, enemiesNear = 0 }), 0.4, "others keep their cap")
end)

T.test("gather-act: no far creep fight in a base window (game 103 31:51-32:16)", function()
	local R = rules()
	T.ok(R.GatherActWindowSkip("creeps", "front", 3536), "Earth Spirit 3536 from the T4: skipped")
	T.ok(not R.GatherActWindowSkip("creeps", "front", 900), "near the T4: the wave is hit")
	T.ok(not R.GatherActWindowSkip("creeps", "front", nil), "no base window")
	T.ok(not R.GatherActWindowSkip("wait", "front", 3536), "a wait (hurt, under a tower) stays")
	T.ok(not R.GatherActWindowSkip("creeps", "gather", 3536), "the gather spot's acts stay")
end)

T.test("heal-trip hold: a lone bot walks back to the window group, mana trips wait (game 104 fix 3)", function()
	local R = rules()
	-- 30:43 Earth Spirit hp=0.32 in a T4 window, nobody within 1600: the group at the T4 still counts.
	local base = { why = "dead2", left = 37, enemiesNear = 0, alliesNear = 0, dead = 2, baseTarget = true }
	T.eq(select(2, R.HealTripHold(base)), "alone", "no group read: as before")
	base.groupNear = 3
	local hold, why = R.HealTripHold(base)
	T.ok(hold, "three at the T4: held")
	T.eq(why, "base")
	base.groupNear = 0
	T.eq(select(2, R.HealTripHold(base)), "alone", "nobody anywhere near: the trip goes")
	-- The Aegis kind keeps the 1600 count.
	T.eq(
		select(
			2,
			R.HealTripHold({
				why = "aegis",
				left = 30,
				enemiesNear = 0,
				alliesNear = 0,
				aegisHolder = true,
				groupNear = 3,
			})
		),
		"alone",
		"the Aegis holder: allies within 1600 only"
	)
	-- 31:05 Sniper hp=0.60 mana=0.19 in a dead3 window: a mana trip waits.
	local mana = { why = "dead3", left = 20, enemiesNear = 0, alliesNear = 0, groupNear = 0, lowHp = false, hp = 0.6 }
	hold, why = R.HealTripHold(mana)
	T.ok(hold, "mana only at 0.60: held")
	T.eq(why, "mana")
	mana.hp = 0.45
	T.eq(select(2, R.HealTripHold(mana)), "alone", "mana trip under 0.5: the old checks")
	mana.lowHp, mana.hp = true, 0.6
	T.eq(select(2, R.HealTripHold(mana)), "alone", "an HP trip: the old checks")
	T.eq(
		select(2, R.HealTripHold({ why = "dead2", dead = 2, left = 20, lowHp = false, hp = 0.9 })),
		"window-dead2",
		"no wipe, dead3 or base window: the trip goes"
	)
	T.eq(R.HealTripHeldHp(true), R.HEAL_TRIP_HELD_HP, "wipe floor")
	T.eq(R.HealTripHeldHp(false), 0.25, "enemies alive: higher floor")
end)

T.test("base creeps: a running window keeps going while our Ancient is healthy (game 104 fix 5)", function()
	local R = rules()
	-- 37:28: advantage-end why=base-threat baseCreeps=true with our Ancient at 1.00.
	T.eq(R.BaseCreepsEnd({ running = true, ancientHp = 1.0 }), false, "window kept")
	T.eq(R.BaseCreepsEnd({ running = true, ancientHp = 0.85 }), true, "our Ancient hit: the creeps count")
	T.eq(R.BaseCreepsEnd({ running = false, ancientHp = 1.0 }), true, "no window: they still keep one from starting")
end)

T.test("finish hold: drops for a stronger team arriving or the enemies' damage (game 104 fix 7)", function()
	local R = rules()
	-- 22:21 (t=1341): four Dire held Radiant's top T1 at 500 HP with three Radiant heroes there, 15% behind.
	local s = {
		towerAlive = true,
		allies = 4,
		enemiesNear = 3,
		enemiesComing = 3,
		nwLead = -3960,
		damage5s = 3434,
		towerHp = 500,
		hp = 0.54,
		age = 2,
	}
	T.eq(select(2, R.FinishHold(s)), "stronger", "three arriving against four, behind")
	-- Game 105 fix A.2: two or more arriving with our lead under FINISH_STRONGER_LEAD, whatever our count.
	s.nwLead = 0
	T.eq(select(2, R.FinishHold(s)), "stronger", "even: stronger now (game 105 t=1250, +180, died after)")
	s.nwLead = 3000
	T.eq(select(2, R.FinishHold(s)), "ok", "ahead: kept")
	-- Ahead and outnumbering: the enemies' damage split over our heroes at the tower decides (game 105 t=1930).
	s.enemyDamage5s, s.health = 1200, 900
	T.eq(select(2, R.FinishHold(s)), "ok", "ahead, 3 coming against 4: 300 each, it survives")
	s.enemyDamage5s = 3800
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "split over four it still kills this bot")
	s.enemyDamage5s, s.enemiesComing = 1200, 4
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "as many coming as we have: not ahead")
	s.enemiesComing, s.nwLead = 1, -500
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "behind: they kill this bot in 5s")
	s.enemyDamage5s = 400
	T.eq(select(2, R.FinishHold(s)), "ok", "it survives")
	s.nwLead, s.allies, s.enemiesNear, s.enemiesComing = -3960, 5, 1, 2
	T.eq(select(2, R.FinishHold(s)), "stronger", "two coming against five, behind (game 105 t=1356)")
	s.nwLead = 11185
	T.eq(select(2, R.FinishHold(s)), "ok", "two coming against five, far ahead: kept")
	T.eq(R.FinishBlockSeconds("stronger"), R.FINISH_BLOCK_SECONDS, "no re-arm for a few seconds")
	T.ok(R.FinishDropOut("stronger") and R.FinishDropOut("outdamaged"), "these drops step out")
	T.ok(not R.FinishDropOut("slow") and not R.FinishDropOut("fell"), "the others do not")
end)

T.test("finish hold: a tower about to fall keeps a tanking bot, the Glyph range counts (game 106 A.1)", function()
	local R = rules()
	-- Game 106 t=1444-1448: Radiant's mid T2 after the Glyph, 693 HP, our dmg5s 3189, Spirit Breaker at 0.91 tanking.
	local s = { towerAlive = true, allies = 4, enemiesNear = 0, damage5s = 3189, towerHp = 693, hp = 0.91, age = 2 }
	s.tanking = true
	T.eq(select(2, R.FinishHold(s)), "ok", "3189 / 5 * 1.5 = 957 >= 693: it falls in about a second")
	s.hp = 0.45
	T.eq(select(2, R.FinishHold(s)), "tanking", "under half HP: step out")
	s.hp, s.towerHp = 0.91, 1500
	T.eq(select(2, R.FinishHold(s)), "tanking", "a tower that takes 2s+ more: step out")
	s.towerHp, s.glyphed = 693, true
	T.eq(select(2, R.FinishHold(s)), "tanking", "glyphed (multishot): step out")
	T.ok(R.FINISH_GLYPH_HITTER_RANGE >= 1370 + 200, "the Glyph wait's cap (about 1370) + 200 counts")
	T.ok(R.FinishReArmAfter("alone") and R.FinishReArmAfter("tanking"), "safe drops re-arm")
	T.ok(not R.FinishReArmAfter("enemies") and not R.FinishReArmAfter("outdamaged"), "dangerous drops do not")
end)

T.test("finish hold: real hits now, no tanking alone (game 131 t=857-872, Huskar at Radiant's bottom T1)", function()
	local R = rules()
	-- t=863: `finish-hold why=gate:cap dmg5s=1932 towerHp=267 allies=2 real=110`, the tower on Huskar, no creep.
	local s = { towerAlive = true, allies = 2, enemiesNear = 0, damage5s = 1932, towerHp = 267, hp = 0.82, age = 6 }
	s.tanking, s.real5s, s.hitting, s.selfHitting = true, 110, 0, false
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "110 / 5 * 1.5 = 33 < 267 on the measured loss, nobody hits it")
	s.hitting = 2
	T.eq(select(2, R.FinishHold(s)), "tanking", "two others hit it: the old tanking drop")
	s.hitting, s.selfHitting = 1, true
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "only this bot hits it")
	s.real5s = nil
	T.eq(
		select(2, R.FinishHold(s)),
		"ok",
		"no samples yet: the estimate 1932 / 5 * 1.5 = 580 >= 267 keeps it, as before"
	)
	s.tanking, s.real5s, s.hitting = false, 110, 1
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "110 / 5 * (15 - 6) = 198 < 267: it does not fall in the hold")
	s.real5s = 300
	T.eq(select(2, R.FinishHold(s)), "ok", "300 / 5 * 9 = 540 >= 267")
	s.hitting = 0
	T.eq(select(2, R.FinishHold(s)), "ok", "t=2017: real=173 hitting=0 fell in 10s: the measured loss decides")
	s.real5s = nil
	T.eq(select(2, R.FinishHold(s)), "no-real-hits", "no samples and nobody attacks it now")
	s.age = 1
	T.eq(select(2, R.FinishHold(s)), "ok", "the first 2s walk in")
	s.age, s.hitting = 6, nil
	T.eq(select(2, R.FinishHold(s)), "ok", "hitting not read: as before")
	T.eq(R.FinishBlockSeconds("no-real-hits"), R.FINISH_BLOCK_SECONDS, "no re-arm loop")
	T.eq(R.FinishBlockSeconds("tank-alone"), R.FINISH_BLOCK_SECONDS, "no re-arm loop")
	T.ok(not R.FinishReArmAfter("no-real-hits") and not R.FinishReArmAfter("tank-alone"), "no re-arm past the gates")
end)

T.test("window end: a pusher left in their half with too few allies walks home (game 131 t=704-727, Lina)", function()
	local R = rules()
	-- t=717: 13s after `advantage-end why=respawn`, Lina at Dire's bottom T1 (5153,-2741) with one ally near.
	local s = { windowOn = false, sinceEnd = 13, pushedIn = true, enemyHalf = true, towerNear = true, alliesNear = 2 }
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "withdraw")
	s.windowOn = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/window", "t=701: the window runs")
	s.windowOn, s.alliesNear = false, 3
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "t=698: three of ours there")
	s.alliesNear, s.sinceEnd = 2, 26
	T.eq(pair(R.WindowEndWithdraw(s)), "false/late", "25s after the end")
	s.sinceEnd, s.inFight, s.stronger = 13, true, false
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "t=711: Illuminate on her, a fight she loses")
	s.stronger = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "a fight she wins")
	s.inFight, s.stronger, s.finishing = false, false, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/finishing", "a finish hold runs")
	s.finishing, s.enemyHalf = false, false
	T.eq(pair(R.WindowEndWithdraw(s)), "true/tower", "our half but in reach of their tower")
	s.towerNear = false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/our-half", "home")
	s.enemyHalf, s.pushedIn = true, false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/not-in", "did not push in that window")
	T.eq(pair(R.WindowEndWithdraw({ sinceEnd = nil })), "false/no-end", "no window ended")
	-- The desires that kept her there (`[SHy-FLIP] t=715`): push 0.38, team roam hunt-carry raw 0.64, evasive 0.51.
	T.ok(R.WINDOW_END_WITHDRAW_DESIRE > 0.64, "the walk home beats the hunt")
	T.ok(R.WINDOW_END_PUSH_CAP < 0.5, "the push stays under farm's withdraw")
end)

T.test("window end: allies near hold the bots there only while we are not fewer (game 132 t=1755-1769)", function()
	local R = rules()
	-- Shadow Demon, Lina, Muerta and Visage 3-4 together under Dire's mid T2, alive=4/5.
	local s = {
		windowOn = false,
		sinceEnd = 8,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 4,
		alliesAlive = 4,
		enemiesAlive = 5,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "fewer alive: the group walks home too")
	s.enemiesAlive = 4
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "4/4: the group stays")
	s.alliesAlive, s.enemiesAlive = nil, nil
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "alive not read: as before")
	s.alliesAlive, s.enemiesAlive, s.inFight, s.stronger = 4, 5, true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "a fight the group wins still stays")
end)

T.test("window end: enemies back soon count as alive; no allies stay deep after end=respawn (game 215)", function()
	local R = rules()
	-- t=4424: four Radiant bots under Dire's mid high ground (about 3190 from Dire's Ancient), alive=5/4, one enemy
	-- back in 9 s; all four died at t=4435-4446.
	local s = {
		windowOn = false,
		sinceEnd = 0,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 5,
		alliesAlive = 5,
		enemiesAlive = 4,
		respawnSoon = 1,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "5 against 4+1, not deep: the stay holds")
	s.alliesAlive = 4
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "4 against 4+1 back in 9 s: home")
	s.respawnSoon = nil
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "respawnSoon not read: as before (4/4)")
	s.alliesAlive, s.respawnSoon, s.respawnEnd, s.deepBase = 5, 1, true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "t=4424: deep after end=respawn: home")
	s.respawnEnd = false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "deep, but another end (our deaths, buyback): the stay holds")
	-- t=4950: Pudge, Huskar and Sniper in Radiant's base, alive=5/1, Techies and Primal Beast back in 2-5 s.
	s = {
		windowOn = false,
		sinceEnd = 0,
		pushedIn = true,
		enemyHalf = true,
		towerNear = false,
		alliesNear = 3,
		alliesAlive = 5,
		enemiesAlive = 1,
		respawnSoon = 3,
		respawnEnd = true,
		deepBase = true,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "t=4950: 5 against 1+3, deep: home")
	s.deepBase = false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "the same out of their base: the stay holds")
	s.deepBase, s.alliesNear, s.joiners = true, 1, 4
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "no join stay deep after end=respawn either")
	s.inFight, s.stronger, s.hp = true, true, 0.9
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "a fight it wins still stays")
	s.inFight, s.finishing = false, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/finishing", "a finish hold still stays")
	T.eq(R.WindowEndEnemies({ enemiesAlive = 2, respawnSoon = 2 }), 4, "alive plus back soon")
	T.eq(R.WindowEndEnemies({}), nil, "alive not read")
	-- The deep-base walk is not a soft answer: it starts at once after an allies stay.
	local _, why, _, held =
		R.WindowEndLatch({ active = false, why = "allies", changedAt = 100 }, 101, true, "deep-base")
	T.eq(why .. "/" .. tostring(held), "deep-base/false", "after an allies stay: home at once")
	T.ok(R.WINDOW_END_DEEP_RADIUS >= 3300, "covers the game 215 stays (3190-3300 from the Ancient)")
end)

T.test("window end: a group-join wins over the walk home, which holds 6s (game 186 t=1629-1652)", function()
	local R = rules()
	-- Bex at Radiant's push of Dire's top T2, 5/5 alive, one ally within 1200, `group-join ... rank=1/4`.
	local s = {
		windowOn = false,
		sinceEnd = 8,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 2,
		alliesAlive = 5,
		enemiesAlive = 5,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "no join: the walk home")
	s.joiners = 4
	T.eq(pair(R.WindowEndWithdraw(s)), "false/join", "four joiners: the group push wins")
	s.joiners = 2
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "two joiners: too few, home")
	s.joiners, s.enemiesAlive = 4, 4
	T.eq(pair(R.WindowEndWithdraw(s)), "false/join", "more of ours alive")
	s.alliesAlive = 3
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "fewer of ours alive: home")
	s.alliesAlive, s.losing = 5, true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a losing fight: home")

	local function latch(prev, now, withdraw, why, losing)
		local a, w, at, held = R.WindowEndLatch(prev, now, withdraw, why, losing)
		return string.format("%s/%s/%s/%s", tostring(a), tostring(w), tostring(at), tostring(held))
	end
	T.eq(latch(nil, 100, true, "enemy-half"), "true/enemy-half/100/false", "first answer")
	local walking = { active = true, why = "enemy-half", changedAt = 100 }
	T.eq(latch(walking, 101, true, "enemy-half"), "true/enemy-half/100/false", "same answer keeps its time")
	T.eq(latch(walking, 102, false, "allies"), "true/enemy-half/100/true", "t=1630: allies 1 -> 2 in 2s: held")
	T.eq(latch(walking, 106, false, "allies"), "false/allies/106/false", "6s later the allies stay")
	-- A walk lasts at least 3 s (2026-12-29 decision, Q3): a group-join or a new window waits for it, then wins.
	T.eq(latch(walking, 102, false, "join"), "true/enemy-half/100/true", "a group-join 2 s into the walk: held")
	T.eq(latch(walking, 103, false, "join"), "false/join/103/false", "3 s into the walk: the group-join wins")
	T.eq(latch(walking, 102, false, "window"), "true/enemy-half/100/true", "a new window 2 s in: held")
	T.eq(latch(walking, 103, false, "window"), "false/window/103/false", "3 s in: the new window wins")
	T.eq(latch(walking, 102, false, "fight-wins"), "true/enemy-half/100/true", "a won fight waits too (#87 item 315)")
	T.eq(latch(walking, 106, false, "fight-wins"), "false/fight-wins/106/false", "6s into the walk: the won fight")
	local joined = { active = false, why = "join", changedAt = 100 }
	T.eq(latch(joined, 102, true, "enemy-half"), "false/join/100/true", "the join gone for a moment: held")
	T.eq(latch(joined, 102, true, "enemy-half", true), "true/enemy-half/102/false", "a losing fight: home at once")
	T.eq(latch(joined, 107, true, "enemy-half"), "true/enemy-half/107/false", "6s later: home")
	local window = { active = false, why = "window", changedAt = 100 }
	T.eq(latch(window, 101, true, "enemy-half"), "true/enemy-half/101/false", "the window ends: home at once")
	T.ok(R.WINDOW_END_ALLIES_RADIUS >= R.WINDOW_END_WITHDRAW_RADIUS, "the allies count reads at least as far")
end)

T.test("window end: a lost fight keeps its name, so the group walks home (game 254 t=1986)", function()
	local R = rules()
	-- Dire at Radiant's mid tier 2 with the Aegis still held, 4 of ours against 4: stored as respawn, and three of the four
	-- stayed for the allies near.
	local s = { why = "losing-fight", was = "aegis", aegisHeld = true, base = false }
	T.eq(R.WindowEndReason(s), "losing-fight", "not respawn")
	s.ourDeaths, s.buyback = true, true
	T.eq(R.WindowEndReason(s), "losing-fight", "nor our deaths or a buyback of the same second")
	-- The other ends, as before.
	T.eq(R.WindowEndReason({ base = true, was = "dead2" }), "base-threat")
	T.eq(R.WindowEndReason({ why = "aegis-hg", was = "aegis", aegisHeld = true }), "aegis-hg")
	T.eq(R.WindowEndReason({ why = "dead-hg-time", hgSkip = true, was = "dead2" }), "dead-hg-time")
	T.eq(R.WindowEndReason({ was = "aegis+dead2", aegisHeld = false }), "aegis-gone")
	T.eq(R.WindowEndReason({ was = "dead2", ourDeaths = true }), "our-deaths")
	T.eq(R.WindowEndReason({ was = "dead2", buyback = true }), "buyback")
	T.eq(R.WindowEndReason({ was = "keep" }), "keep-lost")
	T.eq(R.WindowEndReason({ was = "dead3" }), "respawn")
	T.eq(R.WindowEndReason({}), "respawn", "no reason read")
	-- push.lua stores it and the walk home reads it.
	local source = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(source, "endWhy = PushRules.WindowEndReason({", 1, true) ~= nil, "the read stores it")
	T.ok(string.find(source, 'adv.windowEndWhy == "losing-fight"', 1, true) ~= nil, "the walk reads it")
end)

T.test("Aegis window: the losing-fight exit (maintainer decision 2026-12-13, game 133 t=2194-2304)", function()
	local R = rules()
	-- No enemy died for 40s (Keeper died at t=2230, the window ran to t=2304 and lost five heroes).
	local losing, hurt = R.LosingFight({ 0.3, 0.2, 0.9, 1.0, 0.8 }, 40)
	T.ok(losing and hurt == 2, "two under 35% and no enemy death: leave")
	T.ok(not R.LosingFight({ 0.3, 0.9, 1.0, 0.8, 0.9 }, nil), "one hurt hero is not enough")
	local avgLosing, _, average = R.LosingFight({ 0.5, 0.5, 0.5, 0.5, 0.5 }, 12)
	T.ok(avgLosing and average < R.LOSING_AVG_HP, "average 0.50 and no death in 5s: leave")
	T.ok(not R.LosingFight({ 0.5, 0.5, 0.5, 0.5, 0.5 }, 3), "average 0.50 with an enemy death 3s ago: stay")
	T.ok(not R.LosingFight({ 0.3, 0.2, 0.9, 1.0, 0.8 }, 3), "two hurt but an enemy died 3s ago: stay")
	T.ok(not R.LosingFight({ 0.7, 0.7, 0.7, 0.7, 0.7 }, 40), "average 0.70: stay")
	T.ok(not R.LosingFight({}, nil), "no group: stay")
	-- The window-end walk of a losing exit takes a group of three home too.
	local s = {
		windowOn = false,
		sinceEnd = 2,
		pushedIn = true,
		enemyHalf = true,
		alliesNear = 4,
		alliesAlive = 4,
		enemiesAlive = 4,
		inFight = true,
		stronger = true,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "an ordinary end: the group stays")
	s.losing = true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a losing exit: the group walks home")
end)

T.test("window end: a same-dead window does not undo a losing-fight walk (#87 item 343, game 327 t=2842)", function()
	local R = rules()
	-- Game 327 t=2842: Dire's `advantage-end why=losing-fight dead=2`; t=2843 `advantage-start why=dead2 dead=2` with no
	-- enemy death in between (Techies died at t=2844). Largo walked why=enemy-half at hp 0.61 with 2 allies within 1200.
	local s = {
		windowOn = true,
		sinceEnd = 1,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 3,
		alliesAlive = 4,
		enemiesAlive = 3,
		losing = true,
		deathSinceEnd = false,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "no enemy died since the exit: the walk goes on")
	s.deathSinceEnd = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/window", "an enemy died since (t=2844): the window ends the walk")
	s.deathSinceEnd, s.losing = false, false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/window", "an ordinary end: a new window ends the walk as before")
	s.losing, s.deathSinceEnd = true, nil
	T.eq(pair(R.WindowEndWithdraw(s)), "false/window", "no death read: as before")
end)

T.test("window end: the walk home outbids attack mode once attack held the bot (game 132 t=1754-1769)", function()
	local R = rules()
	local base = R.WINDOW_END_WITHDRAW_DESIRE
	-- t=1757: Visage `mode=attack/0.71` with the walk at 0.70.
	local desire, held, why = R.WindowEndHold({ base = base, attackActive = true, attackDesire = 0.71 })
	T.eq(desire, R.WINDOW_END_OVER_ATTACK, "over attack")
	T.ok(held, "latched")
	T.eq(why, "over-attack", "why")
	-- Next think farm is the active mode: attack's desire can't be read, the latch keeps it.
	T.eq(
		select(3, R.WindowEndHold({ base = base, attackActive = false, attackDesire = 0.96, held = true })),
		"held",
		"held"
	)
	T.eq(R.WindowEndHold({ base = base, attackActive = false, attackDesire = 0.96, held = true }), 0.96, "held desire")
	-- Attack under the walk, or another mode active: the walk's own desire.
	T.eq(pair(R.WindowEndHold({ base = base, attackActive = true, attackDesire = 0.5 })), "0.7/false", "attack lower")
	T.eq(pair(R.WindowEndHold({ base = base, attackActive = false, attackDesire = 0.8 })), "0.7/false", "team roam 0.8")
	-- Above Valve's attack (up to 0.95), under the hard / creep-low retreat (0.98).
	T.ok(R.WINDOW_END_OVER_ATTACK > 0.95 and R.WINDOW_END_OVER_ATTACK < 0.98, "between attack and retreat")
	T.ok(R.WINDOW_END_HELD_FADE_HIGH < 0.45, "held: no fade back under attack at 0.44 HP")
	-- Hit by a hero under 60% HP: the walk's own desire, so retreat (0.9) takes the bot; the latch stays.
	local hurtDesire, hurtHeld, hurtWhy = R.WindowEndHold({ base = base, held = true, hurt = true })
	T.eq(hurtDesire, base, "hurt: the walk's own desire")
	T.ok(hurtHeld, "latch kept")
	T.eq(hurtWhy, "hurt", "why")
	T.eq(
		select(3, R.WindowEndHold({ base = base, attackActive = true, attackDesire = 0.9, hurt = true })),
		"hurt",
		"no latch"
	)
end)

T.test("window lane: a target the team reaches before the window ends (game 132 t=2169-2218)", function()
	local R = rules()
	-- From our top T3 (-6500,-3150) to Dire's top T2 (about -660,5950): 10,813 straight, at 330 move speed.
	local walk, route = R.RouteEta(10813, nil, 330)
	T.eq(route, "walk", "no TP spot")
	T.near(walk, (10813 * R.WINDOW_PATH_FACTOR - R.GROUP_ETA_REACH) / 330, 1e-6, "walk eta")
	T.ok(walk + R.DEAD_HG_TOWER_TIME > 40, "does not fit respawnLeft=40")
	-- A TP spot 6,930 from the target saves 3,883 of walking: the TP route.
	local tp
	tp, route = R.RouteEta(10813, 6930, 330)
	T.eq(route, "tp", "TP route")
	T.near(tp, R.TP_CHANNEL_SECONDS + R.WINDOW_TP_EXTRA + (6930 * R.WINDOW_PATH_FACTOR - R.GROUP_ETA_REACH) / 330, 1e-6)
	T.eq(select(2, R.RouteEta(4000, 2000, 330)), "walk", "a TP that saves under 3000 is no route")
	T.eq(R.TP_CHANNEL_SECONDS, 3.0, "item_tpscroll AbilityChannelTime (items.txt)")
	-- Group: two at the T3, one already near the target.
	local members = { { x = 0, y = 0, speed = 300 }, { x = 0, y = 0, speed = 300 }, { x = 9000, y = 0, speed = 300 } }
	local eta, tpCount = R.GroupRouteEta(members, 10000, 0, 2000)
	T.eq(tpCount, 2, "the two far ones TP")
	T.ok(eta > 0, "mean eta")
	T.eq(pair(R.GroupRouteEta({}, 0, 0)), "0/0", "no member")
	-- The pick does not fit, mid does: mid.
	local lanes = { [1] = { eta = 39 }, [2] = { eta = 25 }, [3] = { eta = 28 } }
	T.eq(pair(R.WindowReachLane({ pick = 1, left = 40, lanes = lanes })), "2/reach", "the fastest lane that fits")
	T.eq(pair(R.WindowReachLane({ pick = 3, left = 40, lanes = lanes })), "3/fits", "the pick fits: kept")
	T.eq(pair(R.WindowReachLane({ pick = 1, left = 20, lanes = lanes })), "1/none-fits", "none fits: the pick")
	T.eq(pair(R.WindowReachLane({ pick = 1, left = nil, lanes = lanes })), "1/no-clock", "no clock")
	T.eq(pair(R.WindowReachLane({ pick = 1, left = 40, lanes = { [2] = { eta = 5 } } })), "1/no-eta", "no eta")
	-- The wipe's TP hold: off with our lane front in our own half (game 132: at our top T3).
	T.eq(pair(R.WipeTpHold({ frontDist = 500, frontOwnHalf = true })), "false/front-own-half", "front at our T3")
	T.eq(pair(R.WipeTpHold({ frontDist = 500, frontOwnHalf = false })), "true/front-near", "game 067: at their T3")
	T.eq(pair(R.WipeTpHold({ frontDist = 3000, frontOwnHalf = false })), "false/far", "far from the front")
end)

T.test("low tower in reach: a finish target whatever the lane (game 106 fix A.2, 35:44)", function()
	local R = rules()
	-- Sniper at full HP 346 from Dire's T4 at 409 HP (16%), no enemy hero there.
	local s = { attackable = true, hpRatio = 0.16, distance = 346, enemiesNear = 0, alliesNear = 1 }
	local low, why = R.LowInReach(s)
	T.ok(low, "taken")
	T.eq(why, "low-in-reach", "why")
	s.enemiesNear = 1
	T.eq(select(2, R.LowInReach(s)), "enemies", "one of ours against one of theirs: no (the hold would drop)")
	s.alliesNear = 2
	T.ok(R.LowInReach(s), "two of ours against one")
	s.enemiesNear, s.hpRatio = 0, 0.3
	T.eq(select(2, R.LowInReach(s)), "hp", "30%: the usual finish rules")
	s.hpRatio, s.distance = 0.16, 1300
	T.eq(select(2, R.LowInReach(s)), "far", "out of reach")
	s.distance, s.attackable = 346, false
	T.eq(select(2, R.LowInReach(s)), "closed", "Glyph or backdoor")
	-- The hold keeps a lone bot on it while no enemy hero is near.
	local hold = { towerAlive = true, allies = 1, enemiesNear = 0, damage5s = 600, towerHp = 409, hp = 1, age = 1 }
	T.eq(select(2, R.FinishHold(hold)), "alone", "a normal hold: one left")
	hold.lowInReach = true
	T.eq(select(2, R.FinishHold(hold)), "ok", "a low tower in reach: kept")
	hold.enemiesNear = 1
	T.eq(select(2, R.FinishHold(hold)), "alone", "an enemy hero came")
	-- T4DirectHit takes it without a window or an ally.
	local hit = {
		window = false,
		lowInReach = true,
		alliesNear = 0,
		enemiesNear = 0,
		isT4 = true,
		attackable = true,
		distance = 346,
		attackRange = 550,
		hp = 1,
	}
	T.ok(R.T4DirectHit(hit), "outside a window, alone: hit the low T4")
	hit.lowInReach = false
	T.eq(select(2, R.T4DirectHit(hit)), "no-window", "not low: the window rule")
end)

T.test("high ground: no Aegis-only window, no finish into a full team, focused bots drop (game 106 fix A.3)", function()
	local R = rules()
	-- 22:12: why=aegis, target badguys_tower3_mid, Sniper at 0.08 and Death Prophet at 0.34.
	local s = { why = "aegis", dead = 0, targetHg = true, allReady = false }
	T.ok(R.AegisHighGroundSkip(s), "Aegis only, high ground, not ready: skipped")
	s.allReady = true
	T.ok(not R.AegisHighGroundSkip(s), "all five alive, healthy and together: goes")
	s.allReady, s.targetHg = false, false
	T.ok(not R.AegisHighGroundSkip(s), "an outer tower: goes")
	s.held = true
	T.ok(R.AegisHighGroundSkip(s), "skipped once: kept skipped while the reason lasts")
	s.dead = 1
	T.ok(not R.AegisHighGroundSkip(s), "one enemy dead (why still aegis): goes")
	-- 22:58: four Dire arriving at the T3 with every Dire hero alive.
	T.ok(R.FinishArmHgBlocked({ tier = 3, allEnemiesAlive = true, coming = 4, allies = 4 }), "T3, 4 coming vs 4")
	T.ok(R.FinishArmHgBlocked({ tier = 4, allEnemiesAlive = true, coming = 3, allies = 4 }), "T4, 3 coming vs 4")
	T.ok(not R.FinishArmHgBlocked({ tier = 3, allEnemiesAlive = true, coming = 2, allies = 4 }), "2 coming vs 4")
	T.ok(not R.FinishArmHgBlocked({ tier = 3, allEnemiesAlive = false, coming = 4, allies = 4 }), "one of theirs dead")
	T.ok(not R.FinishArmHgBlocked({ tier = 2, allEnemiesAlive = true, coming = 4, allies = 4 }), "a tier 2")
	-- The focused bot: their 2.5s damage kills it, whatever our lead.
	local hold = {
		towerAlive = true,
		allies = 5,
		enemiesNear = 2,
		enemiesComing = 1,
		nwLead = 11185,
		damage5s = 3000,
		towerHp = 1500,
		hp = 0.5,
		age = 1,
		enemyDamage5s = 1800,
		health = 800,
		focused = true,
	}
	T.eq(select(2, R.FinishHold(hold)), "outdamaged", "1800 * 2.5 / 5 = 900 >= 800")
	hold.focused = false
	T.eq(select(2, R.FinishHold(hold)), "ok", "not focused, far ahead: kept")
	hold.focused, hold.enemyDamage5s, hold.towerDamage5s = true, 1200, 600
	T.eq(select(2, R.FinishHold(hold)), "outdamaged", "with the tower's shots: (1200 + 600) / 2 = 900")
end)

T.test("gather act: a no-target step-out holds one spot, then blocks (game 106 fix A.5)", function()
	local R = rules()
	-- Game 106 t=836: Huskar, one creep on him standing in the tower's reach, no target.
	local s = { heroesNear = 0, creepsOnMe = 1, underTower = false, hp = 0.99, toDie = 99, noTarget = true }
	T.eq(pair(R.GatherAct(s)), "wait/no-target", "nothing to hit outside the tower: step out")
	s.creepsOnMe, s.noTarget, s.waitAge, s.spotHolding = 0, false, 2.5, true
	T.eq(pair(R.GatherAct(s)), "wait/spot", "out of range, the spot holds: no walk back in")
	s.spotHolding = false
	T.eq(pair(R.GatherAct(s)), "nil/none", "spot over: the push's usual step")
	T.eq(pair(R.GatherSpotHold({ age = 3, creepsNearSpot = 2 })), "true/hold", "the wave is near the spot")
	T.eq(pair(R.GatherSpotHold({ age = 3, creepsNearSpot = 0 })), "false/wave-left", "the wave left")
	T.eq(
		pair(R.GatherSpotHold({ age = 1.5, creepsNearSpot = 0 })),
		"true/hold",
		"under GATHER_SPOT_MIN: no wave read yet"
	)
	T.eq(
		pair(R.GatherSpotHold({ age = 3, creepsNearSpot = 0, creepsOnMe = 1 })),
		"true/hold",
		"game 108: still pressed, no wave-left"
	)
	T.eq(
		pair(R.GatherSpotHold({ age = R.GATHER_SPOT_MAX, creepsNearSpot = 2 })),
		"true/hold",
		"game 109: no timeout into a living wave (ES t=993 creeps=4)"
	)
	T.eq(
		pair(R.GatherSpotHold({ age = R.GATHER_SPOT_MAX, creepsNearSpot = 0 })),
		"false/wave-left",
		"empty at MAX: wave-left (MIN already passed)"
	)
	T.eq(R.GATHER_SPOT_MIN, 2.5, "game 108: min hold 2.5s (was 1; 12 of 17 wave-left at <=1.5)")
	-- Game 111: after wave-left near a tower the block must keep standing (not release into approach thrash).
	T.ok(R.GatherBlockHold({ attackers = 0, nearTower = true }), "game 111: near a tower during the block: hold")
	T.ok(R.GatherBlockHold({ attackers = 1, nearTower = false }), "still pressed during the block: hold")
	T.ok(
		not R.GatherBlockHold({ attackers = 0, nearTower = false }),
		"open ground, wave gone: the push's usual step may run"
	)
end)

T.test(
	"heal-trip hold: an Aegis window ends on the Aegis, a held retreat TP holds the trip (game 107 25:45)",
	function()
		local R = rules()
		-- 25:45: Death Prophet in an Aegis window on their T4 (base), one enemy dead with 9s to respawn, hp 0.29.
		local s = { why = "aegis", left = 9, dead = 1, baseTarget = true, enemiesNear = 0, alliesNear = 1, hp = 0.29 }
		T.eq(select(2, R.HealTripHold(s)), "window-short", "before: the respawn ended the window")
		s.aegisLeft = 194
		T.eq(pair(R.HealTripHold(s)), "true/base", "the Aegis's 194s: held")
		s.aegisLeft = 6
		T.eq(select(2, R.HealTripHold(s)), "window-short", "the Aegis about to expire: the trip goes")
		s.aegisLeft = nil
		s.retreatTpHeld = true
		T.eq(pair(R.HealTripHold(s)), "true/retreat-held", "the retreat TP held this second: the trip waits too")
		s.enemiesNear = 1
		T.eq(select(2, R.HealTripHold(s)), "enemy-near", "an enemy near still releases")
		-- A kept window (no base, no dead3, no Aegis holder) is not changed by either.
		T.eq(
			select(2, R.HealTripHold({ why = "keep", left = 5, enemiesNear = 0, alliesNear = 2, retreatTpHeld = true })),
			"window-keep"
		)
	end
)

T.test("Aegis left: 300s from the kill, 240s in turbo (datafeed item 117)", function()
	local R = rules()
	T.eq(R.AegisLeft(1439, 1545, false), 194)
	T.eq(R.AegisLeft(1439, 1545, true), 134)
	T.eq(R.AegisLeft(1439, 1745, false), nil, "expired")
	T.eq(R.AegisLeft(0, 100, false), nil, "never killed")
end)

T.test("finish arm: above 25% HP the measured loss must beat the tower's HP too (game 107 23:55)", function()
	local R = rules()
	-- t=1435: five Dire walking in on Radiant's full-HP mid T2, estimate 3036, the tower lost 419 in the next 5s.
	local s = { hpRatio = 1.0, towerHp = 2500, estimate5s = 3036, real5s = nil }
	T.eq(pair(R.FinishArmDamage(s)), "false/real-wait", "no samples yet: no arm")
	s.real5s = 419
	T.eq(pair(R.FinishArmDamage(s)), "false/real-slow", "the measured loss is far under its HP")
	s.real5s = 2600
	T.eq(pair(R.FinishArmDamage(s)), "true/dmg", "both reads beat its HP")
	s.estimate5s = 2000
	T.eq(pair(R.FinishArmDamage(s)), "false/est", "the estimate stays a cap")
	T.eq(
		pair(R.FinishArmDamage({ hpRatio = 0.2, towerHp = 500, estimate5s = 100, real5s = nil })),
		"true/low",
		"under 25%: armed as before"
	)
end)

T.test("finish arm: a window on the lane arms on a kill before the respawn (#324, game 110 27:02)", function()
	local R = rules()
	-- t=1614 the Dire mid T2 lost 382 per 5s; the dead2 window opened at t=1622 with respawnLeft=29 and the T2 at 805.
	local s = { hpRatio = 0.32, towerHp = 805, estimate5s = 2134, real5s = nil, windowLeft = 29, windowReal5s = 382 }
	T.eq(pair(R.FinishArmDamage(s)), "true/window", "about 11s to kill, 29s left")
	s.windowLeft = 12
	T.eq(pair(R.FinishArmDamage(s)), "false/real-wait", "11s to kill, 12s left: under the 3s margin, the old checks")
	s.windowLeft, s.windowReal5s = 60, 200
	T.eq(pair(R.FinishArmDamage(s)), "false/real-wait", "about 20s to kill: past the finish hold's 15s")
	s.windowLeft, s.windowReal5s = 29, nil
	T.eq(pair(R.FinishArmDamage(s)), "false/real-wait", "no measured loss: the old checks")
	s.windowLeft, s.windowReal5s = nil, 382
	T.eq(pair(R.FinishArmDamage(s)), "false/real-wait", "no window: as before")
end)

T.test("front walk hold: no walk back after a step-out or in a window at its target (#324, game 110 27:02)", function()
	local R = rules()
	-- t=1623: Earth Spirit stepped out at t=1622, four of ours near, the window's target (mid T2) 400 away.
	local s = { window = true, windowTargetDist = 400, alliesNear = 4, ownSince = 1 }
	T.eq(R.FrontWalkHold(s), "window", "the window's push goes on at its target")
	s.alliesNear = 2
	T.eq(R.FrontWalkHold(s), "step-out", "too few for the window: hold after the step-out")
	s.windowTargetDist = 5000
	s.alliesNear = 4
	T.eq(R.FrontWalkHold(s), "step-out", "far from the window's target: hold after the step-out")
	s.ownSince = 9
	T.eq(R.FrontWalkHold(s), nil, "8s after the step-out: walk")
	-- t=1096: Sniper and Viper next to Dark Willow's step-out at t=1094.
	s = { window = false, alliesNear = 4, groupSince = 2, groupTowerDist = 900 }
	T.eq(R.FrontWalkHold(s), "group-step-out", "a teammate's step-out at this tower")
	s.groupTowerDist = 2500
	T.eq(R.FrontWalkHold(s), nil, "far from that tower: walk")
	-- Game 110 t=813: Templar Assassin 12815 from the front, no window and no step-out.
	T.eq(R.FrontWalkHold({ window = false, alliesNear = 1 }), nil, "nothing to hold for: walk")
	-- A pair holding a finish in a window (FinishTower arms with 2): no walk away from the tower.
	T.eq(R.FrontWalkHold({ finish = true, window = true, alliesNear = 2 }), "finish", "the finish goes on")
end)

T.test("front walk hold: the fall-back is a team decision (live game 188 31:47)", function()
	local R = rules()
	-- t=1902/1906: Crystal Maiden 1959-1968 from the Dire top T3 in the window, `allies=4` within 1600 of her, but
	-- the other four walked back past 2000 from the tower: none stays with the push.
	local s = { window = true, windowTargetDist = 1968, alliesNear = 4, othersNear = 0 }
	T.eq(R.FrontWalkHold(s), "group-back", "the group left: she walks back with it, not to the tower")
	s.othersNear = 1
	T.eq(R.FrontWalkHold(s), "group-back", "one other is too few to push back to the tower")
	s.othersNear = 2
	T.eq(R.FrontWalkHold(s), "window", "two others still at the tower: the window's push goes on")
	-- t=1904: her own step-out 8s ago at most, nobody left at the tower.
	s = { window = false, alliesNear = 4, ownSince = 4, othersNear = 0 }
	T.eq(R.FrontWalkHold(s), "group-back", "alone after her step-out: no walk back to her step-out point")
	s.othersNear = 1
	T.eq(R.FrontWalkHold(s), "step-out", "a pair still holds after the step-out")
	s = { window = false, alliesNear = 3, groupSince = 2, groupTowerDist = 900, othersNear = 0 }
	T.eq(R.FrontWalkHold(s), "group-back", "a teammate's step-out, nobody left there: walk back")
	-- Not counted (no tower to count at): the old answers.
	s = { window = true, windowTargetDist = 400, alliesNear = 4, ownSince = 1 }
	T.eq(R.FrontWalkHold(s), "window", "othersNear nil: as before")
	-- The finish hold is not a group decision here (FinishTower arms it with 2 of ours).
	T.eq(R.FrontWalkHold({ finish = true, othersNear = 0 }), "finish", "the finish goes on")
end)

T.test("finish arm: the measured loss from HP samples over the last 3s", function()
	local R = rules()
	local samples = { { t = 10, hp = 2500 } }
	T.eq(R.RealDamage5s(samples, 10), nil, "one sample")
	samples[#samples + 1] = { t = 11, hp = 2400 }
	T.eq(R.RealDamage5s(samples, 11), nil, "1s of samples: not yet")
	samples[#samples + 1] = { t = 12, hp = 2300 }
	T.near(R.RealDamage5s(samples, 12), 500, 0.001, "200 in 2s = 500 per 5s")
	samples[#samples + 1] = { t = 14, hp = 2100 }
	T.near(R.RealDamage5s(samples, 14), 500, 0.001, "the t=10 sample dropped: 300 in 3s")
	T.eq(samples[1].t, 11, "older than 3s dropped")
	local stale = { { t = 0, hp = 2500 }, { t = 20, hp = 2500 } }
	T.eq(R.RealDamage5s(stale, 20), nil, "a sample from long ago is dropped, not read as a span")
	T.eq(#stale, 1)
end)

T.test("finish hold: behind-stop is not lifted while behind with the enemy's Aegis (game 107 24:00)", function()
	local R = rules()
	-- t=1440: five Dire at Radiant's mid T2, 2081 HP, estimate 4335, nwLead -4375, Radiant's fresh Aegis, gate behind-stop.
	local s = {
		towerAlive = true,
		allies = 5,
		enemiesNear = 0,
		damage5s = 4335,
		towerHp = 2081,
		towerHpRatio = 0.83,
		hp = 1,
		age = 5,
		nwLead = -4375,
		behindStop = true,
		enemyAegis = true,
		real5s = 700,
	}
	T.eq(pair(R.FinishHold(s)), "false/behind", "dropped")
	s.real5s = 2200
	T.eq(pair(R.FinishHold(s)), "true/ok", "the measured loss kills it within 5s: kept")
	s.real5s, s.towerHp, s.towerHpRatio = nil, 400, 0.16
	T.eq(pair(R.FinishHold(s)), "true/ok", "under 25%: kept")
	s.towerHp, s.towerHpRatio, s.real5s = 2081, 0.83, 700
	s.enemyAegis, s.nwLead = false, -1500
	T.eq(pair(R.FinishHold(s)), "true/ok", "a little behind, no Aegis: the gate is lifted as before")
	s.nwLead = -3500
	T.eq(pair(R.FinishHold(s)), "false/behind", "clearly behind")
	s.behindStop = false
	T.eq(pair(R.FinishHold(s)), "true/ok", "another gate: unchanged")
	T.ok(R.FinishDropOut("behind"), "a behind drop takes the bot out")
	T.eq(R.FinishBlockSeconds("behind"), R.FINISH_BLOCK_SECONDS)
end)

T.test("enemy Aegis likely: a kill within the Aegis's time and no Aegis of ours since", function()
	local R = rules()
	T.ok(R.EnemyAegisLikely(1439, 1445, false, nil), "Radiant's fresh Aegis, Dire never held one")
	T.ok(not R.EnemyAegisLikely(1439, 1445, false, 1441), "ours since the kill")
	T.ok(R.EnemyAegisLikely(1439, 1445, false, 900), "ours from an older kill")
	T.ok(not R.EnemyAegisLikely(1439, 1745, false, nil), "expired")
	T.ok(not R.EnemyAegisLikely(0, 100, false, nil), "never killed")
end)

T.test("step-out safe distance is at least the tower's reach + 200 (live game df7ed7d 13:55)", function()
	local R = rules()
	-- Safe = attack range 700 + 200 = 900; the tower's reach for the bot was 868: step-outs ended at 903-909.
	T.eq(R.StepOutSafe(900, 868), 1068, "reach + 200 beats 900")
	T.eq(R.StepOutSafe(1200, 868), 1200, "a larger safe distance is kept")
	local x, y = R.StepOutPoint(
		{ x = 0, y = 0 },
		R.StepOutSafe(900, 868),
		{ x = 300, y = 0 },
		{ x = 3000, y = 0 },
		nil,
		{}
	)
	T.ok(math.sqrt(x * x + y * y) >= 868 + 150, "the picked point is at least reach + 150 from the tower")
end)

T.test("tower with no creeps: hold unless it falls in 5s and the bot survives (live game df7ed7d 13:55)", function()
	local R = rules()
	-- Dire mid T1: 4 heroes, no creeps, front 2017+ away; tower 1300 HP at 250 dps of ours = 5.2 s: hold.
	local s = {
		creepsNear = 0,
		frontToTower = 2030,
		towerHp = 1300,
		groupDps = 250,
		towerDps = 100,
		health = 600,
	}
	local verdict, fall = R.TowerNoCreepHold(s)
	T.eq(verdict, "hold", "falls in 5.2 s: hold out of reach")
	T.near(fall, 5.2, 0.01, "fallSecs")
	s.groupDps = 400
	T.eq((R.TowerNoCreepHold(s)), "go", "3.25 s and 325 damage on 600 HP: go in")
	s.health = 400
	T.eq((R.TowerNoCreepHold(s)), "hold", "325 damage is over 60% of 400 HP: hold")
	s.health, s.groupDps = 600, 0
	local v, f = R.TowerNoCreepHold(s)
	T.eq(v, "hold", "no damage: hold")
	T.eq(f, nil, "no fallSecs without damage")
	s.groupDps = 400
	s.creepsNear = 3
	T.eq((R.TowerNoCreepHold(s)), "go", "allied creeps at the tower take the aggro: go")
	s.creepsNear, s.frontToTower = 0, 550
	T.eq((R.TowerNoCreepHold(s)), "go", "the wave is within 600 of the tower: go")
	s.frontToTower, s.stepOutSince = 2030, 3
	T.eq((R.TowerNoCreepHold(s)), "hold", "a step-out 3 s ago keeps the hold though the numbers look good")
	s.stepOutSince = 9
	T.eq((R.TowerNoCreepHold(s)), "go", "past FRONT_HOLD_SECONDS the numbers decide")
end)

T.test("tower with no creeps: a big window takes a backdoored tower (live game 5037a70 63:19-63:27)", function()
	local R = rules()
	-- t=3798-3804: four enemies dead for 60+ s, `window=59 dmg5s=2650`; the group 2000 from Dire's 1152 HP mid T3 read
	-- `groupDps=0` and held. 530 dps x 0.4 - 90 regen = 122/s: 9.4 s + 6 s walk = 15.4 s, under half of 59 s.
	local s = {
		creepsNear = 0,
		frontToTower = 1281,
		towerHp = 1152,
		groupDps = 0,
		towerDps = 150,
		health = 2000,
		windowLeft = 59,
		windowDps = 2650 / 5,
		heroes = 4,
		backdoor = true,
	}
	local verdict, fall, why = R.TowerNoCreepHold(s)
	T.eq(verdict, "go", "the window takes the T3: go in")
	T.eq(why, "window", "the window let it go")
	T.near(fall, 1152 / (530 * 0.4 - 90) + 6, 0.01, "fallSecs with the walk")
	-- The T4 at t=3795 (2600 HP, window 68): 21.3 + 6 = 27.3 s, under 34.
	s.towerHp, s.windowLeft = 2600, 68
	T.eq((R.TowerNoCreepHold(s)), "go", "a full T4 in a 68 s window: go")
	s.windowLeft = 40
	T.eq((R.TowerNoCreepHold(s)), "hold", "27.3 s is over half of a 40 s window: hold")
	s.towerHp, s.windowLeft = 1152, nil
	T.eq((R.TowerNoCreepHold(s)), "hold", "no window: the old rule (no damage read: hold)")
	s.windowLeft, s.windowDps = 59, 200
	T.eq((R.TowerNoCreepHold(s)), "hold", "200 x 0.4 = 80 is under the 90 regen: never falls, hold")
	s.backdoor = true
	s.windowDps, s.stepOutSince = 530, 3
	local held, _, heldWhy = R.TowerNoCreepHold(s)
	T.eq(held, "hold", "a step-out 3 s ago still holds first")
	T.eq(heldWhy, "step-out-window", "but the window would take it: the caller keeps the bot just out of reach")
	s.windowLeft = 20
	T.eq(select(3, R.TowerNoCreepHold(s)), "step-out", "a short window: a plain step-out hold")
	s.windowLeft = 59
	s.stepOutSince, s.walk = nil, 25
	T.eq((R.TowerNoCreepHold(s)), "hold", "a 25 s walk: 9.4 + 25 = 34.4 s, over half of 59 s: hold")
	s.walk = nil
	s.stepOutSince, s.health = nil, 300
	T.eq((R.TowerNoCreepHold(s)), "hold", "150 x 15.4 s over 4 heroes = 579 is over 60% of 300 HP: hold")
	local go = R.TowerNoCreepWindowGo({ windowLeft = 59, windowDps = 200, towerHp = 1152, health = 1600, heroes = 4 })
	T.ok(go, "a T1 (no backdoor): the full 200 dps, 5.8 + 6 s: go")
end)

-- The lane pick itself is LaneSwitchRules.Pick since #614 (tests/test_lane_switch_rules.lua).
T.test("high ground with no creeps: a held tower on the high ground is a T3 or T4", function()
	local R = rules()
	T.ok(R.IsHighGroundTowerName("npc_dota_badguys_tower3_mid"), "T3")
	T.ok(R.IsHighGroundTowerName("npc_dota_badguys_tower4"), "T4")
	T.ok(not R.IsHighGroundTowerName("npc_dota_badguys_tower2_mid"), "T2 is not")
	T.eq(R.NoCreepSwitchLane, nil, "the old pick with the own-creeps gate is gone")
end)

T.test("high ground with no creeps: the leave point is down the lane past the T3's reach", function()
	local R = rules()
	-- Dire mid T3 spot (4024, 3445), the mid lane toward Radiant to the south-west.
	local anchor = { x = 4024, y = 3445 }
	local toward = { x = 2524, y = 1945 }
	local x, y, done = R.LeaveHighGroundPoint(anchor, toward, { x = 4300, y = 3600 }, 700)
	local dist = math.sqrt((x - anchor.x) ^ 2 + (y - anchor.y) ^ 2)
	T.near(dist, 700 + R.LEAVE_HG_PAST, 0.01, "reach + 600 from the spot")
	T.ok(x < anchor.x and y < anchor.y, "toward our side")
	T.ok(not done, "a bot on the high ground still walks")
	local _, _, below = R.LeaveHighGroundPoint(anchor, toward, { x = 2900, y = 2300 }, 700)
	T.ok(below, "a bot already 1600 down the lane holds there")
	T.eq((R.LeaveHighGroundPoint(anchor, anchor, nil, 700)), nil, "no direction: nil")
end)

T.test("gather act: the creep hit last stays the target when its creep turns away (game 107 fix A.4)", function()
	local R = rules()
	-- Game 107 19:22: Dark Willow `act=creeps why=hit attackers=1`, then the creep turned to our wave.
	local s = { heroesNear = 0, creepsOnMe = 0, underTower = false, hp = 0.97, toDie = 99, latched = true }
	T.eq(pair(R.GatherAct(s)), "creeps/latch", "no creep on her, the latched one still near: hit it on")
	s.hp = 0.3
	T.eq(pair(R.GatherAct(s)), "nil/none", "too hurt: no latch")
	s.hp, s.waitAge = 0.97, 1
	T.eq(pair(R.GatherAct(s)), "wait/hold", "a hold running comes first")
	s.waitAge, s.spotHolding = nil, true
	T.eq(pair(R.GatherAct(s)), "wait/spot", "a held spot comes first")
	s.spotHolding, s.heroesNear = false, 1
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "an enemy hero near: the push's hero rules")
	s.heroesNear, s.creepsOnMe = 0, 2
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "creeps on her: hit as before")
end)

T.test("gather act: one or two creeps on a healthy pusher are no reason to step out (#87 item 95)", function()
	local R = rules()
	-- Game 252 t=1939: Primal Beast (why=tower) and Bloodseeker (why=no-target), one creep each, HP 0.98-1.00.
	local function read(over)
		local r = { creeps = 1, hp = 0.98, toDie = 99 }
		for key, value in pairs(over or {}) do
			r[key] = value
		end
		return r
	end
	T.ok(R.GatherShrugs(read()), "one creep on a healthy bot")
	T.ok(R.GatherShrugs(read({ creeps = R.GATHER_SHRUG_CREEPS })), "two")
	T.ok(not R.GatherShrugs(read({ creeps = R.GATHER_SHRUG_CREEPS + 1 })), "three: the old answers")
	T.ok(not R.GatherShrugs(read({ creeps = 0 })), "none on it")
	T.ok(not R.GatherShrugs(read({ hp = R.GATHER_SHRUG_HP - 0.01 })), "hurt")
	T.ok(not R.GatherShrugs(read({ toDie = R.GATHER_SHRUG_SECONDS - 1 })), "the creeps kill it soon")
	T.ok(not R.GatherShrugs(read({ towerHit = true })), "a tower hits it")
	T.ok(not R.GatherShrugs(read({ gathering = true })), "at a gather spot")
	local s = { heroesNear = 0, creepsOnMe = 1, underTower = true, hp = 1, toDie = 99, noTarget = true, shrug = true }
	T.eq(pair(R.GatherAct(s)), "nil/shrug", "Primal Beast under the tower: the push's own step")
	s.underTower = false
	T.eq(pair(R.GatherAct(s)), "nil/shrug", "Bloodseeker, the creep in the tower's reach: the same")
	s.waitAge = 1
	T.eq(pair(R.GatherAct(s)), "wait/hold", "a wait that runs keeps its 2 s")
	s.waitAge = R.GATHER_WAIT_HOLD
	T.eq(pair(R.GatherAct(s)), "nil/shrug", "then the push's own step")
	s.noTarget, s.waitAge = false, nil
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "a creep in reach outside the tower is hit, as before")
	-- The spot of a longer wait ends for a healthy bot when an ally fights the wave.
	local hold = { age = R.GATHER_SPOT_MAX, creepsNearSpot = 3, hp = 0.9, allies = 1 }
	T.eq(pair(R.GatherSpotHold(hold)), "false/ally-fights", "back in")
	hold.age = R.GATHER_SPOT_MAX - 1
	T.eq(pair(R.GatherSpotHold(hold)), "true/hold", "not before GATHER_SPOT_MAX")
	hold.age, hold.hp = 12, 0.5
	T.eq(pair(R.GatherSpotHold(hold)), "true/hold", "hurt: it stays out")
	hold.hp, hold.allies = 0.9, 0
	T.eq(pair(R.GatherSpotHold(hold)), "true/hold", "alone: the game 109 rule, no walk back into the wave")
	hold.allies, hold.creepsOnMe = 1, 1
	T.eq(pair(R.GatherSpotHold(hold)), "true/hold", "still hit: it stays out")
end)

T.test("gather act: the step-out block skips no wait under a tower or too hurt (game 107 fix A.4)", function()
	local R = rules()
	T.ok(not R.GatherSpotBlocks("tower"), "under a tower: steps out")
	T.ok(not R.GatherSpotBlocks("low"), "too hurt: steps out")
	T.ok(R.GatherSpotBlocks("no-target"), "no target: blocked")
	T.ok(R.GatherSpotBlocks("hold"), "a hold: blocked")
end)

T.test("join blocked by fewer-than-alive: one verdict for the join lift and the cap (#165)", function()
	local R = rules()
	-- Game 110 38:44-39:10: 4 alive against 5, mid T3 next, 3 joiners, the bots around 6000 from the Dire Ancient.
	local inputs = {
		tier = 3,
		botToAncient = 6050,
		frontToAncient = 5400,
		joiners = 3,
		alliesNear = 2,
		enemiesAlive = 5,
		enemiesNear = 0,
	}
	local blocked, group, need = R.JoinBlockedByFewerThanAlive(inputs)
	T.ok(blocked, "front inside the range: refused even with the bot outside")
	T.eq(group, 3, "group: the joiners")
	T.eq(need, 5, "need: the enemies alive")
	inputs.frontToAncient = 6500
	T.ok(not R.JoinBlockedByFewerThanAlive(inputs), "bot and front outside the range: joins")
	inputs.botToAncient = 5900
	T.ok(R.JoinBlockedByFewerThanAlive(inputs), "bot inside the range: refused")
	-- The same count the cap uses: LockDesire caps this joiner at 0.4 at that spot.
	T.eq(
		select(
			2,
			R.LockDesire({
				base = 0.55,
				joinCap = 0.7,
				maxPush = 0.7,
				alliesNear = 3,
				enemiesNear = 0,
				enemiesAlive = 5,
				tier = 3,
				nearAncient = true,
			})
		),
		"fewer-than-alive",
		"the cap agrees"
	)
	-- Their Ancient open and us ahead: the enemies seen near count, so the join goes on.
	inputs.ancientOpen, inputs.ahead = true, true
	T.ok(not R.JoinBlockedByFewerThanAlive(inputs), "open Ancient + lead: joins")
	inputs.ancientOpen, inputs.ahead = false, false
	-- Enough allies near for the cap: joins.
	inputs.alliesNear = 5
	T.ok(not R.JoinBlockedByFewerThanAlive(inputs), "5 near: joins")
	inputs.alliesNear = 2
	-- T2 next: the joiner's cap does not apply.
	inputs.tier = 2
	T.ok(not R.JoinBlockedByFewerThanAlive(inputs), "T2: joins")
end)

T.test("finish hold: the last hit on a 10 HP tower outweighs an outdamaged drop (game 119 fix V)", function()
	local R = rules()
	-- Attacks landing in the window: walk in, wind up, fly, then one every spa.
	T.eq(R.HitsInWindow(0, 1.5, 0.5, 0.4, 1.4, 0.3), 1, "lands at 1.2s of 1.5s")
	T.eq(R.HitsInWindow(0, 1.5, 1.3, 0.4, 1.4, 0.3), 0, "still walking in: lands at 2.0s")
	T.eq(R.HitsInWindow(2, 1.5, 1, 0.3, 0.7, 0), 2, "walks in under the Glyph, hits at 2.3s and 3.0s")
	-- Game 119 t=2202: Death Prophet, Glyph over, Dire's second T4 at 10 HP:
	-- `finish-drop why=outdamaged allies=3 enemies=1 dmg5s=732 towerHp=10 hp=0.67 coming=4 nwLead=7815 enemyDmg5s=2748`.
	-- The log has only the HP ratio: health 1400 is assumed (0.67 of about 2100). Age: held 22s minus the 7s Glyph.
	local s = {
		towerAlive = true,
		allies = 3,
		enemiesNear = 1,
		damage5s = 732,
		towerHp = 10,
		hp = 0.67,
		age = 14,
		enemiesComing = 4,
		nwLead = 7815,
		enemyDamage5s = 2748,
		health = 1400,
	}
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "no hit data: dropped as before")
	s.ourHits, s.glyphLeft = 120, 0
	local keep, why, overrode = R.FinishHold(s)
	T.eq(keep, true, "kept")
	T.eq(why, "last-hit", "one hit kills it")
	T.eq(overrode, "outdamaged", "the drop it skipped")
	s.lastHitExpired = true
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "past its first window: the drop comes back")
	s.lastHitExpired = nil
	s.ourHits = 8
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "our hits fall short of 10 HP")
	s.ourHits, s.health = 120, 800
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "2748 * 1.5 / 5 = 824 >= 800: the bot dies first")
	s.health, s.hp = 1400, 0.25
	T.eq(select(2, R.FinishHold(s)), "low-hp", "the other drops still apply")
	-- Game 119 t=2199: Sniper under the Glyph with about 3s left, focused:
	-- `finish-drop why=outdamaged allies=5 enemies=2 towerHp=10 hp=0.37 coming=3 enemyDmg5s=1624`. Health 850 and the
	-- tower's 400 on it are assumed.
	s = {
		towerAlive = true,
		glyphed = true,
		allies = 5,
		enemiesNear = 2,
		damage5s = 1252,
		towerHp = 10,
		hp = 0.37,
		age = 11,
		enemiesComing = 3,
		nwLead = 7815,
		enemyDamage5s = 1624,
		health = 850,
		focused = true,
		towerDamage5s = 400,
		ourHits = 300,
		glyphLeft = 2.9,
	}
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "Glyph 2.9s left: over FINISH_LAST_HIT_GLYPH_LEFT, dropped")
	-- Game 119 t=2200: Viper, `glyph-wait ... left=2.4`: still over the 2s limit.
	s.glyphLeft = 2.4
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "Glyph 2.4s left: dropped")
	-- With 1.5s left the horizon is 3s: (1624 + 400) * 3 / 5 = 1214 >= 850, Sniper dies first.
	s.glyphLeft = 1.5
	T.eq(select(2, R.FinishHold(s)), "outdamaged", "it dies before the tower can be hit")
	-- With 0.8s left: the focused 2.5s burst (2024 / 2 = 1012) kills 950 HP, the 2.3s horizon (931) does not.
	s.glyphLeft, s.health = 0.8, 950
	keep, why, overrode = R.FinishHold(s)
	T.eq(why, "last-hit", "it outlives the Glyph and the hit: kept under the Glyph")
	T.eq(overrode, "outdamaged", "the focused drop it skipped")
	-- A stronger team arriving is skipped the same way; a Glyph-free hold with no drop stays "ok".
	s.nwLead, s.glyphed = 500, false
	keep, why, overrode = R.FinishHold(s)
	T.eq(why, "last-hit", "stronger skipped too")
	T.eq(overrode, "stronger", "the first drop it skipped")
	s.enemiesComing, s.focused, s.enemyDamage5s = 0, false, nil
	T.eq(select(2, R.FinishHold(s)), "ok", "nothing to override")
end)

T.test("dead window: high ground needs a ready team and the time (#12, game 122 25:09)", function()
	local R = rules()
	-- t=1509: `dire advantage-start why=dead2 respawnLeft=22` on goodguys_tower3_mid. Dire at TA 0.83, Lone Druid 0.56,
	-- Dazzle 0.57, Keeper 0.34, Huskar 0.27: the average (0.51) passes, Huskar under 0.3 does not.
	local s = {
		why = "dead2",
		targetHg = true,
		alive = 5,
		avgHp = (0.83 + 0.56 + 0.57 + 0.34 + 0.27) / 5,
		minHp = 0.27,
		far = 0,
		eta = 3,
		respawnLeft = 22,
	}
	local go, why = R.DeadWindowTarget(s)
	T.ok(not go, "one hero under 0.3: no high ground")
	T.eq(why, "hg-not-ready", "the lowest HP clause")
	s.minHp = 0.34
	T.eq(select(2, R.DeadWindowTarget(s)), "ready", "everyone at 0.3+, average 0.5+, grouped, 22s for 3 + 10: goes")
	s.avgHp = 0.45
	T.eq(select(2, R.DeadWindowTarget(s)), "hg-not-ready", "average under half")
	s.avgHp, s.far = 0.6, 1
	T.eq(select(2, R.DeadWindowTarget(s)), "hg-not-ready", "one hero away from the group")
	-- t=1612: `advantage-start why=dead2 respawnLeft=15`; a 6s walk leaves under 10s at the tower.
	s.far, s.eta, s.respawnLeft = 0, 6, 15
	T.eq(select(2, R.DeadWindowTarget(s)), "short-window", "15s left for a 6s walk + 10s at the tower")
	s.respawnLeft = nil
	T.ok(R.DeadWindowTarget(s), "no respawn read: only the readiness")
	s.minHp, s.respawnLeft, s.eta = 0.27, 22, 3
	s.targetHg = false
	T.eq(select(2, R.DeadWindowTarget(s)), "outer", "a T1 / T2 is not gated")
	s.targetHg = true
	s.why = "dead3+aegis"
	T.eq(select(2, R.DeadWindowTarget(s)), "hg-not-ready", "dead3 with the Aegis is gated too")
	for _, other in ipairs({ "wipe", "aegis", "keep" }) do
		s.why = other
		T.eq(select(2, R.DeadWindowTarget(s)), "not-dead", other .. " is not gated here")
	end
end)

T.test("dead window: group walk time and the outer-lane pick (#12, game 122 fix)", function()
	local R = rules()
	T.eq(R.GroupEta({}, 0, 0), 0, "no member")
	-- One at hitting distance, one 1600 away at 300 speed: (0 + 3) / 2.
	T.near(R.GroupEta({ { x = 700, y = 0, speed = 300 }, { x = 0, y = 1600, speed = 300 } }, 0, 0), 1.5, 0.01, "mean")
	local lanes = {
		[1] = { go = true, dist = 9000 },
		[2] = { go = false, dist = 1500 },
		[3] = { go = true, dist = 7000 },
	}
	T.eq(R.DeadWindowLane(lanes), 3, "the nearest lane that goes")
	lanes[1].go, lanes[3].go = false, false
	T.eq(R.DeadWindowLane(lanes), nil, "none goes: no window")
	T.eq(R.DeadWindowLane({}), nil, "no lane building")
end)

T.test("hit-hero: every enemy tower that covers the chase, invulnerable T4 included (#12, game 122 25:02)", function()
	local R = rules()
	-- t=1502: TA at -5244,-5279 hitting toward Viper at -6275,-5254 (step=hit-hero ... to=-6275,-5254). The mid T3 is
	-- at its T3_FALLBACK_SPOTS point; the T4 spot is approximate (the log has no Radiant T4 location).
	local t3 = { x = -4314, y = -3887, range = 700, tier = 3 }
	local t4 = { x = -5600, y = -5000, range = 700, tier = 4 }
	local index, why = R.CoveringTower({ t3, t4 }, -5244, -5279, -6275, -5254)
	T.eq(index, 2, "the T4 covers Viper")
	T.eq(why, "covered", "why")
	local nearest
	index, why, nearest = R.CoveringTower({ t3 }, -5244, -5279, -6275, -5254)
	T.eq(index, nil, "the T3 alone does not")
	T.eq(why, "clear", "out of its reach")
	T.eq(nearest, 1, "the nearest tower is named")
	-- The target between the bot and the T4: in front.
	T.eq(select(2, R.CoveringTower({ t4 }, -5244, -5279, -5400, -5100)), "in-front", "target in front of the tower")
	T.eq(select(2, R.CoveringTower({}, 0, 0, 100, 0)), "no-tower", "no tower")
	-- Two towers cover: the higher tier is the one read.
	local nearT3 = { x = -6000, y = -5600, range = 700, tier = 3 }
	T.eq(R.CoveringTower({ nearT3, t4 }, -5244, -5279, -6275, -5254), 2, "the T4 over a T3")
end)

T.test("high ground: the ordinary push's go reads the same readiness (#12, game 122 second task)", function()
	local R = rules()
	local function read(hps)
		local sum, low = 0, 1
		for _, hp in ipairs(hps) do
			sum, low = sum + hp, math.min(low, hp)
		end
		return { alive = #hps, avgHp = sum / #hps, minHp = low, far = 0 }
	end
	-- t=1486-1487 (`lock-capped ... hgMode=go` at Radiant's mid T3): Huskar, TA, Keeper 1.00, Dazzle 0.96, Lone Druid
	-- not logged (taken as 1.00). The group was healthy when it went up: the rule lets it go.
	T.eq(select(2, R.HgReady(read({ 1, 1, 1, 0.96, 1 }))), "ready", "t=1486: a healthy group goes")
	-- t=1502: TA 0.98, Lone Druid 0.81, Dazzle 0.72, Keeper 0.82, Huskar 0.31.
	T.eq(select(2, R.HgReady(read({ 0.98, 0.81, 0.72, 0.82, 0.31 }))), "ready", "t=1502: Huskar still at 0.31")
	-- t=1507: Huskar 0.23 (bb-rewrite / lock-capped hp=0.23): the group holds.
	T.eq(select(2, R.HgReady(read({ 0.98, 0.81, 0.72, 0.82, 0.23 }))), "hg-not-ready", "t=1507: one under 0.3")
	local spread = read({ 1, 1, 1 })
	spread.far = 1
	T.ok(not R.HgReady(spread), "one far from the group")
	T.ok(not R.HgReady({ alive = 0 }), "nobody counted")
	-- The dead window reads the same rule.
	local s = read({ 0.98, 0.81, 0.72, 0.82, 0.23 })
	s.why, s.targetHg = "dead2", true
	T.eq(select(2, R.DeadWindowTarget(s)), "hg-not-ready", "same answer in a dead window")
end)

-- #12, game 213 t=2483-2496: Pudge `window-end-withdraw ... allies=0 hp=0.74`, then `window-end-stay why=fight-wins
-- allies=0 hp=0.30` at t=2488 ended the walk home, and he died at t=2496 (tracker #87 item 198).
T.test("window end: a hurt bot alone gets no fight-wins stay (game 213 t=2488, Pudge)", function()
	local R = rules()
	local s = {
		windowOn = false,
		sinceEnd = 5,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 1,
		inFight = true,
		stronger = true,
		hp = 0.30,
		alliesAlive = 3,
		enemiesAlive = 2,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/low-alone", "30% HP, nobody near: walks home")
	s.hp = 0.65
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "65% HP: the won fight still stays")
	s.hp, s.alliesNear = 0.30, 2
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "an ally near: the won fight still stays")
	s.alliesNear, s.hp = 1, nil
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "HP not read: as before")
	-- The latch: low-alone is not a soft answer, so it applies at once after a fight-wins stay.
	local w, why =
		R.WindowEndLatch({ active = false, why = "fight-wins", changedAt = 2488 }, 2489, true, "low-alone", false)
	T.eq(pair(w, why), "true/low-alone", "applies at once")
end)

-- #87, the maintainer's decision of 2026-12-28 (goodnight question 19): the fight-wins stay holds only with 2 allies
-- within 1200. Game 276 t=2827: Undying's deep-base walk out of Radiant's base (alive=5/4, end=respawn) stopped on a
-- fight-wins stay with 4 allies in the 3 s read within 1600 but 1 within 1200; he died at t=2832.
T.test("window end: a won fight stays only with 2 allies within 1200 (game 276 t=2827, Undying)", function()
	local R = rules()
	local s = {
		windowOn = false,
		sinceEnd = 7,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 5,
		inFight = true,
		stronger = true,
		hp = 0.94,
		alliesAlive = 5,
		enemiesAlive = 4,
		respawnSoon = 0,
		respawnEnd = true,
		deepBase = true,
		fightAllies = 2,
	}
	local withdraw, why, refused = R.WindowEndWithdraw(s)
	T.eq(pair(withdraw, why), "true/deep-base", "1 ally within 1200: the walk home goes on")
	T.eq(refused, true, "the refusal is reported")
	s.fightAllies = 3
	withdraw, why, refused = R.WindowEndWithdraw(s)
	T.eq(pair(withdraw, why), "false/fight-wins", "2 allies within 1200: the stay holds")
	T.ok(not refused, "no refusal")
	s.fightAllies = nil
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "count not read: as before")
	-- Outside the deep base, refused, the plain walk.
	s.respawnEnd, s.deepBase, s.alliesNear, s.fightAllies = false, false, 1, 1
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "alone in their half: walks home")
	-- A refused stay still lets the strength push's close-out hold the bot (why=strength-go).
	s.closeOut = true
	withdraw, why, refused = R.WindowEndWithdraw(s)
	T.eq(pair(withdraw, why), "false/strength-go", "the close-out still holds")
	T.eq(refused, true, "after a refused fight stay")
end)

-- #87 item 315 (headless games 284-294): a walk refused its fight-wins stay came back to it 0.3-3 s later, when the
-- count within 1200 or the fight read changed for one 0.25 s tick. Game 292 t=3038: Earthshaker deep in Radiant's base
-- after end=respawn, `window-end-withdraw why=deep-base ... alive=5/2 respawnSoon=3 near=1`, then at t=3039
-- `window-end-stay why=fight-wins ... near=2` and `window-end-walk-stop why=fight-wins walk=deep-base since=0.6`; he
-- died at t=3044. Game 289 t=3864-3865: Primal Beast, the same with near=2 on both lines (the fight read flipped).
T.test("window end: a won fight does not end a young walk home (games 292 and 289, #87 item 315)", function()
	local R = rules()
	local s = {
		windowOn = false,
		sinceEnd = 2,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 4,
		inFight = true,
		stronger = true,
		hp = 0.88,
		alliesAlive = 5,
		enemiesAlive = 2,
		respawnSoon = 3,
		respawnEnd = true,
		deepBase = true,
		fightAllies = 2,
	}
	local function step(prev, now)
		local withdraw, why = R.WindowEndWithdraw(s)
		local active, latchWhy, changedAt, held = R.WindowEndLatch(prev, now, withdraw, why, false)
		return { active = active, why = latchWhy, changedAt = changedAt }, held
	end
	local walk, held = step(nil, 3038)
	T.eq(pair(walk.active, walk.why), "true/deep-base", "t=3038: 1 ally within 1200, the walk starts")
	T.ok(not held, "a first answer is never held")
	s.fightAllies, s.hp = 3, 0.77
	local after, held2 = step(walk, 3039)
	T.eq(pair(after.active, after.why), "true/deep-base", "t=3039: 2 allies within 1200 for a tick, the walk goes on")
	T.eq(held2, true, "held")
	T.eq(after.changedAt, 3038, "the walk keeps its start")
	local later = step(after, 3044.5)
	T.eq(pair(later.active, later.why), "false/fight-wins", "6 s into the walk, a won fight with 2 allies stays")
	-- A group-join or a new window ends the walk once it is 3 s old (2026-12-29 decision, Q3); a finish hold at once.
	T.eq(pair(R.WindowEndLatch(walk, 3039, false, "join", false)), "true/deep-base", "a group-join 1 s in: held")
	T.eq(pair(R.WindowEndLatch(walk, 3041, false, "join", false)), "false/join", "a group-join 3 s in")
	T.eq(pair(R.WindowEndLatch(walk, 3041, false, "window", false)), "false/window", "a new window 3 s in")
	T.eq(pair(R.WindowEndLatch(walk, 3039, false, "finishing", false)), "false/finishing", "a finish hold at once")
	-- A stay that holds is not latched by this rule: stay -> walk is at once.
	local stay = { active = false, why = "fight-wins", changedAt = 3862 }
	T.eq(
		pair(R.WindowEndLatch(stay, 3864, true, "deep-base", false)),
		"true/deep-base",
		"g289 t=3864: the walk at once"
	)
end)

-- #87 item 312, the maintainer's rules "4/5 enemy alive then we should get back" (2026-12-24) and "do not wait, back off"
-- when the team has nothing to do in enemy base (2026-12-28). Game 283 t=2002: the Aegis window ended
-- (`advantage-end why=aegis-hg alive=5/4`), four Dire bots about 1250 from Radiant's Ancient at the top tier 3 (2343 of 2500
-- HP) stayed on `window-end-stay why=allies allies=3 ... respawnSoon=1 theirs=5 rax=1`; at t=2010 the window ended as a
-- lost fight and three of them died at t=2012-2017.
T.test("window end: no allies or join stay in their base after any window end (game 283 t=2002)", function()
	local R = rules()
	local s = {
		windowOn = false,
		sinceEnd = 0,
		pushedIn = true,
		enemyHalf = true,
		towerNear = false,
		alliesNear = 4,
		hp = 0.98,
		alliesAlive = 5,
		enemiesAlive = 4,
		respawnSoon = 1,
		respawnEnd = false,
		deepBase = false,
		fightAllies = 4,
		enemyBase = true,
		raxDown = 1,
		towersUp = 6,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "inBase not read: the allies stay as before")
	s.inBase = true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "t=2002 in their base: the walk home")
	s.joiners = 4
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "no join stay in their base either")
	s.joiners = nil
	s.inBase = false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "out of their base: the allies stay holds")
	-- What still holds in their base: a finish, a won fight with 2 allies within 1200, the close-outs.
	s.inBase, s.finishing = true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/finishing", "a finish hold")
	s.finishing, s.inFight, s.stronger = false, true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/fight-wins", "a won fight with 3 within 1200")
	s.inFight, s.stronger, s.enemiesAlive, s.respawnSoon = false, false, 3, 0
	T.eq(pair(R.WindowEndWithdraw(s)), "false/outnumber", "the base close-out: 5 against 3, a barracks down")
	s.closeOut = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/strength-go", "the strength close-out")
	-- A lost fight still takes everyone home.
	s.closeOut, s.losing = nil, true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "t=2010 losing-fight: home")
end)

-- #87 / #327, the maintainer's decision of 2026-12-29 (Q49: "when the enemy T4s are dead, the high-ground ready hold
-- and the deep-base pull home are skipped"). Game 322 t=3679: Dire, 5 alive against 4, both Radiant T4s down (the
-- Ancient at 59%), mid T3 standing, two barracks down: `window-end-withdraw why=deep-base allies=3 enemyHalf=true
-- alive=5/4 respawnSoon=0 deep=1 theirs=4 rax=2`; at t=3695-3696 `join-vs-home winner=home why=deep-base joiners=3
-- allies=2|0 alive=5/5`.
T.test("window end: with both of their T4s down no deep-base walk home (game 322 t=3679, Q49)", function()
	local R = rules()
	local s = {
		windowOn = false,
		sinceEnd = 1,
		pushedIn = true,
		enemyHalf = true,
		towerNear = false,
		alliesNear = 3,
		alliesAlive = 5,
		enemiesAlive = 4,
		respawnSoon = 0,
		respawnEnd = true,
		deepBase = true,
		inBase = true,
		enemyBase = true,
		raxDown = 2,
		towersUp = 1,
		hp = 0.94,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "a T4 stands: the walk home as before")
	s.t4sDown = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "t=3679: both T4s down, 3 of ours there, 5 against 4: stays")
	-- Beastmaster alone with three joiners, still 5 against 4.
	s.alliesNear, s.joiners = 1, 3
	T.eq(pair(R.WindowEndWithdraw(s)), "false/join", "the group push keeps him")
	s.joiners = nil
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "alone and not asked into a push: home")
	s.alliesNear, s.alliesAlive, s.enemiesAlive, s.respawnSoon = 3, 3, 3, 1
	T.eq(
		pair(R.WindowEndWithdraw(s)),
		"true/enemy-half",
		"fewer of ours alive than theirs (3 against 3+1 back soon): home"
	)
	s.alliesAlive, s.enemiesAlive, s.respawnSoon, s.losing = 5, 4, 0, true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a lost fight still takes everyone home")
	-- t=3695: 5 against 5 (one of theirs back), three of ours there or three joiners: the deep-base walk as before
	-- (2026-12-29 decision: the stay holds only while fewer than five of theirs live).
	s.losing, s.enemiesAlive = nil, 5
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "5 against 5: home, as before")
	s.enemiesAlive, s.respawnSoon = 4, 1
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "4 alive and 1 back soon count as five")
	s.respawnSoon, s.enemiesAlive = 0, nil
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "their alive not read: as before")
	s.enemiesAlive = 4
	-- In their base after another end (our deaths, a buyback): the stay holds again too.
	s.losing, s.respawnEnd, s.deepBase = nil, false, false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "in their base, T4s down: the allies stay")
	s.t4sDown = nil
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a T4 stands: no stay in their base (#87 item 312)")
end)

-- #87 / #327 item 62, the maintainer's decision of 2026-12-29 (Q7 / Q18: "high-ground wait: correct, don't count for
-- human far away"). Game 314 t=2915-2954: three bots at Radiant's mid rim held on `hg-ready-hold ... far=1` for the
-- human split-pushing another lane.
T.test("high-ground ready read: a human far from the bots is left out, a far bot is not (game 314 t=2926)", function()
	local R = rules()
	-- Three bots together, the human 2500 to the side.
	local xs, ys = { 0, 100, 200, 2600 }, { 0, 0, 0, 0 }
	local keep, apart = R.HgReadyKeep(xs, ys, { false, false, false, true })
	T.eq(keep[4], false, "the far human is left out")
	T.ok(keep[1] and keep[2] and keep[3], "the bots count")
	T.near(apart[4], 2500, 0.01, "his distance to the bots' centre")
	keep = R.HgReadyKeep({ 0, 100, 200, 900 }, ys, { false, false, false, true })
	T.eq(keep[4], true, "a human with the group counts")
	keep = R.HgReadyKeep(xs, ys, { false, false, false, false })
	T.eq(keep[4], true, "a far bot still counts (and holds the go)")
	keep = R.HgReadyKeep({ 0, 2600 }, { 0, 0 }, { true, true })
	T.ok(keep[1] and keep[2], "no bot in the read: everybody kept")
	T.eq(#R.HgReadyKeep({}, {}, {}), 0, "nobody")
end)

-- #87, the maintainer's decision of 2026-12-29 (Q3: "a walk home lasts at least 3 s (stops back-and-forth), and a bot
-- finishes a barracks only if it dies within about 3 s"). Game 314 t=2200-2220: Bloodseeker at Radiant's bottom ranged
-- barracks walked home (`window-end-withdraw why=enemy-half ... since=7`), was turned back by a new window
-- (`window-end-walk-stop why=window ... since=7.0`) and died there at t=2220.
T.test(
	"window end: a walk home lasts 3 s; a barracks is finished only when it falls within 3 s (game 314, Q3)",
	function()
		local R = rules()
		local function latch(prev, now, withdraw, why)
			local a, w, _, held, by = R.WindowEndLatch(prev, now, withdraw, why, false)
			return string.format("%s/%s/%s/%s", tostring(a), tostring(w), tostring(held), tostring(by))
		end
		local walk = { active = true, why = "enemy-half", changedAt = 2200 }
		T.eq(
			latch(walk, 2201, false, "window"),
			"true/enemy-half/true/min-walk",
			"a new window 1 s in: the walk goes on"
		)
		T.eq(latch(walk, 2202, false, "strength-go"), "true/enemy-half/true/min-walk", "the close-out too")
		T.eq(latch(walk, 2202, false, "outnumber"), "true/enemy-half/true/min-walk", "the base close-out too")
		T.eq(latch(walk, 2203, false, "window"), "false/window/false/nil", "3 s in: the window wins")
		T.eq(latch(walk, 2201, false, "allies"), "true/enemy-half/true/nil", "a soft stay: its own 6 s hold")
		for _, why in ipairs({ "our-half", "not-in", "late", "no-end", "finishing", "finishing-rax" }) do
			T.eq(latch(walk, 2200.5, false, why), "false/" .. why .. "/false/nil", why .. ": at once")
		end
		T.eq(latch(walk, 2201, true, "deep-base"), "true/deep-base/false/nil", "walk to walk: no hold")
		T.eq(
			latch({ active = false, why = "allies", changedAt = 2200 }, 2201, true, "tower"),
			"false/allies/true/nil",
			"stay to walk: only the soft 6 s hold, as before"
		)
		T.eq(latch({ active = false, why = "window", changedAt = 2200 }, 2201, true, "tower"), "true/tower/false/nil")

		-- The barracks: 3 s at our hitters' attack damage per second.
		local fits, fallIn = R.RaxFinishFits(300, 120)
		T.ok(fits, "300 HP at 120 a second: 2.5 s")
		T.near(fallIn, 2.5, 0.001)
		T.eq(R.RaxFinishFits(361, 120), false, "3.0 s plus: the walk home")
		T.ok(R.RaxFinishFits(360, 120), "exactly 3 s: finished")
		T.eq(select(2, R.RaxFinishFits(300, 0)), nil, "nobody hits it")
		T.eq(R.RaxFinishFits(nil, 100), false, "HP not read")

		-- WindowEndWithdraw: t=2200, Bloodseeker at the barracks, one ally near, 3 of ours against 2.
		local s = {
			windowOn = false,
			sinceEnd = 7,
			pushedIn = true,
			enemyHalf = true,
			towerNear = false,
			alliesNear = 2,
			alliesAlive = 3,
			enemiesAlive = 2,
			hp = 0.87,
		}
		T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a barracks that takes longer: home")
		s.raxFinishing = true
		T.eq(pair(R.WindowEndWithdraw(s)), "false/finishing-rax", "one that falls within 3 s: finished")
		s.finishing = true
		T.eq(pair(R.WindowEndWithdraw(s)), "false/finishing", "a finish hold keeps its own name")
		s.finishing, s.sinceEnd = nil, 30
		T.eq(pair(R.WindowEndWithdraw(s)), "false/late", "the walk is over anyway")
	end
)

-- #87, the maintainer's decision of 2026-12-29 (O2): a new window does not turn a walk home back when the enemy respawns
-- before the bot could walk back and finish (respawn left < walk back at its move speed + the 3 s finish bound; no
-- flat 15 s). Game 314 t=2207: Bloodseeker walked home from Radiant's bottom barracks (-4032,-5816 at t=2200; at
-- -4100,-4049 at t=2208, 1768 away), `advantage-start why=dead2 respawnLeft=6` turned him back
-- (`window-end-walk-stop why=window ... since=7.0`) and he died there at t=2220. Speed 335 is an assumption (the log
-- prints none; base 290 in npc_dota_hero_bloodseeker.txt, game data 2026-12-11, and he owned boots): the case holds up
-- to about 520 (1768 / 520 + 3 = 6.4 s, over the 6 s left).
T.test("window end: a new window does not end a walk home when the enemy respawns first (game 314, O2)", function()
	local R = rules()
	local keep, back = R.RespawnBeforeBack(6, 1768, 335)
	T.ok(keep, "6 s left, 5.3 s back + 3 s finish: the walk goes on")
	T.near(back, 1768 / 335, 0.001)
	T.eq(R.RespawnBeforeBack(20, 1768, 335), false, "20 s left: time to walk back and finish")
	T.eq(R.RespawnBeforeBack(8.2, 1768, 335), true, "just short of 8.3 s: the walk goes on")
	T.eq(R.RespawnBeforeBack(8.3, 1768, 335), false, "8.3 s: enough")
	T.eq(R.RespawnBeforeBack(nil, 1768, 335), false, "nobody dead (an Aegis window): the window wins")
	T.eq(R.RespawnBeforeBack(6, nil, 335), false, "no walk start: the window wins")
	T.eq(select(2, R.RespawnBeforeBack(6, 1000, nil)), 1000 / 300, "speed not read: 300")
	T.eq(select(2, R.RespawnBeforeBack(6, 1000, 0)), 1000 / 100, "speed floor 100")

	local function latch(prev, now, withdraw, why, respawnWalk)
		local a, w, _, held, by = R.WindowEndLatch(prev, now, withdraw, why, false, respawnWalk)
		return string.format("%s/%s/%s/%s", tostring(a), tostring(w), tostring(held), tostring(by))
	end
	local walk = { active = true, why = "enemy-half", changedAt = 2200.5 }
	T.eq(
		latch(walk, 2207.5, false, "window", true),
		"true/enemy-half/true/respawn-walk",
		"t=2207: 7 s into the walk, respawnLeft=6: the walk goes on"
	)
	T.eq(latch(walk, 2207.5, false, "window", false), "false/window/false/nil", "respawn long enough: the window wins")
	T.eq(latch(walk, 2207.5, false, "window", nil), "false/window/false/nil", "no read: as before")
	T.eq(latch(walk, 2201, false, "window", true), "true/enemy-half/true/respawn-walk", "a young walk too")
	T.eq(latch(walk, 2207.5, false, "finishing", true), "false/finishing/false/nil", "only a new window is held")
	T.eq(
		latch({ active = false, why = "fight-wins", changedAt = 2199 }, 2207.5, false, "window", true),
		"false/window/false/nil",
		"no walk running: nothing to keep"
	)
end)

-- #87, the maintainer's decision of 2026-12-30 (D1): the walk home ends out of danger (off their high ground, outside
-- every enemy tower's reach plus a margin), not at the river line; with 3 or more of theirs unaccounted for it keeps the
-- old end. Tower reach from the game data (GameValues.Tower[1..4].AttackRange 700, scripts/npc/npc_units.txt).
T.test("window end: the walk ends out of danger, not at the river line (D1)", function()
	local R = rules()
	T.eq(R.WINDOW_END_TOWER_REACH, 700, "tower reach from game_values.lua")
	T.eq(R.WINDOW_END_SAFE_MARGIN, 600, "margin")
	T.eq(R.WINDOW_END_TOWER_RANGE, 1300, "the walk's tower read is reach + margin, as before")
	-- Game 314 t=2200-2208: Bloodseeker's walk out of Radiant's base (`window-end-withdraw ... anc=1944 base=1`, then
	-- `window-end-walk-stop ... deep=1`): still on their high ground, not safe.
	T.eq(pair(R.WindowEndSafeSpot(1944, -1)), "false/hg", "game 314 t=2200, anc=1944")
	T.eq(pair(R.WindowEndSafeSpot(3500, -1)), "false/hg", "the edge of their base")
	T.eq(pair(R.WindowEndSafeSpot(5200, 900)), "false/tower", "off the high ground, 900 from a tower")
	T.eq(pair(R.WindowEndSafeSpot(5200, 1300)), "false/tower", "1300: still within reach + margin")
	T.eq(pair(R.WindowEndSafeSpot(5200, -1)), "true/safe", "no tower within 1300")
	T.eq(pair(R.WindowEndSafeSpot(nil, -1)), "false/no-read", "no Ancient read")
	T.eq(pair(R.WindowEndSafeSpot(-1, -1)), "false/no-read", "Ancient not found")
	T.eq(pair(R.WindowEndSafe({ ancientDist = 5200, towerDist = -1, unaccounted = 2 })), "true/safe", "2 unaccounted")
	T.eq(
		pair(R.WindowEndSafe({ ancientDist = 5200, towerDist = -1, unaccounted = 3 })),
		"false/unaccounted",
		"3 unaccounted: the old end"
	)
	T.eq(pair(R.WindowEndSafe({ ancientDist = 5200, towerDist = -1 })), "false/no-read", "count not read")
	T.eq(pair(R.WindowEndSafe({ ancientDist = 1944, towerDist = -1, unaccounted = 0 })), "false/hg", "spot first")
	-- The count: alive enemies not seen in the last 5 s; never seen counts.
	T.eq(R.WindowEndUnaccounted({ 0, 1, 4.9, 5 }), 0, "all seen within 5 s")
	T.eq(R.WindowEndUnaccounted({ 0, 7, false, 30, 2 }), 3, "7 s, never, 30 s")
	T.eq(R.WindowEndUnaccounted({}), 0, "all dead")

	-- The walk rule: safe ends the walk after the stays, and a nil read keeps the old answers.
	local s = { sinceEnd = 8, pushedIn = true, enemyHalf = true, towerNear = false, alliesNear = 1 }
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "no safe read: the walk goes on as before")
	s.safe = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/safe", "out of danger in their half: the walk ends")
	s.respawnEnd, s.deepBase = true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/safe", "a deep-base walk that is off their high ground now")
	s.respawnEnd, s.deepBase = nil, nil
	s.inFight, s.stronger, s.hp = true, true, 0.3
	T.eq(pair(R.WindowEndWithdraw(s)), "true/low-alone", "a hurt bot alone in a fight still walks")
	s.inFight, s.stronger, s.hp = nil, nil, nil
	s.alliesNear, s.alliesAlive, s.enemiesAlive = 3, 5, 3
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "a group stay answers first")
	s.alliesNear, s.enemyHalf = 1, false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/our-half", "home")
	-- Farm stops its walk on safe (no why=finish walk on to our half).
	local F = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	T.ok(F.WindowEndWalkStops("safe"), "farm's walk stops on safe")
	T.ok(not F.WindowEndWalkStops("our-half"), "our half: the old finish walk to the goal")
end)

-- D1: a lone bot at their T2 leaves and does not push the same tower again until a group read allows it.
T.test("window end: a lone bot leaves a T2 and does not push the same tower again (D1 no-return)", function()
	local R = rules()
	local function latch(prev, now, withdraw, why)
		local a, w = R.WindowEndLatch(prev, now, withdraw, why, false)
		return tostring(a) .. "/" .. tostring(w)
	end
	-- At their bottom T2 in their half, alone: the walk runs (why=enemy-half; why=tower only out of their half).
	local s = { sinceEnd = 2, pushedIn = true, enemyHalf = true, towerNear = true, alliesNear = 1 }
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "in reach of their T2: walk")
	-- 6 s later, 1500 from the T2 and off their high ground, 1 of theirs unaccounted: safe.
	T.eq(pair(R.WindowEndSafe({ ancientDist = 6200, towerDist = -1, unaccounted = 1 })), "true/safe", "out of danger")
	s.towerNear, s.safe = false, true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/safe", "the walk ends")
	local walk = { active = true, why = "enemy-half", changedAt = 2 }
	T.eq(latch(walk, 8, false, "safe"), "false/safe", "6 s into the walk: it ends")
	T.eq(latch(walk, 3.5, false, "safe"), "true/enemy-half", "a walk under 3 s goes on (min-walk)")
	-- The guard arms on safe, our half and a new window; not on a stay or while walking.
	T.ok(R.WindowEndNoReturnArms(true, false, "safe"), "walk ended on safe")
	T.ok(R.WindowEndNoReturnArms(false, false, "safe"), "safe at the end, no walk")
	T.ok(R.WindowEndNoReturnArms(true, false, "our-half"), "the old end (3+ unaccounted)")
	T.ok(R.WindowEndNoReturnArms(true, false, "window"), "a new window ended the walk")
	T.ok(not R.WindowEndNoReturnArms(false, false, "window"), "a window with no walk running")
	T.ok(not R.WindowEndNoReturnArms(false, false, "our-half"), "home at the end, no walk")
	T.ok(not R.WindowEndNoReturnArms(true, true, "tower"), "still walking")
	for _, stay in ipairs({ "allies", "join", "fight-wins", "finishing", "strength-go", "outnumber" }) do
		T.ok(not R.WindowEndNoReturnArms(true, false, stay), stay .. ": a group stay, no guard")
	end
	-- Pushing the same lane is capped, the others are free.
	local LANE_BOT, LANE_MID = 3, 2
	T.eq(
		pair(R.WindowEndPushCap(0.8, false, LANE_BOT, LANE_BOT, false)),
		"0/true",
		"the same lane: no push (games 328 / 329)"
	)
	T.eq(pair(R.WindowEndPushCap(0.8, false, LANE_BOT, LANE_MID, false)), "0.8/false", "another lane: free")
	T.eq(
		pair(R.WindowEndPushCap(0.2, false, LANE_BOT, LANE_BOT, false)),
		"0/true",
		"under the walk cap: no push either"
	)
	T.eq(pair(R.WindowEndPushCap(0.8, true, nil, LANE_MID, false)), "0.25/true", "walking: every lane, as before")
	T.eq(pair(R.WindowEndPushCap(0.8, true, nil, LANE_MID, true)), "0.8/false", "a high-ground pull-out")
	T.eq(pair(R.WindowEndPushCap(0.8, false, nil, LANE_BOT, false)), "0.8/false", "no guard")
	-- The guard holds alone, and lifts on a group read.
	local reads = { near = 1, alliesAlive = 5, enemiesAlive = 3, respawnSoon = 0 }
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "false/nil", "alone: capped")
	reads.near = 2
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "false/nil", "one ally within 1200: capped")
	reads.near = 3
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "true/allies", "2 allies within 1200 and not fewer alive")
	reads.enemiesAlive, reads.respawnSoon = 4, 2
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "false/nil", "fewer of ours alive (back soon counted)")
	reads.near, reads.joiners, reads.enemiesAlive, reads.respawnSoon = 1, 3, 3, 0
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "true/join", "a group push it joins")
	reads.joiners, reads.closeOut = nil, true
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "true/strength-go", "the strength close-out")
	reads.closeOut, reads.raxDown, reads.enemiesAlive = nil, 1, 3
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "true/outnumber", "a barracks down, 5 against 3")
	reads.raxDown = 0
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "false/nil", "no barracks down: capped")
	reads.near, reads.losing = 3, true
	T.eq(pair(R.WindowEndNoReturnLifts(reads)), "false/nil", "out of a losing fight: capped")
	-- The lane: pushed within 15 s before the end.
	T.eq(R.WindowEndLane(LANE_BOT, 2195, 2200), LANE_BOT, "pushed bot 5 s before the end")
	T.eq(R.WindowEndLane(LANE_BOT, 2180, 2200), nil, "20 s before: no lane")
	T.eq(R.WindowEndLane(nil, 2195, 2200), nil, "never pushed")
end)

-- D1 and the respawn flip (3fcfb60f0 kept, 398871f07 reverted): game 314 t=2207 the walk held on respawnLeft=6; once the
-- first dead enemy is back, the read moves to the next one's longer timer and the new window ends the walk. The guard
-- then keeps the bot off that lane alone; the walk's desire is not held up after it.
T.test("window end: a new window after the respawn flip ends the walk, the guard keeps the lane (D1)", function()
	local R = rules()
	local walk = { active = true, why = "enemy-half", changedAt = 2200.5 }
	local keep = R.RespawnBeforeBack(6, 1768, 335)
	local a, w = R.WindowEndLatch(walk, 2207.5, false, "window", false, keep)
	T.eq(tostring(a) .. "/" .. w, "true/enemy-half", "respawnLeft=6: the walk goes on")
	keep = R.RespawnBeforeBack(20, 1768, 335)
	a, w = R.WindowEndLatch(walk, 2209, false, "window", false, keep)
	T.eq(tostring(a) .. "/" .. w, "false/window", "the next timer is 20 s: the window ends the walk")
	T.ok(R.WindowEndNoReturnArms(true, a, w), "the guard arms")
	T.eq(pair(R.WindowEndPushCap(0.9, a, 3, 3, false)), "0/true", "a lone push back onto bot: no push")
	T.eq(pair(R.WindowEndPushCap(0.9, a, 3, 1, false)), "0.9/false", "top is free")
	T.eq(
		pair(R.WindowEndNoReturnLifts({ near = 1, alliesAlive = 4, enemiesAlive = 2, respawnSoon = 1 })),
		"false/nil",
		"alone: the guard holds"
	)
	T.eq(
		pair(R.WindowEndNoReturnLifts({ near = 3, alliesAlive = 4, enemiesAlive = 2, respawnSoon = 1 })),
		"true/allies",
		"the group arrives: the push may go back"
	)
end)

-- The guard and the strength push's floor: the guarded lane gets no floor (strength_push.lua reads noReturnLane).
T.test("window end: the strength floor skips the guarded lane (D1)", function()
	local source = T.read("bots/lib/systems/strength_push.lua")
	T.ok(string.find(source, "walk.noReturnLane == lane", 1, true) ~= nil, "the floor reads the guard's lane")
	local push = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(push, "PushRules.WindowEndPushCap(", 1, true) ~= nil, "push caps through the rule")
end)

-- Games 328 / 329 (build a780b37), #87 D1 "out of danger": a safe stop needs no enemy-hero edge at the bot, and the
-- guarded lane gets no push at all after the walk.
T.test("window end: safe needs no enemy edge; the guarded lane gets no push (games 328 / 329)", function()
	local R = rules()
	T.eq(R.WINDOW_END_EDGE_RADIUS, 2500, "farm's outnumbered read: last seen within 2500")
	T.eq(R.WINDOW_END_EDGE_ALLIES_RADIUS, 1600, "against ours within 1600")
	-- Game 328 t=1952-1954, Magnus at the end of a lost fight, off their high ground (anc=6897), no tower near:
	-- `blink-hold ... allies=2 enemies=4` two seconds later (the line closest to the safe answer).
	local magnus = { ancientDist = 6897, towerDist = -1, unaccounted = 0, enemiesNear = 4, alliesNear = 2 }
	T.eq(pair(R.WindowEndSafe(magnus)), "false/enemies", "game 328 t=1952: 4 of theirs on 2 of ours, not safe")
	magnus.enemiesNear = 2
	T.eq(pair(R.WindowEndSafe(magnus)), "true/safe", "as many of theirs as ours: safe")
	-- A lone bot: one of theirs is not an edge (farm's rule, enemies > allies with the bot counted); two are.
	T.ok(not R.WindowEndEdge(1, 1), "alone against one")
	T.ok(R.WindowEndEdge(2, 1), "alone against two")
	T.ok(not R.WindowEndEdge(0, 1), "nobody near")
	T.ok(not R.WindowEndEdge(nil, 1), "not read: no edge")
	T.ok(not R.WindowEndEdge(3, nil), "allies not read: no edge")
	-- The order: the spot and the unaccounted count answer first.
	T.eq(
		pair(R.WindowEndSafe({ ancientDist = 3000, towerDist = -1, unaccounted = 0, enemiesNear = 4, alliesNear = 1 })),
		"false/hg",
		"on their high ground"
	)
	T.eq(
		pair(R.WindowEndSafe({ ancientDist = 5000, towerDist = -1, unaccounted = 3, enemiesNear = 4, alliesNear = 1 })),
		"false/unaccounted",
		"3 unaccounted"
	)
	-- Game 328 t=2888-2902, Techies: `window-end-no-return state=capped lane=3 desire=0.55 cap=0.25`, then the
	-- high-ground cap's `lock-capped lane=3 desire=0.15`, and PushThink still stepped on lane 3 alone (dead at t=2902).
	local LANE_BOT, LANE_MID = 3, 2
	T.eq(R.WINDOW_END_NO_RETURN_DESIRE, 0, "no desire on the guarded lane")
	T.eq(pair(R.WindowEndPushCap(0.55, false, LANE_BOT, LANE_BOT, false)), "0/true", "t=2888: 0.55 on bot")
	T.eq(pair(R.WindowEndPushCap(0.15, false, LANE_BOT, LANE_BOT, false)), "0/true", "t=2895: 0.15 on bot")
	T.eq(pair(R.WindowEndPushCap(0.7, true, LANE_BOT, LANE_BOT, false)), "0/true", "a walk running again: still none")
	T.eq(pair(R.WindowEndPushCap(0.78, false, LANE_BOT, LANE_MID, false)), "0.78/false", "mid stays free")
	T.eq(pair(R.WindowEndPushCap(0, false, LANE_BOT, LANE_BOT, false)), "0/false", "nothing to cap")
	-- Push reads the edge with the unaccounted count and drops a kept safe answer on it.
	local push = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(push, "Push.WindowEndUnaccounted(loc)", 1, true) ~= nil, "one last-seen loop for both reads")
	T.ok(string.find(push, "window-end-edge-wait why=enemies", 1, true) ~= nil, "the refusal has a line")
	-- Farm names the general withdraw that walks a bot home after a safe stop.
	local farm = T.read("bots/mode_farm_generic.lua")
	T.ok(string.find(farm, "after-safe-withdraw why=", 1, true) ~= nil, "farm's after-safe line")
end)
