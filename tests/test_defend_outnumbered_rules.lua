-- bots/lib/systems/defend_outnumbered_rules.lua and its two calls in bots/lib/systems/defend.lua (#294, games 243 and
-- 244): a lane defence counts the enemy heroes seen near the tower, not only those in sight, and a lane rim falls back
-- when badly outnumbered; each spot has one held verdict per team.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered_rules")
end

-- Game 243 (build e2219b5). The log has the counts, not the spots: the enemy spots below are SYNTHETIC, 2000-2400 north
-- of the tower on the top lane (out of the 1600 in-sight circle, inside the forecast's 2500), as the deaths at
-- -6251,-129 / -6769,-59 / -6461,-673 suggest. Radiant top T2 at -6510,-1271 (the towers of
-- tests/test_danger_map_rules.lua).
local TOP_T2 = { x = -6510, y = -1271 }
local FIVE_NORTH = {
	{ x = -6300, y = 800, unseen = 0 },
	{ x = -6000, y = 900, unseen = 0 },
	{ x = -6600, y = 1000, unseen = 0 },
	{ x = -6900, y = 700, unseen = 0 },
	{ x = -6200, y = 1100, unseen = 0 },
}

T.test("defend outnumbered: the count is the forecast's (last seen within 2500 in the last 10s)", function()
	local R = rules()
	T.eq(R.Count(FIVE_NORTH, TOP_T2.x, TOP_T2.y, R.FOG_RADIUS, R.FOG_SEEN), 5, "t=2045-2056: forecast-lane enemies=5")
	local stale = {
		{ x = -6300, y = 800, unseen = 11 }, -- seen 11s ago
		{ x = -6300, y = 1400, unseen = 0 }, -- 2671 out
		{ x = -6300, y = 800, unseen = 10 }, -- 10s: still counted
		{ x = -6400, y = 900, unseen = 1 }, -- seen a second ago
	}
	T.eq(R.Count(stale, TOP_T2.x, TOP_T2.y, R.FOG_RADIUS, R.FOG_SEEN), 2, "older than 10s or past 2500: left out")
	T.eq(R.Count(stale, TOP_T2.x, TOP_T2.y, R.FOG_RADIUS, 2), 1, "seen= counts only the recent ones")
	T.eq(R.Count(nil, 0, 0, R.FOG_RADIUS, R.FOG_SEEN), 0, "no snapshot")
end)

T.test("defend outnumbered: ours counts the bot once and allies TPing in", function()
	local R = rules()
	T.eq(R.Ours({ 1, 2, 3, 4 }, {}, 1), 4, "t=2054: four bots at the T2")
	T.eq(R.Ours({ 2, 3 }, {}, 1), 3, "the bot still walking in is counted")
	local ours, tp = R.Ours({ 1, 2 }, { 2, 5 }, 1)
	T.eq(ours, 3, "a TP of one already there is not counted twice")
	T.eq(tp, 1, "one TP")
end)

T.test("defend outnumbered: the team's ours leaves out the asking bot, at least one", function()
	local R = rules()
	T.eq(R.TeamOurs({ 1, 2 }, {}), 2, "two at the spot")
	T.eq(R.TeamOurs({}, {}), 1, "nobody at the spot: the defender who asks")
	local ours, tp = R.TeamOurs({ 1 }, { 1, 3 })
	T.eq(ours, 2, "a TP of one already there is not counted twice")
	T.eq(tp, 1, "one TP")
end)

T.test("defend outnumbered: lane wave skip at the game 243 counts", function()
	local R = rules()
	local skip, margin = R.LaneWaveSkip(5, 4)
	T.ok(skip, "t=2054 top T2: five against four, no step to the wave")
	T.eq(margin, 1)
	T.ok(R.LaneWaveSkip(4, 3), "t=2314 mid T2: four against three")
	T.ok(not R.LaneWaveSkip(4, 4), "even: the creep steps as before")
	T.ok(not R.LaneWaveSkip(0, 1), "nobody seen near")
	-- The review's margin of 2 would have let both game 243 steps through (the reason LANE_MARGIN is 1).
	T.ok(5 - 4 < 2 and 4 - 3 < 2, "both cases were a margin of 1")
end)

-- Game 244 (build 36f2112): the lane wait let go on one read with fewer.
T.test(
	"defend outnumbered: the lane wait holds 4s after the last read that fired it (game 244 t=947, t=1087)",
	function()
		local R = rules()
		-- t=947, Dire mid T2: fog=5 against three of ours.
		local wait = R.LaneWait(nil, 5, 3, 947)
		T.ok(wait.on, "t=947: the wait")
		T.eq(wait.why, "fog-outnumbered")
		T.eq(wait.margin, 2)
		T.eq(wait.untilAt, 947 + R.LANE_WAIT_HOLD)
		-- t=949: the count read three (all four bots stepped to the wave): still the wait.
		wait = R.LaneWait(wait, 3, 3, 949)
		T.ok(wait.on, "t=949: held")
		T.eq(wait.why, "fog-held")
		T.eq(wait.margin, 0)
		wait = R.LaneWait(wait, 3, 3, 950.9)
		T.ok(wait.on, "inside the hold")
		wait = R.LaneWait(wait, 3, 3, 951.1)
		T.ok(not wait.on, "the count stayed under the margin for 4s: the wait ends")
		-- A read that fires again inside the hold starts it again.
		wait = R.LaneWait(nil, 5, 3, 960)
		wait = R.LaneWait(wait, 3, 3, 962)
		wait = R.LaneWait(wait, 5, 4, 963)
		T.eq(wait.why, "fog-outnumbered", "t=963: outnumbered again")
		T.eq(wait.untilAt, 963 + R.LANE_WAIT_HOLD, "the hold runs from the last such read")
		-- t=1087, Radiant mid T1: Bloodseeker fog=2 alone, then an ally walks in the same second.
		wait = R.LaneWait(nil, 2, 1, 1087)
		wait = R.LaneWait(wait, 2, 2, 1087.5)
		T.ok(wait.on, "t=1087: no creep step in the same second")
		T.eq(wait.why, "fog-held")
		T.ok(not R.LaneWait(nil, 2, 2, 100).on, "even, no wait before: no wait")
		T.ok(
			not R.LaneWait({ on = true, untilAt = 2504, readAt = 2500 }, 1, 1, 10).on,
			"a clock that went back: no wait"
		)
	end
)

-- Game 243 t=2164-2173 at the leash's count (ours within 2500 of the rim, the bot no longer counted on its own).
T.test("defend outnumbered: the rim verdict through game 243 t=2164-2173 at the 2500 count", function()
	local R = rules()
	-- t=2164-2167: five against four (`hg-fight-leash act=hold enemies=5 allies=4`): fall back.
	local verdict = R.RimVerdict(nil, 5, 4, 2164)
	T.eq(verdict.act, "fall-back", "t=2164")
	T.eq(verdict.why, "outnumbered")
	T.eq(verdict.margin, 1)
	T.ok(verdict.changed, "the first fall-back is a change")
	for t = 2165, 2167 do
		verdict = R.RimVerdict(verdict, 5, 4, t)
		T.eq(verdict.act, "fall-back", "t=" .. t)
		T.ok(not verdict.changed, "t=" .. t .. ": no change")
	end
	T.eq(verdict.untilAt, 2167 + R.FALL_BACK_HOLD)
	-- t=2168-2169: Death Prophet's sighting ran out, four against four (Bloodseeker, 2200 out, counted): held.
	verdict = R.RimVerdict(verdict, 4, 4, 2168)
	T.eq(verdict.act, "fall-back", "t=2168")
	T.eq(verdict.why, "held")
	verdict = R.RimVerdict(verdict, 4, 4, 2169)
	T.eq(verdict.act, "fall-back", "t=2169")
	-- t=2170: the hold is over. The cost of the 2500 count (at 1600 it read four against three to the wipe at t=2173);
	-- the maintainer question on PR #566.
	verdict = R.RimVerdict(verdict, 4, 4, 2170)
	T.eq(verdict.act, "free", "t=2170")
	T.eq(verdict.why, "even")
	T.ok(verdict.changed)
	-- The review's margin of 2 would not have fallen back at all.
	T.ok(5 - 4 < 2, "t=2164 was a margin of 1")
end)

T.test("defend outnumbered: a rim verdict does not switch inside its 3s hold, either way", function()
	local R = rules()
	-- A count that flickers at the margin (three against two, then three; game 244 t=2848-2866 read 2-3 each second).
	local verdict = R.RimVerdict(nil, 3, 2, 100)
	T.eq(verdict.act, "fall-back")
	verdict = R.RimVerdict(verdict, 3, 3, 101)
	T.eq(verdict.act, "fall-back", "t=101: held")
	T.eq(verdict.why, "held")
	verdict = R.RimVerdict(verdict, 3, 2, 102)
	T.eq(verdict.why, "outnumbered")
	T.eq(verdict.untilAt, 105, "the hold runs from the last outnumbered read")
	verdict = R.RimVerdict(verdict, 3, 3, 104.9)
	T.eq(verdict.act, "fall-back", "t=104.9: held")
	verdict = R.RimVerdict(verdict, 3, 3, 105)
	T.eq(verdict.act, "free", "t=105: the hold is over")
	T.ok(verdict.changed)
	T.eq(verdict.untilAt, 108, "the free verdict holds too")
	-- Inside the free hold a read one above ours does not send the team back.
	verdict = R.RimVerdict(verdict, 3, 2, 106)
	T.eq(verdict.act, "free", "t=106")
	T.eq(verdict.why, "free-held")
	T.ok(not verdict.changed)
	verdict = R.RimVerdict(verdict, 3, 2, 107.9)
	T.eq(verdict.act, "free", "t=107.9")
	verdict = R.RimVerdict(verdict, 3, 2, 108)
	T.eq(verdict.act, "fall-back", "t=108: the free hold is over")
	T.ok(verdict.changed)
	-- Two or more above ours is a real change: back at once, inside the free hold.
	verdict = R.RimVerdict(nil, 3, 2, 200)
	verdict = R.RimVerdict(verdict, 2, 2, 201)
	verdict = R.RimVerdict(verdict, 2, 2, 202)
	verdict = R.RimVerdict(verdict, 2, 2, 203)
	T.eq(verdict.act, "free", "t=203")
	verdict = R.RimVerdict(verdict, 4, 2, 204)
	T.eq(verdict.act, "fall-back", "t=204: four against two")
	T.eq(verdict.why, "outnumbered")
	-- A rim no defender read for longer than the hold: no hold is left in its verdict, but the change is still a change.
	verdict = R.RimVerdict({ act = "fall-back", untilAt = 303, readAt = 300 }, 3, 3, 310)
	T.eq(verdict.act, "free", "after a gap")
	T.ok(verdict.changed, "the end of the old fall-back is logged")
	T.eq(verdict.untilAt, nil, "no free hold after a gap")
	verdict = R.RimVerdict(verdict, 3, 2, 310.5)
	T.eq(verdict.act, "fall-back", "so a new read of one above goes back at once")
	-- A clock that went back (a new game, a test reset) drops the old verdict.
	verdict = R.RimVerdict({ act = "fall-back", untilAt = 2503, readAt = 2500 }, 2, 2, 10)
	T.eq(verdict.act, "free", "a new clock")
	T.ok(not verdict.changed)
end)

-- The wiring: Defend.DefendThink with the stub (the setup of tests/test_defend_think.lua).
local ANCIENT = { x = -5500, y = -5000 }
local MID_T3 = { x = -4000, y = -3500 }
local MID_T1 = { x = -1500, y = -1200 }

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

local function setup(opts)
	opts = opts or {}
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_RADIANT] = building("npc_dota_goodguys_fort", ANCIENT)
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
	towers[Dota.Tower.Base1] = building("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = building("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	if opts.t1 then
		towers[Dota.Tower.Mid1] = building("npc_dota_goodguys_tower1_mid", MID_T1)
	end
	_G.GetBarracks = function()
		return nil
	end
	local creeps = {}
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return listAll(listType)
	end
	-- aged[pid] = seconds: that enemy's last sighting is that old (the stub's are all 0s old).
	local aged = {}
	local lastSeen = GetHeroLastSeenInfo
	_G.GetHeroLastSeenInfo = function(pid)
		local info = lastSeen(pid)
		if aged[pid] ~= nil and info ~= nil and info[1] ~= nil then
			info[1].time_since_seen = aged[pid]
		end
		return info
	end
	_G.GetAmountAlongLane = function(lane)
		return { amount = 0.3, distance = lane == LANE_MID and 100 or 3000 }
	end
	bot._loc = Vector(-3000, -2800, 0)
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = { "move", loc }
	end
	bot.Action_AttackMove = function(_, loc)
		orders[#orders + 1] = { "attack-move", loc }
	end
	bot.Action_AttackUnit = function(_, unit)
		orders[#orders + 1] = { "attack", unit:GetLocation(), unit }
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.WeAreStronger = function()
		return false
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	return {
		bot = bot,
		Defend = Defend,
		Dota = Dota,
		Fu = Fu,
		orders = orders,
		towers = towers,
		creeps = creeps,
		aged = aged,
	}
end

local function thinkAt(g, dt)
	Stub.time = Stub.time + dt
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
end

local function think(g)
	return thinkAt(g, 3)
end

local function lastStep()
	for i = #Stub.printed, 1, -1 do
		local step = string.match(Stub.printed[i], "hg%-step step=(%S+)")
		if step ~= nil then
			return step
		end
	end
	return nil
end

local function printedSince(from, pattern)
	for i = from + 1, #Stub.printed do
		if string.find(Stub.printed[i], pattern) then
			return Stub.printed[i]
		end
	end
	return nil
end

local function countSince(from, pattern)
	local count = 0
	for i = from + 1, #Stub.printed do
		if string.find(Stub.printed[i], pattern) then
			count = count + 1
		end
	end
	return count
end

local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test("defend outnumbered: a T1 with two heroes seen just out of sight: wait behind it, not at the wave", function()
	local g = setup({ t1 = true })
	-- A creep at the T1, the bot walking in (2263 out), no ally near.
	g.creeps[1] = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee",
		team = TEAM_DIRE,
		loc = Vector(MID_T1.x + 200, MID_T1.y + 200, 0),
	})
	local dire = Stub.teams[TEAM_DIRE]
	-- Two seen 2000-2050 from the T1 toward their side: out of the 1600 in-sight circle, in the 2500 count.
	dire[1]._loc = Vector(0, 200, 0)
	dire[2]._loc = Vector(100, 0, 0)
	local from = #Stub.printed
	local order = think(g)
	T.eq(lastStep(), "lane-back", "the wait step")
	T.eq(order[1], "move", "a move, not the attack on the creep")
	T.ok(dist(order[2], MID_T1) <= 600, "behind the T1: " .. dist(order[2], MID_T1))
	local fountain = g.Fu.GetTeamFountain()
	T.ok(dist(order[2], fountain) < dist(MID_T1, fountain), "on the fountain side")
	local line = printedSince(from, "lane%-wave%-skip why=fog%-outnumbered")
	T.ok(line ~= nil, "lane-wave-skip line")
	T.ok(line ~= nil and string.find(line, "fog=2 ours=1", 1, true) ~= nil, tostring(line))
	-- One of them only: one against one, but the wait holds LANE_WAIT_HOLD (4s) after the read that fired it
	-- (game 244 t=947-949: the bots stepped to the wave 2s after the skip).
	dire[2]._loc = Vector(6000, 6000, 0)
	from = #Stub.printed
	order = think(g)
	T.eq(lastStep(), "lane-back", "3s later: still the wait")
	T.eq(order[1], "move", "no attack on the creep yet")
	line = printedSince(from, "lane%-wave%-skip why=fog%-held")
	T.ok(line ~= nil and string.find(line, "fog=1 ours=1", 1, true) ~= nil, tostring(line))
	-- 6s after: the hold is over, the creep step as before.
	order = think(g)
	T.ok(lastStep() ~= "lane-back", "even: " .. tostring(lastStep()))
	T.eq(order[1], "attack", "the creep at the tower")
end)

T.test("defend outnumbered: a rim fight against more heroes than ours near the rim falls back (t=2164)", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire = Stub.teams[TEAM_DIRE]
	-- t=2164: one hero seen at the rim in the last 5s (the rim's own count, heroesAtRim=1) and two more seen there 7s
	-- ago (in the 10s fog count only).
	for i = 1, 3 do
		dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
	end
	g.aged[dire[2]:GetPlayerID()], g.aged[dire[3]:GetPlayerID()] = 7, 7
	-- Ours within 2500 of the rim: the bot and one ally by the Ancient (two against one: the rim's step reads hg-fight);
	-- the other three far away (top lane).
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[2]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 600, 0)
	for i = 3, 5 do
		radiant[i]._loc = Vector(-6000, 3000, 0)
	end
	local from = #Stub.printed
	local order = think(g)
	T.eq(lastStep(), "hg-back", "back, not the rim fight")
	T.ok(dist(order[2], ANCIENT) <= 800, "back at the Ancient (the T3 is down): " .. dist(order[2], ANCIENT))
	-- The T3 is down and they stand behind it: the heroes state's spot (lane=zone), not the mid rim.
	local line = printedSince(from, "hg%-fight%-leash lane=zone act=fall%-back why=outnumbered")
	T.ok(line ~= nil and string.find(line, "enemies=3 seen=1 allies=2", 1, true) ~= nil, tostring(line))
	local team = printedSince(from, "radiant rim%-verdict rim=zone act=fall%-back why=outnumbered allies=2 enemies=3")
	T.ok(team ~= nil, "the team's verdict line")
	-- Two more allies come by the Ancient (four against three): the fight again once the holds are over.
	radiant[3]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 900, 0)
	radiant[4]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 1200, 0)
	from = #Stub.printed
	order = thinkAt(g, 4) -- past both 3s holds
	T.eq(lastStep(), "hg-fight", "with the team at the rim")
	T.ok(dist(order[2], MID_T3) <= 1200, "at the rim")
	T.ok(printedSince(from, "radiant rim%-verdict rim=zone act=free") ~= nil, "the change is logged")
end)

T.test("defend outnumbered: outnumbered at the Ancient, one strong read sends nobody out (game 253 t=2508)", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire, radiant = Stub.teams[TEAM_DIRE], Stub.teams[TEAM_RADIANT]
	-- Two of theirs behind our mid T3 (three would start the siege's group-up); the bot is alone at the Ancient.
	for i = 1, 2 do
		dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
	end
	g.bot._loc = Vector(ANCIENT.x + 100, ANCIENT.y + 100, 0)
	for i = 2, 5 do
		radiant[i]._loc, radiant[i]._alive = Vector(-7000, -6500, 0), false
	end
	-- Game 253: the strength read said stronger, with four of theirs there and three of ours.
	g.Fu.WeAreStronger = function()
		return true
	end
	local from = #Stub.printed
	local order = think(g)
	T.eq(lastStep(), "hg-back", "stays back")
	T.ok(dist(order[2], ANCIENT) <= 800, "at the Ancient: " .. dist(order[2], ANCIENT))
	local line = printedSince(from, "hg%-fight%-leash lane=zone act=fall%-back why=outnumbered")
	T.ok(line ~= nil and string.find(line, "enemies=2 seen=2 allies=1", 1, true) ~= nil, tostring(line))
	-- Two dead allies are back, behind the Ancient and about 3100 from the spot: they count, three against two, out
	-- they go.
	for i = 2, 3 do
		radiant[i]._loc, radiant[i]._alive = Vector(ANCIENT.x - 700 - 100 * i, ANCIENT.y - 800, 0), true
	end
	order = thinkAt(g, 4)
	T.eq(lastStep(), "hg-fight", "three against two")
	T.ok(dist(order[2], MID_T3) <= 1200, "where they stand")
end)

T.test("defend outnumbered: a bot that entered hg-fight a second ago goes back with the team's verdict", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire = Stub.teams[TEAM_DIRE]
	local radiant = Stub.teams[TEAM_RADIANT]
	-- One hero at the rim against the bot and one ally by the Ancient: hg-fight.
	dire[1]._loc = Vector(MID_T3.x - 120, MID_T3.y - 180, 0)
	radiant[2]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 600, 0)
	for i = 3, 5 do
		radiant[i]._loc = Vector(-6000, 3000, 0)
	end
	think(g)
	T.eq(lastStep(), "hg-fight", "two against one")
	-- A second later two more are counted by the rim, seen there 7s ago: three against two. The bot's own 3s step hold
	-- would keep the fight (game 244: act=fall-back-wait); the team's verdict takes it back now.
	dire[2]._loc = Vector(MID_T3.x - 60, MID_T3.y - 180, 0)
	dire[3]._loc = Vector(MID_T3.x, MID_T3.y - 180, 0)
	g.aged[dire[2]:GetPlayerID()], g.aged[dire[3]:GetPlayerID()] = 7, 7
	local from = #Stub.printed
	local order = thinkAt(g, 1)
	T.eq(lastStep(), "hg-back", "back with the team, inside the step hold")
	T.ok(dist(order[2], ANCIENT) <= 800, "toward the Ancient: " .. dist(order[2], ANCIENT))
	T.ok(printedSince(from, "act=fall%-back why=outnumbered") ~= nil, "the fall-back line")
	T.ok(printedSince(from, "fall%-back%-wait") == nil, "no wait")
end)

T.test("defend outnumbered: two defenders of one rim, one 2700 out, read the same verdict", function()
	local g = setup()
	local DefendOutnumbered = require(GetScriptDirectory() .. "/lib/systems/defend_outnumbered")
	local rim = Vector(MID_T3.x, MID_T3.y, 0)
	local dire = Stub.teams[TEAM_DIRE]
	-- Two enemies: one at the rim, one seen 2000 out on the lane (in the 2500 count).
	dire[1]._loc = Vector(rim.x - 100, rim.y - 100, 0)
	dire[2]._loc = Vector(rim.x + 1400, rim.y + 1400, 0)
	-- The bot at the rim; an ally 2700 out walking in; the rest far away. Each counting itself (the old rule), the bot
	-- read one against two (back) and the walker two against two (free).
	local radiant = Stub.teams[TEAM_RADIANT]
	g.bot._loc = Vector(rim.x - 200, rim.y - 200, 0)
	local walker = radiant[2]
	walker._loc = Vector(rim.x + 1910, rim.y + 1910, 0)
	for i = 3, 5 do
		radiant[i]._loc = Vector(-6000, 3000, 0)
	end
	Stub.time = 2510
	local from = #Stub.printed
	T.eq(DefendOutnumbered.RimStep(g.bot, "hg-fight", "mid", rim, { heroes = 1 }), "hg-back", "the bot at the rim")
	T.eq(DefendOutnumbered.RimStep(walker, "hg-fight", "mid", rim, { heroes = 1 }), "hg-back", "the ally 2700 out")
	local botLine = printedSince(from, "juggernaut hg%-fight%-leash lane=mid act=fall%-back")
	local walkerLine = printedSince(from, "lina hg%-fight%-leash lane=mid act=fall%-back")
	for _, line in ipairs({ tostring(botLine), tostring(walkerLine) }) do
		T.ok(string.find(line, "enemies=2 seen=2 allies=1 tp=0 margin=1", 1, true) ~= nil, line)
	end
	T.eq(countSince(from, "rim%-verdict"), 1, "one team line")
	-- The walker arrives (two against two): the verdict holds, for both; no new team line inside the hold.
	walker._loc = Vector(rim.x + 300, rim.y + 300, 0)
	Stub.time = 2511
	T.eq(DefendOutnumbered.RimStep(walker, "hg-fight", "mid", rim, { heroes = 1 }), "hg-back", "held for the walker")
	T.eq(DefendOutnumbered.RimStep(g.bot, "hg-fight", "mid", rim, { heroes = 1 }), "hg-back", "held for the bot")
	T.eq(countSince(from, "rim%-verdict"), 1, "no change inside the hold")
	-- Past the hold: free for both, one team line for the change.
	Stub.time = 2513.5
	T.eq(DefendOutnumbered.RimStep(g.bot, "hg-fight", "mid", rim, { heroes = 1 }), "hg-fight", "free for the bot")
	T.eq(DefendOutnumbered.RimStep(walker, "hg-fight", "mid", rim, { heroes = 1 }), "hg-fight", "free for the walker")
	T.eq(countSince(from, "rim%-verdict"), 2, "one line for the change")
end)

T.test("defend outnumbered: the team that fell back to the Ancient goes up together (no latch)", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire = Stub.teams[TEAM_DIRE]
	for i = 1, 2 do
		dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
	end
	-- All five by the Ancient, where hg-back walks once the T3 is down: 1800-2000 from the rim, inside the 2500 the
	-- verdict counts ours out to. Counting only 1600 around the rim, each would read one against two and stay back.
	g.bot._loc = Vector(ANCIENT.x - 100, ANCIENT.y - 100, 0)
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[2]._loc = Vector(ANCIENT.x + 100, ANCIENT.y, 0)
	radiant[3]._loc = Vector(ANCIENT.x, ANCIENT.y + 100, 0)
	radiant[4]._loc = Vector(ANCIENT.x - 100, ANCIENT.y + 100, 0)
	radiant[5]._loc = Vector(ANCIENT.x, ANCIENT.y - 100, 0)
	local from = #Stub.printed
	local order = think(g)
	T.eq(lastStep(), "hg-fight", "five against two: up to the rim")
	T.ok(dist(order[2], MID_T3) <= 1200, "toward the rim: " .. dist(order[2], MID_T3))
	T.ok(printedSince(from, "act=fall%-back") == nil, "no fall-back line")
end)
