-- Bex & Bogg (#406, client 7029, 2026-12-11): a new hero must break nothing when a human (or a bot) plays it. Every
-- per-hero table read with the unit name either knows npc_dota_hero_bex or answers with its default.
local T = ...
local Stub = T.stub

local BEX = "npc_dota_hero_bex"

local function data(name)
	return require(GetScriptDirectory() .. "/lib/data/" .. name)
end

T.test("bex: hero name constant, names and display name", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Heroes = require(GetScriptDirectory() .. "/lib/dota/heroes")
	T.eq(Heroes.HeroName.Bex, BEX, "HeroName.Bex")
	local names = data("hero_names")
	T.ok(names[BEX] ~= nil, "hero_names has Bex")
	T.eq(names[BEX].sShortName, "bex", "short name")
	local display = data("hero_display_names")
	T.eq(display.en[BEX], "Bex & Bogg", "English display name (abilities_english.txt)")
end)

T.test("bex: roles from the game file (Support, Disabler, Initiator 2; Pusher, Durable 1; ranged)", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Roles = data("hero_roles_map")
	T.eq(Roles.IsSupport(BEX), true, "support")
	T.eq(Roles.IsDisabler(BEX), true, "disabler")
	T.eq(Roles.IsInitiator(BEX), true, "initiator")
	T.eq(Roles.IsRanged(BEX), true, "ranged")
	T.eq(Roles.IsCarry(BEX), false, "not a carry")
	T.eq(Roles.IsNuker(BEX), false, "not a nuker")
	T.eq(Roles.InvisHeroes[BEX], nil, "not an invisibility hero")
end)

T.test("bex: an enemy Bex in the team item plan (EnemyDamage, EnemyHeavyPhysical)", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX, BEX, BEX, BEX, BEX } })
	local Strategy = require(GetScriptDirectory() .. "/lib/systems/item_strategy")
	local magic, physical = Strategy.EnemyDamage()
	T.near(magic, 5 * 0.25 * 2, 1e-9, "magic weight: disabler 2 x 0.25 each")
	T.near(physical, 5 * 0.25 * 1, 1e-9, "physical weight: pusher 1 x 0.25 each")
	local heavy = Strategy.EnemyHeavyPhysical()
	T.eq(heavy, false, "no Halberd against Bex")
end)

T.test("bex: chat names, matchups and turn rate answer with their defaults", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, enemies = { BEX } })
	local Chat = require(GetScriptDirectory() .. "/lib/systems/chat")
	local enemy = Stub.teams[TEAM_DIRE][1]
	T.eq(enemy:GetUnitName(), BEX, "stub enemy is Bex")
	T.eq(Chat.GetNormName(enemy), "Bex & Bogg", "norm name")
	local Matchups = data("matchups_data")
	T.eq(Matchups.GetAdvantage(BEX, "npc_dota_hero_axe"), 0, "no matchup data: 0")
	T.eq(Matchups.GetAdvantage("npc_dota_hero_axe", BEX), 0, "no matchup data the other way: 0")
	T.eq(Matchups.IsSynergy(BEX, "npc_dota_hero_axe"), false, "no synergy data")
	T.eq(Matchups.IsCounter("npc_dota_hero_axe", BEX), false, "no counter data")
	local LastHit = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
	-- Datafeed hero_id 150: turn_rate 0.6, the base rate.
	T.eq(LastHit.TurnRate(BEX), LastHit.BASE_TURN_RATE, "turn rate")
end)

T.test("bex: Cosmic Horrors and the Tendril are not controlled as minions", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5 })
	local MinionUtils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
	for _, name in ipairs({ "npc_dota_bex_cosmic_horror", "npc_dota_bex_cosmic_horror_lesser", "npc_dota_bex_tendril" }) do
		local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, hero = false })
		T.ok(MinionUtils.CantBeControlled(unit), name)
	end
end)

-- 2. bots/lib/systems/bex_rules.lua ---------------------------------------------------------------------------------

local function rules()
	Stub.reset({ hero = BEX, slot = 4 })
	return require(GetScriptDirectory() .. "/lib/systems/bex_rules")
end

-- Game 186, 13:29: a save Shriek for Wraith King at 0.37 HP, 223 from the Dire bot T1 (range 700); she died in it.
T.test("bex rules: no save Shriek under an enemy tower at low HP (game 186)", function()
	local R = rules()
	T.near(R.SAVE_TOWER_CHANNEL, 4.3, 1e-9, "cast point 0.3 + channel 4.0")
	local game186 = { towerDist = 223, towerRange = 700, hp = 0.37, allyToDie = 6, selfToDie = 2.5 }
	T.eq(R.SaveShriekTowerBlock(game186), "tower", "the game 186 save")
	T.eq(R.SaveShriekTowerBlock({ towerDist = 223, towerRange = 700, hp = 0.6 }), nil, "healthy: goes")
	T.eq(R.SaveShriekTowerBlock({ towerDist = 900, towerRange = 700, hp = 0.37 }), nil, "outside range + 100")
	T.eq(R.SaveShriekTowerBlock({ towerDist = 790, towerRange = 700, hp = 0.37 }), "tower", "inside range + 100")
	T.eq(R.SaveShriekTowerBlock({ hp = 0.2 }), nil, "no tower near")
	T.eq(
		R.SaveShriekTowerBlock({ towerDist = 223, towerRange = 700, hp = 0.37, allyToDie = 2, selfToDie = 6 }),
		nil,
		"the ally dies within the channel and she outlives it: the save goes"
	)
	T.eq(
		R.SaveShriekTowerBlock({ towerDist = 223, towerRange = 700, hp = 0.37, allyToDie = 2, selfToDie = 3 }),
		"tower",
		"both would die: no"
	)
	T.eq(
		R.SaveShriekTowerBlock({ towerDist = 223, towerRange = 700, hp = 0.37, allyToDie = 2 }),
		nil,
		"nothing hits her: the save goes"
	)
end)

T.test("bex rules: the Shriek cone (80 wide at Bex, 300 at 1100)", function()
	local R = rules()
	-- Aimed along +x from the origin.
	T.eq(R.InCone(0, 0, 500, 0, 600, 0), true, "on the axis")
	T.eq(R.InCone(0, 0, 500, 0, 1000, 140), true, "near the end, on the edge (half width 140 at 1000)")
	T.eq(R.InCone(0, 0, 500, 0, 100, 140), false, "near Bex the cone is narrow")
	T.eq(R.InCone(0, 0, 500, 0, 100, 140, nil, nil, nil, 100), true, "a wide margin takes it in")
	T.eq(R.InCone(0, 0, 500, 0, -50, 0), false, "behind her")
	T.eq(R.InCone(0, 0, 500, 0, 1300, 0), false, "past the length")
	T.eq(R.InCone(0, 0, 0, 0, 100, 0), false, "no aim")
end)

T.test("bex rules: stop the Shriek when the cone is empty or she is low and hit", function()
	local R = rules()
	T.eq(R.ShriekStop({ emptyFor = 0.2, hp = 0.9, hurtByHero = true }), false, "a hero left a moment ago")
	local stop, why = R.ShriekStop({ emptyFor = 0.7, hp = 0.9, hurtByHero = false })
	T.eq(stop, true, "empty for 0.7s")
	T.eq(why, "empty", "why")
	stop, why = R.ShriekStop({ emptyFor = 0, hp = 0.2, hurtByHero = true })
	T.eq(stop, true, "low and hit")
	T.eq(why, "low-hp", "why")
	T.eq(R.ShriekStop({ emptyFor = 0, hp = 0.2, hurtByHero = false }), false, "low but nobody hits her")
	T.eq(R.ShriekStop({ emptyFor = 3, hp = 0.9, inMass = true }), false, "in The Howling Mass the shriek is radial")
end)

T.test("bex rules: Madness (game 133, 15:50): near-mad and the roll gate", function()
	local R = rules()
	T.eq(R.NearMad(80, R.MadnessPerSecond(1, true, false), 2), true, "80 + 18 x 2 reaches 100")
	T.eq(R.NearMad(40, R.MadnessPerSecond(1, true, false), 2), false, "40 does not")
	T.eq(R.NearMad(-1, 22, 2), false, "unreadable never")
	T.eq(R.MadnessOpens(2, 3, 2), true, "two turned")
	T.eq(R.MadnessOpens(0, 3, 2), false, "none turned")
	local group = {
		heroesNear = 0,
		hp = 0.96,
		alliesNear = 2,
		clusterHeroes = 3,
		clusterDist = 900,
		alliesAtGroup = 2,
		groupHp = 0.62,
	}
	T.eq(R.HowlingMass(group), false, "healthy group at 0.62, none turned: skip")
	group.turned = 2
	local cast, why = R.HowlingMass(group)
	T.eq(cast, true, "healthy group at 0.62 with 2 turned: roll")
	T.eq(why, "roll", "why")
end)

T.test("bex rules: Eldritch Grasp anchor", function()
	local R = rules()
	T.eq(R.GraspScore({ kind = "tower", heroes = 0 }), 0, "nobody to grab")
	T.ok(R.GraspScore({ kind = "tower", heroes = 1 }) > R.GraspScore({ kind = "hero", heroes = 1 }), "tower first")
	T.ok(R.GraspScore({ kind = "hero", heroes = 1 }) > R.GraspScore({ kind = "self", heroes = 1 }), "ally over self")
	T.ok(R.GraspScore({ kind = "creep", heroes = 2 }) > R.GraspScore({ kind = "tower", heroes = 1 }), "two heroes win")
	T.ok(
		R.GraspScore({ kind = "self", heroes = 1, targetIn = true }) > R.GraspScore({ kind = "hero", heroes = 1 }),
		"the fight target counts"
	)
	T.eq(R.GraspScore({ kind = "hero", heroes = 2, allyRetreating = true }), 0, "never onto a fleeing ally")
	T.eq(R.GraspScore({ kind = "hero", heroes = 2, allyHp = 0.2 }), 0, "never onto a low ally")
end)

T.test("bex rules: The Howling Mass", function()
	local R = rules()
	T.eq(R.HowlingMass({ heroesNear = 0, hp = 0.2, hurtByHero = true }), false, "no enemy hero near")
	T.eq(
		R.HowlingMass({ heroesNear = 1, hp = 0.3, hurtByHero = true, alliesNear = 1 }),
		false,
		"low and hit: no escape cast (maintainer, 2026-12-13)"
	)
	local cast, why = R.HowlingMass({ heroesNear = 2, hp = 0.8, teamFight = true, alliesNear = 1 })
	T.eq(cast, true, "two heroes in a team fight: cast")
	T.eq(why, "teamfight", "two heroes in a team fight")
	T.eq(R.HowlingMass({ heroesNear = 2, hp = 0.45, teamFight = true, alliesNear = 2 }), false, "team fight under 50%")
	T.eq(
		R.HowlingMass({ heroesNear = 3, hp = 0.9, teamFight = true, alliesNear = 1 }),
		false,
		"team fight 3 against 1+1"
	)
	T.eq(R.HowlingMass({ heroesNear = 1, hp = 0.8, teamFight = true }), false, "one hero is no team fight cast")
	cast, why = R.HowlingMass({ heroesNear = 1, hp = 0.8, engaging = true, targetNear = true, alliesNear = 1 })
	T.eq(why, "engage", "engage with an ally")
	T.eq(
		R.HowlingMass({ heroesNear = 1, hp = 0.8, engaging = true, targetNear = true, alliesNear = 0 }),
		false,
		"never alone into one hero"
	)
end)

T.test("bex rules: The Howling Mass from outside the fight, rolled at the cores (maintainer, 2026-12-12)", function()
	local R = rules()
	local cast, why = R.HowlingMass({
		heroesNear = 0,
		hp = 0.9,
		alliesNear = 1,
		clusterHeroes = 2,
		clusterCores = 1,
		clusterDist = 1200,
		alliesAtGroup = 1,
		groupHp = 0.5,
	})
	T.eq(cast, true, "two hurt heroes 1200 away with an ally at them: roll in")
	T.eq(why, "roll", "why")
	T.eq(
		R.HowlingMass({ heroesNear = 0, hp = 0.9, alliesNear = 1, clusterHeroes = 2, clusterDist = 2000 }),
		false,
		"too far"
	)
	T.eq(
		R.HowlingMass({
			heroesNear = 0,
			hp = 0.9,
			alliesNear = 1,
			clusterHeroes = 2,
			clusterDist = 900,
			retreating = true,
		}),
		false,
		"not while retreating"
	)
	T.eq(
		R.HowlingMass({ heroesNear = 0, hp = 0.9, clusterHeroes = 1, clusterCores = 1, clusterDist = 900 }),
		false,
		"one core, not engaging"
	)
	T.eq(
		select(
			2,
			R.HowlingMass({
				heroesNear = 0,
				hp = 0.9,
				engaging = true,
				clusterHeroes = 1,
				clusterCores = 1,
				clusterDist = 900,
				alliesAtGroup = 1,
				groupHp = 0.4,
			})
		),
		"roll",
		"one hurt core while engaging, an ally at him"
	)
	-- Game 138, t=2013-2026: one hero with none of ours near him is "alone" too.
	T.eq(
		select(
			3,
			R.HowlingMass({
				heroesNear = 0,
				hp = 0.9,
				engaging = true,
				clusterHeroes = 1,
				clusterCores = 1,
				clusterDist = 900,
				alliesAtGroup = 0,
				groupHp = 0.4,
			})
		),
		"alone",
		"one hurt core with no ally at him: skip why=alone"
	)
	-- The roll spot: two supports together against a core with one support: the core side weighs more.
	local points = {
		{ x = 0, y = 0, w = 1 },
		{ x = 100, y = 0, w = 1 },
		{ x = 2000, y = 0, w = 2, core = true },
		{ x = 2150, y = 0, w = 1 },
	}
	local x, _, score, heroes, cores = R.WeightedSpot(points, 300)
	T.ok(x > 1900, "rolls at the core's group")
	T.eq(score, 3, "core 2 + support 1")
	T.eq(heroes, 2, "two heroes")
	T.eq(cores, 1, "one core")
end)

-- Live game 131 (build d3a0113), maintainer: "dagger may be suitable if she need to cast 1s ulti from outside team fight
-- then dagger to jump into enemy group". Blink bought at 20:23, no cast by 29:00.
T.test("bex rules: the mass-blink opener - window, group, ally or fight, timing (live game 131)", function()
	local R = rules()
	local function plan(over)
		local o = {
			massReady = true,
			blinkReady = true,
			mana = 600,
			massCost = 275,
			heroes = 2,
			dist = 1000,
			outsideReach = true,
			alliesAtGroup = 1,
			hp = 0.9,
		}
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.MassBlinkPlan(o)
	end
	T.eq(select(2, plan()), "ally", "two heroes at 1000, an ally near them")
	T.eq(plan({ alliesAtGroup = 0, stronger = true }), true, "no ally there, the fight read says we take it")
	T.eq(select(2, plan({ alliesAtGroup = 0, stronger = true })), "fight", "why=fight")
	T.eq(select(2, plan({ alliesAtGroup = 0 })), "alone", "no ally, a fight we do not take")
	T.eq(select(2, plan({ heroes = 1 })), "few", "one hero is no group")
	T.eq(select(2, plan({ dist = 650 })), "close", "650: inside the fight, the old rules")
	T.eq(plan({ dist = 700 }), true, "700: the window's near edge")
	T.eq(plan({ dist = 1400 }), true, "1400: the far edge (the blink lands 150 short)")
	T.eq(select(2, plan({ dist = 1450 })), "far", "1450: too far")
	T.eq(select(2, plan({ outsideReach = false })), "in-reach", "an enemy can already hit her")
	T.eq(select(2, plan({ blinkReady = false })), "no-blink", "Blink on cooldown or hit in the last 3s")
	T.eq(select(2, plan({ noItemsInMass = true })), "no-item-in-mass", "an earlier blink in the Mass did not move her")
	T.eq(select(2, plan({ mana = 250 })), "mana", "mana under the Mass's 275")
	T.eq(select(2, plan({ massReady = false })), "no-mass", "Mass on cooldown")
	T.eq(select(2, plan({ hp = 0.4 })), "hp", "never an escape")
	T.eq(select(2, plan({ hardRetreat = true })), "retreat", "hard retreat")
	-- Timing: AbilityCastPoint 1.0 + transform_duration 0.5 after the order.
	T.eq(R.MassBlinkDue({ now = 11.4, orderAt = 10, castPoint = 1.0, transform = 0.5, massUp = true }), "wait", "1.4s")
	T.eq(R.MassBlinkDue({ now = 11.5, orderAt = 10, castPoint = 1.0, transform = 0.5, massUp = true }), "blink", "1.5s")
	T.eq(R.MassBlinkDue({ now = 11.5, orderAt = 10, massUp = true }), "blink", "game data defaults 1.0 + 0.5")
	T.eq(R.MassBlinkDue({ now = 12.0, orderAt = 10, massUp = false }), "wait", "Mass not up yet")
	T.eq(R.MassBlinkDue({ now = 12.5, orderAt = 10, massUp = false }), "late", "no Mass 1s after the blink was due")
	T.eq(
		R.MassBlinkDue({ now = 11.5, orderAt = 10, upAt = 11.8, massUp = true }),
		"wait",
		"never before the modifier showed"
	)
	-- The aim: the group's middle, inside blink_range 1200 (past it the game blinks only 960).
	local x, y, length = R.MassBlinkSpot(0, 0, 1000, 0)
	T.eq(x, 1000, "1000: the middle itself")
	T.eq(y, 0, "y")
	T.eq(length, 1000, "length")
	x, _, length = R.MassBlinkSpot(0, 0, 1400, 0)
	T.eq(x, 1150, "1400: clamped 50 inside the range")
	T.eq(length, 1150, "clamped length")
	-- The result 0.5s after the order: the Mass alone rolls at most 550 x 0.5 = 275.
	T.eq(R.MassBlinkResult(1000, 15), true, "moved 1000: items work in the Mass")
	T.eq(select(2, R.MassBlinkResult(1000, 15)), "yes", "verdict yes")
	T.eq(select(2, R.MassBlinkResult(40, 0)), "refused", "no move, no cooldown: the order was not taken")
	T.eq(select(2, R.MassBlinkResult(40, 3)), "unknown", "no move with the 3s damage cooldown proves nothing")
	T.eq(select(2, R.MassBlinkResult(40, 14.5)), "no-move", "the Blink spent (cooldown 15) and she stayed")
	T.eq(R.MassBlinkResult(275, 0), false, "the Mass's own roll is no blink")
end)

-- Live game 7132d75 (2026-12-13, ~61:00), maintainer: "bex cast ulti and just back and forth outside the team fight
-- area looks like [a coward] while the HP is relatively high. she also used ulti to run away previously, the ulti is not
-- meant for that".

T.test("bex rules: the rolling Mass keeps one target at high HP (live game 7132d75, t=3652-3666)", function()
	local R = rules()
	-- The eight steer thinks of that roll: HP 0.95-1.00, the best spot hopping between shadow_demon, lina and muerta,
	-- and the roll gate there reading ok, alone and healthy.
	local thinks = {
		{ t = 3652, hp = 0.99, gate = nil, first = "shadow_demon" },
		{ t = 3654, hp = 0.97, gate = nil, first = "lina" },
		{ t = 3656, hp = 0.96, gate = nil, first = "lina" },
		{ t = 3658, hp = 1.00, gate = "alone", first = "lina" },
		{ t = 3660, hp = 0.95, gate = nil, first = "muerta" },
		{ t = 3662, hp = 0.98, gate = "alone", first = "muerta" },
		{ t = 3664, hp = 1.00, gate = "healthy", first = "muerta" },
		{ t = 3666, hp = 0.97, gate = nil, first = "lina" },
	}
	local state, whys = nil, {}
	for i, think in ipairs(thinks) do
		-- Two heroes in each group; the one the old steer picked is listed first and nearest.
		local groups = {}
		for _, name in ipairs({ "shadow_demon", "lina", "muerta" }) do
			local dist = name == think.first and 900 or 1000 + #groups * 50
			groups[#groups + 1] = { id = name, heroes = 2, lowCore = false, dist = dist, gate = think.gate }
		end
		local why
		state, why = R.MassSteer(state, { hp = think.hp, hurt = i % 2 == 0, now = think.t, groups = groups })
		whys[#whys + 1] = why
		T.ok(state.target ~= "fountain", "never home at HP " .. think.hp .. " (t=" .. think.t .. ")")
		T.eq(state.target, "shadow_demon", "kept at t=" .. think.t)
	end
	T.eq(#whys, 1, "one steer change for the whole roll")
	T.eq(whys[1], "first", "the first pick")
	T.eq(state.since, 3652, "kept since the first think")
end)

T.test("bex rules: the rolling Mass goes home only on her HP, switches only to a clearly better group", function()
	local R = rules()
	local function group(id, heroes, dist, extra)
		local g = { id = id, heroes = heroes, dist = dist, lowCore = false }
		for k, v in pairs(extra or {}) do
			g[k] = v
		end
		return g
	end
	-- The first pick skips a group whose gate says alone, and picks nothing when every group does.
	local state, why = R.MassSteer(nil, {
		hp = 0.9,
		now = 1,
		groups = { group("a", 3, 800, { gate = "alone" }), group("b", 2, 1200) },
	})
	T.eq(state.target, "b", "the group our side can take")
	T.eq(why, "first", "why=first")
	state, why = R.MassSteer(nil, { hp = 0.9, now = 1, groups = { group("a", 3, 800, { gate = "alone" }) } })
	T.eq(state.target, nil, "every group alone: no steer, not home")
	T.eq(why, nil, "no change")
	T.eq(state.picked, false, "the pick is tried again next think")
	-- Kept: an equal group nearer does not take it; one more hero or a low core does.
	state = R.MassSteer(nil, { hp = 0.9, now = 1, groups = { group("a", 2, 900), group("b", 2, 1000) } })
	T.eq(state.target, "a", "first: the nearer of two equal groups")
	state, why = R.MassSteer(state, { hp = 0.9, now = 2, groups = { group("a", 2, 1000), group("b", 2, 500) } })
	T.eq(why, nil, "a nearer equal group: kept")
	state, why = R.MassSteer(state, {
		hp = 0.9,
		now = 3,
		groups = { group("a", 2, 900), group("b", 2, 1000, { lowCore = true }) },
	})
	T.eq(state.target, "b", "a low core")
	T.eq(why, "better", "why=better")
	state, why = R.MassSteer(state, { hp = 0.9, now = 4, groups = { group("b", 2, 900), group("c", 3, 1500) } })
	T.eq(why, nil, "three heroes beyond MASS_REACH: kept")
	state, why = R.MassSteer(state, { hp = 0.9, now = 5, groups = { group("b", 2, 900), group("c", 3, 1300) } })
	T.eq(state.target, "c", "three heroes within reach")
	T.eq(why, "better", "why=better")
	state, why = R.MassSteer(state, { hp = 0.9, now = 6, groups = { group("b", 3, 900), group("c", 2, 1300) } })
	T.eq(why, nil, "a better group 1s after a switch: kept for STEER_KEEP")
	-- Gone: the nearest group whose gate is not "alone" (game 138, t=2014); none: no steer, never home at high HP.
	state, why = R.MassSteer(state, {
		hp = 0.9,
		now = 6.5,
		groups = { group("d", 1, 700, { gate = "alone" }), group("e", 2, 1100) },
	})
	T.eq(state.target, "e", "the kept hero died: the nearest group with one of ours near it")
	T.eq(why, "gone", "why=gone")
	state, why = R.MassSteer(state, { hp = 0.9, now = 7, groups = {} })
	T.eq(state.target, nil, "nobody left in reach: no steer")
	T.eq(why, "gone", "why=gone")
	state, why = R.MassSteer(state, { hp = 0.9, now = 8, groups = { group("e", 2, 1100) } })
	T.eq(state.target, "e", "a group back in reach")
	T.eq(why, "gone", "picked again")
	-- Home: under STEER_HOME_HP (0.35), hit or not; then home stays home when the hit runs out.
	T.eq(
		R.MassSteer(state, { hp = 0.6, hurt = true, now = 9, groups = { group("e", 2, 1100) } }).target,
		"e",
		"0.6 hit"
	)
	T.eq(
		R.MassSteer(state, { hp = 0.40, hurt = true, now = 9, groups = { group("e", 2, 1100) } }).target,
		"e",
		"0.40 hit: still above STEER_HOME_HP"
	)
	state, why = R.MassSteer(state, { hp = 0.34, hurt = true, now = 9, groups = { group("e", 2, 1100) } })
	T.eq(state.target, "fountain", "under 0.35 and hit: home")
	T.eq(why, "home", "why=home")
	state, why = R.MassSteer(state, { hp = 0.34, hurt = false, now = 10, groups = { group("e", 2, 1100) } })
	T.eq(state.target, "fountain", "the hit ran out: still home")
	T.eq(why, nil, "no change")
	T.eq(R.MassSteer(nil, { hp = 0.25, now = 1, groups = { group("e", 2, 1100) } }).target, "fountain", "under 0.3")
	T.eq(R.SteerHome({ hp = 0.34 }), true, "under 0.35, not hit: home too")
	T.eq(R.SteerHome({ hp = 0.40 }), false, "0.40 without barrier/retreat: keep rolling")
	-- Two groups that each win on one count (2 heroes, or 1 hero and a low core) never trade places back and forth.
	for _, first in ipairs({ "x", "y" }) do
		local groups = { group("x", 1, 900, { lowCore = true }), group("y", 2, 900) }
		local steer = { target = first, picked = true, since = 0 }
		local changes = 0
		for now = 2, 20, 2 do
			steer, why = R.MassSteer(steer, { hp = 0.9, now = now, groups = groups })
			if why ~= nil then
				changes = changes + 1
			end
		end
		T.ok(changes <= 1, "kept " .. first .. ": at most one change, got " .. changes)
		T.eq(steer.target, "y", "kept " .. first .. ": ends on the two heroes")
	end
end)

-- Game 138 (build 64496b0): 6 of 22 Masses ended how=died. Casts with gate=alone (all mass-blink: t=2164, 2851, 3472,
-- 4235 died, 4435), an engage cast whose target died in the hold (2013), rolls kept on heroes with none of ours near.
T.test("bex rules: game 138 - no Mass with gate=alone, allies at every steer target", function()
	local R = rules()
	-- One enemy hero with none of ours near him is "alone" (t=2014: visage, 0 allies, gate read healthy).
	T.eq(R.RollGate({ heroes = 1, alliesAtGroup = 0, groupHp = 1.0 }), "alone", "one hero, nobody of ours")
	T.eq(R.RollGate({ heroes = 1, alliesAtGroup = 1, groupHp = 0.4 }), nil, "one hurt hero, one ally")
	T.eq(R.RollGate({ heroes = 0, alliesAtGroup = 0 }), "healthy", "no hero: never alone (no roll anyway)")
	-- Madness does not lift "alone" with none of ours there (game 136 t=1013, game 138 t=3838 allies=0).
	T.eq(R.MadnessOpens(2, 3, 0), false, "two turned, no ally: still alone")
	T.eq(R.MadnessOpens(2, 3, 1), true, "two turned, one ally")
	-- The mass-blink opener reads the roll gate at the group.
	local plan = {
		massReady = true,
		blinkReady = true,
		mana = 600,
		massCost = 275,
		heroes = 4,
		dist = 1398,
		outsideReach = true,
		alliesAtGroup = 1,
		hp = 1.0,
		gate = "alone",
	}
	local ok, why = R.MassBlinkPlan(plan)
	T.eq(ok, false, "t=4235: heroes=2 around=3 allies=1 gate=alone: no opener")
	T.eq(why, "gate-alone", "why=gate-alone")
	plan.gate = "healthy"
	T.eq(R.MassBlinkPlan(plan), true, "a healthy group with an ally near: the opener as before")
	-- The steer: a group whose gate says alone is never picked, not first, not gone, not better.
	local function group(id, heroes, dist, gate)
		return { id = id, heroes = heroes, dist = dist, lowCore = false, gate = gate }
	end
	local state, why2 = R.MassSteer(nil, { hp = 1.0, now = 2014, groups = { group("visage", 1, 1456, "alone") } })
	T.eq(state.target, nil, "t=2014: visage alone, no steer")
	T.eq(why2, nil, "no change")
	state = { target = "techies", picked = true, since = 2953 }
	state, why2 = R.MassSteer(state, {
		hp = 1.0,
		now = 2955,
		groups = { group("techies", 1, 978, nil), group("necrolyte", 4, 616, "alone") },
	})
	T.eq(state.target, "techies", "t=2955: the group of 4 with 2 of ours near is no better pick")
	T.eq(why2, nil, "kept")
	-- A kept target alone for STEER_ALONE_DROP in a row is dropped; a shorter read keeps it.
	state = { target = "a", picked = true, since = 0 }
	state = R.MassSteer(state, { hp = 1.0, now = 10, groups = { group("a", 2, 500, "alone"), group("b", 1, 900) } })
	T.eq(state.target, "a", "alone for 0s: kept")
	state = R.MassSteer(state, { hp = 1.0, now = 11, groups = { group("a", 2, 500, nil), group("b", 1, 900) } })
	state = R.MassSteer(state, { hp = 1.0, now = 11.5, groups = { group("a", 2, 500, "alone"), group("b", 1, 900) } })
	T.eq(state.target, "a", "the alone read started again at 11.5")
	state, why2 =
		R.MassSteer(state, { hp = 1.0, now = 13, groups = { group("a", 2, 500, "alone"), group("b", 1, 900) } })
	T.eq(state.target, "b", "alone 1.5s in a row: to the group with one of ours near")
	T.eq(why2, "alone", "why=alone")
	state, why2 = R.MassSteer(
		{ target = "a", picked = true, since = 0, aloneSince = 10 },
		{ hp = 1.0, now = 12, groups = { group("a", 2, 500, "alone") } }
	)
	T.eq(state.target, nil, "alone and no other group: no steer, the modes move her")
	T.eq(why2, "alone", "why=alone")
end)

T.test("bex rules: home under STEER_HOME_HP, barrier only when also low, or when the retreat mode wants out", function()
	local R = rules()
	local function group(id, heroes, dist)
		return { id = id, heroes = heroes, dist = dist, lowCore = false }
	end
	T.eq(R.SteerHomeWhy({ hp = 0.34 }), "hp", "under 0.35: home, hit or not")
	T.eq(R.SteerHomeWhy({ hp = 0.40 }), nil, "above 0.35 without barrier/retreat: keep rolling")
	T.eq(
		R.SteerHomeWhy({ hp = 0.99, barrierGone = true, hurt = true }),
		nil,
		"barrier gone and hit but healthy: keep rolling (match 9142687804 t=3747)"
	)
	T.eq(
		R.SteerHomeWhy({ hp = 0.34, barrierGone = true, hurt = true }),
		"barrier",
		"barrier gone and hit under STEER_HOME_HP"
	)
	T.eq(R.SteerHomeWhy({ hp = 0.99, barrierGone = true, hurt = false }), nil, "barrier gone, nobody hitting her")
	T.eq(R.SteerHomeWhy({ hp = 0.99, barrierGone = false, hurt = true }), nil, "hit on the barrier: keep rolling")
	T.eq(R.SteerHomeWhy({ hp = 0.99, retreat = true }), "retreat", "the retreat mode wants her out (t=3476)")
	local state, why = R.MassSteer(
		{ target = "visage", picked = true, since = 3481 },
		{ hp = 0.34, hurt = true, barrierGone = true, now = 3484, groups = {} }
	)
	T.eq(state.target, "fountain", "home")
	T.eq(why, "home", "why=home")
	T.eq(state.home, "barrier", "home=barrier")
	state, why = R.MassSteer(
		{ target = "visage", picked = true, since = 3481 },
		{ hp = 0.89, hurt = true, barrierGone = true, now = 3747, groups = { group("visage", 2, 800) } }
	)
	T.eq(state.target, "visage", "healthy after BarrierGone: keep the group (t=3747)")
	T.eq(why, nil, "no home")
	-- The barrier, inferred: HP BARRIER_DROP under the most she had in this Mass.
	T.eq(R.BarrierGone(1.0, 1.0), false, "full HP: up")
	T.eq(R.BarrierGone(0.97, 1.0), false, "0.03 lost: regen noise, still up")
	T.eq(R.BarrierGone(0.74, 1.0), true, "t=2957: 1.00 to 0.74, gone")
	-- The retreat reads inside game 138's Masses: which break the hold.
	local reads = {
		{ desire = 0.98, line = 201, age = 0, breaks = true, what = "t=3476 hard-retreat healthy-outnumbered" },
		{ desire = 0.98, line = 202, age = 0.3, breaks = true, what = "t=2853 hard-retreat dies-first" },
		{ desire = 0.90, line = 184, age = 0, breaks = true, what = "t=3737 0.90 (died 3739)" },
		{ desire = 1.10, line = 383, age = 0, breaks = true, what = "t=907 the tower run" },
		{ desire = 0.75, line = 184, age = 0, breaks = false, what = "t=2956 0.75" },
		{ desire = 1.50, line = 388, age = 0, breaks = false, what = "t=3856 complete an item, no enemy near" },
		{ desire = 0.98, line = 201, age = 1.5, breaks = false, what = "a read 1.5s old" },
		-- #406 / match 9142687804: own Shriek / Howling Mass self-disarm (tag 143) must not break the Mass hold.
		{ desire = 0.98, line = 143, age = 0, mass = true, breaks = false, what = "Mass self-disarm tag 143" },
		{ desire = 0.98, line = 143, age = 0, shriek = true, breaks = false, what = "Shriek self-disarm tag 143" },
		{ desire = 0.98, line = 143, age = 0, breaks = true, what = "disarmed outside Mass/Shriek still breaks" },
		-- #407 item 99, game 143: in the Mass the hard retreat (tags 201 / 202) breaks only under 35% HP or with 2+
		-- enemy heroes on her.
		{ desire = 0.98, line = 201, age = 0, mass = true, hp = 0.30, breaks = true, what = "Mass at 30% HP: breaks" },
		{ desire = 0.98, line = 201, age = 0, mass = true, breaks = true, what = "Mass, HP unread: breaks" },
		{
			desire = 0.98,
			line = 201,
			age = 0,
			mass = true,
			hp = 0.95,
			hitters = 1,
			breaks = false,
			what = "t=1947 95%",
		},
		{
			desire = 0.98,
			line = 201,
			age = 0,
			mass = true,
			hp = 0.58,
			hitters = 0,
			breaks = false,
			what = "t=2703 58%",
		},
		{
			desire = 1.0,
			line = 201,
			age = 0,
			mass = true,
			hp = 0.85,
			hitters = 2,
			breaks = true,
			what = "2 heroes on her",
		},
		{ desire = 0.98, line = 202, age = 0, mass = true, hp = 0.80, breaks = false, what = "Mass: the 202 hold too" },
		{ desire = 0.98, line = 201, age = 0, hp = 0.95, breaks = true, what = "outside the Mass: still breaks" },
		{ desire = 0.98, line = 201, age = 0, shriek = true, hp = 0.95, breaks = true, what = "Shriek alone: breaks" },
	}
	for _, read in ipairs(reads) do
		T.eq(R.RetreatBreaksHold(read), read.breaks, read.what)
		-- A read that breaks names no exemption (hold-break gate=-).
		if read.breaks then
			T.eq(R.HoldGate(read), "-", read.what .. ": gate")
		end
	end
	T.eq(R.HoldGate({ line = 143, mass = true }), "self-disarm", "tag 143 in the Mass")
	T.eq(
		R.HoldGate({ line = 201, mass = true, hp = 0.9, hitters = 0 }),
		"mass-ride",
		"healthy hard retreat in the Mass"
	)
end)

T.test(
	"bex rules: no Howling Mass to run away, no roll at a spot with no enemy hero (maintainer, 2026-12-13)",
	function()
		local R = rules()
		-- The save casts of that game: HP 0.10-0.46, a hero on her, allies near.
		for _, hp in ipairs({ 0.10, 0.26, 0.28, 0.34, 0.35, 0.39, 0.46 }) do
			T.eq(
				R.HowlingMass({ heroesNear = 1, hp = hp, hurtByHero = true, alliesNear = 3, ttd = 3.2 }),
				false,
				"no save cast at HP " .. hp
			)
		end
		T.eq(
			R.HowlingMass({ heroesNear = 2, hp = 0.26, hurtByHero = true, alliesNear = 1, teamFight = true }),
			false,
			"a team fight at 0.26 HP is no cast either"
		)
		-- A roll needs an enemy hero at the spot.
		T.eq(
			R.HowlingMass({
				heroesNear = 0,
				hp = 0.99,
				engaging = true,
				clusterHeroes = 0,
				clusterCores = 1,
				clusterDist = 1249,
				alliesAtGroup = 3,
				groupHp = 0.4,
			}),
			false,
			"heroes=0 at the roll spot: no roll"
		)
		T.eq(R.RollStillOn({ heroes = 0, dist = 1249 }), false, "the spot emptied in the hold: dropped")
		T.eq(R.RollStillOn({ heroes = 2, dist = 1600 }), false, "the group moved out of reach: dropped")
		T.eq(R.RollStillOn({ heroes = 2, dist = 1249 }), true, "still there: the roll goes out")
	end
)

T.test("bex rules: Engorge only to finish, save or throw them under our tower (maintainer, 2026-12-12)", function()
	local R = rules()
	T.eq(R.Engorge({ heroesIn = 0, killable = 1 }), false, "nobody in reach")
	T.eq(
		R.Engorge({ heroesIn = 2 }),
		false,
		"two heroes and no purpose: no Engorge (it would hide them from the Shriek)"
	)
	T.eq(select(2, R.Engorge({ heroesIn = 1, killable = 1 })), "finish", "the ejection kills")
	T.eq(select(2, R.Engorge({ heroesIn = 1, allyDying = true })), "save", "off a dying ally")
	local cast, why, dir = R.Engorge({ heroesIn = 2, towerDist = 700 })
	T.eq(cast, true, "our tower 700 away")
	T.eq(why, "tower", "why")
	T.eq(dir, "tower", "dir")
	T.eq(R.Engorge({ heroesIn = 2, towerDist = 1200 }), false, "the tower too far")
	T.eq(select(3, R.Engorge({ heroesIn = 2, alliesAhead = 2 })), "allies", "into two of our heroes")
	T.eq(R.Engorge({ heroesIn = 2, alliesAhead = 1 }), false, "one ally is no reason")
	T.eq(R.Engorge({ heroesIn = 2, killable = 2, shrieking = true }), false, "never while her Shriek runs")
end)

T.test("bex rules: the Tendril goes between Bex and the fight", function()
	local R = rules()
	local x, y = R.TendrilPoint(0, 0, 1000, 0, 900, 0.6)
	T.near(x, 600, 1e-9, "60% of the way")
	T.near(y, 0, 1e-9, "on the line")
	x = R.TendrilPoint(0, 0, 2000, 0, 900, 0.6)
	T.near(x, 900, 1e-9, "no further than the cast range")
	x, y = R.TendrilPoint(5, 5, 5, 5, 900)
	T.eq(x, 5, "same spot")
end)

T.test("bex rules: stop the Shriek when the HP loss would kill her within a second", function()
	local R = rules()
	T.eq(
		select(2, R.ShriekStop({ emptyFor = 0, hp = 0.5, hurtByHero = true, hpLossPerSec = 0.5 })),
		"dying",
		"50% left, 50%/s"
	)
	T.eq(
		R.ShriekStop({ emptyFor = 0, hp = 0.5, hurtByHero = true, hpLossPerSec = 0.2 }),
		false,
		"50% left, 20%/s: keep on"
	)
	T.eq(R.ShriekStop({ emptyFor = 0, hp = 0.5, hurtByHero = false }), false, "no loss")
end)

T.test("bex rules: the densest spot for Cosmic Horrors", function()
	local R = rules()
	local x, y, count = R.DensestPoint({ { x = 0, y = 0 }, { x = 300, y = 0 }, { x = 2000, y = 0 } }, 275)
	T.eq(count, 2, "two heroes 300 apart fit one 275 circle through their middle")
	T.near(x, 150, 1e-9, "the middle")
	T.near(y, 0, 1e-9, "on the line")
	x, y, count = R.DensestPoint({}, 275)
	T.eq(x, nil, "no heroes: no spot")
	T.eq(count, 0, "count 0")
end)

T.test("bex rules: Horrors reach is cast range only (no blob radius; maintainer 2026-12-14)", function()
	local R = rules()
	T.eq(R.HorrorsReachMax(900, 275), 900, "no Aether Lens: cast range only")
	T.eq(R.HorrorsReachMax(1100, 275), 1100, "Aether Lens: still cast range only")
	T.eq(R.HorrorsReachMax(1100, 324), 1100, "wider impact_radius does not extend the gate")
	T.eq(R.HorrorsReach(900, 900, 275), true, "on cast range")
	T.eq(R.HorrorsReach(901, 900, 275), false, "1 past cast range: no harass")
	T.eq(R.HorrorsReach(1100, 900, 275), false, "old edge reach (1100) is out")
end)

T.test("bex rules: farm Cosmic Horrors needs creeps and mana, not a hero", function()
	local R = rules()
	T.eq(R.FarmHorrors({ creeps = 3, canSpend = true }), true, "3 creeps and mana")
	T.eq(R.FarmHorrors({ creeps = 2, canSpend = true }), false, "two creeps are no wave")
	T.eq(R.FarmHorrors({ creeps = 4, canSpend = false }), false, "no mana")
	T.eq(R.HorrorsOrderOk("farm", 0), true, "farm with heroes=0 is fine")
end)

T.test("bex rules: hold Cosmic Horrors when the wanted spot is far past its reach", function()
	local R = rules()
	local max = R.HorrorsReachMax(900, 275)
	T.eq(R.HorrorsHold(max, max), false, "on max reach")
	T.eq(R.HorrorsHold(max + 46, max), false, "46 past max")
	T.eq(R.HorrorsHold(max + 51, max), true, "51 past max")
end)

T.test("bex rules: the densest Shriek aim", function()
	local R = rules()
	-- Three heroes along +x, one off to the side: the aim through the line takes all three.
	local points = { { x = 400, y = 0 }, { x = 700, y = 60 }, { x = 1000, y = -60 }, { x = 0, y = 800 } }
	local ax, ay, count = R.ShriekAim(0, 0, points, 1100, 30)
	T.eq(count, 3, "three in the cone")
	T.ok(ax > 0 and math.abs(ay) < 100, "aimed along the line")
	T.eq(select(3, R.ShriekAim(0, 0, {}, 1100, 30)), 0, "no heroes")
end)

T.test("bex rules: the combo needs all three spells and their mana", function()
	local R = rules()
	local all = { graspReady = true, horrorsReady = true, shriekReady = true, mana = 400, cost = 330 }
	T.eq(R.ComboReady(all), true, "ready")
	all.mana = 300
	T.eq(R.ComboReady(all), false, "not the mana for all three")
	T.eq(
		R.ComboReady({ graspReady = true, horrorsReady = false, shriekReady = true, mana = 900, cost = 330 }),
		false,
		"Horrors down"
	)
end)

T.test("bex rules: Grasp first on an anchor with two, then horror first, then an anchor with one (game 131)", function()
	local R = rules()
	local variant, caught, rooted =
		R.ComboPlan({ graspFirst = { caught = 3, rooted = 2 }, horrorFirst = { caught = 2, rooted = 2 } })
	T.eq(variant, "grasp-first", "an anchor with three")
	T.eq(caught, 3, "caught")
	T.eq(rooted, 2, "rooted")
	variant = R.ComboPlan({ graspFirst = { caught = 2, rooted = 1 }, horrorFirst = { caught = 3, rooted = 3 } })
	T.eq(variant, "grasp-first", "an anchor with two still goes first")
	variant, caught, rooted =
		R.ComboPlan({ graspFirst = { caught = 1, rooted = 1 }, horrorFirst = { caught = 1, rooted = 2 } })
	T.eq(variant, "horror-first", "no anchor with two, one circle roots two")
	T.eq(rooted, 2, "rooted")
	-- Maintainer, live game 131: "no need to limit grasp to 2+ enemy hero, 1 hero is fine".
	variant, caught = R.ComboPlan({ graspFirst = { caught = 1, rooted = 1 }, horrorFirst = { caught = 3, rooted = 1 } })
	T.eq(variant, "grasp-first", "one caught, one rooted: Grasp first on the one-hero anchor")
	T.eq(caught, 1, "caught=1")
	T.eq(R.ComboPlan({ horrorFirst = { caught = 3, rooted = 1 } }), nil, "no anchor, one rooted: no combo")
	T.eq(R.ComboPlan({ graspFirst = { caught = 0, rooted = 0 } }), nil, "an anchor that catches nobody")
	T.eq(R.ComboPlan({ graspFirst = { caught = 2, rooted = 0 } }), "grasp-first", "Grasp first alone")
end)

-- 3. bots/heroes/hero_bex.lua ---------------------------------------------------------------------------------------

local CAST_RANGE = { bex_cosmic_horrors = 900, bex_eldritch_grasp = 700, bex_shriek = 1100, bex_tendril = 900 }
local VALUES = { impact_radius = 275, tentacle_range = 425, radial_blast_radius = 550, radius = 350 }

local function loadBex()
	Stub.reset({ hero = BEX, slot = 4 })
	local ok, X = Stub.load("bots/heroes/hero_bex")
	if not ok then
		error(tostring(X), 0)
	end
	return X
end

-- Makes the named Bex abilities ready and records every order.
local function ready(names)
	local bot = GetBot()
	for _, name in ipairs(names) do
		local ability = bot:GetAbilityByName(name)
		ability.IsFullyCastable = function()
			return true
		end
		ability.IsTrained = function()
			return true
		end
		ability.GetCastRange = function()
			return CAST_RANGE[name] or 0
		end
		ability.GetCastPoint = function()
			return 0.3
		end
		ability.GetSpecialValueInt = function(_, key)
			return VALUES[key] or 0
		end
	end
	local orders = {}
	local function record(_, ability)
		orders[#orders + 1] = ability:GetName()
	end
	bot.Action_UseAbility = record
	bot.Action_UseAbilityOnLocation = record
	bot.Action_UseAbilityOnEntity = record
	bot.ActionQueue_UseAbilityOnLocation = record
	bot.ActionQueue_UseAbilityOnEntity = record
	for _, enemy in ipairs(Stub.teams[GetOpposingTeam()]) do
		enemy._loc = bot._loc + Vector(9000, 0, 0)
	end
	return bot, orders
end

local function printed(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- An enemy hero rooted by Cosmic Horrors with `left` seconds of the root to go (as Fu.GetModifierTime reads it).
local ROOTED = "modifier_bex_cosmic_horrors_rooted"
local function RootFor(enemy, left)
	enemy.HasModifier = function(_, name)
		return name == ROOTED
	end
	enemy.IsRooted = function()
		return true
	end
	enemy.NumModifiers = function()
		return 1
	end
	enemy.GetModifierName = function(_, i)
		return i == 0 and ROOTED or ""
	end
	enemy.GetModifierRemainingDuration = function()
		return left
	end
end

T.test("bex: SkillsComplement runs with nothing ready, and with everything ready and nobody near", function()
	local X = loadBex()
	X.SkillsComplement()
	local _, orders = ready({
		"bex_cosmic_horrors",
		"bex_eldritch_grasp",
		"bex_shriek",
		"bex_howling_mass",
		"bex_engorge",
		"bex_tendril",
	})
	X.SkillsComplement()
	T.eq(#orders, 0, "no enemy near: no cast")
end)

T.test("bex: Cosmic Horrors on the fight target", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors" })
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = bot._loc + Vector(500, 0, 0)
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetTarget = function()
		return enemy
	end
	X.SkillsComplement()
	T.eq(orders[1], "bex_cosmic_horrors", "the root goes out")
	T.ok(printed("%[SHy%-BEX%] t=%d+ bex cosmic%-horrors why=engage"), "the [SHy-BEX] line names the rule")
end)

T.test("bex: an empty Shriek cone is stopped, and the end is logged", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_shriek", "bex_shriek_stop" })
	local shriek = bot:GetAbilityByName("bex_shriek")
	local channeling = true
	bot.IsChanneling = function()
		return channeling
	end
	bot.GetCurrentActiveAbility = function()
		return channeling and shriek or nil
	end
	-- Shriek Stop shows only while she shrieks (the [SHy-API] dump: bex_shriek_stop(h)).
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return not channeling
	end
	bot._bexShriek = { start = 0, lastHit = 0, why = "test", seen = {} }
	Stub.time = 0.3
	X.SkillsComplement()
	T.eq(#orders, 0, "0.3s without a hero in the cone: keep channelling")
	Stub.time = 0.8
	X.SkillsComplement()
	T.eq(orders[1], "bex_shriek_stop", "0.8s empty: stop")
	channeling = false
	Stub.time = 0.9
	X.SkillsComplement()
	T.ok(printed("shriek%-end secs=0%.9 heroesMax=0 how=empty why=test"), "the end line")
	T.eq(bot._bexShriek, nil, "state cleared")
end)

-- 4. Rubick ---------------------------------------------------------------------------------------------------------

T.test("bex: Rubick's steal values and his Bex handler", function()
	Stub.reset({ hero = "npc_dota_hero_rubick", slot = 4 })
	local Steal = require(GetScriptDirectory() .. "/lib/systems/spell_steal_rules")
	T.eq(select(2, Steal.Value("bex_cosmic_horrors")), "area_disable", "Cosmic Horrors roots an area")
	T.eq(select(2, Steal.Value("bex_howling_mass")), "big", "The Howling Mass is an ultimate")
	T.eq(select(2, Steal.Value("bex_shriek")), "weak", "a Shriek he never casts is replaced by any steal")
	local ok, Handler = Stub.load("bots/lib/hero/rubick_hero/bex")
	if not ok then
		error(tostring(Handler), 0)
	end
	local bot = GetBot()
	local shriek = bot:GetAbilityByName("bex_shriek")
	shriek.IsFullyCastable = function()
		return true
	end
	T.eq(Handler.ConsiderStolenSpell(shriek), true, "a stolen Shriek is held, not cast")
	T.eq(Handler.ConsiderStolenSpell(bot:GetAbilityByName("lion_impale")), nil, "not Bex's spell")
end)

-- 5. Drafting -------------------------------------------------------------------------------------------------------

T.test("bex: in the drafting pool, mid first (maintainer trial), below the always-candidate weight", function()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5 })
	local weights = data("hero_pos_weights").GetHeroPositions()[BEX]
	T.ok(weights ~= nil, "Bex has position weights (the pool and forced test picks need them)")
	T.eq(table.concat(weights, ","), "5,45,5,25,20", "hand weights: pos 2, then pos 4 and 5")
	T.ok(string.find(T.read("bots/hero_selection.lua"), '"npc_dota_hero_bex",', 1, true), "on the weak-hero list")
end)

-- 6. The skill list and the Eldritch Grasp self-cast probe --------------------------------------------------------

-- Bex's real ability slots from tests/data/hero_abilities.lua (the client 7029 game files).
local function bexSlots()
	local fixture = assert(loadstring(T.read("tests/data/hero_abilities.lua"), "hero_abilities"))()
	local entries = {}
	for _, entry in ipairs(fixture.bex) do
		local name, flags = string.match(entry .. "|", "^([^|]*)|([^|]*)")
		entries[#entries + 1] = {
			name = name,
			ultimate = string.find(flags, "u") ~= nil,
			hidden = string.find(flags, "h") ~= nil,
			behavior = string.find(flags, "n") ~= nil and DOTA_ABILITY_BEHAVIOR_NOT_LEARNABLE or 0,
		}
	end
	return entries
end

T.test("bex: the skill list takes the talents the file names", function()
	Stub.reset({ hero = BEX, slot = 4 })
	Stub.setSlots(GetBot(), bexSlots())
	local ok, X = Stub.load("bots/heroes/hero_bex")
	if not ok then
		error(tostring(X), 0)
	end
	local list = X.sSkillList
	T.eq(list[1], "bex_cosmic_horrors", "point 1")
	T.eq(list[6], "bex_howling_mass", "point 6")
	T.eq(list[10], "special_bonus_unique_bex_cosmic_horrors_cooldown", "level 10 talent")
	T.eq(list[15], "special_bonus_unique_bex_howling_mass_cooldown", "level 15 talent")
	T.eq(list[18], "special_bonus_unique_bex_madness_magic_resist_debuff_per_stack", "level 20 talent")
	T.eq(list[19], "special_bonus_unique_bex_madness_debuff_duration", "level 25 talent")
end)

T.test("bex: mid (maintainer trial) maxes Shriek first and takes the Grasp radius talent", function()
	Stub.reset({ hero = BEX, slot = 2 })
	Stub.setSlots(GetBot(), bexSlots())
	local ok, X = Stub.load("bots/heroes/hero_bex")
	if not ok then
		error(tostring(X), 0)
	end
	local list = X.sSkillList
	local shriekRanks = 0
	for point = 1, 7 do
		if list[point] == "bex_shriek" then
			shriekRanks = shriekRanks + 1
		end
	end
	T.eq(shriekRanks, 4, "Shriek maxed by level 7")
	T.eq(list[1], "bex_cosmic_horrors", "a point of Cosmic Horrors at level 1")
	T.eq(list[3], "bex_eldritch_grasp", "Eldritch Grasp at level 3: the combo is up")
	T.eq(list[10], "special_bonus_unique_bex_eldritch_grasp_radius", "level 10 talent")
	T.ok(X.sBuyList ~= nil and #X.sBuyList > 0, "a pos 2 item list")
end)

T.test("bex: the self-cast probe of Eldritch Grasp reads refused, or ok, 1.5s later", function()
	local X = loadBex()
	local bot = ready({ "bex_eldritch_grasp" })
	bot._bexGraspSelfAt = 0
	Stub.time = 1.0
	T.eq(X.ConsiderEldritchGrasp(), BOT_ACTION_DESIRE_NONE, "no Grasp while the probe is open")
	Stub.time = 1.6
	X.SkillsComplement()
	T.ok(printed("grasp%-self%-refused cd=0"), "no cooldown: refused")
	T.eq(bot._bexGraspSelfRefused, true, "no more self casts")
	T.eq(bot._bexGraspSelfAt, nil, "probe closed")

	X = loadBex()
	bot = ready({ "bex_eldritch_grasp" })
	bot:GetAbilityByName("bex_eldritch_grasp").GetCooldownTimeRemaining = function()
		return 12
	end
	bot._bexGraspSelfAt = 0
	Stub.time = 1.6
	X.SkillsComplement()
	T.ok(printed("grasp%-self%-ok cd=12%.0"), "a cooldown: the game took it")
	T.eq(bot._bexGraspSelfOk, true, "self casts allowed without a probe")
	T.eq(bot._bexGraspSelfRefused, nil, "not refused")
end)

-- 7. The combo (maintainer trial, 2026-12-12) ------------------------------------------------------------------------

-- The two-hero scene of the combo: an ally 600 ahead of her, enemy heroes 200 and 150 from him (800 and 618 from her,
-- outside COMBO_CLOSE 600). Returns X, bot, orders, ally, enemies, held (the modifiers the two carry), moves.
local function comboScene()
	local X = loadBex()
	local bot, orders = ready({ "bex_eldritch_grasp", "bex_cosmic_horrors", "bex_shriek", "bex_shriek_stop" })
	local ally
	for _, unit in ipairs(Stub.teams[GetTeam()]) do
		if unit ~= bot and ally == nil then
			ally = unit
		end
	end
	ally._loc = bot._loc + Vector(600, 0, 0)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = ally._loc + Vector(200, 0, 0)
	enemies[2]._loc = ally._loc + Vector(0, 150, 0)
	local held = {}
	for i = 1, 2 do
		enemies[i].HasModifier = function(_, name)
			return held[name] == true
		end
	end
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetTarget = function()
		return enemies[1]
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	return X, bot, orders, ally, enemies, held, moves
end

T.test("bex: the combo, Grasp first: Grasp, walk back, Horrors to land with the pull, Shriek at the anchor", function()
	local X, bot, orders, ally, _, held, moves = comboScene()
	local grasp, horrors, shriek =
		bot:GetAbilityByName("bex_eldritch_grasp"),
		bot:GetAbilityByName("bex_cosmic_horrors"),
		bot:GetAbilityByName("bex_shriek")

	Stub.time = 0
	X.SkillsComplement()
	T.eq(orders[1], "bex_eldritch_grasp", "step 1: Eldritch Grasp")
	T.ok(printed("combo variant=grasp%-first anchor=%S+ kind=hero caught=2 step=grasp at=0%.0"), "the grasp line")
	T.ok(bot._bexCombo ~= nil and bot._bexCombo.anchor == ally, "on the ally next to both heroes")

	grasp.GetCooldownTimeRemaining = function()
		return 20
	end
	grasp.IsFullyCastable = function()
		return false
	end
	held["modifier_bex_eldritch_grasp_latch"] = true
	Stub.time = 0.1
	X.SkillsComplement()
	T.eq(#orders, 1, "no Horrors at once (it would land 2s before the pull)")
	local combo = bot._bexCombo
	-- Pull at 3.0 + (200 - 150) / 1800; Horrors 1.05s before it; the Shriek request after the Horrors lock.
	T.near(combo.horrorsAt, 3.0 + 50 / 1800 - 1.05, 1e-6, "horrorsAt")
	T.near(combo.shriekAt, combo.horrorsAt + 0.4, 1e-6, "shriekAt")
	T.ok(#moves == 1, "she walks back")
	local backDist = GetUnitToLocationDistance(ally, moves[1])
	T.near(backDist, 950, 1, "to 950 from the anchor (Horrors 900 + 275 - 75 - 150)")
	T.ok(moves[1].x < bot._loc.x, "away from the enemies")
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 0.1, "the hold keeps the modes off")
	T.ok(printed("combo variant=grasp%-first anchor=%S+ kind=hero caught=2 step=back at=0%.%d dist=600"), "back line")

	Stub.time = 1.0
	X.CastHoldTick()
	T.eq(#orders, 1, "still waiting at 1.0")
	Stub.time = 2.0
	X.CastHoldTick()
	T.eq(orders[2], "bex_cosmic_horrors", "step 2: Cosmic Horrors at 2.0s")
	T.ok(printed("combo variant=grasp%-first anchor=%S+ kind=hero caught=2 step=horrors at=2%.0"), "horrors line")

	horrors.GetCooldownTimeRemaining = function()
		return 16
	end
	horrors.IsFullyCastable = function()
		return false
	end
	Stub.time = 2.1
	X.CastHoldTick()
	Stub.time = 2.2
	X.CastHoldTick()
	T.eq(#orders, 2, "the Shriek waits for its time")
	Stub.time = 2.45
	X.CastHoldTick()
	T.ok(bot._bexPending ~= nil and bot._bexPending.why == "combo", "the Shriek asked for")
	T.ok(printed("combo variant=grasp%-first anchor=%S+ kind=hero caught=2 step=shriek at=2%.%d"), "shriek line")
	Stub.time = 2.9
	X.CastHoldTick()
	T.eq(orders[3], "bex_shriek", "step 3: the Shriek at the anchor, once the hold wait is over")

	held["modifier_bex_cosmic_horrors_rooted"] = true
	local channeling = true
	bot.IsChanneling = function()
		return channeling
	end
	bot.GetCurrentActiveAbility = function()
		return channeling and shriek or nil
	end
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return not channeling
	end
	shriek.IsFullyCastable = function()
		return false
	end
	Stub.time = 3.2
	X.CastHoldTick()
	channeling = false
	Stub.time = 6.0
	X.CastHoldTick()
	Stub.time = 6.1
	X.SkillsComplement()
	T.ok(
		printed(
			"combo%-end variant=grasp%-first caught=2 rooted=2 shriekHits=%d+ pulled=2 planned=2 how=shriek secs=%S+ minEnemyDist=%d+ kind=hero"
		),
		"the end line"
	)
	T.eq(bot._bexCombo, nil, "combo state cleared")
	T.eq(bot._castHoldUntil, nil, "the hold is released when the Shriek ends")
end)

-- 8. Game 126: Shriek is no engine channel, and the Mass has a 1.0s cast point ---------------------------------------

T.test("bex: a Shriek whose cooldown shows counts as started even when IsChanneling stays false", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_shriek", "bex_shriek_stop" })
	local shriek = bot:GetAbilityByName("bex_shriek")
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return true
	end
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	-- A hero in the cone (facing 0 is +x), so the empty-cone stop does not end it.
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(500, 0, 0)
	Stub.time = 0
	X.CastShriek(bot._loc + Vector(500, 0, 0), "test")
	T.eq(orders[1], "bex_shriek", "the outpost hold is on: the order goes out at once")
	T.ok(bot._castHoldUntil ~= nil, "cast hold on")
	shriek.GetCooldownTimeRemaining = function()
		return 20
	end
	Stub.time = 0.7
	X.CastHoldTick()
	T.ok(
		printed("shriek%-probe secs=0%.7 channel=false ability=false active=false stop=false cd=true"),
		"the probe line"
	)
	T.eq(bot._bexShriek ~= nil and bot._bexShriek.running, true, "running on the cooldown signal")
	Stub.time = 4.1
	X.CastHoldTick()
	T.ok(bot._bexShriek ~= nil, "still on before the 4.0s channel time")
	Stub.time = 4.8
	X.CastHoldTick()
	T.ok(printed("shriek%-end secs=4%.8 heroesMax=1 how=ended%-timer why=test seen=cd coneDmg=0"), "the end line")
	T.eq(bot._castHoldUntil, nil, "hold released")
end)

T.test("bex: a Shriek that never shows is never-started, with the mode and the hold released", function()
	local X = loadBex()
	local bot = ready({ "bex_shriek", "bex_shriek_stop" })
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return true
	end
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	Stub.time = 0
	X.CastShriek(bot._loc + Vector(500, 0, 0), "test")
	Stub.time = 1.3
	X.SkillsComplement()
	T.ok(printed("shriek%-end secs=0 how=never%-started why=test mode=%d+ disabled=false"), "never-started kept")
	T.eq(bot._bexShriek, nil, "state cleared")
	T.eq(bot._castHoldUntil, nil, "hold released")
end)

T.test(
	"bex: The Howling Mass waits for the hold, then holds its cast point; a miss logs the HP at the order",
	function()
		local X = loadBex()
		local bot, orders = ready({ "bex_howling_mass" })
		-- The fight is still there when the order goes out (a team-fight cast with nobody within 600 is dropped).
		Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(400, 0, 0)
		local mode = BOT_MODE_ATTACK
		bot.GetActiveMode = function()
			return mode
		end
		Stub.time = 0
		X.Request("mass", nil, "teamfight")
		T.eq(#orders, 0, "attack mode active: the order waits for the hold")
		mode = BOT_MODE_OUTPOST or 26
		Stub.time = 0.2
		X.SkillsComplement()
		T.eq(orders[1], "bex_howling_mass", "the hold is on: the Mass goes out")
		T.ok(printed("howling%-mass why=teamfight heroes=%d+ hp=%S+ held=true waited=0%.20"), "the cast line")
		T.ok(bot._castHoldUntil ~= nil, "the cast point is held")
		Stub.time = 1.8
		X.SkillsComplement()
		T.ok(
			printed("howling%-mass%-missed why=teamfight castHp=%S+ secs=1%.6 disabled=false"),
			"missed, with the HP at the order"
		)
		T.eq(bot._castHoldUntil, nil, "hold released")
	end
)

T.test(
	"bex: game 132 - a missed Mass says what the desire reads saw in the cast point, and the thinks (t=1757)",
	function()
		-- Game 132, t=1755: the Mass went out under the outpost hold and the cast hold, the modifier never showed, she
		-- was moved, and no hero-script think ran until the hold ended (the missed line came 2.2s after the order). The
		-- outpost desire reads go on under the hold and sample the cast point (bot._bexMassSample).
		local X = loadBex()
		local bot, orders = ready({ "bex_howling_mass" })
		Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(400, 0, 0)
		local holdMode, defendMode = BOT_MODE_OUTPOST or 26, BOT_MODE_DEFEND_TOWER_MID or 12
		local mode, casting = BOT_MODE_ATTACK, false
		bot.GetActiveMode = function()
			return mode
		end
		bot.IsCastingAbility = function()
			return casting
		end
		Stub.time = 0
		X.Request("mass", nil, "teamfight")
		mode = holdMode
		Stub.time = 0.2
		X.SkillsComplement()
		T.eq(orders[1], "bex_howling_mass", "the Mass goes out under the hold")
		-- Regression guard (it held in game 132 too): the hold covers the 1.0s cast point.
		T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil >= 0.2 + 1.0, "the hold covers the cast point")
		T.eq(bot._bexMassSample, X.SampleMassWait, "the outpost desire gets the sampler")
		casting = true
		Stub.time = 0.5
		bot._bexMassSample()
		Stub.time = 0.9
		bot._bexMassSample()
		casting = false
		bot._loc = bot._loc + Vector(450, 0, 0)
		Stub.time = 1.3
		bot._bexMassSample()
		mode = defendMode
		Stub.time = 2.4
		X.SkillsComplement()
		T.ok(
			printed(
				"howling%-mass%-missed why=teamfight castHp=%S+ secs=2%.2 disabled=false mode="
					.. defendMode
					.. " phase=0%.7 thinks=1 gap=2%.2 reads=3 moved=450 far=450 hp=%S+ cd=%S+ modes="
					.. holdMode
					.. ">"
					.. defendMode
			),
			"the missed line names the cast phase, the thinks, the reads, how far she was moved and the modes"
		)
	end
)

T.test("bex: a roll whose spot emptied during the hold is dropped, not cast (live game 7132d75)", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_howling_mass" })
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	Stub.time = 0
	X.Request("mass", nil, "roll")
	T.eq(#orders, 0, "no enemy hero in reach: no Mass")
	T.ok(printed("hold%-drop cause=no%-group kind=mass why=roll heroes=0"), "the drop line")
	T.eq(bot._bexMass, nil, "no Mass tracked")
end)

-- The mass-blink scene of live game 131: two enemy heroes 1000 from her, an ally 300 short of them, Mass and Blink ready,
-- the outpost hold on. Returns X, bot, orders, blink, inMass (set it to put her in the Mass), enemies.
local function massBlinkScene()
	local X = loadBex()
	local bot, orders = ready({ "bex_howling_mass" })
	local mass = bot:GetAbilityByName("bex_howling_mass")
	mass.GetCastPoint = function()
		return 1.0
	end
	mass.GetSpecialValueFloat = function(_, key)
		return key == "transform_duration" and 0.5 or 0
	end
	local blink = Stub.newAbility("item_blink", bot)
	blink.IsFullyCastable = function()
		return true
	end
	bot._items[0] = blink
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	local ally
	for _, unit in ipairs(Stub.teams[GetTeam()]) do
		if unit ~= bot then
			ally = ally or unit
			unit._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	ally._loc = bot._loc + Vector(700, 0, 0)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(1000, 0, 0)
	enemies[2]._loc = bot._loc + Vector(1000, 150, 0)
	local state = { inMass = false }
	bot.HasModifier = function(_, name)
		return state.inMass and name == "modifier_bex_howling_mass"
	end
	return X, bot, orders, blink, state, enemies
end

T.test("bex: live game 131 - the Mass from outside the fight, then Blink into the group 1.5s later", function()
	local X, bot, orders, _, state, enemies = massBlinkScene()
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_howling_mass", "the Mass from where she stands")
	T.ok(printed("mass%-blink step=cast at=%S+ dist=10%d%d heroes=2 blinkCd=0%.0 why=ally"), "the cast line")
	T.ok(printed("howling%-mass why=mass%-blink heroes=2"), "the Mass line")
	T.eq(X.BlinkInitiateGate(enemies[1]), false, "no generic blink-initiate on top")
	T.ok(printed("blink%-gate skip why=mass%-blink"), "the gate line")
	-- The Mass is up after the cast point; the blink waits for the transform.
	state.inMass = true
	Stub.time = 11.0
	X.CastHoldTick()
	Stub.time = 11.4
	X.CastHoldTick()
	T.eq(#orders, 1, "no order before cast point + transform")
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 11.4, "the hold stays on for the blink")
	Stub.time = 11.5
	X.CastHoldTick()
	T.eq(orders[2], "item_blink", "Blink 1.5s after the Mass order")
	T.eq(#orders, 2, "nothing else in that think")
	T.ok(printed("mass%-blink step=blink at=%S+ dist=10%d%d heroes=2 blinkCd=0%.0 why=ally"), "the blink line")
	-- She landed in the group.
	bot._loc = bot._loc + Vector(1000, 75, 0)
	Stub.time = 11.7
	X.CastHoldTick()
	T.eq(#orders, 2, "no Mass order until the blink is measured")
	Stub.time = 12.0
	X.CastHoldTick()
	T.ok(printed("mass%-blink%-result moved=1003 ok=true"), "the result line")
	T.eq(bot._bexMassNoItems, nil, "items work in the Mass")
	T.eq(X.MassBlinkBusy(), false, "the opener is done")
end)

T.test("bex: live game 131 - a blink refused twice turns the opener off for the game", function()
	local X, bot, orders, _, state = massBlinkScene()
	Stub.time = 10
	X.SkillsComplement()
	state.inMass = true
	Stub.time = 11.5
	X.CastHoldTick()
	T.eq(orders[2], "item_blink", "the blink order")
	Stub.time = 12.0
	X.CastHoldTick()
	T.ok(printed("mass%-blink%-result moved=0 ok=false verdict=refused try=1 blinkCd=0%.0"), "not moved, no cooldown")
	T.eq(orders[3], "item_blink", "one refusal: tried once more")
	T.eq(bot._bexMassNoItems, nil, "not judged on one refusal")
	Stub.time = 12.5
	X.CastHoldTick()
	T.ok(printed("mass%-blink%-result moved=0 ok=false verdict=refused try=2"), "refused again")
	T.ok(printed("mass%-blink step=fail at=%S+ dist=0 heroes=2 blinkCd=0%.0 why=no%-item%-in%-mass"), "the fail line")
	T.eq(bot._bexMassNoItems, true, "marked for the game")
	T.eq(#orders, 3, "no third blink")
	-- The next Mass ready: no opener.
	state.inMass = false
	bot._bexMass = nil
	Stub.time = 200
	X.SkillsComplement()
	local casts = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "mass%-blink step=cast") then
			casts = casts + 1
		end
	end
	T.eq(casts, 1, "no second opener")
end)

T.test("bex: live game 131 - a Blink hit onto cooldown in the transform is a fail, not a verdict on items", function()
	local X, bot, orders, blink, state = massBlinkScene()
	Stub.time = 10
	X.SkillsComplement()
	state.inMass = true
	blink.IsFullyCastable = function()
		return false
	end
	blink.GetCooldownTimeRemaining = function()
		return 3
	end
	Stub.time = 11.5
	X.CastHoldTick()
	T.eq(#orders, 1, "no blink order")
	T.ok(printed("mass%-blink step=fail at=%S+ dist=0 heroes=2 blinkCd=3%.0 why=blink%-cd"), "the fail line")
	T.eq(bot._bexMassNoItems, nil, "items not judged")
end)

T.test("bex: in The Howling Mass the items are probed once, 1s in", function()
	local X = loadBex()
	local bot = ready({})
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	local bkb = Stub.newAbility("item_black_king_bar", bot)
	bkb.IsFullyCastable = function()
		return true
	end
	local boots = Stub.newAbility("item_arcane_boots", bot)
	boots.GetCooldownTimeRemaining = function()
		return 20
	end
	bot._items[0], bot._items[1] = bkb, boots
	bot._bexMass = { start = 9, loc = bot._loc, why = "teamfight", castHp = 1 }
	Stub.time = 10
	X.SkillsComplement()
	T.eq(printed("mass%-items"), nil, "not before 1s in the Mass")
	Stub.time = 11.1
	X.SkillsComplement()
	T.ok(
		printed("mass%-items black_king_bar=castable,arcane_boots=cd muted=false hold=%a+ why=teamfight"),
		"the probe line"
	)
	Stub.time = 13
	X.SkillsComplement()
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "mass%-items") then
			count = count + 1
		end
	end
	T.eq(count, 1, "once per Mass")
end)

T.test("bex: one spell order at a time (game 126: Shriek, Grasp and Mass in one second)", function()
	local X = loadBex()
	local bot = ready({ "bex_eldritch_grasp" })
	local grasp = bot:GetAbilityByName("bex_eldritch_grasp")
	Stub.time = 0
	X.Lock(grasp, 0)
	T.eq(X.OrderLocked(), true, "locked right after the order")
	grasp.GetCooldownTimeRemaining = function()
		return 14
	end
	T.eq(X.OrderLocked(), false, "free once the cooldown shows")
	X.Lock(grasp, 0)
	grasp.GetCooldownTimeRemaining = function()
		return 0
	end
	Stub.time = 0.4
	T.eq(X.OrderLocked(), false, "free after 0.35s past the cast point")
end)

T.test("bex: the outpost mode holds Bex while she asks for it or casts", function()
	T.ok(
		string.find(T.read("bots/mode_outpost_generic.lua"), 'heroSpecificDesire["npc_dota_hero_bex"]', 1, true),
		"a Bex hold desire"
	)
end)

T.test("bex: a wanted stop with Shriek Stop hidden ends a Shriek seen only by its cooldown", function()
	local X = loadBex()
	local bot = ready({ "bex_shriek", "bex_shriek_stop" })
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return true
	end
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	Stub.time = 0
	X.CastShriek(bot._loc + Vector(500, 0, 0), "test")
	bot:GetAbilityByName("bex_shriek").GetCooldownTimeRemaining = function()
		return 20
	end
	Stub.time = 0.7
	X.CastHoldTick()
	Stub.time = 0.8
	X.CastHoldTick()
	T.ok(printed("shriek%-end secs=0%.8 heroesMax=0 how=stop%-unavailable"), "ended, not held for 4s")
	T.eq(bot._castHoldUntil, nil, "hold released")
end)

T.test("bex: inside The Howling Mass she rolls at the enemy group and holds the modes off", function()
	local X = loadBex()
	local bot = ready({})
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(1000, 0, 0)
	enemies[2]._loc = bot._loc + Vector(1100, 100, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(#moves, 1, "one move order")
	T.ok(moves[1].x - bot._loc.x > 900, "toward the two heroes")
	T.ok(printed("howling%-mass%-steer target=%S+ cores=%d+ heroes=2 dist=%d+"), "the steer line")
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 10, "the mode hold is on while she rolls")
end)

-- 9. Tendril from Beyond (Scepter) -----------------------------------------------------------------------------------

T.test("bex rules: the Tendril goes on the line to the enemy group, short of it", function()
	local R = require(GetScriptDirectory() .. "/lib/systems/bex_rules")
	local points = { { x = 1200, y = 0 }, { x = 1300, y = 100 }, { x = 0, y = 3000 } }
	local x, y, heroes = R.TendrilSpot(0, 0, points, 900, 800, 400)
	-- The group's middle is (1250, 50); the spot is 400 short of it on the line from Bex.
	local dist = math.sqrt(1250 * 1250 + 50 * 50)
	T.near(x, 1250 / dist * (dist - 400), 1e-6, "400 short of the group's middle")
	T.near(y, 50 / dist * (dist - 400), 1e-6, "on the line")
	T.eq(heroes, 2, "both heroes in its reach, not the far one")
	x = R.TendrilSpot(0, 0, { { x = 3000, y = 0 } }, 900, 800, 400)
	T.near(x, 900, 1e-6, "at most the cast range")
	T.eq(R.TendrilSpot(0, 0, {}, 900, 800, 400), nil, "no heroes")
end)

T.test("bex: Tendril from Beyond in a fight, with the [SHy-BEX] tendril line", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_tendril" })
	bot:GetAbilityByName("bex_tendril").GetSpecialValueInt = function(_, key)
		return key == "attack_range" and 800 or 0
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(1200, 0, 0)
	enemies[2]._loc = bot._loc + Vector(1300, 100, 0)
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetTarget = function()
		return enemies[1]
	end
	X.SkillsComplement()
	T.eq(orders[1], "bex_tendril", "the Tendril goes out")
	T.ok(printed("tendril why=group heroes=2 dist=%d+"), "the tendril line")
end)

-- 10. Live game 2026-12-12 -------------------------------------------------------------------------------------------

T.test("bex rules: mana to spend is 80% or more, or the combo still paid for after the cast", function()
	local BexRules = rules()
	T.eq(BexRules.CanSpend({ mana = 400, maxMana = 500, cost = 100, reserve = 1000 }), true, "80%")
	T.eq(BexRules.CanSpend({ mana = 390, maxMana = 500, cost = 100, reserve = 300 }), false, "290 left < 300")
	T.eq(BexRules.CanSpend({ mana = 420, maxMana = 1000, cost = 100, reserve = 300 }), true, "320 left >= 300")
	T.eq(BexRules.CanSpend({ mana = 90, maxMana = 100, cost = 100, reserve = 0 }), false, "cannot pay the cast")
end)

T.test("bex rules: the weighted Shriek aim takes the hero and his wave together", function()
	local BexRules = rules()
	-- Three creeps east, a hero and one creep north-east: the hero counts as 3.
	local points = {
		{ x = 600, y = -400, w = 1 },
		{ x = 650, y = -450, w = 1 },
		{ x = 700, y = -420, w = 1 },
		{ x = 600, y = 400, w = 3, hero = true },
		{ x = 650, y = 420, w = 1 },
	}
	local _, _, score, creeps, heroes = BexRules.WeightedShriekAim(0, 0, points, 1100, 30)
	T.eq(heroes, 1, "the hero is in the cone")
	T.eq(creeps, 1, "with his creep")
	T.eq(score, 4, "3 + 1 beats the 3 creeps")
	local ax = BexRules.WeightedShriekAim(0, 0, {}, 1100, 30)
	T.eq(ax, nil, "no points: no aim")
end)

T.test("bex rules: a farm Shriek wants 3 creeps, a harass Shriek a laner, both mana to spend", function()
	local BexRules = rules()
	T.eq(BexRules.ShriekFarmWhy({ canSpend = true, creeps = 3, heroes = 0 }), "farm", "a wave")
	T.eq(BexRules.ShriekFarmWhy({ canSpend = true, creeps = 2, heroes = 0 }), nil, "2 creeps")
	T.eq(BexRules.ShriekFarmWhy({ canSpend = true, creeps = 0, heroes = 1, laning = true }), "harass", "the laner")
	T.eq(BexRules.ShriekFarmWhy({ canSpend = true, creeps = 0, heroes = 1 }), nil, "a hero outside laning")
	T.eq(BexRules.ShriekFarmWhy({ canSpend = false, creeps = 5, heroes = 1, laning = true }), nil, "no mana")
end)

T.test("bex: a farm Horrors waits when its farm Shriek could not follow (live game 187, 21:05)", function()
	local BexRules = rules()
	local ok = { hp = 0.96, shriekCd = 0, mana = 400, horrorsCost = 100, shriekCost = 100 }
	local function with(extra)
		local o = {}
		for k, v in pairs(ok) do
			o[k] = v
		end
		for k, v in pairs(extra) do
			o[k] = v
		end
		return o
	end
	T.eq(BexRules.FarmHorrorsBlock(ok), nil, "healthy, alone, Shriek ready, mana for both: cast")
	T.eq(BexRules.FarmHorrorsBlock(with({ withdraw = true })), "withdraw", "21:01 enemy-half-withdraw walking her home")
	T.eq(BexRules.FarmHorrorsBlock(with({ heroNear = true })), "hero", "21:06 shriek-farm-skip why=hero: same gate")
	T.eq(BexRules.FarmHorrorsBlock(with({ hp = 0.45 })), "hp")
	T.eq(BexRules.FarmHorrorsBlock(with({ shriekCd = 0.8 })), nil, "Shriek back within 1s")
	T.eq(BexRules.FarmHorrorsBlock(with({ shriekCd = 4 })), "shriek-cd")
	T.eq(BexRules.FarmHorrorsBlock(with({ shriekCd = false })), "shriek-cd", "Shriek not learned")
	T.eq(BexRules.FarmHorrorsBlock(with({ mana = 150 })), "mana", "mana for the glob but not the Shriek")
end)

T.test(
	"bex: a farm Shriek waits for a nearby enemy hero or low HP, and stops when a fight finds her (game 185)",
	function()
		local BexRules = rules()
		T.eq(BexRules.FarmShriekBlock({ why = "farm", hp = 0.6, heroNear = false }), nil, "healthy, nobody near: cast")
		T.eq(BexRules.FarmShriekBlock({ why = "farm", hp = 0.6, heroNear = true }), "hero", "game 185 8:49: WK near")
		T.eq(BexRules.FarmShriekBlock({ why = "farm", hp = 0.45, heroNear = false }), "hp")
		T.eq(
			BexRules.FarmShriekBlock({ why = "harass", hp = 0.45, heroNear = true }),
			nil,
			"a harass Shriek is not gated"
		)
		local stop, why = BexRules.FarmShriekStop({ why = "farm", hp = 0.6, startHp = 0.6, heroClose = true })
		T.eq(stop, true)
		T.eq(why, "farm-hero")
		stop, why = BexRules.FarmShriekStop({ why = "farm", hp = 0.6, startHp = 0.6, hurtByHero = true })
		T.eq(why, "farm-hit")
		stop, why = BexRules.FarmShriekStop({ why = "farm", hp = 0.44, startHp = 0.6 })
		T.eq(stop, true)
		T.eq(why, "farm-hp", "16% lost since the order")
		stop = BexRules.FarmShriekStop({ why = "farm", hp = 0.5, startHp = 0.6 })
		T.eq(stop, false, "10% lost: keep channelling")
		stop = BexRules.FarmShriekStop({ why = "farm", inMass = true, hp = 0.3, startHp = 0.6, heroClose = true })
		T.eq(stop, false, "in the Mass the Mass rules decide")
		stop = BexRules.FarmShriekStop({ why = "harass", hp = 0.6, startHp = 0.6, heroClose = true })
		T.eq(stop, false, "not a farm Shriek")
	end
)

local function manaBex(bot, mana, maxMana)
	bot.GetMana = function()
		return mana
	end
	bot.GetMaxMana = function()
		return maxMana
	end
	for _, name in ipairs({ "bex_cosmic_horrors", "bex_eldritch_grasp", "bex_shriek" }) do
		bot:GetAbilityByName(name).GetManaCost = function()
			return 100
		end
	end
end

T.test(
	"bex: with mana full she Shrieks the wave in lane, and the farm Shriek is not cut for an empty hero cone",
	function()
		local X = loadBex()
		local bot, orders = ready({ "bex_shriek", "bex_shriek_stop" })
		manaBex(bot, 450, 500)
		bot.GetActiveMode = function()
			return BOT_MODE_LANING
		end
		local creeps = {}
		for i = 1, 4 do
			local creep = Stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = GetOpposingTeam() })
			creep._loc = bot._loc + Vector(600 + 30 * i, 20 * i, 0)
			creeps[#creeps + 1] = creep
		end
		bot.GetNearbyLaneCreeps = function()
			return creeps
		end
		bot.GetNearbyCreeps = function()
			return creeps
		end
		Stub.time = 0
		X.SkillsComplement()
		-- Not in the outpost mode here: the order waits HOLD_WAIT (0.4s) for the hold, then goes out.
		Stub.time = 0.45
		X.SkillsComplement()
		local line = printed("shriek%-cast why=farm creeps=4")
		T.ok(line ~= nil, "the [SHy-BEX] farm line")
		T.eq(orders[#orders], "bex_shriek", "the Shriek goes out")
		T.ok(bot._bexShriek ~= nil and bot._bexShriek.onCreeps, "the farm Shriek counts creeps in its cone")
		local shriek = bot:GetAbilityByName("bex_shriek")
		bot.IsChanneling = function()
			return true
		end
		bot.GetCurrentActiveAbility = function()
			return shriek
		end
		Stub.time = 1.65
		X.SkillsComplement()
		T.eq(orders[#orders], "bex_shriek", "creeps in the cone 1.2s in, no hero: no Shriek Stop")
		bot.GetNearbyCreeps = function()
			return {}
		end
		Stub.time = 2.6
		X.SkillsComplement()
		T.eq(orders[#orders], "bex_shriek_stop", "the wave gone: stop")
	end
)

T.test("bex: with low mana she keeps the Shriek for the combo", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_shriek" })
	manaBex(bot, 320, 500)
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	local creeps = {}
	for i = 1, 4 do
		local creep = Stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = GetOpposingTeam() })
		creep._loc = bot._loc + Vector(600 + 30 * i, 20 * i, 0)
		creeps[#creeps + 1] = creep
	end
	bot.GetNearbyLaneCreeps = function()
		return creeps
	end
	X.SkillsComplement()
	T.eq(#orders, 0, "220 left after the Shriek < 300 for the combo, and below 80%: no farm Shriek")
end)

T.test("bex: in lane she roots the enemy laner with Cosmic Horrors (why=harass)", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors" })
	manaBex(bot, 300, 500)
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(600, 0, 0)
	X.SkillsComplement()
	T.eq(orders[1], "bex_cosmic_horrors", "the root goes out")
	T.ok(printed("cosmic%-horrors why=harass heroes=1"), "the [SHy-BEX] harass line")
end)

T.test("bex rules: game 133 - the core lane harass glob opens a Shriek, a solo glob is the exception", function()
	local R = rules()
	local o = {
		core = true,
		learned = true,
		shriekCd = 0,
		mana = 400,
		maxMana = 500,
		horrorsCost = 90,
		shriekCost = 100,
		graspCost = 80,
		dist = 900,
		shriekReach = 950,
	}
	T.eq(R.HarassHorrors(o), "open", "Shriek ready, laner inside its reach, mana for both: the glob opens it")
	o.dist = 1095
	T.eq(select(2, R.HarassHorrors(o)), "shriek-wait", "laner past the Shriek reach (game 133: ~1095): no solo glob")
	o.dist, o.shriekCd = 900, 3
	T.eq(select(2, R.HarassHorrors(o)), "shriek-wait", "the Shriek 3s from ready: wait for it")
	o.shriekCd = 12
	T.eq(R.HarassHorrors(o), "solo", "the Shriek 12s away and 80% mana: a solo glob")
	o.mana = 300
	T.eq(select(2, R.HarassHorrors(o)), "mana", "a solo glob needs 80% mana")
	o.learned, o.mana = false, 450
	T.eq(R.HarassHorrors(o), "solo", "no Shriek learned yet: the glob is her only harass")
	o.learned, o.shriekCd, o.mana = true, 0, 150
	T.eq(select(2, R.HarassHorrors(o)), "shriek-wait", "ready Shriek but not the mana for glob + Shriek: no solo glob")
	T.eq(R.HarassHorrors({ core = false, canSpend = true }), "solo", "the support build keeps the old rule")
	T.eq(R.HarassHorrors({ core = false, canSpend = false }), nil, "the support build, no mana to spend")
end)

T.test("bex rules: harass / lane-combo Cosmic Horrors need a hero in the impact (match 9142687804)", function()
	local R = rules()
	T.eq(R.HorrorsNeedsHero("harass"), true, "harass needs a hero")
	T.eq(R.HorrorsNeedsHero("lane-combo"), true, "lane-combo needs a hero")
	T.eq(R.HorrorsNeedsHero("farm"), false, "farm Horrors/Shriek need no hero")
	T.eq(R.HorrorsNeedsHero("chip"), false, "chip uses its own pick")
	T.eq(R.HorrorsOrderOk("harass", 0), false, "harass with heroes=0 refused")
	T.eq(select(2, R.HorrorsOrderOk("harass", 0)), "no-hero", "why=no-hero")
	T.eq(R.HorrorsOrderOk("lane-combo", 0), false, "lane-combo with heroes=0 refused")
	T.eq(R.HorrorsOrderOk("harass", 1), true, "harass with a hero in the impact")
	T.eq(R.HorrorsOrderOk("lane-combo", 2), true, "lane-combo with heroes in the impact")
	T.eq(R.HorrorsOrderOk("engage", 0), true, "other whys are not gated here")
end)

T.test("bex rules: lane combo spot - a hero with 3 creeps beats a hero alone, creeps alone give none", function()
	local R = rules()
	local function pts(list)
		local out = {}
		for _, p in ipairs(list) do
			out[#out + 1] = { x = p[1], y = p[2], hero = p[3] == true }
		end
		return out
	end
	local o = { ox = 0, oy = 0, range = 900, radius = 275 }
	o.points = pts({ { 700, 0, true } })
	T.eq(R.LaneComboSpot(o), nil, "one hero alone: below the minimum")
	o.points = pts({ { 700, 0, true }, { 760, 40 }, { 640, -60 } })
	local x, _, creeps, heroes = R.LaneComboSpot(o)
	T.ok(x ~= nil and creeps == 2 and heroes == 1, "hero + 2 creeps is the minimum")
	-- Two groups: a lone hero at 500 and a hero with 3 creeps at 800 (both in range).
	o.points = pts({ { 500, 300, true }, { 800, -200, true }, { 830, -150 }, { 770, -260 }, { 860, -230 } })
	local bx, by, bc, bh = R.LaneComboSpot(o)
	T.ok(bx > 700 and by < 0, "the spot sits on the hero with the creeps")
	T.eq(bc, 3, "all 3 creeps inside")
	T.eq(bh, 1, "one hero")
	o.points = pts({ { 700, 0 }, { 740, 30 }, { 690, -40 }, { 720, 60 } })
	T.eq(R.LaneComboSpot(o), nil, "creeps alone: no combo")
	o.points = pts({ { 700, 0, true }, { 800, 100, true } })
	local tx, _, _, th = R.LaneComboSpot(o)
	T.ok(tx ~= nil and th == 2, "two heroes are enough")
	o.points = pts({ { 1200, 0, true }, { 1250, 20, true }, { 1220, -40 } })
	T.eq(R.LaneComboSpot(o), nil, "out of the glob's cast range: no spot")
end)

T.test("bex rules: lane combo gate - Shriek cooldown, mana, tower, danger", function()
	local R = rules()
	local o =
		{ learned = true, shriekCd = 0, mana = 400, cost = 300, nearTower = false, hpRatio = 0.9, enemyHeroes = 1 }
	T.eq(R.LaneComboGate(o), true, "all clear")
	o.shriekCd = 1
	T.eq(R.LaneComboGate(o), true, "the Shriek ready within 1s still goes")
	o.shriekCd = 4
	T.eq(select(2, R.LaneComboGate(o)), "shriek-cd", "the Shriek 4s away")
	o.shriekCd, o.mana = 0, 250
	T.eq(select(2, R.LaneComboGate(o)), "mana", "no mana for Horrors + Shriek + Grasp")
	o.mana, o.nearTower = 400, true
	T.eq(select(2, R.LaneComboGate(o)), "tower", "under an enemy tower")
	o.nearTower, o.enemyHeroes, o.hpRatio = false, 2, 0.5
	T.eq(select(2, R.LaneComboGate(o)), "danger", "2 enemy heroes near and below 60% HP")
	o.hpRatio = 0.7
	T.eq(R.LaneComboGate(o), true, "2 enemy heroes but healthy")
	o.learned = false
	T.eq(select(2, R.LaneComboGate(o)), "learn", "a spell not learned")
end)

T.test("bex rules: lane combo Grasp comes after the Shriek, on an anchor, for a hero left alive", function()
	local R = rules()
	local o = { shriekOver = true, heroesNear = 1, graspReady = true, anchor = {} }
	T.eq(R.LaneComboGrasp(o), true, "the Shriek is over, a hero is left, an anchor holds him")
	o.shriekOver = false
	T.eq(select(2, R.LaneComboGrasp(o)), "shriek-running", "not while the Shriek runs")
	o.shriekOver, o.heroesNear = true, 0
	T.eq(select(2, R.LaneComboGrasp(o)), "no-hero", "no hero left near the spot")
	o.heroesNear, o.graspReady = 1, false
	T.eq(select(2, R.LaneComboGrasp(o)), "grasp-cd", "Grasp on cooldown")
	o.graspReady, o.anchor = true, nil
	T.eq(select(2, R.LaneComboGrasp(o)), "no-anchor", "no allied unit near him")
end)

T.test("bex: no outpost hold in the pre-game without a cast (live game: t=-49 bex mode=outpost/1.50)", function()
	local bot = Stub.reset({ hero = BEX, slot = 4, time = -49 })
	local ok, err = Stub.load("mode_outpost_generic")
	if not ok then
		error(tostring(err), 0)
	end
	T.ok(GetDesire() < BOT_DESIRE_OVERRIDE * 1.5, "no hold with no cast")
	bot._castHoldUntil = -45
	T.eq(GetDesire(), BOT_DESIRE_OVERRIDE * 1.5, "a running cast hold still holds")
	T.ok(bot._outpostHoldUntil ~= nil, "and stops the outpost Think")
end)

T.test(
	"bex: rolling in The Howling Mass she roots the enemy she rolls at, and a refused cast is not tried again",
	function()
		local X = loadBex()
		local bot, orders = ready({ "bex_cosmic_horrors" })
		bot.HasModifier = function(_, name)
			return name == "modifier_bex_howling_mass"
		end
		local moves = 0
		bot.Action_MoveToLocation = function()
			moves = moves + 1
		end
		Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(600, 0, 0)
		Stub.time = 10
		X.SkillsComplement()
		T.eq(orders[1], "bex_cosmic_horrors", "the root goes out between steer orders")
		T.ok(printed("cosmic%-horrors why=mass heroes=1"), "the [SHy-BEX] line")
		T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil >= 10.9, "the hold covers the cast point")
		Stub.time = 11
		X.SkillsComplement()
		T.eq(moves, 0, "held until the cooldown shows (game 128: a second order in the same second)")
		-- No cooldown castPoint + 1.0s after the order: the game did not take it.
		Stub.time = 11.4
		X.SkillsComplement()
		T.ok(printed("mass%-cast%-refused spell=horrors"), "the refusal is logged")
		T.eq(#orders, 1, "and not tried again in this Mass")
		T.eq(moves, 1, "the steer goes on")
	end
)

T.test("bex: rolling in The Howling Mass she pulls the enemies with Eldritch Grasp on an ally next to them", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_eldritch_grasp" })
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(500, 0, 0)
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(700, 0, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_eldritch_grasp", "the Grasp goes out")
	T.ok(printed("eldritch%-grasp anchor=%S+ kind=hero heroes=1 score=%d+ why=mass"), "the [SHy-BEX] line")
end)

T.test("bex rules: roll only with our side at the group and the enemies hurt (live game ~24:00)", function()
	local R = rules()
	local base = { heroesNear = 0, hp = 0.9, clusterHeroes = 3, clusterCores = 1, clusterDist = 1000 }
	local function with(extra)
		local o = {}
		for k, v in pairs(base) do
			o[k] = v
		end
		for k, v in pairs(extra) do
			o[k] = v
		end
		return o
	end
	local cast, why, skip = R.HowlingMass(with({ alliesAtGroup = 0, groupHp = 0.3 }))
	T.eq(cast, false, "alone into three heroes: no roll")
	T.eq(why, nil, "no why")
	T.eq(skip, "alone", "skip alone")
	cast, _, skip = R.HowlingMass(with({ alliesAtGroup = 2, groupHp = 0.9 }))
	T.eq(cast, false, "three healthy heroes: no roll")
	T.eq(skip, "healthy", "skip healthy")
	T.eq(R.HowlingMass(with({ alliesAtGroup = 2, groupHp = 0.5 })), true, "allies there, enemies hurt: roll")
	T.eq(R.HowlingMass(with({ alliesAtGroup = 2, groupHp = 0.8, coreLow = true })), true, "a core under half: roll")
	T.eq(R.RollGate({ heroes = 2, alliesAtGroup = 0, groupHp = 0.9 }), "alone", "never alone into 2 healthy heroes")
	T.eq(R.RollGate({ heroes = 2, alliesAtGroup = 1, groupHp = 0.59 }), nil, "one ally, two hurt heroes")
end)

T.test("bex: a healthy enemy group out of a fight gets a root and a skip line, not a roll", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors", "bex_howling_mass" })
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	-- One ally behind her (game 129: no poke with nobody of ours near), out of the group's 1200.
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(-500, 0, 0)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(800, 0, 0)
	enemies[2]._loc = bot._loc + Vector(850, 100, 0)
	enemies[3]._loc = bot._loc + Vector(900, -100, 0)
	X.SkillsComplement()
	T.eq(bot._bexPending, nil, "no Mass order")
	T.ok(printed("howling%-mass%-skip why=alone enemiesHp=1%.00 allies=0 enemies=3"), "the skip line")
	T.eq(orders[1], "bex_cosmic_horrors", "the root instead")
	T.ok(printed("poke why=chip spell=horrors heroes=3"), "the poke line")
	T.ok(printed("cosmic%-horrors why=chip"), "the Horrors line")
end)

T.test("bex: the Shriek chips the group only from outside their attack range", function()
	local X = loadBex()
	local bot = ready({ "bex_shriek" })
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	-- One ally behind her (game 129: no poke with nobody of ours near), out of the group's 1200.
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(-500, 0, 0)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(850, 0, 0)
	enemies[2]._loc = bot._loc + Vector(900, 60, 0)
	for _, enemy in ipairs(enemies) do
		enemy.GetAttackRange = function()
			return 600
		end
		-- Game 130 fix: a hero Shriek wants them rooted (2s left, more than the 1.27s it needs from 850).
		RootFor(enemy, 2.0)
	end
	-- The stub's GetNearbyHeroes ignores the mode filter, so Bex and the ally behind her would read as a team fight
	-- (the "group" Shriek); no one attacks here.
	Stub.time = 0
	bot._tfCache = { 0, false }
	X.SkillsComplement()
	T.ok(bot._bexPending ~= nil and bot._bexPending.why == "chip", "a chip Shriek from 850 against range 600")
	T.ok(printed("poke why=chip spell=shriek"), "the poke line")
	local X2 = loadBex()
	local bot2 = ready({ "bex_shriek" })
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot2 then
			ally._loc = bot2._loc + Vector(-6000, 0, 0)
		end
	end
	-- One ally behind her (game 129: no poke with nobody of ours near), out of the group's 1200.
	Stub.teams[GetTeam()][1]._loc = bot2._loc + Vector(-500, 0, 0)
	local enemies2 = Stub.teams[GetOpposingTeam()]
	enemies2[1]._loc = bot2._loc + Vector(850, 0, 0)
	enemies2[2]._loc = bot2._loc + Vector(900, 60, 0)
	for _, enemy in ipairs(enemies2) do
		-- Rooted, so his reach is his range + 50 (X.OutsideReach): 800 + 50 reaches her at 850.
		enemy.GetAttackRange = function()
			return 800
		end
		RootFor(enemy, 2.0)
	end
	bot2._tfCache = { 0, false }
	X2.SkillsComplement()
	T.eq(bot2._bexPending, nil, "in reach of range 800: no chip Shriek")
end)

T.test("bex: a death in The Howling Mass ends it with how=died, stamped with her last think alive", function()
	local X = loadBex()
	local bot = ready({})
	local inMass = true
	bot.HasModifier = function(_, name)
		return inMass and name == "modifier_bex_howling_mass"
	end
	bot._bexMass = { start = 100, loc = bot._loc, why = "roll", castHp = 1, up = true }
	Stub.time = 105
	X.SkillsComplement()
	-- Dead: no think until the respawn 40s later, with the Mass gone.
	inMass = false
	Stub.time = 145
	X.SkillsComplement()
	T.ok(printed("%[SHy%-BEX%] t=105 bex howling%-mass%-end how=died secs=5%.0"), "the end line at the death time")
	T.eq(bot._bexMass, nil, "state cleared")
end)

local function massBex(names)
	local bot, orders = ready(names)
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	return bot, orders
end

T.test("bex: in the Mass the Shriek goes first, and no Engorge without a purpose", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_shriek", "bex_engorge" })
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(200, 0, 0)
	enemies[2]._loc = bot._loc + Vector(250, 50, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_shriek", "the radial Shriek while they are hittable")
	Stub.time = 11
	X.SkillsComplement()
	for _, name in ipairs(orders) do
		T.ok(name ~= "bex_engorge", "no Engorge: no tower, no allies, nobody to finish")
	end
end)

T.test("bex: Engorge near our tower, rolled there for 2s, then the ejection line", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_engorge" })
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(200, 0, 0)
	enemies[2]._loc = bot._loc + Vector(250, 50, 0)
	local tower = Stub.newUnit({ name = "npc_dota_goodguys_tower1_mid", team = GetTeam(), hero = false })
	tower._loc = bot._loc + Vector(-700, 0, 0)
	tower.IsBuilding = function()
		return true
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and {} or { tower }
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_engorge", "Engorge")
	T.ok(printed("engorge why=tower heroes=2 towerDist=700"), "the [SHy-BEX] engorge line")
	-- The game took it: the cooldown shows and frees the lock.
	bot:GetAbilityByName("bex_engorge").GetCooldownTimeRemaining = function()
		return 29
	end
	Stub.time = 10.5
	X.SkillsComplement()
	T.ok(#moves >= 1 and moves[#moves].x < bot._loc.x, "she rolls to the tower while they are swallowed")
	-- The steer line prints only when the kept target changes; the engorge lines carry the direction (dir=).
	T.eq(printed("howling%-mass%-steer target=fountain"), nil, "not home while they are swallowed")
	T.ok(printed("engorge%-probe secs="), "the probe line")
	Stub.time = 12.4
	X.SkillsComplement()
	T.ok(printed("engorge%-end why=tower ejected=2 dir=tower towerDist=700"), "the end line")
end)

T.test("bex: Engorge finishes a hero the ejection kills", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_engorge" })
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = bot._loc + Vector(200, 0, 0)
	enemy._hp = 100
	enemy.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	bot:GetAbilityByName("bex_engorge").GetSpecialValueInt = function(_, key)
		return ({ radius = 350, engorge_damage = 150 })[key] or 0
	end
	X.SkillsComplement()
	T.eq(orders[1], "bex_engorge", "Engorge")
	T.ok(printed("engorge why=finish heroes=1"), "the finish line")
end)

T.test("bex rules: Engorge to stall while her spells come back (maintainer, 2026-12-12)", function()
	local R = rules()
	local down = {
		{ trained = true, ready = false, cd = 2.0, affordable = true },
		{ trained = true, ready = false, cd = 6, affordable = true },
		{ trained = true, ready = false, cd = 9, affordable = true },
	}
	T.eq(R.StallReady(down), true, "all down, Shriek back in 2s")
	down[1].cd = 4
	T.eq(R.StallReady(down), false, "nothing back within 2.5s")
	down[1].cd, down[1].affordable = 1, false
	T.eq(R.StallReady(down), false, "back but no mana for it")
	T.eq(
		R.StallReady({ { trained = true, ready = true }, { trained = true, ready = false, cd = 1, affordable = true } }),
		false,
		"a spell is ready: use it"
	)
	T.eq(
		R.StallReady({ { trained = false }, { trained = true, ready = false, cd = 1, affordable = true } }),
		true,
		"untrained skipped"
	)
	T.eq(select(2, R.Engorge({ heroesIn = 2, stall = true })), "stall", "stall")
	T.eq(R.Engorge({ heroesIn = 2, stall = true, killSoon = true }), false, "not when our team is about to kill one")
	T.eq(select(2, R.Engorge({ heroesIn = 2, stall = true, towerDist = 600 })), "tower", "the tower first")
end)

T.test("bex: in the Mass with every spell down and one back soon, Engorge stalls (why=stall)", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_engorge", "bex_shriek", "bex_cosmic_horrors", "bex_eldritch_grasp" })
	for name, cd in pairs({ bex_shriek = 1.5, bex_cosmic_horrors = 7, bex_eldritch_grasp = 9 }) do
		local ability = bot:GetAbilityByName(name)
		ability.IsFullyCastable = function()
			return false
		end
		ability.GetCooldownTimeRemaining = function()
			return cd
		end
	end
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(200, 0, 0)
	Stub.teams[GetOpposingTeam()][2]._loc = bot._loc + Vector(250, 50, 0)
	X.SkillsComplement()
	T.eq(orders[1], "bex_engorge", "Engorge")
	T.ok(
		printed("engorge why=stall heroes=2 towerDist=%-1 cdShriek=1%.5 cdHorrors=7%.0 cdGrasp=9%.0"),
		"the stall line"
	)
end)

-- 11. Live game 2026-12-12, 33:00: save an ally from a diver ---------------------------------------------------------

local function saveScene(names)
	local X = loadBex()
	local bot, orders = ready(names)
	local ally = Stub.teams[GetTeam()][1]
	for _, other in ipairs(Stub.teams[GetTeam()]) do
		if other ~= bot and other ~= ally then
			other._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	ally._loc = bot._loc + Vector(700, 0, 0)
	ally._hp = 300
	ally.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	local diver = Stub.teams[GetOpposingTeam()][1]
	diver._loc = ally._loc + Vector(100, 0, 0)
	diver.GetAttackTarget = function()
		return ally
	end
	diver.GetAttackRange = function()
		return 600
	end
	return X, bot, orders, ally, diver
end

T.test("bex: an ally under 60% hit by a diver gets Cosmic Horrors on the diver", function()
	local X, _, orders = saveScene({ "bex_cosmic_horrors" })
	X.SkillsComplement()
	T.eq(orders[1], "bex_cosmic_horrors", "the root on the diver")
	T.ok(printed("save ally=%S+ attacker=%S+ spell=horrors"), "the save line")
end)

T.test("bex: with no spell for the save she does not step into the diver's reach", function()
	local X, bot, orders = saveScene({})
	X.SkillsComplement()
	T.eq(#orders, 0, "nothing to cast")
	T.ok(bot._yieldFrom ~= nil and bot._yieldUntil > DotaTime(), "the defend steps yield to the diver")
	T.ok(printed("save%-yield ally=%S+ attacker=%S+ dist=%d+"), "the yield line")
end)

-- 12. Game 128 ------------------------------------------------------------------------------------------------------

T.test(
	"bex: no Shriek Stop inside the Shriek's cast point (game 128: a Stop judged before the channel existed)",
	function()
		local X = loadBex()
		local bot, orders = ready({ "bex_shriek", "bex_shriek_stop" })
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		bot._hp = 200
		bot._bexShriek = { start = 0, lastHit = 0, why = "test", seen = {}, coneHp = {}, running = true }
		Stub.time = 0.2
		X.SkillsComplement()
		T.eq(#orders, 0, "0.2s in: no Stop")
	end
)

T.test("bex: no in-Mass Shriek when the stop rule would cut it at once (game 128: 0.25 HP)", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_shriek" })
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	bot._hp = 250
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(200, 0, 0)
	X.SkillsComplement()
	T.eq(#orders, 0, "no Shriek at 0.25 HP while hit")
end)

T.test("bex: a Grasp self probe read more than 3s late is dropped (game 128: after her death)", function()
	local X = loadBex()
	local bot = ready({})
	bot._bexGraspSelfAt = 0
	Stub.time = 30
	X.CheckGraspSelfProbe()
	T.eq(bot._bexGraspSelfRefused, nil, "no refusal recorded")
	T.ok(printed("grasp%-self%-dropped late=30%.0"), "the dropped line")
end)

-- 13. Game 129 (Bex 4/15) -------------------------------------------------------------------------------------------

T.test("bex rules: game 129 - no cast in a hard retreat, gates everywhere", function()
	local R = rules()
	T.eq(
		R.HowlingMass({ heroesNear = 2, hp = 0.8, teamFight = true, alliesNear = 2, hardRetreat = true }),
		false,
		"retreat"
	)
	T.eq(
		R.HowlingMass({ heroesNear = 2, hp = 0.8, teamFight = true, alliesNear = 2, hereGate = "alone" }),
		false,
		"alone"
	)
	local engage = { heroesNear = 1, hp = 0.9, engaging = true, targetNear = true, alliesNear = 1 }
	T.eq(select(2, R.HowlingMass(engage)), "engage", "engage, gate open")
	engage.hereGate = "alone"
	T.eq(R.HowlingMass(engage), false, "engage into 5 with one ally (1779)")
	engage.hereGate, engage.hardRetreat = nil, true
	T.eq(R.HowlingMass(engage), false, "engage in a hard retreat (2755)")
	local _, _, skip = R.HowlingMass({
		heroesNear = 0,
		hp = 0.92,
		clusterHeroes = 2,
		clusterDist = 1000,
		groupAround = 5,
		alliesAtGroup = 2,
		groupHp = 0.4,
	})
	T.eq(skip, "alone", "2 in the spot, 5 around, 2 allies: no roll (2838)")
end)

T.test("bex: a refused Horrors in the Mass is tried once more after 1s", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_cosmic_horrors" })
	bot.Action_MoveToLocation = function() end
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(600, 0, 0)
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(600, 200, 0)
	Stub.time = 10
	X.SkillsComplement()
	Stub.time = 11.4
	X.SkillsComplement()
	T.eq(#orders, 1, "refused at 11.4, not at once again")
	Stub.time = 12.5
	X.SkillsComplement()
	T.eq(#orders, 2, "the retry 1s later")
	Stub.time = 13.9
	X.SkillsComplement()
	Stub.time = 15
	X.SkillsComplement()
	T.eq(#orders, 2, "two refusals: no third try in this Mass")
end)

T.test("bex: a refused unit Grasp in the Mass falls back to herself", function()
	local X = loadBex()
	local bot = massBex({ "bex_eldritch_grasp" })
	local targets = {}
	bot.Action_UseAbilityOnEntity = function(_, _, unit)
		targets[#targets + 1] = unit
	end
	bot.Action_MoveToLocation = function() end
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(500, 0, 0)
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(300, 0, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.ok(targets[1] ~= nil and targets[1] ~= bot, "first on the ally")
	Stub.time = 11.1
	X.SkillsComplement()
	Stub.time = 12.2
	X.SkillsComplement()
	-- Refused at 12.2 (castPoint 0.3 + 1.0 with no cooldown); the retry 1s later goes on herself.
	Stub.time = 13.3
	X.SkillsComplement()
	T.eq(targets[2], bot, "then on herself")
	T.ok(
		printed(
			"mass%-cast%-refused spell=grasp secs=%S+ n=1 kind=hero name=%S+ dist=%d+ distNow=%d+ mode=%-?%d+ modeNow=%-?%d+"
		),
		"the refusal names the anchor, its distance and the modes"
	)
end)

T.test("bex: game 132 - a Grasp refused in the Mass is not asked of the same anchor again (t=2408-2410)", function()
	-- Game 132: tower2_mid refused at 2408, the retry picked it again and was refused at 2410 (n=2). The same tower was
	-- taken at 2681 and 3055 (buildings are valid targets), so the anchor is skipped for this Mass only.
	local X = loadBex()
	local bot = massBex({ "bex_eldritch_grasp" })
	bot._bexGraspSelfRefused = true
	local targets = {}
	bot.Action_UseAbilityOnEntity = function(_, _, unit)
		targets[#targets + 1] = unit
	end
	bot.Action_MoveToLocation = function() end
	local allies = {}
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot and #allies < 2 then
			allies[#allies + 1] = ally
		end
	end
	allies[1]._loc = bot._loc + Vector(500, 0, 0)
	allies[2]._loc = bot._loc + Vector(450, 150, 0)
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(550, 80, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.ok(targets[1] == allies[1] or targets[1] == allies[2], "first on an ally next to the enemy")
	Stub.time = 11.1
	X.SkillsComplement()
	Stub.time = 12.2
	X.SkillsComplement()
	T.ok(printed("mass%-cast%-refused spell=grasp secs=%S+ n=1 kind=hero"), "refused once")
	Stub.time = 13.3
	X.SkillsComplement()
	T.ok(targets[2] ~= nil and targets[2] ~= targets[1] and targets[2] ~= bot, "the retry goes on the other ally")
	-- Only the refused anchor near the enemy: no retry on it.
	local X2 = loadBex()
	local bot2 = massBex({ "bex_eldritch_grasp" })
	bot2._bexGraspSelfRefused = true
	local targets2 = {}
	bot2.Action_UseAbilityOnEntity = function(_, _, unit)
		targets2[#targets2 + 1] = unit
	end
	bot2.Action_MoveToLocation = function() end
	local ally
	for _, unit in ipairs(Stub.teams[GetTeam()]) do
		if unit ~= bot2 and ally == nil then
			ally = unit
		end
	end
	ally._loc = bot2._loc + Vector(500, 0, 0)
	Stub.teams[GetOpposingTeam()][1]._loc = bot2._loc + Vector(550, 80, 0)
	Stub.time = 10
	X2.SkillsComplement()
	Stub.time = 11.1
	X2.SkillsComplement()
	Stub.time = 12.2
	X2.SkillsComplement()
	Stub.time = 13.3
	X2.SkillsComplement()
	T.eq(#targets2, 1, "the refused ally is not asked again in this Mass")
end)

T.test("bex: Horrors in the Mass is aimed inside its cast range", function()
	local X = loadBex()
	local bot = massBex({ "bex_cosmic_horrors" })
	local spots = {}
	bot.Action_UseAbilityOnLocation = function(_, _, loc)
		spots[#spots + 1] = loc
	end
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = bot._loc + Vector(800, 0, 0)
	-- Predicted 895 away: inside the 900 cast range, aimed at most 10 inside it (BexRules.HORRORS_AIM_INSET).
	-- Since a93dc8128 (maintainer, 2026-12-14) the reach is the cast range only, so a spot predicted 1100 away (the old
	-- test) gets no Horrors at all: the next test.
	enemy.GetExtrapolatedLocation = function()
		return bot._loc + Vector(895, 0, 0)
	end
	enemy.GetMovementDirectionStability = function()
		return 1
	end
	X.SkillsComplement()
	T.ok(spots[1] ~= nil, "a Horrors spot inside the cast range")
	local dx, dy = spots[1] and spots[1].x - bot._loc.x or 9999, spots[1] and spots[1].y - bot._loc.y or 0
	T.ok(math.sqrt(dx * dx + dy * dy) <= 900, "clamped to 900")
end)

T.test("bex: no Horrors in the Mass at a hero predicted past its cast range", function()
	local X = loadBex()
	local bot = massBex({ "bex_cosmic_horrors" })
	local spots = {}
	bot.Action_UseAbilityOnLocation = function(_, _, loc)
		spots[#spots + 1] = loc
	end
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = bot._loc + Vector(800, 0, 0)
	enemy.GetExtrapolatedLocation = function()
		return bot._loc + Vector(1100, 0, 0)
	end
	enemy.GetMovementDirectionStability = function()
		return 1
	end
	X.SkillsComplement()
	T.eq(spots[1], nil, "1100 is past the 900 cast range: no order")
end)

T.test("bex: no Engorge while a spell order in the Mass waits for its cooldown", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_cosmic_horrors", "bex_engorge" })
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(200, 0, 0)
	Stub.teams[GetOpposingTeam()][1]._hp = 50
	Stub.teams[GetOpposingTeam()][1].GetActualIncomingDamage = function(_, d)
		return d
	end
	-- A Horrors order out and waiting.
	X.MassCastState().sent.horrors = { at = 0, ability = bot:GetAbilityByName("bex_cosmic_horrors") }
	Stub.time = 0.5
	X.SkillsComplement()
	for _, name in ipairs(orders) do
		T.ok(name ~= "bex_engorge", "no Engorge on top of the waiting order")
	end
end)

T.test("bex: the blink-initiate waits for the Mass and the gate", function()
	local X = loadBex()
	local bot = ready({})
	local target = Stub.teams[GetOpposingTeam()][1]
	target._loc = bot._loc + Vector(900, 0, 0)
	T.eq(bot._blinkInitiateGate, X.BlinkInitiateGate, "the hook is set")
	T.eq(X.BlinkInitiateGate(target), false, "no Mass ready")
	T.ok(printed("blink%-gate skip why=no%-mass"), "the skip line")
end)

-- 14. Game 130: a hero Shriek wants the hero held (maintainer, 2026-12-13) -------------------------------------------

T.test("bex rules: game 130 - the Shriek's reach, the glob in flight, and the root gate", function()
	local R = rules()
	T.near(R.ShriekReach(750, 0.4, 0.3), 1.2, 1e-6, "hold wait 0.4 + cast point 0.3 + 750 / 1500")
	-- A level-1 glob (root 1.0s) ordered at 0 lands at 1.05 and roots until 2.05.
	local glob = { now = 0.4, landAt = 1.05, untilAt = 2.05, dist = 100, radius = 275 }
	glob.arrival = 0.4 + R.ShriekReach(800, 0.4, 0.3)
	T.eq(R.RootCovers(glob), true, "a Shriek decided while the glob flies reaches him inside the root")
	glob.dist = 400
	T.eq(R.RootCovers(glob), false, "he will be outside the 275 circle")
	glob.dist, glob.now, glob.arrival = 100, 1.5, 1.5 + R.ShriekReach(800, 0.4, 0.3)
	T.eq(R.RootCovers(glob), false, "landed: the root modifier decides, not the plan")
	local gate = { why = "chip", held = 0, horrorsReady = true, mana = 300, horrorsCost = 90, shriekCost = 100 }
	gate.inRange = true
	T.eq(R.ShriekRootGate(gate), "root", "nobody held, Horrors ready: Horrors first")
	gate.held = 1
	T.eq(R.ShriekRootGate(gate), "cast", "a held hero: Shriek")
	gate.held, gate.horrorsReady = 0, false
	T.eq(select(2, R.ShriekRootGate(gate)), "cd", "Horrors down: no hero Shriek")
	gate.horrorsReady, gate.mana = true, 150
	T.eq(select(2, R.ShriekRootGate(gate)), "mana", "not the mana for both")
	gate.mana, gate.inRange = 300, false
	T.eq(select(2, R.ShriekRootGate(gate)), "range", "the hero beyond the Horrors range")
	for _, why in ipairs({ "farm", "mass", "combo" }) do
		T.eq(R.ShriekRootGate({ why = why }), "cast", why .. " is not gated")
	end
end)

-- The chip scene of game 130 (t=2373: shriek-cast why=chip with no Horrors before it): two healthy heroes at 850-900,
-- one ally behind her, out of their attack range.
local function chipScene(names)
	local X = loadBex()
	local bot, orders = ready(names)
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = bot._loc + Vector(-6000, 0, 0)
		end
	end
	Stub.teams[GetTeam()][1]._loc = bot._loc + Vector(-500, 0, 0)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(850, 0, 0)
	enemies[2]._loc = bot._loc + Vector(900, 60, 0)
	for _, enemy in ipairs(enemies) do
		enemy.GetAttackRange = function()
			return 600
		end
	end
	bot._tfCache = { 0, false }
	return X, bot, orders, enemies
end

T.test("bex: game 130 - no chip Shriek at free heroes with Horrors down (t=2373)", function()
	local X, bot, orders = chipScene({ "bex_shriek" })
	X.SkillsComplement()
	T.eq(#orders, 0, "no order")
	T.eq(bot._bexPending, nil, "no Shriek waiting")
	T.ok(printed("shriek%-skip why=no%-root shriek=chip target=%S+ horrors=cd"), "the skip line")
end)

T.test("bex: game 130 - Horrors before the Shriek, then the Shriek while the glob flies", function()
	local X, bot, orders, enemies = chipScene({ "bex_shriek", "bex_cosmic_horrors" })
	manaBex(bot, 400, 500)
	local spot = enemies[1]._loc
	Stub.time = 10
	T.eq(X.GateShriek("chip", spot), "root", "Horrors first")
	T.eq(orders[1], "bex_cosmic_horrors", "the Horrors order")
	T.ok(printed("cosmic%-horrors why=before%-shriek shriek=chip target=%S+ heroes=%d+ dist=%d+"), "the Horrors line")
	local horrors = bot:GetAbilityByName("bex_cosmic_horrors")
	horrors.GetCooldownTimeRemaining = function()
		return 16
	end
	horrors.IsFullyCastable = function()
		return false
	end
	Stub.time = 10.35
	local verdict, aim, root = X.GateShriek("chip", spot)
	T.eq(verdict, "cast", "the Shriek follows while the glob flies")
	T.eq(root, "coming", "held by the glob on its way")
	T.ok(aim ~= nil, "an aim")
	-- The order goes out at 10.75 (hold wait), the glob lands at 11.35: still on its way, so it fires.
	X.CastShriek(aim, "chip", nil, root)
	Stub.time = 10.75
	X.RunPending()
	T.eq(orders[#orders], "bex_shriek", "the Shriek goes out")
	T.ok(printed("shriek%-cast why=chip .* root=coming len=1100"), "the cast line names the root")
end)

T.test("bex: game 130 - a Shriek whose glob missed is dropped when the order would go out", function()
	local X, bot, orders, enemies = chipScene({ "bex_shriek" })
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	local horrors = bot:GetAbilityByName("bex_cosmic_horrors")
	horrors.GetCooldownTimeRemaining = function()
		return 14
	end
	Stub.time = 0
	X.NoteRoot(enemies[1]._loc)
	-- Landed at 1.05, nobody rooted.
	Stub.time = 2
	X.CastShriek(enemies[1]._loc, "chip", nil, "coming")
	T.eq(#orders, 0, "no Shriek")
	T.ok(printed("shriek%-skip why=no%-root shriek=chip at=fire"), "the drop line")
end)

T.test("bex: game 130 - a save Shriek goes at a disabled attacker, not at a free one", function()
	local X, _, orders, _, diver = saveScene({ "bex_shriek" })
	X.SkillsComplement()
	T.eq(#orders, 0, "free diver, no Horrors: no Shriek")
	T.ok(printed("shriek%-skip why=no%-root shriek=save"), "the skip line")
	local X2, bot2, _, _, diver2 = saveScene({ "bex_shriek" })
	diver2.IsHexed = function()
		return true
	end
	X2.SkillsComplement()
	T.ok(bot2._bexPending ~= nil and bot2._bexPending.why == "save", "a hexed diver: the Shriek")
	T.eq(bot2._bexPending.root, "disabled", "held by another hero's disable")
	T.ok(diver ~= nil, "scene")
end)

T.test("bex: game 130 - in the Mass, Engorge toward our tower rolls to the tower, not home (t=2539)", function()
	local X = loadBex()
	local bot, orders = massBex({ "bex_engorge" })
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(200, 0, 0)
	local tower = Stub.newUnit({ name = "npc_dota_goodguys_tower2_top", team = GetTeam(), hero = false })
	tower._loc = bot._loc + Vector(0, 190, 0)
	tower.IsBuilding = function()
		return true
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and {} or { tower }
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	-- The steer already sends her home (game 130: target=fountain hp=0.26).
	bot._bexSteer = { target = "fountain", picked = true, since = 0 }
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_engorge", "Engorge why=tower")
	bot:GetAbilityByName("bex_engorge").GetCooldownTimeRemaining = function()
		return 29
	end
	Stub.time = 10.5
	X.SkillsComplement()
	T.ok(#moves >= 1 and moves[#moves] == tower._loc, "she rolls to the tower while they are swallowed")
	T.ok(printed("engorge%-steer goal=tower over=home"), "the line")
end)

T.test("bex: game 130 - a Mass order she died in counts as a Mass death (howling-mass-lost before)", function()
	local X = loadBex()
	local bot = ready({})
	bot._bexMass = { start = 100, loc = bot._loc, why = "teamfight", castHp = 0.26 }
	Stub.time = 140
	X.SkillsComplement()
	T.ok(
		printed(
			"%[SHy%-BEX%] t=100 bex howling%-mass%-end how=died secs=0%.0 moved=0 why=teamfight hp=0%.26 .* up=false"
		),
		"the death line, stamped with the order time"
	)
	T.eq(printed("howling%-mass%-lost"), nil, "no lost line")
end)

T.test("bex: Aether Lens before Kaya, and the lens counted once (maintainer, 2026-12-13)", function()
	Stub.reset({ hero = BEX, slot = 2 })
	Stub.setSlots(GetBot(), bexSlots())
	local ok, X = Stub.load("bots/heroes/hero_bex")
	if not ok then
		error(tostring(X), 0)
	end
	local lens, kaya
	for i, item in ipairs(X.sBuyList) do
		if item == "item_aether_lens" then
			lens = i
		elseif item == "item_kaya" then
			kaya = i
		end
	end
	T.ok(lens ~= nil and kaya ~= nil and lens < kaya, "Aether Lens first")
	-- global_overrides.lua's GetCastRange adds the lens's cast_range_bonus already.
	T.eq(string.find(T.read("bots/heroes/hero_bex.lua"), "aetherRange", 1, true), nil, "no second lens bonus")
end)

-- 15. The combo on the skill effects and ranges (maintainer, 2026-12-13) --------------------------------------------

T.test("bex rules: combo anchors - one caught is enough, two preferred, never herself, far side when safe", function()
	local R = rules()
	-- Maintainer, live game 131: "1 hero is fine" (Grasp cooldown 26/22/18/14 in npc_dota_hero_bex.txt).
	local one = R.ComboAnchorScore({ kind = "hero", caught = 1, nearSide = true })
	T.ok(one > 0, "one hero caught")
	T.eq(R.ComboAnchorScore({ kind = "hero", caught = 0, nearSide = true }), 0, "nobody caught")
	local oneTower = R.ComboAnchorScore({ kind = "tower", caught = 1 })
	T.ok(R.ComboAnchorScore({ kind = "creep", caught = 2, nearSide = false, safe = true }) > oneTower, "two beat one")
	T.eq(R.ComboAnchorScore({ kind = "self", caught = 3, nearSide = true, safe = true }), 0, "never herself")
	T.eq(R.ComboAnchorScore({ kind = "creep", caught = 2, nearSide = false, safe = false }), 0, "far side, in reach")
	T.ok(R.ComboAnchorScore({ kind = "creep", caught = 2, nearSide = false, safe = true }) > 0, "far side, safe")
	T.eq(R.ComboAnchorScore({ kind = "hero", caught = 2, nearSide = true, allyHp = 0.2 }), 0, "a dying ally")
	local tower = R.ComboAnchorScore({ kind = "tower", caught = 2 })
	local creep = R.ComboAnchorScore({ kind = "creep", caught = 2, nearSide = true })
	T.ok(tower > creep, "a tower over a creep with the same catch")
	T.ok(R.ComboAnchorScore({ kind = "creep", caught = 3, nearSide = true }) > tower, "a third hero over the tower")
end)

T.test("bex rules: the combo's wait spot, its distance and its timeline", function()
	local R = rules()
	T.eq(R.ComboBackDist(900, 275, 150), 950, "900 + 275 - 10 - 65 - 150")
	T.eq(R.ComboBackDist(1100, 275, 150), 1050, "with Aether Lens: capped at 1050")
	local x, y = R.ComboBackSpot({ ax = 600, ay = 0, bx = 0, by = 0, ex = 800, ey = 0, dist = 950 })
	T.near(x, -350, 1e-6, "950 from the anchor, on her side")
	T.near(y, 0, 1e-6, "on the line")
	x = R.ComboBackSpot({ ax = 0, ay = 0, bx = 100, by = 0, ex = 100, ey = 0, dist = 900 })
	T.near(x, 900, 1e-6, "standing on their middle: along the anchor-her line")
	local horrorsAt, shriekAt, pullAt = R.ComboTiming({
		pullDelay = 3.0,
		pullFrom = 510,
		pullSpeed = 1800,
		pullTo = 150,
		horrorsLand = 1.05,
		shriekCastPoint = 0.3,
		dist = 1100,
		wait = 0.4,
	})
	T.near(pullAt, 3.2, 1e-6, "the pull lands 0.2s after the 3.0s delay")
	T.near(horrorsAt, 2.15, 1e-6, "the glob is ordered 1.05s before")
	T.near(shriekAt, 2.55, 1e-6, "the Shriek after the Horrors lock")
	local _, closeShriekAt = R.ComboTiming({ pullDelay = 3.0, pullFrom = 150, horrorsLand = 2.9, dist = 300, wait = 0 })
	T.near(closeShriekAt, 3.0 - 0.3 - 0.2, 1e-6, "a close anchor: timed to reach the clump as it lands")
end)

T.test(
	"bex rules: live game 132 - the horror-first Horrors spot stays in Grasp range; the horror wait and walk",
	function()
		local R = rules()
		-- Cosmic Horrors 900, Eldritch Grasp 700 (AbilityCastRange); Aether Lens adds 200 to both.
		local x, y = R.HorrorsSpotCap(0, 0, 850, 0, 700)
		T.near(x, 650, 1e-6, "850 out with Grasp 700: capped at 650")
		T.near(y, 0, 1e-6, "on the line to the spot")
		x = R.HorrorsSpotCap(0, 0, 850, 0, 900)
		T.near(x, 850, 1e-6, "with Aether Lens (Grasp 900): 850 stays")
		x, y = R.HorrorsSpotCap(0, 0, 0, 1100, 900)
		T.near(x, 0, 1e-6, "Horrors' 1100 with the lens")
		T.near(y, 850, 1e-6, "capped at Grasp 900 - 50")
		x, y = R.HorrorsSpotCap(100, 100, 400, 500, 700)
		T.near(x, 400, 1e-6, "500 away: inside the cap, unchanged")
		T.near(y, 500, 1e-6, "unchanged")
		x, y = R.HorrorsSpotCap(0, 0, 0, 0, 700)
		T.eq(x, 0, "on her: unchanged")
		T.eq(y, 0, "unchanged")

		T.eq(R.HorrorGraspStep({ graspRange = 700, elapsed = 0.5, rooted = 0 }), "wait", "the glob still flies")
		T.eq(R.HorrorGraspStep({ graspRange = 700, elapsed = 1.0, rooted = 0 }), "missed", "landed, nobody rooted")
		T.eq(R.HorrorGraspStep({ graspRange = 700, elapsed = 1.2, rooted = 2 }), "wait", "two rooted, no horror yet")
		T.eq(R.HorrorGraspStep({ graspRange = 700, elapsed = 1.6, rooted = 2 }), "none", "no horror 1.5s on")
		T.eq(R.HorrorGraspStep({ dist = 650, graspRange = 700, elapsed = 1.2 }), "cast", "a horror in Grasp range")
		T.eq(R.HorrorGraspStep({ dist = 850, graspRange = 700, elapsed = 1.2 }), "walk", "150 past it: walk")
		T.eq(R.HorrorGraspStep({ dist = 850, graspRange = 700, elapsed = 2.6 }), "far", "the walk time is over")
		T.eq(R.HorrorGraspStep({ dist = 850, graspRange = 900, elapsed = 1.2 }), "cast", "with Aether Lens")
		T.eq(R.HorrorGraspStep({ dist = 1100, graspRange = 700, elapsed = 1.2 }), "wait", "400 past it: it may come")
		T.eq(R.HorrorGraspStep({ dist = 1100, graspRange = 700, elapsed = 1.6 }), "far", "400 past it after the wait")

		local _, why = R.ComboAnchorScore({ kind = "self", caught = 3, nearSide = true })
		T.eq(why, "self", "why: herself")
		_, why = R.ComboAnchorScore({ kind = "creep", caught = 0, nearSide = true })
		T.eq(why, "caught", "why: nobody in tentacle_range")
		_, why = R.ComboAnchorScore({ kind = "hero", caught = 1, nearSide = true, allyHp = 0.2 })
		T.eq(why, "ally-low", "why: a dying ally")
		_, why = R.ComboAnchorScore({ kind = "building", caught = 1, nearSide = false, safe = false })
		T.eq(why, "far-unsafe", "why: far side, in reach")
		local score
		score, why = R.ComboAnchorScore({ kind = "building", caught = 1, nearSide = true })
		T.ok(score > 0 and why == nil, "a building on the near side scores like a creep")
	end
)

T.test("bex rules: game 130 - no combo in a fight the retreat read calls lost, or with a hero on her", function()
	local R = rules()
	T.eq(R.ComboGate({ hardRetreat = true }), "retreat", "the hard-retreat hold (t=2051)")
	T.eq(R.ComboGate({ toDie = 1.3 }), "dying", "toDie 1.3 (t=2051)")
	T.eq(R.ComboGate({ toDie = 2.9 }), "dying", "toDie 2.9 (t=2733)")
	T.eq(R.ComboGate({ toDie = 5 }), nil, "toDie 5")
	T.eq(R.ComboGate({ closeHeroes = 1 }), "close", "an enemy hero within 600")
	T.eq(R.ToDie(600, 900), 2.0, "600 HP against 300 per second")
	T.eq(R.ToDie(600, 0), nil, "nothing hits her")
	T.eq(R.HorrorsReach(900, 900, 275), true, "900: on cast range")
	T.eq(R.HorrorsReach(1100, 900, 275), false, "1100: past cast range (blob no longer stretches)")
end)

T.test("bex: game 130 - no combo with an enemy hero within 600 of her", function()
	local X, bot, orders, _, enemies = comboScene()
	enemies[2]._loc = bot._loc + Vector(500, 100, 0)
	X.SkillsComplement()
	T.ok(orders[1] ~= "bex_eldritch_grasp" or bot._bexCombo == nil, "no combo Grasp")
	T.eq(bot._bexCombo, nil, "no combo")
	T.ok(printed("combo%-skip why=close variant=%S+ caught=%d+"), "the skip line")
end)

T.test("bex: game 130 - no combo when the enemy heroes kill her in under 3.6s (t=2051 toDie=1.3)", function()
	local X, bot, _, _, enemies = comboScene()
	for i = 1, 2 do
		enemies[i].GetEstimatedDamageToTarget = function()
			return bot:GetHealth()
		end
	end
	X.SkillsComplement()
	T.eq(bot._bexCombo, nil, "no combo")
	T.ok(printed("combo%-skip why=dying variant=grasp%-first caught=2 toDie=1%.5"), "the skip line")
end)

T.test("bex: live game 131 - the combo Grasps an anchor next to one enemy hero", function()
	local X, bot, orders, ally, enemies = comboScene()
	enemies[2]._loc = bot._loc + Vector(-3000, 0, 0)
	Stub.time = 0
	X.SkillsComplement()
	T.eq(orders[1], "bex_eldritch_grasp", "Eldritch Grasp")
	T.ok(printed("combo variant=grasp%-first anchor=%S+ kind=hero caught=1 step=grasp at=0%.0"), "caught=1")
	T.ok(bot._bexCombo ~= nil and bot._bexCombo.anchor == ally, "on the ally next to the hero")
end)

-- Live game 132: two heroes 680 out (inside Grasp 700, past COMBO_CLOSE 600), no ally near them. Returns X, bot, orders,
-- enemies, spots (the Horrors spots).
local function horrorFirstScene()
	local X, bot, orders, ally, enemies = comboScene()
	ally._loc = bot._loc + Vector(-3000, 0, 0)
	enemies[1]._loc = bot._loc + Vector(680, -60, 0)
	enemies[2]._loc = bot._loc + Vector(680, 60, 0)
	local spots = {}
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		orders[#orders + 1] = ability:GetName()
		spots[#spots + 1] = loc
	end
	return X, bot, orders, enemies, spots
end

-- The Horrors order, then its cooldown showing at t=0.1 (the Grasp step starts).
local function horrorFirstCast(X, bot, orders, spots)
	Stub.time = 0
	X.SkillsComplement()
	T.eq(orders[1], "bex_cosmic_horrors", "step 1: Cosmic Horrors")
	T.ok(GetUnitToLocationDistance(bot, spots[1]) <= 650 + 1, "the spot within Grasp 700 - 50 of her")
	local horrors = bot:GetAbilityByName("bex_cosmic_horrors")
	horrors.GetCooldownTimeRemaining = function()
		return 16
	end
	horrors.IsFullyCastable = function()
		return false
	end
	Stub.time = 0.1
	X.SkillsComplement()
	T.eq(bot._bexCombo.step, "grasp", "the Grasp step")
end

T.test(
	"bex: live game 132 - horror first: the Horrors in Grasp range, a walk to a horror past it, the Grasp",
	function()
		local X, bot, orders, _, spots = horrorFirstScene()
		local moves = {}
		bot.Action_MoveToLocation = function(_, loc)
			moves[#moves + 1] = loc
		end
		horrorFirstCast(X, bot, orders, spots)
		local horror = Stub.newUnit({ name = "npc_dota_bex_cosmic_horror", team = GetTeam(), hero = false })
		horror._loc = spots[1] + Vector(200, 0, 0)
		local baseList = GetUnitList
		GetUnitList = function(listType)
			local list = baseList(listType)
			if listType == UNIT_LIST_ALLIES or listType == UNIT_LIST_ALL then
				list[#list + 1] = horror
			end
			return list
		end
		local horrorDist = GetUnitToUnitDistance(bot, horror)
		T.ok(horrorDist > 700 and horrorDist < 1000, "the horror is past Grasp range")

		Stub.time = 0.2
		X.SkillsComplement()
		T.eq(#orders, 1, "no Grasp out of range")
		T.eq(#moves, 1, "she walks to the horror")
		T.ok(printed("combo variant=horror%-first horror%-walk dist=%d+ grasp=700"), "the walk line")
		T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 0.2, "under the cast hold")
		T.eq(X.ComboWaiting(), true, "the hold tick runs the combo")

		bot._loc = bot._loc + Vector(250, 0, 0)
		Stub.time = 0.5
		X.CastHoldTick()
		T.eq(orders[2], "bex_eldritch_grasp", "the Grasp once in range")
		T.eq(bot._bexCombo.anchor, horror, "on the horror")
		T.ok(printed("combo variant=horror%-first anchor=%S+ kind=horror caught=%d+ step=grasp"), "the grasp line")

		bot:GetAbilityByName("bex_eldritch_grasp").GetCooldownTimeRemaining = function()
			return 20
		end
		Stub.time = 0.6
		X.CastHoldTick()
		T.ok(printed("grasp%-horror%-ok cd=20"), "grasp-horror-ok")
		T.eq(bot._bexCombo.step, "shriek", "on to the Shriek")
	end
)

T.test("bex: live game 132 - horror first: a glob that rooted nobody ends the wait, with the unit-list scan", function()
	local X, bot, orders, _, spots = horrorFirstScene()
	horrorFirstCast(X, bot, orders, spots)
	Stub.time = 0.5
	X.SkillsComplement()
	T.eq(bot._bexCombo.step, "grasp", "the glob still flies: wait")
	Stub.time = 1.2
	X.SkillsComplement()
	T.ok(printed("combo variant=horror%-first no%-horror step=grasp why=missed"), "the no-horror line")
	T.ok(
		printed("combo%-horror%-scan variant=horror%-first why=missed horror=none rooted=0 horrors=0 units=%-"),
		"the scan line"
	)
	T.eq(#orders, 1, "no Grasp")
end)

T.test("bex: live game 132 - a combo with no anchor says why (combo-anchor-none)", function()
	local X, bot, _, ally, enemies = comboScene()
	ally._loc = bot._loc + Vector(-3000, 0, 0)
	enemies[1]._loc = bot._loc + Vector(650, 0, 0)
	enemies[2]._loc = bot._loc + Vector(9000, 0, 0)
	Stub.time = 0
	X.SkillsComplement()
	T.eq(bot._bexCombo, nil, "no combo")
	T.ok(
		printed("combo%-anchor%-none best=%S+ kind=%S+ score=0 heroes=0 dist=%S+ why=caught n=%d+ enemyDist=650"),
		"the anchor-none line"
	)
end)

T.test("bex: the combo ends when every latch snapped before the pull", function()
	local X, bot, orders, _, _, held = comboScene()
	Stub.time = 0
	X.SkillsComplement()
	local grasp = bot:GetAbilityByName("bex_eldritch_grasp")
	grasp.GetCooldownTimeRemaining = function()
		return 20
	end
	held["modifier_bex_eldritch_grasp_latch"] = true
	Stub.time = 0.1
	X.SkillsComplement()
	held["modifier_bex_eldritch_grasp_latch"] = nil
	Stub.time = 1.0
	X.CastHoldTick()
	Stub.time = 3.7
	X.CastHoldTick()
	T.eq(#orders, 1, "no Horrors at a pull that will not come")
	T.ok(printed("combo%-end variant=grasp%-first .* how=no%-latch"), "the end line")
	T.eq(bot._castHoldUntil == nil or bot._castHoldUntil < 3.7, true, "the hold released")
end)

T.test("bex: Cosmic Horrors does not harass a laner past cast range (maintainer, 2026-12-14)", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors" })
	manaBex(bot, 450, 500)
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	local spots = {}
	bot.ActionQueue_UseAbilityOnLocation = function(_, ability, loc)
		orders[#orders + 1] = ability:GetName()
		spots[#spots + 1] = loc
	end
	-- Inside cast range: harass still fires.
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(850, 0, 0)
	X.SkillsComplement()
	T.eq(orders[1], "bex_cosmic_horrors", "in cast range: the root goes out")
	T.near(GetUnitToLocationDistance(bot, spots[1]), 850, 1, "aimed at the laner")
	T.ok(printed("cosmic%-horrors why=harass .* max=900"), "max= is cast range only")
	-- Old blob-edge distance (1100): no harass.
	local X2 = loadBex()
	local bot2, orders2 = ready({ "bex_cosmic_horrors" })
	manaBex(bot2, 450, 500)
	bot2.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	Stub.teams[GetOpposingTeam()][1]._loc = bot2._loc + Vector(1100, 0, 0)
	X2.SkillsComplement()
	T.eq(#orders2, 0, "1100: past cast range, no harass (blob radius ignored)")
end)

-- Maintainer, 2026-12-13: "bex should not engorge enemies that are under madness hitting themselves".
T.test("bex rules: no Engorge on a Mad hero, except to save an ally", function()
	local R = rules()
	local cast, why = R.Engorge({ heroesIn = 2, mad = 1, killable = 1, towerDist = 500 })
	T.eq(cast, false, "a Mad hero in reach: no finish or tower Engorge")
	T.eq(why, "mad", "why")
	T.eq(R.Engorge({ heroesIn = 1, mad = 1, stall = true }), false, "no stall Engorge either")
	T.eq(select(2, R.Engorge({ heroesIn = 2, mad = 1, allyDying = true })), "save", "a dying ally still gets the save")
	T.eq(select(2, R.Engorge({ heroesIn = 1, mad = 0, killable = 1 })), "finish", "no Mad hero: as before")
end)

-- 15. Game 138 (build 64496b0): Mass deaths, the hold over the retreat, the Tendril anchor, the Shriek through death --

T.test("bex: game 138 - an engage Mass whose fight is gone when the order goes out is dropped (t=2013)", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_howling_mass" })
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	Stub.time = 0
	X.Request("mass", nil, "engage")
	T.eq(#orders, 0, "nobody within 600: no Mass")
	T.ok(printed("hold%-drop cause=no%-hero kind=mass why=engage near=0"), "the drop line")
	T.eq(bot._bexMass, nil, "no Mass tracked")
end)

-- In The Howling Mass with two enemy heroes 800 out and our heroes where the stub puts them (next to her).
local function rollingBex()
	local X = loadBex()
	local bot = ready({})
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(800, 0, 0)
	enemies[2]._loc = bot._loc + Vector(850, 100, 0)
	bot._bexMass = { start = 9, loc = bot._loc, why = "roll", castHp = 1, up = true, upAt = 10 }
	return X, bot, moves
end

T.test("bex: in the Mass she goes home on barrier only when HP is also under STEER_HOME_HP", function()
	local X, bot, moves = rollingBex()
	local hurt = false
	bot.WasRecentlyDamagedByAnyHero = function()
		return hurt
	end
	Stub.time = 10
	X.SkillsComplement()
	T.ok(printed("howling%-mass%-steer target=%S+ .* why=first .* home=%- barrier=up"), "the first pick, barrier up")
	T.ok(moves[1] ~= nil and moves[1].x > bot._loc.x, "rolling at the group")
	-- Hit on the barrier: no HP lost, she rolls on.
	hurt = true
	Stub.time = 10.5
	X.SkillsComplement()
	T.eq(bot._bexSteer.target ~= "fountain", true, "hit on the barrier: not home")
	-- HP 1.00 to 0.90 while hit: BarrierGone fires, but she is still healthy (match 9142687804 t=3747).
	bot._hp = bot:GetMaxHealth() * 0.9
	Stub.time = 11
	X.SkillsComplement()
	T.ok(
		printed("howling%-mass%-barrier gone=yes secs=1%.0 hp=0%.90 peak=1%.00 hurt=true why=roll"),
		"the barrier line"
	)
	T.eq(bot._bexSteer.target ~= "fountain", true, "barrier gone at high HP: keep rolling")
	-- Under STEER_HOME_HP with barrier gone and hit: home=barrier.
	bot._hp = bot:GetMaxHealth() * 0.30
	Stub.time = 11.5
	X.SkillsComplement()
	T.eq(bot._bexSteer.target, "fountain", "home")
	T.ok(
		printed("howling%-mass%-steer target=fountain .* why=home hurt=true home=barrier barrier=gone"),
		"home=barrier"
	)
	T.ok(moves[#moves].x < bot._loc.x, "rolling home")
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 11.5, "the hold keeps the modes off on the way home")
end)

T.test("bex: game 143 - a healthy hard retreat (tag 201) in the Mass keeps the hold and the roll", function()
	local X, bot = rollingBex()
	Stub.time = 10
	bot._retreatDesireNow, bot._retreatLineNow, bot._retreatDesireAt = 0.98, 201, 10
	bot._castHoldUntil = 10.5
	X.SkillsComplement()
	T.ok(not printed("hold%-break why=retreat"), "no break at full HP with no hero on her")
	T.ok(printed("hold%-keep why=mass%-hard%-retreat line=201 desire=0%.98 hp=1%.00 hitters=0"), "the keep line")
	T.ok(bot._bexSteer == nil or bot._bexSteer.target ~= "fountain", "not rolling home")
end)

-- Game 138 (with tag 201 then): a retreat at 0.98 breaks the hold. Tag 184 (a unit run) stands in since game 143's
-- fix keeps the healthy hard retreat off in the Mass.
T.test("bex: game 138 - the retreat mode at 0.98 breaks the hold; in the Mass she rolls home without it", function()
	local X, bot, moves = rollingBex()
	Stub.time = 10
	bot._retreatDesireNow, bot._retreatLineNow, bot._retreatDesireAt = 0.98, 184, 10
	bot._castHoldUntil = 10.5
	X.SkillsComplement()
	T.ok(printed("hold%-break why=retreat desire=0%.98 line=184 held=true pending=%- mass=true"), "the break line")
	T.eq(bot._bexSteer.target, "fountain", "home")
	T.ok(printed("howling%-mass%-steer target=fountain .* why=home .* home=retreat"), "home=retreat")
	T.eq(bot._castHoldUntil, nil, "no hold: the retreat mode drives her")
	T.ok(#moves >= 1 and moves[#moves].x < bot._loc.x, "the steer's moves go home too")
	-- The break holds 3s past the last read that asked for it, and the outpost mode reads it.
	bot._retreatDesireNow = 0.5
	Stub.time = 12
	T.eq(X.RetreatBreak(), true, "still on 2s later")
	Stub.time = 13.1
	T.eq(X.RetreatBreak(), false, "off 3s after the last 0.98")
end)

T.test("bex: game 138 - a retreat read for an item trip does not break the hold, a waiting cast is dropped", function()
	local X = loadBex()
	local bot = ready({ "bex_howling_mass" })
	Stub.time = 10
	bot._retreatDesireNow, bot._retreatLineNow, bot._retreatDesireAt = 1.5, 388, 10
	T.eq(X.RetreatBreak(), false, "tag 388 (complete an item): no break")
	bot._retreatLineNow = 201
	bot._retreatDesireNow = 0.98
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	X.Request("mass", nil, "teamfight")
	T.eq(bot._bexPending, nil, "the Mass order waiting for the hold is dropped")
	T.ok(printed("hold%-drop cause=retreat kind=mass why=teamfight"), "the drop line")
end)

T.test("bex: game 138 - the outpost mode gives the hold up while the retreat breaks it", function()
	local bot = Stub.reset({ hero = BEX, slot = 4, time = 100 })
	local ok, err = Stub.load("mode_outpost_generic")
	if not ok then
		error(tostring(err), 0)
	end
	bot._castHoldUntil = 101
	T.eq(GetDesire(), BOT_DESIRE_OVERRIDE * 1.5, "a running cast hold holds")
	bot._bexRetreatBreak = function()
		return true
	end
	T.ok(GetDesire() < BOT_DESIRE_OVERRIDE * 1.5, "the retreat breaks it")
end)

T.test("bex: game 138 - a Shriek she died in ends how=died at her last think, not timeout at the respawn", function()
	local X = loadBex()
	local bot = ready({})
	local function shriek()
		return { start = 2953.6, lastHit = 2953.6, why = "mass", seen = {}, coneHp = {}, deaths = 0, aliveAt = 2953.6 }
	end
	-- A think gap of 4s with the death count readable and unchanged is no death (a stun).
	bot._bexShriek = shriek()
	Stub.time = 2957.6
	X.TrackShriek()
	T.eq(printed("how=died"), nil, "alive: no death line")
	bot._bexShriek = shriek()
	bot._bexShriek.aliveAt = 2958
	GetHeroDeaths = function()
		return 1
	end
	Stub.time = 3058
	X.TrackShriek()
	T.ok(printed("%[SHy%-BEX%] t=2958 bex shriek%-end secs=4%.4 heroesMax=0 how=died why=mass respawned=3058"), "died")
	T.eq(printed("how=timeout"), nil, "not a timeout")
	T.eq(bot._bexShriek, nil, "state cleared")
end)

-- Game 138, t=4432: the combo picked her own npc_dota_bex_tendril as the Grasp anchor and the game refused it.
local function anchorScene(name)
	local X, bot, orders, ally = comboScene()
	local unit = Stub.newUnit({ name = name, team = GetTeam(), hero = false })
	unit._loc = ally._loc
	ally._loc = bot._loc + Vector(-3000, 0, 0)
	local baseList = GetUnitList
	GetUnitList = function(listType)
		local list = baseList(listType)
		if listType == UNIT_LIST_ALLIES or listType == UNIT_LIST_ALL then
			list[#list + 1] = unit
		end
		return list
	end
	Stub.time = 0
	X.SkillsComplement()
	return bot, orders, unit
end

T.test("bex: game 138 - her own Tendril is never a Grasp anchor; another allied unit there is", function()
	local bot, _, unit = anchorScene("npc_dota_test_summon")
	T.ok(printed("combo variant=grasp%-first anchor=npc_dota_test_summon kind=unit"), "control: a unit there anchors")
	T.ok(bot._bexCombo ~= nil and bot._bexCombo.anchor == unit, "on the unit")
	local bot2, _, tendril = anchorScene("npc_dota_bex_tendril")
	T.eq(printed("anchor=npc_dota_bex_tendril"), nil, "the Tendril is skipped")
	T.ok(bot2._bexCombo == nil or bot2._bexCombo.anchor ~= tendril, "not the combo anchor")
end)
