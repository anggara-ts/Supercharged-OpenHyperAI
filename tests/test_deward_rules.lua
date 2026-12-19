-- bots/lib/systems/deward_rules.lua: a bot does not walk to an enemy ward past enemy heroes, into their wave or to a
-- ward their heroes guard (#15; live game 183, 9:30: Crystal Maiden toward MudBot's Lion dewarding).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/deward_rules")
end

local function state(extra)
	local s = {
		dist = 998,
		attackRange = 600,
		heroHit = false,
		risk = nil,
		enemyCreeps = 0,
		ourCreeps = 0,
		guards = 0,
		allies = 1,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("deward: a walk past an enemy hero or across their side of the lane is skipped (game 183)", function()
	local R = rules()
	T.eq(R.Skip(state({ risk = "path-hero" })), "path-hero")
	T.eq(R.Skip(state({ risk = "path-front" })), "path-front")
end)

T.test("deward: a ward in their wave with none of ours is skipped", function()
	local R = rules()
	T.eq(R.Skip(state({ enemyCreeps = 4 })), "creeps")
	T.eq(R.Skip(state({ enemyCreeps = 4, ourCreeps = 2 })), nil, "our creeps there too")
	T.eq(R.Skip(state({ enemyCreeps = 2 })), nil, "two creeps")
end)

T.test("deward: a guarded ward is skipped when they outnumber us", function()
	local R = rules()
	T.eq(R.Skip(state({ guards = 2, allies = 1 })), "hero")
	T.eq(R.Skip(state({ guards = 1, allies = 2 })), nil, "an ally along")
	T.eq(R.Skip(state({ guards = 1, allies = 1 })), nil, "one each: the way check decides")
end)

T.test("deward: a ward in reach is hit unless a hero just hit the bot", function()
	local R = rules()
	T.eq(R.Skip(state({ dist = 640, risk = "path-hero", enemyCreeps = 4 })), nil, "in reach")
	T.eq(R.Skip(state({ dist = 640, risk = "path-hero", heroHit = true })), "path-hero", "hit by a hero")
	T.eq(R.Skip(state()), nil, "nothing in the way")
end)
