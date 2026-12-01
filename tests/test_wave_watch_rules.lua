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

T.test("ClaimEnd: cleared, ack, busy, heroes, timeout", function()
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
			seen = 0,
		}
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	T.eq(R.ClaimEnd(base()), nil, "on the way")
	T.eq(R.ClaimEnd(base({ creepsLeft = 0 })), "cleared", "wave gone")
	T.eq(R.ClaimEnd(base({ alive = false })), "dead", "claimer died")
	T.eq(R.ClaimEnd(base({ towerAlive = false })), "tower-lost", "tower fell")
	T.eq(R.ClaimEnd(base({ acked = false, age = 1 })), nil, "not taken yet, still waiting")
	T.eq(R.ClaimEnd(base({ acked = false, age = 3 })), "no-ack", "never taken")
	T.eq(R.ClaimEnd(base({ acked = false, age = 1, creepsLeft = 0 })), nil, "not taken: no cleared yet")
	T.eq(R.ClaimEnd(base({ onJob = false, busyFor = 7 })), "busy", "doing something else")
	T.eq(R.ClaimEnd(base({ onJob = false, busyFor = 7, atWave = 800 })), nil, "at the wave: still on it")
	T.eq(R.ClaimEnd(base({ seen = 1 })), "heroes", "enemy heroes came, claimer far")
	T.eq(R.ClaimEnd(base({ seen = 1, atWave = 500 })), nil, "enemy heroes came, claimer already there")
	T.eq(R.ClaimEnd(base({ age = 41 })), "timeout", "40s")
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
