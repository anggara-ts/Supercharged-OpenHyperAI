-- Pure rules for the Soul Ring active (#47): plain values in, so tests/test_soul_ring_rules.lua can check them
-- without the bot API.
--
-- 7052 game files (scripts/npc/items.txt, item_soul_ring): AbilityHealthCost 170, mana_gain 170, duration 10,
-- AbilityCooldown 30.0.
--
-- All-heroes sweep (headless games 372-389): 13 of 26 holders never used it, held for 17-44 minutes (Dawnbreaker,
-- Alchemist, Dragon Knight, ...). The old rule fired only in farm or lane mode above 50% HP and below 50% mana. It
-- stays; a fight or a push now also uses the ring right before a spell the hero cannot afford without it, if his HP
-- after the ring's cost stays at 40% or more (Techies' own rule, hero_techies.lua ConsiderSoulRingForBlast, asks the
-- same 40%). Techies keeps his own rule: the item think skips him.
local SoulRingRules = {}

SoulRingRules.HP_COST = 170
SoulRingRules.MANA_GAIN = 170
-- Farm / lane (the old rule): HP above this share, mana below MANA_SHORT.
SoulRingRules.FARM_HP = 0.5
SoulRingRules.MANA_SHORT = 0.5
-- Fight / push: HP share left after the ring's cost.
SoulRingRules.MIN_HP_AFTER = 0.4

-- s: {
--   mode       "farm" | "laning" | "fight" | "push" | nil (the bot's situation)
--   hp, maxHp, mana, maxMana
--   spellCost  mana cost of the cheapest ready spell the hero cannot afford now (nil: none)
--   foes       a push has something to cast at: enemy heroes or lane creeps near (a push with nothing near does not
--              spend the ring on a spell it may not cast)
-- }
-- Returns the reason ("farm", "fight", "push") or nil.
function SoulRingRules.Why(s)
	if s == nil or s.maxHp == nil or s.maxHp <= 0 or s.hp == nil or s.mana == nil then
		return nil
	end
	local manaShare = (s.maxMana ~= nil and s.maxMana > 0) and s.mana / s.maxMana or 1
	if
		(s.mode == "farm" or s.mode == "laning")
		and s.hp / s.maxHp > SoulRingRules.FARM_HP
		and manaShare < SoulRingRules.MANA_SHORT
	then
		return "farm"
	end
	if s.mode == "fight" or (s.mode == "push" and s.foes) then
		local hpAfter = (s.hp - SoulRingRules.HP_COST) / s.maxHp
		if
			hpAfter >= SoulRingRules.MIN_HP_AFTER
			and s.spellCost ~= nil
			and s.mana < s.spellCost
			and s.mana + SoulRingRules.MANA_GAIN >= s.spellCost
		then
			return s.mode
		end
	end
	return nil
end

return SoulRingRules
