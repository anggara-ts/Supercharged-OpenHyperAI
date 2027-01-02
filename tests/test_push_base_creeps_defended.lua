-- bots/lib/systems/push_rules.lua: creeps alone at our base with a defender on them keep a running window
-- (PushRules.BaseCreepsDefended), and Roshan waits for the next enemy base building in reach
-- (PushRules.RoshanWaitsForTarget). #405, game 256 90:45-91:07, maintainer decision 2026-12-26 ("go build").
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_magnataur" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("base creeps defended: the game 256 assignment rows keep the window", function()
	local R = rules()
	-- t=5441: `base-assign lane=bot ... wave=7 need=1 assigned=magnataur why=wave`, top and base quiet.
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 1, why = nil, near = 0, need = 0, assigned = 0 },
			{ lane = 3, why = "wave", near = 7, need = 1, assigned = 1 },
			{ lane = "base", why = nil, near = 0, need = 0, assigned = 0 },
		})),
		"true/creeps-defended",
		"t=5441: the bot rim has Magnus"
	)
	-- t=5446 (test/next build, with a later branch's enemy-dead window cap): the bot rim needs nobody (need=0,
	-- assigned=-), the base rim has Magnus.
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 3, why = "wave", near = 4, need = 0, assigned = 0 },
			{ lane = "base", why = "wave", near = 3, need = 1, assigned = 1 },
		})),
		"true/creeps-defended",
		"t=5446: a rim the defence needs nobody on is not open"
	)
	-- The same second on this branch alone (RimNeed gives every threatened rim 1+): the bot rim is open for the second
	-- Magnus moves to the base rim; the grace keeps the window over it.
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 3, why = "wave", near = 4, need = 1, assigned = 0 },
			{ lane = "base", why = "wave", near = 3, need = 1, assigned = 1 },
		})),
		"false/open",
		"t=5446 without the cap: open"
	)
	T.ok(R.CreepsDefendedGrace(5445, 5446), "one second after the last defended read: kept")
	T.ok(not R.CreepsDefendedGrace(5445, 5448), "three seconds after: ends")
	T.ok(not R.CreepsDefendedGrace(nil, 5446), "never defended: ends")
	-- t=5455: the base rim's threat is gone (`wave=1 ... assigned=magnataur why=none`), top is early with no creeps.
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 1, why = "early", near = 0, need = 3, assigned = 0 },
			{ lane = "base", why = nil, near = 1, need = 0, assigned = 1 },
		})),
		"true/creeps-defended",
		"t=5455: the kept bot on the last creep"
	)
	-- t=5454: top is "early" (its wave not there yet, need=3, assigned=-), the base rim has Magnus.
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 1, why = "early", near = 0, need = 3, assigned = 0 },
			{ lane = "base", why = "wave", near = 2, need = 1, assigned = 1 },
		})),
		"true/creeps-defended",
		"t=5454: an early rim with no creeps there yet does not count"
	)
end)

T.test("base creeps defended: heroes or creeps nobody is on still end the window", function()
	local R = rules()
	local covered = { { lane = 3, why = "wave", near = 7, need = 2, assigned = 1 } }
	T.eq(pair(R.BaseCreepsDefended(1, covered)), "false/heroes", "an enemy hero at our base")
	T.eq(
		pair(R.BaseCreepsDefended(0, { { lane = 3, why = "heroes", heroes = 1, near = 7, need = 5, assigned = 5 } })),
		"false/heroes",
		"an enemy hero at a rim"
	)
	T.eq(
		pair(R.BaseCreepsDefended(0, {
			{ lane = 3, why = "wave", near = 7, need = 2, assigned = 1 },
			{ lane = 1, why = "pushed", near = 5, need = 1, assigned = 0 },
		})),
		"false/open",
		"a second rim with creeps and nobody on them"
	)
	T.eq(
		pair(R.BaseCreepsDefended(0, { { lane = "base", why = "ancient-hit", near = 0, need = 1, assigned = 0 } })),
		"false/open",
		"the Ancient hit and nobody there"
	)
	T.eq(
		pair(R.BaseCreepsDefended(0, { { lane = 3, why = nil, near = 2, need = 0, assigned = 0 } })),
		"false/no-rim",
		"creeps the assignment does not see"
	)
	T.eq(
		pair(R.BaseCreepsDefended(0, { { lane = 3, why = nil, heroes = 1, near = 2, need = 0, assigned = 1 } })),
		"false/heroes",
		"a hero seen at a quiet rim"
	)
	T.eq(pair(R.BaseCreepsDefended(0, nil)), "false/no-rim", "no base assignment")
	-- The old rule stays as it was (game 104 fix 5).
	T.eq(R.BaseCreepsEnd({ running = true, ancientHp = 0.85 }), true, "BaseCreepsEnd unchanged")
end)

T.test("roshan waits: the next base building in reach of two of ours", function()
	local R = rules()
	-- t=5457: four of ours 576-949 from Dire's mid melee barracks, Io's team far from the pit.
	local list = {
		{ dist = 576, speed = 330 },
		{ dist = 949, speed = 310 },
		{ dist = 677, speed = 340 },
		{ dist = 851, speed = 300 },
		{ dist = 7000, speed = 350 },
	}
	T.eq(pair(R.ReachDist(list, 2)), "677/340", "the second-nearest hero")
	T.eq(pair(R.ReachDist({ { dist = 900, speed = 300 } }, 2)), "900/300", "one hero alive: that one")
	T.eq(R.ReachDist({}, 2), nil, "nobody alive")
	T.near(R.ReachTake(677, 340, 3), 677 / 340 + 3, 0.01, "walk and fall")
	T.near(R.ReachTake(600, nil, nil), 2 + R.DEAD_HG_TOWER_TIME, 0.01, "unknown speed and damage")
	-- No advantage window runs (it ended at t=5445): the rule does not read it.
	local take = R.ReachTake(677, 340, 3)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 677, respawnLeft = 35, take = take })),
		"true/target-in-reach",
		"t=5457: 35 s left, the barracks next to them"
	)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 1300, respawnLeft = 35, take = 10 })),
		"false/far",
		"over the reach: Roshan goes"
	)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 1300, respawnLeft = 35, take = 10, was = true })),
		"true/target-in-reach",
		"already waiting: kept up to the keep distance"
	)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 1600, respawnLeft = 35, take = 10, was = true })),
		"false/far",
		"past the keep distance"
	)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 600, respawnLeft = 8, take = 12 })),
		"false/short",
		"their first hero is back before it falls"
	)
	T.eq(
		pair(R.RoshanWaitsForTarget({ dist = 600, respawnLeft = nil, take = 12 })),
		"false/no-window",
		"nobody of theirs dead"
	)
	T.eq(pair(R.RoshanWaitsForTarget({ dist = nil, respawnLeft = 35 })), "false/no-target", "no building to hit")
end)
