-- Pure rules for a core leaving a lane pushed into the enemy tower (#140, maintainer, live game 180: "lane pushed too far
-- should pull core out of lane, like support would pull a camp. being too far off side will make them vulnerable"). No
-- API calls: lane_pushed.lua is the API side (tests/test_lane_pushed_rules.lua).
--
-- When our wave reaches the enemy T1, the laning wait spot follows it to their tower and the core stands far off side
-- with nothing to hit until the next wave. Instead, the core takes a camp next to its lane (the best by
-- FarmRules.CampScore, within the laning-phase camp limits) or, when none passes, waits at our T1's rim, and laning takes
-- it back when the waves meet again on our side.
local PushedRules = {}

-- Pushed: our lane front inside the standing enemy T1's attack range plus a little (tower attack range 700,
-- scripts/npc/npc_units.txt), or past it. Game 185 (maintainer, live: "1:20-2:20 sniper standing too far from creep wave
-- meeting point"): the old 900 / 1400 took mid Sniper out at t=71 (front-to-T1=838) and only let him back at t=156
-- (front-to-T1=1631), 85 s with no last-hit attempt while the waves kept fighting outside their tower's range. Games
-- 183-184: 7 and 9 Sniper outings before 10:00.
PushedRules.TOWER_RANGE = 700
PushedRules.PUSHED_DIST = PushedRules.TOWER_RANGE + 100
-- Back to the lane: our front this far from the enemy T1 again (the wave came back) ...
PushedRules.RETURN_DIST = PushedRules.TOWER_RANGE + 300
-- An enemy lane creep on our side of their T1 and outside its range is farmable: within the bot's attack range plus this
-- it keeps the core in (or brings it back, creeps-out) ...
PushedRules.REACH_PAD = 300
-- ... and within this of our lane front it brings an outing back (wave-near), and keeps a core in.
PushedRules.WAVE_NEAR = 1500
-- Mid: while out with no camp, the wait is this far behind our lane front on our side (the meeting point), not at our
-- T1's rim (the short mid lane: the next wave meets ours well before our tower).
PushedRules.MID_BACK = 900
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
-- No flip at an edge (#140, game 253 8:18-8:28 and 1:36; games 258-314). An outing that starts on one reading and ends on
-- the next turned a core around several times a second:
--   - enemy-wave: only the way back read their wave at our T1, so with their wave there every think started an outing and
--     the next ended it (game 310 t=574-580 Sniper, 20 pushed-out / pushed-in pairs in 6 s; games 258, 308 and 314 mid
--     Bloodseeker / Meepo at t=33-39). An outing now does not start within ENEMY_WAVE_DIST + ENEMY_WAVE_START_PAD (a
--     creep walks ~325 a second, scripts/npc/npc_units.txt MovementSpeed 325, so ~1 s before the way back would fire).
--   - a creep at the edge of their tower's range or of WAVE_NEAR (game 253 t=98-100 Earthshaker, wave-near out=1 between
--     two outings): while out, a creep counts as outside only EDGE_PAD past the tower range and EDGE_PAD inside WAVE_NEAR
--     and the reach (CreepOutside / WaveNear / ReachPad with out = true), so the reading that starts an outing cannot
--     end it.
--   - no new outing for REOUT_WAIT seconds after one ended, and camp / back stay until this think's pick has disagreed
--     for ACT_HOLD seconds in a row (ActStep; game 253 t=498-508 Life Stealer, nine turns in 10 s between a camp and the
--     lane while a human beside him read as the closer farmer now and then).
PushedRules.ENEMY_WAVE_START_PAD = 300
PushedRules.EDGE_PAD = 150
PushedRules.REOUT_WAIT = 3
PushedRules.ACT_HOLD = 3
-- A held camp that fails for one of these goes at once (nothing to hit there, an ally pulls or stacks it, an enemy hero by
-- it); any other reason (an ally nearer, the HP to start, the distance) waits for ACT_HOLD.
PushedRules.HOLD_BREAK = { empty = true, claimed = true, enemy = true }

-- s: { core (pos 1-3), lanePhase, frontToT1 (our front to the standing enemy T1; nil: no T1), out (already out),
-- enemyWaveToOurT1 (nearest enemy lane creep to our T1; nil: none), lastHit (a last hit ready in range + 100, not by the
-- enemy tower), creepsInReach (enemy lane creeps on our side of their T1, outside its range, within the bot's attack
-- range + ReachPad(out)), creepsOut (the same within WaveNear(out) of our front), mid (the bot's lane is mid), towerHitting
-- (their T1 is hitting one of our creeps), inAgo (seconds since the last outing ended; nil: none) }. Returns act ("out" |
-- "in" | nil: laning as usual) and why.
--   "out"  stay out or go out ("under-tower" | "under-tower-mid")
--   "in"   an outing ends ("front-back" | "creeps-out" | "wave-near" | "enemy-wave" | "phase" | "tower" | "core")
--   nil    not out ("core" | "phase" | "tower" | "last-hit" | "lane" | "creeps-out" | "mid-no-tower" | "enemy-wave" |
--          "re-out-wait")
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
	local outWhy = s.mid and "under-tower-mid" or "under-tower"
	if s.out then
		if s.frontToT1 > PushedRules.RETURN_DIST then
			return "in", "front-back"
		end
		if (s.creepsInReach or 0) > 0 then
			return "in", "creeps-out"
		end
		if (s.creepsOut or 0) > 0 then
			return "in", "wave-near"
		end
		if s.enemyWaveToOurT1 ~= nil and s.enemyWaveToOurT1 <= PushedRules.ENEMY_WAVE_DIST then
			return "in", "enemy-wave"
		end
		return "out", outWhy
	end
	if s.lastHit then
		return nil, "last-hit"
	end
	if s.frontToT1 > PushedRules.PUSHED_DIST then
		return nil, "lane"
	end
	if (s.creepsInReach or 0) > 0 then
		return nil, "creeps-out"
	end
	if s.mid and not s.towerHitting then
		return nil, "mid-no-tower"
	end
	-- Their wave is near our front: it would end the outing at once (wave-near), so none starts, in every lane. Only mid
	-- read it until game 252, where Life Stealer went out and in 37 times in 6 s (t=422-428, `front-to-T1=743 out=1`).
	if (s.creepsOut or 0) > 0 then
		return nil, "creeps-out"
	end
	-- #140: their wave at our T1 ends an outing (enemy-wave above), so none starts.
	if
		s.enemyWaveToOurT1 ~= nil
		and s.enemyWaveToOurT1 <= PushedRules.ENEMY_WAVE_DIST + PushedRules.ENEMY_WAVE_START_PAD
	then
		return nil, "enemy-wave"
	end
	if s.inAgo ~= nil and s.inAgo < PushedRules.REOUT_WAIT then
		return nil, "re-out-wait"
	end
	return "out", outWhy
end

-- The reach pad and the wave-near radius for CreepsOutside: EDGE_PAD smaller while out (a creep must come clearly
-- outside to end an outing), the plain value before one starts.
function PushedRules.ReachPad(out)
	return out and PushedRules.REACH_PAD - PushedRules.EDGE_PAD or PushedRules.REACH_PAD
end
function PushedRules.WaveNear(out)
	return out and PushedRules.WAVE_NEAR - PushedRules.EDGE_PAD or PushedRules.WAVE_NEAR
end

-- Out: the act (camp / back) to follow this think. h: { act, disagreeAt } kept per outing, changed in place; newAct: this
-- think's pick ("camp" | "back"); heldWhy: why the held camp did not pass this think (nil: it passed, or no camp was held,
-- e.g. it was reached empty). The held act stays while the pick has disagreed for less than ACT_HOLD seconds in a row; one
-- think that agrees starts the count over. A held camp that fails for a HOLD_BREAK reason (or for none) goes at once.
-- Returns the act and true when it is the held one against this think's pick.
function PushedRules.ActStep(h, now, newAct, heldWhy)
	if h.act == newAct or (h.act ~= "camp" and h.act ~= "back") then
		h.act, h.disagreeAt = newAct, nil
		return newAct, false
	end
	h.disagreeAt = h.disagreeAt or now
	local soft = h.act == "back" or (heldWhy ~= nil and not PushedRules.HOLD_BREAK[heldWhy])
	if soft and now - h.disagreeAt < PushedRules.ACT_HOLD then
		return h.act, true
	end
	h.act, h.disagreeAt = newAct, nil
	return newAct, false
end

-- An enemy lane creep counts as farmable outside their tower: on our side of their T1 (nearer our base than the tower
-- is) and outside its attack range; while out (#140), EDGE_PAD past it. d: { toEnemyT1, toOurBase, t1ToOurBase }.
function PushedRules.CreepOutside(d, out)
	if d.toEnemyT1 == nil or d.toOurBase == nil or d.t1ToOurBase == nil then
		return false
	end
	local edge = out and PushedRules.TOWER_RANGE + PushedRules.EDGE_PAD or PushedRules.TOWER_RANGE
	return d.toEnemyT1 > edge and d.toOurBase < d.t1ToOurBase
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
