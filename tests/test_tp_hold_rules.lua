-- bots/lib/systems/tp_hold_rules.lua (#317): the lone-TP hold, its 3s stickiness and the defend TP fallback landing.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_hold_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
end

T.test("tp hold: lone means fewer than 2 allies, or outnumbered by 2 or more", function()
	local R = rules()
	T.eq(R.Lone(5, 1), true, "game 097 11:29: alone with one ally against 5")
	T.eq(R.Lone(5, 2), true, "3 of us against 5: still held (it went out at this count before)")
	T.eq(R.Lone(5, 3), false, "4 against 5")
	T.eq(R.Lone(3, 2), false, "3 against 3")
	T.eq(R.Lone(3, 1), true, "2 against 3: the old rule")
	T.eq(R.Lone(2, 0), false, "two enemies: no hold")
end)

T.test("tp hold: a hold sticks for 3s on the same spot", function()
	local R = rules()
	T.eq(R.Sticky(689.2, 692, 6671, -2351, 6671, -2351), true, "same spot, inside 3s")
	T.eq(R.Sticky(689.2, 692, 6671, -2351, 6000, -2000), true, "a nearby spot")
	T.eq(R.Sticky(692.1, 692, 6671, -2351, 6671, -2351), false, "after 3s")
	T.eq(R.Sticky(689.2, 692, 6671, -2351, -3000, 1600), false, "another lane")
	T.eq(R.Sticky(689.2, nil, nil, nil, 0, 0), false, "no hold")
end)

T.test("tp hold: the defend lane from the TP reason", function()
	local R = rules()
	T.eq(R.DefendLane("前往守塔:tower_bot"), "bot")
	T.eq(R.DefendLane("出去发育"), nil, "not a defend TP")
end)

-- Game 098 19:30 (t=1170): Lina's defend TP to the Radiant bottom lane was held (lone-into-5) and the old fallback sent
-- her to the T3 (-4251,-6137). The T2 at about (-250,-6050) was alive; Dire stood at (369,-6371) (578,-6266)
-- (737,-6131) (1055,-6131) (1068,-6190).
local FOUNTAIN = { x = -7172, y = -6652 }
local DIRE_1930 = { { 369, -6371 }, { 578, -6266 }, { 737, -6131 }, { 1055, -6131 }, { 1068, -6190 } }
local function counter(enemies, allies)
	return function(x, y, radius)
		local e, a = 0, 0
		for _, p in ipairs(enemies) do
			if (p[1] - x) ^ 2 + (p[2] - y) ^ 2 <= radius * radius then
				e = e + 1
			end
		end
		for _, p in ipairs(allies or {}) do
			if (p[1] - x) ^ 2 + (p[2] - y) ^ 2 <= radius * radius then
				a = a + 1
			end
		end
		return e, a
	end
end

T.test("tp hold: game 098 19:30 aims 700 behind the bot T2, not the T3", function()
	local R = rules()
	local towers = { { tier = 3, x = -3951, y = -6100 }, { tier = 2, x = -250, y = -6050 } }
	local pick, tried = R.PickAim(towers, FOUNTAIN, 8000, counter(DIRE_1930))
	T.eq(pick.tier, 2, "the T2")
	T.eq(pick.why, "clear")
	T.eq(pick.enemies, 0, "none within 1200 of the landing")
	T.eq(tried, "t2:0/0")
	T.ok(pick.landX < pick.x - 600 and pick.landX > pick.x - 720, "about 700 toward our fountain: " .. pick.landX)
	local dx, dy = pick.landX - pick.x, pick.landY - pick.y
	T.ok(math.abs(math.sqrt(dx * dx + dy * dy) - 700) < 1, "700 behind")
end)

T.test("tp hold: a covered landing moves inward, the T3 fallback last", function()
	local R = rules()
	local towers =
		{ { tier = 1, x = 1000, y = -6400 }, { tier = 2, x = -250, y = -6050 }, { tier = 3, x = -3951, y = -6100 } }
	local pick, tried = R.PickAim(towers, FOUNTAIN, 8000, counter(DIRE_1930))
	T.eq(pick.tier, 2, "behind the T1 has 5 Dire within 1200: the T2")
	T.eq(tried, "t1:5/0,t2:0/0")
	local atT2 = { { -900, -6100 }, { -1000, -6200 }, { -800, -6000 } }
	pick, tried = R.PickAim(towers, FOUNTAIN, 8000, counter(atT2))
	T.eq(pick.tier, 3, "3 Dire behind the T2: the T3")
	T.eq(pick.why, "clear", "the T3 landing is clear too")
	pick = R.PickAim(towers, FOUNTAIN, 8000, counter(atT2, { { -950, -6100 }, { -900, -6150 }, { -1000, -6050 } }))
	T.eq(pick.tier, 2, "3 allies there too: covered")
	T.eq(pick.why, "covered")
	local atT3 = { { -4500, -6200 }, { -4600, -6250 }, { -4400, -6150 } }
	pick = R.PickAim({ { tier = 3, x = -3951, y = -6100 } }, FOUNTAIN, 8000, counter(atT3))
	T.eq(pick, nil, "3 Dire at the T3 too: hold")
	local twoAtT3 = { { -4500, -6200 }, { -4600, -6250 } }
	pick = R.PickAim({ { tier = 3, x = -3951, y = -6100 } }, FOUNTAIN, 8000, counter(twoAtT3))
	T.eq(pick.why, "t3-fallback", "2 within 1200 of the landing, fewer than 3 at the T3")
	T.eq(R.PickAim({}, FOUNTAIN, 8000, counter({})), nil, "no tower left")
end)

T.test("tp hold: a tower farther out than the held target is skipped", function()
	local R = rules()
	local towers = { { tier = 1, x = 5000, y = -6400 }, { tier = 2, x = -250, y = -6050 } }
	local pick, tried = R.PickAim(towers, FOUNTAIN, 7000, counter({}))
	T.eq(pick.tier, 2)
	T.eq(tried, "t2:0/0")
end)

T.test("tp hold: an outnumbered lane front is FountainSafeHold's front rule", function()
	local R = rules()
	T.eq(R.FrontOutnumbered(5, 0), true, "5 against 0")
	T.eq(R.FrontOutnumbered(3, 1), true, "3 against 1")
	T.eq(R.FrontOutnumbered(3, 2), false, "3 against 2")
	T.eq(R.FrontOutnumbered(5, 3), true, "5 against 3")
	T.eq(R.FrontOutnumbered(5, 4), false, "5 against 4")
	T.eq(R.FrontOutnumbered(2, 0), false, "2 at the front")
	T.eq(R.FrontOutnumbered(nil, nil), false, "no count")
	local front = { x = 6696, y = -2021, enemies = 5, allies = 0 }
	T.eq(R.FrontSkip(6323, -1542, front), true, "a landing about 600 from it")
	T.eq(R.FrontSkip(6460, 1080, front), false, "a landing about 3100 from it")
	T.eq(R.FrontSkip(6323, -1542, { x = 6696, y = -2021, enemies = 3, allies = 2 }), false, "3 against 2: kept")
	T.eq(R.FrontSkip(6323, -1542, nil), false, "no front: the old rule")
end)

-- Game 238 16:54 (t=1014): Keeper of the Light (Dire), sent from the fountain by the defend forecast, was held
-- lone-into-5 at the bottom T1 (6269,-2240, 14% HP), then re-aimed 700 behind the same T1 (the log's 6323,-1542, "t1:0/0
-- why=clear"). Our lane front at -500 was 6696,-2021 with frontEnemies=5 frontAllies=0; Radiant heroes stood about
-- 1000 from it toward the tower (Io 6351,-2982, Techies 6463,-3228; the other three placed nearby, more than 1200 from
-- the landing as the log's t1:0/0 says). The T1 fell at t=1016, she died 0 v 5 at t=1022. The Dire fountain and the T2
-- / T3 positions are approximate (the T2 from the log's landing 6461,1081 behind it).
local FOUNTAIN_DIRE = { x = 6937, y = 6400 }
local RADIANT_1014 = { { 6351, -2982 }, { 6463, -3228 }, { 6200, -2850 }, { 6400, -2800 }, { 6550, -2900 } }
local FRONT_1014 = { x = 6696, y = -2021, enemies = 5, allies = 0 }

T.test("tp hold: game 238 16:54 skips the T1 next to an outnumbered front, the T2 next", function()
	local R = rules()
	local towers =
		{ { tier = 1, x = 6269, y = -2240 }, { tier = 2, x = 6420, y = 380 }, { tier = 3, x = 6260, y = 3000 } }
	local pick, tried = R.PickAim(towers, FOUNTAIN_DIRE, 9000, counter(RADIANT_1014))
	T.eq(pick.tier, 1, "without the front: the old aim behind the T1 (the bug)")
	T.eq(tried, "t1:0/0")
	T.ok(math.abs(pick.landX - 6323) < 5 and math.abs(pick.landY + 1542) < 5, "the log's landing")
	local skipped
	pick, tried, skipped = R.PickAim(towers, FOUNTAIN_DIRE, 9000, counter(RADIANT_1014), FRONT_1014)
	T.eq(pick.tier, 2, "the T2")
	T.eq(pick.why, "clear")
	T.eq(tried, "t1:front5/0,t2:0/0")
	T.eq(#skipped, 1)
	T.eq(skipped[1], 1, "the T1 skipped for the front")
	-- Only the T1 alive: hold (no TP).
	pick, tried, skipped = R.PickAim({ towers[1] }, FOUNTAIN_DIRE, 9000, counter(RADIANT_1014), FRONT_1014)
	T.eq(pick, nil, "the T1 alone: hold")
	T.eq(tried, "t1:front5/0")
	T.eq(skipped[1], 1)
	-- The T3 next to an outnumbered front: no T3 fallback either.
	local frontAtT3 = { x = 6300, y = 2500, enemies = 5, allies = 0 }
	pick, tried, skipped = R.PickAim({ towers[3] }, FOUNTAIN_DIRE, 9000, counter({}), frontAtT3)
	T.eq(pick, nil, "the T3 next to the front: hold")
	T.eq(#skipped, 1)
	T.eq(skipped[1], 3)
	-- 4 of ours there or teleporting there against 5 is not outnumbered: the T1 is kept.
	pick =
		R.PickAim(towers, FOUNTAIN_DIRE, 9000, counter(RADIANT_1014), { x = 6696, y = -2021, enemies = 5, allies = 4 })
	T.eq(pick.tier, 1, "4 of ours at the front: the T1")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "tp-aim-skip why=front-outnumbered", 1, true) ~= nil, "logged")
	T.ok(string.find(src, "TpHoldRules.FRONT_OFFSET", 1, true) ~= nil, "the wrapper measures the front")
end)

T.test("tp hold: game 098 19:30 keeps the T2 with the front counted", function()
	local R = rules()
	-- The log's ourFront (offset 0) was -370,-6392; the -500 front is about 500 farther toward our base on this
	-- straight stretch (estimated). About 2 Dire were within 1600 of it: not outnumbered.
	local frontX, frontY = -870, -6392
	local frontEnemies = counter(DIRE_1930)(frontX, frontY, R.FRONT_RADIUS)
	T.eq(frontEnemies, 2, "2 Dire within 1600 of the -500 front")
	local towers = { { tier = 3, x = -3951, y = -6100 }, { tier = 2, x = -250, y = -6050 } }
	local pick, tried, skipped = R.PickAim(
		towers,
		FOUNTAIN,
		8000,
		counter(DIRE_1930),
		{ x = frontX, y = frontY, enemies = frontEnemies, allies = 0 }
	)
	T.eq(pick.tier, 2, "the T2")
	T.eq(pick.why, "clear")
	T.eq(tried, "t2:0/0")
	T.eq(#skipped, 0)
end)

T.test("tp hold: a sticky hold renews while still lone (game 100, t=2537 Spirit Breaker)", function()
	local R = rules()
	-- Set at t=2534 until 2537. A count at 2536.5 that is still lone renews it to 2539.5.
	local untilAt, renewed = R.StickyNext(2536.5, 2537, R.Lone(5, 1))
	T.eq(renewed, true, "lone-into-5 again: renewed")
	T.near(untilAt, 2539.5, 1e-9)
	-- One count that is not lone does not end it: it runs out at its old time.
	untilAt, renewed = R.StickyNext(2537, untilAt, R.Lone(5, 3))
	T.eq(renewed, false, "4 against 5: kept, not renewed")
	T.near(untilAt, 2539.5, 1e-9, "old time")
	T.eq(R.Sticky(2538, untilAt, 3831, 5798, 3998, 5838), true, "t=2538 TP 170 away: still held")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "TpHoldRules.StickyNext(", 1, true) ~= nil, "the TP wrapper renews")
end)

T.test("tp hold: the fountain TP's safe landing is counted (game 100, 48:22 Lina)", function()
	local R = rules()
	T.eq(R.FountainSafeHold(4, 0), true, "alone against 4: hold")
	T.eq(R.FountainSafeHold(2, 1), true, "1 against 2: hold")
	T.eq(R.FountainSafeHold(2, 2), false, "2 against 2: go")
	T.eq(R.FountainSafeHold(1, 0), false, "one enemy: go")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "fountain-tp-safe %s lane=%s land=", 1, true) ~= nil, "landing logged")
	-- A hold falls through to the TP reasons below (it does not end the TP rule).
	T.ok(string.find(src, "if not holdSafe then", 1, true) ~= nil, "hold falls through")
end)

T.test("tp hold: an outnumbered front holds the safe landing too (#328, game 101 t=1406 Earth Spirit)", function()
	local R = rules()
	T.eq(R.FountainSafeHold(0, 1, 5, 0), true, "safe spot empty, but 5 against 0 at the front: hold")
	T.eq(R.FountainSafeHold(0, 0, 3, 1), true, "3 against 1 at the front: hold")
	T.eq(R.FountainSafeHold(0, 0, 3, 2), false, "3 against 2: go")
	T.eq(R.FountainSafeHold(0, 0, 2, 0), false, "2 at the front: the safe spot is fine")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(src, "FountainSafeHold%(%s*enemiesAtSafe,%s*alliesAtSafe,%s*#enemiesAtFront,%s*#alliesAtFront")
			~= nil,
		"the front counts are passed"
	)
end)

-- #328, maintainer decision (game 101): every defend TP lands behind the defended tower, or on its side away from the
-- grouped enemy heroes. Radiant bottom lane: T1 (4900,-6100), T2 (-250,-6050), T3 (-3951,-6100); fountain FOUNTAIN.
local BOT_TOWERS = {
	{ tier = 3, x = -3951, y = -6100 },
	{ tier = 1, x = 4900, y = -6100 },
	{ tier = 2, x = -250, y = -6050 },
}

T.test("tp aim: a defend TP lands 700 behind the tower nearest the enemy front", function()
	local R = rules()
	local front = { x = 5600, y = -6200 }
	local pick, tried = R.DefendAim(BOT_TOWERS, FOUNTAIN, front, {}, counter({}))
	T.eq(pick.tier, 1, "the T1 (nearest the enemy wave)")
	T.eq(pick.side, "behind", "no enemy hero seen: toward the fountain")
	T.eq(pick.why, "clear")
	T.eq(tried, "t1:0/0")
	local dx, dy = pick.landX - pick.x, pick.landY - pick.y
	T.ok(math.abs(math.sqrt(dx * dx + dy * dy) - 700) < 1, "700 from the tower")
	T.ok(pick.landFront > pick.towerFront, "the landing is farther from the wave than the tower")
	-- The old click (the lane front) was on the wave's side of the tower.
	T.ok(pick.landX < pick.x, "on our side")
end)

T.test("tp aim: the landing is on the side away from the grouped enemy heroes", function()
	local R = rules()
	-- Three Dire heroes stand south-west of the T2 (diving from our jungle): the landing goes north-east of it.
	local heroes = { { x = -700, y = -6600 }, { x = -600, y = -6700 }, { x = -800, y = -6500 } }
	local front = { x = 400, y = -6100 }
	local pick = R.DefendAim({ { tier = 2, x = -250, y = -6050 } }, FOUNTAIN, front, heroes, counter({}))
	T.eq(pick.side, "away", "away from their centre")
	T.eq(pick.near, 3, "three counted")
	T.ok(pick.landX > pick.x and pick.landY > pick.y, "north-east of the tower: " .. pick.landX .. "," .. pick.landY)
	-- A hero far from the tower does not count: toward the fountain.
	local far = R.DefendAim(
		{ { tier = 2, x = -250, y = -6050 } },
		FOUNTAIN,
		front,
		{ { x = 5000, y = 0 } },
		counter({})
	)
	T.eq(far.side, "behind")
end)

T.test("tp aim: a covered landing moves one tower in, one enemy hero does not (#328)", function()
	local R = rules()
	local front = { x = 5600, y = -6200 }
	-- 2 Dire heroes behind our T1 (where the landing is): the T2.
	local behindT1 = { { 4300, -6200 }, { 4100, -6150 } }
	local pick, tried = R.DefendAim(BOT_TOWERS, FOUNTAIN, front, {}, counter(behindT1))
	T.eq(pick.tier, 2, "the T2")
	T.eq(tried, "t1:2/0,t2:0/0")
	-- 2 heroes there and 2 allies: covered, the T1.
	pick = R.DefendAim(BOT_TOWERS, FOUNTAIN, front, {}, counter(behindT1, { { 4200, -6100 }, { 4250, -6000 } }))
	T.eq(pick.tier, 1)
	T.eq(pick.why, "covered")
	-- A single enemy hero: the bot and the tower take him on.
	pick = R.DefendAim(BOT_TOWERS, FOUNTAIN, front, {}, counter({ { 4300, -6200 } }))
	T.eq(pick.tier, 1)
	T.eq(pick.why, "one")
	-- Every landing covered: the innermost tried, the lone-into hold still counts it.
	local everywhere =
		{ { 4300, -6200 }, { 4100, -6150 }, { -900, -6100 }, { -1000, -6100 }, { -4600, -6200 }, { -4500, -6150 } }
	pick, tried = R.DefendAim(BOT_TOWERS, FOUNTAIN, front, {}, counter(everywhere))
	T.eq(pick.tier, 3)
	T.eq(pick.why, "deepest")
	T.eq(tried, "t1:2/0,t2:2/0,t3:2/0")
	-- The wave at the T2 (the T1 still stands on the far side): the T2 is the defended tower.
	pick = R.DefendAim(BOT_TOWERS, FOUNTAIN, { x = 300, y = -6100 }, {}, counter({}))
	T.eq(pick.tier, 2, "nearest the wave")
	T.eq(R.DefendAim({}, FOUNTAIN, front, {}, counter({})), nil, "no tower")
end)

-- #328 (game 132 fix): a lane with no T1-T3 left. Radiant base, approximate: the T4 at (-5392,-5192) is backed out of
-- game 132's "tower=t4 land=-5904,-5669" lines (700 toward the fountain); the other T4, the Ancient and the mid
-- barracks are placed by hand between the mid T3 (-4640,-4145, from its land= line) and the T4s.
local BASE_T4S = { { x = -5392, y = -5192 }, { x = -5700, y = -4870 } }
local BASE_ANCIENT = { x = -5900, y = -5450 }
local MID_RAX = { { x = -4900, y = -4350 }, { x = -4450, y = -4650 } }
local function dist(ax, ay, b)
	return math.sqrt((ax - b.x) ^ 2 + (ay - b.y) ^ 2)
end

T.test("tp aim: a lane without T1-T3 lands behind its standing barracks, not a T4 (#328, game 132 t=2949)", function()
	local R = rules()
	-- Game 132 t=2949: Shadow Demon's mid defend TP went behind a T4 while the mid range barracks stood until t=3297.
	local front = { x = -4500, y = -4000 }
	local list, base = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, front, {})
	T.eq(base, "rax-up")
	T.eq(list[1].label, "rax")
	T.eq(list[1].tier, 3, "a T3-depth pick: the base count radius")
	T.eq(#list, 3, "the T4s stay as the covered fallback")
	local pick, tried = R.DefendAim(list, FOUNTAIN, front, {}, counter({}))
	T.eq(pick.label, "rax", tried)
	T.eq(tried, "rax:0/0")
	-- The deeper barracks (nearest our fountain), with a landing nearer it than any T4 or the Ancient.
	T.eq(pick.x, -4900)
	local toRax = dist(pick.landX, pick.landY, pick)
	T.ok(toRax <= 700 and toRax >= R.RAX_BACK_MIN - 1, "within the TP reach of the barracks: " .. toRax)
	for _, building in ipairs({ BASE_T4S[1], BASE_T4S[2], BASE_ANCIENT }) do
		T.ok(
			dist(pick.landX, pick.landY, building) > toRax,
			"nearer the barracks than " .. building.x .. "," .. building.y
		)
	end
	T.ok(dist(pick.landX, pick.landY, FOUNTAIN) < dist(pick.x, pick.y, FOUNTAIN), "on our side of the barracks")
	-- Enemy heroes at the barracks: the landing is on the side away from them, and still nearer the barracks than any
	-- T4 or the Ancient (the distance holds in every direction).
	local heroes = { { x = -4500, y = -4100 }, { x = -4600, y = -4000 } }
	list = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, front, heroes)
	pick = R.DefendAim(list, FOUNTAIN, front, heroes, counter({}))
	T.eq(pick.label, "rax")
	T.eq(pick.side, "away")
	toRax = dist(pick.landX, pick.landY, pick)
	for _, building in ipairs({ BASE_T4S[1], BASE_T4S[2], BASE_ANCIENT }) do
		T.ok(dist(pick.landX, pick.landY, building) > toRax, "away: nearer the barracks than " .. building.x)
	end
	-- The wave at the other barracks: still the barracks, a T4 is never the start while one stands.
	pick = R.DefendAim(list, FOUNTAIN, MID_RAX[2], {}, counter({}))
	T.eq(pick.label, "rax")
	-- No enemy front read: the barracks first.
	pick = R.DefendAim(list, FOUNTAIN, nil, {}, counter({}))
	T.eq(pick.label, "rax")
end)

T.test(
	"tp aim: the T4s once the lane's barracks are gone, the threat is at the T4s, or the barracks are covered",
	function()
		local R = rules()
		-- Barracks gone (game 132: bottom barracks fell at t=4131): the T4s.
		local list, base = R.BaseTargets({}, BASE_T4S, FOUNTAIN, BASE_ANCIENT, { x = -4500, y = -4000 }, {})
		T.eq(base, "rax-gone")
		T.eq(list[1].label, "t4")
		T.eq(R.DefendAim(list, FOUNTAIN, nil, {}, counter({})).label, "t4")
		-- The wave already at a T4: the T4s.
		list, base = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, { x = -5450, y = -5100 }, {})
		T.eq(base, "threat-at-t4")
		T.eq(#list, 2)
		-- The wave at the barracks but two enemy heroes at the T4 / Ancient: the T4s; one hero there is not enough.
		local front = { x = -4600, y = -4300 }
		local atBase = { { x = -5350, y = -5150 }, { x = -5800, y = -5400 } }
		list, base = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, front, atBase)
		T.eq(base, "threat-at-t4")
		list, base = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, front, { atBase[1] })
		T.eq(base, "rax-up")
		-- Two enemy heroes on the barracks landing: the T4 behind it takes the TP (the wrapper logs base=rax-covered).
		local raxPick = R.DefendAim(list, FOUNTAIN, front, {}, counter({}))
		local covered = { { raxPick.landX, raxPick.landY }, { raxPick.landX + 50, raxPick.landY } }
		local pick, tried = R.DefendAim(list, FOUNTAIN, front, {}, counter(covered))
		T.eq(pick.label, "t4", tried)
		T.ok(string.find(tried, "rax:2/0,t4:", 1, true) == 1, tried)
		-- Both T4s dead and the threat at the Ancient: the barracks still (no T4 list to fall to).
		list, base = R.BaseTargets(MID_RAX, {}, FOUNTAIN, BASE_ANCIENT, { x = -5850, y = -5400 }, {})
		T.eq(base, "rax-up")
		T.eq(#list, 1)
		-- Nothing standing: no aim (the click stays).
		list = R.BaseTargets({}, {}, FOUNTAIN, BASE_ANCIENT, nil, {})
		T.eq(#list, 0)
		T.eq(R.DefendAim(list, FOUNTAIN, nil, {}, counter({})), nil)
	end
)

T.test("tp aim: a barracks landing counts enemy heroes within 2400 (#328, maintainer decision 2026-12-13)", function()
	local R = rules()
	T.eq(R.RAX_AIM_RADIUS, 2400)
	local front = { x = -4600, y = -4300 }
	local list = R.BaseTargets(MID_RAX, BASE_T4S, FOUNTAIN, BASE_ANCIENT, front, {})
	local clear = R.DefendAim(list, FOUNTAIN, front, {}, counter({}))
	T.eq(clear.label, "rax")
	local lx, ly = clear.landX, clear.landY
	local function ring(dist, n)
		local pts = {}
		for i = 1, n do
			local a = (i - 1) * 2 * math.pi / n
			pts[i] = { lx + dist * math.cos(a), ly + dist * math.sin(a) }
		end
		return pts
	end
	local pick, tried = R.DefendAim(list, FOUNTAIN, front, {}, counter(ring(1800, 3)))
	T.eq(pick.label, "t4", tried)
	T.ok(string.find(tried, "rax:3/0", 1, true) ~= nil, tried)
	pick, tried = R.DefendAim(list, FOUNTAIN, front, {}, counter(ring(2600, 3)))
	T.eq(pick.label, "rax", tried)
	T.eq(tried, "rax:0/0")
end)

T.test("tp aim: the TP wrapper aims every defend TP and logs it at the cast (#328)", function()
	local R = rules()
	T.eq(R.LAST_SEEN_AGE, 10, "heroes last seen within 10s count")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(src, "local landing, aimPick = Usage.DefendTpAim(defendLane, target)", 1, true) ~= nil,
		"defend TPs aimed"
	)
	T.ok(
		string.find(src, "tp-aim why=defend side=%s tower=%s lane=%s base=%s", 1, true) ~= nil,
		"tp-aim why=defend logged"
	)
	T.ok(
		string.find(src, "TpHoldRules.BaseTargets(rax, t4s, fountain, ancient, front, enemies)", 1, true) ~= nil,
		"barracks first"
	)
	T.ok(string.find(src, "tp-land why=defend tower=%s lane=%s", 1, true) ~= nil, "the landing is logged")
	T.ok(string.find(src, "Usage.LogDefendTpAim()", 1, true) ~= nil, "printed at the cast")
	-- Backup-ally and team-fight TPs are not defend TPs: their click stays.
	T.eq(R.DefendLane("支援队友:lina"), nil)
	T.eq(R.DefendLane("支援团战:3000"), nil)
end)

-- Usage.DefendTpAim under the stub (#328): the bot lane front is (0,-3000) there, our bottom T1 (1000,-3000) and
-- T2 (-3000,-3000), our fountain (-7000,-6500).
T.test("tp aim: Usage.DefendTpAim lands behind the T1, or the T2 when Dire heroes stand at the T1 landing", function()
	T.stub.reset({ hero = "npc_dota_hero_lich", time = 900 })
	local Usage = dofile("bots/ability_item_usage_generic.lua")
	local bot = GetBot()
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = TEAM_RADIANT,
		loc = Vector(1000, -3000, 0),
		maxHp = 1800,
		hero = false,
	})
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_2] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_bot",
		team = TEAM_RADIANT,
		loc = Vector(-3000, -3000, 0),
		maxHp = 2500,
		hero = false,
	})
	for i, unit in ipairs(T.stub.teams[TEAM_RADIANT]) do
		unit._loc = Vector(-6500 + 50 * i, 5000, 0)
	end
	for i, unit in ipairs(T.stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 5000 + 100 * i, 0)
	end
	local landing, pick = Usage.DefendTpAim("bot", Vector(0, -3000, 0))
	T.ok(landing ~= nil, "a landing")
	T.eq(pick.tier, 1, "the T1, nearest the wave")
	T.eq(pick.side, "behind", "no Dire hero near: toward the fountain")
	T.ok(landing.x < 1000 and landing.y < -3000, "between the T1 and our fountain: " .. landing.x .. "," .. landing.y)
	T.ok(
		string.find(bot._defendTpAimLine, "tp-aim why=defend side=behind tower=t1", 1, true) ~= nil,
		bot._defendTpAimLine
	)
	-- Three Dire heroes on the wave's side of the T1: the landing goes the other way, and with them within 1200 of it
	-- the T2 takes the TP.
	for i = 1, 3 do
		T.stub.teams[TEAM_DIRE][i]._loc = Vector(1300 + 50 * i, -3000, 0)
	end
	landing, pick = Usage.DefendTpAim("bot", Vector(0, -3000, 0))
	T.eq(pick.tier, 2, "the T2: " .. bot._defendTpAimLine)
	T.ok(landing.x < -3000, "behind the T2")
	Usage.LogDefendTpAim()
	T.eq(bot._defendTpAimLine, nil, "printed once")
	-- No lane tower: the click stays.
	T.eq(Usage.DefendTpAim("top", Vector(0, 3000, 0)), nil, "no top tower in the stub")
end)

T.test("tp skip: a retreat TP the bot does not live through (#328, game 102 6:06 Spirit Breaker)", function()
	local R = rules()
	-- Spirit Breaker: 0.79 at t=362.9, 0.39 at t=366 (HP share; a 1000-HP pool): 129 HP/s, 3.0s to live.
	local dies, ttd = R.RetreatTpDies(390, (790 - 390) / 3.1, R.TP_CHANNEL)
	T.eq(dies, true, "dies before the 3s channel and its 0.5s margin ends: " .. ttd)
	-- The same HP losing half as fast lives 6s: the TP goes.
	dies = R.RetreatTpDies(390, 65, R.TP_CHANNEL)
	T.eq(dies, false, "6s to live")
	-- A shorter channel (2s): 3s to live is enough.
	T.eq((R.RetreatTpDies(390, 130, 2.0)), false, "2s channel")
	-- Not measured, or healing: the TP goes.
	T.eq((R.RetreatTpDies(140, nil, R.TP_CHANNEL)), false, "no rate")
	local _, ttdHeal = R.RetreatTpDies(140, 0, R.TP_CHANNEL)
	T.eq(ttdHeal, math.huge, "not losing HP")
	T.eq(R.RETREAT_REASONS["撤退:2"], true)
	T.eq(R.RETREAT_REASONS["撤退:3"], true)
	-- Games 114-115 (#317): the no-enemy fountain TP is checked too (game 115 t=2301 Pudge died in its channel).
	T.eq(R.RETREAT_REASONS["撤退:1"], true, "no enemy near: checked since games 114-115")
	T.eq(R.RETREAT_REASONS["支援团战"], nil, "not a retreat")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "tp-skip why=%s reason=%s ttd=%.1f", 1, true) ~= nil, "logged")
	T.ok(string.find(src, 'local skipWhy = "dies"', 1, true) ~= nil, "why=dies by default")
	T.ok(string.find(src, "TpHoldRules.RetreatTpDies(hpNow, rate, channel)", 1, true) ~= nil, "the wrapper asks")
	-- A rooted bot never gets to the retreat TP: the gates close the TP rule.
	T.ok(string.find(src, "or bot:IsRooted()", 1, true) ~= nil, "TpGatesClosed checks the root")
end)

T.test("tp hold: a retreat TP into a burst from 2+ heroes waits (#328, game 103 fix, 5:36 Huskar)", function()
	local R = rules()
	-- Huskar at hp 0.27 (about 270 of 1000), Sniper and Dark Willow hitting: their estimate over 3.5s beats his regen.
	local dies, ttd = R.RetreatTpBurstDies(0.27, 270, 2, 600, 3.5, 8)
	T.eq(dies, true, "dies inside the channel: " .. ttd)
	-- The same burst from one hero (game 184 fix, 6:08 Sniper): the burst rule applies too.
	T.eq(R.BURST_HITTERS, 1)
	T.eq((R.RetreatTpBurstDies(0.27, 270, 1, 600, 3.5, 8)), true, "one hero hitting")
	T.eq((R.RetreatTpBurstDies(0.27, 270, 0, 600, 3.5, 8)), false, "nobody hitting")
	-- Game 104 fix (#328 item 14, 9:51): Huskar at hp 0.35 (about 350 of 1000) into the same burst waits too.
	T.eq(R.BURST_HP, 0.6)
	T.eq((R.RetreatTpBurstDies(0.35, 350, 2, 600, 3.5, 8)), true, "hp 0.35 dies inside the channel")
	-- At 0.6 or more: not this rule.
	T.eq((R.RetreatTpBurstDies(0.60, 600, 2, 1200, 3.5, 8)), false, "hp 0.60")
	-- A small burst the regen outpaces: the TP goes.
	local small, smallTtd = R.RetreatTpBurstDies(0.27, 270, 2, 20, 3.5, 8)
	T.eq(small, false, "regen beats the burst")
	T.eq(smallTtd, math.huge)
	-- Enough HP for the channel and the margin: the TP goes.
	T.eq((R.RetreatTpBurstDies(0.27, 270, 2, 210, 3.5, 0)), false, "4.5s to live")
	T.eq((R.RetreatTpBurstDies(0.27, 270, 2, 600, 0, 0)), false, "no window")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(src, "TpHoldRules.RetreatTpBurstDies(Fu.GetHP(bot), hpNow, hitting, burst, window, regen)", 1, true)
			~= nil,
		"the wrapper asks"
	)
	T.ok(string.find(src, 'dies, ttd, skipWhy = true, burstTtd, "burst"', 1, true) ~= nil, "why=burst")
end)

T.test("tp hold: a defend TP behind a T3 or T4 counts within 3000 (#328, game 103 fix, 34:49)", function()
	local R = rules()
	T.eq(R.BASE_COUNT_RADIUS, 3000)
	T.ok(R.BASE_COUNT_RADIUS > 1800, "wider than the lone-into count")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "if defendLane ~= nil and (aimTier or 0) >= 3 then", 1, true) ~= nil, "T3 / T4 landings")
	T.ok(string.find(src, 'Usage.TpTimed("tp:hold", TpHoldReason, target, countRadius)', 1, true) ~= nil, "passed on")
	T.ok(string.find(src, '"base-lone-into-"', 1, true) ~= nil, "its own why")
end)

T.test(
	"tp hold: a defend TP below 0.75 HP waits while 3+ enemy heroes are at the tower (#328, game 102 t=1189)",
	function()
		local R = rules()
		T.eq(R.DefendLowHp(0.59, 3, 0), true, "Huskar at 0.59, 3 Dire at the T3, none of ours: hold")
		T.eq(R.DefendLowHp(0.80, 3, 0), false, "0.80: go")
		T.eq(R.DefendLowHp(0.59, 2, 0), false, "two enemy heroes: go")
		T.eq(R.DefendLowHp(0.59, 3, 3), false, "three of ours there: go")
		T.eq(R.DefendLowHp(0.59, 4, 2), true, "3 against 4 with him: hold")
		-- Game 252 t=935: Primal Beast at 0.70, 4 of ours at the bottom T2 against 5, walked there for 20 s instead.
		T.eq(R.DefendLowHp(0.70, 5, 4), false, "5 against 5 with him: go")
		T.eq(R.DefendLowHp(0.70, 5, 3), true, "4 against 5 with him: hold")
		local src = T.read("bots/ability_item_usage_generic.lua")
		T.ok(string.find(src, "tp-hold why=low-hp-defend lane=%s tower=%s", 1, true) ~= nil, "logged")
		-- The group-up point no longer skips the lone-into count until 2 of ours stand there.
		T.eq(R.GROUP_UP_ALLIES, 2)
		T.ok(string.find(src, "alliesAtPoint >= TpHoldRules.GROUP_UP_ALLIES", 1, true) ~= nil, "group-up counts")
	end
)

T.test("tp hold: a team-fight TP counts the fight before and during the channel (#328, game 105 29:33)", function()
	local R = rules()
	T.eq(R.FightTpSkip(2, 5), true, "Spirit Breaker 29:33: 2 of ours against 5, no TP")
	T.eq(R.FightTpSkip(2, 2), false, "an even fight: TP")
	T.eq(R.FightTpSkip(3, 2), false, "we outnumber them: TP")
	T.eq(R.FightTpSkip(1, 2), true, "1 against 2: no TP")
	T.eq(R.FightTpCancel(1, 5), true, "TA dead during the channel: 1 of ours against 5, cancel")
	T.eq(R.FightTpCancel(0, 3), true, "none of ours left: cancel")
	T.eq(R.FightTpCancel(0, 0), false, "no one there at all: not a lost fight")
	T.eq(R.FightTpCancel(2, 3), false, "one down: keep the TP")
	T.eq(R.FightTpCancel(2, 4), true, "two down: cancel")
	T.eq(R.FightTpCancel(3, 3), false, "even: keep")
	T.ok(R.FIGHT_TP_WATCH > R.TP_CHANNEL, "the watch covers the whole channel")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "tp-skip why=fight-lost", 1, true) ~= nil, "the skip is logged")
	T.ok(string.find(src, "tp-cancel why=fight-lost", 1, true) ~= nil, "the cancel is logged")
	T.ok(
		string.find(src, "tp-cancel-result stopped=%s after=%.1f fightDist=%d", 1, true) ~= nil,
		"the cancel's effect is logged"
	)
	T.ok(string.find(src, "pcall(Usage.WatchFightTp)", 1, true) ~= nil, "the watcher runs every item think")
end)

T.test("tp skip: the no-enemy fountain TP waits under Roshan or a tower (#317, games 114-115)", function()
	local R = rules()
	-- Game 115 t=2300-2302: Pudge stepped out at hp=500 with roshDmg3s=588 (196 HP/s), TP'd at t=2301 with Roshan
	-- next to him (dist 98 on the Roshan line) and died in the channel. The measured loss alone already says dies.
	local dies = R.RetreatTpDies(500, 588 / 3, R.TP_CHANNEL)
	T.eq(dies, true, "2.6s to live")
	-- Roshan on him: held even before a loss rate is measured.
	T.eq(R.FountainTpHit("撤退:1", 98, true, false, false), "roshan", "Roshan's target")
	T.eq(R.FountainTpHit("撤退:1", 98, false, true, false), "roshan", "next to Roshan and losing HP")
	T.eq(R.FountainTpHit("撤退:1", 98, false, false, false), nil, "next to Roshan, not hit: the TP goes")
	T.eq(R.FountainTpHit("撤退:1", 900, true, true, false), nil, "Roshan farther than ROSHAN_NEAR")
	T.eq(R.FountainTpHit("撤退:1", nil, false, true, false), nil, "no Roshan seen")
	T.eq(R.FountainTpHit("撤退:1", nil, false, false, true), "tower", "an enemy tower hit him")
	-- 撤退:2/3 keep their own checks (enemy heroes near).
	T.eq(R.FountainTpHit("撤退:2", 98, true, true, true), nil, "not the no-enemy TP")
	-- Game 114 t=1913 Oracle (hp 0.14, about 250 HP, losing about 27 HP/s, no hero in sight, no Roshan, no tower):
	-- the TP still goes (she died at t=1914 to heroes chasing in the fog; not held, see PR #328).
	T.eq((R.RetreatTpDies(250, 27, R.TP_CHANNEL)), false, "9s to live")
	T.eq(R.FountainTpHit("撤退:1", nil, false, true, false), nil, "nothing on her")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "TpHoldRules.FountainTpHit(", 1, true) ~= nil, "the wrapper asks")
	T.ok(string.find(src, "bot:GetNearbyNeutralCreeps(TpHoldRules.ROSHAN_NEAR)", 1, true) ~= nil, "Roshan near")
	T.ok(string.find(src, " roshanDist=%.0f roshanOnBot=%s", 1, true) ~= nil, "logged on tp-skip")
end)

T.test("tp hold: a dies skip holds 3s; a laning TP from one hero walks to the tower (game 184 fix)", function()
	local R = rules()
	-- 6:08 tp-skip why=dies, 6:09 the TP went out: held until 6:11.
	T.eq(R.DIES_HOLD, 3)
	T.eq(R.DiesHeld(369, 368 + R.DIES_HOLD), true, "one second later: still held")
	T.eq(R.DiesHeld(371.5, 368 + R.DIES_HOLD), false, "after 3s")
	T.eq(R.DiesHeld(369, nil), false, "no skip yet")
	-- 3:07 Sniper: hp 0.34, one enemy Sniper, our mid T1 near: walks.
	T.eq(R.WalkTower({ time = 187, enemies = 1, hp = 0.34, towerDist = 900 }), true, "walks to the tower")
	T.eq(R.WalkTower({ time = 187, enemies = 2, hp = 0.34, towerDist = 900 }), false, "two heroes: TP")
	T.eq(R.WalkTower({ time = 187, enemies = 0, hp = 0.34, towerDist = 900 }), false, "nobody near: not this rule")
	T.eq(R.WalkTower({ time = 187, enemies = 1, hp = 0.2, towerDist = 900 }), false, "too low to walk")
	T.eq(R.WalkTower({ time = 187, enemies = 1, hp = 0.34, towerDist = 3000 }), false, "tower too far")
	T.eq(R.WalkTower({ time = 187, enemies = 1, hp = 0.34, towerDist = nil }), false, "no tower")
	T.eq(R.WalkTower({ time = 650, enemies = 1, hp = 0.34, towerDist = 900 }), false, "after 10:00")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "TpHoldRules.DiesHeld(now, bot._tpDiesHoldUntil)", 1, true) ~= nil, "the wrapper holds")
	T.ok(string.find(src, 'skipWhy = true, "walk-tower"', 1, true) ~= nil, "the wrapper walks")
end)

T.test("tp hold: a Roshan skip holds like a dies skip; tower, reach and walk-tower do not (game 308 fix)", function()
	local R = rules()
	-- Game 308 t=2164 Techies: tp-skip why=roshan, the TP went out in the same second, dead in the channel at t=2166.
	T.eq(R.SkipHolds("roshan"), true, "Roshan hits every 2.0s: the loss rate reads 0 between hits")
	T.eq(R.SkipHolds("dies"), true, "game 184")
	T.eq(R.SkipHolds("burst"), true, "game 184")
	T.eq(R.SkipHolds("tower"), false, "WasRecentlyDamagedByTower(1.5) already spans a tower attack")
	T.eq(R.SkipHolds("reach"), false, "the chaser's distance is read again")
	T.eq(R.SkipHolds("walk-tower"), false, "walks to the tower, not held")
	T.eq(R.SkipHolds("dies-hold"), false, "the hold itself does not renew")
	T.eq(R.SkipHolds(nil), false)
	-- Held 3s after the Roshan skip: the same-second TP of t=2164 waits until t=2167.
	T.eq(R.DiesHeld(2164.5, 2164 + R.DIES_HOLD), true, "the next think is held")
	T.eq(R.DiesHeld(2167.1, 2164 + R.DIES_HOLD), false, "3s later it goes")
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "if TpHoldRules.SkipHolds(skipWhy) then", 1, true) ~= nil, "the wrapper holds by the rule")
	T.ok(string.find(src, 'burstLine = " from=" .. tostring(bot._tpDiesHoldWhy', 1, true) ~= nil, "from= logged")
	T.ok(string.find(src, "tp-after-skip last=%s ago=%.1f", 1, true) ~= nil, "the let-through diagnostic")
end)

T.test(
	"retreat TP: a chaser who reaches her in the channel means walk, root then TP, or keep walking (game 185)",
	function()
		local R = rules()
		-- Game 185 6:13: Mars 600-900 from Crystal Maiden at 310 speed, attack range 250 (the maintainer's numbers), CM at 3%.
		local mars =
			{ name = "mars", dist = 700, speed = 310, range = 250, hit = 60, held = 0, unseen = 0, canDisable = true }
		local plan = R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars } })
		T.ok(plan ~= nil, "Mars reaches her in the channel: no TP")
		T.near(
			plan.reach,
			(700 - 250 - 100) / 310,
			0.01,
			"reach = gap / his speed; her speed does not count in the channel"
		)
		T.eq(
			plan.plan,
			"walk-caught",
			"he is faster, nothing ready: she keeps walking and keeps the scroll (maintainer)"
		)
		T.near(plan.catch, (700 - 350) / 30, 0.01, "caught walking after gap / (his speed - hers)")
		-- He is faster and close, Frostbite ready (Valve datafeed: 600 range, 0.3 cast point, 1.5/2/2.5/3 s).
		local frostbite = { name = "crystal_maiden_frostbite", duration = 2, range = 600, castPoint = 0.3 }
		mars.dist = 600
		plan =
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars }, disable = frostbite })
		T.eq(
			plan.plan,
			"walk-caught",
			"a 2 s root: 0.81 + 2 - 0.3 is under the 3.3 s channel, so it does not save the TP"
		)
		frostbite.duration = 3
		plan =
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars }, disable = frostbite })
		T.eq(plan.plan, "disable-tp", "a 3 s root covers the channel: Frostbite, then TP")
		mars.canDisable = false
		plan =
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars }, disable = frostbite })
		T.eq(plan.plan, "walk-caught", "magic immune: no root")
		mars.canDisable = true
		mars.held = 2.7
		T.eq(
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars } }),
			nil,
			"rooted: TP now"
		)
		mars.held = 0
		-- She is faster: walking keeps the gap.
		plan = R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 330, chasers = { mars } })
		T.eq(plan.plan, "walk")
		T.eq(plan.walk, "keep")
		-- He is faster but our tower is closer than his catch: walk.
		plan = R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, safeIn = 2, chasers = { mars } })
		T.eq(plan.plan, "walk")
		-- A chaser 2000 away: TP.
		mars.dist = 2000
		T.eq(
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { mars } }),
			nil,
			"2000 away: TP"
		)
		-- Healthy: one attack does not kill her, so a reachable hero does not stop the TP.
		mars.dist = 700
		T.eq(R.ReachPlan({ chan = 3, hpShare = 0.6, hp = 500, mySpeed = 280, chasers = { mars } }), nil, "60% HP: TP")
		-- Fogged: counts 1 s after seen; not 2.5 s after and farther than 3 s of his speed; never 4 s after.
		local lion = { name = "lion", dist = 800, speed = 300, range = 600, hit = 50, unseen = 1 }
		T.ok(
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { lion } }) ~= nil,
			"seen 1 s ago"
		)
		lion.dist, lion.unseen = 1000, 2.5
		T.eq(
			R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { lion } }),
			nil,
			"lost in the fog"
		)
		lion.dist, lion.unseen = 600, 4
		T.eq(R.ReachPlan({ chan = 3, hpShare = 0.03, hp = 20, mySpeed = 280, chasers = { lion } }), nil, "seen 4 s ago")
		local src = T.read("bots/ability_item_usage_generic.lua")
		T.ok(string.find(src, 'dies, skipWhy = true, "reach"', 1, true) ~= nil, "the wrapper skips why=reach")
		T.ok(string.find(src, "pcall(Usage.WatchRetreatTp)", 1, true) ~= nil, "the channel is watched")
		T.ok(string.find(src, 'skipWhy == "dies" or skipWhy == "burst" then', 1, true) ~= nil, "reach is not held 3 s")
	end
)
