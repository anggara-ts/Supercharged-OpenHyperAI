-- #388, live game on build 38657b6 (Dire, 10:01-11:20; maintainer: "min 10-11 bex walk back and forth between t1
-- bottom and t1 mid"). Two Radiant heroes with a wave at Dire's bottom T1; Bex (mid) was sent three times at eta=3 (a
-- TP in its bag) and walked 7189, 5152 and ~6000 without a TP; each forecast ended with the tower never hit.
-- The rules (bots/lib/systems/defend_forecast_rules.lua): TpCounts, ResendLeft, BlocksResend, LaneOwnFirst; then the
-- game side (bots/lib/systems/defend_forecast.lua) against the stub API.
local T = ...
local Stub = T.stub
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")

T.test("defend forecast rules: a TP counts in the arrival time only past the defend TP's distance", function()
	T.eq(Rules.TpCounts(true, 7189), true, "Bex at t=602: the forecast tower 7189 away")
	T.eq(Rules.TpCounts(true, 4376), false, "4376 away: the defend TP rule does not TP, it walks")
	T.eq(Rules.TpCounts(true, 5239), false, "the second send's 5239: it may walk under 5000 before its TP think")
	T.eq(Rules.TpCounts(true, Rules.TP_COUNT_DIST), false, "at the limit: walks")
	T.ok(Rules.TP_COUNT_DIST > Rules.TP_SENT_DIST, "a counted TP is always one the defend TP rule casts")
	T.eq(Rules.TpCounts(false, 9000), false, "no TP ready")
	T.eq(Rules.TpCounts(nil, 9000), false)
end)

T.test("defend forecast rules: the re-send hold after a forecast the bot walked to for nothing", function()
	-- t=631: forecast-end why=gone hit=false for two heroes at the bottom T1 (full HP).
	local block = { lane = LANE_BOT, tier = 1, at = 631, enemies = 2, hp = 1.0 }
	T.eq(Rules.BlocksResend("gone", false, true), true, "sent from mid, never hit: held")
	T.eq(Rules.BlocksResend("gone", true, true), false, "the tower was hit: a real defence")
	T.eq(Rules.BlocksResend("gone", false, false), false, "the lane's own bot")
	T.eq(Rules.BlocksResend("given-up", false, true), false)
	T.eq(Rules.BlocksResend("base-threat", false, true), false)
	-- t=648: the same two heroes, the same tower: 43s left.
	T.near(Rules.ResendLeft(block, LANE_BOT, 1, 2, 1.0, false, 648), 43, 0.01)
	-- t=680: three heroes now: the threat grew.
	T.eq(Rules.ResendLeft(block, LANE_BOT, 1, 3, 1.0, false, 680), nil, "more heroes")
	T.eq(Rules.ResendLeft(block, LANE_BOT, 1, 2, 1.0, true, 650), nil, "the tower is hit in this forecast")
	T.eq(Rules.ResendLeft(block, LANE_BOT, 1, 2, 0.95, false, 650), nil, "the tower lost HP since")
	T.near(Rules.ResendLeft(block, LANE_BOT, 1, 2, 0.99, false, 650), 41, 0.01, "1% is not a hit")
	T.eq(Rules.ResendLeft(block, LANE_BOT, 1, 1, 1.0, false, 691), nil, "after 60s")
	T.eq(Rules.ResendLeft(block, LANE_BOT, 2, 2, 1.0, false, 650), nil, "another tier")
	T.eq(Rules.ResendLeft(block, LANE_MID, 1, 2, 1.0, false, 650), nil, "another lane")
	T.eq(Rules.ResendLeft(nil, LANE_BOT, 1, 2, 1.0, false, 650), nil, "no hold")
end)

T.test("defend forecast rules: the lane's own bots first in the laning minutes", function()
	local function held(over)
		local s = {
			now = 601,
			tier = 1,
			enemies = 2,
			hit = false,
			ownLane = false,
			eta = 3,
			-- t=601: Keeper 2 from the tower in seconds (~600), Huskar 13 (~3900).
			own = { { dist = 600, eta = 2 }, { dist = 3900, eta = 13 } },
		}
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return Rules.LaneOwnFirst(s)
	end
	local isHeld, index = held()
	T.eq(isHeld, true, "Bex is held back: Keeper is at the tower")
	T.eq(index, 1, "Keeper named")
	T.eq((held({ ownLane = true })), false, "the lane's own bot is never held")
	T.eq((held({ hit = true })), false, "the tower is hit: anyone")
	T.eq((held({ now = Rules.LANE_OWN_END })), false, "after 12:00")
	T.eq((held({ tier = 2 })), false, "a T2")
	T.eq((held({ enemies = 3 })), false, "three heroes")
	T.eq((held({ own = {} })), false, "the lane's bots are dead")
	T.eq((held({ own = { { dist = 3900, eta = 13 } } })), false, "far, and later than Bex")
	T.eq((held({ own = { { dist = 3900, eta = 13 } }, eta = 24 })), true, "far, but before Bex on foot")
end)

local function building(name, team, x, y)
	local unit =
		Stub.newUnit({ name = name, team = team, loc = Vector(x, y, 0), hero = false, hp = 1800, maxHp = 1800 })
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

local function setMode(unit, mode)
	unit.GetActiveMode = function()
		return mode
	end
end

-- Dire at 10:01. Stub lanes for Dire: slot 2 mid, slots 3 and 4 bottom, slots 1 and 5 top. The bot is slot 2 (Bex's
-- part). Our bottom T1 at (6200,-1600); the stub's lane front for the bottom lane is (0,-3000), past the middle (the
-- Radiant bottom T1 at (-6000,-6000) is farther from it), so two Radiant heroes there are a "wave" forecast.
local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_DIRE, slot = 2, time = 601 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local g = { bot = bot, Dota = Dota }
	g.t1 = building("npc_dota_badguys_tower1_bot", TEAM_DIRE, 6200, -1600)
	Stub.towers[TEAM_DIRE][Dota.Tower.Bot1] = g.t1
	Stub.towers[TEAM_RADIANT][Dota.Tower.Bot1] = building("npc_dota_goodguys_tower1_bot", TEAM_RADIANT, -6000, -6000)
	local dire = Stub.teams[TEAM_DIRE]
	for _, unit in ipairs(dire) do
		unit._level = 8
		local tp = Stub.newAbility("item_tpscroll", unit, false)
		tp.IsTrained = function()
			return true
		end
		tp.IsFullyCastable = function()
			return true
		end
		unit._items[15] = tp
	end
	-- The bot at mid, 6403 from the T1: a TP counts (eta 3).
	bot._loc = Vector(0, 0, 0)
	-- Keeper (slot 3) warding next to the T1, Huskar (slot 4) retreating; the top laners retreat too (not free).
	g.keeper, g.huskar = dire[3], dire[4]
	g.keeper._loc = Vector(6000, -1000, 0)
	setMode(g.keeper, Dota.BotMode.Retreat)
	g.huskar._loc = Vector(6000, 3000, 0)
	setMode(g.huskar, Dota.BotMode.Retreat)
	for _, slot in ipairs({ 1, 5 }) do
		dire[slot]._loc = Vector(-6000, 6000, 0)
		setMode(dire[slot], Dota.BotMode.Retreat)
	end
	local radiant = Stub.teams[TEAM_RADIANT]
	for i, unit in ipairs(radiant) do
		unit._level = 8
		unit._loc = i <= 2 and Vector(0, -3000, 0) or Vector(-6000, -6000, 0)
	end
	g.radiant = radiant
	g.Forecast = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
	return g
end

T.test("defend forecast (live game, build 38657b6): mid waits for the lane's own bots, then no re-send", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	-- 601: Keeper is 632 from the tower: Bex is held back, and nobody else is free.
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.1, "not sent")
	local lane = lines("forecast-lane")
	T.ok(#lane >= 1 and string.find(lane[#lane], "lane=bot tier=1 enemies=2", 1, true), tostring(lane[#lane]))
	T.ok(string.find(lane[#lane], "why=wave", 1, true), lane[#lane])
	local own = lines("juggernaut forecast-skip why=lane-own")
	T.eq(#own, 1, "one lane-own line")
	T.ok(string.find(own[1], "lane=bot tier=1", 1, true), own[1])
	T.ok(string.find(own[1], "ownDist=632", 1, true), own[1])
	-- 602: Keeper leaves for 5600 away (an 18.7s walk, later than Bex's TP): Bex goes, with its TP.
	g.keeper._loc = Vector(6000, 4000, 0)
	Stub.time = 602
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent")
	local act = lines("juggernaut forecast-act act=pre-defend")
	T.eq(#act, 1)
	T.ok(string.find(act[1], "eta=3", 1, true), act[1])
	-- The defend TP rule gets the tower as its target while the bot is over 5000 from it; not for another lane.
	local spot = F.SentTpSpot(bot, LANE_BOT)
	T.ok(spot ~= nil and spot.x == 6200 and spot.y == -1600, "the T1's spot")
	T.eq(F.SentTpSpot(bot, LANE_MID), nil, "another lane")
	bot._loc = Vector(3000, -1600, 0)
	T.eq(F.SentTpSpot(bot, LANE_BOT), nil, "3200 away: walks")
	bot._loc = Vector(0, 0, 0)
	-- 604-613: the two leave; the forecast holds 8s, then ends with the tower never hit.
	g.radiant[1]._loc, g.radiant[2]._loc = Vector(-6000, -6000, 0), Vector(-6000, -6000, 0)
	Stub.time = 604
	F.DefendDesire(bot, LANE_BOT, 0.75, "no-heroes")
	Stub.time = 613
	F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
	local ended = lines("forecast-end lane=bot tier=1 why=gone")
	T.eq(#ended, 1, "one forecast-end")
	T.ok(string.find(ended[1], "hit=false", 1, true), ended[1])
	-- 620: the same two are back: Bex is not sent again (Keeper is still away).
	g.radiant[1]._loc, g.radiant[2]._loc = Vector(0, -3000, 0), Vector(0, -3000, 0)
	Stub.time = 620
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.1, "held by the re-send hold")
	local resend = lines("juggernaut forecast-skip why=resend-cooldown")
	T.eq(#resend, 1, "one resend-cooldown line")
	T.ok(string.find(resend[1], "left=53 enemies=2 was=2", 1, true), resend[1])
	-- 622: a third hero comes: the threat grew, Bex goes again.
	g.radiant[3]._loc = Vector(0, -3000, 0)
	Stub.time = 622
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent: three heroes now")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)
