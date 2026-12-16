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
-- The goal lies past our lane front (farther from our own ancient than the front) by more than this ...
Rules.FRONT_PAST = 300
-- ... while an enemy hero stands this close to our front: the walk crosses their side of the lane fight ("path-front").
Rules.FRONT_HERO = 1200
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
function Rules.PathRisk(bot, goal, enemies, front, ourBase, spotEnemySide, allies)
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
		if Dist(goal, ourBase) > Dist(front, ourBase) + Rules.FRONT_PAST then
			for _, e in ipairs(enemies or {}) do
				if Dist(e, front) <= Rules.FRONT_HERO then
					return "path-front"
				end
			end
		end
	end
	return nil
end

-- Why a lotus walk is off, or nil.
--   s.hp       HP share
--   s.beside   already next to the pool (a few steps: no walk to judge)
--   s.hit      hit by an enemy hero in the last moment
--   s.ours / s.theirs  lane creeps at our lane front
--   s.risk     PathRisk's answer
function Rules.LotusBlock(s)
	if s.beside then
		return nil
	end
	if (s.hp or 1) < Rules.LOTUS_MIN_HP then
		return "hp"
	end
	if s.hit then
		return "hit"
	end
	if s.risk ~= nil then
		return s.risk
	end
	if (s.theirs or 0) > (s.ours or 0) then
		return "wave"
	end
	return nil
end

return Rules
