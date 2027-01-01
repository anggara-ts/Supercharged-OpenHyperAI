-- Pure rules for a laning bot whose own wave is gone (#386, maintainer live game 122: "when laning bots should walk
-- back if there is no ally creep nearby. currently they still offside and being hit by enemy lane creep. probably back
-- off when the last ally creep nearby almost die, after trying to deny it"). No API calls: the API side
-- (lane_no_wave.lua) passes plain tables, so tests/test_lane_no_wave_rules.lua can check them.
-- Game 122 (to t=400): laning only reacted after the hits. creep-aggro-step stepped out once 2+ creeps were on the bot,
-- then the wait spot at the end of the laning Think (the lane front less the stand-off) walked it back into the enemy
-- wave: 28 step / end pairs for Templar Assassin alone.
local NoWaveRules = {}
local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")

-- Our wave is "with" the enemy wave when one of our lane creeps is within this of one of the enemy creeps near the bot
-- (lane_free_wave_rules.lua's OURS_RADIUS): measured from their wave, not from the bot, so a ranged hero standing back
-- still sees its wave, and a bot that backed off sees our next wave reach theirs.
NoWaveRules.OURS_RADIUS = 700
-- Enemy lane creeps within this of the bot start a back-off; once backing, creeps within HOLD_RADIUS keep it (the bot
-- stands just past their acquisition range, up to 800 + pad for a siege creep, so a narrower radius would end it at once
-- and the wait spot would walk it back in).
NoWaveRules.START_RADIUS = 900
NoWaveRules.HOLD_RADIUS = 1500
-- Our last creep there counts as gone when its HP is at most this many hits of the strongest enemy creep near (armour
-- ignored: the creeps' attack damage is read from the units, GetAttackDamage).
NoWaveRules.LAST_HITS = 2
-- The back spot lies this far past every enemy creep's acquisition range (LaneTowerRules.AggroAcquire, game data);
-- the bot holds while it is past their ranges at all, so a creep marching at 325 needs about half a second to close
-- the gap before the next step.
NoWaveRules.BACK_PAD = 150

-- Is our wave gone? ours: { hp } of our lane creeps with the enemy wave; hit: the strongest enemy creep's attack damage
-- (or the strongest enemy hero near's last-hit damage, when that is more). Returns gone, why ("none": no creep of ours
-- there, "dying": every creep of ours there is within LAST_HITS hits of dying, so the wave is being last hit, "ours":
-- one is above that line), and the highest HP among our creeps there (nil when none). Game 133: exactly one left was
-- the only "dying" case, so two or three creeps at 20 HP still counted as a wave and the bot stood in front of theirs.
function NoWaveRules.WaveGone(ours, hit)
	local count = #(ours or {})
	if count == 0 then
		return true, "none", nil
	end
	local line = NoWaveRules.LAST_HITS * (hit or 0)
	local top = 0
	for _, creep in ipairs(ours) do
		top = math.max(top, creep.hp or 0)
	end
	if (hit or 0) > 0 and top <= line then
		return true, "dying", top
	end
	return false, "ours", top
end

-- A losing wave (maintainer, game 171: "when our creep lane wave is losing, we'd better get back before the last ally
-- creep is killed"): with an enemy hero near, LOSING_OURS creeps of ours or fewer left against LOSING_GAP more of theirs
-- near the bot counts as gone before the last one dies. Game 171: Crystal Maiden backed off only at her last creep
-- (t=509 `no-wave-back wave=dying ours=1 enemies=3 to=hold`) and died at t=514 to Mars + Lion; Wraith King (t=555) and
-- Crystal Maiden (t=575) died to the same pair.
NoWaveRules.LOSING_OURS = 2
NoWaveRules.LOSING_GAP = 2
function NoWaveRules.Losing(oursCount, theirsNear, guarded)
	oursCount = oursCount or 0
	return guarded == true
		and oursCount >= 1
		and oursCount <= NoWaveRules.LOSING_OURS
		and (theirsNear or 0) >= oursCount + NoWaveRules.LOSING_GAP
end

-- With this many visible enemy heroes near (s.heroes) the back-off goes all the way to our tower (to=tower), not just
-- out of the creeps' acquisition range: two laners next to a dying wave are the kill (game 171's three deaths).
NoWaveRules.TOWER_HEROES = 2

-- A real wave of ours has to be with theirs this long (s.realFor) before a running back-off ends on it.
NoWaveRules.REAL_HOLD = 0.5

-- s: {
--   enemies     { dist (to the bot), acquire (its acquisition range) } for each enemy lane creep within HOLD_RADIUS
--   ours        { hp } for each of our lane creeps within OURS_RADIUS of one of those enemy creeps
--   enemyHit    the strongest enemy creep's attack damage; heroHit: the strongest enemy hero near's (0: none seen)
--   realFor     seconds a creep of ours above the dying line has been with their wave (nil: none now)
--   wins        the laner beats this wave (LaneCreepWaveRules.Decide says fight: kills them faster than they kill it)
--   active      the bot is already backing off (wider radius)
--   guarded     a visible enemy hero is near the bot (without one, and when the laner wins, the free wave hits the creeps)
--   underTower  the bot is inside one of our towers' reach (the tower takes the wave)
--   deliberate  the bot took creep aggro on purpose (harass-and-reset, aggro pull): it steps back on its own
--   swingOut    its own last-hit swing is going out (a wind-up or a decided release), or team roam's overlay owns a hit
--   denyLast    the last creep of ours is the deny pick: the deny goes first
--   heroes      visible enemy heroes near the bot (0: none)
-- }
-- Returns { act, why, gone, near, lastHp, nearest, wave, toTower }:
--   wave  "none" | "dying" | "losing" (the trigger) | "ours"; toTower: walk to our tower (TOWER_HEROES heroes near)
--   act   "back" (walk out of the creeps' acquisition range toward our tower), "hold" (already out: stay), "pause"
--         (another rule has this think; a running back-off goes on after it), or nil (not now; why= ends a running one)
--   why   nil act: "no-enemy" (no enemy creep near), "wave-back" (a real wave of ours is with theirs), "free" (no
--         enemy hero near and the laner wins the fight: the free wave), "tower" (under our tower);
--         "pause": "busy" | "swing" | "deny"
--   gone  our wave is gone and enemy creeps are near (the wait spot under our tower holds then too)
--   near  enemy creeps counted, nearest: the nearest one's distance (nil: none)
function NoWaveRules.Decide(s)
	local radius = s.active and NoWaveRules.HOLD_RADIUS or NoWaveRules.START_RADIUS
	local near, nearest, clear = 0, nil, true
	for _, creep in ipairs(s.enemies or {}) do
		local dist = creep.dist or math.huge
		if dist <= radius then
			near = near + 1
			if nearest == nil or dist < nearest then
				nearest = dist
			end
			if dist < (creep.acquire or 600) then
				clear = false
			end
		end
	end
	local result = { gone = false, near = near, nearest = nearest }
	if near == 0 then
		result.why = "no-enemy"
		return result
	end
	local gone, goneWhy, lastHp = NoWaveRules.WaveGone(s.ours, math.max(s.enemyHit or 0, s.heroHit or 0))
	result.lastHp = lastHp
	result.wave = goneWhy
	if not gone and NoWaveRules.Losing(#(s.ours or {}), near, s.guarded) then
		gone, result.wave = true, "losing"
	end
	if not gone then
		-- Backing off: a creep of ours above the dying line has to be there for REAL_HOLD s (a new wave, not one HP
		-- reading of a dying creep), else the back-off goes on.
		if s.active and (s.realFor or 0) < NoWaveRules.REAL_HOLD then
			result.wave = "dying"
		else
			result.why = "wave-back"
			return result
		end
	end
	result.gone = true
	-- No enemy hero near to punish and the laner wins against the wave (it kills the creeps faster than they kill it):
	-- the free wave (lane_free_wave.lua) hits these creeps, and a melee laner has to walk into their acquisition range
	-- to reach them, so no back-off. A laner that loses to the wave backs off even with no hero visible (game 133).
	if not s.guarded and s.wins then
		result.gone = false
		result.why = "free"
		return result
	end
	if s.underTower then
		result.why = "tower"
		return result
	end
	if s.deliberate then
		result.act, result.why = "pause", "busy"
		return result
	end
	if s.swingOut then
		result.act, result.why = "pause", "swing"
		return result
	end
	if s.denyLast then
		result.act, result.why = "pause", "deny"
		return result
	end
	result.toTower = (s.heroes or 0) >= NoWaveRules.TOWER_HEROES
	result.act = (clear and not result.toTower) and "hold" or "back"
	return result
end

-- The hold behind our tower (maintainer, live game 176 1:50: "mars on top lane standing still in front of t1 not walking
-- back when creep wave is gone and enemy heroes chased lion"). A back-off that reached our tower ended there
-- (`no-wave-end why=tower`), and the laning wait spot (the lane front less the stand-off) then stood the bot on the
-- lane side of the tower with no creep of ours: t=139-141 `no-wave-back wave=losing ... to=tower`, `no-wave-end
-- why=tower`, then `wait-still kind=wait`. Now, once a back-off reaches our tower, the wait spot is by our lane T1 (the
-- hug spot below with no enemy hero seen, else HOLD_BEHIND behind it toward our fountain) until our next wave is there:
-- HOLD_WAVE_MIN creeps of ours above HOLD_FRESH_HP within HOLD_WAVE_RADIUS of the bot (why=wave), a creep of ours with
-- the enemy wave again (Decide's wave-back: why=creep), or HOLD_MAX s / the end of the laning phase (why=time). Our T1
-- gone ends it too (why=tower). Last hits and denies still run: only the wait spot moves.
NoWaveRules.HOLD_BEHIND = 300
NoWaveRules.HOLD_WAVE_RADIUS = 900
NoWaveRules.HOLD_WAVE_MIN = 2
NoWaveRules.HOLD_FRESH_HP = 0.5
-- A lane wave spawns every 30 s: one more wave's walk and the hold gives up.
NoWaveRules.HOLD_MAX = 35
NoWaveRules.HOLD_END_TIME = 600

-- The spot HOLD_BEHIND (or dist) behind the tower, toward our fountain: { x, y }.
function NoWaveRules.BehindTower(tower, fountain, dist)
	dist = dist or NoWaveRules.HOLD_BEHIND
	local dx, dy = fountain.x - tower.x, fountain.y - tower.y
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		return { x = tower.x, y = tower.y }
	end
	return { x = tower.x + dx / length * dist, y = tower.y + dy / length * dist }
end

-- The hug spot (maintainer, live game 179 9:00, Sniper behind our mid T1 out of reach of the creeps the tower was
-- hitting: "300 behind is too far if there is no enemy visible. probably try hugging the tower instead"; log t=520-543
-- `no-wave-hold spot=behind-tower dist=702`, then `lh-tower` and `lh-prep ... dist=814`). With no enemy hero seen within
-- HUG_HERO_RADIUS for HUG_HERO_MEMORY s, the hold is HUG_DIST from the tower's centre on its lane side (away from our
-- fountain), for every hero: a melee bot's last hits step from there to the creeps the tower hits. A ranged bot (attack
-- range above RANGED_MIN) moves on to within (range - HUG_REACH_PAD) of the nearest enemy creep hitting the tower, but
-- never more than HUG_MAX_FRONT in front of the tower's centre. An enemy hero seen: BehindTower as before.
NoWaveRules.HUG_DIST = 150
NoWaveRules.HUG_MAX_FRONT = 250
NoWaveRules.HUG_REACH_PAD = 50
NoWaveRules.HUG_HERO_RADIUS = 1200
NoWaveRules.HUG_HERO_MEMORY = 3
NoWaveRules.RANGED_MIN = 300
-- The creep our tower itself is shooting (#386 item 40, night of 2026-12-23) is the one to last hit. Game 242: 4
-- `hold=lh-tower` holds, 0 tower last hits in them. The spot was aimed at the nearest creep hitting the tower, not at
-- the tower's target, and the hold fell back to `hold=hug` once no creep hit the tower (Death Prophet t=184-187,
-- Techies t=431-436). Now the tower's target comes first, and its spot may go up to LH_TOWER_MAX_FRONT in front of the
-- tower's centre. The tower's target is within the tower's 700 attack range (GameValues.Tower[1].AttackRange) plus the
-- two hull radii. A creep at that edge, 800 straight out, is within reach (range 500 - 50) from 350 in front, so 450
-- leaves room for a 400-range hero. That spot is still 250 inside the tower's range.
NoWaveRules.LH_TOWER_MAX_FRONT = 450

-- tower, fountain: { x, y }; creep: the creep to last hit { x, y } or nil (our tower's target, else the nearest enemy
-- creep hitting the tower); reach: the ranged bot's range less HUG_REACH_PAD, nil for a melee bot; maxFront: how far in
-- front of the tower's centre the spot may go (nil: HUG_MAX_FRONT; LH_TOWER_MAX_FRONT for the tower's target). Returns
-- the spot { x, y } and its kind: "lh-tower" (moved toward the creep) or "hug".
function NoWaveRules.HugSpot(tower, fountain, creep, reach, maxFront)
	local ux, uy = tower.x - fountain.x, tower.y - fountain.y
	local length = math.sqrt(ux * ux + uy * uy)
	if length < 1 then
		ux, uy = 1, 0
	else
		ux, uy = ux / length, uy / length
	end
	local px, py = tower.x + ux * NoWaveRules.HUG_DIST, tower.y + uy * NoWaveRules.HUG_DIST
	if creep == nil or reach == nil or reach <= 0 then
		return { x = px, y = py }, "hug"
	end
	local dx, dy = px - creep.x, py - creep.y
	local d = math.sqrt(dx * dx + dy * dy)
	if d > reach then
		px, py = creep.x + dx / d * reach, creep.y + dy / d * reach
	end
	local front = (px - tower.x) * ux + (py - tower.y) * uy
	local cap = maxFront or NoWaveRules.HUG_MAX_FRONT
	if front > cap then
		px, py = px - ux * (front - cap), py - uy * (front - cap)
	end
	return { x = px, y = py }, "lh-tower"
end

-- With an enemy hero seen (live game 180, maintainer: "hugging tower when there are 2 enemies is still too far from the
-- laning last hit i think ... just stand by outside visible enemy attack range + safe distance (eg 100), and keep as
-- close to the dying creep when last hitting"): not 300 behind the tower any more, but on our side of the creep the bot
-- would hit (an enemy creep our tower hits, else the lowest-HP enemy creep near the tower), as close as it can: a ranged
-- bot within (range - HUG_REACH_PAD) of it, a melee bot NEAR_MELEE from it, and outside every visible enemy hero's
-- attack range + NEAR_HERO_PAD. Angles up to NEAR_ARC_MAX either side of the creep -> our fountain line, then out to
-- NEAR_OUT past that distance. No such point: the hug spot (or BehindTower when the hug spot is in a hero's reach too).
NoWaveRules.NEAR_HERO_PAD = 100
NoWaveRules.NEAR_MELEE = 120
NoWaveRules.NEAR_OUT = 300
NoWaveRules.NEAR_STEP = 50
NoWaveRules.NEAR_ARC_STEP = 15
NoWaveRules.NEAR_ARC_MAX = 90

local function outOfReach(x, y, heroes)
	for _, hero in ipairs(heroes or {}) do
		local dx, dy = x - hero.x, y - hero.y
		if math.sqrt(dx * dx + dy * dy) <= (hero.range or 0) + NoWaveRules.NEAR_HERO_PAD then
			return false
		end
	end
	return true
end
NoWaveRules.OutOfReach = outOfReach

-- creep, fountain: { x, y }; reach: the ranged bot's range less HUG_REACH_PAD, nil for melee; heroes: { x, y, range } of
-- the visible enemy heroes near. Returns the spot { x, y } or nil.
function NoWaveRules.NearCreepSpot(creep, fountain, reach, heroes)
	if creep == nil then
		return nil
	end
	local base = math.atan2(fountain.y - creep.y, fountain.x - creep.x)
	local inner = reach ~= nil and reach > 0 and reach or NoWaveRules.NEAR_MELEE
	local radius = inner
	while radius <= inner + NoWaveRules.NEAR_OUT do
		local offset = 0
		while offset <= NoWaveRules.NEAR_ARC_MAX do
			for _, sign in ipairs(offset == 0 and { 1 } or { 1, -1 }) do
				local angle = base + sign * math.rad(offset)
				local x, y = creep.x + math.cos(angle) * radius, creep.y + math.sin(angle) * radius
				if outOfReach(x, y, heroes) then
					return { x = x, y = y }
				end
			end
			offset = offset + NoWaveRules.NEAR_ARC_STEP
		end
		radius = radius + NoWaveRules.NEAR_STEP
	end
	return nil
end

-- s: { active (a hold runs), since (seconds it has run), start (Decide ended a back-off at our tower this think: gone and
-- why=tower), fresh (creeps of ours above HOLD_FRESH_HP within HOLD_WAVE_RADIUS of the bot), waveBack (Decide's why is
-- wave-back), towerUp (our lane T1 stands), time (DotaTime), lanePhase (the bot's laning phase, #352; nil: the clock,
-- to HOLD_END_TIME) }. Returns act ("start" | "keep" | "end" | nil) and why.
function NoWaveRules.Hold(s)
	local time = s.time or 0
	local lanePhase = LanePhaseRules.Or(s.lanePhase, time <= NoWaveRules.HOLD_END_TIME)
	if not s.active then
		if s.start and s.towerUp and lanePhase and (s.fresh or 0) < NoWaveRules.HOLD_WAVE_MIN then
			return "start", "tower"
		end
		return nil
	end
	if not s.towerUp then
		return "end", "tower"
	end
	if (s.fresh or 0) >= NoWaveRules.HOLD_WAVE_MIN then
		return "end", "wave"
	end
	if s.waveBack then
		return "end", "creep"
	end
	if (s.since or 0) >= NoWaveRules.HOLD_MAX or not lanePhase then
		return "end", "time"
	end
	return "keep"
end

-- Print the start line? A start within LOG_GAP s of the last printed start is quiet, and so is its end line (a bot
-- that flips between backing and its last hits must not flood the console).
NoWaveRules.LOG_GAP = 3
function NoWaveRules.ShouldLogStart(now, lastStartAt)
	return lastStartAt == nil or now - lastStartAt >= NoWaveRules.LOG_GAP
end

return NoWaveRules
