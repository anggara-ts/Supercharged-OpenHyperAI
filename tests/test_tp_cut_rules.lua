-- bots/lib/systems/tp_cut_rules.lua and tp_cut.lua: a TP the enemy heroes would kill the bot in, for every bot (#676,
-- from Keeper of the Light's rule, #378). Maintainer 2026-12-31: an invisibility that ignores the channel first (no
-- cut), else a cut only for an escape usable now, else the TP goes on.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_cut_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/tp_cut_rules")
end

T.test("tp cut: he dies before the TP lands, or the TP is kept (game 240)", function()
	local R = rules()
	-- Game 240 t=2782: three heroes on Keeper in a TP for Roshan, 0.95 -> 0.56 in about a second (ttd about 1.4s).
	local s = { heroHit = true, ttd = 1.4, drops = 3, tpLeft = 2.5 }
	T.eq(R.DiesFirst(s), true, "dies before the TP lands")
	s.tpLeft = 1.0
	T.eq(R.DiesFirst(s), false, "the TP lands first: keep it")
	s.tpLeft, s.drops = 2.5, 1
	T.eq(R.DiesFirst(s), false, "one nuke is not yet a death")
	s.drops, s.heroHit = 3, false
	T.eq(R.DiesFirst(s), false, "no enemy hero hit him (creeps, a tower)")
	s.heroHit, s.ttd = true, nil
	T.eq(R.DiesFirst(s), false, "not losing HP")
	s.ttd, s.tpLeft = 1.4, 0
	T.eq(R.DiesFirst(s), false, "no TP time read: keep")
	s.tpLeft = -2
	T.eq(R.DiesFirst(s), false, "a negative read is unknown: keep")
	s = { heroHit = true, ttd = 1.6, drops = 2, tpLeft = 1.5 }
	T.eq(R.DiesFirst(s), false, "no margin: he would die 0.1s after it lands, keep")
end)

T.test("tp cut: invisibility first, then an escape, else keep the TP (maintainer 2026-12-31)", function()
	local R = rules()
	-- Smoke game of 95ba2b1, t=907: Earthshaker with nothing to escape with cut his TP, walked 316 and died.
	local action, why = R.Decide({})
	T.eq(action, nil, "nothing usable: keep the TP")
	T.eq(why, "no-escape", "the skip says why")
	T.eq(R.Decide({ escape = "item_force_staff" }), "cut", "an escape: stop and use it")
	T.eq(R.Decide({ invis = "item_glimmer_cape", escape = "item_blink" }), "save", "invisibility first: no cut")
	action, why = R.Decide({ invis = "item_glimmer_cape", detected = true })
	T.eq(action, nil, "seen through it (Dust, a Sentry): no save")
	T.eq(why, "no-escape", "and nothing else")
	T.eq(R.Decide({ invis = "item_glimmer_cape", detected = true, escape = "item_manta" }), "cut", "detected: escape")
	action, why = R.Decide({ invisible = true, escape = "item_blink" })
	T.eq(why, "invisible", "already hidden and not seen: the save is working, no cut")
	T.eq(R.Decide({ invisible = true, detected = true, escape = "item_blink" }), "cut", "hidden but seen: escape")
	-- Game 243 (Rupture): no cut, but the invisibility does not move him.
	action, why = R.Decide({ moveCosts = true, escape = "item_blink" })
	T.eq(action, nil, "under Rupture no cut")
	T.eq(why, "move-costs", "the skip says why")
	T.eq(R.Decide({ moveCosts = true, invis = "weaver_shukuchi" }), "save", "under Rupture the invisibility still goes")
	action, why = R.Decide({ otherCancel = true, invis = "item_glimmer_cape", escape = "item_blink" })
	T.eq(why, "other-cancel", "the retreat or fight TP cancel is already on it")
end)

T.test("tp cut: which escapes are usable now", function()
	local R = rules()
	local items = {}
	for _, entry in ipairs(R.ESCAPE_ITEMS) do
		items[entry.name] = entry
	end
	local ctx = { physical = true, rooted = false, muted = false, silenced = false, facingOk = true }
	T.ok(R.EscapeOk(items.item_ghost, ctx), "Ghost Scepter against right-clicks")
	T.ok(not R.EscapeOk(items.item_black_king_bar, ctx), "no BKB against right-clicks")
	ctx.physical = false
	T.ok(R.EscapeOk(items.item_black_king_bar, ctx), "BKB against spells")
	T.ok(not R.EscapeOk(items.item_ghost, ctx), "no Ghost Scepter against spells")
	ctx.rooted = true
	T.ok(not R.EscapeOk(items.item_blink, ctx), "no Blink while rooted (ROOT_DISABLES)")
	T.ok(R.EscapeOk(items.item_force_staff, ctx), "Force Staff has no ROOT_DISABLES")
	ctx.rooted, ctx.facingOk = false, false
	T.ok(not R.EscapeOk(items.item_force_staff, ctx), "Force Staff pushes the way he faces: not toward the enemies")
	ctx.facingOk, ctx.muted = true, true
	T.ok(not R.EscapeOk(items.item_manta, ctx), "muted: no items")
	local spell = { name = "antimage_blink", item = false, move = true }
	T.ok(R.EscapeOk(spell, ctx), "muted: spells still go")
	ctx.silenced = true
	T.ok(not R.EscapeOk(spell, ctx), "silenced: no spells")
	for _, entry in ipairs(R.INVIS) do
		T.ok(entry.cast == "self" or entry.cast == "none", "invisibility cast type: " .. entry.name)
	end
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

-- TpCut.Tick on the stub bot. mods: modifier name -> seconds left (the TP's modifier_teleporting read, a Shallow
-- Grave's). items: item names in slots 0.. (castable).
local function botInTp(mods, items)
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/tp_cut"] = nil
	local TpCut = require(GetScriptDirectory() .. "/lib/systems/tp_cut")
	local bot = GetBot()
	local orders = {}
	bot.Action_MoveToLocation = function()
		orders[#orders + 1] = "move"
	end
	-- Game 243: a move alone did not end the TP; the stop comes before the escape.
	bot.Action_ClearActions = function(_, stop)
		orders[#orders + 1] = stop and "clear" or "clear-queue"
	end
	bot.Action_UseAbility = function(_, ability)
		orders[#orders + 1] = "cast " .. ability:GetName()
	end
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		orders[#orders + 1] = "cast " .. ability:GetName() .. (target == bot and " self" or " other")
	end
	bot.Action_UseAbilityOnLocation = function(_, ability)
		orders[#orders + 1] = "cast " .. ability:GetName() .. " point"
	end
	bot.IsChanneling = function()
		return true
	end
	local slots = {}
	for index, name in ipairs(items or {}) do
		local item = Stub.newAbility(name, bot)
		item.IsFullyCastable = function()
			return true
		end
		slots[name] = index - 1
		bot._items[index - 1] = item
	end
	bot.FindItemSlot = function(_, name)
		return slots[name] or -1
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
	return TpCut, bot, orders
end

local function printedWith(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("tp cut: with no escape the TP goes on (smoke game 95ba2b1, t=907)", function()
	local TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5 })
	T.eq(TpCut.Tick(bot), false, "no order")
	T.eq(#orders, 0, "no stop, no walk")
	T.ok(printedWith("tp-cut-skip why=no-escape hold=- invis=- detected=no ttd=1.4 tpLeft=2.5"), "the skip line")
	T.eq(printedWith("tp-cut-error"), nil, "no hook error")
end)

T.test("tp cut: an escape item is used right after the stop, and the follow-up says how it went", function()
	local TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5 }, { "item_manta" })
	T.eq(TpCut.Tick(bot), true, "dies in about 1.4s, the TP needs 2.5s more: cut for Manta")
	T.eq(orders[1], "clear", "the stop comes first (game 243: a bare move left the TP on)")
	T.eq(orders[2], "cast item_manta", "then the escape, in the same think")
	T.eq(bot._outpostHoldUntil, nil, "not under the outpost mode: its hold flag is left alone")
	T.ok(printedWith("[SHy-TP] t=10 sniper tp-cut why=ttd escape=item_manta ttd=1.4 tpLeft=2.5 diesEarly=1.1"), "cut")
	Stub.time = 10.5
	T.eq(TpCut.Tick(bot), false, "nothing new while the cut is fresh")
	T.eq(#orders, 2, "no second order")
	bot.IsChanneling = function()
		return false
	end
	bot.HasModifier = function()
		return false
	end
	Stub.time = 11.6
	T.eq(TpCut.Tick(bot), false, "the follow-up gives no order")
	T.ok(printedWith("tp-cut-after channel=no tp=no"), "the effect line 1.5s after the cut")
	T.ok(printedWith("escape=item_manta mode="), "it names the escape")
	T.eq(bot._tpCut, nil, "cleared")
end)

T.test("tp cut: Glimmer Cape during the TP, no stop; the TP goes on after it", function()
	local TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5 }, { "item_manta", "item_glimmer_cape" })
	T.eq(TpCut.Tick(bot), true, "the invisibility goes first")
	T.eq(#orders, 1, "one order, no stop")
	T.eq(orders[1], "cast item_glimmer_cape self", "on himself")
	T.ok(printedWith("tp-save why=invis ability=item_glimmer_cape ttd=1.4 tpLeft=2.5"), "the save line")
	Stub.time = 10.2
	T.eq(TpCut.Tick(bot), false, "waits for the fade")
	T.eq(#orders, 1, "no other order meanwhile")
	bot.IsInvisible = function()
		return true
	end
	Stub.time = 10.6
	-- Still losing HP fast (two more drops in the last second).
	bot._lastWillHp = { { t = 9.9, hp = 800 }, { t = 10.2, hp = 700 } }
	T.eq(TpCut.Tick(bot), false, "hidden: no cut for the Manta")
	T.ok(printedWith("tp-save-after channel=yes tp=yes invisible=yes"), "the TP went on (IGNORE_CHANNEL)")
	T.ok(printedWith("tp-cut-skip why=invisible"), "the skip says why")
	T.eq(#orders, 1, "still the one order")
end)

T.test("tp cut: detected, under Rupture, another cancel, a grave or a TP that lands first", function()
	-- Dust on him: the Glimmer would not hide him, so the Manta goes.
	local TpCut, bot, orders = botInTp(
		{ modifier_teleporting = 2.5, modifier_item_dustofappearance = 10 },
		{ "item_glimmer_cape", "item_manta" }
	)
	T.eq(TpCut.Tick(bot), true, "detected: the escape")
	T.eq(orders[2], "cast item_manta", "not the Glimmer")
	-- Game 243 t=3817: a TP out of Rupture (hold_still.lua's bot._holdStill is on): a walk costs HP, keep it.
	TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5 }, { "item_manta" })
	bot._holdStill = { why = "rupture" }
	T.eq(TpCut.Tick(bot), false, "under Rupture the TP is the stand: keep")
	T.eq(#orders, 0, "no order under Rupture")
	T.ok(printedWith("tp-cut-skip why=move-costs hold=rupture"), "the skip line")
	-- The retreat-TP cancel already stopped it and waits for its result: no second stop.
	TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5 }, { "item_manta" })
	bot._retreatTpCancelAt = 9.9
	T.eq(TpCut.Tick(bot), false, "another cancel is on it: keep out")
	T.eq(#orders, 0, "no second stop")
	T.ok(printedWith("tp-cut-skip why=other-cancel"), "the skip line")
	-- Game 136 t=1400: Keeper's TP home at 0.11 HP under Shallow Grave. He lives as long as the grave.
	TpCut, bot, orders = botInTp({ modifier_teleporting = 2.5, modifier_dazzle_shallow_grave = 3.0 }, { "item_manta" })
	T.eq(TpCut.Tick(bot), false, "under Shallow Grave he outlives the TP: keep")
	T.eq(#orders, 0, "no order under the grave")
	TpCut, bot, orders = botInTp({ modifier_teleporting = 1.0 }, { "item_manta" })
	T.eq(TpCut.Tick(bot), false, "the TP lands in 1.0s, he dies in about 1.4s: keep")
	T.eq(#orders, 0, "no order")
end)

T.test("tp cut: under the outpost mode its hold keeps the cast (Keeper's hold)", function()
	local TpCut, bot = botInTp({ modifier_teleporting = 2.5 }, { "item_manta" })
	bot.GetActiveMode = function()
		return BOT_MODE_OUTPOST or 26
	end
	T.eq(TpCut.Tick(bot), true, "cut")
	T.near(bot._outpostHoldUntil, 10.5, 1e-6, "the outpost Think gives no order over the cast")
end)

T.test("tp cut: a bot that is not channelling costs one check", function()
	local TpCut, bot, orders = botInTp({})
	bot.IsChanneling = function()
		return false
	end
	local asked = 0
	bot.HasModifier = function()
		asked = asked + 1
		return false
	end
	T.eq(TpCut.Tick(bot), false, "nothing to do")
	T.eq(asked, 0, "no modifier read")
	T.eq(#orders, 0, "no order")
end)

T.test("glimmer: a running ally includes one in a TP and a human running away (#676)", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(src, "function Usage.AllyRunningAway(ally, enemies)", 1, true) ~= nil, "the helper")
	T.ok(string.find(src, "and Usage.AllyRunningAway(ally, nearbyEnemies)", 1, true) ~= nil, "the Glimmer asks it")
	T.ok(string.find(src, "glimmer why=save-ally ally=%s tp=%s", 1, true) ~= nil, "the log line")
end)
