-- Pure rules for Io's Tether (#47): when a tethered Io walks after its ally, and how a tether ended. Plain values in,
-- so tests/test_tether_rules.lua checks them without the bot API.
-- 7.42 game file (scripts/npc/heroes/npc_dota_hero_wisp.txt, wisp_tether): UNIT_TARGET friendly, cast point 0,
-- cooldown 12, mana 40, cast range 1600, radius 1000 ("MAX TETHER DISTANCE" in abilities_english.txt; "The tether
-- breaks when the allied unit moves too far away"), latch_distance 700 (Note0: a cast from 700 or more pulls Io to 300
-- from the ally at latch_speed 1000), tether_heal_amp / tether_mana_amp 55/75/95/115 (% of the HP and mana Io restores
-- that the ally gets too; Note1: even when Io is full), movespeed 6/8/10/12% for both, and Note2: "Io's movement speed
-- matches the tethered unit's". No duration: a tether lasts until it breaks or Io breaks it (wisp_tether_break, no
-- target, cast point 0, cooldown 1).
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local TetherRules = {}

TetherRules.RADIUS = GameValues.Get("wisp_tether", "radius") or 1000

-- Follow only before the tether is at risk (live note 2026-12-24: "Io never attacking enemy or creeps in range when
-- tethering"; the old step walked Io back to the ally past 650 on every think, which cancelled each attack, 113
-- follow lines at 650-663 that game). 200 under the radius: Io's attack wind-up (AttackAnimationPoint 0.30) and a
-- turn about (MovementTurnRate 0.7: 0.03 s x pi / 0.7 = 0.13 s) take ~0.45 s, in which an ally at 450 move speed
-- gains 200. It also keeps Io under the Relocate save's 850 (RelocateRules.TETHER_SAFE), so a save stays castable,
-- and it is the outpost mode's own tether hold point (mode_outpost_generic.lua, tetherRange - 200).
TetherRules.FOLLOW_AT = TetherRules.RADIUS - 200
-- The ally's position this far ahead (GetExtrapolatedLocation) counts too: an ally walking away is followed before
-- the gap reaches FOLLOW_AT, not after (the same wind-up + turn time, rounded up).
TetherRules.LOOKAHEAD = 0.5
-- While a Relocate is under way (its delay, then the fountain stay until the return) the old 650 stays: the ally must
-- still be tethered when the teleport and the return happen.
TetherRules.RELOCATE_FOLLOW_AT = 650
-- The old follow point: past it, a skipped follow is logged (follow-skip), since the old step would have moved Io.
TetherRules.OLD_FOLLOW_AT = 650

-- What the follow step does now. o.dist (Io to the ally), o.soon (Io to the ally's position LOOKAHEAD s ahead; nil:
-- unknown), o.relocating (a Relocate is under way). Returns action, why, limit:
--   "follow", "break-risk" | "moving-away": walk to the ally;
--   "stay", "room" | "beyond": no order, the mode's own action (its attack) runs. "beyond": past the radius, which is
--   the latch pulling Io in right after a cast from range, or a tether the game is about to drop; walking there does
--   nothing for it.
function TetherRules.FollowDecision(o)
	local dist = o.dist or 0
	local soon = o.soon or dist
	if dist > TetherRules.RADIUS then
		return "stay", "beyond", TetherRules.RADIUS
	end
	local limit = o.relocating and TetherRules.RELOCATE_FOLLOW_AT or TetherRules.FOLLOW_AT
	if dist >= limit then
		return "follow", "break-risk", limit
	end
	if soon >= limit then
		return "follow", "moving-away", limit
	end
	return "stay", "room", limit
end

-- How a tether ended, for the tether-end line. o.own (Io broke it in the last 1.5 s: a switch, a release, a Relocate
-- return), o.unseen (Io's think did not run for over a second before it ended: Io dead or disabled, the cause is not
-- known), o.ioAlive, o.allyAlive, o.dist (the last distance seen while it was up). Returns why.
function TetherRules.EndWhy(o)
	if o.own then
		return "own"
	end
	if o.unseen then
		return "unseen"
	end
	if not o.ioAlive then
		return "io-dead"
	end
	if not o.allyAlive then
		return "ally-dead"
	end
	if (o.dist or 0) >= TetherRules.FOLLOW_AT then
		return "range"
	end
	return "other"
end

return TetherRules
