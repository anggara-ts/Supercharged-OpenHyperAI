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

T.test("deny pick: no walk-in to a creep an enemy hero can reach", function()
	local Deny, bot, creep = setup(50, true)
	Stub.time = 500
	creep._loc = bot:GetLocation() + Vector(900, 0, 0)
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(200, 0, 0)
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "enemy hero 200 from the creep (range 150 + 150)")
	T.eq(skipLines("hero-near"), 1, "[SHy-LH] deny-skip why=hero-near")
	enemy._loc = creep:GetLocation() + Vector(600, 0, 0)
	Stub.time = Stub.time + 1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "the enemy hero out of reach: walk in")
end)
