-- #294, live game on 1c4f294, 56:00-56:25 (Dire): Huskar held the base rim alone in defend_tower_top while the siege
-- group at the Ancient had come up the bottom lane (`base-lane-conflict own=bot(fallback) assigned=top fixed=top`,
-- `base-desire lane=bot rim=base desire=0.85->0.00 why=base-assigned-other was=hg-creeps-big`), and his step flipped
-- every ~5s between `ancient-creeps ... order=attack` and `ancient-heroes ... wave=0 heroes=0 order=move` because the
-- creeps on the T4s, 900-1400 from the Ancient, were not targets. DefendLaneRules.BaseRimLane picks the lane whose
-- creeps are at the Ancient; BaseCreepBonus counts a creep hitting one of our units anywhere in the base.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

-- Lane ids as in the game (Lane.Top / Mid / Bot are 1 / 2 / 3); every lane down to its T3 at 56:00.
local TOP, MID, BOT = 1, 2, 3
local LANES = { TOP, MID, BOT }
local ALL_BASE = { [TOP] = true, [MID] = true, [BOT] = true }

T.test("base rim lane: the lane whose creeps are at the Ancient, not the mode the bot had (t=3368)", function()
	local R = rules()
	-- The siege group from the bottom lane: a siege creep (weight 3) and three lane creeps.
	local weights = { [BOT] = 3 + 3 }
	local lane, why = R.BaseRimLane(weights, TOP, ALL_BASE, LANES)
	T.eq(lane, BOT, "fixed=bot")
	T.eq(why, "creeps-at-ancient", "base-lane-conflict ... why=creeps-at-ancient")
	-- Once he is in defend_tower_bot the lane holds.
	lane, why = R.BaseRimLane(weights, BOT, ALL_BASE, LANES)
	T.eq(lane, BOT)
	T.eq(why, "current")
end)

T.test("base rim lane: a siege counts most, a tie keeps the current lane, no creeps keep the old rule", function()
	local R = rules()
	T.eq(R.BaseRimLane({ [TOP] = 2, [BOT] = R.BASE_BIG_CREEP_WEIGHT }, TOP, ALL_BASE, LANES), BOT, "a siege beats two")
	local lane, why = R.BaseRimLane({ [TOP] = 3, [BOT] = 3 }, TOP, ALL_BASE, LANES)
	T.eq(lane, TOP, "a tie: the current lane")
	T.eq(why, "current")
	lane, why = R.BaseRimLane({}, TOP, ALL_BASE, LANES)
	T.eq(lane, TOP, "no creeps: the current lane")
	T.eq(why, "current")
	lane, why = R.BaseRimLane(nil, nil, { [MID] = true, [BOT] = true }, LANES)
	T.eq(lane, MID, "not defending, no creeps: the first base lane")
	T.eq(why, "first")
	T.eq(R.BaseRimLane({ [TOP] = 4 }, BOT, { [BOT] = true }, LANES), BOT, "creeps of a lane with its T3 up: ignored")
	T.eq((R.BaseRimLane({}, nil, {}, LANES)), nil, "no base lane")
end)

T.test("base creep target: creeps on the T4s are targets, a creep only walking past them is not", function()
	local R = rules()
	T.eq(R.BaseCreepBonus(true, false, 300), 100000, "on the Ancient first")
	T.eq(R.BaseCreepBonus(false, true, 1200), 50000, "t=3369: hitting a T4 1200 out")
	T.eq(R.BaseCreepBonus(false, false, 700), 0, "within 900")
	T.eq(R.BaseCreepBonus(false, false, 1200), nil, "walking past at 1200: not chased")
	T.ok(R.BaseCreepBonus(true, false, 300) > R.BaseCreepBonus(false, true, 300), "Ancient before a T4")
end)
