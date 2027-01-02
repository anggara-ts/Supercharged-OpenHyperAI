-- Pure rules for laning next to an enemy tower and for the creep / tower aggro tricks (#71). No API calls: the modes
-- pass plain numbers and booleans, so tests/ can check them.
local LaneTowerRules = {}

-- Tower attack range. Game data: scripts/npc/npc_units.txt in pak01_dir.vpk (7.42), every lane tower
-- (npc_dota_goodguys_tower1_top ... tower4) has "AttackRange" "700" and "BoundsHullName" "DOTA_HULL_SIZE_TOWER"; the
-- hull size itself is not in the file. Attack range counts edge to edge, so the centre-to-centre reach is 700 + the
-- tower's radius + the target's radius, both read with GetBoundingRadius() at runtime (as push.lua does: game 040
-- printed `[SHy-PUSH] wait-outside-tower range=868` for a hero, so 168 for both radii together).
LaneTowerRules.TOWER_RANGE = 700
-- Inside an enemy tower's range "plus a margin": a step out goes this much past the edge first.
LaneTowerRules.EXIT_MARGIN = 100
-- The exit spot lies this far beyond reach + margin, so the next think starts outside the zone.
LaneTowerRules.EXIT_STEP = 150
-- Staying inside is allowed only while the tower shoots a creep and the bot has at least this much HP...
LaneTowerRules.STAY_HP = 0.7
-- ... and no enemy hero is closer than his own attack range + this (he could hit the bot after a short step).
LaneTowerRules.ENEMY_REACH_PAD = 200
-- Hit inside an enemy tower's range under this HP: retreat beats Valve's evasive mode (game 071, Largo at 58%).
LaneTowerRules.ESCAPE_HP = 0.6
-- Aggro pull: an enemy hero within this distance of the bot is the preferred bait.
LaneTowerRules.BAIT_NEAR = 1000

-- Centre-to-centre distance at which a tower with this attack range reaches a unit (missing values: 700, no radius).
function LaneTowerRules.Reach(range, towerRadius, unitRadius)
	local base = (type(range) == "number" and range > 0) and range or LaneTowerRules.TOWER_RANGE
	return base + (towerRadius or 0) + (unitRadius or 0)
end

-- Is the bot inside the tower's reach plus the exit margin?
function LaneTowerRules.InZone(dist, reach)
	return dist <= reach + LaneTowerRules.EXIT_MARGIN
end

-- A laning bot inside an enemy tower's range (plus the margin) with an enemy hero near: why it steps out, or nil when
-- it may stay. It stays only while the tower shoots a creep, its HP is STAY_HP or more and no enemy hero is within
-- that hero's own attack range + ENEMY_REACH_PAD of it.
--   towerOnMe     the tower's attack target is the bot
--   towerOnCreep  the tower's attack target is a creep
--   hp            the bot's HP ratio
--   reachGap      smallest (distance - enemy hero's attack range) over the enemy heroes near; nil: none near
-- Returns "tower-on-me", "tower-free" (the tower shoots nothing or a hero), "hp", "hero-reach" or nil.
function LaneTowerRules.ExitReason(towerOnMe, towerOnCreep, hp, reachGap)
	if reachGap == nil then
		return nil
	end
	if towerOnMe then
		return "tower-on-me"
	end
	if not towerOnCreep then
		return "tower-free"
	end
	if hp < LaneTowerRules.STAY_HP then
		return "hp"
	end
	if reachGap <= LaneTowerRules.ENEMY_REACH_PAD then
		return "hero-reach"
	end
	return nil
end

-- Live game 187 (maintainer, 2:15: "the issue is not the engage stickiness, but he's standing under tower attack range.
-- lucky there are still creeps around them. attacking hero would aggro tower to him. it's better to attack the tower, or
-- walk back outside tower range for safety, not standing still inside"). Mid Sniper stood idle inside the Dire mid T1's
-- range (t=132 `in-enemy-tower towerOnMe=false target=- hp=0.83 holders=1`): ExitReason lets a bot stay there while the
-- tower shoots a creep at 70%+ HP, and returns nil (stay) with no enemy hero near at all. Now nobody stands idle inside:
--   exit   ExitReason's own reasons first, and the tower on the bot always
--   nil    a last hit or deny under way (busy) goes on: laning takes it
--   hit    the tower shoots a creep, HOLDERS or more of our lane creeps stand in its reach and it is not about to switch
--          (its creep dies to its next shot): the bot hits the tower. An attack on a tower does not draw its aggro; an
--          attack on a hero inside its range does (Dota's tower aggro rule).
--   exit   otherwise (why=holders: fewer than HOLDERS creeps hold it; why=idle: the tower is free or about to switch)
-- Returns act, why. HOLDERS is not a game value: one creep dies to two tower shots and the tower then turns.
LaneTowerRules.HOLDERS = 2
function LaneTowerRules.IdleAct(exitWhy, towerOnMe, busy, towerOnCreep, holders, switching)
	if towerOnMe then
		return "exit", "tower-on-me"
	end
	if exitWhy ~= nil then
		return "exit", exitWhy
	end
	if busy then
		return nil, "busy"
	end
	if towerOnCreep and (holders or 0) >= LaneTowerRules.HOLDERS and not switching then
		return "hit", "holders"
	end
	if (holders or 0) < LaneTowerRules.HOLDERS then
		return "exit", "holders"
	end
	return "exit", "idle"
end

-- Live game 187: the kill exception to "no hero attack inside an enemy tower's reach" (maintainer, through the lead: the
-- attack goes out when the target dies to our next 2 hits and we survive 2 tower shots plus his hits). The lane duel's
-- creep-aggro rule (#330) uses the same 2 hits. targetHp: his HP; ourHit: our attack's damage to him after armor;
-- botHp: our HP; towerHit / targetHit: one tower shot / one of his attacks on us after armor. Not covered: a ready nuke
-- plus one hit (spell damage is not read here).
LaneTowerRules.KILL_HITS = 2
LaneTowerRules.KILL_TOWER_SHOTS = 2
function LaneTowerRules.TowerKillOk(targetHp, ourHit, botHp, towerHit, targetHit)
	if (ourHit or 0) <= 0 or targetHp > ourHit * LaneTowerRules.KILL_HITS then
		return false
	end
	return botHp > (towerHit or 0) * LaneTowerRules.KILL_TOWER_SHOTS + (targetHit or 0) * LaneTowerRules.KILL_HITS
end

-- Retreat over Valve's evasive mode by an enemy tower (game 071 5:47-5:55: Largo at 58% HP, inside Dire's T1 range, hit
-- by Phantom Assassin; evasive at 0.60 held him there until he died). Returns "start", "hold" or nil.
--   evasive   the active mode is evasive maneuvers
--   holding   the tower escape already won the last think (retreat is the active mode)
--   inZone    inside an enemy tower's reach + EXIT_MARGIN
--   hp        HP ratio
--   hit       the tower shoots the bot, or a hero damaged it in the last 1.5s
-- The hold ends once the bot is out of the zone or at ESCAPE_HP or more, so a support at 58% does not walk home.
function LaneTowerRules.TowerEscape(evasive, holding, inZone, hp, hit)
	if not inZone or hp >= LaneTowerRules.ESCAPE_HP then
		return nil
	end
	if evasive and hit then
		return "start"
	end
	if holding then
		return "hold"
	end
	return nil
end

-- [SHy-AGGRO] tower-deflect result: what became of one attempt, checked ~0.8s after it.
--   died       the bot died since the attempt (its death count went up) or is dead now
--   left-range the bot is out of the tower's reach, or the tower is gone
--   switched   the tower shoots something else
--   still-on-me
function LaneTowerRules.DeflectResult(died, towerValid, dist, reach, towerOnMe)
	if died then
		return "died"
	end
	if not towerValid or dist > reach then
		return "left-range"
	end
	if towerOnMe then
		return "still-on-me"
	end
	return "switched"
end

-- Allied creep kind for the tower deflect: a siege creep is never the click target (DeflectClickable).
-- Same name rules as LastHitRules.CreepKind; kept here so ability_item_usage_generic needs no new require.
function LaneTowerRules.DeflectCreepKind(unitName)
	unitName = unitName or ""
	if string.find(unitName, "siege", 1, true) then
		return "siege"
	end
	if string.find(unitName, "flagbearer", 1, true) then
		return "flag"
	end
	if string.find(unitName, "ranged", 1, true) then
		return "ranged"
	end
	return "melee"
end

-- [SHy-AGGRO] tower-deflect result= ... newTarget=: what the tower shoots ~0.8s after the deflect order.
--   unitName  the target's unit name (nil: the tower has no target, or it could not be read)
--   isHero    the target is a hero (an illusion counts too)
-- Returns "none", "hero", "siege", "flag", "ranged", "melee" or "other" (a neutral, a summon, a ward, anything else).
-- Lane creep names: npc_dota_creep_<team>_melee|ranged|flagbearer[_upgraded], npc_dota_<team>_siege[_upgraded]
-- (as seen in the game logs).
function LaneTowerRules.DeflectTargetKind(unitName, isHero)
	if unitName == nil then
		return "none"
	end
	if isHero then
		return "hero"
	end
	if string.find(unitName, "siege", 1, true) then
		return "siege"
	end
	if
		string.find(unitName, "npc_dota_creep_goodguys", 1, true) == nil
		and string.find(unitName, "npc_dota_creep_badguys", 1, true) == nil
	then
		return "other"
	end
	return LaneTowerRules.DeflectCreepKind(unitName)
end

-- A creep the deflect may click (#12, maintainer 2026-12-05, after #360): "if there is only siege creep and a hero
-- deflect to siege, the tower still prioritize heroes over siege. unless if there is ally lane creep. so it's better to
-- back off than tanking the tower". Games 114-115 (#360, siege first) agree: siege 7 switched / 11 still-on-me, against
-- melee 17 / 26, ranged 16 / 12, flagbearer 11 / 8. The tower's exact re-targeting rule after the aggro drop is
-- unverified (the result line's newTarget= measures it); a siege creep stands back near its long attack range, so the
-- tower is likely to take the hero again. Melee, ranged and flagbearer creeps may be clicked; a siege creep never.
function LaneTowerRules.DeflectClickable(kind)
	return kind ~= nil and kind ~= "siege"
end

-- Why no deflect order although the gate is open, or nil to click a creep:
--   clickable  allied lane creeps in the tower's reach that DeflectClickable allows
--   siege      allied siege creeps in the tower's reach
-- Returns nil, "siege-only" (only siege creeps tank there) or "no-creep". Either reason backs the bot off.
function LaneTowerRules.DeflectSkipWhy(clickable, siege)
	if (clickable or 0) > 0 then
		return nil
	end
	if (siege or 0) > 0 then
		return "siege-only"
	end
	return "no-creep"
end

-- Lower HP first, then nearer. A siege creep never wins (DeflectClickable); bestKind nil: take the first other one.
function LaneTowerRules.BetterDeflectCreep(kind, hp, dist, bestKind, bestHp, bestDist)
	if not LaneTowerRules.DeflectClickable(kind) then
		return false
	end
	if bestKind == nil then
		return true
	end
	hp = hp or 1
	bestHp = bestHp or 1
	if hp ~= bestHp then
		return hp < bestHp
	end
	return (dist or math.huge) < (bestDist or math.huge)
end

-- Centre-to-centre stand-off after a successful deflect: past reach + EXIT_MARGIN + EXIT_STEP toward fountain.
function LaneTowerRules.DeflectExitDistance(reach)
	return (reach or LaneTowerRules.TOWER_RANGE) + LaneTowerRules.EXIT_MARGIN + LaneTowerRules.EXIT_STEP
end

-- Walk out after a switch only when this many allied lane creeps (or fewer) remain inside the tower's
-- reach. Two or more still tanking: keep hitting; the wave is the deflect. (Maintainer, 2026-12-04.)
LaneTowerRules.DEFLECT_WALK_MAX_CREEPS = 1
-- Seconds to wait for the wave to thin before walking out anyway (do not camp under the tower forever).
LaneTowerRules.DEFLECT_WALK_CREEP_WAIT = 6

-- True when creepCount is 0 or 1 (ready to walk), or nil/bad counts as 0.
function LaneTowerRules.DeflectWalkReady(creepCount)
	return (creepCount or 0) <= LaneTowerRules.DEFLECT_WALK_MAX_CREEPS
end

-- Keep walking out until past the exit distance (reach + EXIT_MARGIN + EXIT_STEP, DeflectExitDistance: the exit= of
-- the walk line), or while dist has dipped GLYPH_DIP under the hold's farthest point (#12 game 109: sniper after
-- result=switched walked 290→205 into the tower; same class as glyph-leave dip).
-- Live game 2026-12-19 (Puck under the Dire top T2, t=1742-1752): the walk used to end at reach + EXIT_MARGIN (968)
-- although it aimed past the exit (1118). Every walk ended at dist 968-976 a second after it started, the push mode
-- walked Puck back into the reach round the trees, the tower hit him again and the next walk started (at 852): eight
-- walks in ten seconds, HP 0.64 -> 0.42 ([SHy-STUCK] moved=5 path=594).
function LaneTowerRules.DeflectWalkHold(dist, reach, now, untilTime, maxDist)
	if type(now) ~= "number" or type(untilTime) ~= "number" or now > untilTime then
		return false
	end
	if type(dist) ~= "number" or type(reach) ~= "number" then
		return false
	end
	if dist <= LaneTowerRules.DeflectExitDistance(reach) then
		return true
	end
	return LaneTowerRules.GlyphHoldDipped(maxDist, dist)
end

-- Tower deflect (#12, maintainer 2026-12-05): "tower deflect also works by issuing attack command to any ally creep
-- within that tower range, even if the creep is outside hero attack range". The attack ORDER moves the tower's target,
-- so any HP and any mode may deflect; the bot need not reach or hit the creep.
-- Seconds between two deflect orders.
LaneTowerRules.DEFLECT_REPEAT = 2
-- Seconds without a deflect after one that left the tower on the bot (game 034, 26:47-26:59: Phoenix got a deflect
-- order every 2s after it failed, each one cancelling the push mode's step out; 85% to 9% HP under the tower).
LaneTowerRules.DEFLECT_FAIL_WAIT = 6
-- Seconds after the order before the bot stops walking to an out-of-range deflect creep (it must not walk deeper
-- under the tower to reach it; the order already moved the aggro).
LaneTowerRules.DEFLECT_STOP_AFTER = 0.15
-- Enemy heroes this close to the bot that were not there at the deflect: backup, walk out whatever the creep count.
LaneTowerRules.DEFLECT_BACKUP_RADIUS = 1200

-- Why no deflect order now although the tower shoots the bot, or nil to look for a creep. The Glyph skip is checked
-- before this (it has its own line).
--   now, lastAt, failedAt  game seconds (nil: never)
--   towerExit             the laning mode's tower-exit walk is running
-- Returns "repeat", "failed", "tower-exit" or nil. A running walk-out (post-switch or back-off) no longer blocks a
-- deflect (game 122 t=2016-2018, Techies: the no-creep walk-out ran for 3 s with 2-4 of our creeps in the tower's
-- reach and no deflect went out): the walk-out orders the deflect itself and walks on (Usage.DeflectDuringWalk).
function LaneTowerRules.DeflectGate(now, lastAt, failedAt, towerExit)
	if now < (lastAt or -99) + LaneTowerRules.DEFLECT_REPEAT then
		return "repeat"
	end
	if towerExit then
		return "tower-exit"
	end
	if now < (failedAt or -99) + LaneTowerRules.DEFLECT_FAIL_WAIT then
		return "failed"
	end
	return nil
end

-- A deflect candidate: an allied lane creep inside the tower's reach (no limit from the bot's own attack range).
function LaneTowerRules.DeflectCandidate(towerToCreep, towerReach)
	return type(towerToCreep) == "number" and type(towerReach) == "number" and towerToCreep <= towerReach
end

-- The deflect creep is within the bot's attack range (+50): the attack order needs no walk. Logged as inRange=1|0.
function LaneTowerRules.DeflectInRange(creepDist, attackRange)
	return type(creepDist) == "number" and creepDist <= (attackRange or 0) + 50
end

-- Stop the walk to the deflect creep: the order is DEFLECT_STOP_AFTER old and the creep is still out of attack range
-- (DeflectInRange false). Game 111: GetAttackTarget never read that creep during the walk (107 tower-deflect-stop
-- lines, all stopped=0 target=none|other), so the stop does not require targetsCreep — the pending _deaggroCreep
-- stamp plus the timer is enough; ClearActions keeps the hero from walking deeper under the tower.
function LaneTowerRules.DeflectStopChase(elapsed, creepDist, attackRange)
	if type(elapsed) ~= "number" or elapsed < LaneTowerRules.DEFLECT_STOP_AFTER then
		return false
	end
	return type(creepDist) == "number" and not LaneTowerRules.DeflectInRange(creepDist, attackRange)
end

-- Would the gate before 2026-12-05 (no deflect under 60% HP or in retreat mode) have blocked this deflect? Logged as
-- oldGate=blocked|open, so a game shows the deflects the decision added.
function LaneTowerRules.DeflectOldGate(hp, retreating)
	if retreating or (hp or 1) < 0.6 then
		return "blocked"
	end
	return "open"
end

-- Enemy heroes near the bot now that were not near at the deflect switch. seenAtStart: set of player IDs (true);
-- nowIds: list of player IDs near now. Returns the count of new heroes.
function LaneTowerRules.DeflectBackupCount(seenAtStart, nowIds)
	local count = 0
	for _, id in ipairs(nowIds or {}) do
		if not (seenAtStart or {})[id] then
			count = count + 1
		end
	end
	return count
end

-- After a switch: why the walk-out starts now, or nil to keep waiting. backup (new enemy heroes) wins over the creep
-- count; then 0-1 creeps left in tower range; then the creep wait timing out.
-- Returns "backup", "creeps", "creeps-timeout" or nil.
function LaneTowerRules.DeflectWalkWhy(creepCount, waited, backupCount)
	if (backupCount or 0) > 0 then
		return "backup"
	end
	if LaneTowerRules.DeflectWalkReady(creepCount) then
		return "creeps"
	end
	if (waited or 0) >= LaneTowerRules.DEFLECT_WALK_CREEP_WAIT then
		return "creeps-timeout"
	end
	return nil
end

-- A deflect walk-out returns before the items, Last Stand and the hero's spells. In retreat mode or under this HP it
-- ends instead (retreat mode walks the bot out on its own), so Force Staff, Blink, BKB, salve and escape spells can
-- run; same rule and threshold as #297's Glyph walk-out (GlyphLeaveEscape, 0.4).
LaneTowerRules.DEFLECT_WALK_ESCAPE_HP = 0.4

-- Why the deflect walk-out yields to the escape items and spells, or nil to keep walking: "retreat", "channel" or
-- "low-hp". channeling: a move order would end the channel (a TP out, a channelled spell), so the walk never starts
-- or goes on during one.
function LaneTowerRules.DeflectWalkYield(retreating, hp, channeling)
	if retreating == true then
		return "retreat"
	end
	if channeling == true then
		return "channel"
	end
	if type(hp) == "number" and hp < LaneTowerRules.DEFLECT_WALK_ESCAPE_HP then
		return "low-hp"
	end
	return nil
end

-- How the deflect walk-out moves after `stalls` stalled seconds (GlyphHoldStalled) and `dips` walks back in: the same
-- ladder as the Glyph walk-out (GlyphHoldMove: path, away, direct), and a direct move after two dips as before.
-- Game 120 t=1477-1480, Sniper: a no-creep walk stood at dist 805 of reach 868 for 3 s (HP 0.79 -> 0.56) with the
-- pathed move ordered every think, because nothing counted a walk that gained nothing.
-- towerOnMe: the tower shoots the bot now. Then no walk back toward it is allowed (game 122 t=2016-2017, Techies:
-- dist 621 -> 595 -> 570 -> 413 under fire, two why=dip lines; probably his own Blast Off leap cast at t=2015, which
-- no move order can stop: cast point 1 s, leap 0.75 s, 20% HP cost, datafeed hero_id=105; unverified): the walk skips the bent pathed spot and goes straight
-- away ("away"), and after one dip it moves straight away with no path ("direct").
function LaneTowerRules.DeflectWalkMove(stalls, dips, towerOnMe)
	local move = LaneTowerRules.GlyphHoldMove(stalls)
	if towerOnMe == true then
		if (dips or 0) >= 1 then
			return "direct"
		end
		if move == "path" then
			return "away"
		end
	end
	if move == "path" and (dips or 0) >= 2 then
		return "direct"
	end
	return move
end

-- A back-off re-armed on the same tower within this many seconds keeps the last walk's stall count (game 120: the
-- 3 s walk timed out at t=1480 while Sniper still stood inside the reach, and the next one started from a pathed move).
LaneTowerRules.DEFLECT_STALL_CARRY = 5
function LaneTowerRules.DeflectStallSeed(lastStalls, lastAt, now)
	if type(lastStalls) ~= "number" or type(lastAt) ~= "number" or type(now) ~= "number" then
		return 0
	end
	if now - lastAt > LaneTowerRules.DEFLECT_STALL_CARRY then
		return 0
	end
	return lastStalls
end

-- A walk-out is moving the bot now: started (not the post-switch creep wait) and within its time. Read by the item
-- think (Usage.DeflectWalkRunning) and by OhaCastGuard (global_overrides.lua), which holds every Lua mode Think
-- meanwhile (game 206 t=1503-1515: Sniper's walk-out under the Radiant top T2 ran in push_tower_top, then attack, and
-- the mode's own steps were ordered on the same frames). walk: bot._deaggroWalk, or nil.
function LaneTowerRules.DeflectWalkActive(walk, now)
	if type(walk) ~= "table" or walk.waiting or type(now) ~= "number" then
		return false
	end
	return type(walk.untilAt) == "number" and now <= walk.untilAt
end

-- OhaCastGuard's question for one mode Think: hold it (the walk-out is running), and is this the first held Think of
-- this walk (one [SHy-AGGRO] tower-deflect-walk-yield line per walk)? Returns hold, firstYield.
function LaneTowerRules.DeflectWalkModeHold(walk, now)
	if not LaneTowerRules.DeflectWalkActive(walk, now) then
		return false, false
	end
	local first = walk.yielded ~= true
	walk.yielded = true
	return true, first
end

-- A walk-out that stood still this many seconds ends (tower-deflect-walk-end why=stalled) instead of re-pathing again:
-- game 206 t=1503-1515, Sniper logged 11 stalled re-paths in a row (1.00 -> 0.47 HP) until the retreat mode took
-- over. The third stalled second ends it, so a walk prints at most two re-path lines.
LaneTowerRules.DEFLECT_WALK_MAX_STALLS = 3
function LaneTowerRules.DeflectWalkGiveUp(stalls)
	return type(stalls) == "number" and stalls >= LaneTowerRules.DEFLECT_WALK_MAX_STALLS
end

-- After a stalled end, no back-off walk-out on the same tower for this many seconds: the mode acts meanwhile (else
-- the back-off re-arms on the next think and the walk holds the bot under the tower again).
LaneTowerRules.DEFLECT_STALL_REST = 3
function LaneTowerRules.DeflectStallResting(endedAt, now)
	if type(endedAt) ~= "number" or type(now) ~= "number" then
		return false
	end
	return now - endedAt < LaneTowerRules.DEFLECT_STALL_REST
end

-- The deflect walk-out's goal on the tower's lane (maintainer, game 206: "should be away from enemy fountain-t2 line
-- (along the lane path)"; the Glyph leave's lane point, GlyphLeave.LanePoint). Game 206 t=1503-1515: Sniper's goal
-- away from the Radiant top T2, bent toward his fountain ("bent", goalDist=1117) and the straight-away spot (not
-- passable) both pointed into the trees beside the lane, and a direct move stood against them for 12 s.
-- (ax, ay): tower -> bot. (lx, ly): tower -> the lane point toward our base (nil when the tower has none), pushed out
-- to `radius` when it is nearer. The lane point is the goal unless the bot stands beyond the tower (a . l < 0: the
-- path back along the lane would pass the tower). Unlike GlyphHomeGoal, a bot off to the side takes the lane too: the
-- move to it is pathed (Action_MoveToLocation), so it follows the walkable lane, not a chord into the trees.
-- Returns the goal's offset from the tower (x, y) and "lane", or nil when the ring goals apply.
function LaneTowerRules.DeflectLaneGoal(ax, ay, lx, ly, radius)
	if lx == nil or ly == nil then
		return nil
	end
	local length = math.sqrt(lx * lx + ly * ly)
	if length < 1e-6 then
		return nil
	end
	if type(radius) == "number" and length < radius then
		lx, ly = lx * radius / length, ly * radius / length
	end
	if (ax or 0) * lx + (ay or 0) * ly < 0 then
		return nil
	end
	return lx, ly, "lane"
end

-- No deflect and no walk-out while the bot is about to kill its hero target (live game 2026-12-19, 41:15-41:25,
-- Bloodseeker under the Dire top T2: Warlock at 0.34 then 0.11 HP, `going-on-skip ... toKill=0.8 toDie=8.9` and
-- `duel-take why=wins ... toKill=0.6 toDie=8.4`, while a no-creep walk-out started under him five times, its mode hold
-- made his attack mode wait, and Warlock lived). toKill / toDie: seconds, as lane_going_on_rules.SecondsToKill gives
-- them (toDie counts the tower's hits too). A sure kill: toKill at most DEFLECT_KILL_SECS and toDie at least
-- DEFLECT_KILL_EDGE times toKill.
LaneTowerRules.DEFLECT_KILL_SECS = 1.5
LaneTowerRules.DEFLECT_KILL_EDGE = 3
function LaneTowerRules.DeflectSureKill(toKill, toDie)
	if type(toKill) ~= "number" or type(toDie) ~= "number" or toKill < 0 then
		return false
	end
	return toKill <= LaneTowerRules.DEFLECT_KILL_SECS and toDie >= toKill * LaneTowerRules.DEFLECT_KILL_EDGE
end

-- The deflect walk-out's goals lie this far from the tower: one EXIT_STEP past the exit distance, so the walk ends
-- (DeflectWalkHold) before the bot reaches its goal and stops there short of the exit.
function LaneTowerRules.DeflectGoalRadius(reach)
	return LaneTowerRules.DeflectExitDistance(reach) + LaneTowerRules.EXIT_STEP
end

-- The deflect walk-out's first goal: straight away from the enemy fountain through the tower, on the line from that
-- fountain through the tower, extended past it to `radius` (maintainer, live game 2026-12-19: "a place near top dire t2
-- that often trap bots because of tree placement. they need to choose path north of it. line up dire fountain with
-- t2"; and 2026-12-12, the Glyph note: "away from the tower may lead sideways, away from the enemy fountain follows the
-- lane"). Puck at -1043,5679 under the Dire top T2 (-129,6016): the lane point (-1328,5612) lay south-west, into the
-- trees, and the push mode's step-out north; this goal is about -1395,5952, north on the lane.
-- (ax, ay): tower -> bot. (fx, fy): tower -> the enemy fountain. nil (the lane goal, then the ring goals apply) when
-- the bot stands beyond the tower (on the enemy fountain's side: a . g < 0), or when the straight line from the bot to
-- the goal comes more than GLYPH_DIP closer to the tower than the bot stands now (a bot off to the side: that walk
-- would pass the tower). Returns the goal's offset from the tower (x, y) and "fountain-line".
function LaneTowerRules.DeflectFountainLineGoal(ax, ay, fx, fy, radius)
	if type(fx) ~= "number" or type(fy) ~= "number" or type(radius) ~= "number" or radius <= 0 then
		return nil
	end
	local length = math.sqrt(fx * fx + fy * fy)
	if length < 1e-6 then
		return nil
	end
	local gx, gy = -fx / length * radius, -fy / length * radius
	ax, ay = ax or 0, ay or 0
	if ax * gx + ay * gy < 0 then
		return nil
	end
	-- The nearest point to the tower on the segment bot -> goal.
	local sx, sy = gx - ax, gy - ay
	local segment = sx * sx + sy * sy
	if segment > 1e-6 then
		local along = -(ax * sx + ay * sy) / segment
		if along > 0 and along < 1 then
			local cx, cy = ax + sx * along, ay + sy * along
			if math.sqrt(ax * ax + ay * ay) - math.sqrt(cx * cx + cy * cy) > LaneTowerRules.GLYPH_DIP then
				return nil
			end
		end
	end
	return gx, gy, "fountain-line"
end

-- Seconds until health reaches 0 at this damage per second. nil when health or the damage is unknown.
-- math.huge when the damage does not reduce health: the unit does not die from it.
function LaneTowerRules.SecondsUntilDead(health, damagePerSecond)
	if type(health) ~= "number" then
		return nil
	end
	if health <= 0 then
		return 0
	end
	if type(damagePerSecond) ~= "number" then
		return nil
	end
	if damagePerSecond <= 0 then
		return math.huge
	end
	return health / damagePerSecond
end

-- The target dies strictly before the bot. Unknown times are not "dies first" (leave instead).
function LaneTowerRules.DiesFirst(targetSeconds, botSeconds)
	if type(targetSeconds) ~= "number" or type(botSeconds) ~= "number" then
		return false
	end
	return targetSeconds < botSeconds
end

-- Damage per second of a stream of attacks: one hit every GetSecondsPerAttack seconds. GetAttackSpeed is a multiplier,
-- not hits per second (docs/BOT_API_RUNTIME.md, Attack timing; #12 game 093: damage times GetAttackSpeed read a tower
-- that kills the bot first as a finish). minInterval floors the interval so a bad read cannot make a huge number.
-- nil when the damage or the interval is unknown or not positive.
LaneTowerRules.TOWER_ATTACK_INTERVAL_MIN = 0.5
LaneTowerRules.HERO_ATTACK_INTERVAL_MIN = 0.1
function LaneTowerRules.AttackDamagePerSecond(damage, secondsPerAttack, minInterval)
	if type(damage) ~= "number" or type(secondsPerAttack) ~= "number" or damage <= 0 or secondsPerAttack <= 0 then
		return nil
	end
	return damage / math.max(minInterval or 0, secondsPerAttack)
end

-- Under a Glyphed enemy tower the bot keeps attacking a unit inside the reach (LaneTowerRules.GlyphLeave
-- targetDiesFirst) only when all of these hold:
--   targetGlyphed  false: a unit with the Glyph is invulnerable (tooltip: structures 7s, lane creeps 3s)
--   otherHeroes    0: enemy heroes within 1200 of the bot other than the target are damage the tower formula does
--                  not count (game 092, Clinkz under the tower). The target itself is not counted: a hero target
--                  always stood in that list, so the bot walked off a 50-HP hero under the Glyph (cursor review).
--   targetSeconds  the target dies within GLYPH_KILL_WINDOW seconds of the bot's damage (game 093)
--   botSeconds     and before the bot dies to the tower (DiesFirst)
LaneTowerRules.GLYPH_KILL_WINDOW = 2
-- The enemy heroes in a list other than the target (the otherHeroes count above).
function LaneTowerRules.OtherHeroes(enemies, target)
	local count = 0
	for _, enemy in ipairs(enemies or {}) do
		if enemy ~= target then
			count = count + 1
		end
	end
	return count
end
function LaneTowerRules.GlyphFinish(targetGlyphed, otherHeroes, targetSeconds, botSeconds)
	if targetGlyphed == true or (otherHeroes or 0) > 0 then
		return false
	end
	if type(targetSeconds) ~= "number" or targetSeconds > LaneTowerRules.GLYPH_KILL_WINDOW then
		return false
	end
	return LaneTowerRules.DiesFirst(targetSeconds, botSeconds)
end

-- A walk-out move from a Glyphed tower in retreat mode or under GLYPH_HOLD_PUSH_HP lets the items, Last Stand and
-- the hero's spells run after it (cursor review: the leave returned before them, so a low-HP bot walking out of the
-- multishot used no Force Staff, Blink, BKB, salve or escape spell for up to 7 s). Otherwise the move stands alone.
-- Game 111 t=2696-2698: Earth Spirit's escape yield at dist=683 (inside reach=868) let orders keep him under the
-- tower (glyph-leave-end maxDist=706 < reach). Escape items/spells only after the walk-out is already past the reach.
function LaneTowerRules.GlyphLeaveEscape(retreating, hp, dist, reach)
	if type(dist) == "number" and type(reach) == "number" and dist <= reach then
		return false
	end
	return retreating == true or (type(hp) == "number" and hp < LaneTowerRules.GLYPH_HOLD_PUSH_HP)
end
-- True when the walk-out has been farther from the tower than its attack reach at least once (game 111: keep the
-- leave until then, even after an escape yield or a push).
function LaneTowerRules.GlyphHoldClear(maxDist, reach)
	return type(maxDist) == "number" and type(reach) == "number" and maxDist > reach
end
-- After a latch (dipped), a cast yield that skips the exit move can walk the bot back under the tower (game 111
-- t=1990-1991: Huskar cast at 1095, next think dip at 461, refall=634). No cast yield while latched and either still
-- inside the reach or already under the peak: the ExitDirect move must keep running.
function LaneTowerRules.GlyphHoldCastYield(dipped, underPeak, dist, reach)
	if
		dipped == true and (underPeak == true or (type(dist) == "number" and type(reach) == "number" and dist <= reach))
	then
		return false
	end
	return true
end
-- After a latch, refresh the ExitDirect goal when the bot is falling toward the tower again (game 111: home=away
-- walks still dipped 945→813 / 741→461 because a fixed goal from an earlier think was not re-aimed after the fall).
-- Only while falling: a recovering walk keeps one goal (game 110: a new direct goal every think jittered the path).
function LaneTowerRules.GlyphHoldRefreshDirect(dipped, underPeak, lastDist, dist)
	if dipped ~= true or type(lastDist) ~= "number" or type(dist) ~= "number" or dist >= lastDist then
		return false
	end
	return underPeak == true or lastDist - dist >= LaneTowerRules.GLYPH_DIP
end

-- The walk-out direction from a Glyphed tower (#12 game 100 t=700-706, Sniper beyond the Dire mid T1: the old blend
-- of the raw tower->bot and tower->fountain vectors was almost all fountain, so the stand-off spot lay on our side of
-- the tower and the walk to it crossed the tower; 621 -> 366, dead at t=706). (ax, ay): tower -> bot, (hx, hy):
-- tower -> our fountain. Both are made unit length. On our side (they point the same way): their sum. Beyond the
-- tower: away from it, bent toward our side only sideways (the part of the fountain direction across the away line,
-- at half weight), so the walk never comes closer to the tower. Returns a unit vector.
function LaneTowerRules.GlyphExitDir(ax, ay, hx, hy)
	local function unit(x, y)
		local length = math.sqrt(x * x + y * y)
		if length < 1e-6 then
			return nil, nil
		end
		return x / length, y / length
	end
	local awayX, awayY = unit(ax or 0, ay or 0)
	local homeX, homeY = unit(hx or 0, hy or 0)
	if awayX == nil then
		if homeX == nil then
			return 1, 0
		end
		return homeX, homeY
	end
	if homeX == nil then
		return awayX, awayY
	end
	local along = awayX * homeX + awayY * homeY
	local dx, dy
	if along >= 0 then
		dx, dy = awayX + homeX, awayY + homeY
	else
		dx, dy = awayX + 0.5 * (homeX - along * awayX), awayY + 0.5 * (homeY - along * awayY)
	end
	local outX, outY = unit(dx, dy)
	if outX == nil then
		return awayX, awayY
	end
	return outX, outY
end

-- The walk-out goal toward our own side (#12 game 106 t=992-996, Earth Spirit at the Dire top T2 near -129,6016: the
-- goal bent toward our fountain points south from the top lane, into the Dire jungle; the walk went south-east, dist
-- 297 -> 848, and he died at 163,5238 at 3% HP inside the reach). (ax, ay): tower -> bot. (lx, ly): tower -> the lane
-- point, a point on the tower's lane toward our base (nil when the tower has none), pushed out to `radius` when it is
-- nearer. (fx, fy): tower -> our fountain. The lane point is the goal ("lane") only when the straight walk to it never
-- comes closer to the tower: a . l >= |a|^2 (the distance along a straight line is convex, so it rises all the way).
-- That holds on our side of the tower, and not for a bot off to the side (a long chord through the reach) or beyond it.
-- Otherwise: away from the tower bent toward our fountain (GlyphExitDir) at `radius`, "fountain", as before.
-- Returns the goal's offset from the tower (x, y) and the kind.
function LaneTowerRules.GlyphHomeGoal(ax, ay, lx, ly, fx, fy, radius)
	ax, ay = ax or 0, ay or 0
	if lx ~= nil and ly ~= nil then
		local length = math.sqrt(lx * lx + ly * ly)
		if length > 1e-6 and length < radius then
			lx, ly = lx * radius / length, ly * radius / length
		end
		if length > 1e-6 and ax * lx + ay * ly >= ax * ax + ay * ay then
			return lx, ly, "lane"
		end
	end
	local dx, dy = LaneTowerRules.GlyphExitDir(ax, ay, fx, fy)
	return dx * radius, dy * radius, "fountain"
end

-- The straight walk from the bot to a goal, seen from the tower. (ax, ay): tower -> bot, (gx, gy): tower -> goal.
-- Returns exitLen and minDist:
--   exitLen  units walked until the walk is past `reach` for good (0 when it is never inside it), nil when the goal
--            itself is inside the reach (or no reach is given)
--   minDist  the walk's closest point to the tower
-- The distance from the tower along a straight line is convex, so the part inside the reach is one stretch and the
-- walk is out for good after its far end.
function LaneTowerRules.GlyphWalkExit(ax, ay, gx, gy, reach)
	ax, ay, gx, gy = ax or 0, ay or 0, gx or 0, gy or 0
	local dx, dy = gx - ax, gy - ay
	local dd = dx * dx + dy * dy
	local ad = ax * dx + ay * dy
	local aa = ax * ax + ay * ay
	local minDist = math.sqrt(aa)
	if dd > 1e-9 then
		local t = math.max(0, math.min(1, -ad / dd))
		local px, py = ax + t * dx, ay + t * dy
		minDist = math.sqrt(px * px + py * py)
	end
	if type(reach) ~= "number" or gx * gx + gy * gy <= reach * reach then
		return nil, minDist
	end
	if minDist > reach then
		return 0, minDist
	end
	-- The far root of |a + t d| = reach (dd > 0 here: the goal is outside the reach and the walk is not).
	local disc = ad * ad - dd * (aa - reach * reach)
	local t = (-ad + math.sqrt(math.max(0, disc))) / dd
	return math.max(0, t) * math.sqrt(dd), minDist
end

-- How much farther from the enemy fountain a goal is than the bot (#12, maintainer 2026-12-12: "away from the tower may
-- lead to side ways. but away from enemy fountain should be align with lane direction"). (ax, ay): tower -> bot,
-- (gx, gy): tower -> goal, (ex, ey): tower -> the enemy fountain. nil when no fountain is given.
function LaneTowerRules.GlyphFountainGain(ax, ay, gx, gy, ex, ey)
	if type(ex) ~= "number" or type(ey) ~= "number" then
		return nil
	end
	ax, ay, gx, gy = ax or 0, ay or 0, gx or 0, gy or 0
	return math.sqrt((gx - ex) ^ 2 + (gy - ey) ^ 2) - math.sqrt((ax - ex) ^ 2 + (ay - ey) ^ 2)
end
-- No walk-out goal may end nearer the enemy fountain than the bot, less GLYPH_FOUNTAIN_SLACK for a lane that runs
-- sideways near the tower (game 106 t=993: Earth Spirit's away goal from the Dire top T2 took him about 400 nearer
-- their fountain, and he died there). Returns ok and the gain (GlyphFountainGain; ok when there is no fountain).
LaneTowerRules.GLYPH_FOUNTAIN_SLACK = 100
function LaneTowerRules.GlyphFountainOk(ax, ay, gx, gy, ex, ey)
	local gain = LaneTowerRules.GlyphFountainGain(ax, ay, gx, gy, ex, ey)
	return gain == nil or gain >= -LaneTowerRules.GLYPH_FOUNTAIN_SLACK, gain
end
-- The walk-out goal straight away from the enemy fountain (the fountain -> bot direction, from the bot's own spot),
-- where that ray is `radius` from the tower (its far crossing). Along a lane that is the lane direction toward our
-- side; a bot off the lane or at a lane bend gets a ray into the trees, which the walkable check then drops. (ax, ay):
-- tower -> bot, (ex, ey): tower -> the enemy fountain. Returns the goal's offset from the tower, or nil (no fountain,
-- the bot on it, or the ray never reaches that radius ahead of the bot).
function LaneTowerRules.GlyphFountainAwayGoal(ax, ay, ex, ey, radius)
	if type(ex) ~= "number" or type(ey) ~= "number" or type(radius) ~= "number" then
		return nil
	end
	ax, ay = ax or 0, ay or 0
	local ux, uy = ax - ex, ay - ey
	local length = math.sqrt(ux * ux + uy * uy)
	if length < 1e-6 then
		return nil
	end
	ux, uy = ux / length, uy / length
	local along = ax * ux + ay * uy
	local disc = along * along - (ax * ax + ay * ay - radius * radius)
	if disc < 0 then
		return nil
	end
	local s = -along + math.sqrt(disc)
	if s <= 0 then
		return nil
	end
	return ax + s * ux, ay + s * uy
end

-- No clear straight walk-out goal (GlyphRingGoals all blocked, pick=none): walk toward our side along the lane, not
-- straight away into the trees (#12, test game on 63eb5ea 39:45, Dire bottom T2 at about 6400,384: Viper, Death
-- Prophet and Winter Wyvern stood west of it; the straight-away goal led into the jungle trees, they stalled 3-4
-- times, and Wyvern never got out: maxDist 509 of reach 868, 0.83 -> 0.03 HP).
--   (ax, ay)     tower -> bot
--   candidates   { x =, y =, kind =, clear = } offsets from the tower: points on the lane toward our base and on the
--                ray away from the enemy fountain (GlyphFountainAwayGoal); clear: the straight walk there is passable
--                (the caller samples it)
--   reach        the tower's reach
--   (ex, ey)     tower -> the enemy fountain (optional): a goal nearer that fountain than the bot fails
--                (GlyphFountainOk), and between two walks that leave the reach within GLYPH_EXIT_TIE of each other the
--                larger gain from the fountain wins (maintainer 2026-12-12)
--   clearOnly    only clear walks count, and none that comes more than GLYPH_FIRST_DIP nearer the tower than the
--                bot (the caller's first pass, before the straight ring goals, which never come nearer: a bot beyond
--                the tower is not walked back past it, game 100 t=700-706)
-- A walk counts when its goal is past the reach and it never comes nearer the tower than GLYPH_FALLBACK_NEAR (or the
-- bot's own distance, when the bot is nearer already). Inside the reach the tower hits as hard at 300 as at 800, so a
-- chord along the lane may dip (that game: Wyvern 384 -> 348, Death Prophet 519 -> 309); a walk through the tower or
-- round its body may not. A bot already past the reach takes only a clear walk that stays past it: a walk that needs a
-- path goes the engine's way, not along the checked chord (games 273, 283 and 301: Magnus at 891 and 1038, Invoker at
-- 918 and Io at 999 took the pathed lane walk at a Dire T2 and came back 100 to 200 inside the reach). Clear walks first, then
-- the one that leaves the reach soonest (exitLen, GlyphWalkExit), then the larger fountain gain.
-- Returns the chosen candidate as a new table with exitLen, minDist and gain added, or nil and why: "stay" (past the reach
-- and no walk stays past it: hold the spot) or "none" (nothing usable: the caller keeps its old goal).
-- Tower reach 868 = attack range 700 + 168 of bounding radii (LaneTowerRules.Reach), so 250 is about 80 past the
-- tower's body (a tuning value, unverified in game).
LaneTowerRules.GLYPH_FALLBACK_NEAR = 250
LaneTowerRules.GLYPH_EXIT_TIE = 50
LaneTowerRules.GLYPH_FIRST_DIP = 100
function LaneTowerRules.GlyphLaneFallback(ax, ay, candidates, reach, ex, ey, clearOnly)
	ax, ay = ax or 0, ay or 0
	local dist = math.sqrt(ax * ax + ay * ay)
	local outside = type(reach) == "number" and dist > reach
	local best = nil
	for _, candidate in ipairs(candidates or {}) do
		if type(candidate) == "table" and type(candidate.x) == "number" and type(candidate.y) == "number" then
			local exitLen, minDist = LaneTowerRules.GlyphWalkExit(ax, ay, candidate.x, candidate.y, reach)
			local fountainOk, gain = LaneTowerRules.GlyphFountainOk(ax, ay, candidate.x, candidate.y, ex, ey)
			local clear = candidate.clear == true
			local usable = exitLen ~= nil
				and minDist >= math.min(dist, LaneTowerRules.GLYPH_FALLBACK_NEAR)
				and (not outside or (clear and minDist > reach))
				and fountainOk
				and (clearOnly ~= true or (clear and minDist >= dist - LaneTowerRules.GLYPH_FIRST_DIP))
			if usable then
				local better = best == nil or (clear and not best.clear)
				if not better and clear == best.clear then
					local tie = math.abs(exitLen - best.exitLen) <= LaneTowerRules.GLYPH_EXIT_TIE
					if tie and gain ~= nil and best.gain ~= nil and gain ~= best.gain then
						better = gain > best.gain
					else
						better = exitLen < best.exitLen
					end
				end
				if better then
					best = {
						x = candidate.x,
						y = candidate.y,
						kind = candidate.kind,
						clear = clear,
						exitLen = exitLen,
						minDist = minDist,
						gain = gain,
					}
				end
			end
		end
	end
	if best ~= nil then
		return best
	end
	return nil, outside and "stay" or "none"
end

-- A dip on a lane walk-out (GlyphLaneFallback) that goes no deeper than the walk's own closest point (minDist, less
-- GLYPH_DIP) is the walk along the lane, not a walk back in: it does not count as a new dip (which would throw the goal
-- away and aim straight out again, into the trees) or as a fall back. Only until the walk has been past the reach
-- (beenOut): from there the chord only rises, and any fall is a real one.
function LaneTowerRules.GlyphFallbackDip(fallbackMin, dist, beenOut)
	return beenOut ~= true
		and type(fallbackMin) == "number"
		and type(dist) == "number"
		and dist >= fallbackMin - LaneTowerRules.GLYPH_DIP
end

-- A walk-out that started holds for the Glyph's duration (#12 game 100 t=703-706: Sniper's glyph-leave in farm mode,
-- then the farm withdraw and evasive mode walked him back inside; the leave was re-decided from scratch on every
-- think). Returns "walk" (inside reach + EXIT_MARGIN: keep walking to the same stand-off spot, whatever the mode),
-- "out" (outside: the mode acts, the hold stays for a walk back in) or nil (the Glyph ended, or the bot is
-- GLYPH_HOLD_FAR away: the hold ends).
-- Structures stay Glyphed for 7s (tooltip DOTA_Tooltip_ability_fountain_glyph_duration_structures, 7.42).
LaneTowerRules.GLYPH_STRUCTURE_SECONDS = 7
LaneTowerRules.GLYPH_HOLD_FAR = 2000
-- A dip of this many units toward the tower during a hold counts as walking back in (game 108 t=1075-1076: DW
-- glyph-leave dist 968 -> 959 -> 928, then a new leave at 811 after a premature glyph-ended).
LaneTowerRules.GLYPH_DIP = 25
-- HasModifier can flicker false while the Glyph is still up (game 108 t=1074: push glyph-end why=lost-sight in the
-- same second as glyph-leave-end why=glyph-ended, then a new leave closer in). untilAt is DotaTime when the hold
-- expects the Glyph to end (modifier remaining, or start + GLYPH_STRUCTURE_SECONDS).
function LaneTowerRules.GlyphStillActive(glyphed, untilAt, now)
	if glyphed == true then
		return true
	end
	return type(untilAt) == "number" and type(now) == "number" and now < untilAt
end
function LaneTowerRules.GlyphLeaveHold(glyphed, dist, reach, untilAt, now)
	if not LaneTowerRules.GlyphStillActive(glyphed, untilAt, now) then
		return nil
	end
	if type(dist) ~= "number" or dist > LaneTowerRules.GLYPH_HOLD_FAR then
		return nil
	end
	if dist <= (reach or 0) + LaneTowerRules.EXIT_MARGIN then
		return "walk"
	end
	return "out"
end
-- Outside the zone the mode may act, but a walk back toward the tower must be stopped (#12 game 108: DW's hold
-- reached "out" near 968, then dist fell before glyph-leave-end). True when dist has dropped GLYPH_DIP under the
-- hold's farthest point.
function LaneTowerRules.GlyphHoldDipped(maxDist, dist)
	return type(maxDist) == "number" and type(dist) == "number" and maxDist - dist >= LaneTowerRules.GLYPH_DIP
end
-- True only on the think that first goes under the peak (wasUnderPeak was not set). Game 109: Viper at t=1151
-- stayed 978↔992 under maxDist~1027 and logged glyph-leave-repath why=dip n=1..18 in one second because every
-- under-peak think counted as a new dip.
function LaneTowerRules.GlyphHoldDipBegin(wasUnderPeak, maxDist, dist)
	return LaneTowerRules.GlyphHoldDipped(maxDist, dist) and wasUnderPeak ~= true
end
-- A new dip of a walk-out: the first think under the peak (GlyphHoldDipBegin) or a one-think drop of GLYPH_DIP, and
-- only once per dip episode. dipPeak is maxDist when the last dip was counted (nil: none yet); the next one counts
-- only after maxDist passed it by GLYPH_DIP. Game 110 t=1955-1956: Death Prophet hovered at 959-977 around
-- maxDist - 25, every crossing of that edge counted again (glyph-leave-repath why=dip n=2 to n=9 in about a second).
function LaneTowerRules.GlyphHoldNewDip(wasUnderPeak, lastDist, maxDist, dist, dipPeak)
	local dipped = LaneTowerRules.GlyphHoldDipBegin(wasUnderPeak, maxDist, dist)
		or LaneTowerRules.GlyphHoldDipped(lastDist or dist, dist)
	if not dipped then
		return false
	end
	return type(dipPeak) ~= "number" or (type(maxDist) == "number" and maxDist >= dipPeak + LaneTowerRules.GLYPH_DIP)
end
-- The hold's state after the dip check: "out" turns into "walk" while the bot is under the peak, and for the rest
-- of the Glyph once the walk-out has dipped (dipped). Game 110 t=546-553, Sniper in laning mode: each time dist
-- recovered to the peak the hold handed him back to the laning mode ("out"), which walked him in again: why=dip
-- n=2 to n=9 while the peak crept from 1132 to 1387. A mode that walked the bot back toward the Glyphed tower once
-- gets no second go until the Glyph ends. released: a retreating bot standing at the dipped walk-out's goal gets
-- its retreat back (the hold would keep it standing there); a walk back under the peak still takes it over.
function LaneTowerRules.GlyphHoldLatch(state, underPeak, dipped, released)
	if state ~= "out" then
		return state
	end
	if underPeak == true or (dipped == true and released ~= true) then
		return "walk"
	end
	return state
end
-- The retreat's release from a dipped walk-out (GlyphHoldLatch's released): it starts when a retreating bot stands at
-- the goal and lasts while the bot retreats, so the retreat's first step away from the goal is not walked back to it
-- (a release read only at the goal would tether the bot to it). Ends when the bot stops retreating.
function LaneTowerRules.GlyphHoldRelease(wasReleased, atGoal, retreating)
	return retreating == true and (wasReleased == true or atGoal == true)
end
-- Who had the bot when a latched walk-out started to fall back toward the tower (#297 item 25, games 114-115: refall
-- 61 / 45 / 144 on latch=yes ends, while the bot stayed 44 to 300 outside the reach). The [SHy-AGGRO]
-- glyph-leave-refall line prints it once a fall from the latch's peak passes GLYPH_REFALL_LOG.
--   skipWhy  set by Usage.LeaveGlyphedTower's own early returns since the last hold think (stunned, glyph-fight,
--            invulnerable, taunted: a forced attack, GlyphTauntBy): that return had the bot
--   gap      seconds since the last hold think: over GLYPH_REFALL_GAP, another item-think step returned first
--            ("skipped")
--   rose     dist has been above the latch's first dist (the dip that latched it): false means the bot is still
--            finishing that dip, turning round under the new move ("turn"; Phantom Lancer t=1349, 957 -> about 896)
--   lastAct  what the hold did on its last think: "walk" (its own move stood), "escape" (items and spells ran after
--            the move), "cast" (a cast point ran, no move), "released" (the retreat had the bot)
--   fall     how far the bot has fallen from the latch's peak (nil: 0). A turn is a short overshoot: a fall of
--            GLYPH_REFALL_TURN or more is not a turn any more but the hold's last act (game 120 t=2417-2418: Techies'
--            "turn" of 36 went on to 311 while the hold's own move walked him down the ramp past the tower).
--   mover    optional, GlyphRefallMover's answer for a "walk" think: "shove" (faster than the bot walks, even in a
--            turn) or "override" (moved against the heading of the hold's straight move, after a turn) name what
--            moved the bot instead of the hold's walk.
-- Returns one of those words.
LaneTowerRules.GLYPH_REFALL_LOG = 30
LaneTowerRules.GLYPH_REFALL_GAP = 0.5
LaneTowerRules.GLYPH_REFALL_TURN = 100
-- After the first glyph-leave-refall line of a fall, one more line each time the fall passes another this many units
-- (game 120: the lines said 36 / 33, the end lines 311 / 178).
LaneTowerRules.GLYPH_REFALL_STEP = 100
function LaneTowerRules.GlyphRefallWhy(skipWhy, gap, rose, lastAct, fall, mover)
	if type(skipWhy) == "string" then
		return skipWhy
	end
	if type(gap) == "number" and gap > LaneTowerRules.GLYPH_REFALL_GAP then
		return "skipped"
	end
	-- A released retreat had the bot, short fall or not (game 258 t=1076: Primal Beast's retreat walked him 97 back
	-- toward the Radiant mid T1, released=yes, and the end line called it a turn).
	if lastAct == "released" then
		return "released"
	end
	local walked = lastAct == nil or lastAct == "walk"
	if walked and mover == "shove" then
		return "shove"
	end
	if rose ~= true and (type(fall) ~= "number" or fall < LaneTowerRules.GLYPH_REFALL_TURN) then
		return "turn"
	end
	if walked and mover == "override" then
		return "override"
	end
	return type(lastAct) == "string" and lastAct or "walk"
end
-- What moved a bot whose hold sent a straight move on its last think (#297 item 28, game 327 t=3455-3456: Sniper's
-- hold sent him due south, esc-back-far, and he went about 520 north toward the Dire bot T3 in a second or two with
-- refallWhy=walk; the hold's last act was all the label read). Read from the bot's move since that think:
--   s.moveX, s.moveY   the bot's move since the hold's last think
--   s.goalX, s.goalY   from the bot's spot on that think to the goal the hold sent (nil: no straight move went out,
--                      e.g. a walk by the engine's path, which may bend away from the straight heading)
--   s.secs             seconds since that think
--   s.speed            the bot's move speed (GetCurrentMovementSpeed)
-- Returns "shove" (faster than GLYPH_REFALL_SHOVE_FACTOR times the move speed plus GLYPH_REFALL_SHOVE_SLACK: a
-- knock-back, a pull, a jump or a blink; the same limits as DiveRules.HoldWalkCloser), "override" (a move of
-- GLYPH_REFALL_MOVE_MIN or more whose heading is more than 90 degrees off the straight move's: another order stood),
-- or nil (the hold's walk, or too little to read); and the heading's cosine (nil when not read) and the pace in units
-- per second for the log. The limits are choices, not game data.
LaneTowerRules.GLYPH_REFALL_MOVE_MIN = 10
LaneTowerRules.GLYPH_REFALL_OFF_COS = 0
LaneTowerRules.GLYPH_REFALL_SHOVE_FACTOR = 1.5
LaneTowerRules.GLYPH_REFALL_SHOVE_SLACK = 50
function LaneTowerRules.GlyphRefallMover(s)
	if type(s) ~= "table" or type(s.moveX) ~= "number" or type(s.moveY) ~= "number" then
		return nil, nil, 0
	end
	local moved = math.sqrt(s.moveX * s.moveX + s.moveY * s.moveY)
	local secs = math.max(type(s.secs) == "number" and s.secs or 0, 1 / 30)
	local pace = moved / secs
	if moved < LaneTowerRules.GLYPH_REFALL_MOVE_MIN then
		return nil, nil, pace
	end
	local speed = type(s.speed) == "number" and s.speed or 0
	if
		speed > 0
		and pace > speed * LaneTowerRules.GLYPH_REFALL_SHOVE_FACTOR + LaneTowerRules.GLYPH_REFALL_SHOVE_SLACK
	then
		return "shove", nil, pace
	end
	if type(s.goalX) ~= "number" or type(s.goalY) ~= "number" then
		return nil, nil, pace
	end
	local goalLen = math.sqrt(s.goalX * s.goalX + s.goalY * s.goalY)
	if goalLen < 1 then
		return nil, nil, pace
	end
	local cos = (s.moveX * s.goalX + s.moveY * s.goalY) / (moved * goalLen)
	if cos < LaneTowerRules.GLYPH_REFALL_OFF_COS then
		return "override", cos, pace
	end
	return nil, cos, pace
end
-- The reason a fall keeps while it goes deeper (one fall, one reason, until it is named better). oldWhy: the reason
-- so far, nowWhy: GlyphRefallWhy on this think, skipped: this think follows a return before the hold's think (a
-- skipWhy, or a gap over GLYPH_REFALL_GAP). A skip names the fall (that return had the bot), a "turn" that went
-- past GLYPH_REFALL_TURN takes the new reason, and a "walk" takes "override" or "shove" (another mover was seen: the
-- fall is not the hold's own walk alone, which is what #297 item 28 checks); otherwise the first reason stays.
function LaneTowerRules.GlyphRefallUpdate(oldWhy, nowWhy, skipped)
	if oldWhy == nil or skipped == true then
		return nowWhy
	end
	if oldWhy == "turn" and nowWhy ~= "turn" then
		return nowWhy
	end
	if oldWhy == "walk" and (nowWhy == "override" or nowWhy == "shove") then
		return nowWhy
	end
	return oldWhy
end
-- Forced-attack modifiers: while one is on the bot its orders are not obeyed (it attacks the caster, the duelist or
-- the cursed ally). Headless game 423 t=4555-4561: Winter's Curse on Naga Siren pulled Underlord from 939 to 630 from
-- the Dire bot T3 (reach 868) to hit her for 6 s (duration 2 + 1.5 per hero, max 6, npc_dota_hero_winter_wyvern.txt),
-- and the walk-out counted it as its own walk (refallWhy=walk, latchGap=-238). Names from the game's
-- abilities_english.txt tooltips: modifier_winter_wyvern_winters_curse "Cannot tell friend from foe." (the allies made
-- to attack; the cursed target has _aura and is stunned), modifier_axe_berserkers_call "You are forced to attack Axe",
-- modifier_legion_commander_duel.
LaneTowerRules.GLYPH_TAUNT_MODIFIERS = {
	{ "modifier_winter_wyvern_winters_curse", "winters_curse" },
	{ "modifier_axe_berserkers_call", "berserkers_call" },
	{ "modifier_legion_commander_duel", "duel" },
}
-- The forced attack on the bot (#297 item 28), or nil. hasModifier(name) -> true when the bot has it. Returns the
-- short name (by= on [SHy-AGGRO] glyph-leave-skip why=taunted).
function LaneTowerRules.GlyphTauntBy(hasModifier)
	if type(hasModifier) ~= "function" then
		return nil
	end
	for _, entry in ipairs(LaneTowerRules.GLYPH_TAUNT_MODIFIERS) do
		if hasModifier(entry[1]) == true then
			return entry[2]
		end
	end
	return nil
end
-- walkout-yield-result diedIn= (#297 item 53): did the bot die after being inside the tower's reach during the yield?
-- died: "yes" / "no" / "-", minDist: the closest dist to the tower on the yield's thinks (nil: unknown), reach.
-- "yes" only for a death after a yield think inside the reach (the yield may have held it there); a death with the
-- bot past the reach on every yield think is another fight's (game 327 t=991-994: Io yielded at 949 from the Dire bot
-- T2, reach 868, and died at about 990 from it to four heroes). "-" when died or minDist is unknown.
function LaneTowerRules.GlyphYieldDiedIn(died, minDist, reach)
	if died == "no" then
		return "no"
	end
	if died ~= "yes" or type(minDist) ~= "number" then
		return "-"
	end
	return minDist <= (type(reach) == "number" and reach or 0) and "yes" or "no"
end
-- An escape re-pick that found nothing counts on escMissed= (glyph-leave-end, #297 Q52) only inside the reach (game
-- 327 t=2144: Largo's dip repath at 987, past the 868 reach, held his spot and counted a miss; past the reach a
-- hold is the 12-28 rule, not a miss).
function LaneTowerRules.GlyphEscMissCounts(dist, reach)
	return type(dist) == "number" and dist <= (type(reach) == "number" and reach or 0)
end
-- Goals for a walk-out that goes straight out from the tower (the ExitDirect move and the away goal), best first
-- (#297 items 10 and 27, game 120 t=2416-2420 at the Dire mid T3: Techies fell 846 -> 538 and Viper 739 -> 535 while
-- walking to a goal 1146 from the tower; the way there ran down the ramp next to the tower, Techies came out at 1171).
-- Every goal lies farther from the tower than the bot, and the straight walk to it never comes closer to the tower
-- (a . g >= |a|^2, the rule of GlyphHomeGoal). The caller keeps the first whose straight walk is clear (passable, on
-- the bot's height level); with none clear it keeps its old goal.
--   (ax, ay)     tower -> bot
--   (dx, dy)     the preferred direction (unit vector from the tower, e.g. GlyphExitDir)
--   radius       the goal's distance from the tower
--   nearRadius   a shorter ring tried after every full-radius goal (nil or not above the bot's dist: none)
-- Returns a list of { x =, y =, kind = } offsets from the tower. kind: "bent" (the preferred direction), "away"
-- (straight away from the tower), "rot+N" / "rot-N" (away turned N degrees, toward the preferred side first), with
-- a "near-" prefix on the short ring.
LaneTowerRules.GLYPH_RING_TURNS = { 25, 50 }
function LaneTowerRules.GlyphRingGoals(ax, ay, dx, dy, radius, nearRadius)
	local goals = {}
	ax, ay = ax or 0, ay or 0
	local length = math.sqrt(ax * ax + ay * ay)
	if length < 1e-6 or type(radius) ~= "number" then
		return goals
	end
	local awayX, awayY = ax / length, ay / length
	local side = 1
	if type(dx) == "number" and type(dy) == "number" and awayX * dy - awayY * dx < 0 then
		side = -1
	end
	local function add(x, y, r, kind)
		local gx, gy = x * r, y * r
		if r > length and ax * gx + ay * gy >= length * length then
			goals[#goals + 1] = { x = gx, y = gy, kind = kind }
		end
	end
	local function ring(r, prefix)
		if type(dx) == "number" and type(dy) == "number" then
			local dl = math.sqrt(dx * dx + dy * dy)
			if dl > 1e-6 and (math.abs(dx / dl - awayX) > 1e-6 or math.abs(dy / dl - awayY) > 1e-6) then
				add(dx / dl, dy / dl, r, prefix .. "bent")
			end
		end
		add(awayX, awayY, r, prefix .. "away")
		for _, degrees in ipairs(LaneTowerRules.GLYPH_RING_TURNS) do
			for _, sign in ipairs({ side, -side }) do
				local angle = math.rad(degrees * sign)
				local c, s = math.cos(angle), math.sin(angle)
				add(
					awayX * c - awayY * s,
					awayX * s + awayY * c,
					r,
					string.format("%srot%s%d", prefix, sign > 0 and "+" or "-", degrees)
				)
			end
		end
	end
	ring(radius, "")
	if type(nearRadius) == "number" and nearRadius < radius then
		ring(nearRadius, "near-")
	end
	return goals
end
-- latchGap= on glyph-leave-end: the closest the bot came to the tower after the latch, minus the reach. Under 0: it
-- walked back inside the reach after the latch (a real re-entry); refall= alone also counts a fall far outside it.
function LaneTowerRules.GlyphLatchGap(latchMin, reach)
	if type(latchMin) ~= "number" or type(reach) ~= "number" then
		return nil
	end
	return latchMin - reach
end
-- A walk-out may move by the engine's path (lane-path) only from inside the reach: there any way out is better than
-- staying, while a bot already past the reach would follow a route nobody checked (games 273, 283, 301: 100-200 back
-- inside). False: the bot holds its spot instead (pick=stay). reach nil: no reach known, the path is allowed.
function LaneTowerRules.GlyphPathedOk(dist, reach)
	return type(reach) ~= "number" or type(dist) ~= "number" or dist <= reach
end
-- A walk-out by the engine's path (lane-path) that leads back toward the tower (#297 item 30, game 322 t=2157-2161 at
-- the Dire top T2, reach 868: Invoker's lane point 1853 out lay a height level up, and the path there ran 815 -> 658
-- toward the tower; ExitDirect re-picked the same pathed walk after the latching dip; dead at t=2161. Magnus on the
-- same walk: 754 -> 658). The path itself cannot be read (GeneratePath answers later, by callback), so the walk is
-- judged by the distance it makes. track: one table per run of pathed picks, { chordMin = } (the straight line's
-- closest point to the tower, from the first pick of the run: a re-pick from lower down does not lower it); low and
-- peak are kept here. Returns why the walk fell, or nil:
--   "deep"  more than GLYPH_PATH_BACK under the straight line's closest point: deeper than the line ever goes
--   "turn"  the walk rose at least GLYPH_DIP from its lowest point, then fell more than GLYPH_PATH_BACK from the
--           peak since: a straight walk's distance falls to its closest point, then only rises
-- A tuning value (unverified beyond the two game-322 walks).
LaneTowerRules.GLYPH_PATH_BACK = 50
function LaneTowerRules.GlyphPathFell(track, dist)
	if type(track) ~= "table" or type(dist) ~= "number" then
		return nil
	end
	local why = nil
	if type(track.chordMin) == "number" and dist < track.chordMin - LaneTowerRules.GLYPH_PATH_BACK then
		why = "deep"
	elseif
		track.low ~= nil
		and track.peak - track.low >= LaneTowerRules.GLYPH_DIP
		and track.peak - dist > LaneTowerRules.GLYPH_PATH_BACK
	then
		why = "turn"
	end
	if track.low == nil or dist < track.low then
		track.low, track.peak = dist, dist
	elseif dist > track.peak then
		track.peak = dist
	end
	return why
end
-- The way out of a Glyphed tower's reach that never holds the spot there (#297 Q52; maintainer 2026-12-29 on the
-- hold: "not necessarily, please check the case on enemy T2 where the bots move away from the tower towards their
-- fountain make them stuck to lane side or trees, and stuck while under tower attack range"). Games 300-322 at an enemy
-- T2: 104 walk-outs, 17 died (9 inside the reach) and 8 stalled inside the reach (under GLYPH_STALL_GAIN in a second),
-- on engine paths and straight moves alike (game 322 t=2156-2161: Invoker's engine path led back in).
-- Only along the lane (maintainer 2026-12-29, the second answer: "bots should walk away facing outwards enemy
-- fountain. that way they would walk in a straight line that align with lane path. dont walk aside. is that possible?
-- if the bot position is closer toward enemy fountain, then they can walk out of range towards enemy fountain. so the
-- point is go forward or back, never aside of the lane"). The way is read from the lane amounts (GlyphLaneWay): a bot
-- on our side of the tower walks back along the lane toward our base; a bot past the tower walks forward toward the
-- enemy fountain until out of the reach.
LaneTowerRules.GLYPH_ESCAPE_DIP = 100
-- The lane way out (#297 Q52). botAmount / towerAmount: GetAmountAlongLane's amount for the bot and the tower on one
-- lane; ourSign: +1 when our base is at the lane's amount-1 end, -1 at its amount-0 end. Returns the direction to
-- step the amount (+1 / -1) and "back" (the bot is on our side of the tower, or level with it) or "forward" (past
-- the tower, nearer the enemy fountain). nil when an amount is missing.
function LaneTowerRules.GlyphLaneWay(botAmount, towerAmount, ourSign)
	if type(botAmount) ~= "number" or type(towerAmount) ~= "number" or (ourSign ~= 1 and ourSign ~= -1) then
		return nil
	end
	if (botAmount - towerAmount) * ourSign >= 0 then
		return ourSign, "back"
	end
	return -ourSign, "forward"
end
-- The escape candidates, best first (#297 Q52). points: lane points as offsets from the tower, in the caller's order
-- ({ x =, y =, kind =, forward = true for a walk toward the enemy fountain from past the tower }): the way's point
-- past the reach, one 300 farther, the short steps 300 and 200 along the lane; then the same on the other way. A
-- point is kept when its straight walk never comes more than GLYPH_ESCAPE_DIP nearer the tower than the bot (a lane
-- chord from a spot off the lane may dip a little; the other way, through the tower, never passes) and, unless it is
-- `forward`, does not end nearer the enemy fountain (GlyphFountainOk, maintainer 2026-12-12). The forward walk is the
-- exception the maintainer made on 2026-12-29: from past the tower, out of the reach toward their fountain.
--   (ax, ay)   tower -> bot
--   (ex, ey)   tower -> the enemy fountain (nil: no fountain rule)
--   away       optional { x =, y = } offset straight away from the tower, the last candidate when no lane is near
--   floor      optional: every walk's closest point must stay farther than this from the tower (a bot past the
--              reach: the reach, the 12-28 rule). With a floor the dip limit is GLYPH_STEP_DIP for every kind
--              (decision D10, goodnight 2027-01-02): past the reach nothing is lost by refusing a dip, and a
--              dropped pick falls to another candidate or to pick=stay. Inside the reach it stays GLYPH_ESCAPE_DIP
--              (the 4 inside picks over 50 in games 369-413 were all blocked, 3 with only 2 candidates).
-- Returns a list of { x =, y =, kind =, forward = }.
function LaneTowerRules.GlyphEscapeCandidates(ax, ay, points, ex, ey, away, floor)
	local out = {}
	ax, ay = ax or 0, ay or 0
	local dist = math.sqrt(ax * ax + ay * ay)
	if dist < 1e-6 then
		return out
	end
	local function keep(point, kind, forward)
		if type(point) ~= "table" or type(point.x) ~= "number" or type(point.y) ~= "number" then
			return
		end
		if (point.x - ax) ^ 2 + (point.y - ay) ^ 2 < 1 then
			return
		end
		local _, minDist = LaneTowerRules.GlyphWalkExit(ax, ay, point.x, point.y, nil)
		local dipLimit = type(floor) == "number" and LaneTowerRules.GLYPH_STEP_DIP or LaneTowerRules.GLYPH_ESCAPE_DIP
		if minDist < dist - dipLimit or (type(floor) == "number" and minDist <= floor) then
			return
		end
		if forward ~= true and not LaneTowerRules.GlyphFountainOk(ax, ay, point.x, point.y, ex, ey) then
			return
		end
		out[#out + 1] = { x = point.x, y = point.y, kind = kind, forward = forward == true }
	end
	for _, point in ipairs(points or {}) do
		keep(point, point.kind or "lane", point.forward)
	end
	if #out == 0 and away ~= nil then
		keep(away, "away", false)
	end
	return out
end
-- A short step of the escape pick ("<way>-step300" / "-step200", GlyphLeave.LaneWalk) is a lane point at least `step`
-- along the lane from the bot's spot on it (along), never nearer the tower than the bot (fromTower against botDist),
-- and its straight walk comes at most GLYPH_STEP_DIP nearer the tower than the bot (minDist: the walk's closest point,
-- GlyphWalkExit). #297 item 30, game 369 t=1920: Kunkka stood about 440 off the lane, 591 from the Dire bot T2; the
-- 200 step from his spot on the lane was 542 from the tower, its walk came to about 505, and he fell 133 toward the
-- tower (refallWhy=walk: his real walk ran about 50 inside the straight line). The first lane point 591 out still has
-- a walk that dips about 63, so the step is the first one whose walk dips no more than a dip (GLYPH_DIP, 25): for
-- Kunkka about 720 up the lane. The longer picks ("-out", "-far") keep GLYPH_ESCAPE_DIP. botDist nil: only the step
-- length counts.
LaneTowerRules.GLYPH_STEP_DIP = 25
function LaneTowerRules.GlyphStepOk(along, step, fromTower, minDist, botDist)
	if type(along) ~= "number" or type(step) ~= "number" or along < step then
		return false
	end
	if type(botDist) ~= "number" then
		return true
	end
	return type(fromTower) == "number"
		and fromTower >= botDist
		and type(minDist) == "number"
		and minDist >= botDist - LaneTowerRules.GLYPH_STEP_DIP
end
-- escOut= on glyph-leave-end (#297 item 33): yes when the bot got past the reach after its first escape pick
-- (farthest: the farthest dist from that pick on, or the dist at it); else dead (the hold ended in a death: the
-- hero's [SHy-DEATH] line names the enemies), short (the hold ended, the Glyph over or the push gone, before a walk at
-- the bot's move speed from the first pick's dist could reach the edge: secs < (reach - fromDist) / speed), or no.
-- Games 369-395: 44 escOut=no lines, 31 of them deaths (all to 2 or more heroes but two tower dives that started the
-- walk-out below 20% HP) and 7 holds that ended within 0.5 s.
-- A hold that ended under GLYPH_ESC_MIN_SECS after the first pick is short too, whatever the distance: the walk formula
-- assumes full speed from the pick's think, but the turn and the first move order take part of that time. Game 436
-- t=2187 (#297 item 69): Puck's straight step at 789 of 868, 335 move speed, the Glyph ended 0.3 s later; he had gained
-- 52 (789, 799, 841: walk=clear, refall=0), while the formula gave him 0.24 s, so it printed no. Games 420-441: every
-- other escOut=no end held 1.0 s or more, its first pick in the hold's first second, so none of them turns short.
-- Tuning value, unverified in game data.
LaneTowerRules.GLYPH_ESC_MIN_SECS = 0.5
function LaneTowerRules.GlyphEscOut(why, farthest, reach, secs, fromDist, speed)
	if type(farthest) == "number" and type(reach) == "number" and farthest > reach then
		return "yes"
	end
	if why == "death" then
		return "dead"
	end
	if type(secs) == "number" and secs < LaneTowerRules.GLYPH_ESC_MIN_SECS then
		return "short"
	end
	if
		type(secs) == "number"
		and type(fromDist) == "number"
		and type(reach) == "number"
		and type(speed) == "number"
		and speed > 0
		and secs < (reach - fromDist) / speed
	then
		return "short"
	end
	return "no"
end
-- A tree on the straight walk from (x1, y1) to (x2, y2) (#297 Q52: "stuck to lane side or trees"; the passable check
-- samples every 50 and a comment on it says it can miss a tree line). A tree counts when it is ahead of the start and
-- within GLYPH_TREE_CLEAR of the line, except in the first GLYPH_TREE_CLEAR of the walk, where only a tree within
-- GLYPH_TREE_BODY of the line counts (a tree beside the bot's own spot does not block a walk past it). trees: a list of
-- { x =, y = } world points. Returns true and the tree's distance from the line, or false. Tuning values (unverified
-- in game).
LaneTowerRules.GLYPH_TREE_CLEAR = 100
LaneTowerRules.GLYPH_TREE_BODY = 50
function LaneTowerRules.GlyphTreeOnWalk(x1, y1, x2, y2, trees)
	local dx, dy = x2 - x1, y2 - y1
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1e-6 or type(trees) ~= "table" then
		return false
	end
	local ux, uy = dx / len, dy / len
	for _, tree in ipairs(trees) do
		if type(tree) == "table" and type(tree.x) == "number" and type(tree.y) == "number" then
			local tx, ty = tree.x - x1, tree.y - y1
			local along = tx * ux + ty * uy
			if along > 0 and along <= len then
				local off = math.abs(tx * uy - ty * ux)
				if
					off < LaneTowerRules.GLYPH_TREE_BODY
					or (off < LaneTowerRules.GLYPH_TREE_CLEAR and along >= LaneTowerRules.GLYPH_TREE_CLEAR)
				then
					return true, off
				end
			end
		end
	end
	return false
end
-- The unit heading of the straight walk from (ax, ay) to (gx, gy), or nil when they are (almost) the same point.
function LaneTowerRules.GlyphEscapeHeading(ax, ay, gx, gy)
	local dx, dy = (gx or 0) - (ax or 0), (gy or 0) - (ay or 0)
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return nil
	end
	return dx / len, dy / len
end
-- A walk that stalled is not taken again (#297 Q52: "switch to a different candidate, never the same one again").
-- tried: a list of { x =, y =, kind = } or { x =, y =, dx =, dy = }: where the bot stood (an offset from the tower)
-- when that walk stalled, and either the escape candidate's kind ("back-out", "forward-step300", ...) or, for a walk
-- of the older picks, its unit heading. A candidate is that walk again when the bot is within GLYPH_ESCAPE_SAME_NEAR
-- of the spot and it has the same kind, or its heading is within GLYPH_ESCAPE_SAME_DEG of the older walk's (so a lane
-- point a little farther along the same way is another walk: "try the other lane direction or a lane point a little
-- further").
LaneTowerRules.GLYPH_ESCAPE_SAME_DEG = 10
LaneTowerRules.GLYPH_ESCAPE_SAME_NEAR = 200
function LaneTowerRules.GlyphEscapeTried(tried, ax, ay, gx, gy, kind)
	if type(tried) ~= "table" then
		return false
	end
	local hx, hy = LaneTowerRules.GlyphEscapeHeading(ax, ay, gx, gy)
	local minCos = math.cos(math.rad(LaneTowerRules.GLYPH_ESCAPE_SAME_DEG))
	local near = LaneTowerRules.GLYPH_ESCAPE_SAME_NEAR
	for _, walk in ipairs(tried) do
		if type(walk) == "table" and (walk.x - ax) ^ 2 + (walk.y - ay) ^ 2 <= near * near then
			if walk.kind ~= nil then
				if walk.kind == kind then
					return true
				end
			elseif type(walk.dx) == "number" and hx ~= nil and walk.dx * hx + walk.dy * hy >= minCos then
				return true
			end
		end
	end
	return false
end
-- The escape pick (#297 Q52): walkOf(candidate) says how its straight walk looks, "clear" (passable and no tree on
-- it), "trees" (passable, a tree near the line), "level" (passable, but the goal is on another height level: the way
-- there may run round a cliff edge, game 120 at the Dire mid T3) or "blocked" (not passable). The first clear
-- candidate not tried yet, in the list's order; else the first untried "trees" or "level" one; else the first untried
-- blocked one (a direct move: inside the reach the bot never holds its spot). walkOf runs lazily, in order, and stops at the first clear one. Returns the
-- candidate, its walk and its index, or nil when every candidate was tried.
function LaneTowerRules.GlyphEscapePick(candidates, tried, ax, ay, walkOf)
	local firstTrees, treesWalk, firstBlocked = nil, nil, nil
	for i, candidate in ipairs(candidates or {}) do
		if not LaneTowerRules.GlyphEscapeTried(tried, ax, ay, candidate.x, candidate.y, candidate.kind) then
			local walk = type(walkOf) == "function" and walkOf(candidate) or "blocked"
			local second = walk == "trees" or walk == "level"
			if walk == "clear" then
				return candidate, walk, i
			elseif second and firstTrees == nil then
				firstTrees, treesWalk = i, walk
			elseif not second and firstBlocked == nil then
				firstBlocked = i
			end
		end
	end
	if firstTrees ~= nil then
		return candidates[firstTrees], treesWalk, firstTrees
	end
	if firstBlocked ~= nil then
		return candidates[firstBlocked], "blocked", firstBlocked
	end
	return nil
end
-- The straight step out (decision D10b, maintainer 2027-01-02: he delegated the open questions and said to apply the
-- default answers). It bends his 2026-12-29 "go forward or back, never aside of the lane" for one case only: inside
-- the reach, every lane candidate's walk is blocked (GlyphEscapePick gave "blocked"), and the reach's edge is within
-- GLYPH_STRAIGHT_EDGE straight out on a clear walk. Then the bot steps straight away from the tower, off the lane, to
-- GlyphStraightPoint. Game 407 t=4642: Luna stood 117 inside the edge, both lane walks blocked, and walked about 190
-- nearer the tower instead. The 200 is the decision's number, not game data.
LaneTowerRules.GLYPH_STRAIGHT_EDGE = 200
-- The straight step's goal as an offset from the tower: straight out through the bot, EXIT_MARGIN past the reach (a
-- walk of at most GLYPH_STRAIGHT_EDGE + EXIT_MARGIN). (ax, ay): tower -> bot. nil when the bot is on the centre.
function LaneTowerRules.GlyphStraightPoint(ax, ay, reach)
	local d = math.sqrt((ax or 0) ^ 2 + (ay or 0) ^ 2)
	if d < 1e-6 or type(reach) ~= "number" then
		return nil
	end
	local r = reach + LaneTowerRules.EXIT_MARGIN
	return ax * r / d, ay * r / d
end
-- Whether to take the straight step (D10b). laneWalk: the escape pick's walk; tried: the straight walk stalled from
-- this spot already (GlyphEscapeTried, kind "straight"); fountainOk: it does not end nearer the enemy fountain (the
-- 2026-12-12 rule still holds, for a forward bot past the tower too: the 12-29 forward exception is for a lane walk);
-- straightWalk: its walk ("clear" | "trees" | "level" | "blocked"), or a function that reads it (called last, only
-- when everything else holds). Returns true,
-- "taken" or false and why: nil (not the case: a lane walk that is not blocked, or past the reach), "far" (the edge is
-- more than GLYPH_STRAIGHT_EDGE away), "tried", "fountain", "unclear" (the straight walk is not clear).
function LaneTowerRules.GlyphStraightOut(laneWalk, dist, reach, tried, fountainOk, straightWalk)
	if laneWalk ~= "blocked" or type(dist) ~= "number" or type(reach) ~= "number" or dist > reach then
		return false, nil
	end
	if reach - dist > LaneTowerRules.GLYPH_STRAIGHT_EDGE then
		return false, "far"
	end
	if tried == true then
		return false, "tried"
	end
	if fountainOk ~= true then
		return false, "fountain"
	end
	local walk = straightWalk
	if type(walk) == "function" then
		walk = walk()
	end
	if walk ~= "clear" then
		return false, "unclear"
	end
	return true, "taken"
end
-- A walk-out holds its spot (pick=stay) only when the bot is already past the reach (#297 Q52). Inside it the
-- escape pick moves it instead.
function LaneTowerRules.GlyphStayOk(dist, reach)
	return type(dist) == "number" and type(reach) == "number" and dist > reach
end
-- A walk-out re-paths (glyph-leave-repath, dip or stalled) at most once per GLYPH_REPATH_SECS (game 110 t=551-552:
-- Dark Willow why=dip n=2 then why=stalled n=3 a second apart; Death Prophet and Viper several in one second).
LaneTowerRules.GLYPH_REPATH_SECS = 1.0
function LaneTowerRules.GlyphHoldRepathDue(lastAt, now)
	if type(now) ~= "number" then
		return false
	end
	return type(lastAt) ~= "number" or now - lastAt >= LaneTowerRules.GLYPH_REPATH_SECS
end
-- How far an Onslaught charge may carry Primal Beast (#297 item 28). Game files (npc_dota_hero_primal_beast.txt,
-- 2026-12-11): max_distance 2000, chargeup_time 2.2, max_charge_time 1.7, charge_speed 1200; tooltip "The longer the
-- charge duration, the farther Primal Beast's momentum will carry him" and he "runs in the chosen direction". How the
-- distance follows the charge time is not in the files (unverified): the cast code sets the charge time from the
-- target's distance out of chargeup_time, so if max_distance is reached at max_charge_time the charge runs past the
-- target. The longer of the two, never more than max_distance.
function LaneTowerRules.ChargeLength(targetDist, chargeTime, maxDistance, maxChargeTime)
	local len = type(targetDist) == "number" and targetDist or 0
	if
		type(chargeTime) == "number"
		and type(maxChargeTime) == "number"
		and maxChargeTime > 0
		and type(maxDistance) == "number"
	then
		len = math.max(len, maxDistance * math.min(1, chargeTime / maxChargeTime))
	end
	if type(maxDistance) == "number" and maxDistance > 0 then
		len = math.min(len, maxDistance)
	end
	return len
end
-- An Onslaught line into a Glyphed enemy tower (#297 item 28: game 240 t=4460 and game 215 t=4432, the engage charge
-- started during the Glyph and carried Primal Beast from 1513 to 810 and from 948 to 498 of the tower, reach 868).
-- (ax, ay): tower -> bot, (gx, gy): tower -> the charge's end. The zone is the reach plus CHARGE_REACH_PAD, because
-- the charge is steered at the target on every think. Returns why it is refused ("glyph-end": the line ends in the
-- zone, "glyph-through": it runs through it) or nil, and the line's closest distance to the tower. A line that never
-- comes more than CHARGE_CLOSER_PAD closer to the tower than the bot is now (sideways, or the way out from under it)
-- is never refused.
LaneTowerRules.CHARGE_REACH_PAD = LaneTowerRules.EXIT_MARGIN
LaneTowerRules.CHARGE_CLOSER_PAD = 50
function LaneTowerRules.GlyphChargeBlock(ax, ay, gx, gy, reach)
	ax, ay, gx, gy = ax or 0, ay or 0, gx or 0, gy or 0
	local _, lineDist = LaneTowerRules.GlyphWalkExit(ax, ay, gx, gy, nil)
	if type(reach) ~= "number" then
		return nil, lineDist
	end
	local zone = reach + LaneTowerRules.CHARGE_REACH_PAD
	local startDist = math.sqrt(ax * ax + ay * ay)
	if lineDist > zone or lineDist >= startDist - LaneTowerRules.CHARGE_CLOSER_PAD then
		return nil, lineDist
	end
	if gx * gx + gy * gy <= zone * zone then
		return "glyph-end", lineDist
	end
	return "glyph-through", lineDist
end
-- The retreat's tower hold (bot._towerChaseHold, mode_retreat_generic.lua: the chase stopped at an enemy tower, for
-- DiveRules.HOLD_SECONDS) still runs for this tower (goodnight 2027-01-02, decision D5, #657 item 2): an engage
-- Onslaught whose line ends in or runs through its reach is refused. Keyed on the hold's timer, not on the bot being
-- inside: game 332 t=950, the hold's walk had ended (tower-hold-walk-end why=out) and only the timer ran (left=8.8 at
-- t=948), when the charge at Techies carried Primal Beast from 1145 to 514 of the Radiant top T1. A paused hold or
-- one in its finish (the tower hit that finishes it) does not count. name: the tower's unit name (the retreat matches
-- its hold by name).
function LaneTowerRules.TowerHoldOn(hold, tower, now, name)
	return type(hold) == "table"
		and tower ~= nil
		and (hold.tower == tower or name ~= nil and hold.name == name)
		and type(hold.untilTime) == "number"
		and type(now) == "number"
		and now < hold.untilTime
		and not hold.paused
		and not hold.finish
end
-- A walk-out that dipped stands at its fixed goal once it is there (within GLYPH_GOAL_NEAR): no stall check, which
-- would read standing still as a stall and send the goal 300 farther every second.
LaneTowerRules.GLYPH_GOAL_NEAR = 100
function LaneTowerRules.GlyphHoldAtGoal(dipped, goalDist)
	return dipped == true and type(goalDist) == "number" and goalDist <= LaneTowerRules.GLYPH_GOAL_NEAR
end

-- A walk-out that gains nothing (#12 game 104 t=949-952, Death Prophet: glyph-leave hold at 725 of 868 for 3 s in
-- retreat mode, her position unchanged, dead at hp 0.07 with no enemy hero near). progress: one table per hold.
-- Stalled when the bot got less than GLYPH_STALL_GAIN farther from the tower in GLYPH_STALL_SECS; a gap between
-- checks of more than twice that (a stun, a mode that kept the think) starts a new window. True once per window.
LaneTowerRules.GLYPH_STALL_SECS = 1.0
LaneTowerRules.GLYPH_STALL_GAIN = 50
function LaneTowerRules.GlyphHoldStalled(progress, dist, now)
	if type(progress) ~= "table" or type(dist) ~= "number" or type(now) ~= "number" then
		return false
	end
	if progress.at == nil or now - (progress.seen or progress.at) > 2 * LaneTowerRules.GLYPH_STALL_SECS then
		progress.at, progress.dist, progress.seen = now, dist, now
		return false
	end
	progress.seen = now
	if now - progress.at < LaneTowerRules.GLYPH_STALL_SECS then
		return false
	end
	local gained = dist - progress.dist
	progress.at, progress.dist = now, dist
	return gained < LaneTowerRules.GLYPH_STALL_GAIN
end

-- How the hold walks after `stalls` stalled windows: "path" (a pathed move to the stand-off spot), "away" after the
-- first (a pathed move to a spot straight away from the tower), "direct" from the second (a move straight away with
-- no path: the pathed walk stood still twice).
function LaneTowerRules.GlyphHoldMove(stalls)
	stalls = stalls or 0
	if stalls >= 2 then
		return "direct"
	end
	if stalls >= 1 then
		return "away"
	end
	return "path"
end

-- The stalls a new walk-out starts with, from the push's Glyph wait on the same tower (#87's push.lua bot._glyphWait,
-- read only when it is there): its exit stalled (exit.stalled) and it re-pathed `repaths` times (stalls and tower
-- hits together). Game 104 t=947-949, Death Prophet: push repaths n=1 stalled, n=2 tower-hit, n=3 stalled at 725, then
-- the retreat's walk-out started from scratch. Stalled with 2+ repaths: 2 (a direct move at once); stalled: 1.
function LaneTowerRules.GlyphHoldSeed(pushStalled, pushRepaths)
	if pushStalled ~= true then
		return 0
	end
	if (pushRepaths or 0) >= 2 then
		return 2
	end
	return 1
end

-- Push mode walks out with its own code, so a push ends the walk-out hold, except under GLYPH_HOLD_PUSH_HP (#12 game
-- 104 t=947, Earth Spirit: glyph-leave-end why=push at hp 0.29 after 1 s, still at 401 of 868 under the multishot;
-- the push's low-hp wait kept him there and he died at t=950). Game 111: also keep while the walk-out has never been
-- past the reach (maxDist <= reach; Earth Spirit t=2698 maxDist=706), and while a latched walk-out is under its peak
-- (Earth Spirit t=1154 ended why=push at dist=813 after latch, refall=152; Huskar/Zuus/Sniper refall 76-634).
LaneTowerRules.GLYPH_HOLD_PUSH_HP = 0.4
function LaneTowerRules.GlyphHoldKeepInPush(hp, maxDist, reach, underPeak, dipped)
	if not LaneTowerRules.GlyphHoldClear(maxDist, reach) then
		return true
	end
	if dipped == true and underPeak == true then
		return true
	end
	return type(hp) == "number" and hp < LaneTowerRules.GLYPH_HOLD_PUSH_HP
end

-- Outside push mode, under a Glyphed tower (#12, game 092: the deflect skip runs in every mode, and the walk-out
-- lived only in push, so heroes in attack mode stood in the multishot and died).
--   inPush          a push-tower mode; that mode walks out on its own
--   botInZone       the bot is inside the tower's reach plus EXIT_MARGIN
--   targetInReach   the unit the bot is attacking stands inside the tower's attack reach
--   targetDiesFirst that unit's time to die is shorter than the bot's under the tower
-- Returns "leave" (walk out, and do not attack a unit inside), "finish" (keep the attack) or nil.
function LaneTowerRules.GlyphLeave(inPush, botInZone, targetInReach, targetDiesFirst)
	if inPush then
		return nil
	end
	if targetInReach and targetDiesFirst then
		return "finish"
	end
	if botInZone or targetInReach then
		return "leave"
	end
	return nil
end

-- The aggro pull's bait: the nearest enemy hero within BAIT_NEAR of the bot, else nil (no pull). dists: distances in
-- list order. A far bait is not used any more: game 109, 0 of 7 pulls on a bait 7000-15000 away turned a creep
-- ([SHy-AGGRO] pull-result switched=0).
function LaneTowerRules.PickBait(dists)
	local best, bestDist = nil, math.huge
	for i, dist in ipairs(dists or {}) do
		if dist <= LaneTowerRules.BAIT_NEAR and dist < bestDist then
			best, bestDist = i, dist
		end
	end
	return best
end

-- Is an enemy lane creep close enough to be pulled? Within its own acquisition range (AGGRO_ACQUIRE: melee 500,
-- ranged 600, siege 800) less PULL_RANGE_PAD, so a creep at the edge, or one stepping away, is not counted. Game 109:
-- 3 of 24 pulls turned a creep while every creep within 500 counted alike, ranged or not; pull-result's dists= shows
-- whether range was the reason.
LaneTowerRules.PULL_RANGE_PAD = 50
function LaneTowerRules.InPullRange(kind, dist)
	return (dist or math.huge) <= LaneTowerRules.AggroAcquire(kind) - LaneTowerRules.PULL_RANGE_PAD
end

-- Short-range laning (#71, games 099 / 101 / 108): Spirit Breaker (melee pos 4) and Huskar (AttackRange 400, datafeed
-- hero_id=59) stood at Sniper's ~550 range, walked in late for last hits and denies, and never pulled creep aggro
-- because those tricks were gated to melee cores only (IsCoreRole and attackRange < 326). Melee matches the laning
-- split (LaneHarassRules.RANGED_ABOVE = 326). Short-range covers Huskar and other sub-Sniper ranges without pulling
-- true ranged laners (Viper 575, Sniper 550) into the wave.
LaneTowerRules.MELEE_RANGE = 326
LaneTowerRules.SHORT_RANGE = 425
LaneTowerRules.CLOSE_STANDOFF = 300
LaneTowerRules.STANDOFF_HP = 0.45
LaneTowerRules.PULL_HP = 0.6

function LaneTowerRules.IsMelee(attackRange)
	return (attackRange or 0) <= LaneTowerRules.MELEE_RANGE
end

function LaneTowerRules.IsShortRange(attackRange)
	return (attackRange or 0) <= LaneTowerRules.SHORT_RANGE
end

-- Closer stand-off (300 from the front): any short-range laner (core or support) above STANDOFF_HP when an enemy
-- laner outranges it. Returns true when LaneStandOff should cap at CLOSE_STANDOFF.
function LaneTowerRules.CloseStandOff(attackRange, hp, furthestEnemyRange)
	if (hp or 0) < LaneTowerRules.STANDOFF_HP then
		return false
	end
	if not LaneTowerRules.IsShortRange(attackRange) then
		return false
	end
	return (furthestEnemyRange or 0) > (attackRange or 0)
end

-- Wait at a soon-to-die enemy creep instead of behind the wave. Same short-range set; no creep aggro on the bot.
function LaneTowerRules.CreepWaitSpot(attackRange, hp, creepAggroUnsafe)
	if creepAggroUnsafe then
		return false
	end
	if (hp or 0) < LaneTowerRules.STANDOFF_HP then
		return false
	end
	return LaneTowerRules.IsShortRange(attackRange)
end

-- Intentional creep-aggro pull: A-click a visible enemy hero so nearby lane creeps turn on us, then step back.
-- Returns "farm" (melee, any role), "outranged" (short-range and an enemy outranges us), or nil (do not pull).
function LaneTowerRules.AggroPullWhy(attackRange, hp, furthestEnemyRange)
	if (hp or 0) < LaneTowerRules.PULL_HP then
		return nil
	end
	if LaneTowerRules.IsMelee(attackRange) then
		return "farm"
	end
	if LaneTowerRules.IsShortRange(attackRange) and (furthestEnemyRange or 0) > (attackRange or 0) then
		return "outranged"
	end
	return nil
end

-- Drop creep aggro (#71, game 100 4:00-4:26: Dark Willow stood in laning mode while Dire's lane creeps took her from
-- 98% to 25% HP; no laning line printed and retreat came only at 25%). While enemy lane creeps hit the bot
-- (RoamRules.CreepAggroWhy: 2+ on it, or one taking more than 15% of its HP in 3s), the laning Think steps it out of
-- their acquisition range for AGGRO_STEP_TIME seconds, then the wait spot brings it back.
-- Acquisition ranges, game data: scripts/npc/npc_units.txt in pak01_dir.vpk (7.42), "AttackAcquisitionRange": every
-- melee and flagbearer lane creep 500, every ranged lane creep 600, the siege creeps (npc_dota_goodguys_siege /
-- npc_dota_badguys_siege) 800. Lane creeps move at 325 (same file), about a hero's speed: whether a creep keeps chasing
-- a target that leaves its acquisition range is unverified; the end line (attackers= after the step) measures it.
LaneTowerRules.AGGRO_ACQUIRE = { melee = 500, flag = 500, ranged = 600, siege = 800 }
-- The step spot lies this far past every attacker's acquisition range.
LaneTowerRules.AGGRO_CLEAR_PAD = 50
-- Step length bounds and increment (the spot is a destination: the step itself ends after AGGRO_STEP_TIME).
LaneTowerRules.AGGRO_STEP_MIN = 250
LaneTowerRules.AGGRO_STEP_MAX = 900
LaneTowerRules.AGGRO_STEP_INC = 50
LaneTowerRules.AGGRO_STEP_TIME = 2
-- A spot is safe when it is more than this past every enemy hero's attack range and every enemy tower's reach.
LaneTowerRules.AGGRO_HAZARD_PAD = 100
-- A direction "closes on the attackers" when the cosine between it and the way to their centre is above this (about
-- 78 degrees or less): a step across the lane, perpendicular to them, does not count.
LaneTowerRules.AGGRO_CLOSING_COS = 0.2

-- Acquisition range of a lane creep kind (LastHitRules.CreepKind); unknown kinds count as ranged.
function LaneTowerRules.AggroAcquire(kind)
	return LaneTowerRules.AGGRO_ACQUIRE[kind] or LaneTowerRules.AGGRO_ACQUIRE.ranged
end

local function dist2(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

local function unit(x, y)
	local len = math.sqrt(x * x + y * y)
	if len < 1e-6 then
		return nil
	end
	return x / len, y / len
end

local function rotate(x, y, degrees)
	local r = math.rad(degrees)
	local c, s = math.cos(r), math.sin(r)
	return x * c - y * s, x * s + y * c
end

-- Where the bot steps to drop creep aggro. All positions are plain { x, y } tables.
--   bot        the bot's position
--   home       where "back" is: our lane T1 when it is still behind the bot, else our fountain
--   attackers  { x, y, acquire } for each enemy lane creep hitting the bot (acquire: AggroAcquire(kind))
--   hazards    { x, y, range } for each enemy hero (range: his attack range) and enemy tower (range: its reach)
-- Candidates, in preference order: toward home ("tower"), straight away from the attackers ("away"), and home turned
-- 45 and 90 degrees either way ("tower+45", "tower-45", "tower+90", "tower-90"). Along each, the step is the shortest
-- (AGGRO_STEP_MIN..MAX) that puts the spot AGGRO_CLEAR_PAD past every attacker's acquisition range ("cleared"), else
-- AGGRO_STEP_MAX. A spot is "safe" when every hazard is more than AGGRO_HAZARD_PAD past its range. A direction that
-- closes on the attackers (toward their centre: creeps on our side of the bot) would walk through them, so it comes
-- after every direction that does not. Picked, in that order: safe and cleared, else safe, else the one farthest past
-- the hazards' ranges (no safer direction exists).
-- Returns { x, y, to, step, cleared, safe, gap, closing, lane } (gap: smallest distance minus range over the hazards,
-- nil: none; lane: see laneOnly), or nil when no direction can be worked out (no home, no attackers).
-- laneOnly (#386, maintainer live game on build 7132d75: "dazzle is chased by enemy creep wave and followed him into the jungle"):
-- home is a point back along the bot's lane and only "tower" and "tower+-45" are tried, never "away" or "tower+-90",
-- which lead off the lane (Dazzle at t=422-424: creep-aggro-step to=away twice, then he stood at -4632,2955, off the
-- top lane toward mid). lane= "lane" when such a step was picked; "closing" when every lane direction walks into the
-- creeps (they are between the bot and home, e.g. it was chased off the lane): then the whole set is tried as
-- without laneOnly ("unsafe" likewise when no lane direction is safe from the hazards); nil without laneOnly.
-- pickStepSpot: the step along the first of the candidate directions in that order (AggroStepSpot below).
local function pickStepSpot(bot, attackers, hazards, candidates, awayX, awayY)
	local options = {}
	for _, dir in ipairs(candidates) do
		local step, cleared = LaneTowerRules.AGGRO_STEP_MAX, false
		local s = LaneTowerRules.AGGRO_STEP_MIN
		while s <= LaneTowerRules.AGGRO_STEP_MAX do
			local sx, sy = bot.x + dir.x * s, bot.y + dir.y * s
			local clear = true
			for _, attacker in ipairs(attackers) do
				local need = (attacker.acquire or LaneTowerRules.AggroAcquire(nil)) + LaneTowerRules.AGGRO_CLEAR_PAD
				if dist2(sx, sy, attacker.x, attacker.y) < need then
					clear = false
					break
				end
			end
			if clear then
				step, cleared = s, true
				break
			end
			s = s + LaneTowerRules.AGGRO_STEP_INC
		end
		local sx, sy = bot.x + dir.x * step, bot.y + dir.y * step
		local gap = nil
		for _, hazard in ipairs(hazards or {}) do
			local g = dist2(sx, sy, hazard.x, hazard.y) - (hazard.range or 0)
			if gap == nil or g < gap then
				gap = g
			end
		end
		options[#options + 1] = {
			x = sx,
			y = sy,
			to = dir.to,
			step = step,
			cleared = cleared,
			safe = gap == nil or gap > LaneTowerRules.AGGRO_HAZARD_PAD,
			gap = gap,
			closing = awayX ~= nil and -(dir.x * awayX + dir.y * awayY) > LaneTowerRules.AGGRO_CLOSING_COS,
		}
	end
	for _, closing in ipairs({ false, true }) do
		for _, option in ipairs(options) do
			if option.closing == closing and option.safe and option.cleared then
				return option
			end
		end
		for _, option in ipairs(options) do
			if option.closing == closing and option.safe then
				return option
			end
		end
	end
	local best = nil
	for _, closing in ipairs({ false, true }) do
		for _, option in ipairs(options) do
			if option.closing == closing and (best == nil or (option.gap or math.huge) > (best.gap or math.huge)) then
				best = option
			end
		end
		if best ~= nil then
			return best
		end
	end
	return options[1]
end

local LANE_ONLY_DIRS = { tower = true, ["tower+45"] = true, ["tower-45"] = true }

function LaneTowerRules.AggroStepSpot(bot, home, attackers, hazards, laneOnly)
	if bot == nil or home == nil or attackers == nil or #attackers == 0 then
		return nil
	end
	local candidates = {}
	local hx, hy = unit(home.x - bot.x, home.y - bot.y)
	local ax, ay = 0, 0
	for _, attacker in ipairs(attackers) do
		ax, ay = ax + attacker.x, ay + attacker.y
	end
	local awayX, awayY = unit(bot.x - ax / #attackers, bot.y - ay / #attackers)
	if hx ~= nil then
		candidates[#candidates + 1] = { to = "tower", x = hx, y = hy }
	end
	if awayX ~= nil then
		candidates[#candidates + 1] = { to = "away", x = awayX, y = awayY }
	end
	if hx ~= nil then
		local px, py = rotate(hx, hy, 45)
		candidates[#candidates + 1] = { to = "tower+45", x = px, y = py }
		local mx, my = rotate(hx, hy, -45)
		candidates[#candidates + 1] = { to = "tower-45", x = mx, y = my }
		local qx, qy = rotate(hx, hy, 90)
		candidates[#candidates + 1] = { to = "tower+90", x = qx, y = qy }
		local nx, ny = rotate(hx, hy, -90)
		candidates[#candidates + 1] = { to = "tower-90", x = nx, y = ny }
	end
	if #candidates == 0 then
		return nil
	end
	if laneOnly then
		local along = {}
		for _, dir in ipairs(candidates) do
			if LANE_ONLY_DIRS[dir.to] then
				along[#along + 1] = dir
			end
		end
		if #along > 0 then
			local spot = pickStepSpot(bot, attackers, hazards, along, awayX, awayY)
			if not spot.closing and spot.safe then
				spot.lane = "lane"
				return spot
			end
			local fallback = pickStepSpot(bot, attackers, hazards, candidates, awayX, awayY)
			fallback.lane = spot.closing and "closing" or "unsafe"
			return fallback
		end
	end
	return pickStepSpot(bot, attackers, hazards, candidates, awayX, awayY)
end

-- Should the laning Think start a creep-aggro step this think?
--   why          RoamRules.CreepAggroWhy for this frame ("attackers" / "damage" / nil)
--   deliberate   the bot took the aggro on purpose and already steps back on its own (harass-and-reset, aggro pull)
function LaneTowerRules.AggroStepStart(why, deliberate)
	return why ~= nil and not deliberate
end

-- Cores step less (game 101, #223 item 14): Templar Assassin made 18 creep-aggro-steps in 10 minutes, several at HP
-- 0.91-0.95 and one every 2s at t=269-273 and t=462-473, and had 17 last hits at 10:00 (35-37 in games before the
-- step); Death Prophet 11 steps, 21 last hits. A pos 1-3 bot now steps only
--   - under AGGRO_CORE_HP, or when AGGRO_CORE_ATTACKERS or more lane creeps hit it, or when the creeps took
--     AGGRO_CORE_LOSS of its max HP in the last AGGRO_LOSS_WINDOW s (at any HP);
--   - AGGRO_STEP_GAP s or more after its last step started;
--   - not while its last-hit swing is about to go out (lastHitIn = 0: a wind-up running or a release decided, once
--     per creep, AggroLhGrace).
-- Game 102 (7:28-7:38): Sniper stood about 10s under the Dire wave, 0.97 to 0.83 HP: the 75% gate skipped the step
-- with 4 creeps on him (why=hp at 0.97, loss 0.03), and a hold after a cancelled swing read as "a last hit due"
-- (why=last-hit lhIn=0.0). So 3+ creeps or 5% in 3s now step at any HP, and a hold is no longer a due hit.
-- Supports (pos 4-5) keep the plain rule (Dark Willow in game 100 lost 98% to 25% to creeps with no step).
LaneTowerRules.AGGRO_CORE_HP = 0.75
LaneTowerRules.AGGRO_CORE_LOSS = 0.05
LaneTowerRules.AGGRO_CORE_ATTACKERS = 3
LaneTowerRules.AGGRO_LOSS_WINDOW = 3
LaneTowerRules.AGGRO_STEP_GAP = 6
LaneTowerRules.AGGRO_LH_DUE = 1
-- Game 103 (#223 item 21, 3:48-3:55): Templar Assassin stood in the wave with 2 creeps on her and no attack for 11.7s
-- (cancel since=11.67) while the gate skipped the step (why=hp at 1.00 and 0.96, loss 0.04). A core that is not
-- attacking gains nothing by staying: with AGGRO_IDLE_ATTACKERS or more creeps on it and no attack for
-- AGGRO_IDLE_SECONDS, it steps at any HP. The AGGRO_STEP_GAP and a last-hit swing going out still hold it (a step
-- is itself time without an attack: without the gap it would step again at once, the game 101 pattern).
LaneTowerRules.AGGRO_IDLE_ATTACKERS = 1
LaneTowerRules.AGGRO_IDLE_SECONDS = 5
-- Sparring game vs mudbot (build 499d4dd, #386, 6:25-6:59): Sniper went from 0.98 to 0.50 HP to enemy lane creeps in
-- 27 s. Each 2 s step ended with 1-3 creeps still on him (creep-aggro-end attackers=1..3), then the gap held the next
-- step for 4 s (creep-aggro-skip why=gap since=2.1 idle=2.6 .. since=2.1 idle=15.9) while the wait spot walked him back
-- into the wave. The gap is there for a core that farms between steps (game 101); one that has not attacked since its
-- last step started (sinceAttack >= sinceStep) or that was hitting back (hitBack) gains nothing from it, so the gap no
-- longer holds it.
-- s: { pos, hp (ratio), loss (share of max HP lost to creeps in the window), attackers (enemy lane creeps hitting
-- it), sinceStep (seconds since the last step started, nil: none), lastHitIn (seconds until a due last hit, nil:
-- none), sinceAttack (seconds since its last attack went out, nil: unknown), hitBack (it hit back at the creeps since
-- its last step, AggroHitBack), supportFarm (a support alone in the lane plays it like a core, #386:
-- lane_creep_wave_rules.lua SupportFarm) }. Returns true (and "idle" when the idle rule let it through), or false and
-- why ("hp" | "gap" | "last-hit").
function LaneTowerRules.AggroStepCoreGate(s)
	if (s.pos or 5) > 3 and not s.supportFarm then
		return true
	end
	local idle = (s.attackers or 0) >= LaneTowerRules.AGGRO_IDLE_ATTACKERS
		and (s.sinceAttack or 0) >= LaneTowerRules.AGGRO_IDLE_SECONDS
	if
		not idle
		and (s.hp or 1) >= LaneTowerRules.AGGRO_CORE_HP
		and (s.loss or 0) < LaneTowerRules.AGGRO_CORE_LOSS
		and (s.attackers or 0) < LaneTowerRules.AGGRO_CORE_ATTACKERS
	then
		return false, "hp"
	end
	if s.sinceStep ~= nil and s.sinceStep < LaneTowerRules.AGGRO_STEP_GAP then
		local idleSinceStep = s.sinceAttack ~= nil and s.sinceAttack >= s.sinceStep
		if not idleSinceStep and not s.hitBack then
			return false, "gap"
		end
	end
	if s.lastHitIn ~= nil and s.lastHitIn <= LaneTowerRules.AGGRO_LH_DUE then
		return false, "last-hit"
	end
	if idle then
		return true, "idle"
	end
	return true
end

-- The last-hit exemption, once per creep (game 102, #223): a core's step waits for its own last-hit swing only while
-- that swing is really going out (a wind-up running or its release decided, never a hold after a cancel), and only
-- for the first swing on a creep: the timing cancelled the same last hit again and again for 10s (since=10.20 why=
-- survives) and every swing would have kept him in the wave. grace: the memory of earlier answers (creep -> the first
-- exempted swing's id, size = entries; nil at first), one entry per creep so two creeps taking turns do not reset
-- each other; it starts over after AGGRO_GRACE_KEEP creeps. creep: the creep of the swing going out now (nil: none);
-- swing: that swing's id (its wind-up start). Returns exempt, the grace to keep.
LaneTowerRules.AGGRO_GRACE_KEEP = 16
function LaneTowerRules.AggroLhGrace(grace, creep, swing)
	grace = grace or { size = 0 }
	if creep == nil then
		return false, grace
	end
	local first = grace[creep]
	if first == nil then
		if grace.size >= LaneTowerRules.AGGRO_GRACE_KEEP then
			grace = { size = 0 }
		end
		grace[creep] = swing
		grace.size = grace.size + 1
		return true, grace
	end
	return first == swing, grace
end

-- Keep stepping while the creeps still hit (#386, sparring game: 6 of Sniper's step ends had attackers=1-3). A step
-- whose AGGRO_STEP_TIME is up goes on, from a spot worked out again, while a creep's attack target is still the bot, up
-- to AGGRO_STEP_MAX_TIME s in all (the API side cuts the last part at that; then it ends, and the gate above lets the
-- next one start at once while he stays idle). No part shorter than AGGRO_STEP_MIN_PART s is added.
-- onBot: enemy lane creeps whose attack target is the bot; secs: seconds since this step started.
LaneTowerRules.AGGRO_STEP_MAX_TIME = 6
LaneTowerRules.AGGRO_STEP_MIN_PART = 0.5
function LaneTowerRules.AggroStepExtend(onBot, secs)
	return (onBot or 0) > 0 and (secs or 0) + LaneTowerRules.AGGRO_STEP_MIN_PART <= LaneTowerRules.AGGRO_STEP_MAX_TIME
end

-- Hit back (#386, maintainer in the sparring game: Sniper stood "being hit by enemy creeps ... no hitting or kiting"):
-- a core (pos 1-3) that 2+ enemy lane creeps hit with no enemy hero set to punish (lane_free_wave_rules.lua HERO_PAD:
-- none within his attack range + 300) attacks the creep on it with the lowest HP instead of standing idle or walking
-- away from the farm. Not under AGGRO_HITBACK_HP (then it steps), and with 3+ creeps on it only when that creep dies
-- within AGGRO_HITBACK_HITS of its hits (3 creeps take ~5% of a laner's HP a second; a step drops them faster).
-- s: { pos, hp (ratio), attackers (enemy lane creeps hitting it), heroNear (an enemy hero set to punish), lowestHits
-- (the lowest-HP creep on it within the bot's reach, in the bot's hits; nil: none in reach) }. Returns ok, why
-- ("support" | "few" | "hero" | "hp" | "reach" | "many").
LaneTowerRules.AGGRO_HITBACK_HP = 0.6
LaneTowerRules.AGGRO_HITBACK_MIN = 2
LaneTowerRules.AGGRO_HITBACK_HITS = 2
function LaneTowerRules.AggroHitBack(s)
	if (s.pos or 5) > 3 then
		return false, "support"
	end
	if (s.attackers or 0) < LaneTowerRules.AGGRO_HITBACK_MIN then
		return false, "few"
	end
	if s.heroNear then
		return false, "hero"
	end
	if (s.hp or 0) < LaneTowerRules.AGGRO_HITBACK_HP then
		return false, "hp"
	end
	if s.lowestHits == nil then
		return false, "reach"
	end
	if s.attackers > LaneTowerRules.AGGRO_HITBACK_MIN and s.lowestHits > LaneTowerRules.AGGRO_HITBACK_HITS then
		return false, "many"
	end
	return true
end

-- The creeps' share of max HP taken in the last AGGRO_LOSS_WINDOW s: samples { t, hp } oldest first, the newest now;
-- the highest HP in the window minus the HP now, over maxHp (0 when it rose).
function LaneTowerRules.AggroLoss(samples, now, maxHp)
	local last = samples[#samples]
	if last == nil then
		return 0
	end
	local top = last.hp
	for _, sample in ipairs(samples) do
		if now - sample.t <= LaneTowerRules.AGGRO_LOSS_WINDOW and sample.hp > top then
			top = sample.hp
		end
	end
	return math.max(0, top - last.hp) / math.max(1, maxHp or 1)
end

-- Two decisions that a Glyph walk-out lets have the bot (#297; maintainer, 2026-12-28: "i accept the defaults with
-- fable addition"). The default was "Let the dive and the Tether go. Each is its own decision with its own checks: the
-- dive is a kill on a 19 HP hero, and the Tether is a save."
-- - "dive": a tower dive runs at the walk-out's tower (tower_dive.lua act=go, bot._towerDive). Game 278 t=1595: Sniper
--   `tower-dive act=go why=tank` on a Puck with 19 HP under the Dire mid T2 while his walk-out held (934 -> 420); Puck died.
-- - "tether": Io holds a Tether (modifier_wisp_tether). Game 298 t=823: `tether-up why=save ally=invoker dist=1313`
--   (a cast from 700 or more pulls Io to 300 from the ally, wisp_tether latch_distance) took Io 929 -> 166 from the
--   Dire mid T1 while the walk-out ordered him out.
-- The Tether yield holds only while the tethered ally stays in the tower's reach and does not walk out of the Glyph
-- itself (game 314 t=2253: Io `walkout-yield why=tether dist=716 with=invoker` while Invoker walked out, glyph-leave
-- 876 -> 994; Io stayed at 716-850 under the tower's hits, hp 0.89 -> 0.68, and died at t=2262). Then the walk-out goes
-- on, and the second return names why the yield ended: "ally-leaves" (the ally's own walk-out at this Glyph,
-- LaneTowerRules.GlyphAllyLeaves) or "ally-out" (the ally past the reach). Once ended it stays ended for that Glyph
-- (stopped: the reason latched for it), so an ally at the reach's edge (876 against 868) does not flip Io think by think.
-- An ally that cannot be read (allyDist nil: an escape Tether on a creep, hero_wisp.lua) keeps the yield.
-- diveTower: the short name ("badguys_tower2_mid") of the tower the running dive is at, or nil. holdTower: the walk-out's
-- tower, by the same name. tethered: Io's Tether is up. allyLeaves: the tethered ally walks out of this Glyph. allyDist:
-- the ally's distance to the tower, reach: the tower's reach. Returns "dive", "tether" or nil (the walk-out goes on),
-- then the end reason when a Tether is up but does not hold the bot.
function LaneTowerRules.GlyphWalkoutYield(diveTower, holdTower, tethered, allyLeaves, allyDist, reach, stopped)
	if diveTower ~= nil and diveTower == holdTower then
		return "dive"
	end
	if tethered ~= true then
		return nil
	end
	if stopped ~= nil then
		return nil, stopped
	end
	if allyLeaves == true then
		return nil, "ally-leaves"
	end
	if type(allyDist) == "number" and type(reach) == "number" and allyDist > reach then
		return nil, "ally-out"
	end
	return "tether"
end

-- An ally's walk-out is live this long after its last think (hold.liveAt), and its yield to a dive or a Tether counts
-- this long after the last one (hold.yieldAt).
LaneTowerRules.GLYPH_ALLY_LIVE = 1
-- Does an allied bot walk out of this tower's Glyph, so its damage on our target there does not count toward a kill
-- (the chase rules' teamDamage, mode_retreat_generic.lua; maintainer, 2026-12-28)? holdTower: the ally's walk-out tower
-- (short name, nil: none), tower: the tower of the chase, liveAt / yieldAt: the hold's last think and last yield, now:
-- DotaTime(), lastAct: the hold's last act. An ally that yields to a dive or a Tether stays in the fight, so it counts,
-- and so does one standing past the reach with its mode acting (lastAct "out": it may hit from there).
function LaneTowerRules.GlyphAllyLeaves(holdTower, tower, liveAt, yieldAt, now, lastAct)
	if holdTower == nil or holdTower ~= tower or lastAct == "out" then
		return false
	end
	if type(liveAt) ~= "number" or now - liveAt > LaneTowerRules.GLYPH_ALLY_LIVE then
		return false
	end
	return not (type(yieldAt) == "number" and now - yieldAt <= LaneTowerRules.GLYPH_ALLY_LIVE)
end

return LaneTowerRules
