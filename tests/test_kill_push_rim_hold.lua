-- #400 (live game on 38657b6, 55:43): a bot the base assignment holds on a rim with an enemy wave at it gets no kill
-- push floor (DefendLaneRules.KillPushRimHold, Push.KillPushRimHeld).
local T = ...

local function printed(what)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, what, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("kill push rim hold: a fresh hold with a wave at the rim drops the kill floor", function()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	local R = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
	-- t=3343: Huskar held on the mid rim (wave=8), stamped this think or the one before.
	T.eq(R.KillPushRimHold(3343.0, 8, 3343.0), true, "stamped this think")
	T.eq(R.KillPushRimHold(3343.0, 8, 3344.4), true, "stamped 1.4 s ago")
	T.eq(R.KillPushRimHold(3343.0, 8, 3345.0), false, "2 s old: no longer held (unassigned, or the rim is clear)")
	T.eq(R.KillPushRimHold(3343.0, 0, 3343.0), false, "no enemy creep at the rim")
	T.eq(R.KillPushRimHold(nil, 8, 3343.0), false, "never held")
	T.eq(R.KillPushRimHold(3344.0, 8, 3343.0), false, "a stamp from a later time (a reset clock) does not count")
end)

T.test("kill push rim hold: Push.KillPushRimHeld logs the skipped floor, once per rim and 5 s", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_huskar", time = 3343 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local window = { fresh = 2 }
	bot._hp, bot._maxHp = 410, 1000
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Mid, window), false, "no hold stamped yet: the kill floor stays")
	bot._baseRimHoldAt, bot._baseRimHoldLane, bot._baseRimHoldWave = 3343, Dota.Lane.Mid, 8
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Mid, window), true, "held on the mid rim: no floor on mid")
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Bot, window), true, "nor on another lane")
	T.eq(
		printed("kill-push-skip why=base-assigned rim=mid wave=8 lane=mid floor=0.99 dead=2 hp=0.41"),
		1,
		"one line for the two lanes"
	)
	T.stub.time = 3344.3
	bot._hp = 350
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Mid, window), true, "still held 1.3 s later")
	T.eq(printed("kill-push-skip"), 1, "same rim within 5 s: no new line")
	T.stub.time = 3346
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Mid, window), false, "the stamp aged out: the kill floor is back")
	T.stub.time = 3349
	bot._baseRimHoldAt = 3349
	T.eq(Push.KillPushRimHeld(bot, Dota.Lane.Mid, window), true, "stamped again, 6 s after the first line")
	T.eq(
		printed("kill-push-skip why=base-assigned rim=mid wave=8 lane=mid floor=0.91 dead=2 hp=0.35"),
		1,
		"under 40% HP"
	)
end)
