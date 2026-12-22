-- bots/lib/systems/crystal_nova_wave_rules.lua (#476, game 186): Crystal Maiden's Crystal Nova on creep waves, gated
-- on what it does to the wave, not on its rank.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/crystal_nova_wave_rules")
end

-- Nova damage per rank (datafeed hero_id=5): 110/160/210/260.
local RANK1, RANK2, RANK4 = 110, 160, 260

local function decide(R, o)
	o.mana = o.mana or 1000
	o.cost = o.cost or 115
	o.reserve = o.reserve or 220
	return R.Decide(o)
end

T.test("nova wave: share and kills", function()
	local R = rules()
	T.near(R.Share(RANK1, { 550, 550, 550, 300 }), 440 / 1950, 1e-9, "rank 1 on a fresh wave")
	T.near(R.Share(RANK2, { 100, 200, 300 }), (100 + 160 + 160) / 600, 1e-9, "a creep below the damage counts its HP")
	T.eq(R.Share(RANK1, {}), 0, "no creeps")
	T.eq(R.Kills(RANK2, { 100, 160, 161, 0 }), 2, "kills at or below the damage; a dead creep does not count")
end)

T.test("nova wave: rank 1 on a fresh wave skips, a worn wave casts (game 186 32:10-32:45)", function()
	local R = rules()
	-- game 186: farm mode, alone, Nova rank 1; six Frostbites and no Nova.
	local cast, why = decide(R, { mode = "farm", damage = RANK1, healths = { 550, 550, 550, 300 } })
	T.ok(not cast, "110 against fresh creeps is a fifth of the wave")
	T.eq(why, "weak")
	cast, why = decide(R, { mode = "farm", damage = RANK1, healths = { 250, 250, 300, 280 } })
	T.ok(cast, "the same rank on a worn wave")
	T.eq(why, "farm")
	cast, why = decide(R, { mode = "push", damage = RANK4, healths = { 550, 550, 550 } })
	T.ok(cast, "rank 4 on a fresh 3-creep wave: 0.47 of its HP")
	T.eq(why, "push")
end)

T.test("nova wave: two kills cast on any count, few creeps skip", function()
	local R = rules()
	local cast, why = decide(R, { mode = "defend", damage = RANK2, healths = { 120, 150 } })
	T.ok(cast, "two kills")
	T.eq(why, "defend")
	cast, why = decide(R, { mode = "defend", damage = RANK4, healths = { 550, 550 } })
	T.ok(not cast, "two fresh creeps")
	T.eq(why, "few")
end)

T.test("nova wave: no ally cap (the old push branch wanted at most 2 heroes)", function()
	local R = rules()
	local cast = decide(R, { mode = "push", damage = RANK2, healths = { 300, 300, 300, 300 }, allies = 4 })
	T.ok(cast, "a five-hero push")
end)

T.test("nova wave: mana kept for Frostbite and a ready Freezing Field", function()
	local R = rules()
	-- datafeed: Frostbite 155 at rank 4, Freezing Field 600 at rank 3.
	T.eq(R.Reserve(220, 155, nil, nil), 220, "no Field learned: retainMana floor")
	T.eq(R.Reserve(220, 155, 600, 5), 755, "Field ready in 5s")
	T.eq(R.Reserve(220, 155, 600, 60), 220, "Field far off cooldown")
	local cast, why = decide(R, {
		mode = "push",
		damage = RANK2,
		healths = { 300, 300, 300 },
		mana = 800,
		cost = 135,
		reserve = 755,
	})
	T.ok(not cast, "800 - 135 is below 755")
	T.eq(why, "mana")
	cast =
		decide(R, { mode = "push", damage = RANK2, healths = { 300, 300, 300 }, mana = 900, cost = 135, reserve = 755 })
	T.ok(cast, "900 - 135 keeps 765")
end)

T.test("nova wave: laning only at our tower and alone", function()
	local R = rules()
	local wave = { 300, 300, 300, 300 }
	local cast, why = decide(R, { mode = "lane", damage = RANK2, healths = wave, towerDist = 1500, allies = 0 })
	T.ok(not cast, "a wave in the middle of the lane")
	T.eq(why, "lane-out")
	cast, why = decide(R, { mode = "lane", damage = RANK2, healths = wave, towerDist = 500, allies = 1 })
	T.ok(not cast, "the lane core is there")
	T.eq(why, "lane-ally")
	cast, why = decide(R, { mode = "lane", damage = RANK2, healths = wave, towerDist = 500, allies = 0 })
	T.ok(cast, "pushed under our tower, alone")
	T.eq(why, "lane")
	cast, why = decide(R, { mode = nil, damage = RANK4, healths = wave })
	T.ok(not cast, "any other mode")
	T.eq(why, "mode")
end)
