-- #15: bots/lib/systems/roshan_drop_rules.lua (who takes the Aegis: a core with a free main slot first, then KDA;
-- which item it puts aside). cand() leaves freeSlot unset: a full bag (the put-aside rank).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_drop_rules")
end

local function cand(id, kda, pos, dist, extra)
	local c = { id = id, kda = kda, pos = pos, dist = dist, alive = true, canTake = true, human = false }
	for key, value in pairs(extra or {}) do
		c[key] = value
	end
	return c
end

T.test("aegis rules: KDA is (kills + assists) / max(1, deaths)", function()
	local R = rules()
	T.near(R.Kda(4, 2, 6), 5, 1e-9, "10 / 2")
	T.near(R.Kda(3, 0, 1), 4, 1e-9, "no deaths counts as one")
	T.near(R.Kda(nil, nil, nil), 0, 1e-9, "nothing known")
end)

T.test("aegis rules: every bag full, a core first, then KDA, position, player ID", function()
	local R = rules()
	local support = cand(14, 6, 5, 300)
	local carry = cand(10, 3, 1, 2900)
	T.eq(R.AegisClaimer({ support, carry }).id, 14, "the carry is not at the pit (2900): the support at it")
	local lowerCore = cand(11, 2, 2, 700)
	local pick, why = R.AegisClaimer({ support, carry, lowerCore })
	T.eq(pick.id, 11, "a core at the pit before a support with a better KDA")
	T.eq(why, "put-aside", "why")
	T.eq(R.AegisClaimer({ cand(12, 4, 3, 500), cand(10, 2, 1, 700) }).id, 12, "both cores: the better KDA")
	T.eq(R.AegisClaimer({ cand(12, 2, 3, 500), cand(10, 2, 1, 700) }).id, 10, "same KDA, both cores: pos 1")
	T.eq(R.AegisClaimer({ cand(13, 2, 4, 500), cand(12, 2, 4, 700) }).id, 12, "all the same: lower player ID")
end)

T.test("aegis rules: a core with a free main slot first, then a support with one, then a full bag", function()
	local R = rules()
	-- Maintainer, 2026-12-03: "aegis to core first unless inventory full". Game 106, 22:10: Dark Willow (pos 5,
	-- KDA 9, all assists) took it over Viper (pos 2, KDA 5.5), both at the pit, and lost it 56 s later.
	local darkWillow = cand(14, 9, 5, 212, { freeSlot = true, hp = 0.86 })
	local viper = cand(11, 5.5, 2, 228, { freeSlot = true })
	local pick, why = R.AegisClaimer({ darkWillow, viper })
	T.eq(pick.id, 11, "game 106: Viper, the core with a free slot")
	T.eq(why, "core-free", "why")
	T.eq(R.PassedCoreFree({ darkWillow, viper }, pick, why), 0, "no core with a free slot passed over")
	pick, why = R.AegisClaimer({ darkWillow, cand(11, 5.5, 2, 228) })
	T.eq(pick.id, 14, "the core's bag is full: the support with a free slot, nothing put aside")
	T.eq(why, "support-free", "why")
	pick, why = R.AegisClaimer({ cand(14, 9, 5, 212), cand(11, 5.5, 2, 228), cand(12, 1, 3, 400) })
	T.eq(pick.id, 11, "every bag full: a core first, then KDA")
	T.eq(why, "put-aside", "why")
	pick = R.AegisClaimer({ cand(10, 1, 1, 300, { freeSlot = true }), cand(11, 5.5, 2, 228, { freeSlot = true }) })
	T.eq(pick.id, 11, "two cores with a free slot: the better KDA")
	pick = R.AegisClaimer({ cand(14, 9, 5, 212, { freeSlot = true }), cand(15, 2, 4, 228, { freeSlot = true }) })
	T.eq(pick.id, 14, "two supports with a free slot: the better KDA")
end)

T.test("aegis rules: the order applies inside a tier: a fit support beats a core not at the pit", function()
	local R = rules()
	local support = cand(14, 9, 5, 212, { freeSlot = true })
	local farCore = cand(11, 5.5, 2, 1500, { freeSlot = true })
	local pick, why = R.AegisClaimer({ support, farCore })
	T.eq(pick.id, 14, "the core is 1500 away: not fit")
	T.eq(why, "support-free", "why")
	T.eq(R.PassedCoreFree({ support, farCore }, pick, why), 0, "a core that is not fit is not counted")
	pick, why = R.AegisClaimer({ support, cand(11, 5.5, 2, 228, { freeSlot = true }) }, { current = 14 })
	T.eq(pick.id, 14, "a support's claim is kept when a core with a free slot arrives")
	T.eq(why, "kept", "why")
	T.eq(
		R.PassedCoreFree({ support, cand(11, 5.5, 2, 228, { freeSlot = true }) }, support, "support-free"),
		1,
		"a fit core with a free slot passed over is counted (a bug in the log)"
	)
	T.eq(
		R.PassedCoreFree({ support, cand(11, 5.5, 2, 228, { freeSlot = true }) }, support, "kept"),
		0,
		"not for a kept claim"
	)
end)

T.test("aegis rules: one claimer is kept until it is released", function()
	local R = rules()
	local first = cand(14, 2, 5, 800)
	local better = cand(10, 9, 1, 300)
	local pick, why = R.AegisClaimer({ first, better }, { current = 14 })
	T.eq(pick.id, 14, "a better KDA arriving does not take the claim over")
	T.eq(why, "kept", "why")
	pick = R.AegisClaimer({ cand(14, 2, 5, 800, { alive = false }), better }, { current = 14 })
	T.eq(pick.id, 10, "the claimer died: the next best")
	pick = R.AegisClaimer({ first, better }, { current = 14, excluded = { [14] = true } })
	T.eq(pick.id, 10, "a released claimer is skipped")
	pick = R.AegisClaimer({ cand(14, 2, 5, 7000), better }, { current = 14 })
	T.eq(pick.id, 10, "a claimer that walked out of range")
end)

T.test("aegis rules: nobody near that can take it, the next best by KDA does", function()
	local R = rules()
	local full = cand(10, 9, 1, 400, { canTake = false })
	local farAway = cand(11, 4, 2, 5200)
	local farther = cand(12, 1, 3, 4800)
	local pick, why = R.AegisClaimer({ full, farAway, farther })
	T.eq(pick.id, 11, "best KDA of the rest")
	T.eq(why, "far", "why")
	T.eq(R.AegisClaimer({ full, cand(13, 9, 1, 6500) }), nil, "nobody within 6000 either")
	local none, noneWhy = R.AegisClaimer({ full })
	T.eq(none, nil, "nobody at all")
	T.eq(noneWhy, "nobody", "why")
end)

T.test("aegis rules: a hero that can't stay at the pit is skipped when one that can is there", function()
	local R = rules()
	-- Game 084, 35:00: Lina (KDA 13) at 23% HP, retreating, 1091 from the Aegis; Lone Druid (KDA 10) 207 from it.
	local lina = cand(11, 13, 2, 1091, { hp = 0.23, retreating = true })
	local loneDruid = cand(12, 10, 1, 207, { hp = 0.96 })
	local pick, why = R.AegisClaimer({ lina, loneDruid })
	T.eq(pick.id, 12, "Lone Druid, who stands at it")
	T.eq(why, "put-aside", "why")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 300, { hp = 0.3 }), loneDruid }).id, 12, "under 35% HP")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 300, { retreating = true }), loneDruid }).id, 12, "retreating")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 1000), loneDruid }).id, 12, "further than 800")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 790, { hp = 0.35 }), loneDruid }).id, 11, "fit: the best KDA again")
end)

T.test("aegis rules: nobody fit, the one that can stay walks in, else the one that has to leave", function()
	local R = rules()
	local walking = cand(11, 2, 1, 1500)
	local leaving = cand(12, 9, 2, 200, { retreating = true })
	local pick, why = R.AegisClaimer({ walking, leaving })
	T.eq(pick.id, 11, "healthy and on the way beats retreating at the pit")
	T.eq(why, "walk", "why")
	pick, why = R.AegisClaimer({ leaving, cand(13, 3, 3, 400, { hp = 0.2 }) })
	T.eq(pick.id, 12, "only heroes that have to leave: still the best KDA, better than nobody")
	T.eq(why, "weak", "why")
end)

T.test("aegis rules: a claimer that has to leave hands over to a fit ally at once", function()
	local R = rules()
	local loneDruid = cand(12, 10, 1, 207, { hp = 0.96 })
	local pick, why, leaving = R.AegisClaimer(
		{ cand(11, 13, 2, 600, { retreating = true }), loneDruid, cand(13, 1, 5, 2000) },
		{ current = 11 }
	)
	T.eq(pick.id, 12, "the fit ally takes over")
	T.eq(why, "handover", "why")
	T.eq(leaving, "retreat", "the reason")
	pick, why, leaving = R.AegisClaimer({ cand(11, 13, 2, 600, { hp = 0.2 }), loneDruid }, { current = 11 })
	T.eq(pick.id, 12, "low HP")
	T.eq(why, "handover", "why")
	T.eq(leaving, "low-hp", "the reason")
	pick, why = R.AegisClaimer({ cand(11, 13, 2, 600, { hp = 0.3 }), loneDruid }, { current = 11 })
	T.eq(pick.id, 11, "hit once at the pit (30%, above 25%): kept, no flip")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer({ cand(11, 13, 2, 600, { retreating = true }), cand(13, 1, 5, 2000) }, { current = 11 })
	T.eq(pick.id, 11, "nobody fit to take over: kept")
	T.eq(why, "kept", "why")
	pick = R.AegisClaimer({ cand(11, 13, 2, 1500), loneDruid }, { current = 11 })
	T.eq(pick.id, 11, "a healthy claimer walking in keeps it, even with a fit ally closer")
	pick = R.AegisClaimer({ cand(11, 13, 2, 600, { retreating = true }), loneDruid }, {
		current = 11,
		excluded = { [12] = true },
	})
	T.eq(pick.id, 11, "a released ally is no successor")
end)

T.test("aegis rules: a human near gets the first go, then the bots", function()
	local R = rules()
	local human = cand(10, 1, 1, 500, { human = true })
	local bot = cand(11, 5, 2, 400)
	local pick, why = R.AegisClaimer({ human, bot }, { humanWait = true })
	T.eq(pick.id, 10, "the player first")
	T.eq(why, "human", "why")
	pick = R.AegisClaimer({ human, bot }, { humanWait = false, current = 10 })
	T.eq(pick.id, 11, "the wait is over: a bot takes it, the human claim is not kept")
end)

T.test("roshan room rules: the dearest items come back, what can't fit is let go", function()
	local R = rules()
	local wand, clarity = { name = "wand", cost = 460 }, { name = "clarity", cost = 50 }
	local wraith, staff = { name = "wraith", cost = 505 }, { name = "staff", cost = 900 }
	-- game 128: four items down, three backpack slots free
	local fetch, leave = R.FetchPlan({ wand, clarity, wraith, staff }, 3, {})
	T.eq(#fetch, 3, "three fit")
	T.eq(fetch[1].name .. "," .. fetch[2].name .. "," .. fetch[3].name, "staff,wraith,wand", "dearest first")
	T.eq(#leave, 1, "one is left")
	T.eq(leave[1].name, "clarity", "the cheapest")
	-- every slot full: a cheaper backpack item makes room (it is left instead), a dearer one does not
	fetch, leave = R.FetchPlan({ wand }, 0, { 50 })
	T.eq(#fetch, 1, "the Clarity in the backpack goes down for the wand")
	T.eq(#leave, 0, "nothing let go")
	fetch, leave = R.FetchPlan({ wand }, 0, { 900 })
	T.eq(#fetch, 0, "no room can be made")
	T.eq(leave[1].name, "wand", "the wand is let go")
	fetch, leave = R.FetchPlan({ wand }, 0, { 460 })
	T.eq(#leave, 1, "an equal cost keeps what is in the bag")
	fetch, leave = R.FetchPlan({}, 0, {})
	T.eq(#fetch + #leave, 0, "nothing waiting")
end)

T.test("aegis rules: the item put aside is the cheapest it can spare, a keep item only if it must", function()
	local R = rules()
	local function bag(list)
		local items = {}
		for slot, entry in ipairs(list) do
			items[#items + 1] = { slot = slot - 1, name = entry[1], cost = entry[2], keep = entry[3] }
		end
		return items
	end
	-- Maintainer: "they had cheap item like wraith band".
	local aside = R.AsideItem(bag({
		{ "item_power_treads", 1400 },
		{ "item_wraith_band", 505 },
		{ "item_black_king_bar", 4050, true },
		{ "item_octarine_core", 4800 },
		{ "item_desolator", 3500 },
		{ "item_satanic", 5050 },
	}))
	T.eq(aside.name, "item_wraith_band", "the cheapest")
	aside = R.AsideItem(bag({
		{ "item_power_treads", 1400 },
		{ "item_octarine_core", 4800 },
		{ "item_black_king_bar", 4050, true },
		{ "item_desolator", 3500 },
		{ "item_satanic", 5050 },
		{ "item_butterfly", 5450 },
	}))
	T.eq(aside.name, "item_power_treads", "even the boots")
	aside = R.AsideItem(bag({
		{ "item_eldwurms_edda", 0 },
		{ "item_black_king_bar", 4050, true },
		{ "item_gem", 900, true },
		{ "item_ward_observer", 0, true },
		{ "item_grisgris", 0 },
		{ "item_black_grimoire", 0 },
	}))
	T.eq(aside.name, "item_ward_observer", "only keep items left: the cheapest one, never an undroppable one")
	T.eq(
		R.AsideItem(bag({ { "item_eldwurms_edda", 0 }, { "item_grisgris", 0 } })),
		nil,
		"a free main slot: nothing to put aside"
	)
end)
