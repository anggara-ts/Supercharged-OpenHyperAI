-- Item-build decisions from #9, per position: the buy list a hero file returns for a team slot.
local T = ...
local Stub = T.stub

local function buyList(file, slot)
	Stub.reset({ hero = "npc_dota_" .. file, slot = slot })
	local ok, result = Stub.load("bots/heroes/" .. file)
	if not ok then
		error(file .. " as pos " .. slot .. ": " .. tostring(result), 0)
	end
	T.eq(type(result.sBuyList), "table", file .. " (pos " .. slot .. ") sBuyList")
	return result.sBuyList
end

local function indexOf(list, itemName)
	for index, name in ipairs(list) do
		if name == itemName then
			return index
		end
	end
	return nil
end

T.test("Night Stalker and Meepo buy a Blink Dagger in every position", function()
	for _, file in ipairs({ "hero_night_stalker", "hero_meepo" }) do
		for slot = 1, 5 do
			T.ok(indexOf(buyList(file, slot), "item_blink") ~= nil, file .. " pos " .. slot .. " has item_blink")
		end
	end
end)

T.test("Night Stalker pos 4/5: Blink before Echo Sabre, no caster-support items", function()
	for slot = 4, 5 do
		local list = buyList("hero_night_stalker", slot)
		T.ok(indexOf(list, "item_blink") < indexOf(list, "item_echo_sabre"), "pos " .. slot .. " Blink first")
		for _, gone in ipairs({ "item_priest_outfit", "item_mage_outfit", "item_mekansm", "item_glimmer_cape" }) do
			T.eq(indexOf(list, gone), nil, "pos " .. slot .. " " .. gone)
		end
	end
end)

T.test("Meepo: Blink right after Sange and Yasha, before the Shard", function()
	for slot = 1, 5 do
		local list = buyList("hero_meepo", slot)
		local blink = indexOf(list, "item_blink")
		T.eq(indexOf(list, "item_sange_and_yasha"), blink - 1, "pos " .. slot .. " Sange and Yasha then Blink")
		T.ok(blink < indexOf(list, "item_aghanims_shard"), "pos " .. slot .. " Blink before the Shard")
	end
end)

-- #15: one Urn per team, the pos 4 bot's (item_strategy.lua TEAM_FAMILIES). In the stub team pos 4 is Rubick, a bot,
-- so a pos 5 Keeper leaves it to him.
T.test("Keeper of the Light pos 4/5: Scepter, Urn (pos 4) and Force Staff, no Solar Crest", function()
	for slot = 4, 5 do
		local list = buyList("hero_keeper_of_the_light", slot)
		for _, gone in ipairs({ "item_solar_crest", "item_mekansm", "item_kaya_and_sange" }) do
			T.eq(indexOf(list, gone), nil, "pos " .. slot .. " " .. gone)
		end
		for _, wanted in ipairs({ "item_magic_wand", "item_force_staff" }) do
			T.ok(indexOf(list, wanted) ~= nil, "pos " .. slot .. " has " .. wanted)
		end
		T.eq(indexOf(list, "item_urn_of_shadows") ~= nil, slot == 4, "pos " .. slot .. " Urn of Shadows")
		T.ok(
			indexOf(list, "item_ultimate_scepter") < indexOf(list, "item_ultimate_scepter_2"),
			"pos " .. slot .. " Scepter before the Blessing"
		)
	end
end)

-- #330 (game 110 review): Huskar's first boots came at 20-26 min with the Armlet first in his lists.
T.test("Huskar: Boots of Speed before the Armlet, then Phase Boots, in every position", function()
	for slot = 1, 5 do
		local list = buyList("hero_huskar", slot)
		local boots, armlet = indexOf(list, "item_boots"), indexOf(list, "item_armlet")
		T.ok(boots ~= nil and armlet ~= nil and boots < armlet, "pos " .. slot .. " Boots of Speed before the Armlet")
		local phase = indexOf(list, "item_phase_boots")
		T.ok(phase ~= nil and boots < phase, "pos " .. slot .. " Phase Boots after the Boots of Speed")
	end
end)

T.test("Arc Warden: no Spirit Vessel, Diffusal Blade or Disperser", function()
	for slot = 1, 5 do
		local list = buyList("hero_arc_warden", slot)
		for _, gone in ipairs({ "item_spirit_vessel", "item_diffusal_blade", "item_disperser" }) do
			T.eq(indexOf(list, gone), nil, "pos " .. slot .. " " .. gone)
		end
	end
end)

-- #38 (PR #246): Marci pos 1 and 2 share the sell pair "Abyssal Blade sells Armlet". An Armlet bought after the
-- Abyssal Blade would be sold at once (the 7.42 data buys it at minute 41 in pos 2), so pins.json forbids it there.
T.test("Marci pos 1/2: an Armlet, if bought, comes before the Abyssal Blade that sells it", function()
	for slot = 1, 2 do
		local list = buyList("hero_marci", slot)
		local armlet, abyssal = indexOf(list, "item_armlet"), indexOf(list, "item_abyssal_blade")
		T.ok(armlet == nil or abyssal == nil or armlet < abyssal, "pos " .. slot .. " Armlet before Abyssal Blade")
	end
end)

T.test("Spectre's sell pair is triggered by an item her list buys", function()
	Stub.reset({ hero = "npc_dota_hero_spectre", slot = 1 })
	local ok, result = Stub.load("bots/heroes/hero_spectre")
	T.ok(ok, "hero_spectre loads")
	T.ok(indexOf(result.sBuyList, result.sSellList[1]) ~= nil, "trigger " .. tostring(result.sSellList[1]))
end)

T.test("Weaver: a support list with Urn, Spirit Vessel and the Scepter; no Scepter in the carry list", function()
	for slot = 4, 5 do
		local list = buyList("hero_weaver", slot)
		local urn, vessel = indexOf(list, "item_urn_of_shadows"), indexOf(list, "item_spirit_vessel")
		if slot == 4 then
			T.ok(urn ~= nil and vessel ~= nil and urn < vessel, "pos 4 Urn then Spirit Vessel")
		else
			-- #15: one Urn per team, the pos 4 bot's.
			T.ok(urn == nil and vessel == nil, "pos 5 leaves the Urn family to pos 4")
		end
		T.ok(indexOf(list, "item_ultimate_scepter") ~= nil, "pos " .. slot .. " buys the Scepter (ally Time Lapse)")
		for _, carryItem in ipairs({ "item_satanic", "item_greater_crit", "item_falcon_blade" }) do
			T.eq(indexOf(list, carryItem), nil, "pos " .. slot .. " " .. carryItem)
		end
	end
	for slot = 1, 3 do
		T.eq(indexOf(buyList("hero_weaver", slot), "item_ultimate_scepter"), nil, "pos " .. slot .. " Scepter")
	end
end)

-- One pair of boots per list (#38): a list may name a pair and what it is built into, never two pairs. Boots of
-- Travel late in a list replace any pair (Tusk: Phase Boots, then Boots of Travel), so they are not counted.
local BOOTS = {
	item_boots = "boots",
	item_arcane_boots = "arcane",
	item_guardian_greaves = "arcane",
	item_tranquil_boots = "tranquil",
	item_boots_of_bearing = "tranquil",
	item_phase_boots = "phase",
	item_power_treads = "treads",
}
-- #9 (2026-11-21 review): Ember Spirit had lists only for pos 1 and 2, so a pos 3/4/5 Ember returned a nil buy list
-- and item_purchase_generic.lua stopped at "[ERROR] Can't load purchase list". Every hero, every position, a list.
-- The Lone Druid bear is a summoned unit, not a drafted hero: its list is empty on purpose.
local NO_BUY_LIST = { hero_lone_druid_bear = true }
T.test("every hero file returns a buy list in every position", function()
	local missing = {}
	for _, path in ipairs(T.files("^bots/heroes/hero_[%w_]+%.lua$")) do
		local file = string.match(path, "^bots/heroes/(hero_[%w_]+)%.lua$")
		for slot = 1, NO_BUY_LIST[file] and 0 or 5 do
			Stub.reset({ hero = "npc_dota_" .. file, slot = slot })
			local ok, result = Stub.load("bots/heroes/" .. file)
			if not ok then
				missing[#missing + 1] = file .. " pos " .. slot .. ": " .. tostring(result)
			elseif type(result.sBuyList) ~= "table" or #result.sBuyList == 0 then
				missing[#missing + 1] = file .. " pos " .. slot .. ": " .. type(result.sBuyList)
			end
		end
	end
	T.eq(#missing, 0, table.concat(missing, " | "))
end)

T.test("Ember Spirit pos 3, 4 and 5 have their own lists", function()
	T.ok(indexOf(buyList("hero_ember_spirit", 3), "item_mage_slayer") ~= nil, "pos 3 has item_mage_slayer")
	for slot = 4, 5 do
		local list = buyList("hero_ember_spirit", slot)
		T.ok(indexOf(list, "item_cyclone") ~= nil, "pos " .. slot .. " has item_cyclone")
		T.eq(indexOf(list, "item_bfury"), nil, "pos " .. slot .. " is not the carry list")
	end
end)

-- #9: Io's item table had only pos 1, 4 and 5, so a pos 2 or pos 3 Io got whichever list pairs() met first
-- (bots/lib/hero/hero_builder.lua). Each position now has its own list from the Stratz data. The marker items follow
-- the data (7.42a, week of 8 Dec 2026; a support list is told apart by Holy Locket and Glimmer Cape, which only the
-- pos 4/5 lists buy).
T.test("Io has its own buy list in every position", function()
	local own = {
		[1] = { has = "item_travel_boots", lacks = "item_lotus_orb" },
		[2] = { has = "item_lotus_orb", lacks = "item_helm_of_the_dominator" },
		[3] = { has = "item_helm_of_the_dominator", lacks = "item_lotus_orb" },
		[4] = { has = "item_ring_of_regen", lacks = "item_heart" },
		[5] = { has = "item_heart", lacks = "item_ring_of_regen" },
	}
	for slot = 1, 5 do
		local list = buyList("hero_wisp", slot)
		T.ok(indexOf(list, own[slot].has) ~= nil, "Io pos " .. slot .. " has " .. own[slot].has)
		T.eq(indexOf(list, own[slot].lacks), nil, "Io pos " .. slot .. " " .. own[slot].lacks)
		if slot == 2 or slot == 3 then
			T.eq(indexOf(list, "item_holy_locket"), nil, "Io pos " .. slot .. " is not the support list")
			T.eq(indexOf(list, "item_glimmer_cape"), nil, "Io pos " .. slot .. " is not the support list")
		end
	end
end)

-- #114, maintainer in game 204: Pudge pos 3 builds Shiva's Guard, then Sabatons of Mordiggian (from his Phase Boots)
-- before the Moon Shard, and his Vanguard becomes Crimson Guard.
T.test("Pudge pos 3: Shiva's Guard, then Sabatons before the Moon Shard; Vanguard upgraded to Crimson Guard", function()
	local list = buyList("hero_pudge", 3)
	local shivas, sabatons = indexOf(list, "item_shivas_guard"), indexOf(list, "item_berserkers_sabatons")
	T.ok(shivas ~= nil and sabatons ~= nil and shivas < sabatons, "Shiva's Guard before Sabatons")
	T.ok(sabatons < indexOf(list, "item_moon_shard"), "Sabatons before the Moon Shard")
	local vanguard = indexOf(list, "item_vanguard")
	T.ok(
		vanguard == nil or (indexOf(list, "item_crimson_guard") or 0) > vanguard,
		"a Vanguard is followed by Crimson Guard"
	)
end)

-- #114, maintainer in game 204: "abaddon to upgrade phylactery + force staff to caduceus".
-- #14, maintainer, 2026-12-25: "should we build blink dagger for lifestealer to initiate / escape? since he can't infest
-- into ally hero", then "sure let's try blink on LS".
T.test("Life Stealer: a Blink Dagger after Radiance and Armlet in every position", function()
	for slot = 1, 5 do
		local list = buyList("hero_life_stealer", slot)
		local blink = indexOf(list, "item_blink")
		T.ok(blink ~= nil, "pos " .. slot .. " has item_blink")
		T.ok(indexOf(list, "item_radiance") < blink, "pos " .. slot .. " Radiance first")
		T.ok((indexOf(list, "item_armlet") or 0) < blink, "pos " .. slot .. " Armlet first")
	end
end)

T.test("Abaddon pos 3/4/5 buy Caduceus", function()
	for slot = 3, 5 do
		T.ok(indexOf(buyList("hero_abaddon", slot), "item_caduceus") ~= nil, "pos " .. slot .. " has item_caduceus")
	end
end)

-- #114, maintainer in live game 5037a70: "puck daedalus is not suitable with our gameplay ... lets change to scythe".
T.test("Puck pos 1/2/3 buy Scythe of Vyse, not Daedalus", function()
	for slot = 1, 3 do
		local list = buyList("hero_puck", slot)
		T.ok(indexOf(list, "item_sheepstick") ~= nil, "pos " .. slot .. " has item_sheepstick")
		T.ok(indexOf(list, "item_greater_crit") == nil, "pos " .. slot .. " has no item_greater_crit")
	end
end)

-- #114, maintainer in game 204: "riki to upgrade boots of travel to boots of travel 2. also check all builds that has
-- travel but not upgraded" (77 lists on main stopped at Boots of Travel).
-- Lists another open PR rewrites by hand get Travel 2 there (#396: Techies).
local handWritten = { hero_techies = true }
T.test("Every list with Boots of Travel upgrades them to Boots of Travel 2", function()
	for _, path in ipairs(T.files("^bots/heroes/hero_[%w_]+%.lua$")) do
		local file = path:match("(hero_[%w_]+)%.lua$")
		for slot = 1, 5 do
			local ok, list = pcall(buyList, file, slot)
			if ok and not handWritten[file] and indexOf(list, "item_travel_boots") ~= nil then
				T.ok(indexOf(list, "item_travel_boots_2") ~= nil, file .. " pos " .. slot .. " has item_travel_boots_2")
			end
		end
	end
end)

T.test("the heroes whose boots changed name one pair of boots, with its upgrade or Boots of Travel at most", function()
	local changed = {
		{ "hero_grimstroke", 5, "arcane" },
		{ "hero_jakiro", 5, "arcane" },
		{ "hero_hoodwink", 5, "arcane" },
		{ "hero_snapfire", 5, "arcane" },
		{ "hero_tusk", 3, "phase" },
		-- #592: Power Treads (Boots of Speed first, as their part) in place of plain Boots, then Boots of Travel.
		{ "hero_invoker", 2, "treads" },
		{ "hero_invoker", 1, "treads" },
		{ "hero_lina", 1, "boots" },
		{ "hero_necrolyte", 3, "boots" },
	}
	for _, case in ipairs(changed) do
		local families = {}
		for _, name in ipairs(buyList(case[1], case[2])) do
			if BOOTS[name] ~= nil and not families[BOOTS[name]] then
				families[BOOTS[name]] = true
				families[#families + 1] = BOOTS[name]
			end
		end
		T.eq(table.concat(families, ","), case[3], case[1] .. " pos " .. case[2] .. " boots")
	end
end)

-- #592 (maintainer, 2026-12-27): "mid invoker do not build boot of travel early game. aim for power thread instead.
-- then bloodthorn / early items -> null tallisman -> basic shoe -> power thread -> urn -> orchid -> bloodthorn". In the
-- stub team every ally is a bot, so the mid Invoker owns the team's Urn (item_strategy.lua CLAIMS).
T.test(
	"mid Invoker: Null Talisman, Power Treads, Urn, Orchid, Bloodthorn, then Boots of Travel; no Meteor Hammer",
	function()
		for slot = 1, 2 do
			local list = buyList("hero_invoker", slot)
			local order = {
				"item_null_talisman",
				"item_power_treads",
				"item_urn_of_shadows",
				"item_orchid",
				"item_bloodthorn",
				"item_travel_boots",
			}
			for i = 2, #order do
				local first, second = indexOf(list, order[i - 1]), indexOf(list, order[i])
				T.ok(
					first ~= nil and second ~= nil and first < second,
					"pos " .. slot .. " " .. order[i - 1] .. " before " .. order[i]
				)
			end
			T.eq(
				indexOf(list, "item_urn_of_shadows"),
				indexOf(list, "item_power_treads") + 1,
				"pos " .. slot .. " Urn right after the Treads"
			)
			for _, gone in ipairs({ "item_meteor_hammer", "item_boots", "item_spirit_vessel" }) do
				T.eq(indexOf(list, gone), nil, "pos " .. slot .. " " .. gone)
			end
		end
	end
)

-- #592 (maintainer, 2026-12-26: the bot cannot time Meteor Hammer's 2 s channel). Headless game 437: a pos 3 Invoker
-- still bought it from the pos 3 list (`[SHy-BUY] ... invoker bought ... for=meteor_hammer`).
T.test("Invoker buys no Meteor Hammer in any position", function()
	for slot = 1, 5 do
		local list = buyList("hero_invoker", slot)
		T.eq(indexOf(list, "item_meteor_hammer"), nil, "pos " .. slot .. " item_meteor_hammer")
	end
end)

T.test("a team with a mid Invoker: the pos 4 support leaves the Urn to him", function()
	local allies = {
		"npc_dota_hero_juggernaut",
		"npc_dota_hero_invoker",
		"npc_dota_hero_tidehunter",
		"npc_dota_hero_keeper_of_the_light",
		"npc_dota_hero_lion",
	}
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 4, allies = allies })
	local ok, result = Stub.load("bots/heroes/hero_keeper_of_the_light")
	T.ok(ok, "hero_keeper_of_the_light loads: " .. tostring(result))
	T.eq(indexOf(result.sBuyList, "item_urn_of_shadows"), nil, "Keeper pos 4 has no Urn")
end)

-- PR #593 round 4 (maintainer, 2026-12-27, "agree to both"): Spirit Vessel right after the Bloodthorn only when the
-- enemy has a healer (bots/lib/data/healer_heroes.lua). The stub's default enemies (Sven, Zeus, Axe, Earthshaker,
-- Crystal Maiden) have none, so the test above sees no Vessel.
local HEALER_ENEMIES = {
	"npc_dota_hero_sven",
	"npc_dota_hero_necrolyte",
	"npc_dota_hero_axe",
	"npc_dota_hero_earthshaker",
	"npc_dota_hero_crystal_maiden",
}
T.test("mid Invoker against a healer: Spirit Vessel right after the Bloodthorn, sold for the Refresher", function()
	for slot = 1, 2 do
		Stub.reset({ hero = "npc_dota_hero_invoker", slot = slot, enemies = HEALER_ENEMIES })
		local ok, result = Stub.load("bots/heroes/hero_invoker")
		T.ok(ok, "hero_invoker loads: " .. tostring(result))
		local list = result.sBuyList
		T.eq(indexOf(list, "item_spirit_vessel"), indexOf(list, "item_bloodthorn") + 1, "pos " .. slot .. " Vessel")
		T.eq(
			indexOf(list, "item_urn_of_shadows"),
			indexOf(list, "item_power_treads") + 1,
			"pos " .. slot .. " Urn still right after the Treads"
		)
		local sells = {}
		for index = 2, #result.sSellList, 2 do
			sells[result.sSellList[index]] = result.sSellList[index - 1]
		end
		T.eq(sells["item_spirit_vessel"], "item_refresher", "pos " .. slot .. " Vessel sold for the Refresher")
		local planned = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "vessel-plan why=healer heroes=necrolyte", 1, true) then
				planned = planned + 1
			end
		end
		T.eq(planned, 1, "pos " .. slot .. " one vessel-plan line")
	end
	-- Off lane: no Vessel.
	Stub.reset({ hero = "npc_dota_hero_invoker", slot = 3, enemies = HEALER_ENEMIES })
	local ok, result = Stub.load("bots/heroes/hero_invoker")
	T.ok(ok, "hero_invoker pos 3 loads: " .. tostring(result))
	T.eq(indexOf(result.sBuyList, "item_spirit_vessel"), nil, "pos 3 has no Vessel")
end)

T.test("a team with a mid Invoker against a healer: the pos 4 support buys no Vessel", function()
	local allies = {
		"npc_dota_hero_juggernaut",
		"npc_dota_hero_invoker",
		"npc_dota_hero_tidehunter",
		"npc_dota_hero_keeper_of_the_light",
		"npc_dota_hero_lion",
	}
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", slot = 4, allies = allies, enemies = HEALER_ENEMIES })
	local ok, result = Stub.load("bots/heroes/hero_keeper_of_the_light")
	T.ok(ok, "hero_keeper_of_the_light loads: " .. tostring(result))
	for _, name in ipairs({ "item_urn_of_shadows", "item_spirit_vessel" }) do
		T.eq(indexOf(result.sBuyList, name), nil, "Keeper pos 4 has no " .. name)
	end
end)

-- #94 (maintainer, 2026-11-21): Burning Barrage comes from Aghanim's Shard in 7.42, so the Shard comes first.
T.test("Clinkz: Aghanim's Shard before the Scepter and the Blessing in every position", function()
	for slot = 1, 5 do
		local list = buyList("hero_clinkz", slot)
		local shard = indexOf(list, "item_aghanims_shard")
		T.ok(shard ~= nil, "pos " .. slot .. " has the Shard")
		for _, later in ipairs({ "item_ultimate_scepter", "item_ultimate_scepter_2" }) do
			local at = indexOf(list, later)
			T.ok(at == nil or shard < at, "pos " .. slot .. " Shard before " .. later)
		end
	end
end)
