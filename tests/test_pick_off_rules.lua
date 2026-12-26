-- bots/lib/systems/pick_off_rules.lua (#350): a core leaves its camp for a lone enemy hero it beats 1-v-1, after the
-- lane wave on our half next to it. Maintainer (2026-12-03): "clear lane wave before 1v1, but prioritize 1v1 over
-- jungle farm".
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut" })
	return require(GetScriptDirectory() .. "/lib/systems/pick_off_rules")
end

T.test("pick-off rules: the duel read counts our spells once, the rest at attack speed", function()
	local R = rules()
	T.eq(R.ESTIMATE_SECONDS, 3, "the estimate window")
	-- 600 HP; our 3s estimate 450 = 150 of attacks (50 per second) + a 300 burst: 300 HP left at 50 per second.
	local toKill, toDie, burst = R.Read(1000, 600, 450, 150, 50)
	T.near(burst, 300, 0.001, "the burst: the estimate less 3s of attacks")
	T.near(toKill, 6, 0.001, "(600 - 300) / 50, not 600 / (450 / 3) = 4")
	T.near(toDie, 20, 0.001, "toDie keeps the estimate as a rate: 1000 / (150 / 3)")
	-- Attacks only (no burst): the old read.
	toKill = R.Read(1000, 600, 450, 150, 150)
	T.near(toKill, 4, 0.001, "no burst: 600 / 150")
	-- An attack DPS above the estimate's share: no burst, the estimate's rate is the slower read.
	toKill, toDie, burst = R.Read(1000, 600, 300, 150, 150)
	T.eq(burst, 0, "no burst")
	T.near(toKill, 6, 0.001, "600 / (300 / 3)")
	-- The estimate kills inside its window: the old read (the spells land in it).
	toKill = R.Read(1000, 400, 900, 150, 50)
	T.near(toKill, 400 / 300, 0.001, "400 / (900 / 3)")
	toKill, toDie = R.Read(1000, 600, 0, nil, nil)
	T.near(toKill, 600, 0.001, "no damage reads as 1 per second, not a division by zero")
	T.near(toDie, 1000, 0.001, "nil damage too")
end)

-- Games 114-115 (#351 item 2): the start read was far better than the read a few seconds later, with toDie and our HP
-- unchanged. Rebuilt from the two lines: the start estimate is 3 x HP / startToKill, the later (spells gone) read is
-- attacks only, HP / arriveToKill.
local function replay(R, health, startToKill, arriveToKill, toDie)
	local toKill = R.ToKill(health, 3 * health / startToKill, health / arriveToKill)
	return toKill, R.Beats(toKill, toDie)
end

T.test("pick-off rules: the game 115 leshrac starts that fell apart do not start", function()
	local R = rules()
	-- t=627 night_stalker 5.2 -> 33.0, toDie 15.1; t=738 night_stalker 4.8 -> 28.5, toDie 12.5.
	local toKill, starts = replay(R, 1400, 5.2, 33.0, 15.1)
	T.ok(not starts, "t=627: toKill " .. toKill)
	T.ok(toKill > R.MAX_TO_KILL, "t=627 reads past 8s: " .. toKill)
	toKill, starts = replay(R, 1300, 4.8, 28.5, 12.5)
	T.ok(not starts, "t=738: toKill " .. toKill)
	-- Game 115 t=635 pudge on spectre 7.8 -> 14.2, toDie 15.1.
	toKill, starts = replay(R, 1500, 7.8, 14.2, 15.1)
	T.ok(not starts, "pudge t=635: toKill " .. toKill)
	-- t=720 chen 3.4 -> 15.9, toDie 26.5: the burst takes most of chen; the rest at attack speed is about 4.9s. It still
	-- starts, and the read there matches the start once the burst landed (chen 0.90 -> 0.69 at t=724-726).
	toKill, starts = replay(R, 1200, 3.4, 15.9, 26.5)
	T.ok(starts, "t=720 chen still starts: " .. toKill)
	T.near(toKill, 15.9 * (1 - 3 / 3.4 + 3 / 15.9), 0.01, "the HP left after the burst at attack speed")
end)

T.test("pick-off rules: a target inside our burst starts", function()
	local R = rules()
	-- 500 HP, a 3s estimate of 900 (600 of it spells): killed inside the window.
	local toKill = R.ToKill(500, 900, 100)
	T.near(toKill, 500 / 300, 0.001, "the old read inside the window")
	T.ok(R.Beats(toKill, 10), "starts")
	-- Game 118 t=611 keeper_of_the_light on sniper 1.4 -> 12.2 (the estimate twice sniper's HP) still starts. That
	-- pick-off ended why=duel 3.6s later without closing (sniper 0.63 -> 0.67 HP at the next start): it now depends on
	-- the grace after the cast (KeepWhy's duelBadFor), not on the start read.
	local starts
	toKill, starts = replay(R, 700, 1.4, 12.2, 13.4)
	T.ok(starts, "still starts: " .. toKill)
end)

T.test("pick-off rules: starts from a camp, or from a lane after the laning phase", function()
	local R = rules()
	T.eq(R.From("farm", true, false), "farm", "a camp")
	T.eq(R.From("farm", false, false), "lane", "farm on a lane wave")
	T.eq(R.From("laning", false, false), "lane", "laning mode after the laning phase")
	T.eq(R.From("farm", true, true), "farm", "a camp in the laning phase: the jungle")
	T.eq(select(2, R.From("farm", false, true)), "laning-phase", "a lane in the laning phase: the lane's own")
	T.eq(select(2, R.From("laning", false, true)), "laning-phase", "laning mode in the laning phase")
	for _, mode in ipairs({ "push", "defend", "roshan", "rune", "attack", "team_roam", "other" }) do
		T.eq(select(2, R.From(mode, true, false)), "mode", mode .. ": a team job, no pick-off")
	end
end)

T.test("pick-off rules: the bot gates", function()
	local R = rules()
	T.eq(R.BotSkipWhy({ core = true, hp = 0.8 }), nil, "a healthy core")
	T.eq(R.BotSkipWhy({ core = false, hp = 1 }), "role", "a support")
	T.eq(R.BotSkipWhy({ core = true, hp = 0.49 }), "hp", "under half HP")
	T.eq(R.BotSkipWhy({ core = true, hp = 0.9, retreating = true }), "retreat", "retreating")
	T.eq(R.BotSkipWhy({ core = true, hp = 0.9, cooldown = 2 }), "cooldown", "a pick-off just ended")
	T.eq(R.BotSkipWhy({ core = true, hp = 0.9, cooldown = -1 }), nil, "the cooldown ran out")
end)

T.test("pick-off rules: a lone hero, within a walk, not under its tower", function()
	local R = rules()
	local function place(over)
		local c = { dist = 2000, othersNearTarget = 0, othersNearBot = 0, unseenNear = 0, underTower = false }
		for key, value in pairs(over or {}) do
			c[key] = value
		end
		return c
	end
	T.eq(R.PlaceSkipWhy(place()), nil, "alone in the open at 2000")
	T.eq(R.PlaceSkipWhy(place({ dist = R.WALK_RANGE })), nil, "at the walk range")
	T.eq(R.PlaceSkipWhy(place({ dist = R.WALK_RANGE + 1 })), "range", "past the walk range")
	T.eq(R.PlaceSkipWhy(place({ othersNearTarget = 1 })), "backup", "another enemy hero by the target")
	T.eq(R.PlaceSkipWhy(place({ othersNearBot = 1 })), "backup", "another enemy hero by the bot")
	T.eq(R.PlaceSkipWhy(place({ unseenNear = 1 })), "unseen-risk", "an enemy just seen there went into the fog")
	T.eq(R.PlaceSkipWhy(place({ underTower = true })), "tower", "under its tower")
end)

T.test("pick-off rules: the duel read must clearly win, and soon", function()
	local R = rules()
	T.ok(R.Beats(4, 20), "4s to kill, 20s to die")
	T.ok(R.Beats(6, 10), "at the margin: 6 <= 0.6 x 10")
	T.ok(not R.Beats(6.5, 10), "past the margin")
	T.ok(not R.Beats(7, 10), "DuelRules would take it (7 <= 0.75 x 10); a walk to it asks for more")
	T.ok(not R.Beats(R.MAX_TO_KILL + 1, 100), "a long fight: the hero walks away")
	T.ok(not R.Beats(nil, 10), "no read")
end)

T.test("pick-off rules: the lane wave on our half first", function()
	local R = rules()
	T.ok(R.WaveFirst(3), "three creeps pushing us: clear them first")
	T.ok(R.WaveFirst(1), "even the last creep")
	T.ok(not R.WaveFirst(0), "no wave: go")
	T.ok(not R.WaveFirst(nil), "no count: go")
	T.ok(R.WaveFirst(3, R.TARGET_AT_WAVE + 1), "the hero stands away from the wave: the wave first")
	T.ok(not R.WaveFirst(3, 800), "the hero stands at the wave (farm would not take it): fight it there")
end)

T.test("pick-off rules: a running pick-off keeps a looser read and ends on its rules", function()
	local R = rules()
	local function keep(over)
		local k = {
			visible = true,
			dist = 1200,
			othersNearTarget = 0,
			othersNearBot = 0,
			unseenNear = 0,
			underTower = false,
			toKill = 5,
			toDie = 8,
			hp = 0.7,
			age = 6,
		}
		for key, value in pairs(over or {}) do
			k[key] = value
		end
		return R.KeepWhy(k)
	end
	T.eq(keep(), nil, "5s vs 8s: kept (the start would have asked for 4.8)")
	T.eq(keep({ toKill = 7, toDie = 8 }), nil, "inside the keep margin")
	T.eq(keep({ toKill = 7.5, toDie = 8 }), "duel", "the read turned")
	T.eq(keep({ toKill = 7.5, toDie = 8, duelBadFor = 0 }), nil, "the read just turned: a cast's damage may land yet")
	T.eq(keep({ toKill = 7.5, toDie = 8, duelBadFor = R.DUEL_GRACE - 0.1 }), nil, "inside the grace")
	T.eq(keep({ toKill = 7.5, toDie = 8, duelBadFor = R.DUEL_GRACE }), "duel", "still bad after the grace")
	T.eq(keep({ toKill = 5, toDie = 8, duelBadFor = 3 }), nil, "a good read is kept whatever the counter")
	T.ok(R.KeepReadBad(7.5, 8) and not R.KeepReadBad(5, 8), "KeepReadBad")
	T.eq(keep({ toKill = R.KEEP_MAX_TO_KILL + 1, toDie = 100 }), "duel", "too long a fight")
	T.eq(keep({ targetDead = true }), "kill", "the target died")
	T.eq(keep({ targetDead = true, botDied = true }), "kill", "a trade still counts as the kill")
	T.eq(keep({ botDied = true }), "died", "we died")
	T.eq(keep({ hp = R.KEEP_HP - 0.01 }), "hp", "low HP: retreat's job")
	T.eq(keep({ retreating = true }), "retreat", "the retreat mode took over")
	T.eq(keep({ visible = false, dist = nil, toKill = nil, toDie = nil }), "unseen", "into the fog")
	T.eq(keep({ attackable = false, dist = nil, toKill = nil, toDie = nil }), "immune", "Eul's / Ghost Scepter")
	T.eq(keep({ attackable = true }), nil, "attackable: kept")
	T.eq(keep({ dist = R.KEEP_RANGE + 1 }), "range", "it ran away")
	T.eq(keep({ dist = R.WALK_RANGE + 300 }), nil, "past the start range but inside the keep range")
	T.eq(keep({ othersNearTarget = 1 }), "backup", "backup by the target")
	T.eq(keep({ othersNearBot = 1 }), "backup", "backup by the bot")
	T.eq(keep({ unseenNear = 1 }), "backup", "an unseen enemy close by")
	T.eq(keep({ underTower = true }), "tower", "it reached its tower")
	T.eq(keep({ age = R.MAX_SECONDS + 1 }), "timeout", "a chase that does not land")
end)

T.test("pick-off rules: the result words", function()
	local R = rules()
	T.eq(R.Result("kill"), "kill", "kill")
	for _, why in ipairs({ "died", "hp", "retreat" }) do
		T.eq(R.Result(why), "lost", why)
	end
	for _, why in ipairs({ "unseen", "immune", "range", "backup", "tower", "duel", "timeout" }) do
		T.eq(R.Result(why), "leave", why)
	end
end)

T.test("pick-off rules: the desire beats a farm camp and stays under Valve's attack mode", function()
	local R = rules()
	T.ok(R.DESIRE > 0.7, "over farm's camp desire (BOT_MODE_DESIRE_ABSOLUTE = 0.7 in global_overrides.lua)")
	T.ok(R.DESIRE < 0.95, "under Valve's attack mode")
	T.ok(R.START_MARGIN < R.KEEP_MARGIN and R.WALK_RANGE < R.KEEP_RANGE, "keep looser than start: no edge flip")
end)

-- Team roam with the stub API: Juggernaut (a core) at a camp in his farm mode, Crystal Maiden alone 2000 away (past
-- the help-ally reads' 1600). His 3s estimate on her is 600: 300 of attacks (170 damage every 1.7s, no armour) and a
-- 300 burst, so her 1000 HP take 7s ((1000 - 300) / 100); hers on him is 150 (50 per second): 20s.
-- wave: nil, "away" (an enemy creep on our half 400 from the bot, 2300 from her) or "at" (on our half, 1500 from
-- both).
local function pickOffGame(wave)
	local bot = T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	bot._loc = Vector(0, 0, 0)
	bot._farmExitReason = "farming_camp"
	function bot:GetActiveMode()
		return BOT_MODE_FARM
	end
	local target = T.stub.teams[TEAM_DIRE][5]
	target._loc = Vector(2000, 0, 0)
	function bot:GetEstimatedDamageToTarget(_, unit)
		return unit == target and 600 or 0
	end
	function bot:GetAttackDamage()
		return 170
	end
	function target:GetActualIncomingDamage(damage)
		return damage
	end
	function target:GetEstimatedDamageToTarget()
		return 150
	end
	if wave ~= nil then
		local creepLoc = wave == "at" and Vector(1000, -1150, 0) or Vector(-300, -250, 0)
		local creep = T.stub.newUnit({ team = TEAM_DIRE, loc = creepLoc })
		function bot:GetNearbyLaneCreeps(_, enemy)
			return enemy and { creep } or {}
		end
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.IsCore = function()
		return true
	end
	local ok, err = T.stub.load("mode_team_roam_generic")
	T.ok(ok, tostring(err))
	return bot, target
end

local function printedLine(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("team roam: a core at a camp picks off a lone hero it beats, over the camp", function()
	local bot, target = pickOffGame(nil)
	local orders = {}
	function bot:Action_AttackUnit(unit)
		orders[#orders + 1] = { "attack", unit }
	end
	function bot:Action_MoveToLocation(location)
		orders[#orders + 1] = { "move", location }
	end
	local desire = GetDesire()
	T.eq(printedLine("pick%-off error"), nil, "no error: " .. tostring(printedLine("pick%-off error")))
	local line = printedLine("%[SHy%-ROAM%] t=900 juggernaut pick%-off target=crystal_maiden")
	T.ok(line ~= nil, "[SHy-ROAM] pick-off line")
	T.ok(
		line ~= nil and string.find(line, "toKill=7.0 toDie=20.0 from=farm why=wins dist=2000", 1, true) ~= nil,
		tostring(line)
	)
	T.ok(
		line ~= nil
			and string.find(
					line,
					"est=600 estAll=600 atk=100 burst=300 enemyEst=150 enemyEstAll=150 targetHpAbs=1000",
					1,
					true
				)
				~= nil,
		"the read's inputs on the start line: " .. tostring(line)
	)
	T.ok(desire > 0.7, "over farm's camp desire: " .. tostring(desire))
	T.eq(bot._pickOffRun and bot._pickOffRun.pid, target:GetPlayerID(), "running on her")
	-- Think walks to her or hits her: the sticky-engage abort does not clear a pick-off's target.
	Think()
	local last = orders[#orders]
	T.ok(
		last ~= nil and (last[1] == "attack" and last[2] == target or last[1] == "move"),
		"an order towards her: " .. tostring(last and last[1])
	)
	if last ~= nil and last[1] == "move" then
		T.ok((last[2] - target:GetLocation()):Length2D() < 1000, "the move goes to her")
	end
	-- She dies: the next think ends it with result=kill.
	target._alive = false
	T.stub.time = 905
	GetDesire()
	T.eq(bot._pickOffRun, nil, "ended")
	T.ok(
		printedLine("pick%-off%-end result=kill why=kill target=crystal_maiden") ~= nil,
		"[SHy-ROAM] pick-off-end kill"
	)
end)

T.test("team roam: a cast does not end the pick-off; a read that stays bad does", function()
	local bot, target = pickOffGame(nil)
	GetDesire()
	T.ok(bot._pickOffRun ~= nil, "started")
	-- At her: our spells left the estimate (cast), her HP not down yet: the read is bad (1000 HP at 0).
	target._loc = Vector(300, 0, 0)
	function bot:GetEstimatedDamageToTarget()
		return 0
	end
	local channel = false
	function bot:IsChanneling()
		return channel
	end
	local function ended()
		return printedLine("pick%-off%-end")
	end
	T.stub.time = 900.5
	GetDesire()
	T.eq(ended(), nil, "a bad read just now: kept")
	local arrive = printedLine("pick%-off%-arrive target=crystal_maiden")
	T.ok(arrive ~= nil and string.find(arrive, "startToKill=7.0", 1, true) ~= nil, "arrive line: " .. tostring(arrive))
	T.stub.time = 901
	channel = true
	GetDesire()
	T.stub.time = 902.5
	GetDesire()
	T.eq(ended(), nil, "kept while channelling")
	channel = false
	T.stub.time = 903
	GetDesire()
	T.eq(ended(), nil, "the grace starts at the channel's end")
	T.stub.time = 904
	GetDesire()
	T.eq(ended(), nil, "1s into the grace: kept")
	T.stub.time = 904.6
	GetDesire()
	local line = ended()
	T.ok(line ~= nil and string.find(line, "why=duel", 1, true) ~= nil, "ends why=duel: " .. tostring(line))
	T.ok(line ~= nil and string.find(line, "arrived=true badFor=1.6", 1, true) ~= nil, tostring(line))
	T.eq(bot._pickOffRun, nil, "ended")
	local arrives = 0
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "pick-off-arrive", 1, true) then
			arrives = arrives + 1
		end
	end
	T.eq(arrives, 1, "one arrive line per pick-off")
end)

T.test("team roam: the lane wave on our half first, then the pick-off", function()
	local bot = pickOffGame("away")
	GetDesire()
	T.eq(bot._pickOffRun, nil, "no pick-off while the wave is there")
	T.ok(printedLine("pick%-off%-skip why=wave target=crystal_maiden") ~= nil, "[SHy-ROAM] pick-off-skip why=wave")
end)

T.test("team roam: a hero standing at the wave is fought there", function()
	local bot = pickOffGame("at")
	GetDesire()
	T.ok(bot._pickOffRun ~= nil, "pick-off: farm would not take a wave with her by it")
	T.ok(printedLine("pick%-off target=crystal_maiden .* wave=1") ~= nil, "[SHy-ROAM] pick-off with wave=1")
end)

-- Her T1 stands 300 from her. hp: her HP of 1000.
local function pickOffAtTower(hp)
	local bot, target = pickOffGame(nil)
	target._hp = hp
	function bot:GetActualIncomingDamage(damage)
		return damage * 0.5
	end
	T.stub.towers[TEAM_DIRE][2] = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_bot",
		team = TEAM_DIRE,
		loc = target:GetLocation() + Vector(0, 300, 0),
		hero = false,
	})
	return bot, target
end

T.test("team roam: a nearly dead lone hero is picked off under her tower too (game 251 t=726)", function()
	local bot = pickOffAtTower(1000)
	GetDesire()
	T.eq(bot._pickOffRun, nil, "at full HP her tower keeps him off")

	local target
	bot, target = pickOffAtTower(200)
	GetDesire()
	T.ok(bot._pickOffRun ~= nil, "at 0.2 HP he goes")
	T.ok(printedLine("tower%-dive act=go why=tank target=crystal_maiden .* gate=pick%-off") ~= nil, "the dive line")
	-- Lion comes up behind her: over, as backup.
	T.stub.teams[TEAM_DIRE][4]._loc = target:GetLocation() + Vector(1200, 0, 0)
	T.stub.time = 901
	GetDesire()
	T.eq(bot._pickOffRun, nil, "backup ends it")
end)

T.test("team roam: a running pick-off stops at her tower only while she is healthy", function()
	local bot, target = pickOffAtTower(200)
	GetDesire()
	T.ok(bot._pickOffRun ~= nil, "started")
	target._hp = 900
	T.stub.time = 901
	GetDesire()
	T.eq(bot._pickOffRun, nil, "she healed: over")
	T.ok(printedLine("pick%-off%-end result=leave why=tower") ~= nil, "for the tower, as before")
end)
