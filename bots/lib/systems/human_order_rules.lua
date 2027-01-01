-- Shared bot system: pure rules for human orders (#222): what a human's ping or chat command means, whether the
-- bots agree with a ping, and which bots answer it. No bot API calls here, so tests/test_human_order_rules.lua can
-- run them with plain numbers; bots/lib/systems/human_orders.lua reads the world and acts on the results.
--
-- The maintainer's design (2026-11-23, issue #222), ping tiers by count: "refine ping response: 1 ping = ask / 2 ping
-- = force ally nearby ping / 3+ ping = force all ally accross map / response 'on my way' only when acknowledging. no
-- reply for 'cant do'". One ping is a request (ASK: the bots check it and may refuse); the same ping again within 3s
-- is FORCE NEAR (every bot within FORCE_NEAR_RADIUS or at that lane goes, whatever the checks say); a third is FORCE
-- ALL (every bot on the team goes, by TP when the walk is long). A chat command (`!push top`) is FORCE NEAR,
-- `!push top all` FORCE ALL. A normal ping is read by what is near it. A non-normal ping is either a click on a unit or
-- the X-ping on the ground (game 075: both arrive the same), so only the distance tells them apart: by an enemy hero,
-- or within DIRECT_CLICK_RADIUS of Roshan (BuildingClickRadius of a building), it is about that target; anywhere else,
-- beside the pit, a
-- building, a camp or an enemy wave too, it is the X-ping "danger, back off" (never forced).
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
-- its last think, or nil.
function Rules.OrderDesire(tier, hp, retreatDesire)
	local forced = tier ~= nil and tier ~= "ask"
	local base = forced and Rules.FORCED_DESIRE or Rules.ASK_DESIRE
	local low = forced and Rules.FORCE_MIN_HP or Rules.LEAVE_HP
	local desire = base * Remap(hp or 1, low, 0.6, 0.6, 1)
	if forced and retreatDesire ~= nil and retreatDesire >= Rules.RETREAT_YIELD then
		desire = math.min(desire, retreatDesire - 0.02)
	end
	return desire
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
-- When nobody goes, one bot says why; the same reason at most this often per team (maintainer: "no reply for 'cant
-- do'"; Rules.RefusalAllowed).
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

-- A danger ping at the Roshan pit also calls the team's take off (#222; maintainer, 2026-12-25: "i x-pinged near or at
-- roshan pit to tell them away"). The back-off alone was not enough: in game 251 (t=3250) it moved the four bots that
-- were hitting Roshan for about 2 s, and at t=3257 three of them were in Roshan mode again. So the whole team stays off
-- Roshan for this long, unless a human calls him again (a normal ping on the pit, a click on him, `!rosh`). 60 is a
-- choice, not a measurement.
Rules.ROSH_OFF_SECONDS = 60

-- Does a ping of this `kind` (Rules.Classify) call the take off? `pitDist`: from the ping to the pit; `roshanDist`:
-- to Roshan himself (nil: we don't see him). It does when the danger radius around the ping reaches either.
function Rules.CallsRoshanOff(kind, pitDist, roshanDist)
	if kind ~= "danger" then
		return false
	end
	return math.min(pitDist or math.huge, roshanDist or math.huge) <= Rules.DANGER_RADIUS
end

-- The Tormentor follows the same rule (maintainer, 2026-12-25: "same x-ping rule"). Its gather
-- (mode_assemble_with_humans_generic.lua) read every ping within TORMENTOR_RADIUS of it or of our waiting spot as "go",
-- an X-ping too. A normal ping there still is one, and so is a ping clicked on it: within DIRECT_CLICK_RADIUS of its
-- spot while we see that spot (it never moves, npc_units.txt npc_dota_miniboss "MovementSpeed" 0; its "RingRadius" is
-- 110 and a tower's 120, so the radius measured on the towers fits). An X-ping beside it keeps the team off it for
-- TORMENTOR_OFF_SECONDS. 60 is Roshan's, a choice.
Rules.TORMENTOR_RADIUS = 800
Rules.TORMENTOR_OFF_SECONDS = 60

-- Is this ping a human's "go" for the Tormentor? `spotDist` / `waitDist`: from the ping to it / to our waiting spot;
-- `visible`: we see its spot.
function Rules.CallsTormentor(normal, spotDist, waitDist, visible)
	if normal then
		return math.min(spotDist or math.huge, waitDist or math.huge) <= Rules.TORMENTOR_RADIUS
	end
	return visible == true and (spotDist or math.huge) <= Rules.DIRECT_CLICK_RADIUS
end

-- Does a ping of this `kind` (Rules.Classify) call its gather and take off? When the danger radius around the ping
-- reaches it or our waiting spot (up to 1356 from it).
function Rules.CallsTormentorOff(kind, spotDist, waitDist)
	return kind == "danger" and math.min(spotDist or math.huge, waitDist or math.huge) <= Rules.DANGER_RADIUS
end

-- A ping whose order was refused because the living team is too weak for it (why `too-weak-roshan`, or
-- `too-weak-tormentor` from #306) is no "go" for the Tormentor mode's own call (mode_assemble_with_humans_generic.lua
-- X.DidHumanPingedOrAtLocation, through Orders.CallsTormentor): without this the team's own call could start right
-- after the "Too weak for the Tormentor" reply (maintainer, 2026-12-27: "they may reject if too weak (excluding the dead
-- ones)"). A "Defend mid first" refusal (Rules.DefendFirst) is no go either: the team defends first. Other refusals
-- (busy, nobody-free) still count as the human's go, as before.
function Rules.RefusalBlocksGo(verdict, why)
	if verdict ~= "refuse" or type(why) ~= "string" then
		return false
	end
	return string.sub(why, 1, 8) == "too-weak" or why == "defend-first"
end

-- How long a refused ping is remembered: the Tormentor mode reads a ping as a "go" for 15 seconds after it.
Rules.REFUSED_PING_KEEP = 20

-- Remembers a ping refused as too weak: `list` is { { time =, x =, y =, why =, id = } } (nil: empty), `ping` the
-- human's ping (time = its GameTime(), location), `now` GameTime(). Entries older than REFUSED_PING_KEEP are dropped.
-- Returns the new list.
function Rules.NoteRefusedPing(list, ping, why, id, now)
	local kept = {}
	for _, entry in ipairs(list or {}) do
		if now - entry.time <= Rules.REFUSED_PING_KEEP and entry.time ~= ping.time then
			kept[#kept + 1] = entry
		end
	end
	kept[#kept + 1] = { time = ping.time, x = ping.location.x, y = ping.location.y, why = why, id = id }
	return kept
end

-- The entry of `list` for this ping (the same time and spot), nil: the ping was not refused as too weak.
function Rules.RefusedPing(list, ping)
	if ping == nil or ping.time == nil or ping.location == nil then
		return nil
	end
	for _, entry in ipairs(list or {}) do
		if
			entry.time == ping.time
			and math.abs(entry.x - ping.location.x) <= 1
			and math.abs(entry.y - ping.location.y) <= 1
		then
			return entry
		end
	end
	return nil
end

-- Has the order tick (Orders.Tick, run from mode_assemble_generic.lua) not read this ping yet? Within a frame the
-- Tormentor mode may think before it, so a fresh ping it has not read is not a "go" yet: its verdict is not known.
-- `fresh`: how long after the ping the tick still reads it (PING_FRESH_SECONDS); an older one counts as before.
function Rules.PingUndecided(pingTime, lastPingTime, now, fresh)
	return pingTime ~= lastPingTime and now - pingTime <= fresh
end

-- That "go" is an order for the whole team (#222; maintainer, game 253: "dire called 'Tormentor? ping then we go'. I
-- pinged, teleported to bottom but they left me"). The ping (34:29) was read as a look into the fog, and the Tormentor
-- mode's own call (0.60 at most, 0.52 there) lost to the strength push (0.78; a running mode reads 1.1 times its
-- desire). So every bot is asked, however far or busy it is, by TP when that is faster; only a tower's defenders, a bot
-- in a fight (until it is over) and one that is low, retreating or dead stay out, and they join once they can. Its
-- desire stays a request's, so a fight, a defence or a retreat still takes a bot off it for a while; the team's pushes,
-- farming and a Roshan gather that has not started yet stand down instead (Orders.TormentorCalled). An order lasts
-- TORMENTOR_SECONDS; while somebody hits the Tormentor it goes on, for at most TORMENTOR_HIT_SECONDS from the first hit
-- (its shield grows back all the time, so a team that is too weak would hit it forever). The numbers from here to
-- TORMENTOR_LOST are choices, not game data.
Rules.TORMENTOR_SECONDS = 90
Rules.TORMENTOR_HIT_SECONDS = 75
-- It changes its corner every 300 s, and the team goes to the next one in time (TormentorRules.Aim). A ping on either
-- corner within TORMENTOR_SLACK of the change means the Tormentor.
Rules.TORMENTOR_SLACK = 60
Rules.TORMENTOR_MIN = 3
-- How long the team waits for the rest once four, or three, are there.
Rules.TORMENTOR_WAIT_FOUR = 10
Rules.TORMENTOR_WAIT_THREE = 25
-- Not seen for this long after a hit: nobody is hitting it any more.
Rules.TORMENTOR_LOST = 5
-- A bot that left to retreat comes back after this long at the earliest, once it no longer retreats.
Rules.TORMENTOR_RETREAT_GAP = 3
-- Close enough to its spot to say it is not there (its own vision is 1200, npc_units.txt npc_dota_miniboss).
Rules.TORMENTOR_LOOK = 1200

-- How long a Tormentor order lasts from now when it is in its corner in `wait` seconds (0: it is there).
function Rules.TormentorSeconds(wait)
	return math.max(Rules.TORMENTOR_SECONDS, wait + 60)
end

-- Only a defence, a fight or a retreat may keep a bot called to the Tormentor (game 256, t=2671-2681: Naga was called and
-- Valve's roam mode held her at 0.81 over the request's 0.75 for 10 s, `tormentor-held ... mode=roam des=0.81`). The
-- team's pushes, farming and team roam stand down (Orders.TormentorCalled, Orders.TormentorRoamOff), but no script can
-- lower Valve's roam, so the order outbids a roam that holds the bot, by DANGER_OUTBID, up to TORMENTOR_OUTBID_CAP (a
-- forced order's desire: a request is never above it). The outbid is kept for the order (once the order's mode runs, the
-- roam's desire can't be read), and it is not used while the bot's retreat or one of its tower defences reads at least
-- the order's own desire (Rules.TormentorOrderDesire), so those still take the bot. A choice, not game data.
Rules.TORMENTOR_OUTBID_MODES = { roam = true }
Rules.TORMENTOR_OUTBID_CAP = Rules.FORCED_DESIRE

-- The Tormentor order's outbid after the bot was seen in `modeName` at `modeDesire`, from the outbid so far (`latch`, nil
-- at first). Any other mode leaves it as it is.
function Rules.TormentorLatch(latch, modeName, modeDesire)
	if not Rules.TORMENTOR_OUTBID_MODES[modeName or ""] or modeDesire == nil then
		return latch
	end
	return math.max(latch or 0, math.min(modeDesire + Rules.DANGER_OUTBID, Rules.TORMENTOR_OUTBID_CAP))
end

-- The Tormentor order's desire: the order's own `desire` (Rules.OrderDesire), or its outbid (`latch`) when that is
-- higher, unless the bot's retreat (`retreatDesire`) or its strongest tower defence (`defendDesire`; nil: not known)
-- already reads at least the order's own desire. An order that gives way for now (a desire of 0) stays at 0.
function Rules.TormentorOrderDesire(desire, latch, retreatDesire, defendDesire)
	if latch == nil or latch <= desire or desire <= 0 then
		return desire
	end
	if (retreatDesire ~= nil and retreatDesire >= desire) or (defendDesire ~= nil and defendDesire >= desire) then
		return desire
	end
	return latch
end

-- Do ours start hitting it? `c`: here (ours at the gather, the human too), cores (of them), coming (bots still on their
-- way), three / four (seconds since that many are there), humanHits (the human hits it already). Returns why, or nil:
-- wait.
function Rules.TormentorStart(c)
	if c.cores < 1 or c.here < 2 then
		return nil
	end
	if c.humanHits then
		return "human"
	elseif c.here >= 5 then
		return "all"
	elseif c.here >= Rules.TORMENTOR_MIN and c.coming == 0 then
		return "nobody-coming"
	elseif c.here >= 4 and c.four >= Rules.TORMENTOR_WAIT_FOUR then
		return "four"
	elseif c.here >= Rules.TORMENTOR_MIN and c.three >= Rules.TORMENTOR_WAIT_THREE then
		return "three"
	end
	return nil
end

-- One of ours has looked at its spot for `looked` seconds and does not see it: "taken" (they were `hitting` it),
-- "not-there", or nil: too soon to say, also right after a change of the corner (`sinceChange`). Its health does not
-- tell: it has 1 HP behind a shield (npc_units.txt npc_dota_miniboss "StatusHealth" 1, miniboss_unyielding_shield), so
-- it reads full until it is dead.
function Rules.TormentorGone(looked, hitting, sinceChange)
	if looked < 1 then
		return nil
	end
	if hitting then
		return sinceChange > Rules.TORMENTOR_LOST and "taken" or nil
	end
	return sinceChange >= 2 * Rules.TORMENTOR_LOST and "not-there" or nil
end

-- A danger ping inside the enemy base calls the siege off (#222; maintainer, game 253: "when i x-ping at enemy base they
-- were backing off, but seconds later continue pushing"). The three pings there (t=2607, 2618, 2623; 1070 to 2060 from
-- the Radiant Ancient) moved the bots 1500 away for 1.7 to 3.7 s, then the mid push (0.78) took them back in, and three of
-- them died at t=2634-2637. So for BASE_OFF_SECONDS (Roshan's 60 s, a choice) nobody pushes a lane whose tier 1 and
-- tier 2 towers are down (Orders.BaseHeld), and every bot in the base walks out, toward our side, until it is BASE_OUT
-- from their Ancient, for at most BASE_WALK_SECONDS.
-- BASE_RADIUS: their high ground. The tier 3 towers stand 1760 to 2110 from the Ancient, the mid tier 2 about 3500 (building
-- places read from the push lines of games 220-253).
Rules.BASE_RADIUS = 3000
Rules.BASE_OUT = 3500
Rules.BASE_OFF_SECONDS = 60
Rules.BASE_WALK_SECONDS = 12

-- Does a ping of this `kind` (Rules.Classify) call the siege off? `ancientDist`: from the ping to the enemy Ancient.
function Rules.CallsBaseOff(kind, ancientDist)
	return kind == "danger" and (ancientDist or math.huge) <= Rules.BASE_RADIUS
end

-- Is that danger over before its time is up: at most one enemy hero is alive, and more were when it was called?
function Rules.BaseDangerOver(enemiesAlive, enemiesAtPing)
	return enemiesAlive <= 1 and enemiesAtPing > enemiesAlive
end

-- The walk out holds for the whole call-off, not only for the bots in there at the ping (game 256: the ping at t=4115
-- called the siege off, both bots it moved left the back-off within 4 s to retreat, and from t=4127 three bots stood 13.5
-- bot-seconds in their base, `base-off-end ... inside=13.5`, in the attack mode after Magnus and Terrorblade, t=4128-4133).
-- So while it runs, every bot that comes within BASE_RADIUS of their Ancient is asked again as at the ping (Rules.Answer
-- with leaveBase: a chase, a push, a farm or a fight it loses leaves; one that holds its own fights on first) and walks
-- out until it is BASE_OUT away; a fight that starts on the way does not stop it, as for the bots the ping moved. A
-- retreat (it leads out anyway), a tower defence and a human's order for the bot leave it alone. `walking`: the bot
-- walks out already; `ancientDist`: from it to their Ancient; `answer`: Rules.Answer; `onOrder`: a human's order holds
-- the bot. Returns "go" (walk out, or on), nil (not in there, or not now), or why a walk ends: "out", "human-order", or
-- the answer ("ignore": retreating, low, dead, defending).
function Rules.BaseOutStep(walking, ancientDist, answer, onOrder)
	local dist = ancientDist or math.huge
	if dist >= Rules.BASE_OUT then
		return walking and "out" or nil
	end
	if not walking and dist > Rules.BASE_RADIUS then
		return nil
	end
	if onOrder then
		return walking and "human-order" or nil
	end
	if answer == "obey" or (walking and answer == "queue") then
		return "go"
	end
	return walking and answer or nil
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
-- A non-normal ping this close to Roshan or to a building is a click on it; farther away it is the X-ping on the
-- ground, "go away" (maintainer, 2026-12-25: "direct means keep attacking, x-ping near roshan area shoo them away").
-- Both arrive with normal_ping = false, so the distance is all there is. 250 is the gap in the match logs: of their
-- 250 non-normal pings within 1000 of a building 180 landed within 250 of it (43 within 50), then only 4-9 per 50
-- more up to 550. For Roshan it is borrowed from the buildings, not measured (the logs hold one non-normal ping that
-- close to a pit): the x-ping line's roshDist= is there to tune it.
Rules.DIRECT_CLICK_RADIUS = 250
-- The Ancient is much bigger than a tower or a barracks, and clicks on it land farther out: four in a row on the enemy's
-- in game 096 (t=2156-2160) were 222 to 272 from its centre, and 250 would read three of them as "go away". So it has its
-- own radius, the game's selection ring (npc_units.txt "RingRadius": npc_dota_goodguys_fort / npc_dota_badguys_fort 350,
-- barracks 220, towers 120).
Rules.ANCIENT_CLICK_RADIUS = 350
-- A tower or a barracks: the model is tall, so a click on its upper part lands on the ground behind its base. Live game
-- 86ce16f (2026-12-30) had five clicks on T2 towers 260-298 from the centre, all read as an X-ping ("Noted"), and every
-- click read as push / defend there was within 53-244. It was 320 until game 343 (t=3458): a click on Dire's mid T3 at
-- 320.x (`x-ping kind=danger buildingDist=320 clickR=320`) sent the team off their base for 60 s, and the re-clicks 5 s
-- later at 270 and 177 read push. 350, the Ancient's ring, leaves a margin past the farthest click on a building seen so
-- far (maintainer, 2027-01-01: "agree to all defaults"). Roshan and the Tormentor keep DIRECT_CLICK_RADIUS. A log
-- estimate, not game data (the x-ping line's clickR= and buildingDist= are there to tune it).
Rules.BUILDING_CLICK_RADIUS = 350
-- The click radius of a lane building (Rules.ClickedOn): the Ancient's, else a tower's or a barracks'.
function Rules.BuildingClickRadius(isAncient)
	return isAncient and Rules.ANCIENT_CLICK_RADIUS or Rules.BUILDING_CLICK_RADIUS
end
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
-- the command word as typed); "!group all", "!def mid all" likewise ("!rosh all" parses, but a Roshan command is
-- always FORCE NEAR: Rules.ChatTier); "!stop" takes no words. Any other text -> nil.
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

-- The tier of a chat command (`chat`: Rules.ParseChat's answer): FORCE NEAR, with "all" FORCE ALL (maintainer,
-- 2026-11-23). A Roshan command is FORCE NEAR whatever it says (maintainer, 2026-12-27: "no need `!rosh all`, we
-- already have power calculation ... so we will still go without the dead if we are strong enough, or reject if not
-- enough power"): FORCE ALL would also wait for the dead bots (Rules.PickResponders), while at the pit the group fit
-- (GroupFitAt, mode_roshan_generic.lua) counts only the allies alive and there, and drops a team too weak without them.
function Rules.ChatTier(chat)
	if chat ~= nil and chat.all and chat.kind ~= "rosh" then
		return "force-all"
	end
	return "force-near"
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

-- What a non-normal ping was clicked on: "rosh", "tormentor", "push" (an enemy building) or "defend" (ours), and how far
-- the ping is from it; nil when none of them is within its click radius (DIRECT_CLICK_RADIUS for Roshan,
-- Rules.BuildingClickRadius for a building): the X-ping on the ground.
-- Roshan counts only while we see him
-- (an unseen Roshan can't be clicked). A camp is no unit, and an enemy wave does not count either (maintainer decision,
-- 2026-12-23: "yes X-ping should win over creep fight"): a click on a creep reads as danger.
local function ClickedOn(f)
	if (f.roshanDist or math.huge) <= Rules.DIRECT_CLICK_RADIUS then
		return "rosh", f.roshanDist
	end
	if f.tormentorUp and Rules.CallsTormentor(false, f.tormentorDist, f.tormentorWaitDist, f.tormentorVisible) then
		return "tormentor", f.tormentorDist
	end
	local dist, kind, isAncient = f.enemyBuildingDist or math.huge, "push", f.enemyIsAncient
	if (f.ourBuildingDist or math.huge) < dist then
		dist, kind, isAncient = f.ourBuildingDist, "defend", f.ourIsAncient
	end
	if dist <= Rules.BuildingClickRadius(isAncient) then
		return kind, dist
	end
	return nil
end

-- What a ping means. By an enemy hero it is about him, whatever the ping type, unless a building, Roshan or the Tormentor
-- was clicked and is nearer (game 254 t=1488: an X-ping 25 from Radiant's tower, with Magnus 462 away, was read as a call
-- to kill him; the bots refused, and the human had to click again). A normal ping is then read by what is
-- near it (Roshan's pit, a camp, a building), then by a wave, fog or open ground. A non-normal ping is a click on
-- Roshan or on a building (ClickedOn), else danger, "go away" (#222, game 251 t=3249: an X-ping 592 from the pit, meant
-- to pull four bots off Roshan, was read as a Roshan call). `f` (facts about the spot):
--   normal          a normal ping (false: a click on a unit, or the X / danger ping on the ground)
--   enemyHero       a visible enemy hero within HERO_RADIUS; heroDist: how far from the ping; enemyHeroInFight: an ally
--                   hero is fighting near it
--   roshan          the spot is at the Roshan pit (read for a normal ping)
--   roshanDist      distance to Roshan himself (nil: we don't see him; read for a non-normal ping)
--   tormentorUp     the Tormentor may be up (TormentorRules.SpawnUp); if not, nothing below is about it
--   tormentorDist / tormentorWaitDist  distance to the Tormentor's spot / our waiting spot for it; tormentorVisible: we
--                   see its spot (read for a non-normal ping)
--   enemyBuildingDist / ourBuildingDist  distance to the nearest enemy / our lane building in range (nil: none)
--   enemyIsAncient / ourIsAncient  that building is the Ancient (read for a non-normal ping)
--   waveSide        "theirs" (an enemy wave nearer their Ancient) / "ours" (nearer ours) / nil (no enemy wave)
--   campDist        distance to the nearest camp in range (nil: none)
--   visible         the spot is in our vision
--   recentEnemySeen an enemy hero was seen within CHASE_SEEN_SECONDS within CHASE_RADIUS of a fogged spot
-- Returns one of: focus, gank, tormentor, rosh, push, defend, farm, chase, fog, move, danger.
function Rules.Classify(f)
	local clicked, clickDist = nil, nil
	if not f.normal then
		clicked, clickDist = ClickedOn(f)
	end
	if f.enemyHero and (clicked == nil or (f.heroDist or 0) <= clickDist) then
		return f.enemyHeroInFight and "focus" or "gank"
	end
	if not f.normal then
		return clicked or "danger"
	end
	if f.tormentorUp and Rules.CallsTormentor(true, f.tormentorDist, f.tormentorWaitDist) then
		return "tormentor"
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
--   ourCreepsNear   our wave is near the target building (push; without it a tier 2+ push is a lane push,
--                   Rules.IsLanePush)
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

-- Returns "go" or "refuse", and the reason.
function Rules.Check(kind, tier, f)
	if kind == "rosh" and f.roshanAlive == false then
		return "refuse", "roshan-dead"
	end
	if (f.available or 0) == 0 and kind ~= "danger" then
		return "refuse", "nobody-free"
	end
	if tier ~= "ask" then
		return "go", "forced"
	end
	if kind == "push" or kind == "gank" or kind == "rosh" or kind == "farm" or kind == "tormentor" then
		if f.baseUnderAttack then
			return "refuse", "base-under-attack"
		end
	end
	-- f.defendFirst: Rules.DefendFirst's push (nil: none).
	if Rules.DEFEND_FIRST_KINDS[kind] and f.defendFirst ~= nil then
		return "refuse", "defend-first"
	end
	if kind == "push" or kind == "rosh" or kind == "tormentor" then
		if (f.now or 0) < Rules.EARLY_SECONDS then
			return "refuse", "too-early"
		end
		if (f.aliveAllies or 0) < 3 then
			return "refuse", "too-few-alive"
		end
	end
	if kind == "push" or kind == "gank" or kind == "rosh" or kind == "tormentor" then
		if (f.enemiesNear or 0) > (f.available or 0) + (f.humanNear and 1 or 0) then
			return "refuse", "outnumbered"
		end
	end
	if Rules.IsLanePush(kind, tier, f) then
		return "go", "lane-push"
	end
	return "go", "agree"
end

-- Defend first (maintainer, 2026-12-30, on live game 86ce16f 49:28: "yes bot may refuse to prioritize defending lane
-- over roshan/tormentor. reply human with reason"). In that game a Tormentor ping at t=2968 was agreed while Dire's five
-- pushed our bottom lane (`forecast-lane lane=bot tier=2 enemies=5 why=group-near` at t=2972), the bots met the five on
-- the way (`order-walk-hold foes=3 allies=2` t=2981) and Magnus walked out again from the fountain. A single Roshan or
-- Tormentor ping is refused ("Defend mid first") while our buildings are under a real push: DEFEND_FIRST_FOES enemy
-- heroes seen (within DEFEND_FIRST_SEEN seconds) within DEFEND_FIRST_RADIUS of one of our towers, barracks or the
-- Ancient, or DEFEND_FIRST_ANCIENT_FOES within DEFEND_FIRST_ANCIENT_RADIUS of the Ancient (the live half of the
-- Tormentor mode's own base_threatened gate, mode_assemble_with_humans_generic.lua; its other half, a fallen T3, holds
-- for the rest of the game and is left out), or the team's own defend forecast of a hero group on one of our outer
-- towers (defend_forecast.lua, 3+ heroes within 2500 of the next standing T1 / T2). In game 86ce16f the forecast read
-- `enemies=2 why=wave` at t=2971 and the group (`enemies=5 why=group-near`) at t=2972, 4 s after the ping: the walk
-- check ends such a request then. A repeated ping still forces it (Rules.Check: a forced order goes before this), and
-- a running request ends when such a push starts before the take does (human_orders.lua). The 1600 and the seconds
-- are choices (the radius of the order's own enemy count), not game data.
-- DEFEND_FIRST_SEEN was 5 until game 339 (a1bff8d): at t=2495 a Roshan ping met three Dire heroes at our bottom T2 last
-- seen 7 s before (`forecast-lane lane=bot tier=2 enemies=3 seenAge=7 why=group-near` at t=2496), so the read found no
-- push and the bots answered "Defending bot, Roshan later" instead of "Defend bot first". A pushing group drops out of
-- sight for a few seconds all the time; 10 s keeps it (maintainer, 2026-12-31: "agree to all defaults").
Rules.DEFEND_FIRST_FOES = 3
Rules.DEFEND_FIRST_RADIUS = 1600
Rules.DEFEND_FIRST_ANCIENT_FOES = 2
Rules.DEFEND_FIRST_ANCIENT_RADIUS = 2000
Rules.DEFEND_FIRST_SEEN = 10
Rules.DEFEND_FIRST_KINDS = { rosh = true, tormentor = true }

-- How many of `spots` (enemy heroes' last-seen locations, { x =, y = }) lie within `radius` of `loc`.
function Rules.FoesNear(spots, loc, radius)
	local count = 0
	if loc == nil then
		return 0
	end
	for _, spot in ipairs(spots or {}) do
		local dx, dy = spot.x - loc.x, spot.y - loc.y
		if dx * dx + dy * dy <= radius * radius then
			count = count + 1
		end
	end
	return count
end

-- The push that keeps the team home. `sites`: our buildings, { lane = "top" / "mid" / "bot" / nil (a T4, the Ancient),
-- name =, foes = (Rules.FoesNear), need = (foes that make it a push; nil: DEFEND_FIRST_FOES) }; `forecast`: the
-- team's defend forecast ({ lane =, tier =, enemies = } or nil). The building with the most foes (at least its need;
-- the first one on a tie) comes first, then the forecast with DEFEND_FIRST_FOES heroes. Returns { lane = <lane,
-- "base" for none>, at = <building name or "forecast-t<tier>">, foes =, src = "building" | "forecast" } or nil.
function Rules.DefendFirst(sites, forecast)
	local best = nil
	for _, site in ipairs(sites or {}) do
		if (site.foes or 0) >= (site.need or Rules.DEFEND_FIRST_FOES) and (best == nil or site.foes > best.foes) then
			best = site
		end
	end
	if best ~= nil then
		return { lane = best.lane or "base", at = best.name or "-", foes = best.foes, src = "building" }
	end
	if forecast ~= nil and forecast.lane ~= nil and (forecast.enemies or 0) >= Rules.DEFEND_FIRST_FOES then
		return {
			lane = forecast.lane,
			at = "forecast-t" .. tostring(forecast.tier or "?"),
			foes = forecast.enemies,
			src = "forecast",
		}
	end
	return nil
end

-- A single ping on a tier 2+ building of theirs with none of our creeps near it reads as "push that lane" (the
-- order is the push of the building's lane, from its front with our waves), not as "hit that building now". Until
-- game 256 it was refused (`why=no-creeps`, "No creeps of ours there"; t=3382, 4819, 5361, 5790), but the human
-- meant the lane (maintainer, 2026-12-26: "i alt-clicked bottom barrack when creep wave still far away to tell bot
-- 'push bottom lane' but they replied 'no our creeps there'"; "translate the far building as 'pushing X lane'").
-- The lane push keeps the backdoor protection in mind by itself: the push mode walks with the lane front and stands
-- back while a target is backdoor-protected (push.lua Push.IsAnyTargetBackdooredAt). With our creeps near the
-- building the ping stays a push on it; a repeated ping or a chat command (`tier` not "ask") is unchanged.
function Rules.IsLanePush(kind, tier, f)
	return kind == "push" and tier == "ask" and (f.tier or 1) >= 2 and not f.ourCreepsNear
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
	-- focus, rosh, tormentor, group, danger: everyone in range.
	return 5
end

-- How far a bot may be from the target to answer (beyond: not asked). Focus and danger are about the fight there.
local MAX_DISTANCE = { focus = 2000, chase = 1500, danger = Rules.DANGER_RADIUS, gank = 6000, move = 4000 }
function Rules.MaxDistance(kind)
	return MAX_DISTANCE[kind] or math.huge
end

-- A bot's state for an order. `b`: alive, hp (0-1), retreating, inFight, losing, holdingBase, busy (the short name
-- of an active mode above a request's desire, Rules.IsBusy, else nil).
-- Returns ok, fight, losing, retreat, low-hp, dead, base or busy:<mode> (a request skips it; a forced order takes it).
-- b.pushGroup: "pushgroup-<lane>" for a Tormentor request when the bot pushes in the group of 4+ the Tormentor call
-- waits for (spread.lua Spread.PushGroupBusy; #518, 2027-01-01), else nil; it reads busy:pushgroup-<lane>.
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
	if b.pushGroup ~= nil then
		return "busy:" .. tostring(b.pushGroup)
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

-- A pusher of the push group of 4+ the Tormentor call waits for (Rules.BotState's busy:pushgroup-<lane>).
function Rules.IsPushGroupState(state)
	return type(state) == "string" and state:sub(1, 15) == "busy:pushgroup-"
end

-- A single ping on an enemy hero at a tower the bots already defend (kinds gank, focus, chase). Its defenders counted as
-- busy, so the ping was refused: game 252 t=855, four enemies at Dire's bottom T1, three bots and the human near them
-- (`refuse why=outnumbered cands=lion:obey,earthshaker:ignore/busy:defend-bot,life_stealer:ignore/busy:defend-bot`).
-- Maintainer, 2026-12-25: "yes answer the ping. jus tmake sure it would not mess their action". So a defender answers:
--   - only while the enemy is within DEFENDED_RADIUS of a building of the lane it defends (game 252 t=691: 2330 in front
--     of the T1), and it leaves the order (done why=left-tower) once he is DEFENDER_LEASH away from that building;
--   - with its state rules as they were: a retreating, low or base-holding bot stays out, a fighting one finishes its fight
--     first, a cast or a channel runs on (mode_assemble_generic.lua Think);
--   - in the place of its defend mode: the order reads that mode's own desire (DefenderDesire), so what would take the bot
--     off the defence takes it off the order too, and that lane's defend mode reads at most DEFENDER_CAP meanwhile
--     (DefenderCap; under the 0.4 the order leaves to the attack mode), so the two never take turns. A defend desire of
--     DEFENDER_LAST_STAND or more (the base's last stand) is never held down.
Rules.DEFENDED_RADIUS = 2500
Rules.DEFENDER_LEASH = 3000
Rules.DEFENDER_CAP = 0.35
Rules.DEFENDER_LAST_STAND = 0.9
Rules.DEFENDER_KINDS = { gank = true, focus = true, chase = true }

-- Does candidate `c` defend a tower the pinged enemy is at? c.defendLane: the lane of its defend mode (nil: none).
-- `defended`: the lanes with a building of ours within DEFENDED_RADIUS of him, or nil.
function Rules.DefendsThere(kind, c, defended)
	return Rules.DEFENDER_KINDS[kind] == true
		and defended ~= nil
		and c.defendLane ~= nil
		and defended[c.defendLane] ~= nil
end

-- The order's desire for such a bot: `desire` (Rules.OrderDesire), at least what its defend mode read last.
function Rules.DefenderDesire(desire, defendDesire)
	return math.max(desire, math.min(defendDesire or 0, Rules.DEFENDER_LAST_STAND - 0.01))
end

-- What that defend mode may read while the bot is on the order.
function Rules.DefenderCap(defendDesire)
	if defendDesire >= Rules.DEFENDER_LAST_STAND then
		return defendDesire
	end
	return math.min(defendDesire, Rules.DEFENDER_CAP)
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
-- lane, was left out of `!push bot`). Retreating, low, dead and base-holding bots don't go. `defendsThere`: the bot
-- defends the tower the pinged enemy is at (Rules.DefendsThere), so its defence does not keep it from the order.
-- `leaveBase`: the bot is in the enemy base and a danger ping calls the siege off (Rules.CallsBaseOff): one that loses its
-- fight there leaves at once, one that holds its own leaves after it.
-- A Tormentor call needs the team, so a bot busy with a team call (push, farm, a Roshan gather) goes too, as for a
-- danger ping; a tower's defenders stay, and so does a pusher of a push group of 4+ at an enemy building
-- (busy:pushgroup-<lane>, Rules.IsPushGroupState; maintainer 2027-01-01 on #518: "a bot standing in a push group of 4
-- or more at an enemy building skips the Tormentor call until the push finishes or breaks").
function Rules.Answer(kind, state, atLane, chasing, defendsThere, leaveBase)
	if state == "ok" or (defendsThere and Rules.IsDefendState(state)) then
		return "obey"
	end
	if leaveBase and kind == "danger" and not chasing and (state == "fight" or state == "losing") then
		return state == "losing" and "obey" or "queue"
	end
	if (kind == "danger" or kind == "tormentor") and type(state) == "string" and state:sub(1, 5) == "busy:" then
		-- A tower defence keeps defending (maintainer decision, 2026-12-23: "X-ping do not take off defend").
		if Rules.IsDefendState(state) or (kind == "tormentor" and Rules.IsPushGroupState(state)) then
			return "ignore"
		end
		return "obey"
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
-- chasing =, defendLane =, inBase =, pushLane =, mode = }
-- (lane: the bot's own lane, "top" / "mid" / "bot"; onLane: the bot stands on the ordered lane; chasing: see
-- Rules.Answer; defendLane: see Rules.DefendsThere; inBase: within BASE_OUT of the enemy Ancient; pushLane: the lane
-- of the push mode the bot is in now (its own push, an advantage or a group push), nil when it pushes none; mode: its
-- active mode's short name, for the order line only). A bot already pushing the ordered lane is at that lane for a
-- push order, however far from the pinged building (game 276, t=2799: four bots in `advantage-push lane=2` 5994-6831
-- from the pinged Ancient answered "far", and Earthshaker said "Can't now" to the push they were doing).
-- `ctx` (optional):
-- { lane = the ordered lane, now = DotaTime(), tier = "ask" (default) / "force-near" / "force-all", defended =,
-- baseOff = a danger ping that calls the siege off: every bot in their base is asked, however far from the ping }.
-- Ask: for a lane order (push / defend with a lane), bots at that lane first (its own laners in the laning stage, or
-- within LANE_NEAR of the target); then nearest first (a core first for a camp: a core within CORE_FIRST_SLACK
-- farther than the nearest support still gets it), up to `need`. Only bots in the force-near range are asked
-- (Rules.InNearRange: within FORCE_NEAR_RADIUS, or at / on the ordered lane; game 079, 5:50: one ping on the mid
-- tower pulled Alchemist 7509 away out of the bottom lane); far bots come on force all. A Roshan ping is the
-- exception, and one on the Tormentor: the take needs the team. Bots beyond MaxDistance, and in the laning stage a
-- support off the lane farther than FAR_SUPPORT from a push, are not asked either ("far"). Force near: every bot within
-- FORCE_NEAR_RADIUS or at / on the ordered lane; force all: every bot. Both ignore `need` (a camp still takes one bot),
-- MaxDistance and the far-support rule, and the bot's state (Rules.ForceAnswer: only dead, channelling and very low
-- bots queue). A dead bot is not near anything: force near leaves it out.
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
		return laneOrder
			and (
				(laning and c.lane == ctx.lane)
				or c.dist <= Rules.LANE_NEAR
				or (kind == "push" and c.pushLane ~= nil and c.pushLane == ctx.lane)
			)
	end
	local function nearRange(c)
		return c.dist <= Rules.FORCE_NEAR_RADIUS or atLane(c) or (laneOrder and c.onLane == true)
	end
	local wholeTeam = kind == "rosh" or kind == "danger" or kind == "tormentor"
	-- A forced Roshan order (a chat command is always FORCE NEAR since 2026-12-27, Rules.ChatTier) takes every living
	-- bot wherever it is, as one ask ping on the pit does; a dead bot is left out above (no wait for it).
	local function forcedIn(c)
		return tier == "force-all" or kind == "tormentor" or kind == "rosh" or nearRange(c)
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
			if c.state == "dead" and tier ~= "force-all" then
				answer = "far"
			elseif forcedIn(c) then
				answer, why = Rules.ForceAnswer(c)
			else
				answer = "far"
			end
		else
			local leaveBase = ctx.baseOff == true and c.inBase == true
			answer = Rules.Answer(kind, c.state, here, c.chasing, Rules.DefendsThere(kind, c, ctx.defended), leaveBase)
			if (c.dist > maxDist and not leaveBase) or (not wholeTeam and not nearRange(c)) then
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
		local decision = { id = c.id, state = c.state, dist = c.dist, answer = answer, why = why, mode = c.mode }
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
-- bot's distance is "-"; a queued bot shows why it waits; a bot with a known active mode adds it:
-- "earthshaker:obey:5994:push-mid"). `nameOf(id)` gives the hero's short name.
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
		local part = string.format("%s:%s:%s", tostring(nameOf(d.id)), answer, dist)
		if d.mode ~= nil then
			part = part .. ":" .. tostring(d.mode)
		end
		parts[#parts + 1] = part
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
-- ORDER_SECONDS..FORCE_MAX_SECONDS. A danger ping: DANGER_SECONDS. The Tormentor: TORMENTOR_SECONDS.
function Rules.OrderSeconds(kind, tier, maxEta)
	if kind == "danger" then
		return Rules.DANGER_SECONDS
	elseif kind == "tormentor" then
		return Rules.TORMENTOR_SECONDS
	end
	if tier == nil or tier == "ask" then
		return Rules.ORDER_SECONDS
	end
	local seconds = (maxEta or 0) + Rules.FORCE_SLACK_SECONDS
	return math.max(Rules.ORDER_SECONDS, math.min(Rules.FORCE_MAX_SECONDS, seconds))
end

-- May a bot say this line (a reason why nobody goes, a queue line, an ack at the order)? The same line at most once
-- per REFUSAL_CHAT_SECONDS per team, unless the team's last line is more than REPLY_QUIET_SECONDS old; another line
-- is said at once (live game 6ef1f7d, 26:26: "they didn't respond to my roshan ping"; a "Too weak for the Tormentor"
-- line at t=1569 kept the three "too weak for Roshan" refusals at t=1576-1586 silent, reply=none; maintainer,
-- 2026-12-28: a new ping more than 5 s after the last line always gets one, even with the same words). `lastAt`: the
-- team's line times per reply key ({ [key] = DotaTime() when it is said }, human_orders.lua state.refusalAt; nil, or
-- no entry for `key`: not said yet). Its newest entry is the team's last line.
Rules.REPLY_QUIET_SECONDS = 5
function Rules.RefusalAllowed(now, lastAt, key)
	local at = lastAt ~= nil and key ~= nil and lastAt[key] or nil
	now = now or 0
	if at == nil or now - at >= Rules.REFUSAL_CHAT_SECONDS then
		return true
	end
	local lastSaid = at
	for _, time in pairs(lastAt) do
		if type(time) == "number" and time > lastSaid then
			lastSaid = time
		end
	end
	return now - lastSaid > Rules.REPLY_QUIET_SECONDS
end

-- Pings in a burst: each within BURST_GAP_SECONDS of the one before (live game 6ef1f7d, 51:43-51:56: ten pings in 13 s
-- near the bottom barracks, each order replaced by the next within 1-2 s), and none more than BURST_GAP_SECONDS after
-- the burst's line is said (maintainer, 2026-12-28: a new ping more than 5 s after the last line always gets one, so a
-- human who pings every 4 s still gets a line every few pings). A burst gets one line (Rules.ReplyPlan
-- `burstReplied`): the first of its pings that has one says it; the others say nothing (`quiet=burst` on their order
-- line). One burst per team across order kinds: a refusal of another kind inside the burst stays quiet too. A line
-- that a repeated ping drops before it is said (a reason for an order that is forced now) opens the burst again
-- (human_orders.lua DropRefusals), so the forced order says its own. `burst`: the last burst ({ startedAt =,
-- lastPingAt =, replied =, saidAt = (DotaTime() its line is said, Rules.BurstSaid) }) or nil. Returns the burst this
-- ping is in (a new one after a gap, or after its line).
Rules.BURST_GAP_SECONDS = 5
function Rules.PingBurst(burst, now)
	now = now or 0
	local afterGap = burst == nil or now - (burst.lastPingAt or -math.huge) > Rules.BURST_GAP_SECONDS
	local afterLine = burst ~= nil and burst.replied and now - (burst.saidAt or now) > Rules.BURST_GAP_SECONDS
	if afterGap or afterLine then
		burst = { startedAt = now, replied = false }
	end
	burst.lastPingAt = now
	return burst
end

-- The burst's line is queued, to be said at `at` (DotaTime()).
function Rules.BurstSaid(burst, at)
	if burst ~= nil then
		burst.replied, burst.saidAt = true, at
	end
end

-- Who says why nobody goes (human_orders.lua NearestRefuser; maintainer, 2026-12-28: "yes please respond any ping
-- whether it is rejected, queued, or followed up"; live game 6ef1f7d, 49:02: a push ping on their bottom barracks,
-- the nearest bot farmed 11927 away with nothing it could name, nobody spoke while Undying defended top). `refusers`:
-- the bots nearest first, { id =, key = (Rules.RefuserKey; nil: only far, nothing it can name), seconds =, lane = }.
-- The nearest bot with a reason it can name says it (its busy state, a fight, a retreat, low HP, dead, or its active
-- mode: "Farming", "Defending top"); else the nearest one says "Can't now" when it is near, "Too far" (TOO_FAR_KEY)
-- when it is far. nil: no bot.
Rules.TOO_FAR_KEY = "too-far"
function Rules.PickRefuser(refusers)
	local nearest = (refusers or {})[1]
	if nearest == nil then
		return nil
	end
	for _, refuser in ipairs(refusers) do
		if refuser.key ~= nil and refuser.key ~= "busy" then
			return refuser
		end
	end
	if nearest.key ~= nil then
		return nearest
	end
	return { id = nearest.id, key = Rules.TOO_FAR_KEY }
end

-- Who says what in team chat when an order is made (maintainer, 2026-12-28: "yes please respond any ping whether it
-- is rejected, queued, or followed up"; before, 2026-11-23: "response 'on my way' only when acknowledging. no reply
-- for 'cant do'"). One line per ping burst (Rules.PingBurst, `opts.burstReplied`: nothing; second value "burst"), and
-- each line within Rules.RefusalAllowed (else nothing; second value "limit"):
--   * verdict go: the first bot that goes says what it does at once (`opts.ack`: { id =, key = Rules.AckKey }; live
--     game 6ef1f7d, 51:43: orders replaced within 1-2 s never reached a first obey, where the line was said before).
--     The other bots still say theirs at their first obey (Rules.ShouldAck);
--   * verdict queue: the queued bot that comes soonest says why it waits, at once (QUEUE_REPLY_KEYS: "Wait a sec,
--     after this fight", "Wait a sec, after this TP", "Low HP", "Dead, back in 20s"; live game 6ef1f7d, 47:15:
--     Bloodseeker queued for his fight, reply=none, and the ping looked ignored; maintainer: "yea that will make user
--     ensure their ping is heard. "Wait a sec, after this fight"");
--   * verdict refuse: one bot says one short reason: the check's reason, or with nobody free the bot of
--     Rules.PickRefuser (`refuser`: { id =, key =, seconds =, lane = } or nil: "busy"; key nil: no line). The reason
--     waits INSIST_SECONDS (`delay`) so a repeated ping that forces the order drops it.
-- A danger ping: nothing planned here; its one reply comes from Rules.DangerReply. `opts`: { now =, lastRefusalAt =
-- (per reply key), queued = { { id =, why =, seconds = } } (the queued bots in pick order, why: in-fight / channel /
-- low-hp / dead, seconds: a dead bot's respawn), ack =, burstReplied =, whyLane = }. Returns a list of { id =,
-- key =, seconds =, lane =, delay = } (said REPLY_GAP_SECONDS apart; id nil: the bot that read the order says it), and
-- why it is empty ("burst" / "limit", nil).
Rules.REPLY_GAP_SECONDS = 0.5
Rules.QUEUED_FIGHT_KEY = "queued-fight"
-- The queued bot that comes soonest speaks: why it waits -> its line.
Rules.QUEUE_REPLY_KEYS = {
	{ why = "in-fight", key = Rules.QUEUED_FIGHT_KEY },
	{ why = "channel", key = "queued-channel" },
	{ why = "low-hp", key = "low-hp" },
	{ why = "dead", key = "dead" },
}
function Rules.ReplyPlan(kind, verdict, why, refuser, opts)
	opts = opts or {}
	local plan = {}
	if kind == "danger" then
		return plan
	end
	local line = nil
	if verdict == "go" then
		if opts.ack ~= nil and opts.ack.key ~= nil then
			line = { id = opts.ack.id, key = opts.ack.key, delay = 0 }
		end
	elseif verdict == "queue" then
		for _, reply in ipairs(Rules.QUEUE_REPLY_KEYS) do
			for _, queued in ipairs(opts.queued or {}) do
				if line == nil and queued.why == reply.why then
					line = { id = queued.id, key = reply.key, seconds = queued.seconds, delay = 0 }
				end
			end
		end
	elseif verdict == "refuse" then
		if why ~= "nobody-free" then
			-- opts.whyLane: the lane the reason names ("Defend mid first", Rules.DefendFirst), nil: none.
			line = { key = why, lane = opts.whyLane, delay = Rules.INSIST_SECONDS }
		elseif refuser ~= nil and refuser.key == nil then
			-- No bot to say it (Rules.PickRefuser gives every refuser a line).
			return plan
		elseif refuser ~= nil then
			line = {
				id = refuser.id,
				key = refuser.key,
				seconds = refuser.seconds,
				lane = refuser.lane,
				delay = Rules.INSIST_SECONDS,
			}
		else
			line = { key = "busy", delay = Rules.INSIST_SECONDS }
		end
	end
	if line == nil then
		return plan
	end
	if opts.burstReplied then
		return plan, "burst"
	end
	if not Rules.RefusalAllowed(opts.now, opts.lastRefusalAt, line.key) then
		return plan, "limit"
	end
	plan[1] = line
	return plan
end

-- The reply key a refused order says (the refuse branch of Rules.ReplyPlan, before the burst and the limit): the check's
-- reason, else the refuser's line (nil: no bot to say it), else "busy".
function Rules.RefusalKey(why, refuser)
	if why ~= "nobody-free" then
		return why
	end
	if refuser ~= nil then
		return refuser.key
	end
	return "busy"
end

-- A repeated ping forced an order while the ping before it still has its reason queued, not said yet (`heldKeys`: their
-- reply keys). Keep that line (its time and its speaker) and queue nothing new when the forced order is refused again
-- with the same reason (`verdict`, `newKey`: Rules.RefusalKey); else it is dropped as before (the bots go, or another
-- reason replaces it). Live game 86ce16f, 20:03-20:13: four Roshan pings in 7 s, each refused too-weak-roshan, each
-- dropped the line before it, so the human read nothing until 3 s after his last ping.
function Rules.InsistKeeps(verdict, newKey, heldKeys)
	if verdict ~= "refuse" or newKey == nil then
		return false
	end
	for _, key in ipairs(heldKeys or {}) do
		if key == newKey then
			return true
		end
	end
	return false
end

-- What one bot says when an order the team agreed to is over because every bot left it before one of them did anything
-- for it (human_orders.lua SayLost). `left`: list of { id =, why = (its `done` reason), hp = }. The reason that tells the
-- human most comes first, whichever bot had it. A bot that retreats while it is healthy (a big enemy group near it) says
-- "Can't now", not "Low HP". Returns { id =, key = }, or nil when nothing kept them from it: the spot was empty, the enemy
-- left our tower, the human died.
Rules.LOST_REASONS = { "outnumbered", "tower-dive", "low-hp", "retreat", "dead" }
Rules.LOST_LOW_HP = 0.5
function Rules.LostReply(left)
	for _, why in ipairs(Rules.LOST_REASONS) do
		for _, bot in ipairs(left or {}) do
			if bot.why == why then
				local key = why
				if why == "dead" or (why == "retreat" and (bot.hp or 0) >= Rules.LOST_LOW_HP) then
					key = "busy"
				end
				return { id = bot.id, key = key }
			end
		end
	end
	return nil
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
--     the team's refusal limit for that line (Rules.RefusalAllowed);
--   * nobody moved and nobody defends near the spot: the nearest bot says "Noted" (NOTED_KEY; maintainer, 2026-12-28:
--     "yes please respond any ping"), within the refusal limit for that line;
--   * nobody at all: no reply. Nor when the ping's burst said its line already (Rules.PingBurst, `burstReplied`).
-- `c`: { moved = { { id =, dist = } } (the bots that backed off; dist: from the spot when pinged), pending = (asked
-- bots that neither moved nor left yet), defenders = { { id =, dist =, state = "busy:defend-<lane>" } }, nearest = {
-- id =, dist = } (the nearest living bot when pinged), firstMoveAt =, now =, ended = (the back-off is over),
-- chainReplied = (a bot already answered this ping chain), burstReplied =, lastRefusalAt = (per reply key,
-- Rules.RefusalAllowed) }.
-- While asked bots are still pending it waits: a mover answers DANGER_REPLY_SETTLE seconds after the first one moved
-- (so the nearest of the bots that move at once speaks), a busy line only when nobody can move any more.
-- Returns "wait"; or { id =, key =, lane = } and why (moved / busy / noted); or nil and why (chain / burst / nobody /
-- limit).
Rules.NOTED_KEY = "noted"
Rules.DANGER_REPLY_SETTLE = 0.5
function Rules.DangerReply(c)
	if c.chainReplied then
		return nil, "chain"
	end
	if c.burstReplied then
		return nil, "burst"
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
		if c.nearest == nil then
			return nil, "nobody"
		end
		if not Rules.RefusalAllowed(c.now, c.lastRefusalAt, Rules.NOTED_KEY) then
			return nil, "limit"
		end
		return { id = c.nearest.id, key = Rules.NOTED_KEY }, "noted"
	end
	local key = Rules.BusyKey(defender.state)
	if not Rules.RefusalAllowed(c.now, c.lastRefusalAt, key) then
		return nil, "limit"
	end
	local lane = type(defender.state) == "string" and defender.state:match("^busy:%a+%-(%a+)$") or nil
	return { id = defender.id, key = key, lane = lane }, "busy"
end

-- What the nearest bot says when nobody goes (human_orders.lua NearestRefuser): dead / low-hp / retreat / base say
-- so; a bot busy with a mode says what it does (Rules.BusyKey); a bot that is only too far ("far") and busy with no
-- mode it can name says nothing: nil (game 276, t=2802: Earthshaker said "Can't now" to a push ping from 6000 away
-- while the team pushed that lane, which reads as "no" to a push they were doing; since 2026-12-28 Rules.PickRefuser
-- then lets another bot name its reason, or says "Too far"). `answer`: its answer from Rules.PickResponders.
-- `mode`: its active mode's name (human_orders.lua BUSY_MODE_NAMES: farm, team-roam, push-mid, ...) or nil. Only for
-- the words: a bot whose state names nothing says what its mode does, even when Rules.IsBusy says it is free to go
-- (live game 6ef1f7d, 56:33: Necrophos farmed 7007 away below the order's desire, `far:7007:farm`, and the ping got
-- reply=quiet-far; now "Farming"). Who goes is still decided by the state.
Rules.REFUSER_STATE_KEYS = { dead = true, ["low-hp"] = true, retreat = true, base = true }
function Rules.RefuserKey(state, answer, mode)
	if Rules.REFUSER_STATE_KEYS[state] then
		return state
	end
	local key = Rules.BusyKey(state)
	if key == "busy" and mode ~= nil then
		local named = Rules.BusyKey("busy:" .. tostring(mode))
		if named ~= "busy" then
			return named
		end
	end
	if key == "busy" and answer == "far" then
		return nil
	end
	return key
end

-- The reason a busy bot gives when nobody goes (a refusal key, not the ack line of the same words, so the team's
-- refusal limit and the insist drop apply): what it is busy with (maintainer, 2026-12-27: "update the reply "Can't
-- now" with the reason (still pushing/farming/killing/etc)"). `state`: Rules.BotState's answer; busy:<mode> uses the
-- mode names of human_orders.lua BUSY_MODE_NAMES (a push / defend with its lane: busy:push-top), fight / losing a bot
-- in a fight. "busy" ("Can't now") only for a state with no mode (or a mode with no line yet). Our outpost mode can't
-- capture since 7.42 (AGENTS.md); it holds and roams heroes, so its line is "Roaming".
Rules.BUSY_KEYS = {
	roshan = "busy-roshan",
	push = "busy-push",
	-- A pusher of the push group the Tormentor call waits for (busy:pushgroup-<lane>): "Pushing <lane>".
	pushgroup = "busy-push",
	defend = "busy-defend",
	farm = "busy-farm",
	laning = "busy-laning",
	rune = "busy-rune",
	ward = "busy-ward",
	item = "busy-item",
	outpost = "busy-roam",
	["team-roam"] = "busy-gank",
	roam = "busy-roam",
	["ally-defend"] = "busy-ally",
	shop = "busy-shop",
	assemble = "busy-group",
	tormentor = "busy-tormentor",
}
Rules.BUSY_STATE_KEYS = { fight = "busy-fight", losing = "busy-fight" }
Rules.BUSY_LANES = { top = true, mid = true, bot = true }
function Rules.BusyKey(state)
	if type(state) ~= "string" then
		return "busy"
	end
	if Rules.BUSY_STATE_KEYS[state] ~= nil then
		return Rules.BUSY_STATE_KEYS[state]
	end
	local mode = state:match("^busy:(.+)$")
	if mode == nil then
		return "busy"
	end
	if Rules.BUSY_KEYS[mode] ~= nil then
		return Rules.BUSY_KEYS[mode]
	end
	-- A push or defend on a lane (busy:push-top, busy:defend-mid).
	local base, lane = mode:match("^(%a+)%-(%a+)$")
	if base ~= nil and Rules.BUSY_LANES[lane] then
		return Rules.BUSY_KEYS[base] or "busy"
	end
	return "busy"
end

-- A busy line that refuses a ping of another kind names that ping (live game 86ce16f, 23:52-24:57: three Roshan pings
-- were answered "Pushing mid", and the human read it as the bots ignoring him): "Pushing mid, Roshan later". The word
-- of each ping kind is a key in bots/lib/data/human_order_lines.lua (`ping-*`), filled into its "later" line. A busy
-- line of the same kind (a push ping, "Pushing mid") stays as it is, and so does a ping with no word (danger, fog,
-- move) and an attack ping without its hero's name.
Rules.PING_WORDS = {
	rosh = "ping-rosh",
	tormentor = "ping-tormentor",
	push = "ping-push",
	defend = "ping-defend",
	farm = "ping-farm",
	gank = "ping-attack",
	focus = "ping-attack",
	chase = "ping-attack",
	group = "ping-group",
}
-- The ping word a busy line already is.
Rules.BUSY_PING_WORDS = {
	["busy-roshan"] = "ping-rosh",
	["busy-tormentor"] = "ping-tormentor",
	["busy-push"] = "ping-push",
	["busy-defend"] = "ping-defend",
	["busy-farm"] = "ping-farm",
	["busy-gank"] = "ping-attack",
	["busy-group"] = "ping-group",
}
-- `kind`: the refused order's kind; `key`: the reply key said; `hasTarget`: the order names an enemy hero. Returns the
-- ping word key, or nil (the line stays as it is).
function Rules.LaterPing(kind, key, hasTarget)
	if type(key) ~= "string" or key:sub(1, 5) ~= "busy-" then
		return nil
	end
	local word = Rules.PING_WORDS[kind or ""]
	if word == nil or word == Rules.BUSY_PING_WORDS[key] then
		return nil
	end
	if word == "ping-attack" and not hasTarget then
		return nil
	end
	return word
end

-- What a bot that goes says (maintainer, game 077: "instead of generic 'on my way', change to 'pushing bot', 'on my
-- way' (when checking fog), 'attacking medusa'"): the reply key for an order of `kind` on `lane` ("top" / "mid" /
-- "bot" or nil); `hasTarget`: the order is on an enemy hero. The lines are in bots/lib/data/human_order_lines.lua.
Rules.ACK_KEYS = {
	["on-my-way"] = true,
	pushing = true,
	["pushing-lane"] = true,
	defending = true,
	attacking = true,
	["clearing-camp"] = true,
	["going-roshan"] = true,
	["going-tormentor"] = true,
	-- News about a running Tormentor order: said even while a refusal waits for its limit.
	["tormentor-moves"] = true,
	["tormentor-moved"] = true,
	["no-tormentor"] = true,
	grouping = true,
	-- A danger ping's one reply (Rules.DangerReply): an ack, not a reason, so the refusal limit and the insist drop
	-- leave it alone.
	["backing-off"] = true,
}
-- `lanePush`: a push order read as "push that lane" (Rules.IsLanePush): "Pushing bot lane".
function Rules.AckKey(kind, lane, hasTarget, lanePush)
	if kind == "push" and lane ~= nil then
		return lanePush and "pushing-lane" or "pushing"
	elseif kind == "defend" and lane ~= nil then
		return "defending"
	elseif (kind == "gank" or kind == "focus" or kind == "chase") and hasTarget then
		return "attacking"
	elseif kind == "farm" then
		return "clearing-camp"
	elseif kind == "rosh" then
		return "going-roshan"
	elseif kind == "tormentor" and lane ~= nil then
		return "going-tormentor"
	elseif kind == "group" then
		return "grouping"
	elseif kind == "danger" then
		return "backing-off"
	end
	return "on-my-way"
end

-- Reply keys that say why nobody goes (the team's REFUSAL_CHAT_SECONDS limit per key and the insist drop apply to
-- them).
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

-- A bot that stopped its walk for enemy heroes on the way (Rules.WalkBlocked: more of them than of ours) and then
-- retreats or drops to low HP met the enemy: the order ends for the team (human_orders.lua Orders.ForBot, `done
-- why=met-enemy`), so no bot walks out of the fountain toward the same group again. Live game 86ce16f, 49:41-49:56: a
-- Tormentor order's walk stopped at foes=3-4 allies=2, two bots queued retreat / low-hp, and Magnus still walked from the
-- fountain toward the five of them. MET_ENEMY_SECONDS: how long after the last hold the retreat counts as caused by it
-- (a walk-hold is read every think while it holds); a map estimate.
Rules.MET_ENEMY_SECONDS = 8
-- why: the bot's queue reason (Orders.ForBot); walkHoldAt: DotaTime() of its last walk-hold for this order, or nil.
function Rules.MetEnemy(why, walkHoldAt, now)
	if (why ~= "retreat" and why ~= "low-hp") or walkHoldAt == nil or now == nil then
		return false
	end
	return now - walkHoldAt >= 0 and now - walkHoldAt <= Rules.MET_ENEMY_SECONDS
end

return Rules
