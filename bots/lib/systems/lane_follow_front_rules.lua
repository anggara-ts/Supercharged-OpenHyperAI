-- Pure rules for a ranged laner following our walking wave (#386, maintainer live game 179 9:00: "ally creep wave is
-- coming and go past sniper. but sniper didn't follow them instantly by keeping distance of front most ally creep wave
-- to be in attack range. he followed too late and too far behind"). No API calls: lane_follow_front.lua is the API side
-- (tests/test_lane_follow_front_rules.lua).
--
-- Why he stood: the laning wait spot is the lane front (where the two waves meet, or the enemy front when it is nearer
-- our base) less the stand-off, and lane_wait_still.lua holds a bot still there until that spot moves more than 150.
-- While our new wave walks out past the bot, the meeting point does not move, so nothing walks him after it: t=550-556
-- `wait-still secs=5.7 kind=wait why=shift` (laning again after the outpost tower-retreat at t=544), then `lh-prep ...
-- dist=704` at t=564. Now, while our wave walks with no enemy creep met yet, a ranged laner keeps FOLLOW_GAP inside its
-- attack range (a melee laner MELEE_GAP) behind our front-most creep, re-aimed every think; once the waves meet the old
-- wait spot takes over.
local FollowRules = {}

-- Attack range above this: a ranged hero; at or below it a melee hero, who follows MELEE_GAP behind the front creep.
FollowRules.RANGED_MIN = 300
-- The spot: (range - FOLLOW_GAP) from our front creep, on the bot's side of it.
FollowRules.FOLLOW_GAP = 100
-- A melee hero's spot: this far behind our front creep, between our melee and ranged creeps (maintainer, live game 179:
-- "melee hero to follow front creep too, with some distance for safety. eg between ranged and front creep").
FollowRules.MELEE_GAP = 250
-- Walk when the front creep is more than (range - FOLLOW_GAP + ARRIVE) away, else stand (closer is fine: the wave walks
-- on). Standing too keeps the old wait spot from walking the bot back behind the wave.
FollowRules.ARRIVE = 40
-- Our wave: at least WAVE_MIN lane creeps of ours above FRESH_HP of their max HP (not one straggler).
FollowRules.WAVE_MIN = 2
FollowRules.FRESH_HP = 0.5
-- The front creep has passed the bot: it is this much farther from our fountain than the bot.
FollowRules.PASSED = 100
-- The waves met: an enemy lane creep within this of our front creep (the old wait spot is right again).
FollowRules.MET_RADIUS = 700
-- Not into an enemy tower's reach: tower attack range 700 (scripts/npc/npc_units.txt) plus a margin.
FollowRules.TOWER_REACH = 850
-- Not into an enemy hero's reach: its attack range plus this.
FollowRules.HERO_PAD = 150

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- creeps: { { x, y, hp (share of max HP) } } of our lane creeps near the bot; fountain: our fountain { x, y }.
-- Returns the index of the front-most fresh creep (farthest from our fountain) and the count of fresh creeps.
function FollowRules.Front(creeps, fountain)
	local best, bestDist, fresh = nil, -1, 0
	for index, creep in ipairs(creeps or {}) do
		if (creep.hp or 0) >= FollowRules.FRESH_HP then
			fresh = fresh + 1
			local d = dist(creep, fountain)
			if d > bestDist then
				best, bestDist = index, d
			end
		end
	end
	return best, fresh
end

-- The spot gap away from the front creep, on the line to the bot: { x, y }.
function FollowRules.Spot(bot, front, gap)
	local d = dist(bot, front)
	if d < 1 then
		return { x = bot.x, y = bot.y }
	end
	return { x = front.x + (bot.x - front.x) / d * gap, y = front.y + (bot.y - front.y) / d * gap }
end

-- The follow distance from our front creep for an attack range: (range - FOLLOW_GAP) for a ranged hero, MELEE_GAP for a
-- melee hero.
function FollowRules.Gap(range)
	if (range or 0) <= FollowRules.RANGED_MIN then
		return FollowRules.MELEE_GAP
	end
	return range - FollowRules.FOLLOW_GAP
end

-- s: { range (the bot's attack range), blocked (the no-wave back-off or hold runs),
-- fresh (fresh creeps of ours), passed (front creep's fountain distance less the bot's), met (an enemy lane creep
-- within MET_RADIUS of the front creep), dist (bot to the front creep), unsafe (the spot is in an enemy tower's or
-- hero's reach) }. Returns "move" | "stand" | nil (the old wait spot) and why.
function FollowRules.Decide(s)
	local range = s.range or 0
	if s.blocked then
		return nil, "no-wave"
	end
	if (s.fresh or 0) < FollowRules.WAVE_MIN then
		return nil, "no-wave"
	end
	if (s.passed or 0) <= FollowRules.PASSED then
		return nil, "behind"
	end
	if s.met then
		return nil, "met"
	end
	if s.unsafe then
		return nil, "unsafe"
	end
	if (s.dist or 0) > FollowRules.Gap(range) + FollowRules.ARRIVE then
		return "move", "follow"
	end
	return "stand", "follow"
end

return FollowRules
