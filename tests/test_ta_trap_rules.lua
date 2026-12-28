-- bots/lib/systems/ta_trap_rules.lua: Templar Assassin's Psionic Traps as lane mines, one spare, sprung when charged
-- (#390, maintainer in live game 122). Datafeed hero_id=46: max_traps 5/8/11, trap_radius 400, full charge 3.5 s.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/ta_trap_rules")
end

T.test("ta traps: max traps from the ability, else 5/8/11 by level", function()
	local R = rules()
	T.eq(R.MaxTraps(2, 8), 8, "the ability's value wins")
	T.eq(R.MaxTraps(1, 0), 5, "level 1 fallback")
	T.eq(R.MaxTraps(3, nil), 11, "level 3 fallback")
	T.eq(R.MaxTraps(0, 0), 0, "not learned")
end)

T.test("ta traps: lane and vision traps keep two spare", function()
	local R = rules()
	T.eq(R.CanPlace(2, 5), true, "2 live of 5: a third leaves two spare")
	T.eq(R.CanPlace(3, 5), false, "3 live of 5: the fourth is a reserve")
	T.eq(R.CanPlace(0, 0), false, "no trap learned")
	T.eq(R.CanPlace(5, 8), true)
	T.eq(R.CanPlace(6, 8), false)
	T.eq(R.CanPlace(8, 11), true)
	T.eq(R.CanPlace(9, 11), false)
end)

T.test("ta traps: lane and vision traps spread 900 apart, a chase trap only needs an uncovered spot", function()
	local R = rules()
	local live = { { x = 0, y = 0 } }
	local ok, nearest = R.SpotOk("vision", { x = 800, y = 0 }, live)
	T.eq(ok, false, "800 from a live trap: too close for a vision trap")
	T.eq(nearest, 800)
	T.eq((R.SpotOk("mine", { x = 900, y = 0 }, live)), true, "900 is enough")
	T.eq((R.SpotOk("vision", { x = 100, y = 0 }, {})), true, "no live trap")
	T.eq((R.SpotOk("fight", { x = 500, y = 0 }, live)), true, "a chase trap 500 away: not covered by the live one")
	T.eq((R.SpotOk("fight", { x = 300, y = 0 }, live)), false, "a chase trap inside the live trap's 400 circle")
	T.eq(R.NearestTrap({ x = 0, y = 0 }, {}), math.huge)
end)

T.test("ta traps: the mine spot is past the front, out of the enemy tower's reach", function()
	local R = rules()
	local spot = R.MineSpot({ x = 0, y = 0 }, { x = 3000, y = 0 })
	T.near(spot.x, 600, 1e-9, "AHEAD past the front")
	T.near(spot.y, 0, 1e-9)
	spot = R.MineSpot({ x = 0, y = 0 }, { x = 1200, y = 0 })
	T.near(spot.x, 250, 1e-9, "only up to 700 + 250 from the tower")
	local none, why = R.MineSpot({ x = 0, y = 0 }, { x = 900, y = 0 })
	T.eq(none, nil, "the front stands in the tower's reach")
	T.eq(why, "tower")
	none, why = R.MineSpot({ x = 0, y = 0 }, nil)
	T.eq(none, nil)
	T.eq(why, "no-tower", "no enemy tower left on the lane")
end)

local function lanes()
	return {
		{
			lane = 1,
			front = { x = -4000, y = 3000 },
			tower = { x = -4000, y = 6000 },
			path = { { x = -4000, y = 0 }, { x = -4000, y = 8000 } },
		},
		{
			lane = 2,
			front = { x = 0, y = 0 },
			tower = { x = 3000, y = 0 },
			path = { { x = -6000, y = 0 }, { x = 6000, y = 0 } },
		},
		{
			lane = 3,
			front = { x = 4000, y = -3000 },
			tower = { x = 7000, y = -3000 },
			path = { { x = 0, y = -3000 }, { x = 8000, y = -3000 } },
		},
	}
end

T.test("ta traps: a mine goes on the nearest lane in cast range", function()
	local R = rules()
	local r = R.ChooseMine({
		ta = { x = -200, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = {},
		live = 0,
		maxTraps = 5,
	})
	T.eq(r.act, "place")
	T.eq(r.lane, 2, "mid: 854 away; top and bottom are out of range")
	T.near(r.spot.x, 600, 1e-9)
	T.near(r.spot.y, 300, 1e-9, "300 beside the creep path (a tie on mid: the first side)")
	T.near(r.creepDist, 300, 1e-9)
	r = R.ChooseMine({
		ta = { x = -2000, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = {},
		live = 0,
		maxTraps = 5,
	})
	T.eq(r.act, nil, "no spot in cast range")
	T.eq(r.why, "none")
end)

T.test("ta traps: a lane with a mine near its front is covered; others keep 900 apart", function()
	local R = rules()
	local covered = { { x = 700, y = 0, kind = "mine", lane = 2, key = "a" } }
	local r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = covered,
		live = 1,
		maxTraps = 5,
	})
	T.eq(r.why, "none", "mid already mined within 1500 of its front")
	local vision = { { x = 900, y = 300, kind = "vision", key = "b" } }
	r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = vision,
		live = 1,
		maxTraps = 5,
	})
	T.eq(r.why, "none", "a vision trap within 900 of both spots")
	local passable = function(spot)
		return spot.x < 0
	end
	r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = {},
		live = 0,
		maxTraps = 5,
		passable = passable,
	})
	T.eq(r.why, "none", "the spot is not passable")
end)

-- Live game 121 (11:35-12:06): Templar's lane mines went down on the top lane's creep path (-6298,3139 and -6312,2806,
-- creep path x = -6300) and were sprung on creeps at age 0.6 and 1.6 ("why=dying enemy=-"). The top lane here: the
-- Radiant side runs along x = -6300, bends at the top-left corner, then runs along y = 6300.
local function topLane(front)
	return {
		lane = 1,
		front = front or { x = -6300, y = 2539 },
		tower = { x = -6300, y = 6000 },
		path = {
			{ x = -6300, y = -3000 },
			{ x = -6300, y = 5500 },
			{ x = -5500, y = 6300 },
			{ x = 6000, y = 6300 },
		},
	}
end

local function topMine(extra)
	local s =
		{ ta = { x = -6000, y = 1800 }, castRange = 1600, lanes = { topLane() }, traps = {}, live = 0, maxTraps = 5 }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("ta traps: game 121 - the lane mine goes 300 beside the creep path, on the jungle side", function()
	local R = rules()
	local base = R.MineSpot({ x = -6300, y = 2539 }, { x = -6300, y = 6000 })
	T.near(base.x, -6300, 1e-9, "the old spot: on the creep path")
	T.near(base.y, 3139, 1e-9)
	T.near((R.PathDist(base, topLane().path)), 0, 1e-9, "creepDist 0: the wave walked over it")
	local r = R.ChooseMine(topMine())
	T.eq(r.act, "place")
	T.near(r.spot.x, -6000, 1e-9, "toward the map centre (the jungle side)")
	T.near(r.spot.y, 3139, 1e-9)
	T.eq(r.side, "centre")
	T.near(r.creepDist, 300, 1e-9)
	T.ok(r.creepDist >= R.MIN_CREEP_DIST and r.creepDist < R.TRAP_RADIUS, "off the path, its radius still covers it")
	r = R.ChooseMine(topMine({
		passable = function(spot)
			return spot.x < -6100
		end,
	}))
	T.eq(r.side, "edge", "the jungle side is blocked: the map-edge side")
	T.near(r.spot.x, -6600, 1e-9)
end)

T.test("ta traps: a spot near a lane bend is refused when it comes within 250 of the path", function()
	local R = rules()
	-- A sharp corner: up x = -6300 to y = 6300, then along y = 6300. The base spot 150 below the corner.
	local path = { { x = -6300, y = -3000 }, { x = -6300, y = 6300 }, { x = 6000, y = 6300 } }
	local spots = R.OffPathSpots({ x = -6300, y = 6150 }, path)
	T.eq(spots[1].side, "centre")
	T.near(spots[1].spot.x, -6000, 1e-9)
	T.near(spots[1].creepDist, 150, 1e-9, "inside the corner: 150 from the top leg")
	T.eq(spots[2].side, "edge")
	T.near(spots[2].creepDist, 300, 1e-9, "outside the corner")
	local r = R.ChooseMine({
		ta = { x = -6000, y = 5000 },
		castRange = 1600,
		lanes = { { lane = 1, front = { x = -6300, y = 5550 }, tower = { x = -6300, y = 9000 }, path = path } },
		traps = {},
		live = 0,
		maxTraps = 5,
	})
	T.eq(r.act, "place")
	T.eq(r.side, "edge", "the jungle side is 150 from the path")
	T.near(r.creepDist, 300, 1e-9)
	T.eq(#R.OffPathSpots({ x = 0, y = 0 }, nil), 0, "no path: no spot")
end)

T.test("ta traps: game 121 - no mine where an enemy creep can see it fade in", function()
	local R = rules()
	-- The enemy wave at the front, 532 from both spots, walking south (toward our base): a ranged creep acquires 600.
	local r = R.ChooseMine(topMine({ creeps = { { x = -6300, y = 2700, vx = 0, vy = -325, acquire = 600 } } }))
	T.eq(r.act, nil)
	T.eq(r.why, "none")
	T.eq(r.skips[1].why, "creep-near")
	T.near(r.skips[1].creepDist, 300, 1e-9, "the refused spot is off the path; the creep is the reason")
	T.near(r.skips[1].creep, math.sqrt(300 * 300 + 439 * 439), 1e-6)
	-- The same wave 891 away, walking away from the spot: the mine goes down behind it.
	r = R.ChooseMine(topMine({ creeps = { { x = -6300, y = 2300, vx = 0, vy = -325, acquire = 600 } } }))
	T.eq(r.act, "place", "a wave walking away")
	-- A creep 726 away walking toward the spot.
	r = R.ChooseMine(topMine({ creeps = { { x = -6300, y = 3800, vx = 0, vy = -325, acquire = 500 } } }))
	T.eq(r.skips[1].why, "creep-coming")
	-- The next wave 1885 away walking down the lane: there in under 10 s (325 per second), passing 300 from the spot.
	r = R.ChooseMine(topMine({ creeps = { { x = -6300, y = 5000, vx = 0, vy = -325, acquire = 500 } } }))
	T.eq(r.skips[1].why, "creep-path")
	-- 3561 up the lane: more than 10 s of walking.
	r = R.ChooseMine(topMine({ creeps = { { x = -6300, y = 6700, vx = 0, vy = -325, acquire = 500 } } }))
	T.eq(r.act, "place", "the next wave is more than 10 s away")
	-- A siege creep standing 760 from the jungle-side spot (800 acquisition range) and 968 from the map-edge one.
	r = R.ChooseMine(topMine({ creeps = { { x = -6000, y = 2379, vx = 0, vy = 0, acquire = 800 } } }))
	T.eq(r.act, "place")
	T.eq(r.side, "edge", "the siege creep sees the jungle side")
end)

T.test("ta traps: game 121 - no new mine for 30 s where one was lost to creeps", function()
	local R = rules()
	local lost = { { x = -6298, y = 3139, t = 696 } }
	-- The second mine of game 121 (t=724): the front had moved back, the spot was 333 from the lost one.
	local s = topMine({ lanes = { topLane({ x = -6300, y = 2206 }) }, lost = lost, now = 724 })
	local r = R.ChooseMine(s)
	T.eq(r.act, nil)
	T.eq(r.skips[1].why, "lost")
	s.now = 727
	r = R.ChooseMine(s)
	T.eq(r.act, "place", "31 s after the loss")
	T.near(r.spot.y, 2806, 1e-9)
	T.eq(R.LostBlocked({ x = -6298, y = 4000 }, lost, 700), false, "861 away: another spot")
end)

T.test("ta traps: a full budget keeps the spare, or retires the most useless trap", function()
	local R = rules()
	local traps = {
		{ x = -3000, y = 4000, kind = "vision", key = "v1", first = 10 },
		{ x = 3000, y = 4000, kind = "vision", key = "v2", first = 20 },
		{ x = 5000, y = 5000, kind = "fight", key = "f1", first = 30 },
		{ x = -5000, y = -5000, kind = "vision", key = "v3", first = 5 },
	}
	local r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = traps,
		live = 4,
		maxTraps = 5,
	})
	-- 4 of 5: CanPlace false; PickUselessTrap frees the oldest ordinary trap (v3).
	T.eq(r.act, "retire", "past CanPlace: free a slot for the new mid mine")
	T.eq(r.key, "v3")
	traps[4] = { x = -3000, y = 0, kind = "mine", lane = 2, key = "m1", first = 5 }
	r =
		R.ChooseMine({ ta = { x = 0, y = 0 }, castRange = 1600, lanes = lanes(), traps = traps, live = 4, maxTraps = 5 })
	T.eq(r.act, "retire", "mid's mine is 3000 behind the front: stale rank")
	T.eq(r.key, "m1")
	T.eq(r.lane, 2)
	r =
		R.ChooseMine({ ta = { x = 0, y = 0 }, castRange = 1600, lanes = lanes(), traps = traps, live = 2, maxTraps = 5 })
	T.eq(r.act, "place", "room in the budget: a new mine, the stale one stays")
end)

-- Game 132, 13:21 (maintainer: "TA seems to cast trap on enemy instead of behind them where they may escape path"):
-- chase and retreat traps go on the escape path, far enough ahead that the enemy is still inside at full charge.
T.test("ta traps: game 132 - the escape lead keeps the enemy inside until the trap is charged", function()
	local R = rules()
	T.near(R.EscapeLead(300), 3.5 + 0.65 - 400 / 300, 1e-9, "300 speed: 2.82 s")
	T.eq(R.EscapeLead(120), 1.5, "slow enemy: the minimum lead")
	T.eq(R.EscapeLead(550), 3.0, "fast enemy: the maximum lead")
	T.eq(R.EscapeLead(nil), 1.5)
	local spot, ahead, lead = R.EscapeSpot(
		{ x = 0, y = 0 },
		{ x = 300, y = 0 },
		nil,
		300,
		nil,
		2000,
		{ x = -500, y = 0 }
	)
	T.near(ahead, 300 * (lead + 0.3), 1e-6, "lead plus the 0.3 cast point of its speed")
	T.near(spot.x, ahead, 1e-6, "along its movement")
	T.near(spot.y, 0, 1e-6)
	T.ok(ahead >= 400 and ahead <= 1000, "400-1000 ahead")
	local _, fastAhead = R.EscapeSpot({ x = 0, y = 0 }, { x = 1, y = 0 }, nil, 550, nil, 3000, { x = 0, y = 0 })
	T.eq(fastAhead, R.ESCAPE_AHEAD_MAX, "never more than 1000 ahead")
	local _, slowAhead = R.EscapeSpot({ x = 0, y = 0 }, { x = 1, y = 0 }, nil, 100, nil, 3000, { x = 0, y = 0 })
	T.eq(slowAhead, R.ESCAPE_AHEAD_MIN, "never less than 400 ahead")
end)

-- A runner going straight through the escape trap, Templar near: the trap appears after the 0.3 s cast point, thinks
-- every 0.3 s (at any phase) and looks 0.5 s ahead (hero_templar_assassin.lua TRAP_LOOK_AHEAD). Its first spring is
-- charged: the enemy does not walk out before 3.5 s.
T.test("ta traps: game 132 - a straight runner reaches the escape trap's spring only when it is charged", function()
	local R = rules()
	for _, speed in ipairs({ 250, 300 }) do
		local _, ahead = R.EscapeSpot({ x = 0, y = 0 }, { x = 1, y = 0 }, nil, speed, nil, 3000, { x = 0, y = 0 })
		for _, phase in ipairs({ 0, 0.1, 0.2 }) do
			local first
			for k = 0, 40 do
				local t = 0.3 + phase + k * 0.3
				local x = speed * t
				local spring, why, _, charged = R.Spring({
					age = t - 0.3,
					kind = "fight",
					enemies = { { dist = math.abs(x - ahead), distSoon = math.abs(x + speed * 0.5 - ahead) } },
					taNear = true,
				})
				if spring then
					first = { why = why, charged = charged, age = t - 0.3 }
					break
				end
			end
			T.ok(first ~= nil, "it springs at " .. speed)
			T.eq(
				first.charged,
				true,
				string.format("speed %d phase %.1f: %s at age %.2f", speed, phase, first.why, first.age)
			)
		end
	end
end)

T.test("ta traps: game 132 - the escape spot stays in cast range and on passable ground", function()
	local R = rules()
	local enemyPos, me, dir = { x = 0, y = 0 }, { x = -500, y = 0 }, { x = 1, y = 0 }
	local spot, ahead = R.EscapeSpot(enemyPos, dir, nil, 300, nil, 1000, me)
	T.ok(R.Dist(spot, me) <= 1000, "inside the 1000 cast range")
	T.ok(ahead >= R.ESCAPE_AHEAD_MIN and ahead < 740, "stepped back toward the enemy")
	local none, why = R.EscapeSpot(enemyPos, dir, nil, 300, nil, 800, me)
	T.eq(none, nil, "no spot 400 ahead in range: no escape trap, not one on the enemy")
	T.eq(why, "range")
	spot, ahead = R.EscapeSpot(enemyPos, dir, nil, 300, nil, 2000, me, function(s)
		return s.x < 600
	end)
	T.ok(spot.x < 600 and ahead >= R.ESCAPE_AHEAD_MIN, "stepped back off the blocked ground")
	none, why = R.EscapeSpot(enemyPos, dir, nil, 300, nil, 2000, me, function()
		return false
	end)
	T.eq(none, nil)
	T.eq(why, "blocked")
end)

T.test("ta traps: game 132 - a standing enemy's escape path leads home, away from our chaser", function()
	local R = rules()
	local spot = R.EscapeSpot({ x = 0, y = 0 }, nil, { x = 0, y = 3000 }, 300, 2.0, 2000, { x = 0, y = -500 })
	T.near(spot.x, 0, 1e-6, "toward home when not moving")
	T.near(spot.y, 300 * 2.3, 1e-6, "lead 2.0 + cast point 0.3 of 300 speed")
	local none, why = R.EscapeSpot({ x = 0, y = 0 }, nil, nil, 300, nil, 2000, { x = 0, y = 0 })
	T.eq(none, nil)
	T.eq(why, "no-dir")
	local behindChaser, ahead = { x = -1000, y = 0 }, { x = 2000, y = 0 }
	local home = R.EscapeHome({ x = 0, y = 0 }, { behindChaser, ahead }, { x = -500, y = 0 })
	T.eq(home, ahead, "the nearer tower lies past our chaser: it runs the other way")
	T.eq(R.EscapeHome({ x = 0, y = 0 }, { behindChaser }, { x = -500, y = 0 }), behindChaser, "only home left")
	T.eq(R.EscapeHome({ x = 0, y = 0 }, {}, nil), nil)
end)

T.test("ta traps: game 132 - on the enemy only when it cannot walk out", function()
	local R = rules()
	T.eq((R.OnTarget({ rooted = true, speed = 0 })), true)
	T.eq(select(2, R.OnTarget({ stunned = true, speed = 300 })), "stunned")
	T.eq(select(2, R.OnTarget({ speed = 240 })), "slow")
	T.eq(select(2, R.OnTarget({ speed = 320, low = true })), "low")
	T.eq((R.OnTarget({ speed = 320 })), false, "a running enemy: the escape path")
end)

-- Game 132 request (maintainer: "she can stay invisible and dont move but if the enemy has dust/sentry or vision then
-- TA can leave meld to run away when damaged"): bots/lib/systems/ta_meld_rules.lua.
local function meld()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/ta_meld_rules")
end

local function hideStart(extra)
	local s = { retreating = true, meldReady = true, enemies = { { dist = 600, chasing = true } } }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("ta meld: game 132 - hide from a chaser while retreating, not when it would be seen", function()
	local M = meld()
	local start, why, nearest = M.ShouldStart(hideStart())
	T.eq(start, true, "retreating, a chaser 600 away")
	T.eq(why, "start")
	T.eq(nearest, 600)
	T.eq(select(2, M.ShouldStart(hideStart({ retreating = false }))), "not-retreating")
	T.eq(select(2, M.ShouldStart(hideStart({ meldReady = false }))), "no-meld")
	T.eq(select(2, M.ShouldStart(hideStart({ invisible = true }))), "invisible")
	T.eq(select(2, M.ShouldStart(hideStart({ revealed = "truesight" }))), "truesight")
	T.eq(select(2, M.ShouldStart(hideStart({ revealed = "dust" }))), "dust")
	T.eq(select(2, M.ShouldStart(hideStart({ gemNear = true }))), "gem")
	T.eq(select(2, M.ShouldStart(hideStart({ towerNear = true }))), "tower", "towers carry true sight")
	T.eq(select(2, M.ShouldStart(hideStart({ enemies = { { dist = 600, chasing = false } } }))), "no-chaser")
	T.eq(select(2, M.ShouldStart(hideStart({ enemies = { { dist = 1000, chasing = true } } }))), "no-chaser")
	T.eq(select(2, M.ShouldStart(hideStart({ enemies = { { dist = 200, chasing = true } } }))), "too-close")
end)

local function hideTick(extra)
	local s = { secs = 2, melded = true, invisible = true, hp = 500, lastHp = 500, nearest = 600 }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("ta meld: game 132 - leave the hide when hit, seen, bumped into, or after the timeout", function()
	local M = meld()
	local brk, why = M.ShouldBreak(hideTick())
	T.eq(brk, false)
	T.eq(why, "hold")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 0.2, melded = false }))), "hold", "the modifier is not on yet")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 1, melded = false }))), "lost")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 0.3, heroHit = true }))), "hold", "an attack already in flight")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 1, heroHit = true }))), "damaged")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 1, hp = 480 }))), "damaged", "HP dropped 20")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 1, hp = 497 }))), "hold", "3 HP is noise")
	T.eq(select(2, M.ShouldBreak(hideTick({ revealed = "truesight" }))), "truesight")
	T.eq(select(2, M.ShouldBreak(hideTick({ revealed = "dust" }))), "dust")
	T.eq(select(2, M.ShouldBreak(hideTick({ gemNear = true }))), "gem")
	T.eq(select(2, M.ShouldBreak(hideTick({ invisible = false }))), "visible")
	T.eq(select(2, M.ShouldBreak(hideTick({ nearest = 100 }))), "near")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = M.MAX_TIME }))), "timeout")
	T.eq(select(2, M.ShouldBreak(hideTick({ nearest = math.huge }))), "clear", "the chasers turned away")
	T.eq(select(2, M.ShouldBreak(hideTick({ secs = 1, nearest = math.huge }))), "hold", "too soon to call it clear")
end)

-- Game 132 request (maintainer: "do TA hunt lone enemy? she may put trap behind the target, blink to near enemy so
-- that they are inside TA attack range then meld and hit them. spring trap when they try to escape"):
-- bots/lib/systems/ta_hunt_rules.lua.
local function hunt()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/ta_hunt_rules")
end

local function pickState(enemy, extra)
	local e = { ok = true, dist = 1500, hp = 500, burst = 600, others = 0 }
	for key, value in pairs(enemy or {}) do
		e[key] = value
	end
	local s = { hp = 0.8, attackRange = 550, blinkReady = true, meldReady = true, enemies = { e } }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("ta hunt: game 132 - the lone pick takes a lone enemy her Meld burst kills, in Blink reach", function()
	local H = hunt()
	T.eq(H.Burst(100, 150, 1.0, 3), 550, "the Meld hit plus 3 hits in 3 s")
	T.eq(H.Burst(100, 150, 0, 3), 250, "no attack speed read: the Meld hit only")
	local index, why = H.PickTarget(pickState())
	T.eq(index, 1)
	T.eq(why, "pick")
	T.eq(select(2, H.PickTarget(pickState(nil, { hp = 0.5 }))), "hp", "she needs more than half her HP")
	T.eq(select(2, H.PickTarget(pickState(nil, { meldReady = false }))), "no-meld")
	T.eq(select(2, H.PickTarget(pickState({ others = 1 }))), "not-alone")
	T.eq(select(2, H.PickTarget(pickState({ towerNear = true }))), "tower")
	T.eq(select(2, H.PickTarget(pickState({ hp = 700 }))), "tough", "it survives the burst")
	T.eq(select(2, H.PickTarget(pickState(nil, { blinkReady = false }))), "far", "1500 away without Blink")
	T.eq((H.PickTarget(pickState({ dist = 800 }, { blinkReady = false }))), 1, "walking reach: range + 300")
	T.eq(select(2, H.PickTarget(pickState({ ok = false }))), "none")
	local two = pickState()
	two.enemies[2] = { ok = true, dist = 1000, hp = 200, burst = 600, others = 0 }
	T.eq((H.PickTarget(two)), 2, "the surer kill first")
end)

T.test("ta hunt: game 132 - she lands on the far side from its escape, the trap springs as it runs", function()
	local H = hunt()
	local spot, side = H.LandingSpot({ x = 0, y = 0 }, { x = 1, y = 0 }, { x = -1000, y = 0 }, 500)
	T.eq(side, "far", "its home is +x: she lands on -x, it runs into the trap")
	T.near(spot.x, -400, 1e-6, "0.8 of her attack range from it")
	spot, side = H.LandingSpot({ x = 0, y = 0 }, { x = -1, y = 0 }, { x = -1000, y = 0 }, 500)
	T.eq(side, "near", "the far side is past the 1200 Blink range: the near side")
	T.near(spot.x, -400, 1e-6)
	T.eq(H.LandingSpot({ x = 0, y = 0 }, nil, { x = -2000, y = 0 }, 500), nil, "out of Blink reach")
	local base = { trapDist = 200, trapDistSoon = 250, taDist = 400, taDistSoon = 450, attackRange = 550 }
	T.eq((H.ShouldSpring(base)), false, "stepping back inside an uncharged trap: let it charge")
	base.charged = true
	T.eq(select(2, H.ShouldSpring(base)), "away", "charged, inside and walking away from her")
	base.charged, base.trapDistSoon = false, 450
	T.eq(select(2, H.ShouldSpring(base)), "away", "uncharged, but about to walk out of the trap")
	base.trapDistSoon = 250
	base.taDistSoon = 600
	T.eq(select(2, H.ShouldSpring(base)), "range", "about to leave her attack range")
	base.taDistSoon = 380
	T.eq((H.ShouldSpring(base)), false, "walking toward her: let it charge")
	base.trapDist = 500
	base.taDistSoon = 600
	T.eq((H.ShouldSpring(base)), false, "not inside the trap")
end)

T.test("ta hunt: game 132 - the pick ends on a kill, gives up when help comes or she is hurt", function()
	local H = hunt()
	local s = { phase = "charge", secs = 1, targetOk = true, others = 0, hp = 0.8, retreatHp = 0.3, dist = 900 }
	s.attackRange = 550
	T.eq(H.StepWhy(s), nil, "charging, all fine")
	s.others = 1
	T.eq(H.StepWhy(s), "abort-help", "a second enemy before the Blink")
	s.others, s.targetOk = 0, false
	T.eq(H.StepWhy(s), "abort-target")
	s.targetOk, s.hp = true, 0.2
	T.eq(H.StepWhy(s), "abort-hp")
	s.hp, s.targetDead = 0.8, true
	T.eq(H.StepWhy(s), "kill")
	s.targetDead, s.phase, s.dist = false, "hit", 500
	T.eq(H.StepWhy(s), nil, "hitting it")
	s.others = 2
	T.eq(H.StepWhy(s), nil, "after the Blink a second enemy does not stop the hits")
	s.dist = 1300
	T.eq(H.StepWhy(s), "escaped", "out of her range by 700+")
	s.dist, s.secs = 500, H.HIT_TIME
	T.eq(H.StepWhy(s), "escaped", "time is up")
end)

local function enemy(extra)
	local e = { dist = 200, distSoon = 250, ourDist = 900, ourDistSoon = 900, chased = false, low = false }
	for key, value in pairs(extra or {}) do
		e[key] = value
	end
	return e
end

-- Live game 7132d75, 74:30 (maintainer: "TA walk back to defend so far instead of TP or use psionic projection to
-- teleport to her trap"): assigned our top rim from 11,384 away, she walked.
T.test("ta traps: game 7132d75 74:30 - defending far from the rim, Psionic Projection to a trap by it", function()
	local R = rules()
	local function decide(over)
		local s = {
			ta = { x = 11384, y = 0 },
			points = { { x = 0, y = 0, name = "rim" } },
			traps = { { x = 0, y = 800, key = "a", kind = "anchor", enemies = 0, allies = 0 } },
			enemyNear = 0,
		}
		for key, value in pairs(over or {}) do
			s[key] = value
		end
		return R.DefendProjection(s)
	end
	local d = decide()
	T.eq(d.act, "cast", "11,384 from the rim, a trap 800 from it, no enemy within 900")
	T.eq(d.why, "defend")
	T.eq(d.trap.key, "a")
	T.near(d.dist, 11384, 1e-6)
	T.near(d.trapDist, 800, 1e-6)
	T.eq(d.point.name, "rim")
	d = decide({ traps = { { x = 0, y = 1300, key = "b", kind = "mine" } } })
	T.eq(d.act, nil, "the only trap is 1300 from the rim")
	T.eq(d.why, "no-trap")
	d = decide({ ta = { x = 2500, y = 0 } })
	T.eq(d.why, "close", "2500 from the rim: she walks")
	d = decide({ enemyNear = 1 })
	T.eq(d.why, "enemy-near", "an enemy hero 800 from her would cut the 2 s channel")
	d = decide({ traps = { { x = 0, y = 800, key = "a", kind = "anchor", enemies = 2, allies = 0 } } })
	T.eq(d.why, "outnumbered", "two enemy heroes at the trap, none of ours")
	d = decide({ traps = { { x = 0, y = 800, key = "a", kind = "anchor", enemies = 1, allies = 0 } } })
	T.eq(d.act, "cast", "one enemy hero there: she may land")
	d = decide({
		traps = {
			{ x = 0, y = 1100, key = "far", kind = "mine" },
			{ x = 0, y = 400, key = "near", kind = "anchor" },
		},
	})
	T.eq(d.trap.key, "near", "the trap nearest the rim")
	d = decide({ points = { { x = 0, y = 0, name = "rim", tpLand = { x = 0, y = 100 } } } })
	T.eq(d.why, "tp-closer", "a ready TP lands 100 from the rim, the trap 800")
	d = decide({ points = { { x = 0, y = 0, name = "rim", tpLand = { x = 0, y = 600 } } } })
	T.eq(d.act, "cast", "the TP lands 600 away, the trap 800: not 300 nearer, so the projection")
end)

T.test("ta traps: an anchor trap behind each of our T3s, inside the budget", function()
	local R = rules()
	local spot = R.AnchorSpot({ x = 0, y = 0 }, { x = 3000, y = 0 })
	T.near(spot.x, 500, 1e-9, "500 toward our Ancient")
	T.near(spot.y, 0, 1e-9)
	spot = R.AnchorSpot({ x = 10, y = 20 }, nil)
	T.eq(spot.x, 10, "no Ancient: the rim itself")
	local function choose(over)
		local s = {
			ta = { x = 0, y = 1000 },
			castRange = 1800,
			rims = { { lane = 1, x = 0, y = 0 }, { lane = 3, x = 10000, y = 0 } },
			ancient = { x = 3000, y = 0 },
			traps = {},
			live = 0,
			maxTraps = 8,
		}
		for key, value in pairs(over or {}) do
			s[key] = value
		end
		return R.ChooseAnchor(s)
	end
	local a = choose()
	T.eq(a.act, "place", "the top rim's anchor spot is in cast range")
	T.eq(a.lane, 1)
	T.near(a.spot.x, 500, 1e-9)
	a = choose({ traps = { { x = 600, y = 0, kind = "anchor" } }, live = 1 })
	T.eq(a.why, "none", "the top rim has its anchor; bottom is out of range")
	a = choose({ traps = { { x = 900, y = 300, kind = "mine" } }, live = 1 })
	T.eq(a.why, "too-close", "a lane mine 500 from the spot")
	a = choose({ live = 3, maxTraps = 5 })
	T.eq(a.why, "spare", "3 of 5 live: the two reserve traps stay free")
	a = choose({ creeps = { { x = 500, y = 400 } } })
	T.eq(a.why, "creep-near", "an enemy creep would see it fade in")
	a = choose({
		passable = function(p)
			return p.x > 600
		end,
	})
	T.eq(a.act, "place", "500 behind is blocked: 800 behind")
	T.near(a.spot.x, 800, 1e-9)
	a = choose({
		passable = function()
			return false
		end,
	})
	T.eq(a.why, "blocked", "no spot behind the T3 is passable")
	a = choose({ ta = { x = 0, y = 5000 } })
	T.eq(a.why, "none", "out of cast range")
	-- The budget's spare comes back from any other trap first; an anchor is not a stale mine.
	local traps = { { key = "anchor", kind = "anchor", first = 1 }, { key = "v", kind = "vision", first = 50 } }
	T.eq(R.RestoreSpare(traps, 5, 5), "v", "the anchor is retired last")
	local spring, why =
		R.Spring({ age = 60, kind = "anchor", enemies = { { dist = 100, distSoon = 100 } }, taNear = true })
	T.eq(spring, false, "an anchor does not go off just because Templar stands near")
	T.eq(why, "hold")
end)

T.test("ta traps: a fresh trap waits for its charge", function()
	local R = rules()
	local spring, why, index, charged = R.Spring({ age = 1.0, kind = "fight", enemies = { enemy() }, taNear = true })
	T.eq(spring, false, "Templar near, the enemy stays inside")
	T.eq(why, "charging")
	T.eq(index, 1)
	T.eq(charged, false)
	spring, why, _, charged = R.Spring({ age = 3.6, kind = "fight", enemies = { enemy() }, taNear = true })
	T.eq(spring, true, "fully charged")
	T.eq(why, "near")
	T.eq(charged, true)
	spring = R.Spring({ age = 3.4, chargeTime = 3.0, kind = "fight", enemies = { enemy() }, taNear = true })
	T.eq(spring, true, "the ability's charge time wins")
end)

T.test("ta traps: a fresh trap springs early when the enemy walks out or is low", function()
	local R = rules()
	local spring, why, _, charged =
		R.Spring({ age = 0.8, kind = "fight", enemies = { enemy({ distSoon = 450 }) }, taNear = true })
	T.eq(spring, true, "about to leave the 400 radius")
	T.eq(why, "leaving")
	T.eq(charged, false)
	spring, why = R.Spring({ age = 0.8, kind = "fight", enemies = { enemy({ distSoon = 450 }) } })
	T.eq(spring, false, "leaving, but nobody of ours to follow up")
	T.eq(why, "charging")
	spring, why = R.Spring({ age = 0.8, kind = "fight", enemies = { enemy({ low = true }) }, allyNear = true })
	T.eq(spring, true, "a low enemy with an ally there: take the kill now")
	T.eq(why, "kill")
end)

T.test("ta traps: game 132 - an enemy walking into an escape-path trap is not leaving", function()
	local R = rules()
	local spring, why = R.Spring({
		age = 0.8,
		kind = "fight",
		enemies = { enemy({ dist = 450, distSoon = 300, ourDist = 700, ourDistSoon = 800 }) },
		taNear = true,
	})
	T.eq(spring, false, "still outside, walking in")
	T.eq(why, "none")
	spring, why = R.Spring({
		age = 1.5,
		kind = "fight",
		enemies = { enemy({ dist = 380, distSoon = 230, ourDist = 700, ourDistSoon = 800 }) },
		taNear = true,
	})
	T.eq(spring, false, "inside at the edge, heading for the centre: let it charge")
	T.eq(why, "charging")
	spring, why = R.Spring({
		age = 3.6,
		kind = "fight",
		enemies = { enemy({ dist = 150, distSoon = 100, ourDist = 700, ourDistSoon = 800 }) },
		taNear = true,
	})
	T.eq(spring, true, "charged with the fleeing enemy inside")
	T.eq(why, "flee")
end)

T.test("ta traps: an old mine springs on a fleeing or chased enemy, holds on a lone one", function()
	local R = rules()
	local spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy() } })
	T.eq(spring, false, "an enemy walking past with none of ours near")
	T.eq(why, "hold")
	spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy({ ourDist = 700, ourDistSoon = 820 }) } })
	T.eq(spring, true, "running from our hero")
	T.eq(why, "flee")
	spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy({ ourDist = 1300, ourDistSoon = 1500 }) } })
	T.eq(spring, false, "our hero is too far for that to be a flight")
	spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy({ chased = true }) } })
	T.eq(spring, true)
	T.eq(why, "chase")
	spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy({ low = true }) } })
	T.eq(spring, true, "a low or regenerating enemy")
	T.eq(why, "low")
	spring = R.Spring({ age = 40, kind = "mine", enemies = { enemy({ dist = 395 }) }, taNear = true })
	T.eq(spring, false, "395 is outside 400 - 12")
end)

T.test("ta traps: game 121 - a hurt trap goes off only on an enemy hero, never on creeps alone", function()
	local R = rules()
	-- t=696 and t=726: both lane mines were hit by the passing wave at age 0.6 and 1.6, with no enemy hero near.
	local spring, why, index, charged = R.Spring({ age = 0.6, kind = "mine", dying = true, creeps = 4 })
	T.eq(spring, false, "creeps alone: left to die")
	T.eq(why, "creeps-only")
	T.eq(index, nil)
	T.eq(charged, false)
	spring, why = R.Spring({
		age = 1.6,
		kind = "mine",
		dying = true,
		creeps = 2,
		enemies = { enemy({ dist = 700, distSoon = 650 }) },
	})
	T.eq(spring, false, "a hero 700 away, walking past")
	T.eq(why, "creeps-only")
	spring, why = R.Spring({ age = 1.6, kind = "mine", dying = true, heroHit = true })
	T.eq(spring, false, "hit by a hero outside the radius: the slow catches nobody")
	T.eq(why, "hero-out")
	spring, why, index = R.Spring({ age = 0.6, kind = "mine", dying = true, enemies = { enemy({ dist = 300 }) } })
	T.eq(spring, true, "a hero inside")
	T.eq(why, "dying")
	T.eq(index, 1, "the line names the hero")
	spring, why, index =
		R.Spring({ age = 1.6, kind = "fight", dying = true, enemies = { enemy({ dist = 600, distSoon = 380 }) } })
	T.eq(spring, true, "a hero walking in")
	T.eq(index, 1)
	spring, why = R.Spring({ age = 0.6, kind = "mine", dying = true, creeps = 3, push = true, spare = true })
	T.eq(spring, true, "pushing with spare traps: 3 creeps in the radius")
	T.eq(why, "push-creeps")
	spring, why = R.Spring({ age = 0.6, kind = "mine", dying = true, creeps = 3, push = true, spare = false })
	T.eq(spring, false, "no spare trap")
	T.eq(why, "creeps-only")
	spring = R.Spring({ age = 0.6, kind = "mine", dying = true, creeps = 2, push = true, spare = true })
	T.eq(spring, false, "2 creeps")
	spring, why = R.Spring({ age = 60, kind = "mine", dying = true, retire = true })
	T.eq(spring, true, "a hurt stale mine is still retired, so the budget does not jam")
	T.eq(why, "stale")
	-- Game 132, t=3297: a dying trap with no hero and no creep near was logged why=creeps-only with creeps=0.
	spring, why = R.Spring({ age = 2, kind = "mine", dying = true })
	T.eq(spring, false, "nothing near the dying trap")
	T.eq(why, "no-target", "no creep near: not creeps-only")
	spring, why = R.Spring({ age = 2, kind = "mine", dying = true, creeps = 3 })
	T.eq(spring, false, "3 creeps alone, not pushing")
	T.eq(why, "creeps-only")
end)

T.test("ta traps: dying, stale and creep springs", function()
	local R = rules()
	local spring, why = R.Spring({ age = 60, kind = "mine", retire = true })
	T.eq(spring, true)
	T.eq(why, "stale")
	spring, why = R.Spring({ age = 60, kind = "mine", retire = true, enemies = { enemy() } })
	T.eq(spring, false, "a stale mine with an enemy inside waits for a real reason")
	T.eq(why, "hold")
	spring = R.Spring({ age = 60, kind = "mine", creeps = 4, push = true, spare = true })
	T.eq(spring, false, "a lane mine is not spent on creeps")
	spring, why = R.Spring({ age = 60, kind = "vision", creeps = 4, push = true, spare = true })
	T.eq(spring, true, "pushing with spare traps")
	T.eq(why, "creeps")
	spring, why = R.Spring({ age = 60, kind = "vision", creeps = 6 })
	T.eq(spring, false, "not pushing or farming: never on creeps")
	T.eq(why, "none")
	spring = R.Spring({ age = 60, kind = "vision", creeps = 6, push = true, spare = false })
	T.eq(spring, false, "no spare trap")
	spring, why = R.Spring({ age = 2, kind = "vision", creeps = 4, push = true, spare = true })
	T.eq(spring, false, "not before full charge")
	T.eq(why, "none")
end)

T.test("ta traps: a lane mine ignores Templar or an ally standing near", function()
	local R = rules()
	local spring, why = R.Spring({ age = 40, kind = "mine", enemies = { enemy() }, taNear = true, allyNear = true })
	T.eq(spring, false, "an enemy laner stepping back onto the mine is not running away")
	T.eq(why, "hold")
	spring, why = R.Spring({ age = 40, kind = "fight", enemies = { enemy() }, taNear = true })
	T.eq(spring, true, "a fight trap still goes off with Templar there")
	T.eq(why, "near")
	spring, why = R.Spring({ age = 1, kind = "mine", enemies = { enemy({ distSoon = 450 }) }, taNear = true })
	T.eq(spring, false, "a fresh mine: walking out with only Templar near is no reason")
	T.eq(why, "charging")
	spring, why = R.Spring({ age = 1, kind = "mine", enemies = { enemy({ distSoon = 450, chased = true }) } })
	T.eq(spring, true, "walking out while chased")
	T.eq(why, "leaving")
end)

T.test("ta traps: a used spare comes back from the most useless trap", function()
	local R = rules()
	local traps = {
		{ key = "v", kind = "vision", first = 10 },
		{ key = "f2", kind = "fight", first = 300 },
		{ key = "m", kind = "mine", first = 20 },
		{ key = "f1", kind = "fight", first = 200 },
		{ key = "v2", kind = "vision", first = 30 },
	}
	T.eq(R.RestoreSpare(traps, 5, 5), "v", "5 of 5: the oldest among equal-rank traps")
	T.eq(R.RestoreSpare(traps, 4, 5), nil, "4 of 5: one is spare")
	T.eq(R.RestoreSpare(traps, 5, 0), nil, "no trap learned")
	traps[1].retire = true
	T.eq(R.RestoreSpare(traps, 5, 5), nil, "one is on its way out already")
	traps[1].retire = nil
	traps[1].spot, traps[1].entered = "escape", false
	T.eq(R.RestoreSpare(traps, 5, 5), "v", "a never-entered escape beats older ordinary traps")
end)

-- Live match 9142687804 (maintainer): no 8s escape-miss expire; free only the most useless when the budget needs a slot.
T.test("ta traps: PickUselessTrap ranks never-entered escape, stale mine, then oldest; anchor last", function()
	local R = rules()
	T.eq(R.ESCAPE_MISS_TIME, nil, "no age-only escape retire")
	local traps = {
		{ key = "anchor", kind = "anchor", first = 1 },
		{ key = "fresh", kind = "mine", first = 50, frontDist = 100 },
		{ key = "stale", kind = "mine", first = 40, frontDist = 2000 },
		{ key = "escape", kind = "fight", first = 100, spot = "escape", entered = false },
		{ key = "hit", kind = "fight", first = 10, spot = "escape", entered = true },
	}
	T.eq(R.PickUselessTrap(traps), "escape", "never-entered escape first")
	traps[4].retire = true
	T.eq(R.PickUselessTrap(traps), "stale", "then a stale lane mine")
	traps[3].retire = true
	T.eq(R.PickUselessTrap(traps), "hit", "then the oldest remaining ordinary trap")
	traps[5].retire = true
	traps[2].retire = true
	T.eq(R.PickUselessTrap(traps), "anchor", "an anchor is last")
	traps[1].retire = true
	T.eq(R.PickUselessTrap(traps), nil, "every trap already retiring")
	-- ChooseMine at max - RESERVE retires the most useless, not only that lane's mine.
	local r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = {
			{ x = 5000, y = 5000, kind = "fight", key = "esc", first = 10, spot = "escape", entered = false },
			{ x = -3000, y = 0, kind = "mine", lane = 2, key = "m1", first = 5 },
			{ x = 3000, y = 4000, kind = "vision", key = "v1", first = 1 },
			{ x = -5000, y = -5000, kind = "vision", key = "v2", first = 2 },
		},
		live = 4,
		maxTraps = 5,
	})
	T.eq(r.act, "retire", "4 of 5 (= max - 1, past CanPlace): free a slot for the new mine")
	T.eq(r.key, "esc", "never-entered escape over the older vision and the stale mid mine")
end)
