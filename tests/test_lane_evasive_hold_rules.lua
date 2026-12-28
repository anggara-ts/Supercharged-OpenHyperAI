-- bots/lib/systems/lane_evasive_hold_rules.lua: next to our tower a ready last hit keeps laning above Valve's evasive
-- maneuvers for one swing (#71, game 173).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_evasive_hold_rules")
end

-- Game 173 t=407: Sniper at 73-79% HP under our mid T1, one enemy hero near, laning 0.30.
local function facts(over)
	local f = {
		raw = 0.30,
		time = 407,
		hp = 0.75,
		heroes = 1,
		position = 2,
		inHeroReach = false,
		inTower = true,
		ready = true,
		retreating = false,
		burstBack = false,
		holdAge = nil,
	}
	for key, value in pairs(over or {}) do
		f[key] = value
	end
	return f
end

T.test("evasive hold: ready creep - our hit, or the tower's shot plus our hit, kills it", function()
	local R = rules()
	T.eq(R.Ready(60, 62, 0), true, "our hit alone")
	-- t=407: creep-hp=135 tower=90 hit=62 -> 152 >= 135.
	T.eq(R.Ready(135, 62, 90), true, "tower shot plus our hit")
	T.eq(R.Ready(135, 62, 0), false, "tower not on it")
	T.eq(R.Ready(160, 62, 90), false, "two of our hits away")
	T.eq(R.Ready(50, 0, 90), false, "no hit read")
end)

T.test("evasive hold: lifts the game 173 case above evasive maneuvers", function()
	local R = rules()
	local desire, why = R.Lift(facts())
	T.eq(why, "hold")
	T.ok(desire > 0.40, "above evasive maneuvers' 0.40")
	T.eq(desire, R.HOLD_DESIRE)
	-- Still inside the swing on the same creep.
	T.eq(R.Lift(facts({ holdAge = 1.0 })), R.HOLD_DESIRE)
end)

T.test("evasive hold: does not lift outside its case", function()
	local R = rules()
	local cases = {
		{ { raw = 0.56 }, "high" },
		{ { raw = 0.05 }, "gate" },
		{ { raw = 0.1 }, "gate" },
		{ { time = 601 }, "time" },
		{ { inTower = false }, "tower" },
		{ { ready = false }, "creep" },
		{ { hp = 0.35 }, "hp" },
		{ { heroes = 2 }, "heroes" },
		{ { retreating = true }, "retreat" },
		{ { burstBack = true }, "retreat" },
		{ { holdAge = R.HOLD_SECS + 0.1 }, "done" },
	}
	for _, case in ipairs(cases) do
		local desire, why = R.Lift(facts(case[1]))
		T.eq(desire, nil, case[2])
		T.eq(why, case[2])
	end
end)

T.test("evasive hold: the API module loads", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local X = require(GetScriptDirectory() .. "/lib/systems/lane_evasive_hold")
	T.eq(type(X.Desire), "function")
	T.eq(X.Desire(GetBot(), 0.6, {}), 0.6, "a high desire passes through")
	T.eq(X.Desire(GetBot(), 0.05, {}), 0.05, "a gate passes through")
end)

T.test("evasive hold: game 175 - only a core, and not inside an enemy hero's reach", function()
	local R = rules()
	local desire, why = R.Lift(facts({ position = 5 }))
	T.eq(desire, nil)
	T.eq(why, "support")
	desire, why = R.Lift(facts({ inHeroReach = true }))
	T.eq(desire, nil)
	T.eq(why, "reach")
	T.eq(R.Lift(facts({ position = 1 })), R.HOLD_DESIRE, "a safelane core out of reach still holds")
end)
