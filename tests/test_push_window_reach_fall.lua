-- bots/lib/systems/push_rules.lua / push.lua: the lane a push window takes (PushRules.WindowReachLane,
-- Push.WindowReachPick) is one the window's hold keeps (Push.WindowHoldAnswers; #87 item 211, games 242 and 246). The hold
-- is PR #550's: a build without it answers nothing, and the clock decides as before.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(lane, why)
	return tostring(lane) .. "/" .. tostring(why)
end

T.test("window reach: the window hold's own answer decides the lane (game 246 t=1228)", function()
	local R = rules()
	-- Radiant: `window-reach pick=2 to=2 why=fits left=30 etas=1:14,2:18,3:26tp`, and in the same second
	-- `window-drop why=reach lane=2 target=badguys_tower2_mid left=26 fallSecs=212.6`.
	local s = { pick = 2, left = 30, lanes = { [1] = { eta = 14 }, [2] = { eta = 18 }, [3] = { eta = 26 } } }
	T.eq(pair(R.WindowReachLane(s)), "2/fits", "no answer: 18 + 10 fits 30, as the game printed")
	s.lanes[2].hold = "reach"
	T.eq(pair(R.WindowReachLane(s)), "1/reach", "the hold would drop the mid T2: the top lane by the clock")
	s.lanes[1].hold, s.lanes[3].hold = "reach", "fits"
	T.eq(pair(R.WindowReachLane(s)), "3/reach", "the one lane the hold keeps, though 26 + 10 is past 30")
	s.lanes[3].refused = true
	T.eq(pair(R.WindowReachLane(s)), "2/none-fits", "not a lane the high-ground gate refuses")
	s.lanes[2].hold = "fits"
	T.eq(pair(R.WindowReachLane(s)), "2/fits", "the hold keeps the pick")
	s.left = 20
	T.eq(pair(R.WindowReachLane(s)), "2/fits", "the hold's answer, not 18 + 10 against 20")
end)

T.test("window reach: no lane the hold keeps -> the clock's lane as before, why=none-fits (game 246 t=1331)", function()
	local R = rules()
	-- Radiant: `window-reach pick=3 to=2 why=reach left=29 etas=1:27,2:15tp,3:20` and `window-drop why=reach lane=2
	-- fallSecs=39.4`; the hold was read again at t=1341 with the group there, and the mid T2 fell at t=1352.
	local lanes = {
		[1] = { eta = 27, hold = "reach" },
		[2] = { eta = 15, hold = "reach" },
		[3] = { eta = 20, hold = "reach" },
	}
	T.eq(pair(R.WindowReachLane({ pick = 3, left = 29, lanes = lanes })), "2/none-fits", "mid, as the clock picked")
	T.eq(pair(R.WindowReachLane({ pick = 3, left = 40, lanes = lanes })), "3/none-fits", "the clock keeps the pick")
	T.eq(pair(R.WindowReachLane({ pick = 3, left = 12, lanes = lanes })), "3/none-fits", "nor the clock: the pick")
end)

T.test("window reach: any other answer of the hold leaves the lane to the clock", function()
	local R = rules()
	for _, answer in ipairs({ "near", "headcount", "no-data", "no-left", "not-outer" }) do
		local lanes = { [1] = { eta = 25, hold = answer }, [2] = { eta = 5 } }
		T.eq(pair(R.WindowReachLane({ pick = 1, left = 40, lanes = lanes })), "1/fits", answer .. ": 25 + 10 fits 40")
		T.eq(pair(R.WindowReachLane({ pick = 1, left = 30, lanes = lanes })), "2/reach", answer .. ": not 30")
	end
	T.eq(pair(R.WindowReachLane({ pick = 2, lanes = {} })), "2/no-clock", "no clock")
	T.eq(pair(R.WindowReachLane({ pick = 2, left = 30, lanes = {} })), "2/no-eta", "no eta for the pick")
	local s = { pick = 3, left = 20, lanes = { [1] = { eta = 5 }, [2] = { eta = 8 }, [3] = { eta = 15 } } }
	T.eq(pair(R.WindowReachLane(s)), "1/reach", "the fastest lane that fits")
	s.lanes[1].refused = true
	T.eq(pair(R.WindowReachLane(s)), "2/reach", "a lane the high-ground gate refuses never replaces the pick")
end)

local function printed(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			return true
		end
	end
	return false
end

-- Dire's top T2, mid T1 and bottom T1 stand; our five are together at (3300, 0).
local function towerScene()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1228
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local topT2 = T.stub.newUnit({
		name = "npc_dota_badguys_tower2_top",
		team = TEAM_DIRE,
		hero = false,
		loc = Vector(-100, 6000, 0),
		maxHp = 2500,
		hp = 805,
	})
	local botT1 = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_bot",
		team = TEAM_DIRE,
		hero = false,
		loc = Vector(6300, -1600, 0),
		maxHp = 1800,
		hp = 1500,
	})
	local midT1 = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_mid",
		team = TEAM_DIRE,
		hero = false,
		loc = Vector(500, 650, 0),
		maxHp = 1800,
		hp = 1800,
	})
	T.stub.towers[TEAM_DIRE][TOWER_TOP_2] = topT2
	T.stub.towers[TEAM_DIRE][TOWER_MID_1] = midT1
	T.stub.towers[TEAM_DIRE][TOWER_BOT_1] = botT1
	for _, member in ipairs(T.stub.teams[TEAM_RADIANT]) do
		member._loc = Vector(3300, 0, 0)
	end
	local adv = { desire = 0.9, why = "wipe", deadHgLeft = 90, firstLeft = 60, minLeft = 60, enemiesAlive = 0 }
	return Push, adv, topT2, botT1, midT1
end

T.test("Push.WindowReachPick: a lane the hold would drop gives way to one it keeps (stub)", function()
	local Push, adv, topT2, botT1, midT1 = towerScene()
	local asked = nil
	Push.WindowHoldAnswers = function(askedAdv, buildings)
		T.ok(askedAdv == adv, "asked about this window")
		asked = buildings
		return {
			[1] = { why = "reach", fallSecs = 72.04 },
			[2] = { why = "reach", fallSecs = 40 },
			[3] = { why = "fits", fallSecs = 12.3 },
		}
	end
	T.eq(Push.WindowReachPick(adv, 1, nil), 3, "the bottom T1")
	T.ok(asked[1] == topT2 and asked[2] == midT1 and asked[3] == botT1, "asked about each lane's building")
	T.ok(printed("window-reach pick=1 to=3 why=reach"), "the line")
	T.ok(printed(" gate=- holdCheck=1:reach@72.0,2:reach@40.0,3:fits@12.3"), "the hold's answers in the line")
	T.eq((adv.reach or {}).lane, 3, "the TP route is for that lane")
	-- No lane passes: the clock keeps the pick, and the line says so.
	Push.WindowHoldAnswers = function()
		return {
			[1] = { why = "reach", fallSecs = 72 },
			[2] = { why = "reach" },
			[3] = { why = "reach", fallSecs = 40 },
		}
	end
	T.eq(Push.WindowReachPick(adv, 1, nil), 1, "the pick stays")
	T.ok(printed("window-reach pick=1 to=1 why=none-fits"), "why=none-fits")
	T.ok(printed(" holdCheck=1:reach@72.0,2:reach,3:reach@40.0"), "an answer with no fall time")
end)

T.test("Push.WindowReachPick: no answer, or an error in the hold's read -> the clock (stub)", function()
	local Push, adv = towerScene()
	Push.WindowHoldAnswers = function()
		return {}
	end
	T.eq(Push.WindowReachPick(adv, 1, nil), 1, "the pick fits by the clock")
	T.ok(printed("window-reach pick=1 to=1 why=fits"), "why=fits")
	T.ok(printed(" holdCheck=-"), "no answer")
	Push.WindowHoldAnswers = function()
		error("a read of another PR's code failed")
	end
	adv.reachLogKey = nil
	T.eq(Push.WindowReachPick(adv, 1, nil), 1, "the clock decides")
	T.ok(printed(" holdCheck=error"), "the line names the error")
end)

T.test("Push.WindowHoldAnswers: nothing in a build without the window hold (PR #550)", function()
	local Push, adv, topT2 = towerScene()
	require(GetScriptDirectory() .. "/lib/systems/push_rules").WindowHoldDrop = nil
	T.eq(next(Push.WindowHoldAnswers(adv, { [1] = topT2 })), nil, "no answers")
end)

T.test("Push.WindowHoldAnswers: the hold's rule gets the hold's read, a second later (stub)", function()
	local Push, adv, topT2, botT1 = towerScene()
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- PR #550's functions, doubled here whether the build has them or not.
	local reads, units = {}, nil
	R.WINDOW_ADVANCE_NEAR = 1600
	R.WindowHoldDrop = function(s)
		reads[s.tier or 0] = s
		if s.tier == nil then
			return false, "not-outer", nil
		end
		return s.tier == 2, s.tier == 2 and "reach" or "fits", 30 + s.tier
	end
	Push.WindowGameValues = function()
		return {
			Tower = { { StatusHealth = 1800 }, { StatusHealth = 2500 } },
			TowerDps = function(tier)
				return tier * 100
			end,
		}
	end
	Push.WindowGroupRead = function(group)
		units = group
		return 300, #group, 12.5
	end
	local ours = T.stub.teams[TEAM_RADIANT]
	for i, member in ipairs(ours) do
		member._hp = i * 100
		member.GetActualIncomingDamage = function(_, damage)
			return damage * 0.5
		end
	end
	-- One of ours defends: the hold does not count him. The bottom T1 is not seen.
	ours[5].GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	botT1.CanBeSeen = function()
		return false
	end
	local creep = T.stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = TEAM_RADIANT, hero = false })
	creep._loc = Vector(-100, 4000, 0)
	GetUnitList = function(listType)
		return listType == UNIT_LIST_ALLIED_CREEPS and { creep } or {}
	end
	local answers = Push.WindowHoldAnswers(adv, { [1] = topT2, [2] = GetAncient(TEAM_DIRE), [3] = botT1 })
	T.eq(answers[1].why .. "@" .. answers[1].fallSecs, "reach@32", "the top T2's answer")
	T.eq(answers[3].why .. "@" .. answers[3].fallSecs, "fits@31", "the bottom T1's answer")
	T.eq(pair(answers[2].why, answers[2].fallSecs), "not-outer/nil", "the Ancient has its own rules")
	T.eq(reads[0].hasData, false, "and no read behind the answer")
	T.eq(#units, 4, "the group without the defender")
	local t2, t1 = reads[2], reads[1]
	T.eq(t2.group, 4, "the headcount")
	T.eq(t2.windowLeft, 59, "the first respawn, WINDOW_HOLD_PICK_LEAD seconds later")
	T.eq(pair(t2.towerHp, t1.towerHp), "805/1800", "a seen tower's HP, an unseen one's from the game data")
	T.eq(pair(t2.towerDps, t2.health), "100/250", "the tower's hits on the group's mean HP")
	T.eq(pair(t2.windowDps, t2.walk), "300/12.5", "the group's damage and walk")
	T.eq(pair(t2.heroes, tostring(t2.hasData)), "4/true", "heroes read, data there")
	T.eq(pair(t2.near, t1.near), "false/false", "nobody at a tower")
	T.eq(pair(t2.backdoor, t1.backdoor), "true/false", "a T2 has backdoor protection, a T1 none")
	-- Our creep at the T2 and one of ours next to it. The answer stands for half a second (the pick can run on every
	-- desire call), another building on the lane is asked at once.
	creep._loc = Vector(-100, 5200, 0)
	ours[2]._loc = Vector(-100, 4700, 0)
	reads = {}
	T.stub.time = 1228.4
	answers = Push.WindowHoldAnswers(adv, { [1] = topT2, [3] = topT2 })
	T.eq(answers[1].why .. "@" .. answers[1].fallSecs, "reach@32", "the kept answer")
	T.eq(pair(answers[3].why, reads[2].near), "reach/true", "the other lane's new building is read")
	reads = {}
	T.stub.time = 1228.6
	Push.WindowHoldAnswers(adv, { [1] = topT2 })
	T.eq(pair(reads[2].near, reads[2].backdoor), "true/false", "near, and the creep turns the protection off")
	reads = {}
	Push.WindowHoldAnswers(adv, { [1] = topT2 })
	T.eq(next(reads), nil, "not read again in the same moment")
end)

-- #12 game 245 t=2021, 2347: `window-reach pick=1 why=fits` on Radiant's top T3, then the gate moved the window to the
-- bot T2. The gate comes first now, and the reach check judges the lane the window keeps.
T.test("window reach: the high-ground gate moves the pick before the reach check (game 245 t=2021)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 2021
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	-- The clock alone, whether the build has the window hold (PR #550) or not.
	Push.WindowHoldAnswers = function()
		return {}
	end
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
