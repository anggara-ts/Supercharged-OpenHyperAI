-- bots/lib/systems/heal_trip_rules.lua (#325, game 251): the heal trip's HP rule and why a due trip waits.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/heal_trip_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/heal_trip_rules")
end

T.test("heal trip: the HP rule counts the bag and a level floor (game 251, Bloodseeker t=432)", function()
	local R = rules()
	T.eq(R.Floor(6), 610, "level 6 floor, as the t=432 line")
	-- t=432: `heal-trip hp=431 (0.41) bag=15 floor=610`, max HP about 1050.
	T.ok(R.HpDue(0.41, 431, 1050, 15, 6), "Bloodseeker at 41%")
	T.ok(not R.HpDue(0.55, 580, 1050, 0, 6), "over half HP")
	T.ok(not R.HpDue(0.41, 431, 1050, 400, 6), "a Salve in the bag covers it")
	T.ok(not R.HpDue(0.45, 650, 1450, 0, 6), "650 HP is over the level 6 floor (610)")
	T.ok(R.HpDue(0.45, 1300, 2900, 0, 20), "1300 HP is under the level 20 floor (1450)")
end)

T.test("heal trip: the wait names every gate that holds a due trip", function()
	local R = rules()
	local open = { retreat = true, level = 6, enemies = 0, fountainDistance = 6776 }
	T.eq(R.WaitWhy(open), nil, "nothing holds it: the trip decides")
	-- Game 251, t=421-428: the lane retreat hold had ended, laning was the mode.
	T.eq(R.WaitWhy({ retreat = false, level = 6, enemies = 0, fountainDistance = 6776 }), "not-retreat", "laning")
	T.eq(
		R.WaitWhy({ retreat = true, desireLow = true, level = 6, enemies = 1, heroHit = true, fountainDistance = 5900 }),
		"retreat-low,enemies,hero-hit,fountain-near",
		"all that hold, in the trip's order"
	)
	T.eq(R.WaitWhy({ retreat = true, level = 2, fountainDistance = 7000 }), "level", "under level 3")
	T.eq(
		R.WaitWhy({ retreat = true, level = 6, fountainDistance = 7000, invisible = true, creepOrTower = true }),
		"invisible,creep-or-tower",
		"invisible, creeps on him"
	)
end)

T.test("heal trip: the TP rule uses the shared HP rule and logs the wait before its retreat block", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(src:find("function Usage.HealTripWaitLog(", 1, true) ~= nil, "wait helper")
	-- The call site (tab-indented inside the TP rule), not the definition.
	local call = src:find("\n\tUsage.HealTripWaitLog(activeMode, modeDesire, hpRatio, nearbyEnemyCount)", 1, true)
	local trip = src:find('castReason = "heal-trip"', 1, true)
	T.ok(call ~= nil and trip ~= nil and call < trip, "the wait is read before the heal-trip block")
	T.ok(src:find("Usage.HealTripRules.HpDue(hpRatio, hp,", 1, true) ~= nil, "the trip reads the shared HP rule")
	T.ok(src:find("heal-trip-wait why=%s", 1, true) ~= nil, "the wait line")
	T.ok(src:find('why = why or "open"', 1, true) ~= nil, "why=open when no gate holds")
end)
