-- bots/lib/systems/defend_lane_rules.lua: a defender keeps its lane, and a defend TP doesn't loop.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_elder_titan" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

T.test("lane pick: game 066 Elder Titan stays on the bottom high ground", function()
	local R = rules()
	-- 81:53: bottom 0.37 with 11 creeps, he stood ~1000 from it; mid read 0.85 with 8 creeps.
	local keep, why = R.KeepLane(
		{ desire = 0.37, creeps = 11, hp = 1, dist = 998 },
		{ desire = 0.85, creeps = 8, hp = 1, dist = 4000 },
		0
	)
	T.eq(keep, true, "keeps bottom")
	T.eq(why, "hold")
	-- 82:15: bottom up to 21 creeps, mid 8.
	T.eq(R.KeepLane({ desire = 0.85, creeps = 21, dist = 900 }, { desire = 0.85, creeps = 8 }, 0), true, "keeps bottom")
end)

T.test("lane pick: the other lane wins when it is clearly worse or the held lane is over", function()
	local R = rules()
	local held = { desire = 0.6, creeps = 4, hp = 1, dist = 800 }
	T.eq((R.KeepLane(held, { desire = 0.85, creeps = 10, hp = 1 }, 0)), false, "10 creeps against 4")
	T.eq((R.KeepLane(held, { desire = 0.85, creeps = 4, hp = 0.6 }, 0)), false, "its building much lower")
	T.eq(
		(R.KeepLane({ desire = 0.05, creeps = 0, dist = 800 }, { desire = 0.85, creeps = 3 }, 0)),
		false,
		"held lane clear"
	)
	-- Out of the held lane's defend mode for 12s: no hold; 4s: hold.
	T.eq((R.KeepLane({ desire = 0.6, creeps = 4 }, { desire = 0.85, creeps = 4 }, 12)), false, "left it")
	T.eq((R.KeepLane({ desire = 0.6, creeps = 4 }, { desire = 0.85, creeps = 4 }, 4)), true, "left it 4s ago")
	-- Heroes, a deeper building or an urgent reason on the other lane always win.
	T.eq((R.KeepLane(held, { desire = 0.7, creeps = 0, heroes = 2 }, 0)), false, "enemy heroes there")
	T.eq((R.KeepLane({ desire = 0.6, creeps = 8, tier = 3 }, { desire = 0.7, creeps = 6, tier = 4 }, 0)), false, "T4")
	for _, why in ipairs({ "group-up", "ancient-last-stand", "ancient-heroes", "base-floor" }) do
		T.eq((R.KeepLane(held, { desire = 0.7, creeps = 0, why = why }, 0)), false, why .. " is never capped")
	end
end)

T.test("defend TP: no repeat to the same lane within 20s, no TP away from a base threat", function()
	local R = rules()
	T.eq(R.DefendTpBlock(100, 2, 90, 2, false, 3000, 6000), "recent", "same lane 10s ago")
	T.eq(R.DefendTpBlock(100, 3, 90, 2, false, 3000, 6000), nil, "other lane")
	T.eq(R.DefendTpBlock(100, 2, 70, 2, false, 3000, 6000), nil, "30s ago")
	-- 82:35: from the Dire base (~1500 from the Ancient) to -3441,-3027 (~12000) with creeps on the high ground.
	T.eq(R.DefendTpBlock(4955, 2, 4915, 2, true, 1500, 12000), "away-from-base", "the walk-back re-TP")
	T.eq(R.DefendTpBlock(4955, nil, nil, 2, true, 9000, 2500), nil, "TP home to the threat is fine")
	T.eq(R.DefendTpBlock(4955, nil, nil, 1, false, 1500, 9000), nil, "no base threat: TP out to a T1")
end)

T.test("lane pick: game 068 tier 0 is unknown, both lanes at the T4s are one base defence", function()
	local R = rules()
	-- t=2457: bottom (held) read tier 0 right after its building fell, with 10 creeps and 5 heroes; mid tier 4, 5
	-- creeps, 1 hero. It was "deeper-tier" for mid.
	local keep, why = R.KeepLane(
		{ desire = 0.12, creeps = 10, heroes = 5, hp = 1, tier = 0 },
		{ desire = 0.12, creeps = 5, heroes = 1, hp = 0.99, tier = 4, why = "hg-outnumbered" },
		0
	)
	T.eq(keep, true, "keeps bottom")
	T.eq(why, "hold")
	-- t=2488 / t=2495: mid and bottom both tier 4: whatever the creep split, the same base defence.
	keep, why = R.KeepLane(
		{ desire = 0.85, creeps = 1, tier = 4, hp = 0.97 },
		{ desire = 0.85, creeps = 8, tier = 4, hp = 0.97, why = "hg-creeps-big" },
		0
	)
	T.eq(keep, true, "no switch between two base lanes")
	T.eq(why, "same-base")
	T.eq(
		(R.KeepLane({ desire = 0.6, tier = 5 }, { desire = 0.7, tier = 4, why = "ancient-heroes" }, 0)),
		false,
		"urgent"
	)
	T.eq((R.KeepLane({ desire = 0.6, creeps = 2, tier = 3 }, { desire = 0.7, creeps = 2, tier = 4 }, 0)), false, "T4")
end)

T.test("lane threat: each creep for one lane, base creeps for the lanes at the T4s", function()
	local R = rules()
	local lanes = { 1, 2, 3 }
	T.eq(R.CreepLane({ [1] = 900, [2] = 150, [3] = 2000 }, lanes, 4000), 2, "nearest path")
	T.eq(R.CreepLane({ [1] = 100, [2] = 100, [3] = 100 }, lanes, 900), "base", "by the Ancient")
	T.eq(R.CreepLane({ [1] = 300, [2] = 300, [3] = 900 }, lanes, nil), 1, "tie: first lane")
	-- A bottom creep 2000 from the bottom T3 counts for bottom only; at a T2 it needs 1600.
	T.eq(R.CountsForLane(3, 3, 3, 2000), true)
	T.eq(R.CountsForLane(3, 2, 3, 2000), false, "not mid's")
	T.eq(R.CountsForLane(3, 3, 2, 2000), false, "out of a T2's reach")
	T.eq(R.CountsForLane("base", 2, 4, nil), true, "base creep, mid at the T4s")
	T.eq(R.CountsForLane("base", 1, 3, nil), false, "base creep, top still has its T3")
end)

T.test("high ground: hold the rim, meet the wave, back to the Ancient only for heroes or hits", function()
	local R = rules()
	T.eq(R.HighGroundStep({ heroesAtAncient = 1 }), "ancient-heroes")
	T.eq(R.HighGroundStep({ heroesAtRim = 2, alliesAtRim = 1 }), "hg-back", "outnumbered at the rim")
	T.eq(R.HighGroundStep({ heroesAtRim = 2, alliesAtRim = 3 }), "hg-fight")
	T.eq(R.HighGroundStep({ heroesAtRim = 3, alliesAtRim = 1, stronger = true }), "hg-fight")
	-- Game 068 52:30: wave at the rim, the Ancient hit earlier: meet the wave, don't hug the Ancient.
	T.eq(R.HighGroundStep({ wave = 6, waveSafe = true, ancientHit = true }), "hg-wave")
	T.eq(R.HighGroundStep({ wave = 6, waveSafe = true, waveNear = true }), "hg-near")
	T.eq(R.HighGroundStep({ wave = 6, waveSafe = false }), "hg-spot", "heroes by the wave: hold the rim")
	T.eq(R.HighGroundStep({ wave = 0, ancientHit = true }), "ancient-hit")
	T.eq(R.HighGroundStep({}), "hg-spot", "nothing: hold the rim")
end)

T.test("base split: rim threat per lane, our creeps holding a wave is no threat", function()
	local R = rules()
	T.eq(R.RimThreat({ enemyAtRim = 2, enemyNear = 4, alliedNear = 6 }), "wave", "at the rim: a threat")
	T.eq(R.RimThreat({ enemyAtRim = 0, enemyNear = 4, alliedNear = 5 }), nil, "our creeps hold it")
	T.eq(R.RimThreat({ enemyAtRim = 0, enemyNear = 4, alliedNear = 1 }), "pushed", "our creeps pushed hard")
	T.eq(R.RimThreat({ heroes = 1 }), "heroes")
	T.eq(R.RimThreat({ ancientHit = true }), "ancient-hit")
	T.eq(R.RimThreat({ enemyNear = 1 }), nil, "one stray creep")
	-- Need: 1 per 5 creeps, +1 for a siege / mega creep, everyone for heroes.
	T.eq(R.RimNeed("wave", 4, false), 1)
	T.eq(R.RimNeed("wave", 4, true), 2, "siege")
	T.eq(R.RimNeed("pushed", 10, false), 2)
	T.eq(R.RimNeed("ancient-hit", 0, false), 1, "at least 1")
	T.eq(R.RimNeed("heroes", 0, false), 5)
	T.eq(R.RimNeed(nil, 8, true), 0, "no threat")
end)

local function bots(list)
	local result = {}
	for _, b in ipairs(list) do
		result[#result + 1] = { id = b[1], dist = { top = b[2], bot = b[3] } }
	end
	return result
end
local function counted(assign, lane)
	local n = 0
	for _, l in pairs(assign) do
		if l == lane then
			n = n + 1
		end
	end
	return n
end

T.test("base split: two waves on two rims split by need, nearest first", function()
	local R = rules()
	local five =
		bots({ { "a", 500, 6000 }, { "b", 900, 5500 }, { "c", 6000, 400 }, { "d", 5000, 800 }, { "e", 4000, 1500 } })
	local rims = {
		{ lane = "top", why = "wave", need = 2, alive = true },
		{ lane = "bot", why = "pushed", need = 3, alive = true },
	}
	local assign, count = R.AssignRims(rims, five, {})
	T.eq(count.top, 2)
	T.eq(count.bot, 3)
	T.eq(assign.a, "top")
	T.eq(assign.c, "bot")
	-- 1-1: two small waves, the other three stay out of the defence.
	rims[1].need, rims[2].need = 1, 1
	assign, count = R.AssignRims(rims, five, {})
	T.eq(count.top, 1)
	T.eq(count.bot, 1)
	T.eq(assign.a, "top")
	T.eq(assign.c, "bot")
	T.eq(assign.b, nil, "not needed")
end)

T.test("base split: a bot keeps its rim mid-wave, a cleared rim frees its bots, heroes pull the group", function()
	local R = rules()
	local two = bots({ { "a", 4000, 500 }, { "b", 4500, 3000 } })
	-- a was sent top; a new bottom wave appears next to him: he stays top while the top wave lives.
	local rims = {
		{ lane = "top", why = "wave", need = 1, alive = true },
		{ lane = "bot", why = "wave", need = 1, alive = true },
	}
	local assign = R.AssignRims(rims, two, { a = "top" })
	T.eq(assign.a, "top", "no rim-to-rim walk")
	T.eq(assign.b, "bot")
	-- The top wave is cleared: a is free, but bottom has b already: a leaves the defence.
	rims[1] = { lane = "top", why = nil, need = 0, alive = false }
	assign = R.AssignRims(rims, two, assign)
	T.eq(assign.b, "bot", "b keeps bottom while its wave lives")
	T.eq(assign.a, nil, "a leaves the defence")
	-- Enemy heroes at the top rim: everyone goes there.
	rims[1] = { lane = "top", why = "heroes", need = 5, alive = true, heroes = 2 }
	assign = R.AssignRims(rims, two, assign)
	T.eq(assign.a, "top")
	T.eq(assign.b, "top")
end)

T.test("base split: a hero pull is not kept after the heroes leave; a held wave frees its bots after 5s", function()
	local R = rules()
	local five =
		bots({ { "a", 500, 6000 }, { "b", 900, 5500 }, { "c", 1200, 400 }, { "d", 1500, 800 }, { "e", 2000, 1500 } })
	local rims = { { lane = "top", why = "heroes", need = 5, alive = true, heroes = 2 } }
	local assign, count, keep = R.AssignRims(rims, five, {})
	T.eq(count.top, 5, "everyone to the heroes")
	-- The heroes left, 3 creeps remain: 1 kept (the nearest), 4 freed.
	rims[1] = { lane = "top", why = "wave", need = 1, alive = true }
	assign, count = R.AssignRims(rims, five, keep)
	T.eq(count.top, 1)
	T.eq(assign.a, "top")
	T.eq(assign.b, nil, "freed")
	-- RimAlive: threatened, or the wave lives up to 5s after the last threat.
	T.eq(R.RimAlive("wave", 3, 0), true)
	T.eq(R.RimAlive(nil, 3, 4), true, "our creeps hold it, 4s")
	T.eq(R.RimAlive(nil, 3, 6), false, "held for 6s: free the bots")
	T.eq(R.RimAlive(nil, 0, 1), false, "cleared")
end)

-- #294, live game on 77ed2d5 (40:55, maintainer: "dire bots still idle behind ancient when mid tower is under attack").
-- Both Dire T4s were down (t=2154, t=2421), so the hold point was 900 behind the Ancient, ~2400 from the mid rim.
-- Distances are approximate, from `hg-step ... toSpot=` (Keeper 150 and Huskar 344 from the hold point, Templar
-- Assassin 2053) and the map (mid rim 4450,3935, bottom rim 6241,3263, base rim 5742,5209).
local function lateBots()
	return {
		{ id = "huskar", dist = { mid = 2600, bot = 2900, base = 800 }, holdDist = 344 },
		{ id = "keeper", dist = { mid = 2450, bot = 2700, base = 560 }, holdDist = 150 },
		{ id = "templar", dist = { mid = 2300, bot = 1400, base = 2000 }, holdDist = 2053 },
	}
end

T.test("base split (#294, live t=2446): the idle base rim frees its bots, mid takes all three, no lone hold", function()
	local R = rules()
	local three = lateBots()
	-- `lane=mid ... wave=7 need=5 why=pushed heroesSeen=3`, `lane=bot ... need=0 why=none`, `lane=base ... need=0
	-- assigned=huskar,keeper_of_the_light,templar_assassin why=none` (one creep lingering at the Ancient: alive).
	local mid = { lane = "mid", why = "pushed", alive = true, enemyNear = 7, heroesOnWay = 3 }
	mid.need = R.RimNeedWithHeroes("pushed", 2, 3)
	local rims = {
		mid,
		{ lane = "bot", why = nil, need = 0, alive = false, enemyNear = 0, heroesOnWay = 0 },
		{ lane = "base", why = nil, need = 0, alive = true, enemyNear = 1, heroesOnWay = 0 },
	}
	local before = { huskar = "base", keeper = "base", templar = "base" }
	-- Before: the base rim kept all three.
	local assign, count = R.AssignRims(rims, three, before)
	T.eq(count.base, 3, "before: kept on the idle base rim")
	T.eq(count.mid, 0)
	-- Now: the idle rim keeps nobody while mid needs bots.
	local previous, free = R.FreeIdleRims(rims, three, before)
	T.eq(free, 3, "all three free")
	T.eq(next(previous), nil)
	assign, count = R.AssignRims(rims, three, previous)
	local pooled = R.PoolGroupRims(rims, assign, count, three)
	T.eq(count.mid, 3, "mid takes all three")
	T.eq(#(pooled.mid or {}), 3, "pooled")
	local held = R.LoneRimHold(rims, assign, count, three)
	T.eq(next(held), nil, "no lone hold: two wait at the hold point")
	T.eq(assign.keeper, "mid")
	T.eq(assign.templar, "mid")
	T.eq(assign.huskar, "mid")
	-- Still held when nobody is at the hold point or the rim and the two nearest are not together (1150 apart).
	local spread = lateBots()
	spread[1].dist.mid, spread[2].dist.mid, spread[3].dist.mid = 3600, 2450, 4800
	for _, b in ipairs(spread) do
		b.holdDist = nil
	end
	assign, count = R.AssignRims(rims, spread, {})
	pooled = R.PoolGroupRims(rims, assign, count, spread)
	T.eq(#(pooled.mid or {}), 3)
	held = R.LoneRimHold(rims, assign, count, spread, pooled)
	T.eq(held.keeper, "mid", "out of reach and not together: held")
	T.eq(held.huskar, "mid")
	T.eq(pooled.mid, nil, "a held group is no pool (no pool= on the line)")
	-- The deadlock itself: the same spread, Huskar and Keeper at the hold point 900 behind the Ancient (both T4s down,
	-- out of the 2200 reach of the rim): they count as there and all three go.
	spread[1].holdDist, spread[2].holdDist = 344, 150
	assign, count = R.AssignRims(rims, spread, {})
	held = R.LoneRimHold(rims, assign, count, spread)
	T.eq(next(held), nil, "the two at the hold point release the hold")
	T.eq(count.mid, 3)
end)

T.test(
	"base split (#294, live t=2443): a creep rim's lone bot joins the hero rim instead of one bot on each",
	function()
		local R = rules()
		local all = lateBots()
		local two = { all[2], all[3] } -- Huskar dead until t=2445
		local rims = {
			{ lane = "mid", why = "pushed", need = 5, alive = true, enemyNear = 6, heroesOnWay = 3 },
			{ lane = "bot", why = "wave", need = 1, alive = true, enemyNear = 2, heroesOnWay = 0 },
			{ lane = "base", why = nil, need = 0, alive = true, enemyNear = 1, heroesOnWay = 0 },
		}
		local previous, free = R.FreeIdleRims(rims, two, { keeper = "base" })
		T.eq(free, 2)
		local assign, count = R.AssignRims(rims, two, previous)
		T.eq(assign.templar, "bot", "nearest pair: Templar Assassin to the bottom wave")
		T.eq(assign.keeper, "mid", "Keeper alone to mid")
		local pooled = R.PoolGroupRims(rims, assign, count, two)
		T.eq(assign.templar, "mid", "pooled with Keeper")
		T.eq(count.mid, 2)
		T.eq(count.bot, 0)
		T.eq(#(pooled.mid or {}), 2)
		-- 2300 and 2450 from the rim: they arrive together.
		local held = R.LoneRimHold(rims, assign, count, two)
		T.eq(next(held), nil)
		-- One bot in all: it stays on the creep rim (no lone walk to the three heroes).
		local one = { lateBots()[3] }
		assign, count = R.AssignRims(rims, one, {})
		pooled = R.PoolGroupRims(rims, assign, count, one)
		T.eq(assign.templar, "bot")
		T.eq(pooled.mid, nil)
		-- Keeper far away (5000 from mid, not at the hold point): the pair would only be held, so Templar Assassin
		-- keeps the bottom wave and Keeper alone is held.
		local far = lateBots()
		far[2].dist.mid, far[2].holdDist = 5000, 3000
		local pair = { far[2], far[3] }
		assign, count = R.AssignRims(rims, pair, {})
		pooled = R.PoolGroupRims(rims, assign, count, pair)
		T.eq(assign.templar, "bot", "not taken for a group that would wait")
		T.eq(pooled.mid, nil)
		held = R.LoneRimHold(rims, assign, count, pair, pooled)
		T.eq(held.keeper, "mid")
	end
)

T.test(
	"base split (#294): a cleared rim keeps its bots when no other rim needs them; a rim keeps only its need",
	function()
		local R = rules()
		local two = bots({ { "a", 500, 6000 }, { "b", 900, 5500 } })
		local rims = {
			{ lane = "top", why = nil, need = 0, alive = true },
			{ lane = "bot", why = nil, need = 0, alive = false },
		}
		local previous, free = R.FreeIdleRims(rims, two, { a = "top", b = "top" })
		T.eq(previous.a, "top", "the wave lingers, nobody else needs them")
		T.eq(previous.b, "top")
		T.eq(free, 0)
		-- The bottom rim needs one: top keeps nobody (need 0), both free.
		rims[2] = { lane = "bot", why = "wave", need = 1, alive = true }
		previous, free = R.FreeIdleRims(rims, two, { a = "top", b = "top" })
		T.eq(next(previous), nil)
		T.eq(free, 2)
		-- Top needs one with two kept, bottom needs one: top keeps the nearer (a), b is free.
		rims[1] = { lane = "top", why = "wave", need = 1, alive = true }
		previous, free = R.FreeIdleRims(rims, two, { a = "top", b = "top" })
		T.eq(previous.a, "top")
		T.eq(previous.b, nil)
		T.eq(free, 1)
		local assign = R.AssignRims(rims, two, previous)
		T.eq(assign.b, "bot")
	end
)

-- #294, live game on 7132d75 (57:27, maintainer: "dire is being pushed on top and bottom lane, with creep wave distance
-- relatively equals to the dire highground. the defenders seems to be back and forth rather than split-defending
-- assigning a hero for each top and bottom lane"). Rim rows from the `base-assign` lines t=3430-3451 (wave / ours /
-- next / nextOurs / nextEta / heroesSeen); distances approximate. Huskar stands nearest to both rims.
local function churnBots()
	return {
		{ id = "bex", dist = { top = 900, mid = 2600, bot = 5000, base = 2000 } },
		{ id = "huskar", dist = { top = 800, mid = 2500, bot = 1000, base = 1800 } },
		{ id = "templar_assassin", dist = { top = 1000, mid = 3000, bot = 4200, base = 2200 } },
	}
end
-- The rim fields BaseAssignment fills, from one row per rim: RimThreat, RimNeedWithHeroes, RimAlive.
local function churnRims(R, rows, lastThreat, now)
	local rims = {}
	for _, r in ipairs(rows) do
		local rim = {
			lane = r[1],
			enemyNear = r.wave or 0,
			enemyAtRim = r.atRim or 0,
			alliedNear = r.ours or 0,
			waveCreeps = r.next or 0,
			waveAllied = r.nextOurs or 0,
			waveEta = r.nextEta,
			heroes = 0,
			heroesOnWay = r.heroesSeen or 0,
			heroEta = r.heroEta,
		}
		rim.why = R.RimThreat(rim)
		rim.need = R.RimNeedWithHeroes(
			rim.why,
			R.RimNeed(rim.why, rim.why == "early" and rim.waveCreeps or rim.enemyNear, false),
			rim.heroesOnWay,
			rim.heroEta
		)
		if rim.why ~= nil then
			lastThreat[rim.lane] = now
		end
		rim.alive = R.RimAlive(rim.why, rim.enemyNear, now - (lastThreat[rim.lane] or -999))
		rims[#rims + 1] = rim
	end
	return rims
end

T.test("base split (#294, live 7132d75 57:27): two pushed rims get one bot each first, chosen together", function()
	local R = rules()
	local lastThreat = {}
	-- Top 7 creeps (need 2), bottom 4 (need 1).
	local rims = churnRims(R, { { "top", wave = 7, ours = 2 }, { "bot", wave = 4, ours = 1 } }, lastThreat, 0)
	T.eq(rims[1].need, 2)
	T.eq(rims[2].need, 1)
	-- Before: nearest pair first, Huskar (800) and Bex (900) fill the top rim and the bottom wave gets the far one.
	local assign = R.AssignRims(rims, churnBots(), {})
	T.eq(assign.huskar, "top")
	T.eq(assign.bex, "top")
	T.eq(assign.templar_assassin, "bot", "4200 away")
	-- Now: one per rim first, least total distance (Bex 900 + Huskar 1000). Both rims are creep-only, so each needs
	-- one (live game on 38657b6, maintainer decision 2026-12-13): no extra bot for the bigger wave any more.
	local plan = R.PlanRims(rims, churnBots(), { since = {}, now = 0 })
	T.eq(plan.assign.bex, "top")
	T.eq(plan.assign.huskar, "bot")
	T.eq(plan.assign.templar_assassin, nil, "creep-only: one defender each, the third is free")
	T.eq(rims[1].creepOnly, true)
	T.eq(rims[1].need, 1, "7 creeps: need=1")
	T.eq(#plan.info.split, 2, "split=top:bex,bot:huskar")
	T.eq(plan.info.split[1].lane, "top")
	T.eq(plan.info.split[1].id, "bex")
	T.eq(plan.info.split[2].lane, "bot")
	T.eq(plan.info.split[2].id, "huskar")
	T.eq(#plan.moves, 0)
end)

T.test(
	"base split (#294, live 7132d75 57:27): the churn keeps every bot on its rim, then frees a cleared one",
	function()
		local R = rules()
		local lastThreat, since = {}, {}
		local function second(now, rows)
			local plan = R.PlanRims(churnRims(R, rows, lastThreat, now), churnBots(), { since = since, now = now })
			return plan
		end
		local mid = { "mid", next = 3, nextOurs = 0, nextEta = 25, heroesSeen = 4, heroEta = 25 }
		local rows = {
			{ 0, { { "top", wave = 7, ours = 2 }, { "bot", wave = 4, ours = 1 } } },
			{ 1, { { "top", wave = 7, ours = 5 }, { "bot", wave = 4, ours = 4 } } },
			-- t=3430-3434: our creeps hold the top wave (`wave=4 ours=7 need=0`); the old rule let go after 5s.
			{ 8, { { "top", wave = 4, ours = 7 }, { "bot", wave = 6, ours = 5 } } },
			-- t=3436: four heroes seen far down mid (`nextEta=25 heroesSeen=4`): no group rim, no lone hold, nobody to mid.
			{ 10, { { "top", wave = 4, ours = 7 }, { "bot", wave = 6, ours = 5 }, mid } },
			{ 14, { { "top", wave = 3, ours = 7 }, { "bot", wave = 6, ours = 5 }, mid } },
			-- t=3444-3450: both rims pushed again.
			{
				20,
				{
					{ "top", wave = 3, ours = 2 },
					{ "bot", wave = 7, ours = 2 },
					{ "mid", next = 5, nextOurs = 3, nextEta = 22 },
				},
			},
		}
		-- Both creep rims need one bot (creep-only, live game on 38657b6, maintainer decision 2026-12-13), so Templar
		-- Assassin is free. At t=10-14 the mid rim (four heroes 25s out) forms no gather (Huskar keeps the bottom wave,
		-- only Templar Assassin is free) and gets nobody (FarGroupRim): he is not held at the Ancient. At t=20 mid is a
		-- creep rim and he takes it.
		for _, row in ipairs(rows) do
			local plan = second(row[1], row[2])
			local at = " (t=" .. row[1] .. ")"
			T.eq(plan.assign.bex, "top", "bex" .. at)
			T.eq(plan.assign.huskar, "bot", "huskar" .. at)
			T.eq(plan.assign.templar_assassin, row[1] == 20 and "mid" or nil, "templar_assassin" .. at)
			T.eq(#plan.moves, 0, "no move" .. at)
			T.eq(next(plan.loneHold), nil, "no lone hold" .. at)
			if row[1] == 8 then
				T.eq(plan.info.kept.bex.lane, "top", "kept=bex:top:8")
				T.eq(plan.info.kept.bex.secs, 8)
			end
			if row[1] == 10 then
				T.eq(plan.info.gather, nil, "no gather: one bot free")
				T.eq(plan.count.mid, 0, "the far sighting pulls nobody")
				T.eq(plan.count.base or 0, 0, "nobody held at the Ancient")
			end
		end
		-- The top wave is cleared and the next one is 30s out; 25s after he got it, Bex is free. Templar Assassin keeps
		-- mid (given 5s ago); the bottom wave needs one (Huskar has it): nobody moves.
		local plan = second(25, {
			{ "top", wave = 0, ours = 0, next = 0, nextEta = 30 },
			{ "bot", wave = 6, ours = 2 },
			{ "mid", next = 0 },
		})
		T.eq(plan.assign.huskar, "bot")
		T.eq(plan.assign.templar_assassin, "mid", "kept: given 5s ago")
		T.eq(plan.assign.bex, nil)
		T.eq(#plan.moves, 0)
		-- A new top wave 5s later: Bex, free, gets the top rim again (one bot per needy rim) and his time starts again.
		local again = {
			{ "top", wave = 5, ours = 1 },
			{ "bot", wave = 6, ours = 2 },
			{ "mid", next = 0 },
		}
		plan = second(30, again)
		T.eq(plan.assign.bex, "top")
		T.eq(#plan.moves, 0, "the same rim: no move")
		T.eq(#plan.info.split, 2)
		T.eq(plan.info.split[1].id, "bex")
		T.eq(plan.info.split[2].id, "huskar", "bottom's nearest")
		plan = second(31, again)
		T.eq(plan.info.kept.bex.lane, "top")
		T.eq(plan.info.kept.bex.secs, 1, "kept=bex:top:1, not 31")
	end
)

T.test("base split (#294, live 7132d75 57:27): a kept bot moves for heroes arriving, a spare after 10s", function()
	local R = rules()
	local lastThreat = {}
	local since = {
		bex = { lane = "top", at = 0, on = true, pull = false },
		huskar = { lane = "bot", at = 0, on = true, pull = false },
	}
	local function second(now, heroEta)
		local rows = {
			{ "top", wave = 4, ours = 1 },
			{ "bot", wave = 4, ours = 1 },
			{ "mid", wave = 3, ours = 0, heroesSeen = 1, heroEta = heroEta },
		}
		return R.PlanRims(churnRims(R, rows, lastThreat, now), churnBots(), { since = since, now = now })
	end
	-- A hero 8s out: nobody moves; the free bot takes the empty mid rim.
	local plan = second(3, 8)
	T.eq(plan.assign.bex, "top")
	T.eq(plan.assign.huskar, "bot")
	T.eq(plan.assign.templar_assassin, "mid")
	T.eq(#plan.moves, 0)
	T.eq(#plan.info.split, 3)
	-- 4s out: mid's nearest bot (Huskar, 2500) goes, from the bottom rim.
	plan = second(4, 4)
	T.eq(plan.assign.huskar, "mid")
	T.eq(plan.moves[1].id, "huskar")
	T.eq(plan.moves[1].why, "heroes")
	T.eq(plan.assign.templar_assassin, "mid", "kept: given 1s ago")
	T.eq(plan.count.bot, 0)
	-- 10s after Templar Assassin got mid, he is mid's spare (Huskar is nearer) and the empty bottom wave takes him.
	for now = 5, 12 do
		plan = second(now, 4)
		T.eq(plan.assign.templar_assassin, "mid", "t=" .. now)
	end
	plan = second(13, 4)
	T.eq(plan.assign.templar_assassin, "bot")
	T.eq(plan.assign.huskar, "mid")
	T.eq(plan.moves[1].why, "split")
	T.eq(plan.moves[1].held, 10)
end)

T.test("base split (#294, live 7132d75 57:27): heroes far down the lane are no group rim", function()
	local R = rules()
	-- The Dire mid rim (4450,3935) and a lane front toward the Radiant side; four heroes in sight ~7500 out on that line.
	local rim, front = { x = 4450, y = 3935 }, { x = 0, y = 0 }
	local length = math.sqrt(4450 * 4450 + 3935 * 3935)
	local function on(d, side)
		return { x = rim.x - 4450 / length * d + side, y = rim.y - 3935 / length * d - side, age = 0 }
	end
	local seen = { on(7500, 0), on(7600, 100), on(7700, -100), on(7800, 50) }
	local n, eta = R.RimHeroesOnWay(seen, front, rim)
	T.eq(n, 4)
	T.near(eta, 25, 0.5, "7500 at 300")
	T.eq(R.RimNeedWithHeroes("early", 1, n, eta), 1, "far: the creep count decides")
	T.eq(R.RimNeedWithHeroes("early", 1, n, 8), 5, "near: everyone")
	-- A sighting's age counts as walked: seen 10s ago at 7500 is 15s out.
	seen[1].age = 10
	n, eta = R.RimHeroesOnWay(seen, front, rim)
	T.near(eta, 15, 0.5, "aged sighting")
	-- Game 122 t=932 (tests/test_defend_rim_heroes.lua): the five seen 9-11s before at the fallen bottom T2, 3350-3860
	-- from the bottom rim, are near (~0s): that lone hold stays.
	local bottom = { x = 6241, y = 3263 }
	local five = {
		{ x = 6000, y = -587, age = 10 },
		{ x = 5869, y = -63, age = 11 },
		{ x = 6349, y = -515, age = 10 },
		{ x = 6100, y = -300, age = 9 },
	}
	n, eta = R.RimHeroesOnWay(five, { x = 6250, y = 2260 }, bottom)
	T.eq(n, 4)
	T.ok(eta < 1, "game 122 t=932: near, " .. tostring(eta))
	T.eq(R.RimNeedWithHeroes("early", 1, n, eta), 5, "game 122: everyone")
	seen[1].age = 0
	n, eta = R.RimHeroesOnWay(seen, front, rim)
	-- One bot on mid with them 25s out: it goes; 8s out: it holds at the T4s.
	local bots = { { id = "bex", dist = { mid = 2600, base = 2000 } } }
	local rims = { { lane = "mid", why = "early", need = 1, heroesOnWay = n, heroEta = eta } }
	local assign, count = { bex = "mid" }, { mid = 1 }
	-- (LoneRimHold also returns the released bots: keep only the held ones for next.)
	T.eq(next((R.LoneRimHold(rims, assign, count, bots))), nil, "no lone=hold for a far sighting")
	T.eq(assign.bex, "mid")
	rims[1].heroEta = 8
	T.eq(R.LoneRimHold(rims, assign, count, bots).bex, "mid", "held for near heroes")
	T.eq(assign.bex, "base")
end)

T.test(
	"base split (#294, game 133 t=2901): 5 heroes on the bottom rim 28s out gather the bots, no 1+1 split",
	function()
		local R = rules()
		-- `lane=mid need=2 assigned=necrolyte,shadow_demon,techies why=early heroesSeen=0`, `lane=bot need=2 why=early
		-- heroesSeen=5 heroEta=28`; Visage free after Roshan. Distances approximate (the five at the Roshan pit, ~3000 from
		-- both rims).
		local function team()
			return {
				{ id = "necrolyte", dist = { mid = 1500, bot = 2800, base = 3000 } },
				{ id = "shadow_demon", dist = { mid = 1600, bot = 2900, base = 3100 } },
				{ id = "techies", dist = { mid = 1400, bot = 2700, base = 3000 } },
				{ id = "visage", dist = { mid = 2500, bot = 2000, base = 3000 } },
				{ id = "muerta", dist = { mid = 2600, bot = 2200, base = 3100 } },
			}
		end
		local function rimsNow()
			return {
				{ lane = "mid", why = "early", need = 2, alive = true, waveCreeps = 10, heroesOnWay = 0 },
				{ lane = "bot", why = "early", need = 2, alive = false, waveCreeps = 6, heroesOnWay = 5, heroEta = 28 },
				{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
			}
		end
		local function midTrio()
			return {
				necrolyte = { lane = "mid", at = 2900, on = true },
				shadow_demon = { lane = "mid", at = 2900, on = true },
				techies = { lane = "mid", at = 2900, on = true },
			}
		end
		local plan = R.PlanRims(rimsNow(), team(), { since = midTrio(), now = 2901 })
		local onBot, onMid, held = 0, 0, 0
		for id, lane in pairs(plan.assign) do
			onBot = onBot + (lane == "bot" and 1 or 0)
			onMid = onMid + (lane == "mid" and 1 or 0)
		end
		for _ in pairs(plan.loneHold) do
			held = held + 1
		end
		T.eq(plan.info.gather, "bot")
		-- The creep-only mid rim keeps one defender, its nearest (live game on 38657b6, maintainer decision 2026-12-13:
		-- one bot holds a creep push); the other four gather.
		T.eq(onMid, 1, "one defender stays on the creep-only mid rim")
		T.eq(plan.assign.techies, "mid", "the nearest to it (1400)")
		T.eq(onBot + held, 4, "the other four go to the bottom rim or wait together")
		T.ok(onBot >= 2 or held == 0, "never one bot alone")
		T.eq(#plan.info.split, 0, "no 1+1 split")
		-- One bot far from the hero rim (4000) and next to the creep rim keeps the creeps.
		local far = team()
		far[3].dist.bot = 4000
		plan = R.PlanRims(rimsNow(), far, { since = midTrio(), now = 2901 })
		T.eq(plan.assign.techies, "mid", "the far bot stays on the creep rim")
		T.ok(plan.assign.visage == "bot" or plan.loneHold.visage ~= nil)
		-- A lone bot (no other bot to wait for) is not held for the far heroes (the 57:27 rule).
		local one = { team()[4] }
		plan = R.PlanRims(rimsNow(), one, { since = {}, now = 2901 })
		T.eq(next(plan.loneHold), nil)
	end
)

T.test("lone poke (#294, live 7132d75 35:50): a held Keeper steps out behind the mid T3 to Illuminate", function()
	local R = rules()
	-- `base-assign lane=mid rim=4450,3935`; the Dire Ancient from bots/lib/data/site.lua (5517,4981). Lina, Muerta and
	-- Visage hit the mid T3 (4272,3758) from about 3700-3800,3200-3300 (positions approximate). Illuminate's wave
	-- travels 1550 (range; the game-file note in defend_lane_rules.lua).
	local rim, ancient = { x = 4450, y = 3935 }, { x = 5517, y = 4981 }
	local heroes = { { x = 3700, y = 3200 }, { x = 3750, y = 3250 }, { x = 3800, y = 3300 } }
	local aim = heroes[3]
	local length = math.sqrt((ancient.x - rim.x) ^ 2 + (ancient.y - rim.y) ^ 2)
	local function behind(d)
		return { x = rim.x + (ancient.x - rim.x) / length * d, y = rim.y + (ancient.y - rim.y) / length * d }
	end
	local function dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	local reach = 1550
	-- Before: the hold ~500 from the Ancient (~1000 behind the rim) is ~1900 from the heroes: out of reach (`no-aim`).
	local hold = behind(length - 500)
	T.eq(
		(R.LonePokeFrom(hold, rim, ancient, aim, heroes, reach, R.LonePokeHeroDist(false))),
		false,
		"not from the hold"
	)
	-- Now: the spot furthest back that still reaches (1450 with the margin) and keeps 1200 from every hero: 500 behind
	-- the rim, ~1410 from Visage, ~990 from the Ancient.
	local x, y, heroDist = R.LonePokeSpot(rim, ancient, aim, heroes, reach, R.LonePokeHeroDist(false))
	T.ok(x ~= nil, "a spot")
	T.near(dist({ x = x, y = y }, rim), 500, 1, "500 behind the rim")
	T.ok(heroDist >= 1200 and heroDist <= 1450, "heroDist " .. tostring(heroDist))
	T.ok(dist({ x = x, y = y }, ancient) < dist(rim, ancient), "behind the rim, toward the Ancient")
	T.eq((R.LonePokeFrom({ x = x, y = y }, rim, ancient, aim, heroes, reach, 1200)), true, "casts from there")
	-- Never past the tower: a spot 300 in front of the rim reaches (700 to the aim) with no hero near, but is not taken.
	local front = behind(-300)
	T.eq((R.LonePokeFrom(behind(0), rim, ancient, behind(-1000), {}, reach, 1200)), true, "from the rim itself")
	T.eq((R.LonePokeFrom(front, rim, ancient, behind(-1000), {}, reach, 1200)), false, "not past the rim")
	-- The aim too far out for any spot behind the rim: out-of-reach, keep the hold.
	local nx, why = R.LonePokeSpot(rim, ancient, behind(-1600), {}, reach, 1200)
	T.eq(nx, nil)
	T.eq(why, "out-of-reach")
	-- Spirit Form: the wave 800 out, a hero 420 out. 1200 needs 780 behind the rim, the reach allows 650: keep the hold
	-- (too-close). 1000 needs 580: the spot 600 behind, 1020 from the hero.
	local wave, close = behind(-800), { behind(-420) }
	nx, why = R.LonePokeSpot(rim, ancient, wave, close, reach, R.LonePokeHeroDist(false))
	T.eq(nx, nil, "no spot without Spirit Form")
	T.eq(why, "too-close")
	x, y, heroDist = R.LonePokeSpot(rim, ancient, wave, close, reach, R.LonePokeHeroDist(true))
	T.ok(x ~= nil, "a spot in Spirit Form")
	T.near(dist({ x = x, y = y }, rim), 600, 1)
	T.near(heroDist, 1020, 1)
	-- A spell that reaches less than the hero distance never finds a spot.
	nx, why = R.LonePokeSpot(rim, ancient, aim, heroes, 1200, 1200)
	T.eq(nx, nil)
	T.ok(why == "too-close" or why == "out-of-reach", tostring(why))
end)

T.test("early start (game 069): the next wave's ETA against the defender's", function()
	local R = rules()
	-- A wave 4000 out: 4000 / 325 = 12.3s.
	local waveEta = R.WaveEta(4000)
	T.near(waveEta, 12.3, 0.1)
	-- A defender 6000 away walking at 300: 20s, later than the wave minus 3s: start now.
	local myEta, via = R.DefenderEta(6000, 300, false, nil)
	T.near(myEta, 20, 0.01)
	T.eq(via, "walk")
	T.eq(R.StartEarly(waveEta, myEta), true, "6000 away: start")
	-- 1500 away: 5s, it can wait.
	T.eq(R.StartEarly(waveEta, (R.DefenderEta(1500, 300, false, nil))), false, "1500 away: not yet")
	-- 9000 away with a TP ready: 3s channel + 600 walk from the tower = 5s beats 30s of walking; not yet.
	myEta, via = R.DefenderEta(9000, 300, true, 600)
	T.near(myEta, 5, 0.01)
	T.eq(via, "tp")
	T.eq(R.StartEarly(waveEta, myEta), false, "TP ready: not yet")
	-- RimThreat: the next wave counts only while our creeps meeting it are fewer, and within 25s.
	T.eq(R.RimThreat({ waveEta = 12, waveCreeps = 4, waveAllied = 1 }), "early")
	T.eq(R.RimThreat({ waveEta = 12, waveCreeps = 4, waveAllied = 4 }), nil, "our creeps meet it")
	T.eq(R.RimThreat({ waveEta = 40, waveCreeps = 4, waveAllied = 0 }), nil, "too far off")
	T.eq(R.RimNeed("early", 4, true), 2)
end)

T.test("lane defence (game 069): after a lane-back, stay back 4s unless even for 3s", function()
	local R = rules()
	T.eq(R.LaneStayBack(100, false, nil, nil), true, "outnumbered")
	-- Back at 100 (hold to 104): even again at 101, still back at 102; even for 3s at 104 or the hold over.
	T.eq(R.LaneStayBack(102, true, 104, 101), true, "even for 1s")
	T.eq(R.LaneStayBack(103.5, true, 104, 100.5), false, "even for 3s")
	T.eq(R.LaneStayBack(104, true, 104, 103.9), false, "hold over")
	T.eq(R.LaneStayBack(102, true, nil, nil), false, "no hold, even: go")
end)

T.test("base lane (#294): the team's rim assignment decides, the seen lane only without one", function()
	local R = rules()
	-- Game 091, 38:23: the gate saw the heroes on top, the assignment put the bot on the mid rim.
	local lane, why, conflict = R.ChooseBaseLane("mid", "top")
	T.eq(lane, "mid", "the assignment wins")
	T.eq(why, "assigned")
	T.eq(conflict, true, "the two disagreed")
	lane, why, conflict = R.ChooseBaseLane("mid", "mid")
	T.eq(lane, "mid")
	T.eq(conflict, false, "same lane: no conflict")
	lane, why, conflict = R.ChooseBaseLane(nil, "top")
	T.eq(lane, "top", "no assignment: the seen lane")
	T.eq(why, "seen")
	T.eq(conflict, false)
	T.eq((R.ChooseBaseLane(nil, nil)), nil, "nothing to pick")
end)

T.test("base split (#294): heroes at the Ancient pull the group to the base rim on a tie with a lane rim", function()
	local R = rules()
	local three = bots({ { "a", 3000, 3000 }, { "b", 2000, 4000 }, { "c", 4000, 2000 } })
	-- Game 091, 38:39: four heroes counted at the mid rim and at the base rim; all bots went to mid before.
	local rims = {
		{ lane = "mid", why = "heroes", heroes = 4, need = 5, alive = true },
		{ lane = "base", why = "heroes", heroes = 4, need = 5, alive = true },
	}
	local assign = R.AssignRims(rims, three, {})
	T.eq(assign.a, "base")
	T.eq(assign.b, "base")
	T.eq(assign.c, "base")
	-- More heroes at a lane rim still win there.
	rims[1].heroes = 5
	assign = R.AssignRims(rims, three, {})
	T.eq(assign.a, "mid", "five at mid against four at the base")
end)

T.test("commit gate (#295): an assigned base lane is never zeroed by the other-lane gate", function()
	local R = rules()
	-- Game 092, 43:41: Valve's weighted desires and a commit on another lane zeroed the assigned lane, so
	-- every lane read 0 while heroes stood on the Ancient.
	local desires = { top = 3, mid = 1, bot = 2 }
	local dists = { top = 4000, mid = 800, bot = 2000 }
	local samples = {
		{ desires = desires, dists = dists, commit = "bot", active = true, take = false },
		{ desires = desires, dists = dists, commit = "top", active = true, take = true },
		{ desires = { top = 0.2, mid = 0.2, bot = 3 }, dists = dists, commit = "bot", active = true, take = true },
	}
	for _, sample in ipairs(samples) do
		local reason =
			R.CommitZero("mid", "mid", sample.desires, sample.dists, sample.commit, sample.active, true, sample.take)
		T.eq(reason, nil, "assigned mid stays")
	end
	T.eq(
		R.CommitZero("top", "mid", desires, dists, "bot", true, false, false),
		"other-lane",
		"another lane still loses"
	)
	T.eq(
		R.CommitZero("bot", "mid", desires, dists, "bot", true, true, true),
		"other-lane",
		"a deeper tier does not steal it"
	)
	-- No assignment: Valve's top wins, and a live commit still zeroes the others.
	T.eq(R.CommitZero("mid", nil, desires, dists, 0, false, false, false), "other-lane")
	T.eq(R.CommitZero("mid", nil, desires, dists, "bot", true, false, false), "committed-other")
	-- The deeper tier may take the commit only when no base lane is assigned.
	T.eq(R.CommitZero("top", nil, desires, dists, "bot", true, false, true), nil, "deeper tier")
	-- 2+ heroes at the Ancient, no assignment yet: the gate does not zero any lane.
	T.eq(R.CommitZero("mid", nil, desires, dists, "bot", true, true, false), nil)
	T.eq(R.CommitZero("top", nil, desires, dists, "bot", true, true, false), nil)
	T.eq(R.CommitZero("bot", nil, desires, dists, "bot", true, true, false), nil)
	-- One Valve lane: the gate does not run, so it cannot zero the assigned lane.
	local reason, _, gateRan = R.CommitZero("mid", "mid", { mid = 2 }, dists, "bot", true, false, false)
	T.eq(gateRan, false)
	T.eq(reason, nil)
end)

T.test("base split (#295): a hero rim holds for 5s unless another has 2 more heroes", function()
	local R = rules()
	local three = bots({ { "a", 3000, 3000 }, { "b", 2000, 4000 }, { "c", 4000, 2000 } })
	local rims = {
		{ lane = "mid", why = "heroes", heroes = 4, need = 5, alive = true },
		{ lane = "base", why = "heroes", heroes = 4, need = 5, alive = true },
	}
	local assign, _, _, held, why = R.AssignRims(rims, three, {}, nil, 100)
	T.eq(assign.a, "base", "tie: the base rim")
	T.eq(why, "heroes")
	-- 2s later mid has one more hero: stay on the base.
	rims[1].heroes = 5
	assign, _, _, held, why = R.AssignRims(rims, three, {}, held, 102)
	T.eq(assign.a, "base", "one more hero does not switch")
	T.eq(why, "hold")
	T.eq(assign.b, "base")
	-- Two more heroes than the held rim: switch now.
	rims[1].heroes = 6
	assign, _, _, held, why = R.AssignRims(rims, three, {}, held, 103)
	T.eq(assign.a, "mid", "two more heroes")
	T.eq(why, "more-heroes")
	-- The 5s hold has run out: a one-hero lead may switch.
	rims[1].heroes = 4
	rims[2].heroes = 3
	assign, _, _, _, why = R.AssignRims(rims, three, {}, { lane = "base", at = 100, heroes = 4 }, 106)
	T.eq(assign.a, "mid")
	T.eq(why, "hold-over")
	-- The held entrance empties for a frame while heroes walk to another one: the hold stays.
	local emptied = {
		{ lane = "mid", why = "heroes", heroes = 1, need = 2, alive = true },
		{ lane = "base", why = nil, heroes = 0, need = 0, alive = false },
	}
	assign, _, _, held, why = R.AssignRims(emptied, three, {}, { lane = "base", at = 100, heroes = 4 }, 102)
	T.eq(assign.a, "base", "an empty frame does not end the hold")
	T.eq(why, "hold")
	T.eq(held.at, 100)
	emptied[1].heroes = 6
	assign, _, _, _, why = R.AssignRims(emptied, three, {}, { lane = "base", at = 100, heroes = 4 }, 103)
	T.eq(assign.a, "mid", "two more than the count we held")
	T.eq(why, "more-heroes")
	local none = {
		{ lane = "mid", why = nil, heroes = 0, need = 0, alive = false },
		{ lane = "base", why = nil, heroes = 0, need = 0, alive = false },
	}
	assign, _, _, held, why = R.AssignRims(none, three, {}, { lane = "base", at = 100, heroes = 4 }, 104)
	T.eq(assign.a, "base", "nobody at a rim yet: stay")
	T.eq(why, "hold")
	T.eq(held.at, 100)
end)

T.test("kill window (#400, 7132d75 t=2788): Dazzle defends the top rim, far pushers stay in the push", function()
	local R = rules()
	-- The enemy five dead; top rim: 13 creeps (9 at the rim), no enemy hero; mid rim: a wave (t=2796).
	T.eq(R.PushWindowOpen(5), true, "wipe")
	T.eq(R.PushWindowOpen(1), false, "one dead is no window")
	local function rimsAt(topDist, midDist)
		return {
			{ lane = "top", why = "wave", dist = topDist },
			{ lane = "mid", why = "wave", dist = midDist },
			{ lane = "base", why = nil, dist = 1000 },
		}
	end
	-- Dazzle in push_tower_bot at 0.90, ~1,400 from the top rim: walks there in ~4.5s, so he is a defender.
	local skip = R.BaseAssignSkip({ window = true, pushing = true, speed = 310, rims = rimsAt(1376, 2200) })
	T.eq(skip, false, "Dazzle stays in the assignment")
	-- Templar Assassin pushing bot ~11,900 away (36s walking; the window holds her TP): left out, mid stays short.
	local taSkip, taWhy, taRim, taEta = R.BaseAssignSkip({
		window = true,
		pushing = true,
		speed = 330,
		tpReady = true,
		rims = rimsAt(12400, 11900),
	})
	T.eq(taSkip, true, "TA is no defender")
	T.eq(taWhy, "far")
	T.eq(taRim, "mid")
	T.near(taEta, 11900 / 330, 0.01, "walking: the window holds her TP")
	-- Out of a push mode her ready TP counts (3 s channel + the walk from the landing): a defender.
	local tpRims = rimsAt(12400, 11900)
	tpRims[2].tpWalk = 600
	T.eq((R.BaseAssignSkip({ window = true, pushing = false, speed = 330, tpReady = true, rims = tpRims })), false)
	-- Since game 132 a far bot is skipped without a window too (no TP: 36 s walking).
	T.eq((R.BaseAssignSkip({ window = false, pushing = true, speed = 330, rims = rimsAt(12400, 11900) })), true)
	-- Not with enemy heroes at a rim, nor with the Ancient losing HP.
	local heroRims = rimsAt(12400, 11900)
	heroRims[3].why = "heroes"
	T.eq((R.BaseAssignSkip({ window = true, pushing = true, speed = 330, rims = heroRims })), false)
	heroRims[3].why = "ancient-hit"
	T.eq((R.BaseAssignSkip({ window = true, pushing = true, speed = 330, rims = heroRims })), false)
	-- 2026-12-28 (Q25, game 279 t=2224): a Tormentor bot the objective hold keeps is left out, with no latch; enemy
	-- heroes at a rim still pull it.
	local objSkip, objWhy, objRim, _, _, objLatch =
		R.BaseAssignSkip({ speed = 330, objectiveHold = true, rims = rimsAt(9000, 8000) })
	T.eq(objSkip, true)
	T.eq(objWhy, "objective")
	T.eq(objRim, "mid")
	T.eq(objLatch, nil, "no latch: free for the rim once the hold ends")
	T.eq((R.BaseAssignSkip({ speed = 330, objectiveHold = true, rims = heroRims })), false)
	T.eq(
		select(2, R.BaseAssignSkip({ speed = 330, roshan = true, objectiveHold = true, rims = rimsAt(900, 800) })),
		"roshan"
	)
	-- An early rim: its wave's ETA counts (25s away + 10s grace covers a 30s walk).
	local early = { { lane = "top", why = "early", waveEta = 25, dist = 9300 } }
	T.eq((R.BaseAssignSkip({ window = true, pushing = true, speed = 310, rims = early })), false)
	-- The assignment without the skipped pushers: Dazzle gets top, nobody is sent to mid.
	local rims = {
		{ lane = "top", why = "wave", need = 4, alive = true },
		{ lane = "mid", why = "wave", need = 1, alive = true },
	}
	local assign = R.AssignRims(rims, { { id = "dazzle", dist = { top = 1376, mid = 2200 } } }, {
		bex = "top",
		huskar = "top",
		templar_assassin = "mid",
	})
	T.eq(assign.dazzle, "top")
	T.eq(assign.templar_assassin, nil, "TA is not kept on mid")
	-- His rim floor: 0.85 for 13 creeps, raised over the window's 0.90 push while the window is open.
	-- He walks the 1,376 in ~4.4s; the wave is at the rim (threat 0).
	local floor, raised = R.WindowBaseFloor(0.85, true, 1376 / 310, 0)
	T.eq(floor, 0.92)
	T.eq(raised, true)
	T.ok(floor > 0.9, "beats the advantage push")
	T.eq((R.WindowBaseFloor(0.85, false, 4, 0)), 0.85, "no window: unchanged")
	T.eq((R.WindowBaseFloor(0.95, true, 4, 0)), 0.95, "never lowered")
	-- A far bot assigned while it was not in a push mode (e.g. attack right after the kills, 36s walking, no TP):
	-- its floor stays 0.85, so it stays with the push instead of walking home.
	T.eq((R.WindowBaseFloor(0.85, true, 11900 / 330, 0)), 0.85, "far bot: unchanged")
	-- The same bot with a ready TP (4s, as bex / huskar read `rim-early ... myEta=4 via=tp`): raised.
	T.eq((R.WindowBaseFloor(0.85, true, 4, 0)), 0.92, "TP in time")
	T.eq((R.WindowBaseFloor(0.85, true, nil, 0)), 0.85, "no ETA: unchanged")
end)

T.test("base-assign skip (#400, game 132): fight, roshan, far and the latch", function()
	local R = rules()
	-- t=4054: the bottom rim "pushed" (10 creeps, ours 9, wave ETA 5); muerta 13,248 away at the Dire T4 with a ready
	-- TP (`eta=3,3`), blinking on huskar with bex, keeper and huskar around (attack mode).
	local bot = { { lane = "bot", why = "pushed", waveEta = 5, dist = 13248, tpWalk = 300 } }
	local fight = {
		speed = 340,
		tpReady = true,
		enemyHalf = true,
		heroesNear = 3,
		rims = bot,
		now = 4054,
	}
	local skip, why, lane, eta, threat, latch = R.BaseAssignSkip(fight)
	T.eq(skip, true, "a fight in the enemy half keeps him")
	T.eq(why, "fight")
	T.eq(lane, "bot")
	T.ok(eta < 5, "in time by TP, skipped anyway: " .. tostring(eta))
	T.eq(threat, 5)
	T.eq(latch.why, "fight")
	-- Retreating, in our half, or no enemy hero near: no fight skip (the TP brings him in time).
	fight.retreating = true
	T.eq((R.BaseAssignSkip(fight)), false, "retreating")
	fight.retreating, fight.enemyHalf = false, false
	T.eq((R.BaseAssignSkip(fight)), false, "our half")
	fight.enemyHalf, fight.heroesNear = true, 0
	T.eq((R.BaseAssignSkip(fight)), false, "no hero near")
	-- The latch: a second later his mode flipped (no hero read this second); still skipped, still the fight.
	fight.heroesNear, fight.latch, fight.now = 0, latch, 4055
	skip, why = R.BaseAssignSkip(fight)
	T.eq(skip, true, "latched")
	T.eq(why, "fight")
	-- The latch ends: the rim's threat ends, he reaches the rim, or BASE_SKIP_LATCH passes.
	T.eq(
		(R.BaseAssignSkip({ speed = 340, rims = { { lane = "bot", dist = 13248 } }, latch = latch, now = 4055 })),
		false
	)
	local arrived = { { lane = "bot", why = "pushed", waveEta = 5, dist = 900 } }
	T.eq((R.BaseAssignSkip({ speed = 340, rims = arrived, latch = latch, now = 4060 })), false, "arrived")
	fight.now = 4054 + R.BASE_SKIP_LATCH + 1
	T.eq((R.BaseAssignSkip(fight)), false, "latch over")
	-- A hero rim pulls him whatever the latch.
	local heroRim = { { lane = "bot", why = "heroes", dist = 13248 } }
	T.eq((R.BaseAssignSkip({ speed = 340, rims = heroRim, latch = latch, now = 4056 })), false)
	-- Roshan (t=3965): a bot committed to the take is never sent to an early rim, even 1,000 away.
	local early = { { lane = "mid", why = "early", waveEta = 10, dist = 1000 } }
	skip, why = R.BaseAssignSkip({ speed = 300, roshan = true, rims = early, now = 3965 })
	T.eq(skip, true)
	T.eq(why, "roshan")
	-- Far (t=2305-2320, kill window, muerta pushing mid, no TP): the early rim turned "pushed" with the wave 7 s out.
	-- The pushed rim keeps its wave ETA (13 s walking against 7 + 10): a defender, no flip at the rim change.
	local pushed = { { lane = "bot", why = "pushed", waveEta = 7, dist = 13 * 330 } }
	T.eq((R.BaseAssignSkip({ window = true, pushing = true, speed = 330, rims = pushed, now = 2307 })), false)
	-- A wave at the rim (threat 0) and 13 s out: far. The next seconds read 10 s (in time), still latched.
	local atRim = { { lane = "bot", why = "wave", dist = 13 * 330 } }
	local farSkip, farWhy, _, _, _, farLatch =
		R.BaseAssignSkip({ window = true, pushing = true, speed = 330, rims = atRim, now = 2307 })
	T.eq(farSkip, true)
	T.eq(farWhy, "far")
	atRim[1].dist = 10 * 330
	skip, why = R.BaseAssignSkip({ window = false, speed = 330, rims = atRim, latch = farLatch, now = 2310 })
	T.eq(skip, true, "no flip back at the grace line")
	T.eq(why, "far")
	-- No threatened rim: nothing to skip.
	T.eq((R.BaseAssignSkip({ speed = 330, rims = { { lane = "bot", dist = 9000 } } })), false)
end)

T.test("lane hero (#400): a hero on the lane, at its front or by the wave keeps the defender back", function()
	local R = rules()
	-- Our T3 at amount 0.8 of the lane, their T1 at 0.3 (either order works).
	local function hero(fields)
		local h = { seenAgo = 0, laneDist = 3000, amount = 0.5, frontDist = 6000, waveDist = 5000 }
		for k, v in pairs(fields) do
			h[k] = v
		end
		return h
	end
	T.eq(R.LaneHero({}, 0.8, 0.3), nil, "no heroes")
	T.eq(R.LaneHero({ hero({}) }, 0.8, 0.3), nil, "in the jungle, away from the front and the wave")
	local index, where = R.LaneHero({ hero({}), hero({ laneDist = 300, amount = 0.55 }) }, 0.8, 0.3)
	T.eq(index, 2, "visible on the lane between our T3 and their T1")
	T.eq(where, "lane")
	T.eq(select(1, R.LaneHero({ hero({ laneDist = 300, amount = 0.55 }) }, 0.3, 0.8)), 1, "ends in either order")
	T.eq(R.LaneHero({ hero({ laneDist = 300, amount = 0.2 }) }, 0.8, 0.3), nil, "behind their T1")
	T.eq(select(2, R.LaneHero({ hero({ frontDist = 1800 }) }, 0.8, 0.3)), "front", "by the lane front")
	T.eq(select(2, R.LaneHero({ hero({ waveDist = 1500 }) }, 0.8, 0.3)), "wave", "by the wave")
	-- Fog memory: seen 3 s ago counts, 6 s ago does not.
	T.eq(select(1, R.LaneHero({ hero({ seenAgo = 3, waveDist = 1500 }) }, 0.8, 0.3)), 1, "seen 3 s ago")
	T.eq(R.LaneHero({ hero({ seenAgo = 6, waveDist = 1500 }) }, 0.8, 0.3), nil, "seen 6 s ago")
	-- No lane ends known: the whole lane.
	T.eq(select(1, R.LaneHero({ hero({ laneDist = 300, amount = 0.05 }) })), 1, "the whole lane")
end)

T.test("high ground meet (#400, test game df7ed7d 37:00): walk out to a wave below the step-down", function()
	local R = rules()
	-- Keeper of the Light at the top rim, the wave ~2200 out fighting our creeps, no enemy hero, 82% HP.
	T.eq(R.HighGroundMeet({ waveRimDist = 2200, hp = 0.82, botRimDist = 60 }), true, "meets the wave")
	local ok, why = R.HighGroundMeet({ waveRimDist = 2200, hp = 0.82, botRimDist = 60, waveAtRim = true })
	T.eq(ok, false)
	T.eq(why, "no-wave", "a wave at the rim: the existing steps")
	T.eq(select(2, R.HighGroundMeet({ waveRimDist = 2700, hp = 0.82, botRimDist = 60 })), "no-wave", "past the reach")
	T.eq(select(2, R.HighGroundMeet({ hp = 0.82, botRimDist = 60 })), "no-wave", "no creep")
	-- "if enemy were visible on top lane, waiting behind tower is better" (maintainer, 2026-12-12).
	T.eq(select(2, R.HighGroundMeet({ waveRimDist = 2200, hp = 0.82, botRimDist = 60, laneHero = true })), "lane-hero")
	T.eq(select(2, R.HighGroundMeet({ waveRimDist = 2200, hp = 0.45, botRimDist = 60 })), "low-hp")
	-- Still walking in (t=2242: 5100 from the rim): to the rim first, not through the jungle to the wave.
	T.eq(select(2, R.HighGroundMeet({ waveRimDist = 2200, hp = 1, botRimDist = 5100 })), "far")
	T.eq(R.HighGroundMeet({ waveRimDist = 2200, hp = 1, botRimDist = 2400 }), true, "walked out with the wave: kept")
end)

T.test("lone wave hit (#400, test game df7ed7d 42:00): a ranged defender hits the creeps on our building", function()
	local R = rules()
	-- Keeper of the Light behind the Ancient, six creeps hitting the mid barracks, no enemy hero, no other creep.
	local onRax = {}
	for i = 1, 6 do
		onRax[i] = { hitsBuilding = true, botDist = 1500 + 20 * i }
	end
	T.eq(R.LoneWaveHit({ attackRange = 600, cands = onRax }), 1, "the nearest creep on the barracks")
	T.eq(select(2, R.LoneWaveHit({ attackRange = 150, cands = onRax })), "melee", "melee keeps the back-off")
	T.eq(select(2, R.LoneWaveHit({ attackRange = 600, laneHero = true, cands = onRax })), "lane-hero")
	T.eq(select(2, R.LoneWaveHit({ attackRange = 600, cands = {} })), "no-creep")
	-- The nearest one's hit spot is 100 outside a free creep's reach, the next one's 400: the next one.
	local mixed = {
		{ hitsBuilding = true, botDist = 900, clearance = 100 },
		{ hitsBuilding = true, botDist = 1100, clearance = 400 },
	}
	T.eq(R.LoneWaveHit({ attackRange = 600, cands = mixed }), 2, "keeps 150 outside the free creeps' reach")
	mixed[2].clearance = 149
	T.eq(select(2, R.LoneWaveHit({ attackRange = 600, cands = mixed })), "too-close")
end)

T.test("high ground: hg-fight and hg-back do not flip inside the hold (#294, game 095 t=4043)", function()
	local R = rules()
	T.eq(R.HoldHighGroundStep("hg-back", "hg-fight", 0.5), "hg-fight", "keeps the fight a second in")
	T.eq(R.HoldHighGroundStep("hg-fight", "hg-back", 1), "hg-back", "keeps the step back")
	T.eq(R.HoldHighGroundStep("hg-back", "hg-fight", R.HG_STEP_HOLD + 0.1), "hg-back", "switches after the hold")
	T.eq(R.HoldHighGroundStep("ancient-heroes", "hg-fight", 0.5), "ancient-heroes", "other steps go through")
	T.eq(R.HoldHighGroundStep("hg-back", nil, 0), "hg-back", "no earlier step")
end)

T.test("high ground: re-entering hg-fight after another step restarts the hold (#294, game 100 t=2539)", function()
	local R = rules()
	-- Huskar: hg-fight 437s earlier, then group-up, now hg-fight again: a new entry.
	T.eq(R.HighGroundPairEntered("hg-fight", "hg-fight", "hg-fight", "group-up", 0.2), true, "after group-up")
	T.eq(R.HighGroundPairEntered("hg-fight", "hg-fight", "hg-fight", "hg-wave", 0.2), true, "after hg-wave")
	T.eq(R.HighGroundPairEntered("hg-fight", "hg-fight", "hg-fight", "hg-fight", 0.2), false, "still on it")
	T.eq(
		R.HighGroundPairEntered("hg-fight", "hg-fight", "hg-fight", "hg-fight", R.HG_STEP_GAP + 1),
		true,
		"after a gap"
	)
	T.eq(R.HighGroundPairEntered("hg-fight", "hg-fight", "hg-fight", nil, nil), true, "no step before")
	T.eq(R.HighGroundPairEntered("hg-back", "hg-back", "hg-fight", "hg-fight", 0.2), true, "a switch")
	-- A back read kept as hg-fight by the hold is not a new entry, or a wave between would hold the fight forever.
	T.eq(R.HighGroundPairEntered("hg-fight", "hg-back", "hg-fight", "hg-wave", 0.2), false, "held, not entered")
	T.eq(R.HighGroundPairEntered("hg-wave", "hg-wave", "hg-fight", "hg-fight", 0.2), false, "other steps never")
end)

T.test("group-up: an assigned bot groups up only for a siege on its own rim (#294, game 099)", function()
	local R = rules()
	-- Keeper of the Light, assigned mid, siege on top: neither lane read takes the group-up.
	T.eq(R.TakeGroupUp(1, 1, 2), false, "top read, assigned mid")
	T.eq(R.TakeGroupUp(2, 1, 2), false, "mid read is not the siege lane")
	T.eq(R.TakeGroupUp(1, 1, 1), true, "assigned to the siege lane")
	T.eq(R.TakeGroupUp(1, 1, nil), true, "no assignment: the siege lane")
	T.eq(R.TakeGroupUp(3, 1, nil), false, "no assignment: another lane")
end)

T.test("group-up: a siege at the tier-4 towers is the assigned lane's (#294, game 101 35:08)", function()
	local R = rules()
	-- Keeper of the Light, assigned mid; the team's most threatened lane read top. The siege at a T4 (no lane) is
	-- mid's for him, so his mid read takes the group-up and the top read does not.
	local siegeLane = R.SiegeLane(nil, 2, 1)
	T.eq(siegeLane, 2, "the assigned lane")
	T.eq(R.TakeGroupUp(2, siegeLane, 2), true, "mid read takes it")
	T.eq(R.TakeGroupUp(1, siegeLane, 2), false, "top read does not")
	-- A T3 or barracks siege keeps its own lane; no assignment: the team's lane.
	T.eq(R.SiegeLane(3, 2, 1), 3, "a building's lane")
	T.eq(R.SiegeLane(nil, nil, 1), 1, "no assignment")
end)

T.test("group-up route: no walk past the siege heroes (#294, game 099 35:46)", function()
	local R = rules()
	-- Keeper of the Light at the camp west of the top lane (camp-switch to=-3911,4829), five Radiant heroes at the Dire
	-- top T3, the group-up point by the Dire Ancient.
	local from = { x = -3911, y = 4829 }
	local point = { x = 6200, y = 5500 }
	local siege = {
		{ x = 3552, y = 5776 },
		{ x = 3300, y = 5600 },
		{ x = 3700, y = 5900 },
		{ x = 3400, y = 5400 },
		{ x = 3600, y = 5650 },
	}
	local topRim = { x = 3800, y = 5680 }
	local midRim = { x = 4450, y = 3935 }
	local via, index, blockedBy = R.GroupUpRoute(from, point, siege, { topRim, midRim }, false)
	T.eq(via, "base", "through another rim")
	T.eq(index, 2, "the mid rim")
	T.eq(blockedBy, 5, "all five on the straight walk")
	-- No clear rim: a TP to the fountain when one is ready, else a rim past fewer of them, else stay out.
	T.eq((R.GroupUpRoute(from, point, siege, { topRim }, true)), "tp-fountain")
	T.eq((R.GroupUpRoute(from, point, siege, { topRim }, false)), "hold", "the top rim passes all five")
	local nearMid = { siege[1], siege[2], siege[3], siege[4], siege[5], { x = 4450, y = 3700 } }
	local via2, index2 = R.GroupUpRoute(from, point, nearMid, { topRim, midRim }, false)
	T.eq(via2, "blocked")
	T.eq(index2, 2, "the mid rim passes one hero, the straight walk five")
	-- Nothing on the way: direct.
	T.eq((R.GroupUpRoute(from, point, {}, { topRim, midRim }, true)), "direct")
	-- A hero at the point itself does not block (every route ends there).
	T.eq((R.GroupUpRoute(from, point, { { x = 6300, y = 5500 } }, { midRim }, true)), "direct")
end)

T.test("segment distance", function()
	local R = rules()
	T.near(R.SegmentDistance({ x = 0, y = 0 }, { x = 10, y = 0 }, { x = 5, y = 3 }), 3, 1e-6)
	T.near(R.SegmentDistance({ x = 0, y = 0 }, { x = 10, y = 0 }, { x = 13, y = 4 }), 5, 1e-6)
	T.near(R.SegmentDistance({ x = 2, y = 2 }, { x = 2, y = 2 }, { x = 5, y = 6 }), 5, 1e-6)
end)

T.test("lone wave: a lone support leaves a big wave to the next building (#294, game 099 32:30)", function()
	local R = rules()
	-- Dark Willow, alone at the bottom T3 with 9 creeps.
	T.eq(R.LoneWaveBackOff(9, 1, true, 0.96), true, "lone support, 9 creeps")
	T.eq(R.LoneWaveBackOff(9, 2, true, 0.96), false, "a second hero there")
	T.eq(R.LoneWaveBackOff(5, 1, true, 0.96), false, "one hero's wave")
	T.eq(R.LoneWaveBackOff(9, 1, false, 0.9), false, "a healthy core stays")
	T.eq(R.LoneWaveBackOff(9, 1, false, 0.4), true, "a hurt core steps back")
end)

T.test("group defend TP: four held bots no longer wait for each other (#303, live game 122 14:51)", function()
	local R = rules()
	-- Dire bottom T2 at 6400,384, four bots ~7400 away, each held with allies=0. Player IDs 11..14 (not 1..5).
	local spot = { x = 6400, y = 384 }
	local notes = {}
	local function think(id, now, there, teleporting)
		notes[id] = { x = spot.x, y = spot.y, at = now }
		return R.DefendTpGroup(notes, id, spot, now, there or {}, teleporting or {})
	end
	-- Frame 1, in think order: the first two see too few others, the third sees two.
	T.eq((think(11, 891.0)), false, "first alone")
	T.eq((think(12, 891.0)), false, "second sees one")
	local release, why, others, noted = think(13, 891.0)
	T.eq(release, true, "third sees two noted")
	T.eq(why, "group")
	T.eq(others, 2)
	T.eq(noted, 2)
	T.eq((think(14, 891.0)), true, "fourth")
	-- Frame 2 (0.3s on): the first two release too.
	T.eq((think(11, 891.3)), true, "first on the next think")
	T.eq((think(12, 891.3)), true, "second on the next think")
	-- 11 is now teleporting and still has its note: one player, counted once.
	local _, _, others2 = R.DefendTpGroup(notes, 12, spot, 891.6, {}, { 11 })
	T.eq(others2, 3, "11, 13 and 14 once each")
	-- Its note is gone after the window, the TP still counts: the others stay released.
	notes[11] = nil
	notes[13] = { x = spot.x, y = spot.y, at = 892.0 }
	T.eq((R.DefendTpGroup(notes, 12, spot, 892.1, {}, { 11 })), true, "stays released once 11 moved to teleporting")
end)

T.test("group defend TP: game 037's no lone TP into 3+ still holds", function()
	local R = rules()
	local spot = { x = -1234, y = -1232 }
	-- Dark Willow alone against 5 at mid (game 122 t=881): held.
	local release, why, others = R.DefendTpGroup({ [11] = { x = spot.x, y = spot.y, at = 881 } }, 11, spot, 881, {}, {})
	T.eq(release, false, "alone")
	T.eq(why, nil)
	T.eq(others, 0)
	-- One other: still held (3 go in together).
	local two = { [11] = { x = spot.x, y = spot.y, at = 881 }, [12] = { x = spot.x, y = spot.y, at = 881 } }
	T.eq((R.DefendTpGroup(two, 11, spot, 881, {}, {})), false, "two")
	-- Lone Druid and his Spirit Bear share a player ID: one player, not two.
	T.eq((R.DefendTpGroup(two, 11, spot, 881, { 12 }, { 12 })), false, "the bear and Lone Druid count once")
	-- An old note (over 1.5s) or a note for another tower does not count.
	local stale = {
		[12] = { x = spot.x, y = spot.y, at = 879 },
		[13] = { x = spot.x + 3000, y = spot.y, at = 881 },
	}
	T.eq((R.DefendTpGroup(stale, 11, spot, 881, {}, { 14 })), false, "stale and far notes")
	-- The game 037 rule itself: two allies there or teleporting there, no notes needed.
	local r1, w1 = R.DefendTpGroup({}, 11, spot, 881, { 12 }, { 13 })
	T.eq(r1, true)
	T.eq(w1, "there")
	-- A note within the radius counts.
	local near = { [12] = { x = spot.x + 600, y = spot.y + 600, at = 880 } }
	local r2, w2 = R.DefendTpGroup(near, 11, spot, 881, { 13 }, {})
	T.eq(r2, true, "one there plus one noted nearby")
	T.eq(w2, "group")
end)
