-- Huskar: stay or leave on absolute HP (#410, game 126). Pure rules, no bot API: the reads are made by
-- bots/lib/systems/huskar_fight.lua, the tests are tests/test_huskar_rules.lua.
--
-- Game 126: Huskar went 1/15/7 and 12 of his 14 deaths came in retreat mode. His rules disagreed about low HP: the
-- Berserker's Blood rewrite (mode_retreat_generic.lua) read him as full HP while the hard retreat (under 60%, called
-- before the rewrite) and over-evasive (under 40%) read his real HP, so a fight he was told to take at 44% (t=1283
-- `bb-rewrite apply=yes hp=0.36 enemies=4` with `burst-would lost1s=0.56` the same second) was a run at 4% two seconds
-- later. In lane the percentage lines came too late for two ranged heroes (t=414 `duel-lane-stay hp=0.81 toKill=19.5
-- toDie=8.8`, left at hp 0.03), and a 30% line is about 200 HP at level 3: less than two seconds of their damage.
--
-- So the decision is made on absolute values, in one place:
--   dps      what the enemy heroes ON him do per second: their 3 s estimate (GetEstimatedDamageToTarget), or his
--            measured HP loss per second when that is more (his own HP costs taken out), plus a tower that shoots
--            him and the enemy lane creeps whose attack target he is (live game df7ed7d t=301-309: Sniper and three
--            creeps took him from 48% to 5% with no creep of ours near, and no rule counted the creeps)
--   net      dps minus his live HP regen (Berserker's Blood regen at his HP is in it; a "regen above 30" rule alone
--            read 32-53 HP/s as full HP while he lost half his HP in a second)
--   runDmg   the damage he takes while walking out: per enemy, its dps for the seconds he stays in its reach at his
--            live move speed (a slow counts) against a chaser, capped at RUN_CAP; in the laning stage also capped by
--            the walk to his own tower
--   floor    the HP under which he should already be leaving: FLOOR_RUN x runDmg, FLOOR_BURST_SECONDS of dps, and
--            LANE_FLOOR_HP in the laning stage
-- Verdicts (FightRead):
--   clear    nothing is on him (no hero, tower or lane creep) and no hero hit him in the last 2 s: no opinion, the
--            shared rules apply
--   generic  his passives are broken (Viper Strike, Silver Edge): Berserker's Blood is off, the shared rules apply
--   kill     his target, inside his attack range, dies well before he does, counting the damage of every enemy hero
--            within NEAR_RADIUS, and he is not outnumbered (OUTNUMBER): stay. Also while a Life Break's commit
--            runs ("commit": see CommitEnd)
--   stand    hp <= runDmg AND an enemy hero inside his attack range AND either that hero dies before he does
--            ("takes-one"), or his measured loss kills him within LAST_SECONDS ("last-will"), or he is rooted
--            ("cornered") or slowed to CORNERED_SPEED ("slowed"): no HP retreat, he fights to the death (maintainer,
--            2026-12-12: "make huskar's last will is to fight to death instead of running")
--   leave    hp <= runDmg without that ("no-exit": he runs anyway), hp <= floor, or in the laning stage with two
--            enemy heroes within NEAR_RADIUS: the trial line EARLY_LEAVE_HP ("early-two"), enemy creeps on him
--            with no wave of ours ("lane-wave"), or a hero on him, none in his reach and the trial line within
--            EARLY_LOOKAHEAD seconds of his loss ("early-fast"): retreat at LEAVE_DESIRE
--   trade    hp > floor: stay at any percentage. The hard retreat keeps its say unless the damage read says he
--            out-trades the hero in his attack range (OutTrades, live game 7132d75), and with no enemy hero in his
--            reach and no creep on him (noTarget: he is hit and hits nothing) every shared rule does
--
-- Game 128 (3/18/10, this file's first game): hp <= runDmg alone was the stand's test, and it is true at 69% HP when
-- three heroes' 3 s estimate is on him (t=3101: 2020 HP against runDmg 3292), so a trade jumped straight to a stand
-- (t=1509: trade at 68%, stand at 37%), 251 of 273 stands lasted under a second and none got a kill. The last will
-- started stands at 44-49% HP (t=891, 1441, 2799: its HP samples hold his own Life Break cost), a held stand turned
-- a hard retreat off at 66% (t=1718), a trade turned one off at 57% (t=948, dead at 953), and "kill" counted only
-- the one hero on him among five (t=2799: toDie=49, dead a second later).
--
-- Game on build 77ed2d5 (the second with this file): the Life Break gate held his ultimate against a lone Death
-- Prophet four times (t=2654: `life-break skip why=floor hp=1420 hpAfter=880 floor=2325 entryDps=657 enemies=1`). The
-- floor could not be met at any HP (about 2790 max HP, 38% cost: 1730 after the cost at best), because the engine's
-- 3 s estimate of her (595-657 a second) was six times what he measured taking (dpsMeas=100, part of it his own
-- spears and Armlet), and the same estimate then read `leave why=no-exit` at 52% HP against one hero. Maintainer,
-- 2026-12-13: "that's not how huskar play. on mid/late game and more if he has armlet against solo he must use the
-- ulti." So against one enemy hero (SOLO_TIME into the game, or with an Armlet): the gate casts (`why=solo`), the
-- cast starts a commit (verdict kill on that target until CommitEnd), and the read trusts his measured loss over
-- the estimate once it has one.
--
-- Game 129 (the same game, its other deaths):
--   - `kill` turned the hard retreat off twice against five (t=2120, t=2124 with `inRange=false near=2`; his own
--     Life Break gate read `ours=3 enemies=5` at 2122; dead at 2127). A kill now needs the target inside his attack
--     range and no two-hero deficit (enemy heroes within NEAR_RADIUS, seen or just seen, against him and our
--     heroes within ALLY_RADIUS); the same deficit ends a commit.
--   - `trade` skipped the HP formula 108 times; by the last read printed before each, 87 had no enemy hero in his
--     reach (`toKill=-1.0`) and 53 of those no creep on him either: t=608-611
--     at 49-37% with `idle=13.8`..`17.4` (desire 0.96, dead at 614), t=1805 at 42% with `enemies=5 on=1 floor=142`
--     (dead at 1808). Being hit by a hero he cannot hit is no trade: the shared rules decide then. Outnumbered, the
--     floor counts every hero within NEAR_RADIUS, not only the ones already on him.
--   - Both laning deaths were against two heroes. t=167: 54% with `enemies=2 near=1` was a trade (the second hero
--     stood past 900), he walked back in at 63% (t=173) and was at 40% a second later. t=436-438: he hit five enemy
--     creeps with no wave of ours while two heroes came, 96% to 59% in two seconds.
--   - Slowed to the minimum speed a leave is no walk (t=2298 and t=2394: `leave ... ms=100`, dead 4.1 s and 3.5 s
--     later; nobody was in his reach in either, so a stand had nobody to hit there). With a hero in his attack
--     range such a read is now a stand. This takes back two game-128 reads (t=1509 at ms=150, t=173 at ms=116).
-- Game 130 (build 7132d75):
--   - t=399-408: two heroes in lane (Shadow Demon, Muerta), one on him, nobody in his reach. He read trade at 80% and
--     79% (`dps=94 on=1 foes=2 toKill=-1.0`), lost 25% in the next two seconds, and the early leave began at 54%
--     (t=404); dead 4.4 s into it. In the laning stage, two heroes around him, one hitting him, none he can hit and
--     a loss that takes him under the 60% line within EARLY_LOOKAHEAD seconds is a leave now ("early-fast").
--   - t=493-502: in retreat mode (an enemy tower on him) he stood still for 9 s (`[SHy-STUCK] moved=66` over 8 s,
--     the same xy 3.5 s before his death, 818 from the tower) while the tower and three creeps killed him; the retreat
--     mode ran from 96% HP in a trade read, the leave began at 49%. The read cannot walk him; a leave, or the retreat
--     mode with something on him, that does not move gets his own move order now (LeaveWatched, LeaveStuck,
--     huskar_fight.lua LeaveWalk, `[SHy-HUSKAR] leave-stuck`).
--   - t=3478: `life-break cast why=solo target=lina ours=1 enemies=1 others=0`: Lina blinked onto him while Visage and
--     Muerta were in the fog, unseen for more than the read's 4 s, and he died 2.3 s later 1 against 3. A solo jump
--     alone (no ally near) with SOLO_HIDDEN heroes that could be at the target is no solo now ("hidden"), and with
--     it no jump at all unless it kills (EntryGate).
-- Every constant below is a choice (no game data gives them) unless its comment names a source; the
-- `[SHy-HUSKAR] fight-read` line prints the inputs so a few games can tune them.
local HuskarRules = {}

-- The laning stage: the first 10 minutes (the duel rules' LANING_SECONDS of PR #330, not on main yet).
HuskarRules.LANING_SECONDS = 600
-- Maintainer, 2026-12-12: "we should test a few game for huskar 60% hp rule. early game it does make sense to leave
-- with 60% hp, but late game 60% is too big". A trial line: in the laning stage, with EARLY_LEAVE_ENEMIES enemy
-- heroes on him, he leaves at this HP share. After the laning stage only the absolute floor decides.
HuskarRules.EARLY_LEAVE_HP = 0.6
HuskarRules.EARLY_LEAVE_ENEMIES = 2
-- Enemy heroes within this distance count for the early leave and for "kill" (game 128: the early leave asked for
-- two heroes already hitting him and fired 3 times, at 50%, 24% and 54%; "kill" read 49 s to die with five near).
-- 900 until game 129: t=167 `hpr=0.54 enemies=2 near=1` (a ranged hero past 900) was a trade, and the kill reads of
-- t=2120-2124 counted `near=3` and `near=2` of five.
HuskarRules.NEAR_RADIUS = 1200
-- Our heroes within this distance of him count on his side (the Life Break gate's ENTRY_ALLY_RADIUS).
HuskarRules.ALLY_RADIUS = 900
-- Outnumbered: this many more enemy heroes than ours (the shared hard retreat's "two more than us", and the Life
-- Break gate's ENTRY_OUTNUMBER + 1).
HuskarRules.OUTNUMBER = 2
-- After an early leave ("early-two", "lane-wave") he stays out under this HP share while two enemy heroes are still
-- near (game 129 t=173: back in at 63%, at 40% a second later).
HuskarRules.EARLY_RETURN_HP = 0.75
-- ... for at most this many seconds after it began (a later read under the 60% line starts a new leave).
HuskarRules.EARLY_HOLD_MAX = 20
-- "early-fast" (game 130 t=399-404): his net loss is at least EARLY_FAST_RATE of his max HP a second (20 s from full
-- HP to nothing) and takes him under EARLY_LEAVE_HP within EARLY_LOOKAHEAD seconds (the engine's estimate covers 3 s).
HuskarRules.EARLY_FAST_RATE = 0.05
HuskarRules.EARLY_LOOKAHEAD = 3
-- A walk out that does not walk (game 130 t=493-502): under LEAVE_STUCK_MOVE units in LEAVE_STUCK_SECONDS while he
-- can move. Then he orders his own walk to the fountain for LEAVE_WALK_SECONDS (huskar_fight.lua LeaveWalk).
HuskarRules.LEAVE_STUCK_SECONDS = 1.0
HuskarRules.LEAVE_STUCK_MOVE = 60
HuskarRules.LEAVE_WALK_SECONDS = 1.5
-- At or under this move speed a walk out is no walk (100 is the game's minimum): with a hero in his attack range a
-- no-exit read is a stand ("slowed").
HuskarRules.CORNERED_SPEED = 150
-- A stand needs an enemy hero within his attack range plus this (no walking up to one).
HuskarRules.STAND_SLACK = 50
-- "last-will": his measured HP loss (own costs taken out) kills him within this many seconds.
HuskarRules.LAST_SECONDS = 1.0
-- Walking out of an enemy's reach: its attack range plus REACH_BUFFER; the chaser follows at CHASE of its move speed
-- (it stops to attack); he gains at least RUN_MIN_GAIN units per second; at most RUN_CAP seconds are counted.
HuskarRules.REACH_BUFFER = 150
HuskarRules.CHASE = 0.6
HuskarRules.RUN_MIN_GAIN = 30
HuskarRules.RUN_CAP = 4
-- Laning stage: within this distance of his own tower the walk out is over.
HuskarRules.SAFETY_RADIUS = 700
-- Lane creeps on him follow for about this long before they let go (the laning mode steps out of creep aggro for
-- LaneTowerRules.AGGRO_STEP_TIME = 2 s).
HuskarRules.CREEP_RUN_SECONDS = 2
HuskarRules.FLOOR_RUN = 1.5
HuskarRules.FLOOR_BURST_SECONDS = 1.5
-- Laning stage floor. Game 126: in all four lane deaths the last 0.3-0.5 of his HP went in 2-3 s (t=194-198,
-- t=347-352, t=419-425, t=563-566); 250 HP is about 2 s of that two-hero focus at levels 2-4.
HuskarRules.LANE_FLOOR_HP = 250
-- "kill": his time to kill is under this share of his time to die.
HuskarRules.TAKE_MARGIN = 0.75
-- "stand": Life Break only when the target then dies within this many seconds.
HuskarRules.KILL_SECONDS = 2.5
-- The leave: over Valve's attack mode (0.95), the hard retreat's value.
HuskarRules.LEAVE_DESIRE = 0.98
-- A leave is kept LEAVE_HOLD seconds after its last read, and he stays out until his HP is over REENGAGE x the
-- leave's floor, no enemy hero is near, or LEAVE_MAX seconds passed since the leave began.
HuskarRules.LEAVE_HOLD = 2
HuskarRules.LEAVE_MAX = 8
HuskarRules.REENGAGE = 2
-- A stand is kept this long after its last read, and only while he is still under the walk-out damage with a hero
-- in his reach (a target one step out of range must not turn him around for one think; a read that lets him walk
-- out, or with nobody left to hit, ends it at once).
HuskarRules.STAND_HOLD = 2
-- Walking in (Life Break): the enemy heroes within ENTRY_RADIUS of the target are on him for ENTRY_RUN_SECONDS of
-- the way out, plus a tower that covers the target. Their damage is not shared with our heroes there: he is the
-- one who jumps (game 128 t=800: entryDps=74 for a jump on Sniper under a tower, and a second later the read had
-- 181 on him, the two heroes' 107 plus the tower's 74). No jump when the enemy heroes within ENTRY_COUNT_RADIUS of
-- the target are more than ours within ENTRY_ALLY_RADIUS of it (him included) plus ENTRY_OUTNUMBER (t=2798: a jump
-- from 2200 HP into five with three of ours, entryDps=24, dead at 2800).
HuskarRules.ENTRY_RADIUS = 700
HuskarRules.ENTRY_ALLY_RADIUS = 900
HuskarRules.ENTRY_COUNT_RADIUS = 1200
HuskarRules.ENTRY_OUTNUMBER = 1
HuskarRules.ENTRY_RUN_SECONDS = 2.5
-- Into an even or better fight (ours >= the enemy heroes there, no tower on the target) the floor is never above
-- this share of what a full-HP jump leaves him: from 80% HP up he always jumps. Without it the floor could not be
-- met at any HP once two or three heroes stood at the target (game 77ed2d5: floor=3250-3308 against 1730 at best).
HuskarRules.ENTRY_FLOOR_CAP = 0.8
-- "Mid/late game" for the solo rule (maintainer, 2026-12-13, quoted above): from 15:00, or earlier with an Armlet.
HuskarRules.SOLO_TIME = 900
-- Game 130 t=3478: a solo jump with nobody of ours near (SOLO_ALLY_RADIUS of him, or ENTRY_ALLY_RADIUS of the target)
-- needs fewer than SOLO_HIDDEN enemy heroes out of sight that could be at the target: the target and one more is the
-- "1v2" he can take (maintainer, 2026-12-13, quoted at GROUP_KILL_SLACK), the target and two more is a gank.
HuskarRules.SOLO_HIDDEN = 2
HuskarRules.SOLO_ALLY_RADIUS = 1200
-- The commit after a solo Life Break. Life Break slows the target's movement by 60% for 3 / 4 / 5 s (+2 s talent)
-- and leaps at 1200 (Valve datafeed herodata hero_id=59: movespeed -60, slow_duration_tooltip, charge_speed), so a
-- target COMMIT_REACH away has got out. COMMIT_MAX is a safety net under the 15 / 13 / 11 s cooldown.
HuskarRules.COMMIT_REACH = 900
HuskarRules.COMMIT_MAX = 10
-- Enemy heroes within this distance of him or of the target are the "others" of a commit (the gate's count radius).
-- Until the live game on 7132d75 a second one there ended a solo commit; now only the damage he takes ends it.
HuskarRules.COMMIT_OTHERS_RADIUS = 1200
-- Live game 7132d75, 40:00 (maintainer, 2026-12-13): "huskar ulti on earthspirit and silenced ES. but huskar did not
-- commit to hit him continuously" (t=2397 `life-break cast why=above-floor target=earth_spirit hp=1731 hpAfter=1073
-- floor=742 toKill=4.7 enemies=2 solo=enemies`: no commit, and `hard-retreat over-attack hp=0.60` two seconds later).
-- Then: "don't consider commit based on enemy hit. i think huskar can solo or 1v2. maybe retreat commitment based on
-- the damage dealt to huskar?" So a Life Break into two or more enemy heroes starts the commit too ("lb-group")
-- when the target dies within the slow plus GROUP_KILL_SLACK seconds, whoever hits him; a commit ends on the damage
-- he takes (DamageRead), not on who or how many hit him. Life Break slows the target for slow_duration_tooltip
-- 3 / 4 / 5 s (Valve datafeed herodata hero_id=59; +2 s with the talent special_bonus_unique_huskar_4, not counted).
HuskarRules.LIFE_BREAK_SLOW = { 3, 4, 5 }
HuskarRules.GROUP_KILL_SLACK = 2
-- The damage read (DamageRead, OutTrades): he out-trades while his time to kill is shorter than his time to die by
-- COMMIT_MARGIN seconds. His time to die is his HP above his floor (FLOOR_BURST_SECONDS of the damage he takes, and
-- LANE_FLOOR_HP in the laning stage: absolute HP, so Berserker's Blood at low HP is not read as a reason to go)
-- over the HP he measured losing per second (every source, regen inside it, his own costs out). A choice.
HuskarRules.COMMIT_MARGIN = 1.0
-- Armlet of Mordiggian drains 45 HP a second while Unholy Strength is on, and that drain cannot kill (datafeed
-- itemdata item_id=151: unholy_health_drain_per_second 45): it is taken out of his measured loss.
HuskarRules.ARMLET_DRAIN = 45
-- A measured loss is kept this long while a new one cannot be made (his samples start over on every max-HP change:
-- an Armlet toggle, a level).
HuskarRules.MEASURE_KEEP = 2
-- Inner Fire on creeps (farm, push, defend): the HP share kept after its cost (the mana spam rule's 0.39, as HP).
HuskarRules.SPAM_HP = 0.39
-- The measured HP loss: samples every HP_STEP over HP_WINDOW seconds, used once they span HP_MIN_SPAN.
HuskarRules.HP_WINDOW = 2.0
HuskarRules.HP_MIN_SPAN = 0.6
HuskarRules.HP_STEP = 0.2
-- A cost that lands after its cast (Life Break pays at the end of the leap): it is noted on the think his HP drops
-- by COST_SEEN of it, for up to COST_WAIT seconds after the cast.
HuskarRules.COST_SEEN = 0.6
HuskarRules.COST_WAIT = 3
-- Life Break's cost and damage, share of current HP per level (Valve datafeed herodata hero_id=59:
-- health_cost_percent / health_damage 0.32 / 0.38 / 0.44), used when the ability's special value reads 0.
HuskarRules.LIFE_BREAK_SHARE = { 0.32, 0.38, 0.44 }
-- Burning Spear's cost per attack, share of his max HP (datafeed hero_id=59: max_health_cost 2; "Huskar cannot kill
-- himself with this skill").
HuskarRules.SPEAR_COST_SHARE = 0.02

-- Retreat rules that decide on his HP share (mode_retreat_generic.lua's RetreatTag numbers).
HuskarRules.HP_RULES = {
	[144] = "over-evasive",
	[201] = "hard-retreat",
	[202] = "hard-retreat",
	[340] = "creep-low",
	[350] = "fountain-low",
	-- "going on someone with 4+ enemy creeps near and a creep hit him" (laning stage): the creeps are in his read now.
	[369] = "creep-aggro",
	[533] = "hp-formula",
}

-- HP samples for the measured loss rate: { { t =, hp = }, ... }, oldest first.
function HuskarRules.HpSample(samples, now, health)
	samples = samples or {}
	local last = samples[#samples]
	if last ~= nil and now < last.t then
		-- The clock went back (a new game in the same Lua state): start over.
		samples = {}
		last = nil
	end
	if last == nil or now - last.t >= HuskarRules.HP_STEP then
		samples[#samples + 1] = { t = now, hp = health }
	end
	while samples[1] ~= nil and now - samples[1].t > HuskarRules.HP_WINDOW do
		table.remove(samples, 1)
	end
	return samples
end

-- His own HP costs (Life Break, Inner Fire, Burning Spear): { { t =, hp = }, ... }, kept for HP_WINDOW. They are not
-- damage from the enemy: counted as such, a Life Break from 1300 HP (416 at once) read as a burst he could not walk
-- out of, and the read turned him around right after the jump.
function HuskarRules.CostNote(costs, now, hp)
	costs = costs or {}
	if hp ~= nil and hp > 0 then
		costs[#costs + 1] = { t = now, hp = hp }
	end
	while costs[1] ~= nil and (now - costs[1].t > HuskarRules.HP_WINDOW or costs[1].t > now) do
		table.remove(costs, 1)
	end
	return costs
end

-- A cost that may land later than its cast. pending: { at =, share = } (the cast's time, the cost as a share of his
-- HP); prevHealth, health: his HP on the last think and now. Returns the HP to note now (nil: it has not landed),
-- and whether it is still awaited.
function HuskarRules.LandedCost(pending, now, prevHealth, health)
	if pending == nil then
		return nil, false
	end
	local expected = (pending.share or 0) * (prevHealth or 0)
	if expected > 0 and (prevHealth or 0) - (health or 0) >= HuskarRules.COST_SEEN * expected then
		return expected, false
	end
	return nil, now - pending.at < HuskarRules.COST_WAIT
end

-- HP lost per second over the samples (regen is inside it: this is the net loss), without his own costs after the
-- first sample (a cost noted on the first sample's think is already in that sample). nil until the samples span
-- HP_MIN_SPAN; 0 when he gained HP.
function HuskarRules.LossRate(samples, now, health, costs)
	local first = samples ~= nil and samples[1] or nil
	if first == nil then
		return nil
	end
	local span = now - first.t
	if span < HuskarRules.HP_MIN_SPAN then
		return nil
	end
	local own = 0
	for _, cost in ipairs(costs or {}) do
		if cost.t > first.t and cost.t <= now then
			own = own + cost.hp
		end
	end
	return math.max(0, (first.hp - health - own) / span)
end

-- Seconds he stays inside one enemy's reach while walking out.
--   dist, reach   the enemy's distance and attack range; enemySpeed, moveSpeed: its and his live move speed
--   safetySecs    the walk to his own tower (laning stage; nil: none near)
function HuskarRules.RunSeconds(dist, reach, enemySpeed, moveSpeed, safetySecs)
	local inside = (reach or 150) + HuskarRules.REACH_BUFFER - (dist or 0)
	if inside <= 0 then
		return 0
	end
	local gain = math.max(HuskarRules.RUN_MIN_GAIN, (moveSpeed or 0) - HuskarRules.CHASE * (enemySpeed or 0))
	local secs = math.min(HuskarRules.RUN_CAP, inside / gain)
	if safetySecs ~= nil and safetySecs < secs then
		secs = math.max(0, safetySecs)
	end
	return secs
end

-- The fight read. s:
--   health, maxHealth, regen, moveSpeed   his live values
--   laning        the laning stage (DotaTime under LANING_SECONDS)
--   broken        his passives are broken
--   enemies       { { dps =, dist =, reach =, moveSpeed =, onUs = }, ... }: the enemy heroes near; onUs: its attack
--                 target is him or it damaged him in the last 2 s
--   measuredLoss  LossRate (nil: unknown)
--   towerDps, towerSecs   a tower that shoots him: its damage per second on him, the seconds to leave its range
--   creepDps, creeps      the enemy lane creeps whose attack target he is: their damage per second on him, their count
--   allyCreeps    our lane creeps near him (counted only while enemy creeps are on him; nil: unknown)
--   ours, foes    he and our heroes within ALLY_RADIUS; the enemy heroes within NEAR_RADIUS, seen or seen a moment
--                 ago. foes >= ours + OUTNUMBER is outnumbered: no kill verdict, no commit, and the floor counts
--                 nearDps in full
--   heroHit       a hero damaged him in the last 2 s (also one he cannot see)
--   nearHeroes, nearDps   the enemy heroes within NEAR_RADIUS, on him or not: their count and damage per second
--   targetInRange the hero toKill is about stands within his attack range + STAND_SLACK
--   rooted        he cannot walk
--   solo          exactly one enemy hero is near (seen or seen a moment ago), SOLO_TIME into the game or he holds
--                 an Armlet: with a measured loss, that loss replaces the engine's estimate (its 3 s estimate of
--                 one hero was six times the measured loss in game 77ed2d5)
--   commit        a Life Break's commit (solo or lb-group) is running (CommitEnd): the verdict is kill
--   safetySecs    see RunSeconds
--   toKill        seconds for him and the allies hitting it to kill the hero he kills fastest in reach (nil: none)
-- Returns { verdict, why, health, hpRatio, floor, runDmg, runSecs, dps, net, measured, toDie, toDieAll, toKill, onUs,
-- creeps, nearHeroes, solo, foes, outnumbered, noTarget, laning }. The wider hero count is in toDieAll (kill, stand)
-- and the early leaves; the floor and runDmg stay on what is on him, or he would leave every fight at full HP, except
-- the floor when he is outnumbered.
function HuskarRules.FightRead(s)
	local health = s.health or 0
	local maxHealth = math.max(1, s.maxHealth or 1)
	local regen = math.max(0, s.regen or 0)
	local estimate, onUs, runEstimate, runSecs = 0, 0, 0, 0
	for _, enemy in ipairs(s.enemies or {}) do
		if enemy.onUs then
			onUs = onUs + 1
			local dps = math.max(0, enemy.dps or 0)
			estimate = estimate + dps
			local secs = HuskarRules.RunSeconds(enemy.dist, enemy.reach, enemy.moveSpeed, s.moveSpeed, s.safetySecs)
			runEstimate = runEstimate + dps * secs
			if secs > runSecs then
				runSecs = secs
			end
		end
	end
	local towerDps = math.max(0, s.towerDps or 0)
	if towerDps > 0 then
		local towerSecs = math.min(HuskarRules.RUN_CAP, math.max(0, s.towerSecs or 0))
		runEstimate = runEstimate + towerDps * towerSecs
		if towerSecs > runSecs then
			runSecs = towerSecs
		end
	end
	local creepDps = math.max(0, s.creepDps or 0)
	if creepDps > 0 then
		local creepSecs = HuskarRules.CREEP_RUN_SECONDS
		if s.safetySecs ~= nil and s.safetySecs < creepSecs then
			creepSecs = math.max(0, s.safetySecs)
		end
		runEstimate = runEstimate + creepDps * creepSecs
		if creepSecs > runSecs then
			runSecs = creepSecs
		end
	end
	local gross = estimate + towerDps + creepDps
	local measured = math.max(0, s.measuredLoss or 0)
	local soloMeasured = s.solo == true and s.measuredLoss ~= nil and towerDps <= 0
	local net = math.max(gross - regen, measured, 0)
	local runDmg = math.max(runEstimate - regen * runSecs, measured * runSecs, 0)
	local burst = math.max(gross, measured)
	local nearHeroes = math.max(onUs, s.nearHeroes or 0)
	local allDps = math.max(0, s.nearDps or 0) + towerDps + creepDps
	local netAll = math.max(net, allDps - regen)
	-- Enemy heroes around him, seen or just seen (foes), against him and our heroes near (ours).
	local foes = math.max(0, s.foes or 0)
	local around = math.max(nearHeroes, foes)
	local outnumbered = foes >= math.max(1, s.ours or 1) + HuskarRules.OUTNUMBER
	if outnumbered then
		-- He is the one they turn on: the floor counts every hero near, not only the ones on him (game 129 t=1805).
		burst = math.max(burst, allDps)
	end
	if soloMeasured then
		-- One hero and a measurement: what he really loses (regen is inside it) decides.
		net, runDmg, burst, netAll = measured, measured * runSecs, measured, measured
	end
	local toDie = net > 0 and health / net or 99
	local toDieAll = netAll > 0 and health / netAll or 99
	local lastSecs = measured > 0 and health / measured or 99
	local floor = math.max(
		HuskarRules.FLOOR_RUN * runDmg,
		HuskarRules.FLOOR_BURST_SECONDS * burst,
		s.laning and HuskarRules.LANE_FLOOR_HP or 0
	)
	local read = {
		health = health,
		hpRatio = health / maxHealth,
		floor = floor,
		runDmg = runDmg,
		runSecs = runSecs,
		dps = gross,
		net = net,
		measured = measured,
		toDie = toDie,
		toDieAll = toDieAll,
		toKill = s.toKill,
		onUs = onUs,
		creeps = s.creeps or 0,
		nearHeroes = nearHeroes,
		solo = soloMeasured,
		foes = foes,
		outnumbered = outnumbered,
		noTarget = false,
		laning = s.laning == true,
	}
	local slowed = (s.moveSpeed or 300) <= HuskarRules.CORNERED_SPEED
	if s.commit and not s.broken and not outnumbered then
		read.verdict, read.why = "kill", "commit"
	elseif onUs == 0 and towerDps <= 0 and creepDps <= 0 and measured <= 0 and not s.heroHit then
		read.verdict, read.why = "clear", "nobody"
	elseif s.broken then
		read.verdict, read.why = "generic", "break"
	elseif
		s.toKill ~= nil
		and s.targetInRange
		and not outnumbered
		and s.toKill <= HuskarRules.TAKE_MARGIN * toDieAll
	then
		read.verdict, read.why = "kill", "wins"
	elseif health <= runDmg then
		-- By the estimate he does not walk out alive. The estimate alone is no reason to stop walking (game 128): he
		-- stands only with a hero inside his attack range and a reason of its own.
		if s.targetInRange and s.toKill ~= nil and s.toKill <= toDieAll then
			read.verdict, read.why = "stand", "takes-one"
		elseif s.targetInRange and lastSecs <= HuskarRules.LAST_SECONDS then
			read.verdict, read.why = "stand", "last-will"
		elseif s.targetInRange and s.rooted then
			read.verdict, read.why = "stand", "cornered"
		elseif s.targetInRange and slowed then
			read.verdict, read.why = "stand", "slowed"
		else
			read.verdict, read.why = "leave", "no-exit"
		end
	elseif s.laning and around >= HuskarRules.EARLY_LEAVE_ENEMIES and (s.creeps or 0) > 0 and s.allyCreeps == 0 then
		-- Two heroes and their wave on him, no wave of ours: there is nothing to trade with (game 129 t=436-438).
		read.verdict, read.why = "leave", "lane-wave"
	elseif s.laning and around >= HuskarRules.EARLY_LEAVE_ENEMIES and read.hpRatio <= HuskarRules.EARLY_LEAVE_HP then
		read.verdict, read.why = "leave", "early-two"
	elseif health <= floor then
		read.verdict, read.why = "leave", "floor"
	elseif
		s.laning
		and around >= HuskarRules.EARLY_LEAVE_ENEMIES
		and onUs > 0
		and s.toKill == nil
		and net >= HuskarRules.EARLY_FAST_RATE * maxHealth
		and health - HuskarRules.EARLY_LOOKAHEAD * net <= HuskarRules.EARLY_LEAVE_HP * maxHealth
	then
		-- Two heroes, one on him, none in his reach, and the 60% line a few seconds away (game 130 t=399-402).
		read.verdict, read.why = "leave", "early-fast"
	else
		read.verdict, read.why = "trade", "above-floor"
		-- A hero hits him and he has nobody in his reach, nor a creep on him to hit: no trade (game 129 t=608-611).
		-- Not the solo read: against one hero his measured loss already decided to stay, and the shared rules would
		-- send him off on the estimate again (build 77ed2d5 t=2656: the lone target in Eul's, nobody to hit).
		read.noTarget = s.toKill == nil and (s.creeps or 0) == 0 and not soloMeasured
	end
	return read
end

-- Holds across thinks. state: the caller's table for this bot (changed in place): standAt, leave = { start, at,
-- floor }.
--   read          FightRead's answer
--   enemiesNear   enemy heroes within the reader's radius (at least 1 while a hero hit him in the last 2 s: a
--                 think that sees no attacker must not drop a leave; game 128 t=173-174 flipped five times a second)
-- Returns verdict, why (a kept verdict's why is "held").
function HuskarRules.Settle(state, now, read, enemiesNear)
	local verdict, why = read.verdict, read.why
	if verdict == "generic" then
		state.standAt, state.leave = nil, nil
		return verdict, why
	end
	if verdict == "stand" then
		state.standAt, state.leave = now, nil
		return verdict, why
	end
	if verdict == "kill" then
		state.standAt, state.leave = nil, nil
		return verdict, why
	end
	if state.standAt ~= nil then
		-- Kept only against a read that still has him under the walk-out damage, with a hero still in his reach
		-- (toKill). Any read that lets him walk out (a leave on the floor, a trade) ends it at once: game 128
		-- t=1718, a held stand at 59% with runDmg 249 turned the hard retreat off.
		if
			verdict == "leave"
			and why == "no-exit"
			and read.toKill ~= nil
			and now - state.standAt < HuskarRules.STAND_HOLD
		then
			return "stand", "held"
		end
		state.standAt = nil
	end
	if verdict == "leave" then
		if state.leave == nil then
			state.leave = { start = now, floor = read.floor or 0 }
		elseif (read.floor or 0) > state.leave.floor then
			state.leave.floor = read.floor
		end
		state.leave.at = now
		if why == "early-two" or why == "lane-wave" or why == "early-fast" then
			state.leave.early = true
		end
		return verdict, why
	end
	local leave = state.leave
	if leave ~= nil then
		local keep = (enemiesNear or 0) > 0
			and (
				now - leave.at < HuskarRules.LEAVE_HOLD
				or now - leave.start < HuskarRules.LEAVE_MAX and (read.health or 0) <= HuskarRules.REENGAGE * leave.floor
				or leave.early
					and now - leave.start < HuskarRules.EARLY_HOLD_MAX
					and read.laning
					and math.max(read.nearHeroes or 0, read.foes or 0) >= HuskarRules.EARLY_LEAVE_ENEMIES
					and (read.hpRatio or 1) < HuskarRules.EARLY_RETURN_HP
			)
		if keep then
			return "leave", "held"
		end
		state.leave = nil
	end
	return verdict, why
end

-- Does he hit back now (an attack order of his own, over the active mode's orders)?
--   stand                 always: the hero he kills fastest in reach, else a creep that hits him
--   trade / kill          only while enemy lane creeps hit him and no lane creep of ours is near (the laning mode
--                         walked him away from that wave, or stood still, with no attack for 26 s: live game df7ed7d
--                         t=301-309). With a wave of ours he last-hits and harasses as before.
function HuskarRules.HitsBack(verdict, creeps, allyCreeps)
	if verdict == "stand" then
		return true
	end
	if verdict == "trade" or verdict == "kill" then
		return (creeps or 0) > 0 and (allyCreeps or 0) == 0
	end
	return false
end

-- The retreat desire after the read (the wrap around the retreat mode's GetDesire).
--   tag       the retreat rule that gave `desire` (RetreatTag; 0 or 142: none, so a positive desire is a hold or a
--             lift added outside it)
--   noTarget  the read's flag: a trade with no enemy hero in his reach and no creep on him
-- A leave is LEAVE_DESIRE. In a stand or a kill every HP rule gives no retreat. In a trade the hard retreat
-- (outnumbered while attacking) keeps its say: game 128 skipped it 13 times and he was dead within 5 s in 7 of them.
-- In a trade with nothing to hit every rule keeps its say (game 129: about half of the 108 skipped HP-formula
-- retreats).
--   outTrades the damage read (OutTrades: true, false, or nil when the caller has none). Live game 7132d75 (maintainer,
--             2026-12-13, quoted at COMMIT_MARGIN): the hard retreat (outnumbered while attacking) and a lift added
--             outside the rules defer to it. In a trade they give no retreat only while it says he out-trades; in a
--             kill only while it does not say he loses (a commit is ended by the same read, CommitEnd); in a stand
--             never. With nil the rules of game 128 / 129 stand: a trade keeps the hard retreat, a kill skips it.
--   inner     the desire the retreat rules gave (bot._retreatDesireNow) before a lift outside them: the duel rules'
--             leave lift and retreat hold (PR #330) and the mode hold. A desire above it on a tag that is no HP rule
--             is a lift ("lift"), and it defers like the hard retreat. nil: none known.
-- Returns the desire, and the name of the HP rule that was skipped (nil: none).
local function DefersToRead(verdict, outTrades)
	if verdict == "stand" then
		return true
	end
	if verdict == "kill" then
		return outTrades ~= false
	end
	return verdict == "trade" and outTrades == true
end
function HuskarRules.RetreatDesire(verdict, tag, desire, noTarget, outTrades, inner)
	if verdict == "leave" then
		return math.max(desire, HuskarRules.LEAVE_DESIRE), nil
	end
	if verdict == "trade" and noTarget then
		return desire, nil
	end
	if (verdict ~= "stand" and verdict ~= "trade" and verdict ~= "kill") or desire <= 0 then
		return desire, nil
	end
	local rule = HuskarRules.HP_RULES[tag]
	if rule == nil and (tag == 0 or tag == 142) then
		rule = "hold"
	end
	if rule == nil then
		if inner ~= nil and desire > inner + 0.01 and DefersToRead(verdict, outTrades) then
			return math.max(0, inner), "lift"
		end
		return desire, nil
	end
	if rule == "hard-retreat" and not DefersToRead(verdict, outTrades) then
		return desire, nil
	end
	return 0, rule
end

-- The damage read: his floor and his time to die on the HP he measured losing per second (every source, regen inside
-- it, his own costs out). health: his HP; measured: that loss (nil or 0: none measured); laning: the laning stage.
-- Returns toDie (99 with no loss), floor.
function HuskarRules.DamageRead(health, measured, laning)
	measured = math.max(0, measured or 0)
	local floor = math.max(HuskarRules.FLOOR_BURST_SECONDS * measured, laning and HuskarRules.LANE_FLOOR_HP or 0)
	if measured <= 0 then
		return 99, floor
	end
	return math.max(0, (health or 0) - floor) / measured, floor
end

-- Does he out-trade the fight he is in? s: { health, measured (nil: none), toKill (the hero he kills fastest in reach;
-- nil: none), inRange (that hero is inside his attack range), outnumbered (the read's two-hero deficit), foes (enemy
-- heroes within NEAR_RADIUS, seen or just seen), laning, commit (a Life Break's commit runs: CommitEnd already asked
-- the same question this think) }.
-- Returns true (he out-trades: toKill + COMMIT_MARGIN is under the damage read's toDie), false (he does not, or he is
-- outnumbered), or nil when the read has no answer: more than TRADE_MAX_FOES enemy heroes near (maintainer: "huskar
-- can solo or 1v2"; games 128 / 129: the hard retreat with four or five in sight), nobody inside his attack range, or
-- no measured loss yet (game 129 t=2122-2125 read dpsMeas=0 while he went from 2090 to 996 HP). RetreatDesire: in a
-- trade only true defers, in a kill everything but false. Also toDie.
HuskarRules.TRADE_MAX_FOES = 2
function HuskarRules.OutTrades(s)
	local toDie = HuskarRules.DamageRead(s.health, s.measured, s.laning)
	if s.commit then
		return true, toDie
	end
	if s.outnumbered then
		return false, toDie
	end
	if (s.foes or 0) > HuskarRules.TRADE_MAX_FOES or s.toKill == nil or not s.inRange or (s.measured or 0) <= 0 then
		return nil, toDie
	end
	return s.toKill + HuskarRules.COMMIT_MARGIN < toDie, toDie
end

-- Life Break's slow on the target in seconds, per level (the special value when it reads, else the datafeed table).
function HuskarRules.LifeBreakSlow(special, level)
	if special ~= nil and special > 0 then
		return special
	end
	local slow = HuskarRules.LIFE_BREAK_SLOW
	return slow[math.max(1, math.min(#slow, level or 1))]
end

-- Does a Life Break the gate let through start a group commit ("lb-group")? s: { why (the gate's), enemies (enemy
-- heroes at the target, it included), others (enemy heroes near him not at the target), toKill (seconds to kill the
-- target after the jump's damage; nil: unknown), slow (LifeBreakSlow), late (DotaTime >= SOLO_TIME), armlet (he
-- holds one), laning }. Not after a solo cast (that commit is the solo rule's) nor in a stand (a fight to the death
-- already). Who hits him does not count (maintainer, 2026-12-13). Like the solo rule only from SOLO_TIME or with an
-- Armlet ("mid/late game"), and never in the laning stage, where two heroes are an early leave (EARLY_LEAVE_HP).
-- Returns ok, why ("yes", or what is missing: "gate", "alone", "lane", "early", "slow").
function HuskarRules.GroupCommit(s)
	if s.why ~= "above-floor" and s.why ~= "kill" then
		return false, "gate"
	end
	if (s.enemies or 0) + (s.others or 0) < 2 then
		return false, "alone"
	end
	if s.laning then
		return false, "lane"
	end
	if not (s.late or s.armlet) then
		return false, "early"
	end
	if s.toKill == nil or s.toKill >= (s.slow or 0) + HuskarRules.GROUP_KILL_SLACK then
		return false, "slow"
	end
	return true, "yes"
end

-- May he pay an HP cost now (Inner Fire)? s: { verdict, health, cost, floor, runDmg, commit }.
--   commit  yes while the cost does not kill him (a Life Break's commit: the disarm and the spears are the
--           fight he jumped into, and the floor may still come from the engine's estimate)
--   stand   yes while the cost does not kill him (the disarm is his time to die)
--   leave   yes while he still outlives the walk out after it (the disarm and knockback help the leave), and yes
--           when he is already under the walk-out damage ("no-exit": the disarm is what gets him out; before game
--           128 that read was a stand, which paid)
--   else    only when his HP after the cost stays above the floor (maintainer, 2026-12-12: "make mana always full but
--           we must gate low HP rule")
-- Returns ok, why.
function HuskarRules.CostGate(s)
	local health, cost = s.health or 0, math.max(0, s.cost or 0)
	if cost >= health then
		return false, "lethal"
	end
	if s.commit then
		return true, "commit"
	end
	if s.verdict == "stand" then
		return true, "stand"
	end
	if s.verdict == "leave" then
		local runDmg = s.runDmg or 0
		if health <= runDmg then
			return true, "no-exit"
		end
		if health - cost > runDmg then
			return true, "leave"
		end
		return false, "run"
	end
	if health - cost > (s.floor or 0) then
		return true, "above-floor"
	end
	return false, "floor"
end

-- Inner Fire on creeps: the HP share left after the cost.
function HuskarRules.SpamGate(health, maxHealth, cost)
	return ((health or 0) - math.max(0, cost or 0)) / math.max(1, maxHealth or 1) >= HuskarRules.SPAM_HP
end

-- Life Break's HP share at an ability level (the special value when it reads, else the datafeed table).
function HuskarRules.LifeBreakShare(special, level)
	if special ~= nil and special > 0 and special < 1 then
		return special
	end
	local share = HuskarRules.LIFE_BREAK_SHARE
	return share[math.max(1, math.min(#share, level or 1))]
end

-- Does the solo rule apply to a Life Break (maintainer, 2026-12-13, quoted at the top)? Returns "yes", or the first
-- thing that is missing: "enemies" (more than one enemy hero at the target), "others" (another one near him),
-- "tower" (a tower covers the target), "early" (before SOLO_TIME without an Armlet), "hidden" (none of ours near,
-- s.alliesNear, and SOLO_HIDDEN enemy heroes out of sight that could be at the target, s.hidden: game 130 t=3478),
-- "break" (his passives are off), "dies-first" (his measured loss kills him before the target dies).
function HuskarRules.SoloEntry(s, hpAfter)
	if (s.enemies or 0) > 1 then
		return "enemies"
	end
	if (s.others or 0) > 0 then
		return "others"
	end
	if (s.towerDps or 0) > 0 then
		return "tower"
	end
	if not (s.late or s.armlet) then
		return "early"
	end
	if (s.hidden or 0) >= HuskarRules.SOLO_HIDDEN and (s.alliesNear or 0) == 0 then
		return "hidden"
	end
	if s.broken then
		return "break"
	end
	local measured = math.max(0, s.measured or 0)
	if measured > 0 and s.toKill ~= nil and hpAfter / measured < s.toKill then
		return "dies-first"
	end
	return "yes"
end

-- May he walk in with Life Break? s:
--   verdict    the fight read's verdict (nil / "clear": nobody on him yet)
--   health, maxHealth, cost, share (the cost as a share of his HP), regen, laning
--   entryDps   the damage per second waiting at the target: every visible enemy hero within ENTRY_RADIUS of it (its
--              3 s estimate or its plain attacks, whichever is more; only its plain attacks while it is hitting a
--              building or a creep), and never less than what is already on him
--   towerDps   an enemy tower that covers the target: its damage per second on him
--   enemies, ours   the enemy heroes within ENTRY_COUNT_RADIUS of the target (seen, or seen a moment ago); our
--              heroes within ENTRY_ALLY_RADIUS of it, him included
--   others     enemy heroes near him that are not at the target
--   late, armlet, broken, measured   the solo rule's inputs (SoloEntry): DotaTime >= SOLO_TIME, he holds an Armlet,
--              his passives are broken, his measured loss per second (nil: none)
--   hidden, alliesNear   the solo rule's inputs too: enemy heroes out of sight, not counted above, that could be at the
--              target; our heroes within SOLO_ALLY_RADIUS of him or ENTRY_ALLY_RADIUS of the target
--   toKill     seconds to kill the target after Life Break's damage (nil: unknown)
-- In this order: never into more than ours + ENTRY_OUTNUMBER enemy heroes. A kill within KILL_SECONDS goes. Alone
-- against one hero with two more out of sight nothing else goes ("solo-hidden"). Against one hero the solo rule goes
-- ("solo"): the cost is a share of his current HP (datafeed hero_id=59:
-- health_cost_percent 0.32 / 0.38 / 0.44), so low HP is no reason to hold it. In a stand or a leave nothing else
-- goes. Otherwise his HP after the cost has to stay above the floor he will have there, capped by ENTRY_FLOOR_CAP in
-- an even or better fight. Returns ok, why, floor, hpAfter, entryDps (the damage per second the floor was made
-- of), solo (SoloEntry's answer).
function HuskarRules.EntryGate(s)
	local health = s.health or 0
	local hpAfter = health - math.max(0, s.cost or 0)
	local ours = math.max(1, s.ours or 1)
	local enemies = s.enemies or 0
	local towerDps = math.max(0, s.towerDps or 0)
	local entryDps = math.max(0, s.entryDps or 0) + towerDps
	local runDmg = math.max(0, entryDps - math.max(0, s.regen or 0)) * HuskarRules.ENTRY_RUN_SECONDS
	local floor = math.max(HuskarRules.FLOOR_RUN * runDmg, HuskarRules.FLOOR_BURST_SECONDS * entryDps)
	if ours >= enemies and towerDps <= 0 and s.maxHealth ~= nil and s.share ~= nil then
		floor = math.min(floor, HuskarRules.ENTRY_FLOOR_CAP * s.maxHealth * (1 - s.share))
	end
	floor = math.max(floor, s.laning and HuskarRules.LANE_FLOOR_HP or 0)
	local solo = HuskarRules.SoloEntry(s, hpAfter)
	if s.verdict == "stand" then
		-- A stand is a fight to the death and the cost is a share of his current HP, so it cannot kill him: the jump
		-- is part of the fight, outnumbered or not (game 129: until then only a jump that killed went).
		return true, "stand", floor, hpAfter, entryDps, solo
	end
	if enemies > ours + HuskarRules.ENTRY_OUTNUMBER then
		return false, "outnumbered", floor, hpAfter, entryDps, solo
	end
	if s.toKill ~= nil and s.toKill <= HuskarRules.KILL_SECONDS then
		return true, "kill", floor, hpAfter, entryDps, solo
	end
	if solo == "hidden" then
		-- One hero in sight, none of ours near and two more that could be there: no jump on the floor either (game 130
		-- t=3478 had hpAfter=1500 over floor=1136, and the cost left him 1500 HP against three).
		return false, "solo-hidden", floor, hpAfter, entryDps, solo
	end
	if solo == "yes" then
		return true, "solo", floor, hpAfter, entryDps, solo
	end
	if s.verdict == "leave" then
		return false, "leaving", floor, hpAfter, entryDps, solo
	end
	if hpAfter > floor then
		return true, "above-floor", floor, hpAfter, entryDps, solo
	end
	-- A skip the solo rule would have lifted but for Break or his measured loss is named after that, so a
	-- `why=floor` against one hero with no tower can only come from before SOLO_TIME without an Armlet.
	if solo == "break" or solo == "dies-first" then
		return false, "solo-" .. solo, floor, hpAfter, entryDps, solo
	end
	return false, "floor", floor, hpAfter, entryDps, solo
end

-- Does a Life Break's commit (solo or lb-group) end now? c:
--   now, start     DotaTime, and when the cast went out
--   broken         his passives are broken
--   targetAlive    the target is alive
--   targetDist     its distance (nil: it has not been seen for a moment)
--   outnumbered    the read's two-hero deficit (three enemy heroes on him alone): no commit verdict either (FightRead)
--   health, measured, toKill, laning   his HP, his measured loss per second (nil: none; never the engine's
--                  estimate), the seconds to kill the target (nil: unknown), the laning stage
-- Returns nil while it runs, else why it ends: "break", "target-dead", "out-of-reach", "outnumbered", "damage" (the
-- damage read: toKill + COMMIT_MARGIN is not under his time to die above his floor), "timeout"; and the damage read's
-- toDie. Who hits him, and how many, is no end by itself (maintainer, 2026-12-13, quoted at COMMIT_MARGIN; until then a
-- second enemy hero near ended a solo commit, "second-hero", and "dies-first" had no floor and no margin).
function HuskarRules.CommitEnd(c)
	local toDie = HuskarRules.DamageRead(c.health, c.measured, c.laning)
	if c.broken then
		return "break", toDie
	end
	if not c.targetAlive then
		return "target-dead", toDie
	end
	if c.targetDist == nil or c.targetDist > HuskarRules.COMMIT_REACH then
		return "out-of-reach", toDie
	end
	if c.outnumbered then
		return "outnumbered", toDie
	end
	if (c.measured or 0) > 0 and c.toKill ~= nil and c.toKill + HuskarRules.COMMIT_MARGIN >= toDie then
		return "damage", toDie
	end
	if c.now - c.start >= HuskarRules.COMMIT_MAX then
		return "timeout", toDie
	end
	return nil, toDie
end

-- His measured loss with what the fight read may use of it: the last one for MEASURE_KEEP seconds while a new one
-- cannot be made, less the Armlet's drain while it is on. raw: LossRate's answer (nil: none); last, lastAt: the
-- last answer and its time. Returns the loss (nil: none), and last, lastAt to keep.
function HuskarRules.Measured(raw, now, last, lastAt, armletOn)
	if raw ~= nil then
		last, lastAt = raw, now
	elseif last ~= nil and lastAt ~= nil and now >= lastAt and now - lastAt <= HuskarRules.MEASURE_KEEP then
		raw = last
	else
		last, lastAt = nil, nil
	end
	if raw ~= nil and armletOn then
		raw = math.max(0, raw - HuskarRules.ARMLET_DRAIN)
	end
	return raw, last, lastAt
end

-- Is his walk out watched? A leave, or the retreat mode (retreating) with something on him: any verdict but "clear"
-- (nothing on him: at the fountain standing still is normal) and "stand" (he fights there). Game 130 t=494-499: the
-- retreat mode ran on a tower rule from 96% HP in a trade read, and he stood still until the leave began at 49%.
function HuskarRules.LeaveWatched(verdict, retreating)
	return verdict == "leave" or retreating == true and verdict ~= nil and verdict ~= "clear" and verdict ~= "stand"
end

-- A walk out that does not walk (game 130 t=493-502: 66 units in 8 s of retreat mode, in an enemy tower's reach).
-- moved: the units he moved over the last `secs` seconds; disabled: he cannot walk now (rooted, stunned, hexed,
-- channeling, casting); retreating: the retreat mode is active. True: he orders his own walk out (huskar_fight.lua
-- LeaveWalk).
function HuskarRules.LeaveStuck(verdict, moved, secs, disabled, retreating)
	return HuskarRules.LeaveWatched(verdict, retreating)
		and not disabled
		and (secs or 0) >= HuskarRules.LEAVE_STUCK_SECONDS
		and (moved or 0) < HuskarRules.LEAVE_STUCK_MOVE
end

-- Burning Spear on a hero (live game 132, maintainer at about 4:00: "huskar attack cancelling to a hero, not actually
-- hit muerta"). The spear is an attack modifier (npc_dota_hero_huskar.txt: huskar_burning_spear is UNIT_TARGET |
-- AUTOCAST | ATTACK, cast point 0), so a spear order is an attack order: from 600-700 away he walks 200-300 first and
-- then swings (AttackAnimationPoint 0.3). The laning mode's own orders (the wait spot, lh-prep, the harass reset, the
-- last-hit overlay) replaced it before the swing: t=232-249 four harass spears on Muerta and Shadow Demon from 632-696
-- away, and Muerta's HP went up (0.76 to 0.81). Now the order holds his other orders (the cast hold that pauses our
-- mode Thinks and the item think, global_overrides.lua OhaCastGuard) until the swing is out.
-- Game data, npc_dota_hero_huskar.txt (2026-12-11): AttackRange 400, AttackAnimationPoint 0.3, ProjectileSpeed 1400,
-- MovementSpeed 290.
HuskarRules.SPEAR_ATTACK_POINT = 0.3
HuskarRules.SPEAR_PROJECTILE_SPEED = 1400
-- Judgement values: the hold's margin past the attack point, its cap (a target walking away is not chased longer),
-- the earliest result check and its margin past the projectile's flight, and how long a harass spear on the same hero
-- waits after one that timed out without a hit (the lane gets its orders back instead of a chase).
HuskarRules.SPEAR_HOLD_MARGIN = 0.1
HuskarRules.SPEAR_HOLD_CAP = 1.5
HuskarRules.SPEAR_RESULT_MIN = 1.2
HuskarRules.SPEAR_RESULT_MARGIN = 0.2
HuskarRules.SPEAR_RETRY_SECONDS = 2

-- Seconds he walks before the target is in his attack range: (dist - attackRange) / moveSpeed, never negative.
function HuskarRules.SpearWalkSeconds(dist, attackRange, moveSpeed)
	local walk = math.max(0, (dist or 0) - (attackRange or 400))
	return walk / math.max(100, moveSpeed or 290)
end

-- How long a spear order on a hero holds his other orders: the walk, the attack point and a margin, capped.
-- attackPoint: nil reads SPEAR_ATTACK_POINT.
function HuskarRules.SpearHoldSeconds(dist, attackRange, moveSpeed, attackPoint)
	local secs = HuskarRules.SpearWalkSeconds(dist, attackRange, moveSpeed)
		+ (attackPoint or HuskarRules.SPEAR_ATTACK_POINT)
		+ HuskarRules.SPEAR_HOLD_MARGIN
	return math.min(HuskarRules.SPEAR_HOLD_CAP, secs)
end

-- Seconds after the order when his swing can be out: the hold without its margin.
function HuskarRules.SpearSwingSeconds(hold)
	return math.max(0, (hold or 0) - HuskarRules.SPEAR_HOLD_MARGIN)
end

-- When the result of a spear is read: after the hold, the projectile's flight over his attack range and a margin, and
-- never before SPEAR_RESULT_MIN.
function HuskarRules.SpearResultSeconds(hold, attackRange)
	local flight = (attackRange or 400) / HuskarRules.SPEAR_PROJECTILE_SPEED
	return math.max(HuskarRules.SPEAR_RESULT_MIN, (hold or 0) + flight + HuskarRules.SPEAR_RESULT_MARGIN)
end

-- Did the spear land? s: { has0, stacks0, left0 } at the order, hp0 when his swing could first be out, and { has,
-- stacks, left, hp } now, where has /
-- stacks / left are modifier_huskar_burning_spear_debuff on the target (present, stack count, seconds left). The burn
-- may already be on the target from an earlier spear, so presence alone is not a hit: a new burn, one more stack or a
-- refreshed duration is (how the stacks and the duration move per spear is unverified on the bot API). An HP drop of
-- more than SPEAR_HIT_HP counts too, but only once his swing can be out (s.swingOut: the hold's walk + attack point
-- passed): during the walk a creep's or an ally's hit would read as his spear. An ally's damage after that still reads
-- the same; the log says which (by=). Returns "debuff", "hp" or nil.
HuskarRules.SPEAR_HIT_HP = 5
HuskarRules.SPEAR_REFRESH = 0.5
function HuskarRules.SpearHit(s)
	if s.has and not s.has0 then
		return "debuff"
	end
	if s.has and ((s.stacks or 0) > (s.stacks0 or 0) or (s.left or 0) > (s.left0 or 0) + HuskarRules.SPEAR_REFRESH) then
		return "debuff"
	end
	if s.swingOut and s.hp ~= nil and s.hp0 ~= nil and s.hp < s.hp0 - HuskarRules.SPEAR_HIT_HP then
		return "hp"
	end
	return nil
end

-- Does the hold end now? s: { now, holdUntil, gone (the target handle is gone or dead), unseen, hit (SpearHit gave a
-- reason), verdict (the fight read's), retreating (the retreat mode is active: its Think is not paused by the hold,
-- and his own escape spells and leave walk are) }. Returns the reason ("dead" | "unseen" | "hit" | "leave" | "retreat"
-- | "time") or nil.
function HuskarRules.SpearHoldEnd(s)
	if s.gone then
		return "dead"
	end
	if s.unseen then
		return "unseen"
	end
	if s.hit then
		return "hit"
	end
	if s.verdict == "leave" then
		return "leave"
	end
	if s.retreating then
		return "retreat"
	end
	if (s.now or 0) >= (s.holdUntil or 0) then
		return "time"
	end
	return nil
end

-- Is a harass spear on a hero held back? verdict: the fight read's; sameTarget: the hero of the last spear that timed
-- out without a hit; now / missAt: when that was. Returns "leave" (the read says leave: the spear walk would replace
-- his walk out), "missed" (SPEAR_RETRY_SECONDS after a spear on the same hero timed out) or nil.
function HuskarRules.SpearHarassSkip(verdict, sameTarget, now, missAt)
	if verdict == "leave" then
		return "leave"
	end
	if sameTarget and missAt ~= nil and (now or 0) < missAt + HuskarRules.SPEAR_RETRY_SECONDS then
		return "missed"
	end
	return nil
end

-- Seconds without an attack inside an episode: his idle time, never longer than the episode (game 128 t=259: a
-- 2.4 s stand reported idleMax=89.9, the time since an attack long before it).
function HuskarRules.IdleIn(idle, now, start)
	return math.max(0, math.min(idle or 0, now - start))
end

-- The hero he hits in a stand: the one he kills fastest among those within his attack range + REACH_BUFFER (no
-- chase). candidates: { { toKill =, dist = }, ... }. Returns the index, or nil.
function HuskarRules.StandTarget(candidates, attackRange)
	local best, bestKill = nil, nil
	local reach = (attackRange or 400) + HuskarRules.REACH_BUFFER
	for index, candidate in ipairs(candidates or {}) do
		if (candidate.dist or math.huge) <= reach and candidate.toKill ~= nil then
			if bestKill == nil or candidate.toKill < bestKill then
				best, bestKill = index, candidate.toKill
			end
		end
	end
	return best
end

return HuskarRules
