-- Pure rules for Io's Tether (#47): when a tethered Io walks after its ally or lets the tether go, which reasons cast
-- or keep one, and how a tether ended. Plain values in, so tests/test_tether_rules.lua checks them without the bot API.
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
-- On Io's own support trip (a pull, stack, ward walk, lotus walk or rune) with no fight on, Io is not walked back: it
-- breaks the tether here instead (it would break anyway), under the outpost mode's tether hold (> 800,
-- mode_outpost_generic.lua), so that hold never takes the bot off its trip either. Live note 2026-12-24: 3 pulls
-- started, none landed; the follow lines ran through the pull walk (t=119-149: dist=655-660 every 5 s, result
-- why=late).
TetherRules.TASK_RELEASE_AT = TetherRules.FOLLOW_AT - 50

-- What the follow step does now. o.dist (Io to the ally), o.soon (Io to the ally's position LOOKAHEAD s ahead; nil:
-- unknown), o.relocating (a Relocate is under way), o.task (Io's support trip: "pull" | "stack" | "ward" | "lotus" |
-- "rune" | nil), o.fight (a fight with heroes is on for Io or the ally). Returns action, why, limit:
--   "follow", "break-risk" | "moving-away": walk to the ally;
--   "release", <task>: break the tether (Io is on its trip and the tether would break anyway);
--   "stay", "room" | "task" | "beyond": no order, the mode's own action (its attack, its trip) runs. "beyond": past the
--   radius, which is the latch pulling Io in right after a cast from range, or a tether the game is about to drop;
--   walking there does nothing for it.
function TetherRules.FollowDecision(o)
	local dist = o.dist or 0
	local soon = o.soon or dist
	if dist > TetherRules.RADIUS then
		return "stay", "beyond", TetherRules.RADIUS
	end
	if o.task ~= nil and not o.fight and not o.relocating then
		if dist >= TetherRules.TASK_RELEASE_AT or soon >= TetherRules.TASK_RELEASE_AT then
			return "release", o.task, TetherRules.TASK_RELEASE_AT
		end
		return "stay", "task", TetherRules.TASK_RELEASE_AT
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

-- Tether reasons (live note 2026-12-24: "early game io tether too often she did not pull creeps when lane pushed too
-- much, or take lotus"). The old rule tethered any ally in cast range whenever Io's mana was over MANA_MP ("mana"), and
-- its fight test counted an ally hitting creeps, so in lane a reason always held; and nothing let a tether go (it has
-- no duration), so the t=102 tether on Bloodseeker stayed up through 12:00.
TetherRules.HURT_HP = 0.75
TetherRules.MANA_MP = 0.8
-- What the ally "needs" from a tether: HP or mana to top up (the tether passes on 55-115% of what Io restores). In the
-- laning stage the "mana" reason counts only for such an ally, and a tether is kept only while a reason holds.
TetherRules.NEED_HP = 0.9
TetherRules.NEED_MP = 0.75
-- In the laning stage a tether with no reason left is let go after this long: a short lull between two lane trades
-- keeps it (a new one costs 40 mana and waits for the 12 s cooldown from the last cast).
TetherRules.IDLE_RELEASE = 10

-- An ally in trouble: under HURT_HP and in a fight with heroes. It ends Io's support trip for the tether: such an
-- ally may be tethered during a trip (and saved with Relocate), and a tethered one keeps the normal follow. One harass
-- hit on a healthy lane core does not (it would latch or walk Io off its pull).
function TetherRules.AllyInTrouble(allyHp, allyHeroFight)
	return allyHeroFight == true and (allyHp or 1) < TetherRules.HURT_HP
end

-- The ally needs HP or mana. allyMp is nil for a hero with no mana pool.
function TetherRules.AllyNeeds(allyHp, allyMp)
	return (allyHp or 1) < TetherRules.NEED_HP or allyMp ~= nil and allyMp < TetherRules.NEED_MP
end

-- Why Io would tether this ally now, or nil. o.ioLow (Io retreating or under 25% HP), o.allyRetreating, o.allyHp,
-- o.allyMp (nil: no mana pool), o.allyFighting (the old test: going on someone, hitting any enemy unit, or 3+ enemy
-- creeps within 200), o.allyHeroFight (a fight with heroes: going on someone, hitting an enemy hero, or hit by one in
-- the last 2 s), o.ioMp, o.ioHealing, o.laning (the laning stage). Outside the laning stage the old reasons stay: there
-- Io's tether on a core is its usual play.
function TetherRules.CastReason(o)
	if o.ioLow then
		return o.allyRetreating and "retreat" or nil
	end
	if (o.allyHp or 1) < TetherRules.HURT_HP then
		return "hurt"
	end
	if o.laning then
		if o.allyHeroFight then
			return "fight"
		end
	elseif o.allyFighting then
		return "fight"
	end
	if (o.ioMp or 0) > TetherRules.MANA_MP and (not o.laning or TetherRules.AllyNeeds(o.allyHp, o.allyMp)) then
		return "mana"
	end
	if o.ioHealing then
		return "healing"
	end
	return nil
end

-- Why a tether held in the laning stage is kept, or nil (none: the idle clock runs). Same fields as CastReason. Every
-- reason that casts one keeps it, with room above the cast's HP line (NEED_HP over HURT_HP), so a tether cast for a
-- hurt ally is not let go the moment it heals past 0.75.
function TetherRules.KeepReason(o)
	if o.ioLow and o.allyRetreating then
		return "retreat"
	end
	if o.allyHeroFight then
		return "fight"
	end
	if (o.allyHp or 1) < TetherRules.NEED_HP then
		return "hurt"
	end
	if o.allyMp ~= nil and o.allyMp < TetherRules.NEED_MP then
		return "mana"
	end
	if o.ioHealing then
		return "healing"
	end
	return nil
end

-- Let a laning-stage tether go? idleSince: when its last keep reason ended (nil: one holds now). Returns release, the
-- idle seconds.
function TetherRules.IdleRelease(idleSince, now)
	if idleSince == nil then
		return false, 0
	end
	local idle = now - idleSince
	return idle >= TetherRules.IDLE_RELEASE, idle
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
