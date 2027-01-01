-- bots/lib/systems/special_unit_rules.lua (#410): a Techies land mine is hit only from within the bot's own attack
-- range (desire 1); out of it the bot does not walk onto the mine.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_naga_siren" })
	return require(GetScriptDirectory() .. "/lib/systems/special_unit_rules")
end

T.test("mine desire: 1 within the bot's attack range, at any distance inside it", function()
	local R = rules()
	-- Game 319 t=1126: Naga Siren (melee, 150) 213 from a mine got 0.96 from the old attack range + 200 rule.
	T.eq(R.MineDesire(140, 150), 1, "melee, in range")
	T.eq(R.MineDesire(150, 150), 1, "exactly at the range")
	T.eq(R.MineDesire(600, 600), 1, "ranged, at its range")
end)

T.test("mine desire: no walk onto a mine out of attack range (no + 200)", function()
	local R = rules()
	T.eq(R.MineDesire(213, 150), 0, "game 319 t=1126: melee 213 away")
	T.eq(R.MineDesire(350, 150), 0, "inside the old attack range + 200")
	T.eq(R.MineDesire(1200, 600), 0, "far, no enemy near: no walk either")
	T.eq(R.MineDesire(nil, 150), 0, "no distance")
end)

T.test("mine desire: the special-unit loop uses it for mines only", function()
	local src = T.read("bots/lib/hero/special_units.lua")
	local s = string.find(src, 'string.find(unitName, "land_mine", 1, true)', 1, true)
	T.ok(s ~= nil, "a branch of its own for the mine")
	local e = string.find(src, "elseif", s, true)
	local branch = string.sub(src, s, e)
	T.ok(string.find(branch, "SpecialUnitRules.MineDesire(", 1, true) ~= nil, "the mine uses MineDesire")
	T.eq(string.find(branch, "attackRange + 200", 1, true), nil, "no attack range + 200 for the mine")
	local others = string.sub(src, e, e + 400)
	T.eq(string.find(others, "land_mine", 1, true), nil, "the healing ward / banner branch no longer lists the mine")
end)
