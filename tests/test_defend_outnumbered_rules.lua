-- bots/lib/systems/defend_outnumbered_rules.lua and its two calls in bots/lib/systems/defend.lua (#294, game 243): a
-- lane defence counts the enemy heroes seen near the tower, not only those in sight, and a lane rim falls back when
-- badly outnumbered.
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

T.test("defend outnumbered: rim fall-back at one more, through the whole t=2164-2173 fight", function()
	local R = rules()
	local fallBack, why, margin, untilAt = R.RimFallBack(5, 3, nil, 2164)
	T.ok(fallBack, "t=2164 top rim: five against the three at the rim")
	T.eq(why, "outnumbered")
	T.eq(margin, 2)
	T.eq(untilAt, 2164 + R.FALL_BACK_HOLD)
	-- t=2168-2173: Death Prophet's last sighting ran out (TP'd away at t=2158), four against the same three.
	for t = 2168, 2173 do
		fallBack, why, margin, untilAt = R.RimFallBack(4, 3, untilAt, t)
		T.ok(fallBack, "t=" .. t .. ": four against three, still back")
		T.eq(why, "outnumbered", "t=" .. t)
		T.eq(margin, 1, "t=" .. t)
	end
	-- With the review's margin of 2 only the five-count readings (to about t=2167) fall back, and the 3s hold runs out
	-- before the wipe at t=2173.
	T.ok(5 - 3 >= 2 and 4 - 3 < 2, "only the first reading was a margin of 2")
	fallBack, why = R.RimFallBack(3, 3, untilAt, 2174)
	T.ok(fallBack, "even a second later: still back")
	T.eq(why, "held")
	T.ok(not R.RimFallBack(3, 3, untilAt, 2177), "the hold ran out")
	T.ok(not R.RimFallBack(3, 4, nil, 2164), "we are more: fight as before")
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
	return { bot = bot, Defend = Defend, Dota = Dota, Fu = Fu, orders = orders, towers = towers, creeps = creeps }
end

local function think(g)
	Stub.time = Stub.time + 3
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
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
	-- One of them only: one against one, the creep step as before.
	dire[2]._loc = Vector(6000, 6000, 0)
	order = think(g)
	T.ok(lastStep() ~= "lane-back", "even: " .. tostring(lastStep()))
	T.eq(order[1], "attack", "the creep at the tower")
end)

T.test("defend outnumbered: a rim fight against more heroes than ours at the rim falls back (t=2164)", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire = Stub.teams[TEAM_DIRE]
	for i = 1, 3 do
		dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
	end
	-- Three allies by the Ancient, about 2100 from the rim: inside the old 2500 count (four against three: hg-fight), out
	-- of the 1600 at the rim. At the rim: the bot alone against three.
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[2]._loc = Vector(-5900, -4900, 0)
	radiant[3]._loc = Vector(-5950, -4800, 0)
	radiant[4]._loc = Vector(-5850, -5000, 0)
	radiant[5]._loc = Vector(-6000, 3000, 0)
	local from = #Stub.printed
	local order = think(g)
	T.eq(lastStep(), "hg-back", "back, not the rim fight")
	T.ok(dist(order[2], ANCIENT) <= 800, "back at the Ancient (the T3 is down): " .. dist(order[2], ANCIENT))
	local line = printedSince(from, "hg%-fight%-leash lane=mid act=fall%-back why=outnumbered")
	T.ok(line ~= nil, "fall-back line")
	-- The allies come to the rim (four against three at it): the fight again once the holds are over.
	for i = 2, 4 do
		radiant[i]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 300 * i, 0)
	end
	Stub.time = Stub.time + 1 -- past both 3s holds (think adds 3)
	order = think(g)
	T.eq(lastStep(), "hg-fight", "with the team at the rim")
	T.ok(dist(order[2], MID_T3) <= 1200, "at the rim")
end)

T.test("defend outnumbered: the team that fell back to the Ancient goes up together (no latch)", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local dire = Stub.teams[TEAM_DIRE]
	for i = 1, 2 do
		dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
	end
	-- All five by the Ancient, where hg-back walks once the T3 is down: 1800-2000 from the rim, out of its 1600, within
	-- RIM_GROUP_RADIUS of the bot. Counting only the rim, each would read one against two and stay back.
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
