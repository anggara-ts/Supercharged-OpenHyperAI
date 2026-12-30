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

-- TpCut.Tick on the stub bot (moved from Keeper's own tests, #378 game 240). mods: modifier name -> seconds left (the
-- TP's modifier_teleporting read, a Shallow Grave's).
local function botInTp(mods)
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_cut"] = nil
	local TpCut = require(GetScriptDirectory() .. "/lib/systems/tp_cut")
	local bot = GetBot()
	local moves = {}
	bot.Action_MoveToLocation = function(_, location)
		moves[#moves + 1] = location
	end
	-- Game 243: a move alone did not end the TP; the stop before it is counted in moves as "clear".
	bot.Action_ClearActions = function(_, stop)
		moves[#moves + 1] = stop and "clear" or "clear-queue"
	end
	bot.IsChanneling = function()
		return true
	end
	local names = {}
	for name in pairs(mods) do
		names[#names + 1] = name
	end
	bot.HasModifier = function(_, name)
		return mods[name] ~= nil
	end
	bot.NumModifiers = function()
		return #names
	end
	bot.GetModifierName = function(_, index)
		return names[index + 1] or ""
	end
	bot.GetModifierByName = function(_, name)
		for index, each in ipairs(names) do
			if each == name then
				return index - 1
			end
		end
		return -1
	end
	bot.GetModifierRemainingDuration = function(_, index)
		return mods[names[index + 1]] or 0
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	-- Game 240 t=2782: 0.95 -> 0.56 over the last second in two drops (390 HP a second: dead in about 1.4s).
	Stub.time = 10
	bot._maxHp, bot._hp = 1000, 560
	bot._lastWillHp = { { t = 9.0, hp = 950 }, { t = 9.5, hp = 700 } }
	return TpCut, bot, moves
end

local function printedWith(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("tp cut: a TP he would die in is cut by a stop and a move home (game 240)", function()
	local TpCut, bot, moves = botInTp({ modifier_teleporting = 2.5 })
	T.eq(TpCut.Tick(bot), true, "dies in about 1.4s, the TP needs 2.5s more: cut")
	T.eq(#moves, 2, "a stop and one move")
	T.eq(moves[1], "clear", "the stop comes first (game 243: a bare move left the TP on)")
	T.eq(bot._outpostHoldUntil, nil, "not under the outpost mode: its hold flag is left alone")
	T.ok(printedWith("[SHy-TP] t=10 sniper tp-cut why=ttd ttd=1.4 tpLeft=2.5 diesEarly=1.1"), "the cut line")
	Stub.time = 10.5
	T.eq(TpCut.Tick(bot), false, "no second move while the first is fresh")
	T.eq(#moves, 2, "still one move")
	bot.IsChanneling = function()
		return false
	end
	bot.HasModifier = function()
		return false
	end
	Stub.time = 11.6
	T.eq(TpCut.Tick(bot), false, "the follow-up gives no order")
	T.ok(printedWith("tp-cut-after channel=no tp=no"), "the effect line 1.5s after the move")
	T.eq(bot._tpCut, nil, "cleared")
	T.eq(printedWith("tp-cut-error"), nil, "no hook error")
end)

T.test("tp cut: under the outpost mode its hold keeps the move (Keeper's hold)", function()
	local TpCut, bot = botInTp({ modifier_teleporting = 2.5 })
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	T.eq(TpCut.Tick(bot), true, "cut")
	T.near(bot._outpostHoldUntil, 10.5, 1e-6, "the outpost Think gives no order over the move")
end)

T.test("tp cut: a TP that lands before he would die is kept (game 240)", function()
	local TpCut, bot, moves = botInTp({ modifier_teleporting = 1.0 })
	T.eq(TpCut.Tick(bot), false, "the TP lands in 1.0s, he dies in about 1.4s: keep")
	T.eq(#moves, 0, "no move")
	TpCut, bot, moves = botInTp({ modifier_teleporting = -2 })
	T.eq(TpCut.Tick(bot), false, "a negative read is unknown: keep")
	T.eq(#moves, 0, "no move on an unknown read")
	-- Game 136 t=1400: Keeper's TP home at 0.11 HP under Shallow Grave. He lives as long as the grave.
	TpCut, bot, moves = botInTp({ modifier_teleporting = 2.5, modifier_dazzle_shallow_grave = 3.0 })
	T.eq(TpCut.Tick(bot), false, "under Shallow Grave he outlives the TP: keep")
	T.eq(#moves, 0, "no move under the grave")
	-- Game 243 t=3817: a TP out of Rupture (hold_still.lua's bot._holdStill is on): a walk costs HP, keep it.
	TpCut, bot, moves = botInTp({ modifier_teleporting = 2.5 })
	bot._holdStill = { why = "rupture" }
	T.eq(TpCut.Tick(bot), false, "under Rupture the TP is the stand: keep")
	T.eq(#moves, 0, "no order under Rupture")
	T.ok(printedWith("tp-cut-skip why=move-costs hold=rupture"), "the skip line")
	-- The retreat-TP cancel already stopped it and waits for its result: no second stop.
	TpCut, bot, moves = botInTp({ modifier_teleporting = 2.5 })
	bot._retreatTpCancelAt = 9.9
	T.eq(TpCut.Tick(bot), false, "another cancel is on it: keep out")
	T.eq(#moves, 0, "no second stop")
	T.ok(printedWith("tp-cut-skip why=other-cancel hold=-"), "the skip line")
end)

T.test("tp cut: a bot that is not channelling costs one check", function()
	local TpCut, bot, moves = botInTp({})
	bot.IsChanneling = function()
		return false
	end
	local asked = 0
	bot.HasModifier = function()
		asked = asked + 1
		return false
	end
	T.eq(TpCut.Tick(bot), false, "nothing to cut")
	T.eq(asked, 0, "no modifier read")
	T.eq(#moves, 0, "no order")
end)
