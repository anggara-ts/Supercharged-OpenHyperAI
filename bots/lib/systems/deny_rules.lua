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
-- the creep after armour), hp (the creep's HP now), dps (the enemy creeps' and towers' damage per second on it) }.
-- True when it is attacking the creep already, or when its hit lands (walk into range + wind-up + flight) before ours
-- (expect, s) and kills the creep then (hp - dps * that time <= hit): a hit that does not kill only helps our deny.
-- Second value: its time (0 when attacking it, nil when unknown).
function DenyRules.HeroFirst(hero, expect)
	if hero.attacking then
		return true, 0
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

-- The end of a deny attempt, once the creep died: got (our deny count went up), else cancelled (we stopped a swing
-- on it, so the timing held and lost it) or missed (our hit was late or never went out).
function DenyRules.Result(got, cancels)
	if got then
		return "got"
	end
	if (cancels or 0) > 0 then
		return "cancelled"
	end
	return "missed"
end

return DenyRules
