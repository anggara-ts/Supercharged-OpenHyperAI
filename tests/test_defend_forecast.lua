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
		-- A TP ready: the T2 is a 27s walk, which the defend mode refuses without one (canReach, game 130).
		local tp = Stub.newAbility("item_tpscroll", unit, false)
		tp.IsTrained = function()
			return true
		end
		tp.IsFullyCastable = function()
			return true
		end
		unit._items[15] = tp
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
	T.ok(#lines("zuus forecast-act act=keep-") >= 1, "zuus's slot went to another bot")
	local check = lines("forecast-check")
	T.eq(#check, 1, "once per forecast")
	T.ok(string.find(check[1], "ours=0", 1, true), check[1])
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test(
	"defend forecast (game 130): a small swing keeps the trade; a sent bot at push desire 0 is held off it",
	function()
		local g = setup()
		local F, bot = g.Forecast, g.bot
		-- 850: their five at our bottom T1 (theirTake 6), our five at the mid T1 with 900 HP (ourTake 3): keep-push.
		F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
		T.ok(string.find(lines("forecast-lane")[1], "trade=keep-push", 1, true), lines("forecast-lane")[1])
		-- 857: our take time swings to 6.7 (radiant t=821-823: 13/15 then 15/13). Theirs is not 3s faster: kept.
		g.midT1._hp = 2000
		Stub.time = 857
		T.eq(F.DefendDesire(bot, LANE_BOT, 0, "no-heroes"), 0, "still nobody sent")
		local keep = lines("forecast-keep why=margin")
		T.eq(#keep, 1, "one forecast-keep line")
		T.ok(string.find(keep[1], "trade=keep-push", 1, true), keep[1])
		-- 859: ours 9.7, theirs 6: 3s or more, pre-defend; all five are sent.
		g.midT1._hp = 2900
		Stub.time = 859
		T.eq(F.DefendDesire(bot, LANE_BOT, 0, "no-heroes"), 0.75)
		-- Shadow Demon t=3206: a sent bot whose push desire is 0 is held off the push, so the strength floor (0.78) is
		-- not applied over it (strength_push.lua).
		local desire, heldOff = F.PushDesire(bot, 0)
		T.eq(desire, 0)
		T.eq(heldOff, true)
		-- 860: a bot in its own TP channel stays sent (min-time), and no forecast-act line drops it.
		local dropped = #lines("juggernaut forecast-act act=keep-")
		bot.IsChanneling = function()
			return true
		end
		Stub.time = 860
		-- The defend mode reads no TP ready during the channel (tower-low-or-no-tp): lifted for the channel, no skip.
		T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "tower-low-or-no-tp"), 0.75, "kept through the TP channel")
		T.eq(#lines("juggernaut forecast-skip"), 0, "no forecast-skip during its own TP")
		T.eq(#lines("juggernaut forecast-act act=keep-"), dropped, "not dropped")
		T.eq(#lines("juggernaut forecast-keep why=min-time"), 1, "one forecast-keep line")
		T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
	end
)

-- #405, the decision the maintainer applied on 2026-12-25: "when the defend forecast sends one bot home, the strength
-- push goes on for the bots it keeps ... Only the sent bot leaves". Until then one sent bot with a lift ended a running
-- strength push for all five (games 245 and 246: `strength-end why=pre-defend ... held=3 ... alive=5/5`). The same
-- game as above with a strength window on the Radiant mid T2: Juggernaut is sent to the bottom T2 and holds its lift,
-- the other four are refused by their defend mode and keep their push.
T.test("defend forecast (#405): a running strength push goes on without the bot the forecast sent home", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.t1._alive = false
	Stub.time = 856
	T.eq(F.DefendDesire(bot, LANE_BOT, 0, "no-heroes"), 0, "keep-push: nobody is sent")
	T.eq(#F.SentOff(), 0, "nobody is held off the push")
	g.midT1._alive = false
	Stub.time = 858
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "juggernaut is sent to the bottom T2")
	-- The level cut is never lifted: a refused bot keeps its push (forecast-skip) and stays a pusher.
	for slot = 2, 5 do
		F.DefendDesire(Stub.teams[TEAM_DIRE][slot], LANE_BOT, 0.1, "level")
	end
	local sent = F.SentOff()
	T.eq(#sent, 1, "one bot is held off the push")
	T.ok(sent[1] == bot, "the sent bot whose lift holds")
	T.eq((F.TeamPreDefend()), true, "the team pre-defends: the old rule ended the window here")
	-- The team tick of a running window (late-even: no lead to read on the stub), Roshan dead.
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.IsRoshanAlive = function()
		return false
	end
	Fu.GetCurrentRoshanLocation = function()
		return Vector(-2900, 2300, 0)
	end
	Fu.GetLastSeenEnemiesNearLoc = function()
		return {}
	end
	Fu.DoesTeamHaveAegis = function()
		return false
	end
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.active, state.kind, state.lane = true, "late-even", LANE_MID
	state.target, state.targetName = g.midT2, "goodguys_tower2_mid"
	state.startedAt, state.aliveAtStart, state.lastTargetHp, state.lastTick = 855, 5, 1, -999
	-- The four it keeps are in their push mode (set after the forecast read them: it only reads the window here).
	for slot = 2, 5 do
		Stub.teams[TEAM_DIRE][slot].GetActiveMode = function()
			return BOT_MODE_PUSH_TOWER_MID
		end
	end
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	T.eq(state.active, true, "the strength push goes on")
	local on = lines("strength-goes-on")
	T.eq(#on, 1, "one strength-goes-on line")
	T.ok(string.find(on[1], "dire strength-goes-on sent=juggernaut pushers=4 left=4 need=3 alive=5/5", 1, true), on[1])
	T.eq(#lines("strength-end"), 0, "no strength-end line")
	-- The window's floor (0.78) does not pull the sent bot back: its push stays capped.
	T.eq(S.LaneDesire(bot, LANE_MID, 0.2), 0.2, "the sent bot is not raised to the floor")
	T.eq(S.LaneDesire(bot, LANE_MID, 0.65), 0.3, "and its push is capped")
	T.eq(#lines("strength-push tick"), 0, "no strength push error")
end)

-- Maintainer after game 131: "when both team have same number of heroes alive and available to defend, then try to
-- defend." The bottom T2 under 25% with their five at it: our five can TP in (eta 3), so it is contested, not given up.
-- Live game 137: a tower is given up only to a hero push (their heroes within Rules.GIVE_UP_RADIUS of it), under 25% only
-- while our Glyph is not ready (glyph: true keeps it ready, so the T2 is not given up at 20%).
local AT_T2 = Vector(6100, -700, 0)
local function contestSetup(glyph)
	local g = setup()
	local F, bot = g.Forecast, g.bot
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.t1._alive = false
	Stub.time = 856
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	-- Their five come up to the T2 (1118 from it) and our Glyph is spent.
	for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
		unit._loc = AT_T2
	end
	Stub.glyphCooldown = glyph and 0 or 300
	g.t2._hp = 500
	Stub.time = 858
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	return g, F, bot
end
local function setTp(ready)
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		unit._items[15].IsFullyCastable = function()
			return ready
		end
	end
end

T.test("defend forecast (game 131 fix): a given-up tower is contested when we are as many as they are", function()
	local g, F, bot = contestSetup()
	local on = lines("contest-on")
	T.eq(#on, 1, "one contest-on line")
	T.ok(string.find(on[1], "lane=bot tier=2 hp=0.20 ours=5 theirs=5", 1, true), on[1])
	T.eq(#lines("forecast-end"), 0, "the forecast is not given up")
	T.eq(F.Contested(LANE_BOT, 2), true, "the defend mode lifts the HP cut")
	T.eq(F.Contested(LANE_BOT, 1), false, "another tier")
	T.eq(F.Contested(LANE_MID, 2), false, "another lane")
	T.eq(F.ContestCounted(bot, LANE_BOT), true, "a counted bot TPs in without the lone-TP hold")
	T.eq(F.GivenUpTower(g.t2), false, "a contested tower keeps its save Glyph")
	-- 860: our TPs are gone and the walk is 26s: one of ours or none can come. The contest drops at once (alone) and
	-- the tower is given up: its forecast ends, and it gets no save Glyph.
	setTp(false)
	Stub.time = 860
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	local off = lines("contest-off")
	T.eq(#off, 1, "one contest-off line")
	T.ok(string.find(off[1], "why=alone", 1, true), off[1])
	T.eq(#lines("forecast-end lane=bot tier=2 why=given-up"), 1, "given up")
	T.eq(F.Contested(LANE_BOT, 2), false)
	T.eq(F.GivenUpTower(g.t2), true, "given up: no save Glyph")
	-- 862: the TPs are back, but no new contest for CONTEST_RETRY seconds.
	setTp(true)
	Stub.time = 862
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	T.eq(#lines("contest-on"), 1, "no new contest within the wait")
	T.eq(F.GivenUpTower(g.t2), true)
	-- 871: after the wait the tower gets a forecast again and is contested.
	Stub.time = 871
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	T.eq(#lines("contest-on"), 2, "contested again")
	T.eq(F.Contested(LANE_BOT, 2), true)
	-- 872-878: their five leave (seen far away); once the 5s peak has no hero, the contest ends: held.
	for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-6000, -6000, 0)
	end
	Stub.time = 872
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	T.eq(#lines("contest-end"), 0, "their heroes were near within the last 5s")
	Stub.time = 878
	F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
	local ended = lines("contest-end")
	T.eq(#ended, 1, "one contest-end line")
	T.ok(string.find(ended[1], "result=held", 1, true), ended[1])
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test(
	"defend forecast (game 131 fix): the 10% floor drops a contest; a contested tower that falls is logged",
	function()
		local g, F, bot = contestSetup()
		T.eq(#lines("contest-on"), 1)
		-- 860: under 10% HP (the floor, decided by the maintainer in live game 131): given up again.
		g.t2._hp = 200
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		local off = lines("contest-off")
		T.eq(#off, 1)
		T.ok(string.find(off[1], "why=hp", 1, true), off[1])
		T.eq(F.GivenUpTower(g.t2), true)
		-- A fresh game: contested, then the tower falls.
		g, F, bot = contestSetup()
		g.t2._alive = false
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		local ended = lines("contest-end")
		T.eq(#ended, 1)
		T.ok(string.find(ended[1], "result=fell", 1, true), ended[1])
		T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
	end
)

T.test(
	"defend forecast (game 132 fix, live game 137): a given-up tower is held while their heroes are in the fog at it",
	function()
		-- Game 132: radiant mid T2, t=2301 given up, t=2304 a new forecast sent three bots with no contest: the heroes had
		-- dropped out of the given-up read (5s) while the forecast still counted them. Live game 137: once no hero has been
		-- at it for Rules.GIVE_UP_HOLD seconds (creeps alone), it is defended again (given-up-release why=creeps-only).
		local g, F, bot = contestSetup()
		setTp(false)
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		T.eq(#lines("forecast-end lane=bot tier=2 why=given-up"), 1, "given up")
		local gaveUp = lines("given-up-on lane=bot tier=2")
		T.eq(#gaveUp, 1, "one given-up line")
		T.ok(string.find(gaveUp[1], "hp=0.20 heroes=5 heroAge=0 glyph=false floor=0.25", 1, true), gaveUp[1])
		-- Their five walk into the fog at the T2: last seen there, the age growing.
		for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
			unit._loc = Vector(-6000, -6000, 0)
			unit._seenLoc = AT_T2
		end
		local laneLines, sentLines = #lines("forecast-lane"), #lines("forecast-act act=pre-defend")
		for _, at in ipairs({ 862, 866, 870 }) do
			Stub.time = at
			for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
				unit._seenAge = at - 860
			end
			F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
			T.eq(F.GivenUpTower(g.t2), true, "still given up at " .. at)
			T.eq(F.TowerLow(g.t2), true, "the defend mode still refuses it at " .. at)
		end
		T.eq(#lines("forecast-lane"), laneLines, "no new forecast for the given-up tower")
		T.eq(#lines("forecast-act act=pre-defend"), sentLines, "nobody sent")
		T.eq(#lines("given-up-release"), 0, "no release within the window")
		-- 871: nobody at it for over 10s (the creeps alone hit it): defended again.
		Stub.time = 871
		for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
			unit._seenAge = 11
		end
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		local released = lines("given-up-release lane=bot tier=2")
		T.eq(#released, 1, "one given-up-release line")
		T.ok(
			string.find(released[1], "heroes=0 heroAge=- glyph=false floor=0.25 why=creeps-only", 1, true),
			released[1]
		)
		T.eq(F.GivenUpTower(g.t2), false)
		T.eq(F.TowerLow(g.t2), false, "creeps alone: the defend mode defends it")
		T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
	end
)

T.test(
	"defend forecast (live game 137): the Glyph lowers the give-up to 10%; creeps alone never give a tower up",
	function()
		-- Hero push at 20% with our Glyph ready: defended (no given-up, no contest needed).
		local g, F, bot = contestSetup(true)
		T.eq(#lines("given-up-on lane="), 0, "not given up at 20% with the Glyph ready")
		T.eq(#lines("forecast-end"), 0)
		T.eq(#lines("contest-on"), 0, "no contest: it was never given up")
		T.eq(F.GivenUpTower(g.t2), false)
		T.eq(F.TowerLow(g.t2), false)
		-- 860: under 10% with their heroes there: given up although the Glyph is ready.
		g.t2._hp = 200
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		local gaveUp = lines("given-up-on lane=bot tier=2")
		T.eq(#gaveUp, 1, "one given-up line")
		T.ok(string.find(gaveUp[1], "hp=0.08 heroes=5 heroAge=0 glyph=true floor=0.10", 1, true), gaveUp[1])
		T.eq(F.GivenUpTower(g.t2), true)
		T.eq(F.TowerLow(g.t2), true)
		-- A fresh game, Glyph spent: given up at 20% against their five (858), then they leave (seen far away) and the
		-- creeps alone take it to 4%: defended.
		g, F, bot = contestSetup()
		for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
			unit._loc = Vector(-6000, -6000, 0)
		end
		g.t2._hp = 100
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		T.eq(F.TowerLow(g.t2), false, "creeps alone at 4%: defended")
		T.eq(F.GivenUpTower(g.t2), false)
		local released = lines("given-up-release lane=bot tier=2")
		T.eq(#released, 1, "one given-up-release line")
		T.ok(
			string.find(released[1], "hp=0.04 heroes=0 heroAge=- glyph=false floor=0.25 why=creeps-only", 1, true),
			released[1]
		)
		-- A fresh game, hero push at 20% with the Glyph ready; the save Glyph is cast (859: the 7s between uses, cd=5):
		-- still not given up (the Glyph's own cast must not flip the floor back to 25%).
		g, F, bot = contestSetup(true)
		Stub.glyphCooldown = 5
		Stub.time = 859
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		T.eq(#lines("given-up-on lane="), 0, "not given up during the Glyph's 7s")
		T.eq(F.TowerLow(g.t2), false)
		-- 860: no charge left (the refill time): the 25% floor, given up.
		Stub.glyphCooldown = 300
		Stub.time = 860
		F.DefendDesire(bot, LANE_BOT, 0.1, "lane")
		local gaveUp2 = lines("given-up-on lane=bot tier=2")
		T.eq(#gaveUp2, 1, "given up once the Glyph is spent")
		T.ok(string.find(gaveUp2[1], "hp=0.20 heroes=5 heroAge=0 glyph=false floor=0.25", 1, true), gaveUp2[1])
		T.eq(F.TowerLow(g.t2), true)
		T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
	end
)

T.test("defend forecast (game 132 fix): a sent bot still far after 10s prints forecast-absent once", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.t1._alive = false
	Stub.time = 856
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.midT1._alive = false
	Stub.time = 858
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent with a TP ready")
	-- 869: still at the mid T1 in its push mode, 8000 away, TP still ready.
	Stub.time = 869
	F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
	local absent = lines("juggernaut forecast-absent")
	T.eq(#absent, 1, "one line")
	T.ok(string.find(absent[1], "why=mode", 1, true), absent[1])
	T.ok(string.find(absent[1], "tp=true/true", 1, true), absent[1])
	Stub.time = 871
	F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
	T.eq(#lines("juggernaut forecast-absent"), 1, "once per send")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("defend forecast (game 251): it ends when its heroes die, not when the 8 s hold runs out", function()
	local g = setup()
	local F, bot = g.Forecast, g.bot
	g.t1._alive, g.midT1._alive = false, false
	Stub.time = 858
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent to the bottom T2")
	-- Their five die there. The next read has nobody, inside the hold.
	for _, unit in ipairs(Stub.teams[TEAM_RADIANT]) do
		unit._alive = false
	end
	Stub.time = 860
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.1, "nobody to defend against")
	T.eq(#lines("forecast-end lane=bot tier=2 why=dead"), 1, "the end line names it")
	T.eq(F.PushDesire(bot, 0.65), 0.65, "its push is free again")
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

T.test("lone pick (game 130): a bot fighting far away is not picked while another can come; the pick stays", function()
	-- Radiant t=2377-2404: the pick changed eight times between bots in attack mode 20-65s away; none came.
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	for i, unit in ipairs(units) do
		unit._items[15] = nil
		unit._loc = Vector(at.x - 3000 * i, at.y, 0)
	end
	units[1]._loc = Vector(at.x - 1000, at.y, 0)
	units[1].GetActiveMode = function()
		return g.Dota.BotMode.Attack
	end
	local function picked()
		local who = nil
		for _, unit in ipairs(units) do
			if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps") then
				who = unit
			end
		end
		return who
	end
	T.eq(picked(), units[2], "the nearest is in a fight: the next one (20s) comes")
	local pickedAt = Stub.time
	-- unit 3 comes within 5s of unit 2 (16.7s against 20s): unit 2 stays picked (its minimum time, game 132 fix).
	units[3]._loc = Vector(at.x - 5000, at.y, 0)
	Stub.time = Stub.time + 1
	T.eq(picked(), units[2], "kept")
	T.ok(#lines("pick=min-time") >= 1, "pick=min-time")
	-- unit 3 is now 6.7s away, more than 5s faster: unit 2 stays until its minimum time is over, read each second.
	units[3]._loc = Vector(at.x - 2000, at.y, 0)
	while Stub.time + 1 < pickedAt + 8 do
		Stub.time = Stub.time + 1
		T.eq(picked(), units[2], "min-time at " .. tostring(Stub.time - pickedAt))
	end
	Stub.time = pickedAt + 8
	T.eq(picked(), units[3], "after the minimum time the 13s faster bot goes")
	-- A previous pick read over LONE_STALE (8s, game 212) ago is none: unit 2 nearer again (5s against 6.7s, which
	-- would keep unit 3), but unit 3 was read 9s ago, so the best goes.
	local R = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")
	units[2]._loc = Vector(at.x - 1500, at.y, 0)
	Stub.time = Stub.time + R.LONE_STALE + 1
	T.eq(picked(), units[2], "a stale pick is not kept")
	-- Every bot in a fight: the nearest is picked anyway.
	for _, unit in ipairs(units) do
		unit.GetActiveMode = function()
			return g.Dota.BotMode.Attack
		end
	end
	Stub.time = Stub.time + 1
	T.ok(picked() ~= nil, "every bot in a fight: one is picked anyway")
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

T.test(
	"defend forecast (game 212 fix): a hold-only bot waits 1200+ back; the commit gate lets a sent bot through",
	function()
		local g = setup()
		local F, bot = g.Forecast, g.bot
		-- Three of ours too hurt to go (under Rules.MIN_HP): two of ours against their five, a hold-only send.
		local units = Stub.teams[TEAM_DIRE]
		for i = 3, 5 do
			units[i]._hp = 100
		end
		F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
		g.t1._alive = false
		g.midT1._alive = false
		Stub.time = 856
		F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes")
		local acts = lines("forecast-act act=pre-defend")
		T.ok(#acts >= 1, "a pre-defend send")
		local holder = nil
		for _, unit in ipairs(units) do
			local spot, why = F.HoldSpot(unit, LANE_BOT, g.t2)
			if spot ~= nil then
				holder = unit
				T.eq(why, "hold-only", "the group 1900 from the tower: about to arrive")
				T.ok(
					GetUnitToLocationDistance(g.t2, spot) >= 1200,
					"out of reach: " .. tostring(GetUnitToLocationDistance(g.t2, spot))
				)
			end
		end
		T.ok(holder ~= nil, "a sent bot has a hold spot")
		T.ok(#lines("forecast-hold-spot why=hold-only") >= 1, "a forecast-hold-spot line")
		-- The commit gate: Valve's pick of another lane does not zero the forecast lane of the sent bot.
		T.eq(F.SentGatePass(holder, LANE_BOT, "committed-other", nil), true)
		T.eq(F.SentGatePass(holder, LANE_MID, "committed-other", nil), false, "another lane")
		T.eq(F.SentGatePass(holder, LANE_BOT, "other-lane", LANE_BOT), false, "a base assignment")
		T.ok(#lines("forecast-gate-pass") >= 1, "a forecast-gate-pass line")
		-- The lone TP spot: none without a pick.
		T.eq(F.LoneTpSpot(holder), nil)
		T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
	end
)

T.test("lone pick (game 212 fix): a counted TP is ordered, and one left unused stops counting", function()
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	-- Every bot far from the Ancient with a TP ready (setup): the pick's arrival time counts the TP.
	for i, unit in ipairs(units) do
		unit._loc = Vector(at.x - 7000 - 500 * i, at.y, 0)
	end
	local function picked()
		local who = nil
		for _, unit in ipairs(units) do
			if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "ancient-creeps") then
				who = unit
			end
		end
		return who
	end
	local who = picked()
	T.ok(who ~= nil, "a pick")
	T.ok(#lines("via=tp") >= 1, "the TP counted: " .. tostring(lines("lone-pick")[1]))
	T.ok(g.Forecast.LoneTpSpot(who) ~= nil, "the defend TP rule gets the spot")
	-- 4s on, the TP still ready and not channelled: the walk counts from then on.
	Stub.time = Stub.time + 4
	picked()
	T.eq(#lines("lone-tp-unused"), 1, "one lone-tp-unused line")
	T.eq(g.Forecast.LoneTpSpot(who), nil, "no TP spot after it went unused")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (game 276 fix): nobody in a live Roshan call is named; three lanes at one spot print once", function()
	-- Radiant t=2914: all five in the Roshan call (desire 0.96), Techies named via=tp for creeps at our T4 by the lanes
	-- down to it; he never came. The pick moved to Wisp when his call dropped at t=2920, printed three times.
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	for i, unit in ipairs(units) do
		unit._loc = Vector(at.x - 7000 - 500 * i, at.y, 0)
		unit.GetActiveMode = function()
			return g.Dota.BotMode.Roshan
		end
		unit._roshDesireNow, unit._roshDesireAt = 0.96, Stub.time
	end
	local assignment = { active = true, assign = {} }
	local function picked()
		local who = nil
		for _, rimKey in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
			for _, unit in ipairs(units) do
				if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps", assignment, rimKey) then
					who = unit
				end
			end
		end
		return who
	end
	T.eq(picked(), nil, "every bot in the call: nobody")
	local none = lines("pick=none")
	T.eq(#none, 1, "one line for the three lanes: " .. table.concat(none, " / "))
	T.ok(string.find(none[1], "objective=5", 1, true), none[1])
	-- Unit 2's call drops: it is named, one line for the three lanes.
	Stub.time = Stub.time + 1
	for _, unit in ipairs(units) do
		unit._roshDesireAt = Stub.time
	end
	units[2]._roshDesireNow = 0
	units[2].GetActiveMode = function()
		return g.Dota.BotMode.Ward
	end
	T.eq(picked(), units[2], "the bot out of the call")
	local pickLines = lines("pick=nearest")
	T.eq(#pickLines, 1, "one line: " .. table.concat(pickLines, " / "))
	T.ok(string.find(pickLines[1], "objective=4", 1, true), pickLines[1])
	-- Its lone-keep for the three lanes (one spot): one line.
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		T.eq(g.Forecast.LoneKeep(units[2], lane, 0.85, 7123), "hg-lone")
	end
	T.eq(#lines("lone-keep"), 1, "one lone-keep line for one spot")
	-- An old call (read over 1 s ago) commits nobody.
	Stub.time = Stub.time + 1
	units[2]._roshDesireNow = 0.96
	units[2]._roshDesireAt = Stub.time - 5
	T.eq(picked(), units[2], "a stale Roshan desire is no call")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (game 276 fix): a bot at the Tormentor is named only when nobody else comes within 20 s", function()
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	local tormentorMode = BOT_MODE_ASSEMBLE_WITH_HUMANS or 15
	for i, unit in ipairs(units) do
		unit._items[15] = nil
		unit._loc = Vector(at.x - 9000 - 100 * i, at.y, 0)
	end
	units[1]._loc = Vector(at.x - 1000, at.y, 0)
	units[1].GetActiveMode = function()
		return tormentorMode
	end
	units[2]._loc = Vector(at.x - 4000, at.y, 0)
	local function picked()
		local who = nil
		for _, unit in ipairs(units) do
			if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps") then
				who = unit
			end
		end
		return who
	end
	T.eq(picked(), units[2], "another bot comes within 20 s")
	T.ok(string.find(lines("lone-pick")[1], "objective=1", 1, true), lines("lone-pick")[1])
	-- Unit 2 far too: the bot at the Tormentor is the one who can come.
	units[2]._loc = Vector(at.x - 9000, at.y, 0)
	Stub.time = Stub.time + 20
	T.eq(picked(), units[1], "nobody else within 20 s")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (game 283 fix): a bot that yields to its retreat is not named", function()
	-- Radiant t=3492-3497: Techies and Magnus each ended outnumbered (then=retreat) and the spot's pick swapped between
	-- them; LoneKeep gives a yielding bot no keep, so neither could come.
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	for i, unit in ipairs(units) do
		unit._items[15] = nil
		unit._loc = Vector(at.x - 9000 - 100 * i, at.y, 0)
	end
	units[1]._loc = Vector(at.x - 1000, at.y, 0)
	units[2]._loc = Vector(at.x - 3000, at.y, 0)
	units[1]._loneYield = { lane = LANE_MID, untilAt = Stub.time + 5, logAt = -999 }
	local function picked()
		local who = nil
		for _, unit in ipairs(units) do
			if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps") then
				who = unit
			end
		end
		return who
	end
	T.eq(picked(), units[2], "the nearest bot yields: the next one is named")
	T.ok(string.find(lines("lone-pick")[1], "yield=1", 1, true), lines("lone-pick")[1])
	-- The yield over and the last pick stale (over LONE_STALE): the nearest is named again.
	local R = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")
	Stub.time = Stub.time + R.LONE_STALE + 1
	T.eq(picked(), units[1], "after the yield")
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (game 276 fix): a pick whose TP went unused is read again at once, once per 20 s", function()
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	for i, unit in ipairs(units) do
		unit._loc = Vector(at.x - 7000 - 500 * i, at.y, 0)
	end
	local function picked()
		local who = nil
		for _, unit in ipairs(units) do
			if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "ancient-creeps") then
				who = unit
			end
		end
		return who
	end
	local first = picked()
	T.ok(first ~= nil, "a pick")
	-- 4 s on, its TP still unused: another bot with a TP is named in the same read (no 8 s hold for it).
	Stub.time = Stub.time + 4
	local second = picked()
	T.ok(second ~= nil and second ~= first, "re-picked at once")
	T.eq(#lines("repick=yes"), 1, "lone-tp-unused ... repick=yes")
	T.eq(#lines("repick=tp-unused"), 1, "the new lone-pick line says why")
	T.ok(g.Forecast.LoneTpSpot(second) ~= nil, "the new pick's TP goes to the defend TP rule")
	-- Its TP unused too, 3 s later, and more reads at 3 s steps: no second re-pick inside 20 s.
	for _ = 1, 5 do
		Stub.time = Stub.time + 3
		picked()
	end
	T.eq(#lines("repick=yes"), 1, "one re-pick per spot in 20 s")
	T.ok(#lines("repick=wait") >= 1, "a later unused TP waits: " .. tostring(lines("lone-tp-unused")[2]))
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (night 12-23 fix): the rim's own bot, else a free one; never one held on another rim", function()
	-- Game 242 (radiant): the pick named Primal Beast while the base assignment held the rim's creeps with Bloodseeker
	-- (t=1626) and while it held him on the top rim (t=2266-2273); the assignment zeroed his read each time.
	local g = setup()
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local units = Stub.teams[TEAM_DIRE]
	-- All beyond 2500 of the spot (nobody there yet), nearest first.
	for i, unit in ipairs(units) do
		unit._items[15] = nil
		unit._loc = Vector(at.x - 3000 - 1000 * i, at.y, 0)
	end
	local assign = {}
	local assignment = { active = true, assign = assign }
	local function picked(rimKey)
		local who, kind = nil, nil
		for _, unit in ipairs(units) do
			local mine, pool = g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps", assignment, rimKey)
			kind = pool
			if mine then
				T.eq(who, nil, "one bot")
				who = unit
			end
		end
		return who, kind
	end
	-- Unit 4 holds this rim: it is named, not the nearer units 1-3.
	assign[units[4]:GetPlayerID()] = LANE_BOT
	local who, kind = picked(LANE_BOT)
	T.eq(who, units[4], "the rim's own bot")
	T.eq(kind, "rim")
	T.eq(#lines("pick=rim"), 1, "a pick=rim line")
	-- Units 1-2 on the top rim, unit 4 freed: the nearest free bot (unit 3) comes, and keeps its desire (hg-lone).
	Stub.time = Stub.time + 1
	assign[units[4]:GetPlayerID()] = nil
	assign[units[1]:GetPlayerID()] = LANE_TOP
	assign[units[2]:GetPlayerID()] = LANE_TOP
	who, kind = picked(LANE_BOT)
	T.eq(who, units[3], "the nearest free bot")
	T.eq(kind, "free")
	local pickLines = lines("lone-pick")
	T.ok(
		string.find(pickLines[#pickLines], "pool=free assigned=2 sent=0 hurt=0 there=0", 1, true),
		pickLines[#pickLines]
	)
	T.eq(g.Forecast.LoneKeep(units[3], LANE_BOT, 0.85, 3000), "hg-lone")
	T.eq(#lines("lone-keep lane=bot desire=0.85"), 1, "a lone-keep line")
	-- The assignment takes it within the second (both read once a second): no longer its pick.
	assign[units[3]:GetPlayerID()] = LANE_MID
	T.eq((g.Forecast.LonePick(units[3], at, { 1, 2, 3, 4, 5 }, "hg-creeps", assignment, LANE_BOT)), false)
	-- Every bot on another rim but unit 5, which is hurt: nobody, one pick=none line.
	Stub.time = Stub.time + 1
	for _, unit in ipairs(units) do
		assign[unit:GetPlayerID()] = LANE_TOP
	end
	assign[units[5]:GetPlayerID()] = nil
	units[5]._hp = 100
	T.eq((picked(LANE_BOT)), nil, "nobody may be named")
	Stub.time = Stub.time + 1
	picked(LANE_BOT)
	local none = lines("pick=none")
	T.eq(#none, 1, "once per change")
	T.ok(string.find(none[1], "pool=free assigned=4 sent=0 hurt=1 there=0", 1, true), none[1])
	-- Without an assignment (the old calls) every bot may be named.
	Stub.time = Stub.time + 1
	local free = nil
	for _, unit in ipairs(units) do
		if g.Forecast.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps") then
			free = unit
		end
	end
	T.eq(free, units[1], "the nearest")
	-- Every bot free again, unit 5 alone at the spot: only it may be named (the others' read has an ally there and
	-- never takes the pick), however far ahead the listed positions are.
	Stub.time = Stub.time + 1
	for _, unit in ipairs(units) do
		assign[unit:GetPlayerID()] = nil
	end
	units[5]._hp = 1000
	units[5]._loc = Vector(at.x - 1000, at.y, 0)
	who, kind = picked(LANE_BOT)
	T.eq(who, units[5], "the bot at the spot")
	T.eq(kind, "free")
	pickLines = lines("lone-pick")
	T.ok(string.find(pickLines[#pickLines], "there=4", 1, true), pickLines[#pickLines])
	-- A second ally at the spot: nobody is named.
	Stub.time = Stub.time + 1
	units[4]._loc = Vector(at.x - 1500, at.y, 0)
	T.eq((picked(LANE_BOT)), nil, "two at the spot")
	none = lines("pick=none")
	T.ok(string.find(none[#none], "there=5", 1, true), none[#none])
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)

T.test("lone pick (night 12-23 fix): a bot the forecast sent to a T2 is not named", function()
	-- Game 242 t=1984: Primal Beast was named for the bottom high ground while the forecast held him on the top T2.
	local g = setup()
	local F, bot = g.Forecast, g.bot
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.t1._alive = false
	Stub.time = 856
	F.DefendDesire(bot, LANE_BOT, 0, "no-heroes")
	g.midT1._alive = false
	Stub.time = 858
	T.eq(F.DefendDesire(bot, LANE_BOT, 0.1, "no-heroes"), 0.75, "sent to the bottom T2")
	T.eq(F.SentLane(bot), LANE_BOT)
	local at = Stub.ancients[TEAM_DIRE]:GetLocation()
	local assignment = { active = true, assign = {} }
	local sent = 0
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		if F.SentLane(unit) ~= nil then
			sent = sent + 1
		end
	end
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		local mine = F.LonePick(unit, at, { 1, 2, 3, 4, 5 }, "hg-creeps", assignment, LANE_MID)
		if F.SentLane(unit) ~= nil then
			T.eq(mine, false, "a sent bot is not named")
		end
	end
	local line = lines("lone-pick")[1]
	T.ok(line ~= nil and string.find(line, "sent=" .. sent, 1, true) ~= nil, tostring(line))
	T.eq(#lines("[SHy-ERROR]"), 0, "no script error")
end)
