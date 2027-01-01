-- Echo Slam after a jump (#228), bots/heroes/hero_earthshaker.lua: the slam comes although another order took the rest
-- of the queue.
local T = ...
local Stub = T.stub

local function lines(text)
	local count = 0
	for _, line in ipairs(Stub.printed) do
		count = count + (string.find(line, text, 1, true) and 1 or 0)
	end
	return count
end

-- Earthshaker has decided to jump next to three enemy heroes, and his orders are in the queue. via: "blink" or "totem".
-- s.queue: what is queued, s.cast: what he was told to cast at once, s.jumpReady: the Blink or the Totem is off
-- cooldown.
local function jumping(via)
	local bot = Stub.reset({ hero = "npc_dota_hero_earthshaker", time = 2625 })
	local s = { bot = bot, queue = {}, cast = {}, jumpReady = true, slamReady = true }
	local function queued(_, ability)
		s.queue[#s.queue + 1] = ability:GetName()
	end
	bot.ActionQueue_UseAbilityOnLocation = queued
	bot.ActionQueue_UseAbility = queued
	bot.NumQueuedActions = function()
		return #s.queue
	end
	bot.Action_UseAbility = function(_, ability)
		s.cast[#s.cast + 1] = ability:GetName()
	end
	bot._items[0] = Stub.newAbility("item_blink", bot, false)
	local totem = bot:GetAbilityByName("earthshaker_enchant_totem")
	totem.GetSpecialValueFloat = function(_, key)
		return key == "scepter_leap_duration" and 0.8 or 0
	end
	totem.GetCastPoint = function()
		return 0.5
	end
	local jumpAbility = via == "blink" and bot._items[0] or totem
	jumpAbility.IsFullyCastable = function()
		return s.jumpReady
	end
	bot:GetAbilityByName("earthshaker_echo_slam").IsFullyCastable = function()
		return s.slamReady
	end
	local ok, hero = Stub.load("bots/heroes/hero_earthshaker")
	T.ok(ok, "hero_earthshaker loads: " .. tostring(hero))
	local spot = bot._loc + Vector(1000, 0, 0)
	s.enemies = Stub.teams[GetOpposingTeam()]
	for i = 1, 3 do
		s.enemies[i]._loc = spot + Vector(100 * i, 0, 0)
	end
	local isDeciding = true
	local function none()
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local function jump()
		if isDeciding and (via == "totem" or hero.HasBlink()) then
			return BOT_ACTION_DESIRE_HIGH, spot
		end
		return none()
	end
	hero.ConsiderBlinkSlam = via == "blink" and jump or none
	hero.ConsiderTotemSlam = via == "totem" and jump or none
	hero.ConsiderEchoSlam, hero.ConsiderEnchantTotem, hero.ConsiderFissure = none, none, none
	hero.SkillsComplement()
	isDeciding = false
	-- He is there, and an order of his mode has replaced what was left in the queue.
	function s.lands()
		s.jumpReady, s.queue = false, {}
		bot._loc = spot
	end
	function s.think(seconds)
		Stub.time = Stub.time + seconds
		hero.SkillsComplement()
		return table.concat(s.cast, " ")
	end
	return s
end

T.test("earthshaker: the slam follows the Blink although another order took the rest of the queue", function()
	local s = jumping("blink")
	T.eq(table.concat(s.queue, " "), "item_blink earthshaker_echo_slam", "the queue")
	s.lands()
	T.eq(s.think(0.1), "earthshaker_echo_slam", "the first think after it")
	T.eq(lines("slam why=after-blink heroes=3 "), 1, "logged")
	s.slamReady = false
	T.eq(s.think(0.1), "earthshaker_echo_slam", "once")
	T.eq(lines("jump-slam-missed"), 0, "not missed")
end)

T.test("earthshaker: while the queue still holds the slam it is left alone", function()
	local s = jumping("blink")
	s.lands()
	s.queue = { "earthshaker_echo_slam" }
	T.eq(s.think(0.05), "", "it comes out of the queue")
	s.queue = {}
	T.eq(s.think(0.1), "earthshaker_echo_slam", "gone: now by the memory")
end)

T.test("earthshaker: no slam by the memory before the Blink, for one hero or silenced", function()
	local s = jumping("blink")
	s.queue = {}
	T.eq(s.think(0.1), "", "the Blink has not gone out")
	T.eq(s.think(1.0), "", "and the time is over")
	T.eq(lines("jump-slam-missed via=blink jumped=no secs=1.1 heroes=0"), 1, "logged")
	s.lands()
	T.eq(s.think(0.1), "", "a later Blink is not this one")

	s = jumping("blink")
	s.lands()
	for i = 2, 3 do
		s.enemies[i]._loc = Vector(5000, 5000, 0)
	end
	T.eq(s.think(0.1), "", "one hero left there")
	T.eq(s.think(1.0), "")
	T.eq(lines("jump-slam-missed via=blink jumped=yes secs=1.1 heroes=1"), 1, "logged")

	s = jumping("blink")
	s.lands()
	local isSilenced = true
	s.bot.IsSilenced = function()
		return isSilenced
	end
	T.eq(s.think(0.1), "", "silenced")
	isSilenced = false
	T.eq(s.think(0.5), "earthshaker_echo_slam", "free again within the second")
end)

T.test("earthshaker: after the Scepter leap the slam waits for the landing", function()
	local s = jumping("totem")
	T.eq(table.concat(s.queue, " "), "earthshaker_enchant_totem earthshaker_echo_slam", "the queue")
	s.jumpReady, s.queue = false, {}
	T.eq(s.think(1.2), "", "0.5 s to cast, 0.8 s in the air")
	s.lands()
	T.eq(s.think(0.2), "earthshaker_echo_slam", "landed")
	T.eq(lines("slam why=after-totem heroes=3 "), 1, "logged")
end)
