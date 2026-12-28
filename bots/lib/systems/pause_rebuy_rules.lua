-- Shared bot system: which items a game pause bought that a bot sells back (#613). Pure: tests/test_pause_rebuy_rules.lua.
-- The caller (bots/lib/systems/pause_rebuy.lua) reads the game; this file only decides.
--
-- Maintainer, 2026-12-28 (goodnight report question 15): "this is a known bug, when paused some bots may rebuy early
-- item. ... probably we need to put in limitation." The limits (fix plan for #613):
--   - no second pair of Boots while a pair (or an upgrade of it) is owned, unless the rest of the build still turns
--     another plain pair into something (Boots of Travel next to Power Treads);
--   - no starting item rebought after the laning stage (Tango, Healing Salve, Clarity and the other starting
--     consumables and Branches), unless the rest of the build is made from it;
--   - no TP beyond the one kept (a TP bought while one is held).
-- Anything else a pause buys is kept and logged (verdict=keep why=not-limited).
local Rules = {}

-- Every boots item: the plain pair and what it is built into.
Rules.BOOTS = {
	item_boots = true,
	item_phase_boots = true,
	item_power_treads = true,
	item_arcane_boots = true,
	item_tranquil_boots = true,
	item_travel_boots = true,
	item_travel_boots_2 = true,
	item_guardian_greaves = true,
	item_boots_of_bearing = true,
}

-- Starting items that a bot does not want back after the laning stage.
Rules.STARTING = {
	item_tango = true,
	item_flask = true,
	item_clarity = true,
	item_faerie_fire = true,
	item_enchanted_mango = true,
	item_blood_grenade = true,
	item_branches = true,
}

-- A pause buy's gold drop may fall a little short of its cost (passive income between the last think before the pause
-- and the first one after it). Small, so a courier delivery (no gold spent) is not read as a buy.
Rules.GOLD_SLACK = 30
-- Seconds of game time after the resume in which new items count as the pause's buys (the courier may hold them a
-- moment: game 276, Necrophos' Boots and Tango showed up 3 s after the resume).
Rules.WINDOW = 15
-- A refused item in the bag waits this long for a shop visit, then it is left alone.
Rules.GIVE_UP = 180
-- A sale that did not go through is tried again after this many seconds.
Rules.RETRY = 30

-- name: the new item ("item_boots"). c.held: item name -> count before the pause. c.laning: the bot is in its laning
-- stage. c.planNeeds: basic item name -> how many the rest of the build is made from. Returns "sell" | "keep", why.
function Rules.Verdict(name, c)
	c = c or {}
	local held = c.held or {}
	local needs = c.planNeeds or {}
	if name == "item_boots" then
		local owned = false
		for boots in pairs(Rules.BOOTS) do
			if (held[boots] or 0) > 0 then
				owned = true
				break
			end
		end
		if not owned then
			return "keep", "first-boots"
		end
		if (needs.item_boots or 0) > (held.item_boots or 0) then
			return "keep", "build-needs"
		end
		return "sell", "boots-owned"
	end
	if name == "item_tpscroll" then
		if (held.item_tpscroll or 0) > 0 then
			return "sell", "tp-held"
		end
		return "keep", "no-tp"
	end
	if Rules.STARTING[name] then
		if c.laning then
			return "keep", "laning"
		end
		if (needs[name] or 0) > 0 then
			return "keep", "build-needs"
		end
		return "sell", "starting-item"
	end
	return "keep", "not-limited"
end

-- The new items the pause's gold drop pays for: in list order, each one whose cost fits in what is left of the budget
-- (gold spent over the pause + GOLD_SLACK). An item that costs nothing or does not fit is a delivery or a pickup, not a
-- buy. added: item names; costOf(name): its cost. Returns the paid ones ({ name =, cost = }) and the budget left.
function Rules.Paid(added, budget, costOf)
	local paid = {}
	budget = budget or 0
	for _, name in ipairs(added or {}) do
		local cost = costOf(name) or 0
		if cost > 0 and cost <= budget then
			budget = budget - cost
			paid[#paid + 1] = { name = name, cost = cost }
		end
	end
	return paid, budget
end

return Rules
