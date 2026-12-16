-- bots/lib/systems/lane_tower_clamp_rules.lua: laning wait spots stay out of the enemy tower's reach (#71, live game 179).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_clamp_rules")
end

T.test(
	"tower clamp: a wait spot inside range + 150 is pulled back to 850 (game 179 Sniper at the Dire mid T1)",
	function()
		local R = rules()
		local need, why = R.Need(560, false, 0, false)
		T.eq(need, 850, "front at the tower, stand-off 560: pulled back")
		T.eq(why, "range")
		T.eq(R.Need(900, false, 0, false), nil, "already out of reach")
	end
)

T.test("tower clamp: two of our creeps tanking the tower keep the plain spot", function()
	local R = rules()
	T.eq(R.Need(560, false, 2, true), nil, "2 holders and the tower on a creep")
	T.eq(R.Need(560, false, 1, true), 850, "one holder is not enough")
	T.eq(R.Need(560, false, 3, false), 850, "the tower is not on a creep")
end)

T.test("tower clamp: after a tower hit the bot stays 900 away, holders or not", function()
	local R = rules()
	local need, why = R.Need(880, true, 3, true)
	T.eq(need, 900)
	T.eq(why, "recent-hit")
	T.eq(R.Need(950, true, 0, false), nil, "already 900 out")
end)

T.test("tower clamp: the pull-back point lies on the tower -> spot line, at the asked distance", function()
	local R = rules()
	local x, y = R.PullBack({ x = 0, y = 0 }, { x = 300, y = 400 }, 850, { x = -5000, y = -5000 })
	T.near(x, 510, 0.5)
	T.near(y, 680, 0.5)
	local ax, ay = R.PullBack({ x = 100, y = 100 }, { x = 100, y = 100 }, 850, { x = 100, y = -900 })
	T.near(ax, 100, 0.5)
	T.near(ay, -750, 0.5, "a spot on the tower goes toward our fountain")
end)

-- Live game 180, 5:04: our front chased to the Dire mid T2; the old pull-back put the spot past the Dire mid T1.
-- A straight mid lane from Radiant (amount 0) to Dire (amount 1), the T1 at about 524,652, Radiant's fountain.
local function midLane(at)
	return { x = -6000 + 12000 * at, y = -6000 + 12000 * at }
end
local DIRE_T1 = { x = 524, y = 652 }
local FOUNTAIN = { x = -7000, y = -7000 }
local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test("tower clamp: a spot past the enemy tower is clamped to our side of it, 850 away (game 180)", function()
	local R = rules()
	local spot = { x = 1412, y = 226 }
	local side = R.Side(dist(DIRE_T1, FOUNTAIN), dist(spot, FOUNTAIN))
	T.eq(side, "past", "behind the Dire T1")
	local need, why = R.Need(dist(DIRE_T1, spot), false, 0, false, side)
	T.eq(need, 850)
	T.eq(why, "range")
	T.eq(R.Need(2500, false, 3, true, "past"), 850, "past the tower: clamped at any distance, holders or not")
	T.eq(R.Need(2500, true, 0, false, "past"), 900, "past and just hit: 900")
	local sign = R.OurSign(dist(midLane(0.49), FOUNTAIN), dist(midLane(0.59), FOUNTAIN))
	T.eq(sign, -1, "Radiant's base is the low end of this lane")
	local x, y = R.LaneBack(DIRE_T1, 0.54, sign, need, midLane)
	T.ok(x ~= nil, "a lane point")
	local point = { x = x, y = y }
	T.near(dist(point, DIRE_T1), 850, 5, "850 from the tower")
	T.ok(dist(point, FOUNTAIN) < dist(DIRE_T1, FOUNTAIN), "on our side of the tower")
end)

T.test("tower clamp: a spot in front of the tower, out of reach, stays", function()
	local R = rules()
	local spot = { x = -500, y = -400 }
	local side = R.Side(dist(DIRE_T1, FOUNTAIN), dist(spot, FOUNTAIN))
	T.eq(side, "front")
	T.eq(R.Need(dist(DIRE_T1, spot), false, 0, false, side), nil, "1500 in front: no clamp")
	T.eq(R.Need(560, false, 0, false, side), 850, "in front but in reach: clamped as before")
end)

T.test("tower clamp: the lane walk-back gives nil when the lane ends first", function()
	local R = rules()
	T.eq(R.LaneBack({ x = -5900, y = -5900 }, 0.01, -1, 850, midLane), nil)
end)
