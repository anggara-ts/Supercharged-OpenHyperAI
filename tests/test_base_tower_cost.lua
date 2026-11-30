-- TempoRules.BaseTowerCost (#316, game 096): with one enemy hero alive or none, the base towers and the Ancient
-- come before the barracks. Its own file so it merges next to other PRs that add tempo_rules tests.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	return require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
end

T.test("base towers before barracks with one enemy alive or none (game 096)", function()
	local R = rules()
	-- 30:30-30:57: four Dire heroes dead (alive=5/1); the bots hit barracks at cost 0-0.1 over a T4 at 1.8.
	T.eq(R.BaseTowerCost(1.8, 1), R.BASE_FIRST_COST, "one alive: the T4 first")
	T.eq(R.BaseTowerCost(1.8, 0), R.BASE_FIRST_COST, "a wipe")
	T.ok(R.BASE_FIRST_COST < 0, "below the ranged barracks (0)")
	T.eq(R.BaseTowerCost(1.8, 2), 1.8, "two alive: barracks first, as before")
	T.eq(R.BaseTowerCost(1.8, nil), 1.8, "unknown count")
end)
