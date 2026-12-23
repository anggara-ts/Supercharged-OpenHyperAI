-- bots/lib/systems/order_restrict.lua (#348, game 138): while Bex has swallowed a unit (Engorge), the engine refuses
-- its orders ("(74) ... unit has commands restricted", 342 lines in game 138); the order wrappers drop them and print
-- [SHy-THINK] skip / skip-end once per restriction. A Mad unit's orders go through and are counted (watch / watch-end).
local T = ...
local Stub = T.stub

local ENGORGE = "modifier_bex_engorge_victim"
local MAD = "modifier_bex_madness_debuff"
local WITH_BEX = {
	"npc_dota_hero_bex",
	"npc_dota_hero_axe",
	"npc_dota_hero_sniper",
	"npc_dota_hero_lich",
	"npc_dota_hero_pudge",
}

-- Loads global_overrides over counting class orders and an engine HasModifier that reads unit._mods.
local function load(enemies)
	local bot = Stub.reset({ hero = "npc_dota_hero_shadow_demon", time = 600, enemies = enemies or WITH_BEX })
	local calls = { modifier = 0 }
	CDOTA_Bot_Script.HasModifier = function(unit, name)
		calls.modifier = calls.modifier + 1
		return unit._mods ~= nil and unit._mods[name] == true
	end
	for _, method in ipairs({ "Action_MoveToLocation", "ActionQueue_AttackUnit", "ActionImmediate_Glyph" }) do
		calls[method] = 0
		CDOTA_Bot_Script[method] = function()
			calls[method] = calls[method] + 1
		end
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local OrderRestrict = require(GetScriptDirectory() .. "/lib/systems/order_restrict")
	return bot, calls, OrderRestrict
end

local function lines(word)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-THINK]", 1, true) and string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

local function nextFrame()
	Stub.time = Stub.time + 1 / 30
end

T.test("order restrict: the modifier names and what they mean", function()
	local _, _, OrderRestrict = load()
	local function has(set)
		return function(_, name)
			return set[name] == true
		end
	end
	T.eq(OrderRestrict.WhyFrom(has({ [ENGORGE] = true }), {}), "engorged", "the console's Engorge name")
	T.eq(OrderRestrict.WhyFrom(has({ modifier_bex_howling_mass_victim = true }), {}), "engorged", "the tooltip name")
	T.eq(OrderRestrict.WhyFrom(has({ [MAD] = true }), {}), "mad", "Mad")
	T.eq(OrderRestrict.WhyFrom(has({ modifier_bex_madness_tracker = true }), {}), nil, "Madness stacks only")
	T.eq(OrderRestrict.WhyFrom(has({}), {}), nil, "nothing")
	local wrapped = {}
	for _, method in ipairs(OrderRestrict.METHODS) do
		wrapped[method] = true
	end
	T.eq(
		wrapped.Action_MoveToLocation and wrapped.ActionPush_UseAbilityOnEntity and wrapped.ActionQueue_AttackUnit,
		true
	)
	T.eq(wrapped.Action_ClearActions or wrapped.Action_Delay or wrapped.ActionImmediate_Glyph or false, false)
end)

T.test("order restrict: a swallowed hero's orders are dropped, one skip and one skip-end line (#348)", function()
	local bot, calls = load()
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 1, "no restriction: the order reaches the engine")
	T.eq(#lines("skip"), 0, "no line without a restriction")

	nextFrame()
	bot._mods = { [ENGORGE] = true }
	bot.CanBeSeen = function()
		return false -- out of the world: the HasModifier wrapper would answer false
	end
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	bot:ActionQueue_AttackUnit(Stub.newUnit({}), true)
	T.eq(calls.Action_MoveToLocation, 1, "the move is dropped")
	T.eq(calls.ActionQueue_AttackUnit, 0, "the queued attack is dropped")
	bot:ActionImmediate_Glyph()
	T.eq(calls.ActionImmediate_Glyph, 1, "an ActionImmediate call is not an order: it passes")
	local skip = lines("skip why=")
	T.eq(#skip, 1, "one skip line for the restriction")
	T.ok(string.find(skip[1], "shadow_demon skip why=engorged method=Action_MoveToLocation", 1, true), skip[1])

	nextFrame()
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 1, "still swallowed a frame later")
	T.eq(#lines("skip why="), 1, "no second skip line")

	Stub.time = Stub.time + 2
	bot._mods = nil
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 2, "ejected: the order goes through")
	local ended = lines("skip-end")
	T.eq(#ended, 1, "one end line")
	T.ok(string.find(ended[1], "skip-end why=engorged secs=0.0 dropped=3", 1, true), ended[1])
end)

T.test("order restrict: a Mad hero's orders go through and are counted (game 138 shows no refusals)", function()
	local bot, calls = load()
	bot._mods = { [MAD] = true }
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	nextFrame()
	bot:ActionQueue_AttackUnit(Stub.newUnit({}), true)
	T.eq(calls.Action_MoveToLocation, 1, "the move reaches the engine")
	T.eq(calls.ActionQueue_AttackUnit, 1, "the attack reaches the engine")
	T.eq(#lines("skip"), 0, "no skip line")
	local watch = lines("watch why=")
	T.eq(#watch, 1, "one watch line")
	T.ok(string.find(watch[1], "shadow_demon watch why=mad method=Action_MoveToLocation", 1, true), watch[1])
	nextFrame()
	bot._mods = { [ENGORGE] = true }
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 1, "swallowed while Mad: dropped")
	local ended = lines("watch-end")
	T.eq(#ended, 1, "the Madness watch ends when the Engorge starts")
	T.ok(string.find(ended[1], "watch-end why=mad secs=0.0 sent=2", 1, true), ended[1])
	T.eq(#lines("skip why=engorged"), 1, "and the skip starts")
end)

T.test("order restrict: one answer per frame, read again on the next", function()
	local bot, calls = load()
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	local reads = calls.modifier
	bot._mods = { [ENGORGE] = true }
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.modifier, reads, "no engine read for the second order of the frame")
	T.eq(calls.Action_MoveToLocation, 2, "the frame's answer (free) holds")
	nextFrame()
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 2, "the next frame reads the Engorge")
end)

T.test("order restrict: no Bex in the game, no engine read and every order passes", function()
	local bot, calls = load({
		"npc_dota_hero_axe",
		"npc_dota_hero_sniper",
		"npc_dota_hero_lich",
		"npc_dota_hero_pudge",
		"npc_dota_hero_zuus",
	})
	bot._mods = { [ENGORGE] = true }
	bot:Action_MoveToLocation(Vector(0, 0, 0))
	T.eq(calls.Action_MoveToLocation, 1, "passes")
	T.eq(calls.modifier, 0, "no HasModifier read")
end)
