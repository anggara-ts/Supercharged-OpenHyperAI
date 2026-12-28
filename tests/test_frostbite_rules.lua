-- bots/lib/systems/frostbite_rules.lua (#404, live game 187 29:00): Crystal Maiden's Frostbite on Roshan stopped the
-- other four bots hitting him (Fu.CanBeAttacked read every non-allied frostbitten unit as not attackable).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/frostbite_rules")
end

-- A unit with only what the rule reads.
local function unit(props)
	local u = {}
	function u:HasModifier(name)
		return props.frostbite == true and name == "modifier_crystal_maiden_frostbite"
	end
	function u:IsCreep()
		return props.creep == true
	end
	function u:IsAncientCreep()
		return props.ancient == true
	end
	function u:IsHero()
		return props.hero == true
	end
	function u:GetTeam()
		return props.team or 3
	end
	function u:GetUnitName()
		return props.name or "npc_dota_creep_badguys_melee"
	end
	return u
end

T.test("frostbite: Roshan under Frostbite stays attackable (game 187 29:00)", function()
	local R = rules()
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = true, name = "npc_dota_roshan", team = 4 }), 2), false)
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = false, name = "npc_dota_roshan", team = 4 }), 2), false)
end)

T.test("frostbite: the Tormentor and an enemy hero stay attackable", function()
	local R = rules()
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = true, name = "npc_dota_miniboss", team = 4 }), 2), false)
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, hero = true, name = "npc_dota_hero_lion" }), 2), false)
end)

T.test("frostbite: an ancient creep stays attackable, a lane or small neutral creep does not", function()
	local R = rules()
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = true, ancient = true, team = 4 }), 2), false)
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = true }), 2), true)
	T.eq(
		R.UnitBlocksAttack(unit({ frostbite = true, creep = true, team = 4, name = "npc_dota_neutral_kobold" }), 2),
		true
	)
end)

T.test("frostbite: no modifier or an allied unit never blocks", function()
	local R = rules()
	T.eq(R.UnitBlocksAttack(unit({ frostbite = false, creep = true }), 2), false)
	T.eq(R.UnitBlocksAttack(unit({ frostbite = true, creep = true, team = 2 }), 2), false)
	T.eq(R.UnitBlocksAttack(nil, 2), false)
end)

T.test("frostbite: boss names", function()
	local R = rules()
	T.eq(R.IsBossName("npc_dota_roshan"), true)
	T.eq(R.IsBossName("npc_dota_miniboss"), true)
	T.eq(R.IsBossName("npc_dota_creep_goodguys_melee"), false)
	T.eq(R.IsBossName(nil), false)
end)
