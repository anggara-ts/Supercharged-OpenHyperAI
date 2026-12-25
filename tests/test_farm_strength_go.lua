-- bots/lib/systems/farm_rules.lua: the strength push's close-out clears what a stopped walk home left for the farm
-- pick (FarmRules.StrengthGoClear; mode_farm_generic.lua FarmMode.StrengthGoClear). #405 / #87, game 244 t=3234-3261
-- (Bloodseeker paced 25s between a goal camp in our half and the strength push).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_rules")
end

T.test("window end: a strength-go stop clears the walk-home goal (game 244 t=3234-3236, Bloodseeker)", function()
	local R = rules()
	-- t=3234: the window ended and the walk home took the goal camp 1922,-3975; t=3236: `window-end-withdraw-skip
	-- why=strength-go`, the own-half-only pick still on for about 18s.
	local clear = R.StrengthGoClear({ why = "strength-go", endAt = 3234, goalEndAt = 3234, ownHalfLeft = 18 })
	T.ok(clear ~= nil and clear.goal and clear.ownHalf and not clear.pick, "the goal and the own-half-only pick")
	clear = R.StrengthGoClear({ why = "strength-go", endAt = 3234, goalEndAt = 3234, ownHalfLeft = 18, pickAt = 3240 })
	T.ok(clear ~= nil and clear.pick, "an own-half camp picked since that window end too")
	T.eq(R.StrengthGoClear({ why = "strength-go", endAt = 3234, pickAt = 3100 }), nil, "a pick from before it: left")
	T.eq(
		R.StrengthGoClear({ why = "strength-go", endAt = 3234, goalEndAt = 2900, ownHalfLeft = 0 }),
		nil,
		"an older window end's goal and no own-half window: nothing to clear"
	)
	-- Cleared once, nothing is left: at t=3247 (`window-end-stay why=allies`) the farm pick has no goal to retake.
	T.eq(R.StrengthGoClear({ why = "strength-go", endAt = 3234, ownHalfLeft = 0 }), nil, "after the clear: nothing")
	T.eq(
		R.StrengthGoClear({ why = "allies", endAt = 3234, goalEndAt = 3234, ownHalfLeft = 18 }),
		nil,
		"another stay: the goal stays for the walk"
	)
	clear = R.StrengthGoClear({ why = "outnumber", endAt = 2876, goalEndAt = 2876, ownHalfLeft = 19 })
	T.ok(clear ~= nil and clear.goal and clear.ownHalf, "the base close-out's stay (why=outnumber) clears them too")
	T.eq(R.StrengthGoClear({ why = "strength-go", goalEndAt = 3234 }), nil, "no window end read")
	T.eq(R.StrengthGoClear(nil), nil, "no input")
end)

T.test("window end: the farm mode clears before its camp pick and logs it", function()
	local source = T.read("bots/mode_farm_generic.lua")
	-- The call (tab-indented), not the definition.
	local clearAt = string.find(source, "\tFarmMode.StrengthGoClear()\n", 1, true)
	local pickAt = string.find(source, 'PickCamp(availableCamps, "pick")', clearAt or 1, true)
	T.ok(clearAt ~= nil and pickAt ~= nil, "called in the desire, before the first camp pick after it")
	T.ok(string.find(source, "window-end-goal-clear why=strength-go", 1, true) ~= nil, "the line")
end)
