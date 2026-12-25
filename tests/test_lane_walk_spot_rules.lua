-- bots/lib/systems/lane_walk_spot_rules.lua: where a ranged laner's last-hit / deny walk-in stops (#71, live game 186:
-- "just around the attack range -50 and take the side furthest from visible enemy").
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_walk_spot_rules")
end

local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test("walk spot: ranged only", function()
	local R = rules()
	T.ok(R.Applies(550), "Sniper")
	T.ok(not R.Applies(150), "melee keeps the old spot")
	T.ok(not R.Applies(nil))
end)

T.test("walk spot: attack range - 50 from the creep", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -1000, y = 0 }
	local spot, why = R.Spot(creep, bot, 550, {}, nil)
	T.near(dist(spot, creep), 500, 0.01)
	T.eq(why, "straight", "no threat, no fountain: the straight spot")
	T.near(spot.x, -500, 0.01)
end)

T.test("walk spot: moves along the arc away from an enemy hero on one side", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -1000, y = 0 }
	-- An enemy Sniper above the straight spot.
	local enemy = { x = -500, y = 700, reach = 650 }
	local spot, why, room, straightRoom, extra = R.Spot(creep, bot, 550, { enemy }, nil)
	T.eq(why, "arc")
	T.ok(spot.y < 0, "the side away from the enemy")
	T.ok(room > straightRoom, "more room than the straight spot")
	T.ok(extra <= R.MAX_EXTRA + 0.01, "the detour is capped")
	T.near(dist(spot, creep), 500, 0.01)
end)

T.test("walk spot: the detour cap keeps the spot on the bot's side of the creep", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -700, y = 0 }
	-- The enemy stands right behind the bot: the best room would be around the creep, which the cap forbids.
	local enemy = { x = -1200, y = 0, reach = 650 }
	local spot, _, _, _, extra = R.Spot(creep, bot, 550, { enemy }, nil)
	T.ok(extra <= R.MAX_EXTRA + 0.01)
	T.ok(spot.x < 0, "never past the creep")
end)

T.test("walk spot: a threat far from the creep does not count", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -1000, y = 0 }
	local spot, why = R.Spot(creep, bot, 550, { { x = 0, y = 2500, reach = 700 } }, nil)
	T.eq(why, "straight")
	T.near(spot.x, -500, 0.01)
end)

T.test("walk spot: no threat near, the spot nearest our fountain", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -1000, y = 0 }
	local spot, why = R.Spot(creep, bot, 550, {}, { x = -7000, y = -7000 })
	T.eq(why, "ours")
	T.ok(spot.y < 0, "toward the fountain's side")
end)

T.test("walk spot: an impassable spot is never picked", function()
	local R = rules()
	local creep, bot = { x = 0, y = 0 }, { x = -1000, y = 0 }
	local enemy = { x = -500, y = 700, reach = 650 }
	local spot = R.Spot(creep, bot, 550, { enemy }, nil, function(_, y)
		return y >= 0
	end)
	T.ok(spot.y >= -0.01, "the lower arc is blocked")
end)

T.test("walk spot: kept for the same creep, picked again when it moved or aged", function()
	local R = rules()
	local kept = { id = "c1", at = 10, creepAt = { x = 0, y = 0 } }
	T.ok(R.Keep(kept, "c1", { x = 50, y = 0 }, 10.5))
	T.ok(not R.Keep(kept, "c2", { x = 0, y = 0 }, 10.5), "another creep")
	T.ok(not R.Keep(kept, "c1", { x = 150, y = 0 }, 10.5), "the creep moved")
	T.ok(not R.Keep(kept, "c1", { x = 0, y = 0 }, 11.5), "too old")
	T.ok(not R.Keep(nil, "c1", { x = 0, y = 0 }, 10))
end)

T.test("walk spot: the walk until within reach on the way to the spot", function()
	local R = rules()
	local creep = { x = 0, y = 0 }
	T.near(R.WalkToReach({ x = -1000, y = 0 }, { x = -500, y = 0 }, creep, 600), 400, 0.01, "straight in: 1000 - 600")
	T.eq(R.WalkToReach({ x = -500, y = 0 }, { x = -450, y = 0 }, creep, 600), 0, "already within reach")
	T.near(R.WalkToReach({ x = -1000, y = 0 }, { x = -1000, y = 100 }, creep, 600), 100, 0.01, "never enters")
end)

T.test(
	"walk spot rules: a ranged laner steps back when a creep comes within range - 120 (#71, games 186-187)",
	function()
		local R = rules()
		T.eq(R.WaitBack(710, 328), true, "game 186 t=445: a creep 328 away, range 710")
		T.eq(R.WaitBack(550, 288), true, "live game 187 t=30: 288 away, range 550")
		T.eq(R.WaitBack(550, 420), true, "live game 187: 420 is inside range - 120 (430)")
		T.eq(R.WaitBack(550, 470), false, "470 is fine at range 550")
		T.eq(R.WaitBack(710, 600), false, "590 is range - 120: 600 is fine")
		T.eq(R.WaitBack(710, 589), true, "just inside range - 120")
		T.eq(R.WaitBack(150, 50), false, "melee laners keep their spot")
		T.eq(R.WaitBack(710, nil), false, "no enemy creep")
		-- The spot it steps to: range - 50 from the creep, away from it.
		local spot = R.Spot({ x = 0, y = 0 }, { x = 328, y = 0 }, 710, {}, { x = 2000, y = 0 })
		T.near(dist(spot, { x = 0, y = 0 }), 660, 1, "range - 50 from the creep")
		T.ok(spot.x > 328, "farther from the creep than before")
	end
)
