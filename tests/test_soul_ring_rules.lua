-- bots/lib/systems/soul_ring_rules.lua (#47): when the Soul Ring active is used.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_dawnbreaker" })
	return require(GetScriptDirectory() .. "/lib/systems/soul_ring_rules")
end

T.test("soul ring rules: 7052 game data", function()
	local R = load()
	T.eq(R.HP_COST, 170, "AbilityHealthCost 170 (items.txt item_soul_ring)")
	T.eq(R.MANA_GAIN, 170, "mana_gain 170 (items.txt item_soul_ring)")
end)

T.test("soul ring rules: farm and lane keep the old rule", function()
	local R = load()
	T.eq(R.Why({ mode = "farm", hp = 600, maxHp = 1000, mana = 100, maxMana = 400 }), "farm", "farm, HP 60%, mana 25%")
	T.eq(R.Why({ mode = "laning", hp = 600, maxHp = 1000, mana = 100, maxMana = 400 }), "farm", "lane")
	T.eq(R.Why({ mode = "farm", hp = 500, maxHp = 1000, mana = 100, maxMana = 400 }), nil, "HP 50%: not above")
	T.eq(R.Why({ mode = "farm", hp = 900, maxHp = 1000, mana = 200, maxMana = 400 }), nil, "mana 50%: not below")
end)

T.test("soul ring rules: a fight or push spell the hero cannot afford", function()
	local R = load()
	local fight = { mode = "fight", hp = 1000, maxHp = 1500, mana = 80, maxMana = 500, spellCost = 200 }
	T.eq(R.Why(fight), "fight", "80 mana, a 200 spell, HP after 830/1500")
	fight.mode = "push"
	T.eq(R.Why(fight), nil, "a push with nothing near")
	fight.foes = true
	T.eq(R.Why(fight), "push", "a push with enemy creeps or heroes near")
	fight.mode = "fight"
	fight.foes = nil
	T.eq(R.Why(fight), "fight", "a fight needs no foes flag")
	fight.spellCost = 260
	T.eq(R.Why(fight), nil, "80 + 170 is still short of 260")
	fight.spellCost = 80
	T.eq(R.Why(fight), nil, "the spell is affordable without the ring")
	fight.spellCost = nil
	T.eq(R.Why(fight), nil, "no spell waits for mana")
	fight.spellCost = 200
	fight.hp = 760
	T.eq(R.Why(fight), nil, "HP after the cost 590/1500 is under 40%")
	fight.hp = 770
	T.eq(R.Why(fight), "fight", "HP after the cost 600/1500 is 40%")
	T.eq(R.Why({ mode = nil, hp = 1000, maxHp = 1500, mana = 80, maxMana = 500, spellCost = 200 }), nil, "no fight")
	T.eq(R.Why(nil), nil, "no state")
end)
