-- Blood Rite (Bloodseeker, or Rubick with a stolen one): where the ring goes on an enemy hero (#428). Pure rules with
-- plain coordinates; the API side is bots/lib/systems/blood_rite.lua. Tests: tests/test_blood_rite_rules.lua.
-- Values: scripts/npc/heroes/npc_dota_hero_bloodseeker.txt (client of 2026-12-11), bloodseeker_blood_bath:
-- AbilityCastRange 1500, AbilityCastPoint 0.3, radius 600, delay 2.6. The ring is drawn after the cast point and hits
-- 2.6 s later. Maintainer, game 253: "bloodseeker often missed bloodrite area to enemy because he "predict" enemy
-- movement. when some times the target enemy is standing still (eg when laning or the enemy is near tower so they won't
-- go forward). so probably make him cast bloodrite with enemy in the area". The centre was where the target would be
-- after walking on for 2 or 2.6 s, 600 to 900 ahead of him, so he often stood outside the ring already when it was
-- drawn. Now he always stands in it then.
local Rules = {}

Rules.RADIUS = 600
Rules.CAST_POINT = 0.3
Rules.DELAY = 2.6
-- The target is at least this far inside the ring when it is drawn.
Rules.INSIDE_PAD = 50
-- A shorter way than this in the whole time is standing still.
Rules.PATH_MIN = 60
-- GetMovementDirectionStability: under STEADY he turns all the time (last hits, juking) and stays about where he is;
-- from FLEE_STEADY he runs straight on.
Rules.STEADY = 0.5
Rules.FLEE_STEADY = 0.9
-- The furthest the centre goes ahead of a target who walks on, as a share of the radius; STRAIGHT: who runs straight on.
-- Game 254: at most 300 ahead of five who ran straight on (path 908 to 1179) the ring hit two, 500 ahead it would have
-- hit three. Both keep him inside when it is drawn.
Rules.AHEAD = 1 / 2
Rules.AHEAD_STRAIGHT = 5 / 6

-- How far ahead of the target the centre goes; nil: no ring can have him inside when it is drawn and when it hits.
--   path       how far he gets until the ring hits if he walks on (0: he stands)
--   stability  his GetMovementDirectionStability, 0 to 1
--   fleeing    he runs straight away from us in a chase
--   drawnAt    the share of that way he has done when the ring is drawn (cast point / (cast point + delay))
-- Half the way has both "he stops here" and "he walks on" in the ring, and never more than half the radius (AHEAD), so
-- that he can turn back too, or five sixths when he runs straight on. A fleeing hero does not turn back: the middle between where the ring is drawn and where it hits
-- him.
function Rules.Lead(path, stability, fleeing, radius, drawnAt)
	if path < Rules.PATH_MIN then
		return 0
	end
	if fleeing then
		if path * (1 - drawnAt) / 2 > radius - Rules.INSIDE_PAD then
			return nil
		end
		return path * (1 + drawnAt) / 2
	end
	if stability < Rules.STEADY then
		return math.min(path / 4, radius / 4)
	end
	return math.min(path / 2, radius * (stability >= Rules.FLEE_STEADY and Rules.AHEAD_STRAIGHT or Rules.AHEAD))
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- The ring's centre. a: { us, target (where he stands), ahead (where he is when the ring hits if he walks on): { x, y
-- }; stability, fleeing, castRange, radius, drawnAt }. Past the cast range the centre moves back toward us as long as
-- he is still inside; a fleeing hero must also still be inside when it hits.
-- Returns x, y, how far the centre is from him, path; nil: no cast.
function Rules.Centre(a)
	local tx, ty = a.target.x, a.target.y
	local path = dist(tx, ty, a.ahead.x, a.ahead.y)
	local lead = Rules.Lead(path, a.stability, a.fleeing, a.radius, a.drawnAt)
	if lead == nil then
		return nil
	end
	local x, y = tx, ty
	if lead > 0 then
		x, y = tx + (a.ahead.x - tx) / path * lead, ty + (a.ahead.y - ty) / path * lead
	end
	local out = dist(x, y, a.us.x, a.us.y)
	if out > a.castRange then
		x, y = a.us.x + (x - a.us.x) / out * a.castRange, a.us.y + (y - a.us.y) / out * a.castRange
		local reach = a.radius - Rules.INSIDE_PAD
		local seen = a.fleeing and a.ahead or a.target
		if dist(x, y, seen.x, seen.y) > reach then
			return nil
		end
	end
	return x, y, dist(x, y, tx, ty), path
end

return Rules
