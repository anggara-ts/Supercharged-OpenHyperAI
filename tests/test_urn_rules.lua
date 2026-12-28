-- bots/lib/systems/urn_rules.lua (#323): the Urn / Spirit Vessel heal target.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_earth_spirit" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/urn_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/urn_rules")
end

T.test("urn heal: lowest HP fraction, and hold for a hit ally under 50%", function()
	local R = rules()
	-- Game 097, 15:40: Earth Spirit at 34%, just hit by two heroes; Disruptor (the maintainer) healthier.
	local es = { name = "earth_spirit", hp = 0.34, ok = false, why = "hit" }
	local dis = { name = "disruptor", hp = 0.7, ok = true }
	local pick, why, skipped = R.PickHeal({ es, dis })
	T.eq(pick, nil, "no heal on Disruptor")
	T.eq(why, "hold:earth_spirit", "the charge waits for Earth Spirit")
	T.eq(skipped, "earth_spirit:hit")
	-- Earth Spirit's 3.1s clears: he takes it.
	es.ok, es.why = true, nil
	pick, why = R.PickHeal({ es, dis })
	T.eq(pick, es, "Earth Spirit")
	T.eq(why, "lowest")
	-- A fraction, not raw HP: a 900/3000 core (30%) before a 500/700 support (71%).
	pick = R.PickHeal({ { name = "a", hp = 0.71, ok = true }, { name = "b", hp = 0.30, ok = true } })
	T.eq(pick.name, "b", "the lower fraction")
	-- The other ally nearly as low: heal him now.
	pick = R.PickHeal({ { name = "c", hp = 0.30, ok = false, why = "hit" }, { name = "d", hp = 0.40, ok = true } })
	T.eq(pick.name, "d", "within 15%: heal now")
	-- The hit ally above 50%: no hold.
	pick = R.PickHeal({ { name = "e", hp = 0.6, ok = false, why = "hit" }, { name = "f", hp = 0.8, ok = true } })
	T.eq(pick.name, "f", "no hold above 50%")
	pick, why = R.PickHeal({ { name = "g", hp = 0.2, ok = false, why = "enemies" } })
	T.eq(why, "none", "enemies near: nothing, no hold")
end)

-- #15: the Urn family's cast range comes from the generated game values (scripts/npc/items.txt AbilityCastRange),
-- not the 950 the rule used.
T.test("urn cast range: items.txt values through GameValues", function()
	local R = rules()
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	T.eq(GameValues.ItemCastRange("item_urn_of_shadows"), 750, "items.txt: Urn AbilityCastRange 750")
	T.eq(GameValues.ItemCastRange("item_spirit_vessel"), 750, "items.txt: Spirit Vessel AbilityCastRange 750")
	T.eq(GameValues.ItemCastRange("item_essence_distiller"), 850, "items.txt: Essence Distiller AbilityCastRange 850")
	T.eq(GameValues.ItemCastRange("item_no_such_item"), nil, "an item the manifest does not list")
	T.eq(R.CastRange("item_urn_of_shadows"), 750)
	T.eq(R.CastRange("item_spirit_vessel"), 750)
	T.eq(R.CastRange("item_essence_distiller"), 850)
	T.eq(R.CastRange("item_no_such_item"), 750, "fallback")
	-- The rules no longer carry the old literal.
	local text = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(text, "local castRange = 950 + castRangeBonus", 1, true) == nil, "no 950 cast range left")
	T.ok(string.find(text, "UrnRules.CastRange(itemName) + castRangeBonus", 1, true) ~= nil, "Urn / Vessel range")
	T.ok(
		string.find(text, 'UrnRules.CastRange("item_essence_distiller") + castRangeBonus', 1, true) ~= nil,
		"Distiller range"
	)
end)
