-- bots/lib/systems/farm_rules.lua (camp side, enemy camps while behind, idle fallback, camp keep window) and
-- the camp side in bots/lib/data/site.lua (Site.IsEnemyCamp, Site.SurveyCamps).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_dazzle" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_rules")
end

-- Tower points from game 062 and the games before it: every [SHy-FARM] enemy-half-withdraw to= is one of our
-- T1-T3 moved 400 toward our fountain (mode_farm_generic.lua NearestOwnTower). Radiant bottom T3 never showed
-- up there; it is the Dire top T3 mirrored. The game reads the real towers at runtime.
local RADIANT_TOWERS = {
	{ x = -6350, y = 1456 },
	{ x = -6510, y = -1271 },
	{ x = -6596, y = -3808 },
	{ x = -1524, y = -1507 },
	{ x = -3291, y = -3026 },
	{ x = -4908, y = -4441 },
	{ x = 4460, y = -6378 },
	{ x = -760, y = -6261 },
	{ x = -3946, y = -5845 },
}
local DIRE_TOWERS = {
	{ x = -4875, y = 6047 },
	{ x = 271, y = 6036 },
	{ x = 3946, y = 5845 },
	{ x = 1128, y = 1116 },
	{ x = 2991, y = 2550 },
	{ x = 4557, y = 4039 },
	{ x = 6300, y = -1841 },
	{ x = 6435, y = 782 },
	{ x = 6406, y = 3426 },
}

-- The 26 camps of game 062 (every camp position in its [SHy-FARM] lines) and their side by position.
local CAMPS = {
	{ -1454, -3356, "radiant" },
	{ -1983, -4815, "radiant" },
	{ -2415, -8402, "radiant" },
	{ -4013, 992, "radiant" },
	{ -5024, -96, "radiant" },
	{ -720, -7696, "radiant" },
	{ -8023, -1838, "radiant" },
	{ -8313, -553, "radiant" },
	{ 186, -5197, "radiant" },
	{ 3978, -5027, "radiant" },
	{ 4520, -8336, "radiant" },
	{ 6712, -7632, "radiant" },
	{ -2596, 3850, "dire" },
	{ -3911, 4829, "dire" },
	{ -4228, 8140, "dire" },
	{ -4824, 3915, "dire" },
	{ -852, 4940, "dire" },
	{ 1064, 2580, "dire" },
	{ 1224, 4176, "dire" },
	{ 2016, 7896, "dire" },
	{ 336, 7696, "dire" },
	{ 3392, -1408, "dire" },
	{ 4352, 48, "dire" },
	{ 4649, -3699, "dire" },
	{ 7928, -120, "dire" },
	{ 8430, 1263, "dire" },
}

T.test("camp side: every game 062 camp by position, edge and corner camps clear of the river", function()
	local R = rules()
	local river = {}
	for _, camp in ipairs(CAMPS) do
		local side, margin = R.CampSide(camp[1], camp[2], RADIANT_TOWERS, DIRE_TOWERS)
		local name = camp[1] .. "," .. camp[2]
		T.eq(side, camp[3], name)
		if margin < R.RIVER_MARGIN then
			river[#river + 1] = name
		end
	end
	-- Radiant dropped these as enemy camps in game 062 ([SHy-FARM] enemy-camp-drop): ours, by a wide margin.
	for _, camp in ipairs({ { -8023, -1838 }, { -8313, -553 }, { -2415, -8402 }, { 186, -5197 } }) do
		local _, margin = R.CampSide(camp[1], camp[2], RADIANT_TOWERS, DIRE_TOWERS)
		T.ok(margin > 4000, camp[1] .. "," .. camp[2] .. " margin " .. margin)
	end
	-- Only the river camps are close calls (they go by the engine's team, see DecideCampSide).
	table.sort(river)
	T.eq(table.concat(river, " "), "-2596,3850 -4824,3915 4649,-3699", "river camps")
end)

T.test("camp side: a corner camp past our safe-lane T1 is ours (the closer-Ancient test says enemy)", function()
	local R = rules()
	local side, margin = R.CampSide(6712, -7632, RADIANT_TOWERS, DIRE_TOWERS)
	T.eq(side, "radiant", "6712,-7632")
	T.ok(margin > 1500, "clear margin, got " .. margin)
	-- Site.radiant_ancient / Site.dire_ancient: the corner measures closer to the Dire Ancient.
	local function dist(ax, ay, bx, by)
		return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
	end
	T.ok(dist(6712, -7632, 5517, 4981) < dist(6712, -7632, -5860, -5328), "closer Ancient would say Dire")
end)

T.test("camp side: no side without both teams' towers", function()
	local R = rules()
	T.eq(R.CampSide(0, 0, {}, {}), nil, "no towers")
	T.eq(R.CampSide(0, 0, RADIANT_TOWERS, {}), nil, "no Dire towers")
end)

T.test("camp side decided: position clear of the river, the engine's team by the river", function()
	local R = rules()
	-- -4824,3915 and 4649,-3699 mirror each other but both measure Dire: the engine's team settles them.
	T.eq(R.DecideCampSide("dire", 761, "radiant"), "radiant", "river camp, engine says Radiant")
	T.eq(R.DecideCampSide("dire", 200, "dire"), "dire", "river camp, engine agrees")
	T.eq(R.DecideCampSide("dire", 761, nil), "dire", "river camp, no engine team")
	-- Clear of the river the position wins, whatever the engine says.
	local side, by = R.DecideCampSide("radiant", 6874, "dire")
	T.eq(side, "radiant", "edge camp")
	T.eq(by, "position", "decided by")
	T.eq(R.DecideCampSide(nil, 0, "dire"), "dire", "no towers")
end)

T.test("enemy camp while behind: open only behind our deeper wave, off the behind lane, nobody seen", function()
	local R = rules()
	-- Our wave 3000 from their Ancient, the camp 4000: wave is deeper.
	T.eq(R.EnemyCampOpenWhileBehind(3000, 4000, false, 0), true, "deeper wave, other lane, nobody seen")
	T.eq(R.EnemyCampOpenWhileBehind(3000, 4000, true, 0), false, "camp's lane is the behind lane")
	T.eq(R.EnemyCampOpenWhileBehind(3000, 4000, false, 1), false, "enemy seen near the camp")
	-- No slack while behind (the normal cover check allows 500).
	T.eq(R.EnemyCampOpenWhileBehind(4200, 4000, false, 0), false, "wave 200 behind the camp")
	T.eq(R.EnemyCampOpenWhileBehind(4000, 4000, false, 0), false, "wave level with the camp")
	local _, why = R.EnemyCampOpenWhileBehind(3000, 4000, true, 2)
	T.eq(why, "lane-behind", "lane first")
end)

T.test("enemy camp covered (not behind): wave at most 500 behind the camp", function()
	local R = rules()
	T.eq(R.EnemyCampCovered(4400, 4000), true, "400 behind")
	T.eq(R.EnemyCampCovered(4600, 4000), false, "600 behind")
end)

-- #333, game 132: a camp with its last neutrals about to die keeps farm at a floor for up to 5s.
local function finishCase(over)
	local s = { n = 1, hp = 300, maxHp = 900, dps = 150, botHp = 0.8, enemies = 0, dist = 300, desire = 0.2 }
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("camp finish: a quick last creep starts the floor, a slow camp does not", function()
	local R = rules()
	local floor, why, killSecs = R.FinishFloor(finishCase())
	T.eq(floor, R.FINISH_FLOOR, "300 HP at 150 dps")
	T.eq(why, "ok", "why")
	T.near(killSecs, 2, 0.01, "kill seconds")
	floor, why = R.FinishFloor(finishCase({ n = 4, hp = 2400, maxHp = 2600 }))
	T.eq(floor, nil, "a full camp")
	T.eq(why, "slow", "slow")
	-- Two creeps with little HP left: up to 6s counts (a support's low dps).
	floor = R.FinishFloor(finishCase({ n = 2, hp = 500, maxHp = 1400, dps = 100 }))
	T.eq(floor, R.FINISH_FLOOR, "2 low creeps, 5s")
	floor = R.FinishFloor(finishCase({ n = 2, hp = 700, maxHp = 1400, dps = 100 }))
	T.eq(floor, nil, "2 creeps at half HP, 7s")
	-- Once started the kill time is not read again; the 5s cap ends it.
	floor = R.FinishFloor(finishCase({ hp = 900, elapsed = 3 }))
	T.eq(floor, R.FINISH_FLOOR, "started, 3s in")
	floor, why = R.FinishFloor(finishCase({ elapsed = 5 }))
	T.eq(floor, nil, "5s cap")
	T.eq(why, "timeout", "timeout")
end)

T.test("camp finish: no floor near enemies, hurt, in a fight, far, in laning or on a hard stop", function()
	local R = rules()
	local cases = {
		{ { n = 0, hp = 0 }, "cleared" },
		{ { enemies = 1 }, "enemy" },
		{ { botHp = 0.35 }, "hurt" },
		{ { teamFight = true }, "fight" },
		{ { dist = 750 }, "left" },
		{ { laning = true }, "laning" },
		{ { desire = 0 }, "hard" },
		{ { hardExit = true }, "hard" },
	}
	for _, case in ipairs(cases) do
		local floor, why = R.FinishFloor(finishCase(case[1]))
		T.eq(floor, nil, case[2])
		T.eq(why, case[2], case[2] .. " why")
	end
	-- Started: creeps kite, so up to 900 from the camp.
	T.eq(R.FinishFloor(finishCase({ dist = 850, elapsed = 1 })), R.FINISH_FLOOR, "kited creep, started")
	T.eq(R.FINISH_HARD_EXIT.serious_defend, true, "serious defend is hard")
	T.eq(R.FINISH_HARD_EXIT.end_fallback, nil, "end fallback is soft")
end)

T.test("camp finish: a defend wins unless it is a forecast pre-defend", function()
	local R = rules()
	local floor, why = R.FinishFloor(finishCase({ defendDesire = 0.75 }))
	T.eq(floor, nil, "tower defend")
	T.eq(why, "defend", "why")
	floor = R.FinishFloor(finishCase({ preDefendDesire = 0.75 }))
	T.eq(floor, R.FINISH_FLOOR_PREDEFEND, "pre-defend waits")
	T.ok(floor > 0.75 and floor < 0.78, "over SENT_DESIRE, under the strength push floor")
	floor = R.FinishFloor(finishCase({ defendDesire = 0.5 }))
	T.eq(floor, R.FINISH_FLOOR, "a weak defend read")
	-- A pre-defend on one lane and a real defend on another: the real one wins.
	floor, why = R.FinishFloor(finishCase({ defendDesire = 0.7, preDefendDesire = 0.75 }))
	T.eq(floor, nil, "real defend on another lane")
	T.eq(why, "defend", "why, two lanes")
	T.eq(R.FinishQuick(2, 500, 1400, 5), true, "two low creeps")
	T.eq(R.FinishQuick(3, 500, 1400, 5), false, "three creeps, 5s")
end)

T.test("idle: fires after 10s under 0.15 doing nothing, once per stretch start", function()
	local R = rules()
	local state = {}
	local fire
	for t = 0, 9 do
		fire = R.IdleStep(state, 1800 + t, 0.10, false)
		T.eq(fire, false, "t+" .. t)
	end
	local idleFor
	fire, idleFor = R.IdleStep(state, 1810, 0.06, false)
	T.eq(fire, true, "10s")
	T.near(idleFor, 10, 0.01, "idle for")
end)

T.test("idle: a busy moment, a real desire or a gap starts over", function()
	local R = rules()
	-- One call per second from `from` to `to`; returns the last result.
	local function run(state, from, to, desire, busy)
		local fire
		for t = from, to do
			fire = R.IdleStep(state, t, desire, busy)
		end
		return fire
	end
	local state = {}
	run(state, 100, 108, 0.10, false)
	T.eq(R.IdleStep(state, 109, 0.10, true), false, "attacking")
	T.eq(run(state, 110, 119, 0.10, false), false, "9s after the attack")
	T.eq(R.IdleStep(state, 120, 0.10, false), true, "10s after the attack")
	-- Desire at the threshold is not idle.
	state = {}
	run(state, 200, 205, 0.10, false)
	T.eq(R.IdleStep(state, 206, 0.15, false), false, "0.15 resets")
	T.eq(run(state, 207, 216, 0.10, false), false, "9s after the reset")
	T.eq(R.IdleStep(state, 217, 0.10, false), true, "10s after the reset")
	-- A gap of more than 2s between calls (the desire returned early) starts over.
	state = {}
	R.IdleStep(state, 300, 0.10, false)
	R.IdleStep(state, 301, 0.10, false)
	T.eq(R.IdleStep(state, 311, 0.10, false), false, "gap of 10s: start over")
	T.eq(R.IdleStep(state, 321, 0.10, false), false, "gap again")
end)

T.test("idle hold: ends on arrival, a higher mode or timeout", function()
	local R = rules()
	T.eq(R.IdleHoldEnds(10, 0, 3000, nil, 0.3), nil, "walking")
	T.eq(R.IdleHoldEnds(10, 0, 500, nil, 0.3), "arrived", "there")
	T.eq(R.IdleHoldEnds(10, 0, 3000, 0.5, 0.3), "other-mode", "push wants more")
	T.eq(R.IdleHoldEnds(10, 0, 3000, 0.2, 0.3), nil, "a lower mode does not end it")
	T.eq(R.IdleHoldEnds(30, 0, 3000, nil, 0.3), "timeout", "25s")
end)

T.test("idle (#140, game 092 Puck at 23% HP): a hurt bot with no heal fires after 3 s", function()
	local R = rules()
	T.eq(R.IdleLowHp(0.23, false), true, "23%, no heal")
	T.eq(R.IdleLowHp(0.23, true), false, "a salve running")
	T.eq(R.IdleLowHp(0.40, false), false, "40%")
	T.eq(R.IdleLowHp(nil, false), false, "unread")
	T.eq(R.IdleAfter(true), R.IDLE_AFTER_LOW_HP)
	T.eq(R.IdleAfter(false), R.IDLE_AFTER)
	local state = {}
	T.eq(R.IdleStep(state, 2266, 0.0, false, nil, R.IdleAfter(true)), false, "start")
	T.eq(R.IdleStep(state, 2268, 0.0, false, nil, R.IdleAfter(true)), false, "2 s")
	T.eq(R.IdleStep(state, 2269, 0.0, false, nil, R.IdleAfter(true)), true, "3 s, not 10")
end)

T.test("camp keep window: no switch to a closer camp within 5s, a hard reason switches at once", function()
	local R = rules()
	T.eq(R.CanSwitchCamp(102, 100, false), false, "2s after the pick")
	T.eq(R.CanSwitchCamp(105, 100, false), true, "5s")
	T.eq(R.CanSwitchCamp(102, 100, true), true, "cleared / unsafe")
	T.eq(R.CanSwitchCamp(102, nil, false), true, "nothing picked")
end)

-- #12 game 132 (Dire, t=1415-1459): spots from the log against the Ancients (approximate map points, about 200 off
-- at most; the game reads the real Ancients). The walk-home test marks the heroes at Radiant's bottom T2 as in their
-- half, and none of the camps the farm switched between; Radiant's 3978,-5027 reads as our half, so the camp's side
-- (Site.IsEnemyCamp) is what keeps it out of the walk-home goal.
local DIRE_ANCIENT, RADIANT_ANCIENT = { x = 5500, y = 4950 }, { x = -5900, y = -5400 }
local function direEnemyHalf(R, x, y)
	local function dist(a)
		return math.sqrt((a.x - x) ^ 2 + (a.y - y) ^ 2)
	end
	return R.InEnemyHalf(dist(RADIANT_ANCIENT), dist(DIRE_ANCIENT))
end
T.test(
	"enemy half: game 132's withdrawing heroes are in their half, the camps they switched between are not",
	function()
		local R = rules()
		T.eq(direEnemyHalf(R, 3429, -5607), true, "Templar Assassin at window-end-withdraw")
		T.eq(direEnemyHalf(R, 2827, -6307), true, "Dazzle at window-end-withdraw")
		T.eq(direEnemyHalf(R, 6300, -1841), false, "the withdraw point (our bottom T1)")
		for _, camp in ipairs({ { 3978, -5027 }, { 3392, -1408 }, { -2596, 3850 }, { 336, 7696 }, { 1224, 4176 } }) do
			T.eq(direEnemyHalf(R, camp[1], camp[2]), false, "camp " .. camp[1] .. "," .. camp[2])
		end
		T.eq(R.InEnemyHalf(5000, 6280), false, "1280 closer is not enough")
		T.eq(R.InEnemyHalf(5000, 6281), true, "more than 1280 closer")
	end
)

-- Fountains: mode_farm_generic.lua's base points.
local DIRE_FOUNTAIN, RADIANT_FOUNTAIN = { x = 7023, y = 6450 }, { x = -7174, y = -6671 }
T.test("wave goal side: a lane front at their corner T1 is not ours though the Ancient test says so", function()
	local R = rules()
	local function direWave(x, y)
		local function dist(a)
			return math.sqrt((a.x - x) ^ 2 + (a.y - y) ^ 2)
		end
		return R.WaveOnOurSide(dist(RADIANT_ANCIENT), dist(DIRE_ANCIENT), dist(DIRE_FOUNTAIN), dist(RADIANT_FOUNTAIN))
	end
	T.eq(direEnemyHalf(R, 4460, -6378), false, "Radiant's bottom T1 by the Ancient test alone")
	T.eq(direWave(4460, -6378), false, "Radiant's bottom T1: nearer their fountain")
	T.eq(direWave(2827, -6307), false, "Dazzle's spot at Radiant's bottom T2")
	T.eq(direWave(6300, -1841), true, "our bottom T1")
	T.eq(direWave(500, 300), true, "mid, just on our side")
	T.eq(direWave(-3000, 5900), true, "our top T1")
end)

T.test("window-end goal: nearest own wave or camp in our half, not taken, within range", function()
	local R = rules()
	-- Templar Assassin at 3429,-5607 (game 132 t=1428).
	local function cands()
		return {
			{ kind = "camp", key = "3978,-5027", dist = 800, enemyHalf = false, enemyCamp = true },
			{ kind = "wave", key = "lane3", dist = 900, enemyHalf = true, enemyCamp = false },
			{ kind = "camp", key = "3392,-1408", dist = 4200, enemyHalf = false, enemyCamp = false },
			{ kind = "camp", key = "4352,48", dist = 5730, enemyHalf = false, enemyCamp = false },
			{ kind = "wave", key = "lane2", dist = 6500, enemyHalf = false, enemyCamp = false },
			{ kind = "camp", key = "336,7696", dist = 13600, enemyHalf = false, enemyCamp = false },
		}
	end
	T.eq(R.WindowEndGoal(cands()).key, "3392,-1408", "Radiant's camp and the wave in their half are out")
	local list = cands()
	list[3].taken = true
	T.eq(R.WindowEndGoal(list).key, "4352,48", "an ally's goal is taken: the next one")
	list[4].taken = true
	T.eq(R.WindowEndGoal(list).key, "lane2", "a wave in our half")
	list[5].taken = true
	T.eq(R.WindowEndGoal(list), nil, "the camp across the map is past the range: none (our nearest tower)")
	T.eq(R.WindowEndGoal(list, 20000).key, "336,7696", "range")
	-- Game 252 t=2155 Silencer and t=2556 Lion, deep in Radiant's half: the nearest goal was 8224 and 9103 away.
	T.eq(R.WindowEndGoal({ { kind = "camp", key = "a", dist = 8224 } }).key, "a", "within a walk of 25 s")
	T.eq(R.WindowEndGoal({ { kind = "camp", key = "a", dist = 9103 } }), nil, "too far for one walk")
	T.eq(R.WindowEndGoal({}), nil, "no candidates")
end)

T.test("camp flip: more than 3 switches within 20s", function()
	local R = rules()
	local times = {}
	T.eq(select(2, R.CampFlipStep(times, 0)), false, "1")
	T.eq(select(2, R.CampFlipStep(times, 5)), false, "2")
	T.eq(select(2, R.CampFlipStep(times, 10)), false, "3")
	local n, flip = R.CampFlipStep(times, 15)
	T.eq(n, 4, "4 in 15s")
	T.eq(flip, true, "flip")
	n, flip = R.CampFlipStep(times, 31)
	T.eq(n, 2, "0, 5 and 10 are older than 20s")
	T.eq(flip, false, "no flip")
end)

-- Site.IsEnemyCamp read `camp.team` off farm's { idx, cattr } wrapper (nil), so every camp was an enemy camp.
T.test("Site.IsEnemyCamp: side by position (engine team by the river), through farm's wrapper too", function()
	T.stub.reset({ hero = "npc_dota_hero_dazzle", team = TEAM_RADIANT })
	for team, list in pairs({ [TEAM_RADIANT] = RADIANT_TOWERS, [TEAM_DIRE] = DIRE_TOWERS }) do
		for i, spot in ipairs(list) do
			T.stub.towers[team][i - 1] = T.stub.newUnit({
				name = "npc_dota_tower",
				team = team,
				loc = Vector(spot.x, spot.y, 0),
			})
		end
	end
	local spawners = {
		-- The engine's team is deliberately wrong on the first one: clear of the river the position decides.
		{ type = "large", team = TEAM_DIRE, location = Vector(-8023, -1838, 0) },
		{ type = "ancient", team = TEAM_DIRE, location = Vector(8430, 1263, 0) },
		-- A river camp that measures Dire by 761: the engine's Radiant decides.
		{ type = "medium", team = TEAM_RADIANT, location = Vector(-4824, 3915, 0) },
	}
	_G.GetNeutralSpawners = function()
		return spawners
	end
	local Site = require(GetScriptDirectory() .. "/lib/data/site")
	T.eq(Site.IsEnemyCamp(spawners[1]), false, "edge camp on our half, raw spawner")
	T.eq(Site.IsEnemyCamp({ idx = 1, cattr = spawners[1] }), false, "same camp through the wrapper")
	T.eq(Site.IsEnemyCamp({ idx = 2, cattr = spawners[2] }), true, "Dire corner camp")
	T.eq(Site.IsEnemyCamp({ idx = 3, cattr = spawners[3] }), false, "river camp, engine says ours")
	T.eq(Site.IsAncientCamp({ idx = 2, cattr = spawners[2] }), true, "ancient through the wrapper")
	T.eq(Site.IsLargeCamp({ idx = 1, cattr = spawners[1] }), true, "large through the wrapper")
	-- Survey: once per team, one line per camp plus a summary; all 18 towers found.
	Site.SurveyCamps(T.stub.bot)
	Site.SurveyCamps(T.stub.bot)
	local lines, sum = 0, nil
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "[SHy-CAMP]", 1, true) then
			lines = lines + 1
			if string.find(line, "survey-sum", 1, true) then
				sum = line
			end
		end
	end
	T.eq(lines, 4, "three camps and a summary, once")
	T.ok(sum ~= nil and string.find(sum, "towers=18", 1, true) ~= nil, "towers: " .. tostring(sum))
	-- Position vs engine: the edge camp and the river camp differ, the corner camp agrees.
	T.ok(sum ~= nil and string.find(sum, "agree=1 disagree=2", 1, true) ~= nil, "summary: " .. tostring(sum))
end)

-- Game 063: farm dropped its camp on every mode end and re-picked the nearest camp from where the bot stood
-- (1334 camp switches, 92 back-and-forth pairs within 60s). A softly dropped camp is picked again for 30s.
T.test("camp memory: a camp dropped on mode end is picked again within 30s unless far off or a hard reason", function()
	local R = rules()
	T.eq(R.ReuseDroppedCamp(110, "pick", "mode-end", 100, 1500, 900), true, "mode end 10s ago, camp near")
	T.eq(R.ReuseDroppedCamp(110, "pick", "mode-not-suitable", 100, 1500, 900), true, "mode not suitable")
	T.eq(R.ReuseDroppedCamp(110, "pick", "withdraw", 100, 1500, nil), true, "withdraw, no other camp")
	T.eq(R.ReuseDroppedCamp(131, "pick", "mode-end", 100, 1500, 900), false, "older than 30s")
	T.eq(R.ReuseDroppedCamp(110, "pick", "low-hp", 100, 1500, 900), false, "low hp is a hard drop")
	T.eq(R.ReuseDroppedCamp(110, "cleared", "mode-end", 100, 1500, 900), false, "cleared wants another camp")
	T.eq(R.ReuseDroppedCamp(110, "pick", "mode-end", 100, 6000, 900), false, "far across the map (TP)")
	T.eq(R.ReuseDroppedCamp(110, "pick", "mode-end", nil, 1500, 900), false, "nothing remembered")
end)

T.test("camp gate: each camp type has its own level; ancient needs armor; HP to start (#140, live game 180)", function()
	local R = rules()
	local function ok(c)
		c.now = c.now or 765
		c.hp = c.hp or 1
		c.armor = c.armor or 10
		return (R.CampAllowed(c))
	end
	T.eq(ok({ type = "small", level = 3 }), true, "small from level 3")
	T.eq(ok({ type = "small", level = 2 }), false, "small at level 2: no")
	T.eq(ok({ type = "medium", level = 5 }), true, "medium from level 5")
	T.eq(ok({ type = "large", level = 6 }), false, "large at level 6: no")
	T.eq(ok({ type = "large", level = 7 }), true, "game 180: level-7 Wraith King may take a large camp at 12:45")
	T.eq(ok({ type = "ancient", level = 10, armor = 5 }), false, "ancient needs armor 6")
	T.eq(ok({ type = "ancient", level = 10, armor = 6 }), true, "ancient at level 10, armor 6")
	T.eq(ok({ type = "small", level = 10, hp = 0.5 }), false, "under 60% HP: no camp")
	T.eq(ok({ type = nil, level = 5 }), true, "unknown type counts as medium")
	T.eq(select(2, R.CampAllowed({ type = "large", level = 6, hp = 1, now = 765 })), "level", "why level")
end)

T.test("camp gate: in the laning phase only a near small / medium camp between waves", function()
	local R = rules()
	local function why(c)
		c.hp, c.armor = 1, 10
		return select(2, R.CampAllowed(c))
	end
	T.eq(why({ type = "small", level = 5, now = 400, dist = 900, laneCreeps = 0 }), "ok", "near small camp, no wave")
	T.eq(why({ type = "large", level = 9, now = 400, dist = 900, laneCreeps = 0 }), "lane-type", "large: after 10:00")
	T.eq(why({ type = "medium", level = 6, now = 400, dist = 1800, laneCreeps = 0 }), "lane-far", "far camp")
	T.eq(why({ type = "small", level = 5, now = 400, dist = 900, laneCreeps = 3 }), "lane-wave", "a wave is near")
	T.eq(why({ type = "large", level = 9, now = 500, turbo = true, dist = 3000, laneCreeps = 2 }), "ok", "turbo: 8:00")
end)

T.test("camp score: gold per second of walk and kill; the held camp stays unless another is 30% better", function()
	local R = rules()
	local near = R.CampScore({ type = "small", dist = 600, speed = 300, dps = 60 })
	local farLarge = R.CampScore({ type = "large", dist = 6000, speed = 300, dps = 60 })
	local nearLarge = R.CampScore({ type = "large", dist = 600, speed = 300, dps = 60 })
	T.ok(near > farLarge, "a near small camp beats a large camp 6000 away")
	T.ok(nearLarge > near * 0.9, "a near large camp is about as good as a near small one at 60 dps")
	local _, gold, walk, kill = R.CampScore({ type = "medium", dist = 900, speed = 300, dps = 50 })
	T.eq(gold, R.CAMP_GOLD.medium, "gold by type")
	T.near(walk, 3, 0.01, "walk = distance / speed")
	T.near(kill, R.CAMP_HP.medium / 50, 0.01, "kill = camp HP / dps")
	local cands = { { key = "a", score = 2.0 }, { key = "b", score = 2.4 }, { key = "c", score = 1.0 } }
	T.eq(R.PickBest(cands, nil), 2, "no held camp: the best")
	T.eq(R.PickBest(cands, "a"), 1, "held camp a: b is only 20% better, keep a")
	T.eq(select(2, R.PickBest(cands, "a")), 2, "runner-up b")
	T.eq(R.PickBest({ { key = "a", score = 1.0 }, { key = "b", score = 1.5 } }, "a"), 2, "50% better: switch")
	T.eq(R.PickBest({}, nil), nil, "no camps")
end)

T.test("farm camp memory: no re-pick within 5 s of a level-gate drop, a drop by another mode is still kept", function()
	local R = rules()
	T.eq(R.UnsuitedWait(772, "mode-not-suitable", true, 770), true, "farm dropped it 2 s ago: wait")
	T.eq(R.UnsuitedWait(776, "mode-not-suitable", true, 770), false, "6 s later: may pick it again")
	T.eq(R.UnsuitedWait(772, "mode-not-suitable", false, 770), false, "another mode had the bot: keep the memory")
	T.eq(R.UnsuitedWait(772, "mode-end", true, 770), false, "mode end: keep the memory")
	T.eq(R.UnsuitedWait(772, "mode-not-suitable", true, nil), false, "no drop time")
end)

T.test("farm camp memory: the memory sits out 5 s after any mode-not-suitable drop (game 182 13:11, n=17)", function()
	local R = rules()
	T.eq(R.MemoryWait(791, "mode-not-suitable", 790.7), true, "dropped 0.3 s ago while the push mode held the bot")
	T.eq(R.MemoryWait(796, "mode-not-suitable", 790.7), false, "5.3 s later: the memory may offer it again")
	T.eq(R.MemoryWait(791, "mode-end", 790.7), false, "mode end: the memory stays")
	T.eq(R.MemoryWait(791, "mode-not-suitable", nil), false, "no drop time")
end)

T.test("farm camp gate: a caller's laning-phase distance limit (pushed-lane outing)", function()
	local R = rules()
	local camp = { type = "small", level = 5, armor = 3, hp = 0.9, now = 250, dist = 1800, laneCreeps = 0 }
	T.eq((R.CampAllowed(camp)), false, "1800 > 1500: too far for the plain laning-phase limit")
	camp.laneDist = 2000
	T.eq((R.CampAllowed(camp)), true, "the outing's own 2000 limit")
end)

-- #12, game 213 (tracker #87 item 204): Sniper's window-end goal camp dropped on a mode end and replaced by another
-- own-half camp (t=2513 `camp-switch why=mode-end>own-half`), Warlock's goal camp replaced by the closer-camp switch
-- (t=2522 `why=closer`).
T.test(
	"farm: the window-end goal camp is taken again after a soft drop and kept from the closer switch (game 213)",
	function()
		local R = rules()
		T.eq(R.GoalCampRetake(false, nil, nil, "-4824,3915"), true, "not used yet: taken")
		T.eq(
			R.GoalCampRetake(true, "-4824,3915", "mode-end", "-4824,3915"),
			true,
			"t=2513 Sniper: a mode end, taken again"
		)
		T.eq(R.GoalCampRetake(true, "-4824,3915", "withdraw", "-4824,3915"), true, "a withdraw drop: taken again")
		T.eq(R.GoalCampRetake(true, nil, nil, "-4824,3915"), false, "a hard drop (cleared, low HP): not again")
		T.eq(R.GoalCampRetake(true, "4352,48", "mode-end", "-4824,3915"), false, "another camp was dropped: not again")
		T.eq(R.GoalCampKeep(2522, 2493, "-2596,3850", "-2596,3850"), true, "t=2522 Warlock: 29s after the goal, kept")
		T.eq(R.GoalCampKeep(2560, 2493, "-2596,3850", "-2596,3850"), false, "past WINDOW_END_GOAL_KEEP: switch allowed")
		T.eq(R.GoalCampKeep(2522, 2493, "-2596,3850", "-852,4940"), false, "not the goal camp: switch allowed")
		T.eq(R.GoalCampKeep(2522, nil, nil, "-852,4940"), false, "no goal")
		T.eq(R.GoalCampKeep(2522, 2493, "lane2", "-852,4940"), false, "a wave goal: switch allowed")
	end
)
