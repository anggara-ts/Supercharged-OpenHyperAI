-- bots/lib/systems/defend_forecast.lua (#388) against the stub API: game 122 from Dire's side. Radiant's five take
-- Dire's bottom T1 and stay; Dire's five push the Radiant mid T1. Dire keeps the push while it wins the race, then
-- sends its bots to the bottom T2 before the first hit.
local T = ...
local Stub = T.stub

local function building(name, team, x, y, hp, maxHp)
	local unit = Stub.newUnit({ name = name, team = team, loc = Vector(x, y, 0), hero = false, hp = hp, maxHp = maxHp })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

local function lines(word)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_DIRE, time = 850 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local g = { bot = bot, Dota = Dota }
	g.t1 = building("npc_dota_badguys_tower1_bot", TEAM_DIRE, 6200, -1600, 1800, 1800)
	g.t2 = building("npc_dota_badguys_tower2_bot", TEAM_DIRE, 6300, 400, 2500, 2500)
	Stub.towers[TEAM_DIRE][Dota.Tower.Bot1] = g.t1
	Stub.towers[TEAM_DIRE][Dota.Tower.Bot2] = g.t2
	-- Our push target: the Radiant mid T1 at half HP, then its T2.
	g.midT1 = building("npc_dota_goodguys_tower1_mid", TEAM_RADIANT, -1600, -1400, 900, 1800)
	g.midT2 = building("npc_dota_goodguys_tower2_mid", TEAM_RADIANT, -3500, -3000, 2500, 2500)
	Stub.towers[TEAM_RADIANT][Dota.Tower.Mid1] = g.midT1
	Stub.towers[TEAM_RADIANT][Dota.Tower.Mid2] = g.midT2
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		unit._level = 14
		unit._loc = Vector(-1500, -1300, 0)
		unit.GetActiveMode = function()
			return Dota.BotMode.PushTowerMid
		end
	end
	for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
		unit._level = 14
		unit._loc = Vector(6000, -1500, 0)
	end
	g.Forecast = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
	return g
end

T.test("defend forecast: keep the push while it wins the race, then pre-defend the next tower", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	-- 850: the T1 stands with their five at it (its own forecast).
	T.eq(F.DefendDesire(bot, LANE_BOT, 0, "no-heroes"), 0, "our push wins: nobody is sent")
	-- 856: the T1 fell, they stay. Our mid T1 push (900 HP, five of ours at it) still wins against the full T2.
	g.t1._alive = false
	Stub.time = 856
	T.eq(F.DefendDesire(bot, LANE_BOT, 0, "no-heroes"), 0, "keep-push")
	local lane = lines("forecast-lane")
	T.ok(#lane >= 1, "a forecast-lane line")
	T.ok(string.find(lane[#lane], "lane=bot tier=2", 1, true), "the bottom T2: " .. lane[#lane])
	T.ok(string.find(lane[#lane], "why=tower-fell", 1, true), "why=tower-fell: " .. lane[#lane])
	T.ok(string.find(lane[#lane], "trade=keep-push", 1, true), "trade=keep-push: " .. lane[#lane])
	T.eq(F.PushDesire(bot, 0.65), 0.65, "a pusher keeps its push")
	-- 858: the mid T1 fell; the next target (the full mid T2, 2500 away) is slower than their T2 take: pre-defend.
	g.midT1._alive = false
	Stub.time = 858
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent to the bottom T2")
	T.eq(bot._defendWhy, "pre-defend")
	T.eq(F.DefendDesire(bot, LANE_MID, 0.1, "no-heroes"), 0.1, "other lanes unchanged")
	-- A sent bot whose defend reason may not be lifted (here the level cut) keeps its push and gives up its slot.
	local zuus = Stub.teams[TEAM_DIRE][2]
	T.eq(F.DefendDesire(zuus, LANE_BOT, 0.1, "level"), 0.1, "the level cut is never lifted")
	T.eq(F.PushDesire(zuus, 0.65), 0.65, "no lift, no push cap")
	T.ok(#lines("forecast-skip") >= 1, "a forecast-skip line")
	T.eq(F.PushDesire(bot, 0.65), 0.3, "its push is capped")
	T.ok(#lines("forecast-act act=pre-defend") >= 1, "forecast-act lines")
	-- Before the hits it waits behind the tower.
	local spot, why = F.HoldSpot(bot, LANE_BOT, g.t2)
	T.ok(spot ~= nil, "a hold spot")
	T.eq(why, "wait")
	T.eq(F.HoldSpot(bot, LANE_MID, g.t2), nil, "not for another lane")
	-- 860: the T2's first hit: one forecast-check line, with our heroes counted there (none: they are still walking).
	g.t2._hp = 2400
	Stub.time = 860
	F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
	g.t2._hp = 2300
	Stub.time = 862
	F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
	T.ok(#lines("zuus forecast-act act=keep-push") >= 1, "zuus's slot went to another bot")
	local check = lines("forecast-check")
	T.eq(#check, 1, "once per forecast")
	T.ok(string.find(check[1], "ours=0", 1, true), check[1])
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("defend forecast: no forecast while enemies are at our base, nor for two heroes", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	for i, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
		if i <= 3 then
			unit._loc = Vector(-6000, -6000, 0)
		end
	end
	g.t1._alive = false
	Stub.time = 900
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.1)
	T.eq(#lines("forecast-lane"), 0, "two heroes near the T2 are no forecast")
	Stub.teams[TEAM_RADIANT][1]._loc = Vector(5000, 3500, 0)
	Stub.time = 902
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.1)
	T.eq(#lines("forecast-lane"), 0, "a hero at our Ancient: the base defence's job")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick: one bot answers creeps alone at our Ancient", function()
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local picked = 0
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		local mine = g.Forecast.LonePick(unit, at, { 4, 5, 3 }, "ancient-creeps")
		T.eq(type(mine), "boolean")
		if mine then
			picked = picked + 1
		end
	end
	T.eq(picked, 1, "exactly one bot")
	T.eq(#lines("lone-pick at=ancient-creeps"), 1, "one line until the pick changes")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("defender value: a hero's ready spell counts, a spell on cooldown does not", function()
	local g = setup()
	local lina = Stub.teams[TEAM_DIRE][2]
	lina._name = "npc_dota_hero_lina"
	local slave = lina:GetAbilityByName("lina_dragon_slave")
	slave.IsTrained = function()
		return true
	end
	slave.IsFullyCastable = function()
		return true
	end
	local value = g.Forecast.BotValue(lina)
	T.eq(value.clear, true)
	T.eq(value.clearSpell, "lina_dragon_slave")
	T.eq(value.disable, false, "Light Strike Array not learned")
	slave.IsFullyCastable = function()
		return false
	end
	Stub.time = Stub.time + 1
	T.eq(g.Forecast.BotValue(lina).clear, false, "on cooldown")
	T.eq(g.Forecast.BotValue(g.bot).clear, false, "juggernaut's Blade Fury not learned")
end)
