-- bots/lib/systems/glyph_lane_rules.lua (#402): a Glyph wait stands on the lane, back toward our side.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_viper" })
	return require(GetScriptDirectory() .. "/lib/systems/glyph_lane_rules")
end

-- The sparring game at 27:00 (t=1616-1623): Dire's top T2 Glyphed, reach=868. The tower's spot is worked out from the
-- logged distances (Viper -748,5721 dist=685; Winter Wyvern -694,5838 dist=592; Sniper -1013,6071 dist=880): about
-- -142,6020. The lane runs west from it toward Radiant (`step-out-pick why=lane to=-1023,5917`).
local TX, TY, REACH = -142, 6020, 868
local PATH = {
	{ x = -150, y = 5940 },
	{ x = -450, y = 5932 },
	{ x = -750, y = 5925 },
	{ x = -1050, y = 5916 },
	{ x = -1350, y = 5905 },
	{ x = -1650, y = 5892 },
}

local function dist(x, y)
	return math.sqrt((x - TX) ^ 2 + (y - TY) ^ 2)
end

T.test("glyph lane: the path point at a distance from the tower", function()
	local R = load()
	local x, y, ux, uy = R.PathPoint(PATH, TX, TY, REACH + 100)
	T.near(dist(x, y), REACH + 100, 1, "968 from the tower")
	T.near(x, -1104, 2, "west of the tower, on the lane")
	T.near(y, 5914, 2, "on the lane")
	T.ok(ux < -0.99 and math.abs(uy) < 0.05, "the path runs west")
	T.eq(R.PathPoint(PATH, TX, TY, 3000), nil, "the path never gets 3000 out")
	T.eq(R.PathPoint({ PATH[1] }, TX, TY, 500), nil, "one point is no path")
end)

local function spotOf(R)
	return function(lat, depth)
		return R.Spot(PATH, TX, TY, REACH + R.WAIT_LINE + depth, lat)
	end
end

local function minGap(R, slots, held)
	local smallest = math.huge
	for index in pairs(held) do
		smallest = math.min(smallest, R.SlotGap(slots, index, held) or math.huge)
	end
	return smallest
end

-- #87 game 211 fix (maintainer 2026-12-20): a fixed dice-five inside the corridor. Game 211 t=1757-1758 the old
-- side-steps left Warlock at lat=101 and Riki at lat=4, and glyph-end read spread=54, 73 and 80.
T.test("glyph lane: five bots take the five dice slots, on the lane, out of reach, 190+ apart", function()
	local R = load()
	local cap = REACH + 500
	local slots = R.DiceSlots({ spot = spotOf(R) })
	T.eq(#slots, 5, "five slots")
	local wantLat = { -150, 150, 0, -150, 150 }
	local wantDepth = { 0, 0, 120, 240, 240 }
	for index, slot in ipairs(slots) do
		T.eq(slot.lat, wantLat[index], "slot " .. index .. " lat")
		T.eq(slot.depth, wantDepth[index], "slot " .. index .. " depth")
		T.eq(slot.shift, 0, "slot " .. index .. " no creep shift")
		T.ok(not slot.moved and not slot.blocked, "slot " .. index .. " walkable where planned")
		local d = dist(slot.x, slot.y)
		T.ok(d >= REACH + 140, "slot " .. index .. " about reach + 150 or more out: " .. d)
		-- The wait turns a bot back from cap - 50 on (glyph-wait-clamp).
		T.ok(d < cap - 50, "slot " .. index .. " inside the clamp line: " .. d)
		T.ok(slot.x < TX - 800, "slot " .. index .. " back along the lane toward Radiant (west)")
		T.near(R.Lateral(PATH, slot.x, slot.y), slot.lat, 1, "slot " .. index .. " lateral")
	end
	local bots = {}
	for i = 1, 5 do
		bots[i] = { lat = (i - 3) * 30, along = 900 }
	end
	local picks = R.AssignSlots({ slots = slots, taken = {}, bots = bots })
	local held = {}
	for i = 1, 5 do
		T.ok(picks[i] ~= nil, "bot " .. i .. " has a slot")
		T.ok(not held[picks[i]], "bot " .. i .. " has its own slot")
		held[picks[i]] = true
	end
	local gap = minGap(R, slots, held)
	T.ok(gap >= 190, "closest pair 190+ apart (sqrt(150^2 + 120^2)): " .. gap)
	T.ok(R.SlotGap(slots, 1, { [1] = true }) == nil, "no other slot held: no gap")
	-- The old arc: slot 5 at +0.8 rad off the lane on the edge (968) stood about 700 to the side, south of the lane into
	-- the trees (the maintainer's "southwest into the trees").
	local bx, by = -0.9875, -0.1577
	local angle = 0.8
	local ax = TX + (bx * math.cos(angle) - by * math.sin(angle)) * 968
	local ay = TY + (bx * math.sin(angle) + by * math.cos(angle)) * 968
	T.ok(math.abs(R.Lateral(PATH, ax, ay)) > 600, "the old slot 5 spot was 600+ off the lane")
end)

T.test("glyph lane: the slot pick keeps the bots' lateral order (nobody crosses a neighbour)", function()
	local R = load()
	local slots = R.DiceSlots({ spot = spotOf(R) })
	-- A clump near the path: a greedy "nearest free slot" sends a neighbour across.
	local bots = {
		{ lat = 10, along = 900 },
		{ lat = -10, along = 900 },
		{ lat = 5, along = 900 },
		{ lat = 0, along = 900 },
		{ lat = -5, along = 900 },
	}
	local picks = R.AssignSlots({ slots = slots, taken = {}, bots = bots })
	local order = { 2, 5, 4, 3, 1 } -- the bots by lat
	for k = 2, #order do
		local before, after = slots[picks[order[k - 1]]], slots[picks[order[k]]]
		T.ok(before.lat <= after.lat, "bot at lat " .. bots[order[k]].lat .. " stays on its side of its neighbour")
	end
	T.eq(slots[picks[4]].lat, 0, "the bot on the path takes the middle")
	-- Bots at lat 100 and 140: the lower lat takes the - corner, the higher the + corner, so neither crosses the other.
	picks =
		R.AssignSlots({ slots = slots, taken = {}, bots = { { lat = 140, along = 900 }, { lat = 100, along = 900 } } })
	T.eq(slots[picks[1]].lat, 150, "lat 140 takes +150")
	T.eq(slots[picks[2]].lat, -150, "lat 100 takes -150")
	-- In a column (one lat, front and back) the bot nearer the tower takes the front slot.
	picks = R.AssignSlots({
		slots = slots,
		taken = {},
		bots = {
			{ lat = -100, along = 1100 },
			{ lat = -90, along = 950 },
			{ lat = 0, along = 900 },
			{ lat = 50, along = 900 },
		},
	})
	T.eq(picks[2], 1, "lat -90 nearer the tower: front -150")
	T.eq(picks[1], 4, "lat -100 farther out: back -150")
	T.eq(picks[3], 3, "lat 0: the middle")
	T.eq(picks[4], 2, "lat 50: front +150")
end)

T.test("glyph lane: 1-2 bots stand in the front row; a later bot takes the next free slot", function()
	local R = load()
	local slots = R.DiceSlots({ spot = spotOf(R) })
	local picks =
		R.AssignSlots({ slots = slots, taken = {}, bots = { { lat = 20, along = 900 }, { lat = -40, along = 950 } } })
	T.eq(slots[picks[1]].depth, 0, "first bot in the front row")
	T.eq(slots[picks[2]].depth, 0, "second bot in the front row")
	T.ok(picks[1] ~= picks[2], "two slots")
	T.eq(slots[picks[2]].lat, -150, "lat -40 takes -150")
	T.eq(slots[picks[1]].lat, 150, "lat 20 takes +150")
	T.eq(
		R.AssignSlots({ slots = slots, taken = {}, bots = { { lat = 90, along = 900 } } })[1],
		2,
		"one bot: front, its side"
	)
	T.eq(
		R.AssignSlots({ slots = slots, taken = {}, bots = { { lat = -90, along = 900 } } })[1],
		1,
		"one bot at -90: front -150"
	)
	-- A lone late bot takes the free slot of the row on its own side.
	local three = { [1] = true, [2] = true, [3] = true }
	T.eq(
		R.AssignSlots({ slots = slots, taken = three, bots = { { lat = 100, along = 900 } } })[1],
		5,
		"lat 100: back +150"
	)
	T.eq(
		R.AssignSlots({ slots = slots, taken = three, bots = { { lat = -100, along = 900 } } })[1],
		4,
		"lat -100: back -150"
	)
	-- Joining later: the slots held stay held, the newcomer takes the lowest free one.
	picks = R.AssignSlots({ slots = slots, taken = { [1] = true, [2] = true }, bots = { { lat = 140, along = 900 } } })
	T.eq(picks[1], 3, "third bot: the middle")
	picks = R.AssignSlots({ slots = slots, taken = { [1] = true, [3] = true }, bots = { { lat = 0, along = 900 } } })
	T.eq(picks[1], 2, "a freed slot is taken first")
	local full = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true }
	T.eq(
		R.AssignSlots({ slots = slots, taken = full, bots = { { lat = 0, along = 900 } } })[1],
		nil,
		"a sixth bot: none"
	)
end)

T.test("glyph lane: the middle slot steps aside for our creeps on the centre line", function()
	local R = load()
	local spot = spotOf(R)
	local function creepAt(lat, depth)
		local x, y = spot(lat, depth)
		return { x = x, y = y }
	end
	-- No creep within 200 of the middle: it stays on the path.
	local far = R.DiceSlots({ spot = spot, creeps = { creepAt(0, 120 + 250) } })
	T.eq(far[3].shift, 0, "a creep 250 away: no shift")
	T.eq(far[3].lat, 0, "middle on the path")
	-- Our creeps on the + side of the path: the middle moves to -75.
	local plus = R.DiceSlots({ spot = spot, creeps = { creepAt(30, 120), creepAt(250, 120), creepAt(330, 120) } })
	T.eq(plus[3].shift, -75, "creeps on the + side: the middle goes to -75")
	T.eq(plus[3].lat, -75, "middle lat")
	T.eq(plus[3].depth, 120, "middle depth kept")
	T.near(R.Lateral(PATH, plus[3].x, plus[3].y), -75, 1, "the spot is 75 off the path")
	local minus = R.DiceSlots({ spot = spot, creeps = { creepAt(-30, 120), creepAt(-250, 120), creepAt(-330, 120) } })
	T.eq(minus[3].shift, 75, "creeps on the - side: the middle goes to +75")
	-- One creep just off the path: away from it.
	local one = R.DiceSlots({ spot = spot, creeps = { creepAt(20, 120) } })
	T.eq(one[3].shift, -75, "one creep at +20: away from it")
	for index = 1, 5 do
		if index ~= 3 then
			T.eq(plus[index].shift, 0, "slot " .. index .. " never shifts")
			T.eq(plus[index].lat, far[index].lat, "slot " .. index .. " stays put")
		end
	end
	-- The shifted middle stands about 141 from the two corners on its side (sqrt(75^2 + 120^2)).
	local gap = R.SlotGap(plus, 3, { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true })
	T.near(gap, 141.5, 3, "shifted middle gap")
end)

T.test("glyph lane: an unwalkable slot moves toward the path, then toward the wait line", function()
	local R = load()
	local spot = spotOf(R)
	local function blocking(list)
		local blocked = {}
		for _, pair in ipairs(list) do
			local x, y = spot(pair[1], pair[2])
			blocked[#blocked + 1] = { x = x, y = y }
		end
		return function(x, y)
			for _, b in ipairs(blocked) do
				if math.abs(b.x - x) < 1 and math.abs(b.y - y) < 1 then
					return false
				end
			end
			return true
		end
	end
	-- Trees on slot 4's corner: 50 nearer the path.
	local slots = R.DiceSlots({ spot = spot, passable = blocking({ { -150, 240 } }) })
	T.eq(slots[4].lat, -100, "slot 4 50 toward the path")
	T.eq(slots[4].depth, 240, "slot 4 keeps its depth")
	T.ok(slots[4].moved and not slots[4].blocked, "slot 4 moved")
	T.ok(not slots[5].moved, "slot 5 untouched")
	-- The whole back row blocked across the lane at depth 240 and 190: slot 5 comes forward to 140 at its own lat.
	local backRow = {}
	for _, depth in ipairs({ 240, 190 }) do
		for _, lat in ipairs({ 150, 100, 50, 0, -50, -100, -150 }) do
			backRow[#backRow + 1] = { lat, depth }
		end
	end
	slots = R.DiceSlots({ spot = spot, passable = blocking(backRow) })
	T.eq(slots[5].lat, 150, "slot 5 lat kept")
	T.eq(slots[5].depth, 140, "slot 5 two steps toward the wait line")
	T.eq(slots[4].depth, 140, "slot 4 too")
	T.eq(slots[1].depth, 0, "the front row untouched")
	-- The back row blocked off the centre line: the back corners do not land on one spot or on the middle; they come
	-- forward at their own lat, every pair stays apart.
	local offCentre = {}
	for _, lat in ipairs({ 150, 100, 50, -50, -100, -150 }) do
		offCentre[#offCentre + 1] = { lat, 240 }
	end
	slots = R.DiceSlots({ spot = spot, passable = blocking(offCentre) })
	T.eq(slots[4].lat, -150, "slot 4 lat")
	T.eq(slots[4].depth, 190, "slot 4 one step forward ((0, 240) is 120 from the middle)")
	T.eq(slots[5].lat, 150, "slot 5 lat")
	T.eq(slots[5].depth, 190, "slot 5 one step forward")
	for i = 1, 5 do
		for j = i + 1, 5 do
			local gap = math.sqrt((slots[i].x - slots[j].x) ^ 2 + (slots[i].y - slots[j].y) ^ 2)
			T.ok(gap >= R.MIN_APART, "slots " .. i .. " and " .. j .. " apart after the fallback: " .. gap)
		end
	end
	-- Nothing walkable: no spot, and no bot takes the slot.
	slots = R.DiceSlots({
		spot = spot,
		passable = function()
			return false
		end,
	})
	T.ok(slots[2].blocked, "blocked")
	T.eq(slots[2].x, nil, "no spot")
	T.eq(R.AssignSlots({ slots = slots, taken = {}, bots = { { lat = 0, along = 900 } } })[1], nil, "no slot to take")
end)

T.test("glyph lane: lateral of the bots in the game (t=1621-1623 [SHy-STUCK] spots)", function()
	local R = load()
	T.ok(math.abs(R.Lateral(PATH, -1285, 5930)) < 50, "Death Prophet on the lane")
	T.ok(math.abs(R.Lateral(PATH, -1175, 5972)) < 100, "Sniper near the lane")
	T.ok(R.Lateral(PATH, -1069, 6126) < -150, "Winter Wyvern 200+ north of the lane: out of the corridor")
	T.ok(R.Lateral(PATH, -933, 5840) > 50, "Viper south of the lane path")
	T.near(R.Lateral(PATH, -1023, 5917), 0, 5, "the logged lane step-out point is on the path")
	T.eq(R.Lateral({}, 0, 0), nil, "no path")
end)

T.test("glyph lane: exits stay in the corridor, the lane point first when the tower hits", function()
	local R = load()
	local function lateralOf(x, y)
		return R.Lateral(PATH, x, y)
	end
	local own = { x = -988, y = 5549, kind = "own" } -- 0.35 rad off: about 370 south
	local back = { x = -1098, y = 5867, kind = "back" } -- the lane axis: about 50 off
	local lane = { x = -1104, y = 5914, kind = "lane" }
	local sideA = { x = -698, y = 5228, kind = "side" }
	local sideB = { x = -917, y = 6599, kind = "side" }
	local hit = R.CorridorExits({ back, lane, own, sideA, sideB }, { towerHit = true, lateralOf = lateralOf })
	T.eq(#hit, 2, "tower hit: lane and back only")
	T.eq(hit[1].kind, "lane", "tower hit: straight back along the lane path first")
	T.eq(hit[2].kind, "back", "then the lane axis")
	local calm = R.CorridorExits({ own, back, lane, sideA, sideB }, { towerHit = false, lateralOf = lateralOf })
	T.eq(#calm, 2, "not hit: own (370 off) and both sides dropped")
	T.eq(calm[1].kind, "back", "not hit: the order is kept")
	T.eq(calm[2].kind, "lane", "not hit: lane after back")
	local nearOwn = { x = -1100, y = 5800, kind = "own" }
	calm = R.CorridorExits({ nearOwn, back, lane }, { towerHit = false, lateralOf = lateralOf })
	T.eq(calm[1].kind, "own", "an own exit inside the corridor stays first")
	local onlySides = R.CorridorExits({ sideA, sideB }, { towerHit = true, lateralOf = lateralOf })
	T.eq(#onlySides, 2, "never empty: nothing in the corridor keeps the input")
	local unknown = R.CorridorExits({ own, lane }, { towerHit = true })
	T.eq(unknown[1].kind, "lane", "no lateral read: lane first, the rest kept")
	T.eq(#unknown, 2, "no lateral read keeps every point")
end)
