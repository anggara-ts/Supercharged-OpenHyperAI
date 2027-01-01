-- bots/lib/systems/cast_census.lua: our heroes' casts counted per spell and printed as one [SHy-CASTS] line per hero
-- (#47, game 253 item: no log showed whether a hero ever used an item).
local T = ...

local function census()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/cast_census"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/cast_census")
end

T.test("a hero's counts print most cast first, then by name", function()
	local C = census()
	local text, total = C.Format({ lich_frost_nova = 3, item_glimmer_cape = 1, lich_chain_frost = 1 })
	T.eq(text, "lich_frost_nova:3,item_glimmer_cape:1,lich_chain_frost:1", "order")
	T.eq(total, 5, "total")
	local empty, none = C.Format({})
	T.eq(empty, "", "no casts")
	T.eq(none, 0, "no casts total")
end)

T.test("only hero casters get a short name", function()
	local C = census()
	T.eq(C.HeroOf("npc_dota_hero_keeper_of_the_light"), "keeper_of_the_light", "hero")
	T.eq(C.HeroOf("npc_dota_lich_ice_spire"), nil, "a summoned unit")
	T.eq(C.HeroOf(nil), nil, "no name")
end)
