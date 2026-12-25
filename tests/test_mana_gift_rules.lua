-- Lion's Mana Drain (#48): mana for an ally (bots/lib/systems/mana_gift_rules.lua), and no illusion as its target.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ slot = 5 })
	return require(GetScriptDirectory() .. "/lib/systems/mana_gift_rules")
end

T.test("mana gift: one channel gives half of the drain (game file: ally_pct 50, 5 s)", function()
	local R = rules()
	T.near(R.Amount(20, 50, 5), 50, 1e-9, "level 1")
	T.near(R.Amount(120, 50, 5), 300, 1e-9, "level 4")
	T.eq(R.Amount(nil, 50, 5), 0, "no read")
end)

T.test("mana gift: he gives only spare mana, in peace, and stops after two refusals", function()
	local R = rules()
	local function why(over)
		local o = { fails = 0, wait = 0, own = 0.9, amount = 300, enemies = 0, towers = 0 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.SkipWhy(o)
	end
	T.eq(why(), nil, "full mana, nobody near")
	T.eq(why({ own = 0.7 }), "own-mana")
	T.eq(why({ amount = 50 }), "small", "level 1 is not worth 5 s")
	T.eq(why({ hurt = true }), "danger")
	T.eq(why({ retreating = true }), "danger")
	T.eq(why({ fight = true }), "danger")
	T.eq(why({ enemies = 1 }), "enemy")
	T.eq(why({ towers = 1 }), "enemy")
	T.eq(why({ wait = 5 }), "wait")
	T.eq(why({ fails = 1 }), nil, "one refusal: he may try again")
	T.eq(why({ fails = 2 }), "refused")
end)

T.test("mana gift: the emptiest ally the whole gift fits in", function()
	local R = rules()
	local allies = {
		{ mana = 300, maxMana = 1000, ready = true },
		{ mana = 100, maxMana = 1000, ready = true },
		{ mana = 0, maxMana = 1000, ready = false },
		{ mana = 0, maxMana = 200, ready = true },
		{ mana = 0, maxMana = 0, ready = true },
	}
	T.eq(R.Pick(allies, 300), 2, "10% beats 30%; not ready, a small pool and no pool are out")
	T.eq(R.Pick({ { mana = 600, maxMana = 1000, ready = true } }, 300), nil, "60% is enough mana")
	T.eq(R.Pick({}, 300), nil)
	T.eq(R.Pick(nil, 300), nil)
end)

T.test("mana gift: a gift we called off is no refusal", function()
	local R = rules()
	T.eq(R.Refused({ orders = 20 }), true)
	T.eq(R.Refused({ orders = 20, stopWhy = "enemy" }), false, "an enemy came")
	T.eq(R.Refused({ orders = 2 }), false, "something else took over")
end)

T.test("mana gift: what ends a running gift", function()
	local R = rules()
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5 }), nil)
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5, retreating = true }), "retreat")
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5, enemyNear = true }), "enemy")
	T.eq(R.StopWhy({ allyAlive = false }), "ally-gone")
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.96 }), "full")
end)

-- The hero file with a level 4 Mana Drain, everything else on cooldown. s.orders holds the entity orders.
local function lion()
	local bot = Stub.reset({ slot = 5, time = 600 })
	local ok, X = Stub.load("bots/heroes/hero_lion")
	if not ok then
		error(tostring(X), 0)
	end
	local s = { X = X, bot = bot, orders = {}, channel = false }
	local values = { mana_per_second = 120, ally_pct = 50, duration = 5 }
	local drain = bot:GetAbilityInSlot(2)
	drain.GetSpecialValueInt = function(_, key)
		return values[key] or 0
	end
	drain.GetSpecialValueFloat = drain.GetSpecialValueInt
	drain.GetLevel = function()
		return 4
	end
	drain.GetCastRange = function()
		return 850
	end
	drain.IsFullyCastable = function()
		return not s.channel
	end
	bot.IsChanneling = function()
		return s.channel
	end
	bot.ActionQueue_UseAbilityOnEntity = function(_, ability, target)
		s.orders[#s.orders + 1] = { ability = ability, target = target }
	end
	bot.Action_ClearActions = function(_, stop)
		s.cleared = stop
	end
	-- The stub's nearby list ignores the mode argument: without this every bot next to two allies is in a team fight.
	local nearby = bot.GetNearbyHeroes
	bot.GetNearbyHeroes = function(unit, radius, enemy, mode)
		if mode == BOT_MODE_ATTACK then
			return {}
		end
		return nearby(unit, radius, enemy, mode)
	end
	bot._mana, bot._maxMana = 950, 1000
	s.drain = drain
	return s
end

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("lion: full of mana and safe, he fills an empty ally and reports what it got", function()
	local s = lion()
	local ally = Stub.teams[GetTeam()][1]
	ally._mana, ally._maxMana = 100, 1000
	s.X.SkillsComplement()
	T.eq(#s.orders, 1, "one order")
	T.eq(s.orders[1].ability, s.drain, "Mana Drain")
	T.eq(s.orders[1].target, ally, "on the ally at 10%")
	T.ok(printedLine("lion mana%-gift ally=juggernaut mana=100/1000 own=950/1000"), "start line")
	s.channel = true
	Stub.time = 600.5
	s.X.SkillsComplement()
	T.eq(s.cleared, false, "the channel runs on")
	Stub.time = 605.5
	s.channel = false
	ally._mana, s.bot._mana = 400, 650
	s.X.SkillsComplement()
	T.ok(
		printedLine("mana%-gift%-end ally=juggernaut channel=yes secs=5.0 gained=300 paid=300 why=done"),
		"end line: " .. tostring(printedLine("mana%-gift%-end"))
	)
	T.ok(printedLine("mana%-gift%-end .* dist=447 mode="), "the slot 5 and slot 1 spots are 447 apart")
end)

T.test("lion: an enemy hero in the open ends a gift", function()
	local s = lion()
	local ally = Stub.teams[GetTeam()][1]
	ally._mana, ally._maxMana = 100, 1000
	s.X.SkillsComplement()
	s.channel = true
	Stub.time = 600.5
	s.X.SkillsComplement()
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = s.bot._loc + Vector(1000, 0, 0)
	Stub.time = 601.5
	s.X.SkillsComplement()
	T.eq(s.cleared, true, "the channel is stopped")
	s.channel = false
	Stub.time = 602
	s.X.SkillsComplement()
	T.ok(printedLine("mana%-gift%-end .* channel=yes .* why=enemy"), "end line names the enemy")
end)

T.test("lion: the game refuses the order twice, then he stops asking", function()
	local s = lion()
	local ally = Stub.teams[GetTeam()][1]
	ally._mana, ally._maxMana = 100, 1000
	for step = 0, 400 do
		Stub.time = 600 + step * 0.2
		s.X.SkillsComplement()
	end
	T.ok(printedLine("mana%-gift%-end .* channel=no .* refused=2"), "the second refusal")
	local sent = #s.orders
	T.ok(sent > 0 and sent <= 20, "two short tries, got " .. sent .. " orders")
end)

T.test("lion: an enemy illusion is no Mana Drain target", function()
	local s = lion()
	local image = Stub.teams[GetOpposingTeam()][1]
	image._loc = s.bot._loc + Vector(400, 0, 0)
	image.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	s.X.SkillsComplement()
	T.eq(#s.orders, 0, "no order at an image at full health (he drained it for 5 s before)")
end)

T.test("lion: the drain line shows how far the target is from the real hero", function()
	local s = lion()
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = Vector(400, 0, 0)
	-- The engine last saw the real one 700 away from this unit.
	local lastSeen = GetHeroLastSeenInfo
	GetHeroLastSeenInfo = function()
		return { { location = Vector(1100, 0, 0), time_since_seen = 0.1 } }
	end
	s.X.LogDrainTarget(enemy)
	s.X.LogDrainTarget(enemy)
	GetHeroLastSeenInfo = lastSeen
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "lion drain%-target target=.* realDist=700 seen=0.1") then
			count = count + 1
		end
	end
	T.eq(count, 1, "one line per cast")
end)
