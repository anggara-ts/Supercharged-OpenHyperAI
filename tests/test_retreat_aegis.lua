-- bots/lib/systems/retreat_rules.lua: the Aegis carrier's second life (#503). In its own file so it does not
-- conflict with other PRs that add tests at the end of test_retreat_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
end

-- #503 (live game 5282e6b): the Aegis carrier counts its second life before a healthy-outnumbered leave.
-- Arguments: toKill, toDie, allies (the bot counted), enemy heroes near.
T.test("aegis fight: the time to die counts the second life (toDie x 2 + 5)", function()
	local R = rules()
	T.near(R.AegisToDie(2.2), 9.4, 1e-9, "Sniper 45:37")
	T.near(R.AegisToDie(2.9), 10.8, 1e-9, "Bloodseeker 70:10")
	T.eq(R.AegisToDie(nil), nil, "unknown")
end)

T.test("aegis fight: 45:37 Sniper, 96% HP, 4 of ours against 5, stays", function()
	local R = rules()
	-- `hard-retreat healthy-outnumbered hp=0.96 allies=4 visible=5 ... why=fast-death toKill=2.2 toDie=2.2`
	T.eq((R.OutnumberedLeave(2.2, 2.2)), true, "without the Aegis: dies first, leaves")
	local stay, why, toDieAegis = R.AegisFight(2.2, 2.2, 4, 5)
	T.eq(stay, true, "with the Aegis: stays")
	T.eq(why, "fits")
	T.near(toDieAegis, 9.4, 1e-9)
end)

T.test("aegis fight: 70:10 Bloodseeker, 77% HP, 3 of ours against 4, stays", function()
	local R = rules()
	-- `hard-retreat healthy-outnumbered hp=0.77 allies=3 visible=4 ... why=fast-death toKill=3.5 toDie=2.9`
	T.eq((R.OutnumberedLeave(3.5, 2.9)), true, "without the Aegis: leaves")
	local stay, why = R.AegisFight(3.5, 2.9, 3, 4)
	T.eq(stay, true, "with the Aegis: stays")
	T.eq(why, "fits")
end)

T.test("aegis fight: alone against 3+, a lost fight or no target still leaves", function()
	local R = rules()
	-- 46:15 Sniper: `allies=1 visible=3 why=pre-hit toKill=10.9 toDie=4.4`; and alone against 4 with a quick kill.
	T.eq(select(2, R.AegisFight(10.9, 4.4, 1, 3)), "alone", "Sniper 46:15, alone against 3")
	local stay, why = R.AegisFight(2.0, 3.0, 1, 4)
	T.eq(stay, false, "alone against 4 leaves even with a quick kill")
	T.eq(why, "alone")
	-- Alone against 2 is not "alone against 3+": the time decides.
	T.eq((R.AegisFight(2.0, 3.0, 1, 2)), true, "alone against 2, kill in 2s, Aegis time 11s")
	-- Lost even with the second life: toKill 12 against toDie 3 (Aegis time 11).
	stay, why = R.AegisFight(12, 3, 4, 5)
	T.eq(stay, false, "lost even with the second life")
	T.eq(why, "lost")
	-- No hero target in reach (toKill nil, the line's -1.0) or no read.
	T.eq(select(2, R.AegisFight(nil, 2.4, 2, 5)), "no-target", "46:42 Sniper toKill=- leaves")
	T.eq(select(2, R.AegisFight(-1, 2.4, 2, 5)), "no-target", "the -1 sentinel is no kill")
	T.eq(select(2, R.AegisFight(0, 2.4, 2, 5)), "no-target", "zero is no kill")
	T.eq(select(2, R.AegisFight(2.0, nil, 2, 5)), "no-read", "no time to die")
end)

T.test("aegis fight: logged once per 3s per bot, wired before the pre-hit / fast-death leave", function()
	local R = rules()
	local bot = {}
	T.eq(R.LogAegisFight(bot, 100, "sniper", "fast-death", 2.2, 2.2, 9.4, 4, 5, 0.96), true, "first line")
	T.eq(R.LogAegisFight(bot, 102, "sniper", "fast-death", 2.2, 2.2, 9.4, 4, 5, 0.9), false, "inside 3s")
	T.eq(R.LogAegisFight(bot, 103, "sniper", "fast-death", 2.2, 2.2, 9.4, 4, 5, 0.8), true, "after 3s")
	local src = T.read("bots/lib/systems/retreat_rules.lua")
	T.ok(
		string.find(
			src,
			"aegis-fight why=%s toKill=%.1f toDie=%.1f toDieAegis=%.1f allies=%d enemies=%d hp=%.2f",
			1,
			true
		) ~= nil,
		"the line"
	)
	local mode = T.read("bots/mode_retreat_generic.lua")
	local askAt = string.find(mode, "RetreatRules.AegisFight(toKill, toDie, alliesNearby, aegisEnemies)", 1, true)
	local leaveAt = string.find(mode, 'leaveWhy = fastDeath and "fast-death" or "pre-hit"', 1, true)
	T.ok(askAt ~= nil and leaveAt ~= nil and askAt < leaveAt, "asked before the leave why is set")
end)
