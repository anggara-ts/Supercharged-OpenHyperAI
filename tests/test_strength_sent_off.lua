-- The strength push while the defend forecast sends bots home (#405, the decision the maintainer applied on
-- 2026-12-25): "when the defend forecast sends one bot home, the strength push goes on for the bots it keeps ... Only
-- the sent bot leaves, and the push ends by its own rules when too few are left". Until then a team pre-defend ended a
-- running window for all five (#388, live game 131).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/strength_rules")
end

-- StrengthRules.EndWhy for a lead window that is clearly ahead at the end threshold, 20s after 2+ of ours reached the
-- lane front. over: the inputs that differ; state and now: another window.
local function endWhy(R, over, state, now)
	local i = {
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0.1,
		aliveUs = 5,
		aliveThem = 5,
		ourNw = 80000,
		theirNw = 60000,
		ourLvl = 20,
		theirLvl = 18.8,
		aegis = false,
		factor = R.DEFAULTS.endFactor,
		targetAlive = true,
		enemiesAtFront = 1,
		alliesAtFront = 4,
	}
	for k, v in pairs(over or {}) do
		i[k] = v
	end
	return R.EndWhy(state or { startedAt = 100, aliveAtStart = 5, arrivedAt = 100 }, now or 120, i)
end

-- Game 246: `t=1516 radiant strength-push why=lead ... nw=33830/21470 ... lvl=12.4/9.6 ... alive=5/5 ... lane=2
-- target=badguys_tower4`, `t=1517 radiant forecast-lane lane=mid tier=1 enemies=3 ... trade=pre-defend ... pushers=4
-- sent=puck ... late=3`, `t=1518 radiant strength-end why=pre-defend ... held=3 gathered=- front=1/0 alive=5/5`.
-- Game 245: `t=1919 dire strength-push why=lead ... nw=37365/30565 ... lvl=13.2/12.2 ... alive=5/5`, `t=1921 dire
-- forecast-lane lane=top tier=1 enemies=3 ... trade=pre-defend ... sent=earthshaker`, `t=1922 dire strength-end
-- why=pre-defend ... held=3 gathered=- front=0/0 alive=5/5`.
T.test("strength sent-off: one bot sent home no longer ends a running push (games 245 and 246)", function()
	local R = rules()
	local g246 =
		{ ourNw = 33830, theirNw = 21470, ourLvl = 12.4, theirLvl = 9.6, enemiesAtFront = 0, alliesAtFront = 1 }
	g246.preDefend, g246.sentOff = true, 1
	T.eq(endWhy(R, g246, { startedAt = 1516, aliveAtStart = 5 }, 1518), nil, "game 246 t=1518: Puck sent, four go on")
	local g245 =
		{ ourNw = 37365, theirNw = 30565, ourLvl = 13.2, theirLvl = 12.2, enemiesAtFront = 0, alliesAtFront = 0 }
	g245.preDefend, g245.sentOff = true, 1
	T.eq(endWhy(R, g245, { startedAt = 1919, aliveAtStart = 5 }, 1922), nil, "game 245 t=1922: Earthshaker sent")
	T.eq(endWhy(R, { preDefend = true }), nil, "the team pre-defend alone (nobody counted as sent) ends nothing")
	T.eq(endWhy(R, { preDefend = true, sentOff = 1 }), nil, "a gathered window: four go on")
	-- The sent bot is alive: five against five is no lost fight, and real deaths still end the window.
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 5, aliveThem = 5 }), nil, "the deaths rule counts the sent bot as alive")
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 4, aliveThem = 5 }), "deaths", "one of ours dead against five")
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 3, aliveThem = 3 }), "deaths", "two of ours dead")
end)

T.test("strength sent-off: fewer than three pushers left ends the window, why=few-pushers", function()
	local R = rules()
	T.eq(R.DEFAULTS.minPushers, 3, "a choice: three pushers")
	T.eq(endWhy(R, { preDefend = true, sentOff = 2 }), nil, "two sent of five: three go on")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3 }), "few-pushers", "three sent: two left")
	-- Game 245 t=2105-2107: `forecast-lane lane=mid tier=2 enemies=4 ... sent=earthshaker`, then Death Prophet, Shadow
	-- Demon and Keeper were sent at t=2106: one pusher left.
	T.eq(endWhy(R, { preDefend = true, sentOff = 4 }), "few-pushers", "game 245 t=2107: four sent")
	local four = { preDefend = true, aliveUs = 4, aliveThem = 4, sentOff = 1 }
	T.eq(endWhy(R, four), nil, "four alive, one sent: three go on")
	four.sentOff = 2
	T.eq(endWhy(R, four), "few-pushers", "four alive, two sent: two left")
	-- The rules before it keep their reasons.
	-- Alive and not sent is not pushing (game 249 t=985: a farming bot and an absent human counted as pushers).
	T.eq(endWhy(R, { preDefend = true, sentOff = 2, pushing = 1 }), "few-pushers", "three left, one of them pushes")
	T.eq(endWhy(R, { preDefend = true, sentOff = 1, pushing = 3 }), nil, "three push: goes on")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3, pushing = 2 }), "few-pushers", "two left and both push: too few")
	T.eq(endWhy(R, { pushing = 0 }), nil, "read only while the team pre-defends")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3, defendDesire = 0.5 }), "defend", "a lane to defend is named first")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3, targetAlive = false }), "building-down", "the building fell")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3 }, nil, 140), "timeout", "the hold ran out")
	local lateEven = { startedAt = 100, aliveAtStart = 5, arrivedAt = 100, kind = "late-even" }
	T.eq(endWhy(R, { preDefend = true, sentOff = 1 }, lateEven), nil, "a late-even window goes on with four")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3 }, lateEven), "few-pushers", "and ends with two")
	T.eq(R.Cooldown("few-pushers"), 20, "the normal cooldown")
	T.eq(R.Cooldown("few-pushers", "late-even"), 60, "late-even: the retry, not the 90s of a lost fight")
end)

-- The floor stands where the old pre-defend end stood: it reads only while the team pre-defends, and there
-- StrengthRules.Decide starts no new window either. When we trade (DefendForecastRules.Plan: the trade is keep-push, up
-- to SPLIT_MAX bots go with act=split, more for SENT_MIN seconds after a trade switch) nothing ended a window before.
-- An end there would also repeat: Decide starts the next window after the cooldown and its first tick ends it.
T.test("strength sent-off: without a team pre-defend too few pushers do not end the window", function()
	local R = rules()
	T.eq(endWhy(R, { sentOff = 2 }), nil, "two split bots of five: three go on")
	T.eq(endWhy(R, { aliveUs = 4, aliveThem = 4, sentOff = 2 }), nil, "four alive, two split: goes on, as before")
	T.eq(endWhy(R, { sentOff = 3 }), nil, "three still sent after a trade switch: goes on, as before")
	local lateEven = { startedAt = 100, aliveAtStart = 5, arrivedAt = 100, kind = "late-even" }
	T.eq(endWhy(R, { sentOff = 3 }, lateEven), nil, "a late-even window too")
	T.eq(endWhy(R, { preDefend = false, sentOff = 4 }), nil, "preDefend = false reads like nil")
end)

T.test("strength sent-off: outnumbered at the front reads the pushers, not the bots sent home", function()
	local R = rules()
	local front = { enemiesAtFront = 3, alliesAtFront = 2, aliveUs = 5, aliveThem = 3 }
	T.eq(endWhy(R, front), nil, "game 098: two more of us alive than them keeps the window")
	front.sentOff = 1
	T.eq(endWhy(R, front), "outnumbered", "one of the five sent home: four pushers are not two more than three")
	T.eq(
		endWhy(R, { enemiesAtFront = 2, alliesAtFront = 3, aliveUs = 5, aliveThem = 5, sentOff = 1 }),
		nil,
		"three pushers at the front against two: goes on"
	)
end)

T.test("strength sent-off: the start gate is unchanged, no new window while the team pre-defends", function()
	local R = rules()
	local i = {
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0.1,
		aliveUs = 5,
		aliveThem = 5,
		ourNw = 80000,
		theirNw = 60000,
		ourLvl = 20,
		theirLvl = 17,
		aegis = false,
		ultsReady = 2,
		ultsTotal = 3,
	}
	T.eq((R.Decide(i)), true, "ahead with nothing to defend: a window starts")
	-- Decide does not read the sent bots: with split bots and no team pre-defend it starts a window, which is why
	-- EndWhy's floor does not end one there.
	i.sentOff = 3
	T.eq((R.Decide(i)), true, "split bots without a team pre-defend: a window starts, as before")
	i.preDefend, i.sentOff = true, 1
	local ok, why = R.Decide(i)
	T.eq(ok, false, "the team pre-defends: no new window")
	T.eq(why, "pre-defend", "strength-skip why=pre-defend, as before")
end)

-- The game side (bots/lib/systems/strength_push.lua TickTeam) on the stub API. The defend forecast's two answers are
-- set by the test (tests/test_defend_forecast.lua runs the same tick with the real forecast).
local function lines(word)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- A late-even window on the enemy Ancient, started 10s ago, nobody at the lane front yet: nothing else ends it on the
-- stub (no lead to read, Roshan dead). sentSlots: the team slots the forecast holds off the push
-- (DefendForecast.SentOff; nil: that read fails); it is read again on every tick. preDefend: DefendForecast.TeamPreDefend.
-- atFront: the team slots that stand at the mid lane front. modes: the active mode per slot, read on every tick (nil:
-- the mid push mode; "human": a human whose mode reads as a push, which must not count). Radiant's slots: bloodseeker,
-- lina, tidehunter, rubick, lion.
local function windowTick(sentSlots, preDefend, atFront, modes)
	local bot = T.stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 1518 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local F = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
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
	F.TeamPreDefend = function()
		return preDefend
	end
	F.SentOff = function()
		if sentSlots == nil then
			error("no forecast read")
		end
		local list = {}
		for _, slot in ipairs(sentSlots) do
			list[#list + 1] = GetTeamMember(slot)
		end
		return list
	end
	for _, slot in ipairs(atFront or {}) do
		GetTeamMember(slot)._loc = Vector(0, 0, 0)
	end
	for slot = 1, 5 do
		GetTeamMember(slot).GetActiveMode = function()
			local mode = modes ~= nil and modes[slot] or BOT_MODE_PUSH_TOWER_MID
			return mode == "human" and BOT_MODE_PUSH_TOWER_MID or mode
		end
	end
	IsPlayerBot = function(playerId)
		for slot = 1, 5 do
			if GetTeamMember(slot):GetPlayerID() == playerId then
				return modes == nil or modes[slot] ~= "human"
			end
		end
		return true
	end
	local state = S.State()
	state.active, state.kind, state.lane = true, "late-even", LANE_MID
	state.target, state.targetName = GetAncient(GetOpposingTeam()), "badguys_fort"
	state.startedAt, state.aliveAtStart, state.lastTargetHp, state.lastTick = 1508, 5, 1, -999
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	return S, state, bot
end
local function tickAt(S, bot, time)
	T.stub.time = time
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick at " .. time .. ": " .. tostring(err))
end

T.test("strength sent-off tick: the window goes on without the sent bots and ends with two pushers left", function()
	local sent = { 2 }
	local S, state, bot = windowTick(sent, true)
	T.eq(state.active, true, "one of five sent home: the window goes on")
	local on = lines("strength-goes-on")
	T.eq(#on, 1, "one strength-goes-on line")
	T.ok(
		string.find(on[1], "radiant strength-goes-on sent=lina pushers=4 left=4 need=3 alive=5/5 front=0/0", 1, true),
		on[1]
	)
	T.eq(#lines("strength-end"), 0, "no strength-end line")
	-- The next tick comes from a kept bot's push desire (the game's way in): it is raised to the window's floor, and
	-- the same sent bot prints no second line.
	local kept = GetTeamMember(3)
	kept._level = 20
	T.stub.time = 1521
	T.eq(S.LaneDesire(kept, LANE_MID, 0.2), S.FLOOR, "a kept bot goes on pushing")
	T.eq(state.lastTick, 1521, "that push desire ticked the team")
	T.eq(#lines("strength-push tick"), 0, "no error in the tick")
	T.eq(#lines("strength-goes-on"), 1, "once per change of the sent bots")
	-- A second bot is sent: three pushers go on.
	sent[2] = 3
	tickAt(S, bot, 1524)
	on = lines("strength-goes-on")
	T.eq(#on, 2, "a second line for the change")
	T.ok(string.find(on[2], "sent=lina,tidehunter pushers=3 left=3 need=3", 1, true), on[2])
	T.eq(state.active, true, "three pushers: the window goes on")
	-- A third: two pushers left, the window ends by its own floor.
	sent[3] = 4
	tickAt(S, bot, 1527)
	local few = lines("strength-few-pushers")
	T.eq(#few, 1, "one strength-few-pushers line")
	T.ok(string.find(few[1], "sent=lina,rubick,tidehunter pushers=2 left=2 need=3 alive=5/5", 1, true), few[1])
	T.eq(#lines("strength-end why=few-pushers kind=late-even"), 1, "the window's end line")
	T.eq(state.active, false, "the window is over")
	T.eq(#lines("strength-goes-on"), 2, "no goes-on line for the end")
	T.eq(#lines("why=pre-defend"), 0, "the old end reason is gone")
	T.eq(#lines("strength-push tick"), 0, "no error in the tick")
end)

T.test("strength sent-off tick: a sent bot at the lane front is not counted there, nor as gathered", function()
	local S, state, bot = windowTick({ 2 }, true, { 2, 3 })
	T.eq(state.arrivedAt, nil, "lina (sent) and tidehunter at the front: one pusher there, the hold clock waits")
	local on = lines("strength-goes-on")
	T.eq(#on, 1, "one strength-goes-on line")
	T.ok(string.find(on[1], "pushers=4 left=4 need=3 alive=5/5 front=1/0", 1, true), on[1])
	GetTeamMember(4)._loc = Vector(0, 0, 0)
	tickAt(S, bot, 1521)
	T.eq(state.arrivedAt, 1521, "a second pusher at the front: gathered")
	T.eq(state.active, true, "the window goes on")
	-- Without a sent bot the same two are gathered at once.
	S, state = windowTick({}, false, { 2, 3 })
	T.eq(state.arrivedAt, 1518, "nobody sent: two of ours at the front are gathered")
	T.eq(state.active, true, "the window goes on")
	T.eq(#lines("strength-goes-on"), 0, "no team pre-defend: no line")
end)

T.test("strength sent-off tick: a keep-push trade's split bots are counted out, the floor does not end it", function()
	local sent = { 2, 3 }
	local S, state, bot = windowTick(sent, false, { 2, 3 })
	T.eq(state.active, true, "two split bots of five: the window goes on, as before")
	T.eq(state.arrivedAt, nil, "both stand at the lane front and are not counted there")
	T.eq(#lines("strength-goes-on"), 0, "no team pre-defend: no strength-goes-on line")
	-- A third bot stays sent for some seconds after a trade switch: two pushers left. The floor reads only while the
	-- team pre-defends, so the window goes on here, as it did before #405.
	sent[3] = 4
	tickAt(S, bot, 1521)
	T.eq(state.active, true, "three sent without a team pre-defend: the window goes on")
	T.eq(#lines("strength-few-pushers"), 0, "no strength-few-pushers line")
	T.eq(#lines("strength-end"), 0, "no strength-end line")
	T.eq(#lines("strength-push tick"), 0, "no error in the tick")
end)

T.test("strength sent-off tick: a forecast read that fails counts nobody out", function()
	local _, state = windowTick(nil, true)
	T.eq(state.active, true, "the window goes on")
	local on = lines("strength-goes-on")
	T.eq(#on, 1, "one strength-goes-on line")
	T.ok(string.find(on[1], "sent=- pushers=5 left=5 need=3", 1, true), on[1])
end)

-- Game 249: `t=985 radiant strength-goes-on sent=lion,silencer pushers=3 need=3 alive=5/5 front=0/0`, and the forecast
-- three seconds later: `forecast-lane ... push=bot pushers=1 sent=lion,silencer`. Slardar pushed, Life Stealer farmed
-- (`forecast-act act=keep-farm`), the human Crystal Maiden was not at the lane front.
T.test("strength sent-off tick: only heroes that take part in the push count as pushers (game 249)", function()
	local _, state = windowTick({ 4, 5 }, true, nil, { BOT_MODE_FARM, BOT_MODE_PUSH_TOWER_MID, "human" })
	T.eq(state.active, false, "one of the three left pushes: the window ends")
	local few = lines("strength-few-pushers")
	T.eq(#few, 1, "one strength-few-pushers line")
	T.ok(string.find(few[1], "sent=lion,rubick pushers=1 left=3 need=3 alive=5/5 front=0/0", 1, true), few[1])
	T.eq(#lines("strength-end why=few-pushers"), 1, "the window's end line")
	-- Any lane's push mode counts: at the enemy base the bots of a mid window run the bottom push mode (game 246).
	_, state = windowTick(
		{ 4, 5 },
		true,
		nil,
		{ BOT_MODE_PUSH_TOWER_BOT, BOT_MODE_PUSH_TOWER_BOT, BOT_MODE_PUSH_TOWER_MID }
	)
	T.eq(state.active, true, "three in a push mode: the window goes on")
	-- A bot this window just raised is on its way: its mode has not switched yet. The read lasts three seconds.
	local modes = { BOT_MODE_PUSH_TOWER_MID, BOT_MODE_PUSH_TOWER_MID, BOT_MODE_FARM, nil, BOT_MODE_ATTACK }
	local S, kept, bot = windowTick({ 4 }, true, { 5 }, modes)
	T.eq(kept.active, true, "two in the push mode and one fighting at the lane front: the window goes on")
	modes[2] = BOT_MODE_RUNE
	GetTeamMember(2)._strengthPushAt = 1520
	tickAt(S, bot, 1521)
	T.eq(kept.active, true, "raised a second ago, taking a rune: still a pusher")
	tickAt(S, bot, 1524)
	T.eq(kept.active, false, "raised four seconds ago: no pusher, two are left")
	T.eq(#lines("strength-push tick"), 0, "no error in the tick")
end)

T.test("strength sent-off tick: a human counts as a pusher only at the lane front", function()
	local _, state = windowTick({ 4, 5 }, true, { 3 }, { nil, nil, "human" })
	T.eq(state.active, true, "two bots push and the human stands at the lane front: three")
	_, state = windowTick({ 4, 5 }, true, nil, { nil, nil, "human" })
	T.eq(state.active, false, "the human is elsewhere: two pushers")
end)

-- Game 249, t=2377-2411: `strength-goes-on sent=silencer,slardar` at t=2376, Lion sent too a second later, and no line
-- of the window until the forecast ended at t=2411: every bot held off the push returned before the team tick.
T.test("strength sent-off: a bot held off the push still ticks the window", function()
	local sent = { 2 }
	local S, state, bot = windowTick(sent, true)
	T.eq(state.active, true, "one sent: the window goes on")
	local F = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
	F.PushDesire = function(_, desire)
		return desire, true
	end
	sent[2], sent[3] = 3, 4
	T.stub.time = 1521
	T.eq(S.LaneDesire(bot, LANE_MID, 0.2), 0.2, "held off: its push desire is not raised")
	T.eq(state.lastTick, 1521, "but the team was ticked")
	T.eq(state.active, false, "three sent: the window ended")
	T.eq(#lines("strength-end why=few-pushers"), 1, "by the pusher floor")
	T.eq(#lines("strength-push tick"), 0, "no error in the tick")
end)

-- The push's other raise: during a Roshan first it lifts its bots' Roshan desire (StrengthPush.RoshanDesire; the
-- boost itself is tested in tests/test_strength_rules.lua). A window kept through a forecast can still decide a
-- Roshan first (TickTeam reads Roshan before the forecast), so a bot the forecast holds off is left out of that
-- raise too and keeps defending.
T.test("strength sent-off: a Roshan first does not raise a bot the forecast holds off the push", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	T.stub.time = 1800
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local F = require(GetScriptDirectory() .. "/lib/systems/defend_forecast")
	local state = S.State()
	state.lastTick, state.roshanFirstOn = 1800, true
	bot._level = 20
	bot._roshWhy = "timer"
	T.eq(S.RoshanDesire(bot, 0.3), S.ROSH_BOOST, "a Roshan first and no forecast: raised")
	T.eq(#lines("boost-skip"), 0, "no boost-skip line")
	local held = true
	F.PushDesire = function(_, desire)
		return desire, held
	end
	T.eq(S.RoshanDesire(bot, 0.3), 0.3, "held off the push by the forecast: its Roshan desire stays")
	local skip = lines("boost-skip")
	T.eq(#skip, 1, "one boost-skip line")
	T.ok(string.find(skip[1], "alchemist boost-skip why=forecast desire=0.30 rosh=timer", 1, true), skip[1])
	T.eq(S.RoshanDesire(bot, 0.3), 0.3, "still held off")
	T.eq(#lines("boost-skip"), 1, "at most one line per 10s")
	held = false
	T.eq(S.RoshanDesire(bot, 0.3), S.ROSH_BOOST, "no longer sent: raised again")
end)
