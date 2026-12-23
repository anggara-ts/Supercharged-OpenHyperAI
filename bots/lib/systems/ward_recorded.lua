-- Shared bot system: the observer spots the maintainer recorded with `!wardrec` in game 215 (#528; human Zeus, Dire
-- pos 5), each with the chat note that says what the spot is for. `node tools/ward-spots.js <log> --lua` lists them.
-- The data and the rules here are pure (no bot API at call time; tests/test_ward_recorded.lua). The runtime part is the
-- wrapper at the end of bots/lib/systems/ward.lua: it adds the spots that pass to the observer list, drops an old spot
-- within REPLACE_DIST of an offered recorded one (the recorded position wins) and prints `[SHy-WARD] recorded`.
--
-- Fields:
--   n      the spot's number in the recording (game 215)
--   label  a bare word for the [SHy-WARD] goal / recorded lines: rec<n>-<the note, short>
--   half   the map half the spot is on (x + y > 0: Dire), as `side` means in ward.lua
--   team   the team that uses it: the team the note names ("for radiant", "both side" = "both"); with no team named,
--          the team whose half it is (bank, lotus and Roshan wards), the enemy of that half for hunt wards (the
--          issue's hunt group: spots in the enemy jungle), and "both" for the mid push spots (judgement, #528)
--   group  bank (mid lane rune banks), lotus, antigank, rosh, hunt, push (T2 / outpost / lane / mid push)
--   from   game seconds from which the spot is offered (the phase of the note; recording time rounded down)
--   lane   push spots: the lane whose T1 decides when it opens (Check)
--   low    the note warns ("danger", "easy to deward"): offered only while no other mid bank is (DropLowOrder)
-- Not here: spots 16-19 (the four eye cliffs, already in UberWardSpots within 26), 21 (no note, 90 from spot 22, a first
-- ping) and 33 (no note).
local X = {}

-- An old spot this close to an offered recorded one is dropped from the list (lead's call ~300; 400 so the bottom lotus
-- pool, 354 from the old GateSpots entry, and the Dire bottom bank, 375 from #154's mid-dire-2, take the old spot's
-- place too).
X.REPLACE_DIST = 400
-- Turbo: phases scale as Fu.IsEarlyGame does (7 of 12 minutes).
X.TURBO_SCALE = 0.6

local MIN = 60

function X.Half(x, y)
	return x + y > 0 and "dire" or "radiant"
end

local function Spot(n, x, y, label, team, group, from, extra)
	local spot = {
		n = n,
		label = label,
		x = x,
		y = y,
		half = X.Half(x, y),
		team = team,
		group = group,
		from = from,
		recorded = true,
		-- The maintainer's ping is the target: no move to the nearest walkable point (with #154, its plant retry tries
		-- points around it instead; main has no keep and moves a spot it finds not walkable, up to 250).
		keep = true,
		plant_time_obs = 0,
		plant_time_sentry = 0,
	}
	-- Roles of ward.lua: early = a mid bank in the laning phase (MarkEarlyWard, never "too deep"), contest = a river /
	-- lotus / own-lane spot, hunt = an enemy jungle spot. push is new (no rule of ward.lua reads it): not "lane", whose
	-- lane-front rules (lane_ward_rules.lua, #154's own-tower gap check of lane observers) are about the moving spot.
	spot.role = group == "bank" and "early" or group == "hunt" and "hunt" or group == "push" and "push" or "contest"
	spot.side = spot.half
	for key, value in pairs(extra or {}) do
		spot[key] = value
	end
	if Vector ~= nil then
		spot.location = Vector(x, y, 0)
	end
	return spot
end

X.Spots = {
	-- Laning (2:07-7:11): the mid lane rune banks, each team its own half.
	Spot(1, -675, 910, "rec01-dire-mid-top-bank", "dire", "bank", 0),
	Spot(2, -1252, 29, "rec02-rad-mid-top-bank", "radiant", "bank", 0),
	Spot(3, -223, -1569, "rec03-rad-mid-bot-bank-danger", "radiant", "bank", 0, { low = true }),
	Spot(4, 751, 168, "rec04-dire-mid-bot-bank", "dire", "bank", 0),
	Spot(5, -1055, -223, "rec05-rad-mid-top-bank-easy-deward", "radiant", "bank", 0, { low = true }),
	Spot(6, -480, 861, "rec06-dire-mid-top-bank", "dire", "bank", 0),
	-- Lotus pools (8:44-10:27).
	Spot(7, 7015, -4617, "rec07-bot-lotus", "both", "lotus", 8 * MIN),
	Spot(8, -6826, 4115, "rec08-top-lotus-dire", "dire", "lotus", 8 * MIN),
	Spot(9, -7005, 4770, "rec09-top-lotus-rad", "radiant", "lotus", 8 * MIN),
	-- Lane anti-gank (11 min).
	Spot(10, 5090, -4338, "rec10-bot-antigank-dire", "dire", "antigank", 10 * MIN),
	Spot(11, -5291, 4192, "rec11-top-antigank-rad", "radiant", "antigank", 10 * MIN),
	-- Roshan banks (13:43-15:38), each team its own half.
	Spot(12, 1220, -3054, "rec12-rad-bot-rosh-bank", "radiant", "rosh", 13 * MIN),
	Spot(13, 2818, -1523, "rec13-dire-bot-rosh-bank", "dire", "rosh", 13 * MIN),
	Spot(14, -3387, 728, "rec14-rad-top-rosh-bank", "radiant", "rosh", 13 * MIN),
	Spot(15, -1638, 2673, "rec15-dire-top-rosh-bank", "dire", "rosh", 13 * MIN),
	-- Hunting (17:53-19:00, 26:33-27:34, 41:42): the enemy jungle.
	Spot(20, -2285, 4887, "rec20-dire-top-jungle-hunt", "radiant", "hunt", 18 * MIN),
	Spot(22, 1562, -4803, "rec22-rad-bot-jungle-hunt", "dire", "hunt", 18 * MIN),
	Spot(28, -4801, 749, "rec28-rad-shop-outpost-hunt", "dire", "hunt", 18 * MIN),
	Spot(29, 3920, -1105, "rec29-dire-shop-outpost-hunt", "radiant", "hunt", 18 * MIN),
	-- "for radiant early": the first hunt spot, from the end of the laning phase.
	Spot(31, -3341, 4230, "rec31-dire-jungle-hunt-early", "radiant", "hunt", 12 * MIN),
	-- Push (19:48-24:44): T2 / outpost push wards, then the lane push wards of both teams.
	Spot(23, 1818, -6336, "rec23-rad-bot-t2-push", "dire", "push", 19 * MIN, { lane = "bot" }),
	Spot(24, -2990, -1180, "rec24-rad-mid-t2-outpost-push", "dire", "push", 19 * MIN, { lane = "mid" }),
	Spot(25, 5005, -267, "rec25-dire-bot-t2-outpost-push", "radiant", "push", 19 * MIN, { lane = "bot" }),
	Spot(26, 5911, -2906, "rec26-bot-lane-push", "both", "push", 22 * MIN, { lane = "bot" }),
	Spot(27, -5784, 2940, "rec27-top-lane-push", "both", "push", 22 * MIN, { lane = "top" }),
	-- Mid push (34:22-51:27): the late game; 30 is "mid lane ward" / "reuse t1/t2 spot".
	Spot(30, 2571, 2023, "rec30-dire-mid-t2-spot", "both", "push", 25 * MIN, { lane = "mid" }),
	Spot(32, -697, -876, "rec32-rad-mid-push", "both", "push", 25 * MIN, { lane = "mid" }),
	Spot(34, 557, 495, "rec34-dire-mid-push", "both", "push", 25 * MIN, { lane = "mid" }),
}

function X.ForTeam(spot, team)
	return spot ~= nil and (spot.team == "both" or spot.team == team)
end

-- Why the spot is not offered now, or nil (it is, as far as these rules go; ward.lua adds the free / cover / depth
-- checks). ctx:
--   team       "radiant" | "dire" (ours)
--   now        DotaTime()
--   scale      1, or TURBO_SCALE in turbo
--   early      the laning phase (DotaTime() < 0 or Fu.IsEarlyGame())
--   defending  enemies near our Ancient or on our high ground
--   t1Down     { radiant = { top =, mid =, bot = }, dire = { ... } }: that team's tier-1 tower of that lane is gone
function X.Check(spot, ctx)
	if not X.ForTeam(spot, ctx.team) then
		return "team"
	end
	-- from = 0: from before the horn (the bank wards).
	if spot.from > 0 and (ctx.now or 0) < spot.from * (ctx.scale or 1) then
		return "before"
	end
	if spot.group == "bank" then
		return not ctx.early and "late" or nil
	end
	local enemyHalf = spot.half ~= ctx.team
	-- As ward.lua's roles: defending our high ground, no ward on their half.
	if enemyHalf and ctx.defending then
		return "defending"
	end
	if spot.lane ~= nil then
		local down = ctx.t1Down or {}
		if enemyHalf then
			-- A push ward on their half: once their tier-1 of that lane is gone.
			if not (down[spot.half] and down[spot.half][spot.lane]) then
				return "t1-up"
			end
		elseif not (down[ctx.team] and down[ctx.team][spot.lane]) then
			-- Our half ("both" spots): once our tier-1 of that lane is gone; before that the tower sees the spot.
			return "own-t1-up"
		end
	end
	return nil
end

-- Spots on the enemy half need teammates or our wave there (ward.lua's EnemySideCovered), except the mid banks.
-- A push spot also stays this far from every living tower (700 attack range, scripts/npc/npc_units.txt, as
-- glyph_rules.lua cites it, plus 200): ward.lua's too-deep filter only covers a tower with its outer tower still up,
-- so spot 30 ("reuse t1/t2 spot", by the Dire mid T2) would otherwise send a support to a living T2's foot.
X.TOWER_GAP = 900
function X.NeedsCover(spot, team)
	return spot.group ~= "bank" and spot.half ~= team
end

local function Dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Drops every spot that is not a recorded one and stands within dist of a recorded spot in the list, or of one in
-- also (recorded spots not offered now: game 216, t=1511 rec14 was skipped as "blocked" after Techies planted it, and
-- at t=1523 he planted the old spot 17 away). The recorded position replaces it. Returns the kept list and how many
-- were dropped.
function X.DropReplaced(list, dist, also)
	dist = dist or X.REPLACE_DIST
	local recorded = {}
	for _, spot in ipairs(list) do
		if spot.recorded and spot.location ~= nil then
			recorded[#recorded + 1] = spot
		end
	end
	for _, spot in ipairs(also or {}) do
		if spot.location ~= nil then
			recorded[#recorded + 1] = spot
		end
	end
	if #recorded == 0 then
		return list, 0
	end
	local kept, dropped = {}, 0
	for _, spot in ipairs(list) do
		local replaced = false
		if not spot.recorded and spot.location ~= nil then
			for i = 1, #recorded do
				if Dist(spot.location, recorded[i].location) <= dist then
					replaced = true
					break
				end
			end
		end
		if replaced then
			dropped = dropped + 1
		else
			kept[#kept + 1] = spot
		end
	end
	return kept, dropped
end

-- The "danger" / "easy to deward" banks come last: dropped while another mid bank is offered (a recorded bank, or an
-- old early spot marked safe: ward.lua's mid spots on our side of the river; not the side-lane early spots).
function X.DropLowOrder(list)
	local other = false
	for _, spot in ipairs(list) do
		if not spot.low and (spot.group == "bank" or (spot.role == "early" and spot.safe)) then
			other = true
			break
		end
	end
	if not other then
		return list
	end
	local kept = {}
	for _, spot in ipairs(list) do
		if not spot.low then
			kept[#kept + 1] = spot
		end
	end
	return kept
end

-- Dead enemy towers as push ward spots (#528, maintainer: "when pushing lanes, please reuse t1/t2 old position to place
-- ward when the towers are already down and they are bypassing"; recorded spot 30 is one). Pure parts; ward.lua reads
-- the towers, the push modes and the enemy heroes.
-- An enemy hero seen this close to the dead tower's spot holds it back.
X.DEAD_TOWER_ENEMY_RADIUS = 1600
-- Passable point next to the dead tower: its own spot first, then 8 directions at each radius (a tower's footprint is
-- not walkable while it stands; unverified whether the rubble is).
X.DEAD_TOWER_RINGS = { 150, 250 }

-- The dead tower our wave has passed in one lane, deepest first (T2 before T1), or nil and why.
--   towers   { { tier = 1 | 2, x =, y =, dead = bool }, ... }: the enemy T1 / T2 of the lane; x / y where the tower
--            stood (read from it while it stood), nil when never read
--   front    { x =, y = }: our lane front
--   home     { x =, y = }: our fountain
--   pushing  a bot of ours is in the push mode of this lane
function X.DeadTowerPick(towers, front, home, pushing)
	if not pushing then
		return nil, "not-pushing"
	end
	if front == nil or home == nil then
		return nil, "no-front"
	end
	local frontDist = Dist(front, home)
	local best = nil
	local why = "none"
	for _, tower in ipairs(towers or {}) do
		if tower.dead and tower.x ~= nil then
			-- Behind our lane front: no farther from our fountain than the front.
			if Dist(tower, home) <= frontDist then
				if best == nil or tower.tier > best.tier then
					best = tower
				end
			else
				why = "ahead-of-front"
			end
		end
	end
	if best == nil then
		return nil, why
	end
	return best
end

-- The first point { x, y } around (x, y) that passable(x, y) accepts: the spot itself, then the rings. nil if none.
function X.PassablePoint(x, y, passable)
	if passable(x, y) then
		return { x, y }
	end
	for _, radius in ipairs(X.DEAD_TOWER_RINGS) do
		for step = 0, 7 do
			local angle = step * math.pi / 4
			local px, py = x + math.cos(angle) * radius, y + math.sin(angle) * radius
			if passable(px, py) then
				return { px, py }
			end
		end
	end
	return nil
end

-- A dead tower spot's table (kept per lane and tier by ward.lua, so a planted / given-up mark stays).
function X.DeadTowerSpot(lane, tier, x, y, team)
	local spot = {
		label = string.format("deadT%d-%s", tier, lane),
		x = x,
		y = y,
		half = X.Half(x, y),
		team = team,
		group = "push",
		role = "push",
		lane = lane,
		from = 0,
		recorded = true,
		dead = true,
		plant_time_obs = 0,
		plant_time_sentry = 0,
	}
	spot.side = spot.half
	if Vector ~= nil then
		spot.location = Vector(x, y, 0)
	end
	return spot
end

-- The `[SHy-WARD] recorded` line's text: offered labels, then the held-back spots as n:why. sig changes only when a
-- spot's state does (the throttle compares it).
function X.Summary(offered, skipped, dropped)
	local names = {}
	for i = 1, #offered do
		names[i] = offered[i].label
	end
	local skips = {}
	for i = 1, #skipped do
		skips[i] = tostring(skipped[i].spot.n or skipped[i].spot.label) .. ":" .. skipped[i].why
	end
	local offer = #names > 0 and table.concat(names, ",") or "-"
	local skip = #skips > 0 and table.concat(skips, ",") or "-"
	return string.format("offer=%s skip=%s replaced=%d", offer, skip, dropped or 0), offer .. "|" .. skip
end

return X
