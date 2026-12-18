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

T.test(
	"wait still: a still wait at the wait spot ends for an lh-prep spot, even a close one (live game 170)",
	function()
		local R = rules()
		local act, why =
			R.Decide({ holding = true, heldKind = "wait", kind = "prep", shift = 100, moved = 0, toSpot = 100 })
		T.eq(act, "move", "Sniper stood 150 behind the dying creep's edge")
		T.eq(why, "prep")
		T.eq(
			R.Decide({ holding = true, heldKind = "wait", kind = "wait", shift = 100, moved = 0 }),
			"still",
			"wait: as before"
		)
		T.eq(R.Decide({ holding = true, heldKind = "prep", kind = "wait", shift = 100, moved = 0 }), "still")
	end
)

T.test("wait still: an lh-prep spot holds only within 50 of it", function()
	local R = rules()
	T.eq(R.PREP_SHIFT, 50)
	T.eq(R.Tolerance("prep"), 50)
	T.eq(R.Tolerance("wait"), 150)
	T.eq(R.Tolerance(nil), 150)
	T.eq(R.Decide({ holding = true, heldKind = "prep", kind = "prep", shift = 50, moved = 0, toSpot = 50 }), "still")
	local act, why = R.Decide({ holding = true, heldKind = "prep", kind = "prep", shift = 51, moved = 0, toSpot = 51 })
	T.eq(act, "move")
	T.eq(why, "shift")
	act, why = R.Decide({ holding = true, heldKind = "prep", kind = "prep", shift = 0, moved = 151, toSpot = 151 })
	T.eq(act, "move")
	T.eq(why, "pushed")
	T.eq(R.Decide({ holding = false, kind = "prep", toDest = 50 }), "still")
	act, why = R.Decide({ holding = false, kind = "prep", toDest = 80 })
	T.eq(act, "move", "a wait spot stops at 100; the edge spot at 50")
	T.eq(why, "walk")
	T.eq(R.Decide({ holding = false, kind = "wait", toDest = 80 }), "still")
end)

T.test("wait still: the last move's destination counts only for a move of the same kind (live game 170)", function()
	local src = T.read("bots/lib/systems/lane_wait_still.lua")
	T.ok(src:find("last.kind == kind", 1, true) ~= nil, "a wait move does not stand in for the prep spot")
	T.ok(src:find("kind = kind }", 1, true) ~= nil, "the move remembers its kind")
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

T.test(
	"wait still: the override laning (Bex, Muerta, ...) steps up and stands still like the others (game 133)",
	function()
		local src = T.read("bots/lib/systems/override_generic/mode_laning_generic.lua")
		local from = src:find("local moveLocation = GetLaneFrontLocation", 1, true)
		local idle = src:sub(from)
		idle = idle:sub(1, idle:find("function GetBestLastHitCreep", 1, true) - 1)
		T.ok(idle:find("lane_lh_prep", 1, true) ~= nil, "lh-prep step-up before the idle wait")
		T.ok(idle:find("lane_wait_still", 1, true) ~= nil, "the idle wait goes through lane_wait_still")
		T.ok(idle:find("RandomVector", 1, true) == nil, "no random point (the jitter)")
		T.ok(idle:find("lane_lh_prep", 1, true) < idle:find("lane_wait_still", 1, true), "step-up first")
	end
)
