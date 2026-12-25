-- bots/lib/systems/push_rules.lua / push.lua: an enemy summon on the push group is a gather target (PushRules.GatherAct
-- summon, Push.GatherSummon, Push.GatherAct; #12, live game on build 1c4f294 47:28, maintainer: "4 radiant heroes just
-- standing still close to each other being hit by warlock golem near dire outpost"). The gather read only lane creeps:
-- Bloodseeker, Puck, Primal Beast and Largo logged `gather-act act=wait why=no-target where=front attackers=1
-- toDie=99.0 ... target=-` and why=hold from t=2836 to t=2856 while the golem (1377 HP) hit Puck down to 0.30.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(act, why)
	return tostring(act) .. "/" .. tostring(why)
end

T.test("gather act with a summon: the live game's golem is hit, not waited out (build 1c4f294 47:28)", function()
	local R = rules()
	-- t=2847 Puck: the golem on him, no lane creep, four of ours on it (about 4s to kill: hp 1377).
	local s = {
		heroesNear = 0,
		creepsOnMe = 1,
		underTower = false,
		hp = 0.43,
		toDie = 14,
		noTarget = true,
		summon = true,
		summonOnMe = true,
		summonKill = 4.2,
	}
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "t=2847 Puck: hit the golem (was wait/no-target)")
	-- The same think inside the wait's 2s hold (was `act=wait why=hold`).
	s.waitAge = 1.0
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "inside the hold: hit the golem")
	-- t=2840 Bloodseeker: the golem on an ally next to him, not on him.
	s.waitAge, s.summonOnMe, s.creepsOnMe, s.noTarget, s.hp, s.toDie = nil, false, 0, false, 0.99, 1000
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "t=2840 Bloodseeker: hit the golem on Puck")
	-- A step-out spot still held from before: the summon comes first.
	s.spotHolding = true
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "a held spot: the golem first")
end)

T.test("gather act with a summon the group cannot kill soon: the bot it hits steps away", function()
	local R = rules()
	local s = {
		heroesNear = 0,
		creepsOnMe = 1,
		hp = 0.8,
		toDie = 30,
		noTarget = true,
		summon = true,
		summonOnMe = true,
		summonKill = R.GATHER_SUMMON_KILL_SECONDS + 4,
	}
	T.eq(pair(R.GatherAct(s)), "wait/summon", "a lone bot on a fresh golem: step away")
	s.summonOnMe, s.creepsOnMe, s.noTarget = false, 0, false
	T.eq(pair(R.GatherAct(s)), "nil/none", "on an ally, too slow to kill: the push's usual step")
	-- The bot dies before the group kills it: step away.
	s.summonOnMe, s.creepsOnMe, s.summonKill, s.toDie = true, 1, 5, 4
	T.eq(pair(R.GatherAct(s)), "wait/summon", "dies at 4s, kill at 5s: step away")
	-- A kill within GATHER_OWN_BASE_MIN_SECONDS still needs that many seconds of life.
	s.summonKill, s.toDie = 1, 2
	T.eq(pair(R.GatherAct(s)), "wait/summon", "dies in 2s: step away")
	s.toDie = 10
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "kill in 1s, 10s to live: hit")
end)

T.test("gather act with a summon: the keep limit, a tower, an enemy hero, a banner", function()
	local R = rules()
	local s = {
		heroesNear = 0,
		creepsOnMe = 1,
		hp = 0.8,
		toDie = 40,
		summon = true,
		summonOnMe = true,
		summonKill = (R.GATHER_SUMMON_KILL_SECONDS + R.GATHER_SUMMON_KEEP_SECONDS) / 2,
	}
	T.eq(pair(R.GatherAct(s)), "wait/summon", "between the limits, not hitting it yet: step away")
	s.summonLatched = true
	T.eq(pair(R.GatherAct(s)), "creeps/summon", "between the limits, already hitting it: keep hitting")
	s.summonKill = R.GATHER_SUMMON_KEEP_SECONDS + 1
	T.eq(pair(R.GatherAct(s)), "wait/summon", "past the keep limit: step away")
	s.summonKill, s.summonLatched, s.underTower = 2, false, true
	T.eq(pair(R.GatherAct(s)), "wait/tower", "under an enemy tower: the tower's step-out")
	s.underTower, s.heroesNear = false, 1
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "an enemy hero near: the push's hero rules")
	s.heroesNear, s.banner, s.toDie = 0, true, 40
	T.eq(pair(R.GatherAct(s)), "banner/protected", "a banner over the wave: the banner first")
	s.banner, s.summon = false, false
	s.noTarget = true
	T.eq(pair(R.GatherAct(s)), "wait/no-target", "no summon: the old no-target step-out")
end)

T.test("summon helpers: lane creep names, kill seconds, the window skip", function()
	local R = rules()
	for _, name in ipairs({
		"npc_dota_creep_badguys_melee",
		"npc_dota_creep_goodguys_ranged_upgraded",
		"npc_dota_creep_badguys_melee_upgraded_mega",
		"npc_dota_creep_badguys_flagbearer",
		"npc_dota_badguys_siege",
		"npc_dota_goodguys_siege_upgraded",
	}) do
		T.ok(R.IsLaneCreepName(name), name .. " is a lane creep")
	end
	for _, name in ipairs({ "npc_dota_warlock_golem_3", "npc_dota_lycan_wolf_2", "npc_dota_neutral_centaur_khan" }) do
		T.ok(not R.IsLaneCreepName(name), name .. " is not a lane creep")
	end
	T.ok(not R.IsLaneCreepName(nil), "no name")
	T.near(R.GatherSummonKillSeconds(1377, 330), 4.17, 0.01, "the golem at 330 dps")
	T.eq(R.GatherSummonKillSeconds(1377, 0), math.huge, "no damage: never")
	T.ok(R.GatherActWindowSkip("creeps", "front", 3536, "hit"), "a far wave in a base window: skipped")
	T.ok(not R.GatherActWindowSkip("creeps", "front", 3536, "summon"), "a summon on us: hit even far from the T4")
end)

-- The stub game: four Radiant heroes together, slot 5 away; a Warlock golem next to them, no lane creep.
local function golemGame(opts)
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	T.stub.time = 2847
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local here = bot:GetLocation()
	local team = T.stub.teams[bot:GetTeam()]
	for i, hero in ipairs(team) do
		if i == 5 or opts.alone and hero ~= bot then
			hero._loc = Vector(0, 0, 0)
		end
		hero.GetAttackDamage = function()
			return 200
		end
	end
	local golem = T.stub.newUnit({
		name = "npc_dota_warlock_golem_3",
		team = TEAM_DIRE,
		loc = Vector(here.x + 200, here.y, 0),
		hero = false,
		maxHp = opts.golemHp or 1377,
	})
	-- opts.golemOn: the team slot of the ally it hits (nil: the bot).
	local golemTarget = opts.golemOn ~= nil and team[opts.golemOn] or bot
	golem.GetAttackTarget = function()
		return golemTarget
	end
	golem.GetAttackDamage = function()
		return 120
	end
	golem.GetAttackRange = function()
		return 150
	end
	-- Armour: the engine's answer on the summon (about 0.7 of the raw hits here).
	golem.GetActualIncomingDamage = function(_, damage)
		return damage * 0.7
	end
	-- The bot's armour: the raw hits (the stub's default answers 0).
	bot.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	bot.GetNearbyCreeps = function(_, _, enemy)
		return enemy and { golem } or {}
	end
	local attacked, moved = nil, nil
	bot.Action_AttackUnit = function(_, unit)
		attacked = unit
	end
	bot.Action_MoveToLocation = function(_, location)
		moved = location
	end
	local ok, acted = pcall(Push.GatherAct, bot, "front", nil, nil)
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "gather-act act=", 1, true) then
			line = printed
		end
	end
	return {
		ok = ok,
		acted = acted,
		attacked = attacked,
		moved = moved,
		line = line,
		golem = golem,
		bot = bot,
		Push = Push,
	}
end

T.test("Push.GatherAct: 4 heroes, the golem on the bot, no lane creep -> act=creeps target=golem (stub)", function()
	local g = golemGame({})
	T.ok(g.ok, tostring(g.acted))
	T.ok(g.acted == true, "the act gave an order")
	T.ok(g.attacked == g.golem, "attacked the golem, not " .. tostring(g.attacked))
	T.ok(g.line ~= nil, "the gather-act line printed")
	local line = g.line or ""
	T.ok(string.find(line, "act=creeps why=summon", 1, true) ~= nil, "act=creeps why=summon: " .. line)
	T.ok(string.find(line, "target=warlock_golem_3", 1, true) ~= nil, "target names the golem: " .. line)
	T.ok(string.find(line, "attackers=1", 1, true) ~= nil, "the golem counts as the attacker: " .. line)
	T.ok(string.find(line, "summon=warlock_golem_3 kill=", 1, true) ~= nil, "summon and kill fields: " .. line)
	T.ok(string.find(line, "toDie=99.0", 1, true) == nil, "toDie counts the golem's hits: " .. line)
	T.ok(g.Push.GatherCreepLatched(g.bot), "the golem is kept as the target (latch)")
end)

T.test("Push.GatherAct: the golem on an ally next to the bot -> the bot hits it too (stub)", function()
	local g = golemGame({ golemOn = 2 })
	T.ok(g.ok, tostring(g.acted))
	T.ok(g.attacked == g.golem, "attacked the golem on the ally, not " .. tostring(g.attacked))
	T.ok(
		string.find(g.line or "", "act=creeps why=summon", 1, true) ~= nil,
		"act=creeps why=summon: " .. tostring(g.line)
	)
end)

T.test("Push.GatherAct: a lone bot under a big golem -> it steps away and keeps moving (stub)", function()
	local g = golemGame({ alone = true, golemHp = 3000 })
	T.ok(g.ok, tostring(g.acted))
	T.ok(g.acted == true, "the act gave an order")
	T.ok(g.attacked == nil, "no attack on the golem")
	T.ok(g.moved ~= nil, "a move order")
	local here = g.bot:GetLocation()
	T.ok(g.moved ~= nil and (g.moved - here):Length2D() > 100, "a step off the golem, not a stand in place")
	T.ok(string.find(g.line or "", "act=wait why=summon", 1, true) ~= nil, "act=wait why=summon: " .. tostring(g.line))
	T.ok(string.find(g.line or "", "target=warlock_golem_3", 1, true) ~= nil, "the wait names the golem")
end)
