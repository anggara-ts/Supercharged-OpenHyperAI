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
	T.eq(R.EngageBlock(engageState({ enemyCreeps = 0, walk = 300 })), nil, "no enemy creep, 300 past our range")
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
	-- Game 110 fix: of the 7 starts from 941 or more away, 5 ended hit=no (500 let a 575-600 range hero start ~1100 away).
	T.eq(R.ENGAGE_MAX_WALK, 300, "walk cap")
	T.eq(R.EngageBlock(engageState({ walk = 301 })), "far", "more than 300 past our range")
	T.eq(R.EngageBlock(engageState({ walk = 500 })), "far", "game 110's 500 no longer starts")
	T.eq(R.EngageBlock(engageState({ timedHit = true })), "last-hit", "a last hit is being timed")
	T.eq(R.EngageBlock(engageState({ cooldownReady = false })), "cooldown", "an engage ended under 5s ago")
	-- The wave gates come first, so engage-skip only logs a won wave stopped by something else.
	T.eq(R.EngageBlock(engageState({ time = 10, hp = 0.1, enemies = 3 })), "early", "wave gates first")
	T.eq(R.EngageBlock(engageState({ allyCreeps = 0, hp = 0.1 })), "creeps", "wave gates first")
end)

-- Game 107 fix: Huskar's two engages on Dark Willow in a 2v2 at full HP killed him (t=276 hp=0.85 targetHp=0.99, t=448
-- hp=1.00 targetHp=1.00, allies=2 enemies=2); 9 of 18 ends other than why=attack were his next wave reaching him.
T.test("wave-won engage: no start on a healthy pair, nor with his wave by him (game 107 fix)", function()
	local R = rules()
	local pair = { enemies = 2, allies = 2, hp = 0.85, targetHp = 0.99, partnerHp = 1.0, pairTheirs = 2, pairOurs = 2 }
	T.eq(R.EngageBlock(engageState(pair)), "pair", "game 107 t=276: 2v2, both above 80%")
	T.eq(
		R.EngageBlock(
			engageState({ enemies = 2, allies = 2, hp = 1.0, targetHp = 1.0, partnerHp = 1.0, pairTheirs = 2 })
		),
		"pair",
		"game 107 t=448: pairOurs unset reads 1, the bot alone"
	)
	T.eq(
		R.EngageBlock(
			engageState({ enemies = 2, allies = 3, targetHp = 0.99, partnerHp = 1.0, pairTheirs = 2, pairOurs = 3 })
		),
		nil,
		"3v2 there: ours outnumber theirs"
	)
	T.eq(
		R.EngageBlock(
			engageState({ enemies = 2, allies = 2, targetHp = 0.99, partnerHp = 0.8, pairTheirs = 2, pairOurs = 2 })
		),
		nil,
		"the partner at 80%: hurt enough"
	)
	T.eq(
		R.EngageBlock(
			engageState({ enemies = 2, allies = 2, targetHp = 0.7, partnerHp = 1.0, pairTheirs = 2, pairOurs = 2 })
		),
		nil,
		"the target at 70%"
	)
	-- Game 111: Zeus pairOurs=1 pairTheirs=2 (partner hurt) still started, fog-walked and died.
	T.eq(
		R.EngageBlock(
			engageState({ enemies = 2, allies = 2, targetHp = 0.97, partnerHp = 0.7, pairTheirs = 2, pairOurs = 1 })
		),
		"pair",
		"game 111 Zeus: outnumbered at the target, even when partner is hurt"
	)
	T.eq(R.PairBlocks(0.7, 0.7, 2, 1), true, "1v2 always blocks")
	T.eq(R.EngageBlock(engageState({ targetHp = 1.0 })), nil, "no partner within 900")
	T.eq(R.PairBlocks(0.9, 0.9, 3, 3), true, "3v3 there: not outnumbered by us")
	T.eq(R.PairBlocks(0.9, nil, 1, 1), false, "alone")
	T.eq(R.EngageBlock(engageState({ targetWave = 2 })), "target-wave", "2 of his creeps within 1200 of him")
	T.eq(R.EngageBlock(engageState({ targetWave = 1 })), nil, "one straggler")
	T.eq(R.EngageBlock(engageState({ targetWave = 4, enemies = 2, allies = 1 })), "outnumbered", "the older gate first")
	T.eq(R.EngageBlock(engageState({ targetWave = 4, enemyCreeps = 2 })), "enemy-creeps", "the wave part first")
end)

local function stopState(over)
	local s = {
		targetDead = false,
		targetOk = true,
		hp = 0.7,
		safeTarget = true,
		enemies = 2,
		enemiesStart = 2,
		enemiesByBot = 2,
		allies = 2,
		elapsed = 4,
	}
	for key, value in pairs(over or {}) do
		s[key] = value
	end
	return s
end

-- Maintainer, 2026-12-03 (after game 106): "yes hold engage until it kill a hero or retreat (when chasing under tower or
-- enemy got backup)". Game 108: tower / backup wait for a hit or ENGAGE_HIT_GRACE so the walk-in can release an attack.
T.test("wave-won engage: holds until a kill or a retreat (maintainer 2026-12-03)", function()
	local R = rules()
	T.eq(R.EngageStop(stopState()), nil, "2v2, 70% HP, 4 s: goes on")
	T.eq(R.EngageStop(stopState({ hp = 0.45, elapsed = 20, enemiesByBot = 1 })), nil, "the limits themselves still go")
	T.eq(R.EngageStop(stopState({ targetDead = true, targetOk = false })), "kill", "he died")
	T.eq(R.EngageStop(stopState({ targetOk = false })), "target", "alive but out of sight")
	T.eq(R.EngageStop(stopState({ hp = 0.44 })), "retreat", "under 45% HP")
	T.eq(R.EngageStop(stopState({ safeTarget = false })), "tower", "the chase reached the enemy tower")
	T.eq(R.EngageStop(stopState({ enemies = 3 })), "backup", "a third enemy hero came")
	T.eq(R.EngageStop(stopState({ enemiesByBot = 3 })), "backup", "theirs outnumber ours by the bot")
	T.eq(R.EngageStop(stopState({ elapsed = 20.1 })), "time", "the 20 s guard")
	T.eq(R.ENGAGE_MAX_TIME, 20, "guard")
	-- The enemy support who was already there at the start is not backup.
	T.eq(R.EngageStop(stopState({ enemies = 2, enemiesStart = 2 })), nil, "same heroes as at the start")
	T.eq(R.EngageStop(stopState({ enemies = 1, enemiesStart = 2 })), nil, "one left")
end)

-- Game 186 (CM 2:10): a 2v2 engage on Lion held 19.7 s, HP 0.83 -> 0.40 with traded=-0.33, and she died a second after
-- the 0.45 end. trade-lost and hp end it earlier.
T.test("wave-won engage: ends on a lost trade or low HP against two heroes (game 186)", function()
	local R = rules()
	T.eq(R.ENGAGE_TRADE_LOST, 0.15, "trade margin")
	T.eq(R.ENGAGE_TWO_HP, 0.5, "two-hero HP")
	-- CM at t=114: 0.83 -> 0.68 while Lion 0.78 -> 0.76.
	T.eq(
		R.EngageStop(stopState({ hp0 = 0.83, hp = 0.66, targetHp0 = 0.78, targetHp = 0.77, enemiesByBot = 1 })),
		"trade-lost",
		"she lost 0.17, he lost 0.01"
	)
	T.eq(
		R.EngageStop(stopState({ hp0 = 0.83, hp = 0.70, targetHp0 = 0.78, targetHp = 0.70, enemiesByBot = 1 })),
		nil,
		"an even trade goes on"
	)
	T.eq(R.EngageStop(stopState({ hp0 = 0.9, hp = 0.6, targetHp0 = 0.9, targetHp = 0.5 })), nil, "a won trade goes on")
	T.eq(R.EngageStop(stopState({ hp0 = 0.83, hp = 0.6 })), nil, "no target HP read (out of sight): no trade end")
	T.eq(R.EngageStop(stopState({ hp = 0.48, enemiesByBot = 2 })), "hp", "under 50% against two heroes")
	T.eq(R.EngageStop(stopState({ hp = 0.48, enemiesByBot = 1 })), nil, "under 50% against one hero goes on")
	T.eq(R.EngageStop(stopState({ hp = 0.44, enemiesByBot = 2 })), "retreat", "under 45% is still why=retreat")
end)

-- Game 108: 3 why=tower ends in 0.8-1.0 s and 1 why=backup at 2.5 s, all hit=no while the bot walked from 760-1000.
T.test("wave-won engage: tower and backup wait for a hit or ENGAGE_HIT_GRACE (game 108)", function()
	local R = rules()
	T.eq(R.ENGAGE_HIT_GRACE, 3, "grace")
	T.eq(R.EngageStop(stopState({ safeTarget = false, elapsed = 1, hits = 0 })), nil, "tower under grace, no hit yet")
	T.eq(R.EngageStop(stopState({ enemies = 3, elapsed = 2.5, hits = 0 })), nil, "backup under grace, no hit yet")
	T.eq(R.EngageStop(stopState({ enemiesByBot = 3, elapsed = 1, hits = 0 })), nil, "outnumber under grace")
	T.eq(
		R.EngageStop(stopState({ safeTarget = false, elapsed = 1, hits = 1 })),
		"tower",
		"tower after a hit, even under grace"
	)
	T.eq(
		R.EngageStop(stopState({ enemies = 3, elapsed = 1, hits = 1 })),
		"backup",
		"backup after a hit, even under grace"
	)
	T.eq(
		R.EngageStop(stopState({ safeTarget = false, elapsed = 3, hits = 0 })),
		"tower",
		"tower after the grace with no hit"
	)
	T.eq(
		R.EngageStop(stopState({ enemies = 3, elapsed = 3, hits = 0 })),
		"backup",
		"backup after the grace with no hit"
	)
	-- Kill / retreat / fog still end at once during the walk-in.
	T.eq(
		R.EngageStop(stopState({ targetDead = true, targetOk = false, elapsed = 0.5, hits = 0 })),
		"kill",
		"kill at once"
	)
	T.eq(R.EngageStop(stopState({ hp = 0.44, elapsed = 0.5, hits = 0 })), "retreat", "retreat at once")
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0, elapsed = 0.5, hits = 0 })),
		"target",
		"fog with no hit: end at once (game 111: no blind fog walk)"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0, elapsed = 0.5, hits = 1 })),
		nil,
		"fog after a hit: walk to his last-seen spot (game 110)"
	)
end)

-- Game 110: 5 of 10 ends other than why=attack were why=target (out of sight), 3 of them after won trades
-- (traded=0.15-0.39). The bot walks to where he was last seen for ENGAGE_FOG_WALK before it ends — but only after a
-- hit (game 111: Zeus fog-walk hits=0 died). A fog walk also ends why=retreat on ENGAGE_FOG_HP_DROP from hp0.
T.test("wave-won engage: a target out of sight ends it only after ENGAGE_FOG_WALK (game 110 / 111 fix)", function()
	local R = rules()
	T.eq(R.ENGAGE_FOG_WALK, 1.0, "fog walk")
	T.eq(R.ENGAGE_FOG_HP_DROP, 0.15, "fog HP drop")
	T.eq(R.EngageStop(stopState({ targetOk = false, hits = 0 })), "target", "hits=0: at once (game 111)")
	T.eq(R.EngageStop(stopState({ targetOk = false })), "target", "no lostFor (unknown): at once, as before")
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0, hits = 1 })),
		nil,
		"just lost after a hit: walks to his last-seen spot"
	)
	T.eq(R.EngageStop(stopState({ targetOk = false, lostFor = 0.9, hits = 1 })), nil, "0.9 s: still walking")
	T.eq(R.EngageStop(stopState({ targetOk = false, lostFor = 1.0, hits = 1 })), "target", "1 s out of sight: ends")
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, hits = 1, hp = 0.44 })),
		"retreat",
		"low HP still ends"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, hits = 1, hp = 0.80, hp0 = 1.0 })),
		"retreat",
		"game 111: HP drop of 0.15+ during fog walk"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, hits = 1, hp = 0.90, hp0 = 1.0 })),
		nil,
		"small HP dip: keep walking"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, hits = 1, elapsed = 20.1 })),
		"time",
		"the guard still ends"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, safeTarget = false, hits = 1 })),
		nil,
		"tower waits for him to be seen (his tower read needs him)"
	)
	T.eq(
		R.EngageStop(stopState({ targetOk = false, lostFor = 0.5, hits = 1, targetDead = true })),
		"kill",
		"he died in the fog"
	)
end)

T.test("wave-won engage: creeps, a new wave and his walk away no longer end it", function()
	local R = rules()
	T.eq(R.EngageStop(stopState({ allyCreeps = 0, hits = 3 })), nil, "no creep of ours left")
	T.eq(R.EngageStop(stopState({ enemyCreeps = 5, enemyCreepsLow = 0 })), nil, "a new enemy wave")
	T.eq(R.EngageStop(stopState({ walk = 1500 })), nil, "he ran 1500 past our range")
end)

local function readState(over)
	local s = { allyCreeps = 2, hits = 0, elapsed = 1, enemyCreeps = 2, enemyCreepsLow = 1, walk = 300 }
	for key, value in pairs(over or {}) do
		s[key] = value
	end
	return s
end

local function joined(list)
	return table.concat(list, ",")
end

-- The old stops are read for would= (game 105 / 106 numbers in lane_harass_rules.lua).
T.test("wave-won engage: the old stops are only read", function()
	local R = rules()
	T.eq(joined(R.EngageOldStops(readState())), "", "none")
	T.eq(joined(R.EngageOldStops(readState({ allyCreeps = 1, elapsed = 1.9 }))), "", "creeps: under 2 s, no hit")
	T.eq(joined(R.EngageOldStops(readState({ allyCreeps = 1, elapsed = 2 }))), "creeps", "creeps after 2 s")
	T.eq(joined(R.EngageOldStops(readState({ allyCreeps = 1, hits = 1 }))), "creeps", "creeps after a hit")
	T.eq(joined(R.EngageOldStops(readState({ enemyCreeps = 3 }))), "wave", "1 to 3 by the target")
	T.eq(joined(R.EngageOldStops(readState({ enemyCreeps = 4, enemyCreepsLow = 3 }))), "", "a straggler")
	T.eq(joined(R.EngageOldStops(readState({ walk = 801 }))), "far", "he ran away")
	T.eq(
		joined(R.EngageOldStops(readState({ allyCreeps = 0, elapsed = 3, enemyCreeps = 3, walk = 900 }))),
		"creeps,wave,far",
		"all three, in order"
	)
	-- src=: which side holds the creeps read.
	T.eq(R.EngageCreepSource(2, 0, 2), "target", "2 by him")
	T.eq(R.EngageCreepSource(3, 3, 3), "target", "by both: his side first (the old count)")
	T.eq(R.EngageCreepSource(1, 2, 2), "bot", "he stepped back, 2 by the bot")
	T.eq(R.EngageCreepSource(1, 1, 2), "split", "one by each")
	T.eq(R.EngageCreepSource(1, 1, 1), "none", "one creep by both")
	T.eq(R.EngageCreepSource(0, 0, 0), "none", "none")
end)

-- Game 106: 8 of 28 engages ended why=mode (the outpost mode's 0.60 among them).
T.test("wave-won engage: the laning desire is held while it runs", function()
	local R = rules()
	T.eq(R.HoldDesire(0.45, 200, 0.8), 0.62, "the laning mode's 0.45 lifted over the outpost's 0.60")
	T.eq(R.HoldDesire(0.1, 200, 0.8), 0.62, "the hurt-enemy yield is held over")
	T.eq(R.HoldDesire(0.79, 200, 0.8), nil, "the mode already wants more")
	T.eq(R.HoldDesire(0, 200, 0.8), nil, "the laning mode gave up (Ancient, tier-2 push, T2 gone)")
	T.eq(R.HoldDesire(nil, 200, 0.8), nil, "no desire")
	T.eq(R.HoldDesire(0.45, 601, 0.8), nil, "after the laning phase")
	T.eq(R.HoldDesire(0.45, 200, 0.44), nil, "under 45% HP: the engage ends why=retreat")
	T.ok(
		R.ENGAGE_HOLD_DESIRE > 0.61 and R.ENGAGE_HOLD_DESIRE < 0.63,
		"over outpost 0.60 and roam 0.61, under Valve's attack 0.63+"
	)
end)

-- Live game 187 (2:05-2:17, mid Sniper vs MudBot's Sniper): the engage started at t=125 with the target by the Dire mid
-- T1, and while the pushed-lane outing said act=back (t=126) the bot stood idle in the T1's range (t=132). The tower
-- read starts no engage and ends a running one at once; the outing wins over it.
T.test("wave-won engage: no start by an enemy tower, the outing and the tower end it (live game 187)", function()
	local R = rules()
	T.eq(R.EngageBlock(engageState({ towerNear = true })), "tower", "t=125: the target by the Dire mid T1")
	T.eq(R.EngageBlock(engageState({ towerNear = false })), nil, "away from the tower: starts as before")
	T.eq(R.EngageWatchStop({ pushedOut = true, towerNear = false }), "pushed-out", "t=126: pushed-out act=back")
	T.eq(R.EngageWatchStop({ pushedOut = false, towerNear = true }), "tower", "t=132: in the T1's zone, no grace")
	T.eq(R.EngageWatchStop({ pushedOut = true, towerNear = true }), "pushed-out", "the outing is named first")
	T.eq(R.EngageWatchStop({ pushedOut = false, towerNear = false }), nil, "neither: the engage goes on")
	-- engage-idle: the target in reach (Sniper range 550 + 150) and no attack order for 1.5 s.
	T.eq(R.EngageIdle(600, 550, 2.0), true, "in reach, 2 s without an order")
	T.eq(R.EngageIdle(600, 550, 1.0), false, "an order 1 s ago")
	T.eq(R.EngageIdle(803, 550, 5.0), false, "t=125 dist=803: out of reach, walking in")
end)
