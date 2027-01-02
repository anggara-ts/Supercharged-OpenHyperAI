-- Io's Glimmer Cape before the forced return of Relocate (#47), bots/heroes/hero_wisp.lua: one whole Relocate, from the
-- order to the line 8 s after the return. The rule itself is in tests/test_relocate_rules.lua.
local T = ...
local Stub = T.stub

local CAPE = "item_glimmer_cape on npc_dota_hero_wisp"
-- Seconds between two thinks: an exact binary number, so no time in here is off by a rounding error.
local STEP = 0.125

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- Io in slot 1 at the map's centre at 15% HP with an enemy hero 400 away: she takes Relocate home by herself.
-- noCape: she has no Glimmer Cape. ally: the second allied hero is tethered to her and hurt, and comes along.
-- s.sent holds the casts she orders since the landing.
local function scene(o)
	o = o or {}
	local bot = Stub.reset({ hero = "npc_dota_hero_wisp", time = 1500 })
	local s = { bot = bot, sent = {}, relocateCd = 0, capeCd = 0, tethered = o.ally == true }
	local ok, hero = Stub.load("bots/heroes/hero_wisp")
	T.ok(ok, "hero_wisp loads: " .. tostring(hero))
	local Rules = require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
	local home = require(GetScriptDirectory() .. "/lib/systems/utils").GetTeamFountainTpPoint()
	local ally, enemy = Stub.teams[GetTeam()][2], Stub.teams[GetOpposingTeam()][1]
	bot._loc = Vector(0, 0, 0)
	bot._hp = 0.15 * bot._maxHp
	enemy._loc = Vector(400, 0, 0)
	s.enemy = enemy
	if o.ally then
		ally._loc = Vector(300, 0, 0)
		ally._hp = 0.4 * ally._maxHp
		bot.stateTetheredHero = ally
	end
	for _, unit in ipairs({ bot, ally }) do
		unit.DistanceFromFountain = function()
			return 9000
		end
	end
	bot.HasModifier = function(_, name)
		return (s.tethered and name == "modifier_wisp_tether")
			or (s.capeOn == true and name == "modifier_item_glimmer_cape_fade")
			or (s.dust == true and name == "modifier_item_dustofappearance")
	end
	bot.IsInvisible = function()
		return s.invisible == true
	end
	bot.Action_UseAbility = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		s.sent[#s.sent + 1] = ability:GetName() .. " on " .. target:GetUnitName()
	end
	bot.Action_UseAbilityOnLocation = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	local relocate = bot:GetAbilityByName("wisp_relocate")
	relocate.GetLevel = function()
		return 1
	end
	relocate.IsFullyCastable = function()
		return s.relocateCd == 0
	end
	relocate.GetCooldownTimeRemaining = function()
		return s.relocateCd
	end
	local breaker = bot:GetAbilityByName("wisp_tether_break")
	breaker.IsHidden = function()
		return not s.tethered
	end
	breaker.IsFullyCastable = function()
		return s.tethered
	end
	if not o.noCape then
		local cape = Stub.newAbility("item_glimmer_cape", bot, false)
		cape.IsFullyCastable = function()
			return s.capeCd == 0
		end
		cape.GetCooldownTimeRemaining = function()
			return s.capeCd
		end
		bot._items[0] = cape
		bot.FindItemSlot = function(_, name)
			return name == "item_glimmer_cape" and 0 or -1
		end
	end
	-- Thinks until this time.
	function s.run(time)
		while Stub.time < time do
			Stub.time = Stub.time + STEP
			hero.SkillsComplement()
		end
	end
	-- The order, the cast, and the landing at the fountain when the cast delay is over.
	s.run(1500 + STEP)
	T.eq(s.sent[1], "wisp_relocate", "she orders Relocate")
	s.relocateCd = 100
	s.run(1500 + 2 * STEP)
	local landing = Stub.time + Rules.CastDelay(1, false)
	s.returnAt = landing + Rules.RETURN_TIME
	s.run(landing - STEP)
	bot._loc = home
	if o.ally then
		ally._loc = home
	end
	s.run(landing + 2)
	T.ok(printedLine("relocate%-result .* arrived=true"), "she is home")
	s.sent = {}
	return s
end

T.test("io: Glimmer Cape on herself just before the return when an enemy waits there", function()
	local s = scene()
	s.run(s.returnAt - 1.625)
	T.eq(#s.sent, 0, "not before the last second and a half")
	s.run(s.returnAt - 1.5)
	T.eq(table.concat(s.sent, ", "), CAPE)
	s.run(s.returnAt - 1.375)
	T.eq(#s.sent, 2, "ordered again until the cooldown shows the cast")
	s.capeCd, s.invisible = 15, true
	s.run(s.returnAt - 1.25)
	T.eq(#s.sent, 2, "and no more after it")
	T.ok(printedLine("relocate%-glimmer cast=true why=cast left=1%.%d enemies=1 hp=0%.15 mana="), "the line")
	s.run(s.returnAt)
	s.bot._loc = Vector(0, 0, 0)
	s.run(s.returnAt + 2)
	T.ok(
		printedLine("relocate%-back .* glimmer=true invisible=true hidden=true reveal=%- towerDist=%-1$"),
		"the line after the return"
	)
	T.eq(printedLine("relocate%-after"), nil, "too early to say whether she lived")
	s.run(s.returnAt + 8)
	T.ok(printedLine("relocate%-after died=false glimmer=true enemies=1 hp=0%.15$"), "she lived")
end)

T.test("io: no Glimmer Cape before the return when nobody waits there, or when she has none", function()
	local s = scene()
	s.enemy._loc = Vector(6000, 6000, 0)
	s.run(s.returnAt)
	T.eq(#s.sent, 0, "nobody there")
	T.ok(printedLine("relocate%-glimmer cast=false why=no%-enemy left=%-?0%.%d enemies=0"), "the line")

	s = scene()
	s.enemy._loc = Vector(6000, 6000, 0)
	s.run(s.returnAt - 0.75)
	T.eq(#s.sent, 0, "nobody there yet")
	s.enemy._loc = Vector(700, 0, 0)
	s.run(s.returnAt - 0.625)
	T.eq(s.sent[1], CAPE, "one came at the last moment")

	s = scene({ noCape = true })
	s.run(s.returnAt)
	T.eq(#s.sent, 0)
	T.ok(printedLine("relocate%-glimmer cast=false why=no%-item"), "no Cape")
end)

-- Game 255 t=2371-2376: the tether to the ally she brought broke on range and she tethered another hero; the return
-- still read keep for the first one, who stayed behind at 9% HP.
T.test("io: the return reads the tether to the ally she brought, not one to another hero", function()
	local s = scene({ ally = true })
	s.bot.stateTetheredHero = Stub.teams[GetTeam()][3]
	s.run(s.returnAt - 0.875)
	T.ok(printedLine("relocate%-return none why=no%-tether"), "no tether to him: nothing to keep or break")
	T.eq(printedLine("relocate%-return keep"), nil, "not kept")
	for _, sent in ipairs(s.sent) do
		T.ok(sent ~= "wisp_tether_break", "the other hero's tether is not broken for him")
	end
end)

T.test("io: the Glimmer Cape goes before the tether break, and never in its way", function()
	local s = scene({ ally = true })
	s.run(s.returnAt - 1.5)
	T.eq(s.sent[1], CAPE)
	s.capeCd, s.invisible = 15, true
	s.sent = {}
	s.run(s.returnAt - 1)
	T.eq(s.sent[1], "wisp_tether_break", "the hurt ally stays home")

	-- The Cape's order never went out: the ally is let go first, then the Cape is tried again.
	s = scene({ ally = true })
	s.run(s.returnAt - 1.125)
	T.eq(s.sent[#s.sent], CAPE)
	s.sent = {}
	s.run(s.returnAt - 1)
	T.eq(s.sent[1], "wisp_tether_break")
	s.tethered = false
	s.run(s.returnAt - 0.875)
	T.eq(s.sent[#s.sent], CAPE, "the ally is free")
end)

-- Game 256 t=3091-3094: she came back alone (Magnus had died); within 2 s of the Cape the defend mode gave an attack-move
-- and she tethered Techies, and relocate-back read invisible=false. Now: move orders only, from the Cape's order until
-- that line, with the mode Thinks held.
T.test("io: move orders only from the Cape until the line after the return reads it (game 256)", function()
	local s = scene()
	local hurt = Stub.teams[GetTeam()][3]
	local moves = 0
	s.bot.Action_MoveToLocation = function()
		moves = moves + 1
	end
	s.bot.Action_AttackUnit = function(_, unit)
		s.sent[#s.sent + 1] = "attack " .. unit:GetUnitName()
	end
	s.bot.Action_AttackMove = function()
		s.sent[#s.sent + 1] = "attack-move"
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	s.run(s.returnAt - 1.625)
	hurt._loc = s.bot:GetLocation()
	hurt._hp = 0.4 * hurt._maxHp
	s.run(s.returnAt - 1.5)
	T.eq(table.concat(s.sent, ", "), CAPE)
	T.ok(OhaCastGuard(s.bot), "the mode Thinks wait from the order on")
	s.capeCd, s.capeOn = 15, true
	s.run(s.returnAt - 1)
	s.invisible = true
	s.run(s.returnAt)
	s.bot._loc = Vector(0, 0, 0)
	s.run(s.returnAt + 1.375)
	T.eq(table.concat(s.sent, ", "), CAPE, "no Tether, no attack, no other cast")
	T.ok(moves >= 20, "a move every think: " .. moves)
	T.ok(OhaCastGuard(s.bot), "still held after the landing")
	T.ok(printedLine("glimmer%-hold start left=1%.%d tethered=false$"), "the start line")
	T.eq(printedLine("glimmer%-hold end"), nil, "not over yet")
	s.run(s.returnAt + 2)
	T.ok(
		printedLine(
			"glimmer%-hold end why=landed secs=2%.%d moves=%d+ attacks=0 atReturn=true invisible=true hidden=true"
				.. " reveal=%- towerDist=%-1$"
		),
		"the end line"
	)
	T.ok(printedLine("relocate%-back .* glimmer=true invisible=true hidden=true "), "the line after the return")
	T.eq(s.bot._castHoldUntil, nil, "the hold is let go")
	T.ok(not OhaCastGuard(s.bot), "the mode Thinks run again")
end)

T.test("io: the glimmer hold lets go when the Cape does not hide her, or its order never went out", function()
	-- Cast (the cooldown shows it), but neither the invisibility nor the modifier comes: dispelled, say.
	local s = scene()
	s.run(s.returnAt - 1.5)
	T.eq(s.sent[1], CAPE)
	s.capeCd = 15
	s.run(s.returnAt - 0.75)
	T.eq(printedLine("glimmer%-hold end"), nil, "the fade time")
	s.run(s.returnAt - 0.5)
	T.ok(
		printedLine("glimmer%-hold end why=gone .* atReturn=%- invisible=false hidden=false reveal=%- towerDist=%-1$"),
		"let go, and no reveal to name"
	)
	T.eq(s.bot._castHoldUntil, nil)

	-- The order never went out: the hold ends with the last try.
	s = scene()
	s.run(s.returnAt + 2)
	T.eq(s.sent[1], CAPE)
	T.ok(printedLine("relocate%-glimmer cast=false"), "never cast")
	T.eq(s.bot._castHoldUntil, nil)
end)

T.test("io: the glimmer hold's fade time counts from the cast, not from the first order", function()
	-- The cooldown shows the cast half a second after the first order (game 256: cast=true at left=1.0 and 1.3), and
	-- the Cape's modifier comes half a second after that.
	local s = scene()
	s.run(s.returnAt - 1)
	T.eq(s.sent[1], CAPE)
	s.capeCd = 15
	s.run(s.returnAt - 0.5)
	s.capeOn = true
	s.run(s.returnAt + 1.375)
	T.eq(printedLine("glimmer%-hold end"), nil, "not let go in the fade time")
	for _, sent in ipairs(s.sent) do
		T.eq(sent, CAPE, "only the Cape's orders")
	end
	s.run(s.returnAt + 2)
	T.ok(printedLine("glimmer%-hold end why=landed"), "held until the line after the return")
end)

-- Games 258-305: 9 of 102 holds ended invisible=false while the Cape's modifier was still on her (why=landed, never
-- why=gone). The glimmer-lost line names what was on her when the invisibility went, once per Relocate.
T.test("io: one glimmer-lost line when the Cape's invisibility goes during the hold, none while it lasts", function()
	local function lostLines()
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "glimmer%-lost") then
				n = n + 1
			end
		end
		return n
	end
	-- Hidden at the return, then seen half a second later by an enemy Dust, the Cape's modifier still on.
	local s = scene()
	s.run(s.returnAt - 1.5)
	T.eq(s.sent[1], CAPE)
	s.capeCd, s.capeOn = 15, true
	s.run(s.returnAt - 1)
	s.invisible = true
	s.run(s.returnAt + 0.5)
	T.eq(lostLines(), 0, "not while she is hidden")
	s.invisible, s.dust = false, true
	s.run(s.returnAt + 0.75)
	T.ok(
		printedLine(
			"glimmer%-lost after=hidden sinceReturn=0%.%d cape=true truesight=false dust=true towerDist=%-1 action=0"
				.. " ability=%- "
		),
		"the line"
	)
	s.run(s.returnAt + 2)
	T.eq(lostLines(), 1, "once per Relocate")
	T.ok(
		printedLine("glimmer%-hold end why=landed .* invisible=false hidden=revealed reveal=dust towerDist=%-1$"),
		"the end line names the reveal (game 439 t=3860)"
	)
	T.ok(printedLine("relocate%-back .* glimmer=true invisible=false hidden=revealed reveal=dust "), "and the last")

	-- Never hidden: the line comes at the return.
	s = scene()
	s.run(s.returnAt - 1.5)
	s.capeCd, s.capeOn = 15, true
	s.run(s.returnAt - 0.125)
	T.eq(lostLines(), 0, "not before the return")
	s.run(s.returnAt + 0.25)
	T.ok(printedLine("glimmer%-lost after=never sinceReturn=0%.%d cape=true"), "the line at the return")
	s.run(s.returnAt + 2)
	T.eq(lostLines(), 1, "once")

	-- Hidden through the hold: no line.
	s = scene()
	s.run(s.returnAt - 1.5)
	s.capeCd, s.capeOn = 15, true
	s.run(s.returnAt - 1)
	s.invisible = true
	s.run(s.returnAt + 2)
	T.ok(printedLine("glimmer%-hold end why=landed .* invisible=true hidden=true "), "held to the end")
	T.eq(lostLines(), 0, "no line")

	-- Game 439 t=2877: the Cape came back from its cooldown just before the return. No "never" line while it still
	-- fades at the landing; once the fade can be over, "never"; and a later loss gets its own line.
	s = scene()
	s.capeCd = 5
	s.run(s.returnAt - 0.5)
	T.eq(#s.sent, 0, "on cooldown")
	s.capeCd = 0
	s.run(s.returnAt - 0.375)
	T.eq(s.sent[1], CAPE, "ordered once it is back")
	s.capeCd, s.capeOn = 15, true
	s.run(s.returnAt + 0.25)
	T.eq(lostLines(), 0, "still fading at the landing")
	s.run(s.returnAt + 0.75)
	T.ok(printedLine("glimmer%-lost after=never sinceReturn=0%.%d cape=true"), "the fade could be over")
	s.invisible = true
	s.run(s.returnAt + 1)
	s.invisible = false
	s.run(s.returnAt + 1.25)
	T.ok(printedLine("glimmer%-lost after=hidden "), "the loss after it")
	s.run(s.returnAt + 2)
	T.eq(lostLines(), 2, "one of each kind")
	T.ok(printedLine("glimmer%-hold end why=landed .* hidden=false reveal=%- "), "no reveal read: ours to find")
end)
