-- Urn of Shadows / Spirit Vessel heal target (#323). Pure functions for ability_item_usage_generic.lua.
--
-- Game 097, 15:40-15:46 (maintainer: "earth spirit used urn to disruptor instead of himself that has lower hp"): the
-- heal picked the ally with the lowest raw HP among allies not hit by a hero in the last 3.1s (the heal breaks on
-- hero damage). Earth Spirit, at 34% and falling, had just been hit, so the charge went to the healthier Disruptor.
-- Now: compare HP as a fraction, and keep the charge while the neediest ally waits out his 3.1s, unless the other
-- ally is nearly as low.
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local UrnRules = {}

-- #15: the cast range of the Urn family, from the generated game values (scripts/npc/items.txt:
-- item_urn_of_shadows AbilityCastRange 750, item_spirit_vessel AbilityCastRange 750,
-- item_essence_distiller AbilityCastRange 850). The rule used 950 for all three, so a bot started a cast from up to
-- 200 too far and walked in. Fallback when the table has no entry: these values.
UrnRules.CAST_RANGE_FALLBACK = {
	item_urn_of_shadows = 750,
	item_spirit_vessel = 750,
	item_essence_distiller = 850,
}

-- The base cast range of an Urn family item (Aether Lens not included; the caller adds its bonus).
function UrnRules.CastRange(itemName)
	return GameValues.ItemCastRange(itemName) or UrnRules.CAST_RANGE_FALLBACK[itemName] or 750
end

-- Hold the charge for a waiting ally under this HP fraction...
UrnRules.HOLD_UNDER = 0.5
-- ...unless the ally who can take it now is within this much of him.
UrnRules.HOLD_MARGIN = 0.15

-- allies: { { name =, hp = fraction, ok = can take the heal now, why = reason it can't (nil when ok) } }.
-- Only allies that pass the hard checks (range, missing HP, not healing already) are listed; `why` is the soft
-- reason, "hit" (recent hero damage) or "enemies" (enemy heroes near the holder).
-- Returns target (an entry or nil), why ("lowest" | "hold:<name>" | "none"), skipped ("name:why,..." or "-").
function UrnRules.PickHeal(allies)
	local best, neediest = nil, nil
	local skipped = {}
	for _, ally in ipairs(allies or {}) do
		if ally.ok then
			if best == nil or ally.hp < best.hp then
				best = ally
			end
		else
			skipped[#skipped + 1] = string.format("%s:%s", tostring(ally.name), tostring(ally.why))
			if ally.why == "hit" and (neediest == nil or ally.hp < neediest.hp) then
				neediest = ally
			end
		end
	end
	local skippedText = #skipped > 0 and table.concat(skipped, ",") or "-"
	if
		neediest ~= nil
		and neediest.hp < UrnRules.HOLD_UNDER
		and (best == nil or best.hp > neediest.hp + UrnRules.HOLD_MARGIN)
	then
		return nil, "hold:" .. tostring(neediest.name), skippedText
	end
	if best == nil then
		return nil, "none", skippedText
	end
	return best, "lowest", skippedText
end

return UrnRules
