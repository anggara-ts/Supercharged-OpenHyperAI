-- bots/lib/systems/window_rules.lua (#324): a hurt hero in a dead-enemy window keeps hitting the buildings instead of
-- a TP home, and the window keeps the lane the team opened. Game 099 36:04-36:58.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	return require(GetScriptDirectory() .. "/lib/systems/window_rules")
end

-- Lina at t=2187: `advantage-push dead=4 deadLong=3 respawnLeft=18 alive=5/1`, hp 0.31, no enemy near, by their
-- Ancient (from=3280,3274, about 13000 from the Radiant fountain).
local function lina(over)
	local s = {
		dead = 4,
		deadLong = 3,
		respawnIn = 18,
		alliesAlive = 5,
		enemiesAlive = 1,
		hp = 0.31,
		enemiesNear = 0,
		fountainDist = 13000,
		-- Death Prophet at 4283,4726 and Dark Willow at 4395,4554 (t=2186), Lina at 3346,3338 (t=2187): about 1675.
		allyDist = 1675,
		alliesNear = 2,
		-- Her TP line says foes=0: Spirit Breaker (at the mid high-ground spot, about 1000 away) was not seen.
		enemiesClose = 0,
		enemiesSeen = 0,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("window: 3+ dead with the next respawn 15s+ away, or 3 dead 20s+", function()
	local R = rules()
	T.ok(R.Open(lina()), "t=2187 dead=4 respawnLeft=18")
	-- t=2193: dead=4 deadLong=3 respawnLeft=12: one comes back soon, three stay dead 20s+.
	T.ok(R.Open(lina({ respawnIn = 12 })), "one about to respawn, three long")
	-- t=2218: dead=3 deadLong=0 respawnLeft=7.
	T.ok(not R.Open(lina({ dead = 3, deadLong = 0, respawnIn = 7, enemiesAlive = 2 })), "respawns near")
	T.ok(not R.Open(lina({ dead = 2, deadLong = 2, respawnIn = 30, enemiesAlive = 3 })), "two dead")
	T.ok(not R.Open(lina({ alliesAlive = 1, enemiesAlive = 1 })), "not more of us alive")
end)

T.test("stay: a hurt hero with no enemy near keeps pushing (Lina t=2187)", function()
	local R = rules()
	T.eq(R.Stay(lina()), "stay")
	T.eq(R.Stay(lina({ hp = 0.22 })), "stay", "20%+")
	T.eq(R.Stay(lina({ hp = 0.19 })), "home", "under 20%")
	T.eq(R.Stay(lina({ hp = 0.3, wasHome = true })), "home", "sent home: keeps going until 40%")
	T.eq(R.Stay(lina({ hp = 0.45, wasHome = true })), "stay", "healed past 40%")
end)

T.test("step-out under tower or creep fire, home when stuck (Dark Willow t=2193)", function()
	local R = rules()
	-- Dark Willow: `creep-low start hp=0.21 creeps=3 tower=true`.
	T.eq(R.Stay(lina({ hp = 0.21, towerFire = true, creepFire = true })), "step-out")
	T.eq(R.Stay(lina({ hp = 0.5, creepFire = true })), "stay", "creeps on a healthy hero")
	T.eq(R.Stay(lina({ hp = 0.3, creepFire = true })), "step-out", "creeps on a hurt hero")
	T.eq(R.Stay(lina({ hp = 0.3, towerFire = true, stuck = true })), "home", "rooted under the tower")
end)

T.test("no window decision: enemies near, home side, a channel, the window closed", function()
	local R = rules()
	-- Phantom Lancer t=2175: `heal-trip ... foes=4`.
	T.eq(R.Stay(lina({ enemiesNear = 4 })), nil)
	T.eq(R.Stay(lina({ fountainDist = 3000 })), nil)
	-- Earth Spirit t=2177: the TP started the second the third enemy died; never cancel it.
	T.eq(R.Stay(lina({ channeling = true })), nil)
	T.eq(R.Stay(lina({ dead = 2, deadLong = 1, enemiesAlive = 3 })), nil)
end)

T.test("opened lane: T3 down and a barracks standing and hit; the last pick stays (t=2199, t=2211)", function()
	local R = rules()
	local lanes = {
		{ t3Down = true, raxStanding = 1, raxHit = true, raxHp = 0.9, allies = 1 }, -- top: ranged fell at 2212
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 2 }, -- mid: T3 stands
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 0 },
	}
	T.eq(R.OpenedLane({ lanes = lanes, was = 1 }), 1, "the window lane stays top")
	T.eq(R.OpenedLane({ lanes = lanes, was = 2 }), 1, "the gather moves from mid to the opened top")
	lanes[1].raxStanding = 0
	T.eq(R.OpenedLane({ lanes = lanes, was = 1 }), nil, "both barracks down: not open")
	lanes[1] = { t3Down = true, raxStanding = 2, raxHit = false, raxHp = 1 }
	T.eq(R.OpenedLane({ lanes = lanes }), nil, "T3 down, barracks not hit yet")
	lanes[3] = { t3Down = true, raxStanding = 1, raxHit = true, raxHp = 0.4, allies = 0 }
	lanes[1] = { t3Down = true, raxStanding = 2, raxHit = true, raxHp = 0.8, allies = 0 }
	T.eq(R.OpenedLane({ lanes = lanes }), 3, "same allies: the lower barracks")
	lanes[1].allies = 2
	T.eq(R.OpenedLane({ lanes = lanes }), 1, "more of us there")
end)

T.test("WindowStay runs on the stub: no window, no opened lane", function()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	local WindowStay = require(GetScriptDirectory() .. "/lib/systems/window_stay")
	local bot = GetBot()
	T.eq(WindowStay.ForBot(bot), nil, "no enemy dead")
	T.eq(WindowStay.ForBot(bot), nil, "same frame, cached")
	T.eq(WindowStay.OpenedLane(nil, { 0, 0, 0 }), nil, "no barracks hit")
	T.eq(WindowStay.OpenedLane(1), nil, "was not open")
end)

T.test("the one enemy alive seen near a group does not end the stay (game 099, Spirit Breaker in his base)", function()
	local R = rules()
	-- If Spirit Breaker had been seen at 1800: three of ours against one, Lina at 0.31 stays.
	T.eq(R.Stay(lina({ enemiesClose = 1, enemiesSeen = 1 })), "stay")
end)

T.test("an enemy fountain near keeps the retreat's run from it", function()
	local R = rules()
	T.eq(R.Stay(lina({ enemyFountainDist = 1500 })), nil)
	T.eq(R.Stay(lina({ enemyFountainDist = 4000 })), "stay")
end)
