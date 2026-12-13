-- bots/lib/systems/item_rule_gates.lua (#52, MEASUREMENT BUILD, game 132): the items.ash and items.dust arms of the
-- A/B harness must decide exactly what the old code decides. tests/decision_trace.lua is not run by CI, so this is
-- their decision check: every case runs the old code and the arm from the same state and compares the answer (and
-- the [SHy-DUST] lines), and a few counts show that the arm really took its cheaper path.
local T = ...
local Stub = T.stub
local FRAME = 1 / 30

local function loadUsage()
	Stub.reset({ hero = "npc_dota_hero_lion", slot = 5, time = 900 })
	local ok, usage = Stub.load("ability_item_usage_generic")
	if not ok then
		error(tostring(usage), 0)
	end
	return usage
end

-- Every run on frames of its own: the per-frame caches (unit lists, enemy heroes) never carry over.
local function advance(seconds)
	Stub.time = Stub.time + (seconds or 1)
end

local function describe(desire, target, castType)
	return string.format(
		"%s/%s/%s",
		tostring(desire),
		target == Stub.bot and "bot" or tostring(target),
		tostring(castType)
	)
end

T.test("items arms: defined, and a pinned arm turns exactly its switches on", function()
	local Usage = loadUsage()
	local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	local names = "," .. table.concat(PerfAb.Arms(), ",") .. ","
	for _, arm in ipairs({ "items.ash", "items.dust", "items.both" }) do
		T.ok(string.find(names, "," .. arm .. ",", 1, true) ~= nil, arm .. " is an arm: " .. names)
	end
	local switch = Usage.ItemRuleGates.switch
	local think = Perf.Wrap("test.Think", function() end)
	local expected = {
		{ "off", false, false },
		{ "off2", false, false },
		{ "items.ash", true, false },
		{ "items.dust", false, true },
		{ "items.both", true, true },
	}
	for _, case in ipairs(expected) do
		T.eq(PerfAb.Pin(case[1]), true, "pin " .. case[1])
		advance(FRAME)
		think()
		T.eq(switch.ash == true, case[2], case[1] .. ": ash")
		T.eq(switch.dust == true, case[3], case[1] .. ": dust")
	end
	PerfAb.Pin(nil)
end)

-- Ash Legion Shield ---------------------------------------------------------------------------------------------

local HIGH, NONE = "HIGH", "NONE"

-- name, distance from the bot, and flags: dead, unseen, null, hero, illusion, dominated.
local SHIELD_CASES = {
	{ "nothing near", fight = false, hurt = false, units = {}, want = NONE },
	{ "Warlock golem in range, no fight", units = { { "npc_dota_warlock_golem", 500 } }, want = HIGH },
	{
		"Warlock golem in range, in a fight",
		fight = true,
		hurt = true,
		units = { { "npc_dota_warlock_golem", 500 } },
		want = HIGH,
	},
	{ "Warlock golem out of range", units = { { "npc_dota_warlock_golem", 900 } }, want = NONE },
	{ "dead golem", units = { { "npc_dota_warlock_golem", 300, dead = true } }, want = NONE },
	{ "golem in the fog", units = { { "npc_dota_warlock_golem", 300, unseen = true } }, want = NONE },
	{ "removed golem handle", units = { { "npc_dota_warlock_golem", 300, null = true } }, want = NONE },
	{
		"dominated mud golem, no fight",
		units = { { "npc_dota_neutral_mud_golem", 300, dominated = true } },
		want = HIGH,
	},
	{
		"two forged spirits in a fight",
		fight = true,
		hurt = true,
		units = { { "npc_dota_invoker_forged_spirit", 300 }, { "npc_dota_invoker_forged_spirit", 400 } },
		want = HIGH,
	},
	{
		"two forged spirits, going on someone but not hit",
		fight = true,
		hurt = false,
		units = { { "npc_dota_invoker_forged_spirit", 300 }, { "npc_dota_invoker_forged_spirit", 400 } },
		want = NONE,
	},
	{
		"two forged spirits, hit but not going on someone",
		fight = false,
		hurt = true,
		units = { { "npc_dota_invoker_forged_spirit", 300 }, { "npc_dota_invoker_forged_spirit", 400 } },
		want = NONE,
	},
	{
		"a spiderling and a familiar in a fight",
		fight = true,
		hurt = true,
		units = { { "npc_dota_broodmother_spiderling", 300 }, { "npc_dota_visage_familiar", 400 } },
		want = HIGH,
	},
	{
		"two illusions in a fight",
		fight = true,
		hurt = true,
		units = {
			{ "npc_dota_hero_lion", 200, hero = true, illusion = true },
			{ "npc_dota_hero_lion", 250, hero = true, illusion = true },
		},
		want = HIGH,
	},
	{
		"a bear and an illusion in a fight",
		fight = true,
		hurt = true,
		units = {
			{ "npc_dota_lone_druid_bear1", 200, hero = true },
			{ "npc_dota_hero_lion", 250, hero = true, illusion = true },
		},
		want = HIGH,
	},
	{
		"one treant only",
		fight = true,
		hurt = true,
		units = { { "npc_dota_furion_treant", 300 } },
		want = NONE,
	},
	{
		"two treants out of range",
		fight = true,
		hurt = true,
		units = { { "npc_dota_furion_treant", 900 }, { "npc_dota_furion_treant", 950 } },
		want = NONE,
	},
	{
		"two dominated creeps in a fight",
		fight = true,
		hurt = true,
		units = {
			{ "npc_dota_neutral_centaur_khan", 300, dominated = true },
			{ "npc_dota_neutral_satyr_hellcaller", 400, dominated = true },
		},
		want = HIGH,
	},
	{
		"lane creeps, no fight",
		units = {
			{ "npc_dota_creep_goodguys_melee", 200 },
			{ "npc_dota_creep_goodguys_melee", 250 },
			{ "npc_dota_creep_goodguys_ranged", 300 },
		},
		want = NONE,
		dominatedAsks = true,
	},
}

local function shieldUnits(bot, specs, counter)
	local units = {}
	for i, spec in ipairs(specs) do
		local unit = Stub.newUnit({
			name = spec[1],
			team = bot:GetTeam(),
			loc = bot:GetLocation() + Vector(spec[2], 0, 0),
			alive = not spec.dead,
			hero = spec.hero == true,
		})
		unit.IsIllusion = function()
			return spec.illusion == true
		end
		unit.IsDominated = function()
			counter.dominated = counter.dominated + 1
			return spec.dominated == true
		end
		if spec.unseen then
			unit.CanBeSeen = function()
				return false
			end
		end
		if spec.null then
			unit.IsNull = function()
				return true
			end
		end
		units[i] = unit
	end
	return units
end

T.test("items.ash: the Ash Legion Shield rule decides as the old code in every case", function()
	local Usage = loadUsage()
	local bot = Stub.bot
	local switch = Usage.ItemRuleGates.switch
	local rule = Usage.ConsiderItemDesire["item_ash_legion_shield"]
	local shield = Stub.newAbility("item_ash_legion_shield", bot)
	shield.GetSpecialValueInt = function(_, key)
		-- scripts/npc/items.txt (2026-12-11): block_radius 800.
		return key == "block_radius" and 800 or 0
	end
	local heroList = GetUnitList
	for _, case in ipairs(SHIELD_CASES) do
		local counter = { dominated = 0 }
		local units = shieldUnits(bot, case.units, counter)
		_G.GetUnitList = function(listType)
			local list = heroList(listType)
			if listType == UNIT_LIST_ALLIES then
				for _, unit in ipairs(units) do
					list[#list + 1] = unit
				end
			end
			return list
		end
		bot.GetActiveMode = function()
			return case.fight and BOT_MODE_ATTACK or BOT_MODE_NONE
		end
		bot.WasRecentlyDamagedByAnyHero = function()
			return case.hurt == true
		end
		local answers, asks = {}, {}
		for _, arm in ipairs({ false, true }) do
			switch.ash = arm
			counter.dominated = 0
			advance()
			answers[arm] = describe(rule(shield))
			asks[arm] = counter.dominated
		end
		local want = case.want == HIGH and describe(BOT_ACTION_DESIRE_HIGH, bot, "none")
			or describe(BOT_ACTION_DESIRE_NONE)
		T.eq(answers[false], want, case[1] .. ": the old code")
		T.eq(answers[true], answers[false], case[1] .. ": the arm answers as the old code")
		if case.dominatedAsks then
			T.ok(asks[false] >= 3, case[1] .. ": the old code checks every creep in range (" .. asks[false] .. ")")
			T.eq(asks[true], 0, case[1] .. ": the arm only looks for a golem outside a fight")
		end
	end
	switch.ash = false
end)

-- Dust ----------------------------------------------------------------------------------------------------------

-- The bot holds Dust in slot 2 and is the only Dust holder; the enemy in team slot 1 is Riki (an invisibility hero
-- in hero_roles_map.InvisHeroes), slot 2 stays Zeus (not one). Every frame's state comes from `world`.
local function dustSetup()
	local Usage = loadUsage()
	local bot = Stub.bot
	local dust = Stub.newAbility("item_dust", bot)
	for _, method in ipairs({ "IsFullyCastable", "IsTrained", "IsActivated" }) do
		dust[method] = function()
			return true
		end
	end
	bot._items[2] = dust
	bot.FindItemSlot = function(_, name)
		return name == "item_dust" and 2 or -1
	end
	bot.GetItemSlotType = function(_, slot)
		return (slot >= 0 and slot <= 5) and ITEM_SLOT_TYPE_MAIN or ITEM_SLOT_TYPE_BACKPACK
	end
	local enemies = Stub.teams[bot:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT]
	enemies[1]._name = "npc_dota_hero_riki"
	enemies[2]._name = "npc_dota_hero_zuus"
	local world = { calls = { trees = 0, lastSeen = 0 } }
	local home = {}
	for i, enemy in ipairs(enemies) do
		home[i] = enemy._loc
	end
	-- A fresh state: enemies at home and seen, nothing on the bot, no trees.
	function world.reset()
		world.botMods, world.mods, world.hidden, world.seen, world.damagedBy = {}, {}, {}, {}, {}
		world.trees = 0
		for i, enemy in ipairs(enemies) do
			enemy._loc = home[i]
		end
	end
	-- Puts enemy i at dx from the bot.
	function world.place(i, dx)
		enemies[i]._loc = bot:GetLocation() + Vector(dx, 0, 0)
	end
	function world.lastSeen(i, dx, since)
		world.seen[enemies[i]:GetPlayerID()] =
			{ location = bot:GetLocation() + Vector(dx, 0, 0), time_since_seen = since }
	end
	bot.HasModifier = function(_, name)
		return world.botMods[name] == true
	end
	bot.GetNearbyTrees = function()
		world.calls.trees = world.calls.trees + 1
		local trees = {}
		for i = 1, world.trees do
			trees[i] = i
		end
		return trees
	end
	bot.WasRecentlyDamagedByPlayer = function(_, playerId)
		return world.damagedBy[playerId] == true
	end
	for _, enemy in ipairs(enemies) do
		enemy.HasModifier = function(_, name)
			return world.mods[enemy] ~= nil and world.mods[enemy][name] == true
		end
		enemy.CanBeSeen = function()
			return not world.hidden[enemy]
		end
	end
	_G.GetHeroLastSeenInfo = function(playerId)
		world.calls.lastSeen = world.calls.lastSeen + 1
		local seen = world.seen[playerId]
		if seen ~= nil then
			return { seen }
		end
		for _, enemy in ipairs(enemies) do
			if enemy:GetPlayerID() == playerId then
				return { { location = enemy:GetLocation(), time_since_seen = 0 } }
			end
		end
		return nil
	end
	world.reset()
	return Usage, bot, dust, enemies, world
end

local function dustLines()
	local lines = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-DUST]", 1, true) then
			lines[#lines + 1] = (string.gsub(line, "t=%-?%d+ ", ""))
		end
	end
	return table.concat(lines, " ; ")
end

-- Each case: a list of frames { dt, setup(world, enemies) } and the answers the old code gives on them.
local FADE = "modifier_item_invisibility_edge_windwalk"
local DUST_CASES = {
	{ "nothing near", frames = { { 1, function() end } }, want = { NONE }, treesOff = true },
	{
		"Sand Storm on the bot",
		frames = {
			{
				1,
				function(world)
					world.botMods["modifier_sandking_sand_storm_slow"] = true
				end,
			},
		},
		want = { HIGH },
	},
	{
		"Radiance burn, nobody within 1050",
		frames = {
			{
				1,
				function(world)
					world.botMods["modifier_item_radiance_debuff"] = true
				end,
			},
		},
		want = { HIGH },
	},
	{
		"Radiance burn with an enemy at 800",
		frames = {
			{
				1,
				function(world)
					world.botMods["modifier_item_radiance_debuff"] = true
					world.place(2, 800)
				end,
			},
		},
		want = { NONE },
	},
	{
		"unseen damage from Riki last seen at 700",
		frames = {
			{
				1,
				function(world, enemies)
					world.damagedBy[enemies[1]:GetPlayerID()] = true
					world.hidden[enemies[1]] = true
					world.lastSeen(1, 700, 1.0)
				end,
			},
		},
		want = { HIGH },
	},
	{
		"unseen damage from Zeus (no invisibility)",
		frames = {
			{
				1,
				function(world, enemies)
					world.damagedBy[enemies[2]:GetPlayerID()] = true
					world.hidden[enemies[2]] = true
					world.lastSeen(2, 700, 1.0)
				end,
			},
		},
		want = { NONE },
	},
	{
		"Riki about to fade at 600",
		frames = {
			{
				1,
				function(world, enemies)
					world.place(1, 600)
					world.mods[enemies[1]] = { [FADE] = true }
				end,
			},
		},
		want = { HIGH },
	},
	{
		"Riki vanished at 400 a moment ago, no trees",
		frames = {
			{
				1,
				function(world, enemies)
					world.hidden[enemies[1]] = true
					world.lastSeen(1, 400, 0.3)
				end,
			},
		},
		want = { HIGH },
	},
	{
		"Riki vanished at 400 a moment ago, among trees",
		frames = {
			{
				1,
				function(world, enemies)
					world.hidden[enemies[1]] = true
					world.lastSeen(1, 400, 0.3)
					world.trees = 6
				end,
			},
		},
		want = { NONE },
	},
	{
		"Riki seen fading at 1200, then gone at 800",
		frames = {
			{
				1,
				function(world, enemies)
					world.place(1, 1200)
					world.mods[enemies[1]] = { [FADE] = true }
				end,
			},
			{
				FRAME,
				function(world, enemies)
					world.mods[enemies[1]] = nil
					world.hidden[enemies[1]] = true
					world.lastSeen(1, 800, 0.3)
				end,
			},
			{ FRAME, function() end },
		},
		want = { NONE, HIGH, NONE },
	},
	{
		"Riki seen fading at 1200, then gone at 1000 (too far)",
		frames = {
			{
				1,
				function(world, enemies)
					world.place(1, 1200)
					world.mods[enemies[1]] = { [FADE] = true }
				end,
			},
			{
				FRAME,
				function(world, enemies)
					world.mods[enemies[1]] = nil
					world.hidden[enemies[1]] = true
					world.lastSeen(1, 1000, 0.3)
				end,
			},
			{ 4.5, function() end },
		},
		want = { NONE, NONE, NONE },
	},
}

-- One arm through a case's frames, from a fresh bot state: the answer and the [SHy-DUST] lines of every frame.
local function runDust(Usage, bot, dust, enemies, world, case, arm)
	Usage.ItemRuleGates.switch.dust = arm
	bot._invisSeen, bot._invisCapable, bot._dustUseLogAt, bot._dustNoneAt = nil, nil, nil, nil
	world.reset()
	world.calls.trees = 0
	local answers, lines = {}, {}
	for i, frame in ipairs(case.frames) do
		advance(frame[1])
		frame[2](world, enemies)
		Stub.printed = {}
		answers[i] = describe(Usage.ConsiderItemDesire["item_dust"](dust))
		lines[i] = dustLines()
	end
	return answers, table.concat(lines, " | "), world.calls.trees
end

T.test("items.dust: the Dust rule decides and logs as the old code in every case", function()
	local Usage, bot, dust, enemies, world = dustSetup()
	for _, case in ipairs(DUST_CASES) do
		local offAnswers, offLines, offTrees = runDust(Usage, bot, dust, enemies, world, case, false)
		local onAnswers, onLines, onTrees = runDust(Usage, bot, dust, enemies, world, case, true)
		for i, want in ipairs(case.want) do
			local wanted = want == HIGH and describe(BOT_ACTION_DESIRE_HIGH, bot, "none")
				or describe(BOT_ACTION_DESIRE_NONE)
			T.eq(offAnswers[i], wanted, case[1] .. ", frame " .. i .. ": the old code (" .. offLines .. ")")
			T.eq(onAnswers[i], offAnswers[i], case[1] .. ", frame " .. i .. ": the arm answers as the old code")
		end
		T.eq(onLines, offLines, case[1] .. ": the same [SHy-DUST] lines")
		if case.treesOff then
			T.eq(offTrees, 1, case[1] .. ": the old code reads the trees")
			T.eq(onTrees, 0, case[1] .. ": the arm does not")
		end
	end
	Usage.ItemRuleGates.switch.dust = false
end)

T.test("items.dust: the item loop's second ask on a frame takes UseDustNow's NONE, and only that one", function()
	local Usage, bot, dust, _, world = dustSetup()
	local switch = Usage.ItemRuleGates.switch
	local rule = Usage.ConsiderItemDesire["item_dust"]
	local none = describe(BOT_ACTION_DESIRE_NONE)

	switch.dust = true
	advance()
	world.calls.lastSeen = 0
	T.eq(Usage.UseDustNow(), false, "nothing to Dust")
	local first = world.calls.lastSeen
	T.ok(first > 0, "UseDustNow ran the rule (" .. first .. " last-seen reads)")
	T.eq(describe(rule(dust)), none, "the loop's ask: NONE")
	T.eq(world.calls.lastSeen, first, "without running the rule again")
	T.eq(describe(rule(dust)), none, "a third ask: NONE")
	T.ok(world.calls.lastSeen > first, "and it runs the rule")
	advance(FRAME)
	local before = world.calls.lastSeen
	T.eq(describe(rule(dust)), none, "the next frame without UseDustNow")
	T.ok(world.calls.lastSeen > before, "runs the rule")

	-- The old code: both asks run the rule.
	switch.dust = false
	advance()
	T.eq(Usage.UseDustNow(), false, "off: nothing to Dust")
	before = world.calls.lastSeen
	T.eq(describe(rule(dust)), none, "off: the loop's ask")
	T.ok(world.calls.lastSeen > before, "off: runs the rule again")

	-- A Dust that goes leaves nothing for the loop: its ask on the frame runs the rule and says HIGH.
	switch.dust = true
	advance()
	world.botMods["modifier_sandking_sand_storm_slow"] = true
	T.eq(Usage.UseDustNow(), true, "Sand Storm: Dust")
	T.eq(describe(rule(dust)), describe(BOT_ACTION_DESIRE_HIGH, bot, "none"), "the loop's ask on that frame")
	switch.dust = false
end)
