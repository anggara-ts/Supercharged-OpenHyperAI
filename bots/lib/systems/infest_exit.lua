-- Life Stealer inside an allied hero (#14): the reads and the orders that bring him out. The rules and the evidence are
-- in infest_rules.lua.
--
-- The one function the engine still calls for him there is ItemPurchaseThink, so item_purchase_generic.lua wraps it
-- with X.Wrap. hero_life_stealer.lua calls X.Order with every Infest order on an allied hero and X.SkillsRan at the top
-- of his skill think, which runs again as soon as he is out. Outside a stay the wrap costs one field read per call.
--
-- What reads for a hidden hero is not known (global_overrides.lua answers false or nil for a unit that cannot be seen),
-- so nothing here depends on his modifiers or his location: the stay is read from Infest's cooldown and the silence of
-- his skill think, the enemies from the host.
--
-- Log, [SHy-LIFESTEALER] t= life_stealer ...: infest host= hp= (the order); infest-inside (once per stay, what his handle
-- reads); infest-exit try= n= why= ... act= queued= (the think after each order); infest-stuck (every order failed);
-- infest-out by=<the order|host-died|itself> secs= tries= why=.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/infest_rules")

local X = {}
-- The running stay or nil. The module is one table per team, shared by the bots of that team.
X.stay = nil
-- True once every order of a stay failed.
X.stuck = false

local TICK = 0.2
local METHODS = {
	action = "Action_UseAbility",
	push = "ActionPush_UseAbility",
	queue = "ActionQueue_UseAbility",
	host = "Action_UseAbility",
	retry = "Action_UseAbility",
}

local function say(text, ...)
	local ok, body = pcall(string.format, text, ...)
	pcall(print, string.format("[SHy-LIFESTEALER] t=%.0f life_stealer %s", DotaTime(), ok and body or text))
end

local function shortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "^npc_dota_hero_", ""))
end

-- tostring of a read that may fail on a hidden hero.
local function try(f, ...)
	local ok, value = pcall(f, ...)
	return ok and tostring(value) or "error"
end

local function alive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end

-- His HP share from the engine, nil when it does not read.
local function healthShare(bot)
	local okHp, hp = pcall(bot.OriginalGetHealth, bot)
	local okMax, maxHp = pcall(bot.OriginalGetMaxHealth, bot)
	if okHp and okMax and type(hp) == "number" and type(maxHp) == "number" and hp > 0 and maxHp > 0 then
		return hp / maxHp
	end
	return nil
end

local function actions(bot)
	return try(bot.GetCurrentActionType, bot), try(bot.NumQueuedActions, bot)
end

function X.AllyHostsAllowed()
	return Rules.ALLY_HOSTS and not X.stuck
end

-- An Infest order on another target than an allied hero: an order on one that has not landed is void.
function X.Forget()
	if X.stay ~= nil and X.stay.insideAt == nil then
		X.stay = nil
	end
end

-- An Infest order on an allied hero; it repeats while he walks to the host.
function X.Order(bot, host)
	local now = DotaTime()
	local stay = X.stay
	local hostId = host:GetPlayerID()
	if stay == nil or stay.insideAt ~= nil or stay.hostId ~= hostId then
		stay = {
			bot = bot,
			playerId = bot:GetPlayerID(),
			hostId = hostId,
			hostName = shortName(host),
			tries = 0,
		}
		X.stay = stay
		say("infest host=%s hp=%.2f", stay.hostName, healthShare(bot) or -1)
	end
	stay.host, stay.orderAt, stay.skillsAt = host, now, now
	stay.hp = healthShare(bot) or stay.hp or 0
end

-- From the top of his skill think: he is not inside an allied hero now.
function X.SkillsRan()
	local stay = X.stay
	if stay == nil then
		return
	end
	local now = DotaTime()
	if stay.insideAt == nil then
		stay.skillsAt = now
		if now - stay.orderAt > Rules.LAND_SECONDS then
			X.stay = nil
		end
		return
	end
	X.stay = nil
	local by = Rules.OutBy({ hostAlive = alive(stay.host), now = now, try = stay.try, tryAt = stay.tryAt })
	if METHODS[by] ~= nil then
		X.stuck = false
	end
	say(
		"infest-out by=%s host=%s secs=%.1f tries=%d why=%s hp=%.2f",
		by,
		stay.hostName,
		now - stay.insideAt,
		stay.tries,
		stay.why or "-",
		healthShare(stay.bot) or -1
	)
end

-- Consume on his handle. Our own cast wrapper lets this hidden ability through (global_overrides.lua IsHiddenByDesign).
local function order(stay, name)
	stay.try, stay.tryAt = name, DotaTime()
	local bot = stay.bot
	pcall(function()
		bot[METHODS[name]](bot, bot:GetAbilityByName("life_stealer_consume"))
	end)
end

local function read(stay, bot, now)
	local secs = now - stay.insideAt
	local at = stay.host:GetLocation()
	local enemies = Fu.GetEnemiesNearLoc(at, Rules.NEAR)
	local close, allies = 0, 0
	for _, enemy in ipairs(enemies) do
		if GetUnitToLocationDistance(enemy, at) <= Rules.CLOSE then
			close = close + 1
		end
	end
	for _, ally in ipairs(Fu.GetAlliesNearLoc(at, Rules.NEAR)) do
		if ally:GetPlayerID() ~= stay.playerId then
			allies = allies + 1
		end
	end
	return {
		secs = secs,
		hp = healthShare(bot) or Rules.HpNow(stay.hp, stay.regen, secs),
		near = #enemies,
		close = close,
		allies = allies,
	}
end

local function goneIn(stay, bot, infest)
	stay.insideAt = stay.skillsAt
	stay.regen = infest:GetSpecialValueInt("self_regen")
	local consume = bot:GetAbilityByName("life_stealer_consume")
	local act, queued = actions(bot)
	say(
		"infest-inside host=%s seen=%s hp=%.2f hp0=%.2f regen=%s consumeHidden=%s consumeReady=%s infestHidden=%s cd=%.0f act=%s queued=%s",
		stay.hostName,
		try(bot.CanBeSeen, bot),
		healthShare(bot) or -1,
		stay.hp,
		tostring(stay.regen),
		consume ~= nil and try(consume.IsHidden, consume) or "nil",
		consume ~= nil and try(consume.IsFullyCastable, consume) or "nil",
		try(infest.IsHidden, infest),
		infest:GetCooldownTimeRemaining(),
		act,
		queued
	)
end

-- The think after an order: what the engine made of it.
local function logTry(stay, bot)
	local t = stay.sent
	stay.sent = nil
	local consume = bot:GetAbilityByName("life_stealer_consume")
	local act, queued = actions(bot)
	say(
		"infest-exit try=%s n=%d why=%s secs=%.1f hp=%.2f near=%d close=%d allies=%d hidden=%s act=%s queued=%s",
		t.name,
		t.n,
		t.why,
		t.read.secs,
		t.read.hp,
		t.read.near,
		t.read.close,
		t.read.allies,
		consume ~= nil and try(consume.IsHidden, consume) or "nil",
		act,
		queued
	)
end

-- Every ItemPurchaseThink call while a stay is on. bot: the bot whose think this is.
function X.Tick(bot)
	local stay = X.stay
	if stay == nil or bot == nil then
		return
	end
	local id = bot:GetPlayerID()
	if id == stay.hostId then
		if stay.ask then
			stay.ask = nil
			order(stay, "host")
		end
		return
	end
	local now = DotaTime()
	if id ~= stay.playerId or now < (stay.nextAt or -999) then
		return
	end
	stay.nextAt = now + TICK
	if not alive(bot) then
		X.stay = nil
		return
	end
	if stay.insideAt == nil then
		local infest = bot:GetAbilityByName("life_stealer_infest")
		local landed = infest ~= nil and infest:GetCooldownTimeRemaining() > 0
		if Rules.Inside({ now = now, skillsAt = stay.skillsAt, landed = landed }) then
			goneIn(stay, bot, infest)
		elseif now - stay.orderAt > Rules.LAND_SECONDS then
			X.stay = nil
		end
		return
	end
	if stay.sent ~= nil then
		logTry(stay, bot)
	end
	-- A dead host throws him out by itself.
	if now < (stay.nextTryAt or -999) or not alive(stay.host) then
		return
	end
	local facts = read(stay, bot, now)
	local why = Rules.ExitWhy(facts)
	if why == nil then
		return
	end
	stay.why = why
	if stay.tries >= #Rules.TRIES then
		if not X.stuck then
			X.stuck = true
			say("infest-stuck host=%s secs=%.1f tries=%d", stay.hostName, facts.secs, stay.tries)
		end
		stay.nextTryAt = now + Rules.RETRY_GAP
		order(stay, "retry")
		return
	end
	stay.tries = stay.tries + 1
	stay.nextTryAt = now + Rules.TRY_GAP
	local name = Rules.TRIES[stay.tries]
	stay.sent = { name = name, n = stay.tries, why = why, read = facts }
	if name == "host" then
		stay.ask = true
	else
		order(stay, name)
	end
end

-- ItemPurchaseThink with the exit in front of it. getBot() returns the bot of that script. An error ends the stay's
-- handling (one line) and never the item buying.
function X.Wrap(think, getBot)
	if type(think) ~= "function" then
		return think
	end
	return function(...)
		if X.stay ~= nil then
			local ok, err = pcall(X.Tick, getBot())
			if not ok then
				X.stay = nil
				say("infest-error %s", tostring(err))
			end
		end
		return think(...)
	end
end

return X
