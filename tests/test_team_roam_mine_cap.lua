-- bots/lib/systems/team_roam_rules.lua (#410, Q33): a Techies land mine stays under attack mode while an enemy hero is
-- within RoamRules.MINE_FIGHT_RANGE of the bot; with no enemy hero that close it is cleared as before.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_naga_siren" })
	return require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
end

T.test("team roam mine cap: a mine in a fight stays under attack (#410, games 319 / 320)", function()
	local R = rules()
	-- Game 319 t=1126: Naga Siren, hp 0.96, a mine 213 away at 0.96, three enemy heroes in the fight; dead at t=1129.
	local d, cut = R.MineFightCap(0.96, true, 553)
	T.ok(cut, "an enemy hero 553 away: cut")
	T.eq(d, R.MINE_FIGHT_CAP, "at the cap")
	T.ok(d < 0.95, "under attack mode's top 0.95")
	d, cut = R.MineFightCap(1, true, R.MINE_FIGHT_RANGE)
	T.ok(cut and d == R.MINE_FIGHT_CAP, "a mine in attack range (1) with an enemy at exactly the range: cut")
end)

T.test("team roam mine cap: mine clearing stays when no enemy hero is near", function()
	local R = rules()
	local d, cut = R.MineFightCap(1, true, nil)
	T.eq(d, 1, "no enemy hero in team roam's list: full desire")
	T.ok(not cut, "not cut")
	d, cut = R.MineFightCap(1, true, R.MINE_FIGHT_RANGE + 1)
	T.eq(d, 1, "the closest enemy just outside the range: full desire")
	T.ok(not cut, "not cut")
	d, cut = R.MineFightCap(0.7, true, 300)
	T.eq(d, 0.7, "already under the cap: unchanged")
	T.ok(not cut, "not cut")
	d, cut = R.MineFightCap(1, false, 300)
	T.eq(d, 1, "not a mine: unchanged")
	T.ok(not cut, "not cut")
end)

T.test("team roam mine cap: team roam applies it before the retreat cap", function()
	local roam = T.read("bots/mode_team_roam_generic.lua")
	local mine = string.find(roam, "RoamRules.MineFightCap(", 1, true)
	local cap = string.find(roam, "RoamRules.SpecialUnitCap(", 1, true)
	T.ok(mine ~= nil, "team roam calls MineFightCap")
	T.ok(cap ~= nil and mine < cap, "before the outnumbered retreat cap")
	T.ok(string.find(roam, "special-unit-capped why=mine-fight near=", 1, true) ~= nil, "the capped line")
end)
