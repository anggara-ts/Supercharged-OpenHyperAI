-- The item think's heavy part and the game clock (#671, bots/ability_item_usage_generic.lua). The clock runs up to 0
-- while the heroes are picked and steps back to -90 when the pre-game starts. The throttle's stamp from the pick then
-- lay ahead of the clock, `now - last < interval` was true on every frame, and no bot used an item or a hero spell
-- through the item think before the horn (headless games of 2026-12-30: 13,500 skipped frames for five bots, which is
-- 5 bots x 90 s x 30 frames). A stamp ahead of the clock counts as no stamp.
local T = ...
local Stub = T.stub

local function loadUsage(opts)
	Stub.reset(opts)
	local ok, usage = Stub.load("ability_item_usage_generic")
	if not ok then
		error(tostring(usage), 0)
	end
	return usage
end

local function printedClockBack()
	for _, line in ipairs(Stub.printed) do
		if line:find("[SHy-THINK]", 1, true) and line:find("heavy-think clock-back", 1, true) then
			return line
		end
	end
	return nil
end

T.test("heavy think: a stamp ahead of the clock does not make the think wait", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 0 })
	-- The bug's case: stamped at 0 in the pick, the clock at -90, no attack target (interval 0).
	local waits, clockBack = Usage.HeavyThinkWaits(-90, 0, 0)
	T.eq(waits, false, "runs at -90 after a stamp at 0")
	T.eq(clockBack, true, "the clock step is reported")
	-- The same with a locked target's interval.
	waits, clockBack = Usage.HeavyThinkWaits(-90, 0, 0.099)
	T.eq(waits, false, "runs at -90 with an interval")
	T.eq(clockBack, true, "the clock step is reported with an interval")
	-- A step back of a single frame counts too.
	waits, clockBack = Usage.HeavyThinkWaits(-0.033, 0, 0)
	T.eq(waits, false, "runs one frame behind the stamp")
	T.eq(clockBack, true, "one frame behind is a clock step")
end)

T.test("heavy think: the throttle is unchanged while the clock runs forward", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 0 })
	local waits, clockBack = Usage.HeavyThinkWaits(-75, nil, 0)
	T.eq(waits, false, "the first think runs")
	T.eq(clockBack, false, "no stamp is not a clock step")
	waits, clockBack = Usage.HeavyThinkWaits(10, 10, 0)
	T.eq(waits, false, "interval 0 runs on every frame")
	T.eq(clockBack, false, "the same time is not a clock step")
	waits = Usage.HeavyThinkWaits(10.033, 10, 0)
	T.eq(waits, false, "interval 0 runs on the next frame")
	waits = Usage.HeavyThinkWaits(10.066, 10, 0.099)
	T.eq(waits, true, "a locked target waits inside the interval")
	waits = Usage.HeavyThinkWaits(10.1, 10, 0.099)
	T.eq(waits, false, "and runs after it")
	-- Before the horn the clock is negative and still runs forward.
	waits = Usage.HeavyThinkWaits(-89.95, -90, 0.099)
	T.eq(waits, true, "a negative clock waits inside the interval")
	waits = Usage.HeavyThinkWaits(-89.8, -90, 0.099)
	T.eq(waits, false, "and runs after it")
end)

T.test("heavy think: an item is used after the clock steps back (through ItemUsageThink)", function()
	local Usage = loadUsage({ hero = "npc_dota_hero_clinkz", time = 1600 })
	local bot = Stub.bot
	local enemy = Stub.teams[bot:GetTeam() == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	enemy._loc = bot:GetLocation() + Vector(500, 0, 0)
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.GetTarget = function()
		return enemy
	end
	-- The first think stamps the heavy part at 1600; the bot holds nothing to use yet.
	Usage.ItemUsageThink()
	T.eq(bot._ohaHeavyThinkAt, 1600, "the first think ran the heavy part")
	T.ok(printedClockBack() == nil, "no clock step so far")

	-- The clock steps back, as it does from the pick to the pre-game.
	Stub.time = 1500
	local brick = Stub.newAbility("item_brick", bot)
	brick.IsFullyCastable = function()
		return true
	end
	brick.IsTrained = function()
		return true
	end
	brick.GetCastRange = function()
		return 600
	end
	brick.GetSpecialValueInt = function(_, key)
		return key == "damage" and 150 or 200
	end
	bot._items[16] = brick
	local orderedItem = nil
	bot.Action_UseAbilityOnEntity = function(_, item)
		orderedItem = item
	end
	Usage.ItemUsageThink()
	T.eq(orderedItem, brick, "the item is used behind the stamp")
	T.eq(bot._ohaHeavyThinkAt, 1500, "the stamp follows the clock")
	local line = printedClockBack()
	T.ok(line ~= nil, "the clock step is logged")
	T.ok(line:find("stamp=1600.0", 1, true) ~= nil, "with the old stamp: " .. tostring(line))

	-- Once per step: the next frame logs nothing new.
	local count = #Stub.printed
	Stub.time = 1500 + 1 / 30
	Usage.ItemUsageThink()
	local again = 0
	for i = count + 1, #Stub.printed do
		if Stub.printed[i]:find("heavy-think clock-back", 1, true) then
			again = again + 1
		end
	end
	T.eq(again, 0, "one line per clock step")
end)

T.test("heavy think: the gate asks Usage.HeavyThinkWaits", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	T.ok(
		src:find("Usage.HeavyThinkWaits(now, last, interval)", 1, true) ~= nil,
		"ShouldThrottleHeavyThink no longer asks the helper"
	)
	T.ok(src:find("now - last < interval then", 1, true) == nil, "the old check is back")
end)
