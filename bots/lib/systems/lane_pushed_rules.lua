-- Pure rules for a core leaving a lane pushed into the enemy tower (#140, maintainer, live game 180: "lane pushed too far
-- should pull core out of lane, like support would pull a camp. being too far off side will make them vulnerable"). No
-- API calls: lane_pushed.lua is the API side (tests/test_lane_pushed_rules.lua).
--
-- When our wave reaches the enemy T1, the laning wait spot follows it to their tower and the core stands far off side
-- with nothing to hit until the next wave. Instead, the core takes a camp next to its lane (the best by
-- FarmRules.CampScore, within the laning-phase camp limits) or, when none passes, waits at our T1's rim, and laning takes
-- it back when the waves meet again on our side.
local PushedRules = {}

-- Pushed: our lane front within this of the standing enemy T1 (tower attack range 700, scripts/npc/npc_units.txt, plus
-- 200: the trigger of the support's camp pull, lane_pull_rules.lua), or past it.
PushedRules.PUSHED_DIST = 900
-- Back to the lane: our front this far from the enemy T1 again (the wave came back) ...
PushedRules.RETURN_DIST = 1400
-- ... or an enemy lane creep this close to our T1 (their next wave is at our tower).
PushedRules.ENEMY_WAVE_DIST = 1200
-- A camp for it: this close to the bot, or to the wait spot at our T1's rim (CampDist). Game 182: measured from the bot
-- only, all 16 outings found no camp: a core at the enemy T1 rim has only large camps (level 7) within 2000, and the
-- small and medium camps of its own lane (Radiant's 3978,-5027 for the bot lane) are 2800+ away but ~1400 from our T1.
PushedRules.CAMP_DIST = 2000
-- An enemy-side camp only with no enemy hero seen this close to it in the last few seconds.
PushedRules.ENEMY_CAMP_CLEAR = 1500
-- The wait when no camp passes: this far from our T1 toward the lane front (its attack-range rim).
PushedRules.BACK_RIM = 650
-- While out, the laning desire stays at least this (when it is above FLOOR_FROM), so no other low mode drags the core
-- back to the pushed wave.
PushedRules.HOLD_DESIRE = 0.45
PushedRules.FLOOR_FROM = 0.2

-- s: { core (pos 1-3), lanePhase, frontToT1 (our front to the standing enemy T1; nil: no T1), out (already out),
-- enemyWaveToOurT1 (nearest enemy lane creep to our T1; nil: none), lastHit (a last hit ready in range + 100, not by the
-- enemy tower) }. Returns act ("out" | "in" | nil: laning as usual) and why.
--   "out"  stay out or go out ("pushed")
--   "in"   an outing ends ("wave-back" | "enemy-wave" | "phase" | "tower")
--   nil    not out ("core" | "phase" | "tower" | "last-hit" | "lane")
function PushedRules.Decide(s)
	if not s.core then
		return s.out and "in" or nil, "core"
	end
	if not s.lanePhase then
		return s.out and "in" or nil, "phase"
	end
	if s.frontToT1 == nil then
		return s.out and "in" or nil, "tower"
	end
	if s.out then
		if s.frontToT1 > PushedRules.RETURN_DIST then
			return "in", "wave-back"
		end
		if s.enemyWaveToOurT1 ~= nil and s.enemyWaveToOurT1 <= PushedRules.ENEMY_WAVE_DIST then
			return "in", "enemy-wave"
		end
		return "out", "pushed"
	end
	if s.lastHit then
		return nil, "last-hit"
	end
	if s.frontToT1 <= PushedRules.PUSHED_DIST then
		return "out", "pushed"
	end
	return nil, "lane"
end

-- A camp the outing may take before the score: c = { dist (bot to camp), enemySide, enemyNear (an enemy hero seen within
-- ENEMY_CAMP_CLEAR of it in the last 3 s) }. Returns ok and why ("far" | "enemy").
function PushedRules.CampOk(c)
	if (c.dist or math.huge) > PushedRules.CAMP_DIST then
		return false, "far"
	end
	if c.enemySide and c.enemyNear then
		return false, "enemy"
	end
	return true, "ok"
end

-- The distance the outing reads for a camp: the nearer of the bot and the wait spot at our T1's rim (where the core
-- goes when no camp passes; a camp by our own tower is a short walk on the way back).
function PushedRules.CampDist(toBot, toBack)
	if toBack == nil then
		return toBot
	end
	return math.min(toBot or math.huge, toBack)
end

-- The laning desire while out: held at HOLD_DESIRE unless laning itself said (almost) nothing, e.g. its ancient-threat
-- or team-push zero.
function PushedRules.HoldDesire(out, desire)
	if out and (desire or 0) >= PushedRules.FLOOR_FROM and desire < PushedRules.HOLD_DESIRE then
		return PushedRules.HOLD_DESIRE
	end
	return desire
end

return PushedRules
