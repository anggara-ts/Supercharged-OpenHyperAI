-- Pure gates for clearing a nearby camp while a wait holds (Roshan gather, and later any
-- Think-side wait that reuses GatherCamp). No bot API. Refs #229 (game 108 ~20:30).
local GatherCampRules = {}

-- Camp must be within this of the wait / rally spot (push GatherAct uses the same radius).
GatherCampRules.RADIUS = 1000
-- Bot is "at" the wait spot once this close (still walking: do not divert to a camp).
GatherCampRules.AT_WAIT = 300
-- Empty camp skipped this long (seconds).
GatherCampRules.EMPTY_TTL = 60
-- Re-pick at most this often (seconds).
GatherCampRules.PICK_CACHE = 2

-- Whether Think should farm a camp instead of idling at the wait spot.
-- s: ready (group can go), safe, atWait, alreadyClearing
-- Returns clear, why.
function GatherCampRules.ShouldClear(s)
	if s.ready then
		return false, "ready"
	end
	if not s.safe then
		return false, "unsafe"
	end
	if not s.atWait and not s.alreadyClearing then
		return false, "walking"
	end
	return true, "wait"
end

return GatherCampRules
