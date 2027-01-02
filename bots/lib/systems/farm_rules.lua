-- Shared bot system: pure farm rules (no bot API calls), so they can be tested with plain numbers.
-- Used by bots/lib/data/site.lua (camp side) and mode_farm_generic.lua (enemy camps while behind, idle
-- fallback, camp keep window).
local FarmRules = {}
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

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

-- Camp finish (#333, game 132; maintainer: "bots still often leave 1 unit in jungle camp, leave them without
-- clearing"). A bot at its camp whose last neutrals die within a few seconds of its attacks keeps farm at a floor
-- desire for at most FINISH_MAX seconds, so a push, a roam or a mild retreat walk does not take it away first.
--   s.n, s.hp, s.maxHp  the camp's neutrals the bot would hit (count, HP left, their max HP)
--   s.dps               the bot's attack damage per second (armor and evasion ignored: an estimate)
--   s.botHp             the bot's HP ratio; s.enemies enemy heroes within 1200; s.teamFight Fu.IsInTeamFight
--   s.dist              bot to the camp; s.elapsed seconds since the finish started (nil: not started)
--   s.desire            farm's own desire this frame; 0 is a hard stop (siege, enemies at base, a fight nearby)
--   s.hardExit          farm's exit reason is one that must not be floored (FINISH_HARD_EXIT)
--   s.laning            laning phase (the laning mode owns the lane then)
--   s.defendDesire      this bot's highest defend desire over the lanes, pre-defend lifts left out (Defend.LaneRead)
--   s.preDefendDesire   its highest forecast pre-defend desire (why "pre-defend", #388)
-- The floor (0.64) is above push (0.41-0.60 in game 132), roam, ward, rune, assemble and a retreat walk with no
-- enemy near (0.14-0.35), and below a defend (0.75), a fight (attack 0.65-0.95), a real retreat (0.9+) and the
-- strength/advantage push (0.78/0.80). Any defend at or above the floor that is not a forecast pre-defend wins (why
-- "defend"), on any lane. A forecast pre-defend (SENT_DESIRE 0.75 in #388) is not urgent (the tower is not hit yet):
-- FINISH_FLOOR_PREDEFEND (0.77) beats it, still under the strength push.
-- Returns the floor (nil: none), why (nil reason / "ok") and the seconds the bot needs for the neutrals.
FarmRules.FINISH_FLOOR = 0.64
FarmRules.FINISH_FLOOR_PREDEFEND = 0.77
FarmRules.FINISH_MAX = 5
FarmRules.FINISH_KILL_SECS = 4
FarmRules.FINISH_LOW_KILL_SECS = 6
FarmRules.FINISH_LOW_HP_SHARE = 0.4
FarmRules.FINISH_BOT_HP = 0.35
FarmRules.FINISH_START_DIST = 700
FarmRules.FINISH_KEEP_DIST = 900
FarmRules.FINISH_HARD_EXIT = {
	defend_ping = true,
	serious_defend = true,
	enemy_half_withdraw = true,
	wave_claim = true,
	idle_fallback = true,
	low_hp = true,
	aegis_push = true,
	enemies_on_hg = true,
	enemies_at_ancient = true,
	retreating_ally = true,
	teamfight_nearby = true,
	early_exit = true,
	dead = true,
}
-- Quick enough to start: the neutrals die within FINISH_KILL_SECS, or at most 2 creeps under FINISH_LOW_HP_SHARE of
-- their max HP die within FINISH_LOW_KILL_SECS (a support's low dps).
function FarmRules.FinishQuick(n, hp, maxHp, killSecs)
	if killSecs <= FarmRules.FINISH_KILL_SECS then
		return true
	end
	return n <= 2 and hp <= (maxHp or 0) * FarmRules.FINISH_LOW_HP_SHARE and killSecs <= FarmRules.FINISH_LOW_KILL_SECS
end
function FarmRules.FinishFloor(s)
	local n, hp = s.n or 0, s.hp or 0
	local killSecs = hp / math.max(s.dps or 0, 1)
	if n <= 0 then
		return nil, "cleared", 0
	end
	if (s.desire or 0) <= 0 or s.hardExit then
		return nil, "hard", killSecs
	end
	if s.laning then
		return nil, "laning", killSecs
	end
	if (s.enemies or 0) > 0 then
		return nil, "enemy", killSecs
	end
	if s.teamFight then
		return nil, "fight", killSecs
	end
	if (s.botHp or 0) <= FarmRules.FINISH_BOT_HP then
		return nil, "hurt", killSecs
	end
	local started = s.elapsed ~= nil
	if (s.dist or math.huge) > (started and FarmRules.FINISH_KEEP_DIST or FarmRules.FINISH_START_DIST) then
		return nil, "left", killSecs
	end
	if started and s.elapsed >= FarmRules.FINISH_MAX then
		return nil, "timeout", killSecs
	end
	if not started and not FarmRules.FinishQuick(n, hp, s.maxHp, killSecs) then
		return nil, "slow", killSecs
	end
	local floor = FarmRules.FINISH_FLOOR
	if (s.defendDesire or 0) >= floor then
		return nil, "defend", killSecs
	end
	if (s.preDefendDesire or 0) >= floor then
		floor = FarmRules.FINISH_FLOOR_PREDEFEND
	end
	return floor, "ok", killSecs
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

-- A hurt idle bot goes home (#140, game 092, 37:45-37:58: Puck stood 10 s at 23% HP where she killed Nature's Prophet with
-- every mode at 0, then the idle fallback walked her to a wave, 4300 from the fountain). Under IDLE_LOW_HP, with no heal
-- running (healing: a salve, tango, bottle, urn or vessel heal), the idle check fires after IDLE_AFTER_LOW_HP instead of
-- IDLE_AFTER and the walk goes to our fountain. The 35% is the card's guess, to tune in games.
FarmRules.IDLE_LOW_HP = 0.35
FarmRules.IDLE_AFTER_LOW_HP = 3
function FarmRules.IdleLowHp(hp, healing)
	return hp ~= nil and hp < FarmRules.IDLE_LOW_HP and not healing
end
-- The seconds of idling before the fallback fires.
function FarmRules.IdleAfter(lowHp)
	return lowHp and FarmRules.IDLE_AFTER_LOW_HP or FarmRules.IDLE_AFTER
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
-- 8300: what a hero walks in the 25 s the walk home lasts at most (PushRules.WINDOW_END_WITHDRAW_SECONDS), at a move speed
-- of about 330. It was 7000: in game 252, 14 walks from deep in their half had no goal, the nearest one 7199 to 9103 away.
FarmRules.WINDOW_END_GOAL_RANGE = 8300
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

-- The window-end goal camp stays the farm's camp for WINDOW_END_GOAL_KEEP after the goal was picked (#12, game 213
-- fix; tracker #87 item 204): Sniper's goal (t=2483) was dropped on a mode end and the next pick took another own-half
-- camp (t=2513 `camp-switch why=mode-end>own-half`: the goal was taken once only), and Warlock's goal camp (set t=2507)
-- lost to the 3s closer-camp switch at t=2522 (`why=closer`).
-- GoalCampRetake: the goal camp may be picked (again): not used yet, or used and its last drop was a soft one
-- (SOFT_DROP) of that same camp. used: the goal camp was set before; dropKey / dropWhy: the camp memory (the last soft
-- drop's camp and reason; nil when a hard drop or a new camp cleared it); goalKey: the goal's camp key.
function FarmRules.GoalCampRetake(used, dropKey, dropWhy, goalKey)
	if not used then
		return true
	end
	return goalKey ~= nil and dropKey == goalKey and FarmRules.SOFT_DROP[dropWhy] == true
end
-- GoalCampKeep: the camp now held (campKey) is the goal camp, picked goalAt (DotaTime), within WINDOW_END_GOAL_KEEP:
-- the closer-camp switch leaves it.
function FarmRules.GoalCampKeep(now, goalAt, goalKey, campKey)
	return goalKey ~= nil and campKey == goalKey and goalAt ~= nil and now - goalAt <= FarmRules.WINDOW_END_GOAL_KEEP
end
-- The strength push's close-out stops a walk home (push.lua `window-end-withdraw-skip why=strength-go`, #405 / #87 game
-- 244 fix). Game 244: at t=3234 Bloodseeker's walk home took a goal camp in our half 5454 away (`window-end-goal
-- kind=camp at=1922,-3975`); at t=3236 the close-out stopped the walk, but the farm pick still took that goal
-- (`camp-switch why=withdraw>window-end-goal`, and `window-end-goal-kept why=retake` at t=3247 once the window-end
-- state read why=allies), and his farm (0.77) and the strength push (0.78) took turns for 25s (`mode=farm/0.77
-- moved=3 path=3316`). So the close-out clears what the walk left for the farm pick: the goal of that window end, the
-- own-half-only pick (FarmMode.OwnHalfOnly) and the own-half camp picked since that window end. s: why (the
-- window-end state's why, read within a second), endAt (its window end), goalEndAt (the walk goal's window end; nil:
-- none), ownHalfLeft (seconds left of the own-half-only pick), pickAt (when the own-half camp was picked; nil: none),
-- unaccounted (their living heroes unaccounted for, why=safe only).
-- Returns { goal =, ownHalf =, pick = } (what to clear), or nil when there is nothing. The base close-out's stay
-- (why=outnumber, PushRules.CloseOutHolds; #87 game 244 decision) clears them the same way.
-- A walk that ended out of danger (why=safe, #87 D1 of 2026-12-30: "after the walk the bot is free for its normal
-- modes") clears them too, while fewer than PushRules.WINDOW_END_UNACCOUNTED_MIN of theirs are unaccounted for
-- (s.unaccounted, push.lua's read of that window end; nil: not read, nothing cleared). Headless games 326 / 327: after
-- all 32 `window-end-walk-stop why=safe` lines the pick took the walk's goal camp or another own-half camp 5900-9800
-- away (`camp-switch why=withdraw>window-end-goal`, `withdraw>own-half`), so the bot still crossed the map.
FarmRules.WINDOW_END_CLEAR_WHY = { ["strength-go"] = true, outnumber = true, safe = true }
function FarmRules.StrengthGoClear(s)
	if s == nil or not FarmRules.WINDOW_END_CLEAR_WHY[s.why or ""] or s.endAt == nil then
		return nil
	end
	if s.why == "safe" then
		local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
		if type(s.unaccounted) ~= "number" or s.unaccounted >= PushRules.WINDOW_END_UNACCOUNTED_MIN then
			return nil
		end
	end
	local clear = {
		goal = s.goalEndAt ~= nil and s.goalEndAt == s.endAt,
		ownHalf = (s.ownHalfLeft or 0) > 0,
		pick = s.pickAt ~= nil and s.pickAt >= s.endAt,
	}
	if not (clear.goal or clear.ownHalf or clear.pick) then
		return nil
	end
	return clear
end
-- The own-half pick is kept like a goal camp (#87 item 204, game 242): with no goal camp (kind=none or a wave) the camp
-- the own-half pick took after the walk home was left again within 40 s, by the closer-camp switch (Keeper t=1835,
-- t=2571: `camp-switch why=closer`) or by a new nearest pick after a soft drop of it (Keeper t=2450 and Techies
-- t=2169 / t=2179: `withdraw>own-half`, `mode-end>own-half`). For OWN_HALF_PICK_KEEP seconds after that pick (pickAt,
-- pickKey) the closer switch leaves it (OwnHalfPickKeep), and the own-half pick takes it again after a soft drop of it
-- (OwnHalfPickRetake; dropKey / dropWhy: the camp memory, as GoalCampRetake). 40 s: the tracker item's window (at most
-- one camp switch in the 40 s after `window-end-withdraw`), counted here from the pick. A choice, not game data.
FarmRules.OWN_HALF_PICK_KEEP = 40
function FarmRules.OwnHalfPickKeep(now, pickAt, pickKey, campKey)
	return pickKey ~= nil and campKey == pickKey and pickAt ~= nil and now - pickAt <= FarmRules.OWN_HALF_PICK_KEEP
end
function FarmRules.OwnHalfPickRetake(now, pickAt, pickKey, dropKey, dropWhy)
	if pickKey == nil or pickAt == nil or now - pickAt > FarmRules.OWN_HALF_PICK_KEEP then
		return false
	end
	return dropKey == pickKey and FarmRules.SOFT_DROP[dropWhy] == true
end
-- Why the window-end goal found nothing (FarmRules.WindowEndGoal nil; #87 item 204, game 242: kind=none on 18 of 28
-- window-end-goal lines, every one after `window-end-withdraw why=deep-base`). cands, range: as WindowEndGoal. Returns
-- why ("no-cands": none in our half; "far": none within range; "taken": those within range are allies' goals), the
-- nearest candidate's distance (nil: none) and how many are within range.
function FarmRules.WindowEndGoalMiss(cands, range)
	range = range or FarmRules.WINDOW_END_GOAL_RANGE
	local nearest, inRange, own = nil, 0, 0
	for _, cand in ipairs(cands or {}) do
		if not cand.enemyHalf and not cand.enemyCamp and cand.dist ~= nil then
			own = own + 1
			if nearest == nil or cand.dist < nearest then
				nearest = cand.dist
			end
			if cand.dist <= range then
				inRange = inRange + 1
			end
		end
	end
	if own == 0 then
		return "no-cands", nearest, inRange
	end
	if inRange == 0 then
		return "far", nearest, inRange
	end
	return "taken", nearest, inRange
end
-- The walk-home goal of a window end (#87, game 276 fix): the wave or camp FarmRules.WindowEndGoal picked (best), else
-- our nearest standing tower (home.tower: its name; home.loc: the spot farm walks to), else our Ancient (no tower
-- left). The walk went to that tower before too; the goal now names it, so the line reads kind=home-tower tower=
-- instead of kind=none (game 276 t=2827: Undying `window-end-goal kind=none ... miss=far nearest=8767` deep in
-- Radiant's base). A home goal has no key and no camp: it holds no claim against an ally's goal and the farm pick does
-- not take it as a camp. Returns { kind =, key =, loc =, camp =, tower =, home = }; kind: wave / camp / home-tower /
-- home-ancient.
-- Which of our towers the window-end walk home goes to when no wave or camp is its goal (#87, live game on 3f2b3ab
-- t=2198-2212): Bloodseeker at Radiant's bottom barracks (-4032,-5816), pushing the bottom lane, took our nearest tower in
-- a straight line, badguys_tower2_mid (dist=10922), and the walk to it ran through Radiant's base past their mid T3 and
-- their standing mid T2 (`tower-detour ... skip=no-path`). Now: our nearest standing tower on the lane the bot pushed
-- (pick=lane), else the nearest one whose walk passes no standing enemy tower (pick=clear), else none (the caller takes
-- our Ancient, pick=ancient). The walk is a straight segment, not a read path: a tower passes it when the segment comes
-- within reach of it. From their base (inBase) the walk leaves by that tower's lane, so that lane's enemy T3 must be down
-- too (the segment from their base to our mid T2 misses their mid T3 by ~1540 and their mid T2 by ~1180).
-- from: { x, y }; towers: our standing lane towers { name, lane, x, y }; enemyTowers: theirs standing { lane, tier, x, y }
-- (nil: not read, the lane pick did not need them); reach: a tower's attack range plus HOME_TOWER_PASS_MARGIN. Returns
-- the tower entry (nil: none) and the pick.
FarmRules.HOME_TOWER_PASS_MARGIN = 200
-- Tower attack range (game_values.lua Tower[n].AttackRange, 700 on every tier, npc_units.txt).
FarmRules.HOME_TOWER_REACH = (
	GameValues.Tower ~= nil and GameValues.Tower[3] ~= nil and GameValues.Tower[3].AttackRange or 700
) + FarmRules.HOME_TOWER_PASS_MARGIN
-- The push lane counts when the bot ran its push think this long before the window end, or later.
FarmRules.HOME_TOWER_LANE_SECONDS = 15
function FarmRules.SegmentPointDistance(ax, ay, bx, by, px, py)
	local dx, dy = bx - ax, by - ay
	local len2 = dx * dx + dy * dy
	local t = len2 > 0 and ((px - ax) * dx + (py - ay) * dy) / len2 or 0
	t = math.max(0, math.min(1, t))
	local cx, cy = ax + t * dx, ay + t * dy
	return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
end
function FarmRules.WindowEndHomeLaneTower(from, pushLane, towers)
	local best, bestDist = nil, math.huge
	if pushLane == nil then
		return nil
	end
	for _, tower in ipairs(towers or {}) do
		local dist = math.sqrt((tower.x - from.x) * (tower.x - from.x) + (tower.y - from.y) * (tower.y - from.y))
		if tower.lane == pushLane and dist < bestDist then
			best, bestDist = tower, dist
		end
	end
	return best
end
function FarmRules.WindowEndHomeTower(from, pushLane, towers, enemyTowers, reach, inBase)
	local laneTower = FarmRules.WindowEndHomeLaneTower(from, pushLane, towers)
	if laneTower ~= nil then
		return laneTower, "lane"
	end
	local best, bestDist = nil, math.huge
	for _, tower in ipairs(towers or {}) do
		local passes = false
		for _, enemy in ipairs(enemyTowers or {}) do
			if
				inBase and enemy.lane == tower.lane and enemy.tier == 3
				or FarmRules.SegmentPointDistance(from.x, from.y, tower.x, tower.y, enemy.x, enemy.y) <= reach
			then
				passes = true
				break
			end
		end
		local dist = math.sqrt((tower.x - from.x) * (tower.x - from.x) + (tower.y - from.y) * (tower.y - from.y))
		if not passes and dist < bestDist then
			best, bestDist = tower, dist
		end
	end
	if best ~= nil then
		return best, "clear"
	end
	return nil, "ancient"
end
function FarmRules.WindowEndHomeGoal(best, home)
	if best ~= nil then
		return { kind = best.kind, key = best.key, loc = best.loc, camp = best.camp, home = false }
	end
	home = home or {}
	return {
		kind = home.tower ~= nil and "home-tower" or "home-ancient",
		key = nil,
		loc = home.loc,
		camp = nil,
		tower = home.tower,
		lane = home.lane,
		home = true,
	}
end
-- The window-end state's answers that stop farm's walk home at once (mode_farm_generic.lua EnemyHalfWithdrawWhy): a
-- fight it wins, a finish, allies, a group push it joins (game 186 fix), a new window, the strength push's close-out
-- (#405 / #87) and the base close-out (#87 game 244 decision). Game 276 t=2827-2828: Undying's deep-base walk stopped
-- within 1.5 s (farm active at desire 0.00, so the walk was off) and the stay line did not print again (it prints once
-- per window end and why; his fight-wins stay of t=2820 had used it), so farm now logs each stop
-- (`[SHy-FARM] window-end-walk-stop`).
FarmRules.WINDOW_END_WALK_STOPS = {
	["fight-wins"] = true,
	finishing = true,
	allies = true,
	join = true,
	window = true,
	["strength-go"] = true,
	outnumber = true,
	-- Out of danger (#87 D1 of 2026-12-30, PushRules.WindowEndSafe): the walk ends there, with no why=finish walk on to
	-- our half.
	safe = true,
}
function FarmRules.WindowEndWalkStops(why)
	return why ~= nil and FarmRules.WINDOW_END_WALK_STOPS[why] == true
end

-- After a safe stop (#87 D2, goodnight 2027-01-02; the maintainer delegated Q-W / tracker item 342 to Fable's verdict):
-- the general own-half withdraw's `behind` (a lane flag, push.lua's enemyHalfOff) and `fewer-alive` (a team count) do
-- not start the walk home while all three hold, read once a second (mode_farm_generic.lua FarmMode.AfterSafeFreeTick):
--   1. fewer than PushRules.WINDOW_END_UNACCOUNTED_MIN (3) of their living heroes unaccounted for (D1 of 2026-12-30:
--      "what comes next follows enemy positions");
--   2. ours alive AFTER_SAFE_FREE_MIN_ALIVE (3) or more and at most AFTER_SAFE_FREE_MAX_DOWN (1) fewer than theirs
--      (4v5, 3v4, 5v5 stay; 3v5, 2v3, 1v5 walk home as before: with 2 of theirs alive "under 3 unaccounted" is always
--      true, and two down is a lost fight on contact);
--   3. no new window end and no advantage window running since the stop.
-- The first read that fails ends it for that safe stop (no re-arming when the reads come back). The `outnumbered`
-- reason (their heroes seen near the bot) is never freed: a freed reason falls through to it. Games 330-389: 379
-- `after-safe-withdraw` lines after 1021 safe stops, fewer-alive 193 (142 of them 4v5 / 3v4), outnumbered 157,
-- behind 29. Choices of that verdict, not game data.
FarmRules.AFTER_SAFE_FREE_WHY = { behind = true, ["fewer-alive"] = true }
FarmRules.AFTER_SAFE_FREE_MIN_ALIVE = 3
FarmRules.AFTER_SAFE_FREE_MAX_DOWN = 1
function FarmRules.AfterSafeFreeSuppresses(why)
	return why ~= nil and FarmRules.AFTER_SAFE_FREE_WHY[why] == true
end
-- When it arms (#87 D9, goodnight 2027-01-02, amends D2; the maintainer delegated to Fable's verdict): on a window-end
-- answer of safe kept for this window end (safeEnd == endAt, not active), with no farm window-end walk running, both
-- after a walk stop and for a bot already safe with no walk (games 330-413: 631 of 2223 `window-end-safe` lines were
-- walk=-). Only while the tick's enemy-edge read (their heroes last seen within 2500 in the last 5 s) is under
-- AFTER_SAFE_FREE_EDGE_MAX: deaths within 10 s of the safe line were 17.5% (no walk) and 6.8% (walk stopped) with 3 or
-- more of theirs near, 1.5% and 0.9% with fewer; 16 of the 20 no-walk deaths were end=losing-fight. Once per bot per
-- window end (armedEnd: the endAt of the bot's last arming, ended or not): `why=safe` comes back every tick for 25 s, so
-- without it D2's "no re-arming" breaks. A later tick of the same window end may arm when an earlier one was over the
-- bound. Choices of that verdict, not game data.
FarmRules.AFTER_SAFE_FREE_EDGE_MAX = 3
-- s: active, why, endAt, safeEnd (the window-end tick's state), walking (a farm window-end walk runs), armedEnd, edge (nil:
-- no read in this window end). Returns arm.
function FarmRules.AfterSafeFreeArms(s)
	if s.active or s.why ~= "safe" or type(s.endAt) ~= "number" or s.safeEnd ~= s.endAt or s.walking then
		return false
	end
	if s.armedEnd ~= nil and s.armedEnd == s.endAt then
		return false
	end
	return type(s.edge) == "number" and s.edge < FarmRules.AFTER_SAFE_FREE_EDGE_MAX
end
-- s: ended (the latch: an earlier read failed), newWindow, alliesAlive, enemiesAlive, unaccounted (nil: no read).
-- Returns free, endWhy (new-window / deficit / unaccounted on the read that ends it; nil while free or already ended).
function FarmRules.AfterSafeFreeStep(s)
	if s.ended then
		return false, nil
	end
	if s.newWindow then
		return false, "new-window"
	end
	local ours, theirs = s.alliesAlive, s.enemiesAlive
	if
		type(ours) ~= "number"
		or type(theirs) ~= "number"
		or ours < FarmRules.AFTER_SAFE_FREE_MIN_ALIVE
		or theirs - ours > FarmRules.AFTER_SAFE_FREE_MAX_DOWN
	then
		return false, "deficit"
	end
	local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	if type(s.unaccounted) ~= "number" or s.unaccounted >= PushRules.WINDOW_END_UNACCOUNTED_MIN then
		return false, "unaccounted"
	end
	return true, nil
end

-- Camp gate and camp value (#140, live game 180 12:50; maintainer: "can we gate by camp level? small camp can be
-- soloed earlier. can we also make bot choose which camp to farm?"). Site.IsModeSuitableToFarm let a hero farm only
-- from level 8: a level-7 Wraith King at 12:45-13:00 still had farm as his best mode (0.06, no other mode wanted him),
-- so every think picked a camp, dropped it as mode-not-suitable and walked back (`[SHy-STUCK] mode=farm/0.06
-- moved=242 path=882`, `camp-kept ... drop=mode-not-suitable n=31`). Now each camp type has its own level, and the
-- pick takes the camp worth the most gold per second instead of the nearest one.
--
-- The levels are a first guess, to tune in games. Ancient keeps the old level 10 + armor 6 rule.
FarmRules.CAMP_LEVEL = { small = 3, medium = 5, large = 7, ancient = 10 }
FarmRules.ANCIENT_ARMOR = 6
-- A camp is started only at this share of max HP or more.
FarmRules.CAMP_START_HP = 0.6
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")
-- The laning phase: a camp is taken only between waves (no lane creep of either team within LANE_CREEP_RADIUS), only a
-- small or medium camp, and only within LANE_CAMP_DIST: laning keeps priority. The phase is the bot's own (c.lanePhase,
-- #352: until a T1 of its lane falls, at most 15:00); without it, the clock as before #352: until 10:00 (8:00 in turbo).
FarmRules.LANE_PHASE_END = 600
FarmRules.LANE_PHASE_END_TURBO = 480
FarmRules.LANE_CREEP_RADIUS = 1200
FarmRules.LANE_CAMP_DIST = 1500
-- A camp's total HP and average bounty per type, from scripts/npc/npc_units.txt (7.42 game files, 2026-12-11:
-- StatusHealth, BountyGoldMin/Max) summed over a typical make-up of that camp type. The make-up is not in
-- npc_units.txt (unverified, a camp can spawn several sets): small = kobolds 3 x 280 + tunneler 325 + taskmaster 400
-- (1565 HP, ~53 gold) or gnolls 3 x 400 (1200, ~51); medium = wolves 2 x 500 + alpha 600 (1600, ~72) or centaurs
-- outrunner 350 + khan 1100 (1450, ~68) or satyrs 2 x 300 + soulstealer 600 (1200, ~49); large = hellbears
-- ursa warrior 950 + 2 x champion 700 (2350, ~132), dark trolls 2 x 500 + warlord 1100 (2100, ~82), wildkin
-- 2 x 350 + enraged 950 (1650, ~89); ancient = black dragon 2000 + 2 x drake 950 (3900, ~156), thunder lizards
-- 1700 + 2 x 800 (3300, ~152), granite golem 1500 + 2 x rock golem 800 (3100, ~142).
FarmRules.CAMP_HP = { small = 1400, medium = 1450, large = 2050, ancient = 3400 }
FarmRules.CAMP_GOLD = { small = 52, medium = 63, large = 97, ancient = 150 }
-- A camp of unknown type counts as medium.
FarmRules.DEFAULT_TYPE = "medium"
-- The camp held a moment ago stays the pick unless another one scores this much better.
FarmRules.KEEP_BETTER = 1.3

function FarmRules.CampType(campType)
	if FarmRules.CAMP_LEVEL[campType or ""] ~= nil then
		return campType
	end
	return FarmRules.DEFAULT_TYPE
end

-- c: { type, level, armor, hp (share of max), now (DotaTime), turbo, dist (bot to camp), laneCreeps (lane creeps of
-- either team within LANE_CREEP_RADIUS), laneDist (the laning-phase distance limit; nil: LANE_CAMP_DIST), lanePhase (the
-- bot's laning phase, #352; nil: the clock) }. Returns ok
-- and why: "ok" | "level" | "armor" | "hp" | "lane-type" |
-- "lane-far" | "lane-wave".
function FarmRules.CampAllowed(c)
	local campType = FarmRules.CampType(c.type)
	if (c.level or 0) < FarmRules.CAMP_LEVEL[campType] then
		return false, "level"
	end
	if campType == "ancient" and (c.armor or 0) < FarmRules.ANCIENT_ARMOR then
		return false, "armor"
	end
	if (c.hp or 0) < FarmRules.CAMP_START_HP then
		return false, "hp"
	end
	local laneEnd = c.turbo and FarmRules.LANE_PHASE_END_TURBO or FarmRules.LANE_PHASE_END
	if LanePhaseRules.Or(c.lanePhase, (c.now or 0) < laneEnd) then
		if campType ~= "small" and campType ~= "medium" then
			return false, "lane-type"
		end
		if (c.dist or math.huge) > (c.laneDist or FarmRules.LANE_CAMP_DIST) then
			return false, "lane-far"
		end
		if (c.laneCreeps or 0) > 0 then
			return false, "lane-wave"
		end
	end
	return true, "ok"
end

-- c: { type, dist (walk distance; an enemy camp's is already weighted), speed (move speed), dps (attack damage per
-- second, cleave and spells ignored) }. Returns score (gold per second of walk + kill), gold, walk s, kill s.
function FarmRules.CampScore(c)
	local campType = FarmRules.CampType(c.type)
	local walk = (c.dist or 0) / math.max(100, c.speed or 300)
	local kill = FarmRules.CAMP_HP[campType] / math.max(10, c.dps or 50)
	local gold = FarmRules.CAMP_GOLD[campType]
	return gold / math.max(1, walk + kill), gold, walk, kill
end

-- cands: { { key, score } } of the allowed camps; keepKey: the camp held a moment ago (nil: none). Returns the index
-- of the pick and of the runner-up (nil when none). The held camp stays unless another scores KEEP_BETTER times more.
function FarmRules.PickBest(cands, keepKey)
	local best, second, keep = nil, nil, nil
	for index, cand in ipairs(cands or {}) do
		if best == nil or cand.score > cands[best].score then
			second = best
			best = index
		elseif second == nil or cand.score > cands[second].score then
			second = index
		end
		if keepKey ~= nil and cand.key == keepKey then
			keep = index
		end
	end
	if
		keep ~= nil
		and best ~= nil
		and keep ~= best
		and cands[best].score < cands[keep].score * FarmRules.KEEP_BETTER
	then
		if second == keep then
			second = best
		end
		return keep, second
	end
	return best, second
end

-- A camp the farm mode dropped as mode-not-suitable while farm itself was the active mode (the level gate, not
-- another mode taking the bot) is not picked again from the camp memory for UNSUITED_WAIT s after that drop: the
-- pick / drop on every think walked the bot to the remembered camp and back (#140, live game 180).
--   dropWhy     why the remembered camp was dropped
--   selfDrop    farm was the active mode at that drop
--   lastDropAt  the latest drop of that camp
FarmRules.UNSUITED_WAIT = 5
function FarmRules.UnsuitedWait(now, dropWhy, selfDrop, lastDropAt)
	return dropWhy == "mode-not-suitable"
		and selfDrop == true
		and lastDropAt ~= nil
		and now - lastDropAt < FarmRules.UNSUITED_WAIT
end

-- The camp memory (PickCamp's FindKeptCamp) skips a camp dropped as mode-not-suitable for UNSUITED_WAIT s after its
-- latest drop, whichever mode was active (game 182 13:11: `camp-kept camp=3978,-5027 drop=mode-not-suitable age=0.3
-- n=17` while the push mode held Wraith King: every farm think picked it from the memory and dropped it again).
-- UnsuitedWait above stops the whole pick when farm itself dropped it; this one only hides the memory, so the plain
-- value pick (which keeps the last camp for 30 s) still runs and the farm desire takes the same path as before.
function FarmRules.MemoryWait(now, dropWhy, lastDropAt)
	return dropWhy == "mode-not-suitable" and lastDropAt ~= nil and now - lastDropAt < FarmRules.UNSUITED_WAIT
end

return FarmRules
