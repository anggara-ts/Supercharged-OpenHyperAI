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

T.test("glyph lane: slot spots stand on the lane, out of reach, inside the cap (t=1616 numbers)", function()
	local R = load()
	local cap = REACH + 500
	local wantAlong = { 150, 150, 270, 390, 390 }
	local wantLat = { 150, -150, 0, 150, -150 }
	local spots = {}
	for slot = 1, 5 do
		local along, lat = R.SlotSpot(slot, REACH)
		T.near(along, REACH + wantAlong[slot], 1e-6, "slot " .. slot .. " along")
		T.eq(lat, wantLat[slot], "slot " .. slot .. " side of the path")
		local x, y = R.Spot(PATH, TX, TY, along, lat)
		local d = dist(x, y)
		T.ok(d >= REACH + 140, "slot " .. slot .. " about reach + 150 or more out: " .. d)
		-- The wait turns a bot back from cap - 50 on (glyph-wait-clamp).
		T.ok(d < cap - 50, "slot " .. slot .. " inside the clamp line: " .. d)
		T.ok(x < TX - 800, "slot " .. slot .. " back along the lane toward Radiant (west)")
		T.near(R.Lateral(PATH, x, y), lat, 1, "slot " .. slot .. " lateral")
		spots[slot] = { x = x, y = y }
	end
	-- Spread: every pair of slots 180+ apart; the four of the game (slots 1, 2, 4, 5) 230+.
	for i = 1, 5 do
		for j = i + 1, 5 do
			local gap = math.sqrt((spots[i].x - spots[j].x) ^ 2 + (spots[i].y - spots[j].y) ^ 2)
			T.ok(gap >= 180, "slots " .. i .. " and " .. j .. " apart: " .. gap)
			if i ~= 3 and j ~= 3 then
				T.ok(gap >= 230, "corner slots " .. i .. " and " .. j .. " apart: " .. gap)
			end
		end
	end
	-- The old arc: slot 5 at +0.8 rad off the lane on the edge (968) stood about 700 to the side, south of the lane into
	-- the trees (the maintainer's "southwest into the trees").
	local bx, by = -0.9875, -0.1577
	local angle = 0.8
	local ax = TX + (bx * math.cos(angle) - by * math.sin(angle)) * 968
	local ay = TY + (bx * math.sin(angle) + by * math.cos(angle)) * 968
	T.ok(math.abs(R.Lateral(PATH, ax, ay)) > 600, "the old slot 5 spot was 600+ off the lane")
	T.eq(R.SlotSpot(9, REACH), REACH + 390, "slots past 5 count as 5")
	T.eq(R.SlotSpot(nil, REACH), REACH + 270, "no slot counts as 3")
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

T.test("glyph lane: the never-stand-still step stays in the corridor and the band", function()
	local R = load()
	local function spot(along, lat)
		return R.Spot(PATH, TX, TY, along, lat)
	end
	local minAlong, maxAlong = REACH + 150, REACH + 400
	local along, lat = R.SlotSpot(1, REACH)
	local bx, by = spot(along, lat)
	local side = 1
	for i = 1, 12 do
		local x, y, taken = R.Step({
			along = dist(bx, by),
			lat = R.Lateral(PATH, bx, by),
			x = bx,
			y = by,
			step = 200,
			side = side,
			minAlong = minAlong,
			maxAlong = maxAlong,
			maxLat = 150,
			spot = spot,
			allies = { { x = -1219, y = 6030 } },
			minGap = 300,
		})
		T.ok(x ~= nil, "step " .. i .. " has a spot")
		T.ok(math.sqrt((x - bx) ^ 2 + (y - by) ^ 2) >= 200 / 3, "step " .. i .. " moves")
		T.ok(math.abs(R.Lateral(PATH, x, y)) <= 151, "step " .. i .. " inside the corridor")
		local d = dist(x, y)
		T.ok(d >= REACH + 140 and d <= maxAlong + 30, "step " .. i .. " in the band: " .. d)
		bx, by, side = x, y, -taken
	end
	-- Blocked everywhere: back onto the path.
	local x, y = R.Step({
		along = REACH + 200,
		lat = 0,
		x = -1000,
		y = 5900,
		step = 200,
		side = 1,
		minAlong = minAlong,
		maxAlong = maxAlong,
		spot = spot,
		passable = function()
			return false
		end,
	})
	T.near(R.Lateral(PATH, x, y), 0, 1, "nothing walkable: the lane path itself")
end)
