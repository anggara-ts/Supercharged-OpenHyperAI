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
