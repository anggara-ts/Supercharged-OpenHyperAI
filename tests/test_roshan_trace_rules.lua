-- bots/lib/systems/roshan_trace_rules.lua (Roshan diagnostics, #404) and roshan_rally_rules.lua (the rally threat).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_trace_rules")
end
local function rally()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rally_rules")
end

-- The lair centers of bots/lib/systems/utils.lua (Utils.RadiantRoshanLoc, Utils.DireRoshanLoc).
local RADIANT = { x = -2984, y = 2349 }
local DIRE = { x = 2980, y = -2816 }

T.test("SeenPlace: in a lair, and walking between them", function()
	local R = rules()
	local place, toRadiant = R.SeenPlace({ x = -2950, y = 2300 }, RADIANT, DIRE)
	T.eq(place, "radiant", "next to the radiant lair center")
	T.ok(toRadiant < 100, "distance to the radiant lair")
	T.eq(R.SeenPlace({ x = 3100, y = -2700 }, RADIANT, DIRE), "dire", "next to the dire lair center")
	T.eq(R.SeenPlace({ x = 0, y = 0 }, RADIANT, DIRE), "walking", "the middle of the map")
	T.eq(R.SeenPlace(nil, RADIANT, DIRE), "unknown", "no location")
end)

-- Game 315 t=1840-1905: five Dire bots stood about 695 from the radiant lair (-2500,1850) for 60 s. A sighting there is
-- "at a lair" by #87's 700 range but walking by the card's 400.
T.test("SeenPlace: the game 315 spot 695 from the radiant lair reads walking", function()
	local R = rules()
	local place, toRadiant = R.SeenPlace({ x = -2500, y = 1850 }, RADIANT, DIRE)
	T.eq(place, "walking", "place")
	T.near(toRadiant, 695, 2, "distance")
end)

T.test("SinceSwitch: nothing before 15:00, then seconds into each 5 minutes", function()
	local R = rules()
	T.eq(R.SinceSwitch(600, 900, 300), nil, "before the first change")
	T.eq(R.SinceSwitch(900, 900, 300), 0, "at the first change")
	T.eq(R.SinceSwitch(1828, 900, 300), 28, "game 315 commit, 28 s after 30:00")
	T.eq(R.SinceSwitch(2735, 900, 300), 35, "45:35")
end)

T.test("SeenLogDue: a new sighting, a place change, the walk trace, and quiet otherwise", function()
	local R = rules()
	T.eq(R.SeenLogDue(nil, 1828, "radiant", 28), true, "first sighting")
	local state = { seenAt = 1828, logAt = 1828, place = "walking" }
	local due, why = R.SeenLogDue(state, 1829, "walking", 29)
	T.eq(due, false, "a second later, same place")
	due, why = R.SeenLogDue(state, 1829, "radiant", 29)
	T.eq(why, "place", "walked into the lair")
	due, why = R.SeenLogDue(state, 1833, "walking", 33)
	T.eq(why, "walk", "every 5 s after a lair change")
	due = R.SeenLogDue(state, 1833, "walking", 200)
	T.eq(due, false, "no walk trace long after the change")
	due, why = R.SeenLogDue(state, 1840, "walking", 40)
	T.eq(why, "new", "seen again after 10 s out of sight")
end)

T.test("EmptyPitDue: at the take spot with Roshan unseen", function()
	local R = rules()
	local s = { inRoshan = true, desire = 0.96, takeDist = 650, seenAge = 12, roshAlive = true, now = 1850 }
	T.eq(R.EmptyPitDue(s), true, "game 315: 650 from the spot, unseen 12 s")
	s.logAt = 1845
	T.eq(R.EmptyPitDue(s), false, "printed 5 s ago")
	s.logAt = 1840
	T.eq(R.EmptyPitDue(s), true, "printed 10 s ago")
	s.seenAge = 3
	T.eq(R.EmptyPitDue(s), false, "seen 3 s ago")
	s.seenAge = nil
	T.eq(R.EmptyPitDue(s), true, "never seen")
	s.takeDist = 1500
	T.eq(R.EmptyPitDue(s), false, "still walking to the spot")
	s.takeDist = 300
	s.inRoshan = false
	T.eq(R.EmptyPitDue(s), false, "another mode")
	s.inRoshan = true
	s.desire = 0.1
	T.eq(R.EmptyPitDue(s), false, "the take was dropped")
	s.desire = 0.96
	s.roshAlive = false
	T.eq(R.EmptyPitDue(s), false, "Roshan dead by the timer")
end)

-- Game 188, 40:18: Crystal Maiden got the team call (0.96) and walked to mid in another mode.
T.test("CalledElsewhereDue: once per call, after the grace, only out of Roshan mode", function()
	local R = rules()
	local state = {}
	T.eq(R.CalledElsewhereDue(state, 2418, 0.96, false), false, "the call starts")
	T.eq(R.CalledElsewhereDue(state, 2419, 0.96, false), false, "inside the 2 s grace")
	T.eq(R.CalledElsewhereDue(state, 2420, 0.96, false), true, "still in another mode")
	T.eq(R.CalledElsewhereDue(state, 2421, 0.96, false), false, "once per call")
	T.eq(R.CalledElsewhereDue(state, 2425, 0.0, false), false, "the call ends")
	T.eq(R.CalledElsewhereDue(state, 2430, 0.96, true), false, "a new call, in Roshan mode")
	T.eq(R.CalledElsewhereDue(state, 2433, 0.96, true), false, "in Roshan mode")
	T.eq(R.CalledElsewhereDue(state, 2434, 0.96, false), true, "left the mode during the call")
	local quiet = {}
	T.eq(R.CalledElsewhereDue(quiet, 100, 0.6, false), false, "a 0.6 desire is not a call")
	T.eq(R.CalledElsewhereDue(quiet, 103, 0.6, false), false, "still not a call")
end)

T.test("RallyAct: a hero only seen 1200-1400 away who is no threat lets the walk go on", function()
	local R = rally()
	local act, restart = R.Act({ enemyNear = false, seenNear = true, hit = false, run = false })
	T.eq(act, "walk-on", "act")
	T.eq(restart, false, "the gather's clock keeps running")
end)

T.test("RallyAct: real threats keep the old answers and restart the clock", function()
	local R = rally()
	local act, restart = R.Act({ enemyNear = false, seenNear = true, hit = false, run = true })
	T.eq(act, "run", "outnumbered by a seen hero")
	T.eq(restart, true, "restart")
	act = R.Act({ enemyNear = true, seenNear = true, hit = false, run = false })
	T.eq(act, "fight", "a hero within 1200 and the fight is ours")
	act = R.Act({ enemyNear = true, seenNear = true, hit = true, run = true })
	T.eq(act, "run", "a hero within 1200 and we are weaker")
	act, restart = R.Act({ enemyNear = false, seenNear = false, hit = true, run = false })
	T.eq(act, "back", "hit by a hero not in sight")
	T.eq(restart, true, "restart")
	act, restart = R.Act({ enemyNear = false, seenNear = false, hit = false, run = false })
	T.eq(act, "none", "nothing near")
	T.eq(restart, false, "no restart")
end)
