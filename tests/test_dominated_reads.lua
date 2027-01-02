-- #14: no unit has modifier_dominated; a creep a hero controls reads IsDominated() (docs/BOT_API_RUNTIME.md). The
-- places that asked for the modifier ask the unit instead, or lost a read that could never match.
local T = ...
local Stub = T.stub

T.test("dominated reads: nothing but the special-unit rule still asks for modifier_dominated", function()
	-- bots/lib/hero/special_units.lua is PR 701's (its own test); every other file is clean.
	local left = {}
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		if path ~= "bots/lib/hero/special_units.lua" then
			if string.find(T.read(path), 'HasModifier("modifier_dominated")', 1, true) ~= nil then
				left[#left + 1] = path
			end
		end
	end
	T.eq(table.concat(left, ","), "", "files that still read a modifier no unit has")
end)

T.test("dominated reads: a creep an enemy hero controls counts twice near the Ancient, a free creep once", function()
	Stub.reset({ team = TEAM_DIRE, time = 30 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local ancient = GetAncient(TEAM_DIRE):GetLocation()
	local creep = Stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = TEAM_RADIANT,
		loc = ancient + Vector(-2000, -1500, 0),
		hero = false,
	})
	creep.IsCreep = function()
		return true
	end
	local dominated = false
	creep.IsDominated = function()
		return dominated
	end
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[#radiant + 1] = creep
	local free = Fu.GetEnemiesAroundAncient(GetBot(), 3200)
	T.ok(free > 0, "a free creep counts: " .. tostring(free))
	-- The unit lists are kept for a frame.
	Stub.time = Stub.time + 1
	dominated = true
	local counted = {}
	T.eq(
		Fu.GetEnemiesAroundAncient(GetBot(), 3200, counted),
		free + 1,
		"a controlled one counts once more, like an ancient"
	)
	T.eq(#counted, 1, "one unit in the detail: " .. table.concat(counted, ","))
	T.ok(
		string.find(counted[1], "creep_goodguys_melee@2500:x2", 1, true) ~= nil,
		"marked as counted twice: " .. counted[1]
	)
	-- The note for a log line: the score, the score as it was before, and whether the doubling decides.
	Stub.time = Stub.time + 1
	local note = Fu.ControlledCreepThreat(ancient, 3200, free)
	T.eq(
		note,
		string.format(
			"threat=%.1f old=%.1f limit=%s x2=1 flipped=yes counted=creep_goodguys_melee@2500:x2",
			free + 1,
			free,
			tostring(free)
		)
	)
	Stub.time = Stub.time + 1
	T.ok(
		string.find(Fu.ControlledCreepThreat(ancient, 3200, free + 5), " flipped=no ", 1, true) ~= nil,
		"under the limit either way: not flipped"
	)
	-- An ancient creep counted twice before too: it is no controlled creep, and the note has nothing to say.
	Stub.time = Stub.time + 1
	dominated = false
	creep.IsAncientCreep = function()
		return true
	end
	T.eq(Fu.ControlledCreepThreat(ancient, 3200, free), nil, "no note without a hero-controlled creep")
	creep.IsAncientCreep = function()
		return false
	end
	dominated = true
	Stub.time = Stub.time + 1
	dominated = false
	counted = {}
	Fu.GetEnemiesAroundAncient(GetBot(), 3200, counted)
	T.ok(string.find(counted[1], ":x2", 1, true) == nil, "a free creep is not marked: " .. counted[1])
end)

T.test("dominated reads: the buyback and the Roshan call-off print the controlled creep behind them", function()
	local usage = T.read("bots/ability_item_usage_generic.lua")
	T.ok(string.find(usage, "[SHy-BUYBACK] t=%.0f %s controlled-creep what=buyback %s", 1, true) ~= nil)
	T.ok(string.find(usage, "Fu.ControlledCreepThreat(ancient:GetLocation(), 1500, 1)", 1, true) ~= nil)
	local roshan = T.read("bots/mode_roshan_generic.lua")
	T.ok(string.find(roshan, "[SHy-ROSH] t=%.0f %s controlled-creep what=call-off %s", 1, true) ~= nil)
	T.ok(
		string.find(roshan, "Fu.ControlledCreepThreat(GetAncient(bot:GetTeam()):GetLocation(), 2000, 2)", 1, true)
			~= nil
	)
end)
