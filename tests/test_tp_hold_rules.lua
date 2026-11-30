-- bots/lib/systems/tp_hold_rules.lua (#317): the lone-TP hold, its 3s stickiness and the defend TP fallback landing.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_hold_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/tp_hold_rules")
end

T.test("tp hold: lone means fewer than 2 allies, or outnumbered by 2 or more", function()
	local R = rules()
	T.eq(R.Lone(5, 1), true, "game 097 11:29: alone with one ally against 5")
	T.eq(R.Lone(5, 2), true, "3 of us against 5: still held (it went out at this count before)")
	T.eq(R.Lone(5, 3), false, "4 against 5")
	T.eq(R.Lone(3, 2), false, "3 against 3")
	T.eq(R.Lone(3, 1), true, "2 against 3: the old rule")
	T.eq(R.Lone(2, 0), false, "two enemies: no hold")
end)

T.test("tp hold: a hold sticks for 3s on the same spot", function()
	local R = rules()
	T.eq(R.Sticky(689.2, 692, 6671, -2351, 6671, -2351), true, "same spot, inside 3s")
	T.eq(R.Sticky(689.2, 692, 6671, -2351, 6000, -2000), true, "a nearby spot")
	T.eq(R.Sticky(692.1, 692, 6671, -2351, 6671, -2351), false, "after 3s")
	T.eq(R.Sticky(689.2, 692, 6671, -2351, -3000, 1600), false, "another lane")
	T.eq(R.Sticky(689.2, nil, nil, nil, 0, 0), false, "no hold")
end)

T.test("tp hold: a held defend TP falls back to the lane's tier 2 or 3", function()
	local R = rules()
	T.eq(R.DefendLane("前往守塔:tower_bot"), "bot")
	T.eq(R.DefendLane("出去发育"), nil, "not a defend TP")
	local towers = {
		{ tier = 3, x = 5300, y = 3900, toFountain = 3000 },
		{ tier = 2, x = 6300, y = 400, toFountain = 6000 },
	}
	T.eq(R.PickFallback(towers, 9000, 1000).tier, 2, "the tier 2 first")
	local held = function(tower)
		return tower.tier == 2
	end
	T.eq(R.PickFallback(towers, 9000, 1000, held).tier, 3, "tier 2 covered by enemies: tier 3")
	T.eq(R.PickFallback(towers, 6500, 1000).tier, 3, "only towers 1000+ closer to our fountain")
	T.eq(R.PickFallback({}, 9000, 1000), nil, "no tower left")
end)
