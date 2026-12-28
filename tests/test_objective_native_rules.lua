-- bots/lib/systems/objective_native_rules.lua: Valve's own lotus pool / wisdom shrine modes on trial (#456).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/objective_native_rules")
end

T.test("objective native: the active mode names the visit kind", function()
	local R = rules()
	T.eq(R.Kind(30, 30, 29), "lotus")
	T.eq(R.Kind(29, 30, 29), "wisdom")
	T.eq(R.Kind(1, 30, 29), nil, "laning")
	T.eq(R.Kind(nil, 30, 29), nil)
end)

T.test("objective native: a visit starts, holds through a short flip, ends after GRACE out of the mode", function()
	local R = rules()
	T.eq(R.Step({ visitKind = nil, kind = "lotus", alive = true, now = 10 }), "enter")
	T.eq(R.Step({ visitKind = nil, kind = nil, alive = true, now = 10 }), nil)
	T.eq(R.Step({ visitKind = nil, kind = "lotus", alive = false, now = 10 }), nil, "dead: no visit")
	T.eq(R.Step({ visitKind = "lotus", kind = "lotus", alive = true, now = 11 }), "keep")
	T.eq(R.Step({ visitKind = "lotus", kind = nil, alive = true, now = 11, leftAt = nil }), "away")
	T.eq(R.Step({ visitKind = "lotus", kind = nil, alive = true, now = 11.5, leftAt = 11 }), "away", "under GRACE")
	local act, why = R.Step({ visitKind = "lotus", kind = nil, alive = true, now = 11 + R.GRACE, leftAt = 11 })
	T.eq(act, "exit")
	T.eq(why, "left")
	act, why = R.Step({ visitKind = "lotus", kind = "wisdom", alive = true, now = 12 })
	T.eq(act, "exit")
	T.eq(why, "switch")
	act, why = R.Step({ visitKind = "wisdom", kind = nil, alive = false, now = 12 })
	T.eq(act, "exit")
	T.eq(why, "dead")
end)

T.test("objective native: the result reads the lotus charges and the XP still needed", function()
	local R = rules()
	T.eq(R.Result("lotus", { lotus = 0 }, { lotus = 1 }), "lotus+1")
	T.eq(R.Result("lotus", { lotus = 2 }, { lotus = 2 }), "none")
	-- Game 173 t=428: Lion took the shrine and levelled up (xp=+174 lvlup=yes).
	T.eq(R.Result("wisdom", { needed = 150, level = 5 }, { needed = 380, level = 6 }), "xp-lvlup")
	T.eq(R.Result("wisdom", { needed = 400, level = 5 }, { needed = 226, level = 5 }), "xp+174")
	T.eq(R.Result("wisdom", { needed = 400, level = 5 }, { needed = 400, level = 5 }), "none")
	T.eq(R.Result("wisdom", nil, nil), "none")
end)

T.test("objective native: general.lua ships the trial off", function()
	-- Unset means off (the switch is read as == true); the local test lineup sets it for a trial game.
	local text = T.read("bots/customize/general.lua")
	T.ok(
		string.find(text, "Customize.LotusWisdom_Native_Trial = true", 1, true) == nil,
		"general.lua does not ship it on"
	)
end)
