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
	Stub.time = Stub.time + 1
	dominated = false
	counted = {}
	Fu.GetEnemiesAroundAncient(GetBot(), 3200, counted)
	T.ok(string.find(counted[1], ":x2", 1, true) == nil, "a free creep is not marked: " .. counted[1])
end)
