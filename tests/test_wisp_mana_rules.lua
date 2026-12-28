-- bots/lib/systems/wisp_mana_rules.lua (#47, game 251): what Io's Spirits and Overcharge may cost in lane.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/wisp_mana_rules")
end

-- Rank 2 Spirits in lane: 100 mana, Tether 40.
local function cast(R, over)
	local o =
		{ dist = 500, laning = true, fight = false, mana = 300, spiritsCost = 100, tetherCost = 40, relocateCost = 0 }
	for k, v in pairs(over or {}) do
		o[k] = v
	end
	return R.SpiritsCast(o)
end

T.test("io mana: Spirits only at a hero they can reach", function()
	local R = load()
	-- npc_dota_hero_wisp.txt wisp_spirits: max_range 650 + hero_hit_radius 110.
	T.eq(R.REACH, 760)
	local go, why = cast(R, { dist = 780, laning = false })
	T.eq(go, false)
	T.eq(why, "reach")
	T.eq(cast(R, { dist = 700, laning = false }), true, "after the lane the reach is enough")
	go, why = cast(R, { dist = 700 })
	T.eq(go, false, "a harass cast at 700 would circle past him")
	T.eq(why, "ring")
	go, why = cast(R, { dist = 150 })
	T.eq(why, "ring", "he stands inside the circle")
	go, why = cast(R, { dist = 500 })
	T.eq(go, true)
	T.eq(why, "harass")
	go, why = cast(R, { dist = 700, fight = true })
	T.eq(go, true)
	T.eq(why, "fight")
	go, why = R.SpiritsCast({ laning = true, mana = 300 })
	T.eq(why, "reach", "nobody in sight")
end)

T.test("io mana: a harass cast leaves a Tether and the next fight's mana", function()
	local R = load()
	T.eq(R.HarassReserve({ tetherCost = 40, spiritsCost = 100 }), 140)
	T.eq(R.HarassReserve({ tetherCost = 40, spiritsCost = 110, relocateCost = 175 }), 215)
	T.eq(cast(R, { mana = 240 }), true, "140 left")
	local go, why = cast(R, { mana = 239 })
	T.eq(go, false)
	T.eq(why, "mana")
	-- In a fight she spends it, down to one Tether.
	T.eq(cast(R, { mana = 140, fight = true }), true)
	T.eq(cast(R, { mana = 139, fight = true }), false)
end)

T.test("io mana: Overcharge in lane only on an ally that goes on a hurt hero", function()
	local R = load()
	T.eq(R.OverchargeCast({ laning = true, allyFighting = true, engageHp = 0.6 }), false, "he hits creeps")
	T.eq(R.OverchargeCast({ laning = true, allyFighting = true, preyHp = 0.9, engageHp = 0.6 }), false)
	T.eq(R.OverchargeCast({ laning = true, allyFighting = true, preyHp = 0.5, engageHp = 0.6 }), true)
	T.eq(R.OverchargeCast({ laning = false, allyFighting = true, engageHp = 0.6 }), true, "after the lane as before")
	T.eq(R.OverchargeCast({ laning = false, allyFighting = false, engageHp = 0.6 }), false)
end)
