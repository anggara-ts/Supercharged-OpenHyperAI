-- #15 (game 111, 1:50): bots/lib/systems/tango_give_rules.lua, giving an ally a Tango.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/tango_give_rules")
end

local function state(over)
	local s = {
		allyGotTango = false,
		chargesNow = 3,
		chargesAtStart = 3,
		allyAlive = true,
		allyHasTango = false,
		retreating = false,
		fighting = false,
		dist = 250,
		castRange = 165,
		elapsed = 0.5,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("tango give: an ally is picked only near the give's cast range", function()
	local R = rules()
	-- items.txt item_tango: AbilityCastRange 165 (the give and the tree alike).
	T.eq(R.PickRange(165), 165 + R.PICK_MARGIN, "cast range plus the margin")
	T.ok(R.PickRange(165) < 800, "not the old 800 pick (game 111: Slark from far away)")
	T.eq(R.PickRange(nil), R.CAST_RANGE + R.PICK_MARGIN, "no handle range: the game-data 165")
	T.eq(R.PickRange(0), R.CAST_RANGE + R.PICK_MARGIN, "zero range: the game-data 165")
end)

T.test("tango give: the latch ends as given only when the tango left this bot", function()
	local R = rules()
	T.eq(R.LatchVerdict(state({ chargesNow = 2, allyGotTango = true })), "given", "one charge fewer, ally has it")
	T.eq(R.LatchVerdict(state({ chargesNow = 2 })), "given", "one charge fewer (ally ate it at once)")
	T.eq(R.LatchVerdict(state({ chargesAtStart = 1, chargesNow = 0 })), "given", "last charge given, item gone")
	-- Given wins even when the ally then walked off or the latch ran long.
	T.eq(R.LatchVerdict(state({ chargesNow = 2, dist = 2000, elapsed = 9 })), "given", "given first")
	-- The ally got a single Tango but this bot still has every charge: another bot gave it.
	local verdict, why = R.LatchVerdict(state({ allyGotTango = true }))
	T.eq(verdict, "dropped", "someone else gave")
	T.eq(why, "other-gave", "someone else gave: reason")
end)

T.test("tango give: the latch keeps ordering the give while the ally is near and still needs it", function()
	local R = rules()
	T.eq(R.LatchVerdict(state()), "keep", "near, in time")
	T.eq(R.LatchVerdict(state({ dist = 165 + R.LEASH_MARGIN })), "keep", "at the leash")
	T.eq(R.LatchVerdict(state({ elapsed = R.LATCH_CAP })), "keep", "at the cap")
end)

T.test("tango give: the latch is dropped with a reason", function()
	local R = rules()
	local verdict, why = R.LatchVerdict(state({ allyAlive = false }))
	T.eq(verdict, "dropped", "dead ally")
	T.eq(why, "gone", "dead ally reason")
	verdict, why = R.LatchVerdict(state({ allyHasTango = true }))
	T.eq(why, "has-tango", "ally has a tango of his own")
	verdict, why = R.LatchVerdict(state({ retreating = true }))
	T.eq(why, "retreat", "bot retreats")
	verdict, why = R.LatchVerdict(state({ fighting = true }))
	T.eq(why, "fight", "bot fights a hero")
	verdict, why = R.LatchVerdict(state({ dist = 165 + R.LEASH_MARGIN + 1 }))
	T.eq(why, "far", "ally walked off")
	verdict, why = R.LatchVerdict(state({ elapsed = R.LATCH_CAP + 0.1 }))
	T.eq(verdict, "dropped", "timed out")
	T.eq(why, "override", "other orders kept replacing the give")
end)
