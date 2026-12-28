-- bots/lib/systems/roshan_order_rules.lua (#306, live game 314 t=2476-2501): a human's Roshan order is held to its own
-- checks and the power read, not to the bots' numbers rule. His ping went with n=4 at 4v5 (a just-respawned enemy still
-- counted as walking back), the group committed 4/4 at t=2495 and dropped `even(4v5)` in the same second.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_puck", time = 2495 })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_order_rules")
end

T.test("roshan order: the numbers reasons give way to a human's order, the pit's reasons do not", function()
	local R = rules()
	T.eq(R.OrderSkips("ping", "even(4v5)"), true, "game 314 t=2495")
	T.eq(R.OrderSkips("order", "enemies4(missing=1)"), true)
	T.eq(R.OrderSkips("commit", "enemies3(missing=0)"), true, "a take committed under the order")
	T.eq(R.OrderSkips("commit", "outnumbered"), true, "GetDesireHelper's outnumbered drop")
	T.eq(R.OrderSkips("ping", "contested(2)"), false, "enemies at the pit still stop it")
	T.eq(R.OrderSkips("ping", "pit-held(3)"), false, "their team held the pit lately")
	T.eq(R.OrderSkips("ping", "finish-unsafe(pit=1 foes=0)"), false, "the finish rules are not numbers")
	T.eq(R.OrderSkips("ping", "no-pit"), false)
	T.eq(R.OrderSkips(false, "even(4v5)"), false, "no order: the bots' own rule")
	T.eq(R.OrderSkips(nil, "even(5v5)"), false)
	T.eq(R.OrderSkips("ping", nil), false)
end)

T.test("roshan order: the order runs for the bot, or its take was committed under one", function()
	local R = rules()
	T.eq(R.OrderTake("ping", nil, nil, 2495), "ping", "an agreed ping")
	T.eq(R.OrderTake("order", nil, nil, 2495), "order", "a forced order")
	T.eq(R.OrderTake("team-call", true, 2520, 2501), "commit", "the order timed out at 2501, the commit runs to 2520")
	T.eq(R.OrderTake("team-call", true, 2520, 2520), false, "the commit ended")
	T.eq(R.OrderTake("team-call", nil, 2520, 2501), false, "a commit the bots made by themselves")
	T.eq(R.OrderTake("finishing", true, nil, 2501), false, "no commit")
end)

T.test("roshan order: one order-numbers line per bot per 10 s", function()
	local R = rules()
	local bot = GetBot()
	R.Log(bot, "even(4v5)", "desire", "ping")
	R.Log(bot, "even(4v5)", "think", "ping")
	T.stub.time = 2505
	R.Log(bot, "even(4v5)", "think", "ping")
	local lines = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "order-numbers why=even(4v5)", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 2, "t=2495 and t=2505")
end)
