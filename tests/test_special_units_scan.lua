-- bots/lib/hero/special_units.lua walks the enemy unit list once per call and keeps a short list for its rules
-- (#543). The short list may drop no unit a rule acts on. The decision trace's scenarios hold heroes only, so it says
-- nothing about that; these scenes put named units, lane creeps, dead units and creeps under a modifier into the
-- list, in three orders, and compare the call with the same call over every enemy unit (what the walks went over
-- before there was a short list).
local T = ...

local MODULE = "/lib/hero/special_units"

-- { unit name, x, y, hp, max hp, alive, modifier }. The bot stands at 0, 0; both teams' other heroes are far away.
-- botAttack = { damage, attacks a second } gives the bot an attack (the stub's is 0, and the rule for a dominated
-- creep asks for damage); picks = true: the old code must return a desire above 0, so the scene reaches its rule.
local SCENES = {
	{
		name = "lane creeps only",
		units = {
			{ "npc_dota_creep_badguys_melee", 300, 0 },
			{ "npc_dota_creep_badguys_ranged", 500, 100 },
			{ "npc_dota_creep_badguys_melee", 3000, 0 },
		},
	},
	{
		name = "a siege creep in a wave",
		units = {
			{ "npc_dota_creep_badguys_melee", 300, 0 },
			{ "npc_dota_badguys_siege", 400, 0 },
			{ "npc_dota_creep_badguys_ranged", 500, 100 },
		},
	},
	{
		name = "a Tombstone with zombies",
		units = {
			{ "npc_dota_unit_undying_zombie", 100, 0 },
			{ "npc_dota_unit_tombstone1", 300, 0, 12, 20 },
			{ "npc_dota_unit_undying_zombie_torso", 200, 100 },
			{ "npc_dota_creep_badguys_melee", 250, 50 },
		},
	},
	{
		name = "two Tombstones, the far one first",
		units = {
			{ "npc_dota_unit_tombstone2", 1200, 0, 20, 20 },
			{ "npc_dota_creep_badguys_melee", 250, 50 },
			{ "npc_dota_unit_tombstone1", 300, 0, 4, 20 },
		},
	},
	{
		name = "an observer and a sentry ward",
		units = {
			{ "npc_dota_creep_badguys_melee", 900, 0 },
			{ "npc_dota_sentry_wards", 500, 0, 200, 200 },
			{ "npc_dota_observer_wards", 200, 0, 200, 200 },
		},
	},
	{
		name = "a serpent ward ring around the bot",
		units = {
			{ "npc_dota_shadow_shaman_ward_1", 150, 0, 2, 2 },
			{ "npc_dota_shadow_shaman_ward_1", -150, 0, 2, 2 },
			{ "npc_dota_creep_badguys_melee", 400, 0 },
			{ "npc_dota_shadow_shaman_ward_1", 0, 150, 2, 2 },
			{ "npc_dota_shadow_shaman_ward_1", 0, -150, 2, 2 },
		},
	},
	{
		name = "a serpent ward ring around an ally",
		ally = { 700, 0 },
		units = {
			{ "npc_dota_shadow_shaman_ward_2", 850, 0, 2, 2 },
			{ "npc_dota_shadow_shaman_ward_2", 550, 0, 2, 2 },
			{ "npc_dota_shadow_shaman_ward_2", 700, 150, 2, 2 },
			{ "npc_dota_creep_badguys_ranged", 1000, 0 },
		},
	},
	{
		name = "a Nimbus, a healing ward and a banner",
		units = {
			{ "npc_dota_creep_badguys_melee", 200, 0 },
			{ "npc_dota_zeus_cloud", 400, 0, 8, 8 },
			{ "npc_dota_juggernaut_healing_ward", 300, 200, 1, 1 },
			{ "npc_dota_roshans_banner", 600, 0, 6, 6 },
		},
	},
	{
		name = "summons and a golem",
		units = {
			{ "npc_dota_lycan_wolf3", 200, 0, 100, 400 },
			{ "npc_dota_creep_badguys_melee", 250, 0 },
			{ "npc_dota_warlock_golem_1", 500, 0, 900, 1000 },
			{ "npc_dota_lone_druid_bear2", 700, 0, 200, 1500 },
		},
	},
	{
		name = "named units out of reach and a dead one near",
		units = {
			{ "npc_dota_unit_tombstone1", 5000, 0, 20, 20 },
			{ "npc_dota_phoenix_sun", 300, 0, 6, 6, false },
			{ "npc_dota_observer_wards", 4000, 0, 200, 200 },
			{ "npc_dota_creep_badguys_melee", 300, 0 },
		},
	},
	-- A rule that picks its unit by who controls it, not by its name (#14): the first short list dropped these
	-- units. The seventh field: "dominated" (Helm, Enchant, Holy Persuasion) or "host" (Infest).
	{
		name = "a dominated creep in attack range",
		botAttack = { 60, 1 },
		picks = true,
		units = {
			{ "npc_dota_creep_badguys_melee", 300, 0 },
			{ "npc_dota_neutral_alpha_wolf", 100, 0, 400, 400, true, "dominated" },
			{ "npc_dota_creep_badguys_ranged", 500, 100 },
		},
	},
	{
		name = "a neutral Lifestealer is inside, in attack range",
		botAttack = { 60, 1 },
		picks = true,
		units = {
			{ "npc_dota_neutral_centaur_khan", 100, 50, 900, 1100, true, "host" },
			{ "npc_dota_creep_badguys_melee", 300, 0 },
		},
	},
	{
		name = "a dominated creep out of attack range and one out of reach",
		botAttack = { 60, 1 },
		units = {
			{ "npc_dota_neutral_alpha_wolf", 900, 0, 400, 400, true, "dominated" },
			{ "npc_dota_creep_badguys_melee", 300, 0 },
			{ "npc_dota_neutral_alpha_wolf", 2500, 0, 400, 400, true, "dominated" },
		},
	},
}

local function ordered(units, order)
	local out = {}
	for index = 1, #units do
		if order == "reversed" then
			out[index] = units[#units + 1 - index]
		elseif order == "rotated" then
			out[index] = units[index % #units + 1]
		else
			out[index] = units[index]
		end
	end
	return out
end

local function tag(unit)
	if unit == nil then
		return "-"
	end
	return rawget(unit, "_tag") or tostring(unit)
end

-- One call of SpecialUnits.GetDesire in a fresh game. walk: "short" (the code as it is), "every" (the short list
-- replaced by the engine's whole list) or "none" (by an empty one). Returns what the call decided and the desire (nil
-- after an error).
local function play(scene, order, walk)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 900 })
	bot._loc = Vector(0, 0, 0)
	if scene.botAttack ~= nil then
		bot.GetAttackDamage = function()
			return scene.botAttack[1]
		end
		bot.GetAttackSpeed = function()
			return scene.botAttack[2]
		end
	end
	if scene.ally ~= nil then
		GetTeamMember(2)._loc = Vector(scene.ally[1], scene.ally[2], 0)
	end
	local extras = {}
	for index, spec in ipairs(scene.units) do
		local unit = T.stub.newUnit({
			name = spec[1],
			team = GetOpposingTeam(),
			loc = Vector(spec[2], spec[3], 0),
			maxHp = spec[5] or 500,
			hp = spec[4] or spec[5] or 500,
			alive = spec[6] ~= false,
			hero = false,
		})
		unit._tag = index .. ":" .. spec[1]
		if spec[7] ~= nil then
			-- Another hero controls it: his player ID, and IsDominated() unless he is inside it.
			unit._pid = 7
			unit.IsCreep = function()
				return true
			end
			unit.IsDominated = function()
				return spec[7] == "dominated"
			end
		end
		extras[index] = unit
	end
	extras = ordered(extras, order)
	local listUnits = GetUnitList
	GetUnitList = function(listType)
		local units = listUnits(listType)
		if listType == UNIT_LIST_ENEMIES then
			for index = 1, #extras do
				units[#units + 1] = extras[index]
			end
		end
		return units
	end
	local SpecialUnits = require(GetScriptDirectory() .. MODULE)
	if walk == "every" then
		SpecialUnits.SpecialCandidates = function()
			return GetUnitList(UNIT_LIST_ENEMIES)
		end
	elseif walk == "none" then
		SpecialUnits.SpecialCandidates = function()
			return {}
		end
	end
	local ok, desire = pcall(SpecialUnits.GetDesire, bot)
	local judged = bot._dewardJudged
	local parts = {
		"ok=" .. tostring(ok),
		"desire=" .. (type(desire) == "number" and string.format("%.4f", desire) or tostring(desire)),
		"target=" .. ((ok and type(desire) == "number" and desire > 0) and tag(bot.special_unit_target) or "n/a"),
		"why=" .. tostring(bot._specialUnitWhy),
		"tombstonePriority=" .. tostring(bot._tombstonePriority),
		"tombstoneHits=" .. tostring(bot._tombstoneHitsLeft),
		"deward=" .. (judged ~= nil and (tag(judged.unit) .. "/" .. tostring(judged.desire) .. "/" .. tostring(
			judged.why
		)) or "-"),
		"snakeExit=" .. tag(bot._snakeExitWard),
		"printed=" .. table.concat(T.stub.printed, " | "),
	}
	return table.concat(parts, "\n"), ok and desire or nil
end

T.test("special units scan: the short list decides what a walk over every enemy unit decides (#543)", function()
	local picked, summary = 0, {}
	for _, scene in ipairs(SCENES) do
		for _, order in ipairs({ "as listed", "reversed", "rotated" }) do
			local where = scene.name .. ", " .. order
			local every, everyDesire = play(scene, order, "every")
			T.ok(everyDesire ~= nil, where .. ": the call runs on the stub: " .. every)
			if everyDesire ~= nil and everyDesire > 0 then
				picked = picked + 1
			end
			summary[#summary + 1] = where .. "=" .. tostring(everyDesire)
			local short = play(scene, order, "short")
			T.eq(short, every, where)
			if scene.picks then
				T.ok(everyDesire ~= nil and everyDesire > 0, where .. ": the unit is picked: " .. every)
				-- The call takes its units from X.SpecialCandidates: with an empty list nothing is picked, so the
				-- comparison above is one of two different lists.
				local _, noneDesire = play(scene, order, "none")
				T.eq(noneDesire, 0, where .. ": nothing is picked from an empty list")
			end
		end
	end
	T.ok(
		picked >= 6,
		"the scenes reach the rules (a desire above 0 in 6 runs or more): " .. table.concat(summary, "; ")
	)
end)

T.test("special units scan: the name list holds every text the walks look for (#543)", function()
	T.stub.reset({ hero = "npc_dota_hero_lina" })
	local SpecialUnits = require(GetScriptDirectory() .. MODULE)
	local src = T.read("bots" .. MODULE .. ".lua")
	local from = string.find(src, "function X.GetDesire(", 1, true)
	local to = string.find(src, "function X.NearestTombstone(", 1, true)
	T.ok(from ~= nil and to ~= nil and from < to, "the main loop is found")
	local loop, found = string.sub(src, from, to), 0
	for text in string.gmatch(loop, 'string%.find%(unitName, "([^"]+)"') do
		found = found + 1
		T.eq(SpecialUnits.IsSpecialName(text), true, "the main loop looks for " .. text)
	end
	T.ok(found >= 31, "the main loop's name tests are read: " .. found)
	-- The helpers' own texts.
	for _, text in ipairs({ "npc_dota_unit_tombstone", "shadow_shaman_ward", "observer_wards", "sentry_wards" }) do
		T.ok(string.find(src, '"' .. text .. '"', 1, true) ~= nil, text .. " is still what a helper looks for")
		T.eq(SpecialUnits.IsSpecialName(text), true, text)
	end
	-- A rule picks its unit by a name of the list or by a listed modifier, nothing else: the short list keeps only
	-- those units, so a rule keyed on anything else would never see its unit. The rules are the conditions one
	-- level inside the team test of the main loop.
	local teamTest = string.find(loop, "\n\t\t\tif bot:GetTeam() ~= unit:GetTeam() then\n", 1, true)
	T.ok(teamTest ~= nil, "the team test of the main loop is found")
	local rules, pending = 0, nil
	local function rule(condition)
		rules = rules + 1
		-- Every "or" alternative of the condition: one that names no listed text and is not the controlled-creep
		-- answer the short list is built with (say unit:IsStunned()) would pick units the short list does not hold.
		local body = string.gsub(string.gsub(condition, "^%a+ ", ""), " then$", "")
		for alternative in string.gmatch(body .. " or ", "(.-) or ") do
			T.ok(
				string.find(alternative, "string.find(unitName,", 1, true) ~= nil
					or alternative == "controlledWhy ~= nil",
				"a rule picks its unit by a listed name or as a controlled creep: "
					.. alternative
					.. " in: "
					.. condition
			)
		end
	end
	for line in string.gmatch(string.sub(loop, teamTest or 1), "[^\r\n]+") do
		if pending ~= nil then
			pending = pending .. " " .. string.gsub(line, "^\t+", "")
			if line == "\t\t\t\tthen" then
				rule(pending)
				pending = nil
			end
		elseif line == "\t\t\t\tif" or line == "\t\t\t\telseif" then
			pending = string.gsub(line, "^\t+", "")
		elseif string.find(line, "^\t\t\t\tif ") or string.find(line, "^\t\t\t\telseif ") then
			rule((string.gsub(line, "^\t+", "")))
		end
	end
	T.eq(pending, nil, "every rule's condition ends")
	T.ok(rules >= 17, "the rules of the main loop are read: " .. rules)
	-- No modifier test in the loop: a unit picked by one is not in the short list. (A test that only narrows a named
	-- rule would be fine, but none exists: when one is added, allow it here by name.)
	T.eq(string.find(loop, "unit:HasModifier(", 1, true), nil, "the main loop asks no unit:HasModifier")
	-- The controlled-creep rule asks the same question the short list is built with.
	T.ok(
		string.find(loop, "local controlledWhy = X.ControlledCreepKind(unit, unitName)", 1, true) ~= nil,
		"the loop's controlled-creep rule asks X.ControlledCreepKind"
	)
	T.eq(SpecialUnits.HasSpecialModifier, nil, "the modifier list is gone: no unit carries modifier_dominated (#14)")
	-- No text of the list is a Lua pattern: the list is matched plain, the old tests as patterns.
	for _, part in ipairs(SpecialUnits.SPECIAL_NAME_PARTS) do
		T.eq(string.find(part, "[%^%$%(%)%%%.%[%]%*%+%-%?]"), nil, part .. " has no pattern character")
	end
end)

T.test("special units scan: which names are kept, and the engine's order (#543)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina" })
	local SpecialUnits = require(GetScriptDirectory() .. MODULE)
	T.eq(SpecialUnits.IsSpecialName("npc_dota_creep_badguys_melee"), false, "a lane creep")
	T.eq(SpecialUnits.IsSpecialName("npc_dota_badguys_siege_upgraded_mega"), true, "a siege creep, as the old test")
	T.eq(SpecialUnits.IsSpecialName("npc_dota_brewmaster_earth_1"), true)
	for _, hero in ipairs({ "brewmaster", "zuus", "lone_druid", "phoenix", "undying", "rattletrap", "techies" }) do
		T.eq(SpecialUnits.IsSpecialName("npc_dota_hero_" .. hero), false, "the hero " .. hero)
	end
	local function unit(name, alive)
		return T.stub.newUnit({
			name = name,
			team = GetOpposingTeam(),
			loc = bot:GetLocation(),
			alive = alive,
			hero = false,
		})
	end
	local cog, creep, dead, ward =
		unit("npc_dota_rattletrap_cog"),
		unit("npc_dota_creep_badguys_melee"),
		unit("npc_dota_phoenix_sun", false),
		unit("npc_dota_observer_wards")
	-- A creep another hero controls keeps a plain creep name: kept within the main loop's 1600 of the bot only.
	-- dominated: Helm, Enchant, Holy Persuasion (IsDominated() and the controller's player ID); a host (Infest) reads
	-- the player ID alone; a modifier alone makes no candidate.
	local function carrier(name, x, playerId, dominated, modifier)
		local creepUnit = unit(name)
		creepUnit._loc = Vector(x, 0, 0)
		creepUnit._pid = playerId
		creepUnit.IsDominated = function()
			return dominated
		end
		creepUnit.IsCreep = function()
			return true
		end
		creepUnit.HasModifier = function(_, asked)
			return asked == modifier
		end
		return creepUnit
	end
	bot._loc = Vector(0, 0, 0)
	for _, named in ipairs({ cog, creep, dead, ward }) do
		named._loc = Vector(0, 0, 0)
	end
	local dominated, host, far, other =
		carrier("npc_dota_neutral_alpha_wolf", 1500, 7, true, nil),
		carrier("npc_dota_creep_badguys_melee", 200, 8, false, nil),
		carrier("npc_dota_neutral_alpha_wolf", 1700, 7, true, nil),
		carrier("npc_dota_neutral_alpha_wolf", 200, -1, false, "modifier_dominated")
	GetUnitList = function()
		return { ward, creep, dominated, dead, far, cog, other, host }
	end
	local kept = SpecialUnits.SpecialCandidates(bot)
	T.eq(#kept, 4, "the creep, the dead unit, the far dominated creep and the creep with only a modifier are left out")
	T.eq(kept[1], ward, "the engine's order")
	T.eq(kept[2], dominated, "a dominated creep within 1600")
	T.eq(kept[3], cog)
	T.eq(kept[4], host, "a lane creep with a player ID: Infest's host")
	T.eq(SpecialUnits.ControlledCreepKind(dominated, dominated:GetUnitName()), "dominated")
	T.eq(SpecialUnits.ControlledCreepKind(host, host:GetUnitName()), "host")
	T.eq(SpecialUnits.ControlledCreepKind(other, other:GetUnitName()), nil, "a modifier alone")
	T.eq(SpecialUnits.ControlledCreepKind(creep, creep:GetUnitName()), nil, "a plain lane creep")
end)

T.test("special units: a line when the bot's attack target is the unit the desire picked (#543)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 900 })
	bot._loc = Vector(0, 0, 0)
	local tombstone = T.stub.newUnit({
		name = "npc_dota_unit_tombstone1",
		team = GetOpposingTeam(),
		loc = Vector(300, 0, 0),
		maxHp = 8,
		hp = 4,
		alive = true,
		hero = false,
	})
	local SpecialUnits = require(GetScriptDirectory() .. MODULE)
	local function hits()
		local found = {}
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, "special-unit-hit", 1, true) then
				found[#found + 1] = line
			end
		end
		return found
	end
	bot.special_unit_target = tombstone
	bot._specialUnitWhy = nil
	bot.GetAttackTarget = function()
		return nil
	end
	SpecialUnits.LogHit(bot, 0.9)
	T.eq(#hits(), 0, "picked but not attacked: no line")
	bot.GetAttackTarget = function()
		return tombstone
	end
	SpecialUnits.LogHit(bot, 0)
	T.eq(#hits(), 0, "no desire, no line")
	SpecialUnits.LogHit(bot, 0.9)
	T.eq(
		hits()[1],
		"[SHy-ROAM] t=900 lina special-unit-hit unit=npc_dota_unit_tombstone1 why=- desire=0.90 dist=300 hp=0.50"
	)
	SpecialUnits.LogHit(bot, 0.9)
	T.eq(#hits(), 1, "at most one line per unit name in 10 s")
	T.stub.time = T.stub.time + 11
	bot._specialUnitWhy = "ward"
	SpecialUnits.LogHit(bot, 0.9)
	T.eq(#hits(), 2)
	T.ok(string.find(hits()[2], " why=ward ", 1, true) ~= nil, hits()[2])
	local roam = T.read("bots/mode_team_roam_generic.lua")
	T.ok(string.find(roam, "pcall(SpecialUnits.LogHit, bot, specialUnitDesire)", 1, true) ~= nil, "team roam calls it")
end)
