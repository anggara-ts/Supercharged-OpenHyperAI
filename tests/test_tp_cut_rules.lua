-- bots/lib/systems/tp_cut_rules.lua: the TP cut for every bot (#676, moved from Keeper of the Light's rule, #378).
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_cut_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/tp_cut_rules")
end

T.test("tp cut: a TP he would die in is cut, one that lands first is kept (game 240)", function()
	local R = rules()
	-- Game 240 t=2782: three heroes on Keeper in a TP for Roshan, 0.95 -> 0.56 in about a second (ttd about 1.4s).
	local s = { heroHit = true, ttd = 1.4, drops = 3, tpLeft = 2.5 }
	T.eq(R.CutWhy(s), "ttd", "dies before the TP lands")
	s.tpLeft = 1.0
	T.eq(R.CutWhy(s), nil, "the TP lands first: keep it")
	s.tpLeft, s.drops = 2.5, 1
	T.eq(R.CutWhy(s), nil, "one nuke is not yet a death")
	s.drops, s.heroHit = 3, false
	T.eq(R.CutWhy(s), nil, "no enemy hero hit him (creeps, a tower)")
	s.heroHit, s.ttd = true, nil
	T.eq(R.CutWhy(s), nil, "not losing HP")
	s.ttd, s.tpLeft = 1.4, 0
	T.eq(R.CutWhy(s), nil, "no TP time read: keep")
	s.tpLeft = -2
	T.eq(R.CutWhy(s), nil, "a negative read is unknown: keep")
	-- A TP home at low HP that lands in time is his escape: no low-HP rule.
	s = { heroHit = true, ttd = 3.0, drops = 2, tpLeft = 1.5 }
	T.eq(R.CutWhy(s), nil, "low HP, the TP lands first: keep")
	s.ttd = 1.6
	T.eq(R.CutWhy(s), nil, "no margin: he would die 0.1s after it lands, keep")
end)

T.test("tp cut: no cut while moving costs HP (game 243, Rupture)", function()
	local R = rules()
	-- Game 243 t=2410: Bloodseeker on Keeper under Rupture, ttd 0.8, TP left 1.1, 3 drops; the TP landed at 0.06 HP.
	local s = { heroHit = true, ttd = 0.8, drops = 3, tpLeft = 1.1, moveCosts = true }
	local why, skipWhy = R.CutWhy(s)
	T.eq(why, nil, "t=2410: Rupture on him, keep the TP")
	T.eq(skipWhy, "move-costs", "t=2410: the skip says why")
	-- t=3817: the ttd came from the HP he lost walking under Rupture (no enemy hero within 1200, hp 0.84).
	s = { heroHit = true, ttd = 2.4, drops = 2, tpLeft = 2.8, moveCosts = true }
	why, skipWhy = R.CutWhy(s)
	T.eq(why, nil, "t=3817: Rupture on him, keep the TP")
	T.eq(skipWhy, "move-costs", "t=3817: the skip says why")
	s.moveCosts = false
	T.eq(R.CutWhy(s), "ttd", "the same numbers without Rupture: cut")
	s.tpLeft, s.moveCosts = 2.0, true
	why, skipWhy = R.CutWhy(s)
	T.eq(skipWhy, nil, "the TP lands first: no skip line either")
end)

T.test("tp cut: no second stop while the retreat or fight TP cancel waits for its result", function()
	local R = rules()
	local s = { heroHit = true, ttd = 1.0, drops = 3, tpLeft = 2.0, otherCancel = true }
	local why, skipWhy = R.CutWhy(s)
	T.eq(why, nil, "another cancel already stopped it")
	T.eq(skipWhy, "other-cancel", "the skip says why")
	s.moveCosts = true
	why, skipWhy = R.CutWhy(s)
	T.eq(skipWhy, "move-costs", "Rupture is named first")
	s.moveCosts, s.otherCancel = false, false
	T.eq(R.CutWhy(s), "ttd", "no other cancel: cut")
end)

T.test("tp cut: every bot runs it from the item think, after the last will; Keeper's copy is gone", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local willAt = string.find(src, '"/lib/systems/last_will").Think, bot)', 1, true)
	local cutAt = string.find(src, '"/lib/systems/tp_cut").Tick, bot)', 1, true)
	local stillAt = string.find(src, '"/lib/systems/hold_still").Tick, bot)', 1, true)
	T.ok(cutAt ~= nil, "ItemUsageThink calls TpCut.Tick")
	T.ok(willAt ~= nil and cutAt ~= nil and willAt < cutAt, "after the last will (its save cast breaks a TP first)")
	T.ok(stillAt ~= nil and cutAt ~= nil and stillAt < cutAt, "after hold_still (bot._holdStill is fresh)")
	local kotl = T.read("bots/heroes/hero_keeper_of_the_light.lua")
	T.ok(string.find(kotl, "ConsiderTpAbort", 1, true) == nil, "Keeper's own TP cut is removed")
	T.ok(string.find(kotl, "tp-abort", 1, true) == nil, "Keeper prints no tp-abort lines")
end)
