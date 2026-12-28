-- bots/lib/systems/lane_reset_gate_rules.lua: no harass reset hit ahead of our wave or with two enemy heroes near (#469,
-- game 183 0:34: Crystal Maiden hit Mars from ahead of our wave with Mars and Lion close, missed and lost 20% HP).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_reset_gate_rules")
end

T.test("reset gate: game 183 0:34, ahead of our wave (covering=0) with Mars and Lion near: no reset", function()
	local R = rules()
	T.eq(R.Block({ ahead = true, covering = 0, heroes = 2, hp = 0.86 }), "ahead")
	T.eq(R.Block({ ahead = false, covering = 0, heroes = 1, hp = 0.86 }), "ahead", "no creep covers her")
end)

T.test("reset gate: behind our wave, two enemy heroes near: no reset unless well covered and near full HP", function()
	local R = rules()
	T.eq(R.Block({ ahead = false, covering = 2, heroes = 2, hp = 0.95 }), "heroes")
	T.eq(R.Block({ ahead = false, covering = 3, heroes = 2, hp = 0.86 }), "heroes", "not near full HP")
	T.eq(R.Block({ ahead = false, covering = 3, heroes = 2, hp = 0.9 }), nil, "3 covering, 90% HP")
end)

T.test("reset gate: behind our wave with one enemy hero near: the reset may go", function()
	local R = rules()
	T.eq(R.Block({ ahead = false, covering = 2, heroes = 1, hp = 0.8 }), nil)
end)
