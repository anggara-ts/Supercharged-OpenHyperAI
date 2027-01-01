-- bots/lib/systems/roshan_take_rules.lua (#404, maintainer decisions Q41 / Q42 of 2026-12-29).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_take_rules")
end

-- Game 314 t=2495-2496: Dire's committed group (`commit grouped=4/4`) at the rally, from the drop lines' dist=.
local GAME_314_GROUP = { puck = 1604, earthshaker = 1687, primal_beast = 1316 }

local function within(dists, range)
	local count = 0
	for _, dist in pairs(dists) do
		if dist <= range then
			count = count + 1
		end
	end
	return count
end

T.test("Q41: the commit ring is the gather's grouped ring (2100)", function()
	local R = rules()
	local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")
	T.eq(R.COMMIT_HOLD_RING, GatherCampRules.GROUP_RING, "one ring for the gather and the committed take")
	T.eq(R.COMMIT_HOLD_RING, 2100)
	T.eq(R.COMMIT_HOLD_GROUP, 3, "the 3 of the committed in-pit rule it widens")
end)

T.test("Q41: game 314's committed 4v5 take goes on with a clear pit", function()
	local R = rules()
	-- The old count: within 1600 only Primal Beast (1316), so the take fell to the fresh numbers, even(4v5).
	T.eq(within(GAME_314_GROUP, 1600), 1, "the 1600 ring missed the group at the rally")
	local group = within(GAME_314_GROUP, R.COMMIT_HOLD_RING)
	T.eq(group, 3, "all three bots within 2100")
	T.eq(R.CommitGroupHolds(true, group, 0), true, "committed, 3 in the ring, no enemy hero at the pit")
end)

T.test("Q41: no hold without a commit, with too few, or with an enemy hero at the pit", function()
	local R = rules()
	T.eq(R.CommitGroupHolds(false, 4, 0), false, "a fresh take keeps the numbers rule")
	T.eq(R.CommitGroupHolds(nil, 4, 0), false, "no commit")
	T.eq(R.CommitGroupHolds(true, 2, 0), false, "two in the ring")
	T.eq(R.CommitGroupHolds(true, nil, 0), false, "no count")
	T.eq(R.CommitGroupHolds(true, 4, 1), false, "one enemy hero seen at the pit: the old rules decide")
	T.eq(R.CommitGroupHolds(true, 5, 2), false, "a contested pit")
	T.eq(R.CommitGroupHolds(true, 3, nil), true, "no enemy count read as none")
end)

T.test("Q42: late game with every enemy alive needs their number, up to 4", function()
	local R = rules()
	local min, raised = R.GatherMinimum("late", 5, 5)
	T.eq(min, 4, "game 131: five enemies alive")
	T.eq(raised, true)
	min, raised = R.GatherMinimum("late", 3, 3)
	T.eq(min, 3, "a team of three, all alive")
	T.eq(raised, true)
	min, raised = R.GatherMinimum("late", 4, 5)
	T.eq(min, 2, "one enemy dead: the late minimum")
	T.eq(raised, false)
	min, raised = R.GatherMinimum("late", 2, 2)
	T.eq(min, 2, "two enemies, both alive: not above the late minimum")
	T.eq(raised, false)
	T.eq((R.GatherMinimum("late", 0, 0)), 2, "no enemy team read")
end)

T.test("Q42: mid and early game minimums are unchanged", function()
	local R = rules()
	T.eq((R.GatherMinimum("mid", 5, 5)), 3)
	T.eq((R.GatherMinimum("mid", 2, 5)), 3)
	T.eq((R.GatherMinimum("early", 5, 5)), 4)
	T.eq((R.GatherMinimum(nil, 5, 5)), 4)
end)

T.test("Q41 / Q42 wiring: the Roshan mode and the wave watch use the rules", function()
	local mode = T.read("bots/mode_roshan_generic.lua")
	T.ok(string.find(mode, 'return true, "ok-committed"', 1, true) ~= nil, "the committed hold in the safety check")
	T.ok(string.find(mode, 'if takeWhy == "ok-committed" then', 1, true) ~= nil, "no outnumbered drop for it")
	T.ok(string.find(mode, "commit-hold group=", 1, true) ~= nil, "its log line")
	T.ok(string.find(mode, "gather-min min=", 1, true) ~= nil, "the raised minimum's log line")
	T.ok(string.find(mode, 'roshan_take_rules").GatherMinimum(', 1, true) ~= nil, "GatherMinimum reads the rule")
	local wave = T.read("bots/lib/systems/wave_watch.lua")
	T.ok(string.find(wave, 'roshan_take_rules").GatherMinimum(', 1, true) ~= nil, "the wave watch's copy of it")
end)

-- #658 item 2, headless game 325 (Radiant: Sniper, Invoker, Magnus, Techies, Io; every Dire hero alive).
-- The finish ramp of the Roshan mode: 0.9 at 80% Roshan HP up to 1.0 at 0 (RemapValClamped(hp, 0.8, 0.0, 0.9, 1.0)).
local function ramp(roshHp)
	return 0.9 + (0.8 - roshHp) / 0.8 * 0.1
end

T.test("committed finish: game 325 t=1920 keeps the call above team roam's 0.95", function()
	local R = rules()
	-- t=1920 `commit-hold group=5 inPit=4 foes=0`; Invoker `called-elsewhere mode=16 modeDesire=0.95 desire=0.90`.
	T.near(ramp(0.79), 0.90, 0.005, "the ramp's 0.90 at 79%")
	local keeps, desire = R.CommitFinishKeeps(true, 5, 0, 242, ramp(0.79))
	T.eq(keeps, true)
	T.eq(desire, R.COMMIT_CALL, "the committed take's own 0.96")
	T.ok(desire > 0.95, "above team roam's special-unit 0.95")
	T.eq(R.COMMIT_CALL, 0.96, "the gather call GetDesire answers")
end)

T.test("committed finish: game 325 t=1925 and t=2056 drops do not fire", function()
	local R = rules()
	-- t=1925: `commit-hold group=5 inPit=2 foes=0`, then every bot `drop why=few-hitters` at roshHp 0.74 (Magnus at
	-- 1190, pulled into team roam).
	T.eq((R.CommitFinishKeeps(true, 5, 0, 1190, ramp(0.74))), true, "few-hitters at 74%")
	-- t=1951: `commit-hold group=3`, every bot `drop why=finish-no-dps` at 0.57 (Invoker at 291).
	T.eq((R.CommitFinishKeeps(true, 3, 0, 291, ramp(0.57))), true, "finish-no-dps at 57%")
	-- t=2056: `commit-hold group=3 inPit=1 foes=0` (5v2 alive), few-hitters at 0.67 with the group at 473-1503.
	T.eq((R.CommitFinishKeeps(true, 3, 0, 1503, ramp(0.67))), true, "the group still walking in")
end)

T.test("committed finish: a low Roshan keeps the ramp's higher answer", function()
	local R = rules()
	local _, desire = R.CommitFinishKeeps(true, 3, 0, 300, ramp(0.1))
	T.near(desire, ramp(0.1), 0.0001, "0.99 at 10%: the ramp, not the floor")
end)

T.test("committed finish: no keep with an enemy hero at the pit, two in the ring, no commit or far away", function()
	local R = rules()
	T.eq((R.CommitFinishKeeps(true, 5, 1, 300, 0.9)), false, "an enemy hero seen at the pit: the old rules decide")
	T.eq((R.CommitFinishKeeps(true, 2, 0, 300, 0.9)), false, "two in the ring")
	T.eq((R.CommitFinishKeeps(false, 5, 0, 300, 0.9)), false, "not committed")
	-- t=1929 Io `drop why=finish-no-dps dist=9324` after a TP to the bottom lane.
	T.eq((R.CommitFinishKeeps(true, 4, 0, 9324, 0.9)), false, "a bot that left the ring")
	T.eq((R.CommitFinishKeeps(true, 4, 0, nil, 0.9)), false, "no distance read")
	T.eq((R.CommitFinishKeeps(true, 4, 0, R.COMMIT_HOLD_RING, 0.9)), true, "the ring's edge counts")
end)

T.test("committed finish wiring: the Roshan mode asks the rule before the two-hitter counts", function()
	local mode = T.read("bots/mode_roshan_generic.lua")
	local ask = string.find(mode, 'roshan_take_rules").CommitFinishKeeps(', 1, true)
		or string.find(mode, "TakeRules.CommitFinishKeeps(", 1, true)
	T.ok(ask ~= nil, "the mode asks CommitFinishKeeps")
	local fewHitters = string.find(mode, '"few-hitters"', 1, true)
	T.ok(fewHitters ~= nil and ask < fewHitters, "before the few-hitters drop")
	T.ok(string.find(mode, "commit-keep why=clear-pit pulled=", 1, true) ~= nil, "its log line")
	T.ok(string.find(mode, "bot._roshCommitGroup = group", 1, true) ~= nil, "the hold's ring count is kept for it")
end)

T.test("special-unit yield: game 325's 0.95 pull waits while the bot stands in a clear committed take", function()
	local R = rules()
	-- t=1920 Invoker `called-elsewhere mode=16 modeDesire=0.95`: a ward out of hitting range (DewardJudge's 0.95).
	T.eq(R.SpecialUnitYields(1919.8, 1920.2, 0.95, "ward"), true, "stamped 0.4 s ago")
	T.eq(R.SpecialUnitYields(1920, 1920, 0.9, nil), true, "another unit's even-fight answer")
	T.eq(R.SpecialUnitYields(1918, 1920, 0.95, "ward"), false, "the stamp is 2 s old: the take no longer holds")
	T.eq(R.SpecialUnitYields(nil, 1920, 0.95, "ward"), false, "no committed take")
	T.eq(R.SpecialUnitYields(1920, 1920, 1.1, "ward"), false, "a ward in hitting range (1.1) still goes")
	T.eq(R.SpecialUnitYields(1920, 1920, 1.25, "ward"), false, "a ward in attack range (1.25) still goes")
	T.eq(R.SpecialUnitYields(1920, 1920, 0.95, "serpent-escape"), false, "the serpent ward escape stays")
	T.eq(R.SpecialUnitYields(1920, 1920, 0, nil), false, "no special unit")
end)

T.test("special-unit yield wiring: the hold stamps the bot and the special units read it", function()
	local mode = T.read("bots/mode_roshan_generic.lua")
	T.ok(string.find(mode, "bot._roshClearPitAt = DotaTime()", 1, true) ~= nil, "the commit hold's stamp")
	local units = T.read("bots/lib/hero/special_units.lua")
	T.ok(string.find(units, "RoshanTakeRules.SpecialUnitYields(", 1, true) ~= nil, "the special units ask the rule")
	T.ok(string.find(units, "commit-keep-unit why=clear-pit", 1, true) ~= nil, "its log line")
end)

-- Decision D3 (goodnight 2027-01-02, #658 items 2 and 7, #594 item 12): the commit timer of a take under 80%.
T.test("commit extend: game 329's take renews its commit before it lapses", function()
	local R = rules()
	-- `commit` for all five at t=1984 (until 2009); t=2001 `commit-keep ... group=5 ... roshHp=0.62`, Roshan seen,
	-- Magnus and Io stepped out and back, Invoker hitting: 8 s left at 2001.
	local until1984 = 1984 + 25
	T.eq((R.CommitExtendLow(true, true, until1984 - 2001.5, 0, 3)), true, "7.5 s left, seen, three hitting")
	T.eq(R.EXTEND_FOR, 10)
	-- The old timer lapsed at 2009 and four bots 189-283 from Roshan dropped `finish-unsafe(pit=1 foes=0)`; renewed at
	-- 2001.5 it runs to 2011.5, and renews again while the take holds.
	T.ok(2001.5 + R.EXTEND_FOR > 2009, "the renewed commit outlives the old lapse")
	T.eq((R.CommitExtendLow(true, true, 7.9, 0, 1)), true, "one hitter is enough")
	T.eq((R.CommitExtendLow(true, true, 2, 4.5, 1)), true, "Roshan seen by the team 4.5 s ago")
end)

T.test("commit extend: no renewal off a finish, without the hold, early, unseen or with nobody hitting", function()
	local R = rules()
	T.eq(select(2, R.CommitExtendLow(false, true, 5, 0, 3)), "not-finishing", "a fresh take above 90%")
	T.eq(select(2, R.CommitExtendLow(nil, true, 5, 0, 3)), "not-finishing")
	T.eq(select(2, R.CommitExtendLow(true, false, 5, 0, 3)), "no-hold", "2 in the ring, or an enemy hero at the pit")
	T.eq(select(2, R.CommitExtendLow(true, true, 8, 0, 3)), "time-left", "8 s or more left: not yet")
	T.eq(select(2, R.CommitExtendLow(true, true, nil, 0, 3)), "time-left", "no timer")
	-- Game 321 t=1803: Roshan walked to the other lair (`seen ... place=walking`); a group left at the pit stops renewing.
	T.eq(select(2, R.CommitExtendLow(true, true, 5, 5.5, 3)), "unseen", "not seen for 5.5 s")
	T.eq(select(2, R.CommitExtendLow(true, true, 5, nil, 3)), "unseen", "no reading")
	T.eq(select(2, R.CommitExtendLow(true, true, 5, 0, 0)), "no-hitter", "standing in the pit, nobody hitting")
	T.eq(select(2, R.CommitExtendLow(true, true, 5, 0, nil)), "no-hitter")
end)

T.test("commit extend wiring: the safety check's commit hold renews the timer and logs it", function()
	local mode = T.read("bots/mode_roshan_generic.lua")
	local hold = string.find(mode, "if TakeRules.CommitGroupHolds(true, group, enemiesInPit) then", 1, true)
	local ask = string.find(mode, "TakeRules.CommitExtendLow(", 1, true)
	local okCommitted = string.find(mode, 'return true, "ok-committed"', 1, true)
	T.ok(hold ~= nil and ask ~= nil and okCommitted ~= nil, "the hold, the rule and the hold's answer")
	T.ok(hold < ask and ask < okCommitted, "inside the committed hold, before it answers")
	T.ok(string.find(mode, "bot._roshCommitUntil = DotaTime() + TakeRules.EXTEND_FOR", 1, true) ~= nil, "the renewal")
	T.ok(string.find(mode, "commit-extend src=low group=", 1, true) ~= nil, "its log line")
	T.ok(string.find(mode, "foesWide=%d near=%d", 1, true) ~= nil, "the commit-hold line's new fields")
end)
