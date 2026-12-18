-- bots/lib/systems/order_stats.lua (#486): [SHy-ORDERS] counts the orders each bot gives and the ones that repeat the
-- unit's last order. A diagnostic: the wrapped order still reaches the engine unchanged.
local T = ...

local function load(time)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = time or 600 })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local OrderStats = require(GetScriptDirectory() .. "/lib/systems/order_stats")
	return OrderStats, bot
end

-- Runs fn with print captured; returns the printed [SHy-ORDERS] lines.
local function orderLines(fn)
	local lines, realPrint = {}, print
	print = function(line)
		if type(line) == "string" and string.find(line, "[SHy-ORDERS]", 1, true) then
			lines[#lines + 1] = line
		end
	end
	local ok, err = pcall(fn)
	print = realPrint
	assert(ok, err)
	return lines
end

T.test("order_stats: same order, unit and spot within a second in a later frame", function()
	local OrderStats = load()
	local last = { kind = "move", x = 0, y = 0, at = 600, frame = 690 }
	T.eq(OrderStats.IsSame(last, { kind = "move", x = 30, y = 0, at = 600.1, frame = 690.1 }), true, "near spot")
	T.eq(OrderStats.IsSame(last, { kind = "move", x = 80, y = 0, at = 600.1, frame = 690.1 }), false, "far spot")
	T.eq(OrderStats.IsSame(last, { kind = "move", x = 0, y = 0, at = 601.5, frame = 691.5 }), false, "a second later")
	T.eq(OrderStats.IsSame(last, { kind = "move", x = 0, y = 0, at = 600, frame = 690 }), false, "same frame")
	T.eq(OrderStats.IsSame(last, { kind = "attack", x = 0, y = 0, at = 600.1, frame = 690.1 }), false, "other kind")
	T.eq(OrderStats.IsSame(nil, { kind = "move", x = 0, y = 0, at = 600, frame = 690 }), false, "first order")
	local target, other = {}, {}
	local hit = { kind = "attack", target = target, at = 600, frame = 690 }
	T.eq(OrderStats.IsSame(hit, { kind = "attack", target = target, at = 600.2, frame = 690.2 }), true, "same unit")
	T.eq(OrderStats.IsSame(hit, { kind = "attack", target = other, at = 600.2, frame = 690.2 }), false, "other unit")
end)

T.test("order_stats: counts a bot's orders and prints them every 30 seconds", function()
	local _, bot = load(600)
	local spot = Vector(1000, 2000, 0)
	local lines = orderLines(function()
		for _ = 1, 3 do
			bot:Action_MoveToLocation(spot)
			T.stub.time = T.stub.time + 1 / 30
		end
		bot:Action_MoveToLocation(Vector(3000, 2000, 0))
		bot:Action_MoveToLocation(spot)
		T.stub.time = 631
		bot:Action_ClearActions(true)
	end)
	T.eq(#lines, 1, "one line after 30 seconds")
	local line = lines[1] or ""
	T.ok(string.find(line, " lina ", 1, true), "hero name: " .. line)
	T.ok(string.find(line, " move=5 moveSame=2 ", 1, true), "five moves, two repeats: " .. line)
	T.ok(string.find(line, " frameMax=2", 1, true), "two orders in one frame: " .. line)
end)
