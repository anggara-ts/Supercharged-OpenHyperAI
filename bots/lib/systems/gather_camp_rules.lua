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
-- A bot that holds outside the pit for the group (grouped < minimum) waits there, not at the rally (#404, game 121
-- live 76:52: Dire held 1,650-1,990 from the pit, never within AT_WAIT of the 900 rally, so no camp was cleared).
-- The hold spot is 1,700 from the pit (RoshanRules.GATHER_OUTSIDE on the open Roshan branches) and a bot standing
-- still up to RADIUS past it counts as holding: 1,700 + 1,000.
GatherCampRules.HOLD_RANGE = 2700
-- "Standing still": moved less than this in the last ~1 s.
GatherCampRules.STILL_MOVE = 150
-- The Roshan gather counts an ally as grouped within this of the pit (RoshanGather in mode_roshan_generic.lua). A
-- camp further from the pit takes its farmer out of the group, so the group could never reach its minimum.
GatherCampRules.GROUP_RING = 1800

-- Whether the bot is waiting (may clear a camp) or still on its way.
-- s: rallyDist (to the rally), pitDist (to the pit), moved (in the last ~1 s; nil when unknown),
-- grouped, minimum (the gather's count and the group it waits for).
-- Returns waiting, why ("rally": at the rally; "hold": standing still near the pit while the group forms;
-- "walking").
function GatherCampRules.Waiting(s)
	if s.rallyDist ~= nil and s.rallyDist <= GatherCampRules.AT_WAIT then
		return true, "rally"
	end
	if
		s.grouped ~= nil
		and s.minimum ~= nil
		and s.grouped < s.minimum
		and s.pitDist ~= nil
		and s.pitDist <= GatherCampRules.HOLD_RANGE
		and s.moved ~= nil
		and s.moved < GatherCampRules.STILL_MOVE
	then
		return true, "hold"
	end
	return false, "walking"
end

-- Whether a camp is close enough: within RADIUS of the wait spot or of the pit, and (when the pit is known) not
-- beyond GROUP_RING of the pit. spotDist: camp to wait spot; pitDist: camp to pit, nil when no pit is given.
function GatherCampRules.CampInReach(spotDist, pitDist)
	if pitDist == nil then
		return spotDist <= GatherCampRules.RADIUS
	end
	if pitDist > GatherCampRules.GROUP_RING then
		return false
	end
	return spotDist <= GatherCampRules.RADIUS or pitDist <= GatherCampRules.RADIUS
end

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
