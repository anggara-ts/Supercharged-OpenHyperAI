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
