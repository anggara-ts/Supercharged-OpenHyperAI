-- TempoRules.BaseTowerCost (#316, games 096 and 099): with two enemy heroes alive or fewer, the base towers and the
-- Ancient come before the barracks. TempoRules.FillerCost: the fillers never while a T4 stands. Its own file so it
-- merges next to other PRs that add tempo_rules tests.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	return require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
end

T.test("base towers before barracks with two enemies alive or fewer (games 096, 099)", function()
	local R = rules()
	-- Game 096 30:30-30:57: four Dire heroes dead (alive=5/1); the bots hit barracks at cost 0-0.1 over a T4 at 1.8.
	T.eq(R.BaseTowerCost(1.8, 1), R.BASE_FIRST_COST, "one alive: the T4 first")
	T.eq(R.BaseTowerCost(1.8, 0), R.BASE_FIRST_COST, "a wipe")
	-- Game 099 40:25: alive=5/2, the bots walked 1700 to the top melee barracks and left the T4 at 744 HP.
	T.eq(R.BaseTowerCost(1.8, 2), R.BASE_FIRST_COST, "two alive: the T4 first")
	T.ok(R.BASE_FIRST_COST < 0, "below the ranged barracks (0)")
	T.eq(R.BaseTowerCost(1.8, 3), 1.8, "three alive: barracks first, as before")
	T.eq(R.BaseTowerCost(1.8, nil), 1.8, "unknown count")
end)

T.test("a hurt hero or an even count keeps the barracks first (#324's window keeps hurt heroes on the push)", function()
	local R = rules()
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5), R.BASE_FIRST_COST, "healthy, 5v1")
	T.eq(R.BaseTowerCost(1.8, 1, 0.3, 5), 1.8, "30% HP: the T4 would shoot him")
	T.eq(R.BaseTowerCost(1.8, 2, 0.8, 2), 1.8, "2v2 is no wipe")
	T.eq(R.BaseTowerCost(1.8, 2, 0.8, 3), R.BASE_FIRST_COST, "3v2")
end)

T.test("fillers never while a T4 stands, after the Ancient once both fell (game 099)", function()
	local R = rules()
	T.eq(R.FillerCost(true), math.huge, "a T4 stands (Glyphed or out of range too)")
	local cost = R.FillerCost(false)
	-- Game 099 t=2700: a filler 663 away cost 2 + 0.35 * 663 / 2000 = 2.12, the T4 2549 away 1.8 + 0.45 = 2.25.
	-- The Ancient's worst case: 1.8 + 0.35 * 2600 / 2000 + 0.2 * 15000 / 2500 = 3.46.
	T.ok(cost < math.huge, "both T4s down: a filler can be picked")
	T.ok(cost > 1.8 + 0.35 * 2600 / 2000 + 0.2 * 15000 / 2500, "above the Ancient at any distance")
end)

-- Game 100 35:21-36:08: four Dire heroes dead (alive=1); the bots left the top melee barracks (hit from t=2098) for a
-- T4 at t=2121 that read hp=1299 dmg5s=1011 at 2157; the window closed at 2168 with both T4s up.
T.test("base-first only when the window covers both T4s at the measured damage (#316, game 100)", function()
	local R = rules()
	-- Both T4s nearly full (2 x 2500 here; the rule reads the real HP in game) at 1011 per 5s: about 31s with the walk.
	local fits, need, why = R.BaseFirstFits(5000, 1011, 20, true)
	T.eq(fits, false, "a 20s window is too short")
	T.eq(why, "short")
	T.ok(need > 20, "need: " .. tostring(need))
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, fits), 1.8, "the barracks keep their place")
	fits, need, why = R.BaseFirstFits(5000, 1011, 45, true)
	T.eq(fits, true, "45s covers both T4s")
	T.eq(why, "fits")
	T.near(need, 5000 / (1011 / 5) + R.BASE_FIRST_WALK, 0.001, "HP over the damage per second, plus the walk")
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, fits), R.BASE_FIRST_COST, "the T4 first")
	-- No damage read: a barracks that took hits is kept; with none hit, the T4 first as before (games 096, 099).
	T.eq(R.BaseFirstFits(5000, 0, 45, true), false, "unmeasured, a barracks hit")
	T.eq(select(3, R.BaseFirstFits(5000, nil, 45, true)), "unmeasured")
	T.eq(R.BaseFirstFits(5000, 0, 45, false), true, "unmeasured, no barracks hit")
	T.eq(R.BaseFirstFits(5000, 1011, nil, true), false, "no window, a barracks hit")
	T.eq(R.BaseFirstFits(0, 0, nil, true), true, "nothing left to take")
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, nil), R.BASE_FIRST_COST, "not checked: as before")
end)
