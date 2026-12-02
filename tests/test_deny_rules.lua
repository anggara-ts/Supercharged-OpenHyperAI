-- bots/lib/systems/deny_rules.lua and deny_timing.lua (#71, game 102): denies timed like last hits.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset()
	return require(GetScriptDirectory() .. "/lib/systems/deny_rules")
end

T.test("deny classify: sure, early (1.5 hits) only while enemy creeps or towers hit the creep", function()
	local R = rules()
	T.eq(R.Classify(50, 60, false, true, 20), "sure", "our hit kills it when it lands")
	T.eq(R.Classify(50, 60, false, false, 0), "sure", "sure needs no early start and no attacker")
	T.eq(R.Classify(80, 60, false, true, 20), "early", "within 1.5 hits while hit: swing early")
	T.eq(R.Classify(80, 60, false, true, 0), nil, "nobody hits it: no early swing (it would hold forever)")
	T.eq(R.Classify(80, 60, false, false, 20), nil, "early off for this bot")
	T.eq(R.Classify(95, 60, false, true, 20), nil, "more than 1.5 hits")
	T.eq(R.Classify(50, 60, true, true, 20), nil, "the enemy's hits kill it first")
end)

T.test("deny result: got, cancelled (a stopped swing lost it), missed", function()
	local R = rules()
	T.eq(R.Result(true, 2), "got", "got after cancels is still got")
	T.eq(R.Result(false, 1), "cancelled")
	T.eq(R.Result(false, 0), "missed")
	T.eq(R.Result(false, nil), "missed")
end)

-- A stub bot with an allied creep (hp of 550) next to it, and optionally an enemy creep hitting that creep.
local function setup(creepHp, hitByEnemy)
	Stub.reset({ hero = "npc_dota_hero_nevermore" })
	local Deny = require(GetScriptDirectory() .. "/lib/systems/deny_timing")
	local bot = GetBot()
	local creep = Stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = bot:GetTeam(),
		hp = creepHp,
		maxHp = 550,
		loc = bot:GetLocation() + Vector(100, 0, 0),
	})
	creep.GetActualIncomingDamage = function(_, damage)
		return damage
	end
	creep.GetHealthRegen = function()
		return 0
	end
	local enemyCreep = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee",
		loc = creep:GetLocation() + Vector(100, 0, 0),
	})
	enemyCreep.GetAttackTarget = function()
		return creep
	end
	enemyCreep.GetAttackDamage = function()
		return 20
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return (enemy and hitByEnemy) and { enemyCreep } or {}
	end
	bot.GetAttackPoint = function()
		return 0.5
	end
	bot.GetAttackSpeed = function()
		return 1
	end
	local state = { orders = {}, denies = 0 }
	bot.Action_AttackUnit = function(_, target)
		state.orders[#state.orders + 1] = target == creep and "attack-creep" or "attack"
	end
	bot.Action_MoveDirectly = function()
		state.orders[#state.orders + 1] = "move"
	end
	bot.GetDenies = function()
		return state.denies
	end
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	return Deny, bot, creep, state
end

T.test("deny pick: a creep within 1.5 hits is picked early only while it is hit", function()
	local Deny, bot, creep = setup(80, true)
	Stub.time = 300
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "60 damage, 80 HP, an enemy creep on it: early deny")
	T.eq(bot._denyPick.early, true)
	Deny, bot, creep = setup(80, false)
	Stub.time = 300
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "nobody hits it: no deny yet")
	Deny, bot, creep = setup(50, false)
	Stub.time = 300
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "50 HP: a sure deny")
	T.eq(bot._denyPick.early, false)
	Deny, bot, creep = setup(300, true)
	Stub.time = 300
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "above half HP: not deniable")
end)

T.test("deny order: arms the last-hit timing and attacks; the attempt prints deny got when the creep dies", function()
	local Deny, bot, creep, state = setup(80, true)
	Stub.time = 400
	local Timing = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
	Deny.Pick(bot, { creep }, 63, 500)
	Deny.Order(bot, creep, 500)
	T.eq(state.orders[1], "attack-creep", "in range, wind-up long enough to check: attack now")
	T.ok(bot._lhTiming ~= nil and bot._lhTiming.creep == creep, "the timing owns the deny")
	T.eq(bot._lhTiming.allowEarly, true, "an early deny can be cancelled at the last look")
	-- The creep dies to our hit: the deny count goes up.
	Stub.time = Stub.time + 0.5
	Deny.Track(bot)
	creep._alive = false
	state.denies = 1
	Stub.time = Stub.time + 0.1
	Deny.Track(bot)
	Stub.time = Stub.time + 0.4
	Deny.Track(bot)
	local lines = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny got expect=", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 1, "[SHy-LH] deny got expect= ... once")
	T.eq(bot._denyAttempt, nil, "attempt closed")
	T.ok(Timing.EarlyAllowed(bot))
end)

T.test("deny order: a creep out of range is walked to, the timing attacks", function()
	local Deny, bot, creep, state = setup(50, true)
	Stub.time = 500
	creep._loc = bot:GetLocation() + Vector(900, 0, 0)
	Deny.Pick(bot, { creep }, 63, 500)
	Deny.Order(bot, creep, 500)
	T.eq(state.orders[1], "move", "walk in")
	T.eq(bot._lhTiming.phase, "walk", "the per-frame timing attacks when the hit is sure")
end)

-- Game 103: 103 of 125 `deny missed launch=-1` were walk-ins; Huskar walked in 4 times under Sniper and Dark Willow.
T.test("deny walk-in skip: late, harassed, next to an enemy hero (game 103)", function()
	local R = rules()
	T.eq(R.WalkInSkip(1.0, 1.2, false, false), "walk-late", "lands within 0.3 s of the creep's death")
	T.eq(R.WalkInSkip(1.0, 0.8, false, false), "walk-late", "lands after the death")
	T.eq(R.WalkInSkip(1.0, 1.5, false, false), nil, "lands 0.5 s before the death")
	T.eq(R.WalkInSkip(1.0, math.huge, false, false), nil, "nothing kills it")
	T.eq(R.WalkInSkip(1.0, 5, true, false), "harassed", "an enemy hero hit the bot in the last 2 s")
	T.eq(R.WalkInSkip(1.0, 5, false, true), "hero-near", "an enemy hero can reach the creep")
	T.eq(R.WalkInSkip(1.0, 1.1, true, true), "walk-late", "late is named first")
end)

local function skipLines(why)
	local lines = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny-skip why=" .. why, 1, true) then
			lines = lines + 1
		end
	end
	return lines
end

T.test("deny pick: no walk-in while an enemy hero hits the bot", function()
	local Deny, bot, creep = setup(50, true)
	Stub.time = 500
	creep._loc = bot:GetLocation() + Vector(900, 0, 0)
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "harassed: no walk-in")
	T.eq(skipLines("harassed"), 1, "[SHy-LH] deny-skip why=harassed")
	Deny.Pick(bot, { creep }, 63, 500)
	T.eq(skipLines("harassed"), 1, "the line is throttled")
	creep._loc = bot:GetLocation() + Vector(100, 0, 0)
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "in range: the deny is still taken")
end)

T.test("deny pick: no walk-in to a creep an enemy hero takes first (game 104)", function()
	local Deny, bot, creep = setup(50, true)
	Stub.time = 500
	-- Our hit lands in about 1.8 s: 0.5 s wind-up, (600 - 150 - 50) / 300 s walk (Fu.GetAttackProDelayTime, melee).
	creep._loc = bot:GetLocation() + Vector(600, 0, 0)
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(200, 0, 0)
	enemy.GetAttackDamage = function()
		return 60
	end
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "enemy hero 200 from the creep: in range in 0.17 s, 60 kills it")
	T.eq(skipLines("hero-near"), 1, "[SHy-LH] deny-skip why=hero-near")
	-- Game 104: the old range + 150 skip also fired for heroes that could not get there before our hit.
	enemy._loc = creep:GetLocation() + Vector(0, 900, 0)
	Stub.time = Stub.time + 4
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "900 away: 2.5 s to range, our hit lands first: walk in")
	enemy.GetAttackTarget = function()
		return creep
	end
	Stub.time = Stub.time + 4
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "the same hero already attacking the creep: no walk-in")
	T.eq(skipLines("hero-near"), 2, "[SHy-LH] deny-skip why=hero-near again")
end)

T.test("deny hero first: attacking the creep, or a killing hit that lands before ours (game 104)", function()
	local R = rules()
	local function hero(distance, windup, extra)
		local h = { distance = distance, range = 150, speed = 300, windup = windup }
		for k, v in pairs(extra or {}) do
			h[k] = v
		end
		return h
	end
	T.eq(R.HeroFirst(hero(1000, 0.3, { attacking = true }), 0.5), true, "attacking it already")
	T.eq(R.HeroFirst(hero(200, 0.3), 1.0), true, "50 to walk and a 0.3 s wind-up: 0.47 s")
	T.eq(R.HeroFirst(hero(900, 0.3), 1.0), false, "750 to walk: 2.8 s, our 1 s hit first")
	T.eq(R.HeroFirst(hero(100, 0.4), 0.4), false, "in range, its wind-up 0.4 s is not under our 0.4 s")
	local first, eta = R.HeroFirst(hero(450, 0.2), 2)
	T.eq(first, true)
	T.near(eta, 1.2, 1e-9, "300 / 300 + 0.2")
	first, eta = R.HeroFirst(hero(100, 0.3, { range = 600, flight = 0.1 }), 1.0)
	T.eq(first, true)
	T.near(eta, 0.4, 1e-9, "a ranged hit: wind-up + flight")
	T.eq(
		R.HeroFirst(hero(200, 0.3, { hit = 50, hp = 90, dps = 20 }), 1.0),
		false,
		"80 HP left at 0.47 s: 50 does not kill"
	)
	T.eq(R.HeroFirst(hero(200, 0.3, { hit = 50, hp = 55, dps = 20 }), 1.0), true, "45 HP left at 0.47 s: it kills")
	T.eq(R.HeroFirst(hero(nil, 0.3), 1.0), false, "no distance")
	T.ok(not R.CancelCapped(2), "2 cancels")
	T.ok(R.CancelCapped(3), "3 cancels: a sure deny only")
	T.ok(not R.CancelCapped(nil))
end)

T.test("deny pick: a creep skipped under harass stays skipped until it dies (game 104 t=74 Zeus)", function()
	local Deny, bot, creep, state = setup(50, true)
	Stub.time = 600
	creep._loc = bot:GetLocation() + Vector(900, 0, 0)
	local harassed = true
	bot.WasRecentlyDamagedByAnyHero = function()
		return harassed
	end
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "harassed: no walk-in")
	harassed = false
	Stub.time = Stub.time + 0.5
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "0.5 s later, no longer hit: still no walk-in")
	T.eq(Deny.Order(bot, creep, 500), false, "an order for it walks nowhere")
	T.eq(#state.orders, 0, "no move order")
	creep._loc = bot:GetLocation() + Vector(100, 0, 0)
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "in range: the deny is taken")
	T.eq(Deny.Order(bot, creep, 500), true)
	local other = Stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = bot:GetTeam(),
		hp = 50,
		maxHp = 550,
		loc = bot:GetLocation() + Vector(900, 0, 0),
	})
	creep._alive = false
	T.eq(Deny.Remembered(bot, other), nil, "another creep is not given up")
	T.eq(#bot._denyGivenUp, 0, "the dead creep's entry is dropped")
end)

T.test("deny pick: after 3 stopped swings only a sure deny (game 104 t=275 Sniper cancels=4)", function()
	local Deny, bot, creep = setup(80, true)
	Stub.time = 700
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "early deny")
	Deny.Order(bot, creep, 500)
	bot._lhTiming.cancels = 3
	Stub.time = Stub.time + 0.1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "3 cancels: no early deny")
	T.eq(skipLines("cancels"), 1, "[SHy-LH] deny-skip why=cancels")
	T.eq(Deny.Remembered(bot, creep), "cancels")
	creep._hp = 50
	Stub.time = Stub.time + 0.1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "a sure deny is still taken")
	T.eq(bot._denyPick.allowEarly, false, "and never cancelled")
end)
