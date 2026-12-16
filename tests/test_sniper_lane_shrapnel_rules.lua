-- bots/lib/systems/sniper_lane_shrapnel_rules.lua: Sniper's Shrapnel on the enemy laner while our wave wins (#71, live
-- game 173).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/sniper_lane_shrapnel_rules")
end

local function ok(over)
	local s = {
		time = 200,
		laning = true,
		ours = 4,
		theirs = 1,
		dist = 900,
		charges = 3,
		manaAfter = 0.7,
		targetHp = 1,
		castHere = false,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("lane shrapnel: winning wave reads", function()
	local R = rules()
	T.eq(R.Winning(4, 2), true, "two more")
	T.eq(R.Winning(3, 2), false, "one more")
	T.eq(R.Winning(2, 1), true, "his wave nearly gone")
	T.eq(R.Winning(1, 0), false, "ours too few")
	T.eq(R.Winning(0, 0), false, "no creeps")
end)

T.test("lane shrapnel: gates", function()
	local R = rules()
	T.eq(R.Block(ok()), nil, "cast")
	T.eq(R.Block(ok({ laning = false })), "mode")
	T.eq(R.Block(ok({ time = 600 })), "time")
	T.eq(R.Block(ok({ ours = 3, theirs = 3 })), "wave")
	T.eq(R.Block(ok({ dist = 1801 })), "range")
	T.eq(R.Block(ok({ charges = 1 })), "charges", "keep one charge")
	local unknown = ok()
	unknown.charges = nil -- pairs() skips a nil in the overrides table
	T.eq(R.Block(unknown), "charges", "unknown charges")
	T.eq(R.Block(ok({ manaAfter = 0.4 })), "mana")
	T.eq(R.Block(ok({ manaAfter = 0.4, targetHp = 0.5 })), nil, "low target: mana kept rule lifted")
	T.eq(R.Block(ok({ castHere = true })), "spot")
	T.eq(R.MaxLead(400), 300)
end)

T.test("sniper lane shrapnel: the escape shift keeps him inside the circle", function()
	local R = rules()
	T.ok(R.EscapeShift(400) < 400, "he stands inside the area")
	T.ok(R.EscapeShift(400) >= 150, "far enough toward his fountain to cover his walk back")
end)
