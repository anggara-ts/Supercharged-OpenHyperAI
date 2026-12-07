-- #294, game 122 39:42-39:55: Huskar met the mega wave ~1200 out from the top rim and fought it alone while Templar
-- Assassin, Lone Druid and the bear stood on the rim spot (`hg-spot wave=0`): only creeps within the step-down (1600)
-- of the rim were its wave. A creep of the rim's lane that fights one of our heroes up to 2000 out now widens the
-- wave (DefendLaneRules.InAllyFightBand / RimWaveRadius / InRimWave), and the rim's bots join (`why=ally-fighting`).
local T = ...
local Stub = T.stub

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

T.test("rim wave: the fight band is past the step-down and within 2000", function()
	local R = rules()
	T.eq(R.InAllyFightBand(1200), false, "inside the step-down: counted anyway")
	T.eq(R.InAllyFightBand(1600), false, "at the step-down")
	-- Game 122: Huskar ~1200 from the rim, the creeps on him ~1600-1750 out.
	T.eq(R.InAllyFightBand(1700), true, "the wave on Huskar")
	T.eq(R.InAllyFightBand(2000), true, "at the edge")
	T.eq(R.InAllyFightBand(2300), false, "too far down the lane")
	T.eq(R.InAllyFightBand(nil), false, "no distance")
end)

T.test("rim wave: the radius widens while an ally fights and holds 2s after", function()
	local R = rules()
	local radius, widened = R.RimWaveRadius(false, nil, 100)
	T.eq(radius, 1600, "no fight: the step-down")
	T.eq(widened, false)
	radius, widened = R.RimWaveRadius(true, 100, 100)
	T.eq(radius, 2000, "an ally fights the wave")
	T.eq(widened, true)
	T.eq((R.RimWaveRadius(false, 100, 101.5)), 2000, "held 1.5s after the last read (a swing gap)")
	T.eq((R.RimWaveRadius(false, 100, 102.5)), 1600, "over after 2.5s")
end)

T.test("rim wave: which creeps are the rim's wave", function()
	local R = rules()
	local inWave, widened = R.InRimWave(false, 1700, 1600)
	T.eq(inWave, false, "game 122: 1700 out, nobody fighting it -> wave=0")
	inWave, widened = R.InRimWave(false, 1700, 2000)
	T.eq(inWave, true, "game 122: 1700 out with Huskar fighting it")
	T.eq(widened, true, "counted only by the widening: why=ally-fighting")
	inWave, widened = R.InRimWave(false, 900, 2000)
	T.eq(inWave, true, "on the ramp")
	T.eq(widened, false, "on the ramp: the rim's own wave")
	T.eq((R.InRimWave(false, 2300, 2000)), false, "past the widened radius")
	T.eq((R.InRimWave(true, nil, 1600)), true, "a base creep")
end)

-- The defend Think end to end (setup as in tests/test_defend_think.lua): Radiant, mid down to the T4s, the rim where
-- the mid T3 stood.
local ANCIENT = { x = -5500, y = -5000 }
local MID_T3 = { x = -4000, y = -3500 }

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_RADIANT] = building("npc_dota_goodguys_fort", ANCIENT)
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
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
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	return { bot = bot, Defend = Defend, Dota = Dota, orders = orders, towers = towers, creeps = creeps }
end

local function think(g, seconds)
	Stub.time = Stub.time + seconds
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
end

local function printedSince(from, pattern)
	for i = from + 1, #Stub.printed do
		if string.find(Stub.printed[i], pattern) then
			return Stub.printed[i]
		end
	end
	return nil
end

T.test("rim wave: game 122, the rim's bots join an ally fighting the wave past the step-down", function()
	local g = setup()
	think(g, 3) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	-- The rim: the T3 spot, 250 toward the Ancient. The wave ~1800 out from it; Templar Assassin on the rim.
	local rim = { x = MID_T3.x - 250 / math.sqrt(2), y = MID_T3.y - 250 / math.sqrt(2) }
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	local creep = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee_upgraded",
		team = TEAM_DIRE,
		loc = Vector(rim.x + 1270, rim.y + 1270, 0),
	})
	g.creeps[#g.creeps + 1] = creep
	-- Huskar's place: an ally ~1200 out, next to the wave.
	local ally = Stub.teams[TEAM_RADIANT][2]
	ally._loc = Vector(rim.x + 1150, rim.y + 1150, 0)

	local order = think(g, 3)
	T.ok(order[1] ~= "attack", "nobody fighting it: the bot holds the rim (" .. tostring(order[1]) .. ")")

	-- The creep hits the ally: the bot walks out and hits it.
	creep.GetAttackTarget = function()
		return ally
	end
	local mark = #Stub.printed
	order = think(g, 3)
	T.eq(order[1], "attack", "joins the fight")
	T.eq(order[3], creep, "the wave creep on the ally")
	local line = printedSince(mark, "hg%-step step=hg%-wave")
	T.ok(line ~= nil and string.find(line, "why=ally%-fighting") ~= nil, "logs why=ally-fighting: " .. tostring(line))
	T.ok(line ~= nil and string.find(line, "ally=%S+ rimDist=%d+") ~= nil, "logs ally= rimDist=: " .. tostring(line))

	-- A swing gap (no attack target for a moment): the fight still counts for 2s.
	creep.GetAttackTarget = function()
		return nil
	end
	order = think(g, 1)
	T.eq(order[3], creep, "held through a swing gap")
	order = think(g, 3)
	T.ok(order[1] ~= "attack", "the fight is over: back to the rim")

	-- The ally hits the creep (the creep's own target elsewhere): the same.
	ally.GetAttackTarget = function()
		return creep
	end
	order = think(g, 3)
	T.eq(order[3], creep, "the ally hits the wave")

	-- Too far down the lane (2300 out): not the rim's wave even with the ally on it.
	creep._loc = Vector(rim.x + 1630, rim.y + 1630, 0)
	ally._loc = Vector(rim.x + 1500, rim.y + 1500, 0)
	order = think(g, 3)
	T.ok(order[1] ~= "attack", "2300 out: the bot holds the rim")
end)
