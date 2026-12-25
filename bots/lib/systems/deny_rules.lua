-- Deny timing rules (#71, game 102, maintainer: "bots do cancel-animation when last hitting. do they also do that for
-- denies?"). Before, a deny started only once the allied creep's HP was at or below one of our hits, with no
-- prediction, early swing or cancel, and during our wind-up and projectile the enemy creeps or heroes often took it
-- first. Now a deny runs through the last-hit timing (LastHitTiming: predict the creep's HP when our hit lands, start
-- the swing early, cancel it at the last look when it would not kill). The pure parts; the API side is deny_timing.lua.
-- Tests: tests/test_deny_rules.lua.
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")

local DenyRules = {}

-- An allied creep can be denied below half its max HP (the engine refuses the attack order above it). The order is
-- given only below this share (the margin kept from the old deny pick). Whether the engine accepts an early swing that
-- starts above half HP and lands below it is unverified, so an early swing also waits for this share.
DenyRules.DENY_HP = 0.49

-- predictedHp, ourHit, incomingKills, allowEarly: as LastHitRules.Classify, for the moment our hit lands. dps: the
-- damage per second of the enemy lane creeps and towers hitting the creep. An early start needs something hitting it:
-- a creep nobody hits keeps its HP, so an early swing would be cancelled and held again and again (game 102, Sniper's
-- last hit). Returns "sure", "early" or nil.
function DenyRules.Classify(predictedHp, ourHit, incomingKills, allowEarly, dps)
	return LastHitRules.Classify(predictedHp, ourHit, incomingKills, allowEarly and (dps or 0) > 0)
end

-- An early deny start against a ranged enemy hero who can take the creep (#71, game 186: of Sniper's deny attempts
-- before 10:00, 8 of 11 missed and all 5 cancelled read killer=hero; most were early starts on a creep at 100-140 HP,
-- cancelled because it survived, and MudBot's Sniper last-hit it during our re-swing). With a visible enemy ranged
-- hero within its attack range of the creep and the creep above CONTEST_HITS of our hit, no early swing: the deny
-- waits for a sure read. A hero our swing beats (DenyRules.InRangeHero "beat") is not a contest.
-- creepHp: the creep's HP now; ourHit: our hit on it; heroGaps: each such hero's distance to the creep less its range.
-- Game 187: the same rule now covers last hits (LastHitRules.EarlyContested, shared values). Game 188: the deny pick
-- no longer applies it (deny_timing.lua): a contested deny may swing early again, to beat the enemy's last hit.
DenyRules.CONTEST_HITS = LastHitRules.CONTEST_HITS
DenyRules.CONTEST_GAP = LastHitRules.CONTEST_GAP
DenyRules.CONTEST_MIN_RANGE = LastHitRules.CONTEST_MIN_RANGE
function DenyRules.EarlyContested(creepHp, ourHit, heroGaps)
	return LastHitRules.EarlyContested(creepHp, ourHit, heroGaps)
end

-- Walk-in denies under hero harass (#71, game 103: 125 `deny missed launch=-1` against 120 `deny got`, 103 of the
-- misses walk-ins; Huskar walked in 4 times at 8:01-8:05 while Sniper and Dark Willow hit him and died at 8:10). The
-- creep's death is predicted from the enemy creeps and towers only, so an enemy hero's hit makes it die before our
-- walk ends, and the walk itself costs HP under harass.
-- WALK_MARGIN: a walk-in whose hit lands within this many seconds of the creep's predicted death is not opened.
DenyRules.WALK_MARGIN = 0.3
-- HARASS_SECONDS: a bot an enemy hero hit within this many seconds does not walk in for a deny.
DenyRules.HARASS_SECONDS = 2
-- CANCEL_CAP: after this many stopped swings on one deny the creep is taken only as a sure deny (#71 game 104 t=275:
-- Sniper's deny ended with cancels=4 while no creep hit him, so the last-hit cap under creep aggro did not apply).
DenyRules.CANCEL_CAP = 3

-- An enemy hero takes the creep before our hit lands (#71 game 104: the old "within its attack range + 150" skip fired
-- 120 times, at expect= 0.28-3.59 s (median 1.16), and denies fell from 54/115 to 35/81 at 5:00/10:00, Keeper of the
-- Light from 20 to 7 at 10:00). hero = { attacking (its attack target is the creep), distance, range, speed (move),
-- windup (attack point / attack speed, s), flight (its projectile's time to the creep, s; 0 for melee), hit (its hit on
-- the creep after armour), hp (the creep's HP now), dps (the enemy creeps' and towers' damage per second on it), first
-- and interval (attacking: s until its next hit lands, s per attack) }.
-- True when it is attacking the creep and its hits kill it by our landing (below), or when its hit lands (walk into range + wind-up + flight) before ours
-- (expect, s) and kills the creep then (hp - dps * that time <= hit): a hit that does not kill only helps our deny.
-- Second value: its time (0 when attacking it, nil when unknown).
-- #71 game 105: 72 of the 100 hero-near skips were a hero attacking the creep, skipped also when its hits would not
-- kill it (Keeper of the Light mid against Lina: 20 denies in game 103, 8 in game 105). An attacking hero now counts
-- only when its hits by our landing (the first at hero.first s, then one every hero.interval s; one when unknown) and
-- the creeps' and towers' damage by then kill the creep: hp - hits * hit - dps * expect <= 0, with hp the creep's HP
-- less the attacks in flight. Without hit or hp it still counts (unknown: no walk-in).
function DenyRules.HeroFirst(hero, expect)
	if hero.attacking then
		if type(hero.hit) ~= "number" or type(hero.hp) ~= "number" or type(expect) ~= "number" then
			return true, 0
		end
		local hits = 1
		if type(hero.interval) == "number" and hero.interval > 0 then
			local first = math.max(0, hero.first or 0)
			hits = first > expect and 0 or 1 + math.floor((expect - first) / hero.interval)
		end
		return hero.hp - hits * hero.hit - (hero.dps or 0) * expect <= 0, 0
	end
	if type(hero.distance) ~= "number" or type(hero.range) ~= "number" or type(expect) ~= "number" then
		return false, nil
	end
	local eta = math.max(0, hero.distance - hero.range) / math.max(100, hero.speed or 0)
		+ math.max(0, hero.windup or 0)
		+ math.max(0, hero.flight or 0)
	if eta >= expect then
		return false, eta
	end
	if type(hero.hit) == "number" and type(hero.hp) == "number" then
		return hero.hp - (hero.dps or 0) * eta <= hero.hit, eta
	end
	return true, eta
end

-- A deny whose swing was stopped CANCEL_CAP times: only a sure hit from then on.
function DenyRules.CancelCapped(cancels)
	return (cancels or 0) >= DenyRules.CANCEL_CAP
end

-- The walk-in's landing (#71 game 105): our walk to attack range, wind-up and flight, at least the delay the last-hit
-- code reads (Fu.GetAttackProDelayTime). That delay left out Sniper's walk until live game 170 (his walk-in misses read
-- expect=0.33-0.56) and leaves out a melee hero's first 50 units. walk: distance - attack range (0 in range); speed: move speed; windup: attack
-- point / attack speed; flight: the projectile's time over the attack range (0 for melee).
function DenyRules.WalkExpect(delay, walk, speed, windup, flight)
	local own = math.max(0, walk or 0) / math.max(100, speed or 0) + math.max(0, windup or 0) + math.max(0, flight or 0)
	return math.max(delay or 0, own)
end

-- When the other hitters kill the creep (#71 game 105: in 39 of the 87 walk-in misses with no attack the creep died
-- before our planned hit; the old estimate spread the enemy creeps' and towers' hits evenly over time and left heroes
-- out). hitters: one per hit source, { hit (after armour), first (s until its next hit lands), interval (s per attack;
-- nil: one hit only, an attack in flight), kind }. The hits are played in time order until the HP is gone. Returns the
-- time and the kind of the killing hit, or math.huge and nil when they do not kill it within DEATH_HORIZON s. Third
-- value (game 106 fix): the creep's HP just before the killing hit (nil when nothing kills it).
DenyRules.DEATH_HORIZON = 6
function DenyRules.DeathTime(hp, hitters)
	if hp <= 0 then
		return 0, nil
	end
	local queue = {}
	for _, hitter in ipairs(hitters or {}) do
		if type(hitter.hit) == "number" and hitter.hit > 0 then
			queue[#queue + 1] = {
				at = math.max(0, hitter.first or 0),
				hit = hitter.hit,
				interval = hitter.interval,
				kind = hitter.kind,
			}
		end
	end
	local left = hp
	for _ = 1, 200 do
		local soonest = nil
		for _, entry in ipairs(queue) do
			if entry.at ~= nil and (soonest == nil or entry.at < soonest.at) then
				soonest = entry
			end
		end
		if soonest == nil or soonest.at > DenyRules.DEATH_HORIZON then
			return math.huge, nil
		end
		local before = left
		left = left - soonest.hit
		if left <= 0 then
			return soonest.at, soonest.kind, before
		end
		if type(soonest.interval) == "number" and soonest.interval > 0 then
			soonest.at = soonest.at + math.max(0.1, soonest.interval)
		else
			soonest.at = nil
		end
	end
	return math.huge, nil
end

-- An in-range deny against an enemy hero's hit (#71 game 106: in-range denies got fell from 52 to 38, and 21 of the
-- 52 in-range misses were killed by an enemy hero; Keeper of the Light mid had 3 denies by 10:00, 10 of his 15
-- in-range misses killer=hero). Before, the in-range pick read the creep's death from the enemy creeps and towers
-- only, and an early swing needed a creep or tower hitting it, so a creep only Lina hit was waited on until her next
-- hit took it. delay: s until our hit lands if we swing now; death, kind, hpBefore: DenyRules.DeathTime over every
-- other hitter, enemy heroes included; ourHit: our hit after armour; sure: the pick already reads our hit as killing
-- it when it lands (that read and DeathTime count the creeps' swings apart, so then only a hero hit landing first
-- skips it). Returns
--   "hero-first"  an enemy hero's hit kills it before ours can: it lands first (death <= delay), or within
--                 BEAT_MARGIN after ours (game 108: thin beat races lost, e.g. huskar expect=0.60 death=0.68
--                 launch=-1; TA expect=0.34 death=0.42; game 109: launched beats still lost with death-expect
--                 ~0.13-0.22), or the creep's HP just before it is still at or above our hit (no moment when ours
--                 kills): skip the creep;
--   "beat"        its killing hit lands after ours by more than BEAT_MARGIN, with a moment before it when our hit
--                 kills: an early swing is allowed (the per-frame timing, which now counts the hero's coming hits,
--                 releases it then);
--   nil           no enemy hero's hit kills it (as before).
-- BEAT_MARGIN: a beat needs the hero's killing hit this many seconds after ours; below that the prediction noise
-- (anim, projectile) loses the race (game 108: 0.15, walk=0 killer=hero still 25; game 109: 32, so 0.25).
DenyRules.BEAT_MARGIN = 0.25
function DenyRules.InRangeHero(delay, death, kind, hpBefore, ourHit, sure)
	if kind ~= "hero" or type(death) ~= "number" or death == math.huge or type(delay) ~= "number" then
		return nil
	end
	if death <= delay + DenyRules.BEAT_MARGIN then
		return "hero-first"
	end
	if not sure and type(hpBefore) == "number" and type(ourHit) == "number" and hpBefore >= ourHit then
		return "hero-first"
	end
	return "beat"
end

-- A deny wind-up against a counted enemy-hero hit that would "survive" by a sliver (#71 game 108: among walk=0
-- hero-hit>0, got 2 vs miss/cancel 4; huskar t=51 cancel predicted=46 hit=45 hero-hit=46, then the hero took it on
-- the restart). At the last look, release instead of cancelling when the creep is within HERO_CLOSE of our hit after
-- the hero damage (absolute floor 8 HP): a restart loses the race. heroDamage: the hero hits counted this look (or
-- the attempt's hero-hit so far).
-- Game 109: why=hero-close never fired; 27/32 walk=0 killer=hero had hero=- / hero-hit=0 (hero not yet on the creep
-- at cancel), and 5 hero=beat fails often cancelled with launch=-1. beat: the pick already raced a hero — commit
-- within HERO_CLOSE_BEAT even with no chip this frame.
-- The "near" case (an enemy hero merely in attack range of the creep: commit within 0.45 of our hit, floor 20) is gone
-- (maintainer, live game 173: "sniper still attack too fast"). In mid it fired on nearly every look; Sniper's
-- release why=hero-close attempts before 10:00 ended got 10 of 38 (game 171: 4/15, 172: 1/6, 173: 5/17).
DenyRules.HERO_CLOSE = 0.15
DenyRules.HERO_CLOSE_FLOOR = 8
DenyRules.HERO_CLOSE_BEAT = 0.5
DenyRules.HERO_CLOSE_BEAT_FLOOR = 20
function DenyRules.HeroCloseRelease(predictedHp, ourHit, heroDamage, beat)
	if type(predictedHp) ~= "number" or type(ourHit) ~= "number" or ourHit <= 0 then
		return false
	end
	if predictedHp <= ourHit then
		return false
	end
	local damage = heroDamage or 0
	if damage <= 0 and not beat then
		return false
	end
	local slack = math.max(DenyRules.HERO_CLOSE_FLOOR, ourHit * DenyRules.HERO_CLOSE)
	if beat and damage <= 0 then
		slack = math.max(DenyRules.HERO_CLOSE_BEAT_FLOOR, ourHit * DenyRules.HERO_CLOSE_BEAT)
	end
	return predictedHp - ourHit <= slack
end

-- A walk-in already under way (#71 game 105: 63 of the 87 walk-in misses with no attack came within 3 s after a
-- deny-skip line of the same bot: the pick judged the walk again on every think, a hero-near or walk-late skip ended it
-- half way, and the attempt printed missed). The open test (DenyRules.WalkInSkip) is not run again: the walk goes on
-- unless an enemy hero hits the bot, or the creep now dies before our hit lands (no margin). nil: go on.
function DenyRules.WalkOnSkip(expect, death, harassed)
	if harassed then
		return "harassed"
	end
	if expect > death then
		return "walk-late"
	end
	return nil
end

-- Why a walk-in deny is not opened, or nil. expect: seconds until our hit lands (walk, turn, wind-up, flight); death:
-- seconds until the enemy creeps and towers kill the creep (LastHitRules.DeathEta); harassed: an enemy hero hit the
-- bot in the last HARASS_SECONDS; heroNear: an enemy hero takes the creep before our hit lands (DenyRules.HeroFirst).
-- Returns "walk-late", "harassed" or "hero-near".
function DenyRules.WalkInSkip(expect, death, harassed, heroNear)
	if expect + DenyRules.WALK_MARGIN > death then
		return "walk-late"
	end
	if harassed then
		return "harassed"
	end
	if heroNear then
		return "hero-near"
	end
	return nil
end

-- The end of a deny attempt, once the creep died: got (our deny count went up), else dropped (a walk-in the pick gave
-- up on before our attack, DenyRules.WalkOnSkip; game 105 counted those as missed), cancelled (we stopped a swing on
-- it, so the timing held and lost it) or missed (our hit was late or never went out).
function DenyRules.Result(got, cancels, dropped)
	if got then
		return "got"
	end
	if dropped then
		return "dropped"
	end
	if (cancels or 0) > 0 then
		return "cancelled"
	end
	return "missed"
end

-- The walk-in bias (#71, maintainer live game 181: "WK looks bad when last hitting ... too late when last hitting").
-- The walk term of Fu.GetAttackProDelayTime is a straight line at move speed; a real walk-in also turns, accelerates
-- and paths around creep bodies (a melee hero pushes through its own wave). Game 181, Wraith King by 8:20: 14 of 15
-- missed last hits were walk-ins that never launched (`missed ... walk=1 launch=-1.00`), took - expect averaging
-- +0.45 s (t=399 expect=1.15 took=1.83, t=500 expect=0.62 took=2.17). The bot keeps (took - expect) of its last
-- WALK_BIAS_SAMPLES walk-in outcomes (a miss whose attack never launched is a lower bound: the creep died first) and adds
-- the mean, clamped to 0..WALK_BIAS_MAX, to every walk term: the order goes out earlier and a hopeless walk-in is
-- skipped.
DenyRules.WALK_BIAS_SAMPLES = 8
DenyRules.WALK_BIAS_MAX = 0.6

-- Adds one walk-in outcome (took - expect, seconds) to samples (a list, oldest first); keeps the last
-- WALK_BIAS_SAMPLES.
function DenyRules.WalkBiasAdd(samples, sample)
	samples = samples or {}
	if type(sample) ~= "number" or sample ~= sample then
		return samples
	end
	samples[#samples + 1] = sample
	while #samples > DenyRules.WALK_BIAS_SAMPLES do
		table.remove(samples, 1)
	end
	return samples
end

-- The mean of samples, clamped to 0..WALK_BIAS_MAX (0 with none).
function DenyRules.WalkBias(samples)
	if samples == nil or #samples == 0 then
		return 0
	end
	local sum = 0
	for _, sample in ipairs(samples) do
		sum = sum + sample
	end
	return math.max(0, math.min(DenyRules.WALK_BIAS_MAX, sum / #samples))
end

-- Game 183 (#71): the bias above was fed took - expect of every walk-in outcome, where took is the creep's death. An
-- early start that held for the creep's HP to drop, a cancel and a re-swing, or a creep another unit killed all read as
-- a slow walk: Wraith King's bias sat at the 0.60 cap in 36 of 46 eta-check reads and Mars's in 18 of 53, while his clean
-- walk-ins (no hold, no cancel) were late by only +0.1 to +0.4 s. The bias inflated every walk-in's timing by about
-- 0.35 s: the swing reached the creep early, the wind-up check read "survives" and cancelled (cancel then re-swing too
-- late in 4 of the 17 melee walk-ins that never swung before 10:00). Now a sample is the walk itself: from the walk order
-- to the first frame the bot stands within reach of the creep (WalkReach), less the turn and the straight walk at move
-- speed. A walk shorter than WALK_SAMPLE_MIN_WALK seconds gives none, and one outside WALK_SAMPLE_LOW..WALK_SAMPLE_HIGH
-- is left out (the bot stopped on the way or was moved by another order).
DenyRules.WALK_SAMPLE_MIN_WALK = 0.2
DenyRules.WALK_SAMPLE_LOW = -0.3
DenyRules.WALK_SAMPLE_HIGH = 1.2
function DenyRules.WalkSample(elapsed, expect)
	if type(elapsed) ~= "number" or type(expect) ~= "number" or expect < DenyRules.WALK_SAMPLE_MIN_WALK then
		return nil
	end
	local sample = elapsed - expect
	if sample ~= sample or sample < DenyRules.WALK_SAMPLE_LOW or sample > DenyRules.WALK_SAMPLE_HIGH then
		return nil
	end
	return sample
end

-- The centre distance at which a walk-in has arrived: the attack range plus both bodies (the engine measures the range
-- between hulls) and a small slack.
DenyRules.WALK_REACH_SLACK = 10
function DenyRules.WalkReach(attackRange, botRadius, creepRadius)
	return (attackRange or 0) + (botRadius or 0) + (creepRadius or 0) + DenyRules.WALK_REACH_SLACK
end

-- A walk-in already under way is lost when the rest of the walk (walk units at speed, plus the bias) and the wind-up
-- land after the creep's estimated death (death, seconds; math.huge: nothing hits it) plus WALK_LOST_SLACK.
DenyRules.WALK_LOST_SLACK = 0.1
function DenyRules.WalkLost(walk, speed, bias, windup, death)
	if (walk or 0) <= 0 or type(death) ~= "number" or death == math.huge then
		return false
	end
	local arrive = walk / math.max(100, speed or 0) + math.max(0, bias or 0) + math.max(0, windup or 0)
	return arrive > death + DenyRules.WALK_LOST_SLACK
end

-- A melee core's walk-in deny while an ally laner trades (#71, game 189 0:40). Crystal Maiden opened with Frostbite
-- (MudBot enemy_cast t=39.9) while Wraith King walked to a deny (keep-sure-held kind=deny t=41, deny missed walk=1
-- launch=2.70 killer=hero t=45); MudBot's Mars and Lion then traded him from 0.84 to 0.38 HP. A melee core (attack
-- range below MELEE_RANGE, position 1-3) does not open or keep a deny that needs a walk while an ally within
-- ALLY_TRADE_RADIUS trades with ALLY_TRADE_HEROES or more enemy heroes within ALLY_TRADE_ENEMY_RADIUS of that ally:
-- it stays at its spot, and joining the trade is left to the duel and engage rules. "Trades": the ally attacks an enemy
-- hero, an enemy hero hit it in the last ALLY_TRADE_SECONDS, or an enemy hero's attack target is the ally (a spell
-- cast on a hero is not readable from the API, the hits that follow it are).
DenyRules.MELEE_RANGE = 300
DenyRules.ALLY_TRADE_RADIUS = 900
DenyRules.ALLY_TRADE_ENEMY_RADIUS = 700
DenyRules.ALLY_TRADE_SECONDS = 2
DenyRules.ALLY_TRADE_HEROES = 2
function DenyRules.AllyTrading(attackingHero, hitByHero, targeted)
	return attackingHero == true or hitByHero == true or targeted == true
end
-- attackRange: the bot's; position: 1-5; walk: the deny needs a walk into range; tradeHeroes: enemy heroes near the
-- trading ally (0: no ally trades).
function DenyRules.AllyTradeSkip(attackRange, position, walk, tradeHeroes)
	return walk == true
		and (attackRange or 0) < DenyRules.MELEE_RANGE
		and (position or 5) <= 3
		and (tradeHeroes or 0) >= DenyRules.ALLY_TRADE_HEROES
end

return DenyRules
