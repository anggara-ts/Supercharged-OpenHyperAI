-- Pure rule: does Crystal Maiden's Frostbite on a unit stop our attacks on it? (#404, live game 187 29:00)
--
-- Frostbite is a root that also disarms the target; it does not make the target attack immune or invulnerable (Valve
-- datafeed herodata hero_id=5, crystal_maiden_frostbite, 2026-12-17: "Encases an enemy unit in ice, prohibiting
-- movement and attack, while dealing damage over time. Deals 4x damage to non-ancient creeps."; note "Frostbite is
-- considered a root.").
--
-- Fu.CanBeAttacked, Fu.HasForbiddenModifier and TeamRoam.CanBeAttacked used to answer "not attackable" for every
-- non-allied unit with the Frostbite modifier: enemy heroes, Roshan and the Tormentor included. Live game 187: our
-- Crystal Maiden casts Frostbite on Roshan in the Roshan mode (hero_crystal_maiden.lua ConsiderW, every 6s with a 3s
-- root at rank 4), and for each root the other four bots stopped hitting him and stood at the pit
-- (`[SHy-STUCK] ... mode=roshan/0.95 action=2 moved=0`, Think's "else MoveToLocation(roshanLocation + RandomVector(50))").
-- The take ran 51s against a fit of about 28s.
--
-- Kept: a non-ancient lane or neutral creep under Frostbite still counts as not attackable (the original
-- Buff.creep_is_immune list). The 4x creep damage kills it anyway, and an ally swinging at it only steals Crystal
-- Maiden's farm.
local FrostbiteRules = {}

FrostbiteRules.MODIFIER = "modifier_crystal_maiden_frostbite"

-- isAllied: the unit is on our team. isHero: a hero (or a hero illusion). isCreep / isAncient: from the unit's
-- IsCreep / IsAncientCreep. isBoss: Roshan or the Tormentor (by unit name).
function FrostbiteRules.BlocksAttack(isAllied, isHero, isCreep, isAncient, isBoss)
	if isAllied or isHero or isBoss then
		return false
	end
	return isCreep == true and isAncient ~= true
end

-- Roshan ("npc_dota_roshan") or the Tormentor ("npc_dota_miniboss") by unit name.
function FrostbiteRules.IsBossName(name)
	if type(name) ~= "string" then
		return false
	end
	return string.find(name, "roshan", 1, true) ~= nil or string.find(name, "miniboss", 1, true) ~= nil
end

-- The API side: true when the unit has Frostbite and the rule above says it blocks our attack.
function FrostbiteRules.UnitBlocksAttack(unit, ourTeam)
	if unit == nil or not unit:HasModifier(FrostbiteRules.MODIFIER) then
		return false
	end
	local isCreep = unit:IsCreep() == true
	local isAncient = isCreep and unit:IsAncientCreep() == true
	return FrostbiteRules.BlocksAttack(
		unit:GetTeam() == ourTeam,
		unit:IsHero() == true,
		isCreep,
		isAncient,
		FrostbiteRules.IsBossName(unit:GetUnitName())
	)
end

return FrostbiteRules
