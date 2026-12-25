-- bots/lib/systems/farm_rules.lua: the own-half pick after a walk home is kept like a goal camp
-- (FarmRules.OwnHalfPickKeep / OwnHalfPickRetake), and the window-end goal says why it found none
-- (FarmRules.WindowEndGoalMiss); #87 item 204, game 242.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_rules")
end

T.test("own-half pick: the closer switch leaves it for 40 s (game 242 Keeper t=1825 / t=1835)", function()
	local R = rules()
	-- t=1825 `camp-switch from=3392,-1408 to=-852,4940 why=withdraw>own-half`, t=1835 `to=4520,-8336 why=closer`.
	T.ok(R.OwnHalfPickKeep(1835, 1825, "-852,4940", "-852,4940"), "t=1835: kept")
	T.ok(R.OwnHalfPickKeep(1825 + R.OWN_HALF_PICK_KEEP, 1825, "-852,4940", "-852,4940"), "at 40 s: kept")
	T.ok(not R.OwnHalfPickKeep(1825 + R.OWN_HALF_PICK_KEEP + 1, 1825, "-852,4940", "-852,4940"), "after 40 s: not")
	T.ok(not R.OwnHalfPickKeep(1835, 1825, "-852,4940", "4520,-8336"), "another camp held: not")
	T.ok(not R.OwnHalfPickKeep(1835, nil, nil, "-852,4940"), "no pick")
end)

T.test(
	"own-half pick: taken again after a soft drop of it (game 242 Keeper t=2450, Techies t=2169 / t=2179)",
	function()
		local R = rules()
		-- Keeper t=2430 picked 1064,2580 (own-half); t=2450 `withdraw>own-half` to 4352,48.
		T.ok(R.OwnHalfPickRetake(2450, 2430, "1064,2580", "1064,2580", "withdraw"), "a withdraw drop: taken again")
		-- Techies t=2161 picked -4013,992; t=2169 withdraw>own-half, t=2179 mode-end>own-half.
		T.ok(R.OwnHalfPickRetake(2169, 2161, "-4013,992", "-4013,992", "withdraw"), "t=2169")
		T.ok(R.OwnHalfPickRetake(2179, 2161, "-4013,992", "-4013,992", "mode-end"), "t=2179")
		T.ok(not R.OwnHalfPickRetake(2179, 2161, "-4013,992", "-4013,992", "cleared"), "a hard drop: a new pick")
		T.ok(not R.OwnHalfPickRetake(2179, 2161, "-4013,992", nil, nil), "no memory: a new pick")
		T.ok(not R.OwnHalfPickRetake(2179, 2161, "-4013,992", "-1983,-4815", "withdraw"), "another camp dropped")
		T.ok(
			not R.OwnHalfPickRetake(2161 + R.OWN_HALF_PICK_KEEP + 1, 2161, "-4013,992", "-4013,992", "withdraw"),
			"late"
		)
	end
)

T.test("window-end goal miss: why kind=none", function()
	local R = rules()
	local range = R.WINDOW_END_GOAL_RANGE
	-- Game 242 t=1797 Keeper: `kind=none cands=12 taken=0` deep in Radiant's base; the goals that did pick there read
	-- dist 6032-6968, so the rest sat past the range.
	local far =
		{ { kind = "camp", key = "a", dist = range + 500 }, { kind = "wave", key = "lane2", dist = range + 4000 } }
	local why, nearest, inRange = R.WindowEndGoalMiss(far)
	T.eq(why, "far", "all past the range")
	T.eq(nearest, range + 500, "the nearest")
	T.eq(inRange, 0, "none in range")
	-- t=2412 Windranger: `kind=none cands=14 taken=2`, Earthshaker and Shadow Demon took the two in range.
	local taken = { { key = "b", dist = 6884, taken = true }, { key = "c", dist = 6968, taken = true }, far[1] }
	why, nearest, inRange = R.WindowEndGoalMiss(taken)
	T.eq(why, "taken", "the ones in range are allies' goals")
	T.eq(inRange, 2, "two in range")
	T.eq(R.WindowEndGoal(taken), nil, "and the goal is none")
	T.eq(R.WindowEndGoalMiss({}), "no-cands", "no candidate")
end)
