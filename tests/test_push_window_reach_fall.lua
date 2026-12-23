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
end)
