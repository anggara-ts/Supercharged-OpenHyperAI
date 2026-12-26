-- The high-ground zone rule (#294, maintainer 2026-12-19: "yes please try to build high ground rule"): inside our high
-- ground the base defence follows one zone (inside the T3 line plus HG_ZONE_FRONT in front of each T3 spot) instead of
-- a spot per lane. DefendLaneRules.HgZone / HgZonePlace (where a point is), HgZoneMode (heroes / lanes / sweep, both
-- hero states held HG_HERO_LATCH s after their last sighting), HgSweepTarget (the creep a defender hits, kept
-- HG_TARGET_LATCH s) and HgSweepHolds (the sweep's floor and idle hold).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

-- Each T3 spot from the logged rim (`base-assign lane=<x> rim=<x,y>`: the T3 moved 250 toward the Ancient).
local function t3FromRim(rim, ancient)
	local dx, dy = ancient.x - rim.x, ancient.y - rim.y
	local length = math.sqrt(dx * dx + dy * dy)
	return { x = rim.x - dx / length * 250, y = rim.y - dy / length * 250 }
end
-- Dire, game 210 (1c4f294): Site.dire_ancient and the rims top 3785,5685 / mid 4450,3935 / bot 6241,3263.
local DIRE_ANCIENT = { x = 5517, y = 4981 }
local DIRE_T3 = {
	top = t3FromRim({ x = 3785, y = 5685 }, DIRE_ANCIENT),
	mid = t3FromRim({ x = 4450, y = 3935 }, DIRE_ANCIENT),
	bot = t3FromRim({ x = 6241, y = 3263 }, DIRE_ANCIENT),
}
-- Radiant, game 208 (b6e489d): Site.radiant_ancient and the rims top -6510,-3644 / mid -4822,-4316 / bot -4185,-6022.
local RADIANT_ANCIENT = { x = -5860, y = -5328 }
local RADIANT_T3 = {
	top = t3FromRim({ x = -6510, y = -3644 }, RADIANT_ANCIENT),
	mid = t3FromRim({ x = -4822, y = -4316 }, RADIANT_ANCIENT),
	bot = t3FromRim({ x = -4185, y = -6022 }, RADIANT_ANCIENT),
}
local function zoneOf(R, ancient, t3)
	return R.HgZone(ancient, { t3.top, t3.mid, t3.bot })
end
-- A point `out` past a T3 on the line from the Ancient through it (negative: toward the Ancient).
local function pastT3(ancient, t3, out)
	local dx, dy = t3.x - ancient.x, t3.y - ancient.y
	local length = math.sqrt(dx * dx + dy * dy)
	return { x = t3.x + dx / length * out, y = t3.y + dy / length * out }
end
-- The team's read in defend.lua BaseAssignment (DefendLaneRules.HgZoneRead), with the memo it keeps between reads.
local function modeAt(R, zone, sightings, now, memo)
	return (R.HgZoneRead(zone, sightings, memo or {}, now))
end

T.test("hg zone: inside the T3 line, in front of a T3, near, outside", function()
	local R = rules()
	local zone = zoneOf(R, DIRE_ANCIENT, DIRE_T3)
	T.eq(R.HgZonePlace(zone, DIRE_ANCIENT), "inside", "the Ancient")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, -1000)), "inside", "the bottom barracks / T4s")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, -50)), "inside", "just behind the bottom T3")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, 300)), "front", "a wave hitting the bottom T3")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.mid, 700)), "front", "700 in front of the mid T3")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, 1500)), "near", "1500 down the bottom ramp")
	T.eq(R.HgZonePlace(zone, pastT3(DIRE_ANCIENT, DIRE_T3.top, 3500)), nil, "down the top lane")
	T.eq(R.InHgZone(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, 300)), true, "a front creep is a zone creep")
	T.eq(R.InHgZone(zone, pastT3(DIRE_ANCIENT, DIRE_T3.bot, 1500)), false, "a near creep is not")
	T.eq(R.HgZone(nil, { DIRE_T3.top }), nil, "no Ancient")
	T.eq(R.HgZone(DIRE_ANCIENT, {}), nil, "no T3 spot")
	T.eq(R.HgZonePlace(nil, DIRE_ANCIENT), nil)
end)

T.test(
	"hg zone: game 210 t=3360-3385, Huskar alone on the base sweeps the bottom creeps on the Ancient and T4s",
	function()
		local R = rules()
		local zone = zoneOf(R, DIRE_ANCIENT, DIRE_T3)
		-- The wave from the bottom lane: one on the Ancient, the rest on the T4s 1100-1300 out.
		local onAncient = pastT3(DIRE_ANCIENT, DIRE_T3.bot, -1900)
		local onT4 = pastT3(DIRE_ANCIENT, DIRE_T3.bot, -1000)
		local siege = pastT3(DIRE_ANCIENT, DIRE_T3.bot, -800)
		for _, p in ipairs({ onAncient, onT4, siege }) do
			T.eq(R.InHgZone(zone, p), true, "a base creep is a zone creep")
		end
		-- Before: a creep 900-1400 from the Ancient that is not hitting the Ancient was no target (the pacing).
		T.eq(R.BaseCreepBonus(false, false, 1100), nil, "the old base rim skipped the T4 creeps")
		-- The Radiant heroes: three 13-17s down the mid lane (`heroesSeen=3 heroEta=17`), out of the zone and not near it.
		local far = pastT3(DIRE_ANCIENT, DIRE_T3.mid, 4500)
		T.eq(R.HgZonePlace(zone, far), nil)
		T.eq(modeAt(R, zone, { { x = far.x, y = far.y, age = 0 } }, 3360), "sweep", "no enemy hero in or near the zone")
		-- The pick: the creep on the Ancient first (a priority creep and the nearest).
		local cands = {
			{ key = "ranged-on-ancient", dist = 400, prio = true },
			{ key = "melee-on-t4", dist = 900, prio = false },
			{ key = "siege-on-t4", dist = 1100, prio = true },
		}
		local pick, memo, kept = R.HgSweepTarget(cands, nil, 3360)
		T.eq(pick.key, "ranged-on-ancient")
		T.eq(kept, false)
		-- It dies: the siege within HG_SIEGE_PICK of the nearer melee creep wins.
		table.remove(cands, 1)
		pick, memo = R.HgSweepTarget(cands, memo, 3361)
		T.eq(pick.key, "siege-on-t4", "siege first")
		-- A melee creep walks up 300 from him: the siege is kept for HG_TARGET_LATCH seconds.
		table.insert(cands, { key = "melee-near", dist = 300, prio = false })
		pick, memo, kept = R.HgSweepTarget(cands, memo, 3362.5)
		T.eq(pick.key, "siege-on-t4")
		T.eq(kept, true, "kept=on")
		-- After the latch: the nearest again (the siege is more than HG_SIEGE_PICK further).
		pick, memo, kept = R.HgSweepTarget(cands, memo, 3363.1)
		T.eq(pick.key, "melee-near")
		T.eq(kept, false)
		T.eq(memo.key, "melee-near")
		T.eq((R.HgSweepTarget({}, memo, 3364)), nil, "no zone creep: nothing to sweep")
		-- Sweep holds his floor and his rim for creeps near him; not in another state, not for far creeps.
		T.eq(R.HgSweepHolds("sweep", 900), true)
		T.eq(R.HgSweepHolds("lanes", 900), false)
		T.eq(R.HgSweepHolds("heroes", 900), false)
		T.eq(R.HgSweepHolds("sweep", R.HG_SWEEP_REACH + 1), false)
		T.eq(R.HgSweepHolds("sweep", nil), false)
	end
)

T.test(
	"hg zone: game 208 t=1815-1887, the mid T2 push is outside the zone: the idle top rim lets Primal Beast go",
	function()
		local R = rules()
		local zone = zoneOf(R, RADIANT_ANCIENT, RADIANT_T3)
		-- The mid T2, about 4000 down the mid lane from the T3 (approximate), where 2-4 Dire heroes and their wave were.
		local midT2 = pastT3(RADIANT_ANCIENT, RADIANT_T3.mid, 4000)
		T.eq(R.HgZonePlace(zone, midT2), nil, "the mid T2 is not in or near the zone")
		local sightings = {}
		for i = 1, 3 do
			sightings[i] = { x = midT2.x + 100 * i, y = midT2.y, age = 0 }
		end
		T.eq(modeAt(R, zone, sightings, 1830), "sweep", "the heroes at the mid T2 are not near our high ground")
		-- The zone has no creep: nothing to sweep, no hold, and the idle rim rules apply as before (test_defend_rim_idle).
		T.eq((R.HgSweepTarget({}, nil, 1830)), nil)
		T.eq(R.HgSweepHolds("sweep", nil), false)
		local idleTop = {
			lane = "top",
			need = 0,
			enemyNear = 0,
			enemyAtRim = 0,
			heroes = 0,
			heroesOnWay = 0,
			waveEta = 13,
			waveCreeps = 5,
			waveAllied = 5,
		}
		T.eq(R.RimIdleFloor(idleTop, 0), false, "no floor on the empty top rim")
	end
)

T.test(
	"hg zone: a hero push from the bottom T3 into the high ground: lanes, then heroes, no flip in 3s of fog",
	function()
		local R = rules()
		local zone = zoneOf(R, DIRE_ANCIENT, DIRE_T3)
		-- One read a second, the team's memo kept between them; the engine gives only each hero's latest sighting.
		local memo = {}
		local function hero(out, age)
			local p = pastT3(DIRE_ANCIENT, DIRE_T3.bot, out)
			return { { x = p.x, y = p.y, age = age or 0 } }
		end
		local function read(sightings, now)
			local mode, why, info = R.HgZoneRead(zone, sightings, memo, now)
			return mode, why, info
		end
		T.eq((read(hero(2000), 0)), "lanes", "walking up the bottom ramp: the bottom rim gathers")
		T.eq((read(hero(300), 5)), "lanes", "hitting the bottom T3, not inside yet")
		local mode, why, info = read(hero(-400), 8)
		T.eq(mode, "heroes", "past the T3")
		T.eq(why, "hero-inside")
		T.eq(info.heroes, 1)
		local inside = pastT3(DIRE_ANCIENT, DIRE_T3.bot, -400)
		T.near(info.point.x, inside.x, 1, "the threat point: where the hero stands")
		-- Into the fog for 3s: the last sighting (inside, t=8) still counts.
		for t = 9, 11 do
			T.eq((read(hero(-400, t - 8), t)), "heroes", "in the fog at t=" .. t)
		end
		T.eq((read(hero(-600), 12)), "heroes", "seen again")
		-- Seen at the T3 front a second later: the engine's latest sighting is no longer inside, the memo still is.
		local front = pastT3(DIRE_ANCIENT, DIRE_T3.bot, 300)
		mode, _, info = read(hero(300), 13)
		T.eq(mode, "heroes", "stepped back out: held")
		T.near(info.point.x, front.x, 1, "the threat point follows him to the T3 front")
		T.eq((read(hero(300), 21.9)), "heroes", "9.9s after the last inside sighting")
		T.eq((read(hero(300), 22)), "lanes", "10s: back to the lane rims")
		-- He walks out of the zone (out of sight down the lane) at t=22: the lanes latch runs out 10s after his last
		-- sighting near (t=32), and the lanes state, entered at t=22, holds HG_STATE_MIN (12s) from its switch: sweep
		-- at t=34 (#294 item 40, night 12-23 fix).
		T.eq((read(hero(4000), 23)), "lanes")
		T.eq((read(hero(4000, 9.9), 31.9)), "lanes")
		mode, why, info = read(hero(4000, 10), 32)
		T.eq(mode, "lanes", "the latch ran out, the state's own hold did not")
		T.eq(why, "hold")
		T.eq(info.hold and info.hold.want, "sweep", "the read asks for the sweep")
		T.near(info.hold and info.hold.left or -1, 2, 0.01, "2s left")
		T.eq((read(hero(4000, 10), 33.9)), "lanes")
		mode, why, info = read(hero(4000, 10), 34)
		T.eq(mode, "sweep")
		T.eq(why, "no-heroes")
		T.eq(info.point, nil, "no threat point outside the heroes state")
		T.eq(info.switched, true)
		T.eq(info.dir, "down")
		T.near(info.since, 12, 0.01, "since= the lanes state's switch")
		-- Three switches over 34s, none within 12s of the one before (lanes -> heroes t=8, -> lanes t=22, -> sweep t=34).
		local _, lanesWhy = R.HgZoneMode(nil, 0, 0)
		T.eq(lanesWhy, "hero-near")
	end
)

T.test(
	"hg zone: game 242, a state steps down only 12s after its switch, a step up is at once (#294 item 40)",
	function()
		local R = rules()
		-- Radiant's logged switches (`hg-zone mode= from= since=`) as the raw read, one read a second; each episode starts
		-- in the state the line's from= / since= name. The latch ran from the last sighting, so a state could end 2-9s
		-- after its switch (1817: lanes 7s, 1819: sweep 2s, 2559: lanes 2s, 2598: heroes 9s, 2817: lanes 6s).
		local function replay(start, startAt, raw, from, to)
			local current, at, switches = start, startAt, {}
			for now = from, to do
				local want = "sweep"
				for _, r in ipairs(raw) do
					if now >= r[1] then
						want = r[2]
					end
				end
				local mode = R.HgZoneHold(want, "read", current, at, now)
				if mode ~= current then
					switches[#switches + 1] = string.format("%d %s", now, mode)
					current, at = mode, now
				end
			end
			return table.concat(switches, ", ")
		end
		local episode1 =
			{ { 1785, "heroes" }, { 1810, "lanes" }, { 1817, "sweep" }, { 1819, "lanes" }, { 1829, "sweep" } }
		T.eq(
			replay("heroes", 1785, episode1, 1786, 1845),
			"1810 lanes, 1829 sweep",
			"t=1810-1829: four switches, now two"
		)
		T.eq(
			replay("sweep", 2287, { { 2330, "heroes" }, { 2340, "sweep" } }, 2288, 2360),
			"2330 heroes, 2342 sweep",
			"t=2330: up at once, down 12s later"
		)
		T.eq(
			replay("heroes", 2526, { { 2526, "heroes" }, { 2557, "lanes" }, { 2559, "sweep" } }, 2527, 2588),
			"2557 lanes, 2569 sweep"
		)
		T.eq(
			replay("sweep", 2559, { { 2589, "heroes" }, { 2598, "sweep" } }, 2560, 2620),
			"2589 heroes, 2601 sweep",
			"t=2598 was 9s"
		)
		T.eq(
			replay("heroes", 2765, { { 2765, "heroes" }, { 2810, "lanes" }, { 2817, "sweep" } }, 2766, 2840),
			"2810 lanes, 2822 sweep"
		)
		-- A step up inside the hold: at once (lanes -> heroes 3s after the switch), and the heroes state then holds 12s.
		T.eq(
			replay("sweep", 0, { { 10, "lanes" }, { 13, "heroes" }, { 15, "sweep" } }, 1, 40),
			"10 lanes, 13 heroes, 25 sweep"
		)
		-- The rule's answer while it holds, and no hold for the first read or the same state.
		local mode, why, hold = R.HgZoneHold("sweep", "no-heroes", "lanes", 100, 105)
		T.eq(mode, "lanes")
		T.eq(why, "hold")
		T.eq(hold.want, "sweep")
		T.near(hold.left, R.HG_STATE_MIN - 5, 0.01)
		T.eq(select(3, R.HgZoneHold("sweep", "no-heroes", nil, nil, 105)), nil)
		T.eq((R.HgZoneHold("heroes", "hero-inside", "lanes", 100, 101)), "heroes", "up at once")
		T.eq((R.HgZoneHold("sweep", "no-heroes", "heroes", 100, 112)), "sweep", "12s: down")
	end
)

-- The defend Think end to end (setup as in tests/test_defend_think.lua): Radiant, the mid T3 down, top and bottom T3s
-- standing.
local ANCIENT = { x = -5500, y = -5000 }
local MID_T3 = { x = -4000, y = -3500 }
local function building(name, loc)
	local unit = T.stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end
local function setup()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_RADIANT] = building("npc_dota_goodguys_fort", ANCIENT)
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
	towers[Dota.Tower.Base1] = building("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = building("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	_G.GetBarracks = function()
		return nil
	end
	local creeps = {}
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return listAll(listType)
	end
	_G.GetAmountAlongLane = function(lane)
		return { amount = 0.3, distance = lane == LANE_MID and 100 or 3000 }
	end
	-- Our other four far away (the enemy base), so this bot is the one the rims take.
	for i = 2, 5 do
		Stub.teams[TEAM_RADIANT][i]._loc = Vector(6000, 6000, 0)
	end
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = { "move", loc }
	end
	bot.Action_AttackMove = function(_, loc)
		orders[#orders + 1] = { "attack-move", loc }
	end
	bot.Action_AttackUnit = function(_, unit)
		orders[#orders + 1] = { "attack", unit:GetLocation(), unit }
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	return { bot = bot, Defend = Defend, Dota = Dota, orders = orders, towers = towers, creeps = creeps }
end
local function think(g)
	T.stub.time = T.stub.time + 3
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
end
local function lastLine(pattern)
	for i = #T.stub.printed, 1, -1 do
		if string.find(T.stub.printed[i], pattern) then
			return T.stub.printed[i]
		end
	end
	return nil
end
local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test(
	"hg zone think: game 210, the base defender hits a creep on the T4s that the old Ancient step skipped",
	function()
		local g = setup()
		g.bot._loc = Vector(-5200, -4800, 0)
		think(g) -- the T3s seen standing
		g.towers[g.Dota.Tower.Mid3]._alive = false
		-- Two creeps ~1060 from the Ancient by the T4s, hitting nothing: BaseCreepBonus gave them no score (no target).
		-- (Two: one creep alone is no threat to the base rim, DefendLaneRules.RimThreat, so nobody is assigned.)
		local creep = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee_upgraded",
			team = TEAM_DIRE,
			loc = Vector(-4700, -4300, 0),
		})
		g.creeps[#g.creeps + 1] = creep
		g.creeps[#g.creeps + 1] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee_upgraded",
			team = TEAM_DIRE,
			loc = Vector(-4650, -4350, 0),
		})
		local order = think(g)
		T.eq(order[1], "attack", "attacks it")
		T.eq(order[3], creep)
		local step = lastLine("hg%-step step=")
		T.ok(step ~= nil and string.find(step, "step=hg-sweep", 1, true) ~= nil, "step=hg-sweep: " .. tostring(step))
		T.ok(string.find(step or "", "kept=", 1, true) ~= nil, "kept= on the line")
		local zoneLine = lastLine("hg%-zone mode=")
		T.ok(
			zoneLine ~= nil and string.find(zoneLine, "mode=sweep", 1, true) ~= nil,
			"hg-zone mode=sweep: " .. tostring(zoneLine)
		)
	end
)

T.test("hg zone think: a hero past the mid T3 at the top barracks side: the defender groups where he stands", function()
	local g = setup()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.WeAreStronger = function()
		return true
	end
	g.bot._loc = Vector(-3000, -2800, 0)
	think(g) -- the T3s seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	-- One Dire hero ~1770 from the Ancient, past the mid T3 line and ~900 from the mid rim.
	local heroLoc = { x = -5000, y = -3300 }
	T.stub.teams[TEAM_DIRE][1]._loc = Vector(heroLoc.x, heroLoc.y, 0)
	local order = think(g)
	local step = lastLine("hg%-step step=")
	T.ok(step ~= nil and string.find(step, "why=zone-heroes", 1, true) ~= nil, "why=zone-heroes: " .. tostring(step))
	T.ok(string.find(step or "", "spot=zone", 1, true) ~= nil, "spot=zone")
	T.ok(dist(order[2], heroLoc) <= 300, "goes where the hero stands: " .. dist(order[2], heroLoc))
	local zoneLine = lastLine("hg%-zone mode=")
	T.ok(
		zoneLine ~= nil and string.find(zoneLine, "mode=heroes", 1, true) ~= nil,
		"hg-zone mode=heroes: " .. tostring(zoneLine)
	)
end)
