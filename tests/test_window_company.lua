-- bots/lib/systems/window_rules.lua (#324): the dead-enemy window's stay needs company. Game 136 63:50-64:29: Bex
-- (Dire) stayed at 0.45-0.52 HP in the Radiant base (`window-stay act=stay why=window ... dead=4 alive=4/1`) with no
-- enemy near; Templar Assassin, the last ally with her (at=-4245,-3962 t=3845, -3916,-3658 t=3855, Bex at about
-- -4783,-4299), TP'd home at t=3858; Muerta, the one Radiant hero alive, came at t=3865 and killed her alone at t=3869
-- (-4648,-3747, `allies=0 enemies=1(muerta)`).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bex" })
	return require(GetScriptDirectory() .. "/lib/systems/window_rules")
end

-- Bex at t=3864: `window-stay act=stay why=window hp=0.48 dead=4 deadLong=3 respawnIn=14 alive=4/1`, fountain=15006
-- (t=3865). enemyFountainDist: about 3300 from the Radiant fountain (estimated from her position). allyDist: Keeper and
-- Huskar were back at the Dire base (about 12000).
local function bex(over)
	local s = {
		dead = 4,
		deadLong = 3,
		respawnIn = 14,
		alliesAlive = 4,
		enemiesAlive = 1,
		hp = 0.48,
		enemiesNear = 0,
		enemiesClose = 0,
		enemiesSeen = 0,
		fountainDist = 15006,
		enemyFountainDist = 3300,
		allyDist = 12000,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("company: alone and hurt in the window goes home (Bex t=3859-3864)", function()
	local R = rules()
	local act, why = R.Stay(bex())
	T.eq(act, "home", "t=3864 hp=0.48, Templar Assassin gone")
	T.eq(why, "alone")
	T.eq(R.Stay(bex({ hp = 0.45, respawnIn = 19 })), "home", "t=3859 hp=0.45")
	T.eq(R.Stay(bex({ allyDist = math.huge })), "home", "no ally alive")
end)

T.test("company: an ally near keeps the stay (Bex t=3848 with Templar Assassin ~900 away)", function()
	local R = rules()
	local act, why = R.Stay(bex({ hp = 0.52, deadLong = 4, respawnIn = 30, allyDist = 900 }))
	T.eq(act, "stay")
	T.eq(why, "window")
	T.eq(R.Stay(bex({ allyDist = R.ALLY_NEAR })), "stay", "at the edge")
	T.eq(R.Stay(bex({ allyDist = R.ALLY_NEAR + 1 })), "home", "past it")
end)

T.test("company: a healthy lone hero gets the usual rules, not a home order", function()
	local R = rules()
	local act, why = R.Stay(bex({ hp = 0.8 }))
	T.eq(act, nil)
	T.eq(why, "alone")
end)

T.test("company: sent home alone, an ally has to come within ALLY_BACK", function()
	local R = rules()
	local sent = { wasHome = true, wasAlone = true, hp = 0.45 }
	sent.allyDist = 1800
	T.eq(R.Stay(bex(sent)), "home", "1800: between ALLY_BACK and ALLY_NEAR, still sent")
	sent.allyDist = 1500
	T.eq(R.Stay(bex(sent)), "stay", "1500: back with the group")
	T.eq(R.Stay(bex({ wasHome = true, wasAlone = true, hp = 0.35, allyDist = 500 })), "home", "under 40%: low")
end)

T.test("enemy heroes: all of them close ends the window's stay; one seen and hurt goes home", function()
	local R = rules()
	-- t=3865: Muerta within 1600 (`window-stay act=none why=enemies`).
	local act, why = R.Stay(bex({ enemiesNear = 1, enemiesClose = 1, enemiesSeen = 1, allyDist = 900 }))
	T.eq(act, nil)
	T.eq(why, "enemies")
	-- The one enemy alive seen at 1600-2000.
	act, why = R.Stay(bex({ enemiesClose = 1, enemiesSeen = 1, allyDist = 900, hp = 0.9 }))
	T.eq(act, nil)
	T.eq(why, "enemies-all")
	-- Two alive, one close: not all of them.
	T.eq(R.Stay(bex({ enemiesAlive = 2, enemiesClose = 1, enemiesSeen = 1, allyDist = 900, hp = 0.9 })), "stay")
	-- One seen at 2000-3000 with an ally near: home under 50%, stay above.
	act, why = R.Stay(bex({ enemiesAlive = 2, enemiesSeen = 1, allyDist = 900 }))
	T.eq(act, "home", "hp=0.48")
	T.eq(why, "seen")
	T.eq(R.Stay(bex({ enemiesAlive = 2, enemiesSeen = 1, allyDist = 900, hp = 0.55 })), "stay", "hp=0.55")
end)

T.test("company not read (nil): the rules before it stay as they were", function()
	local R = rules()
	local s = bex()
	s.allyDist, s.enemiesClose, s.enemiesSeen = nil, nil, nil
	T.eq(R.Stay(s), "stay")
end)
