-- Calm frames of the item think (#543, bots/ability_item_usage_generic.lua). A bot that is not in danger and sees no
-- enemy hero within 1600 runs the heavy part (item rules, hero spells, last stand, dispel) on every third tick, as a
-- bot locked on a target already does. The state is read on every tick: with an enemy hero near, a hero or tower
-- hit or low health the heavy part runs on that tick. Four headless games of 2026-12-30, one team per rule: the
-- timed script of ten bots went from 5.56 to 4.80 ms a tick.
local T = ...
local Stub = T.stub

local FRAME = 1 / 30

local function loadUsage(opts)
	Stub.reset(opts)
	local ok, usage = Stub.load("ability_item_usage_generic")
	if not ok then
		error(tostring(usage), 0)
	end
	return usage
end

-- A neutral item whose rule only counts its calls: one call per run of the heavy part.
local function countingItem(Usage, bot)
	local calls = { n = 0 }
	local item = Stub.newAbility("item_brick", bot)
	item.IsFullyCastable = function()
		return true
	end
	item.IsTrained = function()
		return true
	end
	bot._items[16] = item
	Usage.ConsiderItemDesire["item_brick"] = function()
		calls.n = calls.n + 1
		return BOT_ACTION_DESIRE_NONE
	end
	return calls
end

local function enemyOf(bot)
	return Stub.teams[bot:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
end

local function printed(phrase)
	for _, line in ipairs(Stub.printed) do
		if line:find("[SHy-THINK]", 1, true) and line:find(phrase, 1, true) then
			return line
		end
	end
	return nil
end

T.test("calm frames: no enemy hero within 1600 is calm, one within 1600 is not", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	T.eq(Usage.HeavyThinkCalm(bot), true, "the stub's enemies stand far away")
	local enemy = enemyOf(bot)
	enemy._loc = bot:GetLocation() + Vector(1500, 0, 0)
	T.eq(Usage.HeavyThinkCalm(bot), false, "an enemy hero at 1500")
	enemy._loc = bot:GetLocation() + Vector(1700, 0, 0)
	T.eq(Usage.HeavyThinkCalm(bot), true, "an enemy hero at 1700")
end)

T.test("calm frames: the heavy part runs on every third tick (through ItemUsageThink)", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	local calls = countingItem(Usage, bot)
	Usage.ItemUsageThink()
	T.eq(calls.n, 1, "the first think runs the heavy part")
	T.eq(bot._heavyThinkCalm, true, "the frame is calm")
	Stub.time = 1600 + FRAME
	Usage.ItemUsageThink()
	Stub.time = 1600 + 2 * FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 1, "the next two ticks wait")
	Stub.time = 1600 + 3 * FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 2, "the third tick runs it again")
end)

T.test("calm frames: an enemy hero within 1600 ends the wait on that tick", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	local calls = countingItem(Usage, bot)
	Usage.ItemUsageThink()
	T.eq(calls.n, 1, "the first think runs the heavy part")
	-- One tick later an enemy hero stands at 1500: no wait, although the last run was a tick ago.
	enemyOf(bot)._loc = bot:GetLocation() + Vector(1500, 0, 0)
	Stub.time = 1600 + FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 2, "the heavy part runs on the tick the hero is seen")
	T.eq(bot._heavyThinkCalm, false, "the frame is not calm")
	Stub.time = 1600 + 2 * FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 3, "and on every tick while the hero is near")
end)

T.test("calm frames: danger ends the wait (low health, a hero hit, a tower hit)", function()
	for _, case in ipairs({
		{
			name = "low health",
			set = function(bot)
				bot.GetHealth = function()
					return 40
				end
				bot.GetMaxHealth = function()
					return 100
				end
			end,
		},
		{
			name = "a hero hit",
			set = function(bot)
				bot.WasRecentlyDamagedByAnyHero = function()
					return true
				end
			end,
		},
		{
			name = "a tower hit",
			set = function(bot)
				bot.WasRecentlyDamagedByTower = function()
					return true
				end
			end,
		},
	}) do
		local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
		local bot = Stub.bot
		local calls = countingItem(Usage, bot)
		Usage.ItemUsageThink()
		case.set(bot)
		Stub.time = 1600 + FRAME
		Usage.ItemUsageThink()
		T.eq(calls.n, 2, case.name .. ": the heavy part runs on the next tick")
		T.eq(bot._heavyThinkCalm, false, case.name .. ": the frame is not calm")
	end
end)

T.test("calm frames: a creep hit alone stays calm, and ends the wait with an enemy hero near", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	local calls = countingItem(Usage, bot)
	bot.WasRecentlyDamagedByCreep = function()
		return true
	end
	Usage.ItemUsageThink()
	Stub.time = 1600 + FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 1, "a creep hit with no enemy hero near waits")
	enemyOf(bot)._loc = bot:GetLocation() + Vector(900, 0, 0)
	Stub.time = 1600 + 2 * FRAME
	Usage.ItemUsageThink()
	T.eq(calls.n, 2, "a creep hit with an enemy hero near runs")
end)

T.test("calm frames: the first line and the five-minute counts are printed", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	countingItem(Usage, bot)
	Usage.ItemUsageThink()
	local first = printed("calm-rule=")
	T.ok(first ~= nil, "the first think prints the rule's state")
	T.ok(first:find("clinkz heavy-think calm-rule=on thinkless=1", 1, true) ~= nil, "line: " .. tostring(first))
	Stub.time = 1600 + FRAME
	Usage.ItemUsageThink()
	T.ok(printed("frames=") == nil, "no counts before five minutes")
	Stub.time = 1600 + 300
	Usage.ItemUsageThink()
	local counts = printed("frames=")
	T.ok(counts ~= nil, "the counts are printed after five minutes")
	T.ok(
		counts:find("heavy-think counts frames=3 ran=2 calm=3 calm-wait=1 locked-wait=0 secs=300", 1, true) ~= nil,
		"line: " .. tostring(counts)
	)
	T.eq(bot._heavyThinkStat.frames, 0, "a new window starts")
end)

T.test("calm frames: the gate counts its frames and the rule asks Usage.HeavyThinkCalm", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		src:find("if Usage.NoteHeavyThink(bot, ShouldThrottleHeavyThink()) then", 1, true) ~= nil,
		"the gate no longer counts"
	)
	T.ok(
		src:find("local calm = not danger and unlocked and Usage.HeavyThinkCalm(bot)", 1, true) ~= nil,
		"the calm rule is gone"
	)
end)
