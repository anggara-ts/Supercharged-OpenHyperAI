-- bots/lib/systems/lane_engage_disable_rules.lua: one disable on the target of a wave-won engage (maintainer, game 171:
-- "heroes can start targetting enemy heroes with disables (slow/stun) with hope that ally creep will help hit them").
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_engage_disable_rules")
end

-- Lion level 2-3 with Earth Spike level 1 (cost 90, game files); cast range 650.
local function state(extra)
	local s = {
		known = true,
		castable = true,
		mana = 400,
		maxMana = 450,
		cost = 90,
		targetHp = 0.9,
		dist = 600,
		range = 650,
		tried = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("engage disable: casts with enough mana left, the target in range", function()
	local R = rules()
	T.eq(R.Block(state()), nil, "(400 - 90) / 450 = 0.69 after the cast")
end)

T.test("engage disable: one cast per engage; unknown or not-ready spells do not cast", function()
	local R = rules()
	T.eq(R.Block(state({ tried = true })), "tried")
	T.eq(R.Block(state({ known = false })), "unknown")
	T.eq(R.Block(state({ castable = false })), "not-ready")
end)

T.test("engage disable: keeps half the mana unless the target is already low", function()
	local R = rules()
	T.eq(R.Block(state({ mana = 300 })), "mana", "(300 - 90) / 450 = 0.47")
	T.eq(R.Block(state({ mana = 300, targetHp = 0.59 })), nil, "the target under 60%: the disable sets up the kill")
	T.eq(R.Block(state({ mana = 315 })), nil, "(315 - 90) / 450 = 0.5")
end)

T.test("engage disable: not from beyond the cast range + 50", function()
	local R = rules()
	T.eq(R.Block(state({ dist = 701 })), "range")
	T.eq(R.Block(state({ dist = 700 })), nil)
end)

T.test("engage disable: every listed spell has a cast kind and is in the order list", function()
	local R = rules()
	local listed = {}
	for _, name in ipairs(R.ORDER) do
		listed[name] = true
		T.ok(R.DISABLES[name] ~= nil, name)
		T.ok(R.DISABLES[name].cast == "unit" or R.DISABLES[name].cast == "point", name)
	end
	for name in pairs(R.DISABLES) do
		T.ok(listed[name], name .. " in ORDER")
	end
end)

T.test("engage disable: a point spell leads by cast point + travel, capped", function()
	local R = rules()
	T.near(R.Lead(0.3, 640, 1600), 0.7, 1e-9)
	T.near(R.Lead(0.3, 600, nil), 0.3, 1e-9)
	T.near(R.Lead(0.3, 2000, 1600), R.LEAD_MAX, 1e-9)
end)
