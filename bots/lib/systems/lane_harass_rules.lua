-- Pure rules for the laning harass (#71). No API calls: the laning mode passes plain numbers, so tests/ can check them.
local LaneHarassRules = {}
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- Heroes with an attack range above this are ranged (the laning mode's own melee / ranged split: LastHitRisk and
-- LaneStandOff use 326). Game files 7.42: the shortest ranged hero attacks are Luna 330, Morphling 350, Gyrocopter
-- 365 and Zeus 380.
LaneHarassRules.RANGED_ABOVE = 326

-- Harass and reset (#71): with fresh enemy creeps near (a hit on their hero turns them on us), a ranged bot still takes
-- one hit and then steps back toward its fountain so they lose it. Returns nil when the reset may go, else the first
-- gate that stops it, for [SHy-HARASS] noreset=:
--   melee     not a ranged hero
--   hp        HP 60% or less
--   fresh     more than 2 fresh creeps near
--   hitting   a creep is already hitting us
--   tower     the target or the bot is by the enemy T1
--   cooldown  a reset ran less than 6s ago
-- Game 059: Zeus (range 365 by the API) skipped it twice (fresh=1, hitting=0, HP 88% and 94%) because the gate wanted
-- range 400 or more.
function LaneHarassRules.ResetBlock(attackRange, hpRatio, fresh, hitting, safeTarget, cooldownReady)
	if attackRange <= LaneHarassRules.RANGED_ABOVE then
		return "melee"
	end
	if hpRatio <= 0.6 then
		return "hp"
	end
	if fresh > 2 then
		return "fresh"
	end
	if hitting > 0 then
		return "hitting"
	end
	if not safeTarget then
		return "tower"
	end
	if not cooldownReady then
		return "cooldown"
	end
	return nil
end

-- Wave-won engage (#71, maintainer game 103: "when laning, can bot engage when ally creeps won the wave and many
-- remaining near enemy heroes?"). Our lane wave has killed theirs and our creeps stand near an enemy laner: the bot
-- walks in and attacks him, so our creeps (no enemy creep left to hit) turn on him too. The thresholds are the
-- proposal on the card; none of them is a game-data value.
LaneHarassRules.ENGAGE_MIN_TIME = 30 -- not in the first 0:30 (creeps meet at about 0:20)
LaneHarassRules.ENGAGE_HP = 0.6 -- start at this HP ratio or more
LaneHarassRules.ENGAGE_END_HP = 0.45 -- the engage ends why=retreat under this
LaneHarassRules.ENGAGE_CREEPS = 3 -- our lane creeps within ENGAGE_CREEP_RADIUS of the target to start
LaneHarassRules.ENGAGE_CREEP_RADIUS = 700
LaneHarassRules.ENGAGE_ENEMY_CREEPS = 1 -- at most this many enemy lane creeps within 800 of the bot to start
-- Start only on a hero at most this far past our attack range. Game 110 fix: 500 let a 575-600 range hero start
-- 1000-1160 away; of the 7 starts from 941 or more, 5 ended hit=no (Sniper 3, KotL, Viper), while 6 of the 8 from 900
-- or less hit.
LaneHarassRules.ENGAGE_MAX_WALK = 300
LaneHarassRules.ENGAGE_COOLDOWN = 5 -- seconds after an engage ends before the next may start
-- The engage holds until a kill or a retreat (maintainer, 2026-12-03, after game 106: "yes hold engage until it kill a
-- hero or retreat (when chasing under tower or enemy got backup)"). Ends: kill, retreat (HP under ENGAGE_END_HP or the
-- retreat mode won), tower (he reached the enemy tower), backup (another enemy hero came); EngageStop. The old stops
-- on our creeps, a new enemy wave and his walk away are only read now (would= on engage-end, EngageOldStops):
LaneHarassRules.ENGAGE_END_CREEPS = 2 -- read: fewer of our creeps stay near him or the bot
-- The creeps read waits for our first attack on the target or this many seconds (game 106: the start needs 3 creeps by
-- him, so one creep death or his step back ended 11 of 28 engages why=creeps in 0.7-4.6 s, most before a hit).
LaneHarassRules.ENGAGE_CREEPS_GRACE = 2
-- Tower / backup also wait for our first attack on him or this many seconds (game 108: 3 of 6 non-attack ends were
-- why=tower in 0.8-1.0 s and 1 why=backup at 2.5 s, all hit=no; the bot started 760-1000 away and the walk into the
-- T1 / deep-tower margin, or a brief outnumber flicker, cut the engage before Action_AttackUnit could release).
-- Kill, retreat and the time guard still end at once (fog: ENGAGE_FOG_WALK). After a hit (or the grace), tower and
-- backup end as before.
LaneHarassRules.ENGAGE_HIT_GRACE = 3
-- A target out of sight (fog, TA's Meld, a blink) or not attackable: the bot walks to where he was last seen for this
-- many seconds before the engage ends why=target (game 110 fix: 5 of 10 ends other than why=attack were why=target,
-- 3 of them after won trades, traded=0.15-0.39). He may step back into sight; tower and backup wait for him.
-- Game 111 fix: only after a released hit on him (hits>=1). Zeus t=498 walk=96 never hit, fog-walked into ES+DP
-- (engage-fog t=499 hits=0), retreated at 40% and died t=504. Without a hit the engage ends why=target at once.
LaneHarassRules.ENGAGE_FOG_WALK = 1.0
-- During a fog walk (hits>=1), end why=retreat when HP has fallen by this much from the engage start (game 111: Zeus
-- 1.00→0.40 in 1.4 s while chasing into fog). Under ENGAGE_END_HP still ends at once.
LaneHarassRules.ENGAGE_FOG_HP_DROP = 0.15
-- Game 186 fix (CM 2:10): a 2v2 engage on Lion held 19.7 s while the trade went against her (traded=-0.33 at the end,
-- HP 0.83 -> 0.40), and the 0.45 end came one second before Mars and Lion killed her. Two more ends, while the target is
-- in sight (EngageStop):
--   trade-lost  the bot has lost ENGAGE_TRADE_LOST more of its HP ratio than the target since the start
--   hp          HP under ENGAGE_TWO_HP with ENGAGE_TWO_HEROES or more enemy heroes within 1600 of the bot
-- Neither is a game-data value: 0.15 is the fog walk's drop, 0.5 the burst-back's two-hero read in that game.
LaneHarassRules.ENGAGE_TRADE_LOST = 0.15
LaneHarassRules.ENGAGE_TWO_HP = 0.5
LaneHarassRules.ENGAGE_TWO_HEROES = 2
-- Live game 187 (maintainer, 2:15: "he is moving towards front creep meeting point, when the meeting point is behind t1";
-- then: "the issue is not the engage stickiness, but he's standing under tower attack range. lucky there are still
-- creeps around them. attacking hero would aggro tower to him. it's better to attack the tower, or walk back outside
-- tower range for safety, not standing still inside"). Mid Sniper's engage on the enemy Sniper started at t=125
-- (dist=803) with the target by the Dire mid T1 and the bot stood idle in the T1's range (t=132 in-enemy-tower
-- towerOnMe=false target=- hp=0.83 holders=1). An attack on a hero inside a tower's range draws the tower's aggro. The
-- pushed-out rule had already said act=back at t=126, and lane_pushed's Think runs before the laning Think, so the
-- engage's own stops never ran. Two ends, checked every frame by X.Watch (EngageWatchStop), and a start gate
-- (EngageBlock why=tower):
--   pushed-out  the pushed-lane outing (lane_pushed.lua) took the core out: it wins over the engage
--   tower       the target, or the spot we would attack him from (our attack range from him, on our side), is in an
--               enemy tower's zone (LaneTowerRules.Reach + EXIT_MARGIN, the zone TowerExit steps out of), unless he dies
--               to our next 2 hits and we survive (lane_tower_reach.lua, LaneTowerRules.TowerKillOk)
-- engage-idle (a log, no end): the target in reach (our attack range + ENGAGE_REACH_PAD) and no attack order from the
-- engage for ENGAGE_IDLE_FOR seconds. Not game-data values: 150 is the start gate's walk-in margin.
LaneHarassRules.ENGAGE_REACH_PAD = 150
LaneHarassRules.ENGAGE_IDLE_FOR = 1.5
-- Read: the enemy lane creeps within ENGAGE_WAVE_RADIUS of the target rose by ENGAGE_WAVE_RISE or more over the fewest
-- seen since the start (game 105: counted by the bot, the walk to a target behind his creeps ended 19 engages). A wave
-- is 3 or more creeps, so a rise of 2 is half of it in and one straggler does not count.
LaneHarassRules.ENGAGE_WAVE_RADIUS = 800
LaneHarassRules.ENGAGE_WAVE_RISE = 2
LaneHarassRules.ENGAGE_END_WALK = 800 -- read: he got this far past our attack range (ran away)
-- Not one of the maintainer's ends: a guard so a held engage can never stick (a target that stays just out of reach).
-- Game 106's engages lasted at most 4.6 s. Game 109: a running engage continues before last hits, so those no longer
-- starve it. It ends why=time with no cooldown, so an engage whose start gates still pass starts again at once.
LaneHarassRules.ENGAGE_MAX_TIME = 20
-- While an engage runs, the laning desire is held at this or more (game 106: 8 of 28 engages ended why=mode; the
-- outpost mode's 0.60 took at least 3 of them). Game 106's [SHy-FLIP] lines before 10:00: outpost 0.60 (22), rune 0.60,
-- roam 0.61 sit under it; Valve's attack mode 0.63-0.68 (13, most 0.65) and 0.95 at a duel-take sit over it, so the
-- attack mode still takes the fight over (why=attack: 93 hero files cast their attack spells only in it,
-- Fu.IsGoingOnSomeone). Team roam 0.63-0.72 and retreat 0.70 / the duel leave's 0.75 lift also stay over it; the
-- ordinary lane retreat 0.34-0.38 does not (the engage's own 45% HP end covers that). Only in the laning phase (the
-- laning mode's own 10:00).
LaneHarassRules.ENGAGE_HOLD_DESIRE = 0.62
LaneHarassRules.ENGAGE_HOLD_UNTIL = 600
-- The creep counts on engage / engage-end (nearBot=ours/theirs nearTarget=ours/theirs; maintainer 2026-12-03: "collect
-- more evidence. i'm leaning towards near enemy hero"): one radius for both sides, the start gate's enemy-creep radius.
LaneHarassRules.ENGAGE_READ_RADIUS = 800
-- The pair gate (game 107 fix; maintainer 2026-12-03: "i'm leaning towards near enemy hero"). Game 107: Huskar's two
-- engages on Dark Willow in a 2v2 at full HP (hp=0.85 / targetHp=0.99 and 1.00 / 1.00, allies=2 enemies=2) killed him
-- 9 and 12 s later, the only 2 of 25 engages whose engager died within 15 s. No start when another enemy hero stands
-- within ENGAGE_PAIR_RADIUS of the target while he and that hero are both above ENGAGE_PAIR_HP, unless our heroes
-- there (within ENGAGE_PAIR_ALLY_RADIUS of the target, the bot always counted) outnumber theirs. Not game values.
LaneHarassRules.ENGAGE_PAIR_RADIUS = 900
LaneHarassRules.ENGAGE_PAIR_HP = 0.8
LaneHarassRules.ENGAGE_PAIR_ALLY_RADIUS = 1200
-- The target-wave gate (game 107 fix): 9 of 18 ends other than why=attack were why=wave 0.1-2.1 s after the start with
-- start=1 low=0-1, his next wave reaching him. No start with more than ENGAGE_TARGET_WAVE_CREEPS enemy lane creeps (seen)
-- within ENGAGE_TARGET_WAVE_RADIUS of the target: one straggler is allowed, as at the bot (ENGAGE_ENEMY_CREEPS).
LaneHarassRules.ENGAGE_TARGET_WAVE_RADIUS = 1200
LaneHarassRules.ENGAGE_TARGET_WAVE_CREEPS = 1

-- The pair gate alone (game 107 fix; game 111: always stop when outnumbered at the target). targetHp: the target's HP
-- ratio; partnerHp: the highest HP ratio of the other enemy heroes within ENGAGE_PAIR_RADIUS of him (nil when none; an
-- unseen one reads 1); theirs: the enemy heroes there, the target included; ours: our heroes there, the bot included.
-- Game 111: Zeus engaged ES with pairOurs=1 pairTheirs=2 (partner hurt enough that the healthy-pair gate let it
-- through), fog-walked and died. Outnumbered at the target never starts, even when someone is under ENGAGE_PAIR_HP.
function LaneHarassRules.PairBlocks(targetHp, partnerHp, theirs, ours)
	if partnerHp == nil then
		return false
	end
	if ours < theirs then
		return true
	end
	if targetHp <= LaneHarassRules.ENGAGE_PAIR_HP or partnerHp <= LaneHarassRules.ENGAGE_PAIR_HP then
		return false
	end
	return ours <= theirs
end

-- The wave part of the engage gate alone (cheap: the laning mode checks it first for each enemy hero, before the tower
-- reads). nil when our wave has won next to this hero, else early / creeps / enemy-creeps.
function LaneHarassRules.WaveWonBlock(time, allyCreeps, enemyCreeps)
	if time < LaneHarassRules.ENGAGE_MIN_TIME then
		return "early"
	end
	if allyCreeps < LaneHarassRules.ENGAGE_CREEPS then
		return "creeps"
	end
	if enemyCreeps > LaneHarassRules.ENGAGE_ENEMY_CREEPS then
		return "enemy-creeps"
	end
	return nil
end

-- Whether a wave-won engage may start on one enemy hero. Returns nil when it may, else the first gate that stops it
-- (for [SHy-HARASS] engage-skip why=). The wave gates come first, so a caller can tell "our wave has not won" (early,
-- creeps, enemy-creeps) from "the wave won but something else stops it" (the rest). s fields:
--   time          DotaTime()
--   allyCreeps    our lane creeps within ENGAGE_CREEP_RADIUS of the target
--   enemyCreeps   enemy lane creeps within 800 of the bot
--   hp            the bot's HP ratio
--   enemies       enemy heroes near (visible, not illusions); allies: our heroes near, the bot included
--   safeTarget    false when the bot or the target is by the enemy T1 or a deep tower (the harass's SafeToHarassHero)
--   underOurTower the target stands inside our tower's range (the tower-punish rule owns that case)
--   walk          how far the target is past the bot's attack range (0 when in range)
--   timedHit      a last hit is being timed (the per-frame last-hit timing holds one)
--   cooldownReady the last engage ended ENGAGE_COOLDOWN or more seconds ago
--   targetHp, partnerHp, pairTheirs, pairOurs   the pair gate's reads (LaneHarassRules.PairBlocks; game 107 fix)
--   targetWave    enemy lane creeps (seen) within ENGAGE_TARGET_WAVE_RADIUS of the target (game 107 fix)
-- Gates: early, creeps, enemy-creeps, hp, outnumbered, pair, target-wave, tower, own-tower, far, last-hit, cooldown.
function LaneHarassRules.EngageBlock(s)
	local waveBlock = LaneHarassRules.WaveWonBlock(s.time, s.allyCreeps, s.enemyCreeps)
	if waveBlock ~= nil then
		return waveBlock
	end
	if s.hp < LaneHarassRules.ENGAGE_HP then
		return "hp"
	end
	if s.enemies > s.allies then
		return "outnumbered"
	end
	if LaneHarassRules.PairBlocks(s.targetHp or 0, s.partnerHp, s.pairTheirs or 1, s.pairOurs or 1) then
		return "pair"
	end
	if (s.targetWave or 0) > LaneHarassRules.ENGAGE_TARGET_WAVE_CREEPS then
		return "target-wave"
	end
	if not s.safeTarget or s.towerNear then
		return "tower"
	end
	if s.underOurTower then
		return "own-tower"
	end
	if s.walk > LaneHarassRules.ENGAGE_MAX_WALK then
		return "far"
	end
	if s.timedHit then
		return "last-hit"
	end
	if not s.cooldownReady then
		return "cooldown"
	end
	return nil
end

-- Where the creeps of the creeps read stand (src= on [SHy-HARASS] engage-end, game 106 fix). nearTarget and
-- nearBot: our lane creeps within ENGAGE_CREEP_RADIUS of the target / of the bot; either: within it of one or the other
-- (each creep once). target: enough by him alone (the old count); bot: only by the bot; split: only the two together;
-- none: too few either way.
function LaneHarassRules.EngageCreepSource(nearTarget, nearBot, either)
	local need = LaneHarassRules.ENGAGE_END_CREEPS
	if nearTarget >= need then
		return "target"
	end
	if nearBot >= need then
		return "bot"
	end
	if either >= need then
		return "split"
	end
	return "none"
end

-- Whether a running wave-won engage stops now (maintainer, 2026-12-03: only on a kill or a retreat). Returns nil to go
-- on, else why= for [SHy-HARASS] engage-end. s fields:
--   targetDead    the target died (IsHeroAlive on his player ID)
--   targetOk      the target is still a valid, visible, attackable hero
--   hp            the bot's HP ratio
--   safeTarget    false when the bot or the target is by the enemy T1 or a deep tower (the harass's SafeToHarassHero)
--   enemies       enemy heroes near the bot or the target now; enemiesStart: the same count at the start
--   enemiesByBot  enemy heroes within 1600 of the bot (the start gate's count); allies: ours, the bot included
--   elapsed       seconds since the engage started
--   hits          our attacks released on the target since the start (GetLastAttackTime while GetAttackTarget was him)
--   lostFor       seconds since the target was last seen and attackable (0 or nil while he is)
--   hp0           the bot's HP ratio at the engage start (fog walk HP-drop end; game 111)
--   targetHp0     the target's HP ratio at the start; targetHp: now (in sight). Both or neither (game 186 trade-lost)
-- Ends, in this order:
--   kill     the target died
--   target   he is alive but out of sight or not attackable (fog, invulnerable): at once when hits=0 (game 111: no
--            blind fog walk), else after ENGAGE_FOG_WALK seconds; until then retreat / HP-drop / time end it (the bot
--            walks to where he was last seen when hits>=1: game 110 fix)
--   retreat  HP under ENGAGE_END_HP, or (in fog after a hit) HP fell by ENGAGE_FOG_HP_DROP from hp0 (game 111)
--   trade-lost  (in sight) the bot lost ENGAGE_TRADE_LOST more HP ratio than the target since the start (hp0 - hp minus
--            targetHp0 - targetHp; game 186)
--   hp       (in sight) HP under ENGAGE_TWO_HP with ENGAGE_TWO_HEROES+ enemy heroes by the bot (enemiesByBot; game 186)
--   tower    the chase reached the enemy tower (after a hit on him, or ENGAGE_HIT_GRACE: game 108 fix)
--   backup   another enemy hero came (more near than at the start), or theirs now outnumber ours (same grace)
--   time     the ENGAGE_MAX_TIME guard
function LaneHarassRules.EngageStop(s)
	if s.targetDead then
		return "kill"
	end
	if not s.targetOk then
		-- Never chase into fog without a hit (game 111: Zeus hits=0 fog-walk fed).
		if (s.hits or 0) < 1 then
			return "target"
		end
		-- No lostFor (unknown): at once, as before the game 110 fix.
		if s.lostFor == nil or s.lostFor >= LaneHarassRules.ENGAGE_FOG_WALK then
			return "target"
		end
		if s.hp < LaneHarassRules.ENGAGE_END_HP then
			return "retreat"
		end
		if s.hp0 ~= nil and (s.hp0 - s.hp) >= LaneHarassRules.ENGAGE_FOG_HP_DROP then
			return "retreat"
		end
		if s.elapsed > LaneHarassRules.ENGAGE_MAX_TIME then
			return "time"
		end
		return nil
	end
	if s.hp < LaneHarassRules.ENGAGE_END_HP then
		return "retreat"
	end
	-- Game 186: the trade turned against us, or low HP against two heroes. Both end at once (no walk-in grace: a bot
	-- that loses the trade before its first hit is losing it anyway).
	if
		s.hp0 ~= nil
		and s.targetHp0 ~= nil
		and s.targetHp ~= nil
		and (s.hp0 - s.hp) - (s.targetHp0 - s.targetHp) > LaneHarassRules.ENGAGE_TRADE_LOST
	then
		return "trade-lost"
	end
	if s.hp < LaneHarassRules.ENGAGE_TWO_HP and (s.enemiesByBot or 0) >= LaneHarassRules.ENGAGE_TWO_HEROES then
		return "hp"
	end
	-- Walk-in grace: tower and backup wait for a released attack on him or ENGAGE_HIT_GRACE (game 108: ends in
	-- 0.8-2.5 s with hit=no while the bot was still walking from 760-1000).
	local hitReady = (s.hits or 0) >= 1 or (s.elapsed or 0) >= LaneHarassRules.ENGAGE_HIT_GRACE
	if hitReady and not s.safeTarget then
		return "tower"
	end
	if hitReady and (s.enemies > (s.enemiesStart or s.enemies) or (s.enemiesByBot or 0) > s.allies) then
		return "backup"
	end
	if s.elapsed > LaneHarassRules.ENGAGE_MAX_TIME then
		return "time"
	end
	return nil
end

-- Live game 187: the frame stops of a running engage while its target is in sight (X.Watch). Returns nil to go on, else
-- why= for engage-end. s fields: pushedOut (the pushed-lane outing holds the bot), towerNear (see above). No walk-in grace:
-- a hit on a hero from there draws the tower.
function LaneHarassRules.EngageWatchStop(s)
	if s.pushedOut then
		return "pushed-out"
	end
	if s.towerNear then
		return "tower"
	end
	return nil
end

-- Live game 187: the target in reach (dist within our attack range + ENGAGE_REACH_PAD) and no attack order from the
-- engage for ENGAGE_IDLE_FOR seconds (something else owns the Think).
function LaneHarassRules.EngageIdle(dist, attackRange, sinceOrder)
	return dist <= attackRange + LaneHarassRules.ENGAGE_REACH_PAD and sinceOrder >= LaneHarassRules.ENGAGE_IDLE_FOR
end

-- The stops from before the maintainer's 2026-12-03 decision, now only read: would= on engage-end names which of them
-- would have ended the engage, and when. Returns a list of names, in this order. s fields:
--   allyCreeps      our lane creeps within ENGAGE_CREEP_RADIUS of the target or of the bot
--   hits            our attacks released on the target since the start
--   elapsed         seconds since the start
--   enemyCreeps     enemy lane creeps within ENGAGE_WAVE_RADIUS of the target now; enemyCreepsLow: the fewest since
--   walk            how far the target is past the bot's attack range
-- Reads:
--   creeps  under ENGAGE_END_CREEPS of our creeps, after our first attack on him or ENGAGE_CREEPS_GRACE seconds
--   wave    the enemy creeps by him rose by ENGAGE_WAVE_RISE or more over the fewest
--   far     he got more than ENGAGE_END_WALK past our attack range
function LaneHarassRules.EngageOldStops(s)
	local reads = {}
	if
		(s.allyCreeps or 0) < LaneHarassRules.ENGAGE_END_CREEPS
		and ((s.hits or 0) >= 1 or (s.elapsed or 0) >= LaneHarassRules.ENGAGE_CREEPS_GRACE)
	then
		reads[#reads + 1] = "creeps"
	end
	if (s.enemyCreeps or 0) - (s.enemyCreepsLow or 0) >= LaneHarassRules.ENGAGE_WAVE_RISE then
		reads[#reads + 1] = "wave"
	end
	if (s.walk or 0) > LaneHarassRules.ENGAGE_END_WALK then
		reads[#reads + 1] = "far"
	end
	return reads
end

-- The laning desire while an engage runs: the held value, or nil to keep the mode's own desire. Not held when the
-- laning mode itself gave up (0: the enemy at our Ancient, the team pushing tier 2 or the high ground, the lane's enemy
-- T2 gone, past 12:00), after the laning phase (ENGAGE_HOLD_UNTIL), under ENGAGE_END_HP (the engage ends why=retreat)
-- or when the mode already wants more. The laning mode's 0.1 "hurt enemy near" yield is held over on purpose: the
-- engage is hitting that hero, and the yield would hand him to the retreat mode as often as to the attack mode.
-- lanePhase: the bot's laning phase (#352: until a T1 of its lane falls, at most 15:00); nil: the clock (to
-- ENGAGE_HOLD_UNTIL).
function LaneHarassRules.HoldDesire(raw, time, hp, lanePhase)
	if raw == nil or raw <= 0 then
		return nil
	end
	if
		not LanePhaseRules.Or(lanePhase, time <= LaneHarassRules.ENGAGE_HOLD_UNTIL)
		or hp < LaneHarassRules.ENGAGE_END_HP
	then
		return nil
	end
	if raw >= LaneHarassRules.ENGAGE_HOLD_DESIRE then
		return nil
	end
	return LaneHarassRules.ENGAGE_HOLD_DESIRE
end

return LaneHarassRules
