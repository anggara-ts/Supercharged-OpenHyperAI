-- bots/lib/systems/crystal_maiden_rosh_rules.lua (#476, live game 188): Crystal Maiden casts Frostbite on Roshan before
-- a Crystal Nova, and keeps the mana for it.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/crystal_maiden_rosh_rules")
end

-- Mana costs (datafeed hero_id=5): Frostbite 125/135/145/155, Nova 115/135/155/175, Freezing Field 250/425/600.
local FROST4, NOVA1, FIELD2 = 155, 115, 425

local function frost(R, o)
	o.inRange = o.inRange ~= false
	o.frostbiteCost = o.frostbiteCost or FROST4
	o.fieldKeep = o.fieldKeep or 0
	return R.Frostbite(o)
end

T.test("rosh: Freezing Field mana is kept only when it is ready soon", function()
	local R = rules()
	T.eq(R.FieldKeep(nil, 0), 0, "not learned")
	T.eq(R.FieldKeep(FIELD2, 0), FIELD2, "ready")
	T.eq(R.FieldKeep(FIELD2, R.FIELD_SOON), FIELD2, "ready within FIELD_SOON")
	T.eq(R.FieldKeep(FIELD2, R.FIELD_SOON + 1), 0, "far from ready")
end)

T.test("rosh: Frostbite goes on Roshan with less than the old flat 400 mana (live game 188 28:00)", function()
	local R = rules()
	-- game 188: the old branch wanted 400 mana; a rank-4 Frostbite costs 155.
	local cast, why = frost(R, { mana = 300 })
	T.ok(cast, "300 mana, no ult soon: casts")
	T.eq(why, "cast")
	cast, why = frost(R, { mana = 300, fieldKeep = FIELD2 })
	T.ok(not cast, "keeps the Freezing Field mana when ult is ready")
	T.eq(why, "mana")
	cast = frost(R, { mana = FROST4 + FIELD2, fieldKeep = FIELD2 })
	T.ok(cast, "exactly enough for both")
end)

T.test("rosh: no Frostbite on a held Roshan, out of range, or into the spell block", function()
	local R = rules()
	local cast, why = frost(R, { mana = 1000, disarmed = true })
	T.ok(not cast, "already frostbitten (disarmed)")
	T.eq(why, "held")
	cast, why = frost(R, { mana = 1000, disabled = true })
	T.eq(why, "held", "stunned or rooted by another")
	cast, why = frost(R, { mana = 1000, inRange = false })
	T.eq(why, "range")
	cast, why = frost(R, { mana = 1000, canCast = false })
	T.ok(not cast, "the spell block is up")
	T.eq(why, "block")
end)

T.test("rosh: Nova waits for Frostbite and keeps its mana", function()
	local R = rules()
	local cast, why =
		R.Nova({ frostbiteNow = true, mana = 1000, novaCost = NOVA1, frostbiteCost = FROST4, fieldKeep = 0 })
	T.ok(not cast, "Frostbite casts this think")
	T.eq(why, "frostbite-first")
	-- game 188: Nova on Roshan at 400 mana left the Frostbite short.
	cast, why = R.Nova({ frostbiteNow = false, mana = 250, novaCost = NOVA1, frostbiteCost = FROST4, fieldKeep = 0 })
	T.ok(not cast, "250 < 115 + 155")
	T.eq(why, "mana")
	cast, why = R.Nova({ frostbiteNow = false, mana = 270, novaCost = NOVA1, frostbiteCost = FROST4, fieldKeep = 0 })
	T.ok(cast, "Frostbite on cooldown, mana for both")
	T.eq(why, "cast")
	cast = R.Nova({ frostbiteNow = false, mana = 500, novaCost = NOVA1, frostbiteCost = FROST4, fieldKeep = FIELD2 })
	T.ok(not cast, "keeps Freezing Field's mana too")
end)
