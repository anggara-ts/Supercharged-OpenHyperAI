-- bots/lib/systems/lane_creep_wave_rules.lua: a laner hit by enemy lane creeps fights back when it kills them
-- clearly faster than they kill it, else leaves, and holds the choice (#386, maintainer live game).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_creep_wave_rules")
end

local function state(extra)
	local s = { pos = 1, hp = 0.8, attackers = 3, heroNear = false, inReach = true, killSecs = 3, dieSecs = 10 }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("creep wave: kill secs count whole hits of each creep", function()
	local R = rules()
	T.eq(R.KillSecs({ 100, 50 }, 50, 1.5), 4.5)
	T.eq(R.KillSecs({ 10 }, 0, 1.5), math.huge)
end)

T.test("creep wave: die secs use the creeps' damage per second and the armor", function()
	local R = rules()
	T.near(R.ArmorMultiplier(0), 1, 0.001)
	T.near(R.ArmorMultiplier(5), 0.769, 0.001)
	T.near(
		R.DieSecs(600, { { damage = 20, secondsPerAttack = 1 }, { damage = 20, secondsPerAttack = 1 } }, 0),
		15,
		0.01
	)
	T.eq(R.DieSecs(600, {}, 0), math.huge)
end)

T.test("creep wave: kills them well before they kill it: fight", function()
	local R = rules()
	local act, why = R.Decide(state(), nil, 100)
	T.eq(act, "fight")
	T.eq(why, "faster")
end)

T.test("creep wave: they kill it first (Templar Assassin 5 creeps at 0.53): leave", function()
	local R = rules()
	local act, why = R.Decide(state({ killSecs = 9, dieSecs = 10.7 }), nil, 100)
	T.eq(act, "leave")
	T.eq(why, "slower")
end)

T.test("creep wave: hero set to punish, no creep in reach, low HP: leave", function()
	local R = rules()
	T.eq(select(2, R.Decide(state({ heroNear = true }), nil, 100)), "hero")
	T.eq(select(2, R.Decide(state({ inReach = false }), nil, 100)), "reach")
	T.eq(select(2, R.Decide(state({ hp = 0.2 }), nil, 100)), "hp")
end)

T.test("creep wave: supports and no creep on the bot: no choice", function()
	local R = rules()
	T.eq((R.Decide(state({ pos = 5 }), nil, 100)), nil)
	T.eq((R.Decide(state({ attackers = 0 }), nil, 100)), nil)
end)

T.test("creep wave: a choice is held 2s against the numbers, then flips", function()
	local R = rules()
	local slower = state({ killSecs = 9, dieSecs = 10.7 })
	local act, why, held = R.Decide(slower, { act = "fight", at = 100 }, 101)
	T.eq(act, "fight")
	T.eq(why, "hold")
	T.eq(held, true)
	act = R.Decide(slower, { act = "fight", at = 100 }, 102.5)
	T.eq(act, "leave")
	act = R.Decide(state(), { act = "leave", at = 100 }, 101)
	T.eq(act, "leave")
	act = R.Decide(state(), { act = "leave", at = 100 }, 102.5)
	T.eq(act, "fight")
end)

T.test("creep wave: a held fight ends at once when it cannot go on", function()
	local R = rules()
	T.eq((R.Decide(state({ heroNear = true }), { act = "fight", at = 100 }, 100.5)), "leave")
	T.eq((R.Decide(state({ inReach = false }), { act = "fight", at = 100 }, 100.5)), "leave")
	T.eq((R.Decide(state({ dieSecs = 1, killSecs = 9 }), { act = "fight", at = 100 }, 100.5)), "leave")
end)
