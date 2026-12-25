-- Life Stealer inside an allied hero (#14): bots/lib/systems/infest_rules.lua (when he comes out) and infest_exit.lua (the
-- orders, given from the item-buying think because the engine calls nothing else for him there).
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_life_stealer" })
	return require(GetScriptDirectory() .. "/lib/systems/infest_rules")
end

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("infest: when he comes out of an allied hero", function()
	local R = rules()
	local function why(over)
		local s = { secs = 3, hp = 0.6, near = 0, close = 0, allies = 1 }
		for key, value in pairs(over or {}) do
			s[key] = value
		end
		return R.ExitWhy(s)
	end
	T.eq(why(), "quiet", "nobody near and over half HP")
	T.eq(why({ secs = 0.5 }), nil, "not in the first second")
	T.eq(why({ hp = 0.3 }), nil, "nobody near, but he still heals")
	T.eq(why({ hp = 0.3, secs = 8 }), "long-quiet")
	T.eq(why({ near = 2, close = 1 }), "fight", "two against two, one of them in the blast")
	T.eq(why({ near = 2, close = 0 }), nil, "nobody in the blast yet")
	T.eq(why({ near = 2, close = 0, hp = 0.95 }), "healed")
	T.eq(why({ near = 3, close = 3, hp = 1 }), nil, "two against three: he stays in")
	T.eq(why({ near = 2, close = 0, hp = 0.4, secs = 15 }), "max-stay")
	T.eq(why({ near = 2, close = 2, hp = 0.2, secs = 15 }), nil, "too low to come out into a fight")
	T.eq(why({ near = 5, close = 5, hp = 0.2, secs = 30 }), "hard-max", "never the 13 minutes of game 249")
end)

T.test("infest: inside is read from the cooldown and a silent skill think", function()
	local R = rules()
	T.eq(R.Inside({ now = 10, skillsAt = 8.9, landed = true }), true)
	T.eq(R.Inside({ now = 10, skillsAt = 9.5, landed = true }), false, "his skill think ran half a second ago")
	T.eq(R.Inside({ now = 10, skillsAt = 5, landed = false }), false, "a stun, not a host")
	T.near(R.HpNow(0.2, 3, 10), 0.5, 1e-6, "20% and ten seconds of 3%")
	T.eq(R.HpNow(0.9, 4, 60), 1, "never over full")
	T.eq(R.OutBy({ hostAlive = false, now = 10, try = "action", tryAt = 9.9 }), "host-died")
	T.eq(R.OutBy({ hostAlive = true, now = 10, try = "push", tryAt = 9.5 }), "push")
	T.eq(R.OutBy({ hostAlive = true, now = 10, try = "push", tryAt = 5 }), "itself", "not five seconds later")
	T.eq(R.OutBy({ hostAlive = true, now = 10 }), "itself")
end)

-- Life Stealer in slot 1, Lina in slot 2 as the host, no enemy near. The item-buying script and his hero file are loaded
-- as in the game; s.sent holds the casts that reach the engine under our own wrappers.
local function scene()
	local bot = Stub.reset({ hero = "npc_dota_hero_life_stealer", time = 900 })
	local s = { bot = bot, host = Stub.teams[GetTeam()][2], cooldown = 0, sent = {} }
	for _, method in ipairs({ "Action_UseAbility", "ActionPush_UseAbility", "ActionQueue_UseAbility" }) do
		CDOTA_Bot_Script[method] = function(_, ability)
			s.sent[#s.sent + 1] = method .. " " .. ability:GetName()
		end
	end
	local okItems, items = Stub.load("bots/item_purchase_generic")
	T.ok(okItems, "item_purchase_generic loads: " .. tostring(items))
	local okHero, hero = Stub.load("bots/heroes/hero_life_stealer")
	T.ok(okHero, "hero_life_stealer loads: " .. tostring(hero))
	s.hero = hero
	s.exit = require(GetScriptDirectory() .. "/lib/systems/infest_exit")
	local infest = bot:GetAbilityByName("life_stealer_infest")
	infest.GetCooldownTimeRemaining = function()
		return s.cooldown
	end
	infest.GetSpecialValueInt = function(_, key)
		return key == "self_regen" and 3 or 0
	end
	-- Hidden, as the game file has it.
	bot:GetAbilityByName("life_stealer_consume")._hidden = true
	bot._purchaseFirstAt, bot._openingShopDone = 0, true
	-- His own skill think; target: what he wants to infest, or nil.
	function s.skills(target)
		hero.ConsiderInfest = function()
			return target ~= nil and BOT_ACTION_DESIRE_HIGH or BOT_ACTION_DESIRE_NONE, target
		end
		hero.SkillsComplement()
	end
	-- The item-buying think alone, ten frames a second, with its own once-a-second gate shut. The host's comes after his.
	function s.buy(seconds, hostThinks)
		for _ = 1, math.floor(seconds * 10 + 0.5) do
			Stub.time = Stub.time + 0.1
			bot.lastItemPurchaseFrameProcessTime = Stub.time
			_G.ItemPurchaseThink()
			if hostThinks then
				s.exit.Tick(s.host)
			end
		end
	end
	return s
end

T.test("infest: every way out is tried from the item-buying think, then no ally is a host any more", function()
	local s = scene()
	s.skills(s.host)
	T.eq(#s.sent, 0, "the Infest order itself is on a target")
	T.ok(printedLine("life_stealer infest host=lina"), "the order is logged")
	s.cooldown = 80
	s.buy(2, true)
	T.eq(#s.sent, 0, "he heals for the first seconds")
	T.ok(printedLine("infest%-inside host=lina .*consumeHidden=true"), "the state inside is logged")
	T.eq(s.exit.AllyHostsAllowed(), true)
	s.buy(7, true)
	T.eq(
		table.concat(s.sent, ", "),
		"Action_UseAbility life_stealer_consume, Action_UseAbility life_stealer_consume, "
			.. "ActionPush_UseAbility life_stealer_consume, ActionQueue_UseAbility life_stealer_consume, "
			.. "Action_UseAbility life_stealer_consume, Action_UseAbility life_stealer_consume, "
			.. "Action_UseAbility life_stealer_consume",
		"two plain orders, one pushed, one queued, two from the host's think, then the slow retry"
	)
	T.ok(printedLine("infest%-exit try=action n=1 why=quiet"), "each try is logged with its reason")
	T.ok(printedLine("infest%-exit try=host n=6"))
	T.ok(printedLine("infest%-stuck host=lina .*tries=6"))
	T.eq(s.exit.AllyHostsAllowed(), false, "no second stay like it in this game")
end)

T.test("infest: the order that got him out is named when his skill think runs again", function()
	local s = scene()
	s.skills(s.host)
	s.cooldown = 80
	s.buy(3)
	T.eq(#s.sent, 1)
	Stub.time = Stub.time + 0.1
	s.skills(nil)
	T.ok(printedLine("infest%-out by=action host=lina .*tries=1 why=quiet"))
	T.eq(s.exit.stay, nil, "the stay is over")
	T.eq(s.exit.AllyHostsAllowed(), true)
end)

T.test("infest: a host that died is not read as a way out", function()
	local s = scene()
	s.skills(s.host)
	s.cooldown = 80
	s.buy(3)
	s.host._alive = false
	s.buy(1)
	T.eq(#s.sent, 1, "no order for a dead host: the game throws him out")
	s.skills(nil)
	T.ok(printedLine("infest%-out by=host%-died"))
end)

T.test("infest: an order that never landed, or went to a creep, is no stay", function()
	local s = scene()
	s.skills(s.host)
	s.buy(6)
	T.eq(#s.sent, 0, "Infest has no cooldown: he is stunned, not inside")
	T.eq(s.exit.stay, nil)
	s.skills(s.host)
	T.ok(s.exit.stay ~= nil)
	s.skills(Stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = GetTeam(), loc = s.bot._loc }))
	T.eq(s.exit.stay, nil, "the creep is the host now")
end)

T.test("infest: an enemy's image does not bring him out of a creep, a real hero does", function()
	local s = scene()
	s.bot._hp = 0.6 * s.bot._maxHp
	local creep = Stub.newUnit({ name = "npc_dota_creep_goodguys_melee", team = GetTeam(), loc = s.bot._loc })
	creep:GetAbilityByName("life_stealer_consume").IsFullyCastable = function()
		return true
	end
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = s.bot._loc + Vector(400, 0, 0)
	enemy.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	s.hero.MinionThink(creep)
	T.eq(#s.sent, 0, "an image")
	enemy.HasModifier = function()
		return false
	end
	Stub.time = Stub.time + 1
	s.hero.MinionThink(creep)
	T.eq(s.sent[1], "Action_UseAbility life_stealer_consume", "a hero")
end)
