-- bots/lib/systems/lane_phase_rules.lua and lane_phase.lua (#352): the laning-phase flag comes from the bot's lane T1s
-- and a 15:00 backstop (maintainer decision 2026-12-29), not from which branch the laning desire took; Earth Spirit's stones are no threat to our Ancient; the desire-zero log prints
-- on a change of reason, at most every 4s.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ team = TEAM_DIRE, time = 30 })
	return require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")
end

T.test("lane phase: until a T1 of the bot's lane falls, ours or theirs, at most to 15:00 (Q16)", function()
	local R = rules()
	T.eq(R.Phase(-30, true, true), false, "before the horn: false, as before #352")
	T.eq(select(2, R.Phase(-30, true, true)), "pre-horn")
	T.eq(R.Phase(0, true, true), true, "the horn")
	T.eq(R.Phase(601, true, true), true, "past 10:00 (the old clock end) while both T1s stand")
	T.eq(R.Phase(900, true, true), true, "15:00 itself")
	local on, why = R.Phase(901, true, true)
	T.eq(on, false, "after 15:00")
	T.eq(why, "backstop")
	local _, whyOurs, sideOurs = R.Phase(663, false, true)
	T.eq(whyOurs, "t1-fell", "game 306-313: the first T1 fell at 11:03")
	T.eq(sideOurs, "ours")
	T.eq(select(3, R.Phase(400, true, false)), "theirs", "their T1 down early: over at 6:40, no clock wait")
	T.eq(select(3, R.Phase(800, false, false)), "both")
	T.eq(R.Phase(100, true, true), true, "no level rule: the phase does not read the level at all")
end)

T.test("lane phase: Or takes the bot's flag, else the old clock rule", function()
	local R = rules()
	T.eq(R.Or(true, false), true, "flag on at 11:00 beats the 10:00 clock")
	T.eq(R.Or(false, true), false, "flag off at 6:00 (a T1 fell) beats the clock")
	T.eq(R.Or(nil, true), true, "no flag: the clock")
	T.eq(R.Or(nil, false), false)
end)

-- The stub's lane T1 of the given team (GetTower reads Stub.towers).
local function t1(team, towerId, alive)
	local tower = Stub.newUnit({ name = "npc_dota_tower", team = team, hero = false, alive = alive })
	Stub.towers[team][towerId] = tower
	return tower
end

T.test(
	"lane phase: LanePhase.On reads the bot's lane T1s at most once a second, latches and logs the end once",
	function()
		Stub.reset({ team = TEAM_DIRE, time = 300 })
		local Phase = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
		local bot = GetBot()
		local ours = t1(TEAM_DIRE, TOWER_TOP_1, true)
		t1(TEAM_RADIANT, TOWER_TOP_1, true)
		T.eq(Phase.On(bot, LANE_TOP), true, "5:00, both top T1s up")
		ours._alive = false
		Stub.time = 300.5
		T.eq(Phase.On(bot, LANE_TOP), true, "within the second: the kept answer, no tower read")
		local before = #Stub.printed
		Stub.time = 301.2
		T.eq(Phase.On(bot, LANE_TOP), false, "our top T1 fell: over")
		T.eq(#Stub.printed - before, 1, "one line")
		local line = Stub.printed[#Stub.printed]
		T.ok(string.find(line, "[SHy-LANE] t=301 ", 1, true) ~= nil, line)
		T.ok(string.find(line, " laning-end why=t1-fell lane=top t1=ours lvl=", 1, true) ~= nil, line)
		ours._alive = true
		Stub.time = 305
		T.eq(Phase.On(bot, LANE_TOP), false, "latched: stays over")
		T.eq(#Stub.printed - before, 1, "and no second line")
	end
)

T.test("lane phase: another lane's T1 does not end it; the backstop does; no lane: backstop only", function()
	Stub.reset({ team = TEAM_RADIANT, time = 600 })
	local Phase = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
	local bot = GetBot()
	t1(TEAM_RADIANT, TOWER_BOT_1, true)
	t1(TEAM_DIRE, TOWER_BOT_1, true)
	t1(TEAM_RADIANT, TOWER_MID_1, false)
	T.eq(Phase.On(bot, LANE_BOT), true, "10:00, mid T1 down, the bot's bot lane intact")
	Stub.time = 901
	T.eq(Phase.On(bot, LANE_BOT), false, "15:01: backstop")
	T.ok(string.find(Stub.printed[#Stub.printed], " laning-end why=backstop lane=bot t1=up ", 1, true) ~= nil)
	Stub.reset({ team = TEAM_RADIANT, time = 700 })
	local again = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
	local other = GetBot()
	other._coverLane = nil
	T.eq(again.On(other, 99), true, "no lane T1 to read: on until the backstop")
end)

T.test("lane phase: before the horn it is off but not latched", function()
	Stub.reset({ team = TEAM_DIRE, time = -20 })
	local Phase = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
	local bot = GetBot()
	t1(TEAM_DIRE, TOWER_MID_1, true)
	t1(TEAM_RADIANT, TOWER_MID_1, true)
	T.eq(Phase.On(bot, LANE_MID), false, "pre-horn")
	T.eq(#Stub.printed, 0, "no laning-end line")
	Stub.time = 2
	T.eq(Phase.On(bot, LANE_MID), true, "the horn turns it on")
end)

-- Dazzle's Nothl Projection runs the bot scripts on a second Dazzle (games 326 t=989, 327 t=1312: a second laning-end).
local function laningEndLines()
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, " laning-end ", 1, true) ~= nil then
			n = n + 1
		end
	end
	return n
end

T.test("lane phase: a second unit of the player (Nothl Projection) mirrors the team member, one laning-end", function()
	Stub.reset({ team = TEAM_RADIANT, time = 880, hero = "npc_dota_hero_dazzle" })
	local Phase = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
	local bot = GetBot()
	bot._coverLane = LANE_TOP -- the laning mode's SetLane on the real Dazzle
	t1(TEAM_RADIANT, TOWER_TOP_1, true)
	t1(TEAM_DIRE, TOWER_TOP_1, true)
	T.eq(Phase.On(bot, LANE_TOP), true, "14:40, the real Dazzle")
	local spirit = Stub.newUnit({ name = "npc_dota_hero_dazzle", team = TEAM_RADIANT, pid = bot:GetPlayerID() })
	spirit._coverLane = LANE_MID
	Stub.time = 880.5
	T.eq(Phase.On(spirit, LANE_MID), true, "the spirit gets the real Dazzle's answer")
	T.eq(spirit._lanePhase.at, 880.5, "the spirit's own check waits a second")
	T.eq(bot._lanePhase.at, 880, "the real Dazzle's state is not reset (its kept answer is used)")
	Stub.time = 901
	T.eq(Phase.On(spirit, LANE_MID), false, "15:01, asked by the spirit first: over")
	T.eq(laningEndLines(), 1, "one line")
	local line = Stub.printed[#Stub.printed]
	T.ok(
		string.find(line, " dazzle laning-end why=backstop lane=top ", 1, true) ~= nil,
		"the real Dazzle's lane: " .. line
	)
	T.eq(bot._lanePhase.over, true, "the real Dazzle's phase latched")
	T.ok(spirit._lanePhase.over == nil, "the spirit keeps no phase of its own")
	T.eq(Phase.On(bot, LANE_TOP), false, "the real Dazzle: over")
	Stub.time = 903
	T.eq(Phase.On(spirit, LANE_MID), false, "the spirit again, later")
	T.eq(laningEndLines(), 1, "still one line")
end)

T.test("lane phase: a unit with no team member of its player keeps its own phase", function()
	Stub.reset({ team = TEAM_RADIANT, time = 901 })
	local Phase = require(GetScriptDirectory() .. "/lib/systems/lane_phase")
	local stray = Stub.newUnit({ name = "npc_dota_hero_dazzle", team = TEAM_RADIANT, pid = 99 })
	T.eq(Phase.On(stray, 99), false, "backstop")
	T.eq(laningEndLines(), 1, "its own line, as before")
end)

T.test("lane phase: the override laning file no longer sets the flag (one rule for every hero)", function()
	local src = T.read("bots/lib/systems/override_generic/mode_laning_generic.lua")
	T.ok(string.find(src, "isInLanePhase = ", 1, true) == nil, "no assignment left")
	T.ok(string.find(src, "if bot.isInLanePhase then\n\t\treturn 0.228", 1, true) ~= nil, "phase floor 0.228")
	local laning = T.read("bots/mode_laning_generic.lua")
	T.ok(string.find(laning, "if bot.isInLanePhase then\n\t\tif Fu.IsCore(bot)", 1, true) ~= nil, "desire follows")
end)

T.test("lane phase: the routed rules follow the bot's flag past 10:00 and before it", function()
	Stub.reset({ team = TEAM_DIRE, time = 700 })
	local Farm = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	local camp = { type = "large", level = 9, hp = 1, now = 700, dist = 900, laneCreeps = 0 }
	T.eq(select(2, Farm.CampAllowed(camp)), "ok", "no flag at 11:40: the clock, as before")
	camp.lanePhase = true
	T.eq(select(2, Farm.CampAllowed(camp)), "lane-type", "flag on at 11:40: laning-phase camp limits")
	camp.now, camp.lanePhase = 400, false
	T.eq(select(2, Farm.CampAllowed(camp)), "ok", "flag off at 6:40 (a T1 fell): no limits")
	local Stack = require(GetScriptDirectory() .. "/lib/systems/stack_rules")
	T.eq(Stack.AbortForPartner(12 * 60, true, 0.3, 3, true), true, "12:00 in the phase: abort for the core")
	T.eq(Stack.AbortForPartner(8 * 60, true, 0.3, 3, false), false, "8:00 after it: go on")
	T.eq(select(2, Stack.CampOk({ ourSide = true, type = "ancient", time = 700, lanePhase = true })), "ancient-early")
	local Harass = require(GetScriptDirectory() .. "/lib/systems/lane_harass_rules")
	T.eq(Harass.HoldDesire(0.45, 700, 0.8, true), Harass.ENGAGE_HOLD_DESIRE, "engage hold at 11:40 in the phase")
	T.eq(Harass.HoldDesire(0.45, 200, 0.8, false), nil, "no hold after the phase")
	local NoWave = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave_rules")
	local hold = { active = false, start = true, towerUp = true, fresh = 0, time = 700, lanePhase = true }
	T.eq(NoWave.Hold(hold), "start", "tower hold at 11:40 in the phase")
	local Evasive = require(GetScriptDirectory() .. "/lib/systems/lane_evasive_hold_rules")
	T.ok(select(2, Evasive.Lift({ raw = 0.3, time = 700, lanePhase = true })) ~= "time", "evasive hold not cut")
	T.eq(select(2, Evasive.Lift({ raw = 0.3, time = 300, lanePhase = false })), "time", "cut after the phase")
	local Sniper = require(GetScriptDirectory() .. "/lib/systems/sniper_lane_shrapnel_rules")
	T.ok(Sniper.Block({ time = 700, laning = true, lanePhase = true }) ~= "time", "lane Shrapnel not cut at 11:40")
	local Pull = require(GetScriptDirectory() .. "/lib/systems/lane_pull_rules")
	T.eq(select(2, Pull.CanStart({ pos = 5, time = 300, lanePhase = false })), "too-late", "pull: after the phase")
	local Outpost = require(GetScriptDirectory() .. "/lib/systems/outpost_laning_log_rules")
	T.eq(Outpost.ShouldLog({}, 700, "tower-retreat", 0.6, true), true, "outpost line at 11:40 in the phase")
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
	local flagAt =
		string.find(body, 'bot.isInLanePhase = require(GetScriptDirectory() .. "/lib/systems/lane_phase").On(', 1, true)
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
