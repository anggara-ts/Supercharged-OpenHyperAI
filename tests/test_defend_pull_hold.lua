-- #294, maintainer decisions of 2026-12-24 (PR #548 item 3 and its follow-up, built on #346's branch): a heroes-pull
-- move is held about 5 s unless the heroes leave the old rim, and in a hero pull PoolGroupRims takes no bot off the
-- pull's rim. Game 242 (build on test/next), Radiant rims: top -6510,-3644, mid -4822,-4316. The lines:
--   t=2764 `base-assign lane=top ... heroes=1 ... assigned=primal_beast,puck,techies,wisp why=heroes heroesSeen=2`,
--          `techies|wisp base-assign-move from=mid to=top why=heroes-pull`
--   t=2768 `lane=top ... heroes=2 assigned=puck,techies`, `lane=mid ... heroes=3 assigned=primal_beast,wisp heroesSeen=4
--          pool=primal_beast,wisp heroEta=3`, `primal_beast|wisp base-assign-move from=top to=mid why=heroes-pull`
--   t=2769 `lane=top ... assigned=primal_beast,puck,techies,wisp`, both back `from=mid to=top`; Primal Beast
--          `group-up-skip why=hit-alone hp=0.43 hitBy=2 allies=0`
--   t=2770 `lane=mid ... assigned=techies,wisp pool=techies,wisp heroEta=1`, both `from=top to=mid` (Primal Beast out)
--   t=2776 `lane=top ... heroes=3 assigned=puck,techies,wisp pool=puck,techies,wisp`, t=2781 `base-rim-switch from=top
--          to=mid why=more-heroes`, everyone `from=top to=mid`.
-- Io's (wisp) moves: 2764 top, 2768 mid, 2769 top, 2770 mid, 2776 top, 2781 mid. Distances are approximate.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules"),
		require(GetScriptDirectory() .. "/lib/systems/defend_pull_hold_rules")
end

-- The two rims at a second of the window (heroes at the rim, heroes on the way and the nearest one's ETA).
local function windowRims(now)
	local top, mid = { 1, 2, 1 }, { 1, 2, 3 }
	if now >= 2781 then
		top, mid = { 2, 2, 1 }, { 4, 4, 3 }
	elseif now >= 2776 then
		top, mid = { 3, 3, 1 }, { 3, 5, 0 }
	elseif now >= 2768 then
		top, mid = { 2, 2, 1 }, { 3, 4, 3 }
	end
	local function rim(lane, row)
		return {
			lane = lane,
			why = "heroes",
			need = 5,
			alive = true,
			heroes = row[1],
			heroesOnWay = row[2],
			heroEta = row[3],
			enemyNear = 4,
			enemyAtRim = 3,
		}
	end
	return {
		rim("top", top),
		rim("mid", mid),
		{ lane = "base", why = nil, need = 0, alive = false, heroes = 0, heroesOnWay = 0 },
	}
end

-- Each bot's rim at t=2763, as the lines before show it (Io on mid since the pull went there at t=2712).
local function since2763()
	return {
		wisp = { lane = "mid", at = 2763, on = true, pull = true },
		techies = { lane = "mid", at = 2763, on = true, pull = true, pullAt = 2759 },
		puck = { lane = "top", at = 2763, on = true, pull = true, pullAt = 2759 },
		primal_beast = { lane = "top", at = 2763, on = true, pull = true },
	}
end

T.test("pull hold: why a heroes-pull move goes through (#294, maintainer decision 2026-12-24)", function()
	local _, P = rules()
	local rims = windowRims(2768)
	local top, mid = rims[1], rims[2]
	local entry = { lane = "top", on = true, pull = true, pullAt = 2764 }
	local wisp = { hp = 0.8 }
	T.eq(P.PULL_HOLD, 5, 'the decided "about 5 s"')
	T.eq(P.PullHoldWhy(entry, top, mid, 2768, wisp), nil, "t=2768: 4 s after Io's move, two heroes at top: held")
	T.eq(P.PullHoldWhy({ lane = "top", on = true, pull = true }, top, mid, 2768, wisp), "first", "the move into a pull")
	T.eq(P.PullHoldWhy(entry, top, mid, 2769, wisp), "expired", "5 s after the move")
	T.eq(P.PullHoldWhy(entry, top, mid, 2763, wisp), "expired", "the clock went back")
	T.eq(P.PullHoldWhy({ lane = "top", on = false, pullAt = 2764 }, top, mid, 2768, wisp), "off")
	T.eq(P.PullHoldWhy(entry, nil, mid, 2768, wisp), "gone")
	-- Maintainer 2026-12-24: a move to the base rim (by our Ancient) is never held.
	T.eq(P.PullHoldWhy(entry, top, { lane = "base", why = "heroes", heroes = 2 }, 2768, wisp), "base", "to the Ancient")
	T.eq(P.PullHoldWhy(entry, top, { lane = "base", why = "heroes", heroes = 2 }, 2769, wisp), "expired", "after 5 s")
	local empty = { lane = "top", why = "wave", heroes = 0, heroesOnWay = 0 }
	T.eq(P.PullHoldWhy(entry, empty, mid, 2768, wisp), "heroes-left")
	T.eq(P.PullHoldWhy(entry, top, mid, 2768, { hp = 0.8, retreat = true }), "retreat")
	T.eq(P.PullHoldWhy(entry, top, mid, 2768, { hp = 0.43 }), "low-hp", "Primal Beast at t=2769")
	T.eq(P.PullHoldWhy(entry, top, mid, 2768, { hp = 0.6 }), nil, "60% is not low")
	T.eq(P.PullHoldWhy(entry, top, mid, 2768), nil, "no bot fields")
	-- The caller's heroes test (PlanRims passes HeroesArriving: heroes reaching the rim within MOVE_HERO_ETA count).
	local coming = { lane = "top", why = "wave", heroes = 0, heroesOnWay = 1, heroEta = 9 }
	local function soon(rim)
		return (rim.heroes or 0) > 0 or (rim.heroEta or math.huge) < 6
	end
	T.eq(P.PullHoldWhy(entry, coming, mid, 2768, wisp, soon), "heroes-left", "one hero 9 s out")
	coming.heroEta = 3
	T.eq(P.PullHoldWhy(entry, coming, mid, 2768, wisp, soon), nil, "one hero 3 s out")
end)

T.test("pull hold: game 242 t=2764-2781 with the pool's picks as logged, Io moves 4 times, not 6", function()
	local R, P = rules()
	-- Each bot's rim after PoolGroupRims, second by second, as the base-assign lines show it.
	local wanted = {
		[2764] = { primal_beast = "top", puck = "top", techies = "top", wisp = "top" },
		[2768] = { primal_beast = "mid", puck = "top", techies = "top", wisp = "mid" },
		[2769] = { primal_beast = "top", puck = "top", techies = "top", wisp = "top" },
		[2770] = { puck = "top", techies = "mid", wisp = "mid" },
		[2776] = { puck = "top", techies = "top", wisp = "top" },
		[2781] = { puck = "mid", techies = "mid", wisp = "mid" },
	}
	local hp = { primal_beast = 0.9, puck = 0.9, techies = 0.8, wisp = 0.8 }
	local since, row = since2763(), nil
	local moved, holds, ends = {}, {}, {}
	for now = 2764, 2781 do
		row = wanted[now] or row
		if now == 2769 then
			hp.primal_beast = 0.43
		end
		local assign, count, bots = {}, {}, {}
		for id, lane in pairs(row) do
			assign[id] = lane
			count[lane] = (count[lane] or 0) + 1
			bots[#bots + 1] = { id = id, hp = hp[id] }
		end
		local h, e = P.PullHold(windowRims(now), assign, count, since, bots, now, { pull = true })
		for _, x in ipairs(h) do
			holds[#holds + 1] = { now = now, id = x.id, from = x.from, to = x.to, left = x.left }
		end
		for _, x in ipairs(e) do
			ends[#ends + 1] = { now = now, id = x.id, why = x.why, age = x.age }
		end
		for _, m in ipairs(R.RimMoves(since, assign, now, { pull = true })) do
			moved[m.id] = moved[m.id] or {}
			moved[m.id][#moved[m.id] + 1] = now
			T.eq(m.why, "heroes-pull")
		end
	end
	T.eq(table.concat(moved.wisp, ","), "2764,2770,2776,2781", "Io: the 2768 move is held, so 2769's is not needed")
	T.eq(#holds, 1)
	T.eq(holds[1].id, "wisp")
	T.eq(holds[1].now, 2768)
	T.eq(holds[1].from, "top", "pull-hold lane=top to=mid left=1")
	T.eq(holds[1].left, 1)
	-- The ends: Io's hold runs out at 2769 (back on top, 5 s after its move); Primal Beast's move back to top at 2769 is
	-- let through at 0.43 HP (it would also be alone on mid).
	T.eq(#ends, 2)
	T.eq(ends[1].id, "primal_beast")
	T.eq(ends[1].why, "low-hp")
	T.eq(ends[1].age, 1)
	T.eq(ends[2].id, "wisp")
	T.eq(ends[2].why, "expired")
	T.eq(ends[2].now, 2769)
	T.eq(table.concat(moved.primal_beast, ","), "2768,2769")
	T.eq(table.concat(moved.techies, ","), "2764,2770,2776,2781", "5-6 s apart: never held")
	T.eq(since.wisp.pullAt, 2781, "every heroes-pull move records its time")
end)

T.test("pull hold: a bot is not held alone, nor held when the heroes left its rim", function()
	local _, P = rules()
	local rims = windowRims(2769)
	-- t=2769 with Primal Beast at full HP: the hold would keep it alone on mid with three heroes there.
	local since = { primal_beast = { lane = "mid", at = 2768, on = true, pull = true, pullAt = 2768 } }
	local assign = { primal_beast = "top", puck = "top" }
	local count = { top = 2, mid = 0 }
	local holds, ends = P.PullHold(
		rims,
		assign,
		count,
		since,
		{ { id = "primal_beast", hp = 1 } },
		2769,
		{ pull = true }
	)
	T.eq(#holds, 0)
	T.eq(ends[1].why, "alone")
	T.eq(assign.primal_beast, "top")
	-- Two bots that moved to mid together are held together.
	since.wisp = { lane = "mid", at = 2768, on = true, pull = true, pullAt = 2768 }
	assign, count = { primal_beast = "top", puck = "top", wisp = "top" }, { top = 3, mid = 0 }
	local pooled = { top = { "primal_beast", "puck", "wisp" } }
	holds, ends = P.PullHold(rims, assign, count, since, {}, 2769, { pull = true, pooled = pooled })
	T.eq(#holds, 2)
	T.eq(#ends, 0)
	T.eq(assign.primal_beast, "mid")
	T.eq(assign.wisp, "mid")
	T.eq(count.mid, 2)
	T.eq(count.top, 1)
	T.eq(table.concat(pooled.top, ","), "puck", "the held bots leave the group they were pooled into")
	T.eq(since.wisp.pullHeld, true)
	-- Next second the heroes have left mid: both go, each with a pull-hold-end.
	rims[2].heroes, rims[2].heroesOnWay = 0, 0
	assign, count = { primal_beast = "top", puck = "top", wisp = "top" }, { top = 3, mid = 0 }
	holds, ends = P.PullHold(rims, assign, count, since, {}, 2770, { pull = true })
	T.eq(#holds, 0)
	T.eq(#ends, 2)
	T.eq(ends[1].why, "heroes-left")
	T.eq(ends[2].why, "heroes-left")
	T.eq(since.wisp.pullHeld, nil)
	-- A hold that is on when the pull ends: one pull-over end.
	since.wisp.pullHeld = true
	holds, ends = P.PullHold(rims, {}, {}, since, {}, 2771, { pull = false })
	T.eq(#holds, 0)
	T.eq(ends[1].why, "pull-over")
	T.eq(since.wisp.pullHeld, nil)
end)

T.test(
	"pool in a pull: the pull's rim keeps its bots (game 242 t=2764-2770, maintainer decision 2026-12-24)",
	function()
		local R = rules()
		-- Distances to the top and mid rims (approximate): Primal Beast and Io had walked toward mid.
		local dist = {
			primal_beast = { top = 1575, mid = 800, base = 1300 },
			wisp = { top = 1500, mid = 1200, base = 1100 },
			techies = { top = 900, mid = 2000, base = 1300 },
			puck = { top = 600, mid = 2600, base = 1500 },
		}
		local function team(now)
			local list = {}
			for _, id in ipairs({ "primal_beast", "puck", "techies", "wisp" }) do
				-- Primal Beast is out of the defence from t=2770 (under 30% HP, no line names it there).
				if id ~= "primal_beast" or now < 2770 then
					list[#list + 1] = { id = id, dist = dist[id], hp = 0.8 }
				end
			end
			return list
		end
		-- Before: the pool took Primal Beast and Io off the pulled top rim at t=2768 (`pool=primal_beast,wisp`).
		local assign = { primal_beast = "top", puck = "top", techies = "top", wisp = "top" }
		local count = { top = 4, mid = 0, base = 0 }
		local pooled = R.PoolGroupRims(windowRims(2768), assign, count, team(2768))
		T.eq(table.concat(pooled.mid, ","), "primal_beast,wisp", "the fixture takes the pair the game took")
		-- Mid's group 7 s out, not 3: under 6 s its four count (PullHeroes, game 251) and the pull goes to mid (below).
		local function poolRims(now)
			local list = windowRims(now)
			list[2].heroEta = 7
			return list
		end
		-- Now: the same chain through PlanRims, the pull held on top (PickHeroRim: mid's 3 against top's 2 is no switch).
		local since, held = since2763(), { lane = "top", at = 2763, heroes = 1 }
		local moves, skips = {}, {}
		for now = 2764, 2770 do
			local plan = R.PlanRims(poolRims(now), team(now), { since = since, heldHero = held, now = now })
			held = plan.held
			T.eq(held.lane, "top", "the pull stays on top")
			for _, m in ipairs(plan.moves) do
				moves[#moves + 1] = now .. ":" .. m.id .. ":" .. m.to
			end
			for _, x in ipairs(plan.poolSkips) do
				skips[#skips + 1] = now .. ":" .. x.id .. ":" .. x.from .. ">" .. x.to
			end
			T.eq(plan.assign.wisp, "top", "Io stays on the pulled rim")
			T.eq(#plan.pullHolds, 0, "nothing left for the hold")
		end
		T.eq(table.concat(moves, ","), "2764:techies:top,2764:wisp:top", "the move into the pull only (before: 8 more)")
		T.eq(skips[1], "2768:primal_beast:top>mid", "[SHy-DEFEND] pool-skip why=pull lane=mid")
		T.eq(skips[2], "2768:wisp:top>mid")
		T.eq(skips[#skips - 1], "2770:wisp:top>mid", "t=2770: Io and Techies, as the game's pool")
		T.eq(skips[#skips], "2770:techies:top>mid")
		-- Outside a pull the pool still takes from a creep rim.
		local rims = windowRims(2768)
		rims[1].why, rims[1].heroes, rims[1].heroesOnWay = "wave", 0, 0
		assign, count = { primal_beast = "top", wisp = "top" }, { top = 2, mid = 0, base = 0 }
		local pair = { team(2768)[1], team(2768)[4] }
		T.eq(pair[1].id .. "," .. pair[2].id, "primal_beast,wisp")
		local skipped
		pooled, skipped = R.PoolGroupRims(rims, assign, count, pair)
		T.eq(table.concat(pooled.mid, ","), "primal_beast,wisp")
		T.eq(#skipped, 0)
	end
)

-- The same window as logged: the pull followed top's 2 heroes until t=2781 while a group of 4 to 5 reached mid.
T.test("pull by groups: game 242 t=2764-2781, the pull goes to mid at t=2768 and stays there", function()
	local R = rules()
	local held, lanes = { lane = "top", at = 2763, heroes = 1 }, {}
	for now = 2764, 2781 do
		local rim, _, at = R.PickHeroRim(windowRims(now), held, now)
		held = { lane = rim.lane, at = at, heroes = rim.atRim or rim.heroes, count = rim.heroes, over = rim.over }
		if lanes[#lanes] ~= rim.lane then
			lanes[#lanes + 1] = rim.lane
		end
	end
	T.eq(table.concat(lanes, ","), "top,mid", "one switch")
end)

-- Game 251, Radiant. t=2830 all five go to mid (`gather=on heroes=4`). t=2832 `lane=top ... heroes=1 why=heroes
-- heroesSeen=1 heroEta=5`, `lane=mid wave=6 atRim=0 ours=2 heroes=0 why=pushed heroesSeen=4 heroEta=2`: all five
-- `base-assign-move from=mid to=top why=heroes-pull`, and back at t=2838.
local function rims2832()
	return {
		{ lane = "top", why = "heroes", need = 5, alive = true, heroes = 1, heroesOnWay = 1, heroEta = 5 },
		{
			lane = "mid",
			why = "pushed",
			need = 5,
			alive = true,
			heroes = 0,
			heroesOnWay = 4,
			heroEta = 2,
			enemyNear = 6,
		},
		{ lane = "base", why = nil, need = 0, alive = false, heroes = 0, heroesOnWay = 0 },
	}
end

T.test("pull by groups: four heroes 2 s from mid count against the one at top (game 251 t=2832)", function()
	local R = rules()
	local function pick(change, held, now)
		local rims = rims2832()
		if change ~= nil then
			change(rims[1], rims[2], rims[3])
		end
		return R.PickHeroRim(rims, held, now or 2832)
	end
	local rim, why, at = pick()
	T.eq(rim.lane, "mid")
	T.eq(rim.heroes, 4, "with the group")
	T.eq(rim.atRim, 0, "nobody at the rim yet")
	T.eq(rim.over, "top", "[SHy-DEFEND] base-pull-group over=top")
	T.eq(why, "heroes")
	T.eq(at, 2832)
	T.eq(
		pick(function(_, mid)
			mid.heroEta = 6
		end).lane,
		"top",
		"6 s out or more: as before"
	)
	T.eq(
		pick(function(_, mid)
			mid.heroesOnWay = 2
		end).lane,
		"top",
		"two are no group"
	)
	T.eq(
		pick(function(top)
			top.heroes, top.heroesOnWay = 4, 4
		end).lane,
		"top",
		"as many at top already"
	)
	-- The heroes at the Ancient come first, and a group alone starts no pull.
	T.eq(
		pick(function(top, _, base)
			top.why, top.heroes = nil, 0
			base.why, base.heroes = "heroes", 1
		end).lane,
		"base"
	)
	T.eq(
		pick(function(top)
			top.why, top.heroes = nil, 0
		end),
		nil,
		"no heroes at a rim: the gather sends them"
	)
	-- During the hold (t=2827: `lane=top heroes=0`, `lane=mid heroes=1 heroesSeen=4 heroEta=4`).
	local top1 = { lane = "top", at = 2825, heroes = 1, count = 1 }
	rim, why = pick(function(top, mid)
		top.why, top.heroes, top.heroesOnWay, top.heroEta = nil, 0, 0, nil
		mid.why, mid.heroes, mid.heroEta = "heroes", 1, 4
	end, top1, 2827)
	T.eq(rim.lane, "mid", "four against the one that stood at top")
	T.eq(why, "more-heroes")
	rim, why = pick(function(top, mid)
		top.why, top.heroes, top.heroesOnWay, top.heroEta = nil, 0, 0, nil
		mid.heroesOnWay = 3
	end, { lane = "top", at = 2825, heroes = 2, count = 2 }, 2827)
	T.eq(rim.lane, "top", "one more is not enough inside the hold")
	T.eq(why, "hold")
	-- Taken for its group, mid is kept while the group walks, whoever shows up at top.
	rim, why, at = pick(nil, { lane = "mid", at = 2830, heroes = 0, count = 4, over = "top" }, 2833)
	T.eq(rim.lane, "mid")
	T.eq(why, "heroes")
	T.eq(at, 2833)
	rim, why = pick(function(top, mid)
		top.heroes, top.heroesOnWay = 2, 2
		mid.heroesOnWay, mid.heroEta = 0, nil
	end, { lane = "mid", at = 2832, heroes = 0, count = 4, over = "top" }, 2833)
	T.eq(rim.lane, "mid", "the group out of sight for a second: held")
	T.eq(why, "hold")
	T.eq(rim.over, "top")
	-- Two at the Ancient end that hold: nobody has reached mid.
	rim, why = pick(function(top, mid, base)
		top.why, top.heroes = nil, 0
		mid.heroesOnWay, mid.heroEta = 0, nil
		base.why, base.heroes = "heroes", 2
	end, { lane = "mid", at = 2832, heroes = 0, count = 4, over = "top" }, 2833)
	T.eq(rim.lane, "base")
	T.eq(why, "more-heroes")
end)

T.test("pull by groups through PlanRims: the five bots on mid stay there (game 251 t=2832)", function()
	local R = rules()
	local team, since = {}, {}
	for i, id in ipairs({ "bloodseeker", "phantom_lancer", "primal_beast", "techies", "wisp" }) do
		team[i] = { id = id, dist = { top = 1700 + 50 * i, mid = 600 + 50 * i, base = 1300 }, hp = 0.9 }
		since[id] = { lane = "mid", at = 2830, on = true, pull = false, movedAt = 2830, start = "pull" }
	end
	local plan = R.PlanRims(rims2832(), team, { since = since, now = 2832 })
	T.eq(#plan.moves, 0, "nobody moves (before: all five to top)")
	T.eq(plan.held.lane, "mid")
	T.eq(plan.held.over, "top")
	T.eq(plan.held.count, 4)
	T.eq(plan.held.heroes, 0)
	for _, b in ipairs(team) do
		T.eq(plan.assign[b.id], "mid", b.id)
	end
end)

T.test("pull hold through PlanRims: a team switch under 5 s after the bots' move waits (#295's more-heroes)", function()
	local R = rules()
	-- With the pool fix the only heroes-pull moves left in a pull are the team's own rim switches. Two bots moved to the
	-- top rim at t=100; at t=102 mid has two more heroes than top, so PickHeroRim switches the pull to mid now (#295).
	local function rimsAt()
		return {
			{ lane = "top", why = "heroes", need = 5, alive = true, heroes = 1, heroesOnWay = 1, heroEta = 0 },
			{ lane = "mid", why = "heroes", need = 5, alive = true, heroes = 3, heroesOnWay = 3, heroEta = 0 },
			{ lane = "base", why = nil, need = 0, alive = false, heroes = 0, heroesOnWay = 0 },
		}
	end
	local team = {
		{ id = "a", dist = { top = 500, mid = 2000, base = 1500 }, hp = 0.9 },
		{ id = "b", dist = { top = 600, mid = 2100, base = 1500 }, hp = 0.9 },
	}
	local since = {
		a = { lane = "top", at = 100, on = true, pull = true, pullAt = 100 },
		b = { lane = "top", at = 100, on = true, pull = true, pullAt = 100 },
	}
	local held = { lane = "top", at = 100, heroes = 1 }
	local plan = R.PlanRims(rimsAt(), team, { since = since, heldHero = held, now = 102 })
	T.eq(plan.held.lane, "mid", "the pull switches to mid")
	T.eq(plan.switchWhy, "more-heroes")
	T.eq(#plan.pullHolds, 2, "[SHy-DEFEND] pull-hold why=heroes lane=top to=mid left=3")
	T.eq(plan.pullHolds[1].left, 3)
	T.eq(plan.assign.a, "top", "held together on top (the heroes are still there)")
	T.eq(plan.assign.b, "top")
	T.eq(#plan.moves, 0)
	held = plan.held
	for now = 103, 104 do
		plan = R.PlanRims(rimsAt(), team, { since = since, heldHero = held, now = now })
		held = plan.held
		T.eq(#plan.pullHolds, 2)
		T.eq(#plan.moves, 0)
	end
	plan = R.PlanRims(rimsAt(), team, { since = since, heldHero = held, now = 105 })
	T.eq(#plan.pullHolds, 0, "5 s after the move")
	T.eq(#plan.pullEnds, 2)
	T.eq(plan.pullEnds[1].why, "expired", "pull-hold-end why=expired")
	T.eq(#plan.moves, 2, "both go to mid together")
	T.eq(plan.moves[1].to, "mid")
	T.eq(plan.moves[1].why, "heroes-pull")
	T.eq(since.a.pullAt, 105)
end)
