-- bots/lib/systems/lane_harass_rules.lua: when a ranged laner may hit an enemy hero and step back with fresh enemy
-- creeps near (#71), and when the wave-won engage starts and stops (#71, game 103). ResetBlock arguments: attack range,
-- HP ratio, fresh creeps, creeps hitting us, target safe (not by the enemy T1), reset cooldown over.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
end

T.test("harass reset: every ranged hero, not only range 400+", function()
	local R = rules()
	-- Game 059, Zeus t=113 / t=139 / t=336: range 365, HP 94% / 88% / 73%, one fresh creep, none hitting.
	T.eq(R.ResetBlock(365, 0.94, 1, 0, true, true), nil, "Zeus t=113")
	T.eq(R.ResetBlock(365, 0.73, 3, 0, true, true), "fresh", "Zeus t=336 had 3 fresh creeps")
	-- Weaver t=82 (range 425, 96%, 2 fresh) reset in game 059; still does.
	T.eq(R.ResetBlock(425, 0.96, 2, 0, true, true), nil, "Weaver t=82")
	-- Luna 330 is ranged; Templar Assassin's 250 is not counted as ranged here.
	T.eq(R.ResetBlock(330, 0.9, 1, 0, true, true), nil, "Luna")
	T.eq(R.ResetBlock(250, 0.9, 1, 0, true, true), "melee", "range 250")
end)

T.test("harass reset: the gates that still stop it", function()
	local R = rules()
	T.eq(R.ResetBlock(150, 1.0, 1, 0, true, true), "melee", "melee")
	T.eq(R.ResetBlock(600, 0.6, 1, 0, true, true), "hp", "60% HP is not over 60%")
	T.eq(R.ResetBlock(600, 0.9, 3, 0, true, true), "fresh", "three fresh creeps")
	T.eq(R.ResetBlock(600, 0.9, 1, 1, true, true), "hitting", "a creep already on us")
	T.eq(R.ResetBlock(600, 0.9, 1, 0, false, true), "tower", "target by the enemy T1")
	T.eq(R.ResetBlock(600, 0.9, 1, 0, true, false), "cooldown", "a reset less than 6s ago")
end)

-- Wave-won engage (#71, maintainer game 103): our wave killed theirs next to an enemy laner, so the bot walks in.
local function engageState(over)
	local s = {
		time = 200,
		allyCreeps = 3,
		enemyCreeps = 1,
		hp = 0.8,
		enemies = 1,
		allies = 1,
		safeTarget = true,
		underOurTower = false,
		walk = 0,
		timedHit = false,
		cooldownReady = true,
	}
	for key, value in pairs(over or {}) do
		s[key] = value
	end
	return s
end

T.test("wave-won engage: starts when our wave has won by the hero", function()
	local R = rules()
	T.eq(R.EngageBlock(engageState()), nil, "3 of our creeps by him, 1 enemy creep, 80% HP, 1v1")
	T.eq(R.EngageBlock(engageState({ enemyCreeps = 0, walk = 500 })), nil, "no enemy creep, 500 past our range")
	T.eq(R.EngageBlock(engageState({ hp = 0.6 })), nil, "60% HP is enough")
	T.eq(R.EngageBlock(engageState({ enemies = 2, allies = 2 })), nil, "2v2")
	T.eq(R.WaveWonBlock(30, 3, 1), nil, "from 0:30")
end)

T.test("wave-won engage: the gates that stop the start", function()
	local R = rules()
	T.eq(R.EngageBlock(engageState({ time = 29 })), "early", "not in the first 0:30")
	T.eq(R.EngageBlock(engageState({ allyCreeps = 2 })), "creeps", "2 of our creeps is not a won wave")
	T.eq(R.EngageBlock(engageState({ enemyCreeps = 2 })), "enemy-creeps", "2 enemy creeps still by us")
	T.eq(R.EngageBlock(engageState({ hp = 0.59 })), "hp", "under 60% HP")
	T.eq(R.EngageBlock(engageState({ enemies = 2, allies = 1 })), "outnumbered", "1v2")
	T.eq(R.EngageBlock(engageState({ safeTarget = false })), "tower", "by the enemy T1 or a deep tower")
	T.eq(R.EngageBlock(engageState({ underOurTower = true })), "own-tower", "the tower punish owns that hero")
	T.eq(R.EngageBlock(engageState({ walk = 501 })), "far", "more than 500 past our range")
	T.eq(R.EngageBlock(engageState({ timedHit = true })), "last-hit", "a last hit is being timed")
	T.eq(R.EngageBlock(engageState({ cooldownReady = false })), "cooldown", "an engage ended under 5s ago")
	-- The wave gates come first, so engage-skip only logs a won wave stopped by something else.
	T.eq(R.EngageBlock(engageState({ time = 10, hp = 0.1, enemies = 3 })), "early", "wave gates first")
	T.eq(R.EngageBlock(engageState({ allyCreeps = 0, hp = 0.1 })), "creeps", "wave gates first")
end)

local function stopState(over)
	local s = {
		targetOk = true,
		hp = 0.7,
		allyCreeps = 2,
		enemyCreeps = 2,
		enemyCreepsLow = 1,
		enemies = 1,
		allies = 1,
		safeTarget = true,
		walk = 300,
		elapsed = 4,
	}
	for key, value in pairs(over or {}) do
		s[key] = value
	end
	return s
end

T.test("wave-won engage: goes on with 2 creeps and 45% HP, stops past them", function()
	local R = rules()
	T.eq(R.EngageStop(stopState()), nil, "2 creeps, 2 enemy creeps, 70% HP")
	T.eq(R.EngageStop(stopState({ hp = 0.45, walk = 800, elapsed = 10 })), nil, "the stop limits themselves still go")
	T.eq(R.EngageStop(stopState({ targetOk = false })), "target", "target dead or gone")
	T.eq(R.EngageStop(stopState({ hp = 0.44 })), "hp", "under 45% HP")
	T.eq(R.EngageStop(stopState({ allyCreeps = 1 })), "creeps", "our creeps dropped under 2")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 3 })), "wave", "a new enemy wave arrived: 1 to 3 by the target")
	T.eq(R.EngageStop(stopState({ enemies = 2 })), "outnumbered", "a second enemy came")
	T.eq(R.EngageStop(stopState({ safeTarget = false })), "tower", "walked to the enemy tower")
	T.eq(R.EngageStop(stopState({ walk = 801 })), "far", "he ran away")
	T.eq(R.EngageStop(stopState({ elapsed = 10.1 })), "time", "10s limit")
end)

-- Game 105: 19 engages ended why=wave 0.2-2.7 s after the start, by the creeps the target stood behind.
T.test("wave-won engage: the wave stop is a rise by the target, not the creeps already there (game 105)", function()
	local R = rules()
	T.eq(R.ENGAGE_WAVE_RISE, 2, "half a wave")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 3, enemyCreepsLow = 3 })), nil, "3 by him from the start: goes on")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 4, enemyCreepsLow = 3 })), nil, "one more: a straggler")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 5, enemyCreepsLow = 3 })), "wave", "two more")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 2, enemyCreepsLow = 0 })), "wave", "his creeps died, a new wave came")
end)

-- Game 106: 11 of 28 engages ended why=creeps in 0.7-4.6 s (the start needs 3 by him, one creep death or his step back
-- was enough), most before a hit.
T.test(
	"wave-won engage: the creeps stop waits for a hit or 2 s, and counts the creeps by the bot (game 106)",
	function()
		local R = rules()
		T.eq(R.ENGAGE_CREEPS_GRACE, 2, "2 s")
		T.eq(R.EngageStop(stopState({ allyCreeps = 1, elapsed = 1.9, hits = 0 })), nil, "under 2 s and no hit: goes on")
		T.eq(R.EngageStop(stopState({ allyCreeps = 1, elapsed = 2, hits = 0 })), "creeps", "2 s passed")
		T.eq(R.EngageStop(stopState({ allyCreeps = 1, elapsed = 0.5, hits = 1 })), "creeps", "our first hit went out")
		T.eq(R.EngageStop(stopState({ allyCreeps = 0, elapsed = 0.5 })), nil, "hits not given: 0")
		-- The other stops do not wait.
		T.eq(R.EngageStop(stopState({ allyCreeps = 1, elapsed = 0.5, hp = 0.44 })), "hp", "HP still ends it at once")
		T.eq(
			R.EngageStop(stopState({ allyCreeps = 1, elapsed = 0.5, enemies = 2 })),
			"outnumbered",
			"so does a 2nd hero"
		)
		-- src=: which side holds the count.
		T.eq(R.EngageCreepSource(2, 0, 2), "target", "2 by him")
		T.eq(R.EngageCreepSource(3, 3, 3), "target", "by both: his side first (the old count)")
		T.eq(R.EngageCreepSource(1, 2, 2), "bot", "he stepped back, 2 by the bot")
		T.eq(R.EngageCreepSource(1, 1, 2), "split", "one by each")
		T.eq(R.EngageCreepSource(1, 1, 1), "none", "one creep by both")
		T.eq(R.EngageCreepSource(0, 0, 0), "none", "none")
	end
)
