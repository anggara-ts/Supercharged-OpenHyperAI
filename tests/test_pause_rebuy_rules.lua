-- bots/lib/systems/pause_rebuy_rules.lua (#613): which items a game pause bought that a bot sells back.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_necrolyte" })
	return require(GetScriptDirectory() .. "/lib/systems/pause_rebuy_rules")
end

T.test("pause rebuy: a second pair of Boots is sold while a pair or an upgrade is owned", function()
	local R = load()
	-- Game 276, 19:26: Necrophos held Boots (bought t=244) and got a second pair in the pause.
	T.eq(R.Verdict("item_boots", { held = { item_boots = 1 } }), "sell")
	T.eq(select(2, R.Verdict("item_boots", { held = { item_boots = 1 } })), "boots-owned")
	-- Game 088: Sven's Power Treads, Wraith King's Phase Boots, then plain Boots in the stash.
	T.eq(R.Verdict("item_boots", { held = { item_power_treads = 1 } }), "sell")
	T.eq(R.Verdict("item_boots", { held = { item_phase_boots = 1 } }), "sell")
	T.eq(R.Verdict("item_boots", { held = { item_travel_boots = 1 } }), "sell")
	-- Power Treads still being built from the held pair: the pair it needs is already there.
	T.eq(R.Verdict("item_boots", { held = { item_boots = 1 }, planNeeds = { item_boots = 1 } }), "sell")
end)

T.test("pause rebuy: Boots are kept when they are the first pair or the build turns them into something", function()
	local R = load()
	local verdict, why = R.Verdict("item_boots", { held = { item_magic_wand = 1 } })
	T.eq(verdict, "keep")
	T.eq(why, "first-boots")
	-- Power Treads held, Boots of Travel still to build: that plain pair is used.
	verdict, why = R.Verdict("item_boots", { held = { item_power_treads = 1 }, planNeeds = { item_boots = 1 } })
	T.eq(verdict, "keep")
	T.eq(why, "build-needs")
end)

T.test("pause rebuy: a starting item is sold after the laning stage, kept during it", function()
	local R = load()
	-- Game 276, 19:26 (laning over): Earthshaker's and Sniper's Tango.
	local verdict, why = R.Verdict("item_tango", { held = {}, laning = false })
	T.eq(verdict, "sell")
	T.eq(why, "starting-item")
	T.eq(R.Verdict("item_flask", { laning = false }), "sell")
	T.eq(R.Verdict("item_clarity", { laning = false }), "sell")
	-- Game 092, 3:16: a Tango in the laning stage is kept.
	verdict, why = R.Verdict("item_tango", { laning = true })
	T.eq(verdict, "keep")
	T.eq(why, "laning")
	-- Branches that the rest of the build is made from (a Magic Wand still to buy) are kept.
	verdict, why = R.Verdict("item_branches", { laning = false, planNeeds = { item_branches = 1 } })
	T.eq(verdict, "keep")
	T.eq(why, "build-needs")
end)

T.test("pause rebuy: a TP is sold only when one was held before the pause", function()
	local R = load()
	T.eq(R.Verdict("item_tpscroll", { held = { item_tpscroll = 1 } }), "sell")
	local verdict, why = R.Verdict("item_tpscroll", { held = {} })
	T.eq(verdict, "keep")
	T.eq(why, "no-tp")
end)

T.test("pause rebuy: other items are kept", function()
	local R = load()
	-- Game 091: Zeus' Mantle and Circlet (a Null Talisman rebuilt); not limited (#613 plan).
	local verdict, why = R.Verdict("item_mantle", { held = {}, laning = false })
	T.eq(verdict, "keep")
	T.eq(why, "not-limited")
end)

T.test("pause rebuy: only the items the pause's gold drop pays for count as its buys", function()
	local R = load()
	local cost = { boots = 500, tango = 90, clarity = 50 }
	local function costOf(name)
		return cost[name]
	end
	-- Game 276: Necrophos' gold 1253 -> 665 (588 spent) for Boots and a Tango.
	local paid, left = R.Paid({ "boots", "tango" }, 588 + R.GOLD_SLACK, costOf)
	T.eq(#paid, 2)
	T.eq(paid[1].name, "boots")
	T.eq(left, 588 + R.GOLD_SLACK - 590)
	-- Nothing spent (gold went up by 2): a delivered Clarity is not a buy.
	paid = R.Paid({ "clarity" }, -2 + R.GOLD_SLACK, costOf)
	T.eq(#paid, 0)
	-- An item with no cost (unknown) is never a buy.
	paid = R.Paid({ "unknown" }, 1000, costOf)
	T.eq(#paid, 0)
end)

T.test("pause rebuy: from level 18 a second TP is kept (the TP restock keeps two then)", function()
	local R = load()
	local verdict, why = R.Verdict("item_tpscroll", { held = { item_tpscroll = 1 }, level = 18 })
	T.eq(verdict, "keep")
	T.eq(why, "tp-late")
	T.eq(R.Verdict("item_tpscroll", { held = { item_tpscroll = 2 }, level = 20 }), "sell")
	T.eq(R.Verdict("item_tpscroll", { held = { item_tpscroll = 1 }, level = 17 }), "sell")
end)

T.test("pause rebuy: items are looked for while the pause's spend is unmatched, for at most WINDOW_MAX", function()
	local R = load()
	T.eq(R.Judging(1170, 1167, 588 + R.GOLD_SLACK), true, "Necrophos: nothing seen yet")
	T.eq(R.Judging(1170, 1167, 28), false, "Boots and Tango matched the 588 spent")
	T.eq(R.Judging(1167 + R.WINDOW_MAX + 1, 1167, 500), false, "too long after the resume")
	T.eq(R.Judging(1167, 1167, 2 + R.GOLD_SLACK), false, "nothing spent")
end)

T.test("pause rebuy: a sale counts only with the gold back (a courier take is not a sale)", function()
	local R = load()
	T.eq(R.Sold(2, 1, 665, 915, 500), true, "Boots sold for half")
	T.eq(R.Sold(1, 0, 322, 322, 90), false, "the courier took the Tango")
	T.eq(R.Sold(1, 1, 322, 367, 90), false, "still there")
end)

T.test(
	"pause rebuy: live game a1bff8d Dazzle, pause-bought Branches are sold unless the rest of the build needs them",
	function()
		local R = load()
		-- t=2030 / t=2109: his Magic Wand went into the Holy Locket at t=1854; the rest of the build (Glimmer Cape,
		-- Headdress, Force Staff, ...) has no Branches, so the PlanNeeds count is 0 and the pause's Branches go.
		local verdict, why =
			R.Verdict("item_branches", { held = {}, laning = false, planNeeds = { item_glimmer_cape = 1 } })
		T.eq(verdict, "sell")
		T.eq(why, "starting-item")
		-- The same pause buy while a Magic Wand is still to build (two Branches in it) is kept.
		verdict, why = R.Verdict(
			"item_branches",
			{ held = { item_branches = 1 }, laning = false, planNeeds = { item_branches = 2 } }
		)
		T.eq(verdict, "keep")
		T.eq(why, "build-needs")
		-- With the plan unknown (no planNeeds) the Crown and the Magic Stick are not refused.
		T.eq(R.Verdict("item_crown", { laning = false }), "keep")
		T.eq(R.Verdict("item_magic_stick", { laning = false }), "keep")
	end
)

T.test("pause rebuy: the gave-up line says why a refused item was left alone", function()
	local R = load()
	-- Live game a1bff8d, t=1937: Dazzle's Blood Grenade had left the bag (held=0 of=1), his Mango never saw a shop.
	T.eq(R.GiveUpReason(0, 1, 0), "gone")
	T.eq(R.GiveUpReason(1, 1, 0), "no-shop")
	T.eq(R.GiveUpReason(1, 1, nil), "no-shop", "nothing counted yet")
	-- At a shop, and the sale did not go through.
	T.eq(R.GiveUpReason(1, 1, 3), "sale-failed")
	-- Two copies when judged (one held before the pause), one left: gone, not no-shop.
	T.eq(R.GiveUpReason(1, 2, 0), "gone")
end)

T.test("pause rebuy: a pause-bought part the rest of the build is not made from is sold (game 339)", function()
	local R = load()
	-- Maintainer, 2026-12-31 (#679): "agree to all defaults". Dazzle after his Holy Locket (t=1854): the plan is
	-- Glimmer Cape (Shadow Amulet, Cloak, recipe) and on; the pauses bought a Crown (t=2025), a Magic Stick (t=2134)
	-- and the wand recipe (t=2373).
	local dazzlePlan = { item_shadow_amulet = 1, item_cloak = 1, item_recipe_glimmer_cape = 1, item_ring_of_regen = 1 }
	for _, name in ipairs({ "item_crown", "item_magic_stick", "item_recipe_magic_wand" }) do
		local verdict, why =
			R.Verdict(name, { held = { item_holy_locket = 1 }, laning = false, planNeeds = dazzlePlan })
		T.eq(verdict, "sell", name)
		T.eq(why, "not-in-plan", name)
	end
	-- Earthshaker (t=1729, t=2109), building Kaya with Arcane Boots owned: the Belt of Strength and the Gloves.
	local shakerPlan = { item_staff_of_wizardry = 1, item_recipe_kaya = 1 }
	for _, name in ipairs({ "item_belt_of_strength", "item_gloves" }) do
		local verdict, why =
			R.Verdict(name, { held = { item_arcane_boots = 1 }, laning = false, planNeeds = shakerPlan })
		T.eq(verdict, "sell", name)
		T.eq(why, "not-in-plan", name)
	end
	-- A part the build is made from stays (the Shadow Amulet for the Glimmer Cape), in the laning stage too.
	local verdict, why = R.Verdict("item_shadow_amulet", { laning = true, planNeeds = dazzlePlan })
	T.eq(verdict, "keep")
	T.eq(why, "build-needs")
end)

T.test("pause rebuy: not-in-plan spares finished items, our own non-build buys and an unknown plan", function()
	local R = load()
	local plan = { item_staff_of_wizardry = 1 }
	T.eq(select(2, R.Verdict("item_magic_wand", { planNeeds = plan, composite = true })), "not-limited")
	for _, name in ipairs({ "item_ward_observer", "item_ward_sentry", "item_dust", "item_smoke_of_deceit", "item_gem" }) do
		T.eq(R.Verdict(name, { planNeeds = plan }), "keep", name)
	end
	T.eq(R.Verdict("item_aghanims_shard", { planNeeds = plan }), "keep")
	-- planNeeds nil: the plan could not be read whole (pause_rebuy.lua PlanNeeds), so a part is kept.
	T.eq(select(2, R.Verdict("item_crown", { laning = false })), "not-limited")
	-- The earlier limits still decide their own items: a TP held, a starting item, Boots.
	T.eq(select(2, R.Verdict("item_tpscroll", { held = {}, planNeeds = plan })), "no-tp")
	T.eq(select(2, R.Verdict("item_tango", { laning = false, planNeeds = plan })), "starting-item")
end)

T.test("pause rebuy: the courier waits COURIER_WAIT s after a pause", function()
	local R = load()
	T.eq(R.COURIER_WAIT, 3)
	T.eq(R.CourierWaits(2025, nil), false, "no pause")
	T.eq(R.CourierWaits(2025, 2028), true)
	T.eq(R.CourierWaits(2027.9, 2028), true)
	T.eq(R.CourierWaits(2028, 2028), false, "the wait is over")
end)
