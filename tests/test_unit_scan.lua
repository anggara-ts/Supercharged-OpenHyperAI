-- bots/lib/systems/unit_scan.lua and its users (#486): the hero lists that stand in for GetUnitList(UNIT_LIST_ALL)
-- where only heroes count. Measured against the old code with the A/B harness on #486 (games 254 and 255).
local T = ...
local Trace = assert(loadfile("tests/decision_trace.lua"))()

local function setup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lich", slot = 2, time = 1500 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	return Fu, Fu.UnitScan, bot
end

-- Counts GetUnitList calls by list type.
local function watchLists()
	local stubList = GetUnitList
	local calls = {}
	GetUnitList = function(listType)
		calls[listType] = (calls[listType] or 0) + 1
		return stubList(listType)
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

T.test("unit scan: the hero list has a hero across the map and is asked once per frame", function()
	local _, UnitScan = setup()
	local far = T.stub.teams[TEAM_DIRE][5]
	far._loc = Vector(7000, 7000, 0)
	local calls = watchLists()
	T.ok(has(UnitScan.Heroes(), far), "a hero 9900 away")
	T.eq(#UnitScan.Heroes(), 10, "all ten heroes")
	T.eq(calls[UNIT_LIST_ALL], nil, "no full list")
	T.eq(calls[UNIT_LIST_ENEMY_HEROES], 1, "one ask in the frame")
	T.stub.time = T.stub.time + 1 / 30
	UnitScan.Heroes()
	T.eq(calls[UNIT_LIST_ENEMY_HEROES], 2, "a new frame asks again")
end)

T.test("unit scan: we-are-stronger walks the hero lists, not every unit", function()
	local Fu = setup()
	local calls = watchLists()
	Fu.WeAreStronger(GetBot(), 2500)
	T.eq(calls[UNIT_LIST_ALL], nil, "no full list")
	T.ok((calls[UNIT_LIST_ENEMY_HEROES] or 0) >= 1, "the enemy hero list")
end)

T.test("unit scan: retreat walks the heroes only when no hero of the game makes a summon that counts", function()
	local _, UnitScan, bot = setup()
	local calls = watchLists()
	UnitScan.ForRetreat(bot)
	T.eq(printed("source retreat=heroes"), 1, "the picks are read on the first ask")
	T.eq(calls[UNIT_LIST_ALL], nil, "heroes only")
	UnitScan.ForRetreat(bot)
	T.eq(printed("source retreat="), 1, "said once")

	_, UnitScan, bot = setup()
	T.stub.teams[TEAM_DIRE][3]._name = "npc_dota_hero_warlock"
	calls = watchLists()
	UnitScan.ForRetreat(bot)
	T.eq(printed("source retreat=all"), 1, "Warlock plays")
	T.eq(calls[UNIT_LIST_ALL], 1, "the full list")
end)

T.test("unit scan: retreat keeps the full list while a pick is unknown, and looks again later", function()
	local _, UnitScan, bot = setup()
	local unknown = T.stub.teams[TEAM_DIRE][4]
	local name = unknown._name
	unknown._name = ""
	local calls = watchLists()
	UnitScan.ForRetreat(bot)
	T.eq(calls[UNIT_LIST_ALL], 1, "the full list until the heroes are known")
	T.eq(printed("source retreat="), 0, "nothing to say yet")
	unknown._name = name
	T.stub.time = T.stub.time + 3
	UnitScan.ForRetreat(bot)
	T.eq(printed("source retreat=heroes"), 1, "known")
	T.eq(calls[UNIT_LIST_ALL], 1, "heroes only from then on")
end)

T.test("unit scan: farm looks for Lone Druid only for his bear", function()
	local source = T.read("bots/mode_farm_generic.lua")
	T.ok(
		string.find(
			source,
			'local loneDruid = bot:GetUnitName() == "npc_dota_hero_lone_druid_bear" and Fu.CheckLoneDruid() or {}',
			1,
			true
		),
		"only the bear calls Fu.CheckLoneDruid"
	)
end)

-- Enemy summons and illusions around the bot, all on it, for the lists of the running game.
local function army()
	local units = {}
	local function add(name, amount, x, props)
		for i = 1, amount do
			local unit = T.stub.newUnit({
				name = name,
				team = TEAM_DIRE,
				loc = Vector(x, 60 * i, 0),
				pid = props and props.pid,
			})
			if props then
				unit.IsIllusion = function()
					return true
				end
			end
			units[#units + 1] = unit
		end
	end
	add("npc_dota_hero_sven", 4, 300, { pid = 15 })
	add("npc_dota_broodmother_spiderling", 5, -300, nil)
	add("npc_dota_eidolon", 3, 500, nil)
	add("npc_dota_warlock_golem", 2, -500, nil)
	add("npc_dota_creep_badguys_melee", 4, 200, nil)
	return units
end

T.test("unit scan: with an army on the bot, retreat weighs each kind of unit once", function()
	local weighed = 0
	local result = Trace.run(T.stub, {
		scenario = "both",
		frames = 3,
		heroes = { "hero_lich" },
		before = function(Fu)
			local bot = GetBot()
			-- Nothing here kills a bot with this much HP, so every unit is looked at: 14 of them, 4 kinds.
			bot._hp, bot._maxHp = 100000, 100000
			local units, asked = army(), GetUnitList
			GetUnitList = function(listType)
				local list = asked(listType)
				for _, unit in ipairs(units) do
					if
						listType == UNIT_LIST_ALL
						or listType == UNIT_LIST_ENEMIES
						or listType == UNIT_LIST_ENEMY_HEROES and unit:IsHero()
					then
						list[#list + 1] = unit
					end
				end
				return list
			end
			local sameType = Fu.GetSameUnitType
			Fu.GetSameUnitType = function(...)
				weighed = weighed + 1
				return sameType(...)
			end
		end,
	})
	T.eq(#result.problems, 0, "every script loads: " .. tostring(result.problems[1]))
	T.ok(weighed > 0, "the rule ran")
	T.ok(weighed <= 4 * result.botFrames, weighed .. " times in " .. result.botFrames .. " bot frames")
end)
