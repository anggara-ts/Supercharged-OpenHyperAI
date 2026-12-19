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
-- The team's read in defend.lua BaseAssignment: the latest sighting inside / in or near the zone, then the state.
local function modeAt(R, zone, sightings, now)
	local insideAt, nearAt = nil, nil
	for _, s in ipairs(sightings) do
		local place = R.HgZonePlace(zone, s)
		local seenAt = now - s.age
		if place ~= nil then
			nearAt = math.max(nearAt or -math.huge, seenAt)
		end
		if place == "inside" then
			insideAt = math.max(insideAt or -math.huge, seenAt)
		end
	end
	return (R.HgZoneMode(insideAt, nearAt, now))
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
		local function hero(out, age)
			local p = pastT3(DIRE_ANCIENT, DIRE_T3.bot, out)
			return { { x = p.x, y = p.y, age = age or 0 } }
		end
		T.eq(modeAt(R, zone, hero(2000), 0), "lanes", "walking up the bottom ramp: the bottom rim gathers")
		T.eq(modeAt(R, zone, hero(300), 5), "lanes", "hitting the bottom T3, not inside yet")
		T.eq(modeAt(R, zone, hero(-400), 8), "heroes", "past the T3")
		-- Into the fog for 3s: the last sighting (inside, t=8) still counts.
		for t = 9, 11 do
			T.eq(modeAt(R, zone, hero(-400, t - 8), t), "heroes", "in the fog at t=" .. t)
		end
		T.eq(modeAt(R, zone, hero(-600), 12), "heroes", "seen again")
		-- Back out in front of the T3: the heroes state holds HG_HERO_LATCH s after the last inside sighting (t=12).
		local insideLast = 12
		local function back(t)
			-- The team's memory: the inside sighting at t=12 plus the hero now at the T3 front.
			local insideP = pastT3(DIRE_ANCIENT, DIRE_T3.bot, -600)
			local frontP = pastT3(DIRE_ANCIENT, DIRE_T3.bot, 300)
			local insideAt = insideLast
			local nearAt = t
			T.eq(R.HgZonePlace(zone, insideP), "inside")
			T.eq(R.HgZonePlace(zone, frontP), "front")
			return (R.HgZoneMode(insideAt, nearAt, t))
		end
		T.eq(back(13), "heroes")
		T.eq(back(21.9), "heroes", "9.9s after the last inside sighting")
		T.eq(back(22), "lanes", "10s: back to the lane rims")
		-- The hero leaves the zone at t=22: the lanes state holds 10s, then the sweep.
		T.eq((R.HgZoneMode(insideLast, 22, 31.9)), "lanes")
		local mode, why = R.HgZoneMode(insideLast, 22, 32)
		T.eq(mode, "sweep")
		T.eq(why, "no-heroes")
		-- Three switches over 32s, none within 10s of the one before (lanes -> heroes t=8, -> lanes t=22, -> sweep t=32).
		local _, heroesWhy = R.HgZoneMode(8, 8, 8)
		T.eq(heroesWhy, "hero-inside")
		local _, lanesWhy = R.HgZoneMode(nil, 0, 0)
		T.eq(lanesWhy, "hero-near")
	end
)
