-- bots/lib/systems/lane_wait_still_rules.lua: a laner stands still at its wait spot instead of a new move every
-- 0.3-0.9 s, and a melded Templar Assassin is not moved by the wait (#386 item 3, maintainer live game 122).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_wait_still_rules")
end

T.test("wait still: walk to the spot, stand still once within 100 of it", function()
	local R = rules()
	local act, why = R.Decide({ holding = false, toDest = 400 })
	T.eq(act, "move")
	T.eq(why, "walk")
	T.eq(R.Decide({ holding = false, toDest = 100 }), "still")
	T.eq(R.Decide({ holding = false, toDest = 101 }), "move")
end)

T.test("wait still: while still, a new move only when the spot moved 150+ or the bot was pushed 150+ off", function()
	local R = rules()
	T.eq(R.Decide({ holding = true, shift = 150, moved = 150 }), "still", "the wait spot's jitter does not move it")
	local act, why = R.Decide({ holding = true, shift = 151, moved = 0 })
	T.eq(act, "move")
	T.eq(why, "shift")
	act, why = R.Decide({ holding = true, shift = 0, moved = 151 })
	T.eq(act, "move")
	T.eq(why, "pushed")
end)

T.test("wait still: a leftover attack order (harass hit) is replaced by the wait move, as before", function()
	local R = rules()
	local act, why = R.Decide({ attacking = true, holding = true, shift = 0, moved = 0 })
	T.eq(act, "move")
	T.eq(why, "attack")
	T.eq(R.Decide({ attacking = true, meld = true }), "meld", "a melded attack is her Meld strike: left alone")
end)

T.test("wait still: a melded Templar Assassin gets no wait move at all", function()
	local R = rules()
	T.eq(R.Decide({ meld = true, holding = false, toDest = 900 }), "meld")
	T.eq(R.Decide({ meld = true, holding = true, shift = 500, moved = 500 }), "meld")
end)

T.test("wait still: the end line for a still wait of 1 s or more, at most every 5 s", function()
	local R = rules()
	T.eq(R.ShouldLog(0.9, 10, nil), false, "too short")
	T.eq(R.ShouldLog(1, 10, nil), true)
	T.eq(R.ShouldLog(3, 12, 15), false, "within 5 s of the last line")
	T.eq(R.ShouldLog(3, 15, 15), true)
end)
