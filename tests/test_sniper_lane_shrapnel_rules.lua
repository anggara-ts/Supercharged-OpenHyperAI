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

T.test("sniper lane shrapnel: every cast goes on the escape side, his walk added (live game 184)", function()
	local R = rules()
	local shift, aim = R.EscapeAim(400, 0)
	T.eq(aim, "escape", "standing: the escape side, not on him")
	T.eq(shift, R.EscapeShift(400))
	T.ok(shift > 0, "never his own spot")
	shift, aim = R.EscapeAim(400, 20)
	T.eq(aim, "escape", "a few units of drift count as standing")
	shift, aim = R.EscapeAim(400, 120)
	T.eq(aim, "escape-lead", "walking home: his walk is added")
	T.eq(shift, R.EscapeShift(400) + 120)
	shift = R.EscapeAim(400, 1000)
	T.eq(shift, 400 - R.INSIDE_PAD, "a long walk: capped so he still stands inside the circle")
	shift, aim = R.EscapeAim(400, -200)
	T.eq(aim, "escape", "walking toward us: the escape side only")
end)

T.test("sniper lane shrapnel: no second lane cast within the recast gap (live game 184 pairs)", function()
	local R = rules()
	local s = {
		time = 100,
		laning = true,
		ours = 3,
		theirs = 1,
		dist = 900,
		charges = 2,
		manaAfter = 0.7,
		targetHp = 1,
		castHere = false,
		sinceCast = 1.2,
	}
	T.eq(R.Block(s), "recent", "t=95 / 96: the second charge waits")
	s.sinceCast = R.RECAST_GAP + 0.1
	T.eq(R.Block(s), nil)
	s.sinceCast = nil
	T.eq(R.Block(s), nil, "no cast yet")
end)

T.test("sniper fight shrapnel: one charge per target per gap unless he left it toward home (live game 184)", function()
	local R = rules()
	T.eq(R.FightRecastBlocked(nil, false), false, "no earlier cast on him")
	T.eq(R.FightRecastBlocked(1.6, false), true, "10:25: the second cast 1.6 s later on the same hero waits")
	T.eq(R.FightRecastBlocked(1.6, true), false, "he walked out of it toward his fountain: cover the rest of his way")
	T.eq(R.FightRecastBlocked(R.FIGHT_GAP, false), false, "after the gap")
end)
