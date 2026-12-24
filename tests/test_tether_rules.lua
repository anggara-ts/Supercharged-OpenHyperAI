-- bots/lib/systems/tether_rules.lua (#47): when a tethered Io follows its ally, and how a tether ended.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/tether_rules")
end

T.test("tether: the radius and the follow point come from the game file", function()
	local R = load()
	-- npc_dota_hero_wisp.txt wisp_tether radius 1000 (MAX TETHER DISTANCE).
	T.eq(R.RADIUS, 1000)
	T.eq(R.FOLLOW_AT, 800)
	local Relocate = require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
	T.ok(R.FOLLOW_AT <= Relocate.TETHER_SAFE, "Io stays where the Relocate save can still be cast")
end)

T.test("tether: no follow inside the limit, so the mode's attack runs (live note 2026-12-24)", function()
	local R = load()
	-- The live game: Io hovered at 650-663 from Bloodseeker, walked back on every think, and never hit.
	for _, dist in ipairs({ 300, 651, 663, 760 }) do
		local action, why = R.FollowDecision({ dist = dist, soon = dist })
		T.eq(action, "stay", "dist " .. dist)
		T.eq(why, "room", "dist " .. dist)
	end
end)

T.test("tether: follow at the break risk", function()
	local R = load()
	local action, why, limit = R.FollowDecision({ dist = 800, soon = 800 })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
	T.eq(limit, 800)
	action, why = R.FollowDecision({ dist = 950, soon = 900 })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
end)

T.test("tether: an ally walking away is followed before the gap reaches the limit", function()
	local R = load()
	-- Io at 650 attacking; the ally walks off at 400 move speed: 200 farther in the 0.5s lookahead.
	local action, why = R.FollowDecision({ dist = 650, soon = 850 })
	T.eq(action, "follow")
	T.eq(why, "moving-away")
	-- The ally standing still (hitting creeps): no follow at the same gap.
	action = R.FollowDecision({ dist = 650, soon = 650 })
	T.eq(action, "stay")
	-- The ally coming back toward Io: no follow either.
	action = R.FollowDecision({ dist = 780, soon = 600 })
	T.eq(action, "stay")
	-- No lookahead known: the distance alone decides.
	action = R.FollowDecision({ dist = 700 })
	T.eq(action, "stay")
end)

T.test("tether: a Relocate under way keeps the old 650", function()
	local R = load()
	local action, why, limit = R.FollowDecision({ dist = 700, soon = 700, relocating = true })
	T.eq(action, "follow")
	T.eq(why, "break-risk")
	T.eq(limit, 650)
	action = R.FollowDecision({ dist = 600, soon = 600, relocating = true })
	T.eq(action, "stay")
end)

T.test("tether: past the radius is the latch or a dropping tether, not a chase", function()
	local R = load()
	-- The live game: follow lines at 1203-1551 right after casts from range (latch_distance 700 pulls Io in) and at
	-- 9368-13165 (the ally far away, the tether about to drop).
	for _, dist in ipairs({ 1001, 1543, 9368, 13165 }) do
		local action, why = R.FollowDecision({ dist = dist, soon = dist })
		T.eq(action, "stay", "dist " .. dist)
		T.eq(why, "beyond", "dist " .. dist)
	end
end)

T.test("tether: how a tether ended", function()
	local R = load()
	T.eq(R.EndWhy({ own = true, ioAlive = true, allyAlive = true, dist = 950 }), "own")
	T.eq(R.EndWhy({ unseen = true, ioAlive = true, allyAlive = true, dist = 500 }), "unseen")
	T.eq(R.EndWhy({ ioAlive = false, allyAlive = true, dist = 500 }), "io-dead")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = false, dist = 500 }), "ally-dead")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = true, dist = 990 }), "range")
	T.eq(R.EndWhy({ ioAlive = true, allyAlive = true, dist = 400 }), "other")
end)
