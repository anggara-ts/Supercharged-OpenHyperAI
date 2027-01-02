-- #543 MEASUREMENT (comes out with the experiment): the defend desire's two team-level reads, asked once per frame
-- (Defend.TeamReads in bots/lib/systems/defend.lua). A kept answer must be the one a new ask would give, within a
-- frame and through both paths of the threat lane's 3-second lock, and every arm must decide what the old code does.
local T = ...
local Stub = T.stub
local Trace = assert(loadfile("tests/decision_trace.lua"))()

local ANCIENT = { x = -5500, y = -5000 }
local TOP_T3 = { x = -6600, y = -1800 }
local MID_T3 = { x = -4000, y = -3500 }
local BOT_T3 = { x = -3800, y = -6100 }
local FAR = { x = 6000, y = 6000 }
local FRAME = 1 / 30

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

-- A Radiant team down to its T3s on every lane, 42 minutes in, every Dire hero far away.
local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local ancient = building("npc_dota_goodguys_fort", ANCIENT)
	Stub.ancients[TEAM_RADIANT] = ancient
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", TOP_T3)
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", BOT_T3)
	towers[Dota.Tower.Base1] = building("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = building("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	_G.GetBarracks = function()
		return nil
	end
	local creeps = {}
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		local list = listAll(listType)
		if listType == UNIT_LIST_ENEMIES then
			for _, unit in ipairs(creeps) do
				list[#list + 1] = unit
			end
		end
		return list
	end
	_G.GetAmountAlongLane = function(lane)
		return { amount = 0.3, distance = lane == LANE_MID and 100 or 3000 }
	end
	for _, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		ally._level = 25
		ally._loc = Vector(-4300, -3900, 0)
	end
	for _, enemy in ipairs(Stub.teams[TEAM_DIRE]) do
		enemy._loc = Vector(FAR.x, FAR.y, 0)
	end
	local lastSeen = { n = 0 }
	local asked = GetHeroLastSeenInfo
	_G.GetHeroLastSeenInfo = function(playerId)
		lastSeen.n = lastSeen.n + 1
		return asked(playerId)
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	return {
		bot = bot,
		Defend = Defend,
		Reads = Defend.TeamReads,
		Dota = Dota,
		towers = towers,
		creeps = creeps,
		ancient = ancient,
		lastSeen = lastSeen,
	}
end

local function heroesAt(spot, count)
	for i, enemy in ipairs(Stub.teams[TEAM_DIRE]) do
		local at = i <= count and spot or FAR
		enemy._loc = Vector(at.x + i * 20, at.y, 0)
	end
end

local function creepsAt(g, spot, count)
	for i = 1, count do
		local unit = Stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = Vector(spot.x + 100 + i * 30, spot.y + 100, 0),
		})
		unit.IsCreep = function()
			return true
		end
		g.creeps[#g.creeps + 1] = unit
	end
end

local function printed(text)
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("defteam lane: asked once per frame, again in the next frame", function()
	local g = setup()
	heroesAt(TOP_T3, 2)
	local first = g.Reads.Lane()
	local oneAsk = g.lastSeen.n
	T.eq(first, LANE_TOP, "two heroes at the top T3")
	T.ok(oneAsk >= 5, "one ask reads the enemy heroes' last-seen info: " .. oneAsk)
	T.eq(g.Reads.Lane(), first, "the second ask")
	T.eq(g.Reads.Lane(), first, "the third ask")
	T.eq(g.lastSeen.n, oneAsk, "kept: no new read within the frame")
	T.eq(g.Reads.stats.laneAsks, 3)
	T.eq(g.Reads.stats.laneKept, 2)
	T.eq(g.Reads.stats.frames, 1)
	Stub.time = Stub.time + FRAME
	T.eq(g.Reads.Lane(), first, "the next frame")
	T.eq(g.lastSeen.n, 2 * oneAsk, "a new frame reads again")
	T.eq(g.Reads.stats.frames, 2)
end)

T.test("defteam lane: the 3-second lock behaves as before (heroes flip it at once, creeps wait it out)", function()
	local g = setup()
	local function both(what, wanted)
		T.eq(g.Reads.Lane(), wanted, what)
		T.eq(g.Reads.Lane(), wanted, what .. ", the kept answer")
	end
	heroesAt(TOP_T3, 2)
	both("two heroes at the top T3", LANE_TOP)
	-- One second later they are at the bottom T3: a hero score flips the lock at once.
	Stub.time = Stub.time + 1
	heroesAt(BOT_T3, 2)
	both("two heroes at the bottom T3, inside the top lock", LANE_BOT)
	-- One second later they are gone and a wave is at the mid T3: creeps alone wait for the lock to run out.
	Stub.time = Stub.time + 1
	heroesAt(FAR, 0)
	creepsAt(g, MID_T3, 6)
	both("creeps at mid inside the bottom lock", LANE_BOT)
	Stub.time = Stub.time + 3.5
	both("the lock has run out", LANE_MID)
end)

T.test("defteam lane: a kept answer that a new ask would not give is seen, printed and replaced", function()
	local g = setup()
	heroesAt(TOP_T3, 2)
	g.Reads.CHECK_EVERY = 2
	local lane = g.Reads.Lane()
	g.Reads.lane.value = 99
	T.eq(g.Reads.Lane(), 99, "the first kept answer is not checked")
	T.eq(g.Reads.Lane(), lane, "the second is: the new answer is used")
	T.eq(g.Reads.stats.laneChecked, 1)
	T.eq(g.Reads.stats.laneDiffers, 1)
	T.eq(printed("[SHy-DEFTEAM]"), 1, "one line")
	T.eq(printed("radiant differs read=lane kept=99 fresh=" .. tostring(lane)), 1, "the differs line")
	T.eq(printed("stopped why=defteam-differs"), 0, "one is not enough to stop")
	-- Two more: three that differ, all of the window's checks.
	for _ = 1, 2 do
		g.Reads.lane.value = 99
		g.Reads.Lane()
		g.Reads.Lane()
	end
	T.eq(g.Reads.stats.laneDiffers, 3)
	T.eq(printed("stopped why=defteam-differs"), 1, "the experiment stops itself")
	T.eq(g.Reads.switch.lane, false, "every switch is off")
	T.eq(g.Reads.switch.base, false)
end)

T.test("defteam base: one table per frame and game state; a differing check is seen", function()
	local g = setup()
	local state = { ourAncient = g.ancient, ancientHP = 1, enemiesAtAncient = 0, enemiesOnHG = 0, team = TEAM_RADIANT }
	local first = g.Reads.Base(state)
	T.eq(first.t4, 2, "both T4s stand")
	T.eq(first.exposed, false)
	T.ok(rawequal(g.Reads.Base(state), first), "the kept table within the frame")
	T.eq(g.Reads.stats.baseAsks, 2)
	T.eq(g.Reads.stats.baseKept, 1)
	local other = { ourAncient = g.ancient, ancientHP = 1, enemiesAtAncient = 2, enemiesOnHG = 0, team = TEAM_RADIANT }
	local second = g.Reads.Base(other)
	T.ok(not rawequal(second, first), "another game state is read anew")
	T.eq(second.heroes, 2)
	T.eq(second.exposed, true)
	Stub.time = Stub.time + FRAME
	local third = g.Reads.Base(other)
	T.ok(not rawequal(third, second), "a new frame is read anew")
	T.ok(rawequal(g.Reads.Base(other), third), "and kept again")
	-- A T4 falls inside the frame (it cannot in a game): the kept answer stays until a check sees it.
	g.Reads.CHECK_EVERY = 2
	g.towers[g.Dota.Tower.Base1]._alive = false
	T.eq(g.Reads.Base(other).t4, 2, "kept, not checked")
	T.eq(g.Reads.Base(other).t4, 1, "checked: the new answer")
	T.eq(g.Reads.stats.baseDiffers, 1)
	T.eq(printed("radiant differs read=base kept=t4:2 fresh=t4:1"), 1, "the differs line")
	local was, now = g.Reads.BaseDiff({ hit = false, creeps = 0 }, { hit = true, creeps = 0 })
	T.eq(was, "hit:false")
	T.eq(now, "hit:true")
	T.eq(g.Reads.BaseDiff(third, third), nil, "the same")
end)

T.test("defteam: the counts line prints when a window is over, with the window's numbers", function()
	local g = setup()
	g.Reads.Lane()
	g.Reads.Lane()
	T.eq(printed("[SHy-DEFTEAM]"), 0, "nothing inside the window")
	Stub.time = Stub.time + 301
	g.Reads.Lane()
	T.eq(
		printed(
			"[SHy-DEFTEAM] t=2801 radiant counts window=301s frames=1 laneAsks=2 laneKept=1 laneChecked=0"
				.. " laneDiffers=0 baseAsks=0 baseKept=0 baseChecked=0 baseDiffers=0"
		),
		1,
		"the first window"
	)
	T.eq(g.Reads.stats.frames, 1, "the new window has the frame that closed the old one")
	T.eq(g.Reads.stats.laneAsks, 1)
end)

-- All five bots' three lane desires in one frame, as when every bot's desires are asked on one tick.
local function desireRound(on)
	local g = setup()
	heroesAt(MID_T3, 3)
	creepsAt(g, MID_T3, 4)
	g.Reads.switch.lane, g.Reads.switch.base = on, on
	local reached = 0
	local step = g.Defend.Step
	g.Defend.Step = function(name)
		if name == "defend.threat" then
			reached = reached + 1
		end
		return step(name)
	end
	local out = {}
	for slot, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
			local desire = g.Defend.GetDefendDesire(ally, lane)
			out[#out + 1] = string.format("%d/%d=%.3f(%s)", slot, lane, desire, tostring(ally._defendWhy))
		end
	end
	return table.concat(out, " "), reached, g
end

T.test("defteam: five bots, three lanes, one frame: the same desires and reasons, fewer reads", function()
	local offText, offReached, offGame = desireRound(false)
	local onText, onReached, onGame = desireRound(true)
	T.ok(offReached >= 2, "the threat step is reached more than once: " .. offReached .. " in " .. offText)
	T.eq(onText, offText, "every desire and its reason")
	T.eq(onReached, offReached, "the same asks reach the threat step")
	T.eq(onGame.Reads.stats.laneAsks, onReached, "every one of them asks for the lane")
	T.eq(onGame.Reads.stats.laneKept, onReached - 1, "all but the first are answered from the kept lane")
	T.eq(onGame.Reads.stats.baseKept, onGame.Reads.stats.baseAsks - 1, "and from the kept base threat")
	T.ok(
		onGame.lastSeen.n < offGame.lastSeen.n,
		"fewer last-seen reads: " .. onGame.lastSeen.n .. " against " .. offGame.lastSeen.n
	)
	T.eq(offGame.Reads.stats.laneAsks, 0, "switched off, the old code runs")
end)

T.test("defteam: every arm decides what the old code decides (decision trace, two heroes)", function()
	local function run(arm)
		return Trace.run(
			T.stub,
			{ scenario = "both", frames = 5, heroes = { "hero_lich", "hero_juggernaut" }, arm = arm }
		)
	end
	local off = run("off")
	T.eq(#off.problems, 0, "every script loads: " .. tostring(off.problems[1]))
	local offText = table.concat(off.lines, "\n")
	for _, arm in ipairs({ "off2", "defteam.lane", "defteam.base", "defteam.both" }) do
		local on = run(arm)
		T.eq(#on.problems, 0, arm .. ": every script loads: " .. tostring(on.problems[1]))
		T.eq(table.concat(on.lines, "\n") == offText, true, arm .. ": the same trace")
	end
end)
