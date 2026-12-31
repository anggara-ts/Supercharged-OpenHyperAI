-- bots/lib/systems/roshan_invite_rules.lua (#306, maintainer 2026-12-27: "when doing roshan i think bots should invite
-- like tormentor, confirming to human first using ping"): when the bots ask the human for Roshan, who asks, and what
-- counts as his answer.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_invite_rules")
end

local function free()
	return { humansAlive = 1, order = false, push = false, aliveAllies = 5, freeBots = 4 }
end

T.test("roshan invite: a question waits for its answer, then the cooldown runs (3 min, turbo 2)", function()
	local R = rules()
	T.eq(R.Phase(nil, 1500, false), nil, "no question yet")
	local invite = { at = 1500 }
	T.eq(R.Phase(invite, 1510, false), "open", "waiting for the answer")
	invite.endedAt = 1530
	T.eq(R.Phase(invite, 1531, false), "cooldown")
	T.eq(R.Phase(invite, 1530 + 179, false), "cooldown", "3 min after the end")
	T.eq(R.Phase(invite, 1530 + 180, false), nil, "then a new question may come")
	T.eq(R.Phase(invite, 1530 + 119, true), "cooldown", "turbo")
	T.eq(R.Phase(invite, 1530 + 120, true), nil, "turbo: 2 min")
end)

T.test("roshan invite: no question while one runs, in the cooldown, or when the yes could not go", function()
	local R = rules()
	T.eq(R.InviteWhy(nil, 1500, false, free()), nil, "a free team with a living human: ask")
	T.eq(R.InviteWhy({ at = 1490 }, 1500, false, free()), "open", "one question at a time")
	T.eq(R.InviteWhy({ at = 1400, endedAt = 1430 }, 1500, false, free()), "cooldown", "no second ask before it ends")
	local s = free()
	s.humansAlive = 0
	T.eq(R.InviteWhy(nil, 1500, false, s), "human-dead")
	s = free()
	s.order = true
	T.eq(R.InviteWhy(nil, 1500, false, s), "order", "the human already gave an order")
	s = free()
	s.push = true
	T.eq(R.InviteWhy(nil, 1500, false, s), "push", "an advantage push runs")
	s = free()
	s.aliveAllies = 2
	T.eq(R.InviteWhy(nil, 1500, false, s), "too-few-alive", "a human Roshan request is refused with fewer than 3 alive")
	s = free()
	s.freeBots = 1
	T.eq(R.InviteWhy(nil, 1500, false, s), "busy", "one free bot is not a take to ask for")
end)

-- Round 8, game 276: the human pinged Roshan at t=2721 (an ask order, timed out at t=2746), four bots gathered for him,
-- and at t=2764 Puck asked "Roshan?" anyway: the old check held only while the order ran.
T.test("roshan invite: no question right after the human's own Roshan order, or while a gather counts him", function()
	local R = rules()
	local team = TEAM_DIRE
	T.eq(R.OrderAge(team, 2764), nil, "no order seen yet")
	R.NoteHumanOrder(team, { kind = "push", id = 6, startedAt = 2700 }, 2700)
	T.eq(R.OrderAge(team, 2764), nil, "another kind of order is not noted")
	R.NoteHumanOrder(team, { kind = "rosh", id = 7, startedAt = 2721 }, 2722)
	R.NoteHumanOrder(team, { kind = "rosh", id = 7, startedAt = 2721 }, 2740)
	T.eq(R.OrderAge(team, 2764), 43, "the order's start, kept after it ends")
	local s = free()
	s.orderAge = R.OrderAge(team, 2764)
	T.eq(R.InviteWhy(nil, 2764, false, s), "human-order", "game 276 t=2764: 43 s after his Roshan ping")
	s.orderAge = 179
	T.eq(R.InviteWhy(nil, 2764, false, s), "human-order", "inside the 3 min cooldown")
	s.orderAge = 180
	T.eq(R.InviteWhy(nil, 2764, false, s), nil, "after it a question may come")
	s.orderAge = 119
	T.eq(R.InviteWhy(nil, 2764, true, s), "human-order", "turbo: 2 min")
	s.orderAge = 120
	T.eq(R.InviteWhy(nil, 2764, true, s), nil, "turbo: then ask")
	s.orderAge = nil
	T.eq(R.InviteWhy(nil, 2764, false, s), nil, "no order: ask")
	s = free()
	s.freeBots = 1
	s.orderAge = 10
	T.eq(
		R.InviteWhy(nil, 2764, false, s),
		"busy",
		"the human-order check comes last: its skip means a question was due"
	)
	-- A gather that counts the ordering human holds the question, whatever the order's age.
	T.ok(not R.GatherRunning(team, 2764), "no gather noted")
	R.humanGather[team] = 2763
	T.ok(R.GatherRunning(team, 2764), "a gather thought 1 s ago runs")
	T.ok(not R.GatherRunning(team, 2767), "3 s without a think: the gather restarted or ended")
	s = free()
	s.orderAge = 400
	s.humanGather = R.GatherRunning(team, 2764)
	T.eq(R.InviteWhy(nil, 2764, false, s), "human-order", "a gather with him runs")
	-- A newer order replaces the noted one.
	R.NoteHumanOrder(team, { kind = "rosh", id = 9, startedAt = 3000 }, 3000)
	T.eq(R.OrderAge(team, 3010), 10, "the newest order counts")
	-- The runtime feeds it: Watch notes the order, the gather's Think notes a gather that counts him.
	local mode = T.read("bots/mode_roshan_generic.lua")
	T.ok(mode:find('roshan_invite_rules").humanGather[GetTeam()] = now', 1, true) ~= nil, "the gather notes itself")
	local invite = T.read("bots/lib/systems/roshan_invite.lua")
	T.ok(invite:find("Rules.NoteHumanOrder(GetTeam(), order, DotaTime())", 1, true) ~= nil, "Watch notes the order")
	T.ok(invite:find("orderAge = orderAge,", 1, true) ~= nil, "Step passes the order's age")
	T.ok(invite:find("humanGather = humanGather,", 1, true) ~= nil, "and the gather")
end)

T.test("roshan invite: the nearest living core asks, else the nearest bot; another asks after the grace", function()
	local R = rules()
	T.eq(
		R.PickAsker({
			{ id = 1, core = false, dist = 900 },
			{ id = 2, core = true, dist = 4000 },
			{ id = 3, core = true, dist = 2500 },
		}),
		3,
		"the nearest core, not the nearest support"
	)
	T.eq(R.PickAsker({ { id = 4, core = false, dist = 3000 }, { id = 5, core = false, dist = 1200 } }), 5, "no core")
	T.eq(R.PickAsker({}), nil)
	T.eq(R.ShouldAsk(true, 1500, 1500), true, "the picked bot asks at once")
	T.eq(R.ShouldAsk(false, 1500, 1501), false, "another waits for it")
	T.eq(R.ShouldAsk(false, 1500, 1500 + R.ASKER_GRACE), true, "and asks when the picked one did not")
	T.eq(R.ShouldAsk(false, nil, 1500), false)
end)

T.test(
	"roshan invite: the human coming to the pit is a yes; one who stood there already must ping or come back",
	function()
		local R = rules()
		local invite = { at = 1500, there = false }
		T.eq(R.CameAfterInvite(invite, 1510, 0), false, "not there yet")
		T.eq(R.CameAfterInvite(invite, 1520, 1), true, "he came within the answer time")
		T.eq(R.CameAfterInvite(invite, 1500 + R.ANSWER_SECONDS + 1, 1), false, "too late")
		invite = { at = 1500, there = true }
		T.eq(R.CameAfterInvite(invite, 1505, 1), false, "farming beside the pit when asked")
		T.eq(R.CameAfterInvite(invite, 1510, 0), false, "he left")
		T.eq(R.CameAfterInvite(invite, 1515, 1), true, "and came back")
	end
)

T.test("roshan invite: the answers", function()
	local R = rules()
	local invite = { at = 1500 }
	T.eq(R.AnswerOf(invite, 1510, {}), nil, "waiting")
	local answer, by = R.AnswerOf(invite, 1510, { calledVia = "ping" })
	T.eq(answer, "went", "his Roshan ping went")
	T.eq(by, "ping")
	answer, by = R.AnswerOf(invite, 1510, { calledVia = "insist" })
	T.eq(by, "ping", "pings in a row are a ping")
	answer, by = R.AnswerOf(invite, 1510, { calledVia = "chat" })
	T.eq(by, "chat", "!rosh")
	T.eq(R.AnswerOf(invite, 1510, { danger = true }), "danger", "an X-ping at the pit is a no")
	T.eq(R.AnswerOf(invite, 1510, { danger = true, came = true }), "danger", "the X-ping wins over standing there")
	T.eq(R.AnswerOf(invite, 1510, { otherOrder = "push" }), "other-order", "he ordered something else")
	T.eq(R.AnswerOf(invite, 1510, { came = true }), "came")
	T.eq(R.AnswerOf(invite, 1510, { refused = true }), "refused", "his ping found nobody free")
	T.eq(R.AnswerOf(invite, 1500 + R.ANSWER_SECONDS, {}), nil, "the answer time runs")
	T.eq(R.AnswerOf(invite, 1500 + R.ANSWER_SECONDS + 1, {}), "no-answer")
	invite.endedAt = 1531
	T.eq(R.AnswerOf(invite, 1540, { calledVia = "ping" }), nil, "an ended question has no answer")
end)

T.test("roshan invite: the mode asks through the invite module, and the old per-bot soft invite is gone", function()
	local code = T.read("bots/mode_roshan_generic.lua")
	T.ok(code:find('/lib/systems/roshan_invite").Step(', 1, true) ~= nil, "Step is called")
	T.ok(code:find('/lib/systems/roshan_invite").Watch(bot)', 1, true) ~= nil, "Watch is called")
	T.ok(code:find("humanInviteStartTime", 1, true) == nil, "no per-bot invite timer")
	local lines = T.read("bots/lib/systems/localization.lua")
	local _, count = lines:gsub("\n\t\tsay_roshan_ask = ", "")
	T.eq(count, 5, "the question in all five languages")
end)

-- Round 4 (maintainer, 2026-12-27: "kill window for roshan should be like tormentor. wait for human answer, and while
-- waiting, push or farm"): the human's yes is a forced order, a kill-window question ends with the window, and the
-- question waits at Roshan desire 0.
T.test("roshan invite: the human's yes to an open question goes as a forced order", function()
	local R = rules()
	T.eq(R.AnswerTier(nil, 1500, "ask"), "ask", "no question: his ping stays a request")
	local invite = { at = 1500 }
	T.eq(R.AnswerTier(invite, 1510, "ask"), "force-near", "a yes: the whole living team comes, busy bots too")
	T.eq(R.AnswerTier(invite, 1510, nil), "force-near", "no tier given reads as a request")
	T.eq(R.AnswerTier(invite, 1510, "force-all"), "force-all", "a stronger tier stays")
	T.eq(R.AnswerTier(invite, 1490, "ask"), "ask", "an order from before the question")
	invite.endedAt = 1530
	T.eq(R.AnswerTier(invite, 1540, "ask"), "ask", "an ended question: a request again")
end)

T.test("roshan invite: a kill-window question ends when the window has been shut 8 s", function()
	local R = rules()
	local invite = { at = 1500, why = "kill-window", windowSeen = 1500 }
	T.eq(R.WindowClosed(invite, 1503, true), false, "the window is open")
	T.eq(R.WindowClosed(invite, 1506, false), false, "a flicker: shut 3 s")
	T.eq(R.WindowClosed(invite, 1507, true), false, "open again")
	T.eq(R.WindowClosed(invite, 1507 + R.WINDOW_GRACE - 1, false), false, "shut 7 s")
	T.eq(R.WindowClosed(invite, 1507 + R.WINDOW_GRACE, false), true, "shut 8 s: the enemies are back")
	T.eq(R.WindowClosed({ at = 1500, why = "timer" }, 1600, false), false, "a timer question has no window")
	T.eq(R.WindowClosed({ at = 1500, why = "kill-window", endedAt = 1510 }, 1600, false), false, "already ended")
	T.eq(R.WindowClosed(nil, 1600, false), false)
end)

T.test("roshan invite: the kill window asks the human, and the question waits at desire 0", function()
	local code = T.read("bots/mode_roshan_generic.lua")
	T.ok(
		code:find("if hasHumanInTeam and not killRosh then", 1, true) == nil,
		"the kill window no longer skips the ask"
	)
	local invite = T.read("bots/lib/systems/roshan_invite.lua")
	T.ok(invite:find("BOT_MODE_DESIRE_LOW", 1, true) == nil, "no staging desire while the question waits")
	T.ok(invite:find("HumanOrders.RoshanPower", 1, true) ~= nil, "the question reads the order's power check")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	for _, why in ipairs({ "human-invite-hold", "human-cooldown", "human-too-early", "human-ask-none" }) do
		T.ok(not S.ROSH_BOOSTABLE[why], why .. ": the strength push does not raise it")
		T.ok(not S.ROSH_PAST_SAFETY[why], why .. ": nor waits for it")
	end
end)
