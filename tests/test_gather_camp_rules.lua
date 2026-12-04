-- bots/lib/systems/gather_camp_rules.lua (wait-camp clear gates, #229).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_dazzle" })
	return require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")
end

T.test("radius and at-wait defaults", function()
	local R = rules()
	T.eq(R.RADIUS, 1000, "RADIUS")
	T.eq(R.AT_WAIT, 300, "AT_WAIT")
	T.eq(R.EMPTY_TTL, 60, "EMPTY_TTL")
end)

T.test("ShouldClear: wait at spot", function()
	local R = rules()
	local ok, why = R.ShouldClear({ ready = false, safe = true, atWait = true, alreadyClearing = false })
	T.eq(ok, true, "clear")
	T.eq(why, "wait", "why")
end)

T.test("ShouldClear: already clearing while a step past the wait ring", function()
	local R = rules()
	local ok, why = R.ShouldClear({ ready = false, safe = true, atWait = false, alreadyClearing = true })
	T.eq(ok, true, "clear")
	T.eq(why, "wait", "why")
end)

T.test("ShouldClear: still walking to the rally", function()
	local R = rules()
	local ok, why = R.ShouldClear({ ready = false, safe = true, atWait = false, alreadyClearing = false })
	T.eq(ok, false, "clear")
	T.eq(why, "walking", "why")
end)

T.test("ShouldClear: ready to commit skips camp", function()
	local R = rules()
	local ok, why = R.ShouldClear({ ready = true, safe = true, atWait = true, alreadyClearing = true })
	T.eq(ok, false, "clear")
	T.eq(why, "ready", "why")
end)

T.test("ShouldClear: unsafe gather skips camp", function()
	local R = rules()
	local ok, why = R.ShouldClear({ ready = false, safe = false, atWait = true, alreadyClearing = false })
	T.eq(ok, false, "clear")
	T.eq(why, "unsafe", "why")
end)
