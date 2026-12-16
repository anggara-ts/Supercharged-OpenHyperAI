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
