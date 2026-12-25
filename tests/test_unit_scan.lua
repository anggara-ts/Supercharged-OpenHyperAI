-- bots/lib/systems/unit_scan.lua (#486): the hero lists that stand in for GetUnitList(UNIT_LIST_ALL). They must hold
-- the same heroes as the full list, map-wide, and no decision may change.
local T = ...
local Trace = assert(loadfile("tests/decision_trace.lua"))()

local function setup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lich", slot = 2, time = 1500 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	return Fu, Fu.UnitScan, bot
end

-- Counts GetUnitList calls by list type; change(listType, list) may alter what the scripts get.
local function watchLists(change)
	local stubList = GetUnitList
	local calls = {}
	GetUnitList = function(listType)
		calls[listType] = (calls[listType] or 0) + 1
		local list = stubList(listType)
		return change and change(listType, list) or list
	end
	return calls
end

local function has(list, wanted)
	for _, unit in ipairs(list) do
		if unit == wanted then
			return true
		end
	end
	return false
end

local function printed(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("unit scan: every switch off asks for the full list, as before", function()
	local _, UnitScan, bot = setup()
	local calls = watchLists()
	UnitScan.ForFight()
	UnitScan.ForRetreat()
	T.eq(calls[UNIT_LIST_ALL], 2, "the full list, twice")
	T.eq(calls[UNIT_LIST_ENEMY_HEROES], nil, "no hero list")
	T.eq(UnitScan.SkipLoneDruid(bot), false, "farm looks for Lone Druid")
end)

T.test("unit scan: the hero list has a hero across the map and is asked once per frame", function()
	local _, UnitScan = setup()
	local far = T.stub.teams[TEAM_DIRE][5]
	far._loc = Vector(7000, 7000, 0)
	UnitScan.switch.stronger = true
	local calls = watchLists()
	T.ok(has(UnitScan.ForFight(), far), "a hero 9900 away")
	T.eq(#UnitScan.ForFight(), 10, "all ten heroes")
	T.eq(calls[UNIT_LIST_ALL], nil, "no full list")
	T.eq(calls[UNIT_LIST_ENEMY_HEROES], 1, "one ask in the frame")
	T.stub.time = T.stub.time + 1 / 30
	UnitScan.ForFight()
	T.eq(calls[UNIT_LIST_ENEMY_HEROES], 2, "a new frame asks again")
end)

T.test("unit scan: retreat walks the heroes only when no hero of the game makes a summon that counts", function()
	local Fu, UnitScan, bot = setup()
	UnitScan.switch.retreat = true
	local calls = watchLists()
	UnitScan.ForRetreat()
	T.eq(calls[UNIT_LIST_ALL], 1, "the full list until the heroes are known")
	UnitScan.Tick(Fu, bot)
	T.eq(printed("source retreat=heroes"), 1, "known")
	calls[UNIT_LIST_ALL] = nil
	UnitScan.ForRetreat()
	T.eq(calls[UNIT_LIST_ALL], nil, "heroes only")

	Fu, UnitScan, bot = setup()
	T.stub.teams[TEAM_DIRE][3]._name = "npc_dota_hero_warlock"
	UnitScan.switch.retreat = true
	UnitScan.Tick(Fu, bot)
	T.eq(printed("source retreat=all"), 1, "Warlock plays")
	calls = watchLists()
	UnitScan.ForRetreat()
	T.eq(calls[UNIT_LIST_ALL], 1, "the full list")
end)

T.test("unit scan: a hero the hero lists do not have brings the old code back", function()
	local Fu, UnitScan, bot = setup()
	UnitScan.switch.stronger = true
	local calls = watchLists(function(listType, list)
		if listType == UNIT_LIST_ENEMY_HEROES then
			table.remove(list, 1)
		end
		return list
	end)
	UnitScan.Tick(Fu, bot)
	T.eq(printed("parity-failed what=hero-missing"), 1, "it is logged")
	calls[UNIT_LIST_ALL] = nil
	UnitScan.ForFight()
	T.eq(calls[UNIT_LIST_ALL], 1, "the full list again")
end)

T.test("unit scan: the check and the timing run and report without an error", function()
	local Fu, UnitScan, bot = setup()
	for _ = 1, 400 do
		T.stub.time = T.stub.time + 1
		UnitScan.Tick(Fu, bot)
	end
	T.eq(printed("unit_scan stopped"), 0, "no error")
	T.eq(printed("parity-failed"), 0, "the lists agree")
	T.eq(printed("[SHy-UNITS] t="), 3, "source, one parity line, one bench line")
	T.eq(printed("bench when="), 1, "the timing")
end)

T.test("unit scan: farm looks for Lone Druid only for his bear", function()
	local _, UnitScan, bot = setup()
	UnitScan.switch.druid = true
	T.eq(UnitScan.SkipLoneDruid(bot), true, "Lich does not need it")
	bot._name = "npc_dota_hero_lone_druid_bear"
	T.eq(UnitScan.SkipLoneDruid(bot), false, "the bear does")
end)

T.test("unit scan: no arm changes a decision", function()
	local function run(arm)
		return Trace.run(T.stub, {
			scenario = "both",
			frames = 4,
			heroes = { "hero_lich", "hero_zuus", "hero_sniper", "hero_furion", "hero_grimstroke" },
			arm = arm,
		})
	end
	local off = run("off")
	T.eq(#off.problems, 0, "every script loads: " .. tostring(off.problems[1]))
	for _, name in ipairs({ "druid", "stronger", "retreat", "all" }) do
		local arm = run("units." .. name)
		local out, same = Trace.compare(off.lines, arm.lines, off.calls, arm.calls, off.botFrames, arm.botFrames)
		T.ok(same, name .. ": " .. table.concat(out, " | ", 1, math.min(4, #out)))
		T.ok(
			(arm.calls["GetUnitList"] or 0) ~= (off.calls["GetUnitList"] or 0),
			name .. ": the switch reached the scripts"
		)
	end
end)
