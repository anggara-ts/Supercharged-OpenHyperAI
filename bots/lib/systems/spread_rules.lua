-- Pure rules for standing apart while the team waits at one spot (#517). Plain values in, so
-- tests/test_spread_rules.lua checks them without the bot API; spread.lua feeds them once a second per team.
--
-- Maintainer, live game 5037a70: "bots are too packed when gathering and pushing together, vulnerable to area damage
-- like echo slam, blackhole, or reverse polarity", then "hopefully won't add too much complexity to drop fps". Game
-- 211 read `[SHy-PUSH] glyph-end ... spread=54` / 73 / 80 (the closest waiting ally at a Glyphed tower).
--
-- Three parts:
--   * Slots: the bots waiting at one spot stand side by side across the lane, GAP apart, centred on the spot. The
--     offset is across the lane axis only, so no bot stands nearer the enemy than the spot it was given. That is the
--     "line" formation; "rows" (AssignRows) and "off" (no slots) are the others (Formation, a Customize switch). A
--     slot that is not walkable moves back along the lane or past the end of its row, clear of the others (PlaceSlots).
--   * Hold-back: against an enemy draft with a big area spell whose caster is out of sight (past HOLD_AFTER), one
--     follower of a waiting group of HOLD_MIN_GROUP+ waits HoldDistance behind the group's centre (FollowerDist: no
--     farther than its longest ally spell reaches, but always outside the radius: Reach). The follower is a ranged pos
--     5, else a ranged pos 4; a core, a melee support and Io / a tethered hero are never held (FollowerSkip), and with
--     no support left nobody is (maintainer 2026-12-23 on #517). The spell's state
--     comes from the cast report (enemy_spell_tracker.lua, casts in the fog too; maintainer 2026-12-21 on #478: bots
--     may use what the engine gives about unseen enemies): hold while it is ready or unknown, none while it is known
--     on cooldown (UltState). The hold ends when that spell is cast, not on any other cast (game 231 t=1566: Fatal
--     Bonds ended the hold and Rain of Chaos came 2s later, caught=5). The Roshan pit is a wait too (kind "roshan":
--     only the follower gets a spot, outside the pit; the hitters keep hitting).
--   * The death tag: a listed area spell cast near a bot just before it died.
local SpreadRules = {}

-- Between two neighbouring slots (units). Five bots stand -500, -250, 0, 250, 500 across the lane.
SpreadRules.GAP = 250
-- A wait a bot reported this long ago (seconds) still counts; a bot that stops calling drops out of its group.
SpreadRules.WAIT_TTL = 1.5
-- Waiting bots whose spots are this close (units) are one group (one Glyph wait, one tower hold).
SpreadRules.GROUP_RADIUS = 800
-- The fewest waiting bots that get slots.
SpreadRules.MIN_SLOTTED = 2
-- Hold-back: from this game time (6:00, the ultimates' level 6), for a group of at least this many waiting bots
-- (the follower leaves at least two), released after this many seconds with no threat, and not started again for
-- REARM seconds after a release.
SpreadRules.HOLD_AFTER = 360
SpreadRules.HOLD_MIN_GROUP = 3
SpreadRules.HOLD_QUIET = 10
SpreadRules.REARM = 10
-- A hold ends (why=left) when its follower has had no hold-back spot (no wait in a group of HOLD_MIN_GROUP+) for this
-- long (seconds). Games 239-241: the follower left the wait (a creep hit, another step or mode) and the hold ran on to
-- a quiet end that read as a failed hold: game 239 t=1822 maxBack=-2891 (Techies hit creeps at t=1813 and left defend at
-- t=1815), game 240 t=3035 maxBack=-4121 (Techies on a lone-hold step from t=3029, not a wait).
SpreadRules.LEFT_AFTER = 3
-- An enemy hero not seen for longer than this (seconds) is out of sight.
SpreadRules.UNSEEN_AFTER = 1
-- The follower's distance behind the group's centre: the spell's radius + HOLD_MARGIN, kept within HOLD_MIN..HOLD_MAX.
SpreadRules.HOLD_MARGIN = 200
SpreadRules.HOLD_MIN = 700
SpreadRules.HOLD_MAX = 900
-- The death tag: a listed cast this long before the death (seconds, the death line's t= is the last snapshot alive, up
-- to 0.5s before the death) and within the spell's radius + DEATH_MARGIN of the bot's last snapshot.
SpreadRules.DEATH_WINDOW = 4
SpreadRules.DEATH_MARGIN = 150
-- An enemy's cooldown reduction (items, talents) is not known: a listed spell counts as on cooldown for this share of
-- its game-data cooldown only, so the hold comes back early rather than late. A guess, unverified (Echo Slam's talent
-- halves its cooldown; Overgrowth's Scepter takes 25s off, npc_dota_hero_treant.txt).
SpreadRules.COOLDOWN_SHARE = 0.75
-- Wait kinds where only the hold-back follower gets a spot: Roshan's hitters stand where Roshan mode puts them.
SpreadRules.FOLLOWER_ONLY = { roshan = true }
-- The pack line: allies within these distances (units). 430 is Reverse Polarity's pull, 700 Echo Slam's range.
SpreadRules.PACK_NEAR = 430
SpreadRules.PACK_FAR = 700
SpreadRules.PACK_MIN = 3

-- Area spells, local/game-data/2026-12-11/scripts/npc/heroes/npc_dota_hero_<hero>.txt (AbilityValues):
--   earthshaker_echo_slam       echo_slam_damage_range 700, no target (around Earthshaker)
--   enigma_black_hole           radius 420, point target
--   magnataur_reverse_polarity  pull_radius 430, no target (around Magnus)
--   faceless_void_chronosphere  radius 500, point target
--   tidehunter_ravage           radius 1250, no target (around Tidehunter)
--   dark_seer_vacuum            radius 325 400 475 550 (not an ultimate; the level-4 value), point target
--   treant_overgrowth           radius 800, no target (around Treant)
--   warlock_rain_of_chaos       aoe 600 (Chaotic Offering's internal name), point target
-- Their cooldowns: EnemySpells.COOLDOWNS (enemy_spell_tracker.lua), from the same game files.
-- hold = false: no hold-back for it. Ravage's 1250 is past what HOLD_MAX (900) behind the centre can clear, so a
-- follower there would still be caught; the death tag still counts it.
SpreadRules.AREA = {
	earthshaker_echo_slam = { hero = "npc_dota_hero_earthshaker", radius = 700, aroundCaster = true, hold = true },
	enigma_black_hole = { hero = "npc_dota_hero_enigma", radius = 420, hold = true },
	magnataur_reverse_polarity = { hero = "npc_dota_hero_magnataur", radius = 430, aroundCaster = true, hold = true },
	faceless_void_chronosphere = { hero = "npc_dota_hero_faceless_void", radius = 500, hold = true },
	tidehunter_ravage = { hero = "npc_dota_hero_tidehunter", radius = 1250, aroundCaster = true, hold = false },
	dark_seer_vacuum = { hero = "npc_dota_hero_dark_seer", radius = 550, hold = true },
	treant_overgrowth = { hero = "npc_dota_hero_treant", radius = 800, aroundCaster = true, hold = true },
	warlock_rain_of_chaos = { hero = "npc_dota_hero_warlock", radius = 600, hold = true },
}
-- The hold-back threat of each hero: { spell =, radius = } (heroes with a hold = true spell only).
SpreadRules.THREAT_BY_HERO = {}
for spell, entry in pairs(SpreadRules.AREA) do
	if entry.hold then
		SpreadRules.THREAT_BY_HERO[entry.hero] = { spell = spell, radius = entry.radius }
	end
end

local function Clamp(value, low, high)
	if value < low then
		return low
	end
	if value > high then
		return high
	end
	return value
end

local function Distance(ax, ay, bx, by)
	return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

-- The follower's distance behind the group's centre for a spell of this radius.
function SpreadRules.HoldDistance(radius)
	return Clamp((radius or 0) + SpreadRules.HOLD_MARGIN, SpreadRules.HOLD_MIN, SpreadRules.HOLD_MAX)
end

-- The unit vector from (nx, ny) to (fx, fy): the lane axis toward the enemy when f is the lane point farther from our
-- fountain. nil when the points are within 1 unit.
function SpreadRules.Axis(nx, ny, fx, fy)
	local dx, dy = fx - nx, fy - ny
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		return nil
	end
	return dx / length, dy / length
end

-- The formation switch: Customize.Spread_Formation (bots/customize/general.lua), read once at load (spread.lua).
-- Maintainer 2026-12-23 on #517: "track it first and let's run a few games with same lineup to compare between
-- formations". The area-cast line names the formation, so games of one lineup compare by it.
--   line: the slots side by side across the lane, GAP apart (Assign; the shipped behaviour);
--   rows: two rows (AssignRows);
--   off:  no slots: each bot stands where its mode puts it (the spot plus the old random offset). The hold-back stays.
SpreadRules.FORMATIONS = { line = true, rows = true, off = true }
SpreadRules.DEFAULT_FORMATION = "line"
-- Rows: neighbours in a row this far apart (units), and the back row this far behind the spot, toward our fountain.
SpreadRules.ROWS_GAP = 350
SpreadRules.ROWS_BACK = 450

-- The formation for a Customize value, and where it came from: "customize" for a known name (any case), else the
-- default ("line") with "default" (unset or an unknown name).
function SpreadRules.Formation(value)
	if type(value) == "string" then
		local name = string.lower(value)
		if SpreadRules.FORMATIONS[name] then
			return name, "customize"
		end
	end
	return SpreadRules.DEFAULT_FORMATION, "default"
end

-- Rows: whether a bot stands in the front row: a core (pos 1-3, or no position known) or a melee hero. A ranged
-- support (pos 4 / 5) stands in the back row.
function SpreadRules.FrontRow(pos, melee)
	return pos == nil or pos < 4 or melee == true
end

-- Slot k of n (1-based) -> its signed offset across the lane, centred: n = 5 gives -2, -1, 0, 1, 2 times gap.
function SpreadRules.SlotLateral(k, n, gap)
	return (k - (n + 1) / 2) * (gap or SpreadRules.GAP)
end

-- Groups the waits: list of { id =, kind =, lane =, sx =, sy = } (the spot each bot was given). Waits of one kind and
-- lane whose spots are within radius of the group's first spot share a group. Input order is kept inside a group.
-- Returns a list of groups, each { kind =, lane =, cx =, cy = (the mean spot), members = { wait, ... } }.
function SpreadRules.Groups(waits, radius)
	radius = radius or SpreadRules.GROUP_RADIUS
	local groups = {}
	for _, wait in ipairs(waits or {}) do
		local home = nil
		for _, group in ipairs(groups) do
			local first = group.members[1]
			if
				group.kind == wait.kind
				and group.lane == wait.lane
				and Distance(first.sx, first.sy, wait.sx, wait.sy) <= radius
			then
				home = group
				break
			end
		end
		if home == nil then
			home = { kind = wait.kind, lane = wait.lane, members = {} }
			groups[#groups + 1] = home
		end
		home.members[#home.members + 1] = wait
	end
	for _, group in ipairs(groups) do
		local sx, sy = 0, 0
		for _, wait in ipairs(group.members) do
			sx, sy = sx + wait.sx, sy + wait.sy
		end
		group.cx, group.cy = sx / #group.members, sy / #group.members
	end
	return groups
end

-- The slots of one group. members: list of { id =, x =, y = } (where each bot stands now); cx, cy: the group's centre;
-- ax, ay: the lane axis toward the enemy (unit). The bots are ranked by where they stand across the lane (ties by id),
-- so nobody walks across a neighbour to reach its slot. Returns map id -> { k =, n =, lateral =, dx =, dy = } (dx, dy:
-- the offset to add to the bot's own spot: across the lane only, nothing along the axis).
function SpreadRules.Assign(members, cx, cy, ax, ay, gap)
	local px, py = -ay, ax
	local ranked = {}
	for _, member in ipairs(members or {}) do
		ranked[#ranked + 1] = { id = member.id, lat = (member.x - cx) * px + (member.y - cy) * py }
	end
	table.sort(ranked, function(a, b)
		if a.lat ~= b.lat then
			return a.lat < b.lat
		end
		return a.id < b.id
	end)
	local slots = {}
	local n = #ranked
	for k, entry in ipairs(ranked) do
		local lateral = SpreadRules.SlotLateral(k, n, gap)
		slots[entry.id] = { k = k, n = n, lateral = lateral, dx = px * lateral, dy = py * lateral }
	end
	return slots
end

-- The rows formation of one group. members: list of { id =, x =, y =, front = (FrontRow) }; cx, cy, ax, ay as Assign.
-- The front row stands at the spot, side by side across the lane, gap (ROWS_GAP) apart and centred; the back row
-- stands back (ROWS_BACK) behind the spot along the lane axis, gap apart, between the front-row slots: centred, and
-- moved half a gap across when the two rows have an even difference in size (2 and 2, 3 and 1), where centring alone
-- would put each back slot right behind a front one. Each row is ranked across the lane as in Assign (k, n: within the
-- row). With one row empty, everybody stands in one line at the spot, gap apart (row "line"). No slot is nearer the
-- enemy than the spot. Returns map id -> { k =, n =, lateral =, back = (units behind the spot), row =, dx =, dy = }.
function SpreadRules.AssignRows(members, cx, cy, ax, ay, gap, back)
	gap = gap or SpreadRules.ROWS_GAP
	back = back or SpreadRules.ROWS_BACK
	local front, rear = {}, {}
	for _, member in ipairs(members or {}) do
		if member.front then
			front[#front + 1] = member
		else
			rear[#rear + 1] = member
		end
	end
	if #front == 0 or #rear == 0 then
		local slots = SpreadRules.Assign(members, cx, cy, ax, ay, gap)
		for _, slot in pairs(slots) do
			slot.row, slot.back = "line", 0
		end
		return slots
	end
	local slots = SpreadRules.Assign(front, cx, cy, ax, ay, gap)
	for _, slot in pairs(slots) do
		slot.row, slot.back = "front", 0
	end
	local shift = (#front - #rear) % 2 == 0 and gap / 2 or 0
	local px, py = -ay, ax
	for id, slot in pairs(SpreadRules.Assign(rear, cx, cy, ax, ay, gap)) do
		slot.lateral = slot.lateral + shift
		slot.dx, slot.dy = px * slot.lateral - ax * back, py * slot.lateral - ay * back
		slot.row, slot.back = "back", back
		slots[id] = slot
	end
	return slots
end

-- A slot whose spot is not walkable moves (PlaceSlots) to a spot at least this far (units) from every other slot of its
-- group. Game 242: the old fallback halved the slot across the lane onto its neighbour (t=1318 and t=2429 at the mid
-- rim: +-250 halved to +-125 next to the middle slot, `wait=settled gap=100-111`; t=1232 Puck 500 -> 250, Primal
-- Beast's slot) or put it on the spot (t=801: both bots of two on one point).
SpreadRules.SLOT_CLEAR = 200
-- Where a slot that is not walkable goes, in order (lateral: share of its own lateral, or `edge`: one GAP past the
-- outermost slot of its row on its side (1) or the other side (-1); step: GAPs further back along the lane, toward our
-- fountain, never toward the enemy). The first that is walkable and SLOT_CLEAR from every slot placed is taken; with
-- none, the old fallback (shrink=centre, or spot for a back-row slot whose spot behind is not walkable either).
SpreadRules.SLOT_MOVES = {
	{ name = "step", lateral = 1, step = 1 },
	{ name = "half-step", lateral = 0.5, step = 1 },
	{ name = "half", lateral = 0.5, step = 0 },
	{ name = "end", edge = 1, step = 0 },
	{ name = "other-end", edge = -1, step = 0 },
}

-- Moves the slots of one group whose spot is not walkable (see SLOT_MOVES). entries: list of { id =, sx =, sy = (the
-- bot's own spot), slot = (Assign / AssignRows: k =, lateral =, back = (nil: 0), row =, dx =, dy =) }; ax, ay: the
-- lane axis toward the enemy; passable(x, y): whether a point is walkable; fixed: points other slots keep clear of (the
-- hold-back follower's spot), or nil. Walkable slots stay (shrink=no); the others are placed in row and k order, so
-- the result depends on the slot layout, not on which bot holds which slot. Sets on each slot: shrink, and dx, dy,
-- lateral, back and baseLateral (the lateral before the move: spread.lua ranks the bot by it on the next pass, since a
-- moved slot can stand past a neighbour's) when it moved; clear = the distance to the nearest other slot of the group
-- or fixed point (-1: none).
-- Calls passable once per slot, and at most #SLOT_MOVES + 1 more times for a slot that is not walkable.
function SpreadRules.PlaceSlots(entries, ax, ay, passable, fixed, gap, clear)
	gap = gap or SpreadRules.GAP
	clear = clear or SpreadRules.SLOT_CLEAR
	local px, py = -ay, ax
	local placed = {}
	for _, point in ipairs(fixed or {}) do
		placed[#placed + 1] = { x = point.x, y = point.y }
	end
	local blocked = {}
	local edges = {}
	for _, entry in ipairs(entries or {}) do
		local slot = entry.slot
		local row = slot.row or "line"
		edges[row] = math.max(edges[row] or 0, math.abs(slot.lateral or 0))
		local x, y = entry.sx + slot.dx, entry.sy + slot.dy
		if passable(x, y) then
			slot.shrink = "no"
			placed[#placed + 1] = { x = x, y = y, id = entry.id }
		else
			blocked[#blocked + 1] = entry
		end
	end
	table.sort(blocked, function(a, b)
		local ab, bb = a.slot.back or 0, b.slot.back or 0
		if ab ~= bb then
			return ab < bb
		end
		if (a.slot.k or 0) ~= (b.slot.k or 0) then
			return (a.slot.k or 0) < (b.slot.k or 0)
		end
		return a.id < b.id
	end)
	local clearSq = clear * clear
	local function IsClear(x, y)
		for _, point in ipairs(placed) do
			if (point.x - x) * (point.x - x) + (point.y - y) * (point.y - y) < clearSq then
				return false
			end
		end
		return true
	end
	for _, entry in ipairs(blocked) do
		local slot = entry.slot
		local lateral, back = slot.lateral or 0, slot.back or 0
		local side = lateral < 0 and -1 or 1
		local edge = edges[slot.row or "line"] or 0
		slot.baseLateral = lateral
		local tried = {}
		local moved = false
		for _, move in ipairs(SpreadRules.SLOT_MOVES) do
			local lat = move.edge ~= nil and side * move.edge * (edge + gap) or lateral * move.lateral
			local behind = back + gap * move.step
			-- The same point as the slot itself or as an earlier move is not tried again (lateral 0: half = the slot).
			local key = math.floor(lat + 0.5) .. ":" .. math.floor(behind + 0.5)
			if not tried[key] and not (lat == lateral and behind == back) then
				tried[key] = true
				local dx, dy = px * lat - ax * behind, py * lat - ay * behind
				local x, y = entry.sx + dx, entry.sy + dy
				if IsClear(x, y) and passable(x, y) then
					slot.dx, slot.dy, slot.lateral, slot.back, slot.shrink = dx, dy, lat, behind, move.name
					placed[#placed + 1] = { x = x, y = y, id = entry.id }
					moved = true
					break
				end
			end
		end
		if not moved then
			if back > 0 and not passable(entry.sx - ax * back, entry.sy - ay * back) then
				slot.dx, slot.dy, slot.lateral, slot.back, slot.shrink = 0, 0, 0, 0, "spot"
			else
				slot.dx, slot.dy, slot.lateral, slot.shrink = -ax * back, -ay * back, 0, "centre"
			end
			placed[#placed + 1] = { x = entry.sx + slot.dx, y = entry.sy + slot.dy, id = entry.id }
		end
	end
	for _, entry in ipairs(entries or {}) do
		local x, y = entry.sx + entry.slot.dx, entry.sy + entry.slot.dy
		local best = nil
		for _, point in ipairs(placed) do
			if point.id ~= entry.id then
				local d = Distance(point.x, point.y, x, y)
				if best == nil or d < best then
					best = d
				end
			end
		end
		entry.slot.clear = best or -1
	end
end

-- The mean distance between the points of a list ({ x =, y = } each), over every pair; 0 with fewer than two.
function SpreadRules.MeanSpread(points)
	local total, pairsCount = 0, 0
	for i = 1, #points do
		for j = i + 1, #points do
			total = total + Distance(points[i].x, points[i].y, points[j].x, points[j].y)
			pairsCount = pairsCount + 1
		end
	end
	return pairsCount > 0 and total / pairsCount or 0
end

-- The state of a listed spell last cast at castAt (nil: no cast reported) with this game-data cooldown (nil: not
-- listed), at now: "cooldown" while now - castAt is under COOLDOWN_SHARE of the cooldown, else "ready"; "unknown"
-- with no cast or no cooldown. refreshAt: when the hero last used a Refresher (nil: never), which makes it ready.
function SpreadRules.UltState(castAt, cooldown, now, refreshAt)
	if castAt == nil or cooldown == nil or cooldown <= 0 then
		return "unknown"
	end
	if refreshAt ~= nil and refreshAt >= castAt then
		return "ready"
	end
	if now - castAt < cooldown * SpreadRules.COOLDOWN_SHARE then
		return "cooldown"
	end
	return "ready"
end

-- Heroes never held back, with the why the skip line prints. Io (games 234 and 236, #517): Tether (wisp_tether) keeps
-- him at the tethered ally, so a held-back Io never stood back (game 234: Io was the follower of 13 of 14 holds, and
-- t=2062 ended back=71). Checked by name, because the follower is picked once, when the hold starts, and an Io
-- untethered at that second tethers again a moment later.
SpreadRules.NO_FOLLOWER = { npc_dota_hero_wisp = "io" }

-- A held support stands at least the spell's radius + COVER_CLEAR from the group's centre, also when its longest ally
-- spell reaches less than that (it stays outside: covers=no on the holdback line).
SpreadRules.COVER_CLEAR = 100

-- Why a hero may not be the hold-back follower, or nil. Maintainer 2026-12-23 on #517: "agree, nobody. but this is not
-- specific to Io right? melee support like Largo should be into the fight and not left outside. or keep outside but
-- still cover allies in supporting range (healing, lick)". c: { name =, tethered =, pos = (team position 1-5),
-- melee = (GameValues.HeroAttack: AttackCapabilities melee) }. In order:
--   io / tether: a hero in NO_FOLLOWER, or one tethered to an ally now (modifier_wisp_tether: Rubick with a stolen
--     Tether);
--   core: pos 1-3 (no support fits: nobody is held, the cores stay with the group);
--   melee: a melee support (Largo, Earthshaker, Tusk, ...) fights in front, with the group.
-- How far back a ranged support stands is FollowerDist's.
function SpreadRules.FollowerSkip(c)
	c = c or {}
	if c.name ~= nil and SpreadRules.NO_FOLLOWER[c.name] then
		return SpreadRules.NO_FOLLOWER[c.name]
	end
	if c.tethered then
		return "tether"
	end
	if (c.pos or 0) < 4 then
		return "core"
	end
	if c.melee then
		return "melee"
	end
	return nil
end

-- Ability behaviour and target-team bits (the engine's DOTA_ABILITY_BEHAVIOR_* / DOTA_UNIT_TARGET_TEAM_* values).
local BEHAVIOR_PASSIVE, BEHAVIOR_NO_TARGET, BEHAVIOR_UNIT_TARGET, BEHAVIOR_POINT = 2, 4, 8, 16
local TEAM_FRIENDLY = 1

-- How far a support's ally spells reach: spells { { name =, team = (GetTargetTeam), behavior = (GetBehavior),
-- range = (cast range), radius = (a no-target spell's radius) } }: the hero's own learned spells, no items (wards,
-- Tango, Clarity and Salve target allies too, at 165-500). A spell that can target an ally (target team with the
-- friendly bit: heals, saves, buffs, Catchy Lick) counts with its cast range when it targets a unit or a point, with its
-- radius when it has no target (Voodoo Restoration); passives and a range of 0 or less do not count. Returns the
-- longest reach and its spell's name, or nil, nil when none counts.
function SpreadRules.Reach(spells)
	local best, bestName = nil, nil
	for _, spell in ipairs(spells or {}) do
		local team, behavior = spell.team or 0, spell.behavior or 0
		if bit.band(team, TEAM_FRIENDLY) ~= 0 and bit.band(behavior, BEHAVIOR_PASSIVE) == 0 then
			local reach = nil
			if bit.band(behavior, BEHAVIOR_UNIT_TARGET + BEHAVIOR_POINT) ~= 0 then
				reach = spell.range
			elseif bit.band(behavior, BEHAVIOR_NO_TARGET) ~= 0 then
				reach = spell.radius
			end
			if reach ~= nil and reach > 0 and (best == nil or reach > best) then
				best, bestName = reach, spell.name
			end
		end
	end
	return best, bestName
end

-- The follower's distance behind the centre, and whether its ally spells reach the centre from there: base
-- (HoldDistance, or the Roshan pit's), no farther than its reach (Reach; nil: no ally spell, base), and never nearer
-- than the spell's radius + COVER_CLEAR (nor than base when base is nearer still).
function SpreadRules.FollowerDist(base, reach, radius)
	if reach == nil or reach >= base then
		return base, true
	end
	local floor = math.min(base, (radius or 0) + SpreadRules.COVER_CLEAR)
	local dist = math.max(reach, floor)
	return dist, dist <= reach
end

-- The follower of a hold-back: candidates { id =, pos = (team position 1-5), speed =, skip = (FollowerSkip's why or
-- nil) }. Position 5 first, then 4 (the slower first, ties by id); a candidate with skip, or not pos 4 / 5, is never
-- picked. Returns the id (nil: nobody), and the candidate that would have been picked without the skips (nil: none,
-- or it was picked).
function SpreadRules.PickFollower(candidates)
	local best, bestScore = nil, nil
	local top, topScore = nil, nil
	for _, c in ipairs(candidates or {}) do
		-- Lower is better: pos 5, pos 4, then by movement speed.
		local score = c.pos == 5 and -2 or c.pos == 4 and -1 or 0
		score = score * 10000 + (c.speed or 0)
		if topScore == nil or score < topScore or (score == topScore and c.id < top.id) then
			top, topScore = c, score
		end
		local fits = c.skip == nil and (c.pos == 4 or c.pos == 5)
		if fits and (bestScore == nil or score < bestScore or (score == bestScore and c.id < best.id)) then
			best, bestScore = c, score
		end
	end
	local skipped = top ~= nil and top ~= best and top or nil
	return best and best.id or nil, skipped
end

-- One step of the team's hold-back (once a second). hold: the current hold or nil ({ vs =, spell =, radius =,
-- follower =, since =, lastThreat = }). s: now, gameTime (DotaTime), rearmAt, threat (nil, or { vs =, spell =,
-- radius =, ult = }: a listed hero in the enemy draft, alive and out of sight; ult: its spell's UltState), groupN (the
-- largest waiting group's size), follower (the id PickFollower gave for that group), followerDist (its distance behind
-- the centre, FollowerDist), followerReach (its Reach, nil: none), vsAlive (the held hero is
-- alive), castAt (when the held hero's listed spell was last reported cast, seen or not, or nil: his other spells and
-- items do not count), fight (an ally at the group was hit by a hero just now), followerOut (the hold's follower has no
-- wait in a group of HOLD_MIN_GROUP+ this pass, so it gets no hold-back spot: it left the wait, LEFT_AFTER).
-- Returns the new hold (nil when none), and an event "start" | "end" | nil with its why.
function SpreadRules.HoldStep(hold, s)
	local now = s.now
	if hold ~= nil then
		if not s.vsAlive then
			return nil, "end", "dead"
		end
		if s.castAt ~= nil and s.castAt >= hold.since then
			return nil, "end", "cast"
		end
		if s.fight then
			return nil, "end", "fight"
		end
		if s.followerOut then
			hold.outSince = hold.outSince or now
			if now - hold.outSince >= SpreadRules.LEFT_AFTER then
				return nil, "end", "left"
			end
		else
			hold.outSince = nil
		end
		if s.threat ~= nil and s.threat.vs == hold.vs and (s.groupN or 0) >= SpreadRules.HOLD_MIN_GROUP then
			hold.lastThreat = now
		end
		if now - (hold.lastThreat or hold.since) >= SpreadRules.HOLD_QUIET then
			return nil, "end", "quiet"
		end
		return hold, nil, nil
	end
	if
		s.threat ~= nil
		and s.threat.ult ~= "cooldown"
		and s.follower ~= nil
		and not s.fight
		and (s.gameTime or 0) >= SpreadRules.HOLD_AFTER
		and now >= (s.rearmAt or -1)
		and (s.groupN or 0) >= SpreadRules.HOLD_MIN_GROUP
	then
		return {
			vs = s.threat.vs,
			spell = s.threat.spell,
			radius = s.threat.radius,
			follower = s.follower,
			dist = s.followerDist,
			reach = s.followerReach,
			since = now,
			lastThreat = now,
		},
			"start",
			"unseen"
	end
	return nil, nil, nil
end

-- The pack read for member i of members ({ x =, y = } each): allies within PACK_NEAR and PACK_FAR, and the closest
-- ally's distance (-1 with no other member).
function SpreadRules.Pack(members, i)
	local me = members[i]
	local near, far, closest = 0, 0, nil
	for j, other in ipairs(members) do
		if j ~= i then
			local d = Distance(me.x, me.y, other.x, other.y)
			if d <= SpreadRules.PACK_NEAR then
				near = near + 1
			end
			if d <= SpreadRules.PACK_FAR then
				far = far + 1
			end
			if closest == nil or d < closest then
				closest = d
			end
		end
	end
	return near, far, closest or -1
end

-- The listed cast that most likely caught a bot that died at diedAt with its last snapshot at (x, y): casts is a list
-- of { spell =, at =, x =, y =, radius =, caught = }; the latest one from DEATH_WINDOW before diedAt to 1s after it,
-- within its radius + DEATH_MARGIN. nil when none.
function SpreadRules.CastNearDeath(casts, x, y, diedAt)
	local best = nil
	for _, cast in ipairs(casts or {}) do
		if
			cast.at >= diedAt - SpreadRules.DEATH_WINDOW
			and cast.at <= diedAt + 1
			and Distance(cast.x, cast.y, x, y) <= cast.radius + SpreadRules.DEATH_MARGIN
			and (best == nil or cast.at > best.at)
		then
			best = cast
		end
	end
	return best
end

-- Whether a defend step (defend.lua DefendStep: step, why, order) is a wait at one spot whose walk also aims at the
-- spot plus the offset, so a slot never sends the bot back and forth between a walk and a hold: the lane hold and its
-- walk, the outnumbered step back, the group-up hold and its direct walk, the high-ground rim spot, and #303's
-- lane-hold / lane-fog moves (their hold spot adds StableOffset). Not a fight, a creep hit, the walk to heroes at the
-- building, a group-up walk around enemies (GroupUpWalk's route point, or the bot's own spot), the Ancient or the
-- hg-wait / hg-back steps (their walk goes to the spot itself).
function SpreadRules.IsDefendWait(step, why, order)
	if order == "attack" then
		return false
	end
	if step == "lane-defend" then
		return why == "hold" or why == "walk"
	end
	if step == "group-up" then
		return why == "hold" or why == "walk"
	end
	return step == "lane-back" or step == "hg-spot" or step == "lane-hold" or step == "lane-fog"
end

return SpreadRules
