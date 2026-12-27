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
