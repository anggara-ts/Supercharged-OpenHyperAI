-- #15, game 244: bots/lib/systems/cheese_rules.lua and the Cheese use in ability_item_usage_generic.lua. Bloodseeker
-- died at t=3156 with a Cheese taken at t=3143: hp 0.33 with 23% of his HP lost in the last second at t=3154, and the
-- old rule needed hp < 0.2.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/cheese_rules")
end

T.test("cheese rules: eaten before death in any mode", function()
	local R = rules()
	T.eq(R.UseWhy({ hp = 0.33, ttd = 1.43, hitByHero = true }), "burst", "game 244, t=3154")
	T.eq(R.UseWhy({ hp = 0.33, hitByHero = true }), "low-hp", "no loss read: under 0.35 with hero damage")
	T.eq(R.UseWhy({ hp = 0.33 }), nil, "no hero damage, no burst")
	T.eq(R.UseWhy({ hp = 0.5, ttd = 1.2 }), "burst", "a burst from anything (Roshan, a tower)")
	T.eq(R.UseWhy({ hp = 0.8, ttd = 1.2, hitByHero = true }), nil, "at 80% most of the 2500 heal would be wasted")
	T.eq(R.UseWhy({ hp = 0.5, ttd = 2.0, hitByHero = true }), nil, "2 s to live and half HP: not yet")
	T.eq(R.UseWhy({ hp = 1.0 }), nil, "full HP")
	T.eq(R.UseWhy({}), nil, "nothing known")
end)

-- The item think on the stub.
local function usage(hp)
	local bot = T.stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 3150 })
	bot._hp = hp
	bot._maxHp = 2000
	bot.DistanceFromFountain = function()
		return 8000
	end
	local ok, Usage = T.stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	T.stub.printed = {}
	return bot, Usage, T.stub.newAbility("item_cheese", bot, false)
end

local function printedWith(text)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("cheese: eaten at 33% HP when a hero hit the bot in the last 2 s, whatever the mode", function()
	local bot, Usage, cheese = usage(660)
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	local desire, target = Usage.ConsiderItemDesire["item_cheese"](cheese)
	T.eq(desire, BOT_ACTION_DESIRE_HIGH, "eaten")
	T.eq(target, bot, "on itself")
	local line = printedWith("cheese-use why=low-hp")
	T.ok(line ~= nil and string.find(line, "hp=0.33 hit=yes", 1, true), tostring(line))
end)

T.test("cheese: eaten when the HP lost in the last second leaves under 1.5 s to live", function()
	local bot, Usage, cheese = usage(1200)
	T.eq((Usage.ConsiderItemDesire["item_cheese"](cheese)), BOT_ACTION_DESIRE_NONE, "60%, nothing lost yet")
	-- 1200 -> 700 in a second: 500 HP/s, 1.4 s to live at 35%
	for step = 1, 10 do
		T.stub.time = 3150 + step * 0.1
		bot._hp = 1200 - step * 50
		Usage.ConsiderItemDesire["item_cheese"](cheese)
	end
	T.ok(printedWith("cheese-use why=burst") ~= nil, "the burst read")
end)

T.test("cheese: not at 33% HP with no hero damage and no loss", function()
	local _, Usage, cheese = usage(660)
	T.eq((Usage.ConsiderItemDesire["item_cheese"](cheese)), BOT_ACTION_DESIRE_NONE, "kept")
	T.eq(printedWith("cheese-use"), nil, "no line")
end)
