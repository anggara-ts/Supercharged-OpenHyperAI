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
