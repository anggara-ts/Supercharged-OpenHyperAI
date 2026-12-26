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
TetherRules.CAST_RANGE = GameValues.Get("wisp_tether", "AbilityCastRange") or 1600
-- A cast on a unit this far or farther pulls Io to it (Note0); the pull ends LATCH_STOP from the unit ("to a distance
-- of 300", Note0: not a value of the ability).
TetherRules.LATCH_AT = GameValues.Get("wisp_tether", "latch_distance") or 700
TetherRules.LATCH_STOP = 300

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
-- much, or take lotus"; game 251: "should be used only to engage/chase/save ally"). The first rule tethered any ally in
-- cast range whenever Io's mana was over MANA_MP ("mana"), and its fight test counted an ally hitting creeps, so in
-- lane a reason always held; and nothing let a tether go (it has no duration).
TetherRules.HURT_HP = 0.75
TetherRules.MANA_MP = 0.8
TetherRules.NEED_HP = 0.9
-- In the laning stage a tether with no reason left is let go after this long: a short lull between two lane trades
-- keeps it (a new one costs 40 mana and waits for the 12 s cooldown from the last cast).
TetherRules.IDLE_RELEASE = 10

-- An ally in trouble: under HURT_HP and in a fight with heroes. It ends Io's support trip for the tether: such an
-- ally may be tethered during a trip (and saved with Relocate), and a tethered one keeps the normal follow. One harass
-- hit on a healthy lane core does not (it would latch or walk Io off its pull).
function TetherRules.AllyInTrouble(allyHp, allyHeroFight)
	return allyHeroFight == true and (allyHp or 1) < TetherRules.HURT_HP
end

-- The laning stage. Tether is rank 1 there (the skill build adds no point before level 12): 6% speed, a 15% slow on
-- enemies that touch it, and 55% of what Io restores, for 40 mana. Game 251: at most 11 casts (440 mana) in 11 minutes,
-- most of them for a topped-up mana bar, an ally at 0.6-0.7 HP or one harass hit; she had 25% mana at 5:25. So there it
-- goes out only as
--   "save"     the ally was just hit by an enemy hero and is under SAVE_HP, or dies within SAVE_TTD s at its HP loss;
--   "engage"   the ally goes on (or hits) an enemy hero at ENGAGE_HP or less, and Io has ENGAGE_IO_HP;
--   "healing"  Io is healing herself next to an ally under SAVE_HP: the ally gets its share of the salve;
--   "retreat"  Io and the ally both run and one of them was just hit by a hero.
-- The four numbers are choices, not game data.
TetherRules.SAVE_HP = 0.5
TetherRules.SAVE_TTD = 6
TetherRules.ENGAGE_HP = 0.6
TetherRules.ENGAGE_IO_HP = 0.4
-- The test for "save" on its own: such a core also goes before a support (RelocateRules.TetherPick, SwitchOk below).
function TetherRules.InDanger(o)
	local low = (o.allyHp or 1) < TetherRules.SAVE_HP or (o.allyTtd or math.huge) <= TetherRules.SAVE_TTD
	return o.allyHit == true and low
end
function TetherRules.LaneReason(o)
	if o.ioLow then
		return o.allyRetreating and (o.allyHit or o.ioHit) and "retreat" or nil
	end
	local allyHp = o.allyHp or 1
	if TetherRules.InDanger(o) then
		return "save"
	end
	if o.preyHp ~= nil and o.preyHp <= TetherRules.ENGAGE_HP and (o.ioHp or 1) >= TetherRules.ENGAGE_IO_HP then
		return "engage"
	end
	if o.ioHealing and allyHp < TetherRules.SAVE_HP then
		return "healing"
	end
	return nil
end

-- Why Io would tether this ally now, or nil. o.laning (the laning stage), o.dist (Io to the ally), o.ioLow (Io
-- retreating or under 25% HP), o.ioHp, o.ioMp, o.ioHit / o.allyHit (hit by an enemy hero in the last 2 s), o.ioHealing,
-- o.allyRetreating, o.allyHp, o.allyTtd (seconds until the ally dies at the HP it loses, nil: not losing any), o.preyHp
-- (the HP share of the enemy hero the ally goes on or hits near him, nil: none), o.allyFighting (the old test: going on
-- someone, hitting any enemy unit, or 3+ enemy creeps within 200). Outside the laning stage the old reasons stay: there
-- Io's tether on a core is its usual play.
function TetherRules.CastReason(o)
	-- A low Io is never pulled to an ally this way (game 251, 2:15: at 51% HP and retreating she latched 1000 units to
	-- Phantom Lancer, a Dire hero 205 from him, and both Dire heroes went on her). EscapePick makes that cast: it looks
	-- at where she lands.
	if o.ioLow and (o.dist or 0) >= TetherRules.LATCH_AT then
		return nil
	end
	if o.laning then
		return TetherRules.LaneReason(o)
	end
	if o.ioLow then
		return o.allyRetreating and "retreat" or nil
	end
	if (o.allyHp or 1) < TetherRules.HURT_HP then
		return "hurt"
	end
	if o.allyFighting then
		return "fight"
	end
	if (o.ioMp or 0) > TetherRules.MANA_MP then
		return "mana"
	end
	if o.ioHealing then
		return "healing"
	end
	return nil
end

-- May a cast on an ally go out that pulls her? o.dist (Io to the ally), o.ioHp, o.landNear (from the spot she lands on
-- to the nearest enemy hero seen there; nil: none). Under PULL_HP she is not pulled next to an enemy hero (game 251,
-- 27:54: at 44% HP a cast on a hurt Bloodseeker 1289 away; she died during the pull with three Dire heroes near).
TetherRules.PULL_HP = 0.5
TetherRules.PULL_CLEAR = 700
function TetherRules.PullOk(o)
	if (o.dist or 0) < TetherRules.LATCH_AT or (o.ioHp or 1) >= TetherRules.PULL_HP then
		return true
	end
	return o.landNear == nil or o.landNear >= TetherRules.PULL_CLEAR
end

-- May she take the tether off a support for this ally, a core (maintainer, 2026-12-26: "core is more crucial")? He is in
-- danger, and the new cast goes out at once: there is a reason for it, and it does not pull a hurt Io to him.
function TetherRules.SwitchOk(o)
	return TetherRules.InDanger(o)
		and TetherRules.CastReason(o) ~= nil
		and ((o.dist or 0) < TetherRules.LATCH_AT or (o.ioHp or 1) >= TetherRules.PULL_HP)
end

-- Why a tether held in the laning stage is kept, or nil (none: the idle clock runs). Same fields as CastReason, and
-- o.allyHeroFight (going on someone, hitting an enemy hero, or hit by one in the last 2 s). Every reason that casts one
-- keeps it, with room above the cast's HP line (HURT_HP over SAVE_HP), so a tether cast for a hurt ally is not let go
-- the moment it heals past 0.5.
function TetherRules.KeepReason(o)
	if o.ioLow and o.allyRetreating then
		return "retreat"
	end
	if o.allyHeroFight then
		return "fight"
	end
	if (o.allyHp or 1) < TetherRules.HURT_HP then
		return "hurt"
	end
	if o.ioHealing and (o.allyHp or 1) < TetherRules.NEED_HP then
		return "healing"
	end
	return nil
end

-- The escape Tether (#47, game 251, maintainer: "use tether to hero / creep that is in her escape path ... she could
-- break the current tether when needed (if she died, the current tethered ally would lose Io anyway)"). A cast on a
-- unit LATCH_AT or more away pulls her to it at 1000 speed (latch_speed), about three times her walk, with no cast
-- point: she has no other quick way out (Relocate takes 3 to 3.5 s).

-- Does she need it now? o.enemyDist (the nearest enemy hero in sight, nil: none), o.hp, o.ttd (seconds until she dies at
-- the HP she loses, nil: not losing any), o.retreating, o.hit (hit by a hero in the last 2 s). Yes when an enemy hero is
-- within CHASE_RANGE and she
--   dies within DYING_TTD s under DYING_HP, whatever her mode (game 251: 78% to 7% HP in 3.5 s in attack mode, 21:39);
--   or retreats, was just hit, and is under CHASE_HP or dies within CHASE_TTD s;
--   or retreats under CHASE_HP with him within CHASE_NEAR.
-- One harass hit at good HP is no chase: the cast costs 40 mana. The numbers are choices, not game data.
TetherRules.CHASE_RANGE = 1200
TetherRules.CHASE_NEAR = 700
TetherRules.CHASE_HP = 0.5
TetherRules.CHASE_TTD = 4
TetherRules.DYING_HP = 0.6
TetherRules.DYING_TTD = 3
function TetherRules.Chased(o)
	local dist, hp, ttd = o.enemyDist or math.huge, o.hp or 1, o.ttd or math.huge
	if dist > TetherRules.CHASE_RANGE then
		return false
	end
	if hp < TetherRules.DYING_HP and ttd <= TetherRules.DYING_TTD then
		return true
	end
	if not o.retreating then
		return false
	end
	if o.hit then
		return hp < TetherRules.CHASE_HP or ttd <= TetherRules.CHASE_TTD
	end
	return hp < TetherRules.CHASE_HP and dist <= TetherRules.CHASE_NEAR
end

local function distance(ax, ay, bx, by)
	return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

-- From (x, y) to the nearest of enemies ({ x, y } each), or nil when there is none.
function TetherRules.NearestTo(x, y, enemies)
	local near = nil
	for _, enemy in ipairs(enemies or {}) do
		local dist = distance(x, y, enemy.x, enemy.y)
		if near == nil or dist < near then
			near = dist
		end
	end
	return near
end

-- Where a cast on a unit at (tx, ty) puts her: the pull ends LATCH_STOP from the unit, a nearer unit pulls nothing.
function TetherRules.LandingSpot(x, y, tx, ty)
	local dist = distance(x, y, tx, ty)
	if dist < TetherRules.LATCH_AT then
		return x, y, dist
	end
	local share = (dist - TetherRules.LATCH_STOP) / dist
	return x + (tx - x) * share, y + (ty - y) * share, dist
end

-- The unit to tether for the escape. me { x, y }; targets: { x, y, hero } each (allied heroes and lane creeps);
-- enemies: { x, y } each (enemy heroes seen lately); home { x, y } (our fountain). The unit pulls her (LATCH_AT to
-- CAST_RANGE away), and the spot she lands on is ESCAPE_GAIN farther from the nearest enemy than she stands now, has no
-- enemy within ESCAPE_CLEAR, and is ESCAPE_HOME nearer home. Among those the farthest from the enemies and nearest
-- home, an allied hero before a creep at about the same spot (HERO_BONUS). Returns its index and { near, was, home }
-- (the enemy's distance there and now, and the way home gained), or nil. The numbers are choices, not game data.
TetherRules.ESCAPE_GAIN = 300
TetherRules.ESCAPE_CLEAR = 700
TetherRules.ESCAPE_HOME = 100
TetherRules.HERO_BONUS = 200
local FAR = 2000 -- past this an enemy's distance no longer matters
function TetherRules.EscapePick(me, targets, enemies, home)
	local nowNear = TetherRules.NearestTo(me.x, me.y, enemies)
	if nowNear == nil then
		return nil
	end
	local nowHome = distance(me.x, me.y, home.x, home.y)
	local best, bestScore, bestSpot = nil, nil, nil
	for index, target in ipairs(targets or {}) do
		local x, y, dist = TetherRules.LandingSpot(me.x, me.y, target.x, target.y)
		if dist >= TetherRules.LATCH_AT and dist <= TetherRules.CAST_RANGE then
			local near = TetherRules.NearestTo(x, y, enemies)
			local homeGain = nowHome - distance(x, y, home.x, home.y)
			if
				near >= nowNear + TetherRules.ESCAPE_GAIN
				and near >= TetherRules.ESCAPE_CLEAR
				and homeGain >= TetherRules.ESCAPE_HOME
			then
				local score = math.min(near, FAR) + homeGain + (target.hero and TetherRules.HERO_BONUS or 0)
				if bestScore == nil or score > bestScore then
					best, bestScore, bestSpot = index, score, { near = near, was = nowNear, home = homeGain }
				end
			end
		end
	end
	return best, bestSpot
end

-- What she orders for it now: "cast" (Tether is free), "break" (a tether is up; only with Tether off cooldown and paid
-- for, else the break leaves her with nothing), or nil. o.tethered, o.breakReady, o.cooldown (seconds left), o.mana,
-- o.cost.
function TetherRules.EscapeStep(o)
	if (o.cooldown or 0) > 0 or (o.mana or 0) < (o.cost or 0) then
		return nil
	end
	if not o.tethered then
		return "cast"
	end
	return o.breakReady and "break" or nil
end

-- After the pull: why the escape Tether is let go, or nil. o.hero (an allied hero, not a creep), o.speed /
-- o.speedBefore (Note2: her move speed "matches the tethered unit's", so a slow creep would hold her back), o.chased
-- (she still runs).
function TetherRules.EscapeRelease(o)
	if (o.speed or 0) < (o.speedBefore or 0) - 5 then
		return "slow"
	end
	if not o.hero and not o.running then
		return "done"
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
