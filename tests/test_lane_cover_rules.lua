-- bots/lib/systems/lane_cover_rules.lua: in the laning phase a bot covers a nearby ally an enemy hero engages (#228,
-- maintainer live game 176: "when nearby ally is engaged, we should cover them").
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_mars" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_cover_rules")
end

-- Game 176 1:50: Lion at 57% HP chased by Wraith King + Crystal Maiden next to our top T1; Mars full HP nearby.
local function facts(extra)
	local s = {
		hp = 0.95,
		retreating = false,
		burstBack = false,
		allyDist = 900,
		allyAlive = true,
		engaged = true,
		fight = true,
		ours = 2,
		theirs = 2,
		towerNear = true,
		allyHp = 0.57,
		arriveSecs = 1.0,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("lane cover: game 176 - Mars covers Lion chased by two heroes at our tower", function()
	local R = rules()
	T.eq(R.Start(facts()), true)
	T.eq(R.Start(facts({ towerNear = false })), true, "2v2 counting the bot is even: still covered")
end)

T.test("lane cover: the gates", function()
	local R = rules()
	local cases = {
		{ { allyAlive = false }, "dead" },
		{ { allyDist = R.ALLY_RADIUS + 1 }, "far" },
		{ { engaged = false }, "calm" },
		{ { fight = false }, "trade" },
		{ { theirs = 0 }, "calm" },
		{ { retreating = true }, "retreat" },
		{ { burstBack = true }, "retreat" },
		{ { hp = R.MIN_HP - 0.01 }, "hp" },
		{ { dive = true }, "tower" },
		{ { dive = true, ours = 3, theirs = 1 }, "tower" },
		{ { ours = 2, theirs = 3, towerNear = false }, "outnumbered" },
		{ { allyHp = 0.1, arriveSecs = 2.5 }, "late" },
	}
	for _, case in ipairs(cases) do
		local ok, why = R.Start(facts(case[1]))
		T.eq(ok, false, case[2])
		T.eq(why, case[2])
	end
	T.eq(R.Start(facts({ ours = 2, theirs = 3, towerNear = true })), true, "outnumbered but at our tower")
	T.eq(R.Start(facts({ allyHp = 0.1, arriveSecs = 0.5 })), true, "low ally, but the bot is there in time")
end)

T.test("lane cover: keep until the ally is safe, dead, too far, or the bot is low", function()
	local R = rules()
	T.eq(R.Keep(facts({ since = 3, safeFor = 0 })), nil)
	T.eq(R.Keep(facts({ since = 3, safeFor = R.SAFE_SECS })), "safe")
	T.eq(R.Keep(facts({ since = 3, allyAlive = false })), "dead")
	T.eq(R.Keep(facts({ since = 3, hp = R.END_HP - 0.01 })), "hp")
	T.eq(R.Keep(facts({ since = 3, hp = R.MIN_HP - 0.05 })), nil, "between END_HP and MIN_HP a running cover stays")
	T.eq(R.Keep(facts({ since = 3, allyDist = R.KEEP_RADIUS + 1 })), "far")
	T.eq(R.Keep(facts({ since = 3, ours = 1, theirs = 2, towerNear = false })), "outnumbered")
	T.eq(R.Keep(facts({ since = R.MAX_SECS })), "cap")
	T.eq(R.Keep(facts({ since = 3, dive = true })), "tower", "the chase reached the enemy tower")
	T.ok(R.REARM_SECS >= R.SAFE_SECS, "no new cover right after one ended")
	T.eq(R.Keep(facts({ since = 3, retreating = true })), "retreat")
end)

T.test("lane cover: engaged needs an enemy hero near the ally", function()
	local R = rules()
	T.eq(R.Engaged(true, false, 1.0, 1), true, "targeted")
	T.eq(R.Engaged(false, true, 0.8, 1), true, "hit within HIT_SECS and hurt")
	T.eq(R.Engaged(false, true, 1.0, 1), false, "full HP")
	T.eq(R.Engaged(true, true, 0.5, 0), false, "nobody near")
	T.ok(R.DESIRE > 0.56 and R.DESIRE < 0.9, "above laning next to heroes, under the laning cap and retreat")
end)

T.test("lane cover: game 177 - a real fight, not a harass trade", function()
	local R = rules()
	T.eq(R.Fight(true, 0.9, false, 1), false, "one hero trading with a healthy ally")
	T.eq(R.Fight(true, R.FIGHT_ALLY_HP - 0.01, false, 1), true, "the ally is low")
	T.eq(R.Fight(true, 0.9, true, 1), true, "the ally is disabled")
	T.eq(R.Fight(true, 0.9, false, R.FIGHT_HEROES), true, "two heroes on the ally")
	T.eq(R.Fight(false, 0.3, true, 2), false, "not engaged")
	T.ok(R.MIN_HP >= 0.7 and R.END_HP >= 0.5, "game 177: Mars covered Lion at 60% HP and Lion died anyway")
	T.ok(R.ALLY_RADIUS <= 1000, "game 177: Wraith King walked 1100 to cover")
	T.ok(R.THEIRS_RADIUS >= 1200, "theirs counts the second hero a little farther from the ally")
	T.eq(R.Start(facts({ hp = 0.6 })), false, "a helper at 60% HP stays out")
end)

T.test("lane cover: game 177 - the safelane carry covers only a save", function()
	local R = rules()
	-- 0:35: Wraith King at 54% (here healthy) covering Crystal Maiden at 87%, 1054 away.
	local ok, why = R.Start(facts({ carry = true, hp = 1.0, allyHp = 0.87, allyDist = 700, theirs = 1, ours = 2 }))
	T.eq(ok, false)
	T.eq(why, "carry")
	ok, why = R.Start(facts({ carry = true, hp = 1.0, allyHp = 0.3, allyDist = R.CARRY_RADIUS + 50 }))
	T.eq(ok, false)
	T.eq(why, "far")
	ok, why = R.Start(facts({ carry = true, hp = R.CARRY_MIN_HP - 0.05, allyHp = 0.3, allyDist = 600 }))
	T.eq(ok, false)
	T.eq(why, "carry")
	T.eq(R.Start(facts({ carry = true, hp = 0.95, allyHp = 0.4, allyDist = 600 })), true, "a save: ally under 45%")
	T.eq(
		R.Start(facts({ carry = true, hp = 0.95, allyHp = 0.7, disabled = true, allyDist = 600 })),
		true,
		"disabled ally"
	)
end)
