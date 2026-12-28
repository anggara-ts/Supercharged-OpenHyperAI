-- bots/lib/systems/lane_phase_rules.lua (#352): the laning-phase flag comes from the clock and the level, not from
-- which branch the laning desire took; Earth Spirit's stones are no threat to our Ancient; the desire-zero log prints
-- on a change of reason, at most every 4s.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ team = TEAM_DIRE, time = 30 })
	return require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")
end

T.test("lane phase: from the horn to 10:00, whatever the laning desire returned", function()
	local R = rules()
	T.eq(R.InLanePhase(-30), false, "before the horn: false, as before #352")
	T.eq(R.InLanePhase(0), true, "the horn")
	T.eq(R.InLanePhase(31), true, "game 107, 0:31")
	T.eq(R.InLanePhase(600), true, "10:00 itself")
	T.eq(R.InLanePhase(601), false, "after 10:00 (the flag's old end, also at a low level)")
end)

T.test("lane phase: the override heroes keep their own thresholds", function()
	local R = rules()
	local asked = 0
	local function networth(value)
		return function()
			asked = asked + 1
			return value
		end
	end
	T.eq(R.InOverrideLanePhase(-10, 1, networth(0)), false, "before the horn")
	T.eq(R.InOverrideLanePhase(5, 30, networth(0)), true, "the first 10s at any level")
	T.eq(R.InOverrideLanePhase(500, 7, networth(0)), true, "9:00 rule")
	T.eq(R.InOverrideLanePhase(700, 11, networth(0)), true, "12:00 rule")
	T.eq(asked, 0, "net worth not read while an earlier rule holds")
	T.eq(R.InOverrideLanePhase(800, 14, networth(9000)), true, "15:00 rule, poor cores")
	T.eq(R.InOverrideLanePhase(800, 14, networth(13000)), false, "15:00 rule, rich cores")
	T.eq(R.InOverrideLanePhase(901, 10, networth(0)), false, "after 15:00")
	T.eq(R.InOverrideLanePhase(500, 12, networth(20000)), false, "level 12 at 8:20 with rich cores")
end)

T.test("lane phase: an early return of the laning desire keeps the flag (source check)", function()
	local src = T.read("bots/mode_laning_generic.lua")
	local body = string.match(src, "\nfunction GetDesireRaw%(%)(.-)\nend\n")
	T.ok(body ~= nil, "GetDesireRaw found")
	local _, cleared = string.gsub(body, "isInLanePhase = false", "")
	local _, setTrue = string.gsub(body, "isInLanePhase = true", "")
	T.eq(cleared, 1, "only one branch clears the flag")
	local t2At = string.find(body, '"t2-gone"', 1, true)
	local clearAt = string.find(body, "isInLanePhase = false", 1, true)
	T.ok(t2At ~= nil and clearAt ~= nil and t2At < clearAt and clearAt - t2At < 400, "the enemy T2 of the lane gone")
	T.eq(setTrue, 0, "no branch sets it either: one assignment from the rules")
	local flagAt = string.find(body, "bot.isInLanePhase = LanePhase.InLanePhase", 1, true)
	-- The first return on a code line (a comment above may say "return").
	local firstReturn = string.find(body, "\n%s*return[ \n]")
	T.ok(flagAt ~= nil and firstReturn ~= nil and flagAt < firstReturn, "the flag is set before the first return")
end)

T.test("lane phase: Earth Spirit's stone is no threat to the Ancient, a creep is", function()
	Stub.reset({ team = TEAM_DIRE, time = 30 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local ancient = GetAncient(TEAM_DIRE):GetLocation()
	local stone = Stub.newUnit({
		name = "npc_dota_earth_spirit_stone",
		team = TEAM_RADIANT,
		loc = ancient + Vector(-2000, -1500, 0),
		hero = false,
	})
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[#radiant + 1] = stone
	T.eq(Fu.GetEnemiesAroundAncient(GetBot(), 3200), 0, "a stone 2500 from the Ancient adds nothing")
	Stub.time = Stub.time + 1
	local creep = Stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = TEAM_RADIANT,
		loc = ancient + Vector(-2000, -1500, 0),
		hero = false,
	})
	radiant[#radiant + 1] = creep
	local counted = {}
	T.ok(Fu.GetEnemiesAroundAncient(GetBot(), 3200, counted) > 0, "a creep there does")
	T.eq(#counted, 1, "detail lists only the creep: " .. table.concat(counted, ","))
	T.ok(string.find(counted[1] or "", "creep_goodguys_melee@2500", 1, true) ~= nil, counted[1] or "nil")
end)

T.test("lane phase: desire-zero prints on a change of reason, at most every 4s", function()
	local R = rules()
	local state = { why = nil, at = nil }
	T.eq(R.ZeroLogDue(state, nil, 10), false, "normal at the start: nothing")
	T.eq(R.ZeroLogDue(state, "ancient", 10), true, "first zero")
	state.why, state.at = "ancient", 10
	T.eq(R.ZeroLogDue(state, "ancient", 11), false, "same reason")
	T.eq(R.ZeroLogDue(state, "low-hp", 12), false, "a new reason within 4s waits")
	T.eq(R.ZeroLogDue(state, "low-hp", 14), true, "and prints after 4s")
	T.eq(R.ZeroLogDue(state, nil, 14), true, "back to normal prints too")
end)

T.test("lane phase: LogZero prints one line per change in the laning phase, none after it", function()
	local R = rules()
	local bot = GetBot()
	bot.isInLanePhase = true
	local before = #Stub.printed
	T.eq(
		R.LogZero(bot, "ancient", 0, function()
			return " threat=1.0"
		end),
		0,
		"returns the desire"
	)
	T.eq(R.LogZero(bot, "ancient", 0), 0, "again")
	T.eq(#Stub.printed - before, 1, "one line")
	local line = Stub.printed[#Stub.printed]
	T.ok(
		string.find(line, "[SHy-LANE] t=30 ", 1, true) ~= nil
			and string.find(line, "desire-zero why=ancient des=0.00 prev=- after=0 threat=1.0", 1, true) ~= nil,
		line
	)
	Stub.time = Stub.time + 5
	R.LogZero(bot, nil)
	T.ok(
		string.find(Stub.printed[#Stub.printed], "desire-back prev=ancient after=5", 1, true) ~= nil,
		Stub.printed[#Stub.printed]
	)
	bot.isInLanePhase = false
	Stub.time = Stub.time + 5
	local count = #Stub.printed
	R.LogZero(bot, "ancient", 0)
	T.eq(#Stub.printed, count, "no line once the laning phase is over")
	R.LogZero(bot, "phase-end", 0)
	T.eq(#Stub.printed, count + 1, "except the phase-end line")
end)
