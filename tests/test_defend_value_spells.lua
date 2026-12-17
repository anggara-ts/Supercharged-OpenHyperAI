-- bots/lib/data/defend_value_spells.lua (#388): every listed spell is the hero's in 7.42, with a known kind.
local T = ...

T.test("defender value: every listed spell is one of its hero's abilities, kind clear / disable / both", function()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	local spells = require(GetScriptDirectory() .. "/lib/data/defend_value_spells")
	local abilities = assert(loadstring(T.read("tests/data/hero_abilities.lua"), "hero_abilities"))()
	local kinds = { clear = true, disable = true, both = true }
	local count = 0
	for hero, list in pairs(spells) do
		T.ok(abilities[hero] ~= nil, hero .. ": a hero in the game data")
		T.ok(#T.read("bots/heroes/hero_" .. hero .. ".lua") > 0, hero .. ": has a hero file")
		local names = {}
		for _, entry in ipairs(abilities[hero] or {}) do
			names[string.match(entry, "^[^|]+")] = true
		end
		for _, spec in ipairs(list) do
			count = count + 1
			T.ok(names[spec.name], hero .. ": " .. tostring(spec.name) .. " is one of its abilities")
			T.ok(kinds[spec.kind], tostring(spec.name) .. ": kind")
		end
	end
	T.ok(count >= 40, "the list is filled")
end)
