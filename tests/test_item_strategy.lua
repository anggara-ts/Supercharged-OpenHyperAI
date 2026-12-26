-- bots/lib/systems/item_strategy.lua (#15, game 101): one copy of each team item per team, given to one bot by
-- position; the starting parts bought only for a team item that left the list go with it. Also the low-mana Clarity
-- rule (mana_rules.lua) and the lane observer push rule (lane_ward_rules.lua).
local T = ...
local Stub = T.stub

local function load(name)
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 2 })
	return require(GetScriptDirectory() .. "/lib/systems/" .. name)
end

-- Recipes as the game file gives them (tools/item-builds/items.json), enough for these lists.
local PARTS = {
	item_urn_of_shadows = { "item_sobi_mask", "item_ring_of_protection", "item_circlet", "item_recipe_urn_of_shadows" },
	item_spirit_vessel = { "item_urn_of_shadows", "item_diadem", "item_recipe_spirit_vessel" },
	item_mekansm = { "item_headdress", "item_chainmail", "item_recipe_mekansm" },
	item_headdress = { "item_ring_of_regen", "item_recipe_headdress" },
	item_wraith_band = { "item_slippers", "item_circlet", "item_recipe_wraith_band" },
	item_magic_wand = { "item_magic_stick", "item_branches", "item_branches", "item_recipe_magic_wand" },
	item_bracer = { "item_circlet", "item_gauntlets", "item_recipe_bracer" },
	item_null_talisman = { "item_circlet", "item_mantle", "item_recipe_null_talisman" },
	item_guardian_greaves = { "item_arcane_boots", "item_mekansm", "item_recipe_guardian_greaves" },
	item_arcane_boots = { "item_boots", "item_ring_of_basilius", "item_wizard_hat", "item_recipe_arcane_boots" },
	item_holy_locket = { "item_magic_wand", "item_crown", "item_recipe_holy_locket" },
	item_ancient_janggo = { "item_headdress", "item_belt_of_strength", "item_wind_lace", "item_recipe_ancient_janggo" },
}
local function partsOf(name)
	return PARTS[name]
end

local function team(humans)
	local members = {}
	for slot = 1, 5 do
		members[slot] = { id = 100 + slot, name = "npc_dota_hero_ally" .. slot, pos = slot, idx = slot, isBot = true }
	end
	for _, slot in ipairs(humans or {}) do
		members[slot].isBot = false
	end
	return members
end

local function indexOf(list, itemName)
	for index, name in ipairs(list) do
		if name == itemName then
			return index
		end
	end
	return nil
end

local function has(list, itemName)
	return indexOf(list, itemName) ~= nil
end

T.test("team items: Urn to pos 4, Mekansm to pos 5, Pipe and Crimson to pos 3", function()
	local S = load("item_strategy")
	local owners = S.PlanOwners(team(), {})
	T.eq(owners.urn, 104, "urn")
	T.eq(owners.mek, 105, "mek")
	T.eq(owners.pipe, 103, "pipe")
	T.eq(owners.crimson, 103, "crimson")
	T.eq(owners.vlad, nil, "Vladmir's is not a team item")
end)

T.test("team items: a human at the position passes the item to the next one", function()
	local S = load("item_strategy")
	local owners = S.PlanOwners(team({ 4 }), {})
	T.eq(owners.urn, 105, "pos 4 human: the Urn goes to pos 5")
	T.eq(owners.mek, 105, "mek stays with pos 5")
	owners = S.PlanOwners(team({ 4, 5 }), {})
	T.eq(owners.urn, nil, "both supports human: no bot buys the Urn")
	T.eq(owners.mek, nil, "both supports human: no bot buys Mekansm")
	owners = S.PlanOwners(team({ 3 }), {})
	T.eq(owners.pipe, 104, "pos 3 human: Pipe to pos 4")
end)

T.test("team items: a hero whose pin forbids Mekansm passes it on", function()
	local S = load("item_strategy")
	local members = team()
	members[5].name = "npc_dota_hero_night_stalker"
	T.eq(S.PlanOwners(members, {}).mek, 104, "Night Stalker pos 5: Mekansm to pos 4")
end)

-- #592 (maintainer, 2026-12-27): "early items -> null tallisman -> basic shoe -> power thread -> urn -> orchid ->
-- bloodthorn". A mid Invoker owns the team's Urn (item_strategy.lua CLAIMS); elsewhere, or as a human, he does not.
T.test("team items: a mid Invoker bot claims the Urn ahead of the supports", function()
	local S = load("item_strategy")
	for _, pos in ipairs({ 1, 2 }) do
		local members = team()
		members[pos].name = "npc_dota_hero_invoker"
		local owners = S.PlanOwners(members, {})
		T.eq(owners.urn, 100 + pos, "Invoker pos " .. pos .. " owns the Urn")
		T.eq(owners.mek, 105, "Mekansm stays with pos 5")
	end
	for _, pos in ipairs({ 3, 4, 5 }) do
		local members = team()
		members[pos].name = "npc_dota_hero_invoker"
		T.eq(S.PlanOwners(members, {}).urn, 104, "Invoker pos " .. pos .. ": the Urn by position as before")
	end
	local members = team({ 2 })
	members[2].name = "npc_dota_hero_invoker"
	T.eq(S.PlanOwners(members, {}).urn, 104, "a human Invoker: the Urn stays with pos 4")
end)

T.test("the mid Invoker's Urn goes right after his Power Treads, before Orchid; pos 4 loses its Vessel", function()
	local S = load("item_strategy")
	local list = {
		"item_tango",
		"item_null_talisman",
		"item_magic_wand",
		"item_power_treads",
		"item_orchid",
		"item_bloodthorn",
		"item_travel_boots",
	}
	local owners = { urn = 102, mek = 105 }
	local out, stripped, inserted, _, _, _, after = S.ApplyPlan(list, 102, nil, owners, partsOf, { items = {} })
	T.eq(
		table.concat(out, ","),
		"item_tango,item_null_talisman,item_magic_wand,item_power_treads,item_urn_of_shadows,item_orchid,"
			.. "item_bloodthorn,item_travel_boots"
	)
	T.eq(after.item_urn_of_shadows, "item_power_treads", "insertedAfter= for the log")
	T.eq(table.concat(inserted, ","), "item_urn_of_shadows")
	T.eq(#stripped, 0, "nothing stripped")
	-- The pos 4 support of that team: no Urn and no Spirit Vessel.
	out = S.ApplyPlan(
		{ "item_tango", "item_tranquil_boots", "item_spirit_vessel", "item_blink" },
		104,
		nil,
		owners,
		partsOf
	)
	T.ok(not has(out, "item_urn_of_shadows") and not has(out, "item_spirit_vessel"), "pos 4 leaves it to Invoker")
end)

-- Every claim has the build pin that goes with it (tools/item-builds/pins.json), and the pin does not forbid the item.
T.test("every hero that claims a team item has a build pin at those positions", function()
	local S = load("item_strategy")
	local json = assert(loadstring(T.read("bots/lib/vendor/json.lua"), "json"))()
	local pins = json.decode(T.read("tools/item-builds/pins.json")).pins
	local familyOf = {}
	for _, family in ipairs(S.TEAM_FAMILIES) do
		familyOf[family.key] = family
	end
	for heroName, claims in pairs(S.CLAIMS) do
		local hero = string.gsub(heroName, "^npc_dota_hero_", "")
		for key, positions in pairs(claims) do
			T.ok(familyOf[key] ~= nil, heroName .. ": " .. key .. " is a team-item family")
			for _, pos in ipairs(positions) do
				local pinned = false
				for _, pin in ipairs(pins) do
					-- A pin that names the position (not one for every position, like Invoker's Scepter pin).
					local named = false
					for _, other in ipairs(pin.pos or {}) do
						named = named or other == pos
					end
					if pin.hero == hero and (named or pin.pos == nil) then
						pinned = pinned or named
						for _, name in ipairs(pin.forbid or {}) do
							for _, item in ipairs(familyOf[key].items) do
								T.ok(name ~= item, heroName .. " pos " .. pos .. ": a pin forbids " .. item)
							end
						end
					end
				end
				T.ok(pinned, heroName .. " pos " .. pos .. " has a build pin")
			end
		end
	end
end)

T.test("team items: the flexible slot's Pipe or Crimson Guard wins over the position", function()
	local S = load("item_strategy")
	local members = team()
	members[4].name = "npc_dota_hero_venomancer"
	local plan, flexOwner = S.FlexPlan(members, { "item_pipe", "item_lotus_orb", "item_crimson_guard" })
	T.eq(plan[104], "item_pipe", "Venomancer's slot gets Pipe")
	local owners = S.PlanOwners(members, flexOwner)
	T.eq(owners.pipe, 104, "Pipe belongs to Venomancer")
	T.eq(owners.crimson, 103, "Crimson Guard stays with pos 3")
end)

T.test("a mid Keeper of the Light loses the Spirit Vessel and the Ring and Circlet bought for it (game 101)", function()
	local S = load("item_strategy")
	local list = {
		"item_tango",
		"item_double_branches",
		"item_circlet",
		"item_faerie_fire",
		"item_ring_of_protection",
		"item_boots",
		"item_spirit_vessel",
		"item_travel_boots",
		"item_octarine_core",
	}
	local owners = { urn = 104, mek = 105, pipe = 103, crimson = 103 }
	local out, stripped, inserted = S.ApplyPlan(list, 102, nil, owners, partsOf)
	T.eq(
		table.concat(out, ","),
		"item_tango,item_double_branches,item_faerie_fire,item_boots,item_travel_boots,item_octarine_core"
	)
	T.ok(has(stripped, "item_spirit_vessel") and has(stripped, "item_ring_of_protection"), table.concat(stripped, ","))
	T.ok(has(stripped, "item_circlet"), "circlet")
	T.eq(#inserted, 0, "nothing added")
end)

-- Keeper of the Light mid, game 102 (pos 2 list before the plan).
local function keeperList()
	return {
		"item_tango",
		"item_double_branches",
		"item_circlet",
		"item_faerie_fire",
		"item_ring_of_protection",
		"item_boots",
		"item_spirit_vessel",
		"item_travel_boots",
		"item_octarine_core",
	}
end
local KEEPER_OWNERS = { urn = 104, mek = 105, pipe = 103, crimson = 103 }

T.test(
	"a stripped team item leaves the data-picked filler in its place: Keeper mid gets a Magic Wand (game 102)",
	function()
		local S = load("item_strategy")
		local out, stripped, inserted, filler, why =
			S.ApplyPlan(keeperList(), 102, nil, KEEPER_OWNERS, partsOf, { items = { "item_magic_wand" } })
		T.eq(
			table.concat(out, ","),
			"item_tango,item_double_branches,item_faerie_fire,item_boots,item_magic_wand,item_travel_boots,item_octarine_core"
		)
		T.eq(filler, "item_magic_wand", "filler")
		T.eq(why, nil, "no why when there is a filler")
		T.ok(has(stripped, "item_spirit_vessel") and has(stripped, "item_circlet"), table.concat(stripped, ","))
		T.eq(#inserted, 0, "nothing added for the team")
	end
)

T.test(
	"filler: a candidate the list buys already is skipped; Bracer when none is left, and it keeps the Circlet",
	function()
		local S = load("item_strategy")
		local list = keeperList()
		table.insert(list, 3, "item_magic_wand")
		local out, _, _, filler = S.ApplyPlan(list, 102, nil, KEEPER_OWNERS, partsOf, {
			items = { "item_magic_wand", "item_null_talisman" },
		})
		T.eq(filler, "item_null_talisman", "the wand is in the list already")
		T.eq(indexOf(out, "item_null_talisman"), indexOf(out, "item_boots") + 1, "where the Vessel was")
		out, _, _, filler = S.ApplyPlan(keeperList(), 102, nil, KEEPER_OWNERS, partsOf, { items = nil })
		T.eq(filler, "item_bracer", "no data: the fallback")
		T.ok(has(out, "item_circlet"), "the Bracer builds from the starting Circlet, so it stays")
		T.ok(not has(out, "item_ring_of_protection"), "the Ring was only for the Vessel")
		-- A part of a kept item counts as bought: a Magic Stick candidate with a Magic Wand in the list.
		T.eq(
			S.PickFiller({ "item_magic_wand" }, { "item_magic_stick" }, partsOf),
			"item_bracer",
			"the stick is in the wand"
		)
		local none, why = S.PickFiller({ "item_bracer" }, {}, partsOf)
		T.eq(none, nil, "nothing left")
		T.eq(why, "in-list")
		-- A part of the stripped item is no filler: no Headdress where the Mekansm was.
		local mekList = { "item_tango", "item_magic_wand", "item_boots", "item_mekansm", "item_blink" }
		out, _, _, filler = S.ApplyPlan(mekList, 101, nil, { mek = 105 }, partsOf, {
			items = { "item_magic_wand", "item_headdress" },
		})
		T.eq(filler, "item_bracer", "the wand is in the list, the Headdress builds the Mekansm")
		T.eq(table.concat(out, ","), "item_tango,item_magic_wand,item_boots,item_bracer,item_blink")
	end
)

T.test("filler: none when the bot got a team item put in, or the stripped item comes late", function()
	local S = load("item_strategy")
	-- Dark Willow, game 102: Essence Distiller out (the Urn is pos 4's), Mekansm in (she is pos 5).
	local list = { "item_tango", "item_arcane_boots", "item_essence_distiller", "item_force_staff" }
	local out, _, inserted, filler, why = S.ApplyPlan(
		list,
		105,
		nil,
		{ urn = 104, mek = 105 },
		partsOf,
		{ items = { "item_magic_wand" } }
	)
	T.eq(table.concat(inserted, ","), "item_mekansm")
	T.eq(filler, nil, "no filler")
	T.eq(why, "inserted")
	T.ok(not has(out, "item_magic_wand"), "no wand")
	-- A Pipe after three big items: no cheap item there.
	list = { "item_tango", "item_power_treads", "item_black_king_bar", "item_satanic", "item_pipe", "item_butterfly" }
	local costs = { item_power_treads = 1400, item_black_king_bar = 4050, item_satanic = 5050, item_tango = 90 }
	out, _, _, filler, why = S.ApplyPlan(list, 101, nil, { pipe = 103 }, partsOf, {
		items = { "item_magic_wand" },
		costOf = function(name)
			return costs[name] or 0
		end,
	})
	T.eq(filler, nil, "late")
	T.eq(why, "late")
	T.eq(table.concat(out, ","), "item_tango,item_power_treads,item_black_king_bar,item_satanic,item_butterfly")
	-- Nothing stripped: no filler and no why.
	out, _, _, filler, why = S.ApplyPlan({ "item_tango", "item_boots" }, 101, nil, {}, partsOf, { items = {} })
	T.eq(filler, nil)
	T.eq(why, nil)
end)

T.test("filler data: every entry is an item name; Keeper of the Light mid starts with the Magic Wand", function()
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 2 })
	local data = require(GetScriptDirectory() .. "/lib/data/team_item_fillers")
	local count = 0
	for hero, byPos in pairs(data) do
		for pos, names in pairs(byPos) do
			T.ok(type(pos) == "number" and pos >= 1 and pos <= 5, hero .. " pos " .. tostring(pos))
			for _, name in ipairs(names) do
				T.ok(string.find(name, "^item_") ~= nil, hero .. ": " .. tostring(name))
				count = count + 1
			end
		end
	end
	T.ok(count > 100, "entries: " .. count)
	-- Maintainer, game 102: "if bracer is not for kotl, use magic wand".
	T.eq(data.keeper_of_the_light[2][1], "item_magic_wand", "Keeper mid")
end)

T.test("ApplyTeamItems prints its plan line once per bot (game 102: three times at t=-90)", function()
	local S = load("item_strategy")
	local bot = GetBot()
	for _ = 1, 3 do
		S.ApplyTeamItems(bot, keeperList())
	end
	local lines = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-TEAMITEMS]", 1, true) then
			lines = lines + 1
			T.ok(string.find(line, "filler=", 1, true) ~= nil, line)
			T.ok(string.find(line, "partDropped=", 1, true) ~= nil, line)
		end
	end
	T.eq(lines, 1, "one line for three loads")
end)

T.test("a starting part another kept item builds from stays", function()
	local S = load("item_strategy")
	local list =
		{ "item_tango", "item_circlet", "item_slippers", "item_wraith_band", "item_boots", "item_urn_of_shadows" }
	local out = S.ApplyPlan(list, 102, nil, { urn = 104 }, partsOf)
	T.ok(has(out, "item_circlet"), "the Wraith Band still needs the Circlet")
	T.ok(not has(out, "item_urn_of_shadows"), "the Urn is gone")
end)

T.test("a part bought after the boots is not a starting part and stays", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_boots", "item_headdress", "item_mekansm", "item_blink" }
	local out = S.ApplyPlan(list, 101, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_boots,item_headdress,item_blink")
end)

T.test("the owner's Urn goes right after its boots, its Spirit Vessel stays where it was, with the Ring", function()
	local S = load("item_strategy")
	local list = {
		"item_tango",
		"item_ring_of_protection",
		"item_tranquil_boots",
		"item_force_staff",
		"item_urn_of_shadows",
		"item_spirit_vessel",
	}
	local out, stripped, inserted, _, _, upgrades = S.ApplyPlan(list, 104, nil, { urn = 104, mek = 105 }, partsOf)
	T.eq(
		table.concat(out, ","),
		"item_tango,item_ring_of_protection,item_tranquil_boots,item_urn_of_shadows,item_force_staff,item_spirit_vessel"
	)
	T.eq(#stripped, 0, "nothing stripped: the Ring builds the Urn")
	T.eq(table.concat(inserted, ","), "item_urn_of_shadows")
	T.eq(table.concat(upgrades, ","), "item_spirit_vessel")
end)

-- Maintainer on #15: "didn't we plan to remove team-shared from each heroes item build to let pos 4/5 build it for the
-- team?" Game 102: Spirit Breaker pos 4 owned the Urn, his list held only a Spirit Vessel 12th, and Dire had no Urn.
T.test(
	"the Urn owner gets the Urn right after the boots, the late Spirit Vessel stays (game 102: Spirit Breaker)",
	function()
		local S = load("item_strategy")
		-- Spirit Breaker pos 4 (hero_spirit_breaker.lua).
		local list = {
			"item_tango",
			"item_blood_grenade",
			"item_branches",
			"item_wind_lace",
			"item_gauntlets",
			"item_magic_wand",
			"item_phase_boots",
			"item_invis_sword",
			"item_yasha_and_kaya",
			"item_ultimate_scepter",
			"item_ancient_janggo",
			"item_spirit_vessel",
			"item_ultimate_scepter_2",
			"item_blade_mail",
		}
		local out, stripped, inserted, _, _, upgrades, after = S.ApplyPlan(
			list,
			104,
			nil,
			{ urn = 104, mek = 105 },
			partsOf,
			{ items = {} }
		)
		-- Maintainer (game 103): "cheap boots first (tranquil/arcane/phase/power thread), then urn/mekansm".
		T.eq(indexOf(out, "item_urn_of_shadows"), indexOf(out, "item_phase_boots") + 1, "Urn after the boots")
		T.eq(after.item_urn_of_shadows, "item_phase_boots", "insertedAfter= for the log")
		T.ok(not has(out, "item_boots"), "no plain Boots of Speed added")
		T.eq(indexOf(out, "item_spirit_vessel"), indexOf(out, "item_ancient_janggo") + 1, "the Vessel where it was")
		T.eq(table.concat(inserted, ","), "item_urn_of_shadows")
		T.eq(table.concat(upgrades, ","), "item_spirit_vessel")
		T.eq(#stripped, 0, "nothing stripped")
		T.eq(#out, #list + 1, "one entry more")
		-- Pos 5 with the same list: the Vessel comes out, no Urn and no upgrade.
		out, _, inserted, _, _, upgrades = S.ApplyPlan(list, 105, nil, { urn = 104, mek = 105 }, partsOf)
		T.ok(not has(out, "item_urn_of_shadows") and not has(out, "item_spirit_vessel"), "not the owner")
		T.eq(table.concat(inserted, ","), "item_mekansm", "pos 5 gets the Mekansm")
		T.eq(#upgrades, 0, "no upgrade")
		-- The owner's own Urn late in the list moves up; it is put in once.
		local urnLate = { "item_tango", "item_tranquil_boots", "item_invis_sword", "item_urn_of_shadows", "item_blink" }
		out = S.ApplyPlan(urnLate, 104, nil, { urn = 104 }, partsOf)
		T.eq(table.concat(out, ","), "item_tango,item_tranquil_boots,item_urn_of_shadows,item_invis_sword,item_blink")
	end
)

T.test("the Mekansm owner: Mekansm right after the boots, before the Guardian Greaves that build from it", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_arcane_boots", "item_force_staff", "item_mekansm", "item_guardian_greaves" }
	local out, _, inserted, _, _, upgrades = S.ApplyPlan(list, 105, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_arcane_boots,item_mekansm,item_force_staff,item_guardian_greaves")
	T.eq(table.concat(inserted, ","), "item_mekansm")
	T.eq(table.concat(upgrades, ","), "item_guardian_greaves")
	-- The Greaves as the only boots: the Mekansm goes in before them.
	out = S.ApplyPlan({ "item_tango", "item_guardian_greaves", "item_blink" }, 105, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_mekansm,item_guardian_greaves,item_blink")
end)

T.test("an owner without the item gets it right after its boots", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_magic_wand", "item_arcane_boots", "item_force_staff", "item_glimmer_cape" }
	local out, _, inserted = S.ApplyPlan(list, 105, nil, { urn = 104, mek = 105 }, partsOf)
	T.eq(indexOf(out, "item_mekansm"), indexOf(out, "item_arcane_boots") + 1, "Mekansm after the boots")
	T.eq(table.concat(inserted, ","), "item_mekansm")
	-- Both families (pos 4 human): both go in after the boots, in plan order.
	out = S.ApplyPlan(list, 105, nil, { urn = 105, mek = 105 }, partsOf)
	T.eq(out[4], "item_urn_of_shadows", "Urn first")
	T.eq(out[5], "item_mekansm", "then Mekansm")
	-- No boots in the list: after the Magic Wand.
	out = S.ApplyPlan({ "item_tango", "item_magic_wand", "item_blink" }, 105, nil, { mek = 105 }, partsOf)
	T.eq(out[3], "item_mekansm", "after the wand")
end)

T.test("an empty list or a PvN list is left alone", function()
	local S = load("item_strategy")
	local owners = { urn = 104, mek = 104 }
	T.eq(#S.ApplyPlan({}, 104, nil, owners, partsOf), 0, "the Lone Druid bear's empty list")
	T.eq(table.concat(S.ApplyPlan({ "PvN_mid" }, 104, nil, owners, partsOf), ","), "PvN_mid", "PvN")
end)

T.test("a fixed Pipe the flexible plan gave to another bot goes; Lotus Orb stays personal", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_boots", "item_pipe", "item_lotus_orb", "item_team_aura" }
	local owners = { pipe = 104, crimson = 103 }
	local out = S.ApplyPlan(list, 103, "item_crimson_guard", owners, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_boots,item_lotus_orb,item_crimson_guard")
	-- The slot's pick already in the list: bought once.
	out = S.ApplyPlan({ "item_crimson_guard", "item_team_aura" }, 103, "item_crimson_guard", owners, partsOf)
	T.eq(table.concat(out, ","), "item_crimson_guard")
end)

T.test("ApplyTeamItems records what it took out, so the must-have farm wait skips it", function()
	local S = load("item_strategy")
	local bot = GetBot()
	local out = S.ApplyTeamItems(bot, { "item_tango", "item_ring_of_protection", "item_boots", "item_spirit_vessel" })
	T.ok(not has(out, "item_spirit_vessel"), "a pos 2 bot leaves the Vessel to pos 4")
	T.ok(S.WasStripped(bot:GetUnitName(), "item_spirit_vessel"), "recorded")
	T.ok(S.WasStripped(bot:GetUnitName(), "item_ring_of_protection"), "the Ring is recorded too")
	T.ok(not S.WasStripped(bot:GetUnitName(), "item_boots"), "the boots are not")
end)

T.test("AllyOwns: a family item an ally holds is skipped; upgrading our own is not", function()
	local S = load("item_strategy")
	local bot = GetBot()
	local ally = GetTeamMember(4)
	ally.FindItemSlot = function(_, name)
		return name == "item_mekansm" and 2 or -1
	end
	T.ok(S.AllyOwns(bot, "item_mekansm"), "an ally's Mekansm")
	T.ok(S.AllyOwns(bot, "item_guardian_greaves"), "Greaves is the same family")
	T.ok(not S.AllyOwns(bot, "item_lotus_orb"), "Lotus Orb is personal")
	bot.FindItemSlot = function(_, name)
		return name == "item_urn_of_shadows" and 0 or -1
	end
	T.ok(not S.AllyOwns(bot, "item_spirit_vessel"), "our own Urn into a Vessel")
end)

T.test("generate.js takes the team items out of the same positions the plan gives them to", function()
	local S = load("item_strategy")
	local source = T.read("tools/item-builds/generate.js")
	local fromJs = {}
	for items, positions in string.gmatch(source, "{ items: %[([^%]]*)%], positions: %[([^%]]*)%] }") do
		local names = {}
		for name in string.gmatch(items, '"(item_[%w_]+)"') do
			names[#names + 1] = name
		end
		fromJs[table.concat(names, ",")] = positions
	end
	local count = 0
	for _ in pairs(fromJs) do
		count = count + 1
	end
	T.eq(count, #S.TEAM_FAMILIES, "family count")
	for _, family in ipairs(S.TEAM_FAMILIES) do
		local key = table.concat(family.items, ",")
		T.eq(fromJs[key], table.concat(family.order, ", "), "positions of " .. key)
	end
	-- The base items no list keeps (TEAM_BASE) are the ones the plan puts in.
	local baseJs = {}
	for name in string.gmatch(string.match(source, "const TEAM_BASE = new Set%(%[([^%]]*)%]") or "", '"(item_[%w_]+)"') do
		baseJs[#baseJs + 1] = name
	end
	local inserts = {}
	for _, family in ipairs(S.TEAM_FAMILIES) do
		if family.insert ~= nil then
			inserts[#inserts + 1] = family.insert
		end
	end
	T.eq(table.concat(baseJs, ","), table.concat(inserts, ","), "TEAM_BASE")
end)

T.test("low-mana Clarity: only on the real mana pool and with a trained spell that costs mana", function()
	local M = load("mana_rules")
	-- Huskar (datafeed hero 59): every ability costs 0 mana.
	T.ok(not M.WantsClarity(20, 216, { 0, 0, 0, 0 }), "Huskar never")
	T.ok(M.WantsClarity(50, 300, { 0, 90 }), "a caster under 30%")
	T.ok(not M.WantsClarity(200, 300, { 90 }), "enough mana")
	T.ok(not M.WantsClarity(0, 0, { 90 }), "no mana pool")
	T.ok(not M.WantsClarity(10, 300, {}), "nothing trained yet")
end)

T.test("lane observer: skipped beyond our tower while an enemy hero was seen near it", function()
	local R = load("lane_ward_rules")
	local base = { x = -7000, y = -6500 }
	local tower = { x = 5000, y = -6000 }
	local beyond, behind = { x = 6082, y = 344 }, { x = 2000, y = -6200 }
	T.ok(R.BeyondOurTower(beyond, base, { tower }), "in front of the tower")
	T.ok(not R.BeyondOurTower(behind, base, { tower }), "behind the tower")
	T.ok(R.BeyondOurTower(behind, base, {}), "no tower left")
	local push = { { x = 6500, y = 900, ago = 1.5, name = "npc_dota_hero_x" } }
	T.ok(R.SkipPushedSpot(beyond, base, { tower }, push), "Spirit Breaker's spot, game 101")
	T.ok(not R.SkipPushedSpot(behind, base, { tower }, { { x = 2200, y = -6000, ago = 1 } }), "behind our tower")
	T.ok(not R.SkipPushedSpot(beyond, base, { tower }, { { x = 6500, y = 900, ago = 8 } }), "seen 8 s ago")
	T.ok(not R.SkipPushedSpot(beyond, base, { tower }, { { x = 9000, y = 5000, ago = 1 } }), "far away")
end)

-- #15, game 137: Dazzle pos 5 owned the team Mekansm, moved up to right after his Arcane Boots, but his Stratz list kept
-- the standalone Headdress (the step toward its later Mekansm): he built the Mekansm, then a second Headdress that sat
-- idle in his backpack.
local function dazzleList()
	-- hero_dazzle.lua pos_5 (Stratz 7.42).
	return {
		"item_tango",
		"item_blood_grenade",
		"item_double_branches",
		"item_magic_stick",
		"item_faerie_fire",
		"item_magic_wand",
		"item_ring_of_basilius",
		"item_arcane_boots",
		"item_holy_locket",
		"item_headdress",
		"item_glimmer_cape",
		"item_mekansm",
		"item_force_staff",
		"item_guardian_greaves",
		"item_aeon_disk",
		"item_ultimate_scepter",
		"item_aghanims_shard",
		"item_moon_shard",
		"item_ultimate_scepter_2",
	}
end

T.test(
	"the Mekansm owner drops the standalone Headdress listed after the inserted Mekansm (game 137: Dazzle)",
	function()
		local S = load("item_strategy")
		local out, stripped, inserted, _, _, upgrades, after, partDropped =
			S.ApplyPlan(dazzleList(), 105, nil, { urn = 104, mek = 105 }, partsOf)
		T.eq(table.concat(inserted, ","), "item_mekansm")
		T.eq(after.item_mekansm, "item_arcane_boots", "Mekansm right after the boots")
		T.ok(not has(out, "item_headdress"), table.concat(out, ","))
		T.eq(
			table.concat(partDropped, ","),
			"item_headdress",
			"the Guardian Greaves build from the Mekansm, not a Headdress"
		)
		T.eq(table.concat(upgrades, ","), "item_guardian_greaves")
		T.ok(has(out, "item_ring_of_basilius"), "the starting Ring of Basilius still builds the Arcane Boots")
		T.eq(#stripped, 0, "nothing stripped")
		T.eq(#out, #dazzleList() - 1, "one entry less: Headdress out, Mekansm moved")
	end
)

T.test("a bot that does not own the Mekansm keeps its list as today", function()
	local S = load("item_strategy")
	local out, _, inserted, _, _, _, _, partDropped =
		S.ApplyPlan(dazzleList(), 104, nil, { urn = 104, mek = 105 }, partsOf)
	T.ok(has(out, "item_headdress"), "the Headdress stays")
	T.ok(not has(out, "item_mekansm") and not has(out, "item_guardian_greaves"), "the Mekansm family is pos 5's")
	T.eq(table.concat(inserted, ","), "item_urn_of_shadows", "pos 4 gets the Urn")
	T.eq(#partDropped, 0, "nothing dropped")
end)

T.test("a later item that builds from the part keeps one standalone copy", function()
	local S = load("item_strategy")
	-- A Drum of Endurance (Headdress, Belt of Strength, Wind Lace; items.json) after the Headdress.
	local list = { "item_tango", "item_arcane_boots", "item_headdress", "item_force_staff", "item_ancient_janggo" }
	local out, _, _, _, _, _, _, partDropped = S.ApplyPlan(list, 105, nil, { mek = 105 }, partsOf)
	T.eq(
		table.concat(out, ","),
		"item_tango,item_arcane_boots,item_mekansm,item_headdress,item_force_staff,item_ancient_janggo"
	)
	T.eq(#partDropped, 0, "the Drum needs it")
	-- Two Headdresses and one Drum: one Headdress goes.
	list = { "item_tango", "item_arcane_boots", "item_headdress", "item_headdress", "item_ancient_janggo" }
	out, _, _, _, _, _, _, partDropped = S.ApplyPlan(list, 105, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_arcane_boots,item_mekansm,item_headdress,item_ancient_janggo")
	T.eq(table.concat(partDropped, ","), "item_headdress")
	-- A Drum before the Headdress builds its own: the Headdress after it goes.
	list = { "item_tango", "item_arcane_boots", "item_ancient_janggo", "item_headdress", "item_blink" }
	out, _, _, _, _, _, _, partDropped = S.ApplyPlan(list, 105, nil, { mek = 105 }, partsOf)
	T.eq(table.concat(out, ","), "item_tango,item_arcane_boots,item_mekansm,item_ancient_janggo,item_blink")
	T.eq(table.concat(partDropped, ","), "item_headdress")
end)

T.test("the Urn owner drops a standalone Urn part listed after the inserted Urn; a part before it stays", function()
	local S = load("item_strategy")
	local list = { "item_tango", "item_circlet", "item_tranquil_boots", "item_ring_of_protection", "item_force_staff" }
	local out, _, inserted, _, _, _, _, partDropped = S.ApplyPlan(list, 104, nil, { urn = 104 }, partsOf)
	T.eq(table.concat(inserted, ","), "item_urn_of_shadows")
	T.eq(table.concat(out, ","), "item_tango,item_circlet,item_tranquil_boots,item_urn_of_shadows,item_force_staff")
	T.eq(table.concat(partDropped, ","), "item_ring_of_protection")
end)
