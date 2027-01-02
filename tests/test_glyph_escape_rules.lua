-- bots/lib/systems/lane_tower_rules.lua: the Glyph walk-out's escape pick inside the tower's reach (#297 Q52,
-- maintainer 2026-12-29: bots walking out of an enemy T2 "stuck to lane side or trees, and stuck while under tower
-- attack range", then: "go forward or back, never aside of the lane"). Its own file so it does not collide with other
-- branches appending to test_lane_tower_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

local function kinds(list)
	local out = {}
	for _, candidate in ipairs(list) do
		out[#out + 1] = candidate.kind
	end
	return table.concat(out, ",")
end

T.test("glyph escape: the way along the lane is back on our side of the tower, forward past it", function()
	local R = rules()
	-- Our base at the lane's amount-1 end (ourSign +1), the tower at 0.33.
	local dir, way = R.GlyphLaneWay(0.38, 0.33, 1)
	T.eq(dir, 1, "on our side: step toward our end")
	T.eq(way, "back", "walk back")
	dir, way = R.GlyphLaneWay(0.28, 0.33, 1)
	T.eq(dir, -1, "past the tower: step toward the enemy end")
	T.eq(way, "forward", "walk forward, toward their fountain")
	dir, way = R.GlyphLaneWay(0.28, 0.33, -1)
	T.eq(dir, -1, "our base at the amount-0 end: 0.28 is our side")
	T.eq(way, "back", "walk back")
	T.eq(select(2, R.GlyphLaneWay(0.33, 0.33, 1)), "back", "level with the tower: back")
	T.eq(R.GlyphLaneWay(nil, 0.33, 1), nil, "no amount: no way")
	T.eq(R.GlyphLaneWay(0.3, 0.33, 0), nil, "no side: no way")
end)

T.test("glyph escape: only lane points, in the given order; a walk through the tower is dropped", function()
	local R = rules()
	-- Tower at the origin, the lane along x, the bot 600 out on our side (+x), the enemy fountain far down -x.
	local points = {
		{ x = 960, y = 0, kind = "back-out" },
		{ x = 1260, y = 0, kind = "back-far" },
		{ x = 900, y = 0, kind = "back-step300" },
		{ x = 800, y = 0, kind = "back-step200" },
		{ x = -960, y = 0, kind = "forward-out" },
		{ x = 300, y = 0, kind = "forward-step300" },
	}
	local list = R.GlyphEscapeCandidates(600, 0, points, -9000, 0, { x = 960, y = 0 })
	T.eq(
		kinds(list),
		"back-out,back-far,back-step300,back-step200",
		"back along the lane; the other way runs through it"
	)
	-- A bot off the lane: a lane chord that dips up to 100 nearer the tower is still a lane walk; a deeper one is not.
	local backOut = { { x = 960, y = 0, kind = "back-out" } }
	T.eq(kinds(R.GlyphEscapeCandidates(300, 600, backOut, -9000, 0)), "back-out", "from 671 out the chord dips to 646")
	T.eq(#R.GlyphEscapeCandidates(-200, 600, backOut, -9000, 0), 0, "from 632 out the chord dips to 441: dropped")
	T.eq(#R.GlyphEscapeCandidates(0, 0, points, nil, nil), 0, "no bearing on the tower's centre")
end)

T.test(
	"glyph escape: past the tower the walk forward toward their fountain is allowed (maintainer 2026-12-29)",
	function()
		local R = rules()
		-- The bot 600 past the tower (-x), the enemy fountain 10000 down -x: the forward lane point is nearer it.
		local forwardOut = { x = -960, y = 0, kind = "forward-out", forward = true }
		T.ok(
			not R.GlyphFountainOk(-600, 0, forwardOut.x, forwardOut.y, -10000, 0),
			"the 2026-12-12 rule would refuse it"
		)
		local list = R.GlyphEscapeCandidates(-600, 0, { forwardOut }, -10000, 0)
		T.eq(kinds(list), "forward-out", "kept: the maintainer's exception for a bot past the tower")
		-- The same point without the forward flag (a bot on our side asked to walk forward) keeps the old rule.
		local plain = R.GlyphEscapeCandidates(-600, 0, { { x = -960, y = 0, kind = "forward-out" } }, -10000, 0)
		T.eq(#plain, 0, "not a forward walk from past the tower: refused")
		-- A back point that ends nearer the enemy fountain is refused too.
		local back = R.GlyphEscapeCandidates(600, 0, { { x = 960, y = 0, kind = "back-out" } }, 10000, 0)
		T.eq(#back, 0, "a back walk toward their fountain: refused")
		-- No lane point kept: straight away from the tower, under the fountain rule.
		local away = R.GlyphEscapeCandidates(600, 0, nil, -10000, 0, { x = 950, y = 0 })
		T.eq(kinds(away), "away", "no lane near: straight away")
		T.eq(
			#R.GlyphEscapeCandidates(600, 0, nil, 10000, 0, { x = 950, y = 0 }),
			0,
			"away toward their fountain: nothing"
		)
	end
)

T.test(
	"glyph escape: the pick takes the first clear untried walk, then a tree-lined one, then a blocked one",
	function()
		local R = rules()
		local candidates = {
			{ x = 960, y = 0, kind = "back-out" },
			{ x = 1260, y = 0, kind = "back-far" },
			{ x = 900, y = 0, kind = "back-step300" },
		}
		local walks = { ["back-out"] = "blocked", ["back-far"] = "trees", ["back-step300"] = "clear" }
		local asked = 0
		local function walkOf(candidate)
			asked = asked + 1
			return walks[candidate.kind]
		end
		local pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "back-step300", "a clear walk wins over earlier ones with trees or blocked")
		T.eq(walk, "clear", "its walk")
		walks["back-step300"] = "blocked"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "back-far", "no clear walk: the first with a tree near the line")
		T.eq(walk, "trees", "its walk")
		walks["back-out"] = "level"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "back-out", "a walk to another height level ranks with a tree-lined one, in the list order")
		T.eq(walk, "level", "its walk")
		walks["back-out"] = "blocked"
		walks["back-far"] = "blocked"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "back-out", "all blocked: the first, moved directly (inside the reach the spot is never held)")
		T.eq(walk, "blocked", "its walk")
		-- Lazy: it stops at the first clear walk.
		walks["back-out"] = "clear"
		asked = 0
		pick = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "back-out", "first clear")
		T.eq(asked, 1, "one walk checked")
	end
)

T.test("glyph escape: a walk that stalled is never picked again from that spot", function()
	local R = rules()
	local candidates = {
		{ x = 960, y = 0, kind = "back-out" },
		{ x = 1260, y = 0, kind = "back-far" },
	}
	local function clear()
		return "clear"
	end
	-- The escape walk back-out stalled at (600, 0): a lane point a little farther is another walk.
	local tried = { { x = 600, y = 0, kind = "back-out" } }
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 0, clear).kind, "back-far", "the stalled walk is left out")
	T.eq(R.GlyphEscapePick(candidates, tried, 640, 10, clear).kind, "back-far", "also a few steps from the stall spot")
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 300, clear).kind, "back-out", "300 from the stall spot: a new walk")
	tried[2] = { x = 600, y = 0, kind = "back-far" }
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 0, clear), nil, "both tried: nothing (the caller cycles)")
	-- A walk of the older picks is remembered by its heading (within 10 degrees is the same walk).
	local older = { { x = 600, y = 0, dx = 1, dy = 0 } }
	T.ok(R.GlyphEscapeTried(older, 600, 0, 1118, 45, "back-out"), "5 degrees off an older walk's heading: the same")
	T.ok(not R.GlyphEscapeTried(older, 600, 0, 1118, 400, "back-out"), "38 degrees off: another walk")
	T.ok(not R.GlyphEscapeTried(nil, 600, 0, 1118, 0, "back-out"), "nothing tried")
end)

T.test("glyph escape: a tree on the walk, not one beside the bot's own spot", function()
	local R = rules()
	-- The walk from (0, 0) to (800, 0).
	T.ok(R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 300, y = 0 } }), "a tree on the line")
	T.ok(R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 300, y = 80 } }), "a tree 80 off the line, 300 along")
	T.ok(not R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 300, y = 120 } }), "120 off: clear")
	T.ok(not R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 50, y = 80 } }), "80 off right beside the start: clear")
	T.ok(R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 50, y = 30 } }), "30 off right in front: blocked")
	T.ok(not R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = -60, y = 0 } }), "behind the bot: clear")
	T.ok(not R.GlyphTreeOnWalk(0, 0, 800, 0, { { x = 900, y = 0 } }), "past the goal: clear")
	T.ok(not R.GlyphTreeOnWalk(0, 0, 800, 0, {}), "no trees")
end)

T.test("glyph escape: a walk-out holds its spot only past the reach", function()
	local R = rules()
	T.eq(R.GlyphStayOk(900, 868), true, "past the reach: may hold")
	T.eq(R.GlyphStayOk(868, 868), false, "on the edge: no hold")
	T.eq(R.GlyphStayOk(600, 868), false, "inside: no hold")
	T.eq(R.GlyphStayOk(nil, 868), false, "no distance: no hold")
end)

T.test("glyph escape: past the reach a lane walk must stay past it (the 12-28 rule)", function()
	local R = rules()
	-- The bot 900 out (reach 868); the lane point's chord dips to 840, inside the reach.
	local point = { { x = 1300, y = 400, kind = "back-out" } }
	T.eq(kinds(R.GlyphEscapeCandidates(0, 900, point, nil, nil)), "back-out", "no floor: a dip of 60 is a lane walk")
	T.eq(#R.GlyphEscapeCandidates(0, 900, point, nil, nil, nil, 868), 0, "past the reach: it would go back inside")
	local straight = { { x = 0, y = 1200, kind = "back-out" } }
	T.eq(kinds(R.GlyphEscapeCandidates(0, 900, straight, nil, nil, nil, 868)), "back-out", "a walk that stays out")
	-- The forward flag goes with the candidate (the repath line prints its gain as forwardGain=).
	local list = R.GlyphEscapeCandidates(-600, 0, { { x = -960, y = 0, kind = "forward-out", forward = true } })
	T.eq(list[1].forward, true, "a forward walk stays marked")
end)

T.test("glyph escape: a short lane step never ends nearer the tower and its walk barely dips (#297 item 30)", function()
	local R = rules()
	-- Game 369 t=1920: Kunkka 591 from the Dire bot T2 (offset -512, 295), about 440 off the lane (x about -70); the 200
	-- step from his spot on the lane was (-71, 537), 542 from the tower; its walk came to about 505 and he fell 133.
	local ax, ay = -512, 295
	local botDist = math.sqrt(ax * ax + ay * ay)
	local function stepOk(along, step, gx, gy)
		local _, minDist = R.GlyphWalkExit(ax, ay, gx, gy, nil)
		return R.GlyphStepOk(along, step, math.sqrt(gx * gx + gy * gy), minDist, botDist)
	end
	T.ok(not stepOk(200, 200, -71, 537), "the game's 200 step ends 49 nearer the tower: not a step")
	T.ok(not stepOk(250, 200, -70, 590), "the first lane point as far out as him: its walk still dips about 63")
	T.ok(stepOk(380, 200, -70, 720), "farther up the lane: the walk dips about 23, within GLYPH_STEP_DIP")
	T.ok(stepOk(380, 300, -70, 720), "the same point is the 300 step too")
	T.ok(not stepOk(150, 200, -70, 900), "too short along the lane")
	T.ok(R.GlyphStepOk(200, 200, 100, 50, nil), "no bot distance: only the length counts")
	T.ok(not R.GlyphStepOk(nil, 200, 900, 900, botDist), "no amount along: no step")
	T.ok(not R.GlyphStepOk(300, 200, 900, nil, botDist), "no walk read: no step")
end)

T.test("glyph escape: escOut names why a walk-out did not get out (#297 item 33)", function()
	local R = rules()
	T.eq(R.GlyphEscOut("glyph-ended", 900, 868, 3, 600, 300), "yes", "past the reach")
	T.eq(R.GlyphEscOut("death", 900, 868, 3, 600, 300), "yes", "out, then died: still out")
	-- Game 369 t=1564: Bane died to four heroes 2 s into the walk-out, 815 from the tower.
	T.eq(R.GlyphEscOut("death", 832, 868, 2.4, 682, nil), "dead", "a death inside the reach")
	-- Game 371 t=4069: the Glyph ended 0.2 s after the first pick, 783 from the tower (85 to walk at ~300).
	T.eq(R.GlyphEscOut("glyph-ended", 807, 868, 0.2, 783, 300), "short", "no time to walk out")
	-- Game 395 t=2473: Viper had 2.3 s for 111.
	T.eq(R.GlyphEscOut("glyph-ended", 843, 868, 2.3, 757, 300), "no", "time enough: a real miss")
	T.eq(R.GlyphEscOut("push", 843, 868, nil, 757, 300), "no", "no first-pick time: no")
	T.eq(R.GlyphEscOut("push", 843, 868, 1.5, 757, 0), "no", "no speed: no")
end)

T.test("glyph escape: a hold under half a second after the first pick is short (#297 item 69)", function()
	local R = rules()
	-- Game 436 t=2187: Puck's straight step at 789 of 868, 335 move speed, the Glyph ended 0.3 s later at 841. The
	-- walk formula alone gives 79 / 335 = 0.24 s, under the 0.3 he had: it printed no.
	T.eq(R.GlyphEscOut("glyph-ended", 841, 868, 0.3, 789, 335), "short", "the turn and the first order")
	T.eq(R.GlyphEscOut("push", 841, 868, 0.3, 789, nil), "short", "no speed read: still short")
	T.eq(R.GlyphEscOut("death", 841, 868, 0.3, 789, nil), "dead", "a death stays dead")
	-- Game 422 t=1921: KotL held 1.0 s from 560 and gained 128: past the bound, the formula decides.
	T.eq(R.GlyphEscOut("glyph-ended", 688, 868, 1.0, 560, 330), "no", "a second is long enough to judge")
	T.eq(R.GlyphEscOut("glyph-ended", 841, 868, R.GLYPH_ESC_MIN_SECS, 840, 335), "no", "the bound itself is no")
end)

T.test("tower hold: the retreat's hold counts while its timer runs (decision D5)", function()
	local R = rules()
	local tower = {}
	T.ok(R.TowerHoldOn({ tower = tower, untilTime = 10 }, tower, 5), "its tower, timer running")
	T.ok(R.TowerHoldOn({ tower = {}, name = "t1", untilTime = 10 }, tower, 5, "t1"), "matched by name")
	T.ok(not R.TowerHoldOn({ tower = tower, untilTime = 10 }, {}, 5), "another tower")
	T.ok(not R.TowerHoldOn({ tower = tower, untilTime = 4 }, tower, 5), "time up")
	T.ok(not R.TowerHoldOn({ tower = tower, untilTime = 10, paused = true }, tower, 5), "paused")
	T.ok(not R.TowerHoldOn({ tower = tower, untilTime = 10, finish = true }, tower, 5), "in its finish")
	T.ok(not R.TowerHoldOn(nil, tower, 5), "no hold")
end)

T.test("glyph escape: past the reach a lane walk dips at most 25, inside up to 100 (decision D10)", function()
	local R = rules()
	-- The bot 1000 out, past the reach 868. The walk to (1000, 600) comes to about 928: still past the reach, but 72
	-- nearer the tower than the bot.
	local _, minDist = R.GlyphWalkExit(0, 1000, 1000, 600, nil)
	T.ok(
		minDist > 868 and 1000 - minDist > 25 and 1000 - minDist < 100,
		"the geometry: a dip of about 72 past the reach"
	)
	local point = { { x = 1000, y = 600, kind = "back-out" } }
	T.eq(#R.GlyphEscapeCandidates(0, 1000, point, nil, nil, nil, 868), 0, "past the reach: a dip over 25 is dropped")
	T.eq(
		kinds(R.GlyphEscapeCandidates(0, 1000, point, nil, nil, nil, nil)),
		"back-out",
		"inside rules: 100 still holds"
	)
	-- A dip under 25 past the reach is kept (the walk to (1000, 800) comes to about 980).
	local small = { { x = 1000, y = 800, kind = "back-far" } }
	T.eq(kinds(R.GlyphEscapeCandidates(0, 1000, small, nil, nil, nil, 868)), "back-far", "a dip of about 20: kept")
end)

T.test("glyph escape: every lane walk blocked and the edge within 200: step straight out (decision D10b)", function()
	local R = rules()
	-- Game 407 t=4642: Luna 751 from the tower, reach 868 (117 inside the edge), both lane walks blocked.
	local asked = 0
	local function clear()
		asked = asked + 1
		return "clear"
	end
	local take, why = R.GlyphStraightOut("blocked", 751, 868, false, true, clear)
	T.eq(take, true, "blocked lane walks, the edge 117 away, a clear straight walk: taken")
	T.eq(why, "taken", "its answer")
	T.eq(select(2, R.GlyphStraightOut("blocked", 668, 868, false, true, "clear")), "taken", "exactly 200: taken")
	-- The lane-first order stays otherwise.
	T.eq(select(2, R.GlyphStraightOut("clear", 751, 868, false, true, "clear")), nil, "a clear lane walk: not asked")
	T.eq(select(2, R.GlyphStraightOut("trees", 751, 868, false, true, "clear")), nil, "a tree-lined lane walk: kept")
	T.eq(select(2, R.GlyphStraightOut("level", 751, 868, false, true, "clear")), nil, "a walk to another level: kept")
	T.eq(select(2, R.GlyphStraightOut("blocked", 900, 868, false, true, "clear")), nil, "past the reach: not asked")
	-- Game 421 t=1393: Bristleback 342 out (526 inside the edge); game 423 t=4557: Underlord 630 out (238 inside).
	asked = 0
	T.eq(select(2, R.GlyphStraightOut("blocked", 342, 868, false, true, clear)), "far", "526 from the edge: far")
	T.eq(select(2, R.GlyphStraightOut("blocked", 630, 868, false, true, clear)), "far", "238 from the edge: far")
	T.eq(asked, 0, "the straight walk is not read when the edge is far")
	T.eq(select(2, R.GlyphStraightOut("blocked", 751, 868, true, true, "clear")), "tried", "stalled from here: no")
	T.eq(select(2, R.GlyphStraightOut("blocked", 751, 868, false, false, "clear")), "fountain", "toward their fountain")
	for _, walk in ipairs({ "trees", "level", "blocked" }) do
		T.eq(select(2, R.GlyphStraightOut("blocked", 751, 868, false, true, walk)), "unclear", "straight " .. walk)
	end
	-- The goal: straight out through the bot, EXIT_MARGIN past the reach.
	local gx, gy = R.GlyphStraightPoint(0, 751, 868)
	T.near(gx, 0, 1e-6, "straight out: x")
	T.near(gy, 868 + R.EXIT_MARGIN, 1e-6, "straight out: y")
	gx, gy = R.GlyphStraightPoint(300, 400, 868)
	T.near(math.sqrt(gx * gx + gy * gy), 868 + R.EXIT_MARGIN, 1e-6, "its distance from the tower")
	T.near(gx / gy, 300 / 400, 1e-6, "on the tower -> bot line")
	T.eq(R.GlyphStraightPoint(0, 0, 868), nil, "the bot on the centre: none")
	-- The straight walk never dips: its closest point to the tower is the bot's own spot.
	local _, minDist = R.GlyphWalkExit(300, 400, gx, gy, nil)
	T.near(minDist, 500, 1e-6, "no dip")
end)
