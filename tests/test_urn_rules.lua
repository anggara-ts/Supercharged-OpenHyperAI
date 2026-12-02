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
