-- bots/lib/systems/lane_tower_rules.lua: the Glyph walk-out's escape pick inside the tower's reach (#297 Q52,
-- maintainer 2026-12-29: bots walking out of an enemy T2 "stuck to lane side or trees, and stuck while under tower
-- attack range"). Its own file so it does not collide with other branches appending to test_lane_tower_rules.lua.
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

T.test("glyph escape: lane back first, then away and turns to 90 degrees, then short lane steps", function()
	local R = rules()
	-- Tower at the origin, the bot 600 out on our side (+x), our fountain far down +x, the enemy fountain far down -x.
	-- Lane point 1118 out along +x, a short step 250 ahead along +x.
	local list = R.GlyphEscapeCandidates(
		600,
		0,
		{ { x = 1118, y = 0 } },
		{ { x = 850, y = 0 } },
		9000,
		0,
		-9000,
		0,
		1118
	)
	T.eq(
		kinds(list),
		"lane,away,turn+25,turn-25,turn+50,turn-50,turn+70,turn-70,turn+90,turn-90,lane-short",
		"lane, away, turns to 90 degrees both sides, short lane step"
	)
	for _, candidate in ipairs(list) do
		T.ok(R.GlyphNeverCloser(600, 0, candidate.x, candidate.y), candidate.kind .. " never comes closer")
		T.ok(
			R.GlyphFountainOk(600, 0, candidate.x, candidate.y, -9000, 0),
			candidate.kind .. " keeps the fountain rule"
		)
	end
	-- A heading ends on the ring (radius 1118), the 90-degree one runs along the bot's tangent.
	local away = list[2]
	T.near(math.sqrt(away.x ^ 2 + away.y ^ 2), 1118, 1, "away ends on the ring")
	local turn90 = list[9]
	T.near(turn90.x, 600, 1, "the 90-degree heading keeps x: sideways")
	T.near(math.abs(turn90.y), math.sqrt(1118 ^ 2 - 600 ^ 2), 1, "and ends on the ring")
	-- The turn side: toward our fountain first. Our fountain off to +y: turn+ (counter-clockwise, toward +y) first.
	local up = R.GlyphEscapeCandidates(600, 0, nil, nil, 600, 9000, nil, nil, 1118)
	T.eq(up[2].kind, "turn+25", "toward our fountain's side first")
	T.ok(up[2].y > 0, "turn+25 goes toward +y")
	local down = R.GlyphEscapeCandidates(600, 0, nil, nil, 600, -9000, nil, nil, 1118)
	T.eq(down[2].kind, "turn-25", "the other side first when our fountain is that way")
	T.ok(down[2].y < 0, "turn-25 goes toward -y")
end)

T.test("glyph escape: a lane point that chords back in, or a lane step that loses distance, is dropped", function()
	local R = rules()
	-- Bot 600 out at +y (off to the side of a lane running along x): the lane point at +x 1118 chords toward the tower.
	local list = R.GlyphEscapeCandidates(
		0,
		600,
		{ { x = 1118, y = 0 } },
		{ { x = 250, y = 400 } },
		nil,
		nil,
		nil,
		nil,
		1118
	)
	T.eq(list[1].kind, "away", "no lane candidate: its walk comes closer to the tower")
	T.ok(
		not string.find(kinds(list), "lane", 1, true),
		"the short step that loses distance (600 -> 472) is dropped too"
	)
	T.eq(#R.GlyphEscapeCandidates(0, 0, nil, nil, nil, nil, nil, nil, 1118), 0, "no bearing on the tower's centre")
end)

T.test("glyph escape: between the tower and the enemy fountain only the sideways headings keep both rules", function()
	local R = rules()
	-- The enemy T2 case: the bot 600 out, on the line from the tower to the enemy fountain (9800 farther along +x).
	-- Away and every turn up to 70 degrees take it more than 100 nearer that fountain; 90 degrees does not.
	local list = R.GlyphEscapeCandidates(600, 0, nil, nil, -9000, 0, 10400, 0, 950)
	T.eq(kinds(list), "turn+90,turn-90", "only the two sideways headings")
	for _, candidate in ipairs(list) do
		local ok, gain = R.GlyphFountainOk(600, 0, candidate.x, candidate.y, 10400, 0)
		T.ok(ok and gain >= 0, candidate.kind .. ": not nearer the enemy fountain (gain " .. tostring(gain) .. ")")
	end
end)

T.test(
	"glyph escape: the pick takes the first clear untried walk, then a tree-lined one, then a blocked one",
	function()
		local R = rules()
		local candidates = {
			{ x = 1118, y = 0, kind = "lane" },
			{ x = 1000, y = 500, kind = "turn+25" },
			{ x = 1000, y = -500, kind = "turn-25" },
		}
		local walks = { lane = "blocked", ["turn+25"] = "trees", ["turn-25"] = "clear" }
		local asked = 0
		local function walkOf(candidate)
			asked = asked + 1
			return walks[candidate.kind]
		end
		local pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "turn-25", "a clear walk wins over earlier ones with trees or blocked")
		T.eq(walk, "clear", "its walk")
		walks["turn-25"] = "blocked"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "turn+25", "no clear walk: the first with a tree near the line")
		T.eq(walk, "trees", "its walk")
		walks.lane = "level"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "lane", "a walk to another height level ranks with a tree-lined one, in the list order")
		T.eq(walk, "level", "its walk")
		walks.lane = "blocked"
		walks["turn+25"] = "blocked"
		pick, walk = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "lane", "all blocked: the first, moved directly (inside the reach the spot is never held)")
		T.eq(walk, "blocked", "its walk")
		-- Lazy: it stops at the first clear walk.
		walks.lane = "clear"
		asked = 0
		pick = R.GlyphEscapePick(candidates, {}, 600, 0, walkOf)
		T.eq(pick.kind, "lane", "first clear")
		T.eq(asked, 1, "one walk checked")
	end
)

T.test("glyph escape: a walk that stalled is never picked again from that spot", function()
	local R = rules()
	local candidates = {
		{ x = 1118, y = 0, kind = "lane" },
		{ x = 1000, y = 500, kind = "turn+25" },
	}
	local function clear()
		return "clear"
	end
	-- The lane walk stalled at (600, 0): heading +x.
	local tried = { { x = 600, y = 0, dx = 1, dy = 0 } }
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 0, clear).kind, "turn+25", "the stalled heading is left out")
	T.eq(R.GlyphEscapePick(candidates, tried, 640, 10, clear).kind, "turn+25", "also a few steps from the stall spot")
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 300, clear).kind, "lane", "300 from the stall spot: a new walk")
	tried[2] = { x = 600, y = 0, dx = 400 / math.sqrt(400 ^ 2 + 500 ^ 2), dy = 500 / math.sqrt(400 ^ 2 + 500 ^ 2) }
	T.eq(R.GlyphEscapePick(candidates, tried, 600, 0, clear), nil, "both tried: nothing (the caller cycles)")
	T.ok(R.GlyphEscapeTried(tried, 600, 0, 1118, 100), "11 degrees off a tried heading: the same walk")
	T.ok(not R.GlyphEscapeTried(tried, 600, 0, 1118, -400), "38 degrees off: another walk")
	T.ok(not R.GlyphEscapeTried(nil, 600, 0, 1118, 0), "nothing tried")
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
