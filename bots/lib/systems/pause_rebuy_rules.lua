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
-- Maintainer, 2026-12-31 (#613/#679, "agree to all defaults"): also no part (a basic item or a recipe) that the rest
-- of the build is not made from (why=not-in-plan). No script line buys during a pause, so a pause-bought part with
-- plan=0 is never one our build asked for. Game 339 (live, a1bff8d): the pauses rebuilt whole items from parts, and
-- the guard left them: Dazzle's Crown (450), Magic Stick (200) and wand recipe (150) after his Holy Locket was done;
-- Earthshaker's Belt of Strength (450) and Gloves (450), Power Treads parts, with Arcane Boots owned.
-- Anything else a pause buys (a finished item, wards, Dust, Smoke, Gem, Shard, or a part the build needs) is kept
-- and logged (verdict=keep why=not-limited | build-needs).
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

-- Items our own buy rules get outside the item build (support wards and Dust, Smoke, the Gem, the Shard; the TP has its
-- own rule above; item_purchase_generic.lua): a pause buy of one is kept even when the build list does not name it.
Rules.PLAN_FREE = {
	item_ward_observer = true,
	item_ward_sentry = true,
	item_ward_dispenser = true,
	item_dust = true,
	item_smoke_of_deceit = true,
	item_gem = true,
	item_aghanims_shard = true,
	item_tpscroll = true,
}

-- After a pause the courier waits this many seconds of game time before it takes the stash, so a refused item is sold
-- from the stash first (maintainer, 2026-12-31: "agree to all defaults", about 3 s). Game 339: a stash sale works away
-- from a shop and gave the full cost back (t=1141, Dazzle and Earthshaker +92 / +91 for a 90-gold Tango at the bot
-- T2; t=1730, Earthshaker +502 for 500-gold Boots), while the courier had taken Dazzle's Grenade and Mango at the
-- resume (t=1728) and his Crown and Branches (t=2025) before the guard saw them.
Rules.COURIER_WAIT = 3

-- True while the courier waits after a pause. now: game time; waitUntil: the end of the wait, or nil.
function Rules.CourierWaits(now, waitUntil)
	return waitUntil ~= nil and now < waitUntil
end

-- A pause buy's gold drop may fall a little short of its cost (passive income between the last think before the pause
-- and the first one after it). Small, so a courier delivery (no gold spent) is not read as a buy.
Rules.GOLD_SLACK = 30
-- New items count as the pause's buys for up to WINDOW_MAX seconds of game time after the resume, while at least
-- MIN_UNMATCHED of the gold the pause spent is not matched by an item yet. The courier may carry them a while: game 276,
-- Necrophos' Boots and Tango came 3 s after the resume, Sniper's Tango 12 s; games 088-089, 9 to 33 s from take to
-- arrived.
Rules.WINDOW_MAX = 60
Rules.MIN_UNMATCHED = 20
-- A gold drop of this much between two purchase thinks is a script buy: the new items of that think are the script's.
Rules.FRESH_DROP = 20
-- A sale counts as done when the item left and the gold rose by this share of its cost (a sale gives back at least
-- half; an item the courier took gives nothing).
Rules.SOLD_SHARE = 0.4
-- A refused item in the bag waits this long for a shop visit, then it is left alone.
Rules.GIVE_UP = 180
-- A sale that did not go through is tried again after this many seconds.
Rules.RETRY = 30

-- name: the new item ("item_boots"). c.held: item name -> count before the pause. c.laning: the bot is in its laning
-- stage. c.planNeeds: basic item name -> how many the rest of the build is made from. c.level: hero level. Returns
-- "sell" | "keep", why.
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
		-- From level 18 the TP restock keeps two (item_purchase_generic.lua: buys while charges <= 1 at level 18+).
		local keep = (c.level or 0) >= 18 and 2 or 1
		if (held.item_tpscroll or 0) >= keep then
			return "sell", "tp-held"
		end
		return "keep", keep == 2 and "tp-late" or "no-tp"
	end
	-- Live game a1bff8d (t=2030, t=2109): Dazzle's two Branches were sold as starting items. Both were pause buys (gold
	-- 609 -> 106 for a Crown and Branches, 74 -> 21 for Branches, no script buy line), and the rest of his build
	-- (Glimmer Cape, Headdress, Force Staff, Guardian Greaves, ...) has no Branches: his Magic Wand went into the Holy
	-- Locket at t=1854. The Magic Stick (t=2134) and the wand recipe (t=2373) were pause buys too, not a script rebuild,
	-- so the sale was right; `plan=` on the pause-rebuy line shows the count the rest of the build needs.
	if Rules.STARTING[name] then
		if c.laning then
			return "keep", "laning"
		end
		if (needs[name] or 0) > 0 then
			return "keep", "build-needs"
		end
		return "sell", "starting-item"
	end
	-- c.planNeeds unset: the plan is not known, so nothing is refused for it. c.composite: the item is built from parts
	-- (a finished item), which a pause buy does not refuse.
	if c.planNeeds ~= nil and not c.composite and not Rules.PLAN_FREE[name] then
		if (needs[name] or 0) > 0 then
			return "keep", "build-needs"
		end
		return "sell", "not-in-plan"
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

-- True while new items may still be the pause's buys: within WINDOW_MAX of the resume and some of the pause's spend not
-- matched yet. budget: what Paid left (unmatched spend + GOLD_SLACK).
function Rules.Judging(now, resumeAt, budget)
	return now <= resumeAt + Rules.WINDOW_MAX and (budget or 0) - Rules.GOLD_SLACK >= Rules.MIN_UNMATCHED
end

-- A sell order went through: one copy fewer and the gold up by SOLD_SHARE of the cost. A copy that left without the
-- gold (the courier took it) is not sold.
function Rules.Sold(countBefore, countNow, goldBefore, goldNow, cost)
	return countNow < countBefore and goldNow - goldBefore >= Rules.SOLD_SHARE * (cost or 0)
end

-- Why a refused item is left alone after GIVE_UP, for the gave-up line. countNow / countJudged: the copies held now and
-- when it was judged; shopThinks: the thinks the bot stood at a shop while it held the copy. "gone": fewer copies than
-- judged (used, dropped, or still on the courier); "no-shop": never at a shop (a copy in the bag sells only at one);
-- "sale-failed": at a shop, but no sale went through (the line's fails= counts them).
-- Live game a1bff8d (t=1937): Dazzle's Blood Grenade left the bag a second after it arrived (gone), his Mango stayed in
-- a main slot with the fountain 5000-7600 away for the 180 s (no-shop).
function Rules.GiveUpReason(countNow, countJudged, shopThinks)
	if (countNow or 0) < (countJudged or 0) then
		return "gone"
	end
	if (shopThinks or 0) <= 0 then
		return "no-shop"
	end
	return "sale-failed"
end

return Rules
