-- bots/lib/systems/blink_rules.lua (#414): Blink Dagger escape before the hits, retreat-home and travel blinks.
-- The numbers are from the live game on build 7132d75 (Bex, 27:56-28:36).
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/blink_rules")
end

T.test("blink rules: datafeed values (item_id=1)", function()
	local R = load()
	T.eq(R.COOLDOWN, 15, "cooldown")
	T.eq(R.RANGE, 1200, "blink_range")
	T.eq(R.CLAMP, 960, "blink_range_clamp")
	T.eq(R.DAMAGE_LOCK, 3, "blink_damage_cooldown")
end)

T.test("blink rules: Bex at full HP, retreat 0.98 under attack mode, enemies closing: escape", function()
	local R = load()
	-- t=1705: hp 1.00, hit=false, retreat desire 0.98, attack mode active (mode=2), 4 enemies within 1200.
	local s = {
		desire = 0.98,
		desireAge = 0.1,
		leaveHold = false,
		retreating = false,
		enemies = 4,
		closing = true,
		hp = 1.0,
		fountainDist = 9000,
	}
	T.eq(R.EscapeWhy(s), "retreat-desire", "retreat desire 0.98 while attack mode is active")
	s.leaveHold = true
	T.eq(R.EscapeWhy(s), "hard-retreat", "the outnumbered leave hold")
	-- The desire from 0.6s ago still counts (the leave hold ended 0.3-0.6s after the 0.98, t=1677 / t=1696).
	s.leaveHold, s.desireAge = false, 0.6
	T.eq(R.EscapeWhy(s), "retreat-desire", "desire 0.6s old")
	s.desireAge = 2.0
	T.eq(R.EscapeWhy(s), nil, "desire 2s old: stale")
	-- Kill in reach: the retreat rule returned 0.7 and kept the fight; no escape.
	s.desire, s.desireAge = 0.7, 0.1
	T.eq(R.EscapeWhy(s), nil, "0.7 (fight kept)")
	-- Not closing: no escape.
	s.desire, s.closing = 0.98, false
	T.eq(R.EscapeWhy(s), nil, "enemies not closing")
	-- Next to the fountain: no Blink.
	s.closing, s.fountainDist = true, 800
	T.eq(R.EscapeWhy(s), nil, "within 900 of the fountain")
end)

T.test("blink rules: closing", function()
	local R = load()
	T.eq(R.Closing({}), false, "nobody")
	T.eq(R.Closing({ { d = 650, dNext = 700 } }), true, "within 700")
	T.eq(R.Closing({ { d = 1100, dNext = 1000 } }), true, "moving in")
	T.eq(R.Closing({ { d = 1100, dNext = 1090 } }), false, "standing")
	T.eq(R.Closing({ { d = 1100, dNext = 1200 } }), false, "moving away")
end)

T.test("blink rules: skip reasons (damage lock 3s after an enemy hero's damage)", function()
	local R = load()
	-- t=1709-1712: hit (hp 0.40, then 0.03); the lock holds it.
	local why, secs = R.SkipWhy({ damagedSecs = 1.0, cooldown = 2.0 })
	T.eq(why, "damage-lock", "hit 1s ago")
	T.near(secs, 2.0, 1e-6, "2s left")
	why = R.SkipWhy({ damagedSecs = 3.5, cooldown = 0 })
	T.eq(why, nil, "lock over")
	why, secs = R.SkipWhy({ cooldown = 7.5 })
	T.eq(why, "cd", "cooldown")
	T.near(secs, 7.5, 1e-6, "cooldown left")
	T.eq((R.SkipWhy({ rooted = true, damagedSecs = 1 })), "rooted", "rooted first")
	T.eq((R.SkipWhy({ leashed = true })), "leashed", "leashed")
	T.eq((R.SkipWhy({})), nil, "ready")
end)

T.test("blink rules: retreat-home, hp 0.03, no enemy, 4751 from the fountain, lock over", function()
	local R = load()
	-- t=1716 (maintainer, 2026-12-13: "when the dagger is off cooldown she did not use it when walking back home").
	local s = {
		liveDesire = 0.7,
		activeDesire = 0.7,
		retreating = true,
		enemies = 0,
		closing = false,
		hp = 0.03,
		fountainDist = 4751,
	}
	T.eq(R.EscapeWhy(s), "retreat-home", "hurt, alone, far")
	T.eq((R.SkipWhy({ damagedSecs = nil, cooldown = 0 })), nil, "lock over: Blink can go")
	-- Another mode active: only when the retreat desire leads it.
	s.retreating, s.activeDesire = false, 0.83
	T.eq(R.EscapeWhy(s), nil, "defending at 0.83 with retreat 0.7: no blink home")
	s.activeDesire = 0.6
	T.eq(R.EscapeWhy(s), "retreat-home", "retreat 0.7 leads the active 0.6")
	s.liveDesire = 0.3
	T.eq(R.EscapeWhy(s), nil, "no retreat signal")
	s.liveDesire, s.retreating = 0.7, true
	s.hp = 0.6
	T.eq(R.EscapeWhy(s), nil, "healthy: walks (the travel blink is the base-only case)")
	s.hp, s.fountainDist = 0.03, 1400
	T.eq(R.EscapeWhy(s), nil, "1400 from the fountain: walks")
	s.fountainDist, s.enemies = 4751, 1
	T.eq(R.EscapeWhy(s), nil, "an enemy in sight, not closing: not the home case")
	s.closing = true
	T.eq(R.EscapeWhy(s), "retreat", "an enemy closing in: the escape")
end)

T.test("blink rules: escape point toward home, fallbacks", function()
	local R = load()
	local any = function()
		return true
	end
	-- Home to the west, an enemy to the east: straight home at the full range.
	local x, y, angle, range = R.EscapePoint(0, 0, -5000, 0, 1199, { { x = 600, y = 0 } }, any)
	T.near(x, -1199, 1e-6, "x")
	T.near(y, 0, 1e-6, "y")
	T.eq(angle, 0, "straight")
	T.eq(range, 1199, "full range")
	-- The straight point not passable: 30 degrees to the side.
	x, y, angle = R.EscapePoint(0, 0, -5000, 0, 1199, {}, function(px, py)
		return math.abs(py) > 1
	end)
	T.eq(angle, 30, "first side")
	T.near(math.sqrt(x * x + y * y), 1199, 1e-6, "full range")
	-- An enemy on the home side, ahead and south: the straight and +30 points end nearer to it; -30 (north) is out.
	x, y, angle = R.EscapePoint(0, 0, -5000, 0, 1199, { { x = -700, y = -300 } }, any)
	T.eq(angle, -30, "the side away from the enemy")
	T.ok(
		math.sqrt((x + 700) ^ 2 + (y + 300) ^ 2) > math.sqrt(700 ^ 2 + 300 ^ 2),
		"ends farther from the enemy than now"
	)
	-- Only the 800 points are passable.
	x, y, angle, range = R.EscapePoint(0, 0, -5000, 0, 1199, {}, function(px, py)
		return px * px + py * py < 900 * 900
	end)
	T.eq(range, 800, "short range")
	T.eq(angle, 0, "straight")
	-- Nothing passable: nil.
	T.eq(
		R.EscapePoint(0, 0, -5000, 0, 1199, {}, function()
			return false
		end),
		nil,
		"no point"
	)
end)

T.test("blink rules: travel blink only inside the base", function()
	local R = load()
	T.eq(R.InBase(2000, 2050), true, "inside the T3 ring")
	T.eq(R.InBase(2600, 2050), false, "outside the ring")
	T.eq(R.InBase(2300, nil), true, "no tower read: the fallback ring")
	T.eq(R.Heading(0, 0, -300, 0, -5000, 0), true, "walking home")
	T.eq(R.Heading(0, 0, 0, 300, -5000, 0), false, "walking sideways")
	T.eq(R.Heading(0, 0, -50, 0, -5000, 0), false, "standing")
	local ok, why = R.Travel({ inBase = true, headingHome = true, seenNear = 0, saved = 1199 })
	T.eq(ok, true, "safe")
	ok, why = R.Travel({ inBase = false, headingHome = true, seenNear = 0, saved = 1199 })
	T.eq(why, "outside-base", "never outside the base")
	ok, why = R.Travel({ inBase = true, headingHome = true, seenNear = 1, saved = 1199 })
	T.eq(why, "enemy-seen", "an enemy seen near in the last 5s")
	ok, why = R.Travel({ inBase = true, headingHome = true, seenNear = 0, saved = 500 })
	T.eq(why, "short", "saves under 600")
	T.eq(R.TravelDistance(3800, 1199), 1199, "full range")
	T.eq(R.TravelDistance(1200, 1199), 900, "stops short of the fountain")
end)

-- The item think on the stub: the escape, the lock skip, retreat-home and the travel blink give an order and a line.
local function usage(setup)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lich", time = 1705 })
	bot._loc = Vector(0, 0, 0)
	bot.DistanceFromFountain = function()
		return 4751
	end
	if setup then
		setup(bot)
	end
	local ok, Usage = T.stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	T.stub.printed = {}
	return bot, Usage, T.stub.newAbility("item_blink", bot, false)
end

local function printedWith(text)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("blink: no signal, no new order or line (the stub's default bot)", function()
	local _, Usage, blink = usage()
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "nothing")
	T.eq(printedWith("blink-"), nil, "no blink line")
end)

T.test("blink: escape at full HP with retreat 0.98 and an enemy 600 away", function()
	local bot, Usage, blink = usage()
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	local desire, location = Usage.ConsiderItemDesire["item_blink"](blink)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "blink")
	T.ok(location ~= nil and location.x < 0 and location.y < 0, "toward our Ancient (south-west)")
	local line = printedWith("why=retreat-desire")
	T.ok(line ~= nil and string.find(line, "blink-escape cast=yes", 1, true), tostring(line))
	T.ok(line ~= nil and string.find(line, "enemies=1", 1, true), tostring(line))
end)

T.test("blink: the 0.98 is latched for 1s after the retreat mode drops it", function()
	local bot, Usage, blink = usage()
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	-- Seen once at the top of the item think (t=1705), then the retreat mode republishes 0.2.
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	Usage.BlinkSampleWantOut()
	T.stub.time = 1705.5
	bot._retreatFinalDesire = { d = 0.2, t = 1705.5 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_HIGH, "0.5s later: still out")
	T.stub.time = 1706.6
	bot._retreatFinalDesire = { d = 0.2, t = 1706.6 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "1.6s later: gone")
end)

T.test("blink: the damage lock skips the escape and says so", function()
	local bot, Usage, blink = usage()
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	bot.TimeSinceDamagedByAnyHero = function()
		return 1.0
	end
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "locked")
	local line = printedWith("blink-escape-skip why=damage-lock")
	T.ok(line ~= nil and string.find(line, "secs=2.0", 1, true), tostring(line))
end)

T.test("blink: retreat-home at 3% HP, nobody near, 4751 from the fountain", function()
	local bot, Usage, blink = usage()
	bot._retreatFinalDesire = { d = 0.7, t = 1705 }
	bot._hp = math.floor(bot._maxHp * 0.03)
	local desire = Usage.ConsiderItemDesire["item_blink"](blink)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "blink home")
	local line = printedWith("why=retreat-home")
	T.ok(line ~= nil and string.find(line, "fountainDist=4751", 1, true), tostring(line))
end)

T.test("blink: travel blink walking home inside the base", function()
	local _, Usage, blink = usage(function(unit)
		-- Walking home in the retreat mode's lead (0.7 over the stub's active 0).
		unit._retreatFinalDesire = { d = 0.7, t = 1705 }
		unit._loc = Vector(-4000, -3500, 0)
		unit._hp = math.floor(unit._maxHp * 0.55)
		unit.DistanceFromFountain = function()
			return 3860
		end
		unit.GetVelocity = function()
			return Vector(-200, -217, 0)
		end
	end)
	local desire = Usage.ConsiderItemDesire["item_blink"](blink)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "travel blink")
	T.ok(printedWith("blink-travel dist=1199") ~= nil, tostring(T.stub.printed[1]))
	-- Outside the base (far from our Ancient): no travel blink.
	_, Usage, blink = usage(function(unit)
		unit._retreatFinalDesire = { d = 0.7, t = 1705 }
		unit._hp = math.floor(unit._maxHp * 0.55)
		unit.GetVelocity = function()
			return Vector(-200, -200, 0)
		end
	end)
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "outside the base")
	T.eq(printedWith("blink-travel"), nil, "no travel line")
	-- In the base but not going home (no retreat signal): no travel blink.
	_, Usage, blink = usage(function(unit)
		unit._loc = Vector(-4000, -3500, 0)
		unit._hp = math.floor(unit._maxHp * 0.55)
		unit.DistanceFromFountain = function()
			return 3860
		end
		unit.GetVelocity = function()
			return Vector(-200, -217, 0)
		end
	end)
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "not going home")
end)

-- #510, live game a1bff8d at 45:13: the hold had turned to a short walk for a ruptured Puck (act=move) and the retreat
-- Blink jumped 1199 instead; Rupture took 661 HP. The Blink now costs its distance and stays in the bag when that is
-- more than the hold's choice.
T.test("blink: under Rupture the escape Blink stays in the bag when the hold's walk costs less", function()
	local bot, Usage, blink = usage()
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	bot._holdStill = { why = "rupture", act = "move", reason = "zone", walkCost = 143, standCost = 0 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "no Blink")
	T.eq(printedWith("blink-escape cast=yes"), nil, "no cast line")
	local line = printedWith("blink-escape-skip why=rupture for=retreat-desire")
	T.ok(line ~= nil and string.find(line, "rule=walk", 1, true), tostring(line))
	T.ok(line ~= nil and string.find(line, "alt=143 share=0.55 act=move", 1, true), tostring(line))
end)

T.test("blink: under Rupture the escape Blink still goes when the hold's walk costs more", function()
	local bot, Usage, blink = usage()
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	bot._holdStill = { why = "rupture", act = "move", reason = "danger", walkCost = 900, standCost = 3000 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_HIGH, "Blink")
	T.ok(printedWith("blink-escape cast=yes") ~= nil, "the cast line")
end)

-- Maintainer, 2026-12-31 ("agree to all defaults", #674): a survivable Blink may leave a no-escape stand.
T.test("blink: a no-escape stand Blinks out when the jump costs less than standing", function()
	local bot, Usage, blink = usage()
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	bot._holdStill = { why = "rupture", act = "stand", reason = "no-escape", standCost = 3000, untilAt = 1705.5 }
	local desire, location = Usage.ConsiderItemDesire["item_blink"](blink)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "Blink")
	T.ok(location ~= nil and location.x < 0 and location.y < 0, "toward our Ancient, away from the enemy")
	local line = printedWith("blink-escape cast=yes why=rupture-escape")
	T.ok(line ~= nil and string.find(line, "debuff=rupture", 1, true), tostring(line))
	T.ok(line ~= nil and string.find(line, "threat=3000 hp=1000", 1, true), tostring(line))
end)

T.test("blink: a no-escape stand keeps the Blink when standing costs less, and a cheaper stand never asks", function()
	local bot, Usage, blink = usage()
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(424, 424, 0)
	bot._holdStill = { why = "rupture", act = "stand", reason = "no-escape", standCost = 100, untilAt = 1705.5 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "no Blink")
	local line = printedWith("blink-escape-skip why=rupture for=no-escape")
	T.ok(line ~= nil and string.find(line, "rule=stand", 1, true), tostring(line))
	-- A stand that is cheaper (not no-escape): nothing, not even the other Blink uses.
	bot._retreatFinalDesire = { d = 0.98, t = 1705 }
	bot._holdStill = { why = "rupture", act = "stand", reason = "cheaper", standCost = 3000, untilAt = 1705.5 }
	T.eq((Usage.ConsiderItemDesire["item_blink"](blink)), BOT_ACTION_DESIRE_NONE, "standing")
end)
