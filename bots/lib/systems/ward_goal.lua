-- Shared bot system: the spot the ward mode walks to, for the `[SHy-WARD] goal` line (#15, game 087: Dark Willow
-- went back and forth near the secret shop in ward mode and no line said where to). Pure rules (plain values in, no
-- bot API), so tests/test_ward_goal.lua can run them; bots/mode_ward_generic.lua calls Step on every ward think and
-- prints the line when Step says so.
local WardGoal = {}

-- Target changes are counted over this many seconds (the line's `changed=`).
WardGoal.WINDOW = 10
-- At most one line per bot in this many seconds.
WardGoal.THROTTLE = 2
-- No ward think for this long: the next one is a new pick (a line), not a change.
WardGoal.GAP = 1

-- A spot by its point, rounded: some spot lists build new tables on every call, so the table itself can't be compared.
function WardGoal.Key(x, y)
	return string.format("%d,%d", math.floor(x + 0.5), math.floor(y + 0.5))
end

-- A spot's key as written: spot.ping is the point before ValidateSpot's walkable shift (bots/mode_ward_generic.lua),
-- so the shift (game 128, t=723: `spot-moved from=-4876,624 to=-4826,624`) is not counted as a new target.
-- A lane spot (role "lane", bots/lib/systems/ward.lua LaneSpots) is keyed by its lane: it is a new table at a new point
-- each time the lane front moves 900 or more, and that is the same goal moving, not a new one (#15, game 213, 43:40-43:46:
-- Techies' lane spot moved from -2542,-2257 to -1745,-1528, its hold read as gone, and the goal flipped between the lane
-- and a hunt spot 4 times in 6 s with switch=invalid).
function WardGoal.SpotKey(spot)
	if spot.role == "lane" and spot.lane ~= nil then
		return "lane:" .. tostring(spot.lane)
	end
	local at = spot.ping or spot.location
	return WardGoal.Key(at.x, at.y)
end

-- Two supports, one ward spot (#15, games 213 and 215). An ally's goal (the spot its ward Think walks, stamped every
-- think) is its claim on that spot and on every spot within the observer gap of it. Of the two bots, the one closer to
-- its own spot keeps it: this bot yields when the ally is closer to the ally's goal than this bot is to the spot it
-- weighs (equal: the lower player ID keeps). Both bots run the same test with the same distances, so exactly one of
-- them keeps. Game 215, 31:41: Techies (2200 away) and Wisp (2097) both took -1700,2728, then both took -4826,624, then
-- both walked away from it; the old test only counted an ally whose position in 3 s was within 1500 of the spot.
-- A claim older than CLAIM_FRESH seconds (the ally's ward Think stopped) no longer counts. The 2 s is this rule's own
-- choice, not game data.
WardGoal.CLAIM_FRESH = 2
function WardGoal.ClaimFresh(now, stampedAt)
	return stampedAt ~= nil and now - stampedAt <= WardGoal.CLAIM_FRESH
end
-- myDist: this bot to the spot it weighs; allyDist: the ally to the ally's own goal; myId / allyId: player IDs.
-- Returns true when this bot gives the spot up.
function WardGoal.YieldsTo(myDist, myId, allyDist, allyId)
	if allyDist ~= myDist then
		return allyDist < myDist
	end
	return (allyId or 0) < (myId or 0)
end

-- The walk limit for one spot (#15, game 213). A held goal (the spot the bot already walks, kept by the hold) gets
-- WALK_HOLD_MARGIN more, so a goal taken near the limit is not dropped and taken again as the path bends (Riki's
-- sentry goals at 7:09 and 9:37 were 3998 and 3983 away; a held goal up to 4600 away stays). A new pick still has to be within the
-- limit, so the margin never takes a goal farther than the one dropped. The 600 is this rule's own choice (about 2 s
-- of walking), not game data.
WardGoal.WALK_HOLD_MARGIN = 600
function WardGoal.WalkLimitFor(limit, held)
	if held then
		return limit + WardGoal.WALK_HOLD_MARGIN
	end
	return limit
end

-- Which ward kind the desire tries first (#15, game 128, t=723-730: Techies' goal went observer -4876,624 > sentry
-- uber-radiant-top > observer -4826,624 in 7 s, `changed=3 switch=new`, and he planted nothing). The observer branch
-- always went first, so a sentry goal was dropped the moment the observer branch had a spot again. Now a sentry goal
-- keeps going first for HOLD_MIN while the bot walks it (seen within KIND_GAP), as a spot hold does; the observer
-- branch takes over before that only when the sentry one has no spot or its spot fails a desire check. After HOLD_MIN
-- the observer goes first again (observers stay the first pick; a run of sentry spots can't hold it off). Inside one
-- kind the spot hold (ShouldSwitch: HOLD_MIN, SWITCH_GAIN) decides. state: { kind, since, seen } from NoteKind.
-- Returns the two kinds in order.
-- Game 213: Riki took a sentry at 7:09 (observer spot past the walk limit) and the observer branch went first again 8 s
-- later at 7:17, so the goal swapped kinds (the same at 9:37-9:45). Now the first sentry spot of the walk (state.firstKey)
-- keeps the sentry first until KIND_HOLD_MAX while the bot walks that same spot; a second sentry spot does not, so a run
-- of sentry spots still can't hold the observers off past HOLD_MIN. The 30 s cap is this rule's own choice (a 4000 walk
-- takes about 13 s), not game data.
WardGoal.KIND_GAP = 5
WardGoal.KIND_HOLD_MAX = 30
function WardGoal.KindOrder(state, now)
	if state ~= nil and state.kind == "sentry" and now - state.seen <= WardGoal.KIND_GAP then
		local age = now - state.since
		if
			age < WardGoal.HOLD_MIN
			or age < WardGoal.KIND_HOLD_MAX and state.key ~= nil and state.key == state.firstKey
		then
			return "sentry", "observer"
		end
	end
	return "observer", "sentry"
end
-- The kind walked this think (the ward Think); key: SpotKey of the spot walked (optional). Returns the state.
function WardGoal.NoteKind(state, kind, now, key)
	if state == nil or state.kind ~= kind or now - state.seen > WardGoal.KIND_GAP then
		return { kind = kind, since = now, seen = now, key = key, firstKey = key }
	end
	state.seen = now
	state.key = key
	return state
end

-- One ward think. state: the bot's own table (starts empty), key: Key() of the spot walked to, now: DotaTime().
-- A target that differs from the last think's counts as a change. Every change and every new pick (the first think,
-- or the first after GAP without one) owes a line; it goes out once THROTTLE has passed since the last one, so a
-- spot that flips A -> B -> A within 2s still prints, with changed=2. Returns true when the line is due, and the
-- number of changes in the last WINDOW seconds.
function WardGoal.Step(state, key, now)
	local changes = state.changes
	if changes == nil then
		changes = {}
		state.changes = changes
	end
	if state.key == nil or now - (state.lastAt or now) > WardGoal.GAP then
		state.pending = true
	elseif state.key ~= key then
		changes[#changes + 1] = now
		state.pending = true
	end
	state.key = key
	state.lastAt = now
	while changes[1] ~= nil and now - changes[1] > WardGoal.WINDOW do
		table.remove(changes, 1)
	end
	if state.pending and now - (state.printedAt or -math.huge) >= WardGoal.THROTTLE then
		state.pending = false
		state.printedAt = now
		return true, #changes
	end
	return false, #changes
end

-- No lone ward walk past a river power rune before the horn (#15, games 106 and 107). Dire pos 5 Zuus planted his
-- first observer in the top jungle at -0:19, then walked alone along the top river to the mid spot by the top power
-- rune (-521, 901) and met three Radiant heroes at the rune: CORNERED at -0:03, first blood at 0:17 and 0:18. In game
-- 107 Radiant pos 5 Dark Willow crossed the bottom river past the other power rune alone the same way (outnumbered at
-- 0:00, hit at 0:03). The enemy's rune walkers stand at those runes until the horn and are not seen, so the visible-enemy
-- checks pass. Until PRE_HORN_UNTIL a trip is refused when the spot is within RUNE_SPOT_RADIUS of a power rune, or the
-- straight line from the bot to it passes within RUNE_PATH_RADIUS of one, unless an allied hero walks with the bot.
-- The radii are this rule's own choice (not game data): the mid spots by the top rune (-521, 901; -533, 737; Radiant's
-- -1223, -1) are 1140-1190 from it; the other mid spots (-300, -909; 488, -100; 12, 257) are 1300 or more from both.
WardGoal.PRE_HORN_UNTIL = 30
WardGoal.RUNE_SPOT_RADIUS = 1200
WardGoal.RUNE_PATH_RADIUS = 700

-- Distance from point (px, py) to the segment (ax, ay) - (bx, by).
function WardGoal.SegmentDistance(ax, ay, bx, by, px, py)
	local dx = bx - ax
	local dy = by - ay
	local len2 = dx * dx + dy * dy
	local t = 0
	if len2 > 0 then
		t = ((px - ax) * dx + (py - ay) * dy) / len2
		if t < 0 then
			t = 0
		elseif t > 1 then
			t = 1
		end
	end
	local cx = ax + t * dx - px
	local cy = ay + t * dy - py
	return math.sqrt(cx * cx + cy * cy)
end

-- now: DotaTime(); runes: { { x, y }, ... } (the power rune spots); allies: allied heroes walking with the bot.
-- Returns why ("rune-spot" or "rune-path"), the rune's index in runes and the distance, or nil when the trip is fine.
function WardGoal.PreHornRisk(now, botX, botY, spotX, spotY, runes, allies)
	if now >= WardGoal.PRE_HORN_UNTIL or (allies or 0) >= 1 or runes == nil then
		return nil
	end
	for i = 1, #runes do
		local rx = runes[i][1]
		local ry = runes[i][2]
		local spotDist = math.sqrt((spotX - rx) ^ 2 + (spotY - ry) ^ 2)
		if spotDist <= WardGoal.RUNE_SPOT_RADIUS then
			return "rune-spot", i, spotDist
		end
		local pathDist = WardGoal.SegmentDistance(botX, botY, spotX, spotY, rx, ry)
		if pathDist <= WardGoal.RUNE_PATH_RADIUS then
			return "rune-path", i, pathDist
		end
	end
	return nil
end

-- Goal hysteresis (#15, game 150, 6:30: Winter Wyvern's sentry goal flipped between two contest spots every 2-4s as
-- "the closest spot" changed while she walked, and the walk led under the Dire bottom tower). A picked spot is kept
-- until it is invalid (planted, warded, taken off the list), or HOLD_MIN seconds have passed and a new spot is at least
-- SWITCH_GAIN closer. The 8s and 25% are this rule's own choice (not game data).
WardGoal.HOLD_MIN = 8
WardGoal.SWITCH_GAIN = 0.25

-- heldValid: the held spot is still on the list; heldSince / now: DotaTime(); heldDist / newDist: bot to each spot.
-- Returns true plus why ("invalid" or "better") when the goal switches to the new pick, false when the held one stays.
function WardGoal.ShouldSwitch(heldValid, heldSince, now, heldDist, newDist)
	if not heldValid then
		return true, "invalid"
	end
	if now - heldSince < WardGoal.HOLD_MIN then
		return false
	end
	if newDist <= heldDist * (1 - WardGoal.SWITCH_GAIN) then
		return true, "better"
	end
	return false
end

-- No ward trip through an enemy tower's reach: a spot is dropped when the straight line from the bot to it passes
-- within the tower's reach (centre to centre, attack range + both radii) + TOWER_PATH_PAD of an alive enemy tower.
-- towers: { { x, y, reach }, ... }. Returns the tower's index and the distance, or nil when the trip is clear.
WardGoal.TOWER_PATH_PAD = 150
function WardGoal.TowerPathRisk(botX, botY, spotX, spotY, towers)
	for i = 1, #(towers or {}) do
		local tower = towers[i]
		local dist = WardGoal.SegmentDistance(botX, botY, spotX, spotY, tower[1], tower[2])
		if dist <= tower[3] + WardGoal.TOWER_PATH_PAD then
			return i, dist
		end
	end
	return nil
end

-- Is the bot inside an enemy tower's reach? Returns the tower's index and the distance, or nil.
function WardGoal.InTowerReach(botX, botY, towers)
	for i = 1, #(towers or {}) do
		local tower = towers[i]
		local dist = math.sqrt((botX - tower[1]) ^ 2 + (botY - tower[2]) ^ 2)
		if dist <= tower[3] then
			return i, dist
		end
	end
	return nil
end

-- The ward clocks count only the ward mode's own think time (#154, game 216). The ward Think runs only while the ward
-- mode is the active mode, so a gap longer than AWAY_GAP since its last run (last) is time another mode held the bot.
-- Wisp's tether follow (outpost 0.60) and ward 0.36 swapped every second, the no-progress clock kept counting through
-- the outpost seconds, and the first ward think after 4 s gave the spot up (12 of the game's 17 no-progress give-ups,
-- rec32 picked 8 times, planted 0). After a gap: the no-progress clock (clocks._wardProgress.at) moves forward by the
-- gap and its best distance starts again from dist (where the bot stands now: another mode may have walked it away);
-- the idle and in-range clocks (_wardIdleSince, _wardAtSpotSince) move forward by the gap. clocks is the bot (or any
-- table with those fields). Returns the gap, or nil when there was none. The 0.5 s is this rule's choice (well above a
-- think, 1/30 s), not game data.
WardGoal.AWAY_GAP = 0.5
function WardGoal.SkipAway(clocks, last, now, dist)
	if last == nil or now - last <= WardGoal.AWAY_GAP then
		return nil
	end
	local gap = now - last
	local progress = clocks._wardProgress
	if progress ~= nil then
		progress.at = progress.at + gap
		if dist ~= nil then
			progress.best = dist
		end
	end
	if clocks._wardIdleSince ~= nil then
		clocks._wardIdleSince = clocks._wardIdleSince + gap
	end
	if clocks._wardAtSpotSince ~= nil then
		clocks._wardAtSpotSince = clocks._wardAtSpotSince + gap
	end
	return gap
end

return WardGoal
