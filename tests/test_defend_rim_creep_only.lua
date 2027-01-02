-- #294, live game on 38657b6 (50:00-52:10). Maintainer decision (2026-12-13): "around min 50+ dire team seems to be
-- disoriented between pushing bottom and defending top, instead of assigning a defender that could hold the push and
-- the rest keep pushing until radiant defender appear". The Dire lines:
--   t=3049 `strength-push why=late-even lane=3 target=goodguys_tower3_bot`, all five joined;
--   t=3080-3084 `base-assign lane=top ... heroes=0 next=8-12 need=2-3 assigned=bex,huskar,templar_assassin why=early`;
--   t=3097 `strength-end why=no-hg-go ... targetHp=1.00`: the T3 was never hit;
--   t=3103 `lane=mid ... heroesSeen=5 heroEta=29 gather=on`, t=3109 `why=none heroesSeen=5` (gather off),
--   t=3114 Templar Assassin and Bex `base-assign-move from=mid to=top why=need`, t=3123-3124 back `to=mid why=gather`,
--   t=3134 Templar Assassin `from=mid to=top why=split`.
-- Distances are approximate (rims: top 3785,5685, mid 4450,3935, bot 6241,3263).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bex" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

T.test("creep-only rim: which rims, and the need", function()
	local R = rules()
	T.eq(R.CreepOnlyRim({ lane = "top", why = "early", heroesOnWay = 0 }), true)
	T.eq(R.CreepOnlyRim({ lane = "top", why = "pushed" }), true, "no sighting fields")
	T.eq(R.CreepOnlyRim({ lane = "top", why = "wave", heroes = 1 }), false, "a hero at the rim")
	T.eq(R.CreepOnlyRim({ lane = "top", why = "heroes", heroes = 1 }), false)
	T.eq(R.CreepOnlyRim({ lane = "base", why = "wave" }), false, "the base rim is the last stand")
	T.eq(R.CreepOnlyRim({ lane = "top", why = nil }), false, "not threatened")
	T.eq(R.CreepOnlyRim({ lane = "top", why = "early", heroesOnWay = 2, heroEta = 15 }), true, "two heroes far out")
	T.eq(R.CreepOnlyRim({ lane = "top", why = "early", heroesOnWay = 2, heroEta = 8 }), false, "two heroes near")
	T.eq(R.CreepOnlyRim({ lane = "mid", why = "early", heroesOnWay = 5, heroEta = 29 }), false, "the gather's rim")
	T.eq(R.CreepOnlyNeed({ need = 3 }), 1, "t=3081: need=3 -> 1")
	-- Maintainer decision (2026-12-23): one more defender per three big creeps, at most 3.
	T.eq(R.CreepOnlyNeed({ need = 3, siege = true, big = 1 }), 1, "one siege creep: 1 (was 2)")
	T.eq(R.CreepOnlyNeed({ need = 3, big = 2 }), 1)
	T.eq(R.CreepOnlyNeed({ need = 3, big = 3 }), 2, "three big creeps: 2")
	T.eq(R.CreepOnlyNeed({ need = 3, big = 5 }), 2)
	T.eq(R.CreepOnlyNeed({ need = 3, big = 6 }), 3, "six big creeps: 3")
	T.eq(R.CreepOnlyNeed({ need = 5, big = 12 }), 3, "at most 3")
	T.eq(R.CreepOnlyNeed({ need = 1, big = 5 }), 2, "RimNeed's 1 (five mega creeps, early) does not cap the big term")
	T.eq(R.CreepOnlyNeed({ need = 0, big = 6 }), 0, "a rim that needs nobody stays at 0")
	T.eq(R.CreepOnlyNeed({ need = 2 }), 1, "no big field: 1")
end)

T.test("big creep names (#294, npc_units.txt 2026-12-11): siege, super and mega; flagbearers are normal", function()
	local R = rules()
	for _, side in ipairs({ "goodguys", "badguys" }) do
		T.eq(R.IsBigCreepName("npc_dota_" .. side .. "_siege"), true)
		T.eq(R.IsBigCreepName("npc_dota_" .. side .. "_siege_upgraded"), true)
		T.eq(R.IsBigCreepName("npc_dota_" .. side .. "_siege_upgraded_mega"), true)
		for _, kind in ipairs({ "melee", "ranged" }) do
			T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_" .. kind), false, kind)
			T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_" .. kind .. "_upgraded"), true, "super " .. kind)
			T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_" .. kind .. "_upgraded_mega"), true, "mega " .. kind)
		end
		T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_flagbearer"), false)
		T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_flagbearer_upgraded"), false)
		T.eq(R.IsBigCreepName("npc_dota_creep_" .. side .. "_flagbearer_upgraded_mega"), false)
	end
	T.eq(R.IsBigCreepName("npc_dota_warlock_minor_imp"), false, "a summon")
	T.eq(R.IsBigCreepName(nil), false)
end)

-- The five Dire bots at the Radiant bottom T3 (t=3080), all in the strength push.
local function pushers()
	return {
		{ id = "bex", dist = { top = 9000, mid = 8000, bot = 6000, base = 8500 }, pusher = true },
		{ id = "templar_assassin", dist = { top = 9200, mid = 8100, bot = 6100, base = 8600 }, pusher = true },
		{ id = "huskar", dist = { top = 9400, mid = 8200, bot = 6200, base = 8700 }, pusher = true },
		{ id = "dazzle", dist = { top = 9600, mid = 8300, bot = 6300, base = 8800 }, pusher = true },
		{ id = "keeper_of_the_light", dist = { top = 9800, mid = 8400, bot = 6400, base = 8900 }, pusher = true },
	}
end
local function rims3080()
	return {
		{ lane = "top", why = "early", need = 3, alive = true, waveCreeps = 12, waveEta = 21, heroesOnWay = 0 },
		{ lane = "mid", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		{ lane = "bot", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
end

T.test("creep-only rim (t=3080): one defender leaves the push, the other four keep pushing", function()
	local R = rules()
	-- Before: RimNeed's three nearest (bex, huskar, templar_assassin in the game).
	local _, before = R.AssignRims(rims3080(), pushers(), {})
	T.eq(before.top, 3, "before: need=3, three left the push")
	-- Now: need=1, the nearest pusher goes.
	local rims, bots = rims3080(), pushers()
	local plan = R.PlanRims(rims, bots, { since = {}, now = 3080 })
	T.eq(rims[1].creepOnly, true, "creepOnly=on")
	T.eq(rims[1].need, 1, "need=1")
	T.eq(plan.count.top, 1)
	T.eq(plan.assign.bex, "top", "the nearest of the pushers")
	T.eq(plan.info.pusherKept, 4, "pusherKept=4")
	T.eq(bots[1].dist.top, 9000, "the pusher distances are put back")
	-- A bot not pushing goes first, even from further away.
	bots = pushers()
	bots[4].pusher = false
	plan = R.PlanRims(rims3080(), bots, { since = {}, now = 3080 })
	T.eq(plan.assign.dazzle, "top", "not pushing: picked first")
	T.eq(plan.count.top, 1)
	T.eq(plan.info.pusherKept, 4)
	-- One siege creep: still one (maintainer 2026-12-23: 1 + floor(big / 3)).
	local siege = rims3080()
	siege[1].siege, siege[1].big = true, 1
	plan = R.PlanRims(siege, pushers(), { since = {}, now = 3080 })
	T.eq(plan.count.top, 1, "one siege: need=1")
	T.eq(plan.info.pusherKept, 4)
	-- Three big creeps in the early wave: two leave the push, three keep pushing.
	local big = rims3080()
	big[1].big = 3
	plan = R.PlanRims(big, pushers(), { since = {}, now = 3080 })
	T.eq(big[1].need, 2, "big=3: need=2")
	T.eq(plan.count.top, 2)
	T.eq(plan.info.pusherKept, 3)
	-- A mega wave (12 creeps, all big): three, two keep pushing.
	local mega = rims3080()
	mega[1].big = 12
	plan = R.PlanRims(mega, pushers(), { since = {}, now = 3080 })
	T.eq(mega[1].need, 3, "big=12: need=3 (the cap)")
	T.eq(plan.count.top, 3)
	T.eq(plan.info.pusherKept, 2)
end)

-- t=3101-3125 after the push ended (t=3097). Keeper of the Light took the top wave at t=3101; five heroes were seen
-- 20-30s down mid from t=3103. Rows: mid's threat (early with the gather, none at t=3109-3118 when our creeps met the
-- next wave), top's wave.
local function team()
	return {
		{ id = "keeper_of_the_light", dist = { top = 1000, mid = 3600, bot = 5000, base = 2500 } },
		{ id = "bex", dist = { top = 2000, mid = 1500, bot = 3000, base = 1500 } },
		{ id = "templar_assassin", dist = { top = 2100, mid = 1400, bot = 3000, base = 1500 } },
		{ id = "huskar", dist = { top = 2200, mid = 1600, bot = 3100, base = 1600 } },
		{ id = "dazzle", dist = { top = 2500, mid = 1700, bot = 2900, base = 1400 } },
	}
end
local function rimsAt(now)
	local top = { lane = "top", why = "early", need = 3, waveCreeps = 12, waveEta = 14, enemyNear = 0, heroesOnWay = 0 }
	if now >= 3123 then
		top.why, top.enemyNear, top.waveEta = "pushed", 11, 5
	end
	local mid = { lane = "mid", why = nil, need = 0, waveCreeps = 0, enemyNear = 0, heroesOnWay = 0 }
	if now >= 3103 then
		mid.heroesOnWay, mid.heroEta, mid.waveCreeps, mid.waveEta = 5, 29 - (now - 3103) * 0.3, 7, 25
		if now <= 3108 or now >= 3119 then
			mid.why, mid.need = "early", 2
		else
			mid.waveCreeps, mid.waveEta = 5, 20
		end
	end
	local rims = {
		top,
		mid,
		{ lane = "bot", why = nil, need = 0, heroesOnWay = 0 },
		{ lane = "base", why = nil, need = 0, heroesOnWay = 0 },
	}
	for _, rim in ipairs(rims) do
		rim.alive = rim.why ~= nil
	end
	return rims
end
local function replay(R, gather)
	local s = { since = {}, gather = gather }
	local plans = {}
	for now = 3101, 3125 do
		s.now = now
		plans[now] = R.PlanRims(rimsAt(now), team(), s)
	end
	return plans
end

T.test(
	"creep-only rim (t=3101-3125): the gather holds through why=none, one bot keeps the top wave, no ping-pong",
	function()
		local R = rules()
		local plans = replay(R, {})
		local moves = 0
		for now = 3101, 3125 do
			local plan = plans[now]
			moves = moves + #plan.moves
			T.eq(plan.assign.keeper_of_the_light, "top", "Keeper keeps the top wave (t=" .. now .. ")")
			T.eq(plan.count.top, 1, "one defender on top (t=" .. now .. ")")
		end
		T.eq(moves, 0, "no base-assign-move in the window")
		T.eq(plans[3103].info.gather, "mid", "gather=on")
		T.eq(plans[3103].info.gatherHeld, nil)
		T.eq(plans[3109].info.gather, "mid", "why=none: the gather is held")
		T.eq(plans[3109].info.gatherHeld, 9, "gather=held left=9")
		T.eq(plans[3114].assign.bex, "mid", "t=3114: Bex stays with the group (went top in the game)")
		T.eq(plans[3114].assign.templar_assassin, "mid")
		T.eq(plans[3119].info.gatherHeld, nil, "t=3119: gather=on again")
		T.eq(plans[3124].assign.templar_assassin, "mid")
		-- Without the hold the group falls apart once StickyRims lets go (10s after t=3103).
		local plain = replay(R, nil)
		T.eq(plain[3109].info.gather, nil)
		T.eq(plain[3114].assign.bex, nil, "no hold: Bex leaves the mid rim")
	end
)

T.test("move hold: a bot moved 5s ago is not moved again, unless heroes arrive at the new rim", function()
	local R = rules()
	local function bots()
		return {
			{ id = "bex", dist = { top = 1500, mid = 1500, bot = 4000, base = 1500 } },
			{ id = "ta", dist = { top = 1800, mid = 1500, bot = 4000, base = 1500 } },
			{ id = "huskar", dist = { top = 2500, mid = 1400, bot = 4000, base = 1600 } },
			{ id = "dazzle", dist = { top = 2600, mid = 1600, bot = 4000, base = 1400 } },
		}
	end
	local function rims(heroEta, need)
		return {
			{ lane = "top", why = "early", need = 2, alive = true, waveCreeps = 8, waveEta = 14, heroesOnWay = 0 },
			{
				lane = "mid",
				why = "early",
				need = need,
				alive = true,
				waveCreeps = 6,
				waveEta = 20,
				heroesOnWay = 5,
				heroEta = heroEta,
			},
			{ lane = "bot", why = nil, need = 0, alive = false, heroesOnWay = 0 },
			{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		}
	end
	local function moved()
		return {
			bex = { lane = "top", at = 100, on = true, movedAt = 100 },
			ta = { lane = "top", at = 100, on = true, movedAt = 100 },
		}
	end
	-- Both moved to top at t=100. At t=105 mid gathers (five heroes 25s out): Bex keeps the creep-only top rim, the
	-- gather would take Templar Assassin, but he moved 5s ago: held on top.
	local since = moved()
	local plan = R.PlanRims(rims(25, 2), bots(), { since = since, now = 105 })
	T.eq(plan.info.gather, "mid")
	T.eq(plan.assign.bex, "top", "the creep-only rim's defender")
	T.eq(plan.assign.ta, "top", "held: moved 5s ago")
	T.eq(#plan.holds, 1)
	T.eq(plan.holds[1].id, "ta")
	T.eq(plan.holds[1].to, "mid")
	T.eq(plan.holds[1].left, 15, "base-assign-move-skip left=15")
	T.eq(#plan.moves, 0)
	T.eq(plan.assign.huskar, "mid")
	-- 21s after the move: he goes.
	plan = R.PlanRims(rims(25, 2), bots(), { since = since, now = 121 })
	T.eq(plan.assign.ta, "mid")
	T.eq(#plan.holds, 0)
	local why = nil
	for _, move in ipairs(plan.moves) do
		if move.id == "ta" then
			why = move.why
		end
	end
	T.eq(why, "gather")
	-- Heroes 4s from mid: no hold.
	plan = R.PlanRims(rims(4, 5), bots(), { since = moved(), now = 105 })
	T.eq(#plan.holds, 0, "heroes arriving: not held")
	T.ok(plan.assign.ta == "mid" or plan.loneHold.ta == "mid", "Templar Assassin goes to mid")
end)

T.test("move hold: never on a finished rim; a held gather rim is not capped as creep-only", function()
	local R = rules()
	-- Templar Assassin moved to top at t=100; at t=112 the top wave is gone and the bottom one has nobody: he goes.
	local since = { ta = { lane = "top", at = 100, on = true, movedAt = 100 } }
	local rims = {
		{ lane = "top", why = nil, need = 0, alive = false, enemyNear = 0, waveCreeps = 0, heroesOnWay = 0 },
		{ lane = "bot", why = "wave", need = 1, alive = true, enemyNear = 3, enemyAtRim = 2, heroesOnWay = 0 },
	}
	local bots = { { id = "ta", dist = { top = 800, bot = 3000 } } }
	local plan = R.PlanRims(rims, bots, { since = since, now = 112 })
	T.eq(plan.assign.ta, "bot", "the finished rim does not hold him")
	T.eq(#plan.holds, 0)
	T.eq(plan.moves[1].why, "need")
	-- The heroes drop out of sight (heroesSeen=0) while the mid rim still reads early, 5s after its gather: the hold
	-- keeps the gather and the rim is not capped to one bot (no creepOnly=on with need=5).
	local gather = { lane = "mid", at = 100 }
	local three = {
		{ id = "bex", dist = { mid = 1500, top = 2000 } },
		{ id = "huskar", dist = { mid = 1600, top = 2100 } },
		{ id = "dazzle", dist = { mid = 1700, top = 2200 } },
	}
	local midSince = {}
	for _, b in ipairs(three) do
		midSince[b.id] = { lane = "mid", at = 98, on = true }
	end
	local mid = { lane = "mid", why = "early", need = 2, alive = true, waveCreeps = 6, waveEta = 20, heroesOnWay = 0 }
	plan = R.PlanRims({ mid, { lane = "top", why = nil, need = 0, alive = false, heroesOnWay = 0 } }, three, {
		since = midSince,
		now = 105,
		gather = gather,
	})
	T.eq(plan.info.gather, "mid")
	T.eq(plan.info.gatherHeld, 5, "gather=held left=5")
	T.eq(mid.creepOnly, false, "not creepOnly while the hold may run")
	T.eq(mid.need, 5)
	T.eq(plan.count.mid, 3)
end)

T.test("move hold: game 242, the move that ends a hero pull holds the next one (#294 items 18 / 25)", function()
	local R = rules()
	-- t=2270-2284: heroes at mid pulled Wisp there (heroes-pull: never held).
	local since = { wisp = { lane = "mid", at = 2270, on = true, pull = true } }
	-- t=2285: the pull ends and Wisp goes to the bottom rim's wave (`base-assign-move from=mid to=bot why=heroes-gone`).
	local moves = R.RimMoves(
		since,
		{ wisp = "bot" },
		2285,
		{ unheld = { wisp = "pull-end" }, t3Alive = { bot = false } }
	)
	T.eq(moves[1].why, "heroes-gone")
	T.eq(moves[1].unheld, "pull-end", "base-assign-move unheld=pull-end")
	T.eq(since.wisp.movedAt, 2285, "the move that ends the pull starts the hold (before: none)")
	T.eq(since.wisp.start, "pull")
	-- t=2297: the split asked for mid again (`from=bot to=mid why=split held=12`) with the bottom wave still there.
	local function rims()
		return {
			{ lane = "mid", why = "early", need = 1, alive = true, enemyNear = 0, enemyAtRim = 0, heroesOnWay = 0 },
			{ lane = "bot", why = "wave", need = 1, alive = true, enemyNear = 7, enemyAtRim = 4, heroesOnWay = 0 },
		}
	end
	local assign, count = { wisp = "mid" }, { mid = 1, bot = 0 }
	local holds, unheld = R.MoveHold(rims(), assign, count, since, 2297)
	T.eq(#holds, 1, "held on the bottom rim")
	T.eq(holds[1].start, "pull", "base-assign-move-skip start=pull")
	T.eq(holds[1].left, 8)
	T.eq(assign.wisp, "bot")
	T.eq(count.bot, 1)
	T.eq(count.mid, 0)
	T.eq(unheld.wisp, nil)
	-- The moves it still lets through, each with its unheld= reason.
	local function why(entry, from, to, now)
		return R.MoveUnheldWhy(entry, from, to, now)
	end
	local moved = { lane = "bot", on = true, movedAt = 2285, start = "pull", t3 = true }
	local bot, mid = rims()[2], rims()[1]
	T.eq(why({ lane = "bot", on = true, pull = true }, bot, mid, 2297), "pull-end")
	T.eq(why({ lane = "bot", on = true }, bot, mid, 2297), "first", "a first assignment: StickyRims as before")
	T.eq(why(moved, nil, mid, 2297), "gone")
	T.eq(why(moved, { lane = "bot", alive = false }, mid, 2297), "done", "never stranded on a finished rim")
	T.eq(why(moved, bot, mid, 2305), "expired", "MOVE_HOLD (20s) after the move")
	bot.t3Alive = false
	T.eq(why(moved, bot, mid, 2297), "tower", "the bottom T3 fell after the move")
	bot.t3Alive = nil
	mid.heroes = 1
	T.eq(why(moved, bot, mid, 2297), "heroes", "heroes at the new rim")
	mid.heroes = 0
	-- t=2597-2607: Primal Beast went to the mid rim when a pull ended; its wave had not come (`why=early wave=0`), the
	-- top rim had 12 creeps at it with nobody: the split's move is let through.
	local early = { lane = "mid", why = "early", need = 1, alive = true, enemyNear = 0, heroesOnWay = 0 }
	local top = { lane = "top", why = "wave", need = 2, alive = true, enemyNear = 12, enemyAtRim = 12, heroesOnWay = 0 }
	T.eq(why({ lane = "mid", on = true, movedAt = 2597, start = "pull" }, early, top, 2607), "uncovered")
	T.eq(why(moved, bot, mid, 2297), nil, "held")
end)

T.test("move hold: item 18, a move after a gap out of the defence reads unheld=back (games 276-282)", function()
	local R = rules()
	-- Game 281 t=3754-3763: Magnus on the top rim, the rim idle at 3759 (`base-desire ... why=base-idle`), so he left the
	-- defence; at 3763 the mid rim took him (`base-assign-move from=top to=mid why=need held=8 unheld=-`).
	local since = { magnataur = { lane = "top", at = 3755, on = true, movedAt = 3754, start = "pull" } }
	T.eq(#R.RimMoves(since, {}, 3759, {}), 0, "out of the defence: no move")
	T.eq(since.magnataur.on, false)
	T.eq(since.magnataur.off, 3759)
	local moves = R.RimMoves(since, { magnataur = "mid" }, 3763, { before = { magnataur = "mid" } })
	T.eq(#moves, 1, "back within STICKY_MIN: still a move")
	T.eq(moves[1].unheld, "back", "unheld=back, not -")
	T.eq(moves[1].why, "need")
	-- A bot that stayed on its rim and moved with no MoveHold answer still reads nil (-).
	local stay = { sniper = { lane = "bot", at = 3220, on = true } }
	moves = R.RimMoves(stay, { sniper = "mid" }, 3236, { before = { sniper = "mid" } })
	T.eq(moves[1].unheld, nil)
end)

-- #294, game 136 (build 38657b6), Radiant rims: top -6510,-3644, mid -4822,-4316, bot -4185,-6022, base -6093,-5595.
-- Distances are approximate (the lines give the rims and a few hg-step distances, not every bot's position).
T.test("far group rim (game 136 t=4319, t=4749): not the gather's rim, its bots are released, not held", function()
	local R = rules()
	-- t=4319 `lane=mid need=0 why=none heroesSeen=3 lone=hold held=muerta kept=muerta:mid:7 heroEta=20`; Necrophos and
	-- Techies on the bottom creep wave (`kept=necrolyte:bot:...,techies:bot:...`).
	local rims = {
		{ lane = "top", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		{
			lane = "mid",
			why = nil,
			need = 0,
			alive = false,
			enemyNear = 0,
			waveEta = 41,
			heroesOnWay = 3,
			heroEta = 20,
		},
		{ lane = "bot", why = "early", need = 2, alive = true, waveCreeps = 6, waveEta = 11, heroesOnWay = 0 },
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	local bots = {
		{ id = "muerta", dist = { top = 2500, mid = 1500, bot = 2500, base = 1600 } },
		{ id = "necrolyte", dist = { top = 3000, mid = 2000, bot = 600, base = 1900 } },
		{ id = "techies", dist = { top = 3100, mid = 2100, bot = 700, base = 2000 } },
	}
	local since = {
		muerta = { lane = "mid", at = 4312, on = true },
		necrolyte = { lane = "bot", at = 4294, on = true },
		techies = { lane = "bot", at = 4307, on = true },
	}
	local plan = R.PlanRims(rims, bots, { since = since, now = 4319 })
	T.eq(plan.info.gather, nil, "no gather (why=none)")
	T.eq(next(plan.loneHold), nil, "before: lone=hold held=muerta")
	T.eq(plan.loneRelease.muerta, "mid", "lone=release released=muerta")
	T.eq(plan.assign.muerta, nil, "not sent to the Ancient: free")
	T.eq(plan.count.base or 0, 0)
	T.eq(plan.assign.necrolyte, "bot", "the creep rim keeps its bot")
	-- Next second he is free (no rim needs him), not held and not released again.
	plan = R.PlanRims(rims, bots, { since = since, now = 4320 })
	T.eq(plan.assign.muerta, nil)
	T.eq(next(plan.loneHold), nil)
	T.eq(next(plan.loneRelease), nil)
	-- t=4749 `lane=bot need=0 why=none heroesSeen=3 lone=hold held=shadow_demon kept=shadow_demon:bot:11 heroEta=11`
	-- (`hg-step step=ancient-heroes why=lone-hold dist=1842`); Muerta split to the top wave, Visage to mid.
	rims = {
		{ lane = "top", why = "wave", need = 5, alive = true, enemyNear = 17, enemyAtRim = 17, heroesOnWay = 0 },
		{ lane = "mid", why = "pushed", need = 2, alive = true, enemyNear = 7, heroesOnWay = 0 },
		{
			lane = "bot",
			why = nil,
			need = 0,
			alive = false,
			enemyNear = 0,
			waveCreeps = 4,
			waveEta = 9,
			heroesOnWay = 3,
			heroEta = 11,
		},
		{ lane = "base", why = nil, need = 0, alive = false, enemyNear = 1, heroesOnWay = 0 },
	}
	bots = {
		{ id = "shadow_demon", dist = { top = 3500, mid = 2200, bot = 1300, base = 1842 } },
		{ id = "muerta", dist = { top = 900, mid = 2000, bot = 3200, base = 2200 } },
		{ id = "visage", dist = { top = 2400, mid = 800, bot = 2500, base = 1700 } },
	}
	since = {
		shadow_demon = { lane = "bot", at = 4738, on = true },
		muerta = { lane = "top", at = 4748, on = true },
		visage = { lane = "mid", at = 4749, on = true },
	}
	plan = R.PlanRims(rims, bots, { since = since, now = 4749 })
	T.eq(plan.info.gather, nil)
	T.eq(plan.loneHold.shadow_demon, nil, "before: walked 1842 to the Ancient")
	T.eq(plan.loneRelease.shadow_demon, "bot")
	T.eq(plan.assign.shadow_demon, nil)
	-- The gather's own rim still holds (game 133): the same rim gathering, the lone bot waits at the T4s.
	local assign, count = { shadow_demon = "bot", muerta = "top" }, { bot = 1, top = 1 }
	local held, released = R.LoneRimHold(rims, assign, count, bots, nil, "bot")
	T.eq(held.shadow_demon, "bot")
	T.eq(next(released), nil)
	T.eq(assign.shadow_demon, "base")
	-- Heroes within 10s: held whatever the gather (the 57:27 / game 122 hold).
	rims[3].heroEta = 8
	assign, count = { shadow_demon = "bot", muerta = "top" }, { bot = 1, top = 1 }
	held, released = R.LoneRimHold(rims, assign, count, bots)
	T.eq(held.shadow_demon, "bot")
	T.eq(next(released), nil)
end)

T.test("hero rim short (game 136 t=3546): the split sends nobody to a creep-only rim, Visage goes mid", function()
	local R = rules()
	-- `lane=mid wave=10 ... need=5 why=pushed heroesSeen=5 heroEta=6 split=mid:necrolyte,bot:visage`,
	-- `lane=bot wave=4 ... next=14 nextEta=7 need=3 assigned=visage why=early`, `lane=top ... need=0 why=none
	-- kept=muerta:top:5,shadow_demon:top:5`. Necrophos went to mid on the arriving step (heroEta under 6: the gather then
	-- had only Visage to move and did not form). 4825ff0 does not cover this: the heroes were 6s out, so neither the far
	-- group rule nor the far-only creep keepers apply.
	local rims = {
		{
			lane = "top",
			why = nil,
			need = 0,
			alive = false,
			enemyNear = 0,
			waveCreeps = 0,
			waveEta = 21,
			heroesOnWay = 0,
		},
		{
			lane = "mid",
			why = "pushed",
			need = 5,
			alive = true,
			enemyNear = 10,
			waveCreeps = 10,
			waveEta = 4,
			heroesOnWay = 5,
			heroEta = 5.6,
		},
		{
			lane = "bot",
			why = "early",
			need = 3,
			alive = true,
			enemyNear = 4,
			waveCreeps = 14,
			waveEta = 7,
			heroesOnWay = 0,
		},
		{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
	}
	-- Visage is nearer the bottom rim than anyone is to mid but Necrophos: nearest pair first would send him there.
	local bots = {
		{ id = "necrolyte", dist = { top = 2500, mid = 1200, bot = 2500, base = 1500 } },
		{ id = "visage", dist = { top = 3500, mid = 2400, bot = 1500, base = 1800 } },
		{ id = "muerta", dist = { top = 500, mid = 2000, bot = 3500, base = 2200 } },
		{ id = "shadow_demon", dist = { top = 600, mid = 2100, bot = 3600, base = 2300 } },
	}
	local since = {
		muerta = { lane = "top", at = 3541, on = true, movedAt = 3541 },
		shadow_demon = { lane = "top", at = 3541, on = true, movedAt = 3541 },
		necrolyte = { lane = "mid", at = 3533, on = false, off = 3543 },
		visage = { lane = "mid", at = 3526, on = false, off = 3543 },
	}
	local plan = R.PlanRims(rims, bots, { since = since, now = 3546 })
	T.eq(plan.info.gather, nil, "one bot to move: no gather")
	T.eq(plan.info.heroShort, "mid", "heroShort=mid on the creep-only lines")
	T.eq(rims[3].creepOnly, true)
	T.eq(rims[3].need, 0, "the creep-only bottom rim needs nobody meanwhile")
	T.eq(#plan.info.split, 0, "before: split=mid:necrolyte,bot:visage")
	T.eq(plan.count.bot, 0)
	T.ok(plan.assign.visage == "mid" or plan.loneHold.visage == "mid", "Visage goes mid")
	T.eq(plan.assign.necrolyte, "mid")
	T.eq(plan.assign.muerta, "mid", "freed from the quiet top rim (heroes-free, as at t=3546)")
	T.eq(plan.assign.shadow_demon, "mid")
	T.eq(#plan.holds, 0, "a move to the hero rim is never held")
end)

T.test("hero rim short (game 136 t=4834): Shadow Demon leaves the mid creeps for the bottom rim's group", function()
	local R = rules()
	-- `lane=bot wave=4 ... need=5 why=pushed heroesSeen=4 heroEta=6 lone=hold held=necrolyte
	-- split=mid:shadow_demon,bot:necrolyte`; Necrophos `base-assign-move from=top to=bot why=heroes` and `hg-step
	-- ... why=lone-hold dist=689` (by the T4s); Shadow Demon on mid since t=4827, pulled at t=4840 from 4085 away.
	local function rimsNow()
		return {
			{
				lane = "top",
				why = "early",
				need = 1,
				alive = true,
				enemyNear = 2,
				waveCreeps = 5,
				waveEta = 8,
				heroesOnWay = 0,
			},
			{ lane = "mid", why = "early", need = 2, alive = true, waveCreeps = 9, waveEta = 13, heroesOnWay = 0 },
			{
				lane = "bot",
				why = "pushed",
				need = 5,
				alive = true,
				enemyNear = 4,
				waveCreeps = 4,
				waveEta = 5,
				heroesOnWay = 4,
				heroEta = 5.6,
			},
			{ lane = "base", why = nil, need = 0, alive = false, heroesOnWay = 0 },
		}
	end
	local function bots()
		return {
			{ id = "necrolyte", dist = { top = 2400, mid = 1700, bot = 2300, base = 600 }, holdDist = 689 },
			{ id = "shadow_demon", dist = { top = 2500, mid = 500, bot = 4085, base = 2000 }, holdDist = 3500 },
		}
	end
	local function since()
		return {
			necrolyte = { lane = "top", at = 4832, on = true, movedAt = 4832 },
			shadow_demon = { lane = "mid", at = 4827, on = true, movedAt = 4827 },
		}
	end
	local plan = R.PlanRims(rimsNow(), bots(), { since = since(), now = 4834 })
	T.eq(plan.info.heroShort, "bot")
	T.eq(#plan.info.split, 0, "before: split=mid:shadow_demon,bot:necrolyte")
	T.ok(plan.assign.shadow_demon ~= "mid", "not left on the mid creeps")
	T.ok(plan.assign.shadow_demon == "bot" or plan.loneHold.shadow_demon == "bot", "with the bottom rim's group")
	T.ok(plan.assign.necrolyte == "bot" or plan.loneHold.necrolyte == "bot")
	-- 4085 and 2300 out, not together: both wait at the T4s and go together (no 1+1).
	T.eq(plan.loneHold.shadow_demon, "bot")
	T.eq(plan.loneHold.necrolyte, "bot")
	local why = nil
	for _, move in ipairs(plan.moves) do
		if move.id == "shadow_demon" then
			why = move.why
		end
	end
	T.eq(why, "heroes-free")
	-- Shadow Demon alone: no heroShort (one bot). The arriving step (heroes under 6s) sends him to the bottom rim as
	-- before, and he waits at the T4s there (the game 122 hold for near heroes).
	local one = { bots()[2] }
	plan = R.PlanRims(rimsNow(), one, { since = { shadow_demon = since().shadow_demon }, now = 4834 })
	T.eq(plan.info.heroShort, nil)
	T.eq(plan.loneHold.shadow_demon, "bot")
	-- Alone with the heroes 8s out (no arriving step): he keeps the mid creeps (the 40:55 rule: a single bot stays on
	-- its creep rim instead of waiting alone at the T4s).
	local later = rimsNow()
	later[3].heroEta = 8
	plan = R.PlanRims(later, { bots()[2] }, { since = { shadow_demon = since().shadow_demon }, now = 4834 })
	T.eq(plan.info.heroShort, nil)
	T.eq(plan.assign.shadow_demon, "mid")
	T.eq(next(plan.loneHold), nil)
	-- With Necrophos too (heroes 8s out): heroShort, both join the bottom rim's group.
	later = rimsNow()
	later[3].heroEta = 8
	plan = R.PlanRims(later, bots(), { since = since(), now = 4834 })
	T.eq(plan.info.heroShort, "bot")
	T.ok(plan.assign.shadow_demon ~= "mid", "not left on the mid creeps (8s)")
	T.ok(plan.assign.necrolyte ~= "top", "not left on the top creeps (8s)")
end)

-- #165, game 138: `rim-early` flipped start=true/false every ~0.5 s. Keeper t=2931-2941 `lane=top waveEta=16-17
-- myEta=12-16`, then t=2954-2957 `waveEta=10 myEta=7-8` (`[SHy-FLIP] t=2948 changes=15` defend_tower_top 0.92 /
-- push_tower_mid 0.58). The log rounds to whole seconds; the decimals below sit on the same side of the start edge
-- (myEta >= waveEta - 3) as the logged start= value.
T.test("early start latch (game 138, Keeper t=2931-2957): once started, start holds until the wave arrives", function()
	local R = rules()
	-- The flipping reads: StartEarly alone says not yet.
	T.eq(R.StartEarly(16.9, 13.6), false, "t=2933 alone: not yet")
	T.eq(R.StartEarly(16.4, 12.9), false, "t=2937 alone: not yet")
	T.eq(R.StartEarly(10.4, 7.2), false, "t=2955 alone: not yet")
	-- Unlatched, a not-yet read stays false and keeps no latch.
	local start, held, latch = R.StartEarlyLatched(nil, "top", 16.9, 13.6, 2930)
	T.eq(start, false)
	T.eq(held, false)
	T.eq(latch, nil)
	-- t=2926: myEta 21 against waveEta 17: start.
	start, held, latch = R.StartEarlyLatched(nil, "top", 17, 21, 2926)
	T.eq(start, true)
	T.eq(held, false, "StartEarly itself")
	T.ok(latch ~= nil and latch.lane == "top" and latch.since == 2926)
	-- Read every 0.5 s while the bot walks in: every not-yet read is held.
	local reads = {
		{ 2931, 16.9, 15.8, false },
		{ 2933, 16.9, 13.6, true },
		{ 2934, 16.8, 14.2, false },
		{ 2935, 16.8, 13.7, true },
		{ 2936, 16.4, 13.8, false },
		{ 2937, 16.4, 12.9, true },
		{ 2939, 16.3, 13.1, true },
		{ 2941, 16.2, 12.1, true },
	}
	local now = 2926
	for _, r in ipairs(reads) do
		while now < r[1] do
			now = now + 0.5
			start, held, latch = R.StartEarlyLatched(latch, "top", r[2], r[3], now)
		end
		T.eq(start, true, "t=" .. r[1] .. " start")
		T.eq(held, r[4], "t=" .. r[1] .. " held")
	end
	T.eq(latch.since, 2926, "the start time is kept")
	-- t=2954-2957 (the next wave, still read every think): waveEta 10 against myEta 7-8 stays started.
	while now < 2957 do
		now = now + 0.5
		start, held, latch = R.StartEarlyLatched(latch, "top", 10.4, (now % 1 == 0) and 7.2 or 7.6, now)
		T.eq(start, true, "t=" .. now)
	end
	-- Another lane: the latch does not carry over.
	local start2, held2, latch2 = R.StartEarlyLatched(latch, "mid", 16.9, 13.6, now + 0.5)
	T.eq(start2, false, "another lane: fresh")
	T.eq(held2, false)
	T.eq(latch2, nil)
	-- No read for more than EARLY_LATCH_GAP (the wave arrived or the rim cleared): the next early wave starts fresh.
	start2, held2, latch2 = R.StartEarlyLatched(latch, "top", 16.9, 13.6, now + R.EARLY_LATCH_GAP + 0.5)
	T.eq(start2, false, "after a gap: fresh")
	T.eq(latch2, nil)
	-- Within the gap it holds.
	start2, held2 = R.StartEarlyLatched(latch, "top", 16.9, 13.6, now + R.EARLY_LATCH_GAP)
	T.eq(start2, true)
	T.eq(held2, true)
	-- No wave ETA: never a fresh start.
	T.eq((R.StartEarlyLatched(nil, "top", nil, 13.6, now)), false)
end)

-- The enemy-dead window cap (#405 task item "(game 138, 68:55-69:31)"). t=4134 `advantage-start why=dead3 dead=4
-- deadLong=4 respawnLeft=48` (the shortest respawn left), the five Dire bots pushing the Radiant bottom T3; then
-- t=4135 `lane=bot ... wave=3 atRim=3 need=1 assigned=bex creepOnly=on pusherKept=4`, t=4137 `lane=mid ... next=5
-- nextEta=25 need=1 assigned=huskar why=early heroesSeen=1 heroEta=21`, t=4141 `lane=base ... wave=4 atRim=4 need=1
-- assigned=keeper_of_the_light`, t=4143 `lane=bot ... wave=1 need=0 assigned=bex why=none`, t=4150 `lane=top ... next=4
-- nextEta=20 assigned=dazzle why=early` with `lane=bot ... next=2 nextEta=18 assigned=bex why=early`, t=4160 mid and bot
-- early again. Distances are approximate and kept constant (the five walk from the Ancient down the bottom lane).
local function deadTeam()
	return {
		{ id = "bex", dist = { top = 3800, mid = 2200, bot = 900, base = 1700 }, pusher = true },
		{ id = "huskar", dist = { top = 3300, mid = 1500, bot = 1600, base = 1400 }, pusher = true },
		{ id = "dazzle", dist = { top = 2600, mid = 2000, bot = 2100, base = 1500 }, pusher = true },
		{ id = "keeper_of_the_light", dist = { top = 3000, mid = 2100, bot = 2000, base = 800 }, pusher = true },
		{ id = "templar_assassin", dist = { top = 3600, mid = 2300, bot = 1500, base = 1800 }, pusher = true },
	}
end
local function deadRims(R, now, lastThreat)
	local function rim(lane, row)
		row.lane, row.heroes = lane, 0
		row.enemyAtRim, row.enemyNear = row.enemyAtRim or 0, row.enemyNear or row.enemyAtRim or 0
		row.waveCreeps, row.heroesOnWay = row.waveCreeps or 0, row.heroesOnWay or 0
		row.need = R.RimNeed(row.why, row.why == "early" and row.waveCreeps or row.enemyNear, false)
		if row.why ~= nil then
			lastThreat[lane] = now
		end
		row.alive = R.RimAlive(row.why, row.enemyNear, now - (lastThreat[lane] or -999))
		return row
	end
	local bot = {}
	if now <= 4140 then
		bot = { why = "wave", enemyAtRim = 3 }
	elseif now <= 4143 then
		bot = { enemyNear = 1 }
	elseif now >= 4150 and now <= 4152 then
		bot = { why = "early", waveCreeps = 2, waveEta = 18 }
	elseif now >= 4160 and now <= 4161 then
		bot = { why = "early", waveCreeps = 7, waveEta = 11 }
	end
	local mid = {}
	if now >= 4137 and now <= 4147 then
		mid = { why = "early", waveCreeps = 5, waveEta = 25, heroesOnWay = 1, heroEta = 21 }
	elseif now >= 4160 then
		mid = { why = "early", waveCreeps = 5, waveEta = 11 }
	end
	local top = now == 4150 and { why = "early", waveCreeps = 4, waveEta = 20 } or {}
	local base = (now >= 4141 and now <= 4143) and { why = "wave", enemyAtRim = 4 } or {}
	return { rim("top", top), rim("mid", mid), rim("bot", bot), rim("base", base) }
end
-- respawnLeft(now): the window's time, nil for no window.
local function deadReplay(R, respawnLeft)
	local s, lastThreat, plans = { since = {} }, {}, {}
	for now = 4135, 4171 do
		s.now = now
		local left = respawnLeft ~= nil and respawnLeft(now) or nil
		s.window = left ~= nil and { dead = 4, respawnLeft = left } or nil
		plans[now] = R.PlanRims(deadRims(R, now, lastThreat), deadTeam(), s)
	end
	return plans
end
local function heldCount(plan)
	local n = 0
	for _ in pairs(plan.assign) do
		n = n + 1
	end
	return n
end

T.test("window cap: when it is on, and which rims it covers", function()
	local R = rules()
	T.eq(R.WindowCapOn(nil), false)
	T.eq(R.WindowCapOn({ dead = 4, respawnLeft = 48 }), true, "t=4134: dead=4 respawnLeft=48")
	T.eq(R.WindowCapOn({ dead = 4, respawnLeft = 40 }), false, "40s is not more than 40")
	T.eq(R.WindowCapOn({ dead = 2, respawnLeft = 80 }), false, "two dead")
	T.eq(R.WindowCapOn({ dead = 3, respawnLeft = nil }), false, "respawn unknown (no KillWindow.NthLongestLeft)")
	T.eq(R.WindowCapRim({ lane = "bot", why = "wave", heroes = 0, creepOnly = true }), true)
	T.eq(R.WindowCapRim({ lane = "bot", why = nil, heroes = 0 }), true, "no threat left: its bot finishes the wave")
	T.eq(R.WindowCapRim({ lane = "base", why = "wave", heroes = 0 }), true, "the base rim's creeps")
	T.eq(R.WindowCapRim({ lane = "base", why = "ancient-hit", heroes = 0 }), false, "the Ancient is being hit")
	T.eq(R.WindowCapRim({ lane = "mid", why = "heroes", heroes = 1 }), false)
	T.eq(
		R.WindowCapRim({ lane = "mid", why = "early", heroes = 0, creepOnly = false, heroesOnWay = 3, heroEta = 8 }),
		false,
		"three heroes 8s away"
	)
	T.eq(R.WindowCapRim({ lane = "mid", why = nil, heroes = 0, heroesOnWay = 2, heroEta = 5 }), false)
end)

T.test("window cap (t=4135-4171): one bot on the creep rims for the whole team, the rest push", function()
	local R = rules()
	-- Before (no window): the game's picks, three bots held at t=4141.
	local before = deadReplay(R, nil)
	T.eq(before[4135].assign.bex, "bot")
	T.eq(before[4137].assign.huskar, "mid")
	T.eq(before[4141].assign.keeper_of_the_light, "base")
	T.eq(heldCount(before[4141]), 3, "before: bex, huskar and keeper held")
	T.eq(before[4141].info.rimCap, nil)
	-- Now, a window that lasts the whole replay: at most one bot every second, and always the same one (the kept bot
	-- follows the cap from rim to rim; the game pulled bex, huskar, keeper and dazzle out of the push in turn), and it
	-- does not hop: it changes rims only after STICKY_MIN seconds there with its wave cleared, or for the base rim's wave.
	local plans = deadReplay(R, function()
		return 60
	end)
	local keptIds, lastLane, lastChange, changes = {}, nil, nil, 0
	for now = 4135, 4171 do
		T.ok(heldCount(plans[now]) <= 1, "t=" .. now .. ": at most one bot held, got " .. heldCount(plans[now]))
		T.ok(plans[now].info.rimCap ~= nil, "t=" .. now .. ": rim-cap")
		local kept = plans[now].info.rimCap ~= nil and plans[now].info.rimCap.kept or nil
		if kept ~= nil then
			keptIds[kept] = true
			local lane = plans[now].assign[kept]
			if lastLane ~= nil and lane ~= lastLane then
				changes = changes + 1
				T.ok(
					lane == "base" or now - lastChange >= R.STICKY_MIN,
					"t="
						.. now
						.. ": "
						.. tostring(lastLane)
						.. " -> "
						.. tostring(lane)
						.. " after "
						.. (now - lastChange)
						.. "s"
				)
			end
			if lastLane == nil or lane ~= lastLane then
				lastChange = now
			end
			lastLane = lane
		end
	end
	T.eq(changes, 3, "bot -> base (t=4141), base -> bot (t=4151), bot -> mid (t=4162)")
	local distinct = {}
	for id in pairs(keptIds) do
		distinct[#distinct + 1] = id
	end
	T.eq(#distinct, 1, "one hero out of the push in the whole window")
	T.eq(distinct[1], "bex")
	T.eq(plans[4135].assign.bex, "bot", "the nearest takes the bottom wave")
	T.eq(plans[4135].info.rimCap.kept, "bex")
	T.eq(plans[4137].assign.bex, "bot", "Bex keeps it (already there)")
	T.eq(plans[4137].assign.huskar, nil, "the mid wave 25s out takes nobody from the push")
	T.eq(plans[4141].assign.bex, "base", "creeps at the base rim come first: Bex goes there")
	T.eq(plans[4141].assign.keeper_of_the_light, nil, "Keeper is not taken from the push")
	T.eq(#plans[4141].info.rimCap.released, 0, "Keeper was picked and taken off in the same second: not reported")
	T.eq(plans[4144].assign.bex, "base", "t=4144: 3s on the base rim, the mid wave 25s out waits")
	T.eq(plans[4144].assign.huskar, nil)
	T.eq(plans[4141].info.rimCap.rims, 4)
	T.eq(plans[4150].assign.bex, "base", "t=4150: still within STICKY_MIN on the base rim")
	T.eq(plans[4150].assign.dazzle, nil, "the one-second top wave takes nobody")
	T.eq(plans[4151].assign.bex, "bot")
	T.eq(plans[4162].assign.bex, "mid", "t=4162: the bottom wave is done, Bex walks to the mid one")
	T.eq(plans[4162].assign.huskar, nil)
	T.eq(plans[4150].info.rimCap.respawnLeft, 60)
	T.eq(plans[4150].info.rimCap.dead, 4)
	-- The window as the log printed it (the shortest respawn, 48s at t=4134): on until t=4141, off from t=4142.
	local literal = deadReplay(R, function(now)
		return 48 - (now - 4134)
	end)
	T.eq(heldCount(literal[4141]), 1, "t=4141: respawnLeft=41, capped")
	T.eq(literal[4142].info.rimCap, nil, "t=4142: respawnLeft=40, the cap is off")
end)

T.test("window cap: a hero pull and a near hero group are not capped", function()
	local R = rules()
	local rims = {
		{ lane = "top", why = "heroes", heroes = 2, need = 5, alive = true, enemyNear = 3, heroesOnWay = 2 },
		{ lane = "bot", why = "wave", heroes = 0, need = 1, alive = true, enemyAtRim = 3, enemyNear = 3 },
		{ lane = "base", why = nil, heroes = 0, need = 0, alive = false },
	}
	local plan = R.PlanRims(rims, deadTeam(), { since = {}, now = 4200, window = { dead = 3, respawnLeft = 60 } })
	T.eq(plan.count.top, 5, "every bot to the heroes")
	T.eq(plan.info.rimCap, nil)
	rims = {
		{ lane = "mid", why = "early", heroes = 0, need = 1, alive = true, waveCreeps = 5, waveEta = 12 },
		{ lane = "bot", why = "wave", heroes = 0, need = 1, alive = true, enemyAtRim = 3, enemyNear = 3 },
		{ lane = "base", why = nil, heroes = 0, need = 0, alive = false },
	}
	rims[1].heroesOnWay, rims[1].heroEta = 3, 8
	plan = R.PlanRims(rims, deadTeam(), { since = {}, now = 4200, window = { dead = 3, respawnLeft = 60 } })
	T.eq(rims[1].capped, false, "three heroes 8s from mid: not capped")
	T.eq(rims[2].capped, true)
	T.ok((plan.count.mid or 0) >= 2, "mid keeps its group need")
end)
