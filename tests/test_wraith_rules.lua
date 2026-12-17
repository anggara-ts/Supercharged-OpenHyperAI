-- bots/lib/systems/wraith_rules.lua (#482, [SHy-FIGHT] wraith-skip): an enemy Wraith King in his Wraith form
-- (Vampiric Spirit) dies when it ends, so damage on him is wasted; disables still go out.
local T = ...
local Stub = T.stub

local WRAITH = "modifier_skeleton_king_reincarnation_scepter_active"

local function load()
	Stub.reset({ hero = "npc_dota_hero_sniper", time = 900 })
	return require(GetScriptDirectory() .. "/lib/systems/wraith_rules")
end

T.test("wraith: the modifier marks the Wraith form", function()
	local R = load()
	T.eq(
		R.IsWraith(function(name)
			return name == WRAITH
		end),
		true
	)
	T.eq(
		R.IsWraith(function(name)
			return name == "modifier_skeleton_king_bone_guard"
		end),
		false
	)
end)

T.test("wraith: disables go out, nukes and mini-stun nukes do not", function()
	local R = load()
	local set = R.AllowSet({ { lion_voodoo = true, sniper_assassinate = true }, { sven_storm_bolt = { unit = true } } })
	T.eq(R.CastAllowed("lion_voodoo", set), true, "hex")
	T.eq(R.CastAllowed("sven_storm_bolt", set), true, "stun (chain list)")
	T.eq(R.CastAllowed("crystal_maiden_frostbite", set), true, "root (extra)")
	T.eq(R.CastAllowed("item_heavens_halberd", set), true, "disarm (extra)")
	T.eq(R.CastAllowed("sniper_assassinate", set), false, "a nuke with a mini-stun is excluded")
	T.eq(R.CastAllowed("lion_finger_of_death", set), false, "a pure nuke")
	T.eq(R.CastAllowed("item_urn_of_shadows", set), false, "damage over time")
end)

T.test("wraith: the default allow set has the game's disable lists", function()
	local R = load()
	local set = R.AllowSet()
	T.eq(set.skeleton_king_hellfire_blast, true, "Wraithfire Blast (both lists)")
	T.eq(set.item_sheepstick, true, "Scythe of Vyse")
	T.eq(set.sniper_assassinate, nil, "excluded")
end)

T.test("wraith: an attack goes to the closest real hero in reach, else none", function()
	local R = load()
	local list = {
		{ dist = 400, wraith = true, illusion = false },
		{ dist = 700, wraith = false, illusion = true },
		{ dist = 820, wraith = false, illusion = false },
		{ dist = 650, wraith = false, illusion = false },
	}
	T.eq(R.PickRedirect(list, 550), 4, "closest real hero within 550 + 300")
	T.eq(R.PickRedirect({ { dist = 900, wraith = false, illusion = false } }, 550), nil, "out of reach")
	T.eq(R.PickRedirect({}, 550), nil, "nobody else")
end)

T.test("wraith: the skip line prints at most once per LOG_GAP per hero and kind", function()
	local R = load()
	local logAt = {}
	T.eq(R.LogDue(logAt, "lion|hunt", 100), true, "first line")
	T.eq(R.LogDue(logAt, "lion|hunt", 101), false, "inside the gap")
	T.eq(R.LogDue(logAt, "lion|attack", 101), true, "another kind")
	T.eq(R.LogDue(logAt, "lion|hunt", 100 + R.LOG_GAP), true, "after the gap")
end)

T.test("wraith: the skip line names the hero and the kind (game 188: no line showed Lion's hits)", function()
	local R = load()
	local printed = {}
	local realPrint = _G.print
	_G.print = function(line)
		printed[#printed + 1] = line
	end
	R.LogSkip("npc_dota_hero_lion", "hunt", "rule=hunt-support")
	R.LogSkip("npc_dota_hero_lion", "hunt", "rule=hunt-support")
	_G.print = realPrint
	T.eq(#printed, 1, "throttled")
	T.ok(
		string.find(printed[1], "lion wraith-skip target=skeleton_king why=wraith kind=hunt rule=hunt-support", 1, true)
	)
end)

T.test("wraith: Fu.IsDamageWasted is true for an enemy Wraith only", function()
	load()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local enemy = Stub.teams[TEAM_DIRE][1]
	enemy.HasModifier = function(_, name)
		return name == WRAITH
	end
	T.eq(Fu.IsWraithForm(enemy), true)
	T.eq(Fu.IsDamageWasted(enemy), true)
	local ally = Stub.teams[TEAM_RADIANT][2]
	ally.HasModifier = function(_, name)
		return name == WRAITH
	end
	T.eq(Fu.IsDamageWasted(ally), false, "our own Wraith is not skipped")
	enemy.HasModifier = function()
		return false
	end
	T.eq(Fu.IsDamageWasted(enemy), false, "no modifier")
end)
