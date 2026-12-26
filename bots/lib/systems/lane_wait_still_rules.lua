-- Pure rules for standing still at the laning wait spot (#386 item 3, maintainer live game 122). No API calls: the API
-- side (lane_wait_still.lua) passes plain numbers, so tests/test_lane_wait_still_rules.lua can check them.
-- The wait spot at the end of the laning Think re-ordered a move to the spot + a random 100 every 0.3-0.9 s, so a waiting
-- laner never stood still. Standing still is worth something: Templar Assassin's innate Inner Peace (Valve datafeed
-- hero_id=46, templar_assassin_inner_peace: after time_until_meditation 0.2 s stationary and not taking damage, up to
-- max_hp_regen 2.7 HP/s and max_mana_regen 2.2 mana/s, reached after time_until_max_bonus 1.85 s) and Meld
-- (templar_assassin_meld: "invisible as long as she remains still").
local StillRules = {}

-- Within this of where the last move was going (or of the spot): stand still, no new order.
StillRules.ARRIVE = 100
-- While standing still: a new move only when the spot moved more than this from the held one, or the bot was pushed
-- more than PUSHED from where it stopped.
StillRules.SPOT_SHIFT = 150
StillRules.PUSHED = 150
-- The lh-prep spot (lane_lh_prep.lua: the attack-range edge of a dying creep) has no slack: a bot 150 behind the edge
-- walks in for the hit. Live game 170, 1:21-1:28: Sniper (range 550) stood still at the wait spot while lh-prep picked a
-- deny 779 away; its edge spot was within SPOT_SHIFT of the held wait spot, so no move was ordered, and the deny was
-- dropped walk-late at 1:27 (731 away). Game 169: 53% of Sniper's last-hit / deny orders started 700+ from the creep.
-- Now a prep spot stands still only within PREP_SHIFT of it, and a still wait at the wait spot always moves to it.
StillRules.PREP_SHIFT = 50

-- The arrive / spot-shift distance for a kind ("wait" | "prep").
function StillRules.Tolerance(kind)
	if kind == "prep" then
		return StillRules.PREP_SHIFT
	end
	return StillRules.SPOT_SHIFT
end

-- s: { meld (the bot has modifier_templar_assassin_meld), attacking (its current order is an attack another laning rule
-- gave, e.g. a harass hit: the old wait move replaced it within 0.9 s, so does this one), holding (it stands still at a
-- held spot), shift (held spot to the new spot), moved (the bot to where it stopped), toDest (the bot to where its last
-- move was going, or to the spot), kind (this call's spot: "wait" | "prep"; nil: "wait"), heldKind (the kind the bot
-- stands still for), toSpot (the bot to this call's spot) }. Returns act ("still" | "move" | "meld": no order, Meld keeps
-- her invisible only while still) and why for a move ("attack" | "shift" | "pushed" | "walk" | "prep": a still wait at
-- the wait spot ends for an lh-prep spot).
function StillRules.Decide(s)
	if s.meld then
		return "meld"
	end
	if s.attacking then
		return "move", "attack"
	end
	local prep = s.kind == "prep"
	if s.holding then
		if prep and s.heldKind ~= "prep" then
			return "move", "prep"
		end
		if prep then
			if (s.moved or 0) > StillRules.PUSHED then
				return "move", "pushed"
			end
			if (s.toSpot or 0) > StillRules.PREP_SHIFT then
				return "move", "shift"
			end
			return "still"
		end
		if (s.shift or 0) > StillRules.SPOT_SHIFT then
			return "move", "shift"
		end
		if (s.moved or 0) > StillRules.PUSHED then
			return "move", "pushed"
		end
		return "still"
	end
	if (s.toDest or math.huge) <= (prep and StillRules.PREP_SHIFT or StillRules.ARRIVE) then
		return "still"
	end
	return "move", "walk"
end

-- A ranged laner's wait spot within its attack range of our front creep (#386 item 46, night of 2026-12-23). Game 242:
-- 11 of 17 ranged `wait-still secs>=3 kind=wait` had front= past the attack range. Examples: Death Prophet t=143-152
-- front=567-650 (range 500), Puck t=348-563 front=590-775 (range 550), Windrunner t=35 front=641 (range 600). The wait
-- spot is the API lane front less the stand-off (range - 150 at 60%+ HP, lane_standoff_rules.lua). That lane front is
-- not our front creep, and the move adds a random 100 that the still wait keeps within 100. Now, at 60%+ HP (under it
-- the farther stand-off stays, the maintainer's game 173 decision), a wait spot behind our front-most fresh creep and
-- more than (range - CLAMP_INSIDE) from it moves to that distance, and the move's destination (with its random offset)
-- stays within (range - DEST_INSIDE). A bot standing within ARRIVE of it is then in range. A spot more than CLAMP_MAX
-- from that creep is about another wave (walking to the lane, before the waves meet) and stays.
StillRules.RANGED_MIN = 300
StillRules.CLAMP_INSIDE = 150
StillRules.DEST_INSIDE = 100
StillRules.CLAMP_MAX = 1200
-- The wait-clamp line only for a clamp that moved the spot at least this far.
StillRules.CLAMP_LOG_MIN = 50

-- point, front, fountain: { x, y }; maxDist: how far from front the point may be. Returns the clamped point { x, y } (or
-- nil: no clamp) and why ("in": within maxDist, "clamp", "ahead": the point is not behind front, i.e. not nearer our
-- fountain, "far": more than CLAMP_MAX away), and the point's distance to front.
function StillRules.ClampToFront(point, front, fountain, maxDist)
	local dx, dy = point.x - front.x, point.y - front.y
	local d = math.sqrt(dx * dx + dy * dy)
	if d <= maxDist then
		return nil, "in", d
	end
	if d > StillRules.CLAMP_MAX then
		return nil, "far", d
	end
	local pf = math.sqrt((point.x - fountain.x) ^ 2 + (point.y - fountain.y) ^ 2)
	local ff = math.sqrt((front.x - fountain.x) ^ 2 + (front.y - fountain.y) ^ 2)
	if pf >= ff then
		return nil, "ahead", d
	end
	return { x = front.x + dx / d * maxDist, y = front.y + dy / d * maxDist }, "clamp", d
end

-- The wait-still line when a still wait ends: only one of at least MIN_SECS, at most every LOG_GAP s per bot.
StillRules.MIN_SECS = 1
StillRules.LOG_GAP = 5
function StillRules.ShouldLog(secs, now, nextAt)
	return (secs or 0) >= StillRules.MIN_SECS and now >= (nextAt or -math.huge)
end

return StillRules
