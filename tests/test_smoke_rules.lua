-- bots/lib/systems/smoke_rules.lua (#12): a push Smoke only for a rotation to another lane.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_rubick" })
	return require(GetScriptDirectory() .. "/lib/systems/smoke_rules")
end

T.test("smoke: a team roam Smoke only for a gank on an enemy hero (#15)", function()
	local R = load()
	-- Live game on 7132d75, t=1871: Dazzle (allies=2) on the watcher rescue walk, no hero target, Huskar farming the
	-- wave beside her. The rescue is named first.
	local ok, why = R.RoamSmokeOk(true, false, false, true, false)
	T.eq(ok, false, "rescue walk")
	T.eq(why, "rescue")
	-- The same think without the rescue: Huskar farming the wave.
	ok, why = R.RoamSmokeOk(false, false, false, true, false)
	T.eq(why, "ally-farming")
	-- Nobody farming, but team roam has no enemy hero (a snipe, a tower creep, a stuck walk).
	ok, why = R.RoamSmokeOk(false, false, false, false, false)
	T.eq(ok, false, "no target")
	T.eq(why, "no-target")
	-- The old skips keep their names: an enemy tower within 2500, an ally pushing.
	T.eq(select(2, R.RoamSmokeOk(false, true, false, false, true)), "tower-near")
	T.eq(select(2, R.RoamSmokeOk(false, false, true, true, true)), "ally-pushing")
	-- A gank: an enemy hero target, no rescue, nobody near pushing or farming.
	ok, why = R.RoamSmokeOk(false, false, false, false, true)
	T.eq(ok, true, "gank")
	T.eq(why, "gank")
	-- A rescue walk never smokes, even with a hero target.
	T.eq((R.RoamSmokeOk(true, false, false, false, true)), false, "rescue beats the target")
end)

T.test("smoke: no push Smoke on the lane the group already stands on", function()
	local R = load()
	-- Game 091, t=930: Rubick on the mid lane walking from the fallen T1 to the T2.
	local ok, why = R.PushSmokeOk(350)
	T.eq(ok, false, "on the lane")
	T.eq(why, "same-lane")
	ok, why = R.PushSmokeOk(3200)
	T.eq(ok, true, "coming from another lane or the jungle")
	T.eq(why, "rotation")
	T.eq((R.PushSmokeOk(nil)), true, "unknown distance: the old rule")
	T.eq((R.PushSmokeOk(R.ON_LANE_DIST)), true, "the boundary counts as off the lane")
end)
