-- bots/lib/systems/order_dedupe_rules.lua (#507): when may a bot's repeated move order be left out? And the
-- measurement build's wrapper (bots/dev/order_dedupe.lua, MEASUREMENT BUILD ONLY: its tests go with it): only the
-- bot's own repeated move orders are left out, only in odd minutes, and everything else reaches the engine.
local T = ...

local MOVE_TO, MOVE_TO_DIRECTLY, ATTACKMOVE, IDLE = 2, 3, 5, 1

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 90 })
	return require(GetScriptDirectory() .. "/lib/systems/order_dedupe_rules")
end

T.test("order_dedupe_rules: same method, within 50, within 0.2 s of the last sent order", function()
	local Rules = rules()
	local last = { method = "Action_MoveToLocation", x = 0, y = 0, at = 100 }
	T.eq(Rules.Matches(last, "Action_MoveToLocation", 30, 40, 100.1), true, "50 away, 0.1 s later")
	T.eq(Rules.Matches(last, "Action_MoveToLocation", 0, 0, 100), true, "the same frame")
	T.eq(Rules.Matches(last, "Action_MoveToLocation", 31, 40, 100.1), false, "just over 50 away")
	T.eq(Rules.Matches(last, "Action_MoveToLocation", 0, 0, 100.25), false, "over 0.2 s later")
	T.eq(Rules.Matches(last, "Action_MoveToLocation", 0, 0, 99.9), false, "a clock that went back")
	T.eq(Rules.Matches(last, "Action_MoveDirectly", 0, 0, 100.1), false, "another move method")
	T.eq(Rules.Matches(last, "Action_AttackUnit", 0, 0, 100.1), false, "not a move")
	T.eq(Rules.Matches(nil, "Action_MoveToLocation", 0, 0, 100.1), false, "no last order (first, or another between)")
	T.eq(Rules.Matches(last, "Action_MoveToLocation", nil, 0, 100.1), false, "no point")
end)

T.test("order_dedupe_rules: the bot must still be carrying out that kind of order", function()
	local Rules = rules()
	T.eq(Rules.Busy("Action_MoveToLocation", MOVE_TO), true)
	T.eq(Rules.Busy("Action_MoveDirectly", MOVE_TO_DIRECTLY), true)
	T.eq(Rules.Busy("Action_AttackMove", ATTACKMOVE), true)
	T.eq(Rules.Busy("Action_MoveToLocation", IDLE), false, "idle: arrived or stopped")
	T.eq(Rules.Busy("Action_MoveToLocation", 0), false, "no action")
	T.eq(Rules.Busy("Action_MoveToLocation", 6), false, "casting: something else runs")
	T.eq(Rules.Busy("Action_AttackMove", MOVE_TO), false, "another kind of move")
	local last = { method = "Action_MoveToLocation", x = 0, y = 0, at = 100 }
	T.eq(Rules.ShouldSkip(last, "Action_MoveToLocation", 10, 0, 100.1, MOVE_TO), true)
	T.eq(Rules.ShouldSkip(last, "Action_MoveToLocation", 10, 0, 100.1, IDLE), false)
end)

T.test("order_dedupe_rules: every order method of the stub's API list is watched, three may be skipped", function()
	local Rules = rules()
	local listed = {}
	for _, method in ipairs(Rules.ORDERS) do
		listed[method] = true
		T.ok(type(CDOTA_Bot_Script[method]) == "function", method .. " is a unit method")
	end
	for method in pairs(Rules.MOVES) do
		T.ok(listed[method], method .. " is watched")
	end
	for name, fn in pairs(CDOTA_Bot_Script) do
		if
			type(fn) == "function"
			and string.find(name, "^Action[PQ_]")
			and not string.find(name, "^ActionImmediate")
		then
			T.ok(listed[name], name .. " is in ORDERS")
		end
	end
end)

-- The measurement build's wrapper. Returns the dev module, the bot and the orders that reached the "engine".
local function wrapped(time, actionType)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = time })
	local sent = {}
	for _, method in ipairs({ "Action_MoveToLocation", "Action_AttackMove", "Action_ClearActions" }) do
		CDOTA_Bot_Script[method] = function(unit, a)
			sent[#sent + 1] = { unit = unit, method = method, a = a }
		end
	end
	CDOTA_Bot_Script.ActionQueue_MoveToLocation = function(unit, a)
		sent[#sent + 1] = { unit = unit, method = "ActionQueue_MoveToLocation", a = a }
	end
	bot.GetCurrentActionType = function()
		return actionType
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local OrderDedupe = require(GetScriptDirectory() .. "/dev/order_dedupe")
	return OrderDedupe, bot, sent
end

local function frames(n)
	T.stub.time = T.stub.time + n / 30
end

-- Runs fn with print captured; returns the [SHy-ORDERDEDUP] lines.
local function dedupeLines(fn)
	local lines, realPrint = {}, print
	print = function(line)
		if type(line) == "string" and string.find(line, "[SHy-ORDERDEDUP]", 1, true) then
			lines[#lines + 1] = line
		end
	end
	local ok, err = pcall(fn)
	print = realPrint
	assert(ok, err)
	return lines
end

T.test("order_dedupe: odd minutes from 1:00 are on", function()
	local OrderDedupe = wrapped(90, MOVE_TO)
	T.eq(OrderDedupe.IsOn(-30), false, "pregame")
	T.eq(OrderDedupe.IsOn(30), false, "0:30")
	T.eq(OrderDedupe.IsOn(60), true, "1:00")
	T.eq(OrderDedupe.IsOn(119), true, "1:59")
	T.eq(OrderDedupe.IsOn(120), false, "2:00")
	T.eq(OrderDedupe.IsOn(185), true, "3:05")
end)

T.test("order_dedupe: a repeat is left out while the bot moves; the last sent order is the reference", function()
	local _, bot, sent = wrapped(90, MOVE_TO)
	local lines = dedupeLines(function()
		bot:Action_MoveToLocation(Vector(1000, 1000, 0))
		frames(1)
		bot:Action_MoveToLocation(Vector(1010, 1000, 0))
		frames(1)
		bot:Action_MoveToLocation(Vector(1040, 1000, 0))
		frames(5)
		-- 7 frames (0.23 s) after the one that was sent: sent again, though the last skip was 5 frames ago.
		bot:Action_MoveToLocation(Vector(1040, 1000, 0))
	end)
	T.eq(#sent, 2, "the first and the one after 0.2 s")
	T.eq(sent[2].a.x, 1040, "the new point")
	T.ok(string.find(lines[1] or "", "first-skip method=Action_MoveToLocation", 1, true), "first-skip line")
end)

T.test("order_dedupe: a far point, an idle bot, another order between or a queued order are all sent", function()
	local _, bot, sent = wrapped(90, MOVE_TO)
	bot:Action_MoveToLocation(Vector(1000, 1000, 0))
	frames(1)
	bot:Action_MoveToLocation(Vector(1100, 1000, 0))
	T.eq(#sent, 2, "100 away")
	frames(1)
	bot:Action_ClearActions(true)
	bot:Action_MoveToLocation(Vector(1100, 1000, 0))
	T.eq(#sent, 4, "an order between ends the chain")
	frames(1)
	bot:ActionQueue_MoveToLocation(Vector(1100, 1000, 0))
	bot:ActionQueue_MoveToLocation(Vector(1100, 1000, 0))
	T.eq(#sent, 6, "queued orders are never left out")
	frames(1)
	bot:Action_MoveToLocation(Vector(1100, 1000, 0))
	T.eq(#sent, 7, "and they end the chain too")
	frames(1)
	bot:Action_AttackMove(Vector(1100, 1000, 0))
	T.eq(#sent, 8, "another move method")
	bot.GetCurrentActionType = function()
		return IDLE
	end
	frames(1)
	bot:Action_MoveToLocation(Vector(1100, 1000, 0))
	frames(1)
	bot:Action_MoveToLocation(Vector(1100, 1000, 0))
	T.eq(#sent, 10, "an idle bot gets the order again")
end)

T.test("order_dedupe: an illusion's or a minion's orders pass and do not end the bot's chain", function()
	local _, bot, sent = wrapped(90, MOVE_TO)
	local other = T.stub.teams[TEAM_RADIANT][3]
	other.GetCurrentActionType = function()
		return MOVE_TO
	end
	bot:Action_MoveToLocation(Vector(1000, 1000, 0))
	other:Action_MoveToLocation(Vector(1000, 1000, 0))
	frames(1)
	other:Action_MoveToLocation(Vector(1000, 1000, 0))
	bot:Action_MoveToLocation(Vector(1000, 1000, 0))
	T.eq(#sent, 3, "the other unit's two moves and the bot's first")
	T.eq(sent[3].unit, other, "the bot's repeat was the one left out")
end)

T.test("order_dedupe: off in even minutes, counted as would-skip; one line per 30 s window", function()
	local _, bot, sent = wrapped(150, MOVE_TO)
	local lines = dedupeLines(function()
		bot:Action_MoveToLocation(Vector(1000, 1000, 0))
		frames(1)
		bot:Action_MoveToLocation(Vector(1000, 1000, 0))
		T.stub.time = 180
		bot:Action_MoveToLocation(Vector(3000, 1000, 0))
	end)
	T.eq(#sent, 3, "nothing left out at 2:30")
	T.eq(#lines, 1, "the 2:30-3:00 window line")
	T.ok(
		string.find(
			lines[1] or "",
			" lina team=radiant on=0 sent=2 skipped=0 wouldSkip=1 match=1 busyNo=0 orders=2",
			1,
			true
		),
		lines[1]
	)
end)
