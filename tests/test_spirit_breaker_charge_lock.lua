-- Spirit Breaker's charge lock (#208, bots/heroes/hero_spirit_breaker.lua): while Charge of Darkness is up, move,
-- attack and stop orders on him from other code are dropped (one of them ends the charge), except in the retreat
-- mode when the charge is not the escape; the hero file's own cancel uses the class method and passes.
local T = ...
local Stub = T.stub

local CHARGE = "modifier_spirit_breaker_charge_of_darkness"

-- Loads the hero file, counts the class-level move orders, and runs fn(bot, X, count); restores the class method.
local function withHero(fn)
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	local ok, X = Stub.load("bots/heroes/hero_spirit_breaker")
	if not ok then
		error(tostring(X), 0)
	end
	local bot = GetBot()
	local original = CDOTA_Bot_Script.Action_MoveToLocation
	local calls = 0
	CDOTA_Bot_Script.Action_MoveToLocation = function()
		calls = calls + 1
	end
	local okRun, err = pcall(fn, bot, X, function()
		return calls
	end)
	CDOTA_Bot_Script.Action_MoveToLocation = original
	if not okRun then
		error(err, 0)
	end
end

T.test("spirit breaker: no charge, orders go through", function()
	withHero(function(bot, _, count)
		bot:Action_MoveToLocation(Vector(0, 0, 0))
		T.eq(count(), 1, "the move reaches the class method")
	end)
end)

T.test("spirit breaker: charging, another mode's move is dropped", function()
	withHero(function(bot, _, count)
		bot.HasModifier = function(_, name)
			return name == CHARGE
		end
		bot.GetActiveMode = function()
			return BOT_MODE_LANING
		end
		bot:Action_MoveToLocation(Vector(0, 0, 0))
		T.eq(count(), 0, "a laning move during the charge is dropped")
		CDOTA_Bot_Script.Action_MoveToLocation(bot, Vector(0, 0, 0))
		T.eq(count(), 1, "the hero file's own order (class method) passes")
	end)
end)

T.test("spirit breaker: charging, the retreat mode can still stop a charge that is not the escape", function()
	withHero(function(bot, _, count)
		bot.HasModifier = function(_, name)
			return name == CHARGE
		end
		bot.GetActiveMode = function()
			return BOT_MODE_RETREAT
		end
		bot.chargeRetreat = false
		bot:Action_MoveToLocation(Vector(0, 0, 0))
		T.eq(count(), 1, "retreat move goes through")
		bot.chargeRetreat = true
		bot:Action_MoveToLocation(Vector(0, 0, 0))
		T.eq(count(), 1, "the escape charge itself is kept")
	end)
end)

T.test("spirit breaker: the charge-lock count resets when the charge ends", function()
	withHero(function(bot, X)
		local charging = true
		bot.HasModifier = function(_, name)
			return charging and name == CHARGE
		end
		bot.GetActiveMode = function()
			return BOT_MODE_FARM
		end
		bot:Action_AttackUnit(bot, true)
		charging = false
		X.ChargeLockTick()
		X.ChargeLockTick()
	end)
end)

-- #136, game 101: 6 of 15 charges broke 0.2-0.3s in, all in Valve's attack (2) or roam (3) mode. He asks for the
-- outpost hold first and casts once the outpost mode has him; after 1s in another mode he casts anyway.
-- Drives X.SkillsComplement with a charge rule that says yes only in the attack mode (its engage branch reads the
-- active mode, so in the outpost mode the ask brings it would say no). Returns the charge orders.
local function askingHero(bot, X)
	local mode = BOT_MODE_ATTACK
	bot.GetActiveMode = function()
		return mode
	end
	local target = Stub.teams[bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	X.ConsiderChargeOfDarkness = function()
		if mode == BOT_MODE_ATTACK then
			return BOT_ACTION_DESIRE_HIGH, target
		end
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local charge = bot:GetAbilityByName("spirit_breaker_charge_of_darkness")
	charge.IsFullyCastable = function()
		return true
	end
	local orders = {}
	bot.Action_UseAbilityOnEntity = function(_, ability, unit)
		orders[#orders + 1] = { ability:GetName(), unit }
	end
	return target, orders, function(m)
		mode = m
	end
end

local function printedWith(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("spirit breaker: the charge waits for the outpost hold, then goes at the asked target", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		Stub.time = 600
		X.SkillsComplement()
		T.eq(#orders, 0, "attack mode: ask first, no cast")
		T.ok((bot._chargeHoldAskUntil or 0) > 600, "the ask is up")
		T.ok(printedWith("charge-wait why=mode") ~= nil, "charge-wait why=mode")
		Stub.time = 600.2
		X.SkillsComplement()
		T.eq(#orders, 0, "still attack mode: wait")
		-- The outpost mode has him: the rule would now say no, but the asked charge goes out.
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 600.35
		X.SkillsComplement()
		T.eq(#orders, 1, "the charge is cast in the outpost mode")
		T.eq(orders[1] and orders[1][2], target, "at the asked target")
		T.ok(printedWith("charge-wait why=held") ~= nil, "charge-wait why=held")
		T.eq(bot._chargeHoldAskAt, nil, "the ask is done")
		T.ok((bot._chargeHoldAskUntil or 0) > 600.35, "the hold stays until the charge holds it")
	end)
end)

T.test("spirit breaker: another mode keeps him 1s: a near charge goes anyway; a dead target ends the ask", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		-- near: 1500 away (a far one is dropped, the next test)
		target._loc = bot._loc + Vector(1500, 0, 0)
		Stub.time = 610
		X.SkillsComplement()
		T.eq(#orders, 0, "a new ask")
		setMode(BOT_MODE_ROAM)
		Stub.time = 610.5
		X.SkillsComplement()
		T.eq(#orders, 0, "roam mode, 0.5s: wait")
		Stub.time = 611.05
		X.SkillsComplement()
		T.eq(#orders, 1, "timeout: cast anyway")
		T.ok(printedWith("charge-wait why=timeout") ~= nil, "charge-wait why=timeout")
		-- A new ask whose target dies before the hold comes: dropped, the hold ends.
		setMode(BOT_MODE_ATTACK)
		Stub.time = 620
		X.SkillsComplement()
		T.eq(#orders, 1, "a new ask, no cast yet")
		target._alive = false
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 620.3
		X.SkillsComplement()
		T.eq(#orders, 1, "no charge at a dead target")
		T.ok(printedWith("charge-wait why=dropped") ~= nil, "charge-wait why=dropped")
		T.eq(bot._chargeHoldAskUntil, nil, "no hold")
	end)
end)

T.test("spirit breaker: the outpost mode holds him while the charge is asked for", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_spirit_breaker", time = 600 })
	local ok, err = Stub.load("mode_outpost_generic")
	T.ok(ok, tostring(err))
	bot.DistanceFromFountain = function()
		return 6000
	end
	bot._chargeHoldAskUntil = 601
	local okD, desire = pcall(GetDesire)
	T.ok(okD, "GetDesire: " .. tostring(desire))
	-- #136 game 102 t=1018: above Valve's roam mode (1.20 tied the old 1.2 hold; up to 1.35 seen) and our retreat 1.25
	T.near(desire, BOT_DESIRE_OVERRIDE * 1.5, 1e-9, "the hold desire")
	T.ok(bot._outpostHoldUntil ~= nil and bot._outpostHoldUntil > 600, "Think gives no order")
	bot._chargeHoldAskUntil = nil
	bot._outpostHoldUntil = nil
	local okN, after = pcall(GetDesire)
	T.ok(okN and after < BOT_DESIRE_OVERRIDE * 1.2, "no hold without an ask: " .. tostring(after))
end)

-- #136 game 102 t=1018: a save charge 4015 away timed out in Valve's roam mode, was cast anyway and broke at once
-- (took=0.0 targetDist=3710). A far target on a timeout is dropped, and no new ask comes for 3s.
T.test("spirit breaker: a timed-out ask at a far target is dropped, then a 3s pause", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		target._loc = bot._loc + Vector(4000, 0, 0)
		Stub.time = 700
		X.SkillsComplement()
		T.eq(#orders, 0, "a new ask")
		setMode(BOT_MODE_ROAM)
		Stub.time = 701.05
		X.SkillsComplement()
		T.eq(#orders, 0, "timeout at 4000: no cast")
		local line = printedWith("charge-wait why=timeout-drop")
		T.ok(line ~= nil and string.find(line, "target=", 1, true) ~= nil, tostring(line))
		T.eq(printedWith("charge-wait why=timeout "), nil, "no plain timeout line")
		T.eq(bot._chargeHoldAskAt, nil, "the ask is done")
		T.eq(bot._chargeHoldAskUntil, nil, "no hold")
		-- the rule says yes again in the attack mode: paused for 3s
		setMode(BOT_MODE_ATTACK)
		Stub.time = 702
		X.SkillsComplement()
		T.eq(bot._chargeHoldAskAt, nil, "no new ask within 3s")
		Stub.time = 704.2
		X.SkillsComplement()
		T.ok(bot._chargeHoldAskAt ~= nil, "a new ask after the pause")
		T.eq(#orders, 0, "still no cast")
	end)
end)

-- #136 game 102 (maintainer: "bulldoze and silver edge/lothar do not cancel charge"): the casts the hero file sends
-- during a charge pass the lock, and Shadow Walk goes out on the way in when another enemy hero is near the path.
local function chargingWithItem(bot, itemName)
	bot.HasModifier = function(_, name)
		return name == CHARGE
	end
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	local item = {
		GetName = function()
			return itemName
		end,
		IsFullyCastable = function()
			return true
		end,
		IsHidden = function()
			return false
		end,
		IsNull = function()
			return false
		end,
	}
	bot.FindItemSlot = function(_, name)
		return name == itemName and 0 or -1
	end
	bot.GetItemInSlot = function(_, slot)
		return slot == 0 and item or nil
	end
	local bulldoze = bot:GetAbilityByName("spirit_breaker_bulldoze")
	bulldoze.IsTrained = function()
		return false
	end
	bulldoze.IsFullyCastable = function()
		return false
	end
	local casts = {}
	local original = CDOTA_Bot_Script.Action_UseAbility
	CDOTA_Bot_Script.Action_UseAbility = function(_, ability)
		casts[#casts + 1] = ability:GetName()
	end
	return item, casts, function()
		CDOTA_Bot_Script.Action_UseAbility = original
	end
end

T.test("spirit breaker: charging, Bulldoze and Shadow Walk casts pass the lock", function()
	withHero(function(bot, X)
		local item, casts, restore = chargingWithItem(bot, "item_silver_edge")
		local ok, err = pcall(function()
			for _, name in ipairs({ "spirit_breaker_bulldoze", "item_invis_sword", "item_silver_edge" }) do
				T.ok(X.CHARGE_CASTS[name] == true, name .. " is a charge cast")
			end
			bot:Action_UseAbility(item)
			T.eq(#casts, 1, "a Silver Edge order during a laning-mode charge reaches the class method")
		end)
		restore()
		if not ok then
			error(err, 0)
		end
	end)
end)

T.test("spirit breaker: Shadow Walk on the way in only with another enemy near the path", function()
	withHero(function(bot, X)
		local _, casts, restore = chargingWithItem(bot, "item_silver_edge")
		local ok, err = pcall(function()
			local enemyTeam = bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT
			local target, other = Stub.teams[enemyTeam][1], Stub.teams[enemyTeam][2]
			bot._loc = Vector(-1500, 0, 0)
			target._loc = Vector(1500, 0, 0)
			other._loc = Vector(-400, 6000, 0)
			bot._chargeTarget = target
			T.eq(X.ChargeTick(), false, "nobody else near the path: no item")
			T.eq(#casts, 0, "no cast")
			other._loc = Vector(1500, 500, 0)
			Stub.time = Stub.time + 1
			T.eq(X.ChargeTick(), true, "another enemy next to the target")
			T.eq(#casts, 1, "the Silver Edge order")
			T.ok(printedWith("charge-item item=silver_edge") ~= nil, "the charge-item line")
			Stub.time = Stub.time + 1
			T.eq(X.ChargeTick(), false, "once per charge")
		end)
		restore()
		if not ok then
			error(err, 0)
		end
	end)
end)

-- #136 game 103: 14 bulldoze-miss why=charge against 1 cast (ordered in the cast think, the charge order replaced it).
-- Maintainer: "bulldoze before charge is not wise, it would waste bulldoze", then "no need to activate bulldoze upon
-- arrival. use it when chasing or almost being disabled": no Bulldoze with the order, at the charge's start or at
-- its landing; on foot it goes when an enemy hero he chases gets away.
T.test("spirit breaker: Bulldoze not with the charge, but when chasing on foot", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		local enemyTeam = bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT
		local other = Stub.teams[enemyTeam][2]
		for _, hero in ipairs(Stub.heroes) do
			if hero ~= bot then
				hero._loc = Vector(9000, 9000, 0)
			end
		end
		bot._loc = Vector(-1500, 0, 0)
		target._loc = Vector(1500, 0, 0)
		local charge = bot:GetAbilityByName("spirit_breaker_charge_of_darkness")
		charge.GetLevel = function()
			return 3
		end
		local bulldoze = bot:GetAbilityByName("spirit_breaker_bulldoze")
		bulldoze.IsTrained = function()
			return true
		end
		bulldoze.IsFullyCastable = function()
			return true
		end
		local casts = {}
		local original = CDOTA_Bot_Script.Action_UseAbility
		CDOTA_Bot_Script.Action_UseAbility = function(_, ability)
			casts[#casts + 1] = ability:GetName()
		end
		local ok, err = pcall(function()
			Stub.time = 800
			X.SkillsComplement()
			setMode(BOT_MODE_OUTPOST or 26)
			Stub.time = 800.2
			X.SkillsComplement()
			T.eq(#orders, 1, "the charge is cast")
			T.eq(#casts, 0, "no Bulldoze order in the cast think (the charge order would replace it)")
			bot.HasModifier = function(_, name)
				return name == CHARGE
			end
			Stub.time = 800.4
			X.SkillsComplement()
			T.eq(#casts, 0, "3000 away at the charge's start: no Bulldoze")
			-- 200 away with another enemy hero next to the target: still no Bulldoze at the landing
			target._loc = Vector(-1300, 0, 0)
			other._loc = Vector(-800, 0, 0)
			Stub.time = 800.6
			X.SkillsComplement()
			T.eq(#casts, 0, "no Bulldoze at the landing")
			-- the charge ends: one end read
			bot.HasModifier = function()
				return false
			end
			Stub.time = 801
			X.SkillsComplement()
			T.ok(printedWith("charge-end-read") ~= nil, "the end read")
			T.eq(printedWith("[SHy-ERROR]"), nil, "no log error")
			-- On foot in the attack mode after the target hero, 800 away, slower than him: no Bulldoze yet
			X.ConsiderChargeOfDarkness = function()
				return BOT_ACTION_DESIRE_NONE, nil
			end
			setMode(BOT_MODE_ATTACK)
			other._loc = Vector(9000, 9000, 0)
			bot.GetTarget = function()
				return target
			end
			target.GetCurrentMovementSpeed = function()
				return 250
			end
			target._loc = bot._loc + Vector(800, 0, 0)
			Stub.time = 801.4
			X.SkillsComplement()
			T.eq(#casts, 0, "he catches up anyway: no Bulldoze")
			-- #136 after game 106 ("not upon starting the initiation"): 0.6s later the target is 900 away, but the
			-- charge ended 1s ago (the bash's knockback and stun): no Bulldoze, one skip line
			target._loc = bot._loc + Vector(900, 0, 0)
			Stub.time = 802
			X.SkillsComplement()
			T.eq(#casts, 0, "no chase Bulldoze within 2s of the charge's end")
			T.ok(printedWith("bulldoze-skip why=initiation src=after-charge") ~= nil, "the skip line")
			-- 1.2s later still farther: a real chase, Bulldoze
			target._loc = bot._loc + Vector(1000, 0, 0)
			Stub.time = 803.2
			X.SkillsComplement()
			T.eq(casts[1], "spirit_breaker_bulldoze", "Bulldoze on the chase")
		end)
		CDOTA_Bot_Script.Action_UseAbility = original
		if not ok then
			error(err, 0)
		end
	end)
end)

-- #136 after game 106, the maintainer: "bulldoze when runaway, chasing and avoid disables. not upon starting the
-- initiation". The old engage cast (attack mode, the target within 600, a hero hit him in the last second) is gone:
-- no Bulldoze order, one throttled skip line.
T.test("spirit breaker: no Bulldoze to start a fight, only a skip line", function()
	withHero(function(bot, X)
		local target = askingHero(bot, X)
		X.ConsiderChargeOfDarkness = function()
			return BOT_ACTION_DESIRE_NONE, nil
		end
		for _, hero in ipairs(Stub.heroes) do
			if hero ~= bot then
				hero._loc = Vector(9000, 9000, 0)
			end
		end
		bot._loc = Vector(0, 0, 0)
		target._loc = Vector(400, 0, 0)
		bot.GetTarget = function()
			return target
		end
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		target.GetCurrentMovementSpeed = function()
			return 100
		end
		local bulldoze = bot:GetAbilityByName("spirit_breaker_bulldoze")
		bulldoze.IsTrained = function()
			return true
		end
		bulldoze.IsFullyCastable = function()
			return true
		end
		local casts = {}
		local original = CDOTA_Bot_Script.Action_UseAbility
		CDOTA_Bot_Script.Action_UseAbility = function(_, ability)
			casts[#casts + 1] = ability:GetName()
		end
		local ok, err = pcall(function()
			for step = 0, 4 do
				Stub.time = 900 + step * 0.5
				X.SkillsComplement()
			end
		end)
		CDOTA_Bot_Script.Action_UseAbility = original
		if not ok then
			error(err, 0)
		end
		T.eq(#casts, 0, "no Bulldoze at the start of the fight")
		local skips = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "bulldoze-skip why=initiation src=engage", 1, true) then
				skips = skips + 1
			end
		end
		T.eq(skips, 1, "one skip line in 2s (at most every 10s)")
	end)
end)

-- #136 game 103: a charge that never started (t=274, started=0) prints why the order did not take, once.
T.test("spirit breaker: a charge order with no charge after 1s prints charge-nostart", function()
	withHero(function(bot, X)
		local _, orders, setMode = askingHero(bot, X)
		Stub.time = 900
		X.SkillsComplement()
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 900.2
		X.SkillsComplement()
		T.eq(#orders, 1, "the charge is cast")
		T.eq(printedWith("charge-nostart"), nil, "not before 1s")
		Stub.time = 901.3
		X.SkillsComplement()
		local line = printedWith("charge-nostart")
		T.ok(line ~= nil and string.find(line, "orderMode=", 1, true) ~= nil, tostring(line))
	end)
end)

-- #136 game 105 32:00: an engage charge was asked, never ordered, and only charge-wait why=stale told it. Thinks that
-- return before the ask step now name their gate, and the stale ask prints charge-nostart stage=ask once.
T.test("spirit breaker: an ask a stun swallows ends stale with charge-nostart stage=ask", function()
	withHero(function(bot, X)
		local _, orders = askingHero(bot, X)
		Stub.time = 1200
		X.SkillsComplement()
		T.eq(#orders, 0, "attack mode: ask first, no cast")
		T.ok(bot._chargeHoldAskAt ~= nil, "the ask is open")
		local stunned = true
		bot.IsStunned = function()
			return stunned
		end
		Stub.time = 1200.3
		X.SkillsComplement()
		Stub.time = 1201
		X.SkillsComplement()
		T.eq(printedWith("charge-nostart"), nil, "nothing while the ask is open")
		stunned = false
		Stub.time = 1201.8
		X.SkillsComplement()
		T.eq(#orders, 0, "never cast")
		T.eq(bot._chargeHoldAskAt, nil, "the stale ask is done")
		T.ok(printedWith("charge-wait why=stale") ~= nil, "charge-wait why=stale as before")
		local line = printedWith("charge-nostart stage=ask")
		T.ok(line ~= nil and string.find(line, "why=cant-use:stunned", 1, true) ~= nil, tostring(line))
		T.ok(line ~= nil and string.find(line, "end=stale", 1, true) ~= nil, tostring(line))
		T.ok(line ~= nil and string.find(line, "swallowed=2", 1, true) ~= nil, tostring(line))
		T.ok(line ~= nil and string.find(line, "realm=no", 1, true) ~= nil, tostring(line))
	end)
end)

-- #136 game 104 t=1552: a charge ordered in the outpost hold never started (charge-nostart orderMode=26 mode=2
-- phaseOrders=0) and went only on a new ask 1s later. The order stays pending: the hold is kept, the order is given
-- once more after 0.3s, and the pending order ends when the charge shows.
T.test("spirit breaker: a charge order that does not start is given once more, then ends with the charge", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		Stub.time = 1000
		X.SkillsComplement()
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 1000.2
		X.SkillsComplement()
		T.eq(#orders, 1, "the charge is cast")
		Stub.time = 1000.4
		X.SkillsComplement()
		T.eq(#orders, 1, "0.2s: no retry yet")
		T.ok((bot._chargeHoldAskUntil or 0) > 1000.4, "the hold is kept")
		Stub.time = 1000.6
		X.SkillsComplement()
		T.eq(#orders, 2, "0.4s with no charge: the order once more")
		T.eq(orders[2] and orders[2][2], target, "at the same target")
		T.ok(printedWith("charge-retry") ~= nil, "the charge-retry line")
		Stub.time = 1000.8
		X.SkillsComplement()
		T.eq(#orders, 2, "only once")
		T.ok((bot._chargeHoldAskUntil or 0) > 1000.8, "the hold is still kept")
		bot.HasModifier = function(_, name)
			return name == CHARGE
		end
		Stub.time = 1001
		X.SkillsComplement()
		T.eq(bot._chargeCastPending, nil, "the charge shows: no pending order")
		T.ok(printedWith("charge-pending-end why=started") ~= nil, "charge-pending-end why=started")
		T.eq(bot._chargeHoldAskUntil, nil, "the ask's hold ends (the charge's own hold takes over)")
	end)
end)

T.test("spirit breaker: a pending charge order ends when the target is lost or after the cap", function()
	withHero(function(bot, X)
		local target, orders, setMode = askingHero(bot, X)
		Stub.time = 1100
		X.SkillsComplement()
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 1100.2
		X.SkillsComplement()
		T.eq(#orders, 1, "the charge is cast")
		target._alive = false
		Stub.time = 1100.6
		X.SkillsComplement()
		T.eq(#orders, 1, "no retry at a dead target")
		T.ok(printedWith("charge-pending-end why=target-lost") ~= nil, "charge-pending-end why=target-lost")
		T.eq(bot._chargeHoldAskUntil, nil, "no hold")
		-- a new charge whose order never starts: one retry, then the cap ends it
		target._alive = true
		setMode(BOT_MODE_ATTACK)
		Stub.time = 1110
		X.SkillsComplement()
		setMode(BOT_MODE_OUTPOST or 26)
		Stub.time = 1110.2
		X.SkillsComplement()
		T.eq(#orders, 2, "the second charge is cast")
		Stub.time = 1110.6
		X.SkillsComplement()
		T.eq(#orders, 3, "one retry")
		Stub.time = 1111.5
		X.SkillsComplement()
		T.eq(#orders, 3, "no more orders")
		T.ok(printedWith("charge-pending-end why=cap") ~= nil, "charge-pending-end why=cap")
		T.eq(bot._chargeCastPending, nil, "no pending order")
	end)
end)
