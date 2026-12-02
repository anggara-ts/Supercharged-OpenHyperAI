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
-- HERO_REACH_MARGIN: an enemy hero within its attack range plus this of the creep can take it first.
DenyRules.HERO_REACH_MARGIN = 150

-- Why a walk-in deny is not opened, or nil. expect: seconds until our hit lands (walk, turn, wind-up, flight); death:
-- seconds until the enemy creeps and towers kill the creep (LastHitRules.DeathEta); harassed: an enemy hero hit the
-- bot in the last HARASS_SECONDS; heroNear: an enemy hero within its attack range plus HERO_REACH_MARGIN of the creep.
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
