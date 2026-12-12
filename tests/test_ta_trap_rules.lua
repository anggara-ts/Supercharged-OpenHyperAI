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
		{ lane = 1, front = { x = -4000, y = 3000 }, tower = { x = -4000, y = 6000 } },
		{ lane = 2, front = { x = 0, y = 0 }, tower = { x = 3000, y = 0 } },
		{ lane = 3, front = { x = 4000, y = -3000 }, tower = { x = 7000, y = -3000 } },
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
	T.eq(r.lane, 2, "mid: 800 away; top and bottom are out of range")
	T.near(r.spot.x, 600, 1e-9)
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
	T.eq(r.why, "none", "a vision trap 425 from the spot")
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

T.test("ta traps: a full budget keeps the spare, or retires the lane's stale mine", function()
	local R = rules()
	local traps = {
		{ x = -3000, y = 4000, kind = "vision", key = "v1" },
		{ x = 3000, y = 4000, kind = "vision", key = "v2" },
		{ x = 5000, y = 5000, kind = "fight", key = "f1" },
		{ x = -5000, y = -5000, kind = "vision", key = "v3" },
	}
	local r = R.ChooseMine({
		ta = { x = 0, y = 0 },
		castRange = 1600,
		lanes = lanes(),
		traps = traps,
		live = 4,
		maxTraps = 5,
	})
	T.eq(r.act, nil, "4 of 5 live")
	T.eq(r.why, "spare")
	traps[4] = { x = -3000, y = 0, kind = "mine", lane = 2, key = "m1" }
	r =
		R.ChooseMine({ ta = { x = 0, y = 0 }, castRange = 1600, lanes = lanes(), traps = traps, live = 4, maxTraps = 5 })
	T.eq(r.act, "retire", "mid's mine is 3000 behind the front")
	T.eq(r.key, "m1")
	T.eq(r.lane, 2)
	r =
		R.ChooseMine({ ta = { x = 0, y = 0 }, castRange = 1600, lanes = lanes(), traps = traps, live = 2, maxTraps = 5 })
	T.eq(r.act, "place", "room in the budget: a new mine, the stale one stays")
end)

local function enemy(extra)
	local e = { dist = 200, distSoon = 250, ourDist = 900, ourDistSoon = 900, chased = false, low = false }
	for key, value in pairs(extra or {}) do
		e[key] = value
	end
	return e
end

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

T.test("ta traps: dying, stale and creep springs", function()
	local R = rules()
	local spring, why, _, charged = R.Spring({ age = 1, kind = "mine", dying = true })
	T.eq(spring, true, "a hurt trap goes off before it dies")
	T.eq(why, "dying")
	T.eq(charged, false)
	spring, why = R.Spring({ age = 60, kind = "mine", retire = true })
	T.eq(spring, true)
	T.eq(why, "stale")
	spring, why = R.Spring({ age = 60, kind = "mine", retire = true, enemies = { enemy() } })
	T.eq(spring, false, "a stale mine with an enemy inside waits for a real reason")
	T.eq(why, "hold")
	spring = R.Spring({ age = 60, kind = "mine", creepWave = true })
	T.eq(spring, false, "a lane mine is not spent on creeps")
	spring, why = R.Spring({ age = 60, kind = "vision", creepWave = true })
	T.eq(spring, true)
	T.eq(why, "creeps")
	spring, why = R.Spring({ age = 2, kind = "vision", creepWave = true })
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

T.test("ta traps: a used spare comes back from the oldest fight trap", function()
	local R = rules()
	local traps = {
		{ key = "v", kind = "vision", first = 10 },
		{ key = "f2", kind = "fight", first = 300 },
		{ key = "m", kind = "mine", first = 20 },
		{ key = "f1", kind = "fight", first = 200 },
		{ key = "v2", kind = "vision", first = 30 },
	}
	T.eq(R.RestoreSpare(traps, 5, 5), "f1", "5 of 5: the oldest fight trap")
	T.eq(R.RestoreSpare(traps, 4, 5), nil, "4 of 5: one is spare")
	T.eq(R.RestoreSpare(traps, 5, 0), nil, "no trap learned")
	traps[4].retire = true
	T.eq(R.RestoreSpare(traps, 5, 5), nil, "one is on its way out already")
	traps[4].retire = nil
	traps[2].kind, traps[4].kind = "mine", "vision"
	T.eq(R.RestoreSpare(traps, 5, 5), "v", "no fight trap: the oldest trap")
end)
