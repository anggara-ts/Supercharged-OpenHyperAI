-- Life Stealer's Infest (#14), bots/heroes/hero_life_stealer.lua: creeps only, which creep he flees into, when he comes
-- out of it, and the log lines that show how a stay in one ends.
local T = ...
local Stub = T.stub

-- What X.ConsiderInfest gives with an escape.
local ESCAPE = { besideEnemy = 0 }

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end
local function yes()
	return true
end
local function no()
	return false
end

-- Life Stealer in slot 1 with his hero file loaded. s.sent holds the casts he and the creep order, s.caster who gave
-- the last one without a target, s.walk the creep's last move order.
local function scene()
	local bot = Stub.reset({ hero = "npc_dota_hero_life_stealer", time = 900 })
	local s = { bot = bot, cooldown = 0, sent = {} }
	CDOTA_Bot_Script.Action_UseAbility = function(unit, ability)
		s.sent[#s.sent + 1] = ability:GetName()
		s.caster = unit
	end
	local ok, hero = Stub.load("bots/heroes/hero_life_stealer")
	T.ok(ok, "hero_life_stealer loads: " .. tostring(hero))
	s.hero = hero
	s.Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	s.enemy = Stub.teams[GetOpposingTeam()][1]
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		s.sent[#s.sent + 1] = ability:GetName() .. " on " .. target:GetUnitName()
	end
	s.infest = bot:GetAbilityByName("life_stealer_infest")
	s.infest.GetCooldownTimeRemaining = function()
		return s.cooldown
	end
	-- What Infest takes from the host each second, in percent: 1.5 / 0.75 / 0 by level.
	s.drain = 1.5
	s.infest.GetSpecialValueFloat = function(_, key)
		return key == "creep_max_hp_drain_pct_per_second" and s.drain or 0
	end
	-- His own skill think; target: what he wants to infest, or nil. escape: ESCAPE or nil.
	function s.skills(target, escape)
		hero.ConsiderInfest = function()
			return target ~= nil and BOT_ACTION_DESIRE_HIGH or BOT_ACTION_DESIRE_NONE, target, escape
		end
		hero.SkillsComplement()
	end
	-- A lane creep or a neutral one, dx from him. It can use Consume, which is hidden as in the game file.
	function s.creep(team, dx)
		local name = "npc_dota_creep_badguys_melee"
		if team == TEAM_RADIANT then
			name = "npc_dota_creep_goodguys_melee"
		elseif team == TEAM_NEUTRAL then
			name = "npc_dota_neutral_kobold"
		end
		local creep = Stub.newUnit({ name = name, team = team, loc = bot._loc + Vector(dx or 0, 0, 0) })
		local consume = creep:GetAbilityByName("life_stealer_consume")
		consume._hidden = true
		consume.IsFullyCastable = yes
		creep.Action_MoveToLocation = function(_, location)
			s.walk = location
		end
		return creep
	end
	-- s.shared: the units that get the shared minion think instead of his own.
	s.shared = {}
	function s.catchShared()
		require(GetScriptDirectory() .. "/lib/hero/minion").MinionThink = function(unit)
			s.shared[#s.shared + 1] = unit
		end
	end
	-- One think of the creep a second later, with him at this share of HP and the enemy hero this far away.
	function s.creepThinks(creep, hp, enemyDistance)
		bot._hp = hp * bot._maxHp
		s.enemy._loc = bot._loc + Vector(enemyDistance, 0, 0)
		s.walk = nil
		Stub.time = Stub.time + 1
		hero.MinionThink(creep)
		return s.walk
	end
	return s
end

-- He flees at 20% HP, a retreating ally next to him, from three enemy heroes 350, 400 and 450 away who would kill him.
-- s.own and s.hostile: the lane creeps around him; s.neutral: the neutral ones.
local function fleeing()
	local s = scene()
	local ally = Stub.teams[GetTeam()][2]
	s.enemies, s.own, s.hostile, s.neutral = {}, {}, {}, {}
	for i = 1, 3 do
		local enemy = Stub.teams[GetOpposingTeam()][i]
		enemy._loc = s.bot._loc + Vector(300 + 50 * i, 0, 0)
		enemy.GetEstimatedDamageToTarget = function()
			return 1000
		end
		s.enemies[i] = enemy
	end
	ally._loc = s.bot._loc + Vector(-100, 0, 0)
	for _, hero in ipairs({ s.bot, ally }) do
		hero._hp = 0.2 * hero._maxHp
		hero.GetActiveMode = function()
			return BOT_MODE_RETREAT
		end
		hero.GetActiveModeDesire = function()
			return 0.95
		end
		hero.DistanceFromFountain = function()
			return 5000
		end
	end
	s.bot.GetNearbyHeroes = function(_, _, enemy)
		return enemy and s.enemies or { s.bot, ally }
	end
	s.bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and s.hostile or s.own
	end
	s.bot.GetNearbyCreeps = function(_, _, enemy)
		local creeps = {}
		for _, list in ipairs(enemy and { s.hostile, s.neutral } or { s.own }) do
			for _, creep in ipairs(list) do
				creeps[#creeps + 1] = creep
			end
		end
		return creeps
	end
	s.bot.GetNearbyNeutralCreeps = function()
		return s.neutral
	end
	s.infest.IsTrained = yes
	s.infest.IsFullyCastable = yes
	-- One of ours stands at 60% of its health: Infest at level 1 wears that down in 40 s.
	local newCreep = s.creep
	function s.creep(team, dx)
		local creep = newCreep(team, dx)
		if team == GetTeam() then
			creep._hp = 0.6 * creep._maxHp
		end
		return creep
	end
	-- His next skill think: the cast he orders, or nil.
	function s.flee()
		s.sent = {}
		Stub.time = Stub.time + 1 / 30
		s.hero.SkillsComplement()
		return s.sent[1]
	end
	return s
end

T.test("infest: he escapes into a creep, never into an allied hero", function()
	local s = fleeing()
	T.eq(s.flee(), nil, "a retreating ally next to him, no creep")
	s.own[1] = s.creep(GetTeam())
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee")
	T.ok(
		printedLine("infest host=creep_goodguys_melee kind=own hp=0%.20 escape=yes besideEnemy=0 dist=0$"),
		"the log line"
	)
end)

-- Game 252: a bot steers neither an enemy's creep nor one of ours from inside, so only the way to it counts.
T.test("infest: the nearest lane creep, an enemy's or one of ours, and no neutral one", function()
	local s = fleeing()
	s.neutral[1] = s.creep(TEAM_NEUTRAL, -50)
	T.eq(s.flee(), nil, "a neutral creep at its camp may live for minutes")
	s.hostile[1] = s.creep(GetOpposingTeam(), -600)
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_badguys_melee", "the only lane creep")
	T.ok(printedLine("infest host=creep_badguys_melee kind=enemy hp=0%.20 escape=yes besideEnemy=0 dist=600$"), "enemy")
	s.own[1] = s.creep(GetTeam(), -300)
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "ours is nearer")
	T.ok(printedLine("infest host=creep_goodguys_melee kind=own hp=0%.20 escape=yes besideEnemy=0 dist=300$"), "own")
	s.hostile[2] = s.creep(GetOpposingTeam(), -200)
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_badguys_melee", "theirs is nearer again")
	s.hostile[2].IsDominated = yes
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "not one that a player controls")
end)

T.test("infest: not into a creep that stands nearer to an enemy hero than to him", function()
	local s = fleeing()
	s.hostile[1] = s.creep(GetOpposingTeam(), 300)
	T.eq(s.flee(), nil, "300 from him, 50 from an enemy hero")
	s.own[1] = s.creep(GetTeam(), 300)
	T.eq(s.flee(), nil, "one of ours there is no better")
	s.own[2] = s.creep(GetTeam(), -500)
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "one of ours on the safe side")
	T.eq(s.bot._infestStay.host, s.own[2])
	T.ok(printedLine("kind=own hp=0%.20 escape=yes besideEnemy=2 dist=%d+$"), "the two he left out are counted")

	s = fleeing()
	s.hostile[1] = s.creep(GetOpposingTeam(), 300)
	s.enemies[1].HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	for i = 2, 3 do
		s.enemies[i]._loc = s.bot._loc + Vector(-700, 0, 0)
	end
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_badguys_melee", "only an image stands by it")
end)

-- Game 253, t=2640: Infest at level 3, one of our own flagbearers, and he was inside until the game ended.
T.test("infest: not into one of our own creeps that would live on", function()
	local s = fleeing()
	s.own[1] = s.creep(GetTeam(), -100)
	s.drain = 0
	T.eq(s.flee(), nil, "level 3: nothing takes its health")
	T.ok(printedLine("infest%-none besideEnemy=0 tooLong=1 hp=0%.20$"), "the line")
	s.drain = 0.75
	T.eq(s.flee(), nil, "level 2: 80 s from 60% of its health")
	s.own[1]._hp = 0.3 * s.own[1]._maxHp
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "30% of its health: 40 s")
	s.drain = 1.5
	s.own[1]._hp = s.own[1]._maxHp
	T.eq(s.flee(), nil, "level 1: 67 s from full health")
	s.own[1]._hp = 0.6 * s.own[1]._maxHp
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "60% of its health: 40 s")

	s = fleeing()
	s.drain = 0
	s.own[1] = s.creep(GetTeam(), -100)
	s.hostile[1] = s.creep(GetOpposingTeam(), -600)
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_badguys_melee", "one of theirs, though farther away")
end)

-- Live game c8b4b8f, t=922-967: at 100% HP, not hit once, into our siege creep for 44 s while his team fought.
T.test("infest: he hides in a creep only when he is hurt, in one of theirs too", function()
	local s = fleeing()
	s.own[1] = s.creep(GetTeam(), -100)
	s.hostile[1] = s.creep(GetOpposingTeam(), -200)
	for _, share in ipairs({ 1, 0.8, 0.51 }) do
		s.bot._hp = share * s.bot._maxHp
		T.eq(s.flee(), nil, "at " .. share .. " of his health")
	end
	T.eq(printedLine("infest%-none"), nil, "a healthy one was not looking for a creep: no line")
	s.bot._hp = 0.49 * s.bot._maxHp
	T.eq(s.flee(), "life_stealer_infest on npc_dota_creep_goodguys_melee", "below half")
end)

T.test("infest: a long stay prints a line every 20 s from the purchase think", function()
	local s = scene()
	local Watch = require(GetScriptDirectory() .. "/lib/systems/infest_watch")
	Watch.Tick(s.bot)
	local creep = s.creep(GetTeam())
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	Stub.time = Stub.time + 19
	Watch.Tick(s.bot)
	T.eq(printedLine("infest%-inside"), nil, "19 s: not yet")
	creep._loc = creep._loc + Vector(300, 0, 0)
	Stub.time = Stub.time + 2
	Watch.Tick(s.bot)
	T.ok(
		printedLine(
			"infest%-inside host=creep_goodguys_melee kind=own secs=21 hp=1%.00 hostAlive=yes hostHp=1%.00 moved=300 thinks=0 thinkAgo=%-1%.0 tries=0$"
		),
		"the line"
	)
	local function count()
		local n = 0
		for _, line in ipairs(Stub.printed) do
			n = n + (string.find(line, "infest%-inside") and 1 or 0)
		end
		return n
	end
	Stub.time = Stub.time + 10
	Watch.Tick(s.bot)
	T.eq(count(), 1, "10 s later: no second one")
	Stub.time = Stub.time + 10
	Watch.Tick(s.bot)
	T.eq(count(), 2, "20 s later")
	s.bot._alive = false
	Stub.time = Stub.time + 40
	Watch.Tick(s.bot)
	T.eq(count(), 2, "dead is not inside")
end)

T.test("infest: after an escape he comes out above 90% HP, and the creep walks home until then", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	local home = s.Fu.GetTeamFountain()
	local fight = s.bot._loc + Vector(2000, 0, 0)
	s.Fu.GetTeamFightLocation = function()
		return fight
	end
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	T.eq(s.creepThinks(creep, 0.6, 400), home, "60%, an enemy hero near")
	T.eq(s.creepThinks(creep, 0.9, 400), home, "90%, an enemy hero near")
	T.eq(s.creepThinks(creep, 0.6, 3000), home, "60%, nobody near: the way to the fight leads back to them")
	T.eq(s.creepThinks(creep, 0.93, 3000), fight, "93%, nobody near")
	T.eq(#s.sent, 1, "only the Infest so far")
	T.eq(s.creepThinks(creep, 0.93, 400), nil, "93%, an enemy hero near")
	T.eq(s.sent[2], "life_stealer_consume")
	T.eq(s.bot._infestStay.why, "enemies")
end)

-- No order has moved the creep yet, so a stay tries the ways to give one, four seconds each.
T.test("infest: the creep gets its walk order in other ways when the first does nothing", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	local home = s.Fu.GetTeamFountain()
	local direct, attack = 0, 0
	creep.Action_MoveDirectly = function()
		direct = direct + 1
	end
	creep.Action_AttackMove = function()
		attack = attack + 1
	end
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	for i = 1, 4 do
		T.eq(s.creepThinks(creep, 0.4, 400), home, "think " .. i)
	end
	creep._loc = creep._loc + (home - creep._loc) * 0.5
	local gained = GetUnitToLocationDistance(creep, home)
	T.eq(s.creepThinks(creep, 0.4, 400), nil, "the second way")
	T.eq(s.sent[#s.sent], "life_stealer_control", "the hidden spell, when the creep has it")
	T.eq(s.caster, creep)
	local line = printedLine("infest%-try way=move secs=4%.0 gained=%d+ host=creep_badguys_melee kind=enemy$")
	T.ok(line, "the line of the first way")
	T.near(tonumber(string.match(line, "gained=(%d+)")), gained, 1, "half of the way home")
	for _ = 1, 4 do
		s.creepThinks(creep, 0.4, 400)
	end
	T.ok(printedLine("infest%-try way=control secs=4%.0 gained=0 "))
	T.eq(direct, 0, "no order at all for comparison")
	for _ = 1, 8 do
		s.creepThinks(creep, 0.4, 400)
	end
	T.eq(direct, 4)
	T.eq(attack, 1)
	T.ok(printedLine("infest%-try way=none "))
	T.ok(printedLine("infest%-try way=direct "))
	T.eq(printedLine("infest%-try way=attack "), nil, "still running")
	T.eq(printedLine("format%-error"), nil)
end)

T.test("infest: a stay that is no escape ends as before, above 50% HP with an enemy hero near", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep)
	T.ok(
		printedLine("infest host=creep_badguys_melee kind=enemy hp=1%.00 escape=no besideEnemy=0 dist=0$"),
		"the log line"
	)
	T.eq(s.creepThinks(creep, 0.5, 400), s.Fu.GetTeamFountain())
	T.eq(#s.sent, 1)
	s.creepThinks(creep, 0.6, 400)
	T.eq(s.sent[2], "life_stealer_consume")
end)

-- No game has shown that his own think runs inside a creep. If it does, it keeps to the same rule for longer than the 5
-- s after which an order that never landed is dropped.
T.test("infest: his own think does not bring him out of an escape below 90% HP either", function()
	for _, escape in ipairs({ ESCAPE, false }) do
		local s = scene()
		local isInside = false
		local function inside()
			return isInside
		end
		local consume = s.bot:GetAbilityByName("life_stealer_consume")
		consume.IsTrained, consume.IsFullyCastable = inside, inside
		s.infest.GetSpecialValueInt = function(_, key)
			return key == "radius" and 600 or 0
		end
		s.bot.HasModifier = function(_, name)
			return isInside and name == "modifier_life_stealer_infest"
		end
		s.bot.GetActiveMode = function()
			return BOT_MODE_ATTACK
		end
		s.bot.GetTarget = function()
			return s.enemy
		end
		s.enemy._loc = s.bot._loc + Vector(300, 0, 0)
		s.skills(s.creep(GetOpposingTeam()), escape or nil)
		isInside, s.cooldown = true, 80
		s.bot._hp = 0.85 * s.bot._maxHp
		for _ = 1, 8 do
			Stub.time = Stub.time + 1
			s.skills(nil)
		end
		if escape then
			T.eq(#s.sent, 1, "85%, his target in reach, 8 s inside")
			s.bot._hp = 0.91 * s.bot._maxHp
			s.skills(nil)
		end
		T.eq(s.sent[2], "life_stealer_consume", escape and "91%" or "no escape, 85%")
		T.eq(s.bot._infestStay.why, "own-think")
		T.eq(s.bot._infestStay.byUnit, "hero")
		T.eq(printedLine("infest%-out"), nil, "the stay is not over while he is inside")
	end
end)

T.test("infest: his illusions are no host, and a chased creep never gets the shared minion think", function()
	local s = scene()
	s.catchShared()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep, ESCAPE)
	local image = Stub.newUnit({ name = "npc_dota_hero_life_stealer", team = GetTeam(), loc = s.bot._loc })
	image.IsIllusion = yes
	image:GetAbilityByName("life_stealer_consume").IsFullyCastable = yes
	s.creepThinks(image, 1, 400)
	T.eq(s.shared[1], image, "an illusion of his has the spell too")
	T.eq(#s.sent, 1, "but does not use it")
	T.eq(printedLine("infest%-creep%-thinks"), nil, "and is no proof that he steers the creep")

	creep:GetAbilityByName("life_stealer_consume").IsFullyCastable = no
	T.eq(s.creepThinks(creep, 0.4, 400), s.Fu.GetTeamFountain(), "chased, before it can use Consume")
	T.eq(#s.shared, 1, "the shared think would attack the hero")
	T.ok(printedLine("infest%-creep%-thinks host=creep_badguys_melee kind=enemy .* consume=no$"), "the log line")
	s.creepThinks(creep, 0.4, 3000)
	T.eq(s.shared[2], creep, "nobody near")
end)

-- The game files name Consume only among his own abilities.
T.test("infest: a creep without Consume is his host too: it walks home, and he uses his own to come out", function()
	local s = scene()
	s.catchShared()
	local home = s.Fu.GetTeamFountain()
	local creep, other = s.creep(TEAM_NEUTRAL), s.creep(GetOpposingTeam())
	creep.GetAbilityByName = function()
		return nil
	end
	other.GetAbilityByName = creep.GetAbilityByName
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	s.creepThinks(other, 0.4, 400)
	T.eq(s.shared[1], other, "a creep of another kind is not the host")
	T.eq(s.creepThinks(creep, 0.4, 400), home, "chased")
	T.ok(
		printedLine("infest%-creep%-thinks host=neutral_kobold kind=neutral secs=2%.0 hp=0%.40 consume=none$"),
		"the log line"
	)
	s.creepThinks(creep, 0.4, 3000)
	T.eq(s.shared[2], creep, "nobody near")
	T.eq(s.creepThinks(creep, 0.93, 400), home, "time to leave, but his own is not ready")
	T.eq(#s.sent, 1, "only the Infest so far")
	local consume = s.bot:GetAbilityByName("life_stealer_consume")
	consume.IsTrained, consume.IsFullyCastable = yes, yes
	T.eq(s.creepThinks(creep, 0.93, 400), home, "an order to him leaves the creep walking")
	T.eq(s.sent[2], "life_stealer_consume")
	T.eq(s.caster, s.bot)
	consume.IsFullyCastable = no
	creep._alive = false
	Stub.time = Stub.time + 0.3
	s.skills(nil)
	T.ok(
		printedLine("infest%-out host=neutral_kobold .* by=consume why=enemies tries=1 .* thinks=4 byUnit=hero$"),
		"the end line"
	)
end)

T.test("infest: when the creep's Consume does not bring him out, he tries his own by turns", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep, ESCAPE)
	local consume = s.bot:GetAbilityByName("life_stealer_consume")
	consume.IsTrained, consume.IsFullyCastable = yes, yes
	local casters = {}
	for i = 1, 6 do
		s.creepThinks(creep, 0.95, 400)
		casters[i] = s.caster == creep and "creep" or s.caster == s.bot and "hero" or "nobody"
	end
	T.eq(table.concat(casters, " "), "creep creep creep hero creep hero")
end)

T.test("infest: a stay in our lane creep ends when it dies", function()
	local s = scene()
	local creep = s.creep(GetTeam())
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	Stub.time = Stub.time + 12
	creep._alive = false
	s.bot._loc = s.bot._loc + Vector(1000, 1000, 0)
	s.skills(nil)
	local line = printedLine(
		"infest%-out host=creep_goodguys_melee kind=own secs=12%.0 by=host%-died why=%- tries=0 .* thinks=0 byUnit=%-$"
	)
	T.ok(line, "the end line")
	local home0, home = string.match(line, "home0=(%d+) home=(%d+)")
	T.ok(tonumber(home) > tonumber(home0) + 1000, "it carried him away from our fountain")
	T.eq(s.bot._infestStay, nil, "the stay is over")
end)

T.test("infest: the creep he controls lets him out when he is healed", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep)
	s.cooldown = 80
	s.bot._hp = 0.4 * s.bot._maxHp
	Stub.time = Stub.time + 1
	s.hero.MinionThink(creep)
	T.eq(#s.sent, 1, "only the Infest: he still heals")
	T.ok(printedLine("infest%-creep%-thinks host=creep_badguys_melee kind=enemy secs=1%.0 hp=0%.40 consume=yes$"))
	s.bot._hp = s.bot._maxHp
	Stub.time = Stub.time + 4
	s.hero.MinionThink(creep)
	T.eq(s.sent[2], "life_stealer_consume", "our cast filter lets the hidden Consume through")
	Stub.time = Stub.time + 0.3
	creep._alive = false
	s.skills(nil)
	T.ok(
		printedLine(
			"infest%-out host=creep_badguys_melee kind=enemy secs=5%.3 by=consume why=healed tries=1 .* byUnit=creep$"
		)
	)
end)

T.test("infest: the end line shows how far the creep walked while he was inside", function()
	local s = scene()
	local home = s.Fu.GetTeamFountain()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep, ESCAPE)
	-- Half a second on his way to it, while it walks on.
	creep._loc = home + Vector(3000, 0, 0)
	Stub.time = Stub.time + 0.5
	s.skills(nil)
	s.cooldown = 80
	for i = 1, 3 do
		creep._loc = home + Vector(3000 - 400 * i, 0, 0)
		creep._hp = (1 - 0.3 * i) * creep._maxHp
		s.creepThinks(creep, 0.4, 3000)
	end
	-- It dies, and so does he, before his next think: at our fountain.
	creep._alive = false
	s.bot._loc = home
	Stub.time = Stub.time + 40
	s.skills(nil)
	T.ok(
		printedLine(
			"infest%-out .* secs=43%.0 by=host%-died .* hostHp=0%.10 moved=1200 home0=3000 home=1800 thinks=3 byUnit=%-$"
		),
		"the creep's own walk, and its HP at the last think"
	)
end)

T.test("infest: a stay that outlasts the cooldown is logged, a death on the way to the creep is not", function()
	for _, deaths in ipairs({ 0, 1 }) do
		local s = scene()
		local creep = s.creep(TEAM_NEUTRAL)
		s.skills(creep, ESCAPE)
		creep._alive = false
		GetHeroDeaths = function()
			return deaths
		end
		Stub.time = Stub.time + 100
		s.skills(nil)
		local line = printedLine("infest%-out host=neutral_kobold kind=neutral secs=100%.0 by=host%-died")
		T.eq(line ~= nil, deaths == 0, deaths .. " deaths since the order")
		line = printedLine("infest%-lost host=neutral_kobold kind=neutral escape=yes why=died")
		T.eq(line ~= nil, deaths == 1, deaths .. " deaths since the order, no stay")
		T.eq(s.bot._infestStay, nil)
	end
end)

-- Six seconds of his own thinks without an order.
local function goesOn(s)
	for _ = 1, 12 do
		Stub.time = Stub.time + 0.5
		s.skills(nil)
	end
end

T.test("infest: an escape that never got him into a creep ends in one line", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam(), 700)
	s.skills(s.creep(TEAM_NEUTRAL, 750), ESCAPE)
	-- He picks another creep, and walks 200 toward it in a second.
	Stub.time = Stub.time + 0.5
	s.skills(creep, ESCAPE)
	Stub.time = Stub.time + 1
	s.bot._loc = s.bot._loc + Vector(200, 0, 0)
	s.skills(creep, ESCAPE)
	goesOn(s)
	T.eq(s.bot._infestStay, nil)
	T.eq(printedLine("infest%-out"), nil)
	T.ok(
		printedLine(
			"infest%-lost host=creep_badguys_melee kind=enemy escape=yes why=dropped secs=1%.0 dist0=700 dist=500$"
		),
		"the log line"
	)
	T.eq(printedLine("infest%-lost host=neutral_kobold"), nil, "one escape, one end")
end)

T.test("infest: the line of an order without a stay says when the creep is gone, or the cooldown runs", function()
	local s = scene()
	local creep = s.creep(GetTeam())
	s.skills(creep)
	creep._alive = false
	goesOn(s)
	T.ok(
		printedLine(
			"infest%-lost host=creep_goodguys_melee kind=own escape=no why=host%-gone secs=0%.0 dist0=0 dist=0$"
		)
	)
	s = scene()
	s.skills(s.creep(GetTeam()))
	s.cooldown = 80
	goesOn(s)
	T.ok(printedLine("infest%-lost host=creep_goodguys_melee kind=own escape=no why=short%-stay"))
end)

-- No game has shown yet that his modifier reads while he is inside.
T.test("infest: the stay goes on while the creep thinks, also when his own think runs and no modifier shows", function()
	local s = scene()
	local home = s.Fu.GetTeamFountain()
	local creep = s.creep(GetOpposingTeam())
	creep.GetAbilityByName = function()
		return nil
	end
	s.skills(creep, ESCAPE)
	s.cooldown = 80
	for i = 1, 8 do
		local walk = s.creepThinks(creep, 0.4, 400)
		-- After four seconds the order goes out in other ways.
		if i <= 4 then
			T.eq(walk, home, i .. " s inside, chased")
		end
		s.skills(nil)
	end
	T.eq(printedLine("infest%-out"), nil, "he is still inside")
	creep._alive = false
	Stub.time = Stub.time + 0.5
	s.skills(nil)
	T.ok(
		printedLine("infest%-out host=creep_badguys_melee kind=enemy secs=8%.5 by=host%-died .* thinks=8 byUnit=%-$"),
		"the end line"
	)
	T.eq(printedLine("infest%-lost"), nil)
end)

T.test("infest: an enemy's image does not bring him out of a creep, a real hero does", function()
	local s = scene()
	s.bot._hp = 0.6 * s.bot._maxHp
	local creep = s.creep(GetOpposingTeam())
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = s.bot._loc + Vector(400, 0, 0)
	enemy.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	s.hero.MinionThink(creep)
	T.eq(#s.sent, 0, "an image")
	enemy.HasModifier = function()
		return false
	end
	Stub.time = Stub.time + 1
	s.hero.MinionThink(creep)
	T.eq(s.sent[1], "life_stealer_consume", "a hero")
end)
