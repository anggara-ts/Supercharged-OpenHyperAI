-- bots/lib/hero/special_units.lua, the rule for a creep another hero controls (#14). What a bot reads on such a
-- creep was probed in three all-bot games (2027-01-02, issue 14): a Helm of the Dominator, Enchant or Holy Persuasion
-- creep reads IsDominated() true and its controller's player ID; Lifestealer's host (an enemy lane creep or a neutral
-- he took) reads his player ID and IsDominated() false; a hero's own summons read the owner's player ID and
-- IsDominated() false; modifier_dominated is on no unit.
local T = ...

local MODULE = "/lib/hero/special_units"

-- spec: name, x, pid, dominated, creep (default true), modifier
local function newUnit(spec)
	local unit = T.stub.newUnit({
		name = spec.name,
		team = GetOpposingTeam(),
		pid = spec.pid,
		loc = Vector(spec.x or 100, 0, 0),
		maxHp = 500,
		hp = 500,
		hero = false,
	})
	unit.IsDominated = function()
		return spec.dominated == true
	end
	unit.IsCreep = function()
		return spec.creep ~= false
	end
	if spec.modifier ~= nil then
		unit.HasModifier = function(_, name)
			return name == spec.modifier
		end
	end
	return unit
end

-- A fresh game with the bot at 0, 0 and the given units added to the enemy unit list. Returns the module, the bot
-- and the units.
local function scene(specs)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 900 })
	bot._loc = Vector(0, 0, 0)
	bot.GetAttackDamage = function()
		return 60
	end
	bot.GetAttackSpeed = function()
		return 1
	end
	local units = {}
	for index, spec in ipairs(specs) do
		units[index] = newUnit(spec)
	end
	local listUnits = GetUnitList
	GetUnitList = function(listType)
		local list = listUnits(listType)
		if listType == UNIT_LIST_ENEMIES then
			for index = 1, #units do
				list[#list + 1] = units[index]
			end
		end
		return list
	end
	return require(GetScriptDirectory() .. MODULE), bot, units
end

local function lines()
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, " special-unit-controlled ", 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- What GetDesire gives with no added unit: the answer a scene without a controlled creep in reach must keep.
local function baseline()
	local SpecialUnits, bot = scene({})
	local ok, desire = pcall(SpecialUnits.GetDesire, bot)
	T.ok(ok, "GetDesire runs with no added unit: " .. tostring(desire))
	return desire
end

local PLAIN_CREEP = { name = "npc_dota_creep_badguys_ranged", x = 400, pid = -1 }

-- name, the controlled creep, the why= of its line
local PICKED = {
	{
		"a Helm of the Dominator lane creep",
		{ name = "npc_dota_creep_badguys_melee", pid = 6, dominated = true },
		"dominated",
	},
	{
		"an Enchant neutral",
		{ name = "npc_dota_neutral_alpha_wolf", pid = 8, dominated = true },
		"dominated",
	},
	{
		"a Holy Persuasion neutral",
		{
			name = "npc_dota_neutral_centaur_khan",
			pid = 9,
			dominated = true,
			modifier = "modifier_chen_holy_persuasion",
		},
		"dominated",
	},
	{
		"Lifestealer's host, an enemy lane creep he took",
		{ name = "npc_dota_creep_badguys_melee", pid = 5, dominated = false },
		"host",
	},
	{
		"Lifestealer's host, a siege creep",
		{ name = "npc_dota_goodguys_siege", pid = 5, dominated = false },
		"host",
	},
	{
		"an enemy's summon a Helm took",
		{ name = "npc_dota_beastmaster_boar", pid = 6, dominated = true },
		"dominated",
	},
}

for _, case in ipairs(PICKED) do
	T.test("controlled creeps: the bot picks " .. case[1] .. " in attack range (#14)", function()
		local SpecialUnits, bot, units = scene({ PLAIN_CREEP, case[2] })
		T.eq(SpecialUnits.ControlledCreepKind(units[2], units[2]:GetUnitName()), case[3], "what the creep is told by")
		T.eq(SpecialUnits.ControlledCreepKind(units[1], units[1]:GetUnitName()), nil, "the plain creep beside it")
		local ok, desire = pcall(SpecialUnits.GetDesire, bot)
		T.ok(ok, "GetDesire runs: " .. tostring(desire))
		T.near(desire, 0.5, 0.001, "the desire of the controlled-creep rule")
		local found = lines()
		T.eq(#found, 1, "one line")
		T.ok(
			string.find(found[1], " lina special-unit-controlled why=" .. case[3] .. " name=", 1, true) ~= nil,
			found[1]
		)
		T.ok(string.find(found[1], " pid=" .. case[2].pid .. " owner=", 1, true) ~= nil, found[1])
		T.ok(string.find(found[1], " dist=100 range=", 1, true) ~= nil, found[1])
		T.ok(string.find(found[1], " hp=500/500", 1, true) ~= nil, found[1])
		-- the same creep again within 5 s: picked, not printed again
		T.stub.time = T.stub.time + 1
		local _, again = pcall(SpecialUnits.GetDesire, bot)
		T.near(again, 0.5, 0.001, "still picked a second later")
		T.eq(#lines(), 1, "no second line within 5 s")
		T.stub.time = T.stub.time + 5
		pcall(SpecialUnits.GetDesire, bot)
		T.eq(#lines(), 2, "a second line after 5 s")
	end)
end

T.test("controlled creeps: out of attack range the rule does not pick it (#14)", function()
	local empty = baseline()
	local SpecialUnits, bot = scene({
		{ name = "npc_dota_neutral_alpha_wolf", x = 1200, pid = 8, dominated = true },
		PLAIN_CREEP,
	})
	local ok, desire = pcall(SpecialUnits.GetDesire, bot)
	T.ok(ok, "GetDesire runs: " .. tostring(desire))
	T.eq(desire, empty, "a controlled creep 1200 away changes nothing")
	T.eq(#lines(), 0, "no line")
end)

T.test("controlled creeps: nobody's creeps and a hero's own summons are not controlled creeps (#14)", function()
	-- name, player ID, dominated, creep, modifier
	local others = {
		{ name = "npc_dota_creep_badguys_melee", pid = -1 },
		{ name = "npc_dota_creep_badguys_flagbearer_upgraded_mega", pid = -1 },
		{ name = "npc_dota_badguys_siege", pid = -1 },
		{ name = "npc_dota_neutral_black_dragon", pid = -1 },
		-- the owner's player ID, not dominated: treants, wolves, boars, eidolons, a zealot, an Ice Spire, a Nimbus
		{ name = "npc_dota_furion_treant", pid = 7 },
		{ name = "npc_dota_lycan_wolf4", pid = 6 },
		{ name = "npc_dota_beastmaster_boar", pid = 7 },
		{ name = "npc_dota_dire_eidolon", pid = 8 },
		{ name = "npc_dota_chen_zealot", pid = 9 },
		{ name = "npc_dota_lich_ice_spire", pid = 9, creep = false },
		{ name = "npc_dota_zeus_cloud", pid = 6, creep = false },
		-- the modifier the rule asked for before the probe: on no unit in a game, and no longer asked
		{ name = "npc_dota_furion_treant", pid = 7, modifier = "modifier_dominated" },
		-- the probe looked at creeps only: a unit that is no creep is not taken on IsDominated() alone
		{ name = "npc_dota_hero_axe", pid = 5, dominated = true, creep = false },
		{ name = "npc_dota_goodguys_tower1_mid", pid = -1, creep = false },
	}
	local SpecialUnits, _, units = scene(others)
	for index, unit in ipairs(units) do
		T.eq(
			SpecialUnits.ControlledCreepKind(unit, unit:GetUnitName()),
			nil,
			others[index].name .. " pid=" .. tostring(others[index].pid)
		)
	end
end)

T.test("controlled creeps: a wave of plain creeps in attack range gives no desire and no line (#14)", function()
	local empty = baseline()
	T.ok(empty < 0.5, "the scene alone stays under the rule's desire: " .. tostring(empty))
	local SpecialUnits, bot = scene({
		{ name = "npc_dota_creep_badguys_melee", x = 100, pid = -1 },
		{ name = "npc_dota_creep_badguys_ranged", x = 150, pid = -1 },
		{ name = "npc_dota_neutral_alpha_wolf", x = 200, pid = -1 },
	})
	local ok, desire = pcall(SpecialUnits.GetDesire, bot)
	T.ok(ok, "GetDesire runs: " .. tostring(desire))
	T.eq(desire, empty, "plain creeps change nothing")
	T.eq(#lines(), 0, "no line")
end)

T.test("controlled creeps: the rule no longer asks for modifier_dominated (#14)", function()
	local src = T.read("bots/lib/hero/special_units.lua")
	T.eq(string.find(src, 'HasModifier("modifier_dominated")', 1, true), nil, "no unit carries it")
	T.ok(string.find(src, "X.ControlledCreepKind(unit, unitName)", 1, true) ~= nil, "the rule asks the probed readings")
end)
