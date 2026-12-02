-- bots/lib/systems/shadow_realm_rules.lua (#48): Dark Willow's Shadow Realm hold, bonus damage and the escape TP.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow" })
	return require(GetScriptDirectory() .. "/lib/systems/shadow_realm_rules")
end

T.test("shadow realm: the bonus grows to its maximum at 3s", function()
	local R = load()
	-- Datafeed hero 119: damage 120/200/280/360, max_damage_duration 3.
	T.eq(R.BonusDamage(360, 0, 3), 0, "at the cast")
	T.near(R.BonusDamage(360, 1.5, 3), 180, 0.01, "half way")
	T.eq(R.BonusDamage(360, 3, 3), 360, "full at 3s")
	T.eq(R.BonusDamage(360, 4.5, 3), 360, "no more after 3s")
end)

T.test("shadow realm: hold, close in or hit", function()
	local R = load()
	local base = {
		since = 1,
		maxTime = 3,
		dist = 700,
		holdRange = 1100,
		predictedDist = 720,
		canFollow = true,
		killNow = false,
		allyNeeds = false,
	}
	local function step(over)
		local o = {}
		for k, v in pairs(base) do
			o[k] = v
		end
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.HoldStep(o)
	end
	T.eq(step(), "hold", "in range, 1s in: wait for the damage")
	T.eq(select(2, step({ since = 3 })), "max", "full bonus: hit")
	T.eq(select(2, step({ since = 4.5, maxTime = 6 })), "end", "the realm is about to end (a longer max time)")
	T.eq(select(2, step({ killNow = true })), "kill", "the hit kills now")
	T.eq(select(2, step({ allyNeeds = true })), "ally", "an ally needs the damage")
	T.eq(step({ dist = 1050, predictedDist = 1060 }), "close", "near the edge, she can follow: step after it")
	T.eq(
		select(2, step({ dist = 1050, predictedDist = 1150, canFollow = false })),
		"leave",
		"walking out of range faster than her: hit now"
	)
	T.eq(step({ dist = 1300, predictedDist = 1320 }), "close", "out of range: close in")
end)

T.test("shadow realm: the escape TP fits inside the realm (game 067, 17:06)", function()
	local R = load()
	-- 5s realm, 3s TP channel (7.42 items_all.txt).
	T.eq(R.TpFits(0.1, 5, 3, 0.3), true, "right after the cast")
	T.eq(R.TpFits(1.7, 5, 3, 0.3), true, "1.7s in: ends at 4.7s")
	T.eq(R.TpFits(4, 5, 3, 0.3), false, "game 067: 4s in, the channel outlasts the realm")
end)

T.test("dark willow: the realm helpers run on the stub", function()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local okC, err = pcall(X.ConsiderShadowRealm)
	T.ok(okC, "ConsiderShadowRealm: " .. tostring(err))
	for _, why in ipairs({ "attack", "retreat" }) do
		local okS, errS = pcall(X.StartShadowRealm, why, nil)
		T.ok(okS, "StartShadowRealm " .. why .. ": " .. tostring(errS))
		local okT, errT = pcall(X.ShadowRealmTick)
		T.ok(okT, "ShadowRealmTick " .. why .. ": " .. tostring(errT))
	end
	local okSk, errSk = pcall(X.SkillsComplement)
	T.ok(okSk, "SkillsComplement: " .. tostring(errSk))
end)

-- Drives the realm tick through the hold, the full-bonus hit and the escape TP (the stub alone stops at "no cast").
local function realmBot()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 100 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local realm = bot:GetAbilityByName("dark_willow_shadow_realm")
	realm.GetCooldownTimeRemaining = function()
		return 15
	end
	local orders = {}
	bot.Action_MoveToLocation = function()
		orders[#orders + 1] = "move"
	end
	bot.Action_AttackUnit = function()
		orders[#orders + 1] = "attack"
	end
	bot.Action_UseAbilityOnLocation = function(_, ability)
		orders[#orders + 1] = "use:" .. ability:GetName()
	end
	return bot, X, orders
end

T.test("dark willow: an attack realm holds, then hits at 3s", function()
	local bot, X, orders = realmBot()
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetAttackRange = function()
		return 475
	end
	local target = T.stub.teams[TEAM_DIRE][1]
	target._loc = bot._loc + Vector(700, 0, 0)
	X.StartShadowRealm("attack", target)
	T.stub.time = 101
	T.eq(X.ShadowRealmTick(), false, "1s in: a hold move, spells may still go out")
	T.eq(orders[#orders], "move", "she moves, she does not attack")
	T.eq(bot._attackHold(), true, "the attack mode is held")
	T.stub.time = 103.05
	T.eq(X.ShadowRealmTick(), true, "3s in: the hit")
	T.eq(orders[#orders], "attack", "attack order")
	T.eq(bot._dwRealm.released, "max", "release=max")
	T.eq(bot._attackHold(), false, "the attack mode attacks again")
	T.stub.time = 105.5
	X.ShadowRealmTick()
	T.eq(bot._dwRealm, nil, "the realm is over")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "shadow-realm why=attack held=3.05", 1, true) ~= nil, line)
	T.ok(string.find(line, "release=max", 1, true) ~= nil, line)
end)

T.test("dark willow: an escape realm starts the TP at once (game 067, 17:06)", function()
	local bot, X, orders = realmBot()
	-- 10% HP, alone (the stub's ally list ignores the mode filter: move the allies away).
	bot._hp = 100
	for _, ally in ipairs(T.stub.teams[bot._team]) do
		if ally ~= bot then
			ally._loc = Vector(0, 0, 0)
		end
	end
	bot.DistanceFromFountain = function()
		return 9000
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	local scroll = T.stub.newAbility("item_tpscroll", bot, false)
	scroll.IsFullyCastable = function()
		return true
	end
	bot._items[15] = scroll
	bot.FindItemSlot = function(_, name)
		return name == "item_tpscroll" and 15 or -1
	end
	X.StartShadowRealm("retreat", nil)
	T.stub.time = 100.1
	T.eq(X.ShadowRealmTick(), true, "the TP order: " .. tostring(bot._dwRealm and bot._dwRealm.tp))
	T.eq(orders[#orders], "use:item_tpscroll", "TP scroll used")
	T.eq(bot._dwRealm.tp, "ordered", "ordered")
	bot.IsChanneling = function()
		return true
	end
	T.stub.time = 100.3
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.tp, "now", "the channel started")
	T.stub.time = 105.3
	X.ShadowRealmTick()
	T.ok(bot._dwRealm ~= nil, "the last tick stays open, in case she dies on it")
	T.stub.time = 105.4
	X.ShadowRealmTick()
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "why=retreat", 1, true) ~= nil and string.find(line, "tp=now", 1, true) ~= nil, line)
end)

-- Game 068: she died in a retreat realm and the end line printed at respawn with stale values (t=2274 held=51.10,
-- died 2225). Now it ends as release=died at the last tick she was alive.
T.test("dark willow: a realm she dies in ends as release=died at her last tick", function()
	local bot, X = realmBot()
	X.StartShadowRealm("retreat", nil)
	T.stub.time = 101
	X.ShadowRealmTick()
	T.ok(bot._dwRealm ~= nil, "1s in: still in the realm")
	-- Dead: no tick runs until she respawns 49s later.
	T.stub.time = 151
	X.ShadowRealmTick()
	T.eq(bot._dwRealm, nil, "the realm is over")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "t=101 dark_willow shadow-realm why=retreat held=1.00 ended=1.00", 1, true) ~= nil, line)
	T.ok(string.find(line, "release=stale", 1, true) ~= nil, "no death counted: stale " .. line)
	-- A tick while she is dead (the realm was cast at 151).
	X.StartShadowRealm("retreat", nil)
	T.stub.time = 152
	X.ShadowRealmTick()
	bot._alive = false
	T.stub.time = 153
	X.ShadowRealmTick()
	bot._alive = true
	T.eq(bot._dwRealm, nil, "ended when dead")
	line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "t=152 dark_willow shadow-realm why=retreat held=1.00", 1, true) ~= nil, line)
	T.ok(string.find(line, "release=died", 1, true) ~= nil, line)
end)

-- Game 092 t=2074: the duration elapsed (held=5.23) on the tick she died, and the line said release=-
-- because she still read as alive. The death shows on the next think.
T.test("dark willow: dying on the realm's last tick says release=died (#203, game 092)", function()
	local bot, X = realmBot()
	X.StartShadowRealm("retreat", nil, "cornered")
	T.stub.time = 105.23
	X.ShadowRealmTick()
	T.ok(bot._dwRealm ~= nil, "the ran-out tick does not close the record")
	for _, earlier in ipairs(T.stub.printed) do
		T.ok(string.find(earlier, "shadow-realm why=", 1, true) == nil, "no end line yet: " .. earlier)
	end
	bot._alive = false
	T.stub.time = 105.3
	X.ShadowRealmTick()
	T.eq(bot._dwRealm, nil, "ended once the death is visible")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "t=105 dark_willow shadow-realm why=retreat", 1, true) ~= nil, line)
	T.ok(string.find(line, "held=5.23", 1, true) ~= nil, line)
	T.ok(string.find(line, "release=died", 1, true) ~= nil, line)
	T.ok(string.find(line, "release=-", 1, true) == nil, line)
end)

T.test("shadow realm: when to cast (game 069, #48)", function()
	local R = load()
	-- Attack realm: under 60% HP or more enemy heroes within 1200 than our heroes (her included).
	T.eq(R.AttackSkip(0.9, 1, 1), nil, "1v1 at 90%")
	T.eq(R.AttackSkip(0.9, 2, 2), nil, "2v2")
	T.eq(R.AttackSkip(0.45, 1, 3), "low-hp", "14:01: cast at 45% HP")
	T.eq(R.AttackSkip(0.99, 3, 2), "outnumbered", "12:55: 3 enemies, she and 1 ally")
	T.eq(R.AttackSkip(0.66, 4, 2), "outnumbered", "44:59: 4 enemies, she and 1 ally")
	-- Escape realm.
	local function escape(retreating, engaging, hp, hit)
		return R.Escape({ retreating = retreating, engaging = engaging, hp = hp, hit = hit })
	end
	T.eq(escape(true, false, 0.5, false), "retreat", "retreating at 50%")
	T.eq(escape(true, false, 1.0, true), "retreat", "retreating at full HP, hit by a hero")
	T.eq(select(2, escape(true, false, 1.0, false)), "full-hp", "9:39: retreating at full HP, not hit")
	T.eq(escape(true, false, 0.85, false), nil, "retreating at 85%, not hit: no realm")
	T.eq(escape(false, false, 0.5, true), "hit", "24:43: pushing at 50%, hit by a hero")
	T.eq(escape(false, false, 0.5, false), nil, "pushing at 50%, not hit")
	T.eq(escape(false, false, 0.7, true), nil, "pushing at 70%, hit")
	T.eq(escape(false, true, 0.5, true), nil, "in a fight mode the attack and dodge rules decide")
	T.eq(escape(true, true, 0.3, true), "retreat", "cornered (retreating and engaging): escape")
	-- Release reasons, the early drop.
	T.eq(R.JoinRelease(nil, "died"), "died", "only died")
	T.eq(R.JoinRelease("mode", "died"), "mode+died", "44:59: both kept")
	T.eq(R.JoinRelease("died", "died"), "died", "no repeat")
	T.eq(R.EarlyDrop(nil, 0.67, 5), true, "5:03: gone after 0.67s, nothing released it")
	T.eq(R.EarlyDrop("max", 3.3, 5), false, "the hit ended it")
	T.eq(R.EarlyDrop(nil, 4.9, 5), false, "ran out")
end)

-- Everything but Shadow Realm out of reach, one enemy hero 400 away, the other heroes far.
local function castBot(mode, hpRatio, hit)
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 600 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local realm = bot:GetAbilityByName("dark_willow_shadow_realm")
	realm.IsFullyCastable = function()
		return true
	end
	local enemy = nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero ~= bot then
			hero._loc = bot._loc + Vector(5000, 5000, 0)
			if enemy == nil and hero._team ~= bot._team then
				enemy = hero
			end
		end
	end
	enemy._loc = bot._loc + Vector(400, 0, 0)
	bot._hp = bot._maxHp * hpRatio
	bot.GetActiveMode = function()
		return mode
	end
	bot.GetActiveModeDesire = function()
		return 0.8
	end
	bot.DistanceFromFountain = function()
		return 6000
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return hit
	end
	local used = {}
	bot.Action_UseAbility = function(_, ability)
		used[#used + 1] = ability:GetName()
	end
	return bot, X, used
end

local function printedWith(text)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("dark willow: an escape realm when hit under 60% HP while pushing (game 069, 24:43)", function()
	local _, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 0.5, true)
	X.SkillsComplement()
	T.eq(used[#used], "dark_willow_shadow_realm", "Shadow Realm cast")
	local line = printedWith("shadow-realm-cast why=retreat")
	T.ok(line ~= nil and string.find(line, "rule=hit", 1, true) ~= nil, tostring(line))
end)

T.test("dark willow: no retreat realm at full HP when no hero hit her (game 069, 9:39)", function()
	local _, X, used = castBot(BOT_MODE_RETREAT, 1.0, false)
	X.SkillsComplement()
	T.eq(#used, 0, "no realm")
	T.ok(printedWith("shadow-realm-skip kind=retreat why=full-hp") ~= nil, "the skip is logged")
end)

-- Game 069, 44:59: "release=died" lost the first reason.
T.test("dark willow: a release before her death keeps both reasons", function()
	local bot, X = realmBot()
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	local target = T.stub.teams[TEAM_DIRE][1]
	target._loc = bot._loc + Vector(600, 0, 0)
	X.StartShadowRealm("attack", target)
	T.stub.time = 100.5
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.released, "mode", "the mode left attack")
	bot._alive = false
	T.stub.time = 101
	X.ShadowRealmTick()
	bot._alive = true
	T.eq(bot._dwRealm, nil, "ended")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "release=mode+died", 1, true) ~= nil, line)
end)

-- Game 069, 5:03 9:40 45:55: realms gone after 0.67-1.17s with release=-.
T.test("dark willow: an early realm drop says what she was doing", function()
	local bot, X = realmBot()
	local inRealm = true
	bot.HasModifier = function(_, name)
		return inRealm and name == "modifier_dark_willow_shadow_realm_buff"
	end
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	X.StartShadowRealm("retreat", nil)
	T.stub.time = 100.4
	X.ShadowRealmTick()
	T.ok(bot._dwRealm ~= nil and bot._dwRealm.modSeen ~= nil, "in the realm")
	inRealm = false
	bot.GetLastAttackTime = function()
		return 100.8
	end
	T.stub.time = 101
	X.ShadowRealmTick()
	T.eq(bot._dwRealm, nil, "ended")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "release=-", 1, true) ~= nil, line)
	T.ok(string.find(line, "drop-mode=" .. BOT_MODE_RETREAT .. ">" .. BOT_MODE_RETREAT, 1, true) ~= nil, line)
	T.ok(string.find(line, "attacked=yes", 1, true) ~= nil, line)
end)

T.test("shadow realm: one cast order, a spaced re-send, then give up (#203, game 079 t=356)", function()
	local R = load()
	T.eq(R.CastStep(0.03, 0.03, 1), "wait", "the next think: no new order")
	T.eq(R.CastStep(0.31, 0.31, 1), "resend", "not taken after 0.3s: one more")
	T.eq(R.CastStep(0.5, 0.19, 2), "wait", "the re-send is spaced")
	T.eq(R.CastStep(0.95, 0.35, 3), "wait", "at most 3 orders")
	T.eq(R.CastStep(1.0, 0.4, 3), "give-up", "1s: give up")
end)

-- Game 079 t=356: the cast line and the order 14 times in one second (the realm record restarted every think, so
-- the no-cast check never fired), then release=stale.
T.test("dark willow: a pending realm cast is ordered once and logged once", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 100 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local realm = bot:GetAbilityByName("dark_willow_shadow_realm")
	local cooldown = 0
	realm.GetCooldownTimeRemaining = function()
		return cooldown
	end
	realm.IsFullyCastable = function()
		return cooldown <= 0
	end
	local uses = 0
	bot.Action_UseAbility = function()
		uses = uses + 1
	end
	bot.Action_MoveToLocation = function() end
	local function castLines()
		local count = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, "shadow-realm-cast", 1, true) then
				count = count + 1
			end
		end
		return count
	end
	X.StartShadowRealm("attack", nil, "attack")
	local at = bot._dwRealm.at
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 100, "the cast hold is up while the cast is pending")
	for _, t in ipairs({ 100.03, 100.06, 100.1 }) do
		T.stub.time = t
		X.SkillsComplement()
	end
	T.eq(bot._dwRealm.at, at, "the same realm record (not restarted every think)")
	T.eq(castLines(), 1, "one cast line")
	T.eq(uses, 0, "no new order in the first 0.3s")
	T.stub.time = 100.35
	X.SkillsComplement()
	T.eq(uses, 1, "one re-send after 0.3s")
	T.eq(bot._dwRealm.orders, 2, "orders=2")
	cooldown = 15
	T.stub.time = 100.4
	X.ShadowRealmTick()
	T.near(bot._dwRealm.tookAt, 0.4, 0.001, "took at 0.4")
	T.eq(bot._castHoldUntil, nil, "the cast hold ends once it took")
	-- A cast that never takes ends as release=no-cast with what blocked it.
	cooldown = 0
	bot._dwRealm = nil
	X.StartShadowRealm("attack", nil, "attack")
	for _, t in ipairs({ 100.5, 100.85, 101.2, 101.55 }) do
		T.stub.time = t
		X.ShadowRealmTick()
	end
	T.eq(bot._dwRealm, nil, "given up")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "release=no-cast", 1, true) ~= nil, line)
	T.ok(string.find(line, "orders=3 took=no", 1, true) ~= nil, line)
	T.ok(string.find(line, "block=", 1, true) ~= nil, line)
	T.eq(bot._castHoldUntil, nil, "no hold left")
end)

-- Game 073: 4 rule=hit realms in push / defend ended by her own attack (drop-act=4 attacked=yes).
T.test("dark willow: an escape realm holds the modes and walks her home (#203 item 1)", function()
	local bot, X, orders = realmBot()
	bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	bot.HasModifier = function(_, name)
		return name == "modifier_dark_willow_shadow_realm_buff"
	end
	X.StartShadowRealm("retreat", nil, "hit")
	T.ok(bot._dwEscapeHoldUntil ~= nil and bot._dwEscapeHoldUntil > 105, "outpost hold until the realm ends")
	T.ok(bot._castHoldUntil ~= nil and bot._castHoldUntil > 105, "item-think hold until the realm ends")
	T.eq(type(X.CastHoldTick), "function", "the item think's hold tick")
	T.stub.time = 101
	T.eq(X.ShadowRealmTick(), false, "a move, spells may still go out")
	T.eq(orders[#orders], "move", "move-only")
	T.stub.time = 103
	local before = #orders
	X.CastHoldTick()
	T.eq(orders[before + 1], "move", "still walking home")
	T.stub.time = 105.5
	X.ShadowRealmTick()
	T.ok(bot._dwRealm ~= nil, "the last tick stays open")
	T.stub.time = 105.6
	X.ShadowRealmTick()
	T.eq(bot._dwRealm, nil, "the realm is over")
	T.eq(bot._dwEscapeHoldUntil, nil, "outpost hold cleared")
	T.eq(bot._castHoldUntil, nil, "item-think hold cleared")
	local line = T.stub.printed[#T.stub.printed] or ""
	T.ok(string.find(line, "hold=yes", 1, true) ~= nil, line)
end)

T.test("dark willow: the outpost mode takes her during an escape realm (#203 item 1)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 300 })
	local ok, err = T.stub.load("mode_outpost_generic")
	T.ok(ok, tostring(err))
	bot._dwEscapeHoldUntil = 305
	local okD, desire = pcall(GetDesire)
	T.ok(okD, "GetDesire: " .. tostring(desire))
	T.near(desire, BOT_DESIRE_OVERRIDE * 1.5, 1e-9, "the hold desire, above retreat")
	T.ok(bot._outpostHoldUntil ~= nil and bot._outpostHoldUntil > 300, "Think gives no order")
	bot._dwEscapeHoldUntil = nil
	bot._outpostHoldUntil = nil
	local okN, after = pcall(GetDesire)
	T.ok(okN and after < BOT_DESIRE_OVERRIDE * 1.5, "no hold without a realm: " .. tostring(after))
end)

T.test("shadow realm: the cornered realm (#203, game 083 47:06)", function()
	local R = load()
	local function cornered(over)
		local o = { enemiesNear = 0, alliesNear = 0, enemies = 0, ourHeroes = 1, jump = false }
		for k, v in pairs(over) do
			o[k] = v
		end
		return R.Cornered(o)
	end
	T.eq(cornered({ enemiesNear = 3, enemies = 3 }), "crowd", "47:07: 3 enemies within 900, no ally")
	T.eq(cornered({ enemiesNear = 3, enemies = 3, alliesNear = 1, ourHeroes = 2 }), nil, "an ally near: no")
	T.eq(cornered({ enemiesNear = 2, enemies = 3 }), nil, "only 2 within 900")
	T.eq(cornered({ charge = 900 }), "charge", "the charge on her, Spirit Breaker 900 away")
	T.eq(cornered({ charge = 2000 }), nil, "the charge from far: it would land after the realm")
	T.eq(cornered({ jump = true, enemies = 2 }), "jump", "a jump-in with a second enemy near")
	T.eq(cornered({ jump = true, enemies = 1 }), nil, "a lone jump-in: the hit rule decides")
	T.eq(cornered({ jump = true, enemies = 2, ourHeroes = 3 }), nil, "a jump-in into more of ours")
	T.eq(cornered({ jump = true, enemies = 2, ourHeroes = 2 }), nil, "an even 2v2: no escape walk")
	-- The jump-in.
	T.eq(R.Jump(1162, 0.1, 200, 0.1), "jump", "Templar Assassin's blink from 1162")
	T.eq(R.Jump(nil, nil, 300, 0.1), "appear", "out of the fog next to her")
	T.eq(R.Jump(700, 0.1, 400, 0.1), nil, "walked 300 closer")
	T.eq(R.Jump(1300, 0.1, 600, 0.1), nil, "landed 600 away: not next to her")
	T.eq(R.Jump(nil, nil, 300, 2.0), nil, "her own think had a gap: no read")
	T.eq(R.Jump(nil, nil, 300, nil), nil, "her first sample")
	T.eq(R.Jump(1300, 1.0, 300, 0.1), "appear", "last seen 1s ago")
	-- Game 092: her own Blink. The gap to him closed; he did not move.
	T.eq(R.Jump(714, 0.03, 121, 0.03, 0), nil, "her blink: the enemy did not move")
	T.eq(R.Jump(1109, 0.03, 155, 0.03, 40), nil, "the enemy only walked a step")
	T.eq(R.Jump(1162, 0.1, 200, 0.1, 1000), "jump", "the enemy's own blink")
	T.eq(R.Jump(714, 0.03, 121, 0.03, nil), "jump", "no position sample: the distance read stays")
	T.eq(R.HoldRanOut(nil, false, true, false), true, "time is up and she still reads alive: wait")
	T.eq(R.HoldRanOut(nil, true, true, false), false, "the wait already happened: end")
	T.eq(R.HoldRanOut("max", false, true, false), false, "the hit already released it")
	T.eq(R.HoldRanOut(nil, false, true, true), false, "an early drop ends now")
	T.eq(R.HoldRanOut(nil, false, false, false), false, "not the duration end")
end)

T.test("dark willow: a cornered realm at full HP, before Bramble Maze (game 083 47:06)", function()
	local bot, X, used = castBot(BOT_MODE_DEFEND_TOWER_MID, 0.98, false)
	local maze = bot:GetAbilityByName("dark_willow_bramble_maze")
	maze.IsFullyCastable = function()
		return true
	end
	local n = 0
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team and n < 3 then
			n = n + 1
			hero._loc = bot._loc + Vector(300 * n - 100, 100, 0)
		end
	end
	X.SkillsComplement()
	T.eq(used[1], "dark_willow_shadow_realm", "the realm, not the maze")
	local line = printedWith("shadow-realm-cast why=retreat")
	T.ok(line ~= nil and string.find(line, "rule=cornered", 1, true) ~= nil, tostring(line))
	line = printedWith("realm-cornered trigger=crowd")
	T.ok(line ~= nil and string.find(line, "near=3 allies=0", 1, true) ~= nil, tostring(line))
	T.eq(bot._dwRealm ~= nil and bot._dwRealm.hold, true, "an escape realm: the hold walks her home")
end)

T.test("dark willow: her own blink is not an enemy jump (#203, game 092)", function()
	local bot, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 0.9, false)
	local enemy = nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team then
			enemy = hero
			break
		end
	end
	enemy._loc = bot._loc + Vector(0, 1100, 0)
	X.SkillsComplement()
	T.eq(#used, 0, "no realm before she moves")
	T.eq(printedWith("jump-seen"), nil, "no jump-seen yet")
	T.stub.time = T.stub.time + 0.1
	-- She blinks to 120 from him. He stays where he was.
	bot._loc = enemy._loc + Vector(0, -120, 0)
	X.SkillsComplement()
	T.eq(printedWith("jump-seen"), nil, "her blink is not via=tracked")
	T.eq(#used, 0, "no realm from her own blink")
end)

T.test("dark willow: a jump-in with a second enemy near casts the realm", function()
	local bot, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 0.9, false)
	local near, jumper = nil, nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team then
			if near == nil then
				near = hero
			elseif jumper == nil then
				jumper = hero
			end
		end
	end
	near._loc = bot._loc + Vector(800, 0, 0)
	jumper._loc = bot._loc + Vector(0, 1300, 0)
	X.SkillsComplement()
	T.eq(#used, 0, "no realm: nobody jumped yet")
	T.stub.time = T.stub.time + 0.1
	jumper._loc = bot._loc + Vector(0, 250, 0)
	X.SkillsComplement()
	T.eq(used[1], "dark_willow_shadow_realm", "the realm after the blink")
	local line = printedWith("realm-cornered trigger=jump")
	T.ok(line ~= nil and string.find(line, "kind=jump from=1300 to=250", 1, true) ~= nil, tostring(line))
end)

T.test("dark willow: two enemies of one name are not read as a jump", function()
	local bot, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 0.9, false)
	local first, second = nil, nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team then
			if first == nil then
				first = hero
			elseif second == nil then
				second = hero
			end
		end
	end
	-- Two Meepos: one 300 away, one 1100 away, neither moving.
	first._name = "npc_dota_hero_meepo"
	second._name = "npc_dota_hero_meepo"
	first._loc = bot._loc + Vector(300, 0, 0)
	second._loc = bot._loc + Vector(0, 1100, 0)
	X.SkillsComplement()
	T.stub.time = T.stub.time + 0.1
	X.SkillsComplement()
	T.stub.time = T.stub.time + 0.1
	X.SkillsComplement()
	T.eq(#used, 0, "no realm: nobody jumped")
	T.eq(printedWith("realm-cornered"), nil, "no cornered line")
end)

T.test("shadow realm: an appear is a jump-in only when it can't be a walk (#203, game 087 t=1108)", function()
	local R = load()
	local function appear(over)
		local o = { nowDist = 418, speed = 310, jumper = false }
		for k, v in pairs(over) do
			o[k] = v
		end
		return R.AppearIsJump(o)
	end
	-- Game 087: Brewmaster out of the fog at 418, last seen far away long before, no Blink: a walk.
	local ok, why = appear({ seenDist = 3000, seenAgo = 20 })
	T.eq(ok, false, "seen 3000 away 20s ago: he could have walked it")
	T.eq(why, "walk-reach", "walk-reach")
	ok, why = appear({ seenDist = 1400, seenAgo = 0.3 })
	T.eq(ok, true, "seen 1400 away 0.3s ago: no walk covers 980")
	T.eq(why, "last-seen", "last-seen")
	ok, why = appear({})
	T.eq(ok, false, "never seen, no jump: no")
	T.eq(why, "unseen", "unseen")
	ok, why = appear({ seenDist = 700, seenAgo = 10 })
	T.eq(ok, false, "last seen near her")
	T.eq(why, "near", "near")
	ok, why = appear({ jumper = true })
	T.eq(ok, true, "never seen, has a Blink: yes")
	T.eq(why, "jumper", "jumper")
	ok, why = appear({ jumper = true, seenDist = 700, seenAgo = 1 })
	T.eq(ok, false, "a jumper seen 700 away 1s ago walked")
	T.eq(why, "walked", "walked")
	ok = appear({ jumper = true, seenDist = 3000, seenAgo = 20 })
	T.eq(ok, true, "a jumper last seen far away: the jump counts")
end)

T.test("shadow realm: a summon for the realm TP gate (#203, game 087 28:29)", function()
	local R = load()
	T.eq(R.IsSummon("npc_dota_brewmaster_earth_3", true), true, "an earth brewling")
	T.eq(R.IsSummon("npc_dota_furion_treant", true), true, "a treant")
	T.eq(R.IsSummon("npc_dota_neutral_centaur_khan", true), true, "a dominated neutral on their team")
	T.eq(R.IsSummon("npc_dota_neutral_centaur_khan", false), false, "a neutral camp creep")
	T.eq(R.IsSummon("npc_dota_creep_goodguys_melee", true), false, "a lane creep")
	T.eq(R.IsSummon("npc_dota_badguys_siege", true), false, "a catapult")
	T.eq(R.IsSummon("npc_dota_observer_wards", true), false, "an observer ward")
	T.eq(R.IsSummon(nil, true), false, "no name")
end)

-- Two enemies: one 800 from her, one out of her view; GetHeroLastSeenInfo answers lastSeen for the second.
local function appearBot(lastSeen)
	local bot, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 1.0, false)
	local near, walker = nil, nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team then
			if near == nil then
				near = hero
			elseif walker == nil then
				walker = hero
			end
		end
	end
	near._loc = bot._loc + Vector(800, 0, 0)
	walker._loc = bot._loc + Vector(0, 3000, 0)
	-- No jump spell (the stub's heroes may carry one), no item.
	walker.GetAbilityInSlot = function()
		return nil
	end
	local original = GetHeroLastSeenInfo
	rawset(_G, "GetHeroLastSeenInfo", function(playerId)
		if playerId == walker:GetPlayerID() then
			return { { location = bot._loc + lastSeen.offset, time_since_seen = lastSeen.ago } }
		end
		return original(playerId)
	end)
	X.SkillsComplement()
	T.eq(#used, 0, "no realm before he shows")
	T.stub.time = T.stub.time + 0.1
	walker._loc = bot._loc + Vector(0, 418, 0)
	X.SkillsComplement()
	return bot, X, used
end

T.test("dark willow: a walk out of the fog is not a jump-in (#203, game 087 t=1108)", function()
	local _, _, used = appearBot({ offset = Vector(0, 3000, 0), ago = 20 })
	T.eq(#used, 0, "no realm for a walk-in")
	T.eq(printedWith("realm-cornered"), nil, "no cornered line")
	local line = printedWith("jump-skip hero=")
	T.ok(line ~= nil and string.find(line, "why=walk-reach to=418 seen=3000", 1, true) ~= nil, tostring(line))
end)

T.test("dark willow: out of the fog from a spot he can't have walked from is a jump-in", function()
	local _, _, used = appearBot({ offset = Vector(0, 1400, 0), ago = 0.2 })
	T.eq(used[1], "dark_willow_shadow_realm", "the realm after the jump-in")
	local line = printedWith("realm-cornered trigger=jump")
	T.ok(line ~= nil and string.find(line, "kind=appear from=-1 to=418 seen=1400", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "why=last-seen", 1, true) ~= nil, tostring(line))
end)

T.test("dark willow: the realm TP counts a summon near her (#203, game 087 28:29)", function()
	local bot, X, orders = realmBot()
	bot._hp = 100
	for _, ally in ipairs(T.stub.teams[bot._team]) do
		if ally ~= bot then
			ally._loc = Vector(0, 0, 0)
		end
	end
	bot.DistanceFromFountain = function()
		return 9000
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return false
	end
	local scroll = T.stub.newAbility("item_tpscroll", bot, false)
	scroll.IsFullyCastable = function()
		return true
	end
	bot._items[15] = scroll
	bot.FindItemSlot = function(_, name)
		return name == "item_tpscroll" and 15 or -1
	end
	X.StartShadowRealm("retreat", nil)
	T.stub.time = 100.1
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.tp, "skip-safe", "no hero, tower, summon or creep: no TP yet")
	local enemyTeam = bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT
	local brewling = T.stub.newUnit({
		name = "npc_dota_brewmaster_earth_3",
		team = enemyTeam,
		loc = bot._loc + Vector(300, 0, 0),
	})
	bot.GetNearbyCreeps = function()
		return { brewling }
	end
	T.stub.time = 100.5
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.tp, "ordered", "the skip-safe is looked at again: a brewling near her")
	T.eq(orders[#orders], "use:item_tpscroll", "TP scroll used")
	T.eq(bot._dwRealm.tpBy, "summon", "threat=summon")
end)

T.test("shadow realm: a landing sample is not the approach (#203, game 089 t=1015, game 091 t=757)", function()
	local R = load()
	local function appear(over)
		local o = { nowDist = 144, speed = 310, jumper = false }
		for k, v in pairs(over) do
			o[k] = v
		end
		return R.AppearIsJump(o)
	end
	T.eq(R.IsLanding(0.1, 0), true, "a spot first seen 0.1s ago where he is now")
	T.eq(R.IsLanding(1.3, 0), false, "a spot he has held for 1.3s")
	T.eq(R.IsLanding(0.1, 600), false, "a fresh spot 600 from him")
	T.eq(R.IsLanding(nil, 0), false, "no spot age")
	-- Game 089 t=1015: Axe 144 from her, his newest last-seen spot is where he stands (seen=144 ago=0.1); the
	-- sighting before it was 1100 away 0.4s before: a Blink.
	local ok, why, seenDist, seenAgo, landing = appear({
		seenDist = 144,
		seenAgo = 0.1,
		seenSpotAge = 0.1,
		seenOffset = 0,
		prevDist = 1100,
		prevAgo = 0.4,
		jumper = true,
	})
	T.eq(ok, true, "the landing spot is skipped and the approach shows the jump")
	T.eq(why, "last-seen", "read from the sighting before the landing")
	T.eq(seenDist, 1100, "the approach distance")
	T.near(seenAgo, 0.4, 0.001, "the approach age")
	T.eq(landing, true, "landing=yes")
	-- The same landing with no earlier sighting: a Blink holder counts, a hero without a jump does not.
	ok, why = appear({ seenDist = 144, seenAgo = 0.1, seenSpotAge = 0.1, seenOffset = 0, jumper = true })
	T.eq(ok, true, "a Blink holder that landed out of nowhere")
	T.eq(why, "jumper", "jumper")
	ok, why = appear({ seenDist = 144, seenAgo = 0.1, seenSpotAge = 0.1, seenOffset = 0 })
	T.eq(ok, false, "no jump, no approach seen")
	T.eq(why, "unseen", "unseen")
	-- Before the fix the landing sample was read as the approach: closed 0, a walk.
	ok, why = appear({ seenDist = 144, seenAgo = 0.1, jumper = true })
	T.eq(ok, false, "without the spot age the old reading stays")
	T.eq(why, "walked", "walked")
	-- Game 091 t=757: Puck came out of a 1s Phase Shift where he stood (phase-probe moved=0), seen=365 to=365 ago=0.2,
	-- the spot held since before the Phase Shift: a reappear in place, not a jaunt.
	local phaseOk, phaseWhy, _, _, phaseLanding = appear({
		nowDist = 365,
		seenDist = 365,
		seenAgo = 0.2,
		seenSpotAge = 1.4,
		seenOffset = 0,
		prevDist = 900,
		prevAgo = 4,
		jumper = true,
	})
	T.eq(phaseOk, false, "a Phase Shift exit in place is no jump-in")
	T.eq(phaseWhy, "walked", "walked")
	T.eq(phaseLanding, false, "landing=no")
	-- A true walk out of the fog by a hero without a jump: the newest spot is fresh (where he came out), the one
	-- before is far and old enough to walk from.
	ok, why = appear({
		nowDist = 418,
		seenDist = 430,
		seenAgo = 0.1,
		seenSpotAge = 0.1,
		seenOffset = 20,
		prevDist = 3000,
		prevAgo = 20,
	})
	T.eq(ok, false, "a walk out of the fog stays a walk")
	T.eq(why, "walk-reach", "walk-reach")
end)

T.test("shadow realm: a jump cast just seen counts on its own (#203, game 091)", function()
	local R = load()
	local base = { nowDist = 365, seenDist = 365, seenAgo = 0.2, seenSpotAge = 1.4, seenOffset = 0, speed = 310 }
	local function appear(over)
		local o = {}
		for k, v in pairs(base) do
			o[k] = v
		end
		for k, v in pairs(over) do
			o[k] = v
		end
		return R.AppearIsJump(o)
	end
	local ok, why = appear({ jumper = true, castAgo = 0.3 })
	T.eq(ok, true, "a jaunt cast 0.3s ago")
	T.eq(why, "cast", "why=cast")
	ok, why = appear({ jumper = false, castAgo = 0.9 })
	T.eq(ok, true, "the cast counts even when no jump item or spell read on him")
	T.eq(why, "cast", "why=cast")
	ok, why = appear({ jumper = true, castAgo = 1.5 })
	T.eq(ok, false, "a cast 1.5s ago is not this jump")
	T.eq(why, "walked", "walked")
	ok, why = appear({ jumper = true, castAgo = -0.1 })
	T.eq(ok, false, "a cast time after now is ignored")
	T.eq(why, "walked", "walked")
end)

-- Two enemies: one 800 from her, one out of her view; GetHeroLastSeenInfo answers seen.offset / seen.ago for the
-- second, changed between the thinks.
local function lastSeenBot(walkerSetup)
	local bot, X, used = castBot(BOT_MODE_PUSH_TOWER_MID, 1.0, false)
	local near, walker = nil, nil
	for _, hero in ipairs(T.stub.heroes) do
		if hero._team ~= bot._team then
			if near == nil then
				near = hero
			elseif walker == nil then
				walker = hero
			end
		end
	end
	near._loc = bot._loc + Vector(800, 0, 0)
	walker._loc = bot._loc + Vector(0, 3000, 0)
	walker.GetAbilityInSlot = function()
		return nil
	end
	if walkerSetup ~= nil then
		walkerSetup(walker)
	end
	local seen = { offset = Vector(0, 3000, 0), ago = 0 }
	local original = GetHeroLastSeenInfo
	rawset(_G, "GetHeroLastSeenInfo", function(playerId)
		if playerId == walker:GetPlayerID() then
			return { { location = bot._loc + seen.offset, time_since_seen = seen.ago } }
		end
		return original(playerId)
	end)
	return bot, X, used, walker, seen
end

T.test("dark willow: a Blink landing seen by the team first is a jump-in (#203, game 089 t=1015)", function()
	local bot, X, used, walker, seen = lastSeenBot()
	-- Last seen 1400 away; then the team sees him at his landing spot 144 from her before she does.
	seen.offset, seen.ago = Vector(0, 1400, 0), 0.2
	X.SkillsComplement()
	T.eq(#used, 0, "no realm before he shows")
	T.stub.time = T.stub.time + 0.25
	seen.offset, seen.ago = Vector(0, 144, 0), 0
	X.SkillsComplement()
	T.eq(#used, 0, "no realm: she does not see him yet")
	T.stub.time = T.stub.time + 0.05
	walker._loc = bot._loc + Vector(0, 144, 0)
	X.SkillsComplement()
	T.eq(used[1], "dark_willow_shadow_realm", "the realm after the jump-in")
	local line = printedWith("jump-seen hero=")
	T.ok(line ~= nil and string.find(line, "from=1400 to=144", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "via=last-seen", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "landing=yes", 1, true) ~= nil, tostring(line))
	line = printedWith("realm-cornered trigger=jump")
	T.ok(line ~= nil and string.find(line, "kind=appear from=-1 to=144 seen=1400", 1, true) ~= nil, tostring(line))
end)

T.test("dark willow: a Phase Shift exit in place is no jump-in (#203, game 091 t=757)", function()
	local bot, X, used, walker, seen = lastSeenBot(function(unit)
		local orb = T.stub.newAbility("puck_illusory_orb", unit, false)
		orb.GetLevel = function()
			return 1
		end
		unit.GetAbilityInSlot = function(_, slot)
			return slot == 0 and orb or nil
		end
	end)
	-- The team sees him standing 365 from her while her own list does not hold him (out of the world in Phase Shift).
	seen.offset, seen.ago = Vector(0, 365, 0), 0
	X.SkillsComplement()
	T.stub.time = T.stub.time + 0.5
	X.SkillsComplement()
	T.stub.time = T.stub.time + 0.5
	walker._loc = bot._loc + Vector(0, 365, 0)
	X.SkillsComplement()
	T.eq(#used, 0, "no realm")
	T.eq(printedWith("realm-cornered"), nil, "no cornered line")
	T.eq(printedWith("jump-seen hero="), nil, "no jump-seen line")
	local line = printedWith("jump-skip hero=")
	T.ok(line ~= nil and string.find(line, "why=walked to=365 seen=365", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "jumper=puck_illusory_orb", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "landing=no", 1, true) ~= nil, tostring(line))
end)

-- #203 item 10 (maintainer 2026-12-01: the realm is untargetable, not invulnerable; game 092 t=2072 Bushwhack netted
-- her in it, game 099 t=1230-1234 she died in a cornered realm).
T.test("shadow realm: an escape realm is not safe under area damage or damage over time", function()
	local R = load()
	T.eq(R.Unsafe({ lost = 0.13 }), "area-hit", "game 092: 0.35 -> 0.22 inside the realm")
	T.eq(R.Unsafe({ lost = 0.01 }), nil, "a regen flicker is not a hit")
	T.eq(R.Unsafe({ dot = true }), "dot", "burning spears on her")
	T.eq(R.Unsafe({ charge = true }), "charge", "Spirit Breaker's charge on her")
	T.eq(R.Unsafe({ stunIncoming = true }), "stun-incoming", "a stun on its way")
	T.eq(R.Unsafe({}), nil, "nothing on her: the realm holds")
	T.eq(R.Unsafe({ lost = 0.05, dot = true }), "area-hit", "a hit comes first")
end)

T.test("shadow realm: area damage or damage over time in the realm lifts only the skip-safe TP gate", function()
	local R = load()
	T.eq(R.TpSkipStands("skip-hp", nil), true, "safe realm: HP above the line walks")
	T.eq(R.TpSkipStands("skip-safe", nil), true, "safe realm: nothing hit her, walk")
	T.eq(R.TpSkipStands("skip-safe", "dot"), false, "damage over time: not safe, TP")
	T.eq(R.TpSkipStands("skip-safe", "area-hit"), false, "hit in the realm: not safe, TP")
	T.eq(R.TpSkipStands("skip-safe", "charge"), true, "a charge would break the channel: walk")
	T.eq(R.TpSkipStands("skip-safe", "stun-incoming"), true, "a stun on its way: walk")
	T.eq(R.TpSkipStands("skip-hp", "dot"), true, "the HP line stays")
	T.eq(R.TpSkipStands("skip-allies", "dot"), true, "an ally's fight near stays")
	T.eq(R.TpSkipStands("skip-near", "dot"), true, "near the fountain: walk")
	T.eq(R.TpSkipStands("skip-gate", "dot"), true, "rooted or already teleporting: no TP")
	T.eq(R.TpSkipStands("late", "dot"), true, "the channel no longer fits")
	T.eq(R.TpSkipStands("none", "dot"), true, "no TP")
end)

T.test("shadow realm: the end line names what kept her from walking", function()
	local R = load()
	T.eq(R.TopBlocker({}), "-", "nothing blocked")
	T.eq(R.TopBlocker(nil), "-", "no record")
	T.eq(R.TopBlocker({ stunned = 12, rooted = 3 }), "stunned:12", "the most ticks")
	T.eq(R.TopBlocker({ rooted = 4, stunned = 4 }), "rooted:4", "a tie reads the same every time")
end)

T.test("dark willow: HP lost inside the escape realm opens the skip-safe TP gate (#203 item 10)", function()
	local bot, X, orders = realmBot()
	bot._hp = 100
	for _, ally in ipairs(T.stub.teams[bot._team]) do
		if ally ~= bot then
			ally._loc = Vector(0, 0, 0)
		end
	end
	bot.DistanceFromFountain = function()
		return 9000
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return false
	end
	local scroll = T.stub.newAbility("item_tpscroll", bot, false)
	scroll.IsFullyCastable = function()
		return true
	end
	bot._items[15] = scroll
	bot.FindItemSlot = function(_, name)
		return name == "item_tpscroll" and 15 or -1
	end
	X.StartShadowRealm("retreat", nil, "cornered")
	T.stub.time = 100.1
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.tp, "skip-safe", "nothing hit her yet: walk")
	T.eq(bot._dwRealm.unsafe, nil, "safe so far")
	-- Area damage reaches her in the realm (game 092: a net, 0.35 -> 0.22): 4% of her max HP gone.
	bot._hp = 60
	T.stub.time = 100.5
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.unsafe, "area-hit", "the realm turned unsafe")
	T.eq(bot._dwRealm.tp, "ordered", "skip-safe gave way: TP inside the realm")
	T.eq(orders[#orders], "use:item_tpscroll", "TP scroll used")
	local line = nil
	for _, l in ipairs(T.stub.printed) do
		if string.find(l, "realm-unsafe why=area-hit", 1, true) then
			line = l
		end
	end
	T.ok(line ~= nil, "the realm-unsafe line printed")
end)

T.test("dark willow: a rooted unsafe realm keeps the channel gate", function()
	local bot, X = realmBot()
	bot._hp = 100
	for _, ally in ipairs(T.stub.teams[bot._team]) do
		if ally ~= bot then
			ally._loc = Vector(0, 0, 0)
		end
	end
	bot.DistanceFromFountain = function()
		return 9000
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return false
	end
	local scroll = T.stub.newAbility("item_tpscroll", bot, false)
	scroll.IsFullyCastable = function()
		return true
	end
	bot._items[15] = scroll
	bot.FindItemSlot = function(_, name)
		return name == "item_tpscroll" and 15 or -1
	end
	X.StartShadowRealm("retreat", nil, "cornered")
	T.stub.time = 100.1
	X.ShadowRealmTick()
	bot.IsRooted = function()
		return true
	end
	bot._hp = 60
	T.stub.time = 100.5
	X.ShadowRealmTick()
	T.eq(bot._dwRealm.unsafe, "area-hit", "unsafe")
	T.eq(bot._dwRealm.tp, "skip-gate", "rooted: no TP order, the later gate still applies")
end)

T.test("shadow realm: the danger realm on any attacker (#203, game 101 27:40 and 2:23)", function()
	local R = load()
	local function danger(over)
		local o = {
			hp = 0.4,
			health = 400,
			attackDps = 0,
			attackers = 0,
			lossRate = 0,
			hit = true,
			dot = false,
			duration = 5,
			tpLeft = nil,
		}
		for key, value in pairs(over or {}) do
			o[key] = value
		end
		return R.Danger(o)
	end
	-- 27:40: Roshan took her from 40% to 4% in about 3s (roshDmg3s=582).
	local cast, ttd, why = danger({ attackDps = 194, attackers = 1, lossRate = 150 })
	T.eq(cast, true, "Roshan on her at 40%")
	T.eq(why, "ttd", "dying within 3s")
	T.near(ttd, 400 / 194, 0.01, "ttd from the bigger of attack damage and the loss")
	-- 2:23: creep-low ttd=2.4 with three creeps on her.
	T.eq((danger({ hp = 0.3, health = 180, attackDps = 75, attackers = 3 })), true, "three creeps, ttd 2.4")
	-- Hit once at 30% with nothing fast on her: under 35% and hit in the last second.
	cast, _, why = danger({ hp = 0.3, health = 300, attackDps = 20, attackers = 1 })
	T.eq(cast, true, "under 35% and hit")
	T.eq(why, "low-hit", "why=low-hit")
	cast, _, why = danger({ hp = 0.6, health = 600, attackDps = 50, attackers = 2 })
	T.eq(cast, false, "12s to live at 60%: no realm")
	T.eq(why, "slow", "why=slow")
	cast, _, why = danger({ hit = false, attackDps = 500, attackers = 3 })
	T.eq(cast, false, "not hit in the last second")
	T.eq(why, "no-hit", "why=no-hit")
end)

T.test("shadow realm: no danger realm when it can't save her or the TP lands first", function()
	local R = load()
	local base = { hp = 0.3, health = 300, attackDps = 50, attackers = 1, lossRate = 150, hit = true, duration = 5 }
	local function with(over)
		local o = {}
		for key, value in pairs(base) do
			o[key] = value
		end
		for key, value in pairs(over) do
			o[key] = value
		end
		return R.Danger(o)
	end
	local cast, _, why = with({ dot = true })
	T.eq(cast, false, "100 HP/s that is not an attack, with a DoT on her: 500 in the realm >= 300")
	T.eq(why, "dot-kills", "why=dot-kills")
	T.eq((with({ dot = true, lossRate = 80 })), true, "30 HP/s of DoT: the realm still saves her")
	cast, _, why = with({ tpLeft = 1.0 })
	T.eq(cast, false, "ttd 2.0, the TP lands in 1.0")
	T.eq(why, "tp-first", "why=tp-first")
	T.eq((with({ tpLeft = 2.5 })), true, "the TP lands after she would die")
end)

T.test("shadow realm: her HP dropped in the last second", function()
	local R = load()
	local samples = { { at = 10, hp = 500 }, { at = 10.2, hp = 480 }, { at = 10.4, hp = 485 }, { at = 10.6, hp = 490 } }
	T.eq(R.RecentDrop(samples, 10.7, 1.0), true, "the drop at 10.2")
	T.eq(R.RecentDrop(samples, 11.5, 1.0), false, "the drop is older than 1s")
	T.eq(R.RecentDrop({ { at = 10, hp = 500 } }, 10.1, 1.0), false, "one sample")
	T.eq(R.RecentDrop(nil, 10, 1.0), false, "none")
end)

T.test("shadow realm: a TP under Spirit Breaker's charge (#203, game 101 t=1537)", function()
	local R = load()
	T.eq(R.ChargeTp(1.0, 3.0), "keep", "the TP lands 2s before he does")
	T.eq(R.ChargeTp(2.8, 1.5), "cancel", "he lands first: the stun breaks the channel")
	T.eq(R.ChargeTp(2.8, 3.0), "cancel", "inside the margin")
	T.eq(R.ChargeTp(1.0, nil), "cancel", "he is out of sight")
end)

-- Game 101 27:40 (t=1659-1662): Roshan on her in retreat, 40% to 4%, the realm ready; no enemy hero near.
T.test("dark willow: the danger realm on Roshan with no enemy hero near", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 1659 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local realm = bot:GetAbilityByName("dark_willow_shadow_realm")
	realm.IsFullyCastable = function()
		return true
	end
	for _, hero in ipairs(T.stub.heroes) do
		if hero ~= bot then
			hero._loc = bot._loc + Vector(5000, 5000, 0)
		end
	end
	local used = {}
	bot.Action_UseAbility = function(_, ability)
		used[#used + 1] = ability:GetName()
	end
	bot.Action_MoveToLocation = function() end
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	bot.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	local roshan = T.stub.newUnit({ name = "npc_dota_roshan", team = TEAM_NEUTRAL, loc = bot._loc + Vector(150, 0, 0) })
	roshan.GetAttackTarget = function()
		return bot
	end
	roshan.GetAttackDamage = function()
		return 190
	end
	roshan.GetSecondsPerAttack = function()
		return 1.0
	end
	bot.GetNearbyNeutralCreeps = function()
		return { roshan }
	end
	bot._hp = 0.42 * bot._maxHp
	X.SkillsComplement()
	T.eq(#used, 0, "one sample: nothing yet")
	T.stub.time = 1659.25
	bot._hp = 0.40 * bot._maxHp
	X.SkillsComplement()
	T.eq(used[#used], "dark_willow_shadow_realm", "the realm")
	local line = printedWith("realm-danger why=")
	T.ok(line ~= nil and string.find(line, "src=roshan", 1, true) ~= nil, tostring(line))
	T.ok(string.find(tostring(line), "attackers=1", 1, true) ~= nil, tostring(line))
	line = printedWith("shadow-realm-cast why=retreat")
	T.ok(line ~= nil and string.find(line, "rule=danger", 1, true) ~= nil, tostring(line))
	T.eq(bot._dwRealm ~= nil and bot._dwRealm.hold, true, "an escape realm: the hold walks her home")
end)

-- Game 101 t=1534-1539: Spirit Breaker's charge on her; no TP while it runs, and a running TP gives way to the realm.
T.test("dark willow: no TP under Spirit Breaker's charge, and the realm ends a TP he beats", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 1535 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local realm = bot:GetAbilityByName("dark_willow_shadow_realm")
	realm.IsFullyCastable = function()
		return true
	end
	local breaker = T.stub.teams[bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	for _, hero in ipairs(T.stub.heroes) do
		if hero ~= bot then
			hero._loc = bot._loc + Vector(5000, 5000, 0)
		end
	end
	breaker._loc = bot._loc + Vector(2400, 0, 0)
	breaker.HasModifier = function(_, name)
		return name == "modifier_spirit_breaker_charge_of_darkness"
	end
	breaker.GetCurrentMovementSpeed = function()
		return 800
	end
	local teleporting = false
	bot.HasModifier = function(_, name)
		return name == "modifier_spirit_breaker_charge_of_darkness_target"
			or teleporting and name == "modifier_teleporting"
	end
	local used = {}
	bot.Action_UseAbility = function(_, ability)
		used[#used + 1] = ability:GetName()
	end
	bot.Action_MoveToLocation = function() end
	X.SkillsComplement()
	T.ok((bot._noTpUntil or 0) > 1535, "the TP rule is held while the charge is on her")
	T.ok(printedWith("charge-tp why=block mod=target") ~= nil, "block line")
	-- A TP channel already running, 2.8s left; he arrives in 3s (2400 at 800).
	teleporting = true
	bot.IsChanneling = function()
		return true
	end
	bot.NumModifiers = function()
		return 1
	end
	bot.GetModifierName = function()
		return "modifier_teleporting"
	end
	bot.GetModifierRemainingDuration = function()
		return 2.8
	end
	T.stub.time = 1535.5
	X.SkillsComplement()
	T.eq(used[#used], "dark_willow_shadow_realm", "the realm ends the channel")
	local line = printedWith("charge-tp why=cancel")
	T.ok(line ~= nil and string.find(line, "act=realm", 1, true) ~= nil, tostring(line))
end)

-- #203 game 102 t=195: Spirit Breaker's charge at her ran with neither charge modifier read on her (charge-probe
-- target=no vision=no). The fallback: his velocity points at her, or the distance falls at about his speed.
T.test("shadow realm: a charging Spirit Breaker coming at her without the charge modifier (#203 game 102)", function()
	local R = load()
	local function headed(vx, vy, dx, dy, samples, speed)
		return R.ChargeHeadedAt({ vx = vx, vy = vy, dx = dx, dy = dy, samples = samples or {}, speed = speed })
	end
	T.eq(headed(600, 0, 829, 0), "heading", "straight at her")
	T.eq(headed(600, 200, 829, 0), "heading", "18 degrees off")
	T.eq(headed(600, 300, 829, 0), nil, "27 degrees off, no samples")
	T.eq(headed(0, 0, 829, 0), nil, "no velocity (the stub's and an unread one): no heading")
	T.eq(headed(50, 0, 829, 0), nil, "under 100 speed: no heading")
	-- closing: three samples 0.2s apart, 120 closer each (600/s), his speed 650
	local closing = { { t = 10, d = 1500 }, { t = 10.2, d = 1380 }, { t = 10.4, d = 1260 } }
	T.eq(headed(0, 0, 1260, 0, closing, 650), "closing", "600/s against 650: at her")
	T.eq(headed(0, 0, 1260, 0, closing, nil), "closing", "speed unknown: the falling distance is enough")
	T.eq(headed(0, 0, 1260, 0, closing, 900), nil, "600/s against 900: a charge at someone near her path")
	local _, _, rate = headed(0, 0, 1260, 0, closing, 650)
	T.near(rate, 600, 0.01, "the rate")
	T.eq(headed(0, 0, 1260, 0, { closing[1], closing[2] }, 650), nil, "two samples: too few")
	local stall = { { t = 10, d = 1500 }, { t = 10.2, d = 1380 }, { t = 10.4, d = 1370 } }
	T.eq(headed(0, 0, 1370, 0, stall, nil), nil, "a step under 40: no")
	-- #203 game 103 t=2146: heading at 6 degrees and closing fast, but 5354 away (a charge at Lina): no verdict
	local far = { { t = 10, d = 5800 }, { t = 10.2, d = 5590 }, { t = 10.4, d = 5380 } }
	T.eq(headed(800, 0, 5354, 0, far, 800), nil, "5354 away: no fallback")
	T.eq(headed(800, 0, 2500, 0), "heading", "2500 away, straight at her: heading")
	T.eq(headed(800, 0, 2501, 0), nil, "just beyond 2500: no")
	-- the samples: one closer than 0.15s to the last is skipped, three kept
	local samples = {}
	R.ChargeSample(samples, 10, 1500)
	R.ChargeSample(samples, 10.1, 1450)
	T.eq(#samples, 1, "0.1s after: skipped")
	R.ChargeSample(samples, 10.2, 1380)
	R.ChargeSample(samples, 10.4, 1260)
	R.ChargeSample(samples, 10.6, 1140)
	T.eq(#samples, 3, "three kept")
	T.eq(samples[1].d, 1380, "the oldest dropped")
end)

-- The hero side: the TP block reads the fallback (mod=heading) when the charge modifier does not read on her, and the
-- probe prints several times per charge.
T.test("dark willow: no TP when a charging Spirit Breaker heads at her without the modifier (#203 game 102)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_dark_willow", slot = 4, time = 195 })
	local ok, X = T.stub.load("bots/heroes/hero_dark_willow")
	T.ok(ok, "hero_dark_willow loads: " .. tostring(X))
	local breaker = T.stub.teams[bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	for _, hero in ipairs(T.stub.heroes) do
		if hero ~= bot then
			hero._loc = bot._loc + Vector(5000, 5000, 0)
		end
	end
	breaker._loc = bot._loc + Vector(829, 0, 0)
	local charging = true
	breaker.HasModifier = function(_, name)
		return charging and name == "modifier_spirit_breaker_charge_of_darkness"
	end
	breaker.GetVelocity = function()
		return Vector(-600, 0, 0)
	end
	bot.Action_MoveToLocation = function() end
	local E = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	-- the cast callback saw the charge 0.3s ago (the probe reads it by hero name)
	E.Record("npc_dota_hero_spirit_breaker", "spirit_breaker_charge_of_darkness", 194.7, 1, nil, "callback")
	X.SkillsComplement()
	T.eq(X.ChargeModifier(), "heading", "the fallback")
	T.ok((bot._noTpUntil or 0) > 195, "the TP rule is held")
	T.ok(printedWith("charge-tp why=block mod=heading") ~= nil, "block line")
	local probe = printedWith("charge-probe k=1")
	T.ok(probe ~= nil and string.find(probe, "fallback=heading angle=0", 1, true) ~= nil, tostring(probe))
	T.stub.time = 195.8
	X.SkillsComplement()
	T.ok(printedWith("charge-probe k=2") ~= nil, "a second probe 1s after the cast")
	-- the charge ends: the samples are cleared
	charging = false
	T.stub.time = 196
	T.eq(X.ChargeModifier(), nil, "no charging Spirit Breaker: nil")
	T.eq(bot._dwChargeApproach, nil, "samples cleared")
end)
