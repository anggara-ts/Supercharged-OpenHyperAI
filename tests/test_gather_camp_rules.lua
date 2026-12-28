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
	local _, why = R.CampInReach(800, 1700)
	T.eq(why, "ring", "a farmer there would stand outside the group ring")
end)

-- #404 (game 131 live 28:35): the Dire bots held 1,809-1,950 from the pit, outside the old 1800 ring, so each counted a
-- different group and Keeper committed alone. The ring now holds them, and a camp farmer stays inside it.
T.test("GROUP_RING: the hold and the camp farmers count as grouped", function()
	local R = rules()
	for _, dist in ipairs({ 1809, 1815, 1924, 1950 }) do
		T.ok(dist <= R.GROUP_RING, "grouped at " .. dist)
	end
	T.eq(R.CAMP_PIT_MAX + R.CAMP_STANDOFF, R.GROUP_RING, "camp limit + standoff = ring")
	T.ok(1467 <= R.CAMP_PIT_MAX, "game 131 camp 3392,-1408 stays allowed")
end)

-- #404 (game 131 live 27:20): Templar Assassin held at 3336,-607 (1,894 from the pit) and logged no-camp, while Huskar
-- and Dazzle cleared camp 3392,-1408 (803 from her, 1,467 from the pit) at t=1655-1663.
T.test("MarkedEmpty: a mark ends at the next neutral spawn", function()
	local R = rules()
	local held, left = R.MarkedEmpty(1600 + R.EMPTY_TTL, 1651)
	T.eq(held, false, "marked at 1600: the camp respawned at 1620")
	T.eq(left, 0, "nothing left")
	held, left = R.MarkedEmpty(1625 + R.EMPTY_TTL, 1651)
	T.eq(held, true, "marked at 1625: empty until 1680")
	T.eq(left, 29, "left until the spawn")
	T.eq((R.MarkedEmpty(1625 + R.EMPTY_TTL, 1681)), false, "after the spawn")
	T.eq((R.MarkedEmpty(nil, 1651)), false, "no mark")
end)

T.test("CampReject: game 131 Templar Assassin's camp and why it is skipped", function()
	local R = rules()
	local calls = 0
	local function seen(value)
		return function()
			calls = calls + 1
			return value
		end
	end
	local base = {
		spotDist = 803,
		pitDist = 1467,
		ancient = false,
		emptyMark = nil,
		now = 1651,
		allyClearing = false,
		enemySeen = seen(false),
		enemyCamp = false,
	}
	local function with(key, value)
		local c = {}
		for k, v in pairs(base) do
			c[k] = v
		end
		c[key] = value
		return c
	end
	T.eq(R.CampReject(base), nil, "in reach, nothing against it: taken")
	T.eq(R.CampReject(with("emptyMark", 1625 + R.EMPTY_TTL)), "empty", "own empty mark from this minute")
	local ally = with("emptyMark", 1625 + R.EMPTY_TTL)
	ally.allyClearing = true
	T.eq(R.CampReject(ally), nil, "an ally clearing it overrides the mark")
	T.eq(R.CampReject(with("emptyMark", 1600 + R.EMPTY_TTL)), nil, "a mark from before the 27:00 spawn")
	calls = 0
	T.eq(R.CampReject(with("ancient", true)), "ancient", "ancient camp")
	T.eq(calls, 0, "the enemy check is not run for a rejected camp")
	T.eq(R.CampReject(with("enemySeen", seen(true))), "enemy-seen", "enemy seen near it")
	T.eq(R.CampReject(with("enemyCamp", true)), "enemy-camp", "enemy camp")
	T.eq(R.CampReject(with("pitDist", 1700)), "ring", "too far from the pit")
	T.eq(R.CampReject(with("spotDist", 1200)), "reach", "too far from the spot and the pit")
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
