-- Pure rules for mode_rune_generic.lua (#32): plain numbers in, so tests/test_rune_rules.lua can check them without
-- the bot API.
local RuneRules = {}

-- Passing-by grab (#32): does this bot leave a rune to an ally closer to it? The old rule left it to any closer ally,
-- whether or not that ally went for it. Game 066, 78:01: an invisibility rune (type 3) lay 357 from Elder Titan and
-- 382 from Earthshaker while they chased Omniknight, both said `powerrune-near-skip`, and nobody took it.
-- A closer human always has it. A closer bot has it while its active mode is the rune mode, and for the first
-- PASS_WAIT seconds this bot sees it closer (its rune mode needs a think to win). After that, a closer bot that still
-- isn't in the rune mode has given it up, and this bot takes it. waited: seconds this bot has seen that ally closer.
RuneRules.PASS_WAIT = 1.0
-- Seconds a bot that took a rune over stays its picker (renewed every think the passing grab still wants it).
RuneRules.PASS_TAKE_FOR = 3
-- allyApproaching: the closer ally has walked PASS_APPROACH or more toward the rune since this bot first saw it closer
-- (game 091, 32:35-32:37: Largo walked from 885 to 407 on the push, not in the rune mode, and Lion from 962 took it
-- over after 2.4 s; the closer one was going there anyway).
RuneRules.PASS_APPROACH = 150
function RuneRules.PassingYield(allyCloser, allyIsHuman, allyInRuneMode, waited, allyApproaching)
	if not allyCloser then
		return false
	end
	if allyIsHuman or allyInRuneMode or allyApproaching then
		return true
	end
	return waited < RuneRules.PASS_WAIT
end
-- Has the closer ally walked toward the rune since this bot first saw it closer? startDist / nowDist: that ally's
-- distance to the rune then and now.
function RuneRules.AllyApproaching(startDist, nowDist)
	return startDist ~= nil and nowDist ~= nil and startDist - nowDist >= RuneRules.PASS_APPROACH
end
-- The passing grab's desire with no enemy hero within 1200 (above a walking push or defend at 0.95, #99), and for a
-- power rune within PASS_POWER_STEP even with enemy heroes near, unless one hit the bot in the last 1.5s.
RuneRules.PASS_DESIRE = 0.97
RuneRules.PASS_POWER_STEP = 400

-- Leftover rune: a spot (river or jungle) whose status reads available while GetRuneType says -1 (no type), with
-- the spot in our vision, after the first 10s of its spawn cycle (the type reads -1 just after a spawn too: game
-- 017, the horn). Game 063: the bottom river bounty from 0:00 was never taken and read `type=-1` all game; bots
-- ordered the pick-up 14-20 times per visit at distance 0 (`blind-pickup` ... `pickup-failed tries=19`, Clinkz
-- 30:29-30:49 under creep fire), and Shadow Fiend at 15:00 left a jungle bounty reading the same (`no-rune rune=3`).
-- Game 062 (Valve's item mode in place): every one of the 9 `blind-pickup` orders on such a spot took the rune within
-- 1.6s from 70-130 away (`pickup-result taken=yes`, no `stale-status`), so a type -1 spot can hold a real rune the
-- order takes. So: one pick-up order, then stand on the spot without orders for HOLD_FOR seconds so Valve's item mode
-- can take it, then give up for this spawn cycle.
RuneRules.FRESH_SPAWN = 10
RuneRules.TRY_WAIT = 1.5
RuneRules.HOLD_FOR = 3
RuneRules.ON_SPOT = 60
RuneRules.GIVE_UP = 10

function RuneRules.IsLeftover(available, runeType, invalidType, visible, sinceSpawn)
	local untyped = runeType == -1 or (invalidType ~= nil and runeType == invalidType)
	return available == true and untyped and visible == true and sinceSpawn >= RuneRules.FRESH_SPAWN
end

-- One step of a leftover hold. hold = { t0 = start }; the step keeps hold.onSpotAt. dist: bot to the spot; up: the
-- raw status still reads available; typed: GetRuneType now names a rune; contested: enemy heroes hold the spot or
-- one hits the bot. Returns the phase ("try" / "walk" / "hold") or "end" plus why ("taken" / "typed" / "fight" /
-- "held" / "timeout").
function RuneRules.LeftoverStep(hold, now, dist, up, typed, contested)
	if not up then
		return "end", "taken"
	end
	if typed then
		return "end", "typed"
	end
	if contested then
		return "end", "fight"
	end
	if now - hold.t0 > RuneRules.GIVE_UP then
		return "end", "timeout"
	end
	if now < hold.t0 + RuneRules.TRY_WAIT then
		return "try"
	end
	if dist > RuneRules.ON_SPOT then
		hold.onSpotAt = nil
		return "walk"
	end
	hold.onSpotAt = hold.onSpotAt or now
	if now - hold.onSpotAt >= RuneRules.HOLD_FOR then
		return "end", "held"
	end
	return "hold"
end

-- Seconds stood on the spot so far.
function RuneRules.HeldFor(hold, now)
	return hold.onSpotAt ~= nil and now - hold.onSpotAt or 0
end

-- The pick-up retry loop for a rune with a known type: at most PICKUP_TRIES orders, PICKUP_GAP seconds apart (the
-- old loop counted thinks: 19 orders in 3s). try = { n = orders so far, last = time of the last order }.
-- "order": give one now; "wait": no new order; "fail": tries used up and the last one had its time.
RuneRules.PICKUP_TRIES = 3
RuneRules.PICKUP_GAP = 1.0
function RuneRules.PickupStep(try, now)
	local due = try.last == nil or now - try.last >= RuneRules.PICKUP_GAP
	if try.n >= RuneRules.PICKUP_TRIES then
		return due and "fail" or "wait"
	end
	return due and "order" or "wait"
end

-- Spawn hold at a river spot (#32, game 064, 2:00): Puck was 475 from the top spot when the water rune spawned, the
-- after-spawn walk desire (0.35) lost to laning (0.54-0.56) and she walked back to mid; the bounty walk-back brought
-- her there 8s later (2:14). A bot of the water walk (spawns at 0:00, 2:00, 4:00) within SPAWN_HOLD_RADIUS of the
-- spot from SPAWN_HOLD_BEFORE seconds before the spawn to SPAWN_HOLD_FOR after it keeps SPAWN_HOLD_DESIRE (above
-- laning, as the 0.6 on-spot stay; below fights and retreat). sinceSpawn: seconds since the spawn (negative before).
RuneRules.SPAWN_HOLD_RADIUS = 600
RuneRules.SPAWN_HOLD_BEFORE = 2
RuneRules.SPAWN_HOLD_FOR = 3
RuneRules.SPAWN_HOLD_DESIRE = 0.6
function RuneRules.SpawnHold(sinceSpawn, dist)
	return sinceSpawn >= -RuneRules.SPAWN_HOLD_BEFORE
		and sinceSpawn <= RuneRules.SPAWN_HOLD_FOR
		and dist <= RuneRules.SPAWN_HOLD_RADIUS
end

-- Walk to a river spot for a water rune (#32, game 065): Puck (mid) walked to the top spot before the 2:00 and 4:00
-- spawns at 0.53 (BOT_MODE_DESIRE_HIGH, `why=water-walk` t=112.7 and t=232.3, 1846-2188 from the spot) and laning
-- (0.56) won, so she stayed in lane; after the spawn the walk was 0.35 (`river-item-walk`, 2211 away at t=120.3).
-- Death Prophet took both top water runes. Maintainer (2026-11-21): raise it only for heroes near the spot (the mid
-- laner or a support roaming to mid), by distance. So a bot whose distance to the spot is the smallest on its team
-- (rank 1), or within RIVER_WALK_NEAR of it, walks at RIVER_WALK_DESIRE (above laning, as the spawn hold; below
-- fights, retreat and Valve's item mode, which does the pickup); others keep oldDesire.
-- rank: 1 + the number of living team heroes closer to the spot than the bot.
RuneRules.RIVER_WALK_NEAR = 2000
RuneRules.RIVER_WALK_DESIRE = 0.6
function RuneRules.RiverWalkNear(dist, rank)
	return rank == 1 or dist <= RuneRules.RIVER_WALK_NEAR
end
function RuneRules.RiverWalkDesire(dist, rank, oldDesire)
	if RuneRules.RiverWalkNear(dist, rank) then
		return math.max(RuneRules.RIVER_WALK_DESIRE, oldDesire)
	end
	return oldDesire
end

-- Release after a failed pick-up order at a river spot (#32, game 080, 0:00-0:15): at the bottom spot the order never
-- worked (7 of 7 `river-pickup-try id=1 worked=no`, games 070-080), and then the 5s `water-stay` (0.60) and the
-- bounty return (0.60) kept Winter Wyvern and Io standing on the rune with Valve's item mode never starting
-- (`water-walk-end ... status=up type=5 itemMode=no`); the item mode took it at 0:21 (`mode=m21/0.90`). So after a
-- `worked=no` with the bot on the spot and the rune up, the rune mode lets go (desire 0, under every mode, the item
-- mode's 0.90 included) for RELEASE_FOR seconds and logs whether the rune went. A worked=unsure / yes keeps the stay.
-- Unverified why the item mode does not start there: the 0.60 stay was already under its 0.90, and in game 080 it did
-- not start under laning (0.27) either, so the release may not be enough on its own; the result line shows it.
RuneRules.RELEASE_FOR = 3
RuneRules.RELEASE_RADIUS = 300

-- Start a release? worked: the try's verdict ("no" / "unsure" / "yes"); dist: bot to the spot; up: the rune reads up.
function RuneRules.ReleaseStarts(worked, dist, up)
	return worked == "no" and up == true and (dist or math.huge) <= RuneRules.RELEASE_RADIUS
end

-- One step of a release (release = { t0 = start, duration = seconds or nil for RELEASE_FOR, step = true while the bot
-- still has to get back onto the spot, stepAt = when that began }): "step" (walk back onto the spot first, at
-- RELEASE_STEP_DESIRE), "hold" (keep the desire at 0) or "end" plus taken (true when the rune is gone). dist: bot to
-- the spot. The let-go clock (t0) starts once the bot is within RIVER_YIELD_RADIUS, or after RELEASE_STEP_FOR seconds
-- of trying: games 081-084, every release that began 167-287 off the spot ended taken=no (5 of 5), every one within 72
-- but one got the rune.
RuneRules.RIVER_YIELD_RADIUS = 100
RuneRules.RELEASE_STEP_FOR = 2
-- Above laning / ward / farm (0.27-0.60 at the horn in games 081-085), under Valve's item mode (0.90) and fights.
RuneRules.RELEASE_STEP_DESIRE = 0.65
function RuneRules.ReleaseStep(release, now, up, dist)
	if not up then
		return "end", true
	end
	if release.step then
		release.stepAt = release.stepAt or now
		if (dist or math.huge) > RuneRules.RIVER_YIELD_RADIUS and now - release.stepAt < RuneRules.RELEASE_STEP_FOR then
			return "step"
		end
		release.step = false
		release.stepped = now - release.stepAt
		release.t0 = now
	end
	if now - release.t0 >= (release.duration or RuneRules.RELEASE_FOR) then
		return "end", false
	end
	return "hold"
end

-- Where our pick-up order takes a river rune (#32, `river-pickup-try` lines, games 075-085): a water rune (type 7) at
-- the top spot (RUNE_POWERUP_1): worked=yes 9, unsure 2, no 0. Never anything at the bottom spot (RUNE_POWERUP_2,
-- id=1: worked=no 14 of 14, bounties and water runes), and never a river bounty (type 5) or an unknown type -1 at the
-- top spot (worked=no 12, one unsure with others on the spot). There the order only cost time: the bot stood 1.5s on
-- the rune held above the item mode, and in 5 of the 16 failed orders in games 081-085 it had walked 167-287 off the
-- spot while the order ran (084 Tusk: `[SHy-STUCK] t=1 ... action=2 moved=63`); none of those 5 got the rune
-- (`river-release-end taken=no`). Released on the spot (dist 0-72), the item mode took it 0.2-0.4s later, 10 of 11.
-- topId / waterType: RUNE_POWERUP_1 / RUNE_WATER (nil when the API has no RUNE_WATER).
function RuneRules.RiverOrderWorks(id, runeType, topId, waterType)
	return id == topId and waterType ~= nil and runeType == waterType
end
-- Watch a running river pick-up order (#32, game 310 t=124.8): Invoker ordered the top water rune from 179 away, his
-- action read idle at once and he stood still (`moved=0`) for the 1.5s, so `worked=no`; game 063 Lina, the same from
-- 186. In the other 157 top-spot water tries (games 063-435, all worked=yes or unsure) the bots stood within 152 of
-- the rune or walked in to 140-150 (the pick-up reach, unverified: read from where the walks stopped); two worked
-- while standing at 177 (game 067 Death Prophet, game 212 Sniper). What
-- dropped the two orders is not in those logs, so each sample of a running order goes in here:
-- track = { minDist, sawPickup, leftAt, leftAct } (leftAt / leftAct: the first sample that did not read the pick-up
-- action, seconds after the order); since: seconds after the order; act: the action tag ("pickup", "idle", "move",
-- "attack", "ability", "a<N>"); dist: bot to the rune spot. Returns true on the sample that first reads something
-- other than "pickup" (the caller takes a snapshot of the bot there). The first
-- PICKUP_SAMPLE_AFTER seconds don't count as a left order: an order shows on the hero about two ticks after it is given
-- (docs/TICK_AND_PERFORMANCE.md, "After our functions return").
RuneRules.PICKUP_SAMPLE_AFTER = 0.1
function RuneRules.PickupSample(track, since, act, dist)
	if dist ~= nil and (track.minDist == nil or dist < track.minDist) then
		track.minDist = dist
	end
	if act == "pickup" then
		track.sawPickup = true
		return false
	end
	if track.leftAt ~= nil or since < RuneRules.PICKUP_SAMPLE_AFTER then
		return false
	end
	track.leftAt = since
	track.leftAct = act
	return true
end
-- The no-order release (`river-release why=no-order`) lasts YIELD_FOR seconds once on the spot. Every take after a
-- release on the spot came within 0.4s.
RuneRules.YIELD_FOR = 1
-- What the river pick-up step does on a spot with the rune up: "order" (Action_PickUpRune, released if it fails),
-- "yield" (no order: let go at once for Valve's item mode; the release steps onto the spot first) or "none".
-- orderWorks: RiverOrderWorks; stopped: an order for this rune type already failed this game; yielded: this bot already
-- let go of this spawn's rune without an order. Every quick item-mode take in games 081-085 came right after an order,
-- so letting go without one is not proven to bring the item mode (game 080: Io stood at dist 0 in laning, 0.27, and it
-- didn't come). When the no-order release ends with the rune still up, the order runs once (then the old release, which
-- steps back onto the spot if the order walked the bot off it).
function RuneRules.RiverTryPlan(orderWorks, stopped, yielded)
	if orderWorks and not stopped then
		return "order"
	end
	if not yielded then
		return "yield"
	end
	if stopped then
		return "none"
	end
	return "order"
end

-- Which river spot the water walk tries first (#32, game 078, 0:00): both teams tried the top spot (RUNE_POWERUP_1)
-- first, so both mids went top and nobody went bottom; Io (Dire) took the top spot 1981 away with the bottom one 1694
-- away (`river-walk-near spot=0 dist=1981`). Maintainer: "usually bots take top river horn bounty and dire bottom".
-- Radiant tries the top spot first, Dire the bottom one; then the other spot. top / bottom: the two rune ids.
function RuneRules.RiverSpotOrder(isDire, top, bottom)
	if isDire then
		return { bottom, top }
	end
	return { top, bottom }
end

-- May this bot start the river walk to this spot (#32, game 102, -0:08)? Zeus (Dire pos 5), in ward mode on the way to
-- his mid ward, was picked for Radiant's top spot (`river-walk-pick spot=0 own=0`) with Lina picking it the same second,
-- and left at 0.11 HP after a 3v1. At the horn (spawnTime 0) only the team's own spot (RiverSpotOrder's first: Radiant
-- top, Dire bottom), and not while a ward trip runs. The 2:00 / 4:00 water runes keep both spots.
-- Returns true, or false and why= ("not-own" | "ward-trip").
function RuneRules.RiverWalkAllowed(spawnTime, isOwnSpot, inWardTrip)
	if spawnTime ~= 0 then
		return true
	end
	if not isOwnSpot then
		return false, "not-own"
	end
	if inWardTrip then
		return false, "ward-trip"
	end
	return true
end

-- A takeover claims the rune for the team (#32, game 069 40:18-40:22: during a Roshan take Vengeful Spirit took a rune
-- over from Puck, Puck took it back from her, then Zeus from her: each takeover lost to the Roshan mode, nobody picked it
-- up). Claims are shared by the team's bots (this module is one table per team VM), keyed by team and rune id: an
-- ally's live claim makes the others leave the rune (pass=claimed:<hero>). A claim lasts PASS_TAKE_FOR and is renewed
-- while its holder is in the rune mode, or within PASS_WAIT of taking it (its rune mode needs a think to win); a holder
-- that never switches to the rune mode loses it after PASS_TAKE_FOR.
RuneRules.passClaims = {}
-- The claim after this think: a new one (claim nil), or the old one renewed or kept. holder: any value naming the bot.
function RuneRules.NextClaim(claim, holder, now, inRuneMode)
	if claim == nil or claim.holder ~= holder or now >= claim.untilAt then
		return { holder = holder, at = now, untilAt = now + RuneRules.PASS_TAKE_FOR }
	end
	if inRuneMode or now - claim.at <= RuneRules.PASS_WAIT then
		claim.untilAt = now + RuneRules.PASS_TAKE_FOR
	end
	return claim
end
-- Another bot's live claim on the rune: true when this bot should leave it.
function RuneRules.ClaimedByOther(claim, holder, now)
	return claim ~= nil and claim.holder ~= holder and now < claim.untilAt
end
-- A claim passes to a bot that is now much closer than its holder (game 091, 32:37: Lion claimed the top jungle
-- bounty from 962, and Largo, by then 407 from it, left it: `passing-take-skip ... dist=407 why=claimed:lion`).
-- myDist / holderDist: this bot's and the holder's distance to the rune.
RuneRules.CLAIM_TAKE_NEAR = 500
RuneRules.CLAIM_TAKE_GAP = 300
function RuneRules.ClaimTakeover(myDist, holderDist)
	return myDist ~= nil
		and holderDist ~= nil
		and myDist <= RuneRules.CLAIM_TAKE_NEAR
		and holderDist - myDist >= RuneRules.CLAIM_TAKE_GAP
end
-- A power rune this close is taken even during a Roshan call (game 092, 28:14: Furion skipped
-- `passing-take-skip why=roshan` at 828, and Shadow Fiend stood 139 from the rune in Roshan mode;
-- nobody picked it up). 300 is about a second of walking. Farther than this the call still wins and
-- the claim passes to the nearest ally. power: the spot holds a power rune, not a bounty or water rune.
RuneRules.ROSHAN_NEAR = 300
-- The passing grab's 0.97 lost to the Roshan call (game 069). A team call returns 0.96 and a forced
-- human Roshan order 0.97 (mode_roshan_generic.lua). This sits just above both. Underfoot's
-- BOT_MODE_DESIRE_ABSOLUTE + 0.02 is 0.72 on the rescaled desire steps (global_overrides.lua) and
-- loses to that call, so a near take uses this number instead.
RuneRules.ROSHAN_NEAR_DESIRE = 0.98
-- Once this desire wins, the active mode is rune, so the Roshan check would drop it under the call
-- and the bot flips every think. The latch keeps 0.98 from the first Roshan-mode grant until the rune is picked up
-- (the callers only run while it reads available), capped at ROSHAN_NEAR_HOLD seconds for a spot that never empties.
-- A flip back to Roshan mode keeps the latch, it doesn't restart it (the old 2s latch restarted on every Roshan think
-- and ran out 2s after the mode became rune).
RuneRules.ROSHAN_NEAR_HOLD = 6
function RuneRules.RoshanNearTake(modeIsRoshan, near, latch, runeId, now)
	local live = RuneRules.NearLatchLive(latch, runeId, now)
	if modeIsRoshan and near then
		if live then
			return RuneRules.ROSHAN_NEAR_DESIRE, latch
		end
		return RuneRules.ROSHAN_NEAR_DESIRE, { id = runeId, untilAt = now + RuneRules.ROSHAN_NEAR_HOLD }
	end
	if live and near then
		return RuneRules.ROSHAN_NEAR_DESIRE, latch
	end
	return nil, nil
end
function RuneRules.NearLatchLive(latch, runeId, now)
	return latch ~= nil and latch.id == runeId and now < (latch.untilAt or 0)
end
function RuneRules.TakeDuringRoshan(dist, power)
	return power == true and dist ~= nil and dist <= RuneRules.ROSHAN_NEAR
end
-- A bot in the Roshan call that leaves a rune (why=roshan) hands the team's claim to the closer ally only when that
-- ally will take it: he is in the rune mode, or the rune is a power rune within ROSHAN_NEAR of him (the near take wins
-- over the call; TakeDuringRoshan). A closer ally in the call beyond ROSHAN_NEAR, or next to a bounty, leaves it too; a
-- claim re-made for him every PASS_TAKE_FOR kept a third bot, not on the call, off the rune as claimed:<ally> (cursor
-- review of #190). closerDist: his distance to the rune; power: as for TakeDuringRoshan.
function RuneRules.RoshanClaimHandOver(closerDist, closerInRuneMode, power)
	return closerInRuneMode == true or RuneRules.TakeDuringRoshan(closerDist, power)
end
-- What counts as a power rune for the Roshan take (game 099, 30:34: the power rune at the top river spot read type -1
-- while it was up and in vision, so the typed check said no and nobody within 300 took it; Spirit Breaker took it 16s
-- later as a leftover). typedPower: GetRuneType names a power rune. riverSpot: the id is RUNE_POWERUP_1/2. available:
-- the status reads available. typedOther: GetRuneType names a bounty or water rune. An untyped rune on a river spot
-- after the water runes is a power rune.
function RuneRules.PowerForRoshan(typedPower, riverSpot, available, typedOther)
	return typedPower == true or (riverSpot == true and available == true and typedOther ~= true)
end
-- A granted take (the passing grab's desire) carried into the underfoot range. Game 099, 44:02-44:06: Spirit Breaker
-- flipped rune 0.97 / Roshan 0.96 seven times. The passing grab (over 400 away) gave 0.97 and won; inside 400 the
-- underfoot grab answers first with 0.72 (ABSOLUTE + 0.02), which lost to the call; back over 400, 0.97 again.
-- The hold keeps the granted desire for TAKE_HOLD_FOR seconds after the last grant, at most TAKE_HOLD_CAP from the
-- first, so the bot can walk the last 400 (about 1.3s).
RuneRules.TAKE_HOLD_FOR = 3
RuneRules.TAKE_HOLD_CAP = 8
function RuneRules.GrantTake(hold, runeId, desire, now)
	if hold == nil or hold.id ~= runeId or now >= hold.untilAt then
		return { id = runeId, desire = desire, at = now, untilAt = now + RuneRules.TAKE_HOLD_FOR }
	end
	hold.desire = desire
	hold.untilAt = math.min(hold.at + RuneRules.TAKE_HOLD_CAP, now + RuneRules.TAKE_HOLD_FOR)
	return hold
end
-- The held desire for this rune, or nil.
function RuneRules.HeldTake(hold, runeId, now)
	if hold ~= nil and hold.id == runeId and now < hold.untilAt then
		return hold.desire
	end
	return nil
end

-- Wisdom shrine (#32). Game data (7.42 pak01 scripts/npc/npc_units.txt, npc_dota_xp_fountain): RingRadius 100, so a
-- hero can't walk closer than ~140 to the shrine's centre (game 068: Vengeful Spirit and Nyx stopped at 139-140 for
-- the whole window). npc_abilities.txt, ability_xp_fountain: radius 300, countdown_time 3: a hero inside 300 for 3s
-- takes the XP. The old stand rule waited for dist <= 100, which a hero never reaches, so no stand was ever timed and
-- no shrine claimed (games 064-068). Stand at 220: inside the 300 radius with 80 to spare, outside the ~140 the
-- shrine's ring allows.
RuneRules.WISDOM_RADIUS = 300
RuneRules.WISDOM_STAND = 220
-- Seconds on the shrine after the mark before a stand with no XP seen counts as covered (countdown_time 3 + 0.5).
RuneRules.WISDOM_COVER = 3.5
-- Seconds the shrine window stays open after the mark (the InMarkWindow stayAfter of the shrine trip).
RuneRules.WISDOM_STAY = 8
-- A bot already on the shrine (within WISDOM_STAND) when the window closes stays this much longer, to run its stand
-- (WISDOM_COVER) out. Games 082-085: Winter Wyvern (082 t=428), Puck (083 t=2108), Tusk (084 t=428) and Wraith King
-- (085 t=1268) reached the shrine at 139-140 as the window closed (`give-up why=window dist=139 late=8`) and walked off.
-- Whether the XP is still there after the window is not in the game data. The engine's console line answers it: `XP
-- Fountain: Unit npc_dota_hero_<name> gains N XP` comes up to minutes after the mark (games 251-276: Sniper, Weaver,
-- Lich paid 50-390s after one), so the XP waits at the shrine for a taker. N grew by 200 a mark (+800 at 28:00).
RuneRules.WISDOM_LATE_STAND = RuneRules.WISDOM_COVER + 1
-- The InMarkWindow stayAfter of a shrine trip for a bot this far from the shrine.
function RuneRules.WisdomStayAfter(dist)
	if (dist or math.huge) <= RuneRules.WISDOM_STAND then
		return RuneRules.WISDOM_STAY + RuneRules.WISDOM_LATE_STAND
	end
	return RuneRules.WISDOM_STAY
end
-- The mark a stand on the shrine is for: the next mark from WISDOM_LOOKAHEAD seconds before it (a trip arrives up to
-- ~25s early), else the last one. The stand used the last passed mark, so a bot on the shrine before a mark ran its
-- 3.5s toward the previous mark and printed `taken ... late=419` (games 083-085: Phantom Assassin, Tusk, Lone Druid,
-- Phoenix) before this mark's countdown began, and marked the previous mark claimed.
RuneRules.WISDOM_LOOKAHEAD = 40
function RuneRules.WisdomStandMark(now, interval)
	return math.floor((math.max(0, now) + RuneRules.WISDOM_LOOKAHEAD) / interval) * interval
end

-- Can this shrine trip still make it? Returns "go" | "cant-arrive" | "window". etaW: seconds to the mark (negative
-- after it). A bot already on the shrine never reads cant-arrive, and a window with under 1s left reads "window":
-- game 068 t=428, Vengeful Spirit at dist=140 printed `cant-arrive travel=0 eta=-8` (travel 0.4s > 0s left).
-- On the shrine the window runs WISDOM_LATE_STAND longer.
function RuneRules.WisdomTrip(dist, travel, etaW)
	local left = etaW + RuneRules.WISDOM_STAY
	if dist <= RuneRules.WISDOM_STAND then
		if left + RuneRules.WISDOM_LATE_STAND <= 0 then
			return "window"
		end
		return "go"
	end
	if travel > left then
		if left <= 1 then
			return "window"
		end
		return "cant-arrive"
	end
	return "go"
end

-- The stand clock on the shrine starts at the mark: a stand from before the mark counts from the mark, so a bot that
-- arrived early does not read "covered" (and leave) the moment the mark passes, before the 3s countdown ran.
-- Returns the stand start to use.
function RuneRules.WisdomStandFrom(standSince, mark, now)
	if standSince == nil then
		return now
	end
	if now >= mark and standSince < mark then
		return mark
	end
	return standSince
end

-- XP gained between two reads of GetXPNeededToLevel() and GetLevel() (the bot handle has no GetCurrentXP, game 069).
-- Same level: the drop in XP still needed. A level up: at least the XP that was still needed then (the part into the
-- new level is not known without the level table). Returns gain, leveled.
function RuneRules.XpGain(prevNeeded, prevLevel, needed, level)
	if prevNeeded == nil or needed == nil then
		return 0, false
	end
	if (level or 0) > (prevLevel or 0) then
		return prevNeeded, true
	end
	return math.max(0, prevNeeded - needed), false
end

-- When a shrine stand is done (#32, live game 2026-11-23: `t=423 largo taken xp=+1 stood=0.3`, `t=428 winter_wyvern
-- taken xp=+1 stood=1.2`: a 1-XP rise, creep XP or rounding, read as the shrine paying out, and they left before its
-- countdown). The shrine pays a hero that stays inside its radius for countdown_time 3 (7.42 npc_abilities.txt
-- ability_xp_fountain), so a gain before that is not the shrine's: the stand always runs WISDOM_COVER (3 + 0.5) from
-- the mark or the arrival. How much the shrine gives is a runtime value (dota_en.txt "Shrine of Wisdom ({d:xp} XP)"),
-- not in the game files, so the label uses WISDOM_BIG_XP, a guess above a creep's share: "taken" with a gain of at
-- least that, else "covered". Returns done, label.
RuneRules.WISDOM_BIG_XP = 100
function RuneRules.WisdomStandDone(stood, gain, leveled)
	if stood < RuneRules.WISDOM_COVER then
		return false, nil
	end
	if leveled or (gain or 0) >= RuneRules.WISDOM_BIG_XP then
		return true, "taken"
	end
	return true, "covered"
end

-- Lotus pool (7.42 npc_abilities.txt ability_lotus_pool): radius 350, first_lotus_pickup_time 1.5,
-- pickup_time_reduction_pct 70, min_lotus_pickup_time 0.3: after the first lotus, each next one in the pool comes
-- 0.45s later. Live game 2026-11-23: a bot that took the lotus stood ~6s more (the pluck-stall clock restarted on the
-- new charge, `do=hold` ... `do=stalled`). Now a stand ends LOTUS_MORE_WAIT after the last lotus taken when no other
-- came. state: { base = lotus charges at the stand's start, lastRise, first } (kept per bot and mark).
-- Returns "wait" or "leave", the seconds since the first lotus taken and the seconds since the last one. A bot that
-- takes several in a row stays more than 2s from the first (game 084 t=2706, Lone Druid's bear: `taken-leave after=3.3
-- value=5`, five Healing Lotuses' worth): the time since the last one is what this rule bounds.
-- stock (live game 131, RuneRules.LotusStock): the team's estimate of the lotuses in the pool for this spawn. While the
-- bot has taken fewer than that (state.taken), it waits LOTUS_STOCK_WAIT after the last one instead: the next lotus
-- comes 0.45s later by the game data, the rest covers think lag (and keeps taken-leave gap= under 2). The estimate is
-- an upper bound (enemy takes are not seen), so the wait still ends on this timer; LOTUS_STOCK_WAIT itself is a margin
-- (unverified).
RuneRules.LOTUS_MORE_WAIT = 1.0
RuneRules.LOTUS_STOCK_WAIT = 1.5
function RuneRules.LotusTakeStep(state, have, now, stock)
	if have < state.base then
		-- Eaten or used while standing: count from here.
		state.base = have
	elseif have > state.base then
		-- LotusValue counts Healing Lotuses, so a pickup that merges three into a Great still adds one.
		state.taken = (state.taken or 0) + (have - state.base)
		state.base = have
		state.lastRise = now
		state.first = state.first or now
	end
	local wait = RuneRules.LOTUS_MORE_WAIT
	if stock ~= nil and (state.taken or 0) < stock then
		wait = RuneRules.LOTUS_STOCK_WAIT
	end
	if state.lastRise ~= nil and now - state.lastRise >= wait then
		return "leave", now - state.first, now - state.lastRise
	end
	return "wait", nil
end

-- The spawn a lotus trip is for: the next one while walking in before it (the walk window opens 32s before), the same
-- key the stand uses (MapObjectives.LotusStandThink).
function RuneRules.LotusSpawnKey(now, interval)
	return math.floor((math.max(0, now) + 32) / interval) * interval
end
-- The take state (LotusTakeStep) for the spawn `key` at `pool`: the bot's own if it is for that spawn and pool, else a
-- new one from the lotuses it has now. Game 128, t=536.0: Keeper's take from his 6:00 lotus (taken at 366.8; the trip
-- ended on the desire side at 367, why=room, before the take step's second ran out) was still keyed to the 6:00 mark
-- (floor(now / interval) is 360 until 9:00), so on the walk-in for the 9:00 spawn it read the old lotus as just taken:
-- `taken-leave after=169.2 gap=169.2 value=0` 4 s before the spawn. Keyed to the spawn (+32 s, as the stand), a state
-- from an earlier spawn is never reused, and a hold resumed in the same spawn (retreat pause) still leaves on time.
-- Returns the state and true when it is new.
function RuneRules.LotusTakeFor(take, key, pool, have)
	if take ~= nil and take.key == key and take.pool == pool then
		return take, false
	end
	return { key = key, pool = pool, base = have }, true
end
-- Whether the take state outlives the end of a lotus trip (the desire's reason line `why=<failWhy>`). A retreat pause
-- keeps it (failWhy "retreat-yield", or a pause of this spawn still on: paused): the hold resumed in the same spawn
-- still leaves a second after its lotus. Any other end clears it. Game 129, t=545.0: Keeper took the 9:00 lotus at
-- 539.5, the trip ended at 540 (why=room) and she ate the lotus; a new trip to the same pool in the same spawn (why=
-- contest at 543) read the old lastRise on its first pool think: `taken-leave after=5.5 gap=5.5 value=0`.
function RuneRules.LotusTakeKeep(failWhy, paused)
	return failWhy == "retreat-yield" or paused == true
end

-- Team record of a lotus pool (#32, live game 131, maintainer 6:21: "dazzle still went to check top lotus pool even after
-- TA took it at 6:00. do we have shared team last lotus time check? if last time take the hero got the lotus, next lotus
-- spawn only wait for single lotus, otherwise there may be multiple"). The pool's stock cannot be read
-- (MapObjectives.LotusCountOnUnit), so each team keeps, per pool, the last spawn mark at which one of its heroes left it
-- empty: a take whose pickups stopped (`taken-leave`, with by= and taken=), or a stand that found nothing (`stand-result
-- result=gone`, no by=). A pool stores a lotus per spawn (3:00, 6:00, ...; 7.42 npc_abilities.txt ability_lotus_pool) and
-- a hero standing in it picks them one after another, so the stock for a spawn is the spawns since that mark. Enemy
-- takes are not seen: the estimate is an upper bound, never a promise. The maximum stock is not in the game files:
-- LOTUS_STOCK_CAP is a guess (unverified).
RuneRules.LOTUS_STOCK_CAP = 3
-- The pool a location belongs to: top (y > 0) or bottom. The scanned pool units and the fallback coordinates differ by a
-- few hundred units, so the side is the key, not the vector.
function RuneRules.LotusPoolSide(pool)
	if pool == nil or pool.y == nil then
		return nil
	end
	return pool.y > 0 and "top" or "bot"
end
-- Records the pool at `pool` as emptied at `mark` (the last spawn that has happened: floor(now / interval), never the
-- next spawn's key, so a leftover lotus taken just before a spawn does not empty that spawn). records: { [side] = rec }.
function RuneRules.LotusNoteEmptied(records, pool, mark, taken, by, at)
	local side = RuneRules.LotusPoolSide(pool)
	if records == nil or side == nil then
		return nil
	end
	local old = records[side]
	-- An older record never replaces a newer one, and a stand that found nothing keeps the take of the same spawn.
	if old ~= nil and (old.mark > mark or old.mark == mark and by == nil and old.by ~= nil) then
		return old
	end
	local rec = { mark = mark, taken = taken or 0, by = by, at = at }
	records[side] = rec
	return rec
end
-- Estimated lotuses in the pool for the spawn `key` (RuneRules.LotusSpawnKey): the spawns from the record's mark (game
-- start, 0, with no record) to the key, capped at LOTUS_STOCK_CAP. 0 before the first spawn. A record newer than the key
-- (left from another game or test) is ignored.
function RuneRules.LotusStock(record, key, interval)
	if key < interval then
		return 0
	end
	local from = 0
	if record ~= nil and record.mark <= key then
		from = record.mark
	end
	local spawns = math.floor((key - from) / interval + 0.5)
	return math.max(0, math.min(RuneRules.LOTUS_STOCK_CAP, spawns))
end
-- The record says an ally emptied the pool for this spawn: a lotus trip for `key` is dropped (`skip why=ally-took`).
-- Only a take counts here (by ~= nil); a stand that found nothing keeps the existing failed-stand skip.
function RuneRules.LotusAllyTook(record, key, interval)
	return record ~= nil and record.by ~= nil and RuneRules.LotusStock(record, key, interval) == 0
end

-- Healing Lotus tiers (7.42 items_all.txt): item_famango (stacks to 3), item_great_famango (recipe: 3 item_famango,
-- stacks to 2), item_greater_famango (recipe: 2 item_great_famango, stacks to 3). The recipes consume the charges
-- (ItemRecipeConsumesCharges 1), so a third lotus picked up next to two turns into one Great Healing Lotus and the charge
-- total drops from 2 to 1. LotusValue counts every tier in Healing Lotuses (1 / 3 / 6), so a pickup, merged or not,
-- always raises it. items: list of { name =, charges = }.
RuneRules.LOTUS_TIER = { item_famango = 1, item_great_famango = 3, item_greater_famango = 6 }
function RuneRules.LotusValue(items)
	local value = 0
	for i = 1, #(items or {}) do
		local tier = RuneRules.LOTUS_TIER[items[i].name]
		if tier ~= nil then
			value = value + tier * math.max(1, items[i].charges or 1)
		end
	end
	return value
end

-- Lotus stand result (#32, game 074, maintainer 2026-11-23: "45 seconds is too long. can bot check if their inventory
-- change (added or upgraded lotus) after certain time in the area?"). The pool's lotus count can't be read
-- (LotusCountOnUnit), so the stand reads the bot's own lotuses: a rise in LotusValue is a lotus taken by us; standing
-- LOTUS_STAND_WAIT in the pluck ring after the spawn with no rise means the lotus is gone (someone else took it).
-- Game data (7.42 npc_abilities.txt ability_lotus_pool): radius 350, first_lotus_pickup_time 1.5 (a hero in the pool
-- gets its first lotus after 1.5s). Game 074, 6:00: Winter Wyvern stood from 357.5 and had the lotus at 361.4 (mark +1.4,
-- `taken-leave after=1.2` at 362.6). LOTUS_STAND_WAIT = 1.5 + 1s for think and walk-in lag. With an enemy hero in the
-- pool the wait is one second longer: whether a contesting hero delays the pickup is not in the game data (unverified).
-- LOTUS_AREA: the bot fights and casts without walking back while within it (inside the 350 radius). Stand time counts
-- only in the pluck ring (LOTUS_RING): the bot walks to 140 and a pickup is proven there (game 074: taken at 132; the
-- old comment in map_objectives says the pool's lip never granted one), so a bot fighting at 250 doesn't read "gone" on
-- a lotus that may still be there. LOTUS_HOLD_CAP: backstop, wall seconds from the bot's arrival at the pool (its first
-- think within LOTUS_ARRIVE after the spawn; a pause for retreat counts too); it also ends a stand whose lotus was taken
-- but whose take step never ran.
-- Game 187 fix (t=274.6, Bex: `stand-result result=cap stood=0.0 held=10.1 dist=437`): the cap used to count from the
-- first think within LOTUS_NEAR. Bex came within 800 at 264.5, the lotus walk gave way to the wave and the laning mode
-- (she went back to 1661), and the 10 s ran out while she walked back in, before she ever stood in the pool. Now the walk
-- has its own limit: think seconds while within LOTUS_NEAR and not arrived (a pause in another mode adds nothing), at
-- most (distance at the walk's start - LOTUS_ARRIVE) / move speed + LOTUS_WALK_PAD; a walk that leaves LOTUS_NEAR and
-- comes back starts a new limit. LOTUS_WALK_BACKSTOP wall seconds after the first walk in end it too. The stand cap
-- counts from the arrival.
RuneRules.LOTUS_AREA = 300
RuneRules.LOTUS_RING = 150
RuneRules.LOTUS_NEAR = 800
RuneRules.LOTUS_STAND_WAIT = 2.5
RuneRules.LOTUS_STAND_WAIT_CONTESTED = 3.5
RuneRules.LOTUS_HOLD_CAP = 10
RuneRules.LOTUS_ARRIVE = 200
RuneRules.LOTUS_WALK_PAD = 3
-- Move speed when the caller gives none (a support's early boots-less speed is about 300).
RuneRules.LOTUS_WALK_SPEED = 300
RuneRules.LOTUS_WALK_BACKSTOP = 20
-- A think gap longer than this (the rune mode lost, e.g. paused for retreat) counts as no time stood in the ring.
RuneRules.LOTUS_THINK_GAP = 0.5
function RuneRules.NewLotusStand(mark, value)
	return { mark = mark, base = value, stood = 0, walked = 0 }
end
-- Wall seconds since the bot arrived at the pool (its first think within LOTUS_ARRIVE after the spawn), 0 before that.
function RuneRules.LotusHeld(stand, now)
	return stand.arrivedAt ~= nil and now - stand.arrivedAt or 0
end
-- Think seconds of the walk in (within LOTUS_NEAR, not arrived yet).
function RuneRules.LotusWalked(stand)
	return stand.walked or 0
end
-- Whether the stand's cap has run out: LOTUS_HOLD_CAP after the arrival, or the walk's limit before it.
function RuneRules.LotusCapped(stand, now)
	if stand.arrivedAt ~= nil then
		return now - stand.arrivedAt >= RuneRules.LOTUS_HOLD_CAP
	end
	if stand.since == nil then
		return false
	end
	if now - stand.since >= RuneRules.LOTUS_WALK_BACKSTOP then
		return true
	end
	return not stand.walkOut and (stand.walked or 0) >= (stand.walkLimit or 0)
end
-- One think of a stand. mark: the spawn this stand is for; dist: bot to pool; contested: an enemy hero in the pool;
-- speed: the bot's move speed (nil: LOTUS_WALK_SPEED). stood (in the ring) and walked (on the way in) count think time
-- only, so a pause in another mode adds nothing; held is wall time since the arrival (the cap).
-- Returns "wait" | "taken" | "gone" | "cap", stood, held and walked. gone / cap stay; taken can still become cap.
function RuneRules.LotusStandStep(stand, now, value, dist, contested, speed)
	if stand.result == "gone" or stand.result == "cap" then
		return stand.result, stand.stood, RuneRules.LotusHeld(stand, now), RuneRules.LotusWalked(stand)
	end
	if now < stand.mark then
		-- Waiting for the spawn: nothing to take yet.
		stand.lastAt = nil
		if value < stand.base then
			stand.base = value
		end
		if value > stand.base then
			-- A lotus left in the pool from before: taken.
			stand.result = "taken"
		end
		return stand.result or "wait", 0, 0, 0
	end
	local dt = 0
	if stand.lastAt ~= nil then
		dt = now - stand.lastAt
		if dt > RuneRules.LOTUS_THINK_GAP or dt < 0 then
			dt = 0
		end
	end
	stand.lastAt = now
	if stand.arrivedAt == nil then
		if dist > RuneRules.LOTUS_NEAR then
			-- Gone out of the pool's reach (another mode took the bot away): the next walk in starts a new limit.
			stand.walkOut = stand.since ~= nil
		elseif stand.since == nil or stand.walkOut then
			stand.since = stand.since or now
			stand.walkOut = nil
			stand.walked = 0
			local v = (speed ~= nil and speed > 0) and speed or RuneRules.LOTUS_WALK_SPEED
			stand.walkLimit = math.max(0, dist - RuneRules.LOTUS_ARRIVE) / v + RuneRules.LOTUS_WALK_PAD
		end
		if dist <= RuneRules.LOTUS_ARRIVE then
			stand.arrivedAt = now
		elseif stand.since ~= nil and not stand.walkOut then
			stand.walked = (stand.walked or 0) + dt
		end
	end
	local held = RuneRules.LotusHeld(stand, now)
	local walked = RuneRules.LotusWalked(stand)
	if stand.result == "taken" then
		if RuneRules.LotusCapped(stand, now) then
			stand.result = "cap"
		end
		return stand.result, stand.stood, held, walked
	end
	if value > stand.base then
		stand.result = "taken"
		return "taken", stand.stood, held, walked
	end
	if value < stand.base then
		-- Eaten or given away while standing: not a pickup, count from here.
		stand.base = value
	end
	if dist <= RuneRules.LOTUS_RING then
		stand.stood = stand.stood + dt
	end
	local wait = contested and RuneRules.LOTUS_STAND_WAIT_CONTESTED or RuneRules.LOTUS_STAND_WAIT
	if stand.stood >= wait then
		stand.result = "gone"
	elseif RuneRules.LotusCapped(stand, now) then
		stand.result = "cap"
	end
	return stand.result or "wait", stand.stood, held, walked
end

-- A bot in the pool finishes its stand before the lane-busy hold takes it back to the lane (#32, game 242 t=541.8:
-- Bloodseeker's `stand-result result=taken value=0->1 stock=3`, then at 543 `lane-busy=true why=wave:3/2` and `lane-busy
-- defer`: the hold returned no desire, so he left after one lotus with no taken-leave line; game 241 t=721, Primal Beast
-- left the top pool the same way with stood=1.0). Live: the stand for this spawn (key) has arrived, has no gone / cap
-- result, its cap has not run out, and the bot is within LOTUS_AREA of the pool. The cap bounds the stay
-- (LOTUS_HOLD_CAP after the arrival).
function RuneRules.LotusStandLive(stand, key, now, dist)
	return stand ~= nil
		and stand.mark == key
		and stand.arrivedAt ~= nil
		and stand.result ~= "gone"
		and stand.result ~= "cap"
		and not RuneRules.LotusCapped(stand, now)
		and dist ~= nil
		and dist <= RuneRules.LOTUS_AREA
end

-- A stand the bot walked off without its result ends (#32). Game 241: Primal Beast held the top pool from 719.5, the
-- lane-busy hold took him off at 721 with stood=1.0, and at 805.7 a pass-by in the same spawn key (LotusSpawnKey reads
-- 720 until 868) read the old arrival: `stand-result result=cap held=85.6 dist=792`. Game 239: Techies arrived at 582.8,
-- the 45 s window closed at 585 with stood=2.4, and his pass-by at 651.7 read `held=68.9`. After the arrival, a stand that
-- no check saw within LOTUS_AREA of its pool for more than LOTUS_LEFT_FOR seconds is left: the caller drops it
-- (`[SHy-LOTUS] stand-end why=left`) and a later visit starts a new one. The time is kept on the stand (nearAt), so a
-- check that runs only now and then (the rune mode's desire returns early while the lane is busy) still reads it.
-- A retreat pause (paused: LotusYieldStep for this spawn) keeps the stand and its arrival clock; a stand with gone / cap
-- keeps its result (the spawn's skip). dist: bot to the stand's pool (nil: dead). Returns true when the stand is left,
-- and whether it had stood its whole cap (LOTUS_HOLD_CAP) while near: that one ends as its cap would (the caller skips
-- the spawn), so a bot that stood the cap out in another mode does not get a second stand for the same spawn.
RuneRules.LOTUS_LEFT_FOR = 2
function RuneRules.LotusStandLeft(stand, now, dist, paused)
	if stand == nil or stand.arrivedAt == nil or stand.result == "gone" or stand.result == "cap" then
		return false, false
	end
	if paused then
		stand.nearAt = now
		return false, false
	end
	local nearAt = stand.nearAt or stand.arrivedAt
	if now - nearAt > RuneRules.LOTUS_LEFT_FOR then
		return true, nearAt - stand.arrivedAt >= RuneRules.LOTUS_HOLD_CAP
	end
	if dist ~= nil and dist <= RuneRules.LOTUS_AREA then
		stand.nearAt = now
	end
	return false, false
end

-- At the pool (#32, maintainer 2026-11-23: "being hit by hero/creep should apply same mechanism like being hit in
-- outside the area but they will try to maintain it unless retreat mode is active"). The hold desire (0.75) used to
-- beat retreat: game 074, 3:00-3:19, Winter Wyvern was hit 1v1 by Leshrac from 0.96 to 0.34 HP while retreat asked
-- 0.30-0.40 (0.61 at 0.42 HP) and lost to it. Now the hold gives way while retreat asks LOTUS_RETREAT_YIELD or more:
-- about the laning mode's 0.30, the level at which retreat took over from laning in that game
-- (`[SHy-FLIP] ... retreat:0.30@184>laning:0.30@186`, printed with %.2f, so a little under 0.30). Retreat's base formula
-- (mode_retreat_generic.lua, the line-533 return) stays well under that for a bot that isn't hit and isn't low: about
-- 0.18 for a healthy bot with an enemy near, minus 0.175 in the laning phase when not hit, so no hit gate is needed.
-- retreatDesire: retreat's last desire (nil when not fresh).
RuneRules.LOTUS_RETREAT_YIELD = 0.29
function RuneRules.LotusHoldYields(retreatDesire)
	return retreatDesire ~= nil and retreatDesire >= RuneRules.LOTUS_RETREAT_YIELD
end
-- A yielding bot resumes the hold only from this close (beside is 800 too). Game 099 t=184: Earth Spirit resumed from
-- 1569 (the old 1600) toward the pool where two enemy heroes stood, was hit again at 186.7, and the enemy took the lotus.
RuneRules.LOTUS_RESUME_DIST = 800
-- The pause state for the spawn at `mark`: one from an earlier spawn is dropped (nil). map_objectives also drops it when
-- the stand gets its result (taken / gone / cap), so a resumed hold isn't ended as "window" after the lotus is taken.
function RuneRules.LotusYieldFor(state, mark)
	if state ~= nil and state.mark ~= mark then
		return nil
	end
	return state
end
-- The yield is a pause, not the end (coordinator, 2026-11-23): the hold returns 0 while retreat asks for it, and comes
-- back when retreat drops below the line while the spawn is still open (in its window, no taken / gone / cap). The spawn
-- is dropped only when it closes (window or cap) during a yield. state: { yielding, resumed } per bot and spawn. open:
-- the spawn's window still runs and it has no result; capped: the stand's wall-time cap ran out; far: the bot is beyond
-- LOTUS_RESUME_DIST. A resumed hold is dropped the same way: game 083 t=199, Zeus resumed from 1074 away and the cap
-- only ended it at `held=18.4` (the stand's own cap step runs within LOTUS_NEAR); game 084 t=395, Pugna printed
-- `hold-resume` 10562 away after a death. poolFoes: enemy heroes at the pool now or within LOTUS_POOL_FOES_MEMORY
-- seconds; a pause does not resume into them (game 099 t=184), it stays paused until they leave or the spawn closes.
-- Returns "hold" | "yield-start" | "yield" | "resume" | "drop".
function RuneRules.LotusYieldStep(state, retreatDesire, open, capped, far, poolFoes)
	if (state.yielding or state.resumed) and (not open or capped or far) then
		state.yielding = false
		state.resumed = false
		return "drop"
	end
	if RuneRules.LotusHoldYields(retreatDesire) then
		if state.yielding then
			return "yield"
		end
		state.yielding = true
		return "yield-start"
	end
	if state.yielding and poolFoes == true then
		return "yield"
	end
	if state.yielding then
		state.yielding = false
		state.resumed = true
		return "resume"
	end
	return "hold"
end

-- Game 095 32:46 (#32): Dire's Viper walked 3982 into Radiant's half for the top lotus, went on after an enemy hero
-- was seen at the pool and after the farm mode withdrew him as outnumbered, and died alone to four heroes.
-- LOTUS_FAR_ENEMY_HALF: no trip into the enemy half from farther than this unless our side holds the pool's lane (an
-- allied hero or creep within LOTUS_SIDE_RADIUS of the pool). LOTUS_POOL_FOES_MEMORY: seconds an enemy hero at the
-- pool keeps the trip off after he leaves the circle or vision (t=1978 pool-foes, t=1979 walk with him beside).
-- LOTUS_WITHDRAW_MEMORY: seconds after the farm mode's enemy-half withdraw. LOTUS_PATH_RADIUS: enemy heroes this close
-- to the way from the bot to the pool.
RuneRules.LOTUS_FAR_ENEMY_HALF = 2000
RuneRules.LOTUS_SIDE_RADIUS = 1600
RuneRules.LOTUS_POOL_FOES_MEMORY = 5
RuneRules.LOTUS_WITHDRAW_MEMORY = 5
RuneRules.LOTUS_PATH_RADIUS = 1200

-- The way to a lotus. s.dist: to the pool; s.enemyHalf: the pool is on the enemy side; s.sideOurs: our hero or creep
-- near the pool; s.contester: the pool's lane bot (IsLotusContester); s.pathFoes: enemy heroes near the way; s.withBot:
-- allied heroes within 1200, the bot counted; s.poolFoesAgo / s.withdrawAgo: seconds since, nil when never.
-- Returns a reason ("withdraw", "pool-foes", "path-foes", "enemy-half") or nil when the walk is fine.
function RuneRules.LotusRouteBlock(s)
	if s.withdrawAgo ~= nil and s.withdrawAgo <= RuneRules.LOTUS_WITHDRAW_MEMORY then
		return "withdraw"
	end
	if s.poolFoesAgo ~= nil and s.poolFoesAgo <= RuneRules.LOTUS_POOL_FOES_MEMORY then
		return "pool-foes"
	end
	local dist = s.dist or 0
	local away = dist > RuneRules.LOTUS_AREA
	local pathFoes = s.pathFoes or 0
	local withBot = math.max(1, s.withBot or 1)
	local theirSide = s.enemyHalf and not s.contester
	if away and pathFoes >= 1 then
		-- On their side one enemy on the way to each of us is enough; elsewhere only when they outnumber us.
		if (theirSide and pathFoes >= withBot) or pathFoes > withBot then
			return "path-foes"
		end
	end
	if theirSide and not s.sideOurs and dist > RuneRules.LOTUS_FAR_ENEMY_HALF then
		return "enemy-half"
	end
	return nil
end

-- Fighting creeps on the walk to a wisdom shrine or a lotus pool (#32, game 122 27:58-28:10, maintainer: "lanaya goes
-- past big wave of dire creep wave only to cover exp shrine. she could have clear them first instead of keep walking
-- while being hit by many creeps"). The walk was a bare move order: creeps hit the bot all the way and it fought only
-- on the shrine (StandFight). A single hit in passing is the last-hit overlay's (#393); this is the stop-and-fight part:
--   clear: 3+ enemy lane creeps (PATH_FIGHT_CLEAR_MIN) ahead of the bot (between it and the objective, within
--     PATH_FIGHT_CORRIDOR of the line) on our half of the map: fight them first;
--   hit-me: else a creep attacking the bot.
-- The fight comes before the objective (maintainer, 2026-12-07, PR #190: "prioritize fight over taking shrine. it's
-- just another side objective. dying when taking shrine is not good"): the window does not gate it. When the fight
-- costs the window (PathFightSlack minus the fight under PATH_FIGHT_SPARE), the pick says so (misses) and the trip ends
-- after the fight instead of walking on late. Safety gates stay: no enemy hero within PATH_FIGHT_HERO_RADIUS (the
-- caller counts them), no enemy tower near. A bot losing to the creeps on it (PathFightLosing) leaves the trip.
RuneRules.PATH_FIGHT_HERO_RADIUS = 1200
RuneRules.PATH_FIGHT_CREEP_RADIUS = 1200
RuneRules.PATH_FIGHT_CORRIDOR = 600
RuneRules.PATH_FIGHT_CLEAR_MIN = 3
-- The HP floor: the shrine trip's own gate (map_objectives.lua: noWhy "hp" under 0.45).
RuneRules.PATH_FIGHT_MIN_HP = 0.45
-- Seconds the window must still hold after the fight: the trip gate reads "window" at 1s left (WisdomTrip), plus 1s.
RuneRules.PATH_FIGHT_SPARE = 2
-- The lotus walk window: the trip's InMarkWindow stayAfter (6s after the mark, map_objectives.lua).
RuneRules.LOTUS_PATH_STAY = 6
-- A lotus trip outside that window (the 45s beside hold, a resumed hold, a pass-by) reads the eta to the next spawn
-- (InMarkWindow: more than the 32s walk-in, LOTUS_PATH_EARLY). The lotus waits in the pool, but an enemy may take it, so
-- such a trip counts a flat LOTUS_PATH_LATE_SLACK as its window.
RuneRules.LOTUS_PATH_EARLY = 32
RuneRules.LOTUS_PATH_LATE_SLACK = 8

-- Seconds the trip can spend on a fight and still make its window: the time left (eta to the mark, negative after it,
-- + the stay after the mark) minus the walk. Wisdom uses the trip gate's own numbers (WisdomTrip: travel > eta +
-- WISDOM_STAY ends the trip), the lotus its walk window. nil eta: unknown.
function RuneRules.PathFightSlack(kind, eta, travel)
	if type(eta) ~= "number" or type(travel) ~= "number" then
		return nil
	end
	if kind ~= "wisdom" and eta > RuneRules.LOTUS_PATH_EARLY then
		return RuneRules.LOTUS_PATH_LATE_SLACK
	end
	local stay = kind == "wisdom" and RuneRules.WISDOM_STAY or RuneRules.LOTUS_PATH_STAY
	return eta + stay - travel
end

-- Where a creep at (cx, cy) is against the walk from the bot (bx, by) to the objective (lx, ly): its distance to that
-- segment and whether it is ahead (its projection falls between the two ends).
function RuneRules.PathPlace(bx, by, lx, ly, cx, cy)
	local dx, dy = lx - bx, ly - by
	local len2 = dx * dx + dy * dy
	local t = 0
	if len2 > 0 then
		t = ((cx - bx) * dx + (cy - by) * dy) / len2
	end
	local ahead = t > 0 and t < 1
	t = math.max(0, math.min(1, t))
	local px, py = bx + dx * t, by + dy * t
	return math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2), ahead
end

-- Seconds to kill a creep: the walk into attack range plus its HP over the bot's damage per second (armor ignored).
local function PathKillSecs(c, s)
	local walk = math.max(0, (c.toMe or 0) - (s.range or 0)) / math.max(250, s.speed or 300)
	return walk + (c.hp or 0) / math.max(1, s.dps or 1)
end

-- Is the bot losing to the creeps hitting it? hpNow / maxHp: its HP; incoming: the creeps' damage per second on it
-- (armor ignored, so on the safe side); killSecs: seconds to kill those creeps. Losing when it is under the HP floor, or
-- when they would take it under the floor before it kills them ("hits faster than it kills").
function RuneRules.PathFightLosing(hpNow, maxHp, incoming, killSecs)
	local margin = (hpNow or 0) - RuneRules.PATH_FIGHT_MIN_HP * math.max(1, maxHp or 1)
	if margin <= 0 then
		return true
	end
	if (incoming or 0) <= 0 then
		return false
	end
	return margin / incoming < (killSecs or 0)
end

-- s.foes: enemy heroes within PATH_FIGHT_HERO_RADIUS; s.enemyTower: an enemy tower near the bot; s.hpNow, s.maxHp: the
-- bot's HP; s.incoming: damage per second from the creeps attacking it; s.slack: PathFightSlack (nil: unknown);
-- s.dps, s.range, s.speed: the bot's; s.prev: the creep index fought last think (kept while it still qualifies);
-- s.creeps: { hp, toMe, toPath, ahead, onMe, home } (home: on our half of the map).
-- Returns the creep index, why ("clear" | "hit-me"), the seconds the fight costs and misses (true when the fight costs
-- the trip its window); or nil and the reason ("foes" | "tower" | "losing" | "hp" | "none").
function RuneRules.PathFightPick(s)
	if (s.foes or 0) > 0 then
		return nil, "foes"
	end
	if s.enemyTower then
		return nil, "tower"
	end
	local creeps = s.creeps or {}
	-- The creeps on the bot: if it loses to them, it leaves the trip (the caller ends it, retreat takes over).
	local onMeHp, onMeCount = 0, 0
	for _, c in ipairs(creeps) do
		if c.onMe then
			onMeHp = onMeHp + (c.hp or 0)
			onMeCount = onMeCount + 1
		end
	end
	local maxHp = math.max(1, s.maxHp or 1)
	if onMeCount > 0 and RuneRules.PathFightLosing(s.hpNow, maxHp, s.incoming, onMeHp / math.max(1, s.dps or 1)) then
		return nil, "losing"
	end
	if (s.hpNow or 0) / maxHp < RuneRules.PATH_FIGHT_MIN_HP then
		return nil, "hp"
	end
	local slack = s.slack
	local function misses(cost)
		return type(slack) ~= "number" or slack - cost < RuneRules.PATH_FIGHT_SPARE
	end
	-- Clear a wave on our side between the bot and the objective.
	local wave, waveHp, nearest, waveCount = {}, 0, nil, 0
	for i, c in ipairs(creeps) do
		if c.ahead and c.home and (c.toPath or math.huge) <= RuneRules.PATH_FIGHT_CORRIDOR then
			wave[i] = true
			waveCount = waveCount + 1
			waveHp = waveHp + (c.hp or 0)
			if nearest == nil or (c.toMe or 0) < (creeps[nearest].toMe or 0) then
				nearest = i
			end
		end
	end
	if waveCount >= RuneRules.PATH_FIGHT_CLEAR_MIN then
		local cost = waveHp / math.max(1, s.dps or 1)
			+ math.max(0, (creeps[nearest].toMe or 0) - (s.range or 0)) / math.max(250, s.speed or 300)
		local pick = (s.prev ~= nil and wave[s.prev]) and s.prev or nearest
		return pick, "clear", cost, misses(cost)
	end
	-- A creep hitting the bot: the one fought last think, else the lowest HP.
	local best = nil
	for i, c in ipairs(creeps) do
		if c.onMe then
			if i == s.prev then
				best = i
				break
			end
			if best == nil or (c.hp or 0) < (creeps[best].hp or 0) then
				best = i
			end
		end
	end
	if best ~= nil then
		local cost = PathKillSecs(creeps[best], s)
		return best, "hit-me", cost, misses(cost)
	end
	return nil, "none"
end

-- A laning core and its wave at a river rune (maintainer, game 189: "sniper often take rune when the creep wave meet
-- at the middle river. he left the wave for rune, radiant wave lose. and when he back from taking rune, he took path
-- to the middle river where enemy sniper and creeps wait for him. should have waited the creep to push a bit ... then
-- it's safer to take rune"). Game 189: Sniper's 2:00 walk started at t=116 when the lane read `lane-busy=false
-- why=pushed` four seconds after `wave:4/4` (the mid front at the river is within 1600 of their mid T1); his 4:00 walk
-- (t=232, 825 from the spot) was under the old 1000 cut and never asked; by t=241-248 the wave was gone
-- (`no-wave-back wave=dying`, `duel-lane-leave why=no-wave`).

-- "Pushed" only when the front is this close to their T1 and at most this share of its distance to our T1 (a mid
-- front at the river is within 1600 of their mid T1 but not pushed), with our creeps at least as many as theirs.
RuneRules.PUSHED_T1_DIST = 1600
RuneRules.PUSHED_T1_SHARE = 0.5
-- Whether a lane wave can be left. theirs / ours: lane creeps within 1000 of our front; toTheirT1 / toOurT1: the
-- front's distance to their / our T1 of that lane (nil: tower gone). Returns ok, why ("no-wave", "pushed",
-- "winning", "wave-even").
function RuneRules.WaveSafeToLeave(theirs, ours, toTheirT1, toOurT1)
	theirs, ours = theirs or 0, ours or 0
	if theirs == 0 then
		return true, "no-wave"
	end
	if
		toTheirT1 ~= nil
		and toTheirT1 <= RuneRules.PUSHED_T1_DIST
		and (toOurT1 == nil or toTheirT1 <= RuneRules.PUSHED_T1_SHARE * toOurT1)
		and ours >= theirs
	then
		return true, "pushed"
	end
	-- Winning only with at most one enemy creep left (games 159 and 166: a rune trip left a wave not cleared).
	if ours >= theirs + 2 and theirs <= 1 then
		return true, "winning"
	end
	return false, "wave-even"
end

-- A "free" lane answer counts only after it held this long (game 189 t=112 -> 116: wave 4/4, then free for one read
-- as the waves met). Busy counts at once.
RuneRules.FREE_CONFIRM = 2
-- freeSince: when the lane first read free in this run (nil: it reads busy). Returns whether the lane counts free.
function RuneRules.FreeConfirmed(freeSince, now)
	return freeSince ~= nil and now - freeSince >= RuneRules.FREE_CONFIRM
end

-- An enemy hero closer to the rune spot than the bot takes it first: the walk only leaves the wave ("enemy-closer").
function RuneRules.EnemyCloser(botDist, enemyDists)
	for _, d in ipairs(enemyDists or {}) do
		if d < botDist then
			return true
		end
	end
	return false
end

-- A spot this close needs no wave check (the bot stays by its wave).
RuneRules.WAVE_SPOT_NEAR = 400

-- The walk back to the lane after a river rune trip. Direct to the lane front, unless the straight way passes an enemy
-- hero within his attack range + RETURN_HERO_PAD or RETURN_CREEPS enemy lane creeps within RETURN_CREEP_PAD of it:
-- then first to a point on our side of the front (behind our creeps).
RuneRules.RETURN_HERO_PAD = 200
RuneRules.RETURN_CREEP_PAD = 500
RuneRules.RETURN_CREEPS = 2
local function Dist2(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
local function SegDist(p, a, b)
	local vx, vy = b.x - a.x, b.y - a.y
	local len2 = vx * vx + vy * vy
	if len2 <= 0 then
		return Dist2(p, a)
	end
	local t = math.max(0, math.min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2))
	return Dist2(p, { x = a.x + vx * t, y = a.y + vy * t })
end
RuneRules.SegDist = SegDist
-- bot, front: points; heroes: { x, y, range } enemy heroes seen; creeps: points of enemy lane creeps. Returns
-- "direct" or "detour".
function RuneRules.ReturnRoute(bot, front, heroes, creeps)
	for _, h in ipairs(heroes or {}) do
		if SegDist(h, bot, front) <= (h.range or 600) + RuneRules.RETURN_HERO_PAD then
			return "detour"
		end
	end
	local near = 0
	for _, c in ipairs(creeps or {}) do
		if SegDist(c, bot, front) <= RuneRules.RETURN_CREEP_PAD then
			near = near + 1
		end
	end
	if near >= RuneRules.RETURN_CREEPS then
		return "detour"
	end
	return "direct"
end

-- Is a river spot contested (#32, game 213)? enemies / allies: heroes within 900 of the spot (the bot counted in
-- allies); hit: a hero hit the bot in the last 1.5 s. More enemies than allies always is. A hit counts only when our
-- side is not ahead there: at the horn Riki stood on the bottom bounty with Pudge and Sniper, Io hit him once, and
-- the old rule (any hit with an enemy at the spot) ended all three walks (`water-skip why=contested enemies=1
-- allies=3 hit=true`); Radiant Puck took the rune at 1:17.
function RuneRules.SpotContested(enemies, allies, hit)
	return enemies > allies or hit and enemies >= 1 and enemies >= allies
end

-- The team's rune check record (#32, game 213; maintainer: "yes team record would be good"), like the lotus pools'
-- check-in board. A rune's status is not to be trusted from afar: at 5:05 the top water rune lay on its spot while
-- Radiant's read flipped up / missing (4:02-5:08) and Puck turned back 844 away on a missing read. So a bot standing
-- within SPOT_CHECK_NEAR of a spot notes what it found there, per team and spot, with the spawn cycle the check
-- belongs to: "up" (reads available), "taken" (an earlier check of this cycle found it up), "empty". A missing read in
-- the first SPOT_CHECK_SETTLE s of a cycle is not noted (the new rune may not show yet). checks: RuneRules.runeChecks
-- (one table per team VM, like passClaims), keyed by team and rune id.
RuneRules.SPOT_CHECK_NEAR = 150
RuneRules.SPOT_CHECK_SETTLE = 1
RuneRules.runeChecks = {}
-- Notes a check. cycle: the start of the spot's current spawn cycle. Returns whether the record changed (a new cycle
-- or a new finding: one log line per check), and the finding (nil when not noted).
function RuneRules.NoteCheck(checks, key, cycle, now, available, by)
	local prev = checks[key]
	if prev ~= nil and prev.cycle ~= cycle then
		prev = nil
	end
	local found = "empty"
	if available then
		found = "up"
	elseif prev ~= nil and prev.found ~= "empty" then
		found = "taken"
	elseif now - cycle < RuneRules.SPOT_CHECK_SETTLE then
		return false, nil
	end
	checks[key] = { cycle = cycle, at = now, found = found, by = by }
	return prev == nil or prev.found ~= found, found
end
-- The check of this cycle, or nil.
function RuneRules.CheckThisCycle(checks, key, cycle)
	local check = checks[key]
	if check ~= nil and check.cycle == cycle then
		return check
	end
	return nil
end
-- A check of this cycle that found the spot empty or taken: nobody else needs to walk there.
function RuneRules.CheckedEmpty(check)
	return check ~= nil and check.found ~= "up"
end
-- A bot walking to a river spot keeps going on a missing read until it is within SPOT_CHECK_NEAR, while no check of
-- this cycle found it empty (the missing read alone is not trusted for river spots, game 213 5:05).
-- dist: to the spot; check: CheckThisCycle.
function RuneRules.KeepWalkOnMissing(isRiver, missing, dist, check)
	return isRiver and missing and dist > RuneRules.SPOT_CHECK_NEAR and not RuneRules.CheckedEmpty(check)
end
RuneRules.SPOT_CHECK_FOR = 8
RuneRules.SPOT_CHECK_DESIRE = 0.7
-- A river bounty or water rune found up on the check: stand on it SPOT_CHECK_HOLD s at SPOT_CHECK_HOLD_DESIRE for
-- Valve's item mode (0.90 beats it), as the river-return hold (0.60) does.
RuneRules.SPOT_CHECK_HOLD = 4
RuneRules.SPOT_CHECK_HOLD_DESIRE = 0.6
RuneRules.SPOT_CHECK_RANGE = 1600

-- A river rune our team saw lying and walked away from (#32, game 213: the Dire left the horn bounty up at 0:08 to
-- chase Io; from then the spot was out of their vision and its status read missing at 0:20 and 1:00, up at 0:40,
-- while the rune lay there until 1:17). Out of close range the status can't be trusted either way (game 062 kept
-- taken runes "up"), so the team keeps its last sighting: per team and spot, the spawn it was seen up in. Only a check
-- on the spot (the record above) that found it empty or taken clears it. memory: RuneRules.riverLeft (one table per
-- team VM). visible: the spot is in our vision now; up: it reads available with a bounty or water type;
-- checkedEmpty: RuneRules.CheckedEmpty of this cycle's check. Returns whether the team knows the rune is still there.
RuneRules.riverLeft = {}
function RuneRules.RiverLeftUp(memory, key, spawn, visible, up, checkedEmpty)
	if checkedEmpty then
		memory[key] = nil
		return false
	end
	if visible and up then
		memory[key] = spawn
		return true
	end
	return memory[key] == spawn
end

-- The mid's power-rune check through the laning phase (#32, game 213: nobody checked the 6:00 or 8:00 power rune;
-- both spots read unknown from 6:03 to 7:43, the old window stopped at 6:00 and the lane-busy defer held the mid in
-- lane). 2:00 and 4:00 are water runes (the river walk, RuneMode.WaterWalk); the check starts with the 6:00 spawn.
-- A check starts POWER_CHECK_BEFORE s before an even-minute spawn up to POWER_CHECK_START_AFTER s after it, for the
-- nearer river spot within POWER_CHECK_RANGE, and is not held back by a busy lane (one spawn every 2 minutes, and
-- a power rune is the mid's main gank tool). It runs at POWER_CHECK_DESIRE (above an active laning mode, ~0.56-0.66;
-- below fights and retreat) until the spot is seen empty or taken, the bot is in danger, or POWER_CHECK_FOR s after
-- the spawn.
RuneRules.POWER_CHECK_FROM = 6 * 60
RuneRules.POWER_CHECK_CYCLE = 120
RuneRules.POWER_CHECK_BEFORE = 5
RuneRules.POWER_CHECK_START_AFTER = 5
RuneRules.POWER_CHECK_RANGE = 2500
RuneRules.POWER_CHECK_FOR = 15
RuneRules.POWER_CHECK_DESIRE = 0.7
-- The spawn a new check is for, or nil outside the start window.
function RuneRules.PowerCheckSpawn(now)
	local spawn = math.floor((now + RuneRules.POWER_CHECK_BEFORE) / RuneRules.POWER_CHECK_CYCLE)
		* RuneRules.POWER_CHECK_CYCLE
	if spawn < RuneRules.POWER_CHECK_FROM or now - spawn > RuneRules.POWER_CHECK_START_AFTER then
		return nil
	end
	return spawn
end
-- One think of a running check: "go", or "end" and why. sinceSpawn: now - spawn (negative before it); dist: to the
-- spot; checked: this spawn's check of the spot (the team record) or nil; danger: outnumbered or low HP.
-- A missing read from afar is not trusted (game 213); the check ends when a bot on the spot found it empty or taken
-- (the rune picked up, by this bot too), or when another ally found it up there (that ally takes it).
-- far: the walk to the other spot (PowerFarDecision) has its own limits, POWER_FAR_FOR s more and POWER_FAR_MAX_DIST.
function RuneRules.PowerCheckStep(sinceSpawn, dist, checked, danger, me, far)
	if danger then
		return "end", "danger"
	end
	if sinceSpawn > RuneRules.POWER_CHECK_FOR + (far and RuneRules.POWER_FAR_FOR or 0) then
		return "end", "timeout"
	end
	if dist > (far and RuneRules.POWER_FAR_MAX_DIST or RuneRules.POWER_CHECK_RANGE + 1000) then
		return "end", "far"
	end
	if checked ~= nil and checked.found ~= "up" then
		return "end", checked.found
	end
	if checked ~= nil and checked.by ~= me then
		return "end", "ally-on-it"
	end
	return "go"
end

-- The other river spot (maintainer, game 213: "the mid should check for the other spot only during laning and when the
-- ally creep wave still pushing, buying the time to check. otherwise defend mid lane when pushed. make sure to check
-- the route to not be ambushed"). A power rune spawns at one of the two spots (unverified in game data; the game 212-213
-- watch lines never showed one at both), and the other one is ~3650 from mid. After the near spot was found empty,
-- the mid walks on to the other one only in the laning stage, within POWER_FAR_LATE s of the spawn, when no ally
-- checked that spot this cycle, while our wave pushes (WavePushing) and the route is safe (FarRouteSafe). The walk is
-- dropped at once when either of the last two fails.
RuneRules.POWER_FAR_LATE = 20
RuneRules.POWER_FAR_FOR = 15
RuneRules.POWER_FAR_MAX_DIST = 5000
RuneRules.POWER_FAR_ROUTE_PAD = 1200
-- Returns "go", or "skip" and why: late | checked | wave | route.
function RuneRules.PowerFarDecision(inLaning, sinceSpawn, checked, wavePushing, routeSafe)
	if not inLaning or sinceSpawn > RuneRules.POWER_FAR_LATE then
		return "skip", "late"
	end
	if checked then
		return "skip", "checked"
	end
	if not wavePushing then
		return "skip", "wave"
	end
	if not routeSafe then
		return "skip", "route"
	end
	return "go"
end
-- Our wave pushes: the lane read is safe to leave (WaveSafeToLeave: pushed or winning), or no enemy creep is at the
-- front while ours are there. Their next wave meeting ours at the river counts as not pushing.
function RuneRules.WavePushing(theirs, ours, toTheirT1, toOurT1)
	local safe, why = RuneRules.WaveSafeToLeave(theirs, ours, toTheirT1, toOurT1)
	return safe and (why ~= "no-wave" or (ours or 0) >= 1)
end
-- from / to: points; enemies: points of enemy heroes seen in the last few seconds; enemiesAtSpot / alliesAtSpot: heroes
-- near the far spot (the bot counted as an ally). Safe when no enemy is within POWER_FAR_ROUTE_PAD of the way and they
-- are not more than we are at the spot.
function RuneRules.FarRouteSafe(from, to, enemies, enemiesAtSpot, alliesAtSpot)
	if (enemiesAtSpot or 0) > (alliesAtSpot or 0) then
		return false
	end
	for _, e in ipairs(enemies or {}) do
		if SegDist(e, from, to) <= RuneRules.POWER_FAR_ROUTE_PAD then
			return false
		end
	end
	return true
end

return RuneRules
