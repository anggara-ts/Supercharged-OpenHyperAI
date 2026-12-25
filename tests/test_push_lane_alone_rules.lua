-- bots/lib/systems/push_lane_alone_rules.lua: allies near a bot count for a lane's push only on that lane (#12, game 183).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/push_lane_alone_rules")
end

T.test("push lane allies: an ally near a bot in another lane does not count", function()
	local R = rules()
	-- Game 183 t=585: Crystal Maiden at the bottom lane, Wraith King next to her (not pushing top), the top front far away.
	local count, far = R.LaneAlliesNear({
		botFrontDist = 12000,
		allies = { { self = true, frontDist = 12000 }, { frontDist = 11800, onLaneMode = false } },
	})
	T.eq(count, 1, "alone for the top push")
	T.eq(far, true, "far from the lane")
end)

T.test("push lane allies: near the front every ally near the bot counts", function()
	local R = rules()
	local count, far = R.LaneAlliesNear({
		botFrontDist = 1200,
		allies = { { self = true, frontDist = 1200 }, { frontDist = 900 } },
	})
	T.eq(count, 2)
	T.eq(far, false)
end)

T.test("push lane allies: walking in together in the lane's push mode counts", function()
	local R = rules()
	local count, far = R.LaneAlliesNear({
		botFrontDist = 7000,
		allies = {
			{ self = true, frontDist = 7000 },
			{ frontDist = 7100, onLaneMode = true },
			{ frontDist = 6900, onLaneMode = false },
		},
	})
	T.eq(count, 2, "self + the ally in this lane's push mode")
	T.eq(far, true, "one ally near was left out")
end)

T.test("push lane allies: arrived only near the group's spot", function()
	local R = rules()
	T.eq(R.Arrived(2, 15562), false, "game 183: 2 allies near, but the group is a lane away")
	T.eq(R.Arrived(2, 900), true)
	T.eq(R.Arrived(1, 300), false, "alone")
	T.eq(R.Arrived(3, nil), true, "unknown spot: the old rule")
end)
