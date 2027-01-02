-- bots/lib/systems/naga_song_rules.lua (#589, game 256): no save Song of the Siren right after an allied hero's
-- ultimate, big area spell or blink lands on the enemies the Song would put to sleep.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_naga_siren" })
	return require(GetScriptDirectory() .. "/lib/systems/naga_song_rules")
end

T.test("naga song rules: which allied casts count", function()
	local R = rules()
	T.eq(R.Kind("earthshaker_echo_slam", true), "ult", "Echo Slam, an ultimate (game 256)")
	T.eq(R.Kind("enigma_black_hole", true), "ult", "any ultimate the handle says is one")
	T.eq(R.Kind("axe_berserkers_call", false), "ult", "Berserker's Call, the listed big area basic spell")
	T.eq(R.Kind("item_blink", false), "blink", "Blink Dagger")
	T.eq(R.Kind("item_overwhelming_blink", false), "blink", "Overwhelming Blink")
	T.eq(R.Kind("item_swift_blink", false), "blink", "Swift Blink")
	T.eq(R.Kind("item_arcane_blink", false), "blink", "Arcane Blink")
	T.eq(R.Kind("invoker_invoke", true), nil, "Invoke is no fight ultimate")
	T.eq(R.Kind("rubick_spell_steal", true), nil, "Spell Steal is no fight ultimate")
	T.eq(R.Kind("earthshaker_fissure", false), nil, "a basic spell")
	T.eq(R.Kind("item_force_staff", false), nil, "another item")
	T.eq(R.Kind(nil, true), nil, "no name")
end)

T.test("naga song rules: a reported spot is a real place", function()
	local R = rules()
	T.ok(R.Placed({ x = 100, y = -200 }), "a spot")
	T.ok(not R.Placed({ x = 0, y = 0 }), "the unset (0,0)")
	T.ok(not R.Placed(nil), "no spot")
	T.ok(not R.Placed({}), "no coordinates")
end)

T.test("naga song rules: skip the save Song after an ally's ultimate or blink", function()
	local R = rules()
	local foes = { { x = 0, y = 0 }, { x = 300, y = 0 } }
	local echo = { at = 100, kind = "ult", spell = "earthshaker_echo_slam", by = "earthshaker", x = 150, y = 100 }
	-- game 256: Echo t=2760, Song t=2762; Echo t=3206, Song t=3207
	local cast, ago = R.SkipFor({ echo }, 102, foes, 1100)
	T.eq(cast, echo, "Echo 2 s ago among the foes")
	T.near(ago, 2, 1e-9, "ago")
	T.eq(R.SkipFor({ echo }, 103.5, foes, 1100), nil, "Echo 3.5 s ago: the window is over")
	local far = { at = 100, kind = "ult", spell = "zuus_thundergods_wrath", by = "zuus", x = 5000, y = 0 }
	T.eq(R.SkipFor({ far }, 101, foes, 1100), nil, "an ultimate cast far from the foes")
	-- game 256: Song t=3526 / Echo t=3528 (the Blink came first)
	local blink = { at = 100, kind = "blink", spell = "item_blink", by = "earthshaker", x = 200, y = 50 }
	T.eq(R.SkipFor({ blink }, 101.5, foes, 1100), blink, "a blink in 1.5 s ago")
	T.eq(R.SkipFor({ blink }, 102.5, foes, 1100), nil, "a blink 2.5 s ago: the window is over")
	T.eq(R.SkipFor({}, 101, foes, 1100), nil, "no allied cast")
	T.eq(R.SkipFor({ echo }, 99, foes, 1100), nil, "a cast stamped after now does not count")
	local newer = { at = 101, kind = "blink", spell = "item_blink", by = "earthshaker", x = 0, y = 100 }
	local pick, pickAgo = R.SkipFor({ echo, newer }, 101.5, foes, 1100)
	T.eq(pick, newer, "the newest cast is named")
	T.near(pickAgo, 0.5, 1e-9, "its ago")
end)

T.test("naga song rules: the low ally's own cast does not block his save", function()
	local R = rules()
	local foes = { { x = 0, y = 0 }, { x = 300, y = 0 } }
	-- a low Lifestealer blinks out (landing still inside the level 3 Song radius) or Infests
	local blinkOut = { at = 100, kind = "blink", spell = "item_blink", by = "life_stealer", x = 1200, y = 0 }
	T.eq(R.SkipFor({ blinkOut }, 101, foes, 1350, "life_stealer"), nil, "his own blink: the save Song may go")
	T.eq(R.SkipFor({ blinkOut }, 101, foes, 1350, "dazzle"), blinkOut, "another ally's blink still blocks it")
	local echo = { at = 100, kind = "ult", spell = "earthshaker_echo_slam", by = "earthshaker", x = 100, y = 0 }
	T.eq(R.SkipFor({ blinkOut, echo }, 101, foes, 1350, "life_stealer"), echo, "the Echo still counts")
end)

T.test("naga song rules: old casts are dropped", function()
	local R = rules()
	local casts = {
		{ at = 100, kind = "ult" },
		{ at = 100, kind = "blink" },
		{ at = 97, kind = "ult" },
	}
	local kept = R.Prune(casts, 102.5)
	T.eq(#kept, 1, "only the ultimate 2.5 s ago stays")
	T.eq(kept[1], casts[1], "the kept one")
	T.eq(#R.Prune(nil, 100), 0, "no list")
end)

T.test("naga song rules: no save Song while our team holds the enemies (Black Hole without a blink)", function()
	local R = rules()
	T.ok(R.FoesHeld(2, 1), "two foes, one in a Black Hole")
	T.ok(R.FoesHeld(4, 2), "four foes, two held")
	T.ok(not R.FoesHeld(3, 1), "three foes, one stunned: the save Song may go")
	T.ok(not R.FoesHeld(2, 0), "nobody held")
	T.ok(not R.FoesHeld(nil, 1), "no count")
end)

T.test("naga song rules: when the Song ends early", function()
	local R = rules()
	local save = { at = 100, reason = "save" }
	local echo = { at = 101, kind = "ult", spell = "earthshaker_echo_slam", by = "earthshaker", x = 0, y = 0 }
	T.eq(
		R.EndWhy(save, { now = 101, allyCast = echo }),
		"ally-spell",
		"an ally's ultimate into the sleepers ends it at once"
	)
	T.eq(
		R.EndWhy({ at = 100, reason = "ambush" }, { now = 100.5, allyCast = echo }),
		"ally-spell",
		"also an ambush Song"
	)
	T.eq(R.EndWhy(save, { now = 101, allyHp = 0.9, allyFoeDist = 2000 }), nil, "a save Song runs 2 s first")
	T.eq(R.EndWhy(save, { now = 103, allyHp = 0.65, allyFoeDist = 400 }), "save-healed", "the ally is healed")
	T.eq(R.EndWhy(save, { now = 103, allyHp = 0.2, allyFoeDist = 1300 }), "save-away", "the ally got away")
	T.eq(R.EndWhy(save, { now = 103, allyHp = 0.2, allyFoeDist = 500 }), nil, "still low and near: keep it")
	T.eq(R.EndWhy(save, { now = 103 }), nil, "the ally is dead or unseen: keep it")
	T.eq(
		R.EndWhy({ at = 100, reason = "escape" }, { now = 104, allyHp = 0.9, allyFoeDist = 2000 }),
		nil,
		"her escape Song is not ended for an ally"
	)
	T.eq(R.EndWhy(nil, { now = 104 }), nil, "no Song")
end)

T.test("naga song rules: no enemy seen is no distance (game 272)", function()
	local R = rules()
	-- Game 272 t=5352: the save Song for Naga herself (hp 0.18 at t=5350, foes=2) ended 2.0 s in as save-away with
	-- foeDist=99999 sleepers=0: the sleeping enemies are invulnerable and the old list dropped them.
	T.eq(R.NearestFoeDist(100, 100, {}), nil, "empty list: no distance")
	T.eq(R.NearestFoeDist(nil, 100, { { x = 0, y = 0 } }), nil, "no ally spot")
	T.near(R.NearestFoeDist(0, 0, { { x = 300, y = 400 }, { x = 1200, y = 0 } }), 500, 0.01, "nearest of two")
	local save = { at = 5350, reason = "save" }
	T.eq(
		R.EndWhy(save, { now = 5352, allyHp = 0.24, allyFoeDist = R.NearestFoeDist(0, 0, {}) }),
		nil,
		"no enemy seen: the save Song keeps running"
	)
	T.eq(
		R.EndWhy(save, { now = 5352, allyHp = 0.24, allyFoeDist = R.NearestFoeDist(0, 0, { { x = 1300, y = 0 } }) }),
		"save-away",
		"a sleeper 1300 away: she got away"
	)
	T.eq(R.SLEEP_MODIFIER, "modifier_naga_siren_song_of_the_siren", "the sleep modifier")
end)
