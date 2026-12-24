-- bots/lib/systems/push_rules.lua: the window's lane by the clock takes a lane's own time to take its building when the
-- caller reads one (PushRules.WindowReachLane fallSecs; #87 item 211, game 242), else DEAD_HG_TOWER_TIME as before.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(lane, why)
	return tostring(lane) .. "/" .. tostring(why)
end

T.test("window reach: a lane's fallSecs replaces the fixed take time (game 242 t=2144)", function()
	local R = rules()
	-- t=2144 Dire: `window-reach pick=1 to=1 why=fits left=43 etas=1:29,2:22tp,3:40`; the window hold's read on
	-- Radiant's top T2 the same second: `window-drop why=reach ... fallSecs=69.7 dps=368 walk=26.2 towerHp=2500`, its
	-- take time without the walk about 43.5 s (2500 HP at 368 * 0.4 - 90 per second, the backdoor protection).
	local s = { pick = 1, left = 43, lanes = { [1] = { eta = 29 }, [2] = { eta = 22 }, [3] = { eta = 40 } } }
	T.eq(pair(R.WindowReachLane(s)), "1/fits", "no read: 29 + 10 fits 43, as the game printed")
	s.lanes[1].fallSecs = 43.5
	T.eq(pair(R.WindowReachLane(s)), "2/reach", "the read: 29 + 43.5 does not fit, the mid lane (22 + 10) does")
	s.lanes[2].fallSecs = 30
	T.eq(pair(R.WindowReachLane(s)), "1/none-fits", "no lane fits: the pick, none-fits")
end)

T.test("window reach: the rest of the rule as before", function()
	local R = rules()
	-- t=2067 Radiant: `window-reach pick=1 why=fits left=45 etas=1:18`; the hold read 1800 HP at dps 219 (about 8 s).
	-- The take time alone still fits there: the hold dropped on its own share of the window (PR #550).
	local s = { pick = 1, left = 45, lanes = { [1] = { eta = 18, fallSecs = 8.2 } } }
	T.eq(pair(R.WindowReachLane(s)), "1/fits", "18 + 8.2 fits 45")
	s.lanes[1].fallSecs = "x"
	T.eq(pair(R.WindowReachLane(s)), "1/fits", "a read that is not a number: the fixed time")
	T.eq(pair(R.WindowReachLane({ pick = 2, lanes = {} })), "2/no-clock", "no clock")
	T.eq(pair(R.WindowReachLane({ pick = 2, left = 30, lanes = {} })), "2/no-eta", "no eta for the pick")
	s = { pick = 3, left = 20, lanes = { [1] = { eta = 5 }, [2] = { eta = 8 }, [3] = { eta = 15 } } }
	T.eq(pair(R.WindowReachLane(s)), "1/reach", "the fastest lane that fits")
	s.lanes[1].refused = true
	T.eq(pair(R.WindowReachLane(s)), "2/reach", "a lane the high-ground gate refuses never replaces the pick")
end)

-- #12 game 245 t=2021, 2347: `window-reach pick=1 why=fits` on Radiant's top T3, then the gate moved the window to the
-- bot T2. The gate comes first now, and the reach check judges the lane the window keeps.
T.test("window reach: the high-ground gate moves the pick before the reach check (game 245 t=2021)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 2021
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemy = GetOpposingTeam()
	local t3 = T.stub.newUnit({
		name = "npc_dota_badguys_tower3_top",
		team = enemy,
		hero = false,
		loc = Vector(3500, 5800, 0),
	})
	local t2 = T.stub.newUnit({
		name = "npc_dota_badguys_tower2_bot",
		team = enemy,
		hero = false,
		loc = Vector(6300, -1000, 0),
	})
	local t4 =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = enemy, hero = false, loc = Vector(5300, 4800, 0) })
	T.stub.towers[enemy][TOWER_TOP_3] = t3
	T.stub.towers[enemy][TOWER_BOT_2] = t2
	T.stub.towers[enemy][TOWER_BASE_1] = t4
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(3300, 5000, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.8
	end
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	local function window()
		return { desire = 0.8, why = "dead2", deadHgLeft = 90, firstLeft = 90, minLeft = 90, enemiesAlive = 3 }
	end
	-- Everyone ready at the T3: the pick stays, no gate= move.
	local lane
	local ok, err = pcall(function()
		lane = Push.WindowReachPick(window(), 1, nil)
	end)
	T.ok(ok, tostring(err))
	T.eq(lane, 1, "ready: the T3 stays the pick")
	T.ok(printed("window-reach pick=1 to=1 why=fits"), "window-reach line")
	T.ok(not printed("gate=3"), "no gate move")
	-- One of ours at 0.2 HP: the gate refuses the T3 (and the T4), the bot T2 is the only lane that goes.
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.2
	T.stub.time = 2022
	ok, err = pcall(function()
		lane = Push.WindowReachPick(window(), 1, nil)
	end)
	T.ok(ok, tostring(err))
	T.eq(lane, 3, "the gate moves the pick to the bot T2")
	T.ok(printed("advantage-skip why=hg-not-ready target=badguys_tower3_top to=badguys_tower2_bot"), "the gate's line")
	T.ok(printed("window-reach pick=1 to=3 why=fits"), "the reach check judged the bot T2")
	T.ok(printed("gate=3"), "gate= names the lane")
	-- The gate's later check has nothing left to move.
	local adv = window()
	adv.lane, adv.laneTarget = 3, t2
	Push.DeadHgWindowCheck(adv, nil)
	T.eq(adv.lane, 3, "no second move")
	-- A wipe is not gated: the pick stays.
	local wipe = window()
	wipe.why = "wipe"
	T.eq(Push.WindowReachPick(wipe, 1, nil), 1, "a wipe window keeps its pick")
end)
