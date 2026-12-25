-- bots/lib/systems/push_rules.lua: the first finish arm's lane-front gate lets a low tower in reach on this lane through
-- (PushRules.FinishLaneFrontRefuses; #87 item 149, game 242 t=791-796 and game 237 t=1271).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_windrunner" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test("finish lane-front gate: a low tower in reach on this lane is not refused (game 242 t=791)", function()
	local R = rules()
	-- t=791 Keeper: `finish-tower-check hp=393 why=lane-front front=2908 lane=2` and `finish-tower why=low-in-reach
	-- hp=393 ratio=0.22 dmg5s=670 allies=3 enemies=2 dist=1103 lane=2 tower=goodguys_tower1_mid` the same second.
	local low = R.LowInReach({ attackable = true, hpRatio = 0.22, distance = 1103, enemiesNear = 2, alliesNear = 3 })
	T.ok(low, "Keeper's read is a low tower in reach")
	T.ok(
		not R.FinishLaneFrontRefuses({ frontDist = 2908, glyphOnly = false, lowInReach = low, sameLane = true }),
		"not refused on its own lane"
	)
	T.ok(
		R.FinishLaneFrontRefuses({ frontDist = 2908, glyphOnly = false, lowInReach = low, sameLane = false }),
		"another lane's desire: refused, as Push.FinishExemptArm's lane rule"
	)
	-- Windranger t=794: dist=1154 enemies=0 allies=3; game 237 Techies t=1271: 0.24 at 851.
	T.ok(R.LowInReach({ attackable = true, hpRatio = 0.22, distance = 1154, enemiesNear = 0, alliesNear = 3 }), "WR")
	T.ok(R.LowInReach({ attackable = true, hpRatio = 0.24, distance = 851, enemiesNear = 0, alliesNear = 1 }), "g237")
end)

T.test("finish lane-front gate: the rest as before", function()
	local R = rules()
	local range = R.FINISH_LANE_FRONT_RANGE
	T.ok(R.FinishLaneFrontRefuses({ frontDist = range, lowInReach = false }), "front at the range, not low: refused")
	T.ok(not R.FinishLaneFrontRefuses({ frontDist = range - 1 }), "front near: through")
	T.ok(not R.FinishLaneFrontRefuses({ frontDist = 6392, glyphOnly = true }), "a Glyphed tower: the group counts")
	-- Game 106 A.2: Dire's T4 at 16% with Sniper 346 away on the top lane's desire: still the low-in-reach path's.
	T.ok(
		R.FinishLaneFrontRefuses({ frontDist = 5476, lowInReach = true, sameLane = false }),
		"a low tower of another lane"
	)
	-- Too far or not low: LowInReach says no, so the gate refuses as before.
	T.ok(not R.LowInReach({ attackable = true, hpRatio = 0.3, distance = 800, enemiesNear = 0, alliesNear = 2 }), "hp")
	T.ok(
		not R.LowInReach({ attackable = true, hpRatio = 0.2, distance = 1300, enemiesNear = 0, alliesNear = 2 }),
		"far"
	)
end)
