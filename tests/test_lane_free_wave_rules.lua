-- bots/lib/systems/lane_free_wave_rules.lua: a free enemy wave in the laning mode (#71, live game on build 56070de,
-- 0:38-2:00: Dire's supports pulled the Radiant bottom wave away and Dark Willow and Sniper only waited for last hits
-- while the Dire wave walked to the Radiant T1).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_free_wave_rules")
end

-- Dark Willow: range 600, about 54 damage at level 1 ([SHy-LH] dmg=54).
local function state(creeps, extra)
	local s = {
		creeps = creeps,
		range = 600,
		damage = 54,
		threat = false,
		allies = 2,
		enemies = 2,
		busy = false,
		swingOut = false,
		leaveKills = false,
		towerNear = true,
		atTower = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

local function creep(hp, dist, extra)
	local c = { hp = hp, dist = dist, onBot = false, ours = 0, inTower = false, blocked = false }
	for key, value in pairs(extra or {}) do
		c[key] = value
	end
	return c
end

T.test("free wave: hit the lowest HP creep of a wave none of ours fights", function()
	local R = rules()
	local r = R.Decide(state({ creep(550, 650), creep(146, 700), creep(300, 500) }))
	T.eq(r.act, "hit", "free creeps in reach")
	T.eq(r.target, 2, "lowest HP first")
	T.eq(r.free, true)
	T.eq(r.creeps, 3)
	T.eq(r.ours, 0)
	T.eq(R.LogState(r), "hit")
end)

T.test("free wave: reach is the attack range plus 200", function()
	local R = rules()
	T.eq(R.Decide(state({ creep(300, 800) })).act, "hit", "600 + 200")
	local r = R.Decide(state({ creep(300, 801) }))
	T.eq(r.act, nil, "past the reach")
	T.eq(r.why, "none")
	T.eq(r.free, false)
	T.eq(R.LogState(r), "stop", "no creep in front: stop")
end)

T.test("free wave: stops once one of our creeps is with them", function()
	local R = rules()
	local r = R.Decide(state({ creep(300, 500), creep(200, 600, { ours = 1 }) }))
	T.eq(r.act, nil)
	T.eq(r.why, "ours")
	T.eq(r.ours, 1)
	T.eq(R.LogState(r), "stop")
end)

T.test("free wave: not free while our tower shoots them, nor with the bot in an enemy tower's reach", function()
	local R = rules()
	-- The live game's lh-tower lines (t=53, t=99): our T1 shooting the Dire creeps. The last-hit timing predicts the
	-- tower's shots there, so the normal last hits go on.
	local r = R.Decide(state({ creep(146, 500, { inTower = true }) }, { towerFights = true }))
	T.eq(r.act, nil)
	T.eq(r.why, "tower-fights")
	T.eq(r.free, false)
	T.eq(R.LogState(r), "stop")
	local under = R.Decide(state({ creep(300, 500) }, { botBlocked = true }))
	T.eq(under.act, nil)
	T.eq(under.why, "enemy-tower")
end)

T.test("free wave: an enemy hero set to punish holds it unless we outnumber them", function()
	local R = rules()
	local r = R.Decide(state({ creep(300, 500) }, { threat = true, allies = 2, enemies = 2 }))
	T.eq(r.act, nil, "2 on 2 with a hero in reach")
	T.eq(r.why, "hero")
	T.eq(R.Decide(state({ creep(300, 500) }, { threat = true, allies = 2, enemies = 1 })).act, "hit", "2 on 1")
	T.eq(R.Decide(state({ creep(300, 500) }, { threat = false, allies = 1, enemies = 2 })).act, "hit", "heroes far")
end)

T.test("free wave: a last-hit swing going out and a deliberate aggro win, the state stays", function()
	local R = rules()
	local swing = R.Decide(state({ creep(300, 500) }, { swingOut = true }))
	T.eq(swing.act, nil)
	T.eq(swing.why, "swing")
	T.eq(swing.free, true)
	T.eq(R.LogState(swing), nil, "no start / stop line for a swing")
	local busy = R.Decide(state({ creep(300, 500) }, { busy = true }))
	T.eq(busy.act, nil)
	T.eq(busy.why, "busy")
end)

T.test("free wave: creeps on the bot from outside our tower's range: walk under the tower first", function()
	local R = rules()
	local hitting = { creep(300, 500, { onBot = true }), creep(400, 550) }
	T.eq(R.Decide(state(hitting)).act, "tower", "on the bot, tower near")
	T.eq(R.Decide(state(hitting, { atTower = true })).act, "hit", "already by the tower")
	local inTower = { creep(300, 500, { onBot = true, inTower = true }) }
	T.eq(R.Decide(state(inTower)).act, "hit", "the creep hitting it is in the tower's range already")
	local far = R.Decide(state(hitting, { towerNear = false }))
	T.eq(far.act, nil, "no tower to walk them under")
	T.eq(far.why, "no-tower")
	T.eq(R.Decide(state({ creep(300, 500) }, { towerNear = false })).act, "hit", "not on the bot: hit")
end)

T.test("free wave: never a creep by an enemy tower", function()
	local R = rules()
	local r = R.Decide(state({ creep(100, 500, { blocked = true }), creep(400, 600) }))
	T.eq(r.target, 2, "the blocked creep is skipped")
	local all = R.Decide(state({ creep(100, 500, { blocked = true }) }))
	T.eq(all.act, nil)
	T.eq(all.why, "blocked")
end)

T.test("free wave: a support next to its core leaves the kills", function()
	local R = rules()
	-- Two of its hits: 108.
	local r = R.Decide(state({ creep(100, 500), creep(250, 600), creep(400, 600) }, { leaveKills = true }))
	T.eq(r.target, 2, "the 100 HP creep is the core's; the next lowest")
	local only = R.Decide(state({ creep(100, 500) }, { leaveKills = true }))
	T.eq(only.act, nil)
	T.eq(only.why, "kills")
	T.eq(R.Decide(state({ creep(100, 500) })).target, 1, "a core takes it")
end)

T.test("free wave: keep the creep hit last think unless another is a hit lower", function()
	local R = rules()
	T.eq(R.Decide(state({ creep(200, 500), creep(230, 500) }, { prev = 2 })).target, 2, "30 HP apart: keep")
	T.eq(R.Decide(state({ creep(100, 500), creep(230, 500) }, { prev = 2 })).target, 1, "130 HP apart: switch")
	T.eq(R.Decide(state({ creep(100, 500), creep(230, 900) }, { prev = 2 })).target, 1, "the last one left reach")
end)

T.test("free wave: log on a change of act, at most every 5 s, no stop for a wave never free", function()
	local R = rules()
	T.eq(R.ShouldLog("stop", nil, 10, nil), false, "never free")
	T.eq(R.ShouldLog("hit", nil, 10, nil), true, "start")
	T.eq(R.ShouldLog("hit", "hit", 20, 15), false, "same act")
	T.eq(R.ShouldLog("tower", "hit", 12, 15), false, "a change within 5 s")
	T.eq(R.ShouldLog("tower", "hit", 15, 15), true, "a change after 5 s")
	T.eq(R.ShouldLog("stop", "tower", 30, 20), true, "stop")
	T.eq(R.ShouldLog(nil, "hit", 30, 20), false, "no state this think")
end)

-- The API side (bots/lib/systems/lane_free_wave.lua) with the stub: a bot with two Dire creeps in front and none of
-- ours hits the lower one, then stops once one of our creeps comes.
T.test("free wave think: hits the lowest free creep, stops when our creep comes", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_dark_willow", time = 60 })
	local FreeWave = require(GetScriptDirectory() .. "/lib/systems/lane_free_wave")
	local at = bot:GetLocation()
	local function laneCreep(team, dx, hp)
		local name = team == TEAM_DIRE and "npc_dota_creep_badguys_melee" or "npc_dota_creep_goodguys_melee"
		return Stub.newUnit({ name = name, team = team, loc = Vector(at.x + dx, at.y, 0), hp = hp, maxHp = 550 })
	end
	local enemyCreeps = { laneCreep(TEAM_DIRE, 120, 400), laneCreep(TEAM_DIRE, 140, 150) }
	local allyCreeps = {}
	bot.GetNearbyLaneCreeps = function(self, radius, enemy)
		local list = {}
		for _, unit in ipairs(enemy and enemyCreeps or allyCreeps) do
			if GetUnitToUnitDistance(self, unit) <= radius then
				list[#list + 1] = unit
			end
		end
		return list
	end
	local attacked = nil
	bot.Action_AttackUnit = function(_, unit)
		attacked = unit
	end
	local function printed(pattern)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern) then
				return line
			end
		end
		return nil
	end
	T.eq(FreeWave.Think(bot, { enemies = {} }), true, "acted")
	T.eq(attacked, enemyCreeps[2], "the 150 HP creep")
	T.ok(printed("free%-wave act=hit why=%- creeps=2 ours=0") ~= nil, "start line")
	-- Thinks a second apart (the mode thinks about 3 times a second): still free, no new line.
	for _ = 1, 4 do
		Stub.time = Stub.time + 1
		T.eq(FreeWave.Think(bot, { enemies = {} }), true, "still free")
	end
	local lines = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "free-wave", 1, true) then
			lines = lines + 1
		end
	end
	T.eq(lines, 1, "one start line for the whole wave")
	-- 5 s after the start line, one of our creeps comes.
	allyCreeps = { laneCreep(TEAM_RADIANT, -200, 550) }
	Stub.time = Stub.time + 1
	attacked = nil
	T.eq(FreeWave.Think(bot, { enemies = {} }), false, "our creep is with them")
	T.eq(attacked, nil)
	T.ok(printed("free%-wave act=stop why=ours") ~= nil, "stop line")
end)
