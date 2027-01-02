-- bots/lib/systems/tower_dive_rules.lua and tower_dive.lua (#12): a healthy bot may finish a nearly dead hero under an
-- enemy tower when its HP can take the tower's hits (the table's damage) and no other enemy hero was seen near.
-- Maintainer, 2026-12-25: "healthy bot may chase nearly dead hero under towers if their hp can tank the tower damage
-- (fixed damage, refer to lookup table) and no enemy backup seen".
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/tower_dive_rules")
end

-- Game 251, t=726: Bloodseeker 993 of 1103 HP, 481 move speed, 53 attack damage per second and no spell ready on a lone
-- Sniper with 207 of 1090 HP who runs at 330, 695 away; one shot of Dire's bottom T1 did 45, every 0.82 s.
local function sniperChase(R, changes)
	local s = {
		tier = 1,
		early = false,
		hp = 993,
		maxHp = 1103,
		towerDps = 45 / 0.82,
		targetHp = 207,
		targetMaxHp = 1090,
		reach = R.ReachSeconds(695 - 150 - 48, 481, 330, true),
		enter = 0,
		kill = R.KillSeconds(207, 158, 53),
		exit = 868 / 481,
		targetDps = 140 / 3,
		running = true,
		backup = 0,
	}
	for key, value in pairs(changes or {}) do
		s[key] = value
	end
	return s
end

T.test("tower dive: Bloodseeker may finish the 0.19 HP Sniper under the T1 (game 251 t=726)", function()
	local R = rules()
	local go, why, under, left = R.Decide(sniperChase(R))
	T.eq(go, true, "goes: " .. tostring(why))
	T.near(under, 9.0, 0.2, "seconds under the tower: 3.3 to reach him, 3.9 to kill, 1.8 out")
	T.ok(left >= R.LEFT_HP and left < 0.35, "about 0.28 of his HP left: " .. tostring(left))
	-- t=728, the chase stop's read: 865 from the tower, 52 damage per second, Sniper at 215, about 400 between them.
	go, why, under, left = R.Decide(sniperChase(R, {
		targetHp = 215,
		reach = R.ReachSeconds(400 - 150 - 48, 481, 330, true),
		kill = R.KillSeconds(215, 86 * 3 / 1.64, 52),
	}))
	T.eq(go, true, "two seconds later too: " .. tostring(why))
	T.ok(left > 0.35, "with more HP left: " .. tostring(left))
end)

T.test("tower dive: what ends the same chase", function()
	local R = rules()
	local function why(changes)
		local go, reason = R.Decide(sniperChase(R, changes))
		T.eq(go, false, "no dive: " .. reason)
		return reason
	end
	T.eq(why({ backup = 1 }), "backup", "another enemy hero near")
	T.eq(why({ targetHp = 500 }), "target-hp", "Sniper at 0.46 is not nearly dead")
	T.eq(why({ hp = 600 }), "hp", "Bloodseeker at 0.54 is not healthy")
	T.eq(why({ reach = math.huge }), "cant-catch", "he does not catch him")
	T.eq(why({ kill = 7 }), "slow-kill", "7 s of hits is not nearly dead")
	T.eq(why({ exit = 6 }), "long", "13 s under a tower")
	-- A T2 hits twice as hard: the same Bloodseeker would not live through it.
	T.eq(why({ tier = 2, towerDps = 2 * 45 / 0.82 }), "tank", "the T2's damage")
	T.eq(why({ tier = 3 }), "base-tower", "a T3 is a base fight")
	T.eq(why({ tier = 4 }), "base-tower", "so is a T4")
	local s = sniperChase(R)
	s.tier = nil
	T.eq(R.Decide(s), false, "no tower read, no dive")
end)

T.test("tower dive: a T2 is open to a core with the HP for it, and closed before 12:00", function()
	local R = rules()
	-- 2600 of 2800 HP, 130 damage per second from the T2, a target 2 s from dead and 1 s away.
	local s = sniperChase(R, { tier = 2, hp = 2600, maxHp = 2800, towerDps = 130, reach = 1, kill = 2, targetDps = 80 })
	local go, why = R.Decide(s)
	T.eq(go, true, "after 12:00: " .. tostring(why))
	s.early = true
	go, why = R.Decide(s)
	T.eq(go, false, "maintainer, 2026-11-25: dont dive t2 early game")
	T.eq(why, "tier2-early", "reason")
	s.tier, s.towerDps = 1, 70
	T.eq(R.Decide(s), true, "an early T1 is judged by the HP")
end)

T.test("tower dive: a running dive does not turn around on a small swing", function()
	local R = rules()
	-- 0.20 of his HP left: not enough to start, enough to finish what runs.
	local s = sniperChase(R, { hp = 900 })
	local go, why, _, left = R.Decide(s)
	T.eq(go, false, "does not start")
	T.eq(why, "tank", "the HP left")
	T.ok(left > R.KEEP_LEFT_HP and left < R.LEFT_HP, "between the two limits: " .. tostring(left))
	s.on, s.age = true, 3
	T.eq(R.Decide(s), true, "keeps going")
	s.targetHp = 0.45 * s.targetMaxHp
	T.eq(R.Decide(s), true, "Sniper healed to 0.45")
	s.age = R.RUN_SECONDS + 1
	go, why = R.Decide(s)
	T.eq(go, false, "not for ever")
	T.eq(why, "timeout", "reason")
	s.age, s.backup = 3, 1
	go, why = R.Decide(s)
	T.eq(go, false, "backup ends a running dive")
	T.eq(why, "backup", "reason")
end)

T.test("tower dive: the time to reach and to kill", function()
	local R = rules()
	T.eq(R.ReachSeconds(-20, 481, 330, true), 0, "in range")
	T.near(R.ReachSeconds(302, 481, 330, true), 2, 0.001, "a running target: 151 a second")
	T.near(R.ReachSeconds(962, 481, 330, false), 2, 0.001, "one that stands: 481 a second")
	T.eq(R.ReachSeconds(300, 330, 330, true), math.huge, "no faster than the target")
	-- 600 HP, 450 damage in 3 s of which 150 are attacks: the 300 of spells land once, the rest takes 6 s.
	T.near(R.KillSeconds(600, 450, 50), 6, 0.001, "spells once, the rest at attack speed")
	T.near(R.KillSeconds(400, 900, 50), 400 / 300, 0.001, "dead inside the window")
	T.near(R.KillSeconds(207, 158, 53), 3.93, 0.01, "Bloodseeker on Sniper: attacks only")
end)

-- The reader on the stub: Bloodseeker (Radiant) 250 from Sniper, both 300 from Dire's bottom T1, everyone else far.
local function scene()
	local bot = T.stub.reset({
		hero = "npc_dota_hero_bloodseeker",
		enemies = {
			"npc_dota_hero_life_stealer",
			"npc_dota_hero_sniper",
			"npc_dota_hero_earthshaker",
			"npc_dota_hero_lion",
			"npc_dota_hero_silencer",
		},
		time = 726,
	})
	local Dive = require(GetScriptDirectory() .. "/lib/systems/tower_dive")
	local sniper = T.stub.teams[TEAM_DIRE][2]
	bot._loc, bot._hp, bot._maxHp = Vector(-3000, 3000, 0), 990, 1100
	sniper._loc, sniper._hp, sniper._maxHp = Vector(-2750, 3000, 0), 200, 1000
	bot.GetAttackDamage = function()
		return 130
	end
	bot.GetEstimatedDamageToTarget = function()
		return 158
	end
	bot.GetActualIncomingDamage = function(_, damage)
		return damage * 0.5
	end
	sniper.GetActualIncomingDamage = function(_, damage)
		return damage * 0.7
	end
	sniper.GetEstimatedDamageToTarget = function()
		return 140
	end
	local tower = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_bot",
		team = TEAM_DIRE,
		loc = Vector(-2900, 3280, 0),
		hero = false,
	})
	T.stub.towers[TEAM_DIRE][2] = tower
	return Dive, bot, sniper, tower
end

local function lines(pattern)
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			count = count + 1
		end
	end
	return count
end

T.test("tower dive: the reader finds the tower and says go, with one line", function()
	local Dive, bot, sniper, tower = scene()
	T.eq(Dive.TowerBy(sniper), tower, "the standing tower by the target")
	local s = Dive.Read(bot, sniper, tower)
	T.eq(s.tier, 1, "tier from the name")
	T.near(s.towerDps, 0.5 * 90 * 1.1 / 0.9, 0.001, "the table's damage after his armour")
	T.eq(s.backup, 0, "nobody else near")
	T.eq(s.enter, 0, "inside its reach")
	T.near(s.exit, (700 + 24 + 24) / 300, 0.001, "the walk out of its reach (the stub's hulls are 24)")
	T.eq(Dive.Allows(bot, sniper, nil, "test"), true, "go")
	T.eq(lines("%[SHy%-DIVE%] t=726 bloodseeker tower%-dive act=go why=tank target=sniper"), 1, "the go line")
	T.eq(Dive.Allows(bot, sniper, tower, "other"), true, "the same frame, another gate: the same answer")
	T.eq(lines("tower%-dive act="), 1, "still one line")
end)

T.test("tower dive: backup ends it, a dead target closes it", function()
	local Dive, bot, sniper, tower = scene()
	T.eq(Dive.Allows(bot, sniper, tower, "test"), true, "go")
	T.stub.time = 727
	T.stub.teams[TEAM_DIRE][4]._loc = Vector(-1800, 3000, 0)
	local go, why = Dive.Allows(bot, sniper, tower, "test")
	T.eq(go, false, "Lion 950 from Sniper")
	T.eq(why, "backup", "reason")
	T.eq(lines("tower%-dive%-end why=backup target=sniper"), 1, "the end line")
	T.eq(bot._towerDive, nil, "over")

	Dive, bot, sniper, tower = scene()
	T.eq(Dive.Allows(bot, sniper, tower, "test"), true, "go again")
	sniper._alive = false
	T.stub.time = 728
	Dive.Settle(bot)
	T.eq(lines("tower%-dive%-end why=killed target=sniper"), 1, "the kill closes it")
	Dive.Settle(bot)
	T.eq(lines("tower%-dive%-end"), 1, "once")

	Dive, bot, sniper, tower = scene()
	T.eq(Dive.Allows(bot, sniper, tower, "test"), true, "and again")
	T.stub.time = 727
	Dive.Settle(bot)
	T.eq(lines("tower%-dive%-end"), 0, "a go holds for a moment")
	T.stub.time = 729
	Dive.Settle(bot)
	T.eq(lines("tower%-dive%-end why=over"), 1, "nobody asked again")
end)

T.test("tower dive: a healthy target or no tower prints nothing", function()
	local Dive, bot, sniper = scene()
	sniper._hp = 800
	local go, why = Dive.Allows(bot, sniper, nil, "test")
	T.eq(go, false, "0.8 HP")
	T.eq(why, "target-hp", "reason")
	T.stub.towers[TEAM_DIRE][2] = nil
	T.stub.time = 727
	go, why = Dive.Allows(bot, sniper, nil, "test")
	T.eq(go, false, "no tower there")
	T.eq(why, "no-tower", "reason")
	T.eq(lines("SHy%-DIVE"), 0, "no line")
end)

-- The places that turned Bloodseeker round in game 251, on the same scene: Sniper 500 away under the T1 (farther than the
-- chase stop's "committed" reach), Bloodseeker in attack mode on him. backup: Lion 1200 behind Sniper.
local function chase(time, backup)
	local _, bot, sniper, tower = scene()
	T.stub.time = time
	sniper._loc = Vector(-2500, 3000, 0)
	if backup then
		T.stub.teams[TEAM_DIRE][4]._loc = Vector(-1300, 3000, 0)
	end
	tower.GetAttackRange = function()
		return 700
	end
	tower.IsBuilding = function()
		return true
	end
	bot.GetNearbyTowers = function(_, radius, enemy)
		return enemy and GetUnitToUnitDistance(bot, tower) <= radius and { tower } or {}
	end
	bot.GetTarget = function()
		return sniper
	end
	bot.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	return bot, sniper, tower
end

local function retreatDesire()
	local ok, err = T.stub.load("mode_retreat_generic")
	T.ok(ok, tostring(err))
	return ok and GetDesire() or -1
end

T.test("tower dive: the chase stop lets him finish Sniper, and stops him with Lion behind (game 251 t=728)", function()
	chase(728, false)
	T.ok(retreatDesire() < 0.9, "no retreat")
	T.eq(lines("tower%-entry%-stop"), 0, "no stop")
	T.eq(lines("tower%-dive act=go why=tank target=sniper"), 1, "the dive line")

	local bot = chase(728, true)
	T.ok(retreatDesire() >= 0.9, "Lion near: he turns round")
	T.eq(lines("tower%-entry%-stop why=not%-killable"), 1, "the stop as before")
	T.ok(bot._towerChaseHold ~= nil, "and keeps off the tower for 9 s")
	-- Lion leaves: the hold does not keep him off a hero he may finish.
	T.stub.teams[TEAM_DIRE][4]._loc = Vector(6000, 6000, 0)
	T.stub.time = 730
	GetDesire()
	T.eq(bot._towerChaseHold, nil, "the hold is over")
	T.eq(lines("tower%-hold%-clear why=dive stop=not%-killable"), 1, "with its line")
end)

-- Live game e49033b, 15:22: the chase stop kept Techies on a 221 HP Undying ("killable") while the tower-dive gate said
-- no for backup. The chase stop now reads the same backup count.
T.test("tower dive: the chase stop leaves a killable target with backup near (live game e49033b)", function()
	local _, sniper = chase(728, false)
	sniper._hp = 100
	T.ok(retreatDesire() < 0.9, "alone: he finishes Sniper")
	T.eq(lines("tower%-entry%-go why=killable .* backup=0 glyphOut=0$"), 1, "the go line, backup=0")

	local bot
	bot, sniper = chase(728, true)
	sniper._hp = 100
	T.ok(retreatDesire() >= 0.9, "Lion near: he turns round")
	T.eq(lines("tower%-entry%-stop why=backup .* backup=1 glyphOut=0$"), 1, "the stop line names the backup")
	T.eq(lines("why=killable"), 0, "no killable stay")
	T.ok(bot._towerChaseHold ~= nil, "and keeps off the tower for 9 s")
end)

T.test("tower dive: a fight one of ours opened there is not left for the tower (game 253 t=1734)", function()
	local bot = chase(728, true)
	bot._openFightUntil = 731
	T.ok(retreatDesire() < 0.9, "Lion near, but the fight is open")
	T.eq(lines("tower%-entry%-stop"), 0, "no stop")

	bot = chase(728, true)
	T.ok(retreatDesire() >= 0.9, "stopped before anybody opened")
	bot._openFightUntil = 733
	T.stub.time = 730
	GetDesire()
	T.eq(bot._towerChaseHold, nil, "the hold ends")
	T.eq(lines("tower%-hold%-clear why=open%-fight stop=not%-killable"), 1, "with its line")
	-- The fight is over: the tower counts again.
	T.stub.time = 734
	GetDesire()
	T.ok(bot._towerChaseHold ~= nil, "stopped again")
end)

T.test("tower dive: before 10:00 the tower's shots do not turn him round either", function()
	-- The tower's shots turn a bot round with BOT_MODE_DESIRE_ABSOLUTE (tag 166); global_overrides.lua makes that 0.7.
	local function shotAt(backup)
		local bot, _, tower = chase(500, backup)
		tower.GetAttackTarget = function()
			return bot
		end
		local desire = retreatDesire()
		return desire, bot._retreatLineNow
	end
	local desire, line = shotAt(false)
	T.ok(
		desire < BOT_MODE_DESIRE_ABSOLUTE,
		string.format("8:20, a T1 on him, Sniper nearly dead and alone: %.2f by %s", desire, tostring(line))
	)
	desire, line = shotAt(true)
	T.eq(desire, BOT_MODE_DESIRE_ABSOLUTE, "Lion near: out, as before")
	T.eq(line, 166, "by the tower rule")
end)

T.test("tower dive: the laning hand-over and team roam's check agree (game 251 t=727)", function()
	local bot, sniper = chase(727, false)
	local GoingOn = require(GetScriptDirectory() .. "/lib/systems/lane_going_on")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(GoingOn.Allow(bot, sniper), true, "laning hands him to the attack mode")
	T.eq(Fu.IsRecklesslyDivingTower(bot, sniper), false, "not reckless")

	bot, sniper = chase(727, true)
	GoingOn = require(GetScriptDirectory() .. "/lib/systems/lane_going_on")
	Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(GoingOn.Allow(bot, sniper), false, "Lion near: laning keeps him")
	T.eq(lines("going%-on%-skip why=tower enemy=sniper"), 1, "for the tower, as before")
	T.eq(Fu.IsRecklesslyDivingTower(bot, sniper), true, "reckless")
end)
