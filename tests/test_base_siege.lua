-- bots/lib/systems/defend.lua Defend.GetBaseSiege (#405): the base-siege record that holds TPs away from the base. Game
-- 138, 68:45-68:54: Radiant's heroes died in Dire's base (t=4109-4131) and the kept siege (n=3) held Dire's dead4 window
-- TPs (`[SHy-TP] tp-hold why=base-siege reason=window-tp:tower_bot` t=4135-4146 with one Radiant hero alive).
local T = ...
local Stub = T.stub

-- Dire's bottom T3, about where it stands on the map.
local BOT_T3 = { x = 6250, y = 3250 }

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_DIRE, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

-- A Dire bot; Radiant's heroes 1-3 stand at Dire's bottom T3, 4-5 far away.
local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_DIRE, time = 4125 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_DIRE] = building("npc_dota_badguys_fort", { x = 5500, y = 5000 })
	Stub.towers[TEAM_DIRE][Dota.Tower.Bot3] = building("npc_dota_badguys_tower3_bot", BOT_T3)
	local enemies = Stub.teams[TEAM_RADIANT]
	for i = 1, 3 do
		enemies[i]._loc = Vector(BOT_T3.x - 300 * i, BOT_T3.y - 200, 0)
	end
	enemies[4]._loc = Vector(-3000, -3000, 0)
	enemies[5]._loc = Vector(-3500, -2500, 0)
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	-- Each test starts with no siege and no recent check (the record is shared team state).
	local states = require(GetScriptDirectory() .. "/lib/systems/utils").GameStates
	states.baseSiege, states.baseSiegeCheckAt = nil, nil
	return { bot = bot, Defend = Defend, enemies = enemies }
end

local function step(g, seconds)
	Stub.time = Stub.time + seconds
	return g.Defend.GetBaseSiege()
end

local function clearLine()
	for i = #Stub.printed, 1, -1 do
		if string.find(Stub.printed[i], "base-siege-clear", 1, true) then
			return Stub.printed[i]
		end
	end
	return nil
end

T.test("base siege: three enemy heroes at a T3 start it, with alive=", function()
	local g = setup()
	local siege = step(g, 0)
	T.ok(siege ~= nil, "siege on")
	T.eq(siege.n, 3)
	T.eq(siege.alive, 5)
end)

T.test("base siege: cleared at once when the heroes who made it die (game 138, t=4131-4135)", function()
	local g = setup()
	T.ok(step(g, 0) ~= nil, "siege on")
	-- t=4109-4131: three die in our base, a fourth elsewhere. One Radiant hero alive (alive=5/1).
	for i = 1, 4 do
		g.enemies[i]._alive = false
	end
	T.eq(step(g, 1), nil, "no siege one check later, well inside the 10s hold")
	local line = clearLine()
	T.ok(line ~= nil, "clear line printed")
	T.ok(string.find(line, "why=dead", 1, true) ~= nil, line)
	T.ok(string.find(line, "alive=1", 1, true) ~= nil, line)
	T.ok(string.find(line, "was=3", 1, true) ~= nil, line)
end)

T.test("base siege: an enemy team with 3 dead (an advantage window) cannot keep one", function()
	local g = setup()
	T.ok(step(g, 0) ~= nil, "siege on")
	-- Two of the siege heroes and one far hero die: 2 alive, both still at the T3.
	g.enemies[1]._alive = false
	g.enemies[2]._alive = false
	g.enemies[4]._alive = false
	T.eq(step(g, 1), nil, "cleared: alive=2")
	T.ok(string.find(clearLine() or "", "why=dead", 1, true) ~= nil, "why=dead")
end)

T.test("base siege: alive heroes out of sight at the building keep it for the hold", function()
	local g = setup()
	T.ok(step(g, 0) ~= nil, "siege on")
	-- Vision flickers: last seen at the T3 8 s ago (over the 5 s start count), all alive.
	local seenAgo = 8
	_G.GetHeroLastSeenInfo = function(pid)
		for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
			if unit._pid == pid then
				return { { location = unit._loc, time_since_seen = seenAgo } }
			end
		end
		return nil
	end
	local siege = step(g, 3)
	T.ok(siege ~= nil, "kept while they are alive and were last seen there")
	T.eq(siege.alive, 5)
	T.eq(clearLine(), nil, "no clear line")
	-- The hold still runs out as before (10 s after the last time 3+ were counted).
	T.eq(step(g, 8), nil, "expired after the hold")
	T.eq(clearLine(), nil, "no clear line: still alive and last seen there")
	-- The record itself stays for readers with a longer age limit (#87's TP hold reads 25 s).
	seenAgo = 20
	step(g, 5)
	local states = require(GetScriptDirectory() .. "/lib/systems/utils").GameStates
	T.ok(states.baseSiege ~= nil, "record kept while they are alive and last seen there")
	-- Then they die: cleared, and the line says how old the record was.
	for i = 1, 3 do
		g.enemies[i]._alive = false
	end
	step(g, 1)
	T.eq(states.baseSiege, nil, "cleared")
	T.ok(string.find(clearLine() or "", "age=17", 1, true) ~= nil, clearLine() or "no line")
end)

T.test("base siege: cleared when every alive hero was seen away from it", function()
	local g = setup()
	T.ok(step(g, 0) ~= nil, "siege on")
	for i = 1, 3 do
		g.enemies[i]._loc = Vector(-2000 + 100 * i, -2000, 0)
	end
	T.eq(step(g, 1), nil, "cleared")
	T.ok(string.find(clearLine() or "", "why=left", 1, true) ~= nil, "why=left")
end)

T.test("base siege: two of three still at the building, all alive, keeps it", function()
	local g = setup()
	T.ok(step(g, 0) ~= nil, "siege on")
	g.enemies[1]._loc = Vector(-2000, -2000, 0)
	local siege = step(g, 1)
	T.ok(siege ~= nil, "kept (2 near, 5 alive)")
	T.eq(siege.n, 3, "the record is kept as it was")
	T.eq(clearLine(), nil)
end)

-- The sieged building (#294, game 232 t=2157-2180, game 101): on a tie of hero counts, the building nearest to the
-- heroes. Radiant's buildings, positions approximate (the game lines' rim and group-up points).
local RADIANT = {
	top3 = { x = -6510, y = -3644 },
	mid3 = { x = -4640, y = -4144 },
	bot3 = { x = -3900, y = -6100 },
	t4a = { x = -5700, y = -4900 },
	t4b = { x = -5350, y = -5300 },
	ancient = { x = -6093, y = -5595 },
}
local function radiantSetup()
	local bot = Stub.reset({ hero = "npc_dota_hero_windrunner", team = TEAM_RADIANT, time = 2164 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local function radiantBuilding(name, loc)
		local unit = building(name, loc)
		unit._team = TEAM_RADIANT
		return unit
	end
	Stub.ancients[TEAM_RADIANT] = radiantBuilding("npc_dota_goodguys_fort", RADIANT.ancient)
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Top3] = radiantBuilding("npc_dota_goodguys_tower3_top", RADIANT.top3)
	towers[Dota.Tower.Mid3] = radiantBuilding("npc_dota_goodguys_tower3_mid", RADIANT.mid3)
	towers[Dota.Tower.Bot3] = radiantBuilding("npc_dota_goodguys_tower3_bot", RADIANT.bot3)
	towers[Dota.Tower.Base1] = radiantBuilding("npc_dota_goodguys_tower4", RADIANT.t4a)
	towers[Dota.Tower.Base2] = radiantBuilding("npc_dota_goodguys_tower4", RADIANT.t4b)
	local enemies = Stub.teams[TEAM_DIRE]
	for i = 4, 5 do
		enemies[i]._loc = Vector(3000 + 300 * i, 3000, 0)
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	local states = require(GetScriptDirectory() .. "/lib/systems/utils").GameStates
	states.baseSiege, states.baseSiegeCheckAt, states.baseSiegePickKey, states.baseSiegePickLane = nil, nil, nil, nil
	states.baseSiegePickChanges, states.baseSiegePickLogAt, states.baseSiegeOtherSince = nil, nil, nil
	return { bot = bot, Defend = Defend, enemies = enemies, Dota = Dota }
end
local function pickLine()
	for i = #Stub.printed, 1, -1 do
		if string.find(Stub.printed[i], "base-siege-pick", 1, true) then
			return Stub.printed[i]
		end
	end
	return nil
end

T.test(
	"base siege: a group at the tier-4 towers is a T4 siege, not the first T3 within reach (#294, game 232)",
	function()
		local g = radiantSetup()
		-- Three heroes between the tier-4 towers and the mid T3: within 1800 of the top T3, the mid T3 and both T4s.
		for i = 1, 3 do
			g.enemies[i]._loc = Vector(-5450 + 60 * i, -4800, 0)
		end
		local siege = step(g, 0)
		T.ok(siege ~= nil, "siege on")
		T.eq(siege.n, 3)
		T.eq(siege.lane, nil, "a tier-4 tower: no lane (the top T3 came first in the list and won the tie)")
		local line = pickLine() or ""
		T.ok(string.find(line, "lane=base", 1, true) ~= nil, line)
		T.ok(string.find(line, "tied=", 1, true) ~= nil and string.find(line, "tied=1 ", 1, true) == nil, line)
	end
)

T.test(
	"base siege: a group in front of the mid T3 is mid's, also within reach of the top T3 (#294, game 101)",
	function()
		local g = radiantSetup()
		for i = 1, 3 do
			g.enemies[i]._loc = Vector(-5000 + 60 * i, -3700, 0)
		end
		local siege = step(g, 0)
		T.ok(siege ~= nil, "siege on")
		T.eq(siege.lane, g.Dota.Lane.Mid, "the mid T3")
		-- The pick line prints on a change only.
		local count = #Stub.printed
		step(g, 0.5)
		T.eq(#Stub.printed, count, "no new line while the building stays")
	end
)

T.test("base siege: more heroes at one building beat a building nearer to some of them", function()
	local g = radiantSetup()
	-- Three heroes at the top T3 (out of a T4's reach) and two on a T4 (within the top T3's 1800 as well).
	for i = 1, 3 do
		g.enemies[i]._loc = Vector(-6800 + 50 * i, -3000, 0)
	end
	for i = 4, 5 do
		g.enemies[i]._loc = Vector(-5700 + 50 * i, -4900, 0)
	end
	local siege = step(g, 0)
	T.ok(siege ~= nil, "siege on")
	T.eq(siege.n, 5)
	T.eq(siege.lane, g.Dota.Lane.Top, "the top T3")
end)

-- The sieged building holds (DefendLaneRules.SiegeKeep, #294, game 251 50:26-51:01).
T.test("base siege: the kept building stays until another one was the pick for 3 s", function()
	local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
	local keep, since = Rules.SiegeKeep(100, nil, false, nil)
	T.eq(keep, false, "nothing kept")
	keep, since = Rules.SiegeKeep(100, 3, true, 98)
	T.eq(keep, true, "the same building")
	T.eq(since, nil, "the count starts again")
	keep, since = Rules.SiegeKeep(100, 2, false, nil)
	T.eq(keep, true, "another one just became the pick")
	T.eq(since, 100)
	keep, since = Rules.SiegeKeep(102.5, 2, false, since)
	T.eq(keep, true, "2.5 s")
	T.eq(since, 100)
	keep, since = Rules.SiegeKeep(103, 2, false, since)
	T.eq(keep, false, "3 s: it moves")
	T.eq(since, nil)
	T.eq((Rules.SiegeKeep(101, 0, false, 100)), false, "nobody near the kept one any more")
end)

-- The three siege heroes at the mid T3 ("mid") or between it and the tier-4 towers ("base"), within reach of both.
local function siegeAt(g, where)
	for i = 1, 3 do
		g.enemies[i]._loc = where == "mid" and Vector(-5000 + 60 * i, -3700, 0) or Vector(-5450 + 60 * i, -4800, 0)
	end
end

T.test("base siege: heroes between the mid T3 and a tier-4 tower do not flip it (#294, game 251)", function()
	local g = radiantSetup()
	siegeAt(g, "mid")
	T.eq(step(g, 0).lane, g.Dota.Lane.Mid, "starts at the mid T3")
	-- Two seconds nearer to the tier 4, then back: mid all along, one keep line.
	siegeAt(g, "base")
	T.eq(step(g, 0.5).lane, g.Dota.Lane.Mid, "kept")
	T.eq(step(g, 1.5).lane, g.Dota.Lane.Mid, "kept")
	siegeAt(g, "mid")
	T.eq(step(g, 0.5).lane, g.Dota.Lane.Mid)
	local lines = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "base-siege-keep lane=mid over=base n=3 kept=3", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 1, "one keep line")
	-- They go to the tier 4 and stay: the siege follows after 3 s.
	siegeAt(g, "base")
	T.eq(step(g, 0.5).lane, g.Dota.Lane.Mid, "kept at first")
	T.eq(step(g, 2.5).lane, g.Dota.Lane.Mid, "2.5 s")
	T.eq(step(g, 0.5).lane, nil, "3 s: the tier 4")
end)

T.test("base siege: a fallen building is not kept (#294)", function()
	local g = radiantSetup()
	siegeAt(g, "mid")
	T.eq(step(g, 0).lane, g.Dota.Lane.Mid)
	siegeAt(g, "base")
	Stub.towers[TEAM_RADIANT][g.Dota.Tower.Mid3]._alive = false
	T.eq(step(g, 0.5).lane, nil, "the tier 4 at once")
end)
