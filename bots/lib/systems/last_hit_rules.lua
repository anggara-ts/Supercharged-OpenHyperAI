-- Pure rules for last-hit timing (#71, game 063: 105 got / 103 missed, 71 of the misses with no attack launched before
-- the creep died). No API calls: callers pass plain numbers and names, so tests/test_last_hit_rules.lua checks them.
-- Used by Fu.GetAttackProDelayTime (turn time), bots/lib/systems/last_hit_timing.lua (wind-up release / cancel) and the
-- laning pickers (creep value, early start).
local LastHitRules = {}

-- Turning (maintainer 2026-11-21: "consider turning time when the hero is not facing the dying creep").
-- Liquipedia "Turn Rate" (Mechanics): turn rate is in radians per 0.03 seconds, so a turn of a radians takes
-- 0.03 * a / turnRate seconds (180 degrees at 0.6: 0.157s). The same page: a unit acts once the target is within 11.5
-- degrees in front of it (Valve's dev blog "Various pathfinding fixes", 2015); the page states it for moving and for
-- casting, not for attacks, so using it for attacks is an assumption (unverified). The page also says the turn
-- ramps up to the full rate, so this is a lower bound.
LastHitRules.TURN_TICK = 0.03
LastHitRules.FACING_TOLERANCE = 11.5
-- Turn rates from Valve's datafeed (https://www.dota2.com/datafeed/herodata?language=english&hero_id=N, field
-- turn_rate, read 2026-11-21 for all 127 heroes; the 7.42 npc_heroes MovementTurnRate values agree). Every hero not
-- listed has the base 0.6. Turn-rate slows (Sticky Napalm, Stone Gaze) are not counted.
LastHitRules.BASE_TURN_RATE = 0.6
LastHitRules.TURN_RATE = {
	npc_dota_hero_arc_warden = 0.7,
	npc_dota_hero_batrider = 0.9,
	npc_dota_hero_bristleback = 0.9,
	npc_dota_hero_dark_willow = 0.7,
	npc_dota_hero_dazzle = 0.7,
	npc_dota_hero_death_prophet = 0.8,
	npc_dota_hero_drow_ranger = 0.7,
	npc_dota_hero_earthshaker = 0.9,
	npc_dota_hero_ember_spirit = 0.8,
	npc_dota_hero_faceless_void = 0.9,
	npc_dota_hero_furion = 0.9,
	npc_dota_hero_hoodwink = 0.9,
	npc_dota_hero_jakiro = 0.8,
	npc_dota_hero_keeper_of_the_light = 0.7,
	npc_dota_hero_kez = 1.0,
	npc_dota_hero_largo = 0.7,
	npc_dota_hero_lich = 0.7,
	npc_dota_hero_life_stealer = 0.9,
	npc_dota_hero_magnataur = 0.8,
	npc_dota_hero_marci = 0.9,
	npc_dota_hero_mars = 0.8,
	npc_dota_hero_meepo = 0.9,
	npc_dota_hero_morphling = 0.7,
	npc_dota_hero_muerta = 0.7,
	npc_dota_hero_nevermore = 0.9,
	npc_dota_hero_oracle = 0.7,
	npc_dota_hero_pangolier = 0.9,
	npc_dota_hero_phantom_assassin = 0.8,
	npc_dota_hero_phoenix = 0.9,
	npc_dota_hero_puck = 0.9,
	npc_dota_hero_pudge = 0.7,
	npc_dota_hero_rubick = 0.7,
	npc_dota_hero_slark = 0.7,
	npc_dota_hero_sniper = 0.7,
	npc_dota_hero_storm_spirit = 0.8,
	npc_dota_hero_templar_assassin = 0.7,
	npc_dota_hero_terrorblade = 0.8,
	npc_dota_hero_tusk = 0.7,
	npc_dota_hero_void_spirit = 0.7,
	npc_dota_hero_windrunner = 0.8,
	npc_dota_hero_wisp = 0.7,
}

function LastHitRules.TurnRate(unitName)
	return LastHitRules.TURN_RATE[unitName] or LastHitRules.BASE_TURN_RATE
end

-- LuaJIT (the game) has math.atan2; Lua 5.3 (the local test runner) has math.atan(y, x).
local atan2 = math.atan2 or math.atan

-- Degrees (0..180) the unit has to turn: facing (GetFacing, degrees) against the direction dx, dy to the target.
function LastHitRules.TurnAngle(facingDeg, dx, dy)
	if dx == 0 and dy == 0 then
		return 0
	end
	local toTarget = math.deg(atan2(dy, dx))
	local diff = math.abs((toTarget - facingDeg) % 360)
	if diff > 180 then
		diff = 360 - diff
	end
	return diff
end

-- Seconds to turn angleDeg at turnRate, after the facing tolerance.
function LastHitRules.TurnTime(angleDeg, turnRate)
	local left = angleDeg - LastHitRules.FACING_TOLERANCE
	if left <= 0 or turnRate == nil or turnRate <= 0 then
		return 0
	end
	return LastHitRules.TURN_TICK * math.rad(left) / turnRate
end

-- Creep value (maintainer 2026-11-21: flagbearer first). Liquipedia "Lane Creeps": a flagbearer killed by an enemy
-- also gives its gold bounty to every enemy hero in an area around it, so the last hitter may get twice the gold;
-- that area gold is not granted when the creep is denied. Order: flagbearer > siege > ranged > melee. Unit names in
-- game 063: npc_dota_creep_goodguys_flagbearer, npc_dota_goodguys_siege (no "creep" in it), *_ranged*.
LastHitRules.KIND_VALUE = { flag = 4, siege = 3, ranged = 2, melee = 1 }

-- Our hit's low roll (maintainer, live game 173: "use the lowest heroes' attack damage as calculation?"). The pickers
-- and the wind-up used GetAttackDamage() - 3 for every hero: a flat guess at the low end of the damage spread. Now the
-- amount taken off is the hero's GetBaseDamageVariance() when that read is sane, never less than the old 3. Whether
-- GetAttackDamage() is the average roll and whether the variance is the half or the full spread is unverified (not in
-- docs/BOT_API_RUNTIME.md); [SHy-LH] dmg-read prints the reads once per bot. A read below 0 or above VARIANCE_SANE of the
-- attack damage counts as unread (the old 3).
-- Live game 183 (maintainer: "WK failed to last hit 3 creeps (almost sure hit but he cancel)"): the floor of 3 took 3 off
-- Wraith King's hit although his read was variance=1, and the Valve datafeed (hero_id=42: damage_min 62, damage_max 64)
-- says his spread is +-1 around the 63 average, so the read is the half spread. At 1:42 he cancelled a swing on a 64 HP
-- (predicted) creep with hit=62; the real low roll is 64. A sane positive read is now used as it is, below 3 too; 0 or
-- unread keeps the old 3.
-- Live game 185 (maintainer: "my request to calculate based on lowest attack damage make him more hesitate to last hit,
-- and be late because enemy sniper would deny first. let's revert?"): the low roll is now a flat 1 for every hero, the
-- average roll less a rounding margin. Sniper reads variance=3 (datafeed hero_id=35: damage 40-46), so the old 3 and the
-- variance gave the same hit; the margin itself was the hesitation: game 185 0:57 cancel predicted=44 hit=43 why=survives
-- on a swing whose average (46) kills, and his first minute had cancelled=10 cancel-lost=4. A swing the average roll
-- kills is now taken: a low roll misses it now and then, while a cancel gives the creep to the enemy's deny.
-- The arguments stay for the callers and the dmg-read line.
-- Order lag (#71, games 188-189, maintainer: "it's like sniper missed by a millisecond"): an attack ordered now releases
-- later than turn + wind-up. Measured on [SHy-LH] got / missed lines with walk=0 cancels=0 (launch = GetLastAttackTime -
-- order time, less turn=): Sniper median 0.17 s in both games (n=24 each) against a wind-up of about 0.13 s (attack
-- point 0.17 at his early attack speed of about 1.3); Wraith King median 0.52 s (game 188, n=12) against about 0.47 s
-- (0.56 at about 1.18). About 0.04 s, between one and two frames, for both. Added to a fresh attack's predicted hit
-- (Fu.GetAttackProDelayTime) and to the restart check after a cancel (CommitDecision); not to a swing already seen
-- winding up, which is timed from its own start.
LastHitRules.ORDER_LAG = 0.04

LastHitRules.LOW_ROLL = 1
function LastHitRules.LowRoll(_attackDamage, _variance)
	return LastHitRules.LOW_ROLL
end

function LastHitRules.CreepKind(unitName)
	unitName = unitName or ""
	if string.find(unitName, "flagbearer", 1, true) then
		return "flag"
	end
	if string.find(unitName, "siege", 1, true) then
		return "siege"
	end
	if string.find(unitName, "ranged", 1, true) then
		return "ranged"
	end
	return "melee"
end

-- A creep that needs a walk-in counts this much less (distance still decides between a sure near creep and a far
-- valuable one): a far flagbearer (2.5) beats a near ranged (2) or melee creep, not a near siege creep (3).
LastHitRules.WALK_PENALTY = 1.5

-- Pick score: a sure kill beats any early start; then value, less the walk penalty.
function LastHitRules.PickScore(kind, sure, walk)
	return (sure and 10 or 0) + (LastHitRules.KIND_VALUE[kind] or 1) - (walk and LastHitRules.WALK_PENALTY or 0)
end

-- True when candidate (score, delay) beats the best so far; a tie goes to the hit that lands first.
function LastHitRules.BetterPick(score, delay, bestScore, bestDelay)
	if bestScore == nil then
		return true
	end
	if score ~= bestScore then
		return score > bestScore
	end
	return delay < (bestDelay or math.huge)
end

-- Early start (maintainer, game 063: "start attacking with extra buffer, e.g. 1.5 last hits"): the attack starts when
-- the creep's HP at the moment our hit would land is within 1.5 of our hits.
LastHitRules.EARLY_HITS = 1.5

-- predictedHp: the creep's HP when our hit lands, after every other hit counted to land before it (and its regen);
-- ourHit: our hit's damage on it (after armour); incomingKills: the other hits alone kill it first.
-- Returns "sure" (our hit kills it), "early" (within EARLY_HITS of our hits), or nil. The sure test is the one
-- Fu.WillKillTarget makes.
function LastHitRules.Classify(predictedHp, ourHit, incomingKills, allowEarly)
	if incomingKills or ourHit <= 0 then
		return nil
	end
	if ourHit > predictedHp then
		return "sure"
	end
	if allowEarly and ourHit * LastHitRules.EARLY_HITS > predictedHp then
		return "early"
	end
	return nil
end

-- A contested early start (#71, games 186-188): a visible enemy ranged hero already in attack range of the creep (its
-- gap, distance less range, below CONTEST_GAP), and the creep above CONTEST_HITS of our hit. Game 187: Sniper ordered
-- last hits on creeps at 79-208 HP (1.4-3.7 of his 56 hit), cancelled when they survived, and MudBot's Sniper (level 8
-- against 7) took 23 of his 26 misses. A contested creep gets no early swing (an early pick is dropped or pre-positioned,
-- see ContestAct; a sure pick is timed sure-only). Game 188: the hero counted up to 150 outside his range too (it is
-- in range only now), and denies no longer use the rule (7 denies before 10:00 against 13-15 in games 171-172: a deny
-- is there to beat the enemy's last hit; deny_timing.lua).
-- creepHp: the creep's HP now; ourHit: our hit on it; heroGaps: each such hero's distance to the creep less its range.
LastHitRules.CONTEST_HITS = 1.3
LastHitRules.CONTEST_GAP = 0
-- Ranged heroes only (the value deny_rules used since game 186): melee ranges sit well below it.
LastHitRules.CONTEST_MIN_RANGE = 300
function LastHitRules.EarlyContested(creepHp, ourHit, heroGaps)
	if (creepHp or 0) <= (ourHit or 0) * LastHitRules.CONTEST_HITS then
		return false
	end
	for _, gap in ipairs(heroGaps or {}) do
		if gap < LastHitRules.CONTEST_GAP then
			return true
		end
	end
	return false
end

-- What a contested early pick does instead of the swing (#71, game 188). At PREPOS_HITS or more of our hits the creep
-- is a while from a sure read: the bot walks to its attack spot now (range - 50, the side away from the enemies;
-- lane_walk_spot.lua), so the later sure hit needs no walk ("prepos"). Closer to a sure read it is "skip": no swing,
-- no move, the sure pick times it. Game 188: 21 of Sniper's 39 contested skips were at 2+ hits; t=50 (2.02 hits) left
-- him 991 away and the sure read then came too late for the walk (walk-skip why=too-late).
LastHitRules.PREPOS_HITS = 2
function LastHitRules.ContestAct(creepHp, ourHit)
	if (ourHit or 0) > 0 and (creepHp or 0) >= ourHit * LastHitRules.PREPOS_HITS then
		return "prepos"
	end
	return "skip"
end

-- An early start needs at least two looks inside the wind-up, or the hit is released before it can be checked.
-- pointTime: the wind-up in seconds (attack point / attack speed); frameGap: seconds between looks.
function LastHitRules.CanTimeWindup(pointTime, frameGap)
	return pointTime >= 2 * frameGap
end

-- The last look before the attack point: remaining seconds to it, frameGap seconds to the next look (a cancel ordered
-- now still stops the swing; the next look may come after the release).
function LastHitRules.LastLook(remaining, frameGap)
	return remaining <= frameGap * 1.5 + 0.02
end

-- Wind-up check, every look while our attack on the creep winds up. s = {
--   predictedHp, ourHit, incomingKills  as Classify, for the moment this hit lands;
--   remaining  seconds left to the attack point (may be negative when the release is late);
--   frameGap   seconds to the next look;
--   early      the attack started early (only those are ever cancelled: never a sure last hit, a deny or a harass hit);
-- }
-- Returns decision, reason:
--   "release", "kills"     our hit kills it: let it go (final);
--   "release", "others"    other hits kill it first: nothing to gain by stopping;
--   "wait", nil            not killable yet and another look comes before the attack point;
--   "cancel", "survives"   an early start that would not kill it, at the last look before the point;
--   "release", "sure"      a sure start that now looks short: kept (never cancelled), counted.
--   backup     a support's backup hit behind its core: when the core's hit (or anything else) kills it first, the
--              swing is stopped ("cancel", "core") instead of released for nothing;
--   coreNext   (backup) the core can still take it first (BackupNextWhy): stopped too ("cancel", coreNextWhy, or
--              "core-next" when coreNextWhy is nil).
--   yield      (WindupYield) an allied hero's swing on this creep the bot leaves it to: "wait" until the last look,
--              then "cancel", yield ("ally-swing" / "core-swing"), whether or not our hit would kill.
function LastHitRules.WindupDecision(s)
	if s.backup and (s.incomingKills or s.coreNext) then
		if LastHitRules.LastLook(s.remaining, s.frameGap) then
			return "cancel", s.incomingKills and "core" or s.coreNextWhy or "core-next"
		end
		return "wait", nil
	end
	if s.yield ~= nil then
		if LastHitRules.LastLook(s.remaining, s.frameGap) then
			return "cancel", s.yield
		end
		return "wait", nil
	end
	if s.ourHit > s.predictedHp and not s.incomingKills then
		return "release", "kills"
	end
	if s.incomingKills then
		return "release", "others"
	end
	if not LastHitRules.LastLook(s.remaining, s.frameGap) then
		return "wait", nil
	end
	if s.early then
		return "cancel", "survives"
	end
	return "release", "sure"
end

-- Commit instead of a cancel that cannot pay off (#71, game 188: 8 of Sniper's 18 misses before 10:00 had 1-3 cancels,
-- e.g. t=63 expect=0.32 launch=0.90 cancels=2, t=244 and t=584 cancels=3). A cancel at the last look ("survives")
-- only helps when a fresh swing can still land on the creep alive: restartKills is "the other hits alone kill it
-- before a restart's hit lands" (X.Predict's incomingKills at now + lag + wind-up + flight). When they do, the cancel
-- loses the creep for certain while the release at least lands if the forecast is a little off (a release that
-- survives costs nothing more: the creep is gone either way). Returns "release", "commit" then; else nil (keep the
-- WindupDecision). Not for a backup's or a yield's cancel (those give the creep to an ally).
function LastHitRules.CommitDecision(decision, why, restartKills)
	if decision == "cancel" and why == "survives" and restartKills then
		return "release", "commit"
	end
	return nil
end

-- After a cancel the bot holds (standing, facing the creep) and attacks again: at once when the hit is sure now,
-- early again while it has cancelled fewer than MAX_EARLY_RESTARTS times on this creep, else it waits.
-- Game 188 (#71): one early restart at most. Each early restart winds up, is cancelled again at its last look and costs
-- a full wind-up (cancels=2-3 on 5 of the 8 cancelled misses); after one cancel the bot waits for the sure read.
LastHitRules.MAX_EARLY_RESTARTS = 1
function LastHitRules.RestartDecision(kind, cancels)
	if kind == "sure" then
		return "sure"
	end
	if kind == "early" and cancels < LastHitRules.MAX_EARLY_RESTARTS then
		return "early"
	end
	return "hold"
end

-- Under creep aggro the hold ends (#223, game 102 7:28-7:38: Sniper held one last hit for 10s under 4 Dire creeps,
-- cancelling it 15 times in a minute): after CANCEL_DROP cancels on the same creep while enemy lane creeps hit the bot
-- (creepsOnBot: how many), the creep is dropped. The pick takes it again only as a sure hit.
LastHitRules.CANCEL_DROP = 2
function LastHitRules.CancelDrop(cancels, creepsOnBot)
	return (cancels or 0) >= LastHitRules.CANCEL_DROP and (creepsOnBot or 0) >= 1
end

-- Backup last hits (maintainer, game 064: "lane supports still don't try to last hit; they must, with a delay slightly
-- longer than the carry, so that when the carry misses the support gets it"). A support next to its core lands its
-- hit BACKUP_MARGIN after the core's. b = {
--   coreKillsFirst  the core's pending hit (or anything else) kills the creep before ours lands;
--   coreState       what the core does about this creep (CORE_IN_PLAY: it can take it, so we land after it):
--                     attacking  swinging at it, or its own last-hit timing / team roam's overlay holds it (walking
--                                in, holding after a cancel, waiting for the moment);
--                     free       alive, laning (or a human), not on a hero, within BACKUP_CORE_NEAR of the creep;
--                     elsewhere  its timing / overlay holds another unit (it may still take this one: its hit time
--                                here is not known, so only a hit that kills counts);  busy  another mode or on a hero;
--                     far        farther than BACKUP_CORE_NEAR;
--   coreTooLate     the core's hit, started now, lands after the creep dies (CoreTooLate);
--   coreCanKill     the core's hit kills it when it lands (not killed by others first);
--   coreOnWay       the core's hit already on its way (its projectile in flight, or its swing winding up on the creep)
--                   kills it when it lands (CoreOnWayKills), even when that is after ours would land;
--   coreHolding     the core (a bot) stopped its swing on this creep and holds to swing again (its timing's "hold");
--   myDelay, coreEta  seconds until our hit / the core's hit would land if started now (walk and turn included);
--   ourKills        our hit kills it (after the core's pending hit, when the core is attacking);
-- }
-- Game 065: 17 of 37 backup releases landed before the core's hit (myEta <= coreEta), and Clinkz (42 -> 31 last hits
-- at 10:00) and Primal Beast (33 -> 27) lost farm to their supports: the support waited only for a core swinging at
-- the creep or whose hit killed it at once, so a core walking in, holding after a cancel or held by the overlay
-- counted as not there.
-- Returns decision, why: "core", "first" (leave it to the core); "wait", "on-way" (the core's hit on its way kills
-- it), "core-hold" (the core stopped its swing and holds this creep: it swings again), "behind" (the core takes it,
-- or ours would not land after the core's) or "hp" (our hit does not kill yet); "go", why (attack now): "behind" (the
-- core's hit does not kill it, ours lands BACKUP_MARGIN after it), "late" (the core's hit is too late), or the core's state
-- (busy / far: it cannot take it; elsewhere: its hit does not kill this one).
LastHitRules.BACKUP_MARGIN = 0.15
-- A core this close to the creep can take it (a walk-in of about one second at 300 movement speed; not a game value).
LastHitRules.BACKUP_CORE_NEAR = 700
LastHitRules.CORE_IN_PLAY = { attacking = true, free = true }
-- States where the core may still take the creep: CORE_IN_PLAY, and a core timing another creep (game 065 t=310 / 754:
-- Clinkz was in team roam overlay holds; when its hit kills this creep too, the support waits as for a free core).
LastHitRules.CORE_MAY_TAKE = { attacking = true, free = true, elsewhere = true }

-- The core's hit is too late: other hits already on their way kill the creep before it lands (othersKill), or the
-- creep's estimated death (DeathEta: our creeps and towers) comes clearly (BACKUP_MARGIN) before it. Never while the
-- core's own hit on its way kills it (onWayKills, CoreOnWayKills): game 087 t=318, Ringmaster's projectile was in
-- the air (his launch=0.60, then missed creep-hp=86); DeathEta subtracts every attack projectile landing within 1s,
-- his too, so it read death=0.04, and his next hit's prediction counted his own projectile as "others". Dark Willow's
-- backup went "late" (coreEta 0.54, myEta 0.42) and took his creep.
function LastHitRules.CoreTooLate(othersKill, deathEta, coreEta, onWayKills)
	if onWayKills then
		return false
	end
	return othersKill or deathEta < coreEta - LastHitRules.BACKUP_MARGIN
end

-- The core's hit already on its way (its attack projectile in flight, or its swing winding up on the creep) kills the
-- creep: coreHit (after armour) beats the creep's predicted HP when it lands (predictedHp, X.Predict at that moment
-- with the core left out) and the other hits do not kill it first (othersKill). nil coreHit: no hit on its way.
function LastHitRules.CoreOnWayKills(coreHit, predictedHp, othersKill)
	return coreHit ~= nil and not othersKill and coreHit > predictedHp
end

-- True when the support must leave the creep to the core now: the core can take it in time, and either its hit kills
-- it (it is about to go, or it is going) or ours would not land BACKUP_MARGIN after the core's.
function LastHitRules.BackupBehindCore(b)
	if b.coreTooLate then
		return false
	end
	if b.coreState == "elsewhere" then
		return b.coreCanKill == true
	end
	return LastHitRules.CORE_IN_PLAY[b.coreState] == true
		and (b.coreCanKill == true or b.myDelay < b.coreEta + LastHitRules.BACKUP_MARGIN)
end

function LastHitRules.BackupDecision(b)
	if b.coreKillsFirst then
		return "core", "first"
	end
	if b.coreOnWay then
		return "wait", "on-way"
	end
	if b.coreHolding and not b.coreTooLate then
		return "wait", "core-hold"
	end
	if LastHitRules.BackupBehindCore(b) then
		return "wait", "behind"
	end
	if not b.ourKills then
		return "wait", "hp"
	end
	if LastHitRules.CORE_MAY_TAKE[b.coreState] and b.coreTooLate then
		return "go", "late"
	end
	if LastHitRules.CORE_IN_PLAY[b.coreState] then
		return "go", "behind"
	end
	return "go", b.coreState or "none"
end

-- A backup swing already winding up while the core (on this creep or free next to it, not one timing another creep)
-- can still take the creep in time and its hit kills it (game 065 t=634: Hoodwink released while Primal Beast's
-- overlay was swinging at the same creep, coreEta 0.59 against myEta 0.54). WindupDecision then stops it at the last
-- look ("core-next").
function LastHitRules.BackupCoreNext(b)
	return b.coreCanKill == true and LastHitRules.CORE_IN_PLAY[b.coreState] == true and LastHitRules.BackupBehindCore(b)
end

-- Why a backup swing winding up (or released) is stopped for its core at the last look, or nil: "core-on-way" (the
-- core's hit on its way kills the creep, game 087 t=318), "core-hold" (the core stopped its own swing on this creep
-- and holds to swing again: games 081 t=493, 083 t=524, 085 t=172, the support's released backup took the creep the
-- core was holding; the core's next swing, or the "late" rule when the creep dies before it, decides), "core-next"
-- (BackupCoreNext).
function LastHitRules.BackupNextWhy(b)
	if b.coreOnWay then
		return "core-on-way"
	end
	if b.coreHolding and not b.coreTooLate then
		return "core-hold"
	end
	if LastHitRules.BackupCoreNext(b) then
		return "core-next"
	end
	return nil
end

-- Walk-ins that cannot arrive (#71, game 064: late= rose from 71 to 137; 120 of them were walk-ins that never launched
-- an attack, and the planned hit time expect= was later than the creep's death took= in 33 of 50 core and 58 of 70
-- support walk-in misses). The sure / early test only counts the attacks already in flight or mid-swing, so on a long
-- walk the creeps' next swings are missing and the creep dies first. The death is estimated from the damage per second
-- of the units hitting the creep: hp is its HP less the hits already flying, dps the sum of each attacker's hit (after
-- armour) per its seconds per attack. math.huge when nothing hits it.
function LastHitRules.DeathEta(hp, dps)
	if hp <= 0 then
		return 0
	end
	if dps == nil or dps <= 0 then
		return math.huge
	end
	return hp / dps
end

-- Our tower's shots on a creep that land before our hit (#71, game 183): firstLand seconds until its next shot lands,
-- spa its seconds per attack, hitDelay seconds until our hit lands. Counted up to TOWER_SHOTS_MAX. Before only the next
-- shot counted, so a 2.5 s walk-in under our tower (a T1 fires every 0.82 s: npc_units.txt AttackRate 0.9 at attack
-- speed 110, 88-92 damage) saw one 80 damage shot where three landed: Wraith King 5:14 (creep 181 HP, hit at 2.52 s,
-- dead at 1.30 s) and Mars 3:25 / 7:23 walked in to creeps the tower killed first.
LastHitRules.TOWER_SHOTS_MAX = 4
function LastHitRules.TowerShotsBefore(firstLand, spa, hitDelay)
	if type(firstLand) ~= "number" or type(hitDelay) ~= "number" or firstLand >= hitDelay then
		return 0
	end
	spa = math.max(0.1, spa or 1)
	local shots = 1 + math.floor((hitDelay - firstLand) / spa - 1e-9)
	return math.max(1, math.min(LastHitRules.TOWER_SHOTS_MAX, shots))
end

-- A walk-in is not opened when our hit (expect: walk, turn, wind-up, flight) lands after the creep's estimated death.
function LastHitRules.WalkTooLate(expect, death)
	return expect > death
end

-- Grace before WalkTooLate (docs/LANING_LH_DENY_IMPROVEMENT.md phase 1): in-range picks skip walk-late in the mode;
-- out of range, a sure kill gets a small slack for think jitter.
function LastHitRules.WalkSlack(walk, class, expect)
	if not walk then
		return 0
	end
	if class == "sure" and type(expect) == "number" then
		return math.min(0.25, 0.15 * expect)
	end
	return 0
end

-- Supports deny first (#71, maintainer game 064), but a deny does not stop a last hit the per-frame timing is holding
-- (a wind-up being watched, holding after a cancel, a release decided) unless the denied creep is worth more
-- (KIND_VALUE: a flagbearer or siege deny over a melee last hit; the same kind: the last hit, it is our gold).
function LastHitRules.DenyBeatsTimedHit(denyKind, hitKind)
	return (LastHitRules.KIND_VALUE[denyKind] or 1) > (LastHitRules.KIND_VALUE[hitKind] or 1)
end

-- Allied heroes' swings (#71, maintainer 2026-11-23: "do bots account for ally projectile when last hitting? ally
-- attack may not be regular, they also aim for last hit"). An ally's attack projectile already in flight is in
-- Fu.GetTotalAttackWillRealDamage; an ally (bot or human) still winding up on the creep was not counted, so two
-- heroes swung at one creep and a bot took the last hit a human core was about to take. An allied hero within
-- ALLY_SWING_RANGE of the creep, attacking it with the attack activity (1503) and before its attack point, counts as
-- a hit landing after the rest of its wind-up plus its projectile's flight (ranged).
LastHitRules.ALLY_SWING_RANGE = 1000

-- Seconds left to the attack point of a swing now playing, or nil when it is past it (the hit is out: a melee hit has
-- landed, a ranged projectile is in flight and counted there). attackPoint: GetAttackPoint() (seconds at 1.0 attack
-- speed: the [SHy-LH] probe's Earth Spirit 0.35 / Puck 0.5 are the game files' AttackAnimationPoint); cycle:
-- GetAnimCycle(), read in the same unit, as Fu.GetAttackProDelayTime reads the bot's own swing ((attackPoint - cycle) /
-- attack speed). The cycle's unit is not documented (unverified): in games 060-073, 144 [SHy-LH] release / cancel
-- lines gave cycle / seconds into the swing = 0.99 on average (0.83 after dividing by attack speed), so the cycle may
-- still be below the attack point just after the release. sinceAttack (GameTime() - GetLastAttackTime()) closes that
-- gap: while the previous attack's backswing / cooldown runs (sinceAttack < secondsPerAttack - wind-up - 0.05, the
-- test LastHitTiming.Tick makes for the bot's own swing) the activity is the backswing, not a new wind-up. A nil
-- sinceAttack skips that test.
function LastHitRules.SwingRemaining(attackPoint, attackSpeed, cycle, sinceAttack, secondsPerAttack)
	attackSpeed = math.max(0.1, attackSpeed or 1)
	local pointTime = attackPoint / attackSpeed
	if sinceAttack ~= nil and secondsPerAttack ~= nil and sinceAttack < secondsPerAttack - pointTime - 0.05 then
		return nil
	end
	if cycle == nil or cycle >= attackPoint then
		return nil
	end
	return (attackPoint - cycle) / attackSpeed
end

-- Damage of the swings (list of { eta, damage }: seconds until the hit lands, damage after armour) that land before a
-- hit window seconds from now, and the first such swing (lowest eta). Strictly before: of two heroes swinging at one
-- creep, only the one landing later counts the other, so they never both yield.
function LastHitRules.SwingDamage(swings, window)
	local total, first = 0, nil
	for _, swing in ipairs(swings or {}) do
		if swing.eta < window then
			total = total + swing.damage
			if first == nil or swing.eta < first.eta then
				first = swing
			end
		end
	end
	return total, first
end

-- The other hits kill the creep before ours lands: incoming (attacks in flight, creeps mid-swing) and swingDamage
-- (allied heroes mid-swing) against its effective HP (HP + regen until our hit, the Fu.WillKillTarget test). Returns
-- kills, bySwing (they kill it only with the allied swings counted: the bot yields to that ally).
function LastHitRules.OthersKill(effectiveHealth, incoming, swingDamage)
	local without = incoming >= effectiveHealth - 1
	local kills = without or incoming + (swingDamage or 0) >= effectiveHealth - 1
	return kills, kills and not without
end

-- Yield to an ally (maintainer 2026-11-23). s = {
--   class      Classify's result for our hit (nil: not taken anyway);
--   swingKill  an allied hero's swing kills it before our hit lands (OthersKill's bySwing);
--   support    the bot plays position 4-5;  coreSwing  an allied core (position 1-3, bot or human) winds up on it;
--   ownSwing   our own swing on this creep is winding up or its release is decided (the wind-up watch decides then).
-- }
-- Returns "ally-swing" (the ally's hit kills it first: no swing; Classify already says nil), "core-swing" (a support
-- leaves a creep its core is swinging at, even when our hit would kill it and the core's would not alone: never steal
-- the core's last hit; once the core's hit is out, or it cancels, the support may take it) or nil.
function LastHitRules.YieldReason(s)
	if s.swingKill then
		return "ally-swing"
	end
	if s.class ~= nil and s.support and s.coreSwing and not s.ownSwing then
		return "core-swing"
	end
	return nil
end

-- At the pick, an allied hero's wind-up counts against our hit only when that ally plays a lower position number (#309,
-- game 095: Weaver, pos 1, left 16 last hits at the pick to the human Dark Willow, pos 5, whose swing read as killing
-- first, `yield why=ally-swing at=pick ... pos=5`). The same rule as WindupYield: a core next to its support keeps the
-- last hit, and of two heroes only one yields. A hit already in flight is in the incoming damage and always counts.
-- myPos / allyPos: positions 1-5, nil when unknown (counted).
function LastHitRules.PickCountsSwing(myPos, allyPos)
	if myPos == nil or allyPos == nil then
		return true
	end
	return allyPos < myPos
end

-- Yield during our own wind-up (#71, maintainer request after game 077: "yield when an allied core is mid-swing on the
-- same creep"; games 083-085: 9 support backup swings released at the first look, then the core swung again and took
-- the creep). The pick-time yield above does not apply once our swing winds up, so the wind-up watch asks this for every
-- allied hero winding up on the creep (LastHitRules.SwingRemaining). myPos / allyPos: positions 1-5; allyKillsFirst:
-- the allied swings landing before ours kill it (OthersKill's bySwing) and this ally's is one of them.
-- Returns "ally-swing" (its hit kills it first: ours would land on a dead creep), "core-swing" (we are a support, it is
-- a core: never steal the core's last hit, as at the pick) or nil. Only an ally with a lower position number counts:
-- the two landing times come from different reads (our own wind-up clock, the ally's GetAnimCycle), so "who lands
-- first" can come out the same way for both; by position only one of two heroes yields and they never both stop.
function LastHitRules.WindupYield(myPos, allyPos, allyKillsFirst)
	if allyPos == nil or myPos == nil or allyPos >= myPos then
		return nil
	end
	if allyKillsFirst then
		return "ally-swing"
	end
	if myPos >= 4 and allyPos <= 3 then
		return "core-swing"
	end
	return nil
end

-- A swing whose release was decided ("decided": WindupDecision said release at an earlier look) is looked at again at
-- the last look, and stopped only for these reasons: an ally takes the creep (the yields), or a backup's core does
-- ("core", "core-next", "core-on-way", "core-hold": games 083-085, the core cancelled, the support's backup decided
-- "kills" at its first look and the core's next swing took the creep). Never for "survives": a release once decided
-- stays a release.
LastHitRules.RECHECK_CANCEL = {
	["ally-swing"] = true,
	["core-swing"] = true,
	core = true,
	["core-next"] = true,
	["core-on-way"] = true,
	["core-hold"] = true,
}

-- A race the enemy hero wins (#71, game 189). With the contested skip narrowed in game 188, Sniper swung at creeps
-- MudBot's Sniper took first: 28 misses before 10:00 (game 188: 18), 13 of them dying before his hit could land
-- (game 188: 6), e.g. t=47 creep 40 HP, his hit 51, expected to land at 0.39 s, dead at 0.27 s. A creep an enemy
-- ranged hero (within its attack range + RACE_REACH, its attack target the creep or none) kills with its own next hit,
-- landing RACE_MARGIN or more before ours, gets no swing: the bot holds ([SHy-LH] lh-skip why=prepos act=hold race=).
-- creepHp: the creep's HP now; ourEta: seconds until our hit lands; rivals: { { eta = seconds until its hit lands,
-- hit = its hit after armour } }.
LastHitRules.RACE_MARGIN = 0.15
LastHitRules.RACE_REACH = 100
function LastHitRules.RaceLost(creepHp, ourEta, rivals)
	for _, rival in ipairs(rivals or {}) do
		if
			(rival.hit or 0) >= (creepHp or math.huge)
			and (rival.eta or math.huge) < (ourEta or 0) - LastHitRules.RACE_MARGIN
		then
			return true, rival
		end
	end
	return false, nil
end

return LastHitRules
