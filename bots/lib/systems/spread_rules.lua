-- Pure rules for the team's waits at one spot against big area spells (#517). Plain values in, so
-- tests/test_spread_rules.lua checks them without the bot API; spread.lua feeds them once a second per team.
--
-- Maintainer, live game 5037a70: "bots are too packed when gathering and pushing together, vulnerable to area damage
-- like echo slam, blackhole, or reverse polarity", then "hopefully won't add too much complexity to drop fps".
-- A formation (slots side by side across the lane, or two rows) was tried and dropped (maintainer 2026-12-24 on #518:
-- "use your default answers"): over three games one area spell caught 0.86 of the nearby heroes with the line, 0.86
-- with rows and 0.78 with no formation. Waiting bots stand where their mode puts them, as before #517.
--
-- Two parts:
--   * Hold-back: against an enemy draft with a big area spell whose caster is out of sight (past HOLD_AFTER), one
--     follower of a waiting group of HOLD_MIN_GROUP+ waits HoldDistance behind the group's centre (FollowerDist: no
--     farther than its longest ally spell reaches, but always outside the radius: Reach). The follower is a ranged pos
--     5, else a ranged pos 4; a core, a melee support and Io / a tethered hero are never held (FollowerSkip), and with
--     no support left nobody is (maintainer 2026-12-23 on #517). Only a support within FOLLOWER_NEAR of the group's
--     centre is picked, and the hold ends when its follower walks into a fight (IsDefendFight; game 243 review).
--     The spell's state
--     comes from the cast report (enemy_spell_tracker.lua, casts in the fog too; maintainer 2026-12-21 on #478: bots
--     may use what the engine gives about unseen enemies): hold while it is ready or unknown, none while it is known
--     on cooldown (UltState). The hold ends when that spell is cast, not on any other cast (game 231 t=1566: Fatal
--     Bonds ended the hold and Rain of Chaos came 2s later, caught=5). The Roshan pit is a wait too (kind "roshan":
--     only the follower gets a spot, outside the pit; the hitters keep hitting).
--   * Push (maintainer 2026-12-27 on #518: "#518 also cover push"): a push of PUSH_MIN_GROUP+ of ours at the lane's
--     target tower or barracks is a wait too (kind "push", every pusher's wait at the building, from PUSH_START): one
--     support of it is held back the same way, behind the last other pusher (PushRear), no farther than its longest spell reaches
--     (CastReach: it stays in cast range of the fight). The threat there is a listed hero alive with his spell not known
--     on cooldown, unseen or seen within SEEN_NEAR of the pushers (game 257 t=1835-1846: Reverse Polarity caught 4 of
--     Dire's 5 pushers at the Radiant bottom T2, hold=off, and all five died).
--   * The death tag: a listed area spell cast near a bot just before it died.
local SpreadRules = {}

-- A wait a bot reported this long ago (seconds) still counts; a bot that stops calling drops out of its group.
SpreadRules.WAIT_TTL = 1.5
-- Waiting bots whose spots are this close (units) are one group (one Glyph wait, one tower hold).
SpreadRules.GROUP_RADIUS = 800
-- Hold-back: from this game time (6:00, the ultimates' level 6), for a group of at least this many waiting bots
-- (the follower leaves at least two), released after this many seconds with no threat, and not started again for
-- REARM seconds after a release.
SpreadRules.HOLD_AFTER = 360
SpreadRules.HOLD_MIN_GROUP = 3
-- A push group needs at least this many pushers (maintainer plan 2026-12-27 for #518: "a group of 4 or more of ours
-- pushes a building"); a push of 3 is unchanged.
SpreadRules.PUSH_MIN_GROUP = 4
-- A bot in push mode reports a push wait at the lane's target building from this far. First 2800 (maintainer 2026-12-28
-- on #518: "i accept the defaults with fable addition"): Blink's blink_range 1200 (items.txt item_blink) + Echo Slam's
-- echo_slam_damage_range 700 (npc_dota_hero_earthshaker.txt) + the 900 of HOLD_MAX, so the follower is back before the
-- pushers are in a Blink and a Slam of the building (games 261-305: 9 of the 10 push casts with out=no came 0-2 s after
-- the hold started, then from 1600; game 271: the pushers 3010 from the T2 five seconds before). The same decision set
-- the check: move it to about 3200 if fewer than 80% of the push area-cast lines read settled=yes. Headless games
-- 345-349: 3 of 9 read settled=yes, and 5 of the 6 settled=no came under 2 s into the hold (short= 688-1368), so 3200
-- since then: the hold starts about 400 earlier, a bit over a second of walking.
SpreadRules.PUSH_START = 3200
-- The push group: a pusher further than PUSH_NEAR behind the leading pusher (by distance to the building) is not with
-- the group (PushSpan): from PUSH_START the pushers walk up strung out along the lane.
SpreadRules.PUSH_NEAR = 1600
-- The push hold-back's follower keeps its wait up to PUSH_START + HOLD_MAX + PUSH_SLACK, so its spot behind the last
-- pusher (PushRear) does not take it out of the group (why=left); the lane bends, so the spot can sit a bit farther.
SpreadRules.PUSH_SLACK = 300
SpreadRules.HOLD_QUIET = 10
SpreadRules.REARM = 10
-- A hold ends (why=left) when its follower has had no hold-back spot (no wait in a group of HOLD_MIN_GROUP+) for this
-- long (seconds). Games 239-241: the follower left the wait (a creep hit, another step or mode) and the hold ran on to
-- a quiet end that read as a failed hold: game 239 t=1822 maxBack=-2891 (Techies hit creeps at t=1813 and left defend at
-- t=1815), game 240 t=3035 maxBack=-4121 (Techies on a lone-hold step from t=3029, not a wait).
SpreadRules.LEFT_AFTER = 3
-- An enemy hero not seen for longer than this (seconds) is out of sight.
SpreadRules.UNSEEN_AFTER = 1
-- The held hero in sight this close to the group (units) with his spell not known on cooldown is a threat like an unseen
-- one: the hold does not go quiet. Game 252 t=1145-1167: Techies was held back against Earthshaker, who came into sight
-- at t=1150 and stood 3500 from the group at t=1159 (Echo Slam ready). The hold ended why=quiet at t=1160, and 7 s later
-- his Blink and Echo Slam caught all five. About 5 s of walking, a Blink (1200) and the slam's 700: a choice.
SpreadRules.SEEN_NEAR = 4000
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

-- The smallest wait group of this kind that gets a hold-back: PUSH_MIN_GROUP for a push, else HOLD_MIN_GROUP.
function SpreadRules.MinGroup(kind)
	return kind == "push" and SpreadRules.PUSH_MIN_GROUP or SpreadRules.HOLD_MIN_GROUP
end

-- Whether a pushing bot dist from the lane's target building reports a push wait there (follower: it is the running
-- push hold-back's follower).
function SpreadRules.PushWait(dist, follower)
	if dist == nil then
		return false
	end
	return dist <= SpreadRules.PUSH_START + (follower and SpreadRules.HOLD_MAX + SpreadRules.PUSH_SLACK or 0)
end

-- The Tormentor call waits for a push group (maintainer 2027-01-01 on #518: "a bot standing in a push group of 4 or
-- more at an enemy building skips the Tormentor call until the push finishes or breaks"). Headless 347 t=2025: the
-- call took all four pushers from under Dire's top T2 (the push-hold-tick read n=4 one second before), they came back
-- 4 s later and Echo Slam caught three. The group is the spread pass's push group (PushSpan + PushSize) of
-- PUSH_MIN_GROUP or more. While one is on, the whole team's call waits: at most one hero is left outside a group of
-- 4 and the call needs three (TormentorRules.GatherShort), so an outsider going alone only ends in a declined give-up
-- and its 90 s retry (347 t=2032, Magnus). The end holds PUSH_CALL_GRACE seconds: a pusher's wait drops for a moment
-- (347 t=2014-2016, Io push > evasive > push) and a pass reads the group short. 3 s is a choice (three passes).
SpreadRules.PUSH_CALL_GRACE = 3

-- The push group the Tormentor call waits for: the largest push group of this pass with PUSH_MIN_GROUP or more
-- (groups: SpreadRules.Groups' answer with each group's size set), or nil.
function SpreadRules.PushCallGroup(groups)
	local best = nil
	for _, group in ipairs(groups or {}) do
		if
			group.kind == "push"
			and (group.size or 0) >= SpreadRules.PUSH_MIN_GROUP
			and (best == nil or group.size > best.size)
		then
			best = group
		end
	end
	return best
end

-- Does the Tormentor call wait now? rec: the team's last PushCallGroup read { at =, ids = { [playerId] = true } } or
-- nil. Returns whether it waits, and whether bot `id` was one of that group's pushers.
function SpreadRules.PushCallSkip(rec, id, now)
	if rec == nil or rec.at == nil or now < rec.at or now - rec.at > SpreadRules.PUSH_CALL_GRACE then
		return false, false
	end
	return true, rec.ids ~= nil and rec.ids[id] == true
end

-- The human-order state of a bot in that push group for a Tormentor request (human_order_rules.lua Rules.BotState):
-- "pushgroup-<lane>" (the reply says "Pushing <lane>"), or nil when the call does not wait or the bot is not a pusher.
function SpreadRules.PushGroupBusy(rec, id, now, laneName)
	local skip, member = SpreadRules.PushCallSkip(rec, id, now)
	if not skip or not member then
		return nil
	end
	return "pushgroup-" .. (laneName or "lane")
end

-- The pushers that are with the push group: points { id =, d = (distance to the building) }; the follower (followerId)
-- always, the others within PUSH_NEAR of the leading one (the smallest d without the follower). Returns the kept points
-- and the leading d (nil: only the follower).
function SpreadRules.PushSpan(points, followerId)
	local lead = nil
	for _, point in ipairs(points or {}) do
		if point.id ~= followerId and (lead == nil or point.d < lead) then
			lead = point.d
		end
	end
	local kept = {}
	for _, point in ipairs(points or {}) do
		if point.id == followerId or lead == nil or point.d - lead <= SpreadRules.PUSH_NEAR then
			kept[#kept + 1] = point
		end
	end
	return kept, lead
end

-- How far the last pusher stands behind the push group's centre (cx, cy) along the lane axis toward the enemy (ax, ay),
-- as a value of 0 or less: the follower's spot is measured from there, so on a walk-up in a line it stands behind
-- every pusher, not behind the line's middle (packed at the building it is about the centre). points { id =, x =, y = },
-- the follower (excludeId) left out.
function SpreadRules.PushRear(points, excludeId, cx, cy, ax, ay)
	local rear = 0
	for _, point in ipairs(points or {}) do
		if point.id ~= excludeId then
			local along = (point.x - cx) * ax + (point.y - cy) * ay
			if along < rear then
				rear = along
			end
		end
	end
	return rear
end

-- A push hold's spot moves only when the pushers' rear point has moved this far along the hold's lane axis (units):
-- the group walked up the lane (or back). PushAnchor.
SpreadRules.PUSH_REANCHOR = 400

-- The push hold's anchor (#518 item 27, game 330 t=1332-1337): the rear point { rx =, ry =, ax =, ay = } the follower's
-- spot is measured back from, latched with its lane axis at the hold's first spot. The pass used to measure it afresh:
-- at holdAge 4.0 the spot jumped about 1450 to the side of the lane (toSpot 319 -> 1765 with back 638 -> 569, so the
-- move was across the axis: the cached lane axis at the top bend or the pushers' centre), and the follower, which had
-- nearly reached it, was 1765 away when Echo Slam came (settled=no). Now: the axis stays the latched one, and the rear
-- point moves only along it, only when the rear (PushRear along the latched axis) moved PUSH_REANCHOR or more.
-- anchor: the latched one (nil: none yet); points, excludeId, cx, cy: as PushRear; ax, ay: this pass's lane axis (read
-- for a new anchor only). Returns the anchor to use, why ("new" | "moved" | nil: kept) and the rear's move along the
-- latched axis (0 for a new one).
function SpreadRules.PushAnchor(anchor, points, excludeId, cx, cy, ax, ay)
	if anchor == nil then
		local rear = SpreadRules.PushRear(points, excludeId, cx, cy, ax, ay)
		return { rx = cx + ax * rear, ry = cy + ay * rear, ax = ax, ay = ay }, "new", 0
	end
	local lax, lay = anchor.ax, anchor.ay
	local rear = SpreadRules.PushRear(points, excludeId, cx, cy, lax, lay)
	local advance = (cx + lax * rear - anchor.rx) * lax + (cy + lay * rear - anchor.ry) * lay
	if math.abs(advance) >= SpreadRules.PUSH_REANCHOR then
		return { rx = anchor.rx + lax * advance, ry = anchor.ry + lay * advance, ax = lax, ay = lay }, "moved", advance
	end
	return anchor, nil, advance
end

-- The centre of a push group: the mean of the pushers' own positions (points: { id =, x =, y = }) with the follower
-- (excludeId) left out, so its spot does not drift back with it. nil, nil with no point left.
function SpreadRules.PushCentre(points, excludeId)
	local sx, sy, n = 0, 0, 0
	for _, point in ipairs(points or {}) do
		if excludeId == nil or point.id ~= excludeId then
			sx, sy, n = sx + point.x, sy + point.y, n + 1
		end
	end
	if n == 0 then
		return nil, nil
	end
	return sx / n, sy / n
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

-- A push group's size (MinGroup): its pushers (reporting, the bots in push mode with a push wait) plus our other living
-- heroes (others: { x =, y = }, any mode) within PUSH_BODIES of the pushers' centre (cx, cy). Game 257 t=1835-1841: three
-- Dire bots in push mode at the Radiant bottom T2, Naga and Invoker farming the camp beside them; Earthshaker's pack
-- line read allies430=4, and Reverse Polarity caught 4. Only a pusher can be the follower (push.lua moves it).
SpreadRules.PUSH_BODIES = 700
function SpreadRules.PushSize(reporting, others, cx, cy)
	local size = reporting or 0
	for _, other in ipairs(others or {}) do
		if Distance(other.x, other.y, cx, cy) <= SpreadRules.PUSH_BODIES then
			size = size + 1
		end
	end
	return size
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

-- A support farther than this from its wait group's centre (units) is not picked as the follower (FollowerSkip "far"):
-- a bot that walks toward a defend spot already reports the wait there. Game 243 (build e2219b5): all 23 holds picked
-- Techies. Of the 12 whose start had him 1400 or more from his defend spot (hg-step toSpot= 1407-8554), 10 ended with
-- him never within 900 of his hold-back spot (minToSpot 933-8903); t=3741 too (3757 away, minToSpot 972). Of the 6
-- that started with him within about 1260, 4 got him to the spot (minToSpot 0-70 at t=2129, 3043, 3226, 4321); a fight
-- ended one after 1s (t=2291) and he left one (t=3092). The pick runs again every second while no hold runs, so a
-- support still walking in is picked once it is within this distance (t=2732 and t=4300 started 2500-3100 away and
-- arrived; they start later instead).
SpreadRules.FOLLOWER_NEAR = 1200

-- Why a hero may not be the hold-back follower, or nil. Maintainer 2026-12-23 on #517: "agree, nobody. but this is not
-- specific to Io right? melee support like Largo should be into the fight and not left outside. or keep outside but
-- still cover allies in supporting range (healing, lick)". c: { name =, tethered =, pos = (team position 1-5),
-- melee = (GameValues.HeroAttack: AttackCapabilities melee), toGroup = (its distance to the wait group's centre; nil:
-- not measured) }. In order:
--   io / tether: a hero in NO_FOLLOWER, or one tethered to an ally now (modifier_wisp_tether: Rubick with a stolen
--     Tether);
--   core: pos 1-3 (no support fits: nobody is held, the cores stay with the group);
--   melee: a melee support (Largo, Earthshaker, Tusk, ...) fights in front, with the group;
--   far: a support farther than FOLLOWER_NEAR from the group's centre (game 243 review): it is not at the wait yet.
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
	if c.toGroup ~= nil and c.toGroup > SpreadRules.FOLLOWER_NEAR then
		return "far"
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

-- How far a support's spells reach in a push hold-back, so it stays in cast range of the fight: its longest ally spell
-- (Reach), or its longest unit- or point-target spell of any target team (a stun, a nuke) when that is longer. Returns
-- the reach and its spell's name, or nil, nil.
function SpreadRules.CastReach(spells)
	local best, bestName = SpreadRules.Reach(spells)
	for _, spell in ipairs(spells or {}) do
		local behavior = spell.behavior or 0
		if
			bit.band(behavior, BEHAVIOR_PASSIVE) == 0
			and bit.band(behavior, BEHAVIOR_UNIT_TARGET + BEHAVIOR_POINT) ~= 0
			and (spell.range or 0) > 0
			and (best == nil or spell.range > best)
		then
			best, bestName = spell.range, spell.name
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

-- Whether candidate c with this pick score ranks before other (otherScore; nil: none yet): lower score first, ties by id.
local function Better(score, c, otherScore, other)
	return otherScore == nil or score < otherScore or (score == otherScore and c.id < other.id)
end

-- The follower of a hold-back: candidates { id =, pos = (team position 1-5), speed =, skip = (FollowerSkip's why or
-- nil) }. Position 5 first, then 4 (the slower first, ties by id); a candidate with skip, or not pos 4 / 5, is never
-- picked. Returns the id (nil: nobody), the candidate that would have been picked without the skips (nil: none, or it
-- was picked), and the best support passed over only for standing far from the group (skip "far") when it would have
-- been picked over the follower had it been near, and is not that skipped one (nil otherwise). With Io as the pos 5,
-- Io is the skipped one, so a far pos 4 would not show on the skip line without the third value (game 243).
function SpreadRules.PickFollower(candidates)
	local best, bestScore = nil, nil
	local top, topScore = nil, nil
	local far, farScore = nil, nil
	for _, c in ipairs(candidates or {}) do
		-- Lower is better: pos 5, pos 4, then by movement speed.
		local score = c.pos == 5 and -2 or c.pos == 4 and -1 or 0
		score = score * 10000 + (c.speed or 0)
		if Better(score, c, topScore, top) then
			top, topScore = c, score
		end
		local fits = c.skip == nil and (c.pos == 4 or c.pos == 5)
		if fits and Better(score, c, bestScore, best) then
			best, bestScore = c, score
		end
		if c.skip == "far" and Better(score, c, farScore, far) then
			far, farScore = c, score
		end
	end
	local skipped = top ~= nil and top ~= best and top or nil
	if far ~= nil and (far == skipped or (best ~= nil and not Better(farScore, far, bestScore, best))) then
		far = nil
	end
	return best and best.id or nil, skipped, far
end

-- The Roshan take's prediction of the hold-back (maintainer 2026-12-27 on #518: "since the support no longer be able to
-- hit roshan from outside pit, do you need to adjust the strength calculation to start roshan?"). The fit is read at
-- the call and the commit, before the hold-back can start at the pit (game 257: Radiant committed at t=1438, and
-- Techies was held back from t=1453), and the caster's sight changes in between. So the threat is the first listed hero
-- in the enemy draft (spread.lua's draft entries { vs =, spell =, radius =, alive =, ult = }) alive with his spell not
-- known on cooldown, seen or not. nil: none.
function SpreadRules.TakeThreat(draft)
	for _, entry in ipairs(draft or {}) do
		if entry.alive and entry.ult ~= "cooldown" then
			return entry
		end
	end
	return nil
end

-- The member a Roshan take's hold-back would keep out: threat (TakeThreat), now (DotaTime), candidates (the members
-- the take counts, as PickFollower takes them, toGroup nil: they are not at the pit yet). The same gates as a hold's
-- start (HOLD_AFTER, MinGroup "roshan") and the same pick (PickFollower: a ranged pos 5, else 4; never Io, a core or a
-- melee support). Returns its id or nil.
function SpreadRules.HeldForTake(threat, now, candidates)
	candidates = candidates or {}
	if threat == nil or threat.ult == "cooldown" or (now or 0) < SpreadRules.HOLD_AFTER then
		return nil
	end
	if #candidates < SpreadRules.MinGroup("roshan") then
		return nil
	end
	return (SpreadRules.PickFollower(candidates))
end

-- The Roshan group fit's inputs with the held member (HeldForTake) counted by its spell damage only: no right-click
-- damage, no tanking HP, not in the average HP. members: { { id =, dps = (right-click per second), spellDps =, hp =,
-- maxHp =, roshDps = }, ... } (#87's TakeTimeNeeded members). Returns the members without the held one, their
-- right-click dps, the spell dps of all (the held one's included), and the held member (nil: none of them).
function SpreadRules.SplitHeld(members, heldId)
	local kept, groupDps, spellDps, held = {}, 0, 0, nil
	for _, member in ipairs(members or {}) do
		spellDps = spellDps + (member.spellDps or 0)
		if heldId ~= nil and member.id == heldId then
			held = member
		else
			kept[#kept + 1] = member
			groupDps = groupDps + (member.dps or 0)
		end
	end
	return kept, groupDps, spellDps, held
end

-- One step of the team's hold-back (once a second). hold: the current hold or nil ({ vs =, spell =, radius =,
-- follower =, since =, lastThreat = }). s: now, gameTime (DotaTime), rearmAt, threat (nil, or { vs =, spell =,
-- radius =, ult = }: a listed hero in the enemy draft, alive and out of sight; ult: its spell's UltState), groupN (the
-- largest waiting group's size), follower (the id PickFollower gave for that group), followerDist (its distance behind
-- the centre, FollowerDist), followerReach (its Reach, nil: none), vsAlive (the held hero is
-- alive), castAt (when the held hero's listed spell was last reported cast, seen or not, or nil: his other spells and
-- items do not count), fight (an ally at the group was hit by a hero just now), followerJoined (the hold's follower
-- walked into a fight since the hold started: a defend fight step, IsDefendFight, or the attack mode; it ends the hold
-- at once, not LEFT_AFTER later: game 243 t=2757-2759), casterNear (the held hero is in sight within SEEN_NEAR of the
-- group and his spell is not known on cooldown), followerOut (the hold's follower has no
-- wait in a group of its kind's MinGroup this pass, so it gets no hold-back spot: it left the wait, LEFT_AFTER), kind
-- (the largest group's kind: a push needs PUSH_MIN_GROUP and starts why=push, the others why=unseen; a hold keeps the
-- kind it started with).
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
		if s.followerJoined then
			return nil, "end", "joined"
		end
		if s.followerOut then
			hold.outSince = hold.outSince or now
			if now - hold.outSince >= SpreadRules.LEFT_AFTER then
				return nil, "end", "left"
			end
		else
			hold.outSince = nil
		end
		local threatened = s.casterNear or s.threat ~= nil and s.threat.vs == hold.vs
		if threatened and (s.groupN or 0) >= SpreadRules.MinGroup(hold.kind) then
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
		and (s.groupN or 0) >= SpreadRules.MinGroup(s.kind)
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
			kind = s.kind,
		},
			"start",
			s.kind == "push" and "push" or "unseen"
	end
	return nil, nil, nil
end

-- After a listed area spell landed with a hold-back follower (maintainer 2026-12-28 on #518): one decision, about
-- AFTER_DECIDE later (spread.lua). caught: our heroes the spell caught, the follower left out; caughtDead: how many of
-- them are dead now; ours / theirs: the heroes alive on each side (theirs < 0: not read). Returns "leave" (retreat at
-- once) with why "caught-dead" when most of the caught are dead, or "outnumbered" when the enemy has more alive;
-- else "join" (it casts from where it stands and rejoins) with why "even". Headless games 250-307: of 44 push casts
-- with the follower held out of the slam, it died 16 times within 12 s, mostly in the retreat mode, with no team gain.
function SpreadRules.AfterCast(caught, caughtDead, ours, theirs)
	if (caught or 0) > 0 and (caughtDead or 0) * 2 > caught then
		return "leave", "caught-dead"
	end
	if (theirs or -1) > (ours or 0) then
		return "leave", "outnumbered"
	end
	return "join", "even"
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
-- spot plus the offset, so the hold-back spot never sends the bot back and forth between a walk and a hold: the lane
-- hold and its walk, the outnumbered step back, the group-up hold and its direct walk, the high-ground rim spot, and #303's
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

-- Whether a defend step (defend.lua DefendStep: step, why, order; heroTarget: its attack target is a hero) walks the bot
-- into a fight with enemy heroes, which ends a hold-back whose follower takes it (HoldStep followerJoined). Game 243
-- t=2756-2759: Techies, just held back, took step=hg-fight (why=leash-back, order=move) at t=2757, Tazered himself at
-- t=2758, and Echo Slam caught him at t=2759 (area-cast hold=on out=no). Fights: the high-ground fight at the rim
-- (hg-fight, any order: the leash's walk back to the rim too), the fight at the building (lane-fight) and the walk to
-- heroes there (lane-defend why=heroes-at-building), and any attack order on a hero (the Ancient fight, the group-up
-- fight). A creep hit (lane-creep, lane-wave, hg-wave) is not one: that leave still ends the hold LEFT_AFTER later.
function SpreadRules.IsDefendFight(step, why, order, heroTarget)
	if step == "hg-fight" or step == "lane-fight" then
		return true
	end
	if step == "lane-defend" and why == "heroes-at-building" then
		return true
	end
	return order == "attack" and heroTarget == true
end

return SpreadRules
