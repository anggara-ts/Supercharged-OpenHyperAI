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

-- One aim for every Shrapnel on a hero (maintainer, live game 187: "why not all sharpnel aim for escape path? except
-- when there is team fight that hold enemies on place"). Geometry: he stands at 0,0, his fountain is east, we are west.
local HERE = { x = 0, y = 0 }
local FOUNTAIN = { x = 10000, y = 0 }
local BOT = { x = -977, y = 0 }

T.test("shrapnel aim: held (him, or 2+ held heroes) beats his walk", function()
	local R = rules()
	T.eq(R.AimKind({ held = true, moved = 400, towardCos = -1 }), "held", "stunned / rooted / channelling: on him")
	T.eq(R.AimKind({ held = false, heldOthers = 2, moved = 400, towardCos = -1 }), "held", "a team fight holds two")
	T.eq(
		R.AimKind({ held = false, heldOthers = 1, moved = 400, towardCos = -1 }),
		"escape",
		"one other held: not a hold"
	)
	local x, y, aim, shift = R.AimCentre("held", HERE, { x = 400, y = 0 }, FOUNTAIN, 400, BOT, 1800)
	T.eq(aim, "held")
	T.eq(shift, 0)
	T.ok(x == 0 and y == 0, "on him")
end)

T.test("shrapnel aim: a fleeing target gets his escape path, not his back (live game 187, 10:00)", function()
	local R = rules()
	-- 330 move speed over cast point + damage delay (0.3 + 1.2 s): 495 toward his fountain, away from us.
	local ahead = { x = 495, y = 0 }
	T.eq(R.AimKind({ held = false, moved = 495, towardCos = -1 }), "escape")
	local x, y, aim, shift = R.AimCentre("escape", HERE, ahead, FOUNTAIN, 400, BOT, 1800)
	T.eq(aim, "escape-lead")
	T.ok(shift >= 495 - 400, "at least his walk less the radius ahead: " .. shift)
	T.ok(shift <= 400 - R.INSIDE_PAD, "he still stands inside it")
	T.ok(x > 0 and math.abs(y) < 1, "toward his fountain")
	-- Standing still: the escape side, no lead.
	T.eq(R.AimKind({ held = false, moved = 0 }), "escape")
	local standing = { R.AimCentre("escape", HERE, HERE, FOUNTAIN, 400, BOT, 1800) }
	T.eq(standing[3], "escape")
	T.near(standing[4], 400 * R.ESCAPE_SHARE, 0.01)
end)

T.test("shrapnel aim: a chaser walking at us gets it along his walk", function()
	local R = rules()
	-- He walks west, toward us, 495 in the lead time.
	local ahead = { x = -495, y = 0 }
	T.eq(R.AimKind({ held = false, moved = 495, towardCos = 1 }), "chase")
	T.eq(R.AimKind({ held = false, moved = 495, towardCos = 0.2 }), "escape", "walking across, not at us")
	local x, _, aim, shift = R.AimCentre("chase", HERE, ahead, FOUNTAIN, 400, BOT, 1800)
	T.eq(aim, "chase")
	T.eq(shift, 400 - R.INSIDE_PAD, "as far along his walk as keeps him inside")
	T.ok(x < 0, "between him and us")
end)

T.test("shrapnel aim: the centre stays within cast range, never past him", function()
	local R = rules()
	local ahead = { x = 495, y = 0 }
	local _, _, _, shift = R.AimCentre("escape", HERE, ahead, FOUNTAIN, 400, BOT, 1100)
	T.near(shift, 123, 0.5)
	local outOfRange = { R.AimCentre("escape", HERE, ahead, FOUNTAIN, 400, { x = -1900, y = 0 }, 1800) }
	T.eq(outOfRange[4], 0, "he is out of range: his own spot")
end)

T.test("shrapnel reserve: creep and neutral casts keep one charge (#629)", function()
	local R = rules()
	T.eq(R.ReserveBlocked(3), false, "all three up")
	T.eq(R.ReserveBlocked(2), false, "two up: the cast leaves one")
	T.eq(R.ReserveBlocked(1), true, "the last charge stays for an escape")
	T.eq(R.ReserveBlocked(0), true, "none up")
	T.eq(R.ReserveBlocked(nil), true, "count unknown: as Block does")
end)

T.test("objective shrapnel: Roshan and Tormentor keep one charge and go one at a time (#629)", function()
	local R = rules()
	-- Game file npc_dota_hero_sniper.txt (client of 2026-12-11), through game_values.lua: duration 10, damage_delay 1.2.
	T.eq(R.DURATION, 10)
	T.eq(R.DAMAGE_DELAY, 1.2)
	T.near(R.OBJECTIVE_COVER, 11.5, 0.001, "cast point 0.3 + damage_delay 1.2 + duration 10")
	T.eq(R.ObjectiveBlock(3, nil, nil, 400), nil, "first cast, all charges up")
	T.eq(R.ObjectiveBlock(2, nil, nil, 400), nil, "two up: the cast leaves one")
	T.eq(R.ObjectiveBlock(1, nil, nil, 400), "reserve", "the last charge stays (an enemy can come into the pit)")
	T.eq(R.ObjectiveBlock(nil, nil, nil, 400), "reserve", "count unknown")
	T.eq(R.ObjectiveBlock(3, 5, 0, 400), "covered", "the first area still covers him")
	T.eq(R.ObjectiveBlock(3, 11.4, 380, 400), "covered", "just before it ends, inside the radius")
	T.eq(R.ObjectiveBlock(3, 11.6, 0, 400), nil, "the first area is over: the next one in serial")
	T.eq(R.ObjectiveBlock(3, 5, 450, 400), nil, "he walked out of the first circle")
	T.eq(R.ObjectiveBlock(1, 20, 0, 400), "reserve", "the reserve holds after the area ends too")
end)
