-- Shared bot system: pure farm rules (no bot API calls), so they can be tested with plain numbers.
-- Used by bots/lib/data/site.lua (camp side) and mode_farm_generic.lua (enemy camps while behind, idle
-- fallback, camp keep window).
local FarmRules = {}

-- Which half a neutral camp is on, by position: the side of the lane tower (T1-T3, both teams) nearest to
-- it. The river runs between the two teams' towers on every lane, so the tower map splits the jungles along
-- it, including the corner and map-edge camps. The plain "closer Ancient" test does not: the Ancients sit on
-- the diagonal, so the bottom-right corner past our safe-lane T1 measures closer to the Dire Ancient (game
-- 062: 5886,-5478 next to our bottom T1 counted as the enemy half).
--   x, y          camp position
--   radiantTowers list of {x=, y=} for Radiant towers, direTowers the same for Dire
-- Returns "radiant" or "dire" (nil without towers) and the margin: how much closer the nearest tower of the
-- winning side is than the other side's nearest one (small = a camp by the river).
function FarmRules.CampSide(x, y, radiantTowers, direTowers)
	local function nearest(towers)
		local best = math.huge
		for _, tower in ipairs(towers or {}) do
			local dx, dy = tower.x - x, tower.y - y
			local d = math.sqrt(dx * dx + dy * dy)
			if d < best then
				best = d
			end
		end
		return best
	end
	local radiant, dire = nearest(radiantTowers), nearest(direTowers)
	if radiant == math.huge or dire == math.huge then
		return nil, 0
	end
	if radiant <= dire then
		return "radiant", dire - radiant
	end
	return "dire", radiant - dire
end

-- The side the farm uses. Clear of the river (margin of RIVER_MARGIN or more) the position decides. A camp by
-- the river is close to both teams' towers, so there the engine's spawner team decides when it names one
-- (game 062 towers, recovered from the withdraw targets: the river camps at -4824,3915 and 4649,-3699 are
-- each other's mirror image, yet both measured Dire, by 761 and 200).
--   posSide, margin  from CampSide; engineSide "radiant", "dire" or nil
-- Returns the side and what decided it ("position" or "engine").
FarmRules.RIVER_MARGIN = 1500
function FarmRules.DecideCampSide(posSide, margin, engineSide)
	if (posSide == nil or margin < FarmRules.RIVER_MARGIN) and (engineSide == "radiant" or engineSide == "dire") then
		return engineSide, "engine"
	end
	return posSide, "position"
end

-- An enemy camp is covered when our wave on its lane is at least as deep toward their Ancient as the camp
-- (500 slack): the wave gives vision and draws them (game 039).
function FarmRules.EnemyCampCovered(waveToAncient, campToAncient)
	return waveToAncient <= campToAncient + 500
end

-- While a lane is marked behind (push.lua GameStates.enemyHalfOff) or we have fewer heroes alive, an enemy
-- camp is still open when all three hold (game 062, maintainer: "top lane creep has pushed so they may use
-- enemy jungle camps nearby"):
--   our wave on the camp's lane is deeper than the camp (no slack here),
--   the camp's lane is not the lane marked behind,
--   no enemy hero was seen near the camp recently.
-- Returns open, why.
function FarmRules.EnemyCampOpenWhileBehind(waveToAncient, campToAncient, campLaneBehind, enemiesNear)
	if campLaneBehind then
		return false, "lane-behind"
	end
	if enemiesNear > 0 then
		return false, "enemy-seen"
	end
	if waveToAncient >= campToAncient then
		return false, "wave-not-deeper"
	end
	return true, "wave-deeper"
end

-- Idle fallback. A bot whose best (active) mode desire stays under maxDesire while it does nothing (not
-- attacking or casting) for `after` seconds is idle (game 062, 30:30-31:50: Medusa, Leshrac and Nature's
-- Prophet stood still ~80s with farm 0.06 and assemble 0.10 as the best modes).
--   state  table kept per bot ({since=, last=}), changed in place
--   busy   true when the bot attacks, casts, is dead, healing in the fountain or not a bot
-- A gap of more than 2s between two calls (the caller returned early, e.g. a base siege) starts over: the
-- stretch must be seen as one.
-- Returns fire (true once the stretch is long enough) and the seconds idle so far.
FarmRules.IDLE_DESIRE_MAX = 0.15
FarmRules.IDLE_AFTER = 10
function FarmRules.IdleStep(state, now, bestDesire, busy, maxDesire, after)
	maxDesire = maxDesire or FarmRules.IDLE_DESIRE_MAX
	after = after or FarmRules.IDLE_AFTER
	local gap = state.last ~= nil and now - state.last > 2
	state.last = now
	if busy or bestDesire >= maxDesire then
		state.since = nil
		return false, 0
	end
	if state.since == nil or gap then
		state.since = now
	end
	local idleFor = now - state.since
	return idleFor >= after, idleFor
end

-- Once the idle fallback fires, farm holds the walk until the bot is there, another mode took over with a
-- higher desire, or the walk timed out.
FarmRules.IDLE_HOLD = 25
FarmRules.IDLE_ARRIVE = 600
function FarmRules.IdleHoldEnds(now, startedAt, distance, otherModeDesire, idleDesire)
	if now - startedAt > FarmRules.IDLE_HOLD then
		return "timeout"
	end
	if distance <= FarmRules.IDLE_ARRIVE then
		return "arrived"
	end
	if otherModeDesire ~= nil and otherModeDesire > idleDesire then
		return "other-mode"
	end
	return nil
end

-- Camp keep window: a camp picked less than CAMP_KEEP seconds ago is not swapped for a closer one. A hard
-- reason (cleared, unsafe, no longer allowed, taken by an ally) switches at once.
FarmRules.CAMP_KEEP = 5
function FarmRules.CanSwitchCamp(now, chosenAt, hard)
	return hard or chosenAt == nil or now - chosenAt >= FarmRules.CAMP_KEEP
end

-- Their half, by the test the enemy-half withdraw uses (Fu.IsInEnemyArea, map_info.lua): a spot more than
-- ENEMY_HALF_MARGIN closer to their Ancient than to ours. Distances, so a camp or lane front reads the same as a hero.
FarmRules.ENEMY_HALF_MARGIN = 1280
function FarmRules.InEnemyHalf(toEnemyAncient, toOwnAncient)
	return toEnemyAncient + FarmRules.ENEMY_HALF_MARGIN < toOwnAncient
end
-- A lane front as a walk-home goal: out of their half and nearer our fountain than theirs. The half test alone is
-- loose in the corners (Radiant's bottom T1, 4460,-6378, reads as Dire's half by Ancient distance), and a goal there
-- would hold the walk at their tower. Camps use their side (Site.IsEnemyCamp) instead.
function FarmRules.WaveOnOurSide(toEnemyAncient, toOwnAncient, toOwnFountain, toEnemyFountain)
	return not FarmRules.InEnemyHalf(toEnemyAncient, toOwnAncient) and toOwnFountain < toEnemyFountain
end

-- Window-end goal (#12, game 132 t=1415-1459): after a push window ended, four Dire bots walked home from Radiant's
-- bottom T2 while the farm picked a camp each think that the withdraw dropped again (`camp-switch why=withdraw>pick`:
-- Radiant's 3978,-5027, then 336,7696 across the map), so they walked ~45s with no goal. The walk home now goes to a
-- goal: the nearest of our lane waves and our own camps that is not in their half, not an enemy camp, not taken by an
-- ally's goal and within WINDOW_END_GOAL_RANGE. For WINDOW_END_OWN_HALF seconds after the walk the camp pick takes our
-- own camps in our half only.
--   cands: { kind = "wave"|"camp", key =, dist =, enemyHalf =, enemyCamp =, taken = }
-- Returns the chosen candidate, or nil (the walk goes to our nearest tower, kind=none).
FarmRules.WINDOW_END_GOAL_RANGE = 7000
FarmRules.WINDOW_END_OWN_HALF = 20
FarmRules.WINDOW_END_GOAL_CLAIM = 30
-- A goal camp not reached by then (the walk is at most 25s, the own-half pick 20s after it) is not taken.
FarmRules.WINDOW_END_GOAL_KEEP = 60
function FarmRules.WindowEndGoal(cands, range)
	range = range or FarmRules.WINDOW_END_GOAL_RANGE
	local best = nil
	for _, cand in ipairs(cands or {}) do
		if
			not cand.enemyHalf
			and not cand.enemyCamp
			and not cand.taken
			and cand.dist ~= nil
			and cand.dist <= range
			and (best == nil or cand.dist < best.dist)
		then
			best = cand
		end
	end
	return best
end

-- Camp flip-flop count (game 132: camp-switch lines every few seconds while walking home). times: the bot's
-- switch times, pruned here to the last CAMP_FLIP_WINDOW seconds, now added. Returns the count and whether it is
-- above CAMP_FLIP_MAX ([SHy-FARM] camp-flip, printed once per window).
FarmRules.CAMP_FLIP_WINDOW = 20
FarmRules.CAMP_FLIP_MAX = 3
function FarmRules.CampFlipStep(times, now)
	local kept = 0
	for i = 1, #times do
		if now - times[i] < FarmRules.CAMP_FLIP_WINDOW then
			kept = kept + 1
			times[kept] = times[i]
		end
	end
	for i = #times, kept + 1, -1 do
		times[i] = nil
	end
	times[kept + 1] = now
	local n = kept + 1
	return n, n > FarmRules.CAMP_FLIP_MAX
end

-- Camp memory: farm drops its camp whenever the mode ends, the mode does not suit farming or the enemy-half
-- withdraw fires, and the next pick took the camp nearest to where the bot then stood. A short team_roam
-- snipe or a mode flip therefore changed the camp (game 063: 1334 camp switches, 92 back-and-forth pairs
-- within 60s). A camp dropped for one of those soft reasons is picked again for CAMP_REMEMBER seconds if it
-- is still in the allowed list (not cleared, not banned) and not more than CAMP_REMEMBER_MARGIN farther
-- than the nearest camp (after a TP across the map the new nearest camp wins).
--   why          reason of the new pick ("pick" only: cleared / ally-on-camp / uncovered want another camp)
--   dropWhy      why the remembered camp was dropped
--   keptAt       when it was dropped
--   keptDist     distance from the bot to the remembered camp
--   nearestDist  distance to the camp the plain pick would take (nil: none)
FarmRules.CAMP_REMEMBER = 30
FarmRules.CAMP_REMEMBER_MARGIN = 2500
FarmRules.SOFT_DROP = { ["mode-end"] = true, ["mode-not-suitable"] = true, ["withdraw"] = true }
function FarmRules.ReuseDroppedCamp(now, why, dropWhy, keptAt, keptDist, nearestDist)
	if why ~= "pick" or keptAt == nil or keptDist == nil or not FarmRules.SOFT_DROP[dropWhy] then
		return false
	end
	if now - keptAt > FarmRules.CAMP_REMEMBER then
		return false
	end
	return nearestDist == nil or keptDist <= nearestDist + FarmRules.CAMP_REMEMBER_MARGIN
end

return FarmRules
