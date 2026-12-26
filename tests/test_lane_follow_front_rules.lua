-- bots/lib/systems/lane_follow_front_rules.lua: a ranged laner follows our walking wave at (range - 100) behind our
-- front creep until the waves meet (#386, maintainer live game 179 9:00: Sniper stood 5.7 s while our wave walked past).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_follow_front_rules")
end

local function state(extra)
	local s = { range = 710, blocked = false, fresh = 3, passed = 600, met = false, dist = 900, unsafe = false }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("follow front: the front creep is the fresh one farthest from our fountain", function()
	local R = rules()
	local fountain = { x = 0, y = 0 }
	local index, fresh = R.Front({
		{ x = 1000, y = 0, hp = 1 },
		{ x = 1500, y = 0, hp = 0.3 },
		{ x = 1200, y = 0, hp = 0.8 },
	}, fountain)
	T.eq(index, 3, "the 30% creep is not our wave's front")
	T.eq(fresh, 2)
end)

T.test("follow front: the spot is (range - 100) from the front creep, on the bot's side", function()
	local R = rules()
	local spot = R.Spot({ x = 0, y = 0 }, { x = 1000, y = 0 }, 610)
	T.near(spot.x, 390, 0.5)
	T.near(spot.y, 0, 0.5)
end)

T.test("follow front: walk after our wave once it passed, stand within reach", function()
	local R = rules()
	local act, why = R.Decide(state())
	T.eq(act, "move")
	T.eq(why, "follow")
	T.eq(R.Decide(state({ dist = 710 - R.FOLLOW_GAP + R.ARRIVE })), "stand", "at the spot: stand")
	T.eq(R.Decide(state({ dist = 200 })), "stand", "closer: the wave walks on, no walk back")
end)

T.test("follow front: no wave, not passed, waves met, unsafe or the no-wave hold: the old wait spot", function()
	local R = rules()
	T.eq(R.Decide(state({ fresh = 1 })), nil, "one creep is no wave")
	T.eq(R.Decide(state({ passed = 50 })), nil, "our wave is behind the bot")
	T.eq(R.Decide(state({ met = true })), nil, "the waves met")
	T.eq(R.Decide(state({ unsafe = true })), nil, "spot in an enemy tower's or hero's reach")
	T.eq(R.Decide(state({ blocked = true })), nil, "the no-wave tower hold")
end)

T.test("follow front: a melee hero follows MELEE_GAP behind our front creep (live game 179)", function()
	local R = rules()
	T.eq(R.Gap(150), R.MELEE_GAP, "melee gap")
	T.eq(R.Gap(550), 550 - R.FOLLOW_GAP, "ranged gap")
	T.eq(R.Decide(state({ range = 150, dist = 600 })), "move", "melee far behind: move")
	T.eq(R.Decide(state({ range = 150, dist = R.MELEE_GAP })), "stand", "melee at the spot: stand")
end)
