-- When a bot eats its Cheese in a fight (#15, game 244). Pure, no bot API calls (tests/test_cheese_rules.lua).
-- 7.42 scripts/npc/items.txt, item_cheese: DOTA_ABILITY_BEHAVIOR_IMMEDIATE | NO_TARGET, health_restore 2500,
-- mana_restore 1500, AbilityCooldown 40, one charge, no ItemCanBeUsedWithoutInventory (a main slot only).
-- Game 244: Bloodseeker took a Cheese at t=3143 (`room taken cheese ... slot=5`), read hp=0.33 with 23% of his HP lost
-- in the last second at t=3154 (`burst-would ... lost1s=0.23`, `last-will-none ... ttd=0.79`) and died at t=3156
-- with it unused: the old rule needed hp < 0.2 (or < 0.4 with mana < 0.4), and then only while going on someone with a
-- target in range or retreating. The Cheese is now eaten in any mode when:
--   burst:  the HP lost in the last second (the measured loss rate) leaves under BURST_TTD seconds to live, at
--           BURST_MAX_HP or less (above it most of the 2500 heal would be wasted);
--   low-hp: under LOW_HP with damage from a hero in the last HIT_WINDOW seconds.
-- The values are judgement values, not game data.
local CheeseRules = {}

CheeseRules.BURST_TTD = 1.5
CheeseRules.BURST_MAX_HP = 0.6
CheeseRules.LOW_HP = 0.35
CheeseRules.HIT_WINDOW = 2.0

-- o: { hp (0-1), ttd (seconds to live at the measured loss rate; nil: not read), hitByHero (bool) }.
-- Returns "burst" | "low-hp" | nil.
function CheeseRules.UseWhy(o)
	o = o or {}
	local hp = o.hp or 1
	if o.ttd ~= nil and o.ttd < CheeseRules.BURST_TTD and hp <= CheeseRules.BURST_MAX_HP then
		return "burst"
	end
	if hp < CheeseRules.LOW_HP and o.hitByHero then
		return "low-hp"
	end
	return nil
end

return CheeseRules
