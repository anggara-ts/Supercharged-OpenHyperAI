-- bots/lib/systems/pick_off_rules.lua (#350): a core leaves its camp for a lone enemy hero it beats 1-v-1, after the
-- lane wave on our half next to it. Maintainer (2026-12-03): "clear lane wave before 1v1, but prioritize 1v1 over
-- jungle farm".
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut" })
	return require(GetScriptDirectory() .. "/lib/systems/pick_off_rules")
end

T.test("pick-off rules: the duel read is DuelRules' toKill / toDie", function()
	local R = rules()
	local toKill, toDie = R.Read(1000, 600, 150, 50)
	T.near(toKill, 4, 0.001, "600 HP at 150 per second")
	T.near(toDie, 20, 0.001, "1000 HP at 50 per second")
	toKill, toDie = R.Read(1000, 600, 0, nil)
	T.near(toKill, 600, 0.001, "no damage reads as 1 per second, not a division by zero")
	T.near(toDie, 1000, 0.001, "nil damage too")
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
-- the help-ally reads' 1600). His estimated damage kills her in 5s (1000 HP at 200 per second); hers kills him in 20s.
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
		line ~= nil and string.find(line, "toKill=5.0 toDie=20.0 from=farm why=wins dist=2000", 1, true) ~= nil,
		tostring(line)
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
