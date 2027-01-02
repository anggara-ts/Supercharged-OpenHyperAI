-- Every literal GetAbilityByName("...") in bots/ names an ability that exists in 7.42 (#13). A name the engine does
-- not have resolves to nil (or to SafeAbility's dummy, with a warning at load), and the code around it is dead:
-- Ringmaster's Weighted Pie and Crystal Ball lookups were, for months. Known names are the first field of every
-- entry in tests/data/hero_abilities.lua (each hero's slots in the 7.42 game files), plus the unit abilities and
-- probes below. The spell-steal weights (bots/lib/data/spell_list.lua) are held to the same list.
local T = ...
local Stub = T.stub

-- Not on a hero's slots, each with where the 7.42 game files (scripts/npc, 2026-12-11 extract) have it.
local ALLOWED = {
	-- Unit abilities: on a summon's or courier's slots in npc_units.txt.
	brewmaster_storm_dispel_magic = "Storm brewling Ability1 (npc_units.txt)",
	brewmaster_storm_cyclone = "Storm brewling Ability2 (npc_units.txt)",
	brewmaster_storm_wind_walk = "Storm brewling Ability3 (npc_units.txt)",
	brewmaster_earth_hurl_boulder = "Earth brewling Ability1 (npc_units.txt)",
	lone_druid_savage_roar_bear = "Spirit Bear Ability3 (npc_units.txt)",
	templar_assassin_self_trap = "Psionic Trap unit Ability1 (npc_units.txt)",
	courier_burst = "courier Ability4 (npc_units.txt)",
	roshan_spell_block = "npc_dota_roshan Ability6 (npc_units.txt); roshan_spells.lua reads its cooldown",
	-- Gone in 7.42, looked up on purpose: the code checks for nil and logs it.
	brewmaster_void_astral_pull = "the Void brewling's Ability1 is generic_hidden (npc_units.txt has the name only in a"
		.. " comment); primal_split.lua guards the nil handle (#120)",
	abyssal_underlord_portal_warp = "defined in npc_dota_hero_abyssal_underlord.txt but on no slot; the Fiend's Gate"
		.. " code and objective_travel.lua probe for it (#53)",
	twin_gate_portal_warp = "npc_abilities.txt; objective_travel.lua and the outpost mode probe for it (#53, #111)",
	ability_capture = "npc_abilities.txt; the outpost mode probes for it, missing since 7.42 (#111)",
	life_stealer_control = "defined in npc_dota_hero_life_stealer.txt but on no slot (an Infest sub-spell);"
		.. " hero_life_stealer.lua looks for it on the host creep, then on himself, and checks for nil",
	antimage_counterspell_ally = "in npc_dota_hero_antimage.txt (7052), on no slot (a Shard upgrade is unverified;"
		.. " sweep games: no slot 3 at load); hero_antimage.lua reads it each think and checks for nil (#47)",
	chen_anoint = "npc_dota_hero_chen.txt (7052), granted to creeps Holy Persuasion takes; hero_chen.lua reads it on"
		.. " the creep and checks for nil (#47)",
	chen_martyrdom = "npc_dota_hero_chen.txt (7052), the Anointed Zealot's spell; hero_chen.lua reads it on the creep"
		.. " to tell the Anointed and checks for nil (#47)",
}

local function knownAbilities()
	local heroes = assert(loadstring(T.read("tests/data/hero_abilities.lua"), "hero_abilities"))()
	local known = {}
	for _, slots in pairs(heroes) do
		for _, entry in ipairs(slots) do
			known[string.match(entry, "^[^|]+")] = true
		end
	end
	return known
end

-- Every literal lookup in a source text: a list of names. Matches across line breaks (a wrapped call).
local function literalLookups(src)
	local names = {}
	for name in string.gmatch(src, 'GetAbilityByName%s*%(%s*"([^"]*)"%s*%)') do
		names[#names + 1] = name
	end
	for name in string.gmatch(src, "GetAbilityByName%s*%(%s*'([^']*)'%s*%)") do
		names[#names + 1] = name
	end
	return names
end

T.test("ability names: every literal GetAbilityByName in bots/ is a 7.42 ability", function()
	local known = knownAbilities()
	local problems, used, checked = {}, {}, 0
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		for _, name in ipairs(literalLookups(T.read(path))) do
			checked = checked + 1
			if ALLOWED[name] ~= nil then
				used[name] = true
			elseif not known[name] then
				problems[#problems + 1] = path .. ": " .. name .. " is on no 7.42 hero's slots"
			end
		end
	end
	-- 653 literal lookups on main (2026-12-23): a broken pattern must not pass on nothing.
	T.ok(checked >= 500, "only " .. checked .. " literal lookups were found")
	for name in pairs(ALLOWED) do
		if known[name] then
			problems[#problems + 1] = name .. " is a hero slot now: take it off the allowed list"
		elseif not used[name] then
			problems[#problems + 1] = name .. " is not looked up any more: take it off the allowed list"
		end
	end
	if #problems > 0 then
		table.sort(problems)
		error(table.concat(problems, "\n      "), 0)
	end
end)

T.test("ability names: every steal weight in spell_list.lua is a 7.42 hero ability", function()
	local known = knownAbilities()
	Stub.reset({ hero = "npc_dota_hero_rubick" })
	local ok, SpellList = Stub.load("bots/lib/data/spell_list")
	if not ok then
		error(tostring(SpellList), 0)
	end
	local problems, checked = {}, 0
	for heroName, spells in pairs(SpellList.spells) do
		for spellName in pairs(spells) do
			checked = checked + 1
			if not known[spellName] then
				problems[#problems + 1] = heroName .. " " .. spellName .. " is on no 7.42 hero's slots"
			end
		end
	end
	T.ok(checked >= 500, "only " .. checked .. " steal weights were read")
	if #problems > 0 then
		table.sort(problems)
		error(table.concat(problems, "\n      "), 0)
	end
end)

T.test("ability names: the lookup scan finds a wrapped call and catches a made-up name", function()
	local known = knownAbilities()
	local names = literalLookups(
		'local a = bot:GetAbilityByName(\n\t"lina_laguna_blade"\n)\n'
			.. "local b = bot:GetAbilityByName('ringmaster_weighted_pie')\n"
	)
	T.eq(#names, 2, "both lookups")
	T.eq(names[1], "lina_laguna_blade", "the wrapped one")
	T.ok(known[names[1]], "lina_laguna_blade is a 7.42 ability")
	T.ok(not known[names[2]], "ringmaster_weighted_pie is not on a 7.42 hero's slots")
	T.ok(not known.ringmaster_crystal_ball and not known.shredder_chakram_2, "nor the other removed names")
end)
