-- Shared bot system: pure tower-dive rules (no bot API calls), so they can be tested with real numbers.
local DiveRules = {}

-- After the early game, should a bot that an enemy T1/T2 is shooting stop its chase (mode_retreat_generic.lua,
-- Retreat.ShouldRun)? The early-game anti-dive (#83) covers the first 12 minutes; after that nothing pulled a
-- chaser out of tower range, and most heroes run Valve's attack mode, which has no tower check (#12: game 048,
-- 17:30, Skywrath took Dire's mid T1 while chasing Sniper; game 037, 20:30, Radiant fought behind Dire's bottom
-- T1 - whether the tower was on them there is not in that game's log).
--   s.towerOnBot   the tower is attacking this bot or hit it in the last 1.5s
--   s.entering     the tower is not on the bot yet, but its hero target stands inside the tower's range and the bot
--                  is close enough to follow it in. Game 063: 6 of 23 chase-stops died within 5s, all in retreat:
--                  the stop came once the tower already shot, with 2-3 heroes on the bot.
--   s.outerTower   the tower is a T1 or T2 (fights at a T3/T4 are base fights: no decision there)
--   s.pushing      the bot is in a push mode (PushThink steps out of tower aggro itself)
--   s.hasTarget    the bot has a hero target it can attack
--   s.teamDamage   damage the bot and the allies near can do to that target in the window (2 tower shots)
--   s.targetHealth the target's HP
--   s.committed    the target is in reach and disabled or under 40% HP (IsCommittedKill)
--   s.botHealth    the bot's HP
--   s.shotDamage   one tower shot on this bot, after armor
--   s.enemyDamage  what the visible enemy heroes near the bot can do to it in the same window. Game 063, 23:44-23:52:
--                  Earth Spirit was stopped twice at 85-100% HP with the tower doing 60-80 a shot, and three heroes
--                  killed him 2s after the second stop.
--   s.backup       other enemy heroes near the target or the bot, seen now or in the last 5 s: the tower-dive gate's
--                  count (TowerDive.Backup, tower_dive.lua). Live game e49033b, 15:22: all four Radiant chasers printed
--                  `tower-dive act=no why=backup backup=2` on Undying at Dire's bottom T1, while this rule kept Techies
--                  and Sniper on him (`dive why=killable hp=1043 shot=58 dmg=532 targetHp=221 enemyDmg=514`);
--                  Earthshaker, Necrophos and Puck came, both died (t=933, t=935), no kill.
-- The chase stays only when the target dies within the tower's next 2 shots (or is a committed kill) and the bot
-- survives those 2 shots plus one more to walk out, plus the enemy heroes' damage, and no enemy backup is near (the
-- tower-dive gate's veto: a kill or a committed kill with backup leaves, why=backup). Returns "stay" or "leave" and
-- the reason, or nil (no decision: the tower is not on the bot and it is not entering after a target, the tower is
-- a T3/T4, or a push mode handles it).
function DiveRules.TowerChaseDecision(s)
	if not s.outerTower or s.pushing then
		return nil
	end
	-- Entering needs a hero target inside the tower's range: a bot walking past a T1/T2 is no chase.
	if not s.towerOnBot and not (s.entering and s.hasTarget) then
		return nil
	end
	if s.botHealth <= s.shotDamage * 3 + (s.enemyDamage or 0) then
		return "leave", "low-hp"
	end
	if not s.hasTarget then
		return "leave", "no-target"
	end
	local stayWhy = (s.teamDamage >= s.targetHealth and "killable") or (s.committed and "committed") or nil
	if stayWhy == nil then
		return "leave", "not-killable"
	end
	if (s.backup or 0) > 0 then
		return "leave", "backup"
	end
	return "stay", stayWhy
end

-- Before the tower edge: a bot going on someone (attack / roam / team roam / defend ally) toward an enemy T2/T3,
-- up to the tower's range + APPROACH_MARGIN away and not in range yet, while what the visible enemy heroes near can
-- do to it in the window plus 3 tower shots is its HP or more ("dead on paper"). Game 065: 9 of 30 chase-stop /
-- tower-entry-stop lines were followed by the bot's death within 5s, all why=low-hp at the tower edge with 1-4 enemy
-- heroes whose damage was above the bot's HP (e.g. Zeus t=2150 tower-entry-stop hp=396 enemyDmg=5905 enemies=4 at
-- Dire's top T2, dead the same second): by the edge it was too late to walk out.
--   s.outerTower   the tower is a T2 or T3 (the caller's check here; the edge rule's is T1/T2)
--   s.pushing      as in TowerChaseDecision
--   s.approaching  the bot is outside the tower's range, within range + APPROACH_MARGIN, going on someone, and its
--                  hero target is nearer the tower than it is, or it is moving toward the tower
--   s.botHealth, s.shotDamage, s.enemyDamage   as in TowerChaseDecision
-- Returns "leave", "low-hp", or nil (no decision here: the edge rule decides once the bot gets there).
DiveRules.APPROACH_MARGIN = 600
function DiveRules.TowerApproachDecision(s)
	if not s.outerTower or s.pushing or not s.approaching then
		return nil
	end
	if s.botHealth <= s.shotDamage * 3 + (s.enemyDamage or 0) then
		return "leave", "low-hp"
	end
	return nil
end

-- Does a chase after a target inside the tower's range take the bot into it? Yes when the bot already stands inside,
-- or when even the spot on the far side of the target (target distance + the bot's attack range) is inside: a ranged
-- bot that can hit the target from outside the range is not entering. Distances are to the tower.
function DiveRules.MustEnterTowerRange(botDist, targetDist, attackRange, towerRange)
	return botDist <= towerRange or targetDist + attackRange <= towerRange
end

-- After a stop the bot keeps out of that tower for HOLD_SECONDS. Game 063, 23:44: Earth Spirit's first stop ran him
-- for the fixed 2.88s, then team roam and farm walked him back past the tower; he was stopped again at 23:50 and died
-- at 23:52. The hold zone is the tower's range + HOLD_MARGIN; once the bot is inside it, it walks out to
-- HOLD_MARGIN + HOLD_RELEASE so the next mode does not flip with retreat right at the edge.
DiveRules.HOLD_SECONDS = 9
DiveRules.HOLD_MARGIN = 200
DiveRules.HOLD_RELEASE = 150

-- dist: the bot's distance to the tower; range: the tower's attack range; inside: the bot was in the zone at the
-- last check; margin: the zone beyond the range (HOLD_MARGIN, or APPROACH_MARGIN after a stop before the edge).
-- Returns whether to run out now, the new "inside" state, and whether the bot just came back into the zone after a
-- run had walked it out (entered: the caller latches the hold, see below).
-- latched: a re-entry in this hold latched it: the bot runs until the hold ends (TowerHoldEnd: the time is over and
-- the bot is out of the zone), with no distance release and no push pause. Game 087, Zeus: a run ends at the zone +
-- HOLD_RELEASE, and the mode that walked him in walks him in again at once. Radiant's bottom T1, t=948-957: attack
-- (0.95, chasing Lion) walked him back from 1021 to 630 after the stop, retreat 1.10 ran him out, push 0.91 took
-- over: push>attack>retreat>push>attack>retreat>push in 9s. Radiant's mid T1, t=1027-1037: push walked him in during
-- the pause and dropped (push-gate cannot-push), team roam (help-core) walked him from 1099 to 882 and 859, retreat and
-- push flipped, and he died at t=1037 with 4 enemies on him.
function DiveRules.TowerHoldRun(dist, range, inside, margin, latched)
	margin = margin or DiveRules.HOLD_MARGIN
	if latched then
		return true, true, false
	end
	if dist < range + margin then
		return true, true, not inside
	end
	if inside and dist < range + margin + DiveRules.HOLD_RELEASE then
		return true, true
	end
	return false, false
end

-- The latched hold at the top desire (#305 item 4, maintainer decision Q5, 2026-12-29: "while the bot is inside the
-- tower's zone and no team finish runs, the latched tower hold uses the engine's maximum desire"; no rule about live
-- enemies near the tower). Game 314 (lobby), t=1255-1258, Bloodseeker at Radiant's top T1: the re-entry latched the
-- hold (`tower-hold-latch on=1 why=reentry dist=847`), its retreat read 1.10 (`desire=1.10 line=250`), Valve's attack
-- mode read 1.13 and walked him back in to 610 (`[SHy-FLIP] ... retreat:1.10@1256>attack:1.13@1256>retreat:1.10@1256>
-- attack:1.13@1257`). The engine has no top desire (desires above 1 are accepted, docs/BOT_API_RUNTIME.md;
-- BOT_MODE_DESIRE_ABSOLUTE is our own 0.7 step, global_overrides.lua, under the hold's 1.10), so the top is the highest
-- desire our modes return after the horn (retreat's 2.00; the outpost's 2.5 is a pre-horn hold): above every other
-- mode desire read in the 322 match logs to date (Valve's attack mode up to 1.71 and Valve's roam 1.82 in `mode=`
-- reads; our team roam snipe, outpost hero holds and tower defence 1.50, assemble 1.52).
-- latched: the hold is latched (a re-entry); finish: the team finish is on (DiveRules.TeamFinish: the latch is off
-- then); dist / zone: the bot's distance to the tower and the hold zone (range + margin); wasTop: the last check
-- answered true. Inside means as in TowerHoldRun: in the zone, and once in, until zone + HOLD_RELEASE (no top / 1.10
-- flip at the zone's edge).
DiveRules.HOLD_TOP_DESIRE = 2.0
function DiveRules.TowerHoldTop(latched, finish, dist, zone, wasTop)
	if not latched or finish then
		return false
	end
	if dist < zone then
		return true
	end
	return wasTop == true and dist < zone + DiveRules.HOLD_RELEASE
end

-- Team finish (maintainer's decision D9 on #159, 2026-11-27: "team finish wins: no latch while 3+ allies push the
-- same tower. count only healthy bots, unhealthy bots shuld stay away from tower if there are no creeps to deflect
-- tower attack"). While it is on, a re-entry does not latch the hold and a latched hold acts unlatched (a push pauses
-- it again); when it turns off, the latch rule applies again. Game 087, 15:48-15:57: the latch would have walked Zeus
-- out of Radiant's bottom T1 for about 5s while 4 allies finished it.
--   healthyAllies   other allied heroes (humans too; not the bot, no illusions) alive within FINISH_RADIUS of the
--                   hold tower with HP at or above FINISH_HEALTHY_HP
--   botHealthy      the bot's own HP is at or above FINISH_HEALTHY_HP
--   creepsInRange   allied lane creeps stand inside the tower's attack range (they can take its aggro)
--   now, fullAt     game time, and the last time the full rule held (nil: it is off)
-- Returns whether the finish is on and the new fullAt (store it for the next check).
-- On needs FINISH_ALLIES (3) healthy allies. Once on, it stays on while FINISH_KEEP_ALLIES (2) are there, for up to
-- FINISH_KEEP_SECONDS after the full rule last held: one ally stepping out past 1200 or dipping under 60% for a moment
-- would otherwise flip latch / no latch every think, the push / attack / retreat flipping the latch was made to stop.
-- Below 2 allies it ends at once (no team to finish with). The bot's own cover has no grace: an unhealthy bot with no
-- creeps in the range ends it at once, as the decision says (it should stay away; the HP only falls under the tower).
-- 0.6: the HP under which a push steps out of tower aggro (push.lua tower-step-out, hpRatio < 0.6) and retreat's
-- hard-retreat starts (HardRetreatDesire, hpRatio < 0.6). A lower line would let the finish pause the hold while the
-- push walks the bot out anyway.
DiveRules.FINISH_ALLIES = 3
DiveRules.FINISH_KEEP_ALLIES = 2
DiveRules.FINISH_KEEP_SECONDS = 2
DiveRules.FINISH_RADIUS = 1200
DiveRules.FINISH_HEALTHY_HP = 0.6
function DiveRules.TeamFinish(healthyAllies, botHealthy, creepsInRange, now, fullAt)
	healthyAllies = healthyAllies or 0
	if not (botHealthy or creepsInRange) or healthyAllies < DiveRules.FINISH_KEEP_ALLIES then
		return false, nil
	end
	if healthyAllies >= DiveRules.FINISH_ALLIES then
		return true, now
	end
	if fullAt ~= nil and now - fullAt <= DiveRules.FINISH_KEEP_SECONDS then
		return true, fullAt
	end
	return false, nil
end

-- Which healthy allies at the hold tower count for TeamFinish (game 107 fix): D9 is "no latch while 3+ allies push the
-- same tower", but the count was proximity only. Game 107, 17:02-17:18: five Dire bots chased Earth Spirit into
-- Radiant's mid T1 in attack mode, not a push. Four healthy allies stood within 1200 with a creep in the tower's
-- range, so the finish turned on, re-entries did not latch, and Huskar, Zeus, Spirit Breaker, Templar Assassin and
-- Keeper of the Light flipped retreat 1.10 / attack 0.95 every 1-2 s. An allied bot now counts only while it is in a
-- push mode. A human counts by proximity as before: the active mode of a human hero is not a decision of ours
-- (unverified what GetActiveMode returns for one).
--   isBot     the ally is a bot
--   pushing   the ally's active mode is a push mode (Fu.IsPushing)
function DiveRules.FinishAllyCounts(isBot, pushing)
	return not isBot or pushing == true
end

-- The hold's tower falls to this bot's own hits (#12, live game 213 22:52-23:03, maintainer 30:00: "tower hp is low and
-- we can finish fast, keep attacking even if no ally creep nearby"): Dire's mid T1 at 41 HP (2%), and the stopped dive
-- walked Bloodseeker (dist 612) and Primal Beast (dist 866) out for 8.7s (`tower-hold-run why=not-killable finish=0`);
-- the tower stood at 41 HP. The walk-out (bots/lib/systems/tower_hold_walk.lua) attacks the tower instead when:
-- it can be hit (no Glyph, not invulnerable), it falls to TOWER_FINISH_HITS of this bot's hits or is under
-- TOWER_FINISH_RATIO of its HP, those hits land within TOWER_FINISH_SECONDS (the walk into attack range included), the
-- bot is at TOWER_FINISH_MIN_HP or more, and fewer enemy heroes than ours (the bot included) are near it.
-- s: attackable, towerHp, towerHpRatio, hitDamage (this bot's damage per hit on the tower), walkSecs (seconds to walk
-- into attack range), windup (seconds to the first hit landing: attack point, plus the flight for a projectile), spa
-- (seconds per attack), hp (the bot's HP ratio), enemies, allies (heroes within 1200 of the bot, it included).
-- Returns go, why (finish | closed | hits | slow | hp | enemies), hits needed and seconds to land them. Choices, not
-- game data.
DiveRules.TOWER_FINISH_HITS = 2
DiveRules.TOWER_FINISH_RATIO = 0.05
DiveRules.TOWER_FINISH_SECONDS = 3
DiveRules.TOWER_FINISH_MIN_HP = 0.35
function DiveRules.TowerHoldFinish(s)
	if not s.attackable or (s.towerHp or 0) <= 0 or (s.hitDamage or 0) <= 0 then
		return false, "closed"
	end
	local hits = math.ceil(s.towerHp / s.hitDamage)
	local secs = (s.walkSecs or 0) + (s.windup or 0) + (hits - 1) * (s.spa or 1.7)
	if hits > DiveRules.TOWER_FINISH_HITS and (s.towerHpRatio or 1) >= DiveRules.TOWER_FINISH_RATIO then
		return false, "hits", hits, secs
	end
	if secs > DiveRules.TOWER_FINISH_SECONDS then
		return false, "slow", hits, secs
	end
	if (s.hp or 0) < DiveRules.TOWER_FINISH_MIN_HP then
		return false, "hp", hits, secs
	end
	if (s.enemies or 0) >= math.max(1, s.allies or 1) then
		return false, "enemies", hits, secs
	end
	return true, "finish", hits, secs
end

-- What the hold does at this check. A push pauses it instead of ending it: PushThink steps out of tower aggro itself,
-- and retreat must not pull a bot out of a team siege. Game 064, 12:24-12:31: Alchemist was stopped at Dire's mid T1
-- (tower-entry-stop), one push-mode think during the hold cleared it, and attack mode walked him back under the
-- tower 7s later (chase-stop). The 9s clock stops while paused (TowerHoldPausedUntil); the hold resumes when the
-- push ends.
--   now, untilTime   game time and the hold's end; towerValid: the tower still stands
--   pushing          the bot is in a push mode now; paused: the last check paused the hold
-- A team siege of the hold tower ends the hold ("siege"): the bot pushes the hold tower's lane, 2+ allied heroes
-- stand at that tower, and the stop was why=no-target (no hero chase: the tower simply shot it during the siege).
-- Game 065, t=941-948: Dark Willow was stopped (no-target) at Radiant's top T1 while her team pushed it; pause and
-- resume alternated with push 0.90 / attack 0.65 / retreat 1.10 and the 9s ran out with her inside the zone. A chase
-- stop (low-hp, not-killable) keeps the pause: game 064, Alchemist was stopped chasing Tiny at the mid T1 his team
-- was pushing, and attack mode walked him back under it once the hold was gone.
--   pushLaneTower    the hold tower is in the lane the bot pushes; alliesAtTower: other allied heroes at it
--   why              the stop's reason
--   mustRun          the hold is latched (TowerHoldRun: a re-entry): a push no longer pauses it. An unlatched hold
--                    keeps the pause in any zone (a push steps out of tower aggro itself; game 064, Alchemist). A push
--                    that walked the bot back in and then dropped leaves it inside the zone at the resume: that is the
--                    re-entry (game 087, t=1030, Zeus at Radiant's mid T1, resumed at 882 of 900 in team roam), and
--                    the latch keeps the next push from pausing the run. nil: the old rule (a push always pauses).
-- Returns "expire" (drop the hold), "siege" (drop it: team siege), "pause", "resume" (first check after a pause)
-- or "keep".
DiveRules.SIEGE_ALLIES = 2
function DiveRules.TowerHoldState(
	now,
	untilTime,
	towerValid,
	pushing,
	paused,
	pushLaneTower,
	alliesAtTower,
	why,
	mustRun
)
	if now > untilTime or not towerValid then
		return "expire"
	end
	if pushing and pushLaneTower and (alliesAtTower or 0) >= DiveRules.SIEGE_ALLIES and why == "no-target" then
		return "siege"
	end
	if pushing and not mustRun then
		return "pause"
	end
	if paused then
		return "resume"
	end
	return "keep"
end

-- The hold's clock stops during a pause. Game 068, t=924-932: Clinkz's hold was paused by a push at left=4.0 and
-- resumed at t=928 with left=0.1 (the clock had run on), 753 from Radiant's mid T1 (zone 900); it ran out at t=929
-- with him inside the zone and attack mode walked him back in (tower-entry-stop t=932, attack/retreat/push flips
-- t=922-936). Undying the same at t=928-933 (resume left=1.3). At the pause the caller stores the time left
-- (TowerHoldPauseLeft: at least HOLD_RESUME_MIN, once per hold - floored: the floor was used; a push/attack flip every
-- second would otherwise keep adding it); on every paused check the end moves to now + that time
-- (TowerHoldPausedUntil), never later than HOLD_MAX_AGE after the stop (startTime): a frozen clock alone would keep a
-- stale hold through a long push.
DiveRules.HOLD_RESUME_MIN = 2
-- 20s: game 069, 48 holds, age at the end median 9.2s, p90 13.4s, longest 18.4s (the first cap, 30s, never bound).
DiveRules.HOLD_MAX_AGE = 20
-- At the pause: the time the hold keeps (left, floored once per hold). Returns remaining and the new floored flag.
function DiveRules.TowerHoldPauseLeft(left, floored)
	left = math.max(left or 0, 0)
	if left < DiveRules.HOLD_RESUME_MIN and not floored then
		return DiveRules.HOLD_RESUME_MIN, true
	end
	return left, floored
end
-- On every paused check: the new end.
function DiveRules.TowerHoldPausedUntil(now, remaining, startTime)
	local untilTime = now + (remaining or 0)
	if startTime ~= nil then
		untilTime = math.min(untilTime, startTime + DiveRules.HOLD_MAX_AGE)
	end
	return untilTime
end

-- Why a hold ends at this check, or nil (it goes on). In order:
--   s.died        the bot died since the stop. Game 068: Puck's hold (stopped t=809, dead t=812) was cleared only at
--                 t=848, 4s after her respawn, with left=-30.3 and why=invalid.
--   s.invalidFor  seconds the tower handle has not read valid (not null, seen and alive), or nil
--   s.fell        the handle is null or reads dead: the tower fell.
--   s.null, s.seen   the handle is null / the tower is in sight. A null handle, or a tower in sight that reads dead,
--                 ends the hold at once ("invalid"). Game 088: Dire's top T1 fell at 791.6 and Radiant's bottom T1 at
--                 1051.7 with null=0 vis=1 alive=0, the clears came 2.3s later (t=794, t=1054), and in between Puck
--                 and Underlord latched re-entries on the dead tower. A tower out of sight that reads dead ends it
--                 after HOLD_INVALID_GRACE (in the logs up to game 088, all 68 clear lines with vis=0 read alive=1).
--   s.age         seconds since the stop: past HOLD_MAX_AGE the hold ends whatever else ("cap")
--   s.expired     the 9s (paused time not counted) are over ...
--   s.outOfZone   ... and the bot is out of the zone by HOLD_EXPIRE_OUT: "expire". Game 069: 5 holds ran out with the
--                 bot still inside the zone (Alchemist t=759 dist=848 of 900, Zeus t=761 dist=696, dead at t=763; Axe
--                 t=842, Undying t=968, Alchemist t=919 1234 of 1300) and the next mode walked it back under the tower.
--   s.insideZone  the bot is inside the hold zone (+ release)
-- An unseen tower that still stands (out of vision: game 068, 5 of 7 why=invalid clears named a tower that stood for
-- minutes, the bot 1860-3480 away) ends the hold only once the bot is outside the zone ("unseen"); inside it the hold
-- goes on at the stored spot (a tower can be out of sight at night with the bot near it).
DiveRules.HOLD_INVALID_GRACE = 2
DiveRules.HOLD_EXPIRE_OUT = 100
function DiveRules.TowerHoldEnd(s)
	if s.died then
		return "death"
	end
	if s.fell and (s.null or s.seen) then
		return "invalid"
	end
	local invalidLong = s.invalidFor ~= nil and s.invalidFor > DiveRules.HOLD_INVALID_GRACE
	if invalidLong and s.fell then
		return "invalid"
	end
	if s.age ~= nil and s.age > DiveRules.HOLD_MAX_AGE then
		return "cap"
	end
	if s.expired and s.outOfZone then
		return "expire"
	end
	if invalidLong and not s.insideZone then
		return "unseen"
	end
	return nil
end

-- The walk out of the hold tower (bots/lib/systems/tower_hold_walk.lua). The hold only wins the retreat mode, and our
-- retreat mode has no Think: Valve's own retreat walks the bot, and its path can lead through the tower's reach.
-- Game 120, t=1481-1488: Sniper's hold on Dire's top T2 (why=no-target) started at dist 812, inside the reach of 868
-- with the tower on him; Valve's retreat walked him to 487 and 433, past the tower, and he died at t=1488 at 1140 on
-- the far side with no enemy hero near (tp-block why=tower). While the bot retreats with a hold on, it walks out
-- itself when it stands inside the tower's reach, or within reach + HOLD_WALK_MARGIN with the tower shooting it; once
-- started, it walks until it is past the hold's own exit (range + margin + HOLD_RELEASE, where TowerHoldRun lets go),
-- so Valve's path does not take it straight back in at the start line.
--   s.dist      the bot's distance to the tower (centres, as the hold measures it)
--   s.reach     the tower's attack range + both bounding radii (LaneTowerRules.Reach)
--   s.exit      the hold's exit distance
--   s.targeted  the tower's attack target is the bot
--   s.walking   a walk-out is already on
DiveRules.HOLD_WALK_MARGIN = 100
function DiveRules.TowerHoldWalk(s)
	if s.dist >= s.exit then
		return false
	end
	if s.walking then
		return true
	end
	return s.dist <= s.reach or (s.targeted == true and s.dist <= s.reach + DiveRules.HOLD_WALK_MARGIN)
end

-- A jump during the walk-out (#12, game 242 t=1456): Puck's walk-out began 624 from Dire's top T1. In the same think, a
-- Jaunt to her Orb (thrown at Windrunner before the stop, flying past the tower) put her 324 from it
-- (`tower-hold-walk-end closer=300`). While the walk-out is on, a jump goes only when it lands the bot farther from the
-- hold tower than it stands and nearer our fountain, so it helps the walk-out instead of undoing it. The tower test
-- alone is not enough: that Orb's aimed line passed about 90 from the tower toward the Dire base. About a second later
-- it was farther from the tower than she was, but on the enemy side, and a Jaunt then would have put her behind the
-- tower. The home test is the one Puck's tower Jaunts use (hero_puck.lua TowerOrbJaunt: the Orb closer to home).
--   herToTower, landToTower   the bot's and the landing point's distance to the hold tower
--   herToHome, landToHome     the same to our fountain
-- Returns ok, why: why = "tower" (the landing is no farther from the tower) or "home" (it is no nearer our fountain).
function DiveRules.HoldWalkJumpOk(herToTower, landToTower, herToHome, landToHome)
	if landToTower <= herToTower then
		return false, "tower"
	end
	if landToHome >= herToHome then
		return false, "home"
	end
	return true, nil
end

-- An initiating jump (the item think's Blink onto a fight target) while a tower hold runs (#305, game 330 t=1341-1342:
-- Magnus's hold on the Dire top T1 had resumed with him at 1320, outside the zone; attack mode's Blink onto Naga put him
-- at 474, inside the tower's 700, and he left at 0.33 HP). It goes only when it lands outside the hold's zone (the
-- tower's range + the hold margin) or no nearer the tower than the bot stands.
--   herToTower, landToTower   the bot's and the landing point's distance to the hold tower; zone: the hold's zone
-- Returns ok, why: why = "zone" (the landing is inside the zone and nearer the tower).
function DiveRules.HoldInitiateOk(herToTower, landToTower, zone)
	if landToTower < zone and landToTower < herToTower then
		return false, "zone"
	end
	return true, nil
end

-- How the bot got nearer the hold tower between two walk-out thinks (#419 item 4, a diagnostic). Games 306-318: 25 of
-- 255 `tower-hold-walk-end` lines had closer= over 100, and the lines beside them point to different movers (not
-- proven): an Onslaught on Invoker and the Glyph walk-out's order (game 316 t=2722), a Blast Off already in flight
-- (Techies, game 309 t=1083), a disable (Necrophos, game 307 t=2500: `last-will-none why=disabled`). The end line adds
-- the distance of each kind, so the next games say which one to fix. The caller counts only the part of a gain that
-- sets a new closest distance, so the four counts add up to closer= (startDist - minDist).
--   s.gain      the previous think's distance to the tower minus this think's (over 0: nearer); with s.secs it gives
--               the approach speed
--   s.secs      seconds between the two thinks (the item think runs about 30 times a second: 10 per think at 300)
--   s.speed     the bot's move speed (GetCurrentMovementSpeed)
--   s.ordered   the walk-out's move went out on the previous think (TowerHoldWalk CanMove passed)
--   s.glyph     the Glyphed-tower walk-out was on during the previous think (its order comes after ours in the item think)
-- Returns nil (not nearer) or the kind, in order:
--   "shove"    nearer faster than the bot walks: a knock-back, a pull, a jump or a flight
--   "refused"  no move order went out (stunned, rooted, a cast point or a channel)
--   "glyph"    the Glyph walk-out's order replaced ours
--   "walk"     it walked nearer with our order out: the path to the goal, or another order after ours
-- The limits are choices, not game data: HOLD_WALK_SHOVE_FACTOR times the move speed plus HOLD_WALK_SHOVE_SLACK is no
-- walk.
DiveRules.HOLD_WALK_SHOVE_FACTOR = 1.5
DiveRules.HOLD_WALK_SHOVE_SLACK = 50
function DiveRules.HoldWalkCloser(s)
	local gain = s.gain or 0
	if gain <= 0 then
		return nil
	end
	local secs = math.max(s.secs or 0, 1 / 30)
	if gain / secs > (s.speed or 0) * DiveRules.HOLD_WALK_SHOVE_FACTOR + DiveRules.HOLD_WALK_SHOVE_SLACK then
		return "shove"
	end
	if not s.ordered then
		return "refused"
	end
	if s.glyph then
		return "glyph"
	end
	return "walk"
end

-- The chase into the enemy high ground while their T3 stands (game 069, 22:48-23:11: Alchemist and Axe chased
-- Undying past Dire's mid T2 up to the T3 at 91-100% HP while the rest of the team went to Roshan; 4 Dire heroes were
-- alive and near, both died under the T3 at t=1388-1391; no stop fired, the approach rule checks only HP). Before the
-- T3's range, a bot going on someone stops when the enemies who can respond outnumber our heroes on the chase, unless
-- an advantage window is open (2+ enemy heroes dead) or the target dies to our damage in the window first. Game 069,
-- 33:30-33:42 must still go: after Dark Willow and Io died, Alchemist, Axe and Puck chased past the bottom T3 into
-- the 3 Dire heroes left and killed Undying (19%) and Nyx (26%).
--   s.highGround   the tower is an enemy T3 that stands (invulnerable counts: the T2 of its lane still stands)
--   s.pushing      in a push mode (no decision)
--   s.approaching  outside the T3's range, within range + APPROACH_MARGIN, going on someone toward it
--   s.responders   enemy heroes alive and not seen far away in the last 5s (unknown ones count)
--   s.chasers      our heroes on the chase: the bot and the allied heroes near it
--   s.enemiesDead  enemy heroes dead now
--   s.teamDamage, s.targetHealth   as in TowerChaseDecision (0 targetHealth: no hero target)
-- Returns "leave", "outnumbered", or nil.
DiveRules.ADVANTAGE_DEAD = 2
function DiveRules.HighGroundChaseDecision(s)
	if not s.highGround or s.pushing or not s.approaching then
		return nil
	end
	if (s.responders or 0) <= (s.chasers or 1) then
		return nil
	end
	if (s.enemiesDead or 0) >= DiveRules.ADVANTAGE_DEAD then
		return nil
	end
	if (s.targetHealth or 0) > 0 and (s.teamDamage or 0) >= s.targetHealth then
		return nil
	end
	return "leave", "outnumbered"
end

-- The walk home from behind an enemy tower. Game 072, 19:48-19:56: after Radiant's dive past Dire's mid T2 and the
-- kill, Puck walked home down the lane through the T2's range (chase-stop why=no-target inside=8.2 inMode=9), lost
-- HP from 0.70 to 0.43 and died at t=1205. A bot farther from home than a standing enemy tower, whose straight way
-- home crosses that tower's range + DETOUR_RING_MARGIN, and that is heading home, takes a path round the tower
-- (mode_outpost_generic.lua drives it; bots/lib/systems/home_detour.lua).
DiveRules.DETOUR_RING_MARGIN = 150
DiveRules.DETOUR_BEHIND_MARGIN = 200
DiveRules.DETOUR_PAST_MARGIN = 300
DiveRules.DETOUR_MAX_SECONDS = 15

-- Does the segment A-B pass within r of C?
function DiveRules.SegmentNearPoint(ax, ay, bx, by, cx, cy, r)
	local sx, sy = bx - ax, by - ay
	local len2 = sx * sx + sy * sy
	local k = len2 > 0 and math.max(0, math.min(1, ((cx - ax) * sx + (cy - ay) * sy) / len2)) or 0
	local dx, dy = ax + sx * k - cx, ay + sy * k - cy
	return dx * dx + dy * dy < r * r
end

-- s.botHome / s.towerHome: the bot's and the tower's distance to home (our fountain); s.crosses: the straight line
-- bot -> home passes within the tower's range + DETOUR_RING_MARGIN. Behind = farther from home than the tower by
-- DETOUR_BEHIND_MARGIN, with the way home through its range.
function DiveRules.BehindTower(s)
	return s.crosses == true and s.botHome > s.towerHome + DiveRules.DETOUR_BEHIND_MARGIN
end

-- Start a detour: behind a standing enemy tower, heading home (retreat mode, or moving toward home), not going on
-- someone (a chase toward our side is not a walk home), no fight on (no enemy hero hit it in the last 1s), and no
-- detour ended in the last few seconds (s.cooldown).
function DiveRules.HomeDetourStart(s)
	return DiveRules.BehindTower(s) and s.headingHome == true and not s.chasing and not s.fight and not s.cooldown
end

-- Why a running detour ends, or nil: "dead", "fight" (an enemy hero hit the bot: the fight modes take it), "past"
-- (nearer home than the tower by DETOUR_PAST_MARGIN, or the straight way home no longer crosses the range),
-- "done" (the last waypoint reached), "timeout" (DETOUR_MAX_SECONDS).
function DiveRules.HomeDetourStop(s)
	if s.dead then
		return "dead"
	end
	if s.fight then
		return "fight"
	end
	if s.botHome < s.towerHome - DiveRules.DETOUR_PAST_MARGIN or not s.crosses then
		return "past"
	end
	if s.done then
		return "done"
	end
	if (s.age or 0) > DiveRules.DETOUR_MAX_SECONDS then
		return "timeout"
	end
	return nil
end

-- What GeneratePath handed its callback, read in either order: the path's length, its waypoints as {x=, y=, z=} and
-- the two Lua types for the log. Valve's docs say (distance, waypoints). In 165 games with this walk (074 to 253) no
-- tower-detour line came out, though Puck met every start condition in games 227 (0:38) and 235 (8:27): reading the
-- answer raised an error nobody saw. What can't be read is an empty list (used=no skip=no-path).
function DiveRules.PathResult(first, second)
	local distance, points = first, second
	if type(first) ~= "number" and type(second) == "number" then
		distance, points = second, first
	end
	local list = {}
	if type(points) == "table" then
		for _, point in ipairs(points) do
			local ok, x, y, z = pcall(function()
				return point.x, point.y, point.z
			end)
			if not ok or type(x) ~= "number" or type(y) ~= "number" then
				list = {}
				break
			end
			list[#list + 1] = { x = x, y = y, z = type(z) == "number" and z or 0 }
		end
	end
	return type(distance) == "number" and distance or 0, list, type(first) .. "," .. type(second)
end

-- Does a path (a list of {x=, y=} points from the bot's spot sx, sy) keep out of the ring round tx, ty? A path that
-- cuts through it means the avoidance zones were not used: walk it not.
function DiveRules.PathAvoids(sx, sy, points, tx, ty, ring)
	local ax, ay = sx, sy
	for _, p in ipairs(points or {}) do
		if DiveRules.SegmentNearPoint(ax, ay, p.x, p.y, tx, ty, ring) then
			return false
		end
		ax, ay = p.x, p.y
	end
	return true
end

return DiveRules
