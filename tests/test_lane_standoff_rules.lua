-- bots/lib/systems/lane_standoff_rules.lua: a ranged laner waits inside its range from our front (#71, live game 173).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_standoff_rules")
end

T.test("stand-off: a ranged laner above 60% HP waits 150 inside its range (game 173 decision)", function()
	local R = rules()
	T.eq(R.Ranged(550, 1.0), 400, "Sniper at levels 1-2: 550 - 150")
	T.eq(R.Ranged(710, 0.8), 560, "Sniper with Take Aim range")
	T.eq(R.Ranged(500, 0.9), 400, "floor 400")
	T.eq(R.Ranged(710, 0.59), nil, "under 60% HP: the old stand-off")
	T.eq(R.Ranged(425, 1.0), nil, "short range keeps CloseStandOff")
	T.eq(R.Ranged(150, 1.0), nil, "melee")
end)
