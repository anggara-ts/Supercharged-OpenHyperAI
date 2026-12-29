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

-- Q19 (maintainer, 2026-12-29): "a roshan ping indicates human invitation or response to invitation. but human may or
-- may not come to roshan, the bots can still continue to roshan when the gather timed out and 4 of them can finish
-- roshan". Live game 314: his ping's order ran out at t=2501 (25 s after t=2476) while the bots still gathered.
T.test("roshan order: a timed-out order carries the take only when the bots fit Roshan by themselves", function()
	local R = rules()
	local function p(over)
		local s = { timedOut = true, ago = 3, danger = false, powerOk = true }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	local function tc(s)
		local go, why = R.TimeoutCarries(s)
		return tostring(go) .. " " .. tostring(why)
	end
	T.eq(tc(p()), "true fit", "ran out, the four bots fit and have the damage")
	T.eq(tc(p({ timedOut = false })), "false not-timeout", "cancelled, replaced or refused")
	T.eq(tc(nil), "false not-timeout")
	T.eq(tc(p({ powerOk = false, powerWhy = "no-fit" })), "false no-fit", "game 276's four")
	T.eq(tc(p({ powerOk = false, powerWhy = "dps" })), "false dps", "too little damage")
	T.eq(tc({ timedOut = true, ago = 3 }), "false no-fit", "nothing read")
	T.eq(tc(p({ blocked = "danger" })), "false danger", "his X-ping runs")
	T.eq(tc(p({ blocked = "other-order" })), "false other-order", "he gave another order (a push, a defend)")
	T.eq(tc(p({ ago = R.CARRY_SECONDS })), "true fit", "the last second")
	T.eq(tc(p({ ago = R.CARRY_SECONDS + 1 })), "false stale", "past the gather's cap")
	T.eq(tc(p({ ago = -1 })), "false stale")
	-- A carried take is held past the numbers rule only: the pit's reasons still stop it.
	T.eq(R.OrderSkips("carry", "even(4v5)"), true, "game 314 t=2495")
	T.eq(R.OrderSkips("carry", "outnumbered"), true)
	T.eq(R.OrderSkips("carry", "contested(2)"), false, "enemies at the pit")
	T.eq(R.OrderSkips("carry", "pit-held(3)"), false, "their team held the pit lately")
	T.eq(R.OrderSkips("carry", "finish-unsafe(pit=1 foes=0)"), false, "the finish rules")
end)

T.test("roshan order: the think reads the carry, and a commit made under it holds the take", function()
	local R = rules()
	T.eq(R.OrderTake("team-call", nil, nil, 2503, 2505), "carry", "GetDesire carried the take 2 s ahead")
	T.eq(R.OrderTake("team-call", nil, nil, 2505, 2505), false, "not refreshed: over")
	T.eq(R.OrderTake("ping", nil, nil, 2503, 2505), "ping", "a running order comes first")
	T.eq(R.OrderTake("team-call", true, 2530, 2503, 2505), "commit", "the commit comes before the carry")
	T.eq(R.CommitUnderOrder("carry"), true, "a commit under the carry keeps the numbers (order=commit)")
	T.eq(R.CommitUnderOrder("ping"), true)
	T.eq(R.CommitUnderOrder("order"), true)
	T.eq(R.CommitUnderOrder("commit"), false, "already one")
	T.eq(R.CommitUnderOrder(false), false, "the bots' own take")
end)

T.test("roshan order: the team reads the carry once a second until yes, then holds it, one line per change", function()
	local R = rules()
	local lines, reads = {}, 0
	local power = { ok = false, why = "no-fit" }
	local function powerFn()
		reads = reads + 1
		return power.ok, { why = power.why, n = 4, tank = 18, half = 21, dps = 900, need = 450 }
	end
	local function log(fmt, ...)
		lines[#lines + 1] = string.format(fmt, ...)
	end
	T.stub.time = 2501
	T.eq(R.Carry(nil, false, powerFn, log), false, "no order noted")
	T.eq(R.Carry({ id = 7, timedOut = false, goneAt = 2490 }, false, powerFn, log), false, "ended before its time")
	T.eq(reads, 0, "nothing read for an order that did not run out")
	local rec = { id = 7, timedOut = true, goneAt = 2501 }
	T.eq(R.Carry(rec, false, powerFn, log), false, "the bots do not fit yet")
	T.eq(#lines, 1)
	T.ok(lines[1]:find("order-timeout-carry no why=no-fit power=no n=4 tank=18 half=21", 1, true) ~= nil, lines[1])
	T.stub.time = 2501.5
	T.eq(R.Carry(rec, false, powerFn, log), false, "held inside the second")
	T.eq(reads, 1, "no second read inside the second")
	power.ok, power.why = true, "fit"
	T.stub.time = 2502.1
	T.eq(R.Carry(rec, false, powerFn, log), true, "the bots walked in: they fit now")
	T.eq(#lines, 2, "one line for the change")
	T.ok(lines[2]:find("order-timeout-carry go why=fit power=yes", 1, true) ~= nil, lines[2])
	T.ok(lines[2]:find("id=7 ago=1", 1, true) ~= nil, lines[2])
	power.ok, power.why = false, "no-fit"
	T.stub.time = 2520
	T.eq(R.Carry(rec, nil, powerFn, log), true, "a yes holds for the order (Roshan's hits would fail the fit)")
	T.eq(reads, 2, "and is not read again")
	T.eq(R.Carry(rec, "danger", powerFn, log), false, "his X-ping after the yes stops it")
	T.ok(lines[3]:find("order-timeout-carry no why=danger", 1, true) ~= nil, lines[3])
	T.eq(reads, 2, "no read under an X-ping")
	T.stub.time = 2522
	T.eq(R.Carry(rec, nil, powerFn, log), false, "read again: the bots do not fit any more")
	T.eq(reads, 3)
	T.eq(#lines, 3, "no change, no line")
	power.ok, power.why = true, "fit"
	T.stub.time = 2523.5
	T.eq(R.Carry(rec, nil, powerFn, log), true, "they fit again (the numbers still held)")
	T.eq(#lines, 4)
	T.stub.time = 2501 + R.CARRY_SECONDS + 1
	T.eq(R.Carry(rec, false, powerFn, log), false, "past the safety bound")
	T.ok(lines[5]:find("order-timeout-carry no why=stale", 1, true) ~= nil, lines[5])
	T.eq(reads, 4, "a stale carry reads nothing")
	-- A new order that ran out starts its own read; another order of his stops it without a read.
	T.stub.time = 2600
	local rec2 = { id = 8, timedOut = true, goneAt = 2600 }
	power.ok = true
	T.eq(R.Carry(rec2, "other-order", powerFn, log), false, "another order of his")
	T.eq(reads, 4, "no read while another order runs")
	T.ok(lines[6]:find("order-timeout-carry no why=other-order", 1, true) ~= nil, lines[6])
	T.stub.time = 2601.5
	T.eq(R.Carry(rec2, nil, powerFn, log), true, "the order ended")
	T.eq(#lines, 7)
end)

T.test("roshan order: the team notes whether its Roshan order ran out or ended early", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", time = 2476 })
	local Invite = require(GetScriptDirectory() .. "/lib/systems/roshan_invite_rules")
	local team = GetTeam()
	local order = { kind = "rosh", id = 7, startedAt = 2476, untilAt = 2501 }
	Invite.NoteHumanOrder(team, order, 2476)
	Invite.NoteHumanOrder(team, order, 2500.97)
	Invite.NoteOrderGone(team, 2501.03)
	local rec = Invite.humanOrders[team]
	T.eq(rec.timedOut, true, "gone right after its untilAt: it ran out (game 314 t=2501)")
	T.eq(rec.goneAt, 2501.03)
	Invite.NoteOrderGone(team, 2510)
	T.eq(rec.goneAt, 2501.03, "the first time it was seen gone is kept")
	-- An order the bots refused at the pit (too weak), or the human cancelled, ends before its time.
	local early = { kind = "rosh", id = 9, startedAt = 3000, untilAt = 3025 }
	Invite.NoteHumanOrder(team, early, 3000)
	T.eq(Invite.humanOrders[team].timedOut, nil, "a new order: nothing ended yet")
	Invite.NoteOrderGone(team, 3012)
	T.eq(Invite.humanOrders[team].timedOut, false, "ended at 3012 of 3025")
	-- A regroup extends a running order: the last untilAt counts.
	local long = { kind = "rosh", id = 10, startedAt = 3100, untilAt = 3125 }
	Invite.NoteHumanOrder(team, long, 3100)
	long.untilAt = 3150
	Invite.NoteHumanOrder(team, long, 3120)
	Invite.NoteOrderGone(team, 3130)
	T.eq(Invite.humanOrders[team].timedOut, false, "3130 is before the extended 3150")
	-- The runtime feeds it.
	local invite = T.read("bots/lib/systems/roshan_invite.lua")
	T.ok(invite:find("Rules.NoteOrderGone(GetTeam(), DotaTime())", 1, true) ~= nil, "Watch notes the order gone")
	local mode = T.read("bots/mode_roshan_generic.lua")
	T.ok(mode:find("OrderRules.Carry(rec, blocked, function()", 1, true) ~= nil, "GetDesire")
	T.ok(mode:find("DotaTime(), bot._roshCarryUntil)", 1, true) ~= nil, "Think reads the carry")
	T.ok(mode:find('if not committed and orderCommit ~= "carry" then', 1, true) ~= nil, "no kill-window fit")
end)
