-- The ward mode's goal line (#15): bots/lib/systems/ward_goal.lua.
local T = ...

local function Load()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow" })
	return require(GetScriptDirectory() .. "/lib/systems/ward_goal")
end

-- One think every 1/30s from `from` to `to` at spot `key`; returns the lines due (each { at, changed }).
local function Run(Goal, state, key, from, to, lines)
	lines = lines or {}
	local now = from
	while now <= to + 1e-9 do
		local due, changed = Goal.Step(state, key, now)
		if due then
			lines[#lines + 1] = { at = now, changed = changed }
		end
		now = now + 1 / 30
	end
	return lines
end

T.test("ward goal: a point is rounded into its key", function()
	local Goal = Load()
	T.eq(Goal.Key(3796.4, -622.6), "3796,-623", "rounded")
	T.eq(Goal.Key(3796, -622), Goal.Key(3796.2, -621.8), "same spot, same key")
end)

T.test("ward goal: one line for a pick that holds, none per think", function()
	local Goal = Load()
	local lines = Run(Goal, {}, "a", 100, 110)
	T.eq(#lines, 1, "one line")
	T.near(lines[1].at, 100, 1e-6, "on the pick")
	T.eq(lines[1].changed, 0, "no change")
end)

T.test("ward goal: a change prints with changed=1", function()
	local Goal = Load()
	local state = {}
	local lines = Run(Goal, state, "a", 100, 105)
	Run(Goal, state, "b", 105 + 1 / 30, 108, lines)
	T.eq(#lines, 2, "pick and change")
	T.eq(lines[2].changed, 1, "one change")
end)

T.test("ward goal: A -> B -> A inside the throttle still prints, with changed=2", function()
	local Goal = Load()
	local state = {}
	local lines = Run(Goal, state, "a", 100, 100.5)
	Run(Goal, state, "b", 100.5 + 1 / 30, 101, lines)
	Run(Goal, state, "a", 101 + 1 / 30, 105, lines)
	T.eq(#lines, 2, "the pick, then one deferred line")
	T.ok(lines[2].at >= 102 - 1e-6, "not before the 2s throttle")
	T.eq(lines[2].changed, 2, "both changes counted")
end)

T.test("ward goal: a target flipping every think prints at most every 2s", function()
	local Goal = Load()
	local state, lines = {}, {}
	local now = 100
	for i = 1, 300 do
		local due, changed = Goal.Step(state, i % 2 == 0 and "a" or "b", now)
		if due then
			lines[#lines + 1] = { at = now, changed = changed }
		end
		now = now + 1 / 30
	end
	T.eq(#lines, 5, "10s of thinks, one line per 2s")
	T.ok(lines[#lines].changed >= 3, "the flips show in changed=")
end)

T.test("ward goal: changes older than 10s drop out", function()
	local Goal = Load()
	local state = {}
	Run(Goal, state, "a", 100, 101)
	Run(Goal, state, "b", 101 + 1 / 30, 112)
	local _, changed = Goal.Step(state, "b", 112)
	T.eq(changed, 0, "the change at 101 is gone")
end)

T.test("ward goal: back in ward mode after a gap is a new pick, not a change", function()
	local Goal = Load()
	local state = {}
	local lines = Run(Goal, state, "a", 100, 101)
	Run(Goal, state, "b", 130, 131, lines)
	T.eq(#lines, 2, "a line for the new trip")
	T.eq(lines[2].changed, 0, "not counted as a change")
	local again = Run(Goal, state, "b", 140, 141)
	T.eq(#again, 1, "a trip to the same spot after a gap prints too")
end)

-- Pre-horn ward walks past a river power rune (#15, games 106 and 107). Rune points from the game logs (the top power
-- rune about -1640,1112; the bottom one about 1180,-1205).
local RUNES = { { -1640, 1112 }, { 1180, -1205 } }

T.test(
	"ward goal pre-horn: Zuus's walk from the top jungle to the top-rune mid spot is refused (games 106, 107)",
	function()
		local Goal = Load()
		-- Game 107 t=-19: me=-5437,3855, goal mid-dire-rune -521,901.
		local why, rune = Goal.PreHornRisk(-19, -5437, 3855, -521, 901, RUNES, 0)
		T.eq(why, "rune-spot", "the spot is by the top rune")
		T.eq(rune, 1, "top rune")
		-- The next spot on the same walk (mid-dire-1) and (12, 257): the walk passes the top rune.
		T.ok(Goal.PreHornRisk(-19, -5437, 3855, -533, 737, RUNES, 0) ~= nil, "mid-dire-1 refused")
		T.eq(Goal.PreHornRisk(-19, -5437, 3855, 12, 257, RUNES, 0), "rune-path", "the walk to 12,257 passes the rune")
	end
)

T.test("ward goal pre-horn: Dark Willow's walk across the bottom river is refused (game 107)", function()
	local Goal = Load()
	-- Game 107 t=-15: me=5498,-3574, goal mid-radiant-1 -300,-909.
	local why, rune, dist = Goal.PreHornRisk(-15, 5498, -3574, -300, -909, RUNES, 0)
	T.eq(why, "rune-path", "the walk passes the bottom rune")
	T.eq(rune, 2, "bottom rune")
	T.ok(dist < Goal.RUNE_PATH_RADIUS, "within the path radius")
end)

T.test("ward goal pre-horn: a walk from our base to a mid spot away from the runes is fine", function()
	local Goal = Load()
	-- Game 106 t=-42: Dark Willow from me=-1773,-5323 to mid-radiant-1 -300,-909 (planted at -0:26, no fight).
	T.eq(Goal.PreHornRisk(-42, -1773, -5323, -300, -909, RUNES, 0), nil, "Radiant mid-radiant-1 from base")
	-- Dire from its base side to mid-dire-2 (488, -100).
	T.eq(Goal.PreHornRisk(-40, 3500, 2500, 488, -100, RUNES, 0), nil, "Dire mid-dire-2 from the Dire side")
	-- The first Dire ward in the top jungle (-5862, 3476) from the Dire top shop area.
	T.eq(Goal.PreHornRisk(-30, -2423, 4716, -5862, 3476, RUNES, 0), nil, "Dire top-jungle ward")
end)

T.test("ward goal pre-horn: the Radiant spot by the top rune is refused too (mirror)", function()
	local Goal = Load()
	T.eq(Goal.PreHornRisk(-30, -1773, -5323, -1223, -1, RUNES, 0), "rune-spot", "mid-radiant-rune")
end)

T.test("ward goal pre-horn: an ally walking along, or 0:30 reached, lifts the rule", function()
	local Goal = Load()
	T.eq(Goal.PreHornRisk(-19, -5437, 3855, -521, 901, RUNES, 1), nil, "an ally with the bot")
	T.eq(Goal.PreHornRisk(Goal.PRE_HORN_UNTIL, -5437, 3855, -521, 901, RUNES, 0), nil, "0:30")
	T.ok(Goal.PreHornRisk(Goal.PRE_HORN_UNTIL - 1, -5437, 3855, -521, 901, RUNES, 0) ~= nil, "0:29 still refused")
	T.eq(Goal.PreHornRisk(-19, -5437, 3855, -521, 901, nil, 0), nil, "no rune points: no rule")
end)

T.test("ward goal pre-horn: segment distance", function()
	local Goal = Load()
	T.near(Goal.SegmentDistance(0, 0, 10, 0, 5, 3), 3, 1e-9, "above the middle")
	T.near(Goal.SegmentDistance(0, 0, 10, 0, -4, 3), 5, 1e-9, "past the start: to the end point")
	T.near(Goal.SegmentDistance(0, 0, 0, 0, 3, 4), 5, 1e-9, "a point segment")
end)

T.test("ward goal: a held spot stays through the minimum hold, then only a clearly closer spot wins", function()
	local Goal = Load()
	local sw = Goal.ShouldSwitch
	T.eq(select(2, sw(false, 0, 1, 500, 100)), "invalid", "gone from the list")
	T.eq(sw(true, 0, 3, 1000, 100), false, "closer but inside the 8s hold")
	T.eq(sw(true, 0, 9, 1000, 900), false, "after the hold, only 10% closer")
	T.eq(sw(true, 0, 9, 1000, 750), true, "25% closer wins")
	T.eq(select(2, sw(true, 0, 9, 1000, 700)), "better", "reason")
end)

T.test("ward goal: the kind walked goes first, and a walkable shift is no new target (game 128)", function()
	-- Game 128, t=723-730: Techies' goal went observer -4876,624 > sentry uber-radiant-top > observer -4826,624 in 7 s
	-- (`changed=3 switch=new`); the observer spot had been moved 50 to walkable ground at 723.
	local Goal = Load()
	local observer = { location = { x = -4876, y = 624 } }
	T.eq(Goal.SpotKey(observer), "-4876,624", "as written")
	observer.ping = observer.location
	observer.location = { x = -4826, y = 624 }
	T.eq(Goal.SpotKey(observer), "-4876,624", "the walkable shift keeps the key")
	local state = {}
	Run(Goal, state, Goal.SpotKey(observer), 723, 724.9)
	local _, changed = Goal.Step(state, Goal.SpotKey(observer), 725)
	T.eq(changed, 0, "no change counted for the shift")
	-- the kinds: an observer goal, then (its spot failing a check) a sentry goal
	local first, second = Goal.KindOrder(nil, 700)
	T.eq(first .. "," .. second, "observer,sentry", "no goal yet: observer first")
	local kindState = Goal.NoteKind(nil, "observer", 723)
	T.eq((Goal.KindOrder(kindState, 724)), "observer", "an observer goal: observer first")
	kindState = Goal.NoteKind(kindState, "sentry", 725)
	for now = 725, 730, 1 do
		kindState = Goal.NoteKind(kindState, "sentry", now)
	end
	first, second = Goal.KindOrder(kindState, 730)
	T.eq(first .. "," .. second, "sentry,observer", "at 730 the sentry walk goes on: the observer can't take it back")
	T.eq(kindState.since, 725, "one sentry goal since 725")
	kindState = Goal.NoteKind(kindState, "sentry", 733)
	T.eq((Goal.KindOrder(kindState, 733)), "observer", "after the 8 s hold the observer goes first again")
	local idle = Goal.NoteKind(nil, "sentry", 725)
	T.eq((Goal.KindOrder(idle, 731)), "observer", "a sentry goal not walked for over 5 s: observer first")
end)

T.test("ward goal: a path through an enemy tower's reach is refused", function()
	local Goal = Load()
	local towers = { { 5000, -3000, 868 } }
	local idx = Goal.TowerPathRisk(6500, -3800, 2588, -1248, towers)
	T.eq(idx, 1, "walk past the tower")
	T.eq(Goal.TowerPathRisk(6500, -3800, 7309, -4419, towers), nil, "spot away from the tower")
	T.eq(Goal.TowerPathRisk(0, 0, 100, 100, towers), nil, "far away")
	T.eq(Goal.TowerPathRisk(0, 0, 100, 100, nil), nil, "no towers")
end)

T.test("ward goal: inside an enemy tower's reach", function()
	local Goal = Load()
	local towers = { { 5000, -3000, 868 } }
	T.eq(Goal.InTowerReach(5500, -3300, towers), 1, "inside")
	T.eq(Goal.InTowerReach(6500, -3800, towers), nil, "outside")
end)

T.test("ward goal: a lane spot keeps its key while the lane front moves (game 213)", function()
	-- Game 213, 43:40-43:46: Techies' mid lane spot moved from -2542,-2257 to -1745,-1528 and the hold read it as gone.
	local Goal = Load()
	local before = { location = { x = -2542, y = -2257 }, role = "lane", lane = "mid" }
	local after = { location = { x = -1745, y = -1528 }, role = "lane", lane = "mid" }
	T.eq(Goal.SpotKey(before), Goal.SpotKey(after), "one goal")
	T.eq(Goal.SpotKey(after), "lane:mid", "keyed by the lane")
	T.ok(Goal.SpotKey({ location = { x = 6634, y = -2533 }, role = "lane", lane = "bot" }) ~= "lane:mid", "other lane")
	local hunt = { location = { x = 86, y = -3778 }, role = "hunt" }
	T.eq(Goal.SpotKey(hunt), "86,-3778", "other spots by their point")
end)

T.test("ward goal: a held goal gets the walk margin, a new pick does not (game 213)", function()
	local Goal = Load()
	T.eq(Goal.WalkLimitFor(4000, false), 4000, "a new pick: the limit")
	T.eq(Goal.WalkLimitFor(4000, true), 4000 + Goal.WALK_HOLD_MARGIN, "the goal walked: the margin")
	T.ok(Goal.WALK_HOLD_MARGIN > 0 and Goal.WALK_HOLD_MARGIN <= 1000, "a small margin")
end)

T.test("ward goal: the first sentry spot walked keeps the sentry first past the 8 s hold (game 213)", function()
	-- Game 213, Riki: sentry 2588,-1248 taken at 7:09 (observer past the walk limit), observer first again at 7:17.
	local Goal = Load()
	local state = Goal.NoteKind(nil, "sentry", 429, "2588,-1248")
	for now = 430, 437 do
		state = Goal.NoteKind(state, "sentry", now, "2588,-1248")
	end
	T.eq((Goal.KindOrder(state, 437)), "sentry", "7:17, the same sentry spot: sentry first")
	for now = 438, 450 do
		state = Goal.NoteKind(state, "sentry", now, "2588,-1248")
	end
	T.eq((Goal.KindOrder(state, 450)), "sentry", "still walking it at 7:30")
	for now = 451, 459 do
		state = Goal.NoteKind(state, "sentry", now, "2588,-1248")
	end
	T.eq((Goal.KindOrder(state, 458)), "sentry", "29 s")
	T.eq((Goal.KindOrder(state, 459)), "observer", "the 30 s cap")
	-- A run of sentry spots: the second one does not hold the observers off past 8 s.
	local run = Goal.NoteKind(nil, "sentry", 100, "a")
	run = Goal.NoteKind(run, "sentry", 104, "b")
	T.eq((Goal.KindOrder(run, 106)), "sentry", "within 8 s")
	run = Goal.NoteKind(run, "sentry", 109, "b")
	T.eq((Goal.KindOrder(run, 109)), "observer", "a second sentry spot after 8 s: observer first")
	-- Not walked for over 5 s: observer first.
	T.eq((Goal.KindOrder(state, 466)), "observer", "idle")
end)

-- Game 215: Techies and Wisp both took one spot, then both dropped it. Of a pair, exactly one keeps.
T.test("ward goal: of two supports claiming one spot, exactly one keeps it (game 215)", function()
	local Goal = Load()
	-- Techies (pid 3) 2200 from the spot, Wisp (pid 4) 2097: Techies yields, Wisp keeps.
	T.eq(Goal.YieldsTo(2200, 3, 2097, 4), true, "Techies yields to the closer Wisp")
	T.eq(Goal.YieldsTo(2097, 4, 2200, 3), false, "Wisp keeps")
	for _, pair in ipairs({ { 1000, 1500 }, { 1500, 1000 }, { 1200, 1200 }, { 0, 1 } }) do
		local a, b = pair[1], pair[2]
		T.ok(Goal.YieldsTo(a, 1, b, 2) ~= Goal.YieldsTo(b, 2, a, 1), "one of the pair keeps " .. a .. "/" .. b)
	end
	T.eq(Goal.YieldsTo(1200, 2, 1200, 1), true, "equal: the lower player ID keeps")
	-- A claim lasts while the ally's ward Think stamps it.
	T.eq(Goal.ClaimFresh(100, 99), true, "1 s old")
	T.eq(Goal.ClaimFresh(100, 100 - Goal.CLAIM_FRESH - 0.1), false, "stale")
	T.eq(Goal.ClaimFresh(100, nil), false, "never stamped")
end)

T.test("ward goal: the ward clocks skip the time another mode held the bot (game 216)", function()
	local Goal = Load()
	-- One think apart, or the first think: nothing moves.
	local clocks = { _wardProgress = { best = 900, at = 10 }, _wardIdleSince = 11, _wardAtSpotSince = 12 }
	T.eq(Goal.SkipAway(clocks, nil, 13, 1500), nil, "first think: no gap")
	T.eq(Goal.SkipAway(clocks, 13 - 1 / 30, 13, 1500), nil, "one think apart: no gap")
	T.eq(Goal.SkipAway(clocks, 13 - Goal.AWAY_GAP, 13, 1500), nil, "at the bar: no gap")
	T.eq(clocks._wardProgress.at, 10, "progress clock unchanged")
	T.eq(clocks._wardProgress.best, 900, "best unchanged")
	-- Io, game 216: 3 s in the outpost mode's tether follow, pulled back to 1500 from the spot.
	local gap = Goal.SkipAway(clocks, 13, 16, 1500)
	T.near(gap, 3, 1e-9, "the gap")
	T.near(clocks._wardProgress.at, 13, 1e-9, "progress clock moved by the gap")
	T.eq(clocks._wardProgress.best, 1500, "best distance starts again where the bot stands")
	T.near(clocks._wardIdleSince, 14, 1e-9, "idle clock moved")
	T.near(clocks._wardAtSpotSince, 15, 1e-9, "in-range clock moved")
	-- Ward time only: 1 s of ward time before the gap plus 1 s after is 2 s, not 6 s, so no 4 s give-up yet.
	local stuck = { _wardProgress = { best = 900, at = 20 } }
	Goal.SkipAway(stuck, 21, 25, 900)
	T.ok(26 - stuck._wardProgress.at < 4, "2 s of ward time")
	-- No clocks set: nothing to move, the gap is still told.
	T.near(Goal.SkipAway({}, 30, 31, nil), 1, 1e-9, "empty clocks")
end)
