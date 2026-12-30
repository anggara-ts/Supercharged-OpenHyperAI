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
	T.eq(R.SeenPlace({ x = 0, y = 0 }, RADIANT, DIRE, 10), "walking", "the middle of the map, 10 s after a lair change")
	T.eq(R.SeenPlace(nil, RADIANT, DIRE, 10), "unknown", "no location")
	T.eq(R.SeenPlace({ x = 0, y = 0 }, RADIANT, DIRE, nil), "radiant", "before the first lair change: the nearer lair")
end)

-- Headless games 321 / 322 (`seen` lines): his walk between the lairs takes about 30 s (every walking line had
-- sinceSwitch 27 or less); fights in a lair pulled him up to 1253 from its center long after the change.
T.test("SeenPlace: walking only in the walk time after a lair change (games 321 / 322)", function()
	local R = rules()
	T.eq(R.SeenPlace({ x = 2330, y = -2275 }, RADIANT, DIRE, 3), "walking", "321 t=1203: 845 from dire, 3 s in")
	T.eq(R.SeenPlace({ x = -2526, y = 1908 }, RADIANT, DIRE, 27), "walking", "322 t=1827: 635 from radiant, 27 s in")
	T.eq(R.SeenPlace({ x = -3115, y = 1524 }, RADIANT, DIRE, 74), "radiant", "322 t=1874: an in-lair take, 834 off")
	T.eq(R.SeenPlace({ x = -3047, y = 1751 }, RADIANT, DIRE, 58), "radiant", "321 t=1858: an in-lair take, 600 off")
	T.eq(R.SeenPlace({ x = -2993, y = 1912 }, RADIANT, DIRE, 229), "radiant", "322 t=2029: an in-lair take, 437 off")
	T.eq(R.SeenPlace({ x = 1727, y = -2766 }, RADIANT, DIRE, 97), "dire", "321 t=2797: pulled 1253 from the dire lair")
	T.eq(R.SeenPlace({ x = -3195, y = 2394 }, RADIANT, DIRE, 3), "radiant", "his rest spot, inside 400")
end)

-- Game 315 t=1840-1905: five Dire bots stood about 695 from the radiant lair (-2500,1850) for 60 s. A sighting there is
-- "at a lair" by #87's 700 range but walking by the card's 400.
T.test("SeenPlace: the game 315 spot 695 from the radiant lair reads walking", function()
	local R = rules()
	local place, toRadiant = R.SeenPlace({ x = -2500, y = 1850 }, RADIANT, DIRE, 28)
	T.eq(place, "walking", "place, 28 s after the 30:00 change")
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
	due = R.SeenLogDue(state, 1829, "radiant", 29)
	T.eq(due, false, "a place change 1 s after the last line waits (Roshan on the 400 line)")
	due, why = R.SeenLogDue(state, 1830, "radiant", 30)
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
	for _, seenDist in ipairs({ 1200, 1310, 1399 }) do
		local act, restart =
			R.Act({ enemyNear = false, seenNear = true, seenDist = seenDist, hit = false, run = false })
		T.eq(act, "walk-on", "act at " .. seenDist)
		T.eq(restart, false, "the gather's clock keeps running at " .. seenDist)
	end
end)

T.test("RallyAct: a hero last seen within 1200 and out of sight now still steps the walker back", function()
	local R = rally()
	local act, restart = R.Act({ enemyNear = false, seenNear = true, seenDist = 400, hit = false, run = false })
	T.eq(act, "back", "fog or invisibility 400 away")
	T.eq(restart, true, "restart")
	act = R.Act({ enemyNear = false, seenNear = true, seenDist = 1199, hit = false, run = false })
	T.eq(act, "back", "just inside 1200")
end)

T.test("RallyAct: real threats keep the old answers and restart the clock", function()
	local R = rally()
	local act, restart = R.Act({ enemyNear = false, seenNear = true, seenDist = 1300, hit = false, run = true })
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

-- The runtime trace (bots/lib/systems/roshan_trace.lua) against the stub: the lines print and nothing errors.
local function trace(time)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lion", time = time })
	local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
	Utils.GameStates.roshHandle = nil
	Utils.GameStates.roshSeenLoc = nil
	return bot, Utils, require(GetScriptDirectory() .. "/lib/systems/roshan_trace")
end
local function printedWith(word)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("RoshanTrace.Think: a sighting 695 from the radiant lair prints one seen line, place walking", function()
	local bot, Utils, RoshanTrace = trace(1828)
	Utils.GameStates.roshHandle = T.stub.newUnit({
		name = "npc_dota_roshan",
		team = TEAM_NEUTRAL,
		loc = Vector(-2500, 1850, 384),
		maxHp = 10000,
		hero = false,
	})
	RoshanTrace.Think(bot, 0.96)
	local lines = printedWith("seen at=")
	T.eq(#lines, 1, "one line")
	T.ok(string.find(lines[1] or "", "place=walking", 1, true) ~= nil, "place: " .. tostring(lines[1]))
	T.ok(string.find(lines[1] or "", "sinceSwitch=28", 1, true) ~= nil, "since the 30:00 change")
	T.ok(string.find(lines[1] or "", "clockPit=radiant", 1, true) ~= nil, "30:00-35:00 is day: the radiant lair")
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("seen at="), 1, "no second line in the same second")
	T.eq(#printedWith("SHy-ERROR"), 0, "no error line")
	Utils.GameStates.roshHandle = nil
end)

T.test("RoshanTrace.Think: a bot in Roshan mode at the clock lair with Roshan unseen prints empty-pit", function()
	local bot, Utils, RoshanTrace = trace(1850)
	bot._loc = Vector(-2700, 2100, 384)
	bot.GetActiveMode = function()
		return BOT_MODE_ROSHAN
	end
	RoshanTrace.Think(bot, 0.96)
	local lines = printedWith("empty-pit")
	T.eq(#lines, 1, "one line")
	T.ok(string.find(lines[1] or "", "unseen=never", 1, true) ~= nil, "never seen: " .. tostring(lines[1]))
	T.stub.time = 1855
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("empty-pit"), 1, "every 10 s, not every second")
	T.stub.time = 1860
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("empty-pit"), 2, "again after 10 s")
end)

T.test("RoshanTrace.Think: a called bot held by another mode prints called-elsewhere once", function()
	local bot, _, RoshanTrace = trace(2418)
	RoshanTrace.Think(bot, 0.96)
	T.stub.time = 2419
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("called-elsewhere"), 0, "inside the grace")
	T.stub.time = 2420
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("called-elsewhere"), 1, "after 2 s")
	T.stub.time = 2425
	RoshanTrace.Think(bot, 0.96)
	T.eq(#printedWith("called-elsewhere"), 1, "once per call")
end)

-- Games 321 / 322: the defend forecast cut a 0.96 call to 0.70 (`[SHy-DEFEND] forecast-rosh-hold was=0.96
-- desire=0.70`), but called-elsewhere printed desire=0.96, as if a 0.96 call had lost to a 0.75 defend.
T.test(
	"RoshanTrace.Think: called-elsewhere prints the engine's answer, the call and the wrapper that cut it",
	function()
		local bot, _, RoshanTrace = trace(2418)
		RoshanTrace.Think(bot, 0.96, 0.70, "forecast")
		T.stub.time = 2420
		RoshanTrace.Think(bot, 0.96, 0.70, "forecast")
		local lines = printedWith("called-elsewhere")
		T.eq(#lines, 1, "one line")
		T.ok(string.find(lines[1] or "", "desire=0.70 call=0.96 held=forecast", 1, true) ~= nil, tostring(lines[1]))
		T.stub.time = 2425
		RoshanTrace.Think(bot, 0.96, 0.70, "forecast")
		T.eq(#printedWith("called-elsewhere"), 1, "once per call")
	end
)

T.test("RoshanTrace.Think: called-elsewhere with no wrapper cut prints the call twice and held=-", function()
	local bot, _, RoshanTrace = trace(2418)
	RoshanTrace.Think(bot, 0.96)
	T.stub.time = 2420
	RoshanTrace.Think(bot, 0.96)
	local lines = printedWith("called-elsewhere")
	T.eq(#lines, 1, "one line")
	T.ok(string.find(lines[1] or "", "desire=0.96 call=0.96 held=-", 1, true) ~= nil, tostring(lines[1]))
end)
