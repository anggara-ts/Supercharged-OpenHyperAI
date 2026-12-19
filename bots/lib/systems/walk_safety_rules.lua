-- Shared bot system: pure rules for whether a walk to an objective (a ward spot, a lotus pool) is safe (#15, #32). No
-- bot API calls, so they are tested with plain numbers (tests/test_walk_safety_rules.lua). The runtime part is
-- bots/lib/systems/walk_safety.lua.
--
-- Why (live game 179): Crystal Maiden walked past MudBot's Mars and Lion at the first creep wave to plant an early
-- observer on the Dire side of the bot lane (0:20-0:39, spot 6113,-3427; she fell to 47% and planted nothing), and at
-- 2:47-3:06 walked past their wave and both heroes to contest the lotus pool at 7504,-4405 while our bot-lane wave was
-- losing; she died at 3:06. Maintainer: "CM walks forward past enemy creep wave and 2 enemy heroes, while ally creep
-- wave is losing". The ward gates only looked at the spot (enemy heroes within 1000 of an enemy-side spot) and the lotus
-- gates at the pool, never at the way there.
local Rules = {}

-- An enemy hero this close to the straight way bot -> goal, between the two or nearer the goal than the bot, makes it
-- unsafe ("path-hero") when such heroes are at least as many as our heroes with the bot (ALLY_RADIUS, the bot
-- included). Game 180: with any one hero blocking, supports planted 2 wards before 10:00 (game 179: 7) and logged 114
-- path-hero skips, mostly a lone laner near the way to a spot on our side while the lane partner walked along.
Rules.HERO_PATH = 900
Rules.ALLY_RADIUS = 1200
-- The goal lies past our lane front by more than this, measured along the lane: from the front toward the enemy
-- ancient (the lane's forward direction there) ...
Rules.FRONT_PAST = 300
-- ... or the straight way bot -> goal passes the front this close (it crosses the lane fight) ...
Rules.FRONT_CROSS = 600
-- ... while an enemy hero stands this close to our front: the walk crosses their side of the lane fight ("path-front").
Rules.FRONT_HERO = 1200
-- For a goal past the front that the way does not cross, that hero must also be this close to the goal or the way.
-- Live game 185 (maintainer: "5:20 bottom creep wave pushes forward, cm did not check for lotus"): t=320, 342 and 352
-- `[SHy-LOTUS] crystal_maiden skip why=path-front pool=7504,-4405 ... ours=7 theirs=2` while our wave stood ~870-444
-- from their bot T1 and MudBot's Mars (6096,-3655) and Lion (6319,-3322) defended it, 1400-1900 from the pool and off
-- her way. "Past the front" was the straight-line distance to our ancient, so the bot pool at the map's east edge was
-- always past a front anywhere up the bot lane, and the heroes defending their tower always blocked it.
Rules.FRONT_GOAL_HERO = 1500
-- Enemy heroes count at their last seen spot for this long (fog memory). Live game 185, 6:00 (maintainer: "CM got
-- ganked, did she went off side to take lotus crossing enemies?"): MudBot's Mars and Lion walked from their T1 to the
-- pool in fog (bb_sample Mars 6262,-3293 at t=358 -> 5576,-4316 at t=366, Lion 6767,-2807 -> 6189,-4290) while Crystal
-- Maiden went alone to contest the spawn (`why=contest foes=0 poolFoes=0`: visible enemies only); she was burst from
-- 0.81 to 0.06 by t=367. Before: 3 s.
Rules.SEEN_SECS = 10
-- A lotus walk within CONTEST_MARK seconds of a spawn mark is a spawn contest: enemy heroes seen within CONTEST_RADIUS
-- of the pool come for it too, and our heroes walking with the bot (within WITH_US, the bot included) must be at least
-- as many ("contest-outnumbered"). Off the mark only enemies within CHECK_RADIUS of the pool count (5:20: Mars and
-- Lion ~1600 from the pool, defending their tower, do not come for a mid-cycle pool).
Rules.CONTEST_MARK = 20
Rules.CONTEST_RADIUS = 2000
Rules.CHECK_RADIUS = 1200
Rules.WITH_US = 900
-- An enemy-side spot with a visible enemy hero this close to it ("spot-hero", the old ward check, now on the spot
-- being chosen instead of the one from the last think).
Rules.SPOT_HERO = 1000
-- Lotus walks: not under this HP share ("hp").
Rules.LOTUS_MIN_HP = 0.6
-- A risky ward spot is left out for this long (seconds).
Rules.DROP_SECS = 20
-- Skip lines at most this often per bot and reason (seconds).
Rules.LOG_GAP = 10

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
Rules.Dist = Dist

-- Distance from p to the segment a-b, and where along it the nearest point lies (0 at a, 1 at b).
function Rules.SegmentDist(p, a, b)
	local vx, vy = b.x - a.x, b.y - a.y
	local len2 = vx * vx + vy * vy
	if len2 <= 0 then
		return Dist(p, a), 0
	end
	local t = ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2
	local tc = math.max(0, math.min(1, t))
	local q = { x = a.x + vx * tc, y = a.y + vy * tc }
	return Dist(p, q), t
end

-- Why a walk from bot to goal is unsafe, or nil.
--   bot, goal   points { x =, y = }
--   enemies     visible / just-seen enemy heroes, points
--   front       our lane front (nil: unknown or before the creeps)
--   ourBase     our ancient (nil: no front check). Measured from our side: a jungle spot beside the lane is not
--               "past the front" (a straight line to the enemy ancient would say it is).
--   spotEnemySide  the goal is a spot on the enemy's side (ward spots)
--   allies      our heroes within ALLY_RADIUS of the bot, the bot included (nil: 1)
--   enemyBase   the enemy ancient: "past the front" is measured along front -> enemyBase (nil: the old straight-line
--               distance to ourBase)
-- For "path-front" also returns cross (the way passes the front) and along (how far the goal lies past the front).
function Rules.PathRisk(bot, goal, enemies, front, ourBase, spotEnemySide, allies, enemyBase)
	local toGoal = Dist(bot, goal)
	local onPath = 0
	for _, e in ipairs(enemies or {}) do
		if spotEnemySide and Dist(e, goal) <= Rules.SPOT_HERO then
			return "spot-hero"
		end
		local d, t = Rules.SegmentDist(e, bot, goal)
		if d <= Rules.HERO_PATH and ((t > 0 and t < 1) or Dist(e, goal) < toGoal) then
			onPath = onPath + 1
		end
	end
	if onPath >= 1 and onPath >= (allies or 1) then
		return "path-hero"
	end
	if front ~= nil and ourBase ~= nil then
		local cross, along = Rules.FrontCross(bot, goal, front, ourBase, enemyBase)
		if cross or along > Rules.FRONT_PAST then
			for _, e in ipairs(enemies or {}) do
				if
					Dist(e, front) <= Rules.FRONT_HERO
					and (
						cross
						or Dist(e, goal) <= Rules.FRONT_GOAL_HERO
						or (Rules.SegmentDist(e, bot, goal)) <= Rules.FRONT_GOAL_HERO
					)
				then
					return "path-front", cross, along
				end
			end
		end
	end
	return nil
end

-- Whether the way bot -> goal crosses our lane front (passes it within FRONT_CROSS between the two ends, heading
-- forward: the goal lies farther along the lane than the bot), and how far the goal lies past the front: along
-- front -> enemyBase, or (enemyBase nil) the straight-line distance to ourBase beyond the front's.
-- Game 186 fix: a bot standing at the front "crossed" it on every walk, also back toward our side (t=585: Crystal
-- Maiden and Wraith King with our wave at their T1, the bottom pool 1386 behind the front, `skip why=path-front cross=yes
-- along=-1386`). Walking back from the front does not cross their side of the lane fight.
-- Game 187 fix: a walk that ends behind the front only passed beside it (t=536: Crystal Maiden to the bottom pool,
-- `skip why=path-front cross=yes along=-371`; the ward walk at t=458 `cross=yes along=-316`). The goal must lie past the
-- front (along > 0) for the way to cross it.
function Rules.FrontCross(bot, goal, front, ourBase, enemyBase)
	local d, t = Rules.SegmentDist(front, bot, goal)
	local fx, fy = 0, 0
	if enemyBase ~= nil then
		fx, fy = enemyBase.x - front.x, enemyBase.y - front.y
	end
	local len = math.sqrt(fx * fx + fy * fy)
	local along, botAlong
	if len > 0 then
		along = ((goal.x - front.x) * fx + (goal.y - front.y) * fy) / len
		botAlong = ((bot.x - front.x) * fx + (bot.y - front.y) * fy) / len
	else
		along = Dist(goal, ourBase) - Dist(front, ourBase)
		botAlong = Dist(bot, ourBase) - Dist(front, ourBase)
	end
	local cross = d <= Rules.FRONT_CROSS and t > 0 and t < 1 and along > 0 and along > botAlong
	return cross, along
end

-- Whether now (game seconds) is within window seconds of a lotus spawn mark (every interval seconds, the first at
-- interval).
function Rules.NearMark(now, interval, window)
	if now == nil or interval == nil or interval <= 0 or now < interval - window then
		return false
	end
	local r = now % interval
	return r <= window or interval - r <= window
end

-- The spawn-contest count: "contest-outnumbered" or nil, and the enemy heroes counted for the pool.
--   s.pool      the pool spot;  s.enemies  enemy heroes seen in the last SEEN_SECS, points
--   s.nearMark  within CONTEST_MARK of a spawn mark;  s.withUs  our heroes within WITH_US of the bot, the bot included
function Rules.ContestBlock(s)
	local radius = s.nearMark and Rules.CONTEST_RADIUS or Rules.CHECK_RADIUS
	local n = 0
	for _, e in ipairs(s.enemies or {}) do
		if Dist(e, s.pool) <= radius then
			n = n + 1
		end
	end
	if n >= 1 and (s.withUs or 1) < n then
		return "contest-outnumbered", n
	end
	return nil, n
end

-- Why a lotus walk is off, or nil.
--   s.hp       HP share
--   s.beside   already next to the pool (a few steps: no walk to judge)
--   s.hit      hit by an enemy hero in the last moment
--   s.ours / s.theirs  lane creeps at our lane front
--   s.risk     PathRisk's answer
--   s.contest  ContestBlock's answer
--   s.hpMargin / s.waveMargin  a new push-near check-in's margins (STRICT_*; 0 for a walk under way)
-- #472 game 189: 12 push-near check-ins, 0 takes; each walk was stopped a few seconds later by this check
-- (Lion at 0.57 HP `skip why=hp` t=744, the wave 4 v 5 `skip why=wave`). The check-in asks for a margin so the walk it
-- starts is not stopped by the next swing of the lane.
Rules.STRICT_HP_MARGIN = 0.1
Rules.STRICT_WAVE_MARGIN = 1
function Rules.LotusBlock(s)
	if s.beside then
		return nil
	end
	if (s.hp or 1) < Rules.LOTUS_MIN_HP + (s.hpMargin or 0) then
		return "hp"
	end
	if s.hit then
		return "hit"
	end
	if s.risk ~= nil then
		return s.risk
	end
	if (s.theirs or 0) + (s.waveMargin or 0) > (s.ours or 0) then
		return "wave"
	end
	if s.contest ~= nil then
		return s.contest
	end
	return nil
end

return Rules
