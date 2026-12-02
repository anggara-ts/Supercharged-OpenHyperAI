-- bots/lib/systems/bramble_rules.lua (#203, game 101): Dark Willow's Bramble Maze needs a real fight before minute 10
-- and keeps the mana for Shadow Realm (plus Cursed Crown) outside one. Interrupts and the retreat cast always go out.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow" })
	return require(GetScriptDirectory() .. "/lib/systems/bramble_rules")
end

-- Game 101: a 2-hero offlane in range, full HP, nobody of ours on them, t=54, 140 mana of 339.
local function lane(over)
	local o = {
		now = 54,
		interrupt = false,
		retreating = false,
		teamFight = false,
		allyOnTarget = false,
		lowTarget = false,
		mana = 140,
		cost = 100,
		realmCost = 80,
		crownCost = 0,
	}
	for key, value in pairs(over or {}) do
		o[key] = value
	end
	return o
end

T.test("bramble: no lane cast without a real fight before minute 10 (game 101 t=32-396)", function()
	local R = load()
	local skip, reserve = R.Skip(lane())
	T.eq(skip, "lane-no-fight", "two full-HP heroes, nobody of ours on them")
	T.eq(reserve, 80, "the reserve is Shadow Realm's cost")
	T.eq(R.Skip(lane({ teamFight = true })), nil, "a team fight")
	T.eq(R.Skip(lane({ allyOnTarget = true })), nil, "an ally hits a hero in the zone")
	T.eq(R.Skip(lane({ lowTarget = true })), nil, "a hero in the zone under 50%")
end)

T.test("bramble: interrupts and the retreat cast always go out", function()
	local R = load()
	T.eq(R.Skip(lane({ interrupt = true, mana = 100 })), nil, "an interrupt, even down to 0 mana")
	T.eq(R.Skip(lane({ retreating = true, mana = 100 })), nil, "the retreat cast")
end)

T.test("bramble: after minute 10, outside a fight, the realm and crown mana stays", function()
	local R = load()
	T.eq(R.Skip(lane({ now = 900, mana = 340, realmCost = 100, crownCost = 100, cost = 140 })), "mana", "340-140 < 200")
	T.eq(R.Skip(lane({ now = 900, mana = 380, realmCost = 100, crownCost = 100, cost = 140 })), nil, "380-140 >= 200")
	T.eq(
		R.Skip(lane({ now = 900, mana = 200, realmCost = 100, crownCost = 100, cost = 140, teamFight = true })),
		nil,
		"a real fight spends the reserve"
	)
	T.eq(R.Skip(lane({ now = 900, mana = 150, realmCost = 0, crownCost = 0 })), nil, "nothing to keep mana for")
end)
