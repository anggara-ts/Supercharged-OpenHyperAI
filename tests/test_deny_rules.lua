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
	T.eq(bot._lhTiming.heroHits, nil, "a walk-in keeps the old prediction: no enemy-hero hits (game 106 fix)")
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
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "the same hero attacking the creep, its 60 kills 50 HP: no walk-in")
	-- Game 105 fix: its hit is now in the creep's death estimate, so the walk is late before the hero test is read.
	T.eq(skipLines("walk-late"), 1, "[SHy-LH] deny-skip why=walk-late")
end)

-- Game 105: 72 of the 100 hero-near skips were a hero attacking the creep, also when its hit would not kill it.
T.test(
	"deny pick: a hero attacking the creep with a hit that does not kill leaves the walk-in open (game 105)",
	function()
		local Deny, bot, creep = setup(80, true)
		Stub.time = 500
		-- Our hit lands in about 1.8 s (walk and wind-up); 80 HP, our 60: an early deny while the enemy creep hits it.
		creep._loc = bot:GetLocation() + Vector(600, 0, 0)
		local enemy = Stub.teams[GetOpposingTeam()][1]
		enemy._loc = creep:GetLocation() + Vector(100, 0, 0)
		enemy.GetAttackTarget = function()
			return creep
		end
		enemy.GetAttackDamage = function()
			return 30
		end
		-- It released a hit 0.2 s ago: its next lands at 1.5 s, then every 1.7 s.
		enemy.GetLastAttackTime = function()
			return GameTime() - 0.2
		end
		T.eq(
			Deny.Pick(bot, { creep }, 63, 500),
			creep,
			"80 - 30 - the creep's 20 per 1.7 s by 1.83 s: 28 HP left, walk in"
		)
		T.eq(skipLines("hero-near"), 0, "no hero-near skip")
		enemy.GetAttackDamage = function()
			return 70
		end
		Stub.time = Stub.time + 4
		T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "its 70 at 1.5 s kills it before our hit: no walk-in")
	end
)

T.test("deny walk-in under way: goes on past a hero-near read, dropped under harass (game 105)", function()
	local Deny, bot, creep, state = setup(50, true)
	Stub.time = 800
	creep._loc = bot:GetLocation() + Vector(600, 0, 0)
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(0, 1500, 0)
	enemy.GetAttackDamage = function()
		return 60
	end
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "no hero near: walk in")
	Deny.Order(bot, creep, 500)
	T.eq(state.orders[1], "move", "walking")
	T.ok(Deny.WalkUnderWay(bot, creep), "the walk-in is under way")
	-- The hero comes within 200 of the creep: the open test would skip it, the walk under way goes on.
	enemy._loc = creep:GetLocation() + Vector(200, 0, 0)
	Stub.time = Stub.time + 0.1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "a walk under way is not judged by hero-near again")
	T.eq(skipLines("hero-near"), 0)
	-- An enemy hero hits the bot: the walk is given up and its attempt ends as dropped.
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	Stub.time = Stub.time + 0.1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "harassed: the walk stops")
	T.eq(bot._denyAttempt.dropped, "harassed")
	T.eq(bot._lhTiming, nil, "the per-frame timing no longer walks to it")
	Deny.Track(bot)
	creep._alive = false
	Stub.time = Stub.time + 0.1
	Deny.Track(bot)
	Stub.time = Stub.time + 0.4
	Deny.Track(bot)
	local dropped = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny dropped expect=", 1, true) and string.find(line, "drop=harassed", 1, true) then
			dropped = dropped + 1
		end
	end
	T.eq(dropped, 1, "[SHy-LH] deny dropped ... drop=harassed, not missed")
end)

T.test("deny result line: killer= the hitter that would kill the creep at the last look (game 105)", function()
	local Deny, bot, creep = setup(50, true)
	Stub.time = 900
	Deny.Pick(bot, { creep }, 63, 500)
	Deny.Order(bot, creep, 500)
	-- Our own attack order is on the creep (a sure deny: our 60 would kill it now): a miss must not read killer=self.
	bot.GetAttackTarget = function()
		return creep
	end
	Stub.time = Stub.time + 0.2
	Deny.Track(bot)
	creep._alive = false
	Stub.time = Stub.time + 0.1
	Deny.Track(bot)
	Stub.time = Stub.time + 0.4
	Deny.Track(bot)
	local found = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny missed expect=", 1, true) and string.find(line, "killer=creep", 1, true) then
			found = found + 1
		end
	end
	T.eq(found, 1, "[SHy-LH] deny missed ... killer=creep (the enemy creep was hitting it)")
end)

T.test("deny rules: death from discrete hits, the walk-in's own landing, the walk under way (game 105)", function()
	local R = rules()
	local creep20 = { hit = 20, first = 0, interval = 1, kind = "creep" }
	local death, kind = R.DeathTime(50, { creep20 })
	T.near(death, 2, 1e-9, "20 at 0, 1 and 2 s")
	T.eq(kind, "creep")
	death, kind = R.DeathTime(50, {
		{ hit = 20, first = 0, interval = 1, kind = "creep" },
		{ hit = 40, first = 0.5, interval = 1.7, kind = "hero" },
	})
	T.near(death, 0.5, 1e-9, "20 then the hero's 40")
	T.eq(kind, "hero")
	death, kind =
		R.DeathTime(50, { { hit = 30, first = 0.2, kind = "tower" }, { hit = 30, first = 0.4, kind = "creep" } })
	T.near(death, 0.4, 1e-9, "two hits in flight")
	T.eq(kind, "creep")
	T.eq(R.DeathTime(50, { { hit = 30, first = 0.2, kind = "creep" } }), math.huge, "one hit in flight does not kill")
	T.eq(R.DeathTime(50, {}), math.huge, "nobody hits it")
	T.eq(R.DeathTime(0, {}), 0, "already dead")
	T.eq(R.DeathTime(500, { creep20 }), math.huge, "past the horizon")
	T.near(R.WalkExpect(0.4, 300, 300, 0.3, 0.5), 1.8, 1e-9, "Sniper: 1 s walk + 0.3 + 0.5 over a 0.4 delay")
	T.near(R.WalkExpect(2.5, 300, 300, 0.3, 0), 2.5, 1e-9, "the longer delay stays")
	T.eq(R.WalkOnSkip(1.0, 1.1, false), nil, "under way: lands before the death, no margin")
	T.eq(R.WalkOnSkip(1.2, 1.1, false), "walk-late", "under way: the creep now dies first")
	T.eq(R.WalkOnSkip(1.0, 5, true), "harassed")
	T.eq(R.Result(false, 0, true), "dropped")
	T.eq(R.Result(true, 0, true), "got", "got wins over dropped")
	T.eq(R.Result(false, 2, false), "cancelled")
end)

T.test("deny hero first: an attacking hero counts only with hits that kill by our landing (game 105)", function()
	local R = rules()
	local function attacker(extra)
		local h = { attacking = true, distance = 100, range = 150, speed = 300, windup = 0.3 }
		for k, v in pairs(extra) do
			h[k] = v
		end
		return h
	end
	T.eq(R.HeroFirst(attacker({ hit = 30, hp = 80, dps = 10 }), 1.0), false, "80 - 30 - 10: 40 left")
	T.eq(R.HeroFirst(attacker({ hit = 30, hp = 50, dps = 25 }), 1.0), true, "50 - 30 - 25 <= 0")
	T.eq(
		R.HeroFirst(attacker({ hit = 30, hp = 80, dps = 0, first = 0.2, interval = 1 }), 2.5),
		true,
		"three hits by 2.5 s (0.2, 1.2, 2.2): 90"
	)
	T.eq(
		R.HeroFirst(attacker({ hit = 30, hp = 80, dps = 0, first = 1.5, interval = 1.7 }), 1.0),
		false,
		"its next hit lands after ours"
	)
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

-- Game 106: in-range denies got fell from 52 to 38; 21 of the 52 in-range misses were killed by an enemy hero (Keeper
-- of the Light mid: 10 of his 15). The in-range pick now reads the enemy heroes' hits too.
T.test("deny rules: an enemy hero's killing hit on an in-range deny, skip or beat (game 106)", function()
	local R = rules()
	local death, kind, hpBefore = R.DeathTime(80, {
		{ hit = 20, first = 0, interval = 1.7, kind = "creep" },
		{ hit = 70, first = 0.4, interval = 1.7, kind = "hero" },
	})
	T.near(death, 0.4, 1e-9, "the creep's 20, then the hero's 70")
	T.eq(kind, "hero")
	T.eq(hpBefore, 60, "60 HP left before the hero's hit")
	T.eq(select(3, R.DeathTime(50, {})), nil, "nothing kills it: no HP before")
	T.eq(R.InRangeHero(0.5, 0.4, "hero", 60, 60), "hero-first", "its hit lands before ours")
	T.eq(R.InRangeHero(0.5, 0.5, "hero", 40, 60), "hero-first", "both land together: not ours")
	T.eq(R.InRangeHero(0.5, 0.7, "hero", 40, 60), "hero-first", "within BEAT_MARGIN (0.25): thin race skipped")
	T.eq(R.InRangeHero(0.5, 0.6, "hero", 40, 60), "hero-first", "0.10 gap still inside the 0.25 margin")
	T.eq(R.InRangeHero(0.5, 1.5, "hero", 50, 60), "beat", "ours can land first, and 50 HP before its hit")
	T.eq(R.InRangeHero(0.5, 1.5, "hero", 70, 60), "hero-first", "70 HP until its hit: ours never kills first")
	T.eq(R.InRangeHero(0.5, 1.5, "hero", 70, 60, true), "beat", "a sure read is kept unless its hit lands first")
	T.eq(R.InRangeHero(0.5, 0.4, "hero", 70, 60, true), "hero-first", "sure, but its hit lands first")
	T.eq(R.InRangeHero(0.5, 0.4, "creep", 10, 60), nil, "a creep kills it: as before")
	T.eq(R.InRangeHero(0.5, math.huge, nil, nil, 60), nil, "nothing kills it")
	T.eq(R.HeroCloseRelease(46, 45, 46), true, "1 HP short after hero chip: release (game 108 huskar)")
	T.eq(R.HeroCloseRelease(61, 53, 52), true, "8 HP short: at the floor")
	T.eq(R.HeroCloseRelease(70, 53, 52), false, "too far above our hit: still cancel")
	T.eq(R.HeroCloseRelease(46, 45, 0), false, "no hero damage counted: no close release")
	T.eq(R.HeroCloseRelease(40, 45, 46), false, "already kills: WindupDecision releases as kills")
	-- Game 109: beat commits without chip this frame.
	T.eq(R.HeroCloseRelease(59, 42, 0, true), true, "beat race: 17 HP short within HERO_CLOSE_BEAT")
	T.eq(R.HeroCloseRelease(80, 42, 0, true), false, "beat race: too far above our hit")
	-- Live game 173: a hero merely near the creep no longer releases a swing that survives (the "near" case is gone).
	T.eq(R.HeroCloseRelease(59, 42, 0, false, true), false, "hero near creep, no chip, no beat: cancel")
	T.eq(R.HERO_CLOSE_NEAR, nil, "no near constant left")
end)

-- An enemy hero in range of the creep (100 away) attacking it: 0.4 s wind-up, 1.7 s per attack (stub).
local function attackingHero(creep, damage)
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(100, 0, 0)
	enemy.GetAttackTarget = function()
		return creep
	end
	enemy.GetAttackDamage = function()
		return damage
	end
	enemy.GetAttackPoint = function()
		return 0.4
	end
	enemy.GetAttackSpeed = function()
		return 1
	end
	return enemy
end

T.test("deny next hero hit: wind-up seen, a full wind-up, the cooldown, the walk (game 106)", function()
	local Deny, _, creep = setup(80, false)
	Stub.time = 1000
	local enemy = attackingHero(creep, 50)
	local now = GameTime()
	local first, hit, interval = Deny.HeroNextHit(creep, enemy, now)
	T.near(first, 0.4, 1e-9, "not seen winding up, long since its last attack: a full 0.4 s wind-up")
	T.eq(hit, 50)
	T.near(interval, 1.7, 1e-9)
	enemy.GetLastAttackTime = function()
		return now - 0.2
	end
	T.near(Deny.HeroNextHit(creep, enemy, now), 1.5, 1e-9, "released 0.2 s ago: its next at 1.7 - 0.2")
	enemy.GetLastAttackTime = function()
		return now - 1.65
	end
	enemy.GetAnimActivity = function()
		return 1503
	end
	enemy.GetAnimCycle = function()
		return 0.1
	end
	T.near(Deny.HeroNextHit(creep, enemy, now), 0.3, 1e-9, "winding up at cycle 0.1 of 0.4: 0.3 s left")
	enemy.GetAnimActivity = function()
		return 0
	end
	enemy.GetLastAttackTime = function()
		return now - 10
	end
	enemy._loc = creep:GetLocation() + Vector(400, 0, 0)
	T.near(
		Deny.HeroNextHit(creep, enemy, now),
		(400 - 150 - 24) / 300 + 0.4,
		1e-9,
		"out of range: its walk, then the wind-up"
	)
end)

-- Game 109: only GetAttackTarget==creep was counted; heroes winding up in range with a lagging target read took the
-- creep after our cancel (hero=- / hero-hit=0).
T.test("deny hero threatens: attack target or in-range attack anim (game 109)", function()
	local Deny, _, creep = setup(80, false)
	Stub.time = 1050
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(100, 0, 0)
	enemy.GetAttackTarget = function()
		return nil
	end
	enemy.GetAnimActivity = function()
		return 0
	end
	T.eq(Deny.HeroThreatensCreep(enemy, creep), false, "idle in range: not a threat")
	enemy.GetAnimActivity = function()
		return 1503
	end
	T.eq(Deny.HeroThreatensCreep(enemy, creep), true, "in-range attack anim: threatens")
	enemy.GetAnimActivity = function()
		return 0
	end
	enemy.GetAttackTarget = function()
		return creep
	end
	T.eq(Deny.HeroThreatensCreep(enemy, creep), true, "attacking the creep: threatens")
	enemy._loc = creep:GetLocation() + Vector(800, 0, 0)
	enemy.GetAttackTarget = function()
		return nil
	end
	enemy.GetAnimActivity = function()
		return 1503
	end
	T.eq(Deny.HeroThreatensCreep(enemy, creep), false, "attack anim out of range: not a threat")
	T.eq(Deny.EnemyHeroNearCreep(GetBot(), creep), false, "out of range: not near")
	enemy._loc = creep:GetLocation() + Vector(100, 0, 0)
	T.eq(Deny.EnemyHeroNearCreep(GetBot(), creep), true, "in range: near")
end)

T.test("deny pick in range: winding-up hero without attack target still skips (game 109)", function()
	local Deny, bot, creep = setup(80, true)
	Stub.time = 1060
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = creep:GetLocation() + Vector(100, 0, 0)
	enemy.GetAttackTarget = function()
		return nil
	end
	enemy.GetAttackDamage = function()
		return 70
	end
	enemy.GetAttackPoint = function()
		return 0.4
	end
	enemy.GetAttackSpeed = function()
		return 1
	end
	enemy.GetAnimActivity = function()
		return 1503
	end
	enemy.GetAnimCycle = function()
		return 0.1
	end
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "in-range anim hero kills first: no deny")
	T.eq(skipLines("hero-first"), 1, "[SHy-LH] deny-skip why=hero-first")
	-- Game 188 (#71): the anim read still skips the deny (above) but no longer lowers the HP forecast.
	T.eq(Deny.HeroHitsBefore(bot, creep, 0.5), 0, "HeroHitsBefore: no attack target on the creep, no hit counted")
	enemy.GetAttackTarget = function()
		return creep
	end
	T.eq(Deny.HeroHitsBefore(bot, creep, 0.5), 70, "targeting the creep: its hit counts")
end)

T.test("deny pick in range: an enemy hero's hit that lands first skips the creep (game 106)", function()
	local Deny, bot, creep = setup(80, true)
	Stub.time = 1100
	-- Our hit lands in 0.5 s (wind-up); the enemy creep's 20 at 0, the hero's 70 at 0.4 kill it first.
	attackingHero(creep, 70)
	T.eq(Deny.Pick(bot, { creep }, 63, 500), nil, "the hero takes it before our hit: no deny")
	T.eq(skipLines("hero-first"), 1, "[SHy-LH] deny-skip why=hero-first")
	-- Our swing already winding up on it is left to the per-frame timing.
	bot._lhTiming = { creep = creep, phase = "windup" }
	Stub.time = Stub.time + 0.1
	T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "a swing under way is not dropped")
end)

T.test(
	"deny pick in range: a creep only an enemy hero hits is denied early before its killing hit (game 106)",
	function()
		local Deny, bot, creep, state = setup(80, false)
		Stub.time = 1200
		-- No creep or tower on it (no early swing before); the hero's 30 at 1.5, 3.2 and 4.9 s kill it, 20 HP before
		-- the last: our 60 can land first.
		local enemy = attackingHero(creep, 30)
		enemy.GetLastAttackTime = function()
			return GameTime() - 0.2
		end
		T.eq(Deny.Pick(bot, { creep }, 63, 500), creep, "beat the hero: early deny")
		T.eq(bot._denyPick.early, true)
		T.eq(bot._denyPick.heroBeat, true)
		local beat = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "deny-hero-beat class=early", 1, true) then
				beat = beat + 1
			end
		end
		T.eq(beat, 1, "[SHy-LH] deny-hero-beat class=early")
		-- The per-frame prediction counts the hero's hits not released yet that land before ours.
		Deny.Order(bot, creep, 500)
		T.eq(state.orders[1], "attack-creep")
		T.eq(bot._lhTiming.heroHits, Deny.HeroHitsBefore, "armed with the hero hits")
		T.eq(Deny.HeroHitsBefore(bot, creep, 0.5), 0, "its next lands at 1.5 s, after ours")
		T.eq(Deny.HeroHitsBefore(bot, creep, 2.0), 30, "one hit by 2 s")
		T.eq(Deny.HeroHitsBefore(bot, creep, 3.5), 60, "two hits by 3.5 s")
	end
)

T.test("deny attempt: a beat pick after the first order still prints hero=beat (game 107)", function()
	local Deny, bot, creep, state = setup(80, true)
	Stub.time = 1300
	Deny.Pick(bot, { creep }, 63, 500)
	T.eq(bot._denyPick.heroBeat, false, "first pick: no enemy hero on it")
	Deny.Order(bot, creep, 500)
	T.eq(bot._denyAttempt.heroBeat, false)
	-- A later think picks the same creep as a beat of an enemy hero's hit: the open attempt takes the mark.
	bot._denyPick.heroBeat = true
	Stub.time = Stub.time + 0.1
	Deny.Order(bot, creep, 500)
	T.eq(bot._denyAttempt.heroBeat, true, "the attempt is marked beat")
	bot._denyPick.heroBeat = false
	Deny.Order(bot, creep, 500)
	T.eq(bot._denyAttempt.heroBeat, true, "a later plain pick does not clear it")
	Deny.Track(bot)
	creep._alive = false
	state.denies = 1
	Stub.time = Stub.time + 0.1
	Deny.Track(bot)
	Stub.time = Stub.time + 0.4
	Deny.Track(bot)
	local found = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny got expect=", 1, true) and string.find(line, "hero=beat", 1, true) then
			found = found + 1
		end
	end
	T.eq(found, 1, "[SHy-LH] deny got ... hero=beat")
end)

T.test("attack delay: a ranged hero's walk into range counts for Sniper too (#71, live game 170)", function()
	local src = T.read("bots/lib/general_utils/combat.lua")
	local from = src:find("function Fu.GetAttackProDelayTime", 1, true)
	local body = src:sub(from, src:find("function Fu.GetCreepAttackActivityWillRealDamage", from, true))
	T.ok(body:find("npc_dota_hero_sniper", 1, true) == nil, "no Sniper exception in the walk term")
	T.ok(body:find("(distance - attackRange - projectileOffset / 1.2) / moveSpeed", 1, true) ~= nil, "walk term kept")
end)

T.test("walk bias: the mean of the last 8 walk-in errors, clamped to 0..0.6 (#71, live game 181)", function()
	local R = rules()
	T.eq(R.WalkBias(nil), 0, "no samples")
	local samples = nil
	-- Game 181, Wraith King's walk-in misses: took - expect.
	for _, sample in ipairs({ 0.68, -0.83, 0.76, 0.41, -0.05, 0.04, -0.26, 1.55 }) do
		samples = R.WalkBiasAdd(samples, sample)
	end
	T.near(R.WalkBias(samples), 0.2875, 1e-6, "mean of 8")
	samples = R.WalkBiasAdd(samples, 2.0)
	T.eq(#samples, 8, "keeps the last 8")
	T.near(samples[1], -0.83, 1e-6, "oldest dropped")
	T.eq(R.WalkBias({ 1.5, 1.2 }), R.WALK_BIAS_MAX, "clamped high")
	T.eq(R.WalkBias({ -0.5, -0.2 }), 0, "clamped low")
	T.eq(#R.WalkBiasAdd({}, 0 / 0), 0, "NaN ignored")
end)

T.test("walk lost: a walk-in on its way that lands after the creep's death is dropped (#71, live game 181)", function()
	local R = rules()
	-- 300 units at 300 speed + 0.3 bias + 0.43 wind-up = 1.73 s, the creep dies in 1.2 s: lost.
	T.eq(R.WalkLost(300, 300, 0.3, 0.43, 1.2), true, "too late")
	T.eq(R.WalkLost(300, 300, 0.3, 0.43, 2.0), false, "in time")
	T.eq(R.WalkLost(0, 300, 0.3, 0.43, 0.1), false, "in range: no walk")
	T.eq(R.WalkLost(300, 300, 0.3, 0.43, math.huge), false, "nothing hits it")
end)

T.test("walk bias: the delay's walk terms add the bot's bias, melee and ranged (#71, live game 181)", function()
	local src = T.read("bots/lib/general_utils/combat.lua")
	local from = src:find("function Fu.GetAttackProDelayTime", 1, true)
	local body = src:sub(from, src:find("function Fu.GetCreepAttackActivityWillRealDamage", from, true))
	local _, count = body:gsub("bot%._lhWalkBias", "")
	T.eq(count, 2, "both walk terms")
end)

T.test("walk bias samples: the walk to reach only, holds and stops left out (#71, game 183)", function()
	local R = rules()
	-- Game 183 clean walk-ins read +0.1 to +0.4 s late.
	T.near(R.WalkSample(1.25, 1.0), 0.25, 1e-6, "a walk 0.25 s slower than the straight line")
	T.near(R.WalkSample(0.9, 1.0), -0.1, 1e-6, "a little early")
	T.eq(R.WalkSample(0.25, 0.1), nil, "too short a walk to measure")
	T.eq(R.WalkSample(3.0, 1.0), nil, "stopped on the way (a hold or another order)")
	T.eq(R.WalkSample(0.4, 1.0), nil, "moved by another order")
	T.eq(R.WalkSample(nil, 1.0), nil, "no clock")
	-- Melee 150 range, hero 24, creep 16: arrived within 200.
	T.eq(R.WalkReach(150, 24, 16), 200, "reach: range, both bodies, slack")
end)

T.test("walk bias: fed by the walk's arrival, not by the creep's death (#71, game 183)", function()
	local laning = T.read("bots/mode_laning_generic.lua")
	local deny = T.read("bots/lib/systems/deny_timing.lua")
	T.ok(laning:find("LastHitTiming.NoteWalk,", 1, true) == nil, "no outcome sample from last hits")
	T.ok(deny:find("LastHitTiming.NoteWalk,", 1, true) == nil, "no outcome sample from denies")
	local timing = T.read("bots/lib/systems/last_hit_timing.lua")
	T.ok(timing:find("DenyRules.WalkSample(", 1, true) ~= nil, "arrival sample")
end)

T.test("deny rules: the shared contest rule (#71, games 186-188; the deny pick no longer applies it)", function()
	local R = rules()
	-- Game 186: early starts on creeps at 100-140 HP, our hit 58-66, MudBot's Sniper in range: lost (killer=hero).
	T.eq(R.EarlyContested(128, 58, { -200 }), true, "128 HP, a ranged hero in range")
	T.eq(R.EarlyContested(128, 58, { 140 }), false, "game 188: a hero 140 outside his range is not a contest")
	T.eq(R.EarlyContested(128, 58, { 400 }), false, "the hero too far")
	T.eq(R.EarlyContested(70, 58, { -200 }), false, "70 HP is within 1.3 of our hit: the early swing stays")
	T.eq(R.EarlyContested(128, 58, {}), false, "no ranged enemy hero")
	T.eq(R.EarlyContested(128, 58, nil), false, "no list")
end)

T.test("deny rules: a melee core's walk-in waits while an ally trades with 2+ heroes (#71, game 189 0:40)", function()
	local R = rules()
	-- Game 189 t=41: Wraith King (range 150, pos 1) walked to a deny while Crystal Maiden traded Mars and Lion.
	T.eq(R.AllyTradeSkip(150, 1, true, 2), true, "WK, a walk, 2 enemy heroes at the trading ally")
	T.eq(R.AllyTradeSkip(150, 1, false, 2), false, "in range: the deny stays")
	T.eq(R.AllyTradeSkip(550, 2, true, 2), false, "a ranged core (Sniper) is not held")
	T.eq(R.AllyTradeSkip(150, 4, true, 2), false, "a support is not held")
	T.eq(R.AllyTradeSkip(150, 1, true, 1), false, "one enemy hero is no trade to hold for")
	T.eq(R.AllyTradeSkip(150, 1, true, 0), false, "no ally trading")
	T.eq(R.AllyTrading(true, false, false), true, "the ally attacks a hero")
	T.eq(R.AllyTrading(false, true, false), true, "a hero hit the ally in the last 2 s")
	T.eq(R.AllyTrading(false, false, true), true, "an enemy hero targets the ally")
	T.eq(R.AllyTrading(false, false, false), false, "no trade")
end)

T.test("deny rules: the ally-trade skip is wired at the pick and the kept sure deny (#71, game 189; source)", function()
	local deny = T.read("bots/lib/systems/deny_timing.lua")
	T.ok(deny:find('lane_ally_trade").Skip(bot, creep, "pick")', 1, true) ~= nil, "pick")
	local timing = T.read("bots/lib/systems/last_hit_timing.lua")
	T.ok(timing:find('lane_ally_trade").Skip(bot, st.creep, "keep")', 1, true) ~= nil, "kept sure deny")
	local trade = T.read("bots/lib/systems/lane_ally_trade.lua")
	T.ok(trade:find("deny-skip why=ally-trade", 1, true) ~= nil, "log line")
end)
