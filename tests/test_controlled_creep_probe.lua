-- bots/lib/systems/controlled_creep_probe.lua (#14): what a bot writes down about a creep another hero controls.
-- Log only and off unless Customize.Controlled_Creep_Probe = true (a test-only line in an exported copy).
local T = ...
local Stub = T.stub

local MODULE = "/lib/systems/controlled_creep_probe"

local function lines(pattern)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- A non-hero enemy unit without Life Stealer's abilities (the stub gives a unit any ability it is asked for).
local function creep(name, x, y, props)
	props = props or {}
	local unit = Stub.newUnit({
		name = name,
		team = props.team or GetOpposingTeam(),
		loc = Vector(x, y, 0),
		pid = props.pid,
		hero = false,
	})
	unit.GetAbilityByName = function(_, ability)
		return props.ability == ability and {} or nil
	end
	if props.modifier ~= nil then
		unit.HasModifier = function(_, modifier)
			return modifier == props.modifier
		end
	end
	if props.dominated then
		unit.IsDominated = function()
			return true
		end
	end
	return unit
end

-- Lich watches at 0, 0; s.enemies / s.allies / s.neutrals are added to the engine's lists. on: the switch.
local function scene(on)
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
	bot._loc = Vector(0, 0, 0)
	local s = { bot = bot, enemies = {}, allies = {}, neutrals = {} }
	local settings = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
	s.settings, s.was = settings, settings.Controlled_Creep_Probe
	settings.Controlled_Creep_Probe = on
	local listUnits = GetUnitList
	GetUnitList = function(listType)
		local extra = listType == UNIT_LIST_ENEMIES and s.enemies
			or listType == UNIT_LIST_ALLIES and s.allies
			or listType == UNIT_LIST_NEUTRAL_CREEPS and s.neutrals
			or nil
		local units = listType == UNIT_LIST_NEUTRAL_CREEPS and {} or listUnits(listType)
		for _, unit in ipairs(extra or {}) do
			units[#units + 1] = unit
		end
		return units
	end
	s.Probe = require(GetScriptDirectory() .. MODULE)
	s.Probe.Reset()
	return s
end

local function done(s)
	s.settings.Controlled_Creep_Probe = s.was
end

T.test("controlled creep probe: off by default, nothing is printed (#14)", function()
	local s = scene(nil)
	s.enemies = { creep("npc_dota_neutral_alpha_wolf", 200, 0, { pid = 16, modifier = "modifier_dominated" }) }
	T.eq(s.Probe.On(), false, "the switch is off unless the settings say true")
	s.Probe.Tick(s.bot)
	s.Probe.OnCast({ spell = "enchantress_enchant", team = GetOpposingTeam(), location = Vector(200, 0, 0) })
	Stub.time = Stub.time + 1
	s.Probe.Tick(s.bot)
	T.eq(#lines("[SHy-CTRLCREEP]"), 0, "no line")
	done(s)
	local text = T.read("bots/customize/general.lua")
	T.eq(string.find(text, "Controlled_Creep_Probe", 1, true), nil, "the shipped settings do not turn it on")
end)

T.test("controlled creep probe: a unit with a handle gets a line, a plain lane creep none (#14)", function()
	local s = scene(true)
	s.enemies = {
		creep("npc_dota_creep_badguys_melee", 300, 0),
		creep("npc_dota_neutral_alpha_wolf", 200, 0, { pid = 16, modifier = "modifier_enchantress_enchant" }),
		creep("npc_dota_neutral_centaur_khan", 250, 0, { dominated = true }),
		creep("npc_dota_creep_goodguys_melee", 400, 0, { ability = "life_stealer_consume" }),
		creep("npc_dota_lycan_wolf3", 500, 0),
	}
	s.allies = { creep("npc_dota_neutral_ogre_magi", -200, 0, { team = GetTeam(), pid = 11 }) }
	s.Probe.Tick(s.bot)
	T.eq(#lines("probe=on"), 1, "the switch is announced once")
	local units = lines(" unit why=")
	T.eq(#units, 5, "five units have something to tell them by: " .. table.concat(units, " || "))
	T.eq(#lines("name=creep_badguys_melee"), 0, "the plain lane creep has nothing")
	local wolf = lines("name=neutral_alpha_wolf")[1] or ""
	T.ok(string.find(wolf, "why=flag list=enemy", 1, true) ~= nil, wolf)
	T.ok(string.find(wolf, " pid=16 ", 1, true) ~= nil, wolf)
	T.ok(string.find(wolf, " has=enchantress_enchant ", 1, true) ~= nil, wolf)
	T.ok(string.find(wolf, " dominated=no ", 1, true) ~= nil, wolf)
	T.ok(string.find(wolf, " at=200,0 dist=200 ", 1, true) ~= nil, wolf)
	local khan = lines("name=neutral_centaur_khan")[1] or ""
	T.ok(string.find(khan, " dominated=yes has=- ", 1, true) ~= nil, khan)
	local host = lines("name=creep_goodguys_melee")[1] or ""
	T.ok(string.find(host, " consume=yes control=no ", 1, true) ~= nil, host)
	local summon = lines("name=lycan_wolf3")[1] or ""
	T.ok(string.find(summon, "why=summon list=enemy", 1, true) ~= nil, summon)
	local own = lines("name=neutral_ogre_magi")[1] or ""
	T.ok(string.find(own, "why=flag list=ally", 1, true) ~= nil, "the owner's side of a creep: " .. own)
	-- One look per half second for the whole team, and the same content three times at most.
	s.Probe.Tick(GetTeamMember(2))
	T.eq(#lines(" unit why="), 5, "a second bot on the same tick does not look again")
	for _ = 1, 10 do
		Stub.time = Stub.time + 3
		s.Probe.Tick(s.bot)
	end
	T.eq(#lines("name=neutral_alpha_wolf"), s.Probe.SAME_LINES, "the same content stops after three lines")
	done(s)
end)

T.test("controlled creep probe: after a cast every unit near the spot is printed, whatever it shows (#14)", function()
	local s = scene(true)
	s.Probe.Listen()
	s.enemies = { creep("npc_dota_creep_badguys_melee", 1000, 0), creep("npc_dota_creep_badguys_ranged", 3000, 0) }
	s.neutrals = { creep("npc_dota_neutral_kobold", 1100, 100, { team = 4 }) }
	s.Probe.Tick(s.bot)
	T.eq(#lines(" unit why="), 0, "nothing to tell these by")
	s.Probe.OnCast({
		spell = "chen_holy_persuasion",
		heroName = "npc_dota_hero_chen",
		team = GetOpposingTeam(),
		location = Vector(1050, 0, 0),
	})
	T.eq(#lines("chen cast spell=chen_holy_persuasion side=enemy at=1050,0"), 1, table.concat(Stub.printed, " || "))
	s.Probe.OnCast({ spell = "lich_frost_nova", team = GetOpposingTeam(), location = Vector(3000, 0, 0) })
	T.eq(#lines(" cast spell="), 1, "another spell is no cast of this probe")
	Stub.time = Stub.time + 1
	s.Probe.Tick(s.bot)
	local near = lines("why=cast:chen_holy_persuasion")
	T.eq(#near, 2, "the lane creep and the neutral next to the spot: " .. table.concat(near, " || "))
	T.eq(#lines("list=neutral name=neutral_kobold"), 1, "a neutral is printed next to a cast")
	T.eq(#lines("name=creep_badguys_ranged"), 0, "the creep far from the spot is not")
	-- The watch ends.
	s.enemies[#s.enemies + 1] = creep("npc_dota_creep_badguys_flagbearer", 1000, 50)
	Stub.time = Stub.time + s.Probe.WATCH_FOR + 1
	s.Probe.Tick(s.bot)
	T.eq(#lines("name=creep_badguys_flagbearer"), 0, "no line after the watch ended")
	done(s)
end)

T.test("controlled creep probe: the item think calls it (#14)", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		string.find(
			src,
			'pcall(require(GetScriptDirectory() .. "/lib/systems/controlled_creep_probe").Tick, bot)',
			1,
			true
		) ~= nil,
		"ItemUsageThink ticks the probe"
	)
end)
