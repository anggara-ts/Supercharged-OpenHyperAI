-- Pure rules for a dead-enemy window (#324, no bot API calls), so tests/test_window_rules.lua drives them with plain
-- numbers. bots/lib/systems/window_stay.lua reads the game and calls these.
--
-- Game 099 36:04-36:58 (maintainer: "minute 36, 4 dire team dead. radiant team already pushing top lane and hitting
-- barracks, and then just teleport back to radiant base only to push middle lane"): Radiant took the Dire top T3 at
-- t=2164 and hit the melee barracks; four Dire heroes died at 2154-2180 and only Spirit Breaker was alive for ~25 s.
-- Lina (`advantage-push dead=4 respawnLeft=18`, hp 0.31, no enemy near) went retreat 1.10 next to their Ancient and
-- TP'd home (`tpscroll why=撤退:3 foes=0 allies=0`), as did Dark Willow (0.21, creep-low under a tower) and Death
-- Prophet (0.33). After the fountain the team gathered at mid (`hg-gather-lane pick=2 why=most-allies counts=1/2/0`)
-- and the window's lane went mid when the top ranged barracks fell (`window-lane lane=2 why=target-down`), while the
-- top melee barracks stood.
local WindowRules = {}

WindowRules.DEAD = 3 -- enemy heroes dead
WindowRules.RESPAWN_MIN = 15 -- the next of them back in more than this many seconds
WindowRules.HOME_HP = 0.20 -- under this a hero still goes home
WindowRules.HOME_KEEP_HP = 0.40 -- a hero sent home keeps going until this (HP ticking around 0.20 must not flip it)
WindowRules.CREEP_HP = 0.35 -- creeps hitting a hero under this: step out of them
WindowRules.FOUNTAIN_MIN = 6000 -- nearer the own fountain the usual rules stay (topping up, the heal-trip floor)
WindowRules.ENEMY_FOUNTAIN_MIN = 2000 -- nearer their fountain the retreat's run from it stays (it runs at 1560)

-- The window (s.dead: enemies dead with 5s+ of respawn left, s.deadLong: with 20s+ left, s.respawnIn: the shortest
-- respawn left, KillWindow.DeadCounts; s.alliesAlive, s.enemiesAlive). One enemy about to come back does not close it
-- while three others stay dead 20s+ (game 099 t=2193: dead=4 deadLong=3 respawnLeft=12).
function WindowRules.Open(s)
	if (s.alliesAlive or 0) <= (s.enemiesAlive or 5) then
		return false
	end
	if (s.deadLong or 0) >= WindowRules.DEAD then
		return true
	end
	return (s.dead or 0) >= WindowRules.DEAD and (s.respawnIn or 0) > WindowRules.RESPAWN_MIN
end

-- What a hurt hero does in the window. s: the window inputs above, plus
--   hp (0-1), enemiesNear (enemy heroes within 1600), towerFire / creepFire (hit by a tower / creeps in the last
--   1.5s), stuck (rooted, stunned or hexed), fountainDist, enemyFountainDist, channeling (a TP or another channel),
--   wasHome (this rule sent the hero home and he has not healed past HOME_KEEP_HP)
-- Returns nil (no window: the usual retreat and TP rules), or:
--   "home"     go home as usual: under HOME_HP, or stuck under tower fire
--   "step-out" tower or creep fire: retreat may walk him out, but no TP home
--   "stay"     no retreat and no TP home: he keeps hitting the buildings (barracks don't attack)
-- and why.
function WindowRules.Stay(s)
	if s.channeling then
		return nil, "channel"
	end
	if not WindowRules.Open(s) then
		return nil, "closed"
	end
	if (s.enemiesNear or 0) > 0 then
		return nil, "enemies"
	end
	if (s.fountainDist or 0) <= WindowRules.FOUNTAIN_MIN then
		return nil, "home-side"
	end
	-- Their fountain shoots: the retreat's run from it (Retreat.ShouldRun, 1560) stays.
	if (s.enemyFountainDist or math.huge) <= WindowRules.ENEMY_FOUNTAIN_MIN then
		return nil, "enemy-fountain"
	end
	local hp = s.hp or 1
	if hp < WindowRules.HOME_HP or (s.wasHome and hp < WindowRules.HOME_KEEP_HP) then
		return "home", "low"
	end
	if s.towerFire and s.stuck then
		return "home", "stuck"
	end
	if s.towerFire then
		return "step-out", "tower"
	end
	if s.creepFire and hp < WindowRules.CREEP_HP then
		return "step-out", "creeps"
	end
	return "stay", "window"
end

-- The lane the team opened: its T3 is down and a barracks of it stands and was hit (one fell or one is damaged).
-- s.lanes[1..3] = { t3Down =, raxStanding = count, raxHit =, raxHp = the standing barracks' lowest HP share,
-- allies = our heroes counted there (optional) }; s.was: the lane picked before. The lane picked before stays while
-- it is open; else the one with the most allies there, then the lowest barracks HP. Returns the lane or nil.
function WindowRules.OpenedLane(s)
	local lanes = s.lanes or {}
	local function opened(lane)
		local info = lanes[lane]
		return info ~= nil and info.t3Down and (info.raxStanding or 0) > 0 and info.raxHit
	end
	if s.was ~= nil and opened(s.was) then
		return s.was
	end
	local best, bestAllies, bestHp = nil, -1, math.huge
	for lane = 1, 3 do
		if opened(lane) then
			local allies = lanes[lane].allies or 0
			local raxHp = lanes[lane].raxHp or 1
			if allies > bestAllies or allies == bestAllies and raxHp < bestHp then
				best, bestAllies, bestHp = lane, allies, raxHp
			end
		end
	end
	return best
end

return WindowRules
