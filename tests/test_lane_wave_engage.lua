-- bots/lib/systems/lane_wave_engage.lua: the API side of the wave-won engage (#71, maintainer game 103). The gates are
-- tested in test_lane_harass_rules.lua; this runs the module against the stub: start, hold, end and the log lines.
-- Maintainer, 2026-12-03 (after game 106): "yes hold engage until it kill a hero or retreat (when chasing under tower or
-- enemy got backup)"; "collect more evidence. i'm leaning towards near enemy hero" (nearBot= / nearTarget=).
local T = ...

-- lists.ours / lists.theirs: what bot:GetNearbyLaneCreeps(1600, enemy) returns (the reads' lists).
local function setup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_zuus", time = 200 })
	local Engage = require(GetScriptDirectory() .. "/lib/systems/lane_wave_engage")
	local base = bot:GetLocation()
	local enemy = T.stub.teams[TEAM_DIRE][3]
	enemy._loc = base + T.stub.Vector(700, 0, 0)
	local creeps = {}
	for i = 1, 3 do
		creeps[i] = T.stub.newUnit({
			name = "npc_dota_creep_goodguys_melee",
			team = TEAM_RADIANT,
			loc = base + T.stub.Vector(500, i * 50, 0),
			hero = false,
		})
	end
	local lists = { ours = { creeps[1], creeps[2], creeps[3] }, theirs = {} }
	bot.GetNearbyLaneCreeps = function(_, _, enemy_)
		return enemy_ and lists.theirs or lists.ours
	end
	return bot, Engage, enemy, creeps, lists
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

local function has(line, text)
	return line ~= nil and string.find(line, text, 1, true) ~= nil
end

local function safe()
	return true
end

local function laning(bot)
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
end

T.test("wave-won engage: starts on a hero by 3 of our creeps and logs both sides' creeps", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	local line = printed("engage why=wave-won")
	T.ok(has(line, "allyCreeps=3 covering=3 enemyCreeps=0"), tostring(line))
	T.ok(has(line, "nearBot=3/0 nearTarget=3/0 enemiesNear=1"), tostring(line))
	T.eq(bot._waveEngage.target, enemy, "the target is kept")
end)

T.test("wave-won engage: our creeps dying no longer end it; his death does (why=kill)", function()
	local bot, Engage, enemy, creeps, lists = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	lists.ours = {}
	T.eq(Engage.Think(bot, {}, {}, { enemy }, 600, safe), true, "no creep left, 0 s: goes on")
	T.stub.time = 203
	T.eq(Engage.Think(bot, {}, {}, { enemy }, 600, safe), true, "3 s later: still goes on")
	T.eq(printed("engage-end"), nil, "no end")
	enemy._alive = false
	T.stub.time = 204
	T.eq(Engage.Think(bot, {}, {}, { enemy }, 600, safe), false, "he died: ends")
	local endLine = printed("engage-end why=kill")
	T.ok(has(endLine, "targetHp=0.00"), tostring(endLine))
	T.ok(has(endLine, "would=creeps@3.0"), tostring(endLine))
	T.ok(has(endLine, "nearBot=0/0 nearTarget=0/0 nearBot0=3/0 nearTarget0=3/0"), tostring(endLine))
	T.eq(bot._waveEngage, nil, "state cleared")
end)

T.test("wave-won engage: another enemy hero by the target ends it why=backup", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- Their support walks up behind him, out of the bot's 1600 list but by the target.
	local support = T.stub.teams[TEAM_DIRE][4]
	support._loc = enemy:GetLocation() + T.stub.Vector(900, 0, 0)
	-- Past ENGAGE_HIT_GRACE (game 108: backup under the grace would keep going until a hit).
	T.stub.time = 204
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "backup came: ends")
	local endLine = printed("engage-end why=backup")
	T.ok(has(endLine, "enemiesNear=2 enemiesStart=1"), tostring(endLine))
end)

T.test("wave-won engage: the chase stops at the enemy tower (why=tower)", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- Under ENGAGE_HIT_GRACE the walk into the tower margin keeps going (game 108: 0.8-1.0 s ends with hit=no).
	T.eq(
		Engage.Think(bot, creeps, {}, { enemy }, 600, function()
			return false
		end),
		true,
		"tower under the hit grace: keeps going"
	)
	T.eq(printed("engage-end"), nil, "no end yet")
	T.stub.time = 204
	T.eq(
		Engage.Think(bot, creeps, {}, { enemy }, 600, function()
			return false
		end),
		false,
		"he reached the enemy tower past the grace"
	)
	T.ok(printed("engage-end why=tower") ~= nil, "engage-end why=tower")
end)

T.test("wave-won engage: low HP or the retreat mode ends it why=retreat", function()
	local bot, Engage, enemy, creeps = setup()
	laning(bot)
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	bot._hp = 440
	Engage.Watch(bot)
	T.ok(has(printed("engage-end why=retreat"), "hp=0.44"), "HP under 45%")
	T.eq(bot._waveEngage, nil, "state cleared")
	-- The retreat mode winning (the duel leave's 0.75 lift is above the hold).
	local bot2, Engage2, enemy2, creeps2 = setup()
	T.eq(Engage2.Think(bot2, creeps2, {}, { enemy2 }, 600, safe), true, "engages")
	bot2.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	Engage2.Watch(bot2)
	T.ok(printed("engage-end why=retreat") ~= nil, "retreat mode")
end)

T.test("wave-won engage: a death ends it, so the hold does not outlive the respawn", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	bot._alive = false
	Engage.Watch(bot)
	T.ok(printed("engage-end why=death") ~= nil, "engage-end why=death")
	T.eq(Engage.HoldDesire(bot, 0.3), nil, "no hold after it")
end)

T.test("wave-won engage: the laning desire is held while it runs, logged once", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.HoldDesire(bot, 0.3), nil, "no engage: no hold")
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	T.eq(Engage.HoldDesire(bot, 0.3), 0.62, "held")
	T.ok(has(printed("engage-hold"), "raw=0.30 held=0.62"), tostring(printed("engage-hold")))
	local lines = #T.stub.printed
	T.eq(Engage.HoldDesire(bot, 0.1), 0.62, "held again")
	T.eq(#T.stub.printed, lines, "one engage-hold line per engage")
	T.eq(Engage.HoldDesire(bot, 0), nil, "the laning mode gave up: not held")
	Engage.Watch(bot)
	T.ok(has(printed("engage-end why=mode"), "mode=0"), "another mode won anyway: mode= names it")
	T.ok(has(printed("engage-end why=mode"), "hold=yes"), "hold=yes")
end)

-- Game 106: the target stepped back out of our creeps' 700 and the engage ended why=creeps, though they stood by the bot.
T.test("wave-won engage: the creeps read counts our creeps by the bot (src=bot)", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- He steps back to 1300 from the bot: the creeps (500 from the bot) are about 800 from him. With a 400 attack range
	-- he is 900 past it: the old far stop is only read.
	enemy._loc = bot:GetLocation() + T.stub.Vector(1300, 0, 0)
	T.stub.time = 203
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 400, safe), true, "goes on")
	T.eq(printed("engage-end"), nil, "no end")
	Engage.Watch(bot)
	local endLine = printed("engage-end why=mode")
	T.ok(has(endLine, "ownCreeps=3 src=bot") and has(endLine, "would=far@3.0"), tostring(endLine))
end)

T.test("wave-won engage: no start by the enemy tower, nor before 0:30", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(
		Engage.Think(bot, creeps, {}, { enemy }, 600, function()
			return false
		end),
		false,
		"SafeToHarassHero says no"
	)
	T.ok(printed("engage-skip why=tower") ~= nil, "skip line names the gate")
	T.stub.time = 20
	bot._waveEngageSkipLogAt = nil
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "too early")
end)

T.test("wave-won engage: GetDesire ends an engage when laning is not the mode", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- The stub's GetActiveMode is BOT_MODE_NONE: another mode took over.
	Engage.Watch(bot)
	T.ok(printed("engage-end why=mode") ~= nil, "engage-end why=mode")
	T.eq(bot._waveEngage, nil, "state cleared")
end)

T.test("wave-won engage: the 20 s guard starts again at once, and a fogged target keeps its last HP", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	enemy._hp = 500
	T.stub.time = 201
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "goes on; his HP is read")
	T.stub.time = 215
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "15 s: goes on (the old 10 s cap is gone)")
	T.stub.time = 221
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "20 s guard")
	local endLine = printed("engage-end why=time")
	T.ok(has(endLine, "targetHp=0.50 traded=0.50"), tostring(endLine))
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "no cooldown after the guard")
end)

T.test("wave-won engage: the attack mode taking over ends it with why=attack", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	Engage.Watch(bot)
	T.ok(printed("engage-end why=attack") ~= nil, "engage-end why=attack (a duel-take, not a failed engage)")
	T.eq(printed("engage-end why=mode"), nil, "not why=mode")
	T.eq(bot._waveEngage, nil, "state cleared")
end)

T.test("wave-won engage: hit= counts only attacks released on the target", function()
	local bot, Engage, enemy, creeps = setup()
	local lastAttack, attackTarget = 150, creeps[1]
	bot.GetLastAttackTime = function()
		return lastAttack
	end
	bot.GetAttackTarget = function()
		return attackTarget
	end
	-- Laning stays the mode, so Watch keeps the engage.
	laning(bot)
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- An attack released on a creep during the engage: not a hit on him.
	lastAttack = 200.4
	Engage.Watch(bot)
	attackTarget = enemy
	Engage.Watch(bot)
	T.eq(bot._waveEngage.hits, 0, "the creep hit does not count, nor the same release read again")
	-- Two releases on the target.
	lastAttack = 201.4
	Engage.Watch(bot)
	Engage.Watch(bot)
	lastAttack = 202.4
	enemy._alive = false
	T.eq(Engage.Think(bot, { creeps[1] }, {}, { enemy }, 600, safe), false, "he died: stops")
	local endLine = printed("engage-end why=kill")
	T.ok(has(endLine, "hit=yes hits=2"), tostring(endLine))
end)

-- Game 105: the walk to a hero behind his creeps brought 3 of them within 800 of the bot and ended the engage. Since the
-- maintainer's decision a new wave is only read (would=wave@).
T.test("wave-won engage: a new enemy wave by the target is read, not an end", function()
	local bot, Engage, enemy, creeps, lists = setup()
	local enemyCreeps = {}
	for i = 1, 3 do
		enemyCreeps[i] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = enemy:GetLocation() + T.stub.Vector(200, i * 50, 0),
			hero = false,
		})
	end
	lists.theirs = { enemyCreeps[1], enemyCreeps[2], enemyCreeps[3] }
	-- The laning mode's list (800 from the bot) holds none of them: the start gate passes.
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	local line = printed("engage why=wave-won")
	T.ok(has(line, "targetCreeps=3") and has(line, "nearTarget=3/3"), tostring(line))
	-- Two of them die, then a new wave of 3 comes: 1 to 4.
	lists.theirs = { enemyCreeps[1] }
	T.eq(Engage.Think(bot, creeps, lists.theirs, { enemy }, 600, safe), true, "goes on")
	for i = 1, 3 do
		lists.theirs[#lists.theirs + 1] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = enemy:GetLocation() + T.stub.Vector(300, i * 50, 0),
			hero = false,
		})
	end
	T.stub.time = 201
	T.eq(Engage.Think(bot, creeps, lists.theirs, { enemy }, 600, safe), true, "a new wave: still goes on")
	Engage.Watch(bot)
	local endLine = printed("engage-end why=mode")
	T.ok(has(endLine, "enemyCreeps=4 start=3 low=1"), tostring(endLine))
	T.ok(has(endLine, "would=wave@1.0"), tostring(endLine))
end)

T.test("wave-won engage: no release on the target reads hit=no", function()
	local bot, Engage, enemy, creeps = setup()
	bot.GetLastAttackTime = function()
		return 150
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	Engage.Watch(bot)
	local endLine = printed("engage-end why=mode")
	T.ok(has(endLine, "hit=no hits=0"), tostring(endLine))
end)

-- Game 107 fix: Huskar's engages on Dark Willow in a 2v2 at full HP killed him twice.
T.test("wave-won engage: no start on a healthy pair, skip line why=pair with the counts (game 107 fix)", function()
	local bot, Engage, enemy, creeps = setup()
	local support = T.stub.teams[TEAM_DIRE][4]
	support._loc = enemy:GetLocation() + T.stub.Vector(300, 0, 0)
	-- The stub starts all five of ours within 500 of each other: slots 3-5 go home, 2600+ away.
	for slot = 3, 5 do
		T.stub.teams[TEAM_RADIANT][slot]._loc = T.stub.Vector(-7000, -6500, 0)
	end
	local partner = T.stub.teams[TEAM_RADIANT][2]
	partner._loc = bot:GetLocation() + T.stub.Vector(0, 100, 0)
	T.eq(Engage.Think(bot, creeps, {}, { enemy, support }, 600, safe), false, "no engage")
	T.eq(bot._waveEngage, nil, "none started")
	local line = printed("engage-skip why=pair")
	T.ok(has(line, "partnerHp=1.00 pairTheirs=2 pairOurs=2 targetWave=0"), tostring(line))
	-- A third of ours by the target: 3v2 there, the engage goes.
	local third = T.stub.teams[TEAM_RADIANT][3]
	third._loc = enemy:GetLocation() + T.stub.Vector(-200, 100, 0)
	T.stub.time = 200.5
	T.eq(Engage.Think(bot, creeps, {}, { enemy, support }, 600, safe), true, "3v2: engages")
	T.ok(has(printed("engage why=wave-won"), "pairTheirs=2 pairOurs=3"), tostring(printed("engage why=wave-won")))
end)

-- Game 107 fix: 9 of 18 ends other than why=attack were his next wave reaching him 0.1-2.1 s after the start.
T.test("wave-won engage: no start with his wave by him, counted past the bot's creep list (game 107 fix)", function()
	local bot, Engage, enemy, creeps = setup()
	-- His wave 1000 past him, 1700 from the bot: out of the bot's 1600 list, in the list of every creep we see.
	local wave = {}
	for i = 1, 2 do
		wave[i] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = enemy:GetLocation() + T.stub.Vector(1000, i * 50, 0),
			hero = false,
		})
	end
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return wave
		end
		return listAll(listType)
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "no engage")
	T.ok(has(printed("engage-skip why=target-wave"), "targetWave=2"), tostring(printed("engage-skip")))
	-- One straggler is allowed.
	wave[2] = nil
	T.stub.time = 200.5
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "one creep: engages")
	T.ok(has(printed("engage why=wave-won"), "targetWave=1"), tostring(printed("engage why=wave-won")))
end)

-- Game 111 fix: no fog walk without a hit (Zeus t=499 hits=0 → death t=504). Game 110: after a hit, walk to his
-- last-seen spot for ENGAGE_FOG_WALK (1 s) before the engage ends.
T.test("wave-won engage: fog with no hit ends at once (game 111 fix)", function()
	local bot, Engage, enemy, creeps = setup()
	laning(bot)
	local moves = 0
	bot.Action_MoveToLocation = function()
		moves = moves + 1
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	enemy.CanBeSeen = function()
		return false
	end
	T.stub.time = 200.3
	T.eq(Engage.Think(bot, creeps, {}, {}, 600, safe), false, "hits=0 fog: ends")
	T.eq(moves, 0, "no fog walk")
	T.eq(printed("engage-fog"), nil, "no fog-walk log without a hit")
	T.ok(has(printed("engage-end why=target"), "hit=no"), tostring(printed("engage-end")))
	T.eq(bot._waveEngage, nil, "state cleared")
end)

T.test("wave-won engage: a target out of sight after a hit: walk, end after 1 s (game 110 / 111)", function()
	local bot, Engage, enemy, creeps = setup()
	laning(bot)
	local moves, attacks = {}, 0
	local lastAttack = 150
	bot.GetLastAttackTime = function()
		return lastAttack
	end
	bot.GetAttackTarget = function()
		return enemy
	end
	bot.Action_MoveToLocation = function(_, location)
		moves[#moves + 1] = location
	end
	bot.Action_AttackUnit = function()
		attacks = attacks + 1
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	T.ok(has(printed("engage why=wave-won"), "walk=100"), tostring(printed("engage why=wave-won")))
	lastAttack = 200.2
	T.stub.time = 200.2
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "hit lands")
	T.eq(bot._waveEngage.hits, 1, "one hit")
	local seenAt = enemy:GetLocation()
	enemy.CanBeSeen = function()
		return false
	end
	T.stub.time = 200.3
	Engage.Watch(bot)
	T.eq(printed("engage-end"), nil, "Watch: no end at once after a hit")
	T.eq(Engage.Think(bot, creeps, {}, {}, 600, safe), true, "out of sight: goes on")
	T.eq(#moves, 1, "walks")
	T.ok((moves[1] - seenAt):Length2D() < 1, "to where he was last seen")
	T.ok(has(printed("engage-fog"), "hits=1"), tostring(printed("engage-fog")))
	T.stub.time = 200.9
	Engage.Watch(bot)
	T.eq(printed("engage-end"), nil, "0.6 s: still walking")
	T.stub.time = 201.4
	Engage.Watch(bot)
	local endLine = printed("engage-end why=target")
	T.ok(has(endLine, "lost=1 back=0"), tostring(endLine))
	T.eq(bot._waveEngage, nil, "state cleared")
end)

T.test("wave-won engage: a target seen again within the walk is attacked again (back=1)", function()
	local bot, Engage, enemy, creeps = setup()
	laning(bot)
	local attacks = 0
	local lastAttack = 150
	bot.GetLastAttackTime = function()
		return lastAttack
	end
	bot.GetAttackTarget = function()
		return enemy
	end
	bot.Action_AttackUnit = function()
		attacks = attacks + 1
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	lastAttack = 200.2
	T.stub.time = 200.2
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "hit lands")
	local hidden = true
	enemy.CanBeSeen = function()
		return not hidden
	end
	T.stub.time = 200.3
	T.eq(Engage.Think(bot, creeps, {}, {}, 600, safe), true, "out of sight: walks")
	hidden = false
	T.stub.time = 200.8
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "seen again")
	T.eq(attacks, 3, "attacks him again")
	T.stub.time = 201.6
	Engage.Watch(bot)
	T.eq(printed("engage-end"), nil, "no end: he is back")
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	Engage.Watch(bot)
	local endLine = printed("engage-end why=attack")
	T.ok(has(endLine, "lost=1 back=1"), tostring(endLine))
end)

T.test("wave-won engage: fog walk ends why=retreat on HP drop (game 111)", function()
	local bot, Engage, enemy, creeps = setup()
	laning(bot)
	local lastAttack = 150
	bot.GetLastAttackTime = function()
		return lastAttack
	end
	bot.GetAttackTarget = function()
		return enemy
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	lastAttack = 200.2
	T.stub.time = 200.2
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "hit lands")
	enemy.CanBeSeen = function()
		return false
	end
	bot._hp = 800
	T.stub.time = 200.5
	T.eq(Engage.Think(bot, creeps, {}, {}, 600, safe), false, "HP drop in fog: ends")
	T.ok(printed("engage-end why=retreat") ~= nil, "engage-end why=retreat")
	T.eq(bot._waveEngage, nil, "state cleared")
end)
