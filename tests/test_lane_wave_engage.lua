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
	-- One creep left: ends, with the cooldown.
	T.eq(Engage.Think(bot, { creeps[1] }, {}, { enemy }, 600, safe), false, "stops")
	local endLine = printed("engage-end why=creeps")
	T.ok(endLine ~= nil, "engage-end why=creeps")
	T.eq(bot._waveEngage, nil, "state cleared")
	T.eq(Engage.Think(bot, creeps, {}, { enemy }, 600, safe), false, "no new engage within the cooldown")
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
