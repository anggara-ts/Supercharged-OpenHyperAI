-- bots/lib/systems/retreat_rules.lua LaneLoneThree (#317 diagnostic): a laning bot alone against three, not hit yet.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
end

T.test("lane-lone-three: a laning bot alone against 3 before it is hit is named (#317, game 096)", function()
	local R = rules()
	-- Game 096 t=490 Alchemist: laning, full HP, no ally, Earth Spirit, Dawnbreaker and Lich in sight, not hit yet.
	T.eq(R.LaneLoneThree(true, 490, 1, 3, false), true, "Alchemist before t=494")
	-- t=545 Zeus: 2 in sight, Earth Spirit in the fog; pressure (the larger count) still reads 3 with him seen lately.
	T.eq(R.LaneLoneThree(true, 545, 1, 3, false), true, "Zeus, Earth Spirit seen lately")
	T.eq(R.LaneLoneThree(true, 545, 1, 2, false), false, "two enemy heroes")
	T.eq(R.LaneLoneThree(true, 545, 2, 3, false), false, "an ally near")
	T.eq(R.LaneLoneThree(true, 545, 1, 3, true), false, "already hit: the healthy rule decides")
	T.eq(R.LaneLoneThree(false, 545, 1, 3, false), false, "not in the laning mode")
	T.eq(R.LaneLoneThree(true, 600, 1, 3, false), false, "after 10:00")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(
			src,
			"RetreatRules.LaneLoneThree(activeMode == BOT_MODE_LANING, now, alliesNearby, pressure, hit)",
			1,
			true
		) ~= nil,
		"asked in the hard retreat"
	)
	T.ok(string.find(src, "bot._laneLoneThreeLogAt = now + 5", 1, true) ~= nil, "every 5 s per bot")
end)
