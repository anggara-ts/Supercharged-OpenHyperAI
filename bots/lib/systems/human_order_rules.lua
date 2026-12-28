-- Shared bot system: pure rules for human orders (#222): what a human's ping or chat command means, whether the
-- bots agree with a ping, and which bots answer it. No bot API calls here, so tests/test_human_order_rules.lua can
-- run them with plain numbers; bots/lib/systems/human_orders.lua reads the world and acts on the results.
--
-- The maintainer's design (2026-11-23, issue #222), ping tiers by count: "refine ping response: 1 ping = ask / 2 ping
-- = force ally nearby ping / 3+ ping = force all ally accross map / response 'on my way' only when acknowledging. no
-- reply for 'cant do'". One ping is a request (ASK: the bots check it and may refuse); the same ping again within 3s
-- is FORCE NEAR (every bot within FORCE_NEAR_RADIUS or at that lane goes, whatever the checks say); a third is FORCE
-- ALL (every bot on the team goes, by TP when the walk is long). A chat command (`!push top`) is FORCE NEAR,
-- `!push top all` FORCE ALL. A ping is read by what is under it, whatever its type (game 075: a ping clicked on a
-- tower or a hero arrives as a non-normal ping); only a non-normal ping on empty ground, fog or next to an enemy wave
-- is the X-ping "danger, back off" (never forced).
local Rules = {}

-- The same spot (or the same target) pinged again within this many seconds, this close, is an insist: the next tier.
-- A push or defend ping chains with the one before when it reads as the same kind on the same lane, wherever it lands
-- (game 077: quick pings around our bottom tower landed 590-620 apart and never chained with a 300 radius).
-- Was 2 (maintainer 2026-11-23: "narrow it to 2 pings in 2 seconds"). Game 078, maintainer: "how does ping count
-- works? i think i need to ping 5+ to make it work for 2 pings". The pings reach the scripts spaced out even when
-- clicked fast (GetMostRecentPing times, gaps under 6s: game 077 51 gaps, min 1.0s, median 1.5s; game 078 median 1.5s,
-- 90th percentile 3.8s), so one gap over 2s restarted the chain and 5 clicks made two pairs. 3s lets each ping chain
-- to the one before; `insist-miss age=` logs the near misses.
Rules.INSIST_SECONDS = 3
Rules.INSIST_RADIUS = 600
-- A FORCE NEAR order takes every bot within this distance of the spot, or at the ordered lane (maintainer's "~4000").
Rules.FORCE_NEAR_RADIUS = 4000
-- A forced order still skips a bot under this HP (it joins once back at FORCE_REJOIN_HP), a dead bot (it joins when
-- it respawns) and a channelling one (a TP in progress: it joins when the channel ends).
Rules.FORCE_MIN_HP = 0.2
Rules.FORCE_REJOIN_HP = 0.5
-- An order's mode desire. A request (ASK_DESIRE): above farm (up to ~0.6) and laning (0.565 for a safe core), below a
-- base last stand (0.9) and a hurt bot's retreat; it fades from 60% HP to LEAVE_HP (the bot leaves it under that).
-- A forced order (FORCED_DESIRE; maintainer, game 078: the human insisting outranks the team's own calls, not
-- survival) is above the team's calls as the modes return them: the Roshan gather (mode_roshan_generic.lua, 0.96),
-- a defend last stand (defend.lua, 0.9), attack mode (up to 0.95), the strength push (0.78) and farm; and below the
-- hard retreat (mode_retreat_generic.lua, 0.98) and Valve's evasive maneuvers (1.00 in most game 06x-07x lines; a
-- running dodge that reads lower still wins, YieldToDodge). It
-- fades from 60% HP to FORCE_MIN_HP, and stays under the bot's own retreat desire when that is RETREAT_YIELD or more
-- (its 0.9 tower rules, or a pit walk-out at 0.96 from an open retreat PR). The kill push (push.lua, 0.99 after two kills) is capped under it
-- on the other lanes (Orders.CapForOrder).
Rules.ASK_DESIRE = 0.75
Rules.FORCED_DESIRE = 0.97
Rules.LEAVE_HP = 0.3
Rules.RETREAT_YIELD = 0.9

local function Remap(value, fromLow, fromHigh, toLow, toHigh)
	local t = (value - fromLow) / (fromHigh - fromLow)
	t = math.max(0, math.min(1, t))
	return toLow + (toHigh - toLow) * t
end

-- The mode desire of an order of `tier` for a bot at `hp` (0-1); `retreatDesire`: the bot's own retreat desire from
-- its last think, or nil. `outnumberedOnWay` (#306, Rules.OutnumberedOnWay / Rules.OnWayYield): a forced order then
-- lets go of the bot (0): the on-way back-off (Rules.OnWayBackDesire, in the assemble mode) walks it out instead.
function Rules.OrderDesire(tier, hp, retreatDesire, outnumberedOnWay)
	local forced = tier ~= nil and tier ~= "ask"
	if forced and outnumberedOnWay then
		return 0
	end
	local base = forced and Rules.FORCED_DESIRE or Rules.ASK_DESIRE
	local low = forced and Rules.FORCE_MIN_HP or Rules.LEAVE_HP
	local desire = base * Remap(hp or 1, low, 0.6, 0.6, 1)
	if forced and retreatDesire ~= nil and retreatDesire >= Rules.RETREAT_YIELD then
		desire = math.min(desire, retreatDesire - 0.02)
	end
	return desire
end

-- A forced order gives way to retreat on the way when outnumbered (#306; maintainer decision 2026-12-26: "sure the
-- bots can retreat than feed the enemies"). Game 254, t=2619-2626: under a force-all Roshan order Chaos Knight
-- walked from Radiant's mid barracks toward the pit at 96% HP; his retreat read 0.70 (`enemies1200=2 allies1200=3`),
-- the lane rule counted 3 of ours against 4 of theirs within 1200, the order held him at 0.97 and he was dead 3.5 s
-- later (`SHy-CORNERED enemies=4 allies=1`). While the bot is farther than ON_WAY_ARRIVE from the order's spot and
-- more enemy heroes than ours (the bot and humans included) are within ON_WAY_RADIUS of it, the order lets go of the
-- bot and a back-off walks it out of their reach (Rules.OnWayYield, Rules.OnWayBackDesire; a strong retreat keeps its
-- own mode). At the spot nothing changes (the game 078 rule: the human insisting outranks the team's calls).
-- ON_WAY_ARRIVE is at least ON_WAY_RADIUS, so enemy heroes standing at the spot itself (a contested pit, a sieged
-- tower) do not make a bot that is already there give way. Map estimates, not game data.
Rules.ON_WAY_RADIUS = 1600
Rules.ON_WAY_ARRIVE = 1600
-- The yield holds this long after the bot last counted outnumbered, so it does not flip between retreat and the order
-- every think (enemy heroes stay in the last-seen count 5 s after they were seen).
Rules.ON_WAY_HOLD_SECONDS = 3
-- ... and until the bot is this far from where it last counted outnumbered (the anchor): it has left the group's reach.
-- Game 256, t=5828-5837: the old yield only dropped the order (retreat=0.00 order=0.00); the attack mode (0.95) and the
-- farm mode kept the bots in the fight, and one read of fewer enemies at the same spot resumed the order (Life Stealer
-- t=5836 held=7.8 dist=2878, yielded again t=5837 at the same dist). A map estimate, not game data.
Rules.ON_WAY_BACK_DIST = 1200
-- One back-off step: this far, away from the enemy heroes it counted and toward our fountain.
Rules.ON_WAY_STEP = 800
-- No back-off within this distance of our own Ancient: walking toward the fountain there leads nowhere, and the base's
-- own modes (defend, last stand, retreat) decide once the order lets go. The enemy base's radius (ENEMY_BASE_RADIUS).
Rules.ON_WAY_HOME_RADIUS = 4000

-- Does a bot whose order gives way on the way back off (the assemble mode), `distToOurAncient` from our Ancient?
function Rules.OnWayBackWanted(distToOurAncient)
	return distToOurAncient == nil or distToOurAncient > Rules.ON_WAY_HOME_RADIUS
end
-- Orders to a fixed spot. A hero order (focus, gank, chase, fog) is about the fight with that hero, so being near
-- enemy heroes is the order itself; a danger back-off moves the bot away anyway.
Rules.ON_WAY_KINDS = { rosh = true, push = true, defend = true, farm = true, move = true, group = true }

-- Is a bot under an order of `kind` / `tier`, `dist` from the order's spot, with `enemies` enemy heroes and `allies`
-- of our heroes (itself included) within ON_WAY_RADIUS, outnumbered on its way?
function Rules.OutnumberedOnWay(kind, tier, dist, enemies, allies)
	if tier == nil or tier == "ask" or not Rules.ON_WAY_KINDS[kind or ""] then
		return false
	end
	if dist == nil or dist <= Rules.ON_WAY_ARRIVE then
		return false
	end
	return (enemies or 0) > math.max(1, allies or 1)
end

-- The yield with its hold: `outnumbered` now (Rules.OutnumberedOnWay), `heldUntil` (the last answer's hold end, or
-- nil), `now`, `movedBack`: how far the bot is from where it last counted outnumbered (nil: unknown, 0). Returns
-- whether the order yields, and the new hold end. It goes on after the hold only once the bot has left
-- (ON_WAY_BACK_DIST), not on one read of fewer enemies (they drop out of the last-seen count in the fog). Arriving ends
-- it at once (`arrived`).
function Rules.OnWayYield(outnumbered, heldUntil, now, arrived, movedBack)
	if arrived then
		return false, nil
	end
	if outnumbered then
		return true, now + Rules.ON_WAY_HOLD_SECONDS
	end
	if heldUntil == nil then
		return false, nil
	end
	if now < heldUntil or (movedBack or 0) < Rules.ON_WAY_BACK_DIST then
		return true, heldUntil
	end
	return false, nil
end

-- The on-way back-off's mode desire (the assemble mode, #306): the danger back-off's (Rules.DangerDesire: a forced
-- order's 0.97, above the attack mode that held the bots in game 256 at 0.95, outbidding a chase, farm or Roshan mode
-- seen holding the bot, `latch`, Rules.DangerLatch). A strong retreat (RETREAT_YIELD or more) keeps its mode: it moves
-- the bot away anyway, with its escape items and spells.
function Rules.OnWayBackDesire(retreatDesire, latch)
	return Rules.DangerDesire(retreatDesire, latch)
end

-- One back-off step from (hx, hy): ON_WAY_STEP along the sum of the unit vector away from the enemy heroes' centre
-- (ex, ey; nil: none known) and the unit vector toward our fountain (fx, fy). Returns the step's end x, y.
function Rules.OnWayBackStep(hx, hy, ex, ey, fx, fy)
	local dx, dy = 0, 0
	if ex ~= nil and ey ~= nil then
		local ax, ay = hx - ex, hy - ey
		local al = math.sqrt(ax * ax + ay * ay)
		if al > 0 then
			dx, dy = ax / al, ay / al
		end
	end
	local tx, ty = fx - hx, fy - hy
	local tl = math.sqrt(tx * tx + ty * ty)
	if tl > 0 then
		dx, dy = dx + tx / tl, dy + ty / tl
	end
	local dl = math.sqrt(dx * dx + dy * dy)
	if dl <= 0 then
		return fx, fy
	end
	return hx + dx / dl * Rules.ON_WAY_STEP, hy + dy / dl * Rules.ON_WAY_STEP
end

-- Out of the enemy base the group walks back together, spread (#306; maintainer decision 2026-12-26: "be careful when
-- walking together could caught by group damager"). Game 254, 43:39: a force-all Roshan order reached Dire at
-- Radiant's mid barracks; Life Stealer went down the lane, Earthshaker stayed, Chaos Knight walked alone through
-- Radiant's side and died. A forced Roshan order given while a bot stands within ENEMY_BASE_RADIUS of the enemy
-- ancient, with REGROUP_MIN_ENEMIES or more enemy heroes alive, first sends those bots to one waypoint on their lane
-- out of the enemy base; there they wait for each other at most REGROUP_WAIT_SECONDS, then go to the pit. Each walker
-- has its own slot at the waypoint, REGROUP_SPACING apart along the way home and REGROUP_LATERAL to either side, so one
-- area spell does not catch them all ("a few hundred units apart, not in one clump"). Map estimates, not game data:
-- an ancient to its T3 towers is about 1800-3000, to its mid T2 about 4500.
Rules.ENEMY_BASE_RADIUS = 4000
Rules.REGROUP_MIN_ENEMIES = 3
-- The waypoint: the first point of the bot's lane, walking home, this far from the enemy ancient.
Rules.REGROUP_OUT_DIST = 5500
Rules.REGROUP_WAIT_SECONDS = 8
-- A walker that has not reached its slot after this long goes on (stuck, or held by fights on the way).
Rules.REGROUP_WALK_SECONDS = 30
-- At its slot within REGROUP_ARRIVE; the others count as there within REGROUP_JOIN of the waypoint.
Rules.REGROUP_ARRIVE = 250
Rules.REGROUP_JOIN = 900
Rules.REGROUP_SPACING = 350
Rules.REGROUP_LATERAL = 175

-- Does a forced order of `kind` / `tier` start with a regroup for a bot in the enemy base (`inEnemyBase`), with
-- `enemiesAlive` enemy heroes alive?
function Rules.RegroupWanted(kind, tier, inEnemyBase, enemiesAlive)
	return kind == "rosh"
		and tier ~= nil
		and tier ~= "ask"
		and inEnemyBase == true
		and (enemiesAlive or 0) >= Rules.REGROUP_MIN_ENEMIES
end

-- The offsets of `n` walkers' slots from the waypoint, as { x, y } lists, for the unit direction (dirX, dirY) toward
-- home. Slot 1 is the waypoint's own spot, each next one REGROUP_SPACING farther back the way they come, alternately
-- REGROUP_LATERAL to the left and to the right: neighbours are about 490 apart, every other one 700.
function Rules.RegroupSlots(n, dirX, dirY)
	local slots = {}
	local perpX, perpY = -(dirY or 0), dirX or 0
	for k = 1, n or 0 do
		local along = -(k - 1) * Rules.REGROUP_SPACING
		local side = (k % 2 == 0) and Rules.REGROUP_LATERAL or -Rules.REGROUP_LATERAL
		slots[k] = { x = (dirX or 0) * along + perpX * side, y = (dirY or 0) * along + perpY * side }
	end
	return slots
end

-- A walker this far from the enemy ancient before it reached its slot is already out past the waypoint (it retreated,
-- TP'd or respawned): it goes on instead of walking back toward the enemy base.
function Rules.RegroupPassed(distToEnemyAncient)
	return distToEnemyAncient ~= nil and distToEnemyAncient >= Rules.REGROUP_OUT_DIST + Rules.REGROUP_JOIN
end

-- A forced Roshan order that replaces another (the human pings again; game 254: orders 39 and 40 one second apart)
-- keeps the running plan while it is this young (`planAge`, seconds), so the walkers keep their slots and their wait.
function Rules.RegroupFresh(planAge)
	return planAge ~= nil and planAge >= 0 and planAge < Rules.REGROUP_WALK_SECONDS + Rules.REGROUP_WAIT_SECONDS
end

-- A walker's step: "waypoint" (walking to its slot), "wait" (at its slot, others still coming) or "go" (on to the
-- spot). `arrivedAt`: when it reached its slot (nil: not yet); `walkedFor`: seconds since the regroup began;
-- `othersOut`: other walkers still on the order and not near the waypoint yet; `passed`: Rules.RegroupPassed.
function Rules.RegroupStep(arrivedAt, now, walkedFor, othersOut, passed)
	if arrivedAt == nil then
		if passed or (walkedFor or 0) >= Rules.REGROUP_WALK_SECONDS then
			return "go"
		end
		return "waypoint"
	end
	if (othersOut or 0) <= 0 or now - arrivedAt >= Rules.REGROUP_WAIT_SECONDS then
		return "go"
	end
	return "wait"
end

-- A dodge always wins over an order (#225, the lead's proposal when the maintainer asked whether forced orders
-- override defences). Valve's evasive maneuvers mode (kept on purpose, AGENTS.md) is readable only while it is the
-- bot's active mode, and it reads anywhere from 0.00 to 1.00 there (game 078 [SHy-DEFEND] mode=evasive_maneuvers/0.60,
-- 0.70, 0.79, 1.00 lines); a forced order at 0.97 would take the bot back from a dodge that dropped to 0.90-0.96.
-- While the evasive desire is EVASIVE_ACTIVE or more (0.00 reads are a dodge that already ended), the order stays
-- EVASIVE_MARGIN under it: 0.1 also covers the ~10% the active mode reads above its desire (mode_retreat_generic.lua,
-- OverEvasiveDesire). The order resumes on the first think after the dodge.
Rules.EVASIVE_ACTIVE = 0.1
Rules.EVASIVE_MARGIN = 0.1

-- The order's `desire` while the bot's evasive maneuvers mode runs at `evasiveDesire` (nil: not the active mode), and
-- whether it was cut for the dodge.
function Rules.YieldToDodge(desire, evasiveDesire)
	if evasiveDesire == nil or evasiveDesire < Rules.EVASIVE_ACTIVE then
		return desire, false
	end
	local cap = math.max(0, evasiveDesire - Rules.EVASIVE_MARGIN)
	if desire <= cap then
		return desire, false
	end
	return cap, true
end

-- Is a bot whose active mode runs at `modeDesire` too busy for a request (ask tier, desire `orderDesire`)? Game 078,
-- 24:11: Largo was picked for a camp ping while the team's Roshan gather (0.96) held him; he said "Clearing the camp"
-- and walked to Roshan. `mode`: the mode's short name, or nil for the modes that never count (attack and fights,
-- retreat, evasive maneuvers: their own states cover them). `orderMode`: the short name of the mode that carries out
-- the human's current order for this bot (nil: none); that mode is not busy, any other is (Largo had obeyed the camp
-- ping before the gather took him, so being on the order alone must not exempt a bot).
function Rules.IsBusy(mode, modeDesire, orderDesire, orderMode)
	return mode ~= nil and mode ~= orderMode and (modeDesire or 0) > (orderDesire or Rules.ASK_DESIRE)
end
-- A Roshan request in a base close-out (Orders.RoshBeatsPush): the whole team follows it (maintainer, 2026-12-25), so a
-- push does not keep a bot from it. Game 252 t=2905: three bots refused the ping as `busy:push-mid`. The other states
-- (a fight, a retreat, low HP, a defence) stay. Changes the candidates' states; returns how many it freed.
function Rules.FreePushers(cands)
	local freed = 0
	for _, cand in ipairs(cands or {}) do
		if type(cand.state) == "string" and cand.state:match("^busy:push%-") ~= nil then
			cand.state = "ok"
			freed = freed + 1
		end
	end
	return freed
end
-- A forced order lasts long enough for the farthest bot to get there (ETA + FORCE_SLACK_SECONDS), within
-- ORDER_SECONDS..FORCE_MAX_SECONDS.
Rules.FORCE_SLACK_SECONDS = 15
Rules.FORCE_MAX_SECONDS = 60
-- When nobody goes, one bot says why, at most this often per team (maintainer: "no reply for 'cant do'").
Rules.REFUSAL_CHAT_SECONDS = 30
-- How long an order lasts when nothing ends it earlier (design: "~20-30s or until done").
Rules.ORDER_SECONDS = 25
Rules.DANGER_SECONDS = 6
-- A danger ping moves the bots within DANGER_RADIUS away until they are DANGER_SAFE from it (maintainer, game 075:
-- "bots within ~1200 back off"); it needs no responders.
Rules.DANGER_RADIUS = 1200
Rules.DANGER_SAFE = 1500
-- The back-off's mode desire (#222). It was a request's desire + 0.05 (at most 0.85), so the bots the X-ping is about
-- never moved: since game 080 none of 19 danger pings affected a bot, and every bot within DANGER_RADIUS was
-- `ignore/busy:push-mid` (game 080 t=2094-2101: Largo 793-1404 from the spot, pushing mid). A bot held by a team
-- call (push, farm, laning, Roshan) now backs off at a forced order's level, above those calls (see the list at
-- FORCED_DESIRE), for the few seconds until it is DANGER_SAFE away; it stays under the bot's own strong retreat.
Rules.DANGER_DESIRE = Rules.FORCED_DESIRE

-- A danger ping beats a chase, farming and a Roshan take, even one already hitting Roshan (maintainer decision,
-- 2026-12-23: "X ping interrupt chase, farming, and roshan even already fight. human may see danger that may compromise
-- the whole team"). 0.97 is not enough for some of them: game 236 showed Roshan at up to 1.00 (finishing), team roam at
-- 1.02 and Valve's own attack mode at up to 1.22 (Bloodseeker, `[SHy-DEATH] ... mode=attack/1.22`), and no script can
-- cap Valve's attack mode. So while one of these modes holds a bot under a back-off, the back-off outbids it by
-- DANGER_OUTBID (desires above 1 are accepted: docs/BOT_API_RUNTIME.md, retreat's 1.10). Tower defence is not in the
-- list: a defending bot is not asked and leaves the back-off when a defence takes it (maintainer decision, 2026-12-23:
-- "X-ping do not take off defend"; Rules.IsDefendState).
Rules.DANGER_OUTBID = 0.02
-- The chase modes are the ones Fu.IsGoingOnSomeone counts (attack, team roam, Valve's roam, ally-defend).
Rules.DANGER_OUTBID_MODES = {
	attack = true,
	["team-roam"] = true,
	roam = true,
	["ally-defend"] = true,
	farm = true,
	roshan = true,
}

-- The back-off's outbid after the bot was seen in `modeName` at `modeDesire` (one of Rules.DANGER_OUTBID_MODES),
-- from the outbid so far (`latch`, nil at first). Any other mode leaves it as it is. It only goes up during one
-- back-off (a Roshan take's desire rises as Roshan's HP falls).
function Rules.DangerLatch(latch, modeName, modeDesire)
	if not Rules.DANGER_OUTBID_MODES[modeName or ""] or modeDesire == nil then
		return latch
	end
	return math.max(latch or 0, modeDesire + Rules.DANGER_OUTBID)
end

-- The back-off's desire; `retreatDesire`: the bot's own retreat desire from its last think, or nil; `latch`: the
-- outbid of the mode it beats (Rules.DangerLatch), or nil. A strong retreat (RETREAT_YIELD or more) keeps its mode:
-- it moves the bot away anyway.
function Rules.DangerDesire(retreatDesire, latch)
	local desire = math.max(Rules.DANGER_DESIRE, latch or 0)
	if retreatDesire ~= nil and retreatDesire >= Rules.RETREAT_YIELD then
		desire = math.min(desire, retreatDesire - 0.02)
	end
	return desire
end
-- Lane orders (push / defend) during the laning stage (maintainer, game 075: "before ~10:00 don't pull a support
-- across the map for a lane push"): the ordered lane's own bots and bots within LANE_NEAR of the target come first;
-- a support off that lane farther than FAR_SUPPORT is not asked for a push. Estimates from the map, not game data
-- (a lane's T1 to the next lane's T1 is ~7000-9000; game 075 Largo was 14016 away, Puck in mid 6689).
Rules.LANING_SECONDS = 600
Rules.LANE_NEAR = 2000
Rules.FAR_SUPPORT = 5000
-- A push request before this game time is refused ("still laning", design: <5:00).
Rules.EARLY_SECONDS = 300
-- What a ping is "on": the nearest thing within these radii of the ping spot. Estimates from the map, not game data:
-- a camp ping lands on the creeps (game 074: 177 from the camp spot), a building ping on the model.
Rules.HERO_RADIUS = 500
Rules.ROSHAN_RADIUS = 600
Rules.ENEMY_BUILDING_RADIUS = 700
Rules.OUR_BUILDING_RADIUS = 800
Rules.WAVE_RADIUS = 600
Rules.CAMP_RADIUS = 600
-- A fog ping is a "chase here" when an enemy hero was seen this recently this close to it.
Rules.CHASE_SEEN_SECONDS = 5
Rules.CHASE_RADIUS = 1000

-- Chat commands. Names checked against the other commands (`!pos`, `!Npos`, `!about`, `!pick`, `!ban`, `!sp`,
-- `!speak`, `!chatty`): none starts with these words. `!stop` cancels the order (maintainer,
-- 2026-11-24: "replace !no with !stop"; `!no` is gone, not an alias). The match is on the whole first word, so
-- `!sp` / `!speak` (matched by find in ability_item_usage_generic.lua) never see `!stop`: "!stop" holds no "!sp".
local COMMANDS = {
	["!push"] = "push",
	["!def"] = "defend",
	["!defend"] = "defend",
	["!rosh"] = "rosh",
	["!roshan"] = "rosh",
	["!group"] = "group",
	["!stop"] = "stop",
}
local LANE_WORDS = {
	top = "top",
	t = "top",
	mid = "mid",
	m = "mid",
	middle = "mid",
	bot = "bot",
	b = "bot",
	bottom = "bot",
}

-- "!push top" -> { kind = "push", lane = "top", all = false, cmd = "!push" }; "!push top all" -> the same with all =
-- true (FORCE ALL; without it FORCE NEAR); "!push" -> { kind = "push" } (no lane: the bots ask which, naming `cmd`,
-- the command word as typed); "!rosh all", "!group all", "!def mid all" likewise; "!stop" takes no words. Any other
-- text -> nil.
function Rules.ParseChat(text)
	if type(text) ~= "string" then
		return nil
	end
	local command = text:lower():match("^%s*(.-)%s*$")
	local word, rest = command:match("^(!%a+)%s*(.*)$")
	local kind = word ~= nil and COMMANDS[word] or nil
	if kind == nil then
		return nil
	end
	local all, words = false, {}
	for token in rest:gmatch("%S+") do
		if token == "all" and kind ~= "stop" then
			all = true
		else
			words[#words + 1] = token
		end
	end
	if kind == "push" or kind == "defend" then
		local lane = #words == 1 and LANE_WORDS[words[1]] or nil
		return { kind = kind, lane = lane, all = all, cmd = word }
	end
	if #words > 0 then
		return nil
	end
	return { kind = kind, all = all, cmd = word }
end

-- Kinds whose repeated pings chain by lane (the order goes to that lane's front building wherever the ping lands).
Rules.LANE_INSIST_KINDS = { push = true, defend = true }

-- Is `ping` the same ping as `prev` again (an insist)? Both: { time =, x =, y =, targetKey =, kind =, lane =,
-- normal = }. A push / defend ping on the same lane as the one before always is (any spot, any ping type); otherwise
-- the ping type must match and the target or the spot (within INSIST_RADIUS) must be the same.
function Rules.IsInsist(prev, ping)
	if prev == nil or ping == nil or prev.time == nil or ping.time == nil or prev.time == ping.time then
		return false
	end
	local age = ping.time - prev.time
	if age <= 0 or age > Rules.INSIST_SECONDS then
		return false
	end
	if
		Rules.LANE_INSIST_KINDS[ping.kind]
		and ping.lane ~= nil
		and prev.kind == ping.kind
		and prev.lane == ping.lane
	then
		return true
	end
	if prev.normal ~= ping.normal then
		return false
	end
	if prev.targetKey ~= nil and prev.targetKey == ping.targetKey then
		return true
	end
	local dx, dy = (ping.x or 0) - (prev.x or 0), (ping.y or 0) - (prev.y or 0)
	return dx * dx + dy * dy <= Rules.INSIST_RADIUS * Rules.INSIST_RADIUS
end

-- How many pings in a row `ping` is: the previous ping's count + 1 when it is the same ping again (Rules.IsInsist:
-- each within INSIST_SECONDS of the one before), else 1. `prev.count` nil counts as 1.
function Rules.PingCount(prev, ping)
	if Rules.IsInsist(prev, ping) then
		return (prev.count or 1) + 1
	end
	return 1
end

-- The tier for a ping count: 1 "ask", 2 "force-near", 3+ "force-all".
function Rules.Tier(count)
	if (count or 1) >= 3 then
		return "force-all"
	elseif (count or 1) == 2 then
		return "force-near"
	end
	return "ask"
end

-- A building's lane and tier from its unit name ("npc_dota_badguys_tower2_top", "..._melee_rax_bot",
-- "..._fort"). Returns lane ("top" / "mid" / "bot"), tier (1-4 towers, 3 barracks, 5 the Ancient), or nil for
-- fillers and anything that is not a lane building.
function Rules.BuildingInfo(name)
	if type(name) ~= "string" or name:find("fillers") then
		return nil
	end
	if not (name:find("goodguys") or name:find("badguys")) then
		return nil
	end
	local tier = nil
	local towerTier = name:match("tower(%d)")
	if towerTier ~= nil then
		tier = tonumber(towerTier)
	elseif name:find("_rax") then
		tier = 3
	elseif name:find("_fort") then
		tier = 5
	else
		return nil
	end
	local lane = "mid"
	if name:find("_top") then
		lane = "top"
	elseif name:find("_bot") then
		lane = "bot"
	end
	return lane, tier
end

-- The camp nearest to (x, y) within CAMP_RADIUS: `camps` is a list of { x =, y = } (GetNeutralSpawners()
-- locations). Returns the index and the distance, or nil.
function Rules.NearestCamp(camps, x, y)
	local bestIndex, bestDist = nil, Rules.CAMP_RADIUS
	for i, camp in ipairs(camps or {}) do
		local dx, dy = camp.x - x, camp.y - y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist <= bestDist then
			bestIndex, bestDist = i, dist
		end
	end
	if bestIndex == nil then
		return nil
	end
	return bestIndex, bestDist
end

-- What a ping means: what is under it first (a hero, Roshan, a camp, a building), whatever the ping type; then a
-- non-normal ping is danger, even next to an enemy wave; then a wave, fog or open ground. `f` (facts about the spot):
--   normal          a normal ping (false: a ping on a unit, or the X / danger ping on empty ground)
--   enemyHero       a visible enemy hero within HERO_RADIUS; enemyHeroInFight: an ally hero is fighting near it
--   roshan          the spot is at the Roshan pit
--   enemyBuildingDist / ourBuildingDist  distance to the nearest enemy / our lane building in range (nil: none)
--   waveSide        "theirs" (an enemy wave nearer their Ancient) / "ours" (nearer ours) / nil (no enemy wave)
--   campDist        distance to the nearest camp in range (nil: none)
--   visible         the spot is in our vision
--   recentEnemySeen an enemy hero was seen within CHASE_SEEN_SECONDS within CHASE_RADIUS of a fogged spot
-- Returns one of: focus, gank, rosh, push, defend, farm, chase, fog, move, danger.
function Rules.Classify(f)
	if f.enemyHero then
		return f.enemyHeroInFight and "focus" or "gank"
	end
	if f.roshan then
		return "rosh"
	end
	local buildingDist = math.min(f.enemyBuildingDist or math.huge, f.ourBuildingDist or math.huge)
	if f.campDist ~= nil and f.campDist < buildingDist then
		return "farm"
	end
	if f.enemyBuildingDist ~= nil and f.enemyBuildingDist <= (f.ourBuildingDist or math.huge) then
		return "push"
	end
	if f.ourBuildingDist ~= nil then
		return "defend"
	end
	-- An X-ping by an enemy wave is a danger ping, not the wave's push / defend (maintainer decision, 2026-12-23: "yes
	-- X-ping should win over creep fight"). A ping clicked on a creep arrives non-normal too, so it reads as danger now.
	if not f.normal then
		return "danger"
	end
	if f.waveSide == "theirs" then
		return "push"
	elseif f.waveSide == "ours" then
		return "defend"
	end
	if not f.visible then
		return f.recentEnemySeen and "chase" or "fog"
	end
	return "move"
end

-- Does the team agree with a request? `tier`: "ask" (a single ping: checked) or "force-near" / "force-all" (a ping
-- repeated, or a chat command: the checks below are skipped). `f`:
--   now             DotaTime()
--   aliveAllies     our heroes alive (the human too)
--   available       our bots that could go (alive, not retreating / low / holding the base)
--   enemiesNear     enemy heroes seen near the target
--   baseUnderAttack our base is under siege (defend.lua Defend.GetBaseSiege) and the order is elsewhere
--   tier            the target building's tier (push)
--   ourCreepsNear   our wave is near the target building (push)
--   roshanAlive     (rosh)
-- Roshan respawns 8-11 minutes after his death (turbo: half). Fu.IsRoshanAlive answers "alive" only after the
-- longest wait (11 min), so between 8 and 11 minutes he may be up and the bots can't tell. A human's `!rosh` / Roshan
-- ping is refused only while he is surely dead (under the shortest wait). Game 082, 24:05: Roshan was up (the
-- maintainer saw him), killed at 14:12, and `!rosh` got "Roshan is dead" (maintainer: "they dont react to !rosh or
-- saying roshan is dead. rosh is up"). The 8-11 min window is the commonly cited respawn time, not read from game data.
Rules.ROSHAN_MIN_RESPAWN = 8 * 60
-- killTime: GetRoshanKillTime() (0 = never killed); now: DotaTime(). True only while Roshan is surely dead.
function Rules.RoshanSurelyDead(killTime, now, turbo)
	if killTime == nil or killTime <= 0 or now == nil then
		return false
	end
	local wait = turbo and Rules.ROSHAN_MIN_RESPAWN / 2 or Rules.ROSHAN_MIN_RESPAWN
	return now - killTime < wait
end

-- Is the living team strong enough for a human's Roshan order (#306; maintainer, 2026-12-27: "all roshan ping should
-- not wait for dead bots. reject if current living power not enough")? Every Roshan order, a ping or `!rosh`, asked
-- or forced, is checked once when it starts, with the team's own reads: the damage (Fu.HasEnoughDPSForRoshan) and the
-- group fit (RoshanRules.GroupFit) of the living allies that could join (human_orders.lua RoshanPower). Before, a
-- forced order skipped every check and only the commit fit at the pit could drop it, after the walk. `p`: { known =
-- (we could read their damage), running = (Roshan is being hit: seen under RUNNING_ROSHAN_HP), dpsOk =, fitOk = }.
-- Returns true (strong enough), false (too weak: `f.roshPower` for Rules.Check) or nil (not checked) and why.
-- A take that runs is not stopped here: the fit checks the HP of a group that fights him (group-hurt), and the pit's own
-- fit decides that.
Rules.RUNNING_ROSHAN_HP = 0.95
function Rules.RoshanPower(p)
	if p == nil or not p.known then
		return nil, "unknown"
	end
	if p.running then
		return nil, "take-running"
	end
	if not p.dpsOk then
		return false, "dps"
	end
	if not p.fitOk then
		return false, "fit"
	end
	return true, "ok"
end

-- Is the living team strong enough for a human's Tormentor order (#306; maintainer, 2026-12-27: "is there any power
-- calculation for tormentor like roshan? they may reject if too weak (excluding the dead ones)")? Game 272, 42:09: a
-- Tormentor ping from the dead human (Weaver) went with a second core dead (Terrorblade), so the one living core read
-- 70 damage (Primal Beast, `damage-parts` t=2525); four bots hit it 27 s, fell to 24-41%
-- HP and the order timed out after 95 s. Every Tormentor order, a ping or a chat command, asked or forced, is checked
-- once when it starts against the living allies that would come (human_orders.lua TormentorPower), with the two gates
-- the Tormentor mode's own call has (mode_assemble_with_humans_generic.lua):
--   * the right-click damage (X.IsGoodRighClickDamage): the cores' attack damage x attack speed, weighted by damage
--     rank (TORMENTOR_DAMAGE_WEIGHT, Rules.TormentorRankedDamage), at TORMENTOR_DAMAGE_BAR or more. The mode keeps
--     each core's best reading (a dead
--     core's too) and drops the bar after the team's first take; here only the living joiners' damage now counts, and
--     the bar holds for every take (in game 272 the team had taken one already: the mode's read would have let it go).
--   * the group by the kill time (X.IsEnoughAllies): before the team's first take five, or four with two cores; after
--     it three; a core among them either way.
-- A joiner: a living hero, not an illusion, not held at our Ancient; a bot over TORMENTOR_JOIN_HP (X.IsTeamHealthy's
-- bar), the human who made the order, another human only when he stands at the spot. `p`: { known = (their damage
-- could be read), running = (a Tormentor order runs, or ours hit it), damage =, n = (joiners), cores =, firstTake = }.
-- Returns true (strong enough), false (too weak: `f.tormentorPower` for Rules.Check) or nil (not checked) and why.
Rules.TORMENTOR_DAMAGE_BAR = 500
Rules.TORMENTOR_DAMAGE_WEIGHT = { [1] = 0.5, [2] = 0.25, [3] = 0.25 }
Rules.TORMENTOR_JOIN_HP = 0.5
Rules.TORMENTOR_FIRST_ALLIES = 5
Rules.TORMENTOR_FIRST_WITH_CORES = 4
Rules.TORMENTOR_FIRST_CORES = 2
Rules.TORMENTOR_LATER_ALLIES = 3

-- One core's reading: attack damage x attack speed (not weighted: Rules.TormentorRankedDamage weighs it by rank).
function Rules.TormentorCoreDamage(attackDamage, attackSpeed)
	return (attackDamage or 0) * (attackSpeed or 0)
end

-- The joiners' damage from the cores' readings, weighted by damage rank, not lobby position (game 273; maintainer,
-- 2026-12-27: "sure by damage rank"). At 44:01 and 46:05 a full-HP Dire of five was refused at dmg=469 and 492 against
-- 500: the human Weaver, its strongest core (raw 952-1044), counted a quarter as pos 2 and Necrophos (raw 248) a half as
-- pos 1; by rank the same readings make 645 and 691. Who is a core is unchanged (pos 1-3, a human by his slot).
-- readings: a list of { name =, damage = } (raw). Sorted high to low (a tie by name); rank i weighs
-- TORMENTOR_DAMAGE_WEIGHT[i], a fourth or later 0. Ranking gives the biggest weight to the biggest reading, so the total
-- is never lower than the position-weighted one. Returns the total and the ranked list { { name =, damage =, weight = } }.
function Rules.TormentorRankedDamage(readings)
	local ranked = {}
	for _, reading in ipairs(readings or {}) do
		ranked[#ranked + 1] = { name = tostring(reading.name), damage = reading.damage or 0 }
	end
	table.sort(ranked, function(a, b)
		if a.damage ~= b.damage then
			return a.damage > b.damage
		end
		return a.name < b.name
	end)
	local total = 0
	for i, entry in ipairs(ranked) do
		entry.weight = Rules.TORMENTOR_DAMAGE_WEIGHT[i] or 0
		total = total + entry.damage * entry.weight
	end
	return total, ranked
end

-- The log field rank=<name>:<weight>,... ("-" with no core).
function Rules.TormentorRankText(ranked)
	local parts = {}
	for _, entry in ipairs(ranked or {}) do
		parts[#parts + 1] = string.format("%s:%.2f", entry.name, entry.weight or 0)
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- The group bar by the kill time (X.IsEnoughAllies): `n` joiners with `cores` cores; `firstTake`: the team has not
-- taken the Tormentor yet.
function Rules.TormentorAlliesOk(n, cores, firstTake)
	n, cores = n or 0, cores or 0
	if cores < 1 then
		return false
	end
	if firstTake then
		return n >= Rules.TORMENTOR_FIRST_ALLIES
			or (n >= Rules.TORMENTOR_FIRST_WITH_CORES and cores >= Rules.TORMENTOR_FIRST_CORES)
	end
	return n >= Rules.TORMENTOR_LATER_ALLIES
end

function Rules.TormentorPower(p)
	if p == nil or not p.known then
		return nil, "unknown"
	end
	if p.running then
		return nil, "take-running"
	end
	if (p.damage or 0) < Rules.TORMENTOR_DAMAGE_BAR then
		return false, "damage"
	end
	if not Rules.TormentorAlliesOk(p.n, p.cores, p.firstTake) then
		return false, "allies"
	end
	return true, "ok"
end

-- Returns "go" or "refuse", and the reason.
function Rules.Check(kind, tier, f)
	if kind == "rosh" and f.roshanAlive == false then
		return "refuse", "roshan-dead"
	end
	if (f.available or 0) == 0 and kind ~= "danger" then
		return "refuse", "nobody-free"
	end
	-- The living team is too weak for Roshan (Rules.RoshanPower): forced orders too.
	if kind == "rosh" and f.roshPower == false then
		return "refuse", "too-weak-roshan"
	end
	-- ... and for the Tormentor (Rules.TormentorPower).
	if kind == "tormentor" and f.tormentorPower == false then
		return "refuse", "too-weak-tormentor"
	end
	if tier ~= "ask" then
		return "go", "forced"
	end
	if kind == "push" or kind == "gank" or kind == "rosh" or kind == "farm" then
		if f.baseUnderAttack then
			return "refuse", "base-under-attack"
		end
	end
	if kind == "push" or kind == "rosh" then
		if (f.now or 0) < Rules.EARLY_SECONDS then
			return "refuse", "too-early"
		end
		if (f.aliveAllies or 0) < 3 then
			return "refuse", "too-few-alive"
		end
	end
	if kind == "push" or kind == "gank" or kind == "rosh" then
		if (f.enemiesNear or 0) > (f.available or 0) + (f.humanNear and 1 or 0) then
			return "refuse", "outnumbered"
		end
	end
	if kind == "push" and (f.tier or 1) >= 2 and not f.ourCreepsNear then
		return "refuse", "no-creeps"
	end
	return "go", "agree"
end

-- How many bots an order needs (design: as many as the target needs, more near the enemy base).
function Rules.Need(kind, f)
	local enemies = f.enemiesNear or 0
	if kind == "farm" or kind == "fog" or kind == "move" then
		return 1
	elseif kind == "gank" or kind == "chase" then
		return math.max(2, math.min(4, enemies + 1))
	elseif kind == "push" then
		local need = (f.tier or 1) <= 1 and 2 or ((f.tier or 1) == 2 and 3 or 5)
		return math.min(5, math.max(need, enemies + 1))
	elseif kind == "defend" then
		return math.max(2, math.min(5, enemies + 1))
	end
	-- focus, rosh, group, danger: everyone in range.
	return 5
end

-- How far a bot may be from the target to answer (beyond: not asked). Focus and danger are about the fight there.
local MAX_DISTANCE = { focus = 2000, chase = 1500, danger = Rules.DANGER_RADIUS, gank = 6000, move = 4000 }
function Rules.MaxDistance(kind)
	return MAX_DISTANCE[kind] or math.huge
end

-- A short errand (#306 round 9, maintainer 2026-12-28: count a bot on a short errand, rune, ward, item, shop, as coming
-- in the Roshan power read): the short mode names (human_orders.lua BUSY_MODE_NAMES) of one. The power read counts
-- every living bot wherever it is, so a bot on one is counted already; the read's line names them (errand=).
Rules.ERRAND_MODES = { rune = true, ward = true, item = true, shop = true }
function Rules.IsErrand(modeName)
	return modeName ~= nil and Rules.ERRAND_MODES[modeName] == true
end

-- A bot's state for an order. `b`: alive, hp (0-1), retreating, inFight, losing, holdingBase, busy (the short name
-- of an active mode above a request's desire, Rules.IsBusy, else nil).
-- Returns ok, fight, losing, retreat, low-hp, dead, base or busy:<mode> (a request skips it; a forced order takes it).
Rules.LOW_HP = 0.35
function Rules.BotState(b)
	if not b.alive then
		return "dead"
	end
	if b.retreating then
		return "retreat"
	end
	if (b.hp or 1) < Rules.LOW_HP then
		return "low-hp"
	end
	if b.holdingBase then
		return "base"
	end
	if b.inFight then
		return b.losing and "losing" or "fight"
	end
	if b.busy ~= nil then
		return "busy:" .. tostring(b.busy)
	end
	return "ok"
end

-- A bot in a tower defence mode (busy:defend-<lane>) is not taken off it by a danger ping (maintainer decision,
-- 2026-12-23: "X-ping do not take off defend"); the ally-defend mode (busy:ally-defend, going on the hero that hits an
-- ally) is a chase and backs off.
function Rules.IsDefendState(state)
	return type(state) == "string" and state:sub(1, 12) == "busy:defend-"
end

-- What a bot in `state` does with an order of `kind`: "obey", "queue" (after its fight) or "ignore".
-- A fighting bot finishes its fight first (a focus or chase call is about that fight, so it obeys); a bot losing
-- its fight may leave it for an order. A danger ping (the X-ping) is about the bots that are not fighting: one busy
-- with a team call (push, farm, laning, Roshan) backs off too (#222: busy bots ignored it, so nobody ever moved), and
-- so does a chasing one (`chasing`: going on a hero, and no hero has hit it for a moment; maintainer decision,
-- 2026-12-23: "X ping interrupt chase"); a bot trading in a fight, retreating, low, dead, holding the base or in a
-- tower defence (Rules.IsDefendState) does not. Every other kind treats a chase as the fight it is. A bot already at
-- the ordered lane (`atLane`: its own lane in the laning stage, or within LANE_NEAR of the target) obeys a push or
-- defend there even while it trades: it is already there (game 075: Alchemist, harassed by Undying in the bottom
-- lane, was left out of `!push bot`). Retreating, low, dead and base-holding bots don't go.
function Rules.Answer(kind, state, atLane, chasing)
	if state == "ok" then
		return "obey"
	end
	if kind == "danger" and type(state) == "string" and state:sub(1, 5) == "busy:" then
		-- A tower defence keeps defending (maintainer decision, 2026-12-23: "X-ping do not take off defend").
		return Rules.IsDefendState(state) and "ignore" or "obey"
	end
	if kind == "danger" and chasing and (state == "fight" or state == "losing") then
		return "obey"
	end
	if state == "fight" or state == "losing" then
		if kind == "focus" or kind == "chase" or kind == "danger" then
			return kind == "danger" and "ignore" or "obey"
		end
		if atLane and (kind == "push" or kind == "defend") then
			return "obey"
		end
		return state == "losing" and "obey" or "queue"
	end
	return "ignore"
end

-- What a bot does with a forced order: "obey", or "queue" and why (it joins later): dead (on respawn), channel (a
-- TP in progress: when it ends) or low-hp (under FORCE_MIN_HP: once back at FORCE_REJOIN_HP). A fight, a retreat or
-- holding the base does not stop a forced bot. `c`: { state =, hp =, channeling = }.
function Rules.ForceAnswer(c)
	if c.state == "dead" then
		return "queue", "dead"
	end
	if c.channeling then
		return "queue", "channel"
	end
	if (c.hp or 1) < Rules.FORCE_MIN_HP then
		return "queue", "low-hp"
	end
	return "obey"
end

-- May a bot queued for a forced order (`why`: dead / channel / low-hp) join it now? `c`: { state =, hp =,
-- channeling = } now.
function Rules.ForceRejoin(why, c)
	if Rules.ForceAnswer(c) ~= "obey" then
		return false
	end
	return why ~= "low-hp" or (c.hp or 1) >= Rules.FORCE_REJOIN_HP
end

-- Picks the responders. `cands`: list of { id =, dist =, state =, core =, lane =, hp =, channeling =, onLane =,
-- chasing = }
-- (lane: the bot's own lane, "top" / "mid" / "bot"; onLane: the bot stands on the ordered lane; chasing: see
-- Rules.Answer). `ctx` (optional):
-- { lane = the ordered lane, now = DotaTime(), tier = "ask" (default) / "force-near" / "force-all" }.
-- Ask: for a lane order (push / defend with a lane), bots at that lane first (its own laners in the laning stage, or
-- within LANE_NEAR of the target); then nearest first (a core first for a camp: a core within CORE_FIRST_SLACK
-- farther than the nearest support still gets it), up to `need`. Only bots in the force-near range are asked
-- (Rules.InNearRange: within FORCE_NEAR_RADIUS, or at / on the ordered lane; game 079, 5:50: one ping on the mid
-- tower pulled Alchemist 7509 away out of the bottom lane); far bots come on force all. A Roshan ping is the
-- exception: the take needs the team. Bots beyond MaxDistance, and in the laning stage a support off the lane
-- farther than FAR_SUPPORT from a push, are not asked either ("far").
-- Force near: every bot within FORCE_NEAR_RADIUS or at / on the ordered lane; force all: every bot. Both ignore
-- `need` (a camp still takes one bot), MaxDistance and the far-support rule, and the bot's state (Rules.ForceAnswer:
-- only dead, channelling and very low bots queue). A dead bot is not near anything: force near leaves it out.
-- Returns obey (list of ids), queue (ids), ignore (list of { id =, why = }) and every candidate's answer in the
-- order of preference: { id =, state =, dist =, answer = obey | queue | ignore | far | spare (free, not needed) |
-- wait (fighting, not needed), why = (queue: why it waits) }.
Rules.CORE_FIRST_SLACK = 2500
function Rules.PickResponders(kind, cands, need, ctx)
	ctx = ctx or {}
	local tier = ctx.tier or "ask"
	local forced = tier ~= "ask" and kind ~= "danger"
	local maxDist = Rules.MaxDistance(kind)
	local laneOrder = (kind == "push" or kind == "defend") and ctx.lane ~= nil
	local laning = ctx.now ~= nil and ctx.now < Rules.LANING_SECONDS
	if forced and kind ~= "farm" then
		need = math.huge
	end
	local function atLane(c)
		return laneOrder and ((laning and c.lane == ctx.lane) or c.dist <= Rules.LANE_NEAR)
	end
	-- A Roshan order counts as near for every living bot, so force near (`!rosh`, two pings on the pit) takes the
	-- whole team like one ask ping on the pit does (live game 1207f6c, 67:10: `!rosh` while the team pushed mid ~6900
	-- from the pit got `refuse why=nobody-free`, one ask ping 3 s later went with two bots; maintainer: "i typed !rosh
	-- ... they did not respond. only when i pinged roshan they replied"). A dead bot is never asked nor waited for, under
	-- force all neither (below).
	local function nearRange(c)
		return kind == "rosh" or c.dist <= Rules.FORCE_NEAR_RADIUS or atLane(c) or (laneOrder and c.onLane == true)
	end
	local function forcedIn(c)
		return tier == "force-all" or nearRange(c)
	end
	local sorted = {}
	for _, c in ipairs(cands or {}) do
		sorted[#sorted + 1] = c
	end
	local function key(c)
		if kind == "farm" and c.core then
			return c.dist - Rules.CORE_FIRST_SLACK
		end
		return c.dist
	end
	table.sort(sorted, function(a, b)
		local la, lb = atLane(a), atLane(b)
		if la ~= lb then
			return la
		end
		local ka, kb = key(a), key(b)
		if ka == kb then
			return a.id < b.id
		end
		return ka < kb
	end)
	-- Free bots first; bots still fighting fill the places left (they go after the fight).
	local obey, queue, ignore, waiting, decisions = {}, {}, {}, {}, {}
	for _, c in ipairs(sorted) do
		local here = atLane(c)
		local answer, why = nil, nil
		if forced then
			-- A Roshan order never waits for a dead bot, in any tier (maintainer, 2026-12-27: "all roshan ping should not
			-- wait for dead bots"): the living team goes, or is refused as too weak (Rules.RoshanPower). A Tormentor order
			-- neither ("excluding the dead ones", 2026-12-27; Rules.TormentorPower).
			if c.state == "dead" and (tier ~= "force-all" or kind == "rosh" or kind == "tormentor") then
				answer = "far"
			elseif forcedIn(c) then
				answer, why = Rules.ForceAnswer(c)
			else
				answer = "far"
			end
		else
			answer = Rules.Answer(kind, c.state, here, c.chasing)
			if c.dist > maxDist or (kind ~= "rosh" and kind ~= "danger" and not nearRange(c)) then
				answer = "far"
			elseif
				kind == "push"
				and laneOrder
				and laning
				and not here
				and not c.core
				and c.dist > Rules.FAR_SUPPORT
			then
				answer = "far"
			elseif answer == "queue" then
				why = "in-fight"
			end
		end
		local decision = { id = c.id, state = c.state, dist = c.dist, answer = answer, why = why }
		decisions[#decisions + 1] = decision
		if answer == "obey" then
			if #obey < need then
				obey[#obey + 1] = c.id
			else
				decision.answer = "spare"
			end
		elseif answer == "queue" then
			waiting[#waiting + 1] = decision
		elseif answer == "ignore" then
			ignore[#ignore + 1] = { id = c.id, why = c.state }
		end
	end
	for _, decision in ipairs(waiting) do
		if #obey + #queue < need then
			queue[#queue + 1] = decision.id
		else
			decision.answer = "wait"
		end
	end
	return obey, queue, ignore, decisions
end

-- How many bots could answer: every candidate whose answer is not ignore or far.
function Rules.Available(decisions)
	local count = 0
	for _, d in ipairs(decisions or {}) do
		if d.answer ~= "ignore" and d.answer ~= "far" then
			count = count + 1
		end
	end
	return count
end

-- The candidates for the order line: "alchemist:obey/fight:900,largo:far/ok:14016,zeus:queue/channel:3000" (a dead
-- bot's distance is "-"; a queued bot shows why it waits). `nameOf(id)` gives the hero's short name.
function Rules.CandsText(decisions, nameOf)
	local parts = {}
	for _, d in ipairs(decisions or {}) do
		local answer = d.answer
		local note = d.state
		if d.answer == "queue" and d.why ~= nil then
			note = d.why
		end
		if note ~= "ok" then
			answer = answer .. "/" .. tostring(note)
		end
		local dist = (d.dist == nil or d.dist == math.huge) and "-" or string.format("%.0f", d.dist)
		parts[#parts + 1] = string.format("%s:%s:%s", tostring(nameOf(d.id)), answer, dist)
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- The order's verdict from the check and the pick: refuse (the check said no), queue (everyone who would go is
-- still fighting, dead or channelling), or go. A danger ping is a warning: it goes even with nobody near it (game
-- 075 printed `refuse why=nobody-free` for X-pings).
function Rules.Verdict(checkVerdict, obeyCount, queueCount, kind)
	if checkVerdict ~= "go" then
		return "refuse"
	end
	if kind == "danger" then
		return "go"
	end
	if obeyCount == 0 and queueCount > 0 then
		return "queue"
	end
	if obeyCount == 0 then
		return "refuse"
	end
	return "go"
end

-- How long an order lasts: ORDER_SECONDS for a request; a forced order until its farthest bot can be there
-- (`maxEta`: seconds, the slowest responder's travel or respawn + travel) plus FORCE_SLACK_SECONDS, within
-- ORDER_SECONDS..FORCE_MAX_SECONDS. A danger ping: DANGER_SECONDS.
function Rules.OrderSeconds(kind, tier, maxEta)
	if kind == "danger" then
		return Rules.DANGER_SECONDS
	end
	if tier == nil or tier == "ask" then
		return Rules.ORDER_SECONDS
	end
	local seconds = (maxEta or 0) + Rules.FORCE_SLACK_SECONDS
	return math.max(Rules.ORDER_SECONDS, math.min(Rules.FORCE_MAX_SECONDS, seconds))
end

-- May a bot say why nobody goes? At most once per REFUSAL_CHAT_SECONDS per team (`lastAt`: the last such line, nil:
-- none yet).
function Rules.RefusalAllowed(now, lastAt)
	return lastAt == nil or (now or 0) - lastAt >= Rules.REFUSAL_CHAT_SECONDS
end

-- Who says what in team chat when an order is made (maintainer, 2026-11-23: "response 'on my way' only when
-- acknowledging. no reply for 'cant do'"). A bot that goes says what it does only when it starts doing it
-- (Rules.ShouldAck, at its first obey; game 078, 24:11: Largo said "Clearing the camp" when picked, a Roshan gather
-- took him and he never went), so an order that goes plans no line here. Only when nobody goes at all (verdict refuse)
-- one bot says one short reason, if Rules.RefusalAllowed: the check's reason, or with nobody free the nearest bot's own
-- (`refuser`: { id =, key =, seconds =, lane = } or nil: "busy"). The reason waits INSIST_SECONDS (`delay`) so a
-- repeated ping that forces the order drops it. An order everyone joins later (verdict queue): no reply. A danger
-- ping: nothing planned here; its one reply comes from Rules.DangerReply. `opts`: { now =, lastRefusalAt = }. Returns
-- a list of { id =, key =, seconds =, lane =, delay = } (said REPLY_GAP_SECONDS apart); id nil: the bot that read the
-- order says it.
Rules.REPLY_GAP_SECONDS = 0.5
function Rules.ReplyPlan(kind, verdict, why, refuser, opts)
	opts = opts or {}
	local plan = {}
	if kind == "danger" or verdict ~= "refuse" then
		return plan
	end
	if not Rules.RefusalAllowed(opts.now, opts.lastRefusalAt) then
		return plan
	end
	if why ~= "nobody-free" then
		plan[1] = { key = why, delay = Rules.INSIST_SECONDS }
	elseif refuser ~= nil then
		plan[1] = {
			id = refuser.id,
			key = refuser.key,
			seconds = refuser.seconds,
			lane = refuser.lane,
			delay = Rules.INSIST_SECONDS,
		}
	else
		plan[1] = { key = "busy", delay = Rules.INSIST_SECONDS }
	end
	return plan
end

-- Does a bot say its "what I do" line (Rules.AckKey) at its first obey of an order of `kind`? Once per ping chain:
-- `acked[id]` is set when it said it for this order or an earlier ping of the same chain. A danger ping: not per bot;
-- one bot answers for the whole ping (Rules.DangerReply).
function Rules.ShouldAck(kind, acked, id)
	return kind ~= "danger" and not (acked or {})[id]
end

-- Who answers a danger ping (the X-ping), and with which line (maintainer, 2026-12-24: "make bot reply when
-- X-pinged"; before, the human could not tell whether a bot took it). One reply per ping chain, never one per bot
-- (bot chat stays short, AGENTS.md):
--   * the bot nearest the spot among those the ping moved (they back off): Rules.AckKey("danger"), "Backing off";
--   * none moved: the nearest bot it did not move because it defends a tower (Rules.IsDefendState: not asked, or it
--     left the back-off for a defence before it moved) says its busy line (Rules.BusyKey, "Defending <lane>"), within
--     the team's refusal limit (Rules.RefusalAllowed);
--   * nobody moved and nobody defends near the spot: no reply.
-- `c`: { moved = { { id =, dist = } } (the bots that backed off; dist: from the spot when pinged), pending = (asked
-- bots that neither moved nor left yet), defenders = { { id =, dist =, state = "busy:defend-<lane>" } }, firstMoveAt =,
-- now =, ended = (the back-off is over), chainReplied = (a bot already answered this ping chain), lastRefusalAt = }.
-- While asked bots are still pending it waits: a mover answers DANGER_REPLY_SETTLE seconds after the first one moved
-- (so the nearest of the bots that move at once speaks), a busy line only when nobody can move any more.
-- Returns "wait"; or { id =, key =, lane = } and why (moved / busy); or nil and why (chain / nobody / limit).
Rules.DANGER_REPLY_SETTLE = 0.5
function Rules.DangerReply(c)
	if c.chainReplied then
		return nil, "chain"
	end
	local function nearest(list)
		local best = nil
		for _, item in ipairs(list or {}) do
			if best == nil or (item.dist or math.huge) < (best.dist or math.huge) then
				best = item
			end
		end
		return best
	end
	local pending = (c.pending or 0) > 0 and not c.ended
	local mover = nearest(c.moved)
	if mover ~= nil then
		if pending and (c.now or 0) - (c.firstMoveAt or c.now or 0) < Rules.DANGER_REPLY_SETTLE then
			return "wait"
		end
		return { id = mover.id, key = Rules.AckKey("danger") }, "moved"
	end
	if pending then
		return "wait"
	end
	local defender = nearest(c.defenders)
	if defender == nil then
		return nil, "nobody"
	end
	if not Rules.RefusalAllowed(c.now, c.lastRefusalAt) then
		return nil, "limit"
	end
	local lane = type(defender.state) == "string" and defender.state:match("^busy:%a+%-(%a+)$") or nil
	return { id = defender.id, key = Rules.BusyKey(defender.state), lane = lane }, "busy"
end

-- The reason a busy bot gives when nobody goes (a refusal key, not the ack line of the same words, so the team's
-- refusal limit and the insist drop apply): its mode's line, else "busy" ("Can't now").
Rules.BUSY_KEYS = { roshan = "busy-roshan", push = "busy-push", defend = "busy-defend" }
function Rules.BusyKey(state)
	local mode = type(state) == "string" and state:match("^busy:(%a+)") or nil
	return mode ~= nil and Rules.BUSY_KEYS[mode] or "busy"
end

-- What a bot that goes says (maintainer, game 077: "instead of generic 'on my way', change to 'pushing bot', 'on my
-- way' (when checking fog), 'attacking medusa'"): the reply key for an order of `kind` on `lane` ("top" / "mid" /
-- "bot" or nil); `hasTarget`: the order is on an enemy hero. The lines are in bots/lib/data/human_order_lines.lua.
Rules.ACK_KEYS = {
	["on-my-way"] = true,
	pushing = true,
	defending = true,
	attacking = true,
	["clearing-camp"] = true,
	["going-roshan"] = true,
	grouping = true,
	-- A danger ping's one reply (Rules.DangerReply): an ack, not a reason, so the refusal limit and the insist drop
	-- leave it alone.
	["backing-off"] = true,
}
function Rules.AckKey(kind, lane, hasTarget)
	if kind == "push" and lane ~= nil then
		return "pushing"
	elseif kind == "defend" and lane ~= nil then
		return "defending"
	elseif (kind == "gank" or kind == "focus" or kind == "chase") and hasTarget then
		return "attacking"
	elseif kind == "farm" then
		return "clearing-camp"
	elseif kind == "rosh" then
		return "going-roshan"
	elseif kind == "group" then
		return "grouping"
	elseif kind == "danger" then
		return "backing-off"
	end
	return "on-my-way"
end

-- Reply keys that say why nobody goes (the team's REFUSAL_CHAT_SECONDS limit and the insist drop apply to them).
-- "wardrec" is the `!wardrec` answers (#523, human_orders.lua QueueText).
function Rules.IsRefusalKey(key)
	return not Rules.ACK_KEYS[key] and key ~= "which_lane" and key ~= "cancelled" and key ~= "wardrec"
end

-- Our own fountain area: pings there are not orders (they feed the fountain-ping credit line, #217). `fountain` is
-- Fu.GetTeamFountain() (the spawn area), `building` our fountain building (nil when not found yet): the building is
-- about 1040 from the spawn point (game 077: a ping on it landed at -7518,-6870, the spawn point is -6619,-6336), so a
-- ping on it was outside 900 of the spawn point. Returns true and which point counted ("spawn" / "building"), else
-- false.
Rules.OWN_FOUNTAIN_RADIUS = 900
function Rules.InOwnFountainArea(loc, fountain, building)
	if loc == nil then
		return false
	end
	local r2 = Rules.OWN_FOUNTAIN_RADIUS * Rules.OWN_FOUNTAIN_RADIUS
	for _, point in ipairs({ { fountain, "spawn" }, { building, "building" } }) do
		local spot = point[1]
		if spot ~= nil then
			local dx, dy = loc.x - spot.x, loc.y - spot.y
			if dx * dx + dy * dy <= r2 then
				return true, point[2]
			end
		end
	end
	return false
end

-- A ping on the spot where the hero of the running hero order has just died is dropped (#222, live game 36f2112,
-- 48:36): the human kept clicking "Attack <hero>" on Shadow Demon, the click right after his death landed on empty
-- ground where he had stood, read as an X-ping (order kind=danger) and pulled all four bots off the kill spot. Any
-- ping type is dropped there: the click was on the hero. RADIUS: HERO_RADIUS (what "on a hero" means) plus a margin
-- for his last steps; both are map estimates, not game data.
Rules.TARGET_DEAD_SPOT_RADIUS = Rules.HERO_RADIUS + 300
Rules.TARGET_DEAD_SPOT_SECONDS = 3
-- death: { x =, y =, at = } (the target's last spot, and the GameTime() the order saw him dead); ping: { x =, y =,
-- time = } (time: the ping's GameTime()); enemyHeroThere: a living enemy hero is on the ping spot (the ping is an
-- order on him, read as usual). Returns true when the ping is dropped, then the ping's distance from the spot and
-- its age after the death. The age may be below 0: a click made a moment before the order saw the death, and read
-- after it, is the same click (a ping is read only while it is under 2 s old).
function Rules.OnTargetDeathSpot(death, ping, enemyHeroThere)
	if
		death == nil
		or ping == nil
		or enemyHeroThere
		or death.at == nil
		or death.x == nil
		or death.y == nil
		or ping.time == nil
		or ping.x == nil
		or ping.y == nil
	then
		return false
	end
	local dx, dy = ping.x - death.x, ping.y - death.y
	local dist = math.sqrt(dx * dx + dy * dy)
	local age = ping.time - death.at
	return age <= Rules.TARGET_DEAD_SPOT_SECONDS and dist <= Rules.TARGET_DEAD_SPOT_RADIUS, dist, age
end

-- A forced order's walk stops while enemy heroes wait on its way (#307, game 095 t=3641: Dawnbreaker walked a
-- force-all mid push from 14,500 away through our jungle into four Dire heroes and died). WALK_AHEAD: how far ahead
-- of the bot the path is read; WALK_FOES_RADIUS: last-seen enemy heroes this close to that point count. Map estimates.
Rules.WALK_AHEAD = 1500
Rules.WALK_FOES_RADIUS = 1600
Rules.WALK_FOES_MIN = 3
-- foesAhead: enemy heroes near the point ahead; alliesWithBot: our heroes within 1200 of the bot, itself included.
function Rules.WalkBlocked(foesAhead, alliesWithBot)
	local foes = foesAhead or 0
	return foes >= Rules.WALK_FOES_MIN and foes > (alliesWithBot or 1)
end

return Rules
