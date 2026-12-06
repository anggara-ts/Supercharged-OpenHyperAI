-- "Last will" (#48): bots/lib/systems/last_will_rules.lua (the dying trigger, the spell pick), the spell table
-- bots/lib/data/last_will_spells.lua, and bots/lib/systems/last_will.lua on the stub.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_muerta" })
	return require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
end

-- Feeds health samples (t, hp) every 0.1s from `from` to `to` with hp(t), returns the samples and the ttd at `to`.
local function feed(R, from, to, hpAt)
	local samples
	local t = from
	while t <= to + 1e-9 do
		samples = R.HpSample(samples, t, hpAt(t))
		t = t + 0.1
	end
	return samples, R.SecondsToDie(samples, to, hpAt(to))
end

-- Game 112, 14:36-14:39: Muerta (about 1000 max HP) flat at 23% through her TP, then Slark 0.23 -> 0.14 -> 0.03 in
-- about a second.
local function muertaHp(t)
	if t <= 878.0 then
		return 230
	elseif t <= 878.5 then
		return 230 - (t - 878.0) / 0.5 * 90
	end
	return math.max(30, 140 - (t - 878.5) / 0.5 * 110)
end

T.test("last will: the burst after flat HP reads as dying by 14% (game 112 Muerta)", function()
	local R = rules()
	-- Flat HP: no loss, no estimate (the 2s average read ttd=33.5 here).
	local _, flat = feed(R, 876.0, 878.0, muertaHp)
	T.eq(flat, nil, "flat HP: not losing HP")
	-- 0.14 at 878.5: about 0.8s left at the loss of the last half second.
	local samples, ttd = feed(R, 876.0, 878.5, muertaHp)
	T.ok(ttd ~= nil and ttd < R.DYING_SECONDS, "dying by hp 0.14: ttd=" .. tostring(ttd))
	local drops = R.Drops(samples, 878.5, 140)
	T.ok(drops >= R.MIN_DROPS, "hit after hit: drops=" .. drops)
	T.eq((R.Dying(ttd, 0.14, true, drops)), true, "the trigger fires")
	-- A sample less than RATE_MIN_SPAN old alone gives no estimate (one tick of noise).
	local short = R.HpSample(nil, 10.0, 500)
	short = R.HpSample(short, 10.2, 400)
	T.eq(R.SecondsToDie(short, 10.2, 400), nil, "0.2s of samples is too short")
end)

T.test("last will: the dying gates", function()
	local R = rules()
	T.eq((R.Dying(nil, 0.1, true, 3)), false, "not losing HP")
	T.eq((R.Dying(2.0, 0.1, true, 3)), false, "dies in 2s: not yet")
	T.eq((R.Dying(1.0, 0.6, true, 3)), false, "above 50% HP")
	T.eq((R.Dying(1.0, 0.3, false, 3)), false, "no enemy hero hit it (creeps, tower: the creep-low rule)")
	T.eq((R.Dying(1.0, 0.3, true, 3)), true, "dying")
	T.eq((R.Dying(1.0, 0.3, true, 1)), false, "one hit at 30%: not yet")
	T.eq((R.Dying(1.0, 0.15, true, 1)), true, "one hit under 20%: the next one kills")
	-- Regeneration is not a loss.
	local samples = R.HpSample(nil, 5.0, 300)
	samples = R.HpSample(samples, 5.5, 350)
	T.eq(R.SecondsToDie(samples, 5.5, 350), nil, "healing")
	-- Samples older than HP_KEEP drop out.
	samples = R.HpSample(samples, 9.0, 350)
	T.eq(#samples, 1, "old samples dropped")
	-- A clock that went back starts over.
	samples = R.HpSample(samples, 1.0, 350)
	T.eq(#samples, 1, "new list")
end)

T.test("last will: one nuke and then nothing does not arm the trigger", function()
	local R = rules()
	-- 750 -> 450 of 1000 HP in one sample at t=10.05, then flat: the fastest loss still reads about 0.6s to live.
	local hpAt = function(t)
		return t < 10.05 and 750 or 450
	end
	for _, now in ipairs({ 10.4, 10.5, 10.6, 10.8 }) do
		local samples, ttd = feed(R, 9.0, now, hpAt)
		local drops = R.Drops(samples, now, 450)
		T.eq(drops, 1, "one drop at t=" .. now)
		T.eq((R.Dying(ttd, 0.45, true, drops)), false, "no last will for one nuke at t=" .. now)
	end
end)

T.test("last will: a TP is broken only when the bot dies before it lands", function()
	local R = rules()
	T.eq(R.TpBreak(0.6, 0.9), true, "dies first")
	T.eq(R.TpBreak(1.2, 0.5), false, "the TP lands first")
	T.eq(R.TpBreak(nil, 2.0), false, "not losing HP")
end)

T.test("last will: saves before disables, then vs, range and time", function()
	local R = rules()
	local save = { kind = "save", ready = true, delay = 0.35, inRange = true, targetOk = true, vs = "physical" }
	local disable = { kind = "disable", ready = true, delay = 0.3, inRange = true, targetOk = true }
	T.eq((R.Pick({ disable, save }, { ttd = 1.0, physical = true })), 2, "the save first, though listed second")
	T.eq((R.Pick({ disable, save }, { ttd = 1.0, physical = false })), 1, "a physical save vs spells: the disable")
	local index, why = R.Pick({ save }, { ttd = 1.0, physical = false })
	T.eq(index, nil, "nothing")
	T.eq(why, "vs", "why=vs")
	index, why = R.Pick({ save }, { ttd = 0.3, physical = true })
	T.eq(why, "too-slow", "0.35s transform with 0.3s left")
	local far = { kind = "disable", ready = true, delay = 0, inRange = false, targetOk = true }
	index, why = R.Pick({ far }, { ttd = 1.0, physical = true })
	T.eq(why, "out-of-range", "out of range")
	local immune = { kind = "disable", ready = true, delay = 0, inRange = true, targetOk = false }
	index, why = R.Pick({ immune }, { ttd = 1.0, physical = true })
	T.eq(why, "immune", "magic immune")
	index, why = R.Pick({ { kind = "save", ready = false } }, { ttd = 1.0, physical = true })
	T.eq(why, "none-ready", "on cooldown")
	T.eq((R.Pick({ { kind = "disable", ready = true, delay = 0, inRange = true, targetOk = true, vs = "magic" } }, {
		ttd = 1.0,
		physical = false,
	})), 1, "a silence when no hero right-clicks")
end)

T.test("last will: every listed spell is the hero's, with a valid shape", function()
	Stub.reset({ hero = "npc_dota_hero_muerta" })
	local spells = require(GetScriptDirectory() .. "/lib/data/last_will_spells")
	local abilities = assert(loadstring(T.read("tests/data/hero_abilities.lua"), "hero_abilities"))()
	local casts = { none = true, self = true, unit = true, point = true, aoe = true, escape = true }
	local count = 0
	for hero, list in pairs(spells) do
		T.ok(abilities[hero] ~= nil, hero .. ": a hero in the game data")
		T.ok(#T.read("bots/heroes/hero_" .. hero .. ".lua") > 0, hero .. ": has a hero file")
		local names = {}
		for _, entry in ipairs(abilities[hero] or {}) do
			names[string.match(entry, "^[^|]+")] = true
		end
		for _, spec in ipairs(list) do
			count = count + 1
			T.ok(names[spec.name], hero .. ": " .. tostring(spec.name) .. " is one of its abilities")
			T.ok(spec.kind == "save" or spec.kind == "disable", spec.name .. ": kind")
			T.ok(casts[spec.cast], spec.name .. ": cast")
			T.ok(type(spec.delay) == "number" and spec.delay >= 0 and spec.delay < 1.5, spec.name .. ": delay")
			T.ok(spec.vs == nil or spec.vs == "physical" or spec.vs == "magic", spec.name .. ": vs")
			T.ok(
				spec.buff == nil or (spec.kind == "save" and string.find(spec.buff, "^modifier_") ~= nil),
				spec.name .. ": buff"
			)
			if spec.kind == "disable" then
				T.ok(spec.cast == "unit" or spec.cast == "point" or spec.cast == "aoe", spec.name .. ": a disable aims")
			end
			if spec.cast == "aoe" then
				T.ok(type(spec.radius) == "number" and spec.radius > 0, spec.name .. ": radius")
			end
		end
	end
	T.ok(count >= 30, "spells listed: " .. count)
end)

-- The system on the stub: Muerta, Slark hitting her, HP as in game 112.
local function muertaGame(opts)
	opts = opts or {}
	local bot = Stub.reset({ hero = "npc_dota_hero_muerta", time = 876 })
	local slark = Stub.teams[TEAM_DIRE][1]
	slark._name = "npc_dota_hero_slark"
	slark._loc = bot._loc + Vector(150, 0, 0)
	slark.GetAttackTarget = function()
		return bot
	end
	local veil = bot:GetAbilityByName("muerta_pierce_the_veil")
	veil.IsTrained = function()
		return true
	end
	local ready = true
	veil.IsFullyCastable = function()
		return ready
	end
	local cast = nil
	bot.Action_UseAbility = function(_, ability)
		cast = ability:GetName()
		ready = false
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return Stub.time > 878.0
	end
	if opts.tpLeftAt then
		bot.IsChanneling = function()
			return cast == nil
		end
		bot.HasModifier = function(_, name)
			return name == "modifier_teleporting" and cast == nil
		end
		bot.GetModifierByName = function(_, name)
			return name == "modifier_teleporting" and 2 or -1
		end
		bot.GetModifierRemainingDuration = function()
			return opts.tpLeftAt(Stub.time)
		end
	end
	local LastWill = require(GetScriptDirectory() .. "/lib/systems/last_will")
	local castAt, castHp = nil, nil
	local t = 876.0
	while t <= (opts.untilT or 880.0) + 1e-9 do
		Stub.time = t
		bot._hp = muertaHp(t)
		local owned = LastWill.Think(bot)
		if owned and castAt == nil and cast ~= nil then
			castAt, castHp = t, bot._hp / bot._maxHp
		end
		t = t + 0.1
	end
	return cast, castAt, castHp
end

local function printedWith(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("last will: Muerta casts Pierce the Veil on Slark's burst, not before (game 112)", function()
	local cast, castAt, castHp = muertaGame({ untilT = 883.0 })
	T.eq(cast, "muerta_pierce_the_veil", "the save went out")
	T.ok(castAt ~= nil and castAt > 878.0, "only once she was losing HP: t=" .. tostring(castAt))
	T.ok(castHp ~= nil and castHp >= 0.1, "while she still had HP: " .. tostring(castHp))
	local line = printedWith("last-will spell=muerta_pierce_the_veil kind=save")
	T.ok(line ~= nil and string.find(line, "vs=physical", 1, true) ~= nil, "logged: " .. tostring(line))
	-- The stub never shows her buff: judged on the 4s timer, not at 1.5s (game 120).
	local result = printedWith("last-will-result spell=muerta_pierce_the_veil")
	T.ok(result ~= nil, "the result line")
	T.ok(result ~= nil and string.find(result, "judge=timer buffSecs=unseen", 1, true) ~= nil, tostring(result))
	T.ok(result ~= nil and string.find(result, "alive=yes", 1, true) ~= nil, "she lived")
end)

T.test("last will: the result waits for the save's buff to end (game 120 Dazzle)", function()
	local R = rules()
	-- Game 120: Shallow Grave at 555, judged alive at 556.5 inside the Grave, dead at 559.
	local grave = { at = 555.0, buff = "modifier_dazzle_shallow_grave" }
	local own = function(buffOn)
		return { alive = true, deathsMoved = false, own = true, buffOn = buffOn }
	end
	T.eq((R.Verdict(grave, 555.3, own(true))), "wait", "the Grave is on")
	T.eq((R.Verdict(grave, 556.5, own(true))), "wait", "no verdict at 1.5s inside the Grave")
	T.eq((R.Verdict(grave, 558.0, { alive = true, deathsMoved = false, own = false })), "wait", "a teammate waits")
	local verdict, judge = R.Verdict(grave, 559.0, { alive = false, own = false })
	T.eq(verdict, "dead", "dead at 559, seen by a teammate")
	T.eq(judge, "death", "judge=death")
	-- Lived: judged BUFF_GRACE after the Grave ends.
	local lived = { at = 555.0, buff = "modifier_dazzle_shallow_grave" }
	R.Verdict(lived, 555.3, own(true))
	T.eq((R.Verdict(lived, 559.5, own(true))), "wait", "still in the Grave")
	T.eq((R.Verdict(lived, 560.3, own(false))), "wait", "the Grave just ended")
	verdict, judge = R.Verdict(lived, 561.5, own(false))
	T.eq(verdict, "alive", "alive 1s after the Grave")
	T.eq(judge, "buff", "judge=buff")
	T.near(lived.buffGoneAt - lived.buffSeenAt, 5.0, 1e-6, "buff seconds")
	-- No buff (a disable, an escape) or a name never seen: RESULT_TIMER after the cast.
	local stun = { at = 100.0 }
	T.eq((R.Verdict(stun, 103.9, own(false))), "wait", "before the timer")
	verdict, judge = R.Verdict(stun, 104.0, own(false))
	T.eq(verdict, "alive", "the timer")
	T.eq(judge, "timer", "judge=timer")
	local unseen = { at = 100.0, buff = "modifier_wrong_name" }
	T.eq((R.Verdict(unseen, 104.0, own(false))), "alive", "a buff never seen falls back to the timer")
	-- A buff that never ends (False Promise is 10s at most): the cap.
	local long = { at = 100.0, buff = "modifier_oracle_false_promise_timer" }
	R.Verdict(long, 100.3, own(true))
	T.eq((R.Verdict(long, 111.0, own(true))), "wait", "inside the cap")
	verdict, judge = R.Verdict(long, 112.0, own(true))
	T.eq(verdict, "alive", "capped")
	T.eq(judge, "cap", "judge=cap")
	-- Back alive with more deaths: nobody saw the death (the whole team was dead), no late line.
	T.eq((R.Verdict({ at = 2174.0 }, 2227.0, { alive = true, deathsMoved = true, own = true })), "drop", "dropped")
end)

T.test("last will: a dead caster's result is printed by a teammate at once", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_dazzle", time = 555 })
	local ally = Stub.teams[bot._team][2]
	local LastWill = require(GetScriptDirectory() .. "/lib/systems/last_will")
	LastWill.pending[bot:GetPlayerID()] = {
		hero = "dazzle",
		spell = "dazzle_shallow_grave",
		kind = "save",
		buff = "modifier_dazzle_shallow_grave",
		target = "self",
		at = 555.0,
		hp = 0.1,
		deaths = 0,
	}
	Stub.time = 557.0
	LastWill.Think(ally)
	T.eq(printedWith("last-will-result"), nil, "alive: no line yet")
	bot._alive = false
	Stub.time = 559.0
	LastWill.Think(ally)
	local line = printedWith("last-will-result spell=dazzle_shallow_grave")
	T.ok(line ~= nil and string.find(line, "dazzle", 1, true) ~= nil, tostring(line))
	T.ok(line ~= nil and string.find(line, "alive=no", 1, true) ~= nil, "alive=no")
	T.ok(line ~= nil and string.find(line, "after=4.0 judge=death", 1, true) ~= nil, "at once: " .. tostring(line))
	T.eq(LastWill.pending[bot:GetPlayerID()], nil, "no second line at the respawn")
end)

T.test("last will: a TP that lands first is kept; one that does not is broken", function()
	local cast = muertaGame({
		tpLeftAt = function()
			return 0.05
		end,
	})
	T.eq(cast, nil, "the TP lands before she dies")
	T.ok(printedWith("last-will-none why=tp-lands") ~= nil, "said why")
	local castTp = muertaGame({
		tpLeftAt = function(t)
			return math.max(0, 880.0 - t)
		end,
	})
	T.eq(castTp, "muerta_pierce_the_veil", "she dies before the TP lands: the TP is broken for the save")
	T.ok(printedWith("tp-break why=dying") ~= nil, "tp-break line")
end)

T.test("last will: a hero with no list only logs", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_sniper", time = 100 })
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	local LastWill = require(GetScriptDirectory() .. "/lib/systems/last_will")
	local owned = false
	for step = 0, 10 do
		Stub.time = 100 + step * 0.1
		bot._hp = 300 - step * 25
		owned = LastWill.Think(bot) or owned
	end
	T.eq(owned, false, "no order")
	T.ok(printedWith("last-will-none why=no-list") ~= nil, "logged once")
end)
