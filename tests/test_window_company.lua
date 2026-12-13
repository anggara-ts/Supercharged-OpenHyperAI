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
		alliesNear = 0,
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
	local act, why = R.Stay(bex({ hp = 0.52, deadLong = 4, respawnIn = 30, allyDist = 900, alliesNear = 1 }))
	T.eq(act, "stay")
	T.eq(why, "window")
	T.eq(R.Stay(bex({ allyDist = R.ALLY_NEAR, alliesNear = 1 })), "stay", "at the edge")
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
	sent.allyDist, sent.alliesNear = 1500, 1
	T.eq(R.Stay(bex(sent)), "stay", "1500: back with the group")
	-- WindowStay sets wasHome only for a "low" or "stuck" home, so a hero sent home alone at 20-40% HP gets the stay
	-- back when an ally comes (no HP latch).
	T.eq(
		R.Stay(bex({ wasAlone = true, hp = 0.31, allyDist = 500, alliesNear = 1 })),
		"stay",
		"alone at 0.31, ally back"
	)
	T.eq(R.Stay(bex({ wasHome = true, hp = 0.35, allyDist = 500, alliesNear = 1 })), "home", "sent home low: until 40%")
end)

T.test("enemy heroes: all of them close ends the window's stay; one seen and hurt goes home", function()
	local R = rules()
	-- t=3865: Muerta within 1600 (`window-stay act=none why=enemies`).
	local act, why = R.Stay(bex({ enemiesNear = 1, enemiesClose = 1, enemiesSeen = 1, allyDist = 900, alliesNear = 1 }))
	T.eq(act, nil)
	T.eq(why, "enemies")
	-- Two of ours here, both enemies alive seen at 1600-2000: they match us, the window gives no cover.
	local two = { enemiesAlive = 2, enemiesClose = 2, enemiesSeen = 2, allyDist = 900, alliesNear = 1, hp = 0.9 }
	act, why = R.Stay(bex(two))
	T.eq(act, nil)
	T.eq(why, "enemies-all")
	-- The one enemy alive seen close while two of ours are here: we outnumber him, the stay goes on.
	T.eq(R.Stay(bex({ enemiesClose = 1, enemiesSeen = 1, allyDist = 900, alliesNear = 1, hp = 0.9 })), "stay")
	-- Two alive, one close: not all of them.
	T.eq(
		R.Stay(bex({ enemiesAlive = 2, enemiesClose = 1, enemiesSeen = 1, allyDist = 900, alliesNear = 1, hp = 0.9 })),
		"stay"
	)
	-- Two seen at 2000-3000 with one ally here: home under 50%, stay above.
	local seen = { enemiesAlive = 2, enemiesSeen = 2, allyDist = 900, alliesNear = 1 }
	act, why = R.Stay(bex(seen))
	T.eq(act, "home", "hp=0.48")
	T.eq(why, "seen")
	seen.hp = 0.55
	T.eq(R.Stay(bex(seen)), "stay", "hp=0.55")
	-- One seen with one ally here: 2 against 1, the stay goes on.
	T.eq(R.Stay(bex({ enemiesAlive = 2, enemiesSeen = 1, allyDist = 900, alliesNear = 1 })), "stay", "2 v 1")
end)

T.test("WindowStay on the stub: a window open, with allies near and then alone", function()
	T.stub.reset({ hero = "npc_dota_hero_bex" })
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	KillWindow.DeadCounts = function()
		return 4, 4, 30
	end
	local WindowStay = require(GetScriptDirectory() .. "/lib/systems/window_stay")
	local bot = GetBot()
	local own, other = T.stub.teams[GetTeam()], T.stub.teams[GetOpposingTeam()]
	for i = 1, 4 do
		other[i]._alive = false
	end
	bot.DistanceFromFountain = function()
		return 13000
	end
	local function frame()
		T.stub.time = T.stub.time + 1
		T.stub.printed = {}
		return WindowStay.ForBot(bot)
	end
	local function line()
		for _, text in ipairs(T.stub.printed) do
			if string.find(text, "window-stay", 1, true) then
				return text
			end
		end
		return ""
	end
	-- The stub's allies stand 100-500 from the bot.
	T.eq(frame(), "stay", "allies near")
	T.ok(string.find(line(), "act=stay why=window", 1, true), line())
	T.ok(string.find(line(), "allies=4", 1, true), line())
	-- The allies leave (to the far side of the map); the bot is at 40%.
	for i = 1, 5 do
		if own[i] ~= bot then
			own[i]._loc = other[i]._loc
		end
	end
	bot._hp = 0.4 * bot._maxHp
	T.eq(frame(), "home", "alone")
	T.ok(string.find(line(), "act=home why=alone", 1, true), line())
	T.ok(string.find(line(), "allies=0", 1, true), line())
	-- One ally comes back to 1800: between ALLY_BACK and ALLY_NEAR, still sent home.
	local loc = bot:GetLocation()
	local ally = own[bot == own[1] and 2 or 1]
	ally._loc = T.stub.Vector(loc.x + 1800, loc.y, 0)
	T.eq(frame(), "home", "ally at 1800")
	ally._loc = T.stub.Vector(loc.x + 1500, loc.y, 0)
	T.eq(frame(), "stay", "ally at 1500")
end)

T.test("company not read (nil): the rules before it stay as they were", function()
	local R = rules()
	local s = bex()
	s.allyDist, s.alliesNear, s.enemiesClose, s.enemiesSeen = nil, nil, nil, nil
	T.eq(R.Stay(s), "stay")
end)
