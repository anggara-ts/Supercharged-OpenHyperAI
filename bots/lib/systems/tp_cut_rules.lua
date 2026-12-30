-- Pure rules for the TP cut (#676, from Keeper of the Light's rule in #378): a bot channelling a TP that the enemy
-- heroes would kill before it lands stops the TP and walks home instead. Plain numbers in, so
-- tests/test_tp_cut_rules.lua checks them without the bot API. The API side (the HP samples, the TP time left, the
-- stop and the move) is bots/lib/systems/tp_cut.lua.
--
-- Maintainer, 2026-12-30 (game 335): "if possible, test for all enemy bots. in previous game it's hard to aim for kotl
-- only", so the rule runs for every bot, not only Keeper.
local TpCutRules = {}

-- HP drops in the last second before a fast loss counts as a death (one nuke at high HP reads as a fast loss for a
-- second). The value of Keeper's channel danger rule (IlluminateRules.DANGER_DROPS, #378 game 122).
TpCutRules.DROPS = 2
-- The tp-cut-after line comes this long after the cut, and only when the bot's think ran again within AFTER_MAX.
TpCutRules.AFTER_SECS = 1.5
TpCutRules.AFTER_MAX = 5
-- At most one tp-cut-skip line per bot in this many seconds.
TpCutRules.SKIP_LOG_SECS = 3
-- The heroes= field of the tp-cut line counts the enemy heroes this close (Keeper's ENEMY_NEAR_RANGE).
TpCutRules.ENEMY_NEAR_RANGE = 1200

-- #378 game 240 (t=2775-2783): Keeper TP'd for Roshan from the Radiant base, three heroes took him from 0.95 to 0.56
-- during it and he died at t=2783. A TP is the bot's way out, so the test is the one of LastWillRules.TpBreak: an enemy
-- hero hit him in the last second, DROPS HP drops, and he dies (LastWillRules.SecondsToDie) before the TP lands. No
-- margin and no low-HP rule: a TP home at low HP that lands in time takes him out of the fight.
-- Game 243 (t=2410, t=3817): both of Keeper's cuts were his TP out of Bloodseeker's Rupture. The ttd came from the HP
-- he lost walking, a TP is a stand (maintainer, #510: stand still under Rupture), and a walk home would have cost him
-- more (t=2410: the TP landed with him at 0.06 HP). So no cut while moving costs HP ("move-costs").
-- s: heroHit, ttd (nil: not losing HP; the caller raises it to a Shallow Grave's time left), drops, tpLeft (seconds
-- of the TP left, the modifier_teleporting read; 0 or less: unknown), moveCosts (true: moving costs HP, hold_still.lua
-- bot._holdStill: Rupture or a Minefield Sign), otherCancel (true: the retreat-TP or fight-TP cancel already stopped
-- this TP and waits for its result). Returns "ttd" (cut it) or nil; nil plus a skip why ("move-costs",
-- "other-cancel") when it would cut but must not.
function TpCutRules.CutWhy(s)
	if not s.heroHit or s.ttd == nil or s.tpLeft == nil or s.tpLeft <= 0 then
		return nil
	end
	if (s.drops or 0) >= TpCutRules.DROPS and s.ttd < s.tpLeft then
		if s.moveCosts then
			return nil, "move-costs"
		end
		if s.otherCancel then
			return nil, "other-cancel"
		end
		return "ttd"
	end
	return nil
end

return TpCutRules
