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
