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

-- #404 (game 121 live, 76:52): Dire held 1,741-2,611 from the pit with grouped 2/5, min 4, and never cleared a camp.
T.test("Waiting: holding outside the pit while the group forms clears a camp", function()
	local R = rules()
	for _, pitDist in ipairs({ 1741, 1863, 2611 }) do
		local waiting, waitWhy =
			R.Waiting({ rallyDist = pitDist - 900, pitDist = pitDist, moved = 40, grouped = 2, minimum = 4 })
		T.eq(waiting, true, "waiting at " .. pitDist)
		T.eq(waitWhy, "hold", "why at " .. pitDist)
		local ok, why = R.ShouldClear({ ready = false, safe = true, atWait = waiting, alreadyClearing = false })
		T.eq(ok, true, "clear at " .. pitDist)
		T.eq(why, "wait", "clear why at " .. pitDist)
	end
end)

T.test("Waiting: still moving, too far, unknown motion or group complete is walking", function()
	local R = rules()
	local base = { rallyDist = 900, pitDist = 1800, moved = 40, grouped = 2, minimum = 4 }
	local function with(key, value)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		s[key] = value
		return s
	end
	T.eq(R.Waiting(base), true, "base holds")
	T.eq(R.Waiting(with("moved", 300)), false, "moving")
	T.eq(R.Waiting(with("moved", nil)), false, "no motion sample yet")
	T.eq(R.Waiting(with("pitDist", 3000)), false, "far from the pit")
	T.eq(R.Waiting(with("grouped", 4)), false, "group complete: it goes in")
	local waiting, why = R.Waiting(with("rallyDist", 200))
	T.eq(waiting, true, "at the rally")
	T.eq(why, "rally", "rally why")
end)

T.test("CampInReach: near the wait spot or pit, never past the group ring", function()
	local R = rules()
	-- Game 121: camp 3392,-1408 is ~1,470 from the Dire pit and ~300 from the hold spot.
	T.eq(R.CampInReach(301, 1467), true, "hold-spot camp")
	T.eq(R.CampInReach(1400, 900), true, "camp near the pit")
	T.eq(R.CampInReach(800, 2500), false, "camp outside the group ring")
	T.eq(R.CampInReach(800, nil), true, "no pit: radius of the spot")
	T.eq(R.CampInReach(1200, nil), false, "no pit: too far")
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
