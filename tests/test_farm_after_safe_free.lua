-- bots/lib/systems/farm_rules.lua: after a `window-end-walk-stop why=safe`, the general own-half withdraw's `behind` and
-- `fewer-alive` start no walk home while fewer than 3 of theirs are unaccounted for, we are at most 1 down with 3 or more
-- alive, and no new window started (FarmRules.AfterSafeFreeStep, #87 D2, goodnight 2027-01-02; tracker item 342, Q-W).
-- Games 330-389: fewer-alive 193 of 379 after-safe-withdraw lines, 142 of them 4v5 or 3v4.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_dazzle" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_rules")
end

local function step(R, ours, theirs, unaccounted, extra)
	local s = { alliesAlive = ours, enemiesAlive = theirs, unaccounted = unaccounted }
	for k, v in pairs(extra or {}) do
		s[k] = v
	end
	return R.AfterSafeFreeStep(s)
end

T.test("after-safe free: at most one down with 3+ alive and under 3 unaccounted holds", function()
	local R = rules()
	for _, case in ipairs({ { 4, 5 }, { 3, 4 }, { 5, 5 }, { 3, 3 }, { 5, 4 } }) do
		local free, endWhy = step(R, case[1], case[2], 0)
		T.ok(free, case[1] .. "v" .. case[2] .. " is free")
		T.eq(endWhy, nil, case[1] .. "v" .. case[2] .. " no end")
	end
	T.ok((step(R, 4, 5, 2)), "2 unaccounted still free")
end)

T.test("after-safe free: two or more down, or 2 or fewer of ours alive, walks home (why=deficit)", function()
	local R = rules()
	-- The 51 of game 330-389's fewer-alive lines: 3v5, 2v3, 2v5, 2v4, 1v5, 1v3.
	for _, case in ipairs({ { 3, 5 }, { 2, 3 }, { 2, 5 }, { 2, 4 }, { 1, 5 }, { 1, 3 }, { 2, 2 } }) do
		local free, endWhy = step(R, case[1], case[2], 0)
		T.ok(not free, case[1] .. "v" .. case[2] .. " is not free")
		T.eq(endWhy, "deficit", case[1] .. "v" .. case[2] .. " ends on the deficit")
	end
	T.eq(select(2, step(R, nil, 5, 0)), "deficit", "no alive read")
end)

T.test("after-safe free: 3 unaccounted or no read ends it (why=unaccounted)", function()
	local R = rules()
	local free, endWhy = step(R, 4, 5, 3)
	T.ok(not free, "3 unaccounted")
	T.eq(endWhy, "unaccounted", "why")
	T.eq(select(2, step(R, 5, 5, 5)), "unaccounted", "all five unaccounted")
	T.eq(select(2, step(R, 4, 5, nil)), "unaccounted", "no read is not free (as PushRules.WindowEndSafe)")
end)

T.test("after-safe free: a new window end or a running window ends it (why=new-window)", function()
	local R = rules()
	local free, endWhy = step(R, 5, 5, 0, { newWindow = true })
	T.ok(not free, "new window")
	T.eq(endWhy, "new-window", "why")
end)

T.test("after-safe free: once ended it stays over for that safe stop", function()
	local R = rules()
	local free, endWhy = step(R, 5, 5, 0, { ended = true })
	T.ok(not free, "the reads are good again, still over")
	T.eq(endWhy, nil, "no second end line")
end)

T.test("after-safe free: only behind and fewer-alive are freed; outnumbered never", function()
	local R = rules()
	T.ok(R.AfterSafeFreeSuppresses("behind"), "behind")
	T.ok(R.AfterSafeFreeSuppresses("fewer-alive"), "fewer-alive")
	for _, why in ipairs({ "outnumbered", "window-end", "finish" }) do
		T.ok(not R.AfterSafeFreeSuppresses(why), why .. " is not freed")
	end
	T.ok(not R.AfterSafeFreeSuppresses(nil), "no reason")
end)

T.test(
	"after-safe free: farm arms it on the safe stop and a freed reason falls through to the outnumbered read",
	function()
		local source = T.read("bots/mode_farm_generic.lua")
		local arm = string.find(source, "\tFarmMode.ArmAfterSafeFree(windowEnd)\n", 1, true)
		T.ok(arm ~= nil, "armed by the safe stop")
		local free =
			string.find(source, "FarmRules.AfterSafeFreeSuppresses(why) and FarmMode.AfterSafeFreeTick()", 1, true)
		local skip = string.find(source, "withdraw-skip why=%s camp=%s own=%s", 1, true)
		local outnumbered = string.find(source, 'return "outnumbered"', 1, true)
		T.ok(free ~= nil and skip ~= nil and outnumbered ~= nil, "all three found")
		T.ok(free < skip and skip < outnumbered, "freed before the withdraw-skip return, the outnumbered read after it")
		T.ok(
			string.find(source, "after-safe-free why=%s unaccounted=%d alive=%d/%d since=%.1f", 1, true) ~= nil,
			"line"
		)
		T.ok(
			string.find(source, "after-safe-free-end why=%s since=%.1f unaccounted=%d alive=%d/%d", 1, true) ~= nil,
			"end line"
		)
	end
)

-- #87 D9 (goodnight 2027-01-02, amends D2): it also arms for a bot already safe at the window end (no walk), both arm
-- sources only while the enemy-edge read is under 3, and once per bot per window end.
local function arms(R, extra)
	local s = { active = false, why = "safe", endAt = 1700, safeEnd = 1700, walking = false, armedEnd = nil, edge = 0 }
	for k, v in pairs(extra or {}) do
		s[k] = v
	end
	return R.AfterSafeFreeArms(s)
end

T.test("after-safe free arm: a safe answer kept for this window end arms, walk stop or no walk", function()
	local R = rules()
	T.ok(arms(R), "safe, no walk, edge 0")
	T.ok(arms(R, { edge = 2 }), "edge 2")
	T.ok(arms(R, { armedEnd = 1500 }), "armed in an older window end: this one may arm")
end)

T.test(
	"after-safe free arm: not on an active walk, another answer, a safe spot not kept, or a running farm walk",
	function()
		local R = rules()
		T.ok(not arms(R, { active = true }), "the walk is on")
		T.ok(not arms(R, { why = "allies" }), "another stay")
		T.ok(not arms(R, { why = false }), "no answer")
		T.ok(not arms(R, { safeEnd = 1500 }), "safe kept for an older window end")
		T.ok(not arms(R, { safeEnd = false }), "not kept (an edge drop)")
		T.ok(not arms(R, { endAt = false, safeEnd = false }), "no window end")
		T.ok(not arms(R, { walking = true }), "a farm window-end walk runs")
	end
)

T.test("after-safe free arm: 3 or more of theirs at the edge holds it back; a later tick may arm", function()
	local R = rules()
	T.ok(not arms(R, { edge = 3 }), "edge 3")
	T.ok(not arms(R, { edge = 5 }), "edge 5")
	T.ok(not arms(R, { edge = false }), "no edge read in this window end")
	T.ok(arms(R, { edge = 1 }), "the same window end a tick later, edge 1")
end)

T.test("after-safe free arm: once per bot per window end, ended or not", function()
	local R = rules()
	T.ok(not arms(R, { armedEnd = 1700 }), "already armed for this endAt")
	T.ok(not arms(R, { armedEnd = 1700, edge = 0 }), "still not after its end")
end)

T.test("after-safe free arm: farm marks a walk that ran (arm=stop) and the lines name arm and edge", function()
	local source = T.read("bots/mode_farm_generic.lua")
	T.ok(string.find(source, "bot._farmWalkRanEnd = windowEnd.endAt", 1, true) ~= nil, "walk ran marker")
	T.ok(string.find(source, 'bot._farmWalkRanEnd == windowEnd.endAt and "stop" or "safe"', 1, true) ~= nil, "arm=")
	T.ok(string.find(source, "since=%.1f lane=%s arm=%s edge=%d", 1, true) ~= nil, "free line")
	T.ok(string.find(source, "alive=%d/%d arm=%s edge=%d", 1, true) ~= nil, "end line")
	T.ok(
		string.find(source, "bot._farmSafeFree = { at = DotaTime(), endAt = windowEnd.endAt }", 1, true) == nil,
		"no arming outside FarmMode.ArmAfterSafeFree"
	)
end)
