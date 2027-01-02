-- bots/lib/systems/duel_rules.lua (#325, maintainer's decisions of 2026-12-29): Q35, a pos 4 / 5 leaves a lane trade
-- against two that the estimate says he loses; Q36, a clear take holds 2 s against the fog count.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/duel_rules")
end

-- Q35 ---------------------------------------------------------------------------------------------------------------

T.test("duel Q35: a support above half HP leaves two heroes on a short estimate (game 254 Io)", function()
	local R = rules()
	local function gang(hp, toKill, toDie, toDieMeas, support)
		return R.LaneGang({ hp = hp, toKill = toKill, toDie = toDie, toDieMeas = toDieMeas, support = support })
	end
	-- Game 254: Io at 82% and 68%, estimates 4.5 and 3.6 s, the kill 15 s.
	local verdict, why, toDie, rule = gang(0.82, 15, 4.5, nil, true)
	T.eq(verdict, "leave", "82%: 4.5 s against 15")
	T.eq(why, "lane-gang", "the why the lane leaves and the lift key on")
	T.near(toDie, 4.5, 1e-6, "the estimate is the time used")
	T.eq(rule, "support")
	T.eq((gang(0.68, 15, 3.6, nil, true)), "leave", "68%: 3.6 s against 15")
	-- A core keeps the 2026-12-25 rule: above half HP only the measured loss counts.
	T.eq(select(2, gang(0.82, 15, 4.5, nil, false)), "trade", "a core trades")
	T.eq(select(2, gang(0.82, 15, 4.5)), "trade", "support unknown: trade")
	-- The limits: 4.5 s or less, and a kill at least twice that.
	T.eq(select(2, gang(0.82, 15, 4.6, nil, true)), "trade", "4.6 s: no danger yet")
	T.eq((gang(0.82, 9, 4.5, nil, true)), "leave", "the kill exactly twice the estimate")
	T.eq(select(2, gang(0.82, 8.9, 4.5, nil, true)), "trade", "the kill under twice the estimate: a trade")
	T.eq(select(2, gang(0.82, 15, nil, nil, true)), "trade", "none of them reaches him")
	T.eq(select(2, gang(0.82, nil, 3, nil, true)), "trade", "no kill read")
	-- Under half HP and a measured danger the old rule decides, with no support tag.
	verdict, why, toDie, rule = gang(0.40, 20, 3.5, nil, true)
	T.eq(verdict, "leave")
	T.eq(rule, nil, "under half HP: the old rule")
	T.eq(select(4, gang(0.65, 13, 4, 3.1, true)), nil, "a measured danger: the old rule")
	T.eq(select(2, gang(0.65, 2.5, 4, 3.1, true)), "kill", "his kill first still stays")
	-- The pure gate.
	T.ok(R.LaneGangSupport(0.5, 4.5, 9), "half HP counts")
	T.ok(not R.LaneGangSupport(0.49, 3, 20), "under half: the low rule's business")
	T.ok(not R.LaneGangSupport(0.9, 0, 20), "no estimate")
	-- The leave is lifted like the other lane leaves.
	local lift = R.LeaveLift({ verdict = "leave", why = "lane-gang", now = 93, hp = 0.82, toKill = 15, toDie = 4.5 })
	T.eq(lift, 0.96, "over Valve's attack 0.95")
end)

T.test("duel Q35: the two-hero lane read of a pos 5 Io above half HP leaves, a pos 1 stays", function()
	local Stub = T.stub
	local function scene(position)
		local bot = Stub.reset({ hero = "npc_dota_hero_wisp", team = TEAM_RADIANT, time = 93 })
		package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
		local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
		R.BotPosition = function()
			return position
		end
		local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
		for i = 1, 5 do
			ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
			theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
		end
		-- 450 of 600 HP (75%); two heroes at 100 a second each: 2.25 s by the estimate. Our 20 a second: 35 s.
		bot._loc, bot._hp, bot._maxHp = Vector(0, 0, 0), 450, 600
		theirs[1]._loc, theirs[2]._loc = Vector(200, 0, 0), Vector(300, 100, 0)
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		bot.GetEstimatedDamageToTarget = function()
			return 60
		end
		for i = 1, 2 do
			theirs[i]._hp, theirs[i]._maxHp = 700, 700
			theirs[i].GetEstimatedDamageToTarget = function()
				return 300
			end
		end
		return bot, R
	end
	local bot, R = scene(5)
	local verdict, _, why = R.Read(bot)
	T.eq(verdict, "leave", "pos 5: 2.25 s against 35")
	T.eq(why, "lane-gang")
	local found = false
	for _, line in ipairs(Stub.printed) do
		found = found or string.find(line, "lane-gang-support act=leave pos=5", 1, true) ~= nil
	end
	T.ok(found, "the lane-gang-support line")
	bot, R = scene(1)
	T.eq((R.Read(bot)), nil, "pos 1: a lane trade, as before")
	for _, line in ipairs(Stub.printed) do
		T.ok(string.find(line, "lane-gang-support", 1, true) == nil, "no support line for a core")
	end
end)

T.test("duel Q35: a support's held leave, pure (DuelRules.LaneGangSupportHeld)", function()
	local R = rules()
	-- The bot's own support leave (bot._laneGangSupportLeave), not the held record (#661 item 3, games 386 / 415).
	local leave = { at = 262, since = 262 }
	T.ok(R.LaneGangSupportHeld(leave, 262.25, 2), "0.25 s after the leave read")
	T.ok(R.LaneGangSupportHeld(leave, 265, 2), "3 s: still held")
	T.ok(not R.LaneGangSupportHeld(leave, 265.1, 2), "past VERDICT_HOLD_SECONDS")
	T.ok(not R.LaneGangSupportHeld(leave, 262.25, 1), "one enemy: not the two-hero read")
	T.ok(not R.LaneGangSupportHeld(nil, 262.25, 2), "no support leave")
end)

T.test("duel Q35: game 328 t=262 Techies, one leave and one line across the 2x edge", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_techies", team = TEAM_RADIANT, time = 262 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	R.BotPosition = function()
		return 4
	end
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
		theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
	end
	bot._loc, bot._maxHp = Vector(0, 0, 0), 600
	theirs[1]._loc, theirs[2]._loc = Vector(200, 0, 0), Vector(300, 100, 0)
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	-- Our 256 per 3 s on a 700 HP hero: toKill = 700 / (256 / 3) = 8.2 s, as in the game.
	bot.GetEstimatedDamageToTarget = function()
		return 256
	end
	-- The two heroes' damage set so the estimate (our HP over their summed rate) is toDieEst.
	local function at(time, health, toDieEst)
		Stub.time, bot._hp = time, health
		for i = 1, 2 do
			theirs[i]._hp, theirs[i]._maxHp = 700, 700
			theirs[i].GetEstimatedDamageToTarget = function()
				return health / toDieEst / 2 * 3
			end
		end
		return R.Read(bot)
	end
	local function supportLines()
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "lane-gang-support act=leave", 1, true) ~= nil then
				n = n + 1
			end
		end
		return n
	end
	-- t=262.0: hp=0.66, toDieEst=4.1, toKill=8.2 (just over 2x): the leave starts.
	T.eq((at(262, 396, 4.1)), "leave", "the support leave")
	T.eq(supportLines(), 1, "its line")
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "the held leave is a support's")
	-- t=262.3: the estimate 4.12 puts the kill just under 2x (a trade read): the leave stays, not renewed.
	T.eq((at(262.3, 396, 4.12)), "leave", "the 2x edge no longer ends the leave")
	T.near(bot._duelHeld.at, 262, 1e-6, "a latched read does not renew the hold")
	-- t=262.6: hp=0.60, toDieEst=3.7: a real leave read again, still the same leave.
	T.eq((at(262.6, 360, 3.7)), "leave")
	T.eq(supportLines(), 1, "one line per leave (game 328 printed a second one here)")
	T.near(bot._duelHeld.at, 262.6, 1e-6, "a real leave read renews the hold")
	T.near(bot._duelHeld.since, 262, 1e-6, "and keeps when the leave began")
	-- t=266: trade reads past VERDICT_HOLD_SECONDS from the last real leave read: the leave ends.
	at(266, 360, 4.12)
	T.ok(not R.LaneGangSupportHeld(bot._laneGangSupportLeave, 266, 2), "the latch has run out")
	-- t=266.3: a new leave prints a new line, sinceLast= since the first.
	T.eq((at(266.3, 360, 3.7)), "leave", "a new leave")
	T.eq(supportLines(), 2, "a new line for a new leave")
	local last = nil
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "lane-gang-support act=leave", 1, true) ~= nil then
			last = line
		end
	end
	T.ok(last ~= nil and string.find(last, "sinceLast=4.3", 1, true) ~= nil, "sinceLast= " .. tostring(last))
end)

-- A pos 4 Lich (as game 415) with two heroes near: R, bot, at(time, health, toDieEst) and the count of printed lines
-- that contain a text.
local function lichScene(time)
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", team = TEAM_RADIANT, time = time })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	R.BotPosition = function()
		return 4
	end
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
		theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
	end
	bot._loc, bot._maxHp = Vector(0, 0, 0), 600
	theirs[1]._loc, theirs[2]._loc = Vector(200, 0, 0), Vector(300, 100, 0)
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	-- Our 256 per 3 s on a 700 HP hero: toKill = 8.2 s.
	bot.GetEstimatedDamageToTarget = function()
		return 256
	end
	local function at(now, health, toDieEst)
		Stub.time, bot._hp = now, health
		for i = 1, 2 do
			theirs[i]._hp, theirs[i]._maxHp = 700, 700
			theirs[i].GetEstimatedDamageToTarget = function()
				return health / toDieEst / 2 * 3
			end
		end
		return R.Read(bot)
	end
	local function lines(text)
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) ~= nil then
				n = n + 1
			end
		end
		return n
	end
	return R, bot, at, lines
end

T.test("duel Q35: game 415 t=182 Lich, one leave and one line through half HP and back (#661 item 3)", function()
	local _, bot, at, lines = lichScene(182)
	-- t=182: hp=0.80, toDieEst=3.7 against toKill=8.2: the support leave and its line.
	T.eq((at(182, 480, 3.7)), "leave", "the support leave")
	T.eq(lines("lane-gang-support act=leave"), 1, "its line")
	-- t=183: HP 0.56. The game's 1-v-1 stay read ended the held record here (Keep why=hp, no line): cleared by hand.
	bot._duelHeld = nil
	-- t=183.7: hp=0.49, toDieEst=2.5: the old under-half rule's leave, no support rule.
	T.eq((at(183.7, 294, 2.5)), "leave", "the under-half leave")
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "it continues the support's leave")
	T.near(bot._duelHeld.since, 182, 1e-6, "the leave began at t=182")
	-- t=185: hp=0.54 after a tango, toDieEst=3.0: the support rule again, the same leave (game 415: a second line,
	-- sinceLast=2.7).
	T.eq((at(185, 324, 3.0)), "leave")
	T.eq(lines("lane-gang-support act=leave"), 1, "one line per leave")
end)

T.test("duel Q35: game 415 t=588 Lich, a cleared held record inside the support's leave prints act=continue", function()
	local _, bot, at, lines = lichScene(588)
	T.eq((at(588, 432, 3.7)), "leave", "the support leave")
	T.eq(lines("lane-gang-support act=leave"), 1, "its line")
	-- Another read cleared the held record with no line (game 415 t=588 -> 589: a second line, sinceLast=0.3).
	bot._duelHeld = nil
	T.eq((at(588.3, 432, 3.7)), "leave", "still the leave")
	T.eq(lines("lane-gang-support act=leave"), 1, "no second act=leave line")
	T.eq(lines("lane-gang-support act=continue"), 1, "the continue line")
	T.eq(lines("held=-"), 1, "it names the held record it found (none)")
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "the held record is a support's leave again")
	T.near(bot._duelHeld.since, 588, 1e-6, "since the leave began")
	-- Cleared again inside the same leave: no second continue line (once per leave).
	bot._duelHeld = nil
	at(588.6, 432, 3.7)
	T.eq(lines("lane-gang-support act=continue"), 1, "once per leave")
	-- Dead: the support's leave ends with the bot.
	bot._alive = false
	at(589, 432, 3.7)
	T.eq(bot._laneGangSupportLeave, nil, "a dead bot has no support leave")
end)

T.test("duel Q35: a support's held leave names every hero near at its leave read, pure (DuelRules.HeldFoe)", function()
	local R = rules()
	-- Game 335 t=585: primal_beast left Techies (target) and Magnus; 1 s later Techies was out of the read.
	local held = {
		verdict = "leave",
		at = 585,
		hp = 0.58,
		target = "techies",
		why = "lane-gang",
		toKill = 13.4,
		toDie = 4.5,
		support = true,
		foes = { "techies", "magnataur" },
	}
	T.ok(R.HeldFoe(held, "techies"), "the held hero")
	T.ok(R.HeldFoe(held, "magnataur"), "another hero near at the leave read")
	T.ok(not R.HeldFoe(held, "lion"), "a hero that was not there")
	T.ok(not R.HeldFoe(held, nil), "no unit")
	T.ok(not R.HeldFoe(nil, "techies"), "nothing held")
	-- The 1-v-1 read (game 335 t=586 duel-leave why=lane-dying target=magnataur) keeps the support's leave.
	local kept, wasHeld, revisit = R.Keep(held, 586, 0.62, "leave", "magnataur", "lane-dying", 22.8, 4.8)
	T.eq(kept, "leave")
	T.eq(wasHeld, true, "the support's held leave stays (no new duel-leave line)")
	T.eq(revisit, nil)
	T.eq(select(3, R.Keep(held, 586, 0.62, "leave", "lion", "lane-dying", 22.8, 4.8)), "target", "a new hero")
	-- The gap read: Magnus alone near counts as the held hero.
	T.eq((R.GapKeep(held, 586, 0.62, 1, R.HeldFoe(held, "magnataur"))), "leave", "kept with Magnus alone near")
	-- Any other held verdict keeps its one hero.
	held.support = nil
	T.ok(not R.HeldFoe(held, "magnataur"), "a core's leave: only its target")
	T.eq(select(3, R.Keep(held, 586, 0.62, "leave", "magnataur", "lane-dying", 22.8, 4.8)), "target", "as before")
	held.support = true
	held.foes = nil
	T.ok(not R.HeldFoe(held, "magnataur"), "a support leave with no foes list: only its target")
end)

T.test("duel Q35: game 335 t=585 primal_beast, one leave and one line across a target switch", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", team = TEAM_RADIANT, time = 585 })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	R.BotPosition = function()
		return 5
	end
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
		theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
	end
	bot._loc, bot._maxHp = Vector(0, 0, 0), 600
	local hit = true
	bot.WasRecentlyDamagedByAnyHero = function()
		return hit
	end
	-- Our 256 per 3 s: 8.2 s on a 700 HP hero (theirs[1], "Techies"; theirs[3] the third hero), 16.4 s on the 1400 HP
	-- theirs[2] ("Magnus").
	bot.GetEstimatedDamageToTarget = function()
		return 256
	end
	for i = 1, 3 do
		theirs[i]._hp, theirs[i]._maxHp = i == 2 and 1400 or 700, i == 2 and 1400 or 700
	end
	local far = Vector(6000, 0, 0)
	-- near: the heroes near (the others far), their damage set so the estimate (our HP over their summed rate) is
	-- toDieEst.
	local function at(time, health, toDieEst, near)
		Stub.time, bot._hp = time, health
		for i = 1, 3 do
			theirs[i]._loc = far + Vector(0, 100 * i, 0)
		end
		for k, i in ipairs(near) do
			theirs[i]._loc = Vector(150 + 100 * k, 0, 0)
			theirs[i].GetEstimatedDamageToTarget = function()
				return health / toDieEst / #near * 3
			end
		end
		return R.Read(bot)
	end
	local function supportLines()
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, "lane-gang-support act=leave", 1, true) ~= nil then
				n = n + 1
			end
		end
		return n
	end
	-- t=585.0: hp=0.60 against "Techies" and "Magnus", toDieEst=3.7: the leave starts, on Techies (the quicker kill).
	T.eq((at(585, 360, 3.7, { 1, 2 })), "leave", "the support leave")
	T.eq(supportLines(), 1, "its line")
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "the held leave is a support's")
	T.ok(bot._duelHeld.target == theirs[1], "on Techies")
	-- t=585.4: Techies out of the read, Magnus and a third hero near, a trade read (4.6 s): the leave stays.
	local verdict, target = at(585.4, 360, 4.6, { 2, 3 })
	T.eq(verdict, "leave", "a target switch no longer ends the leave (game 335: duel-gap why=target)")
	T.ok(target ~= nil, "a target")
	T.near(bot._duelHeld.at, 585, 1e-6, "a latched read does not renew the hold")
	-- t=585.8: no hero hit, Magnus alone near: the gap read keeps the leave on him.
	hit = false
	verdict, target = at(585.8, 360, 4.6, { 2 })
	T.eq(verdict, "leave", "the gap read keeps it")
	T.ok(target == theirs[2], "on Magnus")
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "the support's held leave is still there")
	-- t=586.0: hit by Magnus alone: the 1-v-1 read (game 335 t=586 duel-leave why=lane-dying on Magnus) keeps the
	-- support's held leave instead of writing a plain one.
	hit = true
	at(586, 360, 3.7, { 2 })
	T.ok(bot._duelHeld ~= nil and bot._duelHeld.support == true, "the 1-v-1 read kept the support's leave")
	T.near(bot._duelHeld.since, 585, 1e-6, "the same leave")
	-- t=586.2: hit again by Magnus and the third hero on a leave read: the same leave, no second line (game 335 printed
	-- one here, sinceLast=1.3).
	hit = true
	T.eq((at(586.2, 360, 3.7, { 2, 3 })), "leave")
	T.eq(supportLines(), 1, "one line per leave")
	T.near(bot._duelHeld.since, 585, 1e-6, "the leave began at t=585")
end)

-- Q36 ---------------------------------------------------------------------------------------------------------------

T.test("duel Q36: the fog count's hero names", function()
	local R = rules()
	local names = R.FogNames("naga_siren:lastseen,earthshaker:seen")
	T.ok(names.naga_siren and names.earthshaker, "both names")
	T.eq(next(R.FogNames("-")), nil, "none")
	T.eq(next(R.FogNames(nil)), nil, "no fog read")
	T.eq(R.FogNewHero(names, "earthshaker:seen,naga_siren:cast-vis"), nil, "the same heroes by other sources")
	T.eq(R.FogNewHero(names, "earthshaker:seen,magnataur:seen"), "magnataur", "a new hero")
	T.eq(R.FogNewHero({}, "magnataur:lastseen"), "magnataur", "no hero at the mark: any is new")
	T.eq(R.FogNewHero(nil, "magnataur:lastseen"), nil, "no mark")
end)

T.test("duel Q36: a clear take holds 2 s against a fog leave, unless a new hero or 0.2 HP", function()
	local R = rules()
	local function marked()
		return {
			verdict = "take",
			at = 1107,
			since = 1107,
			hp = 0.8,
			target = "techies",
			why = "wins",
			toKill = 1.5,
			toDie = 9,
			clearAt = 1107,
			fogNames = R.FogNames("magnataur:lastseen"),
		}
	end
	local held = marked()
	local kept, wasHeld, revisit, clearHold =
		R.Keep(held, 1108, 0.78, "leave", "techies", "fog-outnumbered", 1.6, 4, nil)
	T.eq(kept, "take", "held 1 s in")
	T.ok(wasHeld, "the held take")
	T.eq(revisit, nil)
	T.eq(clearHold, "hold")
	T.eq(select(4, R.Keep(held, 1109, 0.78, "leave", "techies", "fog-loses", 1.6, 4)), "hold", "fog-loses too, at 2 s")
	-- A fog-even read would end the take, and the fog leave a moment later would find nothing to hold.
	T.eq((R.Keep(held, 1108, 0.78, nil, "techies", "fog-even", 1.6, 4)), "take", "fog-even held too")
	-- The ends.
	kept, wasHeld, revisit, clearHold = R.Keep(held, 1109.2, 0.78, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "past 2 s")
	T.ok(not wasHeld)
	T.eq(revisit, "fog-outnumbered", "the revisit names the fog read, as before")
	T.eq(clearHold, "expired")
	-- Game 272 t=3397 shape: a hero the take did not know (Magnus seen at full HP is new here).
	held = marked()
	held.fogNames = R.FogNames("-")
	kept, _, _, clearHold = R.Keep(held, 1108, 0.8, "leave", "techies", "fog-outnumbered", 1.6, 4, "magnataur")
	T.eq(kept, "leave", "a new fog hero")
	T.eq(clearHold, "new-fog")
	-- Game 272 t=1107 shape: Undying 0.75 -> 0.53.
	held = marked()
	held.hp = 0.75
	kept, _, _, clearHold = R.Keep(held, 1108, 0.53, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "our HP fell 0.22")
	T.eq(clearHold, "hp")
	T.eq(select(4, R.Keep(held, 1108, 0.56, "leave", "techies", "fog-outnumbered", 1.6, 4)), "hold", "0.19: held")
	-- Another target ends it as before.
	held = marked()
	T.eq(select(4, R.Keep(held, 1108, 0.8, "leave", "lion", "fog-outnumbered", 1.6, 4)), "target")
	-- A dying leave still ends any take at once.
	held = marked()
	kept, _, revisit, clearHold = R.Keep(held, 1107.5, 0.8, "leave", "techies", "team-dying", 1.6, 1.5)
	T.eq(kept, "leave", "team-dying")
	T.eq(revisit, "team-dying")
	T.eq(clearHold, nil, "no clear hold for a dying leave")
	-- A take with no mark: the game 213 / 215 rule, a fog leave ends it at once.
	held = marked()
	held.clearAt, held.fogNames = nil, nil
	kept, _, revisit, clearHold = R.Keep(held, 1107.5, 0.8, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "not a clear take")
	T.eq(revisit, "fog-outnumbered")
	T.eq(clearHold, nil)
	-- A held leave is not a take: nothing to hold.
	T.eq(R.ClearHold({ verdict = "leave", clearAt = 1107, hp = 0.8, target = "techies" }, 1108, 0.8, "techies"), nil)
end)

T.test("duel Q36: Read marks a clear take and logs the hold", function()
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "and RetreatRules.ClearTake(toKill, toDie)", 1, true) ~= nil, "the mark reads the clear take")
	T.ok(
		string.find(src, "clearHeld.fogNames = DuelRules.FogNames(fog ~= nil and fog.heroes or nil)", 1, true) ~= nil,
		"the fog heroes at the mark"
	)
	T.ok(string.find(src, "toKill, toDie, newFog)", 1, true) ~= nil, "Read passes the new fog hero to Keep")
	T.ok(string.find(src, "duel-clear-hold act=%s why=%s", 1, true) ~= nil, "the duel-clear-hold line")
	T.ok(string.find(src, "lane-gang-support act=leave pos=%d", 1, true) ~= nil, "the lane-gang-support line")
end)
