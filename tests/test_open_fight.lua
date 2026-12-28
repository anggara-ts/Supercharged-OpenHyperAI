-- bots/lib/systems/open_fight_rules.lua and open_fight.lua (#228): two or more enemy heroes disabled at once is an opened
-- fight, and the allies near follow it. The case: game 253, 39:13 (t=2353), Dire's top T1. Earthshaker slammed three of
-- four; Life Stealer and Lion, 700 away at full HP, were sent back by the lane forecast (`forecast-hold why=hold-only`),
-- Earthshaker left as outnumbered (`allies=2 visible=4`) and died.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/open_fight_rules")
end

local function lines(pattern)
	local count, last = 0, nil
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			count, last = count + 1, line
		end
	end
	return count, last
end

local function stun(unit, on)
	unit.IsStunned = function()
		return on
	end
end

-- The bot at (0, 0), Earthshaker 700 ahead, Life Stealer beside the bot; four of theirs round (950, 0), three stunned;
-- everybody else far away.
local function scene(hero)
	local bot = Stub.reset({ hero = hero or "npc_dota_hero_lion", team = TEAM_RADIANT, time = 2353 })
	local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		ours[i]._loc = Vector(-6000 + 100 * i, -9000, 0)
		theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
	end
	bot._loc, ours[2]._loc, ours[3]._loc = Vector(0, 0, 0), Vector(700, 0, 0), Vector(0, 150, 0)
	theirs[1]._loc, theirs[2]._loc = Vector(900, 0, 0), Vector(950, 150, 0)
	theirs[3]._loc, theirs[4]._loc = Vector(1000, -150, 0), Vector(1100, 50, 0)
	for i = 1, 3 do
		stun(theirs[i], true)
	end
	bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_TOP
	end
	return bot, ours, theirs
end
-- The forecast's hold spot, behind the bot.
local BACK = Vector(-1650, 0, 0)

T.test("open fight rules: the pack of disabled heroes and its middle", function()
	local R = rules()
	T.eq((R.Pack({})), 0)
	local count, x, y = R.Pack({ { x = 900, y = 0 }, { x = 1000, y = 100 }, { x = 5000, y = 0 } })
	T.eq(count, 2, "the third is somewhere else")
	T.near(x, 950, 0.01)
	T.near(y, 50, 0.01)
	T.eq((R.Pack({ { x = 0, y = 0 }, { x = 701, y = 0 } })), 1, "too far from each other")
end)

T.test("open fight rules: two at once open it, and it stays open 3 s after the last such moment", function()
	local R = rules()
	T.eq((R.Update(nil, 1, 0, 0, 100)), nil, "one is no opened fight")
	local fight, opened = R.Update(nil, 2, 10, 20, 100)
	T.ok(opened, "it opens")
	T.eq(fight.untilAt, 103)
	local again, reopened = R.Update(fight, 3, 30, 20, 101)
	T.ok(again == fight and not reopened, "the same fight")
	T.eq(fight.caught, 3)
	T.eq(fight.untilAt, 104)
	T.ok(R.Update(fight, 0, nil, nil, 103.9) == fight, "nobody is disabled any more: still open")
	T.eq((R.Update(fight, 1, 0, 0, 104.1)), nil, "over")
	local new, newOpened = R.Update(fight, 2, 0, 0, 104.1)
	T.ok(new ~= fight and newOpened, "a new one")
end)

T.test("open fight rules: who goes in, who stays, who does not", function()
	local R = rules()
	-- Lion at t=2353: three of ours, one of their four can fight.
	local lion = { caught = 3, dist = 950, hp = 1, ours = 3, free = 1, all = 4 }
	local function decide(over)
		local s = {}
		for k, v in pairs(lion) do
			s[k] = v
		end
		for k, v in pairs(over) do
			s[k] = v
		end
		return R.Decide(s)
	end
	local function why(over)
		local go, reason = decide(over)
		T.eq(go, false, reason)
		return reason
	end
	T.eq((decide({})), true)
	T.eq((decide({ ours = 4, free = 0, all = 5 })), true, "all five caught (t=1734)")
	T.eq(why({ dist = 1401 }), "far")
	T.eq(why({ hp = 0.49 }), "hp")
	T.eq((decide({ hp = 0.4, joined = true })), true, "in it already: he stays")
	T.eq(why({ hp = 0.34, joined = true }), "hp")
	T.eq(why({ ours = 1, free = 0, all = 2 }), "alone")
	T.eq(why({ ours = 2, free = 3, all = 4 }), "outnumbered")
	T.eq(why({ ours = 2, free = 2, all = 5 }), "outnumbered", "five on two once they wake up")
	T.eq((decide({ ours = 3, free = 4, joined = true })), true, "they woke up: he does not turn round at once")
	-- Two caught: no more of theirs than ours (game 255: one more lost 8 kills for 11 deaths in 6 fights).
	T.eq(why({ caught = 2, ours = 3, free = 3, all = 5 }), "outnumbered", "game 254 t=2386")
	T.eq((decide({ caught = 3, ours = 3, free = 2, all = 5 })), true, "three caught of five")
	T.eq(why({ caught = 2, ours = 4, free = 3, all = 5 }), "outnumbered", "game 255 t=2236: 0 kills, 5 deaths")
	T.eq((decide({ caught = 2, ours = 4, free = 2, all = 4 })), true, "two caught of four, four of ours")
	T.eq((decide({ caught = 4, ours = 3, free = 1, all = 5 })), true, "four caught: two more is fine")
	T.eq((decide({ caught = 2, ours = 2, free = 0, all = 2 })), true)
end)

T.test("open fight rules: the A/B arms differ only with two caught and one more of theirs", function()
	local R = rules()
	T.eq(R.Arm("radiant", true, "radiant"), "new")
	T.eq(R.Arm("radiant", true, "dire"), "old")
	T.eq(R.Arm("dire", true, "dire"), "new")
	T.eq(R.Arm("dire", false, "dire"), nil, "a Workshop copy: off")
	T.eq(R.Arm(nil, true, "radiant"), nil, "unset: off")
	T.eq(R.Arm(true, true, "radiant"), nil, "not a side: off")
	T.eq(R.More(2), 0)
	T.eq(R.More(2, "new"), 0)
	T.eq(R.More(2, "old"), 1, "the margin of games 254-255")
	T.eq(R.More(3, "old"), 2)
	T.eq(R.More(3, "new"), 2, "three caught: the same in both arms")
	-- Game 255 t=2236: four of ours in on five, two caught, three free (0 kills, 5 deaths).
	local s = { caught = 2, dist = 500, hp = 1, ours = 4, free = 3, all = 5 }
	T.eq(select(2, R.Decide(s)), "outnumbered")
	s.arm = "old"
	T.eq((R.Decide(s)), true, "the old arm goes in")
	s.all = 6
	T.eq(select(2, R.Decide(s)), "outnumbered", "two more: neither arm")
	s.all, s.free = 5, 5
	T.eq(select(2, R.Decide(s)), "outnumbered", "more of theirs free now: neither arm")
end)

T.test("open fight rules: the weakest in reach, else the nearest", function()
	local R = rules()
	local foes = { { dist = 500, health = 900 }, { dist = 400, health = 1200 }, { dist = 900, health = 100 } }
	T.eq(R.Pick(foes, 600), 1)
	T.eq(R.Pick(foes, 100), 2)
	T.eq(R.Pick({}, 600), nil)
end)

T.test("open fight: Lion follows the slam instead of the forecast's hold (game 253 t=2353)", function()
	local bot, _, theirs = scene()
	local Cover = require(GetScriptDirectory() .. "/lib/systems/hold_cover")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local function think(at)
		Stub.time = at
		return Cover.Target(bot, "forecast-hold", "hold-only", "move", BACK, at)
	end
	T.eq(think(2353), theirs[1], "the nearest of them")
	T.eq(lines("%[SHy%-OPENFIGHT%] t=2353 lion join why=in caught=3 free=1 all=4 ours=3 dist=950 hp=1%.00"), 1)
	T.eq(lines("hold%-cover step=forecast%-hold why=hold%-only .-src=open .-enemies=4 allies=3"), 1)
	T.eq(Fu.IsGoingOnSomeone(bot), true, "with his spells")
	-- They wake up: he goes on for the rest of the 3 s, and 2 s past the last look (the cover's own KEEP).
	for i = 1, 3 do
		stun(theirs[i], false)
	end
	for _, at in ipairs({ 2353.9, 2354.8, 2355.7 }) do
		T.eq(think(at), theirs[1], "t=" .. at)
	end
	T.eq(bot._openFightUntil, 2356, "the field on the handle")
	T.eq(think(2356.6), theirs[1])
	T.eq(think(2357.5), theirs[1])
	-- Nobody hits an ally of ours: the wait again.
	T.eq(think(2357.9), nil)
	T.eq(lines("hold%-cover%-end why=quiet"), 1)
	T.eq(lines("%[SHy%-OPENFIGHT%] .- join "), 1, "one line per fight")
end)

T.test("open fight: also out of a step that backs off; not with one of theirs disabled", function()
	local bot, _, theirs = scene()
	local Cover = require(GetScriptDirectory() .. "/lib/systems/hold_cover")
	T.eq(Cover.Target(bot, "back-off", "hit-outnumbered", "move", BACK, 2353), theirs[1])
	T.eq(Cover.Target(bot, "group-up", "leash-back", "move", BACK, 2353.1), nil, "a leash is a leash")
	bot, _, theirs = scene()
	Cover = require(GetScriptDirectory() .. "/lib/systems/hold_cover")
	stun(theirs[2], false)
	stun(theirs[3], false)
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", BACK, 2353), nil)
	T.eq(lines("%[SHy%-OPENFIGHT%]"), 0)
end)

T.test("open fight: two of ours do not follow into five", function()
	local bot, ours, theirs = scene()
	local Cover = require(GetScriptDirectory() .. "/lib/systems/hold_cover")
	ours[3]._loc, theirs[5]._loc = Vector(-6000, -9000, 0), Vector(1200, 200, 0)
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", BACK, 2353), nil)
	T.eq(lines("lion skip why=outnumbered caught=3 free=2 all=5 ours=2"), 1)
	Stub.time = 2353.5
	T.eq(Cover.Target(bot, "forecast-hold", "hold-only", "move", BACK, 2353.5), nil)
	T.eq(lines("%[SHy%-OPENFIGHT%]"), 1, "said once")
end)

T.test("open fight: the opener does not leave his own slam (game 253 t=2353)", function()
	local bot, ours, theirs = scene("npc_dota_hero_earthshaker")
	bot._loc, ours[2]._loc, ours[3]._loc = Vector(850, 0, 0), Vector(200, 0, 0), Vector(-6000, -9000, 0)
	for i = 1, 3 do
		stun(theirs[i], false)
	end
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	local ok, err = Stub.load("mode_retreat_generic")
	T.ok(ok, tostring(err))
	require(GetScriptDirectory() .. "/lib/func_utils").WeAreStronger = function()
		return false
	end
	T.ok(GetDesire() >= 0.6, "four on two, hit: he leaves")
	T.eq(bot._retreatLineNow, 201, "for being outnumbered")
	for i = 1, 3 do
		stun(theirs[i], true)
	end
	Stub.time = 2353.2
	GetDesire()
	T.ok(bot._retreatLineNow ~= 201 and bot._retreatLineNow ~= 202, "he stays, line " .. tostring(bot._retreatLineNow))
	T.eq(lines("earthshaker join why=in caught=3 free=1 all=4 ours=2"), 1)
end)

T.test("open fight: the A/B arm is said once per team, and only in a dev build with the switch set", function()
	local bot = scene()
	local versionName = GetScriptDirectory() .. "/customize/version"
	local settingsName = GetScriptDirectory() .. "/lib/systems/custom_loader"
	local ofName = GetScriptDirectory() .. "/lib/systems/open_fight"
	package.loaded[versionName] = { commit = "abc1234" }
	package.loaded[settingsName] = { Enable = true, OpenFight_AB = "dire" }
	package.loaded[ofName] = nil
	local OpenFight = require(ofName)
	T.eq(OpenFight.Joins(bot), true, "three caught: in, whatever the arm")
	Stub.time = 2353.2
	OpenFight.Joins(bot)
	T.eq(lines("%[SHy%-OPENFIGHT%] t=2353 ab arm=old team=radiant"), 1)
	T.eq(lines(" ab arm="), 1, "once")
	bot = scene()
	package.loaded[versionName] = { number = "2026.12.22-412" }
	package.loaded[settingsName] = { Enable = true, OpenFight_AB = "dire" }
	package.loaded[ofName] = nil
	OpenFight = require(ofName)
	OpenFight.Joins(bot)
	T.eq(lines(" ab arm="), 0, "a Workshop copy (no commit): off")
end)

T.test("open fight: the result line counts who followed and what it brought", function()
	local bot, ours, theirs = scene()
	local OpenFight = require(GetScriptDirectory() .. "/lib/systems/open_fight")
	T.eq(OpenFight.Joins(bot), true)
	Stub.time = 2353.2
	OpenFight.Joins(bot)
	_G.GetHeroKills = function(playerId)
		return playerId == ours[2]:GetPlayerID() and 2 or 0
	end
	_G.GetHeroDeaths = function(playerId)
		return playerId == bot:GetPlayerID() and 1 or 0
	end
	for i = 1, 3 do
		stun(theirs[i], false)
	end
	Stub.time = 2362.9
	OpenFight.Joins(bot)
	T.eq(lines(" result "), 0, "not before 10 s")
	Stub.time = 2363.1
	OpenFight.Joins(bot)
	T.eq(lines("result side=radiant at=2353 caught=3 ours=3 all=4 in=1 kills=2 deaths=1"), 1)
	Stub.time = 2364
	OpenFight.Joins(bot)
	T.eq(lines(" result "), 1)
end)
