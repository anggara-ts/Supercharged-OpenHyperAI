-- bots/heroes/hero_keeper_of_the_light.lua: who gets Chakra Magic (#10).
local T = ...
local Stub = T.stub

local function keeper()
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 5 })
	local ok, result = Stub.load("bots/heroes/hero_keeper_of_the_light")
	if not ok then
		error(tostring(result), 0)
	end
	return result
end

-- mana_restore 170 (level 2), self_bonus 30: 221 on himself.
T.test("keeper: Chakra Magic goes to a low ally first", function()
	local X = keeper()
	local own = { unit = "keeper", missing = 400, ratio = 0.5, spellOnCooldown = true }
	local allies = {
		{ unit = "lion", missing = 300, ratio = 0.4 },
		{ unit = "sven", missing = 250, ratio = 0.2 },
		{ unit = "lich", missing = 100, ratio = 0.1 },
	}
	local target, why = X.ChakraMagicChoice(own, allies, 170, 30)
	T.eq(target, "sven", "the lowest ally that can take the whole restore")
	T.eq(why, "ally-low", "why")
end)

T.test("keeper: Chakra Magic on himself when he is the empty one", function()
	local X = keeper()
	local own = { unit = "keeper", missing = 700, ratio = 0.1, spellOnCooldown = false }
	local allies = { { unit = "lion", missing = 300, ratio = 0.4 } }
	local target, why = X.ChakraMagicChoice(own, allies, 170, 30)
	T.eq(target, "keeper", "Keeper under 30% and lower than the ally")
	T.eq(why, "self-mana", "why")
end)

T.test("keeper: Chakra Magic on himself after a spell", function()
	local X = keeper()
	local allies = { { unit = "lion", missing = 100, ratio = 0.8 } }
	local target, why =
		X.ChakraMagicChoice({ unit = "keeper", missing = 125, ratio = 0.8, spellOnCooldown = true }, allies, 170, 30)
	T.eq(target, "keeper", "Illuminate on cooldown, 125 of 221 used")
	T.eq(why, "after-spell", "why")
	target =
		X.ChakraMagicChoice({ unit = "keeper", missing = 60, ratio = 0.9, spellOnCooldown = true }, allies, 170, 30)
	T.eq(target, nil, "nearly full: keep it")
	target =
		X.ChakraMagicChoice({ unit = "keeper", missing = 125, ratio = 0.8, spellOnCooldown = false }, allies, 170, 30)
	T.eq(target, nil, "nothing on cooldown and not missing 1.2x the restore")
end)

T.test("keeper: Chakra Magic tops up an ally when nobody is low", function()
	local X = keeper()
	local own = { unit = "keeper", missing = 20, ratio = 0.97, spellOnCooldown = false }
	local allies = {
		{ unit = "medusa", missing = 500, ratio = 0.75 },
		{ unit = "zuus", missing = 300, ratio = 0.7 },
	}
	local target, why = X.ChakraMagicChoice(own, allies, 170, 30)
	T.eq(target, "medusa", "the ally missing the most")
	T.eq(why, "ally-top-up", "why")
end)

-- #378 evidence helpers: enemy heroes in Illuminate's wave path and in Blinding Light's radius. Plain x / y tables.
-- Illuminate: range 1550, radius 400; Blinding Light rank 1: cast range 500, radius 425 (datafeed hero 90, 7.42).
T.test("keeper: distance from a point to the wave segment", function()
	local X = keeper()
	T.near(X.SegmentDistance(0, 0, 1000, 0, 500, 300), 300, 1e-9, "beside the middle")
	T.near(X.SegmentDistance(0, 0, 1000, 0, -300, 400), 500, 1e-9, "behind the start: distance to the start")
	T.near(X.SegmentDistance(0, 0, 1000, 0, 1300, 400), 500, 1e-9, "past the end: distance to the end")
	T.near(X.SegmentDistance(0, 0, 0, 0, 30, 40), 50, 1e-9, "a zero-length segment is a point")
end)

T.test("keeper: heroes in one Illuminate wave", function()
	local X = keeper()
	local origin = { x = 0, y = 0 }
	local heroes = { { x = 600, y = 100 }, { x = 1400, y = -350 }, { x = 1700, y = 0 }, { x = 0, y = 900 } }
	-- Aimed along +x, 1550 long and 400 wide: the first two, and the third 150 past the end.
	T.eq(X.CountInWave(heroes, origin, { x = 300, y = 0 }, 1550, 400), 3, "aim along +x")
	T.eq(X.CountInWave(heroes, origin, { x = 0, y = 500 }, 1550, 400), 1, "aim along +y")
	T.eq(X.CountInWave(heroes, origin, { x = 0, y = 0 }, 1550, 400), 0, "aim on the origin: nobody within 400")
	-- Aimed at any one hero it takes 2; aimed between the first two (1000, -125) it takes 3.
	T.eq(X.BestWaveCount(heroes, origin, 1550, 400), 3, "the best aim is between two heroes")
	T.eq(
		X.BestWaveCount({ { x = 1600, y = 0 }, { x = 1700, y = 0 } }, origin, 1550, 400),
		0,
		"nobody in range to aim at"
	)
end)

T.test("keeper: heroes in one Blinding Light", function()
	local X = keeper()
	local origin = { x = 0, y = 0 }
	T.eq(X.CountInCircle({ { x = 100, y = 0 }, { x = 500, y = 0 } }, { x = 0, y = 0 }, 425), 1, "one inside 425")
	-- Two heroes 300 apart at 800-1100: the first is past the cast range (500), so the centre moves in to 500.
	local pair = { { x = 800, y = 0 }, { x = 1100, y = 0 } }
	T.eq(X.BestCircleCount(pair, origin, 500, 425), 1, "centre at 500 reaches 800 only")
	T.eq(X.BestCircleCount({ { x = 400, y = 0 }, { x = 700, y = 0 } }, origin, 500, 425), 2, "both within one radius")
	-- 800 apart: a centre on either hero misses the other; their middle (500, 0) is 400 from each.
	T.eq(X.BestCircleCount({ { x = 500, y = 400 }, { x = 500, y = -400 } }, origin, 500, 425), 2, "centred between")
	T.eq(X.BestCircleCount({ { x = 2000, y = 0 } }, origin, 500, 425), 0, "out of reach")
end)

-- The first [SHy-KOTL] line the stub printed that holds text, or nil.
local function printedWith(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return line
		end
	end
	return nil
end

-- Keeper with Illuminate and Blinding Light trained and ready, two enemy heroes 400-510 in front, the rest far away.
local function keeperWithGroup()
	local X = keeper()
	local bot = GetBot()
	for _, enemy in ipairs(Stub.teams[GetOpposingTeam()]) do
		enemy._loc = bot._loc + Vector(9000, 0, 0)
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(400, 0, 0)
	enemies[2]._loc = bot._loc + Vector(500, 100, 0)
	local values = { range = 1550, radius = 400, max_channel_time = 3 }
	local illuminate = bot:GetAbilityByName("keeper_of_the_light_illuminate")
	for _, ability in ipairs({ illuminate, bot:GetAbilityByName("keeper_of_the_light_blinding_light") }) do
		ability.GetSpecialValueInt = function(_, key)
			return values[key] or 0
		end
		ability.GetSpecialValueFloat = ability.GetSpecialValueInt
		ability.IsTrained = function()
			return true
		end
		ability.IsFullyCastable = function()
			return true
		end
		ability.GetCastRange = function()
			return 500
		end
	end
	return X, bot, enemies, illuminate
end

T.test("keeper: the #378 cast, release and group-skip lines print", function()
	local X, _, enemies, illuminate = keeperWithGroup()
	Stub.time = 0
	X.LogIlluminateCast("engage", enemies[1]._loc)
	T.ok(printedWith("illuminate why=engage heroesPath=2"), "the cast line counts both heroes in the wave")
	X.LogBlindCast("save", enemies[1]._loc)
	T.ok(printedWith("blind-cast why=save heroesIn=2"), "the Blinding Light line counts both heroes in the radius")
	-- Both spells were just ordered: no group-skip for them while Keeper winds them up.
	Stub.time = 0.5
	X.LogGroupSkip("no-branch")
	T.eq(printedWith("group-skip"), nil, "no group-skip for a spell ordered 0.5s ago")
	-- The wave starts (Illuminate on cooldown); Keeper is not seen channelling, so the timer ends it.
	illuminate.GetCooldownTimeRemaining = function()
		return 10
	end
	for _, time in ipairs({ 1, 2, 3, 4 }) do
		Stub.time = time
		X.TrackIlluminate()
	end
	T.eq(printedWith("illuminate-release"), nil, "still charging 3s after the start")
	Stub.time = 4.6
	X.TrackIlluminate()
	T.ok(
		printedWith("illuminate-release secs=3.0 heroesPath=2 creepsPath=0 early=no how=timer castWhy=engage"),
		"the release line"
	)
	-- Ready again (the stub's IsCooldownReady), 4.6s after the orders: both spells skipped with 2 heroes in reach.
	X.LogGroupSkip("no-branch")
	T.ok(printedWith("group-skip spell=illuminate heroes=2 why=no-branch"), "Illuminate group-skip")
	T.ok(printedWith("group-skip spell=blinding_light heroes=2 why=no-branch"), "Blinding Light group-skip")
	T.eq(printedWith("log-error"), nil, "no evidence function failed")
end)

T.test("keeper: SkillsComplement runs with the #378 lines", function()
	local X = keeperWithGroup()
	X.SkillsComplement()
	T.eq(printedWith("log-error"), nil, "no evidence function failed")
end)

-- #378 channel cut: under one of Valve's modes (attack) Keeper asks the outpost hold first and casts once it is on.
T.test("keeper: an Illuminate under Valve's attack mode waits for the outpost hold", function()
	local X, bot, enemies = keeperWithGroup()
	Stub.time = 10
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	T.ok(X.NeedsCastHold(), "attack mode is Valve's for Keeper: hold first")
	X.AskCastHold("engage", enemies[1]._loc)
	T.ok(printedWith("illuminate-hold ask why=engage"), "the ask line")
	T.eq(bot._kotlHoldWantAt, 10, "the outpost hold is asked")
	Stub.time = 10.1
	T.eq(X.HeldIlluminateStep(), "wait", "still in attack mode after 0.1s")
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	Stub.time = 10.3
	T.eq(X.HeldIlluminateStep(), "cast", "the hold is on")
	T.ok(printedWith("illuminate-hold cast why=engage"), "the cast line")
	T.ok(not X.NeedsCastHold(), "under the outpost hold no new ask")
	bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	T.ok(not X.NeedsCastHold(), "our push mode gives no order while he channels")
end)

T.test("keeper: a held Illuminate is dropped when its target leaves", function()
	local X, bot, enemies = keeperWithGroup()
	Stub.time = 20
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.illuminate_status = { "engage", enemies[1] }
	X.AskCastHold("engage", enemies[1]._loc)
	enemies[1]._loc = bot._loc + Vector(5000, 0, 0)
	Stub.time = 20.1
	T.eq(X.HeldIlluminateStep(), "drop", "the target is out of the wave's reach")
	T.ok(printedWith("illuminate-hold drop why=engage reason=target"), "the drop line")
	T.eq(bot._kotlHoldWantAt, nil, "the outpost hold is no longer asked")
end)
