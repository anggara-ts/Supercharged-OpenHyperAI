-- bots/lib/systems/lane_wave_engage.lua: the API side of the wave-won engage (#71, maintainer game 103). The gates are
-- tested in test_lane_harass_rules.lua; this runs the module against the stub: start, keep, end and the log lines.
local T = ...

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
	return bot, Engage, enemy, creeps
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

local function safe()
	return true
end

T.test("wave-won engage: starts on a hero by 3 of our creeps, ends when they are gone", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	local line = printed("engage why=wave-won")
	T.ok(line ~= nil, "engage line")
	T.ok(string.find(line, "allyCreeps=3 enemyCreeps=0", 1, true) ~= nil, line)
	T.eq(bot._waveEngage.target, enemy, "the target is kept")
	-- Still engaged with 2 creeps left.
	T.eq(Engage.Think(bot, { creeps[1], creeps[2] }, {}, { enemy }, 600, safe), true, "goes on with 2 creeps")
	T.eq(printed("engage-end"), nil, "no end yet")
	-- One creep left before a hit and 2 s: goes on (game 106 fix).
	T.eq(Engage.Think(bot, { creeps[1] }, {}, { enemy }, 600, safe), true, "1 creep, no hit, 0 s: goes on")
	T.eq(printed("engage-end"), nil, "no end yet")
	-- 2 s later: ends, with the cooldown.
	T.stub.time = 202
	T.eq(Engage.Think(bot, { creeps[1] }, {}, { enemy }, 600, safe), false, "stops")
	local endLine = printed("engage-end why=creeps")
	T.ok(endLine ~= nil, "engage-end why=creeps")
	T.ok(string.find(endLine, "ownCreeps=1 src=none", 1, true) ~= nil, tostring(endLine))
	T.eq(bot._waveEngage, nil, "state cleared")
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "no new engage within the cooldown")
end)

-- Game 106: the target stepped back out of our creeps' 700 and the engage ended why=creeps, though they stood by the bot.
T.test("wave-won engage: our creeps by the bot keep it going when the target steps back (game 106)", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	-- He steps back to 1300 from the bot: the creeps (500 from the bot) are about 800 from him.
	enemy._loc = bot:GetLocation() + T.stub.Vector(1300, 0, 0)
	T.stub.time = 203
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "goes on: 3 creeps by the bot")
	T.eq(printed("engage-end"), nil, "no end")
	Engage.Watch(bot)
	local endLine = printed("engage-end why=mode")
	T.ok(endLine ~= nil and string.find(endLine, "ownCreeps=3 src=bot", 1, true) ~= nil, tostring(endLine))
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

T.test("wave-won engage: the 10s cap starts again at once, and a fogged target keeps its last HP", function()
	local bot, Engage, enemy, creeps = setup()
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	enemy._hp = 500
	T.stub.time = 201
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "goes on; his HP is read")
	T.stub.time = 211
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "10s cap")
	local endLine = printed("engage-end why=time")
	T.ok(endLine ~= nil, "engage-end why=time")
	T.ok(string.find(endLine, "targetHp=0.50 traded=0.50", 1, true) ~= nil, endLine)
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "no cooldown after the cap")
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
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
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
	T.eq(Engage.Think(bot, { creeps[1] }, {}, { enemy }, 600, safe), false, "stops")
	local endLine = printed("engage-end why=creeps")
	T.ok(endLine ~= nil and string.find(endLine, "hit=yes hits=2", 1, true) ~= nil, tostring(endLine))
end)

-- Game 105: the walk to a hero behind his creeps brought 3 of them within 800 of the bot and ended the engage.
T.test("wave-won engage: the creeps by the target at the start do not end it, a new wave does (game 105)", function()
	local bot, Engage, enemy, creeps = setup()
	bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	local enemyCreeps = {}
	for i = 1, 3 do
		enemyCreeps[i] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = enemy:GetLocation() + T.stub.Vector(200, i * 50, 0),
			hero = false,
		})
	end
	local nearTarget = { enemyCreeps[1], enemyCreeps[2], enemyCreeps[3] }
	bot.GetNearbyLaneCreeps = function(_, _, enemy_)
		return enemy_ and nearTarget or {}
	end
	-- The laning mode's list (800 from the bot) holds none of them: the start gate passes.
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	local line = printed("engage why=wave-won")
	T.ok(line ~= nil and string.find(line, "targetCreeps=3", 1, true) ~= nil, tostring(line))
	-- The bot walked in: the 3 creeps by him are now within 800 of the bot too.
	T.eq(Engage.Think(bot, creeps, nearTarget, { enemy }, 600, safe), true, "goes on")
	T.eq(printed("engage-end"), nil, "no why=wave end")
	-- Two of them die, then a new wave of 3 comes: 1 to 4.
	nearTarget = { enemyCreeps[1] }
	T.eq(Engage.Think(bot, creeps, nearTarget, { enemy }, 600, safe), true, "goes on")
	for i = 1, 3 do
		nearTarget[#nearTarget + 1] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = enemy:GetLocation() + T.stub.Vector(300, i * 50, 0),
			hero = false,
		})
	end
	T.eq(Engage.Think(bot, creeps, nearTarget, { enemy }, 600, safe), false, "a new wave: stops")
	local endLine = printed("engage-end why=wave")
	T.ok(endLine ~= nil and string.find(endLine, "enemyCreeps=4 start=3 low=1", 1, true) ~= nil, tostring(endLine))
end)

T.test("wave-won engage: no release on the target reads hit=no", function()
	local bot, Engage, enemy, creeps = setup()
	bot.GetLastAttackTime = function()
		return 150
	end
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), true, "engages")
	Engage.Watch(bot)
	local endLine = printed("engage-end why=mode")
	T.ok(endLine ~= nil and string.find(endLine, "hit=no hits=0", 1, true) ~= nil, tostring(endLine))
end)
