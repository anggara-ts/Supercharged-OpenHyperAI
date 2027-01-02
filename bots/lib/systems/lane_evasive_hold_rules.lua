-- Pure rules for keeping a ready last hit next to our own tower when Valve's evasive maneuvers would take the bot (#71).
-- No API calls: lane_evasive_hold.lua passes plain numbers, so tests/test_lane_evasive_hold_rules.lua can check them.
--
-- Game 173 (Sniper mid, the enemy Sniper hitting him next to our mid T1): the laning desire read 0.30 and Valve's
-- evasive maneuvers 0.40 took him, so the laning Think and its tower last hit did not run. t=407 `[SHy-LANE] sniper
-- lh-tower creep-hp=135 tower=90 hit=62`, t=408 `walk-end why=mode` and `overlay-skip why=evasive`, t=409 `missed`;
-- `[SHy-FLIP]` t=412 / 442 / 594: laning <-> evasive_maneuvers every ~1 s. Last-hit walks ended by a mode change before
-- 10:00 in games 171 / 172 / 173: 12 / 8 / 17. The 0.30 is mode_laning_generic.lua's core branch
-- `(BOT_MODE_DESIRE_MODERATE - 0.05) * desireScale` (MODERATE is 0.35 at runtime, docs/BOT_API_RUNTIME.md): a core
-- that an enemy hero hit in the last 5 s gets it even under our tower's aura.
-- Now, next to our tower with a creep that our next hit (plus the tower's shot when the tower is on it) kills, the laning
-- desire is at least HOLD_DESIRE for up to HOLD_SECS per creep, so that one swing goes out.
local Rules = {}
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- Above Valve's evasive maneuvers (0.40 in [SHy-FLIP] game 173) and the rune mode's 0.38; below a retreat.
Rules.HOLD_DESIRE = 0.45
-- Below this HP share the bot is not held (the laning low-hp gate starts at 0.4 too).
Rules.MIN_HP = 0.4
-- Game 175: 49 of the 59 holds were Lion's and Crystal Maiden's, and 4 of the 6 laning deaths came 3-12 s after a hold
-- (Lion 7:23 and 9:00, Crystal Maiden 6:04, Sniper 9:32). Now only a core (position 1-3) holds, and not while an enemy
-- hero can hit it: within his attack range + REACH_PAD.
Rules.MAX_POSITION = 3
Rules.REACH_PAD = 150
-- Two or more visible enemy heroes this close: a dive, not a harass; no hold.
Rules.HERO_RADIUS = 900
Rules.MAX_HEROES = 1
-- The creep must be within attack range plus this walk.
Rules.WALK = 150
-- One swing per creep: the hold ends this long after it started on that creep.
Rules.HOLD_SECS = 1.5
-- A raw laning desire below this came from a gate (0 / 0.05 low-hp / 0.1 going-on): leave it alone.
Rules.MIN_RAW = 0.15
-- Only in the laning phase: the bot's own (s.lanePhase, #352: until a T1 of its lane falls, at most 15:00); without it,
-- the clock as before: to LANE_END.
Rules.LANE_END = 600
-- Our tower counts when the bot is within its reach plus this (LaneTowerRules.Reach: attack range 700 from
-- npc_units.txt plus both radii).
Rules.TOWER_PAD = 100

-- creepHp: the creep's HP; hit: our hit after its armor; towerHit: the tower's shot after armor when the tower attacks
-- this creep (0 / nil otherwise). Ready when our hit, or the tower's shot plus our hit, kills it.
function Rules.Ready(creepHp, hit, towerHit)
	if (hit or 0) <= 0 or (creepHp or 0) <= 0 then
		return false
	end
	return creepHp <= hit + math.max(0, towerHit or 0)
end

-- s: { raw (the laning desire), time (DotaTime), hp (HP share), heroes (visible enemy heroes within HERO_RADIUS),
-- inTower (within our tower's range or its aura), ready (a creep Ready and in reach), retreating, burstBack (#448's step
-- out runs), position (1-5), inHeroReach (an enemy hero within his attack range + REACH_PAD of the bot), holdAge (seconds since the hold on this creep started, nil: new creep) }.
-- Returns the desire to use (nil: keep raw) and why ("hold" or the reason it does not).
function Rules.Lift(s)
	local raw = s.raw or 0
	if raw >= Rules.HOLD_DESIRE then
		return nil, "high"
	end
	if raw < Rules.MIN_RAW then
		return nil, "gate"
	end
	if not LanePhaseRules.Or(s.lanePhase, (s.time or 0) <= Rules.LANE_END) then
		return nil, "time"
	end
	if not s.inTower then
		return nil, "tower"
	end
	if not s.ready then
		return nil, "creep"
	end
	if (s.hp or 0) < Rules.MIN_HP then
		return nil, "hp"
	end
	if (s.heroes or 0) > Rules.MAX_HEROES then
		return nil, "heroes"
	end
	if (s.position or 99) > Rules.MAX_POSITION then
		return nil, "support"
	end
	if s.inHeroReach then
		return nil, "reach"
	end
	if s.retreating or s.burstBack then
		return nil, "retreat"
	end
	if s.holdAge ~= nil and s.holdAge > Rules.HOLD_SECS then
		return nil, "done"
	end
	return Rules.HOLD_DESIRE, "hold"
end

return Rules
