-- Pure rules for where a ranged laner stops when it walks in for a last hit or a deny (#71, live game 186). No API calls:
-- tests/test_lane_walk_spot_rules.lua checks them. Points are plain { x =, y = } tables.
-- The maintainer, live game 186: "yes the scan may wider out of the attack range, but when coming closer, just around the
-- attack range -50 and take the side furthest from visible enemy. not walking to the target creep side. that make him
-- vulnerable". The wider last-hit scan (lane_lh_scan, live game 184) has Sniper go for creeps 800-1200 away; the walk-in
-- stopped on the straight line from the creep, wherever that put him relative to the enemy heroes.
-- Note: in game 186, 15 of Sniper's 47 standing orders (walk=0) started more than 250 inside his range and none of his
-- 19 walk-ins did: the deep orders come from where he waits between hits, not from the walk-in. This rule changes where
-- a walk-in ends.
-- Now: a ranged laner walks to a spot at attack range - EDGE from the creep (center to center), on the arc around the
-- creep that keeps the most room from the enemy heroes (visible, or seen in the last 3 s) and towers. The arc is the
-- bot's side of the creep, ARC_SPAN each way, and a spot may add at most MAX_EXTRA to the straight walk, so the detour
-- never crosses the wave. With no threat near, the spot nearest our fountain. The attack order and its timing are
-- unchanged: the walk ends inside range, and a sure hit still fires on the way.
local WalkSpotRules = {}

-- Ranged laners only (a melee walk-in keeps the old spot).
WalkSpotRules.MIN_RANGE = 300
-- The spot sits this much inside the attack range.
WalkSpotRules.EDGE = 50
-- Candidate spots: every ARC_STEP degrees within ARC_SPAN degrees of the bot's side of the creep.
WalkSpotRules.ARC_STEP = 15
WalkSpotRules.ARC_SPAN = 60
-- At most this much longer than the walk to the straight spot.
WalkSpotRules.MAX_EXTRA = 150
-- Threats farther than this from the creep do not count.
WalkSpotRules.THREAT_DIST = 2000
-- Room past this does not make a spot better (only the walk then decides).
WalkSpotRules.CLEAR_CAP = 1000
-- Cost of a longer walk, per unit walked.
WalkSpotRules.WALK_WEIGHT = 0.5
-- A kept spot is picked again once the creep moved this far, or after KEEP_SECS.
WalkSpotRules.REPICK_MOVE = 100
WalkSpotRules.KEEP_SECS = 1.0

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

function WalkSpotRules.Applies(attackRange)
	return (tonumber(attackRange) or 0) > WalkSpotRules.MIN_RANGE
end

-- The threats near the creep (within THREAT_DIST).
local function NearThreats(creep, threats)
	local near = {}
	for _, t in ipairs(threats or {}) do
		if Dist(t, creep) <= WalkSpotRules.THREAT_DIST then
			near[#near + 1] = t
		end
	end
	return near
end

-- The least room a spot keeps from the threats: distance less each threat's reach (its attack range, a tower's range).
function WalkSpotRules.Clearance(p, threats)
	local least = nil
	for _, t in ipairs(threats or {}) do
		local room = Dist(p, t) - (t.reach or 0)
		if least == nil or room < least then
			least = room
		end
	end
	return least
end

-- creep, bot, fountain: points; range: the bot's attack range; threats: list of { x =, y =, reach = }; passable:
-- optional function(x, y) -> bool. Returns spot, why ("straight": the old line's spot, "arc": moved along the arc,
-- "ours": no threat near, moved toward our fountain), room (least room from a threat at the spot, nil with none near),
-- straightRoom (the same at the straight spot) and extra (the walk added over the straight spot).
function WalkSpotRules.Spot(creep, bot, range, threats, fountain, passable)
	local radius = math.max(0, (range or 0) - WalkSpotRules.EDGE)
	local base = math.atan2(bot.y - creep.y, bot.x - creep.x)
	local straight = { x = creep.x + radius * math.cos(base), y = creep.y + radius * math.sin(base) }
	local straightWalk = Dist(bot, straight)
	local near = NearThreats(creep, threats)
	local straightRoom = WalkSpotRules.Clearance(straight, near)
	local step = math.rad(WalkSpotRules.ARC_STEP)
	local steps = math.floor(WalkSpotRules.ARC_SPAN / WalkSpotRules.ARC_STEP + 0.5)
	local best, bestScore, bestRoom = straight, nil, straightRoom
	for i = -steps, steps do
		local a = base + i * step
		local p = { x = creep.x + radius * math.cos(a), y = creep.y + radius * math.sin(a) }
		local walk = Dist(bot, p)
		local ok = i == 0 or walk - straightWalk <= WalkSpotRules.MAX_EXTRA
		if ok and i ~= 0 and passable ~= nil then
			ok = passable(p.x, p.y) ~= false
		end
		if ok then
			local score, room
			if #near == 0 then
				score = fountain ~= nil and -Dist(p, fountain) or -walk
			else
				room = WalkSpotRules.Clearance(p, near)
				score = math.min(room, WalkSpotRules.CLEAR_CAP) - walk * WalkSpotRules.WALK_WEIGHT
			end
			if bestScore == nil or score > bestScore + 1e-6 then
				best, bestScore, bestRoom = p, score, room
			end
		end
	end
	local why = "straight"
	if Dist(best, straight) > 1 then
		why = #near == 0 and "ours" or "arc"
	end
	return best, why, bestRoom, straightRoom, math.max(0, Dist(bot, best) - straightWalk)
end

-- The wait step-back (#71, game 186): while waiting between hits, a ranged laner whose nearest enemy lane creep came
-- within attack range - WAIT_BACK steps back to the walk-in spot (Spot: range - EDGE, the side away from the threats).
-- Game 186: 6 of the 15 Sniper orders before 10:00 that started more than 250 inside his range came after a
-- `wait-still`: the creep fight drifted onto him while he stood. The step-back holds WAIT_BACK_HOLD s, so the wait
-- spot does not walk him straight back in; the last-hit and deny orders still go out during it.
-- Live game 187 (0:40, maintainer: "as if he's hitting from half range"): with range - 250 the step-back started only
-- at creep-dist 288 / 291 / 189 (range 550), about half his range. Now range - 120 (430 at 550, 590 at 710), to the
-- range - 50 spot: 70 of slack, and the 1.5 s hold keeps it from flickering.
WalkSpotRules.WAIT_BACK = 120
WalkSpotRules.WAIT_BACK_HOLD = 1.5
function WalkSpotRules.WaitBack(attackRange, nearestDist)
	if not WalkSpotRules.Applies(attackRange) or nearestDist == nil then
		return false
	end
	return nearestDist < attackRange - WalkSpotRules.WAIT_BACK
end

-- Whether a kept spot still holds: the same creep, picked under KEEP_SECS ago, the creep moved under REPICK_MOVE.
function WalkSpotRules.Keep(kept, creepId, creep, now)
	return kept ~= nil
		and kept.id == creepId
		and now - (kept.at or -math.huge) < WalkSpotRules.KEEP_SECS
		and Dist(kept.creepAt, creep) < WalkSpotRules.REPICK_MOVE
end

-- The walk length, on the straight walk from bot to spot, until the bot is within reach of the creep (the walk clock's
-- arrival, center to center): 0 when already within reach, the whole walk when the path never enters the reach circle.
function WalkSpotRules.WalkToReach(bot, spot, creep, reach)
	local length = Dist(bot, spot)
	local fx, fy = bot.x - creep.x, bot.y - creep.y
	local c = fx * fx + fy * fy - (reach or 0) * (reach or 0)
	if c <= 0 then
		return 0
	end
	if length <= 0 then
		return 0
	end
	local ux, uy = (spot.x - bot.x) / length, (spot.y - bot.y) / length
	local b = ux * fx + uy * fy
	local disc = b * b - c
	if disc < 0 then
		return length
	end
	local t = -b - math.sqrt(disc)
	if t < 0 then
		return 0
	end
	return math.min(t, length)
end

return WalkSpotRules
