-- bots/lib/systems/lane_tower_rules.lua: laning next to an enemy tower and the aggro tricks' results (#71).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

T.test("tower reach: 700 from npc_units.txt plus both radii", function()
	local R = rules()
	-- Game 040: [SHy-PUSH] wait-outside-tower range=868 for a hero (700 + 168 of radii).
	T.eq(R.Reach(700, 144, 24), 868, "a hero")
	T.eq(R.Reach(nil, 144, 24), 868, "no range read: 700")
	T.eq(R.Reach(0, nil, nil), 700, "nothing read")
	T.ok(R.InZone(968, 868), "reach + 100 is still in the zone")
	T.ok(not R.InZone(969, 868), "past the margin")
end)

T.test("tower exit: game 071, Largo inside Dire's top T1 range", function()
	local R = rules()
	-- t=333: towerOnMe=false (the tower on our creeps, holders=6), hp 0.67, Phantom Assassin near.
	T.eq(R.ExitReason(false, true, 0.67, 150), "hp", "67% HP with the tower on a creep")
	-- t=347: hp 0.58.
	T.eq(R.ExitReason(false, true, 0.58, 400), "hp", "58% HP")
	T.eq(R.ExitReason(true, false, 0.95, 900), "tower-on-me", "the tower shoots the bot")
	T.eq(R.ExitReason(false, false, 0.95, 900), "tower-free", "the tower shoots nothing or a hero")
end)

T.test("tower exit: a healthy bot may stay while the tower shoots a creep and no hero reaches it", function()
	local R = rules()
	T.eq(R.ExitReason(false, true, 0.7, 201), nil, "70% HP, the nearest hero 201 past his range")
	T.eq(R.ExitReason(false, true, 0.9, 200), "hero-reach", "a hero within his range + 200")
	T.eq(R.ExitReason(false, true, 0.9, -50), "hero-reach", "a hero already in range")
	T.eq(R.ExitReason(true, false, 0.2, nil), nil, "no enemy hero near: the other laning rules decide")
end)

T.test("tower escape: retreat over evasive when hit in the zone under 60% HP", function()
	local R = rules()
	-- Game 071 t=347-353: Largo 0.58, evasive active, Phantom Assassin hitting him in the T1 range.
	T.eq(R.TowerEscape(true, false, true, 0.58, true), "start", "Largo")
	T.eq(R.TowerEscape(true, false, true, 0.58, false), nil, "not hit")
	T.eq(R.TowerEscape(true, false, true, 0.6, true), nil, "60% is not under 60%")
	T.eq(R.TowerEscape(true, false, false, 0.3, true), nil, "outside the zone: OverEvasiveDesire decides")
	T.eq(R.TowerEscape(false, true, true, 0.5, false), "hold", "held while still in the zone")
	T.eq(R.TowerEscape(false, true, false, 0.5, true), nil, "out of the zone: the hold ends")
	T.eq(R.TowerEscape(false, false, true, 0.5, true), nil, "no start outside evasive")
end)

T.test("glyph leave: outside push, walk out unless the unit inside dies first", function()
	local R = rules()
	-- Game 092: attack mode under a Glyphed T3. The deflect was skipped and push's walk-out never ran.
	T.eq(R.GlyphLeave(false, true, false, false), "leave", "in the tower, no unit to finish")
	T.eq(R.GlyphLeave(false, true, true, false), "leave", "the unit inside does not die first")
	T.eq(R.GlyphLeave(false, false, true, false), "leave", "outside, but the attack would go in")
	T.eq(R.GlyphLeave(false, true, true, true), "finish", "the unit inside dies first")
	T.eq(R.GlyphLeave(false, false, true, true), "finish", "outside, and the unit dies first")
	T.eq(R.GlyphLeave(false, false, false, false), nil, "outside, and not attacking into the tower")
	T.eq(R.GlyphLeave(true, true, true, false), nil, "push mode walks out itself")
end)

T.test("glyph leave: the walk-out never crosses the tower, and holds for the Glyph (game 100 t=700-706)", function()
	local R = rules()
	-- Sniper beyond the Dire mid T1 (tower at 0,0, him toward Dire, our fountain toward Radiant).
	local dx, dy = R.GlyphExitDir(500, 400, -7000, -6500)
	T.near(dx * dx + dy * dy, 1, 1e-9, "a unit vector")
	T.ok(dx * 500 + dy * 400 > 0, "beyond the tower: away from it, not back across")
	-- Beside the tower: away, bent toward our side but still outward.
	dx, dy = R.GlyphExitDir(500, -500, -7000, -6500)
	T.ok(dx * 500 + dy * -500 > 0, "outward")
	T.ok(dx * -7000 + dy * -6500 > 0, "toward our side")
	-- On our side: the old blend.
	dx, dy = R.GlyphExitDir(-300, -300, -7000, -6500)
	T.ok(dx < 0 and dy < 0, "on our side: home and away agree")
	dx, dy = R.GlyphExitDir(0, 0, -7000, -6500)
	T.ok(dx < 0 and dy < 0, "on the tower's centre: home")
	T.eq(R.GlyphLeaveHold(true, 366, 868), "walk", "back inside under the Glyph: walk out again")
	T.eq(R.GlyphLeaveHold(true, 1000, 868), "out", "outside: the mode acts, the hold stays")
	T.eq(R.GlyphLeaveHold(false, 366, 868), nil, "Glyph over: the hold ends")
	T.eq(R.GlyphLeaveHold(true, 2500, 868), nil, "far away: the hold ends")
end)

T.test("glyph leave: a HasModifier flicker keeps the hold until untilAt (game 108 t=1074-1076)", function()
	local R = rules()
	-- Dark Willow: glyph-leave-end why=glyph-ended while Glyph was still up, then a new leave at lower dist.
	T.ok(R.GlyphStillActive(true, nil, nil), "modifier on")
	T.ok(not R.GlyphStillActive(false, nil, nil), "modifier off, no until")
	T.ok(R.GlyphStillActive(false, 1080, 1076), "modifier off, until still ahead")
	T.ok(not R.GlyphStillActive(false, 1076, 1076), "until reached")
	T.eq(R.GlyphLeaveHold(false, 928, 868, 1080, 1076), "walk", "flicker: keep walking")
	T.eq(R.GlyphLeaveHold(false, 928, 868, 1076, 1076), nil, "until reached: end")
	T.ok(R.GlyphHoldDipped(968, 815), "DW 968 -> 815")
	T.ok(R.GlyphHoldDipped(968, 943), "25 past the peak")
	T.ok(not R.GlyphHoldDipped(968, 944), "under the dip threshold")
	T.ok(not R.GlyphHoldDipped(968, 980), "farther is not a dip")
	T.ok(not R.GlyphHoldDipped(nil, 815), "no peak yet")
	-- Game 109: Viper 978↔992 under max~1027 must not re-fire dip every think.
	T.ok(R.GlyphHoldDipBegin(false, 1027, 978), "first think under the peak")
	T.ok(R.GlyphHoldDipBegin(nil, 1027, 978), "nil was under: first")
	T.ok(not R.GlyphHoldDipBegin(true, 1027, 978), "still under: no new dip")
	T.ok(not R.GlyphHoldDipBegin(true, 1027, 992), "oscillation under peak: no new dip")
	T.ok(not R.GlyphHoldDipBegin(false, 1027, 1010), "drop under the threshold: not a dip")
	T.ok(R.GlyphHoldDipBegin(false, 1142, 1117), "Sniper 1142 -> 1117: first dip")
end)

-- The hold's dip bookkeeping as Usage.LeaveGlyphedTower runs it (ability_item_usage_generic.lua): returns the dips
-- counted and the states, for a list of dists on consecutive thinks (reach 868, the Glyph up throughout).
local function replayHold(R, startDist, dists)
	local hold = { maxDist = startDist, lastDist = startDist }
	local dips, states = 0, {}
	for _, dist in ipairs(dists) do
		local state = R.GlyphLeaveHold(true, dist, 868, nil, nil)
		local underPeak = R.GlyphHoldDipped(hold.maxDist, dist)
		local newDip = R.GlyphHoldNewDip(hold.underPeak, hold.lastDist, hold.maxDist, dist, hold.dipPeak)
		hold.underPeak = underPeak
		state = R.GlyphHoldLatch(state, underPeak, hold.dipped == true or newDip, false)
		if state == "walk" and newDip then
			dips = dips + 1
			hold.dipPeak = hold.maxDist
			hold.dipped = true
		elseif state == "out" then
			hold.underPeak = false
		end
		hold.lastDist = dist
		hold.maxDist = math.max(hold.maxDist, dist)
		states[#states + 1] = state
	end
	return dips, states
end

T.test("glyph leave: one dip per episode, not one per edge crossing (game 110 t=1955, Death Prophet)", function()
	local R = rules()
	-- Peak 995, then dist flaps across 995 - 25 = 970: the old count fired on every crossing (n=2..9 in a second).
	local dips = replayHold(R, 929, { 960, 980, 995, 962, 977, 960, 977, 959, 967, 963, 977 })
	T.eq(dips, 1, "one dip for the whole flap")
	T.ok(R.GlyphHoldNewDip(false, 977, 995, 960, nil), "first dip: no earlier one")
	T.ok(not R.GlyphHoldNewDip(false, 977, 1009, 960, 995), "peak only 14 past the last dip's: not re-armed")
	T.ok(R.GlyphHoldNewDip(false, 1020, 1020, 990, 995), "peak 25 past the last dip's: a new dip")
	T.ok(R.GlyphHoldNewDip(true, 1000, 1000, 970, nil), "a one-think drop of 25 counts while under the peak")
	T.ok(not R.GlyphHoldNewDip(false, 980, 990, 980, nil), "no drop: no dip")
end)

T.test(
	"glyph leave: a walk-out that dipped keeps the walk until the Glyph ends (game 110 t=546-553, Sniper)",
	function()
		local R = rules()
		T.eq(R.GlyphHoldLatch("out", false, false, false), "out", "no dip yet: the mode acts")
		T.eq(R.GlyphHoldLatch("out", true, false, false), "walk", "under the peak")
		T.eq(R.GlyphHoldLatch("out", false, true, false), "walk", "dipped once: the hold keeps the walk")
		T.eq(R.GlyphHoldLatch("out", false, true, true), "out", "retreating at the goal: the retreat acts")
		T.eq(R.GlyphHoldLatch("out", true, true, true), "walk", "back under the peak: the walk again")
		T.eq(R.GlyphHoldLatch(nil, true, true, false), nil, "Glyph over: the hold ends")
		T.eq(R.GlyphHoldLatch("walk", false, false, false), "walk")
		-- Sniper's laning mode walked him in each time he got out: past the first dip, every later think is a walk.
		local dips, states = replayHold(R, 867, { 1000, 1160, 1132, 1160, 1190, 1200, 1200, 1200 })
		T.eq(dips, 1, "one dip")
		for i = 3, #states do
			T.eq(states[i], "walk", "think " .. i .. " after the dip")
		end
		T.eq(states[2], "out", "before the dip the mode had the bot")
	end
)

T.test("glyph leave: repath once per second, stand at the goal", function()
	local R = rules()
	T.ok(R.GlyphHoldRepathDue(nil, 1955), "first repath")
	T.ok(not R.GlyphHoldRepathDue(1955, 1955.5), "half a second later: wait")
	T.ok(R.GlyphHoldRepathDue(1955, 1956), "a second later")
	T.ok(not R.GlyphHoldRepathDue(1955, nil))
	T.ok(R.GlyphHoldAtGoal(true, 80), "dipped, at the goal")
	T.ok(not R.GlyphHoldAtGoal(true, 150), "dipped, still walking")
	T.ok(not R.GlyphHoldAtGoal(false, 10), "not dipped: the stall check stays")
	T.ok(not R.GlyphHoldAtGoal(true, nil), "no goal yet")
end)

T.test("glyph leave: a retreat let go at the goal stays let go while it retreats", function()
	local R = rules()
	-- Think by think for a dipped walk-out of a retreating hero: { goal distance, under the peak }.
	local thinks = { { 80, false }, { 150, false }, { 400, false }, { 600, true }, { 700, false } }
	local want = { "out", "out", "out", "walk", "out" }
	local released = false
	for i, think in ipairs(thinks) do
		local atGoal = R.GlyphHoldAtGoal(true, think[1])
		released = R.GlyphHoldRelease(released, atGoal, true)
		T.eq(R.GlyphHoldLatch("out", think[2], true, released), want[i], "think " .. i)
	end
	T.ok(released, "still retreating: still let go")
	T.ok(not R.GlyphHoldRelease(true, false, false), "retreat over: the hold walks again")
	T.ok(not R.GlyphHoldRelease(false, false, true), "retreating, not at the goal yet: no release")
	T.ok(not R.GlyphHoldRelease(false, true, false), "at the goal, not retreating: stands there")
end)

T.test("glyph leave: the walk-out goes back down the lane, not into their jungle (game 106 t=992-996)", function()
	local R = rules()
	-- Earth Spirit south-west of the Dire top T2 (-129,6016) at -303,5769; the lane point toward Radiant lies west,
	-- Radiant's fountain (about -7000,-6500) south-south-west.
	local fx, fy = -6871, -12516
	local gx, gy, kind = R.GlyphHomeGoal(-174, -247, -1171, 34, fx, fy, 1118)
	T.eq(kind, "lane", "on our side: the lane point")
	T.near(gx, -1171, 1e-9, "x")
	T.near(gy, 34, 1e-9, "y")
	-- A lane point nearer than the radius is pushed out to it.
	gx, gy, kind = R.GlyphHomeGoal(-174, -247, -500, 0, fx, fy, 1118)
	T.eq(kind, "lane")
	T.near(gx, -1118, 1e-9, "x at the radius")
	T.near(gy, 0, 1e-9, "y on the lane")
	-- Beyond the tower (toward Dire): the old fountain bend, away from it, never back across.
	gx, gy, kind = R.GlyphHomeGoal(400, 0, -1171, 34, fx, fy, 1118)
	T.eq(kind, "fountain")
	T.ok(gx * 400 > 0, "outward")
	T.near(math.sqrt(gx * gx + gy * gy), 1118, 1e-6, "at the radius")
	-- Off to the side (south of the tower, at 800): the walk to the lane point would cut back through the reach.
	gx, gy, kind = R.GlyphHomeGoal(0, -800, -1171, 34, fx, fy, 1118)
	T.eq(kind, "fountain", "the chord to the lane point comes closer: fountain bend")
	T.ok(gy * -800 > 0, "outward")
	-- No lane point (a base tower): the old fountain bend.
	gx, gy, kind = R.GlyphHomeGoal(-174, -247, nil, nil, fx, fy, 1118)
	T.eq(kind, "fountain")
	T.near(math.sqrt(gx * gx + gy * gy), 1118, 1e-6, "at the radius")
end)

T.test(
	"glyph leave: no clear way straight out: along the lane, not into the trees (test game on 63eb5ea 39:45)",
	function()
		local R = rules()
		-- Dire bottom T2 at about 6400,384, reach 868. Winter Wyvern at 6019,431 (west of it, the jungle trees behind her);
		-- the lane toward Radiant runs south.
		local exitLen, minDist = R.GlyphWalkExit(-381, 47, 0, -1118, 868)
		T.near(exitLen, 958.5, 1, "Wyvern: the lane walk leaves the reach after about 958")
		T.near(minDist, 347.5, 1, "the chord dips from 384 to about 348")
		exitLen, minDist = R.GlyphWalkExit(-381, 47, -1118, 0, 868)
		T.near(exitLen, 487.8, 1, "straight away: 488 to the edge (but into the trees)")
		T.near(minDist, 383.9, 1, "never nearer than she is")
		exitLen = R.GlyphWalkExit(-381, 47, -500, 0, 868)
		T.eq(exitLen, nil, "a goal inside the reach never leaves it")
		exitLen, minDist = R.GlyphWalkExit(-1000, 0, -1200, 0, 868)
		T.eq(exitLen, 0, "a walk never inside the reach")
		T.near(minDist, 1000, 1e-6)

		local pick = R.GlyphLaneFallback(-381, 47, { { x = 0, y = -1118, kind = "lane", clear = true } }, 868)
		T.ok(pick ~= nil, "Wyvern: the lane point")
		T.eq(pick.kind, "lane")
		T.near(pick.exitLen, 958.5, 1)
		T.near(pick.minDist, 347.5, 1)
		pick = R.GlyphLaneFallback(-381, 47, {
			{ x = -200, y = -1100, kind = "lane", clear = false },
			{ x = 0, y = -1118, kind = "lane", clear = true },
		}, 868)
		T.eq(pick.x, 0, "a clear straight walk beats a shorter one that needs a path")
		T.ok(pick.clear)
		pick = R.GlyphLaneFallback(-381, 47, {
			{ x = 0, y = -1118, kind = "lane", clear = true },
			{ x = 0, y = -1518, kind = "lane", clear = true },
		}, 868)
		T.eq(pick.y, -1518, "both clear: the one out of the reach sooner (926 against 958)")
		pick = R.GlyphLaneFallback(-381, 47, { { x = -200, y = -1100, kind = "lane", clear = false } }, 868)
		T.ok(pick ~= nil and pick.clear == false, "nothing clear: the lane point by a pathed move")
		-- Death Prophet at 5988,699 (519 out): the chord dips to about 309, still well clear of the tower's body.
		pick = R.GlyphLaneFallback(-412, 315, { { x = 0, y = -1118, kind = "lane", clear = true } }, 868)
		T.ok(pick ~= nil, "Death Prophet: the lane point")
		T.near(pick.minDist, 308.9, 1)
		-- Viper at 928, already past the reach: the lane chord would take him back in to about 714. He stays.
		local why
		pick, why = R.GlyphLaneFallback(-928, 0, { { x = 0, y = -1118, kind = "lane", clear = true } }, 868)
		T.eq(pick, nil, "Viper: no walk back into the reach")
		T.eq(why, "stay")
		pick = R.GlyphLaneFallback(-1000, 0, { { x = -1200, y = 0, kind = "lane", clear = true } }, 868)
		T.ok(pick ~= nil and pick.exitLen == 0, "past the reach: a walk that stays past it")
		-- Beyond the tower (on their side): the lane point lies across the tower.
		pick, why = R.GlyphLaneFallback(0, 500, { { x = 0, y = -1118, kind = "lane", clear = true } }, 868)
		T.eq(pick, nil, "no walk through the tower")
		T.eq(why, "none", "inside the reach: the caller keeps its old goal")
		pick, why = R.GlyphLaneFallback(-381, 47, { { x = -500, y = 0, kind = "lane", clear = true } }, 868)
		T.eq(pick, nil, "a goal inside the reach")
		T.eq(why, "none")
		pick, why = R.GlyphLaneFallback(-381, 47, nil, 868)
		T.eq(pick, nil, "no lane point (a base tower)")
		T.eq(why, "none")

		-- On the lane walk, a dip no deeper than the chord's own closest point is the walk, not a walk back in.
		T.ok(R.GlyphFallbackDip(347.5, 330), "Wyvern on the chord at 330")
		T.ok(not R.GlyphFallbackDip(347.5, 300), "deeper than the chord: a real dip")
		T.ok(not R.GlyphFallbackDip(nil, 300), "no lane walk")
		T.ok(not R.GlyphFallbackDip(347.5, 600, true), "once past the reach, a fall is a real one")
	end
)

T.test(
	"glyph leave: away from the enemy fountain, never nearer it (maintainer 2026-12-12, games 106 and 128)",
	function()
		local R = rules()
		-- Game 128: Dire bottom T2 at about 6400,384; Dire fountain 6928,6372 (map_info.lua), so 528,5988 from the tower.
		local ex, ey = 528, 5988
		local fx, fy = R.GlyphFountainAwayGoal(-381, 47, ex, ey, 1118)
		T.near(fx, -538.1, 1, "Wyvern: the ray away from their fountain runs south, down the lane")
		T.near(fy, -980.0, 1)
		local fx2, fy2 = R.GlyphFountainAwayGoal(-381, 47, ex, ey, 1518)
		T.near(fx2, -601.4, 1)
		T.near(fy2, -1393.8, 1)
		T.eq(R.GlyphFountainAwayGoal(-381, 47, nil, nil, 1118), nil, "no fountain")
		T.eq(R.GlyphFountainAwayGoal(1500, 0, -10000, 0, 1118), nil, "already past that radius, moving away")

		local function check(name, ax, ay, pick)
			T.ok(pick ~= nil, name .. ": a pick")
			local gain = R.GlyphFountainGain(ax, ay, pick.x, pick.y, ex, ey)
			T.ok(gain >= -R.GLYPH_FOUNTAIN_SLACK, name .. ": not nearer their fountain")
		end
		-- Wyvern: both rays leave the reach after about 767 (the lane point 958); the farther ray gains more.
		local pick = R.GlyphLaneFallback(-381, 47, {
			{ x = 0, y = -1118, kind = "lane", clear = true },
			{ x = fx, y = fy, kind = "fountain-away", clear = true },
			{ x = fx2, y = fy2, kind = "fountain-away", clear = true },
		}, 868, ex, ey)
		T.eq(pick.kind, "fountain-away", "Wyvern: away from their fountain")
		T.near(pick.exitLen, 767.4, 1)
		T.near(pick.y, -1393.8, 1, "the tie goes to the larger gain")
		T.near(pick.gain, 1457.5, 1)
		check("Wyvern", -381, 47, pick)
		-- Death Prophet: the ray leaves after about 981, the lane point after 1228.
		local dx, dy = R.GlyphFountainAwayGoal(-412, 315, ex, ey, 1118)
		pick = R.GlyphLaneFallback(-412, 315, {
			{ x = 0, y = -1118, kind = "lane", clear = true },
			{ x = dx, y = dy, kind = "fountain-away", clear = true },
		}, 868, ex, ey)
		T.eq(pick.kind, "fountain-away", "Death Prophet")
		T.near(pick.exitLen, 980.8, 1)
		check("Death Prophet", -412, 315, pick)
		-- Viper at 5548,353 (853 out): the ray is out of the reach after about 54.
		local vx, vy = R.GlyphFountainAwayGoal(-852, -31, ex, ey, 1118)
		pick = R.GlyphLaneFallback(-852, -31, {
			{ x = 0, y = -1118, kind = "lane", clear = true },
			{ x = vx, y = vy, kind = "fountain-away", clear = true },
		}, 868, ex, ey)
		T.eq(pick.kind, "fountain-away", "Viper")
		T.near(pick.exitLen, 53.7, 1)
		check("Viper", -852, -31, pick)
		-- A clear walk toward their fountain (north of the tower) fails the guard; nothing else: the caller's fallback.
		local why
		pick, why = R.GlyphLaneFallback(-381, 47, { { x = 0, y = 1118, kind = "lane", clear = true } }, 868, ex, ey)
		T.eq(pick, nil, "no goal nearer their fountain")
		T.eq(why, "none")
		-- clearOnly: a walk that needs a path does not count, and nothing is no stay.
		pick, why =
			R.GlyphLaneFallback(-928, 0, { { x = -200, y = -1100, kind = "lane", clear = false } }, 868, ex, ey, true)
		T.eq(pick, nil, "clear walks only")
		-- Beyond the tower (their side, 566 out): the ray toward our side passes the tower at about 391, a dip of 175.
		local bx, by = R.GlyphFountainAwayGoal(400, 400, ex, ey, 1118)
		pick = R.GlyphLaneFallback(
			400,
			400,
			{ { x = bx, y = by, kind = "fountain-away", clear = true } },
			868,
			ex,
			ey,
			true
		)
		T.eq(pick, nil, "first pass: not walked back past the tower (game 100)")
		pick = R.GlyphLaneFallback(400, 400, { { x = bx, y = by, kind = "fountain-away", clear = true } }, 868, ex, ey)
		T.ok(pick ~= nil and pick.minDist > 250, "after the ring goals: allowed, clear of the tower's body")

		-- Game 106: Dire top T2 at about -129,6016, Dire fountain 7057,356 from it. Earth Spirit at -303,5769 walked to
		-- 163,5238 (move=away) and died there, about 397 nearer their fountain.
		local tx, ty = 7057, 356
		local ok, gain = R.GlyphFountainOk(-174, -247, 292, -778, tx, ty)
		T.ok(not ok, "Earth Spirit's away goal is refused")
		T.near(gain, -396.7, 1)
		local rx, ry = R.GlyphFountainAwayGoal(-174, -247, tx, ty, 1118)
		T.near(rx, -1070.7, 1, "the ray runs west, down the top lane")
		T.near(ry, -321.8, 1)
		pick = R.GlyphLaneFallback(-174, -247, {
			{ x = 292, y = -778, kind = "lane", clear = true },
			{ x = -1171, y = 34, kind = "lane", clear = true },
			{ x = rx, y = ry, kind = "fountain-away", clear = true },
		}, 868, tx, ty)
		T.eq(pick.kind, "fountain-away", "out of the reach after 643 against the lane point's 719")
		T.ok(R.GlyphFountainGain(-174, -247, pick.x, pick.y, tx, ty) > 0, "farther from their fountain")
		-- The slack: a lane that runs sideways near the tower may lose up to 100.
		T.ok(R.GlyphFountainOk(0, 0, 0, 50, 0, 1000), "50 nearer: allowed")
		T.ok(not R.GlyphFountainOk(0, 0, 0, 150, 0, 1000), "150 nearer: refused")
		T.ok(R.GlyphFountainOk(0, 0, 0, 150, nil, nil), "no fountain: no guard")
	end
)

T.test("glyph leave: a stalled walk-out goes straight away, then with no path (game 104 t=949-952)", function()
	local R = rules()
	-- Death Prophet held at 725 of 868 for 3 s without moving.
	local progress = {}
	T.ok(not R.GlyphHoldStalled(progress, 725, 949.0), "the first check starts the window")
	T.ok(not R.GlyphHoldStalled(progress, 725, 949.5), "half a second: too early to tell")
	T.ok(R.GlyphHoldStalled(progress, 730, 950.0), "1 s, 5 gained: stalled")
	T.ok(not R.GlyphHoldStalled(progress, 735, 950.5), "a new window")
	T.ok(R.GlyphHoldStalled(progress, 740, 951.0), "stalled again")
	T.ok(not R.GlyphHoldStalled(progress, 800, 951.5), "walking")
	T.ok(not R.GlyphHoldStalled(progress, 900, 952.0), "100 gained in 1 s: not stalled")
	T.ok(not R.GlyphHoldStalled(progress, 900, 955.0), "a 3 s gap (a stun) starts a new window")
	T.ok(not R.GlyphHoldStalled(nil, 900, 955.0), "no progress table")
	T.eq(R.GlyphHoldMove(nil), "path", "no stall: the stand-off spot")
	T.eq(R.GlyphHoldMove(0), "path", "no stall")
	T.eq(R.GlyphHoldMove(1), "away", "first stall: a path straight away")
	T.eq(R.GlyphHoldMove(2), "direct", "second stall: straight away, no path")
	T.eq(R.GlyphHoldMove(5), "direct", "later stalls")
	-- The push's wait had repaths n=1 stalled, n=2 tower-hit, n=3 stalled before her retreat's walk-out.
	T.eq(R.GlyphHoldSeed(true, 3), 2, "Death Prophet: straight away with no path at once")
	T.eq(R.GlyphHoldSeed(true, 1), 1, "one stalled repath: a path straight away")
	T.eq(R.GlyphHoldSeed(false, 3), 0, "the push's exit never stalled")
	T.eq(R.GlyphHoldSeed(nil, nil), 0, "no push wait")
end)

T.test("glyph leave: a push keeps the walk-out only under 40% HP (game 104 t=947, Earth Spirit at 0.29)", function()
	local R = rules()
	T.ok(R.GlyphHoldKeepInPush(0.29, 900, 868, false, false), "Earth Spirit under 40%")
	T.ok(not R.GlyphHoldKeepInPush(0.4, 900, 868, false, false), "40% is not under 40%")
	T.ok(not R.GlyphHoldKeepInPush(0.76, 900, 868, false, false), "healthy: the push walks out itself")
	T.ok(not R.GlyphHoldKeepInPush(nil, 900, 868, false, false), "unknown HP")
	-- Game 111: keep while never past the reach, and while a latched walk-out is under its peak.
	T.ok(R.GlyphHoldClear(900, 868), "maxDist past reach")
	T.ok(not R.GlyphHoldClear(706, 868), "Earth Spirit t=2698 maxDist still inside")
	T.ok(R.GlyphHoldKeepInPush(0.55, 706, 868, false, false), "not clear yet: keep in push")
	T.ok(R.GlyphHoldKeepInPush(0.93, 999, 868, true, true), "latched under peak: keep (ES t=1154)")
	T.ok(not R.GlyphHoldKeepInPush(0.93, 999, 868, false, true), "latched but past the peak: push may end")
end)

T.test("glyph leave: no cast yield after latch while under the peak or inside the reach (game 111)", function()
	local R = rules()
	T.ok(not R.GlyphHoldCastYield(true, true, 1095, 868), "latched under peak")
	T.ok(not R.GlyphHoldCastYield(true, false, 461, 868), "latched inside the reach (Huskar 461)")
	T.ok(R.GlyphHoldCastYield(true, false, 1095, 868), "latched, outside, not under peak: cast may finish")
	T.ok(R.GlyphHoldCastYield(false, false, 700, 868), "not latched: cast may finish")
	T.ok(R.GlyphHoldRefreshDirect(true, true, 999, 813), "latched fall under peak: re-aim (ES 999→813)")
	T.ok(R.GlyphHoldRefreshDirect(true, false, 741, 461), "latched one-think drop of 25+: re-aim")
	T.ok(not R.GlyphHoldRefreshDirect(true, true, 813, 850), "recovering under peak: keep the goal")
	T.ok(not R.GlyphHoldRefreshDirect(false, true, 999, 813), "not latched: no refresh")
end)

T.test("glyph leave: dies first only when both times are known and the target's is shorter", function()
	local R = rules()
	T.eq(R.SecondsUntilDead(200, 100), 2, "200 health at 100 damage a second")
	T.eq(R.SecondsUntilDead(0, 100), 0, "already dead")
	T.eq(R.SecondsUntilDead(200, 0), math.huge, "no damage: does not die")
	T.eq(R.SecondsUntilDead(200, -5), math.huge, "healing is not a death")
	T.eq(R.SecondsUntilDead(200, nil), nil, "unknown damage")
	T.eq(R.SecondsUntilDead(nil, 100), nil, "unknown health")
	T.ok(R.DiesFirst(1, 3), "target in 1s, bot in 3s")
	T.ok(not R.DiesFirst(3, 1), "the bot dies first")
	T.ok(not R.DiesFirst(2, 2), "the same time is not first")
	T.ok(not R.DiesFirst(nil, 1), "unknown target time")
	T.ok(not R.DiesFirst(1, nil), "unknown bot time")
	T.ok(R.DiesFirst(1, math.huge), "the bot does not die to the tower")
	T.ok(not R.DiesFirst(math.huge, math.huge), "neither dies")
end)

T.test("glyph leave: damage per second divides by seconds per attack, not times attack speed (892011c1)", function()
	local R = rules()
	-- GetAttackSpeed is a multiplier (docs/BOT_API_RUNTIME.md): 150 damage, one hit every 0.9 s is 166.7 a second.
	T.near(R.AttackDamagePerSecond(150, 0.9, R.TOWER_ATTACK_INTERVAL_MIN), 150 / 0.9, 1e-6, "one hit per interval")
	T.near(R.AttackDamagePerSecond(150, 0.2, R.TOWER_ATTACK_INTERVAL_MIN), 300, 1e-6, "a tower interval floors at 0.5")
	T.near(R.AttackDamagePerSecond(60, 0.25, R.HERO_ATTACK_INTERVAL_MIN), 240, 1e-6, "a fast hero is not floored")
	T.eq(R.AttackDamagePerSecond(nil, 1, 0.5), nil, "unknown damage")
	T.eq(R.AttackDamagePerSecond(150, nil, 0.5), nil, "unknown interval")
	T.eq(R.AttackDamagePerSecond(150, 0, 0.5), nil, "a zero interval is a bad read")
	T.eq(R.AttackDamagePerSecond(0, 1, 0.5), nil, "no damage")
end)

T.test("glyph leave: the target is not its own enemy hero (cursor review)", function()
	local R = rules()
	local target, other = { name = "target" }, { name = "other" }
	T.eq(R.OtherHeroes({ target }, target), 0, "a hero target alone: no other hero")
	T.eq(R.OtherHeroes({ target, other }, target), 1, "one more hero")
	T.eq(R.OtherHeroes({ other }, { name = "creep" }), 1, "a creep target: every hero counts")
	T.eq(R.OtherHeroes(nil, target), 0, "no list")
	-- A 50-HP hero under the Glyph, the bot's 100 damage a second, the tower kills the bot in 5 s: finish.
	T.ok(R.GlyphFinish(false, R.OtherHeroes({ target }, target), 0.5, 5), "finish the lone hero")
	T.ok(not R.GlyphFinish(false, R.OtherHeroes({ target, other }, target), 0.5, 5), "another hero is near: leave")
end)

T.test("glyph leave: finish only inside the 2 s window and before the bot", function()
	local R = rules()
	T.eq(R.GLYPH_KILL_WINDOW, 2, "the window")
	T.ok(R.GlyphFinish(false, 0, 2, 5), "dead in exactly 2 s")
	T.ok(not R.GlyphFinish(false, 0, 2.1, 5), "a kill slower than 2 s: the bot eats the shots")
	T.ok(not R.GlyphFinish(false, 0, 1, 0.8), "the bot dies first")
	T.ok(not R.GlyphFinish(true, 0, 0.5, 5), "a Glyphed target is invulnerable")
	T.ok(not R.GlyphFinish(false, 0, nil, 5), "unknown kill time")
	T.ok(not R.GlyphFinish(false, 0, 1, nil), "unknown bot time")
	T.ok(R.GlyphFinish(false, nil, 1, math.huge), "no count given, the tower cannot kill the bot")
end)

T.test("glyph leave: items and escape spells run after the walk-out move in retreat or under 40% HP", function()
	local R = rules()
	T.ok(R.GlyphLeaveEscape(true, 0.9, 900, 868), "retreat mode past the reach")
	T.ok(R.GlyphLeaveEscape(false, 0.39, 900, 868), "low HP in any mode past the reach")
	T.ok(not R.GlyphLeaveEscape(false, 0.4, 900, 868), "40% is not under 40%")
	T.ok(not R.GlyphLeaveEscape(false, nil, 900, 868), "unknown HP outside retreat")
	T.ok(not R.GlyphLeaveEscape(true, 0.56, 683, 868), "inside the reach: no escape yield (ES t=2696)")
	T.ok(not R.GlyphLeaveEscape(false, 0.3, 700, 868), "low HP still inside: walk first")
end)

T.test("tower-deflect result: every attempt ends in one of four results", function()
	local R = rules()
	T.eq(R.DeflectResult(true, true, 500, 868, true), "died", "died first")
	T.eq(R.DeflectResult(false, false, 0, 0, false), "left-range", "the tower is gone")
	T.eq(R.DeflectResult(false, true, 900, 868, true), "left-range", "out of reach")
	T.eq(R.DeflectResult(false, true, 600, 868, true), "still-on-me", "still the target")
	T.eq(R.DeflectResult(false, true, 600, 868, false), "switched", "the tower changed target")
end)

T.test("tower-deflect creep pick: never a siege creep, lower HP then nearer (#12, maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectCreepKind("npc_dota_goodguys_siege"), "siege")
	T.eq(R.DeflectCreepKind("npc_dota_creep_badguys_ranged"), "ranged")
	T.eq(R.DeflectCreepKind("npc_dota_creep_badguys_melee"), "melee")
	T.eq(R.DeflectCreepKind("npc_dota_creep_goodguys_flagbearer"), "flag")
	-- A siege creep is never clicked: with only siege there the tower takes the hero again (games 114-115).
	T.eq(R.DeflectClickable("siege"), false, "siege: never the click target")
	T.eq(R.DeflectClickable("melee"), true, "melee")
	T.eq(R.DeflectClickable("ranged"), true, "ranged")
	T.eq(R.DeflectClickable("flag"), true, "flagbearer")
	T.eq(R.DeflectClickable(nil), false, "no kind")
	T.eq(R.DEFLECT_KIND_RANK, nil, "siege-first rank removed")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 400, "melee", 0.2, 100), false, "siege never beats a melee")
	T.eq(R.BetterDeflectCreep("siege", 0.1, 50, "melee", 0.9, 400), false, "not even a low-HP near siege")
	T.eq(R.BetterDeflectCreep("melee", 0.9, 400, nil, nil, nil), true, "first allowed candidate")
	T.eq(R.BetterDeflectCreep("melee", 0.3, 200, "melee", 0.5, 100), true, "lower HP")
	T.eq(R.BetterDeflectCreep("ranged", 0.5, 150, "ranged", 0.5, 300), true, "nearer on a tie")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 500, nil, nil, nil), false, "a lone siege is no candidate")
	T.eq(R.DeflectExitDistance(868), 868 + R.EXIT_MARGIN + R.EXIT_STEP, "stand-off past the zone")
	T.eq(R.DeflectWalkHold(900, 868, 10, 13), true, "still in zone: keep walking")
	-- Live game 2026-12-19 (Puck, Dire top T2): the walk ends past the exit distance (1118), not the margin (968).
	T.eq(R.DeflectWalkHold(974, 868, 10, 13), true, "past the margin, short of the exit: keep walking")
	T.eq(R.DeflectWalkHold(1118, 868, 10, 13), true, "on the exit distance: keep walking")
	T.eq(R.DeflectWalkHold(1119, 868, 10, 13), false, "past the exit: done")
	T.eq(R.DeflectWalkHold(500, 868, 14, 13), false, "hold timed out")
	-- Game 109: sniper/DW dipped after result=switched; keep the hold while under the peak.
	T.eq(R.DeflectWalkHold(940, 868, 10, 13, 980), true, "dipped under peak: keep walking")
	T.eq(R.DeflectWalkHold(1130, 868, 10, 13, 1140), false, "past the exit, not dipped enough")
	T.eq(R.DeflectWalkHold(1130, 868, 10, 13, 1160), true, "past the exit but dipped under the peak: keep walking")
	-- Walk out only when 0–1 ally creeps remain under the tower (maintainer, 2026-12-04).
	T.eq(R.DeflectWalkReady(0), true, "no creeps: walk")
	T.eq(R.DeflectWalkReady(1), true, "one creep: walk")
	T.eq(R.DeflectWalkReady(2), false, "two creeps: stay")
	T.eq(R.DeflectWalkReady(5), false, "wave still tanks")
	T.eq(R.DEFLECT_WALK_MAX_CREEPS, 1)
end)

T.test("tower-deflect gate: any HP and mode, kept guards (maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectGate(100, nil, nil, false), nil, "never deflected: go")
	T.eq(R.DeflectGate(100, 99, nil, false), "repeat", "1s after the last order")
	T.eq(R.DeflectGate(100, 100 - R.DEFLECT_REPEAT, nil, false), nil, "repeat window over")
	T.eq(R.DeflectGate(100, nil, nil, true), "tower-exit", "laning tower-exit walk runs")
	-- Game 034 Phoenix: no re-order every 2s after a deflect that left the tower on him.
	T.eq(R.DeflectGate(100, 95, 97, false), "failed", "3s after a still-on-me")
	T.eq(R.DeflectGate(100, 90, 100 - R.DEFLECT_FAIL_WAIT, false), nil, "fail wait over")
	T.eq(R.DEFLECT_FAIL_WAIT, 6)
end)

T.test("tower-deflect candidates: any creep in the tower's reach, whatever the bot's attack range", function()
	local R = rules()
	T.eq(R.DeflectCandidate(800, 860), true, "inside the tower's reach")
	T.eq(R.DeflectCandidate(900, 860), false, "outside the tower's reach")
	T.eq(R.DeflectCandidate(nil, 860), false, "no distance")
	-- A far melee creep in the tower's reach is clicked; a siege creep is not.
	T.eq(R.BetterDeflectCreep("melee", 1.0, 600, nil, nil, nil), true, "far melee creep")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 100, "melee", 1.0, 600), false, "near siege loses")
end)

T.test("tower-deflect skip: only siege creeps or none back the bot off (maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectSkipWhy(1, 0), nil, "a lane creep to click")
	T.eq(R.DeflectSkipWhy(2, 1), nil, "lane creeps beside a siege: click a lane creep")
	T.eq(R.DeflectSkipWhy(0, 1), "siege-only", "only a siege creep tanks there")
	T.eq(R.DeflectSkipWhy(0, 0), "no-creep", "no creep at all")
	T.eq(R.DeflectSkipWhy(nil, nil), "no-creep", "no counts")
end)

T.test("tower-deflect result newTarget= kinds", function()
	local R = rules()
	T.eq(R.DeflectTargetKind(nil, false), "none", "no target")
	T.eq(R.DeflectTargetKind("npc_dota_hero_viper", true), "hero")
	T.eq(R.DeflectTargetKind("npc_dota_goodguys_siege", false), "siege")
	T.eq(R.DeflectTargetKind("npc_dota_badguys_siege_upgraded", false), "siege")
	T.eq(R.DeflectTargetKind("npc_dota_creep_goodguys_melee", false), "melee")
	T.eq(R.DeflectTargetKind("npc_dota_creep_badguys_melee_upgraded", false), "melee")
	T.eq(R.DeflectTargetKind("npc_dota_creep_badguys_ranged", false), "ranged")
	T.eq(R.DeflectTargetKind("npc_dota_creep_goodguys_flagbearer", false), "flag")
	T.eq(R.DeflectTargetKind("npc_dota_neutral_kobold", false), "other", "a neutral")
	T.eq(R.DeflectTargetKind("npc_dota_venomancer_plague_ward_1", false), "other", "a summon")
	T.eq(R.DeflectTargetKind("", false), "other", "name not read")
end)

T.test("tower-deflect stop-chase: stop walking to an out-of-range creep after the order", function()
	local R = rules()
	-- Game 111: stop by timer + out-of-range distance (GetAttackTarget never showed the creep).
	T.eq(R.DeflectStopChase(0.05, 600, 150), false, "too early")
	T.eq(R.DeflectStopChase(0.2, 600, 150), true, "melee walking to a far creep")
	T.eq(R.DeflectStopChase(0.2, 180, 150), false, "within range + 50: no walk")
	T.eq(R.DeflectStopChase(0.2, nil, 150), false, "no distance")
	T.eq(R.DeflectInRange(180, 150), true, "within range + 50")
	T.eq(R.DeflectInRange(600, 150), false, "out of range")
	T.eq(R.DeflectOldGate(0.5, false), "blocked", "under 60% HP")
	T.eq(R.DeflectOldGate(0.9, true), "blocked", "retreating")
	T.eq(R.DeflectOldGate(0.9, false), "open", "healthy, not retreating")
end)

T.test("tower-deflect walk-out: backup walks out whatever the creep count", function()
	local R = rules()
	T.eq(R.DeflectBackupCount({ [3] = true }, { 3 }), 0, "same hero as at the deflect")
	T.eq(R.DeflectBackupCount({ [3] = true }, { 3, 7 }), 1, "one new hero")
	T.eq(R.DeflectBackupCount(nil, { 7, 8 }), 2, "no snapshot: every hero is new")
	T.eq(R.DeflectBackupCount({}, nil), 0, "nobody near")
	T.eq(R.DeflectWalkWhy(4, 1, 1), "backup", "backup with the wave still tanking")
	T.eq(R.DeflectWalkWhy(1, 1, 0), "creeps", "one creep left")
	T.eq(R.DeflectWalkWhy(3, 2, 0), nil, "wave tanks, no backup: stay")
	T.eq(R.DeflectWalkWhy(3, R.DEFLECT_WALK_CREEP_WAIT, 0), "creeps-timeout", "waited too long")
	T.eq(R.DEFLECT_BACKUP_RADIUS, 1200)
end)

T.test("tower-deflect walk-out yields to escape items in retreat, a channel or under 40% HP", function()
	local R = rules()
	T.eq(R.DeflectWalkYield(true, 0.9), "retreat", "retreat mode at any HP")
	T.eq(R.DeflectWalkYield(false, 0.3), "low-hp", "under 40% HP")
	T.eq(R.DeflectWalkYield(false, 0.4), nil, "40% HP: keep walking")
	T.eq(R.DeflectWalkYield(false, nil), nil, "no HP read")
	T.eq(R.DeflectWalkYield(false, 0.9, true), "channel", "a channel (TP out) is not cancelled")
	T.eq(R.DeflectWalkYield(true, 0.9, true), "retreat", "retreat first")
	T.eq(R.DeflectWalkYield(false, 0.9, false), nil, "not channelling")
	T.eq(R.DEFLECT_WALK_ESCAPE_HP, 0.4)
end)

T.test("pull bait: the nearest hero within 1000, else none", function()
	local R = rules()
	-- Game 071: Undying's bait (Puck) was 7800-8200 away in every pull.
	T.eq(R.PickBait({ 7947, 900, 640 }), 3, "nearest near one")
	T.eq(R.PickBait({ 1000, 7947 }), 1, "1000 counts as near")
	T.eq(R.PickBait({ 15048, 8178 }), nil, "no near one: no pull (game 109: 0 of 7 far baits turned a creep)")
	T.eq(R.PickBait({}), nil, "none visible")
	T.eq(R.PickBait(nil), nil, "no list")
end)

T.test("pull range: each creep's own acquisition range less the pad", function()
	local R = rules()
	T.ok(R.InPullRange("melee", 450), "melee at 450")
	T.eq(R.InPullRange("melee", 470), false, "melee past 500 - 50")
	T.ok(R.InPullRange("ranged", 540), "ranged at 540")
	T.eq(R.InPullRange("ranged", 560), false, "ranged past 600 - 50")
	T.ok(R.InPullRange("siege", 700), "siege at 700")
	T.eq(R.InPullRange("melee", nil), false, "no distance")
end)

T.test("creep-aggro step: acquisition ranges from npc_units.txt", function()
	local R = rules()
	T.eq(R.AggroAcquire("melee"), 500, "melee lane creep")
	T.eq(R.AggroAcquire("flag"), 500, "flagbearer")
	T.eq(R.AggroAcquire("ranged"), 600, "ranged lane creep")
	T.eq(R.AggroAcquire("siege"), 800, "siege creep")
	T.eq(R.AggroAcquire(nil), 600, "unknown: as ranged")
end)

T.test("creep-aggro step: starts on creep aggro, not on deliberate aggro", function()
	local R = rules()
	-- Game 100 t=241-266: Dark Willow hit by Dire's lane creeps, no harass-and-reset or pull running.
	T.eq(R.AggroStepStart("attackers", false), true, "2+ creeps on the bot")
	T.eq(R.AggroStepStart("damage", false), true, "one creep taking 15% in 3s")
	T.eq(R.AggroStepStart(nil, false), false, "no aggro")
	T.eq(R.AggroStepStart("attackers", true), false, "harass-and-reset / aggro pull steps back on its own")
end)

-- Our tower to the west; two melee creeps and a ranged creep to the east hit the bot.
local function willowAttackers()
	return {
		{ x = 100, y = 0, acquire = 500 },
		{ x = 120, y = 50, acquire = 500 },
		{ x = 450, y = 0, acquire = 600 },
	}
end

T.test(
	"creep-aggro step: game 100 Dark Willow, no enemy hero near: toward our tower, out of acquisition range",
	function()
		local R = rules()
		local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = -3000, y = 0 }, willowAttackers(), {})
		T.eq(spot.to, "tower", "toward our tower")
		-- The melee creep at (100, 0) needs 500 + 50: the spot at x = -450.
		T.eq(spot.step, 450, "shortest step past every acquisition range")
		T.near(spot.x, -450, 0.01, "x")
		T.near(spot.y, 0, 0.01, "y")
		T.ok(spot.cleared, "cleared")
		T.ok(spot.safe, "safe")
		T.eq(spot.gap, nil, "no hazard")
	end
)

T.test("creep-aggro step: an enemy hero on the tower-side path: a safer direction", function()
	local R = rules()
	-- A melee hero (range 150) at (-450, 200): the tower spot is 200 from him (50 past his range) and the spot straight
	-- away from the creeps 92 past it; turned 45 degrees it is 411 past it.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		willowAttackers(),
		{ { x = -450, y = 200, range = 150 } }
	)
	T.eq(spot.to, "tower+45", "the safe direction")
	T.eq(spot.step, 500, "step")
	T.ok(spot.safe and spot.cleared, "safe and cleared")
end)

T.test("creep-aggro step: no safe direction: still steps, farthest past the hazards' ranges", function()
	local R = rules()
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		willowAttackers(),
		{ { x = -600, y = -100, range = 2000 } }
	)
	-- Gaps past the 2000 range: tower -1820, away -1881, tower+45 -1646, tower-45 -1484, tower+90 -1250, tower-90 -1078.
	T.eq(spot.to, "tower-90", "the largest gap")
	T.ok(not spot.safe, "not safe")
	T.ok(spot.gap < 0, "gap")
end)

T.test("creep-aggro step: creeps on our side of the bot: no walk through them", function()
	local R = rules()
	-- Two melee creeps between the bot and our tower: "tower" would clear at 750 only by walking through them.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		{ { x = -200, y = 0, acquire = 500 }, { x = -200, y = 0, acquire = 500 } },
		{}
	)
	T.eq(spot.to, "away", "away from the creeps, not through them")
	T.eq(spot.step, 350, "200 + 350 = 550")
	T.ok(not spot.closing, "not closing")
end)

T.test("creep-aggro step: nothing to step from", function()
	local R = rules()
	T.eq(R.AggroStepSpot({ x = 0, y = 0 }, { x = -3000, y = 0 }, {}, {}), nil, "no attackers")
	T.eq(R.AggroStepSpot({ x = 0, y = 0 }, nil, willowAttackers(), {}), nil, "no home")
	-- Home under the bot: only the "away" direction is left.
	local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 0 }, willowAttackers(), {})
	T.eq(spot.to, "away", "away from the creeps")
end)

T.test(
	"creep-aggro step: a support steps back along its lane, never off it (#386 live game on build 7132d75, Dazzle)",
	function()
		local R = rules()
		-- Home (a lane point behind him) to the north; the creeps came up the lane from the south-east, so straight away
		-- from them (north-west) and the tower+-90 turns lead off the lane (t=422: to=away, then he stood off the lane).
		local creeps = {
			{ x = 300, y = -300, acquire = 500 },
			{ x = 350, y = -250, acquire = 500 },
			{ x = 500, y = -500, acquire = 600 },
		}
		local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 1000 }, creeps, {}, true)
		T.eq(spot.lane, "lane", "lane-bound")
		T.ok(
			spot.to == "tower" or spot.to == "tower+45" or spot.to == "tower-45",
			"along the lane: " .. tostring(spot.to)
		)
		T.ok(not spot.closing, "not into the creeps")
		-- Without laneOnly the old set is unchanged (no lane field).
		T.eq(R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 1000 }, creeps, {}).lane, nil)
	end
)

T.test("creep-aggro step: creeps between the support and its lane home: the full set, lane=closing", function()
	local R = rules()
	-- Chased off the lane: the creeps stand between him and the lane point to the west.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		{ { x = -200, y = 0, acquire = 500 }, { x = -200, y = 0, acquire = 500 } },
		{},
		true
	)
	T.eq(spot.lane, "closing", "every lane direction walks into them")
	T.eq(spot.to, "away", "as without laneOnly")
end)

T.test("creep-aggro step: a support alone in the lane gets the core gate (#386 live game on build 7132d75)", function()
	local R = rules()
	T.eq((R.AggroStepCoreGate({ pos = 5, hp = 0.93, loss = 0.02, attackers = 1 })), true, "plain support: steps")
	local pass, why = R.AggroStepCoreGate({ pos = 5, hp = 0.93, loss = 0.02, attackers = 1, supportFarm = true })
	T.eq(pass, false, "alone: steps like a core")
	T.eq(why, "hp")
end)

T.test("lane: a core steps out of creep aggro less (game 101, Templar Assassin 18 steps, #223 item 14)", function()
	local R = rules()
	-- t=269 hp 0.95, no fast loss: no step.
	local pass, why = R.AggroStepCoreGate({ pos = 2, hp = 0.95, loss = 0.03 })
	T.eq(pass, false, "full HP core: no step")
	T.eq(why, "hp")
	T.eq((R.AggroStepCoreGate({ pos = 2, hp = 0.95, loss = 0.12 })), true, "12% in 3s: step")
	-- Game 102 (#223): Sniper at 0.97 with 4 creeps on him, loss 0.03: now a step. 5% in 3s steps at any HP.
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 4 })), true, "4 creeps: step")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 3 })), true, "3 creeps: step")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.05, attackers = 1 })), true, "5% in 3s: step")
	pass, why = R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.04, attackers = 2 })
	T.eq(pass, false, "2 creeps, 4%: no step")
	T.eq(why, "hp")
	pass, why = R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 4, sinceStep = 3 })
	T.eq(pass, false, "the 6s gap still holds")
	T.eq(why, "gap")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.70, loss = 0 })), true, "under 75%: step")
	-- t=462-473 at 0.70-0.55, one every 2s: one per 6s.
	pass, why = R.AggroStepCoreGate({ pos = 2, hp = 0.67, sinceStep = 2 })
	T.eq(pass, false, "2s after the last step")
	T.eq(why, "gap")
	T.eq((R.AggroStepCoreGate({ pos = 2, hp = 0.67, sinceStep = 6 })), true, "6s after")
	pass, why = R.AggroStepCoreGate({ pos = 3, hp = 0.6, lastHitIn = 0.4 })
	T.eq(pass, false, "a last hit due in 0.4s")
	T.eq(why, "last-hit")
	T.eq((R.AggroStepCoreGate({ pos = 3, hp = 0.6, lastHitIn = 2.5 })), true, "a last hit 2.5s away")
	-- Supports keep the plain rule (Dark Willow, game 100).
	T.eq((R.AggroStepCoreGate({ pos = 4, hp = 0.98, loss = 0, sinceStep = 1, lastHitIn = 0 })), true, "pos 4")
	T.eq((R.AggroStepCoreGate({ pos = 5, hp = 0.98 })), true, "pos 5")
end)

T.test("short-range stand-off and wait-spot: game 101 / 108 Huskar and Spirit Breaker vs Sniper", function()
	local R = rules()
	-- Spirit Breaker melee (150), Sniper 550: closer stand-off at 45%+ HP.
	T.eq(R.CloseStandOff(150, 0.45, 550), true, "SB vs Sniper")
	T.eq(R.CloseStandOff(150, 0.44, 550), false, "under 45% HP")
	T.eq(R.CloseStandOff(150, 0.9, 150), false, "not outranged")
	-- Huskar 400 (datafeed hero_id=59), Sniper 550.
	T.eq(R.CloseStandOff(400, 0.5, 550), true, "Huskar vs Sniper")
	T.eq(R.CloseStandOff(550, 0.9, 550), false, "Sniper himself")
	T.eq(R.CloseStandOff(575, 0.9, 700), false, "Viper: not short-range")
	T.eq(R.CreepWaitSpot(150, 0.45, false), true, "SB wait-spot")
	T.eq(R.CreepWaitSpot(400, 0.45, false), true, "Huskar wait-spot")
	T.eq(R.CreepWaitSpot(150, 0.45, true), false, "creep aggro unsafe")
	T.eq(R.CreepWaitSpot(550, 0.9, false), false, "long range: no wait-spot")
end)

T.test("aggro pull who: melee any role, short-range when outranged (#71 games 099 / 108)", function()
	local R = rules()
	T.eq(R.AggroPullWhy(150, 0.6, 550), "farm", "melee support / core")
	T.eq(R.AggroPullWhy(150, 0.59, 550), nil, "under 60% HP")
	T.eq(R.AggroPullWhy(400, 0.7, 550), "outranged", "Huskar vs Sniper")
	T.eq(R.AggroPullWhy(400, 0.7, 350), nil, "Huskar not outranged")
	T.eq(R.AggroPullWhy(550, 0.9, 700), nil, "Sniper: not short-range")
end)

T.test(
	"lane: a core that has not attacked for 5s steps out of creep aggro (game 103, Templar Assassin 3:52)",
	function()
		local R = rules()
		-- t=228: 2 creeps on her, full HP, 6.6s after her last step, no attack for 7.7s (skipped why=hp in game 103).
		local pass, why =
			R.AggroStepCoreGate({ pos = 1, hp = 1, loss = 0, attackers = 2, sinceStep = 6.6, sinceAttack = 7.7 })
		T.eq(pass, true, "idle under the wave: step at any HP")
		T.eq(why, "idle")
		-- t=232: right after the step ended, still idle (no attack since the step started): since #386's sparring game
		-- the gap no longer holds a core that has not attacked since its last step.
		pass, why =
			R.AggroStepCoreGate({ pos = 1, hp = 0.96, loss = 0.04, attackers = 2, sinceStep = 2, sinceAttack = 11.7 })
		T.eq(pass, true, "2s after the last step, idle since: step again")
		T.eq(why, "idle")
		pass, why = R.AggroStepCoreGate({ pos = 1, hp = 1, loss = 0, attackers = 2, sinceStep = 6.6, sinceAttack = 3 })
		T.eq(pass, false, "attacked 3s ago: the old gate")
		T.eq(why, "hp")
		pass = R.AggroStepCoreGate({ pos = 2, hp = 1, loss = 0, attackers = 1, sinceAttack = 5 })
		T.eq(pass, true, "one creep, 5s without an attack")
		pass, why = R.AggroStepCoreGate({ pos = 2, hp = 1, loss = 0, attackers = 0, sinceAttack = 20 })
		T.eq(pass, false, "no creep on it: no step")
		T.eq(why, "hp")
		pass, why = R.AggroStepCoreGate({ pos = 3, hp = 1, attackers = 2, sinceAttack = 8, lastHitIn = 0 })
		T.eq(pass, false, "its last-hit swing is going out")
		T.eq(why, "last-hit")
	end
)

T.test("lane: no gap while creeps still hit an idle core (#386 sparring game, Sniper 6:25-6:59)", function()
	local R = rules()
	-- t=388: the step ended with 1 creep still on him, 5% lost in 3 s, no attack since the step (idle=2.6 since=2.1):
	-- skipped why=gap in the game; now it steps again.
	local pass, why =
		R.AggroStepCoreGate({ pos = 1, hp = 0.93, loss = 0.06, attackers = 1, sinceStep = 2.1, sinceAttack = 2.6 })
	T.eq(pass, true, "t=388: idle since the step, still hit")
	T.eq(why, nil)
	-- t=400: 3 creeps on him after the step (since=2.0 idle=3.7).
	pass = R.AggroStepCoreGate({ pos = 1, hp = 0.77, loss = 0.05, attackers = 3, sinceStep = 2.0, sinceAttack = 3.7 })
	T.eq(pass, true, "t=400: 3 creeps, idle since the step")
	-- A core that got a last hit after its step (t=397: idle=0.7, since=5.3) keeps the gap (game 101's farm).
	pass, why =
		R.AggroStepCoreGate({ pos = 1, hp = 0.83, loss = 0.06, attackers = 3, sinceStep = 5.3, sinceAttack = 0.7 })
	T.eq(pass, false, "attacked since the step: the gap holds")
	T.eq(why, "gap")
	-- ... unless that attack was a hit-back at the creeps.
	pass = R.AggroStepCoreGate({
		pos = 1,
		hp = 0.58,
		loss = 0.06,
		attackers = 3,
		sinceStep = 5.3,
		sinceAttack = 0.7,
		hitBack = true,
	})
	T.eq(pass, true, "hit back since the step: no gap")
	-- The step goes on while a creep still hits him, up to 6 s in all.
	T.eq(R.AggroStepExtend(1, 2.03), true, "t=388: 1 creep on him after 2 s")
	T.eq(R.AggroStepExtend(3, 4.06), true, "3 creeps after 4 s: once more (cut at 6 s)")
	T.eq(R.AggroStepExtend(2, 5.6), false, "under 0.5 s left: ends")
	T.eq(R.AggroStepExtend(2, 6.0), false, "6 s: ends")
	T.eq(R.AggroStepExtend(0, 2), false, "creeps let go: ends")
end)

T.test("lane: a core hit by 2+ creeps with no enemy hero near hits back (#386 sparring game)", function()
	local R = rules()
	-- t=392: 2 creeps on Sniper (pos 1), 0.89 HP, no enemy hero near (gap=-), lowest creep 3.5 of his hits.
	local ok, why = R.AggroHitBack({ pos = 1, hp = 0.89, attackers = 2, heroNear = false, lowestHits = 3.5 })
	T.eq(ok, true, "t=392: hit back")
	T.eq(why, nil)
	-- t=398: 3 creeps on him: only a creep within 2 hits.
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.82, attackers = 3, heroNear = false, lowestHits = 4 })
	T.eq(ok, false, "3 creeps, none dying: step")
	T.eq(why, "many")
	T.eq(
		(R.AggroHitBack({ pos = 1, hp = 0.82, attackers = 3, heroNear = false, lowestHits = 1.5 })),
		true,
		"3, one dying"
	)
	-- t=410: 0.56 HP: step, not hit back.
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.56, attackers = 2, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "under 60%")
	T.eq(why, "hp")
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.98, attackers = 3, heroNear = true, lowestHits = 1 })
	T.eq(ok, false, "an enemy hero set to punish")
	T.eq(why, "hero")
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.98, attackers = 1, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "one creep: the normal last hits")
	T.eq(why, "few")
	ok, why = R.AggroHitBack({ pos = 4, hp = 0.98, attackers = 2, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "supports step")
	T.eq(why, "support")
	ok, why = R.AggroHitBack({ pos = 2, hp = 0.98, attackers = 2, heroNear = false, lowestHits = nil })
	T.eq(ok, false, "no creep on him in reach")
	T.eq(why, "reach")
end)

T.test("lane: a core's last-hit exemption is one swing per creep (game 102, Sniper 10s under the wave)", function()
	local R = rules()
	local exempt, grace = R.AggroLhGrace(nil, nil, nil)
	T.eq(exempt, false, "no swing going out (a hold after a cancel reads as none)")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 10.0)
	T.eq(exempt, true, "the first swing on a creep")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 10.0)
	T.eq(exempt, true, "the same swing at the next think (a slow wind-up, a decided release)")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 11.2)
	T.eq(exempt, false, "a second swing on the same creep: the step goes")
	exempt, grace = R.AggroLhGrace(grace, nil, nil)
	T.eq(exempt, false, "no swing")
	T.eq(grace.creepA, 10.0, "the memory stays")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 13.0)
	T.eq(exempt, false, "still the same creep")
	exempt, grace = R.AggroLhGrace(grace, "creepB", 14.0)
	T.eq(exempt, true, "a new creep")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 15.0)
	T.eq(exempt, false, "two creeps taking turns: A's next swing is still not exempt")
	exempt, grace = R.AggroLhGrace(grace, "creepB", 14.0)
	T.eq(exempt, true, "B's first swing still is")
	for i = 1, R.AGGRO_GRACE_KEEP do
		exempt, grace = R.AggroLhGrace(grace, "creep" .. i, i)
	end
	T.ok(grace.size <= R.AGGRO_GRACE_KEEP, "the memory starts over, it does not grow all game")
end)

T.test("lane: the creeps' HP share taken in the last 3s", function()
	local R = rules()
	local samples = { { t = 10, hp = 900 }, { t = 11, hp = 860 }, { t = 12.5, hp = 760 }, { t = 13, hp = 750 } }
	T.near(R.AggroLoss(samples, 13, 1000), 0.15, 1e-6, "900 to 750 of 1000")
	T.near(R.AggroLoss(samples, 14.2, 1000), 0.01, 1e-6, "900 and 860 are out of the window")
	T.eq(R.AggroLoss({ { t = 1, hp = 500 }, { t = 2, hp = 600 } }, 2, 1000), 0, "HP rose")
	T.eq(R.AggroLoss({}, 2, 1000), 0, "no samples")
end)

T.test("glyph leave: who had the bot when a latched walk-out fell back (games 114-115, #297 item 25)", function()
	local R = rules()
	T.eq(R.GlyphRefallWhy("disabled", 0.03, true, "walk"), "disabled", "a stun return before the hold think")
	T.eq(R.GlyphRefallWhy(nil, 0.8, true, "walk"), "skipped", "no hold think for 0.8 s: another step had the bot")
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk"), "turn", "still finishing the dip that latched it")
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "released"), "released", "the retreat had the bot")
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "escape"), "escape", "items and spells ran after the move")
	T.eq(R.GlyphRefallWhy(nil, nil, true, nil), "walk", "nothing known: the hold's own move")
	-- Phantom Lancer t=1349: latched at 957, lowest about 896 (refall=61), reach 852: never back inside the reach.
	T.eq(R.GlyphLatchGap(896, 852), 44, "PL stayed 44 outside the reach")
	T.ok(R.GlyphLatchGap(700, 868) < 0, "a walk back inside the reach reads under 0")
	T.eq(R.GlyphLatchGap(nil, 868), nil, "no latch: no gap")
end)

T.test("glyph leave: a deeper fall is renamed, a long fall is not a turn (game 120, #297 item 27)", function()
	local R = rules()
	-- Techies t=2417-2418: latched at 846, "turn" at 36, then down to 538 (311) under the hold's own move.
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk", 36), "turn", "a short overshoot after the dip")
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk", 311), "walk", "311 is not a turn: the hold's own move")
	T.eq(R.GlyphRefallUpdate("turn", "walk", false), "walk", "a turn that went on takes the new reason")
	T.eq(R.GlyphRefallUpdate("turn", "turn", false), "turn", "still a turn")
	T.eq(R.GlyphRefallUpdate("walk", "escape", false), "walk", "one fall keeps its first real reason")
	T.eq(R.GlyphRefallUpdate("walk", "disabled", true), "disabled", "a return before the hold names the fall")
	T.eq(R.GlyphRefallUpdate(nil, "turn", false), "turn", "a new fall")
end)

T.test("glyph leave: a fall the hold's own walk did not make is named by its mover (game 327, #297 item 28)", function()
	local R = rules()
	-- Sniper t=3455-3456 at the Dire bot T3 (6336,3031): the dip repath sent him due south (esc-back-far, goal
	-- 6330,1493 from 6387,2105), and in the next thinks he moved north toward the tower at about walking pace.
	local mover, cos, pace = R.GlyphRefallMover({
		moveX = 0,
		moveY = 10,
		goalX = 6330 - 6387,
		goalY = 1493 - 2105,
		secs = 1 / 30,
		speed = 320,
	})
	T.eq(mover, "override", "north while the straight move went south: another order stood")
	T.ok(cos < -0.9, "the heading is almost opposite")
	T.near(pace, 300, 0.5, "10 in a 30th of a second")
	-- The hold's own walk toward its goal, a lane chord that runs a little across it, and too little to read.
	T.eq(R.GlyphRefallMover({ moveX = 0, moveY = -10, goalX = -57, goalY = -612, secs = 1 / 30, speed = 320 }), nil)
	T.eq(R.GlyphRefallMover({ moveX = 10, moveY = -1, goalX = 0, goalY = -600, secs = 1 / 30, speed = 320 }), nil)
	T.eq(R.GlyphRefallMover({ moveX = 0, moveY = 5, goalX = 0, goalY = -600, secs = 1 / 30, speed = 320 }), nil)
	-- No straight move went out (an engine path): no heading test, only the pace.
	T.eq(R.GlyphRefallMover({ moveX = 0, moveY = 10, secs = 1 / 30, speed = 320 }), nil, "a path may bend: no read")
	-- 40 in a 30th of a second is 1200 a second: a knock-back, a pull or a jump, whatever the heading.
	T.eq(R.GlyphRefallMover({ moveX = 0, moveY = 40, secs = 1 / 30, speed = 320 }), "shove")
	T.eq(R.GlyphRefallMover({ moveX = 0, moveY = -40, goalX = 0, goalY = -600, secs = 1 / 30, speed = 320 }), "shove")
	T.eq(R.GlyphRefallMover(nil), nil, "nothing to read")
	-- The label: after a turn, "override" names a walk think; a shove counts even in a turn; another act keeps its
	-- own name.
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "walk", 119, "override"), "override", "Sniper's fall of 119")
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk", 39, "override"), "turn", "the first 39 still a turn")
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk", 39, "shove"), "shove", "a shove is never a turn")
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "released", 200, "override"), "released", "the retreat had the bot")
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "escape", 200, "override"), "escape", "items and spells ran")
	T.eq(R.GlyphRefallWhy(nil, 0.03, true, "walk", 200, nil), "walk", "the hold's own walk")
	-- One fall: a turn that went on, or a walk, takes the mover once it is seen; an override stays.
	T.eq(R.GlyphRefallUpdate("turn", "override", false), "override", "turn, then another order")
	T.eq(R.GlyphRefallUpdate("walk", "override", false), "override", "the fall is not the walk's alone")
	T.eq(R.GlyphRefallUpdate("walk", "shove", false), "shove", "a shove names it too")
	T.eq(R.GlyphRefallUpdate("override", "walk", false), "override", "an override stays")
end)

T.test("glyph leave: a forced attack names its own fall (headless 423 Underlord, #297 item 28)", function()
	local R = rules()
	-- Winter's Curse on Naga Siren made Underlord walk from 939 to 630 to hit her: no walk-out move, refallWhy=taunted.
	local has = function(names)
		return function(name)
			return names[name] == true
		end
	end
	T.eq(R.GlyphTauntBy(has({ modifier_winter_wyvern_winters_curse = true })), "winters_curse", "made to hit the ally")
	T.eq(R.GlyphTauntBy(has({ modifier_axe_berserkers_call = true })), "berserkers_call")
	T.eq(R.GlyphTauntBy(has({ modifier_legion_commander_duel = true })), "duel")
	T.eq(R.GlyphTauntBy(has({ modifier_winter_wyvern_winters_curse_aura = true })), nil, "the cursed one is stunned")
	T.eq(R.GlyphTauntBy(has({})), nil, "free")
	T.eq(R.GlyphTauntBy(nil), nil, "nothing to read")
	-- The first hold think after the taunt: the skip names the fall, a new one or one that went deeper.
	T.eq(R.GlyphRefallWhy("taunted", 0.03, true, "walk", 309), "taunted", "the taunt had the bot")
	T.eq(R.GlyphRefallUpdate("turn", "taunted", true), "taunted", "a turn that the taunt took on")
	T.eq(R.GlyphRefallUpdate("walk", "taunted", true), "taunted", "a skip names the fall")
end)

T.test("glyph leave: a yield's death counts only after a think inside the reach (game 327 Io, #297 item 53)", function()
	local R = rules()
	-- Io t=991: the Tether yield at 949 from the Dire bot T2 (reach 868), died at about 990 to four heroes.
	T.eq(R.GlyphYieldDiedIn("yes", 949, 868), "no", "past the reach on every yield think")
	T.eq(R.GlyphYieldDiedIn("yes", 700, 868), "yes", "inside the reach during the yield")
	T.eq(R.GlyphYieldDiedIn("yes", 868, 868), "yes", "at the reach")
	T.eq(R.GlyphYieldDiedIn("no", 500, 868), "no", "lived")
	T.eq(R.GlyphYieldDiedIn("no", nil, 868), "no", "lived, no dist")
	T.eq(R.GlyphYieldDiedIn("yes", nil, 868), "-", "a tether-stop watch has no yield dist")
	T.eq(R.GlyphYieldDiedIn("-", 500, 868), "-", "deaths unreadable")
end)

T.test("glyph leave: an escape miss counts only inside the reach (game 327 Largo, #297 item 34)", function()
	local R = rules()
	-- Largo t=2144: the dip repath at 987, past the 868 reach, found no lane walk that stays past it and held his
	-- spot. That is the 12-28 rule, not a miss.
	T.eq(R.GlyphEscMissCounts(987, 868), false, "past the reach: no miss")
	T.eq(R.GlyphEscMissCounts(868, 868), true, "at the reach")
	T.eq(R.GlyphEscMissCounts(500, 868), true, "inside the reach: a miss")
	T.eq(R.GlyphEscMissCounts(nil, 868), false, "no distance")
	T.eq(R.GlyphEscMissCounts(10, nil), false, "no reach: 0")
end)

T.test("glyph leave: straight walk-out goals are farther out and never come closer (game 120 Dire mid T3)", function()
	local R = rules()
	-- Tower at 0,0, the bot 846 east of it, our fountain to the south-west; goal radius 1146, short ring 1118.
	local dx, dy = R.GlyphExitDir(846, 0, -7000, -6500)
	local goals = R.GlyphRingGoals(846, 0, dx, dy, 1146, 1118)
	T.ok(#goals >= 4, "several goals to try")
	T.eq(goals[1].kind, "bent", "the bent exit first")
	T.eq(goals[2].kind, "away", "then straight away")
	T.eq(goals[3].kind, "rot-25", "then turned toward the bent side first")
	local kinds = {}
	for _, goal in ipairs(goals) do
		kinds[goal.kind] = true
		local r = math.sqrt(goal.x * goal.x + goal.y * goal.y)
		T.ok(r > 846, goal.kind .. ": farther out than the bot")
		T.ok(846 * goal.x >= 846 * 846 - 1e-6, goal.kind .. ": the straight walk never comes closer")
	end
	T.ok(kinds["rot+25"], "the other side too")
	T.ok(not kinds["rot-50"] and not kinds["rot+50"], "50 degrees at 1146 would chord in from 846")
	T.ok(kinds["near-away"], "the short ring after the full one")
	T.eq(#R.GlyphRingGoals(0, 0, dx, dy, 1146, 1118), 0, "no bearing on the tower's centre")
	local short = R.GlyphRingGoals(846, 0, 1, 0, 1146, 800)
	for _, goal in ipairs(short) do
		T.ok(string.sub(goal.kind, 1, 5) ~= "near-", "a short ring inside the bot is skipped")
	end
	T.eq(short[1].kind, "away", "a preferred direction equal to away is not tried twice")
end)

T.test("onslaught: no charge into a Glyphed tower's reach (games 240 and 215, #297 item 28)", function()
	local R = rules()
	-- The charge length: the target's distance, or longer when the charge time reaches max_distance at max_charge_time
	-- (npc_dota_hero_primal_beast.txt: max_distance 2000, max_charge_time 1.7; unverified which one the game uses).
	T.near(R.ChargeLength(1307, 1.507, 2000, 1.7), 1773, 1, "game 240: 1.507 s of charge may run past Earthshaker")
	T.near(R.ChargeLength(300, 0.5, 2000, 1.7), 588, 1, "a short cast still runs its 0.5 s floor")
	T.eq(R.ChargeLength(2500, 2.2, 2000, 1.7), 2000, "never past max_distance")
	T.eq(R.ChargeLength(1307, nil, 2000, nil), 1307, "no charge time: the target's distance")
	-- Game 240 t=4460, tower at 0,0: Primal Beast 1513 east of Dire's Glyphed T4, Earthshaker 1307 from him and about
	-- 700 from the tower. The charge carried him to 810 (reach 868).
	local px, py, tx, ty = 1513, 0, 354, 604
	local d = math.sqrt((tx - px) ^ 2 + (ty - py) ^ 2)
	local len = R.ChargeLength(d, 1.507, 2000, 1.7)
	local why, lineDist = R.GlyphChargeBlock(px, py, px + (tx - px) / d * len, py + (ty - py) / d * len, 868)
	T.eq(why, "glyph-end", "game 240: the line ends inside the Glyphed T4's reach")
	T.near(lineDist, 699, 3, "its closest point is next to Earthshaker")
	T.eq((R.GlyphChargeBlock(px, py, tx, ty, 868)), "glyph-end", "also when the charge stops at the target")
	-- Game 215 t=4432: 948 from the Glyphed mid T3, the charge went to 498.
	T.eq((R.GlyphChargeBlock(948, 0, 450, -150, 868)), "glyph-end", "game 215")
	-- A line past the tower that ends outside the zone, and the zone's edge (reach + CHARGE_REACH_PAD).
	why, lineDist = R.GlyphChargeBlock(1500, -700, -1500, -700, 868)
	T.eq(why, "glyph-through", "runs through the reach")
	T.near(lineDist, 700, 1e-6)
	T.eq((R.GlyphChargeBlock(2000, 950, -2000, 950, 868)), "glyph-through", "inside the pad counts")
	T.eq((R.GlyphChargeBlock(2000, 1000, -2000, 1000, 868)), nil, "past the pad does not")
	-- From under the tower: deeper is refused, the way out and a sideways line are not.
	T.eq((R.GlyphChargeBlock(800, 0, 300, 0, 868)), "glyph-end", "deeper in")
	why, lineDist = R.GlyphChargeBlock(500, 0, 1800, 0, 868)
	T.eq(why, nil, "the way out")
	T.near(lineDist, 500, 1e-6, "the start is the closest point")
	T.eq((R.GlyphChargeBlock(600, 0, 560, 900, 868)), nil, "sideways, never 50 closer")
	-- Far from the tower, or no reach.
	why, lineDist = R.GlyphChargeBlock(2500, 0, 1500, 1500, 868)
	T.eq(why, nil, "far away")
	T.ok(lineDist > 968, "the closest point stays outside the zone")
	T.eq((R.GlyphChargeBlock(1513, 0, 0, 0, nil)), nil, "no reach: no block")
end)

T.test("glyph leave: past the reach, no walk by the engine's path (#297 items 28 and 30, games 273-301)", function()
	local R = rules()
	-- Game 301 t=1657: Invoker at 918 from the Dire top T2 (reach 868); the lane point 1853 out lay on a higher level, so
	-- its straight walk was not clear and he took it by the engine's path (pick=lane-path): 918 -> 807, 61 inside.
	local pick, why = R.GlyphLaneFallback(-918, 0, { { x = -400, y = -1810, kind = "lane", clear = false } }, 868)
	T.eq(pick, nil, "Invoker: no pathed walk from past the reach")
	T.eq(why, "stay", "he holds his spot")
	pick = R.GlyphLaneFallback(-918, 0, { { x = -1853, y = 0, kind = "lane", clear = true } }, 868)
	T.ok(pick ~= nil and pick.clear, "a clear walk that stays past the reach still goes")
	-- Inside the reach a pathed walk is still the way out (the test game on 63eb5ea, Wyvern at 384).
	pick = R.GlyphLaneFallback(-381, 47, { { x = -200, y = -1100, kind = "lane", clear = false } }, 868)
	T.ok(pick ~= nil and pick.clear == false, "inside: the pathed lane walk")
	T.ok(R.GlyphPathedOk(807, 868), "inside the reach: a path is allowed")
	T.ok(not R.GlyphPathedOk(918, 868), "past the reach: hold the spot")
	T.ok(R.GlyphPathedOk(918, nil), "no reach known: allowed")
end)

-- A run of pathed picks as Usage.LeaveGlyphedTower keeps it (GlyphLeave.NoteGoal keeps the first track while the picks
-- stay pathed): the dists of consecutive hold thinks; returns the think index of the first fall and its why.
local function replayPath(R, chordMin, dists)
	local track = { chordMin = chordMin }
	for i, dist in ipairs(dists) do
		local why = R.GlyphPathFell(track, dist)
		if why ~= nil then
			return i, why
		end
	end
	return nil, nil
end

T.test("glyph leave: a pathed walk that leads back toward the tower is dropped (#297 item 30, game 322)", function()
	local R = rules()
	-- Invoker at the Dire top T2 (reach 868): lane-path picked at 815, its straight line never nearer than about 809
	-- (the dip to 784 was not excused as the line's own); the latching dip re-picked the same path (the track stays),
	-- then 748, 700, 682, dead at 658.
	local at, why = replayPath(R, 809, { 815, 800, 784, 770, 748, 700, 682, 658 })
	T.eq(at, 5, "Invoker: dropped at 748, not at 658")
	T.eq(why, "deep", "deeper than the straight line goes")
	-- Had the re-pick at 784 started a new track (its line's closest point 784), 748 would still pass.
	T.eq(R.GlyphPathFell({ chordMin = 784 }, 748), nil, "why the run keeps its first track")
	-- Made-up numbers: a path that took the bot out from 562 to 754, then back toward the tower.
	at, why = replayPath(R, 552, { 562, 600, 700, 754, 730, 700, 658 })
	T.eq(at, 6, "dropped at 700, 54 under the peak")
	T.eq(why, "turn", "rose, then fell back")
	-- A lane line that dips on purpose (the closest point 500 of 815) and then rises is a good walk.
	T.eq(replayPath(R, 500, { 815, 760, 650, 520, 505, 560, 700, 900 }), nil, "the chord's own dip: kept")
	-- A step back of 5 is no rise: the descent that follows is still the line's.
	T.eq(replayPath(R, 500, { 815, 820, 760, 700 }), nil, "jitter on the way down: kept")
	T.eq(replayPath(R, nil, { 815, 900, 870, 849 }), 4, "no line known: a fall of 51 from the peak")
	T.eq(R.GlyphPathFell(nil, 700), nil, "no track")
	T.eq(R.GlyphPathFell({ chordMin = 809 }, nil), nil, "no dist")
end)

T.test("glyph leave: a released retreat names its fall (#297 item 28, game 258 t=1076)", function()
	local R = rules()
	-- Primal Beast: released=yes, still finishing the latching dip (rose=false), fall 36 then 97.
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "released", 36), "released", "not a turn: the retreat had him")
	T.eq(R.GlyphRefallUpdate("turn", "released", false), "released", "a turn that became the retreat's walk")
	T.eq(R.GlyphRefallWhy("disabled", 0.03, false, "released", 36), "disabled", "a stun return still comes first")
	T.eq(R.GlyphRefallWhy(nil, 0.03, false, "walk", 36), "turn", "the hold's own walk: still a turn")
end)

T.test("glyph walk-out: a tower dive at its tower and Io's Tether have the bot (games 278 and 298, #297)", function()
	local R = rules()
	-- Game 278 t=1595: Sniper `tower-dive act=go why=tank target=puck tower=badguys_tower2_mid` (19 HP) while his
	-- walk-out held at that tower (934, reach 868). Puck died at t=1597.
	T.eq(R.GlyphWalkoutYield("badguys_tower2_mid", "badguys_tower2_mid", false), "dive", "the dive at the same tower")
	T.eq(R.GlyphWalkoutYield("badguys_tower1_mid", "badguys_tower2_mid", false), nil, "a dive at another tower")
	T.eq(R.GlyphWalkoutYield(nil, "badguys_tower2_mid", false), nil, "no dive: the walk-out goes on")
	T.eq(R.GlyphWalkoutYield("badguys_tower2_mid", nil, false), nil, "a hold with no tower name")
	-- Game 298 t=823: Io `tether-up why=save ally=invoker dist=1313` (past latch_distance 700: the pull) while his
	-- walk-out held at the Dire mid T1 (929, reach 868); the pull took him to 166.
	T.eq(R.GlyphWalkoutYield(nil, "badguys_tower1_mid", true), "tether", "Io's Tether is up")
	T.eq(R.GlyphWalkoutYield("badguys_tower1_mid", "badguys_tower1_mid", true), "dive", "a dive is named first")
	-- The refall a yield leaves behind is named by it (GlyphLeave.MarkSkip), not by the walk.
	T.eq(R.GlyphRefallWhy("dive", 0.03, true, "walk", 514), "dive", "game 278: Sniper 934 -> 420 under the dive")
	T.eq(R.GlyphRefallWhy("tether", 0.03, true, "walk", 763), "tether", "game 298: Io 929 -> 166 under the pull")
end)

T.test("glyph walk-out: the Tether holds Io only while the ally stays in the reach (game 314 t=2253, #297)", function()
	local R = rules()
	local function yield(...)
		local why, stop = R.GlyphWalkoutYield(...)
		return tostring(why) .. "/" .. tostring(stop)
	end
	-- Game 298 t=823: Invoker at 185 from the Dire mid T1 (reach 868), no walk-out of his own: Io keeps the Tether.
	T.eq(yield(nil, "badguys_tower1_mid", true, false, 185, 868), "tether/nil", "the ally stays: the yield holds")
	-- Game 314 t=2253: Invoker `glyph-leave why=zone dist=876 reach=868` at the Dire top T2 while Io yielded at 716.
	T.eq(yield(nil, "badguys_tower2_top", true, true, 700, 868), "nil/ally-leaves", "the ally walks out of the Glyph")
	T.eq(yield(nil, "badguys_tower2_top", true, false, 876, 868), "nil/ally-out", "the ally is past the reach")
	-- The end is latched for that Glyph: Invoker's hold ended why=push at 2256 and he dipped back in (backIn=1).
	T.eq(yield(nil, "badguys_tower2_top", true, false, 850, 868, "ally-out"), "nil/ally-out", "latched: no flip back")
	-- Game 314 t=763: Sniper `glyph-wait dist=988 reach=868` at the Dire bot T1, outside the reach: Io walks out too.
	T.eq(yield(nil, "badguys_tower1_bot", true, false, 988, 868), "nil/ally-out", "game 314 t=763")
	-- An ally that cannot be read (an escape Tether on a creep): the yield holds, as before.
	T.eq(yield(nil, "badguys_tower2_top", true, false, nil, 868), "tether/nil", "no ally distance")
	T.eq(yield(nil, "badguys_tower2_top", true), "tether/nil", "the old three inputs")
	-- A dive at the tower still comes first, and no Tether means no end reason.
	T.eq(yield("badguys_tower2_top", "badguys_tower2_top", true, true, 900, 868), "dive/nil", "the dive first")
	T.eq(yield(nil, "badguys_tower2_top", false, true, 900, 868), "nil/nil", "no Tether")
end)

T.test("glyph walk-out: an ally walking out of the same Glyph is no damage for the kill (#297)", function()
	local R = rules()
	local now = 1595
	T.ok(R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 0.03, nil, now), "walking out there")
	T.ok(not R.GlyphAllyLeaves("badguys_tower1_mid", "badguys_tower2_mid", now - 0.03, nil, now), "another tower")
	T.ok(not R.GlyphAllyLeaves(nil, "badguys_tower2_mid", now - 0.03, nil, now), "no walk-out")
	T.ok(not R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 1.5, nil, now), "a stale hold")
	T.ok(
		not R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 0.03, now - 0.03, now),
		"it yields to a dive: it hits"
	)
	T.ok(
		R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 0.03, now - 2, now),
		"a yield 2 s ago: walking out again"
	)
	T.ok(
		not R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 0.03, nil, now, "out"),
		"past the reach with its mode acting: it may hit"
	)
	T.ok(R.GlyphAllyLeaves("badguys_tower2_mid", "badguys_tower2_mid", now - 0.03, nil, now, "walk"), "still walking")
end)
